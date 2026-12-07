// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 dpb tests ok

import std;
import kometa_video from "..";

fn test_dpb_poc_and_l0_order() {
    var dpb = kometa_video::H264Dpb {};
    assert(kometa_video::h264_dpb_configure(dpb, 2, 2, 2));

    var sps = kometa_video::h264_empty_sps();
    sps.log2_max_frame_num = 4;
    sps.pic_order_cnt_type = 0;
    sps.log2_max_poc_lsb = 4;
    sps.max_num_ref_frames = 2;

    var ybuf: u8[32 * 32] = [10; 1024];
    var ubuf: u8[16 * 16] = [20; 256];
    var vbuf: u8[16 * 16] = [30; 256];

    // IDR frame_num=0, poc_lsb=0
    var sh0 = kometa_video::h264_empty_slice_hdr();
    sh0.is_idr = true;
    sh0.nal_ref_idc = 3;
    sh0.frame_num = 0;
    sh0.poc_lsb = 0;
    let poc0 = kometa_video::h264_calc_poc(dpb, sps, sh0);
    assert(poc0 == 0);
    kometa_video::h264_dpb_store_ref(dpb, sps, sh0, poc0, ybuf[..], ubuf[..], vbuf[..]);

    // Frame 1 (frame_num=1, poc_lsb=2)
    ybuf[0] = 55;
    var sh1 = kometa_video::h264_empty_slice_hdr();
    sh1.nal_ref_idc = 2;
    sh1.frame_num = 1;
    sh1.poc_lsb = 2;
    sh1.num_ref_l0_active = 2;
    let poc1 = kometa_video::h264_calc_poc(dpb, sps, sh1);
    assert(poc1 == 2);
    kometa_video::h264_dpb_build_l0(dpb, sps, sh1);
    assert(dpb.l0_list[0] >= 0);
    assert(kometa_video::h264_dpb_slot_y(dpb, dpb.l0_list[0])[0] == 10);
    kometa_video::h264_dpb_store_ref(dpb, sps, sh1, poc1, ybuf[..], ubuf[..], vbuf[..]);

    // Frame 2 sees newest ref first (frame_num=1 -> y[0]=55), older ref second (frame_num=0 -> y[0]=10)
    var sh2 = kometa_video::h264_empty_slice_hdr();
    sh2.nal_ref_idc = 2;
    sh2.frame_num = 2;
    sh2.poc_lsb = 4;
    sh2.num_ref_l0_active = 2;
    kometa_video::h264_dpb_build_l0(dpb, sps, sh2);
    assert(kometa_video::h264_dpb_slot_y(dpb, dpb.l0_list[0])[0] == 55);
    assert(kometa_video::h264_dpb_slot_y(dpb, dpb.l0_list[1])[0] == 10);

    // L0 reorder idc=0 diff=1 -> selects frame_num = 2 - 2 = 0 FIRST
    sh2.l0_mod_cnt = 1;
    sh2.l0_mods[0] = kometa_video::H264RefListModOp { idc: 0, val: 1 };
    kometa_video::h264_dpb_build_l0(dpb, sps, sh2);
    assert(kometa_video::h264_dpb_slot_y(dpb, dpb.l0_list[0])[0] == 10);
}

fn main() {
    test_dpb_poc_and_l0_order();
    print("codec h264 dpb tests ok\n");
}
