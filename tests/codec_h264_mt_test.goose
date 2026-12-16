// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 mt tests ok

import std;
import os;
import kometa_tv from "..";
import mt from "../mt";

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

fn crc32_update(crc: u32, data: const u8[:], stride: i64, w: i64, h: i64) -> u32 {
    var c = crc;
    for r in h {
        let off = r * stride;
        for col in w {
            c ^= data[off + col];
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

fn get_b_clip_au(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "000000016764000aacd1096c0440000003004000000f03c48944800000000168ebe3cb22c000000165888400");
        hex_append(pkt, "afe9d7ad090cca7e685ad3743530022af7f884126037eaa6b261dc15fe1edad4c8a90e3c865a6834e9fe11f0");
        hex_append(pkt, "788def1d836c06ef18c16d50ad18c09ae63e3b10a1d05f1cc1776920245d971e234b4dfe390a3481e6ffed5a");
        hex_append(pkt, "40cea80cf137a975224e3547f1df79ccb04bafdd94b1dde75c2d6f85dff45b1b62a1c020b5be9c4feca9c0e2");
        hex_append(pkt, "95f99ad46bac503e3f436cb58568207c89d6b9c26483d8ee6e15090860b2c34aaf46e4714b746cfdbc6cbc0a");
        hex_append(pkt, "7dc81a18137f84845ead62613f61f0e169d9d4ba2b0cc214124683e1ad28ebb1731907091419b855f283af45");
        hex_append(pkt, "49201f36f14ac863deda9bfc2c5f33ff7d6b65b2867ae468a084a4e761aef53b08ae146e1890171fac46ac0d");
        hex_append(pkt, "a0ec6438e67c71b04e2da5d62f25d957a608c8e41418ac513bb267b67b7b213354095af4d8e57b507d53b1c2");
        hex_append(pkt, "7ef81785db3367dc586743d557f1fe3f5bdcbf19325e37cd7e36033d3d68aa893e107a9ab8f47c6ae8faffb8");
        hex_append(pkt, "5a07cc929e75f0614418c9371ca7db10bf59d66ea3f7343b0fd9b270a9c1");
    } else if idx == 1 { hex_append(pkt, "00000001419a26d88cff46c0");
    } else if idx == 2 { hex_append(pkt, "00000001019e42f218ffc481");
    } else if idx == 3 { hex_append(pkt, "00000001019e44f218ffc480");
    } else if idx == 4 { hex_append(pkt, "00000001419a4c7843265308efc437fdc386cebf821fd1ef81f0e1283af3c2450f84fa3a5a911b96d67362af5cfa00c09f62716aaafbdc7e69a77ab20d1ccdbdef");
    } else if idx == 5 { hex_append(pkt, "00000001019e68d4863ff8fd31");
    } else if idx == 6 { hex_append(pkt, "00000001019e6ad4863ff19261");
    } else if idx == 7 { hex_append(pkt, "00000001419a7293c21e4ca60421fff3910e2554561af8b0ce331a3c33e3f89277e9f6f12d279c791bc6c9c12a981cb2857ffe5add4a604f048f44d169cb");
    } else if idx == 8 { hex_append(pkt, "00000001019e8ed4863ff8fd30");
    } else if idx == 9 { hex_append(pkt, "00000001019e90d4863ff19260");
    } else if idx == 10 { hex_append(pkt, "00000001419a9693c21e4ca60431ff7641");
    } else if idx == 11 { hex_append(pkt, "00000001019eb4d4863fc480"); }
}

fn pop_all_outputs(
    pool:      kometa_av1_mt::H264MtPool&,
    dec:       const kometa_video::H264Decoder&,
    dpb:       kometa_video::H264Dpb&,
    frm:       kometa_video::VideoFrame&,
    crcs:      u32[>..]&,
    force_all: bool,
) {
    for _ in 32 {
        var got = false;
        let err = kometa_av1_mt::h264_mt_pop_output_frame(pool, dec, dpb, frm, got, force_all);
        assert(kometa_video::ok(err));
        if !got { break; }
        assert(frm.width == 32 && frm.height == 32);
        crcs.push(frame_yuv_crc32(frm));
    }
}

fn run_b_clip(threads: i64, crcs: u32[>..]&) {
    crcs.clear();
    var dec = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    var frm = kometa_video::VideoFrame { .. };
    var pkt: u8[>..] = [];
    var pool = kometa_av1_mt::H264MtPool {};
    kometa_av1_mt::h264_mt_init(pool, threads);
    kometa_video::h264_init(dec, dpb);

    for i in 12 {
        get_b_clip_au(i, pkt);
        var got = false;
        assert(kometa_video::ok(kometa_av1_mt::h264_mt_decode_packet(pool, dec, dpb, ctx, pkt[..], frm, got)));
        if got {
            assert(frm.width == 32 && frm.height == 32);
            crcs.push(frame_yuv_crc32(frm));
            pop_all_outputs(pool, dec, dpb, frm, crcs, false);
        }
    }
    pop_all_outputs(pool, dec, dpb, frm, crcs, true);
    assert(kometa_av1_mt::h264_mt_drain_all(pool, dpb));
    kometa_av1_mt::h264_mt_shutdown(pool);
}

fn test_parity_threads() {
    var ref_crcs: u32[>..] = [];
    run_b_clip(1, ref_crcs);
    assert(ref_crcs.len == 12);
    for _, t in [2, 4, 6] {
        var cur: u32[>..] = [];
        run_b_clip(t, cur);
        assert(cur.len == ref_crcs.len);
        for i in 0..ref_crcs.len { assert(cur[i] == ref_crcs[i]); }
    }
}

fn test_reset_and_corrupt() {
    var dec = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    var frm = kometa_video::VideoFrame { .. };
    var pkt: u8[>..] = [];
    var pool = kometa_av1_mt::H264MtPool {};
    kometa_av1_mt::h264_mt_init(pool, 4);
    kometa_video::h264_init(dec, dpb);

    for i in 7 {
        get_b_clip_au(i, pkt);
        var got = false;
        assert(kometa_video::ok(kometa_av1_mt::h264_mt_decode_packet(pool, dec, dpb, ctx, pkt[..], frm, got)));
    }
    assert(kometa_av1_mt::h264_mt_drain_all(pool, dpb));
    kometa_video::h264_init(dec, dpb);

    var crcs: u32[>..] = [];
    for i in 12 {
        get_b_clip_au(i, pkt);
        var got = false;
        assert(kometa_video::ok(kometa_av1_mt::h264_mt_decode_packet(pool, dec, dpb, ctx, pkt[..], frm, got)));
        if got {
            crcs.push(frame_yuv_crc32(frm));
            pop_all_outputs(pool, dec, dpb, frm, crcs, false);
        }
    }
    pop_all_outputs(pool, dec, dpb, frm, crcs, true);
    assert(crcs.len == 12);

    // Truncated/corrupted non-reference slice should fail cleanly without hanging.
    var bad: u8[>..] = [];
    hex_append(bad, "0000000101ff");
    var got_bad = false;
    let berr = kometa_av1_mt::h264_mt_decode_packet(pool, dec, dpb, ctx, bad[..], frm, got_bad);
    assert(!kometa_video::ok(berr));
    assert(kometa_av1_mt::h264_mt_drain_all(pool, dpb));
    kometa_av1_mt::h264_mt_shutdown(pool);
}

fn run_bench_clip_crcs(mp4: kometa_tv::Mp4VideoCursor&, data: const u8[:], threads: i64) -> u32[] {
    var dec = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    var frm = kometa_video::VideoFrame { .. };
    var pool = kometa_av1_mt::H264MtPool {};
    let use_mt = threads > 1;
    if use_mt { kometa_av1_mt::h264_mt_init(pool, threads); }
    kometa_video::h264_init(dec, dpb);
    let ex = data[mp4.info.extra_off..(mp4.info.extra_off + mp4.info.extra_len)];
    assert(kometa_video::ok(kometa_video::h264_set_extradata(dec, ex)));

    var crcs: u32[>..] = [];
    for i in 0..mp4.samples.len {
        let sp = mp4.samples[i];
        let pkt = data[sp.data_off..(sp.data_off + sp.data_len)];
        var got = false;
        let derr = if use_mt {
            kometa_av1_mt::h264_mt_decode_packet(pool, dec, dpb, ctx, pkt, frm, got)
        } else {
            kometa_video::h264_decode_packet(dec, dpb, ctx, pkt, frm, got)
        };
        assert(kometa_video::ok(derr));
        if got { crcs.push(frame_yuv_crc32(frm)); }
        for _ in 32 {
            var more = false;
            let perr = if use_mt {
                kometa_av1_mt::h264_mt_pop_output_frame(pool, dec, dpb, frm, more, false)
            } else {
                kometa_video::h264_pop_output_frame(dec, dpb, frm, more, false)
            };
            assert(kometa_video::ok(perr));
            if !more { break; }
            crcs.push(frame_yuv_crc32(frm));
        }
    }
    for _ in 32 {
        var more = false;
        let perr = if use_mt {
            kometa_av1_mt::h264_mt_pop_output_frame(pool, dec, dpb, frm, more, true)
        } else {
            kometa_video::h264_pop_output_frame(dec, dpb, frm, more, true)
        };
        assert(kometa_video::ok(perr));
        if !more { break; }
        crcs.push(frame_yuv_crc32(frm));
    }
    if use_mt { kometa_av1_mt::h264_mt_shutdown(pool); }
    return copy(crcs);
}

fn test_bench_clip_if_present() {
    let path = "scratch/bench_clips/h264_1080p_high.mp4";
    var data: u8[>..] = [];
    if !read_file(path, data) { return; }
    var mp4 = kometa_tv::Mp4VideoCursor { .. };
    let st = kometa_tv::mp4_open_video(mp4, data[..]);
    assert(st.ok() && mp4.info.codec == kometa_tv::VideoCodec.H264);

    let crcs_1t = run_bench_clip_crcs(mp4, data[..], 1);
    let crcs_6t = run_bench_clip_crcs(mp4, data[..], 6);
    assert(crcs_1t.len == 120 && crcs_6t.len == 120);
    for i in 0..crcs_1t.len {
        assert(crcs_6t[i] == crcs_1t[i]);
    }
}

fn main() {
    test_parity_threads();
    test_reset_and_corrupt();
    test_bench_clip_if_present();
    print("codec h264 mt tests ok\n");
}
