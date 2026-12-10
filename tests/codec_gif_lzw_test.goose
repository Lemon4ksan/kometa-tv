// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec gif lzw tests ok

import std;
import kometa_video from "..";

// Reference GIF variable-width LSB-first LZW encoder strictly for test vector generation.
root struct RefGifLzwEncoder {
    min_code_size: i32,
    clear_code:    i32,
    eoi_code:      i32,
    code_bits:     i32,
    next_code:     i32,
    bit_buf:       u32,
    bit_count:     i32,
    hash_keys:     i32[8192],
    hash_vals:     i16[8192],
    out:           u8[>..],
}

fn ref_enc_clear_table(e: RefGifLzwEncoder&) {
    for i in 8192 {
        e.hash_keys[i] = -1;
        e.hash_vals[i] = 0;
    }
    e.code_bits = e.min_code_size + 1;
    e.next_code = e.eoi_code + 1;
}

fn ref_enc_init(e: RefGifLzwEncoder&, min_code_size: i32) {
    e.min_code_size = min_code_size;
    e.clear_code = 1 << min_code_size;
    e.eoi_code = e.clear_code + 1;
    e.bit_buf = 0;
    e.bit_count = 0;
    e.out.clear();
    ref_enc_clear_table(e);
}

fn ref_enc_write_code(e: RefGifLzwEncoder&, code: i32) {
    let c_u32: u32 = code as! u32;
    e.bit_buf |= c_u32 << e.bit_count;
    e.bit_count += e.code_bits;
    while e.bit_count >= 8 {
        e.out.push((e.bit_buf & 0xFF) as! u8);
        e.bit_buf >>= 8;
        e.bit_count -= 8;
    }
}

fn ref_enc_flush(e: RefGifLzwEncoder&) {
    if e.bit_count > 0 {
        e.out.push((e.bit_buf & 0xFF) as! u8);
        e.bit_buf = 0;
        e.bit_count = 0;
    }
}

fn ref_enc_lookup(e: const RefGifLzwEncoder&, key: i32) -> i32, i32 {
    let uk: u32 = key as! u32;
    var slot: i32 = (((uk * 2654435761) >> 19) & 8191) as! i32;
    for _ in 8192 {
        let s = slot & 8191;
        let k = e.hash_keys[s];
        if k == key {
            let v: i32 = e.hash_vals[s];
            return v, s;
        }
        if k < 0 { return -1, s; }
        slot = (slot + 1) & 8191;
    }
    return -1, 0;
}

fn ref_enc_encode_chunk(
    e:            RefGifLzwEncoder&,
    pixels:       const u8[:],
    emit_leading: bool,
    emit_eoi:     bool,
) {
    if emit_leading {
        ref_enc_write_code(e, e.clear_code);
        ref_enc_clear_table(e);
    }
    if pixels.len == 0 {
        if emit_eoi {
            ref_enc_write_code(e, e.eoi_code);
            ref_enc_flush(e);
        }
        return;
    }
    var cur: i32 = pixels[0];
    for i in 1..pixels.len {
        let px:  i32 = pixels[i];
        let key: i32 = (cur << 8) | px;
        let found, slot = ref_enc_lookup(e, key);
        if found >= 0 {
            cur = found;
        } else {
            ref_enc_write_code(e, cur);
            if e.next_code < 4096 {
                let s = slot & 8191;
                e.hash_keys[s] = key;
                e.hash_vals[s] = e.next_code as! i16;
                e.next_code += 1;
                if e.next_code > (1 << e.code_bits) && e.code_bits < 12 {
                    e.code_bits += 1;
                }
            }
            cur = px;
        }
    }
    ref_enc_write_code(e, cur);
    if emit_eoi {
        ref_enc_write_code(e, e.eoi_code);
        ref_enc_flush(e);
    }
}

fn assert_eq_bytes(got: const u8[:], want: const u8[:]) {
    assert(got.len == want.len);
    for i in got.len {
        assert(got[i] == want[i]);
    }
}

fn test_subblocks() {
    var out: u8[>..] = [];

    // Empty sub-block stream (immediate 0x00 terminator)
    const EMPTY_SB: u8[1] = [0x00];
    var pos: i64 = 0;
    assert(kometa_video::gif_read_subblocks(EMPTY_SB[..], pos, out));
    assert(pos == 1 && out.len == 0);

    // Multi-block assembly (255 + 37 + 0) followed by trailer 0x3B
    var stream:   u8[>..] = [];
    var expected: u8[>..] = [];
    stream.push(255);
    for i in 255 {
        let b: u8 = ((i * 7 + 3) & 0xFF) as! u8;
        stream.push(b);
        expected.push(b);
    }
    stream.push(37);
    for i in 37 {
        let b: u8 = ((i * 13 + 9) & 0xFF) as! u8;
        stream.push(b);
        expected.push(b);
    }
    stream.push(0x00);
    stream.push(0x3B);

    pos = 0;
    out.clear();
    assert(kometa_video::gif_read_subblocks(stream[..], pos, out));
    assert(pos == 295); // 1 + 255 + 1 + 37 + 1
    assert_eq_bytes(out[..], expected[..]);

    // Appends to existing buffer
    const TAIL_SB: u8[4] = [2, 0xAA, 0xBB, 0x00];
    pos = 0;
    out.clear();
    out.push(0x99);
    assert(kometa_video::gif_read_subblocks(TAIL_SB[..], pos, out));
    assert(pos == 4);
    const WANT_APPEND: u8[3] = [0x99, 0xAA, 0xBB];
    assert_eq_bytes(out[..], WANT_APPEND[..]);

    // Truncated sub-block errors
    var empty_src: u8[0] = [];
    pos = 0;
    out.clear();
    assert(!kometa_video::gif_read_subblocks(empty_src[..], pos, out));

    const TRUNC_MID: u8[3] = [5, 1, 2];
    pos = 0;
    out.clear();
    assert(!kometa_video::gif_read_subblocks(TRUNC_MID[..], pos, out));

    const TRUNC_NO_TERM: u8[3] = [2, 1, 2];
    pos = 0;
    out.clear();
    assert(!kometa_video::gif_read_subblocks(TRUNC_NO_TERM[..], pos, out));
}

fn test_lzw_solids_and_kwkwk() {
    var out: u8[>..] = [];

    // 16x1 solid zeros at min_code_size=8 (verified against ffmpeg GIF encoder)
    const FFMPEG_SOLID16: u8[10] = [0, 1, 8, 28, 72, 176, 32, 128, 128, 0];
    assert(kometa_video::ok(kometa_video::gif_lzw_decode(8, FFMPEG_SOLID16[..], out, 16)));
    assert(out.len == 16);
    for i in 16 { assert(out[i] == 0); }

    // Solid runs [1,1,1,2,2,2] at min_code_size=2 (exercises KwKwK on 6==next_code and 7==next_code)
    const SOLID_RUNS:      u8[3] = [140, 133, 5];
    const WANT_SOLID_RUNS: u8[6] = [1, 1, 1, 2, 2, 2];
    assert(kometa_video::ok(kometa_video::gif_lzw_decode(2, SOLID_RUNS[..], out, 6)));
    assert_eq_bytes(out[..], WANT_SOLID_RUNS[..]);

    // KwKwK repeat `abababa` ([1,2,1,2,1,2,1]) crossing 3->4 bit transition at code 8 == next_code
    const KWKWK_AB:   u8[3] = [140, 140, 5];
    const WANT_KWKWK: u8[7] = [1, 2, 1, 2, 1, 2, 1];
    assert(kometa_video::ok(kometa_video::gif_lzw_decode(2, KWKWK_AB[..], out, 7)));
    assert_eq_bytes(out[..], WANT_KWKWK[..]);

    // Immediate clear + EOI produces 0 pixels even with max_pixels == 0
    const EMPTY_EOI: u8[1] = [44];
    assert(kometa_video::ok(kometa_video::gif_lzw_decode(2, EMPTY_EOI[..], out, 0)));
    assert(out.len == 0);
}

fn test_lzw_clears_and_width_ramp() {
    var out: u8[>..] = [];

    // Implicit clear (stream starts directly with root codes 1, 2, 6, EOI)
    const IMPLICIT:  u8[2] = [145, 11];
    const WANT_IMPL: u8[4] = [1, 2, 1, 2];
    assert(kometa_video::ok(kometa_video::gif_lzw_decode(2, IMPLICIT[..], out, 16)));
    assert_eq_bytes(out[..], WANT_IMPL[..]);

    // Repeated leading clear codes + mid-stream 4-bit clear code resetting back to 3 bits
    const MID_CLEAR: u8[4] = [100, 100, 218, 10];
    const WANT_MID:  u8[6] = [1, 2, 1, 2, 3, 3];
    assert(kometa_video::ok(kometa_video::gif_lzw_decode(2, MID_CLEAR[..], out, 16)));
    assert_eq_bytes(out[..], WANT_MID[..]);

    // Width ramp 3 -> 4 -> 5 bits, decoding newly added 5-bit code 16 and 4-bit code 15
    const RAMP_3_4_5: u8[8]  = [68, 52, 32, 48, 49, 18, 224, 43];
    const WANT_RAMP:  u8[16] = [0, 1, 2, 3, 0, 2, 0, 3, 1, 3, 2, 1, 2, 1, 3, 2];
    assert(kometa_video::ok(kometa_video::gif_lzw_decode(2, RAMP_3_4_5[..], out, 32)));
    assert_eq_bytes(out[..], WANT_RAMP[..]);
}

fn test_lzw_frozen_4096_and_subsequent_clear() {
    var enc = RefGifLzwEncoder { .. };

    // Case A: min_code_size=2 fills all 4096 slots, stays frozen at 12 bits, then clears in 12 bits
    var pixels2: u8[>..] = [];
    var rng:     u32     = 0x9E3779B9;
    for _ in 25000 {
        rng = rng * 1664525 + 1013904223;
        pixels2.push(((rng >> 28) & 3) as! u8);
    }

    ref_enc_init(enc, 2);
    ref_enc_encode_chunk(enc, pixels2[0..24000], true, false);
    assert(enc.next_code == 4096 && enc.code_bits == 12);
    ref_enc_encode_chunk(enc, pixels2[24000..25000], true, true);

    // Wrap in GIF sub-blocks (255 + ... + 0) and assemble via gif_read_subblocks
    var sb_stream: u8[>..] = [];
    var i:         i64     = 0;
    while i < enc.out.len {
        let take = if enc.out.len - i > 255 { 255 } else { enc.out.len - i };
        sb_stream.push(take as! u8);
        sb_stream.append(enc.out[i..(i + take)]);
        i += take;
    }
    sb_stream.push(0x00);

    var pos:       i64     = 0;
    var assembled: u8[>..] = [];
    assert(kometa_video::gif_read_subblocks(sb_stream[..], pos, assembled));
    assert(pos == sb_stream.len);
    assert_eq_bytes(assembled[..], enc.out[..]);

    var decoded: u8[>..] = [];
    assert(kometa_video::ok(kometa_video::gif_lzw_decode(2, assembled[..], decoded, 25000)));
    assert_eq_bytes(decoded[..], pixels2[..]);

    // Case B: min_code_size=8 fills 4096 slots (258..4095), stays frozen, then clears in 12 bits
    var pixels8: u8[>..] = [];
    for _ in 8500 {
        rng = rng * 1664525 + 1013904223;
        pixels8.push((rng >> 24) as! u8);
    }
    ref_enc_init(enc, 8);
    ref_enc_encode_chunk(enc, pixels8[0..8000], true, false);
    assert(enc.next_code == 4096 && enc.code_bits == 12);
    ref_enc_encode_chunk(enc, pixels8[8000..8500], true, true);

    assert(kometa_video::ok(kometa_video::gif_lzw_decode(8, enc.out[..], decoded, 8500)));
    assert_eq_bytes(decoded[..], pixels8[..]);
}

fn test_lzw_errors() {
    var out: u8[>..] = [];
    const SOLID: u8[3] = [140, 133, 5];

    // Invalid min_code_size
    assert(kometa_video::gif_lzw_decode(1, SOLID[..], out, 10) == kometa_video::VideoError.InvalidHeader);
    assert(kometa_video::gif_lzw_decode(9, SOLID[..], out, 10) == kometa_video::VideoError.InvalidHeader);
    assert(kometa_video::gif_lzw_decode(-1, SOLID[..], out, 10) == kometa_video::VideoError.InvalidHeader);

    // Invalid max_pixels
    assert(kometa_video::gif_lzw_decode(2, SOLID[..], out, -1) == kometa_video::VideoError.InvalidDimensions);

    // max_pixels budget overflow
    assert(kometa_video::gif_lzw_decode(2, SOLID[..], out, 5) == kometa_video::VideoError.BufferTooSmall);
    assert(kometa_video::gif_lzw_decode(2, SOLID[..], out, 0) == kometa_video::VideoError.BufferTooSmall);

    // Corrupted code > next_code (clear(4), 1, 7, EOI -> next_code is 6)
    const CORRUPT_GT: u8[2] = [204, 11];
    assert(kometa_video::gif_lzw_decode(2, CORRUPT_GT[..], out, 16) == kometa_video::VideoError.CorruptedBitstream);

    // Corrupted KwKwK with prev_code == -1 (clear(4), 6, EOI)
    const CORRUPT_NO_PREV: u8[2] = [116, 1];
    assert(kometa_video::gif_lzw_decode(2, CORRUPT_NO_PREV[..], out, 16) == kometa_video::VideoError.CorruptedBitstream);

    // Truncated stream before EOI
    var empty: u8[0] = [];
    assert(kometa_video::gif_lzw_decode(2, empty[..], out, 16) == kometa_video::VideoError.CorruptedBitstream);
    const NO_EOI: u8[1] = [0x04];
    assert(kometa_video::gif_lzw_decode(2, NO_EOI[..], out, 16) == kometa_video::VideoError.CorruptedBitstream);
}

fn check_deinterlace_height(w: i64, h: i64, out: u8[>..]&) {
    const STARTS: i64[4] = [0, 4, 2, 1];
    const STEPS:  i64[4] = [8, 8, 4, 2];

    var src: u8[>..] = [];
    for p in 4 {
        var y = STARTS[p];
        while y < h {
            for x in w {
                src.push(((y * 17 + x * 3 + 1) & 0xFF) as! u8);
            }
            y += STEPS[p];
        }
    }
    assert(src.len == w * h);
    assert(kometa_video::ok(kometa_video::gif_deinterlace(src[..], w, h, out)));
    assert(out.len == w * h);
    for y in h {
        for x in w {
            let want: u8 = ((y * 17 + x * 3 + 1) & 0xFF) as! u8;
            assert(out[y * w + x] == want);
        }
    }
}

fn test_deinterlace() {
    var out: u8[>..] = [];
    check_deinterlace_height(7, 1, out);
    check_deinterlace_height(5, 5, out);
    check_deinterlace_height(4, 9, out);
    check_deinterlace_height(3, 17, out);
    // Reusing already-sized output buffer at the same dimensions
    check_deinterlace_height(3, 17, out);

    // Validation errors
    const BUF4: u8[4] = [1, 2, 3, 4];
    assert(kometa_video::gif_deinterlace(BUF4[..], 0, 2, out) == kometa_video::VideoError.InvalidDimensions);
    assert(kometa_video::gif_deinterlace(BUF4[..], 2, 0, out) == kometa_video::VideoError.InvalidDimensions);
    assert(kometa_video::gif_deinterlace(BUF4[..], 16385, 1, out) == kometa_video::VideoError.InvalidDimensions);
    assert(kometa_video::gif_deinterlace(BUF4[..], 3, 2, out) == kometa_video::VideoError.BufferTooSmall);
}

fn main() {
    test_subblocks();
    test_lzw_solids_and_kwkwk();
    test_lzw_clears_and_width_ramp();
    test_lzw_frozen_4096_and_subsequent_clear();
    test_lzw_errors();
    test_deinterlace();
    print("codec gif lzw tests ok\n");
}
