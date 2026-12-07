// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 intra tests ok

import std;
import kometa_video from "..";

fn test_intra4x4_mpm_and_avail_tr() {
    assert(kometa_video::h264_intra4x4_mpm(false, 5, true, 1) == 2);
    assert(kometa_video::h264_intra4x4_mpm(true, 5, false, 1) == 2);
    assert(kometa_video::h264_intra4x4_mpm(true, 7, true, 3) == 3);

    assert(kometa_video::h264_intra4x4_avail_tr(0, true, false) == true);
    assert(kometa_video::h264_intra4x4_avail_tr(3, true, true) == false);
    assert(kometa_video::h264_intra4x4_avail_tr(5, true, false) == false);
    assert(kometa_video::h264_intra4x4_avail_tr(5, true, true) == true);
    assert(kometa_video::h264_intra4x4_avail_tr(11, true, true) == false);
    assert(kometa_video::h264_intra4x4_avail_tr(14, false, false) == true);
}

fn test_intra4x4_modes() {
    let stride: i64 = 16;
    var plane: u8[16 * 12] = [0; 192];
    let off: i64 = 2 * stride + 4;

    // Top row: [10, 20, 30, 40 | 50, 60, 70, 80], Left col: [12, 22, 32, 42], TL: 8
    plane[off - stride - 1] = 8;
    for i in 8 { plane[off - stride + i] = ((i + 1) * 10) as! u8; }
    for y in 4 { plane[off + y * stride - 1] = (12 + y * 10) as! u8; }

    // Mode 0 Vertical
    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_V, true, true, true, true));
    assert(plane[off] == 10 && plane[off + 3] == 40 && plane[off + 3 * stride + 2] == 30);

    // Mode 1 Horizontal
    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_H, true, true, true, true));
    assert(plane[off] == 12 && plane[off + stride + 3] == 22 && plane[off + 3 * stride] == 42);

    // Mode 2 DC: none / left-only / top-only / both
    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_DC, false, false, false, false));
    assert(plane[off] == 128);
    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_DC, true, false, false, false));
    assert(plane[off] == 25); // (10+20+30+40+2)>>2 = 25
    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_DC, true, true, true, true));
    assert(plane[off] == 26); // (100+108+4)>>3 = 26

    // Mode 3 DDL without TR replicates A3=40 -> (30+80+40+2)>>2 = 38 at (0,2), (40+120+2)>>2 = 40 at (3,3)
    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_DDL, true, false, false, false));
    assert(plane[off] == ((10 + 40 + 30 + 2) >> 2));
    assert(plane[off + 3 * stride + 3] == 40);

    // Mode 3 DDL with TR uses t6=70, t7=80 -> (70+240+2)>>2 = 78
    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_DDL, true, false, false, true));
    assert(plane[off + 3 * stride + 3] == 78);

    // Mode 4 DDR, Mode 5 VR, Mode 6 HD, Mode 7 VL, Mode 8 HU sanity & exact pixel checks
    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_DDR, true, true, true, false));
    assert(plane[off] == ((12 + 16 + 10 + 2) >> 2)); // avg3(L0=12, TL=8, A0=10) = 10

    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_VR, true, true, true, false));
    assert(plane[off] == ((8 + 10 + 1) >> 1)); // avg2(TL=8, A0=10) = 9
    assert(plane[off + stride] == ((12 + 16 + 10 + 2) >> 2)); // zVR=-1 -> avg3(L0=12,TL=8,A0=10)=10
    assert(plane[off + stride + 1] == ((8 + 20 + 20 + 2) >> 2)); // zVR=1 -> avg3(TL=8,A0=10,A1=20)=12
    assert(plane[off + 3 * stride] == ((32 + 44 + 12 + 2) >> 2)); // zVR=-3 -> avg3(L2=32,L1=22,L0=12)=22

    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_HD, true, true, true, false));
    assert(plane[off] == ((8 + 12 + 1) >> 1)); // avg2(TL=8, L0=12) = 10
    assert(plane[off + 1] == ((12 + 16 + 10 + 2) >> 2)); // zHD=-1 -> 10
    assert(plane[off + 3] == ((10 + 40 + 30 + 2) >> 2)); // zHD=-3 -> avg3(A0=10,A1=20,A2=30)=20

    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_VL, true, false, false, true));
    assert(plane[off] == ((10 + 20 + 1) >> 1));

    assert(kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_HU, false, true, false, false));
    assert(plane[off + 3 * stride + 3] == 42); // L3 replicated in bottom corner

    // Missing required neighbor returns false
    assert(!kometa_video::h264_pred_intra4x4(plane[..], off, stride, kometa_video::H264_I4X4_VR, true, false, false, false));
}

fn test_intra16x16_and_chroma8x8() {
    let stride: i64 = 24;
    var plane: u8[24 * 20] = [0; 480];
    let off: i64 = stride + 1;

    // Linear ramp on top & left for exact Intra_16x16 Plane check: p[x,y] = 2*x + 3*y + 40
    plane[off - stride - 1] = 35; // (-1,-1) = 40 - 2 - 3 = 35
    for x in 16 { plane[off - stride + x] = (40 - 3 + 2 * x) as! u8; }
    for y in 16 { plane[off + y * stride - 1] = (40 - 2 + 3 * y) as! u8; }

    assert(kometa_video::h264_pred_intra16x16(plane[..], off, stride, kometa_video::H264_I16_PLANE, true, true, true));
    assert(plane[off + 7 * stride + 7] == 75);
    assert(plane[off + 15 * stride + 15] >= 110);

    // Chroma DC (mode 0) asymmetrical top-right & bottom-left subblock rules!
    let cs: i64 = 12;
    var cplane: u8[12 * 10] = [0; 120];
    let coff: i64 = cs + 1;
    for i in 4 {
        cplane[coff - cs + i] = 20;      // A[0..3] = 20
        cplane[coff - cs + 4 + i] = 60;  // A[4..7] = 60
        cplane[coff + i * cs - 1] = 40;  // L[0..3] = 40
        cplane[coff + (4 + i) * cs - 1] = 100; // L[4..7] = 100
    }
    assert(kometa_video::h264_pred_chroma8x8(cplane[..], coff, cs, kometa_video::H264_CHROMA_DC, true, true, true));
    assert(cplane[coff] == 30);                   // TL subblock: (20+40)/2 = 30
    assert(cplane[coff + 4] == 60);               // TR subblock: A[4..7] only = 60
    assert(cplane[coff + 4 * cs] == 100);         // BL subblock: L[4..7] only = 100
    assert(cplane[coff + 4 * cs + 4] == 80);      // BR subblock: (60+100)/2 = 80
}

fn main() {
    test_intra4x4_mpm_and_avail_tr();
    test_intra4x4_modes();
    test_intra16x16_and_chroma8x8();
    print("codec h264 intra tests ok\n");
}
