// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 cabac tests ok

import std;
import kometa_video from "..";

struct TestCabacEnc {
    low:        u32     = 0,
    range:      u32     = 510,
    out_bits:   i32     = 0,
    first_flag: bool    = true,
    buf:        u32     = 0,
    buf_bits:   i32     = 0,
    state:      u8[436] = [0; 436],
    mps:        u8[436] = [0; 436],
}

fn enc_put_bit(e: TestCabacEnc&, dst: u8[>..]&, bit: u32) {
    if e.first_flag {
        e.first_flag = false;
        return;
    }
    e.buf = (e.buf << 1) | (bit & 1);
    e.buf_bits += 1;
    if e.buf_bits == 8 {
        dst.push((e.buf & 0xFF) as! u8);
        e.buf = 0;
        e.buf_bits = 0;
    }
}

fn enc_put_with_outstanding(e: TestCabacEnc&, dst: u8[>..]&, bit: u32) {
    enc_put_bit(e, dst, bit);
    while e.out_bits > 0 {
        enc_put_bit(e, dst, 1 - (bit & 1));
        e.out_bits -= 1;
    }
}

fn enc_renorm(e: TestCabacEnc&, dst: u8[>..]&) {
    while e.range < 256 {
        if e.low < 256 {
            enc_put_with_outstanding(e, dst, 0);
        } else if e.low >= 512 {
            e.low -= 512;
            enc_put_with_outstanding(e, dst, 1);
        } else {
            e.low -= 256;
            e.out_bits += 1;
        }
        e.range <<= 1;
        e.low <<= 1;
    }
}

fn enc_bin(e: TestCabacEnc&, dst: u8[>..]&, ctx_idx: i64, bin: i32) {
    let st = e.state[ctx_idx] as! i64;
    let mps:       i32 = e.mps[ctx_idx];
    let q_range:   i64 = (e.range >> 6) & 3;
    let range_lps: u32 = kometa_video::H264_CABAC_RANGE_LPS[st * 4 + q_range];
    e.range -= range_lps;
    if bin != mps {
        e.low += e.range;
        e.range = range_lps;
        if st == 0 { e.mps[ctx_idx] = (1 - mps) as! u8; }
        e.state[ctx_idx] = kometa_video::H264_CABAC_TRANS_LPS[st];
    } else {
        e.state[ctx_idx] = kometa_video::H264_CABAC_TRANS_MPS[st];
    }
    enc_renorm(e, dst);
}

fn enc_bypass(e: TestCabacEnc&, dst: u8[>..]&, bin: i32) {
    e.low <<= 1;
    if bin != 0 { e.low += e.range; }
    if e.low >= 1024 {
        enc_put_with_outstanding(e, dst, 1);
        e.low -= 1024;
    } else if e.low < 512 {
        enc_put_with_outstanding(e, dst, 0);
    } else {
        e.low -= 512;
        e.out_bits += 1;
    }
}

fn enc_term(e: TestCabacEnc&, dst: u8[>..]&, bin: i32) {
    e.range -= 2;
    if bin != 0 {
        e.low += e.range;
        e.range = 2;
        enc_renorm(e, dst);
        enc_put_with_outstanding(e, dst, (e.low >> 9) & 1);
        enc_put_bit(e, dst, (e.low >> 8) & 1);
        enc_put_bit(e, dst, 1);
        while e.buf_bits != 0 { enc_put_bit(e, dst, 0); }
        return;
    }
    enc_renorm(e, dst);
}

fn enc_init(e: TestCabacEnc&, slice_type: i32, idc: i32, qp: i32) {
    var dec = kometa_video::H264Cabac {};
    kometa_video::h264_cabac_init_contexts(dec, slice_type, idc, qp);
    for i in kometa_video::H264_CABAC_NUM_CTX {
        e.state[i] = dec.state[i];
        e.mps[i] = dec.mps[i];
    }
}

fn enc_mvd(e: TestCabacEnc&, dst: u8[>..]&, comp: i64, val: i32) {
    let base: i64 = if comp == 0 { 40 } else { 47 };
    if val == 0 {
        enc_bin(e, dst, base, 0);
        return;
    }
    let mag = if val < 0 { -val } else { val };
    let u = if mag < 9 { mag } else { 9 };
    enc_bin(e, dst, base, 1);
    for m in 1..u {
        let off = 3 + (if m < 4 { m - 1 } else { 3 });
        enc_bin(e, dst, base + off, 1);
    }
    if mag < 9 {
        let off = 3 + (if u < 4 { u - 1 } else { 3 });
        enc_bin(e, dst, base + off, 0);
    } else {
        var suf = mag - 9;
        var k: i32 = 3;
        while suf >= (1 << (k as! u32)) {
            enc_bypass(e, dst, 1);
            suf -= 1 << (k as! u32);
            k += 1;
        }
        enc_bypass(e, dst, 0);
        var bit_i = k - 1;
        while bit_i >= 0 {
            enc_bypass(e, dst, (suf >> (bit_i as! u32)) & 1);
            bit_i -= 1;
        }
    }
    enc_bypass(e, dst, if val < 0 { 1 } else { 0 });
}

fn test_context_init() {
    var c = kometa_video::H264Cabac {};
    kometa_video::h264_cabac_init_contexts(c, kometa_video::H264_SLICE_I, 0, 26);
    // ctxIdx 0: m=20, n=-15, qp=26 -> ((20*26)>>4)-15 = 32-15 = 17 -> state=63-17=46, mps=0
    assert(c.state[0] == 46 && c.mps[0] == 0);
    // ctxIdx 6: m=-28, n=127, qp=26 -> ((-728)>>4)+127 = -46+127 = 81 -> state=81-64=17, mps=1
    assert(c.state[6] == 17 && c.mps[6] == 1);

    kometa_video::h264_cabac_init_contexts(c, kometa_video::H264_SLICE_P, 2, 0);
    // ctxIdx 11: pb2 m=29, n=16, qp=0 -> pre=16 -> state=47, mps=0
    assert(c.state[11] == 47 && c.mps[11] == 0);

    // ctxIdx 399 (transform_size_8x8_flag): I m=31, n=21, qp=23 -> ((31*23)>>4)+21 = 44+21 = 65 -> state=1, mps=1
    kometa_video::h264_cabac_init_contexts(c, kometa_video::H264_SLICE_I, 0, 23);
    assert(c.state[399] == 1 && c.mps[399] == 1);
}

fn test_cabac_roundtrip() {
    var e = TestCabacEnc {};
    enc_init(e, kometa_video::H264_SLICE_P, 0, 22);
    var rbsp: u8[>..] = [];

    enc_bin(e, rbsp, 11, 0);
    enc_bin(e, rbsp, 12, 1);
    enc_bin(e, rbsp, 69, 1);
    enc_bin(e, rbsp, 69, 0);
    enc_bin(e, rbsp, 69, 1); // FL LSB-first: 0b101 = 5
    enc_mvd(e, rbsp, 0, 0);
    enc_mvd(e, rbsp, 0, 5);
    enc_mvd(e, rbsp, 1, -27);
    enc_term(e, rbsp, 0);
    enc_term(e, rbsp, 1);

    var dec = kometa_video::H264Cabac {};
    assert(kometa_video::h264_cabac_init(dec, rbsp[..], 0, kometa_video::H264_SLICE_P, 0, 22));
    assert(!kometa_video::h264_cabac_dec_mb_skip(dec, rbsp[..], false, 0, 0));
    assert(kometa_video::h264_cabac_dec_mb_skip(dec, rbsp[..], false, 1, 0));
    assert(kometa_video::h264_cabac_dec_i4_rem(dec, rbsp[..]) == 5);
    assert(kometa_video::h264_cabac_dec_mvd_comp(dec, rbsp[..], 0, 0) == 0);
    assert(kometa_video::h264_cabac_dec_mvd_comp(dec, rbsp[..], 0, 0) == 5);
    assert(kometa_video::h264_cabac_dec_mvd_comp(dec, rbsp[..], 1, 0) == -27);
    assert(kometa_video::h264_cabac_dec_term(dec, rbsp[..]) == 0);
    assert(kometa_video::h264_cabac_dec_term(dec, rbsp[..]) == 1);
    assert(!dec.overread);
}

fn main() {
    test_context_init();
    test_cabac_roundtrip();
    print("codec h264 cabac tests ok\n");
}
