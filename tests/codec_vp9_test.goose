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

fn frame_yuv_crc32_10(f: const kometa_video::VideoFrame&) -> u32 {
    var crc: u32 = 0xFFFFFFFF;
    crc = crc32_update(crc, f.y_data[..], f.y_stride, f.width * 2, f.height);
    crc = crc32_update(crc, f.u_data[..], f.uv_stride, f.chroma_width * 2, f.chroma_height);
    crc = crc32_update(crc, f.v_data[..], f.uv_stride, f.chroma_width * 2, f.chroma_height);
    return ~crc;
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

fn test_10bit_profile2_and_3_headers() {
    var dec = kometa_video::Vp9Decoder { .. };
    var work = kometa_video::Vp9TileWork { .. };
    var frm = kometa_video::VideoFrame { .. };
    kometa_video::vp9_init(dec, work);

    var ref_map:     i32[8]  = [-1; 8];
    var slot_w:      i32[10] = [0; 10];
    var slot_h:      i32[10] = [0; 10];
    var slot_ssx:    i32[10] = [1; 10];
    var slot_ssy:    i32[10] = [1; 10];
    var need_resync: bool    = true;
    var hdr = kometa_video::Vp9FrameHeader { .. };
    var fc = kometa_video::Vp9FrameContext { .. };
    var fctx: kometa_video::Vp9FrameContext[4] = [
        kometa_video::Vp9FrameContext { .. },
        kometa_video::Vp9FrameContext { .. },
        kometa_video::Vp9FrameContext { .. },
        kometa_video::Vp9FrameContext { .. },
    ];

    // Profile 2 (0b10_01_0_0_0 -> byte0 = 0x92: frame_marker=2, prof=2, show_ex=0, kf=0, show=1, err=0)
    // Sync code 49 83 42, ten_or_twelve=0, cs=0, cr=0 -> 0x00, w=32, h=32 -> valid header prefix
    // Reject 12-bit (ten_or_twelve_bit == 1) on Profile 2: flip bit 7 of byte 4 (0x00 -> 0x80)
    const P2_12BIT: u8[20] = [0x92, 0x49, 0x83, 0x42, 0x80, 0x00, 0xf8, 0x00, 0xfb, 0x00, 0x1c, 0x12, 0x0e, 0x0c, 0x16, 0x00, 0x00, 0x18, 0x60, 0x00];
    assert(!kometa_video::vp9_parse_uncompressed_header(
        hdr, P2_12BIT[..], ref_map[..], slot_w[..], slot_h[..], slot_ssx[..], slot_ssy[..], need_resync, fc, fctx[..],
    ));

    // Reject Profile 3 with 12-bit (bit 7 of byte 4 after sync = 1 -> 0x40 in shifted bit pos)
    // Profile 3 keyframe prefix: byte0 = 0xB1, byte1 = 0x24, byte2 = 0xC1, byte3 = 0xA1, byte4 = 0x02 (sync=49 83 42 shifted by 2 bits; ten_or_twelve is bit 5 of byte 4 = 0x20)
    const P3_12BIT: u8[20] = [0xb1, 0x24, 0xc1, 0xa1, 0x22, 0x00, 0x0f, 0x80, 0x0f, 0xb0, 0x01, 0xc1, 0x20, 0xe0, 0xc1, 0x60, 0x00, 0x01, 0x80, 0x60];
    assert(!kometa_video::vp9_parse_uncompressed_header(
        hdr, P3_12BIT[..], ref_map[..], slot_w[..], slot_h[..], slot_ssx[..], slot_ssy[..], need_resync, fc, fctx[..],
    ));

    // Reject Profile 3 with 4:2:0 subsampling (ssx=1, ssy=1): after ten_or_twelve(0), cs(000), cr(0), ssx=1, ssy=1 -> byte 4 bits [0..2] / byte 5 bit 7
    const P3_420_BAD: u8[20] = [0xb1, 0x24, 0xc1, 0xa1, 0x03, 0x00, 0x0f, 0x80, 0x0f, 0xb0, 0x01, 0xc1, 0x20, 0xe0, 0xc1, 0x60, 0x00, 0x01, 0x80, 0x60];
    assert(!kometa_video::vp9_parse_uncompressed_header(
        hdr, P3_420_BAD[..], ref_map[..], slot_w[..], slot_h[..], slot_ssx[..], slot_ssy[..], need_resync, fc, fctx[..],
    ));

    // Profile 2 4:2:0 10-bit decode (4 frames: keyframe + 3 inter frames)
    var pkt: u8[>..] = [];
    hex_append(pkt, "924983420000f800fb001c120e0c1600001860000022dbffff5d8c9bf5d05d7eaca4d55edc2a6d0ffc7eb542fe75a5d0d7fbfbc9e862a7f3a57cff3b73faf5cc97e002f28a72bda9275f524398cfef2e01f7ffff17489981051c9708261ddab9ca3e7045c69c5a46eaf2684ff456f1c7fc9987e02d7f58ca70fce3dd3807deb951e7b560b4250187efbe0db6b7eaf2b6cc398ee4a1abb756ba8addb9af67a887d8cb046e9fe874ae6ffa381b9d876ffda2f9be07ba1911f70784eb6f5d4622af467f238ef9cafd6cd3bc977de7d705ccf87ff17df26596bd982ab252addfc1a8bed8311f0a5e5425b24ff2975bae5193a6557974e19e0b76bdad3fa9f6058242dc0cd7be181ac4bd1c2f4283e04efd6ec31850eb0ce97a381312b9c0abf0aef83ddc1c244579066d2a95ef3f80bfa63dd774ca57fda35c98a75b2908a932b1f3ea06ceb14cdc8192f8ab48d89a651648838dee57e5455e5048b9048248918577f020808627e151d6186b0ae89fc8b27f0e36b823da12f3bf808ffa289d5d751affe1f749339a775b393376157919773ded07e668849b38907fcfb40608638291bae27d8f5b7c951cba90a82d6a71bdc77fc5ae7fae1cd77914b381970adaabe3f7bd167ee16b579e87ac2683ef19d68e77b4ab56c426abdad9c631de3ca57a9bd5a22fe240861a67e7ba18fbc62a2d040950d41116eb5bffca59ffb52c24a290ff8a0e9385c05f5f08ebf678f249ffb6decff07fd65276225ae47beb44e97bbe5be974710666e9deda7c7410541f231b4268f9fb62bd2b0de7ceea1897ca20b17d07d13d6d17d81831a3891e2cad77f22b590a1ea3758afdaf8e53982276f09a81b6749fde17615b8101213506f6c8be6047d3a766f8f7885b1438df521373511310b99a75e4e1e571846d0a9de156d19f1df8bee3531f1d1ec9996b630cd8c4b6da2655d19087aa8db7b6a32bb3c80e39afcac294bee14676ac9faf546e67894b5dda3739bd19d487c29337feecbf9c243fe4218ef7625544a9bbf7ebd2d11c96317e8fa0d71361bbfe0e23666ed3b1882b99fc8d0af8616ffe35ffb6fd11660ac285c514b3bffde5218e3cd3e3eb9e5269b91c278ac5d3beafde3c513b3a6590ccd813341f744a03cabd373d38643789daabcc642b1672fd0c905044ef954288f9538e96141e438ac8d8cf0fdaed809eec7ec10b8f9d29fe46eb560265df1ca49ce25cc2fbff8459939e64ebe28e1dd17e447661e77361a5ce6febc7fc0a04fcde7d3d0d913307c1d1ba866635b1608f9d846eb8d36fb00e447646662bba296719ec78de17cdb40a28e8759b70fd101bc69deff6d5468ba9e93f6fe6e74e83c82c947b79fbb100f92ed2f53fd9bab8c1ea1be75fb1e434ad2dc35f53fb4affd64ca97be6ff13ee7a7faef00f812231f0e3ef35ce47ffefa58a19663c132f1b9dfd50a73470a90da9ffeaaa5f35557514f73f94780ab7f4713852c0acfecfe23ddfb26007a41d6772ebd8af4a3218abff5640b7d0d057a45a498b1e135334ed5b8b0cc21b0680abaf44b5b2ecb45d01e05845815b07090295d454d4acf0d634db098e4b8ba3c6375be666bd14d843c98b69f48bc7e0ef8d5afab6a967c327c14444c38d03ff2f5bfedc62e7a5860dc82b45fdb1bf3baf7c316a07d7e63b46a5ef68f5b162e6ee77d44009d7a74fbc715b2100");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.hdr.profile == 2 && dec.hdr.bit_depth == 10);
    assert(frm.format == kometa_video::PixelFormat.Yuv420p10le && frm.bit_depth == 10 && frm.keyframe);
    assert(frame_yuv_crc32_10(frm) == 0xdd3f9820);

    pkt.clear();
    hex_append(pkt, "96004092f061240000781f62f62f5189ba8b757c6fd1e8bd7f4ff59f13f368ff55e9b147a40000007fd009783df37ff5404390ed3fb0aa077696e979d26744336c001c9c268a7cde7a2a8723214f1b6e0c89d0613fc0afabd2e84def723e74b6bc44718cda30e15546b9c817fbd3e14b74df048d4c7f1996191ea105cfe208ff1ff5cf47a8b7643fbf606199f4f81a08e77d56a6bffd7df5cbc7935103e984bda029f6385506b4e1c1ee8c62c51e9245415faa8c4763acea2dbfefe6eca625f793406508b9c233d9c68200be4195f29f1420cd6aa406e0c04ee001be56a92cac5fa5e638e8751ff0370dd3a98a8af37732e8db63b1af5fd55df774504235570d09c73602d64a340e22124fe8fb2d228b9845a51eac84e8c6539c8ecfeb7af88bb4f24a2f2ab915b08eda56576b5a86d04509076aea6424d9604b71bae1e27dfb807f6d8a59ccf42e43a0d02986832377837888849fa30f8abdf8ccbc2c4dd3834cd7bb0e7ce326af5940a1fee8d4769a39282c3f8755759c9cb1e402f3440404fc1841ba9ec264e9895d713ce7060ec3bc22631c17efa48d8eab48ecfeb7af88bb4f24a1eb1d0fc01fe8fd01644079ed524bb29f1bca1c321e715eef1825741f769deff7a9035cb4f5705e589bec25dbba75cc6997b027fee719f7f66f792449e30f888a7e0718128795ef8a926070437b3bd0997f91e75d4426ef11997a4133433ac4c12d43b3e1b5fce2c1dbe9ae8b37f3a1800d41704817d73ea8389e53d354d91d53ba5a224fb72e9ba9cbe5f962bb3ede28192de638b9c15cd4ca2000");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(!frm.keyframe && frm.format == kometa_video::PixelFormat.Yuv420p10le);
    assert(frame_yuv_crc32_10(frm) == 0xacdad6ad);

    pkt.clear();
    hex_append(pkt, "960040929c1847c0000832564a717f0000007fd003aa78386014f24539e055f2556337066e866a9888a661dbc11561f85a8af05874407bc04e1f379a721df45f2888383a383a727536142cf7bf3eb4c891adeb2e1ab7f2ba06bba5a504f79cd6de2c9fd0179f9d745b897bed8b9150c2e22d7647fcf4b95d9ccc78e6cb62e33e7abdc0d2f96e0a1e72cb87d022b082aecb2d78aec0c7825fdf89c1ac7c2bd9199bd43440f6fe3522e6147b202888f8a1f4f26cb4ec82606dca6c62a8c233ac6322ef00b5003ef399977a2cf66576ce701f9394141b779b0476c7c5668f746c971e310d952f5f572324beca0f37fe4ad0e0bbc7e0ed214b76138000");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32_10(frm) == 0x400cce77);

    pkt.clear();
    hex_append(pkt, "960040929c204900000423ef00007ed6693929087fbda425e115a25713e7309a7b5b85eb3ee1369eb9eeb9ff1fe4f55695fd011248da6d56b43a8d95c3c8610f54d30e1b15c3ef427bb6c554b2450d111250cef29556675d5f10438ce97e6d80c53a7021c4f8d8fdc40997bff8ae47281e39c0fa6b06ee227e0768bb8ec32b0d96def2ebb5ccb82114b4d11e6c0108adec966f3dbb049b0f9a1dbb03bfb05eefa0b2df04bae9593e87cc7001ea527a9ce13ecf689cfb0b26e4732aae3e86b7950e58a000");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32_10(frm) == 0x8f9935b1);

    // Profile 2 lossless 10-bit IWHT decode
    kometa_video::vp9_init(dec, work);
    pkt.clear();
    hex_append(pkt, "92498342000078007b001c120e0c00000010000066e5ffffff97f595f88b1ecce7f969d0dbfffffeb175fda623f7ff3fed475ffacebbfffd648ffc3607fffacfdf6aa57d79affffffffc9ae079e69bd3431ef87fb331ee307f346e6e3f6b71ebf9be3ef58fce0576b5ff381fffffffe9444c8e9da3d4e5ed71745e761ddfae646fafffed0fffffd983e37fffff8597ef835ffffff97b9a9f2dbaf3fa4ff906f7fca9c3fd9433fba4fffb4e99fdd27fef537fc49edfc7bdbc49cfbcccff1c1b7ffda2abf53b1f7c3ffc5280afe9bd69f9b37a7df067864fe5fee476eaea1a3ffff94bda224067a5cc53e8a1fefaf17f4d2dff513e213be2bad88a4d9a1fffffb05fa967b8127fa667f3be7f887079f7a5cfe72233eb7fe5d83f9720fdf34ff20ba75fffffc59ed0c3fffe9c813eb16fed91dff85abff9b09bd907f86683cd7afffffce890bfb7d5dfebe0befffc4002bf10021fc3d272defd22f2af4920ae2ffffffcb485d7fdc52b3e2766865cffb1dfa9ef7abbc5bfe08ce78bf16dffffffcd0329bf84c89f08e0f947ca710bfbc0ede5b691cb13e3e0fe100fc837fc14e2ff6913de71ff4831ffdd19dff8f5fbf745ff8952df43fd7fe2c5f9c73fbfc95bf8a857fc54fbf1effde296f784b7fece9eff106fffffc95843fb29fdfffec98efee8bffffecaafe5d68fba33bffbb02981d2f7ff803dcffe8cc15f97fe9fdf06785cfe5e02476f41a35fa17702e1dcfc489fa6ebf8adfe745ffeb18c95ffc97d97fdd414f4dcffed123a0f4b1063f6edef8d76ddf1d83ca599d87808c37fc25385b000");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.hdr.lossless && frm.format == kometa_video::PixelFormat.Yuv420p10le);
    assert(frame_yuv_crc32_10(frm) == 0x2ec2043f);

    // Profile 3 4:2:2 10-bit decode (keyframe + 2 inter frames)
    kometa_video::vp9_init(dec, work);
    pkt.clear();
    hex_append(pkt, "b124c1a102000f800fb001c120e0c1600001806000002f65ffffd0be5e38ea50279ff7fd3ef65387b89f4c4d8f3c21e420369d017cc66a93b468fe26b3fc4df8add80915a7e70a5af2bf36876da4b232239df304d6126e954d258afa961586a1ca8e01cccfa823d2de5fb63fffff10921b151d3cba4f368771a03c0717668e0c3288f33c81b35fb0552fbc0bfff3360e16a3b56e5fe3e6ffaf12d1fe0b551d10a642aaf51d1a321d2ae8ab983805485ef17bc8469a3d6cad6659850b0564c0f32fcd2d15449b8bb85216fcc2e6725ac551a009f9d15f75896dfc136c6f2fda47a41ffae841dca58e00469e5ded2b1c5f77491d281119ffa34777e7990f4aa5f3be96e3c5f9128d1c4dff43db380e6bec7f7b3626d0ebaa34394a507abf31a81a96a072efb187a5f5fda33f50b2954082b2c5d14b7e648cbc27df20cf806b2883c6ff6cb87703f921ea1fbc883772479610c17f7ab7fbac5cffa02278b9fc88f5a7bf6d10d7612fd6906539e066097b24fcbae57fccffffe34f82a0339408e5f5fa6f3679f8bdfafc41a938ea6724da88ae24723c0d0fed7dff48b56ae9a714348e3bd2de4e13de499137a45797a2ffc70ef83f87febeb39bbf4f213a7b9d656f016e5606ffd9922b889f6d279183ac9d9138c60dc1ecf5e980ac91d78c04a3f440fdf99117411a6c05acaa1d1cad6c03ef918de837c3eafe1feaea16fa4f9062839a899ce99c49e6e63b376c48554789523a99decc8fccdf0f148c337a214f7b0ac70804e37978550590a5885d026d49aa5cb4aa19004f7980acbef36c7b7261a742e23e037bd938a0d6948bf89a296f435ffadae71a7e9b1ae72a8b64dfffeedefc87c8ff44229ab71949b9da73545411944bebbc9e8929ad8ec1b96457ff422a6a6708af06c32ffffee05f454a2aa186b73c1a16937dc3fa61364c8683bcd2637dc02f4cc2c6923e58d16bd0e54f7d0661ef761ce4d12002e267379cb085f02f21eaffcba59aa41edc77fca125fc8c37bf86529fed9de77edbff75bacaa048b7b73f84b03952ebf6c98e3986a6b345da9d5e0925b867e5c98a3559fcfffa3a6571a7e93c0d0067fb244b08084b4d35b0a31f51ffff268d25abbc59769ae81376b68884f9603b014ff4cc4d807614a12701b8256d23af4962bffc4b805b34ffe680ec6302ff4b7c3a2d507a4cc92758e259a39abab189c15b7a4948b60c96eb54f2c3b27dc8c28fadf85e21fd19d2748c7a67f95f139755deb28c24d7e55158ec196db96261add233592f7e8dbb6742af8e49f6d99afb8c6c61283417ff79fde3a5a7ffd53f047b26fccc27765807e3ba22ae1badd74ed960bf27fb72ffff7fb1765f2c0f62f9bddb29aff9d9b81c0293eb77cf4f4ad4b7209af7d12ecb7ec806bf7d36bf909a5bd7be9e32480b3f1b83ef1acac7294ff55757a952ac8b3c0ed1ac36afff00ff884238a23e369acc17ed9b4cdc958504e2baca23c47ee6dfbe76339156e649b588b100583de23a75792293a45f9cff0af3e8b7735d4d53bf006f060405a90a11f7be6bac0c37fe2bde33504a626fe51ffff0fcfd878e85318d6f4f7845cc5dfb3d5414d7199ca6bbebd40231cf8a84427b727ffa6cf01522d4de7213fee8afe2063ded77e90e1ee02fbf8b7794e3369a98167a0c60a57cfc997ca857ed4cf9238eaf4ccf1f00769004e310f3f2e30d32f9dd2f98853804e0a90420");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.hdr.profile == 3 && dec.hdr.bit_depth == 10);
    assert(frm.format == kometa_video::PixelFormat.Yuv422p10le && frm.bit_depth == 10);
    assert(frame_yuv_crc32_10(frm) == 0x54bf9c55);

    pkt.clear();
    hex_append(pkt, "b30020494e0c2480000f807cb17b0fa8c4d760dddc3ef4f00de9332f074ef69351c3f866f271400000007fd08adf33346a1ccb61e054df860839778744a524525b794b8a50a44b488c355713985441db715035aedc99a264afde7225f64496b10b26021c05c58573f13e3b18ddbc7e74088952a58001601a6fa37c805dbac2893b2f76b920c8c5887b2ff8effef9248e36bb07cc166477220dfaf91cf4801d1a9404321f3d1276eafa61388aa1e188ea4fa0e74b626984bb1fe4d7e0ecd6b76a655b48120f49377fdbaca6a2a2cca9e841dbc00f3166b8372ba023d3a41697947d026b7af834a2a34d327a8bbb94617d0e5dc5ec05c780a8d9aee0470d16cb9c7c6df70f267e7c353a155f0bc1a1b13682a88c598139976077df7f5e1090511739a94f504c9ee687f05b485b90edca8902699be57c49ced9c4da1457278e9e8548358826313fd7632c3a7d9c668e85b3fef5318049e2a992b09452d1bd2ff6be4382e8518aa3a2b1c187bbe45304103eedbf46920ded53864c51c0cb4c8d24efcd477a6dbffdf76cca11459994dbcfea7856bb8e7bd38f2b18c75f8beaca0dfb6fc5247ab4c95a1c9bc7536061a0c2f64ee0631e3a54606a0272fa7597f0fb5c01e3c7d22f175fbc4a0ec4dc9a13162e5cc4a03b1b6873ef28f243e5d41366f73307fb9ca8130f8f787ea6dacddbc0384f03c1813fa2bd719403b1a8aeea80f7623ce130fa055d831c5ccfcecc30638f96ee840fd62d3955f0483cda753d61317bbeb5fababbacfff27770cdaf897142bbb496bc20d86f6fb95a69393bd7a802f85571b02329f039895c2062203a60aceadd15891375c6a61689d2957da0706387b62cdf796c67fb77064f542415cdd2668a0cedfe9457525c8d6f7c36035437098ba43306f246b0ed8bc7038d75161ac8b840");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32_10(frm) == 0x16a78779);

    pkt.clear();
    hex_append(pkt, "b30020494e0c23e000070039f47138fa027ded0130a4d570007fdabbfe2a3e948277556e6c4e27315812b54f2f6db84f7510211876a3ada2a2ef69e2e31f07d62ce53406842a38c91cbab3e9ca28a4d656e80d3b0806739f7e747d441fe41d060a7f024e9f2f6e26798282be08e5d661ef54350c6d70d262abccbd6660a34530e44c7bcff204ee6352af474582bd18db3ffa59bbf0877aecdde6b61db66771f3ead1aac3208f68ac124460cf07d87e5d9a79c750592043e4eed6929ba71be4040c4d34063137db1293b82cff1b67ee64b6c2e4b36ff1702dbcc46165aa2385d4d51ceb57695b945fcfa8e9b4ce0e4d912bb5979115ba2fca243ea3cf06b744727a3a9d7b160022f7ff0e6a70d7b056a7e9a92a43e39f700e73a1d52641e000da535511c900a2d8616c9f6570b2b69d224c2672fb8f8de95eccbe6cb14ceacedc4627e5249adbd3b9c9f95bc3ee20a9aa76f05e7cd7a5c025484c905aa4b46905186e1324170b172dc61ec7d02cc3c04031c62947f351ecf1386e3984db022977e164611009dc5316f06e967c97bbe025200d37045c5c7cd6d3937369eb43b2d0d9d9c03a4f92c386c5ed16d3403d2523e99f11469a9db1651298e38fbfa77986783ca10b01944a9196934fb4dfca65d15e47f3ce0697ae3544fb28085f44c20475e202e1f850db6000");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(frame_yuv_crc32_10(frm) == 0x0f716957);

    // Profile 3 4:4:4 10-bit decode
    kometa_video::vp9_init(dec, work);
    pkt.clear();
    hex_append(pkt, "b124c1a100000f800fb0c1c120e0c0f0001c003dd189bd1626f4989bd17ac14f5f6cf5deebffcfc3e64f00dd1c0f84f03defe97aa6e8e1375f7ef4ef69cc9b94de9ccccccdfbbeb99a0000777ffffff57cc5c76a19a9ebfffffffdc41b90f513eb7e67ffffffc184b6743d01e590b2fcf77bc35446ffe637b2fc8445f85d744bac5146154489854b93b3c86d2f508eda611a5390857cd47ecf14c17c175cca477b77cc5fce119fc09227c5e4e73b23b0c865ff222e51add4869c5465cee6292e9245b5b7c1fd54f8dd40f45fa6086cdf43f4dedfa6cfabc54ba8b5c5a5c7b3cc5068d524e622d2285207f29e7d278f88e4d96e50c1fcfc07bf8ffdb64f271bd0899ef2e38b00fb67fd50d51f76579efdc89506b11443aceb756e5f8f612a3471552a767aac3d8e295e6eebaef6a9ffce16af779bf200c8229a8263cef138d8108dfb7d11c54e5ff0163966d25b5891f114c84e9a7ed28a55cfbeb465fc1940195703ae9fd5ac6a2f4a4f31ffd7fb02a29397589381258c94e2ccfc71f537edd75084d90cc2d50881cbb1d594c7c9ea32d2b2d627a48e1194ebb6bf5b9beb75ba1bd262c1bd0215f6a98e784fa84ba123a72dd8715999e23d4557a444e2545545599be499ff18e3adb7b7d1780ee295344c4c90700da55c39deb3e779b08dcdc303d0baf9855e40c78c6d44a9465c55702399b9ed2db34d968f0006a0158a7a2a79811cc0e230ee5dc733045909191d115aa4329ef9ef0a08bac1241fb921e1a33f0727599379c74994ccfcf05a36c4b7676571599c539a56bb7a0c9c3fa07b58353d4ff51ce0e7c2a8a3ffdd0325f2d097b48f8aa0278c7e90694dc22cbbefac8e35a72b15034616e123a57f81c0338dce0f315a26a0e9f7135f3c6f2f40dd651b2b7be3f31bca8ce9b21535aa2a411f4b44e035da1df4c52786b9d66bed48e44975dc6924a897fbaa24cb9c58087ae00d414edbefa31d8f61743d1c7f579a636b872efc8900376fe092c9373505fe3bf40f9409b6d884fe1183448db1ab50922f6a0cf489b0702e1e5dd0ef2792de41d90b11858bad4aa4d857e753742c8721597ecb8f824ec0469da63bec22bbee76a0eabf1be1b58b4d7f6824430d15a43e05960bfd0fddb74ff96e5a77796a372c01feded35829e30c23e41fb8f75b9c38aeaee622dd07f2f90e19f9baf560c18ade26a2e81ffe88f3396d69aec4be082085ed0ae452cea7a1e5fb485543b2100e703fb389e4f15b7d0d0c5295704c3f0d9ade6eae5976e39e48729c8a9ffe1bb11b509f54e8cb0133333ed721e6139853fa98b5502daf86c6e65651ebfbb9668f42766e5cc15ddc1dda2ffd7fb9b91ffd53ffc97d8a3c780d9f15fd11cf1580085ca5dbb0e1b77add7ff3c4dbf1d79f34fbef6e635d049332a19afde8bf20fa57728277f609de0077dffff40fea70facffd3378cb75321fd1575636dc3f027f952c5ef236d1d6e5d6c90e96011ab74275125ad07ca35fa2df81d76ff6bd1c8497d399fb1d5dff49a6972a7c919ffe93f5b691ffa83008f50eb084cf88ffff7f4df61593a487ec450f416e3a3915909870d26cb0a2fdc40fdb447a9b736fb36649d3ddce9d5e8629fd4db4abd41513d1f7641ad4f6760e84b3f776fea4ce618d096a728c6253bef1920369a8c3975d289b9a8014e741ec229203078e9e665391478f216156bca1e869af588ca715db744463ef2f762621f41922fc050561333833aa814c89daf78e7bf760f6304dbbe47dceff6ddc1ffa60afff71b2c19df7783b05d3b2b9289b678f788b03b9884d4376fb87da7b82c20658f8da46f553e77fd7f3e88354d0c4a8008d6c0beb9dbd3bf08bf31b4a26f0a37738eaab776c6a32a14a0a64ef2d2c64f5e4717625e463abcf2f3d2310e77a14c3ecaf7c5e9c8be167575167fbf8805fa1696c76062659345541683625aa842f4b59e8c30191592b4f5bbdc9bf6f35f6931c09e2f91eae64928cf52f9796509922228739dbdfbda57f5498c15fe5c12f28d7bf48c53780c856c5b0b13da5769a39c8cb6b4d8453d066e017060173730d47483f6b40f5bd8b3e5b00c7989f48a9ac9e64bb18e240e79e9af0b01679a176c9b5fd43933b3d3b671ee8a4a65f4bf77c3ca77fce0d7e12a573dd62d4d014b1a8c8078d993a2b4ebc023154b13f31901323e01231f2ee340c7f3d0394b42bffa78dfe16d08a5effb88623458a37b787362f0cc18f72abba681ee365d17c8f8e7f89c2831f52d0be154322de8c8d5911fd63b143370f94b64ab1fbdfa6eeb5b884e18f8eda92e6c258aff303a32634e8679a6f5ff619e7468e9fa65df39a832144236334286177caf485094be515f15c3c171733af350b04e150f7f97ef3ea922b034b43b7b4aa7373eade4f4896f6cb8e182d9ae669d9fa01e0");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.hdr.profile == 3 && dec.hdr.bit_depth == 10);
    assert(frm.format == kometa_video::PixelFormat.Yuv444p10le && frm.bit_depth == 10);
    assert(frame_yuv_crc32_10(frm) == 0xa6381aa9);

    // Profile 3 4:4:4 RGB (CS_RGB=7, full range) 10-bit decode
    kometa_video::vp9_init(dec, work);
    pkt.clear();
    hex_append(pkt, "b124c1a138003c003d820e0907060c00000820007b88d5ffffffa01e29ff8a7e61f68f53e3ff7a7ea7e5ac573ffffffe807870ffffffdfc454c851c7fffef9418f276ffedebf6ba77ffcd541519ff284a2521ffffe4048be491bffc20a67f2ddc2e7ff8408d17be8a8f7ffffb020c793b7fffef9418f276ff8c768432effff2154609ff97a00c9d0ffff21545f253eff28ca105c30705ca222e4eb3b022ffd0ea1ed208a7b97ffd216f8858fa84a0453d725a33f9c7fee32dedd39bd41389d6ca4433a36ffc98b62874f70f17ffe75431925f00f16b2f9b9b245b940");
    assert(kometa_video::ok(kometa_video::vp9_decode_packet(dec, work, pkt[..], frm)));
    assert(dec.hdr.profile == 3 && dec.hdr.bit_depth == 10);
    assert(dec.hdr.color_space == 7 && dec.hdr.color_range == 1);
    assert(frm.format == kometa_video::PixelFormat.Yuv444p10le && frm.bit_depth == 10);
    assert(frame_yuv_crc32_10(frm) == 0x639d9234);
}

fn test_10bit_predict_u16() {
    var buf: u16[16 * 16] = [0; 256];
    kometa_video::vp9_predict_intra_block_u16(
        buf[..], 16 + 1, 16, 0, 0, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_DC_PRED, false, false, false, 10,
    );
    assert(buf[17] == 512 && buf[16 * 4 + 4] == 512);

    // TM clamping to [0, 1023]
    buf[0] = 200;
    for i in 1..5 { buf[i] = 1000; }
    buf[16] = 900;
    buf[32] = 0;
    buf[48] = 50;
    buf[64] = 200;
    buf[1] = 1000;
    buf[2] = 50;
    kometa_video::vp9_predict_intra_block_u16(
        buf[..], 17, 16, 1, 1, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_TM_PRED, true, true, false, 10,
    );
    assert(buf[17] == 1023 && buf[34] == 0 && buf[49] == 850);

    // Missing border defaults: above = 511, left = 513
    kometa_video::vp9_predict_intra_block_u16(
        buf[..], 17, 16, 1, 0, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_V_PRED, false, true, false, 10,
    );
    assert(buf[17] == 511);
    kometa_video::vp9_predict_intra_block_u16(
        buf[..], 17, 16, 0, 1, 16, 16, kometa_video::VP9_TX_4X4, kometa_video::VP9_H_PRED, true, false, false, 10,
    );
    assert(buf[17] == 513);
}

fn test_10bit_transform_u16() {
    var plane: u16[16] = [10; 16];
    var inp:   i32[16] = [0; 16];
    // 65536 exceeds 16-bit intermediate wrap if vp9_wrap16 were used; 10-bit keeps 18-bit range and clips to 1023.
    inp[0] = 65536;
    kometa_video::vp9_inv_txfm_add_u16(plane[..], 0, 4, inp[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, false, 1, 10);
    assert(plane[0] == 1023 && plane[15] == 1023);

    for i in 16 { plane[i] = 100; }
    inp[0] = -65536;
    kometa_video::vp9_inv_txfm_add_u16(plane[..], 0, 4, inp[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, false, 1, 10);
    assert(plane[0] == 0 && plane[15] == 0);

    for i in 16 { plane[i] = 500; }
    inp[0] = 8192;
    kometa_video::vp9_inv_txfm_add_u16(plane[..], 0, 4, inp[..], kometa_video::VP9_TX_4X4, kometa_video::VP9_DCT_DCT, true, 1, 10);
    assert(plane[0] == 1012 && plane[15] == 1012);
}

fn test_10bit_loopfilter_u16() {
    var hdr = kometa_video::Vp9FrameHeader {
        profile:       2, bit_depth: 10, width: 16, height: 16, mi_cols: 2, mi_rows: 2,
        subsampling_x: 1, subsampling_y: 1,
    };
    hdr.lf.filter_level = 16;
    var lfi = kometa_video::Vp9LfInfo { .. };
    var mi_grid: i32[4] = [0, 1, 0, 1];
    var mi_pool: kometa_video::Vp9ModeInfo[2] = [
        kometa_video::Vp9ModeInfo { sb_type: kometa_video::VP9_BS_8X16, tx_size: kometa_video::VP9_TX_8X8, mode: kometa_video::VP9_DC_PRED },
        kometa_video::Vp9ModeInfo { sb_type: kometa_video::VP9_BS_8X16, tx_size: kometa_video::VP9_TX_8X8, mode: kometa_video::VP9_DC_PRED },
    ];
    var y_buf: u16[16 * 16] = [500; 256];
    var u_buf: u16[8 * 8]   = [512; 64];
    var v_buf: u16[8 * 8]   = [512; 64];
    // Step of 36 across x=8 edge: 2*36=72 <= mblim<<2 (208) in 10-bit, whereas 72 > 52 would skip in 8-bit.
    for r in 16 {
        for c in 8..16 { y_buf[r * 16 + c] = 536; }
    }
    kometa_video::vp9_loop_filter_frame_u16(hdr, lfi, mi_grid[..], 2, mi_pool[..], y_buf[..], 16, u_buf[..], v_buf[..], 8);
    assert(y_buf[7] > 500 && y_buf[8] < 536 && y_buf[7] <= 1023 && y_buf[8] <= 1023);
}

fn main() {
    test_decode_clip_and_crc();
    test_error_paths();
    test_show_existing_frame_slot_mapping();
    test_show_existing_frame_pool_slot8();
    test_10bit_profile2_and_3_headers();
    test_10bit_predict_u16();
    test_10bit_transform_u16();
    test_10bit_loopfilter_u16();
    print("codec vp9 tests ok\n");
}
