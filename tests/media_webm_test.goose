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

fn main() {
    test_webm_video_mux_and_demux();
    test_mkv_avc_codec_private_and_trunc();
    test_webm_streaming_header_and_partial_cluster();
    test_webm_unknown_cluster_av1_and_rebase();
    test_webm_small_chunk_streaming_and_rebase();
    print("media webm tests ok\n");
}
