// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av scopes tests ok

import std;
import kometa_tv from "..";
import av_scopes from "../av";

fn abs_i32(v: i32) -> i32 {
    return if v < 0 { -v } else { v };
}

fn fill_solid_rgba_buf(buf: u8[>..]&, w: i64, h: i64, r: u8, g: u8, b: u8, a: u8 = 255) {
    let n = w * h * 4;
    buf.clear();
    buf.resize(n, 0);
    for i in w * h {
        let p = i * 4;
        buf[p] = r;
        buf[p + 1] = g;
        buf[p + 2] = b;
        buf[p + 3] = a;
    }
}

fn fill_solid_yuv8(f: kometa_video::VideoFrame&, y_val: u8, u_val: u8, v_val: u8) {
    for row in f.height {
        let base = row * f.y_stride;
        for col in f.width { f.y_data[base + col] = y_val; }
    }
    for row in f.chroma_height {
        let base = row * f.uv_stride;
        for col in f.chroma_width {
            f.u_data[base + col] = u_val;
            f.v_data[base + col] = v_val;
        }
    }
}

fn fill_solid_yuv10(f: kometa_video::VideoFrame&, y_val: u16, u_val: u16, v_val: u16) {
    let y_lo = (y_val & 255) as! u8;
    let y_hi = ((y_val >> 8) & 3) as! u8;
    let u_lo = (u_val & 255) as! u8;
    let u_hi = ((u_val >> 8) & 3) as! u8;
    let v_lo = (v_val & 255) as! u8;
    let v_hi = ((v_val >> 8) & 3) as! u8;
    for row in f.height {
        let base = row * f.y_stride;
        for col in f.width {
            let off = base + col * 2;
            f.y_data[off] = y_lo;
            f.y_data[off + 1] = y_hi;
        }
    }
    for row in f.chroma_height {
        let base = row * f.uv_stride;
        for col in f.chroma_width {
            let off = base + col * 2;
            f.u_data[off] = u_lo;
            f.u_data[off + 1] = u_hi;
            f.v_data[off] = v_lo;
            f.v_data[off + 1] = v_hi;
        }
    }
}

fn px_at(buf: const u8[:], w: i64, x: i64, y: i64) -> u8, u8, u8, u8 {
    let off = (y * w + x) * 4;
    return buf[off], buf[off + 1], buf[off + 2], buf[off + 3];
}

fn find_trace_in_col(buf: const u8[:], w: i32, h: i32, x: i32) -> i32 {
    for y in h {
        let _, _, _, a = px_at(buf, w, x, y);
        if a == 255 { return y; }
    }
    return -1;
}

fn count_trace_in_quad(buf: const u8[:], w: i32, x0: i32, x1: i32, y0: i32, y1: i32) -> i32, i32, i32 {
    var cnt:    i32 = 0;
    var best_x: i32 = -1;
    var best_y: i32 = -1;
    for y in y0..y1 {
        for x in x0..x1 {
            let _, _, _, a = px_at(buf, w, x, y);
            if a == 255 {
                cnt += 1;
                best_x = x;
                best_y = y;
            }
        }
    }
    return cnt, best_x, best_y;
}

fn test_channel_view_modes_rgba8() {
    var out: u8[>..] = [];
    var empty_frm = kometa_video::VideoFrame { .. };
    assert(!kometa_av::apply_channel_view(empty_frm, kometa_av::ScopeViewMode.Normal, out));

    // 8x1 Rgba8 ramp covering black, dark shadow, mid-shadow, middle-grey, skin, bright, highlight, + pure blue.
    var src: u8[>..] = [];
    fill_solid_rgba_buf(src, 8, 1, 0, 0, 0, 255);
    let levels: u8[7] = [0, 25, 70, 118, 153, 204, 255];
    let alphas: u8[8] = [0, 32, 64, 96, 128, 180, 220, 255];
    for i in 7 {
        let p = i * 4;
        src[p] = levels[i];
        src[p + 1] = levels[i];
        src[p + 2] = levels[i];
        src[p + 3] = alphas[i];
    }
    // Pixel 7: pure blue with alpha=255.
    src[28] = 0;
    src[29] = 0;
    src[30] = 255;
    src[31] = alphas[7];

    var frm = kometa_video::VideoFrame { .. };
    assert(kometa_video::export_rgba8_frame(frm, 8, 1, src[..], 0, 16_667, true).ok());

    // Normal mode preserves RGBA8 bytes identically.
    assert(kometa_av::apply_channel_view(frm, kometa_av::ScopeViewMode.Normal, out));
    assert(out.len == 32);
    for i in 32 {
        assert(out[i] == src[i]);
    }

    // LumaY: grayscale R==G==B, A==255.
    assert(kometa_av::apply_channel_view(frm, kometa_av::ScopeViewMode.LumaY, out));
    let r0, g0, b0, a0 = px_at(out[..], 8, 0, 0);
    assert(r0 == 0 && g0 == 0 && b0 == 0 && a0 == 255);
    let r6, g6, b6, a6 = px_at(out[..], 8, 6, 0);
    assert(r6 == 255 && g6 == 255 && b6 == 255 && a6 == 255);
    let r7, g7, b7, a7 = px_at(out[..], 8, 7, 0);
    assert(r7 == g7 && g7 == b7 && a7 == 255 && r7 >= 17 && r7 <= 20);

    // ChromaCb: neutral pixel 3 is mid-grey (128,128,128), pure blue pixel 7 is blue-tinted.
    assert(kometa_av::apply_channel_view(frm, kometa_av::ScopeViewMode.ChromaCb, out));
    let cb_nr, cb_ng, cb_nb, _ = px_at(out[..], 8, 3, 0);
    assert(cb_nr == 128 && cb_ng == 128 && cb_nb == 128);
    let cb_br, cb_bg, cb_bb, _ = px_at(out[..], 8, 7, 0);
    assert(cb_bb > 220 && cb_br < 30 && cb_bg < 30);

    // ChromaCr: neutral pixel 3 is mid-grey (128,128,128).
    assert(kometa_av::apply_channel_view(frm, kometa_av::ScopeViewMode.ChromaCr, out));
    let cr_nr, cr_ng, cr_nb, _ = px_at(out[..], 8, 3, 0);
    assert(cr_nr == 128 && cr_ng == 128 && cr_nb == 128);

    // FalseColor: check all IRE bands.
    assert(kometa_av::apply_channel_view(frm, kometa_av::ScopeViewMode.FalseColor, out));
    let fc0_r, fc0_g, fc0_b, _ = px_at(out[..], 8, 0, 0); // 0 IRE -> purple
    assert(fc0_r > 100 && fc0_g < 20 && fc0_b > 150);
    let fc1_r, fc1_g, fc1_b, _ = px_at(out[..], 8, 1, 0); // ~10 IRE -> blue
    assert(fc1_r < 30 && fc1_b > 200);
    let fc2_r, fc2_g, fc2_b, _ = px_at(out[..], 8, 2, 0); // ~27 IRE -> grayscale detail
    assert(fc2_r == fc2_g && fc2_g == fc2_b && fc2_r == 70);
    let fc3_r, fc3_g, fc3_b, _ = px_at(out[..], 8, 3, 0); // ~46 IRE -> green middle-grey
    assert(fc3_g > 180 && fc3_r < 60 && fc3_b < 80);
    let fc4_r, fc4_g, fc4_b, _ = px_at(out[..], 8, 4, 0); // ~60 IRE -> pink skin
    assert(fc4_r > 200 && fc4_b > 140);
    let fc5_r, fc5_g, fc5_b, _ = px_at(out[..], 8, 5, 0); // ~80 IRE -> yellow
    assert(fc5_r > 200 && fc5_g > 180 && fc5_b < 30);
    let fc6_r, fc6_g, fc6_b, _ = px_at(out[..], 8, 6, 0); // 100 IRE -> red highlight clip
    assert(fc6_r > 200 && fc6_g < 40 && fc6_b < 40);

    // Alpha: Rgba8 outputs actual alpha channel in grayscale (A, A, A, 255).
    assert(kometa_av::apply_channel_view(frm, kometa_av::ScopeViewMode.Alpha, out));
    for i in 8 {
        let ar, ag, ab, aa = px_at(out[..], 8, i, 0);
        assert(ar == alphas[i] && ag == alphas[i] && ab == alphas[i] && aa == 255);
    }
}

fn test_channel_view_yuv_and_10bit_formats() {
    var out: u8[>..] = [];
    var f = kometa_video::VideoFrame { .. };

    // Yuv420p BT.709 limited pure red: Y=63, U=102, V=240 -> ChromaCr shows magenta (+Cr).
    assert(kometa_video::alloc_frame(
        f, 4, 4, kometa_video::PixelFormat.Yuv420p, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
    ).ok());
    fill_solid_yuv8(f, 63, 102, 240);
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.ChromaCr, out));
    let r_cr, g_cr, b_cr, a_cr = px_at(out[..], 4, 2, 2);
    assert(r_cr > 220 && b_cr > 220 && g_cr < 35 && a_cr == 255);

    // YUV frames in Alpha mode produce opaque white (255, 255, 255, 255).
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.Alpha, out));
    let ar, ag, ab, aa = px_at(out[..], 4, 1, 1);
    assert(ar == 255 && ag == 255 && ab == 255 && aa == 255);

    // Gray8 frame: LumaY preserves Y, ChromaCb/Cr are neutral 128.
    assert(kometa_video::alloc_frame(
        f, 4, 4, kometa_video::PixelFormat.Gray8, kometa_video::ColorSpace.Bt601, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv8(f, 180, 128, 128);
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.LumaY, out));
    let gy_r, gy_g, gy_b, _ = px_at(out[..], 4, 0, 0);
    assert(gy_r == 180 && gy_g == 180 && gy_b == 180);
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.ChromaCb, out));
    let gcb_r, gcb_g, gcb_b, _ = px_at(out[..], 4, 0, 0);
    assert(gcb_r == 128 && gcb_g == 128 && gcb_b == 128);

    // Yuv420p10le BT.709 limited pure green (10-bit approx: Y=692, U=168, V=104) -> ChromaCr is green (-Cr).
    assert(kometa_video::alloc_frame(
        f, 4, 4, kometa_video::PixelFormat.Yuv420p10le, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Limited,
    ).ok());
    fill_solid_yuv10(f, 692, 168, 104);
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.ChromaCr, out));
    let r10, g10, b10, _ = px_at(out[..], 4, 1, 1);
    assert(g10 > 200 && r10 < 55 && b10 < 55);

    // Yuv422p10le, Yuv444p10le, Gray10le also convert cleanly.
    assert(kometa_video::alloc_frame(
        f, 4, 4, kometa_video::PixelFormat.Yuv422p10le, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv10(f, 1023, 512, 512);
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.LumaY, out));
    let y422_10, _, _, _ = px_at(out[..], 4, 2, 2);
    assert(y422_10 == 255);

    assert(kometa_video::alloc_frame(
        f, 4, 4, kometa_video::PixelFormat.Yuv444p10le, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv10(f, 512, 512, 512);
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.LumaY, out));
    let y444_10, _, _, _ = px_at(out[..], 4, 1, 1);
    assert(abs_i32((y444_10 as! i32) - 128) <= 1);

    assert(kometa_video::alloc_frame(
        f, 4, 4, kometa_video::PixelFormat.Gray10le, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv10(f, 0, 512, 512);
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.FalseColor, out));
    let g10_r, g10_g, g10_b, _ = px_at(out[..], 4, 0, 0);
    assert(g10_r > 100 && g10_g < 20 && g10_b > 150);

    // Yuv422p and Yuv444p also succeed in Normal / LumaY.
    assert(kometa_video::alloc_frame(
        f, 4, 4, kometa_video::PixelFormat.Yuv422p, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv8(f, 255, 128, 128);
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.LumaY, out));
    let y422_r, _, _, _ = px_at(out[..], 4, 3, 3);
    assert(y422_r == 255);

    assert(kometa_video::alloc_frame(
        f, 4, 4, kometa_video::PixelFormat.Yuv444p, kometa_video::ColorSpace.Bt709, kometa_video::ColorRange.Full,
    ).ok());
    fill_solid_yuv8(f, 128, 128, 128);
    assert(kometa_av::apply_channel_view(f, kometa_av::ScopeViewMode.Normal, out));
    let y444_r, y444_g, y444_b, _ = px_at(out[..], 4, 0, 0);
    assert(y444_r == 128 && y444_g == 128 && y444_b == 128);
}

fn test_compute_frame_luma_stats() {
    var buf: u8[>..] = [];

    // Invalid inputs return zeroed stats.
    let bad = kometa_av::compute_frame_luma_stats(buf[..], 0, 0);
    assert(bad.min_ire == 0 && bad.max_ire == 0 && bad.mean_ire == 0);

    // Solid black 4x4.
    fill_solid_rgba_buf(buf, 4, 4, 0, 0, 0);
    let blk = kometa_av::compute_frame_luma_stats(buf[..], 4, 4);
    assert(blk.min_ire == 0 && blk.max_ire == 0 && blk.mean_ire == 0);
    assert(blk.clip_low_pct == 100 && blk.clip_high_pct == 0);
    assert(blk.hist[0] == 16 && blk.hist[31] == 0);

    // Solid white 4x4.
    fill_solid_rgba_buf(buf, 4, 4, 255, 255, 255);
    let wht = kometa_av::compute_frame_luma_stats(buf[..], 4, 4);
    assert(wht.min_ire == 100 && wht.max_ire == 100 && wht.mean_ire == 100);
    assert(wht.clip_low_pct == 0 && wht.clip_high_pct == 100);
    assert(wht.hist[31] == 16 && wht.hist[0] == 0);

    // Solid mid-gray (128,128,128).
    fill_solid_rgba_buf(buf, 4, 4, 128, 128, 128);
    let mid = kometa_av::compute_frame_luma_stats(buf[..], 4, 4);
    assert(mid.min_ire == 50 && mid.max_ire == 50 && mid.mean_ire == 50);
    assert(mid.clip_low_pct == 0 && mid.clip_high_pct == 0);
    assert(mid.hist[16] == 16);

    // 50% black / 50% white 4x4.
    for i in 8 {
        let p = i * 4;
        buf[p] = 0;
        buf[p + 1] = 0;
        buf[p + 2] = 0;
    }
    for i in 8..16 {
        let p = i * 4;
        buf[p] = 255;
        buf[p + 1] = 255;
        buf[p + 2] = 255;
    }
    let split = kometa_av::compute_frame_luma_stats(buf[..], 4, 4);
    assert(split.min_ire == 0 && split.max_ire == 100 && split.mean_ire == 50);
    assert(split.clip_low_pct == 50 && split.clip_high_pct == 50);
    assert(split.hist[0] == 8 && split.hist[31] == 8);
}

fn test_render_luma_waveform() {
    var src:   u8[>..] = [];
    var scope: u8[>..] = [];
    let ow: i32 = 256;
    let oh: i32 = 144;

    // Solid black -> phosphor green at bottom row (oh - 1).
    fill_solid_rgba_buf(src, 16, 16, 0, 0, 0);
    kometa_av::render_luma_waveform(src[..], 16, 16, scope, ow, oh);
    let ow64: i64 = ow;
    let oh64: i64 = oh;
    assert(scope.len == ow64 * oh64 * 4);
    // Check graticule background exists at row 0 (100 IRE grid line has A==225 < 255).
    let _, _, _, grat_a = px_at(scope[..], ow, 10, 0);
    assert(grat_a < 255);
    let blk_y = find_trace_in_col(scope[..], ow, oh, 128);
    assert(blk_y == oh - 1);
    let br, bg, bb, ba = px_at(scope[..], ow, 128, blk_y);
    assert(bg > br && bg > bb && ba == 255);

    // Solid white -> phosphor green at top row (0).
    fill_solid_rgba_buf(src, 16, 16, 255, 255, 255);
    kometa_av::render_luma_waveform(src[..], 16, 16, scope, ow, oh);
    let wht_y = find_trace_in_col(scope[..], ow, oh, 128);
    assert(wht_y == 0);
    let wr, wg, wb, wa = px_at(scope[..], ow, 128, 0);
    assert(wg > wr && wg > wb && wa == 255);

    // Solid Red, Green, Blue -> BT.709 luma ordering: blue_y > red_y > green_y (since top is 0).
    fill_solid_rgba_buf(src, 8, 8, 255, 0, 0);
    kometa_av::render_luma_waveform(src[..], 8, 8, scope, ow, oh);
    let red_y = find_trace_in_col(scope[..], ow, oh, 64);

    fill_solid_rgba_buf(src, 8, 8, 0, 255, 0);
    kometa_av::render_luma_waveform(src[..], 8, 8, scope, ow, oh);
    let grn_y = find_trace_in_col(scope[..], ow, oh, 64);

    fill_solid_rgba_buf(src, 8, 8, 0, 0, 255);
    kometa_av::render_luma_waveform(src[..], 8, 8, scope, ow, oh);
    let blu_y = find_trace_in_col(scope[..], ow, oh, 64);

    assert(grn_y > 0 && red_y > grn_y && blu_y > red_y && blu_y < oh - 1);

    // Split left-black / right-white -> left columns at bottom, right columns at top.
    fill_solid_rgba_buf(src, 16, 4, 0, 0, 0);
    for y in 4 {
        for x in 8..16 {
            let p = (y * 16 + x) * 4;
            src[p] = 255;
            src[p + 1] = 255;
            src[p + 2] = 255;
        }
    }
    kometa_av::render_luma_waveform(src[..], 16, 4, scope);
    assert(scope.len == 256 * 144 * 4);
    assert(find_trace_in_col(scope[..], 256, 144, 32) == 143);
    assert(find_trace_in_col(scope[..], 256, 144, 224) == 0);

    // Empty input still produces graticule canvas without crashing; zero output is no-op.
    var empty: u8[>..] = [];
    kometa_av::render_luma_waveform(empty[..], 0, 0, scope);
    assert(scope.len == 256 * 144 * 4);
    kometa_av::render_luma_waveform(empty[..], 0, 0, scope, 0, 0);
}

fn test_render_rgb_parade() {
    var src:   u8[>..] = [];
    var scope: u8[>..] = [];
    let ow:  i32 = 256;
    let oh:  i32 = 144;
    let c_r: i32 = 40;
    let c_g: i32 = 128;
    let c_b: i32 = 210;

    // Solid black -> all three thirds at bottom (oh - 1).
    fill_solid_rgba_buf(src, 8, 8, 0, 0, 0);
    kometa_av::render_rgb_parade(src[..], 8, 8, scope, ow, oh);
    let ow64: i64 = ow;
    let oh64: i64 = oh;
    assert(scope.len == ow64 * oh64 * 4);
    assert(find_trace_in_col(scope[..], ow, oh, c_r) == oh - 1);
    assert(find_trace_in_col(scope[..], ow, oh, c_g) == oh - 1);
    assert(find_trace_in_col(scope[..], ow, oh, c_b) == oh - 1);

    // Solid white -> all three thirds at top (0) in their channel colors.
    fill_solid_rgba_buf(src, 8, 8, 255, 255, 255);
    kometa_av::render_rgb_parade(src[..], 8, 8, scope, ow, oh);
    assert(find_trace_in_col(scope[..], ow, oh, c_r) == 0);
    assert(find_trace_in_col(scope[..], ow, oh, c_g) == 0);
    assert(find_trace_in_col(scope[..], ow, oh, c_b) == 0);

    // Solid Red -> R at top (red tint), G at bottom, B at bottom.
    fill_solid_rgba_buf(src, 8, 8, 255, 0, 0);
    kometa_av::render_rgb_parade(src[..], 8, 8, scope, ow, oh);
    assert(find_trace_in_col(scope[..], ow, oh, c_r) == 0);
    assert(find_trace_in_col(scope[..], ow, oh, c_g) == oh - 1);
    assert(find_trace_in_col(scope[..], ow, oh, c_b) == oh - 1);
    let rr, rg, rb, ra = px_at(scope[..], ow, c_r, 0);
    assert(rr > rg && rr > rb && ra == 255);

    // Solid Green -> R at bottom, G at top (green tint), B at bottom.
    fill_solid_rgba_buf(src, 8, 8, 0, 255, 0);
    kometa_av::render_rgb_parade(src[..], 8, 8, scope, ow, oh);
    assert(find_trace_in_col(scope[..], ow, oh, c_r) == oh - 1);
    assert(find_trace_in_col(scope[..], ow, oh, c_g) == 0);
    assert(find_trace_in_col(scope[..], ow, oh, c_b) == oh - 1);
    let gr, gg, gb, ga = px_at(scope[..], ow, c_g, 0);
    assert(gg > gr && gg > gb && ga == 255);

    // Solid Blue -> R at bottom, G at bottom, B at top (blue tint).
    fill_solid_rgba_buf(src, 8, 8, 0, 0, 255);
    kometa_av::render_rgb_parade(src[..], 8, 8, scope, ow, oh);
    assert(find_trace_in_col(scope[..], ow, oh, c_r) == oh - 1);
    assert(find_trace_in_col(scope[..], ow, oh, c_g) == oh - 1);
    assert(find_trace_in_col(scope[..], ow, oh, c_b) == 0);
    let br, bg, bb, ba = px_at(scope[..], ow, c_b, 0);
    assert(bb > br && bb > bg && ba == 255);
}

fn test_render_vectorscope() {
    var src:   u8[>..] = [];
    var scope: u8[>..] = [];
    let ow: i32 = 192;
    let oh: i32 = 192;
    let cx: i32 = ow / 2;
    let cy: i32 = oh / 2;

    // Solid black -> neutral dot at exact center (cx, cy).
    fill_solid_rgba_buf(src, 8, 8, 0, 0, 0);
    kometa_av::render_vectorscope(src[..], 8, 8, scope, ow, oh);
    let ow64: i64 = ow;
    let oh64: i64 = oh;
    assert(scope.len == ow64 * oh64 * 4);
    let bkr, bkg, bkb, bka = px_at(scope[..], ow, cx, cy);
    assert(bkr == bkg && bkg == bkb && bka == 255);
    let outer_cnt_blk, _, _ = count_trace_in_quad(scope[..], ow, 0, cx - 10, 0, cy - 10);
    assert(outer_cnt_blk == 0);

    // Solid white -> neutral dot at exact center (cx, cy).
    fill_solid_rgba_buf(src, 8, 8, 255, 255, 255);
    kometa_av::render_vectorscope(src[..], 8, 8, scope, ow, oh);
    let whr, whg, whb, wha = px_at(scope[..], ow, cx, cy);
    assert(whr == whg && whg == whb && wha == 255);

    // Solid Red -> upper-left quadrant (Cb < 0, Cr > 0) with red tint.
    fill_solid_rgba_buf(src, 8, 8, 255, 0, 0);
    kometa_av::render_vectorscope(src[..], 8, 8, scope, ow, oh);
    let rc, rx, ry = count_trace_in_quad(scope[..], ow, 0, cx, 0, cy);
    assert(rc == 1 && rx < cx && ry < cy);
    let rr, rg, rb, ra = px_at(scope[..], ow, rx, ry);
    assert(rr > rg && rr > rb && ra == 255);

    // Solid Green -> lower-left quadrant (Cb < 0, Cr < 0) with green tint.
    fill_solid_rgba_buf(src, 8, 8, 0, 255, 0);
    kometa_av::render_vectorscope(src[..], 8, 8, scope, ow, oh);
    let gc, gx, gy = count_trace_in_quad(scope[..], ow, 0, cx, cy + 1, oh);
    assert(gc == 1 && gx < cx && gy > cy);
    let gr, gg, gb, ga = px_at(scope[..], ow, gx, gy);
    assert(gg > gr && gg > gb && ga == 255);

    // Solid Blue -> right half (Cb > 0) with blue tint.
    fill_solid_rgba_buf(src, 8, 8, 0, 0, 255);
    kometa_av::render_vectorscope(src[..], 8, 8, scope, ow, oh);
    let bc, bx, by = count_trace_in_quad(scope[..], ow, cx + 1, ow, 0, oh);
    assert(bc == 1 && bx > cx && abs_i32(by - cy) <= 10);
    let br, bg, bb, ba = px_at(scope[..], ow, bx, by);
    assert(bb > br && bb > bg && ba == 255);

    // Large frame (>160x160) subsampling path + default dimensions execute cleanly.
    fill_solid_rgba_buf(src, 320, 240, 255, 0, 0);
    kometa_av::render_vectorscope(src[..], 320, 240, scope);
    assert(scope.len == 192 * 192 * 4);
    let lrc, _, _ = count_trace_in_quad(scope[..], ow, 0, cx, 0, cy);
    assert(lrc == 1);

    kometa_av::render_rgb_parade(src[..], 320, 240, scope);
    assert(scope.len == 256 * 144 * 4);
}

fn main() {
    test_channel_view_modes_rgba8();
    test_channel_view_yuv_and_10bit_formats();
    test_compute_frame_luma_stats();
    test_render_luma_waveform();
    test_render_rgb_parade();
    test_render_vectorscope();
    print("av scopes tests ok\n");
}
