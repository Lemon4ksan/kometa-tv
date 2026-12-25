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

const BOOL_POS_NEG_FLAG: i64 = 1 << 45;
const BOOL_POS_MASK:     i64 = BOOL_POS_NEG_FLAG - 1;
const BOOL_OV_MASK:      i64 = 3 << 46;
const BOOL_POS_OV_MASK:  i64 = (1 << 48) - 1;

const BOOL_NORM_LUT: u8[256] = [
    0, 7, 6, 6, 5, 5, 5, 5, 4, 4, 4, 4, 4, 4, 4, 4,
    3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
];

checkfree inline fn pack_pos_ov(pos: i64, ov: i64) -> i64 {
    let ov_c:    i64 = if ov >= 3 { 3 } else if ov < 0 { 0 } else { ov };
    let p_field: i64 = if pos < 0 { BOOL_POS_NEG_FLAG } else { pos & BOOL_POS_MASK };
    return (ov_c << 46) | p_field;
}

checkfree inline fn unpack_pos_ov(pos_ov: i64, pos: i64&, ov: i64&) {
    ov = (pos_ov >> 46) & 3;
    if (pos_ov & BOOL_POS_NEG_FLAG) == 0 {
        pos = pos_ov & BOOL_POS_MASK;
    }
}

checkfree fn refill_val_packed_p(
    init_val:  u64,
    bc_pos_ov: i64,
    src:       const u8[:],
) -> u64, i64 {
    let init_bc = (bc_pos_ov >> 48) as! i32;
    let pos_neg = (bc_pos_ov & BOOL_POS_NEG_FLAG) != 0;
    let init_pos = bc_pos_ov & BOOL_POS_MASK;
    if !pos_neg && init_bc >= 0 && init_bc <= 8 && init_pos <= src.len - 6 && init_pos <= BOOL_POS_MASK - 6 {
        let s = src[init_pos..init_pos + 6];
        let w: u64 = ((s[0] as! u64) << 40)
            | ((s[1] as! u64) << 32)
            | ((s[2] as! u64) << 24)
            | ((s[3] as! u64) << 16)
            | ((s[4] as! u64) << 8)
            | s[5];
        let nv = init_val | (w << ((8 - init_bc) as! u64));
        return nv, (((init_bc + 48) as! i64) << 48) | (bc_pos_ov & BOOL_OV_MASK) | (init_pos + 6);
    }
    return refill_val_tail(init_val, init_bc, if pos_neg { -1 } else { init_pos }, (bc_pos_ov >> 46) & 3, src);
}

checkfree inline fn refill_local_p(
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
) {
    let nv, packed = refill_val_packed_p(value, ((bit_count as! i64) << 48) | pos_ov, src);
    value = nv;
    bit_count = (packed >> 48) as! i32;
    pos_ov = packed & BOOL_POS_OV_MASK;
}

checkfree inline fn renorm_local_p(
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
) {
    let shift: i32 = BOOL_NORM_LUT[range & 255];
    range <<= (shift as! u32);
    value <<= (shift as! u64);
    bit_count -= shift;
    if bit_count < 8 {
        refill_local_p(value, bit_count, pos_ov, src);
    }
}

checkfree fn refill_val_tail_unp(
    init_val: u64,
    init_bc:  i32,
    init_pos: i64,
    init_ov:  i64,
    src:      const u8[:],
    out_bc:   i32&,
    out_pos:  i64&,
    out_ov:   i64&,
) -> u64 {
    let nv, packed = refill_val_tail(init_val, init_bc, init_pos, init_ov, src);
    out_bc = (packed >> 48) as! i32;
    let p_ov = packed & BOOL_POS_OV_MASK;
    out_ov = (p_ov >> 46) & 3;
    out_pos = if (p_ov & BOOL_POS_NEG_FLAG) != 0 { -1 } else { p_ov & BOOL_POS_MASK };
    return nv;
}

checkfree inline fn refill_unp(
    val: u64&,
    bc:  i32&,
    pos: i64&,
    ov:  i64&,
    src: const u8[:],
) {
    let p = pos;
    if bc >= 0 && p >= 0 && p <= src.len - 6 && p <= BOOL_POS_MASK - 6 {
        let s = src[p..p + 6];
        let w: u64 = ((s[0] as! u64) << 40)
            | ((s[1] as! u64) << 32)
            | ((s[2] as! u64) << 24)
            | ((s[3] as! u64) << 16)
            | ((s[4] as! u64) << 8)
            | s[5];
        val = val | (w << ((8 - bc) as! u64));
        bc += 48;
        pos = p + 6;
        return;
    }
    var tbc = bc;
    var tp = pos;
    var tov = ov;
    val = refill_val_tail_unp(val, tbc, tp, tov, src, tbc, tp, tov);
    bc = tbc;
    pos = tp;
    ov = tov;
}

checkfree inline fn read_bool_unp(
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos:       i64&,
    ov:        i64&,
    src:       const u8[:],
    prob:      u8,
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
    let shift: i32 = BOOL_NORM_LUT[range & 255];
    range <<= (shift as! u32);
    value <<= (shift as! u64);
    bit_count -= shift;
    if bit_count < 8 {
        refill_unp(value, bit_count, pos, ov, src);
    }
    return bit;
}

checkfree inline fn read_bit_fast_unp(
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos:       i64&,
    ov:        i64&,
    src:       const u8[:],
) -> i32 {
    let split:    u32 = (range + 1) >> 1;
    let bigsplit: u64 = (split as! u64) << 56;
    if value >= bigsplit {
        range = (range - split) << 1;
        value = (value - bigsplit) << 1;
        bit_count -= 1;
        if bit_count < 8 {
            refill_unp(value, bit_count, pos, ov, src);
        }
        return 1;
    }
    range = split;
    if split < 128 {
        range = split << 1;
        value <<= 1;
        bit_count -= 1;
        if bit_count < 8 {
            refill_unp(value, bit_count, pos, ov, src);
        }
    }
    return 0;
}

checkfree inline fn read_cat_bits_unp(
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos:       i64&,
    ov:        i64&,
    src:       const u8[:],
    probs:     const u8[:],
    n:         i64,
) -> i32 {
    guard n > 0 && n <= probs.len else { return 0; }
    var v: i32 = 0;
    for i in n { v = (v << 1) | read_bool_unp(range, value, bit_count, pos, ov, src, probs[i]); }
    return v;
}

checkfree inline fn read_tree_unp(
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
        let bit = read_bool_unp(rng, val, bc, pos, ov, src, probs[p_idx]);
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

checkfree inline fn read_bool_local_p(
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
    prob:      u8,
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
    renorm_local_p(range, value, bit_count, pos_ov, src);
    return bit;
}

checkfree inline fn read_bit_fast_local_p(
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
) -> i32 {
    let split:    u32 = (range + 1) >> 1;
    let bigsplit: u64 = (split as! u64) << 56;
    if value >= bigsplit {
        range = (range - split) << 1;
        value = (value - bigsplit) << 1;
        bit_count -= 1;
        if bit_count < 8 {
            refill_local_p(value, bit_count, pos_ov, src);
        }
        return 1;
    }
    range = split;
    if split < 128 {
        range = split << 1;
        value <<= 1;
        bit_count -= 1;
        if bit_count < 8 {
            refill_local_p(value, bit_count, pos_ov, src);
        }
    }
    return 0;
}

checkfree inline fn read_cat_bits_local_p(
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
    probs:     const u8[:],
    n:         i64,
) -> i32 {
    guard n > 0 && n <= probs.len else { return 0; }
    var v: i32 = 0;
    for i in n { v = (v << 1) | read_bool_local_p(range, value, bit_count, pos_ov, src, probs[i]); }
    return v;
}

checkfree inline fn read_lit_local_p(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    n:      i32,
) -> u32 {
    guard n > 0 && n <= 32 else { return 0; }
    var out: u32 = 0;
    for _ in n {
        let b = read_bit_fast_local_p(rng, val, bc, pos_ov, src) as! u32;
        out = (out << 1) | b;
    }
    return out;
}

checkfree inline fn read_tree_local_p(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    tree:   const i8[:],
    probs:  const u8[:],
) -> i32 {
    var idx: i32 = 0;
    var res: i32 = 0;
    for _ in 32 {
        let p_idx: i64 = idx >> 1;
        guard p_idx >= 0 && p_idx < probs.len else { break; }
        let bit = read_bool_local_p(rng, val, bc, pos_ov, src, probs[p_idx]);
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

checkfree inline fn pack_bool_tail(bc: i32, pos: i64, ov: i64, pos_neg: bool) -> i64 {
    let ov_c:    i64 = if ov >= 3 { 3 } else if ov < 0 { 0 } else { ov };
    let p_field: i64 = if pos_neg { BOOL_POS_NEG_FLAG } else { pos & BOOL_POS_MASK };
    return ((bc as! i64) << 48) | (ov_c << 46) | p_field;
}

checkfree fn refill_val_tail(
    init_val: u64,
    init_bc:  i32,
    init_pos: i64,
    init_ov:  i64,
    src:      const u8[:],
) -> u64, i64 {
    var val = init_val;
    var bc = init_bc;
    var p = init_pos;
    var ov = init_ov;
    if p < 0 {
        if bc <= 0 {
            ov += 1;
            bc += 8;
        }
        return val, pack_bool_tail(bc, 0, ov, true);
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
    return val, pack_bool_tail(bc, p, ov, false);
}

checkfree fn refill_val_packed(
    init_val: u64,
    init_bc:  i32,
    init_pos: i64,
    init_ov:  i64,
    src:      const u8[:],
) -> u64, i64 {
    if init_pos >= 0 && init_bc >= 0 && init_bc <= 8 && init_pos <= src.len - 6 {
        let s = src[init_pos..init_pos + 6];
        let w: u64 = ((s[0] as! u64) << 40)
            | ((s[1] as! u64) << 32)
            | ((s[2] as! u64) << 24)
            | ((s[3] as! u64) << 16)
            | ((s[4] as! u64) << 8)
            | s[5];
        let nv = init_val | (w << ((8 - init_bc) as! u64));
        return nv, pack_bool_tail(init_bc + 48, init_pos + 6, init_ov, false);
    }
    return refill_val_tail(init_val, init_bc, init_pos, init_ov, src);
}

checkfree inline fn refill_local(
    value:          u64&,
    bit_count:      i32&,
    pos:            i64&,
    overread_bytes: i64&,
    src:            const u8[:],
) {
    let nv, packed = refill_val_packed(value, bit_count, pos, overread_bytes, src);
    value = nv;
    bit_count = (packed >> 48) as! i32;
    overread_bytes = (packed >> 46) & 3;
    if (packed & BOOL_POS_NEG_FLAG) == 0 {
        pos = packed & BOOL_POS_MASK;
    }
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
    let shift: i32 = BOOL_NORM_LUT[range & 255];
    range <<= (shift as! u32);
    value <<= (shift as! u64);
    bit_count -= shift;
    if bit_count < 8 {
        refill_local(value, bit_count, pos, overread_bytes, src);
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

// Decodes one equiprobable bit (`prob = 128`) without multiply or clz.
checkfree inline fn read_bit_fast_local(
    range:          u32&,
    value:          u64&,
    bit_count:      i32&,
    pos:            i64&,
    overread_bytes: i64&,
    src:            const u8[:],
) -> i32 {
    let split:    u32 = (range + 1) >> 1;
    let bigsplit: u64 = (split as! u64) << 56;
    if value >= bigsplit {
        range = (range - split) << 1;
        value = (value - bigsplit) << 1;
        bit_count -= 1;
        if bit_count < 8 {
            refill_local(value, bit_count, pos, overread_bytes, src);
        }
        return 1;
    }
    range = split;
    if split < 128 {
        range = split << 1;
        value <<= 1;
        bit_count -= 1;
        if bit_count < 8 {
            refill_local(value, bit_count, pos, overread_bytes, src);
        }
    }
    return 0;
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
        let b = read_bit_fast_local(rng, val, bc, pos, ov, src) as! u32;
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
