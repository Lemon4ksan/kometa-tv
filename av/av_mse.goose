// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Sans-IO split video/audio DASH/MSE buffer session supporting fMP4 and WebM streams.
namespace kometa_av;

const MSE_MAX_WEBM_UNPACK: i64 = 16777216;

// Container format detected for an individual MSE video or audio SourceBuffer.
enum MseTrackContainer {
    None,
    Mp4,
    Webm,
}

// Status returned by split MSE append and decode step operations.
enum MseStatus {
    Ok,
    NeedMoreData,
    VideoFrame,
    AudioPcm,
    Reconfigured,
    Eos,
    Error,
}

// Appendable byte buffer and playback state for the video track.
struct MseVideoBuffer {
    active:      bool                       = false,
    container:   MseTrackContainer          = MseTrackContainer.None,
    codec:       kometa_tv::VideoCodec      = kometa_tv::VideoCodec.Unknown,
    width:       i64                        = 0,
    height:      i64                        = 0,
    eos:         bool                       = false,
    flushing:    bool                       = false,
    draining:    bool                       = false,
    errored:     bool                       = false,
    last_pts_us: i64                        = -1,
    webm:        kometa_tv::WebmVideoCursor = kometa_tv::WebmVideoCursor { .. },
    buf:         u8[>..]                    = [],
}

// Appendable byte buffer and playback state for the audio track.
struct MseAudioBuffer {
    active:      bool                          = false,
    container:   MseTrackContainer             = MseTrackContainer.None,
    sample_rate: u32                           = 0,
    channels:    u8                            = 0,
    eos:         bool                          = false,
    demux_eos:   bool                          = false,
    errored:     bool                          = false,
    last_pts_us: i64                           = -1,
    webm:        kometa_tv::WebmVideoCursor    = kometa_tv::WebmVideoCursor { .. },
    webm_track:  kometa_tv::WebmAudioTrackInfo = kometa_tv::WebmAudioTrackInfo { .. },
    buf:         u8[>..]                       = [],
}

var g_default_mse_audio_dec: kometa_codec::AudioDecoder = kometa_codec::AudioDecoder { .. };

// Stateful Sans-IO split DASH/MSE session coordinating independent video/audio tracks over one `AvClock`.
root struct MseSplitSession {
    video:          MseVideoBuffer              = MseVideoBuffer { .. },
    audio:          MseAudioBuffer              = MseAudioBuffer { .. },
    video_mp4:      kometa_tv::Mp4VideoCursor   = kometa_tv::Mp4VideoCursor { .. },
    audio_mp4:      kometa_tv::Mp4AudioCursor   = kometa_tv::Mp4AudioCursor { .. },
    video_unpack:   u8[>..]                     = [],
    dec:            kometa_tv::VideoDecoder     = kometa_tv::VideoDecoder { .. },
    audio_dec:      kometa_codec::AudioDecoder& = g_default_mse_audio_dec,
    clock:          AvClock                     = AvClock { .. },
    downmix_stereo: bool                        = true,
}

fn mse_to_lower(c: u8) -> u8 {
    if c >= 'A' && c <= 'Z' { return c + 32; }
    return c;
}

fn mse_is_space(c: u8) -> bool {
    return c == ' ' || c == '\t' || c == '\r' || c == '\n';
}

fn mse_trim_ascii(s: const u8[:]) -> const u8[:] {
    var lo: i64 = 0;
    var hi = s.len;
    while lo < hi && mse_is_space(s[lo]) { lo += 1; }
    while hi > lo && mse_is_space(s[hi - 1]) { hi -= 1; }
    guard lo <= hi && hi <= s.len else { return s[0..0]; }
    return s[lo..hi];
}

fn mse_eq_ci(a: const u8[:], b_lower: const u8[:]) -> bool {
    guard a.len == b_lower.len else { return false; }
    for i in a.len {
        if mse_to_lower(a[i]) != b_lower[i] { return false; }
    }
    return true;
}

fn mse_starts_ci(s: const u8[:], prefix_lower: const u8[:]) -> bool {
    guard s.len >= prefix_lower.len else { return false; }
    return mse_eq_ci(s[0..prefix_lower.len], prefix_lower);
}

fn mse_has_suffix_ci(s: const u8[:], prefix_lower: const u8[:]) -> bool {
    return s.len > prefix_lower.len && mse_starts_ci(s, prefix_lower);
}

fn mse_strip_quotes(raw: const u8[:]) -> const u8[:] {
    let s = mse_trim_ascii(raw);
    let n = s.len;
    if n >= 2 && ((s[0] == '"' && s[n - 1] == '"') || (s[0] == '\'' && s[n - 1] == '\'')) {
        return mse_trim_ascii(s[1..n - 1]);
    }
    return s;
}

fn mse_find_byte(s: const u8[:], start: i64, ch: u8) -> i64 {
    let n = s.len;
    var i = if start >= 0 { start } else { 0 };
    while i < n {
        if s[i] == ch { return i; }
        i += 1;
    }
    return n;
}

fn mse_parse_codecs_param(params: const u8[:]) -> const u8[:], bool {
    var pos: i64 = 0;
    let n = params.len;
    while pos < n {
        let semi = mse_find_byte(params, pos, ';');
        let part = mse_trim_ascii(params[pos..semi]);
        pos = if semi < n { semi + 1 } else { n };
        if part.len == 0 { continue; }
        let eq = mse_find_byte(part, 0, '=');
        if eq >= part.len { continue; }
        let k = mse_trim_ascii(part[0..eq]);
        if mse_eq_ci(k, "codecs") {
            let v = mse_strip_quotes(part[eq + 1..]);
            return v, v.len > 0;
        }
    }
    return params[0..0], false;
}

fn mse_is_mp4_video_codec(c: const u8[:]) -> bool {
    return mse_has_suffix_ci(c, "avc1.") || mse_has_suffix_ci(c, "vp09.") ||
        mse_has_suffix_ci(c, "av01.");
}

fn mse_is_webm_video_codec(c: const u8[:]) -> bool {
    return mse_eq_ci(c, "vp8") || mse_eq_ci(c, "vp9") ||
        mse_has_suffix_ci(c, "vp09.") || mse_has_suffix_ci(c, "av01.");
}

fn mse_is_mp4_audio_codec(c: const u8[:]) -> bool {
    return mse_has_suffix_ci(c, "mp4a.40.") || mse_eq_ci(c, "opus") || mse_eq_ci(c, "flac");
}

fn mse_is_webm_audio_codec(c: const u8[:]) -> bool {
    return mse_eq_ci(c, "opus") || mse_eq_ci(c, "vorbis");
}

fn mse_codec_allowed(c: const u8[:], is_video: bool, is_webm: bool, saw_video: bool&) -> bool {
    let v_ok = if is_webm { mse_is_webm_video_codec(c) } else { mse_is_mp4_video_codec(c) };
    let a_ok = if is_webm { mse_is_webm_audio_codec(c) } else { mse_is_mp4_audio_codec(c) };
    if !is_video { return a_ok; }
    if v_ok {
        saw_video = true;
        return true;
    }
    return a_ok;
}

fn mse_check_codec_list(codecs: const u8[:], is_video: bool, is_webm: bool) -> bool {
    var pos: i64 = 0;
    let n = codecs.len;
    var count: i64 = 0;
    var saw_video = false;
    while pos < n {
        let comma = mse_find_byte(codecs, pos, ',');
        let item = mse_trim_ascii(codecs[pos..comma]);
        guard item.len > 0 else { return false; }
        guard mse_codec_allowed(item, is_video, is_webm, saw_video) else { return false; }
        count += 1;
        if comma >= n { break; }
        pos = comma + 1;
        guard pos < n else { return false; }
    }
    return count > 0 && (!is_video || saw_video);
}

// Returns true when `mime` names a supported YouTube DASH/MSE container and codec combination.
fn av_mse_is_type_supported(mime: const u8[:]) -> bool {
    let trimmed = mse_trim_ascii(mime);
    guard trimmed.len > 0 else { return false; }
    let semi = mse_find_byte(trimmed, 0, ';');
    let essence = mse_trim_ascii(trimmed[0..semi]);
    guard semi < trimmed.len else { return false; }
    let codecs, has_codecs = mse_parse_codecs_param(trimmed[semi + 1..]);
    guard has_codecs else { return false; }
    if mse_eq_ci(essence, "video/mp4") { return mse_check_codec_list(codecs, true, false); }
    if mse_eq_ci(essence, "video/webm") { return mse_check_codec_list(codecs, true, true); }
    if mse_eq_ci(essence, "audio/mp4") { return mse_check_codec_list(codecs, false, false); }
    if mse_eq_ci(essence, "audio/webm") { return mse_check_codec_list(codecs, false, true); }
    return false;
}

fn mse_detect_container(bytes: const u8[:]) -> MseTrackContainer {
    if kometa_tv::webm_probe(bytes) { return MseTrackContainer.Webm; }
    if kometa_tv::looks_like_mp4_hdr(bytes) { return MseTrackContainer.Mp4; }
    return MseTrackContainer.None;
}

fn mse_map_demux_err(st: kometa_tv::DemuxStatus) -> MseStatus {
    if st == kometa_tv::DemuxStatus.NeedMoreInput { return MseStatus.NeedMoreData; }
    return MseStatus.Error;
}

fn mse_webm_nal_len(codec: kometa_tv::VideoCodec, extra: const u8[:]) -> i32 {
    guard codec == kometa_tv::VideoCodec.H264 && extra.len >= 7 && extra[0] == 1 else { return 4; }
    let len_m1: i32 = extra[4] & 3;
    return len_m1 + 1;
}

fn mse_commit_video_buf(
    s:          MseSplitSession&,
    container:  MseTrackContainer,
    codec:      kometa_tv::VideoCodec,
    w:          i64,
    h:          i64,
    init_bytes: const u8[:],
) {
    s.video.active = true;
    s.video.container = container;
    s.video.codec = codec;
    s.video.width = w;
    s.video.height = h;
    s.video.eos = false;
    s.video.flushing = false;
    s.video.draining = false;
    s.video.errored = false;
    s.video.last_pts_us = -1;
    s.video_unpack.clear();
    s.video.buf.clear();
    s.video.buf.append(init_bytes);
}

fn mse_open_video_mp4(
    s:          MseSplitSession&,
    vid:        kometa_tv::VideoCodecWork&,
    init_bytes: const u8[:],
) -> MseStatus {
    var cur = kometa_tv::Mp4VideoCursor { .. };
    let st = kometa_tv::mp4_open_video(cur, init_bytes);
    guard st.ok() else { return mse_map_demux_err(st); }
    let extra = kometa_tv::mp4_extra_slice(cur.info, init_bytes);
    let derr = s.dec.init_with_extradata(vid, cur.info.codec, extra, cur.info.nal_len_size);
    guard kometa_video::ok(derr) else { return MseStatus.Error; }
    let was_active = s.video.active;
    s.video.webm = kometa_tv::WebmVideoCursor { .. };
    s.video_mp4 = copy(cur);
    mse_commit_video_buf(s, MseTrackContainer.Mp4, cur.info.codec, cur.info.width, cur.info.height, init_bytes);
    return if was_active { MseStatus.Reconfigured } else { MseStatus.Ok };
}

fn mse_open_video_webm(
    s:          MseSplitSession&,
    vid:        kometa_tv::VideoCodecWork&,
    init_bytes: const u8[:],
) -> MseStatus {
    let cur, st = kometa_tv::webm_open_video(init_bytes);
    guard st.ok() else { return mse_map_demux_err(st); }
    let extra = kometa_tv::codec_private_slice(cur.info, init_bytes);
    let nal_len = mse_webm_nal_len(cur.info.video.codec, extra);
    let derr = s.dec.init_with_extradata(vid, cur.info.video.codec, extra, nal_len);
    guard kometa_video::ok(derr) else { return MseStatus.Error; }
    let was_active = s.video.active;
    kometa_tv::mp4_reset_cursor(s.video_mp4);
    s.video.webm = cur;
    mse_commit_video_buf(
        s, MseTrackContainer.Webm, cur.info.video.codec,
        cur.info.video.width, cur.info.video.height, init_bytes,
    );
    return if was_active { MseStatus.Reconfigured } else { MseStatus.Ok };
}

fn mse_webm_audio_scan_child(
    src:      const u8[:],
    ch:       kometa_tv::EbmlElement,
    decl_end: i64,
    scan_end: i64,
    info:     kometa_tv::WebmInfo&,
) -> bool, kometa_tv::DemuxStatus {
    if ch.id == kometa_tv::ID_INFO || ch.id == kometa_tv::ID_TRACKS {
        guard !ch.unknown_size && decl_end <= scan_end else {
            return true, kometa_tv::DemuxStatus.NeedMoreInput;
        }
        let ok = if ch.id == kometa_tv::ID_INFO {
            kometa_tv::webm_parse_info(src, ch, info)
        } else {
            kometa_tv::webm_parse_tracks(src, ch, info)
        };
        return !ok, if ok { kometa_tv::DemuxStatus.Ok } else { kometa_tv::DemuxStatus.InvalidHeader };
    }
    if ch.id == kometa_tv::ID_CLUSTER {
        if info.first_cluster_offset < 0 { info.first_cluster_offset = ch.hdr_start; }
        return info.audio_track_count > 0, kometa_tv::DemuxStatus.Ok;
    }
    if ch.unknown_size || decl_end > scan_end { return true, kometa_tv::DemuxStatus.Ok; }
    return false, kometa_tv::DemuxStatus.Ok;
}

fn mse_webm_audio_scan_children(
    src:      const u8[:],
    start:    i64,
    scan_end: i64,
    info:     kometa_tv::WebmInfo&,
) -> kometa_tv::DemuxStatus {
    var sp = start;
    info.scan_pos = sp;
    while sp < scan_end {
        info.scan_pos = sp;
        let ch, decl_end, st_c = kometa_tv::ebml_peek_header(src, sp, scan_end, true);
        if st_c == kometa_tv::DemuxStatus.End { return kometa_tv::DemuxStatus.Ok; }
        if !st_c.ok() {
            let ready = info.has_tracks && info.audio_track_count > 0;
            if ready && (info.first_cluster_offset >= 0 || st_c == kometa_tv::DemuxStatus.NeedMoreInput) {
                return kometa_tv::DemuxStatus.Ok;
            }
            return st_c;
        }
        let stop, c_st = mse_webm_audio_scan_child(src, ch, decl_end, scan_end, info);
        guard c_st.ok() else { return c_st; }
        if stop { return kometa_tv::DemuxStatus.Ok; }
        sp = decl_end;
        info.scan_pos = sp;
    }
    return kometa_tv::DemuxStatus.Ok;
}

fn mse_webm_pick_audio_track(info: const kometa_tv::WebmInfo&) -> kometa_tv::WebmAudioTrackInfo, bool {
    let cnt: i64 = info.audio_track_count;
    guard cnt > 0 && cnt <= kometa_tv::WEBM_MAX_EXTRA_TRACKS else {
        return kometa_tv::WebmAudioTrackInfo { .. }, false;
    }
    for i in cnt {
        if info.audio_tracks[i].flag_default { return info.audio_tracks[i], true; }
    }
    return info.audio_tracks[0], true;
}

fn mse_webm_audio_parse_root(src: const u8[:], info: kometa_tv::WebmInfo&) -> kometa_tv::DemuxStatus {
    let ebml, st_e = kometa_tv::ebml_next_element(src, 0, src.len, true);
    guard st_e.ok() else { return st_e; }
    guard ebml.id == kometa_tv::ID_EBML && !ebml.unknown_size else {
        return kometa_tv::DemuxStatus.InvalidHeader;
    }
    guard kometa_tv::webm_parse_ebml_hdr(src, ebml, info) else {
        return kometa_tv::DemuxStatus.InvalidHeader;
    }
    let seg, seg_decl, st_s = kometa_tv::webm_find_segment(src, ebml.payload_end);
    guard st_s.ok() else { return st_s; }
    info.segment_data_start = seg.payload_start;
    info.segment_unknown = seg.unknown_size;
    info.segment_end = seg_decl;
    let scan_end = if seg.unknown_size || seg_decl > src.len { src.len } else { seg_decl };
    return mse_webm_audio_scan_children(src, seg.payload_start, scan_end, info);
}

fn mse_webm_init_cluster_pos(info: const kometa_tv::WebmInfo&, src_len: i64) -> i64 {
    if info.first_cluster_offset >= 0 { return info.first_cluster_offset; }
    if info.segment_unknown || info.segment_end > src_len { return info.scan_pos; }
    return -1;
}

fn mse_webm_open_audio_init(
    src:       const u8[:],
    out_track: kometa_tv::WebmAudioTrackInfo&,
) -> kometa_tv::WebmVideoCursor, kometa_tv::DemuxStatus {
    var info = kometa_tv::WebmInfo { .. };
    var cur = kometa_tv::WebmVideoCursor { .. };
    let sc_st = mse_webm_audio_parse_root(src, info);
    guard sc_st.ok() else { return cur, sc_st; }
    let need_more = !info.has_tracks && info.first_cluster_offset < 0 &&
        (info.segment_unknown || info.segment_end > src.len);
    if need_more { return cur, kometa_tv::DemuxStatus.NeedMoreInput; }
    let tr, ok_tr = mse_webm_pick_audio_track(info);
    guard info.has_tracks && ok_tr else { return cur, kometa_tv::DemuxStatus.InvalidHeader; }
    out_track = tr;
    cur.info = info;
    cur.target_track = tr.track_number;
    cur.cluster_pos = mse_webm_init_cluster_pos(info, src.len);
    return cur, kometa_tv::DemuxStatus.Ok;
}

fn mse_sync_audio_clock(s: MseSplitSession&, def_sr: u32, def_ch: u32) {
    let si = s.audio_dec.stream_info;
    s.audio.sample_rate = if si.sample_rate > 0 { si.sample_rate } else { def_sr };
    s.audio.channels = if si.channels > 0 { si.channels } else { alt_channels_u8(def_ch) };
    if s.audio.sample_rate > 0 {
        if !s.clock.has_audio {
            s.clock.has_audio = true;
            s.clock.audio_base_us = s.clock.wall_pos_us;
            s.clock.audio_played_base = 0;
        }
        s.clock.sample_rate = s.audio.sample_rate;
    }
}

fn mse_commit_audio_buf(s: MseSplitSession&, container: MseTrackContainer, init_bytes: const u8[:]) {
    s.audio.active = true;
    s.audio.container = container;
    s.audio.eos = false;
    s.audio.demux_eos = false;
    s.audio.errored = false;
    s.audio.last_pts_us = -1;
    s.audio.buf.clear();
    s.audio.buf.append(init_bytes);
}

fn mse_open_audio_mp4(s: MseSplitSession&, init_bytes: const u8[:]) -> MseStatus {
    let cur, st = kometa_tv::mp4_open_audio_init(init_bytes, 0);
    guard st.ok() else { return mse_map_demux_err(st); }
    guard alt_init_mp4_decoder(s.audio_dec, cur.info) else {
        s.audio.errored = true;
        return MseStatus.Error;
    }
    s.audio_dec.downmix_stereo = s.downmix_stereo;
    let was_active = s.audio.active;
    s.audio.webm = kometa_tv::WebmVideoCursor { .. };
    s.audio.webm_track = kometa_tv::WebmAudioTrackInfo { .. };
    s.audio_mp4 = copy(cur);
    mse_commit_audio_buf(s, MseTrackContainer.Mp4, init_bytes);
    mse_sync_audio_clock(s, cur.info.sample_rate, cur.info.channels);
    return if was_active { MseStatus.Reconfigured } else { MseStatus.Ok };
}

fn mse_open_audio_webm(s: MseSplitSession&, init_bytes: const u8[:]) -> MseStatus {
    var tr = kometa_tv::WebmAudioTrackInfo { .. };
    let cur, st = mse_webm_open_audio_init(init_bytes, tr);
    guard st.ok() else { return mse_map_demux_err(st); }
    guard alt_init_webm_decoder(s.audio_dec, tr, init_bytes) else {
        s.audio.errored = true;
        return MseStatus.Error;
    }
    s.audio_dec.downmix_stereo = s.downmix_stereo;
    let was_active = s.audio.active;
    s.audio_mp4 = kometa_tv::Mp4AudioCursor { .. };
    s.audio.webm = cur;
    s.audio.webm_track = tr;
    mse_commit_audio_buf(s, MseTrackContainer.Webm, init_bytes);
    mse_sync_audio_clock(s, tr.sample_rate, tr.channels);
    return if was_active { MseStatus.Reconfigured } else { MseStatus.Ok };
}

// Resets `s` and clears video/audio buffers, decoders, and the shared `AvClock`.
fn mse_reset(s: MseSplitSession&, vid: kometa_tv::VideoCodecWork&) {
    s.dec.clear(vid);
    s.audio_dec.reset();
    s.video = MseVideoBuffer { .. };
    s.audio = MseAudioBuffer { .. };
    kometa_tv::mp4_reset_cursor(s.video_mp4);
    s.audio_mp4 = kometa_tv::Mp4AudioCursor { .. };
    s.video_unpack.clear();
    av_clock_init(s.clock, false, 0);
}

// Initializes or live-reconfigures the video track from fMP4 or WebM `init_bytes` without resetting audio or `AvClock`.
fn mse_append_video_init(
    s:          MseSplitSession&,
    vid:        kometa_tv::VideoCodecWork&,
    init_bytes: const u8[:],
) -> MseStatus {
    guard init_bytes.len > 0 else { return MseStatus.Error; }
    let cont = mse_detect_container(init_bytes);
    if cont == MseTrackContainer.Mp4 { return mse_open_video_mp4(s, vid, init_bytes); }
    if cont == MseTrackContainer.Webm { return mse_open_video_webm(s, vid, init_bytes); }
    return MseStatus.Error;
}

// Appends media segment bytes to the active video buffer.
fn mse_append_video_segment(s: MseSplitSession&, seg_bytes: const u8[:]) -> MseStatus {
    guard s.video.active && !s.video.errored && !s.video.eos else { return MseStatus.Error; }
    if seg_bytes.len > 0 { s.video.buf.append(seg_bytes); }
    return MseStatus.Ok;
}

// Initializes or reconfigures the audio track from fMP4 or WebM `init_bytes` and updates `s.clock`.
fn mse_append_audio_init(s: MseSplitSession&, init_bytes: const u8[:]) -> MseStatus {
    guard init_bytes.len > 0 else { return MseStatus.Error; }
    let cont = mse_detect_container(init_bytes);
    if cont == MseTrackContainer.Mp4 { return mse_open_audio_mp4(s, init_bytes); }
    if cont == MseTrackContainer.Webm { return mse_open_audio_webm(s, init_bytes); }
    return MseStatus.Error;
}

// Appends media segment bytes to the active audio buffer.
fn mse_append_audio_segment(s: MseSplitSession&, seg_bytes: const u8[:]) -> MseStatus {
    guard s.audio.active && !s.audio.errored && !s.audio.eos else { return MseStatus.Error; }
    if seg_bytes.len > 0 { s.audio.buf.append(seg_bytes); }
    return MseStatus.Ok;
}

fn mse_fail_video(s: MseSplitSession&) -> MseStatus {
    s.video.errored = true;
    return MseStatus.Error;
}

fn mse_video_can_continue(s: const MseSplitSession&) -> bool {
    guard !s.video.eos else { return false; }
    if s.video.container == MseTrackContainer.Mp4 { return s.video_mp4.is_fragmented; }
    if s.video.container == MseTrackContainer.Webm { return s.video.webm.info.segment_unknown; }
    return false;
}

fn mse_webm_cluster_at_eos(
    cur:     const kometa_tv::WebmVideoCursor&,
    buf_len: i64,
    at_eos:  bool,
) -> bool {
    return at_eos && cur.in_cluster && cur.cluster_unknown && cur.elem_pos >= buf_len;
}

fn mse_next_video_pkt(s: MseSplitSession&) -> kometa_tv::VideoPacket, kometa_tv::DemuxStatus {
    var pkt = kometa_tv::VideoPacket { .. };
    var pst = kometa_tv::DemuxStatus.InvalidHeader;
    if s.video.container == MseTrackContainer.Mp4 {
        pkt, pst = s.video_mp4.next(s.video.buf[..]);
    } else if s.video.container == MseTrackContainer.Webm {
        pkt, pst = s.video.webm.next(s.video.buf[..]);
        if pst == kometa_tv::DemuxStatus.NeedMoreInput &&
            mse_webm_cluster_at_eos(s.video.webm, s.video.buf.len, s.video.eos) {
            return pkt, kometa_tv::DemuxStatus.End;
        }
    }
    if pst == kometa_tv::DemuxStatus.End && mse_video_can_continue(s) {
        return pkt, kometa_tv::DemuxStatus.NeedMoreInput;
    }
    return pkt, pst;
}

fn mse_video_drain_step(
    s:   MseSplitSession&,
    vid: kometa_tv::VideoCodecWork&,
    out: kometa_video::VideoFrame&,
) -> bool, MseStatus {
    if s.video.draining {
        var got = false;
        let err = if s.video.flushing {
            s.dec.flush_frame(vid, out, got)
        } else {
            s.dec.drain_frame(vid, out, got)
        };
        guard kometa_video::ok(err) else { return true, mse_fail_video(s); }
        if got {
            s.video.last_pts_us = out.pts_us;
            return true, MseStatus.VideoFrame;
        }
        s.video.draining = false;
        if s.video.flushing { return true, MseStatus.Eos; }
        return false, MseStatus.Ok;
    }
    if s.video.flushing {
        var got = false;
        let err = s.dec.flush_frame(vid, out, got);
        guard kometa_video::ok(err) else { return true, mse_fail_video(s); }
        if got {
            s.video.last_pts_us = out.pts_us;
            return true, MseStatus.VideoFrame;
        }
        return true, MseStatus.Eos;
    }
    return false, MseStatus.Ok;
}

fn mse_decode_video_pkt(
    s:   MseSplitSession&,
    vid: kometa_tv::VideoCodecWork&,
    pkt: const kometa_tv::VideoPacket&,
    out: kometa_video::VideoFrame&,
) -> bool, MseStatus {
    let use_unpack = s.video.container == MseTrackContainer.Webm &&
        kometa_tv::webm_needs_unpack(s.video.webm.info);
    if use_unpack && !kometa_tv::webm_unpack_packet(
        s.video.webm.info, pkt.slice(s.video.buf[..]), s.video_unpack, MSE_MAX_WEBM_UNPACK,
    ) {
        return true, mse_fail_video(s);
    }
    let raw: const u8[:] = if use_unpack { s.video_unpack[..] } else { pkt.slice(s.video.buf[..]) };
    var got = false;
    let derr = s.dec.decode_packet(vid, raw, out, got, pkt.pts_us, pkt.duration_us);
    guard kometa_video::ok(derr) else { return true, mse_fail_video(s); }
    if s.dec.codec == kometa_tv::VideoCodec.H264 {
        s.video.draining = kometa_video::h264_dpb_pick_output(
            vid.h264_dpb, vid.h264.reorder_limit, false,
        ) >= 0;
    }
    if got {
        if out.width > 0 { s.video.width = out.width; }
        if out.height > 0 { s.video.height = out.height; }
        s.video.last_pts_us = out.pts_us;
        return true, MseStatus.VideoFrame;
    }
    return false, MseStatus.Ok;
}

fn mse_step_video_once(
    s:   MseSplitSession&,
    vid: kometa_tv::VideoCodecWork&,
    out: kometa_video::VideoFrame&,
) -> bool, MseStatus {
    let handled, dst = mse_video_drain_step(s, vid, out);
    if handled { return true, dst; }
    let pkt, pst = mse_next_video_pkt(s);
    if pst == kometa_tv::DemuxStatus.End {
        s.video.flushing = true;
        return false, MseStatus.Ok;
    }
    if pst == kometa_tv::DemuxStatus.NeedMoreInput {
        return true, if s.video.eos { mse_fail_video(s) } else { MseStatus.NeedMoreData };
    }
    guard pst.ok() else { return true, mse_fail_video(s); }
    return mse_decode_video_pkt(s, vid, pkt, out);
}

// Advances video demuxing and decoding until a frame is written to `out`, more data is needed, or EOS.
fn mse_step_video(
    s:   MseSplitSession&,
    vid: kometa_tv::VideoCodecWork&,
    out: kometa_video::VideoFrame&,
) -> MseStatus {
    guard s.video.active && !s.video.errored else { return MseStatus.Error; }
    loop {
        let done, st = mse_step_video_once(s, vid, out);
        if done { return st; }
    }
}

fn mse_audio_can_continue(s: const MseSplitSession&) -> bool {
    guard !s.audio.eos else { return false; }
    if s.audio.container == MseTrackContainer.Mp4 { return s.audio_mp4.is_fragmented; }
    if s.audio.container == MseTrackContainer.Webm { return s.audio.webm.info.segment_unknown; }
    return false;
}

fn mse_next_audio_pkt(s: MseSplitSession&) -> kometa_tv::VideoPacket, kometa_tv::DemuxStatus {
    var pkt = kometa_tv::VideoPacket { .. };
    var pst = kometa_tv::DemuxStatus.InvalidHeader;
    if s.audio.container == MseTrackContainer.Mp4 {
        pkt, pst = kometa_tv::mp4_audio_next(s.audio_mp4, s.audio.buf[..]);
    } else if s.audio.container == MseTrackContainer.Webm {
        pkt, pst = kometa_tv::next(s.audio.webm, s.audio.buf[..]);
        if pst == kometa_tv::DemuxStatus.NeedMoreInput &&
            mse_webm_cluster_at_eos(s.audio.webm, s.audio.buf.len, s.audio.eos) {
            return pkt, kometa_tv::DemuxStatus.End;
        }
    }
    if pst == kometa_tv::DemuxStatus.End && mse_audio_can_continue(s) {
        return pkt, kometa_tv::DemuxStatus.NeedMoreInput;
    }
    return pkt, pst;
}

// Advances audio demuxing and decoding into interleaved `out_pcm`, returning `(frames_written, status)`.
fn mse_step_audio(s: MseSplitSession&, out_pcm: f32[:]) -> i64, MseStatus {
    guard s.audio.active && !s.audio.errored else { return 0, MseStatus.Error; }
    if s.audio.demux_eos { return 0, MseStatus.Eos; }
    loop {
        let pkt, pst = mse_next_audio_pkt(s);
        if pst == kometa_tv::DemuxStatus.End {
            s.audio.demux_eos = true;
            return 0, MseStatus.Eos;
        }
        if pst == kometa_tv::DemuxStatus.NeedMoreInput {
            if s.audio.eos {
                s.audio.errored = true;
                return 0, MseStatus.Error;
            }
            return 0, MseStatus.NeedMoreData;
        }
        guard pst.ok() else {
            s.audio.errored = true;
            return 0, MseStatus.Error;
        }
        let res = s.audio_dec.decode_raw_packet(kometa_tv::slice(pkt, s.audio.buf[..]), out_pcm);
        guard res.err.ok() else {
            s.audio.errored = true;
            return 0, MseStatus.Error;
        }
        s.audio.last_pts_us = pkt.pts_us;
        if res.frames_written > 0 { return res.frames_written, MseStatus.AudioPcm; }
    }
}

// Evaluates frame pacing for `frame_pts_us` against the shared `AvClock` and `played_audio_frames`.
fn mse_sync_decide(
    s:                   const MseSplitSession&,
    frame_pts_us:        i64,
    played_audio_frames: u64,
    late_us:             i64 = 33_333,
) -> AvSyncAction {
    let media_us = av_clock_media_us(s.clock, played_audio_frames);
    if frame_pts_us > av_clock_add_sat_i64(media_us, AV_SYNC_EARLY_US) {
        return AvSyncAction.Wait;
    }
    let late_win = if late_us > 0 { late_us } else { AV_SYNC_DEFAULT_LATE_US };
    if av_clock_add_sat_i64(frame_pts_us, late_win) < media_us {
        return AvSyncAction.StepVideo;
    }
    return AvSyncAction.Present;
}

// Signals end-of-stream for the video buffer so remaining buffered frames flush cleanly.
fn mse_end_video(s: MseSplitSession&) {
    if s.video.active { s.video.eos = true; }
}

// Signals end-of-stream for the audio buffer.
fn mse_end_audio(s: MseSplitSession&) {
    if s.audio.active { s.audio.eos = true; }
}

fn mse_evict_video(s: MseSplitSession&) {
    let v .= s.video;
    guard v.active && v.buf.len > 0 else { return; }
    var safe: i64 = 0;
    if v.container == MseTrackContainer.Mp4 {
        safe = s.video_mp4.safe_drop_offset(v.buf.len);
    } else if v.container == MseTrackContainer.Webm {
        safe = v.webm.safe_drop_offset();
    }
    let drop = kometa_tv::drop_prefix_bytes(v.buf, safe);
    guard drop > 0 else { return; }
    if v.container == MseTrackContainer.Mp4 { s.video_mp4.rebase(drop); }
    else if v.container == MseTrackContainer.Webm { v.webm.rebase(drop); }
}

fn mse_evict_audio(s: MseSplitSession&) {
    let a .= s.audio;
    guard a.active && a.buf.len > 0 else { return; }
    var safe: i64 = 0;
    if a.container == MseTrackContainer.Mp4 {
        safe = kometa_tv::mp4_audio_safe_drop_offset(s.audio_mp4, a.buf.len);
    } else if a.container == MseTrackContainer.Webm {
        safe = a.webm.safe_drop_offset();
    }
    let drop = kometa_tv::drop_prefix_bytes(a.buf, safe);
    guard drop > 0 else { return; }
    if a.container == MseTrackContainer.Mp4 { kometa_tv::mp4_audio_rebase(s.audio_mp4, drop); }
    else if a.container == MseTrackContainer.Webm { a.webm.rebase(drop); }
}

// Shifts out already-consumed video and audio bytes and rebases active demuxer offsets.
fn mse_evict_consumed(s: MseSplitSession&) {
    mse_evict_video(s);
    mse_evict_audio(s);
}
