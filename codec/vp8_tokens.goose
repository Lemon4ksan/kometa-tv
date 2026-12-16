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

checkfree fn vp8_read_cat_token_val(
    rng_in:      u32,
    val_in:      u64,
    bc_in:       i32,
    pos_in:      i64,
    ov_in:       i64,
    src:         const u8[:],
    coeff_probs: const u8[:],
    p_off:       i64,
) -> i32, u32, u64, i32, i64, i64 {
    guard p_off >= 0 && p_off <= coeff_probs.len - 11 else { return 5, rng_in, val_in, bc_in, pos_in, ov_in; }
    var range = rng_in;
    var value = val_in;
    var bit_count = bc_in;
    var pos = pos_in;
    var overread = ov_in;
    let cp = coeff_probs[p_off..p_off + 11];
    if read_bool_local(range, value, bit_count, pos, overread, src, cp[6]) == 0 {
        if read_bool_local(range, value, bit_count, pos, overread, src, cp[7]) == 0 {
            let v1 = VP8_CAT_BASE[0] + read_cat_bits_local(range, value, bit_count, pos, overread, src, VP8_CAT1_PROBS[..], VP8_CAT1_PROBS.len);
            return v1, range, value, bit_count, pos, overread;
        }
        let v2 = VP8_CAT_BASE[1] + read_cat_bits_local(range, value, bit_count, pos, overread, src, VP8_CAT2_PROBS[..], VP8_CAT2_PROBS.len);
        return v2, range, value, bit_count, pos, overread;
    }
    if read_bool_local(range, value, bit_count, pos, overread, src, cp[8]) == 0 {
        if read_bool_local(range, value, bit_count, pos, overread, src, cp[9]) == 0 {
            let v3 = VP8_CAT_BASE[2] + read_cat_bits_local(range, value, bit_count, pos, overread, src, VP8_CAT3_PROBS[..], VP8_CAT3_PROBS.len);
            return v3, range, value, bit_count, pos, overread;
        }
        let v4 = VP8_CAT_BASE[3] + read_cat_bits_local(range, value, bit_count, pos, overread, src, VP8_CAT4_PROBS[..], VP8_CAT4_PROBS.len);
        return v4, range, value, bit_count, pos, overread;
    }
    if read_bool_local(range, value, bit_count, pos, overread, src, cp[10]) == 0 {
        let v5 = VP8_CAT_BASE[4] + read_cat_bits_local(range, value, bit_count, pos, overread, src, VP8_CAT5_PROBS[..], VP8_CAT5_PROBS.len);
        return v5, range, value, bit_count, pos, overread;
    }
    let v6 = VP8_CAT_BASE[5] + read_cat_bits_local(range, value, bit_count, pos, overread, src, VP8_CAT6_PROBS[..], VP8_CAT6_PROBS.len);
    return v6, range, value, bit_count, pos, overread;
}

checkfree inline fn vp8_read_large_token_val(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    overread:    i64&,
    src:         const u8[:],
    coeff_probs: const u8[:],
    p_off:       i64,
) -> i32 {
    guard p_off >= 0 && p_off <= coeff_probs.len - 11 else { return 0; }
    let cp = coeff_probs[p_off..p_off + 11];
    if read_bool_local(range, value, bit_count, pos, overread, src, cp[3]) == 0 {
        if read_bool_local(range, value, bit_count, pos, overread, src, cp[4]) == 0 { return 2; }
        if read_bool_local(range, value, bit_count, pos, overread, src, cp[5]) == 0 { return 3; }
        return 4;
    }
    let res, nr, nv, nbc, np, nov = vp8_read_cat_token_val(range, value, bit_count, pos, overread, src, coeff_probs, p_off);
    range = nr;
    value = nv;
    bit_count = nbc;
    pos = np;
    overread = nov;
    return res;
}

checkfree inline fn vp8_skip_zeros_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    overread:    i64&,
    src:         const u8[:],
    coeff_probs: const u8[:],
    type_off:    i64,
    start_c:     i64,
    pv0:         i64,
    pv1:         i64,
) -> i64 {
    guard coeff_probs.len >= 1056 else { return 16; }
    let t_off = (type_off & 3) * 264;
    var c = start_c;
    var a0 = pv0 & 1;
    var a1 = pv1 & 1;
    loop {
        let p_off = t_off + (VP8_COEFF_BANDS[c & 15] & 7) * 33 + ((a0 & 1) + (a1 & 1)) * 11;
        if read_bool_local(range, value, bit_count, pos, overread, src, coeff_probs[p_off + 1]) != 0 {
            return c;
        }
        if c >= 15 { return 16; }
        c += 1;
        a0 = 0;
        a1 = 0;
    }
    return 16;
}

checkfree inline fn vp8_write_nonzero_coeff_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    overread:    i64&,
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
    guard blk.len >= 16 && coeff_probs.len >= 1056 else { return 0; }
    let p_off = (t_off & 3) * 264 + (VP8_COEFF_BANDS[c & 15] & 7) * 33 + ((pv0 & 1) + (pv1 & 1)) * 11;
    var mag:      i32 = 1;
    var is_large: i64 = 0;
    if read_bool_local(range, value, bit_count, pos, overread, src, coeff_probs[p_off + 2]) != 0 {
        mag = vp8_read_large_token_val(range, value, bit_count, pos, overread, src, coeff_probs, p_off);
        is_large = 1;
    }
    let q = if c == 0 { dc_q } else { ac_q };
    let val = (if read_bool_local(range, value, bit_count, pos, overread, src, 128) != 0 { -mag } else { mag }) * q;
    blk[VP8_ZIGZAG[c & 15] & 15] = val as! i16;
    return is_large;
}

// Decodes DC coeff at position 0, sets blk[0] without clearing AC when EOB at c==1.
// Returns true if decoding finished at DC-only (caller can return 1 immediately).
checkfree inline fn vp8_decode_dc0_check_eob_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    overread:    i64&,
    src:         const u8[:],
    blk:         i16[:],
    coeff_probs: const u8[:],
    t_off:       i64,
    dc_q:        i32,
    pv0:         i64&,
    pv1:         i64&,
) -> bool {
    guard blk.len >= 16 && t_off >= 0 && t_off + 264 <= coeff_probs.len else { return true; }
    let p_off0 = t_off + (VP8_COEFF_BANDS[0] & 7) * 33 + ((pv0 & 1) + (pv1 & 1)) * 11;
    var mag0:  i32 = 1;
    var is_l0: i64 = 0;
    if read_bool_local(range, value, bit_count, pos, overread, src, coeff_probs[p_off0 + 2]) != 0 {
        mag0 = vp8_read_large_token_val(range, value, bit_count, pos, overread, src, coeff_probs, p_off0);
        is_l0 = 1;
    }
    let v0 = ((if read_bool_local(range, value, bit_count, pos, overread, src, 128) != 0 { -mag0 } else { mag0 }) * dc_q) as! i16;
    pv1 = is_l0;
    pv0 = 1;
    let eob_p1 = t_off + (VP8_COEFF_BANDS[1] & 7) * 33 + (1 + (pv1 & 1)) * 11;
    if read_bool_local(range, value, bit_count, pos, overread, src, coeff_probs[eob_p1]) == 0 {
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

checkfree inline fn vp8_decode_ac_coeffs_loop_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    overread:    i64&,
    src:         const u8[:],
    blk:         i16[:],
    t_idx:       i64,
    t_off:       i64,
    init_c:      i64,
    init_c0:     i64,
    init_pv0:    i64,
    init_pv1:    i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    guard blk.len >= 16 && t_off >= 0 && t_off + 264 <= coeff_probs.len else { return 0; }
    var c = init_c;
    var c0 = init_c0;
    var pv0 = init_pv0;
    var pv1 = init_pv1;
    while c < 16 {
        if c != c0 {
            pv0 = 0;
            pv1 = 0;
        }
        pv1 = vp8_write_nonzero_coeff_local(
            range, value, bit_count, pos, overread, src, blk, coeff_probs, t_idx, c,
            pv0 & 1, pv1 & 1, dc_q, ac_q,
        ) & 1;
        pv0 = 1;
        c += 1;
        if c >= 16 { break; }
        let eob_p = t_off + (VP8_COEFF_BANDS[c & 15] & 7) * 33 + (1 + (pv1 & 1)) * 11;
        if read_bool_local(range, value, bit_count, pos, overread, src, coeff_probs[eob_p]) == 0 {
            break;
        }
        c0 = c;
        c = vp8_skip_zeros_local(
            range, value, bit_count, pos, overread, src, coeff_probs, t_idx, c0, pv0, pv1,
        );
    }
    return if c <= 1 { 1 } else { 2 };
}

checkfree inline fn vp8_decode_nonzero_coeffs_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    overread:    i64&,
    src:         const u8[:],
    blk:         i16[:],
    t_idx:       i64,
    start_c:     i64,
    init_left:   i64,
    init_above:  i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    guard blk.len >= 16 && coeff_probs.len >= 1056 else { return 0; }
    let t_off = (t_idx & 3) * 264;
    var pv0: i64 = init_left & 1;
    var pv1: i64 = init_above & 1;
    var c0 = start_c;
    var c = vp8_skip_zeros_local(
        range, value, bit_count, pos, overread, src, coeff_probs, t_idx, c0, pv0, pv1,
    );
    if c >= 16 { return 0; }
    if c == 0 {
        if c != c0 { pv0 = 0; pv1 = 0; }
        if vp8_decode_dc0_check_eob_local(range, value, bit_count, pos, overread, src, blk, coeff_probs, t_off, dc_q, pv0, pv1) {
            return 1;
        }
        c0 = 1;
        c = vp8_skip_zeros_local(
            range, value, bit_count, pos, overread, src, coeff_probs, t_idx, c0, pv0, pv1,
        );
    } else {
        for k in 16 { blk[k] = 0; }
    }
    return vp8_decode_ac_coeffs_loop_local(
        range, value, bit_count, pos, overread, src, blk, t_idx, t_off,
        c, c0, pv0, pv1, coeff_probs, dc_q, ac_q,
    );
}

// Decode up to 16 DCT/WHT coefficients for one 4x4 block with register-cached decoder state.
// Returns eob_kind: 0=empty, 1=dc_only, 2=has_ac (nonzero iff return != 0).
checkfree inline fn vp8_decode_block_tokens_local(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    overread:    i64&,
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
    let t_idx = blk_type & 3;
    let first_p = t_idx * 264 + (VP8_COEFF_BANDS[start_c & 15] & 7) * 33 + ((init_left & 1) + (init_above & 1)) * 11;
    if read_bool_local(range, value, bit_count, pos, overread, src, coeff_probs[first_p]) == 0 {
        return 0;
    }
    return vp8_decode_nonzero_coeffs_local(
        range, value, bit_count, pos, overread, src, blk, t_idx, start_c, init_left, init_above,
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

checkfree inline fn vp8_decode_token_range(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    overread:    i64&,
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
    guard left.len >= 9 && ab.len >= 9 && meob.len >= 25 else { return 0; }
    guard start_b >= 0 && end_b <= 25 else { return 0; }
    var any_nz: i32 = 0;
    var b = start_b;
    while b < end_b {
        let li = VP8_LEFT_CTX_IDX[b] & 15;
        let ai = VP8_ABOVE_CTX_IDX[b] & 15;
        if li < 9 && ai < 9 {
            let ek = vp8_decode_block_tokens_local(
                range, value, bit_count, pos, overread, src, coeffs, mb_coff_off + b * 16, blk_type,
                left[li], ab[ai], coeff_probs, dc_q, ac_q,
            );
            if ek != 0 {
                meob[b] = ek;
                left[li] = 1;
                ab[ai] = 1;
                any_nz = 1;
            } else {
                left[li] = 0;
                ab[ai] = 0;
            }
        }
        b += 1;
    }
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
    simd_zero_i32(left_ctx[0..9]);
    if row == 0 {
        simd_zero_i32(above_ctx[0..ab_n]);
    }
    simd_zero_i32(row_eobs[0..eob_n]);
}

checkfree inline fn vp8_decode_one_mb_tokens(
    range:       u32&,
    value:       u64&,
    bit_count:   i32&,
    pos:         i64&,
    overread:    i64&,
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
    guard a_off >= 0 && a_off <= above_ctx.len - 9 else { return; }
    let e_off = col * 25;
    guard e_off >= 0 && e_off <= row_eobs.len - 25 else { return; }
    let ab = above_ctx[a_off..a_off + 9];
    let meob = row_eobs[e_off..e_off + 25];
    let sid: i64 = (mb.segment_id as! i64) & 3;
    let c_off = col * 400;
    var any_nz: i32 = 0;
    if has_y2 {
        any_nz |= vp8_decode_token_range(
            range, value, bit_count, pos, overread, src, row_coeffs, c_off, meob,
            left_ctx, ab, 24, 25, 1, coeff_probs, dq.y2_dc[sid], dq.y2_ac[sid],
        );
    }
    let y_type: i64 = if has_y2 { 0 } else { 3 };
    any_nz |= vp8_decode_token_range(
        range, value, bit_count, pos, overread, src, row_coeffs, c_off, meob,
        left_ctx, ab, 0, 16, y_type, coeff_probs, dq.y1_dc[sid], dq.y1_ac[sid],
    );
    any_nz |= vp8_decode_token_range(
        range, value, bit_count, pos, overread, src, row_coeffs, c_off, meob,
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
        vp8_decode_one_mb_tokens(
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
