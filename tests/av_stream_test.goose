// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av stream tests ok

import std;
import os;
import kometa_tv from "..";
import av from "../av";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.1.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";

var g_pcm:         f32[34560]                   = [0.0; 34560];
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
var g_audio_ds:    kometa::DeckSource           = kometa::DeckSource { .. };
var g_audio_dec:   kometa_codec::AudioDecoder   = kometa_codec::AudioDecoder { .. };
var g_analyzer:    kometa_av::AudioAnalyzer     = kometa_av::AudioAnalyzer { .. };

fn make_video_work() -> kometa_tv::VideoCodecWork {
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

fn make_work() -> kometa_av::AvWork {
    return kometa_av::AvWork {
        frame:     g_frm,
        audio_ds:  g_audio_ds,
        audio_dec: g_audio_dec,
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
    push_le32(out, ((v >> 32) & 0xFFFF_FFFF) as! u32);
}

fn push_box(out: u8[>..]&, tag: const u8[:], body: const u8[:]) {
    let sz: u32 = (8 + body.len) as! u32;
    push_be32(out, sz);
    out.append(tag[0..4]);
    out.append(body);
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
    push_be16(blk, rel_tc as! u16);
    blk.push(if keyframe { 0x80 } else { 0x00 });
    blk.append(pay);
    ebml_write_elem(out, 0xA3, blk[..]);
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

fn build_ivf_vp8(out: u8[>..]&) {
    out.clear();
    var pkt: u8[>..] = [];
    ivf_write_hdr(out, "VP80", 32, 24, 30, 1, 3);
    for i in 3 {
        load_vp8_pkt(i, pkt);
        ivf_write_pkt(out, i as! u64, pkt[..]);
    }
}

fn build_ivf_vp9(out: u8[>..]&) {
    out.clear();
    var pkt: u8[>..] = [];
    ivf_write_hdr(out, "VP90", 32, 32, 25, 1, 4);
    for i in 4 {
        load_vp9_pkt(i, pkt);
        ivf_write_pkt(out, i as! u64, pkt[..]);
    }
}

fn build_annexb_h264(out: u8[>..]&) {
    out.clear();
    var pkt: u8[>..] = [];
    for i in 5 {
        load_h264_b_au(i, pkt);
        out.append(pkt[..]);
    }
}

fn build_vp9_webm(out: u8[>..]&, with_opus: bool) {
    out.clear();
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "webm");
    ebml_write_elem(out, 0x1A45DFA3, ebml_body[..]);
    ebml_push_id(out, 0x18538067);
    out.push(0xFF);

    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);
    ebml_write_elem(out, 0x1549A966, info_body[..]);

    var vid_box: u8[>..] = [];
    ebml_write_u16_be(vid_box, 0xB0, 32);
    ebml_write_u16_be(vid_box, 0xBA, 32);
    var t1: u8[>..] = [];
    ebml_write_u8(t1, 0xD7, 1);
    ebml_write_u8(t1, 0x83, 1);
    ebml_write_elem(t1, 0x86, "V_VP9");
    ebml_write_elem(t1, 0xE0, vid_box[..]);

    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);
    if with_opus {
        const OPUS_HEAD: u8[19] = [
            'O', 'p', 'u', 's', 'H', 'e', 'a', 'd',
            1, 2, 0, 0, 0x80, 0xBB, 0, 0, 0, 0, 0,
        ];
        var aud_box: u8[>..] = [];
        ebml_write_u8(aud_box, 0x9F, 2);
        var t2: u8[>..] = [];
        ebml_write_u8(t2, 0xD7, 2);
        ebml_write_u8(t2, 0x83, 2);
        ebml_write_elem(t2, 0x86, "A_OPUS");
        ebml_write_elem(t2, 0x63A2, OPUS_HEAD[..]);
        ebml_write_elem(t2, 0xE1, aud_box[..]);
        ebml_write_elem(tracks, 0xAE, t2[..]);
    }
    ebml_write_elem(out, 0x1654AE6B, tracks[..]);

    var pkt: u8[>..] = [];
    var c1:  u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    load_vp9_pkt(0, pkt);
    ebml_write_simple_block(c1, 1, 0, true, pkt[..]);
    load_vp9_pkt(1, pkt);
    ebml_write_simple_block(c1, 1, 40, false, pkt[..]);
    if with_opus {
        const OPUS_SIL: u8[3] = [0xFC, 0xFF, 0xFE];
        for i in 25 {
            ebml_write_simple_block(c1, 2, (i * 20) as! i16, true, OPUS_SIL[..]);
        }
    }
    ebml_write_elem(out, 0x1F43B675, c1[..]);

    var c2: u8[>..] = [];
    ebml_write_u8(c2, 0xE7, 80);
    load_vp9_pkt(2, pkt);
    ebml_write_simple_block(c2, 1, 0, false, pkt[..]);
    load_vp9_pkt(3, pkt);
    ebml_write_simple_block(c2, 1, 40, false, pkt[..]);
    ebml_write_elem(out, 0x1F43B675, c2[..]);
}

fn build_av1_webm(out: u8[>..]&) {
    out.clear();
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "webm");
    ebml_write_elem(out, 0x1A45DFA3, ebml_body[..]);
    ebml_push_id(out, 0x18538067);
    out.push(0xFF);

    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);
    ebml_write_elem(out, 0x1549A966, info_body[..]);

    var p0: u8[>..] = [];
    load_av1_mono(0, p0);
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

    var pkt: u8[>..] = [];
    var c1:  u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    pkt.append(p0[13..]);
    ebml_write_simple_block(c1, 1, 0, true, pkt[..]);
    load_av1_mono(1, pkt);
    ebml_write_simple_block(c1, 1, 40, false, pkt[..]);
    load_av1_mono(2, pkt);
    ebml_write_simple_block(c1, 1, 80, false, pkt[..]);
    ebml_write_elem(out, 0x1F43B675, c1[..]);
}

fn push_visual_entry(entry: u8[>..]&, w: u16, h: u16) {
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

fn build_vp9_mp4_moov_end(out: u8[>..]&, pad_bytes: i64) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);

    var mdat_body: u8[>..] = [];
    var pkt:       u8[>..] = [];
    var szs:       u32[4]  = [0; 4];
    let mdat_off: u32 = (out.len + 8) as! u32;
    for i in 4 {
        load_vp9_pkt(i, pkt);
        szs[i] = pkt.len as! u32;
        mdat_body.append(pkt[..]);
    }
    for _ in pad_bytes { mdat_body.push(0); }
    push_box(out, "mdat", mdat_body[..]);

    var entry: u8[>..] = [];
    push_visual_entry(entry, 32, 32);
    const VPCC: u8[12] = [1, 0, 0, 10, 0x08, 0x00, 0, 0, 0, 0, 0, 0];
    push_box(entry, "vpcC", VPCC[..]);
    var vp09: u8[>..] = [];
    push_box(vp09, "vp09", entry[..]);
    var stsd: u8[>..] = [];
    push_be32(stsd, 0);
    push_be32(stsd, 1);
    stsd.append(vp09[..]);

    var stts: u8[>..] = [];
    push_be32(stts, 0);
    push_be32(stts, 1);
    push_be32(stts, 4);
    push_be32(stts, 40);

    var stsc: u8[>..] = [];
    push_be32(stsc, 0);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_be32(stsc, 4);
    push_be32(stsc, 1);

    var stsz: u8[>..] = [];
    push_be32(stsz, 0);
    push_be32(stsz, 0);
    push_be32(stsz, 4);
    for i in 4 { push_be32(stsz, szs[i]); }

    var stco: u8[>..] = [];
    push_be32(stco, 0);
    push_be32(stco, 1);
    push_be32(stco, mdat_off);

    var stss: u8[>..] = [];
    push_be32(stss, 0);
    push_be32(stss, 1);
    push_be32(stss, 1);

    var stbl: u8[>..] = [];
    push_box(stbl, "stsd", stsd[..]);
    push_box(stbl, "stts", stts[..]);
    push_box(stbl, "stsc", stsc[..]);
    push_box(stbl, "stsz", stsz[..]);
    push_box(stbl, "stco", stco[..]);
    push_box(stbl, "stss", stss[..]);

    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);
    var mdhd: u8[>..] = [];
    for _ in 3 { push_be32(mdhd, 0); }
    push_be32(mdhd, 1000);
    push_be32(mdhd, 160);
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
    push_box(out, "moov", moov[..]);
}

fn build_av1_fmp4(out: u8[>..]&) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);

    var entry: u8[>..] = [];
    push_visual_entry(entry, 32, 32);
    const AV1C: u8[4] = [0x81, 0x00, 0x0C, 0x00];
    push_box(entry, "av1C", AV1C[..]);
    var av01: u8[>..] = [];
    push_box(av01, "av01", entry[..]);
    var stsd: u8[>..] = [];
    push_be32(stsd, 0);
    push_be32(stsd, 1);
    stsd.append(av01[..]);
    var stbl: u8[>..] = [];
    push_box(stbl, "stsd", stsd[..]);
    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);
    var mdhd: u8[>..] = [];
    for _ in 3 { push_be32(mdhd, 0); }
    push_be32(mdhd, 1000);
    push_be32(mdhd, 0);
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

    var pkt: u8[>..] = [];
    for i in 3 {
        load_av1_mono(i, pkt);
        var tfhd: u8[>..] = [];
        push_be32(tfhd, 0x020000);
        push_be32(tfhd, 1);
        var tfdt: u8[>..] = [];
        push_be32(tfdt, 0);
        push_be32(tfdt, (i * 40) as! u32);
        var trun: u8[>..] = [];
        push_be32(trun, 0x000605);
        push_be32(trun, 1);
        push_be32(trun, 0);
        push_be32(trun, if i == 0 { 0x02000000 } else { 0x01010000 });
        push_be32(trun, pkt.len as! u32);
        push_be32(trun, 0);
        var traf: u8[>..] = [];
        push_box(traf, "tfhd", tfhd[..]);
        push_box(traf, "tfdt", tfdt[..]);
        let trun_off = traf.len;
        push_box(traf, "trun", trun[..]);
        var moof: u8[>..] = [];
        push_box(moof, "traf", traf[..]);
        let doff:      u32 = (moof.len + 16) as! u32;
        let patch_off: i64 = 8 + trun_off + 16;
        guard patch_off >= 0 && patch_off + 3 < moof.len else { return; }
        moof[patch_off] = ((doff >> 24) & 0xFF) as! u8;
        moof[patch_off + 1] = ((doff >> 16) & 0xFF) as! u8;
        moof[patch_off + 2] = ((doff >> 8) & 0xFF) as! u8;
        moof[patch_off + 3] = (doff & 0xFF) as! u8;
        push_box(out, "moof", moof[..]);
        push_box(out, "mdat", pkt[..]);
    }
}

fn verify_frame_rgba_and_scopes(frm: const kometa_video::VideoFrame&, rgba: u8[>..]&, wf: u8[>..]&) {
    let w: i32 = frm.width as! i32;
    let h: i32 = frm.height as! i32;
    assert(w > 0 && h > 0);
    let need = frm.width * frm.height * 4;
    if rgba.len != need {
        rgba.clear();
        rgba.resize(need, 0);
    }
    assert(kometa_video::ok(kometa_video::to_rgba8(frm, rgba[0..need])));
    assert(rgba[3] == 255);

    let stats = kometa_av::compute_frame_luma_stats(rgba[0..need], w, h);
    assert(stats.min_ire >= 0 && stats.min_ire <= stats.mean_ire && stats.mean_ire <= stats.max_ire);
    assert(stats.max_ire <= 100);

    kometa_av::render_luma_waveform(rgba[0..need], w, h, wf, 256, 144);
    assert(wf.len == 256 * 144 * 4);
}

fn pipeline_feed_chunk(p: kometa_tv::VideoStreamPipeline&, raw: const u8[:], pos: i64&, chunk_sz: i64) {
    let rem = raw.len - pos;
    let take = if chunk_sz > 0 && chunk_sz < rem { chunk_sz } else { rem };
    if take > 0 {
        p.feed_bytes(raw[pos..pos + take]);
        pos += take;
    }
    if pos >= raw.len {
        p.mark_eos();
    }
}

fn run_pipeline_chunked(
    p:        kometa_tv::VideoStreamPipeline&,
    raw:      const u8[:],
    chunk_sz: i64,
    exp_crcs: const u32[:],
    exp_w:    i64,
    exp_h:    i64,
) {
    var pos:   i64     = 0;
    var f_idx: i64     = 0;
    var rgba:  u8[>..] = [];
    var wf:    u8[>..] = [];

    loop {
        let st = p.decode_step(g_frm);
        if st == kometa_tv::PipelineStatus.FrameReady {
            let info = p.stream_info();
            assert(info.ready && info.width == exp_w && info.height == exp_h);
            assert(f_idx < exp_crcs.len && frame_yuv_crc32(g_frm) == exp_crcs[f_idx]);
            verify_frame_rgba_and_scopes(g_frm, rgba, wf);
            f_idx += 1;
            continue;
        }
        if st == kometa_tv::PipelineStatus.NeedMoreInput {
            assert(pos < raw.len);
            pipeline_feed_chunk(p, raw, pos, chunk_sz);
            continue;
        }
        assert(st == kometa_tv::PipelineStatus.Eos);
        break;
    }
    assert(f_idx == exp_crcs.len && p.is_eos());
}

fn run_pipeline_progressive_chunks(
    p:        kometa_tv::VideoStreamPipeline&,
    raw:      const u8[:],
    chunk_sz: i64,
    exp_crcs: const u32[:],
    exp_w:    i64,
    exp_h:    i64,
) {
    var pos: i64 = 0;
    while pos < raw.len {
        pipeline_feed_chunk(p, raw, pos, chunk_sz);
    }
    run_pipeline_chunked(p, raw, chunk_sz, exp_crcs, exp_w, exp_h);
}

fn test_pipeline_chunked_streaming_and_reset() {
    var p = kometa_tv::VideoStreamPipeline { work: make_video_work() };
    var stream: u8[>..] = [];

    // 1. H.264 Annex B pushed in 73-byte chunks -> mark_eos -> YUV+RGBA+scopes -> pipeline_reset -> 193-byte chunks.
    const H264_CRC: u32[5] = [0xd89050d0, 0xfdcb55a8, 0xcd597262, 0x83477629, 0xe59f6195];
    build_annexb_h264(stream);
    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Auto, kometa_tv::VideoInputMode.Streaming, 96);
    run_pipeline_chunked(p, stream[..], 73, H264_CRC[..], 32, 24);
    assert(p.stream_info().codec == kometa_tv::VideoCodec.H264);

    kometa_tv::pipeline_reset(p);
    assert(!p.stream_info().ready && !p.is_eos());
    run_pipeline_chunked(p, stream[..], 193, H264_CRC[..], 32, 24);

    // 2. WebM AV1 pushed in 64-byte chunks -> mark_eos -> reset.
    const AV1_CRC: u32[3] = [0xfbb4f60e, 0xdc14ea92, 0xf4fafeba];
    build_av1_webm(stream);
    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Auto, kometa_tv::VideoInputMode.Streaming, 64);
    run_pipeline_chunked(p, stream[..], 64, AV1_CRC[..], 32, 32);
    assert(p.stream_info().codec == kometa_tv::VideoCodec.Av1);

    // 3. fMP4 AV1 pushed in 128-byte chunks + decode_step_rgba8 check.
    build_av1_fmp4(stream);
    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Auto, kometa_tv::VideoInputMode.Streaming, 64);
    run_pipeline_chunked(p, stream[..], 128, AV1_CRC[..], 32, 32);
    kometa_tv::pipeline_reset(p);
    var pos: i64 = 0;
    while pos < stream.len {
        pipeline_feed_chunk(p, stream[..], pos, 128);
    }
    var rgba_out: u8[32 * 32 * 4] = [0; 32 * 32 * 4];
    assert(p.decode_step_rgba8(g_frm, rgba_out[..]) == kometa_tv::PipelineStatus.FrameReady);
    assert(rgba_out[3] == 255);

    // 4. IVF VP8 & VP9 fed in 96-byte chunks -> mark_eos -> YUV+RGBA+scopes -> pipeline_reset.
    const VP8_CRC: u32[3] = [0x5a612d1e, 0x07786716, 0x349f629e];
    build_ivf_vp8(stream);
    kometa_tv::pipeline_init(p, kometa_tv::VideoStreamContainer.Auto, kometa_tv::VideoInputMode.Progressive);
    run_pipeline_progressive_chunks(p, stream[..], 96, VP8_CRC[..], 32, 24);

    const VP9_CRC: u32[4] = [0x289c1a3c, 0x289c1a3c, 0x3adf27f5, 0x32bec3b6];
    build_ivf_vp9(stream);
    kometa_tv::pipeline_reset(p);
    run_pipeline_progressive_chunks(p, stream[..], 128, VP9_CRC[..], 32, 32);
}

fn pump_av_video_chunked(
    s:        kometa_av::AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    raw:      const u8[:],
    init_st:  kometa_av::AvStatus,
    chunk_sz: i64,
) -> kometa_av::AvStatus {
    var st = init_st;
    while st == kometa_av::AvStatus.NeedRead {
        let nd = kometa_av::av_need(s);
        assert(nd.required && nd.offset >= 0 && nd.offset < raw.len);
        let avail = raw.len - nd.offset;
        var cap = if nd.max_bytes > 0 && nd.max_bytes < avail { nd.max_bytes } else { avail };
        if chunk_sz > 0 && chunk_sz < cap { cap = chunk_sz; }
        assert(cap > 0);
        st = kometa_av::av_feed_video_read(s, vid, nd.offset, raw[nd.offset..nd.offset + cap]);
    }
    return st;
}

fn pump_av_full_chunked(
    s:        kometa_av::AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    work:     kometa_av::AvWork&,
    raw:      const u8[:],
    init_st:  kometa_av::AvStatus,
    chunk_sz: i64,
) -> kometa_av::AvStatus {
    var st = init_st;
    while st == kometa_av::AvStatus.NeedRead {
        let nd = kometa_av::av_need(s);
        assert(nd.required && nd.offset >= 0 && nd.offset < raw.len);
        let avail = raw.len - nd.offset;
        var cap = if nd.max_bytes > 0 && nd.max_bytes < avail { nd.max_bytes } else { avail };
        if chunk_sz > 0 && chunk_sz < cap { cap = chunk_sz; }
        assert(cap > 0);
        st = kometa_av::av_feed_read(s, vid, work, nd.offset, raw[nd.offset..nd.offset + cap]);
    }
    return st;
}

fn step_av_video_telem_chunked(
    s:        kometa_av::AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    frm:      kometa_video::VideoFrame&,
    telem:    kometa_video::FrameTelemetry&,
    raw:      const u8[:],
    chunk_sz: i64,
) -> kometa_av::AvStatus {
    loop {
        let st = kometa_av::av_step_video_with_telemetry(s, vid, frm, telem);
        if st == kometa_av::AvStatus.NeedRead {
            let fst = pump_av_video_chunked(s, vid, raw, st, chunk_sz);
            assert(fst == kometa_av::AvStatus.Ok);
            continue;
        }
        return st;
    }
}

fn verify_telem_valid(telem: const kometa_video::FrameTelemetry&, exp_ftype: kometa_video::CodecFrameType) {
    assert(telem.enabled && telem.grid_cols > 0 && telem.grid_rows > 0);
    let cols64: i64 = telem.grid_cols;
    let rows64: i64 = telem.grid_rows;
    assert(telem.cells.len == cols64 * rows64);
    assert(telem.intra_blocks + telem.inter_blocks + telem.skip_blocks == telem.cells.len);
    assert(telem.qp_min >= 0 && telem.qp_min <= telem.qp_avg && telem.qp_avg <= telem.qp_max);
    assert(telem.frame_type == exp_ftype);
}

fn run_session_video_chunked_telem(
    raw:        const u8[:],
    chunk_sz:   i64,
    exp_cont:   kometa_av::AvContainer,
    exp_codec:  kometa_tv::VideoCodec,
    exp_crcs:   const u32[:],
    exp_ftypes: const kometa_video::CodecFrameType[:],
    seek_pts:   i64,
    seek_idx:   i64,
) {
    var vid = make_video_work();
    var sess = kometa_av::AvSession { .. };
    var telem = kometa_video::FrameTelemetry { .. };
    var rgba: u8[>..] = [];
    var wf:   u8[>..] = [];

    let init_st = kometa_av::av_reset_video(sess, vid, raw.len);
    assert(pump_av_video_chunked(sess, vid, raw, init_st, chunk_sz) == kometa_av::AvStatus.Ready);

    let info = kometa_av::av_info(sess);
    assert(info.container == exp_cont && info.video_codec == exp_codec && info.has_video && !info.has_audio);

    kometa_av::av_set_telemetry_enabled(sess, true);
    for i in exp_crcs.len {
        let st = step_av_video_telem_chunked(sess, vid, g_frm, telem, raw, chunk_sz);
        assert(st == kometa_av::AvStatus.VideoFrame);
        assert(frame_yuv_crc32(g_frm) == exp_crcs[i]);
        verify_telem_valid(telem, exp_ftypes[i]);
        verify_frame_rgba_and_scopes(g_frm, rgba, wf);
    }
    assert(step_av_video_telem_chunked(sess, vid, g_frm, telem, raw, chunk_sz) == kometa_av::AvStatus.Eos);

    let hist = kometa_av::av_bitrate_history(sess);
    assert(hist.count == exp_crcs.len as! i32);

    // Seek/rewind and re-verify target frame in small chunks.
    assert(kometa_av::av_seek_video_us(sess, vid, seek_pts) == kometa_av::AvStatus.Ok);
    assert(step_av_video_telem_chunked(sess, vid, g_frm, telem, raw, chunk_sz) == kometa_av::AvStatus.VideoFrame);
    assert(frame_yuv_crc32(g_frm) == exp_crcs[seek_idx]);
}

fn test_session_chunked_video_containers() {
    var stream: u8[>..] = [];

    // 1. IVF VP8 in 64-byte chunks + FrameTelemetry + BitrateHistory + scopes + seek(0).
    const VP8_CRC: u32[3] = [0x5a612d1e, 0x07786716, 0x349f629e];
    const VP8_FT: kometa_video::CodecFrameType[3] = [
        kometa_video::CodecFrameType.Intra,
        kometa_video::CodecFrameType.Inter,
        kometa_video::CodecFrameType.Inter,
    ];
    build_ivf_vp8(stream);
    run_session_video_chunked_telem(
        stream[..], 64, kometa_av::AvContainer.Ivf, kometa_tv::VideoCodec.Vp8,
        VP8_CRC[..], VP8_FT[..], 0, 0,
    );

    // 2. IVF VP9 in 96-byte chunks + FrameTelemetry + BitrateHistory + scopes + seek(0).
    const VP9_CRC: u32[4] = [0x289c1a3c, 0x289c1a3c, 0x3adf27f5, 0x32bec3b6];
    const VP9_FT: kometa_video::CodecFrameType[4] = [
        kometa_video::CodecFrameType.Intra,
        kometa_video::CodecFrameType.Inter,
        kometa_video::CodecFrameType.Inter,
        kometa_video::CodecFrameType.Inter,
    ];
    build_ivf_vp9(stream);
    run_session_video_chunked_telem(
        stream[..], 96, kometa_av::AvContainer.Ivf, kometa_tv::VideoCodec.Vp9,
        VP9_CRC[..], VP9_FT[..], 0, 0,
    );

    // 3. WebM VP9 in 160-byte chunks + seek(80_000) -> frame 2.
    build_vp9_webm(stream, false);
    run_session_video_chunked_telem(
        stream[..], 160, kometa_av::AvContainer.Webm, kometa_tv::VideoCodec.Vp9,
        VP9_CRC[..], VP9_FT[..], 80_000, 2,
    );

    // 4. MP4 (moov at end, 80 KB mdat padding) in 256-byte chunks + seek(80_000) -> frame 2.
    build_vp9_mp4_moov_end(stream, 80_000);
    run_session_video_chunked_telem(
        stream[..], 256, kometa_av::AvContainer.Mp4, kometa_tv::VideoCodec.Vp9,
        VP9_CRC[..], VP9_FT[..], 80_000, 2,
    );
}

fn test_session_chunked_annexb_h264() {
    var vid = make_video_work();
    var sess = kometa_av::AvSession { .. };
    var telem = kometa_video::FrameTelemetry { .. };
    var stream: u8[>..] = [];
    var rgba:   u8[>..] = [];
    var wf:     u8[>..] = [];

    const H264_CRC: u32[5] = [0xd89050d0, 0xfdcb55a8, 0xcd597262, 0x83477629, 0xe59f6195];
    build_annexb_h264(stream);

    let init_st = kometa_av::av_reset_video(sess, vid, stream.len);
    assert(pump_av_video_chunked(sess, vid, stream[..], init_st, 128) == kometa_av::AvStatus.Ready);
    let info = kometa_av::av_info(sess);
    assert(info.container == kometa_av::AvContainer.AnnexBH264 && info.video_codec == kometa_tv::VideoCodec.H264);

    kometa_av::av_set_telemetry_enabled(sess, true);
    for i in 5 {
        assert(step_av_video_telem_chunked(sess, vid, g_frm, telem, stream[..], 128) == kometa_av::AvStatus.VideoFrame);
        assert(g_frm.width == 32 && g_frm.height == 24);
        assert(frame_yuv_crc32(g_frm) == H264_CRC[i]);
        assert(telem.enabled && telem.cells.len == 4);
        verify_frame_rgba_and_scopes(g_frm, rgba, wf);
    }
    assert(step_av_video_telem_chunked(sess, vid, g_frm, telem, stream[..], 128) == kometa_av::AvStatus.Eos);
    assert(kometa_av::av_bitrate_history(sess).count == 7);

    // Seek to 0 rewinds Annex-B stream and resets H.264 DPB cleanly.
    assert(kometa_av::av_seek_video_us(sess, vid, 0) == kometa_av::AvStatus.Ok);
    assert(step_av_video_telem_chunked(sess, vid, g_frm, telem, stream[..], 128) == kometa_av::AvStatus.VideoFrame);
    assert(frame_yuv_crc32(g_frm) == H264_CRC[0]);
}

fn step_av_audio_chunked(
    s:        kometa_av::AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    work:     kometa_av::AvWork&,
    analyzer: kometa_av::AudioAnalyzer&,
    raw:      const u8[:],
    chunk_sz: i64,
) -> i64, kometa_av::AvStatus {
    loop {
        let nf, st = kometa_av::av_step_audio_with_analyzer(s, work, g_pcm[..], analyzer);
        if st == kometa_av::AvStatus.NeedRead {
            let fst = pump_av_full_chunked(s, vid, work, raw, st, chunk_sz);
            assert(fst == kometa_av::AvStatus.Ok);
            continue;
        }
        return nf, st;
    }
}

fn step_av_video_full_chunked(
    s:        kometa_av::AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    frm:      kometa_video::VideoFrame&,
    telem:    kometa_video::FrameTelemetry&,
    raw:      const u8[:],
    chunk_sz: i64,
) -> kometa_av::AvStatus {
    loop {
        let st = kometa_av::av_step_video_with_telemetry(s, vid, frm, telem);
        if st == kometa_av::AvStatus.NeedRead {
            var w = kometa_av::AvWork { frame: frm, audio_ds: g_audio_ds, audio_dec: g_audio_dec };
            let fst = pump_av_full_chunked(s, vid, w, raw, st, chunk_sz);
            assert(fst == kometa_av::AvStatus.Ok);
            continue;
        }
        return st;
    }
}

fn test_session_chunked_av_and_audio_analyzer() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var telem = kometa_video::FrameTelemetry { .. };
    var webm: u8[>..] = [];
    var rgba: u8[>..] = [];
    var wf:   u8[>..] = [];

    build_vp9_webm(webm, true);
    let init_st = kometa_av::av_reset(sess, vid, work, webm.len, true);
    assert(pump_av_full_chunked(sess, vid, work, webm[..], init_st, 192) == kometa_av::AvStatus.Ready);

    let info = kometa_av::av_info(sess);
    assert(info.container == kometa_av::AvContainer.Webm && info.has_video && info.has_audio);
    assert(info.sample_rate == 48_000 && info.channels == 2);

    kometa_av::audio_analyzer_init(g_analyzer, info.sample_rate, info.channels);
    assert(g_analyzer.ready);
    kometa_av::av_set_telemetry_enabled(sess, true);

    var v_frames: i64 = 0;
    for _ in 8 {
        let vst = step_av_video_full_chunked(sess, vid, work.frame, telem, webm[..], 192);
        if vst == kometa_av::AvStatus.Eos { break; }
        assert(vst == kometa_av::AvStatus.VideoFrame);
        verify_frame_rgba_and_scopes(work.frame, rgba, wf);
        v_frames += 1;
    }
    assert(v_frames == 4);

    var a_frames: i64 = 0;
    for _ in 64 {
        let nf, ast = step_av_audio_chunked(sess, vid, work, g_analyzer, webm[..], 192);
        if ast == kometa_av::AvStatus.Eos { break; }
        assert(ast == kometa_av::AvStatus.AudioPcm && nf > 0);
        a_frames += nf;
    }
    assert(a_frames > 0 && g_analyzer.fft_filled > 0);
    assert(kometa_dsp::dsp_is_finite(g_analyzer.momentary_lufs));
    assert(kometa_dsp::dsp_is_finite(g_analyzer.true_peak_db));

    let hist = kometa_av::av_bitrate_history(sess);
    assert(hist.count == 4 && kometa_video::bitrate_history_kbps(hist) > 0);

    // Seek both tracks to 0 and verify clean restart.
    var sst = kometa_av::av_seek_us(sess, vid, work, 0);
    if sst == kometa_av::AvStatus.NeedRead {
        sst = pump_av_full_chunked(sess, vid, work, webm[..], sst, 192);
    }
    assert(sst == kometa_av::AvStatus.Ok);
    assert(step_av_video_full_chunked(sess, vid, work.frame, telem, webm[..], 192) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 0);
    let nf_seek, ast_seek = step_av_audio_chunked(sess, vid, work, g_analyzer, webm[..], 192);
    assert(ast_seek == kometa_av::AvStatus.AudioPcm && nf_seek > 0);
}

fn test_audio_analyzer_sine_headless() {
    kometa_av::audio_analyzer_init(g_analyzer, 48_000, 2);
    assert(g_analyzer.ready);
    var sine: f32[2048] = [0.0; 2048];
    var sidx: i64       = 0;
    for _ in 20 {
        for f in 1024 {
            let phase = kometa_dsp::DSP_TAU * 1000.0 * (sidx + f) / 48_000.0;
            let v = (0.5 * kometa_dsp::dsp_sin(phase)) as f32;
            sine[f * 2] = v;
            sine[f * 2 + 1] = v;
        }
        sidx += 1024;
        kometa_av::audio_analyzer_push_pcm(g_analyzer, sine[..], 1024, 2);
    }
    assert(g_analyzer.bands[18] > 0.7 && g_analyzer.corr_lr > 0.9);
    assert(g_analyzer.momentary_lufs > -20.0 && g_analyzer.momentary_lufs < 0.0);
    kometa_av::audio_analyzer_decay(g_analyzer, 200_000);
    assert(g_analyzer.bands[18] < 0.99);
}

fn find_fixture(name: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    out.append("benches/data/");
    out.append(name);
    if file_exists(out[..]) { return true; }
    out.clear();
    out.append("../benches/data/");
    out.append(name);
    return file_exists(out[..]);
}

fn test_real_fixture_chunked_if_present() {
    var path: u8[>..] = [];
    if !find_fixture("sample_av.mp4", path) { return; }

    var raw: u8[>..] = [];
    let got = read_file(path[..], 0, 4_194_304, raw);
    guard got > 0 else { return; }

    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var telem = kometa_video::FrameTelemetry { .. };
    var rgba: u8[>..] = [];
    var wf:   u8[>..] = [];

    let init_st = kometa_av::av_reset(sess, vid, work, raw.len, true);
    assert(pump_av_full_chunked(sess, vid, work, raw[..], init_st, 512) == kometa_av::AvStatus.Ready);
    let info = kometa_av::av_info(sess);
    assert(info.container == kometa_av::AvContainer.Mp4 && info.has_video && info.has_audio);

    kometa_av::audio_analyzer_init(g_analyzer, info.sample_rate, info.channels);
    kometa_av::av_set_telemetry_enabled(sess, true);

    for _ in 3 {
        assert(step_av_video_full_chunked(sess, vid, work.frame, telem, raw[..], 512) == kometa_av::AvStatus.VideoFrame);
        assert(telem.enabled && telem.cells.len > 0);
        verify_frame_rgba_and_scopes(work.frame, rgba, wf);
    }
    let nf, ast = step_av_audio_chunked(sess, vid, work, g_analyzer, raw[..], 512);
    assert(ast == kometa_av::AvStatus.AudioPcm && nf > 0 && g_analyzer.fft_filled > 0);

    var sst = kometa_av::av_seek_us(sess, vid, work, 1_500_000);
    if sst == kometa_av::AvStatus.NeedRead {
        sst = pump_av_full_chunked(sess, vid, work, raw[..], sst, 512);
    }
    assert(sst == kometa_av::AvStatus.Ok);
    assert(step_av_video_full_chunked(sess, vid, work.frame, telem, raw[..], 512) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us >= 1_500_000);
}

fn main() {
    test_pipeline_chunked_streaming_and_reset();
    test_session_chunked_video_containers();
    test_session_chunked_annexb_h264();
    test_session_chunked_av_and_audio_analyzer();
    test_audio_analyzer_sine_headless();
    test_real_fixture_chunked_if_present();
    print("av stream tests ok\n");
}
