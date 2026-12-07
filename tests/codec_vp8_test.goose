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

fn main() {
    test_error_cases();
    test_real_libvpx_stream();
    print("codec vp8 tests ok\n");
}
