// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure in-memory decode & render benchmark CLI for `kometa_video` and `kometa_av1_mt`.
// Loads encoded stream or raw YUV bytes into RAM once, pre-parses container packet spans,
// runs 1 warmup pass, then times `iters` pure-CPU loops without disk I/O.
//
// Usage:
//   video_bench_runner <mode> <input_path> [iters] [threads] [simd]
// Modes:
//   h264 | h264_decode | h264_rgba
//   vp8  | vp8_decode  | vp8_rgba
//   vp9  | vp9_decode  | vp9_rgba
//   av1  | av1_decode  | av1_rgba
//   auto | auto_rgba
//   yuv8  | yuv8_rgba
//   yuv10 | yuv10_rgba
//   hdr10 | hdr10_rgba

import std;
import os;
import kometa_tv from "..";
import mt from "../mt";

enum BenchKind {
    Auto,
    H264,
    Vp8,
    Vp9,
    Av1,
    Yuv8,
    Yuv10,
    Hdr10,
}

enum StreamCodec {
    Unknown,
    H264,
    Vp8,
    Vp9,
    Av1,
}

struct PacketSpan {
    off: i64 = 0,
    len: i64 = 0,
}

struct Mp4Box {
    box_type:      u32 = 0,
    payload_start: i64 = 0,
    end:           i64 = 0,
}

root struct BenchConfig {
    mode_name:  u8[>..]   = [],
    kind:       BenchKind = BenchKind.Auto,
    do_rgba:    bool      = false,
    input_path: u8[>..]   = [],
    iters:      i64       = 1,
    threads:    i64       = 1,
    simd_on:    i64       = 1,
    width:      i64       = 1920,
    height:     i64       = 1080,
}

var g_in:        u8[>..]                      = [];
var g_rgba:      u8[>..]                      = [];
var g_pkts:      PacketSpan[>..]              = [];
var g_extra:     PacketSpan                   = PacketSpan {};
var g_is_annex:  bool                         = false;
var g_codec:     StreamCodec                  = StreamCodec.Unknown;
var g_stream_w:  i64                          = 0;
var g_stream_h:  i64                          = 0;
var g_vp8:       kometa_video::Vp8Decoder     = kometa_video::Vp8Decoder { .. };
var g_vp9:       kometa_video::Vp9Decoder     = kometa_video::Vp9Decoder { .. };
var g_vp9_work:  kometa_video::Vp9TileWork    = kometa_video::Vp9TileWork { .. };
var g_h264:      kometa_video::H264Decoder    = kometa_video::H264Decoder { .. };
var g_dpb:       kometa_video::H264Dpb        = kometa_video::H264Dpb {};
var g_ctx:       kometa_video::H264FrameCtx   = kometa_video::H264FrameCtx {};
var g_av1:       kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_av1_work:  kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_av1_rf:    kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_av1_wm:    kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_av1_lr:    kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_av1_pool:  kometa_av1_mt::Av1MtPool     = kometa_av1_mt::Av1MtPool {};
var g_vp9_pool:  kometa_av1_mt::Vp9MtPool     = kometa_av1_mt::Vp9MtPool {};
var g_h264_pool: kometa_av1_mt::H264MtPool    = kometa_av1_mt::H264MtPool {};
var g_frm:       kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };

fn parse_i64_arg(s: const u8[:], fallback: i64) -> i64 {
    guard s.len > 0 else { return fallback; }
    var acc: i64 = 0;
    for b in s {
        guard b >= '0' && b <= '9' else { return fallback; }
        let d: i64 = b - '0';
        acc = acc * 10 + d;
    }
    return acc;
}

fn assign_str(dst: u8[>..]&, src: const u8[:]) {
    dst.clear();
    dst.append(src);
}

fn parse_mode(s: const u8[:], cfg: BenchConfig&) -> bool {
    assign_str(cfg.mode_name, s);
    cfg.do_rgba = false;
    if s == "h264" || s == "h264_decode" {
        cfg.kind = BenchKind.H264;
        return true;
    }
    if s == "h264_rgba" {
        cfg.kind = BenchKind.H264;
        cfg.do_rgba = true;
        return true;
    }
    if s == "vp8" || s == "vp8_decode" {
        cfg.kind = BenchKind.Vp8;
        return true;
    }
    if s == "vp8_rgba" {
        cfg.kind = BenchKind.Vp8;
        cfg.do_rgba = true;
        return true;
    }
    if s == "vp9" || s == "vp9_decode" {
        cfg.kind = BenchKind.Vp9;
        return true;
    }
    if s == "vp9_rgba" {
        cfg.kind = BenchKind.Vp9;
        cfg.do_rgba = true;
        return true;
    }
    if s == "av1" || s == "av1_decode" {
        cfg.kind = BenchKind.Av1;
        return true;
    }
    if s == "av1_rgba" {
        cfg.kind = BenchKind.Av1;
        cfg.do_rgba = true;
        return true;
    }
    if s == "auto" {
        cfg.kind = BenchKind.Auto;
        return true;
    }
    if s == "auto_rgba" {
        cfg.kind = BenchKind.Auto;
        cfg.do_rgba = true;
        return true;
    }
    if s == "yuv8" || s == "yuv8_rgba" {
        cfg.kind = BenchKind.Yuv8;
        cfg.do_rgba = true;
        return true;
    }
    if s == "yuv10" || s == "yuv10_rgba" {
        cfg.kind = BenchKind.Yuv10;
        cfg.do_rgba = true;
        return true;
    }
    if s == "hdr10" || s == "hdr10_rgba" {
        cfg.kind = BenchKind.Hdr10;
        cfg.do_rgba = true;
        return true;
    }
    return false;
}

fn parse_cli(cfg: BenchConfig&) {
    let argc = arg_count();
    var pos_idx: i64     = 0;
    var i:       i64     = 1;
    var cur:     u8[>..] = [];
    var nxt:     u8[>..] = [];
    var have_mode = false;
    while i < argc {
        cur.clear();
        arg(i, cur);
        if cur[..] == "--iters" && i + 1 < argc {
            nxt.clear();
            arg(i + 1, nxt);
            cfg.iters = max(1, parse_i64_arg(nxt[..], 1));
            i += 2;
            continue;
        }
        if cur[..] == "--threads" && i + 1 < argc {
            nxt.clear();
            arg(i + 1, nxt);
            cfg.threads = max(1, parse_i64_arg(nxt[..], 1));
            i += 2;
            continue;
        }
        if cur[..] == "--simd" && i + 1 < argc {
            nxt.clear();
            arg(i + 1, nxt);
            cfg.simd_on = if parse_i64_arg(nxt[..], 1) != 0 { 1 } else { 0 };
            i += 2;
            continue;
        }
        if cur[..] == "--width" && i + 1 < argc {
            nxt.clear();
            arg(i + 1, nxt);
            cfg.width = max(2, parse_i64_arg(nxt[..], 1920));
            i += 2;
            continue;
        }
        if cur[..] == "--height" && i + 1 < argc {
            nxt.clear();
            arg(i + 1, nxt);
            cfg.height = max(2, parse_i64_arg(nxt[..], 1080));
            i += 2;
            continue;
        }
        if cur[..] == "--rgba" {
            cfg.do_rgba = true;
            i += 1;
            continue;
        }
        if pos_idx == 0 {
            if !parse_mode(cur[..], cfg) {
                write_stderr("unknown mode\n");
                abort("unknown mode");
            }
            have_mode = true;
        } else if pos_idx == 1 {
            assign_str(cfg.input_path, cur[..]);
        } else if pos_idx == 2 {
            cfg.iters = max(1, parse_i64_arg(cur[..], 1));
        } else if pos_idx == 3 {
            cfg.threads = max(1, parse_i64_arg(cur[..], 1));
        } else if pos_idx == 4 {
            cfg.simd_on = if parse_i64_arg(cur[..], 1) != 0 { 1 } else { 0 };
        }
        pos_idx += 1;
        i += 1;
    }
    if !have_mode || cfg.input_path.len == 0 {
        write_stderr("usage: video_bench_runner <mode> <input_path> [iters] [threads] [simd]\n");
        abort("missing arguments");
    }
    var simd_env: u8[>..] = [];
    if env("KOMETA_SIMD_DISABLE", simd_env) && simd_env[..] == "1" {
        cfg.simd_on = 0;
    }
}

fn read_u16_le(src: const u8[:], off: i64) -> i64 {
    let b0: i64 = src[off];
    let b1: i64 = src[off + 1];
    return b0 | (b1 << 8);
}

fn read_u32_le(src: const u8[:], off: i64) -> i64 {
    let b0: i64 = src[off];
    let b1: i64 = src[off + 1];
    let b2: i64 = src[off + 2];
    let b3: i64 = src[off + 3];
    return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
}

fn read_be_u16(src: const u8[:], off: i64) -> i64 {
    let b0: i64 = src[off];
    let b1: i64 = src[off + 1];
    return (b0 << 8) | b1;
}

fn read_be_u32(src: const u8[:], off: i64) -> u32 {
    let b0: u32 = src[off];
    let b1: u32 = src[off + 1];
    let b2: u32 = src[off + 2];
    let b3: u32 = src[off + 3];
    return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
}

fn read_be_u64(src: const u8[:], off: i64) -> i64 {
    let hi: i64 = read_be_u32(src, off);
    let lo: i64 = read_be_u32(src, off + 4);
    return (hi << 32) | lo;
}

fn tag4(a: u8, b: u8, c: u8, d: u8) -> u32 {
    let ua: u32 = a;
    let ub: u32 = b;
    let uc: u32 = c;
    let ud: u32 = d;
    return (ua << 24) | (ub << 16) | (uc << 8) | ud;
}

fn parse_ivf_packets(src: const u8[:]) -> bool {
    guard src.len >= 32 else { return false; }
    guard src[0] == 'D' && src[1] == 'K' && src[2] == 'I' && src[3] == 'F' else { return false; }
    let hdr_len = read_u16_le(src, 6);
    guard hdr_len >= 32 && hdr_len <= src.len else { return false; }
    let fcc = src[8..12];
    if fcc == "VP80" {
        g_codec = StreamCodec.Vp8;
    } else if fcc == "VP90" {
        g_codec = StreamCodec.Vp9;
    } else if fcc == "AV01" {
        g_codec = StreamCodec.Av1;
    } else {
        return false;
    }
    g_stream_w = read_u16_le(src, 12);
    g_stream_h = read_u16_le(src, 14);
    g_pkts.clear();
    var pos = hdr_len;
    while pos + 12 <= src.len {
        let fsz = read_u32_le(src, pos);
        let p_off = pos + 12;
        guard fsz >= 0 && p_off + fsz <= src.len else { break; }
        g_pkts.push(PacketSpan { off: p_off, len: fsz });
        pos = p_off + fsz;
    }
    return g_pkts.len > 0;
}

fn mp4_next_box(src: const u8[:], pos: i64, limit: i64, out: Mp4Box&) -> bool {
    guard pos >= 0 && pos + 8 <= limit && limit <= src.len else { return false; }
    let sz32: i64 = read_be_u32(src, pos);
    let typ = read_be_u32(src, pos + 4);
    var end = limit;
    var pstart = pos + 8;
    if sz32 == 1 {
        guard pos + 16 <= limit else { return false; }
        let sz64 = read_be_u64(src, pos + 8);
        guard sz64 >= 16 && pos + sz64 <= limit else { return false; }
        end = pos + sz64;
        pstart = pos + 16;
    } else if sz32 != 0 {
        guard sz32 >= 8 && pos + sz32 <= limit else { return false; }
        end = pos + sz32;
    }
    out = Mp4Box { box_type: typ, payload_start: pstart, end: end };
    return true;
}

fn mp4_find_box(src: const u8[:], start: i64, limit: i64, target: u32, out: Mp4Box&) -> bool {
    var pos = start;
    var bx = Mp4Box {};
    while pos < limit {
        if !mp4_next_box(src, pos, limit, bx) { return false; }
        if bx.box_type == target {
            out = bx;
            return true;
        }
        pos = bx.end;
    }
    return false;
}

fn mp4_codec_from_tag(t: u32) -> StreamCodec, u32 {
    if t == tag4('a', 'v', 'c', '1') || t == tag4('a', 'v', 'c', '3') {
        return StreamCodec.H264, tag4('a', 'v', 'c', 'C');
    }
    if t == tag4('v', 'p', '0', '9') {
        return StreamCodec.Vp9, tag4('v', 'p', 'c', 'C');
    }
    if t == tag4('a', 'v', '0', '1') {
        return StreamCodec.Av1, tag4('a', 'v', '1', 'C');
    }
    return StreamCodec.Unknown, 0;
}

fn mp4_parse_stsd(src: const u8[:], stsd: const Mp4Box&) -> bool {
    guard stsd.payload_start + 8 <= stsd.end else { return false; }
    let cnt: i64 = read_be_u32(src, stsd.payload_start + 4);
    var pos = stsd.payload_start + 8;
    var entry = Mp4Box {};
    for _ in 0..cnt {
        if !mp4_next_box(src, pos, stsd.end, entry) { break; }
        let codec, cfg_tag = mp4_codec_from_tag(entry.box_type);
        if codec != StreamCodec.Unknown && entry.payload_start + 78 <= entry.end {
            g_codec = codec;
            g_stream_w = read_be_u16(src, entry.payload_start + 24);
            g_stream_h = read_be_u16(src, entry.payload_start + 26);
            var cfg_bx = Mp4Box {};
            if cfg_tag != 0 && mp4_find_box(src, entry.payload_start + 78, entry.end, cfg_tag, cfg_bx) {
                g_extra = PacketSpan { off: cfg_bx.payload_start, len: cfg_bx.end - cfg_bx.payload_start };
            }
            return true;
        }
        pos = entry.end;
    }
    return false;
}

fn mp4_stsz_size(src: const u8[:], stsz: const Mp4Box&, idx: i64) -> i64 {
    let p = stsz.payload_start;
    guard p + 12 <= stsz.end && idx >= 0 else { return -1; }
    let const_sz: i64 = read_be_u32(src, p + 4);
    if const_sz != 0 { return const_sz; }
    let off = p + 12 + idx * 4;
    guard off + 4 <= stsz.end else { return -1; }
    return read_be_u32(src, off);
}

fn mp4_chunk_off(src: const u8[:], cbox: const Mp4Box&, idx: i64) -> i64 {
    let p = cbox.payload_start;
    guard p + 8 <= cbox.end && idx >= 0 else { return -1; }
    let cnt: i64 = read_be_u32(src, p + 4);
    guard idx < cnt else { return -1; }
    if cbox.box_type == tag4('c', 'o', '6', '4') {
        let off = p + 8 + idx * 8;
        guard off + 8 <= cbox.end else { return -1; }
        return read_be_u64(src, off);
    }
    let off = p + 8 + idx * 4;
    guard off + 4 <= cbox.end else { return -1; }
    return read_be_u32(src, off);
}

fn mp4_build_stbl_packets(src: const u8[:], stbl: const Mp4Box&) -> bool {
    var stsz = Mp4Box {};
    var stsc = Mp4Box {};
    var cbox = Mp4Box {};
    if !mp4_find_box(src, stbl.payload_start, stbl.end, tag4('s', 't', 's', 'z'), stsz) { return false; }
    if !mp4_find_box(src, stbl.payload_start, stbl.end, tag4('s', 't', 's', 'c'), stsc) { return false; }
    if !mp4_find_box(src, stbl.payload_start, stbl.end, tag4('s', 't', 'c', 'o'), cbox) {
        if !mp4_find_box(src, stbl.payload_start, stbl.end, tag4('c', 'o', '6', '4'), cbox) { return false; }
    }
    guard stsz.payload_start + 12 <= stsz.end else { return false; }
    guard stsc.payload_start + 8 <= stsc.end else { return false; }
    guard cbox.payload_start + 8 <= cbox.end else { return false; }
    let total_samples: i64 = read_be_u32(src, stsz.payload_start + 8);
    let stsc_cnt:      i64 = read_be_u32(src, stsc.payload_start + 4);
    let chunk_cnt:     i64 = read_be_u32(src, cbox.payload_start + 4);
    guard total_samples > 0 && stsc_cnt > 0 && chunk_cnt > 0 else { return false; }

    g_pkts.clear();
    var sidx: i64 = 0;
    for r in 0..stsc_cnt {
        let r_off = stsc.payload_start + 8 + r * 12;
        guard r_off + 12 <= stsc.end else { return false; }
        let first_c: i64 = read_be_u32(src, r_off);
        let spc:     i64 = read_be_u32(src, r_off + 4);
        var next_c = chunk_cnt + 1;
        if r + 1 < stsc_cnt {
            next_c = read_be_u32(src, r_off + 12);
        }
        var c = first_c;
        while c < next_c && sidx < total_samples {
            var off = mp4_chunk_off(src, cbox, c - 1);
            guard off >= 0 else { return false; }
            for _ in 0..spc {
                if sidx >= total_samples { break; }
                let sz = mp4_stsz_size(src, stsz, sidx);
                guard sz > 0 && off + sz <= src.len else { return false; }
                g_pkts.push(PacketSpan { off: off, len: sz });
                off += sz;
                sidx += 1;
            }
            c += 1;
        }
    }
    return g_pkts.len > 0;
}

fn mp4_try_trak(src: const u8[:], trak: const Mp4Box&) -> bool {
    var mdia = Mp4Box {};
    var hdlr = Mp4Box {};
    var minf = Mp4Box {};
    var stbl = Mp4Box {};
    var stsd = Mp4Box {};
    if !mp4_find_box(src, trak.payload_start, trak.end, tag4('m', 'd', 'i', 'a'), mdia) { return false; }
    if !mp4_find_box(src, mdia.payload_start, mdia.end, tag4('h', 'd', 'l', 'r'), hdlr) { return false; }
    guard hdlr.payload_start + 12 <= hdlr.end else { return false; }
    if read_be_u32(src, hdlr.payload_start + 8) != tag4('v', 'i', 'd', 'e') { return false; }
    if !mp4_find_box(src, mdia.payload_start, mdia.end, tag4('m', 'i', 'n', 'f'), minf) { return false; }
    if !mp4_find_box(src, minf.payload_start, minf.end, tag4('s', 't', 'b', 'l'), stbl) { return false; }
    if !mp4_find_box(src, stbl.payload_start, stbl.end, tag4('s', 't', 's', 'd'), stsd) { return false; }
    if !mp4_parse_stsd(src, stsd) { return false; }
    return mp4_build_stbl_packets(src, stbl);
}

fn parse_mp4_packets(src: const u8[:]) -> bool {
    var moov = Mp4Box {};
    if !mp4_find_box(src, 0, src.len, tag4('m', 'o', 'o', 'v'), moov) { return false; }
    var pos = moov.payload_start;
    var bx = Mp4Box {};
    while pos < moov.end {
        if !mp4_next_box(src, pos, moov.end, bx) { break; }
        if bx.box_type == tag4('t', 'r', 'a', 'k') && mp4_try_trak(src, bx) {
            return true;
        }
        pos = bx.end;
    }
    return false;
}

fn looks_like_annexb(src: const u8[:]) -> bool {
    if src.len >= 3 && src[0] == 0 && src[1] == 0 && src[2] == 1 { return true; }
    return src.len >= 4 && src[0] == 0 && src[1] == 0 && src[2] == 0 && src[3] == 1;
}

fn parse_annexb_packets(src: const u8[:]) -> bool {
    guard looks_like_annexb(src) else { return false; }
    g_codec = StreamCodec.H264;
    g_is_annex = true;
    g_pkts.clear();
    var pos: i64 = 0;
    while pos < src.len {
        let start, nlen, has = kometa_video::h264_next_annexb_nal(src, pos);
        if has && nlen > 0 && start >= 0 && start + nlen <= src.len {
            g_pkts.push(PacketSpan { off: start, len: nlen });
        }
    }
    return g_pkts.len > 0;
}

fn codec_matches_kind(c: StreamCodec, k: BenchKind) -> bool {
    if k == BenchKind.Auto { return true; }
    if k == BenchKind.H264 { return c == StreamCodec.H264; }
    if k == BenchKind.Vp8 { return c == StreamCodec.Vp8; }
    if k == BenchKind.Vp9 { return c == StreamCodec.Vp9; }
    if k == BenchKind.Av1 { return c == StreamCodec.Av1; }
    return false;
}

fn prepare_stream_packets(cfg: const BenchConfig&) {
    g_extra = PacketSpan {};
    g_is_annex = false;
    g_codec = StreamCodec.Unknown;
    var ok_parse = false;
    if parse_ivf_packets(g_in[..]) {
        ok_parse = true;
    } else if parse_mp4_packets(g_in[..]) {
        ok_parse = true;
    } else if parse_annexb_packets(g_in[..]) {
        ok_parse = true;
    }
    if !ok_parse || g_codec == StreamCodec.Unknown {
        abort("unsupported or empty video container");
    }
    if !codec_matches_kind(g_codec, cfg.kind) {
        abort("input stream codec does not match requested mode");
    }
}

fn mix_u64(acc: u64, v: u64) -> u64 {
    var h = acc ^ v;
    h *= 0x9E37_79B9_7F4A_7C15;
    return h ^ (h >> 29);
}

fn hash_plane_sample(acc: u64, data: const u8[:]) -> u64 {
    let n = data.len;
    guard n > 0 else { return acc; }
    var h = mix_u64(acc, data[0]);
    h = mix_u64(h, data[n - 1]);
    var i: i64 = 0;
    while i < n {
        h = mix_u64(h, data[i]);
        i += 2048;
    }
    return h;
}

fn record_frame(
    f:        const kometa_video::VideoFrame&,
    do_rgba:  bool,
    w:        i64&,
    h:        i64&,
    frames:   i64&,
    checksum: u64&,
) {
    w = f.width;
    h = f.height;
    frames += 1;
    var acc = mix_u64(checksum, w as! u64);
    acc = mix_u64(acc, h as! u64);
    if do_rgba {
        let need = w * h * 4;
        if g_rgba.len < need { g_rgba.resize(need, 0); }
        if !kometa_video::ok(f.to_rgba8(g_rgba[0..need])) { abort("to_rgba8 failed"); }
        checksum = hash_plane_sample(acc, g_rgba[0..need]);
        return;
    }
    acc = hash_plane_sample(acc, f.y_data[..]);
    if !kometa_video::is_gray_format(f.format) {
        acc = hash_plane_sample(acc, f.u_data[..]);
        acc = hash_plane_sample(acc, f.v_data[..]);
    }
    checksum = acc;
}

fn drain_h264_outputs(
    threads:   i64,
    do_rgba:   bool,
    w:         i64&,
    h:         i64&,
    frames:    i64&,
    checksum:  u64&,
    force_all: bool,
) {
    if !force_all {
        record_frame(g_frm, do_rgba, w, h, frames, checksum);
    }
    let use_mt = threads > 1;
    var more = true;
    for _ in 32 {
        if !more { break; }
        let perr = if use_mt {
            kometa_av1_mt::h264_mt_pop_output_frame(g_h264_pool, g_h264, g_dpb, g_frm, more, force_all)
        } else {
            kometa_video::h264_pop_output_frame(g_h264, g_dpb, g_frm, more, force_all)
        };
        if !kometa_video::ok(perr) { abort("h264_pop_output_frame failed"); }
        if more {
            record_frame(g_frm, do_rgba, w, h, frames, checksum);
        }
    }
}

fn run_h264_once(threads: i64, do_rgba: bool, w: i64&, h: i64&, frames: i64&, checksum: u64&) {
    let use_mt = threads > 1;
    kometa_video::h264_init(g_h264, g_dpb);
    if g_extra.len > 0 {
        let ex = g_in[g_extra.off..(g_extra.off + g_extra.len)];
        if !kometa_video::ok(kometa_video::h264_set_extradata(g_h264, ex)) {
            abort("h264_set_extradata failed");
        }
    }
    let n = g_pkts.len;
    for i in 0..n {
        let sp = g_pkts[i];
        let pkt = g_in[sp.off..(sp.off + sp.len)];
        if g_is_annex {
            let err = kometa_video::h264_decode_nal_unit(g_h264, g_dpb, g_ctx, pkt);
            if !kometa_video::ok(err) { abort("h264_decode_nal_unit failed"); }
            if g_h264.in_frame && g_h264.mbs_done >= g_ctx.mb_w * g_ctx.mb_h {
                var got = false;
                let ferr = kometa_video::h264_finish_frame(g_h264, g_dpb, g_ctx, g_frm, got);
                if !kometa_video::ok(ferr) { abort("h264_finish_frame failed"); }
                if got { drain_h264_outputs(threads, do_rgba, w, h, frames, checksum, false); }
            }
        } else {
            var got = false;
            let err = if use_mt {
                kometa_av1_mt::h264_mt_decode_packet(g_h264_pool, g_h264, g_dpb, g_ctx, pkt, g_frm, got)
            } else {
                kometa_video::h264_decode_packet(g_h264, g_dpb, g_ctx, pkt, g_frm, got)
            };
            if !kometa_video::ok(err) { abort("h264_decode_packet failed"); }
            if got { drain_h264_outputs(threads, do_rgba, w, h, frames, checksum, false); }
        }
    }
    drain_h264_outputs(threads, do_rgba, w, h, frames, checksum, true);
    if use_mt {
        if !kometa_av1_mt::h264_mt_drain_all(g_h264_pool, g_dpb) {
            abort("h264_mt_drain_all failed");
        }
    }
}

fn run_vp8_once(do_rgba: bool, w: i64&, h: i64&, frames: i64&, checksum: u64&) {
    kometa_video::vp8_init(g_vp8);
    let n = g_pkts.len;
    for i in 0..n {
        let sp = g_pkts[i];
        let pkt = g_in[sp.off..(sp.off + sp.len)];
        if !kometa_video::ok(kometa_video::vp8_decode_frame(g_vp8, pkt, g_frm)) {
            abort("vp8_decode_frame failed");
        }
        if g_vp8.last_shown { record_frame(g_frm, do_rgba, w, h, frames, checksum); }
    }
}

fn run_vp9_once(threads: i64, do_rgba: bool, w: i64&, h: i64&, frames: i64&, checksum: u64&) {
    kometa_video::vp9_init(g_vp9, g_vp9_work);
    let n = g_pkts.len;
    for i in 0..n {
        let sp = g_pkts[i];
        let pkt = g_in[sp.off..(sp.off + sp.len)];
        let derr = if threads > 1 {
            kometa_av1_mt::vp9_mt_decode_packet(g_vp9_pool, g_vp9, g_vp9_work, pkt, g_frm)
        } else {
            kometa_video::vp9_decode_packet(g_vp9, g_vp9_work, pkt, g_frm)
        };
        if !kometa_video::ok(derr) {
            abort("vp9_decode_packet failed");
        }
        if g_vp9.last_shown { record_frame(g_frm, do_rgba, w, h, frames, checksum); }
    }
}

fn drain_av1_outputs(do_rgba: bool, w: i64&, h: i64&, frames: i64&, checksum: u64&, force_all: bool) {
    var more = true;
    for _ in 256 {
        if !more { break; }
        let perr = kometa_av1_mt::av1_mt_pop_output_frame(
            g_av1_pool, g_av1, g_av1_work, g_frm, more, force_all,
        );
        if !kometa_video::ok(perr) { abort("av1_mt_pop_output_frame failed"); }
        if more { record_frame(g_frm, do_rgba, w, h, frames, checksum); }
    }
}

fn run_av1_once(threads: i64, do_rgba: bool, w: i64&, h: i64&, frames: i64&, checksum: u64&) {
    kometa_video::av1_reset(g_av1, g_av1_work, g_av1_rf, g_av1_lr);
    if g_extra.len > 0 {
        let ex = g_in[g_extra.off..(g_extra.off + g_extra.len)];
        if !kometa_video::ok(kometa_video::av1_set_extradata(g_av1, g_av1_work, ex)) {
            abort("av1_set_extradata failed");
        }
    }
    let use_mt = threads > 1;
    let n = g_pkts.len;
    for i in 0..n {
        let sp = g_pkts[i];
        let pkt = g_in[sp.off..(sp.off + sp.len)];
        if use_mt {
            var got = false;
            let derr = kometa_av1_mt::av1_mt_decode_packet_async(
                g_av1_pool, g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, pkt, g_frm, got,
            );
            if !kometa_video::ok(derr) { abort("av1_decode_packet failed"); }
            if got { drain_av1_outputs(do_rgba, w, h, frames, checksum, false); }
        } else {
            let derr = kometa_video::av1_decode_packet(
                g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, pkt, g_frm,
            );
            if !kometa_video::ok(derr) { abort("av1_decode_packet failed"); }
            if g_av1.last_shown { record_frame(g_frm, do_rgba, w, h, frames, checksum); }
        }
    }
    if use_mt {
        drain_av1_outputs(do_rgba, w, h, frames, checksum, true);
        if !kometa_av1_mt::av1_mt_drain_all(g_av1_pool, g_av1, g_av1_work, g_av1_rf) {
            abort("av1_mt_drain_all failed");
        }
    }
}

fn run_stream_once(cfg: const BenchConfig&, w: i64&, h: i64&, frames: i64&, checksum: u64&) {
    w = g_stream_w;
    h = g_stream_h;
    match g_codec {
        H264 => { run_h264_once(cfg.threads, cfg.do_rgba, w, h, frames, checksum); },
        Vp8 => { run_vp8_once(cfg.do_rgba, w, h, frames, checksum); },
        Vp9 => { run_vp9_once(cfg.threads, cfg.do_rgba, w, h, frames, checksum); },
        Av1 => { run_av1_once(cfg.threads, cfg.do_rgba, w, h, frames, checksum); },
        Unknown => { abort("unknown stream codec"); },
    }
}

fn setup_raw_yuv_frame(cfg: const BenchConfig&) {
    let w = cfg.width;
    let h = cfg.height;
    let cw = (w + 1) / 2;
    let ch = (h + 1) / 2;
    let is_10 = cfg.kind == BenchKind.Yuv10 || cfg.kind == BenchKind.Hdr10;
    let bps: i64 = if is_10 { 2 } else { 1 };
    let y_bytes = w * h * bps;
    let uv_bytes = cw * ch * bps;
    let need = y_bytes + uv_bytes * 2;
    guard g_in.len >= need else { abort("raw yuv file too small"); }

    let fmt = if is_10 { kometa_video::PixelFormat.Yuv420p10le } else { kometa_video::PixelFormat.Yuv420p };
    let cs = if cfg.kind == BenchKind.Hdr10 { kometa_video::ColorSpace.Bt2020 } else { kometa_video::ColorSpace.Bt709 };
    let err = kometa_video::export_planar_frame(
        g_frm, w, h, fmt, cs, kometa_video::ColorRange.Limited, true,
        g_in[0..y_bytes], 0, w * bps,
        g_in[y_bytes..(y_bytes + uv_bytes)], 0, cw * bps,
        g_in[(y_bytes + uv_bytes)..need], 0,
    );
    if !kometa_video::ok(err) { abort("export_planar_frame failed"); }
    if cfg.kind == BenchKind.Hdr10 {
        g_frm.bit_depth = 10;
        g_frm.color_primaries = 9;
        g_frm.transfer_chars = 16;
    }
    let rgba_bytes = w * h * 4;
    g_rgba.resize(rgba_bytes, 0);
}

fn is_raw_kind(kind: BenchKind) -> bool {
    return kind == BenchKind.Yuv8 || kind == BenchKind.Yuv10 || kind == BenchKind.Hdr10;
}

fn push_u64(out: u8[>..]&, val: u64) {
    if val == 0 {
        out.push('0');
        return;
    }
    var buf: u8[32] = [0; 32];
    var len: i64    = 0;
    var v = val;
    while v > 0 {
        buf[len] = ('0' + (v % 10)) as! u8;
        v /= 10;
        len += 1;
    }
    while len > 0 {
        len -= 1;
        out.push(buf[len]);
    }
}

fn push_i64(out: u8[>..]&, val: i64) {
    if val < 0 {
        out.push('-');
        push_u64(out, (-val) as! u64);
        return;
    }
    push_u64(out, val as! u64);
}

fn push_fixed3(out: u8[>..]&, val: f64) {
    let scaled = (val * 1000.0 + 0.5) as! i64;
    let whole = scaled / 1000;
    let frac = scaled % 1000;
    push_i64(out, whole);
    out.push('.');
    out.push(('0' + (frac / 100)) as! u8);
    out.push(('0' + ((frac / 10) % 10)) as! u8);
    out.push(('0' + (frac % 10)) as! u8);
}

fn main() {
    var cfg = BenchConfig {};
    parse_cli(cfg);

    g_in.clear();
    if !read_file(cfg.input_path[..], g_in) { abort("read input failed"); }

    let raw_mode = is_raw_kind(cfg.kind);
    if raw_mode {
        setup_raw_yuv_frame(cfg);
    } else {
        prepare_stream_packets(cfg);
        if g_codec == StreamCodec.Av1 {
            kometa_video::av1_init(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr);
            if cfg.threads > 1 {
                kometa_av1_mt::av1_mt_init(g_av1_pool, cfg.threads);
            }
        } else if g_codec == StreamCodec.Vp9 && cfg.threads > 1 {
            kometa_av1_mt::vp9_mt_init(g_vp9_pool, cfg.threads);
        } else if g_codec == StreamCodec.H264 && cfg.threads > 1 {
            kometa_av1_mt::h264_mt_init(g_h264_pool, cfg.threads);
        }
    }

    var warm_w:      i64 = 0;
    var warm_h:      i64 = 0;
    var warm_frames: i64 = 0;
    var warm_sum:    u64 = 0;
    if raw_mode {
        record_frame(g_frm, true, warm_w, warm_h, warm_frames, warm_sum);
    } else {
        run_stream_once(cfg, warm_w, warm_h, warm_frames, warm_sum);
    }
    if warm_frames <= 0 || (warm_sum == 0 && warm_frames < 0) {
        abort("warmup produced zero frames");
    }

    var w:            i64 = warm_w;
    var h:            i64 = warm_h;
    var total_frames: i64 = 0;
    var checksum:     u64 = 0;
    let t0 = clock_ns();
    for _ in 0..cfg.iters {
        if raw_mode {
            record_frame(g_frm, true, w, h, total_frames, checksum);
        } else {
            run_stream_once(cfg, w, h, total_frames, checksum);
        }
    }
    let t1 = clock_ns();

    if cfg.threads > 1 && g_av1_pool.num_workers > 0 {
        kometa_av1_mt::av1_mt_shutdown(g_av1_pool);
    }
    if cfg.threads > 1 && g_vp9_pool.num_workers > 0 {
        kometa_av1_mt::vp9_mt_shutdown(g_vp9_pool);
    }
    if cfg.threads > 1 && g_h264_pool.num_workers > 0 {
        kometa_av1_mt::h264_mt_shutdown(g_h264_pool);
    }

    let raw_ns = t1 - t0;
    let elapsed_ns: i64 = if raw_ns > 0 { raw_ns } else { 1 };
    let elapsed_ms = (elapsed_ns as f64) / 1000000.0;
    let fps = (total_frames as f64) * 1000000000.0 / elapsed_ns;
    let total_pixels = (total_frames as f64) * w * h;
    let mpix_s = total_pixels * 1000.0 / elapsed_ns;

    var line: u8[>..] = [];
    line.append("mode=");
    line.append(cfg.mode_name[..]);
    line.append(" frames=");
    push_i64(line, total_frames);
    line.append(" iters=");
    push_i64(line, cfg.iters);
    line.append(" w=");
    push_i64(line, w);
    line.append(" h=");
    push_i64(line, h);
    line.append(" threads=");
    push_i64(line, cfg.threads);
    line.append(" simd=");
    push_i64(line, cfg.simd_on);
    line.append(" elapsed_ms=");
    push_fixed3(line, elapsed_ms);
    line.append(" fps=");
    push_fixed3(line, fps);
    line.append(" mpix_s=");
    push_fixed3(line, mpix_s);
    line.append(" checksum=");
    push_u64(line, checksum);
    line.push('\n');
    write_stdout(line[..]);
    flush_stdout();
}
