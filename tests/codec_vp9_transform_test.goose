// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp9 transform tests ok

import kometa_video from "..";

fn fill_u8(dst: u8[:], val: u8) {
    for i in dst.len { dst[i] = val; }
}

fn clear_i32(dst: i32[:]) {
    for i in dst.len { dst[i] = 0; }
}

fn check_planes_equal(a: const u8[:], b: const u8[:]) {
    assert(a.len == b.len);
    for i in a.len { assert(a[i] == b[i]); }
}

fn test_iwht_lossless() {
    var coeff: i32[16] = [0; 16];
    var p1:    u8[16]  = [100; 16];
    var p2:    u8[16]  = [100; 16];

    coeff[0] = 64;
    kometa_video::vp9_inv_txfm_add(p1[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, true, 1);
    kometa_video::vp9_inv_txfm_add(p2[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, true, 16);
    check_planes_equal(p1[..], p2[..]);
    for i in 16 { assert(p1[i] == 104); }

    fill_u8(p1[..], 128);
    coeff[1] = 16;
    kometa_video::vp9_inv_txfm_add(p1[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, true, 16);
    for r in 4 {
        assert(p1[r * 4] == 133);
        assert(p1[r * 4 + 1] == 133);
        assert(p1[r * 4 + 2] == 131);
        assert(p1[r * 4 + 3] == 131);
    }
}

fn test_idct_dc_and_eob_equivalence() {
    var coeff:  i32[1024] = [0; 1024];
    var p_fast: u8[1024]  = [128; 1024];
    var p_full: u8[1024]  = [128; 1024];

    // 4x4 DC = 160 -> delta = +5
    coeff[0] = 160;
    kometa_video::vp9_inv_txfm_add(p_fast[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, false, 1);
    kometa_video::vp9_inv_txfm_add(p_full[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, false, 16);
    check_planes_equal(p_fast[..], p_full[..]);
    for i in 16 { assert(p_fast[i] == 133); }

    // 8x8 DC and upper-4x4 AC paths
    fill_u8(p_fast[..], 100);
    fill_u8(p_full[..], 100);
    var p_mid: u8[1024] = [100; 1024];
    coeff[0] = 320;
    kometa_video::vp9_inv_txfm_add(p_fast[..], 0, 8, coeff[..], kometa_video::VP9_TX_8X8, kometa_video::VP9_DCT_DCT, false, 1);
    kometa_video::vp9_inv_txfm_add(p_mid[..], 0, 8, coeff[..], kometa_video::VP9_TX_8X8, kometa_video::VP9_DCT_DCT, false, 12);
    kometa_video::vp9_inv_txfm_add(p_full[..], 0, 8, coeff[..], kometa_video::VP9_TX_8X8, kometa_video::VP9_DCT_DCT, false, 64);
    check_planes_equal(p_fast[..], p_mid[..]);
    check_planes_equal(p_mid[..], p_full[..]);

    // 16x16 DC / eob=10 / eob=38 / eob=256 equivalence
    fill_u8(p_fast[..], 90);
    fill_u8(p_mid[..], 90);
    fill_u8(p_full[..], 90);
    var p_mid2: u8[1024] = [90; 1024];
    coeff[0] = 512;
    kometa_video::vp9_inv_txfm_add(p_fast[..], 0, 16, coeff[..], kometa_video::VP9_TX_16X16, kometa_video::VP9_DCT_DCT, false, 1);
    kometa_video::vp9_inv_txfm_add(p_mid[..], 0, 16, coeff[..], kometa_video::VP9_TX_16X16, kometa_video::VP9_DCT_DCT, false, 10);
    kometa_video::vp9_inv_txfm_add(p_mid2[..], 0, 16, coeff[..], kometa_video::VP9_TX_16X16, kometa_video::VP9_DCT_DCT, false, 38);
    kometa_video::vp9_inv_txfm_add(p_full[..], 0, 16, coeff[..], kometa_video::VP9_TX_16X16, kometa_video::VP9_DCT_DCT, false, 256);
    check_planes_equal(p_fast[..], p_mid[..]);
    check_planes_equal(p_mid[..], p_mid2[..]);
    check_planes_equal(p_mid2[..], p_full[..]);

    // 32x32 DC / eob=34 / eob=135 / eob=1024 equivalence
    fill_u8(p_fast[..], 80);
    fill_u8(p_mid[..], 80);
    fill_u8(p_mid2[..], 80);
    fill_u8(p_full[..], 80);
    coeff[0] = 640;
    kometa_video::vp9_inv_txfm_add(p_fast[..], 0, 32, coeff[..], kometa_video::VP9_TX_32X32, kometa_video::VP9_DCT_DCT, false, 1);
    kometa_video::vp9_inv_txfm_add(p_mid[..], 0, 32, coeff[..], kometa_video::VP9_TX_32X32, kometa_video::VP9_DCT_DCT, false, 34);
    kometa_video::vp9_inv_txfm_add(p_mid2[..], 0, 32, coeff[..], kometa_video::VP9_TX_32X32, kometa_video::VP9_DCT_DCT, false, 135);
    kometa_video::vp9_inv_txfm_add(p_full[..], 0, 32, coeff[..], kometa_video::VP9_TX_32X32, kometa_video::VP9_DCT_DCT, false, 1024);
    check_planes_equal(p_fast[..], p_mid[..]);
    check_planes_equal(p_mid[..], p_mid2[..]);
    check_planes_equal(p_mid2[..], p_full[..]);

    // 32x32 high-frequency coeff test + clamping
    clear_i32(coeff[..]);
    fill_u8(p_full[..], 128);
    coeff[20 * 32 + 25] = 800;
    kometa_video::vp9_inv_txfm_add(p_full[..], 0, 32, coeff[..], kometa_video::VP9_TX_32X32, kometa_video::VP9_DCT_DCT, false, 1024);
    var changed: i32 = 0;
    for i in 1024 { if p_full[i] != 128 { changed = changed + 1; } }
    assert(changed > 200);
}

fn test_iadst_variants_and_clamping() {
    var coeff:       i32[256] = [0; 256];
    var p_adst_dct:  u8[256]  = [128; 256];
    var p_dct_adst:  u8[256]  = [128; 256];
    var p_adst_adst: u8[256]  = [128; 256];
    coeff[0] = 600;

    // For ADST, basis starts smaller near top/left and grows toward bottom/right (0 -> 3)
    kometa_video::vp9_inv_txfm_add(p_adst_dct[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_ADST_DCT, false, 1);
    kometa_video::vp9_inv_txfm_add(p_dct_adst[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_ADST, false, 1);
    kometa_video::vp9_inv_txfm_add(p_adst_adst[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_ADST_ADST, false, 1);
    assert(p_adst_dct[3 * 4] > p_adst_dct[0]);
    assert(p_dct_adst[3] > p_dct_adst[0]);
    assert(p_adst_adst[3 * 4 + 3] > p_adst_adst[0]);
    // ADST_DCT transposed equals DCT_ADST
    for r in 4 {
        for c in 4 {
            assert(p_adst_dct[r * 4 + c] == p_dct_adst[c * 4 + r]);
        }
    }

    // 8x8 and 16x16 ADST symmetry check
    fill_u8(p_adst_dct[..], 128);
    fill_u8(p_dct_adst[..], 128);
    kometa_video::vp9_inv_txfm_add(p_adst_dct[..], 0, 8, coeff[..], kometa_video::VP9_TX_8X8, kometa_video::VP9_ADST_DCT, false, 1);
    kometa_video::vp9_inv_txfm_add(p_dct_adst[..], 0, 8, coeff[..], kometa_video::VP9_TX_8X8, kometa_video::VP9_DCT_ADST, false, 1);
    for r in 8 {
        for c in 8 { assert(p_adst_dct[r * 8 + c] == p_dct_adst[c * 8 + r]); }
    }

    fill_u8(p_adst_dct[..], 128);
    fill_u8(p_dct_adst[..], 128);
    kometa_video::vp9_inv_txfm_add(p_adst_dct[..], 0, 16, coeff[..], kometa_video::VP9_TX_16X16, kometa_video::VP9_ADST_DCT, false, 1);
    kometa_video::vp9_inv_txfm_add(p_dct_adst[..], 0, 16, coeff[..], kometa_video::VP9_TX_16X16, kometa_video::VP9_DCT_ADST, false, 1);
    for r in 16 {
        for c in 16 { assert(p_adst_dct[r * 16 + c] == p_dct_adst[c * 16 + r]); }
    }

    // Clamping bounds
    var p_clamp: u8[16] = [5; 16];
    coeff[0] = -4000;
    kometa_video::vp9_inv_txfm_add(p_clamp[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, false, 1);
    for i in 16 { assert(p_clamp[i] == 0); }

    fill_u8(p_clamp[..], 250);
    coeff[0] = 4000;
    kometa_video::vp9_inv_txfm_add(p_clamp[..], 0, 4, coeff[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, false, 1);
    for i in 16 { assert(p_clamp[i] == 255); }
}

fn main() {
    test_iwht_lossless();
    test_idct_dc_and_eob_equivalence();
    test_iadst_variants_and_clamping();
    print("codec vp9 transform tests ok\n");
}
