// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// VP9 motion vector candidates, context derivation, and block mode decoding.
namespace kometa_video;

const VP9_INVALID_MV:   i32 = -32768;
const VP9_MV_LOW:       i32 = -16384;
const VP9_MV_UPP:       i32 = 16383;
const VP9_MV_BORDER:    i32 = 128;
const VP9_REF_SINGLE:   i32 = 0;
const VP9_REF_COMPOUND: i32 = 1;
const VP9_REF_SELECT:   i32 = 2;

const VP9_SEGMENT_TREE:        i8[14]  = [2, 4, 6, 8, 10, 12, 0, -1, -2, -3, -4, -5, -6, -7];
const VP9_INTRA_INTER_CTX_LUT: i32[16] = [0, 0, 2, 0, 0, 0, 1, 0, 2, 1, 3, 0, 0, 0, 0, 0];
const VP9_REF_MODE_CTX_LUT:    i32[25] = [1, 0, 0, 1, 3, 0, 0, 0, 1, 3, 0, 0, 0, 1, 2, 1, 1, 1, 0, 3, 3, 3, 2, 3, 4];
const VP9_SINGLE_REF_P1_CTX_LUT: i32[64] = [
    2, 2, 0, 4, 1, 2, 0, 0,
    2, 2, 0, 4, 1, 2, 0, 0,
    0, 0, 0, 2, 0, 1, 0, 0,
    4, 4, 2, 4, 3, 4, 0, 0,
    1, 1, 0, 3, 1, 2, 0, 0,
    2, 2, 1, 4, 2, 2, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0,
];

struct Vp9Mv {
    row: i32 = 0,
    col: i32 = 0,
}

struct Vp9MvRef {
    ref0: i32   = 0,
    ref1: i32   = -1,
    mv0:  Vp9Mv = Vp9Mv { .. },
    mv1:  Vp9Mv = Vp9Mv { .. },
}

struct Vp9ModeInfo {
    sb_type:          i32      = 0,
    mode:             i32      = 0,
    uv_mode:          i32      = 0,
    tx_size:          i32      = 0,
    skip:             i32      = 0,
    seg_id_predicted: i32      = 0,
    segment_id:       i32      = 0,
    interp_filter:    i32      = 0,
    ref0:             i32      = 0,
    ref1:             i32      = -1,
    mv0:              Vp9Mv    = Vp9Mv { .. },
    mv1:              Vp9Mv    = Vp9Mv { .. },
    bmi_mode:         i32[4]   = [0; 4],
    bmi_mv0:          Vp9Mv[4] = [Vp9Mv { .. }, Vp9Mv { .. }, Vp9Mv { .. }, Vp9Mv { .. }],
    bmi_mv1:          Vp9Mv[4] = [Vp9Mv { .. }, Vp9Mv { .. }, Vp9Mv { .. }, Vp9Mv { .. }],
}

struct Vp9MiContext {
    mi_rows:        i32 = 0,
    mi_cols:        i32 = 0,
    mi_stride:      i32 = 0,
    tile_col_start: i32 = 0,
    tile_col_end:   i32 = 0,
    tile_row_start: i32 = 0,
    tile_row_end:   i32 = 0,
    mi_row:         i32 = 0,
    mi_col:         i32 = 0,
    above_idx:      i32 = -1,
    left_idx:       i32 = -1,
    cur_idx:        i32 = 0,
    mb_to_top:      i32 = 0,
    mb_to_bottom:   i32 = 0,
    mb_to_left:     i32 = 0,
    mb_to_right:    i32 = 0,
}

checkfree inline fn vp9_is_inter_mi(mi: const Vp9ModeInfo&) -> bool {
    return mi.ref0 > VP9_REF_INTRA;
}

checkfree inline fn vp9_has_second_ref(mi: const Vp9ModeInfo&) -> bool {
    return mi.ref1 > VP9_REF_INTRA;
}

inline fn vp9_get_y_mode(mi: const Vp9ModeInfo&, b: i32) -> i32 {
    if mi.sb_type < VP9_BS_8X8 { return mi.bmi_mode[b & 3]; }
    return mi.mode;
}

checkfree inline fn vp9_mv_eq(a: const Vp9Mv&, b: const Vp9Mv&) -> bool {
    return a.row == b.row && a.col == b.col;
}

checkfree inline fn vp9_mv_valid(mv: const Vp9Mv&) -> bool {
    return mv.row > VP9_MV_LOW && mv.row < VP9_MV_UPP && mv.col > VP9_MV_LOW && mv.col < VP9_MV_UPP;
}

inline fn vp9_seg_feature_active(seg: const Vp9SegHdr&, seg_id: i32, feat: i32) -> bool {
    return seg.enabled && (seg.feature_mask[seg_id & 7] & (1 << (feat & 3))) != 0;
}

inline fn vp9_seg_data(seg: const Vp9SegHdr&, seg_id: i32, feat: i32) -> i32 {
    return seg.feature_data[(seg_id & 7) * 4 + (feat & 3)];
}

checkfree inline fn vp9_use_mv_hp(mv: const Vp9Mv&) -> bool {
    return iabs(mv.row) < 64 && iabs(mv.col) < 64;
}

checkfree inline fn vp9_pack_mv_u32(mv: const Vp9Mv&) -> u32 {
    let r: u32 = (mv.row & 0xffff) as! u32;
    let c: u32 = (mv.col & 0xffff) as! u32;
    return r | (c << 16);
}

checkfree inline fn vp9_unpack_mv_u32(v: u32) -> Vp9Mv {
    let raw_r: i32 = (v & 0xffff) as! i32;
    let raw_c: i32 = ((v >> 16) & 0xffff) as! i32;
    return Vp9Mv {
        row: (raw_r ^ 0x8000) - 0x8000,
        col: (raw_c ^ 0x8000) - 0x8000,
    };
}

checkfree inline fn vp9_pack_mv_refs_u8(r0: i32, r1: i32) -> u8 {
    return (((r0 + 1) & 7) | (((r1 + 1) & 7) << 4)) as! u8;
}

checkfree inline fn vp9_unpack_mv_ref0(packed: u8) -> i32 {
    return ((packed & 7) as! i32) - 1;
}

checkfree inline fn vp9_unpack_mv_ref1(packed: u8) -> i32 {
    return (((packed >> 4) & 7) as! i32) - 1;
}

fn vp9_lower_mv_precision(mv: Vp9Mv&, allow_hp: bool) {
    if allow_hp && vp9_use_mv_hp(mv) { return; }
    if (mv.row & 1) != 0 { mv.row += if mv.row > 0 { -1 } else { 1 }; }
    if (mv.col & 1) != 0 { mv.col += if mv.col > 0 { -1 } else { 1 }; }
}

checkfree inline fn vp9_clamp_mv_ref(mv: Vp9Mv&, ctx: const Vp9MiContext&) {
    mv.col = iclip(mv.col, ctx.mb_to_left - VP9_MV_BORDER, ctx.mb_to_right + VP9_MV_BORDER);
    mv.row = iclip(mv.row, ctx.mb_to_top - VP9_MV_BORDER, ctx.mb_to_bottom + VP9_MV_BORDER);
}

inline fn vp9_set_mi_row_col(ctx: Vp9MiContext&, mi_grid: const i32[:], mi_row: i32, bh: i32, mi_col: i32, bw: i32) {
    ctx.mi_row = mi_row;
    ctx.mi_col = mi_col;
    ctx.mb_to_top = -(mi_row << 6);
    ctx.mb_to_bottom = (ctx.mi_rows - bh - mi_row) << 6;
    ctx.mb_to_left = -(mi_col << 6);
    ctx.mb_to_right = (ctx.mi_cols - bw - mi_col) << 6;
    let a_idx = (mi_row - 1) * ctx.mi_stride + mi_col;
    let l_idx = mi_row * ctx.mi_stride + mi_col - 1;
    ctx.above_idx = if mi_row > 0 && a_idx >= 0 && a_idx < mi_grid.len { mi_grid[a_idx] } else { -1 };
    ctx.left_idx = if mi_col > ctx.tile_col_start && l_idx >= 0 && l_idx < mi_grid.len { mi_grid[l_idx] } else { -1 };
}

checkfree inline fn vp9_above_block_mode(cur: const Vp9ModeInfo&, mi_pool: const Vp9ModeInfo[:], above_idx: i32, b: i32) -> i32 {
    if b == 0 || b == 1 {
        let ai: i64 = above_idx;
        if ai < 0 || ai >= mi_pool.len || vp9_is_inter_mi(mi_pool[ai]) { return VP9_DC_PRED; }
        return vp9_get_y_mode(mi_pool[ai], b + 2);
    }
    return cur.bmi_mode[(b - 2) & 3];
}

checkfree inline fn vp9_left_block_mode(cur: const Vp9ModeInfo&, mi_pool: const Vp9ModeInfo[:], left_idx: i32, b: i32) -> i32 {
    if b == 0 || b == 2 {
        let li: i64 = left_idx;
        if li < 0 || li >= mi_pool.len || vp9_is_inter_mi(mi_pool[li]) { return VP9_DC_PRED; }
        return vp9_get_y_mode(mi_pool[li], b + 1);
    }
    return cur.bmi_mode[(b - 1) & 3];
}

checkfree inline fn vp9_get_pred_context_seg_id(ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:]) -> i32 {
    let ai: i64 = ctx.above_idx;
    let li: i64 = ctx.left_idx;
    let a = if ai >= 0 && ai < mi_pool.len { mi_pool[ai].seg_id_predicted } else { 0 };
    let l = if li >= 0 && li < mi_pool.len { mi_pool[li].seg_id_predicted } else { 0 };
    return a + l;
}

checkfree inline fn vp9_get_skip_context(ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:]) -> i32 {
    let ai: i64 = ctx.above_idx;
    let li: i64 = ctx.left_idx;
    let a = if ai >= 0 && ai < mi_pool.len { mi_pool[ai].skip } else { 0 };
    let l = if li >= 0 && li < mi_pool.len { mi_pool[li].skip } else { 0 };
    return a + l;
}

checkfree inline fn vp9_intra_inter_state(mi_pool: const Vp9ModeInfo[:], idx: i32) -> i64 {
    let ii: i64 = idx;
    if ii < 0 || ii >= mi_pool.len { return 0; }
    return if vp9_is_inter_mi(mi_pool[ii]) { 1 } else { 2 };
}

inline fn vp9_get_intra_inter_context(ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:]) -> i32 {
    let a = vp9_intra_inter_state(mi_pool, ctx.above_idx) & 3;
    let l = vp9_intra_inter_state(mi_pool, ctx.left_idx) & 3;
    return VP9_INTRA_INTER_CTX_LUT[(a << 2) | l];
}

inline fn vp9_get_tx_size_context(ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:], bsize: i32) -> i32 {
    guard bsize >= 0 && bsize < 13 else { return 0; }
    let max_tx = VP9_MAX_TXSIZE[bsize];
    let ai: i64 = ctx.above_idx;
    let li: i64 = ctx.left_idx;
    let has_a = ai >= 0 && ai < mi_pool.len;
    let has_l = li >= 0 && li < mi_pool.len;
    var a_ctx = if ai >= 0 && ai < mi_pool.len && mi_pool[ai].skip == 0 { mi_pool[ai].tx_size } else { max_tx };
    var l_ctx = if li >= 0 && li < mi_pool.len && mi_pool[li].skip == 0 { mi_pool[li].tx_size } else { max_tx };
    if !has_l { l_ctx = a_ctx; }
    if !has_a { a_ctx = l_ctx; }
    return if a_ctx + l_ctx > max_tx { 1 } else { 0 };
}

checkfree inline fn vp9_get_switchable_interp_context(ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:]) -> i32 {
    let li: i64 = ctx.left_idx;
    let ai: i64 = ctx.above_idx;
    let lt = if li >= 0 && li < mi_pool.len { mi_pool[li].interp_filter } else { VP9_FILTER_BILINEAR };
    let at = if ai >= 0 && ai < mi_pool.len { mi_pool[ai].interp_filter } else { VP9_FILTER_BILINEAR };
    if lt == at { return lt; }
    if lt == VP9_FILTER_BILINEAR { return at; }
    if at == VP9_FILTER_BILINEAR { return lt; }
    return VP9_FILTER_BILINEAR;
}

checkfree inline fn vp9_ref_mode_state_mi(e: const Vp9ModeInfo&, cf: i32) -> i64 {
    if !vp9_is_inter_mi(e) { return 1; }
    if vp9_has_second_ref(e) { return 4; }
    return if e.ref0 == cf { 3 } else { 2 };
}

checkfree inline fn vp9_ref_mode_state(mi_pool: const Vp9ModeInfo[:], idx: i32, cf: i32) -> i64 {
    let ii: i64 = idx;
    if ii < 0 || ii >= mi_pool.len { return 0; }
    return vp9_ref_mode_state_mi(mi_pool[ii], cf);
}

inline fn vp9_get_reference_mode_context(hdr: const Vp9FrameHeader&, ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:]) -> i32 {
    let a = vp9_ref_mode_state(mi_pool, ctx.above_idx, hdr.comp_fixed_ref);
    let l = vp9_ref_mode_state(mi_pool, ctx.left_idx, hdr.comp_fixed_ref);
    return VP9_REF_MODE_CTX_LUT[a * 5 + l];
}

fn vp9_comp_ref_var_ref(e: const Vp9ModeInfo&, var_idx: i32) -> i32 {
    if !vp9_has_second_ref(e) || var_idx == 0 { return e.ref0; }
    return e.ref1;
}

fn vp9_comp_ref_sg_sg(hdr: const Vp9FrameHeader&, vrfa: i32, vrfl: i32) -> i32 {
    if vrfa != vrfl &&
       (vrfa == hdr.comp_fixed_ref || vrfl == hdr.comp_fixed_ref) &&
       (vrfa == hdr.comp_var_ref[0] || vrfl == hdr.comp_var_ref[0]) {
        return 4;
    }
    return if vrfa == vrfl { 3 } else { 1 };
}

fn vp9_comp_ref_sg_comp(vrfa: i32, vrfl: i32, l_sg: bool, a_sg: bool, v1: i32) -> i32 {
    let vrfc = if l_sg { vrfa } else { vrfl };
    let rfs = if a_sg { vrfa } else { vrfl };
    if vrfc == v1 && rfs != v1 { return 1; }
    return if rfs == v1 && vrfc != v1 { 2 } else { 4 };
}

fn vp9_comp_ref_ctx_inter(hdr: const Vp9FrameHeader&, above: const Vp9ModeInfo&, left: const Vp9ModeInfo&, var_idx: i32) -> i32 {
    let l_sg = !vp9_has_second_ref(left);
    let a_sg = !vp9_has_second_ref(above);
    let vrfa = vp9_comp_ref_var_ref(above, var_idx);
    let vrfl = vp9_comp_ref_var_ref(left, var_idx);
    let v1 = hdr.comp_var_ref[1];
    if vrfa == vrfl && v1 == vrfa { return 0; }
    if l_sg && a_sg { return vp9_comp_ref_sg_sg(hdr, vrfa, vrfl); }
    if !l_sg && !a_sg { return if vrfa == vrfl { 4 } else { 2 }; }
    return vp9_comp_ref_sg_comp(vrfa, vrfl, l_sg, a_sg, v1);
}

fn vp9_comp_ref_ctx_one(e: const Vp9ModeInfo&, v1: i32, var_idx: i32) -> i32 {
    if !vp9_is_inter_mi(e) { return 2; }
    let r = vp9_comp_ref_var_ref(e, var_idx);
    let mult: i32 = if vp9_has_second_ref(e) { 4 } else { 3 };
    return if r != v1 { mult } else { 0 };
}

fn vp9_comp_ref_ctx_both(hdr: const Vp9FrameHeader&, a: const Vp9ModeInfo&, l: const Vp9ModeInfo&, v1: i32, var_idx: i32) -> i32 {
    let ai = !vp9_is_inter_mi(a);
    let li = !vp9_is_inter_mi(l);
    if ai && li { return 2; }
    if ai || li {
        let r = vp9_comp_ref_var_ref(if ai { l } else { a }, var_idx);
        return if r != v1 { 3 } else { 1 };
    }
    return vp9_comp_ref_ctx_inter(hdr, a, l, var_idx);
}

fn vp9_get_pred_context_comp_ref_p(hdr: const Vp9FrameHeader&, ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:]) -> i32 {
    let cf:      i64 = hdr.comp_fixed_ref & 3;
    let var_idx: i32 = if hdr.ref_frame_sign_bias[cf] == 0 { 1 } else { 0 };
    let v1 = hdr.comp_var_ref[1];
    let ai: i64 = ctx.above_idx;
    let li: i64 = ctx.left_idx;
    let has_a = ai >= 0 && ai < mi_pool.len;
    let has_l = li >= 0 && li < mi_pool.len;
    if !has_a && !has_l { return 2; }
    if !(ai >= 0 && ai < mi_pool.len) {
        if li >= 0 && li < mi_pool.len { return vp9_comp_ref_ctx_one(mi_pool[li], v1, var_idx); }
        return 2;
    }
    if !(li >= 0 && li < mi_pool.len) {
        return vp9_comp_ref_ctx_one(mi_pool[ai], v1, var_idx);
    }
    return vp9_comp_ref_ctx_both(hdr, mi_pool[ai], mi_pool[li], v1, var_idx);
}

checkfree inline fn vp9_sr_p1_state_mi(e: const Vp9ModeInfo&) -> i64 {
    if !vp9_is_inter_mi(e) { return 1; }
    let has_last = e.ref0 == VP9_REF_LAST || e.ref1 == VP9_REF_LAST;
    let base: i64 = if vp9_has_second_ref(e) { 4 } else { 2 };
    return base + (if has_last { 1 } else { 0 });
}

checkfree inline fn vp9_sr_p1_state(mi_pool: const Vp9ModeInfo[:], idx: i32) -> i64 {
    let ii: i64 = idx;
    if ii < 0 || ii >= mi_pool.len { return 0; }
    return vp9_sr_p1_state_mi(mi_pool[ii]);
}

inline fn vp9_get_pred_context_single_ref_p1(ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:]) -> i32 {
    let a = vp9_sr_p1_state(mi_pool, ctx.above_idx) & 7;
    let l = vp9_sr_p1_state(mi_pool, ctx.left_idx) & 7;
    return VP9_SINGLE_REF_P1_CTX_LUT[(a << 3) | l];
}

checkfree inline fn vp9_sr_p2_one(e: const Vp9ModeInfo&) -> i32 {
    if !vp9_is_inter_mi(e) || (e.ref0 == VP9_REF_LAST && !vp9_has_second_ref(e)) { return 2; }
    let has_g = e.ref0 == VP9_REF_GOLDEN || e.ref1 == VP9_REF_GOLDEN;
    if !vp9_has_second_ref(e) { return if has_g { 4 } else { 0 }; }
    return if has_g { 3 } else { 0 };
}

checkfree inline fn vp9_sr_p2_intra_mix(e: const Vp9ModeInfo&) -> i32 {
    if !vp9_has_second_ref(e) {
        if e.ref0 == VP9_REF_LAST { return 3; }
        return if e.ref0 == VP9_REF_GOLDEN { 4 } else { 0 };
    }
    return if e.ref0 == VP9_REF_GOLDEN || e.ref1 == VP9_REF_GOLDEN { 3 } else { 1 };
}

checkfree inline fn vp9_sr_p2_inter_sg_comp(rfs: i32, cr1: i32, cr2: i32) -> i32 {
    let cg: i32 = if cr1 == VP9_REF_GOLDEN || cr2 == VP9_REF_GOLDEN { 1 } else { 0 };
    if rfs == VP9_REF_GOLDEN { return 3 + cg; }
    if rfs == VP9_REF_ALTREF { return cg; }
    return 1 + 2 * cg;
}

checkfree inline fn vp9_sr_p2_inter_sg_sg(ar: i32, lr: i32) -> i32 {
    if ar == VP9_REF_LAST && lr == VP9_REF_LAST { return 3; }
    if ar == VP9_REF_LAST { return if lr == VP9_REF_GOLDEN { 4 } else { 0 }; }
    if lr == VP9_REF_LAST { return if ar == VP9_REF_GOLDEN { 4 } else { 0 }; }
    return (if ar == VP9_REF_GOLDEN { 2 } else { 0 }) + (if lr == VP9_REF_GOLDEN { 2 } else { 0 });
}

checkfree inline fn vp9_sr_p2_inter_comp_comp(a: const Vp9ModeInfo&, l: const Vp9ModeInfo&) -> i32 {
    if a.ref0 != l.ref0 || a.ref1 != l.ref1 { return 2; }
    let hg = a.ref0 == VP9_REF_GOLDEN || a.ref1 == VP9_REF_GOLDEN;
    return if hg { 3 } else { 0 };
}

checkfree inline fn vp9_sr_p2_inter(a: const Vp9ModeInfo&, l: const Vp9ModeInfo&) -> i32 {
    let a2 = vp9_has_second_ref(a);
    let l2 = vp9_has_second_ref(l);
    if a2 && l2 { return vp9_sr_p2_inter_comp_comp(a, l); }
    if a2 { return vp9_sr_p2_inter_sg_comp(l.ref0, a.ref0, a.ref1); }
    if l2 { return vp9_sr_p2_inter_sg_comp(a.ref0, l.ref0, l.ref1); }
    return vp9_sr_p2_inter_sg_sg(a.ref0, l.ref0);
}

checkfree inline fn vp9_get_pred_context_single_ref_p2_pair(a: const Vp9ModeInfo&, l: const Vp9ModeInfo&) -> i32 {
    let ai_b = !vp9_is_inter_mi(a);
    let li_b = !vp9_is_inter_mi(l);
    if ai_b && li_b { return 2; }
    if ai_b { return vp9_sr_p2_intra_mix(l); }
    if li_b { return vp9_sr_p2_intra_mix(a); }
    return vp9_sr_p2_inter(a, l);
}

checkfree inline fn vp9_get_pred_context_single_ref_p2(ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:]) -> i32 {
    let ai: i64 = ctx.above_idx;
    let li: i64 = ctx.left_idx;
    let has_a = ai >= 0 && ai < mi_pool.len;
    let has_l = li >= 0 && li < mi_pool.len;
    if !has_a && !has_l { return 2; }
    if !(ai >= 0 && ai < mi_pool.len) {
        return if li >= 0 && li < mi_pool.len { vp9_sr_p2_one(mi_pool[li]) } else { 2 };
    }
    if !(li >= 0 && li < mi_pool.len) {
        return vp9_sr_p2_one(mi_pool[ai]);
    }
    return vp9_get_pred_context_single_ref_p2_pair(mi_pool[ai], mi_pool[li]);
}

checkfree inline fn vp9_mv_inside(ctx: const Vp9MiContext&, r_off: i32, c_off: i32) -> bool {
    let r = ctx.mi_row + r_off;
    let c = ctx.mi_col + c_off;
    return r >= 0 && r < ctx.mi_rows && c >= ctx.tile_col_start && c < ctx.tile_col_end;
}

checkfree inline fn vp9_cand_idx(ctx: const Vp9MiContext&, mi_grid: const i32[:], bsize: i32, i: i64) -> i32 {
    guard bsize >= 0 && bsize < 13 && i >= 0 && i < 8 else { return -1; }
    let base: i64 = bsize * 16 + i * 2;
    let r_off = VP9_MV_REF_BLOCKS[base];
    let c_off = VP9_MV_REF_BLOCKS[base + 1];
    if !vp9_mv_inside(ctx, r_off, c_off) { return -1; }
    let gi = (ctx.mi_row + r_off) * ctx.mi_stride + (ctx.mi_col + c_off);
    guard gi >= 0 && gi < mi_grid.len else { return -1; }
    return mi_grid[gi];
}

fn vp9_get_mode_context(ctx: const Vp9MiContext&, mi_pool: const Vp9ModeInfo[:], mi_grid: const i32[:], bsize: i32) -> i32 {
    var cnt: i32 = 0;
    for i in 2 {
        let idx: i64 = vp9_cand_idx(ctx, mi_grid, bsize, i);
        if idx >= 0 && idx < mi_pool.len {
            let ym = mi_pool[idx].mode;
            if ym >= 0 && ym < 14 { cnt += VP9_MODE_2_COUNTER[ym]; }
        }
    }
    return if cnt >= 0 && cnt < 19 { VP9_COUNTER_TO_CTX[cnt] } else { 0 };
}

checkfree inline fn vp9_mv_class_idx(z: i32) -> i32 {
    let v = z >> 4;
    if v <= 0 { return 0; }
    let c = 64 - (clz(v as! u64) as! i32);
    return if c > 10 { 10 } else { c };
}

fn vp9_get_mv_class(z: i32) -> i32, i32 {
    let c = vp9_mv_class_idx(z);
    let base: i32 = if c == 0 { 0 } else { 2 << (c + 2) };
    return c, z - base;
}

fn vp9_inc_mv_component(v: i32, counts: Vp9FrameCounts&, comp: i64) {
    guard comp >= 0 && comp < 2 else { return; }
    let s: i64 = if v < 0 { 1 } else { 0 };
    counts.mv_sign[comp * 2 + s] += 1;
    let z = (if s != 0 { -v } else { v }) - 1;
    let c = vp9_mv_class_idx(z);
    let base: i32 = if c == 0 { 0 } else { 2 << (c + 2) };
    let o = z - base;
    guard c >= 0 && c <= 10 else { return; }
    counts.mv_classes[comp * 11 + c] += 1;
    let d: i64 = o >> 3;
    let f: i64 = (o >> 1) & 3;
    let e: i64 = o & 1;
    if c == 0 {
        let d0 = d & 1;
        counts.mv_class0[comp * 2 + d0] += 1;
        counts.mv_class0_fp[(comp * 2 + d0) * 4 + f] += 1;
        counts.mv_class0_hp[comp * 2 + e] += 1;
        return;
    }
    for i in c {
        let bi: i64 = i;
        counts.mv_bits[(comp * 10 + bi) * 2 + ((d >> i) & 1)] += 1;
    }
    counts.mv_fp[comp * 4 + f] += 1;
    counts.mv_hp[comp * 2 + e] += 1;
}

fn vp9_inc_mv(diff: const Vp9Mv&, counts: Vp9FrameCounts&) {
    let j: i32 = (if diff.row != 0 { 2 } else { 0 }) | (if diff.col != 0 { 1 } else { 0 });
    counts.mv_joints[j] += 1;
    if (j & 2) != 0 { vp9_inc_mv_component(diff.row, counts, 0); }
    if (j & 1) != 0 { vp9_inc_mv_component(diff.col, counts, 1); }
}

checkfree inline fn vp9_read_mv_mag_bits(
    rng:      u32&,
    val:      u64&,
    bc:       i32&,
    pos:      i64&,
    ov:       i64&,
    src:      const u8[:],
    bits:     const u8[:],
    mv_class: i32,
) -> i32 {
    guard mv_class >= 0 && mv_class <= bits.len else { return 0; }
    var mv_d: i32 = 0;
    for i in mv_class { mv_d = mv_d | (read_bool_unp(rng, val, bc, pos, ov, src, bits[i]) << i); }
    return mv_d;
}

checkfree inline fn vp9_read_mv_fp(
    rng:   u32&,
    val:   u64&,
    bc:    i32&,
    pos:   i64&,
    ov:    i64&,
    src:   const u8[:],
    probs: const u8[:],
    off:   i64,
) -> i32 {
    guard off >= 0 && off <= probs.len - 3 else { return 0; }
    if read_bool_unp(rng, val, bc, pos, ov, src, probs[off]) == 0 { return 0; }
    if read_bool_unp(rng, val, bc, pos, ov, src, probs[off + 1]) == 0 { return 1; }
    return 2 + read_bool_unp(rng, val, bc, pos, ov, src, probs[off + 2]);
}

checkfree fn vp9_read_mv_component(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos:    i64&,
    ov:     i64&,
    src:    const u8[:],
    mc:     const Vp9NmvCompProb&,
    use_hp: bool,
) -> i32 {
    var r = rng;
    var v = val;
    var b = bc;
    var lp = pos;
    var lov = ov;
    let sign = read_bool_unp(r, v, b, lp, lov, src, mc.sign);
    let mv_class = read_tree_unp(r, v, b, lp, lov, src, VP9_MV_CLASS_TREE[..], mc.classes[..]);
    var mv_d: i32 = 0;
    var mag:  i32 = 0;
    if mv_class == 0 {
        mv_d = read_bool_unp(r, v, b, lp, lov, src, mc.class0);
    } else {
        mv_d = vp9_read_mv_mag_bits(r, v, b, lp, lov, src, mc.bits[..], mv_class);
        mag = 2 << (mv_class + 2);
    }
    let fr = if mv_class == 0 {
        vp9_read_mv_fp(r, v, b, lp, lov, src, mc.class0_fp[..], mv_d * 3)
    } else {
        vp9_read_mv_fp(r, v, b, lp, lov, src, mc.fp[..], 0)
    };
    let hp = if use_hp { read_bool_unp(r, v, b, lp, lov, src, if mv_class == 0 { mc.class0_hp } else { mc.hp }) } else { 1 };
    rng = r; val = v; bc = b; pos = lp; ov = lov;
    mag += ((mv_d << 3) | (fr << 1) | hp) + 1;
    return if sign != 0 { -mag } else { mag };
}

fn vp9_read_mv(
    rng:      u32&,
    val:      u64&,
    bc:       i32&,
    pos:      i64&,
    ov:       i64&,
    src:      const u8[:],
    mv:       Vp9Mv&,
    ref_mv:   const Vp9Mv&,
    nmvc:     const Vp9NmvProb&,
    counts:   Vp9FrameCounts&,
    allow_hp: bool,
    upd_cnt:  bool,
) {
    var r = rng;
    var v = val;
    var b = bc;
    var lp = pos;
    var lov = ov;
    let joint = vp9_read_mv_fp(r, v, b, lp, lov, src, nmvc.joints[..], 0);
    let use_hp = allow_hp && vp9_use_mv_hp(ref_mv);
    var diff = Vp9Mv { .. };
    if (joint & 2) != 0 { diff.row = vp9_read_mv_component(r, v, b, lp, lov, src, nmvc.comps[0], use_hp); }
    if (joint & 1) != 0 { diff.col = vp9_read_mv_component(r, v, b, lp, lov, src, nmvc.comps[1], use_hp); }
    rng = r; val = v; bc = b; pos = lp; ov = lov;
    if upd_cnt { vp9_inc_mv(diff, counts); }
    mv.row = ref_mv.row + diff.row;
    mv.col = ref_mv.col + diff.col;
}

fn vp9_get_sub_block_mv(cand: const Vp9ModeInfo&, which: i32, search_col: i32, block_idx: i32) -> Vp9Mv {
    if block_idx >= 0 && block_idx < 4 && cand.sb_type < VP9_BS_8X8 {
        let sub = VP9_IDX_N_COL_TO_SUB[block_idx * 2 + (if search_col == 0 { 1 } else { 0 })] & 3;
        return if which == 0 { cand.bmi_mv0[sub] } else { cand.bmi_mv1[sub] };
    }
    return if which == 0 { cand.mv0 } else { cand.mv1 };
}

fn vp9_scale_ref_mv(mi: const Vp9ModeInfo&, ref_idx: i32, target_ref: i32, sign_bias: const i32[:]) -> Vp9Mv {
    var mv = if ref_idx == 0 { mi.mv0 } else { mi.mv1 };
    let r:  i64 = if ref_idx == 0 { mi.ref0 } else { mi.ref1 };
    let tr: i64 = target_ref;
    if r >= 0 && r < sign_bias.len && tr >= 0 && tr < sign_bias.len && sign_bias[r] != sign_bias[tr] {
        mv.row = -mv.row;
        mv.col = -mv.col;
    }
    return mv;
}

fn vp9_add_mv_cand(mv_list: Vp9Mv[:], count: i32&, mv: const Vp9Mv&, early_break: bool) -> bool {
    guard mv_list.len >= 2 else { return true; }
    if count > 0 {
        if !vp9_mv_eq(mv, mv_list[0]) {
            mv_list[1] = mv;
            count += 1;
            return true;
        }
        return false;
    }
    mv_list[0] = mv;
    count += 1;
    return early_break;
}

fn vp9_try_same_ref(cand: const Vp9ModeInfo&, ref_frame: i32, blk: i32, c_off: i32, mv_list: Vp9Mv[:], count: i32&, eb: bool) -> bool {
    if cand.ref0 == ref_frame {
        let mv = vp9_get_sub_block_mv(cand, 0, c_off, blk);
        return vp9_add_mv_cand(mv_list, count, mv, eb);
    }
    if cand.ref1 == ref_frame {
        let mv = vp9_get_sub_block_mv(cand, 1, c_off, blk);
        return vp9_add_mv_cand(mv_list, count, mv, eb);
    }
    return false;
}

fn vp9_try_diff_ref(cand: const Vp9ModeInfo&, ref_frame: i32, sign_bias: const i32[:], mv_list: Vp9Mv[:], count: i32&, eb: bool) -> bool {
    if !vp9_is_inter_mi(cand) { return false; }
    if cand.ref0 != ref_frame {
        let mv0 = vp9_scale_ref_mv(cand, 0, ref_frame, sign_bias);
        if vp9_add_mv_cand(mv_list, count, mv0, eb) { return true; }
    }
    if vp9_has_second_ref(cand) && cand.ref1 != ref_frame && !vp9_mv_eq(cand.mv1, cand.mv0) {
        let mv1 = vp9_scale_ref_mv(cand, 1, ref_frame, sign_bias);
        return vp9_add_mv_cand(mv_list, count, mv1, eb);
    }
    return false;
}

fn vp9_scan_prev_same(prev: const Vp9MvRef&, ref_frame: i32, mv_list: Vp9Mv[:], count: i32&, eb: bool) -> bool {
    if prev.ref0 == ref_frame { return vp9_add_mv_cand(mv_list, count, prev.mv0, eb); }
    if prev.ref1 == ref_frame { return vp9_add_mv_cand(mv_list, count, prev.mv1, eb); }
    return false;
}

fn vp9_scan_prev_diff(prev: const Vp9MvRef&, ref_frame: i32, sign_bias: const i32[:], mv_list: Vp9Mv[:], count: i32&, eb: bool) -> bool {
    let tr: i64 = ref_frame;
    guard tr >= 0 && tr < sign_bias.len else { return false; }
    if prev.ref0 != ref_frame && prev.ref0 > VP9_REF_INTRA && prev.ref0 < sign_bias.len {
        var mv = prev.mv0;
        if sign_bias[prev.ref0] != sign_bias[tr] { mv.row = -mv.row; mv.col = -mv.col; }
        if vp9_add_mv_cand(mv_list, count, mv, eb) { return true; }
    }
    if prev.ref1 > VP9_REF_INTRA && prev.ref1 < sign_bias.len && prev.ref1 != ref_frame && !vp9_mv_eq(prev.mv1, prev.mv0) {
        var mv = prev.mv1;
        if sign_bias[prev.ref1] != sign_bias[tr] { mv.row = -mv.row; mv.col = -mv.col; }
        return vp9_add_mv_cand(mv_list, count, mv, eb);
    }
    return false;
}

inline fn vp9_scan_same_one(
    mi:        const Vp9ModeInfo&,
    ref_frame: i32,
    bsize:     i32,
    i:         i64,
    blk:       i32,
    mv_list:   Vp9Mv[:],
    count:     i32&,
    eb:        bool,
) -> bool {
    guard bsize >= 0 && bsize < 13 && i >= 0 && i < 8 else { return false; }
    let use_sub = blk >= 0 && i < 2;
    let b_arg = if use_sub { blk } else { -1 };
    let c_off = if use_sub { VP9_MV_REF_BLOCKS[bsize * 16 + i * 2 + 1] } else { 0 };
    return vp9_try_same_ref(mi, ref_frame, b_arg, c_off, mv_list, count, eb);
}

fn vp9_scan_neighbors_same(
    ctx:        const Vp9MiContext&,
    mi_pool:    const Vp9ModeInfo[:],
    mi_grid:    const i32[:],
    ref_frame:  i32,
    bsize:      i32,
    blk:        i32,
    mv_list:    Vp9Mv[:],
    count:      i32&,
    eb:         bool,
    diff_found: bool&,
) -> bool {
    guard bsize >= 0 && bsize < 13 else { return false; }
    for i in 8 {
        let idx: i64 = vp9_cand_idx(ctx, mi_grid, bsize, i);
        if idx < 0 || idx >= mi_pool.len { continue; }
        diff_found = true;
        if vp9_scan_same_one(mi_pool[idx], ref_frame, bsize, i, blk, mv_list, count, eb) { return true; }
    }
    return false;
}

fn vp9_scan_neighbors_diff(
    ctx:       const Vp9MiContext&,
    mi_pool:   const Vp9ModeInfo[:],
    mi_grid:   const i32[:],
    ref_frame: i32,
    sign_bias: const i32[:],
    bsize:     i32,
    mv_list:   Vp9Mv[:],
    count:     i32&,
    eb:        bool,
) -> bool {
    for i in 8 {
        let idx: i64 = vp9_cand_idx(ctx, mi_grid, bsize, i);
        if idx < 0 || idx >= mi_pool.len { continue; }
        if vp9_try_diff_ref(mi_pool[idx], ref_frame, sign_bias, mv_list, count, eb) { return true; }
    }
    return false;
}

fn vp9_finish_mv_cands(hdr: const Vp9FrameHeader&, ctx: const Vp9MiContext&, mv_list: Vp9Mv[:], mode: i32, count: i32, done: bool) -> i32 {
    let final_n = if done { count } else if mode == VP9_NEARMV { 2 } else { 1 };
    guard final_n >= 0 && final_n <= mv_list.len else { return 0; }
    for i in final_n { vp9_clamp_mv_ref(mv_list[i], ctx); }
    return final_n;
}

fn vp9_find_mv_refs(
    hdr:       const Vp9FrameHeader&,
    ctx:       const Vp9MiContext&,
    mi_pool:   const Vp9ModeInfo[:],
    mi_grid:   const i32[:],
    prev_mvs:  const Vp9MvRef[:],
    mode:      i32,
    ref_frame: i32,
    bsize:     i32,
    blk:       i32,
    mv_list:   Vp9Mv[:],
) -> i32 {
    mv_list[0] = Vp9Mv { .. };
    mv_list[1] = Vp9Mv { .. };
    let eb = mode != VP9_NEARMV;
    var count: i32 = 0;
    var diff_found = false;
    var done = vp9_scan_neighbors_same(ctx, mi_pool, mi_grid, ref_frame, bsize, blk, mv_list, count, eb, diff_found);
    let p_idx: i64 = ctx.mi_row * hdr.mi_cols + ctx.mi_col;
    let has_prev = hdr.use_prev_frame_mvs && p_idx < prev_mvs.len;
    if !done && has_prev { done = vp9_scan_prev_same(prev_mvs[p_idx], ref_frame, mv_list, count, eb); }
    if !done && diff_found { done = vp9_scan_neighbors_diff(ctx, mi_pool, mi_grid, ref_frame, hdr.ref_frame_sign_bias[..], bsize, mv_list, count, eb); }
    if !done && has_prev { done = vp9_scan_prev_diff(prev_mvs[p_idx], ref_frame, hdr.ref_frame_sign_bias[..], mv_list, count, eb); }
    return vp9_finish_mv_cands(hdr, ctx, mv_list, mode, count, done);
}

fn vp9_scan_prev_same_packed(ref_byte: u8, p_mv0: u32, p_mv1: u32, ref_frame: i32, mv_list: Vp9Mv[:], count: i32&, eb: bool) -> bool {
    let r0 = vp9_unpack_mv_ref0(ref_byte);
    if r0 == ref_frame {
        let mv = vp9_unpack_mv_u32(p_mv0);
        return vp9_add_mv_cand(mv_list, count, mv, eb);
    }
    let r1 = vp9_unpack_mv_ref1(ref_byte);
    if r1 == ref_frame {
        let mv = vp9_unpack_mv_u32(p_mv1);
        return vp9_add_mv_cand(mv_list, count, mv, eb);
    }
    return false;
}

fn vp9_scan_prev_diff_packed(
    ref_byte:  u8,
    p_mv0:     u32,
    p_mv1:     u32,
    ref_frame: i32,
    sign_bias: const i32[:],
    mv_list:   Vp9Mv[:],
    count:     i32&,
    eb:        bool,
) -> bool {
    let r0: i64 = vp9_unpack_mv_ref0(ref_byte);
    let tr: i64 = ref_frame;
    guard tr >= 0 && tr < sign_bias.len else { return false; }
    if r0 != ref_frame && r0 > VP9_REF_INTRA && r0 < sign_bias.len {
        var mv = vp9_unpack_mv_u32(p_mv0);
        if sign_bias[r0] != sign_bias[tr] { mv.row = -mv.row; mv.col = -mv.col; }
        if vp9_add_mv_cand(mv_list, count, mv, eb) { return true; }
    }
    let r1: i64 = vp9_unpack_mv_ref1(ref_byte);
    if r1 > VP9_REF_INTRA && r1 < sign_bias.len && r1 != ref_frame && p_mv1 != p_mv0 {
        var mv = vp9_unpack_mv_u32(p_mv1);
        if sign_bias[r1] != sign_bias[tr] { mv.row = -mv.row; mv.col = -mv.col; }
        return vp9_add_mv_cand(mv_list, count, mv, eb);
    }
    return false;
}

fn vp9_find_mv_refs_packed(
    hdr:         const Vp9FrameHeader&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    mode:        i32,
    ref_frame:   i32,
    bsize:       i32,
    blk:         i32,
    mv_list:     Vp9Mv[:],
) -> i32 {
    guard mv_list.len >= 2 else { return 0; }
    mv_list[0] = Vp9Mv { .. };
    mv_list[1] = Vp9Mv { .. };
    let eb = mode != VP9_NEARMV;
    var count: i32 = 0;
    var diff_found = false;
    var done = vp9_scan_neighbors_same(ctx, mi_pool, mi_grid, ref_frame, bsize, blk, mv_list, count, eb, diff_found);
    let p_idx: i64 = ctx.mi_row * hdr.mi_cols + ctx.mi_col;
    if !done && hdr.use_prev_frame_mvs && p_idx >= 0 && p_idx < prev_mv_ref.len && p_idx < prev_mv0.len && p_idx < prev_mv1.len {
        done = vp9_scan_prev_same_packed(prev_mv_ref[p_idx], prev_mv0[p_idx], prev_mv1[p_idx], ref_frame, mv_list, count, eb);
    }
    if !done && diff_found {
        done = vp9_scan_neighbors_diff(ctx, mi_pool, mi_grid, ref_frame, hdr.ref_frame_sign_bias[..], bsize, mv_list, count, eb);
    }
    if !done && hdr.use_prev_frame_mvs && p_idx >= 0 && p_idx < prev_mv_ref.len && p_idx < prev_mv0.len && p_idx < prev_mv1.len {
        done = vp9_scan_prev_diff_packed(prev_mv_ref[p_idx], prev_mv0[p_idx], prev_mv1[p_idx], ref_frame, hdr.ref_frame_sign_bias[..], mv_list, count, eb);
    }
    return vp9_finish_mv_cands(hdr, ctx, mv_list, mode, count, done);
}

fn vp9_sub8x8_mv_b12(
    hdr:         const Vp9FrameHeader&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    mi:          const Vp9ModeInfo&,
    b_mode:      i32,
    blk:         i32,
    rf:          i32,
    ref_idx:     i32,
) -> Vp9Mv {
    let m0 = if ref_idx == 0 { mi.bmi_mv0[0] } else { mi.bmi_mv1[0] };
    if b_mode == VP9_NEARESTMV { return m0; }
    var list: Vp9Mv[2] = [Vp9Mv { .. }, Vp9Mv { .. }];
    let _ = vp9_find_mv_refs_packed(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, b_mode, rf, mi.sb_type, blk, list[..]);
    if !vp9_mv_eq(m0, list[0]) { return list[0]; }
    if !vp9_mv_eq(m0, list[1]) { return list[1]; }
    return Vp9Mv { .. };
}

fn vp9_sub8x8_mv_b3(
    hdr:         const Vp9FrameHeader&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    mi:          const Vp9ModeInfo&,
    b_mode:      i32,
    rf:          i32,
    ref_idx:     i32,
) -> Vp9Mv {
    let m2 = if ref_idx == 0 { mi.bmi_mv0[2] } else { mi.bmi_mv1[2] };
    if b_mode == VP9_NEARESTMV { return m2; }
    let m1 = if ref_idx == 0 { mi.bmi_mv0[1] } else { mi.bmi_mv1[1] };
    if !vp9_mv_eq(m2, m1) { return m1; }
    let m0 = if ref_idx == 0 { mi.bmi_mv0[0] } else { mi.bmi_mv1[0] };
    if !vp9_mv_eq(m2, m0) { return m0; }
    var list: Vp9Mv[2] = [Vp9Mv { .. }, Vp9Mv { .. }];
    let _ = vp9_find_mv_refs_packed(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, b_mode, rf, mi.sb_type, 3, list[..]);
    if !vp9_mv_eq(m2, list[0]) { return list[0]; }
    if !vp9_mv_eq(m2, list[1]) { return list[1]; }
    return Vp9Mv { .. };
}

fn vp9_append_sub8x8_mvs_for_idx(
    hdr:         const Vp9FrameHeader&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    mi:          const Vp9ModeInfo&,
    b_mode:      i32,
    blk:         i32,
    ref_idx:     i32,
) -> Vp9Mv {
    let rf = if ref_idx == 0 { mi.ref0 } else { mi.ref1 };
    if blk == 0 {
        var list: Vp9Mv[2] = [Vp9Mv { .. }, Vp9Mv { .. }];
        let n = vp9_find_mv_refs_packed(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, b_mode, rf, mi.sb_type, 0, list[..]);
        return list[if n > 1 { 1 } else { 0 }];
    }
    if blk == 1 || blk == 2 { return vp9_sub8x8_mv_b12(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi, b_mode, blk, rf, ref_idx); }
    return vp9_sub8x8_mv_b3(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi, b_mode, rf, ref_idx);
}

fn vp9_set_seg_map(seg_map: u8[:], cols: i64, row: i64, col: i64, x_mis: i64, y_mis: i64, seg_id: i32) {
    let total = (row + y_mis - 1) * cols + col + x_mis;
    guard x_mis > 0 && y_mis > 0 && row >= 0 && col >= 0 && cols >= col + x_mis && total >= 0 && total <= seg_map.len else {
        return;
    }
    let val = seg_id as! u8;
    for y in y_mis {
        let off = (row + y) * cols + col;
        for x in x_mis { seg_map[off + x] = val; }
    }
}

fn vp9_copy_seg_map(dst: u8[:], src: const u8[:], cols: i64, row: i64, col: i64, x_mis: i64, y_mis: i64) {
    let total = (row + y_mis - 1) * cols + col + x_mis;
    guard x_mis > 0 && y_mis > 0 && row >= 0 && col >= 0 && cols >= col + x_mis && total >= 0 && total <= dst.len else {
        return;
    }
    if src.len >= total {
        for y in y_mis {
            let off = (row + y) * cols + col;
            for x in x_mis { dst[off + x] = src[off + x]; }
        }
        return;
    }
    for y in y_mis {
        let off = (row + y) * cols + col;
        for x in x_mis { dst[off + x] = 0; }
    }
}

fn vp9_min_seg_map(src: const u8[:], cols: i64, row: i64, col: i64, x_mis: i64, y_mis: i64) -> i32 {
    let total = (row + y_mis - 1) * cols + col + x_mis;
    if x_mis <= 0 || y_mis <= 0 || row < 0 || col < 0 || cols < col + x_mis || total < 0 || total > src.len {
        return 0;
    }
    var best: i32 = 8;
    for y in y_mis {
        let off = (row + y) * cols + col;
        for x in x_mis {
            let v: i32 = src[off + x];
            if v < best { best = v; }
        }
    }
    return best;
}

fn vp9_read_intra_seg_id(
    hdr:     const Vp9FrameHeader&,
    ctx:     const Vp9MiContext&,
    seg_map: u8[:],
    old_map: const u8[:],
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    x_mis:   i64,
    y_mis:   i64,
) -> i32 {
    if !hdr.seg.enabled { return 0; }
    let r: i64 = ctx.mi_row;
    let c: i64 = ctx.mi_col;
    if !hdr.seg.update_map {
        vp9_copy_seg_map(seg_map, old_map, hdr.mi_cols, r, c, x_mis, y_mis);
        return 0;
    }
    let seg_id = read_tree_unp(rng, val, bc, pos, ov, src, VP9_SEGMENT_TREE[..], hdr.seg.tree_probs[..]);
    vp9_set_seg_map(seg_map, hdr.mi_cols, r, c, x_mis, y_mis, seg_id);
    return seg_id;
}

fn vp9_read_inter_seg_id(
    hdr:     const Vp9FrameHeader&,
    ctx:     const Vp9MiContext&,
    mi_pool: const Vp9ModeInfo[:],
    mi:      Vp9ModeInfo&,
    seg_map: u8[:],
    old_map: const u8[:],
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    x_mis:   i64,
    y_mis:   i64,
) -> i32 {
    if !hdr.seg.enabled { return 0; }
    let r: i64 = ctx.mi_row;
    let c: i64 = ctx.mi_col;
    let pred_id = vp9_min_seg_map(old_map, hdr.mi_cols, r, c, x_mis, y_mis);
    if !hdr.seg.update_map {
        vp9_copy_seg_map(seg_map, old_map, hdr.mi_cols, r, c, x_mis, y_mis);
        return pred_id;
    }
    var seg_id = pred_id;
    if hdr.seg.temporal_update {
        let p_ctx = vp9_get_pred_context_seg_id(ctx, mi_pool);
        mi.seg_id_predicted = read_bool_unp(rng, val, bc, pos, ov, src, hdr.seg.pred_probs[if p_ctx >= 0 && p_ctx < 3 { p_ctx } else { 0 }]);
        if mi.seg_id_predicted == 0 {
            seg_id = read_tree_unp(rng, val, bc, pos, ov, src, VP9_SEGMENT_TREE[..], hdr.seg.tree_probs[..]);
        }
    } else {
        seg_id = read_tree_unp(rng, val, bc, pos, ov, src, VP9_SEGMENT_TREE[..], hdr.seg.tree_probs[..]);
    }
    vp9_set_seg_map(seg_map, hdr.mi_cols, r, c, x_mis, y_mis, seg_id);
    return seg_id;
}

inline fn vp9_read_skip(
    hdr:     const Vp9FrameHeader&,
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    ctx:     const Vp9MiContext&,
    mi_pool: const Vp9ModeInfo[:],
    seg_id:  i32,
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
) -> i32 {
    if vp9_seg_feature_active(hdr.seg, seg_id, VP9_SEG_LVL_SKIP) { return 1; }
    let sctx = vp9_get_skip_context(ctx, mi_pool);
    let sci = if sctx >= 0 && sctx < 3 { sctx } else { 0 };
    let sk = read_bool_unp(rng, val, bc, pos, ov, src, fc.skip_probs[sci]);
    if !hdr.frame_parallel_decoding { counts.skip[sci * 2 + (sk & 1)] += 1; }
    return sk;
}

inline fn vp9_clamp_idx(v: i32, limit: i64) -> i64 {
    let vi: i64 = v;
    return if vi >= 0 && vi < limit { vi } else { 0 };
}

inline fn vp9_read_tx_32x32(
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    tctx:    i64,
    upd_cnt: bool,
) -> i32 {
    var tx = read_bool_unp(rng, val, bc, pos, ov, src, fc.tx_p32x32[tctx * 3]);
    if tx != VP9_TX_4X4 {
        tx += read_bool_unp(rng, val, bc, pos, ov, src, fc.tx_p32x32[tctx * 3 + 1]);
        if tx != VP9_TX_8X8 { tx += read_bool_unp(rng, val, bc, pos, ov, src, fc.tx_p32x32[tctx * 3 + 2]); }
    }
    if upd_cnt { counts.tx_p32x32[tctx * 4 + (tx & 3)] += 1; }
    return tx;
}

inline fn vp9_read_tx_size(
    hdr:          const Vp9FrameHeader&,
    fc:           const Vp9FrameContext&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi_pool:      const Vp9ModeInfo[:],
    bsize:        i32,
    allow_select: bool,
    rng:          u32&,
    val:          u64&,
    bc:           i32&,
    pos:          i64&,
    ov:           i64&,
    src:          const u8[:],
) -> i32 {
    guard bsize >= 0 && bsize < 13 else { return 0; }
    let max_tx = VP9_MAX_TXSIZE[bsize];
    if !allow_select || hdr.tx_mode != VP9_TX_MODE_SELECT || bsize < VP9_BS_8X8 {
        let biggest = VP9_TX_BIGGEST[hdr.tx_mode & 7];
        return if max_tx < biggest { max_tx } else { biggest };
    }
    let upd_cnt = !hdr.frame_parallel_decoding;
    let tctx = vp9_get_tx_size_context(ctx, mi_pool, bsize) & 1;
    if max_tx == VP9_TX_8X8 {
        let tx = read_bool_unp(rng, val, bc, pos, ov, src, fc.tx_p8x8[tctx]);
        if upd_cnt { counts.tx_p8x8[tctx * 2 + (tx & 1)] += 1; }
        return tx;
    }
    if max_tx == VP9_TX_16X16 {
        var tx = read_bool_unp(rng, val, bc, pos, ov, src, fc.tx_p16x16[tctx * 2]);
        if tx != VP9_TX_4X4 { tx += read_bool_unp(rng, val, bc, pos, ov, src, fc.tx_p16x16[tctx * 2 + 1]); }
        if upd_cnt { counts.tx_p16x16[tctx * 3 + vp9_clamp_idx(tx, 3)] += 1; }
        return tx;
    }
    return vp9_read_tx_32x32(rng, val, bc, pos, ov, src, fc, counts, tctx, upd_cnt);
}

inline fn vp9_read_is_inter_block(
    hdr:     const Vp9FrameHeader&,
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    ctx:     const Vp9MiContext&,
    mi_pool: const Vp9ModeInfo[:],
    seg_id:  i32,
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
) -> bool {
    if vp9_seg_feature_active(hdr.seg, seg_id, VP9_SEG_LVL_REF_FRAME) {
        return vp9_seg_data(hdr.seg, seg_id, VP9_SEG_LVL_REF_FRAME) != VP9_REF_INTRA;
    }
    let ictx = vp9_get_intra_inter_context(ctx, mi_pool) & 3;
    let is_inter = read_bool_unp(rng, val, bc, pos, ov, src, fc.intra_inter_prob[ictx]);
    if !hdr.frame_parallel_decoding { counts.intra_inter[ictx * 2 + (is_inter & 1)] += 1; }
    return is_inter != 0;
}

fn vp9_read_ref_frames(
    hdr:     const Vp9FrameHeader&,
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    ctx:     const Vp9MiContext&,
    mi_pool: const Vp9ModeInfo[:],
    seg_id:  i32,
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    ref0:    i32&,
    ref1:    i32&,
) {
    if vp9_seg_feature_active(hdr.seg, seg_id, VP9_SEG_LVL_REF_FRAME) {
        ref0 = vp9_seg_data(hdr.seg, seg_id, VP9_SEG_LVL_REF_FRAME);
        ref1 = VP9_REF_NONE;
        return;
    }
    let upd_cnt = !hdr.frame_parallel_decoding;
    var rmode = hdr.reference_mode;
    if rmode == VP9_REF_SELECT {
        let rci = vp9_clamp_idx(vp9_get_reference_mode_context(hdr, ctx, mi_pool), 5);
        rmode = read_bool_unp(rng, val, bc, pos, ov, src, fc.comp_inter_prob[rci]);
        if upd_cnt { counts.comp_inter[rci * 2 + (rmode & 1)] += 1; }
    }
    if rmode == VP9_REF_COMPOUND {
        let idx = hdr.ref_frame_sign_bias[hdr.comp_fixed_ref & 3];
        let cci = vp9_clamp_idx(vp9_get_pred_context_comp_ref_p(hdr, ctx, mi_pool), 5);
        let bit = read_bool_unp(rng, val, bc, pos, ov, src, fc.comp_ref_prob[cci]);
        if upd_cnt { counts.comp_ref[cci * 2 + (bit & 1)] += 1; }
        if idx == 0 {
            ref0 = hdr.comp_fixed_ref;
            ref1 = hdr.comp_var_ref[bit & 1];
            return;
        }
        ref0 = hdr.comp_var_ref[bit & 1];
        ref1 = hdr.comp_fixed_ref;
        return;
    }
    let c0i = vp9_clamp_idx(vp9_get_pred_context_single_ref_p1(ctx, mi_pool), 5);
    let b0 = read_bool_unp(rng, val, bc, pos, ov, src, fc.single_ref_prob[c0i * 2]);
    if upd_cnt { counts.single_ref[c0i * 4 + (b0 & 1)] += 1; }
    if b0 == 0 {
        ref0 = VP9_REF_LAST;
        ref1 = VP9_REF_NONE;
        return;
    }
    let c1i = vp9_clamp_idx(vp9_get_pred_context_single_ref_p2(ctx, mi_pool), 5);
    let b1 = read_bool_unp(rng, val, bc, pos, ov, src, fc.single_ref_prob[c1i * 2 + 1]);
    if upd_cnt { counts.single_ref[c1i * 4 + 2 + (b1 & 1)] += 1; }
    ref0 = if b1 != 0 { VP9_REF_ALTREF } else { VP9_REF_GOLDEN };
    ref1 = VP9_REF_NONE;
}

checkfree fn vp9_read_intra_mode(
    rng:   u32&,
    val:   u64&,
    bc:    i32&,
    pos:   i64&,
    ov:    i64&,
    src:   const u8[:],
    probs: const u8[:],
    off:   i64,
) -> i32 {
    guard off >= 0 && off <= probs.len - 9 else { return 0; }
    let p = probs[off..off + 9];
    if read_bool_unp(rng, val, bc, pos, ov, src, p[0]) == 0 { return 0; }
    if read_bool_unp(rng, val, bc, pos, ov, src, p[1]) == 0 { return 9; }
    if read_bool_unp(rng, val, bc, pos, ov, src, p[2]) == 0 { return 1; }
    if read_bool_unp(rng, val, bc, pos, ov, src, p[3]) == 0 {
        if read_bool_unp(rng, val, bc, pos, ov, src, p[4]) == 0 { return 2; }
        if read_bool_unp(rng, val, bc, pos, ov, src, p[5]) == 0 { return 4; }
        return 5;
    }
    if read_bool_unp(rng, val, bc, pos, ov, src, p[6]) == 0 { return 3; }
    if read_bool_unp(rng, val, bc, pos, ov, src, p[7]) == 0 { return 8; }
    if read_bool_unp(rng, val, bc, pos, ov, src, p[8]) == 0 { return 6; }
    return 7;
}

inline fn vp9_read_intra_mode_y(
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    sg:      i32,
    upd_cnt: bool,
) -> i32 {
    let ym = vp9_read_intra_mode(rng, val, bc, pos, ov, src, fc.y_mode_prob[..], (sg & 3) * 9);
    if upd_cnt { counts.y_mode[(sg & 3) * 10 + (if ym >= 0 && ym < 10 { ym } else { 0 })] += 1; }
    return ym;
}

inline fn vp9_read_inter_mode(
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    mctx:    i32,
    upd_cnt: bool,
) -> i32 {
    let mci: i64 = if mctx >= 0 && mctx < 7 { mctx } else { 0 };
    let po = mci * 3;
    var m: i32 = 2;
    if read_bool_unp(rng, val, bc, pos, ov, src, fc.inter_mode_probs[po]) != 0 {
        if read_bool_unp(rng, val, bc, pos, ov, src, fc.inter_mode_probs[po + 1]) == 0 {
            m = 0;
        } else {
            m = if read_bool_unp(rng, val, bc, pos, ov, src, fc.inter_mode_probs[po + 2]) == 0 { 1 } else { 3 };
        }
    }
    if upd_cnt { counts.inter_mode[mci * 4 + m] += 1; }
    return VP9_NEARESTMV + m;
}

fn vp9_assign_mv_pair(
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    hdr:     const Vp9FrameHeader&,
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    mode:    i32,
    mv0:     Vp9Mv&,
    mv1:     Vp9Mv&,
    ref0:    const Vp9Mv&,
    ref1:    const Vp9Mv&,
    near0:   const Vp9Mv&,
    near1:   const Vp9Mv&,
    is_comp: bool,
) -> bool {
    if mode == VP9_NEWMV {
        let upd_cnt = !hdr.frame_parallel_decoding;
        vp9_read_mv(rng, val, bc, pos, ov, src, mv0, ref0, fc.nmvc, counts, hdr.allow_high_precision_mv, upd_cnt);
        var ok = vp9_mv_valid(mv0);
        if is_comp {
            vp9_read_mv(rng, val, bc, pos, ov, src, mv1, ref1, fc.nmvc, counts, hdr.allow_high_precision_mv, upd_cnt);
            ok = ok && vp9_mv_valid(mv1);
        }
        return ok;
    }
    if mode == VP9_NEARESTMV || mode == VP9_NEARMV {
        mv0 = near0;
        mv1 = near1;
        return true;
    }
    if mode == VP9_ZEROMV {
        mv0 = Vp9Mv { .. };
        mv1 = Vp9Mv { .. };
        return true;
    }
    return false;
}

fn vp9_read_intra_frame_mode_info(
    hdr:     const Vp9FrameHeader&,
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    ctx:     const Vp9MiContext&,
    mi_pool: const Vp9ModeInfo[:],
    mi:      Vp9ModeInfo&,
    seg_map: u8[:],
    old_map: const u8[:],
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    x_mis:   i64,
    y_mis:   i64,
) {
    var lr = rng;
    var lv = val;
    var lbc = bc;
    var lp = pos;
    var lov = ov;
    mi.segment_id = vp9_read_intra_seg_id(hdr, ctx, seg_map, old_map, lr, lv, lbc, lp, lov, src, x_mis, y_mis);
    mi.skip = vp9_read_skip(hdr, fc, counts, ctx, mi_pool, mi.segment_id, lr, lv, lbc, lp, lov, src);
    mi.tx_size = vp9_read_tx_size(hdr, fc, counts, ctx, mi_pool, mi.sb_type, true, lr, lv, lbc, lp, lov, src);
    mi.ref0 = VP9_REF_INTRA;
    mi.ref1 = VP9_REF_NONE;
    let a_idx = ctx.above_idx;
    let l_idx = ctx.left_idx;
    if mi.sb_type == VP9_BS_4X4 {
        for b in 4 {
            let am = vp9_above_block_mode(mi, mi_pool, a_idx, b as! i32);
            let lm = vp9_left_block_mode(mi, mi_pool, l_idx, b as! i32);
            mi.bmi_mode[b] = vp9_read_intra_mode(lr, lv, lbc, lp, lov, src, VP9_KF_Y_MODE_PROB[..], (am * 10 + lm) * 9);
        }
        mi.mode = mi.bmi_mode[3];
    } else if mi.sb_type == VP9_BS_4X8 {
        let m0 = vp9_read_intra_mode(lr, lv, lbc, lp, lov, src, VP9_KF_Y_MODE_PROB[..], (vp9_above_block_mode(mi, mi_pool, a_idx, 0) * 10 + vp9_left_block_mode(mi, mi_pool, l_idx, 0)) * 9);
        mi.bmi_mode[0] = m0; mi.bmi_mode[2] = m0;
        let m1 = vp9_read_intra_mode(lr, lv, lbc, lp, lov, src, VP9_KF_Y_MODE_PROB[..], (vp9_above_block_mode(mi, mi_pool, a_idx, 1) * 10 + vp9_left_block_mode(mi, mi_pool, l_idx, 1)) * 9);
        mi.bmi_mode[1] = m1; mi.bmi_mode[3] = m1; mi.mode = m1;
    } else if mi.sb_type == VP9_BS_8X4 {
        let m0 = vp9_read_intra_mode(lr, lv, lbc, lp, lov, src, VP9_KF_Y_MODE_PROB[..], (vp9_above_block_mode(mi, mi_pool, a_idx, 0) * 10 + vp9_left_block_mode(mi, mi_pool, l_idx, 0)) * 9);
        mi.bmi_mode[0] = m0; mi.bmi_mode[1] = m0;
        let m2 = vp9_read_intra_mode(lr, lv, lbc, lp, lov, src, VP9_KF_Y_MODE_PROB[..], (vp9_above_block_mode(mi, mi_pool, a_idx, 2) * 10 + vp9_left_block_mode(mi, mi_pool, l_idx, 2)) * 9);
        mi.bmi_mode[2] = m2; mi.bmi_mode[3] = m2; mi.mode = m2;
    } else {
        let am = vp9_above_block_mode(mi, mi_pool, a_idx, 0);
        let lm = vp9_left_block_mode(mi, mi_pool, l_idx, 0);
        mi.mode = vp9_read_intra_mode(lr, lv, lbc, lp, lov, src, VP9_KF_Y_MODE_PROB[..], (am * 10 + lm) * 9);
    }
    mi.uv_mode = vp9_read_intra_mode(lr, lv, lbc, lp, lov, src, VP9_KF_UV_MODE_PROB[..], mi.mode * 9);
    rng = lr; val = lv; bc = lbc; pos = lp; ov = lov;
}

fn vp9_read_intra_block_mode_info(
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    mi:      Vp9ModeInfo&,
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    upd_cnt: bool,
) {
    var lr = rng;
    var lv = val;
    var lbc = bc;
    var lp = pos;
    var lov = ov;
    if mi.sb_type == VP9_BS_4X4 {
        for b in 4 { mi.bmi_mode[b] = vp9_read_intra_mode_y(lr, lv, lbc, lp, lov, src, fc, counts, 0, upd_cnt); }
        mi.mode = mi.bmi_mode[3];
    } else if mi.sb_type == VP9_BS_4X8 {
        let m0 = vp9_read_intra_mode_y(lr, lv, lbc, lp, lov, src, fc, counts, 0, upd_cnt);
        mi.bmi_mode[0] = m0; mi.bmi_mode[2] = m0;
        let m1 = vp9_read_intra_mode_y(lr, lv, lbc, lp, lov, src, fc, counts, 0, upd_cnt);
        mi.bmi_mode[1] = m1; mi.bmi_mode[3] = m1; mi.mode = m1;
    } else if mi.sb_type == VP9_BS_8X4 {
        let m0 = vp9_read_intra_mode_y(lr, lv, lbc, lp, lov, src, fc, counts, 0, upd_cnt);
        mi.bmi_mode[0] = m0; mi.bmi_mode[1] = m0;
        let m2 = vp9_read_intra_mode_y(lr, lv, lbc, lp, lov, src, fc, counts, 0, upd_cnt);
        mi.bmi_mode[2] = m2; mi.bmi_mode[3] = m2; mi.mode = m2;
    } else {
        mi.mode = vp9_read_intra_mode_y(lr, lv, lbc, lp, lov, src, fc, counts, VP9_SIZE_GROUP[mi.sb_type & 15], upd_cnt);
    }
    let ymi: i64 = if mi.mode >= 0 && mi.mode < 10 { mi.mode } else { 0 };
    mi.uv_mode = vp9_read_intra_mode(lr, lv, lbc, lp, lov, src, fc.uv_mode_prob[..], ymi * 9);
    rng = lr; val = lv; bc = lbc; pos = lp; ov = lov;
    if upd_cnt {
        let uvmi: i64 = if mi.uv_mode >= 0 && mi.uv_mode < 10 { mi.uv_mode } else { 0 };
        counts.uv_mode[ymi * 10 + uvmi] += 1;
    }
    mi.interp_filter = VP9_FILTER_BILINEAR;
    mi.ref0 = VP9_REF_INTRA;
    mi.ref1 = VP9_REF_NONE;
}

fn vp9_read_switchable_interp(
    ctx:     const Vp9MiContext&,
    mi_pool: const Vp9ModeInfo[:],
    fc:      const Vp9FrameContext&,
    counts:  Vp9FrameCounts&,
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos:     i64&,
    ov:      i64&,
    src:     const u8[:],
    upd_cnt: bool,
) -> i32 {
    let ictx = vp9_get_switchable_interp_context(ctx, mi_pool);
    let ici: i64 = if ictx >= 0 && ictx < 4 { ictx } else { 0 };
    let po = ici * 2;
    var f: i32 = 0;
    if read_bool_unp(rng, val, bc, pos, ov, src, fc.switchable_interp_prob[po]) != 0 {
        f = 1 + read_bool_unp(rng, val, bc, pos, ov, src, fc.switchable_interp_prob[po + 1]);
    }
    if upd_cnt { counts.switchable_interp[ici * 3 + f] += 1; }
    return f;
}

fn vp9_fetch_new_ref_mv(
    hdr:         const Vp9FrameHeader&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    rf:          i32,
    bsize:       i32,
) -> Vp9Mv {
    var tmp: Vp9Mv[2] = [Vp9Mv { .. }, Vp9Mv { .. }];
    let _ = vp9_find_mv_refs_packed(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, VP9_NEWMV, rf, bsize, -1, tmp[..]);
    vp9_lower_mv_precision(tmp[0], hdr.allow_high_precision_mv);
    return tmp[0];
}

fn vp9_read_one_sub8x8_blk(
    hdr:         const Vp9FrameHeader&,
    fc:          const Vp9FrameContext&,
    counts:      Vp9FrameCounts&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    mi:          Vp9ModeInfo&,
    mctx:        i32,
    j:           i64,
    nw:          i64,
    nh:          i64,
    is_comp:     bool,
    ref0:        Vp9Mv&,
    ref1:        Vp9Mv&,
    got_new:     bool&,
    last_m:      i32&,
    rng:         u32&,
    val:         u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
) -> bool {
    let bm = vp9_read_inter_mode(rng, val, bc, pos, ov, src, fc, counts, mctx, !hdr.frame_parallel_decoding);
    last_m = bm;
    var near0 = Vp9Mv { .. };
    var near1 = Vp9Mv { row: VP9_INVALID_MV, col: VP9_INVALID_MV };
    if bm == VP9_NEARESTMV || bm == VP9_NEARMV {
        near0 = vp9_append_sub8x8_mvs_for_idx(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi, bm, j as! i32, 0);
        if is_comp { near1 = vp9_append_sub8x8_mvs_for_idx(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi, bm, j as! i32, 1); }
    } else if bm == VP9_NEWMV && !got_new {
        ref0 = vp9_fetch_new_ref_mv(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi.ref0, mi.sb_type);
        if is_comp { ref1 = vp9_fetch_new_ref_mv(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi.ref1, mi.sb_type); }
        got_new = true;
    }
    var m0 = Vp9Mv { .. };
    var m1 = Vp9Mv { .. };
    if !vp9_assign_mv_pair(rng, val, bc, pos, ov, src, hdr, fc, counts, bm, m0, m1, ref0, ref1, near0, near1, is_comp) { return false; }
    let ji = j & 3;
    mi.bmi_mv0[ji] = m0;
    mi.bmi_mv1[ji] = m1;
    if nh == 2 && ji + 2 < 4 { mi.bmi_mv0[ji + 2] = m0; mi.bmi_mv1[ji + 2] = m1; }
    if nw == 2 && ji + 1 < 4 { mi.bmi_mv0[ji + 1] = m0; mi.bmi_mv1[ji + 1] = m1; }
    return true;
}

fn vp9_read_inter_sub8x8(
    hdr:         const Vp9FrameHeader&,
    fc:          const Vp9FrameContext&,
    counts:      Vp9FrameCounts&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    mi:          Vp9ModeInfo&,
    mctx:        i32,
    is_comp:     bool,
    rng:         u32&,
    val:         u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
) -> bool {
    let bs: i64 = mi.sb_type;
    guard bs >= 0 && bs < 13 else { return false; }
    let nw: i64 = 1 << VP9_B_WIDTH_LOG2[bs];
    let nh: i64 = 1 << VP9_B_HEIGHT_LOG2[bs];
    var ref0 = Vp9Mv { .. };
    var ref1 = Vp9Mv { .. };
    var got_new = false;
    var last_mode: i32 = 0;
    for b in 4 {
        let idy = b / 2;
        let idx = b & 1;
        if (idy & (nh - 1)) != 0 || (idx & (nw - 1)) != 0 { continue; }
        if !vp9_read_one_sub8x8_blk(hdr, fc, counts, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi, mctx, b, nw, nh, is_comp, ref0, ref1, got_new, last_mode, rng, val, bc, pos, ov, src) {
            return false;
        }
    }
    mi.mode = last_mode;
    mi.mv0 = mi.bmi_mv0[3];
    mi.mv1 = mi.bmi_mv1[3];
    return true;
}

fn vp9_fetch_inter_refs(
    hdr:         const Vp9FrameHeader&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    mi:          const Vp9ModeInfo&,
    is_comp:     bool,
    ref0:        Vp9Mv&,
    ref1:        Vp9Mv&,
) {
    var tmp: Vp9Mv[2] = [Vp9Mv { .. }, Vp9Mv { .. }];
    let n0 = vp9_find_mv_refs_packed(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi.mode, mi.ref0, mi.sb_type, -1, tmp[..]);
    let i0: i64 = if n0 > 1 { 1 } else { 0 };
    vp9_lower_mv_precision(tmp[i0], hdr.allow_high_precision_mv);
    ref0 = tmp[i0];
    if is_comp {
        let n1 = vp9_find_mv_refs_packed(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi.mode, mi.ref1, mi.sb_type, -1, tmp[..]);
        let i1: i64 = if n1 > 1 { 1 } else { 0 };
        vp9_lower_mv_precision(tmp[i1], hdr.allow_high_precision_mv);
        ref1 = tmp[i1];
    }
}

fn vp9_read_inter_block_mode_info(
    hdr:         const Vp9FrameHeader&,
    fc:          const Vp9FrameContext&,
    counts:      Vp9FrameCounts&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    mi:          Vp9ModeInfo&,
    rng:         u32&,
    val:         u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
) -> bool {
    var lr = rng;
    var lv = val;
    var lbc = bc;
    var lp = pos;
    var lov = ov;
    var r0: i32 = 0;
    var r1: i32 = 0;
    vp9_read_ref_frames(hdr, fc, counts, ctx, mi_pool, mi.segment_id, lr, lv, lbc, lp, lov, src, r0, r1);
    mi.ref0 = r0;
    mi.ref1 = r1;
    let is_comp = vp9_has_second_ref(mi);
    let mctx = vp9_get_mode_context(ctx, mi_pool, mi_grid, mi.sb_type);
    if vp9_seg_feature_active(hdr.seg, mi.segment_id, VP9_SEG_LVL_SKIP) {
        mi.mode = VP9_ZEROMV;
        if mi.sb_type < VP9_BS_8X8 { rng = lr; val = lv; bc = lbc; pos = lp; ov = lov; return false; }
    } else if mi.sb_type >= VP9_BS_8X8 {
        mi.mode = vp9_read_inter_mode(lr, lv, lbc, lp, lov, src, fc, counts, mctx, !hdr.frame_parallel_decoding);
    }
    mi.interp_filter = if hdr.interp_filter == VP9_FILTER_SWITCHABLE {
        vp9_read_switchable_interp(ctx, mi_pool, fc, counts, lr, lv, lbc, lp, lov, src, !hdr.frame_parallel_decoding)
    } else {
        hdr.interp_filter
    };
    if mi.sb_type < VP9_BS_8X8 {
        let ok_sub = vp9_read_inter_sub8x8(hdr, fc, counts, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi, mctx, is_comp, lr, lv, lbc, lp, lov, src);
        rng = lr; val = lv; bc = lbc; pos = lp; ov = lov;
        return ok_sub;
    }
    var ref0 = Vp9Mv { .. };
    var ref1 = Vp9Mv { .. };
    if mi.mode != VP9_ZEROMV {
        vp9_fetch_inter_refs(hdr, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi, is_comp, ref0, ref1);
    }
    let ok_mv = vp9_assign_mv_pair(lr, lv, lbc, lp, lov, src, hdr, fc, counts, mi.mode, mi.mv0, mi.mv1, ref0, ref1, ref0, ref1, is_comp);
    rng = lr; val = lv; bc = lbc; pos = lp; ov = lov;
    return ok_mv;
}

checkfree inline fn vp9_write_cur_mv_block(
    cur_mv0:    u32[:],
    cur_mv1:    u32[:],
    cur_mv_ref: u8[:],
    mi:         const Vp9ModeInfo&,
    mi_row:     i32,
    mi_col:     i32,
    mi_cols:    i32,
    x_mis:      i64,
    y_mis:      i64,
) {
    if x_mis <= 0 || y_mis <= 0 || mi_row < 0 || mi_col < 0 || mi_cols <= 0 { return; }
    let cols: i64 = mi_cols;
    let col0: i64 = mi_col;
    let row0: i64 = mi_row;
    guard cols >= col0 + x_mis else { return; }
    let max_idx = (row0 + y_mis - 1) * cols + col0 + x_mis;
    guard max_idx >= 0 && max_idx <= cur_mv0.len && max_idx <= cur_mv1.len && max_idx <= cur_mv_ref.len else {
        return;
    }
    let pk_mv0 = vp9_pack_mv_u32(mi.mv0);
    let pk_mv1 = vp9_pack_mv_u32(mi.mv1);
    let pk_ref = vp9_pack_mv_refs_u8(mi.ref0, mi.ref1);
    for h in y_mis {
        let base = (row0 + h) * cols + col0;
        let base_end = base + x_mis;
        guard base >= 0 && base_end >= base && base_end <= cur_mv0.len && base_end <= cur_mv1.len && base_end <= cur_mv_ref.len else {
            return;
        }
        for idx in base..base_end {
            cur_mv0[idx] = pk_mv0;
            cur_mv1[idx] = pk_mv1;
            cur_mv_ref[idx] = pk_ref;
        }
    }
}

fn vp9_read_mode_info(
    hdr:         const Vp9FrameHeader&,
    fc:          const Vp9FrameContext&,
    counts:      Vp9FrameCounts&,
    ctx:         const Vp9MiContext&,
    mi_pool:     const Vp9ModeInfo[:],
    mi_grid:     const i32[:],
    prev_mv0:    const u32[:],
    prev_mv1:    const u32[:],
    prev_mv_ref: const u8[:],
    cur_mv0:     u32[:],
    cur_mv1:     u32[:],
    cur_mv_ref:  u8[:],
    mi:          Vp9ModeInfo&,
    seg_map:     u8[:],
    old_map:     const u8[:],
    d:           Vp8BoolDecoder&,
    src:         const u8[:],
    x_mis:       i64,
    y_mis:       i64,
) -> bool {
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    if vp9_is_intra_only(hdr) {
        vp9_read_intra_frame_mode_info(hdr, fc, counts, ctx, mi_pool, mi, seg_map, old_map, rng, val, bc, pos, ov, src, x_mis, y_mis);
        d.range = rng; d.value = val; d.bit_count = bc; d.pos = pos; d.overread_bytes = ov;
        return true;
    }
    mi.segment_id = vp9_read_inter_seg_id(hdr, ctx, mi_pool, mi, seg_map, old_map, rng, val, bc, pos, ov, src, x_mis, y_mis);
    mi.skip = vp9_read_skip(hdr, fc, counts, ctx, mi_pool, mi.segment_id, rng, val, bc, pos, ov, src);
    let is_inter = vp9_read_is_inter_block(hdr, fc, counts, ctx, mi_pool, mi.segment_id, rng, val, bc, pos, ov, src);
    mi.tx_size = vp9_read_tx_size(hdr, fc, counts, ctx, mi_pool, mi.sb_type, mi.skip == 0 || !is_inter, rng, val, bc, pos, ov, src);
    var ok = true;
    if is_inter {
        ok = vp9_read_inter_block_mode_info(hdr, fc, counts, ctx, mi_pool, mi_grid, prev_mv0, prev_mv1, prev_mv_ref, mi, rng, val, bc, pos, ov, src);
    } else {
        vp9_read_intra_block_mode_info(fc, counts, mi, rng, val, bc, pos, ov, src, !hdr.frame_parallel_decoding);
    }
    d.range = rng; d.value = val; d.bit_count = bc; d.pos = pos; d.overread_bytes = ov;
    vp9_write_cur_mv_block(cur_mv0, cur_mv1, cur_mv_ref, mi, ctx.mi_row, ctx.mi_col, hdr.mi_cols, x_mis, y_mis);
    return ok;
}
