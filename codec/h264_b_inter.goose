// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Main Profile B-slice Inter Prediction, Weighted Prediction, and Direct Mode.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

extern fn ktv_h264_blend_bi_unweighted_inplace(
    dst:   u8[:],
    d_off: i64,
    d_str: i64,
    s1:    const u8[:],
    w:     i64,
    h:     i64,
) = "ktv_h264_blend_bi_unweighted_inplace";

extern fn ktv_h264_blend_bi_unweighted(
    dst:   u8[:],
    d_off: i64,
    d_str: i64,
    s0:    const u8[:],
    s1:    const u8[:],
    w:     i64,
    h:     i64,
) = "ktv_h264_blend_bi_unweighted";

extern fn ktv_h264_blend_bi_weighted(
    dst:    u8[:],
    d_off:  i64,
    d_str:  i64,
    s0:     const u8[:],
    s1:     const u8[:],
    w:      i64,
    h:      i64,
    log_wd: i32,
    w0:     i32,
    o0:     i32,
    w1:     i32,
    o1:     i32,
) = "ktv_h264_blend_bi_weighted";

extern fn ktv_h264_mc_yuv_bipred_w(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    ref0_y:    const u8[:],
    ref0_u:    const u8[:],
    ref0_v:    const u8[:],
    ref1_y:    const u8[:],
    ref1_u:    const u8[:],
    ref1_v:    const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv0_x:     i32,
    mv0_y:     i32,
    mv1_x:     i32,
    mv1_y:     i32,
    w:         i64,
    h:         i64,
    log_wd:    i32,
    w0:        i32,
    o0:        i32,
    w1:        i32,
    o1:        i32,
) = "ktv_h264_mc_yuv_bipred_w";

extern fn ktv_h264_mc_yuv_batch_w(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_str:     i64,
    c_str:     i64,
    pool_y:    const u8[:],
    pool_u:    const u8[:],
    pool_v:    const u8[:],
    num_slots: i64,
    y_bytes:   i64,
    c_bytes:   i64,
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    parts:     const i32[:],
    n_parts:   i64,
    log_wd:    i32,
    weights:   const i32[:],
) = "ktv_h264_mc_yuv_batch_w";

extern fn ktv_h264_mt_mc_yuv_bipred_w(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    mt_ctx_id: i64,
    s0:        i64,
    rb0:       i32,
    rg0:       i32,
    s1:        i64,
    rb1:       i32,
    rg1:       i32,
    pool_y:    const u8[:],
    pool_u:    const u8[:],
    pool_v:    const u8[:],
    num_slots: i64,
    y_bytes:   i64,
    c_bytes:   i64,
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv0_x:     i32,
    mv0_y:     i32,
    mv1_x:     i32,
    mv1_y:     i32,
    w:         i64,
    h:         i64,
    log_wd:    i32,
    w0:        i32,
    o0:        i32,
    w1:        i32,
    o1:        i32,
) = "ktv_h264_mt_mc_yuv_bipred_w";

extern fn ktv_h264_mt_mc_yuv_batch_w(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_str:     i64,
    c_str:     i64,
    mt_ctx_id: i64,
    ref_bufs:  const i32[:],
    ref_gens:  const i32[:],
    pool_y:    const u8[:],
    pool_u:    const u8[:],
    pool_v:    const u8[:],
    num_slots: i64,
    y_bytes:   i64,
    c_bytes:   i64,
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    parts:     const i32[:],
    n_parts:   i64,
    log_wd:    i32,
    weights:   const i32[:],
) = "ktv_h264_mt_mc_yuv_batch_w";

extern fn ktv_h264_weight_plane_inplace(
    plane:    u8[:],
    off:      i64,
    str:      i64,
    w:        i64,
    h:        i64,
    log_wd:   i32,
    wt:       i32,
    bias_off: i32,
) = "ktv_h264_weight_plane_inplace";

struct H264BDirectBase {
    r0:          i8     = -1,
    r1:          i8     = -1,
    mv0:         H264Mv = H264Mv {},
    mv1:         H264Mv = H264Mv {},
    direct_zero: bool   = false,
}

struct H264McPart {
    gx:   i64    = 0,
    gy:   i64    = 0,
    bw:   i64    = 1,
    bh:   i64    = 1,
    mv0:  H264Mv = H264Mv {},
    mv1:  H264Mv = H264Mv {},
    use0: bool   = false,
    use1: bool   = false,
}

checkfree inline fn h264_b_slot_uid(dpb: const H264DpbView&, slot: i32) -> i32 {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.slots.len else { return -1; }
    return dpb.slots[s].uid;
}

checkfree inline fn h264_b_make_mv(mx: i16, my: i16, ri: i8, slot: i32, dpb: const H264DpbView&) -> H264Mv {
    return H264Mv {
        x:       mx,
        y:       my,
        ref_idx: ri,
        ref_id:  h264_b_slot_uid(dpb, slot),
    };
}

checkfree inline fn h264_b_clamp_i32(v: i32, lo: i32, hi: i32) -> i32 {
    return if v < lo { lo } else if v > hi { hi } else { v };
}

checkfree inline fn h264_b_dist_scale(cur_poc: i32, poc0: i32, poc1: i32, ok: bool&) -> i32 {
    let td = h264_b_clamp_i32(poc1 - poc0, -128, 127);
    if td == 0 {
        ok = false;
        return 0;
    }
    let tb = h264_b_clamp_i32(cur_poc - poc0, -128, 127);
    let tx: i32 = (16384 + (abs(td) >> 1)) / td;
    ok = true;
    return h264_b_clamp_i32((tb * tx + 32) >> 6, -1024, 1023);
}

checkfree inline fn h264_b_implicit_weights_slots(
    slots:   const H264DpbSlot[:],
    cur_poc: i32,
    s0:      i32,
    s1:      i32,
    wy0_out: i32&,
    wy1_out: i32&,
) {
    wy0_out = 32;
    wy1_out = 32;
    let i0: i64 = s0;
    let i1: i64 = s1;
    guard i0 >= 0 && i0 < 17 && i1 >= 0 && i1 < 17 && i0 < slots.len && i1 < slots.len else { return; }
    let sl0 .= slots[i0];
    let sl1 .= slots[i1];
    if sl0.is_long || sl1.is_long { return; }
    var ok = false;
    let ds = h264_b_dist_scale(cur_poc, sl0.poc, sl1.poc, ok);
    if !ok { return; }
    let w1 = ds >> 2;
    if w1 < -64 || w1 > 128 { return; }
    wy0_out = 64 - w1;
    wy1_out = w1;
}

fn h264_b_needs_impl_planes(dpb: const H264Dpb&, cur_poc: i32) -> bool {
    let l0n = if dpb.l0_len < 0 { 0 } else if dpb.l0_len > 17 { 17 } else { dpb.l0_len };
    let l1n = if dpb.l1_len < 0 { 0 } else if dpb.l1_len > 17 { 17 } else { dpb.l1_len };
    var wy0: i32 = 32;
    var wy1: i32 = 32;
    for i in l0n {
        let s0 = dpb.l0_list[i];
        for j in l1n {
            let s1 = dpb.l1_list[j];
            h264_b_implicit_weights_slots(dpb.slots[..], cur_poc, s0, s1, wy0, wy1);
            if wy0 != 32 || wy1 != 32 { return true; }
        }
    }
    return false;
}

checkfree inline fn h264_b_implicit_weights_out(
    dpb:     const H264DpbView&,
    cur_poc: i32,
    s0:      i32,
    s1:      i32,
    wy0_out: i32&,
    wy1_out: i32&,
) {
    h264_b_implicit_weights_slots(dpb.slots, cur_poc, s0, s1, wy0_out, wy1_out);
}

checkfree inline fn h264_b_implicit_weights_cached(
    ctx:     H264FrameView&,
    dpb:     const H264DpbView&,
    cur_poc: i32,
    s0:      i32,
    s1:      i32,
    wy0_out: i32&,
    wy1_out: i32&,
) {
    if ctx.imp_w_s0 == s0 && ctx.imp_w_s1 == s1 && ctx.imp_w_poc == cur_poc {
        wy0_out = ctx.imp_w0;
        wy1_out = ctx.imp_w1;
        return;
    }
    h264_b_implicit_weights_out(dpb, cur_poc, s0, s1, wy0_out, wy1_out);
    ctx.imp_w_poc = cur_poc;
    ctx.imp_w_s0 = s0;
    ctx.imp_w_s1 = s1;
    ctx.imp_w0 = wy0_out;
    ctx.imp_w1 = wy1_out;
}

fn h264_b_blend_ok(
    dst_len: i64,
    d_off:   i64,
    d_str:   i64,
    s0_len:  i64,
    s1_len:  i64,
    w:       i64,
    h:       i64,
) -> bool {
    return d_off >= 0 && d_str >= w && d_off + (h - 1) * d_str + w <= dst_len && h * w <= s0_len && h * w <= s1_len;
}

checkfree fn h264_b_blend_bi_unweighted_inplace(
    dst:     u8[:],
    d_off:   i64,
    d_str:   i64,
    s1:      const u8[:],
    w:       i64,
    h:       i64,
    simd_on: bool,
) {
    guard w >= 1 && h >= 1 && h264_b_blend_ok(dst.len, d_off, d_str, s1.len, s1.len, w, h) else { return; }
    if simd_on {
        ktv_h264_blend_bi_unweighted_inplace(dst, d_off, d_str, s1, w, h);
        return;
    }
    for r in h {
        let doff = d_off + r * d_str;
        let de = doff + w;
        let soff = r * w;
        let se = soff + w;
        guard doff >= 0 && doff <= de && de <= dst.len && soff >= 0 && soff <= se && se <= s1.len else {
            return;
        }
        h264_avg2_row(dst[doff..de], dst[doff..de], s1[soff..se], w);
    }
}

checkfree fn h264_b_blend_bi_unweighted(
    dst:     u8[:],
    d_off:   i64,
    d_str:   i64,
    s0:      const u8[:],
    s1:      const u8[:],
    w:       i64,
    h:       i64,
    simd_on: bool,
) {
    guard w >= 1 && h >= 1 && h264_b_blend_ok(dst.len, d_off, d_str, s0.len, s1.len, w, h) else { return; }
    if simd_on {
        ktv_h264_blend_bi_unweighted(dst, d_off, d_str, s0, s1, w, h);
        return;
    }
    for r in h {
        let doff = d_off + r * d_str;
        let de = doff + w;
        let soff = r * w;
        let se = soff + w;
        guard doff >= 0 && doff <= de && de <= dst.len && soff >= 0 && soff <= se && se <= s0.len && se <= s1.len
        else {
            return;
        }
        h264_avg2_row(dst[doff..de], s0[soff..se], s1[soff..se], w);
    }
}

checkfree fn h264_b_blend_bi_weighted_row(
    drow:     u8[:],
    r0:       const u8[:],
    r1:       const u8[:],
    w:        i64,
    w0:       i32,
    w1:       i32,
    bias:     i32,
    sh_amt:   u32,
    off_comb: i32,
) {
    guard w >= 1 && drow.len >= w && r0.len >= w && r1.len >= w else { return; }
    for c in w {
        let p0: i32 = r0[c];
        let p1: i32 = r1[c];
        let v = ((p0 * w0 + p1 * w1 + bias) >> sh_amt) + off_comb;
        drow[c] = clamp_u8(v);
    }
}

checkfree fn h264_b_blend_bi_weighted(
    dst:     u8[:],
    d_off:   i64,
    d_str:   i64,
    s0:      const u8[:],
    s1:      const u8[:],
    w:       i64,
    h:       i64,
    log_wd:  i32,
    w0:      i32,
    o0:      i32,
    w1:      i32,
    o1:      i32,
    simd_on: bool,
) {
    guard w >= 1 && h >= 1 && h264_b_blend_ok(dst.len, d_off, d_str, s0.len, s1.len, w, h) else { return; }
    if simd_on {
        ktv_h264_blend_bi_weighted(dst, d_off, d_str, s0, s1, w, h, log_wd, w0, o0, w1, o1);
        return;
    }
    let one:    i32 = 1;
    let bias:   i32 = one << (log_wd as! u32);
    let sh_amt: u32 = (log_wd + 1) as! u32;
    let off_comb = (o0 + o1 + 1) >> 1;
    for r in h {
        let doff = d_off + r * d_str;
        let de = doff + w;
        let soff = r * w;
        let se = soff + w;
        guard doff >= 0 && doff <= de && de <= dst.len && soff >= 0 && soff <= se && se <= s0.len && se <= s1.len
        else {
            return;
        }
        h264_b_blend_bi_weighted_row(dst[doff..de], s0[soff..se], s1[soff..se], w, w0, w1, bias, sh_amt, off_comb);
    }
}

fn h264_b_blend_bi_plane(
    dst:      u8[:],
    d_off:    i64,
    d_str:    i64,
    s0:       const u8[:],
    s1:       const u8[:],
    w:        i64,
    h:        i64,
    weighted: bool,
    log_wd:   i32,
    w0:       i32,
    o0:       i32,
    w1:       i32,
    o1:       i32,
    simd_on:  bool,
) {
    if !weighted || (w0 == 32 && w1 == 32 && o0 == 0 && o1 == 0 && log_wd == 5) {
        h264_b_blend_bi_unweighted(dst, d_off, d_str, s0, s1, w, h, simd_on);
        return;
    }
    h264_b_blend_bi_weighted(dst, d_off, d_str, s0, s1, w, h, log_wd, w0, o0, w1, o1, simd_on);
}

fn h264_b_mc_slot_scratch(
    mt_ctx_id: i64,
    ref_buf:   i32,
    ref_gen:   i32,
    dpb:       const H264DpbView&,
    slot:      i32,
    gx:        i64,
    gy:        i64,
    bw:        i64,
    bh:        i64,
    mv:        H264Mv,
    py:        u8[:],
    pu:        u8[:],
    pv:        u8[:],
    simd_on:   bool,
) -> bool {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots else { return false; }
    let w = bw * 4;
    let h = bh * 4;
    let cw = bw * 2;
    let ch = bh * 2;
    let rw = dpb.mb_w * 16;
    let rh = dpb.mb_h * 16;
    if mt_ctx_id >= 0 && simd_on {
        ktv_h264_mt_mc_yuv(
            py, pu, pv, 0, w, 0, cw,
            mt_ctx_id, s, ref_buf, ref_gen,
            dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
            dpb.y_plane_bytes, dpb.c_plane_bytes, rw, rh, dpb.y_stride, dpb.c_stride,
            gx * 4, gy * 4, mv.x, mv.y, w, h,
        );
        return true;
    }
    h264_mc_yuv_ex(
        py, pu, pv, 0, w, 0, cw,
        h264_dpb_slot_y_view(dpb, slot), h264_dpb_slot_u_view(dpb, slot), h264_dpb_slot_v_view(dpb, slot),
        rw, rh, dpb.y_stride, dpb.c_stride, gx * 4, gy * 4, mv.x, mv.y, w, h, simd_on,
    );
    return true;
}

checkfree inline fn h264_b_mc_slot_direct(
    ctx:  H264FrameView&,
    dpb:  const H264DpbView&,
    slot: i32,
    gx:   i64,
    gy:   i64,
    bw:   i64,
    bh:   i64,
    mv:   H264Mv,
) -> bool {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots else { return false; }
    let rw_y = ctx.mb_w * 16;
    let rh_y = ctx.mb_h * 16;
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    if ctx.mt_ctx_id >= 0 && ctx.simd_on {
        guard s < ctx.mt_ref_buf.len && s < ctx.mt_ref_gen.len else { return false; }
        ktv_h264_mt_mc_yuv(
            ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
            ctx.mt_ctx_id, s, ctx.mt_ref_buf[s], ctx.mt_ref_gen[s],
            dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
            dpb.y_plane_bytes, dpb.c_plane_bytes, rw_y, rh_y, dpb.y_stride, dpb.c_stride,
            gx * 4, gy * 4, mv.x, mv.y, bw * 4, bh * 4,
        );
        return true;
    }
    h264_mc_yuv_ex(
        ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
        h264_dpb_slot_y_view(dpb, slot), h264_dpb_slot_u_view(dpb, slot), h264_dpb_slot_v_view(dpb, slot),
        rw_y, rh_y, dpb.y_stride, dpb.c_stride, gx * 4, gy * 4, mv.x, mv.y, bw * 4, bh * 4, ctx.simd_on,
    );
    return true;
}

checkfree inline fn h264_b_store_mv_row4(grid: H264Mv[:], row: i64, mv: H264Mv) {
    let end = row + 4;
    guard row >= 0 && row <= end && end <= grid.len else { return; }
    let dst = grid[row..end];
    guard dst.len >= 4 else { return; }
    dst[0] = mv;
    dst[1] = mv;
    dst[2] = mv;
    dst[3] = mv;
}

checkfree inline fn h264_b_store_mv_4x4(grid: H264Mv[:], s4: i64, gx: i64, gy: i64, mv: H264Mv) {
    let b0 = gy * s4 + gx;
    h264_b_store_mv_row4(grid, b0, mv);
    h264_b_store_mv_row4(grid, b0 + s4, mv);
    h264_b_store_mv_row4(grid, b0 + 2 * s4, mv);
    h264_b_store_mv_row4(grid, b0 + 3 * s4, mv);
}

checkfree inline fn h264_b_store_mv_row(grid: H264Mv[:], row: i64, bw: i64, mv: H264Mv) {
    let end = row + bw;
    guard row >= 0 && row <= end && end <= grid.len else { return; }
    let dst = grid[row..end];
    if bw == 4 && dst.len >= 4 {
        dst[0] = mv;
        dst[1] = mv;
        dst[2] = mv;
        dst[3] = mv;
    } else if bw == 2 && dst.len >= 2 {
        dst[0] = mv;
        dst[1] = mv;
    } else {
        for dx in bw {
            if dx < dst.len { dst[dx] = mv; }
        }
    }
}

checkfree inline fn h264_b_store_mv_rect(
    grid: H264Mv[:],
    mb_w: i64,
    gx:   i64,
    gy:   i64,
    bw:   i64,
    bh:   i64,
    mv:   H264Mv,
) {
    let s4 = mb_w * 4;
    guard mb_w > 0 && gx >= 0 && gy >= 0 && bw > 0 && bh > 0 && gx + bw <= s4 else { return; }
    if bw == 4 && bh == 4 {
        h264_b_store_mv_4x4(grid, s4, gx, gy, mv);
        return;
    }
    for dy in bh {
        h264_b_store_mv_row(grid, (gy + dy) * s4 + gx, bw, mv);
    }
}

fn h264_b_blend_expl_bi_planes(
    ctx: H264FrameView&,
    sh:  const H264SliceHdr&,
    gx:  i64,
    gy:  i64,
    bw:  i64,
    bh:  i64,
    mv0: H264Mv,
    mv1: H264Mv,
    p0y: const u8[:],
    p0u: const u8[:],
    p0v: const u8[:],
    p1y: const u8[:],
    p1u: const u8[:],
    p1v: const u8[:],
) -> bool {
    let i0: i64 = mv0.ref_idx;
    let i1: i64 = mv1.ref_idx;
    guard i0 >= 0 && i0 < 16 && i1 >= 0 && i1 < 16 else { return false; }
    let wp0 .= sh.l0_weights[i0];
    let wp1 .= sh.l1_weights[i1];
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    h264_b_blend_bi_plane(ctx.y[..], y_off, ctx.y_stride, p0y, p1y, bw * 4, bh * 4, true, sh.luma_log2_denom, wp0.luma_w, wp0.luma_o, wp1.luma_w, wp1.luma_o, ctx.simd_on);
    h264_b_blend_bi_plane(ctx.u[..], c_off, ctx.c_stride, p0u, p1u, bw * 2, bh * 2, true, sh.chroma_log2_denom, wp0.cb_w, wp0.cb_o, wp1.cb_w, wp1.cb_o, ctx.simd_on);
    h264_b_blend_bi_plane(ctx.v[..], c_off, ctx.c_stride, p0v, p1v, bw * 2, bh * 2, true, sh.chroma_log2_denom, wp0.cr_w, wp0.cr_o, wp1.cr_w, wp1.cr_o, ctx.simd_on);
    return true;
}

fn h264_b_blend_bi_unweighted_rect_scalar(
    ctx: H264FrameView&,
    dpb: const H264DpbView&,
    gx:  i64,
    gy:  i64,
    bw:  i64,
    bh:  i64,
    s0:  i32,
    mv0: H264Mv,
    s1:  i32,
    mv1: H264Mv,
) -> bool {
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    if !h264_b_mc_slot_direct(ctx, dpb, s0, gx, gy, bw, bh, mv0) { return false; }
    if !h264_b_mc_slot_scratch(-1, -1, 0, dpb, s1, gx, gy, bw, bh, mv1, ctx.b_p1y[..], ctx.b_p1u[..], ctx.b_p1v[..], ctx.simd_on) {
        return false;
    }
    h264_b_blend_bi_unweighted_inplace(ctx.y[..], y_off, ctx.y_stride, ctx.b_p1y[..], bw * 4, bh * 4, ctx.simd_on);
    h264_b_blend_bi_unweighted_inplace(ctx.u[..], c_off, ctx.c_stride, ctx.b_p1u[..], bw * 2, bh * 2, ctx.simd_on);
    h264_b_blend_bi_unweighted_inplace(ctx.v[..], c_off, ctx.c_stride, ctx.b_p1v[..], bw * 2, bh * 2, ctx.simd_on);
    return true;
}

inline fn h264_b_blend_bi_unweighted_rect(
    ctx: H264FrameView&,
    dpb: const H264DpbView&,
    gx:  i64,
    gy:  i64,
    bw:  i64,
    bh:  i64,
    s0:  i32,
    mv0: H264Mv,
    s1:  i32,
    mv1: H264Mv,
) -> bool {
    let s0_i: i64 = s0;
    let s1_i: i64 = s1;
    guard s0_i >= 0 && s0_i < dpb.num_slots && s1_i >= 0 && s1_i < dpb.num_slots else { return false; }
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    if ctx.simd_on {
        ktv_h264_mc_yuv_bipred(
            ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
            h264_dpb_slot_y_view(dpb, s0), h264_dpb_slot_u_view(dpb, s0), h264_dpb_slot_v_view(dpb, s0),
            h264_dpb_slot_y_view(dpb, s1), h264_dpb_slot_u_view(dpb, s1), h264_dpb_slot_v_view(dpb, s1),
            ctx.mb_w * 16, ctx.mb_h * 16, dpb.y_stride, dpb.c_stride,
            gx * 4, gy * 4, mv0.x, mv0.y, mv1.x, mv1.y, bw * 4, bh * 4,
        );
        return true;
    }
    return h264_b_blend_bi_unweighted_rect_scalar(ctx, dpb, gx, gy, bw, bh, s0, mv0, s1, mv1);
}

fn h264_b_blend_bi_weighted_rect(
    ctx: H264FrameView&,
    dpb: const H264DpbView&,
    sh:  const H264SliceHdr&,
    gx:  i64,
    gy:  i64,
    bw:  i64,
    bh:  i64,
    s0:  i32,
    mv0: H264Mv,
    s1:  i32,
    mv1: H264Mv,
    wy0: i32,
    wy1: i32,
) -> bool {
    let s0_i: i64 = s0;
    let s1_i: i64 = s1;
    guard s0_i >= 0 && s0_i < ctx.mt_ref_buf.len && s0_i < ctx.mt_ref_gen.len
        && s1_i >= 0 && s1_i < ctx.mt_ref_buf.len && s1_i < ctx.mt_ref_gen.len else {
        return false;
    }
    let rb0 = ctx.mt_ref_buf[s0_i];
    let rg0 = ctx.mt_ref_gen[s0_i];
    let rb1 = ctx.mt_ref_buf[s1_i];
    let rg1 = ctx.mt_ref_gen[s1_i];
    if !h264_b_mc_slot_scratch(ctx.mt_ctx_id, rb0, rg0, dpb, s0, gx, gy, bw, bh, mv0, ctx.b_p0y[..], ctx.b_p0u[..], ctx.b_p0v[..], ctx.simd_on) { return false; }
    if !h264_b_mc_slot_scratch(ctx.mt_ctx_id, rb1, rg1, dpb, s1, gx, gy, bw, bh, mv1, ctx.b_p1y[..], ctx.b_p1u[..], ctx.b_p1v[..], ctx.simd_on) { return false; }
    if sh.has_explicit_weights {
        return h264_b_blend_expl_bi_planes(
            ctx, sh, gx, gy, bw, bh, mv0, mv1,
            ctx.b_p0y[..], ctx.b_p0u[..], ctx.b_p0v[..], ctx.b_p1y[..], ctx.b_p1u[..], ctx.b_p1v[..],
        );
    }
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    h264_b_blend_bi_weighted(ctx.y[..], y_off, ctx.y_stride, ctx.b_p0y[..], ctx.b_p1y[..], bw * 4, bh * 4, 5, wy0, 0, wy1, 0, ctx.simd_on);
    h264_b_blend_bi_weighted(ctx.u[..], c_off, ctx.c_stride, ctx.b_p0u[..], ctx.b_p1u[..], bw * 2, bh * 2, 5, wy0, 0, wy1, 0, ctx.simd_on);
    h264_b_blend_bi_weighted(ctx.v[..], c_off, ctx.c_stride, ctx.b_p0v[..], ctx.b_p1v[..], bw * 2, bh * 2, 5, wy0, 0, wy1, 0, ctx.simd_on);
    return true;
}

inline fn h264_b_blend_bi_rect(
    ctx:     H264FrameView&,
    dpb:     const H264DpbView&,
    pps:     const H264Pps&,
    sh:      const H264SliceHdr&,
    cur_poc: i32,
    gx:      i64,
    gy:      i64,
    bw:      i64,
    bh:      i64,
    s0:      i32,
    mv0:     H264Mv,
    s1:      i32,
    mv1:     H264Mv,
) -> bool {
    if sh.has_explicit_weights {
        return h264_b_blend_bi_weighted_rect(ctx, dpb, sh, gx, gy, bw, bh, s0, mv0, s1, mv1, 32, 32);
    }
    var wy0: i32 = 32;
    var wy1: i32 = 32;
    if pps.weighted_bipred_idc == 2 {
        h264_b_implicit_weights_cached(ctx, dpb, cur_poc, s0, s1, wy0, wy1);
        if !(wy0 == 32 && wy1 == 32) {
            return h264_b_blend_bi_weighted_rect(ctx, dpb, sh, gx, gy, bw, bh, s0, mv0, s1, mv1, wy0, wy1);
        }
    }
    return h264_b_blend_bi_unweighted_rect(ctx, dpb, gx, gy, bw, bh, s0, mv0, s1, mv1);
}

checkfree inline fn h264_weight_plane_row(row: u8[:], w: i64, log_wd: i32, wt: i32, bias: i32, bias_off: i32, sh_amt: u32) {
    for c in w {
        if c < row.len {
            let p: i32 = row[c];
            let v = if log_wd >= 1 { ((p * wt + bias) >> sh_amt) + bias_off } else { p * wt + bias_off };
            row[c] = clamp_u8(v);
        }
    }
}

checkfree fn h264_weight_plane_inplace(plane: u8[:], off: i64, str: i64, w: i64, h: i64, log_wd: i32, wt: i32, bias_off: i32, simd_on: bool) {
    guard w >= 1 && h >= 1 && off >= 0 && str >= w && off + (h - 1) * str + w <= plane.len else { return; }
    if simd_on {
        ktv_h264_weight_plane_inplace(plane, off, str, w, h, log_wd, wt, bias_off);
        return;
    }
    let one:    i32 = 1;
    let bias:   i32 = if log_wd >= 1 { one << ((log_wd - 1) as! u32) } else { 0 };
    let sh_amt: u32 = log_wd as! u32;
    for r in h {
        let ro = off + r * str;
        let re = ro + w;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        h264_weight_plane_row(plane[ro..re], w, log_wd, wt, bias, bias_off, sh_amt);
    }
}

fn h264_apply_rect_wp_inplace(
    ctx: H264FrameView&,
    sh:  const H264SliceHdr&,
    wp:  H264WeightParam,
    gx:  i64,
    gy:  i64,
    bw:  i64,
    bh:  i64,
) {
    guard sh.luma_log2_denom >= 0 && sh.luma_log2_denom <= 7 && sh.chroma_log2_denom >= 0 && sh.chroma_log2_denom <= 7 else {
        return;
    }
    let y_off = (gy * 4) * ctx.y_stride + gx * 4;
    let c_off = (gy * 2) * ctx.c_stride + gx * 2;
    let one: i32 = 1;
    let ld:  i16 = (one << (sh.luma_log2_denom as! u32)) as! i16;
    let cd:  i16 = (one << (sh.chroma_log2_denom as! u32)) as! i16;
    if wp.luma_w != ld || wp.luma_o != 0 {
        h264_weight_plane_inplace(ctx.y[..], y_off, ctx.y_stride, bw * 4, bh * 4, sh.luma_log2_denom, wp.luma_w, wp.luma_o, ctx.simd_on);
    }
    if wp.cb_w != cd || wp.cb_o != 0 {
        h264_weight_plane_inplace(ctx.u[..], c_off, ctx.c_stride, bw * 2, bh * 2, sh.chroma_log2_denom, wp.cb_w, wp.cb_o, ctx.simd_on);
    }
    if wp.cr_w != cd || wp.cr_o != 0 {
        h264_weight_plane_inplace(ctx.v[..], c_off, ctx.c_stride, bw * 2, bh * 2, sh.chroma_log2_denom, wp.cr_w, wp.cr_o, ctx.simd_on);
    }
}

fn h264_apply_rect_l0_weight_inplace(
    ctx:   H264FrameView&,
    sh:    const H264SliceHdr&,
    gx:    i64,
    gy:    i64,
    bw:    i64,
    bh:    i64,
    ref_i: i8,
) {
    if !sh.has_explicit_weights { return; }
    let ri: i64 = ref_i;
    guard ri >= 0 && ri < sh.l0_weights.len else { return; }
    h264_apply_rect_wp_inplace(ctx, sh, sh.l0_weights[ri], gx, gy, bw, bh);
}

checkfree inline fn h264_b_resolve_mv(
    dpb:      const H264DpbView&,
    list:     const i32[:],
    list_len: i64,
    mv:       H264Mv,
    slot_out: i32&,
    mv_out:   H264Mv&,
) -> bool {
    let idx: i64 = mv.ref_idx;
    guard idx >= 0 && idx < list_len && idx < 16 && idx < list.len else { return false; }
    slot_out = list[idx];
    mv_out = h264_b_make_mv(mv.x, mv.y, mv.ref_idx, slot_out, dpb);
    return true;
}

checkfree inline fn h264_b_apply_uni_rect(
    ctx:   H264FrameView&,
    dpb:   const H264DpbView&,
    sh:    const H264SliceHdr&,
    gx:    i64,
    gy:    i64,
    bw:    i64,
    bh:    i64,
    slot:  i32,
    mv:    H264Mv,
    is_l1: bool,
) -> bool {
    if !h264_b_mc_slot_direct(ctx, dpb, slot, gx, gy, bw, bh, mv) { return false; }
    if sh.has_explicit_weights {
        let ri: i64 = mv.ref_idx;
        guard ri >= 0 && ri < 16 else { return false; }
        let wp = if is_l1 { sh.l1_weights[ri] } else { sh.l0_weights[ri] };
        h264_apply_rect_wp_inplace(ctx, sh, wp, gx, gy, bw, bh);
    }
    return true;
}

fn h264_b_apply_resolved_rect_slow(
    ctx:     H264FrameView&,
    dpb:     const H264DpbView&,
    pps:     const H264Pps&,
    sh:      const H264SliceHdr&,
    cur_poc: i32,
    gx:      i64,
    gy:      i64,
    bw:      i64,
    bh:      i64,
    s0:      i32,
    r0:      H264Mv,
    use0:    bool,
    s1:      i32,
    r1:      H264Mv,
    use1:    bool,
) -> bool {
    if !use0 {
        return h264_b_apply_uni_rect(ctx, dpb, sh, gx, gy, bw, bh, s1, r1, true);
    }
    if !use1 {
        return h264_b_apply_uni_rect(ctx, dpb, sh, gx, gy, bw, bh, s0, r0, false);
    }
    return h264_b_blend_bi_rect(ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, s0, r0, s1, r1);
}

checkfree inline fn h264_b_mt_mc_uni_simd(
    ctx:   H264FrameView&,
    dpb:   const H264DpbView&,
    sh:    const H264SliceHdr&,
    gx:    i64,
    gy:    i64,
    bw:    i64,
    bh:    i64,
    slot:  i32,
    mv:    H264Mv,
    is_l1: bool,
) -> bool {
    let si: i64 = slot;
    guard si >= 0 && si < dpb.num_slots && si < ctx.mt_ref_buf.len && si < ctx.mt_ref_gen.len else { return false; }
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    ktv_h264_mt_mc_yuv(
        ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
        ctx.mt_ctx_id, si, ctx.mt_ref_buf[si], ctx.mt_ref_gen[si],
        dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
        dpb.y_plane_bytes, dpb.c_plane_bytes, ctx.mb_w * 16, ctx.mb_h * 16, dpb.y_stride, dpb.c_stride,
        gx * 4, gy * 4, mv.x, mv.y, bw * 4, bh * 4,
    );
    if !sh.has_explicit_weights { return true; }
    if !is_l1 {
        h264_apply_rect_l0_weight_inplace(ctx, sh, gx, gy, bw, bh, mv.ref_idx);
        return true;
    }
    let ri: i64 = mv.ref_idx;
    guard ri >= 0 && ri < sh.l1_weights.len else { return false; }
    h264_apply_rect_wp_inplace(ctx, sh, sh.l1_weights[ri], gx, gy, bw, bh);
    return true;
}

checkfree inline fn h264_b_mt_mc_bi_simd(
    ctx:      H264FrameView&,
    dpb:      const H264DpbView&,
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    s0:       i32,
    r0:       H264Mv,
    s1:       i32,
    r1:       H264Mv,
    weighted: bool,
    wy0:      i32,
    wy1:      i32,
) -> bool {
    let s0_i: i64 = s0;
    let s1_i: i64 = s1;
    guard s0_i >= 0 && s0_i < dpb.num_slots && s1_i >= 0 && s1_i < dpb.num_slots
        && s0_i < ctx.mt_ref_buf.len && s0_i < ctx.mt_ref_gen.len
        && s1_i < ctx.mt_ref_buf.len && s1_i < ctx.mt_ref_gen.len else {
        return false;
    }
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    if weighted {
        ktv_h264_mt_mc_yuv_bipred_w(
            ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
            ctx.mt_ctx_id, s0_i, ctx.mt_ref_buf[s0_i], ctx.mt_ref_gen[s0_i],
            s1_i, ctx.mt_ref_buf[s1_i], ctx.mt_ref_gen[s1_i],
            dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
            dpb.y_plane_bytes, dpb.c_plane_bytes, ctx.mb_w * 16, ctx.mb_h * 16, dpb.y_stride, dpb.c_stride,
            gx * 4, gy * 4, r0.x, r0.y, r1.x, r1.y, bw * 4, bh * 4, 5, wy0, 0, wy1, 0,
        );
        return true;
    }
    ktv_h264_mt_mc_yuv_bipred(
        ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
        ctx.mt_ctx_id, s0_i, ctx.mt_ref_buf[s0_i], ctx.mt_ref_gen[s0_i],
        s1_i, ctx.mt_ref_buf[s1_i], ctx.mt_ref_gen[s1_i],
        dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
        dpb.y_plane_bytes, dpb.c_plane_bytes, ctx.mb_w * 16, ctx.mb_h * 16, dpb.y_stride, dpb.c_stride,
        gx * 4, gy * 4, r0.x, r0.y, r1.x, r1.y, bw * 4, bh * 4,
    );
    return true;
}

checkfree inline fn h264_b_1t_mc_uni_simd(
    ctx:   H264FrameView&,
    dpb:   const H264DpbView&,
    sh:    const H264SliceHdr&,
    gx:    i64,
    gy:    i64,
    bw:    i64,
    bh:    i64,
    slot:  i32,
    mv:    H264Mv,
    is_l1: bool,
) -> bool {
    let si: i64 = slot;
    let yb = dpb.y_plane_bytes;
    let cb = dpb.c_plane_bytes;
    guard si >= 0 && si < dpb.num_slots else { return false; }
    let yo = si * yb;
    let ye = yo + yb;
    let co = si * cb;
    let ce = co + cb;
    guard yo >= 0 && yo <= ye && ye <= dpb.pool_y.len
        && co >= 0 && co <= ce && ce <= dpb.pool_u.len && ce <= dpb.pool_v.len else {
        return false;
    }
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    ktv_h264_mc_yuv(
        ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
        dpb.pool_y[yo..ye], dpb.pool_u[co..ce], dpb.pool_v[co..ce],
        ctx.mb_w * 16, ctx.mb_h * 16, dpb.y_stride, dpb.c_stride,
        gx * 4, gy * 4, mv.x, mv.y, bw * 4, bh * 4,
    );
    if !sh.has_explicit_weights { return true; }
    if !is_l1 {
        h264_apply_rect_l0_weight_inplace(ctx, sh, gx, gy, bw, bh, mv.ref_idx);
        return true;
    }
    let ri: i64 = mv.ref_idx;
    guard ri >= 0 && ri < sh.l1_weights.len else { return false; }
    h264_apply_rect_wp_inplace(ctx, sh, sh.l1_weights[ri], gx, gy, bw, bh);
    return true;
}

checkfree inline fn h264_b_1t_mc_bi_simd(
    ctx:      H264FrameView&,
    dpb:      const H264DpbView&,
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    s0:       i32,
    r0:       H264Mv,
    s1:       i32,
    r1:       H264Mv,
    weighted: bool,
    wy0:      i32,
    wy1:      i32,
) -> bool {
    let s0_i: i64 = s0;
    let s1_i: i64 = s1;
    let yb = dpb.y_plane_bytes;
    let cb = dpb.c_plane_bytes;
    guard s0_i >= 0 && s0_i < dpb.num_slots && s1_i >= 0 && s1_i < dpb.num_slots else { return false; }
    let yo0 = s0_i * yb;
    let co0 = s0_i * cb;
    let yo1 = s1_i * yb;
    let co1 = s1_i * cb;
    let ye0 = yo0 + yb;
    let ce0 = co0 + cb;
    let ye1 = yo1 + yb;
    let ce1 = co1 + cb;
    guard yo0 >= 0 && yo0 <= ye0 && ye0 <= dpb.pool_y.len
        && yo1 >= 0 && yo1 <= ye1 && ye1 <= dpb.pool_y.len else {
        return false;
    }
    guard co0 >= 0 && co0 <= ce0 && ce0 <= dpb.pool_u.len && ce0 <= dpb.pool_v.len
        && co1 >= 0 && co1 <= ce1 && ce1 <= dpb.pool_u.len && ce1 <= dpb.pool_v.len else {
        return false;
    }
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    if weighted {
        ktv_h264_mc_yuv_bipred_w(
            ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
            dpb.pool_y[yo0..ye0], dpb.pool_u[co0..ce0], dpb.pool_v[co0..ce0],
            dpb.pool_y[yo1..ye1], dpb.pool_u[co1..ce1], dpb.pool_v[co1..ce1],
            ctx.mb_w * 16, ctx.mb_h * 16, dpb.y_stride, dpb.c_stride,
            gx * 4, gy * 4, r0.x, r0.y, r1.x, r1.y, bw * 4, bh * 4, 5, wy0, 0, wy1, 0,
        );
        return true;
    }
    ktv_h264_mc_yuv_bipred(
        ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
        dpb.pool_y[yo0..ye0], dpb.pool_u[co0..ce0], dpb.pool_v[co0..ce0],
        dpb.pool_y[yo1..ye1], dpb.pool_u[co1..ce1], dpb.pool_v[co1..ce1],
        ctx.mb_w * 16, ctx.mb_h * 16, dpb.y_stride, dpb.c_stride,
        gx * 4, gy * 4, r0.x, r0.y, r1.x, r1.y, bw * 4, bh * 4,
    );
    return true;
}

checkfree inline fn h264_b_apply_mt_simd(
    ctx:      H264FrameView&,
    dpb:      const H264DpbView&,
    sh:       const H264SliceHdr&,
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    s0:       i32,
    r0:       H264Mv,
    use0:     bool,
    s1:       i32,
    r1:       H264Mv,
    use1:     bool,
    weighted: bool,
    wy0:      i32,
    wy1:      i32,
) -> bool {
    if !use0 || !use1 {
        let s = if use0 { s0 } else { s1 };
        let r = if use0 { r0 } else { r1 };
        return h264_b_mt_mc_uni_simd(ctx, dpb, sh, gx, gy, bw, bh, s, r, !use0);
    }
    return h264_b_mt_mc_bi_simd(ctx, dpb, gx, gy, bw, bh, s0, r0, s1, r1, weighted, wy0, wy1);
}

checkfree inline fn h264_b_apply_1t_simd(
    ctx:      H264FrameView&,
    dpb:      const H264DpbView&,
    sh:       const H264SliceHdr&,
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    s0:       i32,
    r0:       H264Mv,
    use0:     bool,
    s1:       i32,
    r1:       H264Mv,
    use1:     bool,
    weighted: bool,
    wy0:      i32,
    wy1:      i32,
) -> bool {
    if !use0 || !use1 {
        let s = if use0 { s0 } else { s1 };
        let r = if use0 { r0 } else { r1 };
        return h264_b_1t_mc_uni_simd(ctx, dpb, sh, gx, gy, bw, bh, s, r, !use0);
    }
    return h264_b_1t_mc_bi_simd(ctx, dpb, gx, gy, bw, bh, s0, r0, s1, r1, weighted, wy0, wy1);
}

checkfree inline fn h264_b_apply_resolved_rect_simd(
    ctx:     H264FrameView&,
    dpb:     const H264DpbView&,
    pps:     const H264Pps&,
    sh:      const H264SliceHdr&,
    cur_poc: i32,
    gx:      i64,
    gy:      i64,
    bw:      i64,
    bh:      i64,
    s0:      i32,
    r0:      H264Mv,
    use0:    bool,
    s1:      i32,
    r1:      H264Mv,
    use1:    bool,
) -> bool {
    var wy0: i32 = 32;
    var wy1: i32 = 32;
    var weighted = false;
    if use0 && use1 && pps.weighted_bipred_idc == 2 {
        h264_b_implicit_weights_cached(ctx, dpb, cur_poc, s0, s1, wy0, wy1);
        weighted = wy0 != 32 || wy1 != 32;
    }
    if ctx.mt_ctx_id >= 0 {
        return h264_b_apply_mt_simd(ctx, dpb, sh, gx, gy, bw, bh, s0, r0, use0, s1, r1, use1, weighted, wy0, wy1);
    }
    return h264_b_apply_1t_simd(ctx, dpb, sh, gx, gy, bw, bh, s0, r0, use0, s1, r1, use1, weighted, wy0, wy1);
}

checkfree inline fn h264_b_mt_ensure_pair_rows(
    ctx:  H264FrameView&,
    dpb:  const H264DpbView&,
    gy:   i64,
    bh:   i64,
    s0:   i32,
    r0:   H264Mv,
    use0: bool,
    s1:   i32,
    r1:   H264Mv,
    use1: bool,
) -> bool {
    if ctx.mt_ctx_id < 0 { return true; }
    if use0 && !h264_mt_ensure_ref_rows(ctx, dpb, s0, gy, bh, r0.y) { return false; }
    return !use1 || h264_mt_ensure_ref_rows(ctx, dpb, s1, gy, bh, r1.y);
}

checkfree fn h264_b_mt_pull_pair_rows(
    ctx:  H264FrameView&,
    dpb:  const H264DpbView&,
    gy:   i64,
    bh:   i64,
    s0:   i32,
    r0:   H264Mv,
    use0: bool,
    s1:   i32,
    r1:   H264Mv,
    use1: bool,
) -> bool {
    if ctx.mt_ctx_id < 0 { return true; }
    if use0 && !h264_mt_ensure_ref_rows_pull(ctx, dpb, s0, gy, bh, r0.y) { return false; }
    return !use1 || h264_mt_ensure_ref_rows_pull(ctx, dpb, s1, gy, bh, r1.y);
}

checkfree inline fn h264_b_apply_resolved_rect(
    ctx:     H264FrameView&,
    dpb:     H264DpbView&,
    pps:     const H264Pps&,
    sh:      const H264SliceHdr&,
    cur_poc: i32,
    gx:      i64,
    gy:      i64,
    bw:      i64,
    bh:      i64,
    s0:      i32,
    r0:      H264Mv,
    use0:    bool,
    s1:      i32,
    r1:      H264Mv,
    use1:    bool,
) -> bool {
    if !use0 && !use1 { return false; }
    if !h264_b_mt_ensure_pair_rows(ctx, dpb, gy, bh, s0, r0, use0, s1, r1, use1) { return false; }
    if (!sh.has_explicit_weights || !use0 || !use1) && ctx.simd_on {
        return h264_b_apply_resolved_rect_simd(ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, s0, r0, use0, s1, r1, use1);
    }
    if !h264_b_mt_pull_pair_rows(ctx, dpb, gy, bh, s0, r0, use0, s1, r1, use1) { return false; }
    return h264_b_apply_resolved_rect_slow(
        ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, s0, r0, use0, s1, r1, use1,
    );
}

fn h264_apply_mv_pair_rect(
    ctx:       H264FrameView&,
    dpb:       H264DpbView&,
    pps:       const H264Pps&,
    sh:        const H264SliceHdr&,
    cur_poc:   i32,
    gx:        i64,
    gy:        i64,
    bw:        i64,
    bh:        i64,
    mv0:       H264Mv,
    use0:      bool,
    mv1:       H264Mv,
    use1:      bool,
    mv_l1:     H264Mv[:],
    record_l1: bool,
) -> bool {
    guard gx >= 0 && gy >= 0 && gx + bw <= ctx.mb_w * 4 && gy + bh <= ctx.mb_h * 4 else { return false; }
    var r0: H264Mv = H264Mv {};
    var r1: H264Mv = H264Mv {};
    var s0: i32    = -1;
    var s1: i32    = -1;
    if use0 && !h264_b_resolve_mv(dpb, dpb.l0_list[..], dpb.l0_len, mv0, s0, r0) { return false; }
    if use1 && !h264_b_resolve_mv(dpb, dpb.l1_list[..], dpb.l1_len, mv1, s1, r1) { return false; }
    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, gx, gy, bw, bh, r0);
    if record_l1 { h264_b_store_mv_rect(mv_l1, ctx.mb_w, gx, gy, bw, bh, r1); }
    return h264_b_apply_resolved_rect(ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, s0, r0, use0, s1, r1, use1);
}

checkfree inline fn h264_b_pack_mc_part(
    gx:   i64,
    gy:   i64,
    bw:   i64,
    bh:   i64,
    use0: bool,
    use1: bool,
    s0:   i32,
    s1:   i32,
    r0:   H264Mv,
    r1:   H264Mv,
    pack: i32[:],
    off:  i64,
) {
    guard off >= 0 && off + 5 <= pack.len else { return; }
    let u0_b: u32 = if use0 { 1 << 8 } else { 0 };
    let u1_b: u32 = if use1 { 1 << 9 } else { 0 };
    let s0_u: u32 = if use0 { (s0 & 0xFF) as! u32 } else { 0 };
    let s1_u: u32 = if use1 { (s1 & 0xFF) as! u32 } else { 0 };
    let meta = (bw as! u32) | ((bh as! u32) << 4) | u0_b | u1_b | (s0_u << 16) | (s1_u << 24);
    let m0x: u32 = r0.x as! u32;
    let m0y: u32 = r0.y as! u32;
    let m1x: u32 = r1.x as! u32;
    let m1y: u32 = r1.y as! u32;
    pack[off + 0] = gx as! i32;
    pack[off + 1] = gy as! i32;
    pack[off + 2] = meta as! i32;
    pack[off + 3] = ((m0x & 0xFFFF) | (m0y << 16)) as! i32;
    pack[off + 4] = ((m1x & 0xFFFF) | (m1y << 16)) as! i32;
}

checkfree inline fn h264_b_prepare_batch_part(
    ctx:            H264FrameView&,
    dpb:            const H264DpbView&,
    pps:            const H264Pps&,
    cur_poc:        i32,
    pt:             const H264McPart&,
    mv_l1:          H264Mv[:],
    record_l1:      bool,
    s0_out:         i32&,
    r0_out:         H264Mv&,
    s1_out:         i32&,
    r1_out:         H264Mv&,
    pack:           i32[:],
    off:            i64,
    all_unweighted: bool&,
) -> bool {
    guard pt.gx >= 0 && pt.gy >= 0 && pt.gx + pt.bw <= ctx.mb_w * 4 && pt.gy + pt.bh <= ctx.mb_h * 4 else {
        return false;
    }
    var r0 = H264Mv {};
    var r1 = H264Mv {};
    var s0: i32 = -1;
    var s1: i32 = -1;
    if pt.use0 && !h264_b_resolve_mv(dpb, dpb.l0_list[..], dpb.l0_len, pt.mv0, s0, r0) { return false; }
    if pt.use1 && !h264_b_resolve_mv(dpb, dpb.l1_list[..], dpb.l1_len, pt.mv1, s1, r1) { return false; }
    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, pt.gx, pt.gy, pt.bw, pt.bh, r0);
    if record_l1 { h264_b_store_mv_rect(mv_l1, ctx.mb_w, pt.gx, pt.gy, pt.bw, pt.bh, r1); }
    if all_unweighted && pt.use0 && pt.use1 && pps.weighted_bipred_idc == 2 {
        var wy0: i32 = 32;
        var wy1: i32 = 32;
        h264_b_implicit_weights_cached(ctx, dpb, cur_poc, s0, s1, wy0, wy1);
        if !(wy0 == 32 && wy1 == 32) { all_unweighted = false; }
    }
    s0_out = s0;
    r0_out = r0;
    s1_out = s1;
    r1_out = r1;
    h264_b_pack_mc_part(pt.gx, pt.gy, pt.bw, pt.bh, pt.use0, pt.use1, s0, s1, r0, r1, pack, off);
    return true;
}

checkfree inline fn h264_b_batch_wait_rows(
    ctx:     H264FrameView&,
    dpb:     const H264DpbView&,
    parts:   const H264McPart[:],
    s0s:     const i32[:],
    s1s:     const i32[:],
    r0s:     const H264Mv[:],
    r1s:     const H264Mv[:],
    n_parts: i64,
) -> bool {
    guard n_parts <= parts.len && n_parts <= s0s.len && n_parts <= s1s.len
        && n_parts <= r0s.len && n_parts <= r1s.len else {
        return false;
    }
    for p in n_parts {
        let pt .= parts[p];
        if pt.use0 && !h264_mt_ensure_ref_rows(ctx, dpb, s0s[p], pt.gy, pt.bh, r0s[p].y) { return false; }
        if pt.use1 && !h264_mt_ensure_ref_rows(ctx, dpb, s1s[p], pt.gy, pt.bh, r1s[p].y) { return false; }
    }
    return true;
}

checkfree inline fn h264_b_batch_dispatch_unweighted(
    ctx:     H264FrameView&,
    dpb:     const H264DpbView&,
    pack:    const i32[:],
    n_parts: i64,
) {
    if ctx.mt_ctx_id >= 0 {
        ktv_h264_mt_mc_yuv_batch(
            ctx.y[..], ctx.u[..], ctx.v[..], ctx.y_stride, ctx.c_stride,
            ctx.mt_ctx_id, ctx.mt_ref_buf[..], ctx.mt_ref_gen[..],
            dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
            dpb.y_plane_bytes, dpb.c_plane_bytes, ctx.mb_w * 16, ctx.mb_h * 16,
            dpb.y_stride, dpb.c_stride, pack, n_parts,
        );
        return;
    }
    ktv_h264_mc_yuv_batch(
        ctx.y[..], ctx.u[..], ctx.v[..], ctx.y_stride, ctx.c_stride,
        dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
        dpb.y_plane_bytes, dpb.c_plane_bytes, ctx.mb_w * 16, ctx.mb_h * 16,
        dpb.y_stride, dpb.c_stride, pack, n_parts,
    );
}

checkfree inline fn h264_b_batch_dispatch_weighted(
    ctx:     H264FrameView&,
    dpb:     const H264DpbView&,
    pack:    const i32[:],
    n_parts: i64,
    weights: const i32[:],
) {
    if ctx.mt_ctx_id >= 0 {
        ktv_h264_mt_mc_yuv_batch_w(
            ctx.y[..], ctx.u[..], ctx.v[..], ctx.y_stride, ctx.c_stride,
            ctx.mt_ctx_id, ctx.mt_ref_buf[..], ctx.mt_ref_gen[..],
            dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
            dpb.y_plane_bytes, dpb.c_plane_bytes, ctx.mb_w * 16, ctx.mb_h * 16,
            dpb.y_stride, dpb.c_stride, pack, n_parts, 5, weights,
        );
        return;
    }
    ktv_h264_mc_yuv_batch_w(
        ctx.y[..], ctx.u[..], ctx.v[..], ctx.y_stride, ctx.c_stride,
        dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
        dpb.y_plane_bytes, dpb.c_plane_bytes, ctx.mb_w * 16, ctx.mb_h * 16,
        dpb.y_stride, dpb.c_stride, pack, n_parts, 5, weights,
    );
}

checkfree inline fn h264_b_batch_record_impl_w(
    ctx:            H264FrameView&,
    dpb:            const H264DpbView&,
    cur_poc:        i32,
    s0:             i32,
    s1:             i32,
    all_unweighted: bool&,
    weights:        i32[:],
    p:              i64,
) {
    var wy0: i32 = 32;
    var wy1: i32 = 32;
    h264_b_implicit_weights_cached(ctx, dpb, cur_poc, s0, s1, wy0, wy1);
    if (wy0 != 32 || wy1 != 32) && p >= 0 && p < weights.len {
        all_unweighted = false;
        weights[p] = (((wy0 as! u32) & 0xFFFF) | ((wy1 as! u32) << 16)) as! i32;
    }
}

checkfree inline fn h264_b_batch_prepare_simd_part(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    cur_poc:        i32,
    pt:             const H264McPart&,
    mv_l1:          H264Mv[:],
    record_l1:      bool,
    impl_w:         bool,
    all_unweighted: bool&,
    weights:        i32[:],
    p:              i64,
) -> bool {
    guard (pt.use0 || pt.use1) && pt.gx >= 0 && pt.gy >= 0
        && pt.gx + pt.bw <= ctx.mb_w * 4 && pt.gy + pt.bh <= ctx.mb_h * 4 && p >= 0 && p < weights.len else {
        return false;
    }
    var r0 = H264Mv {};
    var r1 = H264Mv {};
    var s0: i32 = -1;
    var s1: i32 = -1;
    if pt.use0 && !h264_b_resolve_mv(dpb, dpb.l0_list[..], dpb.l0_len, pt.mv0, s0, r0) { return false; }
    if pt.use1 && !h264_b_resolve_mv(dpb, dpb.l1_list[..], dpb.l1_len, pt.mv1, s1, r1) { return false; }
    if !h264_b_mt_ensure_pair_rows(ctx, dpb, pt.gy, pt.bh, s0, r0, pt.use0, s1, r1, pt.use1) { return false; }
    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, pt.gx, pt.gy, pt.bw, pt.bh, r0);
    if record_l1 { h264_b_store_mv_rect(mv_l1, ctx.mb_w, pt.gx, pt.gy, pt.bw, pt.bh, r1); }
    if impl_w && pt.use0 && pt.use1 {
        h264_b_batch_record_impl_w(ctx, dpb, cur_poc, s0, s1, all_unweighted, weights, p);
    }
    h264_b_pack_mc_part(pt.gx, pt.gy, pt.bw, pt.bh, pt.use0, pt.use1, s0, s1, r0, r1, ctx.b_batch_pack[..], p * 5);
    return true;
}

checkfree fn h264_apply_mv_batch_slow(
    ctx:       H264FrameView&,
    dpb:       H264DpbView&,
    pps:       const H264Pps&,
    sh:        const H264SliceHdr&,
    cur_poc:   i32,
    parts:     const H264McPart[:],
    n_parts:   i64,
    mv_l1:     H264Mv[:],
    record_l1: bool,
) -> bool {
    guard n_parts >= 1 && n_parts <= 16 && n_parts <= parts.len else { return false; }
    var pack: i32[80]    = [0; 80];
    var s0s:  i32[16]    = [-1; 16];
    var s1s:  i32[16]    = [-1; 16];
    var r0s:  H264Mv[16] = [H264Mv {}; 16];
    var r1s:  H264Mv[16] = [H264Mv {}; 16];
    var all_unweighted = !sh.has_explicit_weights && ctx.simd_on;
    for p in n_parts {
        var s0: i32 = -1;
        var s1: i32 = -1;
        var r0 = H264Mv {};
        var r1 = H264Mv {};
        if !h264_b_prepare_batch_part(
            ctx, dpb, pps, cur_poc, parts[p], mv_l1, record_l1,
            s0, r0, s1, r1, pack[..], p * 5, all_unweighted,
        ) {
            return false;
        }
        s0s[p] = s0;
        s1s[p] = s1;
        r0s[p] = r0;
        r1s[p] = r1;
    }
    if all_unweighted {
        if ctx.mt_ctx_id >= 0 && !h264_b_batch_wait_rows(ctx, dpb, parts, s0s[..], s1s[..], r0s[..], r1s[..], n_parts) {
            return false;
        }
        h264_b_batch_dispatch_unweighted(ctx, dpb, pack[..], n_parts);
        return true;
    }
    for p in n_parts {
        let pt .= parts[p];
        if !h264_b_apply_resolved_rect(
            ctx, dpb, pps, sh, cur_poc, pt.gx, pt.gy, pt.bw, pt.bh,
            s0s[p], r0s[p], pt.use0, s1s[p], r1s[p], pt.use1,
        ) {
            return false;
        }
    }
    return true;
}

checkfree inline fn h264_b_batch_apply_l0_weights(
    ctx:     H264FrameView&,
    sh:      const H264SliceHdr&,
    parts:   const H264McPart[:],
    n_parts: i64,
) {
    if !sh.has_explicit_weights || n_parts > parts.len { return; }
    for p in n_parts {
        let pt .= parts[p];
        if pt.use0 { h264_apply_rect_l0_weight_inplace(ctx, sh, pt.gx, pt.gy, pt.bw, pt.bh, pt.mv0.ref_idx); }
    }
}

checkfree fn h264_apply_mv_batch(
    ctx:       H264FrameView&,
    dpb:       H264DpbView&,
    pps:       const H264Pps&,
    sh:        const H264SliceHdr&,
    cur_poc:   i32,
    parts:     const H264McPart[:],
    n_parts:   i64,
    mv_l1:     H264Mv[:],
    record_l1: bool,
) -> bool {
    guard n_parts >= 1 && n_parts <= 16 && n_parts <= parts.len else { return false; }
    if !ctx.simd_on || (sh.has_explicit_weights && sh.slice_type == H264_SLICE_B) {
        return h264_apply_mv_batch_slow(ctx, dpb, pps, sh, cur_poc, parts, n_parts, mv_l1, record_l1);
    }
    let impl_w = sh.slice_type == H264_SLICE_B && pps.weighted_bipred_idc == 2;
    var all_unweighted = true;
    var weights: i32[16] = [0x00200020; 16];
    for p in n_parts {
        if !h264_b_batch_prepare_simd_part(
            ctx, dpb, cur_poc, parts[p], mv_l1, record_l1, impl_w, all_unweighted, weights[..], p,
        ) {
            return false;
        }
    }
    if !all_unweighted {
        h264_b_batch_dispatch_weighted(ctx, dpb, ctx.b_batch_pack[..], n_parts, weights[..]);
        return true;
    }
    h264_b_batch_dispatch_unweighted(ctx, dpb, ctx.b_batch_pack[..], n_parts);
    h264_b_batch_apply_l0_weights(ctx, sh, parts, n_parts);
    return true;
}

fn h264_apply_mb_l0_weight_inplace(ctx: H264FrameView&, sh: const H264SliceHdr&, mb_x: i64, mb_y: i64) {
    h264_apply_rect_l0_weight_inplace(ctx, sh, mb_x * 4, mb_y * 4, 4, 4, 0);
}

checkfree inline fn h264_b_nb_mb_avail(
    ctx:       const H264FrameView&,
    mb_x:      i64,
    mb_y:      i64,
    cur_slice: i32,
) -> bool {
    if mb_x < 0 || mb_x >= ctx.mb_w || mb_y < 0 || mb_y >= ctx.mb_h { return false; }
    let nb_idx = mb_y * ctx.mb_w + mb_x;
    guard nb_idx >= 0 && nb_idx < ctx.mb_slice_id.len else { return false; }
    return ctx.mb_slice_id[nb_idx] == cur_slice;
}

checkfree inline fn h264_b_read_mv_nb_out(
    ctx:       const H264FrameView&,
    list_grid: const H264Mv[:],
    nx:        i64,
    ny:        i64,
    cur_mb_x:  i64,
    cur_mb_y:  i64,
    cur_z:     i64,
    cur_slice: i32,
    out_mv:    H264Mv&,
) -> bool {
    let mb_x = if nx < 0 { -1 } else { nx >> 2 };
    let mb_y = if ny < 0 { -1 } else { ny >> 2 };
    if mb_x == cur_mb_x && mb_y == cur_mb_y {
        if h264_zorder_4x4(nx & 3, ny & 3) >= cur_z {
            out_mv = H264Mv {};
            return false;
        }
    } else if !h264_b_nb_mb_avail(ctx, mb_x, mb_y, cur_slice) {
        out_mv = H264Mv {};
        return false;
    }
    let idx = ny * (ctx.mb_w * 4) + nx;
    guard idx >= 0 && idx < list_grid.len else {
        out_mv = H264Mv {};
        return false;
    }
    out_mv = list_grid[idx];
    return true;
}

checkfree inline fn h264_b_predict_mv_xy(
    ctx:       const H264FrameView&,
    list_grid: const H264Mv[:],
    gx:        i64,
    gy:        i64,
    bw:        i64,
    cur_ref:   i8,
    part_tag:  i32,
    slice_id:  i32,
    out_x:     i16&,
    out_y:     i16&,
) {
    let cur_mb_x = gx >> 2;
    let cur_mb_y = gy >> 2;
    let cur_z = h264_zorder_4x4(gx & 3, gy & 3);

    var mva = H264Mv {};
    var mvb = H264Mv {};
    var mvc = H264Mv {};
    let av_a = h264_b_read_mv_nb_out(ctx, list_grid, gx - 1, gy, cur_mb_x, cur_mb_y, cur_z, slice_id, mva);
    let av_b = h264_b_read_mv_nb_out(ctx, list_grid, gx, gy - 1, cur_mb_x, cur_mb_y, cur_z, slice_id, mvb);
    var av_c = h264_b_read_mv_nb_out(ctx, list_grid, gx + bw, gy - 1, cur_mb_x, cur_mb_y, cur_z, slice_id, mvc);
    if !av_c {
        av_c = h264_b_read_mv_nb_out(ctx, list_grid, gx - 1, gy - 1, cur_mb_x, cur_mb_y, cur_z, slice_id, mvc);
    }
    h264_mvp_finish_xy(part_tag, cur_ref, mva, av_a, mvb, av_b, mvc, av_c, out_x, out_y);
}

checkfree inline fn h264_b_min_pos_ref(a: i8, b: i8) -> i8 {
    if a >= 0 && b >= 0 { return if a < b { a } else { b }; }
    return if a >= 0 { a } else { b };
}

checkfree inline fn h264_b_read_grid_at(list_grid: const H264Mv[:], s4: i64, gx: i64, gy: i64) -> H264Mv {
    let idx = gy * s4 + gx;
    guard idx >= 0 && idx < list_grid.len else { return H264Mv {}; }
    return list_grid[idx];
}

checkfree inline fn h264_b_spatial_list_info(
    list_grid: const H264Mv[:],
    s4:        i64,
    gx:        i64,
    gy:        i64,
    av_a:      bool,
    av_b:      bool,
    av_c:      bool,
    av_d:      bool,
    cx:        i64,
    mvp_x:     i16&,
    mvp_y:     i16&,
) -> i8 {
    let ma = if av_a { h264_b_read_grid_at(list_grid, s4, gx - 1, gy) } else { H264Mv {} };
    let mb = if av_b { h264_b_read_grid_at(list_grid, s4, gx, gy - 1) } else { H264Mv {} };
    let mc_ref = if av_c { h264_b_read_grid_at(list_grid, s4, cx, gy - 1) } else { H264Mv {} };
    let ra: i8 = if av_a { ma.ref_idx } else { -1 };
    let rb: i8 = if av_b { mb.ref_idx } else { -1 };
    let rc: i8 = if av_c { mc_ref.ref_idx } else { -1 };
    let r = h264_b_min_pos_ref(ra, h264_b_min_pos_ref(rb, rc));
    if r < 0 {
        mvp_x = 0;
        mvp_y = 0;
        return r;
    }
    var mc = mc_ref;
    var has_c = av_c;
    if !has_c && av_d {
        mc = h264_b_read_grid_at(list_grid, s4, gx - 1, gy - 1);
        has_c = true;
    }
    h264_mvp_finish_xy(H264_PART_OTHER, r, ma, av_a, mb, av_b, mc, has_c, mvp_x, mvp_y);
    return r;
}

checkfree inline fn h264_b_direct_zero_base() -> H264BDirectBase {
    return H264BDirectBase {
        r0:          0,
        r1:          0,
        mv0:         H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 },
        mv1:         H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 },
        direct_zero: true,
    };
}

checkfree inline fn h264_b_spatial_list_pred(
    ma:     H264Mv,
    av_a:   bool,
    mb:     H264Mv,
    av_b:   bool,
    mc:     H264Mv,
    av_c:   bool,
    md:     H264Mv,
    av_d:   bool,
    mx_out: i16&,
    my_out: i16&,
) -> i8 {
    let ra: i8 = if av_a { ma.ref_idx } else { -1 };
    let rb: i8 = if av_b { mb.ref_idx } else { -1 };
    let rc: i8 = if av_c { mc.ref_idx } else { -1 };
    let r = h264_b_min_pos_ref(ra, h264_b_min_pos_ref(rb, rc));
    mx_out = 0;
    my_out = 0;
    if r < 0 { return r; }
    let use_c = av_c || av_d;
    let m_c = if av_c { mc } else { md };
    h264_mvp_finish_xy(H264_PART_OTHER, r, ma, av_a, mb, av_b, m_c, use_c, mx_out, my_out);
    return r;
}

checkfree inline fn h264_b_spatial_direct_interior(
    ctx:      const H264FrameView&,
    mv_l0:    const H264Mv[:],
    mv_l1:    const H264Mv[:],
    mb_x:     i64,
    mb_y:     i64,
    s4:       i64,
    n4:       i64,
    slice_id: i32,
    hit:      bool&,
) -> H264BDirectBase {
    hit = false;
    let mb_w = ctx.mb_w;
    let pa = mb_y * mb_w + (mb_x - 1);
    let pb = (mb_y - 1) * mb_w + mb_x;
    let ptr = pb + 1;
    guard pa >= 0 && pa < ctx.mb_slice_id.len && pb >= 0 && pb < ctx.mb_slice_id.len
        && ptr >= 0 && ptr < ctx.mb_slice_id.len
        && ctx.mb_slice_id[pa] == slice_id && ctx.mb_slice_id[pb] == slice_id && ctx.mb_slice_id[ptr] == slice_id else {
        return h264_b_direct_zero_base();
    }
    let base = (mb_y * 4) * s4 + mb_x * 4;
    let ia = base - 1;
    let ib = base - s4;
    let ic = ib + 4;
    guard ia >= 0 && ib >= 0 && ic >= 0 && ia < n4 && ib < n4 && ic < n4 else { return h264_b_direct_zero_base(); }
    hit = true;
    var mx0: i16 = 0;
    var my0: i16 = 0;
    var mx1: i16 = 0;
    var my1: i16 = 0;
    let r0 = h264_b_spatial_list_pred(mv_l0[ia], true, mv_l0[ib], true, mv_l0[ic], true, mv_l0[ic], false, mx0, my0);
    let r1 = h264_b_spatial_list_pred(mv_l1[ia], true, mv_l1[ib], true, mv_l1[ic], true, mv_l1[ic], false, mx1, my1);
    if r0 < 0 && r1 < 0 { return h264_b_direct_zero_base(); }
    return H264BDirectBase {
        r0:          r0, r1: r1,
        mv0:         H264Mv { x: mx0, y: my0, ref_idx: r0, ref_id: -1 },
        mv1:         H264Mv { x: mx1, y: my1, ref_idx: r1, ref_id: -1 },
        direct_zero: false,
    };
}

checkfree inline fn h264_b_mv_opt(grid: const H264Mv[:], av: bool, idx: i64) -> H264Mv {
    return if av && idx >= 0 && idx < grid.len { grid[idx] } else { H264Mv {} };
}

checkfree fn h264_b_spatial_direct_border(
    ctx:      const H264FrameView&,
    mv_l0:    const H264Mv[:],
    mv_l1:    const H264Mv[:],
    mb_x:     i64,
    mb_y:     i64,
    s4:       i64,
    slice_id: i32,
) -> H264BDirectBase {
    let mb_w = ctx.mb_w;
    let av_a = h264_b_nb_mb_avail(ctx, mb_x - 1, mb_y, slice_id);
    let av_b = h264_b_nb_mb_avail(ctx, mb_x, mb_y - 1, slice_id);
    let av_tr = h264_b_nb_mb_avail(ctx, mb_x + 1, mb_y - 1, slice_id);
    let av_d = h264_b_nb_mb_avail(ctx, mb_x - 1, mb_y - 1, slice_id);
    let av_c = av_tr || av_d;
    let base = (mb_y * 4) * s4 + mb_x * 4;
    let ia = base - 1;
    let ib = base - s4;
    let ic = if av_tr { base - s4 + 4 } else { base - s4 - 1 };
    let id = base - s4 - 1;
    var mx0: i16 = 0;
    var my0: i16 = 0;
    var mx1: i16 = 0;
    var my1: i16 = 0;
    let r0 = h264_b_spatial_list_pred(
        h264_b_mv_opt(mv_l0, av_a, ia), av_a, h264_b_mv_opt(mv_l0, av_b, ib), av_b,
        h264_b_mv_opt(mv_l0, av_c, ic), av_c, h264_b_mv_opt(mv_l0, av_d, id), av_d, mx0, my0,
    );
    let r1 = h264_b_spatial_list_pred(
        h264_b_mv_opt(mv_l1, av_a, ia), av_a, h264_b_mv_opt(mv_l1, av_b, ib), av_b,
        h264_b_mv_opt(mv_l1, av_c, ic), av_c, h264_b_mv_opt(mv_l1, av_d, id), av_d, mx1, my1,
    );
    if r0 < 0 && r1 < 0 { return h264_b_direct_zero_base(); }
    return H264BDirectBase {
        r0:          r0, r1: r1,
        mv0:         H264Mv { x: mx0, y: my0, ref_idx: r0, ref_id: -1 },
        mv1:         H264Mv { x: mx1, y: my1, ref_idx: r1, ref_id: -1 },
        direct_zero: false,
    };
}

checkfree fn h264_b_spatial_direct_base(
    ctx:      const H264FrameView&,
    mv_l0:    const H264Mv[:],
    mv_l1:    const H264Mv[:],
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
) -> H264BDirectBase {
    let mb_w = ctx.mb_w;
    let mb_h = ctx.mb_h;
    let s4 = mb_w * 4;
    let n4 = s4 * (mb_h * 4);
    guard mb_x >= 0 && mb_y >= 0 && mb_x < mb_w && mb_y < mb_h && n4 > 0
        && mv_l0.len >= n4 && mv_l1.len >= n4 && ctx.mb_slice_id.len >= mb_w * mb_h else {
        return h264_b_direct_zero_base();
    }
    if mb_x > 0 && mb_x + 1 < mb_w && mb_y > 0 {
        var hit = false;
        let res = h264_b_spatial_direct_interior(ctx, mv_l0, mv_l1, mb_x, mb_y, s4, n4, slice_id, hit);
        if hit { return res; }
    }
    return h264_b_spatial_direct_border(ctx, mv_l0, mv_l1, mb_x, mb_y, s4, slice_id);
}

checkfree inline fn h264_b_col_is_zero(dpb: const H264DpbView&, col_gx: i64, col_gy: i64) -> bool {
    if dpb.l1_len <= 0 || dpb.l1_list.len < 1 { return false; }
    let col_slot = dpb.l1_list[0];
    let cs: i64 = col_slot;
    if cs < 0 || cs >= 17 || cs >= dpb.slots.len { return false; }
    if dpb.slots[cs].is_long { return false; }
    let cm = h264_dpb_col_mv_at_view(dpb, col_slot, col_gx, col_gy);
    if cm.ref_idx != 0 { return false; }
    return cm.x >= -1 && cm.x <= 1 && cm.y >= -1 && cm.y <= 1;
}

checkfree inline fn h264_b_temporal_find_l0(dpb: const H264DpbView&, uid: i32) -> i8 {
    let l0_len = dpb.l0_len;
    guard l0_len >= 0 && l0_len <= 17 && l0_len <= dpb.l0_list.len else { return 0; }
    for k in l0_len {
        let s: i64 = dpb.l0_list[k];
        if s >= 0 && s < 17 && s < dpb.slots.len {
            if dpb.slots[s].uid == uid { return k as! i8; }
        }
    }
    return 0;
}

checkfree inline fn h264_b_temporal_block_out(
    dpb:     const H264DpbView&,
    cur_poc: i32,
    col_gx:  i64,
    col_gy:  i64,
    m0_out:  H264Mv&,
    m1_out:  H264Mv&,
) {
    let col_slot = if dpb.l1_len > 0 && dpb.l1_list.len >= 1 { dpb.l1_list[0] } else { -1 };
    let cm = h264_dpb_col_mv_at_view(dpb, col_slot, col_gx, col_gy);
    let col_s: i64 = col_slot;
    if col_s < 0 || col_s >= dpb.num_slots || col_s >= 17 || col_s >= dpb.slots.len || cm.ref_uid < 0 {
        m0_out = H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
        m1_out = H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
        return;
    }
    let r0 = h264_b_temporal_find_l0(dpb, cm.ref_uid);
    let r0_i: i64 = r0;
    let r0_slot = if r0_i >= 0 && r0_i < 17 && r0_i < dpb.l0_list.len { dpb.l0_list[r0_i] } else { -1 };
    let r0_s: i64 = r0_slot;
    let col_sl .= dpb.slots[col_s];
    let poc_col = col_sl.poc;
    let poc_0 = if r0_s >= 0 && r0_s < 17 && r0_s < dpb.slots.len { dpb.slots[r0_s].poc } else { cm.ref_poc };
    var ok = false;
    let ds = if col_sl.is_long || poc_col == poc_0 { 0 } else { h264_b_dist_scale(cur_poc, poc_0, poc_col, ok) };
    if !ok {
        m0_out = H264Mv { x: cm.x, y: cm.y, ref_idx: r0, ref_id: -1 };
        m1_out = H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
        return;
    }
    let m0x = ((ds * cm.x + 128) >> 8) as! i16;
    let m0y = ((ds * cm.y + 128) >> 8) as! i16;
    m0_out = H264Mv { x: m0x, y: m0y, ref_idx: r0, ref_id: -1 };
    m1_out = H264Mv { x: m0x - cm.x, y: m0y - cm.y, ref_idx: 0, ref_id: -1 };
}

checkfree inline fn h264_b_col_is_zero_ctx(
    ctx:    const H264FrameView&,
    dpb:    const H264DpbView&,
    col_gx: i64,
    col_gy: i64,
) -> bool {
    if !ctx.mt_col_zero_active { return h264_b_col_is_zero(dpb, col_gx, col_gy); }
    guard dpb.l1_len > 0 && dpb.l1_list.len >= 1 else { return false; }
    let cs: i64 = dpb.l1_list[0];
    let mb_idx = (col_gy >> 2) * ctx.mb_w + (col_gx >> 2);
    guard cs >= 0 && cs < 17 && cs < dpb.slots.len && !dpb.slots[cs].is_long
        && mb_idx >= 0 && mb_idx < ctx.mt_col_zero.len else {
        return false;
    }
    let bit = ((col_gx & 1) | ((col_gy & 1) << 1)) as! u32;
    return ((ctx.mt_col_zero[mb_idx] >> bit) & 1) != 0;
}

checkfree fn h264_b_direct_block(
    ctx:     H264FrameView&,
    dpb:     H264DpbView&,
    pps:     const H264Pps&,
    sh:      const H264SliceHdr&,
    cur_poc: i32,
    sbase:   const H264BDirectBase&,
    gx:      i64,
    gy:      i64,
    col_gx:  i64,
    col_gy:  i64,
    bw:      i64,
    bh:      i64,
    mv_l1:   H264Mv[:],
) -> bool {
    if !sh.direct_spatial_mv_pred {
        var m0 = H264Mv {};
        var m1 = H264Mv {};
        h264_b_temporal_block_out(dpb, cur_poc, col_gx, col_gy, m0, m1);
        return h264_apply_mv_pair_rect(ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, m0, true, m1, true, mv_l1, true);
    }
    var m0 = sbase.mv0;
    var m1 = sbase.mv1;
    if !sbase.direct_zero && (sbase.r0 == 0 || sbase.r1 == 0) && h264_b_col_is_zero_ctx(ctx, dpb, col_gx, col_gy) {
        if sbase.r0 == 0 {
            m0.x = 0;
            m0.y = 0;
        }
        if sbase.r1 == 0 {
            m1.x = 0;
            m1.y = 0;
        }
    }
    return h264_apply_mv_pair_rect(ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, m0, sbase.r0 >= 0, m1, sbase.r1 >= 0, mv_l1, true);
}

fn h264_b_direct_sub8x8(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    sbase:          const H264BDirectBase&,
    mb_x:           i64,
    mb_y:           i64,
    sb:             i64,
    direct_8x8_inf: bool,
    mv_l1:          H264Mv[:],
) -> bool {
    let x8 = sb & 1;
    let y8 = sb >> 1;
    let sb_gx = mb_x * 4 + x8 * 2;
    let sb_gy = mb_y * 4 + y8 * 2;
    if direct_8x8_inf {
        let col_gx = mb_x * 4 + x8 * 3;
        let col_gy = mb_y * 4 + y8 * 3;
        return h264_b_direct_block(ctx, dpb, pps, sh, cur_poc, sbase, sb_gx, sb_gy, col_gx, col_gy, 2, 2, mv_l1);
    }
    for sp in 4 {
        let gx = sb_gx + (sp & 1);
        let gy = sb_gy + (sp >> 1);
        if !h264_b_direct_block(ctx, dpb, pps, sh, cur_poc, sbase, gx, gy, gx, gy, 1, 1, mv_l1) {
            return false;
        }
    }
    return true;
}

inline fn h264_b_spatial_needs_col_check(sbase: const H264BDirectBase&) -> bool {
    if sbase.direct_zero || (sbase.r0 != 0 && sbase.r1 != 0) { return false; }
    let z0 = sbase.r0 != 0 || (sbase.mv0.x == 0 && sbase.mv0.y == 0);
    let z1 = sbase.r1 != 0 || (sbase.mv1.x == 0 && sbase.mv1.y == 0);
    return !(z0 && z1);
}

checkfree inline fn h264_b_col_is_zero_in_slot(dpb: const H264DpbView&, col_slot: i32, col_gx: i64, col_gy: i64) -> bool {
    let cm = h264_dpb_col_mv_at_view(dpb, col_slot, col_gx, col_gy);
    return cm.ref_idx == 0 && cm.x >= -1 && cm.x <= 1 && cm.y >= -1 && cm.y <= 1;
}

inline fn h264_b_spatial_direct_uniform_out(
    dpb:            const H264DpbView&,
    sbase:          const H264BDirectBase&,
    mb_x:           i64,
    mb_y:           i64,
    direct_8x8_inf: bool,
    m0_out:         H264Mv&,
    m1_out:         H264Mv&,
) -> bool {
    m0_out = sbase.mv0;
    m1_out = sbase.mv1;
    if !h264_b_spatial_needs_col_check(sbase) { return true; }
    if !direct_8x8_inf { return false; }
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    if dpb.l1_len <= 0 || dpb.l1_list.len < 1 { return true; }
    let col_slot = dpb.l1_list[0];
    let cs: i64 = col_slot;
    if cs < 0 || cs >= 17 || cs >= dpb.slots.len || dpb.slots[cs].is_long { return true; }
    let z0 = h264_b_col_is_zero_in_slot(dpb, col_slot, gx, gy);
    if h264_b_col_is_zero_in_slot(dpb, col_slot, gx + 3, gy) != z0 { return false; }
    if h264_b_col_is_zero_in_slot(dpb, col_slot, gx, gy + 3) != z0 { return false; }
    if h264_b_col_is_zero_in_slot(dpb, col_slot, gx + 3, gy + 3) != z0 { return false; }
    if z0 {
        if sbase.r0 == 0 {
            m0_out.x = 0;
            m0_out.y = 0;
        }
        if sbase.r1 == 0 {
            m1_out.x = 0;
            m1_out.y = 0;
        }
    }
    return true;
}

inline fn h264_b_col_mv_same_temporal(a: H264ColMv, b: H264ColMv) -> bool {
    return a.x == b.x && a.y == b.y && a.ref_uid == b.ref_uid && a.ref_poc == b.ref_poc;
}

inline fn h264_b_temporal_direct_uniform_out(
    dpb:            const H264DpbView&,
    cur_poc:        i32,
    mb_x:           i64,
    mb_y:           i64,
    direct_8x8_inf: bool,
    m0_out:         H264Mv&,
    m1_out:         H264Mv&,
) -> bool {
    if !direct_8x8_inf { return false; }
    let col_slot = if dpb.l1_len > 0 && dpb.l1_list.len > 0 { dpb.l1_list[0] } else { -1 };
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let c0 = h264_dpb_col_mv_at_view(dpb, col_slot, gx, gy);
    let c1 = h264_dpb_col_mv_at_view(dpb, col_slot, gx + 3, gy);
    let c2 = h264_dpb_col_mv_at_view(dpb, col_slot, gx, gy + 3);
    let c3 = h264_dpb_col_mv_at_view(dpb, col_slot, gx + 3, gy + 3);
    if !h264_b_col_mv_same_temporal(c0, c1) || !h264_b_col_mv_same_temporal(c0, c2) || !h264_b_col_mv_same_temporal(c0, c3) {
        return false;
    }
    h264_b_temporal_block_out(dpb, cur_poc, gx, gy, m0_out, m1_out);
    return true;
}

checkfree inline fn h264_b_direct_8x8_part(
    dpb:     const H264DpbView&,
    sh:      const H264SliceHdr&,
    cur_poc: i32,
    sbase:   const H264BDirectBase&,
    mb_x:    i64,
    mb_y:    i64,
    sb:      i64,
) -> H264McPart {
    let x8 = sb & 1;
    let y8 = sb >> 1;
    let sb_gx = mb_x * 4 + x8 * 2;
    let sb_gy = mb_y * 4 + y8 * 2;
    let col_gx = mb_x * 4 + x8 * 3;
    let col_gy = mb_y * 4 + y8 * 3;
    if !sh.direct_spatial_mv_pred {
        var m0 = H264Mv {};
        var m1 = H264Mv {};
        h264_b_temporal_block_out(dpb, cur_poc, col_gx, col_gy, m0, m1);
        return H264McPart { gx: sb_gx, gy: sb_gy, bw: 2, bh: 2, mv0: m0, mv1: m1, use0: true, use1: true };
    }
    var m0 = sbase.mv0;
    var m1 = sbase.mv1;
    if !sbase.direct_zero && (sbase.r0 == 0 || sbase.r1 == 0) && h264_b_col_is_zero(dpb, col_gx, col_gy) {
        if sbase.r0 == 0 {
            m0.x = 0;
            m0.y = 0;
        }
        if sbase.r1 == 0 {
            m1.x = 0;
            m1.y = 0;
        }
    }
    return H264McPart {
        gx:  sb_gx, gy: sb_gy, bw: 2, bh: 2,
        mv0: m0, mv1: m1, use0: sbase.r0 >= 0, use1: sbase.r1 >= 0,
    };
}

inline fn h264_b_mv_eq(a: H264Mv, b: H264Mv) -> bool {
    return a.ref_idx == b.ref_idx && a.x == b.x && a.y == b.y && a.ref_id == b.ref_id;
}

inline fn h264_b_part_same_mv(a: const H264McPart&, b: const H264McPart&) -> bool {
    if a.use0 != b.use0 || a.use1 != b.use1 { return false; }
    if a.use0 && !h264_b_mv_eq(a.mv0, b.mv0) { return false; }
    if a.use1 && !h264_b_mv_eq(a.mv1, b.mv1) { return false; }
    return true;
}

checkfree inline fn h264_b_col_zero_mask_4(
    ctx:      const H264FrameView&,
    dpb:      const H264DpbView&,
    col_slot: i32,
    mb_x:     i64,
    mb_y:     i64,
) -> i64 {
    if ctx.mt_col_zero_active {
        let mb_idx = mb_y * ctx.mb_w + mb_x;
        return if mb_idx >= 0 && mb_idx < ctx.mt_col_zero.len { ctx.mt_col_zero[mb_idx] } else { 0 };
    }
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let z0: i64 = if h264_b_col_is_zero_in_slot(dpb, col_slot, gx, gy) { 1 } else { 0 };
    let z1: i64 = if h264_b_col_is_zero_in_slot(dpb, col_slot, gx + 3, gy) { 2 } else { 0 };
    let z2: i64 = if h264_b_col_is_zero_in_slot(dpb, col_slot, gx, gy + 3) { 4 } else { 0 };
    let z3: i64 = if h264_b_col_is_zero_in_slot(dpb, col_slot, gx + 3, gy + 3) { 8 } else { 0 };
    return z0 | z1 | z2 | z3;
}

checkfree inline fn h264_b_spatial_direct_zero_mask(
    ctx:            const H264FrameView&,
    dpb:            const H264DpbView&,
    sbase:          const H264BDirectBase&,
    mb_x:           i64,
    mb_y:           i64,
    direct_8x8_inf: bool,
    m0_out:         H264Mv&,
    m1_out:         H264Mv&,
    zero_mask_out:  i64&,
) -> bool {
    m0_out = sbase.mv0;
    m1_out = sbase.mv1;
    zero_mask_out = 0;
    if !h264_b_spatial_needs_col_check(sbase) { return true; }
    if !direct_8x8_inf { return false; }
    if dpb.l1_len <= 0 || dpb.l1_list.len < 1 { return true; }
    let col_slot = dpb.l1_list[0];
    let cs: i64 = col_slot;
    if cs < 0 || cs >= 17 || cs >= dpb.slots.len || dpb.slots[cs].is_long { return true; }
    let zm = h264_b_col_zero_mask_4(ctx, dpb, col_slot, mb_x, mb_y);
    zero_mask_out = zm;
    if zm == 0 { return true; }
    if zm != 15 { return false; }
    if sbase.r0 == 0 {
        m0_out.x = 0;
        m0_out.y = 0;
    }
    if sbase.r1 == 0 {
        m1_out.x = 0;
        m1_out.y = 0;
    }
    return true;
}

checkfree inline fn h264_b_spatial_direct_part(
    sbase: const H264BDirectBase&,
    mb_x:  i64,
    mb_y:  i64,
    sb:    i64,
    zm:    i64,
) -> H264McPart {
    let x8 = sb & 1;
    let y8 = sb >> 1;
    var m0 = sbase.mv0;
    var m1 = sbase.mv1;
    if ((zm >> (sb as! u32)) & 1) != 0 {
        if sbase.r0 == 0 {
            m0.x = 0;
            m0.y = 0;
        }
        if sbase.r1 == 0 {
            m1.x = 0;
            m1.y = 0;
        }
    }
    return H264McPart {
        gx:  mb_x * 4 + x8 * 2, gy: mb_y * 4 + y8 * 2, bw: 2, bh: 2,
        mv0: m0, mv1: m1, use0: sbase.r0 >= 0, use1: sbase.r1 >= 0,
    };
}

fn h264_b_direct_mb_temporal_ex(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    mb_x:           i64,
    mb_y:           i64,
    slice_id:       i32,
    direct_8x8_inf: bool,
    mv_l1:          H264Mv[:],
    mv_uniform_out: bool&,
) -> bool {
    var m0 = H264Mv {};
    var m1 = H264Mv {};
    if h264_b_temporal_direct_uniform_out(dpb, cur_poc, mb_x, mb_y, direct_8x8_inf, m0, m1) {
        mv_uniform_out = true;
        return h264_apply_mv_pair_rect(ctx, dpb, pps, sh, cur_poc, mb_x * 4, mb_y * 4, 4, 4, m0, true, m1, true, mv_l1, true);
    }
    let sbase = H264BDirectBase {};
    if direct_8x8_inf {
        var parts: H264McPart[4] = [H264McPart {}; 4];
        for sb in 4 {
            parts[sb] = h264_b_direct_8x8_part(dpb, sh, cur_poc, sbase, mb_x, mb_y, sb);
        }
        let same_top = h264_b_part_same_mv(parts[0], parts[1]);
        let same_bot = h264_b_part_same_mv(parts[2], parts[3]);
        if same_top && same_bot {
            parts[0].bw = 4;
            parts[1] = parts[2];
            parts[1].bw = 4;
            return h264_apply_mv_batch(ctx, dpb, pps, sh, cur_poc, parts[..], 2, mv_l1, true);
        }
        let same_left = h264_b_part_same_mv(parts[0], parts[2]);
        let same_right = h264_b_part_same_mv(parts[1], parts[3]);
        if same_left && same_right {
            parts[0].bh = 4;
            parts[1].bh = 4;
            return h264_apply_mv_batch(ctx, dpb, pps, sh, cur_poc, parts[..], 2, mv_l1, true);
        }
        return h264_apply_mv_batch(ctx, dpb, pps, sh, cur_poc, parts[..], 4, mv_l1, true);
    }
    for sb in 4 {
        if !h264_b_direct_sub8x8(ctx, dpb, pps, sh, cur_poc, sbase, mb_x, mb_y, sb, direct_8x8_inf, mv_l1) {
            return false;
        }
    }
    return true;
}

checkfree inline fn h264_b_direct_spatial_8x8_inf(
    ctx:     H264FrameView&,
    dpb:     H264DpbView&,
    pps:     const H264Pps&,
    sh:      const H264SliceHdr&,
    cur_poc: i32,
    sbase:   const H264BDirectBase&,
    mb_x:    i64,
    mb_y:    i64,
    zm:      i64,
    mv_l1:   H264Mv[:],
) -> bool {
    var parts: H264McPart[4] = [H264McPart {}; 4];
    for sb in 4 {
        parts[sb] = h264_b_spatial_direct_part(sbase, mb_x, mb_y, sb, zm);
    }
    let same_top = (zm & 3) == 0 || (zm & 3) == 3;
    let same_bot = (zm & 12) == 0 || (zm & 12) == 12;
    if same_top && same_bot {
        parts[0].bw = 4;
        parts[1] = parts[2];
        parts[1].bw = 4;
        return h264_apply_mv_batch(ctx, dpb, pps, sh, cur_poc, parts[..], 2, mv_l1, true);
    }
    let same_left = (zm & 5) == 0 || (zm & 5) == 5;
    let same_right = (zm & 10) == 0 || (zm & 10) == 10;
    if same_left && same_right {
        parts[0].bh = 4;
        parts[1].bh = 4;
        return h264_apply_mv_batch(ctx, dpb, pps, sh, cur_poc, parts[..], 2, mv_l1, true);
    }
    return h264_apply_mv_batch(ctx, dpb, pps, sh, cur_poc, parts[..], 4, mv_l1, true);
}

checkfree fn h264_b_direct_mb_ex(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    mb_x:           i64,
    mb_y:           i64,
    slice_id:       i32,
    direct_8x8_inf: bool,
    mv_l1:          H264Mv[:],
    mv_uniform_out: bool&,
) -> bool {
    mv_uniform_out = false;
    if !sh.direct_spatial_mv_pred {
        return h264_b_direct_mb_temporal_ex(
            ctx, dpb, pps, sh, cur_poc, mb_x, mb_y, slice_id, direct_8x8_inf, mv_l1, mv_uniform_out,
        );
    }
    let sbase = h264_b_spatial_direct_base(ctx, ctx.mv_grid[..], mv_l1, mb_x, mb_y, slice_id);
    var m0 = H264Mv {};
    var m1 = H264Mv {};
    var zm: i64 = 0;
    if h264_b_spatial_direct_zero_mask(ctx, dpb, sbase, mb_x, mb_y, direct_8x8_inf, m0, m1, zm) {
        mv_uniform_out = true;
        return h264_apply_mv_pair_rect(ctx, dpb, pps, sh, cur_poc, mb_x * 4, mb_y * 4, 4, 4, m0, sbase.r0 >= 0, m1, sbase.r1 >= 0, mv_l1, true);
    }
    if direct_8x8_inf {
        return h264_b_direct_spatial_8x8_inf(ctx, dpb, pps, sh, cur_poc, sbase, mb_x, mb_y, zm, mv_l1);
    }
    for sb in 4 {
        if !h264_b_direct_sub8x8(ctx, dpb, pps, sh, cur_poc, sbase, mb_x, mb_y, sb, direct_8x8_inf, mv_l1) {
            return false;
        }
    }
    return true;
}

fn h264_b_direct_mb(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    mb_x:           i64,
    mb_y:           i64,
    slice_id:       i32,
    direct_8x8_inf: bool,
    mv_l1:          H264Mv[:],
) -> bool {
    var uniform = false;
    return h264_b_direct_mb_ex(ctx, dpb, pps, sh, cur_poc, mb_x, mb_y, slice_id, direct_8x8_inf, mv_l1, uniform);
}
