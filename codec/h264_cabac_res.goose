// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 CABAC residual decoding, I_PCM, and Intra MB reconstruction.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

fn h264_clamp_i16(v: i32) -> i16 {
    if v < -32768 { return -32768; }
    if v > 32767 { return 32767; }
    return v as! i16;
}

fn h264_levels_to_scan_i16(levels: const i32[:], scan: i16[:], n: i64) {
    for k in n { scan[k] = h264_clamp_i16(levels[k]); }
}

fn h264_cabac_res_luma_block(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    cc:       H264CabacMbCtx&,
    rbsp:     const u8[:],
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
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    let px: i64 = H264_BLK4X4_X[blk_idx];
    let py: i64 = H264_BLK4X4_Y[blk_idx];
    let bx = px >> 2;
    let by = py >> 2;

    let ca = h264_cabac_cbf_luma_cond(ctx, cc, mb_x, mb_y, slice_id, bx - 1, by, is_intra, cur_cbf);
    let cb = h264_cabac_cbf_luma_cond(ctx, cc, mb_x, mb_y, slice_id, bx, by - 1, is_intra, cur_cbf);
    var lvls: i32[16] = [0; 16];
    let cat: i64 = if is_i16 { 1 } else { 2 };
    let cnt: i64 = if is_i16 { 15 } else { 16 };
    let sp:  i64 = if is_i16 { 1 } else { 0 };
    let coded = h264_cabac_dec_residual_block(c, rbsp, cat, ca + 2 * cb, cnt, lvls[..], sp);
    if c.overread { return false; }

    let nz_pos = (mb_y * 4 + by) * (ctx.mb_w * 4) + mb_x * 4 + bx;
    ctx.nz_y[nz_pos] = if coded { 1 } else { 0 };
    let pix_off = (mb_y * 16 + py) * ctx.y_stride + mb_x * 16 + px;
    if coded {
        cur_cbf |= 1 << (blk_idx as! u32);
        cc.cbf_y[mb_idx] = cur_cbf;
        cbf_mask |= 1 << ((by * 4 + bx) as! i32);
        var scan: i16[16] = [0; 16];
        h264_levels_to_scan_i16(lvls[..], scan[..], 16);
        var scaled: i32[16] = [0; 16];
        scaled[0] = dc_y_val;
        h264_dequant_4x4(scan[..], scaled[..], qp_y, is_i16);
        h264_idct4x4_add_inplace(ctx.y[..], pix_off, ctx.y_stride, scaled[..]);
    } else if is_i16 && dc_y_val != 0 {
        h264_idct4x4_dc_add_inplace(ctx.y[..], pix_off, ctx.y_stride, dc_y_val);
    }
    return true;
}

fn h264_cabac_res_luma_i16_dc(
    c:         H264Cabac&,
    ctx:       H264FrameCtx&,
    cc:        H264CabacMbCtx&,
    rbsp:      const u8[:],
    slice_id:  i32,
    mb_x:      i64,
    mb_y:      i64,
    qp_y:      i32,
    dc_raster: i32[:],
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let ca = h264_cabac_cbf_dc_cond(cc, na, true, 0, false);
    let cb = h264_cabac_cbf_dc_cond(cc, nb, true, 0, false);

    var dc_lvls: i32[16] = [0; 16];
    let coded = h264_cabac_dec_residual_block(c, rbsp, 0, ca + 2 * cb, 16, dc_lvls[..], 0);
    if c.overread { return false; }
    cc.cbf_luma_dc[mb_idx] = if coded { 1 } else { 0 };
    if coded {
        var dc_scan: i16[16] = [0; 16];
        h264_levels_to_scan_i16(dc_lvls[..], dc_scan[..], 16);
        h264_hadamard4x4_dc(dc_scan[..], dc_raster, qp_y);
    }
    return true;
}

fn h264_cabac_res_luma_8x8(
    c:         H264Cabac&,
    ctx:       H264FrameCtx&,
    cc:        H264CabacMbCtx&,
    rbsp:      const u8[:],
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
    for k in 4 {
        let blk_idx = b8 * 4 + k;
        let bx = (H264_BLK4X4_X[blk_idx] >> 2) as! i64;
        let by = (H264_BLK4X4_Y[blk_idx] >> 2) as! i64;
        let dcv = if is_i16 { dc_raster[by * 4 + bx] } else { 0 };
        if !h264_cabac_res_luma_block(c, ctx, cc, rbsp, slice_id, mb_x, mb_y, blk_idx, qp_y, is_i16, is_intra, dcv, cur_cbf, cbf_mask) {
            return false;
        }
    }
    return true;
}

fn h264_cabac_res_luma(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    cc:       H264CabacMbCtx&,
    rbsp:     const u8[:],
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    qp_y:     i32,
    cbp_luma: i32,
    is_i16:   bool,
    is_intra: bool,
    cbf_mask: u16&,
) -> bool {
    var dc_raster: i32[16] = [0; 16];
    if is_i16 {
        if !h264_cabac_res_luma_i16_dc(c, ctx, cc, rbsp, slice_id, mb_x, mb_y, qp_y, dc_raster[..]) { return false; }
    }
    var cur_cbf: u16 = 0;
    for b8 in 4 {
        if (cbp_luma & (1 << (b8 as! i32))) == 0 {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, b8);
        } else if !h264_cabac_res_luma_8x8(c, ctx, cc, rbsp, slice_id, mb_x, mb_y, b8, qp_y, is_i16, is_intra, dc_raster[..], cur_cbf, cbf_mask) {
            return false;
        }
    }
    cc.cbf_y[mb_y * ctx.mb_w + mb_x] = cur_cbf;
    if is_i16 && cbp_luma == 0 { h264_res_luma_i16_dc_only(ctx, mb_x, mb_y, dc_raster[..]); }
    return true;
}

fn h264_cabac_res_chroma_dc(
    c:        H264Cabac&,
    ctx:      const H264FrameCtx&,
    cc:       H264CabacMbCtx&,
    rbsp:     const u8[:],
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    qp_c:     i32,
    is_intra: bool,
    is_cr:    bool,
    dc_vals:  i32[:],
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let ca = h264_cabac_cbf_dc_cond(cc, na, is_intra, 3, is_cr);
    let cb = h264_cabac_cbf_dc_cond(cc, nb, is_intra, 3, is_cr);

    var dc_lvls: i32[4] = [0; 4];
    let coded = h264_cabac_dec_residual_block(c, rbsp, 3, ca + 2 * cb, 4, dc_lvls[..], 0);
    if c.overread { return false; }
    if is_cr { cc.cbf_cr_dc[mb_idx] = if coded { 1 } else { 0 }; } else { cc.cbf_cb_dc[mb_idx] = if coded { 1 } else { 0 }; }
    if coded {
        var dc_scan: i16[4] = [0; 4];
        h264_levels_to_scan_i16(dc_lvls[..], dc_scan[..], 4);
        h264_hadamard2x2_dc(dc_scan[..], dc_vals, qp_c);
    }
    return true;
}

fn h264_cabac_res_chroma_ac_plane(
    c:        H264Cabac&,
    ctx:      const H264FrameCtx&,
    cc:       H264CabacMbCtx&,
    plane:    u8[:],
    nz_grid:  u8[:],
    rbsp:     const u8[:],
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    qp_c:     i32,
    is_intra: bool,
    is_cr:    bool,
    dc_vals:  const i32[:],
    out_mask: u8&,
) -> bool {
    let s2 = ctx.mb_w * 2;
    out_mask = 0;
    for k in 4 {
        let cx = k & 1;
        let cy = k >> 1;
        let ca = h264_cabac_cbf_chroma_ac_cond(ctx, cc, mb_x, mb_y, slice_id, cx - 1, cy, is_cr, is_intra, out_mask);
        let cb = h264_cabac_cbf_chroma_ac_cond(ctx, cc, mb_x, mb_y, slice_id, cx, cy - 1, is_cr, is_intra, out_mask);

        var lvls: i32[16] = [0; 16];
        let coded = h264_cabac_dec_residual_block(c, rbsp, 4, ca + 2 * cb, 15, lvls[..], 1);
        if c.overread { return false; }

        let nz_pos = (mb_y * 2 + cy) * s2 + mb_x * 2 + cx;
        nz_grid[nz_pos] = if coded { 1 } else { 0 };
        let off = (mb_y * 8 + cy * 4) * ctx.c_stride + mb_x * 8 + cx * 4;
        if coded {
            out_mask |= (1 << (k as! u32)) as! u8;
            var scan: i16[16] = [0; 16];
            h264_levels_to_scan_i16(lvls[..], scan[..], 16);
            var scaled: i32[16] = [0; 16];
            scaled[0] = dc_vals[k];
            h264_dequant_4x4(scan[..], scaled[..], qp_c, true);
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
    cc:         H264CabacMbCtx&,
    rbsp:       const u8[:],
    slice_id:   i32,
    mb_x:       i64,
    mb_y:       i64,
    qp_cb:      i32,
    qp_cr:      i32,
    cbp_chroma: i32,
    is_intra:   bool,
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    if cbp_chroma == 0 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        cc.cbf_cb_dc[mb_idx] = 0;
        cc.cbf_cr_dc[mb_idx] = 0;
        cc.cbf_cb_ac[mb_idx] = 0;
        cc.cbf_cr_ac[mb_idx] = 0;
        return true;
    }

    var dc_cb: i32[4] = [0; 4];
    var dc_cr: i32[4] = [0; 4];
    if !h264_cabac_res_chroma_dc(c, ctx, cc, rbsp, slice_id, mb_x, mb_y, qp_cb, is_intra, false, dc_cb[..]) { return false; }
    if !h264_cabac_res_chroma_dc(c, ctx, cc, rbsp, slice_id, mb_x, mb_y, qp_cr, is_intra, true, dc_cr[..]) { return false; }

    if cbp_chroma == 1 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        cc.cbf_cb_ac[mb_idx] = 0;
        cc.cbf_cr_ac[mb_idx] = 0;
        h264_chroma_dc_only(ctx.u[..], mb_x, mb_y, ctx.c_stride, dc_cb[..]);
        h264_chroma_dc_only(ctx.v[..], mb_x, mb_y, ctx.c_stride, dc_cr[..]);
        return true;
    }

    var m_cb: u8 = 0;
    var m_cr: u8 = 0;
    if !h264_cabac_res_chroma_ac_plane(c, ctx, cc, ctx.u[..], ctx.nz_cb[..], rbsp, slice_id, mb_x, mb_y, qp_cb, is_intra, false, dc_cb[..], m_cb) {
        return false;
    }
    if !h264_cabac_res_chroma_ac_plane(c, ctx, cc, ctx.v[..], ctx.nz_cr[..], rbsp, slice_id, mb_x, mb_y, qp_cr, is_intra, true, dc_cr[..], m_cr) {
        return false;
    }
    cc.cbf_cb_ac[mb_idx] = m_cb;
    cc.cbf_cr_ac[mb_idx] = m_cr;
    return true;
}
