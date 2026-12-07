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

// Sequential packet cursor yielding coded video frames from MP4 (`stbl`) or fMP4 (`moof`).
root struct Mp4VideoCursor {
    info:          Mp4VideoTrack,
    samples:       VideoPacket[>..],
    pos:           i64,
    is_fragmented: bool,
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

// Returns the decoder configuration record (`avcC`, `vpcC`, `av1C`) slice inside `src`.
fn mp4_extra_slice(tr: const Mp4VideoTrack&, src: const u8[:]) -> const u8[:] {
    guard tr.extra_off >= 0 && tr.extra_len >= 0 && tr.extra_off + tr.extra_len <= src.len else {
        return src[0..0];
    }
    return src[tr.extra_off..tr.extra_off + tr.extra_len];
}

fn mp4_parse_tkhd(src: const u8[:], b: const Mp4Box&) -> u32 {
    let p = b.payload_start;
    guard p + 4 <= b.end else { return 0; }
    let ver = src[p];
    let tid_off = if ver == 1 { p + 20 } else { p + 12 };
    guard tid_off + 4 <= b.end else { return 0; }
    return mp4_be_u32(src, tid_off);
}

fn mp4_parse_mdhd(src: const u8[:], b: const Mp4Box&) -> u32, i64 {
    let p = b.payload_start;
    guard p + 4 <= b.end else { return 0, 0; }
    let ver = src[p];
    if ver == 1 {
        guard p + 28 <= b.end else { return 0, 0; }
        let ts = mp4_be_u32(src, p + 20);
        let dur = mp4_be_u64(src, p + 24);
        return ts, ticks_to_us(dur, 1, ts);
    }
    guard p + 20 <= b.end else { return 0, 0; }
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
    if codec == VideoCodec.H264 && tr.extra_len >= 5 && tr.extra_off + 5 <= src.len {
        let len_m1: i32 = src[tr.extra_off + 4] & 3;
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
        guard sz >= 0 && off + sz <= src.len else { return false; }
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
    var dts: u64 = 0;
    for r in cnt {
        let p = stts.payload_start + 8 + r * 8;
        let run_cnt:   i64 = mp4_be_u32(src, p);
        let run_delta: u64 = mp4_be_u32(src, p + 4);
        let dur_us = ticks_to_us(run_delta, 1, timescale);
        for _ in run_cnt {
            if idx >= samples.len { return; }
            let us = ticks_to_us(dts, 1, timescale);
            samples[idx].dts_us = us;
            samples[idx].pts_us = us;
            samples[idx].duration_us = dur_us;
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
    guard found && ctts.payload_start + 8 <= ctts.end else { return; }
    let ver = src[ctts.payload_start];
    let cnt: i64 = mp4_be_u32(src, ctts.payload_start + 4);
    guard ctts.payload_start + 8 + cnt * 8 <= ctts.end else { return; }
    var idx: i64 = 0;
    for r in cnt {
        let p = ctts.payload_start + 8 + r * 8;
        let run_cnt: i64 = mp4_be_u32(src, p);
        let cto: i64 = if ver == 1 {
            mp4_be_i32(src, p + 4)
        } else {
            mp4_be_u32(src, p + 4)
        };
        let off_us = mp4_signed_ticks_to_us(cto, timescale);
        for _ in run_cnt {
            if idx >= samples.len { return; }
            samples[idx].pts_us = samples[idx].dts_us + off_us;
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
    for i in samples.len { samples[i].keyframe = false; }
    for k in cnt {
        let one_based: i64 = mp4_be_u32(src, stss.payload_start + 8 + k * 4);
        if one_based >= 1 && one_based - 1 < samples.len {
            samples[one_based - 1].keyframe = true;
        }
    }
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
    cur.info = tr;
    return mp4_populate_stbl(src, stbl, tr.timescale, cur.samples);
}

fn mp4_parse_tfhd(
    src:      const u8[:],
    tfhd:     const Mp4Box&,
    moof_off: i64,
    trex:     const Mp4TrexDefaults&,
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
        base_off = if b64 <= 0x7FFF_FFFF_FFFF_FFFF { b64 as! i64 } else { 0 };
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
    if !found || tfdt.payload_start + 8 > tfdt.end { return 0; }
    let ver = src[tfdt.payload_start];
    if ver == 1 && tfdt.payload_start + 12 <= tfdt.end {
        return mp4_be_u64(src, tfdt.payload_start + 4);
    }
    return mp4_be_u32(src, tfdt.payload_start + 4);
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
    guard data_off + sz_i <= src.len else { return false; }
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
    guard p + 8 <= trun.end else { return false; }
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

fn mp4_append_traf(cur: Mp4VideoCursor&, src: const u8[:], traf: const Mp4Box&, moof_off: i64) -> bool {
    let tfhd, ok_th = mp4_find_box(src, traf.payload_start, traf.end, MP4_BOX_TFHD);
    if !ok_th { return true; }
    let tid, base_off, def_dur, def_sz, def_fl, th_ok = mp4_parse_tfhd(
        src, tfhd, moof_off, cur.info.trex,
    );
    if !th_ok || tid != cur.info.track_id { return true; }
    cur.is_fragmented = true;
    var dts = mp4_parse_tfdt(src, traf);
    var data_pos = base_off;
    var tp = traf.payload_start;
    while tp < traf.end {
        let trun, st_tr = mp4_read_box(src, tp, traf.end);
        if !st_tr.ok() { break; }
        if trun.box_type == MP4_BOX_TRUN {
            if !mp4_parse_trun(
                src, trun, base_off, data_pos, dts, cur.info.timescale, def_dur, def_sz, def_fl,
                cur.samples,
            ) {
                return false;
            }
        }
        if trun.end <= tp { break; }
        tp = trun.end;
    }
    return true;
}

// Appends all video fragment samples from a `moof` box into `cur.samples`.
fn mp4_append_moof_box(cur: Mp4VideoCursor&, src: const u8[:], moof: const Mp4Box&) -> bool {
    var pos = moof.payload_start;
    while pos < moof.end {
        let traf, st = mp4_read_box(src, pos, moof.end);
        if !st.ok() { break; }
        if traf.box_type == MP4_BOX_TRAF {
            if !mp4_append_traf(cur, src, traf, moof.offset) { return false; }
        }
        if traf.end <= pos { break; }
        pos = traf.end;
    }
    return true;
}

// Parses a standalone media segment (`styp`/`moof`/`mdat`) and appends samples to `cur`.
fn mp4_append_fragment(cur: Mp4VideoCursor&, seg: const u8[:]) -> DemuxStatus {
    guard cur.info.found else { return DemuxStatus.InvalidHeader; }
    var pos: i64 = 0;
    while pos < seg.len {
        let b, st = mp4_read_box(seg, pos, seg.len);
        if st == DemuxStatus.End { break; }
        if !st.ok() { return st; }
        if b.box_type == MP4_BOX_MOOF {
            if !mp4_append_moof_box(cur, seg, b) { return DemuxStatus.Corrupted; }
        }
        if b.end <= pos { break; }
        pos = b.end;
    }
    return DemuxStatus.Ok;
}

// Opens an MP4 / fMP4 byte buffer on its primary video track, skipping non-video tracks.
fn mp4_open_video(cur: Mp4VideoCursor&, src: const u8[:]) -> DemuxStatus {
    cur.info = mp4_empty_track();
    cur.samples.clear();
    cur.pos = 0;
    cur.is_fragmented = false;

    let moov, found_moov = mp4_find_box(src, 0, src.len, MP4_BOX_MOOV);
    if !found_moov { return DemuxStatus.InvalidHeader; }

    var pos = moov.payload_start;
    while pos < moov.end {
        let ch, st = mp4_read_box(src, pos, moov.end);
        if !st.ok() { break; }
        if ch.box_type == MP4_BOX_TRAK && mp4_try_parse_video_trak(src, ch, cur) { break; }
        if ch.end <= pos { break; }
        pos = ch.end;
    }
    if !cur.info.found { return DemuxStatus.InvalidHeader; }
    cur.info.trex = mp4_parse_trex(src, moov, cur.info.track_id);
    if cur.samples.len == 0 || cur.info.trex.found { return mp4_append_fragment(cur, src); }
    return DemuxStatus.Ok;
}

// Yields the next coded video packet from `cur`, or `DemuxStatus.End` at end of stream.
fn next(cur: Mp4VideoCursor&, _src: const u8[:]) -> VideoPacket, DemuxStatus {
    if cur.pos >= cur.samples.len {
        return VideoPacket {
            data_off:    0,
            data_len:    0,
            pts_us:      0,
            dts_us:      0,
            duration_us: 0,
            keyframe:    false,
        }, DemuxStatus.End;
    }
    let pkt = cur.samples[cur.pos];
    cur.pos += 1;
    return pkt, DemuxStatus.Ok;
}
