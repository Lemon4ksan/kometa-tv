// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

const GIF_LZW_MAX_TABLE: i32 = 4096;
const GIF_LZW_MAX_BITS:  i32 = 12;

const GIF_INTERLACE_START: i64[4] = [0, 4, 2, 1];
const GIF_INTERLACE_STEP:  i64[4] = [8, 8, 4, 2];

struct GifLzwBits {
    buf:   u32,
    count: i32,
    pos:   i64,
}

struct GifLzwTables {
    prefix:   u16[4096],
    suffix:   u8[4096],
    first_ch: u8[4096],
    stack:    u8[4096],
}

// Reads GIF data sub-blocks starting at `pos`, appending payload bytes to `out_bytes`
// and advancing `pos` past the `0x00` block terminator. Returns false if truncated.
fn gif_read_subblocks(src: const u8[:], pos: i64&, out_bytes: u8[>..]&) -> bool {
    let src_len = src.len;
    var p = pos;
    while p >= 0 && p < src_len {
        let block_len: i64 = src[p];
        if block_len == 0 {
            pos = p + 1;
            return true;
        }
        let start = p + 1;
        let end = start + block_len;
        guard start >= 0 && start <= end && end <= src.len else {
            pos = src.len;
            return false;
        }
        out_bytes.append(src[start..end]);
        p = end;
    }
    if p >= src_len { pos = src.len; }
    return false;
}

fn gif_lzw_read_code(r: GifLzwBits&, src: const u8[:], code_bits: i32) -> i32 {
    guard code_bits >= 1 && code_bits <= GIF_LZW_MAX_BITS else { return -1; }
    while r.count < code_bits {
        guard r.pos >= 0 && r.pos < src.len else { return -1; }
        let b: u32 = src[r.pos];
        r.buf |= b << r.count;
        r.count += 8;
        r.pos += 1;
    }
    let one:  u32 = 1;
    let mask: u32 = (one << code_bits) - one;
    let code: i32 = (r.buf & mask) as! i32;
    r.buf >>= code_bits;
    r.count -= code_bits;
    return code;
}

fn gif_lzw_init_roots(tbl: GifLzwTables&, clear_code: i32) {
    let limit = if clear_code < GIF_LZW_MAX_TABLE { clear_code } else { GIF_LZW_MAX_TABLE };
    for i in limit {
        let ch: u8 = i as! u8;
        let idx = i & 4095;
        tbl.prefix[idx] = 0;
        tbl.suffix[idx] = ch;
        tbl.first_ch[idx] = ch;
    }
}

fn gif_lzw_unwind_code(
    tbl:        GifLzwTables&,
    code:       i32,
    clear_code: i32,
    next_code:  i32,
    prev_code:  i32,
) -> i32, u8, VideoError {
    var sp:  i32 = 0;
    var cur: i32 = code;
    if code == next_code {
        guard prev_code >= 0 && prev_code < next_code else {
            return 0, 0, VideoError.CorruptedBitstream;
        }
        tbl.stack[0] = tbl.first_ch[prev_code & 4095];
        sp = 1;
        cur = prev_code;
    }
    let eoi_code = clear_code + 1;
    while cur > eoi_code {
        guard cur < next_code && sp < GIF_LZW_MAX_TABLE - 1 else {
            return 0, 0, VideoError.CorruptedBitstream;
        }
        let c_idx = cur & 4095;
        tbl.stack[sp & 4095] = tbl.suffix[c_idx];
        sp += 1;
        let next_cur: i32 = tbl.prefix[c_idx];
        guard next_cur < cur else {
            return 0, 0, VideoError.CorruptedBitstream;
        }
        cur = next_cur;
    }
    guard cur >= 0 && cur < clear_code else {
        return 0, 0, VideoError.CorruptedBitstream;
    }
    let first_b: u8 = cur as! u8;
    tbl.stack[sp & 4095] = first_b;
    sp += 1;
    return sp, first_b, VideoError.Ok;
}

fn gif_lzw_emit_code(
    tbl:         GifLzwTables&,
    code:        i32,
    clear_code:  i32,
    next_code:   i32,
    prev_code:   i32,
    out_indices: u8[>..]&,
    max_pixels:  i64,
) -> u8, VideoError {
    let sp, first_b, err = gif_lzw_unwind_code(tbl, code, clear_code, next_code, prev_code);
    if !ok(err) { return 0, err; }

    let emit_len: i64 = sp;
    guard emit_len > 0 && emit_len <= GIF_LZW_MAX_TABLE else {
        return 0, VideoError.CorruptedBitstream;
    }
    guard emit_len <= max_pixels - out_indices.len else {
        return 0, VideoError.BufferTooSmall;
    }
    for i in emit_len {
        let k = (emit_len - 1 - i) & 4095;
        out_indices.push(tbl.stack[k]);
    }
    return first_b, VideoError.Ok;
}

fn gif_lzw_add_entry(
    tbl:        GifLzwTables&,
    prev_code:  i32,
    first_b:    u8,
    next_code:  i32&,
    code_bits:  i32&,
    code_limit: i32&,
) {
    guard prev_code >= 0 && next_code < GIF_LZW_MAX_TABLE else { return; }
    let nc = next_code & 4095;
    let pc = prev_code & 4095;
    tbl.prefix[nc] = prev_code as! u16;
    tbl.suffix[nc] = first_b;
    tbl.first_ch[nc] = tbl.first_ch[pc];
    next_code += 1;
    if next_code == code_limit && code_bits < GIF_LZW_MAX_BITS {
        code_bits += 1;
        code_limit = 1 << code_bits;
    }
}

fn gif_lzw_step(
    tbl:         GifLzwTables&,
    bits:        GifLzwBits&,
    lzw_bytes:   const u8[:],
    clear_code:  i32,
    init_bits:   i32,
    code_bits:   i32&,
    code_limit:  i32&,
    next_code:   i32&,
    prev_code:   i32&,
    out_indices: u8[>..]&,
    max_pixels:  i64,
) -> bool, VideoError {
    let eoi_code = clear_code + 1;
    let code = gif_lzw_read_code(bits, lzw_bytes, code_bits);
    if code < 0 { return true, VideoError.CorruptedBitstream; }
    if code == eoi_code { return true, VideoError.Ok; }
    if code == clear_code {
        code_bits = init_bits;
        code_limit = 1 << init_bits;
        next_code = eoi_code + 1;
        prev_code = -1;
        return false, VideoError.Ok;
    }
    if code > next_code { return true, VideoError.CorruptedBitstream; }

    let first_b, err = gif_lzw_emit_code(
        tbl, code, clear_code, next_code, prev_code, out_indices, max_pixels,
    );
    if !ok(err) { return true, err; }

    gif_lzw_add_entry(tbl, prev_code, first_b, next_code, code_bits, code_limit);
    prev_code = code;
    return false, VideoError.Ok;
}

// Decodes a GIF variable-width LSB-first LZW byte stream into palette indices.
fn gif_lzw_decode(
    min_code_size: i32,
    lzw_bytes:     const u8[:],
    out_indices:   u8[>..]&,
    max_pixels:    i64,
) -> VideoError {
    out_indices.clear();
    guard min_code_size >= 2 && min_code_size <= 8 else {
        return VideoError.InvalidHeader;
    }
    guard max_pixels >= 0 else {
        return VideoError.InvalidDimensions;
    }

    let clear_code: i32 = 1 << min_code_size;
    let eoi_code:   i32 = clear_code + 1;
    let init_bits:  i32 = min_code_size + 1;

    var tbl = GifLzwTables { .. };
    gif_lzw_init_roots(tbl, clear_code);

    var bits = GifLzwBits { buf: 0, count: 0, pos: 0 };
    var code_bits:  i32 = init_bits;
    var code_limit: i32 = 1 << init_bits;
    var next_code:  i32 = eoi_code + 1;
    var prev_code:  i32 = -1;

    let n_bytes = lzw_bytes.len;
    while bits.pos < n_bytes || bits.count >= code_bits {
        let done, err = gif_lzw_step(
            tbl, bits, lzw_bytes, clear_code, init_bits,
            code_bits, code_limit, next_code, prev_code, out_indices, max_pixels,
        );
        if done { return err; }
    }
    return VideoError.CorruptedBitstream;
}

fn gif_deinterlace_pass(
    src:     const u8[:],
    dst:     u8[:],
    w:       i64,
    h:       i64,
    start_y: i64,
    step:    i64,
    src_row: i64&,
) -> VideoError {
    var y = start_y;
    while y < h {
        let soff = src_row * w;
        let send = soff + w;
        let doff = y * w;
        let dend = doff + w;
        guard soff >= 0 && soff <= send && send <= src.len &&
            doff >= 0 && doff <= dend && dend <= dst.len else {
            return VideoError.BufferTooSmall;
        }
        dst[doff..dend].move_from(src[soff..send]);
        src_row += 1;
        y += step;
    }
    return VideoError.Ok;
}

// Reorders GIF 4-pass interlaced rows into progressive row-major palette indices.
fn gif_deinterlace(
    src_indices: const u8[:],
    w:           i64,
    h:           i64,
    out_indices: u8[>..]&,
) -> VideoError {
    guard w > 0 && h > 0 && w <= MAX_VIDEO_WIDTH && h <= MAX_VIDEO_HEIGHT else {
        return VideoError.InvalidDimensions;
    }
    let total = w * h;
    guard total <= MAX_VIDEO_PIXELS else {
        return VideoError.InvalidDimensions;
    }
    guard src_indices.len >= total else {
        return VideoError.BufferTooSmall;
    }
    if out_indices.len != total {
        out_indices.clear();
        out_indices.resize(total, 0);
    }

    var src_row: i64 = 0;
    for p in 4 {
        let err = gif_deinterlace_pass(
            src_indices,
            out_indices[..],
            w,
            h,
            GIF_INTERLACE_START[p],
            GIF_INTERLACE_STEP[p],
            src_row,
        );
        if !ok(err) { return err; }
    }
    return VideoError.Ok;
}
