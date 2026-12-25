// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Bounded seed-driven single-threaded fuzz soak harness for kometa-tv containers, codecs,
// animated images, signal scopes, bitstream telemetry, and audio analyzer.
// Usage: fuzz_soak [--seed <N>] [--iters <N>]

import std;
import os;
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

var g_seed_mp4:  u8[>..] = [];
var g_seed_fmp4: u8[>..] = [];
var g_seed_webm: u8[>..] = [];
var g_seed_mkv:  u8[>..] = [];
var g_seed_ivf8: u8[>..] = [];
var g_seed_ivf9: u8[>..] = [];
var g_seed_ivf1: u8[>..] = [];
var g_seed_h264: u8[>..] = [];
var g_seed_vp8:  u8[>..] = [];
var g_seed_vp9:  u8[>..] = [];
var g_seed_av1:  u8[>..] = [];
var g_seed_gif:  u8[>..] = [];
var g_seed_apng: u8[>..] = [];
var g_seed_webp: u8[>..] = [];

struct SoakRng {
    state: u32 = 1,
}

fn rng_u32(r: SoakRng&) -> u32 {
    var x = r.state;
    if x == 0 { x = 0x6D2B_79F5; }
    x ^= x << 13;
    x ^= x >> 17;
    x ^= x << 5;
    r.state = x;
    return x;
}

fn rng_range(r: SoakRng&, lim: i64) -> i64 {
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

fn init_codec_seeds() {
    hex_append(g_seed_h264, "000000016742c00ad9097e5c0440000003004000000c83c489920000000168cb83cb2000000001658884087c4222a00c0843f01d48007d9996640005accd228d07c9dfe0e843322a1119771565b9f05b23725387d9dfec0ea748e9a2bfe85ab8d0a91fcebad58b2f3ed5e8947b727a7a87a4a983f3fbe48b4ed85bb6f81000100c716140cc0800556491a088791e7835c2a38fc3cffe70a791434540bd6e8192dbd46194ffe0879782d0dfffb8e0acc7654697588c20d7614e3c000401f01644a955dcb48cb37c7ffe17f99915088cb004117229c3eddfe9d4c245515aeec332b468d6af50dd1283a5bfdb3a4b4c7907506b94ddea56e1e4546fad3b4e4c9a0ea91a742a48f36030001a40008060678d01bd104ffdec55c24b984b4d4814957f7d674dbd072b7ffb92eec8ed9cdfcb2ce029c651e1bc71ffce24bd24c9cffefc8007c21f868e4e5abff3c3c44001440202c98bb9c9517724800380971e0580e007012e1c0b1f8fff0d4f0002befecf1e071080060c4417b439742599dc2d0130567707404c40");
    hex_append(g_seed_vp8, "1013009d012a2000180000470885858885848802020275ba24c1be03f82bfa8dcd85a5fdb0fd3bca09f01fc47f897e0a6f48fe99fe107b80ff01e701fe9bed4dfc07fc97f01ea01f501fe29d603fc07f80fa0dff78fe41f003fa67e8277713f01fc12fd9ee98ff4072427d47f1db440ff31fc1efd899e5dc798fd77f157d42fc45ec03fa4ffd87f28bfacf200fe80fb59341d3f59f696824ab565c6cf457b7d88800feffff16f88087550c43f6627c2aefaa3b8d0eb1b8bf7b2a51ab43c007c19ff8b294bd48a18347cf73661be5c1ec89fad78ce7744a96b1555722ba7ff7c3274cf011fa81f6313b532d3a162370c342deb9fb38018670ca4a7ec766fecb3b9a4d812d76001fdaf10b77ad2f1fddb219c1ee6b0f34f88e3da3e628b2fd90ddd39c288520a1337ffd9f5a500a6eb2eae30295ef7c4fec6bcfbe4c912dcfb7bc424a09bd27b6019db10d52c5d2ddfad5e89610ca3ce431fc76ca2f0656593d347f1432edfaca3a3effb25f20bf364c9feec9fa87c5248ea7360bbb07fabb6e35f9407ffd36649d52b62d0c792792251809d361b4f19b9cc3fa32e2746362c528298c0ed83941ae81af343f186eed60f6c43f93ed752bbfa04ebbb6069b065dffbd07e5f9e1a1032824da041751007e72ef596fe1767778051767fcac5e5a45defe3b9953db082952c34c2c7f33a18aed029fc7f929c7de17becededea44fcf8351e051a0b5c3d48f68cb1e562f45a2f1b2b0de7cfb96a15454ea5c12c6a91ffffa8f44528bff4ee57f4c2f8da3f20fae83976530c1c3577f9625cbbf074327f3cca3487dee65e9ef5d7f34f05941102a66fd09ddf48229e83b485946b527876cb9c4e5dcb3009f35f5097ab50b38e795ff6b2691dc4f5e847105b3eaeb0c237aa7b81ff9d15f92f49d19da91fffa090d0dfc47da6ef000");
    hex_append(g_seed_vp9, "824983420001f001f60838241c18420001b03f62f5be9b146917aee89ebf747a61314712f12ccf2de13d4500007ef17e702ba647a9927a51e30e474e60c3ff435efe47121effd367bfd130186d6a8837e9865f528355ac9f4cde539b92564e5289b055d36f88bdf8810e07c65de99cd105689e31439b84c7a506bbc149f0f1eaf9a806598309a4ecdb4755ce1bfe9ac0727ac36c7e1611924ffb98661554926e8b59de2793eeee3b20642bf03db85a6de7a84255e13a82a8bf168b301bdcaf5cdf1b672c501f183d2802ed05d6f7bf46fbff3cdf56a97aab7f58ff8c87fd4a265401ebeffff2c1172e5ade28eafe5a6dd5c502a165e5002633a3ae8703e36f7def4dff3bfbae9e8c8b5f672112acbf2a229722e14ec121ebfb2708b7b1cd7256809b3719376834393e17656e93cbf7fe54dcd5d8cb5206cf2ec6eb16db5399c4107851983ace9de12e36f9f7d3467d1c0279c4e3f08477c35765518c1477c3d978612a0cd8b73f6fd48fed515090875fd");
    hex_append(g_seed_vp9, "c48713031f23cfe8ae50777f78de69dbf85b41db0d7a0e25a3dbeb56685d577ad796d17a9f639bed3f470cc6be89d0d0894db8555407ba2bc7e7e1f43d47bd3fc7932c0419354fa2b05038792bc32e830a41264fed63febd4da026f94d6a0ddb4a782956b4768be6b440c27b13b087ad3e02fed8f5792a97cd7d03982767b6a031e144cc184531b21fe8ce50522f59a9c139403053a4653ec61400b0e13319c31d34081052631b51c1bcd3841bc9693444557e15e981b231121e94220");
    hex_append(g_seed_av1, "12000a0b02000005157ffc4af9004032ee0b10009782020810403e00da6aa2c0b00d7034fab4129d3c82d26191ef24dd6da3f3244587d07035593dd3093e54a089de747d407fb31584727efac59ea01d789b2ef763e4b72fa4120708ea75d40e7c63d7f11943a57a1d21c85071f7efe4ba2db66ed95248bd1035055540119e44db6abec760fd6c779a4f4be6c28d14f161b061d41ed56750e66fcf250e133666f2f0313134c41c8121389df1a71b73220465a667fe3c1408ec6d8cf6364561530745c536009253083f7f207b24ed6264babc963340d32a806191766daf5f03414e398fb83d22828c3c8baeb1073378b6caf475db381d3314a2d4b4138fb2377ca113a3e821e11f1857cd80040938004491c0106c3523297ac999696e9f86412c33e860b375fbf1b6cf9a4f0b58df4003f391494216e233dce5917264281b02e9608dc10766d0e02b5f517c60cc5d386bd5e3fac69570f228c82316b4052a9fb75e3f7fcfe41b15dcfc234c99356b4b5779e81b57a3614f4fffadf454fbb21f225f80ed06fefe1ad0c39303d6534a41404eecd3e6145a4a6227d44a5102e880c22e73b12a6c8ee07bc36c0f1db720757fc5521ab3b85118675102dee5e69736d3557ef33dccf4217afa0d6df2a2226415092c8591cd88cdc19d7ee02f9c78f332936bffaee6dac7a4d13dfa3d383da7af143b2daf087f46d433514789b1ddc6281d6ee3cbb6f1d5f3ff678b60519c6719d950b7cbdb10ce82c7e7781825a9085871633173ad582f9728d142c9c2ee397fdb871aa169cbab504f8c87d07276b190eb7070204d0f3c7f8a84fd1a494d2904477a6b93cfa65e99c1b5ad02230bd98431a72f6d556fd362dee21c9b3bbd62fb325c2ff4a6511beeb246b7cd52e872b734c692afcd8561b8f0fb9b631c7ffafa65659a23c410e3ef4a839ff3be539738f7119b1bf203ae87b49897be2f2b89ba7a249994c7d0d7cf07fd7ec42b93a4fd1ecd5ba3fdbee2f5ea4928534755416792439e999fdcd82f7bb69c77d2200e1968ada685fcea74ceab999de17100ca4a23fc62955104d785363c82a94eed83198081e6da915207b1cfe04546e7cae44112622eb07860149ec8113ea3324a5406d3bd99907468d682921906ffcb7b5f1d8e3fbbe17911f024352cea963cf55b4f902ae157877e962d712c0f47f6b8131f620e81dcc4ac830a84b47d274ef423285178699eca770c1113e8e3ed31e662f23d5e262afcaa3e47847a09d564228adaa6f6362680c975d81c0300e2d5bab3bebe5daf5da49452244cd9b805ef3927a47c171d8c81107576dbeb9248d5d897854bed9bc2fa7238a412b99a28213922e7bd641ff021211dfeb5501506456b9ef0c86780f9f946d6c1af54f06ff4be0d9be89efb8252dd0e277b1ab5dfeb043923b2aebba689e8780466c179443c679aaf3892c0c4e2931b16ac7be4e0c224755fafcd780316087c063dbc44a443af3137bb2e3509c8773eb3712c2d058de16693b420b4326a489232075b30f92f19fbdad3768766d0b964c9f077eea86cfb459b211370537b5ded3e9be254973317226fb7a1a2ecafb0701572a8d658c687fb03fc19de82af77028244f23344c710f937f0cda773a1a8b695d85393a77c6612529c0b2d9afaaa4b0f9a48dac460ac101f3e13057a6d92fb11dcddac19aa6d0b234e80476e6cb88b5fc4208bce019bc469d5ea6b8cc93003a64d28582878202af1ccfef1b17a426535ab3b44d4906030f6454a76e36de4b6240f2b4d315a21c270719b2b98d2b3763495dc9a34523c28af5d7a353f774c9eb1468f288f9b3d1a0dbed26fea48dce2d2c35671129365826f03cf06ace8459587f03222681cff27f9776f23c69cf2addcc9cb51aebe59e3518a125d2699b11cd0b2e7d60d53c4903d4eac611990b8f56b21194ab24ee872268a85d0a5ad5c69d73879b40795981a6c48c0105a46b9c8b4f2654979aaae945f6c367d3869a4f610a3740cd7aef035c06bbf10f2278b4280ca3925ad4a30427418ee24726e06024fcedddf07b7ccc0c7f6923c047cb4afd91663a6f27d280ca0e1a83e4a89ae960f22c578f82fc98032bb41b981a673f4c820521508c4b8696a50e25e3eece7c23a27eab58923ad7940605804722d386e797018ac9737c98b6");
}

fn init_mp4_seeds() {
    var sps:  u8[>..] = [];
    var pps:  u8[>..] = [];
    var idr:  u8[>..] = [];
    var avcc: u8[>..] = [];
    hex_append(sps, "6742c00ad9097e5c0440000003004000000c83c48992");
    hex_append(pps, "68cb83cb20");
    hex_append(idr, "658884087c4222a00c0843f01d48007d9996640005accd228d07c9dfe0e843322a1119771565b9f05b23725387d9dfec0ea748e9a2bfe85ab8d0a91fcebad58b2f3ed5e8947b727a7a87a4a983f3fbe48b4ed85bb6f81000100c716140cc0800556491a088791e7835c2a38fc3cffe70a791434540bd6e8192dbd46194ffe0879782d0dfffb8e0acc7654697588c20d7614e3c000401f01644a955dcb48cb37c7ffe17f99915088cb004117229c3eddfe9d4c245515aeec332b468d6af50dd1283a5bfdb3a4b4c7907506b94ddea56e1e4546fad3b4e4c9a0ea91a742a48f36030001a40008060678d01bd104ffdec55c24b984b4d4814957f7d674dbd072b7ffb92eec8ed9cdfcb2ce029c651e1bc71ffce24bd24c9cffefc8007c21f868e4e5abff3c3c44001440202c98bb9c9517724800380971e0580e007012e1c0b1f8fff0d4f0002befecf1e071080060c4417b439742599dc2d0130567707404c40");
    avcc.push(1);
    avcc.push(sps[1]);
    avcc.push(sps[2]);
    avcc.push(sps[3]);
    avcc.push(0xFF);
    avcc.push(0xE1);
    push_be16(avcc, sps.len as! u32);
    avcc.append(sps[..]);
    avcc.push(1);
    push_be16(avcc, pps.len as! u32);
    avcc.append(pps[..]);
    wrap_box("avcC", avcc);

    hex_append(g_seed_mp4, "000000106674797069736f6d00000000");
    let mdat_off: u32 = (g_seed_mp4.len + 8) as! u32;
    var tmp: u8[>..] = [];
    push_be32(tmp, idr.len as! u32);
    tmp.append(idr[..]);
    let pkt_sz: u32 = tmp.len as! u32;
    wrap_box("mdat", tmp);
    g_seed_mp4.append(tmp[..]);

    var e: u8[>..] = [];
    hex_append(e, "00000000000000010000000000000000000000000000000000200018004800000048000000000000000100000000000000000000000000000000000000000000000000000000000000000018ffff");
    e.append(avcc[..]);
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
    g_seed_mp4.append(tmp[..]);

    // fMP4 seed
    g_seed_fmp4.append(g_seed_mp4[0..16]);
    var tfhd: u8[>..] = [];
    push_be32(tfhd, 0x020000);
    push_be32(tfhd, 1);
    wrap_box("tfhd", tfhd);
    var trun: u8[>..] = [];
    push_be32(trun, 0x000201);
    push_be32(trun, 1);
    push_be32(trun, 48);
    push_be32(trun, pkt_sz);
    wrap_box("trun", trun);
    var traf: u8[>..] = [];
    traf.append(tfhd[..]);
    traf.append(trun[..]);
    wrap_box("traf", traf);
    wrap_box("moof", traf);
    g_seed_fmp4.append(tmp[..]);
    g_seed_fmp4.append(traf[..]);
    g_seed_fmp4.append(g_seed_mp4[16..16 + pkt_sz + 8]);
}

fn build_ivf_seed_into(fourcc: const u8[:], pkt: const u8[:], out: u8[>..]&) {
    out.append("DKIF");
    push_le16(out, 0);
    push_le16(out, 32);
    out.append(fourcc);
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

fn init_ivf_and_ebml_seeds() {
    build_ivf_seed_into("VP80", g_seed_vp8[..], g_seed_ivf8);
    build_ivf_seed_into("VP90", g_seed_vp9[..], g_seed_ivf9);
    build_ivf_seed_into("AV01", g_seed_av1[..], g_seed_ivf1);

    var eb: u8[>..] = [];
    ebml_write_elem(eb, 0x4282, "webm");
    ebml_write_elem(g_seed_webm, 0x1A45DFA3, eb[..]);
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
    var blk: u8[>..] = [];
    blk.push(0x81);
    push_be16(blk, 0);
    blk.push(0x80);
    blk.append(g_seed_vp8[..]);
    var cl: u8[>..] = [];
    ebml_write_u8(cl, 0xE7, 0);
    ebml_write_elem(cl, 0xA3, blk[..]);
    var seg: u8[>..] = [];
    ebml_write_elem(seg, 0x1654AE6B, tracks[..]);
    ebml_write_elem(seg, 0x1F43B675, cl[..]);
    ebml_write_elem(g_seed_webm, 0x18538067, seg[..]);

    // MKV laced copy
    g_seed_mkv.append(g_seed_webm[..]);
}

fn init_anim_seeds() {
    g_seed_gif.append("GIF89a");
    push_le16(g_seed_gif, 2);
    push_le16(g_seed_gif, 2);
    g_seed_gif.push(0x81);
    g_seed_gif.push(0);
    g_seed_gif.push(0);
    const GCT: u8[12] = [10, 20, 30, 200, 50, 10, 0, 180, 90, 40, 80, 220];
    g_seed_gif.append(GCT[..]);
    const IMG: u8[16] = [0x2C, 0, 0, 0, 0, 2, 0, 2, 0, 0, 2, 3, 0x44, 0x11, 0x22, 0];
    g_seed_gif.append(IMG[..]);
    g_seed_gif.push(0x3B);

    const SIG: u8[8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    g_seed_apng.append(SIG[..]);
    const IHDR: u8[25] = [0, 0, 0, 13, 'I', 'H', 'D', 'R', 0, 0, 0, 2, 0, 0, 0, 1, 8, 6, 0, 0, 0, 0, 0, 0, 0];
    g_seed_apng.append(IHDR[..]);
    const IDAT: u8[26] = [0, 0, 0, 14, 'I', 'D', 'A', 'T', 0x78, 0x01, 0x01, 5, 0, 0xFA, 0xFF, 0, 10, 20, 30, 255, 0, 0, 0, 0, 0, 0];
    g_seed_apng.append(IDAT[..]);
    const IEND: u8[12] = [0, 0, 0, 0, 'I', 'E', 'N', 'D', 0xAE, 0x42, 0x60, 0x82];
    g_seed_apng.append(IEND[..]);

    var ch:   u8[>..] = [];
    var vp8x: u8[>..] = [];
    vp8x.push(0x12);
    vp8x.push(0);
    vp8x.push(0);
    vp8x.push(0);
    push_le24(vp8x, 31);
    push_le24(vp8x, 23);
    ch.append("VP8X");
    push_le32(ch, vp8x.len as! u32);
    ch.append(vp8x[..]);
    ch.append("VP8 ");
    push_le32(ch, g_seed_vp8.len as! u32);
    ch.append(g_seed_vp8[..]);
    if (g_seed_vp8.len & 1) != 0 { ch.push(0); }
    g_seed_webp.append("RIFF");
    push_le32(g_seed_webp, (ch.len + 4) as! u32);
    g_seed_webp.append("WEBP");
    g_seed_webp.append(ch[..]);
}

fn fill_random_bytes(r: SoakRng&, out: u8[>..]&, n: i64) {
    out.clear();
    for _ in n {
        out.push((rng_u32(r) & 0xFF) as! u8);
    }
}

fn mutate_buf_bytes(r: SoakRng&, buf: u8[>..]&, flips: i64) {
    guard buf.len > 0 else { return; }
    for _ in flips {
        let idx = rng_range(r, buf.len);
        guard idx >= 0 && idx < buf.len else { return; }
        buf[idx] ^= ((rng_u32(r) & 0xFE) | 1) as! u8;
    }
}

fn overwrite_four_bytes(r: SoakRng&, out: u8[>..]&) {
    guard out.len >= 8 else { return; }
    let off = rng_range(r, out.len - 4);
    let fill_v: u8 = if (rng_u32(r) & 1) == 0 { 0xFF } else { 0x00 };
    for j in 4 {
        out[off + j] = fill_v;
    }
}

fn mutate_from_seed(r: SoakRng&, seed: const u8[:], out: u8[>..]&, max_rand: i64) {
    out.clear();
    let mode = rng_range(r, 5);
    if mode == 0 { fill_random_bytes(r, out, rng_range(r, 12)); return; }
    if mode == 1 { out.append(kometa_tv::slice_range(seed, 0, rng_range(r, seed.len + 1))); return; }
    if mode == 2 { out.append(seed); mutate_buf_bytes(r, out, 1 + rng_range(r, 12)); return; }
    if mode == 3 { out.append(seed); overwrite_four_bytes(r, out); return; }
    fill_random_bytes(r, out, rng_range(r, max_rand));
}

fn step_pipeline_brief(raw: const u8[:], container: kometa_tv::VideoStreamContainer) {
    var p = kometa_tv::VideoStreamPipeline { work: make_video_work() };
    kometa_tv::pipeline_init(p, container, kometa_tv::VideoInputMode.Streaming, 64);
    var pos: i64 = 0;
    for _ in 12 {
        if pos < raw.len {
            let take = min(64, raw.len - pos);
            p.feed_bytes(kometa_tv::slice_range(raw, pos, take));
            pos += take;
        } else {
            p.mark_eos();
        }
        let st = p.decode_step(g_frm);
        if st != kometa_tv::PipelineStatus.Ok && st != kometa_tv::PipelineStatus.FrameReady { break; }
    }
}

fn step_av_brief(raw: const u8[:]) {
    var vid = make_video_work();
    var sess = kometa_av::AvSession { .. };
    let vst = kometa_av::av_open_video_memory(sess, vid, raw);
    if vst == kometa_av::AvStatus.Ready {
        let _ = kometa_av::av_step_video_slice(sess, vid, g_frm, 2, false);
        let _ = kometa_av::av_seek_video_us(sess, vid, 0);
    }
}

fn soak_mp4(r: SoakRng&, buf: u8[>..]&, seg: u8[>..]&) {
    let base = if (rng_u32(r) & 1) == 0 { g_seed_mp4[..] } else { g_seed_fmp4[..] };
    mutate_from_seed(r, base, buf, 200);
    mutate_from_seed(r, g_seed_fmp4[..], seg, 128);
    let _ = kometa_tv::mp4_probe(buf[..]);
    var cur = kometa_tv::Mp4VideoCursor { .. };
    if kometa_tv::mp4_open_video(cur, buf[..]).ok() {
        for _ in 4 {
            let _, nst = cur.next(buf[..]);
            if !nst.ok() { break; }
        }
        let _ = kometa_tv::mp4_append_fragment(cur, seg[..]);
    }
    step_pipeline_brief(buf[..], kometa_tv::VideoStreamContainer.Mp4);
    step_av_brief(buf[..]);
}

fn soak_webm(r: SoakRng&, buf: u8[>..]&) {
    let base = if (rng_u32(r) & 1) == 0 { g_seed_webm[..] } else { g_seed_mkv[..] };
    mutate_from_seed(r, base, buf, 200);
    let _ = kometa_tv::ebml_next_element(buf[..], 0, buf.len, true);
    let info, _ = kometa_tv::webm_parse_header(buf[..]);
    let _ = kometa_tv::webm_parse_cues(info, buf[..], 0, g_cues_out, 32);
    var cur, ost = kometa_tv::webm_open_video(buf[..]);
    if ost.ok() {
        for _ in 4 {
            let pkt, nst = cur.next(buf[..]);
            if !nst.ok() { break; }
            let _ = kometa_tv::webm_unpack_packet(cur.info, pkt.slice(buf[..]), g_unpack, 65536);
        }
    }
    step_pipeline_brief(buf[..], kometa_tv::VideoStreamContainer.Webm);
    step_av_brief(buf[..]);
}

fn soak_ivf_and_annexb(r: SoakRng&, which: i64, buf: u8[>..]&) {
    if which == 0 {
        let sel = rng_range(r, 3);
        let base = if sel == 0 { g_seed_ivf8[..] } else if sel == 1 { g_seed_ivf9[..] } else { g_seed_ivf1[..] };
        mutate_from_seed(r, base, buf, 160);
        let info, _ = kometa_tv::ivf_parse_header(buf[..]);
        var cur, ost = kometa_tv::ivf_open(buf[..]);
        if ost.ok() {
            let pkt, nst = cur.next(buf[..]);
            if nst.ok() { let _ = kometa_tv::ivf_detect_keyframe(info.codec, pkt.slice(buf[..])); }
        }
        step_pipeline_brief(buf[..], kometa_tv::VideoStreamContainer.Ivf);
        step_av_brief(buf[..]);
        return;
    }
    mutate_from_seed(r, g_seed_h264[..], buf, 180);
    var pos: i64 = 0;
    let _, _ = kometa_tv::next_annexb_pkt(buf[..], pos, true);
    kometa_video::h264_init(g_h264, g_dpb);
    var got = false;
    let _ = kometa_video::h264_decode_packet(g_h264, g_dpb, g_ctx, buf[..], g_frm, got);
    let _ = kometa_video::h264_flush_frame(g_dpb, g_frm, got);
    step_pipeline_brief(buf[..], kometa_tv::VideoStreamContainer.AnnexBH264);
    step_av_brief(buf[..]);
}

fn soak_codecs(r: SoakRng&, which: i64, buf: u8[>..]&, extra: u8[>..]&) {
    if which == 0 {
        mutate_from_seed(r, g_seed_vp8[..], buf, 160);
        kometa_video::vp8_init(g_vp8);
        let _ = kometa_video::vp8_decode_frame(g_vp8, buf[..], g_frm);
        return;
    }
    if which == 1 {
        mutate_from_seed(r, g_seed_vp9[..], buf, 160);
        kometa_video::vp9_init(g_vp9, g_vp9_work);
        let _ = kometa_video::vp9_decode_packet(g_vp9, g_vp9_work, buf[..], g_frm);
        return;
    }
    mutate_from_seed(r, g_seed_av1[..], buf, 160);
    mutate_from_seed(r, g_seed_av1[..], extra, 24);
    kometa_video::av1_init(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr);
    let _ = kometa_video::av1_set_extradata(g_av1, g_av1_work, extra[..]);
    let _ = kometa_video::av1_decode_packet(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, buf[..], g_frm);
}

fn soak_anim(r: SoakRng&, which: i64, buf: u8[>..]&) {
    let base = if which == 0 { g_seed_gif[..] } else if which == 1 { g_seed_apng[..] } else { g_seed_webp[..] };
    mutate_from_seed(r, base, buf, 180);
    let _, _ = kometa_tv::anim_init_meta(g_anim_dec, buf[..]);
    let _, st = kometa_tv::anim_init(g_anim_dec, buf[..], g_anim_canvas);
    if st.ok() {
        var meta = kometa_tv::AnimFrameMeta { .. };
        for _ in 4 {
            if !kometa_tv::anim_next_frame(g_anim_dec, buf[..], g_anim_canvas, g_vp8, g_frm, meta).ok() {
                break;
            }
        }
        kometa_tv::anim_reset(g_anim_dec, g_anim_canvas);
    }
    if which == 0 {
        let cs = rng_range(r, 10) as! i32;
        let _ = kometa_video::gif_lzw_decode(cs, buf[..], g_lzw_out, 256);
    }
}

fn soak_scopes_and_telem(r: SoakRng&, which: i64, buf: u8[>..]&) {
    if which == 0 {
        fill_random_bytes(r, buf, rng_range(r, 96));
        let w = (rng_range(r, 8) - 1) as! i32;
        let h = (rng_range(r, 8) - 1) as! i32;
        let ow = (rng_range(r, 64) - 2) as! i32;
        let oh = (rng_range(r, 64) - 2) as! i32;
        var frm = kometa_video::VideoFrame { .. };
        frm.width = w;
        frm.height = h;
        frm.y_stride = w * 4;
        frm.format = kometa_video::PixelFormat.Rgba8;
        frm.y_data.append(buf[..]);
        let _ = kometa_av::apply_channel_view(frm, kometa_av::ScopeViewMode.FalseColor, g_scope_out);
        let _ = kometa_av::compute_frame_luma_stats(buf[..], w, h);
        kometa_av::render_luma_waveform(buf[..], w, h, g_scope_out, ow, oh);
        kometa_av::render_rgb_parade(buf[..], w, h, g_scope_out, ow, oh);
        kometa_av::render_vectorscope(buf[..], w, h, g_scope_out, ow, oh);
        return;
    }
    let codecs: kometa_tv::VideoCodec[4] = [
        kometa_tv::VideoCodec.Vp8,
        kometa_tv::VideoCodec.Vp9,
        kometa_tv::VideoCodec.Av1,
        kometa_tv::VideoCodec.H264,
    ];
    let c = codecs[rng_range(r, 4)];
    fill_random_bytes(r, buf, rng_range(r, 128));
    var work = make_video_work();
    let _ = kometa_tv::video_decoder_init(g_vdec, work, c);
    g_telem.enabled = (rng_u32(r) & 1) == 0;
    var got = false;
    let _ = kometa_tv::decode_packet_with_telemetry(g_vdec, work, buf[..], g_frm, got, g_telem, 0, 33333);
    kometa_video::telemetry_reset_frame(g_telem, (rng_u32(r) & 0x7FFF_FFFF) as! i32, (rng_u32(r) & 0x7FFF_FFFF) as! i32, 16, buf.len, kometa_video::CodecFrameType.Inter);
    kometa_video::telemetry_finalize(g_telem);
}

fn fill_soak_pcm(r: SoakRng&, pcm: f32[:], inf_p: f32, nan_v: f32) {
    for i in pcm.len {
        let sel = rng_u32(r) & 7;
        if sel == 0 { pcm[i] = inf_p; }
        else if sel == 1 { pcm[i] = -inf_p; }
        else if sel == 2 { pcm[i] = nan_v; }
        else if sel == 3 { pcm[i] = 1.0e6; }
        else {
            let v: f32 = rng_range(r, 2001) - 1000;
            pcm[i] = v * 0.001;
        }
    }
}

fn soak_audio_analyzer(r: SoakRng&) {
    if !g_analyzer.ready { kometa_av::audio_analyzer_init(g_analyzer, 48_000, 2); }
    let inf_p: f32 = (1.0e38 as f32) * 1.0e10;
    let nan_v: f32 = inf_p - inf_p;
    var pcm: f32[32] = [0.0; 32];
    fill_soak_pcm(r, pcm[..], inf_p, nan_v);
    kometa_av::audio_analyzer_push_pcm(g_analyzer, pcm[..], rng_range(r, 24) - 2, rng_range(r, 5));
    kometa_av::audio_analyzer_decay(g_analyzer, rng_range(r, 200_000) - 1000);
    for b in g_analyzer.bands {
        assert(kometa_dsp::dsp_is_finite_f32(b));
    }
    assert(kometa_dsp::dsp_is_finite_f32(g_analyzer.corr_lr));
    assert(kometa_dsp::dsp_is_finite(g_analyzer.momentary_lufs));
}

fn run_soak_iter(r: SoakRng&, iter: i64, buf: u8[>..]&, seg: u8[>..]&) {
    let slot = iter % 14;
    if slot == 0 || slot == 1 { soak_mp4(r, buf, seg); return; }
    if slot == 2 || slot == 3 { soak_webm(r, buf); return; }
    if slot == 4 { soak_ivf_and_annexb(r, 0, buf); return; }
    if slot == 5 { soak_ivf_and_annexb(r, 1, buf); return; }
    if slot >= 6 && slot <= 8 { soak_codecs(r, slot - 6, buf, seg); return; }
    if slot >= 9 && slot <= 11 { soak_anim(r, slot - 9, buf); return; }
    if slot == 12 { soak_scopes_and_telem(r, iter & 1, buf); return; }
    soak_audio_analyzer(r);
}

fn parse_u64_arg(s: const u8[:], fallback: u64) -> u64 {
    guard s.len > 0 else { return fallback; }
    var acc: u64 = 0;
    for b in s {
        guard b >= '0' && b <= '9' else { return fallback; }
        let d: u64 = b - '0';
        acc = acc * 10 + d;
    }
    return acc;
}

fn parse_cli_args() -> u32, i64 {
    var seed:  u32 = 1;
    var iters: i64 = 5000;
    let argc = arg_count();
    var i:   i64     = 1;
    var cur: u8[>..] = [];
    var nxt: u8[>..] = [];
    while i < argc {
        cur.clear();
        arg(i, cur);
        if cur[..] == "--seed" && i + 1 < argc {
            nxt.clear();
            arg(i + 1, nxt);
            let v = parse_u64_arg(nxt[..], 1);
            seed = if v == 0 { 1 } else { (v & 0xFFFF_FFFF) as! u32 };
            i += 2;
            continue;
        }
        if cur[..] == "--iters" && i + 1 < argc {
            nxt.clear();
            arg(i + 1, nxt);
            let v = parse_u64_arg(nxt[..], 5000);
            iters = if v > 0 { v as! i64 } else { 1 };
            i += 2;
            continue;
        }
        i += 1;
    }
    return seed, iters;
}

fn main() {
    let seed, iters = parse_cli_args();
    init_codec_seeds();
    init_mp4_seeds();
    init_ivf_and_ebml_seeds();
    init_anim_seeds();

    var r = SoakRng { state: seed };
    var buf: u8[>..] = [];
    var seg: u8[>..] = [];
    for iter in iters {
        run_soak_iter(r, iter, buf, seg);
    }
    print("fuzz soak ok: seed=", seed, " iters=", iters, "\n");
}
