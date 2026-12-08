// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Shared pure integer and pixel-averaging primitives across video codecs.
namespace kometa_video;

// Clamps signed 32-bit integer `v` to the inclusive range `[lo, hi]`.
fn iclip(v: i32, lo: i32, hi: i32) -> i32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

// Clamps signed 64-bit integer `v` to the inclusive range `[lo, hi]`.
fn iclip64(v: i64, lo: i64, hi: i64) -> i64 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

// Returns the absolute value of signed 32-bit integer `v`.
fn iabs(v: i32) -> i32 {
    return if v < 0 { -v } else { v };
}

// Returns the absolute value of signed 64-bit integer `v`.
fn iabs64(v: i64) -> i64 {
    return if v < 0 { -v } else { v };
}

// Returns the minimum of two signed 32-bit integers.
fn imin(a: i32, b: i32) -> i32 {
    return if a < b { a } else { b };
}

// Returns the maximum of two signed 32-bit integers.
fn imax(a: i32, b: i32) -> i32 {
    return if a > b { a } else { b };
}

// Returns the minimum of two signed 64-bit integers.
fn imin64(a: i64, b: i64) -> i64 {
    return if a < b { a } else { b };
}

// Returns the maximum of two signed 64-bit integers.
fn imax64(a: i64, b: i64) -> i64 {
    return if a > b { a } else { b };
}

// Computes rounded 2-tap pixel average `(a + b + 1) >> 1`.
fn avg2_u8(a: u8, b: u8) -> u8 {
    let ai: i32 = a;
    let bi: i32 = b;
    return ((ai + bi + 1) >> 1) as! u8;
}

// Computes rounded 3-tap [1, 2, 1] pixel average `(a + 2*b + c + 2) >> 2`.
fn avg3_u8(a: u8, b: u8, c: u8) -> u8 {
    let ai: i32 = a;
    let bi: i32 = b;
    let ci: i32 = c;
    return ((ai + 2 * bi + ci + 2) >> 2) as! u8;
}

// Returns `floor(log2(v))` for `v > 0`, and `0` for `v == 0`.
fn floor_log2_u64(v: u64) -> i64 {
    var x = v;
    var r: i64 = 0;
    while x > 1 {
        x >>= 1;
        r += 1;
    }
    return r;
}

// Returns the count of trailing zero bits in `v` (`0` when `v == 0`).
fn ctz_u32(v: u32) -> i32 {
    var x = v;
    var n: i32 = 0;
    while x != 0 && (x & 1) == 0 {
        x >>= 1;
        n += 1;
    }
    return n;
}
