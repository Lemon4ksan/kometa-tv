// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av session tests ok

import std;
import os;
import av from "../av";
import kometa_tv from "..";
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

fn probe_file_size(path: const u8[:]) -> i64 {
    var probe: u8[>..] = [];
    if read_file(path, 0, 1, probe) <= 0 { return 0; }
    var hi: i64 = 1;
    while hi < 0x1000_0000_0000 {
        probe.clear();
        let n = read_file(path, hi, 1, probe);
        if n < 0 { return -1; }
        if n == 0 { break; }
        hi *= 2;
    }
    var lo: i64 = hi / 2;
    var r = hi;
    while lo + 1 < r {
        let mid = lo + (r - lo) / 2;
        probe.clear();
        let n = read_file(path, mid, 1, probe);
        if n < 0 { return -1; }
        if n > 0 { lo = mid; } else { r = mid; }
    }
    return lo + 1;
}

fn pump_file_needs(
    s:        kometa_av::AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    work:     kometa_av::AvWork&,
    path:     const u8[:],
    init_st:  kometa_av::AvStatus,
    read_sum: i64&,
) -> kometa_av::AvStatus {
    var st = init_st;
    var io_tmp: u8[>..] = [];
    while st == kometa_av::AvStatus.NeedRead {
        let nd = kometa_av::av_need(s);
        assert(nd.required && nd.offset >= 0 && nd.max_bytes > 0);
        io_tmp.clear();
        let got = read_file(path, nd.offset, nd.max_bytes, io_tmp);
        assert(got > 0 && got >= nd.min_bytes);
        read_sum += got;
        st = kometa_av::av_feed_read(s, vid, work, nd.offset, io_tmp[..]);
    }
    return st;
}

fn pump_mem_needs(
    s:       kometa_av::AvSession&,
    vid:     kometa_tv::VideoCodecWork&,
    work:    kometa_av::AvWork&,
    raw:     const u8[:],
    init_st: kometa_av::AvStatus,
) -> kometa_av::AvStatus {
    var st = init_st;
    while st == kometa_av::AvStatus.NeedRead {
        let nd = kometa_av::av_need(s);
        assert(nd.required && nd.offset >= 0 && nd.offset < raw.len);
        let avail = raw.len - nd.offset;
        let take = if nd.max_bytes > 0 && nd.max_bytes < avail { nd.max_bytes } else { avail };
        assert(take >= nd.min_bytes && take > 0);
        st = kometa_av::av_feed_read(s, vid, work, nd.offset, raw[nd.offset..nd.offset + take]);
    }
    return st;
}

fn step_video_mem(
    s:   kometa_av::AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    frm: kometa_video::VideoFrame&,
    raw: const u8[:],
) -> kometa_av::AvStatus {
    loop {
        let st = kometa_av::av_step_video(s, vid, frm);
        if st == kometa_av::AvStatus.NeedRead {
            var w = kometa_av::AvWork { frame: frm, audio_ds: g_audio_ds, audio_dec: g_audio_dec };
            let fst = pump_mem_needs(s, vid, w, raw, st);
            assert(fst == kometa_av::AvStatus.Ok);
            continue;
        }
        return st;
    }
}

fn step_video_file(
    s:        kometa_av::AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    frm:      kometa_video::VideoFrame&,
    path:     const u8[:],
    read_sum: i64&,
) -> kometa_av::AvStatus {
    loop {
        let st = kometa_av::av_step_video(s, vid, frm);
        if st == kometa_av::AvStatus.NeedRead {
            var w = kometa_av::AvWork { frame: frm, audio_ds: g_audio_ds, audio_dec: g_audio_dec };
            let fst = pump_file_needs(s, vid, w, path, st, read_sum);
            assert(fst == kometa_av::AvStatus.Ok);
            continue;
        }
        return st;
    }
}

fn step_audio_file(
    s:        kometa_av::AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    work:     kometa_av::AvWork&,
    path:     const u8[:],
    read_sum: i64&,
) -> i64, kometa_av::AvStatus {
    loop {
        let n, st = kometa_av::av_step_audio(s, work, g_pcm[..]);
        if st == kometa_av::AvStatus.NeedRead {
            let fst = pump_file_needs(s, vid, work, path, st, read_sum);
            assert(fst == kometa_av::AvStatus.Ok);
            continue;
        }
        return n, st;
    }
}

fn step_audio_mem(
    s:    kometa_av::AvSession&,
    vid:  kometa_tv::VideoCodecWork&,
    work: kometa_av::AvWork&,
    raw:  const u8[:],
) -> i64, kometa_av::AvStatus {
    loop {
        let n, st = kometa_av::av_step_audio(s, work, g_pcm[..]);
        if st == kometa_av::AvStatus.NeedRead {
            let fst = pump_mem_needs(s, vid, work, raw, st);
            assert(fst == kometa_av::AvStatus.Ok);
            continue;
        }
        return n, st;
    }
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

fn hex_nibble(ch: u8) -> u8 {
    if ch >= '0' && ch <= '9' { return ch - '0'; }
    if ch >= 'a' && ch <= 'f' { return ch - 'a' + 10; }
    if ch >= 'A' && ch <= 'F' { return ch - 'A' + 10; }
    return 0;
}

fn hex_append(out: u8[>..]&, hex: const u8[:]) {
    let pairs = hex.len / 2;
    for i in pairs {
        out.push((hex_nibble(hex[i * 2]) << 4) | hex_nibble(hex[i * 2 + 1]));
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

fn push_be16(out: u8[>..]&, v: u16) {
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push((v & 0xFF) as! u8);
}

fn push_box(out: u8[>..]&, tag: const u8[:], body: const u8[:]) {
    let sz: u32 = (8 + body.len) as! u32;
    push_be32(out, sz);
    out.append(tag[0..4]);
    out.append(body);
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

fn ebml_write_simple_block(out: u8[>..]&, track: u8, rel_tc: i16, keyframe: bool, pay: const u8[:]) {
    var blk: u8[>..] = [];
    blk.push(0x80 | track);
    push_be16(blk, rel_tc as! u16);
    blk.push(if keyframe { 0x80 } else { 0x00 });
    blk.append(pay);
    ebml_write_elem(out, 0xA3, blk[..]);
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

fn build_vp9_webm_video_only(out: u8[>..]&) {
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

    var pkt: u8[>..] = [];
    var c1:  u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    load_vp9_pkt(0, pkt);
    ebml_write_simple_block(c1, 1, 0, true, pkt[..]);
    load_vp9_pkt(1, pkt);
    ebml_write_simple_block(c1, 1, 40, false, pkt[..]);
    ebml_write_elem(out, 0x1F43B675, c1[..]);

    var c2: u8[>..] = [];
    ebml_write_u8(c2, 0xE7, 80);
    load_vp9_pkt(2, pkt);
    ebml_write_simple_block(c2, 1, 0, false, pkt[..]);
    load_vp9_pkt(3, pkt);
    ebml_write_simple_block(c2, 1, 40, false, pkt[..]);
    ebml_write_elem(out, 0x1F43B675, c2[..]);
}

fn build_corrupt_vp9_webm_av(out: u8[>..]&, corrupt_second: bool) {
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
    ebml_write_elem(tracks, 0xAE, t1[..]);
    ebml_write_elem(tracks, 0xAE, t2[..]);
    ebml_write_elem(out, 0x1654AE6B, tracks[..]);

    const BAD_VP9:  u8[4] = [0xFF, 0xFF, 0xFF, 0xFF];
    const OPUS_SIL: u8[3] = [0xFC, 0xFF, 0xFE];
    var pkt: u8[>..] = [];
    var c1:  u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    if corrupt_second {
        load_vp9_pkt(0, pkt);
        ebml_write_simple_block(c1, 1, 0, true, pkt[..]);
        ebml_write_simple_block(c1, 1, 40, false, BAD_VP9[..]);
    } else {
        ebml_write_simple_block(c1, 1, 0, true, BAD_VP9[..]);
    }
    for i in 5 {
        ebml_write_simple_block(c1, 2, (i * 20) as! i16, true, OPUS_SIL[..]);
    }
    ebml_write_elem(out, 0x1F43B675, c1[..]);
}

fn build_vp9_stbl(stbl: u8[>..]&, mdat_off: u32, szs: const u32[4]&) {
    var entry: u8[>..] = [];
    for _ in 6 { entry.push(0); }
    push_be16(entry, 1);
    for _ in 16 { entry.push(0); }
    push_be16(entry, 32);
    push_be16(entry, 32);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0);
    push_be16(entry, 1);
    for _ in 32 { entry.push(0); }
    push_be16(entry, 24);
    push_be16(entry, 0xFFFF);
    const VPCC: u8[12] = [1, 0, 0, 10, 0x08, 0x00, 0, 0, 0, 0, 0, 0];
    push_box(entry, "vpcC", VPCC[..]);
    var vp09: u8[>..] = [];
    push_box(vp09, "vp09", entry[..]);
    var stsd: u8[>..] = [];
    push_be32(stsd, 0);
    push_be32(stsd, 1);
    stsd.append(vp09[..]);
    push_box(stbl, "stsd", stsd[..]);

    var stts: u8[>..] = [];
    push_be32(stts, 0);
    push_be32(stts, 1);
    push_be32(stts, 4);
    push_be32(stts, 40);
    push_box(stbl, "stts", stts[..]);
    var stsc: u8[>..] = [];
    push_be32(stsc, 0);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_be32(stsc, 4);
    push_be32(stsc, 1);
    push_box(stbl, "stsc", stsc[..]);
    var stsz: u8[>..] = [];
    push_be32(stsz, 0);
    push_be32(stsz, 0);
    push_be32(stsz, 4);
    for i in 4 { push_be32(stsz, szs[i]); }
    push_box(stbl, "stsz", stsz[..]);
    var stco: u8[>..] = [];
    push_be32(stco, 0);
    push_be32(stco, 1);
    push_be32(stco, mdat_off);
    push_box(stbl, "stco", stco[..]);
    var stss: u8[>..] = [];
    push_be32(stss, 0);
    push_be32(stss, 1);
    push_be32(stss, 1);
    push_box(stbl, "stss", stss[..]);
}

fn build_vp9_moov_end_video_only(out: u8[>..]&, pad_bytes: i64) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);

    var mdat_body: u8[>..] = [];
    var pkt:       u8[>..] = [];
    var szs:       u32[4]  = [0; 4];
    let mdat_data_off: u32 = (out.len + 8) as! u32;
    for i in 4 {
        load_vp9_pkt(i, pkt);
        szs[i] = pkt.len as! u32;
        mdat_body.append(pkt[..]);
    }
    for _ in pad_bytes { mdat_body.push(0); }
    push_box(out, "mdat", mdat_body[..]);

    var stbl: u8[>..] = [];
    build_vp9_stbl(stbl, mdat_data_off, szs);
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

fn push_avcc_nal_hex(pkt: u8[>..]&, hex: const u8[:]) {
    var raw: u8[>..] = [];
    hex_append(raw, hex);
    push_be32(pkt, raw.len as! u32);
    pkt.append(raw[..]);
}

fn load_h264_b_avcc_sample(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        var idr: u8[>..] = [];
        hex_append(idr, "658884009f660a3143dc8d780bf72cc2581b4b922ca200c1d6e52c9e0670e296f5ee122d04a20eda022e5232");
        hex_append(idr, "4aed759a433ca4f1d5801fe51607459e8ce002ebdaf0afa329ed8d5c6bbed075b5ac39608de2386da7df7f");
        hex_append(idr, "bc31448d2052628db8c583e56ec44c1749e51ad3b1d009377ffb70626c301e5cf83369445ab59adfa5908b");
        hex_append(idr, "d6f8fc51127c8e47829ca1f8f1306567f5c428b7df3488821895802653e919235d9c650162edc2d6105e6c");
        hex_append(idr, "778ba0ca907a449da6dc64d4e06e92b0e961cb895db544feba8326313e79e40dd39d3fee26047d1bb22965");
        hex_append(idr, "6fa177587f1a13eeea6eab1c90307eac598c87922c1358c3519f2335385c25ef21808df2b459583fa9ef2a");
        hex_append(idr, "15d5c596e812bba1ce88ef464946c230cca6d47de5b1aea33f7c65011733771098bacf807dc2ea6e4fd806");
        hex_append(idr, "1ecfb2756dc59f4a1ff12ecb29d7bf4fe7f4ed3665800d9e612a3917c0bb0397dfc08e90d30b5debc3e75b");
        hex_append(idr, "f8860c44a60627a0546381d20dd70b34dfd6f9d6e2ed8c861cf3ba6b8d97be1c713c4119188edf725ffe74");
        hex_append(idr, "799686d7b53d8c5f7f55de69a0b2855b8e730342e5312de3e8d13fc0640310110a30619403b546e1369b59");
        hex_append(idr, "eee42c7584c8f6d489007d310fcd9b54d5826416d3c51faf14b6b3a1f54de9245c61c99aeaf63befeeec9d");
        hex_append(idr, "96d3dc1b5d2fede6d7c97f44e74ddd292334b85806689644fc8b8cabb7d9831568c58b933df95189723a7a");
        hex_append(idr, "0c4522c6f4f6d83209108a165d146ca9c012316ed471eb3ea3c7175b1c43e9f8f547bee6e4bd0ca390b5ec");
        hex_append(idr, "a1b96ba870e669870f1530000703f0154755198151c7b65b046d2910e6b4c66fbf91179306b37ef7733015");
        hex_append(idr, "cbe4b4518689e676ec212cf26563c73d9a2aa5ac1d3b276fa32f0c6a14e521ebd6cc6feeeee2246abbd1fc");
        hex_append(idr, "1ca2dae060310928081f12b18ec3f8e3b590bcdb5ef816c611dbe96ca993c844c011dfbe2860b38c4bb088");
        hex_append(idr, "d1b3870a6b5ca87fcaf25e921705ec5285138edd945c1f8d283a115f852a1cfd99b22f0775b6f08a8e8e61");
        hex_append(idr, "f9c4aa17f7a3a70db884423825c8756e48e97565271cc20951");
        push_be32(pkt, idr.len as! u32);
        pkt.append(idr[..]);
    } else if idx == 1 {
        push_avcc_nal_hex(pkt, "419a236c447f05f4");
    } else if idx == 2 {
        push_avcc_nal_hex(pkt, "419e417888ff5941");
    } else if idx == 3 {
        push_avcc_nal_hex(pkt, "019e626a467f6240");
    } else if idx == 4 {
        push_avcc_nal_hex(pkt, "419a6549a84168994c14f19fc505a9793c4bad10b0bd961fdc0af95fac22a0ebc8c74417ab7395fe4e8d9562731508746cd2dafacf82e74a3a243890c4a274f16dd841");
    } else {
        push_avcc_nal_hex(pkt, "019e846a467fbbecab0f3458c84be1c50e3aec66e6a745");
    }
}

fn build_avc1_avcc(avcc: u8[>..]&) {
    var sps: u8[>..] = [];
    var pps: u8[>..] = [];
    hex_append(sps, "6764000aacd9447b011000000300100000030320f1225960");
    hex_append(pps, "68ebe3cb22c0");
    avcc.push(1);
    avcc.push(0x64);
    avcc.push(0x00);
    avcc.push(0x0A);
    avcc.push(0xFF);
    avcc.push(0xE1);
    push_be16(avcc, sps.len as! u16);
    avcc.append(sps[..]);
    avcc.push(1);
    push_be16(avcc, pps.len as! u16);
    avcc.append(pps[..]);
}

fn build_avc1_stbl(stbl: u8[>..]&, mdat_off: u32, szs: const u32[6]&) {
    var entry: u8[>..] = [];
    for _ in 6 { entry.push(0); }
    push_be16(entry, 1);
    for _ in 16 { entry.push(0); }
    push_be16(entry, 64);
    push_be16(entry, 48);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0);
    push_be16(entry, 1);
    for _ in 32 { entry.push(0); }
    push_be16(entry, 24);
    push_be16(entry, 0xFFFF);
    var avcc: u8[>..] = [];
    build_avc1_avcc(avcc);
    push_box(entry, "avcC", avcc[..]);
    var avc1: u8[>..] = [];
    push_box(avc1, "avc1", entry[..]);
    var stsd: u8[>..] = [];
    push_be32(stsd, 0);
    push_be32(stsd, 1);
    stsd.append(avc1[..]);
    push_box(stbl, "stsd", stsd[..]);

    var stts: u8[>..] = [];
    push_be32(stts, 0);
    push_be32(stts, 1);
    push_be32(stts, 6);
    push_be32(stts, 40);
    push_box(stbl, "stts", stts[..]);

    const CTTS_OFF: u32[6] = [80, 160, 40, 40, 130, 40];
    var ctts: u8[>..] = [];
    push_be32(ctts, 0);
    push_be32(ctts, 6);
    for i in 6 {
        push_be32(ctts, 1);
        push_be32(ctts, CTTS_OFF[i]);
    }
    push_box(stbl, "ctts", ctts[..]);

    var stsc: u8[>..] = [];
    push_be32(stsc, 0);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_be32(stsc, 6);
    push_be32(stsc, 1);
    push_box(stbl, "stsc", stsc[..]);

    var stsz: u8[>..] = [];
    push_be32(stsz, 0);
    push_be32(stsz, 0);
    push_be32(stsz, 6);
    for i in 6 { push_be32(stsz, szs[i]); }
    push_box(stbl, "stsz", stsz[..]);

    var stco: u8[>..] = [];
    push_be32(stco, 0);
    push_be32(stco, 1);
    push_be32(stco, mdat_off);
    push_box(stbl, "stco", stco[..]);

    var stss: u8[>..] = [];
    push_be32(stss, 0);
    push_be32(stss, 1);
    push_be32(stss, 1);
    push_box(stbl, "stss", stss[..]);
}

fn build_h264_b_mp4(out: u8[>..]&) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);
    var mdat_body: u8[>..] = [];
    var pkt:       u8[>..] = [];
    var szs:       u32[6]  = [0; 6];
    let mdat_data_off: u32 = (out.len + 8) as! u32;
    for i in 6 {
        load_h264_b_avcc_sample(i, pkt);
        szs[i] = pkt.len as! u32;
        mdat_body.append(pkt[..]);
    }
    push_box(out, "mdat", mdat_body[..]);

    var stbl: u8[>..] = [];
    build_avc1_stbl(stbl, mdat_data_off, szs);
    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);
    var mdhd: u8[>..] = [];
    for _ in 3 { push_be32(mdhd, 0); }
    push_be32(mdhd, 1000);
    push_be32(mdhd, 330);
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

fn test_av_open_memory_errors() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    const EMPTY: u8[1] = [0];
    assert(kometa_av::av_open_memory(sess, vid, work, EMPTY[0..0]) == kometa_av::AvStatus.Error);
    assert(kometa_av::av_step_video(sess, vid, work.frame) == kometa_av::AvStatus.Error);
    let n, ast = kometa_av::av_step_audio(sess, work, g_pcm[..]);
    assert(n == 0 && ast == kometa_av::AvStatus.Error);
    assert(kometa_av::av_seek_us(sess, vid, work, 0) == kometa_av::AvStatus.Error);

    const JUNK: u8[8] = [0xDE, 0xAD, 0xBE, 0xEF, 1, 2, 3, 4];
    assert(kometa_av::av_open_memory(sess, vid, work, JUNK[..]) == kometa_av::AvStatus.Error);
    assert(kometa_av::av_reset(sess, vid, work, 0) == kometa_av::AvStatus.Error);
}

fn test_synthetic_ivf_and_video_only() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var ivf: u8[>..] = [];
    var pkt: u8[>..] = [];
    ivf_write_hdr(ivf, "VP90", 32, 32, 25, 1, 4);
    for i in 4 {
        load_vp9_pkt(i, pkt);
        ivf_write_pkt(ivf, i as! u64, pkt[..]);
    }
    assert(kometa_av::av_open_memory(sess, vid, work, ivf[..]) == kometa_av::AvStatus.Ready);
    let iinfo = kometa_av::av_info(sess);
    assert(iinfo.container == kometa_av::AvContainer.Ivf && !iinfo.has_audio && iinfo.width == 32);
    for i in 4 {
        assert(step_video_mem(sess, vid, work.frame, ivf[..]) == kometa_av::AvStatus.VideoFrame);
        assert(work.frame.pts_us == i * 40_000);
    }
    assert(step_video_mem(sess, vid, work.frame, ivf[..]) == kometa_av::AvStatus.Eos);
    let an, ast = kometa_av::av_step_audio(sess, work, g_pcm[..]);
    assert(an == 0 && ast == kometa_av::AvStatus.Eos);
    assert(kometa_av::av_seek_us(sess, vid, work, 0) == kometa_av::AvStatus.Ok);
    assert(step_video_mem(sess, vid, work.frame, ivf[..]) == kometa_av::AvStatus.VideoFrame && work.frame.pts_us == 0);
}

fn test_synthetic_webm_and_mp4_moov_end() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var webm: u8[>..] = [];
    build_vp9_webm_video_only(webm);
    assert(kometa_av::av_open_memory(sess, vid, work, webm[..]) == kometa_av::AvStatus.Ready);
    let winfo = kometa_av::av_info(sess);
    assert(winfo.container == kometa_av::AvContainer.Webm && !winfo.has_audio && winfo.width == 32);
    for i in 4 {
        assert(step_video_mem(sess, vid, work.frame, webm[..]) == kometa_av::AvStatus.VideoFrame);
        assert(work.frame.pts_us == i * 40_000);
    }
    assert(step_video_mem(sess, vid, work.frame, webm[..]) == kometa_av::AvStatus.Eos);
    assert(kometa_av::av_seek_us(sess, vid, work, 80_000) == kometa_av::AvStatus.Ok);
    assert(step_video_mem(sess, vid, work.frame, webm[..]) == kometa_av::AvStatus.VideoFrame && work.frame.pts_us == 80_000);
    assert(kometa_av::av_seek_us(sess, vid, work, 0) == kometa_av::AvStatus.Ok);
    assert(step_video_mem(sess, vid, work.frame, webm[..]) == kometa_av::AvStatus.VideoFrame && work.frame.pts_us == 0);

    var mp4: u8[>..] = [];
    build_vp9_moov_end_video_only(mp4, 80_000);
    assert(kometa_av::av_open_memory(sess, vid, work, mp4[..]) == kometa_av::AvStatus.Ready);
    let minfo = kometa_av::av_info(sess);
    assert(minfo.container == kometa_av::AvContainer.Mp4 && !minfo.has_audio && minfo.seekable);
    assert(minfo.width == 32 && minfo.height == 32);
    for i in 4 {
        assert(step_video_mem(sess, vid, work.frame, mp4[..]) == kometa_av::AvStatus.VideoFrame);
        assert(work.frame.pts_us == i * 40_000);
    }
    assert(step_video_mem(sess, vid, work.frame, mp4[..]) == kometa_av::AvStatus.Eos);
    assert(kometa_av::av_seek_us(sess, vid, work, 80_000) == kometa_av::AvStatus.Ok);
    assert(step_video_mem(sess, vid, work.frame, mp4[..]) == kometa_av::AvStatus.VideoFrame && work.frame.pts_us == 80_000);
}

fn open_real_clip(
    sess:     kometa_av::AvSession&,
    path:     const u8[:],
    vid:      kometa_tv::VideoCodecWork&,
    work:     kometa_av::AvWork&,
    read_sum: i64&,
) -> kometa_av::AvMediaInfo {
    let fsize = probe_file_size(path);
    assert(fsize > 0);
    let init_st = kometa_av::av_reset(sess, vid, work, fsize, true);
    let st = pump_file_needs(sess, vid, work, path, init_st, read_sum);
    assert(st == kometa_av::AvStatus.Ready);
    return kometa_av::av_info(sess);
}

fn check_seek_real(
    sess:      kometa_av::AvSession&,
    path:      const u8[:],
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    target_us: i64,
    max_pts:   i64,
    read_sum:  i64&,
) {
    var w = kometa_av::AvWork { frame: frm, audio_ds: g_audio_ds, audio_dec: g_audio_dec };
    var sst = kometa_av::av_seek_us(sess, vid, w, target_us);
    if sst == kometa_av::AvStatus.NeedRead {
        sst = pump_file_needs(sess, vid, w, path, sst, read_sum);
    }
    assert(sst == kometa_av::AvStatus.Ok);
    assert(sess.clock.audio_base_us == target_us);
    assert(step_video_file(sess, vid, frm, path, read_sum) == kometa_av::AvStatus.VideoFrame);
    assert(frm.pts_us >= target_us && frm.pts_us <= max_pts);
    let nf, ast = step_audio_file(sess, vid, w, path, read_sum);
    assert(ast == kometa_av::AvStatus.AudioPcm && nf > 0);
}

fn test_real_mp4_clip(
    name:             const u8[:],
    expect_moov_skip: bool,
) -> bool {
    var vid = make_video_work();
    var work = make_work();
    var path: u8[>..] = [];
    if !find_fixture(name, path) { return false; }
    var sess = kometa_av::AvSession { .. };
    var probe_read: i64 = 0;
    let info = open_real_clip(sess, path[..], vid, work, probe_read);
    assert(info.container == kometa_av::AvContainer.Mp4);
    assert(info.video_codec == kometa_tv::VideoCodec.H264);
    assert(info.audio_codec == kometa_codec::AudioFormat.AacAdts);
    assert(info.width == 640 && info.height == 360 && info.has_video && info.has_audio);
    assert(info.sample_rate == 48_000 && info.channels == 2 && info.seekable);
    assert(info.duration_us >= 4_500_000);
    if expect_moov_skip { assert(probe_read < 200_000); }

    for _ in 3 { assert(step_video_file(sess, vid, work.frame, path[..], probe_read) == kometa_av::AvStatus.VideoFrame); }
    let nf, ast = step_audio_file(sess, vid, work, path[..], probe_read);
    assert(ast == kometa_av::AvStatus.AudioPcm && nf > 0);
    check_seek_real(sess, path[..], vid, work.frame, 2_500_000, 2_700_000, probe_read);
    check_seek_real(sess, path[..], vid, work.frame, 1_000_000, 1_200_000, probe_read);
    check_seek_real(sess, path[..], vid, work.frame, 0, 200_000, probe_read);
    return true;
}

fn test_real_webm_clip() -> bool {
    var vid = make_video_work();
    var work = make_work();
    var path: u8[>..] = [];
    if !find_fixture("sample_av.webm", path) { return false; }
    var sess = kometa_av::AvSession { .. };
    var read_sum: i64 = 0;
    let info = open_real_clip(sess, path[..], vid, work, read_sum);
    assert(info.container == kometa_av::AvContainer.Webm);
    assert(info.video_codec == kometa_tv::VideoCodec.Vp9);
    assert(info.audio_codec == kometa_codec::AudioFormat.OggOpus);
    assert(info.width == 640 && info.height == 360 && info.has_video && info.has_audio);
    assert(info.sample_rate == 48_000 && info.channels == 2 && info.seekable);
    assert(info.duration_us >= 4_500_000);

    for _ in 3 { assert(step_video_file(sess, vid, work.frame, path[..], read_sum) == kometa_av::AvStatus.VideoFrame); }
    let nf, ast = step_audio_file(sess, vid, work, path[..], read_sum);
    assert(ast == kometa_av::AvStatus.AudioPcm && nf > 0);
    check_seek_real(sess, path[..], vid, work.frame, 2_500_000, 2_700_000, read_sum);
    check_seek_real(sess, path[..], vid, work.frame, 1_000_000, 1_200_000, read_sum);

    // Seek near end and drain both video and audio to Eos.
    var sst = kometa_av::av_seek_us(sess, vid, work, 4_800_000);
    if sst == kometa_av::AvStatus.NeedRead {
        sst = pump_file_needs(sess, vid, work, path[..], sst, read_sum);
    }
    assert(sst == kometa_av::AvStatus.Ok);
    var vid_eos = false;
    for _ in 40 {
        let vst = step_video_file(sess, vid, work.frame, path[..], read_sum);
        if vst == kometa_av::AvStatus.Eos { vid_eos = true; break; }
        assert(vst == kometa_av::AvStatus.VideoFrame);
    }
    assert(vid_eos);
    var aud_eos = false;
    for _ in 64 {
        let _, est = step_audio_file(sess, vid, work, path[..], read_sum);
        if est == kometa_av::AvStatus.Eos { aud_eos = true; break; }
        assert(est == kometa_av::AvStatus.AudioPcm);
    }
    assert(aud_eos);
    return true;
}

fn test_synthetic_annexb() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var au: u8[>..] = [];
    hex_append(au, "00000001674d400aeca4bf2e0220000003002000000641e244b2c0");
    hex_append(au, "0000000168ebe1b2c8");
    hex_append(au, "000000016588840035ff0ba94d1ca73840f7d5e4ec673dcf07176c7e8c62900341526521da9f7813a5bf");
    hex_append(au, "f1e5a50a9237a958f9cb5e15aec221119247fb33e961d555290e676c41add684faff4292b161b87201fc");
    hex_append(au, "518ed85c5671783b8dd934b77540e3cf27ddf5e9374b4bfe044b7c64eb0e0163784263fe0b9c686b8446");
    hex_append(au, "90e6b55fb6b0e7d1493428624e9ce93e61991ee24baba9a958105fb374875ed431f03f0afeaf7d776703");
    hex_append(au, "f67d800a662d5daebd115899a27b5a785ff72b3d4df0c61bf500928793063c5d4c4dc941f0e4b8d61803");
    hex_append(au, "9371590e2902d701868050484230b450004d4a833348989c73547ed695e5fd37035c76ce0e938287ec66");
    hex_append(au, "275469cd653fa6e1bb8ced50b1b27bf04daae9510dd4c476366df3348d3a9ef7b2ee08ed6ab5545e6160");
    hex_append(au, "f54d30ce5a4a7e8eb55a3373a29ec99b8e1869880858341c6de5a562432b7fbc7bfa0fd3dce150aa3ed6");
    hex_append(au, "4694554e4a60981503883a83fec49b3184b7b8a7a90c698374d9e944b7b04256b6b537d07ae1a082f9ae");
    hex_append(au, "7d7de440d3a7d15e9851bc569015eb7d8e5b88bee6f9cfc7a4a4def485fe19c908f6b68b170207287de8");
    hex_append(au, "e316901c58c66082029c3abe3af677951d3e7a37dbba8e75fb87c90ccae8509a6ba68ccb5881");
    assert(kometa_av::av_open_memory(sess, vid, work, au[..]) == kometa_av::AvStatus.Ready);
    assert(kometa_av::av_info(sess).container == kometa_av::AvContainer.AnnexBH264);
    assert(step_video_mem(sess, vid, work.frame, au[..]) == kometa_av::AvStatus.VideoFrame);
    assert(step_video_mem(sess, vid, work.frame, au[..]) == kometa_av::AvStatus.Eos);
}

fn test_video_error_isolation_frame0() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var webm0: u8[>..] = [];
    build_corrupt_vp9_webm_av(webm0, false);

    assert(kometa_av::av_open_memory(sess, vid, work, webm0[..]) == kometa_av::AvStatus.Ready);
    let info = kometa_av::av_info(sess);
    assert(info.has_video && info.has_audio && info.sample_rate == 48_000);
    let init_verr, init_err = kometa_av::av_video_error(sess);
    assert(!init_verr && init_err == kometa_video::VideoError.Ok);

    // Frame-0 corrupt VP9 packet fails video without tearing down audio or Streaming phase.
    assert(step_video_mem(sess, vid, work.frame, webm0[..]) == kometa_av::AvStatus.Error);
    let has_verr, verr = kometa_av::av_video_error(sess);
    assert(has_verr && verr == kometa_video::VideoError.InvalidHeader);
    assert(sess.phase == kometa_av::AvPhase.Streaming && sess.ready && sess.video_eos);
    assert(!sess.video_draining && !sess.video_flushing);
    assert(kometa_av::av_step_video(sess, vid, work.frame) == kometa_av::AvStatus.Error);

    // Audio continues decoding normally after isolated video error.
    for _ in 3 {
        let nf, ast = step_audio_mem(sess, vid, work, webm0[..]);
        assert(ast == kometa_av::AvStatus.AudioPcm && nf > 0);
    }

    // av_reset clears video error state cleanly.
    assert(kometa_av::av_reset(sess, vid, work, webm0.len) == kometa_av::AvStatus.NeedRead);
    let rst_verr, rst_err = kometa_av::av_video_error(sess);
    assert(!rst_verr && rst_err == kometa_video::VideoError.Ok);
}

fn test_video_error_isolation_seek() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var webm1: u8[>..] = [];
    build_corrupt_vp9_webm_av(webm1, true);
    assert(kometa_av::av_open_memory(sess, vid, work, webm1[..]) == kometa_av::AvStatus.Ready);
    assert(step_video_mem(sess, vid, work.frame, webm1[..]) == kometa_av::AvStatus.VideoFrame);
    assert(step_video_mem(sess, vid, work.frame, webm1[..]) == kometa_av::AvStatus.Error);
    let mid_verr, mid_err = kometa_av::av_video_error(sess);
    assert(mid_verr && mid_err == kometa_video::VideoError.InvalidHeader);
    let nf1, ast1 = step_audio_mem(sess, vid, work, webm1[..]);
    assert(ast1 == kometa_av::AvStatus.AudioPcm && nf1 > 0);

    var sst = kometa_av::av_seek_us(sess, vid, work, 0);
    if sst == kometa_av::AvStatus.NeedRead {
        sst = pump_mem_needs(sess, vid, work, webm1[..], sst);
    }
    assert(sst == kometa_av::AvStatus.Ok);
    let post_verr, post_err = kometa_av::av_video_error(sess);
    assert(!post_verr && post_err == kometa_video::VideoError.Ok);
    assert(step_video_mem(sess, vid, work.frame, webm1[..]) == kometa_av::AvStatus.VideoFrame);
    let nf2, ast2 = step_audio_mem(sess, vid, work, webm1[..]);
    assert(ast2 == kometa_av::AvStatus.AudioPcm && nf2 > 0);
}

fn test_h264_nonref_avcc_helper() {
    var pkt: u8[>..] = [];
    assert(!kometa_av::av_h264_pkt_is_nonref_avcc(pkt[..]));

    // 4-byte length + non-ref non-IDR slice (nal_hdr = 0x01).
    push_avcc_nal_hex(pkt, "019e626a");
    assert(kometa_av::av_h264_pkt_is_nonref_avcc(pkt[..]));

    // Multiple non-ref slices in one AU packet -> still true.
    push_avcc_nal_hex(pkt, "019e846a");
    assert(kometa_av::av_h264_pkt_is_nonref_avcc(pkt[..]));

    // Reference non-IDR (0x41), IDR (0x65), SPS (0x67), PPS (0x68), forbidden bit (0x81) -> false.
    var p_ref: u8[>..] = [];
    push_avcc_nal_hex(p_ref, "419a236c");
    assert(!kometa_av::av_h264_pkt_is_nonref_avcc(p_ref[..]));

    var p_idr: u8[>..] = [];
    push_avcc_nal_hex(p_idr, "65888400");
    assert(!kometa_av::av_h264_pkt_is_nonref_avcc(p_idr[..]));

    var p_sps: u8[>..] = [];
    push_avcc_nal_hex(p_sps, "6764000a");
    assert(!kometa_av::av_h264_pkt_is_nonref_avcc(p_sps[..]));

    var p_pps: u8[>..] = [];
    push_avcc_nal_hex(p_pps, "68ebe3cb");
    assert(!kometa_av::av_h264_pkt_is_nonref_avcc(p_pps[..]));

    // Mixed non-ref slice + SEI -> false; truncated length or zero length -> false.
    pkt.clear();
    push_avcc_nal_hex(pkt, "06050100");
    push_avcc_nal_hex(pkt, "019e626a");
    assert(!kometa_av::av_h264_pkt_is_nonref_avcc(pkt[..]));

    const MAL_TRUNC: u8[6] = [0, 0, 0, 5, 0x01, 0xAA];
    const MAL_ZERO:  u8[5] = [0, 0, 0, 0, 0x01];
    const MAL_FORB:  u8[6] = [0, 0, 0, 2, 0x81, 0xAA];
    assert(!kometa_av::av_h264_pkt_is_nonref_avcc(MAL_TRUNC[..]));
    assert(!kometa_av::av_h264_pkt_is_nonref_avcc(MAL_ZERO[..]));
    assert(!kometa_av::av_h264_pkt_is_nonref_avcc(MAL_FORB[..]));

    // Verify sample 3 and 5 from H.264 B-pyramid stream are non-ref, while 0/1/2/4 are ref.
    for i in 6 {
        load_h264_b_avcc_sample(i, pkt);
        let expect = i == 3 || i == 5;
        assert(kometa_av::av_h264_pkt_is_nonref_avcc(pkt[..]) == expect);
    }
}

fn step_slice_mem(
    s:                 kometa_av::AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    frm:               kometa_video::VideoFrame&,
    raw:               const u8[:],
    max_steps:         i64,
    flush_if_draining: bool,
) -> kometa_av::AvStatus {
    for _ in 8 {
        let st = kometa_av::av_step_video_slice(s, vid, frm, max_steps, flush_if_draining);
        if st == kometa_av::AvStatus.NeedRead {
            var w = kometa_av::AvWork { frame: frm, audio_ds: g_audio_ds, audio_dec: g_audio_dec };
            assert(pump_mem_needs(s, vid, w, raw, st) == kometa_av::AvStatus.Ok);
            continue;
        }
        return st;
    }
    return kometa_av::AvStatus.Ok;
}

fn test_h264_reordered_scrub_and_seek() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var mp4: u8[>..] = [];
    build_h264_b_mp4(mp4);

    assert(kometa_av::av_open_memory(sess, vid, work, mp4[..]) == kometa_av::AvStatus.Ready);
    var seq_pts: i64[6] = [0; 6];
    var seq_crc: u32[6] = [0; 6];
    for i in 6 {
        assert(step_video_mem(sess, vid, work.frame, mp4[..]) == kometa_av::AvStatus.VideoFrame);
        seq_pts[i] = work.frame.pts_us;
        seq_crc[i] = frame_yuv_crc32(work.frame);
        if i > 0 { assert(seq_pts[i] > seq_pts[i - 1]); }
    }
    assert(step_video_mem(sess, vid, work.frame, mp4[..]) == kometa_av::AvStatus.Eos);

    // Keyframe seek + av_step_video_slice(..., flush_if_draining=true) yields frame 0 after 1 sample
    // without corrupting DPB references for frames 1..5.
    assert(kometa_av::av_peek_seek_keyframe(sess, 180_000) == 0);
    let k0, seeked0 = kometa_av::av_seek_video_keyframe(sess, vid, 180_000);
    assert(k0 == 0 && seeked0 && sess.cur_gop_kidx == 0);
    assert(step_slice_mem(sess, vid, work.frame, mp4[..], 16, true) == kometa_av::AvStatus.VideoFrame);
    assert(sess.mp4.pos == 1);
    assert(work.frame.pts_us == seq_pts[0] && frame_yuv_crc32(work.frame) == seq_crc[0]);
    assert(sess.last_video_pts_us == seq_pts[0]);

    for i in 1..6 {
        assert(step_video_mem(sess, vid, work.frame, mp4[..]) == kometa_av::AvStatus.VideoFrame);
        assert(work.frame.pts_us == seq_pts[i] && frame_yuv_crc32(work.frame) == seq_crc[i]);
    }
    assert(step_video_mem(sess, vid, work.frame, mp4[..]) == kometa_av::AvStatus.Eos);

    // Same-GOP forward seek preserves cur_gop_kidx & mp4.pos and yields exact frame.
    let k1, seeked1 = kometa_av::av_seek_video_keyframe(sess, vid, 0);
    assert(k1 == 0 && seeked1);
    assert(step_slice_mem(sess, vid, work.frame, mp4[..], 16, true) == kometa_av::AvStatus.VideoFrame);
    let k_same, seeked_same = kometa_av::av_seek_video_keyframe(sess, vid, seq_pts[3]);
    assert(k_same == 0 && !seeked_same);
    assert(kometa_av::av_seek_us(sess, vid, work, seq_pts[3]) == kometa_av::AvStatus.Ok);
    assert(sess.cur_gop_kidx == 0 && sess.mp4.pos >= 1);
    assert(step_video_mem(sess, vid, work.frame, mp4[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == seq_pts[3] && frame_yuv_crc32(work.frame) == seq_crc[3]);

    // Full seek preroll skipping non-ref frames outputs exact same YUV frame as sequential decoding.
    assert(kometa_av::av_open_memory(sess, vid, work, mp4[..]) == kometa_av::AvStatus.Ready);
    assert(kometa_av::av_seek_us(sess, vid, work, seq_pts[5]) == kometa_av::AvStatus.Ok);
    assert(step_video_mem(sess, vid, work.frame, mp4[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == seq_pts[5] && frame_yuv_crc32(work.frame) == seq_crc[5]);
}

fn step_slice_file(
    s:                 kometa_av::AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    frm:               kometa_video::VideoFrame&,
    path:              const u8[:],
    read_sum:          i64&,
    max_steps:         i64,
    flush_if_draining: bool,
) -> kometa_av::AvStatus {
    for _ in 8 {
        let st = kometa_av::av_step_video_slice(s, vid, frm, max_steps, flush_if_draining);
        if st == kometa_av::AvStatus.NeedRead {
            var w = kometa_av::AvWork { frame: frm, audio_ds: g_audio_ds, audio_dec: g_audio_dec };
            assert(pump_file_needs(s, vid, w, path, st, read_sum) == kometa_av::AvStatus.Ok);
            continue;
        }
        return st;
    }
    return kometa_av::AvStatus.Ok;
}

fn test_real_mp4_scrub_and_seek() -> bool {
    var vid = make_video_work();
    var work = make_work();
    var path: u8[>..] = [];
    if !find_fixture("sample_av.mp4", path) { return false; }

    var sess = kometa_av::AvSession { .. };
    var read_sum: i64 = 0;
    let _info = open_real_clip(sess, path[..], vid, work, read_sum);

    // Sequential reference up to 1_200_000 us.
    var exp_pts: i64 = -1;
    var exp_crc: u32 = 0;
    for _ in 80 {
        assert(step_video_file(sess, vid, work.frame, path[..], read_sum) == kometa_av::AvStatus.VideoFrame);
        if work.frame.pts_us >= 1_200_000 {
            exp_pts = work.frame.pts_us;
            exp_crc = frame_yuv_crc32(work.frame);
            break;
        }
    }
    assert(exp_pts >= 1_200_000);

    // Full seek preroll from start matches sequential YUV CRC32.
    var sst = kometa_av::av_seek_us(sess, vid, work, 1_200_000);
    if sst == kometa_av::AvStatus.NeedRead { sst = pump_file_needs(sess, vid, work, path[..], sst, read_sum); }
    assert(sst == kometa_av::AvStatus.Ok);
    assert(step_video_file(sess, vid, work.frame, path[..], read_sum) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == exp_pts && frame_yuv_crc32(work.frame) == exp_crc);

    // Keyframe scrub preview + same-GOP forward seek preserves cur_gop_kidx.
    let k0 = kometa_av::av_peek_seek_keyframe(sess, 0);
    let k_s, _ = kometa_av::av_seek_video_keyframe(sess, vid, 0);
    assert(k0 == 0 && k_s == 0 && sess.cur_gop_kidx == 0);
    assert(step_slice_file(sess, vid, work.frame, path[..], read_sum, 16, true) == kometa_av::AvStatus.VideoFrame);
    assert(sess.mp4.pos == 1);
    let prev_k = sess.cur_gop_kidx;
    var sst2 = kometa_av::av_seek_us(sess, vid, work, 200_000);
    if sst2 == kometa_av::AvStatus.NeedRead { sst2 = pump_file_needs(sess, vid, work, path[..], sst2, read_sum); }
    assert(sst2 == kometa_av::AvStatus.Ok && sess.cur_gop_kidx == prev_k);
    assert(step_video_file(sess, vid, work.frame, path[..], read_sum) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us >= 200_000);
    return true;
}

fn pump_video_only_mem(
    s:       kometa_av::AvSession&,
    vid:     kometa_tv::VideoCodecWork&,
    raw:     const u8[:],
    init_st: kometa_av::AvStatus,
) -> kometa_av::AvStatus {
    var st = init_st;
    while st == kometa_av::AvStatus.NeedRead {
        let off, take, ok = kometa_av::av_memory_next_slice(s, raw);
        assert(ok && off >= 0 && take > 0 && off <= raw.len && take <= raw.len - off);
        st = kometa_av::av_feed_video_read(s, vid, off, raw[off..off + take]);
    }
    return st;
}

fn step_video_only_mem(
    s:   kometa_av::AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    frm: kometa_video::VideoFrame&,
    raw: const u8[:],
) -> kometa_av::AvStatus {
    loop {
        let st = kometa_av::av_step_video(s, vid, frm);
        if st == kometa_av::AvStatus.NeedRead {
            assert(pump_video_only_mem(s, vid, raw, st) == kometa_av::AvStatus.Ok);
            continue;
        }
        return st;
    }
}

fn test_video_only_session_helpers() {
    var vid = make_video_work();
    var frm = kometa_video::VideoFrame { .. };
    var sess = kometa_av::AvSession { .. };
    assert(kometa_av::av_reset_video(sess, vid, 0) == kometa_av::AvStatus.Error);

    var mp4: u8[>..] = [];
    build_h264_b_mp4(mp4);
    assert(kometa_av::av_open_video_memory(sess, vid, mp4[..]) == kometa_av::AvStatus.Ready);
    let minfo = kometa_av::av_info(sess);
    assert(minfo.has_video && !minfo.has_audio && !kometa_av::av_may_have_audio(sess));
    assert(minfo.width == 64 && minfo.height == 48);
    assert(step_video_only_mem(sess, vid, frm, mp4[..]) == kometa_av::AvStatus.VideoFrame);
    let pts0 = frm.pts_us;

    assert(kometa_av::av_seek_video_us(sess, vid, 200_000) == kometa_av::AvStatus.Ok);
    assert(step_video_only_mem(sess, vid, frm, mp4[..]) == kometa_av::AvStatus.VideoFrame);
    assert(frm.pts_us >= 200_000);

    let kf, seeked_f = kometa_av::av_seek_video_keyframe(sess, vid, 0, true);
    assert(kf == 0 && seeked_f && sess.mp4.pos == 0);
    assert(kometa_av::av_step_video_slice(sess, vid, frm, 16, true) == kometa_av::AvStatus.VideoFrame);
    assert(frm.pts_us == pts0 && sess.mp4.pos == 1);

    var webm: u8[>..] = [];
    build_corrupt_vp9_webm_av(webm, true);
    assert(kometa_av::av_open_video_memory(sess, vid, webm[..]) == kometa_av::AvStatus.Ready);
    let winfo = kometa_av::av_info(sess);
    assert(winfo.has_video && !winfo.has_audio && kometa_av::av_may_have_audio(sess));
}

fn build_large_seek_stbl(stbl: u8[>..]&, mdat_off: u32, num_samples: i64, kf_1based: const u32[:]) {
    var entry: u8[>..] = [];
    for _ in 6 { entry.push(0); }
    push_be16(entry, 1);
    for _ in 16 { entry.push(0); }
    push_be16(entry, 32);
    push_be16(entry, 32);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0);
    push_be16(entry, 1);
    for _ in 32 { entry.push(0); }
    push_be16(entry, 24);
    push_be16(entry, 0xFFFF);
    const VPCC: u8[12] = [1, 0, 0, 10, 0x08, 0x00, 0, 0, 0, 0, 0, 0];
    push_box(entry, "vpcC", VPCC[..]);
    var vp09: u8[>..] = [];
    push_box(vp09, "vp09", entry[..]);
    var stsd: u8[>..] = [];
    push_be32(stsd, 0);
    push_be32(stsd, 1);
    stsd.append(vp09[..]);
    push_box(stbl, "stsd", stsd[..]);

    var stts: u8[>..] = [];
    push_be32(stts, 0);
    push_be32(stts, 1);
    push_be32(stts, num_samples as! u32);
    push_be32(stts, 1);
    push_box(stbl, "stts", stts[..]);

    var stsc: u8[>..] = [];
    push_be32(stsc, 0);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_be32(stsc, num_samples as! u32);
    push_be32(stsc, 1);
    push_box(stbl, "stsc", stsc[..]);

    var stsz: u8[>..] = [];
    push_be32(stsz, 0);
    push_be32(stsz, 4);
    push_be32(stsz, num_samples as! u32);
    push_box(stbl, "stsz", stsz[..]);

    var stco: u8[>..] = [];
    push_be32(stco, 0);
    push_be32(stco, 1);
    push_be32(stco, mdat_off);
    push_box(stbl, "stco", stco[..]);

    if kf_1based.len > 0 {
        var stss: u8[>..] = [];
        push_be32(stss, 0);
        push_be32(stss, kf_1based.len as! u32);
        for &kf in kf_1based { push_be32(stss, kf); }
        push_box(stbl, "stss", stss[..]);
    }
}

fn build_large_seek_mp4(out: u8[>..]&, num_samples: i64, kf_1based: const u32[:]) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);

    let mdat_data_off: u32 = (out.len + 8) as! u32;
    var mdat_body: u8[>..] = [];
    mdat_body.resize(num_samples * 4, 0x82);
    push_box(out, "mdat", mdat_body[..]);

    var stbl: u8[>..] = [];
    build_large_seek_stbl(stbl, mdat_data_off, num_samples, kf_1based);
    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);
    var mdhd: u8[>..] = [];
    for _ in 3 { push_be32(mdhd, 0); }
    push_be32(mdhd, 1000);
    push_be32(mdhd, num_samples as! u32);
    var hdlr: u8[>..] = [];
    for _ in 2 { push_be32(hdlr, 0); }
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

fn ref_linear_seek_sample(cur: const kometa_tv::Mp4VideoCursor&, target_us: i64) -> i64 {
    let samples = cur.samples[..];
    if samples.len == 0 { return -1; }
    var best: i64 = 0;
    for i in samples.len {
        let s = samples[i];
        if s.keyframe && s.pts_us <= target_us { best = i; }
    }
    return best;
}

fn check_seek_targets(cur: const kometa_tv::Mp4VideoCursor&, targets: const i64[:]) {
    for &tgt in targets {
        let got = kometa_tv::mp4_find_seek_sample(cur, tgt);
        let exp = ref_linear_seek_sample(cur, tgt);
        assert(got == exp);
    }
}

fn test_mp4_large_binary_seek() {
    var cur = kometa_tv::Mp4VideoCursor { .. };
    var kfs: u32[>..] = [];
    for k in 170 { kfs.push((k * 30 + 1) as! u32); }
    var mp4: u8[>..] = [];
    build_large_seek_mp4(mp4, 5100, kfs[..]);
    assert(kometa_tv::mp4_open_video(cur, mp4[..]) == kometa_tv::DemuxStatus.Ok);
    assert(cur.samples.len == 5100 && cur.keyframes.len == 170 && cur.kf_stride == 1);

    const SPARSE_T: i64[8] = [-500, 0, 29_999, 30_000, 31_500, 2_550_000, 5_069_999, 6_000_000];
    check_seek_targets(cur, SPARSE_T[..]);

    // Unsorted / duplicate `stss` entries still produce sorted keyframe index.
    const UNSORTED_KFS: u32[4] = [301, 1, 151, 301];
    build_large_seek_mp4(mp4, 400, UNSORTED_KFS[..]);
    assert(kometa_tv::mp4_open_video(cur, mp4[..]) == kometa_tv::DemuxStatus.Ok);
    assert(cur.keyframes.len == 3 && cur.keyframes[0] == 0 && cur.keyframes[1] == 150 && cur.keyframes[2] == 300);
    const UNSORTED_T: i64[5] = [0, 149_999, 150_000, 299_999, 350_000];
    check_seek_targets(cur, UNSORTED_T[..]);

    // > 4096 keyframes (`stss` omitted -> all 5000 keyframes) triggers stride downsampling + window scan.
    var empty_kfs: u32[>..] = [];
    build_large_seek_mp4(mp4, 5000, empty_kfs[..]);
    assert(kometa_tv::mp4_open_video(cur, mp4[..]) == kometa_tv::DemuxStatus.Ok);
    assert(cur.samples.len == 5000 && cur.kf_stride == 2 && cur.keyframes.len == 2500);
    const STRIDE_T: i64[8] = [-10, 0, 1_000, 2_000, 123_456, 2_500_000, 4_999_000, 9_000_000];
    check_seek_targets(cur, STRIDE_T[..]);

    // Verify `AvSession` keyframe peek matches over the 5000-sample `moov`-end container too.
    var vid = make_video_work();
    var sess = kometa_av::AvSession { .. };
    assert(kometa_av::av_open_video_memory(sess, vid, mp4[..]) == kometa_av::AvStatus.Ready);
    assert(kometa_av::av_peek_seek_keyframe(sess, 4_999_000) == 4999);

    // Fallback path when synthetic test sets `samples` directly with `cur.keyframes.len == 0`.
    cur.keyframes.clear();
    assert(kometa_tv::mp4_find_seek_sample(cur, 123_456) == 123);
    assert(kometa_tv::mp4_find_seek_sample(cur, 4_999_000) == 4999);
}

fn ebml_write_u32_be(out: u8[>..]&, id: u32, v: u32) {
    var b: u8[>..] = [];
    push_be32(b, v);
    ebml_write_elem(out, id, b[..]);
}

fn push_zlib_stored(out: u8[>..]&, raw: const u8[:]) {
    out.push(0x78);
    out.push(0x9C);
    out.push(0x01);
    push_le16(out, raw.len as! u16);
    push_le16(out, (raw.len ^ 0xFFFF) as! u16);
    out.append(raw);
    push_be32(out, kometa_video::adler32_sum(raw));
}

fn ebml_write_cue_point(cues: u8[>..]&, tc: u32, track: u8, cluster_rel: u32) {
    var tp: u8[>..] = [];
    ebml_write_u8(tp, 0xF7, track);
    ebml_write_u32_be(tp, 0xF1, cluster_rel);
    var cp: u8[>..] = [];
    ebml_write_u32_be(cp, 0xB3, tc);
    ebml_write_elem(cp, 0xB7, tp[..]);
    ebml_write_elem(cues, 0xBB, cp[..]);
}

fn ebml_write_ebml_hdr(out: u8[>..]&, doc_type: const u8[:]) {
    out.clear();
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, doc_type);
    ebml_write_elem(out, 0x1A45DFA3, ebml_body[..]);
    ebml_push_id(out, 0x18538067);
    out.push(0xFF);
}

fn ebml_write_vp9_track(tracks: u8[>..]&, comp_algo: i32, strip_bytes: const u8[:]) {
    var vid_box: u8[>..] = [];
    ebml_write_u16_be(vid_box, 0xB0, 32);
    ebml_write_u16_be(vid_box, 0xBA, 32);
    var t1: u8[>..] = [];
    ebml_write_u8(t1, 0xD7, 1);
    ebml_write_u8(t1, 0x83, 1);
    ebml_write_elem(t1, 0x86, "V_VP9");
    ebml_write_elem(t1, 0xE0, vid_box[..]);
    if comp_algo == 0 || comp_algo == 3 {
        var cc: u8[>..] = [];
        ebml_write_u8(cc, 0x4254, comp_algo as! u8);
        if comp_algo == 3 && strip_bytes.len > 0 {
            ebml_write_elem(cc, 0x4255, strip_bytes);
        }
        var ce: u8[>..] = [];
        ebml_write_u8(ce, 0x5033, 0);
        ebml_write_elem(ce, 0x5034, cc[..]);
        var ces: u8[>..] = [];
        ebml_write_elem(ces, 0x6240, ce[..]);
        ebml_write_elem(t1, 0x6D80, ces[..]);
    }
    ebml_write_elem(tracks, 0xAE, t1[..]);
}

fn ebml_write_audio_track(tracks: u8[>..]&, track: u8, codec_id: const u8[:], priv: const u8[:]) {
    var aud_box: u8[>..] = [];
    ebml_write_u8(aud_box, 0x9F, 2);
    var t2: u8[>..] = [];
    ebml_write_u8(t2, 0xD7, track);
    ebml_write_u8(t2, 0x83, 2);
    ebml_write_elem(t2, 0x86, codec_id);
    if priv.len > 0 { ebml_write_elem(t2, 0x63A2, priv); }
    ebml_write_elem(t2, 0xE1, aud_box[..]);
    ebml_write_elem(tracks, 0xAE, t2[..]);
}

fn build_mkv_unsup_audio_pass(
    out:        u8[>..]&,
    doc_type:   const u8[:],
    codec_id:   const u8[:],
    priv:       const u8[:],
    c1_rel_in:  u32,
    c2_rel_in:  u32,
    c1_rel_out: u32&,
    c2_rel_out: u32&,
) {
    ebml_write_ebml_hdr(out, doc_type);
    let seg_start = out.len;
    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);
    ebml_write_elem(out, 0x1549A966, info_body[..]);

    var tracks: u8[>..] = [];
    ebml_write_vp9_track(tracks, -1, out[0..0]);
    ebml_write_audio_track(tracks, 2, codec_id, priv);
    ebml_write_elem(out, 0x1654AE6B, tracks[..]);

    var cues: u8[>..] = [];
    ebml_write_cue_point(cues, 0, 1, c1_rel_in);
    ebml_write_cue_point(cues, 80, 1, c2_rel_in);
    ebml_write_elem(out, 0x1C53BB6B, cues[..]);

    const LACED_AUD: u8[7] = [0x82, 1, 2, 0xAA, 0xBB, 0xCC, 0xDD];
    var pkt: u8[>..] = [];
    c1_rel_out = (out.len - seg_start) as! u32;
    var c1: u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    load_vp9_pkt(0, pkt);
    ebml_write_simple_block(c1, 1, 0, true, pkt[..]);
    ebml_write_simple_block(c1, 2, 10, true, LACED_AUD[..]);
    load_vp9_pkt(1, pkt);
    ebml_write_simple_block(c1, 1, 40, false, pkt[..]);
    ebml_write_elem(out, 0x1F43B675, c1[..]);

    c2_rel_out = (out.len - seg_start) as! u32;
    var c2: u8[>..] = [];
    ebml_write_u8(c2, 0xE7, 80);
    load_vp9_pkt(0, pkt);
    ebml_write_simple_block(c2, 1, 0, true, pkt[..]);
    ebml_write_simple_block(c2, 2, 20, true, LACED_AUD[..]);
    load_vp9_pkt(1, pkt);
    ebml_write_simple_block(c2, 1, 40, false, pkt[..]);
    ebml_write_elem(out, 0x1F43B675, c2[..]);
}

fn test_mkv_unsupported_audio_fallback() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var mkv: u8[>..] = [];
    const DTS_CFG: u8[2] = [0x11, 0x90];
    var r1: u32 = 0;
    var r2: u32 = 0;
    build_mkv_unsup_audio_pass(mkv, "matroska", "A_DTS", DTS_CFG[..], 0, 0, r1, r2);
    build_mkv_unsup_audio_pass(mkv, "matroska", "A_DTS", DTS_CFG[..], r1, r2, r1, r2);

    assert(kometa_av::av_open_memory(sess, vid, work, mkv[..]) == kometa_av::AvStatus.Ready);
    let info = kometa_av::av_info(sess);
    assert(info.container == kometa_av::AvContainer.Webm);
    assert(info.has_video);
    assert(!info.has_audio);
    assert(!kometa_av::av_may_have_audio(sess));
    assert(sess.audio_eos);
    assert(info.width == 32);
    assert(sess.webm_cues_loaded);
    assert(sess.webm_cues.len == 2);
    for i in 4 {
        assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.VideoFrame);
        assert(work.frame.pts_us == i * 40_000);
    }
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.Eos);
    assert(kometa_av::av_seek_us(sess, vid, work, 80_000) == kometa_av::AvStatus.Ok);
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 80_000);

    const BAD_OPUS: u8[19] = [
        'O', 'p', 'u', 's', 'H', 'e', 'a', 'd',
        99, 2, 0, 0, 0x80, 0xBB, 0, 0, 0, 0, 0,
    ];
    build_mkv_unsup_audio_pass(mkv, "webm", "A_OPUS", BAD_OPUS[..], 0, 0, r1, r2);
    build_mkv_unsup_audio_pass(mkv, "webm", "A_OPUS", BAD_OPUS[..], r1, r2, r1, r2);
    assert(kometa_av::av_open_memory(sess, vid, work, mkv[..]) == kometa_av::AvStatus.Ready);
    let binfo = kometa_av::av_info(sess);
    assert(binfo.has_video);
    assert(!binfo.has_audio);
    assert(!kometa_av::av_may_have_audio(sess));
    assert(sess.audio_eos);
    for i in 4 {
        assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.VideoFrame);
        assert(work.frame.pts_us == i * 40_000);
    }
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.Eos);
}

fn build_mkv_tail_seekhead_pass(
    out:         u8[>..]&,
    cues_rel_in: u32,
    seg_start:   i64&,
    c1_abs:      i64&,
    c2_abs:      i64&,
    cues_abs:    i64&,
) {
    ebml_write_ebml_hdr(out, "matroska");
    seg_start = out.len;

    var sk: u8[>..] = [];
    ebml_write_u32_be(sk, 0x53AB, 0x1C53BB6B);
    ebml_write_u32_be(sk, 0x53AC, cues_rel_in);
    var sh: u8[>..] = [];
    ebml_write_elem(sh, 0x4DBB, sk[..]);
    ebml_write_elem(out, 0x114D9B74, sh[..]);

    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);
    ebml_write_elem(out, 0x1549A966, info_body[..]);

    var tracks: u8[>..] = [];
    ebml_write_vp9_track(tracks, -1, out[0..0]);
    ebml_write_audio_track(tracks, 2, "A_AAC", out[0..0]);
    ebml_write_elem(out, 0x1654AE6B, tracks[..]);

    var pkt: u8[>..] = [];
    c1_abs = out.len;
    var c1: u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    load_vp9_pkt(0, pkt);
    ebml_write_simple_block(c1, 1, 0, true, pkt[..]);
    load_vp9_pkt(1, pkt);
    ebml_write_simple_block(c1, 1, 40, false, pkt[..]);
    ebml_write_elem(out, 0x1F43B675, c1[..]);

    var void_zeros: u8[>..] = [];
    void_zeros.resize(14_000, 0);
    for _ in 5 { ebml_write_elem(out, 0xEC, void_zeros[..]); }

    c2_abs = out.len;
    var c2: u8[>..] = [];
    ebml_write_u8(c2, 0xE7, 80);
    load_vp9_pkt(0, pkt);
    ebml_write_simple_block(c2, 1, 0, true, pkt[..]);
    load_vp9_pkt(1, pkt);
    ebml_write_simple_block(c2, 1, 40, false, pkt[..]);
    ebml_write_elem(out, 0x1F43B675, c2[..]);

    cues_abs = out.len;
    var cues: u8[>..] = [];
    ebml_write_cue_point(cues, 0, 1, (c1_abs - seg_start) as! u32);
    ebml_write_cue_point(cues, 80, 1, (c2_abs - seg_start) as! u32);
    ebml_write_elem(out, 0x1C53BB6B, cues[..]);
}

fn test_mkv_tail_seekhead_cues_seek() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var mkv:      u8[>..] = [];
    var seg_s:    i64     = 0;
    var c1_off:   i64     = 0;
    var c2_off:   i64     = 0;
    var cues_off: i64     = 0;
    build_mkv_tail_seekhead_pass(mkv, 0, seg_s, c1_off, c2_off, cues_off);
    let cues_off0 = cues_off;
    build_mkv_tail_seekhead_pass(mkv, (cues_off - seg_s) as! u32, seg_s, c1_off, c2_off, cues_off);
    assert(cues_off == cues_off0);
    assert(cues_off > 65536);

    var st = kometa_av::av_reset(sess, vid, work, mkv.len, true);
    assert(st == kometa_av::AvStatus.NeedRead);
    assert(sess.need_owner == kometa_av::AvNeedOwner.VideoMeta);
    let nd0 = kometa_av::av_need(sess);
    st = kometa_av::av_feed_read(sess, vid, work, 0, mkv[0..nd0.max_bytes]);
    assert(st == kometa_av::AvStatus.NeedRead);
    assert(sess.need_owner == kometa_av::AvNeedOwner.WebmCues);
    assert(sess.need.offset == cues_off);
    assert(sess.webm.info.cues_seek_off == cues_off);
    assert(!sess.webm_cues_loaded);
    assert(pump_mem_needs(sess, vid, work, mkv[..], st) == kometa_av::AvStatus.Ready);
    assert(sess.webm_cues_loaded);
    assert(sess.webm_cues.len == 2);
    assert(sess.webm_cues[0].pts_us == 0);
    assert(sess.webm_cues[0].cluster_off == c1_off);
    assert(sess.webm_cues[1].pts_us == 80_000);
    assert(sess.webm_cues[1].cluster_off == c2_off);
    assert(sess.video_io_start == c1_off);

    let k_cues, ok_cues = kometa_av::av_seek_video_keyframe(sess, vid, 95_000);
    assert(k_cues == 0 && ok_cues);
    assert(sess.video_io_start == c2_off);
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 80_000);
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 120_000);
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.Eos);

    assert(kometa_av::av_seek_us(sess, vid, work, 40_000) == kometa_av::AvStatus.Ok);
    assert(sess.video_io_start == c1_off);
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 40_000);
}

fn ebml_write_vp9_c1_c2_zlib(out: u8[>..]&) {
    var pkt:  u8[>..] = [];
    var zbuf: u8[>..] = [];
    var c1:   u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    load_vp9_pkt(0, pkt);
    zbuf.clear();
    push_zlib_stored(zbuf, pkt[..]);
    ebml_write_simple_block(c1, 1, 0, true, zbuf[..]);
    load_vp9_pkt(1, pkt);
    zbuf.clear();
    push_zlib_stored(zbuf, pkt[..]);
    ebml_write_simple_block(c1, 1, 40, false, zbuf[..]);
    ebml_write_elem(out, 0x1F43B675, c1[..]);

    var c2: u8[>..] = [];
    ebml_write_u8(c2, 0xE7, 80);
    load_vp9_pkt(2, pkt);
    zbuf.clear();
    push_zlib_stored(zbuf, pkt[..]);
    ebml_write_simple_block(c2, 1, 0, false, zbuf[..]);
    load_vp9_pkt(3, pkt);
    zbuf.clear();
    push_zlib_stored(zbuf, pkt[..]);
    ebml_write_simple_block(c2, 1, 40, false, zbuf[..]);
    ebml_write_elem(out, 0x1F43B675, c2[..]);
}

fn build_mkv_cenc_clip(out: u8[>..]&, comp_algo: i32) {
    var pkt0: u8[>..] = [];
    load_vp9_pkt(0, pkt0);
    ebml_write_ebml_hdr(out, "matroska");
    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);
    ebml_write_elem(out, 0x1549A966, info_body[..]);

    var tracks: u8[>..] = [];
    ebml_write_vp9_track(tracks, comp_algo, pkt0[0..4]);
    ebml_write_elem(out, 0x1654AE6B, tracks[..]);
    if comp_algo == 0 {
        ebml_write_vp9_c1_c2_zlib(out);
        return;
    }
    var c1: u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    ebml_write_simple_block(c1, 1, 0, true, pkt0[4..]);
    ebml_write_elem(out, 0x1F43B675, c1[..]);
    var c2: u8[>..] = [];
    ebml_write_u8(c2, 0xE7, 80);
    ebml_write_simple_block(c2, 1, 0, true, pkt0[4..]);
    ebml_write_elem(out, 0x1F43B675, c2[..]);
}

fn test_mkv_content_encodings_session() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var ref_webm: u8[>..] = [];
    build_vp9_webm_video_only(ref_webm);
    assert(kometa_av::av_open_memory(sess, vid, work, ref_webm[..]) == kometa_av::AvStatus.Ready);
    var ref_crc: u32[4] = [0; 4];
    for i in 4 {
        assert(step_video_mem(sess, vid, work.frame, ref_webm[..]) == kometa_av::AvStatus.VideoFrame);
        ref_crc[i] = frame_yuv_crc32(work.frame);
    }

    var mkv_strip: u8[>..] = [];
    build_mkv_cenc_clip(mkv_strip, 3);
    assert(kometa_av::av_open_memory(sess, vid, work, mkv_strip[..]) == kometa_av::AvStatus.Ready);
    assert(sess.webm.info.video.comp_algo == 3);
    assert(sess.webm.info.video.strip_len == 4);
    assert(kometa_tv::webm_needs_unpack(sess.webm.info));
    assert(step_video_mem(sess, vid, work.frame, mkv_strip[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 0);
    assert(frame_yuv_crc32(work.frame) == ref_crc[0]);
    assert(step_video_mem(sess, vid, work.frame, mkv_strip[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 80_000);
    assert(frame_yuv_crc32(work.frame) == ref_crc[0]);
    assert(step_video_mem(sess, vid, work.frame, mkv_strip[..]) == kometa_av::AvStatus.Eos);
    assert(kometa_av::av_seek_us(sess, vid, work, 0) == kometa_av::AvStatus.Ok);
    assert(sess.unpack_buf.len == 0);
    assert(step_video_mem(sess, vid, work.frame, mkv_strip[..]) == kometa_av::AvStatus.VideoFrame);
    assert(frame_yuv_crc32(work.frame) == ref_crc[0]);

    var mkv_zlib: u8[>..] = [];
    build_mkv_cenc_clip(mkv_zlib, 0);
    assert(kometa_av::av_open_memory(sess, vid, work, mkv_zlib[..]) == kometa_av::AvStatus.Ready);
    assert(sess.webm.info.video.comp_algo == 0);
    assert(kometa_tv::webm_needs_unpack(sess.webm.info));
    for i in 4 {
        assert(step_video_mem(sess, vid, work.frame, mkv_zlib[..]) == kometa_av::AvStatus.VideoFrame);
        assert(work.frame.pts_us == i * 40_000);
        assert(frame_yuv_crc32(work.frame) == ref_crc[i]);
    }
    assert(step_video_mem(sess, vid, work.frame, mkv_zlib[..]) == kometa_av::AvStatus.Eos);
    assert(kometa_av::av_seek_us(sess, vid, work, 0) == kometa_av::AvStatus.Ok);
    assert(sess.unpack_buf.len == 0);
    assert(step_video_mem(sess, vid, work.frame, mkv_zlib[..]) == kometa_av::AvStatus.VideoFrame);
    assert(frame_yuv_crc32(work.frame) == ref_crc[0]);
}

fn build_mkv_h264_pass(
    out:        u8[>..]&,
    dur_f32:    u32,
    max_cue_ms: u32,
    c1_rel_in:  u32,
    c1_rel_out: u32&,
) {
    ebml_write_ebml_hdr(out, "matroska");
    let seg_start = out.len;
    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);
    if dur_f32 != 0 { ebml_write_u32_be(info_body, 0x4489, dur_f32); }
    ebml_write_elem(out, 0x1549A966, info_body[..]);

    var vid_box: u8[>..] = [];
    ebml_write_u16_be(vid_box, 0xB0, 64);
    ebml_write_u16_be(vid_box, 0xBA, 48);
    var avcc: u8[>..] = [];
    build_avc1_avcc(avcc);
    var t1: u8[>..] = [];
    ebml_write_u8(t1, 0xD7, 1);
    ebml_write_u8(t1, 0x83, 1);
    ebml_write_elem(t1, 0x86, "V_MPEG4/ISO/AVC");
    ebml_write_elem(t1, 0x63A2, avcc[..]);
    ebml_write_elem(t1, 0xE0, vid_box[..]);
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);
    ebml_write_elem(out, 0x1654AE6B, tracks[..]);

    if max_cue_ms > 0 {
        var cues: u8[>..] = [];
        ebml_write_cue_point(cues, 80, 1, c1_rel_in);
        ebml_write_cue_point(cues, max_cue_ms, 1, c1_rel_in);
        ebml_write_elem(out, 0x1C53BB6B, cues[..]);
    }

    const H264_PTS: i16[6] = [80, 200, 120, 160, 290, 240];
    c1_rel_out = (out.len - seg_start) as! u32;
    var c1: u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    var pkt: u8[>..] = [];
    for i in 6 {
        load_h264_b_avcc_sample(i, pkt);
        ebml_write_simple_block(c1, 1, H264_PTS[i], i == 0, pkt[..]);
    }
    ebml_write_elem(out, 0x1F43B675, c1[..]);
}

fn build_mkv_h264_clip(out: u8[>..]&, dur_f32: u32, max_cue_ms: u32) {
    var r1: u32 = 0;
    build_mkv_h264_pass(out, dur_f32, max_cue_ms, 0, r1);
    if max_cue_ms > 0 {
        build_mkv_h264_pass(out, dur_f32, max_cue_ms, r1, r1);
    }
}

fn test_mkv_sync_skip_export_before_us() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var mkv: u8[>..] = [];
    build_mkv_h264_clip(mkv, 0, 0);
    assert(kometa_av::av_open_memory(sess, vid, work, mkv[..]) == kometa_av::AvStatus.Ready);
    var seq_crc: u32[6] = [0; 6];
    for i in 6 {
        assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.VideoFrame);
        seq_crc[i] = frame_yuv_crc32(work.frame);
    }
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.Eos);

    assert(kometa_av::av_seek_us(sess, vid, work, 200_000) == kometa_av::AvStatus.Ok);
    assert(sess.dec.skip_export_before_us == 200_000);
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 200_000);
    assert(frame_yuv_crc32(work.frame) == seq_crc[3]);
    assert(sess.dec.skip_export_before_us == -1);
    kometa_av::av_set_ckpt_skip_all(sess, true);
    assert(sess.dec.skip_export_before_us > 1_000_000_000_000);
    let _, sk_ok = kometa_av::av_seek_video_keyframe(sess, vid, 0, true);
    assert(sk_ok);
    assert(sess.dec.skip_export_before_us == -1);

    build_mkv_h264_clip(mkv, 0x43C80000, 0);
    assert(kometa_av::av_open_memory(sess, vid, work, mkv[..]) == kometa_av::AvStatus.Ready);
    assert(kometa_av::av_seek_us(sess, vid, work, 160_000) == kometa_av::AvStatus.Ok);
    assert(sess.dec.skip_export_before_us == 160_000);
    assert(kometa_av::av_seek_us(sess, vid, work, 350_000) == kometa_av::AvStatus.Ok);
    assert(sess.dec.skip_export_before_us == 200_000);
    assert(step_video_mem(sess, vid, work.frame, mkv[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 290_000);
    assert(frame_yuv_crc32(work.frame) == seq_crc[5]);

    build_mkv_h264_clip(mkv, 0x43160000, 0);
    assert(kometa_av::av_open_memory(sess, vid, work, mkv[..]) == kometa_av::AvStatus.Ready);
    assert(kometa_av::av_seek_us(sess, vid, work, 120_000) == kometa_av::AvStatus.Ok);
    assert(sess.dec.skip_export_before_us == -1);

    build_mkv_h264_clip(mkv, 0, 450);
    assert(kometa_av::av_open_memory(sess, vid, work, mkv[..]) == kometa_av::AvStatus.Ready);
    assert(sess.webm_cues_loaded);
    assert(kometa_av::av_seek_us(sess, vid, work, 350_000) == kometa_av::AvStatus.Ok);
    assert(sess.dec.skip_export_before_us == 250_000);

    build_vp9_webm_video_only(mkv);
    assert(kometa_av::av_open_memory(sess, vid, work, mkv[..]) == kometa_av::AvStatus.Ready);
    assert(kometa_av::av_seek_us(sess, vid, work, 80_000) == kometa_av::AvStatus.Ok);
    assert(sess.dec.skip_export_before_us == -1);
}

fn push_gif_1x1_frame(out: u8[>..]&, delay_cs: u8, px_idx: u8) {
    out.push(0x21);
    out.push(0xF9);
    out.push(4);
    out.push(0x04);
    out.push(delay_cs);
    out.push(0);
    out.push(0);
    out.push(0);
    out.push(0x2C);
    for _ in 4 { out.push(0); }
    out.push(1);
    out.push(0);
    out.push(1);
    out.push(0);
    out.push(0);
    out.push(2);
    out.push(2);
    let b0: u8 = 4 | ((px_idx & 3) << 3) | ((5 & 3) << 6);
    out.push(b0);
    out.push(1);
    out.push(0);
}

fn build_test_gif_anim(out: u8[>..]&) {
    out.clear();
    out.append("GIF89a");
    out.push(1);
    out.push(0);
    out.push(1);
    out.push(0);
    out.push(0x81);
    out.push(0);
    out.push(0);
    const PAL: u8[12] = [10, 20, 30, 200, 10, 20, 20, 210, 30, 30, 40, 220];
    out.append(PAL[..]);
    out.push(0x21);
    out.push(0xFF);
    out.push(11);
    out.append("NETSCAPE2.0");
    out.push(3);
    out.push(1);
    out.push(0);
    out.push(0);
    out.push(0);
    push_gif_1x1_frame(out, 5, 1);
    push_gif_1x1_frame(out, 7, 2);
    push_gif_1x1_frame(out, 8, 3);
    out.push(0x3B);
}

fn push_png_be32(out: u8[>..]&, v: u32) {
    out.push(((v >> 24) & 0xFF) as! u8);
    out.push(((v >> 16) & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push((v & 0xFF) as! u8);
}

fn push_png_chunk_be(out: u8[>..]&, tag: const u8[:], pay: const u8[:]) {
    push_png_be32(out, pay.len as! u32);
    let cs = out.len;
    out.append(tag);
    out.append(pay);
    var crc: u32 = 0xFFFFFFFF;
    let chunk_s = out[cs..out.len];
    for i in chunk_s.len {
        let b: u32 = chunk_s[i];
        crc ^= b;
        for _ in 8 {
            let m: u32 = if (crc & 1) != 0 { 0xEDB88320 } else { 0 };
            crc = (crc >> 1) ^ m;
        }
    }
    push_png_be32(out, ~crc);
}

fn append_zlib_rgb1_idat(out: u8[>..]&, is_fdat: bool, seq: u32, r: u8, g: u8, b: u8) {
    var pay: u8[>..] = [];
    if is_fdat { push_png_be32(pay, seq); }
    pay.push(0x78);
    pay.push(0x01);
    pay.push(0x01);
    pay.push(4);
    pay.push(0);
    pay.push(0xFB);
    pay.push(0xFF);
    var s1: u32 = 1;
    var s2: u32 = 0;
    const PX: u8[4] = [0, r, g, b];
    for i in 4 {
        let v: u32 = PX[i];
        pay.push(PX[i]);
        s1 = (s1 + v) % 65521;
        s2 = (s2 + s1) % 65521;
    }
    push_png_be32(pay, (s2 << 16) | s1);
    push_png_chunk_be(out, if is_fdat { "fdAT" } else { "IDAT" }, pay[..]);
}

fn build_test_png_solid(out: u8[>..]&, animated: bool) {
    out.clear();
    const PNG_SIG: u8[8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];
    out.append(PNG_SIG[..]);
    var ihdr: u8[13] = [0, 0, 0, 1, 0, 0, 0, 1, 8, 2, 0, 0, 0];
    push_png_chunk_be(out, "IHDR", ihdr[..]);
    if animated {
        const ACTL: u8[8] = [0, 0, 0, 2, 0, 0, 0, 0];
        push_png_chunk_be(out, "acTL", ACTL[..]);
        var fc0: u8[26] = [0; 26];
        fc0[7] = 1;
        fc0[11] = 1;
        fc0[21] = 4;
        fc0[23] = 100;
        push_png_chunk_be(out, "fcTL", fc0[..]);
    }
    append_zlib_rgb1_idat(out, false, 0, 0x11, 0x22, 0x33);
    if animated {
        var fc1: u8[26] = [0; 26];
        fc1[3] = 1;
        fc1[7] = 1;
        fc1[11] = 1;
        fc1[21] = 6;
        fc1[23] = 100;
        push_png_chunk_be(out, "fcTL", fc1[..]);
        append_zlib_rgb1_idat(out, true, 2, 0x44, 0x55, 0x66);
    }
    var empty: u8[0] = [];
    push_png_chunk_be(out, "IEND", empty[..]);
}

fn check_gif_session() {
    var vid = make_video_work();
    var work = make_work();
    var rgba: u8[>..] = [];
    var gif:  u8[>..] = [];
    build_test_gif_anim(gif);
    var sess = kometa_av::AvSession { .. };
    assert(kometa_av::av_open_memory(sess, vid, work, gif[..]) == kometa_av::AvStatus.Ready);
    let info = kometa_av::av_info(sess);
    assert(info.container == kometa_av::AvContainer.AnimImage);
    assert(info.video_codec == kometa_tv::VideoCodec.Gif);
    assert(info.width == 1 && info.height == 1);
    assert(info.duration_us == 200_000 && info.seekable && info.default_loop && !info.has_audio);

    assert(step_video_mem(sess, vid, work.frame, gif[..]) == kometa_av::AvStatus.VideoFrame);
    let n0, w0, h0, ok0 = kometa_av::convert_frame_to_rgba(work.frame, rgba);
    assert(ok0 && n0 == 4 && w0 == 1 && h0 == 1 && rgba[0] == 200 && rgba[1] == 10 && rgba[2] == 20);
    assert(step_video_mem(sess, vid, work.frame, gif[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 50_000 && work.frame.duration_us == 70_000);
    assert(step_video_mem(sess, vid, work.frame, gif[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 120_000 && work.frame.duration_us == 80_000);
    assert(step_video_mem(sess, vid, work.frame, gif[..]) == kometa_av::AvStatus.Eos);

    assert(kometa_av::av_seek_video_us(sess, vid, 60_000) == kometa_av::AvStatus.Ok);
    assert(step_video_mem(sess, vid, work.frame, gif[..]) == kometa_av::AvStatus.VideoFrame);
    let _, _, _, ok1 = kometa_av::convert_frame_to_rgba(work.frame, rgba);
    assert(ok1 && work.frame.pts_us == 50_000 && rgba[0] == 20 && rgba[1] == 210 && rgba[2] == 30);

    assert(kometa_av::av_seek_video_us(sess, vid, 500_000) == kometa_av::AvStatus.Ok);
    assert(step_video_mem(sess, vid, work.frame, gif[..]) == kometa_av::AvStatus.VideoFrame);
    let _, _, _, ok2 = kometa_av::convert_frame_to_rgba(work.frame, rgba);
    assert(ok2 && work.frame.pts_us == 120_000 && rgba[0] == 30 && rgba[1] == 40 && rgba[2] == 220);
    assert(step_video_mem(sess, vid, work.frame, gif[..]) == kometa_av::AvStatus.Eos);

    let _, k_ok = kometa_av::av_seek_video_keyframe(sess, vid, 0, true);
    assert(k_ok);
    assert(step_video_mem(sess, vid, work.frame, gif[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 0);
}

fn test_anim_image_sessions() {
    check_gif_session();
    var vid = make_video_work();
    var work = make_work();
    var rgba: u8[>..] = [];

    var png: u8[>..] = [];
    build_test_png_solid(png, false);
    var s_png = kometa_av::AvSession { .. };
    assert(kometa_av::av_open_video_memory(s_png, vid, png[..]) == kometa_av::AvStatus.Ready);
    let pi = kometa_av::av_info(s_png);
    assert(pi.container == kometa_av::AvContainer.AnimImage && pi.video_codec == kometa_tv::VideoCodec.Apng);
    assert(pi.duration_us == 0 && !pi.seekable && !pi.default_loop);
    assert(step_video_mem(s_png, vid, work.frame, png[..]) == kometa_av::AvStatus.VideoFrame);
    let _, _, _, okp = kometa_av::convert_frame_to_rgba(work.frame, rgba);
    assert(okp && rgba[0] == 0x11 && rgba[1] == 0x22 && rgba[2] == 0x33 && rgba[3] == 255);
    assert(step_video_mem(s_png, vid, work.frame, png[..]) == kometa_av::AvStatus.Eos);

    build_test_png_solid(png, true);
    var s_apng = kometa_av::AvSession { .. };
    assert(kometa_av::av_open_video_memory(s_apng, vid, png[..]) == kometa_av::AvStatus.Ready);
    let ai = kometa_av::av_info(s_apng);
    assert(ai.container == kometa_av::AvContainer.AnimImage && ai.video_codec == kometa_tv::VideoCodec.Apng);
    assert(ai.duration_us == 100_000 && ai.seekable && ai.default_loop);
    assert(step_video_mem(s_apng, vid, work.frame, png[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.duration_us == 40_000);
    assert(step_video_mem(s_apng, vid, work.frame, png[..]) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us == 40_000 && work.frame.duration_us == 60_000);
    assert(step_video_mem(s_apng, vid, work.frame, png[..]) == kometa_av::AvStatus.Eos);
}

fn step_audio_analyzer_file(
    sess:     kometa_av::AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    work:     kometa_av::AvWork&,
    path:     const u8[:],
    analyzer: kometa_av::AudioAnalyzer&,
    read_sum: i64&,
) -> i64, kometa_av::AvStatus {
    var nf:  i64                 = 0;
    var ast: kometa_av::AvStatus = kometa_av::AvStatus.Ok;
    while ast != kometa_av::AvStatus.AudioPcm && ast != kometa_av::AvStatus.Eos {
        nf, ast = kometa_av::av_step_audio_with_analyzer(sess, work, g_pcm[..], analyzer);
        if ast == kometa_av::AvStatus.NeedRead {
            let fed = pump_file_needs(sess, vid, work, path, ast, read_sum);
            assert(fed == kometa_av::AvStatus.Ok);
        }
    }
    return nf, ast;
}

fn test_session_telemetry_opt_in() {
    var vid = make_video_work();
    var work = make_work();
    var sess = kometa_av::AvSession { .. };
    var telem = kometa_video::FrameTelemetry { .. };
    var analyzer = kometa_av::AudioAnalyzer { .. };
    var webm: u8[>..] = [];
    build_vp9_webm_video_only(webm);

    // Default telemetry_enabled is false -> zero-overhead decode leaves telem & bitrate_hist empty.
    assert(kometa_av::av_open_memory(sess, vid, work, webm[..]) == kometa_av::AvStatus.Ready);
    assert(!kometa_av::av_telemetry_enabled(sess));
    assert(kometa_av::av_step_video_with_telemetry(sess, vid, work.frame, telem) == kometa_av::AvStatus.VideoFrame);
    assert(!telem.enabled && telem.cells.len == 0);
    assert(kometa_av::av_bitrate_history(sess).count == 0);

    // Opt-in telemetry captures block cells, QP, frame type, and bitrate history.
    kometa_av::av_set_telemetry_enabled(sess, true);
    assert(kometa_av::av_telemetry_enabled(sess));
    assert(kometa_av::av_step_video_with_telemetry(sess, vid, work.frame, telem) == kometa_av::AvStatus.VideoFrame);
    assert(telem.enabled && telem.grid_cols > 0 && telem.grid_rows > 0);
    let cols64:         i64 = telem.grid_cols;
    let expected_cells: i64 = cols64 * telem.grid_rows;
    assert(telem.cells.len == expected_cells);
    assert(telem.intra_blocks + telem.inter_blocks + telem.skip_blocks == telem.cells.len);
    let hist = kometa_av::av_bitrate_history(sess);
    assert(hist.count == 1 && kometa_video::bitrate_history_kbps(hist) > 0);

    // Audio analyzer stays idle when telemetry_enabled == false, and updates when enabled on real A/V clip.
    var path: u8[>..] = [];
    if find_fixture("sample_av.mp4", path) {
        var av_sess = kometa_av::AvSession { .. };
        var read_sum: i64 = 0;
        let info = open_real_clip(av_sess, path[..], vid, work, read_sum);
        kometa_av::audio_analyzer_init(analyzer, info.sample_rate, info.channels);
        assert(!kometa_av::av_telemetry_enabled(av_sess));
        let nf0, ast0 = step_audio_analyzer_file(av_sess, vid, work, path[..], analyzer, read_sum);
        assert(ast0 == kometa_av::AvStatus.AudioPcm && nf0 > 0);
        assert(analyzer.fft_filled == 0);

        kometa_av::av_set_telemetry_enabled(av_sess, true);
        let nf1, ast1 = step_audio_analyzer_file(av_sess, vid, work, path[..], analyzer, read_sum);
        assert(ast1 == kometa_av::AvStatus.AudioPcm && nf1 > 0);
        assert(analyzer.fft_filled > 0);
    }
}

fn test_alt_audio_track_real_fixtures() {
    var alt = kometa_av::AltAudioTrack { .. };
    var pcm: f32[>..] = [];
    pcm.resize(kometa_codec::AUDIO_DECODE_CHUNK_MIN_F32, 0.0);

    var path: u8[>..] = [];
    if find_fixture("sample_av.webm", path) {
        var raw: u8[>..] = [];
        assert(read_file(path[..], raw) && raw.len > 0);
        let winfo, wst = kometa_tv::webm_parse_header(raw[..]);
        assert(wst.ok() && winfo.audio_track_count >= 1);
        assert(kometa_av::alt_audio_open_webm(alt, g_audio_dec, raw[..], winfo.audio_tracks[0]));
        assert(alt.active && alt.sample_rate == 48000 && alt.channels == 2);
        let nf, ast = kometa_av::alt_audio_step(alt, g_audio_dec, raw[..], pcm[..]);
        assert(ast == kometa_av::AltAudioStatus.PcmFrame && nf > 0);
        assert(kometa_av::alt_audio_seek_us(alt, g_audio_dec, raw[..], 1_500_000));
        let nf2, ast2 = kometa_av::alt_audio_step(alt, g_audio_dec, raw[..], pcm[..]);
        assert(ast2 == kometa_av::AltAudioStatus.PcmFrame && nf2 > 0);
        kometa_av::alt_audio_close(alt);
        assert(!alt.active);
    }

    path.clear();
    if find_fixture("sample_av.mp4", path) {
        var raw: u8[>..] = [];
        assert(read_file(path[..], raw) && raw.len > 0);
        var auds: kometa_tv::Mp4AudioTrackInfo[>..] = [];
        assert(kometa_tv::mp4_scan_audio_tracks(raw[..], auds) && auds.len >= 1);
        assert(kometa_av::alt_audio_open_mp4(alt, g_audio_dec, raw[..], auds[0]));
        assert(alt.active && alt.sample_rate == 48000 && alt.channels == 2);
        let nf, ast = kometa_av::alt_audio_step(alt, g_audio_dec, raw[..], pcm[..]);
        assert(ast == kometa_av::AltAudioStatus.PcmFrame && nf > 0);
        assert(kometa_av::alt_audio_seek_us(alt, g_audio_dec, raw[..], 1_000_000));
        let nf2, ast2 = kometa_av::alt_audio_step(alt, g_audio_dec, raw[..], pcm[..]);
        assert(ast2 == kometa_av::AltAudioStatus.PcmFrame && nf2 > 0);
        kometa_av::alt_audio_close(alt);
        assert(!alt.active);
    }
}

fn test_av_engine_ergonomics() {
    var sess = kometa_av::AvSession { .. };
    var vid = kometa_tv::default_codec_work();
    var work = kometa_av::default_av_work();
    var mp4: u8[>..] = [];
    build_h264_b_mp4(mp4);
    assert(kometa_av::open_video_bytes(sess, vid, mp4[..]) == kometa_av::AvStatus.Ready);
    let info = kometa_av::av_info(sess);
    assert(info.has_video && info.width == 64 && info.height == 48);
    var rgba: u8[>..] = [];
    assert(kometa_av::decode_next_rgba(sess, vid, work.frame, mp4[..], rgba) == kometa_av::AvStatus.VideoFrame);
    assert(rgba.len == 64 * 48 * 4 && rgba[3] == 255);
    assert(kometa_av::av_seek_ms(sess, vid, work, mp4[..], 200) == kometa_av::AvStatus.Ok);
    assert(kometa_av::decode_next_rgba(sess, vid, work.frame, mp4[..], rgba) == kometa_av::AvStatus.VideoFrame);
    assert(work.frame.pts_us >= 200_000);

    var path: u8[>..] = [];
    if find_fixture("sample_av.mp4", path) {
        var raw: u8[>..] = [];
        assert(kometa_av::open_av_file(sess, vid, work, path[..], raw) == kometa_av::AvStatus.Ready);
        let finfo = kometa_av::av_info(sess);
        assert(finfo.has_video && finfo.has_audio);
        assert(kometa_av::decode_next_rgba(sess, vid, work.frame, raw[..], rgba) == kometa_av::AvStatus.VideoFrame);
        assert(rgba.len == finfo.width * finfo.height * 4 && rgba[3] == 255);
    }
}

fn run_all_tests() {
    test_av_open_memory_errors();
    test_synthetic_ivf_and_video_only();
    test_synthetic_webm_and_mp4_moov_end();
    test_synthetic_annexb();
    test_video_error_isolation_frame0();
    test_video_error_isolation_seek();
    test_h264_nonref_avcc_helper();
    test_h264_reordered_scrub_and_seek();
    test_video_only_session_helpers();
    test_mp4_large_binary_seek();
    test_mkv_unsupported_audio_fallback();
    test_mkv_tail_seekhead_cues_seek();
    test_mkv_content_encodings_session();
    test_mkv_sync_skip_export_before_us();
    test_anim_image_sessions();
    test_session_telemetry_opt_in();
    test_alt_audio_track_real_fixtures();
    test_av_engine_ergonomics();
    var real_cnt: i64 = 0;
    if test_real_mp4_clip("sample_av.mp4", false) { real_cnt += 1; }
    if test_real_mp4_clip("sample_moov_end.mp4", true) { real_cnt += 1; }
    if test_real_webm_clip() { real_cnt += 1; }
    if test_real_mp4_scrub_and_seek() { real_cnt += 1; }
    print("real fixtures tested: ", real_cnt, "\n");
    print("av session tests ok\n");
}

fn main() {
    run_all_tests();
}
