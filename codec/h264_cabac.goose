// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 9.3 Context-Adaptive Binary Arithmetic Coding (CABAC)
// arithmetic decoding engine, context initialization, and syntax element decoders.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

// Packed CABAC lookup table indexed by `(state << 1) | mps` (0..127).
// Bytes 0..3 = rangeLPS[q=0..3], byte 4 = MPS next (state<<1)|mps, byte 5 = LPS next (state<<1)|mps.
const H264_CABAC_STATE64: u64[128] = [
    0x0102F0D0B080, 0x0003F0D0B080, 0x0004E3C5A780, 0x0105E3C5A780,
    0x0206D8BB9E80, 0x0307D8BB9E80, 0x0408CDB2967B, 0x0509CDB2967B,
    0x040AC3A98E74, 0x050BC3A98E74, 0x080CB9A0876F, 0x090DB9A0876F,
    0x080EAF988069, 0x090FAF988069, 0x0A10A6907A64, 0x0B11A6907A64,
    0x0C129E89745F, 0x0D139E89745F, 0x0E1496826E5A, 0x0F1596826E5A,
    0x10168E7B6855, 0x11178E7B6855, 0x121887756351, 0x131987756351,
    0x121A806F5E4D, 0x131B806F5E4D, 0x161C7A695949, 0x171D7A695949,
    0x161E74645545, 0x171F74645545, 0x18206E5F5042, 0x19216E5F5042,
    0x1A22685A4C3E, 0x1B23685A4C3E, 0x1A246356483B, 0x1B256356483B,
    0x1E265E514538, 0x1F275E514538, 0x1E28594D4135, 0x1F29594D4135,
    0x202A55493E33, 0x212B55493E33, 0x202C50453B30, 0x212D50453B30,
    0x242E4C42382E, 0x252F4C42382E, 0x2430483F352B, 0x2531483F352B,
    0x2632453B3229, 0x2733453B3229, 0x263441383027, 0x273541383027,
    0x2A363E362D25, 0x2B373E362D25, 0x2A383B332B23, 0x2B393B332B23,
    0x2C3A38302921, 0x2D3B38302921, 0x2C3C352E2720, 0x2D3D352E2720,
    0x2E3E322B251E, 0x2F3F322B251E, 0x30403029231D, 0x31413029231D,
    0x30422D27211B, 0x31432D27211B, 0x32442B251F1A, 0x33452B251F1A,
    0x344629231E18, 0x354729231E18, 0x344827211C17, 0x354927211C17,
    0x364A25201B16, 0x374B25201B16, 0x364C231E1A15, 0x374D231E1A15,
    0x384E211D1814, 0x394F211D1814, 0x3A501F1B1713, 0x3B511F1B1713,
    0x3A521E1A1612, 0x3B531E1A1612, 0x3C541C191511, 0x3D551C191511,
    0x3C561B171410, 0x3D571B171410, 0x3C581916130F, 0x3D591916130F,
    0x3E5A1815120E, 0x3F5B1815120E, 0x405C1714110E, 0x415D1714110E,
    0x405E1613100D, 0x415F1613100D, 0x426015120F0C, 0x436115120F0C,
    0x426214110E0C, 0x436314110E0C, 0x426413100E0B, 0x436513100E0B,
    0x4466120F0D0B, 0x4567120F0D0B, 0x4468110F0C0A, 0x4569110F0C0A,
    0x466A100E0C0A, 0x476B100E0C0A, 0x466C0F0D0B09, 0x476D0F0D0B09,
    0x466E0E0C0B09, 0x476F0E0C0B09, 0x48700E0C0A08, 0x49710E0C0A08,
    0x48720D0B0908, 0x49730D0B0908, 0x48740C0B0907, 0x49750C0B0907,
    0x4A760C0A0907, 0x4B770C0A0907, 0x4A780B0A0807, 0x4B790B0A0807,
    0x4A7A0B090806, 0x4B7B0B090806, 0x4C7C0A090706, 0x4D7D0A090706,
    0x4C7C09080706, 0x4D7D09080706, 0x7E7E02020202, 0x7F7F02020202,
];

struct H264Cabac {
    range:             u32     = 510,
    offset:            u64     = 0,
    byte_pos:          i64     = 0,
    cur_byte:          u32     = 0,
    bits_left:         i32     = 0,
    overread:          bool    = false,
    ctx:               u8[436] = [0; 436],
    sig_pos64:         u8[64]  = [0; 64],
    cached_valid:      bool    = false,
    cached_slice_type: i32     = 0,
    cached_init_idc:   i32     = 0,
    cached_qp:         i32     = 0,
    cached_ctx:        u8[436] = [0; 436],
    // Cold mirror arrays updated only on slice init for unit-test inspection.
    state: u8[436] = [0; 436],
    mps:   u8[436] = [0; 436],
}

checkfree fn h264_cabac_refill_local(
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    rbsp:      const u8[:],
) {
    let bp = byte_pos;
    let bp_end = bp + 4;
    let bl = bits_left;
    if bl >= 0 && bl <= 16 && bp >= 0 && bp <= bp_end && bp_end <= rbsp.len {
        let tail = rbsp[bp..bp_end];
        guard tail.len >= 4 else { return; }
        let b0: u64 = tail[0];
        let b1: u64 = tail[1];
        let b2: u64 = tail[2];
        let b3: u64 = tail[3];
        let w:  u64 = (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
        offset |= w << ((16 - bl) as! u32);
        byte_pos = bp_end;
        bits_left = bl + 32;
        return;
    }
    var cur_bp = bp;
    var cur_bl = bl;
    var off = offset;
    for _ in 4 {
        if cur_bl < 0 || cur_bl > 40 || cur_bp < 0 || cur_bp >= rbsp.len { break; }
        let shift = (40 - cur_bl) as! u32;
        off |= (rbsp[cur_bp] as! u64) << shift;
        cur_bp += 1;
        cur_bl += 8;
    }
    offset = off;
    byte_pos = cur_bp;
    bits_left = cur_bl;
}

checkfree inline fn h264_cabac_renorm_local(
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) {
    if range < 256 {
        let shift = (clz(range) - 55) as! i32;
        range <<= (shift as! u32);
        offset <<= (shift as! u32);
        bits_left -= shift;
        if bits_left < 8 {
            if bits_left < 0 {
                bits_left = 0;
                overread = true;
                return;
            }
            h264_cabac_refill_local(offset, byte_pos, bits_left, rbsp);
        }
    }
}

checkfree inline fn h264_cabac_dec_bin_raw(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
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
    let packed:    i64 = ctx_arr[ctx_idx] & 127;
    let entry:     u64 = H264_CABAC_STATE64[packed];
    let q_sh:      u32 = (range >> 3) & 24;
    let range_lps: u32 = ((entry >> q_sh) & 0xFF) as! u32;
    let r_mps:     u32 = range - range_lps;
    let r48:       u64 = (r_mps as! u64) << 48;
    let is_lps:    u64 = if offset >= r48 { 1 } else { 0 };
    let mask64:    u64 = 0 - is_lps;
    let is_lps32:  u32 = is_lps as! u32;
    let mask32:    u32 = 0 - is_lps32;
    offset -= r48 & mask64;
    range = r_mps ^ ((r_mps ^ range_lps) & mask32);
    ctx_arr[ctx_idx] = (entry >> (32 + is_lps32 * 8)) as! u8;
    h264_cabac_renorm_local(range, offset, byte_pos, bits_left, overread, rbsp);
    return ((packed as! i32) & 1) ^ (is_lps as! i32);
}

checkfree inline fn h264_cabac_dec_bin_fast(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    ctx_idx:   i64,
) -> i32 {
    guard ctx_arr.len >= 436 && ctx_idx >= 0 && ctx_idx < 436 else {
        overread = true;
        return 0;
    }
    return h264_cabac_dec_bin_raw(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, ctx_idx);
}

checkfree inline fn h264_cabac_dec_bin_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    ctx_idx:   i64,
) -> i32 {
    return h264_cabac_dec_bin_fast(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, ctx_idx);
}

checkfree inline fn h264_cabac_dec_bypass_local(
    range:     u32,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
) -> i32 {
    bits_left -= 1;
    var off = offset << 1;
    let r48:    u64 = (range as! u64) << 48;
    let res:    u64 = if off >= r48 { 1 } else { 0 };
    let mask64: u64 = 0 - res;
    off -= r48 & mask64;
    offset = off;
    if bits_left < 8 {
        if bits_left < 0 {
            bits_left = 0;
            overread = true;
        } else {
            h264_cabac_refill_local(offset, byte_pos, bits_left, rbsp);
        }
    }
    return res as! i32;
}

fn h264_cabac_reinit_engine(c: H264Cabac&, rbsp: const u8[:], start_byte: i64) -> bool {
    c.byte_pos = start_byte;
    c.cur_byte = 0;
    c.bits_left = 0;
    c.overread = false;
    c.range = 510;
    c.offset = 0;
    let end_b = start_byte + 2;
    guard start_byte >= 0 && start_byte <= end_b && end_b <= rbsp.len else {
        c.overread = true;
        return false;
    }
    let head = rbsp[start_byte..end_b];
    guard head.len >= 2 else {
        c.overread = true;
        return false;
    }
    let b0 = head[0] as! u64;
    let b1 = head[1] as! u64;
    c.offset = (b0 << 49) | (b1 << 41);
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
    let r48 = (c.range as! u64) << 48;
    if c.offset >= r48 {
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
    offset:    u64&,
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
    offset:    u64&,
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
    offset:    u64&,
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

checkfree inline fn h264_cabac_dec_mvd_comp_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    comp:      i64,
    abs_sum:   i32,
) -> i32 {
    let base: i64 = if comp == 0 { 40 } else { 47 };
    let inc0: i64 = if abs_sum > 32 { 2 } else if abs_sum > 2 { 1 } else { 0 };
    if h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, base + inc0) == 0 {
        return 0;
    }
    var mag = h264_cabac_dec_mvd_prefix_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, base);
    if mag == 9 {
        mag += h264_cabac_dec_egk_suffix_local(range, offset, byte_pos, bits_left, overread, rbsp, 3);
    }
    return if h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp) != 0 { -mag } else { mag };
}

checkfree fn h264_cabac_dec_mvd_comp(c: H264Cabac&, rbsp: const u8[:], comp: i64, abs_sum: i32) -> i32 {
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    let res = h264_cabac_dec_mvd_comp_local(
        c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp, comp, abs_sum,
    );
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return res;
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
    offset:    u64&,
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

checkfree fn h264_cabac_dec_signed_gt1_egk(
    range:     u32,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    num_gt1:   i32&,
) -> i64 {
    let mag = 14 + h264_cabac_dec_egk_suffix_local(range, offset, byte_pos, bits_left, overread, rbsp, 0);
    let sign = h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp);
    num_gt1 += 1;
    let val = mag + 1;
    return clamp(if sign != 0 { -val } else { val }, -32768, 32767);
}

checkfree inline fn h264_cabac_dec_signed_gt1_raw(
    abs_ctx:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cap1:      i32,
    num_gt1:   i32&,
) -> i64 {
    guard abs_ctx.len >= 10 else {
        overread = true;
        return 0;
    }
    let gt_clamped: i64 = if num_gt1 > cap1 { cap1 } else { num_gt1 };
    let inc1:       i64 = 5 + gt_clamped;
    var mag: i32 = 1;
    while mag < 14 {
        if h264_cabac_dec_bin_raw(abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc1) == 0 {
            break;
        }
        mag += 1;
    }
    if mag == 14 {
        return h264_cabac_dec_signed_gt1_egk(range, offset, byte_pos, bits_left, overread, rbsp, num_gt1);
    }
    let sign = h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp);
    num_gt1 += 1;
    let val = mag + 1;
    return if sign != 0 { -val } else { val };
}

checkfree inline fn h264_cabac_dec_signed_level_raw(
    abs_ctx:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cap1:      i32,
    num_eq1:   i32&,
    num_gt1:   i32&,
) -> i64 {
    guard abs_ctx.len >= 10 else {
        overread = true;
        return 0;
    }
    let inc0: i64 = if num_gt1 != 0 { 0 } else {
        let t: i64 = 1 + (num_eq1 as! i64);
        if t > 4 { 4 } else { t }
    };
    if h264_cabac_dec_bin_raw(abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc0) == 0 {
        let sign = h264_cabac_dec_bypass_local(range, offset, byte_pos, bits_left, overread, rbsp);
        num_eq1 += 1;
        return if sign != 0 { -1 } else { 1 };
    }
    return h264_cabac_dec_signed_gt1_raw(abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, cap1, num_gt1);
}

checkfree inline fn h264_cabac_dec_levels_pos_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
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
    guard ctx_arr.len >= 436 && abs_base >= 227 && abs_base <= 426 && n_sig >= 0 && n_sig <= sig_pos.len else {
        return;
    }
    let abs_ctx = ctx_arr[abs_base..(abs_base + 10)];
    guard abs_ctx.len >= 10 else { return; }
    var num_eq1: i32 = 0;
    var num_gt1: i32 = 0;
    for k in n_sig {
        let rev = n_sig - 1 - k;
        guard rev >= 0 && rev < sig_pos.len else { return; }
        let i:       i64 = sig_pos[rev];
        let dst_idx: i64 = start_pos + i;
        guard dst_idx >= 0 && dst_idx < scan.len else { return; }
        let signed_val = h264_cabac_dec_signed_level_raw(
            abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, cap1, num_eq1, num_gt1,
        );
        scan[dst_idx] = signed_val as! i16;
    }
}

// Decodes coded_block_flag for `cat < 5` using cached local state.
checkfree inline fn h264_cabac_dec_cbf_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    cat:       i64,
    cbf_inc:   i64,
) -> bool {
    guard cat >= 0 && cat < 5 else { return true; }
    let cbf_off: i64 = H264_CBF_CTX_OFF[cat];
    return h264_cabac_dec_bin_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, 85 + cbf_off + cbf_inc) != 0;
}

// Decodes coded_block_flag for `cat < 5` using cached context index.
checkfree inline fn h264_cabac_dec_cbf(c: H264Cabac&, rbsp: const u8[:], cat: i64, cbf_inc: i64) -> bool {
    guard cat >= 0 && cat < 5 else { return true; }
    let cbf_off: i64 = H264_CBF_CTX_OFF[cat];
    return h264_cabac_dec_bin(c, rbsp, 85 + cbf_off + cbf_inc) != 0;
}

checkfree inline fn h264_cabac_dec_res_cat_i16_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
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
    let n_sig = h264_cabac_dec_sig_pos_local(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp,
        cat, max_coeff, sig_base, last_base, sig_pos,
    );
    var last_idx: i64 = 0;
    if n_sig > 0 && n_sig <= sig_pos.len {
        last_idx = sig_pos[n_sig - 1];
    }
    h264_cabac_dec_levels_pos_local(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp,
        abs_base, cap1, sig_pos, n_sig, scan, start_pos,
    );
    return last_idx;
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
    let last_idx = h264_cabac_dec_res_cat_i16_local(
        c.ctx[..], range, offset, byte_pos, bits_left, overread, rbsp,
        cat, max_coeff, sig_base, last_base, abs_base, cap1, sig_pos, scan, start_pos,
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
        return h264_cabac_dec_res_cat_i16(c, rbsp, 5, 64, 402, 417, 426, 4, c.sig_pos64[..], scan, start_pos);
    }
    guard max_coeff <= 16 else { return -1; }
    var sig_pos16: u8[16] = [0; 16];
    let sig_b:  i64 = H264_RES_SIG_BASE[cat];
    let last_b: i64 = H264_RES_LAST_BASE[cat];
    let abs_b:  i64 = H264_RES_ABS_BASE[cat];
    let cap1:   i32 = if cat == 3 { 3 } else { 4 };
    return h264_cabac_dec_res_cat_i16(c, rbsp, cat, max_coeff, sig_b, last_b, abs_b, cap1, sig_pos16[..], scan, start_pos);
}

checkfree inline fn h264_cabac_dec_sig_pack_4x4(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    limit:     i64,
    sig_base:  i64,
    last_base: i64,
    sig_pack:  u64&,
) -> i64 {
    guard ctx_arr.len >= 436 && limit >= 0 && limit <= 15 else { return 0; }
    guard sig_base >= 105 && sig_base <= 152 && last_base == sig_base + 61 else { return 0; }
    let sl_end = sig_base + 61 + limit;
    guard sl_end <= 436 else { return 0; }
    let sl_ctx = ctx_arr[sig_base..sl_end];
    guard sl_ctx.len >= 61 + limit else { return 0; }
    var pack = 0 as! u64;
    var n_sig: i64 = 0;
    for i in limit {
        if h264_cabac_dec_bin_raw(sl_ctx, range, offset, byte_pos, bits_left, overread, rbsp, i) != 0 {
            pack = (pack << 4) | (i as! u64);
            n_sig += 1;
            if h264_cabac_dec_bin_raw(sl_ctx, range, offset, byte_pos, bits_left, overread, rbsp, i + 61) != 0 {
                sig_pack = pack;
                return n_sig;
            }
        }
    }
    sig_pack = (pack << 4) | (limit as! u64);
    return n_sig + 1;
}

checkfree inline fn h264_cabac_dec_dequant_levels_4x4_pack(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    abs_base:  i64,
    sig_pack:  u64,
    n_sig:     i64,
    sp:        i64,
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    scaled:    i32[:],
) {
    guard ctx_arr.len >= 436 && abs_base >= 227 && abs_base <= 266 else { return; }
    guard sp >= 0 && sp <= 1 && dq_pack.len >= 16 && scaled.len >= 16 else { return; }
    let abs_ctx = ctx_arr[abs_base..(abs_base + 10)];
    guard abs_ctx.len >= 10 else { return; }
    var pack = sig_pack;
    var num_eq1: i32 = 0;
    var num_gt1: i32 = 0;
    for _k in n_sig {
        let idx: i64 = (pack & 0xF) as! i64;
        pack >>= 4;
        let signed_val = h264_cabac_dec_signed_level_raw(
            abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, 4, num_eq1, num_gt1,
        );
        let sk = sp + idx;
        if sk >= 0 && sk < 16 {
            let p:    i64 = dq_pack[sk];
            let rpos: i64 = p & 15;
            let mul:  i64 = p >> 4;
            let prod: i64 = signed_val * mul;
            let q:    i64 = if shift_sub == 0 { prod } else { (prod + round_add) >> (shift_sub as! u32) };
            scaled[rpos] = q as! i32;
        }
    }
}

checkfree inline fn h264_cabac_dec_sig_pos_8x8(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    sig_pos:   u8[:],
) -> i64 {
    guard ctx_arr.len >= 436 && sig_pos.len >= 64 else { return 0; }
    let sig_ctx = ctx_arr[402..417];
    let last_ctx = ctx_arr[417..432];
    guard sig_ctx.len >= 15 && last_ctx.len >= 15 else { return 0; }
    var n_sig: i64 = 0;
    for i in 63 {
        let inc_sig:  i64 = H264_SIG_8X8_INC[i];
        let inc_last: i64 = H264_LAST_8X8_INC[i];
        if h264_cabac_dec_bin_raw(sig_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc_sig) != 0 {
            if n_sig < 64 {
                sig_pos[n_sig] = i as! u8;
                n_sig += 1;
            }
            if h264_cabac_dec_bin_raw(last_ctx, range, offset, byte_pos, bits_left, overread, rbsp, inc_last) != 0 {
                return n_sig;
            }
        }
    }
    if n_sig < 64 {
        sig_pos[n_sig] = 63;
        n_sig += 1;
    }
    return n_sig;
}

checkfree inline fn h264_cabac_dec_dequant_levels_8x8(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    sig_pos:   const u8[:],
    n_sig:     i64,
    rem_base:  i64,
    qp_per:    i32,
    ws_arr:    const u8[:],
    scaled:    i32[:],
) {
    guard ctx_arr.len >= 436 && n_sig >= 0 && n_sig <= sig_pos.len else { return; }
    guard rem_base >= 0 && rem_base <= 30 && ws_arr.len >= 64 && scaled.len >= 64 else { return; }
    let abs_ctx = ctx_arr[426..436];
    guard abs_ctx.len >= 10 else { return; }
    var num_eq1: i32 = 0;
    var num_gt1: i32 = 0;
    for k in n_sig {
        let rev = n_sig - 1 - k;
        guard rev >= 0 && rev < sig_pos.len else { return; }
        let idx: i64 = sig_pos[rev];
        let signed_val = h264_cabac_dec_signed_level_raw(
            abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, 4, num_eq1, num_gt1,
        );
        h264_cabac_dequant_8x8_coeff(signed_val, idx, rem_base, qp_per, ws_arr, scaled);
    }
}

// Local-state CABAC residual decoding + sparse inverse quantization for 8x8 luma blocks (`cat == 5`).
checkfree inline fn h264_cabac_dec_dequant_8x8_local(
    ctx_arr:   u8[:],
    sig_pos64: u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    rem_base:  i64,
    qp_per:    i32,
    ws_arr:    const u8[:],
    scaled:    i32[:],
) {
    let n_sig = h264_cabac_dec_sig_pos_8x8(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, sig_pos64,
    );
    h264_cabac_dec_dequant_levels_8x8(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, sig_pos64, n_sig,
        rem_base, qp_per, ws_arr, scaled,
    );
}

// Fused CABAC residual decoding + sparse inverse quantization for 8x8 luma blocks (`cat == 5`).
checkfree fn h264_cabac_dec_dequant_8x8(
    c:      H264Cabac&,
    rbsp:   const u8[:],
    qp:     i32,
    ws_raw: const u8[:],
    scaled: i32[:],
) -> bool {
    guard qp >= 0 && qp <= 51 && scaled.len >= 64 else { return false; }
    let ws_arr = h264_cabac_ws_8x8(ws_raw);
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    h264_cabac_dec_dequant_8x8_local(
        c.ctx[..], c.sig_pos64[..], range, offset, byte_pos, bits_left, overread, rbsp,
        (qp % 6) * 6, qp / 6, ws_arr, scaled,
    );
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return !overread;
}
