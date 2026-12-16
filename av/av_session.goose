// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pull-based Sans-IO dual-track A/V session orchestrating kometa_tv video and kometa audio.
namespace kometa_av;

const AV_PROBE_HEAD_WIN:  i64 = 65536;
const AV_MP4_MOOV_CAP:    i64 = 33554432;
const AV_WEBM_META_CAP:   i64 = 2097152;
const AV_CUES_META_CAP:   i64 = 1048576;
const AV_VIDEO_IO_WIN:    i64 = 262144;
const AV_VIDEO_IO_CAP:    i64 = 4194304;
const AV_COMPACT_THRESH:  i64 = 131072;
const AV_WEBM_MAX_UNPACK: i64 = 16777216;
const AV_ANIM_IO_CAP:     i64 = 134217728;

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
    AnimImage,
}

enum AvPhase {
    Uninit,
    ProbeHead,
    ProbeMp4Scan,
    ProbeMp4LoadMoov,
    ProbeWebmHeader,
    ProbeWebmCues,
    ProbeAnimLoad,
    ProbeAudio,
    Streaming,
    Error,
}

enum AvNeedOwner {
    None,
    VideoMeta,
    WebmCues,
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
    container:    AvContainer               = AvContainer.Unknown,
    video_codec:  kometa_tv::VideoCodec     = kometa_tv::VideoCodec.Unknown,
    audio_codec:  kometa_codec::AudioFormat = kometa_codec::AudioFormat.Unknown,
    width:        i64                       = 0,
    height:       i64                       = 0,
    duration_us:  i64                       = 0,
    has_video:    bool                      = false,
    has_audio:    bool                      = false,
    sample_rate:  u32                       = 0,
    channels:     u8                        = 0,
    seekable:     bool                      = false,
    default_loop: bool                      = false,
}

// Caller-owned codec, frame, and audio source workspaces passed into `AvSession` calls.
struct AvWork {
    frame:     kometa_video::VideoFrame&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
}

// Stateful pull-based Sans-IO A/V demux/decode session coordinating video and optional audio.
root struct AvSession {
    phase:                  AvPhase                      = AvPhase.Uninit,
    need_owner:             AvNeedOwner                  = AvNeedOwner.None,
    file_size:              i64                          = 0,
    downmix_stereo:         bool                         = true,
    probe_audio:            bool                         = true,
    may_have_audio:         bool                         = false,
    ready:                  bool                         = false,
    info:                   AvMediaInfo                  = AvMediaInfo { .. },
    need:                   AvNeed                       = AvNeed { .. },
    clock:                  AvClock                      = AvClock { .. },
    dec:                    kometa_tv::VideoDecoder      = kometa_tv::VideoDecoder { .. },
    mp4:                    kometa_tv::Mp4VideoCursor    = kometa_tv::Mp4VideoCursor { .. },
    webm:                   kometa_tv::WebmVideoCursor   = kometa_tv::WebmVideoCursor { .. },
    ivf:                    kometa_tv::IvfCursor         = kometa_tv::IvfCursor { .. },
    anim:                   kometa_tv::AnimImageDecoder  = kometa_tv::AnimImageDecoder {},
    anim_last_meta:         kometa_tv::AnimFrameMeta     = kometa_tv::AnimFrameMeta {},
    anim_canvas_ready:      bool                         = false,
    annexb_pos:             i64                          = 0,
    video_meta_buf:         u8[>..]                      = [],
    video_io_buf:           u8[>..]                      = [],
    video_io_start:         i64                          = 0,
    video_eos:              bool                         = false,
    video_flushing:         bool                         = false,
    video_draining:         bool                         = false,
    video_error:            bool                         = false,
    video_err:              kometa_video::VideoError     = kometa_video::VideoError.Ok,
    audio_eos:              bool                         = true,
    seek_preroll_us:        i64                          = -1,
    has_preroll_last:       bool                         = false,
    ckpt_skip_all:          bool                         = false,
    cur_gop_kidx:           i64                          = -1,
    last_video_pts_us:      i64                          = -1,
    mp4_moov_off:           i64                          = 0,
    mp4_moov_len:           i64                          = 0,
    webm_first_cluster_off: i64                          = 0,
    webm_seg_end:           i64                          = -1,
    webm_seg_unknown:       bool                         = false,
    webm_seg_data_start:    i64                          = 0,
    webm_cues_buf:          u8[>..]                      = [],
    webm_cues:              kometa_tv::WebmCuePoint[>..] = [],
    webm_cues_loaded:       bool                         = false,
    unpack_buf:             u8[>..]                      = [],
    telemetry_enabled:      bool                         = false,
    bitrate_hist:           kometa_video::BitrateHistory = kometa_video::BitrateHistory { .. },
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

// Enables or disables opt-in codec telemetry and audio analyzer hooks on `s`.
fn av_set_telemetry_enabled(s: AvSession&, enabled: bool) {
    s.telemetry_enabled = enabled;
}

// Returns whether opt-in telemetry is currently enabled on `s`.
fn av_telemetry_enabled(s: const AvSession&) -> bool {
    return s.telemetry_enabled;
}

// Returns a snapshot of the moving-window bitrate history tracked when telemetry is enabled.
fn av_bitrate_history(s: const AvSession&) -> kometa_video::BitrateHistory {
    return s.bitrate_hist;
}

// Returns whether the video track entered an isolated error state and its `VideoError`.
fn av_video_error(s: const AvSession&) -> bool, kometa_video::VideoError {
    return s.video_error, s.video_err;
}

fn av_reset_video_cursors(s: AvSession&, vid: kometa_tv::VideoCodecWork&) {
    s.dec.clear(vid);
    kometa_tv::mp4_reset_cursor(s.mp4);
    s.webm = kometa_tv::WebmVideoCursor { .. };
    s.ivf = kometa_tv::IvfCursor { .. };
    s.anim = kometa_tv::AnimImageDecoder {};
    s.anim_last_meta = kometa_tv::AnimFrameMeta {};
    s.anim_canvas_ready = false;
    s.annexb_pos = 0;
    s.video_meta_buf.clear();
    s.video_io_buf.clear();
    s.webm_cues_buf.clear();
    s.webm_cues.clear();
    s.unpack_buf.clear();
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
    s.ckpt_skip_all = false;
    s.cur_gop_kidx = -1;
    s.last_video_pts_us = -1;
    s.bitrate_hist = kometa_video::BitrateHistory { .. };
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
    dst.append(src[cs_s..cs_e]);
    return true;
}

fn av_clear_webm_cues(s: AvSession&) {
    s.webm_cues_buf.clear();
    s.webm_cues.clear();
    s.webm_cues_loaded = false;
}

fn av_parse_webm_cues_buf(s: AvSession&) -> bool {
    if s.webm.info.segment_data_start < 0 && s.webm_seg_data_start >= 0 {
        s.webm.info.segment_data_start = s.webm_seg_data_start;
    }
    if kometa_tv::webm_parse_cues(s.webm.info, s.webm_cues_buf[..], 0, s.webm_cues) && s.webm_cues.len > 0 {
        s.webm_cues_loaded = true;
        return true;
    }
    av_clear_webm_cues(s);
    return false;
}

fn av_load_webm_cues_slice(s: AvSession&, src: const u8[:], cs_s: i64, cs_e: i64) -> bool {
    guard av_copy_cues_slice(s.webm_cues_buf, src, cs_s, cs_e) else { return false; }
    return av_parse_webm_cues_buf(s);
}

fn av_finish_webm_cues_probe(s: AvSession&) -> AvStatus {
    if s.probe_audio && s.may_have_audio {
        s.phase = AvPhase.ProbeAudio;
        av_clear_need(s);
        return AvStatus.Ok;
    }
    return av_mark_video_only_ready(s);
}

fn av_start_webm_cues_probe(s: AvSession&) -> AvStatus {
    av_clear_webm_cues(s);
    s.phase = AvPhase.ProbeWebmCues;
    let rem_file = s.file_size - s.webm.info.cues_seek_off;
    let cap = if rem_file < AV_CUES_META_CAP { rem_file } else { AV_CUES_META_CAP };
    let want = if cap < AV_PROBE_HEAD_WIN { cap } else { AV_PROBE_HEAD_WIN };
    return av_set_need(s, AvNeedOwner.WebmCues, s.webm.info.cues_seek_off, 1, want);
}

fn av_probe_webm_cues_more(s: AvSession&, want_end: i64) -> AvStatus {
    let next_off = s.webm.info.cues_seek_off + s.webm_cues_buf.len;
    let avail = s.file_size - next_off;
    let cap_rem = AV_CUES_META_CAP - s.webm_cues_buf.len;
    if want_end > 0 {
        let need_rem = want_end - s.webm_cues_buf.len;
        if want_end <= AV_CUES_META_CAP && avail >= need_rem {
            return av_set_need(s, AvNeedOwner.WebmCues, next_off, 1, need_rem);
        }
    } else if avail > 0 && cap_rem > 0 {
        let want = if cap_rem < AV_PROBE_HEAD_WIN { cap_rem } else { AV_PROBE_HEAD_WIN };
        return av_set_need(s, AvNeedOwner.WebmCues, next_off, 1, want);
    }
    av_clear_webm_cues(s);
    return av_finish_webm_cues_probe(s);
}

fn av_probe_webm_cues_step(s: AvSession&, file_offset: i64, data: const u8[:]) -> AvStatus {
    guard file_offset == s.webm.info.cues_seek_off + s.webm_cues_buf.len else { return av_fail(s); }
    let space = AV_CUES_META_CAP - s.webm_cues_buf.len;
    let take = if data.len < space { data.len } else { space };
    if take > 0 { s.webm_cues_buf.append(kometa_tv::slice_range(data, 0, take)); }

    let el, decl_end, st = kometa_tv::ebml_peek_header(s.webm_cues_buf[..], 0, s.webm_cues_buf.len, true);
    if st == kometa_tv::DemuxStatus.NeedMoreInput {
        return av_probe_webm_cues_more(s, -1);
    }
    if !st.ok() || el.id != kometa_tv::ID_CUES || el.unknown_size {
        av_clear_webm_cues(s);
        return av_finish_webm_cues_probe(s);
    }
    if decl_end > s.webm_cues_buf.len { return av_probe_webm_cues_more(s, decl_end); }
    if decl_end < s.webm_cues_buf.len { s.webm_cues_buf.resize(decl_end, 0); }
    let _ = av_parse_webm_cues_buf(s);
    return av_finish_webm_cues_probe(s);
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
    if s.info.container == AvContainer.Webm && !s.webm_cues_loaded && work.audio_ds.webm_cues_in_meta.len() > 0 {
        let cs_s = work.audio_ds.webm_cues_in_meta.start;
        let cs_e = work.audio_ds.webm_cues_in_meta.end;
        if s.webm_seg_data_start < 0 {
            s.webm_seg_data_start = work.audio_ds.webm_info.segment_data_start;
        }
        let _ = av_load_webm_cues_slice(s, work.audio_ds.meta_buf[..], cs_s, cs_e);
    }
    s.audio_eos = false;
    av_clock_init(s.clock, true, dinfo.sample_rate);
    s.phase = AvPhase.Streaming;
    s.ready = true;
    av_clear_need(s);
    return AvStatus.Ready;
}

fn av_finish_mp4_video_init_only(s: AvSession&, vid: kometa_tv::VideoCodecWork&) -> AvStatus {
    let st = kometa_tv::mp4_open_video_moov_at(s.mp4, s.video_meta_buf[..], s.mp4_moov_off);
    guard st.ok() else { return av_fail(s); }
    let extra = kometa_tv::mp4_extra_slice(s.mp4.info, s.video_meta_buf[..]);
    let dec_err = s.dec.init_with_extradata(vid, s.mp4.info.codec, extra, s.mp4.info.nal_len_size);
    guard kometa_video::ok(dec_err) else {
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
    s.video_meta_buf.append(kometa_tv::slice_range(s.video_io_buf[..], cursor, take));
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
    let dropped = kometa_tv::drop_prefix_bytes(s.video_io_buf, cursor);
    s.video_io_start += dropped;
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
        let btype, box_sz, need_more, ok = kometa_tv::peek_mp4_box_hdr(s.video_io_buf[..], cursor, avail);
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
    s.video_meta_buf.append(kometa_tv::slice_range(data, 0, take));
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
    s.webm_seg_data_start = if cur.info.segment_data_start >= 0 {
        cur.info.segment_data_start
    } else {
        first_cl
    };

    s.video_io_buf.clear();
    if first_cl >= 0 && first_cl < s.video_meta_buf.len {
        s.video_io_buf.append(s.video_meta_buf[first_cl..]);
    }
    s.video_io_start = first_cl;
    kometa_tv::webm_reset_at_window(s.webm, first_cl, first_cl, s.webm_seg_end, s.webm_seg_unknown);
}

fn av_webm_try_buf_seek_cues(s: AvSession&) {
    guard !s.webm_cues_loaded else { return; }
    let off = s.webm.info.cues_seek_off;
    guard off > 0 && off < s.video_meta_buf.len else { return; }
    let el, decl_end, st = kometa_tv::ebml_peek_header(
        s.video_meta_buf[..], off, s.video_meta_buf.len, false,
    );
    guard st.ok() && el.id == kometa_tv::ID_CUES && !el.unknown_size else { return; }
    guard decl_end <= s.video_meta_buf.len else { return; }
    let _ = av_load_webm_cues_slice(s, s.video_meta_buf[..], off, decl_end);
}

fn av_webm_extract_meta_cues(s: AvSession&) -> bool {
    let winfo, wst = kometa::webm_parse(s.video_meta_buf[..]);
    var audio_supported = false;
    if wst.ok() {
        if winfo.segment_data_start >= 0 { s.webm_seg_data_start = winfo.segment_data_start; }
        if s.webm.info.cues_seek_off < 0 && winfo.cues_seek_offset >= 0 {
            s.webm.info.cues_seek_off = winfo.cues_seek_offset;
        }
        if winfo.has_cues && winfo.cues_span.len() > 0 {
            let _ = av_load_webm_cues_slice(
                s, s.video_meta_buf[..], winfo.cues_span.start, winfo.cues_span.end,
            );
        }
        audio_supported = winfo.audio.found && winfo.audio.codec != kometa::WebmAudioCodec.Unknown;
    }
    if !s.webm_cues_loaded && s.webm.info.cues_len > 0 && s.webm.info.cues_off >= 0 {
        let cs_e = s.webm.info.cues_off + s.webm.info.cues_len;
        let _ = av_load_webm_cues_slice(s, s.video_meta_buf[..], s.webm.info.cues_off, cs_e);
    }
    av_webm_try_buf_seek_cues(s);
    return audio_supported;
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
    let dec_err = s.dec.init_with_extradata(vid, cur.info.video.codec, extra, 4);
    guard kometa_video::ok(dec_err) else {
        return av_fail(s);
    }
    av_webm_init_video_state(s, cur);
    let has_aud = av_webm_extract_meta_cues(s);
    s.may_have_audio = has_aud;
    s.video_meta_buf.clear();
    if !s.webm_cues_loaded && s.webm.info.cues_seek_off > 0 && s.webm.info.cues_seek_off < s.file_size {
        return av_start_webm_cues_probe(s);
    }
    return av_finish_webm_cues_probe(s);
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
    let dec_err = s.dec.init_with_extradata(vid, cur.info.codec, s.video_meta_buf[0..0], 4);
    guard kometa_video::ok(dec_err) else {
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
        s.video_io_buf.append(s.video_meta_buf[hdr_b..]);
    }
    s.video_io_start = hdr_b;
    s.ivf.pos = 0;
    s.video_meta_buf.clear();
    return av_mark_video_only_ready(s);
}

fn av_probe_annexb_step(s: AvSession&, vid: kometa_tv::VideoCodecWork&) -> AvStatus {
    let dec_err = s.dec.init_with_extradata(vid, kometa_tv::VideoCodec.H264, s.video_meta_buf[0..0], 4);
    guard kometa_video::ok(dec_err) else {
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

fn av_anim_codec(fmt: kometa_tv::AnimImageFormat) -> kometa_tv::VideoCodec {
    if fmt == kometa_tv::AnimImageFormat.Gif { return kometa_tv::VideoCodec.Gif; }
    if fmt == kometa_tv::AnimImageFormat.Apng { return kometa_tv::VideoCodec.Apng; }
    if fmt == kometa_tv::AnimImageFormat.Webp { return kometa_tv::VideoCodec.Webp; }
    return kometa_tv::VideoCodec.Unknown;
}

fn av_probe_anim_load_step(s: AvSession&) -> AvStatus {
    if s.video_io_buf.len < s.file_size {
        return av_set_need(s, AvNeedOwner.VideoMeta, s.video_io_buf.len, 1, s.file_size - s.video_io_buf.len);
    }
    let ainfo, ast = kometa_tv::anim_init_meta(s.anim, s.video_io_buf[..]);
    guard ast.ok() else { return av_fail(s); }
    s.anim_canvas_ready = false;
    s.info.container = AvContainer.AnimImage;
    s.info.video_codec = av_anim_codec(ainfo.format);
    s.info.width = ainfo.width;
    s.info.height = ainfo.height;
    s.info.duration_us = ainfo.duration_us;
    s.info.has_video = true;
    s.info.has_audio = false;
    s.info.seekable = ainfo.frame_count > 1 && ainfo.duration_us > 0;
    s.info.default_loop = ainfo.frame_count > 1 && ainfo.loop_count == 0;
    s.may_have_audio = false;
    return av_mark_video_only_ready(s);
}

fn av_probe_head_step(s: AvSession&, vid: kometa_tv::VideoCodecWork&) -> AvStatus {
    if kometa_tv::ivf_probe(s.video_meta_buf[..]) { return av_probe_ivf_step(s, vid); }
    if kometa_tv::webm_probe(s.video_meta_buf[..]) {
        s.phase = AvPhase.ProbeWebmHeader;
        return av_probe_webm_header_step(s, vid);
    }
    if kometa_tv::looks_like_mp4_hdr(s.video_meta_buf[..]) {
        s.video_io_buf.clear();
        s.video_io_buf.append(s.video_meta_buf[..]);
        s.video_io_start = 0;
        s.video_meta_buf.clear();
        s.phase = AvPhase.ProbeMp4Scan;
        return av_probe_mp4_scan_buf(s, vid);
    }
    if kometa_tv::anim_probe(s.video_meta_buf[..]) != kometa_tv::AnimImageFormat.Unknown {
        guard s.file_size > 0 && s.file_size <= AV_ANIM_IO_CAP else { return av_fail(s); }
        s.video_io_buf.clear();
        s.video_io_buf.append(s.video_meta_buf[..]);
        s.video_io_start = 0;
        s.video_meta_buf.clear();
        s.phase = AvPhase.ProbeAnimLoad;
        return av_probe_anim_load_step(s);
    }
    let head_len = s.video_meta_buf.len;
    if head_len < 12 && head_len < s.file_size && !kometa_tv::looks_like_annexb(s.video_meta_buf[..]) {
        return av_set_need(s, AvNeedOwner.VideoMeta, head_len, 12 - head_len, AV_PROBE_HEAD_WIN);
    }
    if kometa_tv::looks_like_annexb(s.video_meta_buf[..]) { return av_probe_annexb_step(s, vid); }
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
    if s.info.container == AvContainer.Webm && s.info.has_video {
        work.audio_dec.reset();
        work.audio_ds.reset(0, s.downmix_stereo);
        s.may_have_audio = false;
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
    if s.phase == AvPhase.ProbeAnimLoad {
        guard file_offset == s.video_io_buf.len && data.len <= AV_ANIM_IO_CAP - s.video_io_buf.len else {
            return av_fail(s);
        }
        s.video_io_buf.append(data);
        return av_probe_anim_load_step(s);
    }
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
        WebmCues => {
            let st = av_probe_webm_cues_step(s, file_offset, data);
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
        WebmCues => {
            let st = av_probe_webm_cues_step(s, file_offset, data);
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
    let safe_drop = av_streaming_safe_drop(s);
    guard safe_drop > 0 && safe_drop >= min_drop else { return; }
    let drop = kometa_tv::drop_prefix_bytes(s.video_io_buf, safe_drop);
    guard drop > 0 else { return; }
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
        let at_eos = s.video_io_start + s.video_io_buf.len >= s.file_size;
        pkt, st = kometa_tv::next_annexb_pkt(s.video_io_buf[..], s.annexb_pos, at_eos);
    }
    if st == kometa_tv::DemuxStatus.End && av_can_continue_end(s) {
        return pkt, kometa_tv::DemuxStatus.NeedMoreInput;
    }
    return pkt, st;
}

fn av_mp4_max_pts_us(s: const AvSession&) -> i64 {
    let samples = s.mp4.samples[..];
    let n = samples.len;
    guard n > 0 else { return -1; }
    let start = if n > 64 { n - 64 } else { 0 };
    var max_pts = samples[start].pts_us;
    for i in (start + 1)..n {
        let p = samples[i].pts_us;
        if p > max_pts { max_pts = p; }
    }
    return max_pts;
}

fn av_seek_max_pts_us(s: const AvSession&) -> i64 {
    if s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented {
        return av_mp4_max_pts_us(s);
    }
    var max_pts = if s.info.duration_us > 0 { s.info.duration_us } else { -1 };
    guard s.webm_cues_loaded else { return max_pts; }
    let cues = s.webm_cues[..];
    let n = cues.len;
    for i in n {
        let p = cues[i].pts_us;
        if p > max_pts { max_pts = p; }
    }
    return max_pts;
}

fn av_sync_skip_export_before_us(s: AvSession&) {
    let mp4_ok = s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented;
    let webm_h264 = s.info.container == AvContainer.Webm && s.info.video_codec == kometa_tv::VideoCodec.H264;
    guard mp4_ok || webm_h264 else {
        s.dec.skip_export_before_us = -1;
        return;
    }
    if s.ckpt_skip_all {
        s.dec.skip_export_before_us = AV_CLOCK_MAX_I64;
        return;
    }
    guard s.seek_preroll_us >= 0 else {
        s.dec.skip_export_before_us = -1;
        return;
    }
    let max_pts = av_seek_max_pts_us(s);
    if max_pts <= 0 && !webm_h264 {
        s.dec.skip_export_before_us = -1;
        return;
    }
    if max_pts <= 0 {
        s.dec.skip_export_before_us = s.seek_preroll_us;
        return;
    }
    if max_pts <= 200_000 {
        s.dec.skip_export_before_us = -1;
        return;
    }
    let cap = max_pts - 200_000;
    s.dec.skip_export_before_us = if s.seek_preroll_us < cap { s.seek_preroll_us } else { cap };
}

// Enables or disables checkpoint-capture output skipping (skips all exported frames, even near EOF).
fn av_set_ckpt_skip_all(s: AvSession&, enabled: bool) {
    s.ckpt_skip_all = enabled;
    av_sync_skip_export_before_us(s);
}

fn av_handle_decoded_frame(s: AvSession&, frm: const kometa_video::VideoFrame&) -> bool, AvStatus {
    if s.seek_preroll_us >= 0 && frm.pts_us < s.seek_preroll_us {
        s.has_preroll_last = true;
        return false, AvStatus.Ok;
    }
    s.seek_preroll_us = -1;
    s.has_preroll_last = false;
    s.ckpt_skip_all = false;
    s.dec.skip_export_before_us = -1;
    s.last_video_pts_us = frm.pts_us;
    return true, AvStatus.VideoFrame;
}

fn av_finish_flush_eos(s: AvSession&, frm: const kometa_video::VideoFrame&) -> bool, AvStatus {
    s.video_eos = true;
    if s.has_preroll_last {
        s.seek_preroll_us = -1;
        s.has_preroll_last = false;
        s.ckpt_skip_all = false;
        s.dec.skip_export_before_us = -1;
        if frm.width > 0 { s.last_video_pts_us = frm.pts_us; }
        return true, AvStatus.VideoFrame;
    }
    s.ckpt_skip_all = false;
    s.dec.skip_export_before_us = -1;
    return true, AvStatus.Eos;
}

struct AvRawVideoPacket {
    off:            i64  = 0,
    len:            i64  = 0,
    pts_us:         i64  = 0,
    duration_us:    i64  = 0,
    sample_idx:     i64  = -1,
    keyframe:       bool = false,
    from_unpack:    bool = false,
    is_mp4_nonfrag: bool = false,
    valid:          bool = false,
}

fn av_finish_external_frame(s: AvSession&, frm: const kometa_video::VideoFrame&) -> bool, AvStatus {
    return av_handle_decoded_frame(s, frm);
}

fn av_finish_external_flush_eos(s: AvSession&, frm: const kometa_video::VideoFrame&) -> bool, AvStatus {
    return av_finish_flush_eos(s, frm);
}

fn av_fail_external_video(s: AvSession&, err: kometa_video::VideoError) -> AvStatus {
    return av_fail_video(s, err);
}

fn av_has_ready_h264_output(s: const AvSession&, vid: const kometa_tv::VideoCodecWork&) -> bool {
    guard !s.video_flushing && s.dec.codec == kometa_tv::VideoCodec.H264 else { return false; }
    return kometa_video::h264_dpb_pick_output(vid.h264_dpb, vid.h264.reorder_limit, false) >= 0;
}

fn av_has_buffered_h264_output(s: const AvSession&, vid: const kometa_tv::VideoCodecWork&) -> bool {
    guard s.dec.codec == kometa_tv::VideoCodec.H264 && !s.video_eos && !s.video_error else {
        return false;
    }
    return kometa_video::h264_dpb_pick_output(vid.h264_dpb, 0, true) >= 0;
}

fn av_drain_ready_h264_step(
    s:   AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    frm: kometa_video::VideoFrame&,
) -> bool, AvStatus {
    for _ in 17 {
        var got = false;
        let err = s.dec.drain_frame(vid, frm, got);
        guard kometa_video::ok(err) else { return true, av_fail_video(s, err); }
        if got {
            s.video_draining = av_has_ready_h264_output(s, vid);
            return av_handle_decoded_frame(s, frm);
        }
        if !av_has_ready_h264_output(s, vid) {
            s.video_draining = false;
            return false, AvStatus.Ok;
        }
    }
    s.video_draining = av_has_ready_h264_output(s, vid);
    return false, AvStatus.Ok;
}

fn av_drain_or_flush_step(
    s:   AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    frm: kometa_video::VideoFrame&,
) -> bool, AvStatus {
    if s.video_draining && !s.video_flushing {
        return av_drain_ready_h264_step(s, vid, frm);
    }
    if s.video_flushing {
        s.video_draining = false;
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

fn av_after_video_decode(
    s:   AvSession&,
    vid: const kometa_tv::VideoCodecWork&,
    frm: const kometa_video::VideoFrame&,
    got: bool,
) -> bool, AvStatus {
    if s.dec.codec == kometa_tv::VideoCodec.H264 {
        s.video_draining = av_has_ready_h264_output(s, vid);
    }
    if got { return av_handle_decoded_frame(s, frm); }
    return false, AvStatus.Ok;
}

// Returns true when every NAL unit in 4-byte length-prefixed `pkt` is a non-reference coded slice.
fn av_h264_pkt_is_nonref_avcc(pkt: const u8[:]) -> bool {
    let end = pkt.len;
    guard end >= 5 else { return false; }
    var pos: i64 = 0;
    var saw_slice = false;
    while pos >= 0 && pos < end {
        guard pos + 4 <= end else { return false; }
        let nlen: i64 = kometa_tv::mp4_be_u32(pkt, pos);
        let nal_start = pos + 4;
        guard nlen > 0 && nal_start < end && nlen <= end - nal_start else { return false; }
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
    let raw = kometa_tv::slice_range(s.video_io_buf[..], local_off, pkt.data_len);
    guard pkt.data_len > 0 && raw.len == pkt.data_len else { return false; }
    return av_h264_pkt_is_nonref_avcc(raw);
}

fn av_telem_pkt_dur_us(s: const AvSession&, dur_us: i64, frm_dur_us: i64, pts_us: i64) -> i64 {
    if dur_us > 0 { return dur_us; }
    if frm_dur_us > 0 { return frm_dur_us; }
    if s.last_video_pts_us >= 0 && pts_us > s.last_video_pts_us {
        return pts_us - s.last_video_pts_us;
    }
    return 0;
}

fn av_decode_pkt_maybe_telem(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    pkt_slice: const u8[:],
    frm:       kometa_video::VideoFrame&,
    got:       bool&,
    pts_us:    i64,
    dur_us:    i64,
    telem:     kometa_video::FrameTelemetry&,
    use_telem: bool,
) -> kometa_video::VideoError {
    if use_telem && s.telemetry_enabled && telem.enabled {
        let derr = s.dec.decode_packet_with_telemetry(vid, pkt_slice, frm, got, telem, pts_us, dur_us);
        if kometa_video::ok(derr) {
            let d_us = av_telem_pkt_dur_us(s, dur_us, frm.duration_us, pts_us);
            kometa_video::bitrate_history_push(
                s.bitrate_hist, pkt_slice.len, d_us, telem.frame_type, telem.qp_avg,
            );
        }
        return derr;
    }
    return s.dec.decode_packet(vid, pkt_slice, frm, got, pts_us, dur_us);
}

fn av_pull_mp4_nonfrag_raw(s: AvSession&, raw: AvRawVideoPacket&) -> bool, AvStatus {
    raw = AvRawVideoPacket {};
    let sample_idx = s.mp4.pos;
    guard sample_idx >= 0 else { return true, av_fail_video(s, kometa_video::VideoError.CorruptedBitstream); }
    if sample_idx >= s.mp4.samples.len {
        s.video_flushing = true;
        return false, AvStatus.Ok;
    }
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
    raw = AvRawVideoPacket {
        off:            local_off,
        len:            pkt.data_len,
        pts_us:         pkt.pts_us,
        duration_us:    pkt.duration_us,
        sample_idx:     sample_idx,
        keyframe:       pkt.keyframe,
        from_unpack:    false,
        is_mp4_nonfrag: true,
        valid:          true,
    };
    return false, AvStatus.Ok;
}

fn av_pull_streaming_raw(s: AvSession&, raw: AvRawVideoPacket&) -> bool, AvStatus {
    raw = AvRawVideoPacket {};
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
    let use_unpack = s.info.container == AvContainer.Webm && kometa_tv::webm_needs_unpack(s.webm.info);
    if use_unpack && !kometa_tv::webm_unpack_packet(
        s.webm.info, pkt.slice(s.video_io_buf[..]), s.unpack_buf, AV_WEBM_MAX_UNPACK,
    ) {
        return true, av_fail_video(s, kometa_video::VideoError.CorruptedBitstream);
    }
    raw = AvRawVideoPacket {
        off:            if use_unpack { 0 } else { pkt.data_off },
        len:            if use_unpack { s.unpack_buf.len } else { pkt.data_len },
        pts_us:         pkt.pts_us,
        duration_us:    pkt.duration_us,
        sample_idx:     -1,
        keyframe:       pkt.keyframe,
        from_unpack:    use_unpack,
        is_mp4_nonfrag: false,
        valid:          true,
    };
    return false, AvStatus.Ok;
}

fn av_pull_video_packet_raw(s: AvSession&, raw: AvRawVideoPacket&) -> bool, AvStatus {
    if s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented {
        return av_pull_mp4_nonfrag_raw(s, raw);
    }
    return av_pull_streaming_raw(s, raw);
}

fn av_raw_video_packet_slice(s: const AvSession&, raw: const AvRawVideoPacket&) -> const u8[:] {
    if raw.from_unpack { return s.unpack_buf[..]; }
    return kometa_tv::slice_range(s.video_io_buf[..], raw.off, raw.len);
}

fn av_commit_video_decode(
    s:    AvSession&,
    vid:  const kometa_tv::VideoCodecWork&,
    frm:  const kometa_video::VideoFrame&,
    raw:  const AvRawVideoPacket&,
    derr: kometa_video::VideoError,
    got:  bool,
) -> bool, AvStatus {
    guard kometa_video::ok(derr) else { return true, av_fail_video(s, derr); }
    if raw.is_mp4_nonfrag && raw.keyframe { s.cur_gop_kidx = raw.sample_idx; }
    let h, dst = av_after_video_decode(s, vid, frm, got);
    if !raw.is_mp4_nonfrag { av_compact_streaming(s, AV_COMPACT_THRESH); }
    return h, dst;
}

fn av_step_mp4_nonfrag_ex(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    telem:     kometa_video::FrameTelemetry&,
    use_telem: bool,
) -> bool, AvStatus {
    var raw = AvRawVideoPacket {};
    let done, st = av_pull_mp4_nonfrag_raw(s, raw);
    if done || !raw.valid { return done, st; }
    var got = false;
    let pkt_slice = av_raw_video_packet_slice(s, raw);
    let derr = av_decode_pkt_maybe_telem(
        s, vid, pkt_slice, frm, got, raw.pts_us, raw.duration_us, telem, use_telem,
    );
    return av_commit_video_decode(s, vid, frm, raw, derr, got);
}

fn av_step_streaming_video_ex(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    telem:     kometa_video::FrameTelemetry&,
    use_telem: bool,
) -> bool, AvStatus {
    var raw = AvRawVideoPacket {};
    let done, st = av_pull_streaming_raw(s, raw);
    if done || !raw.valid { return done, st; }
    var got = false;
    let pkt_slice = av_raw_video_packet_slice(s, raw);
    let derr = av_decode_pkt_maybe_telem(
        s, vid, pkt_slice, frm, got, raw.pts_us, raw.duration_us, telem, use_telem,
    );
    return av_commit_video_decode(s, vid, frm, raw, derr, got);
}

fn av_export_anim_frame(
    s:         AvSession&,
    vid:       const kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    meta:      const kometa_tv::AnimFrameMeta&,
    telem:     kometa_video::FrameTelemetry&,
    use_telem: bool,
) -> AvStatus {
    s.last_video_pts_us = meta.pts_us;
    let err = kometa_video::export_rgba8_frame(
        frm, meta.width, meta.height, vid.anim_canvas.rgba[..],
        meta.pts_us, meta.delay_us, meta.frame_index == 0,
    );
    guard kometa_video::ok(err) else { return av_fail_video(s, err); }
    if use_telem && s.telemetry_enabled && telem.enabled {
        kometa_video::telemetry_reset_frame(
            telem, meta.width as! i32, meta.height as! i32, 16, 0, kometa_video::CodecFrameType.Intra,
        );
        kometa_video::bitrate_history_push(
            s.bitrate_hist, 0, meta.delay_us, kometa_video::CodecFrameType.Intra, 0,
        );
    }
    return AvStatus.VideoFrame;
}

fn av_step_anim_video_ex(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    telem:     kometa_video::FrameTelemetry&,
    use_telem: bool,
) -> bool, AvStatus {
    if !s.anim_canvas_ready {
        let bg: u32 = if s.anim.format == kometa_tv::AnimImageFormat.Webp { s.anim.webp.bg_rgba } else { 0 };
        let cst = kometa_tv::anim_init_canvas(vid.anim_canvas, s.info.width, s.info.height, bg);
        guard cst.ok() else { return true, av_fail_video(s, kometa_video::VideoError.InvalidDimensions); }
        s.anim_canvas_ready = true;
    }
    var meta = kometa_tv::AnimFrameMeta {};
    let ast = kometa_tv::anim_next_frame(s.anim, s.video_io_buf[..], vid.anim_canvas, vid.vp8, frm, meta);
    if ast == kometa_tv::DemuxStatus.End {
        if s.seek_preroll_us >= 0 && s.has_preroll_last {
            s.seek_preroll_us = -1;
            s.has_preroll_last = false;
            return true, av_export_anim_frame(s, vid, frm, s.anim_last_meta, telem, use_telem);
        }
        s.video_eos = true;
        return true, AvStatus.Eos;
    }
    guard ast.ok() else { return true, av_fail_video(s, kometa_video::VideoError.CorruptedBitstream); }
    if s.seek_preroll_us >= 0 && meta.pts_us + meta.delay_us <= s.seek_preroll_us {
        s.has_preroll_last = true;
        s.anim_last_meta = meta;
        return false, AvStatus.Ok;
    }
    s.seek_preroll_us = -1;
    s.has_preroll_last = false;
    return true, av_export_anim_frame(s, vid, frm, meta, telem, use_telem);
}

fn av_step_video_once_ex(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    telem:     kometa_video::FrameTelemetry&,
    use_telem: bool,
) -> bool, AvStatus {
    let handled, dst = av_drain_or_flush_step(s, vid, frm);
    if handled { return true, dst; }
    if s.info.container == AvContainer.AnimImage {
        return av_step_anim_video_ex(s, vid, frm, telem, use_telem);
    }
    if s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented {
        return av_step_mp4_nonfrag_ex(s, vid, frm, telem, use_telem);
    }
    return av_step_streaming_video_ex(s, vid, frm, telem, use_telem);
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

fn av_step_video_slice_iter_ex(
    s:                 AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    out:               kometa_video::VideoFrame&,
    telem:             kometa_video::FrameTelemetry&,
    use_telem:         bool,
    flush_if_draining: bool,
) -> bool, AvStatus {
    let done, st = av_step_video_once_ex(s, vid, out, telem, use_telem);
    if done { return true, st; }
    if flush_if_draining && (s.video_draining || av_has_buffered_h264_output(s, vid)) {
        let fdone, fst = av_flush_draining_frame(s, vid, out);
        if fdone { return true, fst; }
    }
    if s.video_eos && !s.video_draining && !s.video_flushing { return true, AvStatus.Eos; }
    return false, AvStatus.Ok;
}

fn av_step_video_slice_run(
    s:                 AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    out:               kometa_video::VideoFrame&,
    telem:             kometa_video::FrameTelemetry&,
    use_telem:         bool,
    max_steps:         i64,
    flush_if_draining: bool,
) -> AvStatus {
    guard s.ready && s.phase == AvPhase.Streaming else { return AvStatus.Error; }
    if s.video_error { return AvStatus.Error; }
    if s.video_eos && !s.video_draining && !s.video_flushing { return AvStatus.Eos; }
    let steps = if max_steps > 0 { max_steps } else { 1 };
    for _ in steps {
        let done, st = av_step_video_slice_iter_ex(s, vid, out, telem, use_telem, flush_if_draining);
        if done { return st; }
    }
    return AvStatus.Ok;
}

// Advances video demuxing and decoding by at most `max_steps` iterations, optionally flushing a buffered keyframe.
fn av_step_video_slice(
    s:                 AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    out:               kometa_video::VideoFrame&,
    max_steps:         i64,
    flush_if_draining: bool,
) -> AvStatus {
    var dummy = kometa_video::FrameTelemetry { .. };
    return av_step_video_slice_run(s, vid, out, dummy, false, max_steps, flush_if_draining);
}

// Opt-in telemetry variant of `av_step_video_slice`; falls back to zero-overhead decode when `!s.telemetry_enabled`.
fn av_step_video_slice_with_telemetry(
    s:                 AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    out:               kometa_video::VideoFrame&,
    telem:             kometa_video::FrameTelemetry&,
    max_steps:         i64,
    flush_if_draining: bool,
) -> AvStatus {
    telem.enabled = s.telemetry_enabled;
    return av_step_video_slice_run(s, vid, out, telem, s.telemetry_enabled, max_steps, flush_if_draining);
}

// Advances video demuxing and decoding until a frame is ready in `out`, input is needed, or EOS.
fn av_step_video(s: AvSession&, vid: kometa_tv::VideoCodecWork&, out: kometa_video::VideoFrame&) -> AvStatus {
    guard s.ready && s.phase == AvPhase.Streaming else { return AvStatus.Error; }
    if s.video_error { return AvStatus.Error; }
    if s.video_eos && !s.video_draining && !s.video_flushing { return AvStatus.Eos; }
    var dummy = kometa_video::FrameTelemetry { .. };
    loop {
        let done, st = av_step_video_once_ex(s, vid, out, dummy, false);
        if done { return st; }
    }
}

// Opt-in telemetry variant of `av_step_video`; updates `telem` and `s.bitrate_hist` when `s.telemetry_enabled` is true.
fn av_step_video_with_telemetry(
    s:     AvSession&,
    vid:   kometa_tv::VideoCodecWork&,
    out:   kometa_video::VideoFrame&,
    telem: kometa_video::FrameTelemetry&,
) -> AvStatus {
    guard s.ready && s.phase == AvPhase.Streaming else { return AvStatus.Error; }
    if s.video_error { return AvStatus.Error; }
    if s.video_eos && !s.video_draining && !s.video_flushing { return AvStatus.Eos; }
    telem.enabled = s.telemetry_enabled;
    let use_telem = s.telemetry_enabled;
    loop {
        let done, st = av_step_video_once_ex(s, vid, out, telem, use_telem);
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

// Opt-in telemetry variant of `av_step_audio`; feeds `analyzer` when `s.telemetry_enabled` is true.
fn av_step_audio_with_analyzer(
    s:        AvSession&,
    work:     AvWork&,
    out_pcm:  f32[:],
    analyzer: AudioAnalyzer&,
) -> i64, AvStatus {
    let frames, st = av_step_audio(s, work, out_pcm);
    if st == AvStatus.AudioPcm && s.telemetry_enabled && frames > 0 {
        let ch: i64 = if s.info.channels > 0 { s.info.channels } else { 2 };
        audio_analyzer_push_pcm(analyzer, out_pcm, frames, ch);
    }
    return frames, st;
}

fn av_find_webm_cue_before_us(
    cues:      const kometa_tv::WebmCuePoint[:],
    target_us: i64,
    min_off:   i64 = 0,
    file_size: i64 = -1,
) -> i64, bool {
    var best_off: i64 = -1;
    var best_pts: i64 = -1;
    var found = false;
    let n = cues.len;
    for i in n {
        let cp = cues[i];
        if cp.cluster_off < min_off || (file_size >= 0 && cp.cluster_off >= file_size) { continue; }
        if cp.pts_us > target_us || (found && cp.pts_us < best_pts) { continue; }
        best_pts = cp.pts_us;
        best_off = cp.cluster_off;
        found = true;
    }
    return best_off, found;
}

fn av_seek_webm_buf_off(s: const AvSession&, tgt: i64) -> i64, bool {
    guard s.webm_cues_buf.len > 0 else { return 0, false; }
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
    return coff, ok_c;
}

fn av_seek_webm_jump_off(s: const AvSession&, tgt: i64) -> i64 {
    let base_off = s.webm_first_cluster_off;
    guard s.webm_cues_loaded else { return base_off; }
    let min_off = if base_off > s.webm_seg_data_start { base_off } else { s.webm_seg_data_start };
    if s.webm_cues.len > 0 {
        let coff, ok_c = av_find_webm_cue_before_us(s.webm_cues[..], tgt, min_off, s.file_size);
        return if ok_c { coff } else { base_off };
    }
    let coff, ok_c = av_seek_webm_buf_off(s, tgt);
    if ok_c && coff >= min_off { return coff; }
    return base_off;
}

fn av_seek_webm(s: AvSession&, tgt: i64) {
    let safe_tgt = if tgt > 0 { tgt } else { 0 };
    let jump_off = av_seek_webm_jump_off(s, safe_tgt);
    kometa_tv::webm_reset_at_window(s.webm, jump_off, jump_off, s.webm_seg_end, s.webm_seg_unknown);
    s.video_io_start = jump_off;
    s.seek_preroll_us = safe_tgt;
    av_sync_skip_export_before_us(s);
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
    s.ckpt_skip_all = false;
    s.cur_gop_kidx = -1;
    s.last_video_pts_us = -1;
    s.unpack_buf.clear();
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
    av_sync_skip_export_before_us(s);
}

fn av_can_fast_fwd_mp4(s: const AvSession&, kidx: i64, tgt: i64) -> bool {
    guard kidx >= 0 && kidx == s.cur_gop_kidx else { return false; }
    guard s.last_video_pts_us >= 0 && tgt > s.last_video_pts_us else { return false; }
    guard s.mp4.pos > kidx && (s.mp4.pos < s.mp4.samples.len || s.video_draining) else { return false; }
    guard s.seek_preroll_us < 0 || tgt >= s.seek_preroll_us else { return false; }
    return !s.video_error && !s.video_eos && !s.video_flushing;
}

// Scans up to 24 packets in `[start..end)` and returns the minimum `pts_us`, or `AV_CLOCK_MAX_I64` if empty.
fn mp4_suffix_min_pts(samples: const kometa_tv::VideoPacket[:], start: i64, end: i64) -> i64 {
    let lim = if end < samples.len { end } else { samples.len };
    let s0 = if start > 0 { start } else { 0 };
    guard s0 >= 0 && s0 < lim && lim <= samples.len else { return AV_CLOCK_MAX_I64; }
    let hi = if s0 + 24 < lim { s0 + 24 } else { lim };
    var min_pts = samples[s0].pts_us;
    for i in (s0 + 1)..hi {
        let p = samples[i].pts_us;
        if p < min_pts { min_pts = p; }
    }
    return min_pts;
}

// Applies `ck` for a non-fragmented MP4 H.264 seek to `target_us` unless forward progress is already closer.
fn av_seek_mp4_with_ckpt(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    ck:        const SeekCkpt&,
    target_us: i64,
) -> bool {
    guard ckpt_session_ready_h264(s) && ck.valid && ck.kidx >= 0 else { return false; }
    let tgt = if target_us > 0 { target_us } else { 0 };
    let kidx = kometa_tv::mp4_find_seek_sample(s.mp4, tgt);
    guard kidx == ck.kidx && ck.max_coded_pts_us < tgt && ck.min_future_pts_us >= ck.max_coded_pts_us else {
        return false;
    }
    if av_can_fast_fwd_mp4(s, kidx, tgt) && ck.mp4_pos <= s.mp4.pos {
        return false;
    }
    guard ckpt_restore_h264(s, vid, ck, tgt) else { return false; }
    av_clock_on_audio_seek(s.clock, tgt, 0);
    return true;
}

fn av_seek_anim_video(s: AvSession&, vid: kometa_tv::VideoCodecWork&, tgt: i64) {
    let need_reset = tgt == 0 || tgt < s.anim.pts_us || s.video_eos || s.anim.ended || s.anim.frame_idx == 0;
    if s.anim_canvas_ready && need_reset {
        kometa_tv::anim_reset(s.anim, vid.anim_canvas);
    }
    av_reset_video_decode_flags(s, vid, true);
    s.seek_preroll_us = if tgt > 0 { tgt } else { -1 };
}

fn av_seek_video(s: AvSession&, vid: kometa_tv::VideoCodecWork&, tgt: i64) {
    if s.info.container == AvContainer.AnimImage {
        av_seek_anim_video(s, vid, tgt);
        return;
    }
    if s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented {
        let kidx = kometa_tv::mp4_find_seek_sample(s.mp4, tgt);
        if av_can_fast_fwd_mp4(s, kidx, tgt) {
            s.seek_preroll_us = tgt;
            s.has_preroll_last = false;
            s.ckpt_skip_all = false;
            av_sync_skip_export_before_us(s);
            return;
        }
        av_seek_mp4_to_kidx(s, vid, kidx, tgt);
        return;
    }
    av_reset_video_decode_flags(s, vid, false);
    if s.info.container == AvContainer.Mp4 {
        s.mp4.samples.clear();
        s.mp4.keyframes.clear();
        s.mp4.kf_stride = 1;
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
    if s.info.container == AvContainer.AnimImage && s.info.seekable {
        av_seek_video(s, vid, tgt);
        return 0, true;
    }
    if s.info.container == AvContainer.Webm && s.info.seekable {
        av_reset_video_decode_flags(s, vid, false);
        av_seek_webm(s, tgt);
        s.seek_preroll_us = -1;
        av_sync_skip_export_before_us(s);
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
        guard ok else { return av_fail(s); }
        let chunk = kometa_tv::slice_range(raw, off, take);
        guard chunk.len == take else { return av_fail(s); }
        st = av_feed_video_read(s, vid, off, chunk);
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
        guard ok else { return av_fail(s); }
        let chunk = kometa_tv::slice_range(raw, off, take);
        guard chunk.len == take else { return av_fail(s); }
        st = av_feed_read(s, vid, work, off, chunk);
    }
    return st;
}

var g_default_av_frame:     kometa_video::VideoFrame   = kometa_video::VideoFrame { .. };
var g_default_av_audio_ds:  kometa::DeckSource         = kometa::DeckSource { .. };
var g_default_av_audio_dec: kometa_codec::AudioDecoder = kometa_codec::AudioDecoder { .. };

// Returns an `AvWork` wired to module-owned default frame and audio workspaces.
fn default_av_work() -> AvWork {
    return AvWork {
        frame:     g_default_av_frame,
        audio_ds:  g_default_av_audio_ds,
        audio_dec: g_default_av_audio_dec,
    };
}

fn av_pump_mem(
    s:       AvSession&,
    vid:     kometa_tv::VideoCodecWork&,
    work:    AvWork&,
    raw:     const u8[:],
    init_st: AvStatus,
) -> AvStatus {
    var st = init_st;
    while st == AvStatus.NeedRead {
        let off, take, ok = av_memory_next_slice(s, raw);
        guard ok else { return av_fail(s); }
        let chunk = kometa_tv::slice_range(raw, off, take);
        guard chunk.len == take else { return av_fail(s); }
        st = av_feed_read(s, vid, work, off, chunk);
    }
    return st;
}

// Opens an in-memory container slice for video-only playback using `vid`.
fn open_video_bytes(s: AvSession&, vid: kometa_tv::VideoCodecWork&, raw: const u8[:]) -> AvStatus {
    return av_open_video_memory(s, vid, raw);
}

// Opens an in-memory container slice for dual-track A/V playback using `vid` and `work`.
fn open_av_bytes(
    s:              AvSession&,
    vid:            kometa_tv::VideoCodecWork&,
    work:           AvWork&,
    raw:            const u8[:],
    downmix_stereo: bool = true,
) -> AvStatus {
    return av_open_memory(s, vid, work, raw, downmix_stereo);
}

// Reads `path` into `raw_out` and opens it for video-only playback using `vid`.
fn open_video_file(s: AvSession&, vid: kometa_tv::VideoCodecWork&, path: const u8[:], raw_out: u8[>..]&) -> AvStatus {
    raw_out.clear();
    guard read_file(path, raw_out) && raw_out.len > 0 else { return av_fail(s); }
    return av_open_video_memory(s, vid, raw_out[..]);
}

// Reads `path` into `raw_out` and opens it for dual-track A/V playback using `vid` and `work`.
fn open_av_file(
    s:              AvSession&,
    vid:            kometa_tv::VideoCodecWork&,
    work:           AvWork&,
    path:           const u8[:],
    raw_out:        u8[>..]&,
    downmix_stereo: bool = true,
) -> AvStatus {
    raw_out.clear();
    guard read_file(path, raw_out) && raw_out.len > 0 else { return av_fail(s); }
    return av_open_memory(s, vid, work, raw_out[..], downmix_stereo);
}

// Advances video decoding on `s`/`vid` (fulfilling `NeedRead` from `raw`) until a frame is in `frm`, EOS, or error.
fn decode_next_frame(
    s:   AvSession&,
    vid: kometa_tv::VideoCodecWork&,
    frm: kometa_video::VideoFrame&,
    raw: const u8[:],
) -> AvStatus {
    loop {
        let st = av_step_video(s, vid, frm);
        if st == AvStatus.NeedRead {
            var w = AvWork {
                frame:     frm,
                audio_ds:  g_default_av_audio_ds,
                audio_dec: g_default_av_audio_dec,
            };
            let fst = av_pump_mem(s, vid, w, raw, st);
            guard fst == AvStatus.Ok else { return fst; }
            continue;
        }
        return st;
    }
}

// Advances video decoding on `s`/`vid` into `frm` and writes packed RGBA8/BGRA8 pixels into `rgba_out`, growing it as needed.
fn decode_next_rgba(
    s:        AvSession&,
    vid:      kometa_tv::VideoCodecWork&,
    frm:      kometa_video::VideoFrame&,
    raw:      const u8[:],
    rgba_out: u8[>..]&,
    order:    kometa_video::RgbaOrder = kometa_video::RgbaOrder.Rgba,
) -> AvStatus {
    let st = decode_next_frame(s, vid, frm, raw);
    if st != AvStatus.VideoFrame { return st; }
    let w = frm.width;
    let h = frm.height;
    let need = w * h * 4;
    guard w > 0 && h > 0 && need > 0 else { return av_fail(s); }
    if rgba_out.len < need {
        rgba_out.resize(need, 0);
    }
    let rerr = kometa_video::to_rgba8(frm, rgba_out[0..need], 0, order);
    guard kometa_video::ok(rerr) else { return av_fail_video(s, rerr); }
    return AvStatus.VideoFrame;
}

// Seeks `s`/`vid`/`work` to `target_ms` milliseconds, fulfilling any audio seek reads from `raw`.
fn av_seek_ms(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    work:      AvWork&,
    raw:       const u8[:],
    target_ms: i64,
) -> AvStatus {
    let tgt_us: i64 = if target_ms > 0 { target_ms * 1000 } else { 0 };
    let st = av_seek_us(s, vid, work, tgt_us);
    if st == AvStatus.NeedRead {
        return av_pump_mem(s, vid, work, raw, st);
    }
    return st;
}
