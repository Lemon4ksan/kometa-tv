// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec deflate tests ok

import std;
import kometa_video from "..";

fn assert_bytes_eq(got: const u8[:], want: const u8[:]) {
    assert(got.len == want.len);
    for i in want.len {
        assert(got[i] == want[i]);
    }
}

fn assert_raw_ok(src: const u8[:], want: const u8[:], max_out: i64) {
    var out: u8[>..] = [];
    assert(kometa_video::ok(kometa_video::inflate_raw(src, out, max_out)));
    assert_bytes_eq(out[..], want);
}

fn assert_raw_err(src: const u8[:], max_out: i64, want_err: kometa_video::VideoError) {
    var out: u8[>..] = [];
    assert(kometa_video::inflate_raw(src, out, max_out) == want_err);
}

fn assert_zlib_ok(src: const u8[:], want: const u8[:], max_out: i64) {
    var out: u8[>..] = [];
    assert(kometa_video::ok(kometa_video::inflate_zlib(src, out, max_out)));
    assert_bytes_eq(out[..], want);
}

fn assert_zlib_err(src: const u8[:], max_out: i64, want_err: kometa_video::VideoError) {
    var out: u8[>..] = [];
    assert(kometa_video::inflate_zlib(src, out, max_out) == want_err);
}

fn test_adler32() {
    var empty: u8[0] = [];
    assert(kometa_video::adler32_sum("") == 1);
    assert(kometa_video::adler32_sum(empty[..]) == 1);
    assert(kometa_video::adler32_sum("a") == 0x00620062);
    assert(kometa_video::adler32_sum("abc") == 0x024d0127);
    assert(kometa_video::adler32_sum("123456789") == 0x091e01de);

    let c1 = kometa_video::adler32_update(1, "1234");
    let c2 = kometa_video::adler32_update(c1, "");
    assert(c2 == c1);
    assert(kometa_video::adler32_update(c2, "56789") == 0x091e01de);

    var step: u32 = 1;
    step = kometa_video::adler32_update(step, "a");
    step = kometa_video::adler32_update(step, "b");
    step = kometa_video::adler32_update(step, "c");
    assert(step == 0x024d0127);

    // >5552 zero-byte run exercises NMAX deferral and 65521 modulo reduction.
    var zeros: u8[>..] = [];
    for _ in 6000 { zeros.push(0); }
    assert(kometa_video::adler32_sum(zeros[..]) == 0x17700001);
    let mid = kometa_video::adler32_sum(zeros[0..5600]);
    assert(mid == 0x15e00001);
    assert(kometa_video::adler32_update(mid, zeros[5600..6000]) == 0x17700001);

    for _ in 64000 { zeros.push(0); }
    assert(kometa_video::adler32_sum(zeros[..]) == 0x117f0001);
}

fn test_inflate_raw_stored() {
    const STORED_EMPTY: u8[5] = [0x01, 0x00, 0x00, 0xFF, 0xFF];
    assert_raw_ok(STORED_EMPTY[..], "", 16);

    const STORED_HELLO: u8[10] = [
        0x01, 0x05, 0x00, 0xFA, 0xFF, 0x68, 0x65, 0x6C, 0x6C, 0x6F,
    ];
    assert_raw_ok(STORED_HELLO[..], "hello", 5);
    assert_raw_err(STORED_HELLO[..], 4, kometa_video::VideoError.BufferTooSmall);

    // Multi-block stored: "ABC" (BFINAL=0) + "DE" (BFINAL=1)
    const STORED_MULTI: u8[15] = [
        0x00, 0x03, 0x00, 0xFC, 0xFF, 0x41, 0x42, 0x43,
        0x01, 0x02, 0x00, 0xFD, 0xFF, 0x44, 0x45,
    ];
    var out: u8[>..] = [];
    assert(kometa_video::ok(kometa_video::inflate_raw(STORED_HELLO[..], out, 16)));
    out.clear();
    assert(kometa_video::ok(kometa_video::inflate_raw(STORED_MULTI[..], out, 16)));
    assert_bytes_eq(out[..], "ABCDE");

    // LEN != ~NLEN, truncated stored block, reserved BTYPE=3, and empty raw input
    const BAD_NLEN:     u8[8] = [0x01, 0x03, 0x00, 0x00, 0x00, 0x41, 0x42, 0x43];
    const TRUNC_STORED: u8[7] = [0x01, 0x05, 0x00, 0xFA, 0xFF, 0x68, 0x65];
    const BAD_BTYPE3:   u8[1] = [0x07];
    var empty: u8[0] = [];
    assert_raw_err(BAD_NLEN[..], 16, kometa_video::VideoError.CorruptedBitstream);
    assert_raw_err(TRUNC_STORED[..], 16, kometa_video::VideoError.CorruptedBitstream);
    assert_raw_err(BAD_BTYPE3[..], 16, kometa_video::VideoError.CorruptedBitstream);
    assert_raw_err(empty[..], 16, kometa_video::VideoError.CorruptedBitstream);
}

fn test_inflate_raw_fixed() {
    // Fixed Huffman (BTYPE=1): 'X', 'Y', match(len=4, dist=1) -> "YYYY", 'Z', EOB
    const FIXED_REPEAT: u8[6] = [0x8B, 0x88, 0x04, 0x81, 0x28, 0x00];
    assert_raw_ok(FIXED_REPEAT[..], "XYYYYYZ", 7);
    assert_raw_err(FIXED_REPEAT[..], 6, kometa_video::VideoError.BufferTooSmall);
    assert_raw_err(FIXED_REPEAT[..], 3, kometa_video::VideoError.BufferTooSmall);

    // 9-bit literals (0x90, 0xFF) + length/distance extra bits (len=11, dist=5)
    const FIX_EXTRA: u8[11] = [0x9B, 0xF0, 0xDF, 0xD1, 0xC9, 0xD9, 0xC5, 0x15, 0x89, 0x00, 0x00];
    const WANT_EXTRA: u8[18] = [
        0x90, 0xFF, 0x41, 0x42, 0x43, 0x44, 0x45, 0x41, 0x42,
        0x43, 0x44, 0x45, 0x41, 0x42, 0x43, 0x44, 0x45, 0x41,
    ];
    assert_raw_ok(FIX_EXTRA[..], WANT_EXTRA[..], 18);

    // Non-final fixed block ("hi") followed by final stored block ("!")
    const MIXED_FIX_STORED: u8[9] = [0xCA, 0xC8, 0x04, 0x04, 0x01, 0x00, 0xFE, 0xFF, 0x21];
    assert_raw_ok(MIXED_FIX_STORED[..], "hi!", 16);

    // Invalid distances: dist > out.len ('X' + match(dist=2)) and unused dist code 30
    const BAD_DIST_BACK: u8[4] = [0x8B, 0x00, 0x42, 0x00];
    const BAD_DIST_CODE: u8[4] = [0x8B, 0x00, 0x3E, 0x00];
    assert_raw_err(BAD_DIST_BACK[..], 16, kometa_video::VideoError.CorruptedBitstream);
    assert_raw_err(BAD_DIST_CODE[..], 16, kometa_video::VideoError.CorruptedBitstream);
}

fn test_inflate_raw_dynamic() {
    // Dynamic Huffman (BTYPE=2) exercising RLE code lengths 16, 17, and 18 -> "ABCDABCDDDDD"
    const DYN_RLE: u8[20] = [
        0x15, 0xC3, 0x37, 0x01, 0x00, 0x00, 0x00, 0xC2, 0x30, 0x6D,
        0x8C, 0xDF, 0xBF, 0x9C, 0x42, 0x0A, 0x72, 0xFA, 0x77, 0x00,
    ];
    assert_raw_ok(DYN_RLE[..], "ABCDABCDDDDD", 12);
    assert_raw_err(DYN_RLE[..], 11, kometa_video::VideoError.BufferTooSmall);
    assert_raw_err(DYN_RLE[0..10], 16, kometa_video::VideoError.CorruptedBitstream);
}

fn test_inflate_zlib() {
    const Z_EMPTY:   u8[11] = [0x78, 0x9C, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01];
    const Z_MIN_WIN: u8[11] = [0x08, 0x1D, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01];
    const Z_HELLO: u8[16] = [
        0x78, 0x9C, 0x01, 0x05, 0x00, 0xFA, 0xFF, 0x68,
        0x65, 0x6C, 0x6C, 0x6F, 0x06, 0x2C, 0x02, 0x15,
    ];
    const Z_DYN: u8[26] = [
        0x78, 0x9C, 0x15, 0xC3, 0x37, 0x01, 0x00, 0x00, 0x00, 0xC2, 0x30, 0x6D, 0x8C,
        0xDF, 0xBF, 0x9C, 0x42, 0x0A, 0x72, 0xFA, 0x77, 0x00, 0x14, 0x54, 0x03, 0x25,
    ];
    assert_zlib_ok(Z_EMPTY[..], "", 16);
    assert_zlib_ok(Z_MIN_WIN[..], "", 16);
    assert_zlib_ok(Z_HELLO[..], "hello", 5);
    assert_zlib_ok(Z_DYN[..], "ABCDABCDDDDD", 12);
    assert_zlib_err(Z_HELLO[..], 4, kometa_video::VideoError.BufferTooSmall);

    // InvalidHeader: bad CM (9), CINFO > 7 (8), FCHECK fail, FDICT set (valid FCHECK), len < 6
    const H_BAD_CM:     u8[11] = [0x79, 0x18, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01];
    const H_BAD_CINFO:  u8[11] = [0x88, 0x1C, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01];
    const H_BAD_FCHECK: u8[11] = [0x78, 0x9D, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01];
    const H_FDICT_SET:  u8[11] = [0x78, 0x20, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01];
    assert_zlib_err(H_BAD_CM[..], 16, kometa_video::VideoError.InvalidHeader);
    assert_zlib_err(H_BAD_CINFO[..], 16, kometa_video::VideoError.InvalidHeader);
    assert_zlib_err(H_BAD_FCHECK[..], 16, kometa_video::VideoError.InvalidHeader);
    assert_zlib_err(H_FDICT_SET[..], 16, kometa_video::VideoError.InvalidHeader);
    assert_zlib_err(Z_EMPTY[0..5], 16, kometa_video::VideoError.InvalidHeader);
    assert_zlib_err(Z_EMPTY[0..0], 16, kometa_video::VideoError.InvalidHeader);

    // CorruptedBitstream: Adler-32 mismatch, truncated trailer, and trailing byte
    const Z_BAD_ADLER: u8[16] = [
        0x78, 0x9C, 0x01, 0x05, 0x00, 0xFA, 0xFF, 0x68,
        0x65, 0x6C, 0x6C, 0x6F, 0x06, 0x2C, 0x02, 0x14,
    ];
    const Z_TRAILING: u8[12] = [
        0x78, 0x9C, 0x01, 0x00, 0x00, 0xFF, 0xFF, 0x00, 0x00, 0x00, 0x01, 0x00,
    ];
    assert_zlib_err(Z_BAD_ADLER[..], 16, kometa_video::VideoError.CorruptedBitstream);
    assert_zlib_err(Z_HELLO[0..14], 16, kometa_video::VideoError.CorruptedBitstream);
    assert_zlib_err(Z_TRAILING[..], 16, kometa_video::VideoError.CorruptedBitstream);
}

fn main() {
    test_adler32();
    test_inflate_raw_stored();
    test_inflate_raw_fixed();
    test_inflate_raw_dynamic();
    test_inflate_zlib();
    print("codec deflate tests ok\n");
}
