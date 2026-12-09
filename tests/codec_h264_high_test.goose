// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 high tests ok

import std;
import kometa_video from "..";

fn hex_nibble(ch: u8) -> u8 {
    if ch >= '0' && ch <= '9' { return ch - '0'; }
    if ch >= 'a' && ch <= 'f' { return ch - 'a' + 10; }
    if ch >= 'A' && ch <= 'F' { return ch - 'A' + 10; }
    return 0;
}

fn hex_append(out: u8[>..]&, hex: const u8[:]) {
    let pairs = hex.len / 2;
    for i in pairs {
        let hi = hex_nibble(hex[i * 2]);
        let lo = hex_nibble(hex[i * 2 + 1]);
        out.push((hi << 4) | lo);
    }
}

fn crc32_update(crc: u32, data: const u8[:], stride: i64, w: i64, h: i64) -> u32 {
    var c = crc;
    for r in h {
        let off = r * stride;
        for col in w {
            let b: u32 = data[off + col];
            c ^= b;
            for _ in 8 {
                let mask: u32 = if (c & 1) != 0 { 0xEDB88320 } else { 0 };
                c = (c >> 1) ^ mask;
            }
        }
    }
    return c;
}

fn frame_yuv_crc32(f: const kometa_video::VideoFrame&) -> u32 {
    var crc: u32 = 0xFFFFFFFF;
    crc = crc32_update(crc, f.y_data[..], f.y_stride, f.width, f.height);
    crc = crc32_update(crc, f.u_data[..], f.uv_stride, f.chroma_width, f.chroma_height);
    crc = crc32_update(crc, f.v_data[..], f.uv_stride, f.chroma_width, f.chroma_height);
    return ~crc;
}

fn load_cavlc_high_au(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "000000016764000aacb66b6022000003000200000300641e244dc0");
        hex_append(pkt, "0000000168cac3cb3002c0");
        hex_append(pkt, "0000000165888437b66112b18645e24f272b3279e59e1702ba89f5f02e0581d42200c0e00e0840301400");
        hex_append(pkt, "0c3f7f3defe25e3af9e3c151c8b908bdf7dee85cc298a7d606e0f84d580d380371f0f007cdaf06ec67c4");
        hex_append(pkt, "1dc00047d650f9eff4efe0f991cb661f7a83c77ffe0fc0f040008000801381211000100e100b7f33dc09");
        hex_append(pkt, "be016064d29b580eb048311d0127b07fc7d44cf4ad51121e2471c8ae580c501ac3255d9003fffb916e41");
        hex_append(pkt, "10b250cfd0ac53cff7afa8400078007682820002cc382b5b77199cb881ca3f37e9f1ff831becf73042cc");
        hex_append(pkt, "8a08089d8d2ace023ad1e8184b7b67a9b974abb8a0384186028600068a2bc118129b4c99f76d9503e0a6");
        hex_append(pkt, "c4007889cc484d956b055c951bd2db009f7f58dd5c00020049f9d41a32571aedd9e79ce6877e55c3b289");
        hex_append(pkt, "831574c13680bcba6699b404479512196fd987a9f34140004024c038400071801816666d01b26fa18c44");
        hex_append(pkt, "3e184ed8064729e85c38a9d7f39742047d8683313381eaf37026f204c2ef36b10047c30d1b4032a09d11");
        hex_append(pkt, "bff0ce91e6bf6f5403666f326ce4d46e496571e3598400200ec050410fc1870ca0003e1fa5119658ef8a");
        hex_append(pkt, "858da7f682ad8197d9ef8000");
    } else if idx == 1 {
        hex_append(pkt, "00000001419a3b023eabaae492af2400");
    } else if idx == 2 {
        hex_append(pkt, "00000001419a57e10c994c0573c000");
    } else {
        hex_append(pkt, "00000001419a77e10c994c0773c0");
    }
}

fn load_cabac_high_au(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "000000016764000aacd9447b011000000300100000030320f12259600000000168ebe3cb22c00000000165");
        hex_append(pkt, "8884009f660a3143dc8d780bf72cc2581b4b922ca200c1d6e52c9e0670e296f5ee122d04a20eda022e5232");
        hex_append(pkt, "4aed759a433ca4f1d5801fe51607459e8ce002ebdaf0afa329ed8d5c6bbed075b5ac39608de2386da7df7f");
        hex_append(pkt, "bc31448d2052628db8c583e56ec44c1749e51ad3b1d009377ffb70626c301e5cf83369445ab59adfa5908b");
        hex_append(pkt, "d6f8fc51127c8e47829ca1f8f1306567f5c428b7df3488821895802653e919235d9c650162edc2d6105e6c");
        hex_append(pkt, "778ba0ca907a449da6dc64d4e06e92b0e961cb895db544feba8326313e79e40dd39d3fee26047d1bb22965");
        hex_append(pkt, "6fa177587f1a13eeea6eab1c90307eac598c87922c1358c3519f2335385c25ef21808df2b459583fa9ef2a");
        hex_append(pkt, "15d5c596e812bba1ce88ef464946c230cca6d47de5b1aea33f7c65011733771098bacf807dc2ea6e4fd806");
        hex_append(pkt, "1ecfb2756dc59f4a1ff12ecb29d7bf4fe7f4ed3665800d9e612a3917c0bb0397dfc08e90d30b5debc3e75b");
        hex_append(pkt, "f8860c44a60627a0546381d20dd70b34dfd6f9d6e2ed8c861cf3ba6b8d97be1c713c4119188edf725ffe74");
        hex_append(pkt, "799686d7b53d8c5f7f55de69a0b2855b8e730342e5312de3e8d13fc0640310110a30619403b546e1369b59");
        hex_append(pkt, "eee42c7584c8f6d489007d310fcd9b54d5826416d3c51faf14b6b3a1f54de9245c61c99aeaf63befeeec9d");
        hex_append(pkt, "96d3dc1b5d2fede6d7c97f44e74ddd292334b85806689644fc8b8cabb7d9831568c58b933df95189723a7a");
        hex_append(pkt, "0c4522c6f4f6d83209108a165d146ca9c012316ed471eb3ea3c7175b1c43e9f8f547bee6e4bd0ca390b5ec");
        hex_append(pkt, "a1b96ba870e669870f1530000703f0154755198151c7b65b046d2910e6b4c66fbf91179306b37ef7733015");
        hex_append(pkt, "cbe4b4518689e676ec212cf26563c73d9a2aa5ac1d3b276fa32f0c6a14e521ebd6cc6feeeee2246abbd1fc");
        hex_append(pkt, "1ca2dae060310928081f12b18ec3f8e3b590bcdb5ef816c611dbe96ca993c844c011dfbe2860b38c4bb088");
        hex_append(pkt, "d1b3870a6b5ca87fcaf25e921705ec5285138edd945c1f8d283a115f852a1cfd99b22f0775b6f08a8e8e61");
        hex_append(pkt, "f9c4aa17f7a3a70db884423825c8756e48e97565271cc20951");
    } else if idx == 1 {
        hex_append(pkt, "00000001419a236c447f05f4");
    } else if idx == 2 {
        hex_append(pkt, "00000001419e417888ff5941");
    } else if idx == 3 {
        hex_append(pkt, "00000001019e626a467f6240");
    } else if idx == 4 {
        hex_append(pkt, "00000001419a6549a84168994c14f19fc505a9793c4bad10b0bd961fdc0af95fac22a0ebc8c74417ab7395");
        hex_append(pkt, "fe4e8d9562731508746cd2dafacf82e74a3a243890c4a274f16dd841");
    } else {
        hex_append(pkt, "00000001019e846a467fbbecab0f3458c84be1c50e3aec66e6a745");
    }
}

fn test_high_cavlc_8x8_and_cqm() {
    var dec = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    kometa_video::h264_init(dec, dpb);

    const EXP_CRC: u32[4] = [0x2a909a91, 0x31e98751, 0x31e98751, 0x31e98751];
    var pkt: u8[>..] = [];
    var frame = kometa_video::VideoFrame { .. };

    for i in 4 {
        load_cavlc_high_au(i, pkt);
        var got = false;
        assert(kometa_video::ok(kometa_video::h264_decode_packet(dec, dpb, ctx, pkt[..], frame, got)));
        assert(got && frame.width == 48 && frame.height == 32);
        assert(frame_yuv_crc32(frame) == EXP_CRC[i]);
    }
    var got_extra = false;
    assert(kometa_video::ok(kometa_video::h264_flush_frame(dpb, frame, got_extra)));
    assert(!got_extra);
}

fn test_high_cabac_8x8_b_pyramid() {
    var dec = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    kometa_video::h264_init(dec, dpb);

    const EXP_CRC: u32[6] = [0xec2293e1, 0xec2293e1, 0xec2293e1, 0xec2293e1, 0xabf2859b, 0x75c6619f];
    var pkt: u8[>..] = [];
    var frame = kometa_video::VideoFrame { .. };
    var got_cnt: i64 = 0;

    for i in 6 {
        load_cabac_high_au(i, pkt);
        var got = false;
        assert(kometa_video::ok(kometa_video::h264_decode_packet(dec, dpb, ctx, pkt[..], frame, got)));
        if got {
            assert(got_cnt < 6);
            assert(frame.width == 64 && frame.height == 48);
            assert(frame_yuv_crc32(frame) == EXP_CRC[got_cnt]);
            got_cnt += 1;
        }
    }
    var flushing = true;
    while flushing {
        var got = false;
        assert(kometa_video::ok(kometa_video::h264_flush_frame(dpb, frame, got)));
        if got {
            assert(got_cnt < 6);
            assert(frame.width == 64 && frame.height == 48);
            assert(frame_yuv_crc32(frame) == EXP_CRC[got_cnt]);
            got_cnt += 1;
        } else {
            flushing = false;
        }
    }
    assert(got_cnt == 6);
}

fn test_scaling_list_fallback_and_dequant() {
    var sps_rbsp: u8[>..] = [];
    var pps_rbsp: u8[>..] = [];
    hex_append(sps_rbsp, "64001ead8440764b20");
    hex_append(pps_rbsp, "ee38c030");

    var sps = kometa_video::h264_empty_sps();
    var pps = kometa_video::h264_empty_pps();
    assert(kometa_video::h264_parse_sps(sps_rbsp[..], sps));
    assert(sps.valid && sps.has_scaling_matrix && sps.direct_8x8_inf);
    assert(sps.weight_scale_4x4[0] == 6 && sps.weight_scale_4x4[15] == 42);
    assert(sps.weight_scale_4x4[16] == 6 && sps.weight_scale_4x4[48] == 10);
    assert(sps.weight_scale_8x8[0] == 6 && sps.weight_scale_8x8[64] == 9);

    assert(kometa_video::h264_parse_pps(pps_rbsp[..], pps));
    assert(pps.valid && pps.transform_8x8_mode && pps.pic_scaling_matrix_present);

    // Custom SPS values override list 0 / 6 under Rule B when pic_scaling_list_present[i] == false.
    sps.weight_scale_4x4[0] = 24;
    sps.weight_scale_8x8[0] = 30;
    kometa_video::h264_resolve_pps_scaling(pps, sps);
    assert(pps.has_scaling_matrix);
    assert(pps.weight_scale_4x4[0] == 24 && pps.weight_scale_4x4[16] == 24);
    assert(pps.weight_scale_8x8[0] == 30 && pps.weight_scale_8x8[64] == 9);

    // PPS without pic_scaling_matrix_present inherits SPS, or resets to flat 16 when !sps.has_scaling_matrix.
    var pps2 = kometa_video::h264_empty_pps();
    pps2.valid = true;
    pps2.transform_8x8_mode = true;
    kometa_video::h264_resolve_pps_scaling(pps2, sps);
    assert(pps2.has_scaling_matrix && pps2.weight_scale_4x4[0] == 24 && pps2.weight_scale_8x8[0] == 30);

    sps.has_scaling_matrix = false;
    kometa_video::h264_resolve_pps_scaling(pps2, sps);
    assert(!pps2.has_scaling_matrix && pps2.weight_scale_4x4[0] == 16 && pps2.weight_scale_8x8[0] == 16);

    // Verify 4x4/8x8 custom scaling weight application (qp=36 => qp_per=6, rem=0).
    var scan4: i16[16] = [0; 16];
    var dst4:  i32[16] = [0; 16];
    scan4[0] = 2;
    kometa_video::h264_dequant_4x4_ws(scan4[..], dst4[..], 36, false, pps.weight_scale_4x4[0..16]);
    assert(dst4[0] == 2 * 24 * 10 * 4);

    var scan8: i16[64] = [0; 64];
    var dst8:  i32[64] = [0; 64];
    scan8[0] = 3;
    kometa_video::h264_dequant_8x8(scan8[..], dst8[..], 36, pps.weight_scale_8x8[0..64]);
    assert(dst8[0] == 3 * 30 * 20);
}

fn test_dpb_mmco5_and_col_mvs() {
    var dpb = kometa_video::H264Dpb {};
    var sps = kometa_video::h264_empty_sps();
    sps.valid = true;
    sps.mb_width = 2;
    sps.mb_height = 2;
    sps.width = 32;
    sps.height = 32;
    sps.max_num_ref_frames = 2;
    assert(kometa_video::h264_dpb_configure(dpb, 2, 2, 2));

    var y:   u8[1024]                 = [128; 1024];
    var u:   u8[256]                  = [128; 256];
    var v:   u8[256]                  = [128; 256];
    var mv0: kometa_video::H264Mv[64] = [kometa_video::H264Mv {}; 64];
    var mv1: kometa_video::H264Mv[64] = [kometa_video::H264Mv {}; 64];

    // Frame 0: IDR with poc=10 (stored as reference, need_output=true).
    var sh0 = kometa_video::h264_empty_slice_hdr();
    sh0.nal_ref_idc = 3;
    sh0.is_idr = true;
    let s0 = kometa_video::h264_dpb_store_frame(dpb, sps, sh0, 10, true, y[..], u[..], v[..], mv0[..], mv1[..], false);
    assert(s0 >= 0);
    let uid0 = dpb.slots[s0].uid;

    // Frame 1: P-ref (fn=1, poc=12) predicting from uid0 while MMCO=1 unmarks uid0 (fn - 1 = 0).
    // col_mvs MUST capture ref_poc == 10 prior to mark_non_idr unmarking uid0.
    mv0[0] = kometa_video::H264Mv { x: 8, y: -4, ref_idx: 0, ref_id: uid0 };
    var sh1 = kometa_video::h264_empty_slice_hdr();
    sh1.nal_ref_idc = 3;
    sh1.frame_num = 1;
    sh1.adaptive_marking = true;
    sh1.mmco_cnt = 1;
    sh1.mmco_ops[0] = kometa_video::H264MmcoOp { op: 1, p0: 0, p1: 0 };
    let s1 = kometa_video::h264_dpb_store_frame(dpb, sps, sh1, 12, false, y[..], u[..], v[..], mv0[..], mv1[..], false);
    assert(s1 >= 0);
    let cm = kometa_video::h264_dpb_col_mv_at(dpb, s1, 0, 0);
    assert(cm.ref_uid == uid0 && cm.ref_poc == 10 && cm.x == 8 && cm.y == -4);

    // Frame 2: MMCO=5 resets epoch, frame_num=0, and store_poc=0; earlier epoch frame s0 (poc=10) outputs first.
    var sh2 = kometa_video::h264_empty_slice_hdr();
    sh2.nal_ref_idc = 3;
    sh2.frame_num = 2;
    sh2.adaptive_marking = true;
    sh2.mmco_cnt = 1;
    sh2.mmco_ops[0] = kometa_video::H264MmcoOp { op: 5, p0: 0, p1: 0 };
    let prev_epoch = dpb.cur_epoch;
    let s2 = kometa_video::h264_dpb_store_frame(dpb, sps, sh2, 14, true, y[..], u[..], v[..], mv0[..], mv1[..], false);
    assert(s2 >= 0);
    assert(dpb.cur_epoch == prev_epoch + 1);
    assert(dpb.slots[s2].frame_num == 0 && dpb.slots[s2].poc == 0);
    assert(kometa_video::h264_dpb_pick_output(dpb, 4, false) == s0);
    kometa_video::h264_dpb_mark_output_done(dpb, s0);
    assert(kometa_video::h264_dpb_pick_output(dpb, 0, true) == s2);
}

fn test_slice_failure_resets_state() {
    var dec = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    kometa_video::h264_init(dec, dpb);

    var pkt: u8[>..] = [];
    hex_append(pkt, "000000016764000aacb66b6022000003000200000300641e244dc0");
    hex_append(pkt, "0000000168cac3cb3002c0");
    hex_append(pkt, "00000001658884ff");
    var frame = kometa_video::VideoFrame { .. };
    var got = false;
    assert(!kometa_video::ok(kometa_video::h264_decode_packet(dec, dpb, ctx, pkt[..], frame, got)));
    assert(!got && !dec.in_frame && dec.mbs_done == 0);

    load_cavlc_high_au(0, pkt);
    assert(kometa_video::ok(kometa_video::h264_decode_packet(dec, dpb, ctx, pkt[..], frame, got)));
    assert(got && frame.width == 48 && frame.height == 32);
    assert(frame_yuv_crc32(frame) == 0x2a909a91);
}

fn main() {
    test_high_cavlc_8x8_and_cqm();
    test_high_cabac_8x8_b_pyramid();
    test_scaling_list_fallback_and_dequant();
    test_dpb_mmco5_and_col_mvs();
    test_slice_failure_resets_state();
    print("codec h264 high tests ok\n");
}
