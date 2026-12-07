// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 inter tests ok

import std;
import kometa_video from "..";

fn test_luma_quarter_pel_and_clamping() {
    // 12x12 reference plane with a sharp horizontal step at col x=5 -> x=6 (0 vs 200)
    var refp: u8[144] = [0; 144];
    for y in 12 {
        for x in 12 {
            refp[y * 12 + x] = if x >= 6 { 200 } else { 40 };
        }
    }
    var dst: u8[16] = [0; 16];

    // Integer copy at (4, 2)
    kometa_video::h264_mc_luma(dst[..], 0, 4, refp[..], 12, 12, 12, 4, 2, 0, 0, 4, 4);
    assert(dst[0] == 40 && dst[1] == 40 && dst[2] == 200 && dst[3] == 200);

    // Half-pel right (dx=2, dy=0) from (5,2): [x=3..8] = [40, 40, 40, 200, 200, 200]
    // 6-tap = 40 - 200 + 800 + 4000 - 1000 + 200 = 3840 -> (3840+16)>>5 = 120
    kometa_video::h264_mc_luma(dst[..], 0, 4, refp[..], 12, 12, 12, 5, 2, 2, 0, 4, 4);
    assert(dst[0] == 120);

    // Quarter-pel left (dx=1, dy=0) from (5,2): (40 + 120 + 1) >> 1 = 80
    kometa_video::h264_mc_luma(dst[..], 0, 4, refp[..], 12, 12, 12, 5, 2, 1, 0, 4, 4);
    assert(dst[0] == 80);

    // Negative out-of-bounds MV clamps to top-left border cleanly
    kometa_video::h264_mc_luma(dst[..], 0, 4, refp[..], 12, 12, 12, 0, 0, -20, -20, 4, 4);
    for i in 16 { assert(dst[i] == 40); }
}

fn test_luma_2d_center_half_pel() {
    // Impulse at (5,5) = 255 in 12x12 frame -> verify center half-pel j unrounded 2D gain
    var refp: u8[144] = [0; 144];
    refp[5 * 12 + 5] = 255;
    var dst: u8[16] = [0; 16];
    // Fetch 4x4 around (5,5) with mv=(2,2) -> pos (0,0) has center j touching ref(5,5) with 20*20 weight!
    kometa_video::h264_mc_luma(dst[..], 0, 4, refp[..], 12, 12, 12, 5, 5, 2, 2, 4, 4);
    // Expected: (20 * (20 * 255) + 512) >> 10 = (102000 + 512) >> 10 = 100
    assert(dst[0] == 100);
}

fn test_chroma_eighth_pel() {
    // 4x4 chroma ref: col>=2 is 160, else 0
    var cref: u8[16] = [
        0, 0, 160, 160,
        0, 0, 160, 160,
        0, 0, 160, 160,
        0, 0, 160, 160,
    ];
    var dst: u8[16] = [0; 16];
    // At (1, 1) with mv_x = 3, mv_y = 0 -> (5*0 + 3*160 + 4) >> 3 = 60?
    // Wait formula: ((8-3)*8*0 + 3*8*160 + 32) >> 6 = (3840 + 32) >> 6 = 60!
    kometa_video::h264_mc_chroma(dst[..], 0, 4, cref[..], 4, 4, 4, 1, 1, 3, 0, 2, 2);
    assert(dst[0] == 60);
    // Test negative mv=-1 -> mv_x >> 3 = -1, dx = 7 around x=2: (1*160 + 7*0 + ...)?
    // Wait ix = 2 + (-1 >> 3) = 1, dx = 7 -> (1*0 + 7*160 + ...)*8 >> 6 = 140
    kometa_video::h264_mc_chroma(dst[..], 0, 4, cref[..], 4, 4, 4, 2, 1, -1, 0, 2, 2);
    assert(dst[0] == 140);
}

fn test_mvp_median_directional_and_pskip() {
    // 3x2 MBs -> 12x8 grid of 4x4 MVs
    var slices: i32[6]                   = [0; 6];
    var mvs:    kometa_video::H264Mv[96] = [kometa_video::H264Mv {}; 96];

    // MB(0,1): P_Skip has A=MB(-1,1) unavailable -> returns (0,0)
    let sx0, sy0 = kometa_video::h264_mvp_pskip(0, 1, 3, 2, 0, slices[..], mvs[..]);
    assert(sx0 == 0 && sy0 == 0);

    // Fill MB(0,0) top, MB(1,0) top, MB(2,0) top-right, MB(0,1) left for target MB(1,1) at (gx=4, gy=4)
    mvs[4 * 12 + 3] = kometa_video::H264Mv { x: 10, y: -4, ref_idx: 0 }; // A: (3,4)
    mvs[3 * 12 + 4] = kometa_video::H264Mv { x: 20, y: 12, ref_idx: 0 }; // B: (4,3)
    mvs[3 * 12 + 8] = kometa_video::H264Mv { x: 30, y: 4, ref_idx: 0 };  // C: (8,3)

    // Median of (10,20,30)=20 and (-4,12,4)=4
    let mx, my = kometa_video::h264_predict_mv(4, 4, 4, 0, kometa_video::H264_PART_OTHER, 3, 2, 0, slices[..], mvs[..]);
    assert(mx == 20 && my == 4);

    // P_Skip when both A and B available and non-zero also gives median (20, 4)
    let psmx, psmy = kometa_video::h264_mvp_pskip(1, 1, 3, 2, 0, slices[..], mvs[..]);
    assert(psmx == 20 && psmy == 4);

    // Directional 16x8 top selects B directly, bottom selects A directly
    let dx_t, dy_t = kometa_video::h264_predict_mv(4, 4, 4, 0, kometa_video::H264_PART_16X8_TOP, 3, 2, 0, slices[..], mvs[..]);
    assert(dx_t == 20 && dy_t == 12);

    // If only B matches ref_idx=1 (A=0, C=0), non-directional picks B directly
    mvs[3 * 12 + 4] = kometa_video::H264Mv { x: -8, y: 6, ref_idx: 1 };
    let rmx, rmy = kometa_video::h264_predict_mv(4, 4, 4, 1, kometa_video::H264_PART_OTHER, 3, 2, 0, slices[..], mvs[..]);
    assert(rmx == -8 && rmy == 6);
}

fn main() {
    test_luma_quarter_pel_and_clamping();
    test_luma_2d_center_half_pel();
    test_chroma_eighth_pel();
    test_mvp_median_directional_and_pskip();
    print("codec h264 inter tests ok\n");
}
