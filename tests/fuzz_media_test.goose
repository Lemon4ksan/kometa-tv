// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: fuzz media tests ok

import std;
import kometa_tv from "..";
import av from "../av";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.2.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";

var g_vp8:         kometa_video::Vp8Decoder     = kometa_video::Vp8Decoder { .. };
var g_vp9:         kometa_video::Vp9Decoder     = kometa_video::Vp9Decoder { .. };
var g_vp9_work:    kometa_video::Vp9TileWork    = kometa_video::Vp9TileWork { .. };
var g_h264:        kometa_video::H264Decoder    = kometa_video::H264Decoder { .. };
var g_dpb:         kometa_video::H264Dpb        = kometa_video::H264Dpb {};
var g_ctx:         kometa_video::H264FrameCtx   = kometa_video::H264FrameCtx {};
var g_av1:         kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_av1_work:    kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_av1_rf:      kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_av1_wm:      kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_av1_lr:      kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_anim_dec:    kometa_tv::AnimImageDecoder  = kometa_tv::AnimImageDecoder {};
var g_anim_canvas: kometa_tv::AnimCanvas        = kometa_tv::AnimCanvas {};
var g_frm:         kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };
var g_audio_ds:    kometa::DeckSource           = kometa::DeckSource { .. };
var g_audio_dec:   kometa_codec::AudioDecoder   = kometa_codec::AudioDecoder { .. };
var g_vdec:        kometa_tv::VideoDecoder      = kometa_tv::VideoDecoder { .. };
var g_telem:       kometa_video::FrameTelemetry = kometa_video::FrameTelemetry { .. };
var g_analyzer:    kometa_av::AudioAnalyzer     = kometa_av::AudioAnalyzer { .. };
var g_cues_out:    kometa_tv::WebmCuePoint[>..] = [];
var g_unpack:      u8[>..]                      = [];
var g_scope_out:   u8[>..]                      = [];
var g_lzw_out:     u8[>..]                      = [];

struct Prng {
    state: u32 = 0x1357_9BDF,
}

fn rng_u32(r: Prng&) -> u32 {
    var x = r.state;
    if x == 0 { x = 0x6D2B_79F5; }
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    r.state = x;
    return x;
}

fn rng_range(r: Prng&, lim: i64) -> i64 {
    guard lim > 0 else { return 0; }
    let v: i64 = rng_u32(r);
    let m = v % lim;
    return if m >= 0 && m < lim { m } else { 0 };
}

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

fn make_av_work() -> kometa_av::AvWork {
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
        let p = i * 2;
        guard p + 1 < hex.len else { break; }
        out.push((hex_nibble(hex[p]) << 4) | hex_nibble(hex[p + 1]));
    }
}

fn push_be16(out: u8[>..]&, v: u32) {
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
    push_be32(out, ((v >> 32) & 0xFFFF_FFFF) as! u32);
    push_be32(out, (v & 0xFFFF_FFFF) as! u32);
}

fn push_le16(out: u8[>..]&, v: u32) {
    out.push((v & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
}

fn push_le24(out: u8[>..]&, v: u32) {
    out.push((v & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push(((v >> 16) & 0xFF) as! u8);
}

fn push_le32(out: u8[>..]&, v: u32) {
    push_le16(out, v & 0xFFFF);
    push_le16(out, (v >> 16) & 0xFFFF);
}

fn push_le64(out: u8[>..]&, v: u64) {
    push_le32(out, (v & 0xFFFF_FFFF) as! u32);
    push_le32(out, ((v >> 32) & 0xFFFF_FFFF) as! u32);
}

fn wrap_box(tag: const u8[:], body: u8[>..]&) {
    var tmp: u8[>..] = [];
    push_be32(tmp, (body.len + 8) as! u32);
    tmp.append(tag);
    tmp.append(body[..]);
    body.clear();
    body.append(tmp[..]);
}

fn push_box(out: u8[>..]&, tag: const u8[:], body: const u8[:]) {
    push_be32(out, (body.len + 8) as! u32);
    out.append(tag);
    out.append(body);
}

fn fill_random_bytes(r: Prng&, out: u8[>..]&, n: i64) {
    out.clear();
    for _ in n {
        out.push((rng_u32(r) & 0xFF) as! u8);
    }
}

fn mutate_buf_bytes(r: Prng&, buf: u8[>..]&, flips: i64) {
    guard buf.len > 0 else { return; }
    for _ in flips {
        let idx = rng_range(r, buf.len);
        guard idx >= 0 && idx < buf.len else { return; }
        buf[idx] ^= ((rng_u32(r) & 0xFE) | 1) as! u8;
    }
}

fn make_mutated_input(r: Prng&, seed: const u8[:], out: u8[>..]&, mode: i64, max_rand: i64) {
    out.clear();
    if mode == 0 {
        let n = rng_range(r, 8);
        fill_random_bytes(r, out, n);
        return;
    }
    if mode == 1 {
        let cut = rng_range(r, seed.len + 1);
        out.append(kometa_tv::slice_range(seed, 0, cut));
        return;
    }
    if mode == 2 {
        out.append(seed);
        mutate_buf_bytes(r, out, 1 + rng_range(r, 10));
        return;
    }
    fill_random_bytes(r, out, rng_range(r, max_rand));
}

fn is_clean_video_err(err: kometa_video::VideoError) -> bool {
    return kometa_video::ok(err) || err == kometa_video::VideoError.InvalidDimensions ||
        err == kometa_video::VideoError.BufferTooSmall || err == kometa_video::VideoError.UnsupportedFormat ||
        err == kometa_video::VideoError.InvalidHeader || err == kometa_video::VideoError.CorruptedBitstream ||
        err == kometa_video::VideoError.NeedMoreInput || err == kometa_video::VideoError.Eos;
}

fn is_clean_demux_st(st: kometa_tv::DemuxStatus) -> bool {
    return st == kometa_tv::DemuxStatus.Ok || st == kometa_tv::DemuxStatus.End ||
        st == kometa_tv::DemuxStatus.NeedMoreInput || st == kometa_tv::DemuxStatus.InvalidHeader ||
        st == kometa_tv::DemuxStatus.Corrupted;
}

fn load_h264_parts(sps: u8[>..]&, pps: u8[>..]&, idr: u8[>..]&) {
    sps.clear();
    pps.clear();
    idr.clear();
    hex_append(sps, "6742c00ad9097e5c0440000003004000000c83c48992");
    hex_append(pps, "68cb83cb20");
    hex_append(idr, "658884087c4222a00c0843f01d48007d9996640005accd228d07c9dfe0e843322a1119771565b9f05b23725387d9dfec0ea748e9a2bfe85ab8d0a91fcebad58b2f3ed5e8947b727a7a87a4a983f3fbe48b4ed85bb6f81000100c716140cc0800556491a088791e7835c2a38fc3cffe70a791434540bd6e8192dbd46194ffe0879782d0dfffb8e0acc7654697588c20d7614e3c000401f01644a955dcb48cb37c7ffe17f99915088cb004117229c3eddfe9d4c245515aeec332b468d6af50dd1283a5bfdb3a4b4c7907506b94ddea56e1e4546fad3b4e4c9a0ea91a742a48f36030001a40008060678d01bd104ffdec55c24b984b4d4814957f7d674dbd072b7ffb92eec8ed9cdfcb2ce029c651e1bc71ffce24bd24c9cffefc8007c21f868e4e5abff3c3c44001440202c98bb9c9517724800380971e0580e007012e1c0b1f8fff0d4f0002befecf1e071080060c4417b439742599dc2d0130567707404c40");
}

fn build_avcc_cfg(sps: const u8[:], pps: const u8[:], out: u8[>..]&) {
    out.clear();
    guard sps.len >= 4 else { return; }
    out.push(1);
    out.push(sps[1]);
    out.push(sps[2]);
    out.push(sps[3]);
    out.push(0xFF);
    out.push(0xE1);
    push_be16(out, sps.len as! u32);
    out.append(sps);
    out.push(1);
    push_be16(out, pps.len as! u32);
    out.append(pps);
}

fn load_h264_annexb_seed(kind: i64, pkt: u8[>..]&) {
    pkt.clear();
    if kind == 0 {
        hex_append(pkt, "000000016742c00ad9097e5c0440000003004000000c83c489920000000168cb83cb2000000001658884087c4222a00c0843f01d48007d9996640005accd228d07c9dfe0e843322a1119771565b9f05b23725387d9dfec0ea748e9a2bfe85ab8d0a91fcebad58b2f3ed5e8947b727a7a87a4a983f3fbe48b4ed85bb6f81000100c716140cc0800556491a088791e7835c2a38fc3cffe70a791434540bd6e8192dbd46194ffe0879782d0dfffb8e0acc7654697588c20d7614e3c000401f01644a955dcb48cb37c7ffe17f99915088cb004117229c3eddfe9d4c245515aeec332b468d6af50dd1283a5bfdb3a4b4c7907506b94ddea56e1e4546fad3b4e4c9a0ea91a742a48f36030001a40008060678d01bd104ffdec55c24b984b4d4814957f7d674dbd072b7ffb92eec8ed9cdfcb2ce029c651e1bc71ffce24bd24c9cffefc8007c21f868e4e5abff3c3c44001440202c98bb9c9517724800380971e0580e007012e1c0b1f8fff0d4f0002befecf1e071080060c4417b439742599dc2d0130567707404c40");
        return;
    }
    hex_append(pkt, "00000001674d400aeca4bf2e0220000003002000000641e244b2c00000000168ebe1b2c8000000016588840035ff0ba94d1ca73840f7d5e4ec673dcf07176c7e8c62900341526521da9f7813a5bff1e5a50a9237a958f9cb5e15aec221119247fb33e961d555290e676c41add684faff4292b161b87201fc518ed85c5671783b8dd934b77540e3cf27ddf5e9374b4bfe044b7c64eb0e0163784263fe0b9c686b844690e6b55fb6b0e7d1493428624e9ce93e61991ee24baba9a958105fb374875ed431f03f0afeaf7d776703f67d800a662d5daebd115899a27b5a785ff72b3d4df0c61bf500928793063c5d4c4dc941f0e4b8d618039371590e2902d701868050484230b450004d4a833348989c73547ed695e5fd37035c76ce0e938287ec66275469cd653fa6e1bb8ced50b1b27bf04daae9510dd4c476366df3348d3a9ef7b2ee08ed6ab5545e6160f54d30ce5a4a7e8eb55a3373a29ec99b8e1869880858341c6de5a562432b7fbc7bfa0fd3dce150aa3ed64694554e4a60981503883a83fec49b3184b7b8a7a90c698374d9e944b7b04256b6b537d07ae1a082f9ae7d7de440d3a7d15e9851bc569015eb7d8e5b88bee6f9cfc7a4a4def485fe19c908f6b68b170207287de8e316901c58c66082029c3abe3af677951d3e7a37dbba8e75fb87c90ccae8509a6ba68ccb5881");
}

fn load_vp8_seed(kind: i64, pkt: u8[>..]&) {
    pkt.clear();
    if kind == 0 {
        hex_append(pkt, "1013009d012a2000180000470885858885848802020275ba24c1be03f82bfa8dcd85a5fdb0fd3bca09f01fc47f897e0a6f48fe99fe107b80ff01e701fe9bed4dfc07fc97f01ea01f501fe29d603fc07f80fa0dff78fe41f003fa67e8277713f01fc12fd9ee98ff4072427d47f1db440ff31fc1efd899e5dc798fd77f157d42fc45ec03fa4ffd87f28bfacf200fe80fb59341d3f59f696824ab565c6cf457b7d88800feffff16f88087550c43f6627c2aefaa3b8d0eb1b8bf7b2a51ab43c007c19ff8b294bd48a18347cf73661be5c1ec89fad78ce7744a96b1555722ba7ff7c3274cf011fa81f6313b532d3a162370c342deb9fb38018670ca4a7ec766fecb3b9a4d812d76001fdaf10b77ad2f1fddb219c1ee6b0f34f88e3da3e628b2fd90ddd39c288520a1337ffd9f5a500a6eb2eae30295ef7c4fec6bcfbe4c912dcfb7bc424a09bd27b6019db10d52c5d2ddfad5e89610ca3ce431fc76ca2f0656593d347f1432edfaca3a3effb25f20bf364c9feec9fa87c5248ea7360bbb07fabb6e35f9407ffd36649d52b62d0c792792251809d361b4f19b9cc3fa32e2746362c528298c0ed83941ae81af343f186eed60f6c43f93ed752bbfa04ebbb6069b065dffbd07e5f9e1a1032824da041751007e72ef596fe1767778051767fcac5e5a45defe3b9953db082952c34c2c7f33a18aed029fc7f929c7de17becededea44fcf8351e051a0b5c3d48f68cb1e562f45a2f1b2b0de7cfb96a15454ea5c12c6a91ffffa8f44528bff4ee57f4c2f8da3f20fae83976530c1c3577f9625cbbf074327f3cca3487dee65e9ef5d7f34f05941102a66fd09ddf48229e83b485946b527876cb9c4e5dcb3009f35f5097ab50b38e795ff6b2691dc4f5e847105b3eaeb0c237aa7b81ff9d15f92f49d19da91fffa090d0dfc47da6ef000");
        return;
    }
    hex_append(pkt, "910300011010001e9f743223b7c3a540f0ffb36fb7ff79fe3266f27360241cc5f4177b196102fff0002c176fad8778bcf3b8fb95ecfd07a9ab1be40afd5317021be1fef1ced32d10bc7e50038ec877f11806f1e868a8ff0813f1e0449380003a1eec5b4cecd1b677dfcd30fa50d9e62559e30cb86579ff99511ae658600ccfb9081cbd200501099101000000");
}

fn load_vp9_seed(kind: i64, pkt: u8[>..]&) {
    pkt.clear();
    if kind == 0 {
        hex_append(pkt, "824983420001f001f60838241c18420001b03f62f5be9b146917aee89ebf747a61314712f12ccf2de13d4500007ef17e702ba647a9927a51e30e474e60c3ff435efe47121effd367bfd130186d6a8837e9865f528355ac9f4cde539b92564e5289b055d36f88bdf8810e07c65de99cd105689e31439b84c7a506bbc149f0f1eaf9a806598309a4ecdb4755ce1bfe9ac0727ac36c7e1611924ffb98661554926e8b59de2793eeee3b20642bf03db85a6de7a84255e13a82a8bf168b301bdcaf5cdf1b672c501f183d2802ed05d6f7bf46fbff3cdf56a97aab7f58ff8c87fd4a265401ebeffff2c1172e5ade28eafe5a6dd5c502a165e5002633a3ae8703e36f7def4dff3bfbae9e8c8b5f672112acbf2a229722e14ec121ebfb2708b7b1cd7256809b3719376834393e17656e93cbf7fe54dcd5d8cb5206cf2ec6eb16db5399c4107851983ace9de12e36f9f7d3467d1c0279c4e3f08477c35765518c1477c3d978612a0cd8b73f6fd48fed515090875fdc48713031f23cfe8ae50777f78de69dbf85b41db0d7a0e25a3dbeb56685d577ad796d17a9f639bed3f470cc6be89d0d0894db8555407ba2bc7e7e1f43d47bd3fc7932c0419354fa2b05038792bc32e830a41264fed63febd4da026f94d6a0ddb4a782956b4768be6b440c27b13b087ad3e02fed8f5792a97cd7d03982767b6a031e144cc184531b21fe8ce50522f59a9c139403053a4653ec61400b0e13319c31d34081052631b51c1bcd3841bc9693444557e15e981b231121e94220");
        return;
    }
    hex_append(pkt, "860040929c10494000032000004340");
}

fn load_av1_seed(kind: i64, pkt: u8[>..]&) {
    pkt.clear();
    if kind == 0 {
        hex_append(pkt, "12000a0b02000005157ffc4af9004032ee0b10009782020810403e00da6aa2c0b00d7034fab4129d3c82d26191ef24dd6da3f3244587d07035593dd3093e54a089de747d407fb31584727efac59ea01d789b2ef763e4b72fa4120708ea75d40e7c63d7f11943a57a1d21c85071f7efe4ba2db66ed95248bd1035055540119e44db6abec760fd6c779a4f4be6c28d14f161b061d41ed56750e66fcf250e133666f2f0313134c41c8121389df1a71b73220465a667fe3c1408ec6d8cf6364561530745c536009253083f7f207b24ed6264babc963340d32a806191766daf5f03414e398fb83d22828c3c8baeb1073378b6caf475db381d3314a2d4b4138fb2377ca113a3e821e11f1857cd80040938004491c0106c3523297ac999696e9f86412c33e860b375fbf1b6cf9a4f0b58df4003f391494216e233dce5917264281b02e9608dc10766d0e02b5f517c60cc5d386bd5e3fac69570f228c82316b4052a9fb75e3f7fcfe41b15dcfc234c99356b4b5779e81b57a3614f4fffadf454fbb21f225f80ed06fefe1ad0c39303d6534a41404eecd3e6145a4a6227d44a5102e880c22e73b12a6c8ee07bc36c0f1db720757fc5521ab3b85118675102dee5e69736d3557ef33dccf4217afa0d6df2a2226415092c8591cd88cdc19d7ee02f9c78f332936bffaee6dac7a4d13dfa3d383da7af143b2daf087f46d433514789b1ddc6281d6ee3cbb6f1d5f3ff678b60519c6719d950b7cbdb10ce82c7e7781825a9085871633173ad582f9728d142c9c2ee397fdb871aa169cbab504f8c87d07276b190eb7070204d0f3c7f8a84fd1a494d2904477a6b93cfa65e99c1b5ad02230bd98431a72f6d556fd362dee21c9b3bbd62fb325c2ff4a6511beeb246b7cd52e872b734c692afcd8561b8f0fb9b631c7ffafa65659a23c410e3ef4a839ff3be539738f7119b1bf203ae87b49897be2f2b89ba7a249994c7d0d7cf07fd7ec42b93a4fd1ecd5ba3fdbee2f5ea4928534755416792439e999fdcd82f7bb69c77d2200e1968ada685fcea74ceab999de17100ca4a23fc62955104d785363c82a94eed83198081e6da915207b1cfe04546e7cae44112622eb07860149ec8113ea3324a5406d3bd99907468d682921906ffcb7b5f1d8e3fbbe17911f024352cea963cf55b4f902ae157877e962d712c0f47f6b8131f620e81dcc4ac830a84b47d274ef423285178699eca770c1113e8e3ed31e662f23d5e262afcaa3e47847a09d564228adaa6f6362680c975d81c0300e2d5bab3bebe5daf5da49452244cd9b805ef3927a47c171d8c81107576dbeb9248d5d897854bed9bc2fa7238a412b99a28213922e7bd641ff021211dfeb5501506456b9ef0c86780f9f946d6c1af54f06ff4be0d9be89efb8252dd0e277b1ab5dfeb043923b2aebba689e8780466c179443c679aaf3892c0c4e2931b16ac7be4e0c224755fafcd780316087c063dbc44a443af3137bb2e3509c8773eb3712c2d058de16693b420b4326a489232075b30f92f19fbdad3768766d0b964c9f077eea86cfb459b211370537b5ded3e9be254973317226fb7a1a2ecafb0701572a8d658c687fb03fc19de82af77028244f23344c710f937f0cda773a1a8b695d85393a77c6612529c0b2d9afaaa4b0f9a48dac460ac101f3e13057a6d92fb11dcddac19aa6d0b234e80476e6cb88b5fc4208bce019bc469d5ea6b8cc93003a64d28582878202af1ccfef1b17a426535ab3b44d4906030f6454a76e36de4b6240f2b4d315a21c270719b2b98d2b3763495dc9a34523c28af5d7a353f774c9eb1468f288f9b3d1a0dbed26fea48dce2d2c35671129365826f03cf06ace8459587f03222681cff27f9776f23c69cf2addcc9cb51aebe59e3518a125d2699b11cd0b2e7d60d53c4903d4eac611990b8f56b21194ab24ee872268a85d0a5ad5c69d73879b40795981a6c48c0105a46b9c8b4f2654979aaae945f6c367d3869a4f610a3740cd7aef035c06bbf10f2278b4280ca3925ad4a30427418ee24726e06024fcedddf07b7ccc0c7f6923c047cb4afd91663a6f27d280ca0e1a83e4a89ae960f22c578f82fc98032bb41b981a673f4c820521508c4b8696a50e25e3eece7c23a27eab58923ad7940605804722d386e797018ac9737c98b6");
        return;
    }
    hex_append(pkt, "12001a01c8");
}

fn build_mp4_seed(out: u8[>..]&) {
    out.clear();
    var sps: u8[>..] = [];
    var pps: u8[>..] = [];
    var idr: u8[>..] = [];
    var tmp: u8[>..] = [];
    var e:   u8[>..] = [];
    load_h264_parts(sps, pps, idr);
    hex_append(out, "000000106674797069736f6d00000000");
    let mdat_off: u32 = (out.len + 8) as! u32;
    push_be32(tmp, idr.len as! u32);
    tmp.append(idr[..]);
    let pkt_sz: u32 = tmp.len as! u32;
    wrap_box("mdat", tmp);
    out.append(tmp[..]);
    build_avcc_cfg(sps[..], pps[..], tmp);
    wrap_box("avcC", tmp);
    hex_append(e, "00000000000000010000000000000000000000000000000000200018004800000048000000000000000100000000000000000000000000000000000000000000000000000000000000000018ffff");
    e.append(tmp[..]);
    wrap_box("avc1", e);
    tmp.clear();
    push_be32(tmp, 0);
    push_be32(tmp, 1);
    tmp.append(e[..]);
    wrap_box("stsd", tmp);
    hex_append(tmp, "0000001873747473000000000000000100000001000000280000001c737473630000000000000001000000010000000100000001");
    push_be32(tmp, 20);
    tmp.append("stsz");
    push_be32(tmp, 0);
    push_be32(tmp, pkt_sz);
    push_be32(tmp, 1);
    push_be32(tmp, 20);
    tmp.append("stco");
    push_be32(tmp, 0);
    push_be32(tmp, 1);
    push_be32(tmp, mdat_off);
    wrap_box("stbl", tmp);
    wrap_box("minf", tmp);
    e.clear();
    hex_append(e, "0000001c6d646864000000000000000000000000000003e8000000280000001468646c72000000000000000076696465");
    e.append(tmp[..]);
    wrap_box("mdia", e);
    tmp.clear();
    hex_append(tmp, "00000018746b686400000000000000000000000000000001");
    tmp.append(e[..]);
    wrap_box("trak", tmp);
    wrap_box("moov", tmp);
    out.append(tmp[..]);
}

fn build_fmp4_seed(out: u8[>..]&) {
    out.clear();
    var sps:  u8[>..] = [];
    var pps:  u8[>..] = [];
    var idr:  u8[>..] = [];
    var avcc: u8[>..] = [];
    load_h264_parts(sps, pps, idr);
    hex_append(out, "000000106674797069736f3500000000");
    build_avcc_cfg(sps[..], pps[..], avcc);
    wrap_box("avcC", avcc);
    var e: u8[>..] = [];
    hex_append(e, "00000000000000010000000000000000000000000000000000200018004800000048000000000000000100000000000000000000000000000000000000000000000000000000000000000018ffff");
    e.append(avcc[..]);
    wrap_box("avc1", e);
    var stbl: u8[>..] = [];
    push_be32(stbl, 0);
    push_be32(stbl, 1);
    stbl.append(e[..]);
    wrap_box("stsd", stbl);
    wrap_box("stbl", stbl);
    wrap_box("minf", stbl);
    var mdia: u8[>..] = [];
    hex_append(mdia, "0000001c6d646864000000000000000000000000000003e8000000000000001468646c72000000000000000076696465");
    mdia.append(stbl[..]);
    wrap_box("mdia", mdia);
    var trak: u8[>..] = [];
    hex_append(trak, "00000018746b686400000000000000000000000000000001");
    trak.append(mdia[..]);
    wrap_box("trak", trak);
    var trex: u8[>..] = [];
    push_be32(trex, 0);
    push_be32(trex, 1);
    push_be32(trex, 1);
    push_be32(trex, 40);
    push_be32(trex, 0);
    push_be32(trex, 0x00010000);
    wrap_box("trex", trex);
    wrap_box("mvex", trex);
    var moov: u8[>..] = [];
    moov.append(trak[..]);
    moov.append(trex[..]);
    wrap_box("moov", moov);
    out.append(moov[..]);

    var pkt: u8[>..] = [];
    push_be32(pkt, idr.len as! u32);
    pkt.append(idr[..]);
    var tfhd: u8[>..] = [];
    push_be32(tfhd, 0x020000);
    push_be32(tfhd, 1);
    wrap_box("tfhd", tfhd);
    var trun: u8[>..] = [];
    push_be32(trun, 0x000201);
    push_be32(trun, 1);
    push_be32(trun, 80);
    push_be32(trun, pkt.len as! u32);
    wrap_box("trun", trun);
    var traf: u8[>..] = [];
    traf.append(tfhd[..]);
    traf.append(trun[..]);
    wrap_box("traf", traf);
    wrap_box("moof", traf);
    out.append(traf[..]);
    push_box(out, "mdat", pkt[..]);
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
    const B: u8[1] = [v];
    ebml_write_elem(out, id, B[..]);
}

fn ebml_write_u16_be(out: u8[>..]&, id: u32, v: u32) {
    const B: u8[2] = [((v >> 8) & 0xFF) as! u8, (v & 0xFF) as! u8];
    ebml_write_elem(out, id, B[..]);
}

fn build_webm_seed(out: u8[>..]&) {
    out.clear();
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "webm");
    ebml_write_elem(out, 0x1A45DFA3, ebml_body[..]);

    var info_body: u8[>..] = [];
    const TC: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC[..]);

    var vid: u8[>..] = [];
    ebml_write_u16_be(vid, 0xB0, 32);
    ebml_write_u16_be(vid, 0xBA, 24);
    var trk: u8[>..] = [];
    ebml_write_u8(trk, 0xD7, 1);
    ebml_write_u8(trk, 0x83, 1);
    ebml_write_elem(trk, 0x86, "V_VP8");
    ebml_write_elem(trk, 0xE0, vid[..]);
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, trk[..]);

    var vp8: u8[>..] = [];
    load_vp8_seed(0, vp8);
    var blk: u8[>..] = [];
    blk.push(0x81);
    push_be16(blk, 0);
    blk.push(0x80);
    blk.append(vp8[..]);

    var cl: u8[>..] = [];
    ebml_write_u8(cl, 0xE7, 0);
    ebml_write_elem(cl, 0xA3, blk[..]);

    var tp: u8[>..] = [];
    ebml_write_u8(tp, 0xF7, 1);
    ebml_write_u8(tp, 0xF1, 0);
    var cp: u8[>..] = [];
    ebml_write_u8(cp, 0xB3, 0);
    ebml_write_elem(cp, 0xB7, tp[..]);
    var cues: u8[>..] = [];
    ebml_write_elem(cues, 0xBB, cp[..]);

    var seg: u8[>..] = [];
    ebml_write_elem(seg, 0x1549A966, info_body[..]);
    ebml_write_elem(seg, 0x1654AE6B, tracks[..]);
    ebml_write_elem(seg, 0x1F43B675, cl[..]);
    ebml_write_elem(seg, 0x1C53BB6B, cues[..]);
    ebml_write_elem(out, 0x18538067, seg[..]);
}

fn build_mkv_laced_seed(out: u8[>..]&) {
    out.clear();
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "matroska");
    ebml_write_elem(out, 0x1A45DFA3, ebml_body[..]);

    var sps:  u8[>..] = [];
    var pps:  u8[>..] = [];
    var idr:  u8[>..] = [];
    var avcc: u8[>..] = [];
    load_h264_parts(sps, pps, idr);
    build_avcc_cfg(sps[..], pps[..], avcc);

    var vid: u8[>..] = [];
    ebml_write_u16_be(vid, 0xB0, 32);
    ebml_write_u16_be(vid, 0xBA, 24);
    var comp: u8[>..] = [];
    ebml_write_u8(comp, 0x4254, 3);
    const STRIP: u8[2] = [0x00, 0x00];
    ebml_write_elem(comp, 0x4255, STRIP[..]);
    var enc: u8[>..] = [];
    ebml_write_elem(enc, 0x5034, comp[..]);
    var encs: u8[>..] = [];
    ebml_write_elem(encs, 0x6240, enc[..]);

    var trk: u8[>..] = [];
    ebml_write_u8(trk, 0xD7, 1);
    ebml_write_u8(trk, 0x83, 1);
    ebml_write_elem(trk, 0x86, "V_MPEG4/ISO/AVC");
    ebml_write_elem(trk, 0x63A2, avcc[..]);
    ebml_write_elem(trk, 0xE0, vid[..]);
    ebml_write_elem(trk, 0x6D80, encs[..]);
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, trk[..]);

    // Xiph laced SimpleBlock with 2 tiny frames
    var blk: u8[>..] = [];
    blk.push(0x81);
    push_be16(blk, 0);
    blk.push(0x82); // keyframe + Xiph lacing (1 << 1)
    blk.push(1);    // count - 1 = 1 -> 2 frames
    blk.push(2);    // frame 0 len = 2
    blk.push(0xAA);
    blk.push(0xBB);
    blk.push(0xCC);
    blk.push(0xDD);

    var cl: u8[>..] = [];
    ebml_write_u8(cl, 0xE7, 0);
    ebml_write_elem(cl, 0xA3, blk[..]);
    var seg: u8[>..] = [];
    ebml_write_elem(seg, 0x1654AE6B, tracks[..]);
    ebml_write_elem(seg, 0x1F43B675, cl[..]);
    ebml_write_elem(out, 0x18538067, seg[..]);
}

fn build_ivf_seed(fourcc: const u8[:], pkt: const u8[:], out: u8[>..]&) {
    out.clear();
    out.append("DKIF");
    push_le16(out, 0);
    push_le16(out, 32);
    out.append(fourcc[0..4]);
    push_le16(out, 32);
    push_le16(out, 24);
    push_le32(out, 30);
    push_le32(out, 1);
    push_le32(out, 1);
    push_le32(out, 0);
    push_le32(out, pkt.len as! u32);
    push_le64(out, 0);
    out.append(pkt);
}

fn build_gif_seed(out: u8[>..]&) {
    out.clear();
    out.append("GIF89a");
    push_le16(out, 2);
    push_le16(out, 2);
    out.push(0x81);
    out.push(0);
    out.push(0);
    const GCT: u8[12] = [10, 20, 30, 200, 50, 10, 0, 180, 90, 40, 80, 220];
    out.append(GCT[..]);
    const GCE: u8[8] = [0x21, 0xF9, 4, 5, 5, 0, 0, 0];
    out.append(GCE[..]);
    const IMG: u8[16] = [0x2C, 0, 0, 0, 0, 2, 0, 2, 0, 0, 2, 3, 0x44, 0x11, 0x22, 0];
    out.append(IMG[..]);
    out.push(0x3B);
}

fn png_crc32(data: const u8[:]) -> u32 {
    var c: u32 = 0xFFFFFFFF;
    for i in data.len {
        let b: u32 = data[i];
        c ^= b;
        for _ in 8 {
            let m: u32 = if (c & 1) != 0 { 0xEDB88320 } else { 0 };
            c = (c >> 1) ^ m;
        }
    }
    return ~c;
}

fn png_push_chunk(out: u8[>..]&, tag: const u8[:], pay: const u8[:]) {
    push_be32(out, pay.len as! u32);
    let cs = out.len;
    out.append(tag);
    out.append(pay);
    push_be32(out, png_crc32(out[cs..out.len]));
}

fn build_apng_seed(out: u8[>..]&) {
    out.clear();
    const SIG: u8[8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    out.append(SIG[..]);
    const IHDR: u8[13] = [0, 0, 0, 2, 0, 0, 0, 1, 8, 6, 0, 0, 0];
    png_push_chunk(out, "IHDR", IHDR[..]);
    const ACTL: u8[8] = [0, 0, 0, 2, 0, 0, 0, 1];
    png_push_chunk(out, "acTL", ACTL[..]);
    const FCTL: u8[26] = [0, 0, 0, 0, 0, 0, 0, 2, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0, 100, 0, 0];
    png_push_chunk(out, "fcTL", FCTL[..]);
    const RAW: u8[9] = [0, 10, 20, 30, 255, 40, 50, 60, 128];
    var z: u8[>..] = [];
    z.push(0x78);
    z.push(0x01);
    z.push(0x01);
    push_le16(z, RAW.len as! u32);
    push_le16(z, (RAW.len as! u32) ^ 0xFFFF);
    z.append(RAW[..]);
    push_be32(z, kometa_video::adler32_sum(RAW[..]));
    png_push_chunk(out, "IDAT", z[..]);
    const FCTL1: u8[26] = [0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 1, 0, 0, 0, 0, 0, 0, 0, 0, 0, 3, 0, 100, 1, 1];
    png_push_chunk(out, "fcTL", FCTL1[..]);
    var fdat: u8[>..] = [];
    push_be32(fdat, 2);
    fdat.append(z[..]);
    png_push_chunk(out, "fdAT", fdat[..]);
    var empty: u8[0] = [];
    png_push_chunk(out, "IEND", empty[..]);
}

fn webp_push_chunk(out: u8[>..]&, tag: const u8[:], pay: const u8[:]) {
    out.append(tag);
    push_le32(out, pay.len as! u32);
    out.append(pay);
    if (pay.len & 1) != 0 { out.push(0); }
}

fn build_webp_seed(out: u8[>..]&) {
    out.clear();
    var ch:   u8[>..] = [];
    var vp8x: u8[>..] = [];
    vp8x.push(0x12);
    vp8x.push(0);
    vp8x.push(0);
    vp8x.push(0);
    push_le24(vp8x, 31);
    push_le24(vp8x, 23);
    webp_push_chunk(ch, "VP8X", vp8x[..]);
    const ANIM: u8[6] = [0, 0, 0, 255, 1, 0];
    webp_push_chunk(ch, "ANIM", ANIM[..]);
    var vp8: u8[>..] = [];
    load_vp8_seed(0, vp8);
    var sub: u8[>..] = [];
    webp_push_chunk(sub, "VP8 ", vp8[..]);
    var anmf: u8[>..] = [];
    push_le24(anmf, 0);
    push_le24(anmf, 0);
    push_le24(anmf, 31);
    push_le24(anmf, 23);
    push_le24(anmf, 40);
    anmf.push(0);
    anmf.append(sub[..]);
    webp_push_chunk(ch, "ANMF", anmf[..]);
    out.append("RIFF");
    push_le32(out, (ch.len + 4) as! u32);
    out.append("WEBP");
    out.append(ch[..]);
}

fn run_pipeline_bytes(
    raw:       const u8[:],
    container: kometa_tv::VideoStreamContainer,
    mode:      kometa_tv::VideoInputMode,
    chunk_sz:  i64,
) {
    var p = kometa_tv::VideoStreamPipeline { work: make_video_work() };
    kometa_tv::pipeline_init(p, container, mode, 64);
    var pos: i64 = 0;
    let step = if chunk_sz > 0 { chunk_sz } else { raw.len + 1 };
    for _ in 64 {
        if pos < raw.len {
            let take = min(step, raw.len - pos);
            p.feed_bytes(kometa_tv::slice_range(raw, pos, take));
            pos += take;
        } else {
            p.mark_eos();
        }
        let st = p.decode_step(g_frm);
        let _ = p.stream_info();
        if st == kometa_tv::PipelineStatus.Eos || st == kometa_tv::PipelineStatus.InvalidHeader ||
            st == kometa_tv::PipelineStatus.Corrupted || st == kometa_tv::PipelineStatus.Unsupported {
            break;
        }
        if st == kometa_tv::PipelineStatus.NeedMoreInput && pos >= raw.len { break; }
    }
}

fn step_av_chunk_once(
    sess: kometa_av::AvSession&,
    vid:  kometa_tv::VideoCodecWork&,
    raw:  const u8[:],
    st:   kometa_av::AvStatus&,
) -> bool {
    if st != kometa_av::AvStatus.NeedRead { return false; }
    let nd = kometa_av::av_need(sess);
    guard nd.required && nd.offset >= 0 && nd.offset < raw.len else { return false; }
    let avail = raw.len - nd.offset;
    let cap = if nd.max_bytes > 0 && nd.max_bytes < 37 { nd.max_bytes } else { 37 };
    let take = min(avail, max(nd.min_bytes, cap));
    guard take > 0 && take <= avail else { return false; }
    st = kometa_av::av_feed_video_read(sess, vid, nd.offset, kometa_tv::slice_range(raw, nd.offset, take));
    return true;
}

fn run_av_session_chunked(raw: const u8[:]) {
    var vid = make_video_work();
    var sess = kometa_av::AvSession { .. };
    var st = kometa_av::av_reset_video(sess, vid, raw.len);
    for _ in 12 {
        if !step_av_chunk_once(sess, vid, raw, st) { break; }
    }
    if st == kometa_av::AvStatus.Ready {
        kometa_av::av_set_telemetry_enabled(sess, true);
        let _ = kometa_av::av_step_video_with_telemetry(sess, vid, g_frm, g_telem);
    }
}

fn pump_av_video_slice(sess: kometa_av::AvSession&, vid: kometa_tv::VideoCodecWork&, raw: const u8[:]) {
    for _ in 8 {
        let st = kometa_av::av_step_video_slice(sess, vid, g_frm, 4, false);
        if st == kometa_av::AvStatus.NeedRead {
            let off, take, ok = kometa_av::av_memory_next_slice(sess, raw);
            if !ok { break; }
            let _ = kometa_av::av_feed_video_read(sess, vid, off, kometa_tv::slice_range(raw, off, take));
            continue;
        }
        if st == kometa_av::AvStatus.Eos || st == kometa_av::AvStatus.Error { break; }
    }
    let _ = kometa_av::av_seek_video_us(sess, vid, 0);
}

fn run_av_session_bytes(raw: const u8[:]) {
    var vid = make_video_work();
    var work = make_av_work();
    var sess = kometa_av::AvSession { .. };
    let vst = kometa_av::av_open_video_memory(sess, vid, raw);
    assert(vst == kometa_av::AvStatus.Ready || vst == kometa_av::AvStatus.Error);
    if vst == kometa_av::AvStatus.Ready { pump_av_video_slice(sess, vid, raw); }
    let ast = kometa_av::av_open_memory(sess, vid, work, raw);
    assert(ast == kometa_av::AvStatus.Ready || ast == kometa_av::AvStatus.Error);
    if ast == kometa_av::AvStatus.Ready {
        let _ = kometa_av::av_step_video_slice(sess, vid, g_frm, 4, false);
        var pcm: f32[64] = [0.0; 64];
        let _, _ = kometa_av::av_step_audio_with_analyzer(sess, work, pcm[..], g_analyzer);
        let _ = kometa_av::av_seek_us(sess, vid, work, 0);
    }
    run_av_session_chunked(raw);
}

fn corrupt_mp4_box_off(len: i64, kind: i64) -> i64 {
    if kind == 0 { return 0; }
    if kind == 1 && len >= 32 { return 16; }
    return len - 16;
}

fn corrupt_mp4_box(r: Prng&, buf: u8[>..]&, kind: i64) {
    guard buf.len >= 16 else { return; }
    let off = corrupt_mp4_box_off(buf.len, kind);
    guard off >= 0 && off + 8 <= buf.len else { return; }
    if kind == 0 {
        let v: u8 = if (rng_u32(r) & 1) == 0 { 0xFF } else { 0 };
        buf[off] = v;
        buf[off + 1] = v;
        buf[off + 2] = 0;
        buf[off + 3] = if v == 0 { 1 } else { 0xFF };
        return;
    }
    buf[off] = 0;
    buf[off + 1] = 0;
    buf[off + 2] = 0;
    buf[off + 3] = 1;
    let tail = min(8, buf.len - (off + 8));
    for i in tail {
        buf[off + 8 + i] = 0xFF;
    }
}

fn check_mp4_case(raw: const u8[:], seg: const u8[:], chunk_sz: i64) {
    let _ = kometa_tv::mp4_probe(raw);
    var cur = kometa_tv::Mp4VideoCursor { .. };
    let st = kometa_tv::mp4_open_video(cur, raw);
    assert(is_clean_demux_st(st));
    if st.ok() {
        for _ in 8 {
            let _, nst = cur.next(raw);
            assert(is_clean_demux_st(nst));
            if !nst.ok() { break; }
        }
        let _ = kometa_tv::mp4_append_fragment(cur, seg);
        let _ = kometa_tv::mp4_find_seek_sample(cur, 1_000_000);
    }
    run_pipeline_bytes(raw, kometa_tv::VideoStreamContainer.Mp4, kometa_tv::VideoInputMode.Streaming, chunk_sz);
    run_av_session_bytes(raw);
}

fn fuzz_mp4_container() {
    var r = Prng { state: 0xAA44_1001 };
    var seed_prog: u8[>..] = [];
    var seed_frag: u8[>..] = [];
    var buf:       u8[>..] = [];
    var seg:       u8[>..] = [];
    build_mp4_seed(seed_prog);
    build_fmp4_seed(seed_frag);
    for iter in 120 {
        let base = if (iter & 1) == 0 { seed_prog[..] } else { seed_frag[..] };
        let m = iter % 5;
        if m == 4 {
            buf.clear();
            buf.append(base);
            corrupt_mp4_box(r, buf, iter % 3);
        } else {
            make_mutated_input(r, base, buf, m, 240);
        }
        make_mutated_input(r, seed_frag[..], seg, (iter + 1) % 4, 160);
        check_mp4_case(buf[..], seg[..], 17 + rng_range(r, 96));
    }
}

fn check_ebml_primitives(buf: const u8[:]) {
    let _, _, st_id = kometa_tv::ebml_read_vint_id(buf, 0, buf.len, 4, kometa_tv::DemuxStatus.NeedMoreInput);
    assert(is_clean_demux_st(st_id));
    let _, _, _, st_sz = kometa_tv::ebml_read_vint_size(buf, 0, buf.len, 8, kometa_tv::DemuxStatus.NeedMoreInput);
    assert(is_clean_demux_st(st_sz));
    let _, _, _ = kometa_tv::ebml_read_vint_signed(buf, 0, buf.len);
    let end8 = min(buf.len, 8);
    let _, _ = kometa_tv::ebml_read_uint(buf, 0, end8);
    let _, _ = kometa_tv::ebml_read_sint(buf, 0, end8);
    let _, _ = kometa_tv::ebml_read_float(buf, 0, min(buf.len, 4));
    let _, _ = kometa_tv::ebml_read_float(buf, 0, end8);
    let _, st_el = kometa_tv::ebml_next_element(buf, 0, buf.len, true);
    assert(is_clean_demux_st(st_el));
}

fn corrupt_ebml_bytes(r: Prng&, buf: u8[>..]&, kind: i64) {
    guard buf.len >= 12 else { return; }
    if kind == 0 {
        buf[4] = 0xFF;
        buf[5] = 0x00;
        return;
    }
    if kind == 1 {
        let p = rng_range(r, buf.len - 4);
        buf[p] = 0x01;
        buf[p + 1] = 0xFF;
        buf[p + 2] = 0xFF;
        buf[p + 3] = 0xFF;
        return;
    }
    // Corrupt SimpleBlock/lacing bytes near tail (cycles Xiph/Fixed/EBML)
    let tail = buf.len - 8;
    buf[tail] = 0xA3;
    buf[tail + 1] = 0x86;
    buf[tail + 2] = 0x81;
    buf[tail + 3] = 0x00;
    buf[tail + 4] = 0x00;
    buf[tail + 5] = if (kind & 1) == 0 { 0x84 } else { 0x86 };
    buf[tail + 6] = 0xFF; // 256 laced frames
    buf[tail + 7] = 0x01;
}

fn check_webm_mkv_case(raw: const u8[:], chunk_sz: i64) {
    check_ebml_primitives(raw);
    let _ = kometa_tv::webm_probe(raw);
    let info, hst = kometa_tv::webm_parse_header(raw);
    assert(is_clean_demux_st(hst));
    let _ = kometa_tv::webm_parse_cues(info, raw, 0, g_cues_out, 64);
    var cur, ost = kometa_tv::webm_open_video(raw);
    assert(is_clean_demux_st(ost));
    if ost.ok() {
        for _ in 12 {
            let pkt, nst = cur.next(raw);
            assert(is_clean_demux_st(nst));
            if !nst.ok() { break; }
            let _ = kometa_tv::webm_unpack_packet(cur.info, pkt.slice(raw), g_unpack, 65536);
        }
    }
    run_pipeline_bytes(raw, kometa_tv::VideoStreamContainer.Webm, kometa_tv::VideoInputMode.Streaming, chunk_sz);
    run_av_session_bytes(raw);
}

fn fuzz_webm_mkv_container() {
    var r = Prng { state: 0xEB31_2002 };
    var seed_webm: u8[>..] = [];
    var seed_mkv:  u8[>..] = [];
    var buf:       u8[>..] = [];
    build_webm_seed(seed_webm);
    build_mkv_laced_seed(seed_mkv);
    check_webm_mkv_case(seed_webm[..], 256);
    check_webm_mkv_case(seed_mkv[..], 256);
    for iter in 140 {
        let base = if (iter & 1) == 0 { seed_webm[..] } else { seed_mkv[..] };
        let m = iter % 5;
        if m == 4 {
            buf.clear();
            buf.append(base);
            corrupt_ebml_bytes(r, buf, iter % 3);
        } else {
            make_mutated_input(r, base, buf, m, 200);
        }
        check_webm_mkv_case(buf[..], 19 + rng_range(r, 80));
    }
    // Extreme VINT edge vectors
    const V0: u8[9] = [0x00, 0xFF, 0x01, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF];
    const V1: u8[4] = [0x10, 0x00, 0x00, 0x00];
    const V2: u8[8] = [0x01, 0x7F, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF];
    check_ebml_primitives(V0[..]);
    check_ebml_primitives(V1[..]);
    check_ebml_primitives(V2[..]);
}

fn corrupt_ivf_bytes(buf: u8[>..]&, kind: i64) {
    guard buf.len >= 44 else { return; }
    if kind == 0 {
        // hdr_len = 0xFFFF, width = 0, height = 0xFFFF
        buf[6] = 0xFF;
        buf[7] = 0xFF;
        buf[12] = 0;
        buf[13] = 0;
        return;
    }
    // Huge frame size 0xFFFFFFFF at offset 32
    buf[32] = 0xFF;
    buf[33] = 0xFF;
    buf[34] = 0xFF;
    buf[35] = 0xFF;
}

fn check_ivf_case(raw: const u8[:]) {
    let _ = kometa_tv::ivf_probe(raw);
    let info, hst = kometa_tv::ivf_parse_header(raw);
    assert(is_clean_demux_st(hst));
    var cur, ost = kometa_tv::ivf_open(raw);
    assert(is_clean_demux_st(ost));
    if ost.ok() {
        for _ in 8 {
            let pkt, nst = cur.next(raw);
            assert(is_clean_demux_st(nst));
            if !nst.ok() { break; }
            let _ = kometa_tv::ivf_detect_keyframe(info.codec, pkt.slice(raw));
        }
    }
    run_pipeline_bytes(raw, kometa_tv::VideoStreamContainer.Ivf, kometa_tv::VideoInputMode.Progressive, 0);
    run_av_session_bytes(raw);
}

fn fuzz_ivf_container() {
    var r = Prng { state: 0x1F0F_3003 };
    var pkt:      u8[>..] = [];
    var seed_vp8: u8[>..] = [];
    var seed_vp9: u8[>..] = [];
    var seed_av1: u8[>..] = [];
    var buf:      u8[>..] = [];
    load_vp8_seed(0, pkt);
    build_ivf_seed("VP80", pkt[..], seed_vp8);
    load_vp9_seed(0, pkt);
    build_ivf_seed("VP90", pkt[..], seed_vp9);
    load_av1_seed(0, pkt);
    build_ivf_seed("AV01", pkt[..], seed_av1);

    for iter in 105 {
        let sel = iter % 3;
        let base = if sel == 0 { seed_vp8[..] } else if sel == 1 { seed_vp9[..] } else { seed_av1[..] };
        let m = iter % 5;
        if m == 4 {
            buf.clear();
            buf.append(base);
            corrupt_ivf_bytes(buf, iter & 1);
        } else {
            make_mutated_input(r, base, buf, m, 160);
        }
        check_ivf_case(buf[..]);
    }
}

fn check_h264_raw_case(raw: const u8[:]) {
    var pos: i64 = 0;
    for _ in 8 {
        let _, st = kometa_tv::next_annexb_pkt(raw, pos, true);
        assert(is_clean_demux_st(st));
        if !st.ok() { break; }
    }
    kometa_video::h264_init(g_h264, g_dpb);
    var got = false;
    assert(is_clean_video_err(kometa_video::h264_decode_packet(g_h264, g_dpb, g_ctx, raw, g_frm, got)));
    for _ in 4 {
        var fg = false;
        assert(is_clean_video_err(kometa_video::h264_flush_frame(g_dpb, g_frm, fg)));
        if !fg { break; }
    }
}

fn fuzz_annexb_and_h264() {
    var r = Prng { state: 0x264B_4004 };
    var s0:  u8[>..] = [];
    var s1:  u8[>..] = [];
    var buf: u8[>..] = [];
    load_h264_annexb_seed(0, s0);
    load_h264_annexb_seed(1, s1);

    for iter in 120 {
        let base = if (iter & 1) == 0 { s0[..] } else { s1[..] };
        let m = iter % 5;
        if m == 4 {
            // Malformed SPS / PPS / slice NALs with huge Exp-Golomb zero runs
            buf.clear();
            const BAD_SPS: u8[14] = [0, 0, 0, 1, 0x67, 0x64, 0x00, 0x33, 0x00, 0x00, 0x00, 0x00, 0x01, 0xFF];
            const BAD_PPS: u8[9]  = [0, 0, 0, 1, 0x68, 0x00, 0x00, 0x00, 0x01];
            const BAD_SLC: u8[10] = [0, 0, 0, 1, 0x65, 0xFF, 0x00, 0x00, 0x80, 0x01];
            buf.append(BAD_SPS[..]);
            buf.append(BAD_PPS[..]);
            buf.append(BAD_SLC[..]);
        } else {
            make_mutated_input(r, base, buf, m, 180);
        }
        check_h264_raw_case(buf[..]);
        run_pipeline_bytes(buf[..], kometa_tv::VideoStreamContainer.AnnexBH264, kometa_tv::VideoInputMode.Progressive, 0);
        run_av_session_bytes(buf[..]);
    }
}

fn check_vp8_case(pkt: const u8[:]) {
    kometa_video::vp8_init(g_vp8);
    assert(is_clean_video_err(kometa_video::vp8_decode_frame(g_vp8, pkt, g_frm)));
}

fn check_vp9_case(pkt: const u8[:]) {
    kometa_video::vp9_init(g_vp9, g_vp9_work);
    assert(is_clean_video_err(kometa_video::vp9_decode_packet(g_vp9, g_vp9_work, pkt, g_frm)));
}

fn check_av1_case(pkt: const u8[:], extra: const u8[:]) {
    kometa_video::av1_init(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr);
    assert(is_clean_video_err(kometa_video::av1_set_extradata(g_av1, g_av1_work, extra)));
    assert(is_clean_video_err(kometa_video::av1_decode_packet(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, pkt, g_frm)));
    assert(is_clean_video_err(kometa_video::av1_decode_annexb_packet(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, pkt, g_frm)));
}

fn fuzz_vp8_vp9_av1_codecs() {
    var r = Prng { state: 0xC0DE_5005 };
    var vp8_s: u8[>..] = [];
    var vp9_s: u8[>..] = [];
    var av1_s: u8[>..] = [];
    var buf:   u8[>..] = [];
    var extra: u8[>..] = [];
    load_vp8_seed(0, vp8_s);
    load_vp9_seed(0, vp9_s);
    load_av1_seed(0, av1_s);

    for iter in 120 {
        make_mutated_input(r, vp8_s[..], buf, iter % 4, 160);
        if (iter % 15) == 14 && buf.len >= 10 {
            // Huge dimensions in VP8 keyframe tag
            buf[0] = 0x10;
            buf[3] = 0x9D;
            buf[4] = 0x01;
            buf[5] = 0x2A;
            buf[6] = 0xFF;
            buf[7] = 0x3F;
            buf[8] = 0xFF;
            buf[9] = 0x3F;
        }
        check_vp8_case(buf[..]);

        make_mutated_input(r, vp9_s[..], buf, (iter + 1) % 4, 160);
        if (iter % 15) == 14 {
            // Corrupt VP9 superframe marker
            const SF: u8[6] = [0xE3, 0xFF, 0xFF, 0xFF, 0xFF, 0xE3];
            buf.append(SF[..]);
        }
        check_vp9_case(buf[..]);

        make_mutated_input(r, av1_s[..], buf, (iter + 2) % 4, 160);
        make_mutated_input(r, av1_s[..], extra, iter % 4, 24);
        if (iter % 15) == 14 {
            // Extreme OBU LEB128 size
            const LEB: u8[10] = [0x12, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0xFF, 0x7F];
            buf.clear();
            buf.append(LEB[..]);
        }
        check_av1_case(buf[..], extra[..]);
    }
}

fn check_anim_case(raw: const u8[:]) {
    let _ = kometa_tv::anim_probe(raw);
    let _, mst = kometa_tv::anim_init_meta(g_anim_dec, raw);
    assert(is_clean_demux_st(mst));
    let _, ist = kometa_tv::anim_init(g_anim_dec, raw, g_anim_canvas);
    assert(is_clean_demux_st(ist));
    if ist.ok() {
        var meta = kometa_tv::AnimFrameMeta { .. };
        for _ in 6 {
            let nst = kometa_tv::anim_next_frame(g_anim_dec, raw, g_anim_canvas, g_vp8, g_frm, meta);
            assert(is_clean_demux_st(nst));
            if !nst.ok() { break; }
        }
        kometa_tv::anim_reset(g_anim_dec, g_anim_canvas);
    }
}

fn fuzz_anim_family(seed: const u8[:], prng_seed: u32, corrupt_kind: i64) {
    var r = Prng { state: prng_seed };
    var buf: u8[>..] = [];
    check_anim_case(seed);
    for iter in 110 {
        let m = iter % 5;
        if m == 4 {
            buf.clear();
            buf.append(seed);
            if corrupt_kind == 0 && buf.len >= 10 {
                // Huge GIF logical screen dims 65535x65535
                buf[6] = 0xFF;
                buf[7] = 0xFF;
                buf[8] = 0xFF;
                buf[9] = 0xFF;
            } else if corrupt_kind == 1 && buf.len >= 24 {
                // Huge PNG IHDR dims
                buf[16] = 0x7F;
                buf[17] = 0xFF;
                buf[20] = 0x7F;
                buf[21] = 0xFF;
            } else if corrupt_kind == 2 && buf.len >= 30 {
                // Huge WebP RIFF / VP8X dims
                buf[4] = 0xFF;
                buf[5] = 0xFF;
                buf[6] = 0xFF;
                buf[7] = 0xFF;
            }
        } else {
            make_mutated_input(r, seed, buf, m, 180);
        }
        check_anim_case(buf[..]);
    }
}

fn fuzz_gif_lzw_edge() {
    var r = Prng { state: 0x61F1_7007 };
    var buf: u8[>..] = [];
    for iter in 60 {
        fill_random_bytes(r, buf, rng_range(r, 64));
        let cs:     i32 = (iter % 12) as! i32;
        let max_px: i64 = if (iter % 10) == 0 { -1 } else if (iter % 10) == 1 { 0 } else { 256 };
        let err = kometa_video::gif_lzw_decode(cs, buf[..], g_lzw_out, max_px);
        assert(is_clean_video_err(err));
    }
}

fn fuzz_anim_images() {
    var gif:  u8[>..] = [];
    var apng: u8[>..] = [];
    var webp: u8[>..] = [];
    build_gif_seed(gif);
    build_apng_seed(apng);
    build_webp_seed(webp);
    fuzz_anim_family(gif[..], 0x1111_2222, 0);
    fuzz_anim_family(apng[..], 0x3333_4444, 1);
    fuzz_anim_family(webp[..], 0x5555_6666, 2);
    fuzz_gif_lzw_edge();
}

fn check_scope_modes(frm: const kometa_video::VideoFrame&, rgba: const u8[:], w: i32, h: i32, ow: i32, oh: i32) {
    let modes: kometa_av::ScopeViewMode[6] = [
        kometa_av::ScopeViewMode.Normal,
        kometa_av::ScopeViewMode.LumaY,
        kometa_av::ScopeViewMode.ChromaCb,
        kometa_av::ScopeViewMode.ChromaCr,
        kometa_av::ScopeViewMode.FalseColor,
        kometa_av::ScopeViewMode.Alpha,
    ];
    for i in 6 {
        let _ = kometa_av::apply_channel_view(frm, modes[i], g_scope_out);
    }
    let _ = kometa_av::compute_frame_luma_stats(rgba, w, h);
    kometa_av::render_luma_waveform(rgba, w, h, g_scope_out, ow, oh);
    kometa_av::render_rgb_parade(rgba, w, h, g_scope_out, ow, oh);
    kometa_av::render_vectorscope(rgba, w, h, g_scope_out, ow, oh);
}

fn fuzz_scopes_module() {
    var r = Prng { state: 0x5C09_8008 };
    var rgba: u8[>..] = [];
    var empty_frm = kometa_video::VideoFrame { .. };
    var empty_u8: u8[0] = [];
    check_scope_modes(empty_frm, empty_u8[..], 0, 0, 0, 0);
    check_scope_modes(empty_frm, empty_u8[..], -4, 3, -1, 1);
    check_scope_modes(empty_frm, empty_u8[..], 20000, 20000, 5000, 5000);

    var bad_frm = kometa_video::VideoFrame { .. };
    bad_frm.width = 4;
    bad_frm.height = 4;
    bad_frm.y_stride = 4;
    bad_frm.format = kometa_video::PixelFormat.Rgba8;
    const WS:  i32[6] = [0, 1, 2, 3, 17, 16385];
    const OWS: i32[6] = [0, -1, 1, 2, 3, 4097];
    const FMTS: kometa_video::PixelFormat[4] = [
        kometa_video::PixelFormat.Rgba8,
        kometa_video::PixelFormat.Yuv420p,
        kometa_video::PixelFormat.Yuv420p10le,
        kometa_video::PixelFormat.Gray8,
    ];
    for iter in 80 {
        let w = WS[iter % 6];
        let h = WS[(iter + 1) % 6];
        let ow = OWS[iter % 6];
        let oh = OWS[(iter + 2) % 6];
        fill_random_bytes(r, rgba, rng_range(r, 128));
        bad_frm.width = w;
        bad_frm.height = h;
        bad_frm.chroma_width = (w + 1) / 2;
        bad_frm.chroma_height = (h + 1) / 2;
        bad_frm.uv_stride = (w + 1) / 2;
        bad_frm.format = FMTS[iter % 4];
        bad_frm.y_data.clear();
        bad_frm.y_data.append(rgba[..]);
        bad_frm.u_data.clear();
        bad_frm.u_data.append(kometa_tv::slice_range(rgba[..], 0, rng_range(r, rgba.len + 1)));
        bad_frm.v_data.clear();
        bad_frm.v_data.append(kometa_tv::slice_range(rgba[..], 0, rng_range(r, rgba.len + 1)));
        check_scope_modes(bad_frm, rgba[..], w, h, ow, oh);
    }
}

fn check_telem_decode_case(codec: kometa_tv::VideoCodec, pkt: const u8[:], enabled: bool) {
    var work = make_video_work();
    let _ = kometa_tv::video_decoder_init(g_vdec, work, codec);
    g_telem.enabled = enabled;
    var got = false;
    let err = kometa_tv::decode_packet_with_telemetry(g_vdec, work, pkt, g_frm, got, g_telem, 0, 33333);
    assert(is_clean_video_err(err));
    var fg = false;
    let _ = g_vdec.flush_frame(work, g_frm, fg);
}

fn fuzz_telemetry_module() {
    var r = Prng { state: 0x7E1E_9009 };
    var pkt: u8[>..] = [];
    let codecs: kometa_tv::VideoCodec[5] = [
        kometa_tv::VideoCodec.Vp8,
        kometa_tv::VideoCodec.Vp9,
        kometa_tv::VideoCodec.Av1,
        kometa_tv::VideoCodec.H264,
        kometa_tv::VideoCodec.Unknown,
    ];
    for iter in 120 {
        fill_random_bytes(r, pkt, rng_range(r, 128));
        check_telem_decode_case(codecs[iter % 5], pkt[..], (iter & 1) == 0);
    }
    // Edge geometry + overflow guards on telemetry_reset_frame & bitrate_history (regression cases)
    kometa_video::telemetry_reset_frame(g_telem, 0, 0, 0, -1, kometa_video::CodecFrameType.Unknown);
    assert(g_telem.grid_cols == 0 && g_telem.grid_rows == 0 && g_telem.cells.len == 0);
    kometa_video::telemetry_reset_frame(g_telem, 0x7FFF_FFFF, 0x7FFF_FFFF, 16, 100, kometa_video::CodecFrameType.Intra);
    assert(g_telem.grid_cols == 0 && g_telem.grid_rows == 0 && g_telem.cells.len == 0);
    kometa_video::telemetry_reset_frame(g_telem, 1_000_000, 1_000_000, 1, 100, kometa_video::CodecFrameType.Inter);
    assert(g_telem.grid_cols == 0 && g_telem.grid_rows == 0 && g_telem.cells.len == 0);
    kometa_video::telemetry_reset_frame(g_telem, 16384, 16384, 1, 100, kometa_video::CodecFrameType.Inter);
    assert(g_telem.grid_cols == 0 && g_telem.grid_rows == 0 && g_telem.cells.len == 0);
    kometa_video::telemetry_record_cell(g_telem, -1, 999999, 1, 20, 0, 0);
    kometa_video::telemetry_finalize(g_telem);
    var bh = kometa_video::BitrateHistory {};
    kometa_video::bitrate_history_push(bh, -100, 0, kometa_video::CodecFrameType.Intra, 0);
    kometa_video::bitrate_history_push(bh, 0x7FFF_FFFF_FFFF_FFFF, 1000, kometa_video::CodecFrameType.Inter, 30);
    assert(kometa_video::bitrate_history_kbps(bh) >= 0);
    assert(kometa_video::bitrate_history_avg_fps(bh) >= 0.0);
}

fn assert_analyzer_finite(a: const kometa_av::AudioAnalyzer&) {
    for b in a.bands {
        assert(kometa_dsp::dsp_is_finite_f32(b));
    }
    for p in a.peaks {
        assert(kometa_dsp::dsp_is_finite_f32(p));
    }
    for w in a.wave {
        assert(kometa_dsp::dsp_is_finite_f32(w));
    }
    assert(kometa_dsp::dsp_is_finite_f32(a.corr_lr));
    assert(kometa_dsp::dsp_is_finite(a.momentary_lufs));
    assert(kometa_dsp::dsp_is_finite(a.short_term_lufs));
    assert(kometa_dsp::dsp_is_finite(a.integrated_lufs));
    assert(kometa_dsp::dsp_is_finite(a.true_peak_db));
    assert(kometa_dsp::dsp_is_finite_f32(a.peak_l_db));
    assert(kometa_dsp::dsp_is_finite_f32(a.peak_r_db));
}

fn fill_edge_pcm(pcm: f32[>..]&, n: i64, iter: i64, inf_p: f32, nan_v: f32) {
    const EDGE: f32[8] = [1.0, -1.0, 1.0e6, -1.0e6, 1.0e38, -1.0e38, 0.0, -0.0];
    pcm.clear();
    for k in n {
        let sel = (iter + k) % 11;
        if sel == 8 { pcm.push(inf_p); }
        else if sel == 9 { pcm.push(-inf_p); }
        else if sel == 10 { pcm.push(nan_v); }
        else { pcm.push(EDGE[sel % 8]); }
    }
}

fn pick_edge_frames(iter: i64) -> i64 {
    let m = iter % 7;
    if m == 0 { return 0; }
    if m == 1 { return -5; }
    return 128;
}

fn pick_edge_dt(iter: i64) -> i64 {
    let m = iter % 5;
    if m == 0 { return 0; }
    if m == 1 { return -1000; }
    if m == 2 { return 0x7FFF_FFFF_FFFF_FFFF; }
    return 20_000;
}

fn fuzz_audio_meter_module() {
    var r = Prng { state: 0xA0D1_A00A };
    kometa_av::audio_analyzer_init(g_analyzer, 0, 0);
    var z16: f32[16] = [0.0; 16];
    kometa_av::audio_analyzer_push_pcm(g_analyzer, z16[..], 8, 2);
    kometa_av::audio_analyzer_decay(g_analyzer, 16_000);

    kometa_av::audio_analyzer_init(g_analyzer, 48_000, 2);
    assert(g_analyzer.ready);
    let inf_p: f32 = (1.0e38 as f32) * 1.0e10;
    let nan_v: f32 = inf_p - inf_p;
    var pcm: f32[>..] = [];
    for iter in 80 {
        fill_edge_pcm(pcm, rng_range(r, 64), iter, inf_p, nan_v);
        kometa_av::audio_analyzer_push_pcm(g_analyzer, pcm[..], pick_edge_frames(iter), (iter % 6) - 1);
        kometa_av::audio_analyzer_decay(g_analyzer, pick_edge_dt(iter));
        assert_analyzer_finite(g_analyzer);
    }
}

fn main() {
    fuzz_mp4_container();
    fuzz_webm_mkv_container();
    fuzz_ivf_container();
    fuzz_annexb_and_h264();
    fuzz_vp8_vp9_av1_codecs();
    fuzz_anim_images();
    fuzz_scopes_module();
    fuzz_telemetry_module();
    fuzz_audio_meter_module();
    print("fuzz media tests ok\n");
}
