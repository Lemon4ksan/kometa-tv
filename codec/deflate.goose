namespace kometa_video;

// Pure-Goose RFC 1951 DEFLATE and RFC 1950 zlib decompressor + Adler-32.

const ADLER_BASE: u32 = 65521;
const ADLER_NMAX: i64 = 5552;

const FAST_OP_EOB:        u32 = 64;
const FAST_OP_INVALID:    u32 = 65;
const FAST_ENTRY_SLOW:    u32 = 0x80000000;
const FAST_ENTRY_INVALID: u32 = 0x41000000;

const CODE_LENGTH_ORDER: i32[19] = [
    16, 17, 18, 0, 8, 7, 9, 6, 10, 5, 11, 4, 12, 3, 13, 2, 14, 1, 15,
];

const LENS_BASE: i32[29] = [
    3, 4, 5, 6, 7, 8, 9, 10,
    11, 13, 15, 17, 19, 23, 27, 31,
    35, 43, 51, 59, 67, 83, 99, 115,
    131, 163, 195, 227, 258,
];

const LENS_EXTRA: i32[29] = [
    0, 0, 0, 0, 0, 0, 0, 0,
    1, 1, 1, 1, 2, 2, 2, 2,
    3, 3, 3, 3, 4, 4, 4, 4,
    5, 5, 5, 5, 0,
];

const DISTS_BASE: i32[30] = [
    1, 2, 3, 4, 5, 7, 9, 13,
    17, 25, 33, 49, 65, 97, 129, 193,
    257, 385, 513, 769, 1025, 1537, 2049, 3073,
    4097, 6145, 8193, 12289, 16385, 24577,
];

const DISTS_EXTRA: i32[30] = [
    0, 0, 0, 0, 1, 1, 2, 2,
    3, 3, 4, 4, 5, 5, 6, 6,
    7, 7, 8, 8, 9, 9, 10, 10,
    11, 11, 12, 12, 13, 13,
];

// Updates an RFC 1950 Adler-32 accumulator over `data`, chunked at 5552 bytes.
fn adler32_update(acc: u32, data: const u8[:]) -> u32 {
    var s1:  u32 = (acc & 0xFFFF) % ADLER_BASE;
    var s2:  u32 = ((acc >> 16) & 0xFFFF) % ADLER_BASE;
    var pos: i64 = 0;
    let data_len = data.len;
    while pos < data_len {
        let rem = data_len - pos;
        let chunk_len = if rem < ADLER_NMAX { rem } else { ADLER_NMAX };
        let end_pos = pos + chunk_len;
        guard pos >= 0 && pos < end_pos && end_pos <= data_len else { break; }
        let chunk = data[pos..end_pos];
        for i in chunk.len {
            let b: u32 = chunk[i];
            s1 += b;
            s2 += s1;
        }
        s1 %= ADLER_BASE;
        s2 %= ADLER_BASE;
        pos = end_pos;
    }
    return (s2 << 16) | s1;
}

// Computes the RFC 1950 Adler-32 checksum of `data`.
fn adler32_sum(data: const u8[:]) -> u32 {
    return adler32_update(1, data);
}

inline fn read_le_u16(src: const u8[:], pos: i64) -> u32 {
    guard pos >= 0 && pos + 2 <= src.len else { return 0; }
    let b0: u32 = src[pos];
    let b1: u32 = src[pos + 1];
    return b0 | (b1 << 8);
}

inline fn read_be_u32(src: const u8[:], pos: i64) -> u32 {
    guard pos >= 0 && pos + 4 <= src.len else { return 0; }
    let b0: u32 = src[pos];
    let b1: u32 = src[pos + 1];
    let b2: u32 = src[pos + 2];
    let b3: u32 = src[pos + 3];
    return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
}

struct BitReader {
    src:       const u8[:],
    pos:       i64,
    bit_buf:   u64,
    bit_count: i32,
}

inline fn refill_bits(r: BitReader&) {
    let src_len = r.src.len;
    while r.bit_count >= 0 && r.bit_count <= 56 && r.pos < src_len {
        guard r.pos >= 0 && r.pos < r.src.len else { break; }
        let b: u32 = r.src[r.pos];
        r.bit_buf |= (b as u64) << (r.bit_count as u64);
        r.bit_count += 8;
        r.pos += 1;
    }
}

fn read_bits(r: BitReader&, n: i32) -> u32, bool {
    guard n >= 0 && n <= 32 else { return 0, false; }
    if n == 0 { return 0, true; }
    if r.bit_count < n {
        refill_bits(r);
        guard r.bit_count >= n else { return 0, false; }
    }
    let mask: u64 = if n == 32 { 0xFFFFFFFF } else { ((1 as u64) << (n as u64)) - 1 };
    let val = (r.bit_buf & mask) as! u32;
    r.bit_buf >>= (n as u64);
    r.bit_count -= n;
    return val, true;
}

inline fn align_to_byte(r: BitReader&) {
    let drop = r.bit_count & 7;
    let rem = r.bit_count - drop;
    let unconsumed = (rem >> 3) as i64;
    if unconsumed >= 0 && unconsumed <= r.pos {
        r.pos -= unconsumed;
    }
    r.bit_buf = 0;
    r.bit_count = 0;
}

enum HuffKind {
    CodeLen,
    LitLen,
    Dist,
}

struct HuffmanTable {
    fast:     u32[512],
    counts:   i32[16],
    symbols:  i32[288],
    max_bits: i32,
}

inline fn reverse_bits(code: u32, len: i32) -> u32 {
    var c = code;
    var r: u32 = 0;
    var i: i32 = 0;
    while i < len {
        r = (r << 1) | (c & 1);
        c >>= 1;
        i += 1;
    }
    return r;
}

inline fn fast_lookup(tbl: const HuffmanTable&, bit_buf: u64) -> u32 {
    let idx = (bit_buf & 0x1FF) as! i64;
    guard idx >= 0 && idx < 512 else { return FAST_ENTRY_INVALID; }
    return tbl.fast[idx];
}

fn make_fast_entry(sym: i32, len: i32, kind: HuffKind) -> u32 {
    let len_u = len as! u32;
    if kind == HuffKind.CodeLen {
        return ((sym as! u32) << 8) | len_u;
    }
    if kind == HuffKind.LitLen {
        if sym < 256 { return ((sym as! u32) << 8) | len_u; }
        if sym == 256 { return (FAST_OP_EOB << 24) | len_u; }
        let li = (sym - 257) as i64;
        guard li >= 0 && li < 29 else { return FAST_ENTRY_INVALID; }
        let extra = (LENS_EXTRA[li] as! u32) + 1;
        let base = LENS_BASE[li] as! u32;
        return (extra << 24) | (base << 8) | len_u;
    }
    let di = sym as i64;
    guard di >= 0 && di < 30 else { return FAST_ENTRY_INVALID; }
    let extra = (DISTS_EXTRA[di] as! u32) + 1;
    let base = DISTS_BASE[di] as! u32;
    return (extra << 24) | (base << 8) | len_u;
}

fn fill_fast_entries(tbl: HuffmanTable&, rev: u32, len: i32, entry: u32) {
    let step = ((1 as u64) << (len as u64)) as! i64;
    var idx = rev as i64;
    while idx >= 0 && idx < 512 {
        guard idx >= 0 && idx < 512 else { break; }
        tbl.fast[idx] = entry;
        idx += step;
    }
}

// Tallies non-zero code lengths into `bl_count`, returning max bit length or -1 on invalid input.
fn tally_code_lengths(used: const i32[:], bl_count: i32[16]&) -> i32 {
    var max_bits: i32 = 0;
    for i in used.len {
        let l64 = used[i] as i64;
        guard l64 >= 0 && l64 <= 15 else { return -1; }
        if l64 == 0 { continue; }
        bl_count[l64] += 1;
        let l = l64 as! i32;
        if l > max_bits { max_bits = l; }
    }
    return max_bits;
}

// Verifies the Kraft inequality across bit lengths 1..15, returning remaining code space or -1.
fn check_code_length_balance(bl_count: const i32[:]) -> i32 {
    guard bl_count.len == 16 else { return -1; }
    var left: i32 = 1;
    var b:    i64 = 1;
    while b <= 15 {
        guard b >= 1 && b < 16 else { break; }
        left <<= 1;
        left -= bl_count[b];
        if left < 0 { return -1; }
        b += 1;
    }
    return left;
}

fn count_code_lengths(
    lens:     const i32[:],
    num_syms: i32,
    bl_count: i32[16]&,
) -> i32, i32 {
    let n64 = num_syms as i64;
    guard n64 >= 0 && n64 <= lens.len else { return 0, -1; }
    let max_bits = tally_code_lengths(lens[..n64], bl_count);
    if max_bits < 0 { return 0, -1; }
    let left = check_code_length_balance(bl_count[..]);
    if left < 0 { return 0, -1; }
    return max_bits, left;
}

fn init_huff_offsets(
    bl_count:  const i32[:],
    tbl:       HuffmanTable&,
    next_code: u32[16]&,
    offsets:   i32[16]&,
) {
    guard bl_count.len == 16 else { return; }
    var code: u32 = 0;
    var off:  i32 = 0;
    var b:    i64 = 1;
    while b <= 15 {
        guard b >= 1 && b < 16 else { break; }
        let cnt = bl_count[b];
        tbl.counts[b] = cnt;
        code = (code + (bl_count[b - 1] as! u32)) << 1;
        next_code[b] = code;
        offsets[b] = off;
        off += cnt;
        b += 1;
    }
}

fn assign_huff_symbol(
    sym:       i32,
    l64:       i64,
    kind:      HuffKind,
    tbl:       HuffmanTable&,
    next_code: u32[16]&,
    offsets:   i32[16]&,
) -> bool {
    guard l64 >= 1 && l64 <= 15 else { return false; }
    let sym_pos = offsets[l64] as i64;
    guard sym_pos >= 0 && sym_pos < 288 else { return false; }
    tbl.symbols[sym_pos] = sym;
    offsets[l64] += 1;
    let c = next_code[l64];
    next_code[l64] += 1;
    let l = l64 as! i32;
    let rev = reverse_bits(c, l);
    if l <= 9 {
        fill_fast_entries(tbl, rev, l, make_fast_entry(sym, l, kind));
    } else {
        let pfx = (rev & 0x1FF) as i64;
        guard pfx >= 0 && pfx < 512 else { return false; }
        tbl.fast[pfx] = FAST_ENTRY_SLOW;
    }
    return true;
}

fn construct_huffman_table(
    lens:     const i32[:],
    num_syms: i32,
    kind:     HuffKind,
    tbl:      HuffmanTable&,
) -> i32 {
    let fast = tbl.fast[..];
    for i in fast.len {
        fast[i] = FAST_ENTRY_INVALID;
    }
    let cnts = tbl.counts[..];
    for i in cnts.len {
        cnts[i] = 0;
    }

    var bl_count: i32[16] = [0; 16];
    let max_bits, left = count_code_lengths(lens, num_syms, bl_count);
    if left < 0 { return -1; }
    tbl.max_bits = max_bits;
    if max_bits == 0 { return 1; }

    var next_code: u32[16] = [0; 16];
    var offsets:   i32[16] = [0; 16];
    init_huff_offsets(bl_count[..], tbl, next_code, offsets);

    let n64 = num_syms as i64;
    guard n64 >= 0 && n64 <= lens.len else { return -1; }
    let used = lens[..n64];
    for sym_i in used.len {
        let l64 = used[sym_i] as i64;
        if l64 == 0 { continue; }
        guard assign_huff_symbol(sym_i as! i32, l64, kind, tbl, next_code, offsets) else {
            return -1;
        }
    }
    return if left > 0 { 1 } else { 0 };
}

fn decode_canonical_slow(r: BitReader&, tbl: const HuffmanTable&) -> i32, bool {
    var code:  i32 = 0;
    var first: i32 = 0;
    var index: i32 = 0;
    var len:   i32 = 1;
    while len <= tbl.max_bits {
        let len64 = len as i64;
        guard len64 >= 1 && len64 < 16 else { return -1, false; }
        let bit, ok_b = read_bits(r, 1);
        guard ok_b else { return -1, false; }
        code |= bit as! i32;
        let count = tbl.counts[len64];
        if code - count < first {
            let sym_idx = (index + (code - first)) as i64;
            guard sym_idx >= 0 && sym_idx < 288 else { return -1, false; }
            return tbl.symbols[sym_idx], true;
        }
        index += count;
        first += count;
        first <<= 1;
        code <<= 1;
        len += 1;
    }
    return -1, false;
}

fn decode_codelen_symbol(r: BitReader&, h_code: const HuffmanTable&) -> i32, bool {
    refill_bits(r);
    if r.bit_count >= 9 {
        let entry = fast_lookup(h_code, r.bit_buf);
        if (entry & FAST_ENTRY_SLOW) == 0 {
            if (entry >> 24) == FAST_OP_INVALID { return -1, false; }
            let cb = entry & 0xFF;
            r.bit_buf >>= cb;
            r.bit_count -= cb as! i32;
            return ((entry >> 8) & 0xFF) as! i32, true;
        }
    }
    return decode_canonical_slow(r, h_code);
}

fn fill_byte_run(out: u8[>..]&, back_idx: i64, old_len: i64, new_len: i64) -> bool {
    guard back_idx >= 0 && back_idx < out.len else { return false; }
    let fill_b = out[back_idx];
    guard old_len >= 0 && old_len < new_len && new_len <= out.len else { return false; }
    let dst = out[old_len..new_len];
    for i in dst.len {
        dst[i] = fill_b;
    }
    return true;
}

fn copy_match(out: u8[>..]&, dist: i64, m_len: i64) -> bool {
    let old_len = out.len;
    let back_idx = old_len - dist;
    guard dist > 0 && m_len > 0 && back_idx >= 0 && back_idx < old_len else {
        return false;
    }
    let new_len = old_len + m_len;
    guard new_len > old_len else { return false; }
    out.resize(new_len, 0);
    if dist == 1 {
        return fill_byte_run(out, back_idx, old_len, new_len);
    }
    var i: i64 = 0;
    while i < m_len {
        let s = back_idx + i;
        let d = old_len + i;
        guard s >= 0 && s < out.len && d >= 0 && d < out.len else { return false; }
        let b = out[s];
        out[d] = b;
        i += 1;
    }
    return true;
}

// Consumes `cb` bits from the fast bit buffer.
inline fn consume_fast_bits(r: BitReader&, cb: u32) {
    r.bit_buf >>= cb;
    r.bit_count -= cb as! i32;
}

// Reads `extra` bits when positive and adds them to `base`.
fn add_extra_bits(r: BitReader&, base: u32, extra: i32) -> u32, bool {
    if extra <= 0 { return base, true; }
    let xv, ok_x = read_bits(r, extra);
    guard ok_x else { return 0, false; }
    return base + xv, true;
}

// Decodes a fast-table match distance entry.
fn decode_dist_fast_entry(r: BitReader&, d_entry: u32) -> i32, VideoError {
    let d_op = d_entry >> 24;
    if d_op == FAST_OP_INVALID { return 0, VideoError.CorruptedBitstream; }
    consume_fast_bits(r, d_entry & 0xFF);
    let dist_val, ok_d = add_extra_bits(r, (d_entry >> 8) & 0xFFFF, (d_op - 1) as! i32);
    guard ok_d else { return 0, VideoError.CorruptedBitstream; }
    return dist_val as! i32, VideoError.Ok;
}

// Decodes a match distance via the canonical slow Huffman path.
fn decode_dist_slow_tail(r: BitReader&, dist_table: const HuffmanTable&) -> i32, VideoError {
    let dsym, ok_dist = decode_canonical_slow(r, dist_table);
    guard ok_dist else { return 0, VideoError.CorruptedBitstream; }
    let di = dsym as i64;
    guard di >= 0 && di < 30 else { return 0, VideoError.CorruptedBitstream; }
    let dist_val, ok_d = add_extra_bits(r, DISTS_BASE[di] as! u32, DISTS_EXTRA[di]);
    guard ok_d else { return 0, VideoError.CorruptedBitstream; }
    return dist_val as! i32, VideoError.Ok;
}

fn decode_match_distance(r: BitReader&, dist_table: const HuffmanTable&) -> i32, VideoError {
    refill_bits(r);
    if r.bit_count >= 9 {
        let d_entry = fast_lookup(dist_table, r.bit_buf);
        if (d_entry & FAST_ENTRY_SLOW) == 0 {
            return decode_dist_fast_entry(r, d_entry);
        }
    }
    return decode_dist_slow_tail(r, dist_table);
}

fn decode_lit_slow_tail(r: BitReader&, lit_table: const HuffmanTable&) -> i32, i32, VideoError {
    let sym, ok_sym = decode_canonical_slow(r, lit_table);
    guard ok_sym && sym >= 0 else { return 0, 0, VideoError.CorruptedBitstream; }
    if sym < 256 { return 0, sym, VideoError.Ok; }
    if sym == 256 { return 1, 0, VideoError.Ok; }
    let li = (sym - 257) as i64;
    guard li >= 0 && li < 29 else { return 0, 0, VideoError.CorruptedBitstream; }
    let match_len, ok_x = add_extra_bits(r, LENS_BASE[li] as! u32, LENS_EXTRA[li]);
    guard ok_x else { return 0, 0, VideoError.CorruptedBitstream; }
    return 2, match_len as! i32, VideoError.Ok;
}

// Decodes a fast-table literal, EOB, or match-length entry.
fn decode_lit_fast_entry(r: BitReader&, entry: u32) -> i32, i32, VideoError {
    let op = entry >> 24;
    if op == FAST_OP_INVALID { return 0, 0, VideoError.CorruptedBitstream; }
    consume_fast_bits(r, entry & 0xFF);
    if entry < 0x01000000 { return 0, ((entry >> 8) & 0xFF) as! i32, VideoError.Ok; }
    if op == FAST_OP_EOB { return 1, 0, VideoError.Ok; }
    let m_len, ok_x = add_extra_bits(r, (entry >> 8) & 0xFFFF, (op - 1) as! i32);
    guard ok_x else { return 0, 0, VideoError.CorruptedBitstream; }
    return 2, m_len as! i32, VideoError.Ok;
}

fn decode_lit_or_len(r: BitReader&, lit_table: const HuffmanTable&) -> i32, i32, VideoError {
    refill_bits(r);
    if r.bit_count >= 9 {
        let entry = fast_lookup(lit_table, r.bit_buf);
        if (entry & FAST_ENTRY_SLOW) == 0 {
            return decode_lit_fast_entry(r, entry);
        }
    }
    return decode_lit_slow_tail(r, lit_table);
}

enum FastStepResult {
    Continue,
    EndOfBlock,
    Fallback,
    Error,
}

// Extracts base + extra bits from a fast Huffman table entry and advances the bit buffer.
inline fn consume_fast_extra(r: BitReader&, entry: u32, op: u32) -> i64 {
    let cb = entry & 0xFF;
    let extra = op - 1;
    let base = (entry >> 8) & 0xFFFF;
    let mask = ((1 as u64) << extra) - 1;
    let val: i64 = base + (((r.bit_buf >> cb) & mask) as! u32);
    consume_fast_bits(r, cb + extra);
    return val;
}

// Validates match distance against the sliding window and copies `m_len` bytes.
fn copy_checked_match(
    out:             u8[>..]&,
    dist:            i64,
    m_len:           i64,
    produced:        i64,
    max_window_dist: i64,
) -> VideoError {
    let win_limit = if produced < max_window_dist { produced } else { max_window_dist };
    guard dist > 0 && dist <= win_limit else { return VideoError.CorruptedBitstream; }
    guard copy_match(out, dist, m_len) else { return VideoError.CorruptedBitstream; }
    return VideoError.Ok;
}

// Decodes match distance in the fast loop, falling back to slow distance decoding if needed.
fn decode_fast_distance(
    r:          BitReader&,
    dist_table: const HuffmanTable&,
) -> i64, VideoError {
    refill_bits(r);
    let d_entry = fast_lookup(dist_table, r.bit_buf);
    let d_op = d_entry >> 24;
    if d_op >= 1 && d_op < 16 {
        return consume_fast_extra(r, d_entry, d_op), VideoError.Ok;
    }
    let d_val, d_err = decode_match_distance(r, dist_table);
    if d_err != VideoError.Ok { return 0, d_err; }
    let dist: i64 = d_val;
    return dist, VideoError.Ok;
}

// Decodes a match distance and copies `m_len` bytes during a fast inflate step.
fn apply_fast_match(
    r:               BitReader&,
    dist_table:      const HuffmanTable&,
    out:             u8[>..]&,
    out_start:       i64,
    max_window_dist: i64,
    m_len:           i64,
) -> VideoError {
    let dist, d_err = decode_fast_distance(r, dist_table);
    guard d_err == VideoError.Ok else { return d_err; }
    return copy_checked_match(out, dist, m_len, out.len - out_start, max_window_dist);
}

fn step_inflate_fast(
    r:               BitReader&,
    lit_table:       const HuffmanTable&,
    dist_table:      const HuffmanTable&,
    out:             u8[>..]&,
    out_start:       i64,
    max_window_dist: i64,
    err_out:         VideoError&,
) -> FastStepResult {
    refill_bits(r);
    var entry = fast_lookup(lit_table, r.bit_buf);
    if entry < 0x01000000 {
        out.push(((entry >> 8) & 0xFF) as! u8);
        consume_fast_bits(r, entry & 0xFF);

        entry = fast_lookup(lit_table, r.bit_buf);
        if entry < 0x01000000 {
            out.push(((entry >> 8) & 0xFF) as! u8);
            consume_fast_bits(r, entry & 0xFF);
            return FastStepResult.Continue;
        }
    }

    let op = entry >> 24;
    if op == FAST_OP_EOB {
        consume_fast_bits(r, entry & 0xFF);
        return FastStepResult.EndOfBlock;
    }
    guard op >= 1 && op < 16 else { return FastStepResult.Fallback; }

    let m_len = consume_fast_extra(r, entry, op);
    let m_err = apply_fast_match(r, dist_table, out, out_start, max_window_dist, m_len);
    if m_err != VideoError.Ok {
        err_out = m_err;
        return FastStepResult.Error;
    }
    return FastStepResult.Continue;
}

fn decode_huffman_fast_loop(
    r:               BitReader&,
    lit_table:       const HuffmanTable&,
    dist_table:      const HuffmanTable&,
    out:             u8[>..]&,
    out_start:       i64,
    max_out:         i64,
    max_window_dist: i64,
) -> bool, VideoError {
    var err = VideoError.Ok;
    let src_len = r.src.len;
    while src_len - r.pos >= 16 && max_out >= 260 && (out.len - out_start) <= max_out - 260 {
        let status = step_inflate_fast(
            r, lit_table, dist_table, out, out_start, max_window_dist, err,
        );
        if status == FastStepResult.Continue { continue; }
        if status == FastStepResult.EndOfBlock { return true, VideoError.Ok; }
        if status == FastStepResult.Error { return false, err; }
        return false, VideoError.Ok;
    }
    return false, VideoError.Ok;
}

fn apply_slow_match(
    out:             u8[>..]&,
    dist_i64:        i64,
    m_len:           i32,
    out_start:       i64,
    max_out:         i64,
    max_window_dist: i64,
) -> VideoError {
    let produced = out.len - out_start;
    let m64 = m_len as i64;
    if produced > max_out - m64 {
        return VideoError.BufferTooSmall;
    }
    return copy_checked_match(out, dist_i64, m64, produced, max_window_dist);
}

// Decodes one literal, EOB, or back-reference match via the slow path.
fn decode_block_slow_step(
    r:               BitReader&,
    lit_table:       const HuffmanTable&,
    dist_table:      const HuffmanTable&,
    out:             u8[>..]&,
    out_start:       i64,
    max_out:         i64,
    max_window_dist: i64,
) -> bool, VideoError {
    let kind, val, l_err = decode_lit_or_len(r, lit_table);
    guard l_err == VideoError.Ok else { return false, l_err; }
    if kind == 1 { return true, VideoError.Ok; }
    if kind == 0 {
        if out.len - out_start >= max_out {
            return false, VideoError.BufferTooSmall;
        }
        out.push((val & 0xFF) as! u8);
        return false, VideoError.Ok;
    }

    let match_dist, d_err = decode_match_distance(r, dist_table);
    guard d_err == VideoError.Ok else { return false, d_err; }
    let m_err = apply_slow_match(
        out, match_dist, val, out_start, max_out, max_window_dist,
    );
    return false, m_err;
}

fn decode_block_codes(
    r:               BitReader&,
    lit_table:       const HuffmanTable&,
    dist_table:      const HuffmanTable&,
    out:             u8[>..]&,
    out_start:       i64,
    max_out:         i64,
    max_window_dist: i64,
) -> VideoError {
    loop {
        let done, fast_err = decode_huffman_fast_loop(
            r, lit_table, dist_table, out, out_start, max_out, max_window_dist,
        );
        guard fast_err == VideoError.Ok else { return fast_err; }
        if done { return VideoError.Ok; }

        let eob, slow_err = decode_block_slow_step(
            r, lit_table, dist_table, out, out_start, max_out, max_window_dist,
        );
        guard slow_err == VideoError.Ok else { return slow_err; }
        if eob { break; }
    }
    return VideoError.Ok;
}

fn append_src_slice(src: const u8[:], pos: i64, len: i64, out: u8[>..]&) -> bool {
    let src_end = pos + len;
    let old_len = out.len;
    let new_len = old_len + len;
    guard pos >= 0 && pos < src_end && src_end <= src.len else { return false; }
    out.resize(new_len, 0);
    guard old_len >= 0 && old_len < new_len && new_len <= out.len else { return false; }
    let src_seg = src[pos..src_end];
    let dst_seg = out[old_len..new_len];
    guard src_seg.len == dst_seg.len else { return false; }
    for i in src_seg.len {
        dst_seg[i] = src_seg[i];
    }
    return true;
}

fn inflate_stored_block(
    r:         BitReader&,
    out:       u8[>..]&,
    out_start: i64,
    max_out:   i64,
) -> VideoError {
    align_to_byte(r);
    guard r.pos >= 0 && r.pos + 4 <= r.src.len else {
        return VideoError.CorruptedBitstream;
    }
    let len = read_le_u16(r.src, r.pos);
    let nlen = read_le_u16(r.src, r.pos + 2);
    r.pos += 4;
    guard ((len ^ 0xFFFF) & 0xFFFF) == nlen else {
        return VideoError.CorruptedBitstream;
    }
    let len_i64 = len as i64;
    guard r.src.len - r.pos >= len_i64 else {
        return VideoError.CorruptedBitstream;
    }
    if out.len - out_start > max_out - len_i64 {
        return VideoError.BufferTooSmall;
    }
    if len_i64 > 0 {
        guard append_src_slice(r.src, r.pos, len_i64, out) else {
            return VideoError.CorruptedBitstream;
        }
        r.pos += len_i64;
    }
    return VideoError.Ok;
}

fn fill_repeated_code_len(
    lit_dist_lens: i32[320]&,
    cur_idx:       u32&,
    total_codes:   u32,
    val:           i32,
    count:         u32,
) -> bool {
    let cur_i64 = cur_idx as i64;
    let cnt_i64 = count as i64;
    let tot_i64 = total_codes as i64;
    let end_i64 = cur_i64 + cnt_i64;
    guard cur_i64 >= 0 && cnt_i64 >= 0 && cur_i64 <= end_i64 && end_i64 <= tot_i64 && end_i64 <= 320 else {
        return false;
    }
    let seg = lit_dist_lens[cur_i64..end_i64];
    for i in seg.len {
        seg[i] = val;
    }
    cur_idx += count;
    return true;
}

fn read_code_length_alphabet(r: BitReader&, ncode: i32, code_lens: i32[19]&) -> bool {
    guard ncode >= 4 && ncode <= 19 else { return false; }
    var i: i64 = 0;
    let limit = ncode as i64;
    while i < limit {
        guard i >= 0 && i < 19 else { return false; }
        let clen, ok_cl = read_bits(r, 3);
        guard ok_cl else { return false; }
        let c_idx = CODE_LENGTH_ORDER[i] as i64;
        guard c_idx >= 0 && c_idx < 19 else { return false; }
        code_lens[c_idx] = clen as! i32;
        i += 1;
    }
    return true;
}

fn decode_codelen_repeat(
    r:             BitReader&,
    sym:           i32,
    cur_idx:       u32&,
    tot_u32:       u32,
    lit_dist_lens: i32[320]&,
) -> bool {
    if sym == 16 {
        guard cur_idx > 0 else { return false; }
        let prev_idx = (cur_idx - 1) as i64;
        guard prev_idx >= 0 && prev_idx < 320 else { return false; }
        let prev_len = lit_dist_lens[prev_idx];
        let rpt_bits, ok_rb = read_bits(r, 2);
        guard ok_rb else { return false; }
        return fill_repeated_code_len(lit_dist_lens, cur_idx, tot_u32, prev_len, rpt_bits + 3);
    }
    if sym == 17 || sym == 18 {
        let ebits:  i32 = if sym == 17 { 3 } else { 7 };
        let base_c: u32 = if sym == 17 { 3 } else { 11 };
        let rpt_bits, ok_rb = read_bits(r, ebits);
        guard ok_rb else { return false; }
        return fill_repeated_code_len(lit_dist_lens, cur_idx, tot_u32, 0, rpt_bits + base_c);
    }
    return false;
}

fn read_dynamic_code_lengths(
    r:             BitReader&,
    h_code:        const HuffmanTable&,
    total_codes:   i32,
    lit_dist_lens: i32[320]&,
) -> VideoError {
    var cur_idx: u32 = 0;
    let tot_u32 = total_codes as! u32;
    while cur_idx < tot_u32 {
        let sym, ok_s = decode_codelen_symbol(r, h_code);
        guard ok_s && sym >= 0 else { return VideoError.CorruptedBitstream; }
        if sym < 16 {
            let idx64 = cur_idx as i64;
            guard idx64 >= 0 && idx64 < 320 else { return VideoError.CorruptedBitstream; }
            lit_dist_lens[idx64] = sym;
            cur_idx += 1;
            continue;
        }
        guard decode_codelen_repeat(r, sym, cur_idx, tot_u32, lit_dist_lens) else {
            return VideoError.CorruptedBitstream;
        }
    }
    return VideoError.Ok;
}

fn validate_incomplete_distance_codes(
    lit_dist_lens: const i32[:],
    nlen:          i32,
    ndist:         i32,
) -> bool {
    var dist_non_zero: u32 = 0;
    var max_dist_len:  i32 = 0;
    let base = nlen as i64;
    let end_idx = base + ndist;
    guard base >= 0 && base <= end_idx && end_idx <= lit_dist_lens.len else { return false; }
    let dist_lens = lit_dist_lens[base..end_idx];
    for d in dist_lens.len {
        let dl = dist_lens[d];
        if dl > 0 {
            dist_non_zero += 1;
            if dl > max_dist_len { max_dist_len = dl; }
        }
    }
    return dist_non_zero == 0 || (dist_non_zero == 1 && max_dist_len == 1);
}

fn parse_dynamic_header(r: BitReader&) -> i32, i32, i32, bool {
    let hlit_val, ok_hlit = read_bits(r, 5);
    guard ok_hlit && hlit_val <= 29 else { return 0, 0, 0, false; }
    let hdist_val, ok_hdist = read_bits(r, 5);
    guard ok_hdist && hdist_val <= 29 else { return 0, 0, 0, false; }
    let hclen_val, ok_hclen = read_bits(r, 4);
    guard ok_hclen else { return 0, 0, 0, false; }
    return (hlit_val + 257) as! i32, (hdist_val + 1) as! i32, (hclen_val + 4) as! i32, true;
}

fn build_lit_and_dist_tables(
    lit_dist_lens: const i32[:],
    nlen:          i32,
    ndist:         i32,
    dyn_lit:       HuffmanTable&,
    dyn_dist:      HuffmanTable&,
) -> VideoError {
    let nlen64 = nlen as i64;
    let tot64 = nlen64 + ndist;
    guard nlen64 >= 257 && nlen64 <= 286 && tot64 >= nlen64 && tot64 <= lit_dist_lens.len else {
        return VideoError.CorruptedBitstream;
    }
    guard lit_dist_lens.len > 256 && lit_dist_lens[256] > 0 else { return VideoError.CorruptedBitstream; }
    if construct_huffman_table(lit_dist_lens[..nlen64], nlen, HuffKind.LitLen, dyn_lit) != 0 {
        return VideoError.CorruptedBitstream;
    }
    let res_dist = construct_huffman_table(lit_dist_lens[nlen64..tot64], ndist, HuffKind.Dist, dyn_dist);
    if res_dist < 0 { return VideoError.CorruptedBitstream; }
    if res_dist > 0 {
        guard validate_incomplete_distance_codes(lit_dist_lens, nlen, ndist) else {
            return VideoError.CorruptedBitstream;
        }
    }
    return VideoError.Ok;
}

fn build_dynamic_trees(
    r:        BitReader&,
    dyn_lit:  HuffmanTable&,
    dyn_dist: HuffmanTable&,
) -> VideoError {
    let nlen, ndist, ncode, ok_hdr = parse_dynamic_header(r);
    guard ok_hdr else { return VideoError.CorruptedBitstream; }
    var code_lens: i32[19] = [0; 19];
    guard read_code_length_alphabet(r, ncode, code_lens) else {
        return VideoError.CorruptedBitstream;
    }
    var h_code = HuffmanTable { .. };
    if construct_huffman_table(code_lens[..], 19, HuffKind.CodeLen, h_code) != 0 {
        return VideoError.CorruptedBitstream;
    }
    var lit_dist_lens: i32[320] = [0; 320];
    let total_codes = nlen + ndist;
    let r_err = read_dynamic_code_lengths(r, h_code, total_codes, lit_dist_lens);
    guard r_err == VideoError.Ok else { return r_err; }
    return build_lit_and_dist_tables(lit_dist_lens[..], nlen, ndist, dyn_lit, dyn_dist);
}

fn inflate_dynamic_block(
    r:               BitReader&,
    out:             u8[>..]&,
    out_start:       i64,
    max_out:         i64,
    max_window_dist: i64,
) -> VideoError {
    var dyn_lit = HuffmanTable { .. };
    var dyn_dist = HuffmanTable { .. };
    let t_err = build_dynamic_trees(r, dyn_lit, dyn_dist);
    guard t_err == VideoError.Ok else { return t_err; }
    return decode_block_codes(r, dyn_lit, dyn_dist, out, out_start, max_out, max_window_dist);
}

fn build_fixed_tables(lit_tbl: HuffmanTable&, dist_tbl: HuffmanTable&) {
    var lit_lens: i32[288] = [0; 288];
    let s0 = lit_lens[0..144];
    for i in s0.len { s0[i] = 8; }
    let s1 = lit_lens[144..256];
    for i in s1.len { s1[i] = 9; }
    let s2 = lit_lens[256..280];
    for i in s2.len { s2[i] = 7; }
    let s3 = lit_lens[280..288];
    for i in s3.len { s3[i] = 8; }
    let _ = construct_huffman_table(lit_lens[..], 288, HuffKind.LitLen, lit_tbl);

    var dist_lens: i32[32] = [0; 32];
    let d_slice = dist_lens[..];
    for i in d_slice.len { d_slice[i] = 5; }
    let _ = construct_huffman_table(dist_lens[..], 32, HuffKind.Dist, dist_tbl);
}

fn inflate_raw_core(
    src:             const u8[:],
    out:             u8[>..]&,
    max_out:         i64,
    max_window_dist: i64,
) -> VideoError, i64 {
    guard max_out >= 0 else { return VideoError.BufferTooSmall, 0; }
    let out_start = out.len;
    var r = BitReader { src: src, pos: 0, bit_buf: 0, bit_count: 0 };
    var is_final: u32 = 0;
    var has_fixed = false;
    var fixed_lit = HuffmanTable { .. };
    var fixed_dist = HuffmanTable { .. };

    while is_final == 0 {
        let hdr, ok_hdr = read_bits(r, 3);
        guard ok_hdr else {
            out.resize(out_start);
            return VideoError.CorruptedBitstream, 0;
        }
        is_final = hdr & 1;
        let btype = (hdr >> 1) & 3;
        var err = VideoError.CorruptedBitstream;
        if btype == 0 {
            err = inflate_stored_block(r, out, out_start, max_out);
        } else if btype == 1 {
            if !has_fixed {
                build_fixed_tables(fixed_lit, fixed_dist);
                has_fixed = true;
            }
            err = decode_block_codes(
                r, fixed_lit, fixed_dist, out, out_start, max_out, max_window_dist,
            );
        } else if btype == 2 {
            err = inflate_dynamic_block(r, out, out_start, max_out, max_window_dist);
        }
        if err != VideoError.Ok {
            out.resize(out_start);
            return err, 0;
        }
    }

    align_to_byte(r);
    return VideoError.Ok, r.pos;
}

// Inflates an RFC 1951 raw DEFLATE stream from `src` into `out`, bounded by `max_out`.
fn inflate_raw(src: const u8[:], out: u8[>..]&, max_out: i64) -> VideoError {
    let err, _ = inflate_raw_core(src, out, max_out, 32768);
    return err;
}

fn parse_zlib_header(src: const u8[:]) -> i64, VideoError {
    guard src.len >= 6 else { return 0, VideoError.InvalidHeader; }
    let cmf: u32 = src[0];
    let flg: u32 = src[1];
    let cm = cmf & 0x0F;
    let cinfo = cmf >> 4;
    let fdict = (flg >> 5) & 1;
    guard cm == 8 && cinfo <= 7 && ((cmf * 256 + flg) % 31) == 0 && fdict == 0 else {
        return 0, VideoError.InvalidHeader;
    }
    return ((256 as u64) << cinfo) as! i64, VideoError.Ok;
}

// Inflates an RFC 1950 zlib stream from `src` into `out`, bounded by `max_out`.
fn inflate_zlib(src: const u8[:], out: u8[>..]&, max_out: i64) -> VideoError {
    let max_window_dist, hdr_err = parse_zlib_header(src);
    guard hdr_err == VideoError.Ok else { return hdr_err; }
    guard src.len >= 6 else { return VideoError.CorruptedBitstream; }
    let out_start = out.len;
    let err, consumed = inflate_raw_core(src[2..], out, max_out, max_window_dist);
    guard err == VideoError.Ok else { return err; }
    let adler_offset = 2 + consumed;
    guard consumed >= 0 && adler_offset >= 2 && adler_offset + 4 == src.len else {
        out.resize(out_start);
        return VideoError.CorruptedBitstream;
    }
    guard out_start >= 0 && out_start <= out.len else {
        out.resize(out_start);
        return VideoError.CorruptedBitstream;
    }
    let expected = read_be_u32(src, adler_offset);
    if adler32_sum(out[out_start..]) != expected {
        out.resize(out_start);
        return VideoError.CorruptedBitstream;
    }
    return VideoError.Ok;
}
