// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 bits tests ok

import std;
import kometa_video from "..";

fn test_exp_golomb_and_more_rbsp() {
    // Bytes: 1 (0), 010 (1), 011 (2), 00100 (3), stop_bit 1 + 0s
    // Bits: 1 010 011 0 0100 1000 = 0b10100110 01001000 = 0xA6 0x48
    const RBSP: u8[2] = [0xA6, 0x48];
    var br = kometa_video::H264BitReader { .. };
    kometa_video::h264_br_init(br, RBSP[..]);

    assert(br.stop_bit_pos == 12);
    assert(kometa_video::h264_br_more_rbsp_data(br));
    assert(kometa_video::h264_br_read_ue(br, RBSP[..]) == 0);
    assert(kometa_video::h264_br_read_se(br, RBSP[..]) == 1);  // code 1 -> +1
    assert(kometa_video::h264_br_read_se(br, RBSP[..]) == -1); // code 2 -> -1
    assert(kometa_video::h264_br_more_rbsp_data(br));
    assert(kometa_video::h264_br_read_se(br, RBSP[..]) == 2);  // code 3 -> +2
    //Wait: code 3 is 00100 (5 bits) -> wait: 1(1) + 010(3) + 011(3) + 00100(5) = 12 bits exact!
    assert(!kometa_video::h264_br_more_rbsp_data(br));
    assert(!br.overread);
}

fn test_rbsp_unescape_and_nals() {
    // NAL: [0x67, 0x00, 0x00, 0x03, 0x00, 0x00, 0x03, 0x01, 0x80]
    const NAL: u8[9] = [0x67, 0x00, 0x00, 0x03, 0x00, 0x00, 0x03, 0x01, 0x80];
    var rbsp: u8[>..] = [];
    let nri, ntype = kometa_video::h264_unescape_rbsp(NAL[..], rbsp);
    assert(nri == 3 && ntype == kometa_video::H264_NAL_SPS);
    assert(rbsp.len == 6);
    assert(rbsp[0] == 0 && rbsp[1] == 0 && rbsp[2] == 0 && rbsp[3] == 0 && rbsp[4] == 1 && rbsp[5] == 0x80);

    // Annex-B 4-byte + 3-byte start codes
    const ANX: u8[13] = [0x00, 0x00, 0x00, 0x01, 0x67, 0xAA, 0x00, 0x00, 0x01, 0x68, 0xBB, 0xCC, 0x00];
    var pos: i64 = 0;
    let o0, l0, ok0 = kometa_video::h264_next_annexb_nal(ANX[..], pos);
    assert(ok0 && o0 == 4 && l0 == 2);
    let o1, l1, ok1 = kometa_video::h264_next_annexb_nal(ANX[..], pos);
    assert(ok1 && o1 == 9 && l1 == 4);
    let _, _, ok2 = kometa_video::h264_next_annexb_nal(ANX[..], pos);
    assert(!ok2);

    // AVCC 2-byte length prefix
    const AVCC: u8[9] = [0x00, 0x02, 0x67, 0xAA, 0x00, 0x03, 0x65, 0x11, 0x22];
    var apos: i64 = 0;
    let ao0, al0, aok0 = kometa_video::h264_next_avcc_nal(AVCC[..], 2, apos);
    assert(aok0 && ao0 == 2 && al0 == 2);
    let ao1, al1, aok1 = kometa_video::h264_next_avcc_nal(AVCC[..], 2, apos);
    assert(aok1 && ao1 == 6 && al1 == 3);
}

fn main() {
    test_exp_golomb_and_more_rbsp();
    test_rbsp_unescape_and_nals();
    print("codec h264 bits tests ok\n");
}
