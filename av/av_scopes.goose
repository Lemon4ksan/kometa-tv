// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure Sans-IO video signal scopes, channel view transforms, and frame luma statistics.
namespace kometa_av;

import std;
import kometa_tv from "..";

const SCOPE_WAVEFORM_W:    i32 = 256;
const SCOPE_WAVEFORM_H:    i32 = 144;
const SCOPE_PARADE_W:      i32 = 256;
const SCOPE_PARADE_H:      i32 = 144;
const SCOPE_VECTORSCOPE_W: i32 = 192;
const SCOPE_VECTORSCOPE_H: i32 = 192;
const SCOPE_MAX_OUT_DIM:   i64 = 4096;
const SCOPE_MAX_IN_DIM:    i64 = 16384;

const SCOPE_BG_R:   u8 = 12;
const SCOPE_BG_G:   u8 = 16;
const SCOPE_BG_B:   u8 = 24;
const SCOPE_BG_A:   u8 = 210;
const SCOPE_GRID_R: u8 = 48;
const SCOPE_GRID_G: u8 = 60;
const SCOPE_GRID_B: u8 = 78;
const SCOPE_GRID_A: u8 = 225;

// Channel inspection and exposure overlay modes for video frames.
enum ScopeViewMode {
    Normal,
    LumaY,
    ChromaCb,
    ChromaCr,
    FalseColor,
    Alpha,
}

// Per-frame luma exposure statistics in 0..100 IRE and 32-bin histogram.
struct FrameLumaStats {
    min_ire:       i32     = 0,
    max_ire:       i32     = 0,
    mean_ire:      i32     = 0,
    clip_low_pct:  i32     = 0,
    clip_high_pct: i32     = 0,
    hist:          i32[32] = [0; 32],
}

struct ScopePhosphor {
    base_r: i32,
    base_g: i32,
    base_b: i32,
    step_r: i32,
    step_g: i32,
    step_b: i32,
    max_r:  i32,
    max_g:  i32,
    max_b:  i32,
}

inline fn scope_clamp_u8(v: i32) -> u8 {
    let x = v & ~(v >> 31);
    return ((x | ((255 - x) >> 31)) & 255) as! u8;
}

inline fn scope_clamp_i32(v: i32, lo: i32, hi: i32) -> i32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

inline fn scope_clamp_i64(v: i64, lo: i64, hi: i64) -> i64 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

fn scope_luma_u8(
    r:  i32,
    g:  i32,
    b:  i32,
    cs: kometa_video::ColorSpace = kometa_video::ColorSpace.Bt709,
) -> i32 {
    let y = match cs {
        Bt601 => (2990 * r + 5870 * g + 1140 * b + 5000) / 10000,
        Bt709 => (2126 * r + 7152 * g + 722 * b + 5000) / 10000,
        Bt2020 => (2627 * r + 6780 * g + 593 * b + 5000) / 10000,
    };
    return scope_clamp_i32(y, 0, 255);
}

inline fn scope_y_to_ire(y: i32) -> i32 {
    return scope_clamp_i32((y * 100 + 127) / 255, 0, 100);
}

fn scope_rgb_to_cbcr(
    r:  i32,
    g:  i32,
    b:  i32,
    cs: kometa_video::ColorSpace = kometa_video::ColorSpace.Bt709,
) -> i32, i32 {
    var cb: i32 = 0;
    var cr: i32 = 0;
    match cs {
        Bt601 => {
            cb = (-2764 * r - 5428 * g + 8192 * b + 8192) >> 14;
            cr = (8192 * r - 6860 * g - 1332 * b + 8192) >> 14;
        },
        Bt709 => {
            cb = (-1878 * r - 6314 * g + 8192 * b + 8192) >> 14;
            cr = (8192 * r - 7441 * g - 751 * b + 8192) >> 14;
        },
        Bt2020 => {
            cb = (-2287 * r - 5905 * g + 8192 * b + 8192) >> 14;
            cr = (8192 * r - 7533 * g - 659 * b + 8192) >> 14;
        },
    }
    return scope_clamp_i32(cb, -128, 127), scope_clamp_i32(cr, -128, 127);
}

fn scope_false_color_rgb(y: i32) -> u8, u8, u8 {
    let ire = scope_y_to_ire(y);
    if ire <= 5 { return 130, 0, 210; }
    if ire <= 15 { return 0, 90, 255; }
    if ire < 40 {
        let g = scope_clamp_u8(y);
        return g, g, g;
    }
    if ire <= 52 { return 40, 210, 60; }
    if ire <= 70 { return 255, 130, 180; }
    if ire <= 92 { return 255, 220, 0; }
    return 255, 24, 24;
}

fn scope_apply_alpha_view(frm: const kometa_video::VideoFrame&, out_buf: u8[:]) -> bool {
    let px_count = frm.width * frm.height;
    let need = px_count * 4;
    guard out_buf.len >= need else { return false; }
    if frm.format != kometa_video::PixelFormat.Rgba8 {
        for i in need {
            out_buf[i] = 255;
        }
        return true;
    }
    let row_bytes = frm.width * 4;
    for row in frm.height {
        let soff = row * frm.y_stride;
        let doff = row * row_bytes;
        guard soff >= 0 && soff + row_bytes <= frm.y_data.len else { return false; }
        guard doff >= 0 && doff + row_bytes <= out_buf.len else { return false; }
        let src_row = frm.y_data[soff..soff + row_bytes];
        let dst_row = out_buf[doff..doff + row_bytes];
        for x in frm.width {
            let p = x * 4;
            let a = src_row[p + 3];
            dst_row[p] = a;
            dst_row[p + 1] = a;
            dst_row[p + 2] = a;
            dst_row[p + 3] = 255;
        }
    }
    return true;
}

fn scope_transform_pixel(
    buf:  u8[:],
    p:    i64,
    mode: ScopeViewMode,
    cs:   kometa_video::ColorSpace,
) {
    guard p >= 0 && p + 3 < buf.len else { return; }
    let r: i32 = buf[p];
    let g: i32 = buf[p + 1];
    let b: i32 = buf[p + 2];
    match mode {
        Normal => {},
        Alpha => {},
        LumaY => {
            let y = scope_clamp_u8(scope_luma_u8(r, g, b, cs));
            buf[p] = y;
            buf[p + 1] = y;
            buf[p + 2] = y;
            buf[p + 3] = 255;
        },
        ChromaCb => {
            let cb_s, _ = scope_rgb_to_cbcr(r, g, b, cs);
            let cb = scope_clamp_i32(128 + cb_s, 0, 255);
            let rg = scope_clamp_u8(256 - cb);
            buf[p] = rg;
            buf[p + 1] = rg;
            buf[p + 2] = cb as! u8;
            buf[p + 3] = 255;
        },
        ChromaCr => {
            let _, cr_s = scope_rgb_to_cbcr(r, g, b, cs);
            let cr = scope_clamp_i32(128 + cr_s, 0, 255);
            let rb = cr as! u8;
            buf[p] = rb;
            buf[p + 1] = scope_clamp_u8(256 - cr);
            buf[p + 2] = rb;
            buf[p + 3] = 255;
        },
        FalseColor => {
            let y = scope_luma_u8(r, g, b, cs);
            let fr, fg, fb = scope_false_color_rgb(y);
            buf[p] = fr;
            buf[p + 1] = fg;
            buf[p + 2] = fb;
            buf[p + 3] = 255;
        },
    }
}

// Converts `frm` to RGBA8 under the requested channel/exposure `mode`.
fn apply_channel_view(frm: const kometa_video::VideoFrame&, mode: ScopeViewMode, out_rgba: u8[>..]&) -> bool {
    guard frm.is_valid() && frm.width > 0 && frm.height > 0 else { return false; }
    guard frm.width <= kometa_video::MAX_VIDEO_WIDTH && frm.height <= kometa_video::MAX_VIDEO_HEIGHT else {
        return false;
    }
    let px_count = frm.width * frm.height;
    guard px_count <= kometa_video::MAX_VIDEO_PIXELS else { return false; }
    let need = px_count * 4;
    if out_rgba.len != need {
        out_rgba.clear();
        out_rgba.resize(need, 0);
    }
    guard out_rgba.len >= need else { return false; }

    let buf = out_rgba[0..need];
    if mode == ScopeViewMode.Alpha {
        return scope_apply_alpha_view(frm, buf);
    }

    let err = kometa_video::to_rgba8(frm, buf);
    guard kometa_video::ok(err) else { return false; }
    if mode == ScopeViewMode.Normal {
        return true;
    }

    for i in px_count {
        scope_transform_pixel(buf, i * 4, mode, frm.color_space);
    }
    return true;
}

// Computes BT.709 luma IRE min/max/mean, low/high clip percentages, and a 32-bin histogram.
fn compute_frame_luma_stats(rgba: const u8[:], w: i32, h: i32) -> FrameLumaStats {
    var stats = FrameLumaStats { .. };
    let wi: i64 = w;
    let hi: i64 = h;
    guard wi > 0 && hi > 0 && wi <= SCOPE_MAX_IN_DIM && hi <= SCOPE_MAX_IN_DIM else {
        return stats;
    }
    let px_count = wi * hi;
    let need = px_count * 4;
    guard need > 0 && need <= rgba.len else { return stats; }

    let src = rgba[0..need];
    var min_ire:  i32 = 100;
    var max_ire:  i32 = 0;
    var sum_ire:  i64 = 0;
    var low_cnt:  i64 = 0;
    var high_cnt: i64 = 0;

    for i in px_count {
        let p = i * 4;
        let r: i32 = src[p];
        let g: i32 = src[p + 1];
        let b: i32 = src[p + 2];
        let y = scope_luma_u8(r, g, b);
        let ire = scope_y_to_ire(y);
        if ire < min_ire { min_ire = ire; }
        if ire > max_ire { max_ire = ire; }
        sum_ire += ire;
        if ire <= 2 { low_cnt += 1; }
        if ire >= 98 { high_cnt += 1; }
        let bin: i64 = (y >> 3) & 31;
        stats.hist[bin] += 1;
    }

    stats.min_ire = min_ire;
    stats.max_ire = max_ire;
    stats.mean_ire = ((sum_ire + px_count / 2) / px_count) as! i32;
    stats.clip_low_pct = ((low_cnt * 100) / px_count) as! i32;
    stats.clip_high_pct = ((high_cnt * 100) / px_count) as! i32;
    return stats;
}

fn scope_prepare_canvas(out_rgba: u8[>..]&, out_w: i32, out_h: i32) -> i64, i64, bool {
    let wi: i64 = out_w;
    let hi: i64 = out_h;
    guard wi > 0 && hi > 0 && wi <= SCOPE_MAX_OUT_DIM && hi <= SCOPE_MAX_OUT_DIM else {
        return 0, 0, false;
    }
    let need = wi * hi * 4;
    if out_rgba.len != need {
        out_rgba.clear();
        out_rgba.resize(need, 0);
    }
    guard out_rgba.len >= need else { return 0, 0, false; }

    let buf = out_rgba[0..need];
    let px_count = wi * hi;
    for i in px_count {
        let p = i * 4;
        buf[p] = SCOPE_BG_R;
        buf[p + 1] = SCOPE_BG_G;
        buf[p + 2] = SCOPE_BG_B;
        buf[p + 3] = SCOPE_BG_A;
    }
    return wi, hi, true;
}

inline fn scope_set_px(dst: u8[:], w: i64, h: i64, x: i64, y: i64, r: u8, g: u8, b: u8, a: u8) {
    guard x >= 0 && x < w && y >= 0 && y < h else { return; }
    let p = (y * w + x) * 4;
    guard p >= 0 && p + 3 < dst.len else { return; }
    dst[p] = r;
    dst[p + 1] = g;
    dst[p + 2] = b;
    dst[p + 3] = a;
}

fn scope_draw_hline(dst: u8[:], w: i64, h: i64, x0: i64, x1: i64, y: i64, r: u8, g: u8, b: u8, a: u8) {
    guard y >= 0 && y < h && w > 0 else { return; }
    let lo = scope_clamp_i64(x0, 0, w - 1);
    let hi = scope_clamp_i64(x1, 0, w - 1);
    guard lo <= hi else { return; }
    let row_off = y * w * 4;
    guard row_off >= 0 && row_off + w * 4 <= dst.len else { return; }
    let row = dst[row_off..row_off + w * 4];
    for x in lo..hi + 1 {
        let p = x * 4;
        row[p] = r;
        row[p + 1] = g;
        row[p + 2] = b;
        row[p + 3] = a;
    }
}

fn scope_draw_vline(dst: u8[:], w: i64, h: i64, x: i64, y0: i64, y1: i64, r: u8, g: u8, b: u8, a: u8) {
    guard x >= 0 && x < w && h > 0 else { return; }
    let lo = scope_clamp_i64(y0, 0, h - 1);
    let hi = scope_clamp_i64(y1, 0, h - 1);
    guard lo <= hi else { return; }
    for y in lo..hi + 1 {
        scope_set_px(dst, w, h, x, y, r, g, b, a);
    }
}

fn scope_draw_ire_grid(dst: u8[:], w: i64, h: i64) {
    let ires: i64[5] = [0, 25, 50, 75, 100];
    for idx in 5 {
        let ire = ires[idx];
        let gy = h - 1 - ((ire * (h - 1) + 50) / 100);
        scope_draw_hline(dst, w, h, 0, w - 1, gy, SCOPE_GRID_R, SCOPE_GRID_G, SCOPE_GRID_B, SCOPE_GRID_A);
    }
}

fn scope_accum_phosphor(dst: u8[:], w: i64, h: i64, x: i64, y: i64, st: const ScopePhosphor&) {
    guard x >= 0 && x < w && y >= 0 && y < h else { return; }
    let p = (y * w + x) * 4;
    guard p >= 0 && p + 3 < dst.len else { return; }
    if dst[p + 3] < 255 {
        dst[p] = scope_clamp_u8(st.base_r);
        dst[p + 1] = scope_clamp_u8(st.base_g);
        dst[p + 2] = scope_clamp_u8(st.base_b);
        dst[p + 3] = 255;
        return;
    }
    let nr: i32 = dst[p] + st.step_r;
    let ng: i32 = dst[p + 1] + st.step_g;
    let nb: i32 = dst[p + 2] + st.step_b;
    dst[p] = scope_clamp_u8(if nr > st.max_r { st.max_r } else { nr });
    dst[p + 1] = scope_clamp_u8(if ng > st.max_g { st.max_g } else { ng });
    dst[p + 2] = scope_clamp_u8(if nb > st.max_b { st.max_b } else { nb });
}

inline fn scope_val_to_row(val: i32, out_h: i64) -> i64 {
    return out_h - 1 - ((val * (out_h - 1) + 127) / 255);
}

fn scope_valid_input(rgba: const u8[:], w: i32, h: i32) -> i64, i64, bool {
    let wi: i64 = w;
    let hi: i64 = h;
    guard wi > 0 && hi > 0 && wi <= SCOPE_MAX_IN_DIM && hi <= SCOPE_MAX_IN_DIM else {
        return 0, 0, false;
    }
    let need = wi * hi * 4;
    guard need > 0 && need <= rgba.len else { return 0, 0, false; }
    return wi, hi, true;
}

fn scope_waveform_sample_col(
    src:   const u8[:],
    in_w:  i64,
    in_h:  i64,
    sy:    i64,
    ix:    i64,
    dst:   u8[:],
    out_w: i64,
    out_h: i64,
    ox:    i64,
    style: const ScopePhosphor&,
) {
    guard ix >= 0 && ix < in_w else { return; }
    var iy: i64 = 0;
    let max_iters = in_h;
    for _step in max_iters {
        if iy >= in_h { break; }
        let p = (iy * in_w + ix) * 4;
        guard p + 2 < src.len else { break; }
        let y = scope_luma_u8(src[p], src[p + 1], src[p + 2]);
        let py = scope_val_to_row(y, out_h);
        scope_accum_phosphor(dst, out_w, out_h, ox, py, style);
        iy += sy;
    }
}

// Renders a GPU-ready RGBA luma waveform scope (0..100 IRE bottom-to-top) into `out_rgba`.
fn render_luma_waveform(
    rgba:     const u8[:],
    w:        i32,
    h:        i32,
    out_rgba: u8[>..]&,
    out_w:    i32 = SCOPE_WAVEFORM_W,
    out_h:    i32 = SCOPE_WAVEFORM_H,
) {
    let ow, oh, ok_out = scope_prepare_canvas(out_rgba, out_w, out_h);
    guard ok_out else { return; }
    let dst = out_rgba[0..ow * oh * 4];
    scope_draw_ire_grid(dst, ow, oh);
    scope_draw_vline(dst, ow, oh, ow / 4, 0, oh - 1, 32, 42, 56, 218);
    scope_draw_vline(dst, ow, oh, ow / 2, 0, oh - 1, 32, 42, 56, 218);
    scope_draw_vline(dst, ow, oh, (ow * 3) / 4, 0, oh - 1, 32, 42, 56, 218);

    let iw, ih, ok_in = scope_valid_input(rgba, w, h);
    guard ok_in else { return; }
    let src = rgba[0..iw * ih * 4];
    let sy: i64 = if ih > 192 { ih / 192 } else { 1 };
    let style = ScopePhosphor {
        base_r: 24,
        base_g: 128,
        base_b: 48,
        step_r: 8,
        step_g: 24,
        step_b: 10,
        max_r:  160,
        max_g:  255,
        max_b:  180,
    };

    for ox in ow {
        let ix0 = (ox * iw) / ow;
        scope_waveform_sample_col(src, iw, ih, sy, ix0, dst, ow, oh, ox, style);
        if iw > ow {
            let ix1 = ((ox * 2 + 1) * iw) / (ow * 2);
            if ix1 != ix0 {
                scope_waveform_sample_col(src, iw, ih, sy, ix1, dst, ow, oh, ox, style);
            }
        }
    }
}

fn scope_parade_render_third(
    src:    const u8[:],
    iw:     i64,
    ih:     i64,
    dst:    u8[:],
    ow:     i64,
    oh:     i64,
    x0:     i64,
    x1:     i64,
    ch_off: i64,
    style:  const ScopePhosphor&,
) {
    let seg_w = x1 - x0;
    guard seg_w > 0 else { return; }
    let sy: i64 = if ih > 192 { ih / 192 } else { 1 };
    for lx in seg_w {
        let ox = x0 + lx;
        let ix = (lx * iw) / seg_w;
        guard ix >= 0 && ix < iw else { continue; }
        var iy: i64 = 0;
        for _step in ih {
            if iy >= ih { break; }
            let p = (iy * iw + ix) * 4 + ch_off;
            guard p < src.len else { break; }
            let val: i32 = src[p];
            let py = scope_val_to_row(val, oh);
            scope_accum_phosphor(dst, ow, oh, ox, py, style);
            iy += sy;
        }
    }
}

// Renders a GPU-ready RGBA RGB Parade scope (R/G/B split into thirds) into `out_rgba`.
fn render_rgb_parade(
    rgba:     const u8[:],
    w:        i32,
    h:        i32,
    out_rgba: u8[>..]&,
    out_w:    i32 = SCOPE_PARADE_W,
    out_h:    i32 = SCOPE_PARADE_H,
) {
    let ow, oh, ok_out = scope_prepare_canvas(out_rgba, out_w, out_h);
    guard ok_out else { return; }
    let dst = out_rgba[0..ow * oh * 4];
    scope_draw_ire_grid(dst, ow, oh);
    let t1 = ow / 3;
    let t2 = (ow * 2) / 3;
    scope_draw_vline(dst, ow, oh, t1, 0, oh - 1, SCOPE_GRID_R, SCOPE_GRID_G, SCOPE_GRID_B, SCOPE_GRID_A);
    scope_draw_vline(dst, ow, oh, t2, 0, oh - 1, SCOPE_GRID_R, SCOPE_GRID_G, SCOPE_GRID_B, SCOPE_GRID_A);

    let iw, ih, ok_in = scope_valid_input(rgba, w, h);
    guard ok_in else { return; }
    let src = rgba[0..iw * ih * 4];

    let r_style = ScopePhosphor {
        base_r: 132,
        base_g: 24,
        base_b: 28,
        step_r: 24,
        step_g: 10,
        step_b: 10,
        max_r:  255,
        max_g:  128,
        max_b:  128,
    };
    let g_style = ScopePhosphor {
        base_r: 24,
        base_g: 132,
        base_b: 36,
        step_r: 10,
        step_g: 24,
        step_b: 12,
        max_r:  128,
        max_g:  255,
        max_b:  140,
    };
    let b_style = ScopePhosphor {
        base_r: 32,
        base_g: 72,
        base_b: 156,
        step_r: 12,
        step_g: 16,
        step_b: 24,
        max_r:  140,
        max_g:  185,
        max_b:  255,
    };

    scope_parade_render_third(src, iw, ih, dst, ow, oh, 0, t1, 0, r_style);
    scope_parade_render_third(src, iw, ih, dst, ow, oh, t1, t2, 1, g_style);
    scope_parade_render_third(src, iw, ih, dst, ow, oh, t2, ow, 2, b_style);
}

fn scope_draw_circle(
    dst:    u8[:],
    w:      i64,
    h:      i64,
    cx:     i64,
    cy:     i64,
    radius: i64,
    r:      u8,
    g:      u8,
    b:      u8,
    a:      u8,
) {
    guard radius > 0 else { return; }
    var x = radius;
    var y: i64 = 0;
    var err = 1 - x;
    for _step in radius + 2 {
        if x < y { break; }
        scope_set_px(dst, w, h, cx + x, cy + y, r, g, b, a);
        scope_set_px(dst, w, h, cx + y, cy + x, r, g, b, a);
        scope_set_px(dst, w, h, cx - y, cy + x, r, g, b, a);
        scope_set_px(dst, w, h, cx - x, cy + y, r, g, b, a);
        scope_set_px(dst, w, h, cx - x, cy - y, r, g, b, a);
        scope_set_px(dst, w, h, cx - y, cy - x, r, g, b, a);
        scope_set_px(dst, w, h, cx + y, cy - x, r, g, b, a);
        scope_set_px(dst, w, h, cx + x, cy - y, r, g, b, a);
        y += 1;
        if err < 0 {
            err += 2 * y + 1;
        } else {
            x -= 1;
            err += 2 * (y - x + 1);
        }
    }
}

fn scope_draw_box(dst: u8[:], w: i64, h: i64, tx: i64, ty: i64, half: i64, r: u8, g: u8, b: u8, a: u8) {
    scope_draw_hline(dst, w, h, tx - half, tx + half, ty - half, r, g, b, a);
    scope_draw_hline(dst, w, h, tx - half, tx + half, ty + half, r, g, b, a);
    scope_draw_vline(dst, w, h, tx - half, ty - half, ty + half, r, g, b, a);
    scope_draw_vline(dst, w, h, tx + half, ty - half, ty + half, r, g, b, a);
}

fn scope_draw_target_boxes(dst: u8[:], w: i64, h: i64, cx: i64, cy: i64, radius: i64) {
    let rs: i32[6] = [191, 191, 0, 0, 0, 191];
    let gs: i32[6] = [0, 0, 0, 191, 191, 191];
    let bs: i32[6] = [0, 191, 191, 191, 0, 0];
    for i in 6 {
        let r = rs[i];
        let g = gs[i];
        let b = bs[i];
        let cb_s, cr_s = scope_rgb_to_cbcr(r, g, b);
        let tx = cx + (cb_s * radius) / 128;
        let ty = cy - (cr_s * radius) / 128;
        let tr = scope_clamp_u8(60 + r / 2);
        let tg = scope_clamp_u8(60 + g / 2);
        let tb = scope_clamp_u8(60 + b / 2);
        scope_draw_box(dst, w, h, tx, ty, 3, tr, tg, tb, 232);
    }
}

fn scope_draw_vectorscope_grid(dst: u8[:], w: i64, h: i64, cx: i64, cy: i64, radius: i64) {
    scope_draw_hline(dst, w, h, cx - radius, cx + radius, cy, SCOPE_GRID_R, SCOPE_GRID_G, SCOPE_GRID_B, SCOPE_GRID_A);
    scope_draw_vline(dst, w, h, cx, cy - radius, cy + radius, SCOPE_GRID_R, SCOPE_GRID_G, SCOPE_GRID_B, SCOPE_GRID_A);

    let r75 = (radius * 3) / 4;
    scope_draw_circle(dst, w, h, cx, cy, r75, SCOPE_GRID_R, SCOPE_GRID_G, SCOPE_GRID_B, SCOPE_GRID_A);
    scope_draw_circle(dst, w, h, cx, cy, radius, 34, 44, 58, 218);

    // Skin-tone I-line (~123 deg in Cb/Cr space -> upper-left quadrant).
    let steps = radius;
    for s in 1..steps + 1 {
        let lx = cx - (s * 545) / 1000;
        let ly = cy - (s * 839) / 1000;
        scope_set_px(dst, w, h, lx, ly, 96, 78, 54, 224);
    }

    scope_draw_target_boxes(dst, w, h, cx, cy, radius);
}

fn scope_pixel_tint(r: i32, g: i32, b: i32) -> u8, u8, u8 {
    if r == g && g == b {
        return 196, 196, 196;
    }
    var mx = r;
    if g > mx { mx = g; }
    if b > mx { mx = b; }
    if mx <= 0 {
        return 196, 196, 196;
    }
    let tr = scope_clamp_u8((r * 235) / mx + 16);
    let tg = scope_clamp_u8((g * 235) / mx + 16);
    let tb = scope_clamp_u8((b * 235) / mx + 16);
    return tr, tg, tb;
}

fn scope_plot_tint_px(dst: u8[:], w: i64, h: i64, x: i64, y: i64, tr: u8, tg: u8, tb: u8) {
    guard x >= 0 && x < w && y >= 0 && y < h else { return; }
    let p = (y * w + x) * 4;
    guard p >= 0 && p + 3 < dst.len else { return; }
    if dst[p + 3] < 255 {
        dst[p] = tr;
        dst[p + 1] = tg;
        dst[p + 2] = tb;
        dst[p + 3] = 255;
        return;
    }
    let cr: i32 = dst[p];
    let cg: i32 = dst[p + 1];
    let cb: i32 = dst[p + 2];
    dst[p] = ((cr + tr) >> 1) as! u8;
    dst[p + 1] = ((cg + tg) >> 1) as! u8;
    dst[p + 2] = ((cb + tb) >> 1) as! u8;
}

fn scope_vectorscope_sample_row(
    src:    const u8[:],
    iw:     i64,
    iy:     i64,
    sx:     i64,
    dst:    u8[:],
    ow:     i64,
    oh:     i64,
    cx:     i64,
    cy:     i64,
    radius: i64,
) {
    let row_off = iy * iw * 4;
    guard row_off >= 0 && row_off + iw * 4 <= src.len else { return; }
    let row = src[row_off..row_off + iw * 4];
    var ix: i64 = 0;
    for _col in iw {
        if ix >= iw { break; }
        let p = ix * 4;
        guard p + 2 < row.len else { break; }
        let r: i32 = row[p];
        let g: i32 = row[p + 1];
        let b: i32 = row[p + 2];
        let cb_s, cr_s = scope_rgb_to_cbcr(r, g, b);
        let px = scope_clamp_i64(cx + (cb_s * radius) / 128, 0, ow - 1);
        let py = scope_clamp_i64(cy - (cr_s * radius) / 128, 0, oh - 1);
        let tr, tg, tb = scope_pixel_tint(r, g, b);
        scope_plot_tint_px(dst, ow, oh, px, py, tr, tg, tb);
        ix += sx;
    }
}

// Renders a GPU-ready RGBA BT.709 Cb x Cr vectorscope colored by pixel tint into `out_rgba`.
fn render_vectorscope(
    rgba:     const u8[:],
    w:        i32,
    h:        i32,
    out_rgba: u8[>..]&,
    out_w:    i32 = SCOPE_VECTORSCOPE_W,
    out_h:    i32 = SCOPE_VECTORSCOPE_H,
) {
    let ow, oh, ok_out = scope_prepare_canvas(out_rgba, out_w, out_h);
    guard ok_out else { return; }
    let dst = out_rgba[0..ow * oh * 4];
    let cx = ow / 2;
    let cy = oh / 2;
    let min_dim = if ow < oh { ow } else { oh };
    let radius = (min_dim * 44) / 100;
    scope_draw_vectorscope_grid(dst, ow, oh, cx, cy, radius);

    let iw, ih, ok_in = scope_valid_input(rgba, w, h);
    guard ok_in && radius > 0 else { return; }
    let src = rgba[0..iw * ih * 4];
    let sx: i64 = if iw > 160 { iw / 160 } else { 1 };
    let sy: i64 = if ih > 160 { ih / 160 } else { 1 };

    var iy: i64 = 0;
    for _row in ih {
        if iy >= ih { break; }
        scope_vectorscope_sample_row(src, iw, iy, sx, dst, ow, oh, cx, cy, radius);
        iy += sy;
    }
}
