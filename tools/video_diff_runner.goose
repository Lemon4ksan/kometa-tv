// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Differential video oracle runner for `kometa_tv`.
// Demuxes IVF, WebM, MP4, or raw Annex-B H.264 streams into planar YUV frames
// for byte-exact comparison against `ffmpeg`.
//
// Usage:
//   video_diff_runner <in_path> <out_yuv_path>

import std;
import os;
import kometa_tv from "..";

var g_in:       u8[>..]                      = [];
var g_out:      u8[>..]                      = [];
var g_vp8:      kometa_video::Vp8Decoder     = kometa_video::Vp8Decoder { .. };
var g_vp9:      kometa_video::Vp9Decoder     = kometa_video::Vp9Decoder { .. };
var g_vp9_work: kometa_video::Vp9TileWork    = kometa_video::Vp9TileWork { .. };
var g_h264:     kometa_video::H264Decoder    = kometa_video::H264Decoder { .. };
var g_dpb:      kometa_video::H264Dpb        = kometa_video::H264Dpb {};
var g_ctx:      kometa_video::H264FrameCtx   = kometa_video::H264FrameCtx {};
var g_av1:      kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_av1_work: kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_av1_rf:   kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_av1_wm:   kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_av1_lr:   kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_frm:      kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };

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

fn emit_shown_frame(
    out_path:  const u8[:],
    w:         i64&,
    h:         i64&,
    shown_cnt: i64&,
) {
    w = g_frm.width;
    h = g_frm.height;
    if !emit_frame_yuv(out_path, g_frm) { abort("emit_frame_yuv failed"); }
    shown_cnt += 1;
}

fn decode_container_pkt(
    out_path:  const u8[:],
    codec:     kometa_tv::VideoCodec,
    pkt:       const u8[:],
    w:         i64&,
    h:         i64&,
    shown_cnt: i64&,
) {
    if codec == kometa_tv::VideoCodec.Vp8 {
        if !kometa_video::ok(kometa_video::vp8_decode_frame(g_vp8, pkt, g_frm)) {
            abort("vp8_decode_frame failed");
        }
        if g_vp8.last_shown { emit_shown_frame(out_path, w, h, shown_cnt); }
        return;
    }
    if codec == kometa_tv::VideoCodec.Vp9 {
        let derr = kometa_video::vp9_decode_packet(g_vp9, g_vp9_work, pkt, g_frm);
        if !kometa_video::ok(derr) {
            write_stderr("vp9_decode_packet error\n");
            abort("vp9_decode_packet failed");
        }
        if g_vp9.last_shown { emit_shown_frame(out_path, w, h, shown_cnt); }
        return;
    }
    if codec == kometa_tv::VideoCodec.Av1 {
        let derr = kometa_video::av1_decode_packet(
            g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr, pkt, g_frm,
        );
        if !kometa_video::ok(derr) { abort("av1_decode_packet failed"); }
        if g_av1.last_shown { emit_shown_frame(out_path, w, h, shown_cnt); }
        return;
    }
    abort("unsupported codec in container");
}

fn init_container_codec(codec: kometa_tv::VideoCodec, extra: const u8[:]) {
    if codec == kometa_tv::VideoCodec.Vp8 {
        kometa_video::vp8_init(g_vp8);
    } else if codec == kometa_tv::VideoCodec.Vp9 {
        kometa_video::vp9_init(g_vp9, g_vp9_work);
    } else if codec == kometa_tv::VideoCodec.Av1 {
        kometa_video::av1_init(g_av1, g_av1_work, g_av1_rf, g_av1_wm, g_av1_lr);
        if !kometa_video::ok(kometa_video::av1_set_extradata(g_av1, g_av1_work, extra)) {
            abort("av1_set_extradata failed");
        }
    } else {
        abort("unsupported codec");
    }
}

fn run_ivf(out_path: const u8[:]) -> i64, i64, i64 {
    var cur, st = kometa_tv::ivf_open(g_in[..]);
    if !st.ok() { abort("ivf_open failed"); }
    init_container_codec(cur.info.codec, g_in[0..0]);
    var shown_cnt: i64 = 0;
    var w:         i64 = cur.info.width;
    var h:         i64 = cur.info.height;
    while true {
        let pkt, pst = cur.next(g_in[..]);
        if pst == kometa_tv::DemuxStatus.End { break; }
        if !pst.ok() { abort("ivf next failed"); }
        decode_container_pkt(out_path, cur.info.codec, pkt.slice(g_in[..]), w, h, shown_cnt);
    }
    return w, h, shown_cnt;
}

fn run_webm(out_path: const u8[:]) -> i64, i64, i64 {
    var cur, st = kometa_tv::webm_open_video(g_in[..]);
    if !st.ok() { abort("webm_open_video failed"); }
    let extra = kometa_tv::codec_private_slice(cur.info, g_in[..]);
    init_container_codec(cur.info.video.codec, extra);
    var shown_cnt: i64 = 0;
    var w:         i64 = cur.info.video.width;
    var h:         i64 = cur.info.video.height;
    while true {
        let pkt, pst = cur.next(g_in[..]);
        if pst == kometa_tv::DemuxStatus.End { break; }
        if !pst.ok() { abort("webm next failed"); }
        decode_container_pkt(out_path, cur.info.video.codec, pkt.slice(g_in[..]), w, h, shown_cnt);
    }
    return w, h, shown_cnt;
}

fn drain_h264_outputs(out_path: const u8[:], w: i64&, h: i64&, shown_cnt: i64&, force_all: bool) {
    w = g_frm.width;
    h = g_frm.height;
    if !force_all {
        if !emit_frame_yuv(out_path, g_frm) { abort("emit_frame_yuv failed"); }
        shown_cnt += 1;
    }
    var more = true;
    while more {
        let perr = kometa_video::h264_pop_output_frame(g_h264, g_dpb, g_frm, more, force_all);
        if !kometa_video::ok(perr) { abort("h264_pop_output_frame failed"); }
        if more {
            w = g_frm.width;
            h = g_frm.height;
            if !emit_frame_yuv(out_path, g_frm) { abort("emit_frame_yuv failed"); }
            shown_cnt += 1;
        }
    }
}

fn run_mp4(out_path: const u8[:]) -> i64, i64, i64 {
    var cur = kometa_tv::Mp4VideoCursor { .. };
    let st = kometa_tv::mp4_open_video(cur, g_in[..]);
    if !st.ok() { abort("mp4_open_video failed"); }
    if cur.info.codec == kometa_tv::VideoCodec.Vp9 || cur.info.codec == kometa_tv::VideoCodec.Av1 {
        let extra = kometa_tv::mp4_extra_slice(cur.info, g_in[..]);
        init_container_codec(cur.info.codec, extra);
        var shown_cnt: i64 = 0;
        var w:         i64 = cur.info.width;
        var h:         i64 = cur.info.height;
        while true {
            let pkt, pst = cur.next(g_in[..]);
            if pst == kometa_tv::DemuxStatus.End { break; }
            if !pst.ok() { abort("mp4 next failed"); }
            decode_container_pkt(out_path, cur.info.codec, pkt.slice(g_in[..]), w, h, shown_cnt);
        }
        return w, h, shown_cnt;
    }
    if cur.info.codec != kometa_tv::VideoCodec.H264 { abort("unsupported mp4 codec"); }

    kometa_video::h264_init(g_h264, g_dpb);
    let extra = kometa_tv::mp4_extra_slice(cur.info, g_in[..]);
    if !kometa_video::ok(kometa_video::h264_set_extradata(g_h264, extra)) {
        abort("h264_set_extradata failed");
    }

    var shown_cnt: i64 = 0;
    var w:         i64 = cur.info.width;
    var h:         i64 = cur.info.height;
    while true {
        let pkt, pst = cur.next(g_in[..]);
        if pst == kometa_tv::DemuxStatus.End { break; }
        if !pst.ok() { abort("mp4 next failed"); }
        var got = false;
        let dec_err = kometa_video::h264_decode_packet(g_h264, g_dpb, g_ctx, pkt.slice(g_in[..]), g_frm, got);
        if !kometa_video::ok(dec_err) { abort("h264_decode_packet failed"); }
        if got { drain_h264_outputs(out_path, w, h, shown_cnt, false); }
    }
    drain_h264_outputs(out_path, w, h, shown_cnt, true);
    return w, h, shown_cnt;
}

fn run_annexb_h264(out_path: const u8[:]) -> i64, i64, i64 {
    kometa_video::h264_init(g_h264, g_dpb);
    var shown_cnt: i64 = 0;
    var w:         i64 = 0;
    var h:         i64 = 0;
    var pos:       i64 = 0;
    while pos < g_in.len {
        let start, nlen, has = kometa_video::h264_next_annexb_nal(g_in[..], pos);
        if has {
            let err = kometa_video::h264_decode_nal_unit(g_h264, g_dpb, g_ctx, g_in[start..(start + nlen)]);
            if !kometa_video::ok(err) { abort("h264_decode_nal_unit failed"); }
            if g_h264.in_frame && g_h264.mbs_done >= g_ctx.mb_w * g_ctx.mb_h {
                var got = false;
                let ferr = kometa_video::h264_finish_frame(g_h264, g_dpb, g_ctx, g_frm, got);
                if !kometa_video::ok(ferr) { abort("h264_finish_frame failed"); }
                if got { drain_h264_outputs(out_path, w, h, shown_cnt, false); }
            }
        }
    }
    drain_h264_outputs(out_path, w, h, shown_cnt, true);
    return w, h, shown_cnt;
}

fn looks_like_annexb(src: const u8[:]) -> bool {
    if src.len >= 3 && src[0] == 0 && src[1] == 0 && src[2] == 1 { return true; }
    return src.len >= 4 && src[0] == 0 && src[1] == 0 && src[2] == 0 && src[3] == 1;
}

fn main() {
    if arg_count() < 3 {
        write_stderr("usage: video_diff_runner <in_path> <out_yuv_path>\n");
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
    } else if kometa_tv::mp4_probe(g_in[..]) {
        w, h, frames = run_mp4(out_path[..]);
    } else if looks_like_annexb(g_in[..]) {
        w, h, frames = run_annexb_h264(out_path[..]);
    } else {
        abort("unsupported container");
    }
    print("ORACLE w=", w, " h=", h, " frames=", frames, "\n");
}
