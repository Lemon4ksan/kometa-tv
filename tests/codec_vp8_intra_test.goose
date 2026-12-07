// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp8 intra tests ok

import std;
import kometa_video from "..";

fn test_border_fixups_and_nxn_modes() {
    // 32x32 bordered buffer: stride = 32, mb_off = 16*32 + 16 (BORDER_PIXELS = 16)
    const STRIDE: i64 = 48;
    var plane: u8[36 * 48] = [0; 36 * 48];
    let mb_off: i64 = 16 * STRIDE + 16;

    // Frame top-left (row=0, col=0) with DC_PRED -> left=129, above=127 -> avg(16*(129+127)+16)/32 = 128
    kometa_video::vp8_fixup_left(plane[..], mb_off, STRIDE, 16, 0, kometa_video::VP8_DC_PRED);
    kometa_video::vp8_fixup_above(plane[..], mb_off, STRIDE, 16, 0, kometa_video::VP8_DC_PRED);
    kometa_video::vp8_predict_nxn(plane[..], mb_off, STRIDE, 16, kometa_video::VP8_DC_PRED);
    assert(plane[mb_off] == 128);
    assert(plane[mb_off + 15 * STRIDE + 15] == 128);

    // Non-DC top-left TM_PRED checks V/H/TM formulas cleanly:
    // Set above = [100..115], left = [20..35], top-left = 50 -> (20 + 100 - 50) = 70
    for i in 16 {
        plane[mb_off - STRIDE + i] = (100 + i) as! u8;
        plane[mb_off + i * STRIDE - 1] = (20 + i) as! u8;
    }
    plane[mb_off - STRIDE - 1] = 50;
    kometa_video::vp8_predict_nxn(plane[..], mb_off, STRIDE, 16, kometa_video::VP8_TM_PRED);
    assert(plane[mb_off] == 70);
    assert(plane[mb_off + 15] == 85);
    assert(plane[mb_off + 15 * STRIDE] == 85);
    assert(plane[mb_off + 15 * STRIDE + 15] == 100);
}

fn test_4x4_directional_modes() {
    const STRIDE: i64 = 32;
    var p: u8[24 * 32] = [0; 24 * 32];
    let off: i64 = 8 * STRIDE + 8;

    // Initialize top [-1..7] and left [0..3]
    p[off - STRIDE - 1] = 40;
    for i in 8 { p[off - STRIDE + i] = (60 + i * 8) as! u8; }
    for r in 4 { p[off + r * STRIDE - 1] = (20 + r * 8) as! u8; }

    // B_VE_PRED: avg3(40, 60, 68) = (40 + 120 + 68 + 2) >> 2 = 57
    kometa_video::vp8_predict_4x4(p[..], off, STRIDE, kometa_video::VP8_B_VE_PRED);
    assert(p[off] == 57 && p[off + 3 * STRIDE] == 57);

    // B_LD_PRED uses above[0..7] diagonally down-left
    kometa_video::vp8_predict_4x4(p[..], off, STRIDE, kometa_video::VP8_B_LD_PRED);
    let expected_ld0 = ((60 + 2 * 68 + 76 + 2) >> 2) as! u8;
    let expected_ld3 = ((84 + 2 * 92 + 100 + 2) >> 2) as! u8;
    assert(p[off] == expected_ld0);
    assert(p[off + 3] == expected_ld3 && p[off + 3 * STRIDE] == expected_ld3);

    // B_RD_PRED, B_VR_PRED, B_VL_PRED, B_HD_PRED, B_HU_PRED all stay cleanly bounded
    kometa_video::vp8_predict_4x4(p[..], off, STRIDE, kometa_video::VP8_B_RD_PRED);
    assert(p[off + STRIDE + 1] == p[off]);
    kometa_video::vp8_predict_4x4(p[..], off, STRIDE, kometa_video::VP8_B_VR_PRED);
    assert(p[off + 2 * STRIDE + 1] == p[off]);
    kometa_video::vp8_predict_4x4(p[..], off, STRIDE, kometa_video::VP8_B_VL_PRED);
    assert(p[off + 2 * STRIDE] == p[off + 1]);
    kometa_video::vp8_predict_4x4(p[..], off, STRIDE, kometa_video::VP8_B_HD_PRED);
    assert(p[off + STRIDE + 2] == p[off]);
    kometa_video::vp8_predict_4x4(p[..], off, STRIDE, kometa_video::VP8_B_HU_PRED);
    assert(p[off + 2 * STRIDE + 2] == p[off + 3 * STRIDE - 1]);
    assert(p[off + 3 * STRIDE + 3] == p[off + 3 * STRIDE - 1]);
}

fn test_copy_down_bpred() {
    const STRIDE: i64 = 48;
    var p: u8[36 * 48] = [0; 36 * 48];
    let mb_off: i64 = 16 * STRIDE + 16;
    p[mb_off - STRIDE + 16] = 11;
    p[mb_off - STRIDE + 17] = 22;
    p[mb_off - STRIDE + 18] = 33;
    p[mb_off - STRIDE + 19] = 44;

    kometa_video::vp8_copy_down_bpred(p[..], mb_off, STRIDE);
    for row_grp in 1..4 {
        let ro = mb_off - STRIDE + row_grp * 4 * STRIDE + 16;
        assert(p[ro] == 11 && p[ro + 1] == 22 && p[ro + 2] == 33 && p[ro + 3] == 44);
    }
}

fn main() {
    test_border_fixups_and_nxn_modes();
    test_4x4_directional_modes();
    test_copy_down_bpred();
    print("codec vp8 intra tests ok\n");
}
