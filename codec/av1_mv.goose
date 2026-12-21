// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 motion vector candidate stack (spatial + temporal MFMV) and warped affine estimation.
namespace kometa_video;

const AV1_MV_INVALID_COMP: i16 = -32768;

const AV1_DIV_MULT: u16[32] = [
    0, 16384, 8192, 5461, 4096, 3276, 2730, 2340,
    2048, 1820, 1638, 1489, 1365, 1260, 1170, 1092,
    1024, 963, 910, 862, 819, 780, 744, 712,
    682, 655, 630, 606, 585, 564, 546, 528,
];

const AV1_WARP_DIV_LUT: u16[257] = [
    16384, 16320, 16257, 16194, 16132, 16070, 16009, 15948, 15888, 15828, 15768,
    15709, 15650, 15592, 15534, 15477, 15420, 15364, 15308, 15252, 15197, 15142,
    15087, 15033, 14980, 14926, 14873, 14821, 14769, 14717, 14665, 14614, 14564,
    14513, 14463, 14413, 14364, 14315, 14266, 14218, 14170, 14122, 14075, 14028,
    13981, 13935, 13888, 13843, 13797, 13752, 13707, 13662, 13618, 13574, 13530,
    13487, 13443, 13400, 13358, 13315, 13273, 13231, 13190, 13148, 13107, 13066,
    13026, 12985, 12945, 12906, 12866, 12827, 12788, 12749, 12710, 12672, 12633,
    12596, 12558, 12520, 12483, 12446, 12409, 12373, 12336, 12300, 12264, 12228,
    12193, 12157, 12122, 12087, 12053, 12018, 11984, 11950, 11916, 11882, 11848,
    11815, 11782, 11749, 11716, 11683, 11651, 11619, 11586, 11555, 11523, 11491,
    11460, 11429, 11398, 11367, 11336, 11305, 11275, 11245, 11215, 11185, 11155,
    11125, 11096, 11067, 11038, 11009, 10980, 10951, 10923, 10894, 10866, 10838,
    10810, 10782, 10755, 10727, 10700, 10673, 10645, 10618, 10592, 10565, 10538,
    10512, 10486, 10460, 10434, 10408, 10382, 10356, 10331, 10305, 10280, 10255,
    10230, 10205, 10180, 10156, 10131, 10107, 10082, 10058, 10034, 10010, 9986,
    9963, 9939, 9916, 9892, 9869, 9846, 9823, 9800, 9777, 9754, 9732,
    9709, 9687, 9664, 9642, 9620, 9598, 9576, 9554, 9533, 9511, 9489,
    9468, 9447, 9425, 9404, 9383, 9362, 9341, 9321, 9300, 9279, 9259,
    9239, 9218, 9198, 9178, 9158, 9138, 9118, 9098, 9079, 9059, 9039,
    9020, 9001, 8981, 8962, 8943, 8924, 8905, 8886, 8867, 8849, 8830,
    8812, 8793, 8775, 8756, 8738, 8720, 8702, 8684, 8666, 8648, 8630,
    8613, 8595, 8577, 8560, 8542, 8525, 8508, 8490, 8473, 8456, 8439,
    8422, 8405, 8389, 8372, 8355, 8339, 8322, 8306, 8289, 8273, 8257,
    8240, 8224, 8208, 8192,
];

struct Av1Mv {
    x: i16 = 0,
    y: i16 = 0,
}

struct Av1RefMvCand {
    mv0:    Av1Mv = Av1Mv {},
    mv1:    Av1Mv = Av1Mv {},
    weight: i32   = 0,
}

struct Av1RefMvBlock {
    mv0:  Av1Mv = Av1Mv {},
    mv1:  Av1Mv = Av1Mv {},
    ref0: i8    = -1,
    ref1: i8    = -1,
    bs:   u8    = 0,
    mf:   u8    = 0,
}

struct Av1TempMvBlock {
    mv:      Av1Mv,
    ref_idx: u8,
}

fn av1_mv_invalid() -> Av1Mv {
    return Av1Mv { x: AV1_MV_INVALID_COMP, y: AV1_MV_INVALID_COMP };
}

fn av1_mv_zero() -> Av1Mv {
    return Av1Mv { x: 0, y: 0 };
}

fn av1_mv_is_invalid(mv: Av1Mv) -> bool {
    return mv.x == AV1_MV_INVALID_COMP && mv.y == AV1_MV_INVALID_COMP;
}

inline fn av1_pack_mv_u32(mv: Av1Mv) -> u32 {
    return (((mv.y as! u16) as! u32) << 16) | (mv.x as! u16);
}

inline fn av1_unpack_mv_u32(v: u32) -> Av1Mv {
    return Av1Mv { x: (v & 0xffff) as! i16, y: (v >> 16) as! i16 };
}

fn av1_mv_eq(a: Av1Mv, b: Av1Mv) -> bool {
    return a.x == b.x && a.y == b.y;
}

fn av1_mv_pair_eq(a0: Av1Mv, a1: Av1Mv, b0: Av1Mv, b1: Av1Mv) -> bool {
    return a0.x == b0.x && a0.y == b0.y && a1.x == b1.x && a1.y == b1.y;
}

fn av1_apply_sign_i32(v: i32, s: i32) -> i32 {
    return if s < 0 { -v } else { v };
}

checkfree inline fn av1_apply_sign_i64(v: i32, s: i64) -> i32 {
    return if s < 0 { -v } else { v };
}

checkfree inline fn av1_mv_apply_sign_bool(v: Av1Mv, neg: bool) -> Av1Mv {
    if !neg { return v; }
    return Av1Mv { x: -v.x, y: -v.y };
}

checkfree inline fn av1_fix_int_mv_precision(mv: Av1Mv&) {
    let x: i32 = mv.x;
    let y: i32 = mv.y;
    mv.x = ((x - (x >> 15) + 3) & ~7) as! i16;
    mv.y = ((y - (y >> 15) + 3) & ~7) as! i16;
}

inline fn av1_get_gmv_2d(gmv: const Av1WarpedParams&, bx4: i32, by4: i32, bw4: i32, bh4: i32, hdr: const Av1FrameHeader&) -> Av1Mv {
    if gmv.wm_type == AV1_WM_IDENTITY { return av1_mv_zero(); }
    if gmv.wm_type == AV1_WM_TRANSLATION {
        var res = Av1Mv { x: (gmv.matrix[0] >> 13) as! i16, y: (gmv.matrix[1] >> 13) as! i16 };
        if hdr.force_integer_mv { av1_fix_int_mv_precision(res); }
        return res;
    }
    let x = bx4 * 4 + bw4 * 2 - 1;
    let y = by4 * 4 + bh4 * 2 - 1;
    let xc = (gmv.matrix[2] - 65536) * x + gmv.matrix[3] * y + gmv.matrix[0];
    let yc = (gmv.matrix[5] - 65536) * y + gmv.matrix[4] * x + gmv.matrix[1];
    let hp0:   i32 = if hdr.hp { 0 } else { 1 };
    let shift: i32 = 16 - (3 - hp0);
    let rnd:   i32 = (1 << shift) >> 1;
    var res = Av1Mv {
        x: (av1_apply_sign_i32(((av1_iabs(xc) + rnd) >> shift) << hp0, xc)) as! i16,
        y: (av1_apply_sign_i32(((av1_iabs(yc) + rnd) >> shift) << hp0, yc)) as! i16,
    };
    if hdr.force_integer_mv { av1_fix_int_mv_precision(res); }
    return res;
}

root struct Av1RefMvFrame {
    iw4:               i32                 = 0,
    ih4:               i32                 = 0,
    iw8:               i32                 = 0,
    ih8:               i32                 = 0,
    sbsz:              i32                 = 16,
    use_ref_frame_mvs: bool                = false,
    hp:                bool                = false,
    force_integer_mv:  bool                = false,
    sign_bias:         u8[7]               = [0; 7],
    mfmv_sign:         u8[7]               = [0; 7],
    pocdiff:           i8[7]               = [0; 7],
    mfmv_ref:          u8[3]               = [0; 3],
    mfmv_ref2cur:      i8[3]               = [0; 3],
    mfmv_ref2ref:      u8[21]              = [0; 21],
    n_mfmvs:           i32                 = 0,
    rp_stride:         i64                 = 0,
    r_stride:          i64                 = 0,
    rp_frame_len:      i64                 = 0,
    cur_rp_slot:       i32                 = 0,
    ref_rp_slot:       i32[7]              = [-1; 7],
    r:                 Av1RefMvBlock[>..]  = [],
    rp_proj:           Av1TempMvBlock[>..] = [],
    rp_pool_mv:        u32[>..]            = [],
    rp_pool_ref:       u8[>..]             = [],
}

struct Av1RefMvTile {
    r_off:          i64[37] = [-1; 37],
    tile_col_start: i32     = 0,
    tile_col_end:   i32     = 0,
    tile_row_start: i32     = 0,
    tile_row_end:   i32     = 0,
}

checkfree inline fn av1_mv_fix_prec(hp: bool, force_int: bool, mv: Av1Mv&) {
    if force_int {
        av1_fix_int_mv_precision(mv);
    } else if !hp {
        let x: i32 = mv.x;
        let y: i32 = mv.y;
        mv.x = ((x - (x >> 15)) & ~1) as! i16;
        mv.y = ((y - (y >> 15)) & ~1) as! i16;
    }
}

fn av1_mv_projection(mv: Av1Mv, num: i32, den: i32) -> Av1Mv {
    let frac = num * AV1_DIV_MULT[den];
    let y = mv.y * frac;
    let x = mv.x * frac;
    return Av1Mv {
        x: av1_iclip((x + 8192 + (x >> 31)) >> 14, -16383, 16383) as! i16,
        y: av1_iclip((y + 8192 + (y >> 31)) >> 14, -16383, 16383) as! i16,
    };
}

fn av1_push_single_cand(mvstack: Av1RefMvCand[:], cnt: i32&, cand: Av1Mv, weight: i32) {
    let last = cnt;
    for m in 0..last {
        if av1_mv_eq(mvstack[m].mv0, cand) {
            mvstack[m].weight += weight;
            return;
        }
    }
    if last < 8 {
        mvstack[last].mv0 = cand;
        mvstack[last].weight = weight;
        cnt = last + 1;
    }
}

fn av1_push_comp_cand(mvstack: Av1RefMvCand[:], cnt: i32&, mv0: Av1Mv, mv1: Av1Mv, weight: i32) {
    let last = cnt;
    for n in 0..last {
        if av1_mv_pair_eq(mvstack[n].mv0, mvstack[n].mv1, mv0, mv1) {
            mvstack[n].weight += weight;
            return;
        }
    }
    if last < 8 {
        mvstack[last].mv0 = mv0;
        mvstack[last].mv1 = mv1;
        mvstack[last].weight = weight;
        cnt = last + 1;
    }
}

fn av1_pick_spatial_mv(b: const Av1RefMvBlock&, slot: i32, gmv: Av1Mv) -> Av1Mv {
    if (b.mf & 1) != 0 && !av1_mv_is_invalid(gmv) { return gmv; }
    return if slot == 0 { b.mv0 } else { b.mv1 };
}

fn av1_add_spatial_single(
    mvstack:    Av1RefMvCand[:],
    cnt:        i32&,
    weight:     i32,
    b:          const Av1RefMvBlock&,
    ref0:       i32,
    gmv0:       Av1Mv,
    have_newmv: i32&,
    have_refmv: i32&,
) {
    let slot: i32 = if b.ref0 == ref0 { 0 } else if b.ref1 == ref0 { 1 } else { return; };
    let cmv = av1_pick_spatial_mv(b, slot, gmv0);
    if av1_mv_is_invalid(cmv) { return; }
    have_refmv = 1;
    have_newmv |= b.mf >> 1;
    av1_push_single_cand(mvstack, cnt, cmv, weight);
}

fn av1_add_spatial_cand(
    mvstack:    Av1RefMvCand[:],
    cnt:        i32&,
    weight:     i32,
    b:          const Av1RefMvBlock&,
    ref0:       i32,
    ref1:       i32,
    gmv0:       Av1Mv,
    gmv1:       Av1Mv,
    have_newmv: i32&,
    have_refmv: i32&,
) {
    if ref1 == -1 {
        av1_add_spatial_single(mvstack, cnt, weight, b, ref0, gmv0, have_newmv, have_refmv);
        return;
    }
    guard b.ref0 == ref0 && b.ref1 == ref1 else { return; }
    let m0 = av1_pick_spatial_mv(b, 0, gmv0);
    let m1 = av1_pick_spatial_mv(b, 1, gmv1);
    have_refmv = 1;
    have_newmv |= b.mf >> 1;
    av1_push_comp_cand(mvstack, cnt, m0, m1, weight);
}

fn av1_scan_row(
    rf:         const Av1RefMvFrame&,
    mvstack:    Av1RefMvCand[:],
    cnt:        i32&,
    ref0:       i32,
    ref1:       i32,
    gmv0:       Av1Mv,
    gmv1:       Av1Mv,
    row_off:    i64,
    bx4:        i32,
    bw4:        i32,
    w4:         i32,
    max_rows:   i32,
    step:       i32,
    have_newmv: i32&,
    have_rows:  i32&,
) -> i32 {
    let first_bs = rf.r[row_off + bx4].bs as! i32;
    let cand_bw4 = AV1_BLOCK_DIMS[first_bs * 4] as! i32;
    let cand_bh4 = AV1_BLOCK_DIMS[first_bs * 4 + 1] as! i32;
    var len = av1_imax(step, av1_imin(bw4, cand_bw4));
    if bw4 <= cand_bw4 {
        let weight = if bw4 == 1 { 2 } else { av1_imax(2, av1_imin(2 * max_rows, cand_bh4)) };
        av1_add_spatial_cand(mvstack, cnt, len * weight, rf.r[row_off + bx4], ref0, ref1, gmv0, gmv1, have_newmv, have_rows);
        return weight >> 1;
    }
    var x: i32 = 0;
    for _ in 0..32 {
        let idx = row_off + (bx4 + x);
        av1_add_spatial_cand(mvstack, cnt, len * 2, rf.r[idx], ref0, ref1, gmv0, gmv1, have_newmv, have_rows);
        x += len;
        if x >= w4 { return 1; }
        let bs = rf.r[row_off + (bx4 + x)].bs as! i32;
        len = av1_imax(step, AV1_BLOCK_DIMS[bs * 4]);
    }
    return 1;
}

fn av1_scan_col(
    rf:         const Av1RefMvFrame&,
    rt:         const Av1RefMvTile&,
    mvstack:    Av1RefMvCand[:],
    cnt:        i32&,
    ref0:       i32,
    ref1:       i32,
    gmv0:       Av1Mv,
    gmv1:       Av1Mv,
    base_y:     i32,
    bx4:        i32,
    bh4:        i32,
    h4:         i32,
    max_cols:   i32,
    step:       i32,
    have_newmv: i32&,
    have_cols:  i32&,
) -> i32 {
    let first_b = rf.r[rt.r_off[base_y] + bx4];
    let first_bs = first_b.bs as! i32;
    let cand_bw4 = AV1_BLOCK_DIMS[first_bs * 4] as! i32;
    let cand_bh4 = AV1_BLOCK_DIMS[first_bs * 4 + 1] as! i32;
    var len = av1_imax(step, av1_imin(bh4, cand_bh4));
    if bh4 <= cand_bh4 {
        let weight = if bh4 == 1 { 2 } else { av1_imax(2, av1_imin(2 * max_cols, cand_bw4)) };
        av1_add_spatial_cand(mvstack, cnt, len * weight, first_b, ref0, ref1, gmv0, gmv1, have_newmv, have_cols);
        return weight >> 1;
    }
    var y: i32 = 0;
    for _ in 0..32 {
        let cur_b = rf.r[rt.r_off[base_y + y] + bx4];
        av1_add_spatial_cand(mvstack, cnt, len * 2, cur_b, ref0, ref1, gmv0, gmv1, have_newmv, have_cols);
        y += len;
        if y >= h4 { return 1; }
        let nxt_bs = rf.r[rt.r_off[base_y + y] + bx4].bs as! i32;
        len = av1_imax(step, AV1_BLOCK_DIMS[nxt_bs * 4 + 1]);
    }
    return 1;
}

fn av1_add_temporal_cand(
    rf:        const Av1RefMvFrame&,
    mvstack:   Av1RefMvCand[:],
    cnt:       i32&,
    rb:        Av1TempMvBlock,
    ref0:      i32,
    ref1:      i32,
    check_gmv: bool,
    gmv_ctx:   i32&,
    tgmv0:     Av1Mv,
    weight:    i32,
) {
    if av1_mv_is_invalid(rb.mv) { return; }
    var mv = av1_mv_projection(rb.mv, rf.pocdiff[ref0 - 1], rb.ref_idx);
    av1_mv_fix_prec(rf.hp, rf.force_integer_mv, mv);
    if ref1 == -1 {
        if check_gmv {
            let dx = av1_iabs(mv.x - tgmv0.x);
            let dy = av1_iabs(mv.y - tgmv0.y);
            gmv_ctx = if (dx | dy) >= 16 { 1 } else { 0 };
        }
        av1_push_single_cand(mvstack, cnt, mv, weight);
        return;
    }
    var mv1 = av1_mv_projection(rb.mv, rf.pocdiff[ref1 - 1], rb.ref_idx);
    av1_mv_fix_prec(rf.hp, rf.force_integer_mv, mv1);
    av1_push_comp_cand(mvstack, cnt, mv, mv1, weight);
}

fn av1_sort_mvstack(mvstack: Av1RefMvCand[:], start: i32, end: i32) {
    for i in (start + 1)..end {
        if mvstack[i].weight <= mvstack[i - 1].weight { continue; }
        let tmp = mvstack[i];
        var j = i;
        while j > start && tmp.weight > mvstack[j - 1].weight {
            mvstack[j] = mvstack[j - 1];
            j -= 1;
        }
        mvstack[j] = tmp;
    }
}

fn av1_add_comp_ext_one(
    mvstack:   Av1RefMvCand[:],
    base:      i32,
    sc:        i32[4]&,
    cand_ref:  i32,
    cand_mv:   Av1Mv,
    ref0:      i32,
    ref1:      i32,
    sign0:     i32,
    sign1:     i32,
    sign_bias: const u8[7]&,
) {
    let sb = sign_bias[cand_ref - 1] as! i32;
    let m0 = av1_mv_apply_sign_bool(cand_mv, (sign0 ^ sb) != 0);
    let m1 = av1_mv_apply_sign_bool(cand_mv, (sign1 ^ sb) != 0);
    if cand_ref == ref0 {
        if sc[0] < 2 { mvstack[base + sc[0]].mv0 = cand_mv; sc[0] += 1; }
        if sc[3] < 2 { mvstack[base + 2 + sc[3]].mv1 = m1; sc[3] += 1; }
    } else if cand_ref == ref1 {
        if sc[1] < 2 { mvstack[base + sc[1]].mv1 = cand_mv; sc[1] += 1; }
        if sc[2] < 2 { mvstack[base + 2 + sc[2]].mv0 = m0; sc[2] += 1; }
    } else {
        if sc[2] < 2 { mvstack[base + 2 + sc[2]].mv0 = m0; sc[2] += 1; }
        if sc[3] < 2 { mvstack[base + 2 + sc[3]].mv1 = m1; sc[3] += 1; }
    }
}

fn av1_add_compound_ext(
    mvstack:   Av1RefMvCand[:],
    base:      i32,
    sc:        i32[4]&,
    cand_b:    const Av1RefMvBlock&,
    sign0:     i32,
    sign1:     i32,
    ref0:      i32,
    ref1:      i32,
    sign_bias: const u8[7]&,
) {
    let r0 = cand_b.ref0 as! i32;
    if r0 <= 0 { return; }
    av1_add_comp_ext_one(mvstack, base, sc, r0, cand_b.mv0, ref0, ref1, sign0, sign1, sign_bias);
    let r1 = cand_b.ref1 as! i32;
    if r1 <= 0 { return; }
    av1_add_comp_ext_one(mvstack, base, sc, r1, cand_b.mv1, ref0, ref1, sign0, sign1, sign_bias);
}

fn av1_add_single_ext(
    mvstack:   Av1RefMvCand[:],
    cnt:       i32&,
    cand_b:    const Av1RefMvBlock&,
    sign:      i32,
    sign_bias: const u8[7]&,
) {
    let r0 = cand_b.ref0 as! i32;
    if r0 <= 0 { return; }
    let m0 = av1_mv_apply_sign_bool(cand_b.mv0, (sign ^ sign_bias[r0 - 1]) != 0);
    av1_push_single_cand_exact(mvstack, cnt, m0);
    let r1 = cand_b.ref1 as! i32;
    if r1 <= 0 { return; }
    let m1 = av1_mv_apply_sign_bool(cand_b.mv1, (sign ^ sign_bias[r1 - 1]) != 0);
    av1_push_single_cand_exact(mvstack, cnt, m1);
}

fn av1_push_single_cand_exact(mvstack: Av1RefMvCand[:], cnt: i32&, cand_mv: Av1Mv) {
    let last = cnt;
    for m in 0..last {
        if av1_mv_eq(mvstack[m].mv0, cand_mv) { return; }
    }
    if last < 8 {
        mvstack[last].mv0 = cand_mv;
        mvstack[last].weight = 2;
        cnt = last + 1;
    }
}

fn av1_cand_axis(c: const Av1RefMvCand&, axis: i32) -> Av1Mv {
    return if axis == 0 { c.mv0 } else { c.mv1 };
}

fn av1_set_cand_axis(c: Av1RefMvCand&, axis: i32, mv: Av1Mv) {
    if axis == 0 { c.mv0 = mv; } else { c.mv1 = mv; }
}

fn av1_merge_comp_ext_axis(mvstack: Av1RefMvCand[:], base: i32, sc: const i32[4]&, axis: i32, tgmv: Av1Mv) {
    var m = sc[axis];
    if m >= 2 { return; }
    let l = sc[axis + 2];
    if l > 0 {
        av1_set_cand_axis(mvstack[base + m], axis, av1_cand_axis(mvstack[base + 2], axis));
        m += 1;
        if m == 2 { return; }
        if l == 2 {
            av1_set_cand_axis(mvstack[base + 1], axis, av1_cand_axis(mvstack[base + 3], axis));
            return;
        }
    }
    while m < 2 {
        av1_set_cand_axis(mvstack[base + m], axis, tgmv);
        m += 1;
    }
}

fn av1_clamp_mvs(mvstack: Av1RefMvCand[:], cnt: i32, bx4: i32, by4: i32, bw4: i32, bh4: i32, iw4: i32, ih4: i32, is_comp: bool) {
    let left = -(bx4 + bw4 + 4) * 32;
    let right = (iw4 - bx4 + 4) * 32;
    let top = -(by4 + bh4 + 4) * 32;
    let bottom = (ih4 - by4 + 4) * 32;
    for n in 0..cnt {
        mvstack[n].mv0.x = av1_iclip(mvstack[n].mv0.x, left, right) as! i16;
        mvstack[n].mv0.y = av1_iclip(mvstack[n].mv0.y, top, bottom) as! i16;
        if is_comp {
            mvstack[n].mv1.x = av1_iclip(mvstack[n].mv1.x, left, right) as! i16;
            mvstack[n].mv1.y = av1_iclip(mvstack[n].mv1.y, top, bottom) as! i16;
        }
    }
}

fn av1_temporal_same_run(a: Av1TempMvBlock, b: Av1TempMvBlock) -> bool {
    if !av1_mv_eq(a.mv, b.mv) { return false; }
    return av1_mv_is_invalid(a.mv) || a.ref_idx == b.ref_idx;
}

fn av1_find_temporal_corners(
    rf:      const Av1RefMvFrame&,
    rt:      const Av1RefMvTile&,
    mvstack: Av1RefMvCand[:],
    cnt:     i32&,
    ref0:    i32,
    ref1:    i32,
    bx4:     i32,
    by4:     i32,
    bw4:     i32,
    bh4:     i32,
    tgmv0:   Av1Mv,
) {
    if av1_imin(bw4, bh4) < 2 || av1_imax(bw4, bh4) >= 16 { return; }
    let by8 = by4 >> 1;
    let bx8 = bx4 >> 1;
    let bh8 = bh4 >> 1;
    let bw8 = bw4 >> 1;
    let stride = rf.rp_stride;
    let row_off = ((by8 & 15) + bh8) * stride + bx8;
    let max_y = av1_imin(rt.tile_row_end >> 1, (by8 & ~7) + 8);
    let has_bot = by8 + bh8 < max_y;
    var dummy: i32 = 0;
    if has_bot && bx8 - 1 >= av1_imax(rt.tile_col_start >> 1, bx8 & ~7) {
        av1_add_temporal_cand(rf, mvstack, cnt, rf.rp_proj[row_off - 1], ref0, ref1, false, dummy, tgmv0, 2);
    }
    if bx8 + bw8 < av1_imin(rt.tile_col_end >> 1, (bx8 & ~7) + 8) {
        if has_bot {
            av1_add_temporal_cand(rf, mvstack, cnt, rf.rp_proj[row_off + bw8], ref0, ref1, false, dummy, tgmv0, 2);
        }
        if by8 + bh8 - 1 < max_y {
            av1_add_temporal_cand(rf, mvstack, cnt, rf.rp_proj[row_off + bw8 - stride], ref0, ref1, false, dummy, tgmv0, 2);
        }
    }
}

fn av1_find_temporal_row(
    rf:        const Av1RefMvFrame&,
    mvstack:   Av1RefMvCand[:],
    cnt:       i32&,
    ref0:      i32,
    ref1:      i32,
    tgmv0:     Av1Mv,
    row_off:   i64,
    x_start:   i32,
    w8:        i32,
    step_h:    i32,
    run_rb:    Av1TempMvBlock&,
    run_len:   i32&,
    check_gmv: bool&,
    gmv_ctx:   i32&,
) {
    var x: i32 = x_start;
    while x < w8 {
        let cur = rf.rp_proj[row_off + x];
        if av1_temporal_same_run(cur, run_rb) {
            run_len += 1;
        } else {
            av1_add_temporal_cand(rf, mvstack, cnt, run_rb, ref0, ref1, check_gmv, gmv_ctx, tgmv0, 2 * run_len);
            check_gmv = false;
            run_rb = cur;
            run_len = 1;
        }
        x += step_h;
    }
}

fn av1_find_temporal_cands(
    rf:       const Av1RefMvFrame&,
    rt:       const Av1RefMvTile&,
    mvstack:  Av1RefMvCand[:],
    cnt:      i32&,
    ref0:     i32,
    ref1:     i32,
    bx4:      i32,
    by4:      i32,
    bw4:      i32,
    bh4:      i32,
    w4:       i32,
    h4:       i32,
    tgmv0:    Av1Mv,
    hdr_mfmv: bool,
) -> i32 {
    var gmv_ctx: i32 = if hdr_mfmv { 1 } else { 0 };
    if !rf.use_ref_frame_mvs { return gmv_ctx; }
    let stride = rf.rp_stride;
    let rbi_off = ((by4 >> 1) & 15) * stride + (bx4 >> 1);
    let step_h: i32 = if bw4 >= 16 { 2 } else { 1 };
    let step_v: i32 = if bh4 >= 16 { 2 } else { 1 };
    let w8 = av1_imin((w4 + 1) >> 1, 8);
    let h8 = av1_imin((h4 + 1) >> 1, 8);
    var run_rb = rf.rp_proj[rbi_off];
    var run_len: i32 = 1;
    var check_gmv = true;
    var y: i32 = 0;
    while y < h8 {
        let x0: i32 = if y != 0 { 0 } else { step_h };
        av1_find_temporal_row(rf, mvstack, cnt, ref0, ref1, tgmv0, rbi_off + y * stride, x0, w8, step_h, run_rb, run_len, check_gmv, gmv_ctx);
        y += step_v;
    }
    av1_add_temporal_cand(rf, mvstack, cnt, run_rb, ref0, ref1, check_gmv, gmv_ctx, tgmv0, 2 * run_len);
    av1_find_temporal_corners(rf, rt, mvstack, cnt, ref0, ref1, bx4, by4, bw4, bh4, tgmv0);
    return gmv_ctx;
}

inline fn av1_compute_mv_ctx(nearest_match: i32, ref_match_count: i32, have_newmv: i32) -> i32 {
    if nearest_match == 0 {
        return (av1_imin(2, ref_match_count) << 8) | (if ref_match_count > 0 { 1 } else { 0 });
    }
    if nearest_match == 1 {
        return (av1_imin(ref_match_count * 3, 4) << 8) | (3 - have_newmv);
    }
    return (5 << 8) | (5 - have_newmv);
}

fn av1_find_secondary_cands(
    rf:        const Av1RefMvFrame&,
    rt:        const Av1RefMvTile&,
    mvstack:   Av1RefMvCand[:],
    cnt:       i32&,
    ref0:      i32,
    ref1:      i32,
    gmv0:      Av1Mv,
    gmv1:      Av1Mv,
    bx4:       i32,
    by4:       i32,
    bw4:       i32,
    bh4:       i32,
    w4:        i32,
    h4:        i32,
    top_off:   i64,
    max_rows:  i32,
    max_cols:  i32,
    n_rows_in: i32,
    n_cols_in: i32,
    have_rows: i32&,
    have_cols: i32&,
) {
    var dummy_new: i32 = 0;
    var n_rows = n_rows_in;
    var n_cols = n_cols_in;
    if n_rows >= 0 && n_cols >= 0 {
        av1_add_spatial_cand(mvstack, cnt, 4, rf.r[top_off + (bx4 - 1)], ref0, ref1, gmv0, gmv1, dummy_new, have_rows);
    }
    let step_r: i32 = if bw4 >= 16 { 4 } else { 2 };
    let step_c: i32 = if bh4 >= 16 { 4 } else { 2 };
    for ni in 2..4 {
        let n = ni as! i32;
        if n_rows >= 0 && n > n_rows && n <= max_rows {
            let roff = rt.r_off[(((by4 & 31) - 2 * n + 1) | 1) + 5];
            n_rows += av1_scan_row(rf, mvstack, cnt, ref0, ref1, gmv0, gmv1, roff, bx4 | 1, bw4, w4, 1 + max_rows - n, step_r, dummy_new, have_rows);
        }
        if n_cols >= 0 && n > n_cols && n <= max_cols {
            let by_base = ((by4 & 31) | 1) + 5;
            n_cols += av1_scan_col(rf, rt, mvstack, cnt, ref0, ref1, gmv0, gmv1, by_base, (bx4 - n * 2 + 1) | 1, bh4, h4, 1 + max_cols - n, step_c, dummy_new, have_cols);
        }
    }
}

fn av1_fill_comp_ext_edges(
    rf:      const Av1RefMvFrame&,
    rt:      const Av1RefMvTile&,
    mvstack: Av1RefMvCand[:],
    base:    i32,
    sc:      i32[4]&,
    ref0:    i32,
    ref1:    i32,
    bx4:     i32,
    by4:     i32,
    sz4:     i32,
    top_off: i64,
    has_top: bool,
    has_lft: bool,
) {
    let s0 = rf.sign_bias[ref0 - 1] as! i32;
    let s1 = rf.sign_bias[ref1 - 1] as! i32;
    var x: i32 = 0;
    while has_top && x < sz4 {
        let cb = rf.r[top_off + (bx4 + x)];
        av1_add_compound_ext(mvstack, base, sc, cb, s0, s1, ref0, ref1, rf.sign_bias);
        x += AV1_BLOCK_DIMS[(cb.bs as! i32) * 4];
    }
    let base_y = (by4 & 31) + 5;
    var y: i32 = 0;
    while has_lft && y < sz4 {
        let cb = rf.r[rt.r_off[base_y + y] + (bx4 - 1)];
        av1_add_compound_ext(mvstack, base, sc, cb, s0, s1, ref0, ref1, rf.sign_bias);
        y += AV1_BLOCK_DIMS[(cb.bs as! i32) * 4 + 1];
    }
}

fn av1_fill_comp_ext(
    rf:      const Av1RefMvFrame&,
    rt:      const Av1RefMvTile&,
    mvstack: Av1RefMvCand[:],
    cnt:     i32&,
    ref0:    i32,
    ref1:    i32,
    tgmv0:   Av1Mv,
    tgmv1:   Av1Mv,
    bx4:     i32,
    by4:     i32,
    sz4:     i32,
    top_off: i64,
    has_top: bool,
    has_lft: bool,
) {
    if cnt >= 2 { return; }
    let base = cnt;
    var sc: i32[4] = [0; 4];
    av1_fill_comp_ext_edges(rf, rt, mvstack, base, sc, ref0, ref1, bx4, by4, sz4, top_off, has_top, has_lft);
    av1_merge_comp_ext_axis(mvstack, base, sc, 0, tgmv0);
    av1_merge_comp_ext_axis(mvstack, base, sc, 1, tgmv1);
    if base == 1 && av1_mv_pair_eq(mvstack[0].mv0, mvstack[0].mv1, mvstack[1].mv0, mvstack[1].mv1) {
        mvstack[1].mv0 = mvstack[2].mv0;
        mvstack[1].mv1 = mvstack[2].mv1;
    }
    for n in base..2 { mvstack[n].weight = 2; }
    cnt = 2;
}

fn av1_fill_single_ext(
    rf:      const Av1RefMvFrame&,
    rt:      const Av1RefMvTile&,
    mvstack: Av1RefMvCand[:],
    cnt:     i32&,
    ref0:    i32,
    bx4:     i32,
    by4:     i32,
    sz4:     i32,
    top_off: i64,
    has_top: bool,
    has_lft: bool,
) {
    if cnt >= 2 || ref0 <= 0 { return; }
    let sign = rf.sign_bias[ref0 - 1] as! i32;
    var x: i32 = 0;
    while has_top && x < sz4 && cnt < 2 {
        let cb = rf.r[top_off + (bx4 + x)];
        av1_add_single_ext(mvstack, cnt, cb, sign, rf.sign_bias);
        x += AV1_BLOCK_DIMS[(cb.bs as! i32) * 4];
    }
    let base_y = (by4 & 31) + 5;
    var y: i32 = 0;
    while has_lft && y < sz4 && cnt < 2 {
        let cb = rf.r[rt.r_off[base_y + y] + (bx4 - 1)];
        av1_add_single_ext(mvstack, cnt, cb, sign, rf.sign_bias);
        y += AV1_BLOCK_DIMS[(cb.bs as! i32) * 4 + 1];
    }
}

fn av1_fill_extended_cands(
    rf:      const Av1RefMvFrame&,
    rt:      const Av1RefMvTile&,
    mvstack: Av1RefMvCand[:],
    cnt:     i32&,
    ref0:    i32,
    ref1:    i32,
    tgmv0:   Av1Mv,
    tgmv1:   Av1Mv,
    bx4:     i32,
    by4:     i32,
    w4:      i32,
    h4:      i32,
    top_off: i64,
    has_top: bool,
    has_lft: bool,
) {
    let sz4 = av1_imin(w4, h4);
    if ref1 > 0 {
        av1_fill_comp_ext(rf, rt, mvstack, cnt, ref0, ref1, tgmv0, tgmv1, bx4, by4, sz4, top_off, has_top, has_lft);
    } else {
        av1_fill_single_ext(rf, rt, mvstack, cnt, ref0, bx4, by4, sz4, top_off, has_top, has_lft);
    }
}

fn av1_resolve_refmvs_ctx(is_comp: bool, refmv_ctx: i32, gmv_ctx: i32, newmv_ctx: i32) -> i32 {
    if !is_comp {
        return (refmv_ctx << 4) | (gmv_ctx << 3) | newmv_ctx;
    }
    let k = refmv_ctx >> 1;
    if k == 0 { return av1_imin(newmv_ctx, 1); }
    if k == 1 { return 1 + av1_imin(newmv_ctx, 3); }
    return av1_iclip(3 + newmv_ctx, 4, 7);
}

inline fn av1_resolve_gmv_one(
    hdr:    const Av1FrameHeader&,
    ref_i:  i32,
    bx4:    i32,
    by4:    i32,
    bw4:    i32,
    bh4:    i32,
    gm_out: Av1Mv&,
) -> Av1Mv {
    if ref_i <= 0 || hdr.gmv[ref_i - 1].wm_type == AV1_WM_IDENTITY {
        gm_out = av1_mv_invalid();
        return av1_mv_zero();
    }
    let tg = av1_get_gmv_2d(hdr.gmv[ref_i - 1], bx4, by4, bw4, bh4, hdr);
    gm_out = if hdr.gmv[ref_i - 1].wm_type > AV1_WM_TRANSLATION { tg } else { av1_mv_invalid() };
    return tg;
}

fn av1_scan_nearest_cands(
    rf:            const Av1RefMvFrame&,
    rt:            const Av1RefMvTile&,
    mvstack:       Av1RefMvCand[:],
    cnt:           i32&,
    ref0:          i32,
    ref1:          i32,
    gmv0:          Av1Mv,
    gmv1:          Av1Mv,
    has_top_right: bool,
    by4:           i32,
    bx4:           i32,
    bw4:           i32,
    bh4:           i32,
    w4:            i32,
    h4:            i32,
    top_off:       i64&,
    max_rows:      i32&,
    max_cols:      i32&,
    n_rows:        i32&,
    n_cols:        i32&,
    have_newmv:    i32&,
    have_row_mvs:  i32&,
    have_col_mvs:  i32&,
) {
    max_rows = av1_imin((by4 - rt.tile_row_start + 1) >> 1, if bh4 > 1 { 3 } else { 2 });
    max_cols = av1_imin((bx4 - rt.tile_col_start + 1) >> 1, if bw4 > 1 { 3 } else { 2 });
    if by4 > rt.tile_row_start {
        top_off = rt.r_off[(by4 & 31) - 1 + 5];
        n_rows = av1_scan_row(rf, mvstack, cnt, ref0, ref1, gmv0, gmv1, top_off, bx4, bw4, w4, max_rows, if bw4 >= 16 { 4 } else { 1 }, have_newmv, have_row_mvs);
    }
    if bx4 > rt.tile_col_start {
        n_cols = av1_scan_col(rf, rt, mvstack, cnt, ref0, ref1, gmv0, gmv1, (by4 & 31) + 5, bx4 - 1, bh4, h4, max_cols, if bh4 >= 16 { 4 } else { 1 }, have_newmv, have_col_mvs);
    }
    let tr_ok = n_rows >= 0 && has_top_right && av1_imax(bw4, bh4) <= 16 && bw4 + bx4 < rt.tile_col_end;
    if !tr_ok { return; }
    av1_add_spatial_cand(mvstack, cnt, 4, rf.r[top_off + (bx4 + bw4)], ref0, ref1, gmv0, gmv1, have_newmv, have_row_mvs);
}

fn av1_refmvs_find(
    rf:            const Av1RefMvFrame&,
    rt:            const Av1RefMvTile&,
    hdr:           const Av1FrameHeader&,
    mvstack:       Av1RefMvCand[:],
    cnt:           i32&,
    ctx:           i32&,
    ref0:          i32,
    ref1:          i32,
    bs:            i32,
    has_top_right: bool,
    by4:           i32,
    bx4:           i32,
) {
    let bw4 = AV1_BLOCK_DIMS[bs * 4] as! i32;
    let bh4 = AV1_BLOCK_DIMS[bs * 4 + 1] as! i32;
    let w4 = av1_imin(av1_imin(bw4, 16), rt.tile_col_end - bx4);
    let h4 = av1_imin(av1_imin(bh4, 16), rt.tile_row_end - by4);
    var gmv0 = Av1Mv {};
    var gmv1 = Av1Mv {};
    let tgmv0 = av1_resolve_gmv_one(hdr, ref0, bx4, by4, bw4, bh4, gmv0);
    let tgmv1 = av1_resolve_gmv_one(hdr, ref1, bx4, by4, bw4, bh4, gmv1);
    cnt = 0;
    var have_newmv: i32 = 0; var have_col_mvs: i32 = 0; var have_row_mvs: i32 = 0;
    var max_rows:   i32 = 0; var max_cols: i32 = 0; var n_rows: i32 = -1; var n_cols: i32 = -1;
    var top_off:    i64 = 0;
    av1_scan_nearest_cands(rf, rt, mvstack, cnt, ref0, ref1, gmv0, gmv1, has_top_right, by4, bx4, bw4, bh4, w4, h4, top_off, max_rows, max_cols, n_rows, n_cols, have_newmv, have_row_mvs, have_col_mvs);
    let nearest_match = have_col_mvs + have_row_mvs;
    let nearest_cnt = cnt;
    for n in 0..nearest_cnt { mvstack[n].weight += 640; }
    let gmv_ctx = av1_find_temporal_cands(rf, rt, mvstack, cnt, ref0, ref1, bx4, by4, bw4, bh4, w4, h4, tgmv0, hdr.use_ref_frame_mvs);
    av1_find_secondary_cands(rf, rt, mvstack, cnt, ref0, ref1, gmv0, gmv1, bx4, by4, bw4, bh4, w4, h4, top_off, max_rows, max_cols, n_rows, n_cols, have_row_mvs, have_col_mvs);
    let mv_ctx = av1_compute_mv_ctx(nearest_match, have_col_mvs + have_row_mvs, have_newmv);
    let refmv_ctx = mv_ctx >> 8;
    let newmv_ctx = mv_ctx & 0xff;
    av1_sort_mvstack(mvstack, 0, nearest_cnt);
    av1_sort_mvstack(mvstack, nearest_cnt, cnt);
    av1_fill_extended_cands(rf, rt, mvstack, cnt, ref0, ref1, tgmv0, tgmv1, bx4, by4, w4, h4, top_off, n_rows >= 0, n_cols >= 0);
    av1_clamp_mvs(mvstack, cnt, bx4, by4, bw4, bh4, rf.iw4, rf.ih4, ref1 > 0);
    for n in cnt..2 { if ref1 <= 0 { mvstack[n].mv0 = tgmv0; } }
    ctx = av1_resolve_refmvs_ctx(ref1 > 0, refmv_ctx, gmv_ctx, newmv_ctx);
}

fn av1_refmvs_tile_sbrow_init(
    rf:   const Av1RefMvFrame&,
    rt:   Av1RefMvTile&,
    col0: i32,
    col1: i32,
    row0: i32,
    row1: i32,
    sby:  i32,
) {
    let sbsz = rf.sbsz;
    let start_sby = row0 >> (if sbsz == 32 { 5 } else { 4 });
    if sby == start_sby {
        for i in 0..32 { rt.r_off[5 + i] = i * rf.r_stride; }
        rt.r_off[0] = 32 * rf.r_stride; rt.r_off[1] = -1;
        rt.r_off[2] = 33 * rf.r_stride; rt.r_off[3] = -1;
        rt.r_off[4] = 34 * rf.r_stride;
    } else if ((sby * sbsz) & 31) == 0 {
        let t0 = rt.r_off[0]; rt.r_off[0] = rt.r_off[32]; rt.r_off[32] = t0;
        let t2 = rt.r_off[2]; rt.r_off[2] = rt.r_off[34]; rt.r_off[34] = t2;
        let t4 = rt.r_off[4]; rt.r_off[4] = rt.r_off[36]; rt.r_off[36] = t4;
    }
    rt.tile_row_start = row0;
    rt.tile_row_end = av1_imin(row1, rf.ih4);
    rt.tile_col_start = col0;
    rt.tile_col_end = av1_imin(col1, rf.iw4);
}

fn av1_refmvs_splat_mv(rf: Av1RefMvFrame&, rt: const Av1RefMvTile&, rmv: const Av1RefMvBlock&, bx4: i32, by4: i32, bw4: i32, bh4: i32) {
    let base_y = (by4 & 31) + 5;
    if bw4 == 1 {
        for y in 0..bh4 { rf.r[rt.r_off[base_y + y] + bx4] = rmv; }
        return;
    }
    if bw4 == 2 {
        for y in 0..bh4 {
            let off = rt.r_off[base_y + y] + bx4;
            rf.r[off] = rmv;
            rf.r[off + 1] = rmv;
        }
        return;
    }
    guard bw4 > 0 else { return; }
    for y in 0..bh4 {
        let off = rt.r_off[base_y + y] + bx4;
        fill(rf.r[off..(off + bw4)], rmv);
    }
}

fn av1_refmvs_save_tmvs(rf: Av1RefMvFrame&, rt: const Av1RefMvTile&, col_start8: i32, col_end8_in: i32, row_start8: i32, row_end8_in: i32) {
    let row_end8 = av1_imin(row_end8_in, rf.ih8);
    let col_end8 = av1_imin(col_end8_in, rf.iw8);
    let stride = rf.rp_stride;
    let base = rf.cur_rp_slot * rf.rp_frame_len;
    for y in row_start8..row_end8 {
        let b_off = rt.r_off[6 + (y & 15) * 2];
        let rp_off = base + y * stride;
        var x: i32 = col_start8;
        while x < col_end8 {
            let cb = rf.r[b_off + (x * 2 + 1)];
            let bw8 = ((AV1_BLOCK_DIMS[(cb.bs as! i32) * 4] as! i32) + 1) >> 1;
            var tmv_mv:  u32 = 0;
            var tmv_ref: u8  = 0;
            let r1 = cb.ref1 as! i32;
            let r0 = cb.ref0 as! i32;
            if r1 > 0 && rf.mfmv_sign[r1 - 1] != 0 && (av1_iabs(cb.mv1.y) | av1_iabs(cb.mv1.x)) < 4096 {
                tmv_mv = av1_pack_mv_u32(cb.mv1);
                tmv_ref = r1 as! u8;
            } else if r0 > 0 && rf.mfmv_sign[r0 - 1] != 0 && (av1_iabs(cb.mv0.y) | av1_iabs(cb.mv0.x)) < 4096 {
                tmv_mv = av1_pack_mv_u32(cb.mv0);
                tmv_ref = r0 as! u8;
            }
            for _ in 0..bw8 {
                rf.rp_pool_mv[rp_off + x] = tmv_mv;
                rf.rp_pool_ref[rp_off + x] = tmv_ref;
                x += 1;
            }
        }
    }
}

fn av1_skip_tmvs_run(rf: const Av1RefMvFrame&, r_row: i64, x_in: i32, col_end8i: i32, b_ref: u8, b_mv: u32) -> i32 {
    var x = x_in;
    while x < col_end8i {
        x += 1;
        if x >= col_end8i { break; }
        if rf.rp_pool_ref[r_row + x] != b_ref || rf.rp_pool_mv[r_row + x] != b_mv { break; }
    }
    return x;
}

fn av1_write_tmvs_cell(rf: Av1RefMvFrame&, pos: i64, x: i32, px: i32, col_start8: i32, col_end8: i32, b_mv: Av1Mv, ref2ref: i32) {
    let x_sb = x & ~7;
    if px < av1_imax(x_sb - 8, col_start8) || px >= av1_imin(x_sb + 16, col_end8) { return; }
    rf.rp_proj[pos + px].mv = b_mv;
    rf.rp_proj[pos + px].ref_idx = ref2ref as! u8;
}

fn av1_load_tmvs_run(
    rf:         Av1RefMvFrame&,
    r_row:      i64,
    x_in:       i32,
    pos_x_in:   i32,
    pos_y:      i32,
    y_start:    i32,
    y_end:      i32,
    col_start8: i32,
    col_end8:   i32,
    col_end8i:  i32,
    b_ref:      u8,
    b_mv_u32:   u32,
    b_mv:       Av1Mv,
    ref2ref:    i32,
) -> i32 {
    if pos_y < y_start || pos_y >= y_end {
        return av1_skip_tmvs_run(rf, r_row, x_in, col_end8i, b_ref, b_mv_u32);
    }
    var x = x_in;
    var px = pos_x_in;
    let pos = (pos_y & 15) * rf.rp_stride;
    while x < col_end8i {
        av1_write_tmvs_cell(rf, pos, x, px, col_start8, col_end8, b_mv, ref2ref);
        x += 1;
        if x >= col_end8i { break; }
        if rf.rp_pool_ref[r_row + x] != b_ref || rf.rp_pool_mv[r_row + x] != b_mv_u32 { break; }
        px += 1;
    }
    return x;
}

fn av1_load_tmvs_row(
    rf:         Av1RefMvFrame&,
    n:          i32,
    y:          i32,
    ref2cur:    i32,
    ref_base:   i64,
    ref_sign:   i32,
    col_start8: i32,
    col_end8:   i32,
    row_start8: i32,
    row_end8:   i32,
) {
    let y_sb = y & ~7;
    let y0 = av1_imax(y_sb, row_start8);
    let y1 = av1_imin(y_sb + 8, row_end8);
    let col_end8i = av1_imin(col_end8 + 8, rf.iw8);
    let r_row = ref_base + y * rf.rp_stride;
    var x: i32 = av1_imax(col_start8 - 8, 0);
    while x < col_end8i {
        let b_ref_u8 = rf.rp_pool_ref[r_row + x];
        let b_ref = b_ref_u8 as! i32;
        let r2r = if b_ref > 0 { rf.mfmv_ref2ref[n * 7 + (b_ref - 1)] as! i32 } else { 0 };
        if b_ref == 0 || r2r == 0 { x += 1; continue; }
        let b_mv_u32 = rf.rp_pool_mv[r_row + x];
        let rb_mv = av1_unpack_mv_u32(b_mv_u32);
        let omv = av1_mv_projection(rb_mv, ref2cur, r2r);
        let px = x + av1_apply_sign_i32(av1_iabs(omv.x) >> 6, omv.x ^ ref_sign);
        let py = y + av1_apply_sign_i32(av1_iabs(omv.y) >> 6, omv.y ^ ref_sign);
        x = av1_load_tmvs_run(rf, r_row, x, px, py, y0, y1, col_start8, col_end8, col_end8i, b_ref_u8, b_mv_u32, rb_mv, r2r);
    }
}

fn av1_refmvs_load_tmvs(rf: Av1RefMvFrame&, col_start8: i32, col_end8: i32, row_start8: i32, row_end8_in: i32) {
    let row_end8 = av1_imin(row_end8_in, rf.ih8);
    let stride = rf.rp_stride;
    let inv = Av1TempMvBlock { mv: av1_mv_invalid(), ref_idx: 0 };
    for y in row_start8..row_end8 {
        let off = (y & 15) * stride;
        for x in col_start8..col_end8 { rf.rp_proj[off + x] = inv; }
    }
    for n in 0..rf.n_mfmvs {
        let ref2cur = rf.mfmv_ref2cur[n] as! i32;
        if ref2cur == -32 { continue; }
        let ref_i = rf.mfmv_ref[n] as! i32;
        let ref_base = rf.ref_rp_slot[ref_i] * rf.rp_frame_len;
        let ref_sign = ref_i - 4;
        for y in row_start8..row_end8 {
            av1_load_tmvs_row(rf, n, y, ref2cur, ref_base, ref_sign, col_start8, col_end8, row_start8, row_end8);
        }
    }
}

fn av1_setup_ref_signs(
    rf:          Av1RefMvFrame&,
    seq:         const Av1SequenceHeader&,
    hdr:         const Av1FrameHeader&,
    refs:        const Av1RefMeta[:],
    ref_has_tmv: const bool[8]&,
) {
    for i in 0..7 {
        rf.ref_rp_slot[i] = -1;
        let slot = hdr.refidx[i];
        let valid_ref = slot >= 0 && slot < 8 && refs[slot].valid;
        if valid_ref && ref_has_tmv[slot] && refs[slot].width == hdr.width[0] && refs[slot].height == hdr.height {
            rf.ref_rp_slot[i] = slot;
        }
        let rpoc = if valid_ref { refs[slot].frame_offset } else { 0 };
        let pdiff = av1_get_poc_diff(seq.order_hint_n_bits, rpoc, hdr.frame_offset);
        rf.sign_bias[i] = if pdiff > 0 { 1 } else { 0 };
        rf.mfmv_sign[i] = if pdiff < 0 { 1 } else { 0 };
        rf.pocdiff[i] = av1_iclip(av1_get_poc_diff(seq.order_hint_n_bits, hdr.frame_offset, rpoc), -31, 31) as! i8;
    }
}

fn av1_try_add_fwd_mfmv(rf: Av1RefMvFrame&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, refs: const Av1RefMeta[:], idx: i32, total: i32) {
    if rf.n_mfmvs >= total { return; }
    let s = rf.ref_rp_slot[idx];
    if s < 0 { return; }
    if av1_get_poc_diff(seq.order_hint_n_bits, refs[s].frame_offset, hdr.frame_offset) <= 0 { return; }
    rf.mfmv_ref[rf.n_mfmvs] = idx as! u8;
    rf.n_mfmvs += 1;
}

fn av1_select_mfmv_refs(rf: Av1RefMvFrame&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, refs: const Av1RefMeta[:]) {
    var total: i32 = 2;
    let s0 = rf.ref_rp_slot[0];
    let s3 = hdr.refidx[3];
    let gpoc = if s3 >= 0 && s3 < 8 && refs[s3].valid { refs[s3].frame_offset } else { -1 };
    if s0 >= 0 && refs[s0].ref_frame_offset[6] != gpoc {
        rf.mfmv_ref[rf.n_mfmvs] = 0;
        rf.n_mfmvs += 1;
        total = 3;
    }
    av1_try_add_fwd_mfmv(rf, seq, hdr, refs, 4, 8);
    av1_try_add_fwd_mfmv(rf, seq, hdr, refs, 5, 8);
    av1_try_add_fwd_mfmv(rf, seq, hdr, refs, 6, total);
    if rf.n_mfmvs < total && rf.ref_rp_slot[1] >= 0 {
        rf.mfmv_ref[rf.n_mfmvs] = 1;
        rf.n_mfmvs += 1;
    }
}

fn av1_setup_mfmv_proj(rf: Av1RefMvFrame&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, refs: const Av1RefMeta[:], n: i32) {
    let mi = rf.mfmv_ref[n] as! i32;
    let slot = rf.ref_rp_slot[mi];
    let rpoc = refs[slot].frame_offset;
    let diff1 = av1_get_poc_diff(seq.order_hint_n_bits, rpoc, hdr.frame_offset);
    if av1_iabs(diff1) > 31 {
        rf.mfmv_ref2cur[n] = -32;
        return;
    }
    rf.mfmv_ref2cur[n] = (if mi < 4 { -diff1 } else { diff1 }) as! i8;
    for m in 0..7 {
        let diff2 = av1_get_poc_diff(seq.order_hint_n_bits, rpoc, refs[slot].ref_frame_offset[m]);
        rf.mfmv_ref2ref[n * 7 + m] = if diff2 < 0 || diff2 > 31 { 0 } else { diff2 as! u8 };
    }
}

fn av1_refmvs_setup_mfmv(
    rf:          Av1RefMvFrame&,
    seq:         const Av1SequenceHeader&,
    hdr:         const Av1FrameHeader&,
    refs:        const Av1RefMeta[:],
    ref_has_tmv: const bool[8]&,
) {
    av1_setup_ref_signs(rf, seq, hdr, refs, ref_has_tmv);
    rf.n_mfmvs = 0;
    if !hdr.use_ref_frame_mvs || seq.order_hint_n_bits == 0 {
        rf.use_ref_frame_mvs = false;
        return;
    }
    av1_select_mfmv_refs(rf, seq, hdr, refs);
    for n in 0..rf.n_mfmvs {
        av1_setup_mfmv_proj(rf, seq, hdr, refs, n);
    }
    rf.use_ref_frame_mvs = rf.n_mfmvs > 0;
}

fn av1_refmvs_init_frame(
    rf:          Av1RefMvFrame&,
    seq:         const Av1SequenceHeader&,
    hdr:         const Av1FrameHeader&,
    refs:        const Av1RefMeta[:],
    ref_has_tmv: const bool[8]&,
    cur_slot:    i32,
) {
    let rp_stride: i64 = ((hdr.width[0] + 127) & ~127) >> 3;
    let r_stride = rp_stride * 2;
    rf.sbsz = if seq.sb128 { 32 } else { 16 };
    rf.hp = hdr.hp;
    rf.force_integer_mv = hdr.force_integer_mv;
    rf.iw8 = (hdr.width[0] + 7) >> 3;
    rf.ih8 = (hdr.height + 7) >> 3;
    rf.iw4 = rf.iw8 << 1;
    rf.ih4 = rf.ih8 << 1;
    rf.rp_stride = rp_stride;
    rf.r_stride = r_stride;
    rf.cur_rp_slot = cur_slot;
    let need_r = 35 * r_stride;
    if rf.r.len < need_r {
        rf.r.resize(need_r, Av1RefMvBlock { mv0: av1_mv_zero(), mv1: av1_mv_zero(), ref0: 0, ref1: -1, bs: 0, mf: 0 });
    }
    let need_proj = 16 * rp_stride;
    if rf.rp_proj.len < need_proj {
        rf.rp_proj.resize(need_proj, Av1TempMvBlock { mv: av1_mv_invalid(), ref_idx: 0 });
    }
    let frame_len = rp_stride * rf.ih8;
    if frame_len > rf.rp_frame_len {
        rf.rp_frame_len = frame_len;
        rf.rp_pool_mv.resize(0);
        rf.rp_pool_mv.resize(9 * frame_len, 0);
        rf.rp_pool_ref.resize(0);
        rf.rp_pool_ref.resize(9 * frame_len, 0);
    }
    av1_refmvs_setup_mfmv(rf, seq, hdr, refs, ref_has_tmv);
}

fn av1_iclip_wmp(v: i32) -> i32 {
    let cv = av1_iclip(v, -32768, 32767);
    return av1_apply_sign_i32((av1_iabs(cv) + 32) >> 6, cv) << 6;
}

fn av1_resolve_divisor(d: u64, shift: i32&) -> i32 {
    let s = floor_log2_u64(d) as! i32;
    let e = d - (1 << (s as! u32));
    let f = if s > 8 {
        (e + (1 << ((s - 9) as! u32))) >> ((s - 8) as! u32)
    } else {
        e << ((8 - s) as! u32)
    };
    shift = s + 14;
    return AV1_WARP_DIV_LUT[f as! i64];
}

fn av1_get_shear_params(wm: Av1WarpedParams&) -> bool {
    if wm.matrix[2] <= 0 { return true; }
    wm.alpha = av1_iclip_wmp(wm.matrix[2] - 65536);
    wm.beta = av1_iclip_wmp(wm.matrix[3]);
    var shift: i32 = 0;
    let d: u64 = av1_iabs(wm.matrix[2]) as! u64;
    let y = av1_apply_sign_i32(av1_resolve_divisor(d, shift), wm.matrix[2]);
    let rnd: i64 = (1 << (shift as! u32)) >> 1;
    let v1:  i64 = (wm.matrix[4] as! i64) * 65536 * y;
    let g_mag = ((iabs64(v1) + rnd) >> (shift as! u32)) as! i32;
    wm.gamma = av1_iclip_wmp(av1_apply_sign_i64(g_mag, v1));
    let v2: i64 = (wm.matrix[3] as! i64) * wm.matrix[4] * y;
    let d_mag = ((iabs64(v2) + rnd) >> (shift as! u32)) as! i32;
    wm.delta = av1_iclip_wmp(wm.matrix[5] - av1_apply_sign_i64(d_mag, v2) - 65536);
    return (4 * av1_iabs(wm.alpha) + 7 * av1_iabs(wm.beta) >= 65536) ||
           (4 * av1_iabs(wm.gamma) + 4 * av1_iabs(wm.delta) >= 65536);
}

fn av1_get_mult_shift(px: i64, idet: i32, shift: i32, mn: i32, mx: i32) -> i32 {
    let v1 = px * idet;
    let rnd: i64 = (1 << (shift as! u32)) >> 1;
    let mag = ((iabs64(v1) + rnd) >> (shift as! u32)) as! i32;
    return av1_iclip(av1_apply_sign_i64(mag, v1), mn, mx);
}

fn av1_set_affine_mv2d(bw4: i32, bh4: i32, mv: Av1Mv, wm: Av1WarpedParams&, bx4: i32, by4: i32) {
    let isuy = by4 * 4 + 2 * bh4 - 1;
    let isux = bx4 * 4 + 2 * bw4 - 1;
    wm.matrix[0] = av1_iclip((mv.x as! i32) * 8192 - (isux * (wm.matrix[2] - 65536) + isuy * wm.matrix[3]), -8388608, 8388607);
    wm.matrix[1] = av1_iclip((mv.y as! i32) * 8192 - (isux * wm.matrix[4] + isuy * (wm.matrix[5] - 65536)), -8388608, 8388607);
}

fn av1_find_affine_int(
    in_x:  const i32[:],
    in_y:  const i32[:],
    out_x: const i32[:],
    out_y: const i32[:],
    np:    i32,
    bw4:   i32,
    bh4:   i32,
    mv:    Av1Mv,
    wm:    Av1WarpedParams&,
    bx4:   i32,
    by4:   i32,
) -> bool {
    var a00: i32 = 0; var a01: i32 = 0; var a11: i32 = 0;
    var bx0: i32 = 0; var bx1: i32 = 0; var by0: i32 = 0; var by1: i32 = 0;
    let rsuy = 2 * bh4 - 1;
    let rsux = 2 * bw4 - 1;
    let suy = rsuy * 8;
    let sux = rsux * 8;
    let duy = suy + mv.y;
    let dux = sux + mv.x;
    for i in 0..np {
        let dx = out_x[i] - dux;
        let dy = out_y[i] - duy;
        let sx = in_x[i] - sux;
        let sy = in_y[i] - suy;
        if av1_iabs(sx - dx) < 256 && av1_iabs(sy - dy) < 256 {
            a00 += ((sx * sx) >> 2) + sx * 2 + 8;
            a01 += ((sx * sy) >> 2) + sx + sy + 4;
            a11 += ((sy * sy) >> 2) + sy * 2 + 8;
            bx0 += ((sx * dx) >> 2) + sx + dx + 8;
            bx1 += ((sy * dx) >> 2) + sy + dx + 4;
            by0 += ((sx * dy) >> 2) + sx + dy + 4;
            by1 += ((sy * dy) >> 2) + sy + dy + 8;
        }
    }
    let det: i64 = (a00 as! i64) * a11 - (a01 as! i64) * a01;
    if det == 0 { return true; }
    var shift: i32 = 0;
    var idet = av1_apply_sign_i64(av1_resolve_divisor(iabs64(det) as! u64, shift), det);
    shift -= 16;
    if shift < 0 { idet <<= (-shift) as! u32; shift = 0; }
    wm.matrix[2] = av1_get_mult_shift((a11 as! i64) * bx0 - (a01 as! i64) * bx1, idet, shift, 57345, 73727);
    wm.matrix[3] = av1_get_mult_shift((a00 as! i64) * bx1 - (a01 as! i64) * bx0, idet, shift, -8191, 8191);
    wm.matrix[4] = av1_get_mult_shift((a11 as! i64) * by0 - (a01 as! i64) * by1, idet, shift, -8191, 8191);
    wm.matrix[5] = av1_get_mult_shift((a00 as! i64) * by1 - (a01 as! i64) * by0, idet, shift, 57345, 73727);
    av1_set_affine_mv2d(bw4, bh4, mv, wm, bx4, by4);
    return false;
}
