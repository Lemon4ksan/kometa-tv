// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av ckpt tests ok

import std;
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.1.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import av from "../av";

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

fn push_be32(out: u8[>..]&, v: u32) {
    out.push(((v >> 24) & 0xFF) as! u8); out.push(((v >> 16) & 0xFF) as! u8); out.push(((v >> 8) & 0xFF) as! u8); out.push((v & 0xFF) as! u8);
}

fn push_box(out: u8[>..]&, tag: const u8[:], body: const u8[:]) {
    guard tag.len >= 4 else { return; }
    push_be32(out, (8 + body.len) as! u32); out.append(tag[0..4]); out.append(body);
}

fn push_u32_box(out: u8[>..]&, tag: const u8[:], vals: const u32[:]) {
    var b: u8[>..] = []; for &v in vals { push_be32(b, v); } push_box(out, tag, b[..]);
}

fn hex_nib(c: u8) -> u8 {
    if c >= '0' && c <= '9' { return c - '0'; }
    if c >= 'a' && c <= 'f' { return c - 'a' + 10; }
    return if c >= 'A' && c <= 'F' { c - 'A' + 10 } else { 0 };
}

fn hex_append(out: u8[>..]&, hex: const u8[:]) {
    for i in hex.len / 2 { let hi = i * 2; if hi >= 0 && hi + 1 < hex.len { out.push((hex_nib(hex[hi]) << 4) | hex_nib(hex[hi + 1])); } }
}

fn load_h264_b_sample(idx: i64, pkt: u8[>..]&) {
    pkt.clear(); var nal: u8[>..] = [];
    if idx == 0 {
        hex_append(nal, "658884009f660a3143dc8d780bf72cc2581b4b922ca200c1d6e52c9e0670e296f5ee122d04a20eda022e52324aed759a433ca4f1d5801fe51607459e8ce002ebdaf0afa329ed8d5c6bbed075b5ac39608de2386da7df7fbc31448d2052628db8c583e56ec44c1749e51ad3b1d009377ffb70626c301e5cf83369445ab59adfa5908bd6f8fc51127c8e47829ca1f8f1306567f5c428b7df3488821895802653e919235d9c650162edc2d6105e6c778ba0ca907a449da6dc64d4e06e92b0e961cb895db544feba8326313e79e40dd39d3fee26047d1bb229656fa177587f1a13eeea6eab1c90307eac598c87922c1358c3519f2335385c25ef21808df2b459583fa9ef2a15d5c596e812bba1ce88ef464946c230cca6d47de5b1aea33f7c65011733771098bacf807dc2ea6e4fd8061ecfb2756dc59f4a1ff12ecb29d7bf4fe7f4ed3665800d9e612a3917c0bb0397dfc08e90d30b5debc3e75bf8860c44a60627a0546381d20dd70b34dfd6f9d6e2ed8c861cf3ba6b8d97be1c713c4119188edf725ffe74799686d7b53d8c5f7f55de69a0b2855b8e730342e5312de3e8d13fc0640310110a30619403b546e1369b59eee42c7584c8f6d489007d310fcd9b54d5826416d3c51faf14b6b3a1f54de9245c61c99aeaf63befeeec9d96d3dc1b5d2fede6d7c97f44e74ddd292334b85806689644fc8b8cabb7d9831568c58b933df95189723a7a0c4522c6f4f6d83209108a165d146ca9c012316ed471eb3ea3c7175b1c43e9f8f547bee6e4bd0ca390b5eca1b96ba870e669870f1530000703f0154755198151c7b65b046d2910e6b4c66fbf91179306b37ef7733015cbe4b4518689e676ec212cf26563c73d9a2aa5ac1d3b276fa32f0c6a14e521ebd6cc6feeeee2246abbd1fc1ca2dae060310928081f12b18ec3f8e3b590bcdb5ef816c611dbe96ca993c844c011dfbe2860b38c4bb088d1b3870a6b5ca87fcaf25e921705ec5285138edd945c1f8d283a115f852a1cfd99b22f0775b6f08a8e8e61f9c4aa17f7a3a70db884423825c8756e48e97565271cc20951");
    }
    if idx == 1 { hex_append(nal, "419a236c447f05f4"); } if idx == 2 { hex_append(nal, "419e417888ff5941"); }
    if idx == 3 { hex_append(nal, "019e626a467f6240"); } if idx == 5 { hex_append(nal, "019e846a467fbbecab0f3458c84be1c50e3aec66e6a745"); }
    if idx == 4 { hex_append(nal, "419a6549a84168994c14f19fc505a9793c4bad10b0bd961fdc0af95fac22a0ebc8c74417ab7395fe4e8d9562731508746cd2dafacf82e74a3a243890c4a274f16dd841"); }
    push_be32(pkt, nal.len as! u32); pkt.append(nal[..]);
}

fn build_h264_b_mp4_12(out: u8[>..]&) {
    out.clear();
    const FTYP: u32[2] = [0x69736F6D, 0]; push_u32_box(out, "ftyp", FTYP[..]);
    var mdat: u8[>..] = []; var pkt: u8[>..] = []; var szs: u32[12] = [0; 12];
    let mdat_off = (out.len + 8) as! u32;
    for g in 2 { for j in 6 { load_h264_b_sample(j, pkt); let ix = g * 6 + j; if ix >= 0 && ix < 12 { szs[ix] = pkt.len as! u32; } mdat.append(pkt[..]); } }
    push_box(out, "mdat", mdat[..]);

    var stbl: u8[>..] = []; var ent: u8[>..] = []; var avcc: u8[>..] = [];
    hex_append(ent, "00000000000000010000000000000000000000000000000000400030004800000048000000000000000100000000000000000000000000000000000000000000000000000000000000000018ffff");
    hex_append(avcc, "0164000affe100186764000aacd9447b011000000300100000030320f122596001000668ebe3cb22c0");
    push_box(ent, "avcC", avcc[..]); var avc1: u8[>..] = []; push_box(avc1, "avc1", ent[..]);
    var stsd: u8[>..] = []; push_be32(stsd, 0); push_be32(stsd, 1); stsd.append(avc1[..]); push_box(stbl, "stsd", stsd[..]);
    const STTS: u32[4] = [0, 1, 12, 40]; const STSC: u32[5] = [0, 1, 1, 12, 1]; const STSS: u32[4] = [0, 2, 1, 7];
    push_u32_box(stbl, "stts", STTS[..]); push_u32_box(stbl, "stsc", STSC[..]); push_u32_box(stbl, "stss", STSS[..]);
    const CTTS_OFF: u32[6] = [80, 160, 40, 40, 130, 40]; var ctts: u32[26] = [0; 26]; ctts[1] = 12;
    for g in 2 { for j in 6 { let k = 2 + (g * 6 + j) * 2; if k >= 2 && k + 1 < 26 { ctts[k] = 1; ctts[k + 1] = CTTS_OFF[j]; } } }
    push_u32_box(stbl, "ctts", ctts[..]);
    var stsz: u32[15] = [0; 15]; stsz[2] = 12; for i in 12 { stsz[3 + i] = szs[i]; } push_u32_box(stbl, "stsz", stsz[..]);
    let stco: u32[3] = [0, 1, mdat_off]; push_u32_box(stbl, "stco", stco[..]);

    var minf: u8[>..] = []; push_box(minf, "stbl", stbl[..]);
    var mdia: u8[>..] = []; const MDHD: u32[5] = [0, 0, 0, 1000, 570]; const HDLR: u32[3] = [0, 0, 0x76696465];
    push_u32_box(mdia, "mdhd", MDHD[..]); push_u32_box(mdia, "hdlr", HDLR[..]); push_box(mdia, "minf", minf[..]);
    var trak: u8[>..] = []; const TKHD: u32[4] = [0, 0, 0, 1]; push_u32_box(trak, "tkhd", TKHD[..]); push_box(trak, "mdia", mdia[..]);
    var moov: u8[>..] = []; push_box(moov, "trak", trak[..]); push_box(out, "moov", moov[..]);
}

fn copy_plane(dst: u8[>..]&, src: const u8[:], stride: i64, w: i64, h: i64) {
    guard stride >= w && w > 0 && h > 0 else { return; }
    for r in h { let off = r * stride; if off >= 0 && off <= src.len { let row = src[off..]; if w <= row.len { dst.append(row[0..w]); } } }
}

fn pack_yuv(f: const kometa_video::VideoFrame&, out: u8[>..]&) {
    copy_plane(out, f.y_data[..], f.y_stride, f.width, f.height);
    copy_plane(out, f.u_data[..], f.uv_stride, f.chroma_width, f.chroma_height); copy_plane(out, f.v_data[..], f.uv_stride, f.chroma_width, f.chroma_height);
}

fn yuv_crc(b: const u8[:]) -> u32 {
    var c: u32 = 0xFFFFFFFF;
    for &x in b { let xb: u32 = x; c ^= xb; for _ in 8 { let m: u32 = if (c & 1) != 0 { 0xEDB88320 } else { 0 }; c = (c >> 1) ^ m; } }
    return ~c;
}

fn assert_frame_eq(f: const kometa_video::VideoFrame&, exp: const u8[:], idx: i64, exp_pts: i64, exp_crc: u32) {
    var cur: u8[>..] = []; pack_yuv(f, cur); let span = kometa_tv::slice_range(exp, idx * 4608, 4608);
    assert(f.width == 64); assert(f.height == 48); assert(f.pts_us == exp_pts);
    guard cur.len == 4608 && span.len == 4608 else { assert(false); return; }
    assert(yuv_crc(cur[..]) == exp_crc); for i in 4608 { assert(cur[i] == span[i]); }
}

fn pump_mem(s: kometa_av::AvSession&, vid: kometa_tv::VideoCodecWork&, raw: const u8[:], st0: kometa_av::AvStatus) -> kometa_av::AvStatus {
    var st = st0;
    while st == kometa_av::AvStatus.NeedRead {
        let off, take, ok = kometa_av::av_memory_next_slice(s, raw); let chunk = kometa_tv::slice_range(raw, off, take);
        assert(ok); assert(chunk.len == take); st = kometa_av::av_feed_video_read(s, vid, off, chunk);
    }
    return st;
}

fn step_mem(s: kometa_av::AvSession&, vid: kometa_tv::VideoCodecWork&, frm: kometa_video::VideoFrame&, raw: const u8[:]) -> kometa_av::AvStatus {
    loop {
        let st = kometa_av::av_step_video(s, vid, frm);
        if st == kometa_av::AvStatus.NeedRead { assert(pump_mem(s, vid, raw, st) == kometa_av::AvStatus.Ok); continue; }
        return st;
    }
}

fn advance_coded_max(samples: const kometa_tv::VideoPacket[:], prev: i64&, pos: i64, max_c: i64&) {
    let hi = if pos < samples.len { pos } else { samples.len };
    if prev >= 0 && prev < hi { for p in prev..hi { if samples[p].pts_us > max_c { max_c = samples[p].pts_us; } } }
    prev = hi;
}

fn capture_gop_ckpt(
    s:   kometa_av::AvSession&, vid: kometa_tv::VideoCodecWork&, frm: kometa_video::VideoFrame&,
    raw: const u8[:], kidx: i64, gop_end: i64, store: kometa_av::SeekCkptStore&,
) {
    kometa_av::av_seek_mp4_to_kidx(s, vid, kidx, kometa_av::AV_CLOCK_MAX_I64); kometa_av::av_set_ckpt_skip_all(s, true);
    var prev = kidx; var max_c: i64 = -1; var captured = false;
    while s.mp4.pos < gop_end - 1 {
        let vst = kometa_av::av_step_video_slice(s, vid, frm, 1, false);
        if vst == kometa_av::AvStatus.NeedRead { assert(pump_mem(s, vid, raw, vst) == kometa_av::AvStatus.Ok); continue; }
        assert(vst == kometa_av::AvStatus.Ok); advance_coded_max(s.mp4.samples[..], prev, s.mp4.pos, max_c);
        if s.mp4.pos >= kidx + 4 && !s.video_draining && !vid.h264.in_frame {
            let min_f = kometa_av::mp4_suffix_min_pts(s.mp4.samples[..], s.mp4.pos, gop_end);
            if max_c < min_f {
                let ck, ok = kometa_av::ckpt_capture_h264(s, vid, kidx, max_c, min_f);
                assert(ok && ck.valid); assert(ck.kidx == kidx && ck.mp4_pos == kidx + 4); assert(ck.active_yuv_slots > 0 && ck.active_ref_slots > 0);
                kometa_av::ckpt_store_put(store, ck); captured = true; break;
            }
        }
    }
    assert(captured);
}

fn put_ck(st: kometa_av::SeekCkptStore&, k: i64, pos: i64, mc: i64, mf: i64, sz: i64) {
    var ck = kometa_av::SeekCkpt { .. };
    ck.valid = true; ck.kidx = k; ck.mp4_pos = pos; ck.max_coded_pts_us = mc; ck.min_future_pts_us = mf; ck.byte_size = sz;
    kometa_av::ckpt_store_put(st, ck);
}

fn assert_best_pos(st: kometa_av::SeekCkptStore&, k: i64, tgt: i64, exp_pos: i64, exp_mc: i64) {
    let ck, ok = kometa_av::ckpt_store_get(st, kometa_av::ckpt_store_find_best(st, k, tgt));
    assert(ok); assert(ck.mp4_pos == exp_pos); assert(ck.max_coded_pts_us == exp_mc);
}

fn test_store_lru() {
    var st = kometa_av::SeekCkptStore { .. }; var empty_ck = kometa_av::SeekCkpt { .. }; kometa_av::ckpt_store_put(st, empty_ck);
    put_ck(st, -1, 5, 100, 200, 1000); put_ck(st, 0, 5, 100, 200, 0); put_ck(st, 0, 5, 100, 200, 134_217_729);
    assert(st.slots.len == 0); assert(st.total_bytes == 0);
    for i in 24 { put_ck(st, 0, 10 + i, (i + 1) * 1000, (i + 2) * 1000, 1000); }
    assert(st.slots.len == 24); assert(st.total_bytes == 24_000); assert(kometa_av::ckpt_store_find_best(st, 0, 1500) == 0);
    put_ck(st, 0, 99, 99_000, 100_000, 1000); assert(st.slots.len == 24); assert(st.total_bytes == 24_000); assert_best_pos(st, 0, 2500, 10, 1000);
    put_ck(st, 0, 99, 98_000, 105_000, 2000); assert(st.slots.len == 24); assert(st.total_bytes == 25_000); assert_best_pos(st, 0, 100_000, 99, 98_000);
}

fn test_ckpt_store_lru_and_budget() {
    assert(kometa_av::CKPT_STORE_MAX_SLOTS == 24); assert(kometa_av::CKPT_STORE_BYTE_BUDGET == 134_217_728); test_store_lru();
    var st2 = kometa_av::SeekCkptStore { .. };
    put_ck(st2, 0, 10, 1000, 2000, 67_000_000); put_ck(st2, 0, 20, 3000, 4000, 67_000_000); put_ck(st2, 0, 30, 5000, 6000, 1_000_000);
    assert(st2.slots.len == 2); assert(st2.total_bytes == 68_000_000); assert(kometa_av::ckpt_store_find_best(st2, 0, 2000) < 0);
    put_ck(st2, 0, 40, 7000, 8000, 134_217_728); assert(st2.slots.len == 1); assert(st2.total_bytes == 134_217_728);
    var st3 = kometa_av::SeekCkptStore { .. };
    put_ck(st3, 5, 10, 10_000, 20_000, 512); put_ck(st3, 5, 20, 15_000, 20_000, 512);
    put_ck(st3, 5, 30, 18_000, 17_999, 512); put_ck(st3, 5, 40, 20_000, 25_000, 512); put_ck(st3, 9, 50, 5000, 6000, 512);
    assert(kometa_av::ckpt_store_find_best(st3, 5, 10_000) < 0); assert(kometa_av::ckpt_store_find_best(st3, -1, 25_000) < 0);
    assert_best_pos(st3, 5, 20_000, 20, 15_000); assert_best_pos(st3, 5, 25_000, 40, 20_000);
}

fn verify_ckpt_seek_range(
    store:   kometa_av::SeekCkptStore&, s: kometa_av::AvSession&, vid: kometa_tv::VideoCodecWork&,
    frm:     kometa_video::VideoFrame&, raw: const u8[:], kidx: i64, from_i: i64, to_i: i64,
    ref_yuv: const u8[:], ref_pts: const i64[12]&, ref_crc: const u32[12]&,
) {
    guard from_i >= 0 && from_i < 12 && to_i >= from_i && to_i <= 12 else { assert(false); return; }
    assert(kometa_av::av_store_seek_mp4_with_ckpt(store, s, vid, kidx, ref_pts[from_i]));
    assert(s.mp4.pos == kidx + 4); assert(s.cur_gop_kidx == kidx);
    for i in from_i..to_i { assert(step_mem(s, vid, frm, raw) == kometa_av::AvStatus.VideoFrame); assert_frame_eq(frm, ref_yuv, i, ref_pts[i], ref_crc[i]); }
    assert(step_mem(s, vid, frm, raw) == kometa_av::AvStatus.Eos);
}

fn test_ckpt_parity_and_skip_export() {
    var vid = kometa_tv::VideoCodecWork {
        vp8:      g_vp8, vp9_work: g_vp9_work, h264: g_h264, h264_dpb: g_dpb, h264_ctx: g_ctx,
        av1_work: g_av1_work, av1_rf: g_av1_rf, av1_wm: g_av1_wm, av1_lr: g_av1_lr, anim_canvas: g_anim_canvas,
    };
    var frm = kometa_video::VideoFrame { .. }; var s = kometa_av::AvSession { .. };
    var mp4: u8[>..] = []; build_h264_b_mp4_12(mp4);
    assert(kometa_av::av_open_video_memory(s, vid, mp4[..]) == kometa_av::AvStatus.Ready);
    var ref_pts: i64[12] = [0; 12]; var ref_crc: u32[12] = [0; 12]; var ref_yuv: u8[>..] = [];
    for i in 12 {
        assert(step_mem(s, vid, frm, mp4[..]) == kometa_av::AvStatus.VideoFrame);
        ref_pts[i] = frm.pts_us; let off = ref_yuv.len; pack_yuv(frm, ref_yuv); assert(ref_yuv.len - off == 4608);
        ref_crc[i] = yuv_crc(kometa_tv::slice_range(ref_yuv[..], off, 4608)); if i > 0 { assert(ref_pts[i] > ref_pts[i - 1]); }
    }
    assert(step_mem(s, vid, frm, mp4[..]) == kometa_av::AvStatus.Eos);
    var store = kometa_av::SeekCkptStore { .. };
    capture_gop_ckpt(s, vid, frm, mp4[..], 0, 6, store); capture_gop_ckpt(s, vid, frm, mp4[..], 6, 12, store); assert(store.slots.len == 2);
    verify_ckpt_seek_range(store, s, vid, frm, mp4[..], 0, 4, 12, ref_yuv[..], ref_pts, ref_crc);
    verify_ckpt_seek_range(store, s, vid, frm, mp4[..], 6, 10, 12, ref_yuv[..], ref_pts, ref_crc);

    assert(kometa_av::av_open_video_memory(s, vid, mp4[..]) == kometa_av::AvStatus.Ready);
    for _ in 2 { assert(step_mem(s, vid, frm, mp4[..]) == kometa_av::AvStatus.VideoFrame); }
    assert(s.mp4.pos == 4); assert(!kometa_av::av_store_seek_mp4_with_ckpt(store, s, vid, 0, ref_pts[4])); assert(s.mp4.pos == 4);
    assert(kometa_av::av_seek_video_us(s, vid, ref_pts[4]) == kometa_av::AvStatus.Ok); assert(s.mp4.pos == 4);
    assert(step_mem(s, vid, frm, mp4[..]) == kometa_av::AvStatus.VideoFrame); assert_frame_eq(frm, ref_yuv[..], 4, ref_pts[4], ref_crc[4]);

    assert(kometa_av::av_store_seek_mp4_with_ckpt(store, s, vid, 0, ref_pts[5])); assert(s.dec.skip_export_before_us == ref_pts[5]);
    assert(step_mem(s, vid, frm, mp4[..]) == kometa_av::AvStatus.VideoFrame);
    var zc_yuv: u8[>..] = []; pack_yuv(frm, zc_yuv); assert_frame_eq(frm, ref_yuv[..], 5, ref_pts[5], ref_crc[5]);
    assert(kometa_av::av_seek_video_us(s, vid, ref_pts[5]) == kometa_av::AvStatus.Ok); s.dec.skip_export_before_us = -1;
    assert(step_mem(s, vid, frm, mp4[..]) == kometa_av::AvStatus.VideoFrame); assert_frame_eq(frm, zc_yuv[..], 0, ref_pts[5], ref_crc[5]);
}

fn main() {
    test_ckpt_store_lru_and_budget();
    test_ckpt_parity_and_skip_export();
    print("av ckpt tests ok\n");
}
