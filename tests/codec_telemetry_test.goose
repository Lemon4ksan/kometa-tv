// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec telemetry tests ok

import std;
import kometa_tv from "..";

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
    if f.format != kometa_video::PixelFormat.Gray8 {
        crc = crc32_update(crc, f.u_data[..], f.uv_stride, f.chroma_width, f.chroma_height);
        crc = crc32_update(crc, f.v_data[..], f.uv_stride, f.chroma_width, f.chroma_height);
    }
    return ~crc;
}

fn has_nonzero_mv(t: const kometa_video::FrameTelemetry&) -> bool {
    for i in 0..t.cells.len {
        let c = t.cells[i];
        if c.mv_x != 0 || c.mv_y != 0 { return true; }
    }
    return false;
}

fn test_telemetry_helpers_and_bitrate_history() {
    var t = kometa_video::FrameTelemetry { enabled: true };
    kometa_video::telemetry_reset_frame(t, 40, 24, 16, 1234, kometa_video::CodecFrameType.Inter);
    assert(t.enabled);
    assert(t.grid_cols == 3 && t.grid_rows == 2 && t.cells.len == 6);
    assert(t.coded_bytes == 1234 && t.frame_type == kometa_video::CodecFrameType.Inter);

    kometa_video::telemetry_record_cell(t, 0, 0, kometa_video::TELEM_MODE_INTRA, 18, 0, 0);
    kometa_video::telemetry_record_cell(t, 1, 0, kometa_video::TELEM_MODE_INTER, 24, 12, -8);
    kometa_video::telemetry_record_cell(t, 2, 0, kometa_video::TELEM_MODE_SKIP, 24, 0, 0);
    kometa_video::telemetry_record_cell(t, 0, 1, kometa_video::TELEM_MODE_INTER, 30, -4, 16);
    kometa_video::telemetry_record_cell(t, 1, 1, kometa_video::TELEM_MODE_SKIP, 22, 0, 0);
    kometa_video::telemetry_record_cell(t, 2, 1, kometa_video::TELEM_MODE_INTRA, 20, 0, 0);
    kometa_video::telemetry_finalize(t);

    assert(t.intra_blocks == 2 && t.inter_blocks == 2 && t.skip_blocks == 2);
    assert(t.qp_min == 18 && t.qp_max == 30 && t.qp_avg == 23);
    assert(t.cells[1].mv_x == 12 && t.cells[1].mv_y == -8);

    var bh = kometa_video::BitrateHistory {};
    assert(kometa_video::bitrate_history_kbps(bh) == 0);
    assert(kometa_video::bitrate_history_avg_fps(bh) == 0.0);

    for i in 70 {
        // 1000 bytes per 20ms frame => 400 kbps, 50 fps
        kometa_video::bitrate_history_push(bh, 1000, 20000, kometa_video::CodecFrameType.Inter, 24 + (i % 4) as! i32);
    }
    assert(bh.count == 64 && bh.head == (70 % 64));
    assert(kometa_video::bitrate_history_kbps(bh) == 400);
    let fps = kometa_video::bitrate_history_avg_fps(bh);
    assert(fps > 49.9 && fps < 50.1);
}

fn load_vp8_pkt(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "1013009d012a2000180000470885858885848802020275ba24c1be03f82bfa8dcd85a5fdb0fd3bca09f01fc4");
        hex_append(pkt, "7f897e0a6f48fe99fe107b80ff01e701fe9bed4dfc07fc97f01ea01f501fe29d603fc07f80fa0dff78fe41f0");
        hex_append(pkt, "03fa67e8277713f01fc12fd9ee98ff4072427d47f1db440ff31fc1efd899e5dc798fd77f157d42fc45ec03fa");
        hex_append(pkt, "4ffd87f28bfacf200fe80fb59341d3f59f696824ab565c6cf457b7d88800feffff16f88087550c43f6627c2a");
        hex_append(pkt, "efaa3b8d0eb1b8bf7b2a51ab43c007c19ff8b294bd48a18347cf73661be5c1ec89fad78ce7744a96b1555722");
        hex_append(pkt, "ba7ff7c3274cf011fa81f6313b532d3a162370c342deb9fb38018670ca4a7ec766fecb3b9a4d812d76001fda");
        hex_append(pkt, "f10b77ad2f1fddb219c1ee6b0f34f88e3da3e628b2fd90ddd39c288520a1337ffd9f5a500a6eb2eae30295ef");
        hex_append(pkt, "7c4fec6bcfbe4c912dcfb7bc424a09bd27b6019db10d52c5d2ddfad5e89610ca3ce431fc76ca2f0656593d34");
        hex_append(pkt, "7f1432edfaca3a3effb25f20bf364c9feec9fa87c5248ea7360bbb07fabb6e35f9407ffd36649d52b62d0c79");
        hex_append(pkt, "2792251809d361b4f19b9cc3fa32e2746362c528298c0ed83941ae81af343f186eed60f6c43f93ed752bbfa0");
        hex_append(pkt, "4ebbb6069b065dffbd07e5f9e1a1032824da041751007e72ef596fe1767778051767fcac5e5a45defe3b9953");
        hex_append(pkt, "db082952c34c2c7f33a18aed029fc7f929c7de17becededea44fcf8351e051a0b5c3d48f68cb1e562f45a2f1");
        hex_append(pkt, "b2b0de7cfb96a15454ea5c12c6a91ffffa8f44528bff4ee57f4c2f8da3f20fae83976530c1c3577f9625cbbf");
        hex_append(pkt, "074327f3cca3487dee65e9ef5d7f34f05941102a66fd09ddf48229e83b485946b527876cb9c4e5dcb3009f35");
        hex_append(pkt, "f5097ab50b38e795ff6b2691dc4f5e847105b3eaeb0c237aa7b81ff9d15f92f49d19da91fffa090d0dfc47da");
        hex_append(pkt, "6ef000");
    } else if idx == 1 {
        hex_append(pkt, "910300011010001e9f743223b7c3a540f0ffb36fb7ff79fe3266f27360241cc5f4177b196102fff0002c176f");
        hex_append(pkt, "ad8778bcf3b8fb95ecfd07a9ab1be40afd5317021be1fef1ced32d10bc7e50038ec877f11806f1e868a8ff08");
        hex_append(pkt, "13f1e0449380003a1eec5b4cecd1b677dfcd30fa50d9e62559e30cb86579ff99511ae658600ccfb9081cbd20");
        hex_append(pkt, "0501099101000000");
    } else {
        hex_append(pkt, "510200011010001bb89333ff158e66ce67661e83804d2e00ae8fa33c0e50c1cdea362d04c04fd0aadacfd04c");
        hex_append(pkt, "db87d87f9267b7d65c0000e3d8089270a5b30fe007f9521df3655102ddfd20510ac8410a6712e6a9244101fe");
        hex_append(pkt, "ef6789ed438a5e07000000001f832e65dc0000a01e7f5520d90b00000000");
    }
}

fn test_vp8_telemetry_and_invariance() {
    var dec_off = kometa_video::Vp8Decoder { .. };
    var dec_on = kometa_video::Vp8Decoder { .. };
    kometa_video::vp8_init(dec_off);
    kometa_video::vp8_init(dec_on);
    var frm_off = kometa_video::VideoFrame { .. };
    var frm_on = kometa_video::VideoFrame { .. };
    var telem_off = kometa_video::FrameTelemetry { enabled: false };
    var telem_on = kometa_video::FrameTelemetry { enabled: true };
    var pkt: u8[>..] = [];

    const EXP_CRC: u32[3] = [0x5a612d1e, 0x07786716, 0x349f629e];
    for i in 3 {
        load_vp8_pkt(i, pkt);
        assert(kometa_video::ok(kometa_video::vp8_decode_frame_with_telemetry(dec_off, pkt[..], frm_off, telem_off)));
        assert(kometa_video::ok(kometa_video::vp8_decode_frame_with_telemetry(dec_on, pkt[..], frm_on, telem_on)));
        assert(frame_yuv_crc32(frm_off) == EXP_CRC[i]);
        assert(frame_yuv_crc32(frm_on) == EXP_CRC[i]);
        assert(telem_off.cells.len == 0 && telem_off.coded_bytes == 0);
        assert(telem_on.coded_bytes == pkt.len);
        assert(telem_on.grid_cols == 2 && telem_on.grid_rows == 2 && telem_on.cells.len == 4);
        assert(telem_on.qp_min >= 0 && telem_on.qp_min <= telem_on.qp_avg && telem_on.qp_avg <= telem_on.qp_max);
        assert(telem_on.intra_blocks + telem_on.inter_blocks + telem_on.skip_blocks == 4);
        if i == 0 {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.Intra);
            assert(telem_on.intra_blocks == 4);
        } else {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.Inter);
            assert(telem_on.inter_blocks + telem_on.skip_blocks > 0);
        }
    }
}

fn load_vp9_pkt(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "824983420001f001f60838241c18420001b03f62f5be9b146917aee89ebf747a61314712f12ccf2de13d4500007ef17e702ba647a9927a51e30e474e60c3ff435efe47121effd367bfd130186d6a8837e9865f528355ac9f4cde539b92564e5289b055d36f88bdf8810e07c65de99cd105689e31439b84c7a506bbc149f0f1eaf9a806598309a4ecdb4755ce1bfe9ac0727ac36c7e1611924ffb98661554926e8b59de2793eeee3b20642bf03db85a6de7a84255e13a82a8bf168b301bdcaf5cdf1b672c501f183d2802ed05d6f7bf46fbff3cdf56a97aab7f58ff8c87fd4a265401ebeffff2c1172e5ade28eafe5a6dd5c502a165e5002633a3ae8703e36f7def4dff3bfbae9e8c8b5f672112acbf2a229722e14ec121ebfb2708b7b1cd7256809b3719376834393e17656e93cbf7fe54dcd5d8cb5206cf2ec6eb16db5399c4107851983ace9de12e36f9f7d3467d1c0279c4e3f08477c35765518c1477c3d978612a0cd8b73f6fd48fed515090875fdc48713031f23cfe8ae50777f78de69dbf85b41db0d7a0e25a3dbeb56685d577ad796d17a9f639bed3f470cc6be89d0d0894db8555407ba2bc7e7e1f43d47bd3fc7932c0419354fa2b05038792bc32e830a41264fed63febd4da026f94d6a0ddb4a782956b4768be6b440c27b13b087ad3e02fed8f5792a97cd7d03982767b6a031e144cc184531b21fe8ce50522f59a9c139403053a4653ec61400b0e13319c31d34081052631b51c1bcd3841bc9693444557e15e981b231121e94220");
    } else if idx == 1 {
        hex_append(pkt, "860040929c10494000032000004340");
    } else {
        hex_append(pkt, "860040929c084ac000032000007fdb9cae760858e17ffffcd21a6a35f70efe3b9b363c6e710491e65e0fb50dfcaf7ee92acbf0814f57838d3081a40312e0");
    }
}

fn test_vp9_telemetry_and_invariance() {
    var dec_off = kometa_video::Vp9Decoder { .. };
    var work_off = kometa_video::Vp9TileWork { .. };
    var dec_on = kometa_video::Vp9Decoder { .. };
    var work_on = kometa_video::Vp9TileWork { .. };
    kometa_video::vp9_init(dec_off, work_off);
    kometa_video::vp9_init(dec_on, work_on);
    var frm_off = kometa_video::VideoFrame { .. };
    var frm_on = kometa_video::VideoFrame { .. };
    var telem_off = kometa_video::FrameTelemetry { enabled: false };
    var telem_on = kometa_video::FrameTelemetry { enabled: true };
    var pkt: u8[>..] = [];

    const EXP_CRC: u32[3] = [0x289c1a3c, 0x289c1a3c, 0x3adf27f5];
    for i in 3 {
        load_vp9_pkt(i, pkt);
        assert(kometa_video::ok(kometa_video::vp9_decode_packet_with_telemetry(dec_off, work_off, pkt[..], frm_off, telem_off)));
        assert(kometa_video::ok(kometa_video::vp9_decode_packet_with_telemetry(dec_on, work_on, pkt[..], frm_on, telem_on)));
        assert(frame_yuv_crc32(frm_off) == EXP_CRC[i]);
        assert(frame_yuv_crc32(frm_on) == EXP_CRC[i]);
        assert(telem_off.cells.len == 0);
        assert(telem_on.coded_bytes == pkt.len);
        assert(telem_on.grid_cols == 2 && telem_on.grid_rows == 2 && telem_on.cells.len == 4);
        assert(telem_on.qp_min >= 0 && telem_on.qp_min <= telem_on.qp_avg && telem_on.qp_avg <= telem_on.qp_max);
        assert(telem_on.intra_blocks + telem_on.inter_blocks + telem_on.skip_blocks == 4);
        if i == 0 {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.Intra);
            assert(telem_on.intra_blocks == 4);
        } else if i == 1 {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.Inter);
            assert(telem_on.skip_blocks == 4);
        } else {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.Inter);
            assert(telem_on.inter_blocks + telem_on.skip_blocks == 4);
        }
    }
}

fn load_h264_main_b_au(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "00000001674d400aeca4bf2e0220000003002000000641e244b2c0");
        hex_append(pkt, "0000000168ebe1b2c8");
        hex_append(pkt, "000000016588840035ff0ba94d1ca73840f7d5e4ec673dcf07176c7e8c62900341526521da9f7813a5bf");
        hex_append(pkt, "f1e5a50a9237a958f9cb5e15aec221119247fb33e961d555290e676c41add684faff4292b161b87201fc");
        hex_append(pkt, "518ed85c5671783b8dd934b77540e3cf27ddf5e9374b4bfe044b7c64eb0e0163784263fe0b9c686b8446");
        hex_append(pkt, "90e6b55fb6b0e7d1493428624e9ce93e61991ee24baba9a958105fb374875ed431f03f0afeaf7d776703");
        hex_append(pkt, "f67d800a662d5daebd115899a27b5a785ff72b3d4df0c61bf500928793063c5d4c4dc941f0e4b8d61803");
        hex_append(pkt, "9371590e2902d701868050484230b450004d4a833348989c73547ed695e5fd37035c76ce0e938287ec66");
        hex_append(pkt, "275469cd653fa6e1bb8ced50b1b27bf04daae9510dd4c476366df3348d3a9ef7b2ee08ed6ab5545e6160");
        hex_append(pkt, "f54d30ce5a4a7e8eb55a3373a29ec99b8e1869880858341c6de5a562432b7fbc7bfa0fd3dce150aa3ed6");
        hex_append(pkt, "4694554e4a60981503883a83fec49b3184b7b8a7a90c698374d9e944b7b04256b6b537d07ae1a082f9ae");
        hex_append(pkt, "7d7de440d3a7d15e9851bc569015eb7d8e5b88bee6f9cfc7a4a4def485fe19c908f6b68b170207287de8");
        hex_append(pkt, "e316901c58c66082029c3abe3af677951d3e7a37dbba8e75fb87c90ccae8509a6ba68ccb5881");
    } else if idx == 1 {
        hex_append(pkt, "0000000141888840a70949c1953d6fb0a3e52dbe848ce5054d07c59fdee8e49f932fbdff8f0f1aa095e6");
        hex_append(pkt, "1d2b1b98d3885a36a96680d4c6a5ad31fa3cbd9831a7494715081b4c314399c8e59df8bb33c0bd972466");
        hex_append(pkt, "6a877d52fa7193a1689efaa903070c9a817e0da4c13db658767e805b332c29b6f7f3e06fb54c4a78228b");
        hex_append(pkt, "7818e585ada0efa3b8edbde9330abdb048906b9966395e3c61ec5227f75402f46bd1053428687e82a9d3");
        hex_append(pkt, "270f070cc4752b1b4dab768d1e582f99cb7089b179a56cbf0340412f38426562ce9722a86abec1a32deb");
        hex_append(pkt, "9126caf0fd0c424067b3e337d9339ab506e04e347a64f4aea9f8dd06d105c6524b163548bcc45a90b37a");
        hex_append(pkt, "7f1f2ba22355542b42c58773130842fc7470e0e370100554b0714613e56da1fe");
    } else if idx == 2 {
        hex_append(pkt, "00000001419a443c2193298425fff355338087fe2d0d85b5942e73667f372ae9a2efffe0b80e5137dec9");
        hex_append(pkt, "bd8001fdc1c7b83350e53e9cb04b39d97f6136d977b561d2fa6b7d9ad62bfeab4535dfa87117b0a2646b");
        hex_append(pkt, "00027df95060689b819655cdf8d712d7f75719d8014af1d48e1c737b288ab88fdaf9758be5a8a8551579");
        hex_append(pkt, "55991a88738047dea629256168bf6926677b7f4daf2b6ea14e94f85214b79aea029cc3612b82ad4a5ec2");
        hex_append(pkt, "2c3230167bbac729d1449b10631fa1ba608b704a7b6e28aa2a916823255358fba89181");
    } else if idx == 3 {
        hex_append(pkt, "00000001419e626a53c25ffd8e1e7cf4a6c1bc7d1014cc724704363e72074a1d4fc913ed90603fc10dda");
        hex_append(pkt, "2d1464557c068a3a2c2e223d7d6707a63299e375d0f8acfd7187f0965df6851f567b1a90729525ef7588");
        hex_append(pkt, "1234b36cb1a32d82cad840eede1b384d41abb4831a9a8cfd1af6e2ea6a2d9e5b7d33d8eebac77cf99265");
        hex_append(pkt, "6dcae0193fcd5e412c77d8b5c36626e8f1eefd877394b5822f8db180dba3b20e1b1b3c79605717bffcb1");
        hex_append(pkt, "9c8963c7e2d2907966e93249ee350a68ca465015d59b795ee46f9728949e3bfe1e92e990da8f95c91b3c");
        hex_append(pkt, "5cc221a4447f3e");
    } else {
        hex_append(pkt, "00000001019e836a425feaeaa0454e39b96dfd78e7d27369550e1472492eb8d3eaea57197580e81deb4f");
        hex_append(pkt, "01bf74f11e7c1739f0ee74d3fa3627843405413575ad15edd4e895d06f729b71d0c714851f9cac2dc6e5");
        hex_append(pkt, "488a34d5689998eb659c20e82cd1fc1bfa0a7e3347b63502bf37412e8bfb852149d93bbc65c1c6a42fd3");
        hex_append(pkt, "e585c303c735eab4906ee617c3b148486a7c52b69a5cfde560ea5d3ea11a88c2ec50c495d0806181");
    }
}

fn test_h264_telemetry_and_invariance() {
    var dec_off = kometa_video::H264Decoder { .. };
    var dpb_off = kometa_video::H264Dpb {};
    var ctx_off = kometa_video::H264FrameCtx {};
    var dec_on = kometa_video::H264Decoder { .. };
    var dpb_on = kometa_video::H264Dpb {};
    var ctx_on = kometa_video::H264FrameCtx {};
    kometa_video::h264_init(dec_off, dpb_off);
    kometa_video::h264_init(dec_on, dpb_on);

    var frm_off = kometa_video::VideoFrame { .. };
    var frm_on = kometa_video::VideoFrame { .. };
    var telem_off = kometa_video::FrameTelemetry { enabled: false };
    var telem_on = kometa_video::FrameTelemetry { enabled: true };
    var pkt: u8[>..] = [];

    for i in 5 {
        load_h264_main_b_au(i, pkt);
        var got_off = false;
        var got_on = false;
        assert(kometa_video::ok(kometa_video::h264_decode_packet_with_telemetry(
            dec_off, dpb_off, ctx_off, pkt[..], frm_off, got_off, telem_off,
        )));
        assert(kometa_video::ok(kometa_video::h264_decode_packet_with_telemetry(
            dec_on, dpb_on, ctx_on, pkt[..], frm_on, got_on, telem_on,
        )));
        assert(got_off == got_on);
        if got_on { assert(frame_yuv_crc32(frm_off) == frame_yuv_crc32(frm_on)); }
        assert(telem_off.cells.len == 0);
        assert(telem_on.coded_bytes == pkt.len);
        assert(telem_on.grid_cols == 2 && telem_on.grid_rows == 2 && telem_on.cells.len == 4);
        assert(telem_on.qp_min >= 0 && telem_on.qp_max <= 51 && telem_on.qp_min <= telem_on.qp_avg);
        assert(telem_on.intra_blocks + telem_on.inter_blocks + telem_on.skip_blocks == 4);
        if i <= 1 {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.Intra);
            assert(telem_on.intra_blocks == 4);
        } else if i == 2 {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.Inter);
        } else {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.BFrame);
        }
    }
}

fn load_av1_pkt(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "12000a0b02000005157ffc4af9004032ee0b10009782020810403e00da6aa2c0b00d7034fab4129d3c82d26191ef24dd6da3f3244587d07035593dd3093e54a089de747d407fb31584727efac59ea01d789b2ef763e4b72fa412");
        hex_append(pkt, "0708ea75d40e7c63d7f11943a57a1d21c85071f7efe4ba2db66ed95248bd1035055540119e44db6abec760fd6c779a4f4be6c28d14f161b061d41ed56750e66fcf250e133666f2f0313134c41c8121389df1a71b73220465a667");
        hex_append(pkt, "fe3c1408ec6d8cf6364561530745c536009253083f7f207b24ed6264babc963340d32a806191766daf5f03414e398fb83d22828c3c8baeb1073378b6caf475db381d3314a2d4b4138fb2377ca113a3e821e11f1857cd80040938");
        hex_append(pkt, "004491c0106c3523297ac999696e9f86412c33e860b375fbf1b6cf9a4f0b58df4003f391494216e233dce5917264281b02e9608dc10766d0e02b5f517c60cc5d386bd5e3fac69570f228c82316b4052a9fb75e3f7fcfe41b15dc");
        hex_append(pkt, "fc234c99356b4b5779e81b57a3614f4fffadf454fbb21f225f80ed06fefe1ad0c39303d6534a41404eecd3e6145a4a6227d44a5102e880c22e73b12a6c8ee07bc36c0f1db720757fc5521ab3b85118675102dee5e69736d3557e");
        hex_append(pkt, "f33dccf4217afa0d6df2a2226415092c8591cd88cdc19d7ee02f9c78f332936bffaee6dac7a4d13dfa3d383da7af143b2daf087f46d433514789b1ddc6281d6ee3cbb6f1d5f3ff678b60519c6719d950b7cbdb10ce82c7e77818");
        hex_append(pkt, "25a9085871633173ad582f9728d142c9c2ee397fdb871aa169cbab504f8c87d07276b190eb7070204d0f3c7f8a84fd1a494d2904477a6b93cfa65e99c1b5ad02230bd98431a72f6d556fd362dee21c9b3bbd62fb325c2ff4a651");
        hex_append(pkt, "1beeb246b7cd52e872b734c692afcd8561b8f0fb9b631c7ffafa65659a23c410e3ef4a839ff3be539738f7119b1bf203ae87b49897be2f2b89ba7a249994c7d0d7cf07fd7ec42b93a4fd1ecd5ba3fdbee2f5ea49285347554167");
        hex_append(pkt, "92439e999fdcd82f7bb69c77d2200e1968ada685fcea74ceab999de17100ca4a23fc62955104d785363c82a94eed83198081e6da915207b1cfe04546e7cae44112622eb07860149ec8113ea3324a5406d3bd99907468d6829219");
        hex_append(pkt, "06ffcb7b5f1d8e3fbbe17911f024352cea963cf55b4f902ae157877e962d712c0f47f6b8131f620e81dcc4ac830a84b47d274ef423285178699eca770c1113e8e3ed31e662f23d5e262afcaa3e47847a09d564228adaa6f63626");
        hex_append(pkt, "80c975d81c0300e2d5bab3bebe5daf5da49452244cd9b805ef3927a47c171d8c81107576dbeb9248d5d897854bed9bc2fa7238a412b99a28213922e7bd641ff021211dfeb5501506456b9ef0c86780f9f946d6c1af54f06ff4b6");
        hex_append(pkt, "e0d9be89efb8252dd0e277b1ab5dfeb043923b2aebba689e8780466c179443c679aaf3892c0c4e2931b16ac7be4e0c224755fafcd780316087c063dbc44a443af3137bb2e3509c8773eb3712c2d058de16693b420b4326a48923");
        hex_append(pkt, "2075b30f92f19fbdad3768766d0b964c9f077eea86cfb459b211370537b5ded3e9be254973317226fb7a1a2ecafb0701572a8d658c687fb03fc19de82af77028244f23344c710f937f0cda773a1a8b695d85393a77c6612529c0");
        hex_append(pkt, "b2d9afaaa4b0f9a48dac460ac101f3e13057a6d92fb11dcddac19aa6d0b234e80476e6cb88b5fc4208bce019bc469d5ea6b8cc93003a64d28582878202af1ccfef1b17a426535ab3b44d4906030f6454a76e36de4b6240f2b4d3");
        hex_append(pkt, "15a21c270719b2b98d2b3763495dc9a34523c28af5d7a353f774c9eb1468f288f9b3d1a0dbed26fea48dce2d2c35671129365826f03cf06ace8459587f03222681cff27f9776f23c69cf2addcc9cb51aebe59e3518a125d2699b");
        hex_append(pkt, "11cd0b2e7d60d53c4903d4eac611990b8f56b21194ab24ee872268a85d0a5ad5c69d73879b40795981a6c48c0105a46b9c8b4f2654979aaae945f6c367d3869a4f610a3740cd7aef035c06bbf10f2278b4280ca3925ad4a30427");
        hex_append(pkt, "418ee24726e06024fcedddf07b7ccc0c7f6923c047cb4afd91663a6f27d280ca0e1a83e4a89ae960f22c578f82fc98032bb41b981a673f4c820521508c4b8696a50e25e3eece7c23a27eab58923ad7940605804722d386e79701");
        hex_append(pkt, "8ac9737c98b6");
    } else if idx == 1 {
        hex_append(pkt, "120032bb0328040040000035670051420813ef1000d6873e9de58485641ca74a71bb8fd2c372d6e87cdfe05ede202e85fc871c2d7f194416759c284fc986eff5856c64913f37b82b522fc1b5ea0f796d73e2065de49a4fb32b06");
        hex_append(pkt, "91c1ad98eefbd3644ac705bfde5e27751e1c8d140ed7f4915beaafc3a761153268f958f3b2c92748fb0f75f08deaeeb124bbb7e5d9f8366a60227cf30ef044c305d52ce027053cc9543146d64933cdafc36efd00d4b1b48d54be");
        hex_append(pkt, "ba1378e0c036ca927ae279fa9bddb8365025a848d3b0cc47f53752d950e436107cc535b5e9cfc79d8e735306006a6b424ae4badc675bbf8ab5ad01bbfd90d70ac147d2cb988c20d72cebf2ff07c3a2bfcc0fe45935ce3e389ba8");
        hex_append(pkt, "adec22a95a87d7c80931b5e09fb7f24450064cc5159b68400531e6a066e8705a6330f50796ca683b5e945f631c8e8eff3c911cc0106069f4505d2927e6ded9c9d9095b657aea7fedc52079bf30c220f3c65c46776132411a498a");
        hex_append(pkt, "268a5b6600242f974df8a4d65c5b4d61cffe273792d934c42652e27f93909d2fca4de6cb57fa88d264f85a2355ac9e190ad58f9f77898dbfe7cd2c209f2bb3c8b0c541e8e4414283096ebe71cd77a924b61cc9899b3a9f903283");
        hex_append(pkt, "02280202000024b57a0000013e798000d9541c2ac522cf2e2109c4a4849957ef972c0ce96eedce125945146a602a695e8aade761466a0dbf2257a3a69a41d85e600f659ab738293cf75bd8a345e7b92bbffb19ae3d6387755bb0");
        hex_append(pkt, "e09324a6afd177ac0ebee4df2bdc3826db8e0ce65e7aa63221e02a77cdaa348bcce6d83540767be97d01f0238213ebe0b839c0668f057ebd0d1d6d7988daffabac9a6f4019a4fc031b4687015043e290f4734db5f799cbe451e7");
        hex_append(pkt, "edd818d2aac17599395df449b3e0614672bf1365c1c3eb8712200e0ae3c412a10d3ad719b9a3c4501ebc063d5d59402faadf104b1d5af6b915dc76f202fed67aba7ab617d766de13c40c45a0722555e832c5013003000001242b");
        hex_append(pkt, "000000047c030000c4e1c700b0332c714c8d248506293ac8d82e427c9fd4bb5a1e3328e26b3e0b86e100771324153a7c6d1015ba95045c4a63769147e58c38695bd180a3cd229f8160969a6482f34571590c944825265720f097");
        hex_append(pkt, "fdb99d9619330cc3eba082d6d2d89cdb5332fefd3973ac34cea65211b980fd9c4a297d61d10e67acee96645623df04cc8f7634fa99ec871cfef17d074191c87b2d71ebee9444d04d46cc80eec90aa3f74062874e77e2db90a646");
        hex_append(pkt, "62831bc9ef9cc1176064");
    } else if idx == 2 {
        hex_append(pkt, "12001a01c8");
    } else {
        hex_append(pkt, "120032ea013006001248492b000000047c030000bfb7ad938bd0438d947b41e238808c008eb8886dc956cb72a4a94b41234e269a06c8a1dc75cc05137f2460fe35feb4199b637ce22b66cdfd921b3c8ed5b23ef2b139ed3992b3");
        hex_append(pkt, "5947d5572bb26568e91aadbbdf57557ea3d2d6f7575905c3156c1e602255a957e1f9f89b357bdd5d176c69431ac2a34e107b050ea01e82ab1697fa22b5d9515dd4af12bf56b0df350e5e2626b60508f0a46d93c3c7bb2c6344f7");
        hex_append(pkt, "af356e469c0b0140e619e5d7f562d683667890476e65ccb86ea6b48441eed76961b29ac2e7c8d4ccd55375d90231f10101a5ae4523020206a4d0c0");
    }
}

var g_av1_dec_off: kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_av1_wrk_off: kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_av1_rf_off:  kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_av1_wm_off:  kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_av1_lr_off:  kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_av1_dec_on:  kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_av1_wrk_on:  kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_av1_rf_on:   kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_av1_wm_on:   kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_av1_lr_on:   kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_av1_frm_off: kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };
var g_av1_frm_on:  kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };

fn test_av1_telemetry_and_invariance() {
    kometa_video::av1_init(g_av1_dec_off, g_av1_wrk_off, g_av1_rf_off, g_av1_wm_off, g_av1_lr_off);
    kometa_video::av1_init(g_av1_dec_on, g_av1_wrk_on, g_av1_rf_on, g_av1_wm_on, g_av1_lr_on);
    var telem_off = kometa_video::FrameTelemetry { enabled: false };
    var telem_on = kometa_video::FrameTelemetry { enabled: true };
    var pkt: u8[>..] = [];

    const EXP_CRC: u32[4] = [0xea0d5692, 0x314cdfae, 0xcd15205c, 0x65347fc6];
    for i in 4 {
        load_av1_pkt(i, pkt);
        assert(kometa_video::ok(kometa_video::av1_decode_packet_with_telemetry(
            g_av1_dec_off, g_av1_wrk_off, g_av1_rf_off, g_av1_wm_off, g_av1_lr_off, pkt[..], g_av1_frm_off, telem_off,
        )));
        assert(kometa_video::ok(kometa_video::av1_decode_packet_with_telemetry(
            g_av1_dec_on, g_av1_wrk_on, g_av1_rf_on, g_av1_wm_on, g_av1_lr_on, pkt[..], g_av1_frm_on, telem_on,
        )));
        assert(frame_yuv_crc32(g_av1_frm_off) == EXP_CRC[i]);
        assert(frame_yuv_crc32(g_av1_frm_on) == EXP_CRC[i]);
        assert(telem_off.cells.len == 0);
        assert(telem_on.coded_bytes == pkt.len);
        assert(telem_on.grid_cols == 4 && telem_on.grid_rows == 4 && telem_on.cells.len == 16);
        assert(telem_on.qp_min >= 0 && telem_on.qp_min <= telem_on.qp_avg && telem_on.qp_avg <= telem_on.qp_max);
        assert(telem_on.intra_blocks + telem_on.inter_blocks + telem_on.skip_blocks == 16);
        if i == 0 {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.Intra);
            assert(telem_on.intra_blocks == 16);
        } else if i == 1 || i == 3 {
            assert(telem_on.frame_type == kometa_video::CodecFrameType.Inter);
            assert(telem_on.inter_blocks + telem_on.skip_blocks > 0);
            if i == 1 { assert(has_nonzero_mv(telem_on)); }
        }
    }
}

var g_vp8_w:  kometa_video::Vp8Decoder   = kometa_video::Vp8Decoder { .. };
var g_vp9_w:  kometa_video::Vp9TileWork  = kometa_video::Vp9TileWork { .. };
var g_h264_w: kometa_video::H264Decoder  = kometa_video::H264Decoder { .. };
var g_dpb_w:  kometa_video::H264Dpb      = kometa_video::H264Dpb {};
var g_ctx_w:  kometa_video::H264FrameCtx = kometa_video::H264FrameCtx {};
var g_anim_w: kometa_tv::AnimCanvas      = kometa_tv::AnimCanvas {};

fn test_unified_video_decoder_telemetry() {
    var work = kometa_tv::VideoCodecWork {
        vp8:         g_vp8_w,
        vp9_work:    g_vp9_w,
        h264:        g_h264_w,
        h264_dpb:    g_dpb_w,
        h264_ctx:    g_ctx_w,
        av1_work:    g_av1_wrk_on,
        av1_rf:      g_av1_rf_on,
        av1_wm:      g_av1_wm_on,
        av1_lr:      g_av1_lr_on,
        anim_canvas: g_anim_w,
    };
    var dec = kometa_tv::VideoDecoder { .. };
    var frm = kometa_video::VideoFrame { .. };
    var telem = kometa_video::FrameTelemetry { enabled: true };
    var got = false;
    var pkt: u8[>..] = [];

    assert(kometa_video::ok(kometa_tv::video_decoder_init(dec, work, kometa_tv::VideoCodec.Vp8)));
    load_vp8_pkt(0, pkt);
    assert(kometa_video::ok(kometa_tv::decode_packet_with_telemetry(dec, work, pkt[..], frm, got, telem, 0, 33333)));
    assert(got && telem.frame_type == kometa_video::CodecFrameType.Intra && telem.coded_bytes == pkt.len);

    load_vp8_pkt(1, pkt);
    assert(kometa_video::ok(kometa_tv::decode_packet_with_telemetry(dec, work, pkt[..], frm, got, telem, 33333, 33333)));
    assert(got && telem.frame_type == kometa_video::CodecFrameType.Inter);
    assert(telem.inter_blocks + telem.skip_blocks == 4);

    load_vp8_pkt(2, pkt);
    assert(kometa_video::ok(kometa_tv::decode_packet_with_telemetry(dec, work, pkt[..], frm, got, telem, 66666, 33333)));
    assert(got && telem.frame_type == kometa_video::CodecFrameType.Inter);
    assert(telem.inter_blocks + telem.skip_blocks == 4);
}

fn main() {
    test_telemetry_helpers_and_bitrate_history();
    test_vp8_telemetry_and_invariance();
    test_vp9_telemetry_and_invariance();
    test_h264_telemetry_and_invariance();
    test_av1_telemetry_and_invariance();
    test_unified_video_decoder_telemetry();
    print("codec telemetry tests ok\n");
}
