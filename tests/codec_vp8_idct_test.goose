// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp8 idct tests ok

import std;
import kometa_video from "..";

fn test_walsh_dc_and_ac() {
    var inp: i16[16] = [0; 16];
    var out: i16[16] = [0; 16];

    // Constant DC-only block: input[0] = 64 -> (64 + 3) >> 3 = 8 everywhere
    inp[0] = 64;
    kometa_video::vp8_walsh4x4(inp[..], out[..]);
    for i in 16 { assert(out[i] == 8); }

    // Alternating signs on first row
    inp[0] = 0;
    inp[1] = 16;
    inp[2] = -8;
    kometa_video::vp8_walsh4x4(inp[..], out[..]);
    assert(out[0] == ((16 - 8 + 3) >> 3));
    assert(out[1] == ((16 + 8 + 3) >> 3));
}

fn test_idct_dc_matches_fast_path_and_clamps() {
    var coeffs: i16[16] = [0; 16];
    coeffs[0] = 40; // (40 + 4) >> 3 = 5

    var pred:   u8[32] = [100; 32];
    var recon1: u8[32] = [0; 32];
    var recon2: u8[32] = [0; 32];

    kometa_video::vp8_idct_add(recon1[..], 0, pred[..], 0, 8, coeffs[..]);
    kometa_video::vp8_dc_only_add(recon2[..], 0, pred[..], 0, 8, coeffs[0]);

    for row in 4 {
        for col in 4 {
            assert(recon1[row * 8 + col] == 105);
            assert(recon2[row * 8 + col] == 105);
        }
    }

    // Saturate underflow & overflow cleanly
    coeffs[0] = -1000;
    for i in 32 { pred[i] = 20; }
    kometa_video::vp8_idct_add(recon1[..], 0, pred[..], 0, 8, coeffs[..]);
    assert(recon1[0] == 0);

    coeffs[0] = 2000;
    for i in 32 { pred[i] = 200; }
    kometa_video::vp8_idct_add(recon1[..], 0, pred[..], 0, 8, coeffs[..]);
    assert(recon1[0] == 255);
}

fn test_idct_ac_energy() {
    // Non-zero horizontal AC term should vary smoothly across columns 0..3
    var coeffs: i16[16] = [0; 16];
    coeffs[0] = 80;
    coeffs[1] = 120;
    var pred:  u8[16] = [128; 16];
    var recon: u8[16] = [0; 16];
    kometa_video::vp8_idct_add(recon[..], 0, pred[..], 0, 4, coeffs[..]);
    assert(recon[0] > recon[1] && recon[1] > recon[2] && recon[2] > recon[3]);
    assert(recon[0] == recon[4] && recon[4] == recon[8]);
}

fn main() {
    test_walsh_dc_and_ac();
    test_idct_dc_matches_fast_path_and_clamps();
    test_idct_ac_energy();
    print("codec vp8 idct tests ok\n");
}
