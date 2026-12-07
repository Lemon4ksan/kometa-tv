// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 ps tests ok

import std;
import kometa_video from "..";

fn test_real_x264_sps_pps_and_slices() {
    // Captured from ffmpeg libx264 -profile:v baseline -s 32x24
    const SPS_NAL: u8[22] = [
        0x67, 0x42, 0xc0, 0x0a, 0xd9, 0x09, 0x7e, 0x5c, 0x04, 0x40, 0x00, 0x00, 0x03, 0x00, 0x40,
        0x00, 0x00, 0x0c, 0x83, 0xc4, 0x89, 0x92,
    ];
    const PPS_NAL: u8[5] = [0x68, 0xcb, 0x83, 0xcb, 0x20];
    const IDR_HDR: u8[16] = [
        0x65, 0x88, 0x84, 0x08, 0x7c, 0x42, 0x22, 0xa0, 0x0c, 0x08, 0x43, 0xf0, 0x1d, 0x48, 0x00,
        0x7d,
    ];
    const P_SLICE: u8[6] = [0x41, 0x9a, 0x38, 0x12, 0xe5, 0x80];

    var rbsp: u8[>..] = [];
    var sps_tbl: kometa_video::H264Sps[2] = [
        kometa_video::h264_empty_sps(),
        kometa_video::h264_empty_sps(),
    ];
    var pps_tbl: kometa_video::H264Pps[2] = [
        kometa_video::h264_empty_pps(),
        kometa_video::h264_empty_pps(),
    ];

    let _nri_s, nt_s = kometa_video::h264_unescape_rbsp(SPS_NAL[..], rbsp);
    assert(nt_s == kometa_video::H264_NAL_SPS);
    assert(kometa_video::h264_parse_sps(rbsp[..], sps_tbl[0]));
    assert(sps_tbl[0].valid);
    assert(sps_tbl[0].profile_idc == 66 && sps_tbl[0].level_idc == 10);
    assert(sps_tbl[0].mb_width == 2 && sps_tbl[0].mb_height == 2);
    assert(sps_tbl[0].width == 32 && sps_tbl[0].height == 24);
    assert(sps_tbl[0].crop_bottom == 4);

    let _nri_p, nt_p = kometa_video::h264_unescape_rbsp(PPS_NAL[..], rbsp);
    assert(nt_p == kometa_video::H264_NAL_PPS);
    assert(kometa_video::h264_parse_pps(rbsp[..], pps_tbl[0]));
    assert(pps_tbl[0].valid && !pps_tbl[0].entropy_coding_mode);
    assert(pps_tbl[0].deblocking_control_present);

    var br = kometa_video::H264BitReader { .. };
    var sh = kometa_video::h264_empty_slice_hdr();

    let nri0, nt0 = kometa_video::h264_unescape_rbsp(IDR_HDR[..], rbsp);
    assert(kometa_video::h264_parse_slice_header(
        br, rbsp[..], nri0, nt0, sps_tbl[..], pps_tbl[..], sh,
    ));
    assert(sh.is_idr && sh.slice_type == kometa_video::H264_SLICE_I);
    assert(sh.frame_num == 0 && sh.first_mb_in_slice == 0);

    let nri1, nt1 = kometa_video::h264_unescape_rbsp(P_SLICE[..], rbsp);
    assert(kometa_video::h264_parse_slice_header(
        br, rbsp[..], nri1, nt1, sps_tbl[..], pps_tbl[..], sh,
    ));
    assert(!sh.is_idr && sh.slice_type == kometa_video::H264_SLICE_P);
    assert(sh.frame_num == 1 && sh.first_mb_in_slice == 0);
}

fn main() {
    test_real_x264_sps_pps_and_slices();
    print("codec h264 ps tests ok\n");
}
