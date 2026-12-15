// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

// RFC 6386 Section 7.3 boolean arithmetic entropy decoder for VP8 partitions.
struct Vp8BoolDecoder {
    range:          u32,
    value:          u64,
    bit_count:      i32,
    pos:            i64,
    overread_bytes: i64,
}

fn refill(d: Vp8BoolDecoder&, src: const u8[:]) {
    let src_len = src.len;
    if d.bit_count <= 24 && d.pos + 3 < src_len {
        let w: u64 = ((src[d.pos] as! u64) << 24)
            | ((src[d.pos + 1] as! u64) << 16)
            | ((src[d.pos + 2] as! u64) << 8)
            | src[d.pos + 3];
        d.value |= w << ((24 - d.bit_count) as! u64);
        d.pos += 4;
        d.bit_count += 32;
    }
    while d.bit_count <= 48 && d.pos < src_len {
        let shift = (48 - d.bit_count) as! u64;
        d.value |= (src[d.pos] as! u64) << shift;
        d.pos += 1;
        d.bit_count += 8;
    }
    if d.bit_count <= 0 {
        d.overread_bytes += 1;
        d.bit_count += 8;
    }
}

// Initializes `d` from a VP8 boolean-coded partition slice `src`.
// Returns false if `src` is empty.
fn init(d: Vp8BoolDecoder&, src: const u8[:]) -> bool {
    d.range = 255;
    d.value = 0;
    d.bit_count = 0;
    d.pos = 0;
    d.overread_bytes = 0;
    guard src.len > 0 else { return false; }

    d.value = (src[0] as! u64) << 56;
    d.pos = 1;
    if src.len == 1 {
        d.overread_bytes = 1;
        d.bit_count = 8;
    } else {
        d.refill(src);
    }
    return true;
}

// Returns true if the decoder had to zero-pad beyond `src.len` by more than
// the 2 lookahead bytes that RFC 6386 encoders may omit at partition end.
fn has_overread(d: const Vp8BoolDecoder&) -> bool {
    return d.overread_bytes > 2;
}

inline fn renorm(d: Vp8BoolDecoder&, src: const u8[:]) {
    if d.range < 128 {
        let shift = (clz(d.range) - 56) as! i32;
        d.range <<= (shift as! u32);
        d.value <<= (shift as! u64);
        d.bit_count -= shift;
        if d.bit_count < 8 { d.refill(src); }
    }
}

// Decodes a single boolean symbol (0 or 1) where `prob` / 256 is P(bit == 0).
inline fn read_bool(d: Vp8BoolDecoder&, src: const u8[:], prob: u8) -> i32 {
    let p:        u32 = prob;
    let split:    u32 = 1 + (((d.range - 1) * p) >> 8);
    let bigsplit: u64 = (split as! u64) << 56;
    var bit: i32 = 0;
    if d.value >= bigsplit {
        bit = 1;
        d.range -= split;
        d.value -= bigsplit;
    } else {
        d.range = split;
    }
    d.renorm(src);
    return bit;
}

// Decodes one equiprobable bit (`prob = 128`).
inline fn read_bit(d: Vp8BoolDecoder&, src: const u8[:]) -> i32 {
    return d.read_bool(src, 128);
}

// Decodes an `n`-bit unsigned literal MSB-first with `prob = 128` (`0 <= n <= 32`).
fn read_lit(d: Vp8BoolDecoder&, src: const u8[:], n: i32) -> u32 {
    guard n > 0 && n <= 32 else { return 0; }
    var out: u32 = 0;
    for _ in n {
        let b = d.read_bit(src) as! u32;
        out = (out << 1) | b;
    }
    return out;
}

// Decodes an `n`-bit magnitude followed by a sign bit (RFC 6386 `L(n)` + sign).
fn read_signed(d: Vp8BoolDecoder&, src: const u8[:], n: i32) -> i32 {
    guard n > 0 && n <= 30 else { return 0; }
    let mag = d.read_lit(src, n) as! i32;
    let neg = d.read_bit(src);
    return if neg != 0 { -mag } else { mag };
}

// Traverses an RFC 6386 Section 8.1 binary probability tree starting at index 0.
// Non-positive entries encode leaf symbols as `-sym` (including `0` for symbol 0).
fn read_tree(
    d:     Vp8BoolDecoder&,
    src:   const u8[:],
    tree:  const i8[:],
    probs: const u8[:],
) -> i32 {
    var idx: i32 = 0;
    for _ in 32 {
        let p_idx: i64 = idx >> 1;
        guard p_idx >= 0 && p_idx < probs.len else { return 0; }
        let bit = d.read_bool(src, probs[p_idx]);
        let t_idx: i64 = idx + bit;
        guard t_idx >= 0 && t_idx < tree.len else { return 0; }
        let nxt: i32 = tree[t_idx];
        if nxt <= 0 { return -nxt; }
        idx = nxt;
    }
    return 0;
}

// Decodes an `n`-bit category extra value MSB-first using per-bit probabilities `probs`.
fn read_cat_bits(d: Vp8BoolDecoder&, src: const u8[:], probs: const u8[:], n: i64) -> i32 {
    guard n > 0 && n <= probs.len else { return 0; }
    var v: i32 = 0;
    for i in n { v = (v << 1) | d.read_bool(src, probs[i]); }
    return v;
}
