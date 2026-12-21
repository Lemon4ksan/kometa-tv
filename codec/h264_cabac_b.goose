// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 CABAC B-slice macroblock & slice decoder (Section 7.3.5, 9.3).
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

// List masks per partition (`1 = L0`, `2 = L1`, `3 = Bi`) for `mb_type` 0..21 in B slices.
const H264_B_PART0_MASK: i32[22] = [0, 1, 2, 3, 1, 1, 2, 2, 1, 1, 2, 2, 1, 1, 2, 2, 3, 3, 3, 3, 3, 3];
const H264_B_PART1_MASK: i32[22] = [0, 0, 0, 0, 1, 1, 2, 2, 2, 2, 1, 1, 3, 3, 3, 3, 1, 1, 2, 2, 3, 3];

// Sub-macroblock properties for `sub_mb_type` 0..12 in `B_8x8` macroblocks.
const H264_B_SUB_MASK: i32[13] = [0, 1, 2, 3, 1, 1, 2, 2, 3, 3, 1, 2, 3];
const H264_B_SUB_BW:   i64[13] = [2, 2, 2, 2, 2, 1, 2, 1, 2, 1, 1, 1, 1];
const H264_B_SUB_BH:   i64[13] = [2, 2, 2, 2, 1, 2, 1, 2, 1, 2, 1, 1, 1];

checkfree inline fn h264_b_part_tag(bw: i64, bh: i64, p: i64) -> i32 {
    if bw == bh { return H264_PART_OTHER; }
    if bw == 4 { return if p == 0 { H264_PART_16X8_TOP } else { H264_PART_16X8_BOT }; }
    return if p == 0 { H264_PART_8X16_L } else { H264_PART_8X16_R };
}

checkfree inline fn h264_b_part_coords_out(
    mb_x:    i64,
    mb_y:    i64,
    bw:      i64,
    bh:      i64,
    p:       i64,
    gx_out:  i64&,
    gy_out:  i64&,
    tag_out: i32&,
) {
    let px: i64 = if p != 0 && bw == 2 { 2 } else { 0 };
    let py: i64 = if p != 0 && bh == 2 { 2 } else { 0 };
    gx_out = mb_x * 4 + px;
    gy_out = mb_y * 4 + py;
    tag_out = h264_b_part_tag(bw, bh, p);
}

fn h264_cabac_b_read_split_refs(
    c:           H264Cabac&,
    ctx:         H264FrameView&,
    rbsp:        const u8[:],
    active_refs: i32,
    masks:       const i32[:],
    n_parts:     i64,
    mb_x:        i64,
    mb_y:        i64,
    bw:          i64,
    bh:          i64,
    slice_id:    i32,
    is_l1:       bool,
    refs:        i8[:],
) -> bool {
    let list_bit: i32 = if is_l1 { 2 } else { 1 };
    guard n_parts >= 0 && n_parts <= masks.len && n_parts <= refs.len else { return false; }
    for p in n_parts {
        var gx:  i64 = 0;
        var gy:  i64 = 0;
        var tag: i32 = 0;
        h264_b_part_coords_out(mb_x, mb_y, bw, bh, p, gx, gy, tag);
        if (masks[p] & list_bit) != 0 {
            refs[p] = h264_cabac_read_part_ref_list(c, ctx, rbsp, active_refs, gx, gy, bw, bh, slice_id, is_l1);
        } else {
            refs[p] = -1;
            h264_cabac_set_mv_rect_ctx(ctx, gx, gy, bw, bh, is_l1, false, false, 0, 0);
        }
    }
    return !c.overread;
}

fn h264_cabac_b_read_one_list_mv(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    ref_i:    i8,
    part_tag: i32,
    slice_id: i32,
    is_l1:    bool,
    dst_grid: H264Mv[:],
    out_mv:   H264Mv&,
) -> bool {
    var mvd_x: i32 = 0;
    var mvd_y: i32 = 0;
    h264_cabac_read_part_mvd(c, ctx, rbsp, gx, gy, bw, bh, ref_i > 0, slice_id, is_l1, mvd_x, mvd_y);
    if c.overread { return false; }

    let list_len = if is_l1 { dpb.l1_len } else { dpb.l0_len };
    let ri: i64 = ref_i;
    guard ri >= 0 && ri < list_len && ri < 16 && ri < dpb.l0_list.len && ri < dpb.l1_list.len else { return false; }
    let slot: i64 = if is_l1 { dpb.l1_list[ri] } else { dpb.l0_list[ri] };
    guard slot >= 0 && slot < 17 && slot < dpb.slots.len else { return false; }

    var pmx: i16 = 0;
    var pmy: i16 = 0;
    h264_b_predict_mv_xy(ctx, dst_grid, gx, gy, bw, ref_i, part_tag, slice_id, pmx, pmy);
    out_mv = H264Mv {
        x:       (pmx + (mvd_x as! i16)),
        y:       (pmy + (mvd_y as! i16)),
        ref_idx: ref_i,
        ref_id:  dpb.slots[slot].uid,
    };
    h264_b_store_mv_rect(dst_grid, ctx.mb_w, gx, gy, bw, bh, out_mv);
    return true;
}

fn h264_cabac_b_read_split_mvds(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    masks:    const i32[:],
    refs:     const i8[:],
    n_parts:  i64,
    mb_x:     i64,
    mb_y:     i64,
    bw:       i64,
    bh:       i64,
    slice_id: i32,
    is_l1:    bool,
    dst_grid: H264Mv[:],
    out_mvs:  H264Mv[:],
) -> bool {
    let list_bit: i32 = if is_l1 { 2 } else { 1 };
    guard n_parts >= 0 && n_parts <= masks.len && n_parts <= refs.len && n_parts <= out_mvs.len else { return false; }
    for p in n_parts {
        var gx:  i64 = 0;
        var gy:  i64 = 0;
        var tag: i32 = 0;
        h264_b_part_coords_out(mb_x, mb_y, bw, bh, p, gx, gy, tag);
        if (masks[p] & list_bit) != 0 {
            var mv = H264Mv {};
            if !h264_cabac_b_read_one_list_mv(
                c, ctx, dpb, rbsp, gx, gy, bw, bh, refs[p], tag, slice_id, is_l1, dst_grid, mv,
            ) {
                return false;
            }
            out_mvs[p] = mv;
        } else {
            out_mvs[p] = H264Mv {};
            h264_b_store_mv_rect(dst_grid, ctx.mb_w, gx, gy, bw, bh, out_mvs[p]);
        }
    }
    return true;
}

checkfree inline fn h264_b_split_geom_out(mt: i32, n_out: i64&, bw_out: i64&, bh_out: i64&) {
    n_out = if mt <= 3 { 1 } else { 2 };
    bw_out = if mt >= 4 && (mt & 1) == 1 { 2 } else { 4 };
    bh_out = if mt >= 4 && (mt & 1) == 0 { 2 } else { 4 };
}

fn h264_cabac_decode_b_16_or_split(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    cur_poc:  i32,
    mb_x:     i64,
    mb_y:     i64,
    mt:       i32,
    slice_id: i32,
    mv_l1:    H264Mv[:],
) -> bool {
    guard mt >= 0 && mt <= 21 else { return false; }
    var n_parts: i64 = 1;
    var bw:      i64 = 4;
    var bh:      i64 = 4;
    h264_b_split_geom_out(mt, n_parts, bw, bh);
    guard n_parts >= 1 && n_parts <= 2 else { return false; }
    let masks: i32[2] = [H264_B_PART0_MASK[mt], H264_B_PART1_MASK[mt]];

    var r0: i8[2] = [-1; 2];
    var r1: i8[2] = [-1; 2];
    if !h264_cabac_b_read_split_refs(c, ctx, rbsp, sh.num_ref_l0_active, masks[..], n_parts, mb_x, mb_y, bw, bh, slice_id, false, r0[..]) {
        return false;
    }
    if !h264_cabac_b_read_split_refs(c, ctx, rbsp, sh.num_ref_l1_active, masks[..], n_parts, mb_x, mb_y, bw, bh, slice_id, true, r1[..]) {
        return false;
    }

    var mv0: H264Mv[2] = [H264Mv {}; 2];
    var mv1: H264Mv[2] = [H264Mv {}; 2];
    if !h264_cabac_b_read_split_mvds(c, ctx, dpb, rbsp, masks[..], r0[..], n_parts, mb_x, mb_y, bw, bh, slice_id, false, ctx.mv_grid[..], mv0[..]) {
        return false;
    }
    if !h264_cabac_b_read_split_mvds(c, ctx, dpb, rbsp, masks[..], r1[..], n_parts, mb_x, mb_y, bw, bh, slice_id, true, mv_l1, mv1[..]) {
        return false;
    }

    var parts: H264McPart[2] = [H264McPart {}; 2];
    for p in n_parts {
        guard p < 2 else { return false; }
        var gx:  i64 = 0;
        var gy:  i64 = 0;
        var tag: i32 = 0;
        h264_b_part_coords_out(mb_x, mb_y, bw, bh, p, gx, gy, tag);
        let u0 = (masks[p] & 1) != 0;
        let u1 = (masks[p] & 2) != 0;
        parts[p] = H264McPart { gx: gx, gy: gy, bw: bw, bh: bh, mv0: mv0[p], mv1: mv1[p], use0: u0, use1: u1 };
    }
    return h264_apply_mv_batch(ctx, dpb, pps, sh, cur_poc, parts[..], n_parts, mv_l1, true);
}

checkfree inline fn h264_b_sub_part_xy_out(
    mb_x:   i64,
    mb_y:   i64,
    sb:     i64,
    bw:     i64,
    bh:     i64,
    sp:     i64,
    gx_out: i64&,
    gy_out: i64&,
) {
    let sb_x = mb_x * 4 + (sb & 1) * 2;
    let sb_y = mb_y * 4 + (sb >> 1) * 2;
    let ox = if bw == 1 { sp & 1 } else { 0 };
    let oy = if bh == 1 { if bw == 2 { sp } else { sp >> 1 } } else { 0 };
    gx_out = sb_x + ox;
    gy_out = sb_y + oy;
}

fn h264_cabac_b_read_8x8_refs(
    c:           H264Cabac&,
    ctx:         H264FrameView&,
    rbsp:        const u8[:],
    active_refs: i32,
    sub_types:   const i32[:],
    mb_x:        i64,
    mb_y:        i64,
    slice_id:    i32,
    is_l1:       bool,
    refs:        i8[:],
) -> bool {
    guard sub_types.len >= 4 && refs.len >= 4 else { return false; }
    let list_bit: i32 = if is_l1 { 2 } else { 1 };
    for sb in 4 {
        let st = sub_types[sb];
        guard st >= 0 && st < 13 else { return false; }
        let gx = mb_x * 4 + (sb & 1) * 2;
        let gy = mb_y * 4 + (sb >> 1) * 2;
        if st != 0 && (H264_B_SUB_MASK[st] & list_bit) != 0 {
            refs[sb] = h264_cabac_read_part_ref_list(c, ctx, rbsp, active_refs, gx, gy, 2, 2, slice_id, is_l1);
        } else {
            refs[sb] = -1;
            h264_cabac_set_mv_rect_ctx(ctx, gx, gy, 2, 2, is_l1, false, false, 0, 0);
        }
    }
    return !c.overread;
}

checkfree inline fn h264_b_sub_geom_out(
    st:       i32,
    mask_out: i32&,
    bw_out:   i64&,
    bh_out:   i64&,
    nsub_out: i64&,
) -> bool {
    guard st >= 0 && st < 13 else {
        mask_out = 0;
        bw_out = 1;
        bh_out = 1;
        nsub_out = 0;
        return false;
    }
    let bw = H264_B_SUB_BW[st];
    let bh = H264_B_SUB_BH[st];
    let n_sub: i64 = if bw > 0 && bh > 0 { 4 / (bw * bh) } else { 0 };
    mask_out = H264_B_SUB_MASK[st];
    bw_out = bw;
    bh_out = bh;
    nsub_out = n_sub;
    return n_sub > 0 && n_sub <= 4;
}

fn h264_cabac_b_read_sub_mvds(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    mb_x:     i64,
    mb_y:     i64,
    sb:       i64,
    bw:       i64,
    bh:       i64,
    n_sub:    i64,
    ref_i:    i8,
    slice_id: i32,
    is_l1:    bool,
    dst_grid: H264Mv[:],
    out_mvs:  H264Mv[:],
) -> bool {
    guard sb >= 0 && sb < 4 && n_sub >= 0 && n_sub <= 4 && out_mvs.len >= 16 else { return false; }
    for sp in n_sub {
        var gx: i64 = 0;
        var gy: i64 = 0;
        h264_b_sub_part_xy_out(mb_x, mb_y, sb, bw, bh, sp, gx, gy);
        var mv = H264Mv {};
        if !h264_cabac_b_read_one_list_mv(
            c, ctx, dpb, rbsp, gx, gy, bw, bh, ref_i, H264_PART_OTHER, slice_id, is_l1, dst_grid, mv,
        ) {
            return false;
        }
        out_mvs[sb * 4 + sp] = mv;
    }
    return true;
}

fn h264_cabac_b_read_8x8_mvds(
    c:         H264Cabac&,
    ctx:       H264FrameView&,
    dpb:       H264DpbView&,
    rbsp:      const u8[:],
    sub_types: const i32[:],
    refs:      const i8[:],
    mb_x:      i64,
    mb_y:      i64,
    slice_id:  i32,
    is_l1:     bool,
    dst_grid:  H264Mv[:],
    out_mvs:   H264Mv[:],
) -> bool {
    guard sub_types.len >= 4 && refs.len >= 4 && out_mvs.len >= 16 else { return false; }
    let list_bit: i32 = if is_l1 { 2 } else { 1 };
    for sb in 4 {
        let st = sub_types[sb];
        if st == 0 { continue; }
        var mask:  i32 = 0;
        var bw:    i64 = 1;
        var bh:    i64 = 1;
        var n_sub: i64 = 0;
        if !h264_b_sub_geom_out(st, mask, bw, bh, n_sub) { return false; }
        let gx0 = mb_x * 4 + (sb & 1) * 2;
        let gy0 = mb_y * 4 + (sb >> 1) * 2;
        if (mask & list_bit) == 0 {
            h264_b_store_mv_rect(dst_grid, ctx.mb_w, gx0, gy0, 2, 2, H264Mv {});
            continue;
        }
        if !h264_cabac_b_read_sub_mvds(
            c, ctx, dpb, rbsp, mb_x, mb_y, sb, bw, bh, n_sub, refs[sb], slice_id, is_l1, dst_grid, out_mvs,
        ) {
            return false;
        }
    }
    return true;
}

fn h264_cabac_b_init_direct_8x8(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    sub_types:      const i32[:],
    mb_x:           i64,
    mb_y:           i64,
    slice_id:       i32,
    direct_8x8_inf: bool,
    mv_l1:          H264Mv[:],
) -> bool {
    guard sub_types.len >= 4 else { return false; }
    var has_dir = false;
    var all_dir = true;
    for sb in 4 {
        if sub_types[sb] == 0 { has_dir = true; } else { all_dir = false; }
    }
    if !has_dir { return true; }
    if all_dir {
        return h264_b_direct_mb(ctx, dpb, pps, sh, cur_poc, mb_x, mb_y, slice_id, direct_8x8_inf, mv_l1);
    }
    let sbase = if sh.direct_spatial_mv_pred {
        h264_b_spatial_direct_base(ctx, ctx.mv_grid[..], mv_l1, mb_x, mb_y, slice_id)
    } else {
        H264BDirectBase {}
    };
    for sb in 4 {
        if sub_types[sb] == 0 {
            if !h264_b_direct_sub8x8(ctx, dpb, pps, sh, cur_poc, sbase, mb_x, mb_y, sb, direct_8x8_inf, mv_l1) {
                return false;
            }
        }
    }
    return true;
}

fn h264_cabac_b_collect_sub(
    mb_x:    i64,
    mb_y:    i64,
    sb:      i64,
    st:      i32,
    mv0:     const H264Mv[:],
    mv1:     const H264Mv[:],
    parts:   H264McPart[:],
    n_parts: i64&,
) -> bool {
    if st == 0 { return true; }
    var mask:  i32 = 0;
    var bw:    i64 = 1;
    var bh:    i64 = 1;
    var n_sub: i64 = 0;
    let ok = h264_b_sub_geom_out(st, mask, bw, bh, n_sub);
    guard ok && sb >= 0 && sb < 4 && n_sub >= 0 && n_sub <= 4 && mv0.len >= 16 && mv1.len >= 16 else {
        return false;
    }
    let u0 = (mask & 1) != 0;
    let u1 = (mask & 2) != 0;
    for sp in n_sub {
        var gx: i64 = 0;
        var gy: i64 = 0;
        h264_b_sub_part_xy_out(mb_x, mb_y, sb, bw, bh, sp, gx, gy);
        let np = n_parts;
        guard np >= 0 && np < parts.len else { return false; }
        parts[np] = H264McPart {
            gx:  gx, gy: gy, bw: bw, bh: bh,
            mv0: mv0[sb * 4 + sp], mv1: mv1[sb * 4 + sp], use0: u0, use1: u1,
        };
        n_parts = np + 1;
    }
    return true;
}

fn h264_cabac_b_read_sub_types(
    c:              H264Cabac&,
    rbsp:           const u8[:],
    direct_8x8_inf: bool,
    sub_types:      i32[:],
    no_sub_8x8:     bool&,
) -> bool {
    guard sub_types.len >= 4 else { return false; }
    no_sub_8x8 = true;
    for sb in 4 {
        let st = h264_cabac_dec_sub_mb_type_b(c, rbsp);
        sub_types[sb] = st;
        guard !c.overread && st >= 0 && st <= 12 else { return false; }
        let ok_sub = (st >= 1 && st <= 3) || (st == 0 && direct_8x8_inf);
        if !ok_sub { no_sub_8x8 = false; }
    }
    return true;
}

fn h264_cabac_decode_b_8x8(
    c:              H264Cabac&,
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    rbsp:           const u8[:],
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    direct_8x8_inf: bool,
    mb_x:           i64,
    mb_y:           i64,
    slice_id:       i32,
    mv_l1:          H264Mv[:],
    no_sub_8x8:     bool&,
) -> bool {
    var sub_types: i32[4] = [0; 4];
    if !h264_cabac_b_read_sub_types(c, rbsp, direct_8x8_inf, sub_types[..], no_sub_8x8) { return false; }
    var r0: i8[4] = [-1; 4];
    var r1: i8[4] = [-1; 4];
    if !h264_cabac_b_read_8x8_refs(c, ctx, rbsp, sh.num_ref_l0_active, sub_types[..], mb_x, mb_y, slice_id, false, r0[..]) {
        return false;
    }
    if !h264_cabac_b_read_8x8_refs(c, ctx, rbsp, sh.num_ref_l1_active, sub_types[..], mb_x, mb_y, slice_id, true, r1[..]) {
        return false;
    }
    if !h264_cabac_b_init_direct_8x8(ctx, dpb, pps, sh, cur_poc, sub_types[..], mb_x, mb_y, slice_id, direct_8x8_inf, mv_l1) {
        return false;
    }

    var mv0: H264Mv[16] = [H264Mv {}; 16];
    var mv1: H264Mv[16] = [H264Mv {}; 16];
    if !h264_cabac_b_read_8x8_mvds(c, ctx, dpb, rbsp, sub_types[..], r0[..], mb_x, mb_y, slice_id, false, ctx.mv_grid[..], mv0[..]) {
        return false;
    }
    if !h264_cabac_b_read_8x8_mvds(c, ctx, dpb, rbsp, sub_types[..], r1[..], mb_x, mb_y, slice_id, true, mv_l1, mv1[..]) {
        return false;
    }

    var parts:   H264McPart[16] = [H264McPart {}; 16];
    var n_parts: i64            = 0;
    for sb in 4 {
        if !h264_cabac_b_collect_sub(mb_x, mb_y, sb, sub_types[sb], mv0[..], mv1[..], parts[..], n_parts) {
            return false;
        }
    }
    if n_parts == 0 { return true; }
    return h264_apply_mv_batch(ctx, dpb, pps, sh, cur_poc, parts[..], n_parts, mv_l1, true);
}

fn h264_cabac_b_skip_mb(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    direct_8x8_inf: bool,
    mb_x:           i64,
    mb_y:           i64,
    slice_id:       i32,
    qp_y:           i32,
    mv_l1:          H264Mv[:],
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    if !h264_cabac_set_skip_flags_cbfs(ctx, mb_idx, slice_id, true) { return false; }
    ctx.prev_qp_delta_nz = false;
    h264_cabac_zero_mb_mvd_ctx(ctx, mb_x, mb_y, true);

    var mv_uniform = false;
    if !h264_b_direct_mb_ex(ctx, dpb, pps, sh, cur_poc, mb_x, mb_y, slice_id, direct_8x8_inf, mv_l1, mv_uniform) {
        return false;
    }
    h264_set_inter_skip_mb_meta(ctx, mb_x, mb_y, slice_id, qp_y, pps, sh, mv_uniform);
    return true;
}

fn h264_cabac_set_b_inter_flags(
    ctx:      H264FrameView&,
    mb_idx:   i64,
    slice_id: i32,
    is_dir:   bool,
) -> bool {
    guard mb_idx >= 0 && mb_idx < ctx.mb_slice_id.len && mb_idx < ctx.mb_skip.len && mb_idx < ctx.mb_is_i4x4.len
        && mb_idx < ctx.mb_is_i16.len && mb_idx < ctx.mb_is_ipcm.len && mb_idx < ctx.mb_is_b_dir.len else {
        return false;
    }
    ctx.mb_slice_id[mb_idx] = slice_id;
    ctx.mb_skip[mb_idx] = false;
    ctx.mb_is_i4x4[mb_idx] = false;
    ctx.mb_is_i16[mb_idx] = false;
    ctx.mb_is_ipcm[mb_idx] = false;
    ctx.mb_is_b_dir[mb_idx] = is_dir;
    return true;
}

fn h264_cabac_decode_b_inter_mb(
    c:              H264Cabac&,
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    rbsp:           const u8[:],
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    direct_8x8_inf: bool,
    mb_x:           i64,
    mb_y:           i64,
    mt:             i32,
    slice_id:       i32,
    qp_y:           i32&,
    mv_l1:          H264Mv[:],
) -> bool {
    guard mt >= 0 && mt <= 22 else { return false; }
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    if !h264_cabac_set_b_inter_flags(ctx, mb_idx, slice_id, mt == 0) { return false; }

    var no_sub_8x8 = true;
    var mv_uniform = false;
    var mc_ok = false;
    if mt == 0 {
        no_sub_8x8 = direct_8x8_inf;
        h264_cabac_zero_mb_mvd_ctx(ctx, mb_x, mb_y, true);
        mc_ok = h264_b_direct_mb_ex(ctx, dpb, pps, sh, cur_poc, mb_x, mb_y, slice_id, direct_8x8_inf, mv_l1, mv_uniform);
    } else if mt <= 21 {
        mv_uniform = mt <= 3;
        mc_ok = h264_cabac_decode_b_16_or_split(c, ctx, dpb, rbsp, pps, sh, cur_poc, mb_x, mb_y, mt, slice_id, mv_l1);
    } else {
        mc_ok = h264_cabac_decode_b_8x8(c, ctx, dpb, rbsp, pps, sh, cur_poc, direct_8x8_inf, mb_x, mb_y, slice_id, mv_l1, no_sub_8x8);
    }
    if !mc_ok { return false; }
    if !h264_cabac_finish_inter_res(c, ctx, rbsp, pps, sh, mb_x, mb_y, slice_id, no_sub_8x8, qp_y) { return false; }
    if mv_uniform { h264_mark_mb_mv_uniform(ctx, mb_x, mb_y); }
    return true;
}

fn h264_cabac_decode_coded_b(
    c:              H264Cabac&,
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    rbsp:           const u8[:],
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    direct_8x8_inf: bool,
    mb_x:           i64,
    mb_y:           i64,
    na:             i64,
    nb:             i64,
    slice_id:       i32,
    qp_y:           i32&,
    mv_l1:          H264Mv[:],
) -> bool {
    let mt = h264_cabac_dec_mb_type_b(c, rbsp, h264_cabac_cond_mb_type_b(ctx, na), h264_cabac_cond_mb_type_b(ctx, nb));
    if c.overread { return false; }
    if mt >= 23 {
        let mb_idx = mb_y * ctx.mb_w + mb_x;
        guard mb_idx >= 0 && mb_idx < ctx.mb_is_b_dir.len else { return false; }
        ctx.mb_is_b_dir[mb_idx] = false;
        h264_b_store_mv_rect(mv_l1, ctx.mb_w, mb_x * 4, mb_y * 4, 4, 4, H264Mv {});
        return h264_decode_cabac_intra_mb(c, ctx, rbsp, pps, sh, mb_x, mb_y, mt - 23, slice_id, qp_y);
    }
    return h264_cabac_decode_b_inter_mb(
        c, ctx, dpb, rbsp, pps, sh, cur_poc, direct_8x8_inf, mb_x, mb_y, mt, slice_id, qp_y, mv_l1,
    );
}

fn h264_cabac_b_slice_step_xy(
    c:              H264Cabac&,
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    rbsp:           const u8[:],
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    direct_8x8_inf: bool,
    mb_x:           i64,
    mb_y:           i64,
    slice_id:       i32,
    qp_y:           i32&,
    mv_l1:          H264Mv[:],
    done:           bool&,
) -> bool {
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let skipped = h264_cabac_dec_mb_skip(c, rbsp, true, h264_cabac_cond_not_skip(ctx, na), h264_cabac_cond_not_skip(ctx, nb));
    if c.overread { return false; }

    let mb_ok = if skipped {
        h264_cabac_b_skip_mb(ctx, dpb, pps, sh, cur_poc, direct_8x8_inf, mb_x, mb_y, slice_id, qp_y, mv_l1)
    } else {
        h264_cabac_decode_coded_b(
            c, ctx, dpb, rbsp, pps, sh, cur_poc, direct_8x8_inf, mb_x, mb_y, na, nb, slice_id, qp_y, mv_l1,
        )
    };
    if !mb_ok { return false; }

    let term = h264_cabac_dec_term(c, rbsp);
    if c.overread { return false; }
    if term != 0 { done = true; }
    return true;
}

fn h264_cabac_b_slice_step(
    c:              H264Cabac&,
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    rbsp:           const u8[:],
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    direct_8x8_inf: bool,
    mb_addr:        i64,
    slice_id:       i32,
    qp_y:           i32&,
    mv_l1:          H264Mv[:],
    done:           bool&,
) -> bool {
    let mb_x = mb_addr % ctx.mb_w;
    let mb_y = mb_addr / ctx.mb_w;
    return h264_cabac_b_slice_step_xy(
        c, ctx, dpb, rbsp, pps, sh, cur_poc, direct_8x8_inf, mb_x, mb_y, slice_id, qp_y, mv_l1, done,
    );
}

checkfree inline fn h264_cabac_b_row_advance(
    ctx:   H264FrameView&,
    dpb:   const H264DpbView&,
    mv_l1: const H264Mv[:],
    mb_x:  i64&,
    mb_y:  i64&,
) {
    mb_x += 1;
    if mb_x != ctx.mb_w { return; }
    if ctx.mt_ctx_id >= 0 && ctx.mt_dst_buf >= 0 {
        h264_mt_commit_finished_row(ctx, dpb, mv_l1, true, mb_y);
    }
    mb_x = 0;
    mb_y += 1;
}

// Decodes all macroblocks of one CABAC B slice starting at `sh.first_mb_in_slice`.
checkfree fn h264_decode_cabac_b_slice(
    c:              H264Cabac&,
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    br:             const H264BitReader&,
    rbsp:           const u8[:],
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    direct_8x8_inf: bool,
    slice_id:       i32,
    mv_l1:          H264Mv[:],
    out_mbs:        i64&,
) -> bool {
    let total_mb = ctx.mb_w * ctx.mb_h;
    var mb_addr = sh.first_mb_in_slice;
    guard mb_addr >= 0 && mb_addr < total_mb && ctx.mb_w > 0 else { return false; }
    if !h264_cabac_init(c, rbsp, br.bit_pos >> 3, sh.slice_type, sh.cabac_init_idc, sh.slice_qp_y) { return false; }

    var qp_y = sh.slice_qp_y;
    var done = false;
    var mb_x = mb_addr % ctx.mb_w;
    var mb_y = mb_addr / ctx.mb_w;
    let want_col_zero = sh.direct_spatial_mv_pred && direct_8x8_inf;
    var col_mby: i64 = -1;
    while !done && mb_addr < total_mb {
        if ctx.mt_ctx_id >= 0 && mb_y != col_mby {
            if !h264_mt_ensure_col_rows_mode(ctx, dpb, mb_y, want_col_zero) { return false; }
            col_mby = mb_y;
        }
        if !h264_cabac_b_slice_step_xy(
            c, ctx, dpb, rbsp, pps, sh, cur_poc, direct_8x8_inf, mb_x, mb_y, slice_id, qp_y, mv_l1, done,
        ) {
            return false;
        }
        mb_addr += 1;
        h264_cabac_b_row_advance(ctx, dpb, mv_l1, mb_x, mb_y);
    }
    out_mbs = mb_addr - sh.first_mb_in_slice;
    return done;
}
