// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Studio D65 Reference DisplayList HUD layout, hit-testing, formatting, and rendering for kometa-tv.
namespace kometa_tv_ui;

import std;
import av from "../av";
import kometa_tv from "..";
import raven from "../vendor/goose-raven";

const HUD_TOP_HEIGHT:    f32 = 38.0;
const HUD_BAR_MARGIN:    f32 = 0.0;
const HUD_BAR_HEIGHT:    f32 = 72.0;
const HUD_BAR_MAX_W:     f32 = 10000.0;
const HUD_SEEK_HIT_PAD:  f32 = 8.0;
const HUD_HIDE_DELAY_US: i64 = 2_500_000;
const HUD_MAX_I64:       i64 = 9_223_372_036_854_775_807;

const HUD_COL_BACKDROP:    u32 = 0x0B0B0DFF;
const HUD_COL_VIDEO_FRAME: u32 = 0x27272E99;
const HUD_COL_TOP_GLASS:   u32 = 0x131316E6;
const HUD_COL_TOP_TINT:    u32 = 0x131316F4;
const HUD_COL_TOP_BORDER:  u32 = 0x27272EFF;
const HUD_COL_GLASS:       u32 = 0x131316E6;
const HUD_COL_BAR_TINT:    u32 = 0x131316F4;
const HUD_COL_BAR_BORDER:  u32 = 0x27272EFF;
const HUD_COL_WELL_BG:     u32 = 0x1B1B20F2;
const HUD_COL_TRACK_BG:    u32 = 0x2A2A32FF;
const HUD_COL_TRACK_FILL:  u32 = 0xE5A00DFF; // Studio Amber
const HUD_COL_TALLY_LIVE:  u32 = 0x2EC486FF; // Reference Tally Green
const HUD_COL_KNOB:        u32 = 0xF2F2F5FF; // Neutral Ivory
const HUD_COL_KNOB_HALO:   u32 = 0xE5A00D38;
const HUD_COL_BTN_HOVER:   u32 = 0xFFFFFF16;
const HUD_COL_PLAY_BG:     u32 = 0x23232AFF;
const HUD_COL_PLAY_HOVER:  u32 = 0x2E2E38FF;
const HUD_COL_CLOSE_HOVER: u32 = 0xDC4C4CE0;
const HUD_COL_TEXT:        u32 = 0xF2F2F5FF; // D65 White
const HUD_COL_TEXT_MUTED:  u32 = 0x8E8E99FF; // Studio Slate
const HUD_COL_MUTE_ACCENT: u32 = 0xDC4C4CFF; // Signal Crimson
const HUD_COL_ERR_PILL_BG: u32 = 0x1A1112E8;
const HUD_COL_AB_SEG:      u32 = 0xDC4C4C70;
const HUD_COL_AB_MARK:     u32 = 0xFF5A5FFF;
const HUD_COL_DROP_TINT:   u32 = 0xE5A00D14;
const HUD_COL_DROP_BORDER: u32 = 0xE5A00DEE;
const HUD_COL_DROP_GLOW:   u32 = 0xE5A00D38;

enum HudHitAction {
    None,
    OpenFile,
    TogglePlay,
    StepBackward,
    StepForward,
    PrevTrack,
    NextTrack,
    SeekRatio,
    ToggleMute,
    VolumeRatio,
    ToggleTimeMode,
    CycleSpeed,
    ToggleLoop,
    ToggleSubs,
    ToggleAnalyzer,
    ToggleFullscreen,
    DragWindow,
    WinMinimize,
    WinMaximize,
    WinClose,
    CanvasBlank,
}

// Clickable targets inside the Standby empty screen.
enum EmptyHitAction {
    None,
    OpenFile,
    PasteClipboard,
    ToggleHelp,
}

struct EmptyLayout {
    card_x:  f32 = 0.0,
    card_y:  f32 = 0.0,
    card_w:  f32 = 0.0,
    card_h:  f32 = 0.0,
    open_x:  f32 = 0.0,
    open_y:  f32 = 0.0,
    open_w:  f32 = 0.0,
    open_h:  f32 = 0.0,
    paste_x: f32 = 0.0,
    paste_y: f32 = 0.0,
    paste_w: f32 = 0.0,
    paste_h: f32 = 0.0,
    help_x:  f32 = 0.0,
    help_y:  f32 = 0.0,
    help_w:  f32 = 0.0,
    help_h:  f32 = 0.0,
}

struct HudState {
    win_w:            f32                      = 1280.0,
    win_h:            f32                      = 720.0,
    paused:           bool                     = false,
    ended:            bool                     = false,
    muted:            bool                     = false,
    volume:           f32                      = 0.85,
    pos_us:           i64                      = 0,
    duration_us:      i64                      = 0,
    has_audio:        bool                     = false,
    dragging_seek:    bool                     = false,
    dragging_vol:     bool                     = false,
    maximized:        bool                     = false,
    pointer_in:       bool                     = false,
    hover_x:          f32                      = -1.0,
    hover_y:          f32                      = -1.0,
    hover_action:     HudHitAction             = HudHitAction.None,
    video_error:      bool                     = false,
    video_err:        kometa_video::VideoError = kometa_video::VideoError.Ok,
    last_activity_us: i64                      = 0,
    now_us:           i64                      = 0,
    speed_milli:      i32                      = 1000,
    loop_enabled:     bool                     = false,
    sub_enabled:      bool                     = true,
    sub_loaded:       bool                     = false,
    show_stats:       bool                     = false,
    show_remaining:   bool                     = false,
    show_help:        bool                     = false,
    playlist_idx:     i64                      = 0,
    playlist_count:   i64                      = 1,
    drop_active:      bool                     = false,
    ab_a_us:          i64                      = -1,
    ab_b_us:          i64                      = -1,
    topmost:          bool                     = false,
    rotation_deg:     i32                      = 0,
    zoom_mode:        i32                      = 0,
    analyzer_open:    bool                     = false,
    overlay_mode:     i32                      = 0,
    channel_mode:     i32                      = 0,
    scope_mode:       i32                      = 0,
    osd_expire_us:    i64                      = 0,
    osd_len:          i32                      = 0,
    osd_text:         u8[96]                   = [0; 96],
}

struct HudLayout {
    video_x:  f32 = 0.0,
    video_y:  f32 = 0.0,
    video_w:  f32 = 0.0,
    video_h:  f32 = 0.0,
    top_x:    f32 = 0.0,
    top_y:    f32 = 0.0,
    top_w:    f32 = 0.0,
    top_h:    f32 = 0.0,
    open_x:   f32 = 0.0,
    open_y:   f32 = 0.0,
    open_w:   f32 = 0.0,
    open_h:   f32 = 0.0,
    min_x:    f32 = 0.0,
    min_y:    f32 = 0.0,
    min_w:    f32 = 0.0,
    min_h:    f32 = 0.0,
    max_x:    f32 = 0.0,
    max_y:    f32 = 0.0,
    max_w:    f32 = 0.0,
    max_h:    f32 = 0.0,
    close_x:  f32 = 0.0,
    close_y:  f32 = 0.0,
    close_w:  f32 = 0.0,
    close_h:  f32 = 0.0,
    bar_x:    f32 = 0.0,
    bar_y:    f32 = 0.0,
    bar_w:    f32 = 0.0,
    bar_h:    f32 = 0.0,
    track_x:  f32 = 0.0,
    track_y:  f32 = 0.0,
    track_w:  f32 = 0.0,
    track_h:  f32 = 0.0,
    play_x:   f32 = 0.0,
    play_y:   f32 = 0.0,
    play_w:   f32 = 0.0,
    play_h:   f32 = 0.0,
    step_b_x: f32 = 0.0,
    step_b_y: f32 = 0.0,
    step_b_w: f32 = 0.0,
    step_b_h: f32 = 0.0,
    step_f_x: f32 = 0.0,
    step_f_y: f32 = 0.0,
    step_f_w: f32 = 0.0,
    step_f_h: f32 = 0.0,
    prev_x:   f32 = 0.0,
    prev_y:   f32 = 0.0,
    prev_w:   f32 = 0.0,
    prev_h:   f32 = 0.0,
    next_x:   f32 = 0.0,
    next_y:   f32 = 0.0,
    next_w:   f32 = 0.0,
    next_h:   f32 = 0.0,
    mute_x:   f32 = 0.0,
    mute_y:   f32 = 0.0,
    mute_w:   f32 = 0.0,
    mute_h:   f32 = 0.0,
    vol_x:    f32 = 0.0,
    vol_y:    f32 = 0.0,
    vol_w:    f32 = 0.0,
    vol_h:    f32 = 0.0,
    speed_x:  f32 = 0.0,
    speed_y:  f32 = 0.0,
    speed_w:  f32 = 0.0,
    speed_h:  f32 = 0.0,
    loop_x:   f32 = 0.0,
    loop_y:   f32 = 0.0,
    loop_w:   f32 = 0.0,
    loop_h:   f32 = 0.0,
    sub_x:    f32 = 0.0,
    sub_y:    f32 = 0.0,
    sub_w:    f32 = 0.0,
    sub_h:    f32 = 0.0,
    anlz_x:   f32 = 0.0,
    anlz_y:   f32 = 0.0,
    anlz_w:   f32 = 0.0,
    anlz_h:   f32 = 0.0,
    fs_x:     f32 = 0.0,
    fs_y:     f32 = 0.0,
    fs_w:     f32 = 0.0,
    fs_h:     f32 = 0.0,
    tc_x:     f32 = 0.0,
    tc_y:     f32 = 0.0,
    tc_w:     f32 = 0.0,
    tc_h:     f32 = 0.0,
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

fn hud_layout_top_bar(lay: HudLayout&, w: f32, h: f32) {
    guard w >= 160.0 && h >= 140.0 else { return; }
    lay.top_x = 0.0;
    lay.top_y = 0.0;
    lay.top_w = w;
    lay.top_h = hud_min_f32(HUD_TOP_HEIGHT, h * 0.4);

    guard lay.top_w >= 140.0 else { return; }
    let bw: f32 = 42.0;
    let bh = lay.top_h;
    lay.close_x = lay.top_x + lay.top_w - bw;
    lay.close_y = lay.top_y;
    lay.close_w = bw;
    lay.close_h = bh;

    lay.max_x = lay.close_x - bw;
    lay.max_y = lay.top_y;
    lay.max_w = bw;
    lay.max_h = bh;

    lay.min_x = lay.max_x - bw;
    lay.min_y = lay.top_y;
    lay.min_w = bw;
    lay.min_h = bh;

    if lay.top_w >= 260.0 {
        let ow: f32 = 30.0;
        let oh = hud_min_f32(26.0, lay.top_h - 6.0);
        lay.open_w = ow;
        lay.open_h = oh;
        lay.open_x = lay.min_x - 14.0 - ow;
        lay.open_y = lay.top_y + (lay.top_h - oh) * 0.5;
    }
}

fn hud_layout_controls_wide(lay: HudLayout&, row_top: f32, row_h: f32) {
    let cy = row_top + row_h * 0.5;
    let cx = lay.bar_x + lay.bar_w * 0.5;
    let bh = hud_min_f32(28.0, row_h);

    lay.play_w = 38.0;
    lay.play_h = hud_min_f32(32.0, row_h);
    lay.play_x = cx - lay.play_w * 0.5;
    lay.play_y = cy - lay.play_h * 0.5;

    lay.step_b_w = 28.0;
    lay.step_b_h = bh;
    lay.step_b_x = lay.play_x - 6.0 - lay.step_b_w;
    lay.step_b_y = cy - bh * 0.5;

    lay.step_f_w = 28.0;
    lay.step_f_h = bh;
    lay.step_f_x = lay.play_x + lay.play_w + 6.0;
    lay.step_f_y = cy - bh * 0.5;

    var cluster_left = lay.step_b_x;
    if lay.bar_w >= 760.0 {
        lay.prev_w = 28.0;
        lay.prev_h = bh;
        lay.prev_x = lay.step_b_x - 4.0 - 28.0;
        lay.prev_y = cy - bh * 0.5;

        lay.next_w = 28.0;
        lay.next_h = bh;
        lay.next_x = lay.step_f_x + lay.step_f_w + 4.0;
        lay.next_y = cy - bh * 0.5;
        cluster_left = lay.prev_x;
    }

    lay.tc_x = lay.bar_x + 16.0;
    lay.tc_y = row_top;
    lay.tc_w = 104.0;
    lay.tc_h = row_h;

    lay.mute_w = 28.0;
    lay.mute_h = bh;
    lay.mute_x = lay.tc_x + lay.tc_w + 10.0;
    lay.mute_y = cy - bh * 0.5;

    if lay.mute_x + lay.mute_w + 72.0 <= cluster_left - 8.0 {
        lay.vol_w = 64.0;
        lay.vol_h = hud_min_f32(24.0, row_h);
        lay.vol_x = lay.mute_x + lay.mute_w + 6.0;
        lay.vol_y = cy - lay.vol_h * 0.5;
    }

    lay.fs_w = 28.0;
    lay.fs_h = bh;
    lay.fs_x = lay.bar_x + lay.bar_w - 16.0 - lay.fs_w;
    lay.fs_y = cy - bh * 0.5;

    lay.anlz_w = 68.0;
    lay.anlz_h = hud_min_f32(26.0, row_h);
    lay.anlz_x = lay.fs_x - 8.0 - lay.anlz_w;
    lay.anlz_y = cy - lay.anlz_h * 0.5;

    lay.sub_w = 28.0;
    lay.sub_h = bh;
    lay.sub_x = lay.anlz_x - 6.0 - lay.sub_w;
    lay.sub_y = cy - bh * 0.5;

    lay.loop_w = 28.0;
    lay.loop_h = bh;
    lay.loop_x = lay.sub_x - 4.0 - lay.loop_w;
    lay.loop_y = cy - bh * 0.5;

    lay.speed_w = 42.0;
    lay.speed_h = hud_min_f32(26.0, row_h);
    lay.speed_x = lay.loop_x - 6.0 - lay.speed_w;
    lay.speed_y = cy - lay.speed_h * 0.5;
}

fn hud_layout_extra_controls(lay: HudLayout&, row_top: f32, row_h: f32) {
    guard lay.bar_w >= 340.0 && row_h >= 16.0 else { return; }
    let btn_gap: f32 = 6.0;
    let btn_h = hud_min_f32(28.0, row_h);

    var right_anchor = lay.fs_x;
    if lay.bar_w >= 500.0 {
        lay.anlz_w = 64.0;
        lay.anlz_h = hud_min_f32(26.0, row_h);
        lay.anlz_x = right_anchor - btn_gap - lay.anlz_w;
        lay.anlz_y = row_top + (row_h - lay.anlz_h) * 0.5;
        right_anchor = lay.anlz_x;
    }

    lay.loop_w = 28.0;
    lay.loop_h = btn_h;
    lay.loop_x = right_anchor - btn_gap - lay.loop_w;
    lay.loop_y = row_top + (row_h - lay.loop_h) * 0.5;

    guard lay.bar_w >= 410.0 else { return; }
    lay.speed_w = 42.0;
    lay.speed_h = hud_min_f32(26.0, row_h);
    lay.speed_x = lay.loop_x - btn_gap - lay.speed_w;
    lay.speed_y = row_top + (row_h - lay.speed_h) * 0.5;

    guard lay.bar_w >= 470.0 else { return; }
    lay.sub_w = 28.0;
    lay.sub_h = btn_h;
    lay.sub_x = lay.speed_x - btn_gap - lay.sub_w;
    lay.sub_y = row_top + (row_h - lay.sub_h) * 0.5;
}

fn hud_layout_timecode_hit(lay: HudLayout&) {
    let tc_left = if lay.vol_w > 0.0 { lay.vol_x + lay.vol_w + 52.0 } else { lay.mute_x + lay.mute_w + 12.0 };
    var right_lim = lay.fs_x;
    if lay.sub_w > 0.0 {
        right_lim = lay.sub_x;
    } else if lay.speed_w > 0.0 {
        right_lim = lay.speed_x;
    } else if lay.loop_w > 0.0 {
        right_lim = lay.loop_x;
    } else if lay.anlz_w > 0.0 {
        right_lim = lay.anlz_x;
    }
    let avail = right_lim - 10.0 - tc_left;
    guard avail >= 76.0 else { return; }
    lay.tc_x = tc_left - 4.0;
    lay.tc_y = lay.play_y;
    lay.tc_w = hud_min_f32(120.0, avail + 4.0);
    lay.tc_h = lay.play_h;
}

fn hud_layout_controls_compact(lay: HudLayout&, row_top: f32, row_h: f32) {
    let gap = hud_min_f32(8.0, lay.track_w * 0.04);
    let avail = hud_max_f32(lay.track_w - gap * 2.0, 0.0);
    let want_btns: f32 = 94.0;
    let scale = if avail < want_btns { avail / want_btns } else { 1.0 };

    lay.play_w = 34.0 * scale;
    lay.play_h = hud_min_f32(30.0 * scale, row_h);
    lay.mute_w = 28.0 * scale;
    lay.mute_h = hud_min_f32(28.0 * scale, row_h);
    lay.fs_w = 28.0 * scale;
    lay.fs_h = hud_min_f32(28.0 * scale, row_h);

    lay.play_x = lay.track_x;
    lay.play_y = row_top + (row_h - lay.play_h) * 0.5;
    lay.mute_x = lay.play_x + lay.play_w + gap;
    lay.mute_y = row_top + (row_h - lay.mute_h) * 0.5;
    lay.fs_x = hud_max_f32(lay.track_x + lay.track_w - lay.fs_w, lay.mute_x + lay.mute_w + gap);
    lay.fs_y = row_top + (row_h - lay.fs_h) * 0.5;

    if lay.bar_w >= 380.0 && row_h >= 16.0 {
        lay.vol_w = 60.0;
        lay.vol_h = hud_min_f32(24.0, row_h);
        lay.vol_x = lay.mute_x + lay.mute_w + 6.0;
        lay.vol_y = row_top + (row_h - lay.vol_h) * 0.5;
    }

    hud_layout_extra_controls(lay, row_top, row_h);
    hud_layout_timecode_hit(lay);
}

fn hud_layout_controls(lay: HudLayout&) {
    let row_gap = hud_min_f32(10.0, lay.bar_h * 0.14);
    let bot_gap = hud_min_f32(8.0, lay.bar_h * 0.12);
    let row_top = lay.track_y + lay.track_h + row_gap;
    let row_h = hud_max_f32(lay.bar_y + lay.bar_h - bot_gap - row_top, 0.0);
    guard row_h > 0.0 && lay.track_w > 0.0 else { return; }

    if lay.bar_w >= 640.0 && row_h >= 18.0 {
        hud_layout_controls_wide(lay, row_top, row_h);
        return;
    }
    hud_layout_controls_compact(lay, row_top, row_h);
}

// Computes letterboxed video bounds, flush top header, and studio bottom transport deck for `(win_w, win_h)`.
fn hud_compute_layout(win_w: f32, win_h: f32, vid_w: i64, vid_h: i64) -> HudLayout {
    var lay = HudLayout { .. };
    let w: f32 = if win_w > 0.0 { win_w } else { 0.0 };
    let h: f32 = if win_h > 0.0 { win_h } else { 0.0 };
    guard w > 0.0 && h > 0.0 else { return lay; }

    hud_fit_video_rect(lay, w, h, vid_w, vid_h);
    hud_layout_top_bar(lay, w, h);

    lay.bar_w = w;
    lay.bar_h = hud_min_f32(HUD_BAR_HEIGHT, h * 0.45);
    lay.bar_x = 0.0;
    lay.bar_y = hud_max_f32(h - lay.bar_h, 0.0);

    let pad_x = hud_min_f32(16.0, lay.bar_w * 0.08);
    let pad_top = hud_min_f32(11.0, lay.bar_h * 0.16);
    lay.track_x = lay.bar_x + pad_x;
    lay.track_w = hud_max_f32(lay.bar_w - pad_x * 2.0, 0.0);
    lay.track_y = lay.bar_y + pad_top;
    let max_track_h = hud_max_f32(lay.bar_h * 0.15, 1.0);
    lay.track_h = hud_min_f32(3.0, max_track_h);

    hud_layout_controls(lay);
    return lay;
}

// Returns true while paused, dragging the seek bar, in video error state, or within 2.5s of user activity.
fn hud_is_visible(st: const HudState&) -> bool {
    if st.paused || st.dragging_seek || st.video_error { return true; }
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

// Maps horizontal pointer coordinate `px` onto the volume slider ratio clamped to `[0.0, 1.0]`.
fn hud_vol_ratio(lay: const HudLayout&, px: f32) -> f32 {
    guard lay.vol_w > 0.0 else { return 0.0; }
    return hud_clamp_f32((px - lay.vol_x) / lay.vol_w, 0.0, 1.0);
}

fn hud_hit_top_bar(lay: const HudLayout&, px: f32, py: f32) -> HudHitAction {
    guard lay.top_w > 0.0 && lay.top_h > 0.0 else { return HudHitAction.None; }
    if hud_point_in_rect(px, py, lay.close_x, lay.close_y, lay.close_w, lay.close_h) {
        return HudHitAction.WinClose;
    }
    if hud_point_in_rect(px, py, lay.max_x, lay.max_y, lay.max_w, lay.max_h) {
        return HudHitAction.WinMaximize;
    }
    if hud_point_in_rect(px, py, lay.min_x, lay.min_y, lay.min_w, lay.min_h) {
        return HudHitAction.WinMinimize;
    }
    if lay.open_w > 0.0 && hud_point_in_rect(px, py, lay.open_x, lay.open_y, lay.open_w, lay.open_h) {
        return HudHitAction.OpenFile;
    }
    if hud_point_in_rect(px, py, lay.top_x, 0.0, lay.top_w, lay.top_y + lay.top_h) {
        return HudHitAction.DragWindow;
    }
    return HudHitAction.None;
}

fn hud_seek_hit_bounds(lay: const HudLayout&) -> f32, f32, f32, f32 {
    let x0 = hud_max_f32(lay.bar_x, lay.track_x - HUD_SEEK_HIT_PAD);
    let x1 = hud_min_f32(lay.bar_x + lay.bar_w, lay.track_x + lay.track_w + HUD_SEEK_HIT_PAD);
    let y0 = hud_max_f32(lay.bar_y, lay.track_y - HUD_SEEK_HIT_PAD);
    let max_y1 = if lay.play_y > lay.track_y + lay.track_h {
        lay.play_y - 0.5
    } else {
        lay.bar_y + lay.bar_h
    };
    let y1 = hud_min_f32(lay.track_y + lay.track_h + HUD_SEEK_HIT_PAD, max_y1);
    return x0, y0, x1, y1;
}

fn hud_hit_extra_btns(lay: const HudLayout&, px: f32, py: f32) -> HudHitAction {
    if hud_point_in_rect(px, py, lay.step_b_x, lay.step_b_y, lay.step_b_w, lay.step_b_h) {
        return HudHitAction.StepBackward;
    }
    if hud_point_in_rect(px, py, lay.step_f_x, lay.step_f_y, lay.step_f_w, lay.step_f_h) {
        return HudHitAction.StepForward;
    }
    if hud_point_in_rect(px, py, lay.prev_x, lay.prev_y, lay.prev_w, lay.prev_h) {
        return HudHitAction.PrevTrack;
    }
    if hud_point_in_rect(px, py, lay.next_x, lay.next_y, lay.next_w, lay.next_h) {
        return HudHitAction.NextTrack;
    }
    if hud_point_in_rect(px, py, lay.speed_x, lay.speed_y, lay.speed_w, lay.speed_h) {
        return HudHitAction.CycleSpeed;
    }
    if hud_point_in_rect(px, py, lay.loop_x, lay.loop_y, lay.loop_w, lay.loop_h) {
        return HudHitAction.ToggleLoop;
    }
    if hud_point_in_rect(px, py, lay.sub_x, lay.sub_y, lay.sub_w, lay.sub_h) {
        return HudHitAction.ToggleSubs;
    }
    if hud_point_in_rect(px, py, lay.anlz_x, lay.anlz_y, lay.anlz_w, lay.anlz_h) {
        return HudHitAction.ToggleAnalyzer;
    }
    return HudHitAction.None;
}

fn hud_hit_bottom_bar(lay: const HudLayout&, px: f32, py: f32) -> HudHitAction, f32 {
    if lay.track_w > 0.0 && lay.track_h > 0.0 {
        let hx0, hy0, hx1, hy1 = hud_seek_hit_bounds(lay);
        if px >= hx0 && px <= hx1 && py >= hy0 && py <= hy1 {
            return HudHitAction.SeekRatio, hud_seek_ratio(lay, px);
        }
    }
    if hud_point_in_rect(px, py, lay.play_x, lay.play_y, lay.play_w, lay.play_h) {
        return HudHitAction.TogglePlay, 0.0;
    }
    if hud_point_in_rect(px, py, lay.mute_x, lay.mute_y, lay.mute_w, lay.mute_h) {
        return HudHitAction.ToggleMute, 0.0;
    }
    if lay.vol_w > 0.0 && hud_point_in_rect(px, py, lay.vol_x - 4.0, lay.vol_y, lay.vol_w + 8.0, lay.vol_h) {
        return HudHitAction.VolumeRatio, hud_vol_ratio(lay, px);
    }
    let extra = hud_hit_extra_btns(lay, px, py);
    if extra != HudHitAction.None {
        return extra, 0.0;
    }
    if lay.tc_w > 0.0 && hud_point_in_rect(px, py, lay.tc_x, lay.tc_y, lay.tc_w, lay.tc_h) {
        return HudHitAction.ToggleTimeMode, 0.0;
    }
    if hud_point_in_rect(px, py, lay.fs_x, lay.fs_y, lay.fs_w, lay.fs_h) {
        return HudHitAction.ToggleFullscreen, 0.0;
    }
    return HudHitAction.None, 0.0;
}

// Hit-tests pointer `(px, py)` against visible top chrome and bottom dock or returns `CanvasBlank`.
fn hud_hit_test(lay: const HudLayout&, visible: bool, px: f32, py: f32) -> HudHitAction, f32 {
    guard visible else { return HudHitAction.CanvasBlank, 0.0; }
    let top_act = hud_hit_top_bar(lay, px, py);
    if top_act != HudHitAction.None {
        return top_act, 0.0;
    }
    let bot_act, ratio = hud_hit_bottom_bar(lay, px, py);
    if bot_act != HudHitAction.None {
        return bot_act, ratio;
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

// Formats `cur_us / dur_us` into `out` as `MM:SS / MM:SS` (clamped) or `-MM:SS / MM:SS` when `remaining`.
fn hud_format_timecode_ex(cur_us: i64, dur_us: i64, remaining: bool, out: u8[>..]&) {
    out.clear();
    let clamped_us = if dur_us > 0 && cur_us > dur_us {
        dur_us
    } else if cur_us > 0 {
        cur_us
    } else {
        0
    };
    let cur_s = clamped_us / 1_000_000;
    let dur_s = if dur_us > 0 { dur_us / 1_000_000 } else { 0 };
    let use_hours = cur_s >= 3600 || dur_s >= 3600;
    if remaining && dur_us > 0 {
        let rem_s = if dur_s > cur_s { dur_s - cur_s } else { 0 };
        out.push('-');
        hud_append_clock_sec(rem_s, use_hours, out);
    } else {
        hud_append_clock_sec(cur_s, use_hours, out);
    }
    out.append(" / ");
    hud_append_clock_sec(dur_s, use_hours, out);
}

// Formats `cur_us / dur_us` into `out` as `MM:SS / MM:SS` or `HH:MM:SS / HH:MM:SS`, clamped to `dur_us`.
fn hud_format_timecode(cur_us: i64, dur_us: i64, out: u8[>..]&) {
    hud_format_timecode_ex(cur_us, dur_us, false, out);
}

fn hud_codec_name(codec: kometa_tv::VideoCodec) -> const u8[:] {
    match codec {
        H264 => { return "H.264"; },
        Vp8 => { return "VP8"; },
        Vp9 => { return "VP9"; },
        Av1 => { return "AV1"; },
        Gif => { return "GIF"; },
        Apng => { return "APNG"; },
        Webp => { return "WebP"; },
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

fn hud_video_err_name(err: kometa_video::VideoError) -> const u8[:] {
    match err {
        Ok => { return "Ok"; },
        InvalidDimensions => { return "InvalidDims"; },
        BufferTooSmall => { return "BufferSmall"; },
        UnsupportedFormat => { return "Unsupported"; },
        InvalidHeader => { return "InvalidHdr"; },
        CorruptedBitstream => { return "Corrupt"; },
        NeedMoreInput => { return "Truncated"; },
        Eos => { return "Eos"; },
    }
}

fn hud_format_video_error(err: kometa_video::VideoError, out: u8[>..]&) {
    out.clear();
    out.append("VIDEO ERR");
    if err != kometa_video::VideoError.Ok {
        out.append(": ");
        out.append(hud_video_err_name(err));
    }
}

// Formats stream codec, dimensions, and audio summary into `out`.
fn hud_format_status(
    info:        const kometa_av::AvMediaInfo&,
    has_audio:   bool,
    muted:       bool,
    vol:         f32,
    out:         u8[>..]&,
    video_error: bool                     = false,
    video_err:   kometa_video::VideoError = kometa_video::VideoError.Ok,
) {
    out.clear();
    if video_error {
        hud_format_video_error(video_err, out);
        return;
    }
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

// Measures `text` via Raven native font shaping when active, falling back to deterministic headless metrics.
fn hud_measure_text(font_id: u32, size_px: f32, text: const u8[:], is_mono: bool) -> raven::TextMetrics {
    if font_id != 0 && raven::gfx_is_initialized() {
        let tm = raven::measure_text(font_id, size_px, text);
        if tm.ok && tm.width_px >= 0.0 {
            return tm;
        }
    }
    return raven::estimate_text_metrics_fallback(text, size_px, is_mono);
}

fn hud_snap_utf8_start(text: const u8[:], idx: i64) -> i64 {
    var k = if idx < 0 { 0 } else if idx > text.len { text.len } else { idx };
    for _ in text.len {
        guard k > 0 && k < text.len && (text[k] & 0xC0) == 0x80 else { break; }
        k -= 1;
    }
    return k;
}

fn hud_snap_utf8_fwd(text: const u8[:], idx: i64) -> i64 {
    var k = if idx < 0 { 0 } else { idx };
    for _ in text.len {
        guard k < text.len && (text[k] & 0xC0) == 0x80 else { break; }
        k += 1;
    }
    return k;
}

fn hud_utf8_prefix_fits(font_id: u32, size_px: f32, text: const u8[:], k: i64, max_w: f32) -> bool {
    guard k >= 0 && k <= text.len else { return false; }
    var cand: u8[>..] = [];
    cand.append(text[0..k]);
    cand.append("...");
    return hud_measure_text(font_id, size_px, cand[..], false).width_px <= max_w;
}

fn hud_truncate_step(
    font_id: u32,
    size_px: f32,
    text:    const u8[:],
    max_w:   f32,
    lo:      i64&,
    hi:      i64&,
) -> bool {
    if lo >= hi { return false; }
    let mid = (lo + hi + 1) / 2;
    var k = hud_snap_utf8_start(text, mid);
    if k <= lo { k = hud_snap_utf8_fwd(text, mid); }
    if k <= lo || k > hi { return false; }
    if hud_utf8_prefix_fits(font_id, size_px, text, k, max_w) { lo = k; } else { hi = k - 1; }
    return true;
}

fn hud_truncate_utf8(font_id: u32, size_px: f32, text: const u8[:], max_w: f32, out: u8[>..]&) {
    out.clear();
    if !(max_w > 0.0) || text.len <= 0 { return; }
    if hud_measure_text(font_id, size_px, text, false).width_px <= max_w {
        out.append(text);
        return;
    }
    if hud_measure_text(font_id, size_px, "...", false).width_px > max_w { return; }
    var lo: i64 = 0;
    var hi: i64 = text.len;
    for _ in 20 {
        if !hud_truncate_step(font_id, size_px, text, max_w, lo, hi) { break; }
    }
    if lo > 0 && lo <= text.len { out.append(text[0..lo]); }
    out.append("...");
}

fn hud_format_vol_pct(st: const HudState&, out: u8[>..]&) {
    out.clear();
    if st.muted {
        out.append("Mute");
        return;
    }
    let vol_d: f64 = hud_clamp_f32(st.volume, 0.0, 1.0);
    let pct = (vol_d * 100.0 + 0.5) as! i64;
    out.append(str(pct, "%"));
}

// Formats playback speed in milliscale (e.g. `1000 -> "1.0x"`, `1250 -> "1.25x"`) into `out`.
fn hud_format_speed(speed_milli: i32, out: u8[>..]&) {
    out.clear();
    let m: i64 = if speed_milli > 0 { speed_milli } else { 0 };
    let whole = m / 1000;
    let frac = m % 1000;
    if frac == 0 {
        out.append(str(whole, ".0x"));
        return;
    }
    if frac % 100 == 0 {
        out.append(str(whole, ".", frac / 100, "x"));
        return;
    }
    if frac % 10 == 0 {
        let d2 = frac / 10;
        if d2 < 10 {
            out.append(str(whole, ".0", d2, "x"));
        } else {
            out.append(str(whole, ".", d2, "x"));
        }
        return;
    }
    out.append(str(whole, "."));
    if frac < 100 { out.push('0'); }
    if frac < 10 { out.push('0'); }
    out.append(str(frac, "x"));
}

// Sets a timed on-screen display toast message clipped cleanly at UTF-8 boundaries.
fn hud_set_osd(st: HudState&, text: const u8[:], now_us: i64, dur_us: i64 = 1_300_000) {
    var copy_len: i64 = if text.len < 96 { text.len } else { hud_snap_utf8_start(text, 96) };
    if copy_len < 0 { copy_len = 0; }
    for i in 96 {
        if i < copy_len && i < text.len {
            st.osd_text[i] = text[i];
        } else {
            st.osd_text[i] = 0;
        }
    }
    st.osd_len = copy_len as! i32;
    let dur = if dur_us > 0 { dur_us } else { 0 };
    st.osd_expire_us = if now_us <= HUD_MAX_I64 - dur { now_us + dur } else { HUD_MAX_I64 };
}

fn hud_draw_scrims(dl: raven::DisplayList&, win_w: f32, win_h: f32) {
    let top_band = hud_min_f32(18.0, win_h * 0.05);
    let top_cols: u32[4] = [0x05070B88, 0x05070B58, 0x05070B2A, 0x05070B0C];
    for i in 4 {
        let _ = raven::dl_push_rect(dl, 0.0, i * top_band, win_w, top_band, 0.0, top_cols[i]);
    }
    let bot_band = hud_min_f32(28.0, win_h * 0.075);
    let bot_top = win_h - bot_band * 4.0;
    let bot_cols: u32[4] = [0x05070B0C, 0x05070B2A, 0x05070B58, 0x05070B88];
    for i in 4 {
        let _ = raven::dl_push_rect(dl, 0.0, bot_top + i * bot_band, win_w, bot_band, 0.0, bot_cols[i]);
    }
}

fn hud_draw_bar_chrome(dl: raven::DisplayList&, lay: const HudLayout&) {
    let _ = raven::dl_push_rect(dl, lay.bar_x, lay.bar_y, lay.bar_w, lay.bar_h, 0.0, HUD_COL_BAR_TINT);
    let _ = raven::dl_push_rect(dl, lay.bar_x, lay.bar_y, lay.bar_w, 1.0, 0.0, HUD_COL_BAR_BORDER);
}

fn hud_us_ratio(us: i64, dur_us: i64) -> f32 {
    guard dur_us > 0 else { return 0.0; }
    let c = if us > 0 { us } else { 0 };
    let clamped = if c < dur_us { c } else { dur_us };
    let cf: f64 = clamped;
    let df: f64 = dur_us;
    return hud_clamp_f32((cf / df) as f32, 0.0, 1.0);
}

fn hud_seek_pos_ratio(st: const HudState&) -> f32 {
    return hud_us_ratio(st.pos_us, st.duration_us);
}

fn hud_draw_seek_tooltip(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_mono: u32,
    cur_ratio: f32,
) {
    guard st.duration_us > 0 && lay.track_w > 40.0 && lay.bar_w > 48.0 else { return; }
    let tip_ratio = if st.pointer_in { hud_seek_ratio(lay, st.hover_x) } else { cur_ratio };
    let raw_cx = if st.pointer_in {
        hud_clamp_f32(st.hover_x, lay.track_x, lay.track_x + lay.track_w)
    } else {
        lay.track_x + lay.track_w * tip_ratio
    };
    let d_f64: f64 = st.duration_us;
    let r_f64: f64 = tip_ratio;
    let preview_s = ((r_f64 * d_f64) / 1_000_000.0 + 0.5) as! i64;
    let use_hours = st.duration_us >= 3_600_000_000;
    var tip: u8[>..] = [];
    hud_append_clock_sec(preview_s, use_hours, tip);

    let font_sz: f32 = 11.5;
    let tm = hud_measure_text(font_mono, font_sz, tip[..], true);
    let tip_w = hud_min_f32(tm.width_px + 18.0, lay.bar_w - 16.0);
    let tip_h: f32 = 24.0;
    let max_x = hud_max_f32(lay.bar_x + lay.bar_w - tip_w - 8.0, lay.bar_x + 8.0);
    let tip_x = hud_clamp_f32(raw_cx - tip_w * 0.5, lay.bar_x + 8.0, max_x);
    let tip_y = hud_max_f32(lay.bar_y - tip_h - 8.0, 2.0);
    let _ = raven::dl_push_shadow(dl, tip_x, tip_y + 2.0, tip_w, tip_h, 4.0, 10.0, 0x00000088);
    let _ = raven::dl_push_rect(dl, tip_x, tip_y, tip_w, tip_h, 4.0, HUD_COL_WELL_BG);
    let _ = raven::dl_push_rect_outline(dl, tip_x, tip_y, tip_w, tip_h, 4.0, 1.0, HUD_COL_BAR_BORDER);
    let tx = tip_x + hud_max_f32((tip_w - tm.width_px) * 0.5, 4.0);
    let ty = tip_y + hud_max_f32((tip_h - tm.height_px) * 0.5, 2.0);
    let _ = raven::dl_push_text(dl, font_mono, font_sz, tx, ty, tip[..], HUD_COL_TEXT);
}

fn hud_draw_ab_markers(
    dl:     raven::DisplayList&,
    lay:    const HudLayout&,
    st:     const HudState&,
    dur_us: i64,
    draw_y: f32,
    draw_h: f32,
) {
    guard st.ab_a_us >= 0 && dur_us > 0 else { return; }
    let ra = hud_us_ratio(st.ab_a_us, dur_us);
    let ax = lay.track_x + lay.track_w * ra;
    let tick_y = draw_y - 3.0;
    let tick_h = draw_h + 6.0;
    if st.ab_b_us >= st.ab_a_us {
        let rb = hud_us_ratio(st.ab_b_us, dur_us);
        let bx = lay.track_x + lay.track_w * rb;
        let seg_w = hud_max_f32(bx - ax, 2.0);
        let _ = raven::dl_push_rect(dl, ax, draw_y, seg_w, draw_h, draw_h * 0.5, HUD_COL_AB_SEG);
        let _ = raven::dl_push_rect(dl, bx - 1.0, tick_y, 2.0, tick_h, 1.0, HUD_COL_AB_MARK);
    }
    let _ = raven::dl_push_rect(dl, ax - 1.0, tick_y, 2.0, tick_h, 1.0, HUD_COL_AB_MARK);
}

fn hud_draw_seek_bar(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_mono: u32,
    dur_us:    i64 = 0,
) {
    guard lay.track_w > 0.0 && lay.track_h > 0.0 else { return; }
    let eff_dur = if dur_us > 0 { dur_us } else { st.duration_us };
    let ratio = hud_seek_pos_ratio(st);
    let seek_active = st.dragging_seek || (st.pointer_in && st.hover_action == HudHitAction.SeekRatio);
    let draw_h = if seek_active { hud_max_f32(lay.track_h, 5.0) } else { lay.track_h };
    let cy = lay.track_y + lay.track_h * 0.5;
    let draw_y = cy - draw_h * 0.5;

    let _ = raven::dl_push_rect(dl, lay.track_x, draw_y, lay.track_w, draw_h, 1.5, HUD_COL_TRACK_BG);
    for q in 1..4 {
        let qf: f32 = q;
        let qx = lay.track_x + lay.track_w * (qf * 0.25);
        let _ = raven::dl_push_rect(dl, qx - 0.5, draw_y - 1.5, 1.0, draw_h + 3.0, 0.0, 0xFFFFFF1A);
    }
    let fill_w = lay.track_w * ratio;
    if fill_w > 0.5 {
        let _ = raven::dl_push_rect(dl, lay.track_x, draw_y, fill_w, draw_h, 1.5, HUD_COL_TRACK_FILL);
    }
    hud_draw_ab_markers(dl, lay, st, eff_dur, draw_y, draw_h);
    let knob_x = lay.track_x + fill_w;
    if seek_active {
        let _ = raven::dl_push_circle(dl, knob_x, cy, 6.5, HUD_COL_KNOB_HALO);
        let _ = raven::dl_push_circle(dl, knob_x, cy, 4.2, HUD_COL_KNOB);
        hud_draw_seek_tooltip(dl, lay, st, font_mono, ratio);
    } else {
        let _ = raven::dl_push_rect(dl, knob_x - 1.0, cy - 5.0, 2.0, 10.0, 1.0, HUD_COL_KNOB);
    }
}

fn hud_draw_caption_btn(
    dl:       raven::DisplayList&,
    icons:    const HudIcons&,
    kind:     HudIconKind,
    x:        f32,
    y:        f32,
    w:        f32,
    h:        f32,
    hovered:  bool,
    is_close: bool,
) {
    guard w > 4.0 && h > 4.0 else { return; }
    if hovered {
        let bg = if is_close { HUD_COL_CLOSE_HOVER } else { HUD_COL_BTN_HOVER };
        let _ = raven::dl_push_rect(dl, x, y, w, h, 0.0, bg);
    }
    let isz = hud_min_f32(15.0, hud_min_f32(w, h) * 0.55);
    let tint: u32 = if hovered { HUD_COL_TEXT } else { 0xB8B8C4FF };
    hud_draw_icon(dl, icons, kind, x + (w - isz) * 0.5, y + (h - isz) * 0.5, isz, tint);
}

fn hud_draw_top_spec_inline(
    dl:       raven::DisplayList&,
    lay:      const HudLayout&,
    st:       const HudState&,
    badge:    const u8[:],
    badge_tm: const raven::TextMetrics&,
    font_ui:  u32,
    badge_x:  f32,
    badge_w:  f32,
) {
    if st.video_error {
        let bh: f32 = 20.0;
        let by = lay.top_y + (lay.top_h - bh) * 0.5;
        let _ = raven::dl_push_rect(dl, badge_x, by, badge_w, bh, 4.0, 0xDC4C4C24);
        let _ = raven::dl_push_rect_outline(dl, badge_x, by, badge_w, bh, 4.0, 1.0, 0xDC4C4C66);
        let ty = by + hud_max_f32((bh - badge_tm.height_px) * 0.5, 2.0);
        let _ = raven::dl_push_text(dl, font_ui, 11.0, badge_x + 8.0, ty, badge, HUD_COL_MUTE_ACCENT);
        return;
    }
    let ty = lay.top_y + hud_max_f32((lay.top_h - badge_tm.height_px) * 0.5, 2.0);
    let _ = raven::dl_push_text(dl, font_ui, 11.5, badge_x, ty, badge, HUD_COL_TEXT_MUTED);
}

fn hud_draw_top_captions(dl: raven::DisplayList&, icons: const HudIcons&, lay: const HudLayout&, st: const HudState&) {
    if lay.open_w > 0.0 && lay.open_h > 0.0 {
        let hov = st.pointer_in && st.hover_action == HudHitAction.OpenFile;
        if hov {
            let _ = raven::dl_push_rect(dl, lay.open_x, lay.open_y, lay.open_w, lay.open_h, 4.0, HUD_COL_BTN_HOVER);
        }
        let oisz = hud_min_f32(15.0, lay.open_h * 0.65);
        let otint: u32 = if hov { HUD_COL_TEXT } else { HUD_COL_TEXT_MUTED };
        hud_draw_icon(dl, icons, HudIconKind.Open, lay.open_x + (lay.open_w - oisz) * 0.5, lay.open_y + (lay.open_h - oisz) * 0.5, oisz, otint);
        let sep_x = lay.min_x - 7.0;
        let _ = raven::dl_push_rect(dl, sep_x, lay.top_y + 10.0, 1.0, hud_max_f32(lay.top_h - 20.0, 4.0), 0.0, HUD_COL_TOP_BORDER);
    }
    if !(lay.min_w > 0.0) { return; }
    let max_kind = if st.maximized { HudIconKind.WinRestore } else { HudIconKind.WinMax };
    hud_draw_caption_btn(dl, icons, HudIconKind.WinMin, lay.min_x, lay.min_y, lay.min_w, lay.min_h, st.pointer_in && st.hover_action == HudHitAction.WinMinimize, false);
    hud_draw_caption_btn(dl, icons, max_kind, lay.max_x, lay.max_y, lay.max_w, lay.max_h, st.pointer_in && st.hover_action == HudHitAction.WinMaximize, false);
    hud_draw_caption_btn(dl, icons, HudIconKind.WinClose, lay.close_x, lay.close_y, lay.close_w, lay.close_h, st.pointer_in && st.hover_action == HudHitAction.WinClose, true);
}

fn hud_zoom_label(zoom_mode: i32) -> const u8[:] {
    if zoom_mode == 1 { return "Fill"; }
    if zoom_mode == 2 { return "1:1"; }
    if zoom_mode != 0 { return "Zoom"; }
    return "";
}

fn hud_format_transform_badge(rotation_deg: i32, zoom_mode: i32, out: u8[>..]&) {
    out.clear();
    let rot = ((rotation_deg % 360) + 360) % 360;
    if rot != 0 {
        out.append(str(rot, "deg"));
    }
    let z_lbl = hud_zoom_label(zoom_mode);
    if z_lbl.len > 0 {
        if out.len > 0 { out.append(" | "); }
        out.append(z_lbl);
    }
}

fn hud_draw_top_right_pill(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    font_ui:   u32,
    text:      const u8[:],
    accent:    bool,
    title_x:   f32,
    right_lim: f32,
) -> f32 {
    guard text.len > 0 else { return right_lim; }
    let tm = hud_measure_text(font_ui, 11.0, text, false);
    let pw = tm.width_px + 16.0;
    guard right_lim - title_x >= 110.0 + pw else { return right_lim; }
    let px = right_lim - pw;
    let bh: f32 = 22.0;
    let by = lay.top_y + (lay.top_h - bh) * 0.5;
    let bg:  u32 = if accent { 0xE5A00D22 } else { 0xFFFFFF0E };
    let bdr: u32 = if accent { 0xE5A00D66 } else { HUD_COL_TOP_BORDER };
    let fg:  u32 = if accent { HUD_COL_TRACK_FILL } else { HUD_COL_TEXT };
    let _ = raven::dl_push_rect(dl, px, by, pw, bh, 4.0, bg);
    let _ = raven::dl_push_rect_outline(dl, px, by, pw, bh, 4.0, 1.0, bdr);
    let ty = by + hud_max_f32((bh - tm.height_px) * 0.5, 2.0);
    let _ = raven::dl_push_text(dl, font_ui, 11.0, px + 8.0, ty, text, fg);
    return px - 8.0;
}

fn hud_draw_top_playlist_pill(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_ui:   u32,
    title_x:   f32,
    right_lim: f32,
) -> f32 {
    guard st.playlist_count > 1 else { return right_lim; }
    let disp_idx = if st.playlist_idx >= 0 && st.playlist_idx < st.playlist_count {
        st.playlist_idx + 1
    } else if st.playlist_idx >= st.playlist_count {
        st.playlist_count
    } else {
        1
    };
    var pl_buf: u8[>..] = [];
    pl_buf.append(str(disp_idx, "/", st.playlist_count));
    return hud_draw_top_right_pill(dl, lay, font_ui, pl_buf[..], false, title_x, right_lim);
}

fn hud_draw_top_status_pills(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_ui:   u32,
    title_x:   f32,
    right_lim: f32,
) -> f32 {
    var lim = hud_draw_top_playlist_pill(dl, lay, st, font_ui, title_x, right_lim);
    if st.topmost {
        lim = hud_draw_top_right_pill(dl, lay, font_ui, "PIN", true, title_x, lim);
    }
    if st.rotation_deg != 0 || st.zoom_mode != 0 {
        var xf_buf: u8[>..] = [];
        hud_format_transform_badge(st.rotation_deg, st.zoom_mode, xf_buf);
        lim = hud_draw_top_right_pill(dl, lay, font_ui, xf_buf[..], true, title_x, lim);
    }
    let ch_badge = scopes_channel_badge(st.channel_mode);
    if ch_badge.len > 0 {
        lim = hud_draw_top_right_pill(dl, lay, font_ui, ch_badge, true, title_x, lim);
    }
    let ov_badge = scopes_overlay_badge(st.overlay_mode);
    if ov_badge.len > 0 {
        lim = hud_draw_top_right_pill(dl, lay, font_ui, ov_badge, true, title_x, lim);
    }
    if st.analyzer_open {
        lim = hud_draw_top_right_pill(dl, lay, font_ui, "F2 ANLZ", true, title_x, lim);
    }
    return lim;
}

fn hud_top_base_lim(lay: const HudLayout&) -> f32 {
    if lay.open_w > 0.0 { return lay.open_x - 10.0; }
    if lay.min_w > 0.0 { return lay.min_x - 10.0; }
    return lay.top_x + lay.top_w - 10.0;
}

fn hud_top_spec_text(st: const HudState&, info: const kometa_av::AvMediaInfo&, badge: u8[>..]&) {
    if !info.has_video && !info.has_audio && !st.video_error {
        badge.append("No Signal");
        return;
    }
    hud_format_status(info, st.has_audio, st.muted, st.volume, badge, st.video_error, st.video_err);
}

fn hud_draw_top_title_badge(
    dl:           raven::DisplayList&,
    lay:          const HudLayout&,
    st:           const HudState&,
    info:         const kometa_av::AvMediaInfo&,
    font_ui:      u32,
    font_ui_bold: u32,
    title:        const u8[:],
) {
    var badge: u8[>..] = [];
    hud_top_spec_text(st, info, badge);
    let spec_sz: f32 = if st.video_error { 11.0 } else { 11.5 };
    let badge_tm = hud_measure_text(font_ui, spec_sz, badge[..], false);
    let badge_w = if st.video_error { badge_tm.width_px + 16.0 } else { badge_tm.width_px };

    let title_x = lay.top_x + 40.0;
    let right_lim = hud_draw_top_status_pills(dl, lay, st, font_ui, title_x, hud_top_base_lim(lay));

    let show_badge = badge.len > 0 && right_lim - title_x >= 96.0 + badge_w + 14.0;
    let pad_badge: f32 = if show_badge { badge_w + 14.0 } else { 0.0 };
    let title_max_w = hud_max_f32(right_lim - title_x - pad_badge, 0.0);
    let raw_title = if title.len > 0 { title } else { "Kometa TV" };
    let bold_f = if font_ui_bold != 0 { font_ui_bold } else { font_ui };
    var trunc_title: u8[>..] = [];
    hud_truncate_utf8(bold_f, 13.0, raw_title, title_max_w, trunc_title);
    let title_tm = hud_measure_text(bold_f, 13.0, trunc_title[..], false);
    if trunc_title.len > 0 {
        let ty = lay.top_y + hud_max_f32((lay.top_h - title_tm.height_px) * 0.5, 2.0);
        let _ = raven::dl_push_text(dl, bold_f, 13.0, title_x, ty, trunc_title[..], HUD_COL_TEXT);
    }
    if show_badge {
        let badge_x = title_x + title_tm.width_px + 12.0;
        hud_draw_top_spec_inline(dl, lay, st, badge[..], badge_tm, font_ui, badge_x, badge_w);
    }
}

fn hud_draw_top_bar(
    dl:           raven::DisplayList&,
    icons:        const HudIcons&,
    lay:          const HudLayout&,
    st:           const HudState&,
    info:         const kometa_av::AvMediaInfo&,
    font_ui:      u32,
    font_ui_bold: u32,
    title:        const u8[:],
) {
    if !(lay.top_w > 0.0 && lay.top_h > 0.0) { return; }
    let _ = raven::dl_push_rect(dl, lay.top_x, lay.top_y, lay.top_w, lay.top_h, 0.0, HUD_COL_TOP_TINT);
    let _ = raven::dl_push_rect(dl, lay.top_x, lay.top_y + lay.top_h - 1.0, lay.top_w, 1.0, 0.0, HUD_COL_TOP_BORDER);

    let mark_sz: f32 = hud_min_f32(20.0, lay.top_h - 12.0);
    let mark_y = lay.top_y + (lay.top_h - mark_sz) * 0.5;
    hud_draw_brand_mark(dl, icons, lay.top_x + 12.0, mark_y, mark_sz);

    hud_draw_top_captions(dl, icons, lay, st);
    hud_draw_top_title_badge(dl, lay, st, info, font_ui, font_ui_bold, title);
}

fn hud_draw_paused_medallion(
    dl:    raven::DisplayList&,
    icons: const HudIcons&,
    lay:   const HudLayout&,
    ended: bool,
) {
    guard lay.video_w >= 96.0 && lay.video_h >= 96.0 else { return; }
    let med_x = lay.video_x + lay.video_w * 0.5 - 28.0;
    let med_y = lay.video_y + lay.video_h * 0.5 - 28.0;
    guard med_y >= lay.top_y + lay.top_h + 6.0 && med_y + 56.0 <= lay.bar_y - 6.0 else { return; }

    let _ = raven::dl_push_shadow(dl, med_x, med_y + 4.0, 56.0, 56.0, 10.0, 16.0, 0x00000080);
    let _ = raven::dl_push_rect(dl, med_x, med_y, 56.0, 56.0, 10.0, 0x131316CC);
    let _ = raven::dl_push_rect_outline(dl, med_x, med_y, 56.0, 56.0, 10.0, 1.0, 0xFFFFFF22);
    let kind = if ended { HudIconKind.Replay } else { HudIconKind.Play };
    hud_draw_icon(dl, icons, kind, med_x + 15.0, med_y + 15.0, 26.0, HUD_COL_TEXT);
}

fn hud_right_controls_left(lay: const HudLayout&) -> f32 {
    if lay.prev_w > 0.0 && lay.prev_x > lay.vol_x + lay.vol_w { return lay.prev_x; }
    if lay.step_b_w > 0.0 && lay.step_b_x > lay.vol_x + lay.vol_w { return lay.step_b_x; }
    if lay.play_x > lay.vol_x + lay.vol_w + 8.0 { return lay.play_x; }
    if lay.sub_w > 0.0 { return lay.sub_x; }
    if lay.speed_w > 0.0 { return lay.speed_x; }
    if lay.loop_w > 0.0 { return lay.loop_x; }
    if lay.anlz_w > 0.0 { return lay.anlz_x; }
    return lay.fs_x;
}

fn hud_vol_pct_color(st: const HudState&) -> u32 {
    if !st.has_audio { return 0x6A6258FF; }
    if st.muted { return HUD_COL_MUTE_ACCENT; }
    return HUD_COL_TEXT_MUTED;
}

fn hud_draw_vol_pct_label(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_mono: u32,
    cy:        f32,
) -> f32 {
    var pct_buf: u8[>..] = [];
    if st.has_audio {
        hud_format_vol_pct(st, pct_buf);
    } else {
        pct_buf.append("--");
    }
    let pct_tm = hud_measure_text(font_mono, 11.5, pct_buf[..], true);
    let pct_x = lay.vol_x + lay.vol_w + 8.0;
    let pct_y = cy - pct_tm.height_px * 0.5;
    let right_lim = hud_right_controls_left(lay);
    if pct_x + pct_tm.width_px <= right_lim - 8.0 {
        let _ = raven::dl_push_text(dl, font_mono, 11.5, pct_x, pct_y, pct_buf[..], hud_vol_pct_color(st));
    }
    return pct_x + hud_max_f32(pct_tm.width_px + 14.0, 44.0);
}

fn hud_draw_vol_track(
    dl:     raven::DisplayList&,
    lay:    const HudLayout&,
    st:     const HudState&,
    active: bool,
    cy:     f32,
) {
    let th: f32 = if active { 5.0 } else { 4.0 };
    let ty = cy - th * 0.5;
    let tr = th * 0.5;
    let eff_vol = if !st.has_audio || st.muted { 0.0 } else { hud_clamp_f32(st.volume, 0.0, 1.0) };
    let track_bg: u32 = if st.has_audio { HUD_COL_TRACK_BG } else { 0xFFFFFF12 };
    let _ = raven::dl_push_rect(dl, lay.vol_x, ty, lay.vol_w, th, tr, track_bg);
    guard st.has_audio else { return; }

    let fill_w = lay.vol_w * eff_vol;
    if fill_w > 0.5 {
        let _ = raven::dl_push_rect(dl, lay.vol_x, ty, fill_w, th, tr, HUD_COL_TRACK_FILL);
    }
    let knob_r: f32 = if active { 5.0 } else { 4.0 };
    let _ = raven::dl_push_circle(dl, lay.vol_x + fill_w, cy, knob_r, HUD_COL_KNOB);
}

fn hud_draw_vol_slider(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_mono: u32,
) -> f32 {
    guard lay.vol_w > 0.0 && lay.vol_h > 0.0 else { return lay.mute_x + lay.mute_w + 12.0; }
    let hovered = st.pointer_in && st.hover_action == HudHitAction.VolumeRatio;
    let active = st.has_audio && (st.dragging_vol || hovered);
    let cy = lay.vol_y + lay.vol_h * 0.5;
    hud_draw_vol_track(dl, lay, st, active, cy);
    return hud_draw_vol_pct_label(dl, lay, st, font_mono, cy);
}

fn hud_draw_icon_btn(
    dl:      raven::DisplayList&,
    icons:   const HudIcons&,
    kind:    HudIconKind,
    x:       f32,
    y:       f32,
    w:       f32,
    h:       f32,
    hovered: bool,
    active:  bool,
    tint:    u32,
) {
    guard w > 4.0 && h > 4.0 else { return; }
    if hovered {
        let _ = raven::dl_push_rect(dl, x, y, w, h, 4.0, HUD_COL_BTN_HOVER);
    } else if active {
        let _ = raven::dl_push_rect(dl, x, y, w, h, 4.0, 0xE5A00D24);
    }
    let isz = hud_min_f32(17.0, hud_min_f32(w, h) * 0.60);
    hud_draw_icon(dl, icons, kind, x + (w - isz) * 0.5, y + (h - isz) * 0.5, isz, tint);
}

fn hud_draw_speed_btn(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_mono: u32,
) {
    guard lay.speed_w > 8.0 && lay.speed_h > 8.0 else { return; }
    let hov = st.pointer_in && st.hover_action == HudHitAction.CycleSpeed;
    let non_default = st.speed_milli != 1000;
    let bg: u32 = if hov {
        HUD_COL_BTN_HOVER
    } else if non_default {
        0xE5A00D24
    } else {
        0xFFFFFF0B
    };
    let bdr: u32 = if non_default { 0xE5A00D66 } else { HUD_COL_BAR_BORDER };
    let _ = raven::dl_push_rect(dl, lay.speed_x, lay.speed_y, lay.speed_w, lay.speed_h, 4.0, bg);
    let _ = raven::dl_push_rect_outline(dl, lay.speed_x, lay.speed_y, lay.speed_w, lay.speed_h, 4.0, 1.0, bdr);

    var sp_buf: u8[>..] = [];
    hud_format_speed(st.speed_milli, sp_buf);
    let tm = hud_measure_text(font_mono, 11.0, sp_buf[..], true);
    let tx = lay.speed_x + hud_max_f32((lay.speed_w - tm.width_px) * 0.5, 3.0);
    let ty = lay.speed_y + hud_max_f32((lay.speed_h - tm.height_px) * 0.5, 2.0);
    let fg: u32 = if non_default {
        HUD_COL_TRACK_FILL
    } else if hov {
        HUD_COL_TEXT
    } else {
        HUD_COL_TEXT_MUTED
    };
    let _ = raven::dl_push_text(dl, font_mono, 11.0, tx, ty, sp_buf[..], fg);
}

fn hud_draw_anlz_btn(
    dl:        raven::DisplayList&,
    icons:     const HudIcons&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_mono: u32,
) {
    guard lay.anlz_w > 12.0 && lay.anlz_h > 8.0 else { return; }
    let hov = st.pointer_in && st.hover_action == HudHitAction.ToggleAnalyzer;
    let act = st.analyzer_open;
    let bg: u32 = if hov {
        HUD_COL_BTN_HOVER
    } else if act {
        0xE5A00D22
    } else {
        0xFFFFFF0B
    };
    let bdr: u32 = if act { 0xE5A00D88 } else { HUD_COL_BAR_BORDER };
    let _ = raven::dl_push_rect(dl, lay.anlz_x, lay.anlz_y, lay.anlz_w, lay.anlz_h, 4.0, bg);
    let _ = raven::dl_push_rect_outline(dl, lay.anlz_x, lay.anlz_y, lay.anlz_w, lay.anlz_h, 4.0, 1.0, bdr);
    let label = "Scope";
    let tm = hud_measure_text(font_mono, 10.5, label, true);
    let fg:  u32 = if act { HUD_COL_TRACK_FILL } else if hov { HUD_COL_TEXT } else { HUD_COL_TEXT_MUTED };
    let isz: f32 = 13.0;
    let gap: f32 = 5.0;
    let content_w = isz + gap + tm.width_px;
    let cx = lay.anlz_x + hud_max_f32((lay.anlz_w - content_w) * 0.5, 4.0);
    hud_draw_icon(dl, icons, HudIconKind.Scope, cx, lay.anlz_y + (lay.anlz_h - isz) * 0.5, isz, fg);
    let ty = lay.anlz_y + hud_max_f32((lay.anlz_h - tm.height_px) * 0.5, 2.0);
    let _ = raven::dl_push_text(dl, font_mono, 10.5, cx + isz + gap, ty, label, fg);
}

fn hud_draw_step_nav_btns(dl: raven::DisplayList&, icons: const HudIcons&, lay: const HudLayout&, st: const HudState&) {
    let sb_hov = st.pointer_in && st.hover_action == HudHitAction.StepBackward;
    let sf_hov = st.pointer_in && st.hover_action == HudHitAction.StepForward;
    hud_draw_icon_btn(dl, icons, HudIconKind.StepBack, lay.step_b_x, lay.step_b_y, lay.step_b_w, lay.step_b_h, sb_hov, false, if sb_hov { HUD_COL_TEXT } else { 0xC8C8D2FF });
    hud_draw_icon_btn(dl, icons, HudIconKind.StepFwd, lay.step_f_x, lay.step_f_y, lay.step_f_w, lay.step_f_h, sf_hov, false, if sf_hov { HUD_COL_TEXT } else { 0xC8C8D2FF });

    let nav_col: u32 = if st.playlist_count > 1 { HUD_COL_TEXT } else { HUD_COL_TEXT_MUTED };
    let prev_hov = st.pointer_in && st.hover_action == HudHitAction.PrevTrack;
    let next_hov = st.pointer_in && st.hover_action == HudHitAction.NextTrack;
    hud_draw_icon_btn(dl, icons, HudIconKind.Prev, lay.prev_x, lay.prev_y, lay.prev_w, lay.prev_h, prev_hov, false, nav_col);
    hud_draw_icon_btn(dl, icons, HudIconKind.Next, lay.next_x, lay.next_y, lay.next_w, lay.next_h, next_hov, false, nav_col);
}

fn hud_draw_extra_btns(
    dl:        raven::DisplayList&,
    icons:     const HudIcons&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_mono: u32,
) {
    hud_draw_step_nav_btns(dl, icons, lay, st);
    hud_draw_speed_btn(dl, lay, st, font_mono);

    let loop_hov = st.pointer_in && st.hover_action == HudHitAction.ToggleLoop;
    let loop_col: u32 = if st.loop_enabled {
        HUD_COL_TRACK_FILL
    } else if loop_hov {
        HUD_COL_TEXT
    } else {
        HUD_COL_TEXT_MUTED
    };
    hud_draw_icon_btn(dl, icons, HudIconKind.Loop, lay.loop_x, lay.loop_y, lay.loop_w, lay.loop_h, loop_hov, st.loop_enabled, loop_col);
    hud_draw_anlz_btn(dl, icons, lay, st, font_mono);

    let sub_hov = st.pointer_in && st.hover_action == HudHitAction.ToggleSubs;
    let sub_active = st.sub_enabled && st.sub_loaded;
    let sub_col: u32 = if sub_active {
        HUD_COL_TRACK_FILL
    } else if st.sub_enabled {
        HUD_COL_TEXT
    } else {
        HUD_COL_TEXT_MUTED
    };
    hud_draw_icon_btn(dl, icons, HudIconKind.Subs, lay.sub_x, lay.sub_y, lay.sub_w, lay.sub_h, sub_hov, sub_active, sub_col);
}

fn hud_draw_transport_btns(dl: raven::DisplayList&, icons: const HudIcons&, lay: const HudLayout&, st: const HudState&) {
    let play_hov = st.pointer_in && st.hover_action == HudHitAction.TogglePlay;
    let play_bg = if play_hov { HUD_COL_PLAY_HOVER } else { HUD_COL_PLAY_BG };
    let _ = raven::dl_push_rect(dl, lay.play_x, lay.play_y, lay.play_w, lay.play_h, 5.0, play_bg);
    let _ = raven::dl_push_rect_outline(dl, lay.play_x, lay.play_y, lay.play_w, lay.play_h, 5.0, 1.0, HUD_COL_BAR_BORDER);
    let play_isz = hud_min_f32(18.0, hud_min_f32(lay.play_w, lay.play_h) * 0.56);
    let play_kind = if st.ended {
        HudIconKind.Replay
    } else if st.paused {
        HudIconKind.Play
    } else {
        HudIconKind.Pause
    };
    hud_draw_icon(dl, icons, play_kind, lay.play_x + (lay.play_w - play_isz) * 0.5, lay.play_y + (lay.play_h - play_isz) * 0.5, play_isz, HUD_COL_TEXT);

    if st.pointer_in && st.hover_action == HudHitAction.ToggleMute {
        let _ = raven::dl_push_rect(dl, lay.mute_x, lay.mute_y, lay.mute_w, lay.mute_h, 4.0, HUD_COL_BTN_HOVER);
    }
    let mute_isz = hud_min_f32(17.0, hud_min_f32(lay.mute_w, lay.mute_h) * 0.6);
    let vol_kind = if st.muted || !(st.volume > 0.0) { HudIconKind.VolMute } else { HudIconKind.VolOn };
    hud_draw_icon(dl, icons, vol_kind, lay.mute_x + (lay.mute_w - mute_isz) * 0.5, lay.mute_y + (lay.mute_h - mute_isz) * 0.5, mute_isz, hud_mute_color(st));

    if st.pointer_in && st.hover_action == HudHitAction.ToggleFullscreen {
        let _ = raven::dl_push_rect(dl, lay.fs_x, lay.fs_y, lay.fs_w, lay.fs_h, 4.0, HUD_COL_BTN_HOVER);
    }
    let fs_isz = hud_min_f32(17.0, hud_min_f32(lay.fs_w, lay.fs_h) * 0.58);
    let fs_kind = if st.maximized { HudIconKind.FsExit } else { HudIconKind.FsEnter };
    hud_draw_icon(dl, icons, fs_kind, lay.fs_x + (lay.fs_w - fs_isz) * 0.5, lay.fs_y + (lay.fs_h - fs_isz) * 0.5, fs_isz, HUD_COL_TEXT);
}

fn hud_draw_controls_row(
    dl:        raven::DisplayList&,
    icons:     const HudIcons&,
    lay:       const HudLayout&,
    st:        const HudState&,
    font_mono: u32,
) {
    if !(lay.play_w > 4.0 && lay.play_h > 4.0) { return; }
    hud_draw_transport_btns(dl, icons, lay, st);
    hud_draw_extra_btns(dl, icons, lay, st, font_mono);
    let _ = hud_draw_vol_slider(dl, lay, st, font_mono);
    guard lay.tc_w > 12.0 && lay.tc_h > 8.0 else { return; }

    var tc: u8[>..] = [];
    hud_format_timecode_ex(st.pos_us, st.duration_us, st.show_remaining, tc);
    let font_sz = hud_clamp_f32(lay.play_h * 0.36, 10.5, 12.5);
    let tc_tm = hud_measure_text(font_mono, font_sz, tc[..], true);
    let cy = lay.tc_y + lay.tc_h * 0.5;
    let tc_hov = st.pointer_in && st.hover_action == HudHitAction.ToggleTimeMode;
    let tc_col: u32 = if tc_hov { HUD_COL_TRACK_FILL } else { HUD_COL_TEXT };
    let _ = raven::dl_push_text(dl, font_mono, font_sz, lay.tc_x, cy - tc_tm.height_px * 0.5, tc[..], tc_col);
}

fn hud_draw_video_error_pill(
    dl:           raven::DisplayList&,
    win_w:        f32,
    win_h:        f32,
    lay:          const HudLayout&,
    st:           const HudState&,
    font_ui:      u32,
    font_ui_bold: u32,
) {
    let area_top = if lay.top_h > 0.0 { lay.top_y + lay.top_h } else { 0.0 };
    let area_bot = if lay.bar_y > area_top + 24.0 { lay.bar_y } else { win_h };
    let area_h = area_bot - area_top;
    let max_w = hud_max_f32(win_w - 32.0, 0.0);
    let max_h = hud_max_f32(area_h - 16.0, 0.0);
    guard max_w >= 80.0 && max_h >= 44.0 else { return; }

    let title = "Video stream unavailable";
    let detail = "Audio only - Seek or check stream";
    let bold_f = if font_ui_bold != 0 { font_ui_bold } else { font_ui };
    let t_sz = hud_clamp_f32(win_h * 0.028, 13.0, 16.0);
    let d_sz = hud_clamp_f32(win_h * 0.022, 11.0, 13.0);
    let t_tm = hud_measure_text(bold_f, t_sz, title, false);
    let d_tm = hud_measure_text(font_ui, d_sz, detail, false);
    let inner_w = hud_max_f32(t_tm.width_px, d_tm.width_px);
    let card_w = hud_min_f32(hud_max_f32(inner_w + 48.0, 260.0), max_w);
    let card_h = hud_min_f32(82.0, max_h);
    let card_x = (win_w - card_w) * 0.5;
    let card_y = area_top + (area_h - card_h) * 0.5;
    let radius = hud_min_f32(14.0, card_h * 0.35);

    let _ = raven::dl_push_shadow(dl, card_x, card_y + 4.0, card_w, card_h, radius, 22.0, 0x00000090);
    let _ = raven::dl_push_glass(dl, card_x, card_y, card_w, card_h, radius, 0x161B26CC);
    let _ = raven::dl_push_rect(dl, card_x, card_y, card_w, card_h, radius, HUD_COL_ERR_PILL_BG);
    let _ = raven::dl_push_rect_outline(dl, card_x, card_y, card_w, card_h, radius, 1.5, HUD_COL_MUTE_ACCENT);

    let tx = card_x + hud_max_f32((card_w - t_tm.width_px) * 0.5, 10.0);
    let ty = card_y + hud_max_f32(card_h * 0.24 - t_tm.height_px * 0.2, 8.0);
    let _ = raven::dl_push_text(dl, bold_f, t_sz, tx, ty, title, HUD_COL_TEXT);

    let dx = card_x + hud_max_f32((card_w - d_tm.width_px) * 0.5, 10.0);
    let dy = card_y + hud_max_f32(card_h * 0.62 - d_tm.height_px * 0.2, ty + t_tm.height_px + 2.0);
    let _ = raven::dl_push_text(dl, font_ui, d_sz, dx, dy, detail, HUD_COL_MUTE_ACCENT);
}

fn hud_mute_color(st: const HudState&) -> u32 {
    if st.muted { return HUD_COL_MUTE_ACCENT; }
    if !st.has_audio { return HUD_COL_TEXT_MUTED; }
    return HUD_COL_TEXT;
}

fn hud_draw_stage(
    dl:           raven::DisplayList&,
    tex_id:       u32,
    win_w:        f32,
    win_h:        f32,
    lay:          const HudLayout&,
    st:           const HudState&,
    font_ui:      u32,
    font_ui_bold: u32,
) {
    let _ = raven::dl_push_rect(dl, 0.0, 0.0, win_w, win_h, 0.0, HUD_COL_BACKDROP);
    if tex_id != 0 && lay.video_w > 0.0 && lay.video_h > 0.0 {
        let _ = raven::dl_push_image(dl, tex_id, lay.video_x, lay.video_y, lay.video_w, lay.video_h, 0xFFFFFFFF);
        if lay.video_x > 0.5 || lay.video_y > 0.5 || lay.video_w < win_w - 0.5 || lay.video_h < win_h - 0.5 {
            let _ = raven::dl_push_rect_outline(dl, lay.video_x, lay.video_y, lay.video_w, lay.video_h, 0.0, 1.0, HUD_COL_VIDEO_FRAME);
        }
        return;
    }
    if st.video_error && tex_id == 0 {
        hud_draw_video_error_pill(dl, win_w, win_h, lay, st, font_ui, font_ui_bold);
    }
}

fn hud_trim_line_cr(text: const u8[:], start: i64, end: i64) -> i64 {
    if end > start && end <= text.len && text[end - 1] == '\r' {
        return end - 1;
    }
    return end;
}

fn hud_split_sub_lines(text: const u8[:], starts: i64[4]&, ends: i64[4]&) -> i64 {
    var count:      i64 = 0;
    var line_start: i64 = 0;
    for i in text.len {
        if text[i] == '\n' {
            let e = hud_trim_line_cr(text, line_start, i);
            if e > line_start && count < 4 {
                starts[count] = line_start;
                ends[count] = e;
                count += 1;
            }
            line_start = i + 1;
        }
    }
    let tail_e = hud_trim_line_cr(text, line_start, text.len);
    if tail_e > line_start && count < 4 {
        starts[count] = line_start;
        ends[count] = tail_e;
        count += 1;
    }
    return count;
}

fn hud_sub_fit_line(
    font_ui:  u32,
    font_sz:  f32,
    sub_text: const u8[:],
    s:        i64,
    e:        i64,
    max_w:    f32,
    out_buf:  u8[>..]&,
) -> raven::TextMetrics {
    out_buf.clear();
    guard s >= 0 && e > s && e <= sub_text.len else { return raven::TextMetrics { .. }; }
    hud_truncate_utf8(font_ui, font_sz, sub_text[s..e], max_w, out_buf);
    return hud_measure_text(font_ui, font_sz, out_buf[..], false);
}

fn hud_sub_measure_max_w(
    font_ui:  u32,
    font_sz:  f32,
    sub_text: const u8[:],
    starts:   const i64[4]&,
    ends:     const i64[4]&,
    n_lines:  i64,
    max_w:    f32,
) -> f32 {
    var best:     f32     = 0.0;
    var line_buf: u8[>..] = [];
    for i in 4 {
        if i < n_lines {
            let tm = hud_sub_fit_line(font_ui, font_sz, sub_text, starts[i], ends[i], max_w, line_buf);
            if tm.width_px > best { best = tm.width_px; }
        }
    }
    return best;
}

fn hud_sub_draw_lines(
    dl:         raven::DisplayList&,
    font_ui:    u32,
    font_sz:    f32,
    sub_text:   const u8[:],
    starts:     const i64[4]&,
    ends:       const i64[4]&,
    n_lines:    i64,
    box_x:      f32,
    box_y:      f32,
    box_w:      f32,
    pad_x:      f32,
    pad_y:      f32,
    line_h:     f32,
    max_line_w: f32,
) {
    var line_buf: u8[>..] = [];
    for i in 4 {
        if i < n_lines {
            let tm = hud_sub_fit_line(font_ui, font_sz, sub_text, starts[i], ends[i], max_line_w, line_buf);
            if line_buf.len > 0 {
                let tx = box_x + hud_max_f32((box_w - tm.width_px) * 0.5, pad_x);
                let ty = box_y + pad_y + i * line_h + hud_max_f32((line_h - tm.height_px) * 0.5, 0.0);
                let _ = raven::dl_push_text(dl, font_ui, font_sz, tx, ty, line_buf[..], HUD_COL_TEXT);
            }
        }
    }
}

// Draws active subtitle lines near the bottom of the viewport (even when HUD chrome is hidden).
fn hud_draw_subtitles(
    dl:       raven::DisplayList&,
    lay:      const HudLayout&,
    st:       const HudState&,
    hud_vis:  bool,
    font_ui:  u32,
    sub_text: const u8[:],
) {
    guard st.sub_enabled && sub_text.len > 0 else { return; }
    guard st.win_w >= 120.0 && st.win_h >= 80.0 else { return; }

    var starts: i64[4] = [0; 4];
    var ends:   i64[4] = [0; 4];
    let n_lines = hud_split_sub_lines(sub_text, starts, ends);
    guard n_lines > 0 else { return; }

    let font_sz = hud_clamp_f32(st.win_h * 0.030, 14.0, 22.0);
    let max_box_w = hud_max_f32(st.win_w - 48.0, 80.0);
    let pad_x: f32 = 16.0;
    let pad_y: f32 = 8.0;
    let line_h = font_sz * 1.28;
    let max_line_w = max_box_w - pad_x * 2.0;

    let max_w = hud_sub_measure_max_w(font_ui, font_sz, sub_text, starts, ends, n_lines, max_line_w);
    guard max_w > 0.0 else { return; }

    let box_w = hud_min_f32(max_w + pad_x * 2.0, max_box_w);
    let box_h = n_lines * line_h + pad_y * 2.0;
    let box_x = (st.win_w - box_w) * 0.5;
    let bot_anchor = if hud_vis && lay.bar_h > 0.0 {
        lay.bar_y - 16.0
    } else {
        st.win_h - hud_clamp_f32(st.win_h * 0.06, 24.0, 56.0)
    };
    let min_top = if hud_vis && lay.top_h > 0.0 { lay.top_y + lay.top_h + 8.0 } else { 8.0 };
    let box_y = hud_max_f32(bot_anchor - box_h, min_top);

    let _ = raven::dl_push_rect(dl, box_x, box_y, box_w, box_h, 8.0, 0x0A0A0CCC);
    let _ = raven::dl_push_rect_outline(dl, box_x, box_y, box_w, box_h, 8.0, 1.0, 0xFFFFFF1A);
    hud_sub_draw_lines(dl, font_ui, font_sz, sub_text, starts, ends, n_lines, box_x, box_y, box_w, pad_x, pad_y, line_h, max_line_w);
}

// Draws an active OSD toast pill when `st.osd_len > 0 && st.now_us <= st.osd_expire_us`.
fn hud_draw_osd_toast(
    dl:      raven::DisplayList&,
    lay:     const HudLayout&,
    st:      const HudState&,
    hud_vis: bool,
    font_ui: u32,
) {
    guard st.osd_len > 0 && st.now_us <= st.osd_expire_us else { return; }
    let len: i64 = st.osd_len;
    guard len > 0 && len <= 96 && st.win_w >= 120.0 && st.win_h >= 80.0 else { return; }

    let font_sz: f32 = 13.0;
    let max_w = hud_max_f32(st.win_w - 40.0, 60.0);
    var msg: u8[>..] = [];
    hud_truncate_utf8(font_ui, font_sz, st.osd_text[0..len], max_w - 28.0, msg);
    guard msg.len > 0 else { return; }

    let tm = hud_measure_text(font_ui, font_sz, msg[..], false);
    let pill_w = hud_min_f32(tm.width_px + 28.0, max_w);
    let pill_h: f32 = 32.0;
    let pill_x = (st.win_w - pill_w) * 0.5;
    let pill_y = if hud_vis && lay.top_h > 0.0 { lay.top_y + lay.top_h + 12.0 } else { 18.0 };

    let _ = raven::dl_push_shadow(dl, pill_x, pill_y + 2.0, pill_w, pill_h, 5.0, 12.0, 0x00000080);
    let _ = raven::dl_push_glass(dl, pill_x, pill_y, pill_w, pill_h, 5.0, HUD_COL_GLASS);
    let _ = raven::dl_push_rect(dl, pill_x, pill_y, pill_w, pill_h, 5.0, HUD_COL_WELL_BG);
    let _ = raven::dl_push_rect_outline(dl, pill_x, pill_y, pill_w, pill_h, 5.0, 1.0, HUD_COL_BAR_BORDER);

    let tx = pill_x + hud_max_f32((pill_w - tm.width_px) * 0.5, 10.0);
    let ty = pill_y + hud_max_f32((pill_h - tm.height_px) * 0.5, 2.0);
    let _ = raven::dl_push_text(dl, font_ui, font_sz, tx, ty, msg[..], HUD_COL_TEXT);
}

fn hud_format_stats_audio(
    st:   const HudState&,
    info: const kometa_av::AvMediaInfo&,
    out:  u8[>..]&,
) {
    out.clear();
    out.append("Audio: ");
    if !st.has_audio {
        out.append("None");
        return;
    }
    hud_append_sample_rate(info.sample_rate, out);
    if info.channels > 0 {
        out.append(str(" ", info.channels, "ch"));
    }
    if st.muted {
        out.append(" (Muted)");
    }
}

fn hud_format_stats_playback(st: const HudState&, out: u8[>..]&) {
    out.clear();
    var sp: u8[>..] = [];
    hud_format_speed(st.speed_milli, sp);
    let loop_s = if st.loop_enabled { "On" } else { "Off" };
    let sub_s = if !st.sub_enabled {
        "Off"
    } else if st.sub_loaded {
        "Loaded"
    } else {
        "On"
    };
    out.append(str("Speed: ", sp[..], " | Loop: ", loop_s, " | Sub: ", sub_s));
}

// Draws a floating playback/stream stats card when `st.show_stats` is enabled.
fn hud_draw_stats_overlay(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    st:        const HudState&,
    info:      const kometa_av::AvMediaInfo&,
    hud_vis:   bool,
    font_ui:   u32,
    font_mono: u32,
) {
    guard st.show_stats else { return; }
    guard st.win_w >= 200.0 && st.win_h >= 160.0 else { return; }

    var r_vid: u8[>..] = [];
    r_vid.append(str("Video: ", hud_codec_name(info.video_codec)));
    if info.width > 0 && info.height > 0 {
        r_vid.append(str(" ", info.width, "x", info.height));
    }

    var r_aud: u8[>..] = [];
    hud_format_stats_audio(st, info, r_aud);

    var r_play: u8[>..] = [];
    hud_format_stats_playback(st, r_play);

    var r_pos: u8[>..] = [];
    var tc:    u8[>..] = [];
    hud_format_timecode(st.pos_us, st.duration_us, tc);
    r_pos.append(str("Time:  ", tc[..]));
    if st.playlist_count > 1 {
        let disp = if st.playlist_idx >= 0 && st.playlist_idx < st.playlist_count {
            st.playlist_idx + 1
        } else {
            1
        };
        r_pos.append(str(" | Track ", disp, "/", st.playlist_count));
    }

    let hdr = "Stream Stats";
    let h_tm = hud_measure_text(font_ui, 12.5, hdr, false);
    let m1 = hud_measure_text(font_mono, 11.5, r_vid[..], true);
    let m2 = hud_measure_text(font_mono, 11.5, r_aud[..], true);
    let m3 = hud_measure_text(font_mono, 11.5, r_play[..], true);
    let m4 = hud_measure_text(font_mono, 11.5, r_pos[..], true);
    let max_tw = hud_max_f32(
        hud_max_f32(h_tm.width_px, m1.width_px),
        hud_max_f32(m2.width_px, hud_max_f32(m3.width_px, m4.width_px)),
    );

    let card_w = hud_min_f32(max_tw + 28.0, hud_max_f32(st.win_w - 32.0, 120.0));
    let card_h: f32 = 104.0;
    let card_x: f32 = 16.0;
    let card_y = if hud_vis && lay.top_h > 0.0 { lay.top_y + lay.top_h + 12.0 } else { 16.0 };

    let _ = raven::dl_push_shadow(dl, card_x, card_y + 3.0, card_w, card_h, 6.0, 14.0, 0x00000080);
    let _ = raven::dl_push_glass(dl, card_x, card_y, card_w, card_h, 6.0, HUD_COL_GLASS);
    let _ = raven::dl_push_rect(dl, card_x, card_y, card_w, card_h, 6.0, HUD_COL_BAR_TINT);
    let _ = raven::dl_push_rect_outline(dl, card_x, card_y, card_w, card_h, 6.0, 1.0, HUD_COL_BAR_BORDER);

    let tx = card_x + 14.0;
    let _ = raven::dl_push_text(dl, font_ui, 12.5, tx, card_y + 10.0, hdr, HUD_COL_TRACK_FILL);
    let _ = raven::dl_push_text(dl, font_mono, 11.5, tx, card_y + 30.0, r_vid[..], HUD_COL_TEXT);
    let _ = raven::dl_push_text(dl, font_mono, 11.5, tx, card_y + 47.0, r_aud[..], HUD_COL_TEXT);
    let _ = raven::dl_push_text(dl, font_mono, 11.5, tx, card_y + 64.0, r_play[..], HUD_COL_TEXT);
    let _ = raven::dl_push_text(dl, font_mono, 11.5, tx, card_y + 81.0, r_pos[..], HUD_COL_TEXT_MUTED);
}

fn hud_draw_drop_overlay(dl: raven::DisplayList&, win_w: f32, win_h: f32, active: bool = true) {
    guard active && win_w >= 24.0 && win_h >= 24.0 else { return; }
    let inset: f32 = 8.0;
    let rw = win_w - inset * 2.0;
    let rh = win_h - inset * 2.0;
    let r = hud_min_f32(6.0, hud_min_f32(rw, rh) * 0.2);
    let _ = raven::dl_push_rect(dl, inset, inset, rw, rh, r, HUD_COL_DROP_TINT);
    let _ = raven::dl_push_rect_outline(dl, inset - 2.0, inset - 2.0, rw + 4.0, rh + 4.0, r + 2.0, 1.0, HUD_COL_DROP_GLOW);
    let _ = raven::dl_push_rect_outline(dl, inset, inset, rw, rh, r, 2.5, HUD_COL_DROP_BORDER);
}

fn hud_draw_empty_card_chrome(
    dl:          raven::DisplayList&,
    card_x:      f32,
    card_y:      f32,
    card_w:      f32,
    card_h:      f32,
    drop_active: bool,
) {
    let rad = hud_min_f32(8.0, card_h * 0.15);
    let tint:  u32 = if drop_active { 0x191610F0 } else { 0x101014EE };
    let bdr:   u32 = if drop_active { HUD_COL_DROP_BORDER } else { 0x222229FF };
    let bdr_w: f32 = if drop_active { 2.0 } else { 1.0 };
    let _ = raven::dl_push_shadow(dl, card_x, card_y + 6.0, card_w, card_h, rad, 22.0, 0x00000070);
    let _ = raven::dl_push_rect(dl, card_x, card_y, card_w, card_h, rad, tint);
    let _ = raven::dl_push_rect_outline(dl, card_x, card_y, card_w, card_h, rad, bdr_w, bdr);
}

fn hud_draw_centered_card_line(
    dl:      raven::DisplayList&,
    font_id: u32,
    size_px: f32,
    card_x:  f32,
    card_w:  f32,
    y:       f32,
    text:    const u8[:],
    tm:      const raven::TextMetrics&,
    rgba:    u32,
) {
    guard text.len > 0 else { return; }
    let tx = card_x + hud_max_f32((card_w - tm.width_px) * 0.5, 16.0);
    let _ = raven::dl_push_text(dl, font_id, size_px, tx, y, text, rgba);
}

fn hud_draw_safe_reticles(dl: raven::DisplayList&, w: f32, h: f32, active: bool) {
    guard w >= 360.0 && h >= 220.0 else { return; }
    let mx:      f32 = 24.0;
    let arm:     f32 = 14.0;
    let top_off: f32 = 58.0;
    let col:     u32 = if active { 0xE5A00D66 } else { 0xFFFFFF10 };
    let x0 = mx;
    let x1 = w - mx;
    let y0 = top_off;
    let y1 = h - mx;
    let _ = raven::dl_push_line(dl, x0, y0, x0 + arm, y0, 1.0, col);
    let _ = raven::dl_push_line(dl, x0, y0, x0, y0 + arm, 1.0, col);
    let _ = raven::dl_push_line(dl, x1 - arm, y0, x1, y0, 1.0, col);
    let _ = raven::dl_push_line(dl, x1, y0, x1, y0 + arm, 1.0, col);
    let _ = raven::dl_push_line(dl, x0, y1, x0 + arm, y1, 1.0, col);
    let _ = raven::dl_push_line(dl, x0, y1 - arm, x0, y1, 1.0, col);
    let _ = raven::dl_push_line(dl, x1 - arm, y1, x1, y1, 1.0, col);
    let _ = raven::dl_push_line(dl, x1, y1 - arm, x1, y1, 1.0, col);
}

// Computes geometry for the Studio D65 Standby plaque and its clickable action buttons.
fn hud_compute_empty_layout(win_w: f32, win_h: f32) -> EmptyLayout {
    var el = EmptyLayout { .. };
    guard win_w >= 180.0 && win_h >= 120.0 else { return el; }
    let max_w = hud_max_f32(win_w - 48.0, 140.0);
    let card_w = hud_min_f32(436.0, max_w);
    let card_h = hud_min_f32(236.0, hud_max_f32(win_h - 108.0, 110.0));
    let card_x = (win_w - card_w) * 0.5;
    let card_y = hud_max_f32((win_h - card_h) * 0.5 + 8.0, 56.0);
    el.card_x = card_x;
    el.card_y = card_y;
    el.card_w = card_w;
    el.card_h = card_h;

    let btn_y = card_y + card_h - 56.0;
    guard btn_y >= card_y + 112.0 && card_w >= 260.0 else { return el; }
    let btn_h: f32 = 34.0;
    let gap:   f32 = 8.0;
    let open_w = hud_min_f32(150.0, (card_w - 48.0) * 0.42);
    let paste_w = hud_min_f32(118.0, (card_w - 48.0) * 0.32);
    let help_w = hud_min_f32(102.0, (card_w - 48.0) * 0.26);
    let row_w = open_w + gap + paste_w + gap + help_w;
    let row_x = card_x + hud_max_f32((card_w - row_w) * 0.5, 16.0);

    el.open_x = row_x;
    el.open_y = btn_y;
    el.open_w = open_w;
    el.open_h = btn_h;
    el.paste_x = row_x + open_w + gap;
    el.paste_y = btn_y;
    el.paste_w = paste_w;
    el.paste_h = btn_h;
    el.help_x = el.paste_x + paste_w + gap;
    el.help_y = btn_y;
    el.help_w = help_w;
    el.help_h = btn_h;
    return el;
}

// Hit-tests pointer coordinates against clickable standby actions.
fn hud_empty_hit_test(el: const EmptyLayout&, px: f32, py: f32) -> EmptyHitAction {
    if hud_point_in_rect(px, py, el.open_x, el.open_y, el.open_w, el.open_h) {
        return EmptyHitAction.OpenFile;
    }
    if hud_point_in_rect(px, py, el.paste_x, el.paste_y, el.paste_w, el.paste_h) {
        return EmptyHitAction.PasteClipboard;
    }
    if hud_point_in_rect(px, py, el.help_x, el.help_y, el.help_w, el.help_h) {
        return EmptyHitAction.ToggleHelp;
    }
    return EmptyHitAction.None;
}

fn hud_standby_btn_palette(primary: bool, hovered: bool) -> u32, u32, u32 {
    if primary {
        let bg:  u32 = if hovered { 0x2A2A34FF } else { 0x1F1F26FF };
        let bdr: u32 = if hovered { 0xE5A00DFF } else { 0xE5A00D77 };
        return bg, bdr, HUD_COL_TEXT;
    }
    let bg:  u32 = if hovered { 0x222229FF } else { 0x151519FF };
    let bdr: u32 = if hovered { 0x3C3C48FF } else { 0x26262EFF };
    let fg:  u32 = if hovered { HUD_COL_TEXT } else { 0xC4C4CEFF };
    return bg, bdr, fg;
}

fn hud_draw_standby_btn(
    dl:      raven::DisplayList&,
    font_ui: u32,
    x:       f32,
    y:       f32,
    w:       f32,
    h:       f32,
    label:   const u8[:],
    primary: bool,
    hovered: bool,
) {
    guard w > 20.0 && h > 16.0 else { return; }
    let bg, bdr, fg = hud_standby_btn_palette(primary, hovered);
    let _ = raven::dl_push_rect(dl, x, y, w, h, 5.0, bg);
    let _ = raven::dl_push_rect_outline(dl, x, y, w, h, 5.0, 1.0, bdr);
    let tm = hud_measure_text(font_ui, 11.5, label, false);
    let tx = x + hud_max_f32((w - tm.width_px) * 0.5, 6.0);
    let ty = y + hud_max_f32((h - tm.height_px) * 0.5, 4.0);
    let _ = raven::dl_push_text(dl, font_ui, 11.5, tx, ty, label, fg);
}

fn hud_draw_empty_footer(dl: raven::DisplayList&, w: f32, h: f32, font_mono: u32, card_bot: f32) {
    guard h >= 320.0 else { return; }
    let fmt = "MP4 · MKV · WEBM · H.264 · VP8 · VP9 · AV1 · GIF · APNG · WEBP";
    var fmt_buf: u8[>..] = [];
    hud_truncate_utf8(font_mono, 10.0, fmt, hud_max_f32(w - 64.0, 60.0), fmt_buf);
    let f_tm = hud_measure_text(font_mono, 10.0, fmt_buf[..], true);
    let fy = h - 28.0;
    guard fy > card_bot + 12.0 else { return; }
    hud_draw_centered_card_line(dl, font_mono, 10.0, 0.0, w, fy, fmt_buf[..], f_tm, 0x5C5C66FF);
}

// Draws the quiet Studio D65 Standby screen when launched with no active media file.
fn hud_draw_empty_state(
    dl:           raven::DisplayList&,
    icons:        const HudIcons&,
    win_w:        f32,
    win_h:        f32,
    font_ui:      u32,
    font_ui_bold: u32,
    font_mono:    u32,
    drop_active:  bool,
    hover_act:    EmptyHitAction = EmptyHitAction.None,
) {
    raven::dl_clear(dl);
    let w: f32 = if win_w > 0.0 { win_w } else { 0.0 };
    let h: f32 = if win_h > 0.0 { win_h } else { 0.0 };
    guard w > 0.0 && h > 0.0 else { return; }
    let _ = raven::dl_push_rect(dl, 0.0, 0.0, w, h, 0.0, HUD_COL_BACKDROP);
    hud_draw_safe_reticles(dl, w, h, drop_active);
    let el = hud_compute_empty_layout(w, h);
    guard el.card_w > 0.0 else { return; }

    hud_draw_empty_card_chrome(dl, el.card_x, el.card_y, el.card_w, el.card_h, drop_active);

    let mark_sz: f32 = 56.0;
    let mark_x = el.card_x + (el.card_w - mark_sz) * 0.5;
    let mark_y = el.card_y + 24.0;
    hud_draw_brand_mark(dl, icons, mark_x, mark_y, mark_sz);

    let bold_f = if font_ui_bold != 0 { font_ui_bold } else { font_ui };
    let t_tm = hud_measure_text(bold_f, 20.0, "Kometa TV", false);
    hud_draw_centered_card_line(dl, bold_f, 20.0, el.card_x, el.card_w, mark_y + mark_sz + 14.0, "Kometa TV", t_tm, HUD_COL_TEXT);

    let sub = if drop_active { "Release to open media stream" } else { "Drop video or animation to play" };
    let s_col: u32 = if drop_active { HUD_COL_TRACK_FILL } else { HUD_COL_TEXT_MUTED };
    var sub_buf: u8[>..] = [];
    hud_truncate_utf8(font_ui, 12.5, sub, hud_max_f32(el.card_w - 40.0, 60.0), sub_buf);
    let s_tm = hud_measure_text(font_ui, 12.5, sub_buf[..], false);
    hud_draw_centered_card_line(dl, font_ui, 12.5, el.card_x, el.card_w, mark_y + mark_sz + 44.0, sub_buf[..], s_tm, s_col);

    hud_draw_standby_btn(dl, bold_f, el.open_x, el.open_y, el.open_w, el.open_h, "Open File  Ctrl+O", true, hover_act == EmptyHitAction.OpenFile);
    hud_draw_standby_btn(dl, font_ui, el.paste_x, el.paste_y, el.paste_w, el.paste_h, "Paste  Ctrl+V", false, hover_act == EmptyHitAction.PasteClipboard);
    hud_draw_standby_btn(dl, font_ui, el.help_x, el.help_y, el.help_w, el.help_h, "Shortcuts  F1", false, hover_act == EmptyHitAction.ToggleHelp);

    hud_draw_empty_footer(dl, w, h, font_mono, el.card_y + el.card_h);
    hud_draw_drop_overlay(dl, w, h, drop_active);
}

fn hud_draw_help_line(
    dl:        raven::DisplayList&,
    font_mono: u32,
    tx:        f32,
    y:         f32,
    max_y:     f32,
    text:      const u8[:],
    col:       u32,
) {
    guard y + 14.0 <= max_y else { return; }
    let _ = raven::dl_push_text(dl, font_mono, 11.0, tx, y, text, col);
}

fn hud_help_close_rect(st: const HudState&) -> f32, f32, f32, f32 {
    guard st.show_help && st.win_w >= 260.0 && st.win_h >= 200.0 else { return 0.0, 0.0, 0.0, 0.0; }
    let card_w = hud_min_f32(620.0, hud_max_f32(st.win_w - 32.0, 220.0));
    let card_h = hud_min_f32(280.0, hud_max_f32(st.win_h - 32.0, 140.0));
    let card_x = (st.win_w - card_w) * 0.5;
    let card_y = (st.win_h - card_h) * 0.5;
    return card_x + card_w - 34.0, card_y + 10.0, 24.0, 22.0;
}

// Returns true when `(px, py)` hits the close `[x]` button inside the active Shortcuts sheet.
fn hud_help_close_hit(st: const HudState&, px: f32, py: f32) -> bool {
    let cx, cy, cw, ch = hud_help_close_rect(st);
    return hud_point_in_rect(px, py, cx, cy, cw, ch);
}

fn hud_draw_help_overlay(
    dl:        raven::DisplayList&,
    st:        const HudState&,
    font_ui:   u32,
    font_mono: u32,
) {
    guard st.show_help else { return; }
    guard st.win_w >= 260.0 && st.win_h >= 200.0 else { return; }
    let card_w = hud_min_f32(620.0, hud_max_f32(st.win_w - 32.0, 220.0));
    let card_h = hud_min_f32(280.0, hud_max_f32(st.win_h - 32.0, 140.0));
    let card_x = (st.win_w - card_w) * 0.5;
    let card_y = (st.win_h - card_h) * 0.5;

    let _ = raven::dl_push_shadow(dl, card_x, card_y + 4.0, card_w, card_h, 6.0, 20.0, 0x00000099);
    let _ = raven::dl_push_glass(dl, card_x, card_y, card_w, card_h, 6.0, HUD_COL_GLASS);
    let _ = raven::dl_push_rect(dl, card_x, card_y, card_w, card_h, 6.0, 0x131316F4);
    let _ = raven::dl_push_rect_outline(dl, card_x, card_y, card_w, card_h, 6.0, 1.0, HUD_COL_BAR_BORDER);

    let tx = card_x + 18.0;
    let max_y = card_y + card_h - 10.0;
    let _ = raven::dl_push_text(dl, font_ui, 13.0, tx, card_y + 12.0, "Monitor Shortcuts (F1 / H)", HUD_COL_TRACK_FILL);
    let cx, cy, cw, ch = hud_help_close_rect(st);
    let _ = raven::dl_push_rect(dl, cx, cy, cw, ch, 3.0, 0xFFFFFF12);
    let _ = raven::dl_push_text(dl, font_mono, 11.5, cx + 8.0, cy + 4.0, "x", HUD_COL_TEXT);

    let col2 = card_x + hud_max_f32(card_w * 0.52, 220.0);
    let _ = raven::dl_push_text(dl, font_ui, 10.5, tx, card_y + 38.0, "PLAYBACK", HUD_COL_TEXT_MUTED);
    hud_draw_help_line(dl, font_mono, tx, card_y + 56.0, max_y, "Space / K       Play, Pause, Replay", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, tx, card_y + 74.0, max_y, "Left / Right    Seek -/+5s (Shift 1s)", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, tx, card_y + 92.0, max_y, "J / L / 0-9     Seek -/+10s / 0..90%", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, tx, card_y + 110.0, max_y, "[ / ] / Bksp    Speed -/+ or 1.0x", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, tx, card_y + 128.0, max_y, ". / ,           Step frame +/-", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, tx, card_y + 146.0, max_y, "R / Shift+L     Loop / A-B loop", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, tx, card_y + 164.0, max_y, "M / V / C       Mute / Subs / Track", HUD_COL_TEXT);

    let _ = raven::dl_push_text(dl, font_ui, 10.5, col2, card_y + 38.0, "MEDIA & WINDOW", HUD_COL_TEXT_MUTED);
    hud_draw_help_line(dl, font_mono, col2, card_y + 56.0, max_y, "Ctrl+O / Ctrl+V Open / Paste path", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, col2, card_y + 74.0, max_y, "N / P           Next / Prev track", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, col2, card_y + 92.0, max_y, "Alt+R / Z / T   Rotate / Zoom / Pin", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, col2, card_y + 110.0, max_y, "F / DblClick    Fullscreen", HUD_COL_TEXT);

    let _ = raven::dl_push_text(dl, font_ui, 10.5, col2, card_y + 136.0, "SIGNAL ANALYZER", HUD_COL_TRACK_FILL);
    hud_draw_help_line(dl, font_mono, col2, card_y + 154.0, max_y, "F2 / F5         Dock / Scope mode", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, col2, card_y + 172.0, max_y, "F3              MV / QP / Block grid", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, col2, card_y + 190.0, max_y, "F4              Y / Cb / Cr / FC / A", HUD_COL_TEXT);
    hud_draw_help_line(dl, font_mono, col2, card_y + 208.0, max_y, "I / Shift+S     Stats / Save BMP", HUD_COL_TEXT);

    hud_draw_help_line(dl, font_mono, tx, card_y + card_h - 26.0, card_y + card_h, "Esc / F1 / H  Close help   |   Q  Quit app", HUD_COL_TEXT_MUTED);
}

fn hud_draw_visible_chrome(
    dl:           raven::DisplayList&,
    icons:        const HudIcons&,
    lay:          const HudLayout&,
    st:           const HudState&,
    info:         const kometa_av::AvMediaInfo&,
    font_ui:      u32,
    font_ui_bold: u32,
    font_mono:    u32,
    win_w:        f32,
    win_h:        f32,
    title:        const u8[:],
) {
    hud_draw_scrims(dl, win_w, win_h);
    if (st.paused || st.ended) && !st.video_error {
        hud_draw_paused_medallion(dl, icons, lay, st.ended);
    }
    hud_draw_top_bar(dl, icons, lay, st, info, font_ui, font_ui_bold, title);
    hud_draw_bar_chrome(dl, lay);
    hud_draw_seek_bar(dl, lay, st, font_mono, info.duration_us);
    hud_draw_controls_row(dl, icons, lay, st, font_mono);
}

fn hud_render_post_stage(
    dl:           raven::DisplayList&,
    icons:        const HudIcons&,
    lay:          const HudLayout&,
    st:           const HudState&,
    info:         const kometa_av::AvMediaInfo&,
    font_ui:      u32,
    font_ui_bold: u32,
    font_mono:    u32,
    win_w:        f32,
    win_h:        f32,
    title:        const u8[:],
    sub_text:     const u8[:],
    vis:          bool,
) {
    let _ = icons;
    let _ = info;
    let _ = font_ui_bold;
    let _ = win_w;
    let _ = win_h;
    let _ = title;
    hud_draw_subtitles(dl, lay, st, vis, font_ui, sub_text);
    hud_draw_osd_toast(dl, lay, st, vis, font_ui);
    hud_draw_stats_overlay(dl, lay, st, info, vis, font_ui, font_mono);
    hud_draw_help_overlay(dl, st, font_ui, font_mono);
    hud_draw_drop_overlay(dl, win_w, win_h, st.drop_active);
}

// Emits full HUD, optional F3 bitstream overlay over the video quad, and optional F2 Signal & Codec Analyzer dock.
fn hud_render_with_analyzer(
    dl:            raven::DisplayList&,
    tex_id:        u32,
    icons:         const HudIcons&,
    lay:           const HudLayout&,
    st:            const HudState&,
    info:          const kometa_av::AvMediaInfo&,
    font_ui:       u32,
    font_ui_bold:  u32,
    font_mono:     u32,
    title:         const u8[:],
    sub_text:      const u8[:],
    overlay_cells: const kometa_video::BlockOverlayCell[:],
    frame_w:       i32,
    frame_h:       i32,
    dock_tex:      const ScopeDockTextures&,
    luma:          const kometa_av::FrameLumaStats&,
    codec:         const ScopeCodecSnapshot&,
    audio:         const ScopeAudioSnapshot&,
) {
    raven::dl_clear(dl);
    let win_w: f32 = if st.win_w > 0.0 { st.win_w } else { 0.0 };
    let win_h: f32 = if st.win_h > 0.0 { st.win_h } else { 0.0 };
    if !(win_w > 0.0 && win_h > 0.0) { return; }

    hud_draw_stage(dl, tex_id, win_w, win_h, lay, st, font_ui, font_ui_bold);
    let ov_mode = scopes_overlay_from_i32(st.overlay_mode);
    if ov_mode != BitstreamOverlayMode.Off {
        scopes_draw_bitstream_overlay(
            dl, lay, ov_mode, overlay_cells, codec.grid_cols, codec.grid_rows, codec.cell_px,
            frame_w, frame_h, st.rotation_deg, codec.video_codec,
        );
    }
    let vis = hud_is_visible(st) && lay.bar_w > 0.0 && lay.bar_h > 0.0;
    if vis {
        hud_draw_visible_chrome(dl, icons, lay, st, info, font_ui, font_ui_bold, font_mono, win_w, win_h, title);
    }
    if st.analyzer_open {
        let dlay = scopes_compute_dock_layout(win_w, win_h, lay, vis);
        scopes_draw_dock(
            dl, dlay, scopes_dock_from_i32(st.scope_mode), dock_tex, luma, codec, audio, font_ui, font_mono,
            st.overlay_mode, st.channel_mode,
        );
    }
    hud_render_post_stage(dl, icons, lay, st, info, font_ui, font_ui_bold, font_mono, win_w, win_h, title, sub_text, vis);
}

// Emits backdrop, video quad, letterbox hairline, scrims, floating header, bottom dock, subtitles, OSD, stats, help, and drop border into `dl`.
fn hud_render(
    dl:           raven::DisplayList&,
    tex_id:       u32,
    icons:        const HudIcons&,
    lay:          const HudLayout&,
    st:           const HudState&,
    info:         const kometa_av::AvMediaInfo&,
    font_ui:      u32,
    font_ui_bold: u32,
    font_mono:    u32,
    title:        const u8[:] = "Kometa TV",
    sub_text:     const u8[:] = "",
) {
    raven::dl_clear(dl);
    let win_w: f32 = if st.win_w > 0.0 { st.win_w } else { 0.0 };
    let win_h: f32 = if st.win_h > 0.0 { st.win_h } else { 0.0 };
    if !(win_w > 0.0 && win_h > 0.0) { return; }

    hud_draw_stage(dl, tex_id, win_w, win_h, lay, st, font_ui, font_ui_bold);
    let vis = hud_is_visible(st) && lay.bar_w > 0.0 && lay.bar_h > 0.0;
    if vis {
        hud_draw_visible_chrome(dl, icons, lay, st, info, font_ui, font_ui_bold, font_mono, win_w, win_h, title);
    }
    hud_render_post_stage(dl, icons, lay, st, info, font_ui, font_ui_bold, font_mono, win_w, win_h, title, sub_text, vis);
}
