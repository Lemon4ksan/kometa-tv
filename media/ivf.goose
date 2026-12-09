// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_tv;

const IVF_HEADER_MIN_BYTES: i64 = 32;
const IVF_FRAME_HDR_BYTES:  i64 = 12;

// Parsed IVF container header metadata.
struct IvfInfo {
    codec:        VideoCodec,
    fourcc:       u8[4],
    width:        u16,
    height:       u16,
    timebase_den: u32,
    timebase_num: u32,
    frame_count:  u32,
    header_bytes: i64,
}

// Cursor iterating coded video frames inside an IVF buffer.
struct IvfCursor {
    info: IvfInfo,
    pos:  i64,
}

fn read_u16_le(src: const u8[:], off: i64) -> u16 {
    guard off >= 0 && off + 2 <= src.len else { return 0; }
    let b0: u16 = src[off];
    let b1: u16 = src[off + 1];
    return b0 | (b1 << 8);
}

fn read_u32_le(src: const u8[:], off: i64) -> u32 {
    guard off >= 0 && off + 4 <= src.len else { return 0; }
    let b0: u32 = src[off];
    let b1: u32 = src[off + 1];
    let b2: u32 = src[off + 2];
    let b3: u32 = src[off + 3];
    return b0 | (b1 << 8) | (b2 << 16) | (b3 << 24);
}

fn read_u64_le(src: const u8[:], off: i64) -> u64 {
    guard off >= 0 && off + 8 <= src.len else { return 0; }
    let lo: u64 = read_u32_le(src, off);
    let hi: u64 = read_u32_le(src, off + 4);
    return lo | (hi << 32);
}

fn ivf_codec_from_fourcc(src: const u8[:]) -> VideoCodec {
    guard src.len >= 4 else { return VideoCodec.Unknown; }
    let cc = src[0..4];
    if cc == "VP80" { return VideoCodec.Vp8; }
    if cc == "VP90" { return VideoCodec.Vp9; }
    if cc == "AV01" { return VideoCodec.Av1; }
    if cc == "AVC1" || cc == "H264" { return VideoCodec.H264; }
    return VideoCodec.Unknown;
}

// Fast magic probe returning true when `src` starts with the `"DKIF"` IVF signature.
fn ivf_probe(src: const u8[:]) -> bool {
    return src.len >= 4 && src[0..4] == "DKIF";
}

// Parses the 32-byte IVF header from `src`.
fn ivf_parse_header(src: const u8[:]) -> IvfInfo, DemuxStatus {
    var info = IvfInfo { .. };
    guard src.len >= IVF_HEADER_MIN_BYTES else { return info, DemuxStatus.NeedMoreInput; }
    guard src[0..4] == "DKIF" else { return info, DemuxStatus.InvalidHeader; }

    let version = read_u16_le(src, 4);
    let hdr_len: i64 = read_u16_le(src, 6);
    guard version == 0 && hdr_len >= IVF_HEADER_MIN_BYTES && hdr_len <= src.len else {
        return info, DemuxStatus.InvalidHeader;
    }

    let width = read_u16_le(src, 12);
    let height = read_u16_le(src, 14);
    guard width > 0 && height > 0 else { return info, DemuxStatus.InvalidHeader; }

    info.codec = ivf_codec_from_fourcc(src[8..12]);
    info.fourcc = [src[8], src[9], src[10], src[11]];
    info.width = width;
    info.height = height;
    info.timebase_den = read_u32_le(src, 16);
    info.timebase_num = read_u32_le(src, 20);
    info.frame_count = read_u32_le(src, 24);
    info.header_bytes = hdr_len;
    return info, DemuxStatus.Ok;
}

// Opens an IVF frame cursor positioned at the first frame after the header.
fn ivf_open(src: const u8[:]) -> IvfCursor, DemuxStatus {
    let info, st = ivf_parse_header(src);
    var cur = IvfCursor { info: info, pos: info.header_bytes };
    return cur, st;
}

// Shifts cursor offset backward after dropping `drop` consumed bytes from the front of the buffer.
fn rebase(cur: IvfCursor&, drop: i64) {
    guard drop > 0 else { return; }
    cur.pos -= drop;
    if cur.pos < 0 { cur.pos = 0; }
}

fn ivf_av1_read_leb128(src: const u8[:], pos: i64&) -> i64, bool {
    var p = pos;
    var val = 0 as u64;
    for i in 8 {
        guard p >= 0 && p < src.len else { return 0, false; }
        let b = src[p];
        p += 1;
        val |= ((b & 0x7F) as u64) << ((i * 7) as! u32);
        if (b & 0x80) == 0 {
            guard val <= 0x7FFF_FFFF else { return 0, false; }
            pos = p;
            return val as! i64, true;
        }
    }
    return 0, false;
}

fn ivf_av1_next_obu(payload: const u8[:], pos: i64&) -> i32, i64, i64, bool {
    var p = pos;
    guard p >= 0 && p < payload.len else { return 0, 0, 0, false; }
    let b0 = payload[p];
    p += 1;
    guard (b0 & 0x80) == 0 else { return 0, 0, 0, false; }
    let obu_type: i32 = (b0 >> 3) & 0x0F;
    if (b0 & 0x04) != 0 {
        guard p < payload.len else { return 0, 0, 0, false; }
        p += 1;
    }
    var obu_end = payload.len;
    if (b0 & 0x02) != 0 {
        let sz, ok_sz = ivf_av1_read_leb128(payload, p);
        guard ok_sz && sz >= 0 && sz <= payload.len - p else { return 0, 0, 0, false; }
        obu_end = p + sz;
    }
    let pay_start = p;
    pos = obu_end;
    return obu_type, pay_start, obu_end, true;
}

fn ivf_detect_vp9_keyframe(payload: const u8[:]) -> bool {
    guard payload.len > 0 else { return false; }
    let b0 = payload[0];
    guard (b0 & 0xC0) == 0x80 else { return false; }
    // Profile 3 inserts 1 reserved bit before show_existing_frame and frame_type.
    if (b0 & 0x30) == 0x30 {
        return (b0 & 0x06) == 0;
    }
    return (b0 & 0x0C) == 0;
}

fn ivf_av1_check_obu(obu_type: i32, b: u8, reduced_still: bool&) -> bool {
    if obu_type == 1 {
        reduced_still = (b & 0x08) != 0;
        return false;
    }
    guard obu_type == 3 || obu_type == 6 else { return false; }
    if reduced_still { return true; }
    return (b & 0x80) == 0 && ((b >> 5) & 0x03) == 0;
}

fn ivf_detect_av1_keyframe(payload: const u8[:]) -> bool {
    var pos: i64 = 0;
    let end = payload.len;
    var reduced_still = false;
    while pos < end {
        let obu_type, p_start, p_end, ok = ivf_av1_next_obu(payload, pos);
        guard ok && p_start >= 0 && p_start <= p_end && p_end <= end else { return false; }
        if p_start < p_end && ivf_av1_check_obu(obu_type, payload[p_start], reduced_still) {
            return true;
        }
    }
    return false;
}

// Best-effort bitstream keyframe detection without importing codec decoders (H.264 in IVF returns false).
fn ivf_detect_keyframe(codec: VideoCodec, payload: const u8[:]) -> bool {
    guard payload.len > 0 else { return false; }
    if codec == VideoCodec.Vp8 {
        // RFC 6386 Section 9.1: bit 0 of frame tag is 0 for keyframes, 1 for interframes.
        return (payload[0] & 1) == 0;
    }
    if codec == VideoCodec.Vp9 { return ivf_detect_vp9_keyframe(payload); }
    if codec == VideoCodec.Av1 { return ivf_detect_av1_keyframe(payload); }
    return false;
}

// Reads the next coded video packet from `src` and advances `cur`.
fn next(cur: IvfCursor&, src: const u8[:]) -> VideoPacket, DemuxStatus {
    var pkt = VideoPacket { .. };
    let pos = cur.pos;
    if pos >= src.len { return pkt, DemuxStatus.End; }
    guard pos >= 0 && pos + IVF_FRAME_HDR_BYTES <= src.len else {
        return pkt, DemuxStatus.NeedMoreInput;
    }

    let frame_size: i64 = read_u32_le(src, pos);
    let pts_ticks = read_u64_le(src, pos + 4);
    let payload_off = pos + IVF_FRAME_HDR_BYTES;
    let pay = slice_range(src, payload_off, frame_size);
    guard frame_size >= 0 && pay.len == frame_size else {
        return pkt, DemuxStatus.NeedMoreInput;
    }

    let pts_us = ticks_to_us(pts_ticks, cur.info.timebase_num, cur.info.timebase_den);
    pkt.data_off = payload_off;
    pkt.data_len = frame_size;
    pkt.pts_us = pts_us;
    pkt.dts_us = pts_us;
    pkt.duration_us = ticks_to_us(1, cur.info.timebase_num, cur.info.timebase_den);
    pkt.keyframe = ivf_detect_keyframe(cur.info.codec, pay);
    cur.pos = payload_off + frame_size;
    return pkt, DemuxStatus.Ok;
}
