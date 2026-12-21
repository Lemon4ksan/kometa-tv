// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

extern fn ktv_vp8_copy_plane_rect(
    dst:        u8[:],
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
) = "ktv_vp8_copy_plane_rect";

extern fn ktv_vp8_reconstruct_inter_range(
    buf_y:      u8[:],
    buf_u:      u8[:],
    buf_v:      u8[:],
    y_slot_sz:  i64,
    uv_slot_sz: i64,
    cur_slot:   i64,
    y_stride:   i64,
    uv_stride:  i64,
    mb_cols:    i64,
    mb_rows:    i64,
    row:        i64,
    col_start:  i64,
    col_end:    i64,
    full_pix:   i32,
    is_bilin:   i32,
    inter_info: const i32[:],
    row_coeffs: i16[:],
    row_eobs:   const i32[:],
) = "ktv_vp8_reconstruct_inter_range";

extern fn ktv_vp8_reconstruct_inter_mb(
    dst_y:       u8[:],
    ref_y:       const u8[:],
    y_off:       i64,
    y_stride:    i64,
    y_origin:    i64,
    y_w:         i64,
    y_h:         i64,
    dst_u:       u8[:],
    dst_v:       u8[:],
    ref_u:       const u8[:],
    ref_v:       const u8[:],
    uv_off:      i64,
    uv_stride:   i64,
    uv_origin:   i64,
    uv_w:        i64,
    uv_h:        i64,
    col:         i64,
    row:         i64,
    mv_x:        i32,
    mv_y:        i32,
    cmv_x:       i32,
    cmv_y:       i32,
    is_bilin:    i32,
    has_nonzero: i32,
    coeffs:      i16[:],
    c_base:      i64,
    eobs:        const i32[:],
    e_base:      i64,
) = "ktv_vp8_reconstruct_inter_mb";

// Stateful RFC 6386 VP8 video decoder supporting key/inter frames and 3 reference slots.
root struct Vp8Decoder {
    frame_cnt:     i64,
    mb_cols:       i64,
    mb_rows:       i64,
    mbi_stride:    i64,
    y_stride:      i64,
    uv_stride:     i64,
    y_slot_sz:     i64,
    uv_slot_sz:    i64,
    last_shown:    bool,
    ref_slots:     i64[4],
    frame_hdr:     Vp8FrameHdr,
    seg_hdr:       Vp8SegHdr,
    lf_hdr:        Vp8LfHdr,
    quant_hdr:     Vp8QuantHdr,
    ref_hdr:       Vp8RefHdr,
    entropy_hdr:   Vp8EntropyHdr,
    saved_entropy: Vp8EntropyHdr,
    dequant:       Vp8DequantTable,
    buf_y:         u8[>..],
    buf_u:         u8[>..],
    buf_v:         u8[>..],
    mbs:           Vp8MbInfo[>..],
    lf_mbs:        Vp8LfMbInfo[>..],
    above_ctx:     i32[>..],
    row_coeffs:    i16[>..],
    row_eobs:      i32[>..],
    inter_info:    i32[>..],
    lf_params:     i32[>..],
}

fn vp8_init(dec: Vp8Decoder&) {
    dec.frame_cnt = 0;
    dec.mb_cols = 0;
    dec.mb_rows = 0;
    dec.mbi_stride = 0;
    dec.y_stride = 0;
    dec.uv_stride = 0;
    dec.y_slot_sz = 0;
    dec.uv_slot_sz = 0;
    dec.last_shown = false;
    dec.frame_hdr.w = 0;
    dec.frame_hdr.h = 0;
    dec.frame_hdr.color_space = 0;
    dec.frame_hdr.clamping_type = 0;
    dec.quant_hdr.q_index = -1;
    for i in 4 { dec.ref_slots[i] = i; }
}

fn vp8_empty_mb() -> Vp8MbInfo {
    return Vp8MbInfo {
        y_mode:      0,
        uv_mode:     0,
        segment_id:  0,
        ref_frame:   0,
        skip_coeff:  false,
        has_nonzero: false,
        mv_x:        0,
        mv_y:        0,
        b_modes:     [0; 16],
        b_mvs_x:     [0; 16],
        b_mvs_y:     [0; 16],
    };
}

fn vp8_empty_lf_mb() -> Vp8LfMbInfo {
    return Vp8LfMbInfo { segment_id: 0, ref_frame: 0, y_mode: 0, has_nonzero: false };
}

fn vp8_alloc_buffers(dec: Vp8Decoder&) {
    let mb_cols = (dec.frame_hdr.w + 15) / 16;
    let mb_rows = (dec.frame_hdr.h + 15) / 16;
    let mbi_stride = mb_cols + 1;
    let y_stride = mb_cols * 16 + 32;
    let uv_stride = mb_cols * 8 + 32;
    let y_slot_sz = y_stride * (mb_rows * 16 + 32);
    let uv_slot_sz = uv_stride * (mb_rows * 8 + 32);

    dec.mb_cols = mb_cols;
    dec.mb_rows = mb_rows;
    dec.mbi_stride = mbi_stride;
    dec.y_stride = y_stride;
    dec.uv_stride = uv_stride;
    dec.y_slot_sz = y_slot_sz;
    dec.uv_slot_sz = uv_slot_sz;

    fill_plane(dec.buf_y, 4 * y_slot_sz, 0);
    fill_plane(dec.buf_u, 4 * uv_slot_sz, 0);
    fill_plane(dec.buf_v, 4 * uv_slot_sz, 0);

    let mb_cnt = (mb_rows + 1) * mbi_stride;
    dec.mbs.clear();
    for _ in mb_cnt { dec.mbs.push(vp8_empty_mb()); }

    dec.lf_mbs.clear();
    for _ in mb_rows * mb_cols { dec.lf_mbs.push(vp8_empty_lf_mb()); }

    dec.above_ctx.clear();
    for _ in mb_cols * 9 { dec.above_ctx.push(0); }

    dec.row_coeffs.clear();
    for _ in mb_cols * 400 { dec.row_coeffs.push(0); }

    dec.row_eobs.clear();
    for _ in mb_cols * 25 { dec.row_eobs.push(0); }

    dec.inter_info.resize(mb_cols * 4, -1);
    dec.lf_params.resize(mb_cols * 4, 0);

    for i in 4 { dec.ref_slots[i] = i; }
}

fn vp8_slot_origins(dec: const Vp8Decoder&, slot: i64) -> i64, i64 {
    let yo = slot * dec.y_slot_sz + 16 * dec.y_stride + 16;
    let uvo = slot * dec.uv_slot_sz + 16 * dec.uv_stride + 16;
    return yo, uvo;
}

fn vp8_pick_free_slot(dec: const Vp8Decoder&) -> i64 {
    let s1 = dec.ref_slots[VP8_REF_LAST];
    let s2 = dec.ref_slots[VP8_REF_GOLDEN];
    let s3 = dec.ref_slots[VP8_REF_ALTREF];
    for s in 4 {
        if s != s1 && s != s2 && s != s3 { return s; }
    }
    return 0;
}

fn vp8_apply_block_residual(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    coeffs:   const i16[:],
    coff_off: i64,
    eob:      i32,
) {
    if eob == 0 { return; }
    guard coff_off >= 0 && coff_off + 16 <= coeffs.len else { return; }
    if eob == 1 {
        vp8_dc_only_add(plane, off, plane, off, stride, coeffs[coff_off]);
        return;
    }
    vp8_idct_add(plane, off, plane, off, stride, coeffs[coff_off..]);
}

fn vp8_reconstruct_bpred(
    plane_y: u8[:],
    y_off:   i64,
    stride:  i64,
    mb:      const Vp8MbInfo&,
    coeffs:  const i16[:],
    c_base:  i64,
    eobs:    const i32[:],
    e_base:  i64,
) {
    guard e_base >= 0 && e_base + 16 <= eobs.len else { return; }
    vp8_copy_down_bpred(plane_y, y_off, stride);
    for b in 16 {
        let bx: i64 = (b & 3) * 4;
        let by: i64 = (b >> 2) * 4;
        let boff = y_off + by * stride + bx;
        vp8_predict_4x4(plane_y, boff, stride, mb.b_modes[b]);
        vp8_apply_block_residual(plane_y, boff, stride, coeffs, c_base + b * 16, eobs[e_base + b]);
    }
}

fn vp8_reconstruct_y2_blocks(
    plane_y: u8[:],
    y_off:   i64,
    stride:  i64,
    coeffs:  i16[:],
    c_base:  i64,
    eobs:    const i32[:],
    e_base:  i64,
) {
    guard c_base >= 0 && c_base + 400 <= coeffs.len else { return; }
    guard e_base >= 0 && e_base + 16 <= eobs.len else { return; }
    if simd_enabled() {
        ktv_vp8_reconstruct_y2_blocks(plane_y, y_off, stride, coeffs, c_base, eobs, e_base);
        return;
    }
    var y2_dc: i16[16] = [0; 16];
    if e_base + 25 > eobs.len || eobs[e_base + 24] != 0 {
        vp8_walsh4x4(coeffs[c_base + 24 * 16..], y2_dc[..]);
    }
    for b in 16 {
        let coff = c_base + b * 16;
        coeffs[coff] = y2_dc[b];
        var eb = eobs[e_base + b];
        if eb == 0 && y2_dc[b] != 0 { eb = 1; }
        let bx: i64 = (b & 3) * 4;
        let by: i64 = (b >> 2) * 4;
        vp8_apply_block_residual(plane_y, y_off + by * stride + bx, stride, coeffs, coff, eb);
    }
}

fn vp8_reconstruct_intra_mb(
    plane_y:   u8[:],
    plane_u:   u8[:],
    plane_v:   u8[:],
    y_off:     i64,
    uv_off:    i64,
    y_stride:  i64,
    uv_stride: i64,
    mb:        const Vp8MbInfo&,
    coeffs:    i16[:],
    c_base:    i64,
    eobs:      const i32[:],
    e_base:    i64,
) {
    guard c_base >= 0 && c_base + 400 <= coeffs.len else { return; }
    guard e_base >= 0 && e_base + 25 <= eobs.len else { return; }
    if mb.y_mode == VP8_B_PRED {
        vp8_reconstruct_bpred(plane_y, y_off, y_stride, mb, coeffs, c_base, eobs, e_base);
    } else {
        vp8_predict_nxn(plane_y, y_off, y_stride, 16, mb.y_mode);
        vp8_reconstruct_y2_blocks(plane_y, y_off, y_stride, coeffs, c_base, eobs, e_base);
    }
    vp8_predict_nxn(plane_u, uv_off, uv_stride, 8, mb.uv_mode);
    vp8_predict_nxn(plane_v, uv_off, uv_stride, 8, mb.uv_mode);
    if simd_enabled() {
        ktv_vp8_apply_uv_residuals(plane_u, plane_v, uv_off, uv_stride, coeffs, c_base, eobs, e_base);
        return;
    }
    for b in 4 {
        let bx: i64 = (b & 1) * 4;
        let by: i64 = (b >> 1) * 4;
        let uv_b = uv_off + by * uv_stride + bx;
        vp8_apply_block_residual(
            plane_u, uv_b, uv_stride, coeffs, c_base + (16 + b) * 16, eobs[e_base + 16 + b],
        );
        vp8_apply_block_residual(
            plane_v, uv_b, uv_stride, coeffs, c_base + (20 + b) * 16, eobs[e_base + 20 + b],
        );
    }
}

fn vp8_inter_luma_mb(
    dst_y:    u8[:],
    ref_y:    const u8[:],
    y_off:    i64,
    y_stride: i64,
    y_view:   const Vp8PlaneView&,
    col:      i64,
    row:      i64,
    mb:       const Vp8MbInfo&,
    coeffs:   i16[:],
    c_base:   i64,
    eobs:     const i32[:],
    e_base:   i64,
    filters:  const i32[:],
    is_bilin: bool,
) {
    let is_split = mb.y_mode == VP8_SPLITMV;
    let base_x = col * 16;
    let base_y = row * 16;
    if !is_split {
        vp8_inter_pred_block(
            dst_y, y_off, y_stride, ref_y, y_view, base_x, base_y, mb.mv_x, mb.mv_y, 16, 16,
            is_bilin, filters,
        );
        vp8_reconstruct_y2_blocks(dst_y, y_off, y_stride, coeffs, c_base, eobs, e_base);
        return;
    }
    for b in 16 {
        let bx: i64 = (b & 3) * 4;
        let by: i64 = (b >> 2) * 4;
        vp8_inter_pred_4x4(
            dst_y, y_off + by * y_stride + bx, y_stride, ref_y, y_view, base_x + bx, base_y + by,
            mb.b_mvs_x[b], mb.b_mvs_y[b], filters,
        );
    }
    guard e_base >= 0 && e_base + 16 <= eobs.len else { return; }
    for b in 16 {
        let bx: i64 = (b & 3) * 4;
        let by: i64 = (b >> 2) * 4;
        vp8_apply_block_residual(
            dst_y, y_off + by * y_stride + bx, y_stride, coeffs, c_base + b * 16, eobs[e_base + b],
        );
    }
}

fn vp8_inter_chroma_mb(
    dst_u:     u8[:],
    dst_v:     u8[:],
    ref_u:     const u8[:],
    ref_v:     const u8[:],
    uv_off:    i64,
    uv_stride: i64,
    uv_view:   const Vp8PlaneView&,
    col:       i64,
    row:       i64,
    mb:        const Vp8MbInfo&,
    coeffs:    const i16[:],
    c_base:    i64,
    eobs:      const i32[:],
    e_base:    i64,
    filters:   const i32[:],
    full_pix:  bool,
    is_bilin:  bool,
) {
    guard e_base >= 0 && e_base + 24 <= eobs.len else { return; }
    let base_x = col * 8;
    let base_y = row * 8;
    let is_split = mb.y_mode == VP8_SPLITMV;
    let ux, uy = vp8_calc_chroma_mv_16x16(mb.mv_x, mb.mv_y, full_pix);
    if !is_split {
        vp8_inter_pred_block(
            dst_u, uv_off, uv_stride, ref_u, uv_view, base_x, base_y, ux, uy, 8, 8, is_bilin,
            filters,
        );
        vp8_inter_pred_block(
            dst_v, uv_off, uv_stride, ref_v, uv_view, base_x, base_y, ux, uy, 8, 8, is_bilin,
            filters,
        );
        if simd_enabled() {
            ktv_vp8_apply_uv_residuals(dst_u, dst_v, uv_off, uv_stride, coeffs, c_base, eobs, e_base);
            return;
        }
    }
    for b in 4 {
        let split_b: i64 = if b == 0 { 0 } else if b == 1 { 2 } else if b == 2 { 8 } else { 10 };
        var cmx = ux;
        var cmy = uy;
        if is_split {
            let sx, sy = vp8_calc_chroma_splitmv(mb.b_mvs_x[..], mb.b_mvs_y[..], split_b, full_pix);
            cmx = sx;
            cmy = sy;
        }
        let bx: i64 = (b & 1) * 4;
        let by: i64 = (b >> 1) * 4;
        let uv_d = uv_off + by * uv_stride + bx;
        if is_split {
            vp8_inter_pred_4x4(
                dst_u, uv_d, uv_stride, ref_u, uv_view, base_x + bx, base_y + by, cmx, cmy, filters,
            );
            vp8_inter_pred_4x4(
                dst_v, uv_d, uv_stride, ref_v, uv_view, base_x + bx, base_y + by, cmx, cmy, filters,
            );
        }
        vp8_apply_block_residual(
            dst_u, uv_d, uv_stride, coeffs, c_base + (16 + b) * 16, eobs[e_base + 16 + b],
        );
        vp8_apply_block_residual(
            dst_v, uv_d, uv_stride, coeffs, c_base + (20 + b) * 16, eobs[e_base + 20 + b],
        );
    }
}

fn vp8_reconstruct_inter_fast(
    dec:      Vp8Decoder&,
    cur_slot: i64,
    ref_s:    i64,
    y_off:    i64,
    uv_off:   i64,
    col:      i64,
    row:      i64,
    mb:       const Vp8MbInfo&,
    c_base:   i64,
    e_base:   i64,
) {
    let ys = dec.y_slot_sz;
    let uvs = dec.uv_slot_sz;
    let cy_s = cur_slot * ys;
    let ry_s = ref_s * ys;
    let cuv_s = cur_slot * uvs;
    let ruv_s = ref_s * uvs;
    guard cy_s + ys <= dec.buf_y.len && ry_s + ys <= dec.buf_y.len else { return; }
    guard cuv_s + uvs <= dec.buf_u.len && ruv_s + uvs <= dec.buf_u.len else { return; }
    guard cuv_s + uvs <= dec.buf_v.len && ruv_s + uvs <= dec.buf_v.len else { return; }
    let full_pix = dec.frame_hdr.version == 3;
    let is_bilin = dec.frame_hdr.version != 0;
    let cmx, cmy = vp8_calc_chroma_mv_16x16(mb.mv_x, mb.mv_y, full_pix);
    ktv_vp8_reconstruct_inter_mb(
        dec.buf_y[cy_s..cy_s + ys], dec.buf_y[ry_s..ry_s + ys], y_off, dec.y_stride,
        16 * dec.y_stride + 16, dec.mb_cols * 16, dec.mb_rows * 16,
        dec.buf_u[cuv_s..cuv_s + uvs], dec.buf_v[cuv_s..cuv_s + uvs],
        dec.buf_u[ruv_s..ruv_s + uvs], dec.buf_v[ruv_s..ruv_s + uvs], uv_off, dec.uv_stride,
        16 * dec.uv_stride + 16, dec.mb_cols * 8, dec.mb_rows * 8,
        col, row, mb.mv_x, mb.mv_y, cmx, cmy,
        if is_bilin { 1 } else { 0 }, if mb.has_nonzero { 1 } else { 0 },
        dec.row_coeffs[..], c_base, dec.row_eobs[..], e_base,
    );
}

fn vp8_reconstruct_inter_mb(
    dec:      Vp8Decoder&,
    cur_slot: i64,
    y_off:    i64,
    uv_off:   i64,
    col:      i64,
    row:      i64,
    mb:       const Vp8MbInfo&,
    c_base:   i64,
    e_base:   i64,
) {
    let rf: i64 = mb.ref_frame;
    guard rf >= 1 && rf < 4 else { return; }
    let ref_s = dec.ref_slots[rf];
    guard ref_s != cur_slot && ref_s >= 0 && ref_s < 4 else { return; }
    if mb.y_mode != VP8_SPLITMV && simd_enabled() {
        vp8_reconstruct_inter_fast(dec, cur_slot, ref_s, y_off, uv_off, col, row, mb, c_base, e_base);
        return;
    }
    let ys = dec.y_slot_sz;
    let uvs = dec.uv_slot_sz;
    let cy_s = cur_slot * ys;
    let ry_s = ref_s * ys;
    let cuv_s = cur_slot * uvs;
    let ruv_s = ref_s * uvs;
    let full_pix = dec.frame_hdr.version == 3;
    let is_bilin = dec.frame_hdr.version != 0;
    let filters: const i32[:] = if is_bilin {
        VP8_BILINEAR_FILTERS[..]
    } else {
        VP8_SIXTAP_FILTERS[..]
    };
    let y_view = Vp8PlaneView {
        origin: 16 * dec.y_stride + 16,
        stride: dec.y_stride,
        w:      dec.mb_cols * 16,
        h:      dec.mb_rows * 16,
    };
    let uv_view = Vp8PlaneView {
        origin: 16 * dec.uv_stride + 16,
        stride: dec.uv_stride,
        w:      dec.mb_cols * 8,
        h:      dec.mb_rows * 8,
    };
    guard cy_s + ys <= dec.buf_y.len && ry_s + ys <= dec.buf_y.len else { return; }
    guard cuv_s + uvs <= dec.buf_u.len && ruv_s + uvs <= dec.buf_u.len else { return; }
    guard cuv_s + uvs <= dec.buf_v.len && ruv_s + uvs <= dec.buf_v.len else { return; }

    vp8_inter_luma_mb(
        dec.buf_y[cy_s..cy_s + ys], dec.buf_y[ry_s..ry_s + ys], y_off, dec.y_stride, y_view, col,
        row, mb, dec.row_coeffs[..], c_base, dec.row_eobs[..], e_base, filters, is_bilin,
    );
    vp8_inter_chroma_mb(
        dec.buf_u[cuv_s..cuv_s + uvs], dec.buf_v[cuv_s..cuv_s + uvs],
        dec.buf_u[ruv_s..ruv_s + uvs], dec.buf_v[ruv_s..ruv_s + uvs], uv_off, dec.uv_stride,
        uv_view, col, row, mb, dec.row_coeffs[..], c_base, dec.row_eobs[..], e_base, filters,
        full_pix, is_bilin,
    );
}

fn vp8_extend_row_right_edge(plane_y: u8[:], row_end_y: i64, stride: i64) {
    let idx = row_end_y + 15 * stride;
    guard idx - 1 >= 0 && idx + 4 <= plane_y.len else { return; }
    let edge = plane_y[idx - 1];
    for k in 4 { plane_y[idx + k] = edge; }
}

fn vp8_reconstruct_row_scalar(
    dec:      Vp8Decoder&,
    cur_slot: i64,
    row:      i64,
    y_off_0:  i64,
    uv_off_0: i64,
    cy_s:     i64,
    cuv_s:    i64,
    m_base:   i64,
    lf_base:  i64,
) {
    var y_off = y_off_0;
    var uv_off = uv_off_0;
    for col in dec.mb_cols {
        if row == 0 {
            vp8_fixup_above(
                dec.buf_y[cy_s..cy_s + dec.y_slot_sz], y_off, dec.y_stride, 16, col,
                dec.mbs[m_base + col].y_mode,
            );
            vp8_fixup_above(
                dec.buf_u[cuv_s..cuv_s + dec.uv_slot_sz], uv_off, dec.uv_stride, 8, col,
                dec.mbs[m_base + col].uv_mode,
            );
            vp8_fixup_above(
                dec.buf_v[cuv_s..cuv_s + dec.uv_slot_sz], uv_off, dec.uv_stride, 8, col,
                dec.mbs[m_base + col].uv_mode,
            );
        }
        let c_base = col * 400;
        let e_base = col * 25;
        if dec.mbs[m_base + col].y_mode <= VP8_B_PRED {
            vp8_reconstruct_intra_mb(
                dec.buf_y[cy_s..cy_s + dec.y_slot_sz], dec.buf_u[cuv_s..cuv_s + dec.uv_slot_sz],
                dec.buf_v[cuv_s..cuv_s + dec.uv_slot_sz], y_off, uv_off, dec.y_stride, dec.uv_stride,
                dec.mbs[m_base + col], dec.row_coeffs[..], c_base, dec.row_eobs[..], e_base,
            );
        } else {
            vp8_reconstruct_inter_mb(
                dec, cur_slot, y_off, uv_off, col, row, dec.mbs[m_base + col], c_base, e_base,
            );
        }
        dec.lf_mbs[lf_base + col] = Vp8LfMbInfo {
            segment_id:  dec.mbs[m_base + col].segment_id,
            ref_frame:   dec.mbs[m_base + col].ref_frame,
            y_mode:      dec.mbs[m_base + col].y_mode,
            has_nonzero: dec.mbs[m_base + col].has_nonzero,
        };
        y_off += 16;
        uv_off += 8;
    }
    vp8_extend_row_right_edge(dec.buf_y[cy_s..cy_s + dec.y_slot_sz], y_off, dec.y_stride);
}

fn vp8_reconstruct_row_mixed(
    dec:        Vp8Decoder&,
    cur_slot:   i64,
    row:        i64,
    y_off:      i64,
    uv_off:     i64,
    cy_s:       i64,
    cuv_s:      i64,
    m_base:     i64,
    full_pix:   i32,
    is_bilin:   i32,
    inter_info: const i32[:],
) {
    var span_start: i64 = 0;
    for col in dec.mb_cols {
        if inter_info[col * 4] < 0 {
            if col > span_start {
                ktv_vp8_reconstruct_inter_range(
                    dec.buf_y[..], dec.buf_u[..], dec.buf_v[..], dec.y_slot_sz, dec.uv_slot_sz,
                    cur_slot, dec.y_stride, dec.uv_stride, dec.mb_cols, dec.mb_rows, row,
                    span_start, col, full_pix, is_bilin, inter_info, dec.row_coeffs[..],
                    dec.row_eobs[..],
                );
            }
            let c_base = col * 400;
            let e_base = col * 25;
            if dec.mbs[m_base + col].y_mode <= VP8_B_PRED {
                vp8_reconstruct_intra_mb(
                    dec.buf_y[cy_s..cy_s + dec.y_slot_sz], dec.buf_u[cuv_s..cuv_s + dec.uv_slot_sz],
                    dec.buf_v[cuv_s..cuv_s + dec.uv_slot_sz], y_off + col * 16, uv_off + col * 8,
                    dec.y_stride, dec.uv_stride, dec.mbs[m_base + col], dec.row_coeffs[..], c_base,
                    dec.row_eobs[..], e_base,
                );
            } else {
                vp8_reconstruct_inter_mb(
                    dec, cur_slot, y_off + col * 16, uv_off + col * 8, col, row,
                    dec.mbs[m_base + col], c_base, e_base,
                );
            }
            span_start = col + 1;
        }
    }
    if dec.mb_cols > span_start {
        ktv_vp8_reconstruct_inter_range(
            dec.buf_y[..], dec.buf_u[..], dec.buf_v[..], dec.y_slot_sz, dec.uv_slot_sz, cur_slot,
            dec.y_stride, dec.uv_stride, dec.mb_cols, dec.mb_rows, row, span_start, dec.mb_cols,
            full_pix, is_bilin, inter_info, dec.row_coeffs[..], dec.row_eobs[..],
        );
    }
}

checkfree inline fn vp8_pack_one_inter_mb(
    dst:       i32[:],
    ref_slots: const i64[:],
    mb:        const Vp8MbInfo&,
) -> bool {
    guard dst.len >= 4 && ref_slots.len >= 4 else { return true; }
    let ym = mb.y_mode;
    let rf: i64 = mb.ref_frame;
    if ym > VP8_B_PRED && ym != VP8_SPLITMV && rf >= 1 && rf < 4 {
        dst[0] = ref_slots[rf] as! i32;
        dst[1] = mb.mv_x;
        dst[2] = mb.mv_y;
        dst[3] = if mb.has_nonzero { 1 } else { 0 };
        return false;
    }
    dst[0] = -1;
    return true;
}

inline fn vp8_pack_row_inter_info(
    dec:        Vp8Decoder&,
    m_base:     i64,
    lf_base:    i64,
    inter_info: i32[:],
) -> bool {
    let mb_cols = dec.mb_cols;
    guard mb_cols > 0 && mb_cols <= 1048576 && m_base >= 0 && lf_base >= 0 else { return true; }
    let m_end = m_base + mb_cols;
    let lf_end = lf_base + mb_cols;
    guard m_end >= m_base && m_end <= dec.mbs.len && lf_end >= lf_base && lf_end <= dec.lf_mbs.len else { return true; }
    guard mb_cols * 4 <= inter_info.len && dec.ref_slots.len >= 4 else { return true; }
    let rmbs = dec.mbs[m_base..m_end];
    let rlfs = dec.lf_mbs[lf_base..lf_end];
    var has_special = false;
    for col in mb_cols {
        let mb = rmbs[col];
        let ii = col * 4;
        if vp8_pack_one_inter_mb(inter_info[ii..ii + 4], dec.ref_slots[..], mb) {
            has_special = true;
        }
        rlfs[col] = Vp8LfMbInfo {
            segment_id:  mb.segment_id,
            ref_frame:   mb.ref_frame,
            y_mode:      mb.y_mode,
            has_nonzero: mb.has_nonzero,
        };
    }
    return has_special;
}

fn vp8_reconstruct_row_fast(
    dec:      Vp8Decoder&,
    cur_slot: i64,
    row:      i64,
    y_off:    i64,
    uv_off:   i64,
    cy_s:     i64,
    cuv_s:    i64,
    m_base:   i64,
    lf_base:  i64,
) {
    let has_special = vp8_pack_row_inter_info(dec, m_base, lf_base, dec.inter_info[..]);
    let full_pix: i32 = if dec.frame_hdr.version == 3 { 1 } else { 0 };
    let is_bilin: i32 = if dec.frame_hdr.version != 0 { 1 } else { 0 };
    if !has_special {
        ktv_vp8_reconstruct_inter_range(
            dec.buf_y[..], dec.buf_u[..], dec.buf_v[..], dec.y_slot_sz, dec.uv_slot_sz, cur_slot,
            dec.y_stride, dec.uv_stride, dec.mb_cols, dec.mb_rows, row, 0, dec.mb_cols,
            full_pix, is_bilin, dec.inter_info[..], dec.row_coeffs[..], dec.row_eobs[..],
        );
    } else {
        vp8_reconstruct_row_mixed(
            dec, cur_slot, row, y_off, uv_off, cy_s, cuv_s, m_base, full_pix, is_bilin,
            dec.inter_info[..],
        );
    }
    vp8_extend_row_right_edge(
        dec.buf_y[cy_s..cy_s + dec.y_slot_sz], y_off + dec.mb_cols * 16, dec.y_stride,
    );
}

fn vp8_reconstruct_row(dec: Vp8Decoder&, cur_slot: i64, row: i64) {
    let yo_rel = 16 * dec.y_stride + 16;
    let uvo_rel = 16 * dec.uv_stride + 16;
    let cy_s = cur_slot * dec.y_slot_sz;
    let cuv_s = cur_slot * dec.uv_slot_sz;
    guard cy_s >= 0 && dec.y_slot_sz >= 0 && dec.y_slot_sz <= dec.buf_y.len && cy_s <= dec.buf_y.len - dec.y_slot_sz else {
        return;
    }
    guard cuv_s >= 0 && dec.uv_slot_sz >= 0 && dec.uv_slot_sz <= dec.buf_u.len && cuv_s <= dec.buf_u.len - dec.uv_slot_sz &&
        dec.uv_slot_sz <= dec.buf_v.len && cuv_s <= dec.buf_v.len - dec.uv_slot_sz else {
        return;
    }

    let y_off = yo_rel + row * 16 * dec.y_stride;
    let uv_off = uvo_rel + row * 8 * dec.uv_stride;
    let m_base = (row + 1) * dec.mbi_stride + 1;
    let lf_base = row * dec.mb_cols;
    guard m_base >= 0 && dec.mb_cols > 0 && dec.mb_cols <= dec.mbs.len && m_base <= dec.mbs.len - dec.mb_cols else {
        return;
    }
    guard lf_base >= 0 && dec.mb_cols <= dec.lf_mbs.len && lf_base <= dec.lf_mbs.len - dec.mb_cols else { return; }

    vp8_fixup_left(
        dec.buf_y[cy_s..cy_s + dec.y_slot_sz], y_off, dec.y_stride, 16, row, dec.mbs[m_base].y_mode,
    );
    vp8_fixup_left(
        dec.buf_u[cuv_s..cuv_s + dec.uv_slot_sz], uv_off, dec.uv_stride, 8, row,
        dec.mbs[m_base].uv_mode,
    );
    vp8_fixup_left(
        dec.buf_v[cuv_s..cuv_s + dec.uv_slot_sz], uv_off, dec.uv_stride, 8, row,
        dec.mbs[m_base].uv_mode,
    );

    if !simd_enabled() || dec.frame_hdr.is_keyframe || row == 0 || dec.mb_cols > 512 {
        vp8_reconstruct_row_scalar(dec, cur_slot, row, y_off, uv_off, cy_s, cuv_s, m_base, lf_base);
        return;
    }
    vp8_reconstruct_row_fast(dec, cur_slot, row, y_off, uv_off, cy_s, cuv_s, m_base, lf_base);
}

fn vp8_update_ref_slots(dec: Vp8Decoder&, cur_slot: i64) {
    if dec.ref_hdr.copy_arf == 1 {
        dec.ref_slots[VP8_REF_ALTREF] = dec.ref_slots[VP8_REF_LAST];
    } else if dec.ref_hdr.copy_arf == 2 {
        dec.ref_slots[VP8_REF_ALTREF] = dec.ref_slots[VP8_REF_GOLDEN];
    }
    if dec.ref_hdr.copy_gf == 1 {
        dec.ref_slots[VP8_REF_GOLDEN] = dec.ref_slots[VP8_REF_LAST];
    } else if dec.ref_hdr.copy_gf == 2 {
        dec.ref_slots[VP8_REF_GOLDEN] = dec.ref_slots[VP8_REF_ALTREF];
    }
    if dec.ref_hdr.refresh_gf { dec.ref_slots[VP8_REF_GOLDEN] = cur_slot; }
    if dec.ref_hdr.refresh_arf { dec.ref_slots[VP8_REF_ALTREF] = cur_slot; }
    if dec.ref_hdr.refresh_last { dec.ref_slots[VP8_REF_LAST] = cur_slot; }
}

fn vp8_export_video_frame(dec: const Vp8Decoder&, cur_slot: i64, out: VideoFrame&) -> VideoError {
    let yo, uvo = vp8_slot_origins(dec, cur_slot);
    let w = dec.frame_hdr.w;
    let h = dec.frame_hdr.h;
    let cw = (w + 1) >> 1;
    let ch = (h + 1) >> 1;
    if simd_enabled() &&
       out.width == w && out.height == h && out.format == PixelFormat.Yuv420p &&
       out.chroma_width == cw && out.chroma_height == ch &&
       out.y_stride == w && out.uv_stride == cw &&
       out.y_data.len == w * h && out.u_data.len == cw * ch && out.v_data.len == cw * ch {
        out.color_space = ColorSpace.Bt601;
        out.color_range = ColorRange.Limited;
        out.keyframe = dec.frame_hdr.is_keyframe;
        ktv_vp8_copy_plane_rect(out.y_data[..], out.y_stride, dec.buf_y[..], yo, dec.y_stride, w, h);
        ktv_vp8_copy_plane_rect(out.u_data[..], out.uv_stride, dec.buf_u[..], uvo, dec.uv_stride, cw, ch);
        ktv_vp8_copy_plane_rect(out.v_data[..], out.uv_stride, dec.buf_v[..], uvo, dec.uv_stride, cw, ch);
        return VideoError.Ok;
    }
    let err = export_planar_frame(
        out, w, h, PixelFormat.Yuv420p, ColorSpace.Bt601,
        ColorRange.Limited, dec.frame_hdr.is_keyframe,
        dec.buf_y[..], yo, dec.y_stride,
        dec.buf_u[..], uvo, dec.uv_stride,
        dec.buf_v[..], uvo,
    );
    return err;
}

fn vp8_init_part_decs(
    part_decs: Vp8BoolDecoder[:],
    rest:      const u8[:],
    part_offs: const i64[:],
    part_lens: const i64[:],
    part_cnt:  i64,
) -> bool {
    guard part_decs.len >= part_cnt && part_offs.len >= part_cnt && part_lens.len >= part_cnt else { return false; }
    for p in part_cnt {
        let po = part_offs[p];
        let pl = part_lens[p];
        guard po >= 0 && pl >= 0 && pl <= rest.len && po <= rest.len - pl else { return false; }
        if !part_decs[p].init(rest[po..po + pl]) { return false; }
    }
    return true;
}

inline fn vp8_run_row_lf(dec: Vp8Decoder&, yo: i64, uvo: i64, lf_row: i64) {
    vp8_loopfilter_row_scratch(
        dec.lf_hdr, dec.lf_mbs[..], dec.buf_y[..], yo, dec.y_stride, dec.buf_u[..],
        dec.buf_v[..], uvo, dec.uv_stride, lf_row, dec.mb_cols, dec.lf_params[..],
    );
}

fn vp8_decode_rows(
    dec:       Vp8Decoder&,
    part0:     Vp8BoolDecoder&,
    part0_src: const u8[:],
    rest:      const u8[:],
    part_offs: const i64[:],
    part_lens: const i64[:],
    part_cnt:  i64,
    cur_slot:  i64,
) -> bool {
    guard part_cnt >= 1 && part_cnt <= 8 && part_offs.len >= part_cnt && part_lens.len >= part_cnt else {
        return false;
    }
    var part_decs: Vp8BoolDecoder[8] = [
        Vp8BoolDecoder { range: 255, value: 0, bit_count: 0, pos: 0, overread_bytes: 0 }; 8
    ];
    if !vp8_init_part_decs(part_decs[..], rest, part_offs, part_lens, part_cnt) { return false; }
    let yo, uvo = vp8_slot_origins(dec, cur_slot);
    let run_lf = dec.frame_hdr.version < 2 && dec.lf_hdr.level > 0;
    var left_ctx: i32[9] = [0; 9];
    for row in dec.mb_rows {
        let p = row % part_cnt;
        let po = part_offs[p];
        let pl = part_lens[p];
        guard po >= 0 && pl >= 0 && pl <= rest.len && po <= rest.len - pl else { return false; }
        vp8_decode_mb_row_modes(
            part0, part0_src, dec.mbs[..], dec.mbi_stride, row, dec.mb_cols, dec.mb_rows,
            dec.frame_hdr.is_keyframe, dec.seg_hdr, dec.entropy_hdr, dec.ref_hdr.sign_bias[..],
        );
        vp8_decode_mb_row_tokens(
            part_decs[p], rest[po..po + pl], dec.mbs[..], dec.mbi_stride, row, dec.mb_cols,
            dec.dequant, dec.entropy_hdr.coeff_probs[..], left_ctx[..], dec.above_ctx[..],
            dec.row_coeffs[..], dec.row_eobs[..],
        );
        vp8_reconstruct_row(dec, cur_slot, row);
        if run_lf && row > 0 { vp8_run_row_lf(dec, yo, uvo, row - 1); }
    }
    if run_lf && dec.mb_rows > 0 { vp8_run_row_lf(dec, yo, uvo, dec.mb_rows - 1); }
    return true;
}

fn vp8_prepare_frame_hdrs(
    dec:       Vp8Decoder&,
    part0:     Vp8BoolDecoder&,
    part0_src: const u8[:],
    rest:      const u8[:],
    part_offs: i64[:],
    part_lens: i64[:],
) -> i64 {
    let is_kf = dec.frame_hdr.is_keyframe;
    if is_kf {
        dec.frame_hdr.color_space = part0.read_bit(part0_src);
        dec.frame_hdr.clamping_type = part0.read_bit(part0_src);
    }
    vp8_parse_seg_hdr(part0, part0_src, dec.seg_hdr, is_kf);
    vp8_parse_lf_hdr(part0, part0_src, dec.lf_hdr, is_kf);
    let part_cnt = vp8_parse_token_partitions(part0, part0_src, rest, part_offs, part_lens);
    if part_cnt < 1 { return -1; }
    vp8_parse_quant_hdr(part0, part0_src, dec.quant_hdr);
    vp8_parse_ref_hdr(part0, part0_src, dec.ref_hdr, is_kf);

    if is_kf { vp8_load_default_probs(dec.entropy_hdr); }
    if !dec.ref_hdr.refresh_entropy { dec.saved_entropy = dec.entropy_hdr; }
    vp8_parse_entropy_hdr(part0, part0_src, dec.entropy_hdr, is_kf);

    dec.lf_hdr.seg_enabled = dec.seg_hdr.enabled;
    dec.lf_hdr.seg_abs = dec.seg_hdr.abs_mode;
    for s in 4 { dec.lf_hdr.seg_lf_level[s] = dec.seg_hdr.lf_level[s]; }
    vp8_build_dequant(dec.dequant, dec.seg_hdr, dec.quant_hdr);
    return part_cnt;
}

// Decode a compressed VP8 bitstream frame into `out`.
// Check `dec.last_shown` for invisible alternate reference frames.
fn vp8_decode_frame(dec: Vp8Decoder&, data: const u8[:], out: VideoFrame&) -> VideoError {
    dec.last_shown = false;
    let hdr_res = vp8_parse_frame_hdr(data, dec.frame_hdr);
    if hdr_res == -1 { return VideoError.CorruptedBitstream; }
    if hdr_res == -2 { return VideoError.UnsupportedFormat; }
    if !dec.frame_hdr.is_keyframe && dec.frame_cnt == 0 { return VideoError.CorruptedBitstream; }
    if dec.frame_hdr.size_changed || dec.mb_cols == 0 { vp8_alloc_buffers(dec); }

    let p0_end = dec.frame_hdr.hdr_sz + dec.frame_hdr.part0_sz;
    guard p0_end <= data.len else { return VideoError.CorruptedBitstream; }
    let part0_src = data[dec.frame_hdr.hdr_sz..p0_end];
    let rest = data[p0_end..];
    var part0 = Vp8BoolDecoder { range: 255, value: 0, bit_count: 0, pos: 0, overread_bytes: 0 };
    if !part0.init(part0_src) { return VideoError.CorruptedBitstream; }

    var part_offs: i64[8] = [0; 8];
    var part_lens: i64[8] = [0; 8];
    let part_cnt = vp8_prepare_frame_hdrs(dec, part0, part0_src, rest, part_offs[..], part_lens[..]);
    if part_cnt < 1 { return VideoError.CorruptedBitstream; }

    let cur_slot = vp8_pick_free_slot(dec);
    dec.ref_slots[VP8_REF_CURRENT] = cur_slot;
    if !vp8_decode_rows(dec, part0, part0_src, rest, part_offs[..], part_lens[..], part_cnt, cur_slot) {
        return VideoError.CorruptedBitstream;
    }

    dec.frame_cnt += 1;
    if !dec.ref_hdr.refresh_entropy { dec.entropy_hdr = dec.saved_entropy; }
    vp8_update_ref_slots(dec, cur_slot);
    dec.last_shown = dec.frame_hdr.is_shown;
    var rerr = VideoError.Ok;
    if dec.last_shown {
        rerr = vp8_export_video_frame(dec, cur_slot, out);
    }
    return rerr;
}

fn vp8_telem_frame_type(dec: const Vp8Decoder&) -> CodecFrameType {
    if dec.frame_hdr.is_keyframe { return CodecFrameType.Intra; }
    if !dec.frame_hdr.is_shown { return CodecFrameType.AltRef; }
    return CodecFrameType.Inter;
}

fn vp8_telem_mb_qp(dec: const Vp8Decoder&, seg_id: i32) -> u8 {
    var q = dec.quant_hdr.q_index;
    if dec.seg_hdr.enabled && seg_id >= 0 && seg_id < 4 {
        let alt = dec.seg_hdr.quant_idx[seg_id];
        q = if dec.seg_hdr.abs_mode { alt } else { q + alt };
    }
    return iclip(q, 0, 127) as! u8;
}

fn vp8_capture_mb_cell(dec: const Vp8Decoder&, row: i64, col: i64, telem: FrameTelemetry&) {
    let idx = (row + 1) * dec.mbi_stride + 1 + col;
    guard idx >= 0 && idx < dec.mbs.len else { return; }
    let mb = dec.mbs[idx];
    let qp = vp8_telem_mb_qp(dec, mb.segment_id);
    if mb.y_mode <= VP8_B_PRED {
        telemetry_record_cell(telem, col as! i32, row as! i32, TELEM_MODE_INTRA, qp, 0, 0);
        return;
    }
    let mode = if mb.skip_coeff && !mb.has_nonzero { TELEM_MODE_SKIP } else { TELEM_MODE_INTER };
    let raw_x = if mb.y_mode == VP8_SPLITMV { mb.b_mvs_x[0] } else { mb.mv_x };
    let raw_y = if mb.y_mode == VP8_SPLITMV { mb.b_mvs_y[0] } else { mb.mv_y };
    let mv_x = iclip(raw_x, -32768, 32767) as! i16;
    let mv_y = iclip(raw_y, -32768, 32767) as! i16;
    telemetry_record_cell(telem, col as! i32, row as! i32, mode, qp, mv_x, mv_y);
}

fn vp8_capture_telemetry(dec: const Vp8Decoder&, coded_bytes: i64, telem: FrameTelemetry&) {
    telemetry_reset_frame(
        telem, dec.frame_hdr.w as! i32, dec.frame_hdr.h as! i32, 16, coded_bytes, vp8_telem_frame_type(dec),
    );
    for row in 0..dec.mb_rows {
        for col in 0..dec.mb_cols {
            vp8_capture_mb_cell(dec, row, col, telem);
        }
    }
    telemetry_finalize(telem);
}

// Decodes one VP8 frame and populates `telem` when `telem.enabled` is true.
fn vp8_decode_frame_with_telemetry(
    dec:   Vp8Decoder&,
    data:  const u8[:],
    out:   VideoFrame&,
    telem: FrameTelemetry&,
) -> VideoError {
    let err = vp8_decode_frame(dec, data, out);
    if ok(err) && telem.enabled {
        vp8_capture_telemetry(dec, data.len, telem);
    }
    return err;
}
