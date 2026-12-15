// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: media mp4 tests ok

import std;
import kometa_tv from "..";

fn push_be16(out: u8[>..]&, v: u16) {
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push((v & 0xFF) as! u8);
}

fn push_be32(out: u8[>..]&, v: u32) {
    out.push(((v >> 24) & 0xFF) as! u8);
    out.push(((v >> 16) & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push((v & 0xFF) as! u8);
}

fn push_be64(out: u8[>..]&, v: u64) {
    push_be32(out, (v >> 32) as! u32);
    push_be32(out, (v & 0xFFFFFFFF) as! u32);
}

fn push_box(out: u8[>..]&, tag: const u8[:], body: const u8[:]) {
    let total: u32 = (body.len + 8) as! u32;
    push_be32(out, total);
    out.append(tag);
    out.append(body);
}

fn make_avcc(out: u8[>..]&) {
    // Minimal avcC: version=1, profile=66, compat=0xC0, level=30, nal_len_m1=3 (4B), 1 SPS, 1 PPS
    var b: u8[>..] = [];
    b.push(1);
    b.push(66);
    b.push(0xC0);
    b.push(30);
    b.push(0xFF); // nal_len_size = 4
    b.push(0xE1);
    push_be16(b, 4);
    b.push(0x67);
    b.push(0x42);
    b.push(0xC0);
    b.push(0x1E);
    b.push(1);
    push_be16(b, 2);
    b.push(0x68);
    b.push(0xCE);
    push_box(out, "avcC", b[..]);
}

fn make_visual_stsd(out: u8[>..]&, w: u16, h: u16) {
    var entry: u8[>..] = [];
    for _ in 6 { entry.push(0); }
    push_be16(entry, 1); // data_reference_index
    for _ in 16 { entry.push(0); }
    push_be16(entry, w);
    push_be16(entry, h);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0);
    push_be16(entry, 1);
    for _ in 32 { entry.push(0); }
    push_be16(entry, 24);
    push_be16(entry, 0xFFFF);
    make_avcc(entry);

    var avc1: u8[>..] = [];
    push_box(avc1, "avc1", entry[..]);

    var stsd_b: u8[>..] = [];
    push_be32(stsd_b, 0);
    push_be32(stsd_b, 1);
    stsd_b.append(avc1[..]);
    push_box(out, "stsd", stsd_b[..]);
}

fn build_audio_trak(out: u8[>..]&) {
    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, 1); // track_id = 1
    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append("soun");
    var mdia: u8[>..] = [];
    push_box(mdia, "hdlr", hdlr[..]);
    var trak: u8[>..] = [];
    push_box(trak, "tkhd", tkhd[..]);
    push_box(trak, "mdia", mdia[..]);
    push_box(out, "trak", trak[..]);
}

fn build_progressive_mp4(out: u8[>..]&) {
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 512);
    push_box(out, "ftyp", ftyp[..]);

    // Track 2 is video ("vide", 3 samples: IDR 5B @dts 0, non-IDR 3B @dts 1000, IDR 4B @dts 2000)
    // Put mdat right before moov OR place payload offsets manually via placeholder stco!
    let mdat_hdr_off = out.len;
    var mdat_pay: u8[>..] = [];
    let s0_off = mdat_hdr_off + 8;
    mdat_pay.append("ABCDE");
    let s1_off = mdat_hdr_off + 8 + 5;
    mdat_pay.append("XYZ");
    let s2_off = mdat_hdr_off + 8 + 8;
    mdat_pay.append("PQRS");
    push_box(out, "mdat", mdat_pay[..]);

    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, 2);

    var mdhd: u8[>..] = [];
    push_be32(mdhd, 0); // ver=0
    push_be32(mdhd, 0); // ctime
    push_be32(mdhd, 0); // mtime
    push_be32(mdhd, 90000);
    push_be32(mdhd, 9000);

    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append("vide");

    var stbl: u8[>..] = [];
    make_visual_stsd(stbl, 640, 360);

    var stts: u8[>..] = [];
    push_be32(stts, 0);
    push_be32(stts, 1);
    push_be32(stts, 3);
    push_be32(stts, 3000); // 30 fps at 90kHz
    push_box(stbl, "stts", stts[..]);

    // Add ctts v1 negative/positive offsets to test B-frame PTS shifts (+3000, -3000, +3000)
    var ctts: u8[>..] = [];
    push_be32(ctts, 0x01000000); // version 1
    push_be32(ctts, 3);
    push_be32(ctts, 1);
    push_be32(ctts, 3000);
    push_be32(ctts, 1);
    push_be32(ctts, 0xFFFFF448); // -3000 in two's complement
    push_be32(ctts, 1);
    push_be32(ctts, 3000);
    push_box(stbl, "ctts", ctts[..]);

    var stsc: u8[>..] = [];
    push_be32(stsc, 0);
    push_be32(stsc, 2);
    push_be32(stsc, 1);
    push_be32(stsc, 2); // chunk 1 has 2 samples
    push_be32(stsc, 1);
    push_be32(stsc, 2);
    push_be32(stsc, 1); // chunk 2 has 1 sample
    push_be32(stsc, 1);
    push_box(stbl, "stsc", stsc[..]);

    var stsz: u8[>..] = [];
    push_be32(stsz, 0);
    push_be32(stsz, 0);
    push_be32(stsz, 3);
    push_be32(stsz, 5);
    push_be32(stsz, 3);
    push_be32(stsz, 4);
    push_box(stbl, "stsz", stsz[..]);

    var stco: u8[>..] = [];
    push_be32(stco, 0);
    push_be32(stco, 2);
    push_be32(stco, s0_off as! u32);
    push_be32(stco, s2_off as! u32);
    let _ignore_s1 = s1_off;
    push_box(stbl, "stco", stco[..]);

    var stss: u8[>..] = [];
    push_be32(stss, 0);
    push_be32(stss, 2);
    push_be32(stss, 1); // sample 1 sync
    push_be32(stss, 3); // sample 3 sync
    push_box(stbl, "stss", stss[..]);

    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);

    var mdia: u8[>..] = [];
    push_box(mdia, "mdhd", mdhd[..]);
    push_box(mdia, "hdlr", hdlr[..]);
    push_box(mdia, "minf", minf[..]);

    var vtrak: u8[>..] = [];
    push_box(vtrak, "tkhd", tkhd[..]);
    push_box(vtrak, "mdia", mdia[..]);

    var moov: u8[>..] = [];
    build_audio_trak(moov);
    push_box(moov, "trak", vtrak[..]);
    push_box(out, "moov", moov[..]);
}

fn build_fmp4_segment(out: u8[>..]&) {
    var ftyp: u8[>..] = [];
    ftyp.append("iso5");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);

    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, 1);

    var mdhd: u8[>..] = [];
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 1000); // 1kHz timescale
    push_be32(mdhd, 0);

    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append("vide");

    var stbl: u8[>..] = [];
    make_visual_stsd(stbl, 320, 240);

    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);

    var mdia: u8[>..] = [];
    push_box(mdia, "mdhd", mdhd[..]);
    push_box(mdia, "hdlr", hdlr[..]);
    push_box(mdia, "minf", minf[..]);

    var trak: u8[>..] = [];
    push_box(trak, "tkhd", tkhd[..]);
    push_box(trak, "mdia", mdia[..]);

    var trex: u8[>..] = [];
    push_be32(trex, 0);
    push_be32(trex, 1); // track_id 1
    push_be32(trex, 1);
    push_be32(trex, 40); // default_duration = 40ms
    push_be32(trex, 0);
    push_be32(trex, 0x00010000); // default non-sync

    var mvex: u8[>..] = [];
    push_box(mvex, "trex", trex[..]);

    var moov: u8[>..] = [];
    push_box(moov, "trak", trak[..]);
    push_box(moov, "mvex", mvex[..]);
    push_box(out, "moov", moov[..]);

    // Build moof + mdat with 2 samples ("K001", "P2")
    let moof_start = out.len;
    var tfhd: u8[>..] = [];
    push_be32(tfhd, 0x020000); // default_base_is_moof
    push_be32(tfhd, 1);

    var tfdt: u8[>..] = [];
    push_be32(tfdt, 0x01000000); // v1 u64
    push_be64(tfdt, 100); // 100ms

    // Reserve trun so we know exact moof_sz + 8 data_offset to mdat payload!
    var trun: u8[>..] = [];
    push_be32(trun, 0x000605); // data_offset | first_sample_flags | sample_size | sample_flags
    push_be32(trun, 2);
    push_be32(trun, 0); // patched data_offset placeholder
    push_be32(trun, 0x02000000); // first_sample_flags -> sync (bit 16 = 0)
    push_be32(trun, 4); // sample 0 size
    push_be32(trun, 0); // sample 0 flags (unused when per-sample flags overridden, actually first_flags ignored? Wait: 0x000400 sets sfl!)
    push_be32(trun, 2); // sample 1 size
    push_be32(trun, 0x00010000); // sample 1 non-sync

    var traf: u8[>..] = [];
    push_box(traf, "tfhd", tfhd[..]);
    push_box(traf, "tfdt", tfdt[..]);
    let trun_in_traf_off = traf.len;
    push_box(traf, "trun", trun[..]);

    var moof_box: u8[>..] = [];
    push_box(moof_box, "traf", traf[..]);
    let data_off: u32 = (moof_box.len + 8 + 8) as! u32; // moof_header(8) + moof_body + mdat_header(8)
    // Patch trun data_offset inside moof_box (moof_body starts at 8? wait: push_box wrote to moof_box -> +8 for traf hdr + trun_in_traf_off + 8(trun hdr) + 8(ver/flags + cnt))
    let patch_off = 8 + trun_in_traf_off + 8 + 8;
    moof_box[patch_off] = ((data_off >> 24) & 0xFF) as! u8;
    moof_box[patch_off + 1] = ((data_off >> 16) & 0xFF) as! u8;
    moof_box[patch_off + 2] = ((data_off >> 8) & 0xFF) as! u8;
    moof_box[patch_off + 3] = (data_off & 0xFF) as! u8;
    let _ = moof_start;
    push_box(out, "moof", moof_box[..]);

    var mdat: u8[>..] = [];
    mdat.append("K001P2");
    push_box(out, "mdat", mdat[..]);
}

fn test_progressive_mp4_video() {
    var mp4: u8[>..] = [];
    build_progressive_mp4(mp4);
    assert(kometa_tv::mp4_probe(mp4[..]));

    var cur = kometa_tv::Mp4VideoCursor { .. };
    let st = kometa_tv::mp4_open_video(cur, mp4[..]);
    assert(st.ok());
    assert(!cur.is_fragmented);
    assert(cur.info.found && cur.info.track_id == 2);
    assert(cur.info.codec == kometa_tv::VideoCodec.H264);
    assert(cur.info.width == 640 && cur.info.height == 360);
    assert(cur.info.nal_len_size == 4);
    assert(kometa_tv::mp4_extra_slice(cur.info, mp4[..]).len > 10);

    let p0, s0 = cur.next(mp4[..]);
    assert(s0.ok() && p0.keyframe && p0.dts_us == 0 && p0.pts_us == 33333);
    assert(p0.slice(mp4[..]) == "ABCDE");

    let p1, s1 = cur.next(mp4[..]);
    assert(s1.ok() && !p1.keyframe && p1.dts_us == 33333 && p1.pts_us == 0);
    assert(p1.slice(mp4[..]) == "XYZ");

    let p2, s2 = cur.next(mp4[..]);
    assert(s2.ok() && p2.keyframe && p2.dts_us == 66666 && p2.pts_us == 99999);
    assert(p2.slice(mp4[..]) == "PQRS");

    let _, send = cur.next(mp4[..]);
    assert(send == kometa_tv::DemuxStatus.End);
}

fn test_fragmented_mp4_video() {
    var fmp4: u8[>..] = [];
    build_fmp4_segment(fmp4);
    assert(kometa_tv::mp4_probe(fmp4[..]));

    var cur = kometa_tv::Mp4VideoCursor { .. };
    let st = kometa_tv::mp4_open_video(cur, fmp4[..]);
    assert(st.ok() && cur.is_fragmented);
    assert(cur.info.codec == kometa_tv::VideoCodec.H264);
    assert(cur.info.width == 320 && cur.info.height == 240);

    let p0, s0 = cur.next(fmp4[..]);
    assert(s0.ok() && p0.keyframe && p0.dts_us == 100000 && p0.duration_us == 40000);
    assert(p0.slice(fmp4[..]) == "K001");

    let p1, s1 = cur.next(fmp4[..]);
    assert(s1.ok() && !p1.keyframe && p1.dts_us == 140000);
    assert(p1.slice(fmp4[..]) == "P2");

    let _, send = cur.next(fmp4[..]);
    assert(send == kometa_tv::DemuxStatus.End);
}

struct Mp4CursorHolder {
    tag: i64,
    cur: kometa_tv::Mp4VideoCursor,
}

fn compact_buf(buf: u8[>..]&, drop: i64) {
    guard drop > 0 else { return; }
    var rest: u8[>..] = [];
    if drop < buf.len { rest.append(buf[drop..buf.len]); }
    buf.clear();
    buf.append(rest[..]);
}

fn build_faststart_progressive_mp4(out: u8[>..]&, mdat_start_out: i64&) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 512);
    push_box(out, "ftyp", ftyp[..]);
    let moov_start = out.len;

    // Precompute moov size by building moov once with placeholder stco, then patching stco.
    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, 1);

    var mdhd: u8[>..] = [];
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 1000);
    push_be32(mdhd, 300);

    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append("vide");

    var stbl: u8[>..] = [];
    make_visual_stsd(stbl, 320, 240);

    var stts: u8[>..] = [];
    push_be32(stts, 0);
    push_be32(stts, 1);
    push_be32(stts, 3);
    push_be32(stts, 100);
    push_box(stbl, "stts", stts[..]);

    var stsc: u8[>..] = [];
    push_be32(stsc, 0);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_be32(stsc, 3);
    push_be32(stsc, 1);
    push_box(stbl, "stsc", stsc[..]);

    var stsz: u8[>..] = [];
    push_be32(stsz, 0);
    push_be32(stsz, 0);
    push_be32(stsz, 3);
    push_be32(stsz, 5);
    push_be32(stsz, 3);
    push_be32(stsz, 4);
    push_box(stbl, "stsz", stsz[..]);

    var stco: u8[>..] = [];
    push_be32(stco, 0);
    push_be32(stco, 1);
    push_be32(stco, 0); // patched below
    push_box(stbl, "stco", stco[..]);

    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);
    var mdia: u8[>..] = [];
    push_box(mdia, "mdhd", mdhd[..]);
    push_box(mdia, "hdlr", hdlr[..]);
    push_box(mdia, "minf", minf[..]);
    var trak: u8[>..] = [];
    push_box(trak, "tkhd", tkhd[..]);
    push_box(trak, "mdia", mdia[..]);
    var moov: u8[>..] = [];
    push_box(moov, "trak", trak[..]);
    let mdat_off: u32 = (moov_start + moov.len + 8 + 8) as! u32;
    let stco_off = moov.len - 4;
    moov[stco_off] = ((mdat_off >> 24) & 0xFF) as! u8;
    moov[stco_off + 1] = ((mdat_off >> 16) & 0xFF) as! u8;
    moov[stco_off + 2] = ((mdat_off >> 8) & 0xFF) as! u8;
    moov[stco_off + 3] = (mdat_off & 0xFF) as! u8;
    push_box(out, "moov", moov[..]);

    mdat_start_out = out.len;
    var mdat: u8[>..] = [];
    mdat.append("AAAAABBBCCCC");
    push_box(out, "mdat", mdat[..]);
}

fn make_av1_stsd(out: u8[>..]&, w: u16, h: u16) {
    var entry: u8[>..] = [];
    for _ in 6 { entry.push(0); }
    push_be16(entry, 1);
    for _ in 16 { entry.push(0); }
    push_be16(entry, w);
    push_be16(entry, h);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0x00480000);
    push_be32(entry, 0);
    push_be16(entry, 1);
    for _ in 32 { entry.push(0); }
    push_be16(entry, 24);
    push_be16(entry, 0xFFFF);
    // 4-byte header-only av1C (like ffmpeg fMP4 with in-band OBU_SEQ_HDR)
    const AV1C_EMPTY: u8[4] = [0x81, 0x00, 0x0C, 0x00];
    push_box(entry, "av1C", AV1C_EMPTY[..]);

    var av01: u8[>..] = [];
    push_box(av01, "av01", entry[..]);
    var stsd_b: u8[>..] = [];
    push_be32(stsd_b, 0);
    push_be32(stsd_b, 1);
    stsd_b.append(av01[..]);
    push_box(out, "stsd", stsd_b[..]);
}

fn append_moof_mdat(
    out:     u8[>..]&,
    tfdt_ts: u64,
    s0:      const u8[:],
    s1:      const u8[:],
) {
    var tfhd: u8[>..] = [];
    push_be32(tfhd, 0x020000);
    push_be32(tfhd, 1);

    var tfdt: u8[>..] = [];
    push_be32(tfdt, 0x01000000);
    push_be64(tfdt, tfdt_ts);

    var trun: u8[>..] = [];
    push_be32(trun, 0x000605);
    push_be32(trun, 2);
    push_be32(trun, 0);
    push_be32(trun, 0x02000000);
    push_be32(trun, s0.len as! u32);
    push_be32(trun, 0);
    push_be32(trun, s1.len as! u32);
    push_be32(trun, 0x00010000);

    var traf: u8[>..] = [];
    push_box(traf, "tfhd", tfhd[..]);
    push_box(traf, "tfdt", tfdt[..]);
    let trun_in_traf_off = traf.len;
    push_box(traf, "trun", trun[..]);

    var moof_box: u8[>..] = [];
    push_box(moof_box, "traf", traf[..]);
    let data_off: u32 = (moof_box.len + 8 + 8) as! u32;
    let patch_off = 8 + trun_in_traf_off + 8 + 8;
    moof_box[patch_off] = ((data_off >> 24) & 0xFF) as! u8;
    moof_box[patch_off + 1] = ((data_off >> 16) & 0xFF) as! u8;
    moof_box[patch_off + 2] = ((data_off >> 8) & 0xFF) as! u8;
    moof_box[patch_off + 3] = (data_off & 0xFF) as! u8;
    push_box(out, "moof", moof_box[..]);

    var mdat: u8[>..] = [];
    mdat.append(s0);
    mdat.append(s1);
    push_box(out, "mdat", mdat[..]);
}

fn build_av1_init_moov(out: u8[>..]&) {
    var ftyp: u8[>..] = [];
    ftyp.append("iso5");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);

    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, 1);
    var mdhd: u8[>..] = [];
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 0);
    push_be32(mdhd, 1000);
    push_be32(mdhd, 0);
    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append("vide");
    var stbl: u8[>..] = [];
    make_av1_stsd(stbl, 160, 120);
    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);
    var mdia: u8[>..] = [];
    push_box(mdia, "mdhd", mdhd[..]);
    push_box(mdia, "hdlr", hdlr[..]);
    push_box(mdia, "minf", minf[..]);
    var trak: u8[>..] = [];
    push_box(trak, "tkhd", tkhd[..]);
    push_box(trak, "mdia", mdia[..]);

    var trex: u8[>..] = [];
    push_be32(trex, 0);
    push_be32(trex, 1);
    push_be32(trex, 1);
    push_be32(trex, 40);
    push_be32(trex, 0);
    push_be32(trex, 0x00010000);
    var mvex: u8[>..] = [];
    push_box(mvex, "trex", trex[..]);

    var moov: u8[>..] = [];
    push_box(moov, "trak", trak[..]);
    push_box(moov, "mvex", mvex[..]);
    push_box(out, "moov", moov[..]);
}

fn test_mp4_cursor_plain_struct() {
    var holder = Mp4CursorHolder { tag: 7, cur: kometa_tv::Mp4VideoCursor { .. } };
    assert(holder.tag == 7 && !holder.cur.info.found);
}

fn test_progressive_mp4_streaming_partial_moov_and_mdat() {
    var full:       u8[>..] = [];
    var mdat_start: i64     = 0;
    build_faststart_progressive_mp4(full, mdat_start);

    var cur = kometa_tv::Mp4VideoCursor { .. };
    // Partial ftyp / after ftyp / partial moov -> NeedMoreInput
    assert(kometa_tv::mp4_open_video(cur, full[0..6]) == kometa_tv::DemuxStatus.NeedMoreInput);
    assert(kometa_tv::mp4_open_video(cur, full[0..16]) == kometa_tv::DemuxStatus.NeedMoreInput);
    assert(kometa_tv::mp4_open_video(cur, full[0..mdat_start - 12]) == kometa_tv::DemuxStatus.NeedMoreInput);

    // Complete moov + partial mdat (only sample 0 + 1 byte of sample 1 arrived)
    let split = mdat_start + 8 + 5 + 1;
    var buf: u8[>..] = [];
    buf.append(full[0..split]);
    assert(kometa_tv::mp4_open_video(cur, buf[..]) == kometa_tv::DemuxStatus.Ok);

    let p0, s0 = cur.next(buf[..]);
    assert(s0.ok() && p0.slice(buf[..]) == "AAAAA");
    let _, s1_wait = cur.next(buf[..]);
    assert(s1_wait == kometa_tv::DemuxStatus.NeedMoreInput);

    // Compact consumed prefix and rebase cursor before sample 1 completes
    let drop = cur.safe_drop_offset(buf.len);
    assert(drop == mdat_start + 8 + 5);
    compact_buf(buf, drop);
    cur.rebase(drop);
    buf.append(full[split..full.len]);

    let p1, s1 = cur.next(buf[..]);
    assert(s1.ok() && p1.slice(buf[..]) == "BBB");
    let p2, s2 = cur.next(buf[..]);
    assert(s2.ok() && p2.slice(buf[..]) == "CCCC");
    let _, s_end = cur.next(buf[..]);
    assert(s_end == kometa_tv::DemuxStatus.End);
}

fn test_fmp4_streaming_av1_and_rebase() {
    var init_seg: u8[>..] = [];
    build_av1_init_moov(init_seg);
    let init_len = init_seg.len;

    var full: u8[>..] = [];
    full.append(init_seg[..]);
    append_moof_mdat(full, 0, "K111", "P11");
    let frag1_end = full.len;
    append_moof_mdat(full, 80, "K222", "P22");

    // Partial moov -> NeedMoreInput
    var cur = kometa_tv::Mp4VideoCursor { .. };
    assert(kometa_tv::mp4_open_video(cur, full[0..init_len - 10]) == kometa_tv::DemuxStatus.NeedMoreInput);

    // Complete ftyp + moov before first moof -> Ok, then next() returns NeedMoreInput
    var buf: u8[>..] = [];
    buf.append(full[0..init_len]);
    assert(kometa_tv::mp4_open_video(cur, buf[..]) == kometa_tv::DemuxStatus.Ok);
    assert(cur.is_fragmented && cur.info.codec == kometa_tv::VideoCodec.Av1);
    const AV1C_EMPTY: u8[4] = [0x81, 0x00, 0x0C, 0x00];
    assert(kometa_tv::mp4_extra_slice(cur.info, buf[..]) == AV1C_EMPTY[..]);
    let _, st_no_moof = cur.next(buf[..]);
    assert(st_no_moof == kometa_tv::DemuxStatus.NeedMoreInput);

    // Partial moof1 -> NeedMoreInput
    buf.append(full[init_len..init_len + 20]);
    let _, st_part_moof = cur.next(buf[..]);
    assert(st_part_moof == kometa_tv::DemuxStatus.NeedMoreInput);

    // Complete moof1 + partial mdat1 (only "K111" + 1 byte of "P11")
    let split = frag1_end - 2;
    buf.append(full[init_len + 20..split]);
    let p0, s0 = cur.next(buf[..]);
    assert(s0.ok() && p0.keyframe && p0.slice(buf[..]) == "K111");
    let _, st_part_mdat = cur.next(buf[..]);
    assert(st_part_mdat == kometa_tv::DemuxStatus.NeedMoreInput);

    // Mid-mdat compaction preserves sample 1 and moof2 offset!
    let drop1 = cur.safe_drop_offset(buf.len);
    assert(drop1 > init_len);
    compact_buf(buf, drop1);
    cur.rebase(drop1);
    assert(kometa_tv::mp4_extra_slice(cur.info, buf[..]).len == 0);

    // Append rest of mdat1 + moof2 + mdat2
    buf.append(full[split..full.len]);
    let p1, s1 = cur.next(buf[..]);
    assert(s1.ok() && !p1.keyframe && p1.slice(buf[..]) == "P11");
    let p2, s2 = cur.next(buf[..]);
    assert(s2.ok() && p2.keyframe && p2.dts_us == 80000 && p2.slice(buf[..]) == "K222");
    let p3, s3 = cur.next(buf[..]);
    assert(s3.ok() && !p3.keyframe && p3.slice(buf[..]) == "P22");
    let _, s_end = cur.next(buf[..]);
    assert(s_end == kometa_tv::DemuxStatus.End);

    // Standalone mp4_append_fragment rollback on partial segment
    var cur_sa = kometa_tv::Mp4VideoCursor { .. };
    assert(kometa_tv::mp4_open_video(cur_sa, init_seg[..]) == kometa_tv::DemuxStatus.Ok);
    let frag1 = full[init_len..frag1_end];
    assert(kometa_tv::mp4_append_fragment(cur_sa, frag1[0..frag1.len - 2]) == kometa_tv::DemuxStatus.NeedMoreInput);
    assert(cur_sa.samples.len == 0);
    assert(kometa_tv::mp4_append_fragment(cur_sa, frag1) == kometa_tv::DemuxStatus.Ok);
    assert(cur_sa.samples.len == 2);
}

fn build_seek_test_stbl(
    stbl:         u8[>..]&,
    mdat_off:     u32,
    num_samples:  i64,
    sample_delta: u32,
    kf_1based:    const u32[:],
) {
    make_visual_stsd(stbl, 320, 240);

    var stts: u8[>..] = [];
    push_be32(stts, 0);
    push_be32(stts, 1);
    push_be32(stts, num_samples as! u32);
    push_be32(stts, sample_delta);
    push_box(stbl, "stts", stts[..]);

    var stsc: u8[>..] = [];
    push_be32(stsc, 0);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_be32(stsc, num_samples as! u32);
    push_be32(stsc, 1);
    push_box(stbl, "stsc", stsc[..]);

    var stsz: u8[>..] = [];
    push_be32(stsz, 0);
    push_be32(stsz, 4);
    push_be32(stsz, num_samples as! u32);
    push_box(stbl, "stsz", stsz[..]);

    var stco: u8[>..] = [];
    push_be32(stco, 0);
    push_be32(stco, 1);
    push_be32(stco, mdat_off);
    push_box(stbl, "stco", stco[..]);

    if kf_1based.len > 0 {
        var stss: u8[>..] = [];
        push_be32(stss, 0);
        push_be32(stss, kf_1based.len as! u32);
        for &kf in kf_1based { push_be32(stss, kf); }
        push_box(stbl, "stss", stss[..]);
    }
}

fn build_seek_test_mp4(
    out:          u8[>..]&,
    num_samples:  i64,
    sample_delta: u32,
    kf_1based:    const u32[:],
) {
    out.clear();
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 0);
    push_box(out, "ftyp", ftyp[..]);

    let mdat_data_off: u32 = (out.len + 8) as! u32;
    var mdat_body: u8[>..] = [];
    mdat_body.resize(num_samples * 4, 0x11);
    push_box(out, "mdat", mdat_body[..]);

    var stbl: u8[>..] = [];
    build_seek_test_stbl(stbl, mdat_data_off, num_samples, sample_delta, kf_1based);
    var minf: u8[>..] = [];
    push_box(minf, "stbl", stbl[..]);

    var mdhd: u8[>..] = [];
    for _ in 3 { push_be32(mdhd, 0); }
    push_be32(mdhd, 1000);
    push_be32(mdhd, (num_samples as! u32) * sample_delta);

    var hdlr: u8[>..] = [];
    for _ in 2 { push_be32(hdlr, 0); }
    hdlr.append("vide");

    var mdia: u8[>..] = [];
    push_box(mdia, "mdhd", mdhd[..]);
    push_box(mdia, "hdlr", hdlr[..]);
    push_box(mdia, "minf", minf[..]);

    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, 1);

    var trak: u8[>..] = [];
    push_box(trak, "tkhd", tkhd[..]);
    push_box(trak, "mdia", mdia[..]);

    var moov: u8[>..] = [];
    push_box(moov, "trak", trak[..]);
    push_box(out, "moov", moov[..]);
}

fn check_seek_pairs(
    cur:     const kometa_tv::Mp4VideoCursor&,
    targets: const i64[:],
    expect:  const i64[:],
) {
    guard targets.len == expect.len else {
        assert(false);
        return;
    }
    for i in targets.len {
        assert(kometa_tv::mp4_find_seek_sample(cur, targets[i]) == expect[i]);
    }
}

fn test_mp4_find_seek_sample_boundaries() {
    // 0-sample / empty cursor returns -1 across negative, zero, and positive targets.
    var empty_cur = kometa_tv::Mp4VideoCursor { .. };
    assert(kometa_tv::mp4_find_seek_sample(empty_cur, -1_000) == -1);
    assert(kometa_tv::mp4_find_seek_sample(empty_cur, 0) == -1);
    assert(kometa_tv::mp4_find_seek_sample(empty_cur, 1_000_000) == -1);

    // Multiple sync keyframes starting after sample 0: 1-based [2, 5, 8, 11] => 0-based [1, 4, 7, 10]
    // at pts_us [100_000, 400_000, 700_000, 1_000_000].
    const SYNC_KFS: u32[4] = [2, 5, 8, 11];
    var mp4: u8[>..] = [];
    build_seek_test_mp4(mp4, 12, 100, SYNC_KFS[..]);

    var cur = kometa_tv::Mp4VideoCursor { .. };
    assert(kometa_tv::mp4_open_video(cur, mp4[..]) == kometa_tv::DemuxStatus.Ok);
    assert(cur.samples.len == 12);
    assert(cur.kf_stride == 1);
    guard cur.keyframes.len == 4 else {
        assert(false);
        return;
    }
    assert(cur.keyframes[0] == 1);
    assert(cur.keyframes[1] == 4);
    assert(cur.keyframes[2] == 7);
    assert(cur.keyframes[3] == 10);

    const TARGETS: i64[13] = [
        -100, 0, 99_999, 100_000, 100_001, 399_999, 400_000, 699_999, 700_000, 999_999, 1_000_000, 1_000_001, 9_999_999,
    ];
    const EXPECT: i64[13] = [0, 0, 0, 1, 1, 1, 4, 4, 7, 7, 10, 10, 10];
    check_seek_pairs(cur, TARGETS[..], EXPECT[..]);

    // Linear fallback path (cur.keyframes.len == 0) must match binary-search path identically.
    cur.keyframes.clear();
    check_seek_pairs(cur, TARGETS[..], EXPECT[..]);

    // Progressive B-frame CTTS out-of-order PTS check (sample 0 kf @33333, sample 1 !kf @0, sample 2 kf @99999).
    var prog_mp4: u8[>..] = [];
    build_progressive_mp4(prog_mp4);
    var pcur = kometa_tv::Mp4VideoCursor { .. };
    assert(kometa_tv::mp4_open_video(pcur, prog_mp4[..]) == kometa_tv::DemuxStatus.Ok);
    const P_TARGETS: i64[7] = [-1, 0, 33_332, 33_333, 99_998, 99_999, 500_000];
    const P_EXPECT:  i64[7] = [0, 0, 0, 0, 0, 2, 2];
    check_seek_pairs(pcur, P_TARGETS[..], P_EXPECT[..]);
}

fn test_mp4_find_seek_sample_synthetic_and_stride() {
    // Single keyframe sample and zero-keyframe fallback cases on synthetic samples.
    var syn = kometa_tv::Mp4VideoCursor { .. };
    syn.samples.push(kometa_tv::VideoPacket {
        data_off: 0, data_len: 4, pts_us: 42_000, dts_us: 42_000, duration_us: 10_000, keyframe: true,
    });
    assert(kometa_tv::mp4_find_seek_sample(syn, 0) == 0);
    assert(kometa_tv::mp4_find_seek_sample(syn, 42_000) == 0);
    assert(kometa_tv::mp4_find_seek_sample(syn, 99_000) == 0);

    syn.samples.clear();
    for i in 4 {
        syn.samples.push(kometa_tv::VideoPacket {
            data_off:    i * 4, data_len: 4, pts_us: (i + 1) * 50_000, dts_us: (i + 1) * 50_000,
            duration_us: 50_000, keyframe: false,
        });
    }
    assert(kometa_tv::mp4_find_seek_sample(syn, 0) == 0);
    assert(kometa_tv::mp4_find_seek_sample(syn, 250_000) == 0);

    // > MP4_KEYFRAME_CAP (4096) all-keyframe stream exercises kf_stride == 2 window scan.
    var empty_kfs: u32[>..] = [];
    var big_mp4:   u8[>..]  = [];
    build_seek_test_mp4(big_mp4, 4200, 1, empty_kfs[..]);
    var bcur = kometa_tv::Mp4VideoCursor { .. };
    assert(kometa_tv::mp4_open_video(bcur, big_mp4[..]) == kometa_tv::DemuxStatus.Ok);
    assert(bcur.samples.len == 4200 && bcur.kf_stride == 2 && bcur.keyframes.len == 2100);
    const B_TARGETS: i64[8] = [-10, 0, 1_000, 1_999, 2_000, 4_198_999, 4_199_000, 9_000_000];
    const B_EXPECT:  i64[8] = [0, 0, 1, 1, 2, 4198, 4199, 4199];
    check_seek_pairs(bcur, B_TARGETS[..], B_EXPECT[..]);
}

fn make_mdhd_lang(out: u8[>..]&, ts: u32, dur: u32, c0: u8, c1: u8, c2: u8) {
    var b: u8[>..] = [];
    push_be32(b, 0);
    push_be32(b, 0);
    push_be32(b, 0);
    push_be32(b, ts);
    push_be32(b, dur);
    let p0: u16 = (c0 - 0x60) as! u16;
    let p1: u16 = (c1 - 0x60) as! u16;
    let p2: u16 = (c2 - 0x60) as! u16;
    push_be16(b, (p0 << 10) | (p1 << 5) | p2);
    push_be16(b, 0);
    push_box(out, "mdhd", b[..]);
}

fn make_single_sample_stbl(
    out:     u8[>..]&,
    stsd_in: const u8[:],
    s_off:   u32,
    s_len:   u32,
    dur:     u32,
) {
    var stbl: u8[>..] = [];
    push_box(stbl, "stsd", stsd_in);
    var stts: u8[>..] = [];
    push_be32(stts, 0);
    push_be32(stts, 1);
    push_be32(stts, 1);
    push_be32(stts, dur);
    push_box(stbl, "stts", stts[..]);
    var stsc: u8[>..] = [];
    push_be32(stsc, 0);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_be32(stsc, 1);
    push_box(stbl, "stsc", stsc[..]);
    var stsz: u8[>..] = [];
    push_be32(stsz, 0);
    push_be32(stsz, 0);
    push_be32(stsz, 1);
    push_be32(stsz, s_len);
    push_box(stbl, "stsz", stsz[..]);
    var stco: u8[>..] = [];
    push_be32(stco, 0);
    push_be32(stco, 1);
    push_be32(stco, s_off);
    push_box(stbl, "stco", stco[..]);
    push_box(out, "stbl", stbl[..]);
}

fn make_simple_trak(
    out:     u8[>..]&,
    tid:     u32,
    hdlr_id: const u8[:],
    ts:      u32,
    stsd_in: const u8[:],
    s_off:   u32,
    s_len:   u32,
    dur:     u32,
    c0:      u8,
    c1:      u8,
    c2:      u8,
) {
    var tkhd: u8[>..] = [];
    for _ in 12 { tkhd.push(0); }
    push_be32(tkhd, tid);
    var hdlr: u8[>..] = [];
    push_be32(hdlr, 0);
    push_be32(hdlr, 0);
    hdlr.append(hdlr_id);
    var minf: u8[>..] = [];
    make_single_sample_stbl(minf, stsd_in, s_off, s_len, dur);
    var mdia: u8[>..] = [];
    make_mdhd_lang(mdia, ts, dur, c0, c1, c2);
    push_box(mdia, "hdlr", hdlr[..]);
    push_box(mdia, "minf", minf[..]);
    var trak: u8[>..] = [];
    push_box(trak, "tkhd", tkhd[..]);
    push_box(trak, "mdia", mdia[..]);
    push_box(out, "trak", trak[..]);
}

fn make_opus_stsd(out: u8[>..]&) {
    var dops: u8[>..] = [];
    dops.push(0); // ver
    dops.push(2); // ch
    push_be16(dops, 312); // pre_skip
    push_be32(dops, 48000);
    push_be16(dops, 0);
    dops.push(0); // map_fam
    var entry: u8[>..] = [];
    for _ in 16 { entry.push(0); }
    push_be16(entry, 2);
    push_be16(entry, 16);
    push_be32(entry, 0);
    push_be16(entry, 48000);
    push_be16(entry, 0);
    push_box(entry, "dOps", dops[..]);
    push_be32(out, 0);
    push_be32(out, 1);
    push_box(out, "Opus", entry[..]);
}

fn make_sub_stsd(out: u8[>..]&, tag: const u8[:]) {
    var entry: u8[>..] = [];
    for _ in 8 { entry.push(0); }
    push_be32(out, 0);
    push_be32(out, 1);
    push_box(out, tag, entry[..]);
}

fn test_mp4_chapters_subs_and_audio_tracks() {
    var mp4:  u8[>..] = [];
    var ftyp: u8[>..] = [];
    ftyp.append("isom");
    push_be32(ftyp, 0);
    push_box(mp4, "ftyp", ftyp[..]);

    let mdat_off = mp4.len;
    var mdat: u8[>..] = [];
    let tx_off = (mdat_off + 8) as! u32;
    push_be16(mdat, 11);
    mdat.append("Hello tx3g!");
    let tx_len: u32 = 13;

    let wv_off = (mdat_off + 8 + mdat.len) as! u32;
    var vttc: u8[>..] = [];
    push_box(vttc, "payl", "<i>Hi</i> wvtt");
    let wv_start = mdat.len;
    push_box(mdat, "vttc", vttc[..]);
    let wv_len = (mdat.len - wv_start) as! u32;

    let aud_off = (mdat_off + 8 + mdat.len) as! u32;
    mdat.append("OPUS");
    let aud_len: u32 = 4;
    push_box(mp4, "mdat", mdat[..]);

    var moov:    u8[>..] = [];
    var stsd_tx: u8[>..] = [];
    make_sub_stsd(stsd_tx, "tx3g");
    make_simple_trak(moov, 2, "sbtl", 1000, stsd_tx[..], tx_off, tx_len, 2500, 'e', 'n', 'g');

    var stsd_wv: u8[>..] = [];
    make_sub_stsd(stsd_wv, "wvtt");
    make_simple_trak(moov, 3, "text", 1000, stsd_wv[..], wv_off, wv_len, 1500, 'j', 'p', 'n');

    var stsd_op: u8[>..] = [];
    make_opus_stsd(stsd_op);
    make_simple_trak(moov, 4, "soun", 48000, stsd_op[..], aud_off, aud_len, 960, 'r', 'u', 's');

    var chpl: u8[>..] = [];
    push_be32(chpl, 0x01000000); // ver=1
    push_be32(chpl, 0);          // reserved
    chpl.push(2);                // count
    push_be64(chpl, 50_000_000); // 5.0s in 100ns units
    chpl.push(6);
    chpl.append("Second");
    push_be64(chpl, 0);
    chpl.push(5);
    chpl.append("First");
    var udta: u8[>..] = [];
    push_box(udta, "chpl", chpl[..]);
    push_box(moov, "udta", udta[..]);
    push_box(mp4, "moov", moov[..]);

    var chs: kometa_tv::MediaChapter[>..] = [];
    assert(kometa_tv::mp4_extract_chapters(mp4[..], chs));
    assert(chs.len == 2);
    assert(chs[0].start_us == 0 && kometa_tv::chapter_title(chs[0]) == "First");
    assert(chs[1].start_us == 5_000_000 && kometa_tv::chapter_title(chs[1]) == "Second");

    var subs: kometa_tv::Mp4SubTrackInfo[>..] = [];
    assert(kometa_tv::mp4_scan_sub_tracks(mp4[..], subs) && subs.len == 2);
    assert(subs[0].track_id == 2 && subs[0].codec == kometa_tv::Mp4SubCodecKind.Tx3g);
    assert(subs[0].lang_len == 3 && subs[0].lang[0..3] == "eng");
    assert(subs[1].track_id == 3 && subs[1].codec == kometa_tv::Mp4SubCodecKind.Wvtt);
    assert(subs[1].lang_len == 3 && subs[1].lang[0..3] == "jpn");

    var cues: kometa_tv::WebmSubCue[>..] = [];
    var pool: u8[>..]                    = [];
    assert(kometa_tv::mp4_extract_sub_cues(mp4[..], 2, cues, pool) && cues.len == 1);
    assert(kometa_tv::slice_range(pool[..], cues[0].text_off, cues[0].text_len) == "Hello tx3g!");
    assert(kometa_tv::mp4_extract_sub_cues(mp4[..], 3, cues, pool) && cues.len == 1);
    assert(kometa_tv::slice_range(pool[..], cues[0].text_off, cues[0].text_len) == "Hi wvtt");

    var auds: kometa_tv::Mp4AudioTrackInfo[>..] = [];
    assert(kometa_tv::mp4_scan_audio_tracks(mp4[..], auds) && auds.len == 1);
    assert(auds[0].track_id == 4 && auds[0].codec == kometa_tv::Mp4AudioCodecKind.Opus);
    assert(auds[0].cfg_len == 19 && auds[0].cfg_bytes[0..8] == "OpusHead");
    assert(auds[0].lang_len == 3 && auds[0].lang[0..3] == "rus");

    var pkts: kometa_tv::VideoPacket[>..] = [];
    var ats:  u32                         = 0;
    assert(kometa_tv::mp4_extract_audio_packets(mp4[..], 4, pkts, ats) && pkts.len == 1 && ats == 48000);
    assert(kometa_tv::slice(pkts[0], mp4[..]) == "OPUS");
}

fn main() {
    test_progressive_mp4_video();
    test_fragmented_mp4_video();
    test_mp4_cursor_plain_struct();
    test_progressive_mp4_streaming_partial_moov_and_mdat();
    test_fmp4_streaming_av1_and_rebase();
    test_mp4_find_seek_sample_boundaries();
    test_mp4_find_seek_sample_synthetic_and_stride();
    test_mp4_chapters_subs_and_audio_tracks();
    print("media mp4 tests ok\n");
}
