// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Top-level stateful 8-bit and 10-bit VP9 video decoder supporting Annex B superframes,
// 10-slot DPB reference management, frame-context adaptation, and deblocking.
namespace kometa_video;

extern fn ktv_vp9_pack_u16_to_u8_rect(
    dst:        u8[:],
    dst_stride: i64,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
) = "ktv_vp9_pack_u16_to_u8_rect";

extern fn ktv_vp9_copy_u16_to_u8_le_rect(
    dst:        u8[:],
    dst_stride: i64,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
) = "ktv_vp9_copy_u16_to_u8_le_rect";

struct Vp9Decoder {
    hdr: Vp9FrameHeader  = Vp9FrameHeader { .. },
    fc:  Vp9FrameContext = Vp9FrameContext { .. },
    fctx: Vp9FrameContext[4] = [
        Vp9FrameContext {}, Vp9FrameContext {}, Vp9FrameContext {}, Vp9FrameContext {},
    ],
    counts:          Vp9FrameCounts = Vp9FrameCounts { .. },
    lfi:             Vp9LfInfo      = Vp9LfInfo { .. },
    ref_frame_map:   i32[8]         = [-1; 8],
    slot_w:          i32[10]        = [0; 10],
    slot_h:          i32[10]        = [0; 10],
    slot_ssx:        i32[10]        = [1; 10],
    slot_ssy:        i32[10]        = [1; 10],
    need_resync:     bool           = true,
    last_frame_type: i32            = VP9_KEY_FRAME,
    last_intra_only: bool           = false,
    last_show_frame: bool           = false,
    last_width:      i32            = 0,
    last_height:     i32            = 0,
    prev_slot:       i64            = -1,
    last_shown:      bool           = false,
    frame_cnt:       i64            = 0,
}

fn vp9_init(dec: Vp9Decoder&, work: Vp9TileWork&) {
    dec = Vp9Decoder { .. };
    work.mv_slot_cap = 0;
    work.pool_mv0.clear();
    work.pool_mv1.clear();
    work.pool_mv_ref.clear();
    work.cur_seg.clear();
    work.prev_seg.clear();
    for s in VP9_POOL_SLOTS { work.slots[s] = Vp9SlotMeta { .. }; }
}

fn vp9_find_free_slot(dec: const Vp9Decoder&) -> i64 {
    for s in VP9_POOL_SLOTS {
        if s == dec.prev_slot { continue; }
        var in_use = false;
        for r in 8 {
            if dec.ref_frame_map[r] == (s as! i32) { in_use = true; }
        }
        if !in_use { return s; }
    }
    return -1;
}

fn vp9_swap_seg_maps(w: Vp9TileWork&) {
    let n = w.cur_seg.len;
    if w.prev_seg.len != n {
        w.prev_seg.clear();
        for _ in n { w.prev_seg.push(0); }
    }
    for i in n {
        let tmp = w.prev_seg[i];
        w.prev_seg[i] = w.cur_seg[i];
        w.cur_seg[i] = tmp;
    }
}

fn vp9_update_ref_map(dec: Vp9Decoder&, cur_s: i64) {
    let flags = dec.hdr.refresh_frame_flags;
    for i in 8 {
        if (flags & (1 << i)) != 0 {
            dec.ref_frame_map[i] = cur_s as! i32;
        }
    }
    guard cur_s >= 0 && cur_s < VP9_POOL_SLOTS else { return; }
    dec.slot_w[cur_s] = dec.hdr.width;
    dec.slot_h[cur_s] = dec.hdr.height;
    dec.slot_ssx[cur_s] = dec.hdr.subsampling_x;
    dec.slot_ssy[cur_s] = dec.hdr.subsampling_y;
}

fn vp9_adapt_frame_probs(dec: Vp9Decoder&) {
    if !dec.hdr.error_resilient_mode && !dec.hdr.frame_parallel_decoding {
        let pre_fc = dec.fc;
        let intra = vp9_is_intra_only(dec.hdr);
        let lkey = dec.last_frame_type == VP9_KEY_FRAME;
        vp9_adapt_coef_probs(dec.fc, pre_fc, dec.counts, intra, lkey);
        if !intra {
            vp9_adapt_mode_probs(dec.fc, pre_fc, dec.counts, dec.hdr.interp_filter, dec.hdr.tx_mode);
            vp9_adapt_mv_probs(dec.fc, pre_fc, dec.counts, dec.hdr.allow_high_precision_mv);
        }
    }
    if dec.hdr.refresh_frame_context {
        dec.fctx[dec.hdr.frame_context_idx & 3] = dec.fc;
    }
}

fn vp9_prepare_frame_decode(dec: Vp9Decoder&, was_resync: bool, ch_src: const u8[:]) -> i64 {
    if was_resync && !dec.need_resync {
        for i in 8 { dec.ref_frame_map[i] = -1; }
    }
    let cur_s = vp9_find_free_slot(dec);
    if cur_s < 0 { return -1; }
    if !dec.hdr.frame_parallel_decoding { vp9_reset_frame_counts(dec.counts); }
    if !vp9_is_intra_only(dec.hdr) && !dec.hdr.error_resilient_mode {
        dec.fc = dec.fctx[dec.hdr.frame_context_idx & 3];
    }
    if !dec.fc.initialized { return -1; }
    dec.hdr.use_prev_frame_mvs = !dec.hdr.error_resilient_mode &&
        dec.hdr.width == dec.last_width &&
        dec.hdr.height == dec.last_height &&
        !dec.last_intra_only &&
        dec.last_show_frame &&
        dec.last_frame_type != VP9_KEY_FRAME;
    if !vp9_parse_compressed_header(dec.hdr, dec.fc, ch_src) { return -2; }
    return cur_s;
}

fn vp9_export_u16_to_u8_plane(
    dst:        u8[>..]&,
    dst_stride: i64,
    w:          i64,
    h:          i64,
    fill_val:   u8,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
) {
    let need = dst_stride * h;
    let valid = plane_copy_valid(need, dst_stride, src.len, src_off, src_stride, w, h);
    let init_v: u8 = if valid && dst_stride == w { 0 } else { fill_val };
    let was_filled = ensure_plane_len(dst, need, init_v);
    if !valid {
        if !was_filled { fill_plane(dst, need, fill_val); }
        return;
    }
    ktv_vp9_pack_u16_to_u8_rect(dst[..], dst_stride, src, src_off, src_stride, w, h);
    if !was_filled && dst_stride > w {
        pad_plane_tail(dst[..], dst_stride, w, h, fill_val);
    }
}

fn vp9_export_u16_le_plane(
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
        ktv_vp9_copy_u16_to_u8_le_rect(dst[..], dst_stride, src, src_off, src_stride, w, h);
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

fn vp9_export_slot_10bit(
    w:   const Vp9TileWork&,
    m:   const Vp9SlotMeta&,
    yo:  i64,
    uvo: i64,
    fmt: PixelFormat,
    cs:  ColorSpace,
    cr:  ColorRange,
    out: VideoFrame&,
) -> VideoError {
    let err = init_frame_meta(out, m.width, m.height, fmt, cs, cr);
    if !ok(err) { return err; }
    out.keyframe = m.keyframe;
    let y_black10: u16 = if cr == ColorRange.Limited { 64 } else { 0 };
    vp9_export_u16_le_plane(out.y_data, out.y_stride, out.width, out.height, y_black10, w.pool_y[..], yo, m.y_stride);
    if is_gray_format(fmt) {
        out.u_data.clear();
        out.v_data.clear();
    } else {
        vp9_export_u16_le_plane(out.u_data, out.uv_stride, out.chroma_width, out.chroma_height, 512, w.pool_u[..], uvo, m.uv_stride);
        vp9_export_u16_le_plane(out.v_data, out.uv_stride, out.chroma_width, out.chroma_height, 512, w.pool_v[..], uvo, m.uv_stride);
    }
    return VideoError.Ok;
}

fn vp9_export_slot(w: const Vp9TileWork&, slot: i64, out: VideoFrame&) -> VideoError {
    guard slot >= 0 && slot < VP9_POOL_SLOTS && w.slots[slot].valid else { return VideoError.InvalidHeader; }
    let m = w.slots[slot];
    let fmt = format_for_subsampling(m.ssx, m.ssy, false, m.bit_depth);
    let cs = if m.color_space == 2 {
        ColorSpace.Bt709
    } else if m.color_space == 5 {
        ColorSpace.Bt2020
    } else {
        ColorSpace.Bt601
    };
    let cr = if m.color_range != 0 { ColorRange.Full } else { ColorRange.Limited };
    if m.bit_depth == 8 {
        let yo8 = slot * w.y8_slot_cap;
        let uvo8 = slot * w.uv8_slot_cap;
        let cw = (m.width + (1 << m.ssx) - 1) >> m.ssx;
        let ch = (m.height + (1 << m.ssy) - 1) >> m.ssy;
        if simd_enabled() && !is_gray_format(fmt) &&
           out.width == m.width && out.height == m.height && out.format == fmt &&
           out.chroma_width == cw && out.chroma_height == ch &&
           out.y_stride == m.width && out.uv_stride == cw &&
           out.y_data.len == m.width * m.height &&
           out.u_data.len == cw * ch && out.v_data.len == cw * ch &&
           plane_copy_valid(out.y_data.len, out.y_stride, w.pool_y8.len, yo8, m.y_stride, m.width, m.height) &&
           plane_copy_valid(out.u_data.len, out.uv_stride, w.pool_u8.len, uvo8, m.uv_stride, cw, ch) &&
           plane_copy_valid(out.v_data.len, out.uv_stride, w.pool_v8.len, uvo8, m.uv_stride, cw, ch) {
            out.color_space = cs;
            out.color_range = cr;
            out.keyframe = m.keyframe;
            ktv_vp8_copy_plane_rect(out.y_data[..], out.y_stride, w.pool_y8[..], yo8, m.y_stride, m.width, m.height);
            ktv_vp8_copy_plane_rect(out.u_data[..], out.uv_stride, w.pool_u8[..], uvo8, m.uv_stride, cw, ch);
            ktv_vp8_copy_plane_rect(out.v_data[..], out.uv_stride, w.pool_v8[..], uvo8, m.uv_stride, cw, ch);
            return VideoError.Ok;
        }
        return export_planar_frame(
            out, m.width, m.height, fmt, cs, cr, m.keyframe,
            w.pool_y8[..], yo8, m.y_stride,
            w.pool_u8[..], uvo8, m.uv_stride,
            w.pool_v8[..], uvo8,
        );
    }
    let yo = slot * w.y_slot_cap;
    let uvo = slot * w.uv_slot_cap;
    if m.bit_depth == 10 {
        return vp9_export_slot_10bit(w, m, yo, uvo, fmt, cs, cr, out);
    }
    let err = init_frame_meta(out, m.width, m.height, fmt, cs, cr);
    if !ok(err) { return err; }
    out.keyframe = m.keyframe;
    let y_black: u8 = if cr == ColorRange.Limited { 16 } else { 0 };
    vp9_export_u16_to_u8_plane(out.y_data, out.y_stride, out.width, out.height, y_black, w.pool_y[..], yo, m.y_stride);
    vp9_export_u16_to_u8_plane(out.u_data, out.uv_stride, out.chroma_width, out.chroma_height, 128, w.pool_u[..], uvo, m.uv_stride);
    vp9_export_u16_to_u8_plane(out.v_data, out.uv_stride, out.chroma_width, out.chroma_height, 128, w.pool_v[..], uvo, m.uv_stride);
    return VideoError.Ok;
}

fn vp9_finish_decoded_frame(dec: Vp9Decoder&, work: Vp9TileWork&, cur_s: i64, out: VideoFrame&) -> VideoError {
    vp9_adapt_frame_probs(dec);
    vp9_loopfilter_slot(work, dec.hdr, dec.lfi, cur_s);
    vp9_update_ref_map(dec, cur_s);

    dec.prev_slot = cur_s;
    dec.last_show_frame = dec.hdr.show_frame;
    dec.last_width = dec.hdr.width;
    dec.last_height = dec.hdr.height;
    if dec.hdr.seg.enabled { vp9_swap_seg_maps(work); }

    if !dec.hdr.show_frame { return VideoError.Ok; }
    let err = vp9_export_slot(work, cur_s, out);
    if !ok(err) { return err; }
    dec.last_shown = true;
    dec.frame_cnt += 1;
    return VideoError.Ok;
}

fn vp9_decode_single_frame(
    dec:  Vp9Decoder&,
    work: Vp9TileWork&,
    src:  const u8[:],
    out:  VideoFrame&,
) -> VideoError {
    dec.last_shown = false;
    let prev_frame_type = dec.hdr.frame_type;
    let prev_intra_only = dec.hdr.intra_only;

    let was_resync = dec.need_resync;
    let ok_hdr = vp9_parse_uncompressed_header(
        dec.hdr, src, dec.ref_frame_map[..],
        dec.slot_w[..], dec.slot_h[..], dec.slot_ssx[..], dec.slot_ssy[..],
        dec.need_resync, dec.fc, dec.fctx[..],
    );
    if !ok_hdr { return VideoError.InvalidHeader; }

    dec.last_frame_type = prev_frame_type;
    dec.last_intra_only = prev_intra_only;

    if dec.hdr.show_existing_frame {
        let slot_idx: i64 = dec.hdr.frame_to_show_idx;
        if slot_idx < 0 || slot_idx >= VP9_POOL_SLOTS { return VideoError.InvalidHeader; }
        let err = vp9_export_slot(work, slot_idx, out);
        if ok(err) {
            dec.last_shown = true;
            dec.frame_cnt += 1;
        }
        return err;
    }

    let ch_start = dec.hdr.compressed_header_off;
    let ch_end = ch_start + dec.hdr.first_partition_size;
    let cur_s = vp9_prepare_frame_decode(dec, was_resync, src[ch_start..ch_end]);
    if cur_s == -2 { return VideoError.InvalidHeader; }
    if cur_s < 0 { return VideoError.CorruptedBitstream; }

    vp9_alloc_slot(work, cur_s, dec.hdr);
    if !vp9_decode_tiles(work, cur_s, dec.prev_slot, dec.hdr, dec.fc, dec.counts, src[ch_end..src.len]) {
        return VideoError.CorruptedBitstream;
    }
    return vp9_finish_decoded_frame(dec, work, cur_s, out);
}

// Decodes one VP9 packet (single frame or Annex B superframe of up to 8 subframes).
// Sets `dec.last_shown = true` and fills `out` if any frame inside the packet is shown.
fn vp9_decode_packet(
    dec:  Vp9Decoder&,
    work: Vp9TileWork&,
    pkt:  const u8[:],
    out:  VideoFrame&,
) -> VideoError {
    dec.last_shown = false;
    var starts: i64[8] = [0; 8];
    var sizes:  i64[8] = [0; 8];
    let n = vp9_parse_superframe(pkt, starts[..], sizes[..]);
    guard n > 0 else { return VideoError.CorruptedBitstream; }

    var shown_any = false;
    for i in n {
        let s = starts[i];
        let e = s + sizes[i];
        let err = vp9_decode_single_frame(dec, work, pkt[s..e], out);
        if !ok(err) { return err; }
        if dec.last_shown { shown_any = true; }
    }
    dec.last_shown = shown_any;
    return VideoError.Ok;
}

fn vp9_telem_frame_type(hdr: const Vp9FrameHeader&) -> CodecFrameType {
    if vp9_is_intra_only(hdr) { return CodecFrameType.Intra; }
    if !hdr.show_frame { return CodecFrameType.AltRef; }
    return CodecFrameType.Inter;
}

fn vp9_telem_qp(hdr: const Vp9FrameHeader&, seg_id: i32) -> u8 {
    var q = hdr.base_qindex;
    let sid: i64 = seg_id;
    if hdr.seg.enabled && sid >= 0 && sid < 8 && (hdr.seg.feature_mask[sid] & 1) != 0 {
        let alt = hdr.seg.feature_data[sid * 4];
        q = if hdr.seg.abs_delta { alt } else { hdr.base_qindex + alt };
    }
    return iclip(q, 0, 255) as! u8;
}

fn vp9_capture_cell(dec: const Vp9Decoder&, work: const Vp9TileWork&, bx: i32, by: i32, telem: FrameTelemetry&) {
    let mi_col: i64 = bx * 2;
    let mi_row: i64 = by * 2;
    guard mi_col >= 0 && mi_col < dec.hdr.mi_cols && mi_row >= 0 && mi_row < dec.hdr.mi_rows else { return; }
    let gidx = mi_row * dec.hdr.mi_cols + mi_col;
    guard gidx >= 0 && gidx < work.mi_grid.len else { return; }
    let midx: i64 = work.mi_grid[gidx];
    guard midx >= 0 && midx < work.mi_pool.len else { return; }
    let mi = work.mi_pool[midx];
    let qp = vp9_telem_qp(dec.hdr, mi.segment_id);
    if !vp9_is_inter_mi(mi) {
        telemetry_record_cell(telem, bx, by, TELEM_MODE_INTRA, qp, 0, 0);
        return;
    }
    let mode = if mi.skip != 0 { TELEM_MODE_SKIP } else { TELEM_MODE_INTER };
    let mv = if mi.sb_type < VP9_BS_8X8 { mi.bmi_mv0[0] } else { mi.mv0 };
    let mv_x = iclip(mv.col, -32768, 32767) as! i16;
    let mv_y = iclip(mv.row, -32768, 32767) as! i16;
    telemetry_record_cell(telem, bx, by, mode, qp, mv_x, mv_y);
}

fn vp9_capture_telemetry(dec: const Vp9Decoder&, work: const Vp9TileWork&, coded_bytes: i64, telem: FrameTelemetry&) {
    telemetry_reset_frame(telem, dec.hdr.width, dec.hdr.height, 16, coded_bytes, vp9_telem_frame_type(dec.hdr));
    for by in 0..telem.grid_rows {
        for bx in 0..telem.grid_cols {
            vp9_capture_cell(dec, work, bx, by, telem);
        }
    }
    telemetry_finalize(telem);
}

// Decodes one VP9 packet and populates `telem` when `telem.enabled` is true.
fn vp9_decode_packet_with_telemetry(
    dec:   Vp9Decoder&,
    work:  Vp9TileWork&,
    pkt:   const u8[:],
    out:   VideoFrame&,
    telem: FrameTelemetry&,
) -> VideoError {
    if !telem.enabled { return vp9_decode_packet(dec, work, pkt, out); }
    dec.last_shown = false;
    var starts: i64[8] = [0; 8];
    var sizes:  i64[8] = [0; 8];
    let n = vp9_parse_superframe(pkt, starts[..], sizes[..]);
    guard n > 0 else { return VideoError.CorruptedBitstream; }

    var shown_any = false;
    for i in n {
        let s = starts[i];
        let e = s + sizes[i];
        let err = vp9_decode_single_frame(dec, work, pkt[s..e], out);
        if !ok(err) { return err; }
        if !dec.hdr.show_existing_frame {
            vp9_capture_telemetry(dec, work, e - s, telem);
        } else {
            telem.coded_bytes = e - s;
        }
        if dec.last_shown { shown_any = true; }
    }
    dec.last_shown = shown_any;
    return VideoError.Ok;
}
