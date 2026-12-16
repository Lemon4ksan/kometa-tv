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

checkfree fn refill_val(
    init_val: u64,
    init_bc:  i32,
    init_pos: i64,
    init_ov:  i64,
    src:      const u8[:],
) -> u64, i32, i64, i64 {
    var val = init_val;
    var bc = init_bc;
    var p = init_pos;
    var ov = init_ov;
    if p < 0 {
        if bc <= 0 {
            ov += 1;
            bc += 8;
        }
        return val, bc, p, ov;
    }
    if bc >= 0 && bc <= 8 && p <= src.len - 6 {
        let s = src[p..p + 6];
        let w: u64 = ((s[0] as! u64) << 40)
            | ((s[1] as! u64) << 32)
            | ((s[2] as! u64) << 24)
            | ((s[3] as! u64) << 16)
            | ((s[4] as! u64) << 8)
            | s[5];
        val |= w << ((8 - bc) as! u64);
        return val, bc + 48, p + 6, ov;
    }
    if bc >= 0 && bc <= 24 && p <= src.len - 4 {
        let s = src[p..p + 4];
        let w: u64 = ((s[0] as! u64) << 24)
            | ((s[1] as! u64) << 16)
            | ((s[2] as! u64) << 8)
            | s[3];
        val |= w << ((24 - bc) as! u64);
        p += 4;
        bc += 32;
    }
    loop {
        if bc > 48 || p >= src.len { break; }
        let shift = (48 - bc) as! u64;
        val |= (src[p] as! u64) << shift;
        p += 1;
        bc += 8;
    }
    if bc <= 0 {
        ov += 1;
        bc += 8;
    }
    return val, bc, p, ov;
}

checkfree inline fn refill_local(
    value:          u64&,
    bit_count:      i32&,
    pos:            i64&,
    overread_bytes: i64&,
    src:            const u8[:],
) {
    let nv, nbc, np, nov = refill_val(value, bit_count, pos, overread_bytes, src);
    value = nv;
    bit_count = nbc;
    pos = np;
    overread_bytes = nov;
}

checkfree fn refill(d: Vp8BoolDecoder&, src: const u8[:]) {
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    refill_local(val, bc, pos, ov, src);
    d.value = val;
    d.bit_count = bc;
    d.pos = pos;
    d.overread_bytes = ov;
}

// Initializes `d` from a VP8 boolean-coded partition slice `src`.
// Returns false if `src` is empty.
checkfree fn init(d: Vp8BoolDecoder&, src: const u8[:]) -> bool {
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
checkfree fn has_overread(d: const Vp8BoolDecoder&) -> bool {
    return d.overread_bytes > 2;
}

checkfree inline fn renorm_local(
    range:          u32&,
    value:          u64&,
    bit_count:      i32&,
    pos:            i64&,
    overread_bytes: i64&,
    src:            const u8[:],
) {
    if range < 128 {
        let shift = (clz(range) - 56) as! i32;
        range <<= (shift as! u32);
        value <<= (shift as! u64);
        bit_count -= shift;
        if bit_count < 8 {
            refill_local(value, bit_count, pos, overread_bytes, src);
        }
    }
}

// Decodes a single boolean symbol (0 or 1) where `prob` / 256 is P(bit == 0).
checkfree inline fn read_bool_local(
    range:          u32&,
    value:          u64&,
    bit_count:      i32&,
    pos:            i64&,
    overread_bytes: i64&,
    src:            const u8[:],
    prob:           u8,
) -> i32 {
    let p:        u32 = prob;
    let split:    u32 = 1 + (((range - 1) * p) >> 8);
    let bigsplit: u64 = (split as! u64) << 56;
    var bit: i32 = 0;
    if value >= bigsplit {
        bit = 1;
        range -= split;
        value -= bigsplit;
    } else {
        range = split;
    }
    renorm_local(range, value, bit_count, pos, overread_bytes, src);
    return bit;
}

// Decodes a single boolean symbol (0 or 1) where `prob` / 256 is P(bit == 0).
checkfree inline fn read_bool(d: Vp8BoolDecoder&, src: const u8[:], prob: u8) -> i32 {
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    let bit = read_bool_local(rng, val, bc, pos, ov, src, prob);
    d.range = rng;
    d.value = val;
    d.bit_count = bc;
    d.pos = pos;
    d.overread_bytes = ov;
    return bit;
}

// Decodes one equiprobable bit (`prob = 128`).
checkfree inline fn read_bit(d: Vp8BoolDecoder&, src: const u8[:]) -> i32 {
    return d.read_bool(src, 128);
}

// Decodes an `n`-bit unsigned literal MSB-first with register-cached decoder state (`0 <= n <= 32`).
checkfree inline fn read_lit_local(
    rng: u32&,
    val: u64&,
    bc:  i32&,
    pos: i64&,
    ov:  i64&,
    src: const u8[:],
    n:   i32,
) -> u32 {
    guard n > 0 && n <= 32 else { return 0; }
    var out: u32 = 0;
    for _ in n {
        let b = read_bool_local(rng, val, bc, pos, ov, src, 128) as! u32;
        out = (out << 1) | b;
    }
    return out;
}

// Decodes an `n`-bit unsigned literal MSB-first with `prob = 128` (`0 <= n <= 32`).
checkfree fn read_lit(d: Vp8BoolDecoder&, src: const u8[:], n: i32) -> u32 {
    guard n > 0 && n <= 32 else { return 0; }
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    let out = read_lit_local(rng, val, bc, pos, ov, src, n);
    d.range = rng;
    d.value = val;
    d.bit_count = bc;
    d.pos = pos;
    d.overread_bytes = ov;
    return out;
}

// Decodes an `n`-bit magnitude followed by a sign bit (RFC 6386 `L(n)` + sign).
checkfree fn read_signed(d: Vp8BoolDecoder&, src: const u8[:], n: i32) -> i32 {
    guard n > 0 && n <= 30 else { return 0; }
    let mag = d.read_lit(src, n) as! i32;
    let neg = d.read_bit(src);
    return if neg != 0 { -mag } else { mag };
}

checkfree inline fn read_tree_local(
    rng:   u32&,
    val:   u64&,
    bc:    i32&,
    pos:   i64&,
    ov:    i64&,
    src:   const u8[:],
    tree:  const i8[:],
    probs: const u8[:],
) -> i32 {
    var idx: i32 = 0;
    var res: i32 = 0;
    for _ in 32 {
        let p_idx: i64 = idx >> 1;
        guard p_idx >= 0 && p_idx < probs.len else { break; }
        let bit = read_bool_local(rng, val, bc, pos, ov, src, probs[p_idx]);
        let t_idx: i64 = idx + bit;
        guard t_idx >= 0 && t_idx < tree.len else { break; }
        let nxt: i32 = tree[t_idx];
        if nxt <= 0 {
            res = -nxt;
            break;
        }
        idx = nxt;
    }
    return res;
}

// Traverses an RFC 6386 Section 8.1 binary probability tree starting at index 0.
// Non-positive entries encode leaf symbols as `-sym` (including `0` for symbol 0).
checkfree inline fn read_tree(
    d:     Vp8BoolDecoder&,
    src:   const u8[:],
    tree:  const i8[:],
    probs: const u8[:],
) -> i32 {
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    let res = read_tree_local(rng, val, bc, pos, ov, src, tree, probs);
    d.range = rng;
    d.value = val;
    d.bit_count = bc;
    d.pos = pos;
    d.overread_bytes = ov;
    return res;
}

// Decodes an `n`-bit category extra value MSB-first using per-bit probabilities `probs`.
checkfree inline fn read_cat_bits_local(
    range:          u32&,
    value:          u64&,
    bit_count:      i32&,
    pos:            i64&,
    overread_bytes: i64&,
    src:            const u8[:],
    probs:          const u8[:],
    n:              i64,
) -> i32 {
    guard n > 0 && n <= probs.len else { return 0; }
    var v: i32 = 0;
    for i in n { v = (v << 1) | read_bool_local(range, value, bit_count, pos, overread_bytes, src, probs[i]); }
    return v;
}

// Decodes an `n`-bit category extra value MSB-first using per-bit probabilities `probs`.
checkfree fn read_cat_bits(d: Vp8BoolDecoder&, src: const u8[:], probs: const u8[:], n: i64) -> i32 {
    guard n > 0 && n <= probs.len else { return 0; }
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    let v = read_cat_bits_local(rng, val, bc, pos, ov, src, probs, n);
    d.range = rng;
    d.value = val;
    d.bit_count = bc;
    d.pos = pos;
    d.overread_bytes = ov;
    return v;
}
