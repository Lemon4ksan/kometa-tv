// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 OBU bitreader and 15-bit multisymbol arithmetic (MSAC) entropy decoder.
namespace kometa_video;

const AV1_EC_PROB_SHIFT: u32 = 6;
const AV1_EC_MIN_PROB:   u32 = 4;

// MSB-first AV1 bitstream reader for OBU framing, sequence headers, and frame headers.
struct Av1BitReader {
    bit_pos:  i64  = 0,
    overread: bool = false,
}

fn av1_br_init(br: Av1BitReader&) {
    br.bit_pos = 0;
    br.overread = false;
}

fn av1_br_bits_left(br: const Av1BitReader&, src: const u8[:]) -> i64 {
    let rem = src.len * 8 - br.bit_pos;
    return if rem > 0 { rem } else { 0 };
}

fn av1_br_byte_align(br: Av1BitReader&, src: const u8[:]) -> bool {
    let rem = br.bit_pos & 7;
    if rem == 0 { return true; }
    let n_pad = 8 - rem;
    for _ in n_pad {
        if av1_br_read_bit(br, src) != 0 { return false; }
    }
    return true;
}

checkfree inline fn av1_br_read_bit(br: Av1BitReader&, src: const u8[:]) -> u32 {
    let byte_idx = br.bit_pos >> 3;
    if byte_idx < 0 || byte_idx >= src.len {
        br.overread = true;
        return 0;
    }
    let shift: u32 = 7 - ((br.bit_pos & 7) as! u32);
    br.bit_pos += 1;
    return ((src[byte_idx] as! u32) >> shift) & 1;
}

checkfree inline fn av1_br_read_bits_u32(br: Av1BitReader&, src: const u8[:], n: i64) -> u32 {
    var acc: u32 = 0;
    for _ in n {
        acc = (acc << 1) | av1_br_read_bit(br, src);
    }
    return acc;
}

checkfree inline fn av1_br_read_bits(br: Av1BitReader&, src: const u8[:], n: i64) -> u64 {
    if n <= 32 {
        return av1_br_read_bits_u32(br, src, n);
    }
    let hi = av1_br_read_bits_u32(br, src, n - 32) as! u64;
    let lo = av1_br_read_bits_u32(br, src, 32) as! u64;
    return (hi << 32) | lo;
}

fn av1_br_read_su(br: Av1BitReader&, src: const u8[:], n: i64) -> i64 {
    let v = av1_br_read_bits(br, src, n) as! i64;
    if n <= 0 { return 0; }
    let sign_mask: i64 = 1 << ((n - 1) as! u64);
    if (v & sign_mask) != 0 { return v - 2 * sign_mask; }
    return v;
}

fn av1_br_read_uvlc(br: Av1BitReader&, src: const u8[:]) -> u64 {
    var leading_zeros: i64 = 0;
    while !br.overread && av1_br_read_bit(br, src) == 0 {
        leading_zeros += 1;
        if leading_zeros >= 32 {
            return 0xFFFFFFFF;
        }
    }
    if leading_zeros == 0 { return 0; }
    let val = av1_br_read_bits(br, src, leading_zeros);
    return val + ((1 as! u64) << (leading_zeros as! u64)) - 1;
}

fn av1_br_read_ns(br: Av1BitReader&, src: const u8[:], n: u64) -> u64 {
    if n <= 1 { return 0; }
    let w = floor_log2_u64(n) + 1;
    let m = ((1 as! u64) << (w as! u64)) - n;
    let v = av1_br_read_bits(br, src, w - 1);
    if v < m { return v; }
    let extra = av1_br_read_bit(br, src) as! u64;
    return (v << 1) - m + extra;
}

fn av1_br_read_ns_i64(br: Av1BitReader&, src: const u8[:], n: i64) -> i64 {
    if n <= 1 { return 0; }
    let w = floor_log2_u64(n as! u64) + 1;
    let m = (1 << w) - n;
    let v = av1_br_read_bits_u32(br, src, w - 1) as! i64;
    if v < m { return v; }
    let extra = av1_br_read_bit(br, src) as! i64;
    return (v << 1) - m + extra;
}

fn av1_br_read_le(br: Av1BitReader&, src: const u8[:], n_bytes: i64) -> u64 {
    var lo: u32 = 0;
    var hi: u32 = 0;
    for i in n_bytes {
        let b = av1_br_read_bits_u32(br, src, 8);
        if i < 4 {
            lo |= b << ((i * 8) as! u32);
        } else if i < 8 {
            hi |= b << (((i - 4) * 8) as! u32);
        }
    }
    return ((hi as! u64) << 32) | lo;
}

fn av1_leb128_step(i: i64, b: u32, value: u32&, overflow: bool&) {
    if i < 4 {
        value |= (b & 0x7f) << ((i * 7) as! u32);
    } else if i == 4 {
        value |= (b & 0x0f) << 28;
        if (b & 0x70) != 0 { overflow = true; }
    } else if (b & 0x7f) != 0 {
        overflow = true;
    }
}

fn av1_read_leb128(src: const u8[:], pos: i64&) -> u64, bool {
    var value:    u32  = 0;
    var overflow: bool = false;
    for i in 8 {
        if pos < 0 || pos >= src.len { return 0, false; }
        let b = src[pos] as! u32;
        pos += 1;
        av1_leb128_step(i, b, value, overflow);
        if (b & 0x80) == 0 {
            if overflow { return 0, false; }
            return value, true;
        }
    }
    return 0, false;
}

fn av1_br_trailing_bits(br: Av1BitReader&, src: const u8[:], nb_bits: i64) -> bool {
    guard nb_bits >= 1 && av1_br_bits_left(br, src) >= nb_bits else { return false; }
    if av1_br_read_bit(br, src) == 0 { return false; }
    for _ in nb_bits - 1 {
        if av1_br_read_bit(br, src) != 0 { return false; }
    }
    return !br.overread;
}

fn av1_subexp_recenter_u(ref: u64, n: u64, v: u64) -> u64 {
    if ref * 2 <= n { return av1_inv_recenter(ref as! i32, v as! i32) as! u64; }
    return n - (av1_inv_recenter((n - ref) as! i32, v as! i32) as! u64);
}

fn av1_br_read_subexp_u(br: Av1BitReader&, src: const u8[:], ref: u64, n: u64) -> u64 {
    guard n <= 0x3FFFFFFF_FFFFFFFF else { return 0; }
    let n_i = n as! i64;
    var v:    i64 = 0;
    var step: i64 = 8;
    var b:    i64 = 3;
    while !br.overread {
        let thr = step * 3;
        if n_i < v + thr {
            v += av1_br_read_ns_i64(br, src, n_i - v + 1);
            break;
        }
        if av1_br_read_bit(br, src) == 0 {
            v += av1_br_read_bits_u32(br, src, b);
            break;
        }
        let prev_v = v;
        v += step;
        if prev_v > 0 {
            step <<= 1;
            b += 1;
        }
    }
    return av1_subexp_recenter_u(ref, n, v as! u64);
}

fn av1_br_read_subexp(br: Av1BitReader&, src: const u8[:], ref: i64, n_bits: i64) -> i32 {
    let offset: u64 = (1 as! u64) << (n_bits as! u64);
    let r = (ref + (offset as! i64)) as! u64;
    let res = av1_br_read_subexp_u(br, src, r, offset << 1);
    return ((res as! i64) - (offset as! i64)) as! i32;
}

// 15-bit Q15 range decoder matching the AV1 MSAC specification.
struct Av1MsacDecoder {
    pos:              i64  = 0,
    dif:              u64  = 0,
    rng:              u32  = 0x8000,
    cnt:              i32  = -15,
    allow_update_cdf: bool = true,
}

checkfree fn av1_msac_refill_tail(dif_io: u64&, cnt_io: i32&, pos_io: i64&, src: const u8[:]) {
    var c: i32 = 40 - cnt_io;
    var dif = dif_io;
    var pos = pos_io;
    let src_len = src.len;
    if c >= 24 && c < 64 && pos >= 0 && pos <= src_len {
        let chunk = src[pos..];
        if chunk.len >= 4 {
            let w: u64 = ((chunk[0] as! u64) << 24) |
                         ((chunk[1] as! u64) << 16) |
                         ((chunk[2] as! u64) << 8) |
                         chunk[3];
            dif |= (w ^ 0xffffffff) << ((c - 24) as! u64);
            pos += 4;
            c -= 32;
        }
    }
    while c >= 0 {
        if pos < 0 || pos >= src_len {
            let fill_bits = c + 8;
            if fill_bits >= 64 {
                dif = 0xFFFFFFFFFFFFFFFF;
            } else if fill_bits > 0 {
                dif |= ((1 as! u64) << (fill_bits as! u64)) - 1;
            }
            break;
        }
        let b = (src[pos] ^ 0xff) as! u64;
        pos += 1;
        if c < 64 { dif |= b << (c as! u64); }
        c -= 8;
    }
    pos_io = pos;
    dif_io = dif;
    cnt_io = 40 - c;
}

checkfree fn av1_msac_refill_val(dif_in: u64, cnt_in: i32, pos_in: i64, src: const u8[:]) -> u64, i32, i64 {
    let c: i32 = 40 - cnt_in;
    var dif = dif_in;
    var cnt = cnt_in;
    var pos = pos_in;
    if c >= 0 && c < 56 && pos >= 0 && pos <= src.len {
        let s = src[pos..];
        if s.len >= 8 {
            let w8: u64 = ((s[0] as! u64) << 56) | ((s[1] as! u64) << 48) |
                          ((s[2] as! u64) << 40) | ((s[3] as! u64) << 32) |
                          ((s[4] as! u64) << 24) | ((s[5] as! u64) << 16) |
                          ((s[6] as! u64) << 8) | s[7];
            let rem: u64 = (c & 7) as! u64;
            dif |= ((w8 ^ 0xffffffffffffffff) >> ((56 - c) as! u64)) & (0xffffffffffffffff << rem);
            return dif, 48 - (c & 7), pos + (c >> 3) + 1;
        }
    }
    av1_msac_refill_tail(dif, cnt, pos, src);
    return dif, cnt, pos;
}

checkfree fn av1_msac_refill_reg(dif_io: u64&, cnt_io: i32&, pos_io: i64&, src: const u8[:]) {
    let c: i32 = 40 - cnt_io;
    let pos = pos_io;
    if c >= 0 && c < 56 && pos >= 0 && pos <= src.len {
        let s = src[pos..];
        if s.len >= 8 {
            let w8: u64 = ((s[0] as! u64) << 56) | ((s[1] as! u64) << 48) |
                          ((s[2] as! u64) << 40) | ((s[3] as! u64) << 32) |
                          ((s[4] as! u64) << 24) | ((s[5] as! u64) << 16) |
                          ((s[6] as! u64) << 8) | s[7];
            let rem: u64 = (c & 7) as! u64;
            dif_io |= ((w8 ^ 0xffffffffffffffff) >> ((56 - c) as! u64)) & (0xffffffffffffffff << rem);
            cnt_io = 48 - (c & 7);
            pos_io = pos + (c >> 3) + 1;
            return;
        }
    }
    av1_msac_refill_tail(dif_io, cnt_io, pos_io, src);
}

checkfree fn av1_msac_refill(d: Av1MsacDecoder&, src: const u8[:]) {
    av1_msac_refill_tail(d.dif, d.cnt, d.pos, src);
}

checkfree fn av1_msac_init(d: Av1MsacDecoder&, src: const u8[:], disable_cdf_update: bool) {
    d.pos = 0;
    d.dif = 0;
    d.rng = 0x8000;
    d.cnt = -15;
    d.allow_update_cdf = !disable_cdf_update;
    av1_msac_refill(d, src);
}

checkfree inline fn av1_msac_norm(d: Av1MsacDecoder&, src: const u8[:], dif: u64, rng: u32) {
    if rng >= 32768 {
        d.dif = dif;
        d.rng = rng;
        return;
    }
    if rng == 0 {
        d.rng = 0x8000;
        return;
    }
    let shift = (clz(rng) - 48) as! i32;
    let old_cnt = d.cnt;
    d.dif = dif << (shift as! u64);
    d.rng = rng << (shift as! u32);
    d.cnt = old_cnt - shift;
    // Match unsigned `(unsigned)old_cnt < (unsigned)shift` to skip refills at EOF.
    if old_cnt >= 0 && old_cnt < shift {
        av1_msac_refill_reg(d.dif, d.cnt, d.pos, src);
    }
}

checkfree inline fn av1_msac_decode_bool_equi(d: Av1MsacDecoder&, src: const u8[:]) -> i32 {
    let r = d.rng;
    let cur_dif = d.dif;
    let v = ((r >> 8) << 7) + AV1_EC_MIN_PROB;
    let vw = (v as! u64) << 48;
    let is_hi = cur_dif >= vw;
    let ndif = if is_hi { cur_dif - vw } else { cur_dif };
    let nrng = if is_hi { r - v } else { v };
    if nrng >= 32768 {
        d.dif = ndif;
        d.rng = nrng;
        return if is_hi { 0 } else { 1 };
    }
    let shift: i32 = if nrng >= 16384 { 1 } else { 2 };
    let old_cnt = d.cnt;
    d.dif = ndif << (shift as! u64);
    d.rng = nrng << (shift as! u32);
    d.cnt = old_cnt - shift;
    if old_cnt >= 0 && old_cnt < shift {
        av1_msac_refill_reg(d.dif, d.cnt, d.pos, src);
    }
    return if is_hi { 0 } else { 1 };
}

checkfree inline fn av1_msac_decode_bool(d: Av1MsacDecoder&, src: const u8[:], f: u32) -> i32 {
    let r = d.rng;
    let cur_dif = d.dif;
    let v = (((r >> 8) * (f >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + AV1_EC_MIN_PROB;
    let vw = (v as! u64) << 48;
    let is_hi = cur_dif >= vw;
    let ndif = if is_hi { cur_dif - vw } else { cur_dif };
    let nrng = if is_hi { r - v } else { v };
    if nrng >= 32768 {
        d.dif = ndif;
        d.rng = nrng;
    } else {
        av1_msac_norm(d, src, ndif, nrng);
    }
    return if is_hi { 0 } else { 1 };
}

checkfree inline fn av1_msac_decode_bools(d: Av1MsacDecoder&, src: const u8[:], n: i64) -> i32 {
    var v: i32 = 0;
    for _ in n {
        v = (v << 1) | av1_msac_decode_bool_equi(d, src);
    }
    return v;
}

checkfree fn av1_msac_decode_uniform(d: Av1MsacDecoder&, src: const u8[:], n: i32) -> i32 {
    if n <= 1 { return 0; }
    let l = (floor_log2_u64(n as! u64) + 1) as! i32;
    let m = (1 << (l as! u32)) - n;
    let v = av1_msac_decode_bools(d, src, l - 1);
    if v < m { return v; }
    return (v << 1) - m + av1_msac_decode_bool_equi(d, src);
}

checkfree inline fn av1_msac_decode_bool_adapt(d: Av1MsacDecoder&, src: const u8[:], cdf: u16[:]) -> i32 {
    guard cdf.len >= 2 else { return 0; }
    let c0 = cdf[0];
    let count = cdf[1];
    let r = d.rng;
    let cur_dif = d.dif;
    let v = (((r >> 8) * ((c0 as! u32) >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + AV1_EC_MIN_PROB;
    let vw = (v as! u64) << 48;
    let is_hi = cur_dif >= vw;
    let ndif = if is_hi { cur_dif - vw } else { cur_dif };
    let nrng = if is_hi { r - v } else { v };
    if d.allow_update_cdf {
        let rate: u16 = 4 + (count >> 4);
        cdf[0] = if is_hi { c0 - (c0 >> rate) } else { c0 + ((32768 - c0) >> rate) };
        if count < 32 { cdf[1] = count + 1; }
    }
    if nrng >= 32768 {
        d.dif = ndif;
        d.rng = nrng;
    } else {
        av1_msac_norm(d, src, ndif, nrng);
    }
    return if is_hi { 0 } else { 1 };
}

checkfree inline fn av1_msac_norm_reg(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
    dif:    u64,
    rng:    u32,
) {
    if rng >= 32768 {
        dif_io = dif;
        rng_io = rng;
        return;
    }
    if rng == 0 {
        rng_io = 0x8000;
        return;
    }
    let shift = (clz(rng) - 48) as! i32;
    let old_cnt = cnt_io;
    let ndif = dif << (shift as! u64);
    let nrng = rng << (shift as! u32);
    let ncnt = old_cnt - shift;
    dif_io = ndif;
    rng_io = nrng;
    cnt_io = ncnt;
    if old_cnt >= 0 && old_cnt < shift {
        av1_msac_refill_reg(dif_io, cnt_io, pos_io, src);
    }
}

checkfree inline fn av1_msac_decode_bool_equi_reg(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
) -> i32 {
    let r = rng_io;
    let cur_dif = dif_io;
    let v = ((r >> 8) << 7) + AV1_EC_MIN_PROB;
    let vw = (v as! u64) << 48;
    let is_hi = cur_dif >= vw;
    let ndif = if is_hi { cur_dif - vw } else { cur_dif };
    let nrng = if is_hi { r - v } else { v };
    // Exact for all normalized r in [32768, 65535]: nrng is in [16380, 32891], so shift is 0, 1, or 2.
    let shift: i32 = if nrng >= 32768 { 0 } else if nrng >= 16384 { 1 } else { 2 };
    let old_cnt = cnt_io;
    dif_io = ndif << (shift as! u64);
    rng_io = nrng << (shift as! u32);
    cnt_io = old_cnt - shift;
    if old_cnt >= 0 && old_cnt < shift {
        av1_msac_refill_reg(dif_io, cnt_io, pos_io, src);
    }
    return if is_hi { 0 } else { 1 };
}

checkfree inline fn av1_msac_update_sym3_zero(cdf: u16[:], off: i64, p0: u32) {
    guard off >= 0 && off <= cdf.len - 4 else { return; }
    let count: u32 = cdf[off + 3];
    let rate:  u32 = 5 + (count >> 4);
    let x0 = p0 as! i32;
    let x1: i32 = cdf[off + 1];
    let x2: i32 = cdf[off + 2];
    cdf[off] = (x0 - (x0 >> rate)) as! u16;
    cdf[off + 1] = (x1 - (x1 >> rate)) as! u16;
    cdf[off + 2] = (x2 - (x2 >> rate)) as! u16;
    if count < 32 { cdf[off + 3] = (count + 1) as! u16; }
}

checkfree inline fn av1_msac_update_sym3_nz(cdf: u16[:], off: i64, p0: u32, p1: u32, p2: u32, val: i32) {
    guard off >= 0 && off <= cdf.len - 4 else { return; }
    let count: u32 = cdf[off + 3];
    let rate:  u32 = 5 + (count >> 4);
    let k:     i32 = 32768 >> rate;
    let rm1:   i32 = (1 << rate) - 1;
    let m1:    i32 = (1 - val) >> 31;
    let m2:    i32 = (2 - val) >> 31;
    let x0 = p0 as! i32;
    let x1 = p1 as! i32;
    let x2 = p2 as! i32;
    cdf[off] = (x0 + ((32768 - x0) >> rate)) as! u16;
    cdf[off + 1] = (x1 + (k & m1) - ((x1 + (rm1 & m1)) >> rate)) as! u16;
    cdf[off + 2] = (x2 + (k & m2) - ((x2 + (rm1 & m2)) >> rate)) as! u16;
    if count < 32 { cdf[off + 3] = (count + 1) as! u16; }
}

checkfree inline fn av1_msac_decode_sym3_reg(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
    cdf:    u16[:],
    off:    i64,
    upd:    bool,
) -> i32 {
    guard cdf.len >= 4 && off >= 0 && off <= cdf.len - 4 else { return 0; }
    let p0: u32 = cdf[off];
    let cur_dif = dif_io;
    let cur_rng = rng_io;
    let c = (cur_dif >> 48) as! u32;
    let r = cur_rng >> 8;
    let v0 = ((r * (p0 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 12;
    if c >= v0 {
        if upd { av1_msac_update_sym3_zero(cdf, off, p0); }
        let ndif = cur_dif - ((v0 as! u64) << 48);
        let nrng = cur_rng - v0;
        if nrng >= 32768 {
            dif_io = ndif;
            rng_io = nrng;
        } else {
            av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng);
        }
        return 0;
    }
    let p1: u32 = cdf[off + 1];
    let p2: u32 = cdf[off + 2];
    let v1 = ((r * (p1 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 8;
    let v2 = ((r * (p2 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 4;
    var u = v0;
    var v = v1;
    var val: i32 = 1;
    if c < v1 { u = v1; v = v2; val = 2; }
    if c < v2 { u = v2; v = 0;  val = 3; }
    if upd { av1_msac_update_sym3_nz(cdf, off, p0, p1, p2, val); }
    let ndif = cur_dif - ((v as! u64) << 48);
    let nrng = u - v;
    if nrng >= 32768 {
        dif_io = ndif;
        rng_io = nrng;
    } else {
        av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng);
    }
    return val;
}

const AV1_SWAR_MASK: u64[3] = [0x000007ff07ff07ff, 0x000003ff03ff03ff, 0x000001ff01ff01ff];
const AV1_SWAR_K:    u64[3] = [0x0000040004000400, 0x0000020002000200, 0x0000010001000100];
const AV1_SWAR_RM1:  u64[3] = [0x0000001f001f001f, 0x0000003f003f003f, 0x0000007f007f007f];

checkfree inline fn av1_msac_decode_sym3_swar_upd_bounded(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
    cdf:    u64[:],
    off:    i64,
) -> i32 {
    let w = cdf[off];
    let cur_dif = dif_io;
    let cur_rng = rng_io;
    let c = (cur_dif >> 48) as! u32;
    let r = cur_rng >> 8;
    let p0 = (w & 0xffff) as! u32;
    let v0 = ((r * (p0 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 12;
    if c >= v0 {
        let cnt = w >> 48;
        if cnt >= 32 {
            cdf[off] = w - ((w >> 7) & 0x000001ff01ff01ff);
        } else {
            let idx = (cnt >> 4) & 1;
            let rate = 5 + idx;
            cdf[off] = w - ((w >> rate) & AV1_SWAR_MASK[idx]) + 0x0001000000000000;
        }
        let ndif = cur_dif - ((v0 as! u64) << 48);
        let nrng = cur_rng - v0;
        if nrng >= 32768 {
            dif_io = ndif;
            rng_io = nrng;
        } else {
            av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng);
        }
        return 0;
    }
    let p1 = ((w >> 16) & 0xffff) as! u32;
    let p2 = ((w >> 32) & 0xffff) as! u32;
    let v1 = ((r * (p1 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 8;
    let v2 = ((r * (p2 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 4;
    var u = v0;
    var v = v1;
    var val: i32 = 1;
    var sm:  u64 = 0x000000000000ffff;
    if c < v1 { u = v1; v = v2; val = 2; sm = 0x00000000ffffffff; }
    if c < v2 { u = v2; v = 0;  val = 3; sm = 0x0000ffffffffffff; }
    let cnt = w >> 48;
    if cnt >= 32 {
        let w_add = w + (sm & 0x0000007f007f007f);
        cdf[off] = w + (sm & 0x0000010001000100) - ((w_add >> 7) & 0x000001ff01ff01ff);
    } else {
        let idx = (cnt >> 4) & 1;
        let rate = 5 + idx;
        let w_add = w + (sm & AV1_SWAR_RM1[idx]);
        cdf[off] = w + (sm & AV1_SWAR_K[idx]) - ((w_add >> rate) & AV1_SWAR_MASK[idx]) + 0x0001000000000000;
    }
    let ndif = cur_dif - ((v as! u64) << 48);
    let nrng = u - v;
    if nrng >= 32768 {
        dif_io = ndif;
        rng_io = nrng;
    } else {
        av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng);
    }
    return val;
}

checkfree inline fn av1_msac_decode_sym3_swar_reg(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
    cdf:    u64[:],
    off:    i64,
    upd:    bool,
) -> i32 {
    guard off >= 0 && off < cdf.len else { return 0; }
    if upd { return av1_msac_decode_sym3_swar_upd_bounded(dif_io, rng_io, cnt_io, pos_io, src, cdf, off); }
    let w = cdf[off];
    let cur_dif = dif_io;
    let cur_rng = rng_io;
    let c = (cur_dif >> 48) as! u32;
    let r = cur_rng >> 8;
    let p0 = (w & 0xffff) as! u32;
    let v0 = ((r * (p0 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 12;
    if c >= v0 {
        let ndif = cur_dif - ((v0 as! u64) << 48);
        let nrng = cur_rng - v0;
        if nrng >= 32768 { dif_io = ndif; rng_io = nrng; }
        else { av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng); }
        return 0;
    }
    let p1 = ((w >> 16) & 0xffff) as! u32;
    let p2 = ((w >> 32) & 0xffff) as! u32;
    let v1 = ((r * (p1 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 8;
    let v2 = ((r * (p2 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 4;
    var u = v0;
    var v = v1;
    var val: i32 = 1;
    if c < v1 { u = v1; v = v2; val = 2; }
    if c < v2 { u = v2; v = 0;  val = 3; }
    let ndif = cur_dif - ((v as! u64) << 48);
    let nrng = u - v;
    if nrng >= 32768 { dif_io = ndif; rng_io = nrng; }
    else { av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng); }
    return val;
}

checkfree inline fn av1_msac_decode_sym3_swar_at(
    d:   Av1MsacDecoder&,
    src: const u8[:],
    cdf: u64[:],
    off: i64,
) -> i32 {
    return av1_msac_decode_sym3_swar_reg(d.dif, d.rng, d.cnt, d.pos, src, cdf, off, d.allow_update_cdf);
}

checkfree inline fn av1_msac_decode_sym3_upd_bounded(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
    cdf:    u16[:],
    off:    i64,
) -> i32 {
    let p0: u32 = cdf[off];
    let cur_dif = dif_io;
    let cur_rng = rng_io;
    let c = (cur_dif >> 48) as! u32;
    let r = cur_rng >> 8;
    let v0 = ((r * (p0 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 12;
    if c >= v0 {
        let count: u32 = cdf[off + 3];
        let x0 = p0 as! i32;
        let x1: i32 = cdf[off + 1];
        let x2: i32 = cdf[off + 2];
        if count >= 32 {
            cdf[off] = (x0 - (x0 >> 7)) as! u16;
            cdf[off + 1] = (x1 - (x1 >> 7)) as! u16;
            cdf[off + 2] = (x2 - (x2 >> 7)) as! u16;
        } else {
            let rate: u32 = 5 + (count >> 4);
            cdf[off] = (x0 - (x0 >> rate)) as! u16;
            cdf[off + 1] = (x1 - (x1 >> rate)) as! u16;
            cdf[off + 2] = (x2 - (x2 >> rate)) as! u16;
            cdf[off + 3] = (count + 1) as! u16;
        }
        let ndif = cur_dif - ((v0 as! u64) << 48);
        let nrng = cur_rng - v0;
        if nrng >= 32768 {
            dif_io = ndif;
            rng_io = nrng;
        } else {
            av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng);
        }
        return 0;
    }
    let p1: u32 = cdf[off + 1];
    let p2: u32 = cdf[off + 2];
    let v1 = ((r * (p1 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 8;
    let v2 = ((r * (p2 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 4;
    var u = v0;
    var v = v1;
    var val: i32 = 1;
    if c < v1 { u = v1; v = v2; val = 2; }
    if c < v2 { u = v2; v = 0;  val = 3; }
    let count: u32 = cdf[off + 3];
    let x0 = p0 as! i32;
    let x1 = p1 as! i32;
    let x2 = p2 as! i32;
    if count >= 32 {
        let m1: i32 = (1 - val) >> 31;
        let m2: i32 = (2 - val) >> 31;
        cdf[off] = (x0 + ((32768 - x0) >> 7)) as! u16;
        cdf[off + 1] = (x1 + (256 & m1) - ((x1 + (127 & m1)) >> 7)) as! u16;
        cdf[off + 2] = (x2 + (256 & m2) - ((x2 + (127 & m2)) >> 7)) as! u16;
    } else {
        let rate: u32 = 5 + (count >> 4);
        let k:    i32 = 32768 >> rate;
        let rm1:  i32 = (1 << rate) - 1;
        let m1:   i32 = (1 - val) >> 31;
        let m2:   i32 = (2 - val) >> 31;
        cdf[off] = (x0 + ((32768 - x0) >> rate)) as! u16;
        cdf[off + 1] = (x1 + (k & m1) - ((x1 + (rm1 & m1)) >> rate)) as! u16;
        cdf[off + 2] = (x2 + (k & m2) - ((x2 + (rm1 & m2)) >> rate)) as! u16;
        cdf[off + 3] = (count + 1) as! u16;
    }
    let ndif = cur_dif - ((v as! u64) << 48);
    let nrng = u - v;
    if nrng >= 32768 {
        dif_io = ndif;
        rng_io = nrng;
    } else {
        av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng);
    }
    return val;
}

checkfree inline fn av1_msac_decode_sym3_at(
    d:   Av1MsacDecoder&,
    src: const u8[:],
    cdf: u16[:],
    off: i64,
) -> i32 {
    guard cdf.len >= 4 && off >= 0 && off <= cdf.len - 4 else { return 0; }
    let p0:    u32 = cdf[off];
    let p1:    u32 = cdf[off + 1];
    let p2:    u32 = cdf[off + 2];
    let count: u32 = cdf[off + 3];
    let c = (d.dif >> 48) as! u32;
    let r = d.rng >> 8;
    let v0 = ((r * (p0 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 12;
    let v1 = ((r * (p1 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 8;
    let v2 = ((r * (p2 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 4;
    var u = d.rng;
    var v = v0;
    var val: i32 = 0;
    if c < v0 { u = v0; v = v1; val = 1; }
    if c < v1 { u = v1; v = v2; val = 2; }
    if c < v2 { u = v2; v = 0;  val = 3; }
    av1_msac_norm(d, src, d.dif - ((v as! u64) << 48), u - v);
    if d.allow_update_cdf {
        let rate: u32 = 5 + (count >> 4);
        let k:    i32 = 32768 >> rate;
        let rm1:  i32 = (1 << rate) - 1;
        let m0:   i32 = (0 - val) >> 31;
        let m1:   i32 = (1 - val) >> 31;
        let m2:   i32 = (2 - val) >> 31;
        let x0 = p0 as! i32;
        let x1 = p1 as! i32;
        let x2 = p2 as! i32;
        cdf[off] = (x0 + (k & m0) - ((x0 + (rm1 & m0)) >> rate)) as! u16;
        cdf[off + 1] = (x1 + (k & m1) - ((x1 + (rm1 & m1)) >> rate)) as! u16;
        cdf[off + 2] = (x2 + (k & m2) - ((x2 + (rm1 & m2)) >> rate)) as! u16;
        if count < 32 { cdf[off + 3] = (count + 1) as! u16; }
    }
    return val;
}

checkfree inline fn av1_msac_update_cdf_const(cdf: u16[:], n_symbols: i64, val: i64) {
    guard n_symbols >= 0 && n_symbols < cdf.len && val >= 0 && val <= n_symbols else { return; }
    let count = cdf[n_symbols];
    let rate: u32 = 4 + (count >> 4) + (if n_symbols > 2 { 1 } else { 0 });
    let k:    i32 = 32768 >> rate;
    let rm1:  i32 = (1 << rate) - 1;
    let vi:   i32 = val as! i32;
    for i in 0..n_symbols {
        let x: i32 = cdf[i];
        let m: i32 = ((i as! i32) - vi) >> 31;
        cdf[i] = (x + (k & m) - ((x + (rm1 & m)) >> rate)) as! u16;
    }
    if count < 32 { cdf[n_symbols] = count + 1; }
}

checkfree inline fn av1_msac_update_cdf(cdf: u16[:], n_symbols: i64, val: i64) {
    const for <N> in [2, 3, 4, 6, 7, 8, 10, 12, 16] {
        if n_symbols == N {
            av1_msac_update_cdf_const(cdf, N, val);
            return;
        }
    }
    av1_msac_update_cdf_const(cdf, n_symbols, val);
}

checkfree inline fn av1_msac_update_bool_adapt(cdf: u16[:], c0: u32, is_hi: bool) {
    guard cdf.len >= 2 else { return; }
    let count = cdf[1];
    let x0 = c0 as! i32;
    if count >= 32 {
        cdf[0] = (if is_hi { x0 - (x0 >> 6) } else { x0 + ((32768 - x0) >> 6) }) as! u16;
        return;
    }
    let rate: u32 = 4 + (count >> 4);
    cdf[0] = (if is_hi { x0 - (x0 >> rate) } else { x0 + ((32768 - x0) >> rate) }) as! u16;
    cdf[1] = count + 1;
}

checkfree inline fn av1_msac_decode_bool_adapt_reg(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
    cdf:    u16[:],
    upd:    bool,
) -> i32 {
    guard cdf.len >= 2 else { return 0; }
    let c0: u32 = cdf[0];
    let cur_rng = rng_io;
    let cur_dif = dif_io;
    let v = (((cur_rng >> 8) * (c0 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + AV1_EC_MIN_PROB;
    let vw = (v as! u64) << 48;
    let is_hi = cur_dif >= vw;
    let ndif = if is_hi { cur_dif - vw } else { cur_dif };
    let nrng = if is_hi { cur_rng - v } else { v };
    if upd { av1_msac_update_bool_adapt(cdf, c0, is_hi); }
    if nrng >= 32768 {
        dif_io = ndif;
        rng_io = nrng;
    } else {
        av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng);
    }
    return if is_hi { 0 } else { 1 };
}

checkfree inline fn av1_msac_update_sym2(cdf: u16[:], p0: u32, val: i32) {
    guard cdf.len >= 3 else { return; }
    let count: u32 = cdf[2];
    let x0 = p0 as! i32;
    let x1: i32 = cdf[1];
    if count >= 32 {
        cdf[0] = (if val == 0 { x0 - (x0 >> 6) } else { x0 + ((32768 - x0) >> 6) }) as! u16;
        cdf[1] = (if val < 2 { x1 - (x1 >> 6) } else { x1 + ((32768 - x1) >> 6) }) as! u16;
        return;
    }
    let rate: u32 = 4 + (count >> 4);
    cdf[0] = (if val == 0 { x0 - (x0 >> rate) } else { x0 + ((32768 - x0) >> rate) }) as! u16;
    cdf[1] = (if val < 2 { x1 - (x1 >> rate) } else { x1 + ((32768 - x1) >> rate) }) as! u16;
    cdf[2] = (count + 1) as! u16;
}

checkfree inline fn av1_msac_decode_sym2_reg(
    d:   Av1MsacDecoder&,
    src: const u8[:],
    cdf: u16[:],
) -> i32 {
    guard cdf.len >= 3 else { return 0; }
    let p0: u32 = cdf[0];
    let cur_dif = d.dif;
    let cur_rng = d.rng;
    let c = (cur_dif >> 48) as! u32;
    let r = cur_rng >> 8;
    let v0 = ((r * (p0 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 8;
    var u = cur_rng;
    var v = v0;
    var val: i32 = 0;
    if c < v0 {
        let p1: u32 = cdf[1];
        let v1 = ((r * (p1 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 4;
        if c >= v1 {
            u = v0; v = v1; val = 1;
        } else {
            u = v1; v = 0; val = 2;
        }
    }
    if d.allow_update_cdf { av1_msac_update_sym2(cdf, p0, val); }
    let ndif = cur_dif - ((v as! u64) << 48);
    let nrng = u - v;
    if nrng >= 32768 {
        d.dif = ndif;
        d.rng = nrng;
    } else {
        av1_msac_norm(d, src, ndif, nrng);
    }
    return val;
}

checkfree inline fn av1_msac_decode_symbol_const_reg(
    dif_io:    u64&,
    rng_io:    u32&,
    cnt_io:    i32&,
    pos_io:    i64&,
    src:       const u8[:],
    cdf:       u16[:],
    n_symbols: i64,
    upd:       bool,
) -> i32 {
    guard n_symbols >= 0 && n_symbols < cdf.len else { return 0; }
    let cur_dif = dif_io;
    let cur_rng = rng_io;
    let c = (cur_dif >> 48) as! u32;
    let r = cur_rng >> 8;
    var u = cur_rng;
    var v = cur_rng;
    var val:   i64 = n_symbols;
    var min_p: u32 = (n_symbols as! u32) * AV1_EC_MIN_PROB;
    for i in 0..n_symbols {
        u = v;
        v = ((r * ((cdf[i] as! u32) >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + min_p;
        if c >= v {
            val = i;
            break;
        }
        min_p -= AV1_EC_MIN_PROB;
    }
    if val == n_symbols {
        u = v;
        v = 0;
    }
    if upd { av1_msac_update_cdf_const(cdf, n_symbols, val); }
    let ndif = cur_dif - ((v as! u64) << 48);
    let nrng = u - v;
    if nrng >= 32768 {
        dif_io = ndif;
        rng_io = nrng;
    } else {
        av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng);
    }
    return val as! i32;
}

checkfree inline fn av1_msac_decode_symbol_const(
    d:         Av1MsacDecoder&,
    src:       const u8[:],
    cdf:       u16[:],
    n_symbols: i64,
) -> i32 {
    guard n_symbols >= 0 && n_symbols < cdf.len else { return 0; }
    let c = (d.dif >> 48) as! u32;
    let r = d.rng >> 8;
    var u = d.rng;
    var v = d.rng;
    var val:   i64 = n_symbols;
    var min_p: u32 = (n_symbols as! u32) * AV1_EC_MIN_PROB;

    for i in 0..n_symbols {
        u = v;
        v = ((r * ((cdf[i] as! u32) >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + min_p;
        if c >= v {
            val = i;
            break;
        }
        min_p -= AV1_EC_MIN_PROB;
    }
    if val == n_symbols {
        u = v;
        v = 0;
    }

    if d.allow_update_cdf { av1_msac_update_cdf_const(cdf, n_symbols, val); }
    av1_msac_norm(d, src, d.dif - ((v as! u64) << 48), u - v);
    return val as! i32;
}

checkfree fn av1_msac_decode_symbol_adapt(
    d:         Av1MsacDecoder&,
    src:       const u8[:],
    cdf:       u16[:],
    n_symbols: i64,
) -> i32 {
    return av1_msac_decode_symbol_const(d, src, cdf, n_symbols);
}

checkfree inline fn av1_msac_hi_tok_swar_upd(w: u64, tb: i32) -> u64 {
    let cnt = w >> 48;
    if tb == 0 {
        if cnt >= 32 { return w - ((w >> 7) & 0x000001ff01ff01ff); }
        let idx = (cnt >> 4) & 1;
        let rate = 5 + idx;
        return w - ((w >> rate) & AV1_SWAR_MASK[idx]) + 0x0001000000000000;
    }
    let sm: u64 = if tb == 1 { 0x000000000000ffff } else if tb == 2 { 0x00000000ffffffff } else { 0x0000ffffffffffff };
    if cnt >= 32 {
        let w_add = w + (sm & 0x0000007f007f007f);
        return w + (sm & 0x0000010001000100) - ((w_add >> 7) & 0x000001ff01ff01ff);
    }
    let idx = (cnt >> 4) & 1;
    let rate = 5 + idx;
    let w_add = w + (sm & AV1_SWAR_RM1[idx]);
    return w + (sm & AV1_SWAR_K[idx]) - ((w_add >> rate) & AV1_SWAR_MASK[idx]) + 0x0001000000000000;
}

checkfree inline fn av1_msac_hi_tok_swar_step(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
    w_io:   u64&,
    upd:    bool,
) -> i32 {
    let w = w_io;
    let cur_dif = dif_io;
    let cur_rng = rng_io;
    let c = (cur_dif >> 48) as! u32;
    let r = cur_rng >> 8;
    let p0 = (w & 0xffff) as! u32;
    let v0 = ((r * (p0 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 12;
    var u = cur_rng;
    var v = v0;
    var tb: i32 = 0;
    if c < v0 {
        let p1 = ((w >> 16) & 0xffff) as! u32;
        let p2 = ((w >> 32) & 0xffff) as! u32;
        let v1 = ((r * (p1 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 8;
        let v2 = ((r * (p2 >> AV1_EC_PROB_SHIFT)) >> (7 - AV1_EC_PROB_SHIFT)) + 4;
        u = v0; v = v1; tb = 1;
        if c < v1 { u = v1; v = v2; tb = 2; }
        if c < v2 { u = v2; v = 0;  tb = 3; }
    }
    if upd { w_io = av1_msac_hi_tok_swar_upd(w, tb); }
    let ndif = cur_dif - ((v as! u64) << 48);
    let nrng = u - v;
    if nrng >= 32768 {
        dif_io = ndif;
        rng_io = nrng;
    } else {
        av1_msac_norm_reg(dif_io, rng_io, cnt_io, pos_io, src, ndif, nrng);
    }
    return tb;
}

checkfree fn av1_msac_decode_hi_tok_swar_reg(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
    cdf:    u64[:],
    off:    i64,
    upd:    bool,
) -> i32 {
    guard off >= 0 && off < cdf.len else { return 3; }
    var w = cdf[off];
    var tok: i32 = 0;
    for iter in 0..4 {
        let tb = av1_msac_hi_tok_swar_step(dif_io, rng_io, cnt_io, pos_io, src, w, upd);
        tok = (iter as! i32) * 3 + 3 + tb;
        if tb != 3 { break; }
    }
    if upd { cdf[off] = w; }
    return tok;
}

checkfree inline fn av1_msac_decode_hi_tok_swar_at(d: Av1MsacDecoder&, src: const u8[:], cdf: u64[:], off: i64) -> i32 {
    return av1_msac_decode_hi_tok_swar_reg(d.dif, d.rng, d.cnt, d.pos, src, cdf, off, d.allow_update_cdf);
}

checkfree fn av1_msac_decode_hi_tok_reg(
    dif_io: u64&,
    rng_io: u32&,
    cnt_io: i32&,
    pos_io: i64&,
    src:    const u8[:],
    cdf:    u16[:],
    off:    i64,
    upd:    bool,
) -> i32 {
    var tok_br = av1_msac_decode_sym3_reg(dif_io, rng_io, cnt_io, pos_io, src, cdf, off, upd);
    var tok = 3 + tok_br;
    if tok_br == 3 {
        tok_br = av1_msac_decode_sym3_reg(dif_io, rng_io, cnt_io, pos_io, src, cdf, off, upd);
        tok = 6 + tok_br;
        if tok_br == 3 {
            tok_br = av1_msac_decode_sym3_reg(dif_io, rng_io, cnt_io, pos_io, src, cdf, off, upd);
            tok = 9 + tok_br;
            if tok_br == 3 {
                tok = 12 + av1_msac_decode_sym3_reg(dif_io, rng_io, cnt_io, pos_io, src, cdf, off, upd);
            }
        }
    }
    return tok;
}

checkfree fn av1_msac_decode_hi_tok_at(d: Av1MsacDecoder&, src: const u8[:], cdf: u16[:], off: i64) -> i32 {
    var tok_br = av1_msac_decode_sym3_at(d, src, cdf, off);
    var tok = 3 + tok_br;
    if tok_br == 3 {
        tok_br = av1_msac_decode_sym3_at(d, src, cdf, off);
        tok = 6 + tok_br;
        if tok_br == 3 {
            tok_br = av1_msac_decode_sym3_at(d, src, cdf, off);
            tok = 9 + tok_br;
            if tok_br == 3 {
                tok = 12 + av1_msac_decode_sym3_at(d, src, cdf, off);
            }
        }
    }
    return tok;
}

checkfree inline fn av1_msac_decode_hi_tok(d: Av1MsacDecoder&, src: const u8[:], cdf: u16[:]) -> i32 {
    return av1_msac_decode_hi_tok_at(d, src, cdf, 0);
}

checkfree inline fn av1_inv_recenter(r: i32, v: i32) -> i32 {
    if v > (r << 1) { return v; }
    if (v & 1) != 0 { return r - ((v + 1) >> 1); }
    return r + (v >> 1);
}

checkfree fn av1_msac_decode_subexp(
    d:   Av1MsacDecoder&,
    src: const u8[:],
    ref: i32,
    n:   i32,
    k0:  i32,
) -> i32 {
    var k = k0;
    var a: i32 = 0;
    if av1_msac_decode_bool_equi(d, src) != 0 {
        if av1_msac_decode_bool_equi(d, src) != 0 {
            k += av1_msac_decode_bool_equi(d, src) + 1;
        }
        a = 1 << (k as! u32);
    }
    let v = av1_msac_decode_bools(d, src, k) + a;
    if ref * 2 <= n { return av1_inv_recenter(ref, v); }
    return n - 1 - av1_inv_recenter(n - 1 - ref, v);
}
