// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 9.3 Context-Adaptive Binary Arithmetic Coding (CABAC)
// arithmetic decoding engine, context initialization, and syntax element decoders.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

// Packed CABAC context transition LUTs indexed by `(state << 1) | mps` (0..127).
const H264_CABAC_PACKED_TRANS_LPS: u8[128] = [
    1, 0, 0, 1, 2, 3, 4, 5, 4, 5, 8, 9, 8, 9, 10, 11,
    12, 13, 14, 15, 16, 17, 18, 19, 18, 19, 22, 23, 22, 23, 24, 25,
    26, 27, 26, 27, 30, 31, 30, 31, 32, 33, 32, 33, 36, 37, 36, 37,
    38, 39, 38, 39, 42, 43, 42, 43, 44, 45, 44, 45, 46, 47, 48, 49,
    48, 49, 50, 51, 52, 53, 52, 53, 54, 55, 54, 55, 56, 57, 58, 59,
    58, 59, 60, 61, 60, 61, 60, 61, 62, 63, 64, 65, 64, 65, 66, 67,
    66, 67, 66, 67, 68, 69, 68, 69, 70, 71, 70, 71, 70, 71, 72, 73,
    72, 73, 72, 73, 74, 75, 74, 75, 74, 75, 76, 77, 76, 77, 126, 127,
];

const H264_CABAC_PACKED_TRANS_MPS: u8[128] = [
    2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17,
    18, 19, 20, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30, 31, 32, 33,
    34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 46, 47, 48, 49,
    50, 51, 52, 53, 54, 55, 56, 57, 58, 59, 60, 61, 62, 63, 64, 65,
    66, 67, 68, 69, 70, 71, 72, 73, 74, 75, 76, 77, 78, 79, 80, 81,
    82, 83, 84, 85, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97,
    98, 99, 100, 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112, 113,
    114, 115, 116, 117, 118, 119, 120, 121, 122, 123, 124, 125, 124, 125, 126, 127,
];

struct H264Cabac {
    range:             u32     = 510,
    offset:            u32     = 0,
    byte_pos:          i64     = 0,
    cur_byte:          u32     = 0,
    bits_left:         i32     = 0,
    overread:          bool    = false,
    ctx:               u8[436] = [0; 436],
    cached_valid:      bool    = false,
    cached_slice_type: i32     = 0,
    cached_init_idc:   i32     = 0,
    cached_qp:         i32     = 0,
    cached_ctx:        u8[436] = [0; 436],
    // Cold mirror arrays updated only on slice init for unit-test inspection.
    state: u8[436] = [0; 436],
    mps:   u8[436] = [0; 436],
}

checkfree inline fn h264_cabac_refill_local(
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    rbsp:      const u8[:],
) {
    var bp = byte_pos;
    var bl = bits_left;
    var off = offset;
    if bl == 0 {
        let bp1 = bp + 1;
        if bp >= 0 && bp < rbsp.len && bp1 >= 0 && bp1 < rbsp.len {
            let b0 = rbsp[bp] as! u32;
            let b1 = rbsp[bp1] as! u32;
            offset = off | (b0 << 8) | b1;
            byte_pos = bp + 2;
            bits_left = 16;
            return;
        }
    }
    for _ in 4 {
        if bl > 8 || bp < 0 || bp >= rbsp.len { break; }
        let shift = (8 - bl) as! u32;
        off |= (rbsp[bp] as! u32) << shift;
        bp += 1;
        bl += 8;
    }
    offset = off;
    byte_pos = bp;
    bits_left = bl;
}

checkfree inline fn h264_cabac_renorm_local(
    range:     u32&,
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) {
    if range < 256 {
        let shift = (clz(range) - 55) as! i32;
        if bits_left < shift {
            overread = true;
            return;
        }
        range <<= (shift as! u32);
        offset <<= (shift as! u32);
        bits_left -= shift;
        if bits_left < 8 { h264_cabac_refill_local(offset, byte_pos, bits_left, rbsp); }
    }
}

checkfree inline fn h264_cabac_dec_bin_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    ctx_idx:   i64,
) -> i32 {
    guard ctx_idx >= 0 && ctx_idx < ctx_arr.len else {
        overread = true;
        return 0;
    }
    let packed: i64 = ctx_arr[ctx_idx];
    guard packed >= 0 && packed < 128 else {
        overread = true;
        return 0;
    }
    let mps:     i32 = (packed & 1) as! i32;
    let q_range: i64 = (range >> 6) & 3;
    let lps_idx: i64 = ((packed & 126) << 1) | q_range;
    guard lps_idx >= 0 && lps_idx < 256 else {
        overread = true;
        return 0;
    }
    let range_lps: u32 = H264_CABAC_RANGE_LPS[lps_idx];
    let r_mps:     u32 = range - range_lps;
    let r16:       u32 = r_mps << 16;

    var bin_val = mps;
    if offset >= r16 {
        bin_val = 1 - mps;
        offset -= r16;
        range = range_lps;
        ctx_arr[ctx_idx] = H264_CABAC_PACKED_TRANS_LPS[packed];
    } else {
        range = r_mps;
        ctx_arr[ctx_idx] = H264_CABAC_PACKED_TRANS_MPS[packed];
    }
    h264_cabac_renorm_local(range, offset, byte_pos, bits_left, overread, rbsp);
    return bin_val;
}

checkfree inline fn h264_cabac_dec_bypass_local(
    range:     u32,
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) -> i32 {
    if bits_left == 0 {
        overread = true;
    } else {
        bits_left -= 1;
    }
    var off = offset << 1;
    let r16 = range << 16;
    var res: i32 = 0;
    if off >= r16 {
        off -= r16;
        res = 1;
    }
    offset = off;
    if bits_left < 8 { h264_cabac_refill_local(offset, byte_pos, bits_left, rbsp); }
    return res;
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
    h264_cabac_refill_local(c.offset, c.byte_pos, c.bits_left, rbsp);
    return true;
}

checkfree fn h264_cabac_init_ctx_entry(c: H264Cabac&, idx: i64, m: i32, n: i32, qp: i32) {
    guard idx >= 0 && idx < H264_CABAC_NUM_CTX else { return; }
    var pre = ((m * qp) >> 4) + n;
    if pre < 1 { pre = 1; } else if pre > 126 { pre = 126; }
    if pre <= 63 {
        let st = (63 - pre) as! u8;
        c.ctx[idx] = st << 1;
        c.state[idx] = st;
        c.mps[idx] = 0;
    } else {
        let st = (pre - 64) as! u8;
        c.ctx[idx] = (st << 1) | 1;
        c.state[idx] = st;
        c.mps[idx] = 1;
    }
}

checkfree fn h264_cabac_init_contexts(c: H264Cabac&, slice_type: i32, cabac_init_idc: i32, slice_qp_y: i32) {
    var qp = slice_qp_y;
    if qp < 0 { qp = 0; } else if qp > 51 { qp = 51; }

    for i in 276 {
        var m: i32 = 0;
        var n: i32 = 0;
        if slice_type == H264_SLICE_I {
            m = H264_CABAC_I_M[i];
            n = H264_CABAC_I_N[i];
        } else if cabac_init_idc == 1 {
            m = H264_CABAC_PB1_M[i];
            n = H264_CABAC_PB1_N[i];
        } else if cabac_init_idc == 2 {
            m = H264_CABAC_PB2_M[i];
            n = H264_CABAC_PB2_N[i];
        } else {
            m = H264_CABAC_PB0_M[i];
            n = H264_CABAC_PB0_N[i];
        }
        h264_cabac_init_ctx_entry(c, i, m, n, qp);
    }
    for i in 37 {
        var m: i32 = 0;
        var n: i32 = 0;
        if slice_type == H264_SLICE_I {
            m = H264_CABAC_8X8_I_M[i];
            n = H264_CABAC_8X8_I_N[i];
        } else if cabac_init_idc == 1 {
            m = H264_CABAC_8X8_PB1_M[i];
            n = H264_CABAC_8X8_PB1_N[i];
        } else if cabac_init_idc == 2 {
            m = H264_CABAC_8X8_PB2_M[i];
            n = H264_CABAC_8X8_PB2_N[i];
        } else {
            m = H264_CABAC_8X8_PB0_M[i];
            n = H264_CABAC_8X8_PB0_N[i];
        }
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
        c.ctx = c.cached_ctx;
    } else {
        h264_cabac_init_contexts(c, slice_type, cabac_init_idc, qp);
        c.cached_valid = true;
        c.cached_slice_type = slice_type;
        c.cached_init_idc = cabac_init_idc;
        c.cached_qp = qp;
        c.cached_ctx = c.ctx;
    }
    return h264_cabac_reinit_engine(c, rbsp, start_byte);
}

// Decodes one regular binary decision using probability model `ctx_idx`.
checkfree inline fn h264_cabac_dec_bin(c: H264Cabac&, rbsp: const u8[:], ctx_idx: i64) -> i32 {
    return h264_cabac_dec_bin_local(c.ctx[..], c.range, c.offset, c.byte_pos, c.bits_left, c.overread, rbsp, ctx_idx);
}

// Decodes one termination bin (Section 9.3.3.2.4, ctxIdx 276).
checkfree inline fn h264_cabac_dec_term(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    c.range -= 2;
    let r16 = c.range << 16;
    if c.offset >= r16 {
        c.byte_pos -= (c.bits_left >> 3);
        c.bits_left &= 7;
        return 1;
    }
    h264_cabac_renorm_local(c.range, c.offset, c.byte_pos, c.bits_left, c.overread, rbsp);
    return 0;
}

checkfree inline fn h264_cabac_dec_mb_skip(c: H264Cabac&, rbsp: const u8[:], is_b: bool, cond_a: i64, cond_b: i64) -> bool {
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
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    let cbp_luma = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, cbp_ctx);
    var cbp_chroma: i32 = 0;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, ch0_ctx) != 0 {
        cbp_chroma = 1 + h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, ch1_ctx);
    }
    let m0 = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, m0_ctx);
    let m1 = h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, m1_ctx);
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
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

checkfree inline fn h264_cabac_dec_i4_flag(c: H264Cabac&, rbsp: const u8[:]) -> bool {
    return h264_cabac_dec_bin(c, rbsp, 68) != 0;
}

checkfree fn h264_cabac_dec_i4_rem(c: H264Cabac&, rbsp: const u8[:]) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var v: i32 = 0;
    const for <I> in [0, 1, 2] {
        v |= h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 69) << I;
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return v;
}

fn h264_cabac_dec_chroma_mode(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    if h264_cabac_dec_bin(c, rbsp, 64 + cond_a + cond_b) == 0 { return 0; }
    if h264_cabac_dec_bin(c, rbsp, 67) == 0 { return 1; }
    return if h264_cabac_dec_bin(c, rbsp, 67) == 0 { 2 } else { 3 };
}

checkfree inline fn h264_cabac_dec_t8x8(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> bool {
    return h264_cabac_dec_bin(c, rbsp, 399 + cond_a + cond_b) != 0;
}

checkfree inline fn h264_cabac_dec_qp_unary(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) -> i32 {
    var u:   i32 = 1;
    var ctx: i64 = 62;
    while h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, ctx) != 0 {
        u += 1;
        ctx = 63;
        if u > 64 || overread { return 0; }
    }
    let mag = (u + 1) >> 1;
    return if (u & 1) != 0 { mag } else { -mag };
}

checkfree fn h264_cabac_dec_qp_delta(c: H264Cabac&, rbsp: const u8[:], prev_nz: bool) -> i32 {
    let inc0: i64 = if prev_nz { 1 } else { 0 };
    if h264_cabac_dec_bin(c, rbsp, 60 + inc0) == 0 { return 0; }
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    let res = h264_cabac_dec_qp_unary(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp);
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return res;
}

checkfree fn h264_cabac_dec_ref_idx(c: H264Cabac&, rbsp: const u8[:], cond_a: i64, cond_b: i64) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var idx: i32 = 0;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, 54 + cond_a + 2 * cond_b) != 0 {
        idx = 1;
        var ctx: i64 = 58;
        while h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, ctx) != 0 {
            idx += 1;
            ctx = 59;
            if idx >= 32 || overread {
                idx = 0;
                break;
            }
        }
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return idx;
}

checkfree inline fn h264_cabac_dec_egk_suffix_local(
    range:     u32,
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    k:         i32,
) -> i32 {
    var exp = k;
    while h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp) != 0 {
        exp += 1;
        if exp > 24 || overread { return 0; }
    }
    var suf: i32 = 0;
    for _ in exp { suf = (suf << 1) | h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp); }
    let base: i32 = ((1 as! i32) << (exp as! u32)) - ((1 as! i32) << (k as! u32));
    return base + suf;
}

checkfree inline fn h264_cabac_dec_mvd_prefix_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    base:      i64,
) -> i32 {
    var mag: i32 = 1;
    while mag < 9 {
        let off = 3 + (if mag < 4 { mag - 1 } else { 3 });
        if h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, base + off) == 0 {
            break;
        }
        mag += 1;
    }
    return mag;
}

checkfree fn h264_cabac_dec_mvd_comp(c: H264Cabac&, rbsp: const u8[:], comp: i64, abs_sum: i32) -> i32 {
    let base: i64 = if comp == 0 { 40 } else { 47 };
    let inc0: i64 = if abs_sum > 32 { 2 } else if abs_sum > 2 { 1 } else { 0 };
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var res: i32 = 0;
    if h264_cabac_dec_bin_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, base + inc0) != 0 {
        var mag = h264_cabac_dec_mvd_prefix_local(c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, base);
        if mag == 9 {
            mag += h264_cabac_dec_egk_suffix_local(range, offset, byte_pos, bits_left, overread, rbsp, 3);
        }
        res = if h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp) != 0 { -mag } else { mag };
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return res;
}

checkfree inline fn h264_cabac_dec_abs_m1_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    base:      i64,
    cap1:      i32,
    num_eq1:   i32,
    num_gt1:   i32,
) -> i32 {
    let inc0: i32 = if num_gt1 != 0 { 0 } else {
        let t = 1 + num_eq1;
        if t > 4 { 4 } else { t }
    };
    if h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, base + inc0) == 0 {
        return 0;
    }
    let gt_clamped = if num_gt1 > cap1 { cap1 } else { num_gt1 };
    let inc1: i64 = 5 + gt_clamped;
    var mag: i32 = 1;
    while mag < 14 {
        if h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, base + inc1) == 0 {
            break;
        }
        mag += 1;
    }
    if mag == 14 {
        mag += h264_cabac_dec_egk_suffix_local(range, offset, byte_pos, bits_left, overread, rbsp, 0);
    }
    return mag;
}

// Packs `(sig_inc << 8) | last_inc` into one scalar so callers inline without multi-return.
checkfree inline fn h264_cabac_sig_inc(cat: i64, i: i64) -> i64 {
    if cat == 5 {
        guard i >= 0 && i < 63 else { return 0; }
        let sig:  i64 = H264_SIG_8X8_INC[i];
        let last: i64 = H264_LAST_8X8_INC[i];
        return (sig << 8) | last;
    }
    let inc: i64 = if cat == 3 && i > 2 { 2 } else { i };
    return (inc << 8) | inc;
}

checkfree inline fn h264_cabac_dec_sig_pos_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cat:       i64,
    max_coeff: i64,
    sig_base:  i64,
    last_base: i64,
    sig_pos:   u8[:],
) -> i64 {
    let limit = max_coeff - 1;
    guard limit >= 0 && limit < sig_pos.len else { return 0; }
    var n_sig: i64 = 0;
    for i in limit {
        let packed = h264_cabac_sig_inc(cat, i);
        let inc_sig = packed >> 8;
        let inc_last = packed & 0xFF;
        if h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, sig_base + inc_sig) != 0 {
            if n_sig >= 0 && n_sig < sig_pos.len {
                sig_pos[n_sig] = i as! u8;
                n_sig += 1;
            }
            if h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, last_base + inc_last) != 0 {
                return n_sig;
            }
        }
    }
    if n_sig >= 0 && n_sig < sig_pos.len {
        sig_pos[n_sig] = limit as! u8;
        n_sig += 1;
    }
    return n_sig;
}

checkfree inline fn h264_cabac_dec_levels_pos_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u32&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    abs_base:  i64,
    cap1:      i32,
    sig_pos:   const u8[:],
    n_sig:     i64,
    scan:      i16[:],
    start_pos: i64,
) {
    guard n_sig >= 0 && n_sig <= sig_pos.len else { return; }
    var num_eq1: i32 = 0;
    var num_gt1: i32 = 0;
    for k in n_sig {
        let rev = n_sig - 1 - k;
        guard rev >= 0 && rev < sig_pos.len else { return; }
        let i:       i64 = sig_pos[rev];
        let dst_idx: i64 = start_pos + i;
        guard dst_idx >= 0 && dst_idx < scan.len else { return; }
        let abs_m1 = h264_cabac_dec_abs_m1_local(
            ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, abs_base, cap1, num_eq1, num_gt1,
        );
        let sign = h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp);
        let val = abs_m1 + 1;
        let signed_val = if sign != 0 { -val } else { val };
        scan[dst_idx] = iclip(signed_val, -32768, 32767) as! i16;
        if abs_m1 == 0 { num_eq1 += 1; } else { num_gt1 += 1; }
    }
}

// Decodes coded_block_flag for `cat < 5` using cached context index.
checkfree inline fn h264_cabac_dec_cbf(c: H264Cabac&, rbsp: const u8[:], cat: i64, cbf_inc: i64) -> bool {
    guard cat >= 0 && cat < 5 else { return true; }
    let cbf_off: i64 = H264_CBF_CTX_OFF[cat];
    return h264_cabac_dec_bin(c, rbsp, 85 + cbf_off + cbf_inc) != 0;
}

checkfree inline fn h264_cabac_dec_res_cat_i16(
    c:         H264Cabac&,
    rbsp:      const u8[:],
    cat:       i64,
    max_coeff: i64,
    sig_base:  i64,
    last_base: i64,
    abs_base:  i64,
    cap1:      i32,
    sig_pos:   u8[:],
    scan:      i16[:],
    start_pos: i64,
) -> i64 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    let n_sig = h264_cabac_dec_sig_pos_local(
        c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp,
        cat, max_coeff, sig_base, last_base, sig_pos,
    );
    var last_idx: i64 = 0;
    if n_sig > 0 && n_sig <= sig_pos.len {
        last_idx = sig_pos[n_sig - 1];
    }
    h264_cabac_dec_levels_pos_local(
        c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp,
        abs_base, cap1, sig_pos, n_sig, scan, start_pos,
    );
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return last_idx;
}

const H264_RES_SIG_BASE:  i64[6] = [105, 120, 134, 149, 152, 402];
const H264_RES_LAST_BASE: i64[6] = [166, 181, 195, 210, 213, 417];
const H264_RES_ABS_BASE:  i64[6] = [227, 237, 247, 257, 266, 426];

// Decodes CABAC residual coefficients (after CBF=1) directly into `scan[start_pos ..]`
// and returns the last significant coefficient index `0..max_coeff-1`.
checkfree fn h264_cabac_dec_residual_coded_i16(
    c:         H264Cabac&,
    rbsp:      const u8[:],
    cat:       i64,
    max_coeff: i64,
    scan:      i16[:],
    start_pos: i64,
) -> i64 {
    guard cat >= 0 && cat <= 5 && max_coeff > 0 && max_coeff <= 64 else { return -1; }
    guard start_pos >= 0 && start_pos + max_coeff <= scan.len else { return -1; }
    if cat == 5 {
        var sig_pos64: u8[64] = [0; 64];
        return h264_cabac_dec_res_cat_i16(c, rbsp, 5, 64, 402, 417, 426, 4, sig_pos64[..], scan, start_pos);
    }
    guard max_coeff <= 16 else { return -1; }
    var sig_pos16: u8[16] = [0; 16];
    let sig_b:  i64 = H264_RES_SIG_BASE[cat];
    let last_b: i64 = H264_RES_LAST_BASE[cat];
    let abs_b:  i64 = H264_RES_ABS_BASE[cat];
    let cap1:   i32 = if cat == 3 { 3 } else { 4 };
    return h264_cabac_dec_res_cat_i16(c, rbsp, cat, max_coeff, sig_b, last_b, abs_b, cap1, sig_pos16[..], scan, start_pos);
}
