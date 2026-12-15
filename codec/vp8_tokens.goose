// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

extern fn ktv_vp8_decode_mb_row_tokens(
    bd_st:       u32[:],
    src:         const u8[:],
    mb_flags:    u8[:],
    dq_tbl:      const i32[:],
    coeff_probs: const u8[:],
    left_ctx:    i32[:],
    above_ctx:   i32[:],
    row_coeffs:  i16[:],
    row_eobs:    i32[:],
    row:         i64,
    mb_cols:     i64,
) = "ktv_vp8_decode_mb_row_tokens";

fn bd_pack_u32(d: const Vp8BoolDecoder&, st: u32[:]) {
    let p = d.pos as! u64;
    let ov = d.overread_bytes as! u64;
    st[0] = d.range;
    st[1] = (d.value & 0xffffffff) as! u32;
    st[2] = ((d.value >> 32) & 0xffffffff) as! u32;
    st[3] = d.bit_count as! u32;
    st[4] = (p & 0xffffffff) as! u32;
    st[5] = ((p >> 32) & 0xffffffff) as! u32;
    st[6] = (ov & 0xffffffff) as! u32;
    st[7] = ((ov >> 32) & 0xffffffff) as! u32;
}

fn bd_unpack_u32(d: Vp8BoolDecoder&, st: const u32[:]) {
    let lo_v: u64 = st[1];
    let hi_v: u64 = st[2];
    let lo_p: u64 = st[4];
    let hi_p: u64 = st[5];
    let lo_o: u64 = st[6];
    let hi_o: u64 = st[7];
    d.range = st[0];
    d.value = lo_v | (hi_v << 32);
    d.bit_count = st[3] as! i32;
    d.pos = (lo_p | (hi_p << 32)) as! i64;
    d.overread_bytes = (lo_o | (hi_o << 32)) as! i64;
}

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

fn vp8_read_large_token(
    d:           Vp8BoolDecoder&,
    src:         const u8[:],
    coeff_probs: const u8[:],
    p_off:       i64,
) -> i32 {
    guard p_off >= 0 && p_off + 11 <= coeff_probs.len else { return 0; }
    if d.read_bool(src, coeff_probs[p_off + 3]) == 0 {
        if d.read_bool(src, coeff_probs[p_off + 4]) == 0 { return 2; }
        if d.read_bool(src, coeff_probs[p_off + 5]) == 0 { return 3; }
        return 4;
    }
    if d.read_bool(src, coeff_probs[p_off + 6]) == 0 {
        if d.read_bool(src, coeff_probs[p_off + 7]) == 0 {
            return VP8_CAT_BASE[0] + d.read_cat_bits(src, VP8_CAT1_PROBS[..], VP8_CAT1_PROBS.len);
        }
        return VP8_CAT_BASE[1] + d.read_cat_bits(src, VP8_CAT2_PROBS[..], VP8_CAT2_PROBS.len);
    }
    if d.read_bool(src, coeff_probs[p_off + 8]) == 0 {
        if d.read_bool(src, coeff_probs[p_off + 9]) == 0 {
            return VP8_CAT_BASE[2] + d.read_cat_bits(src, VP8_CAT3_PROBS[..], VP8_CAT3_PROBS.len);
        }
        return VP8_CAT_BASE[3] + d.read_cat_bits(src, VP8_CAT4_PROBS[..], VP8_CAT4_PROBS.len);
    }
    if d.read_bool(src, coeff_probs[p_off + 10]) == 0 {
        return VP8_CAT_BASE[4] + d.read_cat_bits(src, VP8_CAT5_PROBS[..], VP8_CAT5_PROBS.len);
    }
    return VP8_CAT_BASE[5] + d.read_cat_bits(src, VP8_CAT6_PROBS[..], VP8_CAT6_PROBS.len);
}

fn vp8_advance_zeros(
    d:           Vp8BoolDecoder&,
    src:         const u8[:],
    coeff_probs: const u8[:],
    type_off:    i64,
    start_c:     i64,
    start_prev:  i64,
) -> i64, i64, bool {
    var c = start_c;
    var p_off = type_off + VP8_COEFF_BANDS[c] * 33 + start_prev * 11;
    guard p_off + 11 <= coeff_probs.len else { return c, p_off, true; }
    while d.read_bool(src, coeff_probs[p_off + 1]) == 0 {
        if c >= 15 { return c, p_off, true; }
        c += 1;
        p_off = type_off + VP8_COEFF_BANDS[c] * 33;
        guard p_off + 11 <= coeff_probs.len else { return c, p_off, true; }
    }
    return c, p_off, false;
}

fn vp8_decode_coeff_step(
    d:           Vp8BoolDecoder&,
    src:         const u8[:],
    coeffs:      i16[:],
    blk_off:     i64,
    type_off:    i64,
    c:           i64,
    prev:        i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i64, i64, bool {
    guard blk_off >= 0 && blk_off + 16 <= coeffs.len else { return c, prev, true; }
    let eob_p = type_off + VP8_COEFF_BANDS[c] * 33 + prev * 11;
    guard eob_p + 11 <= coeff_probs.len else { return c, prev, true; }
    if d.read_bool(src, coeff_probs[eob_p]) == 0 { return c, prev, true; }
    let nc, p_off, hit_end = vp8_advance_zeros(d, src, coeff_probs, type_off, c, prev);
    if hit_end || nc < 0 || nc >= 16 || p_off + 3 > coeff_probs.len {
        return nc, 0, true;
    }
    var mag:       i32 = 1;
    var next_prev: i64 = 1;
    if d.read_bool(src, coeff_probs[p_off + 2]) != 0 {
        mag = vp8_read_large_token(d, src, coeff_probs, p_off);
        next_prev = 2;
    }
    let q = if nc == 0 { dc_q } else { ac_q };
    let val = (if d.read_bit(src) != 0 { -mag } else { mag }) * q;
    coeffs[blk_off + VP8_ZIGZAG[nc]] = val as! i16;
    if nc >= 15 { return nc, next_prev, true; }
    return nc + 1, next_prev, false;
}

fn vp8_decode_first_coeff(
    d:           Vp8BoolDecoder&,
    src:         const u8[:],
    coeffs:      i16[:],
    blk_off:     i64,
    type_off:    i64,
    start_c:     i64,
    init_ctx:    i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i64, i64, bool {
    let f_nc, f_poff, f_hit = vp8_advance_zeros(d, src, coeff_probs, type_off, start_c, init_ctx);
    if f_hit || f_nc < 0 || f_nc >= 16 || f_poff + 3 > coeff_probs.len {
        return f_nc, init_ctx, true;
    }
    var f_mag:       i32 = 1;
    var f_next_prev: i64 = 1;
    if d.read_bool(src, coeff_probs[f_poff + 2]) != 0 {
        f_mag = vp8_read_large_token(d, src, coeff_probs, f_poff);
        f_next_prev = 2;
    }
    let f_q = if f_nc == 0 { dc_q } else { ac_q };
    coeffs[blk_off + VP8_ZIGZAG[f_nc]] = ((if d.read_bit(src) != 0 { -f_mag } else { f_mag }) * f_q) as! i16;
    if f_nc >= 15 { return 16, f_next_prev, true; }
    return f_nc + 1, f_next_prev, false;
}

fn vp8_decode_nonzero_block(
    d:           Vp8BoolDecoder&,
    src:         const u8[:],
    coeffs:      i16[:],
    blk_off:     i64,
    type_off:    i64,
    start_c:     i64,
    init_ctx:    i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32, i32 {
    for k in 16 { coeffs[blk_off + k] = 0; }
    var c, prev, done_first = vp8_decode_first_coeff(
        d, src, coeffs, blk_off, type_off, start_c, init_ctx, coeff_probs, dc_q, ac_q,
    );
    if !done_first {
        while c < 16 {
            let nc, np, done = vp8_decode_coeff_step(
                d, src, coeffs, blk_off, type_off, c, prev, coeff_probs, dc_q, ac_q,
            );
            c = nc;
            prev = np;
            if done { break; }
        }
    }
    let nonzero:  i32 = if c != start_c { 1 } else { 0 };
    let eob_kind: i32 = if nonzero == 0 { 0 } else if c <= 1 { 1 } else { 2 };
    return eob_kind, nonzero;
}

// Decode up to 16 DCT/WHT coefficients for one 4x4 block.
// Returns (eob_kind: 0=empty, 1=dc_only, 2=has_ac; nonzero_flag: 0 or 1).
fn vp8_decode_block_tokens(
    d:           Vp8BoolDecoder&,
    src:         const u8[:],
    coeffs:      i16[:],
    blk_off:     i64,
    blk_type:    i64,
    init_ctx:    i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32, i32 {
    guard blk_off >= 0 && blk_off + 16 <= coeffs.len else { return 0, 0; }
    guard blk_type >= 0 && blk_type < 4 && init_ctx >= 0 && init_ctx < 3 else { return 0, 0; }
    let start_c: i64 = if blk_type == 0 { 1 } else { 0 };
    let type_off = blk_type * 264;
    let first_eob_p = type_off + VP8_COEFF_BANDS[start_c] * 33 + init_ctx * 11;
    guard first_eob_p + 11 <= coeff_probs.len else { return 0, 0; }
    if d.read_bool(src, coeff_probs[first_eob_p]) == 0 {
        return 0, 0;
    }
    return vp8_decode_nonzero_block(
        d, src, coeffs, blk_off, type_off, start_c, init_ctx, coeff_probs, dc_q, ac_q,
    );
}

fn vp8_reset_mb_token_ctx(
    left:      i32[:],
    above:     i32[:],
    above_off: i64,
    has_y2:    bool,
) {
    guard left.len >= 9 && above_off >= 0 && above_off + 9 <= above.len else { return; }
    for k in 8 {
        left[k] = 0;
        above[above_off + k] = 0;
    }
    if has_y2 {
        left[8] = 0;
        above[above_off + 8] = 0;
    }
}

fn vp8_decode_token_range(
    d:           Vp8BoolDecoder&,
    src:         const u8[:],
    coeffs:      i16[:],
    mb_coff_off: i64,
    eobs:        i32[:],
    mb_eob_off:  i64,
    left:        i32[:],
    above:       i32[:],
    above_off:   i64,
    start_b:     i64,
    end_b:       i64,
    blk_type:    i64,
    coeff_probs: const u8[:],
    dc_q:        i32,
    ac_q:        i32,
) -> i32 {
    guard left.len >= 9 && above_off >= 0 && above_off + 9 <= above.len else { return 0; }
    guard start_b >= 0 && end_b <= 25 && end_b <= VP8_LEFT_CTX_IDX.len else { return 0; }
    guard mb_eob_off >= 0 && mb_eob_off + 25 <= eobs.len else { return 0; }
    var any_nz: i32 = 0;
    var b = start_b;
    while b < end_b {
        let li = VP8_LEFT_CTX_IDX[b];
        let ai = above_off + VP8_ABOVE_CTX_IDX[b];
        let ctx: i64 = left[li] + above[ai];
        let ek, nz = vp8_decode_block_tokens(
            d, src, coeffs, mb_coff_off + b * 16, blk_type, ctx, coeff_probs, dc_q, ac_q,
        );
        eobs[mb_eob_off + b] = ek;
        left[li] = nz;
        above[ai] = nz;
        if nz != 0 { any_nz = 1; }
        b += 1;
    }
    return any_nz;
}

fn vp8_clear_token_row(
    left_ctx:   i32[:],
    above_ctx:  i32[:],
    row_coeffs: i16[:],
    row_eobs:   i32[:],
    row:        i64,
    mb_cols:    i64,
) {
    guard left_ctx.len >= 9 && above_ctx.len >= mb_cols * 9 else { return; }
    guard row_coeffs.len >= mb_cols * 400 && row_eobs.len >= mb_cols * 25 else { return; }
    simd_zero_i32(left_ctx[0..9]);
    if row == 0 {
        simd_zero_i32(above_ctx[0..mb_cols * 9]);
    }
    simd_zero_i32(row_eobs[0..mb_cols * 25]);
}

fn vp8_decode_one_mb_tokens(
    d:           Vp8BoolDecoder&,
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
    var sid: i64 = mb.segment_id;
    if sid < 0 || sid > 3 { sid = 0; }
    let c_off = col * 400;
    let e_off = col * 25;
    var any_nz: i32 = 0;
    if has_y2 {
        any_nz |= vp8_decode_token_range(
            d, src, row_coeffs, c_off, row_eobs, e_off, left_ctx, above_ctx, a_off, 24, 25, 1,
            coeff_probs, dq.y2_dc[sid], dq.y2_ac[sid],
        );
    }
    let y_type: i64 = if has_y2 { 0 } else { 3 };
    any_nz |= vp8_decode_token_range(
        d, src, row_coeffs, c_off, row_eobs, e_off, left_ctx, above_ctx, a_off, 0, 16, y_type,
        coeff_probs, dq.y1_dc[sid], dq.y1_ac[sid],
    );
    any_nz |= vp8_decode_token_range(
        d, src, row_coeffs, c_off, row_eobs, e_off, left_ctx, above_ctx, a_off, 16, 24, 2,
        coeff_probs, dq.uv_dc[sid], dq.uv_ac[sid],
    );
    mb.has_nonzero = any_nz != 0;
}

fn vp8_pack_row_dequant(dq: const Vp8DequantTable&, dq_arr: i32[:]) {
    for s in 4 {
        dq_arr[s] = dq.y1_dc[s];
        dq_arr[4 + s] = dq.y1_ac[s];
        dq_arr[8 + s] = dq.uv_dc[s];
        dq_arr[12 + s] = dq.uv_ac[s];
        dq_arr[16 + s] = dq.y2_dc[s];
        dq_arr[20 + s] = dq.y2_ac[s];
    }
}

fn vp8_pack_row_flags(mbs: const Vp8MbInfo[:], cur_base: i64, mb_cols: i64, mb_flags: u8[:]) {
    for col in mb_cols {
        let ym = mbs[cur_base + col].y_mode;
        let has_y2: u8 = if ym != VP8_B_PRED && ym != VP8_SPLITMV { 2 } else { 0 };
        let sk:     u8 = if mbs[cur_base + col].skip_coeff { 1 } else { 0 };
        let sid:    u8 = (mbs[cur_base + col].segment_id & 3) as! u8;
        mb_flags[col] = sk | has_y2 | (sid << 2);
    }
}

// Decode all residual tokens for one macroblock row on partition `d`.
fn vp8_decode_mb_row_tokens(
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
    guard mb_cols > 0 && row >= 0 else { return; }
    let cur_base = (row + 1) * mbi_stride + 1;
    guard cur_base + mb_cols <= mbs.len else { return; }
    if simd_enabled() && mb_cols <= 512 {
        var mb_flags: u8[512] = [0; 512];
        var dq_arr:   i32[24] = [0; 24];
        var st:       u32[8]  = [0; 8];
        vp8_pack_row_dequant(dq, dq_arr[..]);
        vp8_pack_row_flags(mbs, cur_base, mb_cols, mb_flags[..]);
        bd_pack_u32(d, st[..]);
        ktv_vp8_decode_mb_row_tokens(
            st[..], src, mb_flags[..], dq_arr[..], coeff_probs, left_ctx, above_ctx, row_coeffs,
            row_eobs, row, mb_cols,
        );
        bd_unpack_u32(d, st[..]);
        for col in mb_cols { mbs[cur_base + col].has_nonzero = (mb_flags[col] & 0x80) != 0; }
        return;
    }
    vp8_clear_token_row(left_ctx, above_ctx, row_coeffs, row_eobs, row, mb_cols);
    for col in mb_cols {
        vp8_decode_one_mb_tokens(
            d, src, mbs[cur_base + col], col, dq, coeff_probs, left_ctx, above_ctx, row_coeffs,
            row_eobs,
        );
    }
}
