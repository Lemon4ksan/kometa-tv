// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp9 predict tests ok

import kometa_video from "..";

fn reset_buf(buf: u8[:], val: u8) {
    for i in buf.len { buf[i] = val; }
}

fn test_intra_dc_v_h_tm() {
    var img: u8[16 * 16] = [0; 16 * 16];
    let stride: i64 = 16;

    // DC with no top/left -> 128
    kometa_video::vp9_predict_intra_block(img[..], 0, stride, 0, 0, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_DC_PRED, false, false, false);
    for r in 4 { for c in 4 { assert(img[r * stride + c] == 128); } }

    // Fill above row [10, 20, 30, 40] and left col [20, 40, 60, 80], top-left = 10
    let off = 4 * stride + 4;
    img[3 * stride + 3] = 10;
    for c in 4 { img[3 * stride + 4 + c] = ((c + 1) * 10) as! u8; }
    for r in 4 { img[(4 + r) * stride + 3] = ((r + 1) * 20) as! u8; }

    // DC top-only: (10+20+30+40 + 2)/4 = 25
    kometa_video::vp9_predict_intra_block(img[..], off, stride, 4, 4, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_DC_PRED, true, false, false);
    assert(img[off] == 25 && img[off + 3 * stride + 3] == 25);

    // DC left-only: (20+40+60+80 + 2)/4 = 50
    kometa_video::vp9_predict_intra_block(img[..], off, stride, 4, 4, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_DC_PRED, false, true, false);
    assert(img[off] == 50);

    // DC both: (100 + 200 + 4)/8 = 38
    kometa_video::vp9_predict_intra_block(img[..], off, stride, 4, 4, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_DC_PRED, true, true, false);
    assert(img[off] == 38);

    // V_PRED copies above
    kometa_video::vp9_predict_intra_block(img[..], off, stride, 4, 4, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_V_PRED, true, true, false);
    for r in 4 { assert(img[off + r * stride + 2] == 30); }

    // H_PRED copies left
    kometa_video::vp9_predict_intra_block(img[..], off, stride, 4, 4, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_H_PRED, true, true, false);
    for c in 4 { assert(img[off + 2 * stride + c] == 60); }

    // TM_PRED: left[3] + above[3] - tl = 80 + 40 - 10 = 110
    kometa_video::vp9_predict_intra_block(img[..], off, stride, 4, 4, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_TM_PRED, true, true, false);
    assert(img[off] == 20 + 10 - 10 && img[off + 3 * stride + 3] == 110);
}

fn test_intra_directional_and_borders() {
    var img: u8[32 * 32] = [100; 32 * 32];
    let stride: i64 = 32;
    let off = 8 * stride + 8;

    for i in 16 { img[7 * stride + 8 + i] = (40 + i * 8) as! u8; }
    for i in 8 { img[(8 + i) * stride + 7] = (180 - i * 10) as! u8; }
    img[7 * stride + 7] = 50;

    // 4x4 D45 uses top-right A..H when have_tr=true vs extends D when have_tr=false
    var p_tr: u8[32 * 32] = [0; 32 * 32];
    for i in img.len { p_tr[i] = img[i]; }
    kometa_video::vp9_predict_intra_block(img[..], off, stride, 8, 8, 32, 32, kometa_video::VP9_TX_4X4, kometa_video::VP9_D45_PRED, true, true, false);
    kometa_video::vp9_predict_intra_block(p_tr[..], off, stride, 8, 8, 32, 32, kometa_video::VP9_TX_4X4, kometa_video::VP9_D45_PRED, true, true, true);
    // Without TR, (3,3) gets D = 40 + 3*8 = 64; with TR, (3,3) gets H = 40 + 7*8 = 96
    assert(img[off + 3 * stride + 3] == 64);
    assert(p_tr[off + 3 * stride + 3] == 96);

    // 4x4 D63 with TR vs without TR
    kometa_video::vp9_predict_intra_block(img[..], off, stride, 8, 8, 32, 32, kometa_video::VP9_TX_4X4, kometa_video::VP9_D63_PRED, true, true, false);
    kometa_video::vp9_predict_intra_block(p_tr[..], off, stride, 8, 8, 32, 32, kometa_video::VP9_TX_4X4, kometa_video::VP9_D63_PRED, true, true, true);
    assert(img[off + 3 * stride + 3] == 64 && p_tr[off + 3 * stride + 3] > 64);

    // Exercise D117, D135, D153, D207 at 8x8 and clamped 16x16 partial frame border
    let modes: i32[4] = [kometa_video::VP9_D117_PRED, kometa_video::VP9_D135_PRED, kometa_video::VP9_D153_PRED, kometa_video::VP9_D207_PRED];
    for m in modes {
        kometa_video::vp9_predict_intra_block(img[..], off, stride, 8, 8, 32, 32, kometa_video::VP9_TX_8X8, m, true, true, false);
    }
    // Partial border: x0=24 on frame_w=28, y0=24 on frame_h=28 for 16x16
    kometa_video::vp9_predict_intra_block(img[..], 24 * stride + 24, stride, 24, 24, 28, 28, kometa_video::VP9_TX_16X16, kometa_video::VP9_D135_PRED, true, true, false);
}

fn test_inter_mc_and_scaling() {
    var ref_img: u8[32 * 32] = [0; 32 * 32];
    for r in 32 {
        for c in 32 {
            ref_img[r * 32 + c] = (c * 4 + r * 2) as! u8;
        }
    }
    var dst: u8[32 * 32] = [0; 32 * 32];
    var sf = kometa_video::Vp9ScaleFactor { .. };
    kometa_video::vp9_setup_scale_factors(sf, 32, 32, 32, 32);
    assert(sf.valid && !sf.scaled);

    // Zero MV copy at (4,4)
    kometa_video::vp9_predict_inter_plane(
        ref_img[..], 32, 32, 32, dst[..], 4 * 32 + 4, 32, 4, 4, 0, 0, 8, 8, 8, 8, 0, 0, 0, 0, 0, 128, 0, 128, 0, 0, kometa_video::VP9_FILTER_EIGHTTAP, sf, false,
    );
    assert(dst[4 * 32 + 4] == ref_img[4 * 32 + 4]);

    // Compound blend with constant pixel +4: avg(24, 28) = 26
    for i in ref_img.len { ref_img[i] = 28; }
    reset_buf(dst[..], 24);
    kometa_video::vp9_predict_inter_plane(
        ref_img[..], 32, 32, 32, dst[..], 0, 32, 0, 0, 0, 0, 4, 4, 4, 4, 0, 0, 0, 0, 0, 128, 0, 128, 0, 0, kometa_video::VP9_FILTER_EIGHTTAP, sf, true,
    );
    assert(dst[0] == 26);

    // Bilinear half-pel interpolation: [10, 20, 30, ...] at x_q4 = 8 (half pel): mv_c = 4 (in q3 => q4 = 8)
    for r in 32 { for c in 32 { ref_img[r * 32 + c] = (c * 10) as! u8; } }
    kometa_video::vp9_predict_inter_plane(
        ref_img[..], 32, 32, 32, dst[..], 0, 32, 0, 0, 0, 0, 8, 8, 8, 8, 0, 0, 0, 0, 0, 128, 0, 128, 0, 4, kometa_video::VP9_FILTER_BILINEAR, sf, false,
    );
    assert(dst[0] == 5 && dst[1] == 15 && dst[2] == 25);

    // Out-of-bounds UMV border extension clamping & 2D eighttap filter
    kometa_video::vp9_predict_inter_plane(
        ref_img[..], 32, 16, 16, dst[..], 0, 32, 0, 0, 0, 0, 8, 8, 8, 8, 0, 0, 0, 0, 0, 128, 0, 128, -44, -44, kometa_video::VP9_FILTER_EIGHTTAP, sf, false,
    );
    assert(dst[0] == 0);

    // Scaled 1/2x reference frame test (ref 16x16 -> cur 32x32 => step = 8 q4)
    kometa_video::vp9_setup_scale_factors(sf, 16, 16, 32, 32);
    assert(sf.valid && sf.scaled && sf.x_step_q4 == 8 && sf.y_step_q4 == 8);
    kometa_video::vp9_predict_inter_plane(
        ref_img[..], 32, 16, 16, dst[..], 0, 32, 0, 0, 0, 0, 8, 8, 8, 8, 0, 0, 0, 0, -128, 128, -128, 128, 0, 0, kometa_video::VP9_FILTER_BILINEAR, sf, false,
    );
    assert(dst[0] == 0 && dst[1] == 5 && dst[2] == 10);
}

fn main() {
    test_intra_dc_v_h_tm();
    test_intra_directional_and_borders();
    test_inter_mc_and_scaling();
    print("codec vp9 predict tests ok\n");
}
