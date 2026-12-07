// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec bool decoder tests ok

import std;
import kometa_video from "..";

// Reference RFC 6386 Section 7.2 boolean encoder used strictly for test vector generation.
root struct RefBoolEncoder {
    bottom:    u32,
    range:     u32,
    bit_count: i32,
    out:       u8[>..],
}

fn enc_init(e: RefBoolEncoder&) {
    e.bottom = 0;
    e.range = 255;
    e.bit_count = 24;
    e.out.clear();
}

fn enc_propagate_carry(e: RefBoolEncoder&) {
    var i = e.out.len - 1;
    while i >= 0 {
        if e.out[i] == 255 {
            e.out[i] = 0;
            i -= 1;
        } else {
            e.out[i] += 1;
            break;
        }
    }
}

fn enc_write_bool(e: RefBoolEncoder&, bit: i32, prob: u8) {
    let p:     u32 = prob;
    let split: u32 = 1 + (((e.range - 1) * p) >> 8);
    if bit != 0 {
        let prev = e.bottom;
        e.bottom = e.bottom + split;
        if e.bottom < prev { enc_propagate_carry(e); }
        e.range -= split;
    } else {
        e.range = split;
    }
    while e.range < 128 {
        e.range <<= 1;
        if (e.bottom & 0x80000000) != 0 { enc_propagate_carry(e); }
        e.bottom <<= 1;
        e.bit_count -= 1;
        if e.bit_count == 0 {
            e.out.push(((e.bottom >> 24) & 0xFF) as! u8);
            e.bottom &= 0x00FFFFFF;
            e.bit_count = 8;
        }
    }
}

fn enc_write_lit(e: RefBoolEncoder&, v: u32, n: i32) {
    for i in n {
        let shift = (n - 1 - i) as! u32;
        let bit = ((v >> shift) & 1) as! i32;
        enc_write_bool(e, bit, 128);
    }
}

fn enc_write_signed(e: RefBoolEncoder&, v: i32) {
    let mag: u32 = (if v < 0 { -v } else { v }) as! u32;
    enc_write_lit(e, mag, 7);
    enc_write_bool(e, if v < 0 { 1 } else { 0 }, 128);
}

fn enc_flush(e: RefBoolEncoder&) {
    for _ in 32 { enc_write_bool(e, 0, 128); }
}

fn test_rfc_skewed_and_random_roundtrip() {
    var enc = RefBoolEncoder { .. };
    enc_init(enc);

    var bits:  i32[512] = [0; 512];
    var probs: u8[512]  = [128; 512];
    var rng:   u32      = 0x12345678;
    for i in 512 {
        rng = rng * 1664525 + 1013904223;
        let p: u8 = ((rng >> 24) | 1) as! u8; // 1..255
        rng = rng * 1664525 + 1013904223;
        let b: i32 = if ((rng >> 24) as! u8) < p { 0 } else { 1 };
        probs[i] = p;
        bits[i] = b;
        enc_write_bool(enc, b, p);
    }
    enc_flush(enc);

    var dec = kometa_video::Vp8BoolDecoder { .. };
    assert(dec.init(enc.out[..]));
    for i in 512 {
        let got = dec.read_bool(enc.out[..], probs[i]);
        assert(got == bits[i]);
    }
    assert(!dec.has_overread());
}

fn test_literals_and_signed_values() {
    var enc = RefBoolEncoder { .. };
    enc_init(enc);

    enc_write_lit(enc, 0xA5, 8);
    enc_write_lit(enc, 0x3F1, 10);
    enc_write_lit(enc, 0, 1);
    enc_write_lit(enc, 1, 1);
    enc_write_signed(enc, 0);
    enc_write_signed(enc, 42);
    enc_write_signed(enc, -63);
    enc_write_signed(enc, 127);
    enc_flush(enc);

    var dec = kometa_video::Vp8BoolDecoder { .. };
    assert(dec.init(enc.out[..]));
    assert(dec.read_lit(enc.out[..], 8) == 0xA5);
    assert(dec.read_lit(enc.out[..], 10) == 0x3F1);
    assert(dec.read_lit(enc.out[..], 1) == 0);
    assert(dec.read_lit(enc.out[..], 1) == 1);
    assert(dec.read_signed(enc.out[..], 7) == 0);
    assert(dec.read_signed(enc.out[..], 7) == 42);
    assert(dec.read_signed(enc.out[..], 7) == -63);
    assert(dec.read_signed(enc.out[..], 7) == 127);
}

fn test_tree_decoding_including_zero_leaf() {
    // RFC 6386 keyframe Y-mode tree:
    //   0: (-B_PRED=4, 2) -> left=4, right=node 2
    //   2: (4, 6)
    //   4: (-DC_PRED=0, -V_PRED=1)
    //   6: (-H_PRED=2, -TM_PRED=3)
    const KF_YMODE_TREE:  i8[8] = [-4, 2, 4, 6, 0, -1, -2, -3];
    const KF_YMODE_PROBS: u8[4] = [145, 156, 163, 128];

    var enc = RefBoolEncoder { .. };
    enc_init(enc);

    // Encode symbol 4 (bit 0 at node 0)
    enc_write_bool(enc, 0, 145);
    // Encode symbol 0 (DC_PRED: 1 -> node 2, 0 -> node 4, 0 -> leaf 0)
    enc_write_bool(enc, 1, 145);
    enc_write_bool(enc, 0, 156);
    enc_write_bool(enc, 0, 163);
    // Encode symbol 1 (V_PRED: 1 -> node 2, 0 -> node 4, 1 -> leaf -1)
    enc_write_bool(enc, 1, 145);
    enc_write_bool(enc, 0, 156);
    enc_write_bool(enc, 1, 163);
    // Encode symbol 2 (H_PRED: 1 -> node 2, 1 -> node 6, 0 -> leaf -2)
    enc_write_bool(enc, 1, 145);
    enc_write_bool(enc, 1, 156);
    enc_write_bool(enc, 0, 128);
    // Encode symbol 3 (TM_PRED: 1 -> node 2, 1 -> node 6, 1 -> leaf -3)
    enc_write_bool(enc, 1, 145);
    enc_write_bool(enc, 1, 156);
    enc_write_bool(enc, 1, 128);
    enc_flush(enc);

    var dec = kometa_video::Vp8BoolDecoder { .. };
    assert(dec.init(enc.out[..]));
    assert(dec.read_tree(enc.out[..], KF_YMODE_TREE[..], KF_YMODE_PROBS[..]) == 4);
    assert(dec.read_tree(enc.out[..], KF_YMODE_TREE[..], KF_YMODE_PROBS[..]) == 0);
    assert(dec.read_tree(enc.out[..], KF_YMODE_TREE[..], KF_YMODE_PROBS[..]) == 1);
    assert(dec.read_tree(enc.out[..], KF_YMODE_TREE[..], KF_YMODE_PROBS[..]) == 2);
    assert(dec.read_tree(enc.out[..], KF_YMODE_TREE[..], KF_YMODE_PROBS[..]) == 3);
}

fn test_empty_and_overread_safety() {
    var dec = kometa_video::Vp8BoolDecoder { .. };
    var empty: u8[0] = [];
    assert(!dec.init(empty[..]));

    const SHORT: u8[2] = [0x80, 0x00];
    assert(dec.init(SHORT[..]));
    for _ in 64 { let _ = dec.read_bit(SHORT[..]); }
    assert(dec.has_overread());
}

fn main() {
    test_rfc_skewed_and_random_roundtrip();
    test_literals_and_signed_values();
    test_tree_decoding_including_zero_leaf();
    test_empty_and_overread_safety();
    print("codec bool decoder tests ok\n");
}
