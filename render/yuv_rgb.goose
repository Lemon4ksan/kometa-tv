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

fn clamp_u8(v: i32) -> u8 {
    if v <= 0 { return 0; }
    if v >= 255 { return 255; }
    return v as! u8;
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

fn write_px4(dst: u8[:], off: i64, r: u8, g: u8, b: u8, order: RgbaOrder) {
    guard off >= 0 && off + 4 <= dst.len else { return; }
    if order == RgbaOrder.Bgra {
        dst[off] = b;
        dst[off + 1] = g;
        dst[off + 2] = r;
    } else {
        dst[off] = r;
        dst[off + 1] = g;
        dst[off + 2] = b;
    }
    dst[off + 3] = 255;
}

fn convert_gray_row(
    y_row: const u8[:],
    dst:   u8[:],
    width: i64,
    c:     YuvCoeffs,
    order: RgbaOrder,
) {
    guard width > 0 && y_row.len >= width && dst.len >= width * 4 else { return; }
    for x in width {
        let y_i: i32 = y_row[x];
        let luma = clamp_u8(((y_i - c.y_off) * c.cy + 8192) >> 14);
        write_px4(dst, x * 4, luma, luma, luma, order);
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
    let cw = (width + 1) >> 1;
    guard width > 0 && y_row.len >= width && u_row.len >= cw && v_row.len >= cw && dst.len >= width * 4 else {
        return;
    }
    for x in width {
        let cx = x >> 1;
        let r, g, b = yuv_pixel_to_rgb(c, y_row[x], u_row[cx], v_row[cx]);
        write_px4(dst, x * 4, r, g, b, order);
    }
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
    guard width > 0 && y_row.len >= width && u_row.len >= width && v_row.len >= width && dst.len >= width * 4 else {
        return;
    }
    for x in width {
        let r, g, b = yuv_pixel_to_rgb(c, y_row[x], u_row[x], v_row[x]);
        write_px4(dst, x * 4, r, g, b, order);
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
    let y_row = f.y_data[y_off..y_off + f.width];
    if f.format == PixelFormat.Gray8 {
        convert_gray_row(y_row, dst_row, f.width, c, order);
        return;
    }
    let uv_row_idx = if f.format == PixelFormat.Yuv420p { row >> 1 } else { row };
    let uv_off = uv_row_idx * f.uv_stride;
    let u_row = f.u_data[uv_off..uv_off + f.chroma_width];
    let v_row = f.v_data[uv_off..uv_off + f.chroma_width];
    if f.format == PixelFormat.Yuv444p {
        convert_yuv_row_444(y_row, u_row, v_row, dst_row, f.width, c, order);
    } else {
        convert_yuv_row_subx(y_row, u_row, v_row, dst_row, f.width, c, order);
    }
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
    for row in f.height {
        let dst_off = row * stride;
        convert_frame_row(f, row, out_buf[dst_off..dst_off + f.width * 4], coeffs, order);
    }
    return VideoError.Ok;
}
