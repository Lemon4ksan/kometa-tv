// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -o %t.exe %s
// RUN: %t.exe
// CHECK: av mse tests ok

import std;
import kometa_tv from "..";
import av from "../av";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.2.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";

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
var g_pcm:         f32[34560]                   = [0.0; 34560];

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

fn push_be64(out: u8[>..]&, v: u64) {
    push_be32(out, (v >> 32) as! u32);
    push_be32(out, (v & 0xFFFFFFFF) as! u32);
}

fn push_box(out: u8[>..]&, tag: const u8[:], body: const u8[:]) {
    let sz: u32 = (8 + body.len) as! u32;
    push_be32(out, sz);
    out.append(tag[0..4]);
    out.append(body);
}

fn patch_be32(buf: u8[>..]&, off: i64, v: u32) {
    guard off >= 0 && off + 4 <= buf.len else { return; }
    buf[off] = ((v >> 24) & 0xFF) as! u8;
    buf[off + 1] = ((v >> 16) & 0xFF) as! u8;
    buf[off + 2] = ((v >> 8) & 0xFF) as! u8;
    buf[off + 3] = (v & 0xFF) as! u8;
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

fn load_h264_avcc_au(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        // IDR slice from 32x24 H.264 stream (SPS + PPS go into avcC).
        var idr: u8[>..] = [];
        hex_append(idr, "6588840035ff0ba94d1ca73840f7d5e4ec673dcf07176c7e8c62900341526521da9f7813a5bf");
        hex_append(idr, "f1e5a50a9237a958f9cb5e15aec221119247fb33e961d555290e676c41add684faff4292b161b87201fc");
        hex_append(idr, "518ed85c5671783b8dd934b77540e3cf27ddf5e9374b4bfe044b7c64eb0e0163784263fe0b9c686b8446");
        hex_append(idr, "90e6b55fb6b0e7d1493428624e9ce93e61991ee24baba9a958105fb374875ed431f03f0afeaf7d776703");
        hex_append(idr, "f67d800a662d5daebd115899a27b5a785ff72b3d4df0c61bf500928793063c5d4c4dc941f0e4b8d61803");
        hex_append(idr, "9371590e2902d701868050484230b450004d4a833348989c73547ed695e5fd37035c76ce0e938287ec66");
        hex_append(idr, "275469cd653fa6e1bb8ced50b1b27bf04daae9510dd4c476366df3348d3a9ef7b2ee08ed6ab5545e6160");
        hex_append(idr, "f54d30ce5a4a7e8eb55a3373a29ec99b8e1869880858341c6de5a562432b7fbc7bfa0fd3dce150aa3ed6");
        hex_append(idr, "4694554e4a60981503883a83fec49b3184b7b8a7a90c698374d9e944b7b04256b6b537d07ae1a082f9ae");
        hex_append(idr, "7d7de440d3a7d15e9851bc569015eb7d8e5b88bee6f9cfc7a4a4def485fe19c908f6b68b170207287de8");
        hex_append(idr, "e316901c58c66082029c3abe3af677951d3e7a37dbba8e75fb87c90ccae8509a6ba68ccb5881");
        push_be32(pkt, idr.len as! u32);
        pkt.append(idr[..]);
        return;
    }
    var nal: u8[>..] = [];
    if idx == 1 {
        hex_append(nal, "41888840a70949c1953d6fb0a3e52dbe848ce5054d07c59fdee8e49f932fbdff8f0f1aa095e6");
        hex_append(nal, "1d2b1b98d3885a36a96680d4c6a5ad31fa3cbd9831a7494715081b4c314399c8e59df8bb33c0bd972466");
        hex_append(nal, "6a877d52fa7193a1689efaa903070c9a817e0da4c13db658767e805b332c29b6f7f3e06fb54c4a78228b");
        hex_append(nal, "7818e585ada0efa3b8edbde9330abdb048906b9966395e3c61ec5227f75402f46bd1053428687e82a9d3");
        hex_append(nal, "270f070cc4752b1b4dab768d1e582f99cb7089b179a56cbf0340412f38426562ce9722a86abec1a32deb");
        hex_append(nal, "9126caf0fd0c424067b3e337d9339ab506e04e347a64f4aea9f8dd06d105c6524b163548bcc45a90b37a");
        hex_append(nal, "7f1f2ba22355542b42c58773130842fc7470e0e370100554b0714613e56da1fe");
    } else if idx == 2 {
        hex_append(nal, "419a443c2193298425fff355338087fe2d0d85b5942e73667f372ae9a2efffe0b80e5137dec9");
        hex_append(nal, "bd8001fdc1c7b83350e53e9cb04b39d97f6136d977b561d2fa6b7d9ad62bfeab4535dfa87117b0a2646b");
        hex_append(nal, "00027df95060689b819655cdf8d712d7f75719d8014af1d48e1c737b288ab88fdaf9758be5a8a8551579");
        hex_append(nal, "55991a88738047dea629256168bf6926677b7f4daf2b6ea14e94f85214b79aea029cc3612b82ad4a5ec2");
        hex_append(nal, "2c3230167bbac729d1449b10631fa1ba608b704a7b6e28aa2a916823255358fba89181");
    } else if idx == 3 {
        hex_append(nal, "419e626a53c25ffd8e1e7cf4a6c1bc7d1014cc724704363e72074a1d4fc913ed90603fc10dda");
        hex_append(nal, "2d1464557c068a3a2c2e223d7d6707a63299e375d0f8acfd7187f0965df6851f567b1a90729525ef7588");
        hex_append(nal, "1234b36cb1a32d82cad840eede1b384d41abb4831a9a8cfd1af6e2ea6a2d9e5b7d33d8eebac77cf99265");
        hex_append(nal, "6dcae0193fcd5e412c77d8b5c36626e8f1eefd877394b5822f8db180dba3b20e1b1b3c79605717bffcb1");
        hex_append(nal, "9c8963c7e2d2907966e93249ee350a68ca465015d59b795ee46f9728949e3bfe1e92e990da8f95c91b3c");
        hex_append(nal, "5cc221a4447f3e");
    } else {
        hex_append(nal, "019e836a425feaeaa0454e39b96dfd78e7d27369550e1472492eb8d3eaea57197580e81deb4f");
        hex_append(nal, "01bf74f11e7c1739f0ee74d3fa3627843405413575ad15edd4e895d06f729b71d0c714851f9cac2dc6e5");
        hex_append(nal, "488a34d5689998eb659c20e82cd1fc1bfa0a7e3347b63502bf37412e8bfb852149d93bbc65c1c6a42fd3");
        hex_append(nal, "e585c303c735eab4906ee617c3b148486a7c52b69a5cfde560ea5d3ea11a88c2ec50c495d0806181");
    }
    push_be32(pkt, nal.len as! u32);
    pkt.append(nal[..]);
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

fn build_fmp4_init_with_stsd(
    out:     u8[>..]&,
    tid:     u32,
    hdlr_id: const u8[:],
    ts:      u32,
    def_dur: u32,
    stsd_in: const u8[:],
) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("iso5");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);

    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, tid);

    var mdhd: u8[>..] = [];
    for _ in 3 { push_be32(mdhd, 0); }
    push_be32(mdhd, ts);
    push_be32(mdhd, 0);

    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append(hdlr_id[0..4]);

    var stbl: u8[>..] = [];
    push_box(stbl, "stsd", stsd_in);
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
    push_be32(trex, tid);
    push_be32(trex, 1);
    push_be32(trex, def_dur);
    push_be32(trex, 0);
    push_be32(trex, 0x02000000);
    var mvex: u8[>..] = [];
    push_box(mvex, "trex", trex[..]);

    var moov: u8[>..] = [];
    push_box(moov, "trak", trak[..]);
    push_box(moov, "mvex", mvex[..]);
    push_box(out, "moov", moov[..]);
}

fn build_vp9_fmp4_init(out: u8[>..]&) {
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
    build_fmp4_init_with_stsd(out, 1, "vide", 1000, 40, stsd[..]);
}

fn build_h264_fmp4_init(out: u8[>..]&) {
    var sps: u8[>..] = [];
    hex_append(sps, "674d400aeca4bf2e0220000003002000000641e244b2c0");
    var pps: u8[>..] = [];
    hex_append(pps, "68ebe1b2c8");

    var avcc: u8[>..] = [];
    avcc.push(1);
    avcc.push(sps[1]);
    avcc.push(sps[2]);
    avcc.push(sps[3]);
    avcc.push(0xFF);
    avcc.push(0xE1);
    push_be16(avcc, sps.len as! u16);
    avcc.append(sps[..]);
    avcc.push(1);
    push_be16(avcc, pps.len as! u16);
    avcc.append(pps[..]);

    var entry: u8[>..] = [];
    push_visual_entry(entry, 32, 24);
    push_box(entry, "avcC", avcc[..]);
    var avc1: u8[>..] = [];
    push_box(avc1, "avc1", entry[..]);
    var stsd: u8[>..] = [];
    push_be32(stsd, 0);
    push_be32(stsd, 1);
    stsd.append(avc1[..]);
    build_fmp4_init_with_stsd(out, 1, "vide", 1000, 33, stsd[..]);
}

fn build_opus_stsd(out: u8[>..]&, ch: u8) {
    out.clear();
    var dops: u8[>..] = [];
    dops.push(0);
    dops.push(ch);
    push_be16(dops, 0);
    push_be32(dops, 48000);
    push_be16(dops, 0);
    dops.push(0);

    var entry: u8[>..] = [];
    for _ in 16 { entry.push(0); }
    push_be16(entry, ch);
    push_be16(entry, 16);
    push_be32(entry, 0);
    push_be16(entry, 48000);
    push_be16(entry, 0);
    push_box(entry, "dOps", dops[..]);

    push_be32(out, 0);
    push_be32(out, 1);
    push_box(out, "Opus", entry[..]);
}

fn build_opus_fmp4_init(out: u8[>..]&) {
    var stsd: u8[>..] = [];
    build_opus_stsd(stsd, 2);
    build_fmp4_init_with_stsd(out, 2, "soun", 48000, 960, stsd[..]);
}

fn build_fmp4_two_sample_seg(
    out:      u8[>..]&,
    track_id: u32,
    tfdt_ts:  u64,
    s0:       const u8[:],
    s1:       const u8[:],
    s0_kf:    bool,
    s1_kf:    bool,
) {
    out.clear();
    var tfhd: u8[>..] = [];
    push_be32(tfhd, 0x020000);
    push_be32(tfhd, track_id);

    var tfdt: u8[>..] = [];
    push_be32(tfdt, 0x01000000);
    push_be64(tfdt, tfdt_ts);

    var trun: u8[>..] = [];
    push_be32(trun, 0x000601); // data_offset | sample_size | sample_flags
    push_be32(trun, 2);
    push_be32(trun, 0);
    push_be32(trun, s0.len as! u32);
    push_be32(trun, if s0_kf { 0x02000000 } else { 0x01010000 });
    push_be32(trun, s1.len as! u32);
    push_be32(trun, if s1_kf { 0x02000000 } else { 0x01010000 });

    var traf: u8[>..] = [];
    push_box(traf, "tfhd", tfhd[..]);
    push_box(traf, "tfdt", tfdt[..]);
    let trun_off = traf.len;
    push_box(traf, "trun", trun[..]);

    var moof: u8[>..] = [];
    push_box(moof, "traf", traf[..]);
    let data_off: u32 = (moof.len + 16) as! u32;
    patch_be32(moof, 8 + trun_off + 16, data_off);
    push_box(out, "moof", moof[..]);

    var mdat: u8[>..] = [];
    mdat.append(s0);
    mdat.append(s1);
    push_box(out, "mdat", mdat[..]);
}

fn build_fmp4_one_sample_seg(
    out:      u8[>..]&,
    track_id: u32,
    tfdt_ts:  u64,
    s0:       const u8[:],
    s0_kf:    bool,
) {
    out.clear();
    var tfhd: u8[>..] = [];
    push_be32(tfhd, 0x020000);
    push_be32(tfhd, track_id);

    var tfdt: u8[>..] = [];
    push_be32(tfdt, 0x01000000);
    push_be64(tfdt, tfdt_ts);

    var trun: u8[>..] = [];
    push_be32(trun, 0x000601);
    push_be32(trun, 1);
    push_be32(trun, 0);
    push_be32(trun, s0.len as! u32);
    push_be32(trun, if s0_kf { 0x02000000 } else { 0x01010000 });

    var traf: u8[>..] = [];
    push_box(traf, "tfhd", tfhd[..]);
    push_box(traf, "tfdt", tfdt[..]);
    let trun_off = traf.len;
    push_box(traf, "trun", trun[..]);

    var moof: u8[>..] = [];
    push_box(moof, "traf", traf[..]);
    let data_off: u32 = (moof.len + 16) as! u32;
    patch_be32(moof, 8 + trun_off + 16, data_off);
    push_box(out, "moof", moof[..]);

    push_box(out, "mdat", s0);
}

fn build_webm_video_init(out: u8[>..]&) {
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
    ebml_write_elem(out, 0x1654AE6B, tracks[..]);
}

fn build_webm_audio_init(out: u8[>..]&) {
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
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t2[..]);
    ebml_write_elem(out, 0x1654AE6B, tracks[..]);
}

fn build_webm_cluster_two_pkts(
    out:     u8[>..]&,
    tc_ms:   u8,
    track:   u8,
    rel1_ms: i16,
    p0:      const u8[:],
    p1:      const u8[:],
    kf0:     bool,
    kf1:     bool,
) {
    out.clear();
    var c: u8[>..] = [];
    ebml_write_u8(c, 0xE7, tc_ms);
    ebml_write_simple_block(c, track, 0, kf0, p0);
    ebml_write_simple_block(c, track, rel1_ms, kf1, p1);
    ebml_write_elem(out, 0x1F43B675, c[..]);
}

fn test_is_type_supported() {
    // Positive YouTube DASH video & audio MIME strings (case-insensitive).
    assert(kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"avc1.42E01E\""));
    assert(kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"avc1.640028\""));
    assert(kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"vp09.00.51.08.01.01.01.01.00\""));
    assert(kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"av01.0.08M.08\""));
    assert(kometa_av::av_mse_is_type_supported("VIDEO/MP4; CODECS=\"AVC1.4D401F\""));
    assert(kometa_av::av_mse_is_type_supported("video/mp4; profiles=\"isom\"; codecs=\"avc1.42E01E\""));
    assert(kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"avc1.42E01E, mp4a.40.2\""));

    assert(kometa_av::av_mse_is_type_supported("video/webm; codecs=\"vp8\""));
    assert(kometa_av::av_mse_is_type_supported("video/webm; codecs=\"vp9\""));
    assert(kometa_av::av_mse_is_type_supported("video/webm; codecs=\"vp09.00.10.08\""));
    assert(kometa_av::av_mse_is_type_supported("video/webm; codecs=\"av01.0.04M.08\""));

    assert(kometa_av::av_mse_is_type_supported("audio/mp4; codecs=\"mp4a.40.2\""));
    assert(kometa_av::av_mse_is_type_supported("audio/mp4; codecs=\"mp4a.40.5\""));
    assert(kometa_av::av_mse_is_type_supported("audio/mp4; codecs=\"opus\""));
    assert(kometa_av::av_mse_is_type_supported("audio/mp4; codecs=\"fLaC\""));
    assert(kometa_av::av_mse_is_type_supported("AUDIO/MP4; CODECS='FLAC'"));
    assert(kometa_av::av_mse_is_type_supported("audio/webm; codecs=\"opus\""));
    assert(kometa_av::av_mse_is_type_supported("audio/webm; codecs=\"vorbis\""));

    // Negative cases: empty, unknown, missing codecs, unsupported or mismatched codecs.
    assert(!kometa_av::av_mse_is_type_supported(""));
    assert(!kometa_av::av_mse_is_type_supported("   "));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4"));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"\""));
    assert(!kometa_av::av_mse_is_type_supported("video/ogg; codecs=\"theora\""));
    assert(!kometa_av::av_mse_is_type_supported("audio/ogg; codecs=\"opus\""));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"hev1.1.6.L93.B0\""));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"hvc1.1.6.L93.B0\""));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"ac-3\""));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"ec-3\""));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"avc1.42E01E, ac-3\""));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"mp4a.40.2\""));
    assert(!kometa_av::av_mse_is_type_supported("video/webm; codecs=\"opus\""));
    assert(!kometa_av::av_mse_is_type_supported("audio/mp4; codecs=\"avc1.42E01E\""));
    assert(!kometa_av::av_mse_is_type_supported("audio/webm; codecs=\"vp9\""));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"avc1\""));
    assert(!kometa_av::av_mse_is_type_supported("video/mp4; codecs=\"avc1.\""));
    assert(!kometa_av::av_mse_is_type_supported("audio/mp4; codecs=\"mp4a.40.\""));
    assert(!kometa_av::av_mse_is_type_supported("audio/mp4; codecs=\"mp4a.69\""));
}

fn test_mp4_audio_cursor_direct() {
    var init_aud: u8[>..] = [];
    build_opus_fmp4_init(init_aud);
    let _tcur, st_trunc = kometa_tv::mp4_open_audio_init(init_aud[0..8]);
    assert(st_trunc == kometa_tv::DemuxStatus.NeedMoreInput);

    var cur, st = kometa_tv::mp4_open_audio_init(init_aud[..], 0);
    assert(st.ok() && cur.found && cur.is_fragmented);
    assert(cur.info.track_id == 2 && cur.info.codec == kometa_tv::Mp4AudioCodecKind.Opus);
    assert(cur.info.sample_rate == 48000 && cur.info.channels == 2);

    let _, st_oob = kometa_tv::mp4_open_audio_init(init_aud[..], 1);
    assert(st_oob == kometa_tv::DemuxStatus.InvalidHeader);

    const OPUS_SIL: u8[3] = [0xFC, 0xFF, 0xFE];
    var seg: u8[>..] = [];
    build_fmp4_two_sample_seg(seg, 2, 0, OPUS_SIL[..], OPUS_SIL[..], true, true);
    assert(kometa_tv::mp4_append_audio_fragment(cur, seg[0..seg.len - 2]) == kometa_tv::DemuxStatus.NeedMoreInput);
    assert(cur.samples.len == 0);
    assert(kometa_tv::mp4_append_audio_fragment(cur, seg[..]) == kometa_tv::DemuxStatus.Ok);
    assert(cur.samples.len == 2);

    let p0, s0 = kometa_tv::mp4_audio_next(cur, seg[..]);
    assert(s0.ok() && p0.pts_us == 0 && p0.duration_us == 20000);
    assert(kometa_tv::slice(p0, seg[..]) == OPUS_SIL[..]);

    let p1, s1 = kometa_tv::mp4_audio_next(cur, seg[..]);
    assert(s1.ok() && p1.pts_us == 20000);
    assert(kometa_tv::slice(p1, seg[..]) == OPUS_SIL[..]);

    let _, send = kometa_tv::mp4_audio_next(cur, seg[..]);
    assert(send == kometa_tv::DemuxStatus.End);
}

fn test_split_fmp4_av_sync_and_reconfig() {
    var vid = make_video_work();
    var sess = kometa_av::MseSplitSession { .. };
    kometa_av::mse_reset(sess, vid);

    var vp9_init: u8[>..] = [];
    build_vp9_fmp4_init(vp9_init);
    assert(kometa_av::mse_append_video_init(sess, vid, vp9_init[..]) == kometa_av::MseStatus.Ok);
    assert(sess.video.active && sess.video.codec == kometa_tv::VideoCodec.Vp9);
    assert(sess.video.width == 32 && sess.video.height == 32);

    var aud_init: u8[>..] = [];
    build_opus_fmp4_init(aud_init);
    assert(kometa_av::mse_append_audio_init(sess, aud_init[..]) == kometa_av::MseStatus.Ok);
    assert(sess.audio.active && sess.clock.has_audio && sess.clock.sample_rate == 48000);

    // Feed VP9 segment 1 (2 frames) and Opus audio segment 1 (2 packets).
    var vp0: u8[>..] = [];
    var vp1: u8[>..] = [];
    load_vp9_pkt(0, vp0);
    load_vp9_pkt(1, vp1);
    var vseg1: u8[>..] = [];
    build_fmp4_two_sample_seg(vseg1, 1, 0, vp0[..], vp1[..], true, false);
    assert(kometa_av::mse_append_video_segment(sess, vseg1[..]) == kometa_av::MseStatus.Ok);

    const OPUS_SIL: u8[3] = [0xFC, 0xFF, 0xFE];
    var aseg1: u8[>..] = [];
    build_fmp4_two_sample_seg(aseg1, 2, 0, OPUS_SIL[..], OPUS_SIL[..], true, true);
    assert(kometa_av::mse_append_audio_segment(sess, aseg1[..]) == kometa_av::MseStatus.Ok);

    const VP9_CRC: u32[4] = [0x289c1a3c, 0x289c1a3c, 0x3adf27f5, 0x32bec3b6];
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.VideoFrame);
    assert(g_frm.width == 32 && g_frm.height == 32 && g_frm.pts_us == 0);
    assert(frame_yuv_crc32(g_frm) == VP9_CRC[0]);

    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.VideoFrame);
    assert(g_frm.pts_us == 40000 && frame_yuv_crc32(g_frm) == VP9_CRC[1]);
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.NeedMoreData);

    var played_audio: u64 = 0;
    let nf0, ast0 = kometa_av::mse_step_audio(sess, g_pcm[..]);
    assert(ast0 == kometa_av::MseStatus.AudioPcm && nf0 == 960);
    played_audio += nf0 as! u64;
    let nf1, ast1 = kometa_av::mse_step_audio(sess, g_pcm[..]);
    assert(ast1 == kometa_av::MseStatus.AudioPcm && nf1 == 960);
    played_audio += nf1 as! u64;
    let _n_need, ast_need = kometa_av::mse_step_audio(sess, g_pcm[..]);
    assert(ast_need == kometa_av::MseStatus.NeedMoreData);

    // played_audio = 1920 frames @ 48kHz => media_us = 40_000 us.
    assert(kometa_av::mse_sync_decide(sess, 40_000, played_audio) == kometa_av::AvSyncAction.Present);
    assert(kometa_av::mse_sync_decide(sess, 80_000, played_audio) == kometa_av::AvSyncAction.Wait);
    assert(kometa_av::mse_sync_decide(sess, 0, played_audio) == kometa_av::AvSyncAction.StepVideo);
    assert(kometa_av::mse_sync_decide(sess, 0, played_audio, 50_000) == kometa_av::AvSyncAction.Present);

    // Live mid-stream quality/codec switch: VP9 32x32 -> H.264 32x24 without disturbing audio or AvClock.
    var h264_init: u8[>..] = [];
    build_h264_fmp4_init(h264_init);
    assert(kometa_av::mse_append_video_init(sess, vid, h264_init[..]) == kometa_av::MseStatus.Reconfigured);
    assert(sess.video.codec == kometa_tv::VideoCodec.H264);
    assert(sess.audio.active && sess.clock.has_audio && sess.clock.sample_rate == 48000);

    var hp0: u8[>..] = [];
    var hp1: u8[>..] = [];
    var hp2: u8[>..] = [];
    var hp3: u8[>..] = [];
    var hp4: u8[>..] = [];
    load_h264_avcc_au(0, hp0);
    load_h264_avcc_au(1, hp1);
    load_h264_avcc_au(2, hp2);
    load_h264_avcc_au(3, hp3);
    load_h264_avcc_au(4, hp4);
    var vseg2: u8[>..] = [];
    var vseg3: u8[>..] = [];
    var vseg4: u8[>..] = [];
    build_fmp4_two_sample_seg(vseg2, 1, 80, hp0[..], hp1[..], true, false);
    build_fmp4_two_sample_seg(vseg3, 1, 146, hp2[..], hp3[..], false, false);
    build_fmp4_one_sample_seg(vseg4, 1, 212, hp4[..], false);
    assert(kometa_av::mse_append_video_segment(sess, vseg2[..]) == kometa_av::MseStatus.Ok);
    assert(kometa_av::mse_append_video_segment(sess, vseg3[..]) == kometa_av::MseStatus.Ok);
    assert(kometa_av::mse_append_video_segment(sess, vseg4[..]) == kometa_av::MseStatus.Ok);

    var aseg2: u8[>..] = [];
    build_fmp4_two_sample_seg(aseg2, 2, 1920, OPUS_SIL[..], OPUS_SIL[..], true, true);
    assert(kometa_av::mse_append_audio_segment(sess, aseg2[..]) == kometa_av::MseStatus.Ok);

    const H264_CRC: u32[5] = [0xd89050d0, 0xfdcb55a8, 0xcd597262, 0x83477629, 0xe59f6195];
    var h_idx: i64 = 0;
    for _ in 8 {
        let vst = kometa_av::mse_step_video(sess, vid, g_frm);
        if vst == kometa_av::MseStatus.NeedMoreData { break; }
        assert(vst == kometa_av::MseStatus.VideoFrame);
        assert(g_frm.width == 32 && g_frm.height == 24);
        assert(h_idx < 5 && frame_yuv_crc32(g_frm) == H264_CRC[h_idx]);
        h_idx += 1;
    }
    assert(h_idx > 0);

    let nf2, ast2 = kometa_av::mse_step_audio(sess, g_pcm[..]);
    assert(ast2 == kometa_av::MseStatus.AudioPcm && nf2 == 960);
    let nf3, ast3 = kometa_av::mse_step_audio(sess, g_pcm[..]);
    assert(ast3 == kometa_av::MseStatus.AudioPcm && nf3 == 960);

    // End both tracks: H.264 flushes remaining buffered frames cleanly before EOS.
    kometa_av::mse_end_video(sess);
    for _ in 8 {
        let vst = kometa_av::mse_step_video(sess, vid, g_frm);
        if vst == kometa_av::MseStatus.Eos { break; }
        assert(vst == kometa_av::MseStatus.VideoFrame);
        assert(g_frm.width == 32 && g_frm.height == 24);
        assert(h_idx < 5 && frame_yuv_crc32(g_frm) == H264_CRC[h_idx]);
        h_idx += 1;
    }
    assert(h_idx == 5);
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.Eos);

    kometa_av::mse_end_audio(sess);
    let _n_eos, ast_eos = kometa_av::mse_step_audio(sess, g_pcm[..]);
    assert(ast_eos == kometa_av::MseStatus.Eos);
}

fn test_split_webm_evict_and_safety() {
    var vid = make_video_work();
    var sess = kometa_av::MseSplitSession { .. };
    kometa_av::mse_reset(sess, vid);

    // Invalid & truncated input safety before init.
    const BAD: u8[4] = [0xDE, 0xAD, 0xBE, 0xEF];
    assert(kometa_av::mse_append_video_init(sess, vid, BAD[0..0]) == kometa_av::MseStatus.Error);
    assert(kometa_av::mse_append_video_init(sess, vid, BAD[..]) == kometa_av::MseStatus.Error);
    assert(kometa_av::mse_append_audio_init(sess, BAD[..]) == kometa_av::MseStatus.Error);
    assert(kometa_av::mse_append_video_segment(sess, BAD[..]) == kometa_av::MseStatus.Error);
    assert(kometa_av::mse_append_audio_segment(sess, BAD[..]) == kometa_av::MseStatus.Error);
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.Error);
    let _n_err, ast_err = kometa_av::mse_step_audio(sess, g_pcm[..]);
    assert(ast_err == kometa_av::MseStatus.Error);

    var wv_init: u8[>..] = [];
    var wa_init: u8[>..] = [];
    build_webm_video_init(wv_init);
    build_webm_audio_init(wa_init);

    // Truncated init returns NeedMoreData without corrupting session.
    assert(kometa_av::mse_append_video_init(sess, vid, wv_init[0..12]) == kometa_av::MseStatus.NeedMoreData);
    assert(kometa_av::mse_append_audio_init(sess, wa_init[0..12]) == kometa_av::MseStatus.NeedMoreData);

    assert(kometa_av::mse_append_video_init(sess, vid, wv_init[..]) == kometa_av::MseStatus.Ok);
    assert(kometa_av::mse_append_audio_init(sess, wa_init[..]) == kometa_av::MseStatus.Ok);
    assert(sess.video.container == kometa_av::MseTrackContainer.Webm);
    assert(sess.audio.container == kometa_av::MseTrackContainer.Webm);
    assert(sess.clock.has_audio && sess.clock.sample_rate == 48000);

    var vp0: u8[>..] = [];
    var vp1: u8[>..] = [];
    var vp2: u8[>..] = [];
    var vp3: u8[>..] = [];
    load_vp9_pkt(0, vp0);
    load_vp9_pkt(1, vp1);
    load_vp9_pkt(2, vp2);
    load_vp9_pkt(3, vp3);
    var wc1: u8[>..] = [];
    var wc2: u8[>..] = [];
    build_webm_cluster_two_pkts(wc1, 0, 1, 40, vp0[..], vp1[..], true, false);
    build_webm_cluster_two_pkts(wc2, 80, 1, 40, vp2[..], vp3[..], false, false);

    const OPUS_SIL: u8[3] = [0xFC, 0xFF, 0xFE];
    var ac1: u8[>..] = [];
    var ac2: u8[>..] = [];
    build_webm_cluster_two_pkts(ac1, 0, 2, 20, OPUS_SIL[..], OPUS_SIL[..], true, true);
    build_webm_cluster_two_pkts(ac2, 40, 2, 20, OPUS_SIL[..], OPUS_SIL[..], true, true);

    // Feed Cluster 1 in partial chunk -> NeedMoreData, then finish Cluster 1.
    let split = wc1.len / 2;
    assert(kometa_av::mse_append_video_segment(sess, wc1[0..split]) == kometa_av::MseStatus.Ok);
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.NeedMoreData);
    assert(kometa_av::mse_append_video_segment(sess, wc1[split..wc1.len]) == kometa_av::MseStatus.Ok);

    assert(kometa_av::mse_append_audio_segment(sess, ac1[..]) == kometa_av::MseStatus.Ok);

    const VP9_CRC: u32[4] = [0x289c1a3c, 0x289c1a3c, 0x3adf27f5, 0x32bec3b6];
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.VideoFrame);
    assert(frame_yuv_crc32(g_frm) == VP9_CRC[0]);
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.VideoFrame);
    assert(frame_yuv_crc32(g_frm) == VP9_CRC[1]);

    for _ in 2 {
        let nf, ast = kometa_av::mse_step_audio(sess, g_pcm[..]);
        assert(ast == kometa_av::MseStatus.AudioPcm && nf == 960);
    }

    // Evict consumed bytes and verify buffers shrink before Cluster 2 arrives.
    let vlen_before = sess.video.buf.len;
    let alen_before = sess.audio.buf.len;
    kometa_av::mse_evict_consumed(sess);
    assert(sess.video.buf.len < vlen_before);
    assert(sess.audio.buf.len < alen_before);

    assert(kometa_av::mse_append_video_segment(sess, wc2[..]) == kometa_av::MseStatus.Ok);
    assert(kometa_av::mse_append_audio_segment(sess, ac2[..]) == kometa_av::MseStatus.Ok);

    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.VideoFrame);
    assert(frame_yuv_crc32(g_frm) == VP9_CRC[2]);
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.VideoFrame);
    assert(frame_yuv_crc32(g_frm) == VP9_CRC[3]);

    for _ in 2 {
        let nf, ast = kometa_av::mse_step_audio(sess, g_pcm[..]);
        assert(ast == kometa_av::MseStatus.AudioPcm && nf == 960);
    }

    kometa_av::mse_end_video(sess);
    kometa_av::mse_end_audio(sess);
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.Eos);
    let _n_eos, ast_eos = kometa_av::mse_step_audio(sess, g_pcm[..]);
    assert(ast_eos == kometa_av::MseStatus.Eos);

    // Truncated segment at EOS must report Error rather than hanging.
    kometa_av::mse_reset(sess, vid);
    assert(kometa_av::mse_append_video_init(sess, vid, wv_init[..]) == kometa_av::MseStatus.Ok);
    assert(kometa_av::mse_append_video_segment(sess, wc1[0..split]) == kometa_av::MseStatus.Ok);
    kometa_av::mse_end_video(sess);
    assert(kometa_av::mse_step_video(sess, vid, g_frm) == kometa_av::MseStatus.Error);
}

fn main() {
    test_is_type_supported();
    test_mp4_audio_cursor_direct();
    test_split_fmp4_av_sync_and_reconfig();
    test_split_webm_evict_and_safety();
    print("av mse tests ok\n");
}
