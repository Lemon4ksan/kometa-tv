// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: media webm tests ok

import std;
import kometa_tv from "..";

fn ebml_write_elem(out: u8[>..]&, id: u32, payload: const u8[:]) {
    if id <= 0xFF {
        out.push(id as! u8);
    } else if id <= 0xFFFF {
        out.push(((id >> 8) & 0xFF) as! u8);
        out.push((id & 0xFF) as! u8);
    } else if id <= 0xFF_FFFF {
        out.push(((id >> 16) & 0xFF) as! u8);
        out.push(((id >> 8) & 0xFF) as! u8);
        out.push((id & 0xFF) as! u8);
    } else {
        out.push(((id >> 24) & 0xFF) as! u8);
        out.push(((id >> 16) & 0xFF) as! u8);
        out.push(((id >> 8) & 0xFF) as! u8);
        out.push((id & 0xFF) as! u8);
    }
    let sz: u32 = payload.len as! u32;
    assert(sz < 16383);
    if sz < 127 {
        out.push((0x80 | sz) as! u8);
    } else {
        out.push((0x40 | ((sz >> 8) & 0x3F)) as! u8);
        out.push((sz & 0xFF) as! u8);
    }
    out.append(payload);
}

fn ebml_write_u16_be(out: u8[>..]&, id: u32, val: u16) {
    const BE: u8[2] = [((val >> 8) & 0xFF) as! u8, (val & 0xFF) as! u8];
    ebml_write_elem(out, id, BE[..]);
}

fn ebml_write_u8(out: u8[>..]&, id: u32, val: u8) {
    const V: u8[1] = [val];
    ebml_write_elem(out, id, V[..]);
}

fn build_block_payload(
    out:     u8[>..]&,
    track:   u8,
    rel_tc:  i16,
    flags:   u8,
    payload: const u8[:],
) {
    out.clear();
    out.push(0x80 | track);
    let r = rel_tc as! u16;
    out.push(((r >> 8) & 0xFF) as! u8);
    out.push((r & 0xFF) as! u8);
    out.push(flags);
    out.append(payload);
}

fn build_synthetic_webm_with_audio_and_video(out: u8[>..]&) {
    out.clear();

    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "webm");
    ebml_write_elem(out, 0x1A45DFA3, ebml_body[..]);

    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40]; // 1_000_000 ns
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);

    // Track 1: Video V_VP8 640x360
    var vid_box: u8[>..] = [];
    ebml_write_u16_be(vid_box, 0xB0, 640);
    ebml_write_u16_be(vid_box, 0xBA, 360);
    var t1_body: u8[>..] = [];
    ebml_write_u8(t1_body, 0xD7, 1);
    ebml_write_u8(t1_body, 0x83, 1);
    ebml_write_elem(t1_body, 0x86, "V_VP8");
    ebml_write_elem(t1_body, 0xE0, vid_box[..]);

    // Track 2: Audio (must be skipped cleanly by video demuxer)
    var t2_body: u8[>..] = [];
    ebml_write_u8(t2_body, 0xD7, 2);
    ebml_write_u8(t2_body, 0x83, 2);
    ebml_write_elem(t2_body, 0x86, "A_OPUS");

    var tracks_body: u8[>..] = [];
    ebml_write_elem(tracks_body, 0xAE, t1_body[..]);
    ebml_write_elem(tracks_body, 0xAE, t2_body[..]);

    // Cluster 1 at t = 100ms: audio packet + VP8 SimpleBlock keyframe (+0ms) + VP8 BlockGroup inter (+33ms)
    var c1: u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 100);
    var blk: u8[>..] = [];
    const AUD_DATA: u8[3] = [0xFC, 0x01, 0x02];
    build_block_payload(blk, 2, 0, 0x80, AUD_DATA[..]);
    ebml_write_elem(c1, 0xA3, blk[..]);

    const VP8_KF: u8[4] = [0x10, 0x9D, 0x01, 0x2A];
    build_block_payload(blk, 1, 0, 0x80, VP8_KF[..]);
    ebml_write_elem(c1, 0xA3, blk[..]);

    const VP8_IF: u8[3] = [0x11, 0xAB, 0xCD];
    build_block_payload(blk, 1, 33, 0x00, VP8_IF[..]);
    var grp: u8[>..] = [];
    ebml_write_elem(grp, 0xA1, blk[..]);
    ebml_write_u8(grp, 0x9B, 33); // BlockDuration = 33 ms
    ebml_write_u8(grp, 0xFB, 0); // ReferenceBlock present -> interframe
    ebml_write_elem(c1, 0xA0, grp[..]);

    var seg: u8[>..] = [];
    ebml_write_elem(seg, 0x1549A966, info_body[..]);
    ebml_write_elem(seg, 0x1654AE6B, tracks_body[..]);
    ebml_write_elem(seg, 0x1F43B675, c1[..]);
    ebml_write_elem(out, 0x18538067, seg[..]);
}

fn test_webm_video_mux_and_demux() {
    var webm: u8[>..] = [];
    build_synthetic_webm_with_audio_and_video(webm);

    assert(kometa_tv::webm_probe(webm[..]));
    var cur, st = kometa_tv::webm_open_video(webm[..]);
    assert(st.ok());
    assert(cur.info.doc_type == kometa_tv::WebmDocType.Webm);
    assert(cur.info.video.found);
    assert(cur.info.video.track_number == 1);
    assert(cur.info.video.codec == kometa_tv::VideoCodec.Vp8);
    assert(cur.info.video.width == 640 && cur.info.video.height == 360);

    // First yielded packet must skip audio track 2 and return VP8 keyframe at 100ms
    let p0, s0 = cur.next(webm[..]);
    assert(s0.ok() && p0.keyframe && p0.pts_us == 100000);
    assert(p0.slice(webm[..]).len == 4 && p0.slice(webm[..])[0] == 0x10);

    // Second yielded packet is BlockGroup interframe at 133ms with 33ms duration
    let p1, s1 = cur.next(webm[..]);
    assert(s1.ok() && !p1.keyframe && p1.pts_us == 133000 && p1.duration_us == 33000);
    assert(p1.slice(webm[..]).len == 3 && p1.slice(webm[..])[0] == 0x11);

    let _, s2 = cur.next(webm[..]);
    assert(s2 == kometa_tv::DemuxStatus.End);
}

fn test_mkv_avc_codec_private_and_trunc() {
    var mkv:       u8[>..] = [];
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "matroska");
    ebml_write_elem(mkv, 0x1A45DFA3, ebml_body[..]);

    var vid_box: u8[>..] = [];
    ebml_write_u16_be(vid_box, 0xB0, 1920);
    ebml_write_u16_be(vid_box, 0xBA, 1080);
    const AVCC_DEMO: u8[5] = [0x01, 0x42, 0xC0, 0x1E, 0xFF];
    var t1: u8[>..] = [];
    ebml_write_u8(t1, 0xD7, 1);
    ebml_write_u8(t1, 0x83, 1);
    ebml_write_elem(t1, 0x86, "V_MPEG4/ISO/AVC");
    ebml_write_elem(t1, 0x63A2, AVCC_DEMO[..]);
    ebml_write_elem(t1, 0xE0, vid_box[..]);

    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);
    var seg: u8[>..] = [];
    ebml_write_elem(seg, 0x1654AE6B, tracks[..]);
    ebml_write_elem(mkv, 0x18538067, seg[..]);

    let info, st = kometa_tv::webm_parse_header(mkv[..]);
    assert(st.ok());
    assert(info.doc_type == kometa_tv::WebmDocType.Matroska);
    assert(info.video.codec == kometa_tv::VideoCodec.H264);
    assert(info.video.width == 1920 && info.video.height == 1080);
    assert(kometa_tv::codec_private_slice(info, mkv[..]) == AVCC_DEMO[..]);

    let _, st_trunc = kometa_tv::webm_parse_header(mkv[0..10]);
    assert(st_trunc == kometa_tv::DemuxStatus.NeedMoreInput);
}

fn compact_buf(buf: u8[>..]&, drop: i64) {
    guard drop > 0 else { return; }
    var rest: u8[>..] = [];
    if drop < buf.len { rest.append(buf[drop..buf.len]); }
    buf.clear();
    buf.append(rest[..]);
}

fn ebml_write_unknown_elem_hdr(out: u8[>..]&, id: u32) {
    if id <= 0xFF {
        out.push(id as! u8);
    } else {
        out.push(((id >> 24) & 0xFF) as! u8);
        out.push(((id >> 16) & 0xFF) as! u8);
        out.push(((id >> 8) & 0xFF) as! u8);
        out.push((id & 0xFF) as! u8);
    }
    out.push(0xFF);
}

fn test_webm_streaming_header_and_partial_cluster() {
    var full: u8[>..] = [];
    build_synthetic_webm_with_audio_and_video(full);

    let ref_cur, ref_st = kometa_tv::webm_open_video(full[..]);
    assert(ref_st.ok());
    let c_off = ref_cur.info.first_cluster_offset;
    assert(c_off > 0);

    // Before Tracks arrives (after EBML + Info): NeedMoreInput
    let _, st_pre_tracks = kometa_tv::webm_open_video(full[0..c_off - 30]);
    assert(st_pre_tracks == kometa_tv::DemuxStatus.NeedMoreInput);

    // EBML + Info + Tracks arrived, before first Cluster: open succeeds, next() returns NeedMoreInput
    var cur, st_hdr = kometa_tv::webm_open_video(full[0..c_off]);
    assert(st_hdr.ok() && cur.info.video.found);
    let _, st_wait_c = cur.next(full[0..c_off]);
    assert(st_wait_c == kometa_tv::DemuxStatus.NeedMoreInput);

    // Partial Cluster header (2 bytes of ID_CLUSTER) also returns NeedMoreInput
    var cur2, st_hdr2 = kometa_tv::webm_open_video(full[0..c_off + 2]);
    assert(st_hdr2.ok());
    let _, st_wait_c2 = cur2.next(full[0..c_off + 2]);
    assert(st_wait_c2 == kometa_tv::DemuxStatus.NeedMoreInput);

    // Truncated inside VP8_KF SimpleBlock -> NeedMoreInput, keeping in_cluster
    let mid_kf_cut = full.len - 18;
    let _, s_kf_wait = cur.next(full[0..mid_kf_cut]);
    assert(s_kf_wait == kometa_tv::DemuxStatus.NeedMoreInput && cur.in_cluster);

    // Partial Cluster containing TC + audio + VP8_KF, ending right before BlockGroup (17 bytes)
    let grp_cut = full.len - 17;
    let p0, s0 = cur.next(full[0..grp_cut]);
    assert(s0.ok() && p0.keyframe && p0.pts_us == 100000);
    let _, s_mid = cur.next(full[0..grp_cut]);
    assert(s_mid == kometa_tv::DemuxStatus.NeedMoreInput);
    assert(cur.in_cluster);

    // Truncated inside BlockGroup -> NeedMoreInput
    let _, s_grp_wait = cur.next(full[0..full.len - 10]);
    assert(s_grp_wait == kometa_tv::DemuxStatus.NeedMoreInput && cur.in_cluster);

    // Remaining Cluster bytes arrive
    let p1, s1 = cur.next(full[..]);
    assert(s1.ok() && !p1.keyframe && p1.pts_us == 133000);
    let _, s2 = cur.next(full[..]);
    assert(s2 == kometa_tv::DemuxStatus.End);
}

fn test_webm_unknown_cluster_av1_and_rebase() {
    var stream:    u8[>..] = [];
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "webm");
    ebml_write_elem(stream, 0x1A45DFA3, ebml_body[..]);

    // Unknown-size Segment
    ebml_write_unknown_elem_hdr(stream, 0x18538067);

    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);
    ebml_write_elem(stream, 0x1549A966, info_body[..]);

    const AV1_PRIV: u8[6] = [0x81, 0x00, 0x0C, 0x00, 0x0A, 0x00];
    var vid_box: u8[>..] = [];
    ebml_write_u16_be(vid_box, 0xB0, 128);
    ebml_write_u16_be(vid_box, 0xBA, 96);
    var t1: u8[>..] = [];
    ebml_write_u8(t1, 0xD7, 1);
    ebml_write_u8(t1, 0x83, 1);
    ebml_write_elem(t1, 0x86, "V_AV1");
    ebml_write_elem(t1, 0x63A2, AV1_PRIV[..]);
    ebml_write_elem(t1, 0xE0, vid_box[..]);
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);
    ebml_write_elem(stream, 0x1654AE6B, tracks[..]);

    // Phase 1: EBML + unknown Segment + Info + Tracks (no Cluster yet)
    var cur, st_o = kometa_tv::webm_open_video(stream[..]);
    assert(st_o.ok() && cur.info.video.codec == kometa_tv::VideoCodec.Av1);
    assert(kometa_tv::codec_private_slice(cur.info, stream[..]) == AV1_PRIV[..]);
    let _, st_need0 = cur.next(stream[..]);
    assert(st_need0 == kometa_tv::DemuxStatus.NeedMoreInput);

    // Phase 2: Unknown-size Cluster 1 with SimpleBlock
    const AV1_BLK0: u8[3] = [0x12, 0x00, 0x32];
    ebml_write_unknown_elem_hdr(stream, 0x1F43B675);
    ebml_write_u8(stream, 0xE7, 10);
    var blk: u8[>..] = [];
    build_block_payload(blk, 1, 0, 0x80, AV1_BLK0[..]);
    ebml_write_elem(stream, 0xA3, blk[..]);

    let p0, s0 = cur.next(stream[..]);
    assert(s0.ok() && p0.keyframe && p0.pts_us == 10000);
    assert(p0.slice(stream[..]) == AV1_BLK0[..]);
    let _, st_need1 = cur.next(stream[..]);
    assert(st_need1 == kometa_tv::DemuxStatus.NeedMoreInput && cur.in_cluster && cur.cluster_unknown);

    // Compact consumed prefix and rebase cursor mid-unknown-cluster
    let drop = cur.safe_drop_offset();
    assert(drop > 0);
    compact_buf(stream, drop);
    cur.rebase(drop);
    assert(kometa_tv::codec_private_slice(cur.info, stream[..]).len == 0);

    // Phase 3: Sized Cluster 2 closes unknown-size Cluster 1
    const AV1_BLK1: u8[3] = [0x12, 0x00, 0x33];
    var c2: u8[>..] = [];
    ebml_write_u8(c2, 0xE7, 50);
    build_block_payload(blk, 1, 0, 0x00, AV1_BLK1[..]);
    ebml_write_elem(c2, 0xA3, blk[..]);
    ebml_write_elem(stream, 0x1F43B675, c2[..]);

    let p1, s1 = cur.next(stream[..]);
    assert(s1.ok() && !p1.keyframe && p1.pts_us == 50000);
    assert(p1.slice(stream[..]) == AV1_BLK1[..]);
    let _, s_end = cur.next(stream[..]);
    assert(s_end == kometa_tv::DemuxStatus.End);
}

fn test_webm_small_chunk_streaming_and_rebase() {
    var full: u8[>..] = [];
    build_synthetic_webm_with_audio_and_video(full);

    var buf: u8[>..] = [];
    var cur = kometa_tv::WebmVideoCursor { .. };
    var opened = false;
    var got_cnt:  i64    = 0;
    var pts_list: i64[2] = [0, 0];
    var pos:      i64    = 0;
    while pos < full.len {
        let end_p = if pos + 11 < full.len { pos + 11 } else { full.len };
        buf.append(full[pos..end_p]);
        pos = end_p;
        if !opened {
            let c, st = kometa_tv::webm_open_video(buf[..]);
            if st == kometa_tv::DemuxStatus.NeedMoreInput { continue; }
            assert(st.ok());
            cur = c;
            opened = true;
        }
        loop {
            let pkt, st = cur.next(buf[..]);
            if st == kometa_tv::DemuxStatus.NeedMoreInput || st == kometa_tv::DemuxStatus.End { break; }
            assert(st.ok() && got_cnt < 2);
            pts_list[got_cnt] = pkt.pts_us;
            got_cnt += 1;
            let drop = cur.safe_drop_offset();
            compact_buf(buf, drop);
            cur.rebase(drop);
        }
    }
    assert(opened && got_cnt == 2);
    assert(pts_list[0] == 100000 && pts_list[1] == 133000);
    let _, st_eof = cur.next(buf[..]);
    assert(st_eof == kometa_tv::DemuxStatus.End);
}

fn ebml_write_u32_be(out: u8[>..]&, id: u32, val: u32) {
    const BE: u8[4] = [
        ((val >> 24) & 0xFF) as! u8,
        ((val >> 16) & 0xFF) as! u8,
        ((val >> 8) & 0xFF) as! u8,
        (val & 0xFF) as! u8,
    ];
    ebml_write_elem(out, id, BE[..]);
}

fn build_mkv_doc(tracks_body: const u8[:], tail_body: const u8[:], out: u8[>..]&) {
    out.clear();
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "matroska");
    ebml_write_elem(out, 0x1A45DFA3, ebml_body[..]);

    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);

    var seg: u8[>..] = [];
    ebml_write_elem(seg, 0x1549A966, info_body[..]);
    ebml_write_elem(seg, 0x1654AE6B, tracks_body);
    if tail_body.len > 0 { seg.append(tail_body); }
    ebml_write_elem(out, 0x18538067, seg[..]);
}

fn build_vp8_track(out: u8[>..]&, track_num: u8, def_dur_ns: u32) {
    out.clear();
    var vid: u8[>..] = [];
    ebml_write_u16_be(vid, 0xB0, 640);
    ebml_write_u16_be(vid, 0xBA, 360);
    ebml_write_u8(out, 0xD7, track_num);
    ebml_write_u8(out, 0x83, 1);
    if def_dur_ns > 0 { ebml_write_u32_be(out, 0x23E383, def_dur_ns); }
    ebml_write_elem(out, 0x86, "V_VP8");
    ebml_write_elem(out, 0xE0, vid[..]);
}

fn test_mkv_laced_audio_skip() {
    var t1: u8[>..] = [];
    build_vp8_track(t1, 1, 0);
    var t2: u8[>..] = [];
    ebml_write_u8(t2, 0xD7, 2);
    ebml_write_u8(t2, 0x83, 2);
    ebml_write_elem(t2, 0x86, "A_AAC");
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);
    ebml_write_elem(tracks, 0xAE, t2[..]);

    var c1: u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 50);
    var blk: u8[>..] = [];
    const AUD_XIPH:  u8[6] = [0x01, 0x02, 0xAA, 0xBB, 0xCC, 0xDD];
    const AUD_FIXED: u8[5] = [0x01, 0x11, 0x22, 0x33, 0x44];
    const AUD_EBML:  u8[6] = [0x01, 0x82, 0x55, 0x66, 0x77, 0x88];
    const VID_KF:    u8[4] = [0x10, 0x9D, 0x01, 0x2A];
    build_block_payload(blk, 2, 0, 0x82, AUD_XIPH[..]);
    ebml_write_elem(c1, 0xA3, blk[..]);
    build_block_payload(blk, 2, 10, 0x84, AUD_FIXED[..]);
    ebml_write_elem(c1, 0xA3, blk[..]);
    build_block_payload(blk, 2, 20, 0x86, AUD_EBML[..]);
    ebml_write_elem(c1, 0xA3, blk[..]);
    build_block_payload(blk, 1, 0, 0x80, VID_KF[..]);
    ebml_write_elem(c1, 0xA3, blk[..]);

    var tail: u8[>..] = [];
    ebml_write_elem(tail, 0x1F43B675, c1[..]);
    var mkv: u8[>..] = [];
    build_mkv_doc(tracks[..], tail[..], mkv);

    var cur, st = kometa_tv::webm_open_video(mkv[..]);
    assert(st.ok());
    assert(cur.info.doc_type == kometa_tv::WebmDocType.Matroska);
    assert(cur.info.video.track_number == 1);
    let p0, s0 = cur.next(mkv[..]);
    assert(s0.ok() && p0.keyframe && p0.pts_us == 50000);
    assert(p0.slice(mkv[..]) == VID_KF[..]);
    let _, s1 = cur.next(mkv[..]);
    assert(s1 == kometa_tv::DemuxStatus.End);
}

fn test_mkv_track_selection_mjpeg_and_disabled() {
    var t1: u8[>..] = [];
    build_vp8_track(t1, 1, 0);
    ebml_write_u8(t1, 0xB9, 0); // FlagEnabled = 0

    var v2: u8[>..] = [];
    ebml_write_u16_be(v2, 0xB0, 320);
    ebml_write_u16_be(v2, 0xBA, 240);
    var t2: u8[>..] = [];
    ebml_write_u8(t2, 0xD7, 2);
    ebml_write_u8(t2, 0x83, 1);
    ebml_write_elem(t2, 0x86, "V_MJPEG");
    ebml_write_elem(t2, 0xE0, v2[..]);

    var v3: u8[>..] = [];
    ebml_write_u16_be(v3, 0xB0, 1280);
    ebml_write_u16_be(v3, 0xBA, 720);
    var t3: u8[>..] = [];
    ebml_write_u8(t3, 0xD7, 3);
    ebml_write_u8(t3, 0x83, 1);
    ebml_write_u8(t3, 0x88, 0); // FlagDefault = 0
    ebml_write_elem(t3, 0x86, "V_MPEG4/ISO/AVC");
    ebml_write_elem(t3, 0xE0, v3[..]);

    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);
    ebml_write_elem(tracks, 0xAE, t2[..]);
    ebml_write_elem(tracks, 0xAE, t3[..]);

    var mkv: u8[>..] = [];
    build_mkv_doc(tracks[..], tracks[0..0], mkv);

    let info, st = kometa_tv::webm_parse_header(mkv[..]);
    assert(st.ok());
    assert(info.video.found && info.video.track_number == 3);
    assert(info.video.codec == kometa_tv::VideoCodec.H264);
    assert(info.video.width == 1280 && info.video.height == 720);
    assert(!kometa_tv::webm_needs_unpack(info));
}

fn test_mkv_content_encodings_unpack() {
    // algo = 3 header stripping
    var comp3: u8[>..] = [];
    ebml_write_u8(comp3, 0x4254, 3);
    const STRIP_PFX: u8[4] = [0x00, 0x00, 0x00, 0x01];
    ebml_write_elem(comp3, 0x4255, STRIP_PFX[..]);
    var enc3: u8[>..] = [];
    ebml_write_u8(enc3, 0x5033, 0);
    ebml_write_elem(enc3, 0x5034, comp3[..]);
    var encs3: u8[>..] = [];
    ebml_write_elem(encs3, 0x6240, enc3[..]);

    var t3: u8[>..] = [];
    ebml_write_u8(t3, 0xD7, 1);
    ebml_write_u8(t3, 0x83, 1);
    ebml_write_elem(t3, 0x86, "V_MPEG4/ISO/AVC");
    ebml_write_elem(t3, 0x6D80, encs3[..]);
    var tracks3: u8[>..] = [];
    ebml_write_elem(tracks3, 0xAE, t3[..]);

    var c3: u8[>..] = [];
    ebml_write_u8(c3, 0xE7, 0);
    var blk: u8[>..] = [];
    const STRIPPED_NAL: u8[3] = [0x65, 0x88, 0x84];
    build_block_payload(blk, 1, 0, 0x80, STRIPPED_NAL[..]);
    ebml_write_elem(c3, 0xA3, blk[..]);
    var tail3: u8[>..] = [];
    ebml_write_elem(tail3, 0x1F43B675, c3[..]);
    var mkv3: u8[>..] = [];
    build_mkv_doc(tracks3[..], tail3[..], mkv3);

    var cur3, st3 = kometa_tv::webm_open_video(mkv3[..]);
    assert(st3.ok() && kometa_tv::webm_needs_unpack(cur3.info));
    assert(cur3.info.video.comp_algo == 3 && cur3.info.video.strip_len == 4);
    let pkt3, ps3 = cur3.next(mkv3[..]);
    assert(ps3.ok());
    var unpacked: u8[>..] = [];
    assert(!kometa_tv::webm_unpack_packet(cur3.info, pkt3.slice(mkv3[..]), unpacked, 6));
    assert(kometa_tv::webm_unpack_packet(cur3.info, pkt3.slice(mkv3[..]), unpacked, 64));
    const EXP3: u8[7] = [0x00, 0x00, 0x00, 0x01, 0x65, 0x88, 0x84];
    assert(unpacked[..] == EXP3[..]);

    // algo = 0 zlib stored block
    var comp0: u8[>..] = [];
    ebml_write_u8(comp0, 0x4254, 0);
    var enc0: u8[>..] = [];
    ebml_write_elem(enc0, 0x5034, comp0[..]);
    var encs0: u8[>..] = [];
    ebml_write_elem(encs0, 0x6240, enc0[..]);
    var t0: u8[>..] = [];
    build_vp8_track(t0, 1, 0);
    ebml_write_elem(t0, 0x6D80, encs0[..]);
    var tracks0: u8[>..] = [];
    ebml_write_elem(tracks0, 0xAE, t0[..]);
    var mkv0: u8[>..] = [];
    build_mkv_doc(tracks0[..], tracks0[0..0], mkv0);

    let info0, st0 = kometa_tv::webm_parse_header(mkv0[..]);
    assert(st0.ok() && kometa_tv::webm_needs_unpack(info0));
    assert(info0.video.comp_algo == 0);
    const ZLIB_PKT: u8[14] = [0x78, 0x01, 0x01, 0x03, 0x00, 0xFC, 0xFF, 0x01, 0x02, 0x03, 0x00, 0x0D, 0x00, 0x07];
    const EXP0:     u8[3]  = [0x01, 0x02, 0x03];
    assert(!kometa_tv::webm_unpack_packet(info0, ZLIB_PKT[..], unpacked, 2));
    assert(kometa_tv::webm_unpack_packet(info0, ZLIB_PKT[..], unpacked, 64));
    assert(unpacked[..] == EXP0[..]);
}

fn assert_next_pkt(
    cur:     kometa_tv::WebmVideoCursor&,
    src:     const u8[:],
    pts_us:  i64,
    dur_us:  i64,
    kf:      bool,
    exp_len: i64,
    exp_b0:  u8,
) {
    let pkt, st = cur.next(src);
    assert(st.ok());
    assert(pkt.pts_us == pts_us && pkt.duration_us == dur_us && pkt.keyframe == kf);
    let sl = pkt.slice(src);
    assert(sl.len == exp_len && sl[0] == exp_b0);
}

fn test_mkv_video_lacing_xiph_fixed_ebml() {
    var t1: u8[>..] = [];
    build_vp8_track(t1, 1, 30_000_000);
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);

    var c1: u8[>..] = [];
    ebml_write_u8(c1, 0xE7, 0);
    var blk: u8[>..] = [];

    // Xiph lacing (3 frames: 256B, 3B, 2B)
    const XIPH_HDR:  u8[4] = [0x02, 0xFF, 0x01, 0x03];
    const XIPH_TAIL: u8[5] = [0xB1, 0xB2, 0xB3, 0xC1, 0xC2];
    var xiph_pay: u8[>..] = [];
    xiph_pay.append(XIPH_HDR[..]);
    var xi: i64 = 0;
    while xi < 256 {
        xiph_pay.push((0xA0 + (xi & 0x0F)) as! u8);
        xi += 1;
    }
    xiph_pay.append(XIPH_TAIL[..]);
    build_block_payload(blk, 1, 0, 0x82, xiph_pay[..]);
    ebml_write_elem(c1, 0xA3, blk[..]);

    // Fixed lacing (3 frames of 4B)
    const FIXED_PAY: u8[13] = [
        0x02,
        0xD1, 0x01, 0x02, 0x03,
        0xD2, 0x04, 0x05, 0x06,
        0xD3, 0x07, 0x08, 0x09,
    ];
    build_block_payload(blk, 1, 30, 0x04, FIXED_PAY[..]);
    ebml_write_elem(c1, 0xA3, blk[..]);

    // EBML lacing (3 frames: 6B, 4B [delta=-2 -> 0xBD], 3B)
    const EBML_PAY: u8[16] = [
        0x02, 0x86, 0xBD,
        0xE1, 1, 2, 3, 4, 5,
        0xE2, 1, 2, 3,
        0xE3, 1, 2,
    ];
    build_block_payload(blk, 1, 60, 0x06, EBML_PAY[..]);
    ebml_write_elem(c1, 0xA3, blk[..]);

    var tail: u8[>..] = [];
    ebml_write_elem(tail, 0x1F43B675, c1[..]);
    var mkv: u8[>..] = [];
    build_mkv_doc(tracks[..], tail[..], mkv);

    var cur, st = kometa_tv::webm_open_video(mkv[..]);
    assert(st.ok());
    assert_next_pkt(cur, mkv[..], 0, 10000, true, 256, 0xA0);
    assert_next_pkt(cur, mkv[..], 10000, 10000, true, 3, 0xB1);
    assert_next_pkt(cur, mkv[..], 20000, 10000, true, 2, 0xC1);
    assert_next_pkt(cur, mkv[..], 30000, 10000, false, 4, 0xD1);
    assert_next_pkt(cur, mkv[..], 40000, 10000, false, 4, 0xD2);
    assert_next_pkt(cur, mkv[..], 50000, 10000, false, 4, 0xD3);
    assert_next_pkt(cur, mkv[..], 60000, 10000, false, 6, 0xE1);
    assert_next_pkt(cur, mkv[..], 70000, 10000, false, 4, 0xE2);
    assert_next_pkt(cur, mkv[..], 80000, 10000, false, 3, 0xE3);
    let _, s_end = cur.next(mkv[..]);
    assert(s_end == kometa_tv::DemuxStatus.End);
}

fn build_seek_head_for_cues(cues_rel: u32, out: u8[>..]&) {
    out.clear();
    var seek_entry: u8[>..] = [];
    ebml_write_u32_be(seek_entry, 0x53AB, 0x1C53BB6B);
    ebml_write_u32_be(seek_entry, 0x53AC, cues_rel);
    var sh_body: u8[>..] = [];
    ebml_write_elem(sh_body, 0x4DBB, seek_entry[..]);
    ebml_write_elem(out, 0x114D9B74, sh_body[..]);
}

fn build_cue_point(
    time_ms:   u16,
    track:     u8,
    cl_rel:    u32,
    extra_trk: bool,
    out:       u8[>..]&,
) {
    var cp_body: u8[>..] = [];
    ebml_write_u16_be(cp_body, 0xB3, time_ms);
    if extra_trk {
        var tp_aud: u8[>..] = [];
        ebml_write_u8(tp_aud, 0xF7, 2);
        ebml_write_u32_be(tp_aud, 0xF1, 9999);
        ebml_write_elem(cp_body, 0xB7, tp_aud[..]);
    }
    var tp_vid: u8[>..] = [];
    ebml_write_u8(tp_vid, 0xF7, track);
    ebml_write_u32_be(tp_vid, 0xF1, cl_rel);
    ebml_write_elem(cp_body, 0xB7, tp_vid[..]);
    ebml_write_elem(out, 0xBB, cp_body[..]);
}

fn test_mkv_seekhead_and_parse_cues() {
    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);
    var info_el: u8[>..] = [];
    ebml_write_elem(info_el, 0x1549A966, info_body[..]);

    var t1: u8[>..] = [];
    build_vp8_track(t1, 1, 0);
    var tracks_body: u8[>..] = [];
    ebml_write_elem(tracks_body, 0xAE, t1[..]);
    var tracks_el: u8[>..] = [];
    ebml_write_elem(tracks_el, 0x1654AE6B, tracks_body[..]);

    var blk: u8[>..] = [];
    const KF: u8[2] = [0x10, 0x20];
    var c1_body: u8[>..] = [];
    ebml_write_u8(c1_body, 0xE7, 0);
    build_block_payload(blk, 1, 0, 0x80, KF[0..1]);
    ebml_write_elem(c1_body, 0xA3, blk[..]);
    var c1_el: u8[>..] = [];
    ebml_write_elem(c1_el, 0x1F43B675, c1_body[..]);

    var c2_body: u8[>..] = [];
    ebml_write_u16_be(c2_body, 0xE7, 1000);
    build_block_payload(blk, 1, 0, 0x80, KF[1..2]);
    ebml_write_elem(c2_body, 0xA3, blk[..]);
    var c2_el: u8[>..] = [];
    ebml_write_elem(c2_el, 0x1F43B675, c2_body[..]);

    var sh: u8[>..] = [];
    build_seek_head_for_cues(0, sh);
    let c1_rel = sh.len + info_el.len + tracks_el.len;
    let c2_rel = c1_rel + c1_el.len;
    let cues_rel = c2_rel + c2_el.len;
    build_seek_head_for_cues(cues_rel as! u32, sh);

    var cues_body: u8[>..] = [];
    build_cue_point(0, 1, c1_rel as! u32, false, cues_body);
    build_cue_point(1000, 1, c2_rel as! u32, true, cues_body);
    var cues_el: u8[>..] = [];
    ebml_write_elem(cues_el, 0x1C53BB6B, cues_body[..]);

    var seg: u8[>..] = [];
    seg.append(sh[..]);
    seg.append(info_el[..]);
    seg.append(tracks_el[..]);
    seg.append(c1_el[..]);
    seg.append(c2_el[..]);
    seg.append(cues_el[..]);

    var mkv:       u8[>..] = [];
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "matroska");
    ebml_write_elem(mkv, 0x1A45DFA3, ebml_body[..]);
    ebml_write_elem(mkv, 0x18538067, seg[..]);

    let info, st = kometa_tv::webm_parse_header(mkv[..]);
    assert(st.ok() && info.segment_data_start > 0 && info.cues_off < 0);
    assert(info.cues_seek_off == info.segment_data_start + cues_rel);

    var cues: kometa_tv::WebmCuePoint[>..] = [];
    assert(kometa_tv::webm_parse_cues(info, mkv[..], info.cues_seek_off, cues));
    assert(cues.len == 2);
    assert(cues[0].pts_us == 0 && cues[0].cluster_off == info.segment_data_start + c1_rel);
    assert(cues[1].pts_us == 1000000 && cues[1].cluster_off == info.segment_data_start + c2_rel);

    let tail_cues = mkv[info.cues_seek_off..mkv.len];
    assert(kometa_tv::webm_parse_cues(info, tail_cues, 0, cues));
    assert(cues.len == 2 && cues[1].cluster_off == info.segment_data_start + c2_rel);
    assert(kometa_tv::webm_parse_cues(info, mkv[..], info.cues_seek_off, cues, 1));
    assert(cues.len == 1);
}

fn build_sub_block_group(
    out:     u8[>..]&,
    track:   u8,
    rel_tc:  i16,
    dur_ms:  u16,
    payload: const u8[:],
) {
    var blk: u8[>..] = [];
    build_block_payload(blk, track, rel_tc, 0x00, payload);
    var grp: u8[>..] = [];
    ebml_write_elem(grp, 0xA1, blk[..]);
    ebml_write_u16_be(grp, 0x9B, dur_ms);
    ebml_write_elem(out, 0xA0, grp[..]);
}

fn test_mkv_multitrack_metadata_and_sub_cues() {
    var info_body: u8[>..] = [];
    const TC_SCALE: u8[3] = [0x0F, 0x42, 0x40];
    ebml_write_elem(info_body, 0x2AD7B1, TC_SCALE[..]);

    var t1: u8[>..] = [];
    build_vp8_track(t1, 1, 0);

    // Track 2: Audio A_OPUS 48kHz 2ch eng "Main Audio"
    var a2_box: u8[>..] = [];
    const SR_48K: u8[4] = [0x47, 0x3B, 0x80, 0x00];
    ebml_write_elem(a2_box, 0xB5, SR_48K[..]);
    ebml_write_u8(a2_box, 0x9F, 2);
    var t2: u8[>..] = [];
    ebml_write_u8(t2, 0xD7, 2);
    ebml_write_u8(t2, 0x83, 2);
    ebml_write_elem(t2, 0x86, "A_OPUS");
    ebml_write_elem(t2, 0x22B59C, "eng");
    ebml_write_elem(t2, 0x536E, "Main Audio");
    ebml_write_elem(t2, 0xE1, a2_box[..]);

    // Track 3: Audio A_AAC 44.1kHz 6ch jpn (IETF ja-JP overrides legacy lang)
    var a3_box: u8[>..] = [];
    const SR_44K: u8[4] = [0x47, 0x2C, 0x44, 0x00];
    ebml_write_elem(a3_box, 0xB5, SR_44K[..]);
    ebml_write_u8(a3_box, 0x9F, 6);
    var t3: u8[>..] = [];
    ebml_write_u8(t3, 0xD7, 3);
    ebml_write_u8(t3, 0x83, 2);
    ebml_write_u8(t3, 0x88, 0);
    ebml_write_elem(t3, 0x86, "A_AAC");
    ebml_write_elem(t3, 0x22B59C, "jpn");
    ebml_write_elem(t3, 0x22B59D, "ja-JP");
    ebml_write_elem(t3, 0xE1, a3_box[..]);

    // Track 4: Disabled audio track (must not be recorded)
    var t4: u8[>..] = [];
    ebml_write_u8(t4, 0xD7, 4);
    ebml_write_u8(t4, 0x83, 2);
    ebml_write_u8(t4, 0xB9, 0);
    ebml_write_elem(t4, 0x86, "A_VORBIS");

    // Track 5: Subtitle S_TEXT/UTF8 default "English"
    var t5: u8[>..] = [];
    ebml_write_u8(t5, 0xD7, 5);
    ebml_write_u8(t5, 0x83, 0x11);
    ebml_write_elem(t5, 0x86, "S_TEXT/UTF8");
    ebml_write_elem(t5, 0x22B59C, "eng");
    ebml_write_elem(t5, 0x536E, "English");

    // Track 6: Subtitle S_TEXT/ASS non-default "Styled"
    var t6: u8[>..] = [];
    ebml_write_u8(t6, 0xD7, 6);
    ebml_write_u8(t6, 0x83, 0x11);
    ebml_write_u8(t6, 0x88, 0);
    ebml_write_elem(t6, 0x86, "S_TEXT/ASS");
    ebml_write_elem(t6, 0x22B59C, "rus");
    ebml_write_elem(t6, 0x536E, "Styled");

    // Track 7: Subtitle S_VOBSUB (recorded with Unknown sub codec)
    var t7: u8[>..] = [];
    ebml_write_u8(t7, 0xD7, 7);
    ebml_write_u8(t7, 0x83, 0x11);
    ebml_write_u8(t7, 0x88, 0);
    ebml_write_elem(t7, 0x86, "S_VOBSUB");

    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);
    ebml_write_elem(tracks, 0xAE, t2[..]);
    ebml_write_elem(tracks, 0xAE, t3[..]);
    ebml_write_elem(tracks, 0xAE, t4[..]);
    ebml_write_elem(tracks, 0xAE, t5[..]);
    ebml_write_elem(tracks, 0xAE, t6[..]);
    ebml_write_elem(tracks, 0xAE, t7[..]);

    // Cluster 1 at 1000ms: video keyframe + UTF8 sub + ASS sub + Cluster 2 at 5000ms: ASS sub
    var c1: u8[>..] = [];
    ebml_write_u16_be(c1, 0xE7, 1000);
    var vblk: u8[>..] = [];
    const VP8_KF: u8[3] = [0x10, 0x9D, 0x01];
    build_block_payload(vblk, 1, 0, 0x80, VP8_KF[..]);
    ebml_write_elem(c1, 0xA3, vblk[..]);
    build_sub_block_group(c1, 5, 0, 2000, "Hello UTF-8\\NLine 2\r\n");
    build_sub_block_group(c1, 6, 500, 1500, "1,0,Default,,0,0,0,,{\\i1}Привет,{\\i0}\\Nмир!\\hok");

    var c2: u8[>..] = [];
    ebml_write_u16_be(c2, 0xE7, 5000);
    build_sub_block_group(c2, 6, 0, 1000, "2,0,Default,,0,0,0,,{\\an8}Second cue");

    var seg: u8[>..] = [];
    ebml_write_elem(seg, 0x1549A966, info_body[..]);
    ebml_write_elem(seg, 0x1654AE6B, tracks[..]);
    ebml_write_elem(seg, 0x1F43B675, c1[..]);
    ebml_write_elem(seg, 0x1F43B675, c2[..]);

    var mkv:       u8[>..] = [];
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "matroska");
    ebml_write_elem(mkv, 0x1A45DFA3, ebml_body[..]);
    ebml_write_elem(mkv, 0x18538067, seg[..]);

    let info, st = kometa_tv::webm_parse_header(mkv[..]);
    assert(st.ok());
    assert(info.audio_track_count == 2);
    assert(info.audio_tracks[0].track_number == 2);
    assert(kometa_tv::webm_audio_codec_id(info.audio_tracks[0]) == "A_OPUS");
    assert(kometa_tv::webm_audio_lang(info.audio_tracks[0]) == "eng");
    assert(kometa_tv::webm_audio_name(info.audio_tracks[0]) == "Main Audio");
    assert(info.audio_tracks[0].sample_rate == 48000 && info.audio_tracks[0].channels == 2);
    assert(info.audio_tracks[0].flag_default);

    assert(info.audio_tracks[1].track_number == 3);
    assert(kometa_tv::webm_audio_codec_id(info.audio_tracks[1]) == "A_AAC");
    assert(kometa_tv::webm_audio_lang(info.audio_tracks[1]) == "ja-JP");
    assert(info.audio_tracks[1].sample_rate == 44100 && info.audio_tracks[1].channels == 6);
    assert(!info.audio_tracks[1].flag_default);

    assert(info.sub_track_count == 3);
    assert(info.sub_tracks[0].track_number == 5 && info.sub_tracks[0].codec == kometa_tv::WebmSubCodec.TextUtf8);
    assert(kometa_tv::webm_sub_lang(info.sub_tracks[0]) == "eng");
    assert(kometa_tv::webm_sub_name(info.sub_tracks[0]) == "English");
    assert(info.sub_tracks[1].track_number == 6 && info.sub_tracks[1].codec == kometa_tv::WebmSubCodec.TextAss);
    assert(kometa_tv::webm_sub_lang(info.sub_tracks[1]) == "rus");
    assert(info.sub_tracks[2].track_number == 7 && info.sub_tracks[2].codec == kometa_tv::WebmSubCodec.Unknown);

    // Default subtitle track (0) selects Track 5 (S_TEXT/UTF8).
    var cues:      kometa_tv::WebmSubCue[>..] = [];
    var text_pool: u8[>..]                    = [];
    assert(kometa_tv::webm_extract_sub_cues(info, mkv[..], 0, cues, text_pool));
    assert(cues.len == 1);
    assert(cues[0].start_us == 1_000_000 && cues[0].end_us == 3_000_000);
    let u0 = kometa_tv::slice_range(text_pool[..], cues[0].text_off, cues[0].text_len);
    assert(u0 == "Hello UTF-8\nLine 2\n");

    // Explicit Track 6 extracts S_TEXT/ASS cues with 8-comma header, {...} tag, and \N/\h stripped.
    assert(kometa_tv::webm_extract_sub_cues(info, mkv[..], 6, cues, text_pool));
    assert(cues.len == 2);
    assert(cues[0].start_us == 1_500_000 && cues[0].end_us == 3_000_000);
    let a0 = kometa_tv::slice_range(text_pool[..], cues[0].text_off, cues[0].text_len);
    assert(a0 == "Привет,\nмир! ok");
    assert(cues[1].start_us == 5_000_000 && cues[1].end_us == 6_000_000);
    let a1 = kometa_tv::slice_range(text_pool[..], cues[1].text_off, cues[1].text_len);
    assert(a1 == "Second cue");

    // max_cues cap and non-text / missing tracks.
    assert(kometa_tv::webm_extract_sub_cues(info, mkv[..], 6, cues, text_pool, 1));
    assert(cues.len == 1);
    assert(!kometa_tv::webm_extract_sub_cues(info, mkv[..], 7, cues, text_pool));
    assert(!kometa_tv::webm_extract_sub_cues(info, mkv[..], 99, cues, text_pool));
}

fn build_chapter_atom(out: u8[>..]&, start_ns: u64, title: const u8[:]) {
    var disp: u8[>..] = [];
    ebml_write_elem(disp, 0x85, title);
    var atom: u8[>..] = [];
    var tbuf: u8[8]   = [0; 8];
    for i in 8 {
        let shift: u64 = ((7 - i) * 8) as! u64;
        tbuf[i] = ((start_ns >> shift) & 0xFF) as! u8;
    }
    ebml_write_elem(atom, 0x91, tbuf[..]);
    ebml_write_elem(atom, 0x80, disp[..]);
    ebml_write_elem(out, 0xB6, atom[..]);
}

fn test_mkv_chapters_and_open_audio_track() {
    var info_body: u8[>..] = [];
    ebml_write_u32_be(info_body, 0x2AD7B1, 1000000);

    var t1: u8[>..] = [];
    ebml_write_u8(t1, 0xD7, 1);
    ebml_write_u8(t1, 0x83, 1);
    ebml_write_elem(t1, 0x86, "V_VP8");
    var t2: u8[>..] = [];
    ebml_write_u8(t2, 0xD7, 2);
    ebml_write_u8(t2, 0x83, 2);
    ebml_write_elem(t2, 0x86, "A_OPUS");
    var tracks: u8[>..] = [];
    ebml_write_elem(tracks, 0xAE, t1[..]);
    ebml_write_elem(tracks, 0xAE, t2[..]);

    var ed: u8[>..] = [];
    build_chapter_atom(ed, 10_000_000_000, "Act Two");
    build_chapter_atom(ed, 0, "Intro");
    var chaps: u8[>..] = [];
    ebml_write_elem(chaps, 0x45B9, ed[..]);

    var c1: u8[>..] = [];
    ebml_write_u16_be(c1, 0xE7, 250);
    var vblk: u8[>..] = [];
    const VP8_KF: u8[3] = [0x10, 0x9D, 0x01];
    build_block_payload(vblk, 1, 0, 0x80, VP8_KF[..]);
    ebml_write_elem(c1, 0xA3, vblk[..]);
    var ablk: u8[>..] = [];
    const AUD_PKT: u8[4] = [0xAA, 0xBB, 0xCC, 0xDD];
    build_block_payload(ablk, 2, 20, 0x80, AUD_PKT[..]);
    ebml_write_elem(c1, 0xA3, ablk[..]);

    var seg: u8[>..] = [];
    ebml_write_elem(seg, 0x1549A966, info_body[..]);
    ebml_write_elem(seg, 0x1654AE6B, tracks[..]);
    ebml_write_elem(seg, 0x1043A770, chaps[..]);
    ebml_write_elem(seg, 0x1F43B675, c1[..]);

    var mkv:       u8[>..] = [];
    var ebml_body: u8[>..] = [];
    ebml_write_elem(ebml_body, 0x4282, "matroska");
    ebml_write_elem(mkv, 0x1A45DFA3, ebml_body[..]);
    ebml_write_elem(mkv, 0x18538067, seg[..]);

    let info, st = kometa_tv::webm_parse_header(mkv[..]);
    assert(st.ok() && info.chapters_off >= 0 && info.chapters_len > 0);

    var out_ch: kometa_tv::MediaChapter[>..] = [];
    assert(kometa_tv::webm_extract_chapters(info, mkv[..], out_ch));
    assert(out_ch.len == 2);
    assert(out_ch[0].start_us == 0 && kometa_tv::chapter_title(out_ch[0]) == "Intro");
    assert(out_ch[1].start_us == 10_000_000 && kometa_tv::chapter_title(out_ch[1]) == "Act Two");

    var acur, ast = kometa_tv::webm_open_track(mkv[..], 2);
    assert(ast.ok());
    let pkt, pst = kometa_tv::next(acur, mkv[..]);
    assert(pst.ok() && pkt.pts_us == 270_000 && pkt.data_len == 4);
    let pay = kometa_tv::slice(pkt, mkv[..]);
    assert(pay[0] == 0xAA && pay[3] == 0xDD);
    let _, est = kometa_tv::next(acur, mkv[..]);
    assert(est == kometa_tv::DemuxStatus.End);
}

fn main() {
    test_webm_video_mux_and_demux();
    test_mkv_avc_codec_private_and_trunc();
    test_webm_streaming_header_and_partial_cluster();
    test_webm_unknown_cluster_av1_and_rebase();
    test_webm_small_chunk_streaming_and_rebase();
    test_mkv_laced_audio_skip();
    test_mkv_track_selection_mjpeg_and_disabled();
    test_mkv_content_encodings_unpack();
    test_mkv_video_lacing_xiph_fixed_ebml();
    test_mkv_seekhead_and_parse_cues();
    test_mkv_multitrack_metadata_and_sub_cues();
    test_mkv_chapters_and_open_audio_track();
    print("media webm tests ok\n");
}
