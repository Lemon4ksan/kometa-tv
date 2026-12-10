// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp8l tests ok

import std;
import kometa_video from "..";

// Minimal LSB-first VP8L bitstream writer used strictly for test vector construction.
root struct Vp8lWriter {
    out:  u8[>..] = [],
    buf:  u32     = 0,
    bits: i32     = 0,
}

fn put_bits(w: Vp8lWriter&, val: u32, n: i32) {
    if n <= 0 { return; }
    let one:  u32 = 1;
    let mask: u32 = (one << n) - one;
    w.buf |= (val & mask) << w.bits;
    w.bits += n;
    while w.bits >= 8 {
        w.out.push((w.buf & 0xFF) as! u8);
        w.buf >>= 8;
        w.bits -= 8;
    }
}

fn flush_bits(w: Vp8lWriter&) {
    if w.bits > 0 {
        w.out.push((w.buf & 0xFF) as! u8);
        w.buf = 0;
        w.bits = 0;
    }
}

fn put_vp8l_hdr(w: Vp8lWriter&, width: i32, height: i32, alpha_used: u32) {
    put_bits(w, 0x2F, 8);
    put_bits(w, (width - 1) as! u32, 14);
    put_bits(w, (height - 1) as! u32, 14);
    put_bits(w, alpha_used, 1);
    put_bits(w, 0, 3);
}

fn put_simple1(w: Vp8lWriter&, sym: u32) {
    put_bits(w, 1, 1);
    put_bits(w, 0, 1);
    if sym <= 1 {
        put_bits(w, 0, 1);
        put_bits(w, sym, 1);
    } else {
        put_bits(w, 1, 1);
        put_bits(w, sym, 8);
    }
}

// Requires s0 < s1 so bit 0 selects s0 and bit 1 selects s1 in vp8l_read_simple_huff.
fn put_simple2(w: Vp8lWriter&, s0: u32, s1: u32) {
    put_bits(w, 1, 1);
    put_bits(w, 1, 1);
    if s0 <= 1 {
        put_bits(w, 0, 1);
        put_bits(w, s0, 1);
    } else {
        put_bits(w, 1, 1);
        put_bits(w, s0, 8);
    }
    put_bits(w, s1, 8);
}

fn put_simple_rgba(w: Vp8lWriter&, g: u32, r: u32, b: u32, a: u32) {
    put_simple1(w, g);
    put_simple1(w, r);
    put_simple1(w, b);
    put_simple1(w, a);
    put_simple1(w, 0);
}

fn put_cl_zeros(w: Vp8lWriter&, gap_in: i32) {
    var gap = gap_in;
    while gap > 0 {
        if gap >= 11 {
            let take = if gap > 138 { 138 } else { gap };
            put_bits(w, 7, 3);
            put_bits(w, (take - 11) as! u32, 7);
            gap -= take;
        } else if gap >= 3 {
            let take = if gap > 10 { 10 } else { gap };
            put_bits(w, 3, 3);
            put_bits(w, (take - 3) as! u32, 3);
            gap -= take;
        } else {
            put_bits(w, 0, 2);
            gap -= 1;
        }
    }
}

fn count_cl_zeros(gap_in: i32) -> i32 {
    var gap = gap_in;
    var tok: i32 = 0;
    while gap > 0 {
        if gap >= 11 {
            let take = if gap > 138 { 138 } else { gap };
            gap -= take;
            tok += 1;
        } else if gap >= 3 {
            let take = if gap > 10 { 10 } else { gap };
            gap -= take;
            tok += 1;
        } else {
            gap -= 1;
            tok += 1;
        }
    }
    return tok;
}

// Encodes sorted symbol list with code lengths 1 or 2 using cl alphabet {0, 1, 2, 17, 18}.
fn put_normal_huff(w: Vp8lWriter&, syms: const i32[:], lens: const i32[:]) {
    put_bits(w, 0, 1);
    put_bits(w, 1, 4);
    put_bits(w, 3, 3);
    put_bits(w, 3, 3);
    put_bits(w, 2, 3);
    put_bits(w, 2, 3);
    put_bits(w, 2, 3);
    var tok_cnt: i32 = 0;
    var p0:      i32 = 0;
    for i in syms.len {
        tok_cnt += count_cl_zeros(syms[i] - p0) + 1;
        p0 = syms[i] + 1;
    }
    put_bits(w, 1, 1);
    put_bits(w, 5, 3);
    put_bits(w, (tok_cnt - 2) as! u32, 12);
    var prev: i32 = 0;
    for i in syms.len {
        let s = syms[i];
        put_cl_zeros(w, s - prev);
        if lens[i] == 1 {
            put_bits(w, 2, 2);
        } else {
            put_bits(w, 1, 2);
        }
        prev = s + 1;
    }
}

fn assert_eq_bytes(got: const u8[:], want: const u8[:]) {
    assert(got.len == want.len);
    for i in got.len {
        assert(got[i] == want[i]);
    }
}

fn test_simple_1x1() {
    var w = Vp8lWriter { .. };
    put_vp8l_hdr(w, 1, 1, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_simple_rgba(w, 0x34, 0x12, 0x56, 0x80);
    flush_bits(w);

    var out: u8[>..] = [];
    var dw:  i64     = 0;
    var dh:  i64     = 0;
    assert(kometa_video::ok(kometa_video::vp8l_decode_rgba(w.out[..], out, dw, dh)));
    assert(dw == 1 && dh == 1);
    const WANT: u8[4] = [0x12, 0x34, 0x56, 0x80];
    assert_eq_bytes(out[..], WANT[..]);
}

fn test_simple_4x4() {
    var w = Vp8lWriter { .. };
    put_vp8l_hdr(w, 4, 4, 0);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_simple2(w, 10, 200);
    put_simple2(w, 20, 150);
    put_simple2(w, 30, 220);
    put_simple1(w, 255);
    put_simple1(w, 0);
    for i in 16 {
        put_bits(w, (i & 1) as! u32, 1);
        put_bits(w, ((i >> 1) & 1) as! u32, 1);
        put_bits(w, ((i >> 2) & 1) as! u32, 1);
    }
    flush_bits(w);

    var out: u8[>..] = [];
    var dw:  i64     = 0;
    var dh:  i64     = 0;
    assert(kometa_video::ok(kometa_video::vp8l_decode_rgba(w.out[..], out, dw, dh)));
    assert(dw == 4 && dh == 4 && out.len == 64);
    for i in 16 {
        let base = i * 4;
        let wg: u8 = if (i & 1) == 0 { 10 } else { 200 };
        let wr: u8 = if ((i >> 1) & 1) == 0 { 20 } else { 150 };
        let wb: u8 = if ((i >> 2) & 1) == 0 { 30 } else { 220 };
        assert(out[base] == wr && out[base + 1] == wg && out[base + 2] == wb && out[base + 3] == 255);
    }
}

fn test_sg_and_palette() {
    var w = Vp8lWriter { .. };
    put_vp8l_hdr(w, 8, 2, 1);
    // Transform 0: Subtract Green (2)
    put_bits(w, 1, 1);
    put_bits(w, 2, 2);
    // Transform 1: Color Indexing (3), 2-color palette (wb=3)
    put_bits(w, 1, 1);
    put_bits(w, 3, 2);
    put_bits(w, 1, 8);
    put_bits(w, 0, 1);
    put_simple2(w, 20, 30);
    put_simple2(w, 10, 30);
    put_simple1(w, 30);
    put_simple2(w, 0, 255);
    put_simple1(w, 0);
    put_bits(w, 0, 1); put_bits(w, 0, 1); put_bits(w, 1, 1);
    put_bits(w, 1, 1); put_bits(w, 1, 1); put_bits(w, 0, 1);
    // End transforms, no cache, no meta
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    // Coded 1x2 packed image: row0 G=0xB4 (180), row1 G=0x59 (89)
    put_simple2(w, 89, 180);
    put_simple1(w, 0);
    put_simple1(w, 0);
    put_simple1(w, 255);
    put_simple1(w, 0);
    put_bits(w, 1, 1);
    put_bits(w, 0, 1);
    flush_bits(w);

    var out: u8[>..] = [];
    var dw:  i64     = 0;
    var dh:  i64     = 0;
    assert(kometa_video::ok(kometa_video::vp8l_decode_rgba(w.out[..], out, dw, dh)));
    assert(dw == 8 && dh == 2 && out.len == 64);
    for y in 2 {
        let bits = if y == 0 { 0xB4 } else { 0x59 };
        for x in 8 {
            let idx = (bits >> x) & 1;
            let p = (y * 8 + x) * 4;
            let wr: u8 = if idx == 0 { 30 } else { 90 };
            let wg: u8 = if idx == 0 { 20 } else { 50 };
            let wb: u8 = if idx == 0 { 50 } else { 110 };
            assert(out[p] == wr && out[p + 1] == wg && out[p + 2] == wb && out[p + 3] == 255);
        }
    }
}

fn test_pred_and_color() {
    var w = Vp8lWriter { .. };
    put_vp8l_hdr(w, 12, 2, 1);
    // Transform 0: Predictor (0), bits=2 (4x4 tiles -> 3x1 subimage with modes 0, 1, 2)
    put_bits(w, 1, 1);
    put_bits(w, 0, 2);
    put_bits(w, 0, 3);
    put_bits(w, 0, 1);
    const PRED_SYMS: i32[3] = [0, 1, 2];
    const PRED_LENS: i32[3] = [1, 2, 2];
    put_normal_huff(w, PRED_SYMS[..], PRED_LENS[..]);
    put_simple1(w, 0);
    put_simple1(w, 0);
    put_simple1(w, 255);
    put_simple1(w, 0);
    put_bits(w, 0, 1);
    put_bits(w, 1, 2);
    put_bits(w, 3, 2);
    // Transform 1: Color (1), bits=2 (3x1 subimage, m=(r2b=16, g2b=-32=224, g2r=32))
    put_bits(w, 1, 1);
    put_bits(w, 1, 2);
    put_bits(w, 0, 3);
    put_bits(w, 0, 1);
    put_simple_rgba(w, 224, 16, 32, 255);
    // End transforms, no cache, no meta
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    // Coded 12x2 residuals: res0=(A=0,R=10,G=20,B=30), res1=(A=0,R=5,G=220,B=40)
    put_simple2(w, 20, 220);
    put_simple2(w, 5, 10);
    put_simple2(w, 30, 40);
    put_simple1(w, 0);
    put_simple1(w, 0);
    for y in 2 {
        for x in 12 {
            if ((x + y) & 1) == 0 {
                put_bits(w, 0, 1);
                put_bits(w, 1, 1);
                put_bits(w, 0, 1);
            } else {
                put_bits(w, 1, 1);
                put_bits(w, 0, 1);
                put_bits(w, 1, 1);
            }
        }
    }
    flush_bits(w);

    var out: u8[>..] = [];
    var dw:  i64     = 0;
    var dh:  i64     = 0;
    assert(kometa_video::ok(kometa_video::vp8l_decode_rgba(w.out[..], out, dw, dh)));
    assert(dw == 12 && dh == 2);
    const WANT: u8[96] = [
        30, 20, 25, 255, 255, 240, 85, 255, 29, 4, 110, 255, 254, 224, 170, 255,
        28, 244, 195, 255, 253, 208, 255, 255, 27, 228, 24, 255, 252, 192, 84, 255,
        26, 212, 109, 255, 251, 176, 169, 255, 25, 196, 194, 255, 250, 160, 254, 255,
        255, 240, 85, 255, 30, 20, 25, 255, 225, 220, 60, 255, 30, 20, 25, 255,
        255, 240, 85, 255, 29, 4, 110, 255, 254, 224, 170, 255, 28, 244, 195, 255,
        251, 176, 169, 255, 25, 196, 194, 255, 250, 160, 254, 255, 24, 180, 23, 255,
    ];
    assert_eq_bytes(out[..], WANT[..]);
}

fn test_lz77_and_cache() {
    var w = Vp8lWriter { .. };
    put_vp8l_hdr(w, 6, 3, 1);
    put_bits(w, 0, 1);
    put_bits(w, 1, 1);
    put_bits(w, 4, 4); // cache_bits=4 -> cache_sz=16
    put_bits(w, 0, 1);
    // P0=(100,10,50,255)=0xFF640A32 -> hash=(0x1e35a7bd*argb)>>28 = 12 -> green sym 292
    const LZ_SYMS: i32[4] = [10, 20, 260, 292];
    const LZ_LENS: i32[4] = [2, 2, 2, 2];
    put_normal_huff(w, LZ_SYMS[..], LZ_LENS[..]);
    put_simple2(w, 100, 200);
    put_simple2(w, 50, 60);
    put_simple1(w, 255);
    put_simple2(w, 0, 5);
    // Row 0: P0, P1, cache[12], P1, cache[12], P1
    put_bits(w, 0, 2); put_bits(w, 0, 1); put_bits(w, 0, 1);
    put_bits(w, 2, 2); put_bits(w, 1, 1); put_bits(w, 1, 1);
    put_bits(w, 3, 2);
    put_bits(w, 2, 2); put_bits(w, 1, 1); put_bits(w, 1, 1);
    put_bits(w, 3, 2);
    put_bits(w, 2, 2); put_bits(w, 1, 1); put_bits(w, 1, 1);
    // Row 1: len=6 (sym 260 + extra 1), dist_code=1 (sym 0 -> dx=0,dy=1 -> dist=6)
    put_bits(w, 1, 2); put_bits(w, 1, 1); put_bits(w, 0, 1);
    // Row 2: len=6 (sym 260 + extra 1), dist_code=8 (sym 5 + extra 1 -> dx=-1,dy=2 -> dist=11)
    put_bits(w, 1, 2); put_bits(w, 1, 1); put_bits(w, 1, 1); put_bits(w, 1, 1);
    flush_bits(w);

    var out: u8[>..] = [];
    var dw:  i64     = 0;
    var dh:  i64     = 0;
    assert(kometa_video::ok(kometa_video::vp8l_decode_rgba(w.out[..], out, dw, dh)));
    assert(dw == 6 && dh == 3 && out.len == 72);
    for y in 3 {
        let shift: i64 = if y == 2 { 1 } else { 0 };
        for x in 6 {
            let p = (y * 6 + x) * 4;
            let is_p1 = ((x + shift) & 1) == 1;
            let wr: u8 = if is_p1 { 200 } else { 100 };
            let wg: u8 = if is_p1 { 20 } else { 10 };
            let wb: u8 = if is_p1 { 60 } else { 50 };
            assert(out[p] == wr && out[p + 1] == wg && out[p + 2] == wb && out[p + 3] == 255);
        }
    }
}

fn test_alph_chunk() {
    const WANT3: u8[9]  = [100, 10, 200, 20, 250, 5, 220, 15, 240];
    const RAW0:  u8[10] = [0x00, 100, 10, 200, 20, 250, 5, 220, 15, 240];
    const RAW1:  u8[10] = [0x04, 100, 166, 190, 176, 230, 11, 200, 51, 225];
    const RAW2:  u8[10] = [0x08, 100, 166, 190, 176, 240, 61, 200, 21, 235];
    const RAW3:  u8[10] = [0x0C, 100, 166, 190, 176, 250, 6, 200, 16, 240];

    var out: u8[>..] = [];
    assert(kometa_video::ok(kometa_video::webp_decode_alph_chunk(RAW0[..], 3, 3, out)));
    assert_eq_bytes(out[..], WANT3[..]);
    assert(kometa_video::ok(kometa_video::webp_decode_alph_chunk(RAW1[..], 3, 3, out)));
    assert_eq_bytes(out[..], WANT3[..]);
    assert(kometa_video::ok(kometa_video::webp_decode_alph_chunk(RAW2[..], 3, 3, out)));
    assert_eq_bytes(out[..], WANT3[..]);
    assert(kometa_video::ok(kometa_video::webp_decode_alph_chunk(RAW3[..], 3, 3, out)));
    assert_eq_bytes(out[..], WANT3[..]);

    // comp=1 (headerless VP8L) + filt=3 (gradient) on 2x2 target [50, 200, 10, 160]
    var w = Vp8lWriter { .. };
    put_bits(w, 0x0D, 8);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    const ASYMS: i32[4] = [0, 50, 150, 216];
    const ALENS: i32[4] = [2, 2, 2, 2];
    put_normal_huff(w, ASYMS[..], ALENS[..]);
    put_simple1(w, 0);
    put_simple1(w, 0);
    put_simple1(w, 255);
    put_simple1(w, 0);
    put_bits(w, 2, 2);
    put_bits(w, 1, 2);
    put_bits(w, 3, 2);
    put_bits(w, 0, 2);
    flush_bits(w);

    const WANT_RES2: u8[4] = [50, 150, 216, 0];
    assert(kometa_video::ok(kometa_video::vp8l_decode_alpha_stream(w.out[1..w.out.len], 2, 2, out)));
    assert_eq_bytes(out[..], WANT_RES2[..]);

    const WANT2: u8[4] = [50, 200, 10, 160];
    assert(kometa_video::ok(kometa_video::webp_decode_alph_chunk(w.out[..], 2, 2, out)));
    assert_eq_bytes(out[..], WANT2[..]);
}

fn test_errors() {
    var out: u8[>..] = [];
    var dw:  i64     = 0;
    var dh:  i64     = 0;

    const SHORT_HDR: u8[4] = [0x2F, 0, 0, 0];
    assert(kometa_video::vp8l_decode_rgba(SHORT_HDR[..], out, dw, dh) == kometa_video::VideoError.InvalidHeader);

    const BAD_SIG: u8[5] = [0x30, 0, 0, 0, 0];
    assert(kometa_video::vp8l_decode_rgba(BAD_SIG[..], out, dw, dh) == kometa_video::VideoError.InvalidHeader);

    const BAD_VER: u8[5] = [0x2F, 0, 0, 0, 0x20];
    assert(kometa_video::vp8l_decode_rgba(BAD_VER[..], out, dw, dh) == kometa_video::VideoError.InvalidHeader);

    const TRUNC_HDR: u8[5] = [0x2F, 0, 0, 0, 0];
    assert(kometa_video::vp8l_decode_rgba(TRUNC_HDR[..], out, dw, dh) == kometa_video::VideoError.CorruptedBitstream);

    // Truncated mid-bitstream from valid 1x1 VP8L stream
    var w = Vp8lWriter { .. };
    put_vp8l_hdr(w, 1, 1, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_simple_rgba(w, 10, 20, 30, 255);
    flush_bits(w);
    assert(kometa_video::vp8l_decode_rgba(w.out[0..(w.out.len - 1)], out, dw, dh) == kometa_video::VideoError.CorruptedBitstream);

    var empty: u8[0] = [];
    assert(kometa_video::webp_decode_alph_chunk(empty[..], 1, 1, out) == kometa_video::VideoError.InvalidHeader);
    const TRUNC_ALPH: u8[3] = [0x00, 1, 2];
    assert(kometa_video::webp_decode_alph_chunk(TRUNC_ALPH[..], 2, 2, out) == kometa_video::VideoError.CorruptedBitstream);
    const BAD_COMP: u8[2] = [0x02, 1];
    assert(kometa_video::webp_decode_alph_chunk(BAD_COMP[..], 1, 1, out) == kometa_video::VideoError.UnsupportedFormat);
}

fn test_normal_huff_max_sym_repeat() {
    var w = Vp8lWriter { .. };
    put_vp8l_hdr(w, 2, 1, 0);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_bits(w, 0, 1);
    put_bits(w, 1, 4);
    put_bits(w, 3, 3);
    put_bits(w, 3, 3);
    put_bits(w, 2, 3);
    put_bits(w, 2, 3);
    put_bits(w, 2, 3);
    put_bits(w, 1, 1);
    put_bits(w, 0, 3);
    put_bits(w, 2, 2); // max_sym = 4 tokens (< highest symbol index 11!)
    // cl[0]=2(00->0), cl[1]=2(01->2), cl[2]=2(10->1), cl[17]=3(110->3), cl[18]=3(111->7)
    put_bits(w, 1, 2); // token 1: sym 2 (len 2 for code 0)
    put_bits(w, 3, 3); // token 2: sym 17 repeat 0s for codes 1..9
    put_bits(w, 6, 3);
    put_bits(w, 2, 2); // token 3: sym 1 (len 1 for code 10)
    put_bits(w, 1, 2); // token 4: sym 2 (len 2 for code 11)
    put_simple1(w, 50);
    put_simple1(w, 60);
    put_simple1(w, 255);
    put_simple1(w, 0);
    put_bits(w, 0, 1); // green=10
    put_bits(w, 3, 2); // green=11
    flush_bits(w);

    var out: u8[>..] = [];
    var dw:  i64     = 0;
    var dh:  i64     = 0;
    assert(kometa_video::ok(kometa_video::vp8l_decode_rgba(w.out[..], out, dw, dh)));
    assert(dw == 2 && dh == 1);
    const WANT: u8[8] = [50, 10, 60, 255, 50, 11, 60, 255];
    assert_eq_bytes(out[..], WANT[..]);
}

fn main() {
    test_simple_1x1();
    test_simple_4x4();
    test_sg_and_palette();
    test_pred_and_color();
    test_lz77_and_cache();
    test_alph_chunk();
    test_errors();
    test_normal_huff_max_sym_repeat();
    print("codec vp8l tests ok\n");
}
