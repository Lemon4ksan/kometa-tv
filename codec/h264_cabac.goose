// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 9.3 Context-Adaptive Binary Arithmetic Coding (CABAC)
// arithmetic decoding engine, context initialization, and syntax element decoders.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

struct H264Cabac {
    range:             u32     = 510,
    offset:            u32     = 0,
    byte_pos:          i64     = 0,
    cur_byte:          u32     = 0,
    bits_left:         i32     = 0,
    overread:          bool    = false,
    state:             u8[436] = [0; 436],
    mps:               u8[436] = [0; 436],
    cached_valid:      bool    = false,
    cached_slice_type: i32     = 0,
    cached_init_idc:   i32     = 0,
    cached_qp:         i32     = 0,
    cached_state:      u8[436] = [0; 436],
    cached_mps:        u8[436] = [0; 436],
}

fn h264_cabac_refill(c: H264Cabac&, rbsp: const u8[:]) {
    let rbsp_len = rbsp.len;
    if c.bits_left == 0 && c.byte_pos + 1 < rbsp_len {
        let b0 = rbsp[c.byte_pos] as! u32;
        let b1 = rbsp[c.byte_pos + 1] as! u32;
        c.offset |= (b0 << 8) | b1;
        c.byte_pos += 2;
        c.bits_left = 16;
        return;
    }
    while c.bits_left <= 8 && c.byte_pos < rbsp_len {
        let shift = (8 - c.bits_left) as! u32;
        c.offset |= (rbsp[c.byte_pos] as! u32) << shift;
        c.byte_pos += 1;
        c.bits_left += 8;
    }
}

inline fn h264_cabac_renorm(c: H264Cabac&, rbsp: const u8[:]) {
    if c.range < 256 {
        let shift = (clz(c.range) - 55) as! i32;
        if c.bits_left < shift {
            c.overread = true;
            return;
        }
        c.range <<= (shift as! u32);
        c.offset <<= (shift as! u32);
        c.bits_left -= shift;
        if c.bits_left < 8 { h264_cabac_refill(c, rbsp); }
    }
}

fn h264_cabac_reinit_engine(c: H264Cabac&, rbsp: const u8[:], start_byte: i64) -> bool {
    c.byte_pos = start_byte;
    c.cur_byte = 0;
    c.bits_left = 0;
    c.overread = false;
    c.range = 510;
    c.offset = 0;
    if start_byte < 0 || start_byte + 1 >= rbsp.len {
        c.overread = true;
        return false;
    }
    let b0 = rbsp[start_byte] as! u32;
    let b1 = rbsp[start_byte + 1] as! u32;
    c.offset = (b0 << 17) | (b1 << 9);
    c.byte_pos = start_byte + 2;
    c.bits_left = 7;
    h264_cabac_refill(c, rbsp);
    return true;
}

fn h264_cabac_mn(slice_type: i32, cabac_init_idc: i32, i: i64) -> i32, i32 {
    guard i >= 0 && i < 276 else { return 0, 0; }
    if slice_type == H264_SLICE_I { return H264_CABAC_I_M[i], H264_CABAC_I_N[i]; }
    if cabac_init_idc == 1 { return H264_CABAC_PB1_M[i], H264_CABAC_PB1_N[i]; }
    if cabac_init_idc == 2 { return H264_CABAC_PB2_M[i], H264_CABAC_PB2_N[i]; }
    return H264_CABAC_PB0_M[i], H264_CABAC_PB0_N[i];
}

fn h264_cabac_8x8_mn(slice_type: i32, cabac_init_idc: i32, i: i64) -> i32, i32 {
    guard i >= 0 && i < 37 else { return 0, 0; }
    if slice_type == H264_SLICE_I { return H264_CABAC_8X8_I_M[i], H264_CABAC_8X8_I_N[i]; }
    if cabac_init_idc == 1 { return H264_CABAC_8X8_PB1_M[i], H264_CABAC_8X8_PB1_N[i]; }
    if cabac_init_idc == 2 { return H264_CABAC_8X8_PB2_M[i], H264_CABAC_8X8_PB2_N[i]; }
    return H264_CABAC_8X8_PB0_M[i], H264_CABAC_8X8_PB0_N[i];
}

fn h264_cabac_init_ctx_entry(c: H264Cabac&, idx: i64, m: i32, n: i32, qp: i32) {
    guard idx >= 0 && idx < H264_CABAC_NUM_CTX else { return; }
    var pre = ((m * qp) >> 4) + n;
    if pre < 1 { pre = 1; } else if pre > 126 { pre = 126; }
    if pre <= 63 {
        c.state[idx] = (63 - pre) as! u8;
        c.mps[idx] = 0;
    } else {
        c.state[idx] = (pre - 64) as! u8;
        c.mps[idx] = 1;
    }
}

fn h264_cabac_init_contexts(c: H264Cabac&, slice_type: i32, cabac_init_idc: i32, slice_qp_y: i32) {
    var qp = slice_qp_y;
    if qp < 0 { qp = 0; } else if qp > 51 { qp = 51; }

    for i in 276 {
        let m, n = h264_cabac_mn(slice_type, cabac_init_idc, i);
        h264_cabac_init_ctx_entry(c, i, m, n, qp);
    }
    for i in 37 {
        let m, n = h264_cabac_8x8_mn(slice_type, cabac_init_idc, i);
        h264_cabac_init_ctx_entry(c, 399 + i, m, n, qp);
    }
}

fn h264_cabac_init(
    c:              H264Cabac&,
    rbsp:           const u8[:],
    start_byte:     i64,
    slice_type:     i32,
    cabac_init_idc: i32,
    slice_qp_y:     i32,
) -> bool {
    let qp = clamp(slice_qp_y, 0, 51);
    if c.cached_valid && c.cached_slice_type == slice_type &&
        c.cached_init_idc == cabac_init_idc && c.cached_qp == qp {
        c.state = c.cached_state;
        c.mps = c.cached_mps;
    } else {
        h264_cabac_init_contexts(c, slice_type, cabac_init_idc, qp);
        c.cached_valid = true;
        c.cached_slice_type = slice_type;
        c.cached_init_idc = cabac_init_idc;
        c.cached_qp = qp;
        c.cached_state = c.state;
        c.cached_mps = c.mps;
    }
    return h264_cabac_reinit_engine(c, rbsp, start_byte);
}

// Decodes one regular binary decision using probability model `ctx_idx`.
inline fn h264_cabac_dec_bin(c: H264Cabac&, rbsp: const u8[:], ctx_idx: i64) -> i32 {
    guard ctx_idx >= 0 && ctx_idx < H264_CABAC_NUM_CTX else {
        c.overread = true;
        return 0;
    }
    let st: i64 = c.state[ctx_idx];
    guard st >= 0 && st < 64 else {
        c.overread = true;
        return 0;
    }
    let mps:       i32 = c.mps[ctx_idx];
    let q_range:   i64 = (c.range >> 6) & 3;
    let range_lps: u32 = H264_CABAC_RANGE_LPS[st * 4 + q_range];
    let r_mps:     u32 = c.range - range_lps;
    let r16:       u32 = r_mps << 16;

    var bin_val = mps;
    if c.offset >= r16 {
        bin_val = 1 - mps;
        c.offset -= r16;
        c.range = range_lps;
        if st == 0 { c.mps[ctx_idx] = (1 - mps) as! u8; }
        c.state[ctx_idx] = H264_CABAC_TRANS_LPS[st];
    } else {
        c.range = r_mps;
        c.state[ctx_idx] = H264_CABAC_TRANS_MPS[st];
    }
    h264_cabac_renorm(c, rbsp);
    return bin_val;
}

// Decodes one equiprobable bypass bin (Section 9.3.3.2.3).
inline fn h264_cabac_dec_bypass(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    if c.bits_left == 0 {
        c.overread = true;
    } else {
        c.bits_left -= 1;
    }
    var off = c.offset << 1;
    let r16 = c.range << 16;
    var res: i32 = 0;
    if off >= r16 {
        off -= r16;
        res = 1;
    }
    c.offset = off;
    if c.bits_left < 8 { h264_cabac_refill(c, rbsp); }
    return res;
}

// Decodes one termination bin (Section 9.3.3.2.4, ctxIdx 276).
inline fn h264_cabac_dec_term(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    c.range -= 2;
    let r16 = c.range << 16;
    if c.offset >= r16 {
        c.byte_pos -= (c.bits_left >> 3);
        c.bits_left &= 7;
        return 1;
    }
    h264_cabac_renorm(c, rbsp);
    return 0;
}

inline fn h264_cabac_dec_mb_skip(c: H264Cabac&, rbsp: const u8[:], is_b: bool, cond_a: i64, cond_b: i64) -> bool {
    let base: i64 = if is_b { 24 } else { 11 };
    return h264_cabac_dec_bin(c, rbsp, base + cond_a + cond_b) != 0;
}

fn h264_cabac_dec_i_suffix(
    c:       H264Cabac&,
    rbsp:    const u8[:],
    cbp_ctx: i64,
    ch0_ctx: i64,
    ch1_ctx: i64,
    m0_ctx:  i64,
    m1_ctx:  i64,
) -> i32 {
    if h264_cabac_dec_term(c, rbsp) != 0 { return 25; }
    let cbp_luma = h264_cabac_dec_bin(c, rbsp, cbp_ctx);
    var cbp_chroma: i32 = 0;
    if h264_cabac_dec_bin(c, rbsp, ch0_ctx) != 0 {
        cbp_chroma = 1 + h264_cabac_dec_bin(c, rbsp, ch1_ctx);
    }
    let m0 = h264_cabac_dec_bin(c, rbsp, m0_ctx);
    let m1 = h264_cabac_dec_bin(c, rbsp, m1_ctx);
    return 1 + ((m0 << 1) | m1) + cbp_chroma * 4 + cbp_luma * 12;
}

fn h264_cabac_dec_mb_type_i(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 3 + cond_a + cond_b) == 0 { return 0; }
    return h264_cabac_dec_i_suffix(c, rbsp, 6, 7, 8, 9, 10);
}

fn h264_cabac_dec_mb_type_p(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 14) == 0 {
        if h264_cabac_dec_bin(c, rbsp, 15) == 0 {
            return if h264_cabac_dec_bin(c, rbsp, 16) == 0 { 0 } else { 3 };
        }
        return if h264_cabac_dec_bin(c, rbsp, 17) == 0 { 2 } else { 1 };
    }
    if h264_cabac_dec_bin(c, rbsp, 17) == 0 { return 5; }
    return 5 + h264_cabac_dec_i_suffix(c, rbsp, 18, 19, 19, 20, 20);
}

fn h264_cabac_dec_sub_mb_type_p(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 21) != 0 { return 0; }
    if h264_cabac_dec_bin(c, rbsp, 22) == 0 { return 1; }
    return if h264_cabac_dec_bin(c, rbsp, 23) != 0 { 2 } else { 3 };
}

fn h264_cabac_dec_b_tail(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 32) == 0 {
        let a = h264_cabac_dec_bin(c, rbsp, 32);
        let b = h264_cabac_dec_bin(c, rbsp, 32);
        let d = h264_cabac_dec_bin(c, rbsp, 32);
        return 12 + (a << 2) + (b << 1) + d;
    }
    if h264_cabac_dec_bin(c, rbsp, 32) == 0 {
        if h264_cabac_dec_bin(c, rbsp, 32) == 0 {
            return 20 + h264_cabac_dec_bin(c, rbsp, 32);
        }
        if h264_cabac_dec_bin(c, rbsp, 32) == 0 { return 23; }
        return 23 + h264_cabac_dec_i_suffix(c, rbsp, 33, 34, 34, 35, 35);
    }
    return if h264_cabac_dec_bin(c, rbsp, 32) == 0 { 11 } else { 22 };
}

fn h264_cabac_dec_mb_type_b(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 27 + cond_a + cond_b) == 0 { return 0; }
    if h264_cabac_dec_bin(c, rbsp, 30) == 0 {
        return 1 + h264_cabac_dec_bin(c, rbsp, 32);
    }
    if h264_cabac_dec_bin(c, rbsp, 31) == 0 {
        let a = h264_cabac_dec_bin(c, rbsp, 32);
        let b = h264_cabac_dec_bin(c, rbsp, 32);
        let d = h264_cabac_dec_bin(c, rbsp, 32);
        return 3 + (a << 2) + (b << 1) + d;
    }
    return h264_cabac_dec_b_tail(c, rbsp);
}

fn h264_cabac_dec_sub_mb_type_b(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 36) == 0 { return 0; }
    if h264_cabac_dec_bin(c, rbsp, 37) == 0 { return 1 + h264_cabac_dec_bin(c, rbsp, 39); }
    if h264_cabac_dec_bin(c, rbsp, 38) == 0 {
        let a = h264_cabac_dec_bin(c, rbsp, 39);
        return 3 + (a << 1) + h264_cabac_dec_bin(c, rbsp, 39);
    }
    if h264_cabac_dec_bin(c, rbsp, 39) == 0 {
        let a = h264_cabac_dec_bin(c, rbsp, 39);
        return 7 + (a << 1) + h264_cabac_dec_bin(c, rbsp, 39);
    }
    return 11 + h264_cabac_dec_bin(c, rbsp, 39);
}

inline fn h264_cabac_dec_i4_flag(c: H264Cabac&, rbsp: const u8[:]) -> bool {
    return h264_cabac_dec_bin(c, rbsp, 68) != 0;
}

fn h264_cabac_dec_i4_rem(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    var v: i32 = 0;
    for i in 3 { v |= h264_cabac_dec_bin(c, rbsp, 69) << (i as! u32); }
    return v;
}

fn h264_cabac_dec_chroma_mode(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 64 + cond_a + cond_b) == 0 { return 0; }
    if h264_cabac_dec_bin(c, rbsp, 67) == 0 { return 1; }
    return if h264_cabac_dec_bin(c, rbsp, 67) == 0 { 2 } else { 3 };
}

inline fn h264_cabac_dec_t8x8(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> bool {
    return h264_cabac_dec_bin(c, rbsp, 399 + cond_a + cond_b) != 0;
}

fn h264_cabac_dec_qp_delta(c: H264Cabac&, rbsp: const u8[:], prev_nz: bool) -> i32 {
    let inc0: i64 = if prev_nz { 1 } else { 0 };
    if h264_cabac_dec_bin(c, rbsp, 60 + inc0) == 0 { return 0; }
    var u:   i32 = 1;
    var ctx: i64 = 62;
    while h264_cabac_dec_bin(c, rbsp, ctx) != 0 {
        u += 1;
        ctx = 63;
        if u > 64 || c.overread { return 0; }
    }
    let mag = (u + 1) >> 1;
    return if (u & 1) != 0 { mag } else { -mag };
}

fn h264_cabac_dec_ref_idx(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 54 + cond_a + 2 * cond_b) == 0 { return 0; }
    var idx: i32 = 1;
    var ctx: i64 = 58;
    while h264_cabac_dec_bin(c, rbsp, ctx) != 0 {
        idx += 1;
        ctx = 59;
        if idx >= 32 || c.overread { return 0; }
    }
    return idx;
}

fn h264_cabac_dec_egk_suffix(c: H264Cabac&, rbsp: const u8[:], k: i32) -> i32 {
    var exp = k;
    while h264_cabac_dec_bypass(c, rbsp) != 0 {
        exp += 1;
        if exp > 24 || c.overread { return 0; }
    }
    var suf: i32 = 0;
    for _ in exp { suf = (suf << 1) | h264_cabac_dec_bypass(c, rbsp); }
    let base: i32 = ((1 as! i32) << (exp as! u32)) - ((1 as! i32) << (k as! u32));
    return base + suf;
}

fn h264_cabac_dec_mvd_prefix(c: H264Cabac&, rbsp: const u8[:], base: i64) -> i32 {
    var mag: i32 = 1;
    while mag < 9 {
        let off = 3 + (if mag < 4 { mag - 1 } else { 3 });
        if h264_cabac_dec_bin(c, rbsp, base + off) == 0 { break; }
        mag += 1;
    }
    return mag;
}

fn h264_cabac_dec_mvd_comp(c: H264Cabac&, rbsp: const u8[:], comp: i64, abs_sum: i32) -> i32 {
    let base: i64 = if comp == 0 { 40 } else { 47 };
    let inc0: i64 = if abs_sum > 32 { 2 } else if abs_sum > 2 { 1 } else { 0 };
    if h264_cabac_dec_bin(c, rbsp, base + inc0) == 0 { return 0; }

    var mag = h264_cabac_dec_mvd_prefix(c, rbsp, base);
    if mag == 9 { mag += h264_cabac_dec_egk_suffix(c, rbsp, 3); }
    return if h264_cabac_dec_bypass(c, rbsp) != 0 { -mag } else { mag };
}

fn h264_cabac_abs_suffix(c: H264Cabac&, rbsp: const u8[:], base: i64, cat: i64, num_gt1: i32) -> i32 {
    let cap1: i32 = if cat == 3 { 3 } else { 4 };
    let gt_clamped = if num_gt1 > cap1 { cap1 } else { num_gt1 };
    let inc1: i64 = 5 + gt_clamped;
    var mag: i32 = 1;
    while mag < 14 {
        if h264_cabac_dec_bin(c, rbsp, base + inc1) == 0 { break; }
        mag += 1;
    }
    if mag == 14 { mag += h264_cabac_dec_egk_suffix(c, rbsp, 0); }
    return mag;
}

fn h264_cabac_dec_abs_m1(
    c:       H264Cabac&,
    rbsp:    const u8[:],
    cat:     i64,
    num_eq1: i32,
    num_gt1: i32,
) -> i32 {
    guard cat >= 0 && cat <= 5 else { return 0; }
    let base: i64 = if cat < 5 { 227 + H264_ABS_CTX_OFF[cat] } else { 426 };
    let inc0: i32 = if num_gt1 != 0 { 0 } else {
        let t = 1 + num_eq1;
        if t > 4 { 4 } else { t }
    };
    if h264_cabac_dec_bin(c, rbsp, base + inc0) == 0 { return 0; }
    return h264_cabac_abs_suffix(c, rbsp, base, cat, num_gt1);
}

fn h264_cabac_sig_inc(cat: i64, i: i64) -> i64, i64 {
    if cat == 5 {
        guard i >= 0 && i < 63 else { return 0, 0; }
        return H264_SIG_8X8_INC[i], H264_LAST_8X8_INC[i];
    }
    let inc: i64 = if cat == 3 && i > 2 { 2 } else { i };
    return inc, inc;
}

fn h264_cabac_dec_sig_map(
    c:         H264Cabac&,
    rbsp:      const u8[:],
    cat:       i64,
    max_coeff: i64,
    sig_map:   u8[:],
) -> i64 {
    guard cat >= 0 && cat <= 5 && max_coeff > 0 && max_coeff <= 64 && sig_map.len >= max_coeff else { return 0; }
    let sig_base:  i64 = if cat < 5 { 105 + H264_SIG_CTX_OFF[cat] } else { 402 };
    let last_base: i64 = if cat < 5 { 166 + H264_LAST_CTX_OFF[cat] } else { 417 };
    let limit = max_coeff - 1;
    for i in limit {
        let inc_sig, inc_last = h264_cabac_sig_inc(cat, i);
        if h264_cabac_dec_bin(c, rbsp, sig_base + inc_sig) != 0 {
            sig_map[i] = 1;
            if h264_cabac_dec_bin(c, rbsp, last_base + inc_last) != 0 { return i; }
        }
    }
    sig_map[limit] = 1;
    return limit;
}

fn h264_cabac_dec_levels(
    c:         H264Cabac&,
    rbsp:      const u8[:],
    cat:       i64,
    last_idx:  i64,
    sig_map:   const u8[:],
    levels:    i32[:],
    start_pos: i64,
) {
    let n = last_idx + 1;
    guard start_pos >= 0 && n > 0 && n <= sig_map.len && start_pos + n <= levels.len else { return; }
    var num_eq1: i32 = 0;
    var num_gt1: i32 = 0;
    for step in n {
        let i = n - 1 - step;
        if sig_map[i] != 0 {
            let abs_m1 = h264_cabac_dec_abs_m1(c, rbsp, cat, num_eq1, num_gt1);
            let sign = h264_cabac_dec_bypass(c, rbsp);
            let val = abs_m1 + 1;
            levels[start_pos + i] = if sign != 0 { -val } else { val };
            if abs_m1 == 0 { num_eq1 += 1; } else { num_gt1 += 1; }
        }
    }
}

// Decodes CABAC residual levels for one transform block of `max_coeff` coefficients
// into `levels[start_pos .. start_pos + max_coeff]`. Returns coded_block_flag (`true` if coded).
fn h264_cabac_dec_residual_block(
    c:         H264Cabac&,
    rbsp:      const u8[:],
    cat:       i64,
    cbf_inc:   i64,
    max_coeff: i64,
    levels:    i32[:],
    start_pos: i64,
) -> bool {
    guard cat >= 0 && cat <= 5 && max_coeff > 0 && max_coeff <= 64 else { return false; }
    guard start_pos >= 0 && start_pos + max_coeff <= levels.len else { return false; }
    fill(levels[start_pos..start_pos + max_coeff], 0);
    if cat < 5 {
        let cbf_off: i64 = H264_CBF_CTX_OFF[cat];
        if h264_cabac_dec_bin(c, rbsp, 85 + cbf_off + cbf_inc) == 0 {
            return false;
        }
    }
    var sig_map: u8[64] = [0; 64];
    let last_idx = h264_cabac_dec_sig_map(c, rbsp, cat, max_coeff, sig_map[..]);
    h264_cabac_dec_levels(c, rbsp, cat, last_idx, sig_map[..], levels, start_pos);
    return true;
}
