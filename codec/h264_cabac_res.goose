// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 CABAC residual decoding, I_PCM, and Intra MB reconstruction.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

fn h264_levels_to_scan_i16(levels: const i32[:], scan: i16[:], n: i64) {
    guard n >= 0 && n <= levels.len && n <= scan.len else { return; }
    for k in n { scan[k] = iclip(levels[k], -32768, 32767) as! i16; }
}

fn h264_cabac_apply_4x4_res(
    ctx:      H264FrameCtx&,
    pps:      const H264Pps&,
    mb_x:     i64,
    mb_y:     i64,
    px:       i64,
    py:       i64,
    bx:       i64,
    by:       i64,
    qp_y:     i32,
    is_i16:   bool,
    is_intra: bool,
    dc_y_val: i32,
    coded:    bool,
    lvls:     const i32[:],
    cur_cbf:  u16&,
    cbf_mask: u16&,
    blk_idx:  i64,
) -> bool {
    let pix_off = (mb_y * 16 + py) * ctx.y_stride + mb_x * 16 + px;
    if coded {
        let mb_idx = mb_y * ctx.mb_w + mb_x;
        guard blk_idx >= 0 && blk_idx < 16 && bx >= 0 && bx < 4 && by >= 0 && by < 4 else { return false; }
        guard mb_idx >= 0 && mb_idx < ctx.cbf_y.len else { return false; }
        cur_cbf |= 1 << (blk_idx as! u32);
        ctx.cbf_y[mb_idx] = cur_cbf;
        cbf_mask |= 1 << ((by * 4 + bx) as! i32);
        var scan: i16[16] = [0; 16];
        h264_levels_to_scan_i16(lvls, scan[..], 16);
        var scaled: i32[16] = [0; 16];
        scaled[0] = dc_y_val;
        let ws = if is_intra { pps.weight_scale_4x4[0..16] } else { pps.weight_scale_4x4[48..64] };
        h264_dequant_4x4_ws(scan[..], scaled[..], qp_y, is_i16, ws);
        h264_idct4x4_add_inplace(ctx.y[..], pix_off, ctx.y_stride, scaled[..]);
    } else if is_i16 && dc_y_val != 0 {
        h264_idct4x4_dc_add_inplace(ctx.y[..], pix_off, ctx.y_stride, dc_y_val);
    }
    return true;
}

fn h264_cabac_res_luma_block(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    blk_idx:  i64,
    qp_y:     i32,
    is_i16:   bool,
    is_intra: bool,
    dc_y_val: i32,
    cur_cbf:  u16&,
    cbf_mask: u16&,
) -> bool {
    guard blk_idx >= 0 && blk_idx < 16 else { return false; }
    let px: i64 = H264_BLK4X4_X[blk_idx];
    let py: i64 = H264_BLK4X4_Y[blk_idx];
    let bx = px >> 2;
    let by = py >> 2;

    let ca = h264_cabac_cbf_luma_cond(ctx, mb_x, mb_y, slice_id, bx - 1, by, is_intra, cur_cbf);
    let cb = h264_cabac_cbf_luma_cond(ctx, mb_x, mb_y, slice_id, bx, by - 1, is_intra, cur_cbf);
    var lvls: i32[16] = [0; 16];
    let cat: i64 = if is_i16 { 1 } else { 2 };
    let cnt: i64 = if is_i16 { 15 } else { 16 };
    let sp:  i64 = if is_i16 { 1 } else { 0 };
    let coded = h264_cabac_dec_residual_block(c, rbsp, cat, ca + 2 * cb, cnt, lvls[..], sp);
    if c.overread { return false; }

    let nz_pos = (mb_y * 4 + by) * (ctx.mb_w * 4) + mb_x * 4 + bx;
    guard nz_pos >= 0 && nz_pos < ctx.nz_y.len else { return false; }
    ctx.nz_y[nz_pos] = if coded { 1 } else { 0 };
    return h264_cabac_apply_4x4_res(
        ctx, pps, mb_x, mb_y, px, py, bx, by, qp_y, is_i16, is_intra, dc_y_val, coded, lvls[..], cur_cbf, cbf_mask,
        blk_idx,
    );
}

fn h264_cabac_res_luma_i16_dc(
    c:         H264Cabac&,
    ctx:       H264FrameCtx&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    slice_id:  i32,
    mb_x:      i64,
    mb_y:      i64,
    qp_y:      i32,
    dc_raster: i32[:],
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.cbf_luma_dc.len else { return false; }
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let ca = h264_cabac_cbf_dc_cond(ctx, na, true, 0, false);
    let cb = h264_cabac_cbf_dc_cond(ctx, nb, true, 0, false);

    var dc_lvls: i32[16] = [0; 16];
    let coded = h264_cabac_dec_residual_block(c, rbsp, 0, ca + 2 * cb, 16, dc_lvls[..], 0);
    if c.overread { return false; }
    ctx.cbf_luma_dc[mb_idx] = if coded { 1 } else { 0 };
    if coded {
        var dc_scan: i16[16] = [0; 16];
        h264_levels_to_scan_i16(dc_lvls[..], dc_scan[..], 16);
        let ws0: i32 = pps.weight_scale_4x4[0];
        h264_hadamard4x4_dc_ws(dc_scan[..], dc_raster, qp_y, ws0);
    }
    return true;
}

fn h264_cabac_res_luma_8x8(
    c:         H264Cabac&,
    ctx:       H264FrameCtx&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    slice_id:  i32,
    mb_x:      i64,
    mb_y:      i64,
    b8:        i64,
    qp_y:      i32,
    is_i16:    bool,
    is_intra:  bool,
    dc_raster: const i32[:],
    cur_cbf:   u16&,
    cbf_mask:  u16&,
) -> bool {
    guard b8 >= 0 && b8 < 4 else { return false; }
    if is_i16 { guard dc_raster.len >= 16 else { return false; } }
    for k in 4 {
        let blk_idx = b8 * 4 + k;
        let bx = (H264_BLK4X4_X[blk_idx] >> 2) as! i64;
        let by = (H264_BLK4X4_Y[blk_idx] >> 2) as! i64;
        guard bx >= 0 && bx < 4 && by >= 0 && by < 4 else { return false; }
        let dcv = if is_i16 { dc_raster[by * 4 + bx] } else { 0 };
        if !h264_cabac_res_luma_block(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, blk_idx, qp_y, is_i16, is_intra, dcv, cur_cbf, cbf_mask) {
            return false;
        }
    }
    return true;
}

fn h264_cabac_res_luma_8x8_block(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    mb_x:     i64,
    mb_y:     i64,
    blk8:     i64,
    qp_y:     i32,
    is_intra: bool,
    cbf_mask: u16&,
) -> bool {
    guard blk8 >= 0 && blk8 < 4 else { return false; }
    var lvls: i32[64] = [0; 64];
    let _coded = h264_cabac_dec_residual_block(c, rbsp, 5, 0, 64, lvls[..], 0);
    if c.overread { return false; }

    var scan: i16[64] = [0; 64];
    h264_levels_to_scan_i16(lvls[..], scan[..], 64);
    var scaled: i32[64] = [0; 64];
    let ws = if is_intra { pps.weight_scale_8x8[0..64] } else { pps.weight_scale_8x8[64..128] };
    h264_dequant_8x8(scan[..], scaled[..], qp_y, ws);

    let x8: i64 = H264_BLK8X8_X[blk8];
    let y8: i64 = H264_BLK8X8_Y[blk8];
    let pix_off = (mb_y * 16 + y8) * ctx.y_stride + mb_x * 16 + x8;
    h264_idct8x8_add_inplace(ctx.y[..], pix_off, ctx.y_stride, scaled[..]);

    let s4 = ctx.mb_w * 4;
    for k in 4 {
        let b = blk8 * 4 + k;
        let bx = (H264_BLK4X4_X[b] >> 2) as! i64;
        let by = (H264_BLK4X4_Y[b] >> 2) as! i64;
        let p = (mb_y * 4 + by) * s4 + mb_x * 4 + bx;
        if p >= 0 && p < ctx.nz_y.len { ctx.nz_y[p] = 1; }
    }
    let r_shift = ((blk8 >> 1) * 8 + (blk8 & 1) * 2) as! u32;
    cbf_mask |= (0x0033 << r_shift) as! u16;
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    if mb_idx >= 0 && mb_idx < ctx.cbf_y.len {
        ctx.cbf_y[mb_idx] |= (0xF << ((blk8 * 4) as! u32)) as! u16;
    }
    return true;
}

fn h264_cabac_res_luma_t8x8(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    mb_x:     i64,
    mb_y:     i64,
    qp_y:     i32,
    cbp_luma: i32,
    is_intra: bool,
    cbf_mask: u16&,
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    if mb_idx >= 0 && mb_idx < ctx.cbf_y.len { ctx.cbf_y[mb_idx] = 0; }
    for b8 in 4 {
        if (cbp_luma & (1 << (b8 as! i32))) == 0 {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, b8);
        } else if !h264_cabac_res_luma_8x8_block(c, ctx, rbsp, pps, mb_x, mb_y, b8, qp_y, is_intra, cbf_mask) {
            return false;
        }
    }
    return true;
}

fn h264_cabac_res_luma(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    qp_y:     i32,
    cbp_luma: i32,
    is_intra: bool,
    is_i16:   bool,
    is_t8x8:  bool,
    cbf_mask: u16&,
) -> bool {
    if is_t8x8 {
        return h264_cabac_res_luma_t8x8(c, ctx, rbsp, pps, mb_x, mb_y, qp_y, cbp_luma, is_intra, cbf_mask);
    }
    var dc_raster: i32[16] = [0; 16];
    if is_i16 {
        if !h264_cabac_res_luma_i16_dc(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, qp_y, dc_raster[..]) { return false; }
    }
    var cur_cbf: u16 = 0;
    for b8 in 4 {
        if (cbp_luma & (1 << (b8 as! i32))) == 0 {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, b8);
        } else if !h264_cabac_res_luma_8x8(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, b8, qp_y, is_i16, is_intra, dc_raster[..], cur_cbf, cbf_mask) {
            return false;
        }
    }
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.cbf_y.len else { return false; }
    ctx.cbf_y[mb_idx] = cur_cbf;
    if is_i16 && cbp_luma == 0 { h264_res_luma_i16_dc_only(ctx, mb_x, mb_y, dc_raster[..]); }
    return true;
}

fn h264_cabac_chroma_sl_idx(is_intra: bool, is_cr: bool) -> i64 {
    return (if is_intra { 0 } else { 3 }) + (if is_cr { 2 } else { 1 });
}

fn h264_cabac_res_chroma_dc(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    qp_c:     i32,
    is_intra: bool,
    is_cr:    bool,
    dc_vals:  i32[:],
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.cbf_cr_dc.len && mb_idx < ctx.cbf_cb_dc.len else { return false; }
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let ca = h264_cabac_cbf_dc_cond(ctx, na, is_intra, 3, is_cr);
    let cb = h264_cabac_cbf_dc_cond(ctx, nb, is_intra, 3, is_cr);

    var dc_lvls: i32[4] = [0; 4];
    let coded = h264_cabac_dec_residual_block(c, rbsp, 3, ca + 2 * cb, 4, dc_lvls[..], 0);
    if c.overread { return false; }
    let coded_flag: u8 = if coded { 1 } else { 0 };
    if is_cr { ctx.cbf_cr_dc[mb_idx] = coded_flag; } else { ctx.cbf_cb_dc[mb_idx] = coded_flag; }
    if !coded { return true; }
    var dc_scan: i16[4] = [0; 4];
    h264_levels_to_scan_i16(dc_lvls[..], dc_scan[..], 4);
    let ws_off = h264_cabac_chroma_sl_idx(is_intra, is_cr) * 16;
    guard ws_off >= 0 && ws_off < pps.weight_scale_4x4.len else { return false; }
    let ws0: i32 = pps.weight_scale_4x4[ws_off];
    h264_hadamard2x2_dc_ws(dc_scan[..], dc_vals, qp_c, ws0);
    return true;
}

fn h264_cabac_res_chroma_ac_plane(
    c:        H264Cabac&,
    ctx:      const H264FrameCtx&,
    plane:    u8[:],
    nz_grid:  u8[:],
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    qp_c:     i32,
    is_intra: bool,
    is_cr:    bool,
    dc_vals:  const i32[:],
    out_mask: u8&,
) -> bool {
    guard dc_vals.len >= 4 else { return false; }
    let s2 = ctx.mb_w * 2;
    let ws_off = h264_cabac_chroma_sl_idx(is_intra, is_cr) * 16;
    guard ws_off >= 0 && ws_off + 16 <= pps.weight_scale_4x4.len else { return false; }
    let ws = pps.weight_scale_4x4[ws_off..ws_off + 16];
    out_mask = 0;
    for k in 4 {
        let cx = k & 1;
        let cy = k >> 1;
        let ca = h264_cabac_cbf_chroma_ac_cond(ctx, mb_x, mb_y, slice_id, cx - 1, cy, is_cr, is_intra, out_mask);
        let cb = h264_cabac_cbf_chroma_ac_cond(ctx, mb_x, mb_y, slice_id, cx, cy - 1, is_cr, is_intra, out_mask);

        var lvls: i32[16] = [0; 16];
        let coded = h264_cabac_dec_residual_block(c, rbsp, 4, ca + 2 * cb, 15, lvls[..], 1);
        if c.overread { return false; }

        let nz_pos = (mb_y * 2 + cy) * s2 + mb_x * 2 + cx;
        guard nz_pos >= 0 && nz_pos < nz_grid.len else { return false; }
        nz_grid[nz_pos] = if coded { 1 } else { 0 };
        let off = (mb_y * 8 + cy * 4) * ctx.c_stride + mb_x * 8 + cx * 4;
        if coded {
            out_mask |= (1 << (k as! u32)) as! u8;
            var scan: i16[16] = [0; 16];
            h264_levels_to_scan_i16(lvls[..], scan[..], 16);
            var scaled: i32[16] = [0; 16];
            scaled[0] = dc_vals[k];
            h264_dequant_4x4_ws(scan[..], scaled[..], qp_c, true, ws);
            h264_idct4x4_add_inplace(plane, off, ctx.c_stride, scaled[..]);
        } else if dc_vals[k] != 0 {
            h264_idct4x4_dc_add_inplace(plane, off, ctx.c_stride, dc_vals[k]);
        }
    }
    return true;
}

fn h264_cabac_res_chroma(
    c:          H264Cabac&,
    ctx:        H264FrameCtx&,
    rbsp:       const u8[:],
    pps:        const H264Pps&,
    slice_id:   i32,
    mb_x:       i64,
    mb_y:       i64,
    qp_cb:      i32,
    qp_cr:      i32,
    cbp_chroma: i32,
    is_intra:   bool,
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.cbf_cb_dc.len && mb_idx < ctx.cbf_cr_dc.len
        && mb_idx < ctx.cbf_cb_ac.len && mb_idx < ctx.cbf_cr_ac.len else {
        return false;
    }
    if cbp_chroma == 0 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        ctx.cbf_cb_dc[mb_idx] = 0;
        ctx.cbf_cr_dc[mb_idx] = 0;
        ctx.cbf_cb_ac[mb_idx] = 0;
        ctx.cbf_cr_ac[mb_idx] = 0;
        return true;
    }

    var dc_cb: i32[4] = [0; 4];
    var dc_cr: i32[4] = [0; 4];
    if !h264_cabac_res_chroma_dc(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, qp_cb, is_intra, false, dc_cb[..]) { return false; }
    if !h264_cabac_res_chroma_dc(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, qp_cr, is_intra, true, dc_cr[..]) { return false; }

    if cbp_chroma == 1 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        ctx.cbf_cb_ac[mb_idx] = 0;
        ctx.cbf_cr_ac[mb_idx] = 0;
        h264_chroma_dc_only(ctx.u[..], mb_x, mb_y, ctx.c_stride, dc_cb[..]);
        h264_chroma_dc_only(ctx.v[..], mb_x, mb_y, ctx.c_stride, dc_cr[..]);
        return true;
    }

    var m_cb: u8 = 0;
    var m_cr: u8 = 0;
    if !h264_cabac_res_chroma_ac_plane(c, ctx, ctx.u[..], ctx.nz_cb[..], rbsp, pps, slice_id, mb_x, mb_y, qp_cb, is_intra, false, dc_cb[..], m_cb) {
        return false;
    }
    if !h264_cabac_res_chroma_ac_plane(c, ctx, ctx.v[..], ctx.nz_cr[..], rbsp, pps, slice_id, mb_x, mb_y, qp_cr, is_intra, true, dc_cr[..], m_cr) {
        return false;
    }
    ctx.cbf_cb_ac[mb_idx] = m_cb;
    ctx.cbf_cr_ac[mb_idx] = m_cr;
    return true;
}
