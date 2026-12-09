// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_tv;

const WEBM_DEFAULT_TC_NS: u64 = 1_000_000;
const WEBM_TRACK_VIDEO:   u64 = 1;

const ID_EBML:            u32 = 0x1A45DFA3;
const ID_DOC_TYPE:        u32 = 0x4282;
const ID_SEGMENT:         u32 = 0x18538067;
const ID_SEEK_HEAD:       u32 = 0x114D9B74;
const ID_INFO:            u32 = 0x1549A966;
const ID_TRACKS:          u32 = 0x1654AE6B;
const ID_CHAPTERS:        u32 = 0x1043A770;
const ID_CLUSTER:         u32 = 0x1F43B675;
const ID_CUES:            u32 = 0x1C53BB6B;
const ID_TAGS:            u32 = 0x1254C367;
const ID_ATTACHMENTS:     u32 = 0x1941A469;
const ID_TIMECODE_SCALE:  u32 = 0x2AD7B1;
const ID_DURATION:        u32 = 0x4489;
const ID_TRACK_ENTRY:     u32 = 0xAE;
const ID_TRACK_NUMBER:    u32 = 0xD7;
const ID_TRACK_TYPE:      u32 = 0x83;
const ID_DEF_DURATION:    u32 = 0x23E383;
const ID_CODEC_ID:        u32 = 0x86;
const ID_CODEC_PRIVATE:   u32 = 0x63A2;
const ID_VIDEO:           u32 = 0xE0;
const ID_PIXEL_WIDTH:     u32 = 0xB0;
const ID_PIXEL_HEIGHT:    u32 = 0xBA;
const ID_CLUSTER_TC:      u32 = 0xE7;
const ID_SIMPLE_BLOCK:    u32 = 0xA3;
const ID_BLOCK_GROUP:     u32 = 0xA0;
const ID_BLOCK:           u32 = 0xA1;
const ID_BLOCK_DURATION:  u32 = 0x9B;
const ID_REFERENCE_BLOCK: u32 = 0xFB;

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
    found:               bool       = false,
}

struct WebmInfo {
    doc_type:             WebmDocType    = WebmDocType.Unknown,
    segment_end:          i64            = -1,
    segment_unknown:      bool           = false,
    timecode_scale_ns:    u64            = WEBM_DEFAULT_TC_NS,
    duration_us:          i64            = 0,
    video:                WebmVideoTrack = WebmVideoTrack { .. },
    first_cluster_offset: i64            = -1,
    scan_pos:             i64            = -1,
    has_tracks:           bool           = false,
}

// Streaming cursor yielding video packets sequentially across WebM Clusters.
struct WebmVideoCursor {
    info:             WebmInfo,
    cluster_pos:      i64  = -1,
    cluster_end:      i64  = -1,
    cluster_unknown:  bool = false,
    elem_pos:         i64  = -1,
    cluster_tc_ticks: u64  = 0,
    in_cluster:       bool = false,
    saw_cluster:      bool = false,
}

// Returns true when `src` begins with an EBML header signature.
fn webm_probe(src: const u8[:]) -> bool {
    return src.len >= 4 && src[0] == 0x1A && src[1] == 0x45 && src[2] == 0xDF && src[3] == 0xA3;
}

// Extracts zero-copy CodecPrivate payload bytes (for example `avcC` or `av1C`) from `src`.
fn codec_private_slice(info: const WebmInfo&, src: const u8[:]) -> const u8[:] {
    return slice_range(src, info.video.codec_private_off, info.video.codec_private_len);
}

fn webm_codec_from_id(raw_id: const u8[:]) -> VideoCodec {
    let s = ebml_trim_nul(raw_id);
    if s == "V_VP8" { return VideoCodec.Vp8; }
    if s == "V_VP9" { return VideoCodec.Vp9; }
    if s == "V_AV1" { return VideoCodec.Av1; }
    if s == "V_MPEG4/ISO/AVC" { return VideoCodec.H264; }
    return VideoCodec.Unknown;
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
        }
        pos = el.payload_end;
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

fn webm_apply_track_scalar(src: const u8[:], el: EbmlElement, tr: WebmVideoTrack&, ttype: u64&) -> bool {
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
    } else if el.id == ID_CODEC_PRIVATE {
        tr.codec_private_off = el.payload_start;
        tr.codec_private_len = el.payload_end - el.payload_start;
    }
    return true;
}

fn webm_parse_track_entry(src: const u8[:], entry: EbmlElement, info: WebmInfo&) -> bool {
    var tr = WebmVideoTrack { .. };
    var ttype = 0 as u64;
    var pos = entry.payload_start;
    while pos < entry.payload_end {
        let el, st = ebml_next_element(src, pos, entry.payload_end, false);
        guard st.ok() else { return false; }
        if el.id == ID_VIDEO {
            guard webm_parse_video_box(src, el, tr) else { return false; }
        } else {
            guard webm_apply_track_scalar(src, el, tr, ttype) else { return false; }
        }
        pos = el.payload_end;
    }
    if ttype == WEBM_TRACK_VIDEO && tr.track_number > 0 && !info.video.found {
        tr.found = true;
        info.video = tr;
    }
    return true;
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

// Opens a WebM cluster cursor at the first cluster after the parsed header.
fn webm_open_video(src: const u8[:]) -> WebmVideoCursor, DemuxStatus {
    let info, st = webm_parse_header(src);
    var cur = WebmVideoCursor { info: info, .. };
    guard st.ok() else { return cur, st; }
    if info.first_cluster_offset >= 0 {
        cur.cluster_pos = info.first_cluster_offset;
    } else if info.segment_unknown || info.segment_end > src.len {
        cur.cluster_pos = info.scan_pos;
    }
    return cur, DemuxStatus.Ok;
}

fn webm_shift_off(off: i64&, drop: i64) {
    if off >= 0 {
        off -= drop;
        if off < 0 { off = 0; }
    }
}

// Returns the number of consumed prefix bytes before the cursor's current read position.
fn safe_drop_offset(cur: const WebmVideoCursor&) -> i64 {
    let pos = if cur.in_cluster { cur.elem_pos } else { cur.cluster_pos };
    return if pos > 0 { pos } else { 0 };
}

// Adjusts cursor and header offsets after dropping `drop` consumed bytes from the front of the buffer.
fn rebase(cur: WebmVideoCursor&, drop: i64) {
    guard drop > 0 else { return; }
    if !cur.info.segment_unknown { webm_shift_off(cur.info.segment_end, drop); }
    webm_shift_off(cur.info.first_cluster_offset, drop);
    webm_shift_off(cur.info.scan_pos, drop);
    if cur.info.video.codec_private_len > 0 && cur.info.video.codec_private_off >= 0 {
        cur.info.video.codec_private_off -= drop;
        if cur.info.video.codec_private_off < 0 {
            cur.info.video.codec_private_off = 0;
            cur.info.video.codec_private_len = 0;
        }
    }
    webm_shift_off(cur.cluster_pos, drop);
    webm_shift_off(cur.cluster_end, drop);
    webm_shift_off(cur.elem_pos, drop);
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

fn webm_parse_block_slice(
    cur:       const WebmVideoCursor&,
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

    let flags = src[rel_pos + 2];
    let lacing = (flags >> 1) & 3;
    guard lacing == 0 else { return pkt, false, DemuxStatus.Corrupted; }
    if tr_num != cur.info.video.track_number { return pkt, false, DemuxStatus.Ok; }

    let hi_rel:  u16 = src[rel_pos];
    let lo_rel:  u16 = src[rel_pos + 1];
    let raw_rel: u16 = (hi_rel << 8) | lo_rel;
    let rel_i16 = raw_rel as! i16;
    let pay_off = rel_pos + 3;
    pkt.data_off = pay_off;
    pkt.data_len = b_end - pay_off;
    pkt.pts_us = webm_compute_pts_us(cur.cluster_tc_ticks, rel_i16, cur.info.timecode_scale_ns);
    pkt.dts_us = pkt.pts_us;
    pkt.duration_us = dur_us;
    pkt.keyframe = if is_simple { (flags & 0x80) != 0 } else { kf_group };
    return pkt, true, DemuxStatus.Ok;
}

fn webm_handle_block_group(
    cur: const WebmVideoCursor&,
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
    let def_dur: i64 = (cur.info.video.default_duration_ns / 1000) as! i64;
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
        let def_dur: i64 = (cur.info.video.default_duration_ns / 1000) as! i64;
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

// Yields the next video track packet from `src`, skipping audio and metadata blocks.
fn next(cur: WebmVideoCursor&, src: const u8[:]) -> VideoPacket, DemuxStatus {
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
