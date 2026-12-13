// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec av1 grain tests ok

import std;
import kometa_video from "..";

fn write_px(buf: u8[:], off: i64, v: i32, is_10: bool) {
    if is_10 {
        buf[off] = (v & 255) as! u8;
        buf[off + 1] = ((v >> 8) & 3) as! u8;
        return;
    }
    buf[off] = (v & 255) as! u8;
}

fn read_px(buf: const u8[:], off: i64, is_10: bool) -> i32 {
    if is_10 {
        let lo: i32 = buf[off];
        let hi: i32 = buf[off + 1];
        return lo | (hi << 8);
    }
    let v: i32 = buf[off];
    return v;
}

fn fill_plane_pat(buf: u8[:], stride: i64, w: i64, h: i64, base: i32, mx: i32, my: i32, is_10: bool) {
    let pb:   i64 = if is_10 { 2 } else { 1 };
    let mask: i32 = if is_10 { 1023 } else { 255 };
    for r in h {
        let row = r * stride;
        let ri = r as! i32;
        for c in w {
            let v = (base + ri * my + (c as! i32) * mx) & mask;
            write_px(buf, row + c * pb, v, is_10);
        }
    }
}

fn init_frame_pat(
    f:  kometa_video::VideoFrame&, w: i64, h: i64, fmt: kometa_video::PixelFormat,
    yv: i32, uv: i32, vv: i32, pat: i32,
) {
    assert(kometa_video::alloc_frame(f, w, h, fmt, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited).ok());
    let is_10 = fmt == kometa_video::PixelFormat.Yuv420p10le;
    fill_plane_pat(f.y_data[..], f.y_stride, w, h, yv, pat * 3, pat * 7, is_10);
    if f.chroma_width > 0 && f.chroma_height > 0 {
        fill_plane_pat(f.u_data[..], f.uv_stride, f.chroma_width, f.chroma_height, uv, pat, pat * 5, is_10);
        fill_plane_pat(f.v_data[..], f.uv_stride, f.chroma_width, f.chroma_height, vv, pat * 5, pat, is_10);
    }
}

fn count_diffs(a: const u8[:], b: const u8[:], stride: i64, w: i64, h: i64, is_10: bool) -> i64 {
    let pb: i64 = if is_10 { 2 } else { 1 };
    var diffs: i64 = 0;
    for r in h {
        let row = r * stride;
        for c in w {
            let off = row + c * pb;
            if read_px(a, off, is_10) != read_px(b, off, is_10) { diffs += 1; }
        }
    }
    return diffs;
}

fn make_base_grain(seed: u16) -> kometa_video::Av1FilmGrainParams {
    var g = kometa_video::Av1FilmGrainParams {};
    g.apply_grain = true;
    g.grain_seed = seed;
    g.update_grain = true;
    g.num_y_points = 2;
    g.point_y_val[0] = 0;
    g.point_y_val[1] = 255;
    g.point_y_scale[0] = 96;
    g.point_y_scale[1] = 96;
    g.chroma_scaling_from_luma = true;
    g.ar_coeff_shift_minus_6 = 1;
    return g;
}

fn test_prng_and_gaussian_table() {
    assert(kometa_video::AV1_GAUSSIAN_SEQUENCE.len == 2048);
    assert(kometa_video::AV1_GAUSSIAN_SEQUENCE[0] == 56 && kometa_video::AV1_GAUSSIAN_SEQUENCE[1] == 568);
    assert(kometa_video::AV1_GAUSSIAN_SEQUENCE[2] == -180 && kometa_video::AV1_GAUSSIAN_SEQUENCE[3] == 172);
    assert(kometa_video::AV1_GAUSSIAN_SEQUENCE[2044] == 288 && kometa_video::AV1_GAUSSIAN_SEQUENCE[2047] == -484);

    var pos_cnt: i32 = 0;
    var neg_cnt: i32 = 0;
    for i in 2048 {
        let v: i32 = kometa_video::AV1_GAUSSIAN_SEQUENCE[i];
        assert((v & 3) == 0 && v >= -1752 && v <= 1688);
        if v > 0 { pos_cnt += 1; }
        if v < 0 { neg_cnt += 1; }
    }
    assert(pos_cnt > 700 && neg_cnt > 700);

    var s: u16 = 0x1234;
    assert(kometa_video::av1_get_random_number(0, s) == 0 && s == 0x1234);
    assert(kometa_video::av1_get_random_number(17, s) == 0 && s == 0x1234);
    assert(kometa_video::av1_get_random_number(16, s) == 0x891a && s == 0x891a);
    assert(kometa_video::av1_get_random_number(11, s) == 548 && s == 0x448d);
    assert(kometa_video::av1_get_random_number(8, s) == 0x22 && s == 0x2246);

    var s0: u16 = 0;
    assert(kometa_video::av1_get_random_number(11, s0) == 0 && s0 == 0);
    for _ in 256 {
        let r11 = kometa_video::av1_get_random_number(11, s);
        assert(r11 >= 0 && r11 < 2048);
        let r8 = kometa_video::av1_get_random_number(8, s);
        assert(r8 >= 0 && r8 < 256);
    }
}

fn test_apply_grain_noop() {
    var f8 = kometa_video::VideoFrame { .. };
    var ref8 = kometa_video::VideoFrame { .. };
    init_frame_pat(f8, 40, 40, kometa_video::PixelFormat.Yuv420p, 40, 90, 160, 1);
    init_frame_pat(ref8, 40, 40, kometa_video::PixelFormat.Yuv420p, 40, 90, 160, 1);

    var g = make_base_grain(0x1357);
    g.apply_grain = false;
    assert(kometa_video::av1_apply_film_grain(g, f8, false, 1, 1).ok());
    assert(count_diffs(f8.y_data[..], ref8.y_data[..], f8.y_stride, 40, 40, false) == 0);
    assert(count_diffs(f8.u_data[..], ref8.u_data[..], f8.uv_stride, 20, 20, false) == 0);
    assert(count_diffs(f8.v_data[..], ref8.v_data[..], f8.uv_stride, 20, 20, false) == 0);

    var f10 = kometa_video::VideoFrame { .. };
    var ref10 = kometa_video::VideoFrame { .. };
    init_frame_pat(f10, 40, 40, kometa_video::PixelFormat.Yuv420p10le, 200, 400, 700, 3);
    init_frame_pat(ref10, 40, 40, kometa_video::PixelFormat.Yuv420p10le, 200, 400, 700, 3);
    assert(kometa_video::av1_apply_film_grain(g, f10, false, 1, 1).ok());
    assert(count_diffs(f10.y_data[..], ref10.y_data[..], f10.y_stride, 40, 40, true) == 0);
    assert(count_diffs(f10.u_data[..], ref10.u_data[..], f10.uv_stride, 20, 20, true) == 0);
    assert(count_diffs(f10.v_data[..], ref10.v_data[..], f10.uv_stride, 20, 20, true) == 0);

    var g_empty = kometa_video::Av1FilmGrainParams {};
    g_empty.apply_grain = true;
    g_empty.grain_seed = 0x9999;
    assert(kometa_video::av1_apply_film_grain(g_empty, f8, false, 1, 1).ok());
    assert(count_diffs(f8.y_data[..], ref8.y_data[..], f8.y_stride, 40, 40, false) == 0);
}

fn run_lag_case(f: kometa_video::VideoFrame&, lag: i32, c3: i8, c11: i8, c23: i8) {
    init_frame_pat(f, 40, 40, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    var g = make_base_grain(0x4242);
    g.ar_coeff_lag = lag;
    g.ar_coeffs_y[3] = c3; g.ar_coeffs_y[11] = c11; g.ar_coeffs_y[23] = c23;
    assert(kometa_video::av1_apply_film_grain(g, f, false, 1, 1).ok());
}

fn split_border_diffs(a: const u8[:], b: const u8[:], stride: i64, w: i64, h: i64, blk: i64, band: i64) -> i64, i64 {
    var border: i64 = 0; var interior: i64 = 0;
    for y in h {
        let row = y * stride;
        for x in w {
            if a[row + x] != b[row + x] {
                if (x >= blk && x < blk + band) || (y >= blk && y < blk + band) { border += 1; } else { interior += 1; }
            }
        }
    }
    return border, interior;
}

fn test_ar_lags_seed_and_overlap() {
    var f1 = kometa_video::VideoFrame { .. }; var f2 = kometa_video::VideoFrame { .. }; var f3 = kometa_video::VideoFrame { .. };
    init_frame_pat(f1, 40, 40, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    init_frame_pat(f2, 40, 40, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    init_frame_pat(f3, 40, 40, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    var ga = make_base_grain(0x4242); ga.ar_coeff_lag = 2;
    ga.ar_coeffs_y[0] = 32; ga.ar_coeffs_y[11] = -24; ga.ar_coeffs_cb[0] = 16; ga.ar_coeffs_cr[0] = -16;
    var gb = ga; gb.grain_seed = 0x4243;
    assert(kometa_video::av1_apply_film_grain(ga, f1, false, 1, 1).ok());
    assert(kometa_video::av1_apply_film_grain(ga, f2, false, 1, 1).ok());
    assert(kometa_video::av1_apply_film_grain(gb, f3, false, 1, 1).ok());
    assert(count_diffs(f1.y_data[..], f2.y_data[..], f1.y_stride, 40, 40, false) == 0);
    assert(count_diffs(f1.u_data[..], f2.u_data[..], f1.uv_stride, 20, 20, false) == 0);
    assert(count_diffs(f1.y_data[..], f3.y_data[..], f1.y_stride, 40, 40, false) > 0);
    assert(count_diffs(f1.u_data[..], f3.u_data[..], f1.uv_stride, 20, 20, false) > 0);

    init_frame_pat(f3, 40, 40, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    run_lag_case(f1, 0, 48, 48, 48); run_lag_case(f2, 0, 0, 0, 0);
    assert(count_diffs(f1.y_data[..], f3.y_data[..], f1.y_stride, 40, 40, false) > 0);
    assert(count_diffs(f1.y_data[..], f2.y_data[..], f1.y_stride, 40, 40, false) == 0);
    run_lag_case(f1, 1, 48, 0, 0); run_lag_case(f2, 1, 0, 0, 0);
    assert(count_diffs(f1.y_data[..], f2.y_data[..], f1.y_stride, 40, 40, false) > 0);
    run_lag_case(f1, 2, 0, 48, 0); run_lag_case(f2, 2, 0, 0, 0);
    assert(count_diffs(f1.y_data[..], f2.y_data[..], f1.y_stride, 40, 40, false) > 0);
    run_lag_case(f1, 3, 0, 0, 48); run_lag_case(f2, 3, 0, 0, 0);
    assert(count_diffs(f1.y_data[..], f2.y_data[..], f1.y_stride, 40, 40, false) > 0);

    var g_no = make_base_grain(0x7711); var g_ov = g_no; g_ov.overlap_flag = true;
    init_frame_pat(f1, 40, 40, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    init_frame_pat(f2, 40, 40, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    assert(kometa_video::av1_apply_film_grain(g_no, f1, false, 1, 1).ok());
    assert(kometa_video::av1_apply_film_grain(g_ov, f2, false, 1, 1).ok());
    let yb, yi = split_border_diffs(f1.y_data[..], f2.y_data[..], f1.y_stride, 40, 40, 32, 2);
    let ub, ui = split_border_diffs(f1.u_data[..], f2.u_data[..], f1.uv_stride, 20, 20, 16, 1);
    assert(yb > 0); assert(yi == 0); assert(ub > 0); assert(ui == 0);
}

fn plane_min_max(buf: const u8[:], stride: i64, w: i64, h: i64, is_10: bool) -> i32, i32 {
    let pb: i64 = if is_10 { 2 } else { 1 };
    var lo: i32 = 4096; var hi: i32 = -1;
    for r in h {
        let row = r * stride;
        for c in w {
            let v = read_px(buf, row + c * pb, is_10);
            if v < lo { lo = v; }
            if v > hi { hi = v; }
        }
    }
    return lo, hi;
}

fn fill_extreme_split(f: kometa_video::VideoFrame&, fmt: kometa_video::PixelFormat, is_10: bool) {
    assert(kometa_video::alloc_frame(f, 40, 40, fmt, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited).ok());
    let hi: i32 = if is_10 { 1023 } else { 255 };
    let pb: i64 = if is_10 { 2 } else { 1 };
    for r in f.height {
        let row = r * f.y_stride;
        for c in f.width {
            let v: i32 = if ((r + c) & 1) == 0 { 0 } else { hi };
            write_px(f.y_data[..], row + c * pb, v, is_10);
        }
    }
    for r in f.chroma_height {
        let row = r * f.uv_stride;
        for c in f.chroma_width {
            let v: i32 = if ((r + c) & 1) == 0 { 0 } else { hi };
            write_px(f.u_data[..], row + c * pb, v, is_10); write_px(f.v_data[..], row + c * pb, v, is_10);
        }
    }
}

fn test_chroma_formats_and_clip() {
    var f_luma = kometa_video::VideoFrame { .. }; var f_exp = kometa_video::VideoFrame { .. }; var f_ref = kometa_video::VideoFrame { .. };
    init_frame_pat(f_luma, 36, 36, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    init_frame_pat(f_exp, 36, 36, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    init_frame_pat(f_ref, 36, 36, kometa_video::PixelFormat.Yuv420p, 128, 128, 128, 0);
    let g_luma = make_base_grain(0x3141);
    var g_exp = g_luma; g_exp.chroma_scaling_from_luma = false;
    g_exp.num_cb_points = 2; g_exp.point_cb_val[0] = 0; g_exp.point_cb_val[1] = 255;
    g_exp.point_cb_scale[0] = 0; g_exp.point_cb_scale[1] = 200;
    g_exp.cb_mult = 224; g_exp.cb_luma_mult = 192; g_exp.cb_offset = 192;
    assert(kometa_video::av1_apply_film_grain(g_luma, f_luma, false, 1, 1).ok());
    assert(kometa_video::av1_apply_film_grain(g_exp, f_exp, false, 1, 1).ok());
    assert(count_diffs(f_luma.y_data[..], f_exp.y_data[..], f_luma.y_stride, 36, 36, false) == 0);
    assert(count_diffs(f_luma.u_data[..], f_ref.u_data[..], f_luma.uv_stride, 18, 18, false) > 0);
    assert(count_diffs(f_luma.v_data[..], f_ref.v_data[..], f_luma.uv_stride, 18, 18, false) > 0);
    assert(count_diffs(f_exp.u_data[..], f_ref.u_data[..], f_exp.uv_stride, 18, 18, false) > 0);
    assert(count_diffs(f_exp.u_data[..], f_luma.u_data[..], f_exp.uv_stride, 18, 18, false) > 0);
    assert(count_diffs(f_exp.v_data[..], f_ref.v_data[..], f_exp.uv_stride, 18, 18, false) == 0);

    init_frame_pat(f_luma, 36, 36, kometa_video::PixelFormat.Gray8, 128, 0, 0, 0);
    init_frame_pat(f_ref, 36, 36, kometa_video::PixelFormat.Gray8, 128, 0, 0, 0);
    assert(kometa_video::av1_apply_film_grain(g_luma, f_luma, true, 1, 1).ok());
    assert(f_luma.u_data.len == 0); assert(f_luma.v_data.len == 0);
    assert(count_diffs(f_luma.y_data[..], f_ref.y_data[..], f_luma.y_stride, 36, 36, false) > 0);

    init_frame_pat(f_luma, 40, 40, kometa_video::PixelFormat.Yuv420p10le, 512, 512, 512, 0);
    init_frame_pat(f_ref, 40, 40, kometa_video::PixelFormat.Yuv420p10le, 512, 512, 512, 0);
    var g10 = make_base_grain(0x6677); g10.ar_coeff_lag = 1; g10.ar_coeffs_y[0] = 24; g10.ar_coeffs_cb[0] = 16; g10.ar_coeffs_cr[0] = -16;
    assert(kometa_video::av1_apply_film_grain(g10, f_luma, false, 1, 1).ok());
    assert(count_diffs(f_luma.y_data[..], f_ref.y_data[..], f_luma.y_stride, 40, 40, true) > 0);
    assert(count_diffs(f_luma.u_data[..], f_ref.u_data[..], f_luma.uv_stride, 20, 20, true) > 0);
    let ylo10, yhi10 = plane_min_max(f_luma.y_data[..], f_luma.y_stride, 40, 40, true);
    assert(ylo10 >= 0); assert(yhi10 <= 1023);

    var gc = make_base_grain(0x2468); gc.point_y_scale[0] = 128; gc.point_y_scale[1] = 128; gc.clip_to_restricted_range = true;
    fill_extreme_split(f_luma, kometa_video::PixelFormat.Yuv420p, false);
    assert(kometa_video::av1_apply_film_grain(gc, f_luma, false, 1, 1).ok());
    let ylo8, yhi8 = plane_min_max(f_luma.y_data[..], f_luma.y_stride, 40, 40, false);
    let ulo8, uhi8 = plane_min_max(f_luma.u_data[..], f_luma.uv_stride, 20, 20, false);
    let vlo8, vhi8 = plane_min_max(f_luma.v_data[..], f_luma.uv_stride, 20, 20, false);
    assert(ylo8 >= 16); assert(yhi8 <= 235); assert(ulo8 >= 16); assert(uhi8 <= 240); assert(vlo8 >= 16); assert(vhi8 <= 240);

    fill_extreme_split(f_luma, kometa_video::PixelFormat.Yuv420p10le, true);
    assert(kometa_video::av1_apply_film_grain(gc, f_luma, false, 1, 1).ok());
    let ylo10c, yhi10c = plane_min_max(f_luma.y_data[..], f_luma.y_stride, 40, 40, true);
    let ulo10c, uhi10c = plane_min_max(f_luma.u_data[..], f_luma.uv_stride, 20, 20, true);
    assert(ylo10c >= 64); assert(yhi10c <= 940); assert(ulo10c >= 64); assert(uhi10c <= 960);

    gc.clip_to_restricted_range = false;
    fill_extreme_split(f_luma, kometa_video::PixelFormat.Yuv420p, false);
    assert(kometa_video::av1_apply_film_grain(gc, f_luma, false, 1, 1).ok());
    let ylo_f, yhi_f = plane_min_max(f_luma.y_data[..], f_luma.y_stride, 40, 40, false);
    assert(ylo_f < 16); assert(yhi_f > 235);
}

fn push_bits(buf: u8[:], bit_pos: i64&, val: i32, n: i32) {
    for i in n {
        let b = (val >> ((n - 1 - i) as! u32)) & 1;
        let idx = bit_pos >> 3;
        let cur: i32 = buf[idx];
        buf[idx] = (cur | (b << ((7 - (bit_pos & 7)) as! u32))) as! u8;
        bit_pos += 1;
    }
}

fn test_parse_gmv_and_grain() {
    var seq = kometa_video::Av1SequenceHeader {};
    seq.film_grain_present = true; seq.ss_hor = 1; seq.ss_ver = 1;
    var refs: kometa_video::Av1RefMeta[8] = [kometa_video::Av1RefMeta {}; 8];
    var hdr_k = kometa_video::Av1FrameHeader {};
    hdr_k.frame_type = kometa_video::AV1_FRAME_KEY; hdr_k.show_frame = true;
    var pkt: u8[40] = [0; 40]; var bp: i64 = 0;
    push_bits(pkt[..], bp, 1, 1); push_bits(pkt[..], bp, 0xA55A, 16);
    push_bits(pkt[..], bp, 2, 4); push_bits(pkt[..], bp, 16, 8); push_bits(pkt[..], bp, 40, 8); push_bits(pkt[..], bp, 235, 8); push_bits(pkt[..], bp, 80, 8);
    push_bits(pkt[..], bp, 0, 1); push_bits(pkt[..], bp, 1, 4); push_bits(pkt[..], bp, 128, 8); push_bits(pkt[..], bp, 50, 8);
    push_bits(pkt[..], bp, 1, 4); push_bits(pkt[..], bp, 64, 8); push_bits(pkt[..], bp, 30, 8);
    push_bits(pkt[..], bp, 1, 2); push_bits(pkt[..], bp, 1, 2);
    push_bits(pkt[..], bp, 138, 8); push_bits(pkt[..], bp, 123, 8); push_bits(pkt[..], bp, 128, 8); push_bits(pkt[..], bp, 148, 8);
    push_bits(pkt[..], bp, 129, 8); push_bits(pkt[..], bp, 127, 8); push_bits(pkt[..], bp, 128, 8); push_bits(pkt[..], bp, 130, 8); push_bits(pkt[..], bp, 126, 8);
    push_bits(pkt[..], bp, 131, 8); push_bits(pkt[..], bp, 125, 8); push_bits(pkt[..], bp, 128, 8); push_bits(pkt[..], bp, 128, 8); push_bits(pkt[..], bp, 132, 8);
    push_bits(pkt[..], bp, 2, 2); push_bits(pkt[..], bp, 1, 2);
    push_bits(pkt[..], bp, 128, 8); push_bits(pkt[..], bp, 64, 8); push_bits(pkt[..], bp, 256, 9);
    push_bits(pkt[..], bp, 96, 8); push_bits(pkt[..], bp, 32, 8); push_bits(pkt[..], bp, 200, 9);
    push_bits(pkt[..], bp, 1, 1); push_bits(pkt[..], bp, 1, 1);

    var br = kometa_video::Av1BitReader {}; kometa_video::av1_br_init(br);
    assert(kometa_video::av1_parse_gmv_and_grain(seq, hdr_k, refs[..], br, pkt[..]));
    assert(br.bit_pos == bp); assert(!br.overread); assert(hdr_k.film_grain_present); assert(hdr_k.film_grain.grain_seed == 0xA55A);
    assert(hdr_k.film_grain.num_y_points == 2); assert(hdr_k.film_grain.point_y_val[0] == 16); assert(hdr_k.film_grain.point_y_scale[1] == 80);
    assert(!hdr_k.film_grain.chroma_scaling_from_luma); assert(hdr_k.film_grain.num_cb_points == 1); assert(hdr_k.film_grain.point_cb_scale[0] == 50);
    assert(hdr_k.film_grain.num_cr_points == 1); assert(hdr_k.film_grain.point_cr_val[0] == 64); assert(hdr_k.film_grain.ar_coeff_lag == 1);
    assert(hdr_k.film_grain.ar_coeffs_y[0] == 10); assert(hdr_k.film_grain.ar_coeffs_y[1] == -5); assert(hdr_k.film_grain.ar_coeffs_y[3] == 20);
    assert(hdr_k.film_grain.ar_coeffs_cb[4] == -2); assert(hdr_k.film_grain.ar_coeffs_cr[1] == -3); assert(hdr_k.film_grain.ar_coeffs_cr[4] == 4);
    assert(hdr_k.film_grain.cb_offset == 256); assert(hdr_k.film_grain.cr_offset == 200);
    assert(hdr_k.film_grain.overlap_flag); assert(hdr_k.film_grain.clip_to_restricted_range);

    refs[3].valid = true; refs[3].film_grain = hdr_k.film_grain;
    var hdr_i = kometa_video::Av1FrameHeader {};
    hdr_i.frame_type = kometa_video::AV1_FRAME_INTER; hdr_i.show_frame = true;
    const PKT_INH: u8[4] = [0x01, 0xBE, 0xEF, 0x30];
    kometa_video::av1_br_init(br);
    assert(kometa_video::av1_parse_gmv_and_grain(seq, hdr_i, refs[..], br, PKT_INH[..]));
    assert(br.bit_pos == 28); assert(hdr_i.gmv[0].wm_type == kometa_video::AV1_WM_IDENTITY); assert(hdr_i.gmv[6].wm_type == kometa_video::AV1_WM_IDENTITY);
    assert(hdr_i.film_grain_present); assert(!hdr_i.film_grain.update_grain); assert(hdr_i.film_grain.ref_idx == 3); assert(hdr_i.film_grain.grain_seed == 0xBEEF);
    assert(hdr_i.film_grain.ar_coeffs_y[0] == 10); assert(hdr_i.film_grain.cb_offset == 256); assert(hdr_i.film_grain.overlap_flag);

    refs[3].valid = false; kometa_video::av1_br_init(br);
    assert(!kometa_video::av1_parse_gmv_and_grain(seq, hdr_i, refs[..], br, PKT_INH[..]));
    const PKT_OFF: u8[1] = [0x00]; kometa_video::av1_br_init(br);
    assert(kometa_video::av1_parse_gmv_and_grain(seq, hdr_k, refs[..], br, PKT_OFF[..]));
    assert(!hdr_k.film_grain_present); assert(!hdr_k.film_grain.apply_grain);
}

var g_dec:  kometa_video::Av1Decoder     = kometa_video::Av1Decoder {};
var g_work: kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_rf:   kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_wm:   kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_lr:   kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_frm:  kometa_video::VideoFrame     = kometa_video::VideoFrame { .. };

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

fn crc32_plane(crc: u32, data: const u8[:], base: i64, stride: i64, w: i64, h: i64) -> u32 {
    var c = crc;
    for r in h {
        let off = base + r * stride;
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

fn yuv420_crc32(
    y: const u8[:], y_off: i64, y_stride: i64,
    u: const u8[:], u_off: i64, uv_stride: i64,
    v: const u8[:], v_off: i64,
    w: i64, h: i64,
) -> u32 {
    var crc: u32 = 0xFFFFFFFF;
    crc = crc32_plane(crc, y, y_off, y_stride, w, h);
    let cw = (w + 1) >> 1;
    let ch = (h + 1) >> 1;
    crc = crc32_plane(crc, u, u_off, uv_stride, cw, ch);
    crc = crc32_plane(crc, v, v_off, uv_stride, cw, ch);
    return ~crc;
}

fn count_plane_diffs(
    a: const u8[:], a_off: i64, a_stride: i64,
    b: const u8[:], b_off: i64, b_stride: i64,
    w: i64, h: i64,
) -> i64 {
    var diffs: i64 = 0;
    for r in h {
        let ra = a_off + r * a_stride;
        let rb = b_off + r * b_stride;
        for c in w {
            if a[ra + c] != b[rb + c] { diffs += 1; }
        }
    }
    return diffs;
}

fn append_gop0_tiles(pkt: u8[>..]&) {
    hex_append(pkt, "da6aa2c0b00d7034fab4129d3c82d26191ef24dd6da3f3244587d07035593dd3093e54a089de747d407fb31584727efac59ea01d789b2ef763e4b72fa412");
    hex_append(pkt, "0708ea75d40e7c63d7f11943a57a1d21c85071f7efe4ba2db66ed95248bd1035055540119e44db6abec760fd6c779a4f4be6c28d14f161b061d41ed56750e66fcf250e133666f2f0313134c41c8121389df1a71b73220465a667");
    hex_append(pkt, "fe3c1408ec6d8cf6364561530745c536009253083f7f207b24ed6264babc963340d32a806191766daf5f03414e398fb83d22828c3c8baeb1073378b6caf475db381d3314a2d4b4138fb2377ca113a3e821e11f1857cd80040938");
    hex_append(pkt, "004491c0106c3523297ac999696e9f86412c33e860b375fbf1b6cf9a4f0b58df4003f391494216e233dce5917264281b02e9608dc10766d0e02b5f517c60cc5d386bd5e3fac69570f228c82316b4052a9fb75e3f7fcfe41b15dc");
    hex_append(pkt, "fc234c99356b4b5779e81b57a3614f4fffadf454fbb21f225f80ed06fefe1ad0c39303d6534a41404eecd3e6145a4a6227d44a5102e880c22e73b12a6c8ee07bc36c0f1db720757fc5521ab3b85118675102dee5e69736d3557e");
    hex_append(pkt, "f33dccf4217afa0d6df2a2226415092c8591cd88cdc19d7ee02f9c78f332936bffaee6dac7a4d13dfa3d383da7af143b2daf087f46d433514789b1ddc6281d6ee3cbb6f1d5f3ff678b60519c6719d950b7cbdb10ce82c7e77818");
    hex_append(pkt, "25a9085871633173ad582f9728d142c9c2ee397fdb871aa169cbab504f8c87d07276b190eb7070204d0f3c7f8a84fd1a494d2904477a6b93cfa65e99c1b5ad02230bd98431a72f6d556fd362dee21c9b3bbd62fb325c2ff4a651");
    hex_append(pkt, "1beeb246b7cd52e872b734c692afcd8561b8f0fb9b631c7ffafa65659a23c410e3ef4a839ff3be539738f7119b1bf203ae87b49897be2f2b89ba7a249994c7d0d7cf07fd7ec42b93a4fd1ecd5ba3fdbee2f5ea49285347554167");
    hex_append(pkt, "92439e999fdcd82f7bb69c77d2200e1968ada685fcea74ceab999de17100ca4a23fc62955104d785363c82a94eed83198081e6da915207b1cfe04546e7cae44112622eb07860149ec8113ea3324a5406d3bd99907468d6829219");
    hex_append(pkt, "06ffcb7b5f1d8e3fbbe17911f024352cea963cf55b4f902ae157877e962d712c0f47f6b8131f620e81dcc4ac830a84b47d274ef423285178699eca770c1113e8e3ed31e662f23d5e262afcaa3e47847a09d564228adaa6f63626");
    hex_append(pkt, "80c975d81c0300e2d5bab3bebe5daf5da49452244cd9b805ef3927a47c171d8c81107576dbeb9248d5d897854bed9bc2fa7238a412b99a28213922e7bd641ff021211dfeb5501506456b9ef0c86780f9f946d6c1af54f06ff4b6");
    hex_append(pkt, "e0d9be89efb8252dd0e277b1ab5dfeb043923b2aebba689e8780466c179443c679aaf3892c0c4e2931b16ac7be4e0c224755fafcd780316087c063dbc44a443af3137bb2e3509c8773eb3712c2d058de16693b420b4326a48923");
    hex_append(pkt, "2075b30f92f19fbdad3768766d0b964c9f077eea86cfb459b211370537b5ded3e9be254973317226fb7a1a2ecafb0701572a8d658c687fb03fc19de82af77028244f23344c710f937f0cda773a1a8b695d85393a77c6612529c0");
    hex_append(pkt, "b2d9afaaa4b0f9a48dac460ac101f3e13057a6d92fb11dcddac19aa6d0b234e80476e6cb88b5fc4208bce019bc469d5ea6b8cc93003a64d28582878202af1ccfef1b17a426535ab3b44d4906030f6454a76e36de4b6240f2b4d3");
    hex_append(pkt, "15a21c270719b2b98d2b3763495dc9a34523c28af5d7a353f774c9eb1468f288f9b3d1a0dbed26fea48dce2d2c35671129365826f03cf06ace8459587f03222681cff27f9776f23c69cf2addcc9cb51aebe59e3518a125d2699b");
    hex_append(pkt, "11cd0b2e7d60d53c4903d4eac611990b8f56b21194ab24ee872268a85d0a5ad5c69d73879b40795981a6c48c0105a46b9c8b4f2654979aaae945f6c367d3869a4f610a3740cd7aef035c06bbf10f2278b4280ca3925ad4a30427");
    hex_append(pkt, "418ee24726e06024fcedddf07b7ccc0c7f6923c047cb4afd91663a6f27d280ca0e1a83e4a89ae960f22c578f82fc98032bb41b981a673f4c820521508c4b8696a50e25e3eece7c23a27eab58923ad7940605804722d386e79701");
    hex_append(pkt, "8ac9737c98b6");
}

fn test_av1_decoder_grain_preserves_dpb_ref() {
    // Keyframe packet derived from load_gop_0 with CICP (9/16/9, csp=2), render size (48x52),
    // and active film grain (seed=0xA55A, 2 luma points, chroma_scaling_from_luma=true).
    var pkt: u8[>..] = [];
    hex_append(pkt, "12000a0e02000005157ffc4af910910094c0");
    hex_append(pkt, "32fc0b1002005e00669782020810403e00d2ad1082875a84202013");
    append_gop0_tiles(pkt);

    kometa_video::av1_init(g_dec, g_work, g_rf, g_wm, g_lr);
    assert(kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, pkt[..], g_frm) == kometa_video::VideoError.Ok);
    assert(g_dec.last_shown && g_dec.frame_cnt == 1);
    assert(g_frm.is_valid() && g_frm.keyframe);
    assert(g_frm.width == 64 && g_frm.height == 64);
    assert(g_frm.render_width == 48 && g_frm.render_height == 52);
    assert(g_frm.color_space == kometa_video::ColorSpace.Bt2020);
    assert(g_frm.color_primaries == 9);
    assert(g_frm.transfer_chars == 16);
    assert(g_frm.chroma_sample_pos == 2);

    let slot = g_dec.ref_frame_map[0] as! i64;
    assert(slot >= 0 && slot < kometa_video::AV1_POOL_SLOTS);
    let sy = slot * g_work.slot_cap_y;
    let suv = slot * g_work.slot_cap_uv;

    // Stored DPB reference slot remains ungrained (matches clean load_gop_0 CRC32), while out has grain applied
    let pool_crc = yuv420_crc32(
        g_work.pool_y[..], sy, g_work.y_stride,
        g_work.pool_u[..], suv, g_work.uv_stride,
        g_work.pool_v[..], suv,
        64, 64,
    );
    assert(pool_crc == 0xea0d5692);
    assert(count_plane_diffs(g_frm.y_data[..], 0, g_frm.y_stride, g_work.pool_y[..], sy, g_work.y_stride, 64, 64) > 0);
    assert(count_plane_diffs(g_frm.u_data[..], 0, g_frm.uv_stride, g_work.pool_u[..], suv, g_work.uv_stride, 32, 32) > 0);
    assert(count_plane_diffs(g_frm.v_data[..], 0, g_frm.uv_stride, g_work.pool_v[..], suv, g_work.uv_stride, 32, 32) > 0);

    let grained_crc = yuv420_crc32(
        g_frm.y_data[..], 0, g_frm.y_stride,
        g_frm.u_data[..], 0, g_frm.uv_stride,
        g_frm.v_data[..], 0,
        64, 64,
    );
    assert(grained_crc != pool_crc);

    // show_existing_frame(idx=0) exports from the clean DPB slot and re-applies saved film grain
    const SHOW_EX: u8[5] = [0x12, 0x00, 0x1a, 0x01, 0x88];
    assert(kometa_video::av1_decode_packet(g_dec, g_work, g_rf, g_wm, g_lr, SHOW_EX[..], g_frm) == kometa_video::VideoError.Ok);
    assert(g_dec.last_shown && g_dec.frame_cnt == 2);
    assert(g_frm.width == 64 && g_frm.height == 64);
    assert(g_frm.render_width == 48 && g_frm.render_height == 52);
    assert(g_frm.color_space == kometa_video::ColorSpace.Bt2020);
    assert(g_frm.color_primaries == 9);
    assert(g_frm.transfer_chars == 16);
    assert(g_frm.chroma_sample_pos == 2);

    let pool_crc_after = yuv420_crc32(
        g_work.pool_y[..], sy, g_work.y_stride,
        g_work.pool_u[..], suv, g_work.uv_stride,
        g_work.pool_v[..], suv,
        64, 64,
    );
    assert(pool_crc_after == 0xea0d5692);

    let shown_crc = yuv420_crc32(
        g_frm.y_data[..], 0, g_frm.y_stride,
        g_frm.u_data[..], 0, g_frm.uv_stride,
        g_frm.v_data[..], 0,
        64, 64,
    );
    assert(shown_crc == grained_crc);
}

fn main() {
    test_prng_and_gaussian_table();
    test_apply_grain_noop();
    test_ar_lags_seed_and_overlap();
    test_chroma_formats_and_clip();
    test_parse_gmv_and_grain();
    test_av1_decoder_grain_preserves_dpb_ref();
    print("codec av1 grain tests ok\n");
}
