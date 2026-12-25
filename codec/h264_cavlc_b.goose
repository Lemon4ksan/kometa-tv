// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 7.3.5 & 9.1/9.2 CAVLC B-slice macroblock & slice decoder.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

fn h264_cavlc_b_read_split_refs(
    br:          H264BitReader&,
    rbsp:        const u8[:],
    active_refs: i32,
    masks:       const i32[:],
    n_parts:     i64,
    is_l1:       bool,
    refs:        i8[:],
) -> bool {
    let list_bit: i32 = if is_l1 { 2 } else { 1 };
    let max_ref = active_refs - 1;
    guard n_parts >= 0 && n_parts <= masks.len && n_parts <= refs.len else { return false; }
    for p in n_parts {
        if (masks[p] & list_bit) != 0 {
            let ri = h264_read_te(br, rbsp, max_ref);
            if br.overread || ri < 0 || ri >= active_refs { return false; }
            refs[p] = ri as! i8;
        } else {
            refs[p] = -1;
        }
    }
    return !br.overread;
}

fn h264_cavlc_b_read_one_list_mv(
    br:       H264BitReader&,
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
    let mvd_x = h264_br_read_se(br, rbsp);
    let mvd_y = h264_br_read_se(br, rbsp);
    if br.overread { return false; }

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

fn h264_cavlc_b_read_split_mvds(
    br:       H264BitReader&,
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
            if !h264_cavlc_b_read_one_list_mv(
                br, ctx, dpb, rbsp, gx, gy, bw, bh, refs[p], tag, slice_id, is_l1, dst_grid, mv,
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

fn h264_cavlc_decode_b_16_or_split(
    br:       H264BitReader&,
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
    guard mt >= 1 && mt <= 21 else { return false; }
    var n_parts: i64 = 1;
    var bw:      i64 = 4;
    var bh:      i64 = 4;
    h264_b_split_geom_out(mt, n_parts, bw, bh);
    guard n_parts >= 1 && n_parts <= 2 else { return false; }
    let masks: i32[2] = [H264_B_PART0_MASK[mt], H264_B_PART1_MASK[mt]];

    var r0: i8[2] = [-1; 2];
    var r1: i8[2] = [-1; 2];
    if !h264_cavlc_b_read_split_refs(br, rbsp, sh.num_ref_l0_active, masks[..], n_parts, false, r0[..]) {
        return false;
    }
    if !h264_cavlc_b_read_split_refs(br, rbsp, sh.num_ref_l1_active, masks[..], n_parts, true, r1[..]) {
        return false;
    }

    var mv0: H264Mv[2] = [H264Mv {}; 2];
    var mv1: H264Mv[2] = [H264Mv {}; 2];
    if !h264_cavlc_b_read_split_mvds(
        br, ctx, dpb, rbsp, masks[..], r0[..], n_parts, mb_x, mb_y, bw, bh, slice_id, false, ctx.mv_grid[..], mv0[..],
    ) {
        return false;
    }
    if !h264_cavlc_b_read_split_mvds(
        br, ctx, dpb, rbsp, masks[..], r1[..], n_parts, mb_x, mb_y, bw, bh, slice_id, true, mv_l1, mv1[..],
    ) {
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

fn h264_cavlc_b_read_sub_types(
    br:             H264BitReader&,
    rbsp:           const u8[:],
    direct_8x8_inf: bool,
    sub_types:      i32[:],
    no_sub_8x8:     bool&,
) -> bool {
    guard sub_types.len >= 4 else { return false; }
    no_sub_8x8 = true;
    for sb in 4 {
        let st = h264_br_read_ue(br, rbsp) as! i32;
        sub_types[sb] = st;
        guard !br.overread && st >= 0 && st <= 12 else { return false; }
        let ok_sub = (st >= 1 && st <= 3) || (st == 0 && direct_8x8_inf);
        if !ok_sub { no_sub_8x8 = false; }
    }
    return true;
}

fn h264_cavlc_b_read_8x8_refs(
    br:          H264BitReader&,
    rbsp:        const u8[:],
    active_refs: i32,
    sub_types:   const i32[:],
    is_l1:       bool,
    refs:        i8[:],
) -> bool {
    guard sub_types.len >= 4 && refs.len >= 4 else { return false; }
    let list_bit: i32 = if is_l1 { 2 } else { 1 };
    let max_ref = active_refs - 1;
    for sb in 4 {
        let st = sub_types[sb];
        guard st >= 0 && st < 13 else { return false; }
        if st != 0 && (H264_B_SUB_MASK[st] & list_bit) != 0 {
            let ri = h264_read_te(br, rbsp, max_ref);
            if br.overread || ri < 0 || ri >= active_refs { return false; }
            refs[sb] = ri as! i8;
        } else {
            refs[sb] = -1;
        }
    }
    return !br.overread;
}

fn h264_cavlc_b_read_sub_mvds(
    br:       H264BitReader&,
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
        if !h264_cavlc_b_read_one_list_mv(
            br, ctx, dpb, rbsp, gx, gy, bw, bh, ref_i, H264_PART_OTHER, slice_id, is_l1, dst_grid, mv,
        ) {
            return false;
        }
        out_mvs[sb * 4 + sp] = mv;
    }
    return true;
}

fn h264_cavlc_b_read_8x8_mvds(
    br:        H264BitReader&,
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
        if !h264_cavlc_b_read_sub_mvds(
            br, ctx, dpb, rbsp, mb_x, mb_y, sb, bw, bh, n_sub, refs[sb], slice_id, is_l1, dst_grid, out_mvs,
        ) {
            return false;
        }
    }
    return true;
}

fn h264_cavlc_decode_b_8x8(
    br:             H264BitReader&,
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
    if !h264_cavlc_b_read_sub_types(br, rbsp, direct_8x8_inf, sub_types[..], no_sub_8x8) { return false; }
    var r0: i8[4] = [-1; 4];
    var r1: i8[4] = [-1; 4];
    if !h264_cavlc_b_read_8x8_refs(br, rbsp, sh.num_ref_l0_active, sub_types[..], false, r0[..]) {
        return false;
    }
    if !h264_cavlc_b_read_8x8_refs(br, rbsp, sh.num_ref_l1_active, sub_types[..], true, r1[..]) {
        return false;
    }
    if !h264_cabac_b_init_direct_8x8(ctx, dpb, pps, sh, cur_poc, sub_types[..], mb_x, mb_y, slice_id, direct_8x8_inf, mv_l1) {
        return false;
    }

    var mv0: H264Mv[16] = [H264Mv {}; 16];
    var mv1: H264Mv[16] = [H264Mv {}; 16];
    if !h264_cavlc_b_read_8x8_mvds(br, ctx, dpb, rbsp, sub_types[..], r0[..], mb_x, mb_y, slice_id, false, ctx.mv_grid[..], mv0[..]) {
        return false;
    }
    if !h264_cavlc_b_read_8x8_mvds(br, ctx, dpb, rbsp, sub_types[..], r1[..], mb_x, mb_y, slice_id, true, mv_l1, mv1[..]) {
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

fn h264_cavlc_b_set_mb_flags(ctx: H264FrameView&, mb_idx: i64, slice_id: i32, is_skip: bool) -> bool {
    guard mb_idx >= 0 && mb_idx < ctx.mb_slice_id.len && mb_idx < ctx.mb_is_intra.len else { return false; }
    ctx.mb_slice_id[mb_idx] = slice_id;
    ctx.mb_is_intra[mb_idx] = false;
    if mb_idx < ctx.mb_skip.len { ctx.mb_skip[mb_idx] = is_skip; }
    return true;
}

fn h264_cavlc_b_skip_mb(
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
    if !h264_cavlc_b_set_mb_flags(ctx, mb_idx, slice_id, true) { return false; }
    var mv_uniform = false;
    if !h264_b_direct_mb_ex(ctx, dpb, pps, sh, cur_poc, mb_x, mb_y, slice_id, direct_8x8_inf, mv_l1, mv_uniform) {
        return false;
    }
    h264_clear_mb_nz_ipcm(ctx, mb_x, mb_y, 0);
    h264_set_mb_meta(ctx, mb_x, mb_y, slice_id, false, false, qp_y, 0, pps, sh);
    if mv_uniform { h264_mark_mb_mv_uniform(ctx, mb_x, mb_y); }
    return true;
}

fn h264_cavlc_decode_b_inter_mb(
    br:             H264BitReader&,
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
    if !h264_cavlc_b_set_mb_flags(ctx, mb_idx, slice_id, false) { return false; }

    var no_sub_8x8 = true;
    var mv_uniform = false;
    var mc_ok = false;
    if mt == 0 {
        no_sub_8x8 = direct_8x8_inf;
        mc_ok = h264_b_direct_mb_ex(ctx, dpb, pps, sh, cur_poc, mb_x, mb_y, slice_id, direct_8x8_inf, mv_l1, mv_uniform);
    } else if mt <= 21 {
        mv_uniform = mt <= 3;
        mc_ok = h264_cavlc_decode_b_16_or_split(br, ctx, dpb, rbsp, pps, sh, cur_poc, mb_x, mb_y, mt, slice_id, mv_l1);
    } else {
        mc_ok = h264_cavlc_decode_b_8x8(br, ctx, dpb, rbsp, pps, sh, cur_poc, direct_8x8_inf, mb_x, mb_y, slice_id, mv_l1, no_sub_8x8);
    }
    if !mc_ok { return false; }
    if !h264_decode_p_residual(ctx, br, rbsp, pps, sh, mb_x, mb_y, slice_id, no_sub_8x8, qp_y) { return false; }
    if mv_uniform { h264_mark_mb_mv_uniform(ctx, mb_x, mb_y); }
    return true;
}

fn h264_cavlc_decode_coded_b(
    br:             H264BitReader&,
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
) -> bool {
    let mb_x = mb_addr % ctx.mb_w;
    let mb_y = mb_addr / ctx.mb_w;
    let mt = h264_br_read_ue(br, rbsp) as! i32;
    if br.overread || mt < 0 || mt > 48 { return false; }
    if mt >= 23 {
        let mb_idx = mb_y * ctx.mb_w + mb_x;
        if mb_idx >= 0 && mb_idx < ctx.mb_skip.len { ctx.mb_skip[mb_idx] = false; }
        h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, mb_x * 4, mb_y * 4, 4, 4, H264Mv {});
        h264_b_store_mv_rect(mv_l1, ctx.mb_w, mb_x * 4, mb_y * 4, 4, 4, H264Mv {});
        return h264_decode_intra_mb(ctx, br, rbsp, pps, sh, mb_x, mb_y, mt - 23, slice_id, qp_y);
    }
    return h264_cavlc_decode_b_inter_mb(
        br, ctx, dpb, rbsp, pps, sh, cur_poc, direct_8x8_inf, mb_x, mb_y, mt, slice_id, qp_y, mv_l1,
    );
}

fn h264_cavlc_b_skip_run(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    br:             H264BitReader&,
    rbsp:           const u8[:],
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    direct_8x8_inf: bool,
    slice_id:       i32,
    total_mb:       i64,
    qp_y:           i32,
    mv_l1:          H264Mv[:],
    mb_addr:        i64&,
    done:           bool&,
) -> bool {
    let skip_run = h264_br_read_ue(br, rbsp) as! i64;
    if br.overread || mb_addr + skip_run > total_mb { return false; }
    for _s in skip_run {
        let sx = mb_addr % ctx.mb_w;
        let sy = mb_addr / ctx.mb_w;
        if ctx.mt_ctx_id >= 0 && !h264_mt_ensure_col_rows(ctx, dpb, sy) { return false; }
        if !h264_cavlc_b_skip_mb(ctx, dpb, pps, sh, cur_poc, direct_8x8_inf, sx, sy, slice_id, qp_y, mv_l1) {
            return false;
        }
        mb_addr += 1;
    }
    if skip_run > 0 {
        if !h264_br_more_rbsp_data(br) || mb_addr >= total_mb { done = true; }
    } else if !h264_br_more_rbsp_data(br) || mb_addr >= total_mb {
        return false;
    }
    return true;
}

fn h264_cavlc_b_slice_step(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    br:             H264BitReader&,
    rbsp:           const u8[:],
    pps:            const H264Pps&,
    sh:             const H264SliceHdr&,
    cur_poc:        i32,
    direct_8x8_inf: bool,
    slice_id:       i32,
    total_mb:       i64,
    qp_y:           i32&,
    mv_l1:          H264Mv[:],
    mb_addr:        i64&,
    done:           bool&,
) -> bool {
    if !h264_cavlc_b_skip_run(
        ctx, dpb, br, rbsp, pps, sh, cur_poc, direct_8x8_inf, slice_id, total_mb, qp_y, mv_l1, mb_addr, done,
    ) {
        return false;
    }
    if done { return true; }
    if !h264_cavlc_decode_coded_b(
        br, ctx, dpb, rbsp, pps, sh, cur_poc, direct_8x8_inf, mb_addr, slice_id, qp_y, mv_l1,
    ) {
        return false;
    }
    mb_addr += 1;
    if !h264_br_more_rbsp_data(br) { done = true; }
    return true;
}

checkfree inline fn h264_cavlc_b_commit_row(
    ctx:     H264FrameView&,
    dpb:     const H264DpbView&,
    mv_l1:   const H264Mv[:],
    mb_addr: i64,
    done:    bool,
    col_mby: i64&,
) {
    if ctx.mt_ctx_id < 0 || ctx.mt_dst_buf < 0 || mb_addr <= 0 || ctx.mb_w <= 0 { return; }
    let fin_mby = (mb_addr - 1) / ctx.mb_w;
    if done || (mb_addr % ctx.mb_w) == 0 {
        h264_mt_commit_finished_row(ctx, dpb, mv_l1, true, fin_mby);
    } else if fin_mby > 0 {
        h264_mt_commit_finished_row(ctx, dpb, mv_l1, true, fin_mby - 1);
    }
    if fin_mby > col_mby { col_mby = fin_mby; }
}

// Decodes all macroblocks of one CAVLC B slice starting at `sh.first_mb_in_slice`.
checkfree fn h264_decode_cavlc_b_slice(
    ctx:            H264FrameView&,
    dpb:            H264DpbView&,
    br:             H264BitReader&,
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

    var qp_y = sh.slice_qp_y;
    var done = false;
    var col_mby: i64 = -1;
    while !done && mb_addr < total_mb {
        let cur_mby = mb_addr / ctx.mb_w;
        if ctx.mt_ctx_id >= 0 && cur_mby != col_mby {
            if !h264_mt_ensure_col_rows(ctx, dpb, cur_mby) { return false; }
            col_mby = cur_mby;
        }
        if !h264_cavlc_b_slice_step(
            ctx, dpb, br, rbsp, pps, sh, cur_poc, direct_8x8_inf, slice_id, total_mb, qp_y, mv_l1, mb_addr, done,
        ) {
            return false;
        }
        h264_cavlc_b_commit_row(ctx, dpb, mv_l1, mb_addr, done, col_mby);
    }
    out_mbs = mb_addr - sh.first_mb_in_slice;
    return true;
}
