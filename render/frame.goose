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

fn ensure_plane_len(buf: u8[>..]&, len: i64, val: u8) -> bool {
    if len <= 0 {
        buf.clear();
        return false;
    }
    if buf.len == len { return false; }
    buf.clear();
    if val == 0 {
        buf.resize(len, 0);
    } else {
        buf.resize(len, val);
    }
    return true;
}

fn fill_plane(buf: u8[>..]&, len: i64, val: u8) {
    if !ensure_plane_len(buf, len, val) && len > 0 {
        for i in buf.len { buf[i] = val; }
    }
}

fn init_frame_meta(
    f:      VideoFrame&,
    width:  i64,
    height: i64,
    fmt:    PixelFormat,
    cs:     ColorSpace,
    range:  ColorRange,
) -> VideoError {
    guard width > 0 && height > 0 && width <= MAX_VIDEO_WIDTH && height <= MAX_VIDEO_HEIGHT else {
        return VideoError.InvalidDimensions;
    }
    guard width * height <= MAX_VIDEO_PIXELS else {
        return VideoError.InvalidDimensions;
    }

    let cw, ch = chroma_dims(fmt, width, height);
    f.width = width;
    f.height = height;
    f.y_stride = align16(width);
    f.uv_stride = align16(cw);
    f.chroma_width = cw;
    f.chroma_height = ch;
    f.format = fmt;
    f.color_space = cs;
    f.color_range = range;
    f.pts_us = 0;
    f.duration_us = 0;
    f.keyframe = false;
    return VideoError.Ok;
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
    let err = init_frame_meta(f, width, height, fmt, cs, range);
    if !ok(err) { return err; }

    let y_bytes = f.y_stride * height;
    let uv_bytes = f.uv_stride * f.chroma_height;
    let y_black: u8 = if range == ColorRange.Limited { 16 } else { 0 };

    fill_plane(f.y_data, y_bytes, y_black);
    fill_plane(f.u_data, uv_bytes, 128);
    fill_plane(f.v_data, uv_bytes, 128);
    return VideoError.Ok;
}

fn plane_copy_valid(
    dst_len:    i64,
    dst_stride: i64,
    src_len:    i64,
    src_origin: i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
) -> bool {
    guard w > 0 && h > 0 && dst_stride >= w && src_stride >= w && src_origin >= 0 else { return false; }
    guard (h - 1) * dst_stride + w <= dst_len else { return false; }
    return src_origin + (h - 1) * src_stride + w <= src_len;
}

fn pad_plane_tail(dst: u8[:], stride: i64, w: i64, h: i64, val: u8) {
    guard w >= 0 && h > 0 && stride > w else { return; }
    for r in h {
        let start = r * stride + w;
        let end = (r + 1) * stride;
        guard start >= 0 && start <= end && end <= dst.len else { return; }
        let tail = dst[start..end];
        for i in tail.len { tail[i] = val; }
    }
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
    guard (h - 1) * dst_stride + w <= dst.len && src_origin + (h - 1) * src_stride + w <= src.len else {
        return;
    }
    if dst_stride == w && src_stride == w {
        let total = w * h;
        let src_end = src_origin + total;
        guard total >= 0 && total <= dst.len && src_origin <= src_end && src_end <= src.len else {
            return;
        }
        dst[0..total].move_from(src[src_origin..src_end]);
        return;
    }
    for r in h {
        let doff = r * dst_stride;
        let dend = doff + w;
        let soff = src_origin + r * src_stride;
        let send = soff + w;
        guard doff >= 0 && doff <= dend && dend <= dst.len &&
            soff >= 0 && soff <= send && send <= src.len else {
            return;
        }
        dst[doff..dend].move_from(src[soff..send]);
    }
}

fn write_exported_plane(
    dst:        u8[>..]&,
    dst_stride: i64,
    w:          i64,
    h:          i64,
    pad_val:    u8,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
) {
    let need = dst_stride * h;
    let valid = plane_copy_valid(need, dst_stride, src.len, src_off, src_stride, w, h);
    let fill_v: u8 = if valid && dst_stride == w { 0 } else { pad_val };
    let was_filled = ensure_plane_len(dst, need, fill_v);
    if valid {
        copy_plane(dst[..], dst_stride, src, src_off, src_stride, w, h);
        if !was_filled && dst_stride > w {
            pad_plane_tail(dst[..], dst_stride, w, h, pad_val);
        }
        return;
    }
    if !was_filled {
        fill_plane(dst, need, pad_val);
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
    let err = init_frame_meta(out, width, height, fmt, cs, range);
    if !ok(err) { return err; }
    out.keyframe = keyframe;
    let y_black: u8 = if range == ColorRange.Limited { 16 } else { 0 };
    write_exported_plane(out.y_data, out.y_stride, out.width, out.height, y_black, y_src, y_off, y_stride);
    if fmt == PixelFormat.Gray8 {
        out.u_data.clear();
        out.v_data.clear();
    } else {
        write_exported_plane(
            out.u_data, out.uv_stride, out.chroma_width, out.chroma_height, 128, u_src, u_off, uv_stride,
        );
        write_exported_plane(
            out.v_data, out.uv_stride, out.chroma_width, out.chroma_height, 128, v_src, v_off, uv_stride,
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
