// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 transform tests ok

import std;
import kometa_video from "..";

fn verify_vlc_table(table: const u32[:], max_bits: i32, expected_kraft: i64) {
    var kraft: i64 = 0;
    for entry in table {
        let bit_len = ((entry >> 16) & 0xFF) as! i32;
        assert(bit_len >= 1 && bit_len <= max_bits);
        kraft += 1 << (max_bits - bit_len);
    }
    assert(kraft == expected_kraft);

    // Pairwise disjoint prefix check
    for i in table.len {
        let ei = table[i];
        let li = ((ei >> 16) & 0xFF) as! i32;
        let ci:  i64 = ei & 0xFFFF;
        let s_i: i64 = ci << (max_bits - li);
        let e_i: i64 = (ci + 1) << (max_bits - li);
        for j in (i + 1)..table.len {
            let ej = table[j];
            let lj = ((ej >> 16) & 0xFF) as! i32;
            let cj:  i64 = ej & 0xFFFF;
            let s_j: i64 = cj << (max_bits - lj);
            let e_j: i64 = (cj + 1) << (max_bits - lj);
            assert(e_i <= s_j || e_j <= s_i);
        }
    }
}

fn test_cavlc_tables_prefix_free_and_deblock() {
    verify_vlc_table(kometa_video::H264_CT_VLC_0[..], 16, 65534);
    verify_vlc_table(kometa_video::H264_CT_VLC_1[..], 16, 65528);
    verify_vlc_table(kometa_video::H264_CT_VLC_2[..], 16, 65472);
    verify_vlc_table(kometa_video::H264_CT_VLC_CHROMA_DC[..], 16, 65536);

    for idx in 15 {
        let s:  i64 = kometa_video::H264_TZ4_OFF[idx];
        let e:  i64 = kometa_video::H264_TZ4_OFF[idx + 1];
        let ek: i64 = if idx == 0 { 511 } else { 512 };
        verify_vlc_table(kometa_video::H264_TZ4_VLC[s..e], 9, ek);
    }
    for idx in 3 {
        let s: i64 = kometa_video::H264_TZ2_OFF[idx];
        let e: i64 = kometa_video::H264_TZ2_OFF[idx + 1];
        verify_vlc_table(kometa_video::H264_TZ2_VLC[s..e], 4, 16);
    }
    for idx in 6 {
        let s: i64 = kometa_video::H264_RUN_OFF[idx];
        let e: i64 = kometa_video::H264_RUN_OFF[idx + 1];
        verify_vlc_table(kometa_video::H264_RUN_VLC[s..e], 4, 16);
    }

    assert(kometa_video::H264_DEBLOCK_ALPHA[15] == 0);
    assert(kometa_video::H264_DEBLOCK_ALPHA[16] == 4);
    assert(kometa_video::H264_DEBLOCK_ALPHA[51] == 255);
    assert(kometa_video::H264_DEBLOCK_BETA[51] == 18);
    assert(kometa_video::H264_DEBLOCK_TC0[51 * 3 + 2] == 25);
}

fn test_chroma_qp_and_dequant() {
    assert(kometa_video::h264_chroma_qp(-5, 0) == 0);
    assert(kometa_video::h264_chroma_qp(29, 0) == 29);
    assert(kometa_video::h264_chroma_qp(30, 0) == 29);
    assert(kometa_video::h264_chroma_qp(42, 0) == 37);
    assert(kometa_video::h264_chroma_qp(51, 0) == 39);
    assert(kometa_video::h264_chroma_qp(40, 12) == 39);

    var levels: i16[16] = [0; 16];
    levels[0] = 4;  // zigzag 0 -> raster (0,0)=0, norm[0][0]=10
    levels[1] = 2;  // zigzag 1 -> raster (0,1)=1, norm[0][2]=13
    levels[4] = -3; // zigzag 4 -> raster (1,1)=5, norm[0][1]=16

    var dst: i32[16] = [999; 16];
    kometa_video::h264_dequant_4x4(levels[..], dst[..], 24, false);
    // qp=24 -> qp_per=4, qp_rem=0 -> (lvl * norm) << 4
    assert(dst[0] == 4 * 10 * 16);
    assert(dst[1] == 2 * 13 * 16);
    assert(dst[5] == -3 * 16 * 16);

    // preserve_dc=true must leave dst[0] untouched
    dst[0] = 777;
    kometa_video::h264_dequant_4x4(levels[..], dst[..], 24, true);
    assert(dst[0] == 777);
    assert(dst[1] == 2 * 13 * 16);
}

fn test_hadamard_and_idct() {
    // Intra16x16 DC Hadamard at qp=36 (qp_per=6, rem=0 -> LevelScale=160)
    var dc16: i16[16] = [0; 16];
    dc16[0] = 16;
    var dc_out: i32[16] = [0; 16];
    kometa_video::h264_hadamard4x4_dc(dc16[..], dc_out[..], 36);
    for i in 16 { assert(dc_out[i] == 16 * 160); }

    // Same constant dc at qp=12 (qp_per=2, rem=0): c=256 -> (256*160 + 8) >> 4 = 2560
    dc16[0] = 256;
    kometa_video::h264_hadamard4x4_dc(dc16[..], dc_out[..], 12);
    for i in 16 { assert(dc_out[i] == 2560); }

    // 2x2 Chroma DC Hadamard at qpC=24 (ls=160, qp_per=4 -> (f*160 << 4) >> 5 = f*80)
    var dc4:     i16[4] = [2, 0, 0, 0];
    var dc4_out: i32[4] = [0; 4];
    kometa_video::h264_hadamard2x2_dc(dc4[..], dc4_out[..], 24);
    for i in 4 { assert(dc4_out[i] == 160); }

    // 4x4 IDCT DC add matches fast DC path and clamps safely
    var c: i32[16] = [0; 16];
    c[0] = 640; // (640 + 32) >> 6 = 10
    var p1: u8[32] = [100; 32];
    var p2: u8[32] = [100; 32];
    kometa_video::h264_idct4x4_add_inplace(p1[..], 0, 8, c[..]);
    kometa_video::h264_idct4x4_dc_add_inplace(p2[..], 0, 8, c[0]);
    for r in 4 {
        for col in 4 {
            assert(p1[r * 8 + col] == 110);
            assert(p2[r * 8 + col] == 110);
        }
    }

    // Horizontal AC gradient produces monotonic row decreasing left->right
    c[0] = 640;
    c[1] = 320;
    var p3: u8[16] = [128; 16];
    kometa_video::h264_idct4x4_add_inplace(p3[..], 0, 4, c[..]);
    assert(p3[0] > p3[1] && p3[1] > p3[2] && p3[2] > p3[3]);
    assert(p3[0] == p3[4] && p3[4] == p3[8]);
}

fn main() {
    test_cavlc_tables_prefix_free_and_deblock();
    test_chroma_qp_and_dequant();
    test_hadamard_and_idct();
    print("codec h264 transform tests ok\n");
}
