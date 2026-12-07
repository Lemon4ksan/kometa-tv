// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Main Profile B-slice Inter Prediction, Weighted Prediction, and Direct Mode.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

struct H264BDirectBase {
    r0:          i8     = -1,
    r1:          i8     = -1,
    mv0:         H264Mv = H264Mv {},
    mv1:         H264Mv = H264Mv {},
    direct_zero: bool   = false,
}

fn h264_b_clip_i32(v: i32, lo: i32, hi: i32) -> i32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn h264_b_abs_i32(v: i32) -> i32 {
    return if v < 0 { -v } else { v };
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
    if s0 < 0 || s1 < 0 || dpb.slots[s0].is_long || dpb.slots[s1].is_long {
        return 32, 32;
    }
    let poc0 = dpb.slots[s0].poc;
    let poc1 = dpb.slots[s1].poc;
    let td = h264_b_clip_i32(poc1 - poc0, -128, 127);
    if td == 0 { return 32, 32; }
    let tb = h264_b_clip_i32(cur_poc - poc0, -128, 127);
    let tx: i32 = (16384 + (h264_b_abs_i32(td) / 2)) / td;
    let dist_scale = h264_b_clip_i32((tb * tx + 32) >> 6, -1024, 1023);
    let w1 = dist_scale >> 2;
    if w1 < -64 || w1 > 128 { return 32, 32; }
    return 64 - w1, w1;
}

fn h264_b_blend_uni_plane(
    dst:      u8[:],
    d_off:    i64,
    d_str:    i64,
    src:      const u8[:],
    w:        i64,
    h:        i64,
    weighted: bool,
    log_wd:   i32,
    wt:       i32,
    off:      i32,
) {
    if !weighted {
        for r in h {
            for c in w { dst[d_off + r * d_str + c] = src[r * w + c]; }
        }
        return;
    }
    let bias:   i32 = if log_wd >= 1 { (1 as! i32) << ((log_wd - 1) as! u32) } else { 0 };
    let sh_amt: u32 = log_wd as! u32;
    for r in h {
        for c in w {
            let p: i32 = src[r * w + c];
            let v = if log_wd >= 1 { ((p * wt + bias) >> sh_amt) + off } else { p * wt + off };
            dst[d_off + r * d_str + c] = clamp_u8(v);
        }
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
    if !weighted {
        for r in h {
            for c in w {
                let p0: i32 = s0[r * w + c];
                let p1: i32 = s1[r * w + c];
                dst[d_off + r * d_str + c] = ((p0 + p1 + 1) >> 1) as! u8;
            }
        }
        return;
    }
    let bias:   i32 = (1 as! i32) << (log_wd as! u32);
    let sh_amt: u32 = (log_wd + 1) as! u32;
    let off_comb = (o0 + o1 + 1) >> 1;
    for r in h {
        for c in w {
            let p0: i32 = s0[r * w + c];
            let p1: i32 = s1[r * w + c];
            let v = ((p0 * w0 + p1 * w1 + bias) >> sh_amt) + off_comb;
            dst[d_off + r * d_str + c] = clamp_u8(v);
        }
    }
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
    for dy in bh {
        let row = (gy + dy) * s4;
        for dx in bw {
            let p = row + gx + dx;
            if p >= 0 && p < grid.len { grid[p] = mv; }
        }
    }
}

fn h264_b_blend_weighted_rect(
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
    use0:    bool,
    s1:      i32,
    mv1:     H264Mv,
    use1:    bool,
) -> bool {
    var p0y: u8[256] = [0; 256];
    var p0u: u8[64]  = [0; 64];
    var p0v: u8[64]  = [0; 64];
    var p1y: u8[256] = [0; 256];
    var p1u: u8[64]  = [0; 64];
    var p1v: u8[64]  = [0; 64];
    if use0 && !h264_b_mc_slot_scratch(dpb, s0, gx, gy, bw, bh, mv0, p0y[..], p0u[..], p0v[..]) { return false; }
    if use1 && !h264_b_mc_slot_scratch(dpb, s1, gx, gy, bw, bh, mv1, p1y[..], p1u[..], p1v[..]) { return false; }

    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    let w = bw * 4;
    let h = bh * 4;
    let cw = bw * 2;
    let ch = bh * 2;

    if use0 && use1 {
        let impl_w = !sh.has_explicit_weights && pps.weighted_bipred_idc == 2;
        let expl_w = sh.has_explicit_weights;
        var wy0:  i32 = 1;
        var wy1:  i32 = 1;
        var oy0:  i32 = 0;
        var oy1:  i32 = 0;
        var wcb0: i32 = 1;
        var wcb1: i32 = 1;
        var ocb0: i32 = 0;
        var ocb1: i32 = 0;
        var wcr0: i32 = 1;
        var wcr1: i32 = 1;
        var ocr0: i32 = 0;
        var ocr1: i32 = 0;
        var y_wd: i32 = 0;
        var c_wd: i32 = 0;

        if expl_w {
            let wp0 = sh.l0_weights[mv0.ref_idx];
            let wp1 = sh.l1_weights[mv1.ref_idx];
            wy0 = wp0.luma_w;
            oy0 = wp0.luma_o;
            wy1 = wp1.luma_w;
            oy1 = wp1.luma_o;
            wcb0 = wp0.cb_w;
            ocb0 = wp0.cb_o;
            wcb1 = wp1.cb_w;
            ocb1 = wp1.cb_o;
            wcr0 = wp0.cr_w;
            ocr0 = wp0.cr_o;
            wcr1 = wp1.cr_w;
            ocr1 = wp1.cr_o;
            y_wd = sh.luma_log2_denom;
            c_wd = sh.chroma_log2_denom;
        } else if impl_w {
            wy0, wy1 = h264_b_implicit_weights(dpb, cur_poc, s0, s1);
            wcb0 = wy0;
            wcb1 = wy1;
            wcr0 = wy0;
            wcr1 = wy1;
            y_wd = 5;
            c_wd = 5;
        }
        let weighted = expl_w || impl_w;
        h264_b_blend_bi_plane(ctx.y[..], y_off, ctx.y_stride, p0y[..], p1y[..], w, h, weighted, y_wd, wy0, oy0, wy1, oy1);
        h264_b_blend_bi_plane(ctx.u[..], c_off, ctx.c_stride, p0u[..], p1u[..], cw, ch, weighted, c_wd, wcb0, ocb0, wcb1, ocb1);
        h264_b_blend_bi_plane(ctx.v[..], c_off, ctx.c_stride, p0v[..], p1v[..], cw, ch, weighted, c_wd, wcr0, ocr0, wcr1, ocr1);
        return true;
    }

    let wp = if use0 { sh.l0_weights[mv0.ref_idx] } else { sh.l1_weights[mv1.ref_idx] };
    if use0 {
        h264_b_blend_uni_plane(ctx.y[..], y_off, ctx.y_stride, p0y[..], w, h, sh.has_explicit_weights, sh.luma_log2_denom, wp.luma_w, wp.luma_o);
        h264_b_blend_uni_plane(ctx.u[..], c_off, ctx.c_stride, p0u[..], cw, ch, sh.has_explicit_weights, sh.chroma_log2_denom, wp.cb_w, wp.cb_o);
        h264_b_blend_uni_plane(ctx.v[..], c_off, ctx.c_stride, p0v[..], cw, ch, sh.has_explicit_weights, sh.chroma_log2_denom, wp.cr_w, wp.cr_o);
    } else {
        h264_b_blend_uni_plane(ctx.y[..], y_off, ctx.y_stride, p1y[..], w, h, sh.has_explicit_weights, sh.luma_log2_denom, wp.luma_w, wp.luma_o);
        h264_b_blend_uni_plane(ctx.u[..], c_off, ctx.c_stride, p1u[..], cw, ch, sh.has_explicit_weights, sh.chroma_log2_denom, wp.cb_w, wp.cb_o);
        h264_b_blend_uni_plane(ctx.v[..], c_off, ctx.c_stride, p1v[..], cw, ch, sh.has_explicit_weights, sh.chroma_log2_denom, wp.cr_w, wp.cr_o);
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
    if use0 {
        let i0: i64 = mv0.ref_idx;
        guard i0 >= 0 && i0 < dpb.l0_len && i0 < 16 else { return false; }
        s0 = dpb.l0_list[i0];
        r0 = h264_b_make_mv(mv0.x, mv0.y, mv0.ref_idx, s0, dpb);
    }
    if use1 {
        let i1: i64 = mv1.ref_idx;
        guard i1 >= 0 && i1 < dpb.l1_len && i1 < 16 else { return false; }
        s1 = dpb.l1_list[i1];
        r1 = h264_b_make_mv(mv1.x, mv1.y, mv1.ref_idx, s1, dpb);
    }
    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, gx, gy, bw, bh, r0);
    if record_l1 { h264_b_store_mv_rect(mv_l1, ctx.mb_w, gx, gy, bw, bh, r1); }

    if use0 && !use1 && !sh.has_explicit_weights {
        return h264_apply_mv_mc_rect(ctx, dpb, gx, gy, bw, bh, r0);
    }
    return h264_b_blend_weighted_rect(ctx, dpb, pps, sh, cur_poc, gx, gy, bw, bh, s0, r0, use0, s1, r1, use1);
}

fn h264_weight_plane_inplace(plane: u8[:], off: i64, str: i64, w: i64, h: i64, log_wd: i32, wt: i32, bias_off: i32) {
    let bias:   i32 = if log_wd >= 1 { (1 as! i32) << ((log_wd - 1) as! u32) } else { 0 };
    let sh_amt: u32 = log_wd as! u32;
    for r in h {
        let ro = off + r * str;
        for c in w {
            let p: i32 = plane[ro + c];
            let v = if log_wd >= 1 { ((p * wt + bias) >> sh_amt) + bias_off } else { p * wt + bias_off };
            plane[ro + c] = clamp_u8(v);
        }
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
    let wp = sh.l0_weights[ri];
    let y_off = (gy * 4) * ctx.y_stride + gx * 4;
    let c_off = (gy * 2) * ctx.c_stride + gx * 2;
    h264_weight_plane_inplace(ctx.y[..], y_off, ctx.y_stride, bw * 4, bh * 4, sh.luma_log2_denom, wp.luma_w, wp.luma_o);
    h264_weight_plane_inplace(ctx.u[..], c_off, ctx.c_stride, bw * 2, bh * 2, sh.chroma_log2_denom, wp.cb_w, wp.cb_o);
    h264_weight_plane_inplace(ctx.v[..], c_off, ctx.c_stride, bw * 2, bh * 2, sh.chroma_log2_denom, wp.cr_w, wp.cr_o);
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
    guard nb_idx < ctx.mb_slice_id.len else { return false; }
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
    let mb_x = if nx < 0 { -1 } else { nx / 4 };
    let mb_y = if ny < 0 { -1 } else { ny / 4 };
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
    let cur_mb_x = gx / 4;
    let cur_mb_y = gy / 4;
    let cur_z = h264_zorder_4x4(gx & 3, gy & 3);

    let mva, av_a = h264_b_read_mv_nb(ctx, list_grid, gx - 1, gy, cur_mb_x, cur_mb_y, cur_z, slice_id);
    let mvb, av_b = h264_b_read_mv_nb(ctx, list_grid, gx, gy - 1, cur_mb_x, cur_mb_y, cur_z, slice_id);
    var mvc, av_c = h264_b_read_mv_nb(ctx, list_grid, gx + bw, gy - 1, cur_mb_x, cur_mb_y, cur_z, slice_id);
    if !av_c {
        mvc, av_c = h264_b_read_mv_nb(ctx, list_grid, gx - 1, gy - 1, cur_mb_x, cur_mb_y, cur_z, slice_id);
    }

    let dx, dy, d_ok = h264_mvp_directional(part_tag, cur_ref, mva, av_a, mvb, av_b, mvc, av_c);
    if d_ok { return dx, dy; }
    if av_a && !av_b && !av_c { return mva.x, mva.y; }

    let ma = av_a && mva.ref_idx == cur_ref;
    let mb = av_b && mvb.ref_idx == cur_ref;
    let mc = av_c && mvc.ref_idx == cur_ref;
    if ma && !mb && !mc { return mva.x, mva.y; }
    if !ma && mb && !mc { return mvb.x, mvb.y; }
    if !ma && !mb && mc { return mvc.x, mvc.y; }

    let mx = h264_median3_i32(mva.x, mvb.x, mvc.x) as! i16;
    let my = h264_median3_i32(mva.y, mvb.y, mvc.y) as! i16;
    return mx, my;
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
    if col_slot < 0 || dpb.slots[col_slot].is_long { return false; }
    let cm = h264_dpb_col_mv_at(dpb, col_slot, col_gx, col_gy);
    if cm.ref_idx != 0 { return false; }
    return cm.x >= -1 && cm.x <= 1 && cm.y >= -1 && cm.y <= 1;
}

fn h264_b_temporal_find_l0(dpb: const H264Dpb&, uid: i32) -> i8 {
    for k in dpb.l0_len {
        let s = dpb.l0_list[k];
        if s >= 0 && dpb.slots[s].uid == uid { return k as! i8; }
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
    if col_slot < 0 || cm.ref_uid < 0 {
        return H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 }, H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
    }
    let r0 = h264_b_temporal_find_l0(dpb, cm.ref_uid);
    let r0_slot = dpb.l0_list[r0];
    let poc_col = dpb.slots[col_slot].poc;
    let poc_0 = if r0_slot >= 0 { dpb.slots[r0_slot].poc } else { cm.ref_poc };
    if (r0_slot >= 0 && dpb.slots[r0_slot].is_long) || poc_col == poc_0 {
        return H264Mv { x: cm.x, y: cm.y, ref_idx: r0, ref_id: -1 }, H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
    }

    let tb = h264_b_clip_i32(cur_poc - poc_0, -128, 127);
    let td = h264_b_clip_i32(poc_col - poc_0, -128, 127);
    if td == 0 {
        return H264Mv { x: cm.x, y: cm.y, ref_idx: r0, ref_id: -1 }, H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: -1 };
    }
    let tx: i32 = (16384 + (h264_b_abs_i32(td) / 2)) / td;
    let dist_scale = h264_b_clip_i32((tb * tx + 32) >> 6, -1024, 1023);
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
    let sbase = if sh.direct_spatial_mv_pred {
        h264_b_spatial_direct_base(ctx, ctx.mv_grid[..], mv_l1, mb_x, mb_y, slice_id)
    } else {
        H264BDirectBase {}
    };
    for sb in 4 {
        if !h264_b_direct_sub8x8(ctx, dpb, pps, sh, cur_poc, sbase, mb_x, mb_y, sb, direct_8x8_inf, mv_l1) {
            return false;
        }
    }
    return true;
}
