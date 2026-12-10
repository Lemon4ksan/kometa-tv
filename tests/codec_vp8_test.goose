// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp8 tests ok

import std;
import kometa_video from "..";

fn hex_nibble(ch: u8) -> u8 {
    if ch >= '0' && ch <= '9' { return ch - '0'; }
    if ch >= 'a' && ch <= 'f' { return ch - 'a' + 10; }
    if ch >= 'A' && ch <= 'F' { return ch - 'A' + 10; }
    return 0;
}

fn hex_append(out: u8[>..]&, hex: const u8[:]) {
    let pairs = hex.len / 2;
    for i in pairs {
        let hi = hex_nibble(hex[i * 2]);
        let lo = hex_nibble(hex[i * 2 + 1]);
        out.push((hi << 4) | lo);
    }
}

fn crc32_update(crc: u32, data: const u8[:], stride: i64, w: i64, h: i64) -> u32 {
    var c = crc;
    for r in h {
        let off = r * stride;
        for col in w {
            let b: u32 = data[off + col];
            c ^= b;
            for _ in 8 {
                let mask: u32 = if (c & 1) != 0 { 0xEDB88320 } else { 0 };
                c = (c >> 1) ^ mask;
            }
        }
    }
    return c;
}

fn frame_yuv_crc32(f: const kometa_video::VideoFrame&) -> u32 {
    var crc: u32 = 0xFFFFFFFF;
    crc = crc32_update(crc, f.y_data[..], f.y_stride, f.width, f.height);
    crc = crc32_update(crc, f.u_data[..], f.uv_stride, f.chroma_width, f.chroma_height);
    crc = crc32_update(crc, f.v_data[..], f.uv_stride, f.chroma_width, f.chroma_height);
    return ~crc;
}

fn test_error_cases() {
    var dec = kometa_video::Vp8Decoder { .. };
    kometa_video::vp8_init(dec);
    var frame = kometa_video::VideoFrame { .. };

    var empty: u8[2] = [0; 2];
    assert(!kometa_video::ok(kometa_video::vp8_decode_frame(dec, empty[..], frame)));

    var inter_first: u8[16] = [1; 16];
    assert(!kometa_video::ok(kometa_video::vp8_decode_frame(dec, inter_first[..], frame)));
}

fn load_frame0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "1013009d012a2000180000470885858885848802020275ba24c1be03f82bfa8dcd85a5fdb0fd3bca09f01fc4");
    hex_append(pkt, "7f897e0a6f48fe99fe107b80ff01e701fe9bed4dfc07fc97f01ea01f501fe29d603fc07f80fa0dff78fe41f0");
    hex_append(pkt, "03fa67e8277713f01fc12fd9ee98ff4072427d47f1db440ff31fc1efd899e5dc798fd77f157d42fc45ec03fa");
    hex_append(pkt, "4ffd87f28bfacf200fe80fb59341d3f59f696824ab565c6cf457b7d88800feffff16f88087550c43f6627c2a");
    hex_append(pkt, "efaa3b8d0eb1b8bf7b2a51ab43c007c19ff8b294bd48a18347cf73661be5c1ec89fad78ce7744a96b1555722");
    hex_append(pkt, "ba7ff7c3274cf011fa81f6313b532d3a162370c342deb9fb38018670ca4a7ec766fecb3b9a4d812d76001fda");
    hex_append(pkt, "f10b77ad2f1fddb219c1ee6b0f34f88e3da3e628b2fd90ddd39c288520a1337ffd9f5a500a6eb2eae30295ef");
    hex_append(pkt, "7c4fec6bcfbe4c912dcfb7bc424a09bd27b6019db10d52c5d2ddfad5e89610ca3ce431fc76ca2f0656593d34");
    hex_append(pkt, "7f1432edfaca3a3effb25f20bf364c9feec9fa87c5248ea7360bbb07fabb6e35f9407ffd36649d52b62d0c79");
    hex_append(pkt, "2792251809d361b4f19b9cc3fa32e2746362c528298c0ed83941ae81af343f186eed60f6c43f93ed752bbfa0");
    hex_append(pkt, "4ebbb6069b065dffbd07e5f9e1a1032824da041751007e72ef596fe1767778051767fcac5e5a45defe3b9953");
    hex_append(pkt, "db082952c34c2c7f33a18aed029fc7f929c7de17becededea44fcf8351e051a0b5c3d48f68cb1e562f45a2f1");
    hex_append(pkt, "b2b0de7cfb96a15454ea5c12c6a91ffffa8f44528bff4ee57f4c2f8da3f20fae83976530c1c3577f9625cbbf");
    hex_append(pkt, "074327f3cca3487dee65e9ef5d7f34f05941102a66fd09ddf48229e83b485946b527876cb9c4e5dcb3009f35");
    hex_append(pkt, "f5097ab50b38e795ff6b2691dc4f5e847105b3eaeb0c237aa7b81ff9d15f92f49d19da91fffa090d0dfc47da");
    hex_append(pkt, "6ef000");
}

fn test_real_libvpx_stream() {
    var dec = kometa_video::Vp8Decoder { .. };
    kometa_video::vp8_init(dec);
    var frame = kometa_video::VideoFrame { .. };
    var pkt: u8[>..] = [];

    load_frame0(pkt);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.last_shown);
    assert(frame.keyframe);
    assert(frame.width == 32 && frame.height == 24);
    assert(frame.y_data[0] == 16 && frame.y_data[4] == 79 && frame.y_data[5] == 83);
    assert(frame.u_data[0] == 129 && frame.u_data[2] == 89);
    assert(frame.v_data[0] == 128 && frame.v_data[2] == 241);
    assert(frame_yuv_crc32(frame) == 0x5a612d1e);

    pkt.clear();
    hex_append(pkt, "910300011010001e9f743223b7c3a540f0ffb36fb7ff79fe3266f27360241cc5f4177b196102fff0002c176f");
    hex_append(pkt, "ad8778bcf3b8fb95ecfd07a9ab1be40afd5317021be1fef1ced32d10bc7e50038ec877f11806f1e868a8ff08");
    hex_append(pkt, "13f1e0449380003a1eec5b4cecd1b677dfcd30fa50d9e62559e30cb86579ff99511ae658600ccfb9081cbd20");
    hex_append(pkt, "0501099101000000");
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.last_shown);
    assert(!frame.keyframe);
    assert(frame_yuv_crc32(frame) == 0x07786716);

    pkt.clear();
    hex_append(pkt, "510200011010001bb89333ff158e66ce67661e83804d2e00ae8fa33c0e50c1cdea362d04c04fd0aadacfd04c");
    hex_append(pkt, "db87d87f9267b7d65c0000e3d8089270a5b30fe007f9521df3655102ddfd20510ac8410a6712e6a9244101fe");
    hex_append(pkt, "ef6789ed438a5e07000000001f832e65dc0000a01e7f5520d90b00000000");
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.last_shown);
    assert(!frame.keyframe);
    assert(frame_yuv_crc32(frame) == 0x349f629e);
}

struct Vp8BoolEnc {
    low:   u32     = 0,
    range: u32     = 255,
    count: i32     = 24,
    buf:   u8[>..] = [],
}

fn enc_carry(buf: u8[>..]&) {
    var i = buf.len - 1;
    while i >= 0 && buf[i] == 255 {
        buf[i] = 0;
        i -= 1;
    }
    if i >= 0 { buf[i] += 1; }
}

fn enc_bool(e: Vp8BoolEnc&, prob: u8, bit: i32) {
    let p:     u32 = prob;
    let split: u32 = 1 + (((e.range - 1) * p) >> 8);
    if bit != 0 {
        e.low += split;
        e.range -= split;
    } else {
        e.range = split;
    }
    while e.range < 128 {
        e.range <<= 1;
        if (e.low & 0x80000000) != 0 { enc_carry(e.buf); }
        e.low <<= 1;
        e.count -= 1;
        if e.count == 0 {
            e.buf.push((e.low >> 24) as! u8);
            e.low &= 0x00FFFFFF;
            e.count = 8;
        }
    }
}

fn enc_lit(e: Vp8BoolEnc&, val: i32, bits: i32) {
    for i in bits {
        let shift = bits - 1 - i;
        enc_bool(e, 128, (val >> shift) & 1);
    }
}

fn enc_flush(e: Vp8BoolEnc&) {
    for _ in 32 { enc_bool(e, 128, 0); }
}

fn enc_eob(e: Vp8BoolEnc&, blk_type: i64, band: i64, ctx: i64) {
    let off = blk_type * 264 + band * 33 + ctx * 11;
    enc_bool(e, kometa_video::VP8_DEF_COEFF_PROBS[off], 0);
}

fn enc_kf_dc_mb_mode(e: Vp8BoolEnc&) {
    // VP8_KF_YMODE_TREE: [-4, 2, 4, 6, 0, -1, -2, -3] -> DC_PRED(0) is bits 1, 0, 0
    enc_bool(e, kometa_video::VP8_KF_YMODE_PROBS[0], 1);
    enc_bool(e, kometa_video::VP8_KF_YMODE_PROBS[1], 0);
    enc_bool(e, kometa_video::VP8_KF_YMODE_PROBS[2], 0);
    // VP8_UVMODE_TREE: [0, 2, -1, 4, -2, -3] -> DC_PRED(0) is bit 0
    enc_bool(e, kometa_video::VP8_KF_UVMODE_PROBS[0], 0);
}

fn build_vp8_test_kf(
    pkt:           u8[>..]&,
    version:       i32,
    color_space:   i32,
    clamping_type: i32,
    lf_level:      i32,
) {
    var p0 = Vp8BoolEnc { .. };
    enc_bool(p0, 128, color_space);
    enc_bool(p0, 128, clamping_type);
    enc_bool(p0, 128, 0); // seg_enabled = 0
    enc_bool(p0, 128, 0); // lf_use_simple = 0
    enc_lit(p0, lf_level, 6);
    enc_lit(p0, 0, 3); // lf_sharpness = 0
    enc_bool(p0, 128, 0); // lf_delta_enabled = 0
    enc_lit(p0, 0, 2); // token_part_shift = 0 (1 token partition)
    enc_lit(p0, 80, 7); // q_index = 80 -> y2_dc = 150
    for _ in 5 { enc_bool(p0, 128, 0); } // quant deltas = 0
    enc_bool(p0, 128, 0); // refresh_entropy = 0
    for i in 1056 { enc_bool(p0, kometa_video::VP8_COEF_UPDATE_PROBS[i], 0); }
    enc_bool(p0, 128, 0); // coeff_skip_enabled = 0
    enc_kf_dc_mb_mode(p0);
    enc_kf_dc_mb_mode(p0);
    enc_flush(p0);

    var p1 = Vp8BoolEnc { .. };
    // MB 0: Y2 + Y1 + UV all EOB (flat Y=128)
    enc_eob(p1, 1, 0, 0);
    for _ in 16 { enc_eob(p1, 0, 1, 0); }
    for _ in 8 { enc_eob(p1, 2, 0, 0); }
    // MB 1: Y2 DC = +4 (val=600 -> walsh=75 -> idct=+9 -> flat Y=137), rest EOB
    let y2_off: i64 = 1 * 264;
    enc_bool(p1, kometa_video::VP8_DEF_COEFF_PROBS[y2_off], 1); // non-EOB
    enc_bool(p1, kometa_video::VP8_DEF_COEFF_PROBS[y2_off + 1], 1); // nonzero at c=0
    enc_bool(p1, kometa_video::VP8_DEF_COEFF_PROBS[y2_off + 2], 1); // mag > 1
    enc_bool(p1, kometa_video::VP8_DEF_COEFF_PROBS[y2_off + 3], 0); // 2..4
    enc_bool(p1, kometa_video::VP8_DEF_COEFF_PROBS[y2_off + 4], 1); // 3..4
    enc_bool(p1, kometa_video::VP8_DEF_COEFF_PROBS[y2_off + 5], 1); // mag = 4
    enc_bool(p1, 128, 0); // sign = +
    enc_eob(p1, 1, 1, 2); // c=1, band=1, prev=2 -> EOB
    for _ in 16 { enc_eob(p1, 0, 1, 0); }
    for _ in 8 { enc_eob(p1, 2, 0, 0); }
    enc_flush(p1);

    pkt.clear();
    let tag: u32 = ((p0.buf.len as! u32) << 5) | 0x10 | (((version as! u32) & 3) << 1);
    pkt.push((tag & 0xFF) as! u8);
    pkt.push(((tag >> 8) & 0xFF) as! u8);
    pkt.push(((tag >> 16) & 0xFF) as! u8);
    pkt.push(0x9d);
    pkt.push(0x01);
    pkt.push(0x2a);
    // 32x16 keyframe dimensions (little-endian 16-bit each)
    pkt.push(32);
    pkt.push(0);
    pkt.push(16);
    pkt.push(0);
    for i in p0.buf.len { pkt.push(p0.buf[i]); }
    for i in p1.buf.len { pkt.push(p1.buf[i]); }
}

fn test_version_2_3_loopfilter_skip_and_kf_hdr_bits() {
    var dec = kometa_video::Vp8Decoder { .. };
    var frame = kometa_video::VideoFrame { .. };
    var pkt: u8[>..] = [];

    // Real libvpx frame0 with version=0/1 applies loopfilter; version=2/3 skips it
    kometa_video::vp8_init(dec);
    load_frame0(pkt);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.frame_hdr.version == 0 && dec.lf_hdr.level > 0);
    assert(dec.frame_hdr.color_space == 0 && dec.frame_hdr.clamping_type == 0);
    assert(frame_yuv_crc32(frame) == 0x5a612d1e);

    kometa_video::vp8_init(dec);
    pkt[0] = (pkt[0] & 0xF9) | (1 << 1);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.frame_hdr.version == 1 && frame_yuv_crc32(frame) == 0x5a612d1e);

    kometa_video::vp8_init(dec);
    pkt[0] = (pkt[0] & 0xF9) | (2 << 1);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.frame_hdr.version == 2 && dec.lf_hdr.level > 0);
    let crc_v2_f0 = frame_yuv_crc32(frame);
    assert(crc_v2_f0 != 0x5a612d1e);

    kometa_video::vp8_init(dec);
    pkt[0] = (pkt[0] & 0xF9) | (3 << 1);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.frame_hdr.version == 3 && frame_yuv_crc32(frame) == crc_v2_f0);

    // Synthetic 32x16 step edge (Y=128 | Y=137): version 2/3 with lf_level=40 matches lf_level=0 raw reconstruction
    kometa_video::vp8_init(dec);
    build_vp8_test_kf(pkt, 0, 0, 0, 0);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(frame.y_data[15] == 128 && frame.y_data[16] == 137);
    assert(frame.color_space == kometa_video::ColorSpace.Bt601);
    assert(frame.color_range == kometa_video::ColorRange.Limited);
    let crc_raw = frame_yuv_crc32(frame);

    kometa_video::vp8_init(dec);
    build_vp8_test_kf(pkt, 0, 0, 0, 40);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.lf_hdr.level == 40);
    assert(frame.y_data[15] != 128 && frame.y_data[16] != 137);
    assert(frame_yuv_crc32(frame) != crc_raw);

    kometa_video::vp8_init(dec);
    build_vp8_test_kf(pkt, 2, 1, 0, 40);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.frame_hdr.version == 2 && dec.lf_hdr.level == 40);
    assert(dec.frame_hdr.color_space == 1 && dec.frame_hdr.clamping_type == 0);
    assert(frame.y_data[15] == 128 && frame.y_data[16] == 137);
    assert(frame_yuv_crc32(frame) == crc_raw);

    kometa_video::vp8_init(dec);
    build_vp8_test_kf(pkt, 3, 0, 1, 40);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.frame_hdr.version == 3 && dec.lf_hdr.level == 40);
    assert(dec.frame_hdr.color_space == 0 && dec.frame_hdr.clamping_type == 1);
    assert(frame.y_data[15] == 128 && frame.y_data[16] == 137);
    assert(frame_yuv_crc32(frame) == crc_raw);

    kometa_video::vp8_init(dec);
    build_vp8_test_kf(pkt, 2, 1, 1, 40);
    assert(kometa_video::ok(kometa_video::vp8_decode_frame(dec, pkt[..], frame)));
    assert(dec.frame_hdr.color_space == 1 && dec.frame_hdr.clamping_type == 1);
}

fn main() {
    test_error_cases();
    test_real_libvpx_stream();
    test_version_2_3_loopfilter_skip_and_kf_hdr_bits();
    print("codec vp8 tests ok\n");
}
