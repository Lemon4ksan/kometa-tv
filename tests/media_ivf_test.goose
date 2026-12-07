// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: media ivf tests ok

import std;
import kometa_tv from "..";

fn push_u16_le(out: u8[>..]&, v: u16) {
    out.push((v & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
}

fn push_u32_le(out: u8[>..]&, v: u32) {
    out.push((v & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push(((v >> 16) & 0xFF) as! u8);
    out.push(((v >> 24) & 0xFF) as! u8);
}

fn push_u64_le(out: u8[>..]&, v: u64) {
    push_u32_le(out, (v & 0xFFFF_FFFF) as! u32);
    push_u32_le(out, ((v >> 32) & 0xFFFF_FFFF) as! u32);
}

fn build_ivf_header(
    out:     u8[>..]&,
    fourcc:  const u8[:],
    width:   u16,
    height:  u16,
    tb_den:  u32,
    tb_num:  u32,
    nframes: u32,
) {
    out.append("DKIF");
    push_u16_le(out, 0);
    push_u16_le(out, 32);
    out.append(fourcc[0..4]);
    push_u16_le(out, width);
    push_u16_le(out, height);
    push_u32_le(out, tb_den);
    push_u32_le(out, tb_num);
    push_u32_le(out, nframes);
    push_u32_le(out, 0);
}

fn push_ivf_frame(out: u8[>..]&, pts: u64, payload: const u8[:]) {
    push_u32_le(out, payload.len as! u32);
    push_u64_le(out, pts);
    out.append(payload);
}

fn test_vp8_multiframe_ivf() {
    var ivf: u8[>..] = [];
    build_ivf_header(ivf, "VP80", 320, 240, 30, 1, 2);

    const KF_PAYLOAD: u8[6] = [0x10, 0x00, 0x00, 0x9D, 0x01, 0x2A]; // bit 0 == 0 -> keyframe
    const IF_PAYLOAD: u8[4] = [0x11, 0x00, 0x00, 0xFF]; // bit 0 == 1 -> interframe
    push_ivf_frame(ivf, 0, KF_PAYLOAD[..]);
    push_ivf_frame(ivf, 3, IF_PAYLOAD[..]);

    assert(kometa_tv::ivf_probe(ivf[..]));
    var cur, st = kometa_tv::ivf_open(ivf[..]);
    assert(st.ok());
    assert(cur.info.codec == kometa_tv::VideoCodec.Vp8);
    assert(cur.info.width == 320 && cur.info.height == 240);
    assert(cur.info.timebase_den == 30 && cur.info.timebase_num == 1);
    assert(cur.info.frame_count == 2);

    let p0, s0 = cur.next(ivf[..]);
    assert(s0.ok());
    assert(p0.keyframe);
    assert(p0.pts_us == 0);
    assert(p0.duration_us == 33333);
    assert(p0.slice(ivf[..]) == KF_PAYLOAD[..]);

    let p1, s1 = cur.next(ivf[..]);
    assert(s1.ok());
    assert(!p1.keyframe);
    assert(p1.pts_us == 100000); // 3 / 30 s = 100 ms
    assert(p1.slice(ivf[..]) == IF_PAYLOAD[..]);

    let _, s2 = cur.next(ivf[..]);
    assert(s2 == kometa_tv::DemuxStatus.End);
}

fn test_fourcc_variants_and_errors() {
    var vp9: u8[>..] = [];
    build_ivf_header(vp9, "VP90", 640, 360, 24000, 1001, 0);
    let info9, st9 = kometa_tv::ivf_parse_header(vp9[..]);
    assert(st9.ok() && info9.codec == kometa_tv::VideoCodec.Vp9);

    var av1: u8[>..] = [];
    build_ivf_header(av1, "AV01", 1280, 720, 60, 1, 0);
    let info1, st1 = kometa_tv::ivf_parse_header(av1[..]);
    assert(st1.ok() && info1.codec == kometa_tv::VideoCodec.Av1);

    // Truncated header
    let _, st_short = kometa_tv::ivf_parse_header(av1[0..16]);
    assert(st_short == kometa_tv::DemuxStatus.NeedMoreInput);

    // Bad magic
    var bad: u8[32] = [0; 32];
    assert(!kometa_tv::ivf_probe(bad[..]));
    let _, st_bad = kometa_tv::ivf_parse_header(bad[..]);
    assert(st_bad == kometa_tv::DemuxStatus.InvalidHeader);

    // Truncated frame payload
    var trunc: u8[>..] = [];
    build_ivf_header(trunc, "VP80", 16, 16, 25, 1, 1);
    push_u32_le(trunc, 100);
    push_u64_le(trunc, 0);
    trunc.push(0x10);
    var cur, st_o = kometa_tv::ivf_open(trunc[..]);
    assert(st_o.ok());
    let _, st_f = cur.next(trunc[..]);
    assert(st_f == kometa_tv::DemuxStatus.NeedMoreInput);
}

fn main() {
    test_vp8_multiframe_ivf();
    test_fourcc_variants_and_errors();
    print("media ivf tests ok\n");
}
