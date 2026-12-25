// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

struct Vp8DequantTable {
    y1_dc: i32[4],
    y1_ac: i32[4],
    uv_dc: i32[4],
    uv_ac: i32[4],
    y2_dc: i32[4],
    y2_ac: i32[4],
}

fn vp8_build_dequant(dq: Vp8DequantTable&, seg: const Vp8SegHdr&, qh: const Vp8QuantHdr&) {
    let seg_cnt: i64 = if seg.enabled { 4 } else { 1 };
    for s in seg_cnt {
        var q = qh.q_index;
        if seg.enabled {
            q = if seg.abs_mode { seg.quant_idx[s] } else { q + seg.quant_idx[s] };
        }
        dq.y1_dc[s] = VP8_DC_QLOOKUP[iclip(q + qh.y1_dc_delta_q, 0, 127)];
        dq.y1_ac[s] = VP8_AC_QLOOKUP[iclip(q, 0, 127)];
        var uv_dc = VP8_DC_QLOOKUP[iclip(q + qh.uv_dc_delta_q, 0, 127)];
        if uv_dc > 132 { uv_dc = 132; }
        dq.uv_dc[s] = uv_dc;
        dq.uv_ac[s] = VP8_AC_QLOOKUP[iclip(q + qh.uv_ac_delta_q, 0, 127)];
        dq.y2_dc[s] = VP8_DC_QLOOKUP[iclip(q + qh.y2_dc_delta_q, 0, 127)] * 2;
        var y2_ac = (VP8_AC_QLOOKUP[iclip(q + qh.y2_ac_delta_q, 0, 127)] * 155) / 100;
        if y2_ac < 8 { y2_ac = 8; }
        dq.y2_ac[s] = y2_ac;
    }
}

checkfree fn vp8_read_cat_token_val_unp(
    r:           u32&,
    v:           u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    coeff_probs: const u8[:],
    p_off:       i64,
) -> i32 {
    guard p_off >= 0 && p_off <= coeff_probs.len - 11 else { return 5; }
    let cp = coeff_probs[p_off..p_off + 11];
    var lr = r; var lv = v; var lbc = bc; var lp = pos; var lov = ov;
    var res: i32 = 0;
    if read_bool_unp(lr, lv, lbc, lp, lov, src, cp[6]) == 0 {
        if read_bool_unp(lr, lv, lbc, lp, lov, src, cp[7]) == 0 {
            res = VP8_CAT_BASE[0] + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP8_CAT1_PROBS[..], VP8_CAT1_PROBS.len);
        } else {
            res = VP8_CAT_BASE[1] + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP8_CAT2_PROBS[..], VP8_CAT2_PROBS.len);
        }
    } else if read_bool_unp(lr, lv, lbc, lp, lov, src, cp[8]) == 0 {
        if read_bool_unp(lr, lv, lbc, lp, lov, src, cp[9]) == 0 {
            res = VP8_CAT_BASE[2] + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP8_CAT3_PROBS[..], VP8_CAT3_PROBS.len);
        } else {
            res = VP8_CAT_BASE[3] + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP8_CAT4_PROBS[..], VP8_CAT4_PROBS.len);
        }
    } else if read_bool_unp(lr, lv, lbc, lp, lov, src, cp[10]) == 0 {
        res = VP8_CAT_BASE[4] + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP8_CAT5_PROBS[..], VP8_CAT5_PROBS.len);
    } else {
        res = VP8_CAT_BASE[5] + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP8_CAT6_PROBS[..], VP8_CAT6_PROBS.len);
    }
    r = lr; v = lv; bc = lbc; pos = lp; ov = lov;
    return res;
}

checkfree fn vp8_read_large_token_val_unp(
    r:           u32&,
    v:           u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    coeff_probs: const u8[:],
    p_off:       i64,
) -> i32 {
    guard p_off >= 0 && p_off <= coeff_probs.len - 11 else { return 0; }
    let cp = coeff_probs[p_off..p_off + 11];
    var lr = r; var lv = v; var lbc = bc; var lp = pos; var lov = ov;
    var res: i32 = 4;
    if read_bool_unp(lr, lv, lbc, lp, lov, src, cp[3]) == 0 {
        if read_bool_unp(lr, lv, lbc, lp, lov, src, cp[4]) == 0 { res = 2; }
        else if read_bool_unp(lr, lv, lbc, lp, lov, src, cp[5]) == 0 { res = 3; }
        r = lr; v = lv; bc = lbc; pos = lp; ov = lov;
        return res;
    }
    res = vp8_read_cat_token_val_unp(lr, lv, lbc, lp, lov, src, coeff_probs, p_off);
    r = lr; v = lv; bc = lbc; pos = lp; ov = lov;
    return res;
}

checkfree fn vp8_read_large_token_val(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos_ov:      i64&,
    src:         const u8[:],
    coeff_probs: const u8[:],
    p_off:       i64,
) -> i32 {
    var pos: i64 = if (pos_ov & BOOL_POS_NEG_FLAG) != 0 { -1 } else { pos_ov & BOOL_POS_MASK };
    var ov:  i64 = (pos_ov >> 46) & 3;
    let res = vp8_read_large_token_val_unp(range, value, bit_count, pos, ov, src, coeff_probs, p_off);
    pos_ov = pack_pos_ov(pos, ov);
    return res;
}

checkfree inline fn vp8_skip_zeros_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos_ov:      i64&,
    src:         const u8[:],
    coeff_probs: const u8[:],
    t_off:       i64,
    start_c:     i64,
    pv0:         i64,
    pv1:         i64,
) -> i64 {
    guard coeff_probs.len >= 264 && t_off >= 0 && t_off <= coeff_probs.len - 264 else { return 16; }
    var c = start_c;
    let p0 = t_off + (VP8_COEFF_BANDS[c & 15] & 7) * 33 + ((pv0 & 1) + (pv1 & 1)) * 11;
    if read_bool_local_p(range, value, bit_count, pos_ov, src, coeff_probs[p0 + 1]) != 0 {
        return c;
    }
    while c < 15 {
        c += 1;
        let p_off = t_off + (VP8_COEFF_BANDS[c & 15] & 7) * 33;
        if read_bool_local_p(range, value, bit_count, pos_ov, src, coeff_probs[p_off + 1]) != 0 {
            return c;
        }
    }
    return 16;
}

checkfree inline fn vp8_write_nonzero_coeff_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos_ov:      i64&,
    src:         const u8[:],
    blk:         i16[:],
    coeff_probs: const u8[:],
    t_off:       i64,
    c:           i64,
    pv0:         i64,
    pv1:         i64,
    dc_q:        i32,
    ac_q:        i32,
) -> i64 {
    guard blk.len >= 16 && coeff_probs.len >= 264 && t_off >= 0 && t_off <= coeff_probs.len - 264 else { return 0; }
    let p_off = t_off + (VP8_COEFF_BANDS[c & 15] & 7) * 33 + ((pv0 & 1) + (pv1 & 1)) * 11;
    var mag:      i32 = 1;
    var is_large: i64 = 0;
    if read_bool_local_p(range, value, bit_count, pos_ov, src, coeff_probs[p_off + 2]) != 0 {
        mag = vp8_read_large_token_val(range, value, bit_count, pos_ov, src, coeff_probs, p_off);
        is_large = 1;
    }
    let q = if c == 0 { dc_q } else { ac_q };
    let val = (if read_bit_fast_local_p(range, value, bit_count, pos_ov, src) != 0 { -mag } else { mag }) * q;
    blk[VP8_ZIGZAG[c & 15] & 15] = val as! i16;
    return is_large;
}

// Decodes DC coeff at position 0, sets blk[0] without clearing AC when EOB at c==1.
// Returns true if decoding finished at DC-only (caller can return 1 immediately).
checkfree inline fn vp8_decode_dc0_check_eob_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos_ov:      i64&,
    src:         const u8[:],
    blk:         i16[:],
    coeff_probs: const u8[:],
    t_off:       i64,
    dc_q:        i32,
    pv0:         i64&,
    pv1:         i64&,
) -> bool {
    guard blk.len >= 16 && t_off >= 0 && t_off <= coeff_probs.len - 264 else { return true; }
    let p_off0 = t_off + ((pv0 & 1) + (pv1 & 1)) * 11;
    var mag0:  i32 = 1;
    var is_l0: i64 = 0;
    if read_bool_local_p(range, value, bit_count, pos_ov, src, coeff_probs[p_off0 + 2]) != 0 {
        mag0 = vp8_read_large_token_val(range, value, bit_count, pos_ov, src, coeff_probs, p_off0);
        is_l0 = 1;
    }
    let v0 = ((if read_bit_fast_local_p(range, value, bit_count, pos_ov, src) != 0 { -mag0 } else { mag0 }) * dc_q) as! i16;
    pv1 = is_l0;
    pv0 = 1;
    let eob_p1 = t_off + 33 + (1 + (pv1 & 1)) * 11;
    if read_bool_local_p(range, value, bit_count, pos_ov, src, coeff_probs[eob_p1]) == 0 {
        blk[0] = v0;
        if t_off == 264 {
            for k in 1..16 { blk[k] = 0; }
        }
        return true;
    }
    for k in 16 { blk[k] = 0; }
    blk[0] = v0;
    return false;
}

checkfree inline fn vp8_skip_zeros_unp(
    r:           u32&,
    v:           u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    coeff_probs: const u8[:],
    t_off:       i64,
    start_c:     i64,
    pv0:         i64,
    pv1:         i64,
) -> i64 {
    guard coeff_probs.len >= 264 && t_off >= 0 && t_off <= coeff_probs.len - 264 else { return 16; }
    var c = start_c;
    let p0 = t_off + (VP8_COEFF_BANDS[c & 15] & 7) * 33 + ((pv0 & 1) + (pv1 & 1)) * 11;
    if read_bool_unp(r, v, bc, pos, ov, src, coeff_probs[p0 + 1]) != 0 {
        return c;
    }
    while c < 15 {
        c += 1;
        let p_off = t_off + (VP8_COEFF_BANDS[c & 15] & 7) * 33;
        if read_bool_unp(r, v, bc, pos, ov, src, coeff_probs[p_off + 1]) != 0 {
            return c;
        }
    }
    return 16;
}

checkfree inline fn vp8_write_nonzero_coeff_unp(
    r:           u32&,
    v:           u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    blk:         i16[:],
    coeff_probs: const u8[:],
    t_off:       i64,
    c:           i64,
    pv0:         i64,
    pv1:         i64,
    dc_q:        i32,
    ac_q:        i32,
) -> i64 {
    guard blk.len >= 16 && coeff_probs.len >= 264 && t_off >= 0 && t_off <= coeff_probs.len - 264 else { return 0; }
    let p_off = t_off + (VP8_COEFF_BANDS[c & 15] & 7) * 33 + ((pv0 & 1) + (pv1 & 1)) * 11;
    var mag:      i32 = 1;
    var is_large: i64 = 0;
    if read_bool_unp(r, v, bc, pos, ov, src, coeff_probs[p_off + 2]) != 0 {
        var tr = r;
        var tv = v;
        var tbc = bc;
        var tpos = pos;
        var tov = ov;
        mag = vp8_read_large_token_val_unp(tr, tv, tbc, tpos, tov, src, coeff_probs, p_off);
        r = tr; v = tv; bc = tbc; pos = tpos; ov = tov;
        is_large = 1;
    }
    let q = if c == 0 { dc_q } else { ac_q };
    let val = (if read_bit_fast_unp(r, v, bc, pos, ov, src) != 0 { -mag } else { mag }) * q;
    blk[VP8_ZIGZAG[c & 15] & 15] = val as! i16;
    return is_large;
}

checkfree fn vp8_decode_ac_coeffs_loop_unp(
    r:           u32&,
    v:           u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    blk:         i16[:],
    t_off:       i64,
    init_c:      i64,
    init_c0:     i64,
    init_pv0:    i64,
    init_pv1:    i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    guard blk.len >= 16 && t_off >= 0 && t_off <= coeff_probs.len - 264 else { return 0; }
    var lr = r;
    var lv = v;
    var lbc = bc;
    var lp = pos;
    var lov = ov;
    var c = init_c;
    var c0 = init_c0;
    var pv0 = init_pv0;
    var pv1 = init_pv1;
    while c < 16 {
        if c != c0 {
            pv0 = 0;
            pv1 = 0;
        }
        pv1 = vp8_write_nonzero_coeff_unp(
            lr, lv, lbc, lp, lov, src, blk, coeff_probs, t_off, c,
            pv0 & 1, pv1 & 1, dc_q, ac_q,
        ) & 1;
        pv0 = 1;
        c += 1;
        if c >= 16 { break; }
        let eob_p = t_off + (VP8_COEFF_BANDS[c & 15] & 7) * 33 + (1 + (pv1 & 1)) * 11;
        if read_bool_unp(lr, lv, lbc, lp, lov, src, coeff_probs[eob_p]) == 0 {
            break;
        }
        c0 = c;
        c = vp8_skip_zeros_unp(
            lr, lv, lbc, lp, lov, src, coeff_probs, t_off, c0, pv0, pv1,
        );
    }
    r = lr; v = lv; bc = lbc; pos = lp; ov = lov;
    return if c <= 1 { 1 } else { 2 };
}

checkfree fn vp8_decode_ac_coeffs_loop_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos_ov:      i64&,
    src:         const u8[:],
    blk:         i16[:],
    t_off:       i64,
    init_c:      i64,
    init_c0:     i64,
    init_pv0:    i64,
    init_pv1:    i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    var pos: i64 = if (pos_ov & BOOL_POS_NEG_FLAG) != 0 { -1 } else { pos_ov & BOOL_POS_MASK };
    var ov:  i64 = (pos_ov >> 46) & 3;
    let res = vp8_decode_ac_coeffs_loop_unp(
        range, value, bit_count, pos, ov, src, blk, t_off,
        init_c, init_c0, init_pv0, init_pv1, coeff_probs, dc_q, ac_q,
    );
    pos_ov = pack_pos_ov(pos, ov);
    return res;
}

checkfree inline fn vp8_decode_dc0_check_eob_unp(
    r:           u32&,
    v:           u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    blk:         i16[:],
    coeff_probs: const u8[:],
    t_off:       i64,
    dc_q:        i32,
    pv0:         i64&,
    pv1:         i64&,
) -> bool {
    guard blk.len >= 16 && t_off >= 0 && t_off <= coeff_probs.len - 264 else { return true; }
    let p_off0 = t_off + ((pv0 & 1) + (pv1 & 1)) * 11;
    var mag0:  i32 = 1;
    var is_l0: i64 = 0;
    if read_bool_unp(r, v, bc, pos, ov, src, coeff_probs[p_off0 + 2]) != 0 {
        var tr = r; var tv = v; var tbc = bc; var tpos = pos; var tov = ov;
        mag0 = vp8_read_large_token_val_unp(tr, tv, tbc, tpos, tov, src, coeff_probs, p_off0);
        r = tr; v = tv; bc = tbc; pos = tpos; ov = tov;
        is_l0 = 1;
    }
    let v0 = ((if read_bit_fast_unp(r, v, bc, pos, ov, src) != 0 { -mag0 } else { mag0 }) * dc_q) as! i16;
    pv1 = is_l0;
    pv0 = 1;
    let eob_p1 = t_off + 33 + (1 + (pv1 & 1)) * 11;
    if read_bool_unp(r, v, bc, pos, ov, src, coeff_probs[eob_p1]) == 0 {
        blk[0] = v0;
        if t_off == 264 {
            for k in 1..16 { blk[k] = 0; }
        }
        return true;
    }
    for k in 16 { blk[k] = 0; }
    blk[0] = v0;
    return false;
}

checkfree fn vp8_decode_nonzero_coeffs_unp(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    blk:         i16[:],
    t_off:       i64,
    start_c:     i64,
    init_left:   i64,
    init_above:  i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    guard blk.len >= 16 && t_off >= 0 && t_off <= coeff_probs.len - 264 else { return 0; }
    var r = range;
    var v = value;
    var bc = bit_count;
    var lp = pos;
    var lov = ov;
    var pv0: i64 = init_left & 1;
    var pv1: i64 = init_above & 1;
    var c0 = start_c;
    var c = vp8_skip_zeros_unp(
        r, v, bc, lp, lov, src, coeff_probs, t_off, c0, pv0, pv1,
    );
    if c >= 16 {
        range = r; value = v; bit_count = bc; pos = lp; ov = lov;
        return 0;
    }
    if c == 0 {
        if c != c0 { pv0 = 0; pv1 = 0; }
        if vp8_decode_dc0_check_eob_unp(r, v, bc, lp, lov, src, blk, coeff_probs, t_off, dc_q, pv0, pv1) {
            range = r; value = v; bit_count = bc; pos = lp; ov = lov;
            return 1;
        }
        c0 = 1;
        c = vp8_skip_zeros_unp(
            r, v, bc, lp, lov, src, coeff_probs, t_off, c0, pv0, pv1,
        );
    } else {
        for k in 16 { blk[k] = 0; }
    }
    let ek = vp8_decode_ac_coeffs_loop_unp(
        r, v, bc, lp, lov, src, blk, t_off,
        c, c0, pv0, pv1, coeff_probs, dc_q, ac_q,
    );
    range = r; value = v; bit_count = bc; pos = lp; ov = lov;
    return ek;
}

checkfree fn vp8_decode_nonzero_coeffs_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos_ov:      i64&,
    src:         const u8[:],
    blk:         i16[:],
    t_off:       i64,
    start_c:     i64,
    init_left:   i64,
    init_above:  i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    var pos: i64 = if (pos_ov & BOOL_POS_NEG_FLAG) != 0 { -1 } else { pos_ov & BOOL_POS_MASK };
    var ov:  i64 = (pos_ov >> 46) & 3;
    let ek = vp8_decode_nonzero_coeffs_unp(
        range, value, bit_count, pos, ov, src, blk, t_off, start_c,
        init_left, init_above, coeff_probs, dc_q, ac_q,
    );
    pos_ov = pack_pos_ov(pos, ov);
    return ek;
}

// Decode up to 16 DCT/WHT coefficients for one 4x4 block with register-cached decoder state.
// Returns eob_kind: 0=empty, 1=dc_only, 2=has_ac (nonzero iff return != 0).
checkfree inline fn vp8_decode_block_tokens_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos_ov:      i64&,
    src:         const u8[:],
    coeffs:      i16[:],
    blk_off:     i64,
    blk_type:    i64,
    init_left:   i64,
    init_above:  i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    guard blk_off >= 0 && blk_off <= coeffs.len - 16 && coeff_probs.len >= 1056 else { return 0; }
    let blk = coeffs[blk_off..blk_off + 16];
    let start_c: i64 = if blk_type == 0 { 1 } else { 0 };
    let t_off = (blk_type & 3) * 264;
    let first_p = t_off + (VP8_COEFF_BANDS[start_c & 15] & 7) * 33 + ((init_left & 1) + (init_above & 1)) * 11;
    if read_bool_local_p(range, value, bit_count, pos_ov, src, coeff_probs[first_p]) == 0 {
        return 0;
    }
    return vp8_decode_nonzero_coeffs_local(
        range, value, bit_count, pos_ov, src, blk, t_off, start_c, init_left, init_above,
        coeff_probs, dc_q, ac_q,
    );
}

checkfree inline fn vp8_reset_mb_token_ctx(
    left:      i32[:],
    above:     i32[:],
    above_off: i64,
    has_y2:    bool,
) {
    guard left.len >= 9 && above_off >= 0 && above_off <= above.len - 9 else { return; }
    let ab = above[above_off..above_off + 9];
    for k in 8 {
        left[k] = 0;
        ab[k] = 0;
    }
    if has_y2 {
        left[8] = 0;
        ab[8] = 0;
    }
}

checkfree inline fn vp8_try_decode_nz_blk(
    r:           u32&,
    v:           u64&,
    bc:          i32&,
    p:           i64&,
    src:         const u8[:],
    rc:          i16[:],
    b:           i64,
    t_off:       i64,
    start_c:     i64,
    il:          i32,
    ia:          i32,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    let bo = b * 16;
    guard bo >= 0 && bo <= rc.len - 16 else { return 0; }
    return vp8_decode_nonzero_coeffs_local(
        r, v, bc, p, src, rc[bo..bo + 16], t_off, start_c, il, ia,
        coeff_probs, dc_q, ac_q,
    );
}

checkfree inline fn vp8_decode_token_loop(
    r:              u32&,
    v:              u64&,
    bc:             i32&,
    p:              i64&,
    src:            const u8[:],
    rc:             i16[:],
    meob:           i32[:],
    left:           i32[:],
    ab:             i32[:],
    start_b:        i64,
    end_b:          i64,
    t_off:          i64,
    start_c:        i64,
    first_band_off: i64,
    coeff_probs:    const u8[:],
    dc_q:           i32,
    ac_q:           i32,
) -> i32 {
    guard left.len >= 9 && ab.len >= 9 && meob.len >= 25 && coeff_probs.len >= 1056 else { return 0; }
    guard start_b >= 0 && end_b <= 24 && end_b >= start_b else { return 0; }
    guard t_off >= 0 && t_off <= 792 && first_band_off >= 0 && first_band_off <= 792 else { return 0; }
    var any_nz: i32 = 0;
    for b in start_b..end_b {
        let li = VP8_LEFT_CTX_IDX[b] & 7;
        let ai = VP8_ABOVE_CTX_IDX[b] & 7;
        let il = left[li];
        let ia = ab[ai];
        let first_p = first_band_off + ((il & 1) + (ia & 1)) * 11;
        var ek: i32 = 0;
        if read_bool_local_p(r, v, bc, p, src, coeff_probs[first_p]) != 0 {
            ek = vp8_try_decode_nz_blk(r, v, bc, p, src, rc, b, t_off, start_c, il, ia, coeff_probs, dc_q, ac_q);
        }
        if ek != 0 {
            meob[b] = ek;
            any_nz = 1;
        }
        let nz: i32 = if ek != 0 { 1 } else { 0 };
        left[li] = nz;
        ab[ai] = nz;
    }
    return any_nz;
}

checkfree fn vp8_decode_token_range(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos_ov:      i64&,
    src:         const u8[:],
    coeffs:      i16[:],
    mb_coff_off: i64,
    meob:        i32[:],
    left:        i32[:],
    ab:          i32[:],
    start_b:     i64,
    end_b:       i64,
    blk_type:    i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    guard start_b >= 0 && end_b <= 24 && end_b >= start_b else { return 0; }
    let need_c = end_b * 16;
    guard mb_coff_off >= 0 && need_c >= 0 && need_c <= coeffs.len && mb_coff_off <= coeffs.len - need_c else { return 0; }
    let rc_end = mb_coff_off + need_c;
    guard rc_end >= mb_coff_off && rc_end <= coeffs.len else { return 0; }
    let start_c: i64 = if blk_type == 0 { 1 } else { 0 };
    let t_off = (blk_type & 3) * 264;
    let first_band_off = t_off + (if blk_type == 0 { 33 } else { 0 });
    var r = range;
    var v = value;
    var bc = bit_count;
    var p = pos_ov;
    let any_nz = vp8_decode_token_loop(
        r, v, bc, p, src, coeffs[mb_coff_off..rc_end], meob, left, ab,
        start_b, end_b, t_off, start_c, first_band_off, coeff_probs, dc_q, ac_q,
    );
    range = r; value = v; bit_count = bc; pos_ov = p;
    return any_nz;
}

checkfree fn vp8_clear_token_row(
    left_ctx:   i32[:],
    above_ctx:  i32[:],
    row_coeffs: i16[:],
    row_eobs:   i32[:],
    row:        i64,
    mb_cols:    i64,
) {
    let ab_n = mb_cols * 9;
    let eob_n = mb_cols * 25;
    guard mb_cols > 0 && ab_n >= 0 && eob_n >= 0 else { return; }
    guard left_ctx.len >= 9 && above_ctx.len >= ab_n else { return; }
    guard row_coeffs.len >= mb_cols * 400 && row_eobs.len >= eob_n else { return; }
    for k in 9 { left_ctx[k] = 0; }
    if row == 0 {
        simd_zero_i32(above_ctx[0..ab_n]);
    }
    simd_zero_i32(row_eobs[0..eob_n]);
}

checkfree inline fn vp8_decode_one_mb_tokens(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos_ov:      i64&,
    src:         const u8[:],
    mb:          Vp8MbInfo&,
    col:         i64,
    dq:          const Vp8DequantTable&,
    coeff_probs: const u8[:],
    left_ctx:    i32[:],
    above_ctx:   i32[:],
    row_coeffs:  i16[:],
    row_eobs:    i32[:],
) {
    let has_y2 = mb.y_mode != VP8_B_PRED && mb.y_mode != VP8_SPLITMV;
    let a_off = col * 9;
    if mb.skip_coeff {
        vp8_reset_mb_token_ctx(left_ctx, above_ctx, a_off, has_y2);
        mb.has_nonzero = false;
        return;
    }
    guard left_ctx.len >= 9 && a_off >= 0 && a_off <= above_ctx.len - 9 else { return; }
    let e_off = col * 25;
    guard e_off >= 0 && e_off <= row_eobs.len - 25 else { return; }
    let ab = above_ctx[a_off..a_off + 9];
    let meob = row_eobs[e_off..e_off + 25];
    let sid: i64 = (mb.segment_id as! i64) & 3;
    let c_off = col * 400;
    var any_nz: i32 = 0;
    if has_y2 {
        let ek24 = vp8_decode_block_tokens_local(
            range, value, bit_count, pos_ov, src, row_coeffs, c_off + 24 * 16, 1,
            left_ctx[8], ab[8], coeff_probs, dq.y2_dc[sid], dq.y2_ac[sid],
        );
        if ek24 != 0 {
            meob[24] = ek24;
            left_ctx[8] = 1;
            ab[8] = 1;
            any_nz = 1;
        } else {
            left_ctx[8] = 0;
            ab[8] = 0;
        }
    }
    let y_type: i64 = if has_y2 { 0 } else { 3 };
    any_nz |= vp8_decode_token_range(
        range, value, bit_count, pos_ov, src, row_coeffs, c_off, meob,
        left_ctx, ab, 0, 16, y_type, coeff_probs, dq.y1_dc[sid], dq.y1_ac[sid],
    );
    any_nz |= vp8_decode_token_range(
        range, value, bit_count, pos_ov, src, row_coeffs, c_off, meob,
        left_ctx, ab, 16, 24, 2, coeff_probs, dq.uv_dc[sid], dq.uv_ac[sid],
    );
    mb.has_nonzero = any_nz != 0;
}

checkfree inline fn vp8_try_decode_nz_blk_unp(
    r:           u32&,
    v:           u64&,
    bc:          i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    rc:          i16[:],
    b:           i64,
    t_off:       i64,
    start_c:     i64,
    il:          i32,
    ia:          i32,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    let bo = b * 16;
    guard bo >= 0 && bo <= rc.len - 16 else { return 0; }
    return vp8_decode_nonzero_coeffs_unp(
        r, v, bc, pos, ov, src, rc[bo..bo + 16], t_off, start_c, il, ia,
        coeff_probs, dc_q, ac_q,
    );
}

checkfree inline fn vp8_decode_token_loop_unp(
    r:              u32&,
    v:              u64&,
    bc:             i32&,
    pos:            i64&,
    ov:             i64&,
    src:            const u8[:],
    rc:             i16[:],
    meob:           i32[:],
    left:           i32[:],
    ab:             i32[:],
    start_b:        i64,
    end_b:          i64,
    t_off:          i64,
    start_c:        i64,
    first_band_off: i64,
    coeff_probs:    const u8[:],
    dc_q:           i32,
    ac_q:           i32,
) -> i32 {
    guard left.len >= 9 && ab.len >= 9 && meob.len >= 25 && coeff_probs.len >= 1056 else { return 0; }
    guard start_b >= 0 && end_b <= 24 && end_b >= start_b else { return 0; }
    guard t_off >= 0 && t_off <= 792 && first_band_off >= 0 && first_band_off <= 792 else { return 0; }
    var any_nz: i32 = 0;
    for b in start_b..end_b {
        let li = VP8_LEFT_CTX_IDX[b] & 7;
        let ai = VP8_ABOVE_CTX_IDX[b] & 7;
        let il = left[li];
        let ia = ab[ai];
        let first_p = first_band_off + ((il & 1) + (ia & 1)) * 11;
        var ek: i32 = 0;
        if read_bool_unp(r, v, bc, pos, ov, src, coeff_probs[first_p]) != 0 {
            ek = vp8_try_decode_nz_blk_unp(r, v, bc, pos, ov, src, rc, b, t_off, start_c, il, ia, coeff_probs, dc_q, ac_q);
        }
        if ek != 0 {
            meob[b] = ek;
            any_nz = 1;
        }
        let nz: i32 = if ek != 0 { 1 } else { 0 };
        left[li] = nz;
        ab[ai] = nz;
    }
    return any_nz;
}

checkfree fn vp8_decode_token_range_unp(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    coeffs:      i16[:],
    mb_coff_off: i64,
    meob:        i32[:],
    left:        i32[:],
    ab:          i32[:],
    start_b:     i64,
    end_b:       i64,
    blk_type:    i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    guard start_b >= 0 && end_b <= 24 && end_b >= start_b else { return 0; }
    let need_c = end_b * 16;
    guard mb_coff_off >= 0 && need_c >= 0 && need_c <= coeffs.len && mb_coff_off <= coeffs.len - need_c else { return 0; }
    let rc_end = mb_coff_off + need_c;
    guard rc_end >= mb_coff_off && rc_end <= coeffs.len else { return 0; }
    let start_c: i64 = if blk_type == 0 { 1 } else { 0 };
    let t_off = (blk_type & 3) * 264;
    let first_band_off = t_off + (if blk_type == 0 { 33 } else { 0 });
    var r = range;
    var v = value;
    var bc = bit_count;
    var lp = pos;
    var lov = ov;
    let any_nz = vp8_decode_token_loop_unp(
        r, v, bc, lp, lov, src, coeffs[mb_coff_off..rc_end], meob, left, ab,
        start_b, end_b, t_off, start_c, first_band_off, coeff_probs, dc_q, ac_q,
    );
    range = r; value = v; bit_count = bc; pos = lp; ov = lov;
    return any_nz;
}

checkfree inline fn vp8_decode_block_tokens_unp(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    coeffs:      i16[:],
    blk_off:     i64,
    blk_type:    i64,
    init_left:   i64,
    init_above:  i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    guard blk_off >= 0 && blk_off <= coeffs.len - 16 && coeff_probs.len >= 1056 else { return 0; }
    let blk = coeffs[blk_off..blk_off + 16];
    let start_c: i64 = if blk_type == 0 { 1 } else { 0 };
    let t_off = (blk_type & 3) * 264;
    let first_p = t_off + (VP8_COEFF_BANDS[start_c & 15] & 7) * 33 + ((init_left & 1) + (init_above & 1)) * 11;
    if read_bool_unp(range, value, bit_count, pos, ov, src, coeff_probs[first_p]) == 0 {
        return 0;
    }
    return vp8_decode_nonzero_coeffs_unp(
        range, value, bit_count, pos, ov, src, blk, t_off, start_c, init_left, init_above,
        coeff_probs, dc_q, ac_q,
    );
}

checkfree inline fn vp8_decode_one_mb_tokens_unp(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    ov:          i64&,
    src:         const u8[:],
    mb:          Vp8MbInfo&,
    col:         i64,
    dq:          const Vp8DequantTable&,
    coeff_probs: const u8[:],
    left_ctx:    i32[:],
    above_ctx:   i32[:],
    row_coeffs:  i16[:],
    row_eobs:    i32[:],
) {
    let has_y2 = mb.y_mode != VP8_B_PRED && mb.y_mode != VP8_SPLITMV;
    let a_off = col * 9;
    if mb.skip_coeff {
        vp8_reset_mb_token_ctx(left_ctx, above_ctx, a_off, has_y2);
        mb.has_nonzero = false;
        return;
    }
    guard left_ctx.len >= 9 && a_off >= 0 && a_off <= above_ctx.len - 9 else { return; }
    let e_off = col * 25;
    guard e_off >= 0 && e_off <= row_eobs.len - 25 else { return; }
    let ab = above_ctx[a_off..a_off + 9];
    let meob = row_eobs[e_off..e_off + 25];
    let sid: i64 = (mb.segment_id as! i64) & 3;
    let c_off = col * 400;
    var any_nz: i32 = 0;
    if has_y2 {
        let ek24 = vp8_decode_block_tokens_unp(
            range, value, bit_count, pos, ov, src, row_coeffs, c_off + 24 * 16, 1,
            left_ctx[8], ab[8], coeff_probs, dq.y2_dc[sid], dq.y2_ac[sid],
        );
        if ek24 != 0 {
            meob[24] = ek24;
            left_ctx[8] = 1;
            ab[8] = 1;
            any_nz = 1;
        } else {
            left_ctx[8] = 0;
            ab[8] = 0;
        }
    }
    let y_type: i64 = if has_y2 { 0 } else { 3 };
    any_nz |= vp8_decode_token_range_unp(
        range, value, bit_count, pos, ov, src, row_coeffs, c_off, meob,
        left_ctx, ab, 0, 16, y_type, coeff_probs, dq.y1_dc[sid], dq.y1_ac[sid],
    );
    any_nz |= vp8_decode_token_range_unp(
        range, value, bit_count, pos, ov, src, row_coeffs, c_off, meob,
        left_ctx, ab, 16, 24, 2, coeff_probs, dq.uv_dc[sid], dq.uv_ac[sid],
    );
    mb.has_nonzero = any_nz != 0;
}

// Decode all residual tokens for one macroblock row on partition `d`.
checkfree fn vp8_decode_mb_row_tokens(
    d:           Vp8BoolDecoder&,
    src:         const u8[:],
    mbs:         Vp8MbInfo[:],
    mbi_stride:  i64,
    row:         i64,
    mb_cols:     i64,
    dq:          const Vp8DequantTable&,
    coeff_probs: const u8[:],
    left_ctx:    i32[:],
    above_ctx:   i32[:],
    row_coeffs:  i16[:],
    row_eobs:    i32[:],
) {
    guard mb_cols > 0 && row >= 0 && mbi_stride >= mb_cols + 1 else { return; }
    let cur_base = (row + 1) * mbi_stride + 1;
    let cur_end = cur_base + mb_cols;
    guard cur_base >= 0 && cur_end >= cur_base && cur_end <= mbs.len else { return; }
    vp8_clear_token_row(left_ctx, above_ctx, row_coeffs, row_eobs, row, mb_cols);
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    var col: i64 = 0;
    for idx in cur_base..cur_end {
        vp8_decode_one_mb_tokens_unp(
            rng, val, bc, pos, ov, src, mbs[idx], col, dq, coeff_probs, left_ctx,
            above_ctx, row_coeffs, row_eobs,
        );
        col += 1;
    }
    d.range = rng;
    d.value = val;
    d.bit_count = bc;
    d.pos = pos;
    d.overread_bytes = ov;
}
