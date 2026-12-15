// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: render yuv tests ok

import std;
import kometa_video from "..";

fn abs_diff(a: u8, b: u8) -> i32 {
    let ai: i32 = a;
    let bi: i32 = b;
    let d:  i32 = ai - bi;
    return if d < 0 { -d } else { d };
}

fn fill_solid_yuv(f: kometa_video::VideoFrame&, y_val: u8, u_val: u8, v_val: u8) {
    for row in f.height {
        let base = row * f.y_stride;
        for col in f.width { f.y_data[base + col] = y_val; }
    }
    for row in f.chroma_height {
        let base = row * f.uv_stride;
        for col in f.chroma_width {
            f.u_data[base + col] = u_val;
            f.v_data[base + col] = v_val;
        }
    }
}

fn test_frame_alloc_and_bounds() {
    var f = kometa_video::VideoFrame { .. };

    assert(kometa_video::alloc_frame(f, 0, 16) == kometa_video::VideoError.InvalidDimensions);
    assert(kometa_video::alloc_frame(f, 16, 0) == kometa_video::VideoError.InvalidDimensions);
    assert(kometa_video::alloc_frame(f, 20000, 16) == kometa_video::VideoError.InvalidDimensions);

    let err = kometa_video::alloc_frame(
        f, 3, 3, kometa_video::PixelFormat.Yuv420p, kometa_video::ColorSpace.Bt601, kometa_video::ColorRange.Limited,
    );
    assert(err.ok());
    assert(f.is_valid());
    assert(f.chroma_width == 2);
    assert(f.chroma_height == 2);
    assert(f.y_stride == 16);
    assert(f.uv_stride == 16);
    assert(f.y_data[0] == 16);
    assert(f.u_data[0] == 128);
    assert(f.v_data[0] == 128);

    var tiny: u8[8] = [0; 8];
    assert(f.to_rgba8(tiny[..]) == kometa_video::VideoError.BufferTooSmall);

    f.reset();
    assert(!f.is_valid());
}

fn test_bt601_and_bt709_colors() {
    var f = kometa_video::VideoFrame { .. };
    var rgba: u8[64] = [0; 64];

    // BT.601 limited white (Y=235, U=128, V=128) -> (255, 255, 255, 255)
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Yuv420p, kometa_video::ColorSpace.Bt601, kometa_video::ColorRange.Limited,
    ).ok());
    fill_solid_yuv(f, 235, 128, 128);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(rgba[0] == 255 && rgba[1] == 255 && rgba[2] == 255 && rgba[3] == 255);

    // BT.601 limited pure red (Y=81, U=90, V=240) -> approx (255, 0, 0)
    fill_solid_yuv(f, 81, 90, 240);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(abs_diff(rgba[0], 255) <= 2);
    assert(abs_diff(rgba[1], 0) <= 2);
    assert(abs_diff(rgba[2], 0) <= 2);

    // BT.709 limited pure green (Y=173, U=42, V=26) -> approx (0, 255, 0)
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Yuv444p, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
    ).ok());
    fill_solid_yuv(f, 173, 42, 26);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(abs_diff(rgba[0], 0) <= 2);
    assert(abs_diff(rgba[1], 255) <= 2);
    assert(abs_diff(rgba[2], 0) <= 2);

    // BT.709 full pure blue (Y=18, U=255, V=118) -> approx (0, 0, 255) in BGRA order
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Yuv422p, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv(f, 18, 255, 118);
    assert(f.to_rgba8(rgba[0..16], 0, kometa_video::RgbaOrder.Bgra).ok());
    assert(abs_diff(rgba[0], 255) <= 2);
    assert(abs_diff(rgba[1], 0) <= 2);
    assert(abs_diff(rgba[2], 0) <= 2);
    assert(rgba[3] == 255);

    // BT.2020 full neutral mid-gray (Y=128, U=128, V=128) -> (128, 128, 128)
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Yuv420p, kometa_video::ColorSpace.Bt2020, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv(f, 128, 128, 128);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(rgba[0] == 128 && rgba[1] == 128 && rgba[2] == 128);
}

fn test_gray8_and_padded_stride() {
    var f = kometa_video::VideoFrame { .. };
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Gray8, kometa_video::ColorSpace.Bt601, kometa_video::ColorRange.Full,
    ).ok());
    f.y_data[0] = 64;
    f.y_data[1] = 192;
    f.y_data[f.y_stride] = 100;
    f.y_data[f.y_stride + 1] = 200;

    var out: u8[32] = [0xAA; 32];
    assert(f.to_rgba8(out[..], 16, kometa_video::RgbaOrder.Rgba).ok());
    assert(out[0] == 64 && out[4] == 192 && out[8] == 0xAA);
    assert(out[16] == 100 && out[20] == 200 && out[24] == 0xAA);
}

struct RefYuvCoeffs {
    y_off: i32,
    cy:    i32,
    rv:    i32,
    gu:    i32,
    gv:    i32,
    bu:    i32,
}

fn ref_clamp_u8(v: i32) -> u8 {
    if v < 0 { return 0; }
    if v > 255 { return 255; }
    return v as! u8;
}

fn ref_yuv_coeffs_limited(cs: kometa_video::ColorSpace) -> RefYuvCoeffs {
    if cs == kometa_video::ColorSpace.Bt709 {
        return RefYuvCoeffs { y_off: 16, cy: 19077, rv: 29372, gu: 3495, gv: 8731, bu: 34609 };
    }
    if cs == kometa_video::ColorSpace.Bt2020 {
        return RefYuvCoeffs { y_off: 16, cy: 19077, rv: 27503, gu: 3068, gv: 10653, bu: 35091 };
    }
    return RefYuvCoeffs { y_off: 16, cy: 19077, rv: 26149, gu: 6419, gv: 13320, bu: 33050 };
}

fn ref_yuv_coeffs_full(cs: kometa_video::ColorSpace) -> RefYuvCoeffs {
    if cs == kometa_video::ColorSpace.Bt709 {
        return RefYuvCoeffs { y_off: 0, cy: 16384, rv: 25802, gu: 3069, gv: 7670, bu: 30402 };
    }
    if cs == kometa_video::ColorSpace.Bt2020 {
        return RefYuvCoeffs { y_off: 0, cy: 16384, rv: 24160, gu: 2696, gv: 9361, bu: 30825 };
    }
    return RefYuvCoeffs { y_off: 0, cy: 16384, rv: 22970, gu: 5638, gv: 11700, bu: 29032 };
}

fn ref_yuv_coeffs(cs: kometa_video::ColorSpace, range: kometa_video::ColorRange) -> RefYuvCoeffs {
    if range == kometa_video::ColorRange.Full { return ref_yuv_coeffs_full(cs); }
    return ref_yuv_coeffs_limited(cs);
}

fn ref_yuv_pixel(c: RefYuvCoeffs, y_u8: u8, u_u8: u8, v_u8: u8) -> u8, u8, u8 {
    let y_i: i32 = y_u8;
    let u_i: i32 = u_u8;
    let v_i: i32 = v_u8;
    let yy:  i32 = (y_i - c.y_off) * c.cy + 8192;
    let du:  i32 = u_i - 128;
    let dv:  i32 = v_i - 128;
    let r = ref_clamp_u8((yy + c.rv * dv) >> 14);
    let g = ref_clamp_u8((yy - c.gu * du - c.gv * dv) >> 14);
    let b = ref_clamp_u8((yy + c.bu * du) >> 14);
    return r, g, b;
}

fn ref_gray_luma(c: RefYuvCoeffs, y_u8: u8) -> u8 {
    let y_i: i32 = y_u8;
    return ref_clamp_u8(((y_i - c.y_off) * c.cy + 8192) >> 14);
}

fn fill_pattern_yuv(f: kometa_video::VideoFrame&, seed: u32) {
    for row in f.height {
        let base = row * f.y_stride;
        let end = base + f.width;
        guard base >= 0 && base <= end && end <= f.y_data.len else { return; }
        let y_row = f.y_data[base..end];
        for col in f.width {
            let v: u32 = ((row * 37 + col * 19) as! u32) ^ (seed * 73);
            y_row[col] = (v & 255) as! u8;
        }
    }
    for row in f.chroma_height {
        let base = row * f.uv_stride;
        let end = base + f.chroma_width;
        guard base >= 0 && base <= end && end <= f.u_data.len && end <= f.v_data.len else { return; }
        let u_row = f.u_data[base..end];
        let v_row = f.v_data[base..end];
        for col in f.chroma_width {
            let u_v: u32 = ((row * 53 + col * 29 + 41) as! u32) ^ seed;
            let v_v: u32 = ((row * 17 + col * 61 + 193) as! u32) ^ (seed >> 3);
            u_row[col] = (u_v & 255) as! u8;
            v_row[col] = (v_v & 255) as! u8;
        }
    }
}

fn assert_px4(out_row: const u8[:], d: i64, c0: u8, c1: u8, c2: u8) {
    guard d >= 0 && d + 4 <= out_row.len else {
        assert(false);
        return;
    }
    assert(out_row[d] == c0);
    assert(out_row[d + 1] == c1);
    assert(out_row[d + 2] == c2);
    assert(out_row[d + 3] == 255);
}

fn verify_row_stride_pad(out: const u8[:], row_off: i64, row_bytes: i64, eff_stride: i64) {
    guard eff_stride > row_bytes else { return; }
    let pad_start = row_off + row_bytes;
    let pad_end = row_off + eff_stride;
    guard pad_start >= 0 && pad_start <= pad_end && pad_end <= out.len else {
        assert(false);
        return;
    }
    let pad_slice = out[pad_start..pad_end];
    for i in pad_slice.len { assert(pad_slice[i] == 0x5A); }
}

fn verify_row_gray_ref(y_row: const u8[:], out_row: const u8[:], width: i64, c: RefYuvCoeffs) {
    guard width > 0 && y_row.len >= width && out_row.len >= width * 4 else {
        assert(false);
        return;
    }
    for col in width {
        let luma = ref_gray_luma(c, y_row[col]);
        assert_px4(out_row, col * 4, luma, luma, luma);
    }
}

fn verify_row_yuv_ref(
    y_row:   const u8[:],
    u_row:   const u8[:],
    v_row:   const u8[:],
    out_row: const u8[:],
    width:   i64,
    c:       RefYuvCoeffs,
    is_444:  bool,
    is_bgra: bool,
) {
    guard width > 0 && y_row.len >= width && out_row.len >= width * 4 else {
        assert(false);
        return;
    }
    for col in width {
        let cx = if is_444 { col } else { col >> 1 };
        guard cx >= 0 && cx < u_row.len && cx < v_row.len else {
            assert(false);
            return;
        }
        let r, g, b = ref_yuv_pixel(c, y_row[col], u_row[cx], v_row[cx]);
        if is_bgra {
            assert_px4(out_row, col * 4, b, g, r);
        } else {
            assert_px4(out_row, col * 4, r, g, b);
        }
    }
}

fn verify_frame_row_ref(
    f:          const kometa_video::VideoFrame&,
    out:        const u8[:],
    row:        i64,
    eff_stride: i64,
    c:          RefYuvCoeffs,
    is_bgra:    bool,
) {
    let row_bytes = f.width * 4;
    let dst_off = row * eff_stride;
    let dst_end = dst_off + row_bytes;
    let y_off = row * f.y_stride;
    let y_end = y_off + f.width;
    guard dst_off >= 0 && dst_off <= dst_end && dst_end <= out.len else {
        assert(false);
        return;
    }
    guard y_off >= 0 && y_off <= y_end && y_end <= f.y_data.len else {
        assert(false);
        return;
    }
    verify_row_stride_pad(out, dst_off, row_bytes, eff_stride);
    if f.format == kometa_video::PixelFormat.Gray8 {
        verify_row_gray_ref(f.y_data[y_off..y_end], out[dst_off..dst_end], f.width, c);
        return;
    }
    let uv_row = if f.format == kometa_video::PixelFormat.Yuv420p { row >> 1 } else { row };
    let uv_off = uv_row * f.uv_stride;
    let uv_end = uv_off + f.chroma_width;
    guard uv_off >= 0 && uv_off <= uv_end && uv_end <= f.u_data.len && uv_end <= f.v_data.len else {
        assert(false);
        return;
    }
    verify_row_yuv_ref(
        f.y_data[y_off..y_end],
        f.u_data[uv_off..uv_end],
        f.v_data[uv_off..uv_end],
        out[dst_off..dst_end],
        f.width,
        c,
        f.format == kometa_video::PixelFormat.Yuv444p,
        is_bgra,
    );
}

fn verify_frame_rgba_ref(
    f:          const kometa_video::VideoFrame&,
    out_stride: i64,
    order:      kometa_video::RgbaOrder,
) {
    let row_bytes = f.width * 4;
    let eff_stride = if out_stride > 0 { out_stride } else { row_bytes };
    var out: u8[>..] = [];
    out.resize(eff_stride * f.height, 0x5A);
    assert(f.to_rgba8(out[..], out_stride, order).ok());

    let c = ref_yuv_coeffs(f.color_space, f.color_range);
    let is_bgra = order == kometa_video::RgbaOrder.Bgra;
    for row in f.height {
        verify_frame_row_ref(f, out[..], row, eff_stride, c, is_bgra);
    }

    var row_buf: u8[>..] = [];
    row_buf.resize(row_bytes, 0);
    let coeffs = kometa_video::yuv_coeffs(f.color_space, f.color_range);
    for row in f.height {
        let dst_off = row * eff_stride;
        kometa_video::convert_frame_row(f, row, row_buf[..], coeffs, order);
        for k in row_bytes { assert(row_buf[k] == out[dst_off + k]); }
    }
}

fn check_case_all_orders(
    w:          i64,
    h:          i64,
    fmt:        kometa_video::PixelFormat,
    cs:         kometa_video::ColorSpace,
    range:      kometa_video::ColorRange,
    pad_stride: i64,
    seed:       u32,
) {
    var f = kometa_video::VideoFrame { .. };
    assert(kometa_video::alloc_frame(f, w, h, fmt, cs, range).ok());
    fill_pattern_yuv(f, seed);
    verify_frame_rgba_ref(f, 0, kometa_video::RgbaOrder.Rgba);
    verify_frame_rgba_ref(f, 0, kometa_video::RgbaOrder.Bgra);
    verify_frame_rgba_ref(f, pad_stride, kometa_video::RgbaOrder.Rgba);
    verify_frame_rgba_ref(f, pad_stride, kometa_video::RgbaOrder.Bgra);
}

fn test_odd_3x3_all_formats_and_orders() {
    const FMTS: kometa_video::PixelFormat[4] = [
        kometa_video::PixelFormat.Yuv420p,
        kometa_video::PixelFormat.Yuv422p,
        kometa_video::PixelFormat.Yuv444p,
        kometa_video::PixelFormat.Gray8,
    ];
    for i in 4 {
        check_case_all_orders(
            3, 3, FMTS[i], kometa_video::ColorSpace.Bt601, kometa_video::ColorRange.Limited, 24, (i + 1) as! u32,
        );
        check_case_all_orders(
            3, 3, FMTS[i], kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Full, 28, (i + 11) as! u32,
        );
    }
}

fn test_odd_317x193_and_stride_bounds() {
    check_case_all_orders(
        317, 193, kometa_video::PixelFormat.Yuv420p, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited, 1304, 101,
    );
    check_case_all_orders(
        317, 193, kometa_video::PixelFormat.Yuv444p, kometa_video::ColorSpace.Bt2020, kometa_video::ColorRange.Full, 1312, 202,
    );
    check_case_all_orders(
        317, 193, kometa_video::PixelFormat.Gray8, kometa_video::ColorSpace.Bt2020, kometa_video::ColorRange.Limited, 1296, 303,
    );

    var f = kometa_video::VideoFrame { .. };
    assert(kometa_video::alloc_frame(
        f, 317, 193, kometa_video::PixelFormat.Yuv444p, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Full,
    ).ok());
    var buf: u8[>..] = [];
    let min_stride = 317 * 4;
    let b_len = 1304 * 193 - 1;
    let s_len = min_stride * 193 - 1;
    buf.resize(1304 * 193, 0);
    guard buf.len >= 1304 * 193 && b_len >= 0 && s_len >= 0 && s_len <= b_len else {
        assert(false);
        return;
    }
    assert(f.to_rgba8(buf[..], min_stride - 4, kometa_video::RgbaOrder.Bgra) == kometa_video::VideoError.BufferTooSmall);
    assert(f.to_rgba8(buf[0..b_len], 1304, kometa_video::RgbaOrder.Rgba) == kometa_video::VideoError.BufferTooSmall);
    assert(f.to_rgba8(buf[0..s_len], 0, kometa_video::RgbaOrder.Rgba) == kometa_video::VideoError.BufferTooSmall);
}

fn fill_extreme_yuv_corners(f: kometa_video::VideoFrame&) {
    const CY: u8[9] = [0, 0, 16, 128, 235, 255, 255, 81, 173];
    const CU: u8[9] = [0, 255, 128, 16, 128, 0, 255, 90, 42];
    const CV: u8[9] = [0, 255, 128, 240, 128, 255, 0, 240, 26];
    for row in f.height {
        let y_off = row * f.y_stride;
        let y_end = y_off + f.width;
        guard y_off >= 0 && y_off <= y_end && y_end <= f.y_data.len else { return; }
        let y_row = f.y_data[y_off..y_end];
        for col in f.width {
            let idx = (row * 3 + col) % 9;
            guard idx >= 0 && idx < 9 else { return; }
            y_row[col] = CY[idx];
        }
    }
    for row in f.chroma_height {
        let uv_off = row * f.uv_stride;
        let uv_end = uv_off + f.chroma_width;
        guard uv_off >= 0 && uv_off <= uv_end && uv_end <= f.u_data.len && uv_end <= f.v_data.len else { return; }
        let u_row = f.u_data[uv_off..uv_end];
        let v_row = f.v_data[uv_off..uv_end];
        for col in f.chroma_width {
            let idx = (row * 3 + col) % 9;
            guard idx >= 0 && idx < 9 else { return; }
            u_row[col] = CU[idx];
            v_row[col] = CV[idx];
        }
    }
}

fn test_bt709_and_bt2020_full_vs_limited_exact() {
    const SPACES: kometa_video::ColorSpace[2] = [kometa_video::ColorSpace.Bt709, kometa_video::ColorSpace.Bt2020];
    const RANGES: kometa_video::ColorRange[2] = [kometa_video::ColorRange.Limited, kometa_video::ColorRange.Full];
    const FMTS: kometa_video::PixelFormat[4] = [
        kometa_video::PixelFormat.Yuv420p,
        kometa_video::PixelFormat.Yuv422p,
        kometa_video::PixelFormat.Yuv444p,
        kometa_video::PixelFormat.Gray8,
    ];
    for si in 2 {
        for ri in 2 {
            for fi in 4 {
                check_case_all_orders(19, 11, FMTS[fi], SPACES[si], RANGES[ri], 96, (si * 17 + ri * 5 + fi) as! u32);
                var f = kometa_video::VideoFrame { .. };
                assert(kometa_video::alloc_frame(f, 9, 3, FMTS[fi], SPACES[si], RANGES[ri]).ok());
                fill_extreme_yuv_corners(f);
                verify_frame_rgba_ref(f, 48, kometa_video::RgbaOrder.Rgba);
                verify_frame_rgba_ref(f, 48, kometa_video::RgbaOrder.Bgra);
            }
        }
    }
}

fn write_u10_le(buf: u8[:], byte_off: i64, v: u16) {
    guard byte_off >= 0 && byte_off + 2 <= buf.len else { return; }
    let vi: i32 = v;
    buf[byte_off] = (vi & 255) as! u8;
    buf[byte_off + 1] = ((vi >> 8) & 3) as! u8;
}

fn read_u10_le_test(buf: const u8[:], byte_off: i64) -> i32 {
    guard byte_off >= 0 && byte_off + 2 <= buf.len else { return -1; }
    let lo: i32 = buf[byte_off];
    let hi: i32 = buf[byte_off + 1];
    return (lo | (hi << 8)) & 1023;
}

fn fill_solid_yuv10(f: kometa_video::VideoFrame&, y_val: u16, u_val: u16, v_val: u16) {
    for row in f.height {
        let base = row * f.y_stride;
        for col in f.width { write_u10_le(f.y_data[..], base + col * 2, y_val); }
    }
    for row in f.chroma_height {
        let base = row * f.uv_stride;
        for col in f.chroma_width {
            write_u10_le(f.u_data[..], base + col * 2, u_val);
            write_u10_le(f.v_data[..], base + col * 2, v_val);
        }
    }
}

fn ref_yuv_coeffs_full10(cs: kometa_video::ColorSpace) -> RefYuvCoeffs {
    if cs == kometa_video::ColorSpace.Bt709 {
        return RefYuvCoeffs { y_off: 0, cy: 16336, rv: 25726, gu: 3060, gv: 7647, bu: 30313 };
    }
    if cs == kometa_video::ColorSpace.Bt2020 {
        return RefYuvCoeffs { y_off: 0, cy: 16336, rv: 24089, gu: 2688, gv: 9334, bu: 30734 };
    }
    return RefYuvCoeffs { y_off: 0, cy: 16336, rv: 22903, gu: 5622, gv: 11666, bu: 28947 };
}

fn ref_yuv_coeffs10(cs: kometa_video::ColorSpace, range: kometa_video::ColorRange) -> RefYuvCoeffs {
    if range == kometa_video::ColorRange.Full { return ref_yuv_coeffs_full10(cs); }
    var c = ref_yuv_coeffs_limited(cs);
    c.y_off = 64;
    return c;
}

fn ref_yuv_pixel10(c: RefYuvCoeffs, y_val: i32, u_val: i32, v_val: i32) -> u8, u8, u8 {
    let yy = (y_val - c.y_off) * c.cy + 32768;
    let du = u_val - 512;
    let dv = v_val - 512;
    let r = ref_clamp_u8((yy + c.rv * dv) >> 16);
    let g = ref_clamp_u8((yy - c.gu * du - c.gv * dv) >> 16);
    let b = ref_clamp_u8((yy + c.bu * du) >> 16);
    return r, g, b;
}

fn ref_gray_luma10(c: RefYuvCoeffs, y_val: i32) -> u8 {
    return ref_clamp_u8(((y_val - c.y_off) * c.cy + 32768) >> 16);
}

fn fill_pattern_yuv10(f: kometa_video::VideoFrame&, seed: u32) {
    for row in f.height {
        let base = row * f.y_stride;
        for col in f.width {
            let v: u32 = ((row * 131 + col * 73) as! u32) ^ (seed * 257);
            write_u10_le(f.y_data[..], base + col * 2, (v & 1023) as! u16);
        }
    }
    for row in f.chroma_height {
        let base = row * f.uv_stride;
        for col in f.chroma_width {
            let uv: u32 = ((row * 193 + col * 97 + 17) as! u32) ^ (seed * 31);
            let vv: u32 = ((row * 67 + col * 223 + 509) as! u32) ^ (seed >> 2);
            write_u10_le(f.u_data[..], base + col * 2, (uv & 1023) as! u16);
            write_u10_le(f.v_data[..], base + col * 2, (vv & 1023) as! u16);
        }
    }
}

fn fill_extreme_yuv10_corners(f: kometa_video::VideoFrame&) {
    const CY: u16[9] = [0, 0, 64, 511, 512, 940, 1023, 1023, 324];
    const CU: u16[9] = [0, 1023, 512, 64, 512, 0, 1023, 360, 168];
    const CV: u16[9] = [0, 1023, 512, 960, 512, 1023, 0, 960, 104];
    for row in f.height {
        let base = row * f.y_stride;
        for col in f.width {
            let idx = (row * 3 + col) % 9;
            guard idx >= 0 && idx < 9 else { return; }
            write_u10_le(f.y_data[..], base + col * 2, CY[idx]);
        }
    }
    for row in f.chroma_height {
        let base = row * f.uv_stride;
        for col in f.chroma_width {
            let idx = (row * 3 + col) % 9;
            guard idx >= 0 && idx < 9 else { return; }
            write_u10_le(f.u_data[..], base + col * 2, CU[idx]);
            write_u10_le(f.v_data[..], base + col * 2, CV[idx]);
        }
    }
}

fn verify_frame10_row_ref(
    f:          const kometa_video::VideoFrame&,
    out:        const u8[:],
    row:        i64,
    eff_stride: i64,
    c:          RefYuvCoeffs,
    is_bgra:    bool,
) {
    let row_bytes = f.width * 4;
    let dst_off = row * eff_stride;
    let dst_end = dst_off + row_bytes;
    let y_off = row * f.y_stride;
    let y_end = y_off + f.width * 2;
    guard dst_off >= 0 && dst_off <= dst_end && dst_end <= out.len else {
        assert(false);
        return;
    }
    guard y_off >= 0 && y_off <= y_end && y_end <= f.y_data.len else {
        assert(false);
        return;
    }
    verify_row_stride_pad(out, dst_off, row_bytes, eff_stride);
    let y_row = f.y_data[y_off..y_end];
    let out_row = out[dst_off..dst_end];
    if f.format == kometa_video::PixelFormat.Gray10le {
        for col in f.width {
            let luma = ref_gray_luma10(c, read_u10_le_test(y_row, col * 2));
            assert_px4(out_row, col * 4, luma, luma, luma);
        }
        return;
    }
    let uv_row = if f.format == kometa_video::PixelFormat.Yuv420p10le { row >> 1 } else { row };
    let uv_off = uv_row * f.uv_stride;
    let uv_end = uv_off + f.chroma_width * 2;
    guard uv_off >= 0 && uv_off <= uv_end && uv_end <= f.u_data.len && uv_end <= f.v_data.len else {
        assert(false);
        return;
    }
    let u_row = f.u_data[uv_off..uv_end];
    let v_row = f.v_data[uv_off..uv_end];
    let is_444 = f.format == kometa_video::PixelFormat.Yuv444p10le;
    for col in f.width {
        let cx = if is_444 { col } else { col >> 1 };
        let r, g, b = ref_yuv_pixel10(
            c,
            read_u10_le_test(y_row, col * 2),
            read_u10_le_test(u_row, cx * 2),
            read_u10_le_test(v_row, cx * 2),
        );
        if is_bgra {
            assert_px4(out_row, col * 4, b, g, r);
        } else {
            assert_px4(out_row, col * 4, r, g, b);
        }
    }
}

fn verify_frame10_rgba_ref(
    f:          const kometa_video::VideoFrame&,
    out_stride: i64,
    order:      kometa_video::RgbaOrder,
) {
    let row_bytes = f.width * 4;
    let eff_stride = if out_stride > 0 { out_stride } else { row_bytes };
    var out: u8[>..] = [];
    out.resize(eff_stride * f.height, 0x5A);
    assert(f.to_rgba8(out[..], out_stride, order).ok());

    let c = ref_yuv_coeffs10(f.color_space, f.color_range);
    let is_bgra = order == kometa_video::RgbaOrder.Bgra;
    for row in f.height {
        verify_frame10_row_ref(f, out[..], row, eff_stride, c, is_bgra);
    }

    var row_buf: u8[>..] = [];
    row_buf.resize(row_bytes, 0);
    let coeffs_10 = kometa_video::yuv_coeffs_10(f.color_space, f.color_range);
    let coeffs_8 = kometa_video::yuv_coeffs(f.color_space, f.color_range);
    for row in f.height {
        let dst_off = row * eff_stride;
        kometa_video::convert_frame_row(f, row, row_buf[..], coeffs_10, order);
        for k in row_bytes { assert(row_buf[k] == out[dst_off + k]); }
        kometa_video::convert_frame_row(f, row, row_buf[..], coeffs_8, order);
        for k in row_bytes { assert(row_buf[k] == out[dst_off + k]); }
    }
}

fn check_case10_all_orders(
    w:          i64,
    h:          i64,
    fmt:        kometa_video::PixelFormat,
    cs:         kometa_video::ColorSpace,
    range:      kometa_video::ColorRange,
    pad_stride: i64,
    seed:       u32,
) {
    var f = kometa_video::VideoFrame { .. };
    assert(kometa_video::alloc_frame(f, w, h, fmt, cs, range).ok());
    fill_pattern_yuv10(f, seed);
    verify_frame10_rgba_ref(f, 0, kometa_video::RgbaOrder.Rgba);
    verify_frame10_rgba_ref(f, 0, kometa_video::RgbaOrder.Bgra);
    verify_frame10_rgba_ref(f, pad_stride, kometa_video::RgbaOrder.Rgba);
    verify_frame10_rgba_ref(f, pad_stride, kometa_video::RgbaOrder.Bgra);
}

fn test_10bit_meta_and_helpers() {
    var f = kometa_video::VideoFrame { .. };
    assert(f.bit_depth == 8);
    assert(f.render_width == 0 && f.render_height == 0);
    assert(f.color_primaries == 2);
    assert(f.transfer_chars == 2);
    assert(f.chroma_sample_pos == 0);

    const ALL_FMTS: kometa_video::PixelFormat[8] = [
        kometa_video::PixelFormat.Yuv420p,
        kometa_video::PixelFormat.Yuv422p,
        kometa_video::PixelFormat.Yuv444p,
        kometa_video::PixelFormat.Gray8,
        kometa_video::PixelFormat.Yuv420p10le,
        kometa_video::PixelFormat.Yuv422p10le,
        kometa_video::PixelFormat.Yuv444p10le,
        kometa_video::PixelFormat.Gray10le,
    ];
    for i in 8 {
        let exp10 = i >= 4;
        assert(kometa_video::is_10bit_format(ALL_FMTS[i]) == exp10);
        assert(kometa_video::pixel_bytes(ALL_FMTS[i]) == (if exp10 { 2 } else { 1 }));
    }

    assert(kometa_video::format_for_subsampling(1, 1, false, 8) == kometa_video::PixelFormat.Yuv420p);
    assert(kometa_video::format_for_subsampling(1, 0, false, 8) == kometa_video::PixelFormat.Yuv422p);
    assert(kometa_video::format_for_subsampling(0, 0, false, 8) == kometa_video::PixelFormat.Yuv444p);
    assert(kometa_video::format_for_subsampling(1, 1, true, 8) == kometa_video::PixelFormat.Gray8);
    assert(kometa_video::format_for_subsampling(1, 1, false, 10) == kometa_video::PixelFormat.Yuv420p10le);
    assert(kometa_video::format_for_subsampling(1, 0, false, 10) == kometa_video::PixelFormat.Yuv422p10le);
    assert(kometa_video::format_for_subsampling(0, 0, false, 10) == kometa_video::PixelFormat.Yuv444p10le);
    assert(kometa_video::format_for_subsampling(1, 1, true, 10) == kometa_video::PixelFormat.Gray10le);

    assert(kometa_video::alloc_frame(
        f, 3, 3, kometa_video::PixelFormat.Yuv420p10le, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
    ).ok());
    assert(f.is_valid());
    assert(f.render_width == 3 && f.render_height == 3);
    assert(f.bit_depth == 10);
    assert(f.chroma_width == 2 && f.chroma_height == 2);
    assert(f.y_stride == 16 && f.uv_stride == 16);
    assert(f.y_data[0] == 64 && f.y_data[1] == 0);
    assert(f.u_data[0] == 0 && f.u_data[1] == 2);
    assert(f.v_data[0] == 0 && f.v_data[1] == 2);

    f.color_primaries = 9;
    f.transfer_chars = 16;
    f.chroma_sample_pos = 2;
    let saved_ys = f.y_stride;
    f.y_stride = f.width;
    assert(!f.is_valid());
    f.y_stride = saved_ys;
    assert(f.is_valid());

    f.reset();
    assert(!f.is_valid());
    assert(f.render_width == 0 && f.render_height == 0);
    assert(f.bit_depth == 8);
    assert(f.color_primaries == 2);
    assert(f.transfer_chars == 2);
    assert(f.chroma_sample_pos == 0);

    assert(kometa_video::alloc_frame(
        f, 5, 3, kometa_video::PixelFormat.Gray10le, kometa_video::ColorSpace.Bt2020, kometa_video::ColorRange.Full,
    ).ok());
    assert(f.is_valid());
    assert(f.render_width == 5 && f.render_height == 3);
    assert(f.bit_depth == 10);
    assert(f.y_stride == 16 && f.uv_stride == 0);
    assert(f.u_data.len == 0 && f.v_data.len == 0);
    assert(f.y_data[0] == 0 && f.y_data[1] == 0);
}

fn check_tail_pad_u16_le(buf: const u8[:], stride: i64, w_samples: i64, h: i64, exp_lo: u8, exp_hi: u8) {
    let w_bytes = w_samples * 2;
    for r in h {
        let base = r * stride;
        var p = w_bytes;
        while p + 1 < stride {
            assert(buf[base + p] == exp_lo && buf[base + p + 1] == exp_hi);
            p += 2;
        }
    }
}

fn test_10bit_export_u16_and_tail_padding() {
    var f = kometa_video::VideoFrame { .. };
    var y_u16: u16[>..] = [];
    var u_u16: u16[>..] = [];
    var v_u16: u16[>..] = [];
    y_u16.resize(64, 0);
    u_u16.resize(32, 0);
    v_u16.resize(32, 0);

    // Rejects 8-bit format and invalid dimensions.
    assert(kometa_video::export_planar_frame_u16(
        f, 5, 3, kometa_video::PixelFormat.Yuv420p, kometa_video::ColorSpace.Bt709,
        kometa_video::ColorRange.Limited, true, y_u16[..], 0, 8, u_u16[..], 0, 4, v_u16[..], 0,
    ) == kometa_video::VideoError.UnsupportedFormat);
    assert(kometa_video::export_planar_frame_u16(
        f, 0, 3, kometa_video::PixelFormat.Yuv420p10le, kometa_video::ColorSpace.Bt709,
        kometa_video::ColorRange.Limited, true, y_u16[..], 0, 8, u_u16[..], 0, 4, v_u16[..], 0,
    ) == kometa_video::VideoError.InvalidDimensions);

    // Pre-dirty f with 0xFF bytes of identical buffer length (5x3 -> y_stride=16, y_bytes=48).
    assert(kometa_video::alloc_frame(
        f, 5, 3, kometa_video::PixelFormat.Yuv420p10le, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
    ).ok());
    for i in f.y_data.len { f.y_data[i] = 0xFF; }
    for i in f.u_data.len { f.u_data[i] = 0xFF; }
    for i in f.v_data.len { f.v_data[i] = 0xFF; }

    let y_off:  i64 = 2;
    let y_str:  i64 = 7;
    let uv_off: i64 = 1;
    let uv_str: i64 = 5;
    for r in 3 {
        for c in 5 {
            y_u16[y_off + r * y_str + c] = (64 + r * 200 + c * 97) as! u16;
        }
    }
    for r in 2 {
        for c in 3 {
            u_u16[uv_off + r * uv_str + c] = (128 + r * 300 + c * 141) as! u16;
            v_u16[uv_off + r * uv_str + c] = (900 - r * 250 - c * 113) as! u16;
        }
    }

    assert(kometa_video::export_planar_frame_u16(
        f, 5, 3, kometa_video::PixelFormat.Yuv420p10le, kometa_video::ColorSpace.Bt709,
        kometa_video::ColorRange.Limited, true,
        y_u16[..], y_off, y_str, u_u16[..], uv_off, uv_str, v_u16[..], uv_off,
    ).ok());
    assert(f.is_valid() && f.bit_depth == 10 && f.keyframe);
    for r in 3 {
        for c in 5 {
            let exp: i32 = y_u16[y_off + r * y_str + c];
            assert(read_u10_le_test(f.y_data[..], r * f.y_stride + c * 2) == exp);
        }
    }
    for r in 2 {
        for c in 3 {
            let eu: i32 = u_u16[uv_off + r * uv_str + c];
            let ev: i32 = v_u16[uv_off + r * uv_str + c];
            assert(read_u10_le_test(f.u_data[..], r * f.uv_stride + c * 2) == eu);
            assert(read_u10_le_test(f.v_data[..], r * f.uv_stride + c * 2) == ev);
        }
    }
    check_tail_pad_u16_le(f.y_data[..], f.y_stride, 5, 3, 64, 0);
    check_tail_pad_u16_le(f.u_data[..], f.uv_stride, 3, 2, 0, 2);
    check_tail_pad_u16_le(f.v_data[..], f.uv_stride, 3, 2, 0, 2);
    verify_frame10_rgba_ref(f, 0, kometa_video::RgbaOrder.Rgba);

    // Full range reuse clears stale tail to [0, 0], and Gray10le clears chroma planes.
    assert(kometa_video::export_planar_frame_u16(
        f, 5, 3, kometa_video::PixelFormat.Yuv444p10le, kometa_video::ColorSpace.Bt2020,
        kometa_video::ColorRange.Full, false,
        y_u16[..], y_off, y_str, y_u16[..], y_off, y_str, y_u16[..], y_off,
    ).ok());
    check_tail_pad_u16_le(f.y_data[..], f.y_stride, 5, 3, 0, 0);
    check_tail_pad_u16_le(f.u_data[..], f.uv_stride, 5, 3, 0, 2);

    assert(kometa_video::export_planar_frame_u16(
        f, 5, 3, kometa_video::PixelFormat.Gray10le, kometa_video::ColorSpace.Bt709,
        kometa_video::ColorRange.Full, false,
        y_u16[..], y_off, y_str, u_u16[..], 0, 0, v_u16[..], 0,
    ).ok());
    assert(f.u_data.len == 0 && f.v_data.len == 0);
    check_tail_pad_u16_le(f.y_data[..], f.y_stride, 5, 3, 0, 0);

    // Byte export (`export_planar_frame`) with 10-bit format and short chroma fallback.
    var y_bytes:  u8[60] = [0; 60];
    var empty_uv: u8[0]  = [];
    for r in 3 {
        for c in 5 {
            write_u10_le(y_bytes[..], r * 12 + c * 2, (100 + r * 300 + c * 50) as! u16);
        }
    }
    assert(kometa_video::export_planar_frame(
        f, 5, 3, kometa_video::PixelFormat.Yuv422p10le, kometa_video::ColorSpace.Bt601,
        kometa_video::ColorRange.Limited, true,
        y_bytes[..], 0, 12, empty_uv[..], 0, 0, empty_uv[..], 0,
    ).ok());
    check_tail_pad_u16_le(f.y_data[..], f.y_stride, 5, 3, 64, 0);
    check_tail_pad_u16_le(f.u_data[..], f.uv_stride, 0, 3, 0, 2);
    check_tail_pad_u16_le(f.v_data[..], f.uv_stride, 0, 3, 0, 2);
    assert(read_u10_le_test(f.y_data[..], 2 * f.y_stride + 4 * 2) == 900);
}

fn test_10bit_colors_and_gray10() {
    var f = kometa_video::VideoFrame { .. };
    var rgba: u8[64] = [0; 64];

    // BT.601 limited white (Y=940, U=512, V=512) -> (255, 255, 255, 255)
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Yuv420p10le, kometa_video::ColorSpace.Bt601, kometa_video::ColorRange.Limited,
    ).ok());
    fill_solid_yuv10(f, 940, 512, 512);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(rgba[0] == 255 && rgba[1] == 255 && rgba[2] == 255 && rgba[3] == 255);

    // BT.601 limited black (Y=64, U=512, V=512) -> (0, 0, 0, 255)
    fill_solid_yuv10(f, 64, 512, 512);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(rgba[0] == 0 && rgba[1] == 0 && rgba[2] == 0 && rgba[3] == 255);

    // BT.601 limited pure red (Y=324, U=360, V=960) -> approx (255, 0, 0)
    fill_solid_yuv10(f, 324, 360, 960);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(abs_diff(rgba[0], 255) <= 2 && abs_diff(rgba[1], 0) <= 2 && abs_diff(rgba[2], 0) <= 2);

    // BT.709 limited pure green (Y=692, U=168, V=104) -> approx (0, 255, 0)
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Yuv444p10le, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
    ).ok());
    fill_solid_yuv10(f, 692, 168, 104);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(abs_diff(rgba[0], 0) <= 2 && abs_diff(rgba[1], 255) <= 2 && abs_diff(rgba[2], 0) <= 2);

    // BT.709 full pure blue (Y=74, U=1023, V=465) -> approx (0, 0, 255) in BGRA order
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Yuv422p10le, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv10(f, 74, 1023, 465);
    assert(f.to_rgba8(rgba[0..16], 0, kometa_video::RgbaOrder.Bgra).ok());
    assert(abs_diff(rgba[0], 255) <= 2 && abs_diff(rgba[1], 0) <= 2 && abs_diff(rgba[2], 0) <= 2 && rgba[3] == 255);

    // BT.2020 full extremes: 0 -> 0, 512 -> 128, 1023 -> 255
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Yuv420p10le, kometa_video::ColorSpace.Bt2020, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv10(f, 512, 512, 512);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(rgba[0] == 128 && rgba[1] == 128 && rgba[2] == 128);
    fill_solid_yuv10(f, 1023, 512, 512);
    assert(f.to_rgba8(rgba[0..16]).ok());
    assert(rgba[0] == 255 && rgba[1] == 255 && rgba[2] == 255);

    // Gray10le Full with padded output stride
    assert(kometa_video::alloc_frame(
        f, 2, 2, kometa_video::PixelFormat.Gray10le, kometa_video::ColorSpace.Bt601, kometa_video::ColorRange.Full,
    ).ok());
    write_u10_le(f.y_data[..], 0, 0);
    write_u10_le(f.y_data[..], 2, 512);
    write_u10_le(f.y_data[..], f.y_stride, 1023);
    write_u10_le(f.y_data[..], f.y_stride + 2, 256);

    var out: u8[32] = [0xAA; 32];
    assert(f.to_rgba8(out[..], 16, kometa_video::RgbaOrder.Rgba).ok());
    assert(out[0] == 0 && out[4] == 128 && out[8] == 0xAA);
    assert(out[16] == 255 && out[20] == 64 && out[24] == 0xAA);
}

fn test_10bit_all_formats_odd_and_extremes() {
    const FMTS: kometa_video::PixelFormat[4] = [
        kometa_video::PixelFormat.Yuv420p10le,
        kometa_video::PixelFormat.Yuv422p10le,
        kometa_video::PixelFormat.Yuv444p10le,
        kometa_video::PixelFormat.Gray10le,
    ];
    const SPACES: kometa_video::ColorSpace[3] = [
        kometa_video::ColorSpace.Bt601,
        kometa_video::ColorSpace.Bt709,
        kometa_video::ColorSpace.Bt2020,
    ];
    const RANGES: kometa_video::ColorRange[2] = [
        kometa_video::ColorRange.Limited,
        kometa_video::ColorRange.Full,
    ];
    for si in 3 {
        for ri in 2 {
            for fi in 4 {
                check_case10_all_orders(
                    19, 11, FMTS[fi], SPACES[si], RANGES[ri], 96, (si * 23 + ri * 7 + fi + 1) as! u32,
                );
                var f = kometa_video::VideoFrame { .. };
                assert(kometa_video::alloc_frame(f, 9, 3, FMTS[fi], SPACES[si], RANGES[ri]).ok());
                fill_extreme_yuv10_corners(f);
                verify_frame10_rgba_ref(f, 48, kometa_video::RgbaOrder.Rgba);
                verify_frame10_rgba_ref(f, 48, kometa_video::RgbaOrder.Bgra);
            }
        }
    }
    check_case10_all_orders(
        317, 193, kometa_video::PixelFormat.Yuv420p10le, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited, 1304, 404,
    );
    check_case10_all_orders(
        317, 193, kometa_video::PixelFormat.Yuv444p10le, kometa_video::ColorSpace.Bt2020, kometa_video::ColorRange.Full, 1312, 505,
    );
    check_case10_all_orders(
        317, 193, kometa_video::PixelFormat.Gray10le, kometa_video::ColorSpace.Bt601, kometa_video::ColorRange.Full, 1296, 606,
    );
}

fn test_rgba8_export_and_copy() {
    var src: u8[24] = [
        10, 20, 30, 255, 40, 50, 60, 200, 70, 80, 90, 128,
        11, 22, 33, 255, 44, 55, 66, 100, 77, 88, 99, 0,
    ];
    var f = kometa_video::VideoFrame { .. };
    let err = kometa_video::export_rgba8_frame(f, 3, 2, src[..], 12345, 50000, true);
    assert(kometa_video::ok(err));
    assert(f.format == kometa_video::PixelFormat.Rgba8);
    assert(f.is_valid());
    assert(f.y_stride == 16 && f.pts_us == 12345 && f.duration_us == 50000 && f.keyframe);

    var out_rgba: u8[24] = [0; 24];
    assert(kometa_video::ok(kometa_video::to_rgba8(f, out_rgba[..], 0, kometa_video::RgbaOrder.Rgba)));
    for i in 24 { assert(out_rgba[i] == src[i]); }

    var out_bgra: u8[32] = [0; 32];
    assert(kometa_video::ok(kometa_video::to_rgba8(f, out_bgra[..], 16, kometa_video::RgbaOrder.Bgra)));
    assert(out_bgra[0] == 30 && out_bgra[1] == 20 && out_bgra[2] == 10 && out_bgra[3] == 255);
    assert(out_bgra[16] == 33 && out_bgra[17] == 22 && out_bgra[18] == 11 && out_bgra[19] == 255);
}

fn hdr_sample_10(
    fmt:   kometa_video::PixelFormat,
    cs:    kometa_video::ColorSpace,
    range: kometa_video::ColorRange,
    cp:    i32,
    tc:    i32,
    yv:    u16,
    uv:    u16,
    vv:    u16,
    order: kometa_video::RgbaOrder,
) -> u8, u8, u8, u8 {
    var f = kometa_video::VideoFrame { .. };
    assert(kometa_video::alloc_frame(f, 3, 3, fmt, cs, range).ok());
    f.color_primaries = cp;
    f.transfer_chars = tc;
    fill_solid_yuv10(f, yv, uv, vv);
    var out: u8[64] = [0xAA; 64];
    assert(f.to_rgba8(out[..], 16, order).ok());
    assert(out[12] == 0xAA && out[28] == 0xAA);
    return out[0], out[1], out[2], out[3];
}

fn hdr_sample_8(
    fmt:   kometa_video::PixelFormat,
    cs:    kometa_video::ColorSpace,
    range: kometa_video::ColorRange,
    cp:    i32,
    tc:    i32,
    yv:    u8,
    uv:    u8,
    vv:    u8,
    order: kometa_video::RgbaOrder,
) -> u8, u8, u8, u8 {
    var f = kometa_video::VideoFrame { .. };
    assert(kometa_video::alloc_frame(f, 3, 3, fmt, cs, range).ok());
    f.color_primaries = cp;
    f.transfer_chars = tc;
    fill_solid_yuv(f, yv, uv, vv);
    var out: u8[64] = [0xAA; 64];
    assert(f.to_rgba8(out[..], 16, order).ok());
    assert(out[12] == 0xAA && out[28] == 0xAA);
    return out[0], out[1], out[2], out[3];
}

fn test_hdr_pq_tonemap() {
    let cs = kometa_video::ColorSpace.Bt2020;
    let lim = kometa_video::ColorRange.Limited;
    let full = kometa_video::ColorRange.Full;
    let rgba_ord = kometa_video::RgbaOrder.Rgba;

    // Black stays black (8-bit and 10-bit, limited and full).
    let br0, bg0, bb0, ba0 = hdr_sample_10(kometa_video::PixelFormat.Yuv420p10le, cs, lim, 9, 16, 64, 512, 512, rgba_ord);
    assert(br0 == 0 && bg0 == 0 && bb0 == 0 && ba0 == 255);
    let br1, bg1, bb1, ba1 = hdr_sample_10(kometa_video::PixelFormat.Yuv444p10le, cs, full, 9, 16, 0, 512, 512, rgba_ord);
    assert(br1 == 0 && bg1 == 0 && bb1 == 0 && ba1 == 255);
    let br2, bg2, bb2, ba2 = hdr_sample_8(kometa_video::PixelFormat.Yuv420p, cs, lim, 9, 16, 16, 128, 128, rgba_ord);
    assert(br2 == 0 && bg2 == 0 && bb2 == 0 && ba2 == 255);

    // 10-bit PQ midtones strictly monotonic up to peak white.
    const PQ_Y10: u16[8] = [64, 180, 320, 460, 594, 720, 840, 940];
    var prev: i32 = -1;
    for i in 8 {
        let r, g, b, a = hdr_sample_10(
            kometa_video::PixelFormat.Yuv420p10le, cs, lim, 9, 16, PQ_Y10[i], 512, 512, rgba_ord,
        );
        assert(r == g && g == b && a == 255);
        assert((r as! i32) > prev);
        prev = r;
    }
    assert(prev == 255);

    // 203-nit SDR reference white (~58% PQ -> Y=594) lands cleanly in bright SDR range.
    let w203_r, _w203_g, _w203_b, _w203_a = hdr_sample_10(
        kometa_video::PixelFormat.Yuv422p10le, cs, lim, 9, 16, 594, 512, 512, rgba_ord,
    );
    assert(w203_r >= 175 && w203_r <= 205);

    // Peak white compresses cleanly without channel wrap (10-bit Full and 8-bit Limited/Full).
    let pwf_r, pwf_g, pwf_b, pwf_a = hdr_sample_10(
        kometa_video::PixelFormat.Yuv444p10le, cs, full, 9, 16, 1023, 512, 512, rgba_ord,
    );
    assert(pwf_r == 255 && pwf_g == 255 && pwf_b == 255 && pwf_a == 255);
    let pw8_r, pw8_g, pw8_b, pw8_a = hdr_sample_8(
        kometa_video::PixelFormat.Yuv422p, cs, lim, 9, 16, 235, 128, 128, rgba_ord,
    );
    assert(pw8_r == 255 && pw8_g == 255 && pw8_b == 255 && pw8_a == 255);

    // 8-bit PQ midtones monotonic.
    const PQ_Y8: u8[6] = [16, 60, 110, 150, 200, 235];
    var prev8: i32 = -1;
    for i in 6 {
        let r, g, b, a = hdr_sample_8(
            kometa_video::PixelFormat.Yuv444p, cs, lim, 9, 16, PQ_Y8[i], 128, 128, rgba_ord,
        );
        assert(r == g && g == b && a == 255);
        assert((r as! i32) > prev8);
        prev8 = r;
    }
    assert(prev8 == 255);
}

fn test_hdr_hlg_tonemap() {
    let cs = kometa_video::ColorSpace.Bt2020;
    let lim = kometa_video::ColorRange.Limited;
    let full = kometa_video::ColorRange.Full;
    let rgba_ord = kometa_video::RgbaOrder.Rgba;

    // Black stays black.
    let br0, bg0, bb0, ba0 = hdr_sample_10(kometa_video::PixelFormat.Yuv420p10le, cs, lim, 9, 18, 64, 512, 512, rgba_ord);
    assert(br0 == 0 && bg0 == 0 && bb0 == 0 && ba0 == 255);
    let br1, bg1, bb1, ba1 = hdr_sample_8(kometa_video::PixelFormat.Yuv420p, cs, lim, 9, 18, 16, 128, 128, rgba_ord);
    assert(br1 == 0 && bg1 == 0 && bb1 == 0 && ba1 == 255);

    // 10-bit HLG midtones strictly monotonic up to peak white.
    const HLG_Y10: u16[8] = [64, 180, 320, 502, 620, 721, 830, 940];
    var prev: i32 = -1;
    for i in 8 {
        let r, g, b, a = hdr_sample_10(
            kometa_video::PixelFormat.Yuv420p10le, cs, lim, 9, 18, HLG_Y10[i], 512, 512, rgba_ord,
        );
        assert(r == g && g == b && a == 255);
        assert((r as! i32) > prev);
        prev = r;
    }
    assert(prev == 255);

    // 75% HLG reference white (~203 nits -> Y=721) lands cleanly in bright SDR range.
    let w75_r, _w75_g, _w75_b, _w75_a = hdr_sample_10(
        kometa_video::PixelFormat.Yuv422p10le, cs, lim, 9, 18, 721, 512, 512, rgba_ord,
    );
    assert(w75_r >= 175 && w75_r <= 205);

    // Peak white compresses cleanly without wrap in Full10 and 8-bit Full.
    let pwf_r, pwf_g, pwf_b, pwf_a = hdr_sample_10(
        kometa_video::PixelFormat.Yuv444p10le, cs, full, 9, 18, 1023, 512, 512, rgba_ord,
    );
    assert(pwf_r == 255 && pwf_g == 255 && pwf_b == 255 && pwf_a == 255);
    let pw8_r, pw8_g, pw8_b, pw8_a = hdr_sample_8(
        kometa_video::PixelFormat.Yuv420p, cs, full, 9, 18, 255, 128, 128, rgba_ord,
    );
    assert(pw8_r == 255 && pw8_g == 255 && pw8_b == 255 && pw8_a == 255);
}

fn check_hdr_bt2020_primaries_for_tc(tc: i32) {
    let cs = kometa_video::ColorSpace.Bt2020;
    let lim = kometa_video::ColorRange.Limited;
    let rgba_ord = kometa_video::RgbaOrder.Rgba;
    let bgra_ord = kometa_video::RgbaOrder.Bgra;

    // Saturated BT.2020 red, green, blue map cleanly without channel wrap, and BGRA swaps R/B.
    let rr, rg, rb, ra = hdr_sample_10(kometa_video::PixelFormat.Yuv420p10le, cs, lim, 9, tc, 294, 394, 960, rgba_ord);
    assert(rr > 200 && rg < 50 && rb < 50 && ra == 255);
    let br_b, br_g, br_r, br_a = hdr_sample_10(kometa_video::PixelFormat.Yuv420p10le, cs, lim, 9, tc, 294, 394, 960, bgra_ord);
    assert(br_b == rb && br_g == rg && br_r == rr && br_a == 255);

    let gr, gg, gb, ga = hdr_sample_10(kometa_video::PixelFormat.Yuv422p10le, cs, lim, 9, tc, 658, 214, 112, rgba_ord);
    assert(gg > 200 && gr < 50 && gb < 50 && ga == 255);

    let blr, blg, blb, bla = hdr_sample_10(kometa_video::PixelFormat.Yuv444p10le, cs, lim, 9, tc, 160, 900, 480, rgba_ord);
    assert(blb > 150 && blr < 50 && blg < 80 && bla == 255);

    // Off-axis color: color_primaries==9 applies BT.2020->BT.709 matrix, differing from color_primaries==1.
    let r9, g9, b9, _a9 = hdr_sample_10(kometa_video::PixelFormat.Yuv444p10le, cs, lim, 9, tc, 500, 420, 620, rgba_ord);
    let r1, g1, b1, _a1 = hdr_sample_10(kometa_video::PixelFormat.Yuv444p10le, cs, lim, 1, tc, 500, 420, 620, rgba_ord);
    assert(r9 != r1 || g9 != g1 || b9 != b1);

    // 8-bit BT.2020 red + BGRA order.
    let r8, g8, b8, a8 = hdr_sample_8(kometa_video::PixelFormat.Yuv420p, cs, lim, 9, tc, 81, 90, 240, rgba_ord);
    assert(r8 > 150 && (r8 as! i32) > (g8 as! i32) + 80 && (r8 as! i32) > (b8 as! i32) + 80 && a8 == 255);
    let b8_b, b8_g, b8_r, b8_a = hdr_sample_8(kometa_video::PixelFormat.Yuv420p, cs, lim, 9, tc, 81, 90, 240, bgra_ord);
    assert(b8_b == b8 && b8_g == g8 && b8_r == r8 && b8_a == 255);
}

fn test_hdr_bt2020_primaries_and_orders() {
    check_hdr_bt2020_primaries_for_tc(16);
    check_hdr_bt2020_primaries_for_tc(18);
}

fn main() {
    test_frame_alloc_and_bounds();
    test_bt601_and_bt709_colors();
    test_gray8_and_padded_stride();
    test_odd_3x3_all_formats_and_orders();
    test_odd_317x193_and_stride_bounds();
    test_bt709_and_bt2020_full_vs_limited_exact();
    test_10bit_meta_and_helpers();
    test_10bit_export_u16_and_tail_padding();
    test_10bit_colors_and_gray10();
    test_10bit_all_formats_odd_and_extremes();
    test_rgba8_export_and_copy();
    test_hdr_pq_tonemap();
    test_hdr_hlg_tonemap();
    test_hdr_bt2020_primaries_and_orders();
    print("render yuv tests ok\n");
}
