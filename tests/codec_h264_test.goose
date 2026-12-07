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

fn load_main_b_au(idx: i64, pkt: u8[>..]&) {
    pkt.clear();
    if idx == 0 {
        hex_append(pkt, "00000001674d400aeca4bf2e0220000003002000000641e244b2c0");
        hex_append(pkt, "0000000168ebe1b2c8");
        hex_append(pkt, "000000016588840035ff0ba94d1ca73840f7d5e4ec673dcf07176c7e8c62900341526521da9f7813a5bf");
        hex_append(pkt, "f1e5a50a9237a958f9cb5e15aec221119247fb33e961d555290e676c41add684faff4292b161b87201fc");
        hex_append(pkt, "518ed85c5671783b8dd934b77540e3cf27ddf5e9374b4bfe044b7c64eb0e0163784263fe0b9c686b8446");
        hex_append(pkt, "90e6b55fb6b0e7d1493428624e9ce93e61991ee24baba9a958105fb374875ed431f03f0afeaf7d776703");
        hex_append(pkt, "f67d800a662d5daebd115899a27b5a785ff72b3d4df0c61bf500928793063c5d4c4dc941f0e4b8d61803");
        hex_append(pkt, "9371590e2902d701868050484230b450004d4a833348989c73547ed695e5fd37035c76ce0e938287ec66");
        hex_append(pkt, "275469cd653fa6e1bb8ced50b1b27bf04daae9510dd4c476366df3348d3a9ef7b2ee08ed6ab5545e6160");
        hex_append(pkt, "f54d30ce5a4a7e8eb55a3373a29ec99b8e1869880858341c6de5a562432b7fbc7bfa0fd3dce150aa3ed6");
        hex_append(pkt, "4694554e4a60981503883a83fec49b3184b7b8a7a90c698374d9e944b7b04256b6b537d07ae1a082f9ae");
        hex_append(pkt, "7d7de440d3a7d15e9851bc569015eb7d8e5b88bee6f9cfc7a4a4def485fe19c908f6b68b170207287de8");
        hex_append(pkt, "e316901c58c66082029c3abe3af677951d3e7a37dbba8e75fb87c90ccae8509a6ba68ccb5881");
    } else if idx == 1 {
        hex_append(pkt, "0000000141888840a70949c1953d6fb0a3e52dbe848ce5054d07c59fdee8e49f932fbdff8f0f1aa095e6");
        hex_append(pkt, "1d2b1b98d3885a36a96680d4c6a5ad31fa3cbd9831a7494715081b4c314399c8e59df8bb33c0bd972466");
        hex_append(pkt, "6a877d52fa7193a1689efaa903070c9a817e0da4c13db658767e805b332c29b6f7f3e06fb54c4a78228b");
        hex_append(pkt, "7818e585ada0efa3b8edbde9330abdb048906b9966395e3c61ec5227f75402f46bd1053428687e82a9d3");
        hex_append(pkt, "270f070cc4752b1b4dab768d1e582f99cb7089b179a56cbf0340412f38426562ce9722a86abec1a32deb");
        hex_append(pkt, "9126caf0fd0c424067b3e337d9339ab506e04e347a64f4aea9f8dd06d105c6524b163548bcc45a90b37a");
        hex_append(pkt, "7f1f2ba22355542b42c58773130842fc7470e0e370100554b0714613e56da1fe");
    } else if idx == 2 {
        hex_append(pkt, "00000001419a443c2193298425fff355338087fe2d0d85b5942e73667f372ae9a2efffe0b80e5137dec9");
        hex_append(pkt, "bd8001fdc1c7b83350e53e9cb04b39d97f6136d977b561d2fa6b7d9ad62bfeab4535dfa87117b0a2646b");
        hex_append(pkt, "00027df95060689b819655cdf8d712d7f75719d8014af1d48e1c737b288ab88fdaf9758be5a8a8551579");
        hex_append(pkt, "55991a88738047dea629256168bf6926677b7f4daf2b6ea14e94f85214b79aea029cc3612b82ad4a5ec2");
        hex_append(pkt, "2c3230167bbac729d1449b10631fa1ba608b704a7b6e28aa2a916823255358fba89181");
    } else if idx == 3 {
        hex_append(pkt, "00000001419e626a53c25ffd8e1e7cf4a6c1bc7d1014cc724704363e72074a1d4fc913ed90603fc10dda");
        hex_append(pkt, "2d1464557c068a3a2c2e223d7d6707a63299e375d0f8acfd7187f0965df6851f567b1a90729525ef7588");
        hex_append(pkt, "1234b36cb1a32d82cad840eede1b384d41abb4831a9a8cfd1af6e2ea6a2d9e5b7d33d8eebac77cf99265");
        hex_append(pkt, "6dcae0193fcd5e412c77d8b5c36626e8f1eefd877394b5822f8db180dba3b20e1b1b3c79605717bffcb1");
        hex_append(pkt, "9c8963c7e2d2907966e93249ee350a68ca465015d59b795ee46f9728949e3bfe1e92e990da8f95c91b3c");
        hex_append(pkt, "5cc221a4447f3e");
    } else {
        hex_append(pkt, "00000001019e836a425feaeaa0454e39b96dfd78e7d27369550e1472492eb8d3eaea57197580e81deb4f");
        hex_append(pkt, "01bf74f11e7c1739f0ee74d3fa3627843405413575ad15edd4e895d06f729b71d0c714851f9cac2dc6e5");
        hex_append(pkt, "488a34d5689998eb659c20e82cd1fc1bfa0a7e3347b63502bf37412e8bfb852149d93bbc65c1c6a42fd3");
        hex_append(pkt, "e585c303c735eab4906ee617c3b148486a7c52b69a5cfde560ea5d3ea11a88c2ec50c495d0806181");
    }
}

fn test_real_x264_main_b_stream() {
    var dec = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    kometa_video::h264_init(dec, dpb);

    const EXP_CRC: u32[5] = [0xd89050d0, 0xfdcb55a8, 0xcd597262, 0x83477629, 0xe59f6195];
    var pkt: u8[>..] = [];
    var frame = kometa_video::VideoFrame { .. };
    var got_cnt: i64 = 0;

    for i in 5 {
        load_main_b_au(i, pkt);
        var got = false;
        assert(kometa_video::ok(kometa_video::h264_decode_packet(dec, dpb, ctx, pkt[..], frame, got)));
        if got {
            assert(got_cnt < 5);
            assert(frame.width == 32 && frame.height == 24);
            assert(frame_yuv_crc32(frame) == EXP_CRC[got_cnt]);
            got_cnt += 1;
        }
    }
    var flushing = true;
    while flushing {
        var got = false;
        assert(kometa_video::ok(kometa_video::h264_flush_frame(dpb, frame, got)));
        if got {
            assert(got_cnt < 5);
            assert(frame_yuv_crc32(frame) == EXP_CRC[got_cnt]);
            got_cnt += 1;
        } else {
            flushing = false;
        }
    }
    assert(got_cnt == 5);
}

fn main() {
    test_invalid_inputs();
    test_real_x264_stream();
    test_real_x264_main_b_stream();
    print("codec h264 tests ok\n");
}
