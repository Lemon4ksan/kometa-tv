// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure-Goose RFC 9649 WebP Lossless (VP8L) bitstream and ALPH chunk decoder.
namespace kometa_video;

const VP8L_SIGNATURE:       u8  = 0x2F;
const VP8L_MAX_CACHE_BITS:  i32 = 11;
const VP8L_COLOR_CACHE_MUL: u32 = 0x1e35a7bd;
const VP8L_LUT_BITS:        i32 = 8;
const VP8L_LUT_SIZE:        i64 = 256;
const VP8L_LUT_SLOW:        u32 = 0x01000000;

const VP8L_HUFF_SINGLE: i32 = 0;
const VP8L_HUFF_NORMAL: i32 = 1;
const VP8L_HUFF_PAIR:   i32 = 2;

const VP8L_TRANS_PREDICTOR:      i32 = 0;
const VP8L_TRANS_COLOR:          i32 = 1;
const VP8L_TRANS_SUBTRACT_GREEN: i32 = 2;
const VP8L_TRANS_COLOR_INDEXING: i32 = 3;

const VP8L_NUM_LIT_CODES:  i32 = 256;
const VP8L_NUM_LEN_CODES:  i32 = 24;
const VP8L_NUM_DIST_CODES: i32 = 40;
const VP8L_CODE_LEN_CODES: i64 = 19;

const VP8L_CODE_LEN_ORDER: i32[19] = [
    17, 18, 0, 1, 2, 3, 4, 5, 16, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15,
];

const VP8L_DIST_DX: i32[120] = [
    0, 1, 1, -1, 0, 2, 1, -1, 2, -2,
    2, -2, 0, 3, 1, -1, 3, -3, 2, -2,
    3, -3, 0, 4, 1, -1, 4, -4, 3, -3,
    2, -2, 4, -4, 0, 3, -3, 4, -4, 5,
    1, -1, 5, -5, 2, -2, 5, -5, 4, -4,
    3, -3, 5, -5, 0, 6, 1, -1, 6, -6,
    2, -2, 6, -6, 4, -4, 5, -5, 3, -3,
    6, -6, 0, 7, 1, -1, 5, -5, 7, -7,
    4, -4, 6, -6, 2, -2, 7, -7, 3, -3,
    7, -7, 5, -5, 6, -6, 8, 4, -4, 7,
    -7, 8, 8, 6, -6, 8, 5, -5, 7, -7,
    8, 6, -6, 7, -7, 8, 7, -7, 8, 8,
];

const VP8L_DIST_DY: i32[120] = [
    1, 0, 1, 1, 2, 0, 2, 2, 1, 1,
    2, 2, 3, 0, 3, 3, 1, 1, 3, 3,
    2, 2, 4, 0, 4, 4, 1, 1, 3, 3,
    4, 4, 2, 2, 5, 4, 4, 3, 3, 0,
    5, 5, 1, 1, 5, 5, 2, 2, 4, 4,
    5, 5, 3, 3, 6, 0, 6, 6, 1, 1,
    6, 6, 2, 2, 5, 5, 4, 4, 6, 6,
    3, 3, 7, 0, 7, 7, 5, 5, 1, 1,
    6, 6, 4, 4, 7, 7, 2, 2, 7, 7,
    3, 3, 6, 6, 5, 5, 0, 7, 7, 4,
    4, 1, 2, 6, 6, 3, 7, 7, 5, 5,
    4, 7, 7, 6, 6, 5, 7, 7, 6, 7,
];

struct Vp8lBitReader {
    buf:      u64  = 0,
    count:    i32  = 0,
    pos:      i64  = 0,
    overread: bool = false,
}

struct Vp8lHuffDesc {
    kind:     i32     = 0,
    sym0:     u16     = 0,
    sym1:     u16     = 0,
    max_bits: i32     = 0,
    lut_off:  i64     = 0,
    sym_off:  i64     = 0,
    counts:   i32[16] = [0; 16],
}

struct Vp8lHuffGroup {
    green: i64 = -1,
    red:   i64 = -1,
    blue:  i64 = -1,
    alpha: i64 = -1,
    dist:  i64 = -1,
}

root struct Vp8lHuffPool {
    descs:  Vp8lHuffDesc[>..]  = [],
    luts:   u32[>..]           = [],
    syms:   u16[>..]           = [],
    groups: Vp8lHuffGroup[>..] = [],
}

struct Vp8lTransform {
    kind:       i32 = 0,
    bits:       i32 = 0,
    xsize:      i64 = 0,
    sub_w:      i64 = 0,
    sub_h:      i64 = 0,
    palette_sz: i64 = 0,
    data_off:   i64 = 0,
    data_len:   i64 = 0,
}

root struct Vp8lState {
    transforms:     Vp8lTransform[4] = [Vp8lTransform {}; 4],
    num_transforms: i32              = 0,
    palette:        u32[256]         = [0; 256],
    trans_data:     u32[>..]         = [],
    huff_image:     u32[>..]         = [],
    cache:          u32[>..]         = [],
}

fn vp8l_br_init(br: Vp8lBitReader&, pos: i64) {
    br.buf = 0;
    br.count = 0;
    br.pos = pos;
    br.overread = false;
}

fn vp8l_br_fill(br: Vp8lBitReader&, src: const u8[:]) {
    let src_len = src.len;
    while br.count <= 56 && br.pos >= 0 && br.pos < src_len {
        let b: u64 = src[br.pos];
        br.buf |= b << br.count;
        br.count += 8;
        br.pos += 1;
    }
}

fn vp8l_br_bits_left(br: const Vp8lBitReader&, src: const u8[:]) -> i64 {
    let rem_bytes = if br.pos >= 0 && br.pos < src.len { src.len - br.pos } else { 0 };
    let cnt: i64 = br.count;
    return cnt + rem_bytes * 8;
}

fn vp8l_br_read_bit(br: Vp8lBitReader&, src: const u8[:]) -> i32 {
    if br.count == 0 {
        vp8l_br_fill(br, src);
        if br.count == 0 {
            br.overread = true;
            return 0;
        }
    }
    let bit = (br.buf & 1) as! i32;
    br.buf >>= 1;
    br.count -= 1;
    return bit;
}

fn vp8l_br_read_bits(br: Vp8lBitReader&, src: const u8[:], n: i32) -> u32 {
    if n == 0 { return 0; }
    guard n > 0 && n <= 24 else {
        br.overread = true;
        return 0;
    }
    vp8l_br_fill(br, src);
    if br.count < n {
        br.overread = true;
        return 0;
    }
    let one:  u64 = 1;
    let mask: u64 = (one << n) - one;
    let val = (br.buf & mask) as! u32;
    br.buf >>= n;
    br.count -= n;
    return val;
}

fn vp8l_subsample_size(size: i64, bits: i32) -> i64 {
    guard bits >= 0 && bits <= 16 else { return size; }
    let one: i64 = 1;
    let add = (one << bits) - one;
    return (size + add) >> bits;
}

fn vp8l_add_pixels(a: u32, b: u32) -> u32 {
    let rb = ((a & 0x00FF00FF) + (b & 0x00FF00FF)) & 0x00FF00FF;
    let ag = (((a >> 8) & 0x00FF00FF) + ((b >> 8) & 0x00FF00FF)) & 0x00FF00FF;
    return rb | (ag << 8);
}

fn vp8l_avg2(a: u32, b: u32) -> u32 {
    return (a & b) + (((a ^ b) & 0xFEFEFEFE) >> 1);
}

fn vp8l_chan_i32(px: u32, sh: i64) -> i32 {
    return ((px >> sh) & 0xFF) as! i32;
}

fn vp8l_clamp_full(l: u32, t: u32, tl: u32) -> u32 {
    var out: u32 = 0;
    for k in 4 {
        let sh = k * 8;
        let v = vp8l_chan_i32(l, sh) + vp8l_chan_i32(t, sh) - vp8l_chan_i32(tl, sh);
        let c = clamp(v, 0, 255) as! u32;
        out |= c << sh;
    }
    return out;
}

fn vp8l_clamp_half(a: u32, tl: u32) -> u32 {
    var out: u32 = 0;
    for k in 4 {
        let sh = k * 8;
        let ac = vp8l_chan_i32(a, sh);
        let diff = ac - vp8l_chan_i32(tl, sh);
        let half = if diff >= 0 { diff >> 1 } else { -((-diff) >> 1) };
        let c = clamp(ac + half, 0, 255) as! u32;
        out |= c << sh;
    }
    return out;
}

fn vp8l_select(l: u32, t: u32, tl: u32) -> u32 {
    var pa: i32 = 0;
    var pb: i32 = 0;
    for k in 4 {
        let sh = k * 8;
        let lc = vp8l_chan_i32(l, sh);
        let tc = vp8l_chan_i32(t, sh);
        let tlc = vp8l_chan_i32(tl, sh);
        pa += abs(tc - tlc);
        pb += abs(lc - tlc);
    }
    if pa < pb { return l; }
    return t;
}

fn vp8l_predict_low(mode: u32, l: u32, t: u32, tl: u32, tr: u32) -> u32 {
    if mode == 0 { return 0xFF000000; }
    if mode == 1 { return l; }
    if mode == 2 { return t; }
    if mode == 3 { return tr; }
    if mode == 4 { return tl; }
    if mode == 5 { return vp8l_avg2(vp8l_avg2(l, tr), t); }
    return vp8l_avg2(l, tl);
}

fn vp8l_predict_high(mode: u32, l: u32, t: u32, tl: u32, tr: u32) -> u32 {
    if mode == 7 { return vp8l_avg2(l, t); }
    if mode == 8 { return vp8l_avg2(tl, t); }
    if mode == 9 { return vp8l_avg2(t, tr); }
    if mode == 10 { return vp8l_avg2(vp8l_avg2(l, tl), vp8l_avg2(t, tr)); }
    if mode == 11 { return vp8l_select(l, t, tl); }
    if mode == 12 { return vp8l_clamp_full(l, t, tl); }
    return vp8l_clamp_half(vp8l_avg2(l, t), tl);
}

fn vp8l_predict(mode: u32, l: u32, t: u32, tl: u32, tr: u32) -> u32 {
    if mode <= 6 { return vp8l_predict_low(mode, l, t, tl, tr); }
    return vp8l_predict_high(mode, l, t, tl, tr);
}

fn vp8l_i8_signed(v: u32) -> i32 {
    let b = (v & 0xFF) as! i32;
    return if b >= 128 { b - 256 } else { b };
}

fn vp8l_color_delta(t_s: i32, c: u32) -> i32 {
    let prod = t_s * vp8l_i8_signed(c);
    if prod >= 0 { return prod >> 5; }
    return -((-prod + 31) >> 5);
}

fn vp8l_reverse_bits(code: i32, bits: i32) -> i64 {
    var c = code;
    var rev: i64 = 0;
    for _ in bits {
        let lsb: i64 = c & 1;
        rev = (rev << 1) | lsb;
        c >>= 1;
    }
    return rev;
}

fn vp8l_check_kraft_sum(counts: const i32[:], max_bits: i32) -> bool {
    guard max_bits >= 1 && max_bits <= 15 && counts.len >= 16 else { return false; }
    var left: i32 = 1;
    for l in 1..(max_bits + 1) {
        left = (left << 1) - counts[l];
        if left < 0 { return false; }
    }
    return left == 0;
}

fn vp8l_count_code_lengths(
    code_lens: const i32[:],
    max_bits:  i32,
    counts:    i32[:],
) -> i32, i32, i32, bool {
    guard max_bits >= 1 && max_bits <= 15 && counts.len >= 16 else { return 0, 0, 0, false; }
    for i in 16 { counts[i] = 0; }
    var total:    i32 = 0;
    var last_sym: i32 = 0;
    var used_max: i32 = 0;
    for i in code_lens.len {
        let cl = code_lens[i];
        if cl == 0 { continue; }
        guard cl >= 1 && cl <= max_bits else { return 0, 0, 0, false; }
        counts[cl] += 1;
        total += 1;
        last_sym = i as! i32;
        if cl > used_max { used_max = cl; }
    }
    return total, last_sym, used_max, true;
}

fn vp8l_validate_huff_counts(
    code_lens: const i32[:],
    max_bits:  i32,
    counts:    i32[:],
) -> i32, i32, i32, bool {
    let total, last_sym, used_max, ok_counts = vp8l_count_code_lengths(code_lens, max_bits, counts);
    if !ok_counts || total == 0 { return 0, 0, 0, false; }
    if total == 1 { return 1, last_sym, used_max, true; }
    if !vp8l_check_kraft_sum(counts, max_bits) { return 0, 0, 0, false; }
    return total, last_sym, used_max, true;
}

fn vp8l_fill_lut_entry(luts: u32[:], lut_off: i64, sym: i64, cl: i32, code: i32) {
    guard cl >= 1 && cl <= VP8L_LUT_BITS else { return; }
    guard lut_off >= 0 && lut_off + VP8L_LUT_SIZE <= luts.len else { return; }
    let step:  i64 = 1 << cl;
    let cl_u:  u32 = cl as! u32;
    let sym_u: u32 = sym as! u32;
    let entry: u32 = (cl_u << 16) | sym_u;
    var k = vp8l_reverse_bits(code, cl);
    while k >= 0 && k < VP8L_LUT_SIZE {
        luts[lut_off + k] = entry;
        k += step;
    }
}

fn vp8l_init_huff_offsets(
    used_max:  i32,
    counts:    const i32[:],
    offsets:   i32[:],
    next_code: i32[:],
) {
    guard used_max >= 1 && used_max <= 15 && counts.len >= 16 &&
        offsets.len >= 16 && next_code.len >= 16 else {
        return;
    }
    var off:  i32 = 0;
    var code: i32 = 0;
    for l in 1..(used_max + 1) {
        offsets[l] = off;
        off += counts[l];
        code = (code + counts[l - 1]) << 1;
        next_code[l] = code;
    }
}

fn vp8l_populate_huff_tables(
    pool:      Vp8lHuffPool&,
    code_lens: const i32[:],
    used_max:  i32,
    counts:    const i32[:],
    sym_off:   i64,
    lut_off:   i64,
    total:     i64,
) -> bool {
    guard used_max >= 1 && used_max <= 15 && counts.len >= 16 else { return false; }
    guard sym_off >= 0 && sym_off + total <= pool.syms.len else { return false; }
    var offsets:   i32[16] = [0; 16];
    var next_code: i32[16] = [0; 16];
    vp8l_init_huff_offsets(used_max, counts, offsets[..], next_code[..]);
    let syms_s = pool.syms[..];
    let luts_s = pool.luts[..];
    for sym in code_lens.len {
        let cl = code_lens[sym];
        if cl == 0 { continue; }
        guard cl >= 1 && cl <= used_max else { return false; }
        let dst_off: i64 = offsets[cl];
        let dst = sym_off + dst_off;
        guard dst >= sym_off && dst < sym_off + total && dst < syms_s.len else { return false; }
        syms_s[dst] = sym as! u16;
        offsets[cl] += 1;
        let c = next_code[cl];
        next_code[cl] += 1;
        if cl <= VP8L_LUT_BITS {
            vp8l_fill_lut_entry(luts_s, lut_off, sym, cl, c);
        }
    }
    return true;
}

fn vp8l_build_huff_table(
    pool:      Vp8lHuffPool&,
    code_lens: const i32[:],
    max_bits:  i32,
) -> i64, VideoError {
    var desc = Vp8lHuffDesc { .. };
    let total, last_sym, used_max, ok_cnt = vp8l_validate_huff_counts(
        code_lens, max_bits, desc.counts[..],
    );
    if !ok_cnt { return -1, VideoError.CorruptedBitstream; }
    let desc_idx = pool.descs.len;
    if total == 1 {
        desc.kind = VP8L_HUFF_SINGLE;
        desc.sym0 = last_sym as! u16;
        pool.descs.push(desc);
        return desc_idx, VideoError.Ok;
    }

    let sym_off = pool.syms.len;
    let total_i64: i64 = total;
    for _ in total_i64 { pool.syms.push(0); }
    let lut_off = pool.luts.len;
    for _ in VP8L_LUT_SIZE { pool.luts.push(VP8L_LUT_SLOW); }

    if !vp8l_populate_huff_tables(pool, code_lens, used_max, desc.counts[..], sym_off, lut_off, total_i64) {
        return -1, VideoError.CorruptedBitstream;
    }

    desc.kind = VP8L_HUFF_NORMAL;
    desc.max_bits = used_max;
    desc.lut_off = lut_off;
    desc.sym_off = sym_off;
    pool.descs.push(desc);
    return desc_idx, VideoError.Ok;
}

fn vp8l_decode_sym_slow(
    br:       Vp8lBitReader&,
    src:      const u8[:],
    pool:     const Vp8lHuffPool&,
    desc_idx: i64,
) -> i32 {
    guard desc_idx >= 0 && desc_idx < pool.descs.len else { return -1; }
    let max_bits = pool.descs[desc_idx].max_bits;
    guard max_bits >= 1 && max_bits <= 15 else { return -1; }
    var code:  i32 = 0;
    var first: i32 = 0;
    var index: i32 = 0;
    for len in 1..(max_bits + 1) {
        let b = vp8l_br_read_bit(br, src);
        if br.overread { return -1; }
        code = (code << 1) | b;
        let cnt = pool.descs[desc_idx].counts[len];
        let diff = code - first;
        if diff >= 0 && diff < cnt {
            let off: i64 = index + diff;
            let si = pool.descs[desc_idx].sym_off + off;
            guard si >= 0 && si < pool.syms.len else { return -1; }
            let sym: i32 = pool.syms[si];
            return sym;
        }
        index += cnt;
        first = (first + cnt) << 1;
    }
    return -1;
}

fn vp8l_decode_sym(
    br:       Vp8lBitReader&,
    src:      const u8[:],
    pool:     const Vp8lHuffPool&,
    desc_idx: i64,
) -> i32 {
    guard desc_idx >= 0 && desc_idx < pool.descs.len else { return -1; }
    let kind = pool.descs[desc_idx].kind;
    if kind == VP8L_HUFF_SINGLE {
        let s: i32 = pool.descs[desc_idx].sym0;
        return s;
    }
    if kind == VP8L_HUFF_PAIR {
        let b = vp8l_br_read_bit(br, src);
        if br.overread { return -1; }
        let s: i32 = if b == 0 { pool.descs[desc_idx].sym0 } else { pool.descs[desc_idx].sym1 };
        return s;
    }
    vp8l_br_fill(br, src);
    let lut_idx = pool.descs[desc_idx].lut_off + ((br.buf & 0xFF) as! i64);
    guard lut_idx >= 0 && lut_idx < pool.luts.len else { return -1; }
    let entry = pool.luts[lut_idx];
    if entry < VP8L_LUT_SLOW {
        let bits_used = (entry >> 16) as! i32;
        if br.count < bits_used {
            br.overread = true;
            return -1;
        }
        br.buf >>= bits_used;
        br.count -= bits_used;
        return (entry & 0xFFFF) as! i32;
    }
    return vp8l_decode_sym_slow(br, src, pool, desc_idx);
}

fn vp8l_read_cl_repeat(
    br:       Vp8lBitReader&,
    src:      const u8[:],
    sym:      i32,
    prev:     i32,
    out_lens: i32[:],
    pos:      i64&,
) -> VideoError {
    var val: i32 = 0;
    var rep: i64 = 0;
    if sym == 16 {
        val = prev;
        rep = (vp8l_br_read_bits(br, src, 2) as! i64) + 3;
    } else if sym == 17 {
        rep = (vp8l_br_read_bits(br, src, 3) as! i64) + 3;
    } else {
        rep = (vp8l_br_read_bits(br, src, 7) as! i64) + 11;
    }
    let p = pos;
    guard !br.overread && p >= 0 && rep > 0 && p + rep <= out_lens.len else {
        return VideoError.CorruptedBitstream;
    }
    for k in rep { out_lens[p + k] = val; }
    pos = p + rep;
    return VideoError.Ok;
}

fn vp8l_read_cl_step(
    br:          Vp8lBitReader&,
    src:         const u8[:],
    pool:        const Vp8lHuffPool&,
    cl_desc_idx: i64,
    out_lens:    i32[:],
    prev:        i32&,
    pos:         i64&,
) -> VideoError {
    let sym = vp8l_decode_sym(br, src, pool, cl_desc_idx);
    if sym < 0 || sym > 18 { return VideoError.CorruptedBitstream; }
    if sym >= 16 {
        return vp8l_read_cl_repeat(br, src, sym, prev, out_lens, pos);
    }
    let p = pos;
    guard p >= 0 && p < out_lens.len else {
        return VideoError.CorruptedBitstream;
    }
    out_lens[p] = sym;
    if sym != 0 { prev = sym; }
    pos = p + 1;
    return VideoError.Ok;
}

fn vp8l_read_code_lengths(
    br:          Vp8lBitReader&,
    src:         const u8[:],
    pool:        const Vp8lHuffPool&,
    cl_desc_idx: i64,
    out_lens:    i32[:],
    max_sym:     i64,
) -> VideoError {
    guard max_sym >= 0 && max_sym <= out_lens.len else { return VideoError.CorruptedBitstream; }
    var prev: i32 = 8;
    var i:    i64 = 0;
    var rem:  i64 = max_sym;
    let n = out_lens.len;
    while rem > 0 && i < n {
        rem -= 1;
        let err = vp8l_read_cl_step(br, src, pool, cl_desc_idx, out_lens, prev, i);
        if !ok(err) { return err; }
    }
    return VideoError.Ok;
}

fn vp8l_read_simple_huff(
    br:            Vp8lBitReader&,
    src:           const u8[:],
    pool:          Vp8lHuffPool&,
    alphabet_size: i32,
) -> i64, VideoError {
    let num_m1 = vp8l_br_read_bit(br, src);
    let is_8b = vp8l_br_read_bit(br, src);
    let s0 = vp8l_br_read_bits(br, src, if is_8b != 0 { 8 } else { 1 }) as! i32;
    if br.overread || s0 < 0 || s0 >= alphabet_size {
        return -1, VideoError.CorruptedBitstream;
    }
    var desc = Vp8lHuffDesc { .. };
    let idx = pool.descs.len;
    if num_m1 == 0 {
        desc.kind = VP8L_HUFF_SINGLE;
        desc.sym0 = s0 as! u16;
        pool.descs.push(desc);
        return idx, VideoError.Ok;
    }
    let s1 = vp8l_br_read_bits(br, src, 8) as! i32;
    if br.overread || s1 < 0 || s1 >= alphabet_size {
        return -1, VideoError.CorruptedBitstream;
    }
    if s0 == s1 {
        desc.kind = VP8L_HUFF_SINGLE;
        desc.sym0 = s0 as! u16;
    } else {
        desc.kind = VP8L_HUFF_PAIR;
        desc.sym0 = min(s0, s1) as! u16;
        desc.sym1 = max(s0, s1) as! u16;
    }
    pool.descs.push(desc);
    return idx, VideoError.Ok;
}

fn vp8l_read_normal_huff(
    br:            Vp8lBitReader&,
    src:           const u8[:],
    pool:          Vp8lHuffPool&,
    alphabet_size: i32,
) -> i64, VideoError {
    let num_cl: i64 = (vp8l_br_read_bits(br, src, 4) as! i64) + 4;
    if br.overread || num_cl > VP8L_CODE_LEN_CODES { return -1, VideoError.CorruptedBitstream; }
    var cl_lens: i32[19] = [0; 19];
    for i in num_cl {
        let ord: i64 = VP8L_CODE_LEN_ORDER[i];
        guard ord >= 0 && ord < 19 else { return -1, VideoError.CorruptedBitstream; }
        cl_lens[ord] = vp8l_br_read_bits(br, src, 3) as! i32;
        if br.overread { return -1, VideoError.CorruptedBitstream; }
    }
    let cl_idx, cl_err = vp8l_build_huff_table(pool, cl_lens[..], 7);
    if !ok(cl_err) { return -1, cl_err; }

    var max_sym: i64 = alphabet_size;
    if vp8l_br_read_bit(br, src) != 0 {
        let len_nbits = 2 + 2 * (vp8l_br_read_bits(br, src, 3) as! i32);
        max_sym = 2 + (vp8l_br_read_bits(br, src, len_nbits) as! i64);
    }
    let alpha_i64: i64 = alphabet_size;
    if br.overread || max_sym > alpha_i64 { return -1, VideoError.CorruptedBitstream; }

    var lens: i32[>..] = [];
    lens.resize(alpha_i64, 0);
    let r_err = vp8l_read_code_lengths(br, src, pool, cl_idx, lens[..], max_sym);
    if !ok(r_err) { return -1, r_err; }
    return vp8l_build_huff_table(pool, lens[..], 15);
}

fn vp8l_read_huff_tree(
    br:            Vp8lBitReader&,
    src:           const u8[:],
    pool:          Vp8lHuffPool&,
    alphabet_size: i32,
) -> i64, VideoError {
    let is_simple = vp8l_br_read_bit(br, src);
    if br.overread { return -1, VideoError.CorruptedBitstream; }
    if is_simple != 0 {
        return vp8l_read_simple_huff(br, src, pool, alphabet_size);
    }
    return vp8l_read_normal_huff(br, src, pool, alphabet_size);
}

fn vp8l_read_huff_group(
    br:         Vp8lBitReader&,
    src:        const u8[:],
    pool:       Vp8lHuffPool&,
    cache_size: i32,
) -> VideoError {
    let g_alpha = VP8L_NUM_LIT_CODES + VP8L_NUM_LEN_CODES + cache_size;
    let g_idx, g_err = vp8l_read_huff_tree(br, src, pool, g_alpha);
    if !ok(g_err) { return g_err; }
    let r_idx, r_err = vp8l_read_huff_tree(br, src, pool, VP8L_NUM_LIT_CODES);
    if !ok(r_err) { return r_err; }
    let b_idx, b_err = vp8l_read_huff_tree(br, src, pool, VP8L_NUM_LIT_CODES);
    if !ok(b_err) { return b_err; }
    let a_idx, a_err = vp8l_read_huff_tree(br, src, pool, VP8L_NUM_LIT_CODES);
    if !ok(a_err) { return a_err; }
    let d_idx, d_err = vp8l_read_huff_tree(br, src, pool, VP8L_NUM_DIST_CODES);
    if !ok(d_err) { return d_err; }
    pool.groups.push(Vp8lHuffGroup {
        green: g_idx,
        red:   r_idx,
        blue:  b_idx,
        alpha: a_idx,
        dist:  d_idx,
    });
    return VideoError.Ok;
}

fn vp8l_read_prefix_val(br: Vp8lBitReader&, src: const u8[:], prefix: i32) -> i32 {
    if prefix < 0 { return -1; }
    if prefix < 4 { return prefix + 1; }
    let extra = (prefix - 2) >> 1;
    let offset = (2 + (prefix & 1)) << extra;
    let bits = vp8l_br_read_bits(br, src, extra) as! i32;
    if br.overread { return -1; }
    return offset + bits + 1;
}

fn vp8l_plane_code_to_dist(width: i64, dist_code: i32) -> i64 {
    if dist_code > 120 {
        let d: i64 = dist_code - 120;
        return d;
    }
    guard dist_code >= 1 && dist_code <= 120 else { return 1; }
    let idx: i64 = dist_code - 1;
    let dx:  i64 = VP8L_DIST_DX[idx];
    let dy:  i64 = VP8L_DIST_DY[idx];
    let d = dx + dy * width;
    return if d < 1 { 1 } else { d };
}

fn vp8l_cache_hash(argb: u32, cache_bits: i32) -> i64 {
    let shift = (32 - cache_bits) as! u32;
    let h: i64 = (VP8L_COLOR_CACHE_MUL * argb) >> shift;
    return h;
}

fn vp8l_decode_literal(
    br:         Vp8lBitReader&,
    src:        const u8[:],
    pool:       const Vp8lHuffPool&,
    grp:        const Vp8lHuffGroup&,
    green:      i32,
    cache_bits: i32,
    cache:      u32[:],
) -> u32, VideoError {
    let r = vp8l_decode_sym(br, src, pool, grp.red);
    let b = vp8l_decode_sym(br, src, pool, grp.blue);
    let a = vp8l_decode_sym(br, src, pool, grp.alpha);
    if r < 0 || b < 0 || a < 0 { return 0, VideoError.CorruptedBitstream; }
    let au: u32 = a as! u32;
    let ru: u32 = r as! u32;
    let gu: u32 = green as! u32;
    let bu: u32 = b as! u32;
    let px: u32 = (au << 24) | (ru << 16) | (gu << 8) | bu;
    if cache_bits > 0 {
        let ci = vp8l_cache_hash(px, cache_bits);
        guard ci >= 0 && ci < cache.len else { return 0, VideoError.CorruptedBitstream; }
        cache[ci] = px;
    }
    return px, VideoError.Ok;
}

fn vp8l_decode_lz77(
    br:         Vp8lBitReader&,
    src:        const u8[:],
    pool:       const Vp8lHuffPool&,
    grp:        const Vp8lHuffGroup&,
    green:      i32,
    width:      i64,
    pos:        i64,
    cache_bits: i32,
    cache:      u32[:],
    out_argb:   u32[:],
) -> i64, VideoError {
    let len_i32 = vp8l_read_prefix_val(br, src, green - VP8L_NUM_LIT_CODES);
    if len_i32 <= 0 { return 0, VideoError.CorruptedBitstream; }
    let dist_sym = vp8l_decode_sym(br, src, pool, grp.dist);
    if dist_sym < 0 || dist_sym >= VP8L_NUM_DIST_CODES {
        return 0, VideoError.CorruptedBitstream;
    }
    let dist_code = vp8l_read_prefix_val(br, src, dist_sym);
    if dist_code <= 0 { return 0, VideoError.CorruptedBitstream; }
    let dist = vp8l_plane_code_to_dist(width, dist_code);
    let len: i64 = len_i32;
    let src_start = pos - dist;
    guard dist >= 1 && src_start >= 0 && pos >= 0 &&
        pos + len <= out_argb.len && src_start + len <= out_argb.len else {
        return 0, VideoError.CorruptedBitstream;
    }
    for k in len {
        let px = out_argb[src_start + k];
        out_argb[pos + k] = px;
        if cache_bits > 0 {
            let ci = vp8l_cache_hash(px, cache_bits);
            guard ci >= 0 && ci < cache.len else { return 0, VideoError.CorruptedBitstream; }
            cache[ci] = px;
        }
    }
    return len, VideoError.Ok;
}

fn vp8l_lookup_meta_group(
    state:     const Vp8lState&,
    x:         i64,
    y:         i64,
    huff_bits: i32,
    huff_w:    i64,
    num_grps:  i64,
) -> i64 {
    let ty = y >> huff_bits;
    let tx = x >> huff_bits;
    let tidx = ty * huff_w + tx;
    guard tidx >= 0 && tidx < state.huff_image.len else { return -1; }
    let g: i64 = (state.huff_image[tidx] >> 8) & 0xFFFF;
    if g < 0 || g >= num_grps { return -1; }
    return g;
}

fn vp8l_decode_pixel_step(
    br:         Vp8lBitReader&,
    src:        const u8[:],
    pool:       const Vp8lHuffPool&,
    grp:        const Vp8lHuffGroup&,
    width:      i64,
    cache_bits: i32,
    cache_s:    u32[:],
    out_argb:   u32[:],
    pos:        i64&,
    x:          i64&,
    y:          i64&,
) -> VideoError {
    let green = vp8l_decode_sym(br, src, pool, grp.green);
    if green < 0 { return VideoError.CorruptedBitstream; }
    let p = pos;
    guard p >= 0 && p < out_argb.len else { return VideoError.CorruptedBitstream; }
    if green < VP8L_NUM_LIT_CODES {
        let px, err = vp8l_decode_literal(br, src, pool, grp, green, cache_bits, cache_s);
        if !ok(err) { return err; }
        out_argb[p] = px;
        pos = p + 1;
        x += 1;
        if x == width {
            x = 0;
            y += 1;
        }
        return VideoError.Ok;
    }
    if green < VP8L_NUM_LIT_CODES + VP8L_NUM_LEN_CODES {
        let len, err = vp8l_decode_lz77(
            br, src, pool, grp, green, width, p, cache_bits, cache_s, out_argb,
        );
        if !ok(err) { return err; }
        let next_p = p + len;
        pos = next_p;
        y = next_p / width;
        x = next_p - y * width;
        return VideoError.Ok;
    }
    let ci: i64 = green - VP8L_NUM_LIT_CODES - VP8L_NUM_LEN_CODES;
    guard ci >= 0 && ci < cache_s.len else { return VideoError.CorruptedBitstream; }
    out_argb[p] = cache_s[ci];
    pos = p + 1;
    x += 1;
    if x == width {
        x = 0;
        y += 1;
    }
    return VideoError.Ok;
}

fn vp8l_decode_pixel_loop(
    br:         Vp8lBitReader&,
    src:        const u8[:],
    state:      Vp8lState&,
    pool:       const Vp8lHuffPool&,
    width:      i64,
    height:     i64,
    use_meta:   bool,
    huff_bits:  i32,
    huff_w:     i64,
    cache_bits: i32,
    out_argb:   u32[:],
) -> VideoError {
    let total = width * height;
    let num_grps = pool.groups.len;
    guard width > 0 && height > 0 && total == out_argb.len && num_grps >= 1 else {
        return VideoError.CorruptedBitstream;
    }
    let cache_s = state.cache[..];
    var pos: i64 = 0;
    var x:   i64 = 0;
    var y:   i64 = 0;
    while pos < total {
        var g_idx: i64 = 0;
        if use_meta {
            g_idx = vp8l_lookup_meta_group(state, x, y, huff_bits, huff_w, num_grps);
            if g_idx < 0 { return VideoError.CorruptedBitstream; }
        }
        guard g_idx >= 0 && g_idx < pool.groups.len else { return VideoError.CorruptedBitstream; }
        let grp = pool.groups[g_idx];
        let err = vp8l_decode_pixel_step(
            br, src, pool, grp, width, cache_bits, cache_s, out_argb, pos, x, y,
        );
        if !ok(err) { return err; }
    }
    return VideoError.Ok;
}

fn vp8l_inv_predictor_row(
    cur:        u32[:],
    prev:       const u32[:],
    w:          i64,
    y:          i64,
    t:          const Vp8lTransform&,
    trans_data: const u32[:],
) -> VideoError {
    guard w >= 1 && cur.len == w && prev.len == w else { return VideoError.CorruptedBitstream; }
    cur[0] = vp8l_add_pixels(cur[0], prev[0]);
    let ty = y >> t.bits;
    guard ty >= 0 && ty < t.sub_h && t.data_off >= 0 else { return VideoError.CorruptedBitstream; }
    let tile_row = t.data_off + ty * t.sub_w;
    for x in 1..w {
        let tx = x >> t.bits;
        guard tx >= 0 && tx < t.sub_w else { return VideoError.CorruptedBitstream; }
        let ti = tile_row + tx;
        guard ti >= 0 && ti < trans_data.len else { return VideoError.CorruptedBitstream; }
        let mode = (trans_data[ti] >> 8) & 0xFF;
        if mode > 13 { return VideoError.CorruptedBitstream; }
        let tr = if x + 1 < w { prev[x + 1] } else { cur[0] };
        let pred = vp8l_predict(mode, cur[x - 1], prev[x], prev[x - 1], tr);
        cur[x] = vp8l_add_pixels(cur[x], pred);
    }
    return VideoError.Ok;
}

fn vp8l_inv_predictor(
    argb:       u32[:],
    w:          i64,
    h:          i64,
    t:          const Vp8lTransform&,
    trans_data: const u32[:],
) -> VideoError {
    guard w > 0 && h > 0 && w * h == argb.len else { return VideoError.CorruptedBitstream; }
    argb[0] = vp8l_add_pixels(argb[0], 0xFF000000);
    for x in 1..w { argb[x] = vp8l_add_pixels(argb[x], argb[x - 1]); }
    for y in 1..h {
        let row_off = y * w;
        guard row_off >= w && row_off + w <= argb.len else { return VideoError.CorruptedBitstream; }
        let err = vp8l_inv_predictor_row(
            argb[row_off..(row_off + w)],
            argb[(row_off - w)..row_off],
            w,
            y,
            t,
            trans_data,
        );
        if !ok(err) { return err; }
    }
    return VideoError.Ok;
}

fn vp8l_inv_color_row(
    row:      u32[:],
    w:        i64,
    bits:     i32,
    tile_row: const u32[:],
) -> VideoError {
    guard w > 0 && row.len == w && tile_row.len > 0 else { return VideoError.CorruptedBitstream; }
    for x in w {
        let tx = x >> bits;
        guard tx >= 0 && tx < tile_row.len else { return VideoError.CorruptedBitstream; }
        let m = tile_row[tx];
        let g2r = vp8l_i8_signed(m);
        let g2b = vp8l_i8_signed(m >> 8);
        let r2b = vp8l_i8_signed(m >> 16);
        let px = row[x];
        let g = (px >> 8) & 0xFF;
        let r_in = ((px >> 16) & 0xFF) as! i32;
        let b_in = (px & 0xFF) as! i32;
        let tmp_r = ((r_in + vp8l_color_delta(g2r, g)) & 0xFF) as! u32;
        let d_b = vp8l_color_delta(g2b, g) + vp8l_color_delta(r2b, tmp_r);
        let tmp_b = ((b_in + d_b) & 0xFF) as! u32;
        row[x] = (px & 0xFF00FF00) | (tmp_r << 16) | tmp_b;
    }
    return VideoError.Ok;
}

fn vp8l_inv_color_tile_row(
    argb:       u32[:],
    w:          i64,
    y:          i64,
    t:          const Vp8lTransform&,
    trans_data: const u32[:],
) -> VideoError {
    let ty = y >> t.bits;
    guard ty >= 0 && ty < t.sub_h else { return VideoError.CorruptedBitstream; }
    let t_start = t.data_off + ty * t.sub_w;
    let t_end = t_start + t.sub_w;
    let p_start = y * w;
    let p_end = p_start + w;
    guard t_start >= 0 && t_start <= t_end && t_end <= trans_data.len else {
        return VideoError.CorruptedBitstream;
    }
    guard p_start >= 0 && p_start <= p_end && p_end <= argb.len else {
        return VideoError.CorruptedBitstream;
    }
    return vp8l_inv_color_row(argb[p_start..p_end], w, t.bits, trans_data[t_start..t_end]);
}

fn vp8l_inv_color(
    argb:       u32[:],
    w:          i64,
    h:          i64,
    t:          const Vp8lTransform&,
    trans_data: const u32[:],
) -> VideoError {
    guard w > 0 && h > 0 && w * h == argb.len else { return VideoError.CorruptedBitstream; }
    guard t.data_off >= 0 && t.sub_w > 0 && t.sub_h > 0 else {
        return VideoError.CorruptedBitstream;
    }
    for y in h {
        let err = vp8l_inv_color_tile_row(argb, w, y, t, trans_data);
        if !ok(err) { return err; }
    }
    return VideoError.Ok;
}

fn vp8l_inv_subtract_green(argb: u32[:], w: i64, h: i64) -> VideoError {
    let total = w * h;
    guard w > 0 && h > 0 && total == argb.len else { return VideoError.CorruptedBitstream; }
    for i in total {
        let px = argb[i];
        let g = (px >> 8) & 0xFF;
        let r = ((px >> 16) + g) & 0xFF;
        let b = (px + g) & 0xFF;
        argb[i] = (px & 0xFF00FF00) | (r << 16) | b;
    }
    return VideoError.Ok;
}

fn vp8l_unpack_indexed_rows(
    s:        u32[:],
    orig_w:   i64,
    packed_w: i64,
    h:        i64,
    wb:       i32,
    palette:  const u32[:],
) -> VideoError {
    guard orig_w > 0 && packed_w > 0 && h > 0 && wb >= 1 && wb <= 3 && palette.len >= 256 else {
        return VideoError.CorruptedBitstream;
    }
    guard s.len == orig_w * h else { return VideoError.CorruptedBitstream; }
    let bpp = 8 >> wb;
    let pmask: u32 = ((1 << bpp) - 1) as! u32;
    let sub_mask = (1 << wb) - 1;
    for ry in h {
        let y = h - 1 - ry;
        let dst_row = y * orig_w;
        let src_row = y * packed_w;
        for rx in orig_w {
            let x = orig_w - 1 - rx;
            let src_i = src_row + (x >> wb);
            let dst_i = dst_row + x;
            guard src_i >= 0 && src_i < s.len && dst_i >= 0 && dst_i < s.len else {
                return VideoError.CorruptedBitstream;
            }
            let sub_idx = (x & sub_mask) as! i32;
            let idx: i64 = ((s[src_i] >> 8) >> (sub_idx * bpp)) & pmask;
            s[dst_i] = palette[idx & 255];
        }
    }
    return VideoError.Ok;
}

fn vp8l_inv_color_indexing(
    argb:    u32[>..]&,
    h:       i64,
    t:       const Vp8lTransform&,
    palette: const u32[:],
) -> VideoError {
    let orig_w = t.xsize;
    let packed_w = t.sub_w;
    let wb = t.bits;
    guard orig_w > 0 && packed_w > 0 && h > 0 && palette.len >= 256 else {
        return VideoError.CorruptedBitstream;
    }
    guard wb >= 0 && wb <= 3 && argb.len == packed_w * h else {
        return VideoError.CorruptedBitstream;
    }
    let orig_total = orig_w * h;
    if wb == 0 {
        for i in orig_total {
            let idx: i64 = (argb[i] >> 8) & 0xFF;
            argb[i] = palette[idx & 255];
        }
        return VideoError.Ok;
    }
    for _ in (orig_total - argb.len) { argb.push(0); }
    return vp8l_unpack_indexed_rows(argb[..], orig_w, packed_w, h, wb, palette);
}

fn vp8l_apply_transforms(state: const Vp8lState&, h: i64, argb: u32[>..]&) -> VideoError {
    var i: i32 = state.num_transforms - 1;
    while i >= 0 {
        guard i < 4 else { return VideoError.CorruptedBitstream; }
        let t = state.transforms[i];
        var err = VideoError.Ok;
        if t.kind == VP8L_TRANS_PREDICTOR {
            err = vp8l_inv_predictor(argb[..], t.xsize, h, t, state.trans_data[..]);
        } else if t.kind == VP8L_TRANS_COLOR {
            err = vp8l_inv_color(argb[..], t.xsize, h, t, state.trans_data[..]);
        } else if t.kind == VP8L_TRANS_SUBTRACT_GREEN {
            err = vp8l_inv_subtract_green(argb[..], t.xsize, h);
        } else {
            err = vp8l_inv_color_indexing(argb, h, t, state.palette[..]);
        }
        if !ok(err) { return err; }
        i -= 1;
    }
    return VideoError.Ok;
}

fn vp8l_read_color_cache(
    br:    Vp8lBitReader&,
    src:   const u8[:],
    state: Vp8lState&,
) -> i32, VideoError {
    state.cache.clear();
    let use_cache = vp8l_br_read_bit(br, src);
    if br.overread { return 0, VideoError.CorruptedBitstream; }
    if use_cache == 0 { return 0, VideoError.Ok; }
    let bits = vp8l_br_read_bits(br, src, 4) as! i32;
    if br.overread || bits < 1 || bits > VP8L_MAX_CACHE_BITS {
        return 0, VideoError.CorruptedBitstream;
    }
    let sz: i64 = 1 << bits;
    state.cache.resize(sz, 0);
    return bits, VideoError.Ok;
}

fn vp8l_read_subimage(
    br:       Vp8lBitReader&,
    src:      const u8[:],
    width:    i64,
    height:   i64,
    out_argb: u32[>..]&,
) -> VideoError {
    out_argb.clear();
    guard width > 0 && height > 0 && width * height <= MAX_VIDEO_PIXELS else {
        return VideoError.InvalidDimensions;
    }
    var state = Vp8lState { .. };
    let cache_bits, c_err = vp8l_read_color_cache(br, src, state);
    if !ok(c_err) { return c_err; }

    var pool = Vp8lHuffPool { .. };
    let cache_sz: i32 = if cache_bits > 0 { 1 << cache_bits } else { 0 };
    let g_err = vp8l_read_huff_group(br, src, pool, cache_sz);
    if !ok(g_err) { return g_err; }

    out_argb.resize(width * height, 0);
    return vp8l_decode_pixel_loop(
        br, src, state, pool, width, height, false, 0, 0, cache_bits, out_argb[..],
    );
}

fn vp8l_read_palette_transform(
    br:    Vp8lBitReader&,
    src:   const u8[:],
    cur_w: i64&,
    state: Vp8lState&,
    t:     Vp8lTransform&,
) -> VideoError {
    let pal_sz: i64 = (vp8l_br_read_bits(br, src, 8) as! i64) + 1;
    if br.overread || pal_sz < 1 || pal_sz > 256 { return VideoError.CorruptedBitstream; }
    var pal_tmp: u32[>..] = [];
    let err = vp8l_read_subimage(br, src, pal_sz, 1, pal_tmp);
    if !ok(err) { return err; }
    guard pal_tmp.len == pal_sz else { return VideoError.CorruptedBitstream; }
    for i in 256 { state.palette[i] = 0; }
    state.palette[0] = pal_tmp[0];
    for i in 1..pal_sz {
        state.palette[i] = vp8l_add_pixels(pal_tmp[i], state.palette[i - 1]);
    }
    var wb: i32 = 0;
    if pal_sz <= 2 { wb = 3; } else if pal_sz <= 4 { wb = 2; } else if pal_sz <= 16 { wb = 1; }
    let packed_w = vp8l_subsample_size(cur_w, wb);
    t.xsize = cur_w;
    t.sub_w = packed_w;
    t.bits = wb;
    t.palette_sz = pal_sz;
    cur_w = packed_w;
    return VideoError.Ok;
}

fn vp8l_read_one_transform(
    br:     Vp8lBitReader&,
    src:    const u8[:],
    kind:   i32,
    height: i64,
    cur_w:  i64&,
    state:  Vp8lState&,
    t:      Vp8lTransform&,
) -> VideoError {
    t.kind = kind;
    t.xsize = cur_w;
    if kind == VP8L_TRANS_PREDICTOR || kind == VP8L_TRANS_COLOR {
        let bits = (vp8l_br_read_bits(br, src, 3) as! i32) + 2;
        if br.overread { return VideoError.CorruptedBitstream; }
        let sub_w = vp8l_subsample_size(cur_w, bits);
        let sub_h = vp8l_subsample_size(height, bits);
        var sub_img: u32[>..] = [];
        let err = vp8l_read_subimage(br, src, sub_w, sub_h, sub_img);
        if !ok(err) { return err; }
        t.bits = bits;
        t.sub_w = sub_w;
        t.sub_h = sub_h;
        t.data_off = state.trans_data.len;
        t.data_len = sub_img.len;
        state.trans_data.append(sub_img[..]);
        return VideoError.Ok;
    }
    if kind == VP8L_TRANS_COLOR_INDEXING {
        return vp8l_read_palette_transform(br, src, cur_w, state, t);
    }
    return VideoError.Ok;
}

fn vp8l_read_transforms(
    br:     Vp8lBitReader&,
    src:    const u8[:],
    width:  i64,
    height: i64,
    state:  Vp8lState&,
) -> i64, VideoError {
    var seen:  bool[4] = [false; 4];
    var cur_w: i64     = width;
    state.num_transforms = 0;
    state.trans_data.clear();
    while vp8l_br_read_bit(br, src) != 0 {
        if br.overread { return 0, VideoError.CorruptedBitstream; }
        let kind = vp8l_br_read_bits(br, src, 2) as! i32;
        if br.overread || kind < 0 || kind > 3 || seen[kind] {
            return 0, VideoError.CorruptedBitstream;
        }
        seen[kind] = true;
        guard state.num_transforms >= 0 && state.num_transforms < 4 else {
            return 0, VideoError.CorruptedBitstream;
        }
        var t = Vp8lTransform { .. };
        let err = vp8l_read_one_transform(br, src, kind, height, cur_w, state, t);
        if !ok(err) { return 0, err; }
        state.transforms[state.num_transforms] = t;
        state.num_transforms += 1;
    }
    if br.overread { return 0, VideoError.CorruptedBitstream; }
    return cur_w, VideoError.Ok;
}

fn vp8l_read_meta_prefix(
    br:     Vp8lBitReader&,
    src:    const u8[:],
    cur_w:  i64,
    height: i64,
    state:  Vp8lState&,
) -> bool, i32, i64, i64, VideoError {
    let use_meta = vp8l_br_read_bit(br, src);
    if br.overread { return false, 0, 0, 0, VideoError.CorruptedBitstream; }
    if use_meta == 0 { return false, 0, 0, 1, VideoError.Ok; }
    let huff_bits = (vp8l_br_read_bits(br, src, 3) as! i32) + 2;
    if br.overread { return false, 0, 0, 0, VideoError.CorruptedBitstream; }
    let huff_w = vp8l_subsample_size(cur_w, huff_bits);
    let huff_h = vp8l_subsample_size(height, huff_bits);
    let err = vp8l_read_subimage(br, src, huff_w, huff_h, state.huff_image);
    if !ok(err) { return false, 0, 0, 0, err; }
    var max_grp: i64 = 0;
    for i in state.huff_image.len {
        let g: i64 = (state.huff_image[i] >> 8) & 0xFFFF;
        if g > max_grp { max_grp = g; }
    }
    let num_groups = max_grp + 1;
    if num_groups * 20 > vp8l_br_bits_left(br, src) {
        return false, 0, 0, 0, VideoError.CorruptedBitstream;
    }
    return true, huff_bits, huff_w, num_groups, VideoError.Ok;
}

fn vp8l_read_top_image(
    br:       Vp8lBitReader&,
    src:      const u8[:],
    width:    i64,
    height:   i64,
    out_argb: u32[>..]&,
) -> VideoError {
    out_argb.clear();
    guard width > 0 && height > 0 && width * height <= MAX_VIDEO_PIXELS else {
        return VideoError.InvalidDimensions;
    }
    var state = Vp8lState { .. };
    let cur_w, t_err = vp8l_read_transforms(br, src, width, height, state);
    if !ok(t_err) { return t_err; }
    let cache_bits, c_err = vp8l_read_color_cache(br, src, state);
    if !ok(c_err) { return c_err; }
    let use_meta, huff_bits, huff_w, num_groups, m_err = vp8l_read_meta_prefix(
        br, src, cur_w, height, state,
    );
    if !ok(m_err) { return m_err; }

    var pool = Vp8lHuffPool { .. };
    let cache_sz: i32 = if cache_bits > 0 { 1 << cache_bits } else { 0 };
    for _ in num_groups {
        let g_err = vp8l_read_huff_group(br, src, pool, cache_sz);
        if !ok(g_err) { return g_err; }
    }

    out_argb.resize(cur_w * height, 0);
    let p_err = vp8l_decode_pixel_loop(
        br, src, state, pool, cur_w, height, use_meta, huff_bits, huff_w, cache_bits, out_argb[..],
    );
    if !ok(p_err) { return p_err; }
    return vp8l_apply_transforms(state, height, out_argb);
}

fn vp8l_parse_header(data: const u8[:]) -> i64, i64, VideoError {
    guard data.len >= 5 else { return 0, 0, VideoError.InvalidHeader; }
    guard data[0] == VP8L_SIGNATURE else { return 0, 0, VideoError.InvalidHeader; }
    let b1:   u32 = data[1];
    let b2:   u32 = data[2];
    let b3:   u32 = data[3];
    let b4:   u32 = data[4];
    let word: u32 = b1 | (b2 << 8) | (b3 << 16) | (b4 << 24);
    let version = (word >> 29) & 7;
    if version != 0 { return 0, 0, VideoError.InvalidHeader; }
    let w: i64 = (word & 0x3FFF) + 1;
    let h: i64 = ((word >> 14) & 0x3FFF) + 1;
    guard w > 0 && h > 0 && w <= MAX_VIDEO_WIDTH && h <= MAX_VIDEO_HEIGHT &&
        w * h <= MAX_VIDEO_PIXELS else {
        return 0, 0, VideoError.InvalidDimensions;
    }
    return w, h, VideoError.Ok;
}

// Decodes a complete WebP Lossless (`VP8L`) bitstream (including 0x2F header) into packed `RGBA8`.
fn vp8l_decode_rgba(
    data:     const u8[:],
    out_rgba: u8[>..]&,
    out_w:    i64&,
    out_h:    i64&,
) -> VideoError {
    out_w = 0;
    out_h = 0;
    out_rgba.clear();
    let w, h, hdr_err = vp8l_parse_header(data);
    if !ok(hdr_err) { return hdr_err; }

    var br = Vp8lBitReader { .. };
    vp8l_br_init(br, 5);
    var argb: u32[>..] = [];
    let err = vp8l_read_top_image(br, data, w, h, argb);
    if !ok(err) { return err; }

    let total = w * h;
    guard argb.len == total else { return VideoError.CorruptedBitstream; }
    codec_reset_buf(out_rgba, total * 4, 0);
    let dst = out_rgba[..];
    guard dst.len == total * 4 else { return VideoError.CorruptedBitstream; }
    for i in total {
        let px = argb[i];
        let d = i * 4;
        guard d >= 0 && d + 4 <= dst.len else { return VideoError.CorruptedBitstream; }
        dst[d] = ((px >> 16) & 0xFF) as! u8;
        dst[d + 1] = ((px >> 8) & 0xFF) as! u8;
        dst[d + 2] = (px & 0xFF) as! u8;
        dst[d + 3] = ((px >> 24) & 0xFF) as! u8;
    }
    out_w = w;
    out_h = h;
    return VideoError.Ok;
}

// Decodes a headerless `ALPH` compression=1 VP8L bitstream's green channel into `expected_w * expected_h` bytes.
fn vp8l_decode_alpha_stream(
    data:       const u8[:],
    expected_w: i64,
    expected_h: i64,
    out_green:  u8[>..]&,
) -> VideoError {
    out_green.clear();
    guard expected_w > 0 && expected_h > 0 &&
        expected_w <= MAX_VIDEO_WIDTH && expected_h <= MAX_VIDEO_HEIGHT &&
        expected_w * expected_h <= MAX_VIDEO_PIXELS else {
        return VideoError.InvalidDimensions;
    }
    var br = Vp8lBitReader { .. };
    vp8l_br_init(br, 0);
    var argb: u32[>..] = [];
    let err = vp8l_read_top_image(br, data, expected_w, expected_h, argb);
    if !ok(err) { return err; }

    let total = expected_w * expected_h;
    guard argb.len == total else { return VideoError.CorruptedBitstream; }
    codec_reset_buf(out_green, total, 0);
    let dst = out_green[..];
    guard dst.len == total else { return VideoError.CorruptedBitstream; }
    for i in total {
        dst[i] = ((argb[i] >> 8) & 0xFF) as! u8;
    }
    return VideoError.Ok;
}

fn webp_unfilter_alpha_horiz(alpha: u8[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && w * h == alpha.len else { return; }
    for x in 1..w {
        let a: i32 = alpha[x];
        let b: i32 = alpha[x - 1];
        alpha[x] = ((a + b) & 0xFF) as! u8;
    }
    for y in 1..h {
        let row = y * w;
        guard row >= w && row + w <= alpha.len else { return; }
        let cur: i32 = alpha[row];
        let top: i32 = alpha[row - w];
        alpha[row] = ((cur + top) & 0xFF) as! u8;
        for x in 1..w {
            let p = row + x;
            let c: i32 = alpha[p];
            let l: i32 = alpha[p - 1];
            alpha[p] = ((c + l) & 0xFF) as! u8;
        }
    }
}

fn webp_unfilter_alpha_vert(alpha: u8[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && w * h == alpha.len else { return; }
    for x in 1..w {
        let a: i32 = alpha[x];
        let b: i32 = alpha[x - 1];
        alpha[x] = ((a + b) & 0xFF) as! u8;
    }
    for y in 1..h {
        let row = y * w;
        guard row >= w && row + w <= alpha.len else { return; }
        for x in w {
            let p = row + x;
            let c: i32 = alpha[p];
            let t: i32 = alpha[p - w];
            alpha[p] = ((c + t) & 0xFF) as! u8;
        }
    }
}

fn webp_unfilter_alpha_grad(alpha: u8[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && w * h == alpha.len else { return; }
    for x in 1..w {
        let a: i32 = alpha[x];
        let b: i32 = alpha[x - 1];
        alpha[x] = ((a + b) & 0xFF) as! u8;
    }
    for y in 1..h {
        let row = y * w;
        guard row >= w && row + w <= alpha.len else { return; }
        let prev = alpha[(row - w)..row];
        let cur = alpha[row..(row + w)];
        guard prev.len == w && cur.len == w else { return; }
        let c0: i32 = cur[0];
        let t0: i32 = prev[0];
        cur[0] = ((c0 + t0) & 0xFF) as! u8;
        for x in 1..w {
            let l:  i32 = cur[x - 1];
            let t:  i32 = prev[x];
            let tl: i32 = prev[x - 1];
            let pred = clamp(l + t - tl, 0, 255);
            let c: i32 = cur[x];
            cur[x] = ((c + pred) & 0xFF) as! u8;
        }
    }
}

fn webp_alph_apply_filter(alpha: u8[:], w: i64, h: i64, filt: i32) {
    if filt == 1 {
        webp_unfilter_alpha_horiz(alpha, w, h);
    } else if filt == 2 {
        webp_unfilter_alpha_vert(alpha, w, h);
    } else if filt == 3 {
        webp_unfilter_alpha_grad(alpha, w, h);
    }
}

// Decodes a WebP `ALPH` chunk payload (`hdr` + raw or VP8L alpha) and applies mod-256 unfiltering.
fn webp_decode_alph_chunk(
    payload:   const u8[:],
    w:         i64,
    h:         i64,
    out_alpha: u8[>..]&,
) -> VideoError {
    out_alpha.clear();
    guard w > 0 && h > 0 && w <= MAX_VIDEO_WIDTH && h <= MAX_VIDEO_HEIGHT &&
        w * h <= MAX_VIDEO_PIXELS else {
        return VideoError.InvalidDimensions;
    }
    guard payload.len >= 1 else { return VideoError.InvalidHeader; }
    let hdr: i32 = payload[0];
    let comp = hdr & 3;
    let filt = (hdr >> 2) & 3;
    let raw = payload[1..payload.len];
    let total = w * h;
    if comp == 0 {
        guard raw.len >= total else { return VideoError.CorruptedBitstream; }
        codec_reset_buf(out_alpha, total, 0);
        guard out_alpha.len == total else { return VideoError.CorruptedBitstream; }
        out_alpha[..].move_from(raw[0..total]);
    } else if comp == 1 {
        let err = vp8l_decode_alpha_stream(raw, w, h, out_alpha);
        if !ok(err) { return err; }
    } else {
        return VideoError.UnsupportedFormat;
    }
    guard out_alpha.len == total else { return VideoError.CorruptedBitstream; }
    webp_alph_apply_filter(out_alpha[..], w, h, filt);
    return VideoError.Ok;
}
