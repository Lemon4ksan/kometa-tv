// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

// Fixed-point Q14 (scale = 16384) YCbCr -> RGB conversion coefficients.
struct YuvCoeffs {
    y_off: i32,
    cy:    i32,
    rv:    i32,
    gu:    i32,
    gv:    i32,
    bu:    i32,
}

// Branchless Q0 clamp to `[0, 255]`.
inline fn clamp_u8(v: i32) -> u8 {
    let x = v & ~(v >> 31);
    return ((x | ((255 - x) >> 31)) & 255) as! u8;
}

fn yuv_coeffs_limited(cs: ColorSpace) -> YuvCoeffs {
    match cs {
        Bt601 => { return YuvCoeffs { y_off: 16, cy: 19077, rv: 26149, gu: 6419, gv: 13320, bu: 33050 }; },
        Bt709 => { return YuvCoeffs { y_off: 16, cy: 19077, rv: 29372, gu: 3495, gv: 8731, bu: 34609 }; },
        Bt2020 => { return YuvCoeffs { y_off: 16, cy: 19077, rv: 27503, gu: 3068, gv: 10653, bu: 35091 }; },
    }
}

fn yuv_coeffs_full(cs: ColorSpace) -> YuvCoeffs {
    match cs {
        Bt601 => { return YuvCoeffs { y_off: 0, cy: 16384, rv: 22970, gu: 5638, gv: 11700, bu: 29032 }; },
        Bt709 => { return YuvCoeffs { y_off: 0, cy: 16384, rv: 25802, gu: 3069, gv: 7670, bu: 30402 }; },
        Bt2020 => { return YuvCoeffs { y_off: 0, cy: 16384, rv: 24160, gu: 2696, gv: 9361, bu: 30825 }; },
    }
}

// Returns Q14 conversion coefficients for a color space and range.
fn yuv_coeffs(cs: ColorSpace, range: ColorRange) -> YuvCoeffs {
    if range == ColorRange.Full { return yuv_coeffs_full(cs); }
    return yuv_coeffs_limited(cs);
}

fn yuv_coeffs_limited10(cs: ColorSpace) -> YuvCoeffs {
    var c = yuv_coeffs_limited(cs);
    c.y_off = 64;
    return c;
}

fn yuv_coeffs_full10(cs: ColorSpace) -> YuvCoeffs {
    match cs {
        Bt601 => { return YuvCoeffs { y_off: 0, cy: 16336, rv: 22903, gu: 5622, gv: 11666, bu: 28947 }; },
        Bt709 => { return YuvCoeffs { y_off: 0, cy: 16336, rv: 25726, gu: 3060, gv: 7647, bu: 30313 }; },
        Bt2020 => { return YuvCoeffs { y_off: 0, cy: 16336, rv: 24089, gu: 2688, gv: 9334, bu: 30734 }; },
    }
}

// Returns Q16-scale conversion coefficients for 10-bit (`[0..1023]`) YCbCr -> RGB8.
fn yuv_coeffs_10(cs: ColorSpace, range: ColorRange) -> YuvCoeffs {
    if range == ColorRange.Full { return yuv_coeffs_full10(cs); }
    return yuv_coeffs_limited10(cs);
}

fn yuv_coeffs_for_format(fmt: PixelFormat, cs: ColorSpace, range: ColorRange) -> YuvCoeffs {
    if is_10bit_format(fmt) { return yuv_coeffs_10(cs, range); }
    return yuv_coeffs(cs, range);
}

// Converts one YCbCr pixel to `(r, g, b)` using Q14 integer math.
fn yuv_pixel_to_rgb(c: YuvCoeffs, y_u8: u8, u_u8: u8, v_u8: u8) -> u8, u8, u8 {
    let y_i: i32 = y_u8;
    let u_i: i32 = u_u8;
    let v_i: i32 = v_u8;
    let yy:  i32 = (y_i - c.y_off) * c.cy + 8192;
    let du:  i32 = u_i - 128;
    let dv:  i32 = v_i - 128;
    let r = clamp_u8((yy + c.rv * dv) >> 14);
    let g = clamp_u8((yy - c.gu * du - c.gv * dv) >> 14);
    let b = clamp_u8((yy + c.bu * du) >> 14);
    return r, g, b;
}

inline fn read_u10_le(row: const u8[:], byte_off: i64) -> i32 {
    let lo: i32 = row[byte_off];
    let hi: i32 = row[byte_off + 1];
    return (lo | (hi << 8)) & 1023;
}

inline fn write_px4_yuv10(
    dst:     u8[:],
    d:       i64,
    c:       YuvCoeffs,
    y_val:   i32,
    u_val:   i32,
    v_val:   i32,
    is_bgra: bool,
) {
    let yy = (y_val - c.y_off) * c.cy + 32768;
    let du = u_val - 512;
    let dv = v_val - 512;
    let r = clamp_u8((yy + c.rv * dv) >> 16);
    let g = clamp_u8((yy - c.gu * du - c.gv * dv) >> 16);
    let b = clamp_u8((yy + c.bu * du) >> 16);
    if is_bgra {
        write_px4_raw(dst, d, b, g, r);
    } else {
        write_px4_raw(dst, d, r, g, b);
    }
}

inline fn write_px4_raw(dst: u8[:], off: i64, c0: u8, c1: u8, c2: u8) {
    dst[off] = c0;
    dst[off + 1] = c1;
    dst[off + 2] = c2;
    dst[off + 3] = 255;
}

inline fn write_px4_pair_raw(
    dst: u8[:],
    d:   i64,
    c0:  u8,
    c1:  u8,
    c2:  u8,
    c3:  u8,
    c4:  u8,
    c5:  u8,
) {
    dst[d] = c0;
    dst[d + 1] = c1;
    dst[d + 2] = c2;
    dst[d + 3] = 255;
    dst[d + 4] = c3;
    dst[d + 5] = c4;
    dst[d + 6] = c5;
    dst[d + 7] = 255;
}

fn write_px4(dst: u8[:], off: i64, r: u8, g: u8, b: u8, order: RgbaOrder) {
    guard off >= 0 && off + 4 <= dst.len else { return; }
    if order == RgbaOrder.Bgra {
        write_px4_raw(dst, off, b, g, r);
    } else {
        write_px4_raw(dst, off, r, g, b);
    }
}

simd fn convert_gray_row_fast(
    y_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    guard width > 0 && y_row.len >= width else { return; }
    let need_d = width * 4;
    guard dst.len >= need_d else { return; }
    for x in width {
        let y_i: i32 = y_row[x];
        let luma = clamp_u8(((y_i - c.y_off) * c.cy + 8192) >> 14);
        write_px4_raw(dst, x * 4, luma, luma, luma);
    }
}

simd fn convert_gray10_row_fast(
    y_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    let max_w = y_row.len >> 1;
    guard width > 0 && width <= max_w else { return; }
    let need_y = width * 2;
    let need_d = width * 4;
    guard y_row.len >= need_y && dst.len >= need_d else { return; }
    for x in width {
        let y_i = read_u10_le(y_row, x * 2);
        let luma = clamp_u8(((y_i - c.y_off) * c.cy + 32768) >> 16);
        write_px4_raw(dst, x * 4, luma, luma, luma);
    }
}

fn convert_gray_row(
    y_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
    order: RgbaOrder,
) {
    let _ = order;
    convert_gray_row_fast(y_row, dst, width, c);
}

inline fn convert_yuv_row_subx_pairs(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst:     u8[:],
    pairs:   i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    guard pairs > 0 else { return; }
    guard u_row.len >= pairs && v_row.len >= pairs else { return; }
    let even_w = pairs * 2;
    let even_d = pairs * 8;
    guard y_row.len >= even_w && dst.len >= even_d else { return; }
    for cx in pairs {
        let u_i: i32 = u_row[cx];
        let v_i: i32 = v_row[cx];
        let du = u_i - 128;
        let dv = v_i - 128;
        let rv_dv = c.rv * dv + 8192;
        let guv = 8192 - c.gu * du - c.gv * dv;
        let bu_du = c.bu * du + 8192;

        let x0 = cx * 2;
        let y0_i: i32 = y_row[x0];
        let y1_i: i32 = y_row[x0 + 1];
        let yy0 = (y0_i - c.y_off) * c.cy;
        let yy1 = (y1_i - c.y_off) * c.cy;

        let r0 = clamp_u8((yy0 + rv_dv) >> 14);
        let g0 = clamp_u8((yy0 + guv) >> 14);
        let b0 = clamp_u8((yy0 + bu_du) >> 14);
        let r1 = clamp_u8((yy1 + rv_dv) >> 14);
        let g1 = clamp_u8((yy1 + guv) >> 14);
        let b1 = clamp_u8((yy1 + bu_du) >> 14);

        let d = cx * 8;
        if is_bgra {
            write_px4_pair_raw(dst, d, b0, g0, r0, b1, g1, r1);
        } else {
            write_px4_pair_raw(dst, d, r0, g0, b0, r1, g1, b1);
        }
    }
}

inline fn convert_yuv_row_subx_tail(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst:     u8[:],
    x:       i64,
    cx:      i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    guard x >= 0 && x < y_row.len && cx >= 0 && cx < u_row.len && cx < v_row.len else { return; }
    let d = x * 4;
    guard dst.len >= 4 && d >= 0 && d <= dst.len - 4 else { return; }
    let y_i: i32 = y_row[x];
    let u_i: i32 = u_row[cx];
    let v_i: i32 = v_row[cx];
    let yy = (y_i - c.y_off) * c.cy + 8192;
    let du = u_i - 128;
    let dv = v_i - 128;
    let r = clamp_u8((yy + c.rv * dv) >> 14);
    let g = clamp_u8((yy - c.gu * du - c.gv * dv) >> 14);
    let b = clamp_u8((yy + c.bu * du) >> 14);
    if is_bgra {
        write_px4_raw(dst, d, b, g, r);
    } else {
        write_px4_raw(dst, d, r, g, b);
    }
}

simd fn convert_yuv_row_subx_rgba(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    let cw = (width + 1) >> 1;
    guard width > 0 && y_row.len >= width && u_row.len >= cw && v_row.len >= cw && dst.len >= width * 4 else {
        return;
    }
    let pairs = width >> 1;
    if pairs > 0 {
        convert_yuv_row_subx_pairs(y_row, u_row, v_row, dst, pairs, c, false);
    }
    let even_w = pairs * 2;
    if even_w < width {
        convert_yuv_row_subx_tail(y_row, u_row, v_row, dst, even_w, pairs, c, false);
    }
}

simd fn convert_yuv_row_subx_bgra(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    let cw = (width + 1) >> 1;
    guard width > 0 && y_row.len >= width && u_row.len >= cw && v_row.len >= cw && dst.len >= width * 4 else {
        return;
    }
    let pairs = width >> 1;
    if pairs > 0 {
        convert_yuv_row_subx_pairs(y_row, u_row, v_row, dst, pairs, c, true);
    }
    let even_w = pairs * 2;
    if even_w < width {
        convert_yuv_row_subx_tail(y_row, u_row, v_row, dst, even_w, pairs, c, true);
    }
}

inline fn convert_yuv_2rows_subx_pairs(
    y0_row:  const u8[:],
    y1_row:  const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst0:    u8[:],
    dst1:    u8[:],
    pairs:   i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    guard pairs > 0 else { return; }
    guard u_row.len >= pairs && v_row.len >= pairs else { return; }
    let even_w = pairs * 2;
    let even_d = pairs * 8;
    guard y0_row.len >= even_w && y1_row.len >= even_w else { return; }
    guard dst0.len >= even_d && dst1.len >= even_d else { return; }
    for cx in pairs {
        let u_i: i32 = u_row[cx];
        let v_i: i32 = v_row[cx];
        let du = u_i - 128;
        let dv = v_i - 128;
        let rv_dv = c.rv * dv + 8192;
        let guv = 8192 - c.gu * du - c.gv * dv;
        let bu_du = c.bu * du + 8192;

        let x0 = cx * 2;
        let d = cx * 8;
        let y00_i: i32 = y0_row[x0];
        let y01_i: i32 = y0_row[x0 + 1];
        let y10_i: i32 = y1_row[x0];
        let y11_i: i32 = y1_row[x0 + 1];
        let yy00 = (y00_i - c.y_off) * c.cy;
        let yy01 = (y01_i - c.y_off) * c.cy;
        let yy10 = (y10_i - c.y_off) * c.cy;
        let yy11 = (y11_i - c.y_off) * c.cy;

        let r00 = clamp_u8((yy00 + rv_dv) >> 14);
        let g00 = clamp_u8((yy00 + guv) >> 14);
        let b00 = clamp_u8((yy00 + bu_du) >> 14);
        let r01 = clamp_u8((yy01 + rv_dv) >> 14);
        let g01 = clamp_u8((yy01 + guv) >> 14);
        let b01 = clamp_u8((yy01 + bu_du) >> 14);

        let r10 = clamp_u8((yy10 + rv_dv) >> 14);
        let g10 = clamp_u8((yy10 + guv) >> 14);
        let b10 = clamp_u8((yy10 + bu_du) >> 14);
        let r11 = clamp_u8((yy11 + rv_dv) >> 14);
        let g11 = clamp_u8((yy11 + guv) >> 14);
        let b11 = clamp_u8((yy11 + bu_du) >> 14);

        if is_bgra {
            write_px4_pair_raw(dst0, d, b00, g00, r00, b01, g01, r01);
            write_px4_pair_raw(dst1, d, b10, g10, r10, b11, g11, r11);
        } else {
            write_px4_pair_raw(dst0, d, r00, g00, b00, r01, g01, b01);
            write_px4_pair_raw(dst1, d, r10, g10, b10, r11, g11, b11);
        }
    }
}

simd fn convert_yuv_2rows_subx_rgba(
    y0_row: const u8[:],
    y1_row: const u8[:],
    u_row:  const u8[:],
    v_row:  const u8[:],
    dst0:   u8[:],
    dst1:   u8[:],
    width:  i64,
    c:      YuvCoeffs,
) {
    let cw = (width + 1) >> 1;
    guard width > 0 && y0_row.len >= width && y1_row.len >= width else { return; }
    guard u_row.len >= cw && v_row.len >= cw && dst0.len >= width * 4 && dst1.len >= width * 4 else { return; }
    let pairs = width >> 1;
    if pairs > 0 {
        convert_yuv_2rows_subx_pairs(y0_row, y1_row, u_row, v_row, dst0, dst1, pairs, c, false);
    }
    let even_w = pairs * 2;
    if even_w < width {
        convert_yuv_row_subx_tail(y0_row, u_row, v_row, dst0, even_w, pairs, c, false);
        convert_yuv_row_subx_tail(y1_row, u_row, v_row, dst1, even_w, pairs, c, false);
    }
}

simd fn convert_yuv_2rows_subx_bgra(
    y0_row: const u8[:],
    y1_row: const u8[:],
    u_row:  const u8[:],
    v_row:  const u8[:],
    dst0:   u8[:],
    dst1:   u8[:],
    width:  i64,
    c:      YuvCoeffs,
) {
    let cw = (width + 1) >> 1;
    guard width > 0 && y0_row.len >= width && y1_row.len >= width else { return; }
    guard u_row.len >= cw && v_row.len >= cw && dst0.len >= width * 4 && dst1.len >= width * 4 else { return; }
    let pairs = width >> 1;
    if pairs > 0 {
        convert_yuv_2rows_subx_pairs(y0_row, y1_row, u_row, v_row, dst0, dst1, pairs, c, true);
    }
    let even_w = pairs * 2;
    if even_w < width {
        convert_yuv_row_subx_tail(y0_row, u_row, v_row, dst0, even_w, pairs, c, true);
        convert_yuv_row_subx_tail(y1_row, u_row, v_row, dst1, even_w, pairs, c, true);
    }
}

fn convert_yuv_row_subx(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
    order: RgbaOrder,
) {
    if order == RgbaOrder.Bgra {
        convert_yuv_row_subx_bgra(y_row, u_row, v_row, dst, width, c);
    } else {
        convert_yuv_row_subx_rgba(y_row, u_row, v_row, dst, width, c);
    }
}

inline fn convert_yuv_row_444_impl(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst:     u8[:],
    width:   i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    guard width > 0 && y_row.len >= width && u_row.len >= width && v_row.len >= width else {
        return;
    }
    let need_d = width * 4;
    guard dst.len >= need_d else { return; }
    for x in width {
        let y_i: i32 = y_row[x];
        let u_i: i32 = u_row[x];
        let v_i: i32 = v_row[x];
        let yy = (y_i - c.y_off) * c.cy + 8192;
        let du = u_i - 128;
        let dv = v_i - 128;
        let r = clamp_u8((yy + c.rv * dv) >> 14);
        let g = clamp_u8((yy - c.gu * du - c.gv * dv) >> 14);
        let b = clamp_u8((yy + c.bu * du) >> 14);
        let d = x * 4;
        if is_bgra {
            write_px4_raw(dst, d, b, g, r);
        } else {
            write_px4_raw(dst, d, r, g, b);
        }
    }
}

simd fn convert_yuv_row_444_rgba(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    convert_yuv_row_444_impl(y_row, u_row, v_row, dst, width, c, false);
}

simd fn convert_yuv_row_444_bgra(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    convert_yuv_row_444_impl(y_row, u_row, v_row, dst, width, c, true);
}

fn convert_yuv_row_444(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
    order: RgbaOrder,
) {
    if order == RgbaOrder.Bgra {
        convert_yuv_row_444_bgra(y_row, u_row, v_row, dst, width, c);
    } else {
        convert_yuv_row_444_rgba(y_row, u_row, v_row, dst, width, c);
    }
}

inline fn dispatch_yuv_row(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst_row: u8[:],
    width:   i64,
    c:       YuvCoeffs,
    is_444:  bool,
    is_bgra: bool,
) {
    if is_444 {
        if is_bgra {
            convert_yuv_row_444_bgra(y_row, u_row, v_row, dst_row, width, c);
        } else {
            convert_yuv_row_444_rgba(y_row, u_row, v_row, dst_row, width, c);
        }
        return;
    }
    if is_bgra {
        convert_yuv_row_subx_bgra(y_row, u_row, v_row, dst_row, width, c);
    } else {
        convert_yuv_row_subx_rgba(y_row, u_row, v_row, dst_row, width, c);
    }
}

inline fn convert_yuv_row10_subx_pairs(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst:     u8[:],
    pairs:   i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    let max_u = u_row.len >> 1;
    let max_v = v_row.len >> 1;
    guard pairs > 0 && pairs <= max_u && pairs <= max_v else { return; }
    let uv_bytes = pairs * 2;
    let y_bytes = pairs * 4;
    let dst_bytes = pairs * 8;
    guard u_row.len >= uv_bytes && v_row.len >= uv_bytes else { return; }
    guard y_row.len >= y_bytes && dst.len >= dst_bytes else { return; }
    for cx in pairs {
        let uv_off = cx * 2;
        let u_i = read_u10_le(u_row, uv_off);
        let v_i = read_u10_le(v_row, uv_off);
        let du = u_i - 512;
        let dv = v_i - 512;
        let rv_dv = c.rv * dv + 32768;
        let guv = 32768 - c.gu * du - c.gv * dv;
        let bu_du = c.bu * du + 32768;

        let y_off = cx * 4;
        let y0_i = read_u10_le(y_row, y_off);
        let y1_i = read_u10_le(y_row, y_off + 2);
        let yy0 = (y0_i - c.y_off) * c.cy;
        let yy1 = (y1_i - c.y_off) * c.cy;

        let r0 = clamp_u8((yy0 + rv_dv) >> 16);
        let g0 = clamp_u8((yy0 + guv) >> 16);
        let b0 = clamp_u8((yy0 + bu_du) >> 16);
        let r1 = clamp_u8((yy1 + rv_dv) >> 16);
        let g1 = clamp_u8((yy1 + guv) >> 16);
        let b1 = clamp_u8((yy1 + bu_du) >> 16);

        let d = cx * 8;
        if is_bgra {
            write_px4_pair_raw(dst, d, b0, g0, r0, b1, g1, r1);
        } else {
            write_px4_pair_raw(dst, d, r0, g0, b0, r1, g1, b1);
        }
    }
}

inline fn convert_yuv_row10_subx_tail(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst:     u8[:],
    x:       i64,
    cx:      i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    let max_y = y_row.len >> 1;
    let max_u = u_row.len >> 1;
    let max_v = v_row.len >> 1;
    guard x >= 0 && x < max_y && cx >= 0 && cx < max_u && cx < max_v else { return; }
    let y_off = x * 2;
    let uv_off = cx * 2;
    let d = x * 4;
    guard y_off + 2 <= y_row.len && uv_off + 2 <= u_row.len && uv_off + 2 <= v_row.len else { return; }
    guard dst.len >= 4 && d >= 0 && d <= dst.len - 4 else { return; }
    write_px4_yuv10(
        dst, d, c,
        read_u10_le(y_row, y_off), read_u10_le(u_row, uv_off), read_u10_le(v_row, uv_off), is_bgra,
    );
}

inline fn convert_yuv_row10_subx_impl(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst:     u8[:],
    width:   i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    let cw = (width + 1) >> 1;
    let need_y = width * 2;
    let need_uv = cw * 2;
    let need_d = width * 4;
    guard width > 0 && y_row.len >= need_y && u_row.len >= need_uv else { return; }
    guard v_row.len >= need_uv && dst.len >= need_d else { return; }
    let pairs = width >> 1;
    if pairs > 0 {
        convert_yuv_row10_subx_pairs(y_row, u_row, v_row, dst, pairs, c, is_bgra);
    }
    let even_w = pairs * 2;
    if even_w < width {
        convert_yuv_row10_subx_tail(y_row, u_row, v_row, dst, even_w, pairs, c, is_bgra);
    }
}

inline fn convert_yuv_2rows10_subx_pairs(
    y0_row:  const u8[:],
    y1_row:  const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst0:    u8[:],
    dst1:    u8[:],
    pairs:   i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    let max_u = u_row.len >> 1;
    let max_v = v_row.len >> 1;
    guard pairs > 0 && pairs <= max_u && pairs <= max_v else { return; }
    let uv_bytes = pairs * 2;
    let y_bytes = pairs * 4;
    let dst_bytes = pairs * 8;
    guard u_row.len >= uv_bytes && v_row.len >= uv_bytes else { return; }
    guard y0_row.len >= y_bytes && y1_row.len >= y_bytes else { return; }
    guard dst0.len >= dst_bytes && dst1.len >= dst_bytes else { return; }
    for cx in pairs {
        let uv_off = cx * 2;
        let u_i = read_u10_le(u_row, uv_off);
        let v_i = read_u10_le(v_row, uv_off);
        let du = u_i - 512;
        let dv = v_i - 512;
        let rv_dv = c.rv * dv + 32768;
        let guv = 32768 - c.gu * du - c.gv * dv;
        let bu_du = c.bu * du + 32768;

        let y_off = cx * 4;
        let d = cx * 8;
        let yy00 = (read_u10_le(y0_row, y_off) - c.y_off) * c.cy;
        let yy01 = (read_u10_le(y0_row, y_off + 2) - c.y_off) * c.cy;
        let yy10 = (read_u10_le(y1_row, y_off) - c.y_off) * c.cy;
        let yy11 = (read_u10_le(y1_row, y_off + 2) - c.y_off) * c.cy;

        let r00 = clamp_u8((yy00 + rv_dv) >> 16);
        let g00 = clamp_u8((yy00 + guv) >> 16);
        let b00 = clamp_u8((yy00 + bu_du) >> 16);
        let r01 = clamp_u8((yy01 + rv_dv) >> 16);
        let g01 = clamp_u8((yy01 + guv) >> 16);
        let b01 = clamp_u8((yy01 + bu_du) >> 16);

        let r10 = clamp_u8((yy10 + rv_dv) >> 16);
        let g10 = clamp_u8((yy10 + guv) >> 16);
        let b10 = clamp_u8((yy10 + bu_du) >> 16);
        let r11 = clamp_u8((yy11 + rv_dv) >> 16);
        let g11 = clamp_u8((yy11 + guv) >> 16);
        let b11 = clamp_u8((yy11 + bu_du) >> 16);

        if is_bgra {
            write_px4_pair_raw(dst0, d, b00, g00, r00, b01, g01, r01);
            write_px4_pair_raw(dst1, d, b10, g10, r10, b11, g11, r11);
        } else {
            write_px4_pair_raw(dst0, d, r00, g00, b00, r01, g01, b01);
            write_px4_pair_raw(dst1, d, r10, g10, b10, r11, g11, b11);
        }
    }
}

inline fn convert_yuv_2rows10_subx_impl(
    y0_row:  const u8[:],
    y1_row:  const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst0:    u8[:],
    dst1:    u8[:],
    width:   i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    let cw = (width + 1) >> 1;
    let need_y = width * 2;
    let need_uv = cw * 2;
    let need_d = width * 4;
    guard width > 0 && y0_row.len >= need_y && y1_row.len >= need_y else { return; }
    guard u_row.len >= need_uv && v_row.len >= need_uv else { return; }
    guard dst0.len >= need_d && dst1.len >= need_d else { return; }
    let pairs = width >> 1;
    if pairs > 0 {
        convert_yuv_2rows10_subx_pairs(y0_row, y1_row, u_row, v_row, dst0, dst1, pairs, c, is_bgra);
    }
    let even_w = pairs * 2;
    if even_w < width {
        convert_yuv_row10_subx_tail(y0_row, u_row, v_row, dst0, even_w, pairs, c, is_bgra);
        convert_yuv_row10_subx_tail(y1_row, u_row, v_row, dst1, even_w, pairs, c, is_bgra);
    }
}

simd fn convert_yuv_2rows10_subx_rgba(
    y0_row: const u8[:],
    y1_row: const u8[:],
    u_row:  const u8[:],
    v_row:  const u8[:],
    dst0:   u8[:],
    dst1:   u8[:],
    width:  i64,
    c:      YuvCoeffs,
) {
    convert_yuv_2rows10_subx_impl(y0_row, y1_row, u_row, v_row, dst0, dst1, width, c, false);
}

simd fn convert_yuv_2rows10_subx_bgra(
    y0_row: const u8[:],
    y1_row: const u8[:],
    u_row:  const u8[:],
    v_row:  const u8[:],
    dst0:   u8[:],
    dst1:   u8[:],
    width:  i64,
    c:      YuvCoeffs,
) {
    convert_yuv_2rows10_subx_impl(y0_row, y1_row, u_row, v_row, dst0, dst1, width, c, true);
}

simd fn convert_yuv_row10_subx_rgba(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    convert_yuv_row10_subx_impl(y_row, u_row, v_row, dst, width, c, false);
}

simd fn convert_yuv_row10_subx_bgra(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    convert_yuv_row10_subx_impl(y_row, u_row, v_row, dst, width, c, true);
}

inline fn convert_yuv_row10_444_impl(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst:     u8[:],
    width:   i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) {
    let max_y = y_row.len >> 1;
    let max_u = u_row.len >> 1;
    let max_v = v_row.len >> 1;
    guard width > 0 && width <= max_y && width <= max_u && width <= max_v else { return; }
    let need_p = width * 2;
    let need_d = width * 4;
    guard y_row.len >= need_p && u_row.len >= need_p else { return; }
    guard v_row.len >= need_p && dst.len >= need_d else { return; }
    for x in width {
        let off = x * 2;
        write_px4_yuv10(
            dst, x * 4, c,
            read_u10_le(y_row, off), read_u10_le(u_row, off), read_u10_le(v_row, off), is_bgra,
        );
    }
}

simd fn convert_yuv_row10_444_rgba(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    convert_yuv_row10_444_impl(y_row, u_row, v_row, dst, width, c, false);
}

simd fn convert_yuv_row10_444_bgra(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    convert_yuv_row10_444_impl(y_row, u_row, v_row, dst, width, c, true);
}

inline fn dispatch_yuv_row10(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst_row: u8[:],
    width:   i64,
    c:       YuvCoeffs,
    is_444:  bool,
    is_bgra: bool,
) {
    if is_444 {
        if is_bgra {
            convert_yuv_row10_444_bgra(y_row, u_row, v_row, dst_row, width, c);
        } else {
            convert_yuv_row10_444_rgba(y_row, u_row, v_row, dst_row, width, c);
        }
        return;
    }
    if is_bgra {
        convert_yuv_row10_subx_bgra(y_row, u_row, v_row, dst_row, width, c);
    } else {
        convert_yuv_row10_subx_rgba(y_row, u_row, v_row, dst_row, width, c);
    }
}

inline fn convert_gray_row_at(
    f:           const VideoFrame&,
    row:         i64,
    dst_row:     u8[:],
    c:           YuvCoeffs,
    y_row_bytes: i64,
    is_10:       bool,
) -> bool {
    let y_off = row * f.y_stride;
    let y_end = y_off + y_row_bytes;
    guard y_off >= 0 && y_off <= y_end && y_end <= f.y_data.len else { return false; }
    if is_10 {
        convert_gray10_row_fast(f.y_data[y_off..y_end], dst_row, f.width, c);
    } else {
        convert_gray_row_fast(f.y_data[y_off..y_end], dst_row, f.width, c);
    }
    return true;
}

inline fn convert_yuv_row_at(
    f:            const VideoFrame&,
    row:          i64,
    dst_row:      u8[:],
    c:            YuvCoeffs,
    y_row_bytes:  i64,
    uv_row_bytes: i64,
    is_420:       bool,
    is_444:       bool,
    is_10:        bool,
    is_bgra:      bool,
) -> bool {
    let uv_row = if is_420 { row >> 1 } else { row };
    let y_off = row * f.y_stride;
    let y_end = y_off + y_row_bytes;
    let uv_off = uv_row * f.uv_stride;
    let uv_end = uv_off + uv_row_bytes;
    guard y_off >= 0 && y_off <= y_end && y_end <= f.y_data.len else { return false; }
    guard uv_off >= 0 && uv_off <= uv_end && uv_end <= f.u_data.len && uv_end <= f.v_data.len else {
        return false;
    }
    if is_10 {
        dispatch_yuv_row10(
            f.y_data[y_off..y_end], f.u_data[uv_off..uv_end], f.v_data[uv_off..uv_end],
            dst_row, f.width, c, is_444, is_bgra,
        );
    } else {
        dispatch_yuv_row(
            f.y_data[y_off..y_end], f.u_data[uv_off..uv_end], f.v_data[uv_off..uv_end],
            dst_row, f.width, c, is_444, is_bgra,
        );
    }
    return true;
}

fn convert_frame_row(
    f:       const VideoFrame&,
    row:     i64,
    dst_row: u8[:],
    c:       YuvCoeffs,
    order:   RgbaOrder,
) {
    guard f.width > 0 && row >= 0 && row < f.height && dst_row.len >= f.width * 4 else { return; }
    let is_10 = is_10bit_format(f.format);
    let eff_c = if is_10 && (c.y_off == 16 || c.cy == 16384) {
        yuv_coeffs_10(f.color_space, f.color_range)
    } else {
        c
    };
    let pb: i64 = if is_10 { 2 } else { 1 };
    if is_gray_format(f.format) {
        let _ = convert_gray_row_at(f, row, dst_row, eff_c, f.width * pb, is_10);
        return;
    }
    guard f.chroma_width > 0 else { return; }
    let _ = convert_yuv_row_at(
        f, row, dst_row, eff_c, f.width * pb, f.chroma_width * pb,
        is_420_format(f.format), is_444_format(f.format), is_10, order == RgbaOrder.Bgra,
    );
}

fn convert_gray_frame(
    f:       const VideoFrame&,
    out_buf: u8[:],
    stride:  i64,
    c:       YuvCoeffs,
    is_10:   bool,
) -> VideoError {
    guard f.width > 0 && f.height > 0 else { return VideoError.InvalidDimensions; }
    let row_bytes = f.width * 4;
    let y_row_bytes = if is_10 { f.width * 2 } else { f.width };
    for row in f.height {
        let dst_off = row * stride;
        let dst_end = dst_off + row_bytes;
        guard dst_off >= 0 && dst_off <= dst_end && dst_end <= out_buf.len else {
            return VideoError.InvalidDimensions;
        }
        if !convert_gray_row_at(f, row, out_buf[dst_off..dst_end], c, y_row_bytes, is_10) {
            return VideoError.InvalidDimensions;
        }
    }
    return VideoError.Ok;
}

inline fn dispatch_yuv_2rows(
    y0_row:  const u8[:],
    y1_row:  const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    dst0:    u8[:],
    dst1:    u8[:],
    width:   i64,
    c:       YuvCoeffs,
    is_10:   bool,
    is_bgra: bool,
) {
    if is_10 {
        if is_bgra {
            convert_yuv_2rows10_subx_bgra(y0_row, y1_row, u_row, v_row, dst0, dst1, width, c);
        } else {
            convert_yuv_2rows10_subx_rgba(y0_row, y1_row, u_row, v_row, dst0, dst1, width, c);
        }
        return;
    }
    if is_bgra {
        convert_yuv_2rows_subx_bgra(y0_row, y1_row, u_row, v_row, dst0, dst1, width, c);
    } else {
        convert_yuv_2rows_subx_rgba(y0_row, y1_row, u_row, v_row, dst0, dst1, width, c);
    }
}

inline fn convert_yuv_420_pair_at(
    f:            const VideoFrame&,
    uv_row:       i64,
    out_buf:      u8[:],
    stride:       i64,
    row_bytes:    i64,
    c:            YuvCoeffs,
    y_row_bytes:  i64,
    uv_row_bytes: i64,
    is_10:        bool,
    is_bgra:      bool,
) -> bool {
    let row0 = uv_row * 2;
    let row1 = row0 + 1;
    let dst0_off = row0 * stride;
    let dst0_end = dst0_off + row_bytes;
    let dst1_off = row1 * stride;
    let dst1_end = dst1_off + row_bytes;
    let y0_off = row0 * f.y_stride;
    let y0_end = y0_off + y_row_bytes;
    let y1_off = row1 * f.y_stride;
    let y1_end = y1_off + y_row_bytes;
    let uv_off = uv_row * f.uv_stride;
    let uv_end = uv_off + uv_row_bytes;
    guard dst0_off >= 0 && dst0_off <= dst0_end && dst0_end <= out_buf.len else { return false; }
    guard dst1_off >= 0 && dst1_off <= dst1_end && dst1_end <= out_buf.len else { return false; }
    guard y0_off >= 0 && y0_off <= y0_end && y0_end <= f.y_data.len else { return false; }
    guard y1_off >= 0 && y1_off <= y1_end && y1_end <= f.y_data.len else { return false; }
    guard uv_off >= 0 && uv_off <= uv_end && uv_end <= f.u_data.len && uv_end <= f.v_data.len else {
        return false;
    }
    dispatch_yuv_2rows(
        f.y_data[y0_off..y0_end], f.y_data[y1_off..y1_end],
        f.u_data[uv_off..uv_end], f.v_data[uv_off..uv_end],
        out_buf[dst0_off..dst0_end], out_buf[dst1_off..dst1_end],
        f.width, c, is_10, is_bgra,
    );
    return true;
}

fn convert_yuv_420_frame(
    f:            const VideoFrame&,
    out_buf:      u8[:],
    stride:       i64,
    c:            YuvCoeffs,
    y_row_bytes:  i64,
    uv_row_bytes: i64,
    is_10:        bool,
    is_bgra:      bool,
) -> VideoError {
    let row_bytes = f.width * 4;
    let pair_rows = f.height >> 1;
    for r in pair_rows {
        if !convert_yuv_420_pair_at(
            f, r, out_buf, stride, row_bytes, c, y_row_bytes, uv_row_bytes, is_10, is_bgra,
        ) {
            return VideoError.InvalidDimensions;
        }
    }
    let even_h = pair_rows * 2;
    if even_h < f.height {
        let dst_off = even_h * stride;
        let dst_end = dst_off + row_bytes;
        guard dst_off >= 0 && dst_off <= dst_end && dst_end <= out_buf.len else {
            return VideoError.InvalidDimensions;
        }
        if !convert_yuv_row_at(
            f, even_h, out_buf[dst_off..dst_end], c, y_row_bytes, uv_row_bytes,
            true, false, is_10, is_bgra,
        ) {
            return VideoError.InvalidDimensions;
        }
    }
    return VideoError.Ok;
}

fn convert_yuv_frame(
    f:       const VideoFrame&,
    out_buf: u8[:],
    stride:  i64,
    c:       YuvCoeffs,
    is_420:  bool,
    is_444:  bool,
    is_10:   bool,
    is_bgra: bool,
) -> VideoError {
    guard f.width > 0 && f.height > 0 && f.chroma_width > 0 else { return VideoError.InvalidDimensions; }
    let pb: i64 = if is_10 { 2 } else { 1 };
    let y_row_bytes = f.width * pb;
    let uv_row_bytes = f.chroma_width * pb;
    if is_420 {
        return convert_yuv_420_frame(f, out_buf, stride, c, y_row_bytes, uv_row_bytes, is_10, is_bgra);
    }
    let row_bytes = f.width * 4;
    for row in f.height {
        let dst_off = row * stride;
        let dst_end = dst_off + row_bytes;
        guard dst_off >= 0 && dst_off <= dst_end && dst_end <= out_buf.len else {
            return VideoError.InvalidDimensions;
        }
        if !convert_yuv_row_at(
            f, row, out_buf[dst_off..dst_end], c, y_row_bytes, uv_row_bytes,
            false, is_444, is_10, is_bgra,
        ) {
            return VideoError.InvalidDimensions;
        }
    }
    return VideoError.Ok;
}

simd fn copy_rgba8_row_bgra(dst: u8[:], src: const u8[:], w: i64) {
    guard w > 0 && dst.len >= w * 4 && src.len >= w * 4 else { return; }
    for x in w {
        let p = x * 4;
        dst[p] = src[p + 2];
        dst[p + 1] = src[p + 1];
        dst[p + 2] = src[p];
        dst[p + 3] = src[p + 3];
    }
}

fn copy_rgba8_frame(
    f:       const VideoFrame&,
    out_buf: u8[:],
    stride:  i64,
    is_bgra: bool,
) -> VideoError {
    guard f.width > 0 && f.height > 0 else { return VideoError.InvalidDimensions; }
    let row_bytes = f.width * 4;
    for row in f.height {
        let soff = row * f.y_stride;
        let send = soff + row_bytes;
        let doff = row * stride;
        let dend = doff + row_bytes;
        guard soff >= 0 && soff <= send && send <= f.y_data.len else { return VideoError.InvalidDimensions; }
        guard doff >= 0 && doff <= dend && dend <= out_buf.len else { return VideoError.InvalidDimensions; }
        if is_bgra {
            copy_rgba8_row_bgra(out_buf[doff..dend], f.y_data[soff..send], f.width);
        } else {
            out_buf[doff..dend].move_from(f.y_data[soff..send]);
        }
    }
    return VideoError.Ok;
}

// Converts planar `VideoFrame` pixels into packed 32-bit `RGBA8` or `BGRA8`.
// `out_stride` must be `>= f.width * 4` (or `0` to default to `f.width * 4`).
struct HdrParams {
    c:        YuvCoeffs,
    inv_lw2:  f32,
    use_2020: bool,
    is_444:   bool,
    is_10:    bool,
    is_bgra:  bool,
}

fn hdr_log2(x: f64) -> f64 {
    guard x > 0.0 else { return -1024.0; }
    var m = x;
    var exp: i64 = 0;
    while m >= 2.0 {
        m *= 0.5;
        exp += 1;
    }
    while m < 1.0 {
        m *= 2.0;
        exp -= 1;
    }
    let u = (m - 1.0) / (m + 1.0);
    let u2 = u * u;
    var p: f64 = 1.0 / 11.0;
    p = p * u2 + (1.0 / 9.0);
    p = p * u2 + (1.0 / 7.0);
    p = p * u2 + (1.0 / 5.0);
    p = p * u2 + (1.0 / 3.0);
    p = p * u2 + 1.0;
    return exp + 2.0 * u * p * 1.4426950408889634;
}

fn hdr_exp2(x: f64) -> f64 {
    let xc = clamp(x, -64.0, 64.0);
    var k: i64 = xc as! i64;
    var f: f64 = xc - k;
    if f > 0.5 {
        f -= 1.0;
        k += 1;
    } else if f < -0.5 {
        f += 1.0;
        k -= 1;
    }
    let y = f * 0.6931471805599453;
    var p: f64 = 1.0 / 5040.0;
    p = p * y + (1.0 / 720.0);
    p = p * y + (1.0 / 120.0);
    p = p * y + (1.0 / 24.0);
    p = p * y + (1.0 / 6.0);
    p = p * y + 0.5;
    p = p * y + 1.0;
    var res = p * y + 1.0;
    var rem_k = if k >= 0 { k } else { -k };
    var base: f64 = if k >= 0 { 2.0 } else { 0.5 };
    while rem_k > 0 {
        if (rem_k & 1) != 0 { res *= base; }
        base *= base;
        rem_k >>= 1;
    }
    return res;
}

inline fn hdr_pow(base: f64, exp: f64) -> f64 {
    guard base > 0.0 else { return 0.0; }
    return hdr_exp2(hdr_log2(base) * exp);
}

fn hdr_pq_eotf_sdr(v: f64) -> f32 {
    guard v > 0.0 else { return 0.0; }
    let vp = hdr_pow(v, 1.0 / 78.84375);
    let num = vp - 0.8359375;
    guard num > 0.0 else { return 0.0; }
    let den = 18.8515625 - 18.6875 * vp;
    guard den > 1e-12 else { return 0.0; }
    let lin = hdr_pow(num / den, 1.0 / 0.1593017578125);
    return (lin * (10000.0 / 203.0)) as f32;
}

fn hdr_hlg_eotf_sdr(v: f64) -> f32 {
    guard v > 0.0 else { return 0.0; }
    var e: f64 = 0.0;
    if v <= 0.5 {
        e = (v * v) / 3.0;
    } else {
        let a: f64 = 0.17883277;
        let b: f64 = 0.28466892;
        let c: f64 = 0.55991073;
        e = (hdr_exp2(((v - c) / a) * 1.4426950408889634) + b) / 12.0;
    }
    guard e > 0.0 else { return 0.0; }
    return (hdr_pow(e, 1.2) * (1000.0 / 203.0)) as f32;
}

fn hdr_init_eotf_lut(lut: f32[:], is_hlg: bool) {
    guard lut.len >= 1024 else { return; }
    for i in 1024 {
        let v: f64 = i / 1023.0;
        lut[i] = if is_hlg { hdr_hlg_eotf_sdr(v) } else { hdr_pq_eotf_sdr(v) };
    }
}

fn hdr_init_srgb_lut(lut: u8[:]) {
    guard lut.len >= 4096 else { return; }
    for i in 4096 {
        let x: f64 = i / 4095.0;
        let s: f64 = if x <= 0.0031308 {
            12.92 * x
        } else {
            1.055 * hdr_pow(x, 1.0 / 2.4) - 0.055
        };
        lut[i] = clamp_u8((s * 255.0 + 0.5) as! i32);
    }
}

inline fn hdr_scale_coeff_1023(v: i32) -> i32 {
    return (v * 1023 + 510) / 1020;
}

fn hdr_yuv_coeffs(cs: ColorSpace, range: ColorRange, is_10: bool) -> YuvCoeffs {
    if is_10 && range == ColorRange.Full { return yuv_coeffs_full(cs); }
    let base = yuv_coeffs(cs, range);
    return YuvCoeffs {
        y_off: if is_10 && range == ColorRange.Limited { 64 } else { base.y_off },
        cy:    hdr_scale_coeff_1023(base.cy),
        rv:    hdr_scale_coeff_1023(base.rv),
        gu:    hdr_scale_coeff_1023(base.gu),
        gv:    hdr_scale_coeff_1023(base.gv),
        bu:    hdr_scale_coeff_1023(base.bu),
    };
}

inline fn hdr_srgb_u8(srgb_lut: const u8[:], x: f32) -> u8 {
    guard srgb_lut.len >= 4096 else { return 0; }
    if x <= 0.0 { return 0; }
    if x >= 1.0 { return 255; }
    let idx = ((x * 4095.0 + 0.5) as! i64) & 4095;
    return srgb_lut[idx];
}

fn hdr_tonemap_rgb10(
    r_i:      i32,
    g_i:      i32,
    b_i:      i32,
    eotf_lut: const f32[:],
    srgb_lut: const u8[:],
    use_2020: bool,
    inv_lw2:  f32,
) -> u8, u8, u8 {
    guard eotf_lut.len >= 1024 && srgb_lut.len >= 4096 else { return 0, 0, 0; }
    let ri = (clamp(r_i, 0, 1023) as! i64) & 1023;
    let gi = (clamp(g_i, 0, 1023) as! i64) & 1023;
    let bi = (clamp(b_i, 0, 1023) as! i64) & 1023;
    var r = eotf_lut[ri];
    var g = eotf_lut[gi];
    var b = eotf_lut[bi];
    if use_2020 {
        let r7: f32 = 1.6604910 * r - 0.5876411 * g - 0.0728499 * b;
        let g7: f32 = -0.1245505 * r + 1.1328999 * g - 0.0083494 * b;
        let b7: f32 = -0.0181508 * r - 0.1005789 * g + 1.1187297 * b;
        r = if r7 > 0.0 { r7 } else { 0.0 };
        g = if g7 > 0.0 { g7 } else { 0.0 };
        b = if b7 > 0.0 { b7 } else { 0.0 };
    }
    let lum:   f32 = 0.2126 * r + 0.7152 * g + 0.0722 * b;
    let scale: f32 = (1.0 + lum * inv_lw2) / (1.0 + lum);
    return hdr_srgb_u8(srgb_lut, r * scale),
        hdr_srgb_u8(srgb_lut, g * scale),
        hdr_srgb_u8(srgb_lut, b * scale);
}

inline fn hdr_write_pixel(
    dst_row:  u8[:],
    d:        i64,
    r_i:      i32,
    g_i:      i32,
    b_i:      i32,
    p:        HdrParams,
    eotf_lut: const f32[:],
    srgb_lut: const u8[:],
) {
    guard d >= 0 && d + 4 <= dst_row.len else { return; }
    let r, g, b = hdr_tonemap_rgb10(r_i, g_i, b_i, eotf_lut, srgb_lut, p.use_2020, p.inv_lw2);
    if p.is_bgra {
        write_px4_raw(dst_row, d, b, g, r);
    } else {
        write_px4_raw(dst_row, d, r, g, b);
    }
}

inline fn hdr_write_yuv_sample(
    dst_row:  u8[:],
    d:        i64,
    y_v:      i32,
    u_v:      i32,
    v_v:      i32,
    c_mid:    i32,
    round:    i32,
    shift:    u32,
    p:        HdrParams,
    eotf_lut: const f32[:],
    srgb_lut: const u8[:],
) {
    let yy = (y_v - p.c.y_off) * p.c.cy + round;
    let du = u_v - c_mid;
    let dv = v_v - c_mid;
    let r_i = (yy + p.c.rv * dv) >> shift;
    let g_i = (yy - p.c.gu * du - p.c.gv * dv) >> shift;
    let b_i = (yy + p.c.bu * du) >> shift;
    hdr_write_pixel(dst_row, d, r_i, g_i, b_i, p, eotf_lut, srgb_lut);
}

fn hdr_convert_gray_row(
    y_row:    const u8[:],
    dst_row:  u8[:],
    width:    i64,
    p:        HdrParams,
    eotf_lut: const f32[:],
    srgb_lut: const u8[:],
) {
    let pb: i64 = if p.is_10 { 2 } else { 1 };
    guard width > 0 && y_row.len >= width * pb && dst_row.len >= width * 4 else { return; }
    guard eotf_lut.len >= 1024 && srgb_lut.len >= 4096 else { return; }
    let c = p.c;
    let round: i32 = if p.is_10 { 8192 } else { 2048 };
    let shift: u32 = if p.is_10 { 14 } else { 12 };
    for x in width {
        let y_v = if p.is_10 { read_u10_le(y_row, x * 2) } else { y_row[x] as! i32 };
        let luma_i = ((y_v - c.y_off) * c.cy + round) >> shift;
        hdr_write_pixel(dst_row, x * 4, luma_i, luma_i, luma_i, p, eotf_lut, srgb_lut);
    }
}

fn hdr_convert_yuv_row8(
    y_row:    const u8[:],
    u_row:    const u8[:],
    v_row:    const u8[:],
    dst_row:  u8[:],
    width:    i64,
    cw:       i64,
    c_shift:  i64,
    p:        HdrParams,
    eotf_lut: const f32[:],
    srgb_lut: const u8[:],
) {
    guard width > 0 && cw > 0 && dst_row.len >= width * 4 else { return; }
    guard y_row.len >= width && u_row.len >= cw && v_row.len >= cw else { return; }
    guard eotf_lut.len >= 1024 && srgb_lut.len >= 4096 else { return; }
    for x in width {
        let cx = min(x >> c_shift, cw - 1);
        let y_v: i32 = y_row[x];
        let u_v: i32 = u_row[cx];
        let v_v: i32 = v_row[cx];
        hdr_write_yuv_sample(dst_row, x * 4, y_v, u_v, v_v, 128, 2048, 12, p, eotf_lut, srgb_lut);
    }
}

fn hdr_convert_yuv_row10(
    y_row:    const u8[:],
    u_row:    const u8[:],
    v_row:    const u8[:],
    dst_row:  u8[:],
    width:    i64,
    cw:       i64,
    c_shift:  i64,
    p:        HdrParams,
    eotf_lut: const f32[:],
    srgb_lut: const u8[:],
) {
    guard width > 0 && cw > 0 && dst_row.len >= width * 4 else { return; }
    guard y_row.len >= width * 2 && u_row.len >= cw * 2 && v_row.len >= cw * 2 else { return; }
    guard eotf_lut.len >= 1024 && srgb_lut.len >= 4096 else { return; }
    for x in width {
        let cx = min(x >> c_shift, cw - 1);
        let y_v = read_u10_le(y_row, x * 2);
        let u_v = read_u10_le(u_row, cx * 2);
        let v_v = read_u10_le(v_row, cx * 2);
        hdr_write_yuv_sample(dst_row, x * 4, y_v, u_v, v_v, 512, 8192, 14, p, eotf_lut, srgb_lut);
    }
}

fn hdr_convert_gray_rows(
    f:        const VideoFrame&,
    out_buf:  u8[:],
    stride:   i64,
    p:        HdrParams,
    eotf_lut: const f32[:],
    srgb_lut: const u8[:],
) -> VideoError {
    let pb: i64 = if p.is_10 { 2 } else { 1 };
    let row_bytes = f.width * 4;
    let y_row_bytes = f.width * pb;
    for row in f.height {
        let dst_off = row * stride;
        let y_off = row * f.y_stride;
        guard dst_off >= 0 && dst_off + row_bytes <= out_buf.len else { return VideoError.InvalidDimensions; }
        guard y_off >= 0 && y_off + y_row_bytes <= f.y_data.len else { return VideoError.InvalidDimensions; }
        hdr_convert_gray_row(
            f.y_data[y_off..y_off + y_row_bytes], out_buf[dst_off..dst_off + row_bytes],
            f.width, p, eotf_lut, srgb_lut,
        );
    }
    return VideoError.Ok;
}

fn hdr_convert_yuv_row_at(
    f:            const VideoFrame&,
    row:          i64,
    dst_row:      u8[:],
    y_row_bytes:  i64,
    uv_row_bytes: i64,
    cw:           i64,
    c_shift:      i64,
    is_420:       bool,
    p:            HdrParams,
    eotf_lut:     const f32[:],
    srgb_lut:     const u8[:],
) -> bool {
    let uv_row = if is_420 { row >> 1 } else { row };
    let y_off = row * f.y_stride;
    let uv_off = uv_row * f.uv_stride;
    guard y_off >= 0 && y_off + y_row_bytes <= f.y_data.len else { return false; }
    guard uv_off >= 0 && uv_off + uv_row_bytes <= f.u_data.len && uv_off + uv_row_bytes <= f.v_data.len else {
        return false;
    }
    if p.is_10 {
        hdr_convert_yuv_row10(
            f.y_data[y_off..y_off + y_row_bytes], f.u_data[uv_off..uv_off + uv_row_bytes],
            f.v_data[uv_off..uv_off + uv_row_bytes], dst_row, f.width, cw, c_shift, p, eotf_lut, srgb_lut,
        );
    } else {
        hdr_convert_yuv_row8(
            f.y_data[y_off..y_off + y_row_bytes], f.u_data[uv_off..uv_off + uv_row_bytes],
            f.v_data[uv_off..uv_off + uv_row_bytes], dst_row, f.width, cw, c_shift, p, eotf_lut, srgb_lut,
        );
    }
    return true;
}

fn hdr_convert_yuv_rows(
    f:        const VideoFrame&,
    out_buf:  u8[:],
    stride:   i64,
    p:        HdrParams,
    eotf_lut: const f32[:],
    srgb_lut: const u8[:],
) -> VideoError {
    guard f.chroma_width > 0 else { return VideoError.InvalidDimensions; }
    let pb: i64 = if p.is_10 { 2 } else { 1 };
    let row_bytes = f.width * 4;
    let y_row_bytes = f.width * pb;
    let uv_row_bytes = f.chroma_width * pb;
    let cw = if p.is_444 { f.width } else { (f.width + 1) >> 1 };
    let c_shift: i64 = if p.is_444 { 0 } else { 1 };
    let is_420 = is_420_format(f.format);
    for row in f.height {
        let dst_off = row * stride;
        guard dst_off >= 0 && dst_off + row_bytes <= out_buf.len else { return VideoError.InvalidDimensions; }
        if !hdr_convert_yuv_row_at(
            f, row, out_buf[dst_off..dst_off + row_bytes], y_row_bytes, uv_row_bytes,
            cw, c_shift, is_420, p, eotf_lut, srgb_lut,
        ) {
            return VideoError.InvalidDimensions;
        }
    }
    return VideoError.Ok;
}

fn simd_convert_hdr_frame(
    f:        const VideoFrame&,
    out_buf:  u8[:],
    stride:   i64,
    c:        YuvCoeffs,
    use_2020: bool,
    is_444:   bool,
    is_10:    bool,
    is_bgra:  bool,
) -> bool {
    let subsampling: i32 = if is_gray_format(f.format) {
        3
    } else if is_444 {
        2
    } else if is_420_format(f.format) {
        0
    } else {
        1
    };
    let rc = ktv_hdr10_to_rgba8(
        f.y_data[..], f.u_data[..], f.v_data[..], out_buf,
        f.width, f.height, f.y_stride, f.uv_stride, stride,
        c.y_off, c.cy, c.rv, c.gu, c.gv, c.bu,
        f.transfer_chars, if use_2020 { 1 } else { 0 },
        subsampling, if is_10 { 1 } else { 0 }, if is_bgra { 1 } else { 0 },
    );
    return rc == 0;
}

fn convert_hdr_frame(
    f:       const VideoFrame&,
    out_buf: u8[:],
    stride:  i64,
    is_bgra: bool,
) -> VideoError {
    guard f.width > 0 && f.height > 0 else { return VideoError.InvalidDimensions; }
    let is_hlg = f.transfer_chars == 18;
    let is_10 = is_10bit_format(f.format);
    let c = hdr_yuv_coeffs(f.color_space, f.color_range, is_10);
    let use_2020 = f.color_primaries == 9;
    let is_444 = is_444_format(f.format);
    if simd_enabled() && simd_convert_hdr_frame(f, out_buf, stride, c, use_2020, is_444, is_10, is_bgra) {
        return VideoError.Ok;
    }

    var eotf_lut: f32[1024] = [0.0; 1024];
    var srgb_lut: u8[4096]  = [0; 4096];
    hdr_init_eotf_lut(eotf_lut[..], is_hlg);
    hdr_init_srgb_lut(srgb_lut[..]);

    let l_white: f32 = if is_hlg { 1000.0 / 203.0 } else { 10000.0 / 203.0 };
    let p = HdrParams {
        c:        c,
        inv_lw2:  1.0 / (l_white * l_white),
        use_2020: use_2020,
        is_444:   is_444,
        is_10:    is_10,
        is_bgra:  is_bgra,
    };
    if is_gray_format(f.format) {
        return hdr_convert_gray_rows(f, out_buf, stride, p, eotf_lut[..], srgb_lut[..]);
    }
    return hdr_convert_yuv_rows(f, out_buf, stride, p, eotf_lut[..], srgb_lut[..]);
}

fn simd_convert_sdr_frame(
    f:       const VideoFrame&,
    out_buf: u8[:],
    stride:  i64,
    c:       YuvCoeffs,
    is_bgra: bool,
) -> bool {
    let bgra_i: i32 = if is_bgra { 1 } else { 0 };
    let y = f.y_data[..];
    let u = f.u_data[..];
    let v = f.v_data[..];
    var rc: i32 = -1;
    match f.format {
        Rgba8 => {
            if is_bgra {
                rc = ktv_rgba8_to_bgra(y, out_buf, f.width, f.height, f.y_stride, stride);
            }
        },
        Gray8 => { rc = ktv_gray8_to_rgba(y, out_buf, f.width, f.height, f.y_stride, stride, c.y_off, c.cy); },
        Gray10le => { rc = ktv_gray10_to_rgba(y, out_buf, f.width, f.height, f.y_stride, stride, c.y_off, c.cy); },
        Yuv420p => {
            rc = ktv_yuv420_to_rgba(
                y, u, v, out_buf, f.width, f.height, f.y_stride, f.uv_stride, stride,
                c.y_off, c.cy, c.rv, c.gu, c.gv, c.bu, bgra_i,
            );
        },
        Yuv420p10le => {
            rc = ktv_yuv420p10_to_rgba(
                y, u, v, out_buf, f.width, f.height, f.y_stride, f.uv_stride, stride,
                c.y_off, c.cy, c.rv, c.gu, c.gv, c.bu, bgra_i,
            );
        },
        Yuv422p => {
            rc = ktv_yuv422_to_rgba(
                y, u, v, out_buf, f.width, f.height, f.y_stride, f.uv_stride, stride,
                c.y_off, c.cy, c.rv, c.gu, c.gv, c.bu, bgra_i,
            );
        },
        Yuv422p10le => {
            rc = ktv_yuv422p10_to_rgba(
                y, u, v, out_buf, f.width, f.height, f.y_stride, f.uv_stride, stride,
                c.y_off, c.cy, c.rv, c.gu, c.gv, c.bu, bgra_i,
            );
        },
        Yuv444p => {
            rc = ktv_yuv444_to_rgba(
                y, u, v, out_buf, f.width, f.height, f.y_stride, f.uv_stride, stride,
                c.y_off, c.cy, c.rv, c.gu, c.gv, c.bu, bgra_i,
            );
        },
        Yuv444p10le => {
            rc = ktv_yuv444p10_to_rgba(
                y, u, v, out_buf, f.width, f.height, f.y_stride, f.uv_stride, stride,
                c.y_off, c.cy, c.rv, c.gu, c.gv, c.bu, bgra_i,
            );
        },
    }
    return rc == 0;
}

// Converts planar `VideoFrame` pixels into packed 32-bit `RGBA8` or `BGRA8`.
// `out_stride` must be `>= f.width * 4` (or `0` to default to `f.width * 4`).
fn to_rgba8(
    f:          const VideoFrame&,
    out_buf:    u8[:],
    out_stride: i64       = 0,
    order:      RgbaOrder = RgbaOrder.Rgba,
) -> VideoError {
    guard f.is_valid() else { return VideoError.InvalidDimensions; }
    let stride = if out_stride > 0 { out_stride } else { f.width * 4 };
    guard stride >= f.width * 4 && out_buf.len >= stride * f.height else {
        return VideoError.BufferTooSmall;
    }

    let is_bgra = order == RgbaOrder.Bgra;
    if (f.transfer_chars == 16 || f.transfer_chars == 18) && f.format != PixelFormat.Rgba8 {
        return convert_hdr_frame(f, out_buf, stride, is_bgra);
    }

    let coeffs = yuv_coeffs_for_format(f.format, f.color_space, f.color_range);
    if simd_enabled() && simd_convert_sdr_frame(f, out_buf, stride, coeffs, is_bgra) {
        return VideoError.Ok;
    }
    match f.format {
        Rgba8 => { return copy_rgba8_frame(f, out_buf, stride, is_bgra); },
        Gray8 => { return convert_gray_frame(f, out_buf, stride, coeffs, false); },
        Gray10le => { return convert_gray_frame(f, out_buf, stride, coeffs, true); },
        Yuv420p => { return convert_yuv_frame(f, out_buf, stride, coeffs, true, false, false, is_bgra); },
        Yuv420p10le => { return convert_yuv_frame(f, out_buf, stride, coeffs, true, false, true, is_bgra); },
        Yuv422p => { return convert_yuv_frame(f, out_buf, stride, coeffs, false, false, false, is_bgra); },
        Yuv422p10le => { return convert_yuv_frame(f, out_buf, stride, coeffs, false, false, true, is_bgra); },
        Yuv444p => { return convert_yuv_frame(f, out_buf, stride, coeffs, false, true, false, is_bgra); },
        Yuv444p10le => { return convert_yuv_frame(f, out_buf, stride, coeffs, false, true, true, is_bgra); },
    }
}
