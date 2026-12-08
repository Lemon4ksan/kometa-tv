// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure DisplayList HUD layout, hit-testing, formatting, and rendering for kometa-tv.
namespace kometa_tv_ui;

import std;
import av from "../av";
import kometa_tv from "..";
import raven from "../vendor/goose-raven";

const HUD_BAR_MARGIN:    f32 = 16.0;
const HUD_BAR_HEIGHT:    f32 = 68.0;
const HUD_SEEK_HIT_PAD:  f32 = 8.0;
const HUD_HIDE_DELAY_US: i64 = 2_500_000;
const HUD_MAX_I64:       i64 = 9_223_372_036_854_775_807;

const HUD_COL_BACKDROP:    u32 = 0x11111BFF;
const HUD_COL_GLASS:       u32 = 0x1E1E2E99;
const HUD_COL_BAR_TINT:    u32 = 0x11111BA8;
const HUD_COL_BAR_BORDER:  u32 = 0xCDD6F438;
const HUD_COL_TRACK_BG:    u32 = 0xFFFFFF38;
const HUD_COL_TRACK_FILL:  u32 = 0x89B4FAFF;
const HUD_COL_KNOB:        u32 = 0xCDD6F4FF;
const HUD_COL_BTN_BG:      u32 = 0x313244CC;
const HUD_COL_BTN_BORDER:  u32 = 0xCDD6F430;
const HUD_COL_TEXT:        u32 = 0xCDD6F4FF;
const HUD_COL_TEXT_MUTED:  u32 = 0xA6ADC8FF;
const HUD_COL_MUTE_ACCENT: u32 = 0xF38BA8FF;

enum HudHitAction {
    None,
    TogglePlay,
    SeekRatio,
    ToggleMute,
    ToggleFullscreen,
    CanvasBlank,
}

struct HudState {
    win_w:            f32  = 1280.0,
    win_h:            f32  = 720.0,
    paused:           bool = false,
    muted:            bool = false,
    volume:           f32  = 0.85,
    pos_us:           i64  = 0,
    duration_us:      i64  = 0,
    has_audio:        bool = false,
    dragging_seek:    bool = false,
    last_activity_us: i64  = 0,
    now_us:           i64  = 0,
}

struct HudLayout {
    video_x: f32 = 0.0,
    video_y: f32 = 0.0,
    video_w: f32 = 0.0,
    video_h: f32 = 0.0,
    bar_x:   f32 = 0.0,
    bar_y:   f32 = 0.0,
    bar_w:   f32 = 0.0,
    bar_h:   f32 = 0.0,
    track_x: f32 = 0.0,
    track_y: f32 = 0.0,
    track_w: f32 = 0.0,
    track_h: f32 = 0.0,
    play_x:  f32 = 0.0,
    play_y:  f32 = 0.0,
    play_w:  f32 = 0.0,
    play_h:  f32 = 0.0,
    mute_x:  f32 = 0.0,
    mute_y:  f32 = 0.0,
    mute_w:  f32 = 0.0,
    mute_h:  f32 = 0.0,
    fs_x:    f32 = 0.0,
    fs_y:    f32 = 0.0,
    fs_w:    f32 = 0.0,
    fs_h:    f32 = 0.0,
}

fn hud_clamp_f32(v: f32, lo: f32, hi: f32) -> f32 {
    if !(v >= lo) { return lo; }
    if v > hi { return hi; }
    return v;
}

fn hud_max_f32(a: f32, b: f32) -> f32 {
    return if a > b { a } else { b };
}

fn hud_min_f32(a: f32, b: f32) -> f32 {
    return if a < b { a } else { b };
}

fn hud_point_in_rect(px: f32, py: f32, rx: f32, ry: f32, rw: f32, rh: f32) -> bool {
    guard rw > 0.0 && rh > 0.0 else { return false; }
    return px >= rx && px <= rx + rw && py >= ry && py <= ry + rh;
}

fn hud_fit_video_rect(lay: HudLayout&, w: f32, h: f32, vid_w: i64, vid_h: i64) {
    guard w > 0.0 && h > 0.0 && vid_w > 0 && vid_h > 0 else { return; }
    let wf:  f64 = w;
    let hf:  f64 = h;
    let vwf: f64 = vid_w;
    let vhf: f64 = vid_h;
    if wf * vhf >= hf * vwf {
        lay.video_h = h;
        lay.video_w = ((hf * vwf) / vhf) as f32;
    } else {
        lay.video_w = w;
        lay.video_h = ((wf * vhf) / vwf) as f32;
    }
    lay.video_w = hud_clamp_f32(lay.video_w, 0.0, w);
    lay.video_h = hud_clamp_f32(lay.video_h, 0.0, h);
    lay.video_x = hud_max_f32((w - lay.video_w) * 0.5, 0.0);
    lay.video_y = hud_max_f32((h - lay.video_h) * 0.5, 0.0);
}

fn hud_layout_controls(lay: HudLayout&) {
    let row_gap = hud_min_f32(10.0, lay.bar_h * 0.15);
    let pad_bot = hud_min_f32(8.0, lay.bar_h * 0.12);
    let row_top = lay.track_y + lay.track_h + row_gap;
    let row_h = hud_max_f32(lay.bar_y + lay.bar_h - pad_bot - row_top, 0.0);
    guard row_h > 0.0 && lay.track_w > 0.0 else { return; }

    let gap = hud_min_f32(8.0, lay.track_w * 0.04);
    let avail = hud_max_f32(lay.track_w - gap * 2.0, 0.0);
    let want_sum: f32 = 166.0;
    let scale = if avail < want_sum { avail / want_sum } else { 1.0 };

    lay.play_w = 44.0 * scale;
    lay.mute_w = 78.0 * scale;
    lay.fs_w = 44.0 * scale;
    lay.play_h = row_h;
    lay.mute_h = row_h;
    lay.fs_h = row_h;

    lay.play_x = lay.track_x;
    lay.play_y = row_top;
    lay.mute_x = lay.play_x + lay.play_w + gap;
    lay.mute_y = row_top;
    lay.fs_x = hud_max_f32(lay.track_x + lay.track_w - lay.fs_w, lay.mute_x + lay.mute_w + gap);
    lay.fs_y = row_top;
}

// Computes letterboxed video bounds and responsive bottom overlay controls for `(win_w, win_h)`.
fn hud_compute_layout(win_w: f32, win_h: f32, vid_w: i64, vid_h: i64) -> HudLayout {
    var lay = HudLayout { .. };
    let w: f32 = if win_w > 0.0 { win_w } else { 0.0 };
    let h: f32 = if win_h > 0.0 { win_h } else { 0.0 };
    guard w > 0.0 && h > 0.0 else { return lay; }

    hud_fit_video_rect(lay, w, h, vid_w, vid_h);

    let margin_x = hud_min_f32(HUD_BAR_MARGIN, w * 0.125);
    let margin_y = hud_min_f32(HUD_BAR_MARGIN, h * 0.125);
    lay.bar_w = hud_max_f32(w - margin_x * 2.0, 0.0);
    lay.bar_h = hud_min_f32(HUD_BAR_HEIGHT, hud_max_f32(h - margin_y * 2.0, 0.0));
    lay.bar_x = margin_x;
    lay.bar_y = hud_max_f32(h - margin_y - lay.bar_h, 0.0);

    let pad_x = hud_min_f32(16.0, lay.bar_w * 0.08);
    let pad_top = hud_min_f32(12.0, lay.bar_h * 0.18);
    lay.track_x = lay.bar_x + pad_x;
    lay.track_w = hud_max_f32(lay.bar_w - pad_x * 2.0, 0.0);
    lay.track_y = lay.bar_y + pad_top;
    let max_track_h = hud_max_f32(lay.bar_h * 0.2, 1.0);
    lay.track_h = hud_min_f32(hud_clamp_f32(lay.bar_h * 0.12, 2.0, 6.0), max_track_h);

    hud_layout_controls(lay);
    return lay;
}

// Returns true while paused, dragging the seek bar, or within 2.5s of user activity.
fn hud_is_visible(st: const HudState&) -> bool {
    if st.paused || st.dragging_seek { return true; }
    if st.now_us <= st.last_activity_us { return true; }
    if st.last_activity_us <= HUD_MAX_I64 - HUD_HIDE_DELAY_US {
        return st.now_us <= st.last_activity_us + HUD_HIDE_DELAY_US;
    }
    return true;
}

// Maps horizontal pointer coordinate `px` onto the seek track ratio clamped to `[0.0, 1.0]`.
fn hud_seek_ratio(lay: const HudLayout&, px: f32) -> f32 {
    guard lay.track_w > 0.0 else { return 0.0; }
    return hud_clamp_f32((px - lay.track_x) / lay.track_w, 0.0, 1.0);
}

// Hit-tests pointer `(px, py)` against visible HUD controls or returns `CanvasBlank`.
fn hud_hit_test(lay: const HudLayout&, visible: bool, px: f32, py: f32) -> HudHitAction, f32 {
    guard visible else { return HudHitAction.CanvasBlank, 0.0; }

    if lay.track_w > 0.0 && lay.track_h > 0.0 {
        let hit_x0 = hud_max_f32(lay.bar_x, lay.track_x - HUD_SEEK_HIT_PAD);
        let hit_x1 = hud_min_f32(lay.bar_x + lay.bar_w, lay.track_x + lay.track_w + HUD_SEEK_HIT_PAD);
        let hit_y0 = hud_max_f32(lay.bar_y, lay.track_y - HUD_SEEK_HIT_PAD);
        let max_y1 = if lay.play_y > lay.track_y + lay.track_h {
            lay.play_y - 0.5
        } else {
            lay.bar_y + lay.bar_h
        };
        let hit_y1 = hud_min_f32(lay.track_y + lay.track_h + HUD_SEEK_HIT_PAD, max_y1);
        if px >= hit_x0 && px <= hit_x1 && py >= hit_y0 && py <= hit_y1 {
            return HudHitAction.SeekRatio, hud_seek_ratio(lay, px);
        }
    }

    if hud_point_in_rect(px, py, lay.play_x, lay.play_y, lay.play_w, lay.play_h) {
        return HudHitAction.TogglePlay, 0.0;
    }
    if hud_point_in_rect(px, py, lay.mute_x, lay.mute_y, lay.mute_w, lay.mute_h) {
        return HudHitAction.ToggleMute, 0.0;
    }
    if hud_point_in_rect(px, py, lay.fs_x, lay.fs_y, lay.fs_w, lay.fs_h) {
        return HudHitAction.ToggleFullscreen, 0.0;
    }
    if hud_point_in_rect(px, py, lay.bar_x, lay.bar_y, lay.bar_w, lay.bar_h) {
        return HudHitAction.None, 0.0;
    }
    return HudHitAction.CanvasBlank, 0.0;
}

fn hud_append_two_digits(v: i64, out: u8[>..]&) {
    if v < 10 { out.push('0'); }
    out.append(str(v));
}

fn hud_append_clock_sec(total_s: i64, with_hours: bool, out: u8[>..]&) {
    let s = if total_s > 0 { total_s } else { 0 };
    let secs = s % 60;
    let total_m = s / 60;
    if with_hours {
        let hrs = total_m / 60;
        let mins = total_m % 60;
        hud_append_two_digits(hrs, out);
        out.push(':');
        hud_append_two_digits(mins, out);
    } else {
        hud_append_two_digits(total_m, out);
    }
    out.push(':');
    hud_append_two_digits(secs, out);
}

// Formats `cur_us / dur_us` into `out` as `MM:SS / MM:SS` or `HH:MM:SS / HH:MM:SS`.
fn hud_format_timecode(cur_us: i64, dur_us: i64, out: u8[>..]&) {
    out.clear();
    let cur_s = if cur_us > 0 { cur_us / 1_000_000 } else { 0 };
    let dur_s = if dur_us > 0 { dur_us / 1_000_000 } else { 0 };
    let use_hours = cur_s >= 3600 || dur_s >= 3600;
    hud_append_clock_sec(cur_s, use_hours, out);
    out.append(" / ");
    hud_append_clock_sec(dur_s, use_hours, out);
}

fn hud_codec_name(codec: kometa_tv::VideoCodec) -> const u8[:] {
    match codec {
        H264 => { return "H.264"; },
        Vp8 => { return "VP8"; },
        Vp9 => { return "VP9"; },
        Av1 => { return "AV1"; },
        Unknown => { return "VIDEO"; },
    }
}

fn hud_append_sample_rate(sr: u32, out: u8[>..]&) {
    if sr == 0 {
        out.append("Audio");
        return;
    }
    if sr % 1000 == 0 {
        out.append(str(sr / 1000, "kHz"));
        return;
    }
    if sr % 100 == 0 {
        out.append(str(sr / 1000, ".", (sr % 1000) / 100, "kHz"));
        return;
    }
    out.append(str(sr, "Hz"));
}

// Formats stream codec, dimensions, and audio summary into `out`.
fn hud_format_status(
    info:      const kometa_av::AvMediaInfo&,
    has_audio: bool,
    muted:     bool,
    vol:       f32,
    out:       u8[>..]&,
) {
    out.clear();
    out.append(hud_codec_name(info.video_codec));
    if info.width > 0 && info.height > 0 {
        out.append(str(" ", info.width, "x", info.height));
    }
    if !has_audio {
        out.append(" | No Audio");
        return;
    }
    out.append(" | ");
    hud_append_sample_rate(info.sample_rate, out);
    if muted {
        out.append(" (Muted)");
    } else if !(vol > 0.0) {
        out.append(" (0%)");
    }
}

fn hud_format_mute_label(st: const HudState&, out: u8[>..]&) {
    out.clear();
    if st.muted {
        out.append("MUTE");
        return;
    }
    let vol_d: f64 = hud_clamp_f32(st.volume, 0.0, 1.0);
    let pct = (vol_d * 100.0 + 0.5) as! i64;
    out.append(str("VOL ", pct, "%"));
}

fn hud_draw_bar_chrome(dl: raven::DisplayList&, lay: const HudLayout&) {
    let radius = hud_min_f32(12.0, hud_min_f32(lay.bar_w, lay.bar_h) * 0.25);
    let _ = raven::dl_push_glass(dl, lay.bar_x, lay.bar_y, lay.bar_w, lay.bar_h, radius, HUD_COL_GLASS);
    let _ = raven::dl_push_rect(dl, lay.bar_x, lay.bar_y, lay.bar_w, lay.bar_h, radius, HUD_COL_BAR_TINT);
    let _ = raven::dl_push_rect_outline(
        dl,
        lay.bar_x,
        lay.bar_y,
        lay.bar_w,
        lay.bar_h,
        radius,
        1.0,
        HUD_COL_BAR_BORDER,
    );
}

fn hud_draw_seek_bar(dl: raven::DisplayList&, lay: const HudLayout&, st: const HudState&) {
    guard lay.track_w > 0.0 && lay.track_h > 0.0 else { return; }
    var ratio: f32 = 0.0;
    if st.duration_us > 0 {
        let c = if st.pos_us > 0 { st.pos_us } else { 0 };
        let clamped_c = if c < st.duration_us { c } else { st.duration_us };
        let cf: f64 = clamped_c;
        let df: f64 = st.duration_us;
        ratio = hud_clamp_f32((cf / df) as f32, 0.0, 1.0);
    }

    let tr = lay.track_h * 0.5;
    let _ = raven::dl_push_rect(dl, lay.track_x, lay.track_y, lay.track_w, lay.track_h, tr, HUD_COL_TRACK_BG);
    let fill_w = lay.track_w * ratio;
    if fill_w > 0.5 {
        let _ = raven::dl_push_rect(dl, lay.track_x, lay.track_y, fill_w, lay.track_h, tr, HUD_COL_TRACK_FILL);
    }
    let knob_x = lay.track_x + fill_w;
    let knob_y = lay.track_y + lay.track_h * 0.5;
    let knob_r = hud_clamp_f32(
        if st.dragging_seek { lay.track_h * 1.25 } else { lay.track_h },
        3.0,
        8.0,
    );
    let _ = raven::dl_push_circle(dl, knob_x, knob_y, knob_r, HUD_COL_KNOB);
}

fn hud_draw_button(
    dl:      raven::DisplayList&,
    x:       f32,
    y:       f32,
    w:       f32,
    h:       f32,
    font_id: u32,
    label:   const u8[:],
    fg_rgba: u32,
) {
    guard w > 4.0 && h > 4.0 else { return; }
    let r = hud_min_f32(6.0, hud_min_f32(w, h) * 0.25);
    let _ = raven::dl_push_rect(dl, x, y, w, h, r, HUD_COL_BTN_BG);
    let _ = raven::dl_push_rect_outline(dl, x, y, w, h, r, 1.0, HUD_COL_BTN_BORDER);
    guard w >= 20.0 else { return; }
    let font_sz = hud_clamp_f32(h * 0.44, 9.0, 14.0);
    let tm = raven::estimate_text_metrics_fallback(label, font_sz, false);
    let tx = x + hud_max_f32((w - tm.width_px) * 0.5, 4.0);
    let ty = y + hud_max_f32((h - font_sz) * 0.5, 2.0);
    let _ = raven::dl_push_text(dl, font_id, font_sz, tx, ty, label, fg_rgba);
}

fn hud_draw_labels(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    st:        const HudState&,
    info:      const kometa_av::AvMediaInfo&,
    font_ui:   u32,
    font_mono: u32,
) {
    guard lay.play_h >= 12.0 else { return; }
    let font_sz = hud_clamp_f32(lay.play_h * 0.42, 10.0, 14.0);
    let text_y = lay.play_y + hud_max_f32((lay.play_h - font_sz) * 0.5, 2.0);
    let max_right = lay.fs_x - 10.0;

    var tc: u8[>..] = [];
    hud_format_timecode(st.pos_us, st.duration_us, tc);
    let tc_x = lay.mute_x + lay.mute_w + 14.0;
    let tc_tm = raven::estimate_text_metrics_fallback(tc[..], font_sz, true);
    guard tc_x + tc_tm.width_px <= max_right else { return; }
    let _ = raven::dl_push_text(dl, font_mono, font_sz, tc_x, text_y, tc[..], HUD_COL_TEXT);

    var status: u8[>..] = [];
    hud_format_status(info, st.has_audio, st.muted, st.volume, status);
    let st_tm = raven::estimate_text_metrics_fallback(status[..], font_sz, false);
    let st_x = max_right - st_tm.width_px;
    if st_x >= tc_x + tc_tm.width_px + 16.0 {
        let _ = raven::dl_push_text(dl, font_ui, font_sz, st_x, text_y, status[..], HUD_COL_TEXT_MUTED);
    }
}

// Emits backdrop, optional video quad, and translucent DisplayList HUD controls into `dl`.
fn hud_render(
    dl:        raven::DisplayList&,
    tex_id:    u32,
    lay:       const HudLayout&,
    st:        const HudState&,
    info:      const kometa_av::AvMediaInfo&,
    font_ui:   u32,
    font_mono: u32,
) {
    raven::dl_clear(dl);
    let win_w: f32 = if st.win_w > 0.0 { st.win_w } else { 0.0 };
    let win_h: f32 = if st.win_h > 0.0 { st.win_h } else { 0.0 };
    guard win_w > 0.0 && win_h > 0.0 else { return; }

    let _ = raven::dl_push_rect(dl, 0.0, 0.0, win_w, win_h, 0.0, HUD_COL_BACKDROP);
    if tex_id != 0 && lay.video_w > 0.0 && lay.video_h > 0.0 {
        let _ = raven::dl_push_image(dl, tex_id, lay.video_x, lay.video_y, lay.video_w, lay.video_h, 0xFFFFFFFF);
    }
    guard hud_is_visible(st) && lay.bar_w > 0.0 && lay.bar_h > 0.0 else { return; }

    hud_draw_bar_chrome(dl, lay);
    hud_draw_seek_bar(dl, lay, st);

    let play_lbl = if st.paused { ">" } else { "||" };
    hud_draw_button(dl, lay.play_x, lay.play_y, lay.play_w, lay.play_h, font_ui, play_lbl, HUD_COL_TEXT);

    var mute_lbl: u8[>..] = [];
    hud_format_mute_label(st, mute_lbl);
    let mute_col = if st.muted {
        HUD_COL_MUTE_ACCENT
    } else if !st.has_audio {
        HUD_COL_TEXT_MUTED
    } else {
        HUD_COL_TEXT
    };
    hud_draw_button(
        dl,
        lay.mute_x,
        lay.mute_y,
        lay.mute_w,
        lay.mute_h,
        font_ui,
        mute_lbl[..],
        mute_col,
    );
    hud_draw_button(dl, lay.fs_x, lay.fs_y, lay.fs_w, lay.fs_h, font_ui, "[ ]", HUD_COL_TEXT);
    hud_draw_labels(dl, lay, st, info, font_ui, font_mono);
}
