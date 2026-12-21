// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Top-level 8-bit AV1 video decoder orchestrating OBU parsing, tile decoding, and in-loop filters.
namespace kometa_video;

// Plain decoder state tracking sequence metadata, DPB mapping, and pool slot attributes.
struct Av1Decoder {
    seq:                    Av1SequenceHeader = Av1SequenceHeader {},
    hdr:                    Av1FrameHeader    = Av1FrameHeader {},
    dpb_refs:               Av1RefMeta[8]     = [Av1RefMeta {}; 8],
    pool_refs:              Av1RefMeta[10]    = [Av1RefMeta {}; 10],
    ref_frame_map:          i32[8]            = [-1; 8],
    dpb_has_tmv:            bool[8]           = [false; 8],
    slot_has_seg:           bool[10]          = [false; 10],
    slot_coded_w:           i32[10]           = [0; 10],
    slot_coded_h:           i32[10]           = [0; 10],
    slot_seg_stride:        i64[10]           = [0; 10],
    slot_mono:              bool[10]          = [false; 10],
    slot_ss_hor:            i32[10]           = [1; 10],
    slot_ss_ver:            i32[10]           = [1; 10],
    slot_bit_depth:         i32[10]           = [8; 10],
    slot_matrix_coeff:      i32[10]           = [2; 10],
    slot_color_range:       i32[10]           = [0; 10],
    slot_color_primaries:   i32[10]           = [2; 10],
    slot_transfer_chars:    i32[10]           = [2; 10],
    slot_chroma_sample_pos: i32[10]           = [0; 10],
    last_shown:             bool              = false,
    frame_cnt:              i64               = 0,
    have_hdr:               bool              = false,
    tiles_got:              i32               = 0,
    n_tiles_exp:            i32               = 0,
}

fn av1_dec_align64(v: i64) -> i64 {
    return av1_imax64(64, align64(v));
}

fn av1_dec_pixel_format(mono: bool, ss_hor: i32, ss_ver: i32) -> PixelFormat, bool {
    if mono { return PixelFormat.Gray8, true; }
    if ss_hor == 1 && ss_ver == 1 { return PixelFormat.Yuv420p, true; }
    if ss_hor == 1 && ss_ver == 0 { return PixelFormat.Yuv422p, true; }
    if ss_hor == 0 && ss_ver == 0 { return PixelFormat.Yuv444p, true; }
    return PixelFormat.Yuv420p, false;
}

// Resets AV1 decoder state and scratch pools for a new stream or seek discontinuity.
fn av1_reset(dec: Av1Decoder&, w: Av1TileWork&, rf: Av1RefMvFrame&, lr: Av1LrScratch&) {
    dec = Av1Decoder {};
    av1_work_init(w);
    av1_lr_scratch_init(lr);
    w.lf_sharpness = -1;
    w.bd = 8;
    w.cur_slot = 0;
    w.sr_slot = 0;
    rf.rp_frame_len = 0;
    rf.n_mfmvs = 0;
    rf.use_ref_frame_mvs = false;
}

// Initializes AV1 decoder state and shared working buffers once per decoder instance.
fn av1_init(dec: Av1Decoder&, w: Av1TileWork&, rf: Av1RefMvFrame&, wm: Av1WedgeMaster&, lr: Av1LrScratch&) {
    av1_wedge_master_init(wm);
    av1_reset(dec, w, rf, lr);
}

// Parses optional ISOBMFF av1C extradata into `dec.seq`, accepting empty or 4-byte config-only headers.
fn av1_set_extradata(dec: Av1Decoder&, w: Av1TileWork&, extra: const u8[:]) -> VideoError {
    let _ = w;
    if extra.len == 0 { return VideoError.Ok; }
    if extra.len < 4 { return VideoError.InvalidHeader; }
    let hdr_ok = (extra[0] & 0x80) != 0 && (extra[0] & 0x7f) == 1;
    if extra.len == 4 { return if hdr_ok { VideoError.Ok } else { VideoError.InvalidHeader }; }
    var seq = Av1SequenceHeader {};
    if !av1_parse_av1c(extra, seq) { return VideoError.InvalidHeader; }
    if seq.bit_depth != 8 && seq.bit_depth != 10 { return VideoError.UnsupportedFormat; }
    dec.seq = seq;
    return VideoError.Ok;
}

fn av1_dec_slot_in_dpb(dec: const Av1Decoder&, slot: i64) -> bool {
    for i in 8 {
        if dec.ref_frame_map[i] == (slot as! i32) { return true; }
    }
    return false;
}

fn av1_dec_pick_slot(dec: const Av1Decoder&, avoid: i64) -> i64 {
    for s in 0..AV1_POOL_SLOTS {
        if s != avoid && !av1_dec_slot_in_dpb(dec, s) { return s; }
    }
    return if avoid == 0 { 1 } else { 0 };
}

fn av1_dec_copy_rows_desc(
    buf:        u8[:],
    src_base:   i64,
    dst_base:   i64,
    old_stride: i64,
    new_stride: i64,
    rows:       i64,
    row_w:      i64,
) {
    guard rows > 0 && row_w > 0 && old_stride >= 0 && new_stride >= 0 else { return; }
    guard src_base >= 0 && dst_base >= 0 else { return; }
    let max_src = src_base + (rows - 1) * old_stride + row_w;
    let max_dst = dst_base + (rows - 1) * new_stride + row_w;
    guard max_src <= buf.len && max_dst <= buf.len else { return; }
    for ry in 0..rows {
        let y = rows - 1 - ry;
        let srow = src_base + y * old_stride;
        let drow = dst_base + y * new_stride;
        for rx in 0..row_w {
            let x = row_w - 1 - rx;
            buf[drow + x] = buf[srow + x];
        }
    }
}

fn av1_dec_copy_rows_desc_u16(
    buf:        u16[:],
    src_base:   i64,
    dst_base:   i64,
    old_stride: i64,
    new_stride: i64,
    rows:       i64,
    row_w:      i64,
) {
    guard rows > 0 && row_w > 0 && old_stride >= 0 && new_stride >= 0 else { return; }
    guard src_base >= 0 && dst_base >= 0 else { return; }
    let max_src = src_base + (rows - 1) * old_stride + row_w;
    let max_dst = dst_base + (rows - 1) * new_stride + row_w;
    guard max_src <= buf.len && max_dst <= buf.len else { return; }
    for ry in 0..rows {
        let y = rows - 1 - ry;
        let srow = src_base + y * old_stride;
        let drow = dst_base + y * new_stride;
        for rx in 0..row_w {
            let x = row_w - 1 - rx;
            buf[drow + x] = buf[srow + x];
        }
    }
}

fn av1_dec_repack_slot_eligible(dec: const Av1Decoder&, w: const Av1TileWork&, s: i64, is_16: bool) -> bool {
    guard s >= 0 && s < AV1_POOL_SLOTS else { return false; }
    if !dec.pool_refs[s].valid || s == w.cur_slot || s == w.sr_slot { return false; }
    let match_bd = if is_16 { dec.slot_bit_depth[s] > 8 } else { dec.slot_bit_depth[s] <= 8 };
    return match_bd && av1_dec_slot_in_dpb(dec, s);
}

fn av1_dec_repack_y_slot(dec: const Av1Decoder&, w: Av1TileWork&, s: i64, old_cap: i64, old_stride: i64, is_16: bool) {
    if !av1_dec_repack_slot_eligible(dec, w, s, is_16) { return; }
    let meta = dec.pool_refs[s];
    let rw = meta.width as! i64;
    let rh = meta.height as! i64;
    if rw <= 0 || rh <= 0 { return; }
    if is_16 {
        av1_dec_copy_rows_desc_u16(w.pool_y16[..], s * old_cap, s * w.slot_cap_y, old_stride, w.y_stride, rh, rw);
    } else {
        av1_dec_copy_rows_desc(w.pool_y[..], s * old_cap, s * w.slot_cap_y, old_stride, w.y_stride, rh, rw);
    }
}

fn av1_dec_repack_y(dec: const Av1Decoder&, w: Av1TileWork&, old_cap: i64, old_stride: i64, is_16: bool) {
    for i in 0..AV1_POOL_SLOTS {
        av1_dec_repack_y_slot(dec, w, AV1_POOL_SLOTS - 1 - i, old_cap, old_stride, is_16);
    }
}

fn av1_dec_repack_uv_slot(dec: const Av1Decoder&, w: Av1TileWork&, s: i64, old_cap: i64, old_stride: i64, is_16: bool) {
    if !av1_dec_repack_slot_eligible(dec, w, s, is_16) || dec.slot_mono[s] { return; }
    let meta = dec.pool_refs[s];
    let cw = ((meta.width + dec.slot_ss_hor[s]) >> (dec.slot_ss_hor[s] as! u32)) as! i64;
    let ch = ((meta.height + dec.slot_ss_ver[s]) >> (dec.slot_ss_ver[s] as! u32)) as! i64;
    if cw <= 0 || ch <= 0 { return; }
    if is_16 {
        av1_dec_copy_rows_desc_u16(w.pool_u16[..], s * old_cap, s * w.slot_cap_uv, old_stride, w.uv_stride, ch, cw);
        av1_dec_copy_rows_desc_u16(w.pool_v16[..], s * old_cap, s * w.slot_cap_uv, old_stride, w.uv_stride, ch, cw);
    } else {
        av1_dec_copy_rows_desc(w.pool_u[..], s * old_cap, s * w.slot_cap_uv, old_stride, w.uv_stride, ch, cw);
        av1_dec_copy_rows_desc(w.pool_v[..], s * old_cap, s * w.slot_cap_uv, old_stride, w.uv_stride, ch, cw);
    }
}

fn av1_dec_repack_uv(dec: const Av1Decoder&, w: Av1TileWork&, old_cap: i64, old_stride: i64, is_16: bool) {
    for i in 0..AV1_POOL_SLOTS {
        av1_dec_repack_uv_slot(dec, w, AV1_POOL_SLOTS - 1 - i, old_cap, old_stride, is_16);
    }
}

fn av1_dec_repack_seg(dec: const Av1Decoder&, w: Av1TileWork&, old_cap: i64, new_cap: i64) {
    let copy_len = av1_imax64(0, av1_imin64(old_cap, new_cap));
    guard copy_len > 0 else { return; }
    for si in 0..AV1_POOL_SLOTS {
        let s = AV1_POOL_SLOTS - 1 - si;
        if !dec.slot_has_seg[s] || !av1_dec_slot_in_dpb(dec, s) { continue; }
        let src = s * old_cap;
        let dst = s * new_cap;
        guard src >= 0 && dst >= 0 && src + copy_len <= w.seg_slots.len && dst + copy_len <= w.seg_slots.len else { continue; }
        for k in 0..copy_len {
            let i = copy_len - 1 - k;
            w.seg_slots[dst + i] = w.seg_slots[src + i];
        }
    }
}

fn av1_dec_ensure_scratch_8(w: Av1TileWork&, cap_y: i64, cap_uv: i64) {
    if w.post_lf_y.len < cap_y { w.post_lf_y.resize(cap_y, 0); }
    if w.pre_lr_y.len < cap_y { w.pre_lr_y.resize(cap_y, 0); }
    if !w.has_chroma { return; }
    if w.post_lf_u.len < cap_uv { w.post_lf_u.resize(cap_uv, 0); }
    if w.post_lf_v.len < cap_uv { w.post_lf_v.resize(cap_uv, 0); }
    if w.pre_lr_u.len < cap_uv { w.pre_lr_u.resize(cap_uv, 0); }
    if w.pre_lr_v.len < cap_uv { w.pre_lr_v.resize(cap_uv, 0); }
}

fn av1_dec_ensure_scratch_u16(w: Av1TileWork&, cap_y: i64, cap_uv: i64) {
    if w.post_lf_y16.len < cap_y { w.post_lf_y16.resize(cap_y, 0); }
    if w.pre_lr_y16.len < cap_y { w.pre_lr_y16.resize(cap_y, 0); }
    if !w.has_chroma { return; }
    if w.post_lf_u16.len < cap_uv { w.post_lf_u16.resize(cap_uv, 0); }
    if w.post_lf_v16.len < cap_uv { w.post_lf_v16.resize(cap_uv, 0); }
    if w.pre_lr_u16.len < cap_uv { w.pre_lr_u16.resize(cap_uv, 0); }
    if w.pre_lr_v16.len < cap_uv { w.pre_lr_v16.resize(cap_uv, 0); }
}

fn av1_dec_ensure_scratch(w: Av1TileWork&, cap_y: i64, cap_uv: i64) {
    if w.bd > 8 {
        av1_dec_ensure_scratch_u16(w, cap_y, cap_uv);
    } else {
        av1_dec_ensure_scratch_8(w, cap_y, cap_uv);
    }
}

fn av1_dec_clear_rect_u8(buf: u8[:], base: i64, stride: i64, x0: i64, cnt: i64, y0: i64, y1: i64, val: u8) {
    for y in y0..y1 {
        let off = base + y * stride + x0;
        if off >= 0 && off + cnt <= buf.len { av1_fill_u8(buf, off, cnt, val); }
    }
}

fn av1_dec_clear_border_u8(buf: u8[:], base: i64, stride: i64, x0: i64, x1: i64, y0: i64, y1: i64, val: u8) {
    if x1 > x0 && y0 > 0 { av1_dec_clear_rect_u8(buf, base, stride, x0, x1 - x0, 0, y0, val); }
    if y1 > y0 && x1 > 0 { av1_dec_clear_rect_u8(buf, base, stride, 0, x1, y0, y1, val); }
}

fn av1_dec_clear_rect_u16(buf: u16[:], base: i64, stride: i64, x0: i64, cnt: i64, y0: i64, y1: i64, val: u16) {
    for y in y0..y1 {
        let off = base + y * stride + x0;
        if off >= 0 && off + cnt <= buf.len { av1_fill_u16(buf, off, cnt, val); }
    }
}

fn av1_dec_clear_border_u16(buf: u16[:], base: i64, stride: i64, x0: i64, x1: i64, y0: i64, y1: i64, val: u16) {
    if x1 > x0 && y0 > 0 { av1_dec_clear_rect_u16(buf, base, stride, x0, x1 - x0, 0, y0, val); }
    if y1 > y0 && x1 > 0 { av1_dec_clear_rect_u16(buf, base, stride, 0, x1, y0, y1, val); }
}

fn av1_dec_clear_cur_slot(w: Av1TileWork&, slot: i64, y_rows: i64, uv_rows: i64) {
    let _ = y_rows;
    let _ = uv_rows;
    let yw0: i64 = (w.w4 as! i64) * 4;
    let yw1: i64 = (w.bw as! i64) * 4;
    let yh0: i64 = (w.h4 as! i64) * 4;
    let yh1: i64 = (w.bh as! i64) * 4;
    if yw1 <= yw0 && yh1 <= yh0 { return; }
    let cw0 = (yw0 + w.ss_hor) >> (w.ss_hor as! u32);
    let cw1 = (yw1 + w.ss_hor) >> (w.ss_hor as! u32);
    let ch0 = (yh0 + w.ss_ver) >> (w.ss_ver as! u32);
    let ch1 = (yh1 + w.ss_ver) >> (w.ss_ver as! u32);
    if w.bd > 8 {
        av1_dec_clear_border_u16(w.pool_y16[..], slot * w.slot_cap_y, w.y_stride, yw0, yw1, yh0, yh1, 0);
        if !w.has_chroma || w.slot_cap_uv <= 0 { return; }
        let mid_uv: u16 = (1 << ((w.bd - 1) as! u32)) as! u16;
        av1_dec_clear_border_u16(w.pool_u16[..], slot * w.slot_cap_uv, w.uv_stride, cw0, cw1, ch0, ch1, mid_uv);
        av1_dec_clear_border_u16(w.pool_v16[..], slot * w.slot_cap_uv, w.uv_stride, cw0, cw1, ch0, ch1, mid_uv);
        return;
    }
    av1_dec_clear_border_u8(w.pool_y[..], slot * w.slot_cap_y, w.y_stride, yw0, yw1, yh0, yh1, 0);
    if !w.has_chroma || w.slot_cap_uv <= 0 { return; }
    av1_dec_clear_border_u8(w.pool_u[..], slot * w.slot_cap_uv, w.uv_stride, cw0, cw1, ch0, ch1, 128);
    av1_dec_clear_border_u8(w.pool_v[..], slot * w.slot_cap_uv, w.uv_stride, cw0, cw1, ch0, ch1, 128);
}

fn av1_dec_grow_y_pool_8(dec: const Av1Decoder&, w: Av1TileWork&, old_cap: i64, old_ys: i64, new_cap: i64) {
    if w.bd > 8 && w.pool_y.len == 0 { return; }
    let had = w.pool_y.len > 0;
    w.pool_y.resize(AV1_POOL_SLOTS * new_cap, 0);
    if old_cap > 0 && had { av1_dec_repack_y(dec, w, old_cap, old_ys, false); }
}

fn av1_dec_grow_y_pool_16(dec: const Av1Decoder&, w: Av1TileWork&, old_cap: i64, old_ys: i64, new_cap: i64) {
    if w.bd <= 8 && w.pool_y16.len == 0 { return; }
    let had = w.pool_y16.len > 0;
    w.pool_y16.resize(AV1_POOL_SLOTS * new_cap, 0);
    if old_cap > 0 && had { av1_dec_repack_y(dec, w, old_cap, old_ys, true); }
}

fn av1_dec_ensure_y_pool(dec: const Av1Decoder&, w: Av1TileWork&, max_w: i64, h: i64) {
    let new_ys = av1_imax64(w.y_stride, av1_dec_align64(max_w));
    let new_cap_y = av1_imax64(w.slot_cap_y, new_ys * av1_dec_align64(h));
    if new_cap_y > w.slot_cap_y || new_ys > w.y_stride {
        let old_cap_y = w.slot_cap_y;
        let old_ys = w.y_stride;
        w.y_stride = new_ys;
        w.slot_cap_y = new_cap_y;
        av1_dec_grow_y_pool_8(dec, w, old_cap_y, old_ys, new_cap_y);
        av1_dec_grow_y_pool_16(dec, w, old_cap_y, old_ys, new_cap_y);
        return;
    }
    let need = AV1_POOL_SLOTS * w.slot_cap_y;
    if w.bd > 8 && w.pool_y16.len < need { w.pool_y16.resize(need, 0); }
    if w.bd <= 8 && w.pool_y.len < need { w.pool_y.resize(need, 0); }
}

fn av1_dec_grow_uv_pool_8(dec: const Av1Decoder&, w: Av1TileWork&, old_cap: i64, old_uvs: i64, new_cap: i64) {
    if w.bd > 8 && w.pool_u.len == 0 { return; }
    let had = w.pool_u.len > 0;
    w.pool_u.resize(AV1_POOL_SLOTS * new_cap, 0);
    w.pool_v.resize(AV1_POOL_SLOTS * new_cap, 0);
    if old_cap > 0 && had { av1_dec_repack_uv(dec, w, old_cap, old_uvs, false); }
}

fn av1_dec_grow_uv_pool_16(dec: const Av1Decoder&, w: Av1TileWork&, old_cap: i64, old_uvs: i64, new_cap: i64) {
    if w.bd <= 8 && w.pool_u16.len == 0 { return; }
    let had = w.pool_u16.len > 0;
    w.pool_u16.resize(AV1_POOL_SLOTS * new_cap, 0);
    w.pool_v16.resize(AV1_POOL_SLOTS * new_cap, 0);
    if old_cap > 0 && had { av1_dec_repack_uv(dec, w, old_cap, old_uvs, true); }
}

fn av1_dec_ensure_uv_pool(dec: const Av1Decoder&, w: Av1TileWork&, max_w: i64, h: i64) {
    if !w.has_chroma { return; }
    let cw = (max_w + w.ss_hor) >> (w.ss_hor as! u32);
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    let new_uvs = av1_imax64(w.uv_stride, av1_dec_align64(cw));
    let new_cap_uv = av1_imax64(w.slot_cap_uv, new_uvs * av1_dec_align64(ch));
    if new_cap_uv > w.slot_cap_uv || new_uvs > w.uv_stride {
        let old_cap_uv = w.slot_cap_uv;
        let old_uvs = w.uv_stride;
        w.uv_stride = new_uvs;
        w.slot_cap_uv = new_cap_uv;
        av1_dec_grow_uv_pool_8(dec, w, old_cap_uv, old_uvs, new_cap_uv);
        av1_dec_grow_uv_pool_16(dec, w, old_cap_uv, old_uvs, new_cap_uv);
        return;
    }
    let need = AV1_POOL_SLOTS * w.slot_cap_uv;
    if w.bd > 8 && w.pool_u16.len < need {
        w.pool_u16.resize(need, 0);
        w.pool_v16.resize(need, 0);
    }
    if w.bd <= 8 && w.pool_u.len < need {
        w.pool_u.resize(need, 0);
        w.pool_v.resize(need, 0);
    }
}

fn av1_dec_ensure_pool(dec: const Av1Decoder&, w: Av1TileWork&, hdr: const Av1FrameHeader&) {
    let max_w = av1_imax(hdr.width[0], hdr.width[1]) as! i64;
    let h = hdr.height as! i64;
    av1_dec_ensure_y_pool(dec, w, max_w, h);
    av1_dec_ensure_uv_pool(dec, w, max_w, h);
    av1_dec_ensure_scratch(w, w.slot_cap_y, w.slot_cap_uv);
    let y_rows = av1_dec_align64(hdr.height);
    let uv_rows = av1_dec_align64((h + w.ss_ver) >> (w.ss_ver as! u32));
    av1_dec_clear_cur_slot(w, w.cur_slot, y_rows, uv_rows);
}

fn av1_dec_setup_inter_ref(dec: const Av1Decoder&, w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: Av1FrameHeader&, i: i64) -> bool {
    let w0 = hdr.width[0];
    let h0 = hdr.height;
    let ridx = hdr.refidx[i];
    guard ridx >= 0 && ridx < 8 && dec.dpb_refs[ridx].valid else { return false; }
    let pslot = dec.ref_frame_map[ridx];
    guard pslot >= 0 && pslot < AV1_POOL_SLOTS && dec.pool_refs[pslot].valid else { return false; }
    let rw = dec.dpb_refs[ridx].width;
    let rh = dec.dpb_refs[ridx].height;
    guard 2 * w0 >= rw && 2 * h0 >= rh && w0 <= rw * 16 && h0 <= rh * 16 else { return false; }
    guard dec.slot_bit_depth[pslot] == seq.bit_depth && dec.slot_mono[pslot] == seq.monochrome else { return false; }
    guard seq.monochrome || (dec.slot_ss_hor[pslot] == seq.ss_hor && dec.slot_ss_ver[pslot] == seq.ss_ver) else { return false; }
    w.ref_slot[i] = pslot;
    w.ref_poc[i] = dec.dpb_refs[ridx].frame_offset;
    if w0 != rw || h0 != rh {
        let sx = ((rw << 14) + (w0 >> 1)) / w0;
        let sy = ((rh << 14) + (h0 >> 1)) / h0;
        w.ref_scale_x[i] = sx;
        w.ref_step_x[i] = (sx + 8) >> 4;
        w.ref_scale_y[i] = sy;
        w.ref_step_y[i] = (sy + 8) >> 4;
    }
    w.gmv_warp_allow[i] = hdr.gmv[i].wm_type > AV1_WM_TRANSLATION &&
        !hdr.force_integer_mv && !av1_get_shear_params(hdr.gmv[i]) && w.ref_scale_x[i] == 0;
    return true;
}

fn av1_dec_init_ref_geom(dec: const Av1Decoder&, w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: Av1FrameHeader&) -> bool {
    let is_inter = hdr.frame_type == AV1_FRAME_INTER || hdr.frame_type == AV1_FRAME_SWITCH;
    for i in 7 {
        w.ref_slot[i] = -1;
        w.ref_poc[i] = 0;
        w.ref_scale_x[i] = 0;
        w.ref_step_x[i] = 0;
        w.ref_scale_y[i] = 0;
        w.ref_step_y[i] = 0;
        w.gmv_warp_allow[i] = false;
    }
    if !is_inter { return true; }
    for i in 7 {
        if !av1_dec_setup_inter_ref(dec, w, seq, hdr, i) { return false; }
    }
    return true;
}

fn av1_dec_jnt_weight_pair(bits: i32, cur_poc: i32, p0: i32, p1: i32) -> i32 {
    let d1 = av1_imin(av1_iabs(av1_get_poc_diff(bits, p0, cur_poc)), 31);
    let d0 = av1_imin(av1_iabs(av1_get_poc_diff(bits, p1, cur_poc)), 31);
    let order: i64    = if d0 <= d1 { 1 } else { 0 };
    let qdw:   i32[6] = [2, 3, 2, 5, 2, 7];
    let qdl:   i32[8] = [9, 7, 11, 5, 12, 4, 13, 3];
    var k: i64 = 0;
    while k < 3 {
        let lhs = d0 * qdw[k * 2 + order];
        let rhs = d1 * qdw[k * 2 + 1 - order];
        if (d0 > d1 && lhs < rhs) || (d0 <= d1 && lhs > rhs) { break; }
        k += 1;
    }
    return qdl[k * 2 + order];
}

fn av1_dec_init_jnt_weights(w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&) {
    for i in 64 { w.jnt_weights[i] = 8; }
    if hdr.frame_type == AV1_FRAME_KEY || hdr.frame_type == AV1_FRAME_INTRA || !hdr.switchable_comp_refs { return; }
    for i in 0..7 {
        for j in (i + 1)..7 {
            let wt = av1_dec_jnt_weight_pair(seq.order_hint_n_bits, hdr.frame_offset, w.ref_poc[i], w.ref_poc[j]);
            w.jnt_weights[i * 8 + j] = wt;
        }
    }
}

fn av1_dec_load_prev_seg(dec: const Av1Decoder&, w: Av1TileWork&, hdr: const Av1FrameHeader&, seg_need: i64) {
    w.prev_seg.clear();
    if !hdr.seg.enabled || hdr.primary_ref_frame == 7 { return; }
    if !hdr.seg.temporal && hdr.seg.update_map { return; }
    let ridx = hdr.refidx[hdr.primary_ref_frame];
    if ridx < 0 || ridx >= 8 { return; }
    let pslot = dec.ref_frame_map[ridx];
    if pslot < 0 || !dec.slot_has_seg[pslot] { return; }
    let pbw = ((dec.slot_coded_w[pslot] + 7) >> 3) << 1;
    let pbh = ((dec.slot_coded_h[pslot] + 7) >> 3) << 1;
    if pbw != w.bw || pbh != w.bh { return; }
    w.prev_seg.resize(seg_need, 0);
    let sbase = pslot * w.seg_cap;
    for i in 0..seg_need { w.prev_seg[i] = w.seg_slots[sbase + i]; }
}

fn av1_dec_setup_segmap(dec: const Av1Decoder&, w: Av1TileWork&, hdr: const Av1FrameHeader&) {
    let seg_need = w.b4_stride * 32 * w.sb128h;
    if hdr.seg.enabled && seg_need > w.seg_cap {
        let old_cap = w.seg_cap;
        w.seg_slots.resize(AV1_POOL_SLOTS * seg_need, 0);
        if old_cap > 0 { av1_dec_repack_seg(dec, w, old_cap, seg_need); }
        w.seg_cap = seg_need;
    }
    av1_dec_load_prev_seg(dec, w, hdr, seg_need);
    if !hdr.seg.enabled {
        w.cur_seg.clear();
        return;
    }
    w.cur_seg.resize(seg_need, 0);
    if !hdr.seg.update_map && w.prev_seg.len == seg_need {
        for i in 0..seg_need { w.cur_seg[i] = w.prev_seg[i]; }
    } else {
        av1_fill_u8(w.cur_seg[..], 0, seg_need, 0);
    }
}

fn av1_dec_setup_cdf_and_lf(dec: const Av1Decoder&, w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&) -> bool {
    if hdr.primary_ref_frame == 7 {
        av1_cdf_init_static(w.in_cdf, hdr.quant.yac);
    } else {
        let ridx = hdr.refidx[hdr.primary_ref_frame];
        guard ridx >= 0 && ridx < 8 && dec.dpb_refs[ridx].valid else { return false; }
        let pslot = dec.ref_frame_map[ridx];
        guard pslot >= 0 && pslot < AV1_POOL_SLOTS else { return false; }
        w.in_cdf = w.slot_cdf[pslot];
    }
    w.out_cdf = w.in_cdf;
    av1_init_quant_tables_bd(hdr, hdr.quant.yac, seq.bit_depth, w.dq_frame[..]);
    let zero_dlf: i32[4] = [0; 4];
    av1_calc_lf_values(w.lflvl_frame[..], hdr, zero_dlf);
    if w.lf_sharpness != hdr.lf.sharpness {
        av1_lf_calc_eih(w.lf_lut, hdr.lf.sharpness);
        w.lf_sharpness = hdr.lf.sharpness;
    }
    var rp: i32 = 0;
    if seq.restoration {
        for p in 0..3 {
            if (p == 0 || w.has_chroma) && hdr.lr.rest_type[p] != 0 { rp |= 1 << (p as! u32); }
        }
    }
    w.restore_planes = rp;
    return true;
}

fn av1_dec_set_frame_dims(w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&) {
    w.w4 = (hdr.width[0] + 3) >> 2;
    w.h4 = (hdr.height + 3) >> 2;
    w.bw = ((hdr.width[0] + 7) >> 3) << 1;
    w.bh = ((hdr.height + 7) >> 3) << 1;
    w.sb_shift = if seq.sb128 { 5 } else { 4 };
    w.sb_step = if seq.sb128 { 32 } else { 16 };
    w.sb128w = (hdr.width[0] + 127) >> 7;
    w.sb128h = (hdr.height + 127) >> 7;
    w.sbh = if seq.sb128 { w.sb128h } else { (hdr.height + 63) >> 6 };
    w.sr_sb128w = (hdr.width[1] + 127) >> 7;
    w.b4_stride = (w.sb128w as! i64) * 32;
    w.ss_hor = if seq.monochrome { 1 } else { seq.ss_hor };
    w.ss_ver = if seq.monochrome { 1 } else { seq.ss_ver };
    w.has_chroma = !seq.monochrome;
}

fn av1_dec_reset_filter_masks(w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, n_lf: i64, n_lr: i64, need_lvl: i64) {
    let lf_on = hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0;
    if (lf_on || av1_dec_cdef_active(seq, hdr)) && n_lf > 0 && n_lf <= w.lf_masks.len {
        fill(w.lf_masks[..n_lf], Av1Filter {});
    }
    let lr_on = seq.restoration && (hdr.lr.rest_type[0] != 0 || hdr.lr.rest_type[1] != 0 || hdr.lr.rest_type[2] != 0);
    if lr_on && n_lr > 0 && n_lr <= w.lr_masks.len {
        fill(w.lr_masks[..n_lr], Av1Restoration {});
    }
    if lf_on && need_lvl > 0 { simd_zero_u8(w.lf_level[0..need_lvl]); }
}

fn av1_dec_alloc_frame_buffers(w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&) {
    av1_dec_set_frame_dims(w, seq, hdr);
    let n_actx = (hdr.tiling.rows as! i64) * w.sb128w;
    if w.a_ctx.len < n_actx { w.a_ctx.resize(n_actx, Av1BlockCtx {}); }
    let n_tiles = (hdr.tiling.cols * hdr.tiling.rows) as! i64;
    if w.ts.len < n_tiles { w.ts.resize(n_tiles, Av1TileState {}); }
    let n_lf = (w.sb128w as! i64) * w.sb128h;
    if w.lf_masks.len < n_lf { w.lf_masks.resize(n_lf, Av1Filter {}); }
    let n_lr = (w.sb128h as! i64) * w.sr_sb128w;
    if w.lr_masks.len < n_lr { w.lr_masks.resize(n_lr, Av1Restoration {}); }
    let need_lvl = w.b4_stride * w.sb128h * 32 * 4;
    if w.lf_level.len < need_lvl { w.lf_level.resize(need_lvl, 0); }
    av1_dec_reset_filter_masks(w, seq, hdr, n_lf, n_lr, need_lvl);
    let align_h = (w.bh + 31) & ~31;
    let need_re_y = align_h * hdr.tiling.cols;
    if w.tx_lpf_re_y.len < need_re_y { w.tx_lpf_re_y.resize(need_re_y, 2); }
    let need_re_uv = (align_h >> (w.ss_ver as! u32)) * hdr.tiling.cols;
    if w.tx_lpf_re_uv.len < need_re_uv { w.tx_lpf_re_uv.resize(need_re_uv, 1); }
}

fn av1_dec_prepare_frame(dec: Av1Decoder&, w: Av1TileWork&, rf: Av1RefMvFrame&) -> VideoError {
    let w0 = dec.hdr.width[0] as! i64;
    let w1 = dec.hdr.width[1] as! i64;
    let h0 = dec.hdr.height as! i64;
    guard w0 > 0 && w1 > 0 && h0 > 0 && w1 <= MAX_VIDEO_WIDTH && h0 <= MAX_VIDEO_HEIGHT && w1 * h0 <= MAX_VIDEO_PIXELS else {
        return VideoError.InvalidDimensions;
    }
    let _, ok_fmt = av1_dec_pixel_format(dec.seq.monochrome, dec.seq.ss_hor, dec.seq.ss_ver);
    if (dec.seq.bit_depth != 8 && dec.seq.bit_depth != 10) || !ok_fmt { return VideoError.UnsupportedFormat; }
    w.cur_slot = av1_dec_pick_slot(dec, -1);
    w.sr_slot = if dec.hdr.width[0] == dec.hdr.width[1] { w.cur_slot } else { av1_dec_pick_slot(dec, w.cur_slot) };
    if !av1_dec_init_ref_geom(dec, w, dec.seq, dec.hdr) { return VideoError.CorruptedBitstream; }
    w.bd = dec.seq.bit_depth;
    fill(w.cf[..], 0);
    av1_dec_alloc_frame_buffers(w, dec.seq, dec.hdr);
    av1_dec_ensure_pool(dec, w, dec.hdr);
    av1_dec_setup_segmap(dec, w, dec.hdr);
    if !av1_dec_setup_cdf_and_lf(dec, w, dec.seq, dec.hdr) { return VideoError.CorruptedBitstream; }
    av1_dec_init_jnt_weights(w, dec.seq, dec.hdr);
    dec.pool_refs[w.cur_slot] = Av1RefMeta { valid: true, width: dec.hdr.width[0], height: dec.hdr.height };
    dec.slot_mono[w.cur_slot] = dec.seq.monochrome;
    dec.slot_ss_hor[w.cur_slot] = dec.seq.ss_hor;
    dec.slot_ss_ver[w.cur_slot] = dec.seq.ss_ver;
    dec.slot_bit_depth[w.cur_slot] = dec.seq.bit_depth;
    let rp_stride: i64 = ((dec.hdr.width[0] + 127) & ~127) >> 3;
    let new_flen = rp_stride * ((dec.hdr.height + 7) >> 3);
    if new_flen > rf.rp_frame_len {
        for i in 8 { dec.dpb_has_tmv[i] = false; }
    }
    av1_refmvs_init_frame(rf, dec.seq, dec.hdr, dec.dpb_refs[..], dec.dpb_has_tmv, 8);
    dec.have_hdr = true;
    dec.tiles_got = 0;
    dec.n_tiles_exp = dec.hdr.tiling.cols * dec.hdr.tiling.rows;
    return VideoError.Ok;
}

fn av1_dec_read_le(src: const u8[:], pos: i64, n_bytes: i32) -> i64 {
    var v: i64 = 0;
    for k in 0..n_bytes {
        v |= (src[pos + k] as! i64) << ((k * 8) as! u32);
    }
    return v;
}

fn av1_dec_parse_tile_grp_spans(dec: Av1Decoder&, w: Av1TileWork&, pkt: const u8[:], start_byte: i64, end_byte: i64) -> bool {
    var pos = start_byte;
    let tg0 = dec.hdr.tile_grp_start;
    let tg1 = dec.hdr.tile_grp_end;
    guard tg0 == dec.tiles_got && tg1 >= tg0 && tg1 < dec.n_tiles_exp else { return false; }
    for tg in tg0..(tg1 + 1) {
        if tg < (tg1 as! i64) {
            let nb = dec.hdr.tiling.n_bytes as! i64;
            guard pos + nb <= end_byte else { return false; }
            let tsz = av1_dec_read_le(pkt, pos, dec.hdr.tiling.n_bytes) + 1;
            pos += nb;
            guard tsz > 0 && pos + tsz <= end_byte else { return false; }
            w.ts[tg].data_start = pos;
            w.ts[tg].data_end = pos + tsz;
            pos += tsz;
        } else {
            guard pos < end_byte else { return false; }
            w.ts[tg].data_start = pos;
            w.ts[tg].data_end = end_byte;
        }
    }
    dec.tiles_got += (tg1 - tg0 + 1);
    return true;
}

fn av1_dec_sbrow_cols(dec: const Av1Decoder&, w: Av1TileWork&, rf: Av1RefMvFrame&, wm: const Av1WedgeMaster&, pkt: const u8[:], tr: i32, sby: i32) -> bool {
    w.by = sby << w.sb_shift;
    if dec.hdr.use_ref_frame_mvs {
        av1_refmvs_load_tmvs(rf, 0, w.bw >> 1, w.by >> 1, (w.by + w.sb_step) >> 1);
    }
    let rt_pre = w.rt;
    for tc in 0..dec.hdr.tiling.cols {
        w.rt = rt_pre;
        let tidx = (tr as! i64) * dec.hdr.tiling.cols + tc;
        let d0 = w.ts[tidx].data_start;
        let d1 = w.ts[tidx].data_end;
        var cur_ts = w.ts[tidx];
        let err_tile = av1_decode_tile_sbrow(w, cur_ts, rf, wm, dec.seq, dec.hdr, dec.pool_refs[..], pkt[d0..d1]);
        w.ts[tidx] = cur_ts;
        if err_tile { return true; }
    }
    return false;
}

fn av1_dec_init_tile_frame(dec: const Av1Decoder&, w: Av1TileWork&, pkt: const u8[:]) {
    for tr in 0..dec.hdr.tiling.rows {
        for tc in 0..dec.hdr.tiling.cols {
            let tidx = tr * (dec.hdr.tiling.cols as! i64) + tc;
            av1_setup_tile(w, w.ts[tidx], dec.hdr, pkt, tr, tc);
        }
    }
    let is_key_or_intra = dec.hdr.frame_type == AV1_FRAME_KEY || dec.hdr.frame_type == AV1_FRAME_INTRA;
    for tr in 0..dec.hdr.tiling.rows {
        for c in 0..w.sb128w {
            av1_reset_block_ctx(w.a_ctx[tr * (w.sb128w as! i64) + c], is_key_or_intra);
        }
    }
}

fn av1_dec_decode_tiles(dec: const Av1Decoder&, w: Av1TileWork&, rf: Av1RefMvFrame&, wm: const Av1WedgeMaster&, pkt: const u8[:]) -> bool {
    av1_dec_init_tile_frame(dec, w, pkt);
    let nt = (dec.hdr.tiling.rows as! i64) * dec.hdr.tiling.cols;
    for tidx in 0..nt {
        var cur_ts = w.ts[tidx];
        let err = av1_decode_tile(w, cur_ts, rf, wm, dec.seq, dec.hdr, dec.pool_refs[..], pkt);
        if tidx == dec.hdr.tiling.context_update { w.ts[tidx] = cur_ts; }
        if err { return false; }
    }
    return true;
}

fn av1_dec_fix_tile_col_edges(w: Av1TileWork&, hdr: const Av1FrameHeader&, lf_uv: bool) {
    let align_h = ((w.bh as! i64) + 31) & ~31;
    for tc in 1..hdr.tiling.cols {
        let col_bx4 = hdr.tiling.col_start_sb[tc] << w.sb_shift;
        if col_bx4 >= w.bw { continue; }
        let sb128_x = (col_bx4 >> 5) as! i64;
        let bx4 = col_bx4 & 31;
        let cbx4 = bx4 >> (w.ss_hor as! u32);
        for sby128 in 0..w.sb128h {
            let y_e = av1_imin(32, w.bh - sby128 * 32);
            let off_y = align_h * (tc - 1) + sby128 * 32;
            let off_uv = (align_h >> (w.ss_ver as! u32)) * (tc - 1) + ((sby128 * 32) >> (w.ss_ver as! u32));
            av1_fix_tile_col_edge(w.lf_masks[sby128 * (w.sb128w as! i64) + sb128_x], bx4, cbx4, 0, y_e, w.tx_lpf_re_y[..], w.tx_lpf_re_uv[..], off_y, off_uv, w.ss_ver, lf_uv);
        }
    }
}

fn av1_dec_fix_tile_row_edges(w: Av1TileWork&, hdr: const Av1FrameHeader&, lf_uv: bool) {
    for tr in 1..hdr.tiling.rows {
        let row_by4 = hdr.tiling.row_start_sb[tr] << w.sb_shift;
        if row_by4 >= w.bh { continue; }
        let sb128_y = (row_by4 >> 5) as! i64;
        let by4 = row_by4 & 31;
        let cby4 = by4 >> (w.ss_ver as! u32);
        for sbx128 in 0..w.sb128w {
            let w4 = av1_imin(32, w.bw - sbx128 * 32);
            let a_off = (tr - 1) * w.sb128w + sbx128;
            av1_fix_tile_row_edge(w.lf_masks[sb128_y * w.sb128w + sbx128], by4, cby4, w4, w.a_ctx[a_off].tx_lpf_y[..], w.a_ctx[a_off].tx_lpf_uv[..], 0, 0, w.ss_hor, lf_uv);
        }
    }
}

fn av1_dec_fix_tile_edges(w: Av1TileWork&, hdr: const Av1FrameHeader&) {
    let lf_uv = w.has_chroma && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0);
    av1_dec_fix_tile_col_edges(w, hdr, lf_uv);
    av1_dec_fix_tile_row_edges(w, hdr, lf_uv);
}

fn av1_dec_cdef_active(seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&) -> bool {
    if !seq.cdef || hdr.all_lossless || hdr.allow_intrabc { return false; }
    let n: i64 = 1 << (hdr.cdef.n_bits as! u32);
    for k in 0..n {
        if hdr.cdef.y_strength[k] != 0 || hdr.cdef.uv_strength[k] != 0 { return true; }
    }
    return false;
}

fn av1_dec_copy_plane_rows(dst: u8[:], src: const u8[:], stride: i64, rows: i64) {
    let n = rows * stride;
    guard n > 0 && n <= dst.len && n <= src.len else { return; }
    simd_copy_u8(dst[0..n], src[0..n]);
}

fn av1_dec_copy_plane_rows_u16(dst: u16[:], src: const u16[:], stride: i64, rows: i64) {
    let n = rows * stride;
    guard n > 0 && n <= dst.len && n <= src.len else { return; }
    simd_copy_u16(dst[0..n], src[0..n]);
}

fn av1_dec_cdef_uv_active(w: const Av1TileWork&, hdr: const Av1FrameHeader&) -> bool {
    if !w.has_chroma { return false; }
    for k in 8 { if hdr.cdef.uv_strength[k] != 0 { return true; } }
    return false;
}

fn av1_dec_snapshot_slots(w: Av1TileWork&, slot: i64, dst_y: u8[:], dst_u: u8[:], dst_v: u8[:], h: i64, ch: i64, copy_uv: bool) {
    let off_y = slot * w.slot_cap_y;
    av1_dec_copy_plane_rows(dst_y, w.pool_y[off_y..], w.y_stride, h);
    if copy_uv && w.has_chroma {
        let off_uv = slot * w.slot_cap_uv;
        av1_dec_copy_plane_rows(dst_u, w.pool_u[off_uv..], w.uv_stride, ch);
        av1_dec_copy_plane_rows(dst_v, w.pool_v[off_uv..], w.uv_stride, ch);
    }
}

fn av1_dec_snapshot_slots_u16(w: Av1TileWork&, slot: i64, dst_y: u16[:], dst_u: u16[:], dst_v: u16[:], h: i64, ch: i64, copy_uv: bool) {
    let off_y = slot * w.slot_cap_y;
    av1_dec_copy_plane_rows_u16(dst_y, w.pool_y16[off_y..], w.y_stride, h);
    if copy_uv && w.has_chroma {
        let off_uv = slot * w.slot_cap_uv;
        av1_dec_copy_plane_rows_u16(dst_u, w.pool_u16[off_uv..], w.uv_stride, ch);
        av1_dec_copy_plane_rows_u16(dst_v, w.pool_v16[off_uv..], w.uv_stride, ch);
    }
}

fn av1_dec_snapshot_lr(w: Av1TileWork&, slot: i64, h: i64, ch: i64) {
    let rp = w.restore_planes;
    if (rp & 1) != 0 { av1_dec_copy_plane_rows(w.pre_lr_y[..], w.pool_y[slot * w.slot_cap_y..], w.y_stride, h); }
    if !w.has_chroma { return; }
    let off_uv = slot * w.slot_cap_uv;
    if (rp & 2) != 0 { av1_dec_copy_plane_rows(w.pre_lr_u[..], w.pool_u[off_uv..], w.uv_stride, ch); }
    if (rp & 4) != 0 { av1_dec_copy_plane_rows(w.pre_lr_v[..], w.pool_v[off_uv..], w.uv_stride, ch); }
}

fn av1_dec_snapshot_lr_u16(w: Av1TileWork&, slot: i64, h: i64, ch: i64) {
    let rp = w.restore_planes;
    if (rp & 1) != 0 { av1_dec_copy_plane_rows_u16(w.pre_lr_y16[..], w.pool_y16[slot * w.slot_cap_y..], w.y_stride, h); }
    if !w.has_chroma { return; }
    let off_uv = slot * w.slot_cap_uv;
    if (rp & 2) != 0 { av1_dec_copy_plane_rows_u16(w.pre_lr_u16[..], w.pool_u16[off_uv..], w.uv_stride, ch); }
    if (rp & 4) != 0 { av1_dec_copy_plane_rows_u16(w.pre_lr_v16[..], w.pool_v16[off_uv..], w.uv_stride, ch); }
}

fn av1_dec_lr_planes_8(
    lr:         Av1LrScratch&,
    y:          u8[:],
    u:          u8[:],
    v:          u8[:],
    pre_y:      const u8[:],
    pre_u:      const u8[:],
    pre_v:      const u8[:],
    post_y:     const u8[:],
    post_u:     const u8[:],
    post_v:     const u8[:],
    y_stride:   i64,
    uv_stride:  i64,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    lr_masks:   const Av1Restoration[:],
    sr_sb128w:  i32,
    sbh:        i32,
    ss_hor:     i32,
    ss_ver:     i32,
    has_chroma: bool,
    rp:         i32,
) {
    let w1 = hdr.width[1];
    let h = hdr.height;
    let cw1 = (w1 + ss_hor) >> (ss_hor as! u32);
    let ch = (h + ss_ver) >> (ss_ver as! u32);
    if (rp & 1) != 0 { av1_lr_frame(lr, y, pre_y, post_y, y_stride, w1, h, 0, 0, 0, seq.sb128, hdr, sr_sb128w, sbh, lr_masks); }
    if !has_chroma { return; }
    if (rp & 2) != 0 { av1_lr_frame(lr, u, pre_u, post_u, uv_stride, cw1, ch, 1, ss_hor, ss_ver, seq.sb128, hdr, sr_sb128w, sbh, lr_masks); }
    if (rp & 4) != 0 { av1_lr_frame(lr, v, pre_v, post_v, uv_stride, cw1, ch, 2, ss_hor, ss_ver, seq.sb128, hdr, sr_sb128w, sbh, lr_masks); }
}

fn av1_dec_lr_planes_u16(
    lr:         Av1LrScratch&,
    y:          u16[:],
    u:          u16[:],
    v:          u16[:],
    pre_y:      const u16[:],
    pre_u:      const u16[:],
    pre_v:      const u16[:],
    post_y:     const u16[:],
    post_u:     const u16[:],
    post_v:     const u16[:],
    y_stride:   i64,
    uv_stride:  i64,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    lr_masks:   const Av1Restoration[:],
    sr_sb128w:  i32,
    sbh:        i32,
    ss_hor:     i32,
    ss_ver:     i32,
    has_chroma: bool,
    rp:         i32,
    bd:         i32,
) {
    let w1 = hdr.width[1];
    let h = hdr.height;
    let cw1 = (w1 + ss_hor) >> (ss_hor as! u32);
    let ch = (h + ss_ver) >> (ss_ver as! u32);
    if (rp & 1) != 0 { av1_lr_frame_u16(lr, y, pre_y, post_y, y_stride, w1, h, 0, 0, 0, seq.sb128, hdr, sr_sb128w, sbh, lr_masks, bd); }
    if !has_chroma { return; }
    if (rp & 2) != 0 { av1_lr_frame_u16(lr, u, pre_u, post_u, uv_stride, cw1, ch, 1, ss_hor, ss_ver, seq.sb128, hdr, sr_sb128w, sbh, lr_masks, bd); }
    if (rp & 4) != 0 { av1_lr_frame_u16(lr, v, pre_v, post_v, uv_stride, cw1, ch, 2, ss_hor, ss_ver, seq.sb128, hdr, sr_sb128w, sbh, lr_masks, bd); }
}

fn av1_dec_run_lr_8(w: Av1TileWork&, lr: Av1LrScratch&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, slot: i64, same_post_lf: bool) {
    let h = hdr.height as! i64;
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    av1_dec_snapshot_lr(w, slot, h, ch);
    let sy = slot * w.slot_cap_y;
    let suv = if w.has_chroma { slot * w.slot_cap_uv } else { 0 };
    if same_post_lf {
        av1_dec_lr_planes_8(
            lr, w.pool_y[sy..], w.pool_u[suv..], w.pool_v[suv..],
            w.pre_lr_y[..], w.pre_lr_u[..], w.pre_lr_v[..],
            w.pre_lr_y[..], w.pre_lr_u[..], w.pre_lr_v[..],
            w.y_stride, w.uv_stride, seq, hdr, w.lr_masks[..],
            w.sr_sb128w, w.sbh, w.ss_hor, w.ss_ver, w.has_chroma, w.restore_planes,
        );
        return;
    }
    av1_dec_lr_planes_8(
        lr, w.pool_y[sy..], w.pool_u[suv..], w.pool_v[suv..],
        w.pre_lr_y[..], w.pre_lr_u[..], w.pre_lr_v[..],
        w.post_lf_y[..], w.post_lf_u[..], w.post_lf_v[..],
        w.y_stride, w.uv_stride, seq, hdr, w.lr_masks[..],
        w.sr_sb128w, w.sbh, w.ss_hor, w.ss_ver, w.has_chroma, w.restore_planes,
    );
}

fn av1_dec_run_lr_u16(w: Av1TileWork&, lr: Av1LrScratch&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, slot: i64, same_post_lf: bool) {
    let h = hdr.height as! i64;
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    av1_dec_snapshot_lr_u16(w, slot, h, ch);
    let sy = slot * w.slot_cap_y;
    let suv = if w.has_chroma { slot * w.slot_cap_uv } else { 0 };
    if same_post_lf {
        av1_dec_lr_planes_u16(
            lr, w.pool_y16[sy..], w.pool_u16[suv..], w.pool_v16[suv..],
            w.pre_lr_y16[..], w.pre_lr_u16[..], w.pre_lr_v16[..],
            w.pre_lr_y16[..], w.pre_lr_u16[..], w.pre_lr_v16[..],
            w.y_stride, w.uv_stride, seq, hdr, w.lr_masks[..],
            w.sr_sb128w, w.sbh, w.ss_hor, w.ss_ver, w.has_chroma, w.restore_planes, w.bd,
        );
        return;
    }
    av1_dec_lr_planes_u16(
        lr, w.pool_y16[sy..], w.pool_u16[suv..], w.pool_v16[suv..],
        w.pre_lr_y16[..], w.pre_lr_u16[..], w.pre_lr_v16[..],
        w.post_lf_y16[..], w.post_lf_u16[..], w.post_lf_v16[..],
        w.y_stride, w.uv_stride, seq, hdr, w.lr_masks[..],
        w.sr_sb128w, w.sbh, w.ss_hor, w.ss_ver, w.has_chroma, w.restore_planes, w.bd,
    );
}

fn av1_dec_run_lr(w: Av1TileWork&, lr: Av1LrScratch&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, slot: i64, same_post_lf: bool) {
    if w.bd > 8 {
        av1_dec_run_lr_u16(w, lr, seq, hdr, slot, same_post_lf);
        return;
    }
    av1_dec_run_lr_8(w, lr, seq, hdr, slot, same_post_lf);
}

fn av1_dec_copy_row_u8(dst: u8[:], src: const u8[:], stride: i64, row: i64, max_rows: i64) {
    if row < 0 || row >= max_rows { return; }
    let off = row * stride;
    guard off >= 0 && off + stride <= dst.len && off + stride <= src.len else { return; }
    simd_copy_u8(dst[off..(off + stride)], src[off..(off + stride)]);
}

fn av1_dec_copy_row_u16(dst: u16[:], src: const u16[:], stride: i64, row: i64, max_rows: i64) {
    if row < 0 || row >= max_rows { return; }
    let off = row * stride;
    guard off >= 0 && off + stride <= dst.len && off + stride <= src.len else { return; }
    simd_copy_u16(dst[off..(off + stride)], src[off..(off + stride)]);
}

fn av1_dec_copy_lr_bound_rows_8(dst: u8[:], src: const u8[:], stride: i64, ph: i32, cy: i32, sh: i32) {
    let ph64: i64 = ph;
    if cy > 0 {
        av1_dec_copy_row_u8(dst, src, stride, cy - 2, ph64);
        av1_dec_copy_row_u8(dst, src, stride, cy - 1, ph64);
    }
    if cy + sh < ph {
        av1_dec_copy_row_u8(dst, src, stride, cy + sh, ph64);
        av1_dec_copy_row_u8(dst, src, stride, av1_imin(ph - 1, cy + sh + 1), ph64);
    }
}

fn av1_dec_snapshot_lr_bounds_sbrow_8(dst: u8[:], src: const u8[:], stride: i64, ph: i32, sb_shift: u32, sby: i32, sbh: i32, ss_ver: i32) {
    let ssv = ss_ver as! u32;
    let off_y:    i32 = (if sby > 0 { 8 } else { 0 }) >> ssv;
    let not_last: i32 = if sby + 1 < sbh { 1 } else { 0 };
    let next_y:   i32 = ((sby + 1) << sb_shift) >> ssv;
    let row_h = av1_imin(next_y - not_last * (8 >> ssv), ph);
    var cy: i32 = ((sby << sb_shift) >> ssv) - off_y;
    let first_h: i32 = (if cy == 0 { 56 } else { 64 }) >> ssv;
    var sh = av1_imin(first_h, row_h - cy);
    while sh > 0 && cy + sh <= row_h {
        av1_dec_copy_lr_bound_rows_8(dst, src, stride, ph, cy, sh);
        cy += sh;
        sh = av1_imin(64 >> ssv, row_h - cy);
    }
}

fn av1_dec_snapshot_lr_bounds_plane_8(dst: u8[:], src: const u8[:], stride: i64, ph: i32, sb128: bool, sbh: i32, ss_ver: i32) {
    let sb_shift: u32 = if sb128 { 7 } else { 6 };
    for sby in 0..sbh {
        av1_dec_snapshot_lr_bounds_sbrow_8(dst, src, stride, ph, sb_shift, sby, sbh, ss_ver);
    }
}

fn av1_dec_copy_lr_bound_rows_u16(dst: u16[:], src: const u16[:], stride: i64, ph: i32, cy: i32, sh: i32) {
    let ph64: i64 = ph;
    if cy > 0 {
        av1_dec_copy_row_u16(dst, src, stride, cy - 2, ph64);
        av1_dec_copy_row_u16(dst, src, stride, cy - 1, ph64);
    }
    if cy + sh < ph {
        av1_dec_copy_row_u16(dst, src, stride, cy + sh, ph64);
        av1_dec_copy_row_u16(dst, src, stride, av1_imin(ph - 1, cy + sh + 1), ph64);
    }
}

fn av1_dec_snapshot_lr_bounds_sbrow_u16(dst: u16[:], src: const u16[:], stride: i64, ph: i32, sb_shift: u32, sby: i32, sbh: i32, ss_ver: i32) {
    let ssv = ss_ver as! u32;
    let off_y:    i32 = (if sby > 0 { 8 } else { 0 }) >> ssv;
    let not_last: i32 = if sby + 1 < sbh { 1 } else { 0 };
    let next_y:   i32 = ((sby + 1) << sb_shift) >> ssv;
    let row_h = av1_imin(next_y - not_last * (8 >> ssv), ph);
    var cy: i32 = ((sby << sb_shift) >> ssv) - off_y;
    let first_h: i32 = (if cy == 0 { 56 } else { 64 }) >> ssv;
    var sh = av1_imin(first_h, row_h - cy);
    while sh > 0 && cy + sh <= row_h {
        av1_dec_copy_lr_bound_rows_u16(dst, src, stride, ph, cy, sh);
        cy += sh;
        sh = av1_imin(64 >> ssv, row_h - cy);
    }
}

fn av1_dec_snapshot_lr_bounds_plane_u16(dst: u16[:], src: const u16[:], stride: i64, ph: i32, sb128: bool, sbh: i32, ss_ver: i32) {
    let sb_shift: u32 = if sb128 { 7 } else { 6 };
    for sby in 0..sbh {
        av1_dec_snapshot_lr_bounds_sbrow_u16(dst, src, stride, ph, sb_shift, sby, sbh, ss_ver);
    }
}

fn av1_dec_cdef_inplace_ok(w: const Av1TileWork&, cdef_uv: bool) -> bool {
    return w.y_stride <= 2176 && (!cdef_uv || (w.ss_ver == 1 && w.uv_stride <= 1152));
}

fn av1_dec_snapshot_lr_bounds_u16(w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, cy: i64, cuv: i64) {
    let h = hdr.height;
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    let rp = w.restore_planes;
    if (rp & 1) != 0 { av1_dec_snapshot_lr_bounds_plane_u16(w.post_lf_y16[..], w.pool_y16[cy..], w.y_stride, h, seq.sb128, w.sbh, 0); }
    if w.has_chroma && (rp & 2) != 0 { av1_dec_snapshot_lr_bounds_plane_u16(w.post_lf_u16[..], w.pool_u16[cuv..], w.uv_stride, ch, seq.sb128, w.sbh, w.ss_ver); }
    if w.has_chroma && (rp & 4) != 0 { av1_dec_snapshot_lr_bounds_plane_u16(w.post_lf_v16[..], w.pool_v16[cuv..], w.uv_stride, ch, seq.sb128, w.sbh, w.ss_ver); }
}

fn av1_dec_snapshot_lr_bounds_8(w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, cy: i64, cuv: i64) {
    let h = hdr.height;
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    let rp = w.restore_planes;
    if (rp & 1) != 0 { av1_dec_snapshot_lr_bounds_plane_8(w.post_lf_y[..], w.pool_y[cy..], w.y_stride, h, seq.sb128, w.sbh, 0); }
    if w.has_chroma && (rp & 2) != 0 { av1_dec_snapshot_lr_bounds_plane_8(w.post_lf_u[..], w.pool_u[cuv..], w.uv_stride, ch, seq.sb128, w.sbh, w.ss_ver); }
    if w.has_chroma && (rp & 4) != 0 { av1_dec_snapshot_lr_bounds_plane_8(w.post_lf_v[..], w.pool_v[cuv..], w.uv_stride, ch, seq.sb128, w.sbh, w.ss_ver); }
}

fn av1_dec_run_cdef_nosr_u16(w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, lr_on: bool) {
    let cdef_h = (w.bh as! i64) * 4;
    let cdef_ch = cdef_h >> (w.ss_ver as! u32);
    let cdef_uv = av1_dec_cdef_uv_active(w, hdr);
    let cy = w.cur_slot * w.slot_cap_y;
    let cuv = if w.has_chroma { w.cur_slot * w.slot_cap_uv } else { 0 };
    if av1_dec_cdef_inplace_ok(w, cdef_uv) {
        if lr_on { av1_dec_snapshot_lr_bounds_u16(w, seq, hdr, cy, cuv); }
        av1_cdef_frame_u16_with_bufs(
            w.pool_y16[cy..], w.pool_u16[cuv..], w.pool_v16[cuv..],
            w.pool_y16[cy..], w.pool_u16[cuv..], w.pool_v16[cuv..],
            w.y_stride, w.uv_stride, w.bw * 4, w.bh * 4,
            w.bw, w.bh, w.ss_hor, w.ss_ver, cdef_uv, hdr, w.lf_masks[..], w.sb128w, w.bd,
            w.cdef_cidx, w.cdef_nsm,
        );
        return;
    }
    let copy_uv = cdef_uv || (w.restore_planes & 6) != 0;
    av1_dec_snapshot_slots_u16(w, w.cur_slot, w.post_lf_y16[..], w.post_lf_u16[..], w.post_lf_v16[..], cdef_h, cdef_ch, copy_uv);
    av1_cdef_frame_u16_with_bufs(
        w.pool_y16[cy..], w.pool_u16[cuv..], w.pool_v16[cuv..],
        w.post_lf_y16[..], w.post_lf_u16[..], w.post_lf_v16[..],
        w.y_stride, w.uv_stride, w.bw * 4, w.bh * 4,
        w.bw, w.bh, w.ss_hor, w.ss_ver, cdef_uv, hdr, w.lf_masks[..], w.sb128w, w.bd,
        w.cdef_cidx, w.cdef_nsm,
    );
}

fn av1_dec_run_cdef_nosr_8(w: Av1TileWork&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, lr_on: bool) {
    let cdef_h = (w.bh as! i64) * 4;
    let cdef_ch = cdef_h >> (w.ss_ver as! u32);
    let cdef_uv = av1_dec_cdef_uv_active(w, hdr);
    let cy = w.cur_slot * w.slot_cap_y;
    let cuv = if w.has_chroma { w.cur_slot * w.slot_cap_uv } else { 0 };
    if av1_dec_cdef_inplace_ok(w, cdef_uv) {
        if lr_on { av1_dec_snapshot_lr_bounds_8(w, seq, hdr, cy, cuv); }
        av1_cdef_frame_with_bufs(
            w.pool_y[cy..], w.pool_u[cuv..], w.pool_v[cuv..],
            w.pool_y[cy..], w.pool_u[cuv..], w.pool_v[cuv..],
            w.y_stride, w.uv_stride, w.bw * 4, w.bh * 4,
            w.bw, w.bh, w.ss_hor, w.ss_ver, cdef_uv, hdr, w.lf_masks[..], w.sb128w,
            w.cdef_cidx, w.cdef_nsm,
        );
        return;
    }
    let copy_uv = cdef_uv || (w.restore_planes & 6) != 0;
    av1_dec_snapshot_slots(w, w.cur_slot, w.post_lf_y[..], w.post_lf_u[..], w.post_lf_v[..], cdef_h, cdef_ch, copy_uv);
    av1_cdef_frame_with_bufs(
        w.pool_y[cy..], w.pool_u[cuv..], w.pool_v[cuv..],
        w.post_lf_y[..], w.post_lf_u[..], w.post_lf_v[..],
        w.y_stride, w.uv_stride, w.bw * 4, w.bh * 4,
        w.bw, w.bh, w.ss_hor, w.ss_ver, cdef_uv, hdr, w.lf_masks[..], w.sb128w,
        w.cdef_cidx, w.cdef_nsm,
    );
}

fn av1_dec_postfilter_nosr_u16(w: Av1TileWork&, lr: Av1LrScratch&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, cdef_on: bool, lr_on: bool) {
    if cdef_on { av1_dec_run_cdef_nosr_u16(w, seq, hdr, lr_on); }
    if lr_on { av1_dec_run_lr(w, lr, seq, hdr, w.cur_slot, !cdef_on); }
}

fn av1_dec_postfilter_nosr(w: Av1TileWork&, lr: Av1LrScratch&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&) {
    let cdef_on = av1_dec_cdef_active(seq, hdr);
    let lr_on = w.restore_planes != 0;
    if !cdef_on && !lr_on { return; }
    if w.bd > 8 {
        av1_dec_postfilter_nosr_u16(w, lr, seq, hdr, cdef_on, lr_on);
        return;
    }
    if cdef_on { av1_dec_run_cdef_nosr_8(w, seq, hdr, lr_on); }
    if lr_on { av1_dec_run_lr(w, lr, seq, hdr, w.cur_slot, !cdef_on); }
}

fn av1_dec_sr_post_lf_u16(w: Av1TileWork&, hdr: const Av1FrameHeader&) {
    let w0 = hdr.width[0];
    let w1 = hdr.width[1];
    let h = hdr.height;
    let cw0 = (w0 + w.ss_hor) >> (w.ss_hor as! u32);
    let cw1 = (w1 + w.ss_hor) >> (w.ss_hor as! u32);
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    let cy = w.cur_slot * w.slot_cap_y;
    let cuv = if w.has_chroma { w.cur_slot * w.slot_cap_uv } else { 0 };
    if (w.restore_planes & 1) != 0 { av1_superres_frame_plane_u16(w.post_lf_y16[..], w.y_stride, w.pool_y16[cy..], w.y_stride, w1, w0, h, w.bd); }
    if !w.has_chroma { return; }
    if (w.restore_planes & 2) != 0 { av1_superres_frame_plane_u16(w.post_lf_u16[..], w.uv_stride, w.pool_u16[cuv..], w.uv_stride, cw1, cw0, ch, w.bd); }
    if (w.restore_planes & 4) != 0 { av1_superres_frame_plane_u16(w.post_lf_v16[..], w.uv_stride, w.pool_v16[cuv..], w.uv_stride, cw1, cw0, ch, w.bd); }
}

fn av1_dec_postfilter_sr_u16(w: Av1TileWork&, lr: Av1LrScratch&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&) {
    let cdef_on = av1_dec_cdef_active(seq, hdr);
    let lr_on = w.restore_planes != 0;
    if cdef_on && lr_on { av1_dec_sr_post_lf_u16(w, hdr); }
    let cy = w.cur_slot * w.slot_cap_y;
    let cuv = if w.has_chroma { w.cur_slot * w.slot_cap_uv } else { 0 };
    if cdef_on {
        let cdef_h = (w.bh as! i64) * 4;
        let cdef_ch = cdef_h >> (w.ss_ver as! u32);
        av1_dec_snapshot_slots_u16(w, w.cur_slot, w.pre_lr_y16[..], w.pre_lr_u16[..], w.pre_lr_v16[..], cdef_h, cdef_ch, true);
        av1_cdef_frame_u16_with_bufs(
            w.pool_y16[cy..], w.pool_u16[cuv..], w.pool_v16[cuv..],
            w.pre_lr_y16[..], w.pre_lr_u16[..], w.pre_lr_v16[..],
            w.y_stride, w.uv_stride, w.bw * 4, w.bh * 4,
            w.bw, w.bh, w.ss_hor, w.ss_ver, w.has_chroma, hdr, w.lf_masks[..], w.sb128w, w.bd,
            w.cdef_cidx, w.cdef_nsm,
        );
    }
    let w0 = hdr.width[0];
    let w1 = hdr.width[1];
    let h = hdr.height;
    let cw0 = (w0 + w.ss_hor) >> (w.ss_hor as! u32);
    let cw1 = (w1 + w.ss_hor) >> (w.ss_hor as! u32);
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    let sy = w.sr_slot * w.slot_cap_y;
    let suv = if w.has_chroma { w.sr_slot * w.slot_cap_uv } else { 0 };
    av1_superres_frame_plane_u16(w.pool_y16[sy..], w.y_stride, w.pool_y16[cy..], w.y_stride, w1, w0, h, w.bd);
    if w.has_chroma {
        av1_superres_frame_plane_u16(w.pool_u16[suv..], w.uv_stride, w.pool_u16[cuv..], w.uv_stride, cw1, cw0, ch, w.bd);
        av1_superres_frame_plane_u16(w.pool_v16[suv..], w.uv_stride, w.pool_v16[cuv..], w.uv_stride, cw1, cw0, ch, w.bd);
    }
    if lr_on { av1_dec_run_lr(w, lr, seq, hdr, w.sr_slot, !cdef_on); }
}

fn av1_dec_sr_post_lf_8(w: Av1TileWork&, hdr: const Av1FrameHeader&) {
    let w0 = hdr.width[0];
    let w1 = hdr.width[1];
    let h = hdr.height;
    let cw0 = (w0 + w.ss_hor) >> (w.ss_hor as! u32);
    let cw1 = (w1 + w.ss_hor) >> (w.ss_hor as! u32);
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    let cy = w.cur_slot * w.slot_cap_y;
    let cuv = if w.has_chroma { w.cur_slot * w.slot_cap_uv } else { 0 };
    if (w.restore_planes & 1) != 0 { av1_superres_frame_plane(w.post_lf_y[..], w.y_stride, w.pool_y[cy..], w.y_stride, w1, w0, h); }
    if !w.has_chroma { return; }
    if (w.restore_planes & 2) != 0 { av1_superres_frame_plane(w.post_lf_u[..], w.uv_stride, w.pool_u[cuv..], w.uv_stride, cw1, cw0, ch); }
    if (w.restore_planes & 4) != 0 { av1_superres_frame_plane(w.post_lf_v[..], w.uv_stride, w.pool_v[cuv..], w.uv_stride, cw1, cw0, ch); }
}

fn av1_dec_postfilter_sr(w: Av1TileWork&, lr: Av1LrScratch&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&) {
    if w.bd > 8 {
        av1_dec_postfilter_sr_u16(w, lr, seq, hdr);
        return;
    }
    let cdef_on = av1_dec_cdef_active(seq, hdr);
    let lr_on = w.restore_planes != 0;
    if cdef_on && lr_on { av1_dec_sr_post_lf_8(w, hdr); }
    let cy = w.cur_slot * w.slot_cap_y;
    let cuv = if w.has_chroma { w.cur_slot * w.slot_cap_uv } else { 0 };
    if cdef_on {
        let cdef_h = (w.bh as! i64) * 4;
        let cdef_ch = cdef_h >> (w.ss_ver as! u32);
        av1_dec_snapshot_slots(w, w.cur_slot, w.pre_lr_y[..], w.pre_lr_u[..], w.pre_lr_v[..], cdef_h, cdef_ch, true);
        av1_cdef_frame_with_bufs(
            w.pool_y[cy..], w.pool_u[cuv..], w.pool_v[cuv..],
            w.pre_lr_y[..], w.pre_lr_u[..], w.pre_lr_v[..],
            w.y_stride, w.uv_stride, w.bw * 4, w.bh * 4,
            w.bw, w.bh, w.ss_hor, w.ss_ver, w.has_chroma, hdr, w.lf_masks[..], w.sb128w,
            w.cdef_cidx, w.cdef_nsm,
        );
    }
    let w0 = hdr.width[0];
    let w1 = hdr.width[1];
    let h = hdr.height;
    let cw0 = (w0 + w.ss_hor) >> (w.ss_hor as! u32);
    let cw1 = (w1 + w.ss_hor) >> (w.ss_hor as! u32);
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    let sy = w.sr_slot * w.slot_cap_y;
    let suv = if w.has_chroma { w.sr_slot * w.slot_cap_uv } else { 0 };
    av1_superres_frame_plane(w.pool_y[sy..], w.y_stride, w.pool_y[cy..], w.y_stride, w1, w0, h);
    if w.has_chroma {
        av1_superres_frame_plane(w.pool_u[suv..], w.uv_stride, w.pool_u[cuv..], w.uv_stride, cw1, cw0, ch);
        av1_superres_frame_plane(w.pool_v[suv..], w.uv_stride, w.pool_v[cuv..], w.uv_stride, cw1, cw0, ch);
    }
    if lr_on { av1_dec_run_lr(w, lr, seq, hdr, w.sr_slot, !cdef_on); }
}

fn av1_dec_postfilter(w: Av1TileWork&, lr: Av1LrScratch&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&) {
    if hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0 {
        av1_dec_fix_tile_edges(w, hdr);
        let cy = w.cur_slot * w.slot_cap_y;
        let cuv = if w.has_chroma { w.cur_slot * w.slot_cap_uv } else { 0 };
        if w.bd > 8 {
            av1_loopfilter_frame_u16(
                w.pool_y16[cy..], w.pool_u16[cuv..], w.pool_v16[cuv..],
                w.y_stride, w.uv_stride, w.w4, w.h4, w.ss_hor, w.ss_ver,
                w.has_chroma, hdr, w.lf_lut, w.lf_masks[..], w.lf_level[..],
                w.b4_stride, w.sb128w, w.sb128h, w.bd,
            );
        } else {
            av1_loopfilter_frame(
                w.pool_y[cy..], w.pool_u[cuv..], w.pool_v[cuv..],
                w.y_stride, w.uv_stride, w.w4, w.h4, w.ss_hor, w.ss_ver,
                w.has_chroma, hdr, w.lf_lut, w.lf_masks[..], w.lf_level[..],
                w.b4_stride, w.sb128w, w.sb128h,
            );
        }
    }
    if hdr.width[0] == hdr.width[1] {
        av1_dec_postfilter_nosr(w, lr, seq, hdr);
    } else {
        av1_dec_postfilter_sr(w, lr, seq, hdr);
    }
}

extern fn ktv_av1_pack_u16_le_plane(
    dst:        u8[:],
    dst_stride: i64,
    src:        const u16[:],
    src_origin: i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
) = "ktv_av1_pack_u16_le_plane";

fn av1_write_exported_plane_u16_fast(
    dst:        u8[>..]&,
    dst_stride: i64,
    w:          i64,
    h:          i64,
    pad_val:    u16,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
) {
    let need = dst_stride * h;
    let valid = plane_copy_valid(need >> 1, dst_stride >> 1, src.len, src_off, src_stride, w, h);
    let was_filled = ensure_plane_len(dst, need, 0);
    if valid {
        ktv_av1_pack_u16_le_plane(dst[..], dst_stride, src, src_off, src_stride, w, h);
        let w_bytes = w * 2;
        if (!was_filled || pad_val != 0) && dst_stride > w_bytes {
            pad_plane_tail_u16_le(dst[..], dst_stride, w_bytes, h, pad_val);
        }
        return;
    }
    if !was_filled || pad_val != 0 {
        fill_plane_u16_le(dst, need, pad_val);
    }
}

fn av1_export_planar_frame_u16_fast(
    out:       VideoFrame&,
    width:     i64,
    height:    i64,
    fmt:       PixelFormat,
    cs:        ColorSpace,
    range:     ColorRange,
    keyframe:  bool,
    y_src:     const u16[:],
    y_off:     i64,
    y_stride:  i64,
    u_src:     const u16[:],
    u_off:     i64,
    uv_stride: i64,
    v_src:     const u16[:],
    v_off:     i64,
) -> VideoError {
    let err = init_frame_meta(out, width, height, fmt, cs, range);
    if !ok(err) { return err; }
    out.keyframe = keyframe;
    let y_black10: u16 = if range == ColorRange.Limited { 64 } else { 0 };
    av1_write_exported_plane_u16_fast(out.y_data, out.y_stride, out.width, out.height, y_black10, y_src, y_off, y_stride);
    if is_gray_format(fmt) {
        out.u_data.clear();
        out.v_data.clear();
        return VideoError.Ok;
    }
    av1_write_exported_plane_u16_fast(out.u_data, out.uv_stride, out.chroma_width, out.chroma_height, 512, u_src, u_off, uv_stride);
    av1_write_exported_plane_u16_fast(out.v_data, out.uv_stride, out.chroma_width, out.chroma_height, 512, v_src, v_off, uv_stride);
    return VideoError.Ok;
}

fn av1_dec_export_slot(
    dec:      const Av1Decoder&,
    w:        const Av1TileWork&,
    slot:     i64,
    keyframe: bool,
    grain:    const Av1FilmGrainParams&,
    out:      VideoFrame&,
) -> VideoError {
    let meta = dec.pool_refs[slot];
    let fmt8, ok_fmt = av1_dec_pixel_format(dec.slot_mono[slot], dec.slot_ss_hor[slot], dec.slot_ss_ver[slot]);
    let sbd = dec.slot_bit_depth[slot];
    guard (sbd == 8 || sbd == 10) && ok_fmt else { return VideoError.UnsupportedFormat; }
    let cs = color_space_from_mc(dec.slot_matrix_coeff[slot]);
    let rng = if dec.slot_color_range[slot] != 0 { ColorRange.Full } else { ColorRange.Limited };
    let sy = slot * w.slot_cap_y;
    let suv = slot * w.slot_cap_uv;
    var err = VideoError.Ok;
    if sbd == 10 {
        let fmt10 = format_for_subsampling(dec.slot_ss_hor[slot], dec.slot_ss_ver[slot], dec.slot_mono[slot], 10);
        err = av1_export_planar_frame_u16_fast(
            out, meta.width, meta.height, fmt10, cs, rng, keyframe,
            w.pool_y16[..], sy, w.y_stride,
            w.pool_u16[..], suv, w.uv_stride,
            w.pool_v16[..], suv,
        );
    } else {
        err = export_planar_frame(
            out, meta.width, meta.height, fmt8, cs, rng, keyframe,
            w.pool_y[..], sy, w.y_stride,
            w.pool_u[..], suv, w.uv_stride,
            w.pool_v[..], suv,
        );
    }
    if !ok(err) { return err; }
    out.render_width = if meta.render_width > 0 { meta.render_width } else { meta.width };
    out.render_height = if meta.render_height > 0 { meta.render_height } else { meta.height };
    out.color_primaries = dec.slot_color_primaries[slot];
    out.transfer_chars = dec.slot_transfer_chars[slot];
    out.chroma_sample_pos = dec.slot_chroma_sample_pos[slot];
    if grain.apply_grain {
        return av1_apply_film_grain(grain, out, dec.slot_mono[slot], dec.slot_ss_hor[slot], dec.slot_ss_ver[slot]);
    }
    return VideoError.Ok;
}

fn av1_dec_build_ref_meta(dec: const Av1Decoder&, hdr: const Av1FrameHeader&, is_inter: bool) -> Av1RefMeta {
    var meta = Av1RefMeta {
        valid:           true,
        frame_type:      hdr.frame_type,
        showable_frame:  hdr.showable_frame,
        frame_id:        hdr.frame_id,
        frame_offset:    hdr.frame_offset,
        width:           hdr.width[1],
        height:          hdr.height,
        render_width:    hdr.render_width,
        render_height:   hdr.render_height,
        seg_data:        hdr.seg.seg_data,
        mode_ref_deltas: hdr.lf.mode_ref_deltas,
        gmv:             hdr.gmv,
        film_grain:      hdr.film_grain,
    };
    for m in 7 {
        let ridx = hdr.refidx[m];
        if is_inter && ridx >= 0 && ridx < 8 && dec.dpb_refs[ridx].valid {
            meta.ref_frame_offset[m] = dec.dpb_refs[ridx].frame_offset;
        }
    }
    return meta;
}

fn av1_dec_save_cdf_and_seg(dec: Av1Decoder&, w: Av1TileWork&, key_or_intra: bool) {
    if dec.hdr.refresh_frame_flags == 0 { return; }
    if dec.hdr.refresh_context {
        av1_cdf_end_update(w.out_cdf, w.ts[dec.hdr.tiling.context_update].cdf, key_or_intra);
        w.slot_cdf[w.sr_slot] = w.out_cdf;
    } else {
        w.slot_cdf[w.sr_slot] = w.in_cdf;
    }
    dec.slot_has_seg[w.sr_slot] = dec.hdr.seg.enabled;
    if !dec.hdr.seg.enabled { return; }
    let seg_need = w.b4_stride * 32 * w.sb128h;
    let sbase = w.sr_slot * w.seg_cap;
    if seg_need > 0 && seg_need <= w.cur_seg.len && sbase >= 0 && sbase + seg_need <= w.seg_slots.len {
        w.seg_slots[sbase..sbase + seg_need].move_from(w.cur_seg[..seg_need]);
    }
    dec.slot_coded_w[w.sr_slot] = dec.hdr.width[0];
    dec.slot_coded_h[w.sr_slot] = dec.hdr.height;
    dec.slot_seg_stride[w.sr_slot] = w.b4_stride;
}

fn av1_dec_refresh_dpb(dec: Av1Decoder&, w: const Av1TileWork&, rf: Av1RefMvFrame&, meta: const Av1RefMeta&, is_inter: bool) {
    let save_tmv = is_inter && dec.seq.ref_frame_mvs && rf.rp_frame_len > 0;
    let tmvs = rf.rp_frame_len;
    for i in 0..8 {
        if (dec.hdr.refresh_frame_flags & (1 << (i as! u32))) == 0 { continue; }
        dec.ref_frame_map[i] = w.sr_slot as! i32;
        dec.dpb_refs[i] = meta;
        if save_tmv {
            let src_base = 8 * tmvs;
            let dst_base = i * tmvs;
            simd_copy_u8(rf.rp_pool_ref[dst_base..(dst_base + tmvs)], rf.rp_pool_ref[src_base..(src_base + tmvs)]);
            rf.rp_pool_mv[dst_base..(dst_base + tmvs)].move_from(rf.rp_pool_mv[src_base..(src_base + tmvs)]);
        }
        dec.dpb_has_tmv[i] = save_tmv;
    }
}

fn av1_dec_finish_frame(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError {
    let key_or_intra = dec.hdr.frame_type == AV1_FRAME_KEY || dec.hdr.frame_type == AV1_FRAME_INTRA;
    let is_inter = !key_or_intra;
    av1_dec_save_cdf_and_seg(dec, w, key_or_intra);
    let meta = av1_dec_build_ref_meta(dec, dec.hdr, is_inter);
    if w.cur_slot != w.sr_slot { dec.pool_refs[w.cur_slot].valid = false; }
    dec.pool_refs[w.sr_slot] = meta;
    dec.slot_mono[w.sr_slot] = dec.seq.monochrome;
    dec.slot_ss_hor[w.sr_slot] = dec.seq.ss_hor;
    dec.slot_ss_ver[w.sr_slot] = dec.seq.ss_ver;
    dec.slot_bit_depth[w.sr_slot] = dec.seq.bit_depth;
    dec.slot_matrix_coeff[w.sr_slot] = dec.seq.matrix_coeffs;
    dec.slot_color_range[w.sr_slot] = dec.seq.color_range;
    dec.slot_color_primaries[w.sr_slot] = dec.seq.color_primaries;
    dec.slot_transfer_chars[w.sr_slot] = dec.seq.transfer_chars;
    dec.slot_chroma_sample_pos[w.sr_slot] = dec.seq.chroma_sample_pos;
    av1_dec_refresh_dpb(dec, w, rf, meta, is_inter);
    if dec.hdr.show_frame {
        let err = av1_dec_export_slot(dec, w, w.sr_slot, dec.hdr.frame_type == AV1_FRAME_KEY, dec.hdr.film_grain, out);
        if !ok(err) { return err; }
        shown_any = true;
        dec.last_shown = true;
        dec.frame_cnt += 1;
    }
    return VideoError.Ok;
}

fn av1_dec_show_existing(dec: Av1Decoder&, w: const Av1TileWork&, out: VideoFrame&, shown_any: bool&) -> VideoError {
    let idx = dec.hdr.existing_frame_idx;
    guard idx >= 0 && idx < 8 && dec.dpb_refs[idx].valid else { return VideoError.CorruptedBitstream; }
    let pslot = dec.ref_frame_map[idx];
    guard pslot >= 0 && pslot < AV1_POOL_SLOTS && dec.pool_refs[pslot].valid else { return VideoError.CorruptedBitstream; }
    var meta = dec.dpb_refs[idx];
    let is_key = meta.frame_type == AV1_FRAME_KEY;
    let err = av1_dec_export_slot(dec, w, pslot, is_key, meta.film_grain, out);
    if !ok(err) { return err; }
    if is_key {
        meta.showable_frame = false;
        dec.pool_refs[pslot].showable_frame = false;
        for i in 0..8 {
            dec.ref_frame_map[i] = pslot;
            dec.dpb_refs[i] = meta;
            dec.dpb_has_tmv[i] = false;
        }
    }
    shown_any = true;
    dec.last_shown = true;
    dec.frame_cnt += 1;
    return VideoError.Ok;
}

fn av1_dec_decode_single_tile(
    dec:  const Av1Decoder&,
    w:    Av1TileWork&,
    rf:   Av1RefMvFrame&,
    wm:   const Av1WedgeMaster&,
    pkt:  const u8[:],
    tidx: i64,
) -> bool {
    var cur_ts = w.ts[tidx];
    let err = av1_decode_tile(w, cur_ts, rf, wm, dec.seq, dec.hdr, dec.pool_refs[..], pkt);
    w.ts[tidx] = cur_ts;
    return !err;
}

fn av1_dec_finish_tile_frame(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    lr:        Av1LrScratch&,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError {
    dec.have_hdr = false;
    dec.tiles_got = 0;
    av1_dec_postfilter(w, lr, dec.seq, dec.hdr);
    return av1_dec_finish_frame(dec, w, rf, out, shown_any);
}

fn av1_dec_decode_and_commit(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    wm:        const Av1WedgeMaster&,
    lr:        Av1LrScratch&,
    pkt:       const u8[:],
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError {
    if !av1_dec_decode_tiles(dec, w, rf, wm, pkt) {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        return VideoError.CorruptedBitstream;
    }
    return av1_dec_finish_tile_frame(dec, w, rf, lr, out, shown_any);
}

fn av1_dec_parse_tile_grp_obu(
    dec:     Av1Decoder&,
    w:       Av1TileWork&,
    pkt:     const u8[:],
    br:      Av1BitReader&,
    p_start: i64,
    p_end:   i64,
) -> VideoError {
    let payload = pkt[p_start..p_end];
    if !av1_parse_tile_group_hdr(dec.hdr, br, payload) {
        dec.have_hdr = false;
        return VideoError.CorruptedBitstream;
    }
    let start_byte = p_start + (br.bit_pos >> 3);
    if !av1_dec_parse_tile_grp_spans(dec, w, pkt, start_byte, p_end) {
        dec.have_hdr = false;
        return VideoError.CorruptedBitstream;
    }
    return VideoError.Ok;
}

fn av1_dec_consume_tile_grp(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    wm:        const Av1WedgeMaster&,
    lr:        Av1LrScratch&,
    pkt:       const u8[:],
    br:        Av1BitReader&,
    p_start:   i64,
    p_end:     i64,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError {
    let perr = av1_dec_parse_tile_grp_obu(dec, w, pkt, br, p_start, p_end);
    if !ok(perr) { return perr; }
    if dec.tiles_got < dec.n_tiles_exp { return VideoError.Ok; }
    return av1_dec_decode_and_commit(dec, w, rf, wm, lr, pkt, out, shown_any);
}

fn av1_dec_handle_frame_hdr(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    pkt:       const u8[:],
    obu:       const Av1ObuHeader&,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError {
    guard dec.seq.valid else { return VideoError.InvalidHeader; }
    var br = Av1BitReader {};
    av1_br_init(br);
    let payload = pkt[obu.payload_start..obu.payload_end];
    if !av1_parse_frame_header(dec.seq, dec.hdr, dec.dpb_refs[..], br, payload, obu.temporal_id, obu.spatial_id) {
        return VideoError.InvalidHeader;
    }
    if dec.hdr.show_existing_frame {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        return av1_dec_show_existing(dec, w, out, shown_any);
    }
    return av1_dec_prepare_frame(dec, w, rf);
}

fn av1_dec_prepare_frame_obu(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    pkt:       const u8[:],
    obu:       const Av1ObuHeader&,
    br:        Av1BitReader&,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError, bool {
    guard dec.seq.valid else { return VideoError.InvalidHeader, true; }
    av1_br_init(br);
    let payload = pkt[obu.payload_start..obu.payload_end];
    if !av1_parse_frame_header(dec.seq, dec.hdr, dec.dpb_refs[..], br, payload, obu.temporal_id, obu.spatial_id) {
        return VideoError.InvalidHeader, true;
    }
    if dec.hdr.show_existing_frame {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        return av1_dec_show_existing(dec, w, out, shown_any), true;
    }
    if !av1_br_byte_align(br, payload) { return VideoError.CorruptedBitstream, true; }
    let perr = av1_dec_prepare_frame(dec, w, rf);
    return perr, !ok(perr);
}

fn av1_dec_handle_frame_obu(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    wm:        const Av1WedgeMaster&,
    lr:        Av1LrScratch&,
    pkt:       const u8[:],
    obu:       const Av1ObuHeader&,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError {
    var br = Av1BitReader {};
    let perr, done = av1_dec_prepare_frame_obu(dec, w, rf, pkt, obu, br, out, shown_any);
    if done { return perr; }
    return av1_dec_consume_tile_grp(dec, w, rf, wm, lr, pkt, br, obu.payload_start, obu.payload_end, out, shown_any);
}

fn av1_dec_handle_seq_hdr(dec: Av1Decoder&, pkt: const u8[:], p_start: i64, p_end: i64) -> VideoError {
    var seq = Av1SequenceHeader {};
    if !av1_parse_sequence_header(seq, pkt[p_start..p_end]) { return VideoError.InvalidHeader; }
    if seq.bit_depth != 8 && seq.bit_depth != 10 { return VideoError.UnsupportedFormat; }
    dec.seq = seq;
    return VideoError.Ok;
}

fn av1_dec_handle_metadata(pkt: const u8[:], p_start: i64, p_end: i64) -> VideoError {
    if p_start >= p_end { return VideoError.Ok; }
    var mpos = p_start;
    let _, ok_mtype = av1_read_leb128(pkt[0..p_end], mpos);
    return if ok_mtype { VideoError.Ok } else { VideoError.CorruptedBitstream };
}

fn av1_dec_handle_meta_obu(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    pkt:       const u8[:],
    obu:       const Av1ObuHeader&,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError, bool {
    if obu.obu_type == AV1_OBU_TD {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        return VideoError.Ok, true;
    }
    if obu.obu_type == AV1_OBU_SEQ_HDR {
        return av1_dec_handle_seq_hdr(dec, pkt, obu.payload_start, obu.payload_end), true;
    }
    if obu.obu_type == AV1_OBU_FRAME_HDR {
        return av1_dec_handle_frame_hdr(dec, w, rf, pkt, obu, out, shown_any), true;
    }
    if obu.obu_type == AV1_OBU_REDUNDANT_FRAME_HDR {
        if dec.have_hdr { return VideoError.Ok, true; }
        return av1_dec_handle_frame_hdr(dec, w, rf, pkt, obu, out, shown_any), true;
    }
    if obu.obu_type == AV1_OBU_METADATA {
        return av1_dec_handle_metadata(pkt, obu.payload_start, obu.payload_end), true;
    }
    return VideoError.Ok, false;
}

fn av1_dec_handle_obu(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    wm:        const Av1WedgeMaster&,
    lr:        Av1LrScratch&,
    pkt:       const u8[:],
    obu:       const Av1ObuHeader&,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError {
    let merr, handled = av1_dec_handle_meta_obu(dec, w, rf, pkt, obu, out, shown_any);
    if handled { return merr; }
    if obu.obu_type == AV1_OBU_TILE_GRP {
        guard dec.have_hdr else { return VideoError.InvalidHeader; }
        var br = Av1BitReader {};
        av1_br_init(br);
        return av1_dec_consume_tile_grp(dec, w, rf, wm, lr, pkt, br, obu.payload_start, obu.payload_end, out, shown_any);
    }
    if obu.obu_type == AV1_OBU_FRAME {
        return av1_dec_handle_frame_obu(dec, w, rf, wm, lr, pkt, obu, out, shown_any);
    }
    return VideoError.Ok;
}

fn av1_dec_setup_obu(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    pkt:       const u8[:],
    obu:       const Av1ObuHeader&,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError, bool {
    let merr, handled = av1_dec_handle_meta_obu(dec, w, rf, pkt, obu, out, shown_any);
    if handled { return merr, false; }
    if obu.obu_type == AV1_OBU_TILE_GRP {
        guard dec.have_hdr else { return VideoError.InvalidHeader, false; }
        var br = Av1BitReader {};
        av1_br_init(br);
        let gerr = av1_dec_parse_tile_grp_obu(dec, w, pkt, br, obu.payload_start, obu.payload_end);
        return gerr, ok(gerr) && dec.tiles_got >= dec.n_tiles_exp;
    }
    if obu.obu_type == AV1_OBU_FRAME {
        var br = Av1BitReader {};
        let perr, done = av1_dec_prepare_frame_obu(dec, w, rf, pkt, obu, br, out, shown_any);
        if done { return perr, false; }
        let gerr = av1_dec_parse_tile_grp_obu(dec, w, pkt, br, obu.payload_start, obu.payload_end);
        return gerr, ok(gerr) && dec.tiles_got >= dec.n_tiles_exp;
    }
    return VideoError.Ok, false;
}

fn av1_dec_setup_tile_frame(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    pkt:       const u8[:],
    pos:       i64&,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError, bool {
    let pkt_len = pkt.len;
    guard pkt_len > 0 else { return VideoError.CorruptedBitstream, false; }
    while pos < pkt_len {
        let obu = av1_parse_obu_header(pkt, pos);
        if !obu.ok { return VideoError.CorruptedBitstream, false; }
        pos = obu.payload_end;
        let err, ready = av1_dec_setup_obu(dec, w, rf, pkt, obu, out, shown_any);
        if !ok(err) { return err, false; }
        if ready {
            return VideoError.Ok, true;
        }
    }
    return VideoError.Ok, false;
}

// Decodes one AV1 temporal unit packet (sequence of OBUs) into `out`.
// Sets `dec.last_shown = true` when at least one visible frame is emitted in this packet.
fn av1_decode_packet(
    dec: Av1Decoder&,
    w:   Av1TileWork&,
    rf:  Av1RefMvFrame&,
    wm:  const Av1WedgeMaster&,
    lr:  Av1LrScratch&,
    pkt: const u8[:],
    out: VideoFrame&,
) -> VideoError {
    dec.last_shown = false;
    let pkt_len = pkt.len;
    guard pkt_len > 0 else { return VideoError.CorruptedBitstream; }
    var pos: i64 = 0;
    var shown_any = false;
    while pos < pkt_len {
        let obu = av1_parse_obu_header(pkt, pos);
        if !obu.ok { return VideoError.CorruptedBitstream; }
        pos = obu.payload_end;
        let err = av1_dec_handle_obu(dec, w, rf, wm, lr, pkt, obu, out, shown_any);
        if !ok(err) { return err; }
    }
    dec.last_shown = shown_any;
    return VideoError.Ok;
}

fn av1_telem_frame_type(hdr: const Av1FrameHeader&) -> CodecFrameType {
    if hdr.frame_type == AV1_FRAME_KEY || hdr.frame_type == AV1_FRAME_INTRA { return CodecFrameType.Intra; }
    if !hdr.show_frame { return CodecFrameType.AltRef; }
    return CodecFrameType.Inter;
}

fn av1_telem_cell_qp(dec: const Av1Decoder&, w: const Av1TileWork&, bx4: i32, by4: i32) -> u8 {
    var q = dec.hdr.quant.yac;
    if dec.hdr.seg.enabled {
        let by64: i64 = by4;
        let idx = by64 * w.b4_stride + bx4;
        if idx >= 0 && idx < w.cur_seg.len {
            let sid: i64 = w.cur_seg[idx];
            if sid >= 0 && sid < 8 {
                q = av1_iclip(q + dec.hdr.seg.seg_data.d[sid].delta_q, 0, 255);
            }
        }
    }
    return av1_iclip(q, 0, 255) as! u8;
}

fn av1_telem_cell_noskip(w: const Av1TileWork&, bx4: i32, by4: i32) -> bool {
    let sb_y:   i64 = by4 >> 5;
    let sb_w:   i64 = w.sb128w;
    let sb_idx: i64 = sb_y * sb_w + (bx4 >> 5);
    guard sb_idx >= 0 && sb_idx < w.lf_masks.len else { return true; }
    let y8 = (by4 & 31) >> 1;
    let sidx = (bx4 & 31) >> 4;
    let bit = (bx4 & 15) as! u32;
    return ((w.lf_masks[sb_idx].noskip_mask[av1_noskip_idx(y8, sidx)] >> bit) & 1) != 0;
}

fn av1_telem_mv_xy(rmv: const Av1RefMvBlock&) -> i16, i16 {
    if av1_mv_is_invalid(rmv.mv0) { return 0, 0; }
    return rmv.mv0.x, rmv.mv0.y;
}

fn av1_telem_capture_cell(
    dec:     const Av1Decoder&,
    w:       const Av1TileWork&,
    rf:      const Av1RefMvFrame&,
    bx_cell: i32,
    by_cell: i32,
    use_rf:  bool,
    telem:   FrameTelemetry&,
) {
    let bx4 = bx_cell * 4;
    let by4 = by_cell * 4;
    let qp = av1_telem_cell_qp(dec, w, bx4, by4);
    if !use_rf {
        telemetry_record_cell(telem, bx_cell, by_cell, TELEM_MODE_INTRA, qp, 0, 0);
        return;
    }
    let r_idx = w.rt.r_off[(by4 & 31) + 5] + bx4;
    guard r_idx >= 0 && r_idx < rf.r.len else {
        telemetry_record_cell(telem, bx_cell, by_cell, TELEM_MODE_INTRA, qp, 0, 0);
        return;
    }
    let rmv = rf.r[r_idx];
    let mx, my = av1_telem_mv_xy(rmv);
    if rmv.ref0 <= 0 {
        telemetry_record_cell(telem, bx_cell, by_cell, TELEM_MODE_INTRA, qp, mx, my);
        return;
    }
    let mode = if av1_telem_cell_noskip(w, bx4, by4) { TELEM_MODE_INTER } else { TELEM_MODE_SKIP };
    telemetry_record_cell(telem, bx_cell, by_cell, mode, qp, mx, my);
}

fn av1_telem_capture_tile_sbrow(
    dec:   const Av1Decoder&,
    w:     const Av1TileWork&,
    rf:    const Av1RefMvFrame&,
    tidx:  i64,
    telem: FrameTelemetry&,
) {
    let ts = w.ts[tidx];
    let is_key_or_intra = dec.hdr.frame_type == AV1_FRAME_KEY || dec.hdr.frame_type == AV1_FRAME_INTRA;
    let use_rf = !is_key_or_intra || dec.hdr.allow_intrabc;
    let by_start = w.by >> 2;
    let by_end = av1_imin((av1_imin(w.by + w.sb_step, w.bh) + 3) >> 2, telem.grid_rows);
    let bx_start = (ts.col_start + 3) >> 2;
    let bx_end = av1_imin((av1_imin(ts.col_end, w.bw) + 3) >> 2, telem.grid_cols);
    for by_cell in by_start..by_end {
        for bx_cell in bx_start..bx_end {
            av1_telem_capture_cell(dec, w, rf, bx_cell, by_cell, use_rf, telem);
        }
    }
}

fn av1_dec_sbrow_cols_telem(
    dec:   const Av1Decoder&,
    w:     Av1TileWork&,
    rf:    Av1RefMvFrame&,
    wm:    const Av1WedgeMaster&,
    pkt:   const u8[:],
    tr:    i32,
    sby:   i32,
    telem: FrameTelemetry&,
) -> bool {
    w.by = sby << w.sb_shift;
    if dec.hdr.use_ref_frame_mvs {
        av1_refmvs_load_tmvs(rf, 0, w.bw >> 1, w.by >> 1, (w.by + w.sb_step) >> 1);
    }
    let rt_pre = w.rt;
    for tc in 0..dec.hdr.tiling.cols {
        w.rt = rt_pre;
        let tidx = (tr as! i64) * dec.hdr.tiling.cols + tc;
        let d0 = w.ts[tidx].data_start;
        let d1 = w.ts[tidx].data_end;
        var cur_ts = w.ts[tidx];
        let err_tile = av1_decode_tile_sbrow(w, cur_ts, rf, wm, dec.seq, dec.hdr, dec.pool_refs[..], pkt[d0..d1]);
        w.ts[tidx] = cur_ts;
        if err_tile { return true; }
        av1_telem_capture_tile_sbrow(dec, w, rf, tidx, telem);
    }
    return false;
}

fn av1_dec_decode_tiles_telem(
    dec:         const Av1Decoder&,
    w:           Av1TileWork&,
    rf:          Av1RefMvFrame&,
    wm:          const Av1WedgeMaster&,
    pkt:         const u8[:],
    coded_bytes: i64,
    telem:       FrameTelemetry&,
) -> bool {
    av1_dec_init_tile_frame(dec, w, pkt);
    telemetry_reset_frame(telem, dec.hdr.width[0], dec.hdr.height, 16, coded_bytes, av1_telem_frame_type(dec.hdr));
    for tr in 0..dec.hdr.tiling.rows {
        let r0 = dec.hdr.tiling.row_start_sb[tr];
        let r1 = av1_imin(dec.hdr.tiling.row_start_sb[tr + 1], w.sbh);
        for sby in r0..r1 {
            if av1_dec_sbrow_cols_telem(dec, w, rf, wm, pkt, tr, sby, telem) { return false; }
        }
    }
    return true;
}

fn av1_dec_decode_and_commit_telem(
    dec:         Av1Decoder&,
    w:           Av1TileWork&,
    rf:          Av1RefMvFrame&,
    wm:          const Av1WedgeMaster&,
    lr:          Av1LrScratch&,
    pkt:         const u8[:],
    out:         VideoFrame&,
    shown_any:   bool&,
    coded_bytes: i64,
    telem:       FrameTelemetry&,
) -> VideoError {
    if !av1_dec_decode_tiles_telem(dec, w, rf, wm, pkt, coded_bytes, telem) {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        return VideoError.CorruptedBitstream;
    }
    let err = av1_dec_finish_tile_frame(dec, w, rf, lr, out, shown_any);
    if ok(err) { telemetry_finalize(telem); }
    return err;
}

fn av1_telem_mark_show_existing(dec: const Av1Decoder&, coded_bytes: i64, telem: FrameTelemetry&) {
    telem.coded_bytes = coded_bytes;
    let idx = dec.hdr.existing_frame_idx;
    if idx >= 0 && idx < 8 && dec.dpb_refs[idx].valid {
        let ft = dec.dpb_refs[idx].frame_type;
        telem.frame_type = if ft == AV1_FRAME_KEY || ft == AV1_FRAME_INTRA {
            CodecFrameType.Intra
        } else {
            CodecFrameType.Inter
        };
    }
}

fn av1_dec_consume_tile_grp_telem(
    dec:         Av1Decoder&,
    w:           Av1TileWork&,
    rf:          Av1RefMvFrame&,
    wm:          const Av1WedgeMaster&,
    lr:          Av1LrScratch&,
    pkt:         const u8[:],
    br:          Av1BitReader&,
    p_start:     i64,
    p_end:       i64,
    out:         VideoFrame&,
    shown_any:   bool&,
    coded_bytes: i64,
    telem:       FrameTelemetry&,
) -> VideoError {
    let perr = av1_dec_parse_tile_grp_obu(dec, w, pkt, br, p_start, p_end);
    if !ok(perr) || dec.tiles_got < dec.n_tiles_exp { return perr; }
    return av1_dec_decode_and_commit_telem(dec, w, rf, wm, lr, pkt, out, shown_any, coded_bytes, telem);
}

fn av1_dec_handle_meta_obu_telem(
    dec:         Av1Decoder&,
    w:           Av1TileWork&,
    rf:          Av1RefMvFrame&,
    pkt:         const u8[:],
    obu:         const Av1ObuHeader&,
    out:         VideoFrame&,
    shown_any:   bool&,
    coded_bytes: i64,
    telem:       FrameTelemetry&,
) -> VideoError, bool {
    let merr, handled = av1_dec_handle_meta_obu(dec, w, rf, pkt, obu, out, shown_any);
    if !handled { return VideoError.Ok, false; }
    let is_fh = obu.obu_type == AV1_OBU_FRAME_HDR || obu.obu_type == AV1_OBU_REDUNDANT_FRAME_HDR;
    if ok(merr) && is_fh && dec.hdr.show_existing_frame {
        av1_telem_mark_show_existing(dec, coded_bytes, telem);
    }
    return merr, true;
}

fn av1_dec_handle_frame_obu_telem(
    dec:         Av1Decoder&,
    w:           Av1TileWork&,
    rf:          Av1RefMvFrame&,
    wm:          const Av1WedgeMaster&,
    lr:          Av1LrScratch&,
    pkt:         const u8[:],
    obu:         const Av1ObuHeader&,
    out:         VideoFrame&,
    shown_any:   bool&,
    coded_bytes: i64,
    telem:       FrameTelemetry&,
) -> VideoError {
    var br = Av1BitReader {};
    let perr, done = av1_dec_prepare_frame_obu(dec, w, rf, pkt, obu, br, out, shown_any);
    if done {
        if ok(perr) && dec.hdr.show_existing_frame {
            av1_telem_mark_show_existing(dec, coded_bytes, telem);
        }
        return perr;
    }
    return av1_dec_consume_tile_grp_telem(
        dec, w, rf, wm, lr, pkt, br, obu.payload_start, obu.payload_end, out, shown_any, coded_bytes, telem,
    );
}

fn av1_dec_handle_obu_telem(
    dec:         Av1Decoder&,
    w:           Av1TileWork&,
    rf:          Av1RefMvFrame&,
    wm:          const Av1WedgeMaster&,
    lr:          Av1LrScratch&,
    pkt:         const u8[:],
    obu:         const Av1ObuHeader&,
    out:         VideoFrame&,
    shown_any:   bool&,
    coded_bytes: i64,
    telem:       FrameTelemetry&,
) -> VideoError {
    let merr, handled = av1_dec_handle_meta_obu_telem(dec, w, rf, pkt, obu, out, shown_any, coded_bytes, telem);
    if handled { return merr; }
    if obu.obu_type == AV1_OBU_TILE_GRP {
        guard dec.have_hdr else { return VideoError.InvalidHeader; }
        var br = Av1BitReader {};
        av1_br_init(br);
        return av1_dec_consume_tile_grp_telem(
            dec, w, rf, wm, lr, pkt, br, obu.payload_start, obu.payload_end, out, shown_any, coded_bytes, telem,
        );
    }
    if obu.obu_type == AV1_OBU_FRAME {
        return av1_dec_handle_frame_obu_telem(
            dec, w, rf, wm, lr, pkt, obu, out, shown_any, coded_bytes, telem,
        );
    }
    return VideoError.Ok;
}

// Decodes one AV1 temporal unit packet and populates `telem` when `telem.enabled` is true.
fn av1_decode_packet_with_telemetry(
    dec:   Av1Decoder&,
    w:     Av1TileWork&,
    rf:    Av1RefMvFrame&,
    wm:    const Av1WedgeMaster&,
    lr:    Av1LrScratch&,
    pkt:   const u8[:],
    out:   VideoFrame&,
    telem: FrameTelemetry&,
) -> VideoError {
    if !telem.enabled { return av1_decode_packet(dec, w, rf, wm, lr, pkt, out); }
    dec.last_shown = false;
    let pkt_len = pkt.len;
    guard pkt_len > 0 else { return VideoError.CorruptedBitstream; }
    var pos: i64 = 0;
    var shown_any = false;
    while pos < pkt_len {
        let obu = av1_parse_obu_header(pkt, pos);
        if !obu.ok { return VideoError.CorruptedBitstream; }
        pos = obu.payload_end;
        let err = av1_dec_handle_obu_telem(dec, w, rf, wm, lr, pkt, obu, out, shown_any, pkt_len, telem);
        if !ok(err) { return err; }
    }
    dec.last_shown = shown_any;
    return VideoError.Ok;
}

fn av1_decode_annexb_frame_unit(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    wm:        const Av1WedgeMaster&,
    lr:        Av1LrScratch&,
    pkt:       const u8[:],
    fu_start:  i64,
    fu_end:    i64,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError {
    var obu_pos = fu_start;
    while obu_pos < fu_end {
        let obu = av1_next_annexb_obu(pkt, obu_pos, fu_end);
        if !obu.ok { return VideoError.CorruptedBitstream; }
        let err = av1_dec_handle_obu(dec, w, rf, wm, lr, pkt, obu, out, shown_any);
        if !ok(err) { return err; }
    }
    guard obu_pos == fu_end else { return VideoError.CorruptedBitstream; }
    return VideoError.Ok;
}

fn av1_decode_annexb_tu(
    dec:       Av1Decoder&,
    w:         Av1TileWork&,
    rf:        Av1RefMvFrame&,
    wm:        const Av1WedgeMaster&,
    lr:        Av1LrScratch&,
    pkt:       const u8[:],
    tu_start:  i64,
    tu_end:    i64,
    out:       VideoFrame&,
    shown_any: bool&,
) -> VideoError {
    dec.have_hdr = false;
    dec.tiles_got = 0;
    var fu_pos = tu_start;
    while fu_pos < tu_end {
        let fu_start, fu_end, ok_fu = av1_next_annexb_frame(pkt, fu_pos, tu_end);
        if !ok_fu { return VideoError.CorruptedBitstream; }
        let err = av1_decode_annexb_frame_unit(dec, w, rf, wm, lr, pkt, fu_start, fu_end, out, shown_any);
        if !ok(err) { return err; }
    }
    guard fu_pos == tu_end else { return VideoError.CorruptedBitstream; }
    return VideoError.Ok;
}

// Decodes one or more AV1 Annex-B temporal units (TU -> Frame Unit -> OBU) into `out`.
// Sets `dec.last_shown = true` when at least one visible frame is emitted.
fn av1_decode_annexb_packet(
    dec: Av1Decoder&,
    w:   Av1TileWork&,
    rf:  Av1RefMvFrame&,
    wm:  const Av1WedgeMaster&,
    lr:  Av1LrScratch&,
    pkt: const u8[:],
    out: VideoFrame&,
) -> VideoError {
    dec.last_shown = false;
    let pkt_len = pkt.len;
    guard pkt_len > 0 else { return VideoError.CorruptedBitstream; }
    var tu_pos: i64 = 0;
    var shown_any = false;
    while tu_pos < pkt_len {
        let tu_start, tu_end, ok_tu = av1_parse_annexb_tu_size(pkt, tu_pos);
        if !ok_tu { return VideoError.CorruptedBitstream; }
        let err = av1_decode_annexb_tu(dec, w, rf, wm, lr, pkt, tu_start, tu_end, out, shown_any);
        if !ok(err) { return err; }
    }
    dec.last_shown = shown_any;
    return VideoError.Ok;
}
