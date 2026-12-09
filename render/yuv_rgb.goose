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

fn convert_gray_row_fast(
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

fn convert_yuv_row_subx_rgba(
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

fn convert_yuv_row_subx_bgra(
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

fn convert_yuv_row_444_rgba(
    y_row: const u8[:],
    u_row: const u8[:],
    v_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
) {
    convert_yuv_row_444_impl(y_row, u_row, v_row, dst, width, c, false);
}

fn convert_yuv_row_444_bgra(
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

fn convert_frame_row(
    f:       const VideoFrame&,
    row:     i64,
    dst_row: u8[:],
    c:       YuvCoeffs,
    order:   RgbaOrder,
) {
    let y_off = row * f.y_stride;
    let y_end = y_off + f.width;
    guard f.width > 0 && y_off >= 0 && y_off <= y_end && y_end <= f.y_data.len else { return; }
    let y_row = f.y_data[y_off..y_end];
    if f.format == PixelFormat.Gray8 {
        convert_gray_row_fast(y_row, dst_row, f.width, c);
        return;
    }
    let uv_row_idx = if f.format == PixelFormat.Yuv420p { row >> 1 } else { row };
    let uv_off = uv_row_idx * f.uv_stride;
    let uv_end = uv_off + f.chroma_width;
    guard f.chroma_width > 0 && uv_off >= 0 && uv_off <= uv_end &&
        uv_end <= f.u_data.len && uv_end <= f.v_data.len else {
        return;
    }
    dispatch_yuv_row(
        y_row,
        f.u_data[uv_off..uv_end],
        f.v_data[uv_off..uv_end],
        dst_row,
        f.width,
        c,
        f.format == PixelFormat.Yuv444p,
        order == RgbaOrder.Bgra,
    );
}

fn convert_gray_frame(
    f:       const VideoFrame&,
    out_buf: u8[:],
    stride:  i64,
    c:       YuvCoeffs,
) -> VideoError {
    guard f.width > 0 && f.height > 0 else { return VideoError.InvalidDimensions; }
    let row_bytes = f.width * 4;
    for row in f.height {
        let dst_off = row * stride;
        let dst_end = dst_off + row_bytes;
        let y_off = row * f.y_stride;
        let y_end = y_off + f.width;
        guard dst_off >= 0 && dst_off <= dst_end && dst_end <= out_buf.len &&
            y_off >= 0 && y_off <= y_end && y_end <= f.y_data.len else {
            return VideoError.InvalidDimensions;
        }
        convert_gray_row_fast(f.y_data[y_off..y_end], out_buf[dst_off..dst_end], f.width, c);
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
    is_bgra: bool,
) -> VideoError {
    guard f.width > 0 && f.height > 0 && f.chroma_width > 0 else { return VideoError.InvalidDimensions; }
    let row_bytes = f.width * 4;
    for row in f.height {
        let uv_row = if is_420 { row >> 1 } else { row };
        let dst_off = row * stride;
        let dst_end = dst_off + row_bytes;
        let y_off = row * f.y_stride;
        let y_end = y_off + f.width;
        let uv_off = uv_row * f.uv_stride;
        let uv_end = uv_off + f.chroma_width;
        guard dst_off >= 0 && dst_off <= dst_end && dst_end <= out_buf.len &&
            y_off >= 0 && y_off <= y_end && y_end <= f.y_data.len &&
            uv_off >= 0 && uv_off <= uv_end && uv_end <= f.u_data.len &&
            uv_end <= f.v_data.len else {
            return VideoError.InvalidDimensions;
        }
        dispatch_yuv_row(
            f.y_data[y_off..y_end],
            f.u_data[uv_off..uv_end],
            f.v_data[uv_off..uv_end],
            out_buf[dst_off..dst_end],
            f.width,
            c,
            is_444,
            is_bgra,
        );
    }
    return VideoError.Ok;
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

    let coeffs = yuv_coeffs(f.color_space, f.color_range);
    let is_bgra = order == RgbaOrder.Bgra;
    match f.format {
        Gray8 => { return convert_gray_frame(f, out_buf, stride, coeffs); },
        Yuv420p => { return convert_yuv_frame(f, out_buf, stride, coeffs, true, false, is_bgra); },
        Yuv422p => { return convert_yuv_frame(f, out_buf, stride, coeffs, false, false, is_bgra); },
        Yuv444p => { return convert_yuv_frame(f, out_buf, stride, coeffs, false, true, is_bgra); },
    }
}
