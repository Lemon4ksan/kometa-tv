// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: player tests ok

import std;
import kometa_tv from "..";

var g_vp8:         kometa_video::Vp8Decoder     = kometa_video::Vp8Decoder { .. };
var g_vp9_work:    kometa_video::Vp9TileWork    = kometa_video::Vp9TileWork { .. };
var g_h264:        kometa_video::H264Decoder    = kometa_video::H264Decoder { .. };
var g_dpb:         kometa_video::H264Dpb        = kometa_video::H264Dpb {};
var g_ctx:         kometa_video::H264FrameCtx   = kometa_video::H264FrameCtx {};
var g_av1_work:    kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_av1_rf:      kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_av1_wm:      kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_av1_lr:      kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_anim_canvas: kometa_tv::AnimCanvas        = kometa_tv::AnimCanvas {};
var g_frm:         kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };

fn make_work() -> kometa_tv::VideoCodecWork {
    return kometa_tv::VideoCodecWork {
        vp8:         g_vp8,
        vp9_work:    g_vp9_work,
        h264:        g_h264,
        h264_dpb:    g_dpb,
        h264_ctx:    g_ctx,
        av1_work:    g_av1_work,
        av1_rf:      g_av1_rf,
        av1_wm:      g_av1_wm,
        av1_lr:      g_av1_lr,
        anim_canvas: g_anim_canvas,
    };
}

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

fn push_be16(out: u8[>..]&, v: u16) {
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push((v & 0xFF) as! u8);
}

fn push_be32(out: u8[>..]&, v: u32) {
    out.push(((v >> 24) & 0xFF) as! u8);
    out.push(((v >> 16) & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push((v & 0xFF) as! u8);
}

fn push_be64(out: u8[>..]&, v: u64) {
    push_be32(out, (v >> 32) as! u32);
    push_be32(out, (v & 0xFFFF_FFFF) as! u32);
}

fn push_le16(out: u8[>..]&, v: u16) {
    out.push((v & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
}

fn push_le32(out: u8[>..]&, v: u32) {
    out.push((v & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push(((v >> 16) & 0xFF) as! u8);
    out.push(((v >> 24) & 0xFF) as! u8);
}

fn push_le64(out: u8[>..]&, v: u64) {
    push_le32(out, (v & 0xFFFF_FFFF) as! u32);
    push_le32(out, (v >> 32) as! u32);
}
fn load_vp8_kf(pkt: u8[>..]&) {
    pkt.clear();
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
}

fn load_vp9_pkt(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "824983420001f001f60838241c18420001b03f62f5be9b146917aee89ebf747a61314712f12ccf2de13d4500007ef17e702ba647a9927a51e30e474e60c3ff435efe47121effd367bfd130186d6a8837e9865f528355ac9f4cde539b92564e5289b055d36f88bdf8810e07c65de99cd105689e31439b84c7a506bbc149f0f1eaf9a806598309a4ecdb4755ce1bfe9ac0727ac36c7e1611924ffb98661554926e8b59de2793eeee3b20642bf03db85a6de7a84255e13a82a8bf168b301bdcaf5cdf1b672c501f183d2802ed05d6f7bf46fbff3cdf56a97aab7f58ff8c87fd4a265401ebeffff2c1172e5ade28eafe5a6dd5c502a165e5002633a3ae8703e36f7def4dff3bfbae9e8c8b5f672112acbf2a229722e14ec121ebfb2708b7b1cd7256809b3719376834393e17656e93cbf7fe54dcd5d8cb5206cf2ec6eb16db5399c4107851983ace9de12e36f9f7d3467d1c0279c4e3f08477c35765518c1477c3d978612a0cd8b73f6fd48fed515090875fdc48713031f23cfe8ae50777f78de69dbf85b41db0d7a0e25a3dbeb56685d577ad796d17a9f639bed3f470cc6be89d0d0894db8555407ba2bc7e7e1f43d47bd3fc7932c0419354fa2b05038792bc32e830a41264fed63febd4da026f94d6a0ddb4a782956b4768be6b440c27b13b087ad3e02fed8f5792a97cd7d03982767b6a031e144cc184531b21fe8ce50522f59a9c139403053a4653ec61400b0e13319c31d34081052631b51c1bcd3841bc9693444557e15e981b231121e94220");
    } else if idx == 1 {
        hex_append(pkt, "860040929c10494000032000004340");
    } else if idx == 2 {
        hex_append(pkt, "860040929c084ac000032000007fdb9cae760858e17ffffcd21a6a35f70efe3b9b363c6e710491e65e0fb50dfcaf7ee92acbf0814f57838d3081a40312e0");
    } else {
        hex_append(pkt, "860040929c2849c0000300000078f1d98479c8ab1146d75025ffff95b41bf0b474629c6c2785ca9909c3bffe9ecfc8eb68f40df6668ef445296c67af1c7634eeef7fa9feaa15e711bec5bf1b265d03820cde60");
    }
}

fn load_av1_mono(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "12000a090000000227fe6d7c953280021000890104082c80cf0b34ffc7c93f96967910a5c71dd4d4856ecbebeb78061dd448e147423184463533653ef06c1221f1b63a086a2282ad990e0b4b29ef8bedfce0da3ec0ffe9306d5e");
        hex_append(pkt, "4c53801a99b8c9ede4037b34f187cc1b8a2dae14246bdc3c68bf2876fe37efe403c7b98222cd9924ab32a84a876f572611f87e1a6933bb7503fd22cb0531c04ba13337dd26f71625cc47283d54c432a4b6f6e74cdb6ee7635b1d");
        hex_append(pkt, "da0dceed2de819407275be984eaa116f65dfc3a64929c30bb99d9e249a800185cece13e539a95566a3feece9c31f40925fa0779dd17dad18440fa55ea9e36d7c0f1e44ebefbee9e07bbe6a64d5c325b1d9b5c6d6bb56feff2260");
        hex_append(pkt, "e8f8");
    } else if idx == 1 {
        hex_append(pkt, "120032643003c080000046b00208092ea000d05bd56acb63771379bbbb226d0f4253348feab7228402cc644910fabf7d06c74f5a7df06a06e18ee55e63e5c30c30f6cff41432e4fe716eba610ac3cd437a652b2417d70f98c1a2");
        hex_append(pkt, "851884fdb7f052d2ce41342fe364");
    } else {
        hex_append(pkt, "1200327c30040104000046b00208092ea000d08490ad04e72e15146b830c62ddb76760713b328be490241ef3ea8d24c042d004d8023cadc71b8ca9be33d69b50c32e73856b8111b02f1f1835007abfb89f1de7cbe906607c36a8");
        hex_append(pkt, "927e449468807654e5a88d053f159b29913f72be20e389b253cdc4f6d53c75dd27cc0d77c840");
    }
}

fn load_av1_10bit(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "12000a0a000000019ff9b5f28080320e10009d8000020000000057b6ce2b");
}
fn load_h264_b_au(idx: i64, pkt: u8[>..]&) {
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

fn ivf_write_hdr(out: u8[>..]&, fourcc: const u8[:], w: u16, h: u16, den: u32, num: u32, cnt: u32) {
    out.append("DKIF");
    push_le16(out, 0);
    push_le16(out, 32);
    out.append(fourcc[0..4]);
    push_le16(out, w);
    push_le16(out, h);
    push_le32(out, den);
    push_le32(out, num);
    push_le32(out, cnt);
    push_le32(out, 0);
}

fn ivf_write_pkt(out: u8[>..]&, pts_ticks: u64, payload: const u8[:]) {
    push_le32(out, payload.len as! u32);
    push_le64(out, pts_ticks);
    out.append(payload);
}

fn ebml_push_id(out: u8[>..]&, id: u32) {
    if id > 0xFF_FFFF { out.push(((id >> 24) & 0xFF) as! u8); }
    if id > 0xFFFF { out.push(((id >> 16) & 0xFF) as! u8); }
    if id > 0xFF { out.push(((id >> 8) & 0xFF) as! u8); }
    out.push((id & 0xFF) as! u8);
}

fn ebml_write_elem(out: u8[>..]&, id: u32, body: const u8[:]) {
    ebml_push_id(out, id);
    let sz: u64 = body.len as! u64;
    if sz < 127 {
        out.push((0x80 | sz) as! u8);
    } else {
        out.push((0x40 | ((sz >> 8) & 0x3F)) as! u8);
        out.push((sz & 0xFF) as! u8);
    }
    out.append(body);
}

fn ebml_write_u8(out: u8[>..]&, id: u32, v: u8) {
    var b: u8[>..] = [];
    b.push(v);
    ebml_write_elem(out, id, b[..]);
}

fn ebml_write_u16_be(out: u8[>..]&, id: u32, v: u16) {
    var b: u8[>..] = [];
    push_be16(b, v);
    ebml_write_elem(out, id, b[..]);
}

fn ebml_write_simple_block(out: u8[>..]&, track: u8, rel_tc: i16, keyframe: bool, pay: const u8[:]) {
    var blk: u8[>..] = [];
    blk.push(0x80 | track);
    let r = rel_tc as! u16;
    push_be16(blk, r);
    blk.push(if keyframe { 0x80 } else { 0x00 });
    blk.append(pay);
    ebml_write_elem(out, 0xA3, blk[..]);
}
fn build_av1_webm_clip(out: u8[>..]&) {
    out.clear();
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "webm");
    ebml_write_elem(out, 0x1A45DFA3, ebml_body[..]);

    ebml_push_id(out, 0x18538067);
    out.push(0xFF); // unknown-size Segment

    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);
    ebml_write_elem(out, 0x1549A966, info_body[..]);

    var p0: u8[>..] = [];
    load_av1_mono(0, p0);
    // Build full 15-byte av1C (`81 00 0C 00` + 11-byte OBU_SEQ_HDR = p0[2..13]) and omit SEQ_HDR in Cluster frame 0.
    var av1c: u8[>..] = [0x81, 0x00, 0x0C, 0x00];
    av1c.append(p0[2..13]);

    var vid_box: u8[>..] = [];
    ebml_write_u16_be(vid_box, 0xB0, 32);
    ebml_write_u16_be(vid_box, 0xBA, 32);
    var t1: u8[>..] = [];
    ebml_write_u8(t1, 0xD7, 1);
    ebml_write_u8(t1, 0x83, 1);
    ebml_write_elem(t1, 0x86, "V_AV1");
    ebml_write_elem(t1, 0x63A2, av1c[..]);
    ebml_write_elem(t1, 0xE0, vid_box[..]);
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);
    ebml_write_elem(out, 0x1654AE6B, tracks[..]);

    var c1: u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    ebml_write_simple_block(c1, 1, 0, true, p0[13..p0.len]);
    var p1: u8[>..] = [];
    load_av1_mono(1, p1);
    ebml_write_simple_block(c1, 1, 40, false, p1[..]);
    ebml_write_elem(out, 0x1F43B675, c1[..]);

    var c2: u8[>..] = [];
    ebml_write_u8(c2, 0xE7, 80);
    var p2: u8[>..] = [];
    load_av1_mono(2, p2);
    ebml_write_simple_block(c2, 1, 0, false, p2[..]);
    ebml_write_elem(out, 0x1F43B675, c2[..]);
}

fn push_box(out: u8[>..]&, tag: const u8[:], body: const u8[:]) {
    let sz: u32 = (8 + body.len) as! u32;
    push_be32(out, sz);
    out.append(tag[0..4]);
    out.append(body);
}

fn push_visual_entry_prefix(entry: u8[>..]&, w: u16, h: u16) {
    for _ in 6 { entry.push(0); }
    push_be16(entry, 1);
    for _ in 16 { entry.push(0); }
    push_be16(entry, w);
    push_be16(entry, h);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0);
    push_be16(entry, 1);
    for _ in 32 { entry.push(0); }
    push_be16(entry, 24);
    push_be16(entry, 0xFFFF);
}

fn build_av1_fmp4_init(out: u8[>..]&) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("iso5");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);

    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, 1);
    var mdhd: u8[>..] = [];
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 1000);
    push_be32(mdhd, 120);
    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append("vide");

    var av01_body: u8[>..] = [];
    push_visual_entry_prefix(av01_body, 32, 32);
    const AV1C_EMPTY: u8[4] = [0x81, 0x00, 0x0C, 0x00];
    push_box(av01_body, "av1C", AV1C_EMPTY[..]);
    var av01: u8[>..] = [];
    push_box(av01, "av01", av01_body[..]);
    var stsd: u8[>..] = [];
    push_be32(stsd, 0);
    push_be32(stsd, 1);
    stsd.append(av01[..]);
    var stbl: u8[>..] = [];
    push_box(stbl, "stsd", stsd[..]);
    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);
    var mdia: u8[>..] = [];
    push_box(mdia, "mdhd", mdhd[..]);
    push_box(mdia, "hdlr", hdlr[..]);
    push_box(mdia, "minf", minf[..]);
    var trak: u8[>..] = [];
    push_box(trak, "tkhd", tkhd[..]);
    push_box(trak, "mdia", mdia[..]);

    var trex: u8[>..] = [];
    push_be32(trex, 0);
    push_be32(trex, 1);
    push_be32(trex, 1);
    push_be32(trex, 40);
    push_be32(trex, 0);
    push_be32(trex, 0x00010000);
    var mvex: u8[>..] = [];
    push_box(mvex, "trex", trex[..]);

    var moov: u8[>..] = [];
    push_box(moov, "trak", trak[..]);
    push_box(moov, "mvex", mvex[..]);
    push_box(out, "moov", moov[..]);
}
fn append_fmp4_frag_1(out: u8[>..]&, tfdt_ts: u64, keyframe: bool, sample: const u8[:]) {
    var tfhd: u8[>..] = [];
    push_be32(tfhd, 0x020000);
    push_be32(tfhd, 1);

    var tfdt: u8[>..] = [];
    push_be32(tfdt, 0x01000000);
    push_be64(tfdt, tfdt_ts);

    var trun: u8[>..] = [];
    push_be32(trun, 0x000605);
    push_be32(trun, 1);
    push_be32(trun, 0);
    push_be32(trun, if keyframe { 0x02000000 } else { 0x01010000 });
    push_be32(trun, sample.len as! u32);
    push_be32(trun, 0);

    var traf: u8[>..] = [];
    push_box(traf, "tfhd", tfhd[..]);
    push_box(traf, "tfdt", tfdt[..]);
    let trun_in_traf_off = traf.len;
    push_box(traf, "trun", trun[..]);

    var moof_box: u8[>..] = [];
    push_box(moof_box, "traf", traf[..]);
    let data_off: u32 = (moof_box.len + 8 + 8) as! u32;
    let patch_off = 8 + trun_in_traf_off + 8 + 8;
    moof_box[patch_off] = ((data_off >> 24) & 0xFF) as! u8;
    moof_box[patch_off + 1] = ((data_off >> 16) & 0xFF) as! u8;
    moof_box[patch_off + 2] = ((data_off >> 8) & 0xFF) as! u8;
    moof_box[patch_off + 3] = (data_off & 0xFF) as! u8;
    push_box(out, "moof", moof_box[..]);
    push_box(out, "mdat", sample);
}

fn annexb_au_to_avcc(
    au:      const u8[:],
    sps_out: u8[>..]&,
    pps_out: u8[>..]&,
    avcc:    u8[>..]&,
) {
    avcc.clear();
    var pos: i64 = 0;
    while pos < au.len {
        let start, nlen, has = kometa_video::h264_next_annexb_nal(au, pos);
        if !has { continue; }
        let nal = au[start..(start + nlen)];
        let ntype: u8 = nal[0] & 0x1F;
        if ntype == 7 {
            sps_out.clear();
            sps_out.append(nal);
        } else if ntype == 8 {
            pps_out.clear();
            pps_out.append(nal);
        } else {
            push_be32(avcc, nlen as! u32);
            avcc.append(nal);
        }
    }
}

fn make_avcc_record(sps: const u8[:], pps: const u8[:], out: u8[>..]&) {
    out.clear();
    out.push(1);
    out.push(sps[1]);
    out.push(sps[2]);
    out.push(sps[3]);
    out.push(0xFF);
    out.push(0xE1);
    push_be16(out, sps.len as! u16);
    out.append(sps);
    out.push(1);
    push_be16(out, pps.len as! u16);
    out.append(pps);
}

fn build_h264_mp4_clip(out: u8[>..]&) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 512);
    push_box(out, "ftyp", ftyp[..]);
    let moov_start = out.len;

    var sps:  u8[>..] = [];
    var pps:  u8[>..] = [];
    var pkt:  u8[>..] = [];
    var avcc: u8[>..] = [];
    var mdat: u8[>..] = [];
    var szs:  u32[5]  = [0; 5];
    for i in 5 {
        load_h264_b_au(i, pkt);
        annexb_au_to_avcc(pkt[..], sps, pps, avcc);
        szs[i] = avcc.len as! u32;
        mdat.append(avcc[..]);
    }
    var avcc_rec: u8[>..] = [];
    make_avcc_record(sps[..], pps[..], avcc_rec);

    var entry: u8[>..] = [];
    push_visual_entry_prefix(entry, 32, 24);
    push_box(entry, "avcC", avcc_rec[..]);
    var avc1: u8[>..] = [];
    push_box(avc1, "avc1", entry[..]);
    var stsd: u8[>..] = [];
    push_be32(stsd, 0);
    push_be32(stsd, 1);
    stsd.append(avc1[..]);

    var stts: u8[>..] = [];
    push_be32(stts, 0);
    push_be32(stts, 1);
    push_be32(stts, 5);
    push_be32(stts, 40);
    var stsc: u8[>..] = [];
    push_be32(stsc, 0);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_be32(stsc, 5);
    push_be32(stsc, 1);
    var stsz: u8[>..] = [];
    push_be32(stsz, 0);
    push_be32(stsz, 0);
    push_be32(stsz, 5);
    for i in 5 { push_be32(stsz, szs[i]); }
    var stco: u8[>..] = [];
    push_be32(stco, 0);
    push_be32(stco, 1);
    push_be32(stco, 0);

    var stbl: u8[>..] = [];
    push_box(stbl, "stsd", stsd[..]);
    push_box(stbl, "stts", stts[..]);
    push_box(stbl, "stsc", stsc[..]);
    push_box(stbl, "stsz", stsz[..]);
    push_box(stbl, "stco", stco[..]);
    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);
    var mdhd: u8[>..] = [];
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 1000);
    push_be32(mdhd, 200);
    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append("vide");
    var mdia: u8[>..] = [];
    push_box(mdia, "mdhd", mdhd[..]);
    push_box(mdia, "hdlr", hdlr[..]);
    push_box(mdia, "minf", minf[..]);
    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, 1);
    var trak: u8[>..] = [];
    push_box(trak, "tkhd", tkhd[..]);
    push_box(trak, "mdia", mdia[..]);
    var moov: u8[>..] = [];
    push_box(moov, "trak", trak[..]);
    let mdat_off: u32 = (moov_start + moov.len + 8 + 8) as! u32;
    let stco_off = moov.len - 4;
    moov[stco_off] = ((mdat_off >> 24) & 0xFF) as! u8;
    moov[stco_off + 1] = ((mdat_off >> 16) & 0xFF) as! u8;
    moov[stco_off + 2] = ((mdat_off >> 8) & 0xFF) as! u8;
    moov[stco_off + 3] = (mdat_off & 0xFF) as! u8;
    push_box(out, "moov", moov[..]);
    push_box(out, "mdat", mdat[..]);
}
fn check_rgba8_rgba_bgra(f: const kometa_video::VideoFrame&, work: kometa_tv::VideoCodecWork&, dec: kometa_tv::VideoDecoder&, pkt: const u8[:]) {
    var rgba: u8[>..] = [];
    rgba.resize(f.width * f.height * 4, 0);
    var bgra: u8[>..] = [];
    bgra.resize(f.width * f.height * 4, 0);
    var got_r = false;
    var got_b = false;
    assert(kometa_video::ok(dec.decode_to_rgba8(work, pkt, g_frm, rgba[..], got_r, 0, kometa_video::RgbaOrder.Rgba, 5000, 33000)));
    assert(kometa_video::ok(dec.decode_to_rgba8(work, pkt, g_frm, bgra[..], got_b, 0, kometa_video::RgbaOrder.Bgra, 6000, 33000)));
    assert(got_r && got_b && g_frm.pts_us == 6000 && g_frm.duration_us == 33000);
    assert(rgba[0] == bgra[2] && rgba[1] == bgra[1] && rgba[2] == bgra[0] && rgba[3] == 255);
    var tiny: u8[4] = [0; 4];
    var got_small = false;
    assert(dec.decode_to_rgba8(work, pkt, g_frm, tiny[..], got_small) == kometa_video::VideoError.BufferTooSmall);
}

fn test_decoder_vp8_vp9() {
    var work = make_work();
    var dec = kometa_tv::VideoDecoder { .. };
    var pkt: u8[>..] = [];
    var got = false;

    // VP8
    assert(kometa_video::ok(kometa_tv::video_decoder_init(dec, work, kometa_tv::VideoCodec.Vp8)));
    load_vp8_kf(pkt);
    assert(kometa_video::ok(dec.decode_packet(work, pkt[..], g_frm, got, 1000, 33333)));
    assert(got && dec.last_shown && dec.frame_cnt == 1 && dec.width == 32 && dec.height == 24);
    assert(g_frm.pts_us == 1000 && g_frm.duration_us == 33333 && frame_yuv_crc32(g_frm) == 0x5a612d1e);
    check_rgba8_rgba_bgra(g_frm, work, dec, pkt[..]);

    // VP9
    const VP9_CRC: u32[4] = [0x289c1a3c, 0x289c1a3c, 0x3adf27f5, 0x32bec3b6];
    assert(kometa_video::ok(kometa_tv::video_decoder_init(dec, work, kometa_tv::VideoCodec.Vp9)));
    for i in 4 {
        load_vp9_pkt(i, pkt);
        assert(kometa_video::ok(dec.decode_packet(work, pkt[..], g_frm, got, i * 40000, 40000)));
        assert(got && g_frm.pts_us == i * 40000 && g_frm.duration_us == 40000);
        assert(frame_yuv_crc32(g_frm) == VP9_CRC[i]);
    }
    dec.reset(work);
    assert(dec.frame_cnt == 0 && dec.codec == kometa_tv::VideoCodec.Vp9);
    load_vp9_pkt(0, pkt);
    assert(kometa_video::ok(dec.decode_packet(work, pkt[..], g_frm, got, 99, 10)));
    assert(got && frame_yuv_crc32(g_frm) == VP9_CRC[0]);
}

fn test_decoder_av1_and_errors() {
    var work = make_work();
    var dec = kometa_tv::VideoDecoder { .. };
    var pkt: u8[>..] = [];
    var got = false;

    assert(kometa_tv::video_decoder_init(dec, work, kometa_tv::VideoCodec.Unknown) == kometa_video::VideoError.UnsupportedFormat);
    assert(kometa_video::ok(kometa_tv::video_decoder_init(dec, work, kometa_tv::VideoCodec.Av1)));
    const HDR4: u8[4] = [0x81, 0x00, 0x0C, 0x00];
    assert(kometa_video::ok(dec.set_extradata(work, HDR4[..])));

    const AV1_CRC: u32[3] = [0xfbb4f60e, 0xdc14ea92, 0xf4fafeba];
    for i in 3 {
        load_av1_mono(i, pkt);
        assert(kometa_video::ok(dec.decode_packet(work, pkt[..], g_frm, got, i * 25000, 25000)));
        assert(got && g_frm.format == kometa_video::PixelFormat.Gray8);
        assert(g_frm.pts_us == i * 25000 && frame_yuv_crc32(g_frm) == AV1_CRC[i]);
    }
    var gray_rgba: u8[32 * 32 * 4] = [0; 32 * 32 * 4];
    load_av1_mono(0, pkt);
    dec.reset(work);
    assert(kometa_video::ok(dec.decode_to_rgba8(work, pkt[..], g_frm, gray_rgba[..], got)));
    assert(got && gray_rgba[0] == gray_rgba[1] && gray_rgba[1] == gray_rgba[2] && gray_rgba[3] == 255);

    load_av1_10bit(pkt);
    dec.reset(work);
    assert(dec.decode_packet(work, pkt[..], g_frm, got) == kometa_video::VideoError.Ok);
    assert(got && g_frm.format == kometa_video::PixelFormat.Yuv420p10le && g_frm.bit_depth == 10);

    const AV1_12BIT: u8[10] = [0x12, 0x00, 0x0a, 0x06, 0x58, 0x0c, 0xff, 0xc0, 0xc6, 0x10];
    assert(dec.decode_packet(work, AV1_12BIT[..], g_frm, got) == kometa_video::VideoError.UnsupportedFormat);
}

fn test_decoder_h264_reordering_pts() {
    var work = make_work();
    var dec = kometa_tv::VideoDecoder { .. };
    assert(kometa_video::ok(kometa_tv::video_decoder_init(dec, work, kometa_tv::VideoCodec.H264)));

    const EXP_CRC: u32[5] = [0xd89050d0, 0xfdcb55a8, 0xcd597262, 0x83477629, 0xe59f6195];
    const IN_PTS:  i64[5] = [10000, 50000, 20000, 30000, 40000];
    var pkt:     u8[>..] = [];
    var got_cnt: i64     = 0;
    var sum_pts: i64     = 0;

    for i in 5 {
        load_h264_b_au(i, pkt);
        var got = false;
        assert(kometa_video::ok(dec.decode_packet(work, pkt[..], g_frm, got, IN_PTS[i], 40000)));
        while got {
            assert(got_cnt < 5 && frame_yuv_crc32(g_frm) == EXP_CRC[got_cnt]);
            assert(g_frm.pts_us >= 10000 && g_frm.duration_us == 40000);
            sum_pts += g_frm.pts_us;
            got_cnt += 1;
            assert(kometa_video::ok(dec.drain_frame(work, g_frm, got)));
        }
    }
    var flushing = true;
    while flushing {
        var got = false;
        assert(kometa_video::ok(dec.flush_frame(work, g_frm, got)));
        if got {
            assert(got_cnt < 5 && frame_yuv_crc32(g_frm) == EXP_CRC[got_cnt]);
            assert(g_frm.pts_us >= 10000 && g_frm.duration_us == 40000);
            sum_pts += g_frm.pts_us;
            got_cnt += 1;
        } else {
            flushing = false;
        }
    }
    assert(got_cnt == 5 && sum_pts == 150000);
}
fn feed_next_chunk(p: kometa_tv::VideoStreamPipeline&, stream: const u8[:], pos: i64&, chunk_sz: i64) {
    let end_p = if pos + chunk_sz < stream.len { pos + chunk_sz } else { stream.len };
    p.feed_bytes(stream[pos..end_p]);
    pos = end_p;
    if pos >= stream.len { p.mark_eos(); }
}

fn run_pipeline_stream(
    p:         kometa_tv::VideoStreamPipeline&,
    stream:    const u8[:],
    chunk_sz:  i64,
    streaming: bool,
    exp_crcs:  const u32[:],
    pts_out:   i64[>..]&,
) {
    pts_out.clear();
    var pos:   i64 = 0;
    var f_idx: i64 = 0;
    if !streaming {
        p.feed_bytes(stream);
        p.mark_eos();
        pos = stream.len;
    }
    loop {
        let st = p.decode_step(g_frm);
        if st == kometa_tv::PipelineStatus.FrameReady {
            assert(f_idx < exp_crcs.len && frame_yuv_crc32(g_frm) == exp_crcs[f_idx]);
            pts_out.push(g_frm.pts_us);
            f_idx += 1;
            continue;
        }
        if st == kometa_tv::PipelineStatus.NeedMoreInput {
            assert(streaming && pos < stream.len);
            feed_next_chunk(p, stream, pos, chunk_sz);
            continue;
        }
        assert(st == kometa_tv::PipelineStatus.Eos);
        break;
    }
    assert(f_idx == exp_crcs.len && p.is_eos());
}

fn test_pipeline_ivf_and_annexb() {
    var p = kometa_tv::VideoStreamPipeline { work: make_work() };
    var ivf: u8[>..]  = [];
    var pkt: u8[>..]  = [];
    var pts: i64[>..] = [];

    ivf_write_hdr(ivf, "VP90", 32, 32, 25, 1, 4);
    for i in 4 {
        load_vp9_pkt(i, pkt);
        ivf_write_pkt(ivf, i as! u64, pkt[..]);
    }
    const VP9_CRC: u32[4] = [0x289c1a3c, 0x289c1a3c, 0x3adf27f5, 0x32bec3b6];
    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Auto, kometa_tv::VideoInputMode.Progressive);
    run_pipeline_stream(p, ivf[..], 0, false, VP9_CRC[..], pts);
    let info = p.stream_info();
    assert(info.ready && info.codec == kometa_tv::VideoCodec.Vp9 && info.width == 32 && info.height == 32);
    assert(pts[0] == 0 && pts[1] == 40000 && pts[2] == 80000 && pts[3] == 120000);

    var annexb: u8[>..] = [];
    for i in 5 {
        load_h264_b_au(i, pkt);
        annexb.append(pkt[..]);
    }
    const H264_CRC: u32[5] = [0xd89050d0, 0xfdcb55a8, 0xcd597262, 0x83477629, 0xe59f6195];
    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Auto, kometa_tv::VideoInputMode.Streaming, 96);
    run_pipeline_stream(p, annexb[..], 43, true, H264_CRC[..], pts);
    assert(p.dropped_bytes > 0 && p.stream_info().codec == kometa_tv::VideoCodec.H264);
}

fn test_pipeline_webm_and_fmp4_av1() {
    var p = kometa_tv::VideoStreamPipeline { work: make_work() };
    var stream: u8[>..]  = [];
    var pts:    i64[>..] = [];
    const AV1_CRC: u32[3] = [0xfbb4f60e, 0xdc14ea92, 0xf4fafeba];

    build_av1_webm_clip(stream);
    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Auto, kometa_tv::VideoInputMode.Streaming, 64);
    run_pipeline_stream(p, stream[..], 23, true, AV1_CRC[..], pts);
    assert(p.dropped_bytes > 0 && p.stream_info().codec == kometa_tv::VideoCodec.Av1);
    assert(pts[0] == 0 && pts[1] == 40000 && pts[2] == 80000);

    // fMP4 with 4-byte header-only av1C + two moof/mdat fragments + decode_step_rgba8
    var pkt: u8[>..] = [];
    build_av1_fmp4_init(stream);
    load_av1_mono(0, pkt);
    append_fmp4_frag_1(stream, 0, true, pkt[..]);
    load_av1_mono(1, pkt);
    append_fmp4_frag_1(stream, 40, false, pkt[..]);
    load_av1_mono(2, pkt);
    append_fmp4_frag_1(stream, 80, false, pkt[..]);

    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Auto, kometa_tv::VideoInputMode.Streaming, 64);
    run_pipeline_stream(p, stream[..], 29, true, AV1_CRC[..], pts);
    assert(pts[0] == 0 && pts[1] == 40000 && pts[2] == 80000);

    // Progressive decode_step_rgba8 check on frame 0
    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Mp4, kometa_tv::VideoInputMode.Progressive);
    p.feed_bytes(stream[..]);
    p.mark_eos();
    var rgba: u8[32 * 32 * 4] = [0; 32 * 32 * 4];
    assert(p.decode_step_rgba8(g_frm, rgba[..]) == kometa_tv::PipelineStatus.FrameReady);
    assert(rgba[3] == 255);
}

fn test_pipeline_mp4_h264_and_errors() {
    var p = kometa_tv::VideoStreamPipeline { work: make_work() };
    var mp4: u8[>..]  = [];
    var pts: i64[>..] = [];
    build_h264_mp4_clip(mp4);
    const H264_CRC: u32[5] = [0xd89050d0, 0xfdcb55a8, 0xcd597262, 0x83477629, 0xe59f6195];
    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Auto, kometa_tv::VideoInputMode.Progressive);
    run_pipeline_stream(p, mp4[..], 0, false, H264_CRC[..], pts);
    assert(p.stream_info().duration_us == 200000);

    // Empty + mark_eos -> Eos
    kometa_tv::pipeline_reset(p);
    p.mark_eos();
    assert(p.decode_step(g_frm) == kometa_tv::PipelineStatus.Eos);

    // Invalid magic -> InvalidHeader
    kometa_tv::pipeline_reset(p);
    const JUNK: u8[8] = [0xDE, 0xAD, 0xBE, 0xEF, 0x01, 0x02, 0x03, 0x04];
    p.feed_bytes(JUNK[..]);
    p.mark_eos();
    assert(p.decode_step(g_frm) == kometa_tv::PipelineStatus.InvalidHeader);

    // Truncated IVF packet at EOS -> Corrupted
    var bad_ivf: u8[>..] = [];
    ivf_write_hdr(bad_ivf, "AV01", 32, 32, 25, 1, 1);
    push_le32(bad_ivf, 50);
    push_le64(bad_ivf, 0);
    bad_ivf.push(0x12);
    kometa_tv::pipeline_reset(p);
    p.feed_bytes(bad_ivf[..]);
    p.mark_eos();
    assert(p.decode_step(g_frm) == kometa_tv::PipelineStatus.Corrupted);

    // 10-bit AV1 IVF -> decodes cleanly; 12-bit AV1 IVF -> Unsupported
    var ten_ivf: u8[>..] = [];
    var ten_pkt: u8[>..] = [];
    load_av1_10bit(ten_pkt);
    ivf_write_hdr(ten_ivf, "AV01", 16, 16, 25, 1, 1);
    ivf_write_pkt(ten_ivf, 0, ten_pkt[..]);
    kometa_tv::pipeline_reset(p);
    p.feed_bytes(ten_ivf[..]);
    p.mark_eos();
    assert(p.decode_step(g_frm) == kometa_tv::PipelineStatus.FrameReady);
    assert(g_frm.format == kometa_video::PixelFormat.Yuv420p10le && g_frm.bit_depth == 10);

    var tw_ivf: u8[>..] = [];
    const AV1_12BIT_IVF: u8[10] = [0x12, 0x00, 0x0a, 0x06, 0x58, 0x0c, 0xff, 0xc0, 0xc6, 0x10];
    ivf_write_hdr(tw_ivf, "AV01", 16, 16, 25, 1, 1);
    ivf_write_pkt(tw_ivf, 0, AV1_12BIT_IVF[..]);
    kometa_tv::pipeline_reset(p);
    p.feed_bytes(tw_ivf[..]);
    p.mark_eos();
    assert(p.decode_step(g_frm) == kometa_tv::PipelineStatus.Unsupported);
}

fn build_test_moov_box(moov_out: u8[>..]&, mdat_data_off: u32, fragmented: bool) {
    moov_out.clear();
    const MIN_AVCC: u8[17] = [1, 66, 0xC0, 30, 0xFF, 0xE1, 0, 4, 0x67, 0x42, 0xC0, 0x1E, 1, 0, 2, 0x68, 0xCE];
    var entry: u8[>..] = [];
    push_visual_entry_prefix(entry, 32, 24);
    push_box(entry, "avcC", MIN_AVCC[..]);
    var avc1: u8[>..] = [];
    push_box(avc1, "avc1", entry[..]);
    var stsd: u8[>..] = [];
    push_be32(stsd, 0);
    push_be32(stsd, 1);
    stsd.append(avc1[..]);

    var stbl: u8[>..] = [];
    push_box(stbl, "stsd", stsd[..]);
    if !fragmented {
        var stts: u8[>..] = [];
        push_be32(stts, 0);
        push_be32(stts, 1);
        push_be32(stts, 5);
        push_be32(stts, 100);
        push_box(stbl, "stts", stts[..]);

        var stsc: u8[>..] = [];
        push_be32(stsc, 0);
        push_be32(stsc, 1);
        push_be32(stsc, 1);
        push_be32(stsc, 5);
        push_be32(stsc, 1);
        push_box(stbl, "stsc", stsc[..]);

        var stsz: u8[>..] = [];
        push_be32(stsz, 0);
        push_be32(stsz, 0);
        push_be32(stsz, 5);
        for i in 5 { push_be32(stsz, ((i + 1) * 10) as! u32); }
        push_box(stbl, "stsz", stsz[..]);

        var stco: u8[>..] = [];
        push_be32(stco, 0);
        push_be32(stco, 1);
        push_be32(stco, mdat_data_off);
        push_box(stbl, "stco", stco[..]);

        var stss: u8[>..] = [];
        push_be32(stss, 0);
        push_be32(stss, 2);
        push_be32(stss, 1);
        push_be32(stss, 4);
        push_box(stbl, "stss", stss[..]);
    }
    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);
    var mdhd: u8[>..] = [];
    for _ in 3 { push_be32(mdhd, 0); }
    push_be32(mdhd, 1000);
    push_be32(mdhd, 500);
    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append("vide");
    var mdia: u8[>..] = [];
    push_box(mdia, "mdhd", mdhd[..]);
    push_box(mdia, "hdlr", hdlr[..]);
    push_box(mdia, "minf", minf[..]);
    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, 1);
    var trak: u8[>..] = [];
    push_box(trak, "tkhd", tkhd[..]);
    push_box(trak, "mdia", mdia[..]);

    var moov: u8[>..] = [];
    push_box(moov, "trak", trak[..]);
    if fragmented {
        var trex: u8[>..] = [];
        push_be32(trex, 0);
        push_be32(trex, 1);
        push_be32(trex, 1);
        push_be32(trex, 40);
        push_be32(trex, 0);
        push_be32(trex, 0x00010000);
        var mvex: u8[>..] = [];
        push_box(mvex, "trex", trex[..]);
        push_box(moov, "mvex", mvex[..]);
    }
    push_box(moov_out, "moov", moov[..]);
}

fn check_ebml_float_cases() {
    const EMPTY: u8[1] = [0];
    let z0, ok_z0 = kometa_tv::ebml_read_float(EMPTY[..], 0, 0);
    assert(ok_z0 && z0 == 0.0);

    const F32_POS:  u8[4] = [0x44, 0x7A, 0x00, 0x00];
    const F32_NEG:  u8[4] = [0xC4, 0x7A, 0x00, 0x00];
    const F32_SUB:  u8[4] = [0x00, 0x40, 0x00, 0x00];
    const F32_ZNEG: u8[4] = [0x80, 0x00, 0x00, 0x00];
    const F32_INF:  u8[4] = [0x7F, 0x80, 0x00, 0x00];
    const F32_NAN:  u8[4] = [0x7F, 0xC0, 0x00, 0x00];
    let v4p, ok4p = kometa_tv::ebml_read_float(F32_POS[..], 0, 4);
    let v4n, ok4n = kometa_tv::ebml_read_float(F32_NEG[..], 0, 4);
    let v4s, ok4s = kometa_tv::ebml_read_float(F32_SUB[..], 0, 4);
    let v4z, ok4z = kometa_tv::ebml_read_float(F32_ZNEG[..], 0, 4);
    let _, ok4i = kometa_tv::ebml_read_float(F32_INF[..], 0, 4);
    let _, ok4q = kometa_tv::ebml_read_float(F32_NAN[..], 0, 4);
    assert(ok4p && v4p == 1000.0 && ok4n && v4n == -1000.0);
    assert(ok4s && v4s > 0.0 && v4s < 1.0e-37 && ok4z && v4z == 0.0 && !ok4i && !ok4q);

    const F64_POS:  u8[8] = [0x40, 0x8F, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00];
    const F64_NEG:  u8[8] = [0xC0, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    const F64_SUB:  u8[8] = [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x01];
    const F64_NINF: u8[8] = [0xFF, 0xF0, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    const F64_NAN:  u8[8] = [0x7F, 0xF8, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00];
    let v8p, ok8p = kometa_tv::ebml_read_float(F64_POS[..], 0, 8);
    let v8n, ok8n = kometa_tv::ebml_read_float(F64_NEG[..], 0, 8);
    let v8s, ok8s = kometa_tv::ebml_read_float(F64_SUB[..], 0, 8);
    let _, ok8i = kometa_tv::ebml_read_float(F64_NINF[..], 0, 8);
    let _, ok8q = kometa_tv::ebml_read_float(F64_NAN[..], 0, 8);
    assert(ok8p && v8p == 1000.0 && ok8n && v8n == -2.5);
    assert(ok8s && v8s > 0.0 && v8s < 1.0e-308 && !ok8i && !ok8q);

    const BAD9: u8[9] = [0; 9];
    let _, ok_len2 = kometa_tv::ebml_read_float(F32_POS[..], 0, 2);
    let _, ok_len9 = kometa_tv::ebml_read_float(BAD9[..], 0, 9);
    let _, ok_oob = kometa_tv::ebml_read_float(F32_POS[..], 2, 5);
    assert(!ok_len2 && !ok_len9 && !ok_oob);
}

fn check_webm_duration_and_window() {
    var webm:      u8[>..] = [];
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "webm");
    ebml_write_elem(webm, 0x1A45DFA3, ebml_body[..]);

    var info_body: u8[>..] = [];
    const DUR_1000:   u8[8] = [0x40, 0x8F, 0x40, 0x00, 0x00, 0x00, 0x00, 0x00];
    const SCALE_500K: u8[3] = [0x07, 0xA1, 0x20];
    ebml_write_elem(info_body, 0x4489, DUR_1000[..]);
    ebml_write_elem(info_body, 0x2AD7B1, SCALE_500K[..]);

    var vid_box: u8[>..] = [];
    ebml_write_u16_be(vid_box, 0xB0, 32);
    ebml_write_u16_be(vid_box, 0xBA, 32);
    var t1: u8[>..] = [];
    ebml_write_u8(t1, 0xD7, 1);
    ebml_write_u8(t1, 0x83, 1);
    ebml_write_elem(t1, 0x86, "V_AV1");
    ebml_write_elem(t1, 0xE0, vid_box[..]);
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);

    var seg: u8[>..] = [];
    ebml_write_elem(seg, 0x1549A966, info_body[..]);
    ebml_write_elem(seg, 0x1654AE6B, tracks[..]);
    var c1: u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    const PAY0: u8[2] = [0xAA, 0xBB];
    ebml_write_simple_block(c1, 1, 0, true, PAY0[..]);
    ebml_write_elem(seg, 0x1F43B675, c1[..]);

    let c2_in_seg = seg.len;
    var c2: u8[>..] = [];
    ebml_write_u8(c2, 0xE7, 160);
    const PAY1: u8[2] = [0xCC, 0xDD];
    ebml_write_simple_block(c2, 1, 0, true, PAY1[..]);
    ebml_write_elem(seg, 0x1F43B675, c2[..]);
    ebml_write_elem(webm, 0x18538067, seg[..]);

    let seg_data_start = webm.len - seg.len;
    let c2_off = seg_data_start + c2_in_seg;
    let seg_end = webm.len;

    var cur, st = kometa_tv::webm_open_video(webm[..]);
    assert(st.ok() && cur.info.duration_us == 500_000 && cur.info.timecode_scale_ns == 500_000);

    cur.webm_reset_at_window(c2_off, seg_data_start, seg_end, false);
    assert(cur.cluster_pos == 0 && cur.elem_pos == -1 && cur.cluster_end == -1);
    assert(!cur.in_cluster && !cur.saw_cluster && !cur.cluster_unknown && cur.cluster_tc_ticks == 0);
    assert(!cur.info.segment_unknown && cur.info.segment_end == seg_end - c2_off);
    assert(cur.info.first_cluster_offset == 0 && cur.info.video.found && cur.info.timecode_scale_ns == 500_000);

    let win = webm[c2_off..webm.len];
    let pkt, st2 = cur.next(win);
    assert(st2.ok() && pkt.pts_us == 80_000 && pkt.slice(win) == PAY1[..]);
    let _, st_end = cur.next(win);
    assert(st_end == kometa_tv::DemuxStatus.End);

    cur.webm_reset_at_window(seg_data_start - 12, seg_data_start, -1, true);
    assert(cur.info.segment_unknown && cur.info.segment_end == -1 && cur.info.first_cluster_offset == 12);
}

fn check_mp4_moov_at_and_seek() {
    var cur = kometa_tv::Mp4VideoCursor { .. };
    assert(kometa_tv::mp4_find_seek_sample(cur, 100_000) == -1);

    var moov_box: u8[>..] = [];
    build_test_moov_box(moov_box, 1000, false);
    assert(kometa_tv::mp4_open_video_moov_at(cur, moov_box[0..0], 1_000_000) == kometa_tv::DemuxStatus.NeedMoreInput);
    assert(kometa_tv::mp4_open_video_moov_at(cur, moov_box[0..12], 1_000_000) == kometa_tv::DemuxStatus.NeedMoreInput);

    var bad_box: u8[>..] = [];
    push_box(bad_box, "mdat", "abcd");
    assert(kometa_tv::mp4_open_video_moov_at(cur, bad_box[..], 1_000_000) == kometa_tv::DemuxStatus.InvalidHeader);

    assert(kometa_tv::mp4_open_video_moov_at(cur, moov_box[..], 1_000_000) == kometa_tv::DemuxStatus.Ok);
    assert(!cur.is_fragmented && cur.dropped_bytes == 0 && cur.samples.len == 5);
    assert(cur.samples[0].data_off == 1000 && cur.samples[0].data_len == 10 && cur.samples[0].keyframe);
    assert(cur.samples[3].data_off == 1060 && cur.samples[3].data_len == 40 && cur.samples[3].keyframe);
    assert(!cur.samples[1].keyframe && !cur.samples[2].keyframe && !cur.samples[4].keyframe);
    assert(kometa_tv::mp4_extra_slice(cur.info, moov_box[..]).len > 0);
    assert(kometa_tv::mp4_find_seek_sample(cur, -1000) == 0);
    assert(kometa_tv::mp4_find_seek_sample(cur, 0) == 0);
    assert(kometa_tv::mp4_find_seek_sample(cur, 299_999) == 0);
    assert(kometa_tv::mp4_find_seek_sample(cur, 300_000) == 3);
    assert(kometa_tv::mp4_find_seek_sample(cur, 900_000) == 3);

    var fmoov_box: u8[>..] = [];
    var fcur = kometa_tv::Mp4VideoCursor { .. };
    build_test_moov_box(fmoov_box, 0, true);
    assert(kometa_tv::mp4_open_video_moov_at(fcur, fmoov_box[..], 1_000_000) == kometa_tv::DemuxStatus.Ok);
    assert(fcur.is_fragmented && fcur.dropped_bytes == 0 && fcur.samples.len == 0);
    assert(fcur.moof_scan_pos == 1_000_000 + fmoov_box.len);
    assert(kometa_tv::mp4_find_seek_sample(fcur, 0) == -1);
}

fn check_ebml_and_pull_seek() {
    check_ebml_float_cases();
    check_webm_duration_and_window();
    check_mp4_moov_at_and_seek();
}

fn test_video_work_ergonomics() {
    var pipe1 = kometa_tv::VideoStreamPipeline { work: kometa_tv::default_codec_work() };
    var frm1 = kometa_video::VideoFrame { .. };
    var ivf: u8[>..] = [];
    var pkt: u8[>..] = [];
    ivf_write_hdr(ivf, "VP90", 32, 32, 25, 1, 2);
    for i in 2 {
        load_vp9_pkt(i, pkt);
        ivf_write_pkt(ivf, i as! u64, pkt[..]);
    }
    assert(kometa_tv::open_video_bytes(pipe1, ivf[..]) == kometa_tv::PipelineStatus.Ok);
    let info = kometa_tv::stream_info(pipe1);
    assert(info.ready && info.codec == kometa_tv::VideoCodec.Vp9 && info.width == 32 && info.height == 32);
    var rgba: u8[>..] = [];
    assert(kometa_tv::decode_next_rgba(pipe1, frm1, rgba) == kometa_tv::PipelineStatus.FrameReady);
    assert(rgba.len == 32 * 32 * 4 && rgba[3] == 255);
    assert(kometa_tv::pipeline_seek_ms(pipe1, 40) == kometa_tv::PipelineStatus.Ok);
    assert(kometa_tv::decode_next_rgba(pipe1, frm1, rgba) == kometa_tv::PipelineStatus.FrameReady);
    assert(frm1.pts_us == 40_000 && rgba[3] == 255);

    var mp4:      u8[>..] = [];
    var mp4_rgba: u8[>..] = [];
    build_h264_mp4_clip(mp4);
    assert(kometa_tv::open_video_bytes(pipe1, mp4[..]) == kometa_tv::PipelineStatus.Ok);
    assert(kometa_tv::decode_next_rgba(pipe1, frm1, mp4_rgba) == kometa_tv::PipelineStatus.FrameReady);
    assert(frm1.width == 32 && frm1.height == 24 && mp4_rgba.len == 32 * 24 * 4 && mp4_rgba[3] == 255);
    assert(kometa_tv::pipeline_seek_ms(pipe1, 0) == kometa_tv::PipelineStatus.Ok);
    assert(kometa_tv::decode_next_rgba(pipe1, frm1, mp4_rgba) == kometa_tv::PipelineStatus.FrameReady);
    assert(frm1.pts_us == 0 && mp4_rgba[3] == 255);
}

fn main() {
    test_decoder_vp8_vp9();
    test_decoder_av1_and_errors();
    test_decoder_h264_reordering_pts();
    test_pipeline_ivf_and_annexb();
    test_pipeline_webm_and_fmp4_av1();
    test_pipeline_mp4_h264_and_errors();
    check_ebml_and_pull_seek();
    test_video_work_ergonomics();
    print("player tests ok\n");
}
