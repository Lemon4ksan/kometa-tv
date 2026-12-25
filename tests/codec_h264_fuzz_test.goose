// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 fuzz tests ok

import std;
import av from "../av";
import kometa_tv from "..";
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
var g_audio_ds:    kometa::DeckSource           = kometa::DeckSource { .. };
var g_audio_dec:   kometa_codec::AudioDecoder   = kometa_codec::AudioDecoder { .. };

struct Prng { state: u32 }

fn rng_u32(r: Prng&) -> u32 {
    var x = r.state; x ^= x << 13; x ^= x >> 17; x ^= x << 5; r.state = x; return x;
}

fn rng_range(r: Prng&, lim: i64) -> i64 {
    guard lim > 0 else { return 0; }
    let v: i64 = rng_u32(r);
    let m = v % lim;
    return if m >= 0 && m < lim { m } else { 0 };
}

fn hex_nibble(ch: u8) -> u8 {
    if ch >= '0' && ch <= '9' { return ch - '0'; }
    if ch >= 'a' && ch <= 'f' { return ch - 'a' + 10; }
    return if ch >= 'A' && ch <= 'F' { ch - 'A' + 10 } else { 0 };
}

fn hex_append(out: u8[>..]&, hex: const u8[:]) {
    for i in hex.len / 2 { if i * 2 + 1 < hex.len { out.push((hex_nibble(hex[i * 2]) << 4) | hex_nibble(hex[i * 2 + 1])); } }
}

fn push_be32(out: u8[>..]&, v: u32) { for i in 4 { out.push(((v >> ((3 - i) * 8)) & 0xFF) as! u8); } }

fn wrap_box(tag: const u8[:], body: u8[>..]&) {
    var tmp: u8[>..] = []; push_be32(tmp, (body.len + 8) as! u32); tmp.append(tag); tmp.append(body[..]);
    body.clear(); body.append(tmp[..]);
}

fn load_baseline_parts(sps: u8[>..]&, pps: u8[>..]&, idr: u8[>..]&) {
    sps.clear(); pps.clear(); idr.clear();
    hex_append(sps, "6742c00ad9097e5c0440000003004000000c83c48992");
    hex_append(pps, "68cb83cb20");
    hex_append(idr, "658884087c4222a00c0843f01d48007d9996640005accd228d07c9dfe0e843322a1119771565b9f05b23725387d9dfec0ea748e9a2bfe85ab8d0a91fcebad58b2f3ed5e8947b727a7a87a4a983f3fbe48b4ed85bb6f81000100c716140cc0800556491a088791e7835c2a38fc3cffe70a791434540bd6e8192dbd46194ffe0879782d0dfffb8e0acc7654697588c20d7614e3c000401f01644a955dcb48cb37c7ffe17f99915088cb004117229c3eddfe9d4c245515aeec332b468d6af50dd1283a5bfdb3a4b4c7907506b94ddea56e1e4546fad3b4e4c9a0ea91a742a48f36030001a40008060678d01bd104ffdec55c24b984b4d4814957f7d674dbd072b7ffb92eec8ed9cdfcb2ce029c651e1bc71ffce24bd24c9cffefc8007c21f868e4e5abff3c3c44001440202c98bb9c9517724800380971e0580e007012e1c0b1f8fff0d4f0002befecf1e071080060c4417b439742599dc2d0130567707404c40");
}

fn load_seed_h264_pkt(kind: i64, pkt: u8[>..]&) {
    pkt.clear();
    if kind == 0 {
        hex_append(pkt, "000000016742c00ad9097e5c0440000003004000000c83c489920000000168cb83cb2000000001658884087c4222a00c0843f01d48007d9996640005accd228d07c9dfe0e843322a1119771565b9f05b23725387d9dfec0ea748e9a2bfe85ab8d0a91fcebad58b2f3ed5e8947b727a7a87a4a983f3fbe48b4ed85bb6f81000100c716140cc0800556491a088791e7835c2a38fc3cffe70a791434540bd6e8192dbd46194ffe0879782d0dfffb8e0acc7654697588c20d7614e3c000401f01644a955dcb48cb37c7ffe17f99915088cb004117229c3eddfe9d4c245515aeec332b468d6af50dd1283a5bfdb3a4b4c7907506b94ddea56e1e4546fad3b4e4c9a0ea91a742a48f36030001a40008060678d01bd104ffdec55c24b984b4d4814957f7d674dbd072b7ffb92eec8ed9cdfcb2ce029c651e1bc71ffce24bd24c9cffefc8007c21f868e4e5abff3c3c44001440202c98bb9c9517724800380971e0580e007012e1c0b1f8fff0d4f0002befecf1e071080060c4417b439742599dc2d0130567707404c40");
        return;
    }
    if kind == 1 {
        hex_append(pkt, "00000001674d400aeca4bf2e0220000003002000000641e244b2c00000000168ebe1b2c8000000016588840035ff0ba94d1ca73840f7d5e4ec673dcf07176c7e8c62900341526521da9f7813a5bff1e5a50a9237a958f9cb5e15aec221119247fb33e961d555290e676c41add684faff4292b161b87201fc518ed85c5671783b8dd934b77540e3cf27ddf5e9374b4bfe044b7c64eb0e0163784263fe0b9c686b844690e6b55fb6b0e7d1493428624e9ce93e61991ee24baba9a958105fb374875ed431f03f0afeaf7d776703f67d800a662d5daebd115899a27b5a785ff72b3d4df0c61bf500928793063c5d4c4dc941f0e4b8d618039371590e2902d701868050484230b450004d4a833348989c73547ed695e5fd37035c76ce0e938287ec66275469cd653fa6e1bb8ced50b1b27bf04daae9510dd4c476366df3348d3a9ef7b2ee08ed6ab5545e6160f54d30ce5a4a7e8eb55a3373a29ec99b8e1869880858341c6de5a562432b7fbc7bfa0fd3dce150aa3ed64694554e4a60981503883a83fec49b3184b7b8a7a90c698374d9e944b7b04256b6b537d07ae1a082f9ae7d7de440d3a7d15e9851bc569015eb7d8e5b88bee6f9cfc7a4a4def485fe19c908f6b68b170207287de8e316901c58c66082029c3abe3af677951d3e7a37dbba8e75fb87c90ccae8509a6ba68ccb5881");
        return;
    }
    hex_append(pkt, "000000016764000aacd9447b011000000300100000030320f12259600000000168ebe3cb22c000000001658884009f660a3143dc8d780bf72cc2581b4b922ca200c1d6e52c9e0670e296f5ee122d04a20eda022e52324aed759a433ca4f1d5801fe51607459e8ce002ebdaf0afa329ed8d5c6bbed075b5ac39608de2386da7df7fbc31448d2052628db8c583e56ec44c1749e51ad3b1d009377ffb70626c301e5cf83369445ab59adfa5908bd6f8fc51127c8e47829ca1f8f1306567f5c428b7df3488821895802653e919235d9c650162edc2d6105e6c778ba0ca907a449da6dc64d4e06e92b0e961cb895db544feba8326313e79e40dd39d3fee26047d1bb229656fa177587f1a13eeea6eab1c90307eac598c87922c1358c3519f2335385c25ef21808df2b459583fa9ef2a15d5c596e812bba1ce88ef464946c230cca6d47de5b1aea33f7c65011733771098bacf807dc2ea6e4fd8061ecfb2756dc59f4a1ff12ecb29d7bf4fe7f4ed3665800d9e612a3917c0bb0397dfc08e90d30b5debc3e75bf8860c44a60627a0546381d20dd70b34dfd6f9d6e2ed8c861cf3ba6b8d97be1c713c4119188edf725ffe74799686d7b53d8c5f7f55de69a0b2855b8e730342e5312de3e8d13fc0640310110a30619403b546e1369b59eee42c7584c8f6d489007d310fcd9b54d5826416d3c51faf14b6b3a1f54de9245c61c99aeaf63befeeec9d96d3dc1b5d2fede6d7c97f44e74ddd292334b85806689644fc8b8cabb7d9831568c58b933df95189723a7a0c4522c6f4f6d83209108a165d146ca9c012316ed471eb3ea3c7175b1c43e9f8f547bee6e4bd0ca390b5eca1b96ba870e669870f1530000703f0154755198151c7b65b046d2910e6b4c66fbf91179306b37ef7733015cbe4b4518689e676ec212cf26563c73d9a2aa5ac1d3b276fa32f0c6a14e521ebd6cc6feeeee2246abbd1fc1ca2dae060310928081f12b18ec3f8e3b590bcdb5ef816c611dbe96ca993c844c011dfbe2860b38c4bb088d1b3870a6b5ca87fcaf25e921705ec5285138edd945c1f8d283a115f852a1cfd99b22f0775b6f08a8e8e61f9c4aa17f7a3a70db884423825c8756e48e97565271cc20951");
}

fn fill_random_bytes(r: Prng&, buf: u8[>..]&, len: i64) {
    buf.clear(); for _ in len { buf.push((rng_u32(r) & 0xFF) as! u8); }
}

fn mutate_buf_bytes(r: Prng&, buf: u8[>..]&, flips: i64) {
    guard buf.len > 0 else { return; }
    for _ in flips {
        let idx = rng_range(r, buf.len);
        guard idx >= 0 && idx < buf.len else { return; }
        buf[idx] ^= ((rng_u32(r) & 0xFE) | 1) as! u8;
    }
}

fn is_clean_video_err(err: kometa_video::VideoError) -> bool {
    return kometa_video::ok(err) || err == kometa_video::VideoError.InvalidDimensions ||
        err == kometa_video::VideoError.BufferTooSmall || err == kometa_video::VideoError.UnsupportedFormat ||
        err == kometa_video::VideoError.InvalidHeader || err == kometa_video::VideoError.CorruptedBitstream ||
        err == kometa_video::VideoError.NeedMoreInput || err == kometa_video::VideoError.Eos;
}

fn build_garbage_annexb_pkt(r: Prng&, out: u8[>..]&) {
    out.clear();
    for _ in 1 + rng_range(r, 4) {
        if (rng_u32(r) & 1) == 0 { out.push(0); }
        const SC3: u8[3] = [0, 0, 1];
        out.append(SC3[..]); out.push((((rng_u32(r) & 3) << 5) as! u8) | (rng_range(r, 32) as! u8));
        for _ in rng_range(r, 48) { out.push((rng_u32(r) & 0xFF) as! u8); }
    }
}

fn build_corrupt_avcc_pkt(r: Prng&, out: u8[>..]&, mode: i64) {
    out.clear();
    if mode == 0 { fill_random_bytes(r, out, 1 + rng_range(r, 3)); return; }
    if mode == 1 { push_be32(out, if (rng_u32(r) & 1) == 0 { 0 } else { 0xFFFFFFFF }); }
    else if mode == 2 { push_be32(out, 64); }
    else { push_be32(out, 2); out.push(0x65); out.push(0x88); }
    for _ in if mode == 3 { 1 + rng_range(r, 3) } else { 8 } { out.push((rng_u32(r) & 0xFF) as! u8); }
}

fn build_avcc_cfg(sps: const u8[:], pps: const u8[:], out: u8[>..]&) {
    out.clear(); guard sps.len >= 4 else { return; }
    out.push(1); out.push(sps[1]); out.push(sps[2]); out.push(sps[3]); out.push(0xFF); out.push(0xE1);
    out.push((sps.len >> 8) as! u8); out.push((sps.len & 0xFF) as! u8); out.append(sps);
    out.push(1); out.push((pps.len >> 8) as! u8); out.push((pps.len & 0xFF) as! u8); out.append(pps);
}

fn check_decode_and_flush(pkt: const u8[:]) {
    var got = false;
    let err = kometa_video::h264_decode_packet(g_h264, g_dpb, g_ctx, pkt, g_frm, got);
    assert(is_clean_video_err(err));
    if kometa_video::ok(err) && got { assert(g_frm.is_valid() && g_frm.width > 0 && g_frm.height > 0); }
    for _ in 8 { var fgot = false; assert(is_clean_video_err(kometa_video::h264_flush_frame(g_dpb, g_frm, fgot))); if !fgot { break; } }
}

fn test_h264_bitstream_fuzz() {
    var r = Prng { state: 0x5EED2641 }; var pkt: u8[>..] = []; kometa_video::h264_init(g_h264, g_dpb);
    for iter in 96 {
        load_seed_h264_pkt(iter % 3, pkt);
        let m = iter % 4;
        if m == 0 { check_decode_and_flush(kometa_tv::slice_range(pkt[..], 0, 1 + rng_range(r, if pkt.len < 64 { pkt.len } else { 64 }))); }
        else if m == 1 { mutate_buf_bytes(r, pkt, 1 + rng_range(r, 8)); check_decode_and_flush(pkt[..]); }
        else if m == 2 { build_garbage_annexb_pkt(r, pkt); check_decode_and_flush(pkt[..]); }
        else { fill_random_bytes(r, pkt, rng_range(r, 96)); check_decode_and_flush(pkt[..]); }
    }
}

fn test_h264_avcc_fuzz() {
    var r = Prng { state: 0xA4CC2642 };
    var sps: u8[>..] = []; var pps: u8[>..] = []; var idr: u8[>..] = []; var extra: u8[>..] = []; var pkt: u8[>..] = [];
    load_baseline_parts(sps, pps, idr);
    for iter in 48 {
        kometa_video::h264_init(g_h264, g_dpb); build_avcc_cfg(sps[..], pps[..], extra);
        if iter % 3 == 0 {
            mutate_buf_bytes(r, extra, 1 + rng_range(r, 4));
            assert(is_clean_video_err(kometa_video::h264_set_avcc_extradata(g_h264, kometa_tv::slice_range(extra[..], 0, rng_range(r, extra.len + 1)))));
        } else { assert(kometa_video::ok(kometa_video::h264_set_extradata(g_h264, extra[..]))); }
        if iter % 4 == 3 {
            pkt.clear(); push_be32(pkt, idr.len as! u32); pkt.append(idr[..]); mutate_buf_bytes(r, pkt, 1 + rng_range(r, 6));
        } else { build_corrupt_avcc_pkt(r, pkt, iter % 4); }
        check_decode_and_flush(pkt[..]);
    }
    kometa_video::h264_init(g_h264, g_dpb); load_seed_h264_pkt(0, pkt); var got = false;
    assert(kometa_video::ok(kometa_video::h264_decode_packet(g_h264, g_dpb, g_ctx, pkt[..], g_frm, got)));
    assert(got && g_frm.width == 32 && g_frm.height == 24);
}

fn build_fuzz_mp4_seed(out: u8[>..]&) {
    out.clear();
    var sps: u8[>..] = []; var pps: u8[>..] = []; var idr: u8[>..] = []; var tmp: u8[>..] = []; var e: u8[>..] = [];
    load_baseline_parts(sps, pps, idr);
    hex_append(out, "000000106674797069736f6d00000000");
    let mdat_off: u32 = (out.len + 8) as! u32; push_be32(tmp, idr.len as! u32); tmp.append(idr[..]);
    let pkt_sz:   u32 = tmp.len as! u32; wrap_box("mdat", tmp); out.append(tmp[..]);
    build_avcc_cfg(sps[..], pps[..], tmp); wrap_box("avcC", tmp);
    hex_append(e, "00000000000000010000000000000000000000000000000000200018004800000048000000000000000100000000000000000000000000000000000000000000000000000000000000000018ffff");
    e.append(tmp[..]); wrap_box("avc1", e);
    tmp.clear(); push_be32(tmp, 0); push_be32(tmp, 1); tmp.append(e[..]); wrap_box("stsd", tmp);
    hex_append(tmp, "0000001873747473000000000000000100000001000000280000001c737473630000000000000001000000010000000100000001");
    push_be32(tmp, 20); tmp.append("stsz"); push_be32(tmp, 0); push_be32(tmp, pkt_sz); push_be32(tmp, 1);
    push_be32(tmp, 20); tmp.append("stco"); push_be32(tmp, 0); push_be32(tmp, 1); push_be32(tmp, mdat_off);
    wrap_box("stbl", tmp); wrap_box("minf", tmp);
    e.clear(); hex_append(e, "0000001c6d646864000000000000000000000000000003e8000000280000001468646c72000000000000000076696465");
    e.append(tmp[..]); wrap_box("mdia", e);
    tmp.clear(); hex_append(tmp, "00000018746b686400000000000000000000000000000001");
    tmp.append(e[..]); wrap_box("trak", tmp); wrap_box("moov", tmp); out.append(tmp[..]);
}

fn check_av_open_clean(raw: const u8[:]) {
    var vid = kometa_tv::VideoCodecWork { vp8: g_vp8, vp9_work: g_vp9_work, h264: g_h264, h264_dpb: g_dpb, h264_ctx: g_ctx, av1_work: g_av1_work, av1_rf: g_av1_rf, av1_wm: g_av1_wm, av1_lr: g_av1_lr, anim_canvas: g_anim_canvas };
    var work = kometa_av::AvWork { frame: g_frm, audio_ds: g_audio_ds, audio_dec: g_audio_dec };
    var sess = kometa_av::AvSession { .. };
    let vst = kometa_av::av_open_video_memory(sess, vid, raw);
    assert(vst == kometa_av::AvStatus.Ready || vst == kometa_av::AvStatus.Error);
    if vst == kometa_av::AvStatus.Ready { assert(kometa_av::av_step_video_slice(sess, vid, work.frame, 4, false) != kometa_av::AvStatus.AudioPcm); }
    let ast = kometa_av::av_open_memory(sess, vid, work, raw);
    assert(ast == kometa_av::AvStatus.Ready || ast == kometa_av::AvStatus.Error);
    if ast == kometa_av::AvStatus.Ready { assert(kometa_av::av_step_video_slice(sess, vid, work.frame, 4, false) != kometa_av::AvStatus.AudioPcm); }
}

fn test_mp4_header_and_av_open_fuzz() {
    var r = Prng { state: 0x1A2B3C4D }; var seed_mp4: u8[>..] = []; var buf: u8[>..] = [];
    build_fuzz_mp4_seed(seed_mp4); check_av_open_clean(seed_mp4[..]);
    for iter in 64 {
        buf.clear();
        let mode = iter % 4;
        if mode == 0 { buf.append(kometa_tv::slice_range(seed_mp4[..], 0, rng_range(r, seed_mp4.len))); }
        else if mode == 1 { buf.append(seed_mp4[..]); mutate_buf_bytes(r, buf, 1 + rng_range(r, 12)); }
        else if mode == 2 {
            buf.append(seed_mp4[..]);
            let off = if (iter & 1) == 0 { 0 } else { buf.len - 20 };
            guard off >= 0 && off + 4 <= buf.len else { continue; }
            let bad: u8 = if (iter % 8) == 2 { 1 } else { 0xFF };
            buf[off] = bad; buf[off + 1] = bad; buf[off + 2] = 0; buf[off + 3] = bad;
        } else { fill_random_bytes(r, buf, rng_range(r, 160)); }
        check_av_open_clean(buf[..]);
    }
}

fn main() {
    test_h264_bitstream_fuzz(); test_h264_avcc_fuzz(); test_mp4_header_and_av_open_fuzz();
    print("codec h264 fuzz tests ok\n");
}
