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

fn main() {
    test_frame_alloc_and_bounds();
    test_bt601_and_bt709_colors();
    test_gray8_and_padded_stride();
    print("render yuv tests ok\n");
}
