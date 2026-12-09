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

fn main() {
    test_frame_alloc_and_bounds();
    test_bt601_and_bt709_colors();
    test_gray8_and_padded_stride();
    test_odd_3x3_all_formats_and_orders();
    test_odd_317x193_and_stride_bounds();
    test_bt709_and_bt2020_full_vs_limited_exact();
    print("render yuv tests ok\n");
}
