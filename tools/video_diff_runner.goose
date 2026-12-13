// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Differential video and animated-image oracle runner for `kometa_tv`.
// Demuxes IVF, WebM, MKV, MP4, raw Annex-B H.264, and GIF/APNG/WebP streams
// into planar YUV or packed RGBA8 frames for byte-exact comparison against `ffmpeg`.
//
// Usage:
//   video_diff_runner <in_path> <out_raw_path>

import std;
import os;
import kometa_tv from "..";

const MAX_UNPACK_BYTES: i64 = 16777216;

var g_in:          u8[>..]                      = [];
var g_out:         u8[>..]                      = [];
var g_unpack:      u8[>..]                      = [];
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
var g_frm:         kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };
var g_anim_dec:    kometa_tv::AnimImageDecoder  = kometa_tv::AnimImageDecoder { .. };
var g_anim_canvas: kometa_tv::AnimCanvas        = kometa_tv::AnimCanvas { .. };

fn append_plane_bytes(
    out_path: const u8[:],
    data:     const u8[:],
    stride:   i64,
    w:        i64,
    h:        i64,
) -> bool {
    guard w >= 0 && h >= 0 && stride >= 0 else { return false; }
    if w == 0 || h == 0 { return true; }
    g_out.clear();
    for r in h {
        let off = r * stride;
        let end = off + w;
        guard off >= 0 && end <= data.len && off <= end else { return false; }
        g_out.append(data[off..end]);
    }
    return append_file(out_path, g_out[..]);
}

fn emit_frame_yuv(out_path: const u8[:], f: const kometa_video::VideoFrame&) -> bool {
    let bps: i64 = if kometa_video::is_10bit_format(f.format) { 2 } else { 1 };
    if !append_plane_bytes(out_path, f.y_data[..], f.y_stride, f.width * bps, f.height) {
        return false;
    }
    if kometa_video::is_gray_format(f.format) { return true; }
    guard f.u_data.len > 0 && f.v_data.len > 0 else { return false; }
    if !append_plane_bytes(
        out_path, f.u_data[..], f.uv_stride, f.chroma_width * bps, f.chroma_height,
    ) {
        return false;
    }
    return append_plane_bytes(
        out_path, f.v_data[..], f.uv_stride, f.chroma_width * bps, f.chroma_height,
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

fn webm_pkt_bytes(info: const kometa_tv::WebmInfo&, pkt: const kometa_tv::VideoPacket&) -> const u8[:] {
    let raw = pkt.slice(g_in[..]);
    if !kometa_tv::webm_needs_unpack(info) { return raw; }
    if !kometa_tv::webm_unpack_packet(info, raw, g_unpack, MAX_UNPACK_BYTES) {
        abort("webm_unpack_packet failed");
    }
    return g_unpack[..];
}

fn init_h264_with_extradata(extra: const u8[:]) {
    kometa_video::h264_init(g_h264, g_dpb);
    if !kometa_video::ok(kometa_video::h264_set_extradata(g_h264, extra)) {
        abort("h264_set_extradata failed");
    }
}

fn decode_h264_pkt_step(
    out_path:  const u8[:],
    pkt_bytes: const u8[:],
    w:         i64&,
    h:         i64&,
    shown_cnt: i64&,
) {
    var got = false;
    let dec_err = kometa_video::h264_decode_packet(g_h264, g_dpb, g_ctx, pkt_bytes, g_frm, got);
    if !kometa_video::ok(dec_err) { abort("h264_decode_packet failed"); }
    if got { drain_h264_outputs(out_path, w, h, shown_cnt, false); }
}

fn run_webm_h264(out_path: const u8[:], cur: kometa_tv::WebmVideoCursor&) -> i64, i64, i64 {
    init_h264_with_extradata(kometa_tv::codec_private_slice(cur.info, g_in[..]));
    var shown_cnt: i64 = 0;
    var w:         i64 = cur.info.video.width;
    var h:         i64 = cur.info.video.height;
    while true {
        let pkt, pst = cur.next(g_in[..]);
        if pst == kometa_tv::DemuxStatus.End { break; }
        if !pst.ok() { abort("webm next failed"); }
        let pkt_bytes = webm_pkt_bytes(cur.info, pkt);
        decode_h264_pkt_step(out_path, pkt_bytes, w, h, shown_cnt);
    }
    drain_h264_outputs(out_path, w, h, shown_cnt, true);
    return w, h, shown_cnt;
}

fn run_webm_generic(out_path: const u8[:], cur: kometa_tv::WebmVideoCursor&) -> i64, i64, i64 {
    let extra = kometa_tv::codec_private_slice(cur.info, g_in[..]);
    init_container_codec(cur.info.video.codec, extra);
    var shown_cnt: i64 = 0;
    var w:         i64 = cur.info.video.width;
    var h:         i64 = cur.info.video.height;
    while true {
        let pkt, pst = cur.next(g_in[..]);
        if pst == kometa_tv::DemuxStatus.End { break; }
        if !pst.ok() { abort("webm next failed"); }
        let pkt_bytes = webm_pkt_bytes(cur.info, pkt);
        decode_container_pkt(out_path, cur.info.video.codec, pkt_bytes, w, h, shown_cnt);
    }
    return w, h, shown_cnt;
}

fn run_webm(out_path: const u8[:]) -> i64, i64, i64 {
    var cur, st = kometa_tv::webm_open_video(g_in[..]);
    if !st.ok() { abort("webm_open_video failed"); }
    if cur.info.video.codec == kometa_tv::VideoCodec.H264 {
        return run_webm_h264(out_path, cur);
    }
    return run_webm_generic(out_path, cur);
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

fn run_mp4_generic(out_path: const u8[:], cur: kometa_tv::Mp4VideoCursor&) -> i64, i64, i64 {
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

fn run_mp4_h264(out_path: const u8[:], cur: kometa_tv::Mp4VideoCursor&) -> i64, i64, i64 {
    init_h264_with_extradata(kometa_tv::mp4_extra_slice(cur.info, g_in[..]));
    var shown_cnt: i64 = 0;
    var w:         i64 = cur.info.width;
    var h:         i64 = cur.info.height;
    while true {
        let pkt, pst = cur.next(g_in[..]);
        if pst == kometa_tv::DemuxStatus.End { break; }
        if !pst.ok() { abort("mp4 next failed"); }
        decode_h264_pkt_step(out_path, pkt.slice(g_in[..]), w, h, shown_cnt);
    }
    drain_h264_outputs(out_path, w, h, shown_cnt, true);
    return w, h, shown_cnt;
}

fn run_mp4(out_path: const u8[:]) -> i64, i64, i64 {
    var cur = kometa_tv::Mp4VideoCursor { .. };
    let st = kometa_tv::mp4_open_video(cur, g_in[..]);
    if !st.ok() { abort("mp4_open_video failed"); }
    if cur.info.codec == kometa_tv::VideoCodec.Vp9 || cur.info.codec == kometa_tv::VideoCodec.Av1 {
        return run_mp4_generic(out_path, cur);
    }
    if cur.info.codec != kometa_tv::VideoCodec.H264 { abort("unsupported mp4 codec"); }
    return run_mp4_h264(out_path, cur);
}

fn run_anim(out_path: const u8[:]) -> i64, i64, i64 {
    let info, st = kometa_tv::anim_init(g_anim_dec, g_in[..], g_anim_canvas);
    if !st.ok() { abort("anim_init failed"); }
    let w = info.width;
    let h = info.height;
    let frame_bytes = w * h * 4;
    if w <= 0 || h <= 0 || frame_bytes <= 0 { abort("anim invalid dims"); }
    var meta = kometa_tv::AnimFrameMeta { .. };
    var frames: i64 = 0;
    while true {
        let nst = kometa_tv::anim_next_frame(
            g_anim_dec, g_in[..], g_anim_canvas, g_vp8, g_frm, meta,
        );
        if nst == kometa_tv::DemuxStatus.End { break; }
        if !nst.ok() { abort("anim_next_frame failed"); }
        let rgba_len = g_anim_canvas.rgba.len;
        if rgba_len < frame_bytes { abort("anim canvas truncated"); }
        if !append_file(out_path, g_anim_canvas.rgba[0..frame_bytes]) {
            abort("append anim frame failed");
        }
        frames += 1;
    }
    return w, h, frames;
}

fn annexb_finish_if_ready(out_path: const u8[:], w: i64&, h: i64&, shown_cnt: i64&) {
    if !g_h264.in_frame || g_h264.mbs_done < g_ctx.mb_w * g_ctx.mb_h { return; }
    var got = false;
    let ferr = kometa_video::h264_finish_frame(g_h264, g_dpb, g_ctx, g_frm, got);
    if !kometa_video::ok(ferr) { abort("h264_finish_frame failed"); }
    if got { drain_h264_outputs(out_path, w, h, shown_cnt, false); }
}

fn run_annexb_h264(out_path: const u8[:]) -> i64, i64, i64 {
    kometa_video::h264_init(g_h264, g_dpb);
    var shown_cnt: i64 = 0;
    var w:         i64 = 0;
    var h:         i64 = 0;
    var pos:       i64 = 0;
    let in_len = g_in.len;
    while pos < in_len {
        let start, nlen, has = kometa_video::h264_next_annexb_nal(g_in[..], pos);
        if has {
            let end = start + nlen;
            guard start >= 0 && end <= g_in.len && start <= end else { abort("annexb slice out of bounds"); }
            let err = kometa_video::h264_decode_nal_unit(g_h264, g_dpb, g_ctx, g_in[start..end]);
            if !kometa_video::ok(err) { abort("h264_decode_nal_unit failed"); }
            annexb_finish_if_ready(out_path, w, h, shown_cnt);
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
    } else if kometa_tv::anim_probe(g_in[..]) != kometa_tv::AnimImageFormat.Unknown {
        w, h, frames = run_anim(out_path[..]);
    } else if looks_like_annexb(g_in[..]) {
        w, h, frames = run_annexb_h264(out_path[..]);
    } else {
        abort("unsupported container");
    }
    print("ORACLE w=", w, " h=", h, " frames=", frames, "\n");
}
