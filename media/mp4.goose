// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_tv;

// Default fragment metadata from `mvex`/`trex` for fragmented MP4 playback.
struct Mp4TrexDefaults {
    found:            bool,
    track_id:         u32,
    default_duration: u32,
    default_size:     u32,
    default_flags:    u32,
}

// Demuxed MP4/fMP4 video track configuration metadata.
struct Mp4VideoTrack {
    found:        bool,
    track_id:     u32,
    codec:        VideoCodec,
    width:        i64,
    height:       i64,
    timescale:    u32,
    duration_us:  i64,
    nal_len_size: i32,
    extra_off:    i64,
    extra_len:    i64,
    trex:         Mp4TrexDefaults,
}

const MP4_KEYFRAME_CAP: i64 = 4096;

// Sequential packet cursor yielding coded video frames from MP4 (`stbl`) or fMP4 (`moof`).
struct Mp4VideoCursor {
    info:          Mp4VideoTrack,
    pos:           i64,
    is_fragmented: bool,
    moof_scan_pos: i64,
    moof_count:    i64,
    dropped_bytes: i64,
    kf_stride:     i64,
    keyframes:     i64[..MP4_KEYFRAME_CAP],
    samples:       VideoPacket[>..],
}

fn mp4_signed_ticks_to_us(ticks: i64, timescale: u32) -> i64 {
    if ticks >= 0 {
        return ticks_to_us(ticks as! u64, 1, timescale);
    }
    return -ticks_to_us((-ticks) as! u64, 1, timescale);
}

fn mp4_empty_track() -> Mp4VideoTrack {
    return Mp4VideoTrack {
        found:        false,
        track_id:     0,
        codec:        VideoCodec.Unknown,
        width:        0,
        height:       0,
        timescale:    0,
        duration_us:  0,
        nal_len_size: 4,
        extra_off:    0,
        extra_len:    0,
        trex: Mp4TrexDefaults {
            found:            false,
            track_id:         0,
            default_duration: 0,
            default_size:     0,
            default_flags:    0,
        },
    };
}

// Fast magic check matching ISO BMFF boxes or truncated leading box tags.
fn looks_like_mp4_hdr(src: const u8[:]) -> bool {
    if mp4_probe(src) { return true; }
    guard src.len >= 8 else { return false; }
    let tag = src[4..8];
    return tag == "ftyp" || tag == "styp" || tag == "moov" || tag == "moof" ||
        tag == "free" || tag == "skip" || tag == "wide" || tag == "mdat";
}

// Returns the decoder configuration record (`avcC`, `vpcC`, `av1C`) slice inside `src`.
fn mp4_extra_slice(tr: const Mp4VideoTrack&, src: const u8[:]) -> const u8[:] {
    return slice_range(src, tr.extra_off, tr.extra_len);
}

fn mp4_parse_tkhd(src: const u8[:], b: const Mp4Box&) -> u32 {
    let p = b.payload_start;
    let end = b.end;
    guard p >= 0 && end <= src.len && p + 4 <= end else { return 0; }
    let ver = src[p];
    let tid_off = if ver == 1 { p + 20 } else { p + 12 };
    guard tid_off + 4 <= end else { return 0; }
    return mp4_be_u32(src, tid_off);
}

fn mp4_parse_mdhd(src: const u8[:], b: const Mp4Box&) -> u32, i64 {
    let p = b.payload_start;
    let end = b.end;
    guard p >= 0 && end <= src.len && p + 4 <= end else { return 0, 0; }
    let ver = src[p];
    if ver == 1 {
        guard p + 28 <= end else { return 0, 0; }
        let ts = mp4_be_u32(src, p + 20);
        let dur = mp4_be_u64(src, p + 24);
        return ts, ticks_to_us(dur, 1, ts);
    }
    guard p + 20 <= end else { return 0, 0; }
    let ts = mp4_be_u32(src, p + 12);
    let dur: u64 = mp4_be_u32(src, p + 16);
    return ts, ticks_to_us(dur, 1, ts);
}

fn mp4_parse_hdlr_is_video(src: const u8[:], b: const Mp4Box&) -> bool {
    guard b.payload_start + 12 <= b.end else { return false; }
    return mp4_be_u32(src, b.payload_start + 8) == MP4_HANDLER_VIDE;
}

fn mp4_read_sample_entry(src: const u8[:], entry: const Mp4Box&, tr: Mp4VideoTrack&) -> bool {
    let codec = mp4_codec_from_sample_entry(entry.box_type);
    guard codec != VideoCodec.Unknown && entry.payload_start + 78 <= entry.end else {
        return false;
    }
    tr.codec = codec;
    tr.width = mp4_be_u16(src, entry.payload_start + 24);
    tr.height = mp4_be_u16(src, entry.payload_start + 26);
    let cfg_tag = mp4_cfg_box_for_codec(codec);
    if cfg_tag == 0 { return true; }
    let cfg, found = mp4_find_box(src, entry.payload_start + 78, entry.end, cfg_tag);
    if !found { return true; }
    tr.extra_off = cfg.payload_start;
    tr.extra_len = cfg.end - cfg.payload_start;
    let ex = mp4_extra_slice(tr, src);
    if codec == VideoCodec.H264 && ex.len >= 5 {
        let len_m1: i32 = ex[4] & 3;
        tr.nal_len_size = len_m1 + 1;
    }
    return true;
}

fn mp4_parse_stsd(src: const u8[:], stsd: const Mp4Box&, tr: Mp4VideoTrack&) {
    guard stsd.payload_start + 8 <= stsd.end else { return; }
    let cnt = mp4_be_u32(src, stsd.payload_start + 4);
    var pos = stsd.payload_start + 8;
    for _ in cnt {
        if pos >= stsd.end { break; }
        let entry, st = mp4_read_box(src, pos, stsd.end);
        if !st.ok() { break; }
        if mp4_read_sample_entry(src, entry, tr) { return; }
        pos = entry.end;
    }
}

fn mp4_stsz_sample_size(src: const u8[:], stsz: const Mp4Box&, sample_idx: i64) -> i64 {
    let p = stsz.payload_start;
    guard p + 12 <= stsz.end && sample_idx >= 0 else { return -1; }
    let const_sz = mp4_be_u32(src, p + 4);
    let cnt: i64 = mp4_be_u32(src, p + 8);
    guard sample_idx < cnt else { return -1; }
    if const_sz != 0 { return const_sz; }
    let off = p + 12 + sample_idx * 4;
    guard off + 4 <= stsz.end else { return -1; }
    return mp4_be_u32(src, off);
}

fn mp4_chunk_offset(src: const u8[:], chunk_box: const Mp4Box&, chunk_idx: i64) -> i64 {
    let p = chunk_box.payload_start;
    guard p + 8 <= chunk_box.end && chunk_idx >= 0 else { return -1; }
    let cnt: i64 = mp4_be_u32(src, p + 4);
    guard chunk_idx < cnt else { return -1; }
    if chunk_box.box_type == MP4_BOX_CO64 {
        let off = p + 8 + chunk_idx * 8;
        guard off + 8 <= chunk_box.end else { return -1; }
        let v = mp4_be_u64(src, off);
        return if v <= 0x7FFF_FFFF_FFFF_FFFF { v as! i64 } else { -1 };
    }
    let off = p + 8 + chunk_idx * 4;
    guard off + 4 <= chunk_box.end else { return -1; }
    return mp4_be_u32(src, off);
}

fn mp4_push_chunk_samples(
    src:       const u8[:],
    stsz:      const Mp4Box&,
    chunk_off: i64,
    spc:       i64,
    sidx:      i64&,
    total_cnt: i64,
    samples:   VideoPacket[>..]&,
) -> bool {
    guard chunk_off >= 0 else { return false; }
    var off = chunk_off;
    for _ in spc {
        if sidx >= total_cnt { return true; }
        let sz = mp4_stsz_sample_size(src, stsz, sidx);
        guard sz >= 0 && off <= 0x7FFF_FFFF_FFFF_FFFF - sz else { return false; }
        samples.push(
            VideoPacket {
                data_off:    off,
                data_len:    sz,
                pts_us:      0,
                dts_us:      0,
                duration_us: 0,
                keyframe:    true,
            },
        );
        off += sz;
        sidx += 1;
    }
    return true;
}

fn mp4_next_stsc_idx(
    src:    const u8[:],
    stsc:   const Mp4Box&,
    sc_cnt: i64,
    chunk:  i64,
    sc_idx: i64,
) -> i64 {
    guard sc_idx + 1 < sc_cnt else { return sc_idx; }
    let off = stsc.payload_start + 8 + (sc_idx + 1) * 12;
    guard off + 4 <= stsc.end else { return sc_idx; }
    let next_fc: i64 = mp4_be_u32(src, off);
    return if chunk + 1 >= next_fc { sc_idx + 1 } else { sc_idx };
}

fn mp4_build_sample_spans(
    src:     const u8[:],
    stbl:    const Mp4Box&,
    samples: VideoPacket[>..]&,
) -> bool {
    let stsc, ok_sc = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_STSC);
    let stsz, ok_sz = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_STSZ);
    var cbox, ok_co = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_STCO);
    if !ok_co { cbox, ok_co = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_CO64); }
    guard ok_sc && ok_sz && ok_co else { return false; }
    let hdr_ok = stsc.payload_start + 8 <= stsc.end && stsz.payload_start + 12 <= stsz.end &&
        cbox.payload_start + 8 <= cbox.end;
    guard hdr_ok else { return false; }
    let sc_cnt:    i64 = mp4_be_u32(src, stsc.payload_start + 4);
    let chunk_cnt: i64 = mp4_be_u32(src, cbox.payload_start + 4);
    let total_cnt: i64 = mp4_be_u32(src, stsz.payload_start + 8);
    guard sc_cnt > 0 && stsc.payload_start + 8 + sc_cnt * 12 <= stsc.end else { return false; }

    var sc_idx: i64 = 0;
    var sidx:   i64 = 0;
    for chunk in chunk_cnt {
        sc_idx = mp4_next_stsc_idx(src, stsc, sc_cnt, chunk, sc_idx);
        let spc: i64 = mp4_be_u32(src, stsc.payload_start + 8 + sc_idx * 12 + 4);
        let c_off = mp4_chunk_offset(src, cbox, chunk);
        if !mp4_push_chunk_samples(src, stsz, c_off, spc, sidx, total_cnt, samples) {
            return false;
        }
        if sidx >= total_cnt { break; }
    }
    return sidx == total_cnt;
}

fn mp4_apply_stts(
    src:       const u8[:],
    stbl:      const Mp4Box&,
    timescale: u32,
    samples:   VideoPacket[:],
) {
    let stts, found = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_STTS);
    guard found && stts.payload_start + 8 <= stts.end else { return; }
    let cnt: i64 = mp4_be_u32(src, stts.payload_start + 4);
    guard stts.payload_start + 8 + cnt * 8 <= stts.end else { return; }
    var idx: i64 = 0;
    var dts = 0 as u64;
    for r in cnt {
        let p = stts.payload_start + 8 + r * 8;
        let run_cnt:   i64 = mp4_be_u32(src, p);
        let run_delta: u64 = mp4_be_u32(src, p + 4);
        let dur_us = ticks_to_us(run_delta, 1, timescale);
        for _ in run_cnt {
            if idx < 0 || idx >= samples.len { return; }
            let us = ticks_to_us(dts, 1, timescale);
            let smp .= samples[idx];
            smp.dts_us = us;
            smp.pts_us = us;
            smp.duration_us = dur_us;
            dts += run_delta;
            idx += 1;
        }
    }
}

fn mp4_apply_ctts(
    src:       const u8[:],
    stbl:      const Mp4Box&,
    timescale: u32,
    samples:   VideoPacket[:],
) {
    let ctts, found = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_CTTS);
    let p0 = ctts.payload_start;
    let cend = ctts.end;
    guard found && p0 >= 0 && cend <= src.len && p0 + 8 <= cend else { return; }
    let ver = src[p0];
    let cnt: i64 = mp4_be_u32(src, p0 + 4);
    guard p0 + 8 + cnt * 8 <= cend else { return; }
    var idx: i64 = 0;
    for r in cnt {
        let p = p0 + 8 + r * 8;
        let run_cnt: i64 = mp4_be_u32(src, p);
        let cto: i64 = if ver == 1 {
            mp4_be_i32(src, p + 4)
        } else {
            mp4_be_u32(src, p + 4)
        };
        let off_us = mp4_signed_ticks_to_us(cto, timescale);
        for _ in run_cnt {
            if idx < 0 || idx >= samples.len { return; }
            let smp .= samples[idx];
            smp.pts_us = smp.dts_us + off_us;
            idx += 1;
        }
    }
}

fn mp4_apply_stss(src: const u8[:], stbl: const Mp4Box&, samples: VideoPacket[:]) {
    let stss, found = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_STSS);
    if !found { return; }
    guard stss.payload_start + 8 <= stss.end else { return; }
    let cnt: i64 = mp4_be_u32(src, stss.payload_start + 4);
    guard stss.payload_start + 8 + cnt * 4 <= stss.end else { return; }
    for &s in samples { s.keyframe = false; }
    let n = samples.len;
    for k in cnt {
        let one_based: i64 = mp4_be_u32(src, stss.payload_start + 8 + k * 4);
        if one_based >= 1 && one_based - 1 < n {
            samples[one_based - 1].keyframe = true;
        }
    }
}

fn mp4_count_keyframes(samples: const VideoPacket[:]) -> i64 {
    var kf_cnt: i64 = 0;
    for &s in samples {
        if s.keyframe { kf_cnt += 1; }
    }
    return kf_cnt;
}

fn mp4_fill_keyframes(
    keyframes: i64[..MP4_KEYFRAME_CAP]&,
    samples:   const VideoPacket[:],
    stride:    i64,
) {
    let n = samples.len;
    var seen: i64 = 0;
    for i in n {
        if samples[i].keyframe {
            if seen % stride == 0 && keyframes.len < MP4_KEYFRAME_CAP {
                keyframes.push(i);
            }
            seen += 1;
        }
    }
}

fn mp4_rebuild_keyframes(cur: Mp4VideoCursor&) {
    cur.keyframes.clear();
    cur.kf_stride = 1;
    let kf_cnt = mp4_count_keyframes(cur.samples[..]);
    guard cur.samples.len > 0 && kf_cnt > 0 else { return; }
    var stride: i64 = 1;
    if kf_cnt > MP4_KEYFRAME_CAP {
        stride = (kf_cnt + MP4_KEYFRAME_CAP - 1) / MP4_KEYFRAME_CAP;
    }
    cur.kf_stride = stride;
    mp4_fill_keyframes(cur.keyframes, cur.samples[..], stride);
}

fn mp4_parse_trex(src: const u8[:], moov: const Mp4Box&, tid: u32) -> Mp4TrexDefaults {
    var out = Mp4TrexDefaults {
        found:            false,
        track_id:         tid,
        default_duration: 0,
        default_size:     0,
        default_flags:    0,
    };
    let mvex, ok_m = mp4_find_box(src, moov.payload_start, moov.end, MP4_BOX_MVEX);
    if !ok_m { return out; }
    var pos = mvex.payload_start;
    while pos < mvex.end {
        let b, st = mp4_read_box(src, pos, mvex.end);
        if !st.ok() { break; }
        if b.box_type == MP4_BOX_TREX && b.payload_start + 24 <= b.end {
            if mp4_be_u32(src, b.payload_start + 4) == tid {
                out.found = true;
                out.default_duration = mp4_be_u32(src, b.payload_start + 12);
                out.default_size = mp4_be_u32(src, b.payload_start + 16);
                out.default_flags = mp4_be_u32(src, b.payload_start + 20);
                return out;
            }
        }
        if b.end <= pos { break; }
        pos = b.end;
    }
    return out;
}

fn mp4_populate_stbl(
    src:       const u8[:],
    stbl:      const Mp4Box&,
    timescale: u32,
    samples:   VideoPacket[>..]&,
) -> bool {
    let stsz, has_sz = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_STSZ);
    guard has_sz && stsz.payload_start + 12 <= stsz.end else { return true; }
    let sc = mp4_be_u32(src, stsz.payload_start + 8);
    if sc == 0 { return true; }
    if !mp4_build_sample_spans(src, stbl, samples) { return false; }
    mp4_apply_stts(src, stbl, timescale, samples[..]);
    mp4_apply_ctts(src, stbl, timescale, samples[..]);
    mp4_apply_stss(src, stbl, samples[..]);
    return true;
}

fn mp4_try_parse_video_trak(src: const u8[:], trak: const Mp4Box&, cur: Mp4VideoCursor&) -> bool {
    let tkhd, ok_tk = mp4_find_box(src, trak.payload_start, trak.end, MP4_BOX_TKHD);
    let mdia, ok_md = mp4_find_box(src, trak.payload_start, trak.end, MP4_BOX_MDIA);
    guard ok_tk && ok_md else { return false; }
    let hdlr, ok_hd = mp4_find_box(src, mdia.payload_start, mdia.end, MP4_BOX_HDLR);
    guard ok_hd && mp4_parse_hdlr_is_video(src, hdlr) else { return false; }
    let mdhd, ok_mh = mp4_find_box(src, mdia.payload_start, mdia.end, MP4_BOX_MDHD);
    let minf, ok_mi = mp4_find_box(src, mdia.payload_start, mdia.end, MP4_BOX_MINF);
    guard ok_mh && ok_mi else { return false; }
    let stbl, ok_sb = mp4_find_box(src, minf.payload_start, minf.end, MP4_BOX_STBL);
    let stsd, ok_sd = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_STSD);
    guard ok_sb && ok_sd else { return false; }

    var tr = mp4_empty_track();
    tr.track_id = mp4_parse_tkhd(src, tkhd);
    let ts, dur = mp4_parse_mdhd(src, mdhd);
    tr.timescale = ts;
    tr.duration_us = dur;
    mp4_parse_stsd(src, stsd, tr);
    if tr.codec == VideoCodec.Unknown { return false; }
    tr.found = true;
    guard mp4_populate_stbl(src, stbl, tr.timescale, cur.samples) else {
        cur.samples.clear();
        cur.keyframes.clear();
        cur.kf_stride = 1;
        return false;
    }
    mp4_rebuild_keyframes(cur);
    cur.info = tr;
    return true;
}

fn mp4_parse_tfhd(
    src:           const u8[:],
    tfhd:          const Mp4Box&,
    moof_off:      i64,
    dropped_bytes: i64,
    trex:          const Mp4TrexDefaults&,
) -> u32, i64, u32, u32, u32, bool {
    let p = tfhd.payload_start;
    guard p + 8 <= tfhd.end else { return 0, moof_off, 0, 0, 0, false; }
    let flags = mp4_be_u32(src, p) & 0x00FFFFFF;
    let tid = mp4_be_u32(src, p + 4);
    var cur = p + 8;
    var base_off = moof_off;
    if (flags & 0x000001) != 0 {
        guard cur + 8 <= tfhd.end else { return tid, base_off, 0, 0, 0, false; }
        let b64 = mp4_be_u64(src, cur);
        guard b64 <= 0x7FFF_FFFF_FFFF_FFFF else { return tid, base_off, 0, 0, 0, false; }
        let abs_off = b64 as! i64;
        guard abs_off >= dropped_bytes else { return tid, base_off, 0, 0, 0, false; }
        base_off = abs_off - dropped_bytes;
        cur += 8;
    }
    if (flags & 0x000002) != 0 {
        guard cur + 4 <= tfhd.end else { return tid, base_off, 0, 0, 0, false; }
        cur += 4;
    }
    var def_dur = trex.default_duration;
    var def_sz = trex.default_size;
    var def_fl = trex.default_flags;
    if (flags & 0x000008) != 0 {
        guard cur + 4 <= tfhd.end else { return tid, base_off, 0, 0, 0, false; }
        def_dur = mp4_be_u32(src, cur);
        cur += 4;
    }
    if (flags & 0x000010) != 0 {
        guard cur + 4 <= tfhd.end else { return tid, base_off, 0, 0, 0, false; }
        def_sz = mp4_be_u32(src, cur);
        cur += 4;
    }
    if (flags & 0x000020) != 0 {
        guard cur + 4 <= tfhd.end else { return tid, base_off, 0, 0, 0, false; }
        def_fl = mp4_be_u32(src, cur);
    }
    return tid, base_off, def_dur, def_sz, def_fl, true;
}

fn mp4_parse_tfdt(src: const u8[:], traf: const Mp4Box&) -> u64 {
    let tfdt, found = mp4_find_box(src, traf.payload_start, traf.end, MP4_BOX_TFDT);
    let p = tfdt.payload_start;
    let end = tfdt.end;
    if !found || p < 0 || end > src.len || p + 8 > end { return 0; }
    let ver = src[p];
    if ver == 1 && p + 12 <= end {
        return mp4_be_u64(src, p + 4);
    }
    return mp4_be_u32(src, p + 4);
}

struct Mp4TrunOpts {
    ver:          u8,
    flags:        u32,
    timescale:    u32,
    def_dur:      u32,
    def_sz:       u32,
    def_fl:       u32,
    first_fl:     u32,
    has_first_fl: bool,
}

fn mp4_read_trun_field(src: const u8[:], cur: i64&, end: i64, present: bool, fallback: u32) -> u32, bool {
    if !present { return fallback, true; }
    guard cur + 4 <= end else { return fallback, false; }
    let val = mp4_be_u32(src, cur);
    cur += 4;
    return val, true;
}

fn mp4_push_trun_sample(
    src:      const u8[:],
    cur:      i64&,
    end:      i64,
    opts:     const Mp4TrunOpts&,
    idx:      i64,
    data_off: i64&,
    base_dts: u64&,
    samples:  VideoPacket[>..]&,
) -> bool {
    let sdur, ok_d = mp4_read_trun_field(src, cur, end, (opts.flags & 0x000100) != 0, opts.def_dur);
    let ssz, ok_s = mp4_read_trun_field(src, cur, end, (opts.flags & 0x000200) != 0, opts.def_sz);
    let fl_def = if idx == 0 && opts.has_first_fl { opts.first_fl } else { opts.def_fl };
    let sfl, ok_f = mp4_read_trun_field(src, cur, end, (opts.flags & 0x000400) != 0, fl_def);
    let scto_u, ok_c = mp4_read_trun_field(src, cur, end, (opts.flags & 0x000800) != 0, 0);
    guard ok_d && ok_s && ok_f && ok_c else { return false; }

    var scto: i64 = scto_u;
    if opts.ver == 1 && (opts.flags & 0x000800) != 0 {
        scto = scto_u as! i32;
    }
    let sz_i: i64 = ssz;
    guard data_off >= 0 && sz_i >= 0 && data_off <= 0x7FFF_FFFF_FFFF_FFFF - sz_i else { return false; }
    let dts_us = ticks_to_us(base_dts, 1, opts.timescale);
    let pts_us = dts_us + mp4_signed_ticks_to_us(scto, opts.timescale);
    let dur_us = ticks_to_us(sdur, 1, opts.timescale);
    samples.push(
        VideoPacket {
            data_off:    data_off,
            data_len:    sz_i,
            pts_us:      pts_us,
            dts_us:      dts_us,
            duration_us: dur_us,
            keyframe:    (sfl & 0x00010000) == 0,
        },
    );
    data_off += sz_i;
    base_dts += sdur;
    return true;
}

fn mp4_parse_trun(
    src:       const u8[:],
    trun:      const Mp4Box&,
    base_off:  i64,
    data_pos:  i64&,
    base_dts:  u64&,
    timescale: u32,
    def_dur:   u32,
    def_sz:    u32,
    def_fl:    u32,
    samples:   VideoPacket[>..]&,
) -> bool {
    let p = trun.payload_start;
    let end = trun.end;
    guard p >= 0 && end <= src.len && p + 8 <= end else { return false; }
    let ver = src[p];
    let flags = mp4_be_u32(src, p) & 0x00FFFFFF;
    let cnt: i64 = mp4_be_u32(src, p + 4);
    var cur = p + 8;
    var data_off = data_pos;
    if (flags & 0x000001) != 0 {
        guard cur + 4 <= trun.end else { return false; }
        let delta: i64 = mp4_be_i32(src, cur);
        data_off = base_off + delta;
        cur += 4;
    }
    let has_first = (flags & 0x000004) != 0;
    let first_fl, ok_fl = mp4_read_trun_field(src, cur, trun.end, has_first, def_fl);
    guard ok_fl && data_off >= 0 else { return false; }
    if (flags & 0x000F00) != 0 && cnt > (trun.end - cur) / 4 { return false; }

    let opts = Mp4TrunOpts {
        ver:          ver,
        flags:        flags,
        timescale:    timescale,
        def_dur:      def_dur,
        def_sz:       def_sz,
        def_fl:       def_fl,
        first_fl:     first_fl,
        has_first_fl: has_first,
    };
    for i in cnt {
        if !mp4_push_trun_sample(
            src, cur, trun.end, opts, i, data_off, base_dts, samples,
        ) {
            return false;
        }
    }
    data_pos = data_off;
    return true;
}

struct Mp4FragTrackMeta {
    track_id:  u32,
    timescale: u32,
    trex:      Mp4TrexDefaults,
}

fn mp4_empty_trex() -> Mp4TrexDefaults {
    return Mp4TrexDefaults {
        found:            false,
        track_id:         0,
        default_duration: 0,
        default_size:     0,
        default_flags:    0,
    };
}

fn mp4_video_frag_meta(info: const Mp4VideoTrack&) -> Mp4FragTrackMeta {
    return Mp4FragTrackMeta {
        track_id:  info.track_id,
        timescale: info.timescale,
        trex:      info.trex,
    };
}

fn mp4_append_traf_samples(
    meta:          Mp4FragTrackMeta,
    is_fragmented: bool&,
    samples:       VideoPacket[>..]&,
    src:           const u8[:],
    traf:          const Mp4Box&,
    moof_off:      i64,
    dropped_bytes: i64,
) -> bool {
    let tfhd, ok_th = mp4_find_box(src, traf.payload_start, traf.end, MP4_BOX_TFHD);
    if !ok_th { return true; }
    let tid, base_off, def_dur, def_sz, def_fl, th_ok = mp4_parse_tfhd(
        src, tfhd, moof_off, dropped_bytes, meta.trex,
    );
    if !th_ok || tid != meta.track_id { return true; }
    is_fragmented = true;
    var dts = mp4_parse_tfdt(src, traf);
    var data_pos = base_off;
    var tp = traf.payload_start;
    while tp < traf.end {
        let trun, st_tr = mp4_read_box(src, tp, traf.end);
        if !st_tr.ok() { break; }
        if trun.box_type == MP4_BOX_TRUN {
            if !mp4_parse_trun(
                src, trun, base_off, data_pos, dts, meta.timescale, def_dur, def_sz, def_fl,
                samples,
            ) {
                return false;
            }
        }
        if trun.end <= tp { break; }
        tp = trun.end;
    }
    return true;
}

fn mp4_append_moof_samples(
    meta:          Mp4FragTrackMeta,
    is_fragmented: bool&,
    samples:       VideoPacket[>..]&,
    src:           const u8[:],
    moof:          const Mp4Box&,
    dropped_bytes: i64,
) -> bool {
    var pos = moof.payload_start;
    while pos < moof.end {
        let traf, st = mp4_read_box(src, pos, moof.end);
        if !st.ok() { break; }
        if traf.box_type == MP4_BOX_TRAF {
            if !mp4_append_traf_samples(meta, is_fragmented, samples, src, traf, moof.offset, dropped_bytes) {
                return false;
            }
        }
        if traf.end <= pos { break; }
        pos = traf.end;
    }
    return true;
}

fn mp4_append_traf(
    cur:           Mp4VideoCursor&,
    src:           const u8[:],
    traf:          const Mp4Box&,
    moof_off:      i64,
    dropped_bytes: i64,
) -> bool {
    let meta = mp4_video_frag_meta(cur.info);
    return mp4_append_traf_samples(meta, cur.is_fragmented, cur.samples, src, traf, moof_off, dropped_bytes);
}

fn mp4_append_moof_box_with_base(
    cur:           Mp4VideoCursor&,
    src:           const u8[:],
    moof:          const Mp4Box&,
    dropped_bytes: i64,
) -> bool {
    let meta = mp4_video_frag_meta(cur.info);
    return mp4_append_moof_samples(meta, cur.is_fragmented, cur.samples, src, moof, dropped_bytes);
}

// Appends all video fragment samples from a `moof` box into `cur.samples`.
fn mp4_append_moof_box(cur: Mp4VideoCursor&, src: const u8[:], moof: const Mp4Box&) -> bool {
    return mp4_append_moof_box_with_base(cur, src, moof, cur.dropped_bytes);
}

fn mp4_empty_packet() -> VideoPacket {
    return VideoPacket {
        data_off:    0,
        data_len:    0,
        pts_us:      0,
        dts_us:      0,
        duration_us: 0,
        keyframe:    false,
    };
}

fn mp4_peek_box_span(src: const u8[:], off: i64, limit: i64) -> Mp4Box, bool, DemuxStatus {
    var b = Mp4Box { box_type: 0, offset: off, payload_start: off, end: off };
    guard off >= 0 && limit >= 0 && limit <= src.len else {
        return b, false, DemuxStatus.Corrupted;
    }
    let btype, hdr_sz, bsize, st = mp4_decode_box_hdr(src, off, limit, limit - off);
    if !st.ok() { return b, false, st; }
    guard off <= 0x7FFF_FFFF_FFFF_FFFF - bsize else { return b, false, DemuxStatus.Corrupted; }
    b.box_type = btype;
    b.payload_start = off + hdr_sz;
    b.end = off + bsize;
    return b, b.end <= limit, DemuxStatus.Ok;
}

fn mp4_is_pre_moov_box(btype: u32) -> bool {
    return btype == MP4_BOX_FTYP || btype == MP4_BOX_STYP || btype == MP4_BOX_MDAT ||
        btype == 0x66726565 || btype == 0x736B6970 || btype == 0x77696465 || btype == 0x7064696E;
}

fn mp4_find_moov(src: const u8[:]) -> Mp4Box, DemuxStatus {
    var pos: i64 = 0;
    let end = src.len;
    var saw_valid = false;
    while pos < end {
        let bx, st = mp4_read_box(src, pos, end);
        if st == DemuxStatus.NeedMoreInput { return bx, DemuxStatus.NeedMoreInput; }
        if !st.ok() { return bx, DemuxStatus.InvalidHeader; }
        if bx.box_type == MP4_BOX_MOOV { return bx, DemuxStatus.Ok; }
        if bx.box_type == MP4_BOX_MOOF { return bx, DemuxStatus.InvalidHeader; }
        if !mp4_is_pre_moov_box(bx.box_type) && !saw_valid {
            return bx, DemuxStatus.InvalidHeader;
        }
        saw_valid = true;
        if bx.end <= pos { return bx, DemuxStatus.InvalidHeader; }
        pos = bx.end;
    }
    return Mp4Box { box_type: 0, offset: 0, payload_start: 0, end: 0 }, DemuxStatus.NeedMoreInput;
}

struct Mp4FragScanState {
    is_fragmented: bool,
    moof_scan_pos: i64,
    moof_count:    i64,
    dropped_bytes: i64,
}

fn mp4_scan_fragment_box_state(
    meta:    Mp4FragTrackMeta,
    state:   Mp4FragScanState&,
    samples: VideoPacket[>..]&,
    src:     const u8[:],
) -> bool, DemuxStatus {
    let bx, complete, st = mp4_peek_box_span(src, state.moof_scan_pos, src.len);
    if st == DemuxStatus.End { return true, DemuxStatus.Ok; }
    if !st.ok() { return true, st; }
    if bx.box_type != MP4_BOX_MOOF {
        if !complete {
            if bx.end > src.len { state.moof_scan_pos = bx.end; }
            return true, DemuxStatus.NeedMoreInput;
        }
        state.moof_scan_pos = bx.end;
        return false, DemuxStatus.Ok;
    }
    if !complete { return true, DemuxStatus.NeedMoreInput; }
    if !mp4_append_moof_samples(meta, state.is_fragmented, samples, src, bx, state.dropped_bytes) {
        return true, DemuxStatus.Corrupted;
    }
    state.moof_count += 1;
    state.moof_scan_pos = bx.end;
    return false, DemuxStatus.Ok;
}

fn mp4_scan_fragments_state(
    found:   bool,
    meta:    Mp4FragTrackMeta,
    state:   Mp4FragScanState&,
    samples: VideoPacket[>..]&,
    src:     const u8[:],
) -> DemuxStatus {
    guard found else { return DemuxStatus.InvalidHeader; }
    let end = src.len;
    while state.moof_scan_pos < end {
        let done, st = mp4_scan_fragment_box_state(meta, state, samples, src);
        if done { return st; }
    }
    if state.moof_scan_pos > end { return DemuxStatus.NeedMoreInput; }
    return DemuxStatus.Ok;
}

fn mp4_scan_fragments(cur: Mp4VideoCursor&, src: const u8[:]) -> DemuxStatus {
    var st_s = Mp4FragScanState {
        is_fragmented: cur.is_fragmented,
        moof_scan_pos: cur.moof_scan_pos,
        moof_count:    cur.moof_count,
        dropped_bytes: cur.dropped_bytes,
    };
    let st = mp4_scan_fragments_state(cur.info.found, mp4_video_frag_meta(cur.info), st_s, cur.samples, src);
    cur.is_fragmented = st_s.is_fragmented;
    cur.moof_scan_pos = st_s.moof_scan_pos;
    cur.moof_count = st_s.moof_count;
    return st;
}

fn mp4_samples_in_bounds(samples: const VideoPacket[:], start: i64, limit: i64) -> bool {
    let n = samples.len;
    let s0 = if start >= 0 { start } else { 0 };
    for i in s0..n {
        let p = samples[i];
        if p.data_off < 0 || p.data_off + p.data_len > limit { return false; }
    }
    return true;
}

fn mp4_rollback_samples(cur: Mp4VideoCursor&, saved_len: i64, saved_frag: bool, saved_moofs: i64) {
    if saved_len == 0 {
        cur.samples.clear();
        cur.keyframes.clear();
        cur.kf_stride = 1;
    } else {
        cur.samples.resize(saved_len);
        if cur.keyframes.len > 0 { mp4_rebuild_keyframes(cur); }
    }
    cur.is_fragmented = saved_frag;
    cur.moof_count = saved_moofs;
}

fn mp4_append_fragment_box_samples(
    meta:          Mp4FragTrackMeta,
    is_fragmented: bool&,
    moof_count:    i64&,
    samples:       VideoPacket[>..]&,
    seg:           const u8[:],
    pos:           i64&,
) -> bool, DemuxStatus {
    let b, st = mp4_read_box(seg, pos, seg.len);
    if st == DemuxStatus.End { return true, DemuxStatus.Ok; }
    if !st.ok() { return true, st; }
    if b.box_type == MP4_BOX_MOOF {
        if !mp4_append_moof_samples(meta, is_fragmented, samples, seg, b, 0) {
            return true, DemuxStatus.Corrupted;
        }
        moof_count += 1;
    }
    if b.end <= pos { return true, DemuxStatus.Ok; }
    pos = b.end;
    return false, DemuxStatus.Ok;
}

fn mp4_append_fragment_samples(
    meta:          Mp4FragTrackMeta,
    is_fragmented: bool&,
    moof_count:    i64&,
    samples:       VideoPacket[>..]&,
    seg:           const u8[:],
    saved_len:     i64,
) -> DemuxStatus {
    var pos: i64 = 0;
    let end = seg.len;
    while pos < end {
        let done, st = mp4_append_fragment_box_samples(meta, is_fragmented, moof_count, samples, seg, pos);
        if !done { continue; }
        if !st.ok() { return st; }
        break;
    }
    if !mp4_samples_in_bounds(samples[..], saved_len, seg.len) {
        return DemuxStatus.NeedMoreInput;
    }
    return DemuxStatus.Ok;
}

// Parses a standalone media segment (`styp`/`moof`/`mdat`) and appends samples to `cur`.
fn mp4_append_fragment(cur: Mp4VideoCursor&, seg: const u8[:]) -> DemuxStatus {
    guard cur.info.found else { return DemuxStatus.InvalidHeader; }
    let saved_len = cur.samples.len;
    let saved_frag = cur.is_fragmented;
    let saved_moofs = cur.moof_count;
    let st = mp4_append_fragment_samples(
        mp4_video_frag_meta(cur.info), cur.is_fragmented, cur.moof_count, cur.samples, seg, saved_len,
    );
    if !st.ok() {
        mp4_rollback_samples(cur, saved_len, saved_frag, saved_moofs);
    }
    return st;
}

fn mp4_parse_moov_traks(cur: Mp4VideoCursor&, src: const u8[:], moov: const Mp4Box&) -> bool {
    var pos = moov.payload_start;
    while pos < moov.end {
        let ch, st = mp4_read_box(src, pos, moov.end);
        if !st.ok() { break; }
        if ch.box_type == MP4_BOX_TRAK && mp4_try_parse_video_trak(src, ch, cur) { break; }
        if ch.end <= pos { break; }
        pos = ch.end;
    }
    return cur.info.found;
}

fn mp4_reset_cursor(cur: Mp4VideoCursor&) {
    cur.info = mp4_empty_track();
    cur.samples.clear();
    cur.keyframes.clear();
    cur.kf_stride = 1;
    cur.pos = 0;
    cur.is_fragmented = false;
    cur.moof_scan_pos = 0;
    cur.moof_count = 0;
    cur.dropped_bytes = 0;
}

fn mp4_open_moov_box(
    cur:           Mp4VideoCursor&,
    src:           const u8[:],
    moov:          const Mp4Box&,
    moov_file_off: i64,
) -> DemuxStatus {
    guard moov_file_off >= 0 && moov.end <= 0x7FFF_FFFF_FFFF_FFFF - moov_file_off else {
        return DemuxStatus.Corrupted;
    }
    guard mp4_parse_moov_traks(cur, src, moov) else { return DemuxStatus.InvalidHeader; }

    cur.info.trex = mp4_parse_trex(src, moov, cur.info.track_id);
    cur.is_fragmented = cur.samples.len == 0 || cur.info.trex.found;
    cur.moof_scan_pos = moov_file_off + moov.end;
    return DemuxStatus.Ok;
}

// Opens an MP4 / fMP4 byte buffer on its primary video track, skipping non-video tracks.
fn mp4_open_video(cur: Mp4VideoCursor&, src: const u8[:]) -> DemuxStatus {
    mp4_reset_cursor(cur);
    let moov, st_m = mp4_find_moov(src);
    guard st_m.ok() else { return st_m; }
    let st = mp4_open_moov_box(cur, src, moov, 0);
    guard st.ok() else { return st; }
    if cur.is_fragmented {
        let fst = mp4_scan_fragments(cur, src);
        if fst == DemuxStatus.Corrupted || fst == DemuxStatus.InvalidHeader { return fst; }
    }
    return DemuxStatus.Ok;
}

// Opens a `moov` box loaded cleanly from `moov_file_off`, keeping file-absolute sample offsets.
fn mp4_open_video_moov_at(
    cur:           Mp4VideoCursor&,
    moov_src:      const u8[:],
    moov_file_off: i64,
) -> DemuxStatus {
    mp4_reset_cursor(cur);
    guard moov_file_off >= 0 else { return DemuxStatus.Corrupted; }
    if moov_src.len == 0 { return DemuxStatus.NeedMoreInput; }
    let moov, st_b = mp4_read_box(moov_src, 0, moov_src.len);
    if st_b == DemuxStatus.NeedMoreInput { return DemuxStatus.NeedMoreInput; }
    guard st_b.ok() && moov.box_type == MP4_BOX_MOOV else { return DemuxStatus.InvalidHeader; }
    return mp4_open_moov_box(cur, moov_src, moov, moov_file_off);
}

fn mp4_bsearch_kf_slot(
    kfs:       const i64[:],
    samples:   const VideoPacket[:],
    target_us: i64,
) -> i64 {
    let k_len = kfs.len;
    let s_len = samples.len;
    var lo: i64 = 0;
    var hi: i64 = k_len;
    while lo >= 0 && lo < hi && hi <= k_len {
        let mid = lo + (hi - lo) / 2;
        guard mid >= 0 && mid < k_len else { break; }
        let si = kfs[mid];
        guard si >= 0 && si < s_len else { break; }
        if samples[si].pts_us <= target_us {
            lo = mid + 1;
        } else {
            hi = mid;
        }
    }
    return lo - 1;
}

fn mp4_scan_kf_window(
    samples:   const VideoPacket[:],
    lo_idx:    i64,
    hi_idx:    i64,
    target_us: i64,
) -> i64 {
    let s_len = samples.len;
    let lo = if lo_idx >= 0 { lo_idx } else { 0 };
    let hi = if hi_idx <= s_len { hi_idx } else { s_len };
    var best = lo;
    for i in lo..hi {
        let s = samples[i];
        if s.keyframe && s.pts_us <= target_us { best = i; }
    }
    return best;
}

// Returns the latest keyframe sample index with `pts_us <= target_us`, `0` if none match, or `-1` if empty.
fn mp4_find_seek_sample(cur: const Mp4VideoCursor&, target_us: i64) -> i64 {
    let samples = cur.samples[..];
    let n = samples.len;
    if n == 0 { return -1; }
    if cur.keyframes.len > 0 {
        let kfs = cur.keyframes[..];
        let slot = mp4_bsearch_kf_slot(kfs, samples, target_us);
        if slot < 0 || slot >= kfs.len { return 0; }
        let lo_idx = kfs[slot];
        if cur.kf_stride <= 1 { return lo_idx; }
        let hi_idx = if slot + 1 < kfs.len { kfs[slot + 1] } else { n };
        return mp4_scan_kf_window(samples, lo_idx, hi_idx, target_us);
    }
    var best: i64 = 0;
    for i in n {
        let s = samples[i];
        if s.keyframe && s.pts_us <= target_us { best = i; }
    }
    return best;
}

fn mp4_safe_drop_offset_fields(
    is_fragmented: bool,
    moof_scan_pos: i64,
    pos:           i64,
    samples:       const VideoPacket[:],
    src_len:       i64,
) -> i64 {
    var lim = src_len;
    if is_fragmented && moof_scan_pos >= 0 && moof_scan_pos < lim {
        lim = moof_scan_pos;
    }
    let n = samples.len;
    var s0 = pos;
    if s0 < 0 { s0 = 0; }
    if s0 > n { s0 = n; }
    for i in s0..n {
        let off = samples[i].data_off;
        if off >= 0 && off < lim { lim = off; }
    }
    return lim;
}

// Returns the maximum leading byte count that can safely be dropped without invalidating pending samples or `moof` headers.
fn safe_drop_offset(cur: const Mp4VideoCursor&, src_len: i64) -> i64 {
    return mp4_safe_drop_offset_fields(
        cur.is_fragmented, cur.moof_scan_pos, cur.pos, cur.samples[..], src_len,
    );
}

fn mp4_rebase_header_offs(cur: Mp4VideoCursor&, drop: i64) {
    cur.dropped_bytes += drop;
    if cur.info.extra_len > 0 && cur.info.extra_off >= 0 {
        cur.info.extra_off -= drop;
        if cur.info.extra_off < 0 {
            cur.info.extra_off = 0;
            cur.info.extra_len = 0;
        }
    }
    if cur.moof_scan_pos >= 0 {
        cur.moof_scan_pos -= drop;
        if cur.moof_scan_pos < 0 { cur.moof_scan_pos = 0; }
    }
}

fn mp4_shift_samples(samples: VideoPacket[>..]&, start: i64, rem: i64, drop: i64) {
    for i in rem {
        let src_i = start + i;
        guard src_i >= 0 && src_i < samples.len && i < samples.len else { break; }
        var pkt = samples[src_i];
        pkt.data_off -= drop;
        if pkt.data_off < 0 {
            pkt.data_off = -1;
            pkt.data_len = 0;
        }
        samples[i] = pkt;
    }
    samples.resize(rem);
}

// Drops consumed packet entries and shifts remaining sample/moof offsets after dropping `drop` leading bytes.
fn rebase(cur: Mp4VideoCursor&, drop: i64) {
    guard drop > 0 else { return; }
    mp4_rebase_header_offs(cur, drop);
    let n = cur.samples.len;
    let start = if cur.pos > 0 { cur.pos } else { 0 };
    if start >= n {
        cur.samples.clear();
        cur.keyframes.clear();
        cur.kf_stride = 1;
        cur.pos = 0;
        return;
    }
    mp4_shift_samples(cur.samples, start, n - start, drop);
    cur.pos = 0;
    if cur.keyframes.len > 0 {
        mp4_rebuild_keyframes(cur);
    }
}

fn mp4_pop_sample(
    pos:           i64&,
    is_fragmented: bool,
    moof_count:    i64,
    samples:       const VideoPacket[:],
    src:           const u8[:],
) -> VideoPacket, DemuxStatus {
    let idx = pos;
    guard idx >= 0 && idx < samples.len else {
        if idx >= 0 && is_fragmented && moof_count == 0 {
            return mp4_empty_packet(), DemuxStatus.NeedMoreInput;
        }
        return mp4_empty_packet(), DemuxStatus.End;
    }
    let pkt = samples[idx];
    if pkt.data_off < 0 || pkt.data_off + pkt.data_len > src.len {
        return mp4_empty_packet(), DemuxStatus.NeedMoreInput;
    }
    pos = idx + 1;
    return pkt, DemuxStatus.Ok;
}

// Yields the next coded video packet from `cur`, or `DemuxStatus.End` / `NeedMoreInput`.
fn next(cur: Mp4VideoCursor&, src: const u8[:]) -> VideoPacket, DemuxStatus {
    if cur.pos >= cur.samples.len && cur.is_fragmented {
        let st = mp4_scan_fragments(cur, src);
        if !st.ok() && cur.pos >= cur.samples.len { return mp4_empty_packet(), st; }
    }
    return mp4_pop_sample(cur.pos, cur.is_fragmented, cur.moof_count, cur.samples[..], src);
}

enum Mp4AudioCodecKind {
    Unknown,
    Aac,
    Opus,
    Flac,
    Mp3,
    Alac,
    Ac3,
    Eac3,
}

enum Mp4SubCodecKind {
    Unknown,
    Tx3g,
    Wvtt,
}

struct Mp4AudioTrackInfo {
    track_id:    u32               = 0,
    timescale:   u32               = 0,
    duration_us: i64               = 0,
    sample_rate: u32               = 0,
    channels:    u16               = 0,
    codec:       Mp4AudioCodecKind = Mp4AudioCodecKind.Unknown,
    lang_len:    i32               = 0,
    lang:        u8[16]            = [0; 16],
    cfg_len:     i32               = 0,
    cfg_bytes:   u8[64]            = [0; 64],
}

struct Mp4SubTrackInfo {
    track_id:    u32             = 0,
    timescale:   u32             = 0,
    duration_us: i64             = 0,
    codec:       Mp4SubCodecKind = Mp4SubCodecKind.Unknown,
    lang_len:    i32             = 0,
    lang:        u8[16]          = [0; 16],
}

fn mp4_parse_mdhd_lang(src: const u8[:], b: const Mp4Box&, lang: u8[16]&, lang_len: i32&) {
    let p = b.payload_start;
    let end = b.end;
    guard p >= 0 && end <= src.len && p + 4 <= end else { return; }
    let ver = src[p];
    let loff = if ver == 1 { p + 32 } else { p + 20 };
    guard loff + 2 <= end else { return; }
    let raw = mp4_be_u16(src, loff);
    let c0 = (raw >> 10) & 31;
    let c1 = (raw >> 5) & 31;
    let c2 = raw & 31;
    guard c0 >= 1 && c0 <= 26 && c1 >= 1 && c1 <= 26 && c2 >= 1 && c2 <= 26 else { return; }
    lang[0] = (c0 + 0x60) as! u8;
    lang[1] = (c1 + 0x60) as! u8;
    lang[2] = (c2 + 0x60) as! u8;
    lang_len = 3;
}

fn mp4_copy_cfg(dst: u8[64]&, dst_len: i32&, raw: const u8[:]) {
    let n = if raw.len < 64 { raw.len } else { 64 };
    dst_len = n as! i32;
    for i in n {
        dst[i] = raw[i];
    }
}

fn mp4_read_esds_tag(src: const u8[:], pos: i64, limit: i64) -> u8, i64, i64, bool {
    guard pos >= 0 && pos < limit && limit <= src.len else { return 0, 0, 0, false; }
    let tag = src[pos];
    var cur = pos + 1;
    var sz: i64 = 0;
    var ok_len = false;
    for _ in 4 {
        guard cur < limit else { return 0, 0, 0, false; }
        let b = src[cur];
        cur += 1;
        let low_b: i64 = b & 0x7F;
        sz = (sz << 7) | low_b;
        if (b & 0x80) == 0 {
            ok_len = true;
            break;
        }
    }
    guard ok_len && sz >= 0 && cur <= limit - sz else { return 0, 0, 0, false; }
    return tag, cur, cur + sz, true;
}

fn mp4_esds_skip_header(src: const u8[:], es_s: i64, es_e: i64) -> i64, bool {
    guard es_e - es_s >= 3 else { return 0, false; }
    let flags = src[es_s + 2];
    var p = es_s + 3;
    if (flags & 0x80) != 0 { p += 2; }
    if (flags & 0x40) != 0 {
        guard p < es_e else { return 0, false; }
        let ulen: i64 = src[p];
        p += 1 + ulen;
    }
    if (flags & 0x20) != 0 { p += 2; }
    guard p <= es_e else { return 0, false; }
    return p, true;
}

fn mp4_esds_codec_from_oti(oti: u8) -> Mp4AudioCodecKind {
    if oti == 0x40 || oti == 0x66 || oti == 0x67 || oti == 0x68 { return Mp4AudioCodecKind.Aac; }
    if oti == 0x69 || oti == 0x6B { return Mp4AudioCodecKind.Mp3; }
    if oti == 0xA5 { return Mp4AudioCodecKind.Ac3; }
    if oti == 0xA6 { return Mp4AudioCodecKind.Eac3; }
    return Mp4AudioCodecKind.Unknown;
}

fn mp4_esds_find_asc(src: const u8[:], ss: i64, se: i64, out: Mp4AudioTrackInfo&) -> bool {
    var dp = ss + 13;
    while dp < se {
        let dtag, ds, de, ok_d = mp4_read_esds_tag(src, dp, se);
        guard ok_d else { break; }
        if dtag == 0x05 {
            mp4_copy_cfg(out.cfg_bytes, out.cfg_len, slice_range(src, ds, de - ds));
            return out.codec != Mp4AudioCodecKind.Unknown;
        }
        dp = de;
    }
    return out.codec == Mp4AudioCodecKind.Mp3 || out.codec == Mp4AudioCodecKind.Ac3 ||
        out.codec == Mp4AudioCodecKind.Eac3;
}

fn mp4_parse_esds_cfg(src: const u8[:], esds: const Mp4Box&, out: Mp4AudioTrackInfo&) -> bool {
    guard esds.payload_start >= 0 && esds.end <= src.len && esds.payload_start + 4 <= esds.end else {
        return false;
    }
    let tag, es_s, es_e, ok0 = mp4_read_esds_tag(src, esds.payload_start + 4, esds.end);
    guard ok0 && tag == 0x03 else { return false; }
    var p, ok1 = mp4_esds_skip_header(src, es_s, es_e);
    guard ok1 else { return false; }
    while p < es_e {
        let stag, ss, se, ok_s = mp4_read_esds_tag(src, p, es_e);
        guard ok_s else { return false; }
        if stag == 0x04 && se - ss >= 13 {
            out.codec = mp4_esds_codec_from_oti(src[ss]);
            return mp4_esds_find_asc(src, ss, se, out);
        }
        p = se;
    }
    return false;
}

fn mp4_find_child_audio_box(src: const u8[:], start: i64, end: i64, box_type: u32) -> Mp4Box, bool {
    let bx, ok = mp4_find_box(src, start, end, box_type);
    if ok { return bx, true; }
    let wave, ok_w = mp4_find_box(src, start, end, MP4_BOX_WAVE);
    if !ok_w { return bx, false; }
    return mp4_find_box(src, wave.payload_start, wave.end, box_type);
}

fn mp4_write_le16_buf(dst: u8[64]&, pos: i64, v: u16) {
    dst[pos] = (v & 0xFF) as! u8;
    dst[pos + 1] = ((v >> 8) & 0xFF) as! u8;
}

fn mp4_write_le32_buf(dst: u8[64]&, pos: i64, v: u32) {
    mp4_write_le16_buf(dst, pos, (v & 0xFFFF) as! u16);
    mp4_write_le16_buf(dst, pos + 2, ((v >> 16) & 0xFFFF) as! u16);
}

fn mp4_parse_dops_cfg(src: const u8[:], dops: const Mp4Box&, out: Mp4AudioTrackInfo&) -> bool {
    let p = dops.payload_start;
    let end = dops.end;
    guard p >= 0 && end <= src.len && end - p >= 11 else { return false; }
    let ch = src[p + 1];
    guard src[p] == 0 && ch >= 1 else { return false; }
    let pre_skip = mp4_be_u16(src, p + 2);
    let in_sr = mp4_be_u32(src, p + 4);
    let gain_u = mp4_be_u16(src, p + 8);
    let map_fam = src[p + 10];
    let ch_i:  i64 = ch;
    let total: i64 = if map_fam == 0 { 19 } else { 21 + ch_i };
    guard total <= 64 else { return false; }
    guard map_fam == 0 || (end - p >= 13 + ch_i) else { return false; }

    let magic = "OpusHead";
    for i in 8 { out.cfg_bytes[i] = magic[i]; }
    out.cfg_bytes[8] = 1;
    out.cfg_bytes[9] = ch;
    mp4_write_le16_buf(out.cfg_bytes, 10, pre_skip);
    mp4_write_le32_buf(out.cfg_bytes, 12, in_sr);
    mp4_write_le16_buf(out.cfg_bytes, 16, gain_u);
    out.cfg_bytes[18] = map_fam;
    if map_fam != 0 {
        for i in 0..(2 + ch_i) {
            out.cfg_bytes[19 + i] = src[p + 11 + i];
        }
    }
    out.cfg_len = total as! i32;
    out.codec = Mp4AudioCodecKind.Opus;
    out.sample_rate = 48000;
    out.channels = ch;
    return true;
}

fn mp4_parse_dfla_cfg(src: const u8[:], dfla: const Mp4Box&, out: Mp4AudioTrackInfo&) -> bool {
    let p = dfla.payload_start + 8;
    guard dfla.payload_start >= 0 && dfla.end <= src.len && p + 34 <= dfla.end else { return false; }
    mp4_copy_cfg(out.cfg_bytes, out.cfg_len, slice_range(src, p, 34));
    out.codec = Mp4AudioCodecKind.Flac;
    return true;
}

fn mp4_parse_alac_cfg(src: const u8[:], alac: const Mp4Box&, out: Mp4AudioTrackInfo&) -> bool {
    let plen = alac.end - alac.payload_start;
    guard alac.payload_start >= 0 && alac.end <= src.len else { return false; }
    let off = if plen >= 28 { alac.payload_start + 4 } else if plen >= 24 { alac.payload_start } else { return false; };
    mp4_copy_cfg(out.cfg_bytes, out.cfg_len, slice_range(src, off, 24));
    out.codec = Mp4AudioCodecKind.Alac;
    return true;
}

fn mp4_read_audio_sample_entry(src: const u8[:], entry: const Mp4Box&, out: Mp4AudioTrackInfo&) -> bool {
    guard entry.payload_start >= 0 && entry.end <= src.len && entry.payload_start + 28 <= entry.end else {
        return false;
    }
    out.channels = mp4_be_u16(src, entry.payload_start + 16);
    out.sample_rate = mp4_be_u16(src, entry.payload_start + 24);
    let sub_s = entry.payload_start + 28;
    if entry.box_type == MP4_BOX_MP4A {
        let esds, ok = mp4_find_child_audio_box(src, sub_s, entry.end, MP4_BOX_ESDS);
        return ok && mp4_parse_esds_cfg(src, esds, out);
    }
    if entry.box_type == MP4_BOX_OPUS {
        let dops, ok = mp4_find_box(src, sub_s, entry.end, MP4_BOX_DOPS);
        return ok && mp4_parse_dops_cfg(src, dops, out);
    }
    if entry.box_type == MP4_BOX_FLAC {
        let dfla, ok = mp4_find_box(src, sub_s, entry.end, MP4_BOX_DFLA);
        return ok && mp4_parse_dfla_cfg(src, dfla, out);
    }
    if entry.box_type == MP4_BOX_ALAC {
        let alac, ok = mp4_find_child_audio_box(src, sub_s, entry.end, MP4_BOX_ALAC);
        return ok && mp4_parse_alac_cfg(src, alac, out);
    }
    if entry.box_type == MP4_BOX_AC3 { out.codec = Mp4AudioCodecKind.Ac3; return true; }
    if entry.box_type == MP4_BOX_EC3 { out.codec = Mp4AudioCodecKind.Eac3; return true; }
    return false;
}

fn mp4_find_trak_stbl(
    src:    const u8[:],
    trak:   const Mp4Box&,
    hdlr_a: u32,
    hdlr_b: u32,
) -> u32, Mp4Box, Mp4Box, Mp4Box, bool {
    var empty = Mp4Box { box_type: 0, offset: 0, payload_start: 0, end: 0 };
    let tkhd, ok_tk = mp4_find_box(src, trak.payload_start, trak.end, MP4_BOX_TKHD);
    let mdia, ok_md = mp4_find_box(src, trak.payload_start, trak.end, MP4_BOX_MDIA);
    guard ok_tk && ok_md else { return 0, empty, empty, empty, false; }
    let hdlr, ok_hd = mp4_find_box(src, mdia.payload_start, mdia.end, MP4_BOX_HDLR);
    guard ok_hd && hdlr.payload_start + 12 <= hdlr.end else { return 0, empty, empty, empty, false; }
    let ht = mp4_be_u32(src, hdlr.payload_start + 8);
    guard ht == hdlr_a || ht == hdlr_b else { return 0, empty, empty, empty, false; }
    let mdhd, ok_mh = mp4_find_box(src, mdia.payload_start, mdia.end, MP4_BOX_MDHD);
    let minf, ok_mi = mp4_find_box(src, mdia.payload_start, mdia.end, MP4_BOX_MINF);
    guard ok_mh && ok_mi else { return 0, empty, empty, empty, false; }
    let stbl, ok_sb = mp4_find_box(src, minf.payload_start, minf.end, MP4_BOX_STBL);
    let stsd, ok_sd = mp4_find_box(src, stbl.payload_start, stbl.end, MP4_BOX_STSD);
    guard ok_sb && ok_sd && stsd.payload_start + 8 <= stsd.end else { return 0, empty, empty, empty, false; }
    return mp4_parse_tkhd(src, tkhd), mdhd, stbl, stsd, true;
}

fn mp4_try_parse_audio_trak(
    src:      const u8[:],
    trak:     const Mp4Box&,
    out_info: Mp4AudioTrackInfo&,
    out_stbl: Mp4Box&,
) -> bool {
    let tid, mdhd, stbl, stsd, ok = mp4_find_trak_stbl(src, trak, MP4_HANDLER_SOUN, MP4_HANDLER_SOUN);
    guard ok else { return false; }
    let entry, st_e = mp4_read_box(src, stsd.payload_start + 8, stsd.end);
    guard st_e.ok() else { return false; }
    var info = Mp4AudioTrackInfo { .. };
    info.track_id = tid;
    let ts, dur = mp4_parse_mdhd(src, mdhd);
    info.timescale = ts;
    info.duration_us = dur;
    mp4_parse_mdhd_lang(src, mdhd, info.lang, info.lang_len);
    guard mp4_read_audio_sample_entry(src, entry, info) else { return false; }
    out_info = info;
    out_stbl = stbl;
    return true;
}

fn mp4_try_push_audio_track(src: const u8[:], trak: const Mp4Box&, out: Mp4AudioTrackInfo[>..]&) {
    var info = Mp4AudioTrackInfo { .. };
    var stbl = Mp4Box { box_type: 0, offset: 0, payload_start: 0, end: 0 };
    if mp4_try_parse_audio_trak(src, trak, info, stbl) { out.push(info); }
}

// Sequential packet cursor yielding coded audio frames from MP4 (`stbl`) or fMP4 (`moof`).
struct Mp4AudioCursor {
    info:             Mp4AudioTrackInfo = Mp4AudioTrackInfo { .. },
    found:            bool              = false,
    pos:              i64               = 0,
    is_fragmented:    bool              = false,
    manual_fragments: bool              = false,
    moof_scan_pos:    i64               = 0,
    moof_count:       i64               = 0,
    dropped_bytes:    i64               = 0,
    trex:             Mp4TrexDefaults   = mp4_empty_trex(),
    samples:          VideoPacket[>..]  = [],
}

fn mp4_audio_frag_meta(cur: const Mp4AudioCursor&) -> Mp4FragTrackMeta {
    return Mp4FragTrackMeta {
        track_id:  cur.info.track_id,
        timescale: cur.info.timescale,
        trex:      cur.trex,
    };
}

fn mp4_try_select_audio_trak(
    src:       const u8[:],
    ch:        const Mp4Box&,
    track_idx: i64,
    seen:      i64&,
    cur:       Mp4AudioCursor&,
) -> bool, bool {
    var info = Mp4AudioTrackInfo { .. };
    var stbl = Mp4Box { box_type: 0, offset: 0, payload_start: 0, end: 0 };
    guard ch.box_type == MP4_BOX_TRAK && mp4_try_parse_audio_trak(src, ch, info, stbl) else {
        return false, false;
    }
    if seen == track_idx {
        cur.info = info;
        cur.found = true;
        return true, mp4_populate_stbl(src, stbl, info.timescale, cur.samples);
    }
    seen += 1;
    return false, false;
}

fn mp4_select_audio_trak(
    src:       const u8[:],
    moov:      const Mp4Box&,
    track_idx: i64,
    cur:       Mp4AudioCursor&,
) -> bool {
    var pos = moov.payload_start;
    var seen: i64 = 0;
    while pos < moov.end {
        let ch, st = mp4_read_box(src, pos, moov.end);
        if !st.ok() { break; }
        let matched, ok = mp4_try_select_audio_trak(src, ch, track_idx, seen, cur);
        if matched { return ok; }
        if ch.end <= pos { break; }
        pos = ch.end;
    }
    return false;
}

fn mp4_scan_audio_fragments(cur: Mp4AudioCursor&, src: const u8[:]) -> DemuxStatus {
    var st_s = Mp4FragScanState {
        is_fragmented: cur.is_fragmented,
        moof_scan_pos: cur.moof_scan_pos,
        moof_count:    cur.moof_count,
        dropped_bytes: cur.dropped_bytes,
    };
    let st = mp4_scan_fragments_state(cur.found, mp4_audio_frag_meta(cur), st_s, cur.samples, src);
    cur.is_fragmented = st_s.is_fragmented;
    cur.moof_scan_pos = st_s.moof_scan_pos;
    cur.moof_count = st_s.moof_count;
    return st;
}

// Opens an MP4 / fMP4 audio initialization segment on audio track `track_idx` (0-based).
fn mp4_open_audio_init(src: const u8[:], track_idx: i64 = 0) -> Mp4AudioCursor, DemuxStatus {
    var cur = Mp4AudioCursor { .. };
    guard track_idx >= 0 else { return cur, DemuxStatus.InvalidHeader; }
    let moov, st_m = mp4_find_moov(src);
    guard st_m.ok() else { return cur, st_m; }
    guard mp4_select_audio_trak(src, moov, track_idx, cur) && cur.found else {
        cur.found = false;
        cur.samples.clear();
        return cur, DemuxStatus.InvalidHeader;
    }
    cur.trex = mp4_parse_trex(src, moov, cur.info.track_id);
    cur.is_fragmented = cur.samples.len == 0 || cur.trex.found;
    cur.moof_scan_pos = moov.end;
    if cur.is_fragmented {
        let fst = mp4_scan_audio_fragments(cur, src);
        if fst == DemuxStatus.Corrupted || fst == DemuxStatus.InvalidHeader { return cur, fst; }
    }
    return cur, DemuxStatus.Ok;
}

// Parses a standalone audio media segment (`styp`/`moof`/`mdat`) and appends samples to `cur`.
fn mp4_append_audio_fragment(cur: Mp4AudioCursor&, seg: const u8[:]) -> DemuxStatus {
    guard cur.found else { return DemuxStatus.InvalidHeader; }
    let saved_len = cur.samples.len;
    let saved_frag = cur.is_fragmented;
    let saved_moofs = cur.moof_count;
    let st = mp4_append_fragment_samples(
        mp4_audio_frag_meta(cur), cur.is_fragmented, cur.moof_count, cur.samples, seg, saved_len,
    );
    if !st.ok() {
        if saved_len == 0 { cur.samples.clear(); } else { cur.samples.resize(saved_len); }
        cur.is_fragmented = saved_frag;
        cur.moof_count = saved_moofs;
        return st;
    }
    cur.manual_fragments = true;
    return DemuxStatus.Ok;
}

// Yields the next coded audio packet from `cur`, or `DemuxStatus.End` / `NeedMoreInput`.
fn mp4_audio_next(cur: Mp4AudioCursor&, src: const u8[:]) -> VideoPacket, DemuxStatus {
    guard cur.found else { return mp4_empty_packet(), DemuxStatus.InvalidHeader; }
    if cur.pos >= cur.samples.len && cur.is_fragmented && !cur.manual_fragments {
        let st = mp4_scan_audio_fragments(cur, src);
        if !st.ok() && cur.pos >= cur.samples.len { return mp4_empty_packet(), st; }
    }
    return mp4_pop_sample(cur.pos, cur.is_fragmented, cur.moof_count, cur.samples[..], src);
}

// Returns the maximum leading byte count that can safely be dropped from an audio buffer.
fn mp4_audio_safe_drop_offset(cur: const Mp4AudioCursor&, src_len: i64) -> i64 {
    return mp4_safe_drop_offset_fields(
        cur.is_fragmented, cur.moof_scan_pos, cur.pos, cur.samples[..], src_len,
    );
}

// Drops consumed audio packet entries and shifts remaining offsets after dropping `drop` leading bytes.
fn mp4_audio_rebase(cur: Mp4AudioCursor&, drop: i64) {
    guard drop > 0 else { return; }
    cur.dropped_bytes += drop;
    if cur.moof_scan_pos >= 0 {
        cur.moof_scan_pos -= drop;
        if cur.moof_scan_pos < 0 { cur.moof_scan_pos = 0; }
    }
    let n = cur.samples.len;
    let start = if cur.pos > 0 { cur.pos } else { 0 };
    if start >= n {
        cur.samples.clear();
        cur.pos = 0;
        return;
    }
    mp4_shift_samples(cur.samples, start, n - start, drop);
    cur.pos = 0;
}

// Scans `moov` in `src` and appends decoded metadata for every supported audio track into `out`.
fn mp4_scan_audio_tracks(src: const u8[:], out: Mp4AudioTrackInfo[>..]&, max_tracks: i64 = 8) -> bool {
    out.clear();
    let moov, st_m = mp4_find_moov(src);
    guard st_m.ok() else { return false; }
    var pos = moov.payload_start;
    while pos < moov.end {
        if out.len >= max_tracks { break; }
        let ch, st = mp4_read_box(src, pos, moov.end);
        if !st.ok() { break; }
        if ch.box_type == MP4_BOX_TRAK { mp4_try_push_audio_track(src, ch, out); }
        if ch.end <= pos { break; }
        pos = ch.end;
    }
    return true;
}

// Extracts all audio sample spans (`VideoPacket` pts/dts/dur/off/len) for MP4 `track_id`.
fn mp4_extract_audio_packets(
    src:      const u8[:],
    track_id: u32,
    samples:  VideoPacket[>..]&,
    out_ts:   u32&,
) -> bool {
    samples.clear();
    out_ts = 0;
    let moov, st_m = mp4_find_moov(src);
    guard st_m.ok() else { return false; }
    var pos = moov.payload_start;
    while pos < moov.end {
        let ch, st = mp4_read_box(src, pos, moov.end);
        if !st.ok() { break; }
        if ch.box_type == MP4_BOX_TRAK {
            let tid, mdhd, stbl, _stsd, ok = mp4_find_trak_stbl(src, ch, MP4_HANDLER_SOUN, MP4_HANDLER_SOUN);
            if ok && tid == track_id {
                let ts, _dur = mp4_parse_mdhd(src, mdhd);
                out_ts = ts;
                return mp4_populate_stbl(src, stbl, ts, samples);
            }
        }
        if ch.end <= pos { break; }
        pos = ch.end;
    }
    return false;
}

fn mp4_sub_codec_kind(box_type: u32) -> Mp4SubCodecKind {
    if box_type == MP4_BOX_TX3G { return Mp4SubCodecKind.Tx3g; }
    if box_type == MP4_BOX_WVTT { return Mp4SubCodecKind.Wvtt; }
    return Mp4SubCodecKind.Unknown;
}

fn mp4_try_push_sub_track(src: const u8[:], trak: const Mp4Box&, out: Mp4SubTrackInfo[>..]&) {
    let tid, mdhd, _stbl, stsd, ok = mp4_find_trak_stbl(src, trak, MP4_HANDLER_SBTL, MP4_HANDLER_TEXT);
    guard ok else { return; }
    let entry, st_e = mp4_read_box(src, stsd.payload_start + 8, stsd.end);
    guard st_e.ok() else { return; }
    let kind = mp4_sub_codec_kind(entry.box_type);
    guard kind != Mp4SubCodecKind.Unknown else { return; }
    var info = Mp4SubTrackInfo { .. };
    info.track_id = tid;
    let ts, dur = mp4_parse_mdhd(src, mdhd);
    info.timescale = ts;
    info.duration_us = dur;
    info.codec = kind;
    mp4_parse_mdhd_lang(src, mdhd, info.lang, info.lang_len);
    out.push(info);
}

// Scans `moov` in `src` for embedded `tx3g` / `wvtt` subtitle tracks.
fn mp4_scan_sub_tracks(src: const u8[:], out: Mp4SubTrackInfo[>..]&, max_tracks: i64 = 8) -> bool {
    out.clear();
    let moov, st_m = mp4_find_moov(src);
    guard st_m.ok() else { return false; }
    var pos = moov.payload_start;
    while pos < moov.end {
        if out.len >= max_tracks { break; }
        let ch, st = mp4_read_box(src, pos, moov.end);
        if !st.ok() { break; }
        if ch.box_type == MP4_BOX_TRAK { mp4_try_push_sub_track(src, ch, out); }
        if ch.end <= pos { break; }
        pos = ch.end;
    }
    return true;
}

fn mp4_append_clean_sub(raw: const u8[:], out_text: u8[>..]&) {
    var in_tag = false;
    for i in raw.len {
        let c = raw[i];
        if c == '<' {
            in_tag = true;
        } else if c == '>' {
            in_tag = false;
        } else if !in_tag && c != '\r' && c != 0 {
            out_text.push(c);
        }
    }
}

fn mp4_decode_wvtt_sample(src: const u8[:], off: i64, slen: i64, out_text: u8[>..]&) {
    let lim = off + slen;
    guard off >= 0 && lim <= src.len else { return; }
    var pos = off;
    while pos < lim {
        let bx, st = mp4_read_box(src, pos, lim);
        if !st.ok() { break; }
        if bx.box_type == MP4_BOX_VTTC {
            let payl, ok_p = mp4_find_box(src, bx.payload_start, bx.end, MP4_BOX_PAYL);
            if ok_p && payl.payload_start < payl.end {
                mp4_append_clean_sub(slice_range(src, payl.payload_start, payl.end - payl.payload_start), out_text);
            }
        }
        if bx.end <= pos { break; }
        pos = bx.end;
    }
}

fn mp4_emit_sub_sample(
    src:      const u8[:],
    pkt:      const VideoPacket&,
    kind:     Mp4SubCodecKind,
    out_cues: WebmSubCue[>..]&,
    out_text: u8[>..]&,
) {
    let off = pkt.data_off;
    let end = off + pkt.data_len;
    guard off >= 0 && pkt.data_len >= 0 && end <= src.len else { return; }
    let text_off = out_text.len;
    if kind == Mp4SubCodecKind.Tx3g {
        guard pkt.data_len >= 2 else { return; }
        let tlen: i64 = mp4_be_u16(src, off);
        guard off + 2 + tlen <= end else { return; }
        mp4_append_clean_sub(slice_range(src, off + 2, tlen), out_text);
    } else if kind == Mp4SubCodecKind.Wvtt {
        mp4_decode_wvtt_sample(src, off, pkt.data_len, out_text);
    }
    let text_len = out_text.len - text_off;
    if text_len > 0 {
        let dur = if pkt.duration_us > 0 { pkt.duration_us } else { 2000000 };
        out_cues.push(WebmSubCue {
            start_us: pkt.pts_us,
            end_us:   pkt.pts_us + dur,
            text_off: text_off,
            text_len: text_len,
        });
    }
}

fn mp4_find_sub_track_by_id(src: const u8[:], track_id: u32) -> Mp4SubTrackInfo, bool {
    var empty = Mp4SubTrackInfo { .. };
    var tracks: Mp4SubTrackInfo[>..] = [];
    guard mp4_scan_sub_tracks(src, tracks) && tracks.len > 0 else { return empty, false; }
    if track_id == 0 { return tracks[0], true; }
    for i in tracks.len {
        if tracks[i].track_id == track_id { return tracks[i], true; }
    }
    return empty, false;
}

fn mp4_find_sub_trak_stbl(src: const u8[:], moov: const Mp4Box&, track_id: u32) -> Mp4Box, bool {
    var empty = Mp4Box { box_type: 0, offset: 0, payload_start: 0, end: 0 };
    var pos = moov.payload_start;
    while pos < moov.end {
        let ch, st = mp4_read_box(src, pos, moov.end);
        if !st.ok() { break; }
        if ch.box_type == MP4_BOX_TRAK {
            let tid, _mh, stbl, _sd, ok = mp4_find_trak_stbl(src, ch, MP4_HANDLER_SBTL, MP4_HANDLER_TEXT);
            if ok && tid == track_id { return stbl, true; }
        }
        if ch.end <= pos { break; }
        pos = ch.end;
    }
    return empty, false;
}

// Extracts embedded `tx3g` / `wvtt` subtitle cues for `track_id` (`0` = first subtitle track).
fn mp4_extract_sub_cues(
    src:      const u8[:],
    track_id: u32,
    out_cues: WebmSubCue[>..]&,
    out_text: u8[>..]&,
) -> bool {
    out_cues.clear();
    out_text.clear();
    let target, ok_tr = mp4_find_sub_track_by_id(src, track_id);
    guard ok_tr else { return false; }
    let moov, st_m = mp4_find_moov(src);
    guard st_m.ok() else { return false; }
    let stbl, ok_sb = mp4_find_sub_trak_stbl(src, moov, target.track_id);
    guard ok_sb else { return false; }
    var samples: VideoPacket[>..] = [];
    guard mp4_populate_stbl(src, stbl, target.timescale, samples) else { return false; }
    for i in samples.len {
        mp4_emit_sub_sample(src, samples[i], target.codec, out_cues, out_text);
    }
    return true;
}

fn mp4_read_chpl_entry(
    src:          const u8[:],
    cur:          i64&,
    end:          i64,
    out_chapters: MediaChapter[>..]&,
) -> bool {
    guard cur + 9 <= end else { return false; }
    let start_100ns = mp4_be_u64(src, cur);
    let tlen: i64 = src[cur + 8];
    cur += 9;
    guard cur + tlen <= end else { return false; }
    var ch = MediaChapter { start_us: (start_100ns / 10) as! i64, .. };
    media_set_chapter_title(ch, slice_range(src, cur, tlen));
    out_chapters.push(ch);
    cur += tlen;
    return true;
}

// Extracts Nero `moov/udta/chpl` chapter markers from `src` into `out_chapters`.
fn mp4_extract_chapters(
    src:          const u8[:],
    out_chapters: MediaChapter[>..]&,
    max_chapters: i64 = MEDIA_MAX_CHAPTERS,
) -> bool {
    out_chapters.clear();
    guard max_chapters > 0 else { return false; }
    let moov, st_m = mp4_find_moov(src);
    guard st_m.ok() else { return false; }
    let udta, ok_u = mp4_find_box(src, moov.payload_start, moov.end, MP4_BOX_UDTA);
    guard ok_u else { return true; }
    let chpl, ok_c = mp4_find_box(src, udta.payload_start, udta.end, MP4_BOX_CHPL);
    guard ok_c else { return true; }
    let p = chpl.payload_start;
    let end = chpl.end;
    guard p >= 0 && end <= src.len && p + 5 <= end else { return false; }
    let cnt_off = if src[p] != 0 { p + 8 } else { p + 4 };
    guard cnt_off < end else { return true; }
    let cnt: i64 = src[cnt_off];
    var cur = cnt_off + 1;
    let lim = if cnt < max_chapters { cnt } else { max_chapters };
    for _ in lim {
        if !mp4_read_chpl_entry(src, cur, end, out_chapters) { break; }
    }
    media_sort_chapters(out_chapters);
    return true;
}
