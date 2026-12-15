// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_tv;

const WEBM_DEFAULT_TC_NS:    u64 = 1_000_000;
const WEBM_TRACK_VIDEO:      u64 = 1;
const WEBM_TRACK_AUDIO:      u64 = 2;
const WEBM_TRACK_SUBTITLE:   u64 = 0x11;
const WEBM_MAX_EXTRA_TRACKS: i32 = 8;

const ID_EBML:              u32 = 0x1A45DFA3;
const ID_EBML_MAX_ID_LEN:   u32 = 0x42F2;
const ID_EBML_MAX_SZ_LEN:   u32 = 0x42F3;
const ID_DOC_TYPE:          u32 = 0x4282;
const ID_SEGMENT:           u32 = 0x18538067;
const ID_SEEK_HEAD:         u32 = 0x114D9B74;
const ID_INFO:              u32 = 0x1549A966;
const ID_TRACKS:            u32 = 0x1654AE6B;
const ID_CHAPTERS:          u32 = 0x1043A770;
const ID_CLUSTER:           u32 = 0x1F43B675;
const ID_CUES:              u32 = 0x1C53BB6B;
const ID_TAGS:              u32 = 0x1254C367;
const ID_ATTACHMENTS:       u32 = 0x1941A469;
const ID_TIMECODE_SCALE:    u32 = 0x2AD7B1;
const ID_DURATION:          u32 = 0x4489;
const ID_TRACK_ENTRY:       u32 = 0xAE;
const ID_TRACK_NUMBER:      u32 = 0xD7;
const ID_TRACK_TYPE:        u32 = 0x83;
const ID_DEF_DURATION:      u32 = 0x23E383;
const ID_CODEC_ID:          u32 = 0x86;
const ID_CODEC_PRIVATE:     u32 = 0x63A2;
const ID_TRACK_NAME:        u32 = 0x536E;
const ID_LANGUAGE:          u32 = 0x22B59C;
const ID_LANGUAGE_IETF:     u32 = 0x22B59D;
const ID_VIDEO:             u32 = 0xE0;
const ID_AUDIO:             u32 = 0xE1;
const ID_SAMPLING_FREQ:     u32 = 0xB5;
const ID_CHANNELS:          u32 = 0x9F;
const ID_PIXEL_WIDTH:       u32 = 0xB0;
const ID_PIXEL_HEIGHT:      u32 = 0xBA;
const ID_CLUSTER_TC:        u32 = 0xE7;
const ID_SIMPLE_BLOCK:      u32 = 0xA3;
const ID_BLOCK_GROUP:       u32 = 0xA0;
const ID_BLOCK:             u32 = 0xA1;
const ID_BLOCK_DURATION:    u32 = 0x9B;
const ID_REFERENCE_BLOCK:   u32 = 0xFB;
const ID_FLAG_ENABLED:      u32 = 0xB9;
const ID_FLAG_DEFAULT:      u32 = 0x88;
const ID_CONTENT_ENCODINGS: u32 = 0x6D80;
const ID_CONTENT_ENCODING:  u32 = 0x6240;
const ID_CONTENT_ENC_TYPE:  u32 = 0x5033;
const ID_CONTENT_COMP:      u32 = 0x5034;
const ID_CONTENT_COMP_ALGO: u32 = 0x4254;
const ID_CONTENT_COMP_SET:  u32 = 0x4255;
const ID_SEEK:              u32 = 0x4DBB;
const ID_SEEK_ID:           u32 = 0x53AB;
const ID_SEEK_POS:          u32 = 0x53AC;
const ID_CUE_POINT:         u32 = 0xBB;
const ID_CUE_TIME:          u32 = 0xB3;
const ID_CUE_TRACK_POS:     u32 = 0xB7;
const ID_CUE_TRACK:         u32 = 0xF7;
const ID_CUE_CLUSTER_POS:   u32 = 0xF1;
const ID_EDITION_ENTRY:     u32 = 0x45B9;
const ID_CHAPTER_ATOM:      u32 = 0xB6;
const ID_CHAPTER_TIME_S:    u32 = 0x91;
const ID_CHAPTER_DISPLAY:   u32 = 0x80;
const ID_CHAP_STRING:       u32 = 0x85;

enum WebmDocType {
    Unknown,
    Webm,
    Matroska,
}

struct WebmVideoTrack {
    track_number:        u64        = 0,
    codec:               VideoCodec = VideoCodec.Unknown,
    width:               u32        = 0,
    height:              u32        = 0,
    default_duration_ns: u64        = 0,
    codec_private_off:   i64        = 0,
    codec_private_len:   i64        = 0,
    flag_default:        bool       = true,
    comp_algo:           i32        = -1,
    strip_len:           i32        = 0,
    strip_bytes:         u8[32]     = [0; 32],
    found:               bool       = false,
}

enum WebmSubCodec {
    Unknown,
    TextUtf8,
    TextAss,
}

struct WebmAudioTrackInfo {
    track_number:      u64    = 0,
    codec_id_len:      i32    = 0,
    codec_id:          u8[32] = [0; 32],
    lang_len:          i32    = 0,
    lang:              u8[16] = [0; 16],
    name_len:          i32    = 0,
    name:              u8[64] = [0; 64],
    sample_rate:       u32    = 0,
    channels:          u32    = 0,
    codec_private_off: i64    = 0,
    codec_private_len: i64    = 0,
    flag_default:      bool   = true,
}

struct WebmSubTrackInfo {
    track_number:        u64          = 0,
    codec:               WebmSubCodec = WebmSubCodec.Unknown,
    codec_id_len:        i32          = 0,
    codec_id:            u8[32]       = [0; 32],
    lang_len:            i32          = 0,
    lang:                u8[16]       = [0; 16],
    name_len:            i32          = 0,
    name:                u8[64]       = [0; 64],
    default_duration_ns: u64          = 0,
    codec_private_off:   i64          = 0,
    codec_private_len:   i64          = 0,
    flag_default:        bool         = true,
}

// Decoded embedded WebM/Matroska subtitle cue referencing UTF-8 bytes in an external text pool.
struct WebmSubCue {
    start_us: i64 = 0,
    end_us:   i64 = 0,
    text_off: i64 = 0,
    text_len: i64 = 0,
}

struct WebmInfo {
    doc_type:             WebmDocType           = WebmDocType.Unknown,
    segment_end:          i64                   = -1,
    segment_unknown:      bool                  = false,
    timecode_scale_ns:    u64                   = WEBM_DEFAULT_TC_NS,
    duration_us:          i64                   = 0,
    video:                WebmVideoTrack        = WebmVideoTrack { .. },
    audio_tracks:         WebmAudioTrackInfo[8] = [WebmAudioTrackInfo { .. }; 8],
    audio_track_count:    i32                   = 0,
    sub_tracks:           WebmSubTrackInfo[8]   = [WebmSubTrackInfo { .. }; 8],
    sub_track_count:      i32                   = 0,
    first_cluster_offset: i64                   = -1,
    scan_pos:             i64                   = -1,
    has_tracks:           bool                  = false,
    max_id_len:           i64                   = 4,
    max_size_len:         i64                   = 8,
    segment_data_start:   i64                   = -1,
    cues_off:             i64                   = -1,
    cues_len:             i64                   = 0,
    cues_seek_off:        i64                   = -1,
    info_seek_off:        i64                   = -1,
    tracks_seek_off:      i64                   = -1,
    chapters_off:         i64                   = -1,
    chapters_len:         i64                   = 0,
    chapters_seek_off:    i64                   = -1,
}

// Parsed WebM CuePoint entry mapping presentation time to a Segment Cluster offset.
struct WebmCuePoint {
    pts_us:      i64 = 0,
    cluster_off: i64 = 0,
}

// Streaming cursor yielding video packets sequentially across WebM Clusters.
struct WebmVideoCursor {
    info:             WebmInfo,
    target_track:     u64      = 0,
    cluster_pos:      i64      = -1,
    cluster_end:      i64      = -1,
    cluster_unknown:  bool     = false,
    elem_pos:         i64      = -1,
    cluster_tc_ticks: u64      = 0,
    in_cluster:       bool     = false,
    saw_cluster:      bool     = false,
    lace_active:      bool     = false,
    lace_idx:         i32      = 0,
    lace_cnt:         i32      = 0,
    lace_next_off:    i64      = 0,
    lace_block_start: i64      = 0,
    lace_pts_us:      i64      = 0,
    lace_dur_us:      i64      = 0,
    lace_keyframe:    bool     = false,
    lace_sizes:       i64[256] = [0; 256],
}

// Returns true when `src` begins with an EBML header signature.
fn webm_probe(src: const u8[:]) -> bool {
    return src.len >= 4 && src[0] == 0x1A && src[1] == 0x45 && src[2] == 0xDF && src[3] == 0xA3;
}

// Extracts zero-copy CodecPrivate payload bytes (for example `avcC` or `av1C`) from `src`.
fn codec_private_slice(info: const WebmInfo&, src: const u8[:]) -> const u8[:] {
    return slice_range(src, info.video.codec_private_off, info.video.codec_private_len);
}

// Returns true when the selected video track requires packet decompression or header restoration.
fn webm_needs_unpack(info: const WebmInfo&) -> bool {
    return info.video.comp_algo == 0 || info.video.comp_algo == 3;
}

// Unpacks a compressed or header-stripped video packet into `out`, bounded by `max_out`.
fn webm_unpack_packet(info: const WebmInfo&, raw_pkt: const u8[:], out: u8[>..]&, max_out: i64) -> bool {
    out.clear();
    guard max_out >= 0 else { return false; }
    if info.video.comp_algo == 0 {
        return kometa_video::ok(kometa_video::inflate_zlib(raw_pkt, out, max_out));
    }
    if info.video.comp_algo == 3 {
        let slen: i64 = info.video.strip_len;
        guard slen >= 0 && slen <= 32 && raw_pkt.len <= max_out - slen else { return false; }
        if slen > 0 { out.append(info.video.strip_bytes[0..slen]); }
        out.append(raw_pkt);
        return true;
    }
    return false;
}

fn webm_codec_from_id(raw_id: const u8[:]) -> VideoCodec {
    let s = ebml_trim_nul(raw_id);
    if s == "V_VP8" { return VideoCodec.Vp8; }
    if s == "V_VP9" { return VideoCodec.Vp9; }
    if s == "V_AV1" { return VideoCodec.Av1; }
    if s == "V_MPEG4/ISO/AVC" { return VideoCodec.H264; }
    return VideoCodec.Unknown;
}

fn webm_read_uint_range(src: const u8[:], el: EbmlElement, lo: u64, hi: u64) -> i64, bool {
    let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
    guard ok && v >= lo && v <= hi else { return 0, false; }
    return v as! i64, true;
}

fn webm_parse_ebml_hdr(src: const u8[:], ebml: EbmlElement, info: WebmInfo&) -> bool {
    var pos = ebml.payload_start;
    while pos < ebml.payload_end {
        let el, st = ebml_next_element(src, pos, ebml.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_DOC_TYPE {
            let doc_sl = slice_range(src, el.payload_start, el.payload_end - el.payload_start);
            let dt = ebml_trim_nul(doc_sl);
            if dt == "webm" { info.doc_type = WebmDocType.Webm; }
            else if dt == "matroska" { info.doc_type = WebmDocType.Matroska; }
        } else if el.id == ID_EBML_MAX_ID_LEN {
            let v, ok = webm_read_uint_range(src, el, 1, 4);
            guard ok else { return false; }
            info.max_id_len = v;
        } else if el.id == ID_EBML_MAX_SZ_LEN {
            let v, ok = webm_read_uint_range(src, el, 1, 8);
            guard ok else { return false; }
            info.max_size_len = v;
        }
        pos = el.payload_end;
    }
    return true;
}

fn webm_copy_strip_bytes(src: const u8[:], el: EbmlElement, tr: WebmVideoTrack&) -> bool {
    let n = el.payload_end - el.payload_start;
    guard n >= 0 && n <= 32 else { return false; }
    tr.strip_len = n as! i32;
    var i: i64 = 0;
    while i < n {
        tr.strip_bytes[i] = src[el.payload_start + i];
        i += 1;
    }
    return true;
}

fn webm_parse_info(src: const u8[:], seg_info: EbmlElement, info: WebmInfo&) -> bool {
    var dur_ticks: f64  = 0.0;
    var has_dur:   bool = false;
    var pos = seg_info.payload_start;
    while pos < seg_info.payload_end {
        let el, st = ebml_next_element(src, pos, seg_info.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_TIMECODE_SCALE {
            let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
            guard ok && v > 0 else { return false; }
            info.timecode_scale_ns = v;
        } else if el.id == ID_DURATION {
            let d, ok = ebml_read_float(src, el.payload_start, el.payload_end);
            guard ok else { return false; }
            dur_ticks = d;
            has_dur = true;
        }
        pos = el.payload_end;
    }
    if has_dur {
        let dur_us = (dur_ticks * info.timecode_scale_ns) / 1000.0;
        info.duration_us = if dur_us >= 0.0 && dur_us < 9.22e18 { dur_us as! i64 } else { 0 };
    }
    return true;
}

fn webm_apply_content_comp_elem(
    src:    const u8[:],
    el:     EbmlElement,
    tr:     WebmVideoTrack&,
    algo:   i32&,
    enc_ok: bool&,
) -> bool {
    if el.id == ID_CONTENT_COMP_ALGO {
        let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
        guard ok else { return false; }
        if v == 0 || v == 3 { algo = v as! i32; }
        else { enc_ok = false; }
        return true;
    }
    if el.id == ID_CONTENT_COMP_SET && !webm_copy_strip_bytes(src, el, tr) {
        enc_ok = false;
    }
    return true;
}

fn webm_parse_content_comp(src: const u8[:], comp_el: EbmlElement, tr: WebmVideoTrack&, enc_ok: bool&) -> bool {
    var algo: i32 = 0;
    var pos = comp_el.payload_start;
    while pos < comp_el.payload_end {
        let el, st = ebml_next_element(src, pos, comp_el.payload_end, false);
        guard st.ok() else { return false; }
        guard webm_apply_content_comp_elem(src, el, tr, algo, enc_ok) else { return false; }
        pos = el.payload_end;
    }
    if enc_ok { tr.comp_algo = algo; }
    return true;
}

fn webm_parse_video_box(src: const u8[:], vid_el: EbmlElement, tr: WebmVideoTrack&) -> bool {
    var pos = vid_el.payload_start;
    while pos < vid_el.payload_end {
        let el, st = ebml_next_element(src, pos, vid_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_PIXEL_WIDTH || el.id == ID_PIXEL_HEIGHT {
            let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
            guard ok && v <= 65535 else { return false; }
            if el.id == ID_PIXEL_WIDTH { tr.width = v as! u32; }
            else { tr.height = v as! u32; }
        }
        pos = el.payload_end;
    }
    return true;
}

fn webm_parse_content_encoding(src: const u8[:], enc_el: EbmlElement, tr: WebmVideoTrack&, enc_ok: bool&) -> bool {
    var enc_type_ok: bool = true;
    var comp_count:  i32  = 0;
    var pos = enc_el.payload_start;
    while pos < enc_el.payload_end {
        let el, st = ebml_next_element(src, pos, enc_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_CONTENT_ENC_TYPE {
            let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
            guard ok else { return false; }
            enc_type_ok = v == 0;
        } else if el.id == ID_CONTENT_COMP {
            comp_count += 1;
            if comp_count == 1 {
                guard webm_parse_content_comp(src, el, tr, enc_ok) else { return false; }
            } else {
                enc_ok = false;
            }
        }
        pos = el.payload_end;
    }
    if !enc_type_ok || comp_count != 1 { enc_ok = false; }
    return true;
}

struct WebmTrackMeta {
    codec_id_len: i32    = 0,
    codec_id:     u8[32] = [0; 32],
    lang_len:     i32    = 0,
    lang:         u8[16] = [0; 16],
    has_ietf:     bool   = false,
    name_len:     i32    = 0,
    name:         u8[64] = [0; 64],
    sample_rate:  u32    = 0,
    channels:     u32    = 0,
}

fn webm_copy_trunc(src: const u8[:], dst: u8[:], out_len: i32&) {
    let trimmed = ebml_trim_nul(src);
    let n = if trimmed.len < dst.len { trimmed.len } else { dst.len };
    out_len = n as! i32;
    for i in n {
        dst[i] = trimmed[i];
    }
}

fn webm_sub_codec_from_id(raw_id: const u8[:]) -> WebmSubCodec {
    let s = ebml_trim_nul(raw_id);
    if s == "S_TEXT/UTF8" { return WebmSubCodec.TextUtf8; }
    if s == "S_TEXT/ASS" || s == "S_TEXT/SSA" { return WebmSubCodec.TextAss; }
    return WebmSubCodec.Unknown;
}

fn webm_parse_audio_box(src: const u8[:], aud_el: EbmlElement, meta: WebmTrackMeta&) -> bool {
    var pos = aud_el.payload_start;
    while pos < aud_el.payload_end {
        let el, st = ebml_next_element(src, pos, aud_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_SAMPLING_FREQ {
            let f, ok = ebml_read_float(src, el.payload_start, el.payload_end);
            guard ok else { return false; }
            if f > 0.0 && f < 1.0e7 { meta.sample_rate = f as! u32; }
        } else if el.id == ID_CHANNELS {
            let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
            guard ok else { return false; }
            if v <= 256 { meta.channels = v as! u32; }
        }
        pos = el.payload_end;
    }
    return true;
}

fn webm_apply_track_meta_text(src: const u8[:], el: EbmlElement, meta: WebmTrackMeta&) {
    let sl = slice_range(src, el.payload_start, el.payload_end - el.payload_start);
    if el.id == ID_LANGUAGE && !meta.has_ietf {
        webm_copy_trunc(sl, meta.lang[..], meta.lang_len);
    } else if el.id == ID_LANGUAGE_IETF {
        webm_copy_trunc(sl, meta.lang[..], meta.lang_len);
        meta.has_ietf = true;
    } else if el.id == ID_TRACK_NAME {
        webm_copy_trunc(sl, meta.name[..], meta.name_len);
    }
}

fn webm_apply_track_scalar(
    src:   const u8[:],
    el:    EbmlElement,
    tr:    WebmVideoTrack&,
    meta:  WebmTrackMeta&,
    ttype: u64&,
) -> bool {
    if el.id == ID_TRACK_NUMBER {
        let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
        guard ok else { return false; }
        tr.track_number = v;
    } else if el.id == ID_TRACK_TYPE {
        let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
        guard ok else { return false; }
        ttype = v;
    } else if el.id == ID_DEF_DURATION {
        let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
        guard ok else { return false; }
        tr.default_duration_ns = v;
    } else if el.id == ID_CODEC_ID {
        let cid = slice_range(src, el.payload_start, el.payload_end - el.payload_start);
        tr.codec = webm_codec_from_id(cid);
        webm_copy_trunc(cid, meta.codec_id[..], meta.codec_id_len);
    } else if el.id == ID_CODEC_PRIVATE {
        tr.codec_private_off = el.payload_start;
        tr.codec_private_len = el.payload_end - el.payload_start;
    } else {
        webm_apply_track_meta_text(src, el, meta);
    }
    return true;
}

fn webm_parse_content_encodings(
    src:       const u8[:],
    encs_el:   EbmlElement,
    tr:        WebmVideoTrack&,
    enc_count: i32&,
    enc_ok:    bool&,
) -> bool {
    var pos = encs_el.payload_start;
    while pos < encs_el.payload_end {
        let el, st = ebml_next_element(src, pos, encs_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_CONTENT_ENCODING {
            enc_count += 1;
            if enc_count == 1 {
                guard webm_parse_content_encoding(src, el, tr, enc_ok) else { return false; }
            } else {
                enc_ok = false;
            }
        }
        pos = el.payload_end;
    }
    return true;
}

fn webm_apply_track_flag(src: const u8[:], el: EbmlElement, tr: WebmVideoTrack&, flag_enabled: bool&) -> bool {
    let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
    guard ok else { return false; }
    if el.id == ID_FLAG_ENABLED { flag_enabled = v != 0; }
    else { tr.flag_default = v != 0; }
    return true;
}

fn webm_record_audio_track(
    tr:           WebmVideoTrack,
    meta:         WebmTrackMeta,
    flag_enabled: bool,
    enc_ok:       bool,
    info:         WebmInfo&,
) {
    guard flag_enabled && enc_ok && tr.track_number > 0 else { return; }
    let idx = info.audio_track_count;
    guard idx >= 0 && idx < WEBM_MAX_EXTRA_TRACKS else { return; }
    info.audio_tracks[idx] = WebmAudioTrackInfo {
        track_number:      tr.track_number,
        codec_id_len:      meta.codec_id_len,
        codec_id:          meta.codec_id,
        lang_len:          meta.lang_len,
        lang:              meta.lang,
        name_len:          meta.name_len,
        name:              meta.name,
        sample_rate:       meta.sample_rate,
        channels:          meta.channels,
        codec_private_off: tr.codec_private_off,
        codec_private_len: tr.codec_private_len,
        flag_default:      tr.flag_default,
    };
    info.audio_track_count = idx + 1;
}

fn webm_record_sub_track(
    tr:           WebmVideoTrack,
    meta:         WebmTrackMeta,
    flag_enabled: bool,
    enc_ok:       bool,
    info:         WebmInfo&,
) {
    guard flag_enabled && enc_ok && tr.track_number > 0 else { return; }
    let idx = info.sub_track_count;
    guard idx >= 0 && idx < WEBM_MAX_EXTRA_TRACKS else { return; }
    let cid_len: i64 = meta.codec_id_len;
    let cid_sl = if cid_len >= 0 && cid_len <= 32 { meta.codec_id[0..cid_len] } else { meta.codec_id[0..0] };
    info.sub_tracks[idx] = WebmSubTrackInfo {
        track_number:        tr.track_number,
        codec:               webm_sub_codec_from_id(cid_sl),
        codec_id_len:        meta.codec_id_len,
        codec_id:            meta.codec_id,
        lang_len:            meta.lang_len,
        lang:                meta.lang,
        name_len:            meta.name_len,
        name:                meta.name,
        default_duration_ns: tr.default_duration_ns,
        codec_private_off:   tr.codec_private_off,
        codec_private_len:   tr.codec_private_len,
        flag_default:        tr.flag_default,
    };
    info.sub_track_count = idx + 1;
}

fn webm_dispatch_track_elem(
    src:          const u8[:],
    el:           EbmlElement,
    tr:           WebmVideoTrack&,
    meta:         WebmTrackMeta&,
    ttype:        u64&,
    flag_enabled: bool&,
    enc_count:    i32&,
    enc_ok:       bool&,
) -> bool {
    if el.id == ID_VIDEO { return webm_parse_video_box(src, el, tr); }
    if el.id == ID_AUDIO { return webm_parse_audio_box(src, el, meta); }
    if el.id == ID_CONTENT_ENCODINGS {
        return webm_parse_content_encodings(src, el, tr, enc_count, enc_ok);
    }
    if el.id == ID_FLAG_ENABLED || el.id == ID_FLAG_DEFAULT {
        return webm_apply_track_flag(src, el, tr, flag_enabled);
    }
    return webm_apply_track_scalar(src, el, tr, meta, ttype);
}

fn webm_finalize_track_entry(
    tr:           WebmVideoTrack,
    meta:         WebmTrackMeta,
    ttype:        u64,
    flag_enabled: bool,
    enc_ok:       bool,
    info:         WebmInfo&,
) {
    if ttype == WEBM_TRACK_VIDEO {
        webm_select_video_track(tr, ttype, flag_enabled, enc_ok, info);
    } else if ttype == WEBM_TRACK_AUDIO {
        webm_record_audio_track(tr, meta, flag_enabled, enc_ok, info);
    } else if ttype == WEBM_TRACK_SUBTITLE {
        webm_record_sub_track(tr, meta, flag_enabled, enc_ok, info);
    }
}

fn webm_parse_track_entry(src: const u8[:], entry: EbmlElement, info: WebmInfo&) -> bool {
    var tr = WebmVideoTrack { .. };
    var meta = WebmTrackMeta { .. };
    var ttype = 0 as u64;
    var flag_enabled: bool = true;
    var enc_count:    i32  = 0;
    var enc_ok:       bool = true;
    var pos = entry.payload_start;
    while pos < entry.payload_end {
        let el, st = ebml_next_element(src, pos, entry.payload_end, false);
        guard st.ok() else { return false; }
        guard webm_dispatch_track_elem(src, el, tr, meta, ttype, flag_enabled, enc_count, enc_ok) else {
            return false;
        }
        pos = el.payload_end;
    }
    webm_finalize_track_entry(tr, meta, ttype, flag_enabled, enc_ok, info);
    return true;
}

fn webm_select_video_track(
    tr:           WebmVideoTrack,
    ttype:        u64,
    flag_enabled: bool,
    enc_ok:       bool,
    info:         WebmInfo&,
) {
    guard ttype == WEBM_TRACK_VIDEO && tr.track_number > 0 else { return; }
    guard flag_enabled && enc_ok && tr.codec != VideoCodec.Unknown else { return; }
    if !info.video.found || (!info.video.flag_default && tr.flag_default) {
        info.video = tr;
        info.video.found = true;
    }
}

fn webm_parse_tracks(src: const u8[:], tracks_el: EbmlElement, info: WebmInfo&) -> bool {
    info.has_tracks = true;
    var pos = tracks_el.payload_start;
    while pos < tracks_el.payload_end {
        let el, st = ebml_next_element(src, pos, tracks_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_TRACK_ENTRY {
            guard webm_parse_track_entry(src, el, info) else { return false; }
        }
        pos = el.payload_end;
    }
    return true;
}

fn webm_find_segment(src: const u8[:], start: i64) -> EbmlElement, i64, DemuxStatus {
    var pos = start;
    let end = src.len;
    while pos < end {
        let top, decl_end, st = ebml_peek_header(src, pos, end, true);
        guard st.ok() else { return EbmlElement { .. }, pos, st; }
        if top.id == ID_SEGMENT { return top, decl_end, DemuxStatus.Ok; }
        guard !top.unknown_size && decl_end <= end else {
            return EbmlElement { .. }, pos, DemuxStatus.NeedMoreInput;
        }
        pos = decl_end;
    }
    return EbmlElement { .. }, pos, DemuxStatus.NeedMoreInput;
}

fn webm_scan_known_box(
    src:      const u8[:],
    child:    EbmlElement,
    decl_end: i64,
    scan_end: i64,
    info:     WebmInfo&,
) -> DemuxStatus {
    guard !child.unknown_size && decl_end <= scan_end else { return DemuxStatus.NeedMoreInput; }
    let ok = if child.id == ID_INFO {
        webm_parse_info(src, child, info)
    } else {
        webm_parse_tracks(src, child, info)
    };
    return if ok { DemuxStatus.Ok } else { DemuxStatus.InvalidHeader };
}

fn webm_record_seek_off(seek_id: u64, abs_off: i64, info: WebmInfo&) {
    if seek_id == ID_CUES && info.cues_seek_off < 0 { info.cues_seek_off = abs_off; }
    else if seek_id == ID_INFO && info.info_seek_off < 0 { info.info_seek_off = abs_off; }
    else if seek_id == ID_TRACKS && info.tracks_seek_off < 0 { info.tracks_seek_off = abs_off; }
    else if seek_id == ID_CHAPTERS && info.chapters_seek_off < 0 { info.chapters_seek_off = abs_off; }
}

fn webm_parse_seek_entry(src: const u8[:], seek_el: EbmlElement, info: WebmInfo&) -> bool {
    var seek_id = 0 as u64;
    var seek_pos = 0 as u64;
    var got: u32 = 0;
    var pos = seek_el.payload_start;
    while pos < seek_el.payload_end {
        let el, st = ebml_next_element(src, pos, seek_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_SEEK_ID || el.id == ID_SEEK_POS {
            let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
            guard ok else { return false; }
            if el.id == ID_SEEK_ID { seek_id = v; got |= 1; }
            else { seek_pos = v; got |= 2; }
        }
        pos = el.payload_end;
    }
    guard got == 3 && info.segment_data_start >= 0 else { return true; }
    let max_rel = EBML_MAX_I64_U64 - (info.segment_data_start as! u64);
    guard seek_pos <= max_rel else { return true; }
    webm_record_seek_off(seek_id, info.segment_data_start + (seek_pos as! i64), info);
    return true;
}

fn webm_parse_seek_head(src: const u8[:], sh_el: EbmlElement, info: WebmInfo&) -> bool {
    var pos = sh_el.payload_start;
    while pos < sh_el.payload_end {
        let el, st = ebml_next_element(src, pos, sh_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_SEEK {
            guard webm_parse_seek_entry(src, el, info) else { return false; }
        }
        pos = el.payload_end;
    }
    return true;
}

fn webm_scan_opt_box(src: const u8[:], child: EbmlElement, info: WebmInfo&) -> bool, DemuxStatus {
    if child.id == ID_SEEK_HEAD {
        guard webm_parse_seek_head(src, child, info) else { return true, DemuxStatus.InvalidHeader; }
        return false, DemuxStatus.Ok;
    }
    if child.id == ID_CHAPTERS {
        info.chapters_off = child.payload_start;
        info.chapters_len = child.payload_end - child.payload_start;
        return false, DemuxStatus.Ok;
    }
    info.cues_off = child.payload_start;
    info.cues_len = child.payload_end - child.payload_start;
    return false, DemuxStatus.Ok;
}

fn webm_scan_segment_child(
    src:      const u8[:],
    child:    EbmlElement,
    decl_end: i64,
    scan_end: i64,
    info:     WebmInfo&,
) -> bool, DemuxStatus {
    if child.id == ID_INFO || child.id == ID_TRACKS {
        return false, webm_scan_known_box(src, child, decl_end, scan_end, info);
    }
    if child.id == ID_CLUSTER && info.first_cluster_offset < 0 {
        info.first_cluster_offset = child.hdr_start;
        if info.video.found { return true, DemuxStatus.Ok; }
    }
    if child.unknown_size || decl_end > scan_end { return true, DemuxStatus.Ok; }
    if child.id == ID_SEEK_HEAD || child.id == ID_CUES || child.id == ID_CHAPTERS {
        return webm_scan_opt_box(src, child, info);
    }
    return false, DemuxStatus.Ok;
}

fn webm_scan_step(src: const u8[:], sp: i64&, scan_end: i64, info: WebmInfo&) -> bool, DemuxStatus {
    info.scan_pos = sp;
    let ch, decl_end, st_c = ebml_peek_header(src, sp, scan_end, true);
    if st_c == DemuxStatus.End { return true, DemuxStatus.Ok; }
    if !st_c.ok() {
        if info.video.found && info.first_cluster_offset >= 0 { return true, DemuxStatus.Ok; }
        if st_c == DemuxStatus.NeedMoreInput && info.has_tracks && info.video.found {
            return true, DemuxStatus.Ok;
        }
        return true, st_c;
    }
    let stop, c_st = webm_scan_segment_child(src, ch, decl_end, scan_end, info);
    guard c_st.ok() else { return true, c_st; }
    if stop { return true, DemuxStatus.Ok; }
    sp = decl_end;
    info.scan_pos = sp;
    return false, DemuxStatus.Ok;
}

fn webm_scan_children(src: const u8[:], start: i64, scan_end: i64, info: WebmInfo&) -> DemuxStatus {
    var sp = start;
    info.scan_pos = sp;
    while sp < scan_end {
        let done, st = webm_scan_step(src, sp, scan_end, info);
        if done { return st; }
    }
    return DemuxStatus.Ok;
}

// Parses top-level EBML, Info, and video TrackEntry headers from a WebM/Matroska stream.
fn webm_parse_header(src: const u8[:]) -> WebmInfo, DemuxStatus {
    var info = WebmInfo { .. };
    let ebml, st_e = ebml_next_element(src, 0, src.len, true);
    guard st_e.ok() else { return info, st_e; }
    guard ebml.id == ID_EBML && !ebml.unknown_size else { return info, DemuxStatus.InvalidHeader; }
    guard webm_parse_ebml_hdr(src, ebml, info) else { return info, DemuxStatus.InvalidHeader; }

    let seg, seg_decl, st_s = webm_find_segment(src, ebml.payload_end);
    guard st_s.ok() else { return info, st_s; }
    info.segment_data_start = seg.payload_start;
    info.segment_unknown = seg.unknown_size;
    info.segment_end = seg_decl;

    let scan_end = if seg.unknown_size || seg_decl > src.len { src.len } else { seg_decl };
    let sc_st = webm_scan_children(src, seg.payload_start, scan_end, info);
    guard sc_st.ok() else { return info, sc_st; }
    if !info.has_tracks && info.first_cluster_offset < 0 &&
        (info.segment_unknown || info.segment_end > src.len) {
        return info, DemuxStatus.NeedMoreInput;
    }
    guard info.has_tracks && info.video.found else { return info, DemuxStatus.InvalidHeader; }
    return info, DemuxStatus.Ok;
}

fn webm_apply_cue_pos(vtrack: u64, ctrack: u64, off: i64, matched_off: i64&, exact_match: bool&) {
    if vtrack == 0 {
        if matched_off < 0 { matched_off = off; }
        return;
    }
    if ctrack == vtrack && !exact_match {
        matched_off = off;
        exact_match = true;
    } else if ctrack == 0 && !exact_match && matched_off < 0 {
        matched_off = off;
    }
}

fn webm_parse_cue_track_pos(
    info:        const WebmInfo&,
    buf:         const u8[:],
    tp_el:       EbmlElement,
    matched_off: i64&,
    exact_match: bool&,
) -> bool {
    var ctrack = 0 as u64;
    var cpos = 0 as u64;
    var has_pos = false;
    var pos = tp_el.payload_start;
    while pos < tp_el.payload_end {
        let el, st = ebml_next_element(buf, pos, tp_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_CUE_TRACK || el.id == ID_CUE_CLUSTER_POS {
            let v, ok = ebml_read_uint(buf, el.payload_start, el.payload_end);
            guard ok else { return false; }
            if el.id == ID_CUE_TRACK { ctrack = v; }
            else { cpos = v; has_pos = true; }
        }
        pos = el.payload_end;
    }
    guard has_pos else { return true; }
    let max_rel = EBML_MAX_I64_U64 - (info.segment_data_start as! u64);
    guard cpos <= max_rel else { return false; }
    webm_apply_cue_pos(info.video.track_number, ctrack, info.segment_data_start + (cpos as! i64), matched_off, exact_match);
    return true;
}

fn webm_parse_cue_point(info: const WebmInfo&, buf: const u8[:], cp_el: EbmlElement) -> WebmCuePoint, bool, bool {
    var cue_ticks = 0 as u64;
    var has_time = false;
    var matched_off: i64 = -1;
    var exact_match = false;
    var pos = cp_el.payload_start;
    while pos < cp_el.payload_end {
        let el, st = ebml_next_element(buf, pos, cp_el.payload_end, false);
        guard st.ok() else { return WebmCuePoint { .. }, false, false; }
        if el.id == ID_CUE_TIME {
            let v, ok = ebml_read_uint(buf, el.payload_start, el.payload_end);
            guard ok else { return WebmCuePoint { .. }, false, false; }
            cue_ticks = v;
            has_time = true;
        } else if el.id == ID_CUE_TRACK_POS {
            guard webm_parse_cue_track_pos(info, buf, el, matched_off, exact_match) else {
                return WebmCuePoint { .. }, false, false;
            }
        }
        pos = el.payload_end;
    }
    guard has_time && matched_off >= 0 else { return WebmCuePoint { .. }, false, true; }
    let scale = if info.timecode_scale_ns > 0 { info.timecode_scale_ns } else { WEBM_DEFAULT_TC_NS };
    guard cue_ticks <= EBML_ALL_ONES_U64 / scale else { return WebmCuePoint { .. }, false, false; }
    let pts_u = (cue_ticks * scale) / 1000;
    guard pts_u <= EBML_MAX_I64_U64 else { return WebmCuePoint { .. }, false, false; }
    return WebmCuePoint { pts_us: pts_u as! i64, cluster_off: matched_off }, true, true;
}

fn webm_cues_scan_span(info: const WebmInfo&, buf: const u8[:], base_off: i64) -> i64, i64, bool {
    if base_off == buf.len { return base_off, base_off, true; }
    let first, f_decl, f_st = ebml_peek_header(buf, base_off, buf.len, false);
    if f_st == DemuxStatus.Ok && first.id == ID_CUES {
        guard !first.unknown_size && f_decl <= buf.len else { return 0, 0, false; }
        return first.payload_start, f_decl, true;
    }
    guard f_st == DemuxStatus.Ok || f_st == DemuxStatus.End else { return 0, 0, false; }
    var scan_end = buf.len;
    if base_off == info.cues_off && info.cues_len > 0 && info.cues_len <= buf.len - info.cues_off {
        scan_end = info.cues_off + info.cues_len;
    }
    return base_off, scan_end, true;
}

fn webm_step_cue(
    info:     const WebmInfo&,
    cues_buf: const u8[:],
    pos:      i64&,
    scan_end: i64,
    out_cues: WebmCuePoint[>..]&,
) -> bool, bool {
    let el, decl_end, st = ebml_peek_header(cues_buf, pos, scan_end, false);
    if st == DemuxStatus.End { return true, true; }
    guard st.ok() else { return true, false; }
    if el.id != ID_CUE_POINT && webm_is_level1_id(el.id) { return true, true; }
    guard !el.unknown_size && decl_end <= scan_end else { return true, false; }
    if el.id == ID_CUE_POINT {
        var cp = el;
        cp.payload_end = decl_end;
        let cue, emit, ok = webm_parse_cue_point(info, cues_buf, cp);
        guard ok else { return true, false; }
        if emit { out_cues.push(cue); }
    }
    pos = decl_end;
    return false, true;
}

// Parses CuePoint entries from `cues_buf` starting at `base_off` into `out_cues`.
fn webm_parse_cues(
    info:     const WebmInfo&,
    cues_buf: const u8[:],
    base_off: i64,
    out_cues: WebmCuePoint[>..]&,
    max_cues: i64 = 65536,
) -> bool {
    out_cues.clear();
    guard max_cues >= 0 && base_off >= 0 && base_off <= cues_buf.len && info.segment_data_start >= 0 else {
        return false;
    }
    let span_s, scan_end, span_ok = webm_cues_scan_span(info, cues_buf, base_off);
    guard span_ok else { return false; }
    var pos = span_s;
    while pos < scan_end {
        if out_cues.len >= max_cues { break; }
        let done, ok = webm_step_cue(info, cues_buf, pos, scan_end, out_cues);
        guard ok else { return false; }
        if done { break; }
    }
    return true;
}

// Opens a WebM cluster cursor for a specific `track_number` (`0` = default video track).
fn webm_open_track(src: const u8[:], track_number: u64) -> WebmVideoCursor, DemuxStatus {
    let info, st = webm_parse_header(src);
    var cur = WebmVideoCursor { info: info, target_track: track_number, .. };
    guard st.ok() else { return cur, st; }
    if info.first_cluster_offset >= 0 {
        cur.cluster_pos = info.first_cluster_offset;
    } else if info.segment_unknown || info.segment_end > src.len {
        cur.cluster_pos = info.scan_pos;
    }
    return cur, DemuxStatus.Ok;
}

// Opens a WebM cluster cursor at the first cluster after the parsed header.
fn webm_open_video(src: const u8[:]) -> WebmVideoCursor, DemuxStatus {
    return webm_open_track(src, 0);
}

fn webm_shift_off(off: i64&, drop: i64) {
    if off >= 0 {
        off -= drop;
        if off < 0 { off = 0; }
    }
}

// Returns the number of consumed prefix bytes before the cursor's current read position.
fn safe_drop_offset(cur: const WebmVideoCursor&) -> i64 {
    var pos = if cur.in_cluster { cur.elem_pos } else { cur.cluster_pos };
    if cur.lace_active && (pos < 0 || cur.lace_block_start < pos) {
        pos = cur.lace_block_start;
    }
    return if pos > 0 { pos } else { 0 };
}

fn webm_rebase_priv(off: i64&, len: i64&, drop: i64) {
    if len > 0 && off >= 0 {
        off -= drop;
        if off < 0 {
            off = 0;
            len = 0;
        }
    }
}

fn webm_rebase_extra_tracks(info: WebmInfo&, drop: i64) {
    let acnt = info.audio_track_count;
    if acnt > 0 && acnt <= WEBM_MAX_EXTRA_TRACKS {
        for i in acnt {
            webm_rebase_priv(info.audio_tracks[i].codec_private_off, info.audio_tracks[i].codec_private_len, drop);
        }
    }
    let scnt = info.sub_track_count;
    if scnt > 0 && scnt <= WEBM_MAX_EXTRA_TRACKS {
        for i in scnt {
            webm_rebase_priv(info.sub_tracks[i].codec_private_off, info.sub_tracks[i].codec_private_len, drop);
        }
    }
}

// Adjusts cursor and header offsets after dropping `drop` consumed bytes from the front of the buffer.
fn rebase(cur: WebmVideoCursor&, drop: i64) {
    guard drop > 0 else { return; }
    if !cur.info.segment_unknown { webm_shift_off(cur.info.segment_end, drop); }
    webm_shift_off(cur.info.segment_data_start, drop);
    webm_shift_off(cur.info.first_cluster_offset, drop);
    webm_shift_off(cur.info.scan_pos, drop);
    webm_shift_off(cur.info.cues_seek_off, drop);
    webm_shift_off(cur.info.info_seek_off, drop);
    webm_shift_off(cur.info.tracks_seek_off, drop);
    webm_shift_off(cur.info.chapters_seek_off, drop);
    if cur.info.cues_off >= 0 {
        if cur.info.cues_off < drop { cur.info.cues_len = 0; }
        webm_shift_off(cur.info.cues_off, drop);
    }
    if cur.info.chapters_off >= 0 {
        if cur.info.chapters_off < drop { cur.info.chapters_len = 0; }
        webm_shift_off(cur.info.chapters_off, drop);
    }
    webm_rebase_priv(cur.info.video.codec_private_off, cur.info.video.codec_private_len, drop);
    webm_rebase_extra_tracks(cur.info, drop);
    webm_shift_off(cur.cluster_pos, drop);
    webm_shift_off(cur.cluster_end, drop);
    webm_shift_off(cur.elem_pos, drop);
    if cur.lace_active {
        if cur.lace_next_off < drop { cur.lace_active = false; }
        webm_shift_off(cur.lace_next_off, drop);
        webm_shift_off(cur.lace_block_start, drop);
    }
}

// Resets cursor cluster scan state to a buffer window starting at `win_start` while preserving track info.
fn webm_reset_at_window(
    cur:            WebmVideoCursor&,
    win_start:      i64,
    seg_data_start: i64,
    seg_end:        i64,
    seg_unknown:    bool,
) {
    cur.cluster_pos = 0;
    cur.elem_pos = -1;
    cur.cluster_end = -1;
    cur.in_cluster = false;
    cur.saw_cluster = false;
    cur.cluster_unknown = false;
    cur.cluster_tc_ticks = 0;
    cur.lace_active = false;
    cur.lace_idx = 0;
    cur.lace_cnt = 0;
    cur.info.segment_unknown = seg_unknown;
    cur.info.segment_end = if !seg_unknown && seg_end >= 0 { seg_end - win_start } else { -1 };
    cur.info.first_cluster_offset = if seg_data_start >= win_start { seg_data_start - win_start } else { 0 };
}

fn webm_compute_pts_us(cluster_tc: u64, rel_tc: i16, scale_ns: u64) -> i64 {
    let cl_i:  i64 = cluster_tc as! i64;
    let rel_i: i64 = rel_tc;
    let total_ticks = cl_i + rel_i;
    if total_ticks <= 0 { return 0; }
    let t_u: u64 = total_ticks as! u64;
    let ns = t_u * scale_ns;
    return (ns / 1000) as! i64;
}

fn webm_parse_xiph_lace(src: const u8[:], pos_io: i64&, b_end: i64, cnt: i64, sizes: i64[256]&) -> bool {
    guard cnt >= 1 && cnt <= 256 && pos_io >= 0 && b_end <= src.len else { return false; }
    var pos = pos_io;
    var total: i64 = 0;
    var i:     i64 = 0;
    while i < cnt - 1 {
        var fsz: i64 = 0;
        loop {
            guard pos < b_end else { return false; }
            let b: i64 = src[pos];
            pos += 1;
            guard fsz <= (b_end - pos) - total - b else { return false; }
            fsz += b;
            if b < 255 { break; }
        }
        sizes[i] = fsz;
        total += fsz;
        i += 1;
    }
    guard pos <= b_end && total <= b_end - pos else { return false; }
    sizes[cnt - 1] = (b_end - pos) - total;
    pos_io = pos;
    return true;
}

fn webm_parse_fixed_lace(pos: i64, b_end: i64, cnt: i64, sizes: i64[256]&) -> bool {
    guard cnt >= 1 && cnt <= 256 && pos >= 0 && pos <= b_end else { return false; }
    let rem = b_end - pos;
    guard rem % cnt == 0 else { return false; }
    let fsz = rem / cnt;
    var i: i64 = 0;
    while i < cnt {
        sizes[i] = fsz;
        i += 1;
    }
    return true;
}

fn webm_parse_ebml_deltas(
    src:     const u8[:],
    pos_io:  i64&,
    b_end:   i64,
    cnt:     i64,
    prev_io: i64&,
    tot_io:  i64&,
    sizes:   i64[256]&,
) -> bool {
    guard cnt >= 2 && cnt <= 256 && pos_io >= 0 && b_end <= src.len else { return false; }
    var pos = pos_io;
    var prev_sz = prev_io;
    var total = tot_io;
    var i: i64 = 1;
    while i < cnt - 1 {
        let delta, p_next, ok_d = ebml_read_vint_signed(src, pos, b_end);
        guard ok_d else { return false; }
        pos = p_next;
        let rem_after = b_end - pos;
        guard delta >= -prev_sz && delta <= (rem_after - total) - prev_sz else { return false; }
        prev_sz += delta;
        sizes[i] = prev_sz;
        total += prev_sz;
        i += 1;
    }
    pos_io = pos;
    prev_io = prev_sz;
    tot_io = total;
    return true;
}

fn webm_parse_ebml_lace(src: const u8[:], pos_io: i64&, b_end: i64, cnt: i64, sizes: i64[256]&) -> bool {
    guard cnt >= 2 && cnt <= 256 && pos_io >= 0 && b_end <= src.len else { return false; }
    let sz0_u, unk0, p0, st0 = ebml_read_vint_size(src, pos_io, b_end, 8, DemuxStatus.Corrupted);
    guard st0.ok() && !unk0 && sz0_u <= EBML_MAX_I64_U64 else { return false; }
    var prev_sz = sz0_u as! i64;
    guard prev_sz <= b_end - p0 else { return false; }
    sizes[0] = prev_sz;
    var total = prev_sz;
    var pos = p0;
    guard webm_parse_ebml_deltas(src, pos, b_end, cnt, prev_sz, total, sizes) else { return false; }
    guard pos <= b_end && total <= b_end - pos else { return false; }
    sizes[cnt - 1] = (b_end - pos) - total;
    pos_io = pos;
    return true;
}

fn webm_parse_laced_sizes(
    src:    const u8[:],
    lacing: u8,
    pos_io: i64&,
    b_end:  i64,
    cnt:    i64,
    sizes:  i64[256]&,
) -> bool {
    guard cnt >= 1 && cnt <= 256 && pos_io >= 0 && pos_io <= b_end && b_end <= src.len else {
        return false;
    }
    if cnt == 1 {
        sizes[0] = b_end - pos_io;
        return true;
    }
    if lacing == 1 { return webm_parse_xiph_lace(src, pos_io, b_end, cnt, sizes); }
    if lacing == 2 { return webm_parse_fixed_lace(pos_io, b_end, cnt, sizes); }
    return webm_parse_ebml_lace(src, pos_io, b_end, cnt, sizes);
}

fn webm_init_laced_block(
    cur:      WebmVideoCursor&,
    src:      const u8[:],
    b_start:  i64,
    b_end:    i64,
    pay_off:  i64,
    lacing:   u8,
    pts_us:   i64,
    dur_us:   i64,
    keyframe: bool,
) -> VideoPacket, bool, DemuxStatus {
    var pkt = VideoPacket { .. };
    guard pay_off >= 0 && pay_off < b_end && b_end <= src.len else {
        return pkt, false, DemuxStatus.Corrupted;
    }
    let n_m1: i64 = src[pay_off];
    let cnt = n_m1 + 1;
    var data_pos = pay_off + 1;
    guard webm_parse_laced_sizes(src, lacing, data_pos, b_end, cnt, cur.lace_sizes) else {
        return pkt, false, DemuxStatus.Corrupted;
    }
    let f0_sz = cur.lace_sizes[0];
    let frame_dur = if dur_us > 0 { dur_us / cnt } else { 0 };
    pkt.data_off = data_pos;
    pkt.data_len = f0_sz;
    pkt.pts_us = pts_us;
    pkt.dts_us = pts_us;
    pkt.duration_us = frame_dur;
    pkt.keyframe = keyframe;
    if cnt > 1 {
        cur.lace_active = true;
        cur.lace_idx = 1;
        cur.lace_cnt = cnt as! i32;
        cur.lace_next_off = data_pos + f0_sz;
        cur.lace_block_start = b_start;
        cur.lace_pts_us = pts_us;
        cur.lace_dur_us = frame_dur;
        cur.lace_keyframe = keyframe;
    }
    return pkt, true, DemuxStatus.Ok;
}

fn webm_cursor_track_num(cur: const WebmVideoCursor&) -> u64 {
    return if cur.target_track > 0 { cur.target_track } else { cur.info.video.track_number };
}

fn webm_cursor_def_dur_ns(cur: const WebmVideoCursor&) -> u64 {
    if cur.target_track > 0 && cur.target_track != cur.info.video.track_number { return 0; }
    return cur.info.video.default_duration_ns;
}

fn webm_parse_block_slice(
    cur:       WebmVideoCursor&,
    src:       const u8[:],
    b_start:   i64,
    b_end:     i64,
    is_simple: bool,
    kf_group:  bool,
    dur_us:    i64,
) -> VideoPacket, bool, DemuxStatus {
    var pkt = VideoPacket { .. };
    let tr_num, unknown, rel_pos, st_tr = ebml_read_vint_size(src, b_start, b_end, 8, DemuxStatus.Corrupted);
    guard st_tr.ok() && !unknown else { return pkt, false, DemuxStatus.Corrupted; }
    guard rel_pos >= 0 && b_end <= src.len && rel_pos <= b_end - 3 else {
        return pkt, false, DemuxStatus.Corrupted;
    }
    if tr_num != webm_cursor_track_num(cur) { return pkt, false, DemuxStatus.Ok; }

    let hi_rel:  u16 = src[rel_pos];
    let lo_rel:  u16 = src[rel_pos + 1];
    let raw_rel: u16 = (hi_rel << 8) | lo_rel;
    let rel_i16 = raw_rel as! i16;
    let flags = src[rel_pos + 2];
    let lacing = (flags >> 1) & 3;
    let pts_us = webm_compute_pts_us(cur.cluster_tc_ticks, rel_i16, cur.info.timecode_scale_ns);
    let keyframe = if is_simple { (flags & 0x80) != 0 } else { kf_group };
    let pay_off = rel_pos + 3;
    if lacing != 0 {
        return webm_init_laced_block(cur, src, b_start, b_end, pay_off, lacing, pts_us, dur_us, keyframe);
    }
    pkt.data_off = pay_off;
    pkt.data_len = b_end - pay_off;
    pkt.pts_us = pts_us;
    pkt.dts_us = pts_us;
    pkt.duration_us = dur_us;
    pkt.keyframe = keyframe;
    return pkt, true, DemuxStatus.Ok;
}

fn webm_handle_block_group(
    cur: WebmVideoCursor&,
    src: const u8[:],
    grp: EbmlElement,
) -> VideoPacket, bool, DemuxStatus {
    var has_block = false;
    var has_ref = false;
    var blk_s: i64 = 0;
    var blk_e: i64 = 0;
    var dur_ticks = 0 as u64;
    var pos = grp.payload_start;
    while pos < grp.payload_end {
        let el, st = ebml_next_element(src, pos, grp.payload_end, false);
        guard st.ok() else { return VideoPacket { .. }, false, st; }
        if el.id == ID_BLOCK {
            has_block = true;
            blk_s = el.payload_start;
            blk_e = el.payload_end;
        } else if el.id == ID_REFERENCE_BLOCK {
            has_ref = true;
        } else if el.id == ID_BLOCK_DURATION {
            let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
            guard ok else { return VideoPacket { .. }, false, DemuxStatus.Corrupted; }
            dur_ticks = v;
        }
        pos = el.payload_end;
    }
    guard has_block else { return VideoPacket { .. }, false, DemuxStatus.Ok; }
    let def_dur: i64 = (webm_cursor_def_dur_ns(cur) / 1000) as! i64;
    let dur_us = if dur_ticks > 0 { ((dur_ticks * cur.info.timecode_scale_ns) / 1000) as! i64 } else { def_dur };
    return webm_parse_block_slice(cur, src, blk_s, blk_e, false, !has_ref, dur_us);
}

fn webm_seg_limit(cur: const WebmVideoCursor&, src_len: i64) -> i64 {
    if cur.info.segment_unknown || cur.info.segment_end > src_len { return src_len; }
    return cur.info.segment_end;
}

fn webm_seg_bounded(cur: const WebmVideoCursor&, src_len: i64) -> bool {
    return !cur.info.segment_unknown && cur.info.segment_end <= src_len;
}

fn webm_is_level1_id(id: u32) -> bool {
    return id == ID_CLUSTER || id == ID_CUES || id == ID_SEEK_HEAD ||
        id == ID_INFO || id == ID_TRACKS || id == ID_TAGS ||
        id == ID_CHAPTERS || id == ID_ATTACHMENTS;
}

fn webm_enter_cluster_box(cur: WebmVideoCursor&, el: EbmlElement, decl_end: i64, seg_lim: i64) {
    cur.in_cluster = true;
    cur.saw_cluster = true;
    cur.cluster_unknown = el.unknown_size;
    cur.cluster_end = if el.unknown_size { seg_lim } else { decl_end };
    cur.elem_pos = el.payload_start;
    cur.cluster_tc_ticks = 0;
}

fn webm_try_cluster_step(
    cur:         WebmVideoCursor&,
    src:         const u8[:],
    seg_lim:     i64,
    seg_bounded: bool,
) -> bool, DemuxStatus {
    let el, decl_end, st = ebml_peek_header(src, cur.cluster_pos, seg_lim, !seg_bounded);
    if st == DemuxStatus.End { return true, DemuxStatus.End; }
    guard st.ok() else { return true, st; }
    if el.id == ID_CLUSTER {
        webm_enter_cluster_box(cur, el, decl_end, seg_lim);
        return true, DemuxStatus.Ok;
    }
    guard !el.unknown_size && decl_end <= seg_lim else {
        return true, if seg_bounded { DemuxStatus.Corrupted } else { DemuxStatus.NeedMoreInput };
    }
    cur.cluster_pos = decl_end;
    return false, DemuxStatus.Ok;
}

fn webm_enter_next_cluster(cur: WebmVideoCursor&, src: const u8[:]) -> DemuxStatus {
    if cur.cluster_pos < 0 { return DemuxStatus.End; }
    let seg_bounded = webm_seg_bounded(cur, src.len);
    let seg_lim = webm_seg_limit(cur, src.len);
    while cur.cluster_pos < seg_lim {
        let done, st = webm_try_cluster_step(cur, src, seg_lim, seg_bounded);
        if done {
            if st == DemuxStatus.End { break; }
            return st;
        }
    }
    if seg_bounded { return DemuxStatus.End; }
    if !cur.info.segment_unknown || !cur.saw_cluster { return DemuxStatus.NeedMoreInput; }
    return DemuxStatus.End;
}

fn webm_cluster_lim(cur: const WebmVideoCursor&, src_len: i64) -> i64, bool {
    if cur.cluster_unknown {
        return webm_seg_limit(cur, src_len), webm_seg_bounded(cur, src_len);
    }
    if cur.cluster_end <= src_len { return cur.cluster_end, true; }
    return src_len, false;
}

fn webm_close_cluster(cur: WebmVideoCursor&, next_pos: i64) -> VideoPacket, bool, DemuxStatus {
    cur.in_cluster = false;
    cur.cluster_pos = next_pos;
    return VideoPacket { .. }, false, DemuxStatus.End;
}

fn webm_dispatch_cluster_elem(
    cur:      WebmVideoCursor&,
    src:      const u8[:],
    el:       EbmlElement,
    decl_end: i64,
) -> VideoPacket, bool, DemuxStatus {
    if el.id == ID_CLUSTER_TC {
        let v, ok = ebml_read_uint(src, el.payload_start, decl_end);
        guard ok else { return VideoPacket { .. }, false, DemuxStatus.Corrupted; }
        cur.cluster_tc_ticks = v;
        return VideoPacket { .. }, false, DemuxStatus.Ok;
    }
    if el.id == ID_SIMPLE_BLOCK {
        let def_dur: i64 = (webm_cursor_def_dur_ns(cur) / 1000) as! i64;
        return webm_parse_block_slice(cur, src, el.payload_start, decl_end, true, false, def_dur);
    }
    if el.id == ID_BLOCK_GROUP {
        var grp = el;
        grp.payload_end = decl_end;
        return webm_handle_block_group(cur, src, grp);
    }
    return VideoPacket { .. }, false, DemuxStatus.Ok;
}

fn webm_step_in_cluster(cur: WebmVideoCursor&, src: const u8[:]) -> VideoPacket, bool, DemuxStatus {
    let lim, bounded = webm_cluster_lim(cur, src.len);
    let el, decl_end, st = ebml_peek_header(src, cur.elem_pos, lim, !bounded);
    if st == DemuxStatus.End {
        if bounded { return webm_close_cluster(cur, lim); }
        return VideoPacket { .. }, false, DemuxStatus.NeedMoreInput;
    }
    guard st.ok() else { return VideoPacket { .. }, false, st; }
    if cur.cluster_unknown && webm_is_level1_id(el.id) {
        return webm_close_cluster(cur, el.hdr_start);
    }
    if el.unknown_size {
        let err_u = if bounded { DemuxStatus.Corrupted } else { DemuxStatus.NeedMoreInput };
        return VideoPacket { .. }, false, err_u;
    }
    guard decl_end <= lim else {
        let err_d = if bounded { DemuxStatus.Corrupted } else { DemuxStatus.NeedMoreInput };
        return VideoPacket { .. }, false, err_d;
    }
    cur.elem_pos = decl_end;
    return webm_dispatch_cluster_elem(cur, src, el, decl_end);
}

fn webm_emit_laced_pkt(cur: WebmVideoCursor&, src: const u8[:]) -> VideoPacket, DemuxStatus {
    let idx: i64 = cur.lace_idx;
    let cnt: i64 = cur.lace_cnt;
    guard idx >= 1 && idx < cnt && cnt <= 256 else {
        cur.lace_active = false;
        return VideoPacket { .. }, DemuxStatus.Corrupted;
    }
    let fsz = cur.lace_sizes[idx];
    let off = cur.lace_next_off;
    guard fsz >= 0 && off >= 0 && off <= src.len && fsz <= src.len - off else {
        cur.lace_active = false;
        return VideoPacket { .. }, DemuxStatus.Corrupted;
    }
    var pts_us = cur.lace_pts_us;
    if cur.lace_dur_us > 0 && pts_us >= 0 && idx <= ((EBML_MAX_I64_U64 as! i64) - pts_us) / cur.lace_dur_us {
        pts_us += idx * cur.lace_dur_us;
    }
    let pkt = VideoPacket {
        data_off:    off,
        data_len:    fsz,
        pts_us:      pts_us,
        dts_us:      pts_us,
        duration_us: cur.lace_dur_us,
        keyframe:    cur.lace_keyframe,
    };
    cur.lace_next_off = off + fsz;
    cur.lace_idx += 1;
    if cur.lace_idx >= cur.lace_cnt { cur.lace_active = false; }
    return pkt, DemuxStatus.Ok;
}

// Yields the next video track packet from `src`, skipping audio and metadata blocks.
fn next(cur: WebmVideoCursor&, src: const u8[:]) -> VideoPacket, DemuxStatus {
    if cur.lace_active { return webm_emit_laced_pkt(cur, src); }
    loop {
        if !cur.in_cluster {
            let cs = webm_enter_next_cluster(cur, src);
            if cs != DemuxStatus.Ok { return VideoPacket { .. }, cs; }
        }
        let pkt, emit, st = webm_step_in_cluster(cur, src);
        if st == DemuxStatus.End { continue; }
        if !st.ok() { return pkt, st; }
        if emit { return pkt, DemuxStatus.Ok; }
    }
}

fn webm_fixed_slice(buf: const u8[:], len_i32: i32) -> const u8[:] {
    let n: i64 = len_i32;
    guard n > 0 && n <= buf.len else { return buf[0..0]; }
    return buf[0..n];
}

// Returns the CodecID slice for audio track entry `tr`.
fn webm_audio_codec_id(tr: const WebmAudioTrackInfo&) -> const u8[:] {
    return webm_fixed_slice(tr.codec_id[..], tr.codec_id_len);
}

// Returns the language tag slice for audio track entry `tr`.
fn webm_audio_lang(tr: const WebmAudioTrackInfo&) -> const u8[:] {
    return webm_fixed_slice(tr.lang[..], tr.lang_len);
}

// Returns the display name slice for audio track entry `tr`.
fn webm_audio_name(tr: const WebmAudioTrackInfo&) -> const u8[:] {
    return webm_fixed_slice(tr.name[..], tr.name_len);
}

// Returns the CodecID slice for subtitle track entry `tr`.
fn webm_sub_codec_id(tr: const WebmSubTrackInfo&) -> const u8[:] {
    return webm_fixed_slice(tr.codec_id[..], tr.codec_id_len);
}

// Returns the language tag slice for subtitle track entry `tr`.
fn webm_sub_lang(tr: const WebmSubTrackInfo&) -> const u8[:] {
    return webm_fixed_slice(tr.lang[..], tr.lang_len);
}

// Returns the display name slice for subtitle track entry `tr`.
fn webm_sub_name(tr: const WebmSubTrackInfo&) -> const u8[:] {
    return webm_fixed_slice(tr.name[..], tr.name_len);
}

fn webm_find_sub_track_by_num(info: const WebmInfo&, cnt: i64, track_number: u64) -> WebmSubTrackInfo, bool {
    for i in cnt {
        let tr .= info.sub_tracks[i];
        if tr.codec != WebmSubCodec.Unknown && tr.track_number == track_number {
            return tr, true;
        }
    }
    return WebmSubTrackInfo { .. }, false;
}

fn webm_find_default_sub_track(info: const WebmInfo&, cnt: i64) -> WebmSubTrackInfo, bool {
    var fallback_idx: i64 = -1;
    for i in cnt {
        let tr .= info.sub_tracks[i];
        guard tr.codec != WebmSubCodec.Unknown else { continue; }
        if tr.flag_default { return tr, true; }
        if fallback_idx < 0 { fallback_idx = i; }
    }
    if fallback_idx >= 0 && fallback_idx < cnt {
        return info.sub_tracks[fallback_idx], true;
    }
    return WebmSubTrackInfo { .. }, false;
}

fn webm_find_sub_track(info: const WebmInfo&, track_number: u64) -> WebmSubTrackInfo, bool {
    let cnt: i64 = info.sub_track_count;
    guard cnt > 0 && cnt <= WEBM_MAX_EXTRA_TRACKS else { return WebmSubTrackInfo { .. }, false; }
    if track_number > 0 { return webm_find_sub_track_by_num(info, cnt, track_number); }
    return webm_find_default_sub_track(info, cnt);
}

fn webm_scale_ticks_us(ticks: u64, scale_ns: u64, fallback_us: i64) -> i64 {
    if ticks == 0 { return fallback_us; }
    guard scale_ns > 0 && ticks <= EBML_ALL_ONES_U64 / scale_ns else { return fallback_us; }
    let us = (ticks * scale_ns) / 1000;
    guard us <= EBML_MAX_I64_U64 else { return fallback_us; }
    return us as! i64;
}

fn webm_ass_block_text(raw: const u8[:]) -> const u8[:] {
    var commas: i32 = 0;
    for i in raw.len {
        if raw[i] == ',' {
            commas += 1;
            if commas == 8 {
                let start = i + 1;
                guard start >= 0 && start <= raw.len else { return raw[0..0]; }
                return raw[start..raw.len];
            }
        }
    }
    return raw;
}

fn webm_find_brace_end(raw: const u8[:], start: i64, n: i64) -> i64 {
    guard start >= 0 && start + 1 < n && n <= raw.len else { return -1; }
    for j in (start + 1)..n {
        if raw[j] == '}' { return j; }
    }
    return -1;
}

fn webm_sub_escape_byte(nx: u8) -> u8, bool {
    if nx == 'N' || nx == 'n' { return '\n', true; }
    if nx == 'h' { return ' ', true; }
    return 0, false;
}

fn webm_trim_trailing_nul(raw: const u8[:]) -> const u8[:] {
    var end_n = raw.len;
    for _ in raw.len {
        guard end_n > 0 && raw[end_n - 1] == 0 else { break; }
        end_n -= 1;
    }
    guard end_n > 0 && end_n <= raw.len else { return raw[0..0]; }
    return raw[0..end_n];
}

fn webm_sub_clean_step(s: const u8[:], i: i64, out: u8[>..]&) -> i64 {
    let ch = s[i];
    if ch == '\r' || ch == 0 { return i + 1; }
    if ch == '{' {
        let close_i = webm_find_brace_end(s, i, s.len);
        if close_i >= 0 { return close_i + 1; }
    }
    if ch == '\\' && i + 1 < s.len {
        let rep, matched = webm_sub_escape_byte(s[i + 1]);
        if matched {
            out.push(rep);
            return i + 2;
        }
    }
    out.push(ch);
    return i + 1;
}

fn webm_append_clean_sub_text(raw: const u8[:], out: u8[>..]&) {
    let s = webm_trim_trailing_nul(raw);
    var skip_until: i64 = 0;
    for i in s.len {
        if i < skip_until { continue; }
        skip_until = webm_sub_clean_step(s, i, out);
    }
}

fn webm_emit_sub_block(
    src:        const u8[:],
    b_start:    i64,
    b_end:      i64,
    target:     const WebmSubTrackInfo&,
    scale_ns:   u64,
    cluster_tc: u64,
    dur_us:     i64,
    out_cues:   WebmSubCue[>..]&,
    out_text:   u8[>..]&,
) -> bool {
    let tr_num, unknown, rel_pos, st_tr = ebml_read_vint_size(src, b_start, b_end, 8, DemuxStatus.Corrupted);
    guard st_tr.ok() && !unknown else { return false; }
    guard rel_pos >= 0 && b_end <= src.len && rel_pos <= b_end - 3 else { return false; }
    if tr_num != target.track_number { return true; }

    let flags = src[rel_pos + 2];
    let lacing = (flags >> 1) & 3;
    guard lacing == 0 else { return true; }

    let hi_rel:  u16 = src[rel_pos];
    let lo_rel:  u16 = src[rel_pos + 1];
    let raw_rel: u16 = (hi_rel << 8) | lo_rel;
    let start_us = webm_compute_pts_us(cluster_tc, raw_rel as! i16, scale_ns);
    let end_us = if dur_us > 0 && start_us <= (EBML_MAX_I64_U64 as! i64) - dur_us {
        start_us + dur_us
    } else {
        start_us
    };

    let pay = slice_range(src, rel_pos + 3, b_end - (rel_pos + 3));
    let raw_txt = if target.codec == WebmSubCodec.TextAss { webm_ass_block_text(pay) } else { pay };
    let text_off = out_text.len;
    webm_append_clean_sub_text(raw_txt, out_text);
    let text_len = out_text.len - text_off;
    if text_len > 0 {
        out_cues.push(WebmSubCue {
            start_us: start_us,
            end_us:   end_us,
            text_off: text_off,
            text_len: text_len,
        });
    }
    return true;
}

fn webm_sub_block_group(
    src:        const u8[:],
    grp:        EbmlElement,
    target:     const WebmSubTrackInfo&,
    scale_ns:   u64,
    cluster_tc: u64,
    out_cues:   WebmSubCue[>..]&,
    out_text:   u8[>..]&,
) -> bool {
    var has_block = false;
    var blk_s: i64 = 0;
    var blk_e: i64 = 0;
    var dur_ticks = 0 as u64;
    var pos = grp.payload_start;
    while pos < grp.payload_end {
        let el, st = ebml_next_element(src, pos, grp.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_BLOCK {
            has_block = true;
            blk_s = el.payload_start;
            blk_e = el.payload_end;
        } else if el.id == ID_BLOCK_DURATION {
            let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
            guard ok else { return false; }
            dur_ticks = v;
        }
        pos = el.payload_end;
    }
    guard has_block else { return true; }
    let def_dur: i64 = (target.default_duration_ns / 1000) as! i64;
    let dur_us = webm_scale_ticks_us(dur_ticks, scale_ns, def_dur);
    return webm_emit_sub_block(src, blk_s, blk_e, target, scale_ns, cluster_tc, dur_us, out_cues, out_text);
}

fn webm_sub_cluster_elem(
    src:        const u8[:],
    el:         EbmlElement,
    decl_end:   i64,
    target:     const WebmSubTrackInfo&,
    scale_ns:   u64,
    cluster_tc: u64&,
    out_cues:   WebmSubCue[>..]&,
    out_text:   u8[>..]&,
) -> bool {
    if el.id == ID_CLUSTER_TC {
        let v, ok = ebml_read_uint(src, el.payload_start, decl_end);
        guard ok else { return false; }
        cluster_tc = v;
        return true;
    }
    if el.id == ID_SIMPLE_BLOCK {
        let def_dur: i64 = (target.default_duration_ns / 1000) as! i64;
        return webm_emit_sub_block(src, el.payload_start, decl_end, target, scale_ns, cluster_tc, def_dur, out_cues, out_text);
    }
    if el.id == ID_BLOCK_GROUP {
        var grp = el;
        grp.payload_end = decl_end;
        return webm_sub_block_group(src, grp, target, scale_ns, cluster_tc, out_cues, out_text);
    }
    return true;
}

fn webm_sub_cluster(
    src:      const u8[:],
    cl_el:    EbmlElement,
    cl_end:   i64,
    target:   const WebmSubTrackInfo&,
    scale_ns: u64,
    max_cues: i64,
    out_cues: WebmSubCue[>..]&,
    out_text: u8[>..]&,
) -> bool {
    var cluster_tc = 0 as u64;
    var pos = cl_el.payload_start;
    while pos < cl_end {
        if out_cues.len >= max_cues { break; }
        let el, decl_end, st = ebml_peek_header(src, pos, cl_end, false);
        if st == DemuxStatus.End { break; }
        guard st.ok() && !el.unknown_size && decl_end <= cl_end else { return false; }
        guard webm_sub_cluster_elem(src, el, decl_end, target, scale_ns, cluster_tc, out_cues, out_text) else {
            return false;
        }
        pos = decl_end;
    }
    return true;
}

fn webm_sub_scan_step(
    src:      const u8[:],
    pos:      i64&,
    seg_lim:  i64,
    target:   const WebmSubTrackInfo&,
    scale_ns: u64,
    max_cues: i64,
    out_cues: WebmSubCue[>..]&,
    out_text: u8[>..]&,
) -> bool, bool {
    let el, decl_end, st = ebml_peek_header(src, pos, seg_lim, true);
    if st == DemuxStatus.End { return true, true; }
    guard st.ok() else { return true, false; }
    let cl_end = if el.unknown_size || decl_end > seg_lim { seg_lim } else { decl_end };
    if el.id == ID_CLUSTER {
        guard webm_sub_cluster(src, el, cl_end, target, scale_ns, max_cues, out_cues, out_text) else {
            return true, false;
        }
    } else if el.unknown_size || decl_end > seg_lim {
        return true, true;
    }
    pos = cl_end;
    return false, true;
}

fn webm_sub_seg_limit(info: const WebmInfo&, src_len: i64) -> i64 {
    if info.segment_unknown || info.segment_end < 0 || info.segment_end > src_len { return src_len; }
    return info.segment_end;
}

fn webm_sub_scan_loop(
    src:      const u8[:],
    start:    i64,
    seg_lim:  i64,
    target:   const WebmSubTrackInfo&,
    scale_ns: u64,
    max_cues: i64,
    out_cues: WebmSubCue[>..]&,
    out_text: u8[>..]&,
) -> bool {
    var pos = start;
    while pos >= 0 && pos < seg_lim {
        if out_cues.len >= max_cues { break; }
        let done, ok = webm_sub_scan_step(src, pos, seg_lim, target, scale_ns, max_cues, out_cues, out_text);
        guard ok else { return false; }
        if done { break; }
    }
    return true;
}

// Extracts embedded `S_TEXT/UTF8` / `S_TEXT/ASS` subtitle cues from `src` for `track_number` (`0` = default).
fn webm_extract_sub_cues(
    info:         const WebmInfo&,
    src:          const u8[:],
    track_number: u64,
    out_cues:     WebmSubCue[>..]&,
    out_text:     u8[>..]&,
    max_cues:     i64 = 16384,
) -> bool {
    out_cues.clear();
    out_text.clear();
    guard max_cues >= 0 && info.segment_data_start >= 0 else { return false; }
    let target, found = webm_find_sub_track(info, track_number);
    guard found else { return false; }

    let scale_ns = if info.timecode_scale_ns > 0 { info.timecode_scale_ns } else { WEBM_DEFAULT_TC_NS };
    let seg_lim = webm_sub_seg_limit(info, src.len);
    let start = if info.first_cluster_offset >= 0 { info.first_cluster_offset } else { info.segment_data_start };
    return webm_sub_scan_loop(src, start, seg_lim, target, scale_ns, max_cues, out_cues, out_text);
}

fn webm_parse_chapter_display(src: const u8[:], disp_el: EbmlElement, ch: MediaChapter&) -> bool {
    var pos = disp_el.payload_start;
    while pos < disp_el.payload_end {
        let el, st = ebml_next_element(src, pos, disp_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_CHAP_STRING && ch.title_len == 0 {
            let raw = slice_range(src, el.payload_start, el.payload_end - el.payload_start);
            media_set_chapter_title(ch, ebml_trim_nul(raw));
        }
        pos = el.payload_end;
    }
    return true;
}

fn webm_parse_chapter_atom(src: const u8[:], atom_el: EbmlElement) -> MediaChapter, bool, bool {
    var ch = MediaChapter { .. };
    var has_start = false;
    var pos = atom_el.payload_start;
    while pos < atom_el.payload_end {
        let el, st = ebml_next_element(src, pos, atom_el.payload_end, false);
        guard st.ok() else { return ch, false, false; }
        if el.id == ID_CHAPTER_TIME_S {
            let v, ok = ebml_read_uint(src, el.payload_start, el.payload_end);
            guard ok else { return ch, false, false; }
            ch.start_us = (v / 1000) as! i64;
            has_start = true;
        } else if el.id == ID_CHAPTER_DISPLAY {
            guard webm_parse_chapter_display(src, el, ch) else { return ch, false, false; }
        }
        pos = el.payload_end;
    }
    return ch, has_start, true;
}

fn webm_parse_edition(
    src:          const u8[:],
    ed_el:        EbmlElement,
    max_chapters: i64,
    out_chapters: MediaChapter[>..]&,
) -> bool {
    var pos = ed_el.payload_start;
    while pos < ed_el.payload_end {
        if out_chapters.len >= max_chapters { break; }
        let el, st = ebml_next_element(src, pos, ed_el.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_CHAPTER_ATOM {
            let ch, emit, ok = webm_parse_chapter_atom(src, el);
            guard ok else { return false; }
            if emit { out_chapters.push(ch); }
        }
        pos = el.payload_end;
    }
    return true;
}

fn webm_chapters_span(info: const WebmInfo&, src: const u8[:]) -> i64, i64, bool {
    if info.chapters_off >= 0 && info.chapters_len > 0 && info.chapters_off + info.chapters_len <= src.len {
        return info.chapters_off, info.chapters_off + info.chapters_len, true;
    }
    if info.chapters_seek_off >= 0 && info.chapters_seek_off < src.len {
        let el, decl_end, st = ebml_peek_header(src, info.chapters_seek_off, src.len, false);
        if st == DemuxStatus.Ok && el.id == ID_CHAPTERS && !el.unknown_size && decl_end <= src.len {
            return el.payload_start, decl_end, true;
        }
    }
    return 0, 0, false;
}

// Extracts Matroska/WebM chapter markers from `info` + `src` into `out_chapters`.
fn webm_extract_chapters(
    info:         const WebmInfo&,
    src:          const u8[:],
    out_chapters: MediaChapter[>..]&,
    max_chapters: i64 = MEDIA_MAX_CHAPTERS,
) -> bool {
    out_chapters.clear();
    guard max_chapters > 0 else { return false; }
    let span_s, span_e, ok_span = webm_chapters_span(info, src);
    guard ok_span else { return true; }
    var pos = span_s;
    while pos < span_e {
        if out_chapters.len >= max_chapters { break; }
        let el, st = ebml_next_element(src, pos, span_e, false);
        guard st.ok() else { return false; }
        if el.id == ID_EDITION_ENTRY {
            guard webm_parse_edition(src, el, max_chapters, out_chapters) else { return false; }
        }
        pos = el.payload_end;
    }
    media_sort_chapters(out_chapters);
    return true;
}
