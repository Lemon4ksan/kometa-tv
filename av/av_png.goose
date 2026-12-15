// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure-Goose RGBA8 PNG encoder for lossless screenshots (RFC 1950/1951 stored DEFLATE + IEEE CRC32).
namespace kometa_av;

const PNG_MAX_DIM: i64 = 8192;

fn png_push_be32(out: u8[>..]&, v: u32) {
    out.push(((v >> 24) & 0xFF) as! u8);
    out.push(((v >> 16) & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push((v & 0xFF) as! u8);
}

fn png_push_le16(out: u8[>..]&, v: i64) {
    out.push((v & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
}

fn png_crc32_slice(data: const u8[:]) -> u32 {
    var crc: u32 = 0xFFFF_FFFF;
    for b in data {
        let b32: u32 = b;
        crc ^= b32;
        for _ in 8 {
            let mask: u32 = if (crc & 1) != 0 { 0xEDB8_8320 } else { 0 };
            crc = (crc >> 1) ^ mask;
        }
    }
    return crc ^ 0xFFFF_FFFF;
}

fn png_adler_step(s1: u32&, s2: u32&, b: u8) {
    let b32: u32 = b;
    s1 = (s1 + b32) % 65521;
    s2 = (s2 + s1) % 65521;
}

fn png_write_sig_and_ihdr(out: u8[>..]&, w: i32, h: i32) {
    let sig: u8[8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    for b in sig { out.push(b); }
    png_push_be32(out, 13);
    let c_start = out.len;
    out.append("IHDR");
    png_push_be32(out, w as! u32);
    png_push_be32(out, h as! u32);
    out.push(8); // bit depth
    out.push(6); // RGBA
    out.push(0); // deflate
    out.push(0); // adaptive filtering
    out.push(0); // non-interlaced
    let crc = png_crc32_slice(out[c_start..]);
    png_push_be32(out, crc);
}

fn png_write_scanline_block(
    out:     u8[>..]&,
    src_row: const u8[:],
    is_last: bool,
    s1:      u32&,
    s2:      u32&,
) {
    let blk_len = 1 + src_row.len;
    out.push(if is_last { 1 } else { 0 });
    png_push_le16(out, blk_len);
    png_push_le16(out, (~blk_len) & 0xFFFF);
    out.push(0); // filter type 0 (None)
    png_adler_step(s1, s2, 0);
    for b in src_row {
        out.push(b);
        png_adler_step(s1, s2, b);
    }
}

fn png_patch_be32(out: u8[>..]&, off: i64, v: u32) {
    guard off >= 0 && off + 4 <= out.len else { return; }
    out[off] = ((v >> 24) & 0xFF) as! u8;
    out[off + 1] = ((v >> 16) & 0xFF) as! u8;
    out[off + 2] = ((v >> 8) & 0xFF) as! u8;
    out[off + 3] = (v & 0xFF) as! u8;
}

// Encodes top-down `w x h` RGBA8 pixels into a valid PNG byte stream inside `out`.
fn encode_rgba_png(rgba: const u8[:], w: i32, h: i32, out: u8[>..]&) -> bool {
    let w64: i64 = w;
    let h64: i64 = h;
    guard w64 > 0 && h64 > 0 && w64 <= PNG_MAX_DIM && h64 <= PNG_MAX_DIM else { return false; }
    let row_bytes = w64 * 4;
    guard row_bytes + 1 <= 65535 && rgba.len >= row_bytes * h64 else { return false; }

    out.clear();
    png_write_sig_and_ihdr(out, w, h);

    let len_off = out.len;
    png_push_be32(out, 0);
    let idat_type_off = out.len;
    out.append("IDAT");
    let z_start = out.len;
    out.push(0x78); // CMF: DEFLATE, 32K window
    out.push(0x01); // FLG: fastest, valid FCHECK (0x7801 % 31 == 0)

    var s1: u32 = 1;
    var s2: u32 = 0;
    for y in h64 {
        let row_off = y * row_bytes;
        guard row_off >= 0 && row_off + row_bytes <= rgba.len else { return false; }
        png_write_scanline_block(out, rgba[row_off..row_off + row_bytes], y == h64 - 1, s1, s2);
    }

    let adler: u32 = (s2 << 16) | s1;
    png_push_be32(out, adler);
    let payload_len = out.len - z_start;
    png_patch_be32(out, len_off, payload_len as! u32);
    let idat_crc = png_crc32_slice(out[idat_type_off..]);
    png_push_be32(out, idat_crc);

    png_push_be32(out, 0);
    let iend_off = out.len;
    out.append("IEND");
    png_push_be32(out, png_crc32_slice(out[iend_off..]));
    return true;
}
