// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp9 mv/lf tests ok

import kometa_video from "..";

fn test_mv_class_and_counts() {
    let c0, o0 = kometa_video::vp9_get_mv_class(0);
    assert(c0 == 0 && o0 == 0);
    let c1, o1 = kometa_video::vp9_get_mv_class(15);
    assert(c1 == 0 && o1 == 15);
    let c2, o2 = kometa_video::vp9_get_mv_class(16);
    assert(c2 == 1 && o2 == 0);
    let c3, o3 = kometa_video::vp9_get_mv_class(8192);
    assert(c3 == 10 && o3 == 0);

    var counts = kometa_video::Vp9FrameCounts { .. };
    let mv = kometa_video::Vp9Mv { row: -5, col: 20 };
    kometa_video::vp9_inc_mv(mv, counts);
    assert(counts.mv_joints[3] == 1);
    assert(counts.mv_sign[1] == 1 && counts.mv_classes[0] == 1 && counts.mv_class0[0] == 1);
    assert(counts.mv_sign[2] == 1 && counts.mv_classes[12] == 1);

    var hp_mv = kometa_video::Vp9Mv { row: 15, col: -7 };
    kometa_video::vp9_lower_mv_precision(hp_mv, false);
    assert(hp_mv.row == 14 && hp_mv.col == -6);
    var big_mv = kometa_video::Vp9Mv { row: 65, col: 3 };
    kometa_video::vp9_lower_mv_precision(big_mv, true);
    assert(big_mv.row == 64 && big_mv.col == 2);
}

fn test_mv_candidates_and_mode_ctx() {
    var hdr = kometa_video::Vp9FrameHeader { mi_rows: 4, mi_cols: 4, use_prev_frame_mvs: true, .. };
    hdr.ref_frame_sign_bias[kometa_video::VP9_REF_GOLDEN] = 1;
    var pool: kometa_video::Vp9ModeInfo[16] = [kometa_video::Vp9ModeInfo { .. }; 16];
    var grid: i32[16]                       = [-1; 16];
    pool[1] = kometa_video::Vp9ModeInfo { sb_type: kometa_video::VP9_BS_16X16, mode: kometa_video::VP9_NEWMV, ref0: kometa_video::VP9_REF_LAST, mv0: kometa_video::Vp9Mv { row: 16, col: -24 }, .. };
    pool[2] = kometa_video::Vp9ModeInfo { sb_type: kometa_video::VP9_BS_16X16, mode: kometa_video::VP9_ZEROMV, ref0: kometa_video::VP9_REF_GOLDEN, mv0: kometa_video::Vp9Mv { row: 8, col: -12 }, .. };
    grid[1] = 1;
    grid[4] = 2;

    var ctx = kometa_video::Vp9MiContext { mi_rows: 4, mi_cols: 4, mi_stride: 4, tile_col_end: 4, tile_row_end: 4, .. };
    kometa_video::vp9_set_mi_row_col(ctx, grid[..], 1, 2, 1, 2);
    assert(ctx.above_idx == 1 && ctx.left_idx == 2);
    let mctx = kometa_video::vp9_get_mode_context(ctx, pool[..], grid[..], kometa_video::VP9_BS_16X16);
    assert(mctx == kometa_video::VP9_COUNTER_TO_CTX[kometa_video::VP9_MODE_2_COUNTER[kometa_video::VP9_NEWMV] + kometa_video::VP9_MODE_2_COUNTER[kometa_video::VP9_ZEROMV]]);

    var prev: kometa_video::Vp9MvRef[16] = [kometa_video::Vp9MvRef { .. }; 16];
    var list: kometa_video::Vp9Mv[2]     = [kometa_video::Vp9Mv { .. }, kometa_video::Vp9Mv { .. }];
    let n = kometa_video::vp9_find_mv_refs(hdr, ctx, pool[..], grid[..], prev[..], kometa_video::VP9_NEARMV, kometa_video::VP9_REF_LAST, kometa_video::VP9_BS_16X16, -1, list[..]);
    assert(n == 2);
    assert(list[0].row == 16 && list[0].col == -24);
    assert(list[1].row == -8 && list[1].col == 12);
}

fn test_loopfilter_masks_and_step_edge() {
    var hdr = kometa_video::Vp9FrameHeader { width: 16, height: 16, mi_rows: 2, mi_cols: 2, subsampling_x: 1, subsampling_y: 1, .. };
    hdr.lf.filter_level = 32;
    hdr.lf.sharpness_level = 2;
    hdr.lf.mode_ref_delta_enabled = false;

    var lfi = kometa_video::Vp9LfInfo { .. };
    kometa_video::vp9_lf_frame_init(lfi, hdr);
    assert(lfi.lim[32] == 9 - 2 && lfi.mblim[32] == 2 * 34 + 7 && lfi.hev_thr[32] == 2);

    var pool: kometa_video::Vp9ModeInfo[4] = [kometa_video::Vp9ModeInfo { .. }; 4];
    for i in 4 {
        pool[i] = kometa_video::Vp9ModeInfo { sb_type: kometa_video::VP9_BS_8X8, tx_size: kometa_video::VP9_TX_8X8, mode: kometa_video::VP9_DC_PRED, ref0: kometa_video::VP9_REF_INTRA, .. };
    }
    var grid: i32[4] = [0, 1, 2, 3];
    var lfm = kometa_video::Vp9LfMask { .. };
    kometa_video::vp9_setup_mask_sb(hdr, lfi, grid[..], 2, pool[..], 0, 0, lfm);
    kometa_video::vp9_adjust_mask(hdr, 0, 0, lfm);
    assert((lfm.left_y[kometa_video::VP9_TX_8X8] & 1) == 0);
    assert((lfm.left_y[kometa_video::VP9_TX_8X8] & 2) != 0);
    assert((lfm.above_y[kometa_video::VP9_TX_8X8] & (1 << 8)) != 0);

    var y_buf: u8[16 * 16] = [100; 16 * 16];
    var u_buf: u8[8 * 8]   = [128; 8 * 8];
    var v_buf: u8[8 * 8]   = [128; 8 * 8];
    for r in 16 { for c in 8..16 { y_buf[r * 16 + c] = 120; } }
    kometa_video::vp9_loop_filter_frame(hdr, lfi, grid[..], 2, pool[..], y_buf[..], 16, u_buf[..], v_buf[..], 8);
    assert(y_buf[7] > 100 && y_buf[8] < 120);
}

fn main() {
    test_mv_class_and_counts();
    test_mv_candidates_and_mode_ctx();
    test_loopfilter_masks_and_step_edge();
    print("codec vp9 mv/lf tests ok\n");
}
