// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Main Profile B-slice Inter Prediction, Weighted Prediction, and Direct Mode.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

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

fn h264_b_slot_uid(dpb: const H264Dpb&, slot: i32) -> i32 {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots else { return -1; }
    return dpb.slots[s].uid;
}

fn h264_b_make_mv(mx: i16, my: i16, ri: i8, slot: i32, dpb: const H264Dpb&) -> H264Mv {
    return H264Mv {
        x:       mx,
        y:       my,
        ref_idx: ri,
        ref_id:  h264_b_slot_uid(dpb, slot),
    };
}

fn h264_b_implicit_weights(dpb: const H264Dpb&, cur_poc: i32, s0: i32, s1: i32) -> i32, i32 {
    let i0: i64 = s0;
    let i1: i64 = s1;
    if i0 < 0 || i0 >= 17 || i1 < 0 || i1 >= 17 { return 32, 32; }
    let sl0 .= dpb.slots[i0];
    let sl1 .= dpb.slots[i1];
    if sl0.is_long || sl1.is_long { return 32, 32; }
    let poc0 = sl0.poc;
    let poc1 = sl1.poc;
    let td = iclip(poc1 - poc0, -128, 127);
    if td == 0 { return 32, 32; }
    let tb = iclip(cur_poc - poc0, -128, 127);
    let tx: i32 = (16384 + (iabs(td) / 2)) / td;
    let dist_scale = iclip((tb * tx + 32) >> 6, -1024, 1023);
    let w1 = dist_scale >> 2;
    if w1 < -64 || w1 > 128 { return 32, 32; }
    return 64 - w1, w1;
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

fn h264_b_blend_bi_unweighted(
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
        let soff = r * w;
        guard doff >= 0 && doff + w <= dst.len && soff >= 0 && soff + w <= s0.len && soff + w <= s1.len else {
            return;
        }
        h264_avg2_row(dst[doff..(doff + w)], s0[soff..(soff + w)], s1[soff..(soff + w)], w);
    }
}

fn h264_b_blend_bi_weighted_row(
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

fn h264_b_blend_bi_weighted(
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
        let soff = r * w;
        guard doff >= 0 && doff + w <= dst.len && soff >= 0 && soff + w <= s0.len && soff + w <= s1.len else {
            return;
        }
        h264_b_blend_bi_weighted_row(
            dst[doff..(doff + w)], s0[soff..(soff + w)], s1[soff..(soff + w)], w, w0, w1, bias, sh_amt, off_comb,
        );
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
    h264_mc_chroma(
        pu, 0, cw, h264_dpb_slot_u(dpb, slot), rcw, rch, dpb.c_stride,
        gx * 2, gy * 2, mv.x, mv.y, cw, ch,
    );
    h264_mc_chroma(
        pv, 0, cw, h264_dpb_slot_v(dpb, slot), rcw, rch, dpb.c_stride,
        gx * 2, gy * 2, mv.x, mv.y, cw, ch,
    );
    return true;
}

fn h264_b_mc_slot_direct(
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
    let rw_c = ctx.mb_w * 8;
    let rh_c = ctx.mb_h * 8;
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    h264_mc_luma(ctx.y[..], y_off, ctx.y_stride, h264_dpb_slot_y(dpb, slot), rw_y, rh_y, dpb.y_stride, gx * 4, gy * 4, mv.x, mv.y, bw * 4, bh * 4);
    h264_mc_chroma(ctx.u[..], c_off, ctx.c_stride, h264_dpb_slot_u(dpb, slot), rw_c, rh_c, dpb.c_stride, gx * 2, gy * 2, mv.x, mv.y, bw * 2, bh * 2);
    h264_mc_chroma(ctx.v[..], c_off, ctx.c_stride, h264_dpb_slot_v(dpb, slot), rw_c, rh_c, dpb.c_stride, gx * 2, gy * 2, mv.x, mv.y, bw * 2, bh * 2);
    return true;
}

fn h264_b_store_mv_rect(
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
    guard (gy + bh - 1) * s4 + gx + bw <= grid.len else { return; }
    for dy in bh {
        let row = (gy + dy) * s4 + gx;
        guard row >= 0 && row + bw <= grid.len else { return; }
        fill(grid[row..(row + bw)], mv);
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

fn h264_b_blend_bi_rect(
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
    var p0y: u8[256] = [0; 256];
    var p0u: u8[64]  = [0; 64];
    var p0v: u8[64]  = [0; 64];
    var p1y: u8[256] = [0; 256];
    var p1u: u8[64]  = [0; 64];
    var p1v: u8[64]  = [0; 64];
    if !h264_b_mc_slot_scratch(dpb, s0, gx, gy, bw, bh, mv0, p0y[..], p0u[..], p0v[..]) { return false; }
    if !h264_b_mc_slot_scratch(dpb, s1, gx, gy, bw, bh, mv1, p1y[..], p1u[..], p1v[..]) { return false; }
    if sh.has_explicit_weights {
        return h264_b_blend_expl_bi_planes(ctx, sh, gx, gy, bw, bh, mv0, mv1, p0y[..], p0u[..], p0v[..], p1y[..], p1u[..], p1v[..]);
    }
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    let w = bw * 4;
    let h = bh * 4;
    let cw = bw * 2;
    let ch = bh * 2;
    if pps.weighted_bipred_idc == 2 {
        let wy0, wy1 = h264_b_implicit_weights(dpb, cur_poc, s0, s1);
        let weighted = !(wy0 == 32 && wy1 == 32);
        h264_b_blend_bi_plane(ctx.y[..], y_off, ctx.y_stride, p0y[..], p1y[..], w, h, weighted, 5, wy0, 0, wy1, 0);
        h264_b_blend_bi_plane(ctx.u[..], c_off, ctx.c_stride, p0u[..], p1u[..], cw, ch, weighted, 5, wy0, 0, wy1, 0);
        h264_b_blend_bi_plane(ctx.v[..], c_off, ctx.c_stride, p0v[..], p1v[..], cw, ch, weighted, 5, wy0, 0, wy1, 0);
        return true;
    }
    h264_b_blend_bi_unweighted(ctx.y[..], y_off, ctx.y_stride, p0y[..], p1y[..], w, h);
    h264_b_blend_bi_unweighted(ctx.u[..], c_off, ctx.c_stride, p0u[..], p1u[..], cw, ch);
    h264_b_blend_bi_unweighted(ctx.v[..], c_off, ctx.c_stride, p0v[..], p1v[..], cw, ch);
    return true;
}

fn h264_weight_plane_inplace(plane: u8[:], off: i64, str: i64, w: i64, h: i64, log_wd: i32, wt: i32, bias_off: i32) {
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
        guard ro >= 0 && ro + w <= plane.len else { return; }
        let row = plane[ro..(ro + w)];
        for c in w {
            let p: i32 = row[c];
            let v = if log_wd >= 1 { ((p * wt + bias) >> sh_amt) + bias_off } else { p * wt + bias_off };
            row[c] = clamp_u8(v);
        }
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

fn h264_b_resolve_mv(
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

fn h264_b_apply_uni_rect(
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

    if !use0 {
        return use1 && h264_b_apply_uni_rect(ctx, dpb, sh, gx, gy, bw, bh, s1, r1, true);
    }
    if !use1 {
        return h264_b_apply_uni_rect(ctx, dpb, sh, gx, gy, bw, bh, s0, r0, false);
    }
    return h264_b_blend_bi_rect(ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, s0, r0, s1, r1);
}

fn h264_apply_mb_l0_weight_inplace(ctx: H264FrameCtx&, sh: const H264SliceHdr&, mb_x: i64, mb_y: i64) {
    h264_apply_rect_l0_weight_inplace(ctx, sh, mb_x * 4, mb_y * 4, 4, 4, 0);
}

fn h264_b_nb_mb_avail(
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

fn h264_b_read_mv_nb(
    ctx:       const H264FrameCtx&,
    list_grid: const H264Mv[:],
    nx:        i64,
    ny:        i64,
    cur_mb_x:  i64,
    cur_mb_y:  i64,
    cur_z:     i64,
    cur_slice: i32,
) -> H264Mv, bool {
    let mb_x = if nx < 0 { -1 } else { nx >> 2 };
    let mb_y = if ny < 0 { -1 } else { ny >> 2 };
    if mb_x == cur_mb_x && mb_y == cur_mb_y {
        if h264_zorder_4x4(nx & 3, ny & 3) >= cur_z { return H264Mv {}, false; }
    } else if !h264_b_nb_mb_avail(ctx, mb_x, mb_y, cur_slice) {
        return H264Mv {}, false;
    }
    let idx = ny * (ctx.mb_w * 4) + nx;
    guard idx >= 0 && idx < list_grid.len else { return H264Mv {}, false; }
    return list_grid[idx], true;
}

fn h264_b_predict_mv(
    ctx:       const H264FrameCtx&,
    list_grid: const H264Mv[:],
    gx:        i64,
    gy:        i64,
    bw:        i64,
    cur_ref:   i8,
    part_tag:  i32,
    slice_id:  i32,
) -> i16, i16 {
    let cur_mb_x = gx >> 2;
    let cur_mb_y = gy >> 2;
    let cur_z = h264_zorder_4x4(gx & 3, gy & 3);

    let mva, av_a = h264_b_read_mv_nb(ctx, list_grid, gx - 1, gy, cur_mb_x, cur_mb_y, cur_z, slice_id);
    let mvb, av_b = h264_b_read_mv_nb(ctx, list_grid, gx, gy - 1, cur_mb_x, cur_mb_y, cur_z, slice_id);
    var mvc, av_c = h264_b_read_mv_nb(ctx, list_grid, gx + bw, gy - 1, cur_mb_x, cur_mb_y, cur_z, slice_id);
    if !av_c {
        mvc, av_c = h264_b_read_mv_nb(ctx, list_grid, gx - 1, gy - 1, cur_mb_x, cur_mb_y, cur_z, slice_id);
    }
    return h264_mvp_finish(part_tag, cur_ref, mva, av_a, mvb, av_b, mvc, av_c);
}

fn h264_b_min_pos_ref(a: i8, b: i8) -> i8 {
    if a >= 0 && b >= 0 { return if a < b { a } else { b }; }
    return if a >= 0 { a } else { b };
}

fn h264_b_spatial_list_ref(
    ctx:       const H264FrameCtx&,
    list_grid: const H264Mv[:],
    mb_x:      i64,
    mb_y:      i64,
    cx:        i64,
    slice_id:  i32,
) -> i8 {
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let z = h264_zorder_4x4(0, 0);
    let ma, ava = h264_b_read_mv_nb(ctx, list_grid, gx - 1, gy, mb_x, mb_y, z, slice_id);
    let mb, avb = h264_b_read_mv_nb(ctx, list_grid, gx, gy - 1, mb_x, mb_y, z, slice_id);
    let mc, avc = h264_b_read_mv_nb(ctx, list_grid, cx, gy - 1, mb_x, mb_y, z, slice_id);
    let ra: i8 = if ava { ma.ref_idx } else { -1 };
    let rb: i8 = if avb { mb.ref_idx } else { -1 };
    let rc: i8 = if avc { mc.ref_idx } else { -1 };
    return h264_b_min_pos_ref(ra, h264_b_min_pos_ref(rb, rc));
}

fn h264_b_spatial_direct_base(
    ctx:      const H264FrameCtx&,
    mv_l0:    const H264Mv[:],
    mv_l1:    const H264Mv[:],
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
) -> H264BDirectBase {
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let c_mb_avail = h264_b_nb_mb_avail(ctx, mb_x + 1, mb_y - 1, slice_id);
    let cx = if c_mb_avail { gx + 4 } else { gx - 1 };

    let r0 = h264_b_spatial_list_ref(ctx, mv_l0, mb_x, mb_y, cx, slice_id);
    let r1 = h264_b_spatial_list_ref(ctx, mv_l1, mb_x, mb_y, cx, slice_id);
    if r0 < 0 && r1 < 0 {
        return H264BDirectBase {
            r0:          0,
            r1:          0,
            mv0:         H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 },
            mv1:         H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 },
            direct_zero: true,
        };
    }

    var mx0: i16 = 0;
    var my0: i16 = 0;
    var mx1: i16 = 0;
    var my1: i16 = 0;
    if r0 >= 0 { mx0, my0 = h264_b_predict_mv(ctx, mv_l0, gx, gy, 4, r0, H264_PART_OTHER, slice_id); }
    if r1 >= 0 { mx1, my1 = h264_b_predict_mv(ctx, mv_l1, gx, gy, 4, r1, H264_PART_OTHER, slice_id); }
    return H264BDirectBase {
        r0:          r0,
        r1:          r1,
        mv0:         H264Mv { x: mx0, y: my0, ref_idx: r0, ref_id: -1 },
        mv1:         H264Mv { x: mx1, y: my1, ref_idx: r1, ref_id: -1 },
        direct_zero: false,
    };
}

fn h264_b_col_is_zero(dpb: const H264Dpb&, col_gx: i64, col_gy: i64) -> bool {
    if dpb.l1_len <= 0 { return false; }
    let col_slot = dpb.l1_list[0];
    let cs: i64 = col_slot;
    if cs < 0 || cs >= 17 { return false; }
    if dpb.slots[cs].is_long { return false; }
    let cm = h264_dpb_col_mv_at(dpb, col_slot, col_gx, col_gy);
    if cm.ref_idx != 0 { return false; }
    return cm.x >= -1 && cm.x <= 1 && cm.y >= -1 && cm.y <= 1;
}

fn h264_b_temporal_find_l0(dpb: const H264Dpb&, uid: i32) -> i8 {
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

fn h264_b_temporal_block(
    dpb:     const H264Dpb&,
    cur_poc: i32,
    col_gx:  i64,
    col_gy:  i64,
) -> H264Mv, H264Mv {
    let col_slot = if dpb.l1_len > 0 { dpb.l1_list[0] } else { -1 };
    let cm = h264_dpb_col_mv_at(dpb, col_slot, col_gx, col_gy);
    let col_s: i64 = col_slot;
    if col_s < 0 || col_s >= dpb.num_slots || col_s >= 17 || cm.ref_uid < 0 {
        return H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 }, H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
    }
    let r0 = h264_b_temporal_find_l0(dpb, cm.ref_uid);
    let r0_i: i64 = r0;
    let r0_slot = if r0_i >= 0 && r0_i < 17 { dpb.l0_list[r0_i] } else { -1 };
    let r0_s: i64 = r0_slot;
    let col_sl .= dpb.slots[col_s];
    let poc_col = col_sl.poc;
    let poc_0 = if r0_s >= 0 && r0_s < 17 { dpb.slots[r0_s].poc } else { cm.ref_poc };
    if col_sl.is_long || poc_col == poc_0 {
        return H264Mv { x: cm.x, y: cm.y, ref_idx: r0, ref_id: -1 }, H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
    }

    let tb = iclip(cur_poc - poc_0, -128, 127);
    let td = iclip(poc_col - poc_0, -128, 127);
    if td == 0 {
        return H264Mv { x: cm.x, y: cm.y, ref_idx: r0, ref_id: -1 }, H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
    }
    let tx: i32 = (16384 + (iabs(td) / 2)) / td;
    let dist_scale = iclip((tb * tx + 32) >> 6, -1024, 1023);
    let cx: i32 = cm.x;
    let cy: i32 = cm.y;
    let m0x = ((dist_scale * cx + 128) >> 8) as! i16;
    let m0y = ((dist_scale * cy + 128) >> 8) as! i16;
    let m1x = m0x - cm.x;
    let m1y = m0y - cm.y;
    return H264Mv { x: m0x, y: m0y, ref_idx: r0, ref_id: -1 }, H264Mv { x: m1x, y: m1y, ref_idx: 0, ref_id: -1 };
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
        let m0, m1 = h264_b_temporal_block(dpb, cur_poc, col_gx, col_gy);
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

fn h264_b_spatial_needs_col_check(sbase: const H264BDirectBase&) -> bool {
    if sbase.direct_zero || (sbase.r0 != 0 && sbase.r1 != 0) { return false; }
    let z0 = sbase.r0 != 0 || (sbase.mv0.x == 0 && sbase.mv0.y == 0);
    let z1 = sbase.r1 != 0 || (sbase.mv1.x == 0 && sbase.mv1.y == 0);
    return !(z0 && z1);
}

fn h264_b_spatial_direct_uniform(
    dpb:            const H264Dpb&,
    sbase:          const H264BDirectBase&,
    mb_x:           i64,
    mb_y:           i64,
    direct_8x8_inf: bool,
) -> bool, H264Mv, H264Mv {
    var m0 = sbase.mv0;
    var m1 = sbase.mv1;
    if !h264_b_spatial_needs_col_check(sbase) { return true, m0, m1; }
    if !direct_8x8_inf { return false, m0, m1; }
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let z0 = h264_b_col_is_zero(dpb, gx, gy);
    if h264_b_col_is_zero(dpb, gx + 3, gy) != z0 { return false, m0, m1; }
    if h264_b_col_is_zero(dpb, gx, gy + 3) != z0 { return false, m0, m1; }
    if h264_b_col_is_zero(dpb, gx + 3, gy + 3) != z0 { return false, m0, m1; }
    if z0 {
        if sbase.r0 == 0 {
            m0.x = 0;
            m0.y = 0;
        }
        if sbase.r1 == 0 {
            m1.x = 0;
            m1.y = 0;
        }
    }
    return true, m0, m1;
}

fn h264_b_col_mv_same_temporal(a: H264ColMv, b: H264ColMv) -> bool {
    return a.x == b.x && a.y == b.y && a.ref_uid == b.ref_uid && a.ref_poc == b.ref_poc;
}

fn h264_b_temporal_direct_uniform(
    dpb:            const H264Dpb&,
    cur_poc:        i32,
    mb_x:           i64,
    mb_y:           i64,
    direct_8x8_inf: bool,
) -> bool, H264Mv, H264Mv {
    if !direct_8x8_inf { return false, H264Mv {}, H264Mv {}; }
    let col_slot = if dpb.l1_len > 0 { dpb.l1_list[0] } else { -1 };
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let c0 = h264_dpb_col_mv_at(dpb, col_slot, gx, gy);
    let c1 = h264_dpb_col_mv_at(dpb, col_slot, gx + 3, gy);
    let c2 = h264_dpb_col_mv_at(dpb, col_slot, gx, gy + 3);
    let c3 = h264_dpb_col_mv_at(dpb, col_slot, gx + 3, gy + 3);
    if !h264_b_col_mv_same_temporal(c0, c1) || !h264_b_col_mv_same_temporal(c0, c2) || !h264_b_col_mv_same_temporal(c0, c3) {
        return false, H264Mv {}, H264Mv {};
    }
    let m0, m1 = h264_b_temporal_block(dpb, cur_poc, gx, gy);
    return true, m0, m1;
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
    var sbase = H264BDirectBase {};
    if sh.direct_spatial_mv_pred {
        sbase = h264_b_spatial_direct_base(ctx, ctx.mv_grid[..], mv_l1, mb_x, mb_y, slice_id);
        let uniform, m0, m1 = h264_b_spatial_direct_uniform(dpb, sbase, mb_x, mb_y, direct_8x8_inf);
        if uniform {
            return h264_apply_mv_pair_rect(ctx, dpb, pps, sh, cur_poc, mb_x * 4, mb_y * 4, 4, 4, m0, sbase.r0 >= 0, m1, sbase.r1 >= 0, mv_l1, true);
        }
    } else {
        let uniform, m0, m1 = h264_b_temporal_direct_uniform(dpb, cur_poc, mb_x, mb_y, direct_8x8_inf);
        if uniform {
            return h264_apply_mv_pair_rect(ctx, dpb, pps, sh, cur_poc, mb_x * 4, mb_y * 4, 4, 4, m0, true, m1, true, mv_l1, true);
        }
    }
    for sb in 4 {
        if !h264_b_direct_sub8x8(ctx, dpb, pps, sh, cur_poc, sbase, mb_x, mb_y, sb, direct_8x8_inf, mv_l1) {
            return false;
        }
    }
    return true;
}
