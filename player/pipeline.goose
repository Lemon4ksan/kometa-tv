// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Unified container-to-frame streaming video pipeline (strictly video-only; no audio).
namespace kometa_tv;

// Container selection; `Webm` handles both WebM and Matroska (`.mkv`) EBML streams.
enum VideoStreamContainer {
    Auto,
    Ivf,
    Webm,
    Mp4,
    AnnexBH264,
}

enum VideoInputMode {
    Progressive,
    Streaming,
}

enum PipelineStatus {
    Ok,
    FrameReady,
    NeedMoreInput,
    Eos,
    InvalidHeader,
    Corrupted,
    Unsupported,
}

// Returns true when `st` indicates forward progress or an output frame.
fn ok(st: PipelineStatus) -> bool {
    return st == PipelineStatus.Ok || st == PipelineStatus.FrameReady;
}

struct VideoStreamInfo {
    codec:          VideoCodec           = VideoCodec.Unknown,
    container:      VideoStreamContainer = VideoStreamContainer.Auto,
    width:          i64                  = 0,
    height:         i64                  = 0,
    duration_us:    i64                  = 0,
    frames_decoded: i64                  = 0,
    ready:          bool                 = false,
}

const PIPELINE_MAX_UNPACK_BYTES: i64 = 16777216;

// Stateful container demux + video decode pipeline supporting progressive and chunked streaming input.
root struct VideoStreamPipeline {
    dec:                    VideoDecoder    = VideoDecoder { .. },
    ivf:                    IvfCursor       = IvfCursor { .. },
    webm:                   WebmVideoCursor = WebmVideoCursor { .. },
    mp4:                    Mp4VideoCursor  = Mp4VideoCursor { .. },
    work:                   VideoCodecWork,
    in_buf:                 u8[>..]              = [],
    unpack_scratch:         u8[>..]              = [],
    container_cfg:          VideoStreamContainer = VideoStreamContainer.Auto,
    container:              VideoStreamContainer = VideoStreamContainer.Auto,
    mode:                   VideoInputMode       = VideoInputMode.Progressive,
    header_parsed:          bool                 = false,
    eof:                    bool                 = false,
    draining_h264:          bool                 = false,
    flushing_eos:           bool                 = false,
    annexb_pos:             i64                  = 0,
    header_width:           i64                  = 0,
    header_height:          i64                  = 0,
    header_duration_us:     i64                  = 0,
    dropped_bytes:          i64                  = 0,
    auto_compact_threshold: i64                  = 65536,
    seek_preroll_us:        i64                  = -1,
}

fn pipeline_map_video_err(err: kometa_video::VideoError) -> PipelineStatus {
    match err {
        Ok => { return PipelineStatus.Ok; },
        UnsupportedFormat => { return PipelineStatus.Unsupported; },
        InvalidHeader => { return PipelineStatus.InvalidHeader; },
        NeedMoreInput => { return PipelineStatus.NeedMoreInput; },
        Eos => { return PipelineStatus.Eos; },
        InvalidDimensions => { return PipelineStatus.Corrupted; },
        BufferTooSmall => { return PipelineStatus.Corrupted; },
        CorruptedBitstream => { return PipelineStatus.Corrupted; },
    }
}

// Probes `src` for IVF, EBML (WebM/Matroska -> `VideoStreamContainer.Webm`), MP4, or Annex-B H.264 headers.
fn pipeline_detect_container(src: const u8[:], eof: bool) -> VideoStreamContainer, PipelineStatus {
    if src.len < 4 {
        if eof { return VideoStreamContainer.Auto, if src.len == 0 { PipelineStatus.Eos } else { PipelineStatus.InvalidHeader }; }
        return VideoStreamContainer.Auto, PipelineStatus.NeedMoreInput;
    }
    if ivf_probe(src) { return VideoStreamContainer.Ivf, PipelineStatus.Ok; }
    if webm_probe(src) { return VideoStreamContainer.Webm, PipelineStatus.Ok; }
    if src.len < 8 && !eof && !looks_like_annexb(src) {
        return VideoStreamContainer.Auto, PipelineStatus.NeedMoreInput;
    }
    if looks_like_mp4_hdr(src) { return VideoStreamContainer.Mp4, PipelineStatus.Ok; }
    if looks_like_annexb(src) { return VideoStreamContainer.AnnexBH264, PipelineStatus.Ok; }
    return VideoStreamContainer.Auto, PipelineStatus.InvalidHeader;
}
fn pipeline_reset_cursors(p: VideoStreamPipeline&) {
    p.ivf = IvfCursor { .. };
    p.webm = WebmVideoCursor { .. };
    mp4_reset_cursor(p.mp4);
    p.annexb_pos = 0;
    p.header_width = 0;
    p.header_height = 0;
    p.header_duration_us = 0;
}

// Configures `p` for a fresh stream using its pre-bound `work` holder.
fn pipeline_init(
    p:                      VideoStreamPipeline&,
    container:              VideoStreamContainer = VideoStreamContainer.Auto,
    mode:                   VideoInputMode       = VideoInputMode.Progressive,
    auto_compact_threshold: i64                  = 65536,
) {
    p.container_cfg = container;
    p.container = container;
    p.mode = mode;
    p.auto_compact_threshold = auto_compact_threshold;
    pipeline_reset(p);
}

// Clears buffered input and resets demuxer and decoder state while preserving mode/container configuration.
fn pipeline_reset(p: VideoStreamPipeline&) {
    p.in_buf.clear();
    p.unpack_scratch.clear();
    p.container = p.container_cfg;
    p.header_parsed = false;
    p.eof = false;
    p.draining_h264 = false;
    p.flushing_eos = false;
    p.dropped_bytes = 0;
    p.seek_preroll_us = -1;
    pipeline_reset_cursors(p);
    p.dec.clear(p.work);
}

// Appends encoded stream bytes to `p.in_buf`.
fn feed_bytes(p: VideoStreamPipeline&, chunk: const u8[:]) {
    guard chunk.len > 0 else { return; }
    p.in_buf.append(chunk);
}

// Signals that no more stream bytes will be fed, enabling trailing flush and EOS termination.
fn mark_eos(p: VideoStreamPipeline&) {
    p.eof = true;
}

fn buffered_bytes(p: const VideoStreamPipeline&) -> i64 {
    return p.in_buf.len;
}

fn is_eos(p: const VideoStreamPipeline&) -> bool {
    return p.flushing_eos && !p.draining_h264;
}

fn stream_info(p: const VideoStreamPipeline&) -> VideoStreamInfo {
    let w = if p.dec.width > 0 { p.dec.width } else { p.header_width };
    let h = if p.dec.height > 0 { p.dec.height } else { p.header_height };
    return VideoStreamInfo {
        codec:          p.dec.codec,
        container:      p.container,
        width:          w,
        height:         h,
        duration_us:    p.header_duration_us,
        frames_decoded: p.dec.frame_cnt,
        ready:          p.header_parsed,
    };
}

fn pipeline_safe_drop(p: const VideoStreamPipeline&) -> i64 {
    if !p.header_parsed { return 0; }
    var drop: i64 = 0;
    if p.container == VideoStreamContainer.Ivf {
        drop = p.ivf.pos;
    } else if p.container == VideoStreamContainer.Webm {
        drop = p.webm.safe_drop_offset();
    } else if p.container == VideoStreamContainer.Mp4 {
        drop = p.mp4.safe_drop_offset(p.in_buf.len);
    } else if p.container == VideoStreamContainer.AnnexBH264 {
        drop = p.annexb_pos;
    }
    if drop <= 0 { return 0; }
    if drop > p.in_buf.len { return p.in_buf.len; }
    return drop;
}

// Drops already-consumed prefix bytes from `p.in_buf` and rebases the active container cursor.
fn compact(p: VideoStreamPipeline&) -> i64 {
    let drop = drop_prefix_bytes(p.in_buf, pipeline_safe_drop(p));
    if drop <= 0 { return 0; }
    if p.container == VideoStreamContainer.Ivf {
        p.ivf.rebase(drop);
    } else if p.container == VideoStreamContainer.Webm {
        p.webm.rebase(drop);
    } else if p.container == VideoStreamContainer.Mp4 {
        p.mp4.rebase(drop);
    } else if p.container == VideoStreamContainer.AnnexBH264 {
        p.annexb_pos -= drop;
        if p.annexb_pos < 0 { p.annexb_pos = 0; }
    }
    p.dropped_bytes += drop;
    return drop;
}
fn pipeline_init_dec_extra(
    p:            VideoStreamPipeline&,
    codec:        VideoCodec,
    extra:        const u8[:],
    nal_len_size: i32,
) -> PipelineStatus {
    let err = p.dec.init_with_extradata(p.work, codec, extra, nal_len_size);
    if !kometa_video::ok(err) { return pipeline_map_video_err(err); }
    p.header_parsed = true;
    return PipelineStatus.Ok;
}

fn pipeline_open_ivf(p: VideoStreamPipeline&) -> PipelineStatus {
    let cur, st = ivf_open(p.in_buf[..]);
    if st == DemuxStatus.NeedMoreInput {
        return if p.eof { PipelineStatus.InvalidHeader } else { PipelineStatus.NeedMoreInput };
    }
    if !st.ok() { return PipelineStatus.InvalidHeader; }
    p.ivf = cur;
    p.header_width = cur.info.width;
    p.header_height = cur.info.height;
    let fc: u64 = cur.info.frame_count;
    p.header_duration_us = ticks_to_us(fc, cur.info.timebase_num, cur.info.timebase_den);
    return pipeline_init_dec_extra(p, cur.info.codec, p.in_buf[0..0], 4);
}

fn pipeline_webm_nal_len(codec: VideoCodec, extra: const u8[:]) -> i32 {
    guard codec == VideoCodec.H264 && extra.len >= 7 else { return 4; }
    guard extra[0] == 1 else { return 4; }
    let len_m1: i32 = extra[4] & 3;
    return len_m1 + 1;
}

fn pipeline_open_webm(p: VideoStreamPipeline&) -> PipelineStatus {
    let cur, st = webm_open_video(p.in_buf[..]);
    if st == DemuxStatus.NeedMoreInput {
        return if p.eof { PipelineStatus.InvalidHeader } else { PipelineStatus.NeedMoreInput };
    }
    if !st.ok() { return PipelineStatus.InvalidHeader; }
    p.webm = cur;
    p.header_width = cur.info.video.width;
    p.header_height = cur.info.video.height;
    p.header_duration_us = cur.info.duration_us;
    let extra = codec_private_slice(cur.info, p.in_buf[..]);
    let nal_len = pipeline_webm_nal_len(cur.info.video.codec, extra);
    return pipeline_init_dec_extra(p, cur.info.video.codec, extra, nal_len);
}

fn pipeline_open_mp4(p: VideoStreamPipeline&) -> PipelineStatus {
    let st = mp4_open_video(p.mp4, p.in_buf[..]);
    if st == DemuxStatus.NeedMoreInput {
        return if p.eof { PipelineStatus.InvalidHeader } else { PipelineStatus.NeedMoreInput };
    }
    if st == DemuxStatus.Corrupted { return PipelineStatus.Corrupted; }
    if !st.ok() { return PipelineStatus.InvalidHeader; }
    p.header_width = p.mp4.info.width;
    p.header_height = p.mp4.info.height;
    p.header_duration_us = p.mp4.info.duration_us;
    let extra = mp4_extra_slice(p.mp4.info, p.in_buf[..]);
    return pipeline_init_dec_extra(p, p.mp4.info.codec, extra, p.mp4.info.nal_len_size);
}

fn pipeline_open_header(p: VideoStreamPipeline&) -> PipelineStatus {
    if p.container == VideoStreamContainer.Auto {
        let kind, d_st = pipeline_detect_container(p.in_buf[..], p.eof);
        if d_st != PipelineStatus.Ok { return d_st; }
        p.container = kind;
    }
    if p.container == VideoStreamContainer.Ivf { return pipeline_open_ivf(p); }
    if p.container == VideoStreamContainer.Webm { return pipeline_open_webm(p); }
    if p.container == VideoStreamContainer.Mp4 { return pipeline_open_mp4(p); }
    if p.container == VideoStreamContainer.AnnexBH264 {
        p.annexb_pos = 0;
        return pipeline_init_dec_extra(p, VideoCodec.H264, p.in_buf[0..0], 4);
    }
    return PipelineStatus.InvalidHeader;
}

fn pipeline_can_continue_end(p: const VideoStreamPipeline&) -> bool {
    guard p.mode == VideoInputMode.Streaming && !p.eof else { return false; }
    if p.container == VideoStreamContainer.Webm { return p.webm.info.segment_unknown; }
    if p.container == VideoStreamContainer.Mp4 { return p.mp4.is_fragmented; }
    return false;
}

fn pipeline_next_pkt(p: VideoStreamPipeline&) -> VideoPacket, DemuxStatus {
    var pkt = VideoPacket { .. };
    var st = DemuxStatus.InvalidHeader;
    if p.container == VideoStreamContainer.Ivf {
        pkt, st = p.ivf.next(p.in_buf[..]);
    } else if p.container == VideoStreamContainer.Webm {
        pkt, st = p.webm.next(p.in_buf[..]);
    } else if p.container == VideoStreamContainer.Mp4 {
        pkt, st = p.mp4.next(p.in_buf[..]);
    } else if p.container == VideoStreamContainer.AnnexBH264 {
        let at_eos = p.eof || p.mode == VideoInputMode.Progressive;
        pkt, st = next_annexb_pkt(p.in_buf[..], p.annexb_pos, at_eos);
    }
    if st == DemuxStatus.End && pipeline_can_continue_end(p) {
        return pkt, DemuxStatus.NeedMoreInput;
    }
    return pkt, st;
}

fn pipeline_maybe_auto_compact(p: VideoStreamPipeline&) {
    if p.mode == VideoInputMode.Streaming && p.auto_compact_threshold > 0 &&
        pipeline_safe_drop(p) >= p.auto_compact_threshold {
        let _ = compact(p);
    }
}

fn pipeline_drain_step(p: VideoStreamPipeline&, out: kometa_video::VideoFrame&) -> bool, PipelineStatus {
    if p.draining_h264 {
        var got = false;
        let err = if p.flushing_eos {
            p.dec.flush_frame(p.work, out, got)
        } else {
            p.dec.drain_frame(p.work, out, got)
        };
        if !kometa_video::ok(err) { return true, pipeline_map_video_err(err); }
        if got { return true, PipelineStatus.FrameReady; }
        p.draining_h264 = false;
        if p.flushing_eos { return true, PipelineStatus.Eos; }
        return false, PipelineStatus.Ok;
    }
    if p.flushing_eos {
        var got = false;
        let err = p.dec.flush_frame(p.work, out, got);
        if !kometa_video::ok(err) { return true, pipeline_map_video_err(err); }
        if got { return true, PipelineStatus.FrameReady; }
        return true, PipelineStatus.Eos;
    }
    return false, PipelineStatus.Ok;
}

fn pipeline_handle_demux_err(p: VideoStreamPipeline&, pst: DemuxStatus) -> bool, PipelineStatus {
    if pst == DemuxStatus.End {
        p.flushing_eos = true;
        return false, PipelineStatus.Ok;
    }
    if pst == DemuxStatus.NeedMoreInput {
        if p.eof { return true, PipelineStatus.Corrupted; }
        pipeline_maybe_auto_compact(p);
        return true, PipelineStatus.NeedMoreInput;
    }
    let err_st = if pst == DemuxStatus.InvalidHeader { PipelineStatus.InvalidHeader } else { PipelineStatus.Corrupted };
    return true, err_st;
}

fn pipeline_decode_pkt(
    p:   VideoStreamPipeline&,
    pkt: const VideoPacket&,
    out: kometa_video::VideoFrame&,
) -> bool, PipelineStatus {
    let use_unpack = p.container == VideoStreamContainer.Webm && webm_needs_unpack(p.webm.info);
    if use_unpack && !webm_unpack_packet(p.webm.info, pkt.slice(p.in_buf[..]), p.unpack_scratch, PIPELINE_MAX_UNPACK_BYTES) {
        return false, PipelineStatus.Corrupted;
    }
    var got = false;
    let pkt_slice: const u8[:] = if use_unpack { p.unpack_scratch[..] } else { pkt.slice(p.in_buf[..]) };
    let derr = p.dec.decode_packet(p.work, pkt_slice, out, got, pkt.pts_us, pkt.duration_us);
    return got, pipeline_map_video_err(derr);
}

fn pipeline_step_once(p: VideoStreamPipeline&, out: kometa_video::VideoFrame&) -> bool, PipelineStatus {
    let handled, dst = pipeline_drain_step(p, out);
    if handled { return true, dst; }
    if !p.header_parsed {
        let hst = pipeline_open_header(p);
        if hst != PipelineStatus.Ok { return true, hst; }
    }
    let pkt, pst = pipeline_next_pkt(p);
    if !pst.ok() { return pipeline_handle_demux_err(p, pst); }
    let got, dec_st = pipeline_decode_pkt(p, pkt, out);
    if dec_st != PipelineStatus.Ok { return true, dec_st; }
    if p.dec.codec == VideoCodec.H264 { p.draining_h264 = true; }
    pipeline_maybe_auto_compact(p);
    if got { return true, PipelineStatus.FrameReady; }
    return false, PipelineStatus.Ok;
}

// Advances container demuxing and decoding until a frame is emitted, input is exhausted, or EOS is reached.
fn decode_step(p: VideoStreamPipeline&, out: kometa_video::VideoFrame&) -> PipelineStatus {
    loop {
        let done, st = pipeline_step_once(p, out);
        if done {
            if st == PipelineStatus.FrameReady && p.seek_preroll_us >= 0 {
                if out.pts_us < p.seek_preroll_us { continue; }
                p.seek_preroll_us = -1;
                p.dec.skip_export_before_us = -1;
            }
            if st == PipelineStatus.Eos {
                p.seek_preroll_us = -1;
                p.dec.skip_export_before_us = -1;
            }
            return st;
        }
    }
}

// Runs `decode_step` and converts any emitted `VideoFrame` into packed RGBA8/BGRA8 pixels.
fn decode_step_rgba8(
    p:          VideoStreamPipeline&,
    frame_tmp:  kometa_video::VideoFrame&,
    rgba_out:   u8[:],
    out_stride: i64                     = 0,
    order:      kometa_video::RgbaOrder = kometa_video::RgbaOrder.Rgba,
) -> PipelineStatus {
    let st = decode_step(p, frame_tmp);
    if st != PipelineStatus.FrameReady { return st; }
    let rerr = kometa_video::to_rgba8(frame_tmp, rgba_out, out_stride, order);
    if !kometa_video::ok(rerr) { return pipeline_map_video_err(rerr); }
    return PipelineStatus.FrameReady;
}

// Opens an in-memory encoded stream (`IVF`, `WebM`/`MKV`, `MP4`/`fMP4`, or H.264 Annex B) and probes its header.
fn open_video_bytes(
    p:         VideoStreamPipeline&,
    raw:       const u8[:],
    container: VideoStreamContainer = VideoStreamContainer.Auto,
) -> PipelineStatus {
    pipeline_init(p, container, VideoInputMode.Progressive);
    feed_bytes(p, raw);
    mark_eos(p);
    if raw.len == 0 { return PipelineStatus.InvalidHeader; }
    return pipeline_open_header(p);
}

// Decodes the next visible frame and writes packed RGBA8/BGRA8 pixels into `rgba_out`, growing it as needed.
fn decode_next_rgba(
    p:         VideoStreamPipeline&,
    frame_tmp: kometa_video::VideoFrame&,
    rgba_out:  u8[>..]&,
    order:     kometa_video::RgbaOrder = kometa_video::RgbaOrder.Rgba,
) -> PipelineStatus {
    let st = decode_step(p, frame_tmp);
    if st != PipelineStatus.FrameReady { return st; }
    let need = frame_tmp.width * frame_tmp.height * 4;
    guard frame_tmp.width > 0 && frame_tmp.height > 0 && need > 0 else {
        return PipelineStatus.Corrupted;
    }
    if rgba_out.len < need {
        rgba_out.resize(need, 0);
    }
    let rerr = kometa_video::to_rgba8(frame_tmp, rgba_out[0..need], 0, order);
    if !kometa_video::ok(rerr) { return pipeline_map_video_err(rerr); }
    return PipelineStatus.FrameReady;
}

// Seeks a progressive in-memory `VideoStreamPipeline` to `target_ms` milliseconds.
fn pipeline_seek_ms(p: VideoStreamPipeline&, target_ms: i64) -> PipelineStatus {
    guard p.header_parsed else { return PipelineStatus.InvalidHeader; }
    let tgt_us: i64 = if target_ms > 0 { target_ms * 1000 } else { 0 };
    p.draining_h264 = false;
    p.flushing_eos = false;
    p.seek_preroll_us = if tgt_us > 0 { tgt_us } else { -1 };
    p.dec.skip_export_before_us = -1;
    if p.container == VideoStreamContainer.Mp4 && !p.mp4.is_fragmented {
        let kidx = mp4_find_seek_sample(p.mp4, tgt_us);
        guard kidx >= 0 else { return PipelineStatus.Corrupted; }
        p.dec.reset(p.work);
        p.mp4.pos = kidx;
        return PipelineStatus.Ok;
    }
    p.header_parsed = false;
    pipeline_reset_cursors(p);
    p.dec.clear(p.work);
    return pipeline_open_header(p);
}
