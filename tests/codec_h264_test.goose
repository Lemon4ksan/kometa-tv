// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec h264 tests ok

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

fn load_au0(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "000000016742c00ad9097e5c0440000003004000000c83c489920000000168cb83cb2000000165888408");
    hex_append(pkt, "7c4222a00c0843f01d48007d9996640005accd228d07c9dfe0e843322a1119771565b9f05b23725387d9");
    hex_append(pkt, "dfec0ea748e9a2bfe85ab8d0a91fcebad58b2f3ed5e8947b727a7a87a4a983f3fbe48b4ed85bb6f81000");
    hex_append(pkt, "100c716140cc0800556491a088791e7835c2a38fc3cffe70a791434540bd6e8192dbd46194ffe0879782");
    hex_append(pkt, "d0dfffb8e0acc7654697588c20d7614e3c000401f01644a955dcb48cb37c7ffe17f99915088cb0041172");
    hex_append(pkt, "29c3eddfe9d4c245515aeec332b468d6af50dd1283a5bfdb3a4b4c7907506b94ddea56e1e4546fad3b4e");
    hex_append(pkt, "4c9a0ea91a742a48f36030001a40008060678d01bd104ffdec55c24b984b4d4814957f7d674dbd072b7f");
    hex_append(pkt, "fb92eec8ed9cdfcb2ce029c651e1bc71ffce24bd24c9cffefc8007c21f868e4e5abff3c3c44001440202");
    hex_append(pkt, "c98bb9c9517724800380971e0580e007012e1c0b1f8fff0d4f0002befecf1e071080060c4417b4397425");
    hex_append(pkt, "99dc2d0130567707404c40");
}

fn load_au1(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "00000001419a3812e580");
}

fn load_au2(pkt: u8[>..]&) {
    pkt.clear();
    hex_append(pkt, "000000016742c00ad9097e5c0440000003004000000c83c489920000000168cb83cb2000000165888202");
    hex_append(pkt, "5f1088a8030210fc0da007db107650008227229c3eddfe2a13320e88465735adfc57f54f49c795f6c1fb");
    hex_append(pkt, "a39a2fed42db9a1567f3ae2916fcba9e8d82962b4f38a4a60f9d9ed916bb616adbe040004031c5850330");
    hex_append(pkt, "20015592468221e479e0d70a8e3f0f3ff9c29e450d1502f5ba064b6f518653ff821e5e0b437ffee382b3");
    hex_append(pkt, "1d951a589808806d7614e70001fc059465540c9324cb3cdfffffe1bfe07481328024dc94e364eff4eac2");
    hex_append(pkt, "cbced7761994d1a6b57a47a241d2d7f7a749699a41d429c9bb97466688c57d69da7265a0ea91a7458a3c");
    hex_append(pkt, "d80c00069000201819e3406f4413ff7b157092e612d35205255fdf59d36f41cadffee4bbb23b6737f2cb");
    hex_append(pkt, "380a7194786f1c7ff3892f493273ffbf2001f087e1a2dfffcf3c440051020f26bb9c955dc9200e04b8f0");
    hex_append(pkt, "b01c0e04b870b1f8ffe8353c001f5fd9e3c42000201d18f9e5559bb85a0982b770741310");
}

fn test_real_x264_stream() {
    var dec = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    kometa_video::h264_init(dec, dpb);

    var frame = kometa_video::VideoFrame { .. };
    var pkt: u8[>..] = [];
    var got = false;

    load_au0(pkt);
    assert(kometa_video::ok(kometa_video::h264_decode_packet(dec, dpb, ctx, pkt[..], frame, got)));
    assert(got && frame.keyframe && frame.width == 32 && frame.height == 24);
    assert(frame_yuv_crc32(frame) == 0xc7455376);

    load_au1(pkt);
    assert(kometa_video::ok(kometa_video::h264_decode_packet(dec, dpb, ctx, pkt[..], frame, got)));
    assert(got && !frame.keyframe && frame.width == 32 && frame.height == 24);
    assert(frame_yuv_crc32(frame) == 0xc7455376);

    load_au2(pkt);
    assert(kometa_video::ok(kometa_video::h264_decode_packet(dec, dpb, ctx, pkt[..], frame, got)));
    assert(got && frame.keyframe && frame.width == 32 && frame.height == 24);
    assert(frame_yuv_crc32(frame) == 0x2ce5e058);
}

fn test_invalid_inputs() {
    var dec = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    kometa_video::h264_init(dec, dpb);

    var empty: u8[>..] = [];
    assert(kometa_video::ok(kometa_video::h264_set_extradata(dec, empty[..])));

    var frame = kometa_video::VideoFrame { .. };
    var got = false;
    var bad_slice: u8[8] = [0x00, 0x00, 0x01, 0x65, 0x88, 0x84, 0x21, 0x00];
    assert(!kometa_video::ok(kometa_video::h264_decode_packet(dec, dpb, ctx, bad_slice[..], frame, got)));
}

fn main() {
    test_invalid_inputs();
    test_real_x264_stream();
    print("codec h264 tests ok\n");
}
