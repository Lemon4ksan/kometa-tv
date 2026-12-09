// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av session tests ok

import std;
import os;
import av from "../av";
import kometa_tv from "..";
import kometa from "../vendor/kometa-fm";
import etch from "../vendor/goose-etch";

var g_pcm:       f32[34560]                   = [0.0; 34560];
var g_vp8:       kometa_video::Vp8Decoder     = kometa_video::Vp8Decoder { .. };
var g_vp9_work:  kometa_video::Vp9TileWork    = kometa_video::Vp9TileWork { .. };
var g_h264:      kometa_video::H264Decoder    = kometa_video::H264Decoder { .. };
var g_dpb:       kometa_video::H264Dpb        = kometa_video::H264Dpb {};
var g_ctx:       kometa_video::H264FrameCtx   = kometa_video::H264FrameCtx {};
var g_av1_work:  kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_av1_rf:    kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_av1_wm:    kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_av1_lr:    kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_frm:       kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };
var g_audio_ds:  kometa::DeckSource           = kometa::DeckSource { .. };
var g_audio_dec: kometa_codec::AudioDecoder   = kometa_codec::AudioDecoder { .. };

fn make_video_work() -> kometa_tv::VideoCodecWork {
    return kometa_tv::VideoCodecWork {
        vp8:      g_vp8,
        vp9_work: g_vp9_work,
        h264:     g_h264,
        h264_dpb: g_dpb,
        h264_ctx: g_ctx,
        av1_work: g_av1_work,
        av1_rf:   g_av1_rf,
        av1_wm:   g_av1_wm,
        av1_lr:   g_av1_lr,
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

fn run_all_tests() {
    test_av_open_memory_errors();
    test_synthetic_ivf_and_video_only();
    test_synthetic_webm_and_mp4_moov_end();
    test_synthetic_annexb();
    test_video_error_isolation_frame0();
    test_video_error_isolation_seek();
    var real_cnt: i64 = 0;
    if test_real_mp4_clip("sample_av.mp4", false) { real_cnt += 1; }
    if test_real_mp4_clip("sample_moov_end.mp4", true) { real_cnt += 1; }
    if test_real_webm_clip() { real_cnt += 1; }
    print("real fixtures tested: ", real_cnt, "\n");
    print("av session tests ok\n");
}

fn main() {
    run_all_tests();
}
