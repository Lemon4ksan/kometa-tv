// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec av1 mv filter tests ok

import kometa_video from "..";

fn test_lf_and_superres() {
    var lut = kometa_video::Av1FilterLUT {};
    kometa_video::av1_lf_calc_eih(lut, 0);
    assert(lut.i[10] == 10 && lut.e[10] == 34);
    kometa_video::av1_lf_calc_eih(lut, 5);
    assert(lut.i[60] == 4);

    let step, x0 = kometa_video::av1_superres_params(64, 96);
    assert(step > 0 && x0 >= 0);

    var src: u8[64 * 8] = [40; 64 * 8];
    var dst: u8[96 * 8] = [0; 96 * 8];
    kometa_video::av1_superres_frame_plane(dst[..], 96, src[..], 64, 96, 64, 8);
    assert(dst[0] == 40 && dst[95] == 40 && dst[7 * 96 + 48] == 40);
}

fn test_cdef_and_lf_frame() {
    var hdr = kometa_video::Av1FrameHeader {};
    hdr.lf.level_y[0] = 20;
    hdr.lf.level_y[1] = 20;
    hdr.lf.mode_ref_delta_enabled = false;
    var lut = kometa_video::Av1FilterLUT {};
    kometa_video::av1_lf_calc_eih(lut, 0);

    var y: u8[128 * 128] = [0; 128 * 128];
    var u: u8[64 * 64]   = [128; 64 * 64];
    var v: u8[64 * 64]   = [128; 64 * 64];
    for row in 0..16 {
        for col in 0..8 {
            y[row * 128 + col] = 100;
            y[row * 128 + 8 + col] = 108;
        }
    }
    var masks: kometa_video::Av1Filter[1] = [kometa_video::Av1Filter {}];
    var lvl:   u8[32 * 32 * 4]            = [20; 32 * 32 * 4];
    var a:     u8[32]                     = [0; 32];
    var l:     u8[32]                     = [0; 32];
    kometa_video::av1_mask_edges_inter(masks[0], 0, 0, 4, 4, false, kometa_video::AV1_TX_8X8, 0, 0, a[..], l[..]);
    kometa_video::av1_loopfilter_frame(y[..], u[..], v[..], 128, 64, 32, 32, 1, 1, false, hdr, lut, masks[..], lvl[..], 32, 1, 1);
    assert(y[7] > 100 && y[8] < 108);

    // Directional CDEF check on sharp diagonal edge
    var pre_y: u8[128 * 128] = [0; 128 * 128];
    for r in 0..8 {
        for c in 0..8 {
            let val: u8 = if r + c < 7 { 40 } else { 200 };
            pre_y[r * 128 + c] = val;
            y[r * 128 + c] = val;
        }
    }
    var variance: i32 = 0;
    let dir = kometa_video::av1_cdef_find_dir(pre_y[..], 0, 128, variance);
    assert(dir >= 0 && dir < 8 && variance > 0);
    hdr.cdef.damping = 4;
    hdr.cdef.y_strength[0] = 12;
    masks[0].cdef_idx[0] = 0;
    masks[0].noskip_mask[0] = 1;
    kometa_video::av1_cdef_frame(y[..], u[..], v[..], pre_y[..], u[..], v[..], 128, 64, 128, 128, 32, 32, 1, 1, false, hdr, masks[..], 1);
}

fn test_lr_and_masks() {
    var hdr = kometa_video::Av1FrameHeader {};
    hdr.lf.level_y[0] = 16;
    hdr.lf.level_y[1] = 16;
    var vals:     u8[512] = [0; 512];
    var lf_delta: i32[4]  = [0; 4];
    kometa_video::av1_calc_lf_values(vals[..], hdr, lf_delta);
    assert(vals[0] == 16 && vals[1] == 16);

    var mask = kometa_video::Av1Filter {};
    var y4_a: u8[32] = [0; 32];
    var y4_l: u8[32] = [0; 32];
    kometa_video::av1_mask_edges_intra(mask, 0, 0, 4, 4, kometa_video::AV1_TX_8X8, y4_a[..], y4_l[..]);

    var sc = kometa_video::Av1LrScratch {};
    kometa_video::av1_lr_scratch_init(sc);
    kometa_video::av1_lr_scratch_init(sc);
    var dst: u8[64 * 64]                     = [100; 64 * 64];
    var pre: u8[64 * 64]                     = [100; 64 * 64];
    var plf: u8[64 * 64]                     = [100; 64 * 64];
    var lrm: kometa_video::Av1Restoration[1] = [kometa_video::Av1Restoration {}];
    lrm[0].lr[0].rest_type = 2; // Wiener on flat 100 image -> stays 100
    lrm[0].lr[0].filter_h[0] = 0; lrm[0].lr[0].filter_h[1] = 0; lrm[0].lr[0].filter_h[2] = 0;
    lrm[0].lr[0].filter_v[0] = 0; lrm[0].lr[0].filter_v[1] = 0; lrm[0].lr[0].filter_v[2] = 0;
    hdr.lr.rest_type[0] = 2;
    hdr.lr.unit_size[0] = 6;
    kometa_video::av1_lr_frame(sc, dst[..], pre[..], plf[..], 64, 64, 64, 0, 0, 0, false, hdr, 1, 1, lrm[..]);
    assert(dst[0] == 100 && dst[63 * 64 + 63] == 100);
    // SGR on flat 100 image -> stays 100
    lrm[0].lr[0].rest_type = 3;
    lrm[0].lr[0].sgr_weights[0] = 16;
    lrm[0].lr[0].sgr_weights[1] = 16;
    kometa_video::av1_lr_frame(sc, dst[..], pre[..], plf[..], 64, 64, 64, 0, 0, 0, false, hdr, 1, 1, lrm[..]);
    assert(dst[32 * 64 + 32] == 100);
}

fn test_mv_basics() {
    var hdr = kometa_video::Av1FrameHeader {};
    hdr.width[0] = 64;
    hdr.width[1] = 64;
    hdr.height = 64;
    var gmv = kometa_video::Av1WarpedParams {};
    gmv.wm_type = kometa_video::AV1_WM_TRANSLATION;
    gmv.matrix[0] = 8 << 16;
    gmv.matrix[1] = 16 << 16;
    let mv0 = kometa_video::av1_get_gmv_2d(gmv, 0, 0, 4, 4, hdr);
    assert(mv0.x == 64 && mv0.y == 128);

    gmv.wm_type = kometa_video::AV1_WM_ROT_ZOOM;
    gmv.matrix[2] = 65536;
    gmv.matrix[5] = 65536;
    gmv.matrix[3] = 256;
    let err_shear = kometa_video::av1_get_shear_params(gmv);
    assert(!err_shear);

    var in_x:  i32[4] = [0, 64, 0, 64];
    var in_y:  i32[4] = [0, 0, 64, 64];
    var out_x: i32[4] = [8, 72, 8, 72];
    var out_y: i32[4] = [4, 4, 68, 68];
    var affine = kometa_video::Av1WarpedParams {};
    let mv_aff = kometa_video::Av1Mv { x: 8, y: 4 };
    let err_aff = kometa_video::av1_find_affine_int(in_x[..], in_y[..], out_x[..], out_y[..], 4, 4, 4, mv_aff, affine, 0, 0);
    assert(!err_aff && !kometa_video::av1_get_shear_params(affine));

    var seq = kometa_video::Av1SequenceHeader {};
    seq.sb128 = false;
    var refs:        kometa_video::Av1RefMeta[8] = [kometa_video::Av1RefMeta {}; 8];
    var ref_has_tmv: bool[8]                     = [false; 8];
    var rf = kometa_video::Av1RefMvFrame {};
    kometa_video::av1_refmvs_init_frame(rf, seq, hdr, refs[..], ref_has_tmv, 0);
    var rt = kometa_video::Av1RefMvTile {};
    kometa_video::av1_refmvs_tile_sbrow_init(rf, rt, 0, 16, 0, 16, 0);
    let blk = kometa_video::Av1RefMvBlock {
        mv0:  kometa_video::Av1Mv { x: 16, y: -8 },
        mv1:  kometa_video::Av1Mv { x: 0, y: 0 },
        ref0: 1,
        ref1: -1,
        bs:   kometa_video::AV1_BS_16x16 as! u8,
        mf:   0,
    };
    kometa_video::av1_refmvs_splat_mv(rf, rt, blk, 0, 0, 4, 4);
    var cand: kometa_video::Av1RefMvCand[8] = [kometa_video::Av1RefMvCand {}; 8];
    var cnt:  i32                           = 0;
    var ctx:  i32                           = 0;
    kometa_video::av1_refmvs_find(rf, rt, hdr, cand[..], cnt, ctx, 1, -1, kometa_video::AV1_BS_16x16, false, 0, 4);
    assert(cnt > 0 && cand[0].mv0.x == 16 && cand[0].mv0.y == -8);
    kometa_video::av1_refmvs_save_tmvs(rf, rt, 0, 8, 0, 8);
    kometa_video::av1_refmvs_load_tmvs(rf, 0, 8, 0, 8);
}

fn test_lf_subblock_bounds_clip() {
    var lut = kometa_video::Av1FilterLUT {};
    kometa_video::av1_lf_calc_eih(lut, 0);

    var y:     u8[128 * 128]              = [100; 128 * 128];
    var lvl:   u8[32 * 32 * 4]            = [20; 32 * 32 * 4];
    var masks: kometa_video::Av1Filter[1] = [kometa_video::Av1Filter {}];
    for row in 64..72 {
        for col in 8..16 { y[row * 128 + col] = 108; }
    }
    kometa_video::av1_or_fy(masks[0], 0, 2, 0, 16);
    kometa_video::av1_or_fy(masks[0], 0, 2, 0, 17);
    kometa_video::av1_lf_filter_sb_cols_y(y[..], 128, lvl[..], 32, masks[0], lut, 0, 0, 32, 17);
    assert(y[64 * 128 + 7] > 100 && y[64 * 128 + 8] < 108);
    assert(y[68 * 128 + 7] == 100 && y[68 * 128 + 8] == 108);

    for row in 4..8 {
        for col in 64..72 { y[row * 128 + col] = 108; }
    }
    kometa_video::av1_or_fy(masks[0], 1, 1, 0, 16);
    kometa_video::av1_or_fy(masks[0], 1, 1, 0, 17);
    kometa_video::av1_lf_filter_sb_rows_y(y[..], 128, lvl[..], 32, masks[0], lut, 0, 0, 17, 32);
    assert(y[3 * 128 + 64] > 100 && y[4 * 128 + 64] < 108);
    assert(y[3 * 128 + 68] == 100 && y[4 * 128 + 68] == 108);
}

fn main() {
    test_lf_and_superres();
    test_cdef_and_lf_frame();
    test_lf_subblock_bounds_clip();
    test_lr_and_masks();
    test_mv_basics();
    print("codec av1 mv filter tests ok\n");
}
