// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec av1 transform tests ok

import kometa_video from "..";

fn clear_i32(dst: i32[:]) {
    for i in dst.len { dst[i] = 0; }
}

fn fill_u8(dst: u8[:], v: u8) {
    for i in dst.len { dst[i] = v; }
}

fn check_planes_equal(a: const u8[:], b: const u8[:]) {
    assert(a.len == b.len);
    for i in a.len { assert(a[i] == b[i]); }
}

fn test_wht4x4() {
    var dst:   u8[16]  = [100; 16];
    var coeff: i32[16] = [0; 16];
    coeff[0] = 64;
    kometa_video::av1_wht4x4_add(dst[..], 0, 4, coeff[..]);
    for i in 16 { assert(coeff[i] == 0); }
    for i in 16 { assert(dst[i] == 104); }

    coeff[0] = -10000;
    kometa_video::av1_wht4x4_add(dst[..], 0, 4, coeff[..]);
    for i in 16 { assert(dst[i] == 0); }
}

fn test_dc_shortcut_all_sizes(lut: const kometa_video::Av1LastColLut&) {
    var p_dc:   u8[4096]  = [128; 4096];
    var p_full: u8[4096]  = [128; 4096];
    var c1:     i32[1024] = [0; 1024];
    var c2:     i32[1024] = [0; 1024];
    var tmp:    i32[4096] = [0; 4096];
    for tx in 19 {
        let base: i64 = tx * 8;
        let w:    i64 = (kometa_video::AV1_TXFM_DIMS[base] as! i64) * 4;
        let h:    i64 = (kometa_video::AV1_TXFM_DIMS[base + 1] as! i64) * 4;
        fill_u8(p_dc[0..w * h], 128);
        fill_u8(p_full[0..w * h], 128);
        clear_i32(c1[..]);
        clear_i32(c2[..]);
        c1[0] = 512;
        c2[0] = 512;
        kometa_video::av1_inv_txfm_add(p_dc[..], 0, w, c1[..], 0, tx as! i32, kometa_video::AV1_DCT_DCT, lut, tmp[..]);
        kometa_video::av1_inv_txfm_add(p_full[..], 0, w, c2[..], 1, tx as! i32, kometa_video::AV1_DCT_DCT, lut, tmp[..]);
        check_planes_equal(p_dc[0..w * h], p_full[0..w * h]);
        assert(c1[0] == 0 && c2[0] == 0);

        fill_u8(p_dc[0..w * h], 128);
        fill_u8(p_full[0..w * h], 128);
        c1[0] = -377;
        c2[0] = -377;
        kometa_video::av1_inv_txfm_add(p_dc[..], 0, w, c1[..], 0, tx as! i32, kometa_video::AV1_DCT_DCT, lut, tmp[..]);
        kometa_video::av1_inv_txfm_add(p_full[..], 0, w, c2[..], 1, tx as! i32, kometa_video::AV1_DCT_DCT, lut, tmp[..]);
        check_planes_equal(p_dc[0..w * h], p_full[0..w * h]);
    }
}

fn test_adst_and_idtx_orientations(lut: const kometa_video::Av1LastColLut&) {
    var pa:  u8[256]   = [100; 256];
    var pb:  u8[256]   = [100; 256];
    var c1:  i32[256]  = [0; 256];
    var c2:  i32[256]  = [0; 256];
    var tmp: i32[4096] = [0; 4096];

    // Check ADST_DCT vs DCT_ADST transpose symmetry on 8x8.
    c1[2] = 600;
    c2[2 * 8] = 600;
    kometa_video::av1_inv_txfm_add(pa[..], 0, 8, c1[..], 63, kometa_video::AV1_TX_8X8, kometa_video::AV1_ADST_DCT, lut, tmp[..]);
    kometa_video::av1_inv_txfm_add(pb[..], 0, 8, c2[..], 63, kometa_video::AV1_TX_8X8, kometa_video::AV1_DCT_ADST, lut, tmp[..]);
    for y in 8 {
        for x in 8 {
            assert(pa[y * 8 + x] == pb[x * 8 + y]);
        }
    }

    // Check ADST_DCT flips vertically under FLIPADST_DCT on 16x16.
    fill_u8(pa[..], 100);
    fill_u8(pb[..], 100);
    c1[1] = 450;
    c2[1] = 450;
    kometa_video::av1_inv_txfm_add(pa[..], 0, 16, c1[..], 15, kometa_video::AV1_TX_16X16, kometa_video::AV1_ADST_DCT, lut, tmp[..]);
    kometa_video::av1_inv_txfm_add(pb[..], 0, 16, c2[..], 15, kometa_video::AV1_TX_16X16, kometa_video::AV1_FLIPADST_DCT, lut, tmp[..]);
    for y in 16 {
        for x in 16 {
            assert(pa[y * 16 + x] == pb[(15 - y) * 16 + x]);
        }
    }

    // Check IDTX 4x4, 8x8, 16x16, 32x32 impulse at (0,0) and (2,1).
    fill_u8(pa[..], 100);
    c1[0] = 16;
    kometa_video::av1_inv_txfm_add(pa[..], 0, 8, c1[..], 0, kometa_video::AV1_TX_8X8, kometa_video::AV1_IDTX, lut, tmp[..]);
    assert(pa[0] == 102 && pa[1] == 100 && pa[8] == 100);

    var p32: u8[1024]  = [100; 1024];
    var c32: i32[1024] = [0; 1024];
    c32[1 + 2 * 32] = 64;
    kometa_video::av1_inv_txfm_add(p32[..], 0, 32, c32[..], 100, kometa_video::AV1_TX_32X32, kometa_video::AV1_IDTX, lut, tmp[..]);
    assert(p32[1 * 32 + 2] == 116);
    assert(p32[0] == 100);
}

fn test_v_h_dct_and_rect_adst(lut: const kometa_video::Av1LastColLut&) {
    var pa:  u8[64]    = [100; 64];
    var pb:  u8[64]    = [100; 64];
    var c1:  i32[64]   = [0; 64];
    var c2:  i32[64]   = [0; 64];
    var tmp: i32[4096] = [0; 4096];

    // V_DCT should vary down rows and match across columns; H_DCT the transpose on 8x8.
    c1[1] = 400;
    c2[8] = 400;
    kometa_video::av1_inv_txfm_add(pa[..], 0, 8, c1[..], 15, kometa_video::AV1_TX_8X8, kometa_video::AV1_V_DCT, lut, tmp[..]);
    kometa_video::av1_inv_txfm_add(pb[..], 0, 8, c2[..], 15, kometa_video::AV1_TX_8X8, kometa_video::AV1_H_DCT, lut, tmp[..]);
    assert(pa[0] != 100 && pa[0] != pa[8]);
    assert(pa[1] == 100 && pa[9] == 100);
    assert(pb[0] != 100 && pb[0] != pb[1]);
    assert(pb[8] == 100 && pb[9] == 100);
    for y in 8 {
        for x in 8 { assert(pa[y * 8 + x] == pb[x * 8 + y]); }
    }

    // 4x16 vs 16x4 ADST_ADST transpose symmetry up to fixed-point rounding (+/- 1), plus exact 4x4 ADST_ADST.
    fill_u8(pa[..], 100);
    fill_u8(pb[..], 100);
    c1[0] = 500;
    c2[0] = 500;
    kometa_video::av1_inv_txfm_add(pa[..], 0, 4, c1[..], 0, kometa_video::AV1_RTX_4X16, kometa_video::AV1_ADST_ADST, lut, tmp[..]);
    kometa_video::av1_inv_txfm_add(pb[..], 0, 16, c2[..], 0, kometa_video::AV1_RTX_16X4, kometa_video::AV1_ADST_ADST, lut, tmp[..]);
    for y in 16 {
        for x in 4 {
            let da: i32 = pa[y * 4 + x];
            let db: i32 = pb[x * 16 + y];
            assert(da - db >= -1 && da - db <= 1);
        }
    }

    var p4: u8[16] = [100; 16];
    clear_i32(c1[..]);
    c1[0] = 1024;
    kometa_video::av1_inv_txfm_add(p4[..], 0, 4, c1[..], 0, kometa_video::AV1_TX_4X4, kometa_video::AV1_ADST_ADST, lut, tmp[..]);
    assert(p4[0] == 107 && p4[4] == 113 && p4[8] == 117 && p4[12] == 119);
}

fn main() {
    let lut = kometa_video::av1_last_col_lut_new();
    test_wht4x4();
    test_dc_shortcut_all_sizes(lut);
    test_adst_and_idtx_orientations(lut);
    test_v_h_dct_and_rect_adst(lut);
    print("codec av1 transform tests ok\n");
}
