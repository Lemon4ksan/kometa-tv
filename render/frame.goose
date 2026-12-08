// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

// Maximum single-dimension frame size accepted by software decoders.
const MAX_VIDEO_WIDTH:  i64 = 16384;
const MAX_VIDEO_HEIGHT: i64 = 16384;

// Maximum total luma pixel budget per frame (8192 x 8192).
const MAX_VIDEO_PIXELS: i64 = 67108864;

enum PixelFormat {
    Yuv420p,
    Yuv422p,
    Yuv444p,
    Gray8,
}

enum ColorSpace {
    Bt601,
    Bt709,
    Bt2020,
}

enum ColorRange {
    Limited,
    Full,
}

enum RgbaOrder {
    Rgba,
    Bgra,
}

enum VideoError {
    Ok,
    InvalidDimensions,
    BufferTooSmall,
    UnsupportedFormat,
    InvalidHeader,
    CorruptedBitstream,
    NeedMoreInput,
    Eos,
}

// Returns true when `err` represents success.
fn ok(err: VideoError) -> bool {
    return err == VideoError.Ok;
}

// Planar 8-bit video frame buffer with presentation metadata.
root struct VideoFrame {
    width:         i64,
    height:        i64,
    y_stride:      i64,
    uv_stride:     i64,
    chroma_width:  i64,
    chroma_height: i64,
    format:        PixelFormat,
    color_space:   ColorSpace,
    color_range:   ColorRange,
    pts_us:        i64,
    duration_us:   i64,
    keyframe:      bool,
    y_data:        u8[>..],
    u_data:        u8[>..],
    v_data:        u8[>..],
}

// Rounds a positive dimension up to the nearest 16-byte multiple.
fn align16(v: i64) -> i64 {
    if v <= 0 { return 0; }
    return (v + 15) & ~15;
}

// Rounds a positive dimension up to the nearest 64-byte multiple.
fn align64(v: i64) -> i64 {
    if v <= 0 { return 0; }
    return (v + 63) & ~63;
}

// Maps an ITU-T H.273 / CICP `matrix_coefficients` code to `ColorSpace`.
fn color_space_from_mc(mc: i32) -> ColorSpace {
    if mc == 1 { return ColorSpace.Bt709; }
    if mc == 9 || mc == 10 { return ColorSpace.Bt2020; }
    return ColorSpace.Bt601;
}

// Returns `(chroma_width, chroma_height)` for a pixel format and luma size.
fn chroma_dims(fmt: PixelFormat, width: i64, height: i64) -> i64, i64 {
    match fmt {
        Yuv420p => { return (width + 1) >> 1, (height + 1) >> 1; },
        Yuv422p => { return (width + 1) >> 1, height; },
        Yuv444p => { return width, height; },
        Gray8 => { return 0, 0; },
    }
}

fn fill_plane(buf: u8[>..]&, len: i64, val: u8) {
    if len <= 0 {
        buf.clear();
        return;
    }
    if buf.len == len {
        for i in len { buf[i] = val; }
        return;
    }
    buf.clear();
    for _ in len { buf.push(val); }
}

// Allocates or resizes planar storage on `f` and initializes pixels to black.
fn alloc_frame(
    f:      VideoFrame&,
    width:  i64,
    height: i64,
    fmt:    PixelFormat = PixelFormat.Yuv420p,
    cs:     ColorSpace  = ColorSpace.Bt601,
    range:  ColorRange  = ColorRange.Limited,
) -> VideoError {
    guard width > 0 && height > 0 && width <= MAX_VIDEO_WIDTH && height <= MAX_VIDEO_HEIGHT else {
        return VideoError.InvalidDimensions;
    }
    guard width * height <= MAX_VIDEO_PIXELS else {
        return VideoError.InvalidDimensions;
    }

    let cw, ch = chroma_dims(fmt, width, height);
    let y_str = align16(width);
    let uv_str = align16(cw);
    let y_bytes = y_str * height;
    let uv_bytes = uv_str * ch;
    let y_black: u8 = if range == ColorRange.Limited { 16 } else { 0 };

    f.width = width;
    f.height = height;
    f.y_stride = y_str;
    f.uv_stride = uv_str;
    f.chroma_width = cw;
    f.chroma_height = ch;
    f.format = fmt;
    f.color_space = cs;
    f.color_range = range;
    f.pts_us = 0;
    f.duration_us = 0;
    f.keyframe = false;

    fill_plane(f.y_data, y_bytes, y_black);
    fill_plane(f.u_data, uv_bytes, 128);
    fill_plane(f.v_data, uv_bytes, 128);
    return VideoError.Ok;
}

// Copies a `w` x `h` rectangular byte plane from `src[src_origin..]` into `dst`.
fn copy_plane(
    dst:        u8[:],
    dst_stride: i64,
    src:        const u8[:],
    src_origin: i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
) {
    guard w > 0 && h > 0 && dst_stride >= w && src_stride >= w && src_origin >= 0 else { return; }
    guard (h - 1) * dst_stride + w <= dst.len else { return; }
    guard src_origin + (h - 1) * src_stride + w <= src.len else { return; }
    for r in h {
        let doff = r * dst_stride;
        let soff = src_origin + r * src_stride;
        for c in w { dst[doff + c] = src[soff + c]; }
    }
}

// Allocates `out` and copies Y (and U/V when not Gray8) from source plane buffers.
fn export_planar_frame(
    out:       VideoFrame&,
    width:     i64,
    height:    i64,
    fmt:       PixelFormat,
    cs:        ColorSpace,
    range:     ColorRange,
    keyframe:  bool,
    y_src:     const u8[:],
    y_off:     i64,
    y_stride:  i64,
    u_src:     const u8[:],
    u_off:     i64,
    uv_stride: i64,
    v_src:     const u8[:],
    v_off:     i64,
) -> VideoError {
    let err = alloc_frame(out, width, height, fmt, cs, range);
    if !ok(err) { return err; }
    out.keyframe = keyframe;
    copy_plane(out.y_data[..], out.y_stride, y_src, y_off, y_stride, out.width, out.height);
    if fmt != PixelFormat.Gray8 {
        copy_plane(
            out.u_data[..], out.uv_stride, u_src, u_off, uv_stride,
            out.chroma_width, out.chroma_height,
        );
        copy_plane(
            out.v_data[..], out.uv_stride, v_src, v_off, uv_stride,
            out.chroma_width, out.chroma_height,
        );
    }
    return VideoError.Ok;
}

// Resets frame dimensions and releases pixel slices to length zero.
fn reset(f: VideoFrame&) {
    f.width = 0;
    f.height = 0;
    f.y_stride = 0;
    f.uv_stride = 0;
    f.chroma_width = 0;
    f.chroma_height = 0;
    f.pts_us = 0;
    f.duration_us = 0;
    f.keyframe = false;
    f.y_data.clear();
    f.u_data.clear();
    f.v_data.clear();
}

// Verifies internal plane strides and buffer lengths are consistent with dimensions.
fn is_valid(f: const VideoFrame&) -> bool {
    guard f.width > 0 && f.height > 0 && f.y_stride >= f.width else { return false; }
    guard f.y_data.len >= f.y_stride * f.height else { return false; }
    if f.format == PixelFormat.Gray8 { return true; }
    let cw, ch = chroma_dims(f.format, f.width, f.height);
    guard f.chroma_width == cw && f.chroma_height == ch && f.uv_stride >= cw else { return false; }
    let uv_need = f.uv_stride * ch;
    return f.u_data.len >= uv_need && f.v_data.len >= uv_need;
}
