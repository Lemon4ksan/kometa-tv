// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// VP9 coefficient detokenizer, block reconstruction, and tile partition decoder.
namespace kometa_video;

struct Vp9SlotMeta {
    valid:       bool = false,
    width:       i32  = 0,
    height:      i32  = 0,
    ssx:         i32  = 1,
    ssy:         i32  = 1,
    color_space: i32  = 0,
    color_range: i32  = 0,
    keyframe:    bool = false,
    mi_rows:     i32  = 0,
    mi_cols:     i32  = 0,
    y_stride:    i64  = 0,
    uv_stride:   i64  = 0,
}

const VP9_POOL_SLOTS: i64 = 10;

root struct Vp9TileWork {
    slots:       Vp9SlotMeta[10]  = [Vp9SlotMeta {}; 10],
    y_slot_cap:  i64              = 0,
    uv_slot_cap: i64              = 0,
    mv_slot_cap: i64              = 0,
    pool_y:      u8[>..]          = [],
    pool_u:      u8[>..]          = [],
    pool_v:      u8[>..]          = [],
    pool_mv:     Vp9MvRef[>..]    = [],
    full_coef:   u8[6336]         = [0; 6336],
    above_seg:   u8[>..]          = [],
    left_seg:    u8[8]            = [0; 8],
    above_ctx:   u8[>..]          = [],
    left_ctx:    u8[48]           = [0; 48],
    dqcoeff:     i32[1024]        = [0; 1024],
    mi_pool:     Vp9ModeInfo[>..] = [],
    mi_grid:     i32[>..]         = [],
    cur_seg:     u8[>..]          = [],
    prev_seg:    u8[>..]          = [],
}

fn vp9_align64(v: i64) -> i64 {
    return (v + 63) & ~63;
}

fn vp9_resize_zero_u8(buf: u8[>..]&, n: i64) {
    if buf.len == n {
        for i in n { buf[i] = 0; }
        return;
    }
    buf.clear();
    for _ in n { buf.push(0); }
}

fn vp9_resize_zero_i32(buf: i32[>..]&, n: i64, val: i32) {
    if buf.len == n {
        for i in n { buf[i] = val; }
        return;
    }
    buf.clear();
    for _ in n { buf.push(val); }
}

fn vp9_grow_u8_pool(buf: u8[>..]&, slots: const Vp9SlotMeta[:], old_cap: i64, new_cap: i64) {
    if new_cap <= old_cap { return; }
    let need = VP9_POOL_SLOTS * new_cap;
    while buf.len < need { buf.push(0); }
    for step in VP9_POOL_SLOTS - 1 {
        let s: i64 = VP9_POOL_SLOTS - 1 - step;
        if !slots[s].valid { continue; }
        let src0 = s * old_cap;
        let dst0 = s * new_cap;
        for j in old_cap {
            let k = old_cap - 1 - j;
            buf[dst0 + k] = buf[src0 + k];
        }
    }
}

fn vp9_grow_mv_pool(buf: Vp9MvRef[>..]&, slots: const Vp9SlotMeta[:], old_cap: i64, new_cap: i64) {
    if new_cap <= old_cap { return; }
    let need = VP9_POOL_SLOTS * new_cap;
    while buf.len < need { buf.push(Vp9MvRef { .. }); }
    for step in VP9_POOL_SLOTS - 1 {
        let s: i64 = VP9_POOL_SLOTS - 1 - step;
        if !slots[s].valid { continue; }
        let src0 = s * old_cap;
        let dst0 = s * new_cap;
        for j in old_cap {
            let k = old_cap - 1 - j;
            buf[dst0 + k] = buf[src0 + k];
        }
    }
}

fn vp9_alloc_slot(w: Vp9TileWork&, slot: i64, hdr: const Vp9FrameHeader&) {
    guard slot >= 0 && slot < VP9_POOL_SLOTS else { return; }
    let cw: i64 = (hdr.width + hdr.subsampling_x) >> hdr.subsampling_x;
    let ch: i64 = (hdr.height + hdr.subsampling_y) >> hdr.subsampling_y;
    let ys = vp9_align64(hdr.width);
    let uvs = vp9_align64(cw);
    let y_need = ys * vp9_align64(hdr.height);
    let uv_need = uvs * vp9_align64(ch);
    let mv_need: i64 = hdr.mi_rows * hdr.mi_cols;

    if y_need > w.y_slot_cap {
        vp9_grow_u8_pool(w.pool_y, w.slots[..], w.y_slot_cap, y_need);
        w.y_slot_cap = y_need;
    }
    if uv_need > w.uv_slot_cap {
        vp9_grow_u8_pool(w.pool_u, w.slots[..], w.uv_slot_cap, uv_need);
        vp9_grow_u8_pool(w.pool_v, w.slots[..], w.uv_slot_cap, uv_need);
        w.uv_slot_cap = uv_need;
    }
    if mv_need > w.mv_slot_cap {
        vp9_grow_mv_pool(w.pool_mv, w.slots[..], w.mv_slot_cap, mv_need);
        w.mv_slot_cap = mv_need;
    }

    let yo = slot * w.y_slot_cap;
    let uvo = slot * w.uv_slot_cap;
    let mvo = slot * w.mv_slot_cap;
    for i in y_need { w.pool_y[yo + i] = 0; }
    for i in uv_need {
        w.pool_u[uvo + i] = 0;
        w.pool_v[uvo + i] = 0;
    }
    for i in mv_need { w.pool_mv[mvo + i] = Vp9MvRef { .. }; }

    w.slots[slot] = Vp9SlotMeta {
        valid:       true,
        width:       hdr.width,
        height:      hdr.height,
        ssx:         hdr.subsampling_x,
        ssy:         hdr.subsampling_y,
        color_space: hdr.color_space,
        color_range: hdr.color_range,
        keyframe:    hdr.frame_type == VP9_KEY_FRAME,
        mi_rows:     hdr.mi_rows,
        mi_cols:     hdr.mi_cols,
        y_stride:    ys,
        uv_stride:   uvs,
    };
}

fn vp9_copy_plane_crop(dst: u8[>..]&, dst_s: i64, src: const u8[:], src_o: i64, src_s: i64, w: i64, h: i64) {
    for r in h {
        let doff = r * dst_s;
        let soff = src_o + r * src_s;
        for c in w { dst[doff + c] = src[soff + c]; }
    }
}

fn vp9_export_slot(w: const Vp9TileWork&, slot: i64, out: VideoFrame&) -> VideoError {
    guard slot >= 0 && slot < VP9_POOL_SLOTS && w.slots[slot].valid else { return VideoError.InvalidHeader; }
    let m = w.slots[slot];
    let fmt = if m.ssx == 0 && m.ssy == 0 {
        PixelFormat.Yuv444p
    } else if m.ssx == 1 && m.ssy == 0 {
        PixelFormat.Yuv422p
    } else {
        PixelFormat.Yuv420p
    };
    let cs = if m.color_space == 2 {
        ColorSpace.Bt709
    } else if m.color_space == 5 {
        ColorSpace.Bt2020
    } else {
        ColorSpace.Bt601
    };
    let cr = if m.color_range != 0 { ColorRange.Full } else { ColorRange.Limited };
    let err = alloc_frame(out, m.width, m.height, fmt, cs, cr);
    if !ok(err) { return err; }
    out.keyframe = m.keyframe;
    let yo = slot * w.y_slot_cap;
    let uvo = slot * w.uv_slot_cap;
    vp9_copy_plane_crop(out.y_data, out.y_stride, w.pool_y[..], yo, m.y_stride, out.width, out.height);
    vp9_copy_plane_crop(out.u_data, out.uv_stride, w.pool_u[..], uvo, m.uv_stride, out.chroma_width, out.chroma_height);
    vp9_copy_plane_crop(out.v_data, out.uv_stride, w.pool_v[..], uvo, m.uv_stride, out.chroma_width, out.chroma_height);
    return VideoError.Ok;
}

fn vp9_build_full_coef_probs(fc: const Vp9FrameContext&, full: u8[:]) {
    for m in 576 {
        vp9_model_to_full_probs(fc.coef_probs[..], m * 3, full[m * 11..m * 11 + 11]);
    }
}

fn vp9_plane_ss(plane: i64, ssx: i32, ssy: i32) -> i32, i32 {
    if plane == 0 { return 0, 0; }
    return ssx, ssy;
}

fn vp9_tx_type_for_block(
    hdr:   const Vp9FrameHeader&,
    mi:    const Vp9ModeInfo&,
    plane: i64,
    mode:  i32,
) -> i32 {
    if plane != 0 || hdr.lossless || mi.tx_size == VP9_TX_32X32 || vp9_is_inter_mi(mi) {
        return VP9_DCT_DCT;
    }
    return VP9_INTRA_TX_TYPE[mode];
}

fn vp9_scan_pos(tx_size: i32, tx_type: i32, c: i64) -> i64 {
    if tx_size == VP9_TX_4X4 {
        if tx_type == VP9_ADST_DCT { return VP9_SCAN_4X4_ROW[c]; }
        if tx_type == VP9_DCT_ADST { return VP9_SCAN_4X4_COL[c]; }
        return VP9_SCAN_4X4_DEF[c];
    }
    if tx_size == VP9_TX_8X8 {
        if tx_type == VP9_ADST_DCT { return VP9_SCAN_8X8_ROW[c]; }
        if tx_type == VP9_DCT_ADST { return VP9_SCAN_8X8_COL[c]; }
        return VP9_SCAN_8X8_DEF[c];
    }
    if tx_size == VP9_TX_16X16 {
        if tx_type == VP9_ADST_DCT { return VP9_SCAN_16X16_ROW[c]; }
        if tx_type == VP9_DCT_ADST { return VP9_SCAN_16X16_COL[c]; }
        return VP9_SCAN_16X16_DEF[c];
    }
    return VP9_SCAN_32X32_DEF[c];
}

fn vp9_nb_pair(tx_size: i32, tx_type: i32, c: i64) -> i64, i64 {
    let i = c * 2;
    if tx_size == VP9_TX_4X4 {
        if tx_type == VP9_ADST_DCT { return VP9_NB_4X4_ROW[i], VP9_NB_4X4_ROW[i + 1]; }
        if tx_type == VP9_DCT_ADST { return VP9_NB_4X4_COL[i], VP9_NB_4X4_COL[i + 1]; }
        return VP9_NB_4X4_DEF[i], VP9_NB_4X4_DEF[i + 1];
    }
    if tx_size == VP9_TX_8X8 {
        if tx_type == VP9_ADST_DCT { return VP9_NB_8X8_ROW[i], VP9_NB_8X8_ROW[i + 1]; }
        if tx_type == VP9_DCT_ADST { return VP9_NB_8X8_COL[i], VP9_NB_8X8_COL[i + 1]; }
        return VP9_NB_8X8_DEF[i], VP9_NB_8X8_DEF[i + 1];
    }
    if tx_size == VP9_TX_16X16 {
        if tx_type == VP9_ADST_DCT { return VP9_NB_16X16_ROW[i], VP9_NB_16X16_ROW[i + 1]; }
        if tx_type == VP9_DCT_ADST { return VP9_NB_16X16_COL[i], VP9_NB_16X16_COL[i + 1]; }
        return VP9_NB_16X16_DEF[i], VP9_NB_16X16_DEF[i + 1];
    }
    return VP9_NB_32X32_DEF[i], VP9_NB_32X32_DEF[i + 1];
}

fn vp9_read_cat_bits(d: Vp8BoolDecoder&, src: const u8[:], probs: const u8[:], n: i64) -> i32 {
    var v: i32 = 0;
    for i in n { v = (v << 1) | d.read_bool(src, probs[i]); }
    return v;
}

fn vp9_read_coef_cat_val(d: Vp8BoolDecoder&, src: const u8[:], full: const u8[:], fo: i64) -> i32, u8 {
    if d.read_bool(src, full[fo + 3]) == 0 {
        if d.read_bool(src, full[fo + 4]) != 0 {
            return 3 + d.read_bool(src, full[fo + 5]), 3;
        }
        return 2, 2;
    }
    if d.read_bool(src, full[fo + 6]) == 0 {
        if d.read_bool(src, full[fo + 7]) != 0 {
            return 7 + vp9_read_cat_bits(d, src, VP9_CAT2_PROB[..], 2), 4;
        }
        return 5 + vp9_read_cat_bits(d, src, VP9_CAT1_PROB[..], 1), 4;
    }
    if d.read_bool(src, full[fo + 8]) == 0 {
        if d.read_bool(src, full[fo + 9]) != 0 {
            return 19 + vp9_read_cat_bits(d, src, VP9_CAT4_PROB[..], 4), 5;
        }
        return 11 + vp9_read_cat_bits(d, src, VP9_CAT3_PROB[..], 3), 5;
    }
    if d.read_bool(src, full[fo + 10]) != 0 {
        return 67 + vp9_read_cat_bits(d, src, VP9_CAT6_PROB[..], 14), 5;
    }
    return 35 + vp9_read_cat_bits(d, src, VP9_CAT5_PROB[..], 5), 5;
}

fn vp9_coef_band(tx_size: i32, c: i64) -> i64 {
    if tx_size == VP9_TX_4X4 { return VP9_COEFBAND_4X4[c]; }
    return VP9_COEFBAND_8X8PLUS[c];
}

fn vp9_next_coef_ctx(tx_size: i32, tx_type: i32, c: i64, tok_cache: const u8[:]) -> i64 {
    let nb0, nb1 = vp9_nb_pair(tx_size, tx_type, c);
    let t0: i64 = tok_cache[nb0];
    let t1: i64 = tok_cache[nb1];
    return (1 + t0 + t1) >> 1;
}

fn vp9_skip_zero_coefs(
    full:          const u8[:],
    counts:        Vp9FrameCounts&,
    update_counts: bool,
    tx_size:       i32,
    tx_type:       i32,
    pl:            i64,
    rf:            i64,
    max_eob:       i64,
    dq_ac:         i32,
    tok_cache:     u8[:],
    d:             Vp8BoolDecoder&,
    src:           const u8[:],
    c:             i64&,
    ctx:           i64&,
    eob_off:       i64&,
    fo:            i64&,
    dqv:           i32&,
) -> bool {
    while d.read_bool(src, full[fo + 1]) == 0 {
        if update_counts { counts.coef[eob_off * 4 + VP9_ZERO_TOKEN] += 1; }
        dqv = dq_ac;
        tok_cache[vp9_scan_pos(tx_size, tx_type, c)] = 0;
        c += 1;
        if c >= max_eob { return true; }
        ctx = vp9_next_coef_ctx(tx_size, tx_type, c, tok_cache);
        let band = vp9_coef_band(tx_size, c);
        eob_off = vp9_eob_count_off(tx_size, pl, rf, band, ctx);
        fo = eob_off * 11;
    }
    return false;
}

fn vp9_read_nonzero_coef(
    full:          const u8[:],
    counts:        Vp9FrameCounts&,
    update_counts: bool,
    eob_off:       i64,
    fo:            i64,
    dqv:           i32,
    dq_shift:      i32,
    d:             Vp8BoolDecoder&,
    src:           const u8[:],
) -> i32, u8 {
    var val: i32 = 1;
    var tc:  u8  = 1;
    if d.read_bool(src, full[fo + 2]) != 0 {
        if update_counts { counts.coef[eob_off * 4 + VP9_TWO_TOKEN] += 1; }
        val, tc = vp9_read_coef_cat_val(d, src, full, fo);
    } else if update_counts {
        counts.coef[eob_off * 4 + VP9_ONE_TOKEN] += 1;
    }
    let qv = (((val as! i64) * dqv) >> dq_shift) as! i32;
    let signed_q = if d.read_bool(src, 128) != 0 { -qv } else { qv };
    return signed_q, tc;
}

fn vp9_decode_coef_step(
    w:             Vp9TileWork&,
    counts:        Vp9FrameCounts&,
    update_counts: bool,
    tx_size:       i32,
    tx_type:       i32,
    pl:            i64,
    rf:            i64,
    max_eob:       i64,
    dq_ac:         i32,
    dq_shift:      i32,
    tok_cache:     u8[:],
    d:             Vp8BoolDecoder&,
    src:           const u8[:],
    c:             i64&,
    ctx:           i64&,
    dqv:           i32&,
) -> bool {
    let band = vp9_coef_band(tx_size, c);
    var eob_off = vp9_eob_count_off(tx_size, pl, rf, band, ctx);
    var fo = eob_off * 11;
    if update_counts { counts.eob_branch[eob_off] += 1; }
    if d.read_bool(src, w.full_coef[fo]) == 0 {
        if update_counts { counts.coef[eob_off * 4 + VP9_EOB_MODEL_TOKEN] += 1; }
        return false;
    }
    if vp9_skip_zero_coefs(w.full_coef[..], counts, update_counts, tx_size, tx_type, pl, rf, max_eob, dq_ac, tok_cache, d, src, c, ctx, eob_off, fo, dqv) {
        return false;
    }
    let sq, tc = vp9_read_nonzero_coef(w.full_coef[..], counts, update_counts, eob_off, fo, dqv, dq_shift, d, src);
    let sc = vp9_scan_pos(tx_size, tx_type, c);
    tok_cache[sc] = tc;
    w.dqcoeff[sc] = sq;
    c += 1;
    ctx = vp9_next_coef_ctx(tx_size, tx_type, c, tok_cache);
    dqv = dq_ac;
    return true;
}

fn vp9_decode_coefs(
    w:             Vp9TileWork&,
    counts:        Vp9FrameCounts&,
    update_counts: bool,
    plane:         i64,
    tx_size:       i32,
    tx_type:       i32,
    is_inter:      bool,
    dq_dc:         i32,
    dq_ac:         i32,
    ctx_in:        i64,
    d:             Vp8BoolDecoder&,
    src:           const u8[:],
) -> i32 {
    let max_eob: i64 = 16 << (tx_size << 1);
    for i in max_eob { w.dqcoeff[i] = 0; }
    var tok_cache: u8[1024] = [0; 1024];
    let pl:       i64 = if plane > 0 { 1 } else { 0 };
    let rf:       i64 = if is_inter { 1 } else { 0 };
    let dq_shift: i32 = if tx_size == VP9_TX_32X32 { 1 } else { 0 };
    var dqv = dq_dc;
    var ctx = ctx_in;
    var c: i64 = 0;

    while c < max_eob {
        if !vp9_decode_coef_step(w, counts, update_counts, tx_size, tx_type, pl, rf, max_eob, dq_ac, dq_shift, tok_cache[..], d, src, c, ctx, dqv) {
            break;
        }
    }
    return c as! i32;
}

fn vp9_ctx_off_above(plane: i64, aligned_cols: i64, mi_col: i32, ssx: i32, x: i64) -> i64 {
    let mc: i64 = mi_col;
    return plane * (2 * aligned_cols) + ((mc << 1) >> ssx) + x;
}

fn vp9_ctx_off_left(plane: i64, mi_row: i32, ssy: i32, y: i64) -> i64 {
    let mr: i64 = mi_row & 7;
    return plane * 16 + ((mr << 1) >> ssy) + y;
}

fn vp9_sum_block_ctx(w: const Vp9TileWork&, ao: i64, lo: i64, nb: i64) -> i64 {
    var ca: i64 = 0;
    var cl: i64 = 0;
    for k in nb {
        if w.above_ctx[ao + k] != 0 { ca = 1; }
        if w.left_ctx[lo + k] != 0 { cl = 1; }
    }
    return ca + cl;
}

fn vp9_store_block_ctx(w: Vp9TileWork&, ao: i64, lo: i64, nb: i64, x: i64, y: i64, max_w: i64, max_h: i64, nz: u8) {
    for k in nb {
        w.above_ctx[ao + k] = if x + k < max_w { nz } else { 0 };
        w.left_ctx[lo + k] = if y + k < max_h { nz } else { 0 };
    }
}

fn vp9_decode_block_tokens(
    w:            Vp9TileWork&,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    tx_size:      i32,
    tx_type:      i32,
    x:            i64,
    y:            i64,
    max_w:        i64,
    max_h:        i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> i32 {
    let ssx, ssy = vp9_plane_ss(plane, hdr.subsampling_x, hdr.subsampling_y);
    let ao = vp9_ctx_off_above(plane, aligned_cols, ctx.mi_col, ssx, x);
    let lo = vp9_ctx_off_left(plane, ctx.mi_row, ssy, y);
    let nb: i64 = 1 << tx_size;
    let init_ctx = vp9_sum_block_ctx(w, ao, lo, nb);
    let si: i64 = mi.segment_id * 2;
    let dq_dc = if plane == 0 { hdr.y_dequant[si] } else { hdr.uv_dequant[si] };
    let dq_ac = if plane == 0 { hdr.y_dequant[si + 1] } else { hdr.uv_dequant[si + 1] };
    let eob = vp9_decode_coefs(
        w, counts, !hdr.frame_parallel_decoding, plane, tx_size, tx_type, vp9_is_inter_mi(mi), dq_dc, dq_ac, init_ctx, d, src,
    );
    vp9_store_block_ctx(w, ao, lo, nb, x, y, max_w, max_h, if eob > 0 { 1 } else { 0 });
    return eob;
}

fn vp9_reset_skip_ctx(
    w:            Vp9TileWork&,
    hdr:          const Vp9FrameHeader&,
    ctx:          const Vp9MiContext&,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
) {
    for plane in 3 {
        let ssx, ssy = vp9_plane_ss(plane, hdr.subsampling_x, hdr.subsampling_y);
        let n4_w = (bw << 1) >> ssx;
        let n4_h = (bh << 1) >> ssy;
        let ao = vp9_ctx_off_above(plane, aligned_cols, ctx.mi_col, ssx, 0);
        let lo = vp9_ctx_off_left(plane, ctx.mi_row, ssy, 0);
        for k in n4_w { w.above_ctx[ao + k] = 0; }
        for k in n4_h { w.left_ctx[lo + k] = 0; }
    }
}

fn vp9_slot_stride(w: const Vp9TileWork&, slot: i64, plane: i64) -> i64 {
    return if plane == 0 { w.slots[slot].y_stride } else { w.slots[slot].uv_stride };
}

fn vp9_slot_predict_intra(
    w:         Vp9TileWork&,
    slot:      i64,
    plane:     i64,
    off:       i64,
    stride:    i64,
    x0:        i64,
    y0:        i64,
    fw:        i64,
    fh:        i64,
    tx_size:   i32,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
) {
    if plane == 0 {
        let s0 = slot * w.y_slot_cap;
        vp9_predict_intra_block(w.pool_y[s0..s0 + w.y_slot_cap], off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr);
    } else if plane == 1 {
        let s0 = slot * w.uv_slot_cap;
        vp9_predict_intra_block(w.pool_u[s0..s0 + w.uv_slot_cap], off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr);
    } else {
        let s0 = slot * w.uv_slot_cap;
        vp9_predict_intra_block(w.pool_v[s0..s0 + w.uv_slot_cap], off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr);
    }
}

fn vp9_slot_inv_txfm_add(
    w:        Vp9TileWork&,
    slot:     i64,
    plane:    i64,
    off:      i64,
    stride:   i64,
    tx_size:  i32,
    tx_type:  i32,
    lossless: bool,
    eob:      i32,
) {
    if plane == 0 {
        let s0 = slot * w.y_slot_cap;
        vp9_inv_txfm_add(w.pool_y[s0..s0 + w.y_slot_cap], off, stride, w.dqcoeff[..], tx_size, tx_type, lossless, eob);
    } else if plane == 1 {
        let s0 = slot * w.uv_slot_cap;
        vp9_inv_txfm_add(w.pool_u[s0..s0 + w.uv_slot_cap], off, stride, w.dqcoeff[..], tx_size, tx_type, lossless, eob);
    } else {
        let s0 = slot * w.uv_slot_cap;
        vp9_inv_txfm_add(w.pool_v[s0..s0 + w.uv_slot_cap], off, stride, w.dqcoeff[..], tx_size, tx_type, lossless, eob);
    }
}

fn vp9_recon_intra_tx(
    w:            Vp9TileWork&,
    cur_slot:     i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    tx_size:      i32,
    row:          i64,
    col:          i64,
    n4_w:         i64,
    max_w:        i64,
    max_h:        i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) {
    let ssx, ssy = vp9_plane_ss(plane, hdr.subsampling_x, hdr.subsampling_y);
    let x0: i64 = ((ctx.mi_col * 8) >> ssx) + col * 4;
    let y0: i64 = ((ctx.mi_row * 8) >> ssy) + row * 4;
    let fw: i64 = (hdr.mi_cols * 8) >> ssx;
    let fh: i64 = (hdr.mi_rows * 8) >> ssy;
    let mode = if plane != 0 {
        mi.uv_mode
    } else if mi.sb_type < VP9_BS_8X8 {
        mi.bmi_mode[(row << 1) + col]
    } else {
        mi.mode
    };
    let stride = vp9_slot_stride(w, cur_slot, plane);
    let off = y0 * stride + x0;
    let txw: i64 = 1 << tx_size;
    vp9_slot_predict_intra(
        w, cur_slot, plane, off, stride, x0, y0, fw, fh, tx_size, mode,
        row != 0 || ctx.above_idx >= 0,
        col != 0 || ctx.left_idx >= 0,
        col + txw < n4_w,
    );
    if mi.skip == 0 {
        let tx_type = vp9_tx_type_for_block(hdr, mi, plane, mode);
        let eob = vp9_decode_block_tokens(w, hdr, counts, ctx, mi, plane, tx_size, tx_type, col, row, max_w, max_h, aligned_cols, d, src);
        if eob > 0 { vp9_slot_inv_txfm_add(w, cur_slot, plane, off, stride, tx_size, tx_type, hdr.lossless, eob); }
    }
}

fn vp9_round_mv_q2(v: i32) -> i32 {
    return (if v < 0 { v - 1 } else { v + 1 }) / 2;
}

fn vp9_bmi_mv(mi: const Vp9ModeInfo&, ref_idx: i64, idx: i64) -> Vp9Mv {
    return if ref_idx == 0 { mi.bmi_mv0[idx] } else { mi.bmi_mv1[idx] };
}

fn vp9_avg_mv_q4(mi: const Vp9ModeInfo&, ref_idx: i64) -> Vp9Mv {
    var sr: i32 = 0;
    var sc: i32 = 0;
    for k in 4 {
        let m = vp9_bmi_mv(mi, ref_idx, k);
        sr += m.row;
        sc += m.col;
    }
    let dr = if sr >= 0 { 2 } else { -2 };
    let dc = if sc >= 0 { 2 } else { -2 };
    return Vp9Mv { row: ((sr + dr) / 4) as! i32, col: ((sc + dc) / 4) as! i32 };
}

fn vp9_avg_split_mv(mi: const Vp9ModeInfo&, ref_idx: i64, blk: i64, ssx: i32, ssy: i32) -> Vp9Mv {
    if ssx == 0 && ssy == 0 { return vp9_bmi_mv(mi, ref_idx, blk); }
    if ssx != 0 && ssy != 0 { return vp9_avg_mv_q4(mi, ref_idx); }
    let off: i64 = if ssy != 0 { 2 } else { 1 };
    let a = vp9_bmi_mv(mi, ref_idx, blk);
    let b = vp9_bmi_mv(mi, ref_idx, blk + off);
    return Vp9Mv { row: vp9_round_mv_q2(a.row + b.row), col: vp9_round_mv_q2(a.col + b.col) };
}

fn vp9_slot_predict_inter(
    pbuf:    u8[:],
    cap:     i64,
    cur_s:   i64,
    ref_s:   i64,
    rstride: i64,
    dstride: i64,
    ref_w:   i64,
    ref_h:   i64,
    xs:      i32,
    ys:      i32,
    x_blk:   i32,
    y_blk:   i32,
    bw_px:   i32,
    bh_px:   i32,
    pw:      i64,
    ph:      i64,
    mi_x:    i32,
    mi_y:    i32,
    ssx:     i32,
    ssy:     i32,
    ctx:     const Vp9MiContext&,
    mv:      const Vp9Mv&,
    flt:     i32,
    sf:      const Vp9ScaleFactor&,
    avg:     bool,
) {
    let r0 = ref_s * cap;
    let d0 = cur_s * cap;
    let doff: i64 = (ys + y_blk) * dstride + (xs + x_blk);
    vp9_predict_inter_plane(
        pbuf[r0..r0 + cap], rstride, ref_w, ref_h,
        pbuf[d0..d0 + cap], doff, dstride, xs, ys,
        x_blk, y_blk, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy,
        ctx.mb_to_left, ctx.mb_to_right, ctx.mb_to_top, ctx.mb_to_bottom,
        mv.row, mv.col, flt, sf, avg,
    );
}

fn vp9_slot_predict_plane(
    w:        Vp9TileWork&,
    plane:    i64,
    cur_s:    i64,
    slot_idx: i64,
    ref_w:    i64,
    ref_h:    i64,
    xs:       i32,
    ys:       i32,
    xb:       i32,
    yb:       i32,
    bw_px:    i32,
    bh_px:    i32,
    pw:       i64,
    ph:       i64,
    ssx:      i32,
    ssy:      i32,
    ctx:      const Vp9MiContext&,
    mv:       const Vp9Mv&,
    flt:      i32,
    sf:       const Vp9ScaleFactor&,
    avg:      bool,
) {
    let rstride = vp9_slot_stride(w, slot_idx, plane);
    let dstride = vp9_slot_stride(w, cur_s, plane);
    let mi_x = ctx.mi_col * 8;
    let mi_y = ctx.mi_row * 8;
    if plane == 0 {
        vp9_slot_predict_inter(w.pool_y[..], w.y_slot_cap, cur_s, slot_idx, rstride, dstride, ref_w, ref_h, xs, ys, xb, yb, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy, ctx, mv, flt, sf, avg);
    } else if plane == 1 {
        vp9_slot_predict_inter(w.pool_u[..], w.uv_slot_cap, cur_s, slot_idx, rstride, dstride, ref_w, ref_h, xs, ys, xb, yb, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy, ctx, mv, flt, sf, avg);
    } else {
        vp9_slot_predict_inter(w.pool_v[..], w.uv_slot_cap, cur_s, slot_idx, rstride, dstride, ref_w, ref_h, xs, ys, xb, yb, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy, ctx, mv, flt, sf, avg);
    }
}

fn vp9_build_inter_sub8x8_plane(
    w:        Vp9TileWork&,
    cur_s:    i64,
    slot_idx: i64,
    ctx:      const Vp9MiContext&,
    mi:       const Vp9ModeInfo&,
    plane:    i64,
    n4_w:     i64,
    n4_h:     i64,
    ref_idx:  i64,
    ref_w:    i64,
    ref_h:    i64,
    xs:       i32,
    ys:       i32,
    ssx:      i32,
    ssy:      i32,
    sf:       const Vp9ScaleFactor&,
) {
    let bw_px: i32 = (n4_w * 4) as! i32;
    let bh_px: i32 = (n4_h * 4) as! i32;
    var blk: i64 = 0;
    for row in n4_h {
        for col in n4_w {
            let mv = vp9_avg_split_mv(mi, ref_idx, blk, ssx, ssy);
            vp9_slot_predict_plane(w, plane, cur_s, slot_idx, ref_w, ref_h, xs, ys, (col * 4) as! i32, (row * 4) as! i32, bw_px, bh_px, 4, 4, ssx, ssy, ctx, mv, mi.interp_filter, sf, ref_idx == 1);
            blk += 1;
        }
    }
}

fn vp9_build_inter_plane_blk(
    w:       Vp9TileWork&,
    cur_s:   i64,
    hdr:     const Vp9FrameHeader&,
    ctx:     const Vp9MiContext&,
    mi:      const Vp9ModeInfo&,
    plane:   i64,
    n4_w:    i64,
    n4_h:    i64,
    ref_idx: i64,
) -> bool {
    let rf = if ref_idx == 0 { mi.ref0 } else { mi.ref1 };
    let slot_idx: i64 = hdr.ref_frame_idx[rf - 1];
    if slot_idx < 0 || slot_idx >= VP9_POOL_SLOTS || slot_idx == cur_s || !w.slots[slot_idx].valid { return false; }
    var sf = Vp9ScaleFactor { .. };
    vp9_setup_scale_factors(sf, w.slots[slot_idx].width, w.slots[slot_idx].height, hdr.width, hdr.height);
    if !sf.valid { return false; }

    let ssx, ssy = vp9_plane_ss(plane, hdr.subsampling_x, hdr.subsampling_y);
    let ref_w: i64 = (w.slots[slot_idx].width + ssx) >> ssx;
    let ref_h: i64 = (w.slots[slot_idx].height + ssy) >> ssy;
    let xs:    i32 = (ctx.mi_col * 8) >> ssx;
    let ys:    i32 = (ctx.mi_row * 8) >> ssy;
    if mi.sb_type < VP9_BS_8X8 {
        vp9_build_inter_sub8x8_plane(w, cur_s, slot_idx, ctx, mi, plane, n4_w, n4_h, ref_idx, ref_w, ref_h, xs, ys, ssx, ssy, sf);
        return true;
    }
    let bw_px: i32 = (n4_w * 4) as! i32;
    let bh_px: i32 = (n4_h * 4) as! i32;
    let mv = if ref_idx == 0 { mi.mv0 } else { mi.mv1 };
    vp9_slot_predict_plane(w, plane, cur_s, slot_idx, ref_w, ref_h, xs, ys, 0, 0, bw_px, bh_px, bw_px, bh_px, ssx, ssy, ctx, mv, mi.interp_filter, sf, ref_idx == 1);
    return true;
}

fn vp9_build_inter_sb(
    w:     Vp9TileWork&,
    cur_s: i64,
    hdr:   const Vp9FrameHeader&,
    ctx:   const Vp9MiContext&,
    mi:    const Vp9ModeInfo&,
    bw:    i64,
    bh:    i64,
) -> bool {
    let nref: i64 = if vp9_has_second_ref(mi) { 2 } else { 1 };
    for r in nref {
        for plane in 3 {
            let ssx, ssy = vp9_plane_ss(plane, hdr.subsampling_x, hdr.subsampling_y);
            let n4_w = (bw << 1) >> ssx;
            let n4_h = (bh << 1) >> ssy;
            if !vp9_build_inter_plane_blk(w, cur_s, hdr, ctx, mi, plane, n4_w, n4_h, r) {
                return false;
            }
        }
    }
    return true;
}

fn vp9_plane_tx_bounds(
    hdr:   const Vp9FrameHeader&,
    ctx:   const Vp9MiContext&,
    mi:    const Vp9ModeInfo&,
    plane: i64,
    bw:    i64,
    bh:    i64,
) -> i32, i64, i64, i64 {
    let ssx, ssy = vp9_plane_ss(plane, hdr.subsampling_x, hdr.subsampling_y);
    let tx = if plane == 0 { mi.tx_size } else { vp9_uv_tx_size(mi.sb_type, mi.tx_size, ssx, ssy) };
    let n4_w = (bw << 1) >> ssx;
    let n4_h = (bh << 1) >> ssy;
    let mw = n4_w + (if ctx.mb_to_right >= 0 { 0 } else { (ctx.mb_to_right >> (5 + ssx)) as! i64 });
    let mh = n4_h + (if ctx.mb_to_bottom >= 0 { 0 } else { (ctx.mb_to_bottom >> (5 + ssy)) as! i64 });
    return tx, n4_w, mw, mh;
}

fn vp9_recon_intra_sb(
    w:            Vp9TileWork&,
    cur_s:        i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) {
    for plane in 3 {
        let tx, n4_w, mw, mh = vp9_plane_tx_bounds(hdr, ctx, mi, plane, bw, bh);
        let step: i64 = 1 << tx;
        var r: i64 = 0;
        while r < mh {
            var c: i64 = 0;
            while c < mw {
                vp9_recon_intra_tx(w, cur_s, hdr, counts, ctx, mi, plane, tx, r, c, n4_w, mw, mh, aligned_cols, d, src);
                c += step;
            }
            r += step;
        }
    }
}

fn vp9_recon_inter_plane(
    w:            Vp9TileWork&,
    cur_s:        i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> i32 {
    let ssx, ssy = vp9_plane_ss(plane, hdr.subsampling_x, hdr.subsampling_y);
    let tx, _, mw, mh = vp9_plane_tx_bounds(hdr, ctx, mi, plane, bw, bh);
    let stride = vp9_slot_stride(w, cur_s, plane);
    let x0_base: i64 = (ctx.mi_col * 8) >> ssx;
    let y0_base: i64 = (ctx.mi_row * 8) >> ssy;
    let step:    i64 = 1 << tx;
    var tot: i32 = 0;
    var r:   i64 = 0;
    while r < mh {
        var c: i64 = 0;
        while c < mw {
            let eob = vp9_decode_block_tokens(w, hdr, counts, ctx, mi, plane, tx, VP9_DCT_DCT, c, r, mw, mh, aligned_cols, d, src);
            if eob > 0 {
                let off = (y0_base + r * 4) * stride + x0_base + c * 4;
                vp9_slot_inv_txfm_add(w, cur_s, plane, off, stride, tx, VP9_DCT_DCT, hdr.lossless, eob);
            }
            tot += eob;
            c += step;
        }
        r += step;
    }
    return tot;
}

fn vp9_recon_block_pixels(
    w:            Vp9TileWork&,
    cur_s:        i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           Vp9ModeInfo&,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> bool {
    if !vp9_is_inter_mi(mi) {
        vp9_recon_intra_sb(w, cur_s, hdr, counts, ctx, mi, bw, bh, aligned_cols, d, src);
        return true;
    }
    if !vp9_build_inter_sb(w, cur_s, hdr, ctx, mi, bw, bh) { return false; }
    if mi.skip != 0 { return true; }
    var eob_tot: i32 = 0;
    for plane in 3 {
        eob_tot += vp9_recon_inter_plane(w, cur_s, hdr, counts, ctx, mi, plane, bw, bh, aligned_cols, d, src);
    }
    if mi.sb_type >= VP9_BS_8X8 && eob_tot == 0 { mi.skip = 1; }
    return true;
}

fn vp9_dec_part_ctx(w: const Vp9TileWork&, mi_row: i32, mi_col: i32, bsl: i32) -> i64 {
    let a = ((w.above_seg[mi_col] as! i32) >> bsl) & 1;
    let l = ((w.left_seg[mi_row & 7] as! i32) >> bsl) & 1;
    return (l * 2 + a) + bsl * 4;
}

fn vp9_dec_update_part_ctx(w: Vp9TileWork&, mi_row: i32, mi_col: i32, subsize: i32, bw: i64) {
    let a = VP9_PART_CTX_ABOVE[subsize];
    let l = VP9_PART_CTX_LEFT[subsize];
    let lr: i64 = mi_row & 7;
    for k in bw {
        w.above_seg[mi_col + k] = a;
        w.left_seg[lr + k] = l;
    }
}

fn vp9_read_partition(
    w:          const Vp9TileWork&,
    probs:      const u8[:],
    counts:     Vp9FrameCounts&,
    update_cnt: bool,
    mi_row:     i32,
    mi_col:     i32,
    has_rows:   bool,
    has_cols:   bool,
    bsl:        i32,
    d:          Vp8BoolDecoder&,
    src:        const u8[:],
) -> i32 {
    let ctx = vp9_dec_part_ctx(w, mi_row, mi_col, bsl);
    let po = ctx * 3;
    var p = VP9_PART_SPLIT;
    if has_rows && has_cols {
        p = d.read_tree(src, VP9_PARTITION_TREE[..], probs[po..po + 3]);
    } else if !has_rows && has_cols {
        p = if d.read_bool(src, probs[po + 1]) != 0 { VP9_PART_SPLIT } else { VP9_PART_HORZ };
    } else if has_rows && !has_cols {
        p = if d.read_bool(src, probs[po + 2]) != 0 { VP9_PART_SPLIT } else { VP9_PART_VERT };
    }
    if update_cnt { counts.partition[ctx * 4 + p] += 1; }
    return p;
}

fn vp9_fill_mi_grid(
    w:      Vp9TileWork&,
    hdr:    const Vp9FrameHeader&,
    ctx:    Vp9MiContext&,
    mi_row: i32,
    mi_col: i32,
    bw:     i64,
    bh:     i64,
) -> i64, i64, i32 {
    let x_mis: i64 = if bw < hdr.mi_cols - mi_col { bw } else { hdr.mi_cols - mi_col };
    let y_mis: i64 = if bh < hdr.mi_rows - mi_row { bh } else { hdr.mi_rows - mi_row };
    let cur_idx = mi_row * hdr.mi_cols + mi_col;
    for y in y_mis {
        let ro = (mi_row + y) * hdr.mi_cols + mi_col;
        for x in x_mis { w.mi_grid[ro + x] = cur_idx; }
    }
    ctx.cur_idx = cur_idx;
    vp9_set_mi_row_col(ctx, w.mi_grid[..], mi_row, bh as! i32, mi_col, bw as! i32);
    return x_mis, y_mis, cur_idx;
}

fn vp9_prev_mv_span(w: const Vp9TileWork&, cur_s: i64, prev_s: i64) -> i64, i64 {
    if prev_s >= 0 && prev_s < VP9_POOL_SLOTS && prev_s != cur_s && w.slots[prev_s].valid {
        return prev_s * w.mv_slot_cap, w.slots[prev_s].mi_rows * w.slots[prev_s].mi_cols;
    }
    return 0, 0;
}

fn vp9_decode_block(
    w:            Vp9TileWork&,
    cur_s:        i64,
    prev_s:       i64,
    hdr:          const Vp9FrameHeader&,
    fc:           const Vp9FrameContext&,
    counts:       Vp9FrameCounts&,
    ctx:          Vp9MiContext&,
    aligned_cols: i64,
    mi_row:       i32,
    mi_col:       i32,
    bsize:        i32,
    bwl:          i32,
    bhl:          i32,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> bool {
    if bsize < 0 || bsize >= VP9_BS_INVALID { return false; }
    let bw: i64 = 1 << (bwl - 1);
    let bh: i64 = 1 << (bhl - 1);
    let x_mis, y_mis, cur_idx = vp9_fill_mi_grid(w, hdr, ctx, mi_row, mi_col, bw, bh);
    var mi = Vp9ModeInfo { sb_type: bsize };
    let cmvo = cur_s * w.mv_slot_cap;
    let n_cur_mi: i64 = hdr.mi_rows * hdr.mi_cols;
    let pmvo, pmvl = vp9_prev_mv_span(w, cur_s, prev_s);
    if !vp9_read_mode_info(
        hdr, fc, counts, ctx, w.mi_pool[..], w.mi_grid[..],
        w.pool_mv[pmvo..pmvo + pmvl], w.pool_mv[cmvo..cmvo + n_cur_mi],
        mi, w.cur_seg[..], w.prev_seg[..], d, src, x_mis, y_mis,
    ) {
        return false;
    }
    if mi.skip != 0 { vp9_reset_skip_ctx(w, hdr, ctx, bw, bh, aligned_cols); }
    if !vp9_recon_block_pixels(w, cur_s, hdr, counts, ctx, mi, bw, bh, aligned_cols, d, src) {
        return false;
    }
    w.mi_pool[cur_idx] = mi;
    return !d.has_overread();
}

recursive fn vp9_decode_split_quad(
    w:            Vp9TileWork&,
    cur_s:        i64,
    prev_s:       i64,
    hdr:          const Vp9FrameHeader&,
    fc:           const Vp9FrameContext&,
    counts:       Vp9FrameCounts&,
    ctx:          Vp9MiContext&,
    aligned_cols: i64,
    mi_row:       i32,
    mi_col:       i32,
    hbs:          i32,
    subsize:      i32,
    n8x8_l2:      i32,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> bool {
    if !vp9_decode_partition(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col, subsize, n8x8_l2, d, src) { return false; }
    if !vp9_decode_partition(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col + hbs, subsize, n8x8_l2, d, src) { return false; }
    if !vp9_decode_partition(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row + hbs, mi_col, subsize, n8x8_l2, d, src) { return false; }
    return vp9_decode_partition(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row + hbs, mi_col + hbs, subsize, n8x8_l2, d, src);
}

fn vp9_decode_rect_part(
    w:            Vp9TileWork&,
    cur_s:        i64,
    prev_s:       i64,
    hdr:          const Vp9FrameHeader&,
    fc:           const Vp9FrameContext&,
    counts:       Vp9FrameCounts&,
    ctx:          Vp9MiContext&,
    aligned_cols: i64,
    mi_row:       i32,
    mi_col:       i32,
    part:         i32,
    subsize:      i32,
    n4x4_l2:      i32,
    n8x8_l2:      i32,
    hbs:          i32,
    has_rows:     bool,
    has_cols:     bool,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> bool {
    if part == VP9_PART_NONE {
        return vp9_decode_block(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col, subsize, n4x4_l2, n4x4_l2, d, src);
    }
    if part == VP9_PART_HORZ {
        if !vp9_decode_block(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col, subsize, n4x4_l2, n8x8_l2, d, src) { return false; }
        return !has_rows || vp9_decode_block(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row + hbs, mi_col, subsize, n4x4_l2, n8x8_l2, d, src);
    }
    if !vp9_decode_block(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col, subsize, n8x8_l2, n4x4_l2, d, src) { return false; }
    return !has_cols || vp9_decode_block(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col + hbs, subsize, n8x8_l2, n4x4_l2, d, src);
}

recursive fn vp9_decode_partition(
    w:            Vp9TileWork&,
    cur_s:        i64,
    prev_s:       i64,
    hdr:          const Vp9FrameHeader&,
    fc:           const Vp9FrameContext&,
    counts:       Vp9FrameCounts&,
    ctx:          Vp9MiContext&,
    aligned_cols: i64,
    mi_row:       i32,
    mi_col:       i32,
    bsize:        i32,
    n4x4_l2:      i32,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> bool {
    if mi_row >= hdr.mi_rows || mi_col >= hdr.mi_cols { return true; }
    let n8x8_l2 = n4x4_l2 - 1;
    let num_8x8_wh: i64 = 1 << n8x8_l2;
    let hbs:        i32 = (num_8x8_wh >> 1) as! i32;
    let has_rows = mi_row + hbs < hdr.mi_rows;
    let has_cols = mi_col + hbs < hdr.mi_cols;
    let part_probs: const u8[:] = if vp9_is_intra_only(hdr) { VP9_KF_PART_PROBS[..] } else { fc.partition_prob[..] };
    let part = vp9_read_partition(w, part_probs, counts, !hdr.frame_parallel_decoding, mi_row, mi_col, has_rows, has_cols, n8x8_l2, d, src);
    let subsize = VP9_SUBSIZE_LOOKUP[part * 13 + bsize];
    var ok_part = true;
    if hbs == 0 {
        ok_part = vp9_decode_block(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col, subsize, 1, 1, d, src);
    } else if part == VP9_PART_SPLIT {
        ok_part = vp9_decode_split_quad(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col, hbs, subsize, n8x8_l2, d, src);
    } else {
        ok_part = vp9_decode_rect_part(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col, part, subsize, n4x4_l2, n8x8_l2, hbs, has_rows, has_cols, d, src);
    }
    if !ok_part { return false; }
    if bsize >= VP9_BS_8X8 && (bsize == VP9_BS_8X8 || part != VP9_PART_SPLIT) {
        vp9_dec_update_part_ctx(w, mi_row, mi_col, subsize, num_8x8_wh);
    }
    return true;
}

fn vp9_prepare_tile_work(w: Vp9TileWork&, hdr: const Vp9FrameHeader&) -> i64 {
    let n_mi: i64 = hdr.mi_rows * hdr.mi_cols;
    if w.mi_pool.len != n_mi {
        w.mi_pool.clear();
        for _ in n_mi { w.mi_pool.push(Vp9ModeInfo { .. }); }
    }
    vp9_resize_zero_i32(w.mi_grid, n_mi, -1);
    vp9_resize_zero_u8(w.cur_seg, n_mi);
    if w.prev_seg.len != n_mi { vp9_resize_zero_u8(w.prev_seg, n_mi); }
    let aligned_cols: i64 = (hdr.mi_cols + 7) & ~7;
    vp9_resize_zero_u8(w.above_seg, aligned_cols);
    vp9_resize_zero_u8(w.above_ctx, aligned_cols * 6);
    return aligned_cols;
}

fn vp9_read_be32_i64(src: const u8[:], pos: i64) -> i64 {
    let b0: i64 = src[pos];
    let b1: i64 = src[pos + 1];
    let b2: i64 = src[pos + 2];
    let b3: i64 = src[pos + 3];
    return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
}

fn vp9_decode_one_tile(
    w:            Vp9TileWork&,
    cur_s:        i64,
    prev_s:       i64,
    hdr:          const Vp9FrameHeader&,
    fc:           const Vp9FrameContext&,
    counts:       Vp9FrameCounts&,
    aligned_cols: i64,
    tile_row:     i32,
    tile_col:     i32,
    ts:           const u8[:],
) -> bool {
    var d = Vp8BoolDecoder { .. };
    if !vp9_bool_init(d, ts) { return false; }

    var ctx = Vp9MiContext {
        mi_rows:        hdr.mi_rows,
        mi_cols:        hdr.mi_cols,
        mi_stride:      hdr.mi_cols,
        tile_col_start: vp9_tile_offset(tile_col, hdr.mi_cols, hdr.log2_tile_cols),
        tile_col_end:   vp9_tile_offset(tile_col + 1, hdr.mi_cols, hdr.log2_tile_cols),
        tile_row_start: vp9_tile_offset(tile_row, hdr.mi_rows, hdr.log2_tile_rows),
        tile_row_end:   vp9_tile_offset(tile_row + 1, hdr.mi_rows, hdr.log2_tile_rows),
    };

    var mi_row = ctx.tile_row_start;
    while mi_row < ctx.tile_row_end {
        for i in 48 { w.left_ctx[i] = 0; }
        for i in 8 { w.left_seg[i] = 0; }
        var mi_col = ctx.tile_col_start;
        while mi_col < ctx.tile_col_end {
            if !vp9_decode_partition(w, cur_s, prev_s, hdr, fc, counts, ctx, aligned_cols, mi_row, mi_col, VP9_BS_64X64, 4, d, ts) {
                return false;
            }
            mi_col += 8;
        }
        mi_row += 8;
    }
    return !d.has_overread();
}

// Decodes all tile partitions for one VP9 frame starting past its compressed header.
fn vp9_decode_tiles(
    w:        Vp9TileWork&,
    cur_s:    i64,
    prev_s:   i64,
    hdr:      const Vp9FrameHeader&,
    fc:       const Vp9FrameContext&,
    counts:   Vp9FrameCounts&,
    tile_src: const u8[:],
) -> bool {
    let aligned_cols = vp9_prepare_tile_work(w, hdr);
    vp9_build_full_coef_probs(fc, w.full_coef[..]);

    let tile_rows: i32 = 1 << hdr.log2_tile_rows;
    let tile_cols: i32 = 1 << hdr.log2_tile_cols;
    var pos: i64 = 0;

    for tr in tile_rows {
        for tc in tile_cols {
            let is_last = (tr == tile_rows - 1) && (tc == tile_cols - 1);
            var ts_start: i64 = pos;
            var ts_end:   i64 = tile_src.len;
            if !is_last {
                guard pos + 4 <= tile_src.len else { return false; }
                let sz = vp9_read_be32_i64(tile_src, pos);
                pos += 4;
                guard sz > 0 && pos + sz <= tile_src.len else { return false; }
                ts_start = pos;
                ts_end = pos + sz;
                pos += sz;
            } else {
                guard pos < tile_src.len else { return false; }
            }
            if !vp9_decode_one_tile(
                w, cur_s, prev_s, hdr, fc, counts, aligned_cols,
                tr, tc, tile_src[ts_start..ts_end],
            ) {
                return false;
            }
        }
    }
    return true;
}

fn vp9_loopfilter_slot(w: Vp9TileWork&, hdr: const Vp9FrameHeader&, lfi: Vp9LfInfo&, slot: i64) {
    guard slot >= 0 && slot < VP9_POOL_SLOTS && w.slots[slot].valid else { return; }
    let ys = w.slots[slot].y_stride;
    let uvs = w.slots[slot].uv_stride;
    let yo = slot * w.y_slot_cap;
    let uvo = slot * w.uv_slot_cap;
    vp9_loop_filter_frame(
        hdr, lfi, w.mi_grid[..], hdr.mi_cols, w.mi_pool[..],
        w.pool_y[yo..yo + w.y_slot_cap], ys,
        w.pool_u[uvo..uvo + w.uv_slot_cap],
        w.pool_v[uvo..uvo + w.uv_slot_cap],
        uvs,
    );
}
