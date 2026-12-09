// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 CABAC neighbor derivation (Section 9.3.3.1) and residual decoding.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

const H264_XY_TO_Z4: i64[16] = [0, 1, 4, 5, 2, 3, 6, 7, 8, 9, 12, 13, 10, 11, 14, 15];

root struct H264CabacMbCtx {
    mb_w:             i64       = 0,
    mb_h:             i64       = 0,
    mb_skip:          bool[>..] = [],
    mb_is_i4x4:       bool[>..] = [],
    mb_is_i16:        bool[>..] = [],
    mb_is_ipcm:       bool[>..] = [],
    mb_is_b_dir:      bool[>..] = [],
    mb_t8x8:          bool[>..] = [],
    chroma_mode:      u8[>..]   = [],
    cbp_luma:         u8[>..]   = [],
    cbp_chroma:       u8[>..]   = [],
    cbf_luma_dc:      u8[>..]   = [],
    cbf_y:            u16[>..]  = [],
    cbf_cb_dc:        u8[>..]   = [],
    cbf_cr_dc:        u8[>..]   = [],
    cbf_cb_ac:        u8[>..]   = [],
    cbf_cr_ac:        u8[>..]   = [],
    mvd_l0_x:         i16[>..]  = [],
    mvd_l0_y:         i16[>..]  = [],
    mvd_l1_x:         i16[>..]  = [],
    mvd_l1_y:         i16[>..]  = [],
    has_l0:           bool[>..] = [],
    has_l1:           bool[>..] = [],
    ref_l0_gt0:       bool[>..] = [],
    ref_l1_gt0:       bool[>..] = [],
    prev_qp_delta_nz: bool      = false,
}

fn h264_cabac_ctx_prepare(cc: H264CabacMbCtx&, mb_w: i64, mb_h: i64) -> bool {
    guard mb_w > 0 && mb_h > 0 && mb_w <= 512 && mb_h <= 512 else { return false; }
    let n_mb = mb_w * mb_h;
    let n_4x4 = n_mb * 16;
    cc.mb_w = mb_w;
    cc.mb_h = mb_h;
    cc.prev_qp_delta_nz = false;

    cc.mb_skip.resize(0);
    cc.mb_skip.resize(n_mb, false);
    cc.mb_is_i4x4.resize(0);
    cc.mb_is_i4x4.resize(n_mb, false);
    cc.mb_is_i16.resize(0);
    cc.mb_is_i16.resize(n_mb, false);
    cc.mb_is_ipcm.resize(0);
    cc.mb_is_ipcm.resize(n_mb, false);
    cc.mb_is_b_dir.resize(0);
    cc.mb_is_b_dir.resize(n_mb, false);
    cc.mb_t8x8.resize(0);
    cc.mb_t8x8.resize(n_mb, false);
    cc.chroma_mode.resize(0);
    cc.chroma_mode.resize(n_mb, 0);
    cc.cbp_luma.resize(0);
    cc.cbp_luma.resize(n_mb, 0);
    cc.cbp_chroma.resize(0);
    cc.cbp_chroma.resize(n_mb, 0);
    cc.cbf_luma_dc.resize(0);
    cc.cbf_luma_dc.resize(n_mb, 0);
    cc.cbf_y.resize(0);
    cc.cbf_y.resize(n_mb, 0);
    cc.cbf_cb_dc.resize(0);
    cc.cbf_cb_dc.resize(n_mb, 0);
    cc.cbf_cr_dc.resize(0);
    cc.cbf_cr_dc.resize(n_mb, 0);
    cc.cbf_cb_ac.resize(0);
    cc.cbf_cb_ac.resize(n_mb, 0);
    cc.cbf_cr_ac.resize(0);
    cc.cbf_cr_ac.resize(n_mb, 0);

    cc.mvd_l0_x.resize(0);
    cc.mvd_l0_x.resize(n_4x4, 0);
    cc.mvd_l0_y.resize(0);
    cc.mvd_l0_y.resize(n_4x4, 0);
    cc.mvd_l1_x.resize(0);
    cc.mvd_l1_x.resize(n_4x4, 0);
    cc.mvd_l1_y.resize(0);
    cc.mvd_l1_y.resize(n_4x4, 0);
    cc.has_l0.resize(0);
    cc.has_l0.resize(n_4x4, false);
    cc.has_l1.resize(0);
    cc.has_l1.resize(n_4x4, false);
    cc.ref_l0_gt0.resize(0);
    cc.ref_l0_gt0.resize(n_4x4, false);
    cc.ref_l1_gt0.resize(0);
    cc.ref_l1_gt0.resize(n_4x4, false);
    return true;
}

fn h264_cabac_mb_idx_if_avail(
    ctx:      const H264FrameCtx&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
) -> i64 {
    if mb_x < 0 || mb_x >= ctx.mb_w || mb_y < 0 || mb_y >= ctx.mb_h { return -1; }
    let idx = mb_y * ctx.mb_w + mb_x;
    guard idx < ctx.mb_slice_id.len else { return -1; }
    return if ctx.mb_slice_id[idx] == slice_id { idx } else { -1 };
}

fn h264_cabac_cond_not_skip(cc: const H264CabacMbCtx&, nb: i64) -> i64 {
    if nb < 0 { return 0; }
    return if cc.mb_skip[nb] { 0 } else { 1 };
}

fn h264_cabac_cond_mb_type_i(ctx: const H264FrameCtx&, cc: const H264CabacMbCtx&, nb: i64) -> i64 {
    if nb < 0 { return 0; }
    return if cc.mb_is_i4x4[nb] { 0 } else { 1 };
}

fn h264_cabac_cond_mb_type_b(cc: const H264CabacMbCtx&, nb: i64) -> i64 {
    if nb < 0 { return 0; }
    return if cc.mb_skip[nb] || cc.mb_is_b_dir[nb] { 0 } else { 1 };
}

fn h264_cabac_cond_t8x8(cc: const H264CabacMbCtx&, nb: i64) -> i64 {
    if nb < 0 || nb >= cc.mb_t8x8.len { return 0; }
    return if cc.mb_t8x8[nb] { 1 } else { 0 };
}

fn h264_cabac_cond_chroma(ctx: const H264FrameCtx&, cc: const H264CabacMbCtx&, nb: i64) -> i64 {
    if nb < 0 || !ctx.mb_is_intra[nb] || cc.mb_is_ipcm[nb] { return 0; }
    return if cc.chroma_mode[nb] != 0 { 1 } else { 0 };
}

fn h264_cabac_cbp_luma_cond(
    ctx:      const H264FrameCtx&,
    cc:       const H264CabacMbCtx&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
    i8x:      i64,
    i8y:      i64,
    cur_cbp:  i32,
) -> i64 {
    if i8x >= 0 && i8y >= 0 {
        let bit = (i8y * 2 + i8x) as! u32;
        return if ((cur_cbp >> bit) & 1) != 0 { 0 } else { 1 };
    }
    let nx = if i8x < 0 { mb_x - 1 } else { mb_x };
    let ny = if i8y < 0 { mb_y - 1 } else { mb_y };
    let nb = h264_cabac_mb_idx_if_avail(ctx, nx, ny, slice_id);
    if nb < 0 || cc.mb_is_ipcm[nb] { return 0; }
    if cc.mb_skip[nb] { return 1; }
    let nbx = i8x & 1;
    let nby = i8y & 1;
    let bit = (nby * 2 + nbx) as! u32;
    let cbp_n: i32 = cc.cbp_luma[nb];
    return if ((cbp_n >> bit) & 1) != 0 { 0 } else { 1 };
}

fn h264_cabac_cbp_chroma_cond(cc: const H264CabacMbCtx&, nb: i64, bin_idx: i32) -> i64 {
    if nb < 0 { return 0; }
    if cc.mb_is_ipcm[nb] { return 1; }
    if cc.mb_skip[nb] { return 0; }
    let cc_n: i32 = cc.cbp_chroma[nb];
    if bin_idx == 0 { return if cc_n != 0 { 1 } else { 0 }; }
    return if cc_n == 2 { 1 } else { 0 };
}

fn h264_cabac_dec_cbp(
    c:        H264Cabac&,
    ctx:      const H264FrameCtx&,
    cc:       const H264CabacMbCtx&,
    rbsp:     const u8[:],
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
) -> i32, i32 {
    var luma: i32 = 0;
    for b8 in 4 {
        let i8x = b8 & 1;
        let i8y = b8 >> 1;
        let ca = h264_cabac_cbp_luma_cond(ctx, cc, mb_x, mb_y, slice_id, i8x - 1, i8y, luma);
        let cb = h264_cabac_cbp_luma_cond(ctx, cc, mb_x, mb_y, slice_id, i8x, i8y - 1, luma);
        let bit = h264_cabac_dec_bin(c, rbsp, 73 + ca + 2 * cb);
        if bit != 0 { luma |= 1 << (b8 as! u32); }
    }

    let n_a = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let n_b = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    var ch: i32 = 0;
    let c0a = h264_cabac_cbp_chroma_cond(cc, n_a, 0);
    let c0b = h264_cabac_cbp_chroma_cond(cc, n_b, 0);
    if h264_cabac_dec_bin(c, rbsp, 77 + c0a + 2 * c0b) != 0 {
        let c1a = h264_cabac_cbp_chroma_cond(cc, n_a, 1);
        let c1b = h264_cabac_cbp_chroma_cond(cc, n_b, 1);
        ch = 1 + h264_cabac_dec_bin(c, rbsp, 81 + c1a + 2 * c1b);
    }
    return luma, ch;
}

fn h264_u16_bit(v: u16, bit: i64) -> i64 {
    let shifted: u16 = (v >> (bit as! u32)) & 1;
    return shifted;
}

fn h264_cabac_cbf_dc_cond(cc: const H264CabacMbCtx&, nb: i64, cur_intra: bool, cat: i64, is_cr: bool) -> i64 {
    if nb < 0 { return if cur_intra { 1 } else { 0 }; }
    if cc.mb_is_ipcm[nb] { return 1; }
    if cat == 0 {
        let dc: i64 = cc.cbf_luma_dc[nb];
        return if cc.mb_is_i16[nb] { dc } else { 0 };
    }
    if cc.mb_skip[nb] || cc.cbp_chroma[nb] == 0 { return 0; }
    let v: u8 = if is_cr { cc.cbf_cr_dc[nb] } else { cc.cbf_cb_dc[nb] };
    return v;
}

fn h264_cabac_cbf_luma_cond(
    ctx:       const H264FrameCtx&,
    cc:        const H264CabacMbCtx&,
    mb_x:      i64,
    mb_y:      i64,
    slice_id:  i32,
    bx:        i64,
    by:        i64,
    cur_intra: bool,
    cur_cbf:   u16,
) -> i64 {
    if bx >= 0 && by >= 0 {
        return h264_u16_bit(cur_cbf, H264_XY_TO_Z4[by * 4 + bx]);
    }
    let nx = if bx < 0 { mb_x - 1 } else { mb_x };
    let ny = if by < 0 { mb_y - 1 } else { mb_y };
    let nb = h264_cabac_mb_idx_if_avail(ctx, nx, ny, slice_id);
    if nb < 0 { return if cur_intra { 1 } else { 0 }; }
    if cc.mb_is_ipcm[nb] { return 1; }
    let z = H264_XY_TO_Z4[(by & 3) * 4 + (bx & 3)];
    let cbp_bit = ((cc.cbp_luma[nb] as! i32) >> ((z >> 2) as! u32)) & 1;
    if cc.mb_skip[nb] || cbp_bit == 0 { return 0; }
    return h264_u16_bit(cc.cbf_y[nb], z);
}

fn h264_cabac_cbf_chroma_ac_cond(
    ctx:       const H264FrameCtx&,
    cc:        const H264CabacMbCtx&,
    mb_x:      i64,
    mb_y:      i64,
    slice_id:  i32,
    cx:        i64,
    cy:        i64,
    is_cr:     bool,
    cur_intra: bool,
    cur_mask:  u8,
) -> i64 {
    if cx >= 0 && cy >= 0 {
        return h264_u16_bit(cur_mask, cy * 2 + cx);
    }
    let nx = if cx < 0 { mb_x - 1 } else { mb_x };
    let ny = if cy < 0 { mb_y - 1 } else { mb_y };
    let nb = h264_cabac_mb_idx_if_avail(ctx, nx, ny, slice_id);
    if nb < 0 { return if cur_intra { 1 } else { 0 }; }
    if cc.mb_is_ipcm[nb] { return 1; }
    if cc.mb_skip[nb] || cc.cbp_chroma[nb] != 2 { return 0; }
    let k = ((cy & 1) * 2) + (cx & 1);
    let m: u16 = if is_cr { cc.cbf_cr_ac[nb] } else { cc.cbf_cb_ac[nb] };
    return h264_u16_bit(m, k);
}

fn h264_cabac_set_mv_rect_ctx(
    cc:      H264CabacMbCtx&,
    gx:      i64,
    gy:      i64,
    bw:      i64,
    bh:      i64,
    is_l1:   bool,
    has_val: bool,
    ref_gt0: bool,
    mvd_x:   i32,
    mvd_y:   i32,
) {
    let s4 = cc.mb_w * 4;
    let mx = mvd_x as! i16;
    let my = mvd_y as! i16;
    for dy in bh {
        let row = (gy + dy) * s4;
        for dx in bw {
            let p = row + gx + dx;
            if is_l1 {
                cc.has_l1[p] = has_val;
                cc.ref_l1_gt0[p] = ref_gt0;
                cc.mvd_l1_x[p] = mx;
                cc.mvd_l1_y[p] = my;
            } else {
                cc.has_l0[p] = has_val;
                cc.ref_l0_gt0[p] = ref_gt0;
                cc.mvd_l0_x[p] = mx;
                cc.mvd_l0_y[p] = my;
            }
        }
    }
}

fn h264_cabac_nb4_avail(
    ctx:      const H264FrameCtx&,
    nx:       i64,
    ny:       i64,
    slice_id: i32,
) -> i64 {
    if nx < 0 || ny < 0 || nx >= ctx.mb_w * 4 || ny >= ctx.mb_h * 4 { return -1; }
    let mb_idx = (ny >> 2) * ctx.mb_w + (nx >> 2);
    if ctx.mb_slice_id[mb_idx] != slice_id { return -1; }
    return ny * (ctx.mb_w * 4) + nx;
}

fn h264_cabac_ref_cond_side(
    ctx:      const H264FrameCtx&,
    cc:       const H264CabacMbCtx&,
    nx:       i64,
    ny:       i64,
    slice_id: i32,
    is_l1:    bool,
) -> i64 {
    let p = h264_cabac_nb4_avail(ctx, nx, ny, slice_id);
    if p < 0 { return 0; }
    let ok_flag = if is_l1 { cc.has_l1[p] && cc.ref_l1_gt0[p] } else { cc.has_l0[p] && cc.ref_l0_gt0[p] };
    return if ok_flag { 1 } else { 0 };
}

fn h264_cabac_mvd_abs_side(
    ctx:      const H264FrameCtx&,
    cc:       const H264CabacMbCtx&,
    nx:       i64,
    ny:       i64,
    slice_id: i32,
    is_l1:    bool,
    comp:     i64,
) -> i32 {
    let p = h264_cabac_nb4_avail(ctx, nx, ny, slice_id);
    if p < 0 { return 0; }
    if is_l1 {
        if !cc.has_l1[p] { return 0; }
        let v: i32 = if comp == 0 { cc.mvd_l1_x[p] } else { cc.mvd_l1_y[p] };
        return if v < 0 { -v } else { v };
    }
    if !cc.has_l0[p] { return 0; }
    let v: i32 = if comp == 0 { cc.mvd_l0_x[p] } else { cc.mvd_l0_y[p] };
    return if v < 0 { -v } else { v };
}
