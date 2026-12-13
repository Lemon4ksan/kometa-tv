// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: media anim tests ok

import std;
import kometa_tv from "..";

const PNG_SIG: u8[8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A];

fn push_u16_le(out: u8[>..]&, v: u32) {
    out.push((v & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
}

fn push_u24_le(out: u8[>..]&, v: u32) {
    out.push((v & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push(((v >> 16) & 0xFF) as! u8);
}

fn push_u32_le(out: u8[>..]&, v: u32) {
    push_u16_le(out, v & 0xFFFF);
    push_u16_le(out, (v >> 16) & 0xFFFF);
}

fn push_u16_be(out: u8[>..]&, v: u32) {
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push((v & 0xFF) as! u8);
}

fn push_u32_be(out: u8[>..]&, v: u32) {
    out.push(((v >> 24) & 0xFF) as! u8);
    out.push(((v >> 16) & 0xFF) as! u8);
    out.push(((v >> 8) & 0xFF) as! u8);
    out.push((v & 0xFF) as! u8);
}

fn assert_px(rgba: const u8[:], idx: i64, r: u8, g: u8, b: u8, a: u8) {
    let o = idx * 4;
    assert(rgba[o] == r && rgba[o + 1] == g && rgba[o + 2] == b && rgba[o + 3] == a);
}

fn assert_eq_bytes(a: const u8[:], b: const u8[:]) {
    assert(a.len == b.len);
    for i in a.len { assert(a[i] == b[i]); }
}

fn crc32_ieee(data: const u8[:]) -> u32 {
    var c: u32 = 0xFFFFFFFF;
    for i in data.len {
        let b: u32 = data[i];
        c ^= b;
        for _ in 8 {
            let m: u32 = if (c & 1) != 0 { 0xEDB88320 } else { 0 };
            c = (c >> 1) ^ m;
        }
    }
    return ~c;
}

fn png_chunk(out: u8[>..]&, tag: const u8[:], pay: const u8[:]) {
    push_u32_be(out, pay.len as! u32);
    let cs = out.len;
    out.append(tag);
    out.append(pay);
    push_u32_be(out, crc32_ieee(out[cs..out.len]));
}

fn png_empty_chunk(out: u8[>..]&, tag: const u8[:]) {
    var empty: u8[0] = [];
    png_chunk(out, tag, empty[..]);
}

fn zlib_stored(raw: const u8[:], out: u8[>..]&) {
    out.clear();
    out.push(0x78);
    out.push(0x01);
    out.push(0x01);
    let n: u32 = raw.len as! u32;
    push_u16_le(out, n);
    push_u16_le(out, n ^ 0xFFFF);
    out.append(raw);
    push_u32_be(out, kometa_video::adler32_sum(raw));
}

fn png_begin(out: u8[>..]&, w: u32, h: u32, bd: u8, ct: u8) {
    out.clear();
    out.append(PNG_SIG[..]);
    var ihdr: u8[>..] = [];
    push_u32_be(ihdr, w);
    push_u32_be(ihdr, h);
    ihdr.push(bd);
    ihdr.push(ct);
    ihdr.push(0);
    ihdr.push(0);
    ihdr.push(0);
    png_chunk(out, "IHDR", ihdr[..]);
}

fn png_push_fctl(out: u8[>..]&, seq: u32, w: u32, h: u32, x: u32, y: u32, dn: u32, dd: u32, disp: u8, blend: u8) {
    var p: u8[>..] = [];
    push_u32_be(p, seq);
    push_u32_be(p, w);
    push_u32_be(p, h);
    push_u32_be(p, x);
    push_u32_be(p, y);
    push_u16_be(p, dn);
    push_u16_be(p, dd);
    p.push(disp);
    p.push(blend);
    png_chunk(out, "fcTL", p[..]);
}

fn png_push_data(out: u8[>..]&, is_fdat: bool, seq: u32, raw: const u8[:]) {
    var z: u8[>..] = [];
    zlib_stored(raw, z);
    if !is_fdat {
        png_chunk(out, "IDAT", z[..]);
        return;
    }
    var p: u8[>..] = [];
    push_u32_be(p, seq);
    p.append(z[..]);
    png_chunk(out, "fdAT", p[..]);
}

root struct BitWriter {
    out:  u8[>..] = [],
    buf:  u32     = 0,
    bits: i32     = 0,
}

fn bw_put(w: BitWriter&, val: u32, n: i32) {
    if n <= 0 { return; }
    let one:  u32 = 1;
    let mask: u32 = (one << n) - one;
    w.buf |= (val & mask) << w.bits;
    w.bits += n;
    while w.bits >= 8 {
        w.out.push((w.buf & 0xFF) as! u8);
        w.buf >>= 8;
        w.bits -= 8;
    }
}

fn bw_flush(w: BitWriter&) {
    if w.bits > 0 {
        w.out.push((w.buf & 0xFF) as! u8);
        w.buf = 0;
        w.bits = 0;
    }
}

fn gif_hdr(out: u8[>..]&, sig: const u8[:], w: u32, h: u32, packed: u8, gct: const u8[:]) {
    out.clear();
    out.append(sig);
    push_u16_le(out, w);
    push_u16_le(out, h);
    out.push(packed);
    out.push(0);
    out.push(0);
    out.append(gct);
}

fn gif_netscape(out: u8[>..]&, loops: u32) {
    out.push(0x21);
    out.push(0xFF);
    out.push(11);
    out.append("NETSCAPE2.0");
    out.push(3);
    out.push(1);
    push_u16_le(out, loops);
    out.push(0);
}

fn gif_gce(out: u8[>..]&, disp: u8, has_trans: bool, delay_cs: u32, trans_idx: u8) {
    out.push(0x21);
    out.push(0xF9);
    out.push(4);
    let tbit: u8 = if has_trans { 1 } else { 0 };
    out.push(((disp & 7) << 2) | tbit);
    push_u16_le(out, delay_cs);
    out.push(trans_idx);
    out.push(0);
}

fn gif_frame(out: u8[>..]&, x: u32, y: u32, w: u32, h: u32, ilace: bool, min_cs: i32, px: const u8[:]) {
    out.push(0x2C);
    push_u16_le(out, x);
    push_u16_le(out, y);
    push_u16_le(out, w);
    push_u16_le(out, h);
    out.push(if ilace { 0x40 } else { 0 });
    out.push(min_cs as! u8);
    let one: u32 = 1;
    let clear_c = one << min_cs;
    let eoi_c = clear_c + 1;
    let bits = min_cs + 1;
    let max_run = (clear_c - 2) as! i32;
    var bw = BitWriter { .. };
    bw_put(bw, clear_c, bits);
    var run: i32 = 0;
    for i in px.len {
        if run == max_run {
            bw_put(bw, clear_c, bits);
            run = 0;
        }
        let pv: u32 = px[i];
        bw_put(bw, pv, bits);
        run += 1;
    }
    bw_put(bw, eoi_c, bits);
    bw_flush(bw);
    out.push(bw.out.len as! u8);
    out.append(bw.out[..]);
    out.push(0);
}

fn vp8l_put_sym(w: BitWriter&, sym: u32) {
    if sym <= 1 {
        bw_put(w, 0, 1);
        bw_put(w, sym, 1);
    } else {
        bw_put(w, 1, 1);
        bw_put(w, sym, 8);
    }
}

fn vp8l_simple1(w: BitWriter&, sym: u32) {
    bw_put(w, 1, 1);
    bw_put(w, 0, 1);
    vp8l_put_sym(w, sym);
}

fn vp8l_simple2(w: BitWriter&, s0: u32, s1: u32) {
    bw_put(w, 1, 1);
    bw_put(w, 1, 1);
    vp8l_put_sym(w, s0);
    bw_put(w, s1, 8);
}

fn vp8l_solid(w_px: i32, h_px: i32, r: u8, g: u8, b: u8, a: u8, alpha_used: u32, out: u8[>..]&) {
    var w = BitWriter { .. };
    bw_put(w, 0x2F, 8);
    bw_put(w, (w_px - 1) as! u32, 14);
    bw_put(w, (h_px - 1) as! u32, 14);
    bw_put(w, alpha_used, 1);
    bw_put(w, 0, 3);
    bw_put(w, 0, 1);
    bw_put(w, 0, 1);
    bw_put(w, 0, 1);
    let gr: u32 = g;
    let rr: u32 = r;
    let br: u32 = b;
    let ar: u32 = a;
    vp8l_simple1(w, gr);
    vp8l_simple1(w, rr);
    vp8l_simple1(w, br);
    vp8l_simple1(w, ar);
    vp8l_simple1(w, 0);
    bw_flush(w);
    out.clear();
    out.append(w.out[..]);
}

fn vp8l_2x2(out: u8[>..]&) {
    var w = BitWriter { .. };
    bw_put(w, 0x2F, 8);
    bw_put(w, 1, 14);
    bw_put(w, 1, 14);
    bw_put(w, 0, 1);
    bw_put(w, 0, 3);
    bw_put(w, 0, 1);
    bw_put(w, 0, 1);
    bw_put(w, 0, 1);
    vp8l_simple2(w, 10, 200);
    vp8l_simple2(w, 20, 150);
    vp8l_simple2(w, 30, 220);
    vp8l_simple1(w, 255);
    vp8l_simple1(w, 0);
    for i in 4 {
        bw_put(w, (i & 1) as! u32, 1);
        bw_put(w, ((i >> 1) & 1) as! u32, 1);
        bw_put(w, (i & 1) as! u32, 1);
    }
    bw_flush(w);
    out.clear();
    out.append(w.out[..]);
}

fn webp_chunk(out: u8[>..]&, tag: const u8[:], pay: const u8[:]) {
    out.append(tag);
    push_u32_le(out, pay.len as! u32);
    out.append(pay);
    if (pay.len & 1) != 0 { out.push(0); }
}

fn webp_wrap_riff(chunks: const u8[:], out: u8[>..]&) {
    out.clear();
    out.append("RIFF");
    push_u32_le(out, (chunks.len + 4) as! u32);
    out.append("WEBP");
    out.append(chunks);
}

fn assert_info(
    info:   const kometa_tv::AnimImageInfo&,
    fmt:    kometa_tv::AnimImageFormat,
    w:      i64,
    h:      i64,
    loops:  i32,
    frames: i32,
    alpha:  bool,
) {
    assert(info.format == fmt);
    assert(info.width == w);
    assert(info.height == h);
    assert(info.loop_count == loops);
    assert(info.frame_count == frames);
    assert(info.has_alpha == alpha);
}

fn assert_meta(meta: const kometa_tv::AnimFrameMeta&, delay_us: i64, pts_us: i64, idx: i32) {
    assert(meta.delay_us == delay_us);
    assert(meta.pts_us == pts_us);
    assert(meta.frame_index == idx);
}

fn test_probe() {
    assert(kometa_tv::anim_probe("GIF87a") == kometa_tv::AnimImageFormat.Gif);
    assert(kometa_tv::anim_probe("GIF89a") == kometa_tv::AnimImageFormat.Gif);
    assert(kometa_tv::anim_probe(PNG_SIG[..]) == kometa_tv::AnimImageFormat.Apng);
    var wb: u8[>..] = [];
    wb.append("RIFF");
    push_u32_le(wb, 4);
    wb.append("WEBP");
    assert(kometa_tv::anim_probe(wb[..]) == kometa_tv::AnimImageFormat.Webp);
    var empty: u8[0] = [];
    assert(kometa_tv::anim_probe(empty[..]) == kometa_tv::AnimImageFormat.Unknown);
    assert(kometa_tv::anim_probe("GIF89") == kometa_tv::AnimImageFormat.Unknown);
    assert(kometa_tv::anim_probe("RIFF0000AVI ") == kometa_tv::AnimImageFormat.Unknown);
    var dec = kometa_tv::AnimImageDecoder { .. };
    var canvas = kometa_tv::AnimCanvas { .. };
    var vp8 = kometa_video::Vp8Decoder { .. };
    var yuv = kometa_video::VideoFrame { .. };
    var meta = kometa_tv::AnimFrameMeta { .. };
    let info, st = kometa_tv::anim_init(dec, "NOPE", canvas);
    assert(info.format == kometa_tv::AnimImageFormat.Unknown);
    assert(st == kometa_tv::DemuxStatus.InvalidHeader);
    assert(kometa_tv::anim_next_frame(dec, "NOPE", canvas, vp8, yuv, meta) == kometa_tv::DemuxStatus.InvalidHeader);
}

fn test_gif_anim() {
    const GCT: u8[12] = [10, 20, 30, 200, 50, 10, 0, 180, 90, 40, 80, 220];
    var gif: u8[>..] = [];
    gif_hdr(gif, "GIF89a", 2, 2, 0x81, GCT[..]);
    gif_netscape(gif, 3);
    gif_gce(gif, 2, true, 5, 0);
    const F0: u8[4] = [1, 0, 2, 3];
    gif_frame(gif, 0, 0, 2, 2, false, 2, F0[..]);
    gif_gce(gif, 0, false, 7, 0);
    const F1: u8[1] = [2];
    gif_frame(gif, 1, 0, 1, 1, false, 2, F1[..]);
    gif.push(0x3B);

    var dec = kometa_tv::AnimImageDecoder { .. };
    var canvas = kometa_tv::AnimCanvas { .. };
    var vp8 = kometa_video::Vp8Decoder { .. };
    var yuv = kometa_video::VideoFrame { .. };
    var meta = kometa_tv::AnimFrameMeta { .. };
    let info, st = kometa_tv::anim_init(dec, gif[..], canvas);
    assert(kometa_tv::ok(st));
    assert_info(info, kometa_tv::AnimImageFormat.Gif, 2, 2, 3, 2, true);
    assert(info.duration_us == 120000);

    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, gif[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 50000, 0, 0);
    assert_px(canvas.rgba[..], 0, 200, 50, 10, 255);
    assert_px(canvas.rgba[..], 1, 0, 0, 0, 0);
    assert_px(canvas.rgba[..], 2, 0, 180, 90, 255);
    assert_px(canvas.rgba[..], 3, 40, 80, 220, 255);
    var snap0: u8[>..] = [];
    snap0.append(canvas.rgba[..]);

    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, gif[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 70000, 50000, 1);
    assert_px(canvas.rgba[..], 0, 0, 0, 0, 0);
    assert_px(canvas.rgba[..], 1, 0, 180, 90, 255);
    assert_px(canvas.rgba[..], 2, 0, 0, 0, 0);
    assert_px(canvas.rgba[..], 3, 0, 0, 0, 0);
    var snap1: u8[>..] = [];
    snap1.append(canvas.rgba[..]);
    assert(kometa_tv::anim_next_frame(dec, gif[..], canvas, vp8, yuv, meta) == kometa_tv::DemuxStatus.End);

    kometa_tv::anim_reset(dec, canvas);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, gif[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 50000, 0, 0);
    assert_eq_bytes(canvas.rgba[..], snap0[..]);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, gif[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 70000, 50000, 1);
    assert_eq_bytes(canvas.rgba[..], snap1[..]);
}

fn test_gif_prev_and_interlace() {
    const GCT: u8[12] = [10, 20, 30, 200, 50, 10, 0, 180, 90, 40, 80, 220];
    var gif: u8[>..] = [];
    gif_hdr(gif, "GIF89a", 2, 2, 0x81, GCT[..]);
    gif_gce(gif, 0, false, 4, 0);
    const P0: u8[4] = [1, 1, 1, 1];
    gif_frame(gif, 0, 0, 2, 2, false, 2, P0[..]);
    gif_gce(gif, 3, false, 4, 0);
    const P1: u8[1] = [2];
    gif_frame(gif, 0, 0, 1, 1, false, 2, P1[..]);
    gif_gce(gif, 0, false, 4, 0);
    const P2: u8[1] = [3];
    gif_frame(gif, 1, 0, 1, 1, false, 2, P2[..]);
    gif.push(0x3B);

    var dec = kometa_tv::AnimImageDecoder { .. };
    var canvas = kometa_tv::AnimCanvas { .. };
    var vp8 = kometa_video::Vp8Decoder { .. };
    var yuv = kometa_video::VideoFrame { .. };
    var meta = kometa_tv::AnimFrameMeta { .. };
    let _, st = kometa_tv::anim_init(dec, gif[..], canvas);
    assert(kometa_tv::ok(st));
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, gif[..], canvas, vp8, yuv, meta)));
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, gif[..], canvas, vp8, yuv, meta)));
    assert_px(canvas.rgba[..], 0, 0, 180, 90, 255);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, gif[..], canvas, vp8, yuv, meta)));
    assert_px(canvas.rgba[..], 0, 200, 50, 10, 255);
    assert_px(canvas.rgba[..], 1, 40, 80, 220, 255);

    var ilace: u8[>..] = [];
    gif_hdr(ilace, "GIF87a", 1, 5, 0x81, GCT[..]);
    const IPX: u8[5] = [1, 2, 3, 0, 1];
    gif_frame(ilace, 0, 0, 1, 5, true, 2, IPX[..]);
    ilace.push(0x3B);
    let info2, st2 = kometa_tv::anim_init(dec, ilace[..], canvas);
    assert(kometa_tv::ok(st2));
    assert_info(info2, kometa_tv::AnimImageFormat.Gif, 1, 5, 1, 1, false);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, ilace[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 100000, 0, 0);
    assert_px(canvas.rgba[..], 0, 200, 50, 10, 255);
    assert_px(canvas.rgba[..], 1, 10, 20, 30, 255);
    assert_px(canvas.rgba[..], 2, 40, 80, 220, 255);
    assert_px(canvas.rgba[..], 3, 200, 50, 10, 255);
    assert_px(canvas.rgba[..], 4, 0, 180, 90, 255);
    assert(kometa_tv::anim_next_frame(dec, ilace[..], canvas, vp8, yuv, meta) == kometa_tv::DemuxStatus.End);
}

fn test_apng_static() {
    var dec = kometa_tv::AnimImageDecoder { .. };
    var canvas = kometa_tv::AnimCanvas { .. };
    var vp8 = kometa_video::Vp8Decoder { .. };
    var yuv = kometa_video::VideoFrame { .. };
    var meta = kometa_tv::AnimFrameMeta { .. };

    var p6: u8[>..] = [];
    png_begin(p6, 2, 1, 8, 6);
    const R6: u8[9] = [0, 10, 20, 30, 255, 40, 50, 60, 128];
    png_push_data(p6, false, 0, R6[..]);
    png_empty_chunk(p6, "IEND");
    let i6, s6 = kometa_tv::anim_init(dec, p6[..], canvas);
    assert(kometa_tv::ok(s6));
    assert_info(i6, kometa_tv::AnimImageFormat.Apng, 2, 1, 1, 1, true);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, p6[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 0, 0, 0);
    assert_px(canvas.rgba[..], 0, 10, 20, 30, 255);
    assert_px(canvas.rgba[..], 1, 40, 50, 60, 128);
    assert(kometa_tv::anim_next_frame(dec, p6[..], canvas, vp8, yuv, meta) == kometa_tv::DemuxStatus.End);

    var p3: u8[>..] = [];
    png_begin(p3, 2, 1, 8, 3);
    const PLTE: u8[6] = [200, 10, 20, 30, 150, 40];
    const TRNS: u8[1] = [128];
    const R3:   u8[3] = [0, 0, 1];
    png_chunk(p3, "PLTE", PLTE[..]);
    png_chunk(p3, "tRNS", TRNS[..]);
    png_push_data(p3, false, 0, R3[..]);
    png_empty_chunk(p3, "IEND");
    let i3, s3 = kometa_tv::anim_init(dec, p3[..], canvas);
    assert(kometa_tv::ok(s3));
    assert_info(i3, kometa_tv::AnimImageFormat.Apng, 2, 1, 1, 1, true);
    assert(i3.duration_us == 0);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, p3[..], canvas, vp8, yuv, meta)));
    assert_px(canvas.rgba[..], 0, 200, 10, 20, 128);
    assert_px(canvas.rgba[..], 1, 30, 150, 40, 255);
}

fn test_apng_anim() {
    var ap: u8[>..] = [];
    png_begin(ap, 2, 1, 8, 6);
    var actl: u8[>..] = [];
    push_u32_be(actl, 4);
    push_u32_be(actl, 2);
    png_chunk(ap, "acTL", actl[..]);

    const F0: u8[9] = [0, 90, 120, 60, 255, 0, 0, 200, 255];
    const F1: u8[5] = [0, 210, 0, 30, 85];
    const F2: u8[5] = [0, 10, 20, 30, 128];
    const F3: u8[5] = [0, 7, 8, 9, 255];
    png_push_fctl(ap, 0, 2, 1, 0, 0, 3, 100, 0, 0);
    png_push_data(ap, false, 0, F0[..]);
    png_push_fctl(ap, 1, 1, 1, 0, 0, 1, 0, 2, 1);
    png_push_data(ap, true, 2, F1[..]);
    png_push_fctl(ap, 3, 1, 1, 1, 0, 2, 100, 1, 0);
    png_push_data(ap, true, 4, F2[..]);
    png_push_fctl(ap, 5, 1, 1, 0, 0, 4, 100, 0, 0);
    png_push_data(ap, true, 6, F3[..]);
    png_empty_chunk(ap, "IEND");

    var dec = kometa_tv::AnimImageDecoder { .. };
    var canvas = kometa_tv::AnimCanvas { .. };
    var vp8 = kometa_video::Vp8Decoder { .. };
    var yuv = kometa_video::VideoFrame { .. };
    var meta = kometa_tv::AnimFrameMeta { .. };
    let info, st = kometa_tv::anim_init(dec, ap[..], canvas);
    assert(kometa_tv::ok(st));
    assert_info(info, kometa_tv::AnimImageFormat.Apng, 2, 1, 2, 4, true);
    assert(info.duration_us == 100000);

    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, ap[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 30000, 0, 0);
    assert_px(canvas.rgba[..], 0, 90, 120, 60, 255);
    assert_px(canvas.rgba[..], 1, 0, 0, 200, 255);
    var s0: u8[>..] = [];
    s0.append(canvas.rgba[..]);

    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, ap[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 10000, 30000, 1);
    assert_px(canvas.rgba[..], 0, 130, 80, 50, 255);
    assert_px(canvas.rgba[..], 1, 0, 0, 200, 255);

    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, ap[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 20000, 40000, 2);
    assert_px(canvas.rgba[..], 0, 90, 120, 60, 255);
    assert_px(canvas.rgba[..], 1, 10, 20, 30, 128);

    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, ap[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 40000, 60000, 3);
    assert_px(canvas.rgba[..], 0, 7, 8, 9, 255);
    assert_px(canvas.rgba[..], 1, 0, 0, 0, 0);
    var s3: u8[>..] = [];
    s3.append(canvas.rgba[..]);
    assert(kometa_tv::anim_next_frame(dec, ap[..], canvas, vp8, yuv, meta) == kometa_tv::DemuxStatus.End);

    kometa_tv::anim_reset(dec, canvas);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, ap[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 30000, 0, 0);
    assert_eq_bytes(canvas.rgba[..], s0[..]);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, ap[..], canvas, vp8, yuv, meta)));
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, ap[..], canvas, vp8, yuv, meta)));
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, ap[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 40000, 60000, 3);
    assert_eq_bytes(canvas.rgba[..], s3[..]);
}

fn webp_vp8x(out: u8[>..]&, flags: u8, w: u32, h: u32) {
    var p: u8[>..] = [];
    p.push(flags);
    p.push(0);
    p.push(0);
    p.push(0);
    push_u24_le(p, w - 1);
    push_u24_le(p, h - 1);
    webp_chunk(out, "VP8X", p[..]);
}

fn webp_anmf(out: u8[>..]&, x: u32, y: u32, w: u32, h: u32, dur_ms: u32, flags: u8, sub: const u8[:]) {
    var p: u8[>..] = [];
    push_u24_le(p, x / 2);
    push_u24_le(p, y / 2);
    push_u24_le(p, w - 1);
    push_u24_le(p, h - 1);
    push_u24_le(p, dur_ms);
    p.push(flags);
    p.append(sub);
    webp_chunk(out, "ANMF", p[..]);
}

fn hex_nib(ch: u8) -> u8 {
    if ch >= '0' && ch <= '9' { return ch - '0'; }
    if ch >= 'a' && ch <= 'f' { return ch - 'a' + 10; }
    if ch >= 'A' && ch <= 'F' { return ch - 'A' + 10; }
    return 0;
}

fn hex_append(out: u8[>..]&, hex: const u8[:]) {
    let pairs = hex.len / 2;
    for i in pairs {
        out.push((hex_nib(hex[i * 2]) << 4) | hex_nib(hex[i * 2 + 1]));
    }
}

fn load_vp8_32x24(pkt: u8[>..]&) {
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

fn test_webp_static_and_anim() {
    var dec = kometa_tv::AnimImageDecoder { .. };
    var canvas = kometa_tv::AnimCanvas { .. };
    var vp8 = kometa_video::Vp8Decoder { .. };
    var yuv = kometa_video::VideoFrame { .. };
    var meta = kometa_tv::AnimFrameMeta { .. };

    var vp:  u8[>..] = [];
    var ch1: u8[>..] = [];
    var w1:  u8[>..] = [];
    vp8l_solid(1, 1, 0x12, 0x34, 0x56, 0x80, 1, vp);
    webp_chunk(ch1, "VP8L", vp[..]);
    webp_wrap_riff(ch1[..], w1);
    let i1, s1 = kometa_tv::anim_init(dec, w1[..], canvas);
    assert(kometa_tv::ok(s1));
    assert_info(i1, kometa_tv::AnimImageFormat.Webp, 1, 1, 1, 1, true);
    assert(i1.duration_us == 0);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, w1[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 0, 0, 0);
    assert_px(canvas.rgba[..], 0, 0x12, 0x34, 0x56, 0x80);
    assert(kometa_tv::anim_next_frame(dec, w1[..], canvas, vp8, yuv, meta) == kometa_tv::DemuxStatus.End);

    var ch2: u8[>..] = [];
    var w2:  u8[>..] = [];
    vp8l_2x2(vp);
    webp_chunk(ch2, "VP8L", vp[..]);
    webp_wrap_riff(ch2[..], w2);
    let i2, s2 = kometa_tv::anim_init(dec, w2[..], canvas);
    assert(kometa_tv::ok(s2));
    assert_info(i2, kometa_tv::AnimImageFormat.Webp, 2, 2, 1, 1, false);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, w2[..], canvas, vp8, yuv, meta)));
    assert_px(canvas.rgba[..], 0, 20, 10, 30, 255);
    assert_px(canvas.rgba[..], 1, 20, 200, 220, 255);
    assert_px(canvas.rgba[..], 2, 150, 10, 30, 255);
    assert_px(canvas.rgba[..], 3, 150, 200, 220, 255);

    var cha: u8[>..] = [];
    var wa:  u8[>..] = [];
    webp_vp8x(cha, 0x12, 2, 2);
    var anim_p: u8[>..] = [];
    const BG: u8[4] = [30, 60, 90, 255];
    anim_p.append(BG[..]);
    push_u16_le(anim_p, 5);
    webp_chunk(cha, "ANIM", anim_p[..]);
    var sub0: u8[>..] = [];
    vp8l_solid(2, 2, 255, 0, 0, 128, 1, vp);
    webp_chunk(sub0, "VP8L", vp[..]);
    webp_anmf(cha, 0, 0, 2, 2, 40, 0x03, sub0[..]);
    var sub1: u8[>..] = [];
    vp8l_solid(1, 1, 210, 0, 30, 85, 1, vp);
    webp_chunk(sub1, "VP8L", vp[..]);
    webp_anmf(cha, 0, 0, 1, 1, 25, 0x00, sub1[..]);
    webp_wrap_riff(cha[..], wa);

    let ia, sa = kometa_tv::anim_init(dec, wa[..], canvas);
    assert(kometa_tv::ok(sa));
    assert_info(ia, kometa_tv::AnimImageFormat.Webp, 2, 2, 5, 2, true);
    assert(ia.duration_us == 65000);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, wa[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 40000, 0, 0);
    assert_px(canvas.rgba[..], 0, 255, 0, 0, 128);
    assert_px(canvas.rgba[..], 1, 255, 0, 0, 128);
    var snap0: u8[>..] = [];
    snap0.append(canvas.rgba[..]);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, wa[..], canvas, vp8, yuv, meta)));
    assert_meta(meta, 25000, 40000, 1);
    assert_px(canvas.rgba[..], 0, 130, 40, 30, 255);
    assert_px(canvas.rgba[..], 1, 90, 60, 30, 255);
    var snap1: u8[>..] = [];
    snap1.append(canvas.rgba[..]);
    assert(kometa_tv::anim_next_frame(dec, wa[..], canvas, vp8, yuv, meta) == kometa_tv::DemuxStatus.End);

    kometa_tv::anim_reset(dec, canvas);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, wa[..], canvas, vp8, yuv, meta)));
    assert_eq_bytes(canvas.rgba[..], snap0[..]);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, wa[..], canvas, vp8, yuv, meta)));
    assert_eq_bytes(canvas.rgba[..], snap1[..]);
}

fn build_alph_vp8_webp(filt: u8, out: u8[>..]&) {
    var ch: u8[>..] = [];
    webp_vp8x(ch, 0x10, 32, 24);
    var al: u8[>..] = [];
    al.resize(769, 0);
    al[0] = filt << 2;
    if filt == 0 {
        al[1] = 100;
        al[2] = 150;
        al[3] = 200;
    } else {
        al[1] = 100;
        al[2] = 10;
        al[3] = 20;
        al[33] = 5;
        al[34] = 3;
    }
    webp_chunk(ch, "ALPH", al[..]);
    var kf: u8[>..] = [];
    load_vp8_32x24(kf);
    webp_chunk(ch, "VP8 ", kf[..]);
    webp_wrap_riff(ch[..], out);
}

fn test_webp_alph_vp8() {
    var dec = kometa_tv::AnimImageDecoder { .. };
    var canvas = kometa_tv::AnimCanvas { .. };
    var yuv = kometa_video::VideoFrame { .. };
    var meta = kometa_tv::AnimFrameMeta { .. };

    var w0: u8[>..] = [];
    build_alph_vp8_webp(0, w0);
    var vp8_0 = kometa_video::Vp8Decoder { .. };
    let i0, s0 = kometa_tv::anim_init(dec, w0[..], canvas);
    assert(kometa_tv::ok(s0));
    assert_info(i0, kometa_tv::AnimImageFormat.Webp, 32, 24, 1, 1, true);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, w0[..], canvas, vp8_0, yuv, meta)));
    assert(canvas.rgba[3] == 100 && canvas.rgba[7] == 150 && canvas.rgba[11] == 200);

    var w1: u8[>..] = [];
    build_alph_vp8_webp(1, w1);
    var vp8_1 = kometa_video::Vp8Decoder { .. };
    let i1, s1 = kometa_tv::anim_init(dec, w1[..], canvas);
    assert(kometa_tv::ok(s1));
    assert_info(i1, kometa_tv::AnimImageFormat.Webp, 32, 24, 1, 1, true);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, w1[..], canvas, vp8_1, yuv, meta)));
    assert(canvas.rgba[3] == 100 && canvas.rgba[7] == 110 && canvas.rgba[11] == 130);
    assert(canvas.rgba[32 * 4 + 3] == 105 && canvas.rgba[33 * 4 + 3] == 108);
}

fn main() {
    test_probe();
    test_gif_anim();
    test_gif_prev_and_interlace();
    test_apng_static();
    test_apng_anim();
    test_webp_static_and_anim();
    test_webp_alph_vp8();
    print("media anim tests ok\n");
}
