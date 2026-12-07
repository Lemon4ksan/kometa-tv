// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Differential VP8 oracle runner for `kometa_tv`.
// Demuxes IVF/WebM video packets, decodes VP8 frames into planar YUV420p,
// and writes raw I420 frames for byte-exact comparison against `ffmpeg`.
//
// Usage:
//   vp8_diff_runner <in_path> <out_yuv_path>

import std;
import os;
import kometa_tv from "..";

var g_in:  u8[>..]                  = [];
var g_out: u8[>..]                  = [];
var g_dec: kometa_video::Vp8Decoder = kometa_video::Vp8Decoder { .. };
var g_frm: kometa_video::VideoFrame = kometa_video::VideoFrame { .. };

fn append_plane_bytes(
    out_path: const u8[:],
    data:     const u8[:],
    stride:   i64,
    w:        i64,
    h:        i64,
) -> bool {
    g_out.clear();
    for r in h {
        let off = r * stride;
        for c in w { g_out.push(data[off + c]); }
    }
    return append_file(out_path, g_out[..]);
}

fn emit_frame_yuv(out_path: const u8[:], f: const kometa_video::VideoFrame&) -> bool {
    if !append_plane_bytes(out_path, f.y_data[..], f.y_stride, f.width, f.height) {
        return false;
    }
    if !append_plane_bytes(out_path, f.u_data[..], f.uv_stride, f.chroma_width, f.chroma_height) {
        return false;
    }
    return append_plane_bytes(
        out_path, f.v_data[..], f.uv_stride, f.chroma_width, f.chroma_height,
    );
}

fn run_ivf(out_path: const u8[:]) -> i64, i64, i64 {
    var cur, st = kometa_tv::ivf_open(g_in[..]);
    if !st.ok() { abort("ivf_open failed"); }
    kometa_video::vp8_init(g_dec);
    var shown_cnt: i64 = 0;
    var w:         i64 = cur.info.width;
    var h:         i64 = cur.info.height;
    while true {
        let pkt, pst = cur.next(g_in[..]);
        if pst == kometa_tv::DemuxStatus.End { break; }
        if !pst.ok() { abort("ivf next failed"); }
        let dec_err = kometa_video::vp8_decode_frame(g_dec, pkt.slice(g_in[..]), g_frm);
        if !kometa_video::ok(dec_err) { abort("vp8_decode_frame failed"); }
        if g_dec.last_shown {
            w = g_frm.width;
            h = g_frm.height;
            if !emit_frame_yuv(out_path, g_frm) { abort("emit_frame_yuv failed"); }
            shown_cnt += 1;
        }
    }
    return w, h, shown_cnt;
}

fn run_webm(out_path: const u8[:]) -> i64, i64, i64 {
    var cur, st = kometa_tv::webm_open_video(g_in[..]);
    if !st.ok() { abort("webm_open_video failed"); }
    kometa_video::vp8_init(g_dec);
    var shown_cnt: i64 = 0;
    var w:         i64 = cur.info.video.width;
    var h:         i64 = cur.info.video.height;
    while true {
        let pkt, pst = cur.next(g_in[..]);
        if pst == kometa_tv::DemuxStatus.End { break; }
        if !pst.ok() { abort("webm next failed"); }
        let dec_err = kometa_video::vp8_decode_frame(g_dec, pkt.slice(g_in[..]), g_frm);
        if !kometa_video::ok(dec_err) { abort("vp8_decode_frame failed"); }
        if g_dec.last_shown {
            w = g_frm.width;
            h = g_frm.height;
            if !emit_frame_yuv(out_path, g_frm) { abort("emit_frame_yuv failed"); }
            shown_cnt += 1;
        }
    }
    return w, h, shown_cnt;
}

fn main() {
    if arg_count() < 3 {
        write_stderr("usage: vp8_diff_runner <in_path> <out_yuv_path>\n");
        abort("missing arguments");
    }
    var in_path:  u8[>..] = [];
    var out_path: u8[>..] = [];
    arg(1, in_path);
    arg(2, out_path);

    g_in.clear();
    if !read_file(in_path[..], g_in) { abort("read input failed"); }
    g_out.clear();
    if !write_file(out_path[..], g_out[..]) { abort("create output failed"); }

    var w:      i64 = 0;
    var h:      i64 = 0;
    var frames: i64 = 0;
    if kometa_tv::ivf_probe(g_in[..]) {
        w, h, frames = run_ivf(out_path[..]);
    } else if kometa_tv::webm_probe(g_in[..]) {
        w, h, frames = run_webm(out_path[..]);
    } else {
        abort("unsupported container");
    }
    print("ORACLE w=", w, " h=", h, " frames=", frames, "\n");
}
