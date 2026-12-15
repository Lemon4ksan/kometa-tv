// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_tv;

enum VideoCodec {
    Unknown,
    Vp8,
    Vp9,
    Av1,
    H264,
    Gif,
    Apng,
    Webp,
}

enum DemuxStatus {
    Ok,
    End,
    NeedMoreInput,
    InvalidHeader,
    Corrupted,
}

// Returns true when `st` represents success.
fn ok(st: DemuxStatus) -> bool {
    return st == DemuxStatus.Ok;
}

// Zero-copy coded video frame descriptor referencing bytes in a container buffer.
struct VideoPacket {
    data_off:    i64,
    data_len:    i64,
    pts_us:      i64,
    dts_us:      i64,
    duration_us: i64,
    keyframe:    bool,
}

// Returns `buf[off..off + len]` when in bounds, or an empty slice on invalid bounds.
fn slice_range(buf: const u8[:], off: i64, len: i64) -> const u8[:] {
    guard off >= 0 && off <= buf.len else { return buf[0..0]; }
    let tail = buf[off..];
    guard len >= 0 && len <= tail.len else { return buf[0..0]; }
    return tail[0..len];
}

// Removes up to `drop` leading bytes from `buf` in place and returns the count removed.
fn drop_prefix_bytes(buf: u8[>..]&, drop: i64) -> i64 {
    let n = buf.len;
    guard drop > 0 && n > 0 else { return 0; }
    if drop >= n {
        buf.clear();
        return n;
    }
    let rem = n - drop;
    guard rem > 0 && rem <= n && drop <= n else { return 0; }
    buf[0..rem].move_from(buf[drop..n]);
    buf.resize(rem);
    return drop;
}

// Returns true when `src` starts with a 3-byte or 4-byte Annex-B start code.
fn looks_like_annexb(src: const u8[:]) -> bool {
    if src.len >= 3 && src[0] == 0 && src[1] == 0 && src[2] == 1 { return true; }
    return src.len >= 4 && src[0] == 0 && src[1] == 0 && src[2] == 0 && src[3] == 1;
}

fn find_annexb_start_code(src: const u8[:], from: i64) -> i64, i64 {
    let n = src.len;
    var i = if from >= 0 { from } else { 0 };
    while i >= 0 && i + 2 < n {
        if src[i] == 0 && src[i + 1] == 0 {
            if src[i + 2] == 1 { return i, i + 3; }
            if i + 3 < n && src[i + 2] == 0 && src[i + 3] == 1 { return i, i + 4; }
        }
        i += 1;
    }
    return n, n;
}

fn annexb_next_nal(src: const u8[:], pos: i64&) -> i64, i64, bool {
    var p = pos;
    let n = src.len;
    guard p >= 0 && p <= n else { return 0, 0, false; }
    let _sc, start = find_annexb_start_code(src, p);
    if start >= n {
        pos = n;
        return 0, 0, false;
    }
    let next_sc, _next_start = find_annexb_start_code(src, start);
    var end = next_sc;
    if next_sc < n && start >= 0 && end <= n {
        while end > start && end > 0 && end <= n && src[end - 1] == 0 {
            end -= 1;
        }
    }
    pos = next_sc;
    return start, end - start, end > start;
}

// Extracts the next Annex-B NAL unit packet starting at `pos` (including its start code).
fn next_annexb_pkt(src: const u8[:], pos: i64&, at_eos: bool) -> VideoPacket, DemuxStatus {
    let saved = pos;
    let start, nlen, has = annexb_next_nal(src, pos);
    if !has {
        if at_eos { return VideoPacket { .. }, DemuxStatus.End; }
        pos = if src.len > saved + 3 { src.len - 3 } else { saved };
        return VideoPacket { .. }, DemuxStatus.NeedMoreInput;
    }
    if pos >= src.len && !at_eos {
        pos = saved;
        return VideoPacket { .. }, DemuxStatus.NeedMoreInput;
    }
    var sc_off = start;
    if start >= 4 && start <= src.len && src[start - 4] == 0 {
        sc_off = start - 4;
    } else if start >= 3 {
        sc_off = start - 3;
    }
    return VideoPacket {
        data_off:    sc_off,
        data_len:    start + nlen - sc_off,
        pts_us:      0,
        dts_us:      0,
        duration_us: 0,
        keyframe:    false,
    }, DemuxStatus.Ok;
}

// Returns the payload byte slice referenced by `pkt` inside `src`.
fn slice(pkt: const VideoPacket&, src: const u8[:]) -> const u8[:] {
    return slice_range(src, pkt.data_off, pkt.data_len);
}

// Converts a container timestamp in units of `num / den` seconds to microseconds.
fn ticks_to_us(ticks: u64, num: u32, den: u32) -> i64 {
    guard num > 0 && den > 0 else { return 0; }
    let n64: u64 = num;
    let d64: u64 = den;
    let whole_s = ticks / d64;
    let rem = ticks % d64;
    let rem_scaled = if rem <= 0x0001_0000_0000 / n64 {
        (rem * n64 * 1000000) / d64
    } else {
        ((rem * 1000000) / d64) * n64
    };
    return (whole_s * n64 * 1000000 + rem_scaled) as! i64;
}

const MEDIA_MAX_CHAPTERS: i32 = 64;

// Parsed container chapter marker with start timestamp and UTF-8 title.
struct MediaChapter {
    start_us:  i64    = 0,
    title_len: i32    = 0,
    title:     u8[96] = [0; 96],
}

// Returns the valid UTF-8 title bytes stored on `ch`.
fn chapter_title(ch: const MediaChapter&) -> const u8[:] {
    guard ch.title_len > 0 && ch.title_len <= 96 else { return ch.title[0..0]; }
    return ch.title[0..ch.title_len];
}

// Copies up to 96 UTF-8 bytes from `raw` into `ch.title`.
fn media_set_chapter_title(ch: MediaChapter&, raw: const u8[:]) {
    var n = raw.len;
    if n > 96 { n = 96; }
    ch.title_len = n as! i32;
    for i in n {
        ch.title[i] = raw[i];
    }
}

// Sorts chapters ascending by `start_us` in place.
fn media_sort_chapters(chapters: MediaChapter[>..]&) {
    let n = chapters.len;
    var i: i64 = 1;
    while i < n {
        let key = chapters[i];
        var j = i - 1;
        while j >= 0 && chapters[j].start_us > key.start_us {
            chapters[j + 1] = chapters[j];
            j -= 1;
        }
        chapters[j + 1] = key;
        i += 1;
    }
}
