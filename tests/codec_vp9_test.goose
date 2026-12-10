// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp9 tests ok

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

fn load_pkt0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "824983420001f001f60838241c18420001b03f62f5be9b146917aee89ebf747a61314712f12ccf2de13d4500007ef17e702ba647a9927a51e30e474e60c3ff435efe47121effd367bfd130186d6a8837e9865f528355ac9f4cde539b92564e5289b055d36f88bdf8810e07c65de99cd105689e31439b84c7a506bbc149f0f1eaf9a806598309a4ecdb4755ce1bfe9ac0727ac36c7e1611924ffb98661554926e8b59de2793eeee3b20642bf03db85a6de7a84255e13a82a8bf168b301bdcaf5cdf1b672c501f183d2802ed05d6f7bf46fbff3cdf56a97aab7f58ff8c87fd4a265401ebeffff2c1172e5ade28eafe5a6dd5c502a165e5002633a3ae8703e36f7def4dff3bfbae9e8c8b5f672112acbf2a229722e14ec121ebfb2708b7b1cd7256809b3719376834393e17656e93cbf7fe54dcd5d8cb5206cf2ec6eb16db5399c4107851983ace9de12e36f9f7d3467d1c0279c4e3f08477c35765518c1477c3d978612a0cd8b73f6fd48fed515090875fdc48713031f23cfe8ae50777f78de69dbf85b41db0d7a0e25a3dbeb56685d577ad796d17a9f639bed3f470cc6be89d0d0894db8555407ba2bc7e7e1f43d47bd3fc7932c0419354fa2b05038792bc32e830a41264fed63febd4da026f94d6a0ddb4a782956b4768be6b440c27b13b087ad3e02fed8f5792a97cd7d03982767b6a031e144cc184531b21fe8ce50522f59a9c139403053a4653ec61400b0e13319c31d34081052631b51c1bcd3841bc9693444557e15e981b231121e94220");
}

fn load_pkt1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "860040929c10494000032000004340");
}

fn load_pkt2(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "860040929c084ac000032000007fdb9cae760858e17ffffcd21a6a35f70efe3b9b363c6e710491e65e0fb50dfcaf7ee92acbf0814f57838d3081a40312e0");
}

fn load_pkt3(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "860040929c2849c0000300000078f1d98479c8ab1146d75025ffff95b41bf0b474629c6c2785ca9909c3bffe9ecfc8eb68f40df6668ef445296c67af1c7634eeef7fa9feaa15e711bec5bf1b265d03820cde60");
}

fn test_decode_clip_and_crc() {
    var dec = kometa_video::Vp9Decoder { .. };
    var work = kometa_video::Vp9TileWork { .. };
    var frm = kometa_video::VideoFrame { .. };
    kometa_video::vp9_init(dec, work);

    var pkt: u8[>..] = [];
    load_pkt0(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.last_shown && frm.keyframe && frm.width == 32 && frm.height == 32);
    assert(frame_yuv_crc32(frm) == 0x289c1a3c);

    load_pkt1(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.last_shown && !frm.keyframe && frame_yuv_crc32(frm) == 0x289c1a3c);

    load_pkt2(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.last_shown && !frm.keyframe && frame_yuv_crc32(frm) == 0x3adf27f5);

    load_pkt3(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.last_shown && !frm.keyframe && frame_yuv_crc32(frm) == 0x32bec3b6);
    assert(dec.frame_cnt == 4);

    // Re-init clears state and cleanly decodes keyframe again
    kometa_video::vp9_init(dec, work);
    load_pkt0(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32(frm) == 0x289c1a3c);
}

fn test_error_paths() {
    var dec = kometa_video::Vp9Decoder { .. };
    var work = kometa_video::Vp9TileWork { .. };
    var frm = kometa_video::VideoFrame { .. };
    kometa_video::vp9_init(dec, work);

    const EMPTY: u8[0] = [];
    assert(!kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, EMPTY[..], frm)));

    var bad: u8[>..] = [0x82, 0x00, 0x00, 0x00, 0x00];
    assert(kometa_video::vp9_decode_packet(dec, work, bad[..], frm) == kometa_video::VideoError.InvalidHeader);

    // Inter packet before any keyframe must fail cleanly
    load_pkt1(bad);
    assert(!kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, bad[..], frm)));

    // Truncated keyframe header/payload returns an error
    load_pkt0(bad);
    let trunc = bad[0..12];
    assert(!kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, trunc, frm)));

    // Invalid show_existing_frame on empty DPB returns error
    const SHOW0: u8[1] = [0x88];
    assert(!kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, SHOW0[..], frm)));
}

fn load_pkt_with_refresh(pkt: u8[>..]&, kind: i32, refresh_flags: u8) {
    if kind == 1 {
        load_pkt1(pkt);
    } else if kind == 2 {
        load_pkt2(pkt);
    } else {
        load_pkt3(pkt);
    }
    pkt[1] = (pkt[1] & 0xC0) | (refresh_flags >> 2);
    pkt[2] = (pkt[2] & 0x3F) | ((refresh_flags & 0x03) << 6);
}

fn test_show_existing_frame_slot_mapping() {
    var dec = kometa_video::Vp9Decoder { .. };
    var work = kometa_video::Vp9TileWork { .. };
    var frm = kometa_video::VideoFrame { .. };
    kometa_video::vp9_init(dec, work);

    var pkt: u8[>..] = [];
    load_pkt0(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32(frm) == 0x289c1a3c);

    // Re-show keyframe slot 0 via show_existing_frame(map_idx=0), then decode inter frames
    const SHOW_MAP0: u8[1] = [0x88];
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, SHOW_MAP0[..], frm)));
    assert(dec.last_shown && frm.keyframe && dec.hdr.frame_to_show_idx == 0);
    assert(frame_yuv_crc32(frm) == 0x289c1a3c);
    assert(dec.frame_cnt == 2);

    load_pkt1(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32(frm) == 0x289c1a3c);

    load_pkt2(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32(frm) == 0x3adf27f5);

    // map_idx=0 now holds slot_idx=2 (slot_idx != map_idx); old double-indexing read map[2]==0!
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, SHOW_MAP0[..], frm)));
    assert(dec.last_shown && !frm.keyframe && dec.hdr.frame_to_show_idx == 2);
    assert(frame_yuv_crc32(frm) == 0x3adf27f5);

    // map_idx=1 still points to keyframe slot 0
    const SHOW_MAP1: u8[1] = [0x89];
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, SHOW_MAP1[..], frm)));
    assert(dec.last_shown && frm.keyframe && dec.hdr.frame_to_show_idx == 0);
    assert(frame_yuv_crc32(frm) == 0x289c1a3c);

    // Subsequent inter frame still sees intact last_* state and matches expected CRC
    load_pkt3(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.last_shown && !frm.keyframe && frame_yuv_crc32(frm) == 0x32bec3b6);
}

fn test_show_existing_frame_pool_slot8() {
    var dec = kometa_video::Vp9Decoder { .. };
    var work = kometa_video::Vp9TileWork { .. };
    var frm = kometa_video::VideoFrame { .. };
    kometa_video::vp9_init(dec, work);

    var pkt: u8[>..] = [];
    load_pkt0(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));

    // Populate slots 1..6 via map entries 1..6 while leaving map[0]=0 and map[7]=0
    for i in 6 {
        let bit = (1 << (i + 1)) as! u8;
        load_pkt_with_refresh(pkt, 1, bit);
        assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    }
    // pkt2 lands in slot 7 and updates map[0] = 7 (ref_frame_map = [7,1,2,3,4,5,6,0])
    load_pkt2(pkt);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32(frm) == 0x3adf27f5);

    // Slots 0..7 are all occupied; pkt3 lands in DPB pool slot 8 and updates map[7] = 8
    load_pkt_with_refresh(pkt, 3, 0x80);
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32(frm) == 0x32bec3b6);
    assert(dec.ref_frame_map[7] == 8);

    // show_existing_frame(map_idx=7) resolves to hdr.frame_to_show_idx == 8
    const SHOW_MAP7: u8[1] = [0x8F];
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, SHOW_MAP7[..], frm)));
    assert(dec.last_shown && !frm.keyframe && dec.hdr.frame_to_show_idx == 8);
    assert(frame_yuv_crc32(frm) == 0x32bec3b6);
}

fn main() {
    test_decode_clip_and_crc();
    test_error_paths();
    test_show_existing_frame_slot_mapping();
    test_show_existing_frame_pool_slot8();
    print("codec vp9 tests ok\n");
}
