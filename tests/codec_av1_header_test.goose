// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec av1 header tests ok

import kometa_video from "..";

fn test_seq_and_frame_headers() {
    // Packet 0 prefix from libaom-av1 32x32 clip: TD + SEQ_HDR (10 bytes payload)
    const PKT0_PREFIX: u8[14] = [0x12, 0x00, 0x0a, 0x0a, 0x00, 0x00, 0x00, 0x02, 0x27, 0xfe, 0x6d, 0x7c, 0x80, 0x20];
    let td = kometa_video::av1_parse_obu_header(PKT0_PREFIX[..], 0);
    assert(td.ok && td.obu_type == kometa_video::AV1_OBU_TD && td.payload_end == 2);

    let sh_obu = kometa_video::av1_parse_obu_header(PKT0_PREFIX[..], td.payload_end);
    assert(sh_obu.ok && sh_obu.obu_type == kometa_video::AV1_OBU_SEQ_HDR && sh_obu.payload_end == 14);

    var seq = kometa_video::Av1SequenceHeader {};
    assert(kometa_video::av1_parse_sequence_header(seq, PKT0_PREFIX[sh_obu.payload_start..sh_obu.payload_end]));
    assert(seq.valid && seq.profile == 0 && seq.max_width == 32 && seq.max_height == 32);
    assert(seq.bit_depth == 8 && !seq.monochrome && seq.ss_hor == 1 && seq.ss_ver == 1);
    assert(seq.cdef && !seq.sb128);

    // Populate reference slot 0 as valid keyframe meta, then parse inter packet 1 (21 bytes)
    const PKT1: u8[21] = [
        0x12, 0x00, 0x32, 0x11, 0x33, 0x01, 0xe0, 0x40, 0x00, 0x00, 0x06,
        0x89, 0x80, 0x00, 0x02, 0x00, 0x00, 0x20, 0x00, 0x8c, 0x70,
    ];
    var refs: kometa_video::Av1RefMeta[8] = [kometa_video::Av1RefMeta {}; 8];
    for r in 8 {
        refs[r].valid = true;
        refs[r].width = 32;
        refs[r].height = 32;
        refs[r].render_width = 32;
        refs[r].render_height = 32;
    }

    let o1 = kometa_video::av1_parse_obu_header(PKT1[..], 2);
    assert(o1.ok && o1.obu_type == kometa_video::AV1_OBU_FRAME && o1.payload_end == 21);
    let pay = PKT1[o1.payload_start..o1.payload_end];
    var br = kometa_video::Av1BitReader {};
    kometa_video::av1_br_init(br);
    var hdr = kometa_video::Av1FrameHeader {};
    assert(kometa_video::av1_parse_frame_header(seq, hdr, refs[..], br, pay, o1.temporal_id, o1.spatial_id));
    assert(hdr.frame_type == kometa_video::AV1_FRAME_INTER && hdr.show_frame);
    assert(hdr.width[0] == 32 && hdr.height == 32 && hdr.tiling.cols == 1 && hdr.tiling.rows == 1);
    assert(kometa_video::av1_parse_tile_group_hdr(hdr, br, pay));
    let consumed_bytes = br.bit_pos >> 3;
    assert(consumed_bytes > 0 && consumed_bytes < pay.len);
}

fn test_cdf_initialization_and_end_update() {
    var cdf_src = kometa_video::Av1CdfContext {};
    var cdf_dst = kometa_video::Av1CdfContext {};
    kometa_video::av1_cdf_init_static(cdf_src, 32);
    assert(cdf_src.m_y_mode[0] > 0 && cdf_src.coef_skip[0] > 0);
    cdf_src.coef_skip[1] = 25;
    cdf_src.m_newmv_mode[1] = 17;
    kometa_video::av1_cdf_end_update(cdf_dst, cdf_src, false);
    assert(cdf_dst.coef_skip[1] == 0 && cdf_dst.m_newmv_mode[1] == 0);
}

fn main() {
    test_seq_and_frame_headers();
    test_cdf_initialization_and_end_update();
    print("codec av1 header tests ok\n");
}
