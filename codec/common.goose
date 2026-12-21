// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Shared pure integer and pixel-averaging primitives across video codecs.
namespace kometa_video;

// Clamps signed 32-bit integer `v` to the inclusive range `[lo, hi]`.
checkfree inline fn iclip(v: i32, lo: i32, hi: i32) -> i32 {
    return clamp(v, lo, hi);
}

// Clamps signed 64-bit integer `v` to the inclusive range `[lo, hi]`.
checkfree inline fn iclip64(v: i64, lo: i64, hi: i64) -> i64 {
    return clamp(v, lo, hi);
}

// Returns the absolute value of signed 32-bit integer `v`.
inline fn iabs(v: i32) -> i32 {
    return abs(v);
}

// Returns the absolute value of signed 64-bit integer `v`.
inline fn iabs64(v: i64) -> i64 {
    return abs(v);
}

// Returns the minimum of two signed 32-bit integers.
checkfree inline fn imin(a: i32, b: i32) -> i32 {
    return min(a, b);
}

// Returns the maximum of two signed 32-bit integers.
checkfree inline fn imax(a: i32, b: i32) -> i32 {
    return max(a, b);
}

// Returns the minimum of two signed 64-bit integers.
checkfree inline fn imin64(a: i64, b: i64) -> i64 {
    return min(a, b);
}

// Returns the maximum of two signed 64-bit integers.
checkfree inline fn imax64(a: i64, b: i64) -> i64 {
    return max(a, b);
}

// Computes rounded 2-tap pixel average `(a + b + 1) >> 1`.
checkfree inline fn avg2_u8(a: u8, b: u8) -> u8 {
    let ai: i32 = a;
    let bi: i32 = b;
    return ((ai + bi + 1) >> 1) as! u8;
}

// Computes rounded 3-tap [1, 2, 1] pixel average `(a + 2*b + c + 2) >> 2`.
checkfree inline fn avg3_u8(a: u8, b: u8, c: u8) -> u8 {
    let ai: i32 = a;
    let bi: i32 = b;
    let ci: i32 = c;
    return ((ai + 2 * bi + ci + 2) >> 2) as! u8;
}

// Returns `floor(log2(v))` for `v > 0`, and `0` for `v == 0`.
checkfree inline fn floor_log2_u64(v: u64) -> i64 {
    if v == 0 { return 0; }
    return 63 - clz(v);
}

// Returns the count of trailing zero bits in `v` (`0` when `v == 0`).
checkfree inline fn ctz_u32(v: u32) -> i32 {
    if v == 0 { return 0; }
    return ctz(v) as! i32;
}

// Resizes `buf` to `len` and resets all elements to `val`, reusing matching storage.
fn codec_reset_buf<T>(buf: T[>..]&, len: i64, val: T) {
    if len <= 0 {
        buf.clear();
        return;
    }
    if buf.len == len {
        fill(buf[..], val);
        return;
    }
    buf.clear();
    buf.resize(len, val);
}
