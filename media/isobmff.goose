// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_tv;

// ISO BMFF box type constants (big-endian FourCC).
const MP4_BOX_FTYP: u32 = 0x66747970; // "ftyp"
const MP4_BOX_STYP: u32 = 0x73747970; // "styp"
const MP4_BOX_MOOV: u32 = 0x6D6F6F76; // "moov"
const MP4_BOX_MVHD: u32 = 0x6D766864; // "mvhd"
const MP4_BOX_TRAK: u32 = 0x7472616B; // "trak"
const MP4_BOX_TKHD: u32 = 0x746B6864; // "tkhd"
const MP4_BOX_MDIA: u32 = 0x6D646961; // "mdia"
const MP4_BOX_MDHD: u32 = 0x6D646864; // "mdhd"
const MP4_BOX_HDLR: u32 = 0x68646C72; // "hdlr"
const MP4_BOX_MINF: u32 = 0x6D696E66; // "minf"
const MP4_BOX_STBL: u32 = 0x7374626C; // "stbl"
const MP4_BOX_STSD: u32 = 0x73747364; // "stsd"
const MP4_BOX_STTS: u32 = 0x73747473; // "stts"
const MP4_BOX_CTTS: u32 = 0x63747473; // "ctts"
const MP4_BOX_STSC: u32 = 0x73747363; // "stsc"
const MP4_BOX_STSZ: u32 = 0x7374737A; // "stsz"
const MP4_BOX_STCO: u32 = 0x7374636F; // "stco"
const MP4_BOX_CO64: u32 = 0x636F3634; // "co64"
const MP4_BOX_STSS: u32 = 0x73747373; // "stss"
const MP4_BOX_MVEX: u32 = 0x6D766578; // "mvex"
const MP4_BOX_TREX: u32 = 0x74726578; // "trex"
const MP4_BOX_MOOF: u32 = 0x6D6F6F66; // "moof"
const MP4_BOX_MFHD: u32 = 0x6D666864; // "mfhd"
const MP4_BOX_TRAF: u32 = 0x74726166; // "traf"
const MP4_BOX_TFHD: u32 = 0x74666864; // "tfhd"
const MP4_BOX_TFDT: u32 = 0x74666474; // "tfdt"
const MP4_BOX_TRUN: u32 = 0x7472756E; // "trun"
const MP4_BOX_MDAT: u32 = 0x6D646174; // "mdat"
const MP4_BOX_AVC1: u32 = 0x61766331; // "avc1"
const MP4_BOX_AVC3: u32 = 0x61766333; // "avc3"
const MP4_BOX_AVCC: u32 = 0x61766343; // "avcC"
const MP4_BOX_VP08: u32 = 0x76703038; // "vp08"
const MP4_BOX_VP09: u32 = 0x76703039; // "vp09"
const MP4_BOX_VPCC: u32 = 0x76706343; // "vpcC"
const MP4_BOX_AV01: u32 = 0x61763031; // "av01"
const MP4_BOX_AV1C: u32 = 0x61763143; // "av1C"
const MP4_BOX_UDTA: u32 = 0x75647461; // "udta"
const MP4_BOX_CHPL: u32 = 0x6368706C; // "chpl"
const MP4_BOX_MP4A: u32 = 0x6D703461; // "mp4a"
const MP4_BOX_ESDS: u32 = 0x65736473; // "esds"
const MP4_BOX_WAVE: u32 = 0x77617665; // "wave"
const MP4_BOX_OPUS: u32 = 0x4F707573; // "Opus"
const MP4_BOX_DOPS: u32 = 0x644F7073; // "dOps"
const MP4_BOX_FLAC: u32 = 0x664C6143; // "fLaC"
const MP4_BOX_DFLA: u32 = 0x64664C61; // "dfLa"
const MP4_BOX_ALAC: u32 = 0x616C6163; // "alac"
const MP4_BOX_AC3:  u32 = 0x61632D33; // "ac-3"
const MP4_BOX_EC3:  u32 = 0x65632D33; // "ec-3"
const MP4_BOX_TX3G: u32 = 0x74783367; // "tx3g"
const MP4_BOX_WVTT: u32 = 0x77767474; // "wvtt"
const MP4_BOX_VTTC: u32 = 0x76747463; // "vttc"
const MP4_BOX_PAYL: u32 = 0x7061796C; // "payl"

const MP4_HANDLER_VIDE: u32 = 0x76696465; // "vide"
const MP4_HANDLER_SOUN: u32 = 0x736F756E; // "soun"
const MP4_HANDLER_SBTL: u32 = 0x7362746C; // "sbtl"
const MP4_HANDLER_TEXT: u32 = 0x74657874; // "text"

struct Mp4Box {
    box_type:      u32,
    offset:        i64,
    payload_start: i64,
    end:           i64,
}

fn mp4_be_u16(src: const u8[:], off: i64) -> u16 {
    guard off >= 0 && off + 2 <= src.len else { return 0; }
    let b0: u16 = src[off];
    let b1: u16 = src[off + 1];
    return (b0 << 8) | b1;
}

fn mp4_be_u32(src: const u8[:], off: i64) -> u32 {
    guard off >= 0 && off + 4 <= src.len else { return 0; }
    let b0: u32 = src[off];
    let b1: u32 = src[off + 1];
    let b2: u32 = src[off + 2];
    let b3: u32 = src[off + 3];
    return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
}

fn mp4_be_i32(src: const u8[:], off: i64) -> i32 {
    return mp4_be_u32(src, off) as! i32;
}

fn mp4_be_u64(src: const u8[:], off: i64) -> u64 {
    let hi: u64 = mp4_be_u32(src, off);
    let lo: u64 = mp4_be_u32(src, off + 4);
    return (hi << 32) | lo;
}

// Decodes an ISO BMFF box header at `off` within `[0, limit)` using `zero_span` when size32 is 0.
// Returns `(box_type, hdr_sz, box_size, status)`.
fn mp4_decode_box_hdr(
    src:       const u8[:],
    off:       i64,
    limit:     i64,
    zero_span: i64,
) -> u32, i64, i64, DemuxStatus {
    guard off >= 0 && limit >= 0 && limit <= src.len else {
        return 0, 0, 0, DemuxStatus.Corrupted;
    }
    if off >= limit { return 0, 0, 0, DemuxStatus.End; }
    if off + 8 > limit { return 0, 0, 0, DemuxStatus.NeedMoreInput; }

    let size32 = mp4_be_u32(src, off);
    let btype = mp4_be_u32(src, off + 4);
    var hdr_sz:   i64 = 8;
    var box_size: i64 = size32;
    if size32 == 1 {
        if off + 16 > limit { return 0, 0, 0, DemuxStatus.NeedMoreInput; }
        let raw64 = mp4_be_u64(src, off + 8);
        if raw64 > 0x7FFF_FFFF_FFFF_FFFF { return 0, 0, 0, DemuxStatus.Corrupted; }
        box_size = raw64 as! i64;
        hdr_sz = 16;
    } else if size32 == 0 {
        if zero_span < 0 { return 0, 0, 0, DemuxStatus.Corrupted; }
        box_size = zero_span;
    }
    if box_size < hdr_sz { return 0, 0, 0, DemuxStatus.Corrupted; }
    return btype, hdr_sz, box_size, DemuxStatus.Ok;
}

// Peeks a top-level ISO BMFF box header at `off` within `avail` container bytes.
// Returns `(box_type, box_size, need_more_header_bytes, ok)`.
fn peek_mp4_box_hdr(src: const u8[:], off: i64, avail: i64) -> u32, i64, bool, bool {
    if off < 0 { return 0, 0, true, false; }
    let btype, _hdr_sz, bsize, st = mp4_decode_box_hdr(src, off, src.len, avail);
    if st == DemuxStatus.End || st == DemuxStatus.NeedMoreInput {
        return 0, 0, true, false;
    }
    if !st.ok() || avail < 0 || bsize > avail {
        return 0, 0, false, false;
    }
    return btype, bsize, false, true;
}

// Reads a single ISO BMFF box starting at `off` bounded by `limit`.
// Returns `(box, status)` where `DemuxStatus.End` indicates `off >= limit`.
fn mp4_read_box(src: const u8[:], off: i64, limit: i64) -> Mp4Box, DemuxStatus {
    var b = Mp4Box { box_type: 0, offset: off, payload_start: off, end: off };
    guard off >= 0 && limit >= 0 && limit <= src.len else { return b, DemuxStatus.Corrupted; }
    let btype, hdr_sz, bsize, st = mp4_decode_box_hdr(src, off, limit, limit - off);
    if !st.ok() { return b, st; }
    if bsize > limit - off { return b, DemuxStatus.NeedMoreInput; }
    b.box_type = btype;
    b.payload_start = off + hdr_sz;
    b.end = off + bsize;
    return b, DemuxStatus.Ok;
}

// Finds the first child box with FourCC `target_type` inside `[start, limit)`.
fn mp4_find_box(
    src:         const u8[:],
    start:       i64,
    limit:       i64,
    target_type: u32,
) -> Mp4Box, bool {
    var pos = start;
    while pos < limit {
        let bx, st = mp4_read_box(src, pos, limit);
        if !st.ok() { break; }
        if bx.box_type == target_type { return bx, true; }
        if bx.end <= pos { break; }
        pos = bx.end;
    }
    return Mp4Box { box_type: 0, offset: 0, payload_start: 0, end: 0 }, false;
}

// Fast container probe returning true for ISO BMFF `ftyp`, `styp`, or fragment `moof`.
fn mp4_probe(src: const u8[:]) -> bool {
    let bx, st = mp4_read_box(src, 0, src.len);
    if !st.ok() { return false; }
    return bx.box_type == MP4_BOX_FTYP || bx.box_type == MP4_BOX_STYP ||
        bx.box_type == MP4_BOX_MOOV || bx.box_type == MP4_BOX_MOOF;
}

fn mp4_codec_from_sample_entry(entry_type: u32) -> VideoCodec {
    if entry_type == MP4_BOX_AVC1 || entry_type == MP4_BOX_AVC3 { return VideoCodec.H264; }
    if entry_type == MP4_BOX_VP08 { return VideoCodec.Vp8; }
    if entry_type == MP4_BOX_VP09 { return VideoCodec.Vp9; }
    if entry_type == MP4_BOX_AV01 { return VideoCodec.Av1; }
    return VideoCodec.Unknown;
}

fn mp4_cfg_box_for_codec(codec: VideoCodec) -> u32 {
    match codec {
        H264 => { return MP4_BOX_AVCC; },
        Vp8 => { return MP4_BOX_VPCC; },
        Vp9 => { return MP4_BOX_VPCC; },
        Av1 => { return MP4_BOX_AV1C; },
        Gif => { return 0; },
        Apng => { return 0; },
        Webp => { return 0; },
        Unknown => { return 0; },
    }
}
