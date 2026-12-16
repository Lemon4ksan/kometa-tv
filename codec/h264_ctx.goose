// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 frame decoding context, CAVLC residual reconstruction,
// and spatial/entropy neighbor queries.
namespace kometa_video;

root struct H264FrameCtx {
    mb_w:             i64                    = 0,
    mb_h:             i64                    = 0,
    y_stride:         i64                    = 0,
    c_stride:         i64                    = 0,
    y:                u8[>..]                = [],
    u:                u8[>..]                = [],
    v:                u8[>..]                = [],
    mb_slice_id:      i32[>..]               = [],
    mb_is_intra:      bool[>..]              = [],
    mb_deblock:       H264MbDeblockInfo[>..] = [],
    i4_modes:         u8[>..]                = [],
    nz_y:             u8[>..]                = [],
    nz_cb:            u8[>..]                = [],
    nz_cr:            u8[>..]                = [],
    mv_grid:          H264Mv[>..]            = [],
    cabac_mb_w:       i64                    = 0,
    cabac_mb_h:       i64                    = 0,
    cabac_prepared:   bool                   = false,
    cabac_l1_ready:   bool                   = false,
    mb_skip:          bool[>..]              = [],
    mb_is_i4x4:       bool[>..]              = [],
    mb_is_i16:        bool[>..]              = [],
    mb_is_ipcm:       bool[>..]              = [],
    mb_is_b_dir:      bool[>..]              = [],
    mb_t8x8:          bool[>..]              = [],
    chroma_mode:      u8[>..]                = [],
    cbp_luma:         u8[>..]                = [],
    cbp_chroma:       u8[>..]                = [],
    cbf_luma_dc:      u8[>..]                = [],
    cbf_y:            u16[>..]               = [],
    cbf_cb_dc:        u8[>..]                = [],
    cbf_cr_dc:        u8[>..]                = [],
    cbf_cb_ac:        u8[>..]                = [],
    cbf_cr_ac:        u8[>..]                = [],
    cabac_mv_l0:      u64[>..]               = [],
    cabac_mv_l1:      u64[>..]               = [],
    prev_qp_delta_nz: bool                   = false,
    b_p0y:            u8[256]                = [0; 256],
    b_p0u:            u8[64]                 = [0; 64],
    b_p0v:            u8[64]                 = [0; 64],
    b_p1y:            u8[256]                = [0; 256],
    b_p1u:            u8[64]                 = [0; 64],
    b_p1v:            u8[64]                 = [0; 64],
}

fn h264_ensure_buf<T>(buf: T[>..]&, len: i64, val: T) {
    guard len >= 0 else { return; }
    if buf.len == len { return; }
    codec_reset_buf(buf, len, val);
}

fn h264_frame_ctx_prepare(ctx: H264FrameCtx&, mb_w: i64, mb_h: i64) -> bool {
    guard mb_w > 0 && mb_h > 0 && mb_w <= 512 && mb_h <= 512 else { return false; }
    let n_mb = mb_w * mb_h;
    let y_str = mb_w * 16;
    let c_str = mb_w * 8;
    let y_sz = y_str * mb_h * 16;
    let c_sz = c_str * mb_h * 8;
    if ctx.mb_w != mb_w || ctx.mb_h != mb_h || ctx.y.len != y_sz || ctx.u.len != c_sz || ctx.v.len != c_sz {
        ctx.mb_w = mb_w;
        ctx.mb_h = mb_h;
        ctx.y_stride = y_str;
        ctx.c_stride = c_str;
        fill_plane(ctx.y, y_sz, 128);
        fill_plane(ctx.u, c_sz, 128);
        fill_plane(ctx.v, c_sz, 128);
    }
    ctx.cabac_prepared = false;
    ctx.cabac_l1_ready = false;
    codec_reset_buf(ctx.mb_slice_id, n_mb, -1);
    h264_ensure_buf(ctx.mb_is_intra, n_mb, false);
    h264_ensure_buf(ctx.mb_deblock, n_mb, H264MbDeblockInfo {});
    codec_reset_buf(ctx.i4_modes, n_mb * 16, 2);
    h264_ensure_buf(ctx.nz_y, n_mb * 16, 0);
    h264_ensure_buf(ctx.nz_cb, n_mb * 4, 0);
    h264_ensure_buf(ctx.nz_cr, n_mb * 4, 0);
    h264_ensure_buf(ctx.mv_grid, n_mb * 16, H264Mv {});
    return true;
}

fn h264_read_te(br: H264BitReader&, rbsp: const u8[:], max_val: i32) -> i32 {
    if max_val <= 0 { return 0; }
    if max_val == 1 { return if h264_br_read_bit(br, rbsp) == 0 { 1 } else { 0 }; }
    return h264_br_read_ue(br, rbsp) as! i32;
}

fn h264_intra_mb_avail(
    ctx:               const H264FrameCtx&,
    mb_x:              i64,
    mb_y:              i64,
    cur_slice:         i32,
    constrained_intra: bool,
) -> bool {
    if mb_x < 0 || mb_x >= ctx.mb_w || mb_y < 0 || mb_y >= ctx.mb_h { return false; }
    let idx = mb_y * ctx.mb_w + mb_x;
    guard idx >= 0 && idx < ctx.mb_slice_id.len && idx < ctx.mb_is_intra.len else { return false; }
    if ctx.mb_slice_id[idx] != cur_slice { return false; }
    if constrained_intra && !ctx.mb_is_intra[idx] { return false; }
    return true;
}

checkfree inline fn h264_zero_luma_nz_block8x8(ctx: H264FrameCtx&, mb_x: i64, mb_y: i64, i8x8: i64) {
    guard i8x8 >= 0 && i8x8 < 4 && mb_x >= 0 && mb_y >= 0 && ctx.mb_w > 0 else { return; }
    let s4 = ctx.mb_w * 4;
    let x4 = mb_x * 4 + (i8x8 & 1) * 2;
    let y4 = mb_y * 4 + (i8x8 & 2);
    guard x4 >= 0 && x4 + 2 <= s4 else { return; }
    let r0 = y4 * s4 + x4;
    let e0 = r0 + 2;
    let r1 = r0 + s4;
    let e1 = r1 + 2;
    guard r0 >= 0 && r0 <= e0 && e0 <= ctx.nz_y.len && r1 >= 0 && r1 <= e1 && e1 <= ctx.nz_y.len else { return; }
    let s0 = ctx.nz_y[r0..e0];
    let s1 = ctx.nz_y[r1..e1];
    guard s0.len >= 2 && s1.len >= 2 else { return; }
    s0[0] = 0;
    s0[1] = 0;
    s1[0] = 0;
    s1[1] = 0;
}

fn h264_pred_i8x8_blk(
    ctx:      H264FrameCtx&,
    mb_x:     i64,
    mb_y:     i64,
    blk8:     i64,
    av_l_mb:  bool,
    av_t_mb:  bool,
    av_tl_mb: bool,
    av_tr_mb: bool,
) -> bool {
    guard blk8 >= 0 && blk8 < 4 else { return false; }
    let x8 = blk8 & 1;
    let y8 = blk8 >> 1;
    let av_t = y8 > 0 || av_t_mb;
    let av_l = x8 > 0 || av_l_mb;
    let av_tl = if blk8 == 0 { av_tl_mb } else if blk8 == 1 { av_t_mb } else if blk8 == 2 { av_l_mb } else { true };
    let av_tr = h264_intra8x8_avail_tr(blk8, av_t_mb, av_tr_mb);
    let s4 = ctx.mb_w * 4;
    let mode_idx = (mb_y * 4 + y8 * 2) * s4 + mb_x * 4 + x8 * 2;
    guard mode_idx >= 0 && mode_idx < ctx.i4_modes.len else { return false; }
    let mode: i32 = ctx.i4_modes[mode_idx];
    let off = (mb_y * 16 + y8 * 8) * ctx.y_stride + mb_x * 16 + x8 * 8;
    return h264_pred_intra8x8(ctx.y[..], off, ctx.y_stride, mode, av_t, av_l, av_tl, av_tr);
}

fn h264_apply_luma_4x4_res(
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
    tc:       i32,
    scan:     const i16[:],
    cbf_mask: u16&,
) {
    let pix_off = (mb_y * 16 + py) * ctx.y_stride + mb_x * 16 + px;
    if tc > 0 {
        cbf_mask = cbf_mask | (1 << ((by * 4 + bx) as! i32));
        var scaled: i32[16] = [0; 16];
        scaled[0] = dc_y_val;
        let ws = if is_intra { pps.weight_scale_4x4[0..16] } else { pps.weight_scale_4x4[48..64] };
        h264_dequant_4x4_ws(scan, scaled[..], qp_y, is_i16, ws);
        h264_idct4x4_add_inplace(ctx.y[..], pix_off, ctx.y_stride, scaled[..]);
    } else if is_i16 && dc_y_val != 0 {
        h264_idct4x4_dc_add_inplace(ctx.y[..], pix_off, ctx.y_stride, dc_y_val);
    }
}

fn h264_res_luma_block(
    ctx:       H264FrameCtx&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    blk_idx:   i64,
    qp_y:      i32,
    is_i16:    bool,
    is_intra:  bool,
    dc_y_val:  i32,
    cbf_mask:  u16&,
) -> bool {
    guard blk_idx >= 0 && blk_idx < 16 else { return false; }
    let px: i64 = H264_BLK4X4_X[blk_idx];
    let py: i64 = H264_BLK4X4_Y[blk_idx];
    let bx = px / 4;
    let by = py / 4;
    let nc = h264_cavlc_luma_nc(mb_x, mb_y, bx, by, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], ctx.nz_y[..]);

    var scan: i16[16] = [0; 16];
    var tc:   i32     = 0;
    let res_ok = if is_i16 {
        h264_read_cavlc_block(br, rbsp, nc, 15, scan[1..16], tc)
    } else {
        h264_read_cavlc_block(br, rbsp, nc, 16, scan[..], tc)
    };
    if !res_ok { return false; }

    let s4 = ctx.mb_w * 4;
    let nz_pos = (mb_y * 4 + by) * s4 + mb_x * 4 + bx;
    guard nz_pos >= 0 && nz_pos < ctx.nz_y.len else { return false; }
    ctx.nz_y[nz_pos] = tc as! u8;

    h264_apply_luma_4x4_res(ctx, pps, mb_x, mb_y, px, py, bx, by, qp_y, is_i16, is_intra, dc_y_val, tc, scan[..], cbf_mask);
    return true;
}

fn h264_res_luma_i16_dc_only(ctx: H264FrameCtx&, mb_x: i64, mb_y: i64, dc_raster: const i32[:]) {
    guard dc_raster.len >= 16 else { return; }
    for by in 4 {
        for bx in 4 {
            let off = (mb_y * 16 + by * 4) * ctx.y_stride + mb_x * 16 + bx * 4;
            h264_idct4x4_dc_add_inplace(ctx.y[..], off, ctx.y_stride, dc_raster[by * 4 + bx]);
        }
    }
}

fn h264_res_luma_8x8(
    ctx:       H264FrameCtx&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    b8:        i64,
    qp_y:      i32,
    is_i16:    bool,
    is_intra:  bool,
    dc_raster: const i32[:],
    cbf_mask:  u16&,
) -> bool {
    guard b8 >= 0 && b8 < 4 else { return false; }
    if is_i16 { guard dc_raster.len >= 16 else { return false; } }
    for k in 4 {
        let blk_idx = b8 * 4 + k;
        let bx: i64 = H264_BLK4X4_X[blk_idx] >> 2;
        let by: i64 = H264_BLK4X4_Y[blk_idx] >> 2;
        guard bx >= 0 && bx < 4 && by >= 0 && by < 4 else { return false; }
        let dcv = if is_i16 { dc_raster[by * 4 + bx] } else { 0 };
        if !h264_res_luma_block(ctx, br, rbsp, pps, cur_slice, mb_x, mb_y, blk_idx, qp_y, is_i16, is_intra, dcv, cbf_mask) {
            return false;
        }
    }
    return true;
}

fn h264_res_luma_t8x8_block(
    ctx:       H264FrameCtx&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    b8:        i64,
    qp_y:      i32,
    is_intra:  bool,
    cbf_mask:  u16&,
) -> bool {
    guard b8 >= 0 && b8 < 4 else { return false; }
    let s4 = ctx.mb_w * 4;
    var levels8: i16[64] = [0; 64];
    var any_nz = false;
    for sub in 4 {
        let blk_idx = b8 * 4 + sub;
        let bx: i64 = H264_BLK4X4_X[blk_idx] >> 2;
        let by: i64 = H264_BLK4X4_Y[blk_idx] >> 2;
        let nc = h264_cavlc_luma_nc(mb_x, mb_y, bx, by, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], ctx.nz_y[..]);
        var sub_scan: i16[16] = [0; 16];
        var tc:       i32     = 0;
        if !h264_read_cavlc_block(br, rbsp, nc, 16, sub_scan[..], tc) { return false; }
        let nz_pos = (mb_y * 4 + by) * s4 + mb_x * 4 + bx;
        guard nz_pos >= 0 && nz_pos < ctx.nz_y.len else { return false; }
        ctx.nz_y[nz_pos] = tc as! u8;
        if tc > 0 {
            any_nz = true;
            for k in 16 { levels8[k * 4 + sub] = sub_scan[k]; }
        }
    }
    if !any_nz { return true; }
    var scaled: i32[64] = [0; 64];
    let ws = if is_intra { pps.weight_scale_8x8[0..64] } else { pps.weight_scale_8x8[64..128] };
    h264_dequant_8x8(levels8[..], scaled[..], qp_y, ws);
    let x8: i64 = H264_BLK8X8_X[b8];
    let y8: i64 = H264_BLK8X8_Y[b8];
    let pix_off = (mb_y * 16 + y8) * ctx.y_stride + mb_x * 16 + x8;
    h264_idct8x8_add_inplace(ctx.y[..], pix_off, ctx.y_stride, scaled[..]);
    let r_shift = ((b8 >> 1) * 8 + (b8 & 1) * 2) as! u32;
    cbf_mask = cbf_mask | ((0x0033 << r_shift) as! u16);
    return true;
}

fn h264_res_luma_t8x8(
    ctx:       H264FrameCtx&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    qp_y:      i32,
    cbp_luma:  i32,
    is_intra:  bool,
    cbf_mask:  u16&,
) -> bool {
    for b8 in 4 {
        if (cbp_luma & (1 << (b8 as! i32))) == 0 {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, b8);
        } else if !h264_res_luma_t8x8_block(ctx, br, rbsp, pps, cur_slice, mb_x, mb_y, b8, qp_y, is_intra, cbf_mask) {
            return false;
        }
    }
    return true;
}

fn h264_res_luma(
    ctx:       H264FrameCtx&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    qp_y:      i32,
    cbp_luma:  i32,
    is_intra:  bool,
    is_i16:    bool,
    is_t8x8:   bool,
    cbf_mask:  u16&,
) -> bool {
    if is_t8x8 {
        return h264_res_luma_t8x8(ctx, br, rbsp, pps, cur_slice, mb_x, mb_y, qp_y, cbp_luma, is_intra, cbf_mask);
    }
    var dc_raster: i32[16] = [0; 16];
    if is_i16 {
        let nc0 = h264_cavlc_luma_nc(mb_x, mb_y, 0, 0, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], ctx.nz_y[..]);
        var dc_scan: i16[16] = [0; 16];
        var dc_tc:   i32     = 0;
        if !h264_read_cavlc_block(br, rbsp, nc0, 16, dc_scan[..], dc_tc) { return false; }
        if dc_tc > 0 { h264_hadamard4x4_dc_ws(dc_scan[..], dc_raster[..], qp_y, pps.weight_scale_4x4[0]); }
    }

    for b8 in 4 {
        if (cbp_luma & (1 << (b8 as! i32))) == 0 {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, b8);
        } else if !h264_res_luma_8x8(ctx, br, rbsp, pps, cur_slice, mb_x, mb_y, b8, qp_y, is_i16, is_intra, dc_raster[..], cbf_mask) {
            return false;
        }
    }
    if is_i16 && cbp_luma == 0 { h264_res_luma_i16_dc_only(ctx, mb_x, mb_y, dc_raster[..]); }
    return true;
}

fn h264_chroma_dc_only(
    plane:   u8[:],
    mb_x:    i64,
    mb_y:    i64,
    c_str:   i64,
    dc_vals: const i32[:],
) {
    guard dc_vals.len >= 4 else { return; }
    for k in 4 {
        let bx = k & 1;
        let by = k >> 1;
        let off = (mb_y * 8 + by * 4) * c_str + mb_x * 8 + bx * 4;
        h264_idct4x4_dc_add_inplace(plane, off, c_str, dc_vals[k]);
    }
}

fn h264_res_chroma_ac_plane(
    plane:       u8[:],
    nz_grid:     u8[:],
    c_str:       i64,
    mb_w:        i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    br:          H264BitReader&,
    rbsp:        const u8[:],
    ws:          const u8[:],
    mb_x:        i64,
    mb_y:        i64,
    qp_c:        i32,
    dc_vals:     const i32[:],
) -> bool {
    guard dc_vals.len >= 4 else { return false; }
    let s2 = mb_w * 2;
    for k in 4 {
        let bx = k & 1;
        let by = k >> 1;
        let nc = h264_cavlc_chroma_ac_nc(mb_x, mb_y, bx, by, mb_w, cur_slice, mb_slice_id, nz_grid);
        var scan: i16[16] = [0; 16];
        var tc:   i32     = 0;
        if !h264_read_cavlc_block(br, rbsp, nc, 15, scan[1..16], tc) { return false; }

        let nz_pos = (mb_y * 2 + by) * s2 + mb_x * 2 + bx;
        guard nz_pos >= 0 && nz_pos < nz_grid.len else { return false; }
        nz_grid[nz_pos] = tc as! u8;

        let off = (mb_y * 8 + by * 4) * c_str + mb_x * 8 + bx * 4;
        if tc > 0 {
            var scaled: i32[16] = [0; 16];
            scaled[0] = dc_vals[k];
            h264_dequant_4x4_ws(scan[..], scaled[..], qp_c, true, ws);
            h264_idct4x4_add_inplace(plane, off, c_str, scaled[..]);
        } else if dc_vals[k] != 0 {
            h264_idct4x4_dc_add_inplace(plane, off, c_str, dc_vals[k]);
        }
    }
    return true;
}

fn h264_zero_chroma_nz(ctx: H264FrameCtx&, mb_x: i64, mb_y: i64) {
    let s2 = ctx.mb_w * 2;
    for k in 4 {
        let p = (mb_y * 2 + (k >> 1)) * s2 + mb_x * 2 + (k & 1);
        if p >= 0 && p < ctx.nz_cb.len { ctx.nz_cb[p] = 0; }
        if p >= 0 && p < ctx.nz_cr.len { ctx.nz_cr[p] = 0; }
    }
}

fn h264_res_chroma(
    ctx:        H264FrameCtx&,
    br:         H264BitReader&,
    rbsp:       const u8[:],
    pps:        const H264Pps&,
    cur_slice:  i32,
    mb_x:       i64,
    mb_y:       i64,
    qp_cb:      i32,
    qp_cr:      i32,
    cbp_chroma: i32,
    is_intra:   bool,
) -> bool {
    if cbp_chroma == 0 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        return true;
    }

    var dc_cb_scan: i16[4] = [0; 4];
    var dc_cr_scan: i16[4] = [0; 4];
    var tc_cb:      i32    = 0;
    var tc_cr:      i32    = 0;
    if !h264_read_cavlc_block(br, rbsp, -1, 4, dc_cb_scan[..], tc_cb) { return false; }
    if !h264_read_cavlc_block(br, rbsp, -1, 4, dc_cr_scan[..], tc_cr) { return false; }

    let ws_cb = if is_intra { pps.weight_scale_4x4[16..32] } else { pps.weight_scale_4x4[64..80] };
    let ws_cr = if is_intra { pps.weight_scale_4x4[32..48] } else { pps.weight_scale_4x4[80..96] };
    guard ws_cb.len >= 1 && ws_cr.len >= 1 else { return false; }
    var dc_cb: i32[4] = [0; 4];
    var dc_cr: i32[4] = [0; 4];
    if tc_cb > 0 { h264_hadamard2x2_dc_ws(dc_cb_scan[..], dc_cb[..], qp_cb, ws_cb[0]); }
    if tc_cr > 0 { h264_hadamard2x2_dc_ws(dc_cr_scan[..], dc_cr[..], qp_cr, ws_cr[0]); }

    if cbp_chroma == 1 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        h264_chroma_dc_only(ctx.u[..], mb_x, mb_y, ctx.c_stride, dc_cb[..]);
        h264_chroma_dc_only(ctx.v[..], mb_x, mb_y, ctx.c_stride, dc_cr[..]);
        return true;
    }
    if !h264_res_chroma_ac_plane(ctx.u[..], ctx.nz_cb[..], ctx.c_stride, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], br, rbsp, ws_cb, mb_x, mb_y, qp_cb, dc_cb[..]) {
        return false;
    }
    return h264_res_chroma_ac_plane(ctx.v[..], ctx.nz_cr[..], ctx.c_stride, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], br, rbsp, ws_cr, mb_x, mb_y, qp_cr, dc_cr[..]);
}
