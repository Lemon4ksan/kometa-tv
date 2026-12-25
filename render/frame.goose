// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

extern fn ktv_copy_u10_to_u8_le_rect(
    dst:        u8[:],
    dst_stride: i64,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
) = "ktv_copy_u10_to_u8_le_rect";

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
    Yuv420p10le,
    Yuv422p10le,
    Yuv444p10le,
    Gray10le,
    Rgba8,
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

// Planar 8-bit or 10-bit little-endian video frame buffer with presentation metadata.
root struct VideoFrame {
    width:             i64,
    height:            i64,
    render_width:      i64 = 0,
    render_height:     i64 = 0,
    y_stride:          i64,
    uv_stride:         i64,
    chroma_width:      i64,
    chroma_height:     i64,
    format:            PixelFormat,
    color_space:       ColorSpace,
    color_range:       ColorRange,
    bit_depth:         i32 = 8,
    color_primaries:   i32 = 2,
    transfer_chars:    i32 = 2,
    chroma_sample_pos: i32 = 0,
    pts_us:            i64,
    duration_us:       i64,
    keyframe:          bool,
    y_data:            u8[>..],
    u_data:            u8[>..],
    v_data:            u8[>..],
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

// Returns true when `fmt` stores 10-bit little-endian samples in 16-bit words.
fn is_10bit_format(fmt: PixelFormat) -> bool {
    match fmt {
        Yuv420p10le => { return true; },
        Yuv422p10le => { return true; },
        Yuv444p10le => { return true; },
        Gray10le => { return true; },
        Yuv420p => { return false; },
        Yuv422p => { return false; },
        Yuv444p => { return false; },
        Gray8 => { return false; },
        Rgba8 => { return false; },
    }
}

// Returns true when `fmt` is a monochrome luma-only format.
fn is_gray_format(fmt: PixelFormat) -> bool {
    return fmt == PixelFormat.Gray8 || fmt == PixelFormat.Gray10le;
}

// Returns true when `fmt` uses 4:2:0 horizontal and vertical chroma subsampling.
fn is_420_format(fmt: PixelFormat) -> bool {
    return fmt == PixelFormat.Yuv420p || fmt == PixelFormat.Yuv420p10le;
}

// Returns true when `fmt` uses unsubsampled 4:4:4 chroma planes.
fn is_444_format(fmt: PixelFormat) -> bool {
    return fmt == PixelFormat.Yuv444p || fmt == PixelFormat.Yuv444p10le;
}

// Returns the byte width per sample for `fmt` (`2` for `*10le`, `1` for 8-bit).
fn pixel_bytes(fmt: PixelFormat) -> i64 {
    if fmt == PixelFormat.Rgba8 { return 4; }
    if is_10bit_format(fmt) { return 2; }
    return 1;
}

// Maps subsampling shifts, monochrome flag, and bit depth (`8` or `10`) to `PixelFormat`.
fn format_for_subsampling(ssx: i32, ssy: i32, mono: bool, bit_depth: i32) -> PixelFormat {
    let is_10 = bit_depth == 10;
    if mono {
        if is_10 { return PixelFormat.Gray10le; }
        return PixelFormat.Gray8;
    }
    if ssx == 0 && ssy == 0 {
        if is_10 { return PixelFormat.Yuv444p10le; }
        return PixelFormat.Yuv444p;
    }
    if ssx == 1 && ssy == 0 {
        if is_10 { return PixelFormat.Yuv422p10le; }
        return PixelFormat.Yuv422p;
    }
    if is_10 { return PixelFormat.Yuv420p10le; }
    return PixelFormat.Yuv420p;
}

// Returns `(chroma_width, chroma_height)` for a pixel format and luma size.
fn chroma_dims(fmt: PixelFormat, width: i64, height: i64) -> i64, i64 {
    match fmt {
        Yuv420p => { return (width + 1) >> 1, (height + 1) >> 1; },
        Yuv420p10le => { return (width + 1) >> 1, (height + 1) >> 1; },
        Yuv422p => { return (width + 1) >> 1, height; },
        Yuv422p10le => { return (width + 1) >> 1, height; },
        Yuv444p => { return width, height; },
        Yuv444p10le => { return width, height; },
        Gray8 => { return 0, 0; },
        Gray10le => { return 0, 0; },
        Rgba8 => { return 0, 0; },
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
        fill(buf[..], val);
    }
}

fn fill_plane_u16_le(buf: u8[>..]&, byte_len: i64, val: u16) {
    if byte_len <= 0 {
        buf.clear();
        return;
    }
    let v: i32 = val;
    let lo = (v & 255) as! u8;
    let hi = ((v >> 8) & 255) as! u8;
    if lo == 0 && hi == 0 {
        fill_plane(buf, byte_len, 0);
        return;
    }
    let _ = ensure_plane_len(buf, byte_len, 0);
    let pairs = byte_len >> 1;
    let max_pairs = buf.len >> 1;
    guard pairs > 0 && pairs <= max_pairs else { return; }
    let s = buf[..];
    guard pairs * 2 <= s.len else { return; }
    for i in pairs {
        let off = i * 2;
        s[off] = lo;
        s[off + 1] = hi;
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

    let pb = pixel_bytes(fmt);
    let cw, ch = chroma_dims(fmt, width, height);
    f.width = width;
    f.height = height;
    f.render_width = width;
    f.render_height = height;
    f.y_stride = align16(width * pb);
    f.uv_stride = align16(cw * pb);
    f.chroma_width = cw;
    f.chroma_height = ch;
    f.format = fmt;
    f.color_space = cs;
    f.color_range = range;
    f.bit_depth = if is_10bit_format(fmt) { 10 } else { 8 };
    f.color_primaries = 2;
    f.transfer_chars = 2;
    f.chroma_sample_pos = 0;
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
    if is_10bit_format(fmt) {
        let y_black10: u16 = if range == ColorRange.Limited { 64 } else { 0 };
        fill_plane_u16_le(f.y_data, y_bytes, y_black10);
        fill_plane_u16_le(f.u_data, uv_bytes, 512);
        fill_plane_u16_le(f.v_data, uv_bytes, 512);
    } else {
        let y_black: u8 = if range == ColorRange.Limited && fmt != PixelFormat.Rgba8 { 16 } else { 0 };
        fill_plane(f.y_data, y_bytes, y_black);
        fill_plane(f.u_data, uv_bytes, 128);
        fill_plane(f.v_data, uv_bytes, 128);
    }
    return VideoError.Ok;
}

inline fn plane_copy_valid(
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
        fill(tail, val);
    }
}

fn pad_plane_tail_u16_le(dst: u8[:], stride: i64, w_bytes: i64, h: i64, val: u16) {
    guard w_bytes >= 0 && h > 0 && stride > w_bytes else { return; }
    let v: i32 = val;
    let lo = (v & 255) as! u8;
    let hi = ((v >> 8) & 255) as! u8;
    for r in h {
        let start = r * stride + w_bytes;
        let end = (r + 1) * stride;
        guard start >= 0 && start <= end && end <= dst.len else { return; }
        let tail = dst[start..end];
        if lo == hi {
            let even_bytes = (tail.len >> 1) * 2;
            if even_bytes > 0 && even_bytes <= tail.len {
                fill(tail[0..even_bytes], lo);
            }
            continue;
        }
        let pairs = tail.len >> 1;
        guard pairs * 2 <= tail.len else { return; }
        for i in pairs {
            let off = i * 2;
            tail[off] = lo;
            tail[off + 1] = hi;
        }
    }
}

checkfree inline fn pack_u16_le_row(dst_row: u8[:], src_row: const u16[:], w: i64) {
    guard w > 0 && w <= MAX_VIDEO_WIDTH && src_row.len >= w else { return; }
    let need_d = w * 2;
    guard dst_row.len >= need_d else { return; }
    for c in w {
        let v: u32 = src_row[c];
        let d = c * 2;
        dst_row[d] = (v & 255) as! u8;
        dst_row[d + 1] = ((v >> 8) & 3) as! u8;
    }
}

fn copy_plane_u16_le(
    dst:        u8[:],
    dst_stride: i64,
    src:        const u16[:],
    src_origin: i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
) {
    let w_bytes = w * 2;
    guard (dst_stride & 1) == 0 && dst_stride >= w_bytes else { return; }
    guard plane_copy_valid(dst.len >> 1, dst_stride >> 1, src.len, src_origin, src_stride, w, h) else {
        return;
    }
    if simd_enabled() {
        ktv_copy_u10_to_u8_le_rect(dst, dst_stride, src, src_origin, src_stride, w, h);
        return;
    }
    for r in h {
        let doff = r * dst_stride;
        let dend = doff + w_bytes;
        let soff = src_origin + r * src_stride;
        let send = soff + w;
        guard doff >= 0 && dend <= dst.len && soff >= 0 && send <= src.len else { return; }
        guard doff <= dend && soff <= send else { return; }
        pack_u16_le_row(dst[doff..dend], src[soff..send], w);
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

fn write_exported_plane_10(
    dst:        u8[>..]&,
    dst_stride: i64,
    w_bytes:    i64,
    h:          i64,
    pad_val:    u16,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
) {
    let need = dst_stride * h;
    let valid = plane_copy_valid(need, dst_stride, src.len, src_off, src_stride, w_bytes, h);
    let was_filled = ensure_plane_len(dst, need, 0);
    if valid {
        copy_plane(dst[..], dst_stride, src, src_off, src_stride, w_bytes, h);
        if (!was_filled || pad_val != 0) && dst_stride > w_bytes {
            pad_plane_tail_u16_le(dst[..], dst_stride, w_bytes, h, pad_val);
        }
        return;
    }
    if !was_filled || pad_val != 0 {
        fill_plane_u16_le(dst, need, pad_val);
    }
}

fn write_exported_plane_u16(
    dst:        u8[>..]&,
    dst_stride: i64,
    w:          i64,
    h:          i64,
    pad_val:    u16,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
) {
    let need = dst_stride * h;
    let valid = plane_copy_valid(need >> 1, dst_stride >> 1, src.len, src_off, src_stride, w, h);
    let was_filled = ensure_plane_len(dst, need, 0);
    if valid {
        copy_plane_u16_le(dst[..], dst_stride, src, src_off, src_stride, w, h);
        let w_bytes = w * 2;
        if (!was_filled || pad_val != 0) && dst_stride > w_bytes {
            pad_plane_tail_u16_le(dst[..], dst_stride, w_bytes, h, pad_val);
        }
        return;
    }
    if !was_filled || pad_val != 0 {
        fill_plane_u16_le(dst, need, pad_val);
    }
}

// Allocates `out` and copies Y (and U/V when not monochrome) from byte source plane buffers.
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
    if is_10bit_format(fmt) {
        let y_black10: u16 = if range == ColorRange.Limited { 64 } else { 0 };
        write_exported_plane_10(
            out.y_data, out.y_stride, out.width * 2, out.height, y_black10, y_src, y_off, y_stride,
        );
        if is_gray_format(fmt) {
            out.u_data.clear();
            out.v_data.clear();
        } else {
            let cw_bytes = out.chroma_width * 2;
            write_exported_plane_10(
                out.u_data, out.uv_stride, cw_bytes, out.chroma_height, 512, u_src, u_off, uv_stride,
            );
            write_exported_plane_10(
                out.v_data, out.uv_stride, cw_bytes, out.chroma_height, 512, v_src, v_off, uv_stride,
            );
        }
        return VideoError.Ok;
    }
    let y_black: u8 = if range == ColorRange.Limited { 16 } else { 0 };
    write_exported_plane(out.y_data, out.y_stride, out.width, out.height, y_black, y_src, y_off, y_stride);
    if is_gray_format(fmt) {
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

// Allocates `out` and packs 10-bit `u16` planar samples into little-endian `u8[>..]` storage.
fn export_planar_frame_u16(
    out:               VideoFrame&,
    width:             i64,
    height:            i64,
    fmt:               PixelFormat,
    cs:                ColorSpace,
    range:             ColorRange,
    keyframe:          bool,
    y_src:             const u16[:],
    y_off:             i64,
    y_stride_samples:  i64,
    u_src:             const u16[:],
    u_off:             i64,
    uv_stride_samples: i64,
    v_src:             const u16[:],
    v_off:             i64,
) -> VideoError {
    guard is_10bit_format(fmt) else { return VideoError.UnsupportedFormat; }
    let err = init_frame_meta(out, width, height, fmt, cs, range);
    if !ok(err) { return err; }
    out.keyframe = keyframe;
    let y_black10: u16 = if range == ColorRange.Limited { 64 } else { 0 };
    write_exported_plane_u16(
        out.y_data, out.y_stride, out.width, out.height, y_black10, y_src, y_off, y_stride_samples,
    );
    if is_gray_format(fmt) {
        out.u_data.clear();
        out.v_data.clear();
    } else {
        write_exported_plane_u16(
            out.u_data, out.uv_stride, out.chroma_width, out.chroma_height, 512, u_src, u_off, uv_stride_samples,
        );
        write_exported_plane_u16(
            out.v_data, out.uv_stride, out.chroma_width, out.chroma_height, 512, v_src, v_off, uv_stride_samples,
        );
    }
    return VideoError.Ok;
}

// Resets frame dimensions and releases pixel slices to length zero.
fn reset(f: VideoFrame&) {
    f.width = 0;
    f.height = 0;
    f.render_width = 0;
    f.render_height = 0;
    f.y_stride = 0;
    f.uv_stride = 0;
    f.chroma_width = 0;
    f.chroma_height = 0;
    f.bit_depth = 8;
    f.color_primaries = 2;
    f.transfer_chars = 2;
    f.chroma_sample_pos = 0;
    f.pts_us = 0;
    f.duration_us = 0;
    f.keyframe = false;
    f.y_data.clear();
    f.u_data.clear();
    f.v_data.clear();
}

// Copies packed `RGBA8` pixel data into `out` (`PixelFormat.Rgba8`).
fn export_rgba8_frame(
    out:      VideoFrame&,
    width:    i64,
    height:   i64,
    rgba_src: const u8[:],
    pts_us:   i64,
    dur_us:   i64,
    keyframe: bool,
) -> VideoError {
    guard width > 0 && height > 0 && width <= MAX_VIDEO_WIDTH && height <= MAX_VIDEO_HEIGHT else {
        return VideoError.InvalidDimensions;
    }
    guard width * height <= MAX_VIDEO_PIXELS else { return VideoError.InvalidDimensions; }
    let row_bytes = width * 4;
    let total = row_bytes * height;
    guard rgba_src.len >= total else { return VideoError.BufferTooSmall; }
    let err = init_frame_meta(out, width, height, PixelFormat.Rgba8, ColorSpace.Bt709, ColorRange.Full);
    if !ok(err) { return err; }
    out.pts_us = pts_us;
    out.duration_us = dur_us;
    out.keyframe = keyframe;
    out.u_data.clear();
    out.v_data.clear();
    let dst_need = out.y_stride * height;
    let _ = ensure_plane_len(out.y_data, dst_need, 0);
    guard out.y_data.len >= dst_need else { return VideoError.BufferTooSmall; }
    if out.y_stride == row_bytes {
        out.y_data[0..total].move_from(rgba_src[0..total]);
        return VideoError.Ok;
    }
    for r in height {
        let doff = r * out.y_stride;
        let dend = doff + row_bytes;
        let soff = r * row_bytes;
        let send = soff + row_bytes;
        guard doff >= 0 && doff <= dend && dend <= out.y_data.len else { return VideoError.BufferTooSmall; }
        guard soff >= 0 && soff <= send && send <= rgba_src.len else { return VideoError.BufferTooSmall; }
        out.y_data[doff..dend].move_from(rgba_src[soff..send]);
    }
    return VideoError.Ok;
}

// Verifies internal plane strides and buffer lengths are consistent with dimensions.
fn is_valid(f: const VideoFrame&) -> bool {
    let pb = pixel_bytes(f.format);
    guard f.width > 0 && f.height > 0 && f.y_stride >= f.width * pb else { return false; }
    guard f.y_data.len >= f.y_stride * f.height else { return false; }
    if is_gray_format(f.format) || f.format == PixelFormat.Rgba8 { return true; }
    let cw, ch = chroma_dims(f.format, f.width, f.height);
    guard f.chroma_width == cw && f.chroma_height == ch && f.uv_stride >= cw * pb else { return false; }
    let uv_need = f.uv_stride * ch;
    return f.u_data.len >= uv_need && f.v_data.len >= uv_need;
}
