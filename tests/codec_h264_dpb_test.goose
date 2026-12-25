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

fn test_dpb_b_lists_reorder_and_col_mv() {
    var dpb = kometa_video::H264Dpb {};
    assert(kometa_video::h264_dpb_configure(dpb, 2, 2, 4));

    var sps = kometa_video::h264_empty_sps();
    sps.log2_max_frame_num = 4;
    sps.pic_order_cnt_type = 0;
    sps.log2_max_poc_lsb = 4;
    sps.max_num_ref_frames = 3;
    sps.num_reorder_frames = 2;

    var ybuf: u8[32 * 32]              = [0; 1024];
    var ubuf: u8[16 * 16]              = [0; 256];
    var vbuf: u8[16 * 16]              = [0; 256];
    var mv0:  kometa_video::H264Mv[64] = [kometa_video::H264Mv {}; 64];
    var mv1:  kometa_video::H264Mv[64] = [kometa_video::H264Mv {}; 64];

    var sh0 = kometa_video::h264_empty_slice_hdr();
    sh0.is_idr = true;
    sh0.nal_ref_idc = 3;
    sh0.frame_num = 0;
    let s0 = kometa_video::h264_dpb_store_frame(dpb, sps, sh0, 0, true, ybuf[..], ubuf[..], vbuf[..], mv0[..], mv1[..], false);
    assert(s0 >= 0);

    var sh1 = kometa_video::h264_empty_slice_hdr();
    sh1.nal_ref_idc = 2;
    sh1.frame_num = 1;
    let s1 = kometa_video::h264_dpb_store_frame(dpb, sps, sh1, 8, true, ybuf[..], ubuf[..], vbuf[..], mv0[..], mv1[..], false);
    assert(s1 >= 0 && s1 != s0);

    // Reference B at POC=4 uses L1 ref_idx=0 with zero MV for colZeroFlag check.
    mv1[0] = kometa_video::H264Mv { x: 1, y: -1, ref_idx: 0, ref_id: dpb.slots[s1].uid };
    var sh2 = kometa_video::h264_empty_slice_hdr();
    sh2.nal_ref_idc = 2;
    sh2.frame_num = 2;
    let s2 = kometa_video::h264_dpb_store_frame(dpb, sps, sh2, 4, true, ybuf[..], ubuf[..], vbuf[..], mv0[..], mv1[..], true);
    assert(s2 >= 0);
    let cm = kometa_video::h264_dpb_col_mv_at(dpb, s2, 0, 0);
    assert(cm.ref_idx == 0 && cm.x == 1 && cm.y == -1);

    // B slice at POC=2: L0 past desc [POC 0], future asc [POC 4, 8]; L1 future asc [POC 4, 8], past desc [POC 0].
    var shb = kometa_video::h264_empty_slice_hdr();
    shb.slice_type = kometa_video::H264_SLICE_B;
    shb.frame_num = 3;
    shb.num_ref_l0_active = 3;
    shb.num_ref_l1_active = 3;
    kometa_video::h264_dpb_build_b_lists(dpb, sps, shb, 2);
    assert(dpb.slots[dpb.l0_list[0]].poc == 0);
    assert(dpb.slots[dpb.l0_list[1]].poc == 4);
    assert(dpb.slots[dpb.l0_list[2]].poc == 8);
    assert(dpb.slots[dpb.l1_list[0]].poc == 4);
    assert(dpb.slots[dpb.l1_list[1]].poc == 8);
    assert(dpb.slots[dpb.l1_list[2]].poc == 0);

    // Output reorder picks POC 0 first, waits when out_cnt <= reorder_limit, then flushes POC 4, 8.
    assert(kometa_video::h264_dpb_pick_output(dpb, 2, false) == s0);
    kometa_video::h264_dpb_mark_output_done(dpb, s0);
    assert(kometa_video::h264_dpb_pick_output(dpb, 2, false) == -1);
    assert(kometa_video::h264_dpb_pick_output(dpb, 2, true) == s2);
    kometa_video::h264_dpb_mark_output_done(dpb, s2);
    assert(kometa_video::h264_dpb_pick_output(dpb, 2, true) == s1);
}

fn test_dpb_mixed_sps_corners_only() {
    var dpb = kometa_video::H264Dpb {};
    assert(kometa_video::h264_dpb_configure(dpb, 1, 1, 2));

    var sps_on = kometa_video::h264_empty_sps();
    sps_on.log2_max_frame_num = 4;
    sps_on.pic_order_cnt_type = 0;
    sps_on.log2_max_poc_lsb = 4;
    sps_on.max_num_ref_frames = 2;
    sps_on.direct_8x8_inf = true;

    var ybuf: u8[16 * 16] = [0; 256];
    var ubuf: u8[8 * 8]   = [0; 64];
    var vbuf: u8[8 * 8]   = [0; 64];
    var sh0 = kometa_video::h264_empty_slice_hdr();
    sh0.is_idr = true;
    sh0.slice_type = kometa_video::H264_SLICE_I;
    sh0.nal_ref_idc = 3;
    sh0.frame_num = 0;
    var empty_mv: kometa_video::H264Mv[16]           = [kometa_video::H264Mv {}; 16];
    var info:     kometa_video::H264MbDeblockInfo[1] = [kometa_video::H264MbDeblockInfo {}];
    let s0 = kometa_video::h264_dpb_store_frame_mb(
        dpb, sps_on, sh0, 0, false, ybuf[..], ubuf[..], vbuf[..], empty_mv[..], empty_mv[..], false, info[..],
    );
    assert(s0 >= 0);

    var mv0: kometa_video::H264Mv[16] = [kometa_video::H264Mv {}; 16];
    mv0[0] = kometa_video::H264Mv { x: 4, y: -4, ref_idx: 0, ref_id: dpb.slots[s0].uid };
    mv0[3] = kometa_video::H264Mv { x: 8, y: 0, ref_idx: 0, ref_id: dpb.slots[s0].uid };
    mv0[12] = kometa_video::H264Mv { x: -4, y: 4, ref_idx: 0, ref_id: dpb.slots[s0].uid };
    mv0[15] = kometa_video::H264Mv { x: 12, y: 12, ref_idx: 0, ref_id: dpb.slots[s0].uid };
    var sh1 = kometa_video::h264_empty_slice_hdr();
    sh1.slice_type = kometa_video::H264_SLICE_P;
    sh1.nal_ref_idc = 2;
    sh1.frame_num = 1;
    let s1 = kometa_video::h264_dpb_store_frame_mb(
        dpb, sps_on, sh1, 2, false, ybuf[..], ubuf[..], vbuf[..], mv0[..], empty_mv[..], false, info[..],
    );
    assert(s1 >= 0 && dpb.slots[s1].col_corners_only);
    let c00 = kometa_video::h264_dpb_col_mv_at(dpb, s1, 1, 1);
    let c30 = kometa_video::h264_dpb_col_mv_at(dpb, s1, 2, 1);
    let c03 = kometa_video::h264_dpb_col_mv_at(dpb, s1, 1, 2);
    let c33 = kometa_video::h264_dpb_col_mv_at(dpb, s1, 2, 2);
    assert(c00.ref_idx == 0 && c00.x == 4 && c00.y == -4);
    assert(c30.ref_idx == 0 && c30.x == 8 && c30.y == 0);
    assert(c03.ref_idx == 0 && c03.x == -4 && c03.y == 4);
    assert(c33.ref_idx == 0 && c33.x == 12 && c33.y == 12);
}

fn main() {
    test_dpb_poc_and_l0_order();
    test_dpb_b_lists_reorder_and_col_mv();
    test_dpb_mixed_sps_corners_only();
    print("codec h264 dpb tests ok\n");
}
