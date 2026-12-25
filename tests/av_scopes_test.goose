// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av scopes tests ok

import std;
import av from "../av";
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.2.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import ui from "../ui";
import raven from "github.com/Lemon4ksan/goose-raven@v0.6.1";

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

fn contains_slice(hay: const u8[:], needle: const u8[:]) -> bool {
    guard needle.len > 0 && hay.len >= needle.len else { return needle.len == 0; }
    let limit = hay.len - needle.len + 1;
    for i in 0..limit {
        if hay[i..i + needle.len] == needle { return true; }
    }
    return false;
}

fn count_byte(buf: const u8[:], ch: u8) -> i64 {
    var cnt: i64 = 0;
    for b in buf {
        if b == ch { cnt += 1; }
    }
    return cnt;
}

fn test_telemetry_log_ring_wrap() {
    var log = kometa_av::TelemetryLog { .. };
    assert(kometa_av::telem_log_count(log) == 0);
    let _, empty_ok = kometa_av::telem_log_at(log, 0);
    assert(!empty_ok);

    for i in 3 {
        let rec = kometa_av::TelemetryRecord {
            pts_us:      i * 16_667,
            coded_bytes: 500 + i,
            ..
        };
        kometa_av::telem_log_push(log, rec);
    }
    assert(kometa_av::telem_log_count(log) == 3);
    let r1, ok1 = kometa_av::telem_log_at(log, 1);
    assert(ok1 && r1.pts_us == 16_667 && r1.coded_bytes == 501);

    kometa_av::telem_log_reset(log);
    assert(kometa_av::telem_log_count(log) == 0);

    for i in 4101 {
        let ft = if (i % 3) == 0 {
            kometa_video::CodecFrameType.Intra
        } else if (i % 3) == 1 {
            kometa_video::CodecFrameType.Inter
        } else {
            kometa_video::CodecFrameType.BFrame
        };
        let rec = kometa_av::TelemetryRecord {
            pts_us:       i * 33_333,
            frame_type:   ft,
            coded_bytes:  100 + i,
            qp_avg:       24,
            bitrate_kbps: 1200,
            ..
        };
        kometa_av::telem_log_push(log, rec);
    }
    assert(kometa_av::telem_log_count(log) == 4096);
    let oldest, ok_old = kometa_av::telem_log_at(log, 0);
    assert(ok_old && oldest.pts_us == 5 * 33_333 && oldest.coded_bytes == 105);
    assert(oldest.frame_type == kometa_video::CodecFrameType.BFrame);

    let newest, ok_new = kometa_av::telem_log_at(log, 4095);
    assert(ok_new && newest.pts_us == 4100 * 33_333 && newest.coded_bytes == 4200);
    assert(newest.frame_type == kometa_video::CodecFrameType.BFrame);

    let _, oob_ok = kometa_av::telem_log_at(log, 4096);
    assert(!oob_ok);
}

fn test_telemetry_export_csv_and_json() {
    var log = kometa_av::TelemetryLog { .. };
    var out: u8[>..] = [];

    // Empty log exports valid CSV header only and empty JSON array.
    kometa_av::telem_export_csv(log, out);
    assert(
        out[..] ==
        "pts_us,frame_type,coded_bytes,qp_min,qp_avg,qp_max,intra_blocks,inter_blocks,skip_blocks,bitrate_kbps,luma_min,luma_avg,luma_max,lufs_m,lufs_i,peak_db,av_drift_ms\n",
    );
    kometa_av::telem_export_json(log, out);
    assert(out[..] == "[]\n");

    let rec0 = kometa_av::TelemetryRecord {
        pts_us:       0,
        frame_type:   kometa_video::CodecFrameType.Intra,
        coded_bytes:  4096,
        qp_min:       18,
        qp_avg:       22,
        qp_max:       26,
        intra_blocks: 120,
        inter_blocks: 0,
        skip_blocks:  4,
        bitrate_kbps: 980,
        luma_min:     4,
        luma_avg:     48,
        luma_max:     96,
        lufs_m:       -23.45,
        lufs_i:       -24.05,
        peak_db:      -1.50,
        av_drift_ms:  1.25,
    };
    let rec1 = kometa_av::TelemetryRecord {
        pts_us:       33_333,
        frame_type:   kometa_video::CodecFrameType.BFrame,
        coded_bytes:  1024,
        qp_min:       24,
        qp_avg:       28,
        qp_max:       34,
        intra_blocks: 8,
        inter_blocks: 96,
        skip_blocks:  20,
        bitrate_kbps: 950,
        luma_min:     6,
        luma_avg:     50,
        luma_max:     92,
        lufs_m:       -18.0,
        lufs_i:       -20.0,
        peak_db:      -0.001,
        av_drift_ms:  -2.5,
    };
    kometa_av::telem_log_push(log, rec0);
    kometa_av::telem_log_push(log, rec1);

    kometa_av::telem_export_csv(log, out);
    assert(count_byte(out[..], '\n') == 3);
    assert(contains_slice(out[..], "0,Intra,4096,18,22,26,120,0,4,980,4,48,96,-23.45,-24.05,-1.50,1.25\n"));
    assert(contains_slice(out[..], "33333,BFrame,1024,24,28,34,8,96,20,950,6,50,92,-18.00,-20.00,0.00,-2.50\n"));

    kometa_av::telem_export_json(log, out);
    assert(contains_slice(out[..], "[\n  {\"pts_us\":0,\"frame_type\":\"Intra\",\"coded_bytes\":4096,"));
    assert(contains_slice(out[..], "\"lufs_m\":-23.45,\"lufs_i\":-24.05,\"peak_db\":-1.50,\"av_drift_ms\":1.25},\n"));
    assert(contains_slice(out[..], "  {\"pts_us\":33333,\"frame_type\":\"BFrame\",\"coded_bytes\":1024,"));
    assert(contains_slice(out[..], "\"lufs_m\":-18.00,\"lufs_i\":-20.00,\"peak_db\":0.00,\"av_drift_ms\":-2.50}\n]\n"));

    // Ring wrap preserves 4096 chronological rows in CSV export.
    kometa_av::telem_log_reset(log);
    for i in 4100 {
        let r = kometa_av::TelemetryRecord { pts_us: i, .. };
        kometa_av::telem_log_push(log, r);
    }
    kometa_av::telem_export_csv(log, out);
    assert(count_byte(out[..], '\n') == 4097);
    assert(contains_slice(out[..], "\n4,Unknown,"));
    assert(contains_slice(out[..], "\n4099,Unknown,"));
    assert(!contains_slice(out[..], "\n3,Unknown,"));
}

fn test_scopes_ui_export_button() {
    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1280, 720);
    let dlay = kometa_tv_ui::scopes_compute_dock_layout(1280.0, 720.0, lay, true);
    assert(dlay.visible);
    assert(dlay.csv_w > 0.0 && dlay.csv_h > 0.0);
    assert(dlay.csv_x + dlay.csv_w < dlay.close_x);
    assert(
        kometa_tv_ui::scopes_hit_test(dlay, dlay.csv_x + 4.0, dlay.csv_y + 4.0) ==
        kometa_tv_ui::ScopeHitAction.ExportTelemetry,
    );
    assert(
        kometa_tv_ui::scopes_hit_test(dlay, dlay.close_x + 4.0, dlay.close_y + 4.0) ==
        kometa_tv_ui::ScopeHitAction.CloseDock,
    );

    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    let tex = kometa_tv_ui::ScopeDockTextures { .. };
    let luma = kometa_av::FrameLumaStats { .. };
    let codec = kometa_tv_ui::ScopeCodecSnapshot { .. };
    let audio = kometa_tv_ui::ScopeAudioSnapshot { .. };
    kometa_tv_ui::scopes_draw_dock(
        dl, dlay, kometa_tv_ui::ScopeDockMode.Waveform, tex, luma, codec, audio, 0, 0,
    );
    var saw_csv = false;
    for i in dl.cmds.len {
        let cmd = dl.cmds[i];
        if cmd.kind == raven::CMD_TEXT {
            let s: i64 = cmd.text_start;
            let e: i64 = s + cmd.text_len;
            if s >= 0 && e <= dl.text_buf.len && dl.text_buf[s..e] == "CSV" {
                saw_csv = true;
            }
        }
    }
    assert(saw_csv);
}

fn main() {
    test_channel_view_modes_rgba8();
    test_channel_view_yuv_and_10bit_formats();
    test_compute_frame_luma_stats();
    test_render_luma_waveform();
    test_render_rgb_parade();
    test_render_vectorscope();
    test_telemetry_log_ring_wrap();
    test_telemetry_export_csv_and_json();
    test_scopes_ui_export_button();
    print("av scopes tests ok\n");
}
