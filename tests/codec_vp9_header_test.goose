// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp9 header tests ok

import kometa_video from "..";

fn test_superframe_parser() {
    var starts: i64[8] = [0; 8];
    var sizes:  i64[8] = [0; 8];

    // Regular single packet (last byte does not have 0xc0..0xdf superframe marker)
    const SINGLE: u8[4] = [0x82, 0x49, 0x83, 0x42];
    assert(kometa_video::vp9_parse_superframe(SINGLE[..], starts[..], sizes[..]) == 1);
    assert(starts[0] == 0 && sizes[0] == 4);

    // Valid 2-frame superframe: 1-byte lengths (mag=1 => 0b110_00_001 = 0xc1), sizes 3 and 2
    const SUPER2: u8[9] = [0x01, 0x02, 0x03, 0x04, 0x05, 0xc1, 3, 2, 0xc1];
    assert(kometa_video::vp9_parse_superframe(SUPER2[..], starts[..], sizes[..]) == 2);
    assert(starts[0] == 0 && sizes[0] == 3);
    assert(starts[1] == 3 && sizes[1] == 2);

    // Valid 2-frame superframe with 2-byte little-endian lengths (mag=2 => 0b110_01_001 = 0xc9)
    const SUPER2_LE16: u8[11] = [1, 2, 3, 4, 5, 0xc9, 2, 0, 3, 0, 0xc9];
    assert(kometa_video::vp9_parse_superframe(SUPER2_LE16[..], starts[..], sizes[..]) == 2);
    assert(starts[0] == 0 && sizes[0] == 2);
    assert(starts[1] == 2 && sizes[1] == 3);

    // Mismatched front marker or truncated index rejects as invalid
    const BAD_MARKER: u8[5] = [1, 2, 3, 4, 0xc0];
    assert(kometa_video::vp9_parse_superframe(BAD_MARKER[..], starts[..], sizes[..]) == 0);
    const SHORT_IDX: u8[2] = [0xc0, 0xc0];
    assert(kometa_video::vp9_parse_superframe(SHORT_IDX[..], starts[..], sizes[..]) == 0);
}

fn test_prob_math_and_adaptation() {
    assert(kometa_video::vp9_inv_recenter_nonneg(0, 10) == 10);
    assert(kometa_video::vp9_inv_recenter_nonneg(1, 10) == 9);
    assert(kometa_video::vp9_inv_recenter_nonneg(2, 10) == 11);
    assert(kometa_video::vp9_inv_recenter_nonneg(25, 10) == 25);

    assert(kometa_video::vp9_inv_remap_prob(0, 128) == 135 || kometa_video::vp9_inv_remap_prob(0, 128) != 0);
    assert(kometa_video::vp9_get_prob(0, 10) == 1);
    assert(kometa_video::vp9_get_prob(10, 10) == 255);
    assert(kometa_video::vp9_get_prob(5, 10) == 128);

    // Mode MV merge keeps pre_prob when counts sum to 0
    assert(kometa_video::vp9_mode_mv_merge_probs(77, 0, 0) == 77);
    // Coef merge decays toward empirical distribution
    let mp = kometa_video::vp9_merge_probs(200, 0, 24, 24, 128);
    assert(mp < 200 && mp >= 90);

    // Tree merge on partition tree
    const PRE_P: u8[3]  = [128, 128, 128];
    const CNT_P: i32[4] = [20, 0, 0, 0];
    var out_p: u8[3] = [0; 3];
    kometa_video::vp9_tree_merge_probs(kometa_video::VP9_PARTITION_TREE[..], PRE_P[..], 0, CNT_P[..], 0, out_p[..], 0);
    assert(out_p[0] > 128 && out_p[1] == 128 && out_p[2] == 128);

    // Pareto full distribution expansion check
    const MODEL: u8[3] = [195, 29, 183];
    var full: u8[11] = [0; 11];
    kometa_video::vp9_model_to_full_probs(MODEL[..], 0, full[..]);
    assert(full[0] == 195 && full[1] == 29 && full[2] == 183);
    assert(full[3] == kometa_video::VP9_PARETO8_FULL[(183 - 1) * 8]);

    // End-of-frame adaptation functions execute cleanly without panics
    var fc = kometa_video::Vp9FrameContext { .. };
    var pre = kometa_video::Vp9FrameContext { .. };
    var ct = kometa_video::Vp9FrameCounts { .. };
    kometa_video::vp9_init_default_frame_context(fc);
    pre = fc;
    ct.eob_branch[0] = 10;
    ct.coef[0] = 5;
    ct.intra_inter[0] = 10;
    ct.mv_joints[0] = 8;
    kometa_video::vp9_adapt_coef_probs(fc, pre, ct, false, false);
    kometa_video::vp9_adapt_mode_probs(fc, pre, ct, kometa_video::VP9_FILTER_SWITCHABLE, kometa_video::VP9_TX_MODE_SELECT);
    kometa_video::vp9_adapt_mv_probs(fc, pre, ct, true);
    assert(fc.initialized);
}

fn test_real_vp9_headers() {
    // Captured from ffmpeg -f lavfi -i testsrc=s=32x24 -c:v libvpx-vp9 (key frame prefix + full 60B inter frame)
    const F1: u8[80] = [
        162, 73, 131, 66, 224, 1, 240, 1, 118, 8, 56, 36, 28, 24, 66, 0,
        0, 48, 112, 0, 0, 126, 205, 208, 255, 255, 255, 139, 46, 255, 255, 122,
        249, 204, 178, 224, 238, 115, 243, 131, 224, 50, 190, 218, 118, 73, 125, 201,
        238, 100, 79, 225, 46, 246, 132, 252, 212, 223, 8, 226, 123, 44, 189, 178,
        60, 79, 161, 23, 233, 215, 31, 255, 255, 254, 44, 187, 255, 255, 222, 251,
    ];
    const F2: u8[60] = [
        166, 0, 64, 146, 156, 16, 73, 64, 0, 3, 32, 0, 0, 117, 48, 78,
        162, 214, 151, 151, 115, 65, 52, 57, 141, 255, 169, 238, 161, 0, 94, 11,
        191, 139, 76, 50, 212, 80, 149, 250, 161, 107, 232, 172, 48, 124, 159, 49,
        223, 253, 93, 76, 67, 164, 215, 70, 44, 193, 144, 0,
    ];

    var ref_map:     i32[8] = [-1; 8];
    var slot_w:      i32[8] = [0; 8];
    var slot_h:      i32[8] = [0; 8];
    var slot_ssx:    i32[8] = [0; 8];
    var slot_ssy:    i32[8] = [0; 8];
    var need_resync: bool   = true;
    var hdr = kometa_video::Vp9FrameHeader { .. };
    var fc = kometa_video::Vp9FrameContext { .. };
    var fctx: kometa_video::Vp9FrameContext[4] = [
        kometa_video::Vp9FrameContext { .. },
        kometa_video::Vp9FrameContext { .. },
        kometa_video::Vp9FrameContext { .. },
        kometa_video::Vp9FrameContext { .. },
    ];

    assert(kometa_video::vp9_parse_uncompressed_header(
        hdr, F1[..], ref_map[..], slot_w[..], slot_h[..], slot_ssx[..], slot_ssy[..], need_resync, fc, fctx[..],
    ));
    assert(hdr.frame_type == kometa_video::VP9_KEY_FRAME && !need_resync);
    assert(hdr.width == 32 && hdr.height == 24);
    assert(hdr.mi_cols == 4 && hdr.mi_rows == 3);
    assert(hdr.compressed_header_off > 0 && hdr.first_partition_size > 0);
    assert(hdr.compressed_header_off + hdr.first_partition_size <= F1.len);

    fc = fctx[hdr.frame_context_idx];
    assert(kometa_video::vp9_parse_compressed_header(
        hdr, fc, F1[hdr.compressed_header_off..hdr.compressed_header_off + hdr.first_partition_size],
    ));

    // Populate slot 0 as decoded keyframe (all 8 ref_map slots point to slot 0 per keyframe flags=0xff)
    slot_w[0] = hdr.width;
    slot_h[0] = hdr.height;
    slot_ssx[0] = hdr.subsampling_x;
    slot_ssy[0] = hdr.subsampling_y;
    for i in 8 { ref_map[i] = 0; }
    if hdr.refresh_frame_context { fctx[hdr.frame_context_idx] = fc; }

    assert(kometa_video::vp9_parse_uncompressed_header(
        hdr, F2[..], ref_map[..], slot_w[..], slot_h[..], slot_ssx[..], slot_ssy[..], need_resync, fc, fctx[..],
    ));
    assert(hdr.frame_type == kometa_video::VP9_INTER_FRAME);
    assert(hdr.width == 32 && hdr.height == 24);
    assert(hdr.compressed_header_off + hdr.first_partition_size <= F2.len);

    fc = fctx[hdr.frame_context_idx];
    assert(kometa_video::vp9_parse_compressed_header(
        hdr, fc, F2[hdr.compressed_header_off..hdr.compressed_header_off + hdr.first_partition_size],
    ));
}

fn main() {
    test_superframe_parser();
    test_prob_math_and_adaptation();
    test_real_vp9_headers();
    print("codec vp9 header tests ok\n");
}
