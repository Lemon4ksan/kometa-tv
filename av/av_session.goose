// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pull-based Sans-IO dual-track A/V session orchestrating kometa_tv video and kometa audio.
namespace kometa_av;

const AV_PROBE_HEAD_WIN: i64 = 65536;
const AV_MP4_MOOV_CAP:   i64 = 33554432;
const AV_WEBM_META_CAP:  i64 = 2097152;
const AV_CUES_META_CAP:  i64 = 1048576;
const AV_VIDEO_IO_WIN:   i64 = 262144;
const AV_VIDEO_IO_CAP:   i64 = 4194304;
const AV_COMPACT_THRESH: i64 = 131072;

// Lifecycle status returned by `AvSession` probe, read, decode, and seek operations.
enum AvStatus {
    Ok,
    NeedRead,
    Ready,
    VideoFrame,
    AudioPcm,
    Eos,
    Error,
}

// Detected media container kind for an active `AvSession`.
enum AvContainer {
    Unknown,
    Mp4,
    Webm,
    Ivf,
    AnnexBH264,
}

enum AvPhase {
    Uninit,
    ProbeHead,
    ProbeMp4Scan,
    ProbeMp4LoadMoov,
    ProbeWebmHeader,
    ProbeAudio,
    Streaming,
    Error,
}

enum AvNeedOwner {
    None,
    VideoMeta,
    AudioProbe,
    VideoIo,
    AudioIo,
}

// Byte-range read request emitted by `AvSession` when more container or packet data is needed.
struct AvNeed {
    offset:    i64  = 0,
    min_bytes: i64  = 0,
    max_bytes: i64  = 0,
    required:  bool = false,
}

// Summary metadata for the opened video and optional audio tracks.
struct AvMediaInfo {
    container:   AvContainer               = AvContainer.Unknown,
    video_codec: kometa_tv::VideoCodec     = kometa_tv::VideoCodec.Unknown,
    audio_codec: kometa_codec::AudioFormat = kometa_codec::AudioFormat.Unknown,
    width:       i64                       = 0,
    height:      i64                       = 0,
    duration_us: i64                       = 0,
    has_video:   bool                      = false,
    has_audio:   bool                      = false,
    sample_rate: u32                       = 0,
    channels:    u8                        = 0,
    seekable:    bool                      = false,
}

// Caller-owned codec, frame, and audio source workspaces passed into `AvSession` calls.
struct AvWork {
    frame:     kometa_video::VideoFrame&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
}

// Stateful pull-based Sans-IO A/V demux/decode session coordinating video and optional audio.
root struct AvSession {
    phase:                  AvPhase                    = AvPhase.Uninit,
    need_owner:             AvNeedOwner                = AvNeedOwner.None,
    file_size:              i64                        = 0,
    downmix_stereo:         bool                       = true,
    probe_audio:            bool                       = true,
    may_have_audio:         bool                       = false,
    ready:                  bool                       = false,
    info:                   AvMediaInfo                = AvMediaInfo { .. },
    need:                   AvNeed                     = AvNeed { .. },
    clock:                  AvClock                    = AvClock { .. },
    dec:                    kometa_tv::VideoDecoder    = kometa_tv::VideoDecoder { .. },
    mp4:                    kometa_tv::Mp4VideoCursor  = kometa_tv::Mp4VideoCursor { .. },
    webm:                   kometa_tv::WebmVideoCursor = kometa_tv::WebmVideoCursor { .. },
    ivf:                    kometa_tv::IvfCursor       = kometa_tv::IvfCursor { .. },
    annexb_pos:             i64                        = 0,
    video_meta_buf:         u8[>..]                    = [],
    video_io_buf:           u8[>..]                    = [],
    video_io_start:         i64                        = 0,
    video_eos:              bool                       = false,
    video_flushing:         bool                       = false,
    video_draining:         bool                       = false,
    video_error:            bool                       = false,
    video_err:              kometa_video::VideoError   = kometa_video::VideoError.Ok,
    audio_eos:              bool                       = true,
    seek_preroll_us:        i64                        = -1,
    has_preroll_last:       bool                       = false,
    cur_gop_kidx:           i64                        = -1,
    last_video_pts_us:      i64                        = -1,
    mp4_moov_off:           i64                        = 0,
    mp4_moov_len:           i64                        = 0,
    webm_first_cluster_off: i64                        = 0,
    webm_seg_end:           i64                        = -1,
    webm_seg_unknown:       bool                       = false,
    webm_seg_data_start:    i64                        = 0,
    webm_cues_buf:          u8[>..]                    = [],
    webm_cues_loaded:       bool                       = false,
}

fn av_clamp_i64(v: i64, lo: i64, hi: i64) -> i64 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn av_fail(s: AvSession&) -> AvStatus {
    s.phase = AvPhase.Error;
    s.need_owner = AvNeedOwner.None;
    s.need = AvNeed { .. };
    return AvStatus.Error;
}

fn av_fail_video(s: AvSession&, err: kometa_video::VideoError) -> AvStatus {
    s.video_error = true;
    s.video_err = err;
    s.video_eos = true;
    s.video_draining = false;
    s.video_flushing = false;
    s.cur_gop_kidx = -1;
    s.last_video_pts_us = -1;
    if s.need_owner == AvNeedOwner.VideoIo {
        s.need_owner = AvNeedOwner.None;
        s.need = AvNeed { .. };
    }
    s.phase = AvPhase.Streaming;
    s.ready = true;
    return AvStatus.Error;
}

fn av_clear_need(s: AvSession&) {
    s.need_owner = AvNeedOwner.None;
    s.need = AvNeed { .. };
}

fn av_set_need(s: AvSession&, owner: AvNeedOwner, offset: i64, min_b: i64, max_b: i64) -> AvStatus {
    guard offset >= 0 && offset < s.file_size else { return av_fail(s); }
    let avail = s.file_size - offset;
    let cmax = av_clamp_i64(max_b, 1, avail);
    let cmin = av_clamp_i64(min_b, 1, cmax);
    s.need_owner = owner;
    s.need = AvNeed {
        offset:    offset,
        min_bytes: cmin,
        max_bytes: cmax,
        required:  true,
    };
    return AvStatus.NeedRead;
}

fn av_copy_audio_need(s: AvSession&, ds: const kometa::DeckSource&, owner: AvNeedOwner) -> AvStatus {
    let nd = ds.need();
    s.need_owner = owner;
    s.need = AvNeed {
        offset:    nd.offset,
        min_bytes: nd.min_bytes,
        max_bytes: nd.max_bytes,
        required:  nd.required,
    };
    return AvStatus.NeedRead;
}

// Returns the active `AvNeed` byte range when an operation returns `AvStatus.NeedRead`.
fn av_need(s: const AvSession&) -> AvNeed {
    return s.need;
}

// Returns probed container, codec, geometry, duration, and audio summary metadata.
fn av_info(s: const AvSession&) -> AvMediaInfo {
    return s.info;
}

// Returns whether the container probe detected a potentially decodable audio track.
fn av_may_have_audio(s: const AvSession&) -> bool {
    return s.may_have_audio;
}

// Returns whether the video track entered an isolated error state and its `VideoError`.
fn av_video_error(s: const AvSession&) -> bool, kometa_video::VideoError {
    return s.video_error, s.video_err;
}

fn av_reset_video_cursors(s: AvSession&, vid: kometa_tv::VideoCodecWork&) {
    s.dec.reset(vid);
    s.dec.codec = kometa_tv::VideoCodec.Unknown;
    s.dec.initialized = false;
    s.dec.extradata_applied = false;
    s.dec.extradata.clear();
    s.mp4 = kometa_tv::Mp4VideoCursor { .. };
    s.webm = kometa_tv::WebmVideoCursor { .. };
    s.ivf = kometa_tv::IvfCursor { .. };
    s.annexb_pos = 0;
    s.video_meta_buf.clear();
    s.video_io_buf.clear();
    s.webm_cues_buf.clear();
    s.video_io_start = 0;
    s.mp4_moov_off = 0;
    s.mp4_moov_len = 0;
    s.webm_first_cluster_off = 0;
    s.webm_seg_end = -1;
    s.webm_seg_unknown = false;
    s.webm_seg_data_start = 0;
    s.webm_cues_loaded = false;
}

fn av_reset_cursors(s: AvSession&, vid: kometa_tv::VideoCodecWork&, work: AvWork&) {
    av_reset_video_cursors(s, vid);
    work.audio_dec.reset();
}

fn av_reset_session_fields(
    s:              AvSession&,
    file_size:      i64,
    downmix_stereo: bool,
    probe_audio:    bool,
) -> AvStatus {
    s.file_size = file_size;
    s.downmix_stereo = downmix_stereo;
    s.probe_audio = probe_audio;
    s.may_have_audio = false;
    s.ready = false;
    s.info = AvMediaInfo { .. };
    s.video_eos = false;
    s.video_flushing = false;
    s.video_draining = false;
    s.video_error = false;
    s.video_err = kometa_video::VideoError.Ok;
    s.audio_eos = true;
    s.seek_preroll_us = -1;
    s.has_preroll_last = false;
    s.cur_gop_kidx = -1;
    s.last_video_pts_us = -1;
    av_clock_init(s.clock, false, 0);
    guard file_size > 0 else { return av_fail(s); }
    s.phase = AvPhase.ProbeHead;
    let min_b = if file_size < 4 { file_size } else { 4 };
    return av_set_need(s, AvNeedOwner.VideoMeta, 0, min_b, AV_PROBE_HEAD_WIN);
}

// Resets `s` and initiates container probing over a random-access stream of `file_size` bytes.
fn av_reset(
    s:              AvSession&,
    vid:            kometa_tv::VideoCodecWork&,
    work:           AvWork&,
    file_size:      i64,
    downmix_stereo: bool = true,
) -> AvStatus {
    av_reset_cursors(s, vid, work);
    return av_reset_session_fields(s, file_size, downmix_stereo, true);
}

// Resets `s` for video-only container probing and decoding without touching audio decoders.
fn av_reset_video(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    file_size: i64,
) -> AvStatus {
    av_reset_video_cursors(s, vid);
    return av_reset_session_fields(s, file_size, true, false);
}

fn av_mark_video_only_ready(s: AvSession&) -> AvStatus {
    s.info.has_audio = false;
    s.info.audio_codec = kometa_codec::AudioFormat.Unknown;
    s.info.sample_rate = 0;
    s.info.channels = 0;
    s.audio_eos = true;
    av_clock_init(s.clock, false, 0);
    s.phase = AvPhase.Streaming;
    s.ready = true;
    av_clear_need(s);
    return AvStatus.Ready;
}

fn av_start_audio_probe(s: AvSession&, work: AvWork&) -> AvStatus {
    s.phase = AvPhase.ProbeAudio;
    work.audio_ds.reset(s.file_size, s.downmix_stereo);
    return av_copy_audio_need(s, work.audio_ds, AvNeedOwner.AudioProbe);
}

fn av_copy_cues_slice(dst: u8[>..]&, src: const u8[:], cs_s: i64, cs_e: i64) -> bool {
    guard cs_s >= 0 && cs_e <= src.len && cs_e > cs_s && cs_e - cs_s <= AV_CUES_META_CAP else {
        return false;
    }
    dst.clear();
    for i in cs_s..cs_e {
        dst.push(src[i]);
    }
    return true;
}

fn av_finish_audio_probe(s: AvSession&, work: AvWork&) -> AvStatus {
    let dinfo = work.audio_ds.info();
    s.info.has_audio = true;
    s.info.audio_codec = dinfo.format;
    s.info.sample_rate = dinfo.sample_rate;
    s.info.channels = dinfo.channels;
    if s.info.duration_us <= 0 && dinfo.duration_ms > 0 {
        s.info.duration_us = (dinfo.duration_ms as! i64) * 1000;
    }
    if s.info.container == AvContainer.Webm && work.audio_ds.webm_cues_in_meta.len() > 0 {
        let cs_s = work.audio_ds.webm_cues_in_meta.start;
        let cs_e = work.audio_ds.webm_cues_in_meta.end;
        if av_copy_cues_slice(s.webm_cues_buf, work.audio_ds.meta_buf[..], cs_s, cs_e) {
            s.webm_cues_loaded = true;
            s.webm_seg_data_start = work.audio_ds.webm_info.segment_data_start;
        }
    }
    s.audio_eos = false;
    av_clock_init(s.clock, true, dinfo.sample_rate);
    s.phase = AvPhase.Streaming;
    s.ready = true;
    av_clear_need(s);
    return AvStatus.Ready;
}

fn av_be_u32(src: const u8[:], off: i64) -> u32 {
    guard off >= 0 && off + 4 <= src.len else { return 0; }
    let b0: u32 = src[off];
    let b1: u32 = src[off + 1];
    let b2: u32 = src[off + 2];
    let b3: u32 = src[off + 3];
    return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
}

fn av_be_u64(src: const u8[:], off: i64) -> u64 {
    let hi: u64 = av_be_u32(src, off);
    let lo: u64 = av_be_u32(src, off + 4);
    return (hi << 32) | lo;
}

fn av_mp4_peek_box_hdr(src: const u8[:], off: i64, avail: i64) -> u32, i64, bool, bool {
    if off < 0 || off + 8 > src.len { return 0, 0, true, false; }
    let sz32 = av_be_u32(src, off);
    let btype = av_be_u32(src, off + 4);
    var hdr_sz: i64 = 8;
    var box_sz: u64 = sz32;
    if sz32 == 1 {
        if off + 16 > src.len { return 0, 0, true, false; }
        box_sz = av_be_u64(src, off + 8);
        hdr_sz = 16;
    } else if sz32 == 0 {
        guard avail >= 0 else { return 0, 0, false, false; }
        box_sz = avail as! u64;
    }
    let hdr_u = hdr_sz as! u64;
    guard box_sz >= hdr_u && box_sz <= 0x7FFF_FFFF_FFFF_FFFF else { return 0, 0, false, false; }
    let b_i64 = box_sz as! i64;
    guard b_i64 <= avail else { return 0, 0, false, false; }
    return btype, b_i64, false, true;
}

fn av_init_video_dec_with_extra(
    s:            AvSession&,
    vid:          kometa_tv::VideoCodecWork&,
    codec:        kometa_tv::VideoCodec,
    extra:        const u8[:],
    nal_len_size: i32,
) -> bool {
    let ierr = kometa_tv::video_decoder_init(s.dec, vid, codec);
    guard kometa_video::ok(ierr) else { return false; }
    let xerr = s.dec.set_extradata(vid, extra, nal_len_size);
    return kometa_video::ok(xerr);
}

fn av_finish_mp4_video_init_only(s: AvSession&, vid: kometa_tv::VideoCodecWork&) -> AvStatus {
    let st = kometa_tv::mp4_open_video_moov_at(s.mp4, s.video_meta_buf[..], s.mp4_moov_off);
    guard st.ok() else { return av_fail(s); }
    let extra = kometa_tv::mp4_extra_slice(s.mp4.info, s.video_meta_buf[..]);
    guard av_init_video_dec_with_extra(s, vid, s.mp4.info.codec, extra, s.mp4.info.nal_len_size) else {
        return av_fail(s);
    }

    s.info.container = AvContainer.Mp4;
    s.info.video_codec = s.mp4.info.codec;
    s.info.width = s.mp4.info.width;
    s.info.height = s.mp4.info.height;
    s.info.duration_us = s.mp4.info.duration_us;
    s.info.has_video = true;
    s.info.seekable = !s.mp4.is_fragmented && s.mp4.samples.len > 0;
    if s.mp4.is_fragmented {
        s.video_io_start = s.mp4.moof_scan_pos;
        s.mp4.moof_scan_pos = 0;
    }

    var check_audio = s.video_meta_buf.len > 524288;
    if !check_audio {
        let minfo, mst = kometa::mp4_parse(s.video_meta_buf[..]);
        check_audio = mst.ok() && minfo.audio.found && !minfo.audio.is_encrypted;
    }
    s.may_have_audio = check_audio;
    s.video_meta_buf.clear();
    if s.probe_audio && check_audio {
        s.phase = AvPhase.ProbeAudio;
        av_clear_need(s);
        return AvStatus.Ok;
    }
    return av_mark_video_only_ready(s);
}

fn av_mp4_found_moov(s: AvSession&, vid: kometa_tv::VideoCodecWork&, cursor: i64, box_sz: i64) -> AvStatus {
    guard box_sz <= AV_MP4_MOOV_CAP else { return av_fail(s); }
    s.mp4_moov_off = s.video_io_start + cursor;
    s.mp4_moov_len = box_sz;
    let avail = s.video_io_buf.len - cursor;
    let take = if box_sz < avail { box_sz } else { avail };
    s.video_meta_buf.clear();
    s.video_meta_buf.append(s.video_io_buf[cursor..cursor + take]);
    s.video_io_buf.clear();
    s.video_io_start = 0;
    if s.video_meta_buf.len == box_sz {
        return av_finish_mp4_video_init_only(s, vid);
    }
    s.phase = AvPhase.ProbeMp4LoadMoov;
    let rem = box_sz - s.video_meta_buf.len;
    return av_set_need(s, AvNeedOwner.VideoMeta, s.mp4_moov_off + s.video_meta_buf.len, 1, rem);
}

fn av_probe_mp4_scan_need_hdr(s: AvSession&, cursor: i64) -> AvStatus {
    if cursor > 0 && cursor <= s.video_io_buf.len {
        let rem = s.video_io_buf.len - cursor;
        for i in rem {
            s.video_io_buf[i] = s.video_io_buf[cursor + i];
        }
        s.video_io_buf.resize(rem);
        s.video_io_start += cursor;
    }
    let next_off = s.video_io_start + s.video_io_buf.len;
    guard next_off < s.file_size else { return av_fail(s); }
    let need_min = 16 - s.video_io_buf.len;
    let min_b = if need_min > 0 { need_min } else { 1 };
    return av_set_need(s, AvNeedOwner.VideoMeta, next_off, min_b, AV_PROBE_HEAD_WIN);
}

fn av_probe_mp4_scan_buf(s: AvSession&, vid: kometa_tv::VideoCodecWork&) -> AvStatus {
    var cursor: i64 = 0;
    loop {
        let cur_file_off = s.video_io_start + cursor;
        let avail = s.file_size - cur_file_off;
        let btype, box_sz, need_more, ok = av_mp4_peek_box_hdr(s.video_io_buf[..], cursor, avail);
        if need_more {
            return av_probe_mp4_scan_need_hdr(s, cursor);
        }
        guard ok else { return av_fail(s); }
        if btype == kometa_tv::MP4_BOX_MOOV {
            return av_mp4_found_moov(s, vid, cursor, box_sz);
        }
        if cursor + box_sz <= s.video_io_buf.len {
            cursor += box_sz;
            continue;
        }
        let next_off = cur_file_off + box_sz;
        guard next_off < s.file_size else { return av_fail(s); }
        s.video_io_buf.clear();
        s.video_io_start = next_off;
        return av_set_need(s, AvNeedOwner.VideoMeta, next_off, 16, AV_PROBE_HEAD_WIN);
    }
}

fn av_probe_mp4_load_moov_step(
    s:           AvSession&,
    vid:         kometa_tv::VideoCodecWork&,
    file_offset: i64,
    data:        const u8[:],
) -> AvStatus {
    guard file_offset == s.mp4_moov_off + s.video_meta_buf.len else { return av_fail(s); }
    let need_n = s.mp4_moov_len - s.video_meta_buf.len;
    let take = if data.len < need_n { data.len } else { need_n };
    guard take > 0 else { return av_fail(s); }
    s.video_meta_buf.append(data[..take]);
    if s.video_meta_buf.len < s.mp4_moov_len {
        let rem = s.mp4_moov_len - s.video_meta_buf.len;
        return av_set_need(s, AvNeedOwner.VideoMeta, s.mp4_moov_off + s.video_meta_buf.len, 1, rem);
    }
    return av_finish_mp4_video_init_only(s, vid);
}

fn av_webm_init_video_state(s: AvSession&, cur: const kometa_tv::WebmVideoCursor&) {
    s.webm = cur;
    s.info.container = AvContainer.Webm;
    s.info.video_codec = cur.info.video.codec;
    s.info.width = cur.info.video.width;
    s.info.height = cur.info.video.height;
    s.info.duration_us = cur.info.duration_us;
    s.info.has_video = true;
    s.info.seekable = true;

    var first_cl: i64 = 0;
    if cur.info.first_cluster_offset >= 0 {
        first_cl = cur.info.first_cluster_offset;
    } else if cur.info.scan_pos >= 0 {
        first_cl = cur.info.scan_pos;
    }
    s.webm_first_cluster_off = first_cl;
    s.webm_seg_end = cur.info.segment_end;
    s.webm_seg_unknown = cur.info.segment_unknown;
    s.webm_seg_data_start = first_cl;

    s.video_io_buf.clear();
    if first_cl >= 0 && first_cl < s.video_meta_buf.len {
        s.video_io_buf.append(s.video_meta_buf[first_cl..s.video_meta_buf.len]);
    }
    s.video_io_start = first_cl;
    kometa_tv::webm_reset_at_window(s.webm, first_cl, first_cl, s.webm_seg_end, s.webm_seg_unknown);
}

fn av_webm_extract_meta_cues(s: AvSession&) -> bool {
    let winfo, wst = kometa::webm_parse(s.video_meta_buf[..]);
    guard wst.ok() else { return false; }
    s.webm_seg_data_start = winfo.segment_data_start;
    if winfo.has_cues && winfo.cues_span.len() > 0 {
        let cs_s = winfo.cues_span.start;
        let cs_e = winfo.cues_span.end;
        if av_copy_cues_slice(s.webm_cues_buf, s.video_meta_buf[..], cs_s, cs_e) {
            s.webm_cues_loaded = true;
        }
    }
    return winfo.audio.found;
}

fn av_probe_webm_header_step(s: AvSession&, vid: kometa_tv::VideoCodecWork&) -> AvStatus {
    let cur, st = kometa_tv::webm_open_video(s.video_meta_buf[..]);
    if st == kometa_tv::DemuxStatus.NeedMoreInput {
        let cap = if s.file_size < AV_WEBM_META_CAP { s.file_size } else { AV_WEBM_META_CAP };
        if s.video_meta_buf.len < cap {
            return av_set_need(s, AvNeedOwner.VideoMeta, s.video_meta_buf.len, 1, AV_PROBE_HEAD_WIN);
        }
        return av_fail(s);
    }
    guard st.ok() else { return av_fail(s); }
    let extra = kometa_tv::codec_private_slice(cur.info, s.video_meta_buf[..]);
    guard av_init_video_dec_with_extra(s, vid, cur.info.video.codec, extra, 4) else {
        return av_fail(s);
    }
    av_webm_init_video_state(s, cur);
    let has_aud = av_webm_extract_meta_cues(s);
    s.may_have_audio = has_aud;
    s.video_meta_buf.clear();
    if s.probe_audio && has_aud {
        s.phase = AvPhase.ProbeAudio;
        av_clear_need(s);
        return AvStatus.Ok;
    }
    return av_mark_video_only_ready(s);
}

fn av_probe_ivf_step(s: AvSession&, vid: kometa_tv::VideoCodecWork&) -> AvStatus {
    let cur, st = kometa_tv::ivf_open(s.video_meta_buf[..]);
    if st == kometa_tv::DemuxStatus.NeedMoreInput {
        let cap = if s.file_size < 4096 { s.file_size } else { 4096 };
        if s.video_meta_buf.len < cap {
            return av_set_need(s, AvNeedOwner.VideoMeta, s.video_meta_buf.len, 1, cap - s.video_meta_buf.len);
        }
        return av_fail(s);
    }
    guard st.ok() else { return av_fail(s); }
    guard av_init_video_dec_with_extra(s, vid, cur.info.codec, s.video_meta_buf[0..0], 4) else {
        return av_fail(s);
    }

    s.ivf = cur;
    s.info.container = AvContainer.Ivf;
    s.info.video_codec = cur.info.codec;
    s.info.width = cur.info.width;
    s.info.height = cur.info.height;
    let fc: u64 = cur.info.frame_count;
    s.info.duration_us = kometa_tv::ticks_to_us(fc, cur.info.timebase_num, cur.info.timebase_den);
    s.info.has_video = true;
    s.info.seekable = false;

    let hdr_b = cur.info.header_bytes;
    s.video_io_buf.clear();
    if hdr_b >= 0 && hdr_b < s.video_meta_buf.len {
        s.video_io_buf.append(s.video_meta_buf[hdr_b..s.video_meta_buf.len]);
    }
    s.video_io_start = hdr_b;
    s.ivf.pos = 0;
    s.video_meta_buf.clear();
    return av_mark_video_only_ready(s);
}

fn av_looks_like_mp4_hdr(src: const u8[:]) -> bool {
    if kometa_tv::mp4_probe(src) { return true; }
    guard src.len >= 8 else { return false; }
    let tag = src[4..8];
    return tag == "ftyp" || tag == "styp" || tag == "moov" || tag == "moof"
        || tag == "free" || tag == "skip" || tag == "wide" || tag == "mdat";
}

fn av_looks_like_annexb(src: const u8[:]) -> bool {
    if src.len >= 3 && src[0] == 0 && src[1] == 0 && src[2] == 1 { return true; }
    return src.len >= 4 && src[0] == 0 && src[1] == 0 && src[2] == 0 && src[3] == 1;
}

fn av_probe_annexb_step(s: AvSession&, vid: kometa_tv::VideoCodecWork&) -> AvStatus {
    guard av_init_video_dec_with_extra(s, vid, kometa_tv::VideoCodec.H264, s.video_meta_buf[0..0], 4) else {
        return av_fail(s);
    }
    s.info.container = AvContainer.AnnexBH264;
    s.info.video_codec = kometa_tv::VideoCodec.H264;
    s.info.has_video = true;
    s.info.seekable = false;
    s.video_io_buf.clear();
    s.video_io_buf.append(s.video_meta_buf[..]);
    s.video_io_start = 0;
    s.annexb_pos = 0;
    s.video_meta_buf.clear();
    return av_mark_video_only_ready(s);
}

fn av_probe_head_step(s: AvSession&, vid: kometa_tv::VideoCodecWork&) -> AvStatus {
    if kometa_tv::ivf_probe(s.video_meta_buf[..]) { return av_probe_ivf_step(s, vid); }
    if kometa_tv::webm_probe(s.video_meta_buf[..]) {
        s.phase = AvPhase.ProbeWebmHeader;
        return av_probe_webm_header_step(s, vid);
    }
    if av_looks_like_mp4_hdr(s.video_meta_buf[..]) {
        s.video_io_buf.clear();
        s.video_io_buf.append(s.video_meta_buf[..]);
        s.video_io_start = 0;
        s.video_meta_buf.clear();
        s.phase = AvPhase.ProbeMp4Scan;
        return av_probe_mp4_scan_buf(s, vid);
    }
    let head_len = s.video_meta_buf.len;
    if head_len < 8 && head_len < s.file_size && !av_looks_like_annexb(s.video_meta_buf[..]) {
        return av_set_need(s, AvNeedOwner.VideoMeta, head_len, 8 - head_len, AV_PROBE_HEAD_WIN);
    }
    if av_looks_like_annexb(s.video_meta_buf[..]) { return av_probe_annexb_step(s, vid); }
    return av_fail(s);
}

fn av_handle_audio_probe_step(s: AvSession&, work: AvWork&, file_offset: i64, data: const u8[:]) -> AvStatus {
    let dst = work.audio_ds.feed_read(work.audio_dec, file_offset, data);
    if dst == kometa::DeckSourceStatus.NeedRead {
        return av_copy_audio_need(s, work.audio_ds, AvNeedOwner.AudioProbe);
    }
    if dst == kometa::DeckSourceStatus.Ready {
        return av_finish_audio_probe(s, work);
    }
    if work.audio_ds.mp4_no_audio || work.audio_ds.reject_reason == kometa::Mp4RejectReason.UnsupportedCodec {
        return av_mark_video_only_ready(s);
    }
    return av_fail(s);
}

fn av_feed_video_meta_only(
    s:           AvSession&,
    vid:         kometa_tv::VideoCodecWork&,
    file_offset: i64,
    data:        const u8[:],
) -> AvStatus {
    if s.phase == AvPhase.ProbeMp4LoadMoov {
        return av_probe_mp4_load_moov_step(s, vid, file_offset, data);
    }
    if s.phase == AvPhase.ProbeMp4Scan {
        guard file_offset == s.video_io_start + s.video_io_buf.len else { return av_fail(s); }
        s.video_io_buf.append(data);
        return av_probe_mp4_scan_buf(s, vid);
    }
    guard file_offset == s.video_meta_buf.len else { return av_fail(s); }
    s.video_meta_buf.append(data);
    if s.phase == AvPhase.ProbeWebmHeader { return av_probe_webm_header_step(s, vid); }
    if s.phase == AvPhase.ProbeHead { return av_probe_head_step(s, vid); }
    return av_fail(s);
}

fn av_feed_video_io(s: AvSession&, file_offset: i64, data: const u8[:]) -> AvStatus {
    let cur_end = s.video_io_start + s.video_io_buf.len;
    let can_append = file_offset == cur_end &&
        (s.info.container != AvContainer.Mp4 || s.mp4.is_fragmented || s.video_io_buf.len + data.len <= AV_VIDEO_IO_CAP);
    if can_append {
        s.video_io_buf.append(data);
    } else {
        s.video_io_buf.clear();
        s.video_io_start = file_offset;
        s.video_io_buf.append(data);
    }
    av_clear_need(s);
    return AvStatus.Ok;
}

fn av_feed_audio_io(s: AvSession&, work: AvWork&, file_offset: i64, data: const u8[:]) -> AvStatus {
    let dst = work.audio_ds.feed_read(work.audio_dec, file_offset, data);
    if dst == kometa::DeckSourceStatus.NeedRead {
        return av_copy_audio_need(s, work.audio_ds, AvNeedOwner.AudioIo);
    }
    if dst == kometa::DeckSourceStatus.Eos {
        s.audio_eos = true;
        av_clear_need(s);
        return AvStatus.Ok;
    }
    if dst == kometa::DeckSourceStatus.Ready {
        av_clear_need(s);
        return AvStatus.Ok;
    }
    return av_fail(s);
}

fn av_validate_feed_read(s: const AvSession&, file_offset: i64, data: const u8[:]) -> bool {
    return s.need.required && file_offset == s.need.offset && data.len > 0
        && file_offset >= 0 && file_offset <= s.file_size - data.len;
}

// Supplies a byte range fulfilling `av_need(s)` for video-only probing and streaming.
fn av_feed_video_read(
    s:           AvSession&,
    vid:         kometa_tv::VideoCodecWork&,
    file_offset: i64,
    data:        const u8[:],
) -> AvStatus {
    guard av_validate_feed_read(s, file_offset, data) else { return av_fail(s); }
    match s.need_owner {
        VideoMeta => {
            let st = av_feed_video_meta_only(s, vid, file_offset, data);
            if s.phase == AvPhase.ProbeAudio { return av_fail(s); }
            return st;
        },
        VideoIo => { return av_feed_video_io(s, file_offset, data); },
        _ => { return av_fail(s); },
    }
}

// Supplies a byte range fulfilling `av_need(s)` and advances probing, streaming, or seek state.
fn av_feed_read(
    s:           AvSession&,
    vid:         kometa_tv::VideoCodecWork&,
    work:        AvWork&,
    file_offset: i64,
    data:        const u8[:],
) -> AvStatus {
    guard av_validate_feed_read(s, file_offset, data) else { return av_fail(s); }
    match s.need_owner {
        VideoMeta => {
            let st = av_feed_video_meta_only(s, vid, file_offset, data);
            if s.phase == AvPhase.ProbeAudio && st == AvStatus.Ok {
                return av_start_audio_probe(s, work);
            }
            return st;
        },
        AudioProbe => { return av_handle_audio_probe_step(s, work, file_offset, data); },
        VideoIo => { return av_feed_video_io(s, file_offset, data); },
        AudioIo => { return av_feed_audio_io(s, work, file_offset, data); },
        None => { return av_fail(s); },
    }
}

fn av_streaming_safe_drop(s: const AvSession&) -> i64 {
    var drop: i64 = 0;
    if s.info.container == AvContainer.Ivf {
        drop = s.ivf.pos;
    } else if s.info.container == AvContainer.Webm {
        drop = s.webm.safe_drop_offset();
    } else if s.info.container == AvContainer.Mp4 && s.mp4.is_fragmented {
        drop = s.mp4.safe_drop_offset(s.video_io_buf.len);
    } else if s.info.container == AvContainer.AnnexBH264 {
        drop = s.annexb_pos;
    }
    if drop <= 0 { return 0; }
    if drop > s.video_io_buf.len { return s.video_io_buf.len; }
    return drop;
}

fn av_compact_streaming(s: AvSession&, min_drop: i64) {
    let drop = av_streaming_safe_drop(s);
    guard drop > 0 && drop >= min_drop else { return; }
    let rem = s.video_io_buf.len - drop;
    for i in rem {
        s.video_io_buf[i] = s.video_io_buf[drop + i];
    }
    s.video_io_start += drop;
    if s.info.container == AvContainer.Ivf {
        s.ivf.rebase(drop);
    } else if s.info.container == AvContainer.Webm {
        s.webm.rebase(drop);
    } else if s.info.container == AvContainer.Mp4 {
        s.mp4.rebase(drop);
    } else if s.info.container == AvContainer.AnnexBH264 {
        s.annexb_pos -= drop;
        if s.annexb_pos < 0 { s.annexb_pos = 0; }
    }
    s.video_io_buf.resize(rem);
}

fn av_next_annexb_pkt(s: AvSession&) -> kometa_tv::VideoPacket, kometa_tv::DemuxStatus {
    let saved = s.annexb_pos;
    let start, nlen, has = kometa_video::h264_next_annexb_nal(s.video_io_buf[..], s.annexb_pos);
    let at_eos = s.video_io_start + s.video_io_buf.len >= s.file_size;
    if !has {
        if at_eos { return kometa_tv::VideoPacket { .. }, kometa_tv::DemuxStatus.End; }
        s.annexb_pos = if s.video_io_buf.len > saved + 3 { s.video_io_buf.len - 3 } else { saved };
        return kometa_tv::VideoPacket { .. }, kometa_tv::DemuxStatus.NeedMoreInput;
    }
    if s.annexb_pos >= s.video_io_buf.len && !at_eos {
        s.annexb_pos = saved;
        return kometa_tv::VideoPacket { .. }, kometa_tv::DemuxStatus.NeedMoreInput;
    }
    var sc_off = start;
    if start >= 4 && s.video_io_buf[start - 4] == 0 {
        sc_off = start - 4;
    } else if start >= 3 {
        sc_off = start - 3;
    }
    return kometa_tv::VideoPacket {
        data_off:    sc_off,
        data_len:    start + nlen - sc_off,
        pts_us:      0,
        dts_us:      0,
        duration_us: 0,
        keyframe:    false,
    }, kometa_tv::DemuxStatus.Ok;
}

fn av_can_continue_end(s: const AvSession&) -> bool {
    guard s.video_io_start + s.video_io_buf.len < s.file_size else { return false; }
    if s.info.container == AvContainer.Ivf { return true; }
    if s.info.container == AvContainer.Webm { return s.webm.info.segment_unknown; }
    if s.info.container == AvContainer.Mp4 { return s.mp4.is_fragmented; }
    return false;
}

fn av_next_streaming_pkt(s: AvSession&) -> kometa_tv::VideoPacket, kometa_tv::DemuxStatus {
    var pkt = kometa_tv::VideoPacket { .. };
    var st = kometa_tv::DemuxStatus.InvalidHeader;
    if s.info.container == AvContainer.Ivf {
        pkt, st = s.ivf.next(s.video_io_buf[..]);
    } else if s.info.container == AvContainer.Webm {
        pkt, st = s.webm.next(s.video_io_buf[..]);
    } else if s.info.container == AvContainer.Mp4 {
        pkt, st = s.mp4.next(s.video_io_buf[..]);
    } else if s.info.container == AvContainer.AnnexBH264 {
        pkt, st = av_next_annexb_pkt(s);
    }
    if st == kometa_tv::DemuxStatus.End && av_can_continue_end(s) {
        return pkt, kometa_tv::DemuxStatus.NeedMoreInput;
    }
    return pkt, st;
}

fn av_slice_range(buf: const u8[:], off: i64, len: i64) -> const u8[:] {
    return buf[off..off + len];
}

fn av_handle_decoded_frame(s: AvSession&, frm: const kometa_video::VideoFrame&) -> bool, AvStatus {
    if s.seek_preroll_us >= 0 && frm.pts_us < s.seek_preroll_us {
        s.has_preroll_last = true;
        return false, AvStatus.Ok;
    }
    s.seek_preroll_us = -1;
    s.has_preroll_last = false;
    s.last_video_pts_us = frm.pts_us;
    return true, AvStatus.VideoFrame;
}

fn av_finish_flush_eos(s: AvSession&, frm: const kometa_video::VideoFrame&) -> bool, AvStatus {
    s.video_eos = true;
    if s.has_preroll_last {
        s.seek_preroll_us = -1;
        s.has_preroll_last = false;
        if frm.width > 0 { s.last_video_pts_us = frm.pts_us; }
        return true, AvStatus.VideoFrame;
    }
    return true, AvStatus.Eos;
}

fn av_drain_or_flush_step(
    s:   AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    frm: kometa_video::VideoFrame&,
) -> bool, AvStatus {
    if s.video_draining {
        var got = false;
        let err = if s.video_flushing {
            s.dec.flush_frame(vid, frm, got)
        } else {
            s.dec.drain_frame(vid, frm, got)
        };
        guard kometa_video::ok(err) else { return true, av_fail_video(s, err); }
        if got { return av_handle_decoded_frame(s, frm); }
        s.video_draining = false;
        if s.video_flushing { return av_finish_flush_eos(s, frm); }
        return false, AvStatus.Ok;
    }
    if s.video_flushing {
        var got = false;
        let err = s.dec.flush_frame(vid, frm, got);
        guard kometa_video::ok(err) else { return true, av_fail_video(s, err); }
        if got { return av_handle_decoded_frame(s, frm); }
        return av_finish_flush_eos(s, frm);
    }
    return false, AvStatus.Ok;
}

fn av_request_mp4_pkt_io(s: AvSession&, pkt: kometa_tv::VideoPacket, win_end: i64) -> AvStatus {
    if pkt.data_off == s.video_io_start && pkt.data_len > s.video_io_buf.len {
        let rem_need = pkt.data_off + pkt.data_len - win_end;
        let want = if rem_need > AV_VIDEO_IO_WIN { rem_need } else { AV_VIDEO_IO_WIN };
        return av_set_need(s, AvNeedOwner.VideoIo, win_end, rem_need, want);
    }
    let want = if pkt.data_len > AV_VIDEO_IO_WIN { pkt.data_len } else { AV_VIDEO_IO_WIN };
    return av_set_need(s, AvNeedOwner.VideoIo, pkt.data_off, pkt.data_len, want);
}

fn av_after_video_decode(s: AvSession&, frm: const kometa_video::VideoFrame&, got: bool) -> bool, AvStatus {
    if s.dec.codec == kometa_tv::VideoCodec.H264 { s.video_draining = true; }
    if got { return av_handle_decoded_frame(s, frm); }
    return false, AvStatus.Ok;
}

// Returns true when every NAL unit in 4-byte length-prefixed `pkt` is a non-reference coded slice.
fn av_h264_pkt_is_nonref_avcc(pkt: const u8[:]) -> bool {
    guard pkt.len >= 5 else { return false; }
    var pos: i64 = 0;
    var saw_slice = false;
    while pos < pkt.len {
        guard pos + 4 <= pkt.len else { return false; }
        let nlen: i64 = av_be_u32(pkt, pos);
        let nal_start = pos + 4;
        guard nlen > 0 && nal_start < pkt.len && nlen <= pkt.len - nal_start else { return false; }
        let hdr = pkt[nal_start];
        guard (hdr & 0x80) == 0 && (hdr & 0x1F) == 1 && (hdr & 0x60) == 0 else { return false; }
        saw_slice = true;
        pos = nal_start + nlen;
    }
    return saw_slice;
}

fn av_should_skip_nonref_mp4(
    s:         const AvSession&,
    pkt:       const kometa_tv::VideoPacket&,
    local_off: i64,
) -> bool {
    guard s.seek_preroll_us >= 0 && s.info.video_codec == kometa_tv::VideoCodec.H264 else { return false; }
    guard !pkt.keyframe && s.mp4.info.nal_len_size == 4 else { return false; }
    guard pkt.pts_us >= 0 else { return false; }
    let dur = if pkt.duration_us > 0 { pkt.duration_us } else { 0 };
    let pkt_end = av_clock_add_sat_i64(pkt.pts_us, dur);
    guard pkt_end < s.seek_preroll_us else { return false; }
    guard local_off >= 0 && pkt.data_len >= 0 && local_off + pkt.data_len <= s.video_io_buf.len else {
        return false;
    }
    return av_h264_pkt_is_nonref_avcc(av_slice_range(s.video_io_buf[..], local_off, pkt.data_len));
}

fn av_step_mp4_nonfrag(
    s:   AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    frm: kometa_video::VideoFrame&,
) -> bool, AvStatus {
    guard s.mp4.pos >= 0 else { return true, av_fail_video(s, kometa_video::VideoError.CorruptedBitstream); }
    if s.mp4.pos >= s.mp4.samples.len {
        s.video_flushing = true;
        return false, AvStatus.Ok;
    }
    let sample_idx = s.mp4.pos;
    let pkt = s.mp4.samples[sample_idx];
    guard pkt.data_off >= 0 && pkt.data_len >= 0 && pkt.data_off <= s.file_size - pkt.data_len else {
        return true, av_fail_video(s, kometa_video::VideoError.CorruptedBitstream);
    }
    let win_end = s.video_io_start + s.video_io_buf.len;
    if pkt.data_off < s.video_io_start || pkt.data_off + pkt.data_len > win_end {
        return true, av_request_mp4_pkt_io(s, pkt, win_end);
    }
    let local_off = pkt.data_off - s.video_io_start;
    guard local_off >= 0 && local_off + pkt.data_len <= s.video_io_buf.len else {
        return true, av_fail_video(s, kometa_video::VideoError.CorruptedBitstream);
    }
    s.mp4.pos = sample_idx + 1;
    if av_should_skip_nonref_mp4(s, pkt, local_off) {
        s.video_draining = false;
        return false, AvStatus.Ok;
    }
    var got = false;
    let derr = s.dec.decode_packet(
        vid,
        av_slice_range(s.video_io_buf[..], local_off, pkt.data_len),
        frm,
        got,
        pkt.pts_us,
        pkt.duration_us,
    );
    guard kometa_video::ok(derr) else { return true, av_fail_video(s, derr); }
    if pkt.keyframe { s.cur_gop_kidx = sample_idx; }
    return av_after_video_decode(s, frm, got);
}

fn av_step_streaming_video(
    s:   AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    frm: kometa_video::VideoFrame&,
) -> bool, AvStatus {
    let pkt, pst = av_next_streaming_pkt(s);
    if pst == kometa_tv::DemuxStatus.End {
        s.video_flushing = true;
        return false, AvStatus.Ok;
    }
    if pst == kometa_tv::DemuxStatus.NeedMoreInput {
        let buf_end = s.video_io_start + s.video_io_buf.len;
        if buf_end >= s.file_size { return true, av_fail_video(s, kometa_video::VideoError.CorruptedBitstream); }
        let nst = av_set_need(s, AvNeedOwner.VideoIo, buf_end, 1, AV_VIDEO_IO_WIN);
        av_compact_streaming(s, 1);
        return true, nst;
    }
    guard pst.ok() else { return true, av_fail_video(s, kometa_video::VideoError.CorruptedBitstream); }
    var got = false;
    let derr = s.dec.decode_packet(
        vid,
        pkt.slice(s.video_io_buf[..]),
        frm,
        got,
        pkt.pts_us,
        pkt.duration_us,
    );
    guard kometa_video::ok(derr) else { return true, av_fail_video(s, derr); }
    let h, dst = av_after_video_decode(s, frm, got);
    av_compact_streaming(s, AV_COMPACT_THRESH);
    return h, dst;
}

fn av_step_video_once(
    s:   AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    frm: kometa_video::VideoFrame&,
) -> bool, AvStatus {
    let handled, dst = av_drain_or_flush_step(s, vid, frm);
    if handled { return true, dst; }
    if s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented {
        return av_step_mp4_nonfrag(s, vid, frm);
    }
    return av_step_streaming_video(s, vid, frm);
}

fn av_flush_draining_frame(
    s:   AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    out: kometa_video::VideoFrame&,
) -> bool, AvStatus {
    var got = false;
    let ferr = s.dec.flush_frame(vid, out, got);
    guard kometa_video::ok(ferr) else { return true, av_fail_video(s, ferr); }
    s.video_draining = false;
    if !got { return false, AvStatus.Ok; }
    return av_handle_decoded_frame(s, out);
}

fn av_step_video_slice_iter(
    s:                 AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    out:               kometa_video::VideoFrame&,
    flush_if_draining: bool,
) -> bool, AvStatus {
    let done, st = av_step_video_once(s, vid, out);
    if done { return true, st; }
    if flush_if_draining && s.video_draining {
        let fdone, fst = av_flush_draining_frame(s, vid, out);
        if fdone { return true, fst; }
    }
    if s.video_eos && !s.video_draining && !s.video_flushing { return true, AvStatus.Eos; }
    return false, AvStatus.Ok;
}

// Advances video demuxing and decoding by at most `max_steps` iterations, optionally flushing a buffered keyframe.
fn av_step_video_slice(
    s:                 AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    out:               kometa_video::VideoFrame&,
    max_steps:         i64,
    flush_if_draining: bool,
) -> AvStatus {
    guard s.ready && s.phase == AvPhase.Streaming else { return AvStatus.Error; }
    if s.video_error { return AvStatus.Error; }
    if s.video_eos && !s.video_draining && !s.video_flushing { return AvStatus.Eos; }
    let steps = if max_steps > 0 { max_steps } else { 1 };
    for _ in steps {
        let done, st = av_step_video_slice_iter(s, vid, out, flush_if_draining);
        if done { return st; }
    }
    return AvStatus.Ok;
}

// Advances video demuxing and decoding until a frame is ready in `out`, input is needed, or EOS.
fn av_step_video(s: AvSession&, vid: kometa_tv::VideoCodecWork&, out: kometa_video::VideoFrame&) -> AvStatus {
    guard s.ready && s.phase == AvPhase.Streaming else { return AvStatus.Error; }
    if s.video_error { return AvStatus.Error; }
    if s.video_eos && !s.video_draining && !s.video_flushing { return AvStatus.Eos; }
    loop {
        let done, st = av_step_video_once(s, vid, out);
        if done { return st; }
    }
}

// Decodes the next audio chunk into interleaved `out_pcm` frames, returning `(frames_written, status)`.
fn av_step_audio(s: AvSession&, work: AvWork&, out_pcm: f32[:]) -> i64, AvStatus {
    guard s.ready && s.phase == AvPhase.Streaming else { return 0, AvStatus.Error; }
    if !s.info.has_audio || s.audio_eos { return 0, AvStatus.Eos; }
    let res, dst = work.audio_ds.step(work.audio_dec, out_pcm);
    match dst {
        NeedRead => { return 0, av_copy_audio_need(s, work.audio_ds, AvNeedOwner.AudioIo); },
        PcmFrame => { return res.frames_written, AvStatus.AudioPcm; },
        Eos => {
            s.audio_eos = true;
            return 0, AvStatus.Eos;
        },
        Ready => { return 0, AvStatus.Ok; },
        Error => { return 0, av_fail(s); },
    }
}

fn av_seek_webm(s: AvSession&, tgt: i64) {
    var jump_off = s.webm_first_cluster_off;
    if s.webm_cues_loaded && s.webm_cues_buf.len > 0 {
        let scale_ns = if s.webm.info.timecode_scale_ns > 0 {
            s.webm.info.timecode_scale_ns
        } else {
            1_000_000
        };
        let tgt_u = tgt as! u64;
        let ticks = ((tgt_u / 1000) * 1_000_000 + (tgt_u % 1000) * 1000) / scale_ns;
        var coff, ok_c = kometa::webm_find_cue_cluster_offset_in_file(
            s.webm_cues_buf[..], s.webm.info.video.track_number, s.webm_seg_data_start, ticks, s.file_size,
        );
        if !ok_c {
            coff, ok_c = kometa::webm_find_cue_cluster_offset_in_file(
                s.webm_cues_buf[..], 0, s.webm_seg_data_start, ticks, s.file_size,
            );
        }
        if ok_c { jump_off = coff; }
    }
    kometa_tv::webm_reset_at_window(s.webm, jump_off, jump_off, s.webm_seg_end, s.webm_seg_unknown);
    s.video_io_start = jump_off;
    s.seek_preroll_us = tgt;
}

fn av_mp4_pkt_in_io_buf(s: const AvSession&, kidx: i64) -> bool {
    guard kidx >= 0 && kidx < s.mp4.samples.len else { return false; }
    let pkt = s.mp4.samples[kidx];
    let win_end = s.video_io_start + s.video_io_buf.len;
    return pkt.data_off >= s.video_io_start && pkt.data_len >= 0 && pkt.data_off <= win_end - pkt.data_len;
}

fn av_reset_video_decode_flags(s: AvSession&, vid: kometa_tv::VideoCodecWork&, keep_io: bool) {
    s.video_eos = false;
    s.video_flushing = false;
    s.video_draining = false;
    s.video_error = false;
    s.video_err = kometa_video::VideoError.Ok;
    s.has_preroll_last = false;
    s.seek_preroll_us = -1;
    s.cur_gop_kidx = -1;
    s.last_video_pts_us = -1;
    if !keep_io {
        s.video_io_buf.clear();
        s.video_io_start = 0;
    }
    s.dec.reset(vid);
}

fn av_seek_mp4_to_kidx(
    s:          AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    kidx:       i64,
    preroll_us: i64,
) {
    if kidx < 0 {
        av_reset_video_decode_flags(s, vid, false);
        s.video_eos = true;
        return;
    }
    let keep_io = av_mp4_pkt_in_io_buf(s, kidx);
    av_reset_video_decode_flags(s, vid, keep_io);
    s.mp4.pos = kidx;
    s.seek_preroll_us = preroll_us;
    s.cur_gop_kidx = kidx;
}

fn av_can_fast_fwd_mp4(s: const AvSession&, kidx: i64, tgt: i64) -> bool {
    guard kidx >= 0 && kidx == s.cur_gop_kidx else { return false; }
    guard s.last_video_pts_us >= 0 && tgt > s.last_video_pts_us else { return false; }
    guard s.mp4.pos > kidx && (s.mp4.pos < s.mp4.samples.len || s.video_draining) else { return false; }
    guard s.seek_preroll_us < 0 || tgt >= s.seek_preroll_us else { return false; }
    return !s.video_error && !s.video_eos && !s.video_flushing;
}

fn av_seek_video(s: AvSession&, vid: kometa_tv::VideoCodecWork&, tgt: i64) {
    if s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented {
        let kidx = kometa_tv::mp4_find_seek_sample(s.mp4, tgt);
        if av_can_fast_fwd_mp4(s, kidx, tgt) {
            s.seek_preroll_us = tgt;
            s.has_preroll_last = false;
            return;
        }
        av_seek_mp4_to_kidx(s, vid, kidx, tgt);
        return;
    }
    av_reset_video_decode_flags(s, vid, false);
    if s.info.container == AvContainer.Mp4 {
        s.mp4.samples.clear();
        s.mp4.pos = 0;
        s.mp4.moof_scan_pos = 0;
        s.mp4.moof_count = 0;
        s.video_io_start = s.mp4_moov_off + s.mp4_moov_len;
    } else if s.info.container == AvContainer.Webm {
        av_seek_webm(s, tgt);
    } else if s.info.container == AvContainer.Ivf {
        s.ivf.pos = 0;
        s.video_io_start = s.ivf.info.header_bytes;
    } else if s.info.container == AvContainer.AnnexBH264 {
        s.annexb_pos = 0;
    }
}

// Returns the target keyframe sample index for non-fragmented MP4 seeks, or `-1` otherwise.
fn av_peek_seek_keyframe(s: const AvSession&, target_us: i64) -> i64 {
    guard s.ready && s.phase == AvPhase.Streaming else { return -1; }
    guard s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented else { return -1; }
    let tgt = if target_us > 0 { target_us } else { 0 };
    return kometa_tv::mp4_find_seek_sample(s.mp4, tgt);
}

fn av_can_reuse_keyframe_gop(s: const AvSession&, kidx: i64) -> bool {
    guard kidx >= 0 && kidx == s.cur_gop_kidx && s.mp4.pos > kidx else { return false; }
    return s.seek_preroll_us < 0 && !s.video_error && !s.video_eos && !s.video_flushing;
}

// Seeks video only (without touching audio) to the keyframe covering `target_us`, returning `(kidx, seeked)`.
fn av_seek_video_keyframe(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    target_us: i64,
    force:     bool = false,
) -> i64, bool {
    guard s.ready && s.phase == AvPhase.Streaming else { return -1, false; }
    let tgt = if target_us > 0 { target_us } else { 0 };
    if s.need_owner == AvNeedOwner.VideoIo { av_clear_need(s); }
    if s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented {
        let kidx = kometa_tv::mp4_find_seek_sample(s.mp4, tgt);
        if !force && av_can_reuse_keyframe_gop(s, kidx) { return kidx, false; }
        av_seek_mp4_to_kidx(s, vid, kidx, -1);
        return kidx, kidx >= 0;
    }
    if s.info.container == AvContainer.Webm && s.info.seekable {
        av_reset_video_decode_flags(s, vid, false);
        av_seek_webm(s, tgt);
        s.seek_preroll_us = -1;
        return 0, true;
    }
    return -1, false;
}

// Seeks only the video track to `target_us` microseconds without touching audio state.
fn av_seek_video_us(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    target_us: i64,
) -> AvStatus {
    guard s.ready && s.phase == AvPhase.Streaming else { return AvStatus.Error; }
    let tgt = if target_us > 0 { target_us } else { 0 };
    av_clear_need(s);
    av_seek_video(s, vid, tgt);
    av_clock_on_audio_seek(s.clock, tgt, 0);
    return AvStatus.Ok;
}

// Seeks both video and audio tracks to `target_us` microseconds, returning `NeedRead` if I/O is needed.
fn av_seek_us(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    work:      AvWork&,
    target_us: i64,
) -> AvStatus {
    let vst = av_seek_video_us(s, vid, target_us);
    guard vst == AvStatus.Ok else { return vst; }
    if !s.info.has_audio { return AvStatus.Ok; }
    let tgt = if target_us > 0 { target_us } else { 0 };
    s.audio_eos = false;
    let target_ms = (tgt as! u64) / 1000;
    let sst = work.audio_ds.seek_to_ms(work.audio_dec, target_ms);
    if sst == kometa::DeckSourceStatus.NeedRead {
        return av_copy_audio_need(s, work.audio_ds, AvNeedOwner.AudioIo);
    }
    if sst == kometa::DeckSourceStatus.Ready {
        if work.audio_ds.phase == kometa::DeckPhase.Eos { s.audio_eos = true; }
        return AvStatus.Ok;
    }
    return av_fail(s);
}

fn av_memory_next_slice(s: const AvSession&, raw: const u8[:]) -> i64, i64, bool {
    let nd = av_need(s);
    guard nd.required && nd.offset >= 0 && nd.offset < raw.len else { return 0, 0, false; }
    let avail = raw.len - nd.offset;
    let take = if nd.max_bytes > 0 && nd.max_bytes < avail { nd.max_bytes } else { avail };
    guard take > 0 else { return 0, 0, false; }
    return nd.offset, take, true;
}

// Probes and opens an in-memory container slice for video-only playback without touching audio decoders.
fn av_open_video_memory(
    s:   AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    raw: const u8[:],
) -> AvStatus {
    var st = av_reset_video(s, vid, raw.len);
    while st == AvStatus.NeedRead {
        let off, take, ok = av_memory_next_slice(s, raw);
        guard ok && off >= 0 && take > 0 && off <= raw.len && take <= raw.len - off else {
            return av_fail(s);
        }
        st = av_feed_video_read(s, vid, off, raw[off..off + take]);
    }
    return st;
}

// Probes and opens an in-memory container slice synchronously using `av_reset` and `av_feed_read`.
fn av_open_memory(
    s:              AvSession&,
    vid:            kometa_tv::VideoCodecWork&,
    work:           AvWork&,
    raw:            const u8[:],
    downmix_stereo: bool = true,
) -> AvStatus {
    var st = av_reset(s, vid, work, raw.len, downmix_stereo);
    while st == AvStatus.NeedRead {
        let off, take, ok = av_memory_next_slice(s, raw);
        guard ok && off >= 0 && take > 0 && off <= raw.len && take <= raw.len - off else {
            return av_fail(s);
        }
        st = av_feed_read(s, vid, work, off, raw[off..off + take]);
    }
    return st;
}
