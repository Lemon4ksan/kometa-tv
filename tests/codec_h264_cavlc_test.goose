// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 cavlc tests ok

import std;
import kometa_video from "..";

fn pack_bits(bits_str: const u8[:]) -> u8[>..] {
    var out: u8[>..] = [];
    var acc: u32     = 0;
    var cnt: i32     = 0;
    for ch in bits_str {
        if ch == '0' || ch == '1' {
            acc = (acc << 1) | (if ch == '1' { 1 } else { 0 });
            cnt += 1;
            if cnt == 8 {
                out.push((acc & 0xFF) as! u8);
                acc = 0;
                cnt = 0;
            }
        }
    }
    if cnt > 0 {
        out.push(((acc << (8 - cnt)) & 0xFF) as! u8);
    }
    return out;
}

fn test_zero_coeff_blocks_and_nc8() {
    // nC in 0..1: '1' -> TotalCoeff=0
    let b0 = pack_bits("1");
    var br = kometa_video::H264BitReader { bit_pos: 0, stop_bit_pos: 0, overread: false };
    kometa_video::h264_br_init(br, b0[..]);
    var scan: i16[16] = [9; 16];
    var tc:   i32     = -1;
    assert(kometa_video::h264_read_cavlc_block(br, b0[..], 0, 16, scan[..], tc));
    assert(tc == 0);
    for i in 16 { assert(scan[i] == 0); }

    // nC == -1 (chroma DC 2x2): '01' -> TotalCoeff=0
    let bm1 = pack_bits("01");
    kometa_video::h264_br_init(br, bm1[..]);
    assert(kometa_video::h264_read_cavlc_block(br, bm1[..], -1, 4, scan[..], tc));
    assert(tc == 0);

    // nC >= 8 (6-bit FLC): '000011' -> (0, 0)
    let b8z = pack_bits("000011");
    kometa_video::h264_br_init(br, b8z[..]);
    assert(kometa_video::h264_read_cavlc_block(br, b8z[..], 8, 16, scan[..], tc));
    assert(tc == 0);
}

fn test_itu_doc_example_cavlc_decode() {
    // Hand-verified example: block scan = [0, 3, 0, 1, -1, 0..]
    // nC = 0 -> TC=3, T1=2 -> coeff_token = 0000101 (7 bits)
    // T1 signs: pos4=-1 ('1'), pos3=+1 ('0')
    // non-T1 level: +3 (since T1 < 3, levelCode is incremented by 2, so +3 -> lvl_val +3 -> even levelCode 4 -> minus 2 = 2 -> prefix='001', suffix=0)
    // total_zeros (TC=3, max=16, tz=2) -> '110'
    // zerosLeft=2: run[0] (-1 at pos4) = 0 -> '1'; zerosLeft=2: run[1] (+1 at pos3) = 1 -> '01'; last run[2] = 1 inferred
    let rbsp = pack_bits("0000101 1 0 001 110 1 01");
    var br = kometa_video::H264BitReader { bit_pos: 0, stop_bit_pos: 0, overread: false };
    kometa_video::h264_br_init(br, rbsp[..]);
    var scan: i16[16] = [0; 16];
    var tc:   i32     = 0;
    assert(kometa_video::h264_read_cavlc_block(br, rbsp[..], 0, 16, scan[..], tc));
    assert(tc == 3);
    assert(scan[0] == 0);
    assert(scan[1] == 3);
    assert(scan[2] == 0);
    assert(scan[3] == 1);
    assert(scan[4] == -1);
    for i in 5..16 { assert(scan[i] == 0); }
}

fn test_chroma_dc_2x2_and_large_levels() {
    // Chroma DC nC=-1: block = [5, 0, -1, 0] -> TC=2, T1=1 -> '000110'
    // T1 sign (-1) = '1'
    // non-T1 level = +5, T1<3 so levelCode for 5 is (5*2 - 2) - 2 = 6 -> prefix=6 ('0000001')
    // total_zeros (2x2, TC=2, tz=1) = '01'
    // zerosLeft=1: run_before(-1 at pos2) = 1 -> '0'
    let rbsp = pack_bits("000110 1 0000001 01 0");
    var br = kometa_video::H264BitReader { bit_pos: 0, stop_bit_pos: 0, overread: false };
    kometa_video::h264_br_init(br, rbsp[..]);
    var scan: i16[4] = [0; 4];
    var tc:   i32    = 0;
    assert(kometa_video::h264_read_cavlc_block(br, rbsp[..], -1, 4, scan[..], tc));
    assert(tc == 2);
    assert(scan[0] == 5);
    assert(scan[1] == 0);
    assert(scan[2] == -1);
    assert(scan[3] == 0);
}

fn test_cavlc_neighbor_nc() {
    // 2x1 MB frame -> 8x4 luma 4x4 grid, mb_slice_id = [0, 0] then [0, 1]
    var slice_ids: i32[2] = [0, 0];
    var nz_luma:   u8[32] = [0; 32];
    nz_luma[3] = 5;           // MB(0,0) right edge bx=3,by=0
    nz_luma[4] = 3;           // unused left of MB(1,0) bottom
    assert(kometa_video::h264_cavlc_luma_nc(1, 0, 0, 0, 2, 0, slice_ids[..], nz_luma[..]) == 5);

    // Put neighbor in different slice -> MB(1,0) block (0,0) gets nC=0
    slice_ids[1] = 1;
    assert(kometa_video::h264_cavlc_luma_nc(1, 0, 0, 0, 2, 1, slice_ids[..], nz_luma[..]) == 0);

    // Same slice with left=3 and top=4 -> (3 + 4 + 1) >> 1 = 4
    slice_ids[1] = 0;
    nz_luma[1 * 8 + 4] = 3; // left of (5, 1)
    nz_luma[0 * 8 + 5] = 4; // top of (5, 1)
    assert(kometa_video::h264_cavlc_luma_nc(1, 0, 1, 1, 2, 0, slice_ids[..], nz_luma[..]) == 4);
}

fn main() {
    test_zero_coeff_blocks_and_nc8();
    test_itu_doc_example_cavlc_decode();
    test_chroma_dc_2x2_and_large_levels();
    test_cavlc_neighbor_nc();
    print("codec h264 cavlc tests ok\n");
}
