// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 deblock tests ok

import std;
import kometa_video from "..";

fn test_bs_derivation_rules() {
    var mb_info: kometa_video::H264MbDeblockInfo[2] = [
        kometa_video::H264MbDeblockInfo { slice_id: 0, is_intra: false, cbf_4x4_mask: 0 },
        kometa_video::H264MbDeblockInfo { slice_id: 0, is_intra: true, cbf_4x4_mask: 0 },
    ];
    var mvs: kometa_video::H264Mv[32] = [kometa_video::H264Mv { x: 0, y: 0, ref_idx: 0, ref_id: 1 }; 32];

    // MB(1,0) left edge (edge_idx=0) touches intra MB(1,0) -> bS=4; internal -> bS=3
    assert(kometa_video::h264_edge_bs(1, 0, 0, 0, true, 2, mb_info[..], mvs[..]) == 4);
    assert(kometa_video::h264_edge_bs(1, 0, 1, 0, true, 2, mb_info[..], mvs[..]) == 3);

    // Both inter: CBF set on q -> bS=2; MV diff >= 4 -> bS=1; identical -> bS=0
    mb_info[1].is_intra = false;
    mb_info[1].cbf_4x4_mask = 1; // block (0,0) of MB 1
    assert(kometa_video::h264_edge_bs(1, 0, 0, 0, true, 2, mb_info[..], mvs[..]) == 2);
    mb_info[1].cbf_4x4_mask = 0;
    assert(kometa_video::h264_edge_bs(1, 0, 0, 0, true, 2, mb_info[..], mvs[..]) == 0);
    mvs[4] = kometa_video::H264Mv { x: 4, y: 0, ref_idx: 0, ref_id: 1 }; // gx=4, gy=0
    assert(kometa_video::h264_edge_bs(1, 0, 0, 0, true, 2, mb_info[..], mvs[..]) == 1);
}

fn test_normal_and_strong_edge_filtering() {
    // 32x16 frame (2x1 MBs), vertical MB boundary at x=16
    var y: u8[32 * 16] = [100; 512];
    var u: u8[16 * 8]  = [100; 128];
    var v: u8[16 * 8]  = [100; 128];
    for row in 16 {
        for col in 16..32 { y[row * 32 + col] = 140; }
    }
    for row in 8 {
        for col in 8..16 {
            u[row * 16 + col] = 140;
            v[row * 16 + col] = 140;
        }
    }

    var mb_info: kometa_video::H264MbDeblockInfo[2] = [
        kometa_video::H264MbDeblockInfo { slice_id: 0, qp_y: 40, qp_cb: 36, qp_cr: 36, is_intra: true },
        kometa_video::H264MbDeblockInfo { slice_id: 0, qp_y: 40, qp_cb: 36, qp_cr: 36, is_intra: true },
    ];
    var mvs: kometa_video::H264Mv[32] = [kometa_video::H264Mv {}; 32];

    kometa_video::h264_deblock_frame(y[..], u[..], v[..], 32, 16, 2, 1, mb_info[..], mvs[..]);

    // With qp=40 (alpha=80 -> small_gap thresh 22), step=40 exceeds small_gap: filters p0/q0 strongly, leaves p1/p2 untouched
    assert(y[13] == 100 && y[14] == 100 && y[15] == 110 && y[16] == 130);
    assert(u[7] == 110 && u[8] == 130);

    // Step=18 < 22 triggers 3-tap strong intra smoothing across p2, p1, p0, q0, q1, q2
    for row in 16 {
        for col in 16 { y[row * 32 + col] = 100; }
        for col in 16..32 { y[row * 32 + col] = 118; }
    }
    kometa_video::h264_deblock_frame(y[..], u[..], v[..], 32, 16, 2, 1, mb_info[..], mvs[..]);
    assert(y[13] > 100 && y[13] < y[14] && y[14] < y[15] && y[15] < y[16]);

    // Low QP (qp=10 -> alpha=0, beta=0) must leave sharp edge untouched
    var y2: u8[32 * 16] = [100; 512];
    for row in 16 {
        for col in 16..32 { y2[row * 32 + col] = 140; }
    }
    mb_info[0].qp_y = 10;
    mb_info[1].qp_y = 10;
    kometa_video::h264_deblock_frame(y2[..], u[..], v[..], 32, 16, 2, 1, mb_info[..], mvs[..]);
    assert(y2[15] == 100 && y2[16] == 140);
}

fn main() {
    test_bs_derivation_rules();
    test_normal_and_strong_edge_filtering();
    print("codec h264 deblock tests ok\n");
}
