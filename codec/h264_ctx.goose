// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 frame decoding context, CAVLC residual reconstruction,
// and spatial/entropy neighbor queries.
namespace kometa_video;

root struct H264FrameCtx {
    mb_w:        i64                    = 0,
    mb_h:        i64                    = 0,
    y_stride:    i64                    = 0,
    c_stride:    i64                    = 0,
    y:           u8[>..]                = [],
    u:           u8[>..]                = [],
    v:           u8[>..]                = [],
    mb_slice_id: i32[>..]               = [],
    mb_is_intra: bool[>..]              = [],
    mb_deblock:  H264MbDeblockInfo[>..] = [],
    i4_modes:    u8[>..]                = [],
    nz_y:        u8[>..]                = [],
    nz_cb:       u8[>..]                = [],
    nz_cr:       u8[>..]                = [],
    mv_grid:     H264Mv[>..]            = [],
}

fn h264_frame_ctx_prepare(ctx: H264FrameCtx&, mb_w: i64, mb_h: i64) -> bool {
    guard mb_w > 0 && mb_h > 0 && mb_w <= 512 && mb_h <= 512 else { return false; }
    let n_mb = mb_w * mb_h;
    let y_str = mb_w * 16;
    let c_str = mb_w * 8;
    let y_sz = y_str * mb_h * 16;
    let c_sz = c_str * mb_h * 8;
    if ctx.mb_w != mb_w || ctx.mb_h != mb_h {
        ctx.mb_w = mb_w;
        ctx.mb_h = mb_h;
        ctx.y_stride = y_str;
        ctx.c_stride = c_str;
        ctx.y.resize(0);
        ctx.u.resize(0);
        ctx.v.resize(0);
        ctx.y.resize(y_sz, 128);
        ctx.u.resize(c_sz, 128);
        ctx.v.resize(c_sz, 128);
        ctx.mb_slice_id.resize(0);
        ctx.mb_is_intra.resize(0);
        ctx.mb_deblock.resize(0);
        ctx.i4_modes.resize(0);
        ctx.nz_y.resize(0);
        ctx.nz_cb.resize(0);
        ctx.nz_cr.resize(0);
        ctx.mv_grid.resize(0);
        ctx.mb_slice_id.resize(n_mb, -1);
        ctx.mb_is_intra.resize(n_mb, false);
        ctx.mb_deblock.resize(n_mb, H264MbDeblockInfo {});
        ctx.i4_modes.resize(n_mb * 16, 2);
        ctx.nz_y.resize(n_mb * 16, 0);
        ctx.nz_cb.resize(n_mb * 4, 0);
        ctx.nz_cr.resize(n_mb * 4, 0);
        ctx.mv_grid.resize(n_mb * 16, H264Mv {});
        return true;
    }
    for i in n_mb {
        ctx.mb_slice_id[i] = -1;
        ctx.mb_is_intra[i] = false;
        ctx.mb_deblock[i] = H264MbDeblockInfo {};
    }
    for i in (n_mb * 16) {
        ctx.i4_modes[i] = 2;
        ctx.nz_y[i] = 0;
        ctx.mv_grid[i] = H264Mv {};
    }
    for i in (n_mb * 4) {
        ctx.nz_cb[i] = 0;
        ctx.nz_cr[i] = 0;
    }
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
    guard idx < ctx.mb_slice_id.len && idx < ctx.mb_is_intra.len else { return false; }
    if ctx.mb_slice_id[idx] != cur_slice { return false; }
    if constrained_intra && !ctx.mb_is_intra[idx] { return false; }
    return true;
}

fn h264_zero_luma_nz_block8x8(ctx: H264FrameCtx&, mb_x: i64, mb_y: i64, i8x8: i64) {
    let s4 = ctx.mb_w * 4;
    let base_idx = i8x8 * 4;
    for k in 4 {
        let b = base_idx + k;
        let bx = (H264_BLK4X4_X[b] >> 2) as! i64;
        let by = (H264_BLK4X4_Y[b] >> 2) as! i64;
        let p = (mb_y * 4 + by) * s4 + mb_x * 4 + bx;
        if p >= 0 && p < ctx.nz_y.len { ctx.nz_y[p] = 0; }
    }
}

fn h264_res_luma_block(
    ctx:       H264FrameCtx&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    blk_idx:   i64,
    qp_y:      i32,
    is_i16:    bool,
    dc_y_val:  i32,
    cbf_mask:  u16&,
) -> bool {
    let px: i64 = H264_BLK4X4_X[blk_idx];
    let py: i64 = H264_BLK4X4_Y[blk_idx];
    let bx = px / 4;
    let by = py / 4;
    let nc = h264_cavlc_luma_nc(mb_x, mb_y, bx, by, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], ctx.nz_y[..]);

    var scan: i16[16] = [0; 16];
    var tc:   i32     = 0;
    if is_i16 {
        if !h264_read_cavlc_block(br, rbsp, nc, 15, scan[1..16], tc) { return false; }
    } else {
        if !h264_read_cavlc_block(br, rbsp, nc, 16, scan[..], tc) { return false; }
    }

    let s4 = ctx.mb_w * 4;
    let nz_pos = (mb_y * 4 + by) * s4 + mb_x * 4 + bx;
    guard nz_pos < ctx.nz_y.len else { return false; }
    ctx.nz_y[nz_pos] = tc as! u8;

    let pix_off = (mb_y * 16 + py) * ctx.y_stride + mb_x * 16 + px;
    if tc > 0 {
        cbf_mask = cbf_mask | (1 << ((by * 4 + bx) as! i32));
        var scaled: i32[16] = [0; 16];
        scaled[0] = dc_y_val;
        h264_dequant_4x4(scan[..], scaled[..], qp_y, is_i16);
        h264_idct4x4_add_inplace(ctx.y[..], pix_off, ctx.y_stride, scaled[..]);
    } else if is_i16 && dc_y_val != 0 {
        h264_idct4x4_dc_add_inplace(ctx.y[..], pix_off, ctx.y_stride, dc_y_val);
    }
    return true;
}

fn h264_res_luma_i16_dc_only(ctx: H264FrameCtx&, mb_x: i64, mb_y: i64, dc_raster: const i32[:]) {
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
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    b8:        i64,
    qp_y:      i32,
    is_i16:    bool,
    dc_raster: const i32[:],
    cbf_mask:  u16&,
) -> bool {
    for k in 4 {
        let blk_idx = b8 * 4 + k;
        let bx = (H264_BLK4X4_X[blk_idx] >> 2) as! i64;
        let by = (H264_BLK4X4_Y[blk_idx] >> 2) as! i64;
        let dcv = if is_i16 { dc_raster[by * 4 + bx] } else { 0 };
        if !h264_res_luma_block(ctx, br, rbsp, cur_slice, mb_x, mb_y, blk_idx, qp_y, is_i16, dcv, cbf_mask) {
            return false;
        }
    }
    return true;
}

fn h264_res_luma(
    ctx:       H264FrameCtx&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    qp_y:      i32,
    cbp_luma:  i32,
    is_i16:    bool,
    cbf_mask:  u16&,
) -> bool {
    var dc_raster: i32[16] = [0; 16];
    if is_i16 {
        let nc0 = h264_cavlc_luma_nc(mb_x, mb_y, 0, 0, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], ctx.nz_y[..]);
        var dc_scan: i16[16] = [0; 16];
        var dc_tc:   i32     = 0;
        if !h264_read_cavlc_block(br, rbsp, nc0, 16, dc_scan[..], dc_tc) { return false; }
        if dc_tc > 0 { h264_hadamard4x4_dc(dc_scan[..], dc_raster[..], qp_y); }
    }

    for b8 in 4 {
        if (cbp_luma & (1 << (b8 as! i32))) == 0 {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, b8);
        } else if !h264_res_luma_8x8(ctx, br, rbsp, cur_slice, mb_x, mb_y, b8, qp_y, is_i16, dc_raster[..], cbf_mask) {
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
    mb_x:        i64,
    mb_y:        i64,
    qp_c:        i32,
    dc_vals:     const i32[:],
) -> bool {
    let s2 = mb_w * 2;
    for k in 4 {
        let bx = k & 1;
        let by = k >> 1;
        let nc = h264_cavlc_chroma_ac_nc(mb_x, mb_y, bx, by, mb_w, cur_slice, mb_slice_id, nz_grid);
        var scan: i16[16] = [0; 16];
        var tc:   i32     = 0;
        if !h264_read_cavlc_block(br, rbsp, nc, 15, scan[1..16], tc) { return false; }

        let nz_pos = (mb_y * 2 + by) * s2 + mb_x * 2 + bx;
        guard nz_pos < nz_grid.len else { return false; }
        nz_grid[nz_pos] = tc as! u8;

        let off = (mb_y * 8 + by * 4) * c_str + mb_x * 8 + bx * 4;
        if tc > 0 {
            var scaled: i32[16] = [0; 16];
            scaled[0] = dc_vals[k];
            h264_dequant_4x4(scan[..], scaled[..], qp_c, true);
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
        if p < ctx.nz_cb.len { ctx.nz_cb[p] = 0; }
        if p < ctx.nz_cr.len { ctx.nz_cr[p] = 0; }
    }
}

fn h264_res_chroma(
    ctx:        H264FrameCtx&,
    br:         H264BitReader&,
    rbsp:       const u8[:],
    cur_slice:  i32,
    mb_x:       i64,
    mb_y:       i64,
    qp_cb:      i32,
    qp_cr:      i32,
    cbp_chroma: i32,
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

    var dc_cb: i32[4] = [0; 4];
    var dc_cr: i32[4] = [0; 4];
    if tc_cb > 0 { h264_hadamard2x2_dc(dc_cb_scan[..], dc_cb[..], qp_cb); }
    if tc_cr > 0 { h264_hadamard2x2_dc(dc_cr_scan[..], dc_cr[..], qp_cr); }

    if cbp_chroma == 1 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        h264_chroma_dc_only(ctx.u[..], mb_x, mb_y, ctx.c_stride, dc_cb[..]);
        h264_chroma_dc_only(ctx.v[..], mb_x, mb_y, ctx.c_stride, dc_cr[..]);
        return true;
    }
    if !h264_res_chroma_ac_plane(ctx.u[..], ctx.nz_cb[..], ctx.c_stride, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], br, rbsp, mb_x, mb_y, qp_cb, dc_cb[..]) {
        return false;
    }
    return h264_res_chroma_ac_plane(ctx.v[..], ctx.nz_cr[..], ctx.c_stride, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], br, rbsp, mb_x, mb_y, qp_cr, dc_cr[..]);
}
