// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// PNG scanline unfiltering, Adam7 interlace pass reconstruction, and sample-to-RGBA8 expansion.
namespace kometa_tv;

const ANIM_PNG_X0: i64[7] = [0, 4, 0, 2, 0, 1, 0];
const ANIM_PNG_DX: i64[7] = [8, 8, 4, 4, 2, 2, 1];
const ANIM_PNG_Y0: i64[7] = [0, 0, 4, 0, 2, 0, 1];
const ANIM_PNG_DY: i64[7] = [8, 8, 8, 4, 4, 2, 2];

// Returns true when `bd` is a valid PNG bit depth power of two.
inline fn anim_png_is_pow2_bd(bd: i32) -> bool {
    return bd == 1 || bd == 2 || bd == 4 || bd == 8 || bd == 16;
}

// Validates PNG color type and bit depth, returning channel count or 0 if unsupported.
fn anim_png_channels(ct: i32, bd: i32) -> i64 {
    guard anim_png_is_pow2_bd(bd) else { return 0; }
    if ct == 0 { return 1; }
    if ct == 3 { return if bd <= 8 { 1 } else { 0 }; }
    guard bd >= 8 else { return 0; }
    if ct == 2 { return 3; }
    if ct == 4 { return 2; }
    if ct == 6 { return 4; }
    return 0;
}

// Validates dimensions, interlace, color type, and bit depth; returns `channels, ok`.
fn anim_png_validate(pw: i64, ph: i64, png: const AnimPngMeta&) -> i64, bool {
    guard pw > 0 && ph > 0 && pw <= 0x00FFFFFFFFFFFFFF / ph else { return 0, false; }
    guard png.interlace == 0 || png.interlace == 1 else { return 0, false; }
    let ch = anim_png_channels(png.color_type, png.bit_depth);
    return ch, ch > 0;
}

// Computes the PNG Paeth predictor byte value for neighbors `a` (left), `b` (up), `c` (up-left).
inline fn anim_png_paeth(a: i32, b: i32, c: i32) -> i32 {
    let p = a + b - c;
    let pa = if p >= a { p - a } else { a - p };
    let pb = if p >= b { p - b } else { b - p };
    let pc = if p >= c { p - c } else { c - p };
    if pa <= pb && pa <= pc { return a; }
    if pb <= pc { return b; }
    return c;
}

// Returns the PNG scanline filter predictor for `ftype` in `1..=4`.
inline fn anim_png_filter_pred(ftype: u8, a: i32, b: i32, c: i32) -> i32 {
    if ftype == 1 { return a; }
    if ftype == 2 { return b; }
    if ftype == 3 { return (a + b) >> 1; }
    return anim_png_paeth(a, b, c);
}

// Unfilters one PNG scanline of `row_bytes` from `src` into `cur` using prior row `prev`.
fn anim_png_unfilter_row(
    ftype: u8, src: const u8[:], prev: const u8[:], cur: u8[:], row_bytes: i64, bpp: i64,
) -> bool {
    guard ftype <= 4 && bpp >= 1 && row_bytes >= bpp else { return false; }
    guard src.len >= row_bytes && prev.len >= row_bytes && cur.len >= row_bytes else { return false; }
    if ftype == 0 {
        cur[0..row_bytes].move_from(src[0..row_bytes]);
        return true;
    }
    let s = src[0..row_bytes];
    let p = prev[0..row_bytes];
    let d = cur[0..row_bytes];
    for i in bpp {
        let pred = anim_png_filter_pred(ftype, 0, p[i], 0);
        let xv: i32 = s[i];
        d[i] = ((xv + pred) & 255) as! u8;
    }
    for i in bpp..row_bytes {
        let li = i - bpp;
        guard li >= 0 && li < row_bytes else { return false; }
        let pred = anim_png_filter_pred(ftype, d[li], p[i], p[li]);
        let xv: i32 = s[i];
        d[i] = ((xv + pred) & 255) as! u8;
    }
    return true;
}

// Reads one 1-channel sample (`bd` in 1, 2, 4, 8, 16) at column `c` from an unfiltered scanline.
fn anim_png_read_sample_1ch(row: const u8[:], c: i64, bd: i32) -> u32, bool {
    guard c >= 0 else { return 0, false; }
    if bd == 16 { return anim_read_u16_be(row, c * 2); }
    if bd == 8 {
        guard c < row.len else { return 0, false; }
        return row[c], true;
    }
    guard bd >= 1 && bd <= 4 else { return 0, false; }
    let bdi = bd as i64;
    let bit_pos = c * bdi;
    let byte_idx = bit_pos >> 3;
    guard byte_idx >= 0 && byte_idx < row.len else { return 0, false; }
    let shift_i = 8 - bdi - (bit_pos & 7);
    guard shift_i >= 0 else { return 0, false; }
    let shift = shift_i as! u32;
    let one: u32 = 1;
    let mask = (one << (bd as! u32)) - 1;
    let bv: u32 = row[byte_idx];
    return (bv >> shift) & mask, true;
}

// Scales a raw grayscale sample at bit depth `bd` to an 8-bit `0..255` intensity.
inline fn anim_png_gray_to_u8(raw_s: u32, bd: i32) -> u8 {
    if bd == 16 { return ((raw_s >> 8) & 255) as! u8; }
    if bd == 8 { return (raw_s & 255) as! u8; }
    if bd == 4 { return ((raw_s * 17) & 255) as! u8; }
    if bd == 2 { return ((raw_s * 85) & 255) as! u8; }
    return if raw_s != 0 { 255 } else { 0 };
}

// Checks whether an RGB8/RGB16 pixel at `row[off..]` matches the PNG `tRNS` color key.
inline fn anim_png_rgb_trns_match(row: const u8[:], off: i64, is16: bool, png: const AnimPngMeta&) -> bool {
    guard png.trns_rgb_valid else { return false; }
    if !is16 {
        guard off >= 0 && off + 3 <= row.len else { return false; }
        let rr: u16 = row[off];
        let rg: u16 = row[off + 1];
        let rb: u16 = row[off + 2];
        return rr == png.trns_r && rg == png.trns_g && rb == png.trns_b;
    }
    let rr, ok0 = anim_read_u16_be(row, off);
    let rg, ok1 = anim_read_u16_be(row, off + 2);
    let rb, ok2 = anim_read_u16_be(row, off + 4);
    guard ok0 && ok1 && ok2 else { return false; }
    return rr == png.trns_r && rg == png.trns_g && rb == png.trns_b;
}

// Converts one Grayscale or Indexed pixel at column `c` of `row` to `RGBA8`.
fn anim_png_px_1ch(row: const u8[:], c: i64, png: const AnimPngMeta&) -> u8, u8, u8, u8, bool {
    let raw_s, ok = anim_png_read_sample_1ch(row, c, png.bit_depth);
    guard ok else { return 0, 0, 0, 0, false; }
    if png.color_type == 0 {
        let g8 = anim_png_gray_to_u8(raw_s, png.bit_depth);
        let a: u8 = if png.trns_rgb_valid && raw_s == png.trns_r { 0 } else { 255 };
        return g8, g8, g8, a, true;
    }
    let idx = raw_s as i64;
    guard idx >= 0 && idx < 256 else { return 0, 0, 0, 0, false; }
    let pi = idx * 3;
    guard pi >= 0 && pi + 2 < 768 else { return 0, 0, 0, 0, false; }
    var r: u8 = 0;
    var g: u8 = 0;
    var b: u8 = 0;
    if idx < png.plte_cnt {
        r = png.plte[pi];
        g = png.plte[pi + 1];
        b = png.plte[pi + 2];
    }
    let a: u8 = if idx < png.trns_cnt { png.trns[idx] } else { 255 };
    return r, g, b, a, true;
}

// Converts one RGB, GrayAlpha, or RGBA pixel (`8`/`16`-bit) at column `c` of `row` to `RGBA8`.
fn anim_png_px_nch(row: const u8[:], c: i64, png: const AnimPngMeta&) -> u8, u8, u8, u8, bool {
    let is16 = png.bit_depth == 16;
    let step: i64 = if is16 { 2 } else { 1 };
    if png.color_type == 4 {
        let off = c * 2 * step;
        guard off >= 0 && off + step < row.len else { return 0, 0, 0, 0, false; }
        let g8 = row[off];
        return g8, g8, g8, row[off + step], true;
    }
    if png.color_type == 6 {
        let off = c * 4 * step;
        guard off >= 0 && off + 3 * step < row.len else { return 0, 0, 0, 0, false; }
        return row[off], row[off + step], row[off + 2 * step], row[off + 3 * step], true;
    }
    let off = c * 3 * step;
    guard off >= 0 && off + 2 * step < row.len else { return 0, 0, 0, 0, false; }
    let a: u8 = if anim_png_rgb_trns_match(row, off, is16, png) { 0 } else { 255 };
    return row[off], row[off + step], row[off + 2 * step], a, true;
}

// Dispatches one pixel sample expansion by color type.
fn anim_png_expand_px(row: const u8[:], c: i64, png: const AnimPngMeta&) -> u8, u8, u8, u8, bool {
    if png.color_type == 0 || png.color_type == 3 {
        return anim_png_px_1ch(row, c, png);
    }
    return anim_png_px_nch(row, c, png);
}

// Expands one unfiltered scanline `row` into packed RGBA8 pixels in `out_rgba`.
fn anim_png_expand_row(
    row: const u8[:], pw: i64, sub_w: i64, x0: i64, dx: i64, dst_y: i64,
    png: const AnimPngMeta&, out_rgba: u8[:],
) -> bool {
    let row_base = dst_y * pw;
    for c in sub_w {
        let r, g, b, a, ok = anim_png_expand_px(row, c, png);
        guard ok else { return false; }
        let off = (row_base + x0 + c * dx) * 4;
        guard off >= 0 && off + 4 <= out_rgba.len else { return false; }
        out_rgba[off] = r;
        out_rgba[off + 1] = g;
        out_rgba[off + 2] = b;
        out_rgba[off + 3] = a;
    }
    return true;
}

// Unfilters one scanline and expands its samples into `out_rgba`.
fn anim_png_step_row(
    ftype:     u8, row_src: const u8[:], prev: const u8[:], cur: u8[:],
    row_bytes: i64, bpp: i64, pw: i64, sub_w: i64, x0: i64, dx: i64, dst_y: i64,
    png:       const AnimPngMeta&, out_rgba: u8[:],
) -> bool {
    guard cur.len >= row_bytes else { return false; }
    guard anim_png_unfilter_row(ftype, row_src, prev, cur, row_bytes, bpp) else { return false; }
    return anim_png_expand_row(cur[0..row_bytes], pw, sub_w, x0, dx, dst_y, png, out_rgba);
}

// Decodes one non-empty PNG pass (full image or one Adam7 pass) starting at `raw[pos0..]`.
fn anim_png_decode_pass(
    raw:    const u8[:], pos0: i64, pw: i64, ph: i64, channels: i64, bpp: i64,
    x0:     i64, dx: i64, y0: i64, dy: i64, png: const AnimPngMeta&,
    line_a: u8[:], line_b: u8[:], out_rgba: u8[:],
) -> i64, bool {
    let sub_w = (pw - x0 + dx - 1) / dx;
    let sub_h = (ph - y0 + dy - 1) / dy;
    let bd: i64 = png.bit_depth;
    let row_bytes = (sub_w * channels * bd + 7) / 8;
    guard row_bytes > 0 && row_bytes <= line_a.len && row_bytes <= line_b.len else { return pos0, false; }
    fill(line_a[0..row_bytes], 0);
    var pos = pos0;
    for r in sub_h {
        let row_end = pos + 1 + row_bytes;
        guard pos >= 0 && pos < raw.len && row_end <= raw.len else { return pos, false; }
        let ftype = raw[pos];
        let row_src = raw[pos + 1..row_end];
        let dst_y = y0 + r * dy;
        let ok = if (r & 1) == 0 {
            anim_png_step_row(
                ftype, row_src, line_a[..], line_b[..],
                row_bytes, bpp, pw, sub_w, x0, dx, dst_y, png, out_rgba,
            )
        } else {
            anim_png_step_row(
                ftype, row_src, line_b[..], line_a[..],
                row_bytes, bpp, pw, sub_w, x0, dx, dst_y, png, out_rgba,
            )
        };
        guard ok else { return pos, false; }
        pos = row_end;
    }
    return pos, true;
}

// Decodes all 7 Adam7 interlaced passes from `raw` into `out_rgba`.
fn anim_png_decode_adam7(
    raw: const u8[:], pw: i64, ph: i64, channels: i64, bpp: i64,
    png: const AnimPngMeta&, line_a: u8[:], line_b: u8[:], out_rgba: u8[:],
) -> bool {
    var pos: i64 = 0;
    for p in 7 {
        guard p >= 0 && p < 7 else { return false; }
        let x0 = ANIM_PNG_X0[p];
        let y0 = ANIM_PNG_Y0[p];
        if pw > x0 && ph > y0 {
            let next_pos, ok = anim_png_decode_pass(
                raw, pos, pw, ph, channels, bpp,
                x0, ANIM_PNG_DX[p], y0, ANIM_PNG_DY[p],
                png, line_a, line_b, out_rgba,
            );
            guard ok else { return false; }
            pos = next_pos;
        }
    }
    return true;
}

// Decodes uncompressed filtered PNG scanlines (`raw`) into packed `RGBA8` pixels (`out_rgba`).
fn anim_png_decode_rgba_rows(
    raw: const u8[:], pw: i64, ph: i64, png: const AnimPngMeta&, out_rgba: u8[>..]&,
) -> DemuxStatus {
    let channels, meta_ok = anim_png_validate(pw, ph, png);
    guard meta_ok else { return DemuxStatus.InvalidHeader; }
    let bd64 = png.bit_depth as i64;
    let bpp = (channels * bd64 + 7) / 8;
    let max_row = (pw * channels * bd64 + 7) / 8;
    let need = pw * ph * 4;
    anim_ensure_u8_len(out_rgba, need, 0);
    guard out_rgba.len >= need else { return DemuxStatus.Corrupted; }
    var line_a: u8[>..] = [];
    var line_b: u8[>..] = [];
    line_a.resize(max_row, 0);
    line_b.resize(max_row, 0);
    if png.interlace == 0 {
        let end_pos, ok = anim_png_decode_pass(
            raw, 0, pw, ph, channels, bpp, 0, 1, 0, 1,
            png, line_a[..], line_b[..], out_rgba[..],
        );
        return if ok && end_pos > 0 { DemuxStatus.Ok } else { DemuxStatus.Corrupted };
    }
    let adam_ok = anim_png_decode_adam7(
        raw, pw, ph, channels, bpp, png, line_a[..], line_b[..], out_rgba[..],
    );
    return if adam_ok { DemuxStatus.Ok } else { DemuxStatus.Corrupted };
}
