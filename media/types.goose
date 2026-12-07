// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_tv;

enum VideoCodec {
    Unknown,
    Vp8,
    Vp9,
    Av1,
    H264,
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

// Returns the payload byte slice referenced by `pkt` inside `src`.
fn slice(pkt: const VideoPacket&, src: const u8[:]) -> const u8[:] {
    guard pkt.data_off >= 0 && pkt.data_len >= 0 && pkt.data_off + pkt.data_len <= src.len else {
        return src[0..0];
    }
    return src[pkt.data_off..pkt.data_off + pkt.data_len];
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
