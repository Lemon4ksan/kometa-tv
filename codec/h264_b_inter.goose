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

checkfree inline fn h264_b_slot_uid(dpb: const H264Dpb&, slot: i32) -> i32 {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.slots.len else { return -1; }
    return dpb.slots[s].uid;
}

checkfree inline fn h264_b_make_mv(mx: i16, my: i16, ri: i8, slot: i32, dpb: const H264Dpb&) -> H264Mv {
    return H264Mv {
        x:       mx,
        y:       my,
        ref_idx: ri,
        ref_id:  h264_b_slot_uid(dpb, slot),
    };
}

checkfree inline fn h264_b_implicit_weights_out(
    dpb:     const H264Dpb&,
    cur_poc: i32,
    s0:      i32,
    s1:      i32,
    wy0_out: i32&,
    wy1_out: i32&,
) {
    let i0: i64 = s0;
    let i1: i64 = s1;
    if i0 < 0 || i0 >= 17 || i1 < 0 || i1 >= 17 {
        wy0_out = 32;
        wy1_out = 32;
        return;
    }
    let sl0 .= dpb.slots[i0];
    let sl1 .= dpb.slots[i1];
    if sl0.is_long || sl1.is_long {
        wy0_out = 32;
        wy1_out = 32;
        return;
    }
    let poc0 = sl0.poc;
    let poc1 = sl1.poc;
    let td = clamp(poc1 - poc0, -128, 127);
    if td == 0 {
        wy0_out = 32;
        wy1_out = 32;
        return;
    }
    let tb = clamp(cur_poc - poc0, -128, 127);
    let tx: i32 = (16384 + (abs(td) / 2)) / td;
    let dist_scale = clamp((tb * tx + 32) >> 6, -1024, 1023);
    let w1 = dist_scale >> 2;
    if w1 < -64 || w1 > 128 {
        wy0_out = 32;
        wy1_out = 32;
        return;
    }
    wy0_out = 64 - w1;
    wy1_out = w1;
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
    dst:   u8[:],
    d_off: i64,
    d_str: i64,
    s1:    const u8[:],
    w:     i64,
    h:     i64,
) {
    guard w >= 1 && h >= 1 && h264_b_blend_ok(dst.len, d_off, d_str, s1.len, s1.len, w, h) else { return; }
    if simd_enabled() {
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
    dst:   u8[:],
    d_off: i64,
    d_str: i64,
    s0:    const u8[:],
    s1:    const u8[:],
    w:     i64,
    h:     i64,
) {
    guard w >= 1 && h >= 1 && h264_b_blend_ok(dst.len, d_off, d_str, s0.len, s1.len, w, h) else { return; }
    if simd_enabled() {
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
) {
    guard w >= 1 && h >= 1 && h264_b_blend_ok(dst.len, d_off, d_str, s0.len, s1.len, w, h) else { return; }
    if simd_enabled() {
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
) {
    if !weighted || (w0 == 32 && w1 == 32 && o0 == 0 && o1 == 0 && log_wd == 5) {
        h264_b_blend_bi_unweighted(dst, d_off, d_str, s0, s1, w, h);
        return;
    }
    h264_b_blend_bi_weighted(dst, d_off, d_str, s0, s1, w, h, log_wd, w0, o0, w1, o1);
}

fn h264_b_mc_slot_scratch(
    dpb:  const H264Dpb&,
    slot: i32,
    gx:   i64,
    gy:   i64,
    bw:   i64,
    bh:   i64,
    mv:   H264Mv,
    py:   u8[:],
    pu:   u8[:],
    pv:   u8[:],
) -> bool {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots else { return false; }
    let w = bw * 4;
    let h = bh * 4;
    let cw = bw * 2;
    let ch = bh * 2;
    let rw = dpb.mb_w * 16;
    let rh = dpb.mb_h * 16;
    let rcw = dpb.mb_w * 8;
    let rch = dpb.mb_h * 8;
    h264_mc_luma(
        py, 0, w, h264_dpb_slot_y(dpb, slot), rw, rh, dpb.y_stride,
        gx * 4, gy * 4, mv.x, mv.y, w, h,
    );
    h264_mc_chroma_uv(
        pu, pv, 0, cw, h264_dpb_slot_u(dpb, slot), h264_dpb_slot_v(dpb, slot), rcw, rch, dpb.c_stride,
        gx * 2, gy * 2, mv.x, mv.y, cw, ch,
    );
    return true;
}

checkfree inline fn h264_b_mc_slot_direct(
    ctx:  H264FrameCtx&,
    dpb:  const H264Dpb&,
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
    h264_mc_yuv(
        ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
        h264_dpb_slot_y(dpb, slot), h264_dpb_slot_u(dpb, slot), h264_dpb_slot_v(dpb, slot),
        rw_y, rh_y, dpb.y_stride, dpb.c_stride, gx * 4, gy * 4, mv.x, mv.y, bw * 4, bh * 4,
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
    ctx: H264FrameCtx&,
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
    h264_b_blend_bi_plane(ctx.y[..], y_off, ctx.y_stride, p0y, p1y, bw * 4, bh * 4, true, sh.luma_log2_denom, wp0.luma_w, wp0.luma_o, wp1.luma_w, wp1.luma_o);
    h264_b_blend_bi_plane(ctx.u[..], c_off, ctx.c_stride, p0u, p1u, bw * 2, bh * 2, true, sh.chroma_log2_denom, wp0.cb_w, wp0.cb_o, wp1.cb_w, wp1.cb_o);
    h264_b_blend_bi_plane(ctx.v[..], c_off, ctx.c_stride, p0v, p1v, bw * 2, bh * 2, true, sh.chroma_log2_denom, wp0.cr_w, wp0.cr_o, wp1.cr_w, wp1.cr_o);
    return true;
}

inline fn h264_b_blend_bi_unweighted_rect(
    ctx: H264FrameCtx&,
    dpb: const H264Dpb&,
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
    if simd_enabled() {
        ktv_h264_mc_yuv_bipred(
            ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
            h264_dpb_slot_y(dpb, s0), h264_dpb_slot_u(dpb, s0), h264_dpb_slot_v(dpb, s0),
            h264_dpb_slot_y(dpb, s1), h264_dpb_slot_u(dpb, s1), h264_dpb_slot_v(dpb, s1),
            ctx.mb_w * 16, ctx.mb_h * 16, dpb.y_stride, dpb.c_stride,
            gx * 4, gy * 4, mv0.x, mv0.y, mv1.x, mv1.y, bw * 4, bh * 4,
        );
        return true;
    }
    if !h264_b_mc_slot_direct(ctx, dpb, s0, gx, gy, bw, bh, mv0) { return false; }
    if !h264_b_mc_slot_scratch(dpb, s1, gx, gy, bw, bh, mv1, ctx.b_p1y[..], ctx.b_p1u[..], ctx.b_p1v[..]) { return false; }
    h264_b_blend_bi_unweighted_inplace(ctx.y[..], y_off, ctx.y_stride, ctx.b_p1y[..], bw * 4, bh * 4);
    h264_b_blend_bi_unweighted_inplace(ctx.u[..], c_off, ctx.c_stride, ctx.b_p1u[..], bw * 2, bh * 2);
    h264_b_blend_bi_unweighted_inplace(ctx.v[..], c_off, ctx.c_stride, ctx.b_p1v[..], bw * 2, bh * 2);
    return true;
}

fn h264_b_blend_bi_weighted_rect(
    ctx: H264FrameCtx&,
    dpb: const H264Dpb&,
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
    if !h264_b_mc_slot_scratch(dpb, s0, gx, gy, bw, bh, mv0, ctx.b_p0y[..], ctx.b_p0u[..], ctx.b_p0v[..]) { return false; }
    if !h264_b_mc_slot_scratch(dpb, s1, gx, gy, bw, bh, mv1, ctx.b_p1y[..], ctx.b_p1u[..], ctx.b_p1v[..]) { return false; }
    if sh.has_explicit_weights {
        return h264_b_blend_expl_bi_planes(
            ctx, sh, gx, gy, bw, bh, mv0, mv1,
            ctx.b_p0y[..], ctx.b_p0u[..], ctx.b_p0v[..], ctx.b_p1y[..], ctx.b_p1u[..], ctx.b_p1v[..],
        );
    }
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    h264_b_blend_bi_weighted(ctx.y[..], y_off, ctx.y_stride, ctx.b_p0y[..], ctx.b_p1y[..], bw * 4, bh * 4, 5, wy0, 0, wy1, 0);
    h264_b_blend_bi_weighted(ctx.u[..], c_off, ctx.c_stride, ctx.b_p0u[..], ctx.b_p1u[..], bw * 2, bh * 2, 5, wy0, 0, wy1, 0);
    h264_b_blend_bi_weighted(ctx.v[..], c_off, ctx.c_stride, ctx.b_p0v[..], ctx.b_p1v[..], bw * 2, bh * 2, 5, wy0, 0, wy1, 0);
    return true;
}

inline fn h264_b_blend_bi_rect(
    ctx:     H264FrameCtx&,
    dpb:     const H264Dpb&,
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
        h264_b_implicit_weights_out(dpb, cur_poc, s0, s1, wy0, wy1);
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

checkfree fn h264_weight_plane_inplace(plane: u8[:], off: i64, str: i64, w: i64, h: i64, log_wd: i32, wt: i32, bias_off: i32) {
    guard w >= 1 && h >= 1 && off >= 0 && str >= w && off + (h - 1) * str + w <= plane.len else { return; }
    if simd_enabled() {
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
    ctx: H264FrameCtx&,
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
        h264_weight_plane_inplace(ctx.y[..], y_off, ctx.y_stride, bw * 4, bh * 4, sh.luma_log2_denom, wp.luma_w, wp.luma_o);
    }
    if wp.cb_w != cd || wp.cb_o != 0 {
        h264_weight_plane_inplace(ctx.u[..], c_off, ctx.c_stride, bw * 2, bh * 2, sh.chroma_log2_denom, wp.cb_w, wp.cb_o);
    }
    if wp.cr_w != cd || wp.cr_o != 0 {
        h264_weight_plane_inplace(ctx.v[..], c_off, ctx.c_stride, bw * 2, bh * 2, sh.chroma_log2_denom, wp.cr_w, wp.cr_o);
    }
}

fn h264_apply_rect_l0_weight_inplace(
    ctx:   H264FrameCtx&,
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
    dpb:      const H264Dpb&,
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
    ctx:   H264FrameCtx&,
    dpb:   const H264Dpb&,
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

checkfree inline fn h264_b_apply_resolved_rect(
    ctx:     H264FrameCtx&,
    dpb:     const H264Dpb&,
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
    if !sh.has_explicit_weights && !(use0 && use1 && pps.weighted_bipred_idc == 2) && simd_enabled() {
        var pack: i32[5] = [0; 5];
        h264_b_pack_mc_part(gx, gy, bw, bh, use0, use1, s0, s1, r0, r1, pack[..], 0);
        ktv_h264_mc_yuv_batch(
            ctx.y[..], ctx.u[..], ctx.v[..], ctx.y_stride, ctx.c_stride,
            dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
            dpb.y_plane_bytes, dpb.c_plane_bytes, ctx.mb_w * 16, ctx.mb_h * 16,
            dpb.y_stride, dpb.c_stride, pack[..], 1,
        );
        return true;
    }
    if !use0 {
        return h264_b_apply_uni_rect(ctx, dpb, sh, gx, gy, bw, bh, s1, r1, true);
    }
    if !use1 {
        return h264_b_apply_uni_rect(ctx, dpb, sh, gx, gy, bw, bh, s0, r0, false);
    }
    return h264_b_blend_bi_rect(ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, s0, r0, s1, r1);
}

fn h264_apply_mv_pair_rect(
    ctx:       H264FrameCtx&,
    dpb:       const H264Dpb&,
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
    ctx:            H264FrameCtx&,
    dpb:            const H264Dpb&,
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
        h264_b_implicit_weights_out(dpb, cur_poc, s0, s1, wy0, wy1);
        if !(wy0 == 32 && wy1 == 32) { all_unweighted = false; }
    }
    s0_out = s0;
    r0_out = r0;
    s1_out = s1;
    r1_out = r1;
    h264_b_pack_mc_part(pt.gx, pt.gy, pt.bw, pt.bh, pt.use0, pt.use1, s0, s1, r0, r1, pack, off);
    return true;
}

fn h264_apply_mv_batch(
    ctx:       H264FrameCtx&,
    dpb:       const H264Dpb&,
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
    var all_unweighted = !sh.has_explicit_weights && simd_enabled();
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
        ktv_h264_mc_yuv_batch(
            ctx.y[..], ctx.u[..], ctx.v[..], ctx.y_stride, ctx.c_stride,
            dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
            dpb.y_plane_bytes, dpb.c_plane_bytes, ctx.mb_w * 16, ctx.mb_h * 16,
            dpb.y_stride, dpb.c_stride, pack[..], n_parts,
        );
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

fn h264_apply_mb_l0_weight_inplace(ctx: H264FrameCtx&, sh: const H264SliceHdr&, mb_x: i64, mb_y: i64) {
    h264_apply_rect_l0_weight_inplace(ctx, sh, mb_x * 4, mb_y * 4, 4, 4, 0);
}

checkfree inline fn h264_b_nb_mb_avail(
    ctx:       const H264FrameCtx&,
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
    ctx:       const H264FrameCtx&,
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
    ctx:       const H264FrameCtx&,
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

checkfree fn h264_b_spatial_direct_base(
    ctx:      const H264FrameCtx&,
    mv_l0:    const H264Mv[:],
    mv_l1:    const H264Mv[:],
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
) -> H264BDirectBase {
    let s4 = ctx.mb_w * 4;
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let av_a = h264_b_nb_mb_avail(ctx, mb_x - 1, mb_y, slice_id);
    let av_b = h264_b_nb_mb_avail(ctx, mb_x, mb_y - 1, slice_id);
    let av_tr = h264_b_nb_mb_avail(ctx, mb_x + 1, mb_y - 1, slice_id);
    let av_d = h264_b_nb_mb_avail(ctx, mb_x - 1, mb_y - 1, slice_id);
    let av_c = av_tr || av_d;
    let cx = if av_tr { gx + 4 } else { gx - 1 };

    var mx0: i16 = 0;
    var my0: i16 = 0;
    var mx1: i16 = 0;
    var my1: i16 = 0;
    let r0 = h264_b_spatial_list_info(mv_l0, s4, gx, gy, av_a, av_b, av_c, av_d, cx, mx0, my0);
    let r1 = h264_b_spatial_list_info(mv_l1, s4, gx, gy, av_a, av_b, av_c, av_d, cx, mx1, my1);
    if r0 < 0 && r1 < 0 {
        return H264BDirectBase {
            r0:          0,
            r1:          0,
            mv0:         H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 },
            mv1:         H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 },
            direct_zero: true,
        };
    }
    return H264BDirectBase {
        r0:          r0,
        r1:          r1,
        mv0:         H264Mv { x: mx0, y: my0, ref_idx: r0, ref_id: -1 },
        mv1:         H264Mv { x: mx1, y: my1, ref_idx: r1, ref_id: -1 },
        direct_zero: false,
    };
}

checkfree inline fn h264_b_col_is_zero(dpb: const H264Dpb&, col_gx: i64, col_gy: i64) -> bool {
    if dpb.l1_len <= 0 { return false; }
    let col_slot = dpb.l1_list[0];
    let cs: i64 = col_slot;
    if cs < 0 || cs >= 17 { return false; }
    if dpb.slots[cs].is_long { return false; }
    let cm = h264_dpb_col_mv_at(dpb, col_slot, col_gx, col_gy);
    if cm.ref_idx != 0 { return false; }
    return cm.x >= -1 && cm.x <= 1 && cm.y >= -1 && cm.y <= 1;
}

checkfree inline fn h264_b_temporal_find_l0(dpb: const H264Dpb&, uid: i32) -> i8 {
    let l0_len = dpb.l0_len;
    guard l0_len >= 0 && l0_len <= 17 else { return 0; }
    for k in l0_len {
        let s: i64 = dpb.l0_list[k];
        if s >= 0 && s < 17 {
            if dpb.slots[s].uid == uid { return k as! i8; }
        }
    }
    return 0;
}

checkfree inline fn h264_b_temporal_block_out(
    dpb:     const H264Dpb&,
    cur_poc: i32,
    col_gx:  i64,
    col_gy:  i64,
    m0_out:  H264Mv&,
    m1_out:  H264Mv&,
) {
    let col_slot = if dpb.l1_len > 0 { dpb.l1_list[0] } else { -1 };
    let cm = h264_dpb_col_mv_at(dpb, col_slot, col_gx, col_gy);
    let col_s: i64 = col_slot;
    if col_s < 0 || col_s >= dpb.num_slots || col_s >= 17 || cm.ref_uid < 0 {
        m0_out = H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
        m1_out = H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
        return;
    }
    let r0 = h264_b_temporal_find_l0(dpb, cm.ref_uid);
    let r0_i: i64 = r0;
    let r0_slot = if r0_i >= 0 && r0_i < 17 { dpb.l0_list[r0_i] } else { -1 };
    let r0_s: i64 = r0_slot;
    let col_sl .= dpb.slots[col_s];
    let poc_col = col_sl.poc;
    let poc_0 = if r0_s >= 0 && r0_s < 17 { dpb.slots[r0_s].poc } else { cm.ref_poc };
    if col_sl.is_long || poc_col == poc_0 {
        m0_out = H264Mv { x: cm.x, y: cm.y, ref_idx: r0, ref_id: -1 };
        m1_out = H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
        return;
    }

    let tb = clamp(cur_poc - poc_0, -128, 127);
    let td = clamp(poc_col - poc_0, -128, 127);
    if td == 0 {
        m0_out = H264Mv { x: cm.x, y: cm.y, ref_idx: r0, ref_id: -1 };
        m1_out = H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
        return;
    }
    let tx: i32 = (16384 + (abs(td) / 2)) / td;
    let dist_scale = clamp((tb * tx + 32) >> 6, -1024, 1023);
    let cx: i32 = cm.x;
    let cy: i32 = cm.y;
    let m0x = ((dist_scale * cx + 128) >> 8) as! i16;
    let m0y = ((dist_scale * cy + 128) >> 8) as! i16;
    let m1x = m0x - cm.x;
    let m1y = m0y - cm.y;
    m0_out = H264Mv { x: m0x, y: m0y, ref_idx: r0, ref_id: -1 };
    m1_out = H264Mv { x: m1x, y: m1y, ref_idx: 0, ref_id: -1 };
}

fn h264_b_direct_block(
    ctx:     H264FrameCtx&,
    dpb:     const H264Dpb&,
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
    let use0 = sbase.r0 >= 0;
    let use1 = sbase.r1 >= 0;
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
    return h264_apply_mv_pair_rect(ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, m0, use0, m1, use1, mv_l1, true);
}

fn h264_b_direct_sub8x8(
    ctx:            H264FrameCtx&,
    dpb:            const H264Dpb&,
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

checkfree inline fn h264_b_col_is_zero_in_slot(dpb: const H264Dpb&, col_slot: i32, col_gx: i64, col_gy: i64) -> bool {
    let cm = h264_dpb_col_mv_at(dpb, col_slot, col_gx, col_gy);
    return cm.ref_idx == 0 && cm.x >= -1 && cm.x <= 1 && cm.y >= -1 && cm.y <= 1;
}

inline fn h264_b_spatial_direct_uniform_out(
    dpb:            const H264Dpb&,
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
    if dpb.l1_len <= 0 { return true; }
    let col_slot = dpb.l1_list[0];
    let cs: i64 = col_slot;
    if cs < 0 || cs >= 17 || dpb.slots[cs].is_long { return true; }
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
    dpb:            const H264Dpb&,
    cur_poc:        i32,
    mb_x:           i64,
    mb_y:           i64,
    direct_8x8_inf: bool,
    m0_out:         H264Mv&,
    m1_out:         H264Mv&,
) -> bool {
    if !direct_8x8_inf { return false; }
    let col_slot = if dpb.l1_len > 0 { dpb.l1_list[0] } else { -1 };
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let c0 = h264_dpb_col_mv_at(dpb, col_slot, gx, gy);
    let c1 = h264_dpb_col_mv_at(dpb, col_slot, gx + 3, gy);
    let c2 = h264_dpb_col_mv_at(dpb, col_slot, gx, gy + 3);
    let c3 = h264_dpb_col_mv_at(dpb, col_slot, gx + 3, gy + 3);
    if !h264_b_col_mv_same_temporal(c0, c1) || !h264_b_col_mv_same_temporal(c0, c2) || !h264_b_col_mv_same_temporal(c0, c3) {
        return false;
    }
    h264_b_temporal_block_out(dpb, cur_poc, gx, gy, m0_out, m1_out);
    return true;
}

checkfree inline fn h264_b_direct_8x8_part(
    dpb:     const H264Dpb&,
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

fn h264_b_direct_mb_ex(
    ctx:            H264FrameCtx&,
    dpb:            const H264Dpb&,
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
    var sbase = H264BDirectBase {};
    var m0 = H264Mv {};
    var m1 = H264Mv {};
    if sh.direct_spatial_mv_pred {
        sbase = h264_b_spatial_direct_base(ctx, ctx.mv_grid[..], mv_l1, mb_x, mb_y, slice_id);
        if h264_b_spatial_direct_uniform_out(dpb, sbase, mb_x, mb_y, direct_8x8_inf, m0, m1) {
            mv_uniform_out = true;
            return h264_apply_mv_pair_rect(ctx, dpb, pps, sh, cur_poc, mb_x * 4, mb_y * 4, 4, 4, m0, sbase.r0 >= 0, m1, sbase.r1 >= 0, mv_l1, true);
        }
    } else if h264_b_temporal_direct_uniform_out(dpb, cur_poc, mb_x, mb_y, direct_8x8_inf, m0, m1) {
        mv_uniform_out = true;
        return h264_apply_mv_pair_rect(ctx, dpb, pps, sh, cur_poc, mb_x * 4, mb_y * 4, 4, 4, m0, true, m1, true, mv_l1, true);
    }
    if direct_8x8_inf {
        var parts: H264McPart[4] = [H264McPart {}; 4];
        for sb in 4 {
            parts[sb] = h264_b_direct_8x8_part(dpb, sh, cur_poc, sbase, mb_x, mb_y, sb);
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

fn h264_b_direct_mb(
    ctx:            H264FrameCtx&,
    dpb:            const H264Dpb&,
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
