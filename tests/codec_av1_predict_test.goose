// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec av1 predict tests ok

import kometa_video from "..";

fn test_intra_modes() {
    var img:    u8[64 * 64] = [100; 64 * 64];
    var edge:   u8[260]     = [0; 260];
    var top_sb: u8[64]      = [0; 64];
    let stride:  i64 = 64;
    let dst_off: i64 = 8 * stride + 8;

    // No top/left -> DC_128
    let m0, a0 = kometa_video::av1_prepare_intra_edges(
        img[..], dst_off, stride, false, top_sb[..], 0, 2, 2, 16, 16, 2, 2, false, false, false, false, true, kometa_video::AV1_DC_PRED, 0, edge[..],
    );
    assert(m0 == kometa_video::AV1_IMPL_DC_128 && a0 == 0);
    kometa_video::av1_intra_pred(img[..], dst_off, stride, edge[..], 8, 8, 8, 8, m0, a0, false, true);
    assert(img[dst_off] == 128 && img[dst_off + 7 * stride + 7] == 128);

    // Top=60, Left=140, TL=100 -> DC=100, Paeth chooses closest
    for i in 16 { img[dst_off - stride + i] = 60; }
    for i in 16 { img[dst_off + i * stride - 1] = 140; }
    img[dst_off - stride - 1] = 100;
    let m1, a1 = kometa_video::av1_prepare_intra_edges(
        img[..], dst_off, stride, false, top_sb[..], 0, 2, 2, 16, 16, 2, 2, true, true, true, true, true, kometa_video::AV1_DC_PRED, 0, edge[..],
    );
    kometa_video::av1_intra_pred(img[..], dst_off, stride, edge[..], 8, 8, 8, 8, m1, a1, false, true);
    assert(img[dst_off] == 100);

    // Smooth, directional Z1/Z2/Z3, filter_intra
    let mz1, az1 = kometa_video::av1_prepare_intra_edges(
        img[..], dst_off, stride, false, top_sb[..], 0, 2, 2, 16, 16, 2, 2, true, true, true, false, true, kometa_video::AV1_DIAG_DOWN_LEFT_PRED, 0, edge[..],
    );
    assert(mz1 == kometa_video::AV1_IMPL_Z1 && az1 == 45);
    kometa_video::av1_intra_pred(img[..], dst_off, stride, edge[..], 8, 8, 8, 8, mz1, az1, false, true);
    assert(img[dst_off] == 60);

    let mz2, az2 = kometa_video::av1_prepare_intra_edges(
        img[..], dst_off, stride, false, top_sb[..], 0, 2, 2, 16, 16, 2, 2, true, true, false, false, true, kometa_video::AV1_DIAG_DOWN_RIGHT_PRED, 0, edge[..],
    );
    assert(mz2 == kometa_video::AV1_IMPL_Z2 && az2 == 135);
    kometa_video::av1_intra_pred(img[..], dst_off, stride, edge[..], 8, 8, 8, 8, mz2, az2, false, true);
    assert(img[dst_off + 2 * stride] == 140 && img[dst_off + 2] == 60);

    let mz3, az3 = kometa_video::av1_prepare_intra_edges(
        img[..], dst_off, stride, false, top_sb[..], 0, 2, 2, 16, 16, 2, 2, true, true, false, true, true, kometa_video::AV1_HOR_UP_PRED, 0, edge[..],
    );
    assert(mz3 == kometa_video::AV1_IMPL_Z3 && az3 == 203);
    kometa_video::av1_intra_pred(img[..], dst_off, stride, edge[..], 8, 8, 8, 8, mz3, az3, false, true);
    assert(img[dst_off] == 143 && img[dst_off + 2 * stride] == 140);

    kometa_video::av1_intra_pred(img[..], dst_off, stride, edge[..], 8, 8, 8, 8, kometa_video::AV1_IMPL_FILTER, 0, false, false);
    assert(img[dst_off] == 105);
}

fn test_cfl_and_palette() {
    var luma: u8[16 * 16] = [100; 16 * 16];
    for x in 16 { luma[x] = 120; }
    var ac: i16[8 * 8] = [0; 8 * 8];
    kometa_video::av1_cfl_ac(ac[..], luma[..], 0, 16, 0, 0, 8, 8, true, true);
    assert(ac[0] > 0 && ac[8] < 0);

    var chroma: u8[64]  = [0; 64];
    var edge:   u8[260] = [128; 260];
    kometa_video::av1_cfl_pred(chroma[..], 0, 8, edge[..], 8, 8, kometa_video::AV1_IMPL_DC_128, ac[..], 8);
    assert(chroma[0] > 128 && chroma[8] < 128);

    var pal_dst: u8[16] = [0; 16];
    const PAL: u8[4] = [10, 50, 90, 200];
    var idx: u8[8] = [0x10, 0x32, 0x01, 0x23, 0x10, 0x32, 0x01, 0x23];
    kometa_video::av1_pal_pred(pal_dst[..], 0, 4, PAL[..], idx[..], 4, 4);
    assert(pal_dst[0] == 10 && pal_dst[1] == 50 && pal_dst[2] == 90 && pal_dst[3] == 200);
}

fn test_inter_mc_and_masks() {
    var ref_img: u8[32 * 32] = [0; 32 * 32];
    for y in 32 {
        for x in 32 { ref_img[y * 32 + x] = ((y * 5 + x * 3) & 0xff) as! u8; }
    }
    var dst: u8[8 * 8]  = [0; 8 * 8];
    var mid: i16[17280] = [0; 17280];
    var t1:  i16[64]    = [0; 64];
    var t2:  i16[64]    = [0; 64];

    // Full-pel copy
    kometa_video::av1_mc_put(dst[..], 0, 8, ref_img[..], 8 * 32 + 8, 32, 8, 8, 0, 0, 0, 0, mid[..]);
    assert(dst[0] == ref_img[8 * 32 + 8]);

    // Compound avg = identical pixel when prep(mx=0,my=0) on both
    kometa_video::av1_mc_prep(t1[..], ref_img[..], 8 * 32 + 8, 32, 8, 8, 0, 0, 0, 0, mid[..]);
    kometa_video::av1_mc_prep(t2[..], ref_img[..], 8 * 32 + 8, 32, 8, 8, 0, 0, 0, 0, mid[..]);
    kometa_video::av1_comp_avg(dst[..], 0, 8, t1[..], t2[..], 8, 8);
    assert(dst[0] == ref_img[8 * 32 + 8] && dst[63] == ref_img[15 * 32 + 15]);

    // Subpel H+V regular vs bilinear
    kometa_video::av1_mc_put(dst[..], 0, 8, ref_img[..], 8 * 32 + 8, 32, 8, 8, 8, 8, 0, 0, mid[..]);
    assert(dst[0] > 0);
    kometa_video::av1_mc_scaled(dst[..], t1[..], 0, 8, ref_img[..], 8 * 32 + 8, 32, 8, 8, 512, 512, 1024, 1024, 0, 0, mid[..], false);
    assert(dst[0] > 0);

    // Identity warp matches original pixels
    const ID_ABCD: i32[4] = [0, 0, 0, 0];
    var dst_warp: u8[64] = [0; 64];
    kometa_video::av1_warp_8x8(dst_warp[..], t1[..], 0, 8, 0, 8, ref_img[..], 8 * 32 + 8, 32, ID_ABCD, 0, 0, false);
    assert(dst_warp[0] == ref_img[8 * 32 + 8] && dst_warp[63] == ref_img[15 * 32 + 15]);

    // Wedge master & II mask & superres constant field
    var wm = kometa_video::Av1WedgeMaster { data: [] };
    kometa_video::av1_wedge_master_init(wm);
    var wmask: u8[1024] = [0; 1024];
    kometa_video::av1_wedge_fill_mask(wm, kometa_video::AV1_BS_8x8, 2, 0, false, false, false, wmask[..]);
    for i in 64 { assert(wmask[i] <= 64); }
    kometa_video::av1_ii_fill_mask(kometa_video::AV1_II_SMOOTH_PRED, 8, 8, wmask[..]);
    assert(wmask[0] == 60 && wmask[63] == 1);

    var sr_in:  u8[32] = [77; 32];
    var sr_out: u8[64] = [0; 64];
    kometa_video::av1_superres_resize(sr_out[..], 0, 32, sr_in[..], 0, 16, 32, 2, 16, 8192, 0);
    assert(sr_out[0] == 77 && sr_out[31] == 77);
}

fn main() {
    test_intra_modes();
    test_cfl_and_palette();
    test_inter_mc_and_masks();
    print("codec av1 predict tests ok\n");
}
