// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Studio D65 Reference Inspector sidebar, bitstream canvas overlays, and channel inspector helpers.
namespace kometa_tv_ui;

import std;
import av from "../av";
import kometa_tv from "..";
import raven from "github.com/Lemon4ksan/goose-raven@v0.6.1";

const SCOPES_COL_BG:        u32 = 0x131316F6;
const SCOPES_COL_CARD:      u32 = 0x16161AF0;
const SCOPES_COL_WELL:      u32 = 0x09090BF2;
const SCOPES_COL_BORDER:    u32 = 0x23232AFF;
const SCOPES_COL_SUBBORDER: u32 = 0x202028FF;
const SCOPES_COL_CYAN:      u32 = 0x4EA8C8FF;
const SCOPES_COL_EMERALD:   u32 = 0x2EC486FF;
const SCOPES_COL_AMBER:     u32 = 0xE5A00DFF;
const SCOPES_COL_CORAL:     u32 = 0xDC4C4CFF;
const SCOPES_COL_VIOLET:    u32 = 0xA882C4FF;
const SCOPES_COL_SLATE:     u32 = 0x7A7A86FF;

// Hit targets inside the F2 Signal & Codec Inspector sidebar.
enum ScopeHitAction {
    None,
    CloseDock,
    ExportTelemetry,
    CycleScopeMode,
    SetScopeWave,
    SetScopeParade,
    SetScopeVec,
    SetScopeAll,
    SetOverlayOff,
    SetOverlayMv,
    SetOverlayQp,
    SetOverlayBlk,
    SetChanNormal,
    SetChanY,
    SetChanCb,
    SetChanCr,
    SetChanFc,
}

// Bitstream overlay mode cycled by F3 over the active video quad.
enum BitstreamOverlayMode {
    Off,
    MvVectors,
    QpHeatmap,
    BlockModeGrid,
}

// Scope texture mode cycled by F5 inside the F2 analyzer dock.
enum ScopeDockMode {
    Waveform,
    RgbParade,
    Vectorscope,
    All,
}

// GPU texture IDs and dimensions for the video signal scopes in the analyzer dock.
struct ScopeDockTextures {
    wave_tex:   u32 = 0,
    parade_tex: u32 = 0,
    vec_tex:    u32 = 0,
    wave_w:     i32 = 0,
    wave_h:     i32 = 0,
    parade_w:   i32 = 0,
    parade_h:   i32 = 0,
    vec_w:      i32 = 0,
    vec_h:      i32 = 0,
}

// Value-type snapshot of decoded codec telemetry and bitrate history for UI rendering.
struct ScopeCodecSnapshot {
    has_telem:    bool                         = false,
    video_codec:  kometa_tv::VideoCodec        = kometa_tv::VideoCodec.Unknown,
    frame_type:   kometa_video::CodecFrameType = kometa_video::CodecFrameType.Unknown,
    coded_bytes:  i64                          = 0,
    qp_min:       i32                          = 0,
    qp_avg:       i32                          = 0,
    qp_max:       i32                          = 0,
    intra_blocks: i32                          = 0,
    inter_blocks: i32                          = 0,
    skip_blocks:  i32                          = 0,
    grid_cols:    i32                          = 0,
    grid_rows:    i32                          = 0,
    cell_px:      i32                          = 16,
    kbps:         i32                          = 0,
    fps:          f32                          = 0.0,
    bitrate_hist: kometa_video::BitrateHistory = kometa_video::BitrateHistory { .. },
}

// Value-type snapshot of AudioAnalyzer DSP readouts for UI rendering.
struct ScopeAudioSnapshot {
    ready:           bool    = false,
    has_audio:       bool    = false,
    momentary_lufs:  f64     = -70.0,
    short_term_lufs: f64     = -70.0,
    integrated_lufs: f64     = -70.0,
    true_peak_db:    f64     = -120.0,
    corr_lr:         f32     = 0.0,
    peak_l_db:       f32     = -120.0,
    peak_r_db:       f32     = -120.0,
    bands:           f32[32] = [0.0; 32],
    peaks:           f32[32] = [0.0; 32],
}

// Computed layout rectangles for the flush F2 Studio Inspector sidebar and its segmented tabs.
struct ScopeDockLayout {
    visible: bool = false,
    dock_x:  f32  = 0.0,
    dock_y:  f32  = 0.0,
    dock_w:  f32  = 0.0,
    dock_h:  f32  = 0.0,
    scope_x: f32  = 0.0,
    scope_y: f32  = 0.0,
    scope_w: f32  = 0.0,
    scope_h: f32  = 0.0,
    codec_x: f32  = 0.0,
    codec_y: f32  = 0.0,
    codec_w: f32  = 0.0,
    codec_h: f32  = 0.0,
    audio_x: f32  = 0.0,
    audio_y: f32  = 0.0,
    audio_w: f32  = 0.0,
    audio_h: f32  = 0.0,
    close_x: f32  = 0.0,
    close_y: f32  = 0.0,
    close_w: f32  = 0.0,
    close_h: f32  = 0.0,
    csv_x:   f32  = 0.0,
    csv_y:   f32  = 0.0,
    csv_w:   f32  = 0.0,
    csv_h:   f32  = 0.0,
    mode_x:  f32  = 0.0,
    mode_y:  f32  = 0.0,
    mode_w:  f32  = 0.0,
    mode_h:  f32  = 0.0,
    stab_x:  f32  = 0.0,
    stab_y:  f32  = 0.0,
    stab_w:  f32  = 0.0,
    stab_h:  f32  = 0.0,
    otab_x:  f32  = 0.0,
    otab_y:  f32  = 0.0,
    otab_w:  f32  = 0.0,
    otab_h:  f32  = 0.0,
    ctab_x:  f32  = 0.0,
    ctab_y:  f32  = 0.0,
    ctab_w:  f32  = 0.0,
    ctab_h:  f32  = 0.0,
}

// Cycles F3 bitstream overlay mode: Off -> MvVectors -> QpHeatmap -> BlockModeGrid -> Off.
fn scopes_cycle_overlay(m: BitstreamOverlayMode) -> BitstreamOverlayMode {
    match m {
        Off => { return BitstreamOverlayMode.MvVectors; },
        MvVectors => { return BitstreamOverlayMode.QpHeatmap; },
        QpHeatmap => { return BitstreamOverlayMode.BlockModeGrid; },
        BlockModeGrid => { return BitstreamOverlayMode.Off; },
    }
}

fn scopes_overlay_to_i32(m: BitstreamOverlayMode) -> i32 {
    match m {
        Off => { return 0; },
        MvVectors => { return 1; },
        QpHeatmap => { return 2; },
        BlockModeGrid => { return 3; },
    }
}

fn scopes_overlay_from_i32(v: i32) -> BitstreamOverlayMode {
    if v == 1 { return BitstreamOverlayMode.MvVectors; }
    if v == 2 { return BitstreamOverlayMode.QpHeatmap; }
    if v == 3 { return BitstreamOverlayMode.BlockModeGrid; }
    return BitstreamOverlayMode.Off;
}

fn scopes_overlay_label(m: BitstreamOverlayMode) -> const u8[:] {
    match m {
        Off => { return "Off"; },
        MvVectors => { return "MV Vectors"; },
        QpHeatmap => { return "QP Heatmap"; },
        BlockModeGrid => { return "Block Mode Grid"; },
    }
}

fn scopes_overlay_badge(mode_code: i32) -> const u8[:] {
    if mode_code == 1 { return "F3 MV"; }
    if mode_code == 2 { return "F3 QP"; }
    if mode_code == 3 { return "F3 BLK"; }
    return "";
}

// Cycles F5 scope view mode: Waveform -> RgbParade -> Vectorscope -> All -> Waveform.
fn scopes_cycle_dock_mode(m: ScopeDockMode) -> ScopeDockMode {
    match m {
        Waveform => { return ScopeDockMode.RgbParade; },
        RgbParade => { return ScopeDockMode.Vectorscope; },
        Vectorscope => { return ScopeDockMode.All; },
        All => { return ScopeDockMode.Waveform; },
    }
}

fn scopes_dock_to_i32(m: ScopeDockMode) -> i32 {
    match m {
        Waveform => { return 0; },
        RgbParade => { return 1; },
        Vectorscope => { return 2; },
        All => { return 3; },
    }
}

fn scopes_dock_from_i32(v: i32) -> ScopeDockMode {
    if v == 1 { return ScopeDockMode.RgbParade; }
    if v == 2 { return ScopeDockMode.Vectorscope; }
    if v == 3 { return ScopeDockMode.All; }
    return ScopeDockMode.Waveform;
}

fn scopes_dock_mode_label(m: ScopeDockMode) -> const u8[:] {
    match m {
        Waveform => { return "Waveform"; },
        RgbParade => { return "RGB Parade"; },
        Vectorscope => { return "Vectorscope"; },
        All => { return "All 3"; },
    }
}

// Cycles F4 channel mode: Normal -> LumaY -> ChromaCb -> ChromaCr -> FalseColor -> Alpha -> Normal.
fn scopes_cycle_channel(m: kometa_av::ScopeViewMode) -> kometa_av::ScopeViewMode {
    match m {
        Normal => { return kometa_av::ScopeViewMode.LumaY; },
        LumaY => { return kometa_av::ScopeViewMode.ChromaCb; },
        ChromaCb => { return kometa_av::ScopeViewMode.ChromaCr; },
        ChromaCr => { return kometa_av::ScopeViewMode.FalseColor; },
        FalseColor => { return kometa_av::ScopeViewMode.Alpha; },
        Alpha => { return kometa_av::ScopeViewMode.Normal; },
    }
}

fn scopes_channel_to_i32(m: kometa_av::ScopeViewMode) -> i32 {
    match m {
        Normal => { return 0; },
        LumaY => { return 1; },
        ChromaCb => { return 2; },
        ChromaCr => { return 3; },
        FalseColor => { return 4; },
        Alpha => { return 5; },
    }
}

fn scopes_channel_from_i32(v: i32) -> kometa_av::ScopeViewMode {
    if v == 1 { return kometa_av::ScopeViewMode.LumaY; }
    if v == 2 { return kometa_av::ScopeViewMode.ChromaCb; }
    if v == 3 { return kometa_av::ScopeViewMode.ChromaCr; }
    if v == 4 { return kometa_av::ScopeViewMode.FalseColor; }
    if v == 5 { return kometa_av::ScopeViewMode.Alpha; }
    return kometa_av::ScopeViewMode.Normal;
}

fn scopes_channel_label(m: kometa_av::ScopeViewMode) -> const u8[:] {
    match m {
        Normal => { return "Normal"; },
        LumaY => { return "Luma Y"; },
        ChromaCb => { return "Chroma Cb"; },
        ChromaCr => { return "Chroma Cr"; },
        FalseColor => { return "False Color"; },
        Alpha => { return "Alpha"; },
    }
}

fn scopes_channel_badge(mode_code: i32) -> const u8[:] {
    if mode_code == 1 { return "F4 Y"; }
    if mode_code == 2 { return "F4 Cb"; }
    if mode_code == 3 { return "F4 Cr"; }
    if mode_code == 4 { return "F4 FC"; }
    if mode_code == 5 { return "F4 A"; }
    return "";
}

// Copies audio DSP readouts from `a` into a value-type `ScopeAudioSnapshot`.
fn scopes_audio_from_analyzer(a: const kometa_av::AudioAnalyzer&, has_audio: bool) -> ScopeAudioSnapshot {
    var snap = ScopeAudioSnapshot {
        ready:           a.ready,
        has_audio:       has_audio,
        momentary_lufs:  a.momentary_lufs,
        short_term_lufs: a.short_term_lufs,
        integrated_lufs: a.integrated_lufs,
        true_peak_db:    a.true_peak_db,
        corr_lr:         a.corr_lr,
        peak_l_db:       a.peak_l_db,
        peak_r_db:       a.peak_r_db,
        ..
    };
    for i in 32 {
        snap.bands[i] = a.bands[i];
        snap.peaks[i] = a.peaks[i];
    }
    return snap;
}

// Captures summary bitstream telemetry and moving-window bitrate stats into `ScopeCodecSnapshot`.
fn scopes_codec_from_parts(
    has_telem:    bool,
    video_codec:  kometa_tv::VideoCodec,
    frame_type:   kometa_video::CodecFrameType,
    coded_bytes:  i64,
    qp_min:       i32,
    qp_avg:       i32,
    qp_max:       i32,
    intra_blocks: i32,
    inter_blocks: i32,
    skip_blocks:  i32,
    grid_cols:    i32,
    grid_rows:    i32,
    cell_px:      i32,
    hist:         const kometa_video::BitrateHistory&,
) -> ScopeCodecSnapshot {
    return ScopeCodecSnapshot {
        has_telem:    has_telem,
        video_codec:  video_codec,
        frame_type:   frame_type,
        coded_bytes:  coded_bytes,
        qp_min:       qp_min,
        qp_avg:       qp_avg,
        qp_max:       qp_max,
        intra_blocks: intra_blocks,
        inter_blocks: inter_blocks,
        skip_blocks:  skip_blocks,
        grid_cols:    grid_cols,
        grid_rows:    grid_rows,
        cell_px:      cell_px,
        kbps:         kometa_video::bitrate_history_kbps(hist),
        fps:          kometa_video::bitrate_history_avg_fps(hist),
        bitrate_hist: hist,
    };
}

// Computes flush right-hand Studio Inspector sidebar bounds between top header and bottom deck.
fn scopes_compute_dock_layout(win_w: f32, win_h: f32, lay: const HudLayout&, hud_vis: bool) -> ScopeDockLayout {
    var d = ScopeDockLayout { .. };
    guard win_w >= 420.0 && win_h >= 300.0 else { return d; }

    let dock_w = hud_min_f32(hud_clamp_f32(win_w * 0.27, 292.0, 356.0), win_w - 40.0);
    let top_y = if hud_vis && lay.top_h > 0.0 { lay.top_y + lay.top_h } else { 0.0 };
    let bot_y = if hud_vis && lay.bar_h > 0.0 { lay.bar_y } else { win_h };
    let avail_h = bot_y - top_y;
    guard dock_w >= 260.0 && avail_h >= 240.0 else { return d; }

    let dock_x = win_w - dock_w;
    let scope_h = avail_h * 0.40;
    let codec_h = avail_h * 0.34;
    let audio_h = hud_max_f32(avail_h - scope_h - codec_h, 0.0);

    d.visible = true;
    d.dock_x = dock_x;
    d.dock_y = top_y;
    d.dock_w = dock_w;
    d.dock_h = avail_h;
    d.scope_x = dock_x;
    d.scope_y = top_y;
    d.scope_w = dock_w;
    d.scope_h = scope_h;
    d.codec_x = dock_x;
    d.codec_y = top_y + scope_h;
    d.codec_w = dock_w;
    d.codec_h = codec_h;
    d.audio_x = dock_x;
    d.audio_y = d.codec_y + codec_h;
    d.audio_w = dock_w;
    d.audio_h = audio_h;

    let in_pad: f32 = 12.0;
    let tab_w = hud_max_f32(dock_w - in_pad * 2.0, 80.0);
    d.close_w = 22.0;
    d.close_h = 20.0;
    d.close_x = dock_x + dock_w - in_pad - d.close_w;
    d.close_y = d.scope_y + 9.0;

    d.csv_w = 34.0;
    d.csv_h = 18.0;
    d.csv_x = d.close_x - 6.0 - d.csv_w;
    d.csv_y = d.scope_y + 10.0;

    d.stab_x = dock_x + in_pad;
    d.stab_y = d.scope_y + 30.0;
    d.stab_w = tab_w;
    d.stab_h = 20.0;
    d.mode_x = d.stab_x;
    d.mode_y = d.stab_y;
    d.mode_w = d.stab_w;
    d.mode_h = d.stab_h;

    d.otab_x = dock_x + in_pad;
    d.otab_y = d.codec_y + 30.0;
    d.otab_w = tab_w;
    d.otab_h = 20.0;

    d.ctab_x = dock_x + in_pad;
    d.ctab_y = d.codec_y + 52.0;
    d.ctab_w = tab_w;
    d.ctab_h = 20.0;
    return d;
}

fn scopes_seg_idx(px: f32, py: f32, rx: f32, ry: f32, rw: f32, rh: f32, n: i64) -> i64 {
    guard n > 0 && hud_point_in_rect(px, py, rx, ry, rw, rh) else { return -1; }
    let nf: f32 = n;
    let raw = (((px - rx) / rw) * nf) as! i64;
    if raw < 0 { return 0; }
    if raw >= n { return n - 1; }
    return raw;
}

const SCOPE_TAB_ACTIONS: ScopeHitAction[4] = [
    ScopeHitAction.SetScopeWave,
    ScopeHitAction.SetScopeParade,
    ScopeHitAction.SetScopeVec,
    ScopeHitAction.SetScopeAll,
];

const OVERLAY_TAB_ACTIONS: ScopeHitAction[4] = [
    ScopeHitAction.SetOverlayOff,
    ScopeHitAction.SetOverlayMv,
    ScopeHitAction.SetOverlayQp,
    ScopeHitAction.SetOverlayBlk,
];

const CHAN_TAB_ACTIONS: ScopeHitAction[5] = [
    ScopeHitAction.SetChanNormal,
    ScopeHitAction.SetChanY,
    ScopeHitAction.SetChanCb,
    ScopeHitAction.SetChanCr,
    ScopeHitAction.SetChanFc,
];

// Hit-tests pointer coordinates against close and segmented controls inside the F2 Inspector sidebar.
fn scopes_hit_test(dlay: const ScopeDockLayout&, px: f32, py: f32) -> ScopeHitAction {
    guard dlay.visible else { return ScopeHitAction.None; }
    if hud_point_in_rect(px, py, dlay.close_x, dlay.close_y, dlay.close_w, dlay.close_h) {
        return ScopeHitAction.CloseDock;
    }
    if hud_point_in_rect(px, py, dlay.csv_x, dlay.csv_y, dlay.csv_w, dlay.csv_h) {
        return ScopeHitAction.ExportTelemetry;
    }
    let si = scopes_seg_idx(px, py, dlay.stab_x, dlay.stab_y, dlay.stab_w, dlay.stab_h, 4);
    if si >= 0 && si < 4 { return SCOPE_TAB_ACTIONS[si]; }
    let oi = scopes_seg_idx(px, py, dlay.otab_x, dlay.otab_y, dlay.otab_w, dlay.otab_h, 4);
    if oi >= 0 && oi < 4 { return OVERLAY_TAB_ACTIONS[oi]; }
    let ci = scopes_seg_idx(px, py, dlay.ctab_x, dlay.ctab_y, dlay.ctab_w, dlay.ctab_h, 5);
    if ci >= 0 && ci < 5 { return CHAN_TAB_ACTIONS[ci]; }
    return ScopeHitAction.None;
}

fn scopes_append_fixed1(v: f64, out: u8[>..]&, signed: bool = false) {
    var val = v;
    if !(val > -10000.0 && val < 10000.0) { val = 0.0; }
    let neg = val < 0.0;
    let mag = if neg { -val } else { val };
    let tenths = (mag * 10.0 + 0.5) as! i64;
    if neg {
        out.push('-');
    } else if signed && tenths > 0 {
        out.push('+');
    }
    let whole = tenths / 10;
    let frac = tenths % 10;
    out.append(str(whole, ".", frac));
}

fn scopes_append_fixed2(v: f64, out: u8[>..]&, signed: bool = false) {
    var val = v;
    if !(val > -10000.0 && val < 10000.0) { val = 0.0; }
    let neg = val < 0.0;
    let mag = if neg { -val } else { val };
    let hundredths = (mag * 100.0 + 0.5) as! i64;
    if neg {
        out.push('-');
    } else if signed && hundredths > 0 {
        out.push('+');
    }
    let whole = hundredths / 100;
    let frac = hundredths % 100;
    if frac < 10 {
        out.append(str(whole, ".0", frac));
    } else {
        out.append(str(whole, ".", frac));
    }
}

fn scopes_frame_type_name(ft: kometa_video::CodecFrameType) -> const u8[:] {
    match ft {
        Unknown => { return "-"; },
        Intra => { return "Intra"; },
        Inter => { return "Inter"; },
        BFrame => { return "B-Frm"; },
        AltRef => { return "AltRef"; },
    }
}

fn scopes_frame_type_color(ft: kometa_video::CodecFrameType) -> u32 {
    match ft {
        Intra => { return SCOPES_COL_AMBER; },
        Inter => { return SCOPES_COL_CYAN; },
        BFrame => { return SCOPES_COL_EMERALD; },
        AltRef => { return SCOPES_COL_VIOLET; },
        Unknown => { return SCOPES_COL_SLATE; },
    }
}

fn scopes_norm_rot(rotation_deg: i32) -> i32 {
    let r = ((rotation_deg % 360) + 360) % 360;
    if r == 90 || r == 180 || r == 270 { return r; }
    return 0;
}

fn scopes_rotate_uv(u: f32, v: f32, rot: i32) -> f32, f32 {
    if rot == 90 { return 1.0 - v, u; }
    if rot == 180 { return 1.0 - u, 1.0 - v; }
    if rot == 270 { return v, 1.0 - u; }
    return u, v;
}

fn scopes_rotate_mv(mvx: f32, mvy: f32, rot: i32) -> f32, f32 {
    if rot == 90 { return -mvy, mvx; }
    if rot == 180 { return -mvx, -mvy; }
    if rot == 270 { return mvy, -mvx; }
    return mvx, mvy;
}

fn scopes_cell_screen_rect(
    lay:     const HudLayout&,
    bx:      i32,
    by:      i32,
    cell_px: i32,
    frame_w: i32,
    frame_h: i32,
    rot:     i32,
) -> f32, f32, f32, f32 {
    let fw: f32 = frame_w;
    let fh: f32 = frame_h;
    let x0: f32 = bx * cell_px;
    let y0: f32 = by * cell_px;
    let x1 = hud_min_f32(x0 + cell_px, fw);
    let y1 = hud_min_f32(y0 + cell_px, fh);
    let u0, v0 = scopes_rotate_uv(x0 / fw, y0 / fh, rot);
    let u1, v1 = scopes_rotate_uv(x1 / fw, y1 / fh, rot);
    let sx0 = lay.video_x + hud_min_f32(u0, u1) * lay.video_w;
    let sy0 = lay.video_y + hud_min_f32(v0, v1) * lay.video_h;
    let sx1 = lay.video_x + hud_max_f32(u0, u1) * lay.video_w;
    let sy1 = lay.video_y + hud_max_f32(v0, v1) * lay.video_h;
    return sx0, sy0, hud_max_f32(sx1 - sx0, 1.0), hud_max_f32(sy1 - sy0, 1.0);
}

fn scopes_qp_color(qp: i32, max_qp: i32) -> u32 {
    let denom: f32 = if max_qp > 0 { max_qp } else { 51 };
    let qpf:   f32 = qp;
    let t = hud_clamp_f32(qpf / denom, 0.0, 1.0);
    if t < 0.35 {
        return 0x38BDF852;
    }
    if t < 0.65 {
        return 0x34D39958;
    }
    if t < 0.85 {
        return 0xF59E0B62;
    }
    return 0xEF44446C;
}

fn scopes_mode_color(mode: u8) -> u32 {
    if mode == kometa_video::TELEM_MODE_INTRA { return 0xF59E0B54; }
    if mode == kometa_video::TELEM_MODE_INTER { return 0x38BDF842; }
    return 0x64748B2A;
}

fn scopes_draw_col_lines(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    grid_cols: i32,
    cell_px:   i32,
    fw:        f32,
    rot:       i32,
    step:      i32,
) {
    let horiz = rot == 90 || rot == 270;
    var bx: i32 = step;
    while bx < grid_cols {
        let u: f32 = (bx * cell_px) / fw;
        if horiz {
            let vy = if rot == 90 { u } else { 1.0 - u };
            let py = lay.video_y + vy * lay.video_h;
            let _ = raven::dl_push_line(dl, lay.video_x, py, lay.video_x + lay.video_w, py, 1.0, 0xFFFFFF18);
        } else {
            let ux = if rot == 180 { 1.0 - u } else { u };
            let px = lay.video_x + ux * lay.video_w;
            let _ = raven::dl_push_line(dl, px, lay.video_y, px, lay.video_y + lay.video_h, 1.0, 0xFFFFFF18);
        }
        bx += step;
    }
}

fn scopes_draw_row_lines(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    grid_rows: i32,
    cell_px:   i32,
    fh:        f32,
    rot:       i32,
    step:      i32,
) {
    let vert = rot == 90 || rot == 270;
    var by: i32 = step;
    while by < grid_rows {
        let v: f32 = (by * cell_px) / fh;
        if vert {
            let ux = if rot == 90 { 1.0 - v } else { v };
            let px = lay.video_x + ux * lay.video_w;
            let _ = raven::dl_push_line(dl, px, lay.video_y, px, lay.video_y + lay.video_h, 1.0, 0xFFFFFF18);
        } else {
            let vy = if rot == 180 { 1.0 - v } else { v };
            let py = lay.video_y + vy * lay.video_h;
            let _ = raven::dl_push_line(dl, lay.video_x, py, lay.video_x + lay.video_w, py, 1.0, 0xFFFFFF18);
        }
        by += step;
    }
}

fn scopes_draw_grid_lines(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    grid_cols: i32,
    grid_rows: i32,
    cell_px:   i32,
    frame_w:   i32,
    frame_h:   i32,
    rot:       i32,
    step:      i32,
) {
    scopes_draw_col_lines(dl, lay, grid_cols, cell_px, frame_w, rot, step);
    scopes_draw_row_lines(dl, lay, grid_rows, cell_px, frame_h, rot, step);
}

fn scopes_draw_mv_cell(
    dl:      raven::DisplayList&,
    lay:     const HudLayout&,
    cell:    kometa_video::BlockOverlayCell,
    sx:      f32,
    sy:      f32,
    sw:      f32,
    sh:      f32,
    frame_w: i32,
    frame_h: i32,
    rot:     i32,
) {
    let cx = sx + sw * 0.5;
    let cy = sy + sh * 0.5;
    if cell.mode == kometa_video::TELEM_MODE_INTRA {
        let _ = raven::dl_push_circle(dl, cx, cy, 2.2, 0x0B0B0DCC);
        let _ = raven::dl_push_circle(dl, cx, cy, 1.4, 0xE5A00DEE);
        return;
    }
    guard cell.mv_x != 0 || cell.mv_y != 0 else { return; }
    let rvx, rvy = scopes_rotate_mv(cell.mv_x, cell.mv_y, rot);
    let disp_w: f32 = if rot == 90 || rot == 270 { frame_h } else { frame_w };
    let disp_h: f32 = if rot == 90 || rot == 270 { frame_w } else { frame_h };
    let scale_x = lay.video_w / disp_w;
    let scale_y = lay.video_h / disp_h;
    // Quarter-pel MV units -> screen pixels, clamped to keep long MVs legible.
    let dx = hud_clamp_f32(rvx * 0.25 * scale_x, -64.0, 64.0);
    let dy = hud_clamp_f32(rvy * 0.25 * scale_y, -64.0, 64.0);
    let _ = raven::dl_push_line(dl, cx, cy, cx + dx, cy + dy, 2.6, 0x0B0B0DCC);
    let _ = raven::dl_push_line(dl, cx, cy, cx + dx, cy + dy, 1.3, 0xE5A00DEE);
    let _ = raven::dl_push_circle(dl, cx + dx, cy + dy, 2.4, 0x0B0B0DDD);
    let _ = raven::dl_push_circle(dl, cx + dx, cy + dy, 1.4, 0xF2F2F5FF);
}

fn scopes_overlay_stride(grid_cols: i32, grid_rows: i32) -> i32 {
    let cols64: i64 = grid_cols;
    let total:  i64 = cols64 * grid_rows;
    if total > 16384 { return 4; }
    if total > 9000 { return 2; }
    return 1;
}

fn scopes_qp_scale_max(codec: kometa_tv::VideoCodec, cells: const kometa_video::BlockOverlayCell[:]) -> i32 {
    if codec == kometa_tv::VideoCodec.H264 { return 51; }
    var mx: i32 = 0;
    for i in cells.len {
        let q: i32 = cells[i].qp;
        if q > mx { mx = q; }
    }
    if mx <= 127 { return 127; }
    return 255;
}

fn scopes_draw_overlay_cells(
    dl:        raven::DisplayList&,
    lay:       const HudLayout&,
    mode:      BitstreamOverlayMode,
    cells:     const kometa_video::BlockOverlayCell[:],
    grid_cols: i32,
    grid_rows: i32,
    cell_px:   i32,
    frame_w:   i32,
    frame_h:   i32,
    rot:       i32,
    step:      i32,
    max_qp:    i32,
) {
    var by: i32 = 0;
    while by < grid_rows {
        var bx: i32 = 0;
        while bx < grid_cols {
            let by64: i64 = by;
            let idx:  i64 = by64 * grid_cols + bx;
            guard idx >= 0 && idx < cells.len else { break; }
            let cell = cells[idx];
            let sx, sy, sw, sh = scopes_cell_screen_rect(lay, bx, by, cell_px, frame_w, frame_h, rot);
            let rw = sw * step;
            let rh = sh * step;
            if mode == BitstreamOverlayMode.QpHeatmap {
                let _ = raven::dl_push_rect(dl, sx, sy, rw, rh, 0.0, scopes_qp_color(cell.qp, max_qp));
            } else if mode == BitstreamOverlayMode.BlockModeGrid {
                let _ = raven::dl_push_rect(dl, sx, sy, rw, rh, 0.0, scopes_mode_color(cell.mode));
            } else {
                scopes_draw_mv_cell(dl, lay, cell, sx, sy, rw, rh, frame_w, frame_h, rot);
            }
            bx += step;
        }
        by += step;
    }
}

// Draws F3 bitstream overlay (MV vectors, QP heatmap, or Intra/Inter/Skip grid) clipped to the video quad.
fn scopes_draw_bitstream_overlay(
    dl:           raven::DisplayList&,
    lay:          const HudLayout&,
    mode:         BitstreamOverlayMode,
    cells:        const kometa_video::BlockOverlayCell[:],
    grid_cols:    i32,
    grid_rows:    i32,
    cell_px:      i32,
    frame_w:      i32,
    frame_h:      i32,
    rotation_deg: i32,
    video_codec:  kometa_tv::VideoCodec,
) {
    guard mode != BitstreamOverlayMode.Off else { return; }
    guard lay.video_w > 4.0 && lay.video_h > 4.0 && frame_w > 0 && frame_h > 0 else { return; }
    guard grid_cols > 0 && grid_rows > 0 && cell_px > 0 && cells.len > 0 else { return; }

    let rot = scopes_norm_rot(rotation_deg);
    let step = scopes_overlay_stride(grid_cols, grid_rows);
    let max_qp = if mode == BitstreamOverlayMode.QpHeatmap { scopes_qp_scale_max(video_codec, cells) } else { 51 };

    let _ = raven::dl_push_clip(dl, lay.video_x, lay.video_y, lay.video_w, lay.video_h, 0.0);
    scopes_draw_overlay_cells(
        dl, lay, mode, cells, grid_cols, grid_rows, cell_px, frame_w, frame_h, rot, step, max_qp,
    );
    if mode == BitstreamOverlayMode.BlockModeGrid || mode == BitstreamOverlayMode.QpHeatmap {
        scopes_draw_grid_lines(dl, lay, grid_cols, grid_rows, cell_px, frame_w, frame_h, rot, step);
    }
    let _ = raven::dl_pop_clip(dl);
}

fn scopes_draw_fit_tex(
    dl:    raven::DisplayList&,
    tex:   u32,
    tw:    i32,
    th:    i32,
    bx:    f32,
    by:    f32,
    bw:    f32,
    bh:    f32,
    font:  u32,
    label: const u8[:],
) {
    guard bw > 8.0 && bh > 8.0 else { return; }
    let _ = raven::dl_push_rect(dl, bx, by, bw, bh, 2.0, SCOPES_COL_WELL);
    if tex != 0 && tw > 0 && th > 0 {
        let tw_f: f32 = tw;
        let aspect = tw_f / th;
        var dw = bw;
        var dh = dw / aspect;
        if dh > bh {
            dh = bh;
            dw = dh * aspect;
        }
        let dx = bx + (bw - dw) * 0.5;
        let dy = by + (bh - dh) * 0.5;
        let _ = raven::dl_push_image(dl, tex, dx, dy, dw, dh, 0xFFFFFFFF);
    } else if label.len > 0 {
        let tm = hud_measure_text(font, 10.0, label, false);
        let tx = bx + hud_max_f32((bw - tm.width_px) * 0.5, 4.0);
        let ty = by + hud_max_f32((bh - tm.height_px) * 0.5, 4.0);
        let _ = raven::dl_push_text(dl, font, 10.0, tx, ty, label, HUD_COL_TEXT_MUTED);
    }
}

fn scopes_draw_single_or_all_scopes(
    dl:      raven::DisplayList&,
    mode:    ScopeDockMode,
    tex:     const ScopeDockTextures&,
    bx:      f32,
    by:      f32,
    bw:      f32,
    bh:      f32,
    font_ui: u32,
) {
    if mode == ScopeDockMode.Waveform {
        scopes_draw_fit_tex(dl, tex.wave_tex, tex.wave_w, tex.wave_h, bx, by, bw, bh, font_ui, "Waveform");
        return;
    }
    if mode == ScopeDockMode.RgbParade {
        scopes_draw_fit_tex(dl, tex.parade_tex, tex.parade_w, tex.parade_h, bx, by, bw, bh, font_ui, "RGB Parade");
        return;
    }
    if mode == ScopeDockMode.Vectorscope {
        scopes_draw_fit_tex(dl, tex.vec_tex, tex.vec_w, tex.vec_h, bx, by, bw, bh, font_ui, "Vectorscope");
        return;
    }
    let gap: f32 = 5.0;
    let cw = hud_max_f32((bw - gap * 2.0) / 3.0, 20.0);
    scopes_draw_fit_tex(dl, tex.wave_tex, tex.wave_w, tex.wave_h, bx, by, cw, bh, font_ui, "Wave");
    scopes_draw_fit_tex(dl, tex.parade_tex, tex.parade_w, tex.parade_h, bx + cw + gap, by, cw, bh, font_ui, "RGB");
    scopes_draw_fit_tex(dl, tex.vec_tex, tex.vec_w, tex.vec_h, bx + (cw + gap) * 2.0, by, cw, bh, font_ui, "Vec");
}

fn scopes_draw_seg_strip(
    dl:      raven::DisplayList&,
    font_ui: u32,
    x:       f32,
    y:       f32,
    w:       f32,
    h:       f32,
    labels:  const (const u8[:])[:],
    active:  i32,
) {
    let n = labels.len;
    guard n > 0 && w > 24.0 && h > 10.0 else { return; }
    let _ = raven::dl_push_rect(dl, x, y + h - 1.0, w, 1.0, 0.0, SCOPES_COL_SUBBORDER);
    let nf: f32 = n;
    let cw = w / nf;
    for i in n {
        let fi: f32 = i;
        let sx = x + fi * cw;
        let is_act = (i as! i32) == active;
        if is_act {
            let uw = hud_max_f32(cw - 8.0, 4.0);
            let _ = raven::dl_push_rect(dl, sx + 4.0, y + h - 2.0, uw, 2.0, 0.0, SCOPES_COL_AMBER);
        }
        let fg: u32 = if is_act { SCOPES_COL_AMBER } else { 0x7E7E8AFF };
        let tm = hud_measure_text(font_ui, 10.0, labels[i], false);
        let tx = sx + hud_max_f32((cw - tm.width_px) * 0.5, 2.0);
        let ty = y + hud_max_f32((h - tm.height_px) * 0.5 - 1.0, 1.0);
        let _ = raven::dl_push_text(dl, font_ui, 10.0, tx, ty, labels[i], fg);
    }
}

fn scopes_draw_video_section(
    dl:        raven::DisplayList&,
    dlay:      const ScopeDockLayout&,
    mode:      ScopeDockMode,
    tex:       const ScopeDockTextures&,
    luma:      const kometa_av::FrameLumaStats&,
    font_ui:   u32,
    font_mono: u32,
) {
    let in_pad: f32 = 12.0;
    let hdr_y = dlay.scope_y + 10.0;
    let _ = raven::dl_push_text(dl, font_ui, 11.5, dlay.scope_x + in_pad, hdr_y, "Signal Scopes", HUD_COL_TEXT);

    if dlay.csv_w > 0.0 && dlay.csv_h > 0.0 {
        let _ = raven::dl_push_rect(dl, dlay.csv_x, dlay.csv_y, dlay.csv_w, dlay.csv_h, 3.0, HUD_COL_WELL_BG);
        let _ = raven::dl_push_rect_outline(
            dl, dlay.csv_x, dlay.csv_y, dlay.csv_w, dlay.csv_h, 3.0, 1.0, SCOPES_COL_BORDER,
        );
        let csv_tm = hud_measure_text(font_mono, 9.5, "CSV", true);
        let csv_tx = dlay.csv_x + hud_max_f32((dlay.csv_w - csv_tm.width_px) * 0.5, 2.0);
        let csv_ty = dlay.csv_y + hud_max_f32((dlay.csv_h - csv_tm.height_px) * 0.5 - 0.5, 1.0);
        let _ = raven::dl_push_text(dl, font_mono, 9.5, csv_tx, csv_ty, "CSV", SCOPES_COL_CYAN);
    }

    let _ = raven::dl_push_text(dl, font_mono, 11.0, dlay.close_x + 7.5, dlay.close_y + 2.0, "x", HUD_COL_TEXT_MUTED);

    let scope_tabs: (const u8[:])[4] = ["Wave", "Parade", "Vec", "All"];
    scopes_draw_seg_strip(
        dl, font_ui, dlay.stab_x, dlay.stab_y, dlay.stab_w, dlay.stab_h,
        scope_tabs[..], scopes_dock_to_i32(mode),
    );

    let img_y = dlay.stab_y + dlay.stab_h + 6.0;
    let img_h = hud_max_f32(dlay.scope_y + dlay.scope_h - 24.0 - img_y, 28.0);
    let img_w = hud_max_f32(dlay.scope_w - in_pad * 2.0, 40.0);
    scopes_draw_single_or_all_scopes(dl, mode, tex, dlay.scope_x + in_pad, img_y, img_w, img_h, font_ui);

    var ire_buf: u8[>..] = [];
    ire_buf.append(str(
        "IRE ", luma.min_ire, "..", luma.max_ire,
        "  avg ", luma.mean_ire,
        "  clip ", luma.clip_low_pct, "%/", luma.clip_high_pct, "%",
    ));
    let foot_y = dlay.scope_y + dlay.scope_h - 19.0;
    var clip_buf: u8[>..] = [];
    hud_truncate_utf8(font_mono, 10.0, ire_buf[..], img_w, clip_buf);
    let _ = raven::dl_push_text(dl, font_mono, 10.0, dlay.scope_x + in_pad, foot_y, clip_buf[..], HUD_COL_TEXT_MUTED);
}

fn scopes_draw_block_bar(
    dl:        raven::DisplayList&,
    x:         f32,
    y:         f32,
    w:         f32,
    intra_pct: i32,
    inter_pct: i32,
) {
    let h:  f32 = 4.0;
    let ip: f32 = intra_pct;
    let pp: f32 = inter_pct;
    let _ = raven::dl_push_rect(dl, x, y, w, h, 2.0, 0x7A726755);
    let iw = w * (ip / 100.0);
    let pw = w * (pp / 100.0);
    if iw > 0.5 {
        let _ = raven::dl_push_rect(dl, x, y, iw, h, 2.0, SCOPES_COL_AMBER);
    }
    if pw > 0.5 {
        let _ = raven::dl_push_rect(dl, x + iw, y, hud_min_f32(pw, w - iw), h, 2.0, SCOPES_COL_CYAN);
    }
}

fn scopes_draw_bitrate_sparkline(
    dl:   raven::DisplayList&,
    hist: const kometa_video::BitrateHistory&,
    x:    f32,
    y:    f32,
    w:    f32,
    h:    f32,
) {
    guard w > 16.0 && h > 10.0 else { return; }
    let _ = raven::dl_push_rect(dl, x, y, w, h, 2.0, SCOPES_COL_WELL);
    let n = if hist.count > kometa_video::BITRATE_HIST_CAP {
        kometa_video::BITRATE_HIST_CAP
    } else {
        hist.count
    };
    guard n > 0 else { return; }

    var max_b: i64 = 1;
    for i in 0..n {
        let b = hist.samples[i].bytes;
        if b > max_b { max_b = b; }
    }
    let cap = kometa_video::BITRATE_HIST_CAP;
    let start = if n < cap { 0 } else { hist.head };
    let cap_f: f32 = cap;
    let max_f: f32 = max_b;
    let slot_w = (w - 4.0) / cap_f;
    let bar_w = hud_max_f32(slot_w - 1.0, 1.0);
    let max_bh = h - 4.0;
    for i in 0..n {
        let idx = (start + i) % cap;
        let smp = hist.samples[idx];
        let b_f: f32 = smp.bytes;
        let i_f: f32 = i;
        let norm = b_f / max_f;
        let bh = hud_max_f32(norm * max_bh, 2.0);
        let bx = x + 2.0 + i_f * slot_w;
        let by = y + h - 2.0 - bh;
        let col = scopes_frame_type_color(smp.frame_type);
        let _ = raven::dl_push_rect(dl, bx, by, bar_w, bh, 1.0, col);
    }
}

fn scopes_format_codec_metrics(codec: const ScopeCodecSnapshot&, out: u8[>..]&) {
    out.clear();
    if !codec.has_telem && codec.bitrate_hist.count <= 0 {
        out.append("Standby - step/play for bitstream telemetry");
        return;
    }
    out.append(str(codec.kbps, " kbps  "));
    scopes_append_fixed1(codec.fps, out);
    out.append(str(" fps  QP ", codec.qp_min, "/", codec.qp_avg, "/", codec.qp_max));
}

fn scopes_calc_block_pcts(codec: const ScopeCodecSnapshot&) -> i32, i32, i32 {
    let total = codec.intra_blocks + codec.inter_blocks + codec.skip_blocks;
    guard total > 0 else { return 0, 0, 0; }
    let ip = (codec.intra_blocks * 100 + total / 2) / total;
    let pp = (codec.inter_blocks * 100 + total / 2) / total;
    var sp = 100 - ip - pp;
    if sp < 0 { sp = 0; }
    return ip, pp, sp;
}

fn scopes_draw_codec_section(
    dl:           raven::DisplayList&,
    dlay:         const ScopeDockLayout&,
    codec:        const ScopeCodecSnapshot&,
    font_ui:      u32,
    font_mono:    u32,
    overlay_mode: i32,
    channel_mode: i32,
) {
    let in_pad: f32 = 12.0;
    let hdr_y = dlay.codec_y + 10.0;
    let _ = raven::dl_push_text(dl, font_ui, 11.5, dlay.codec_x + in_pad, hdr_y, "Bitstream & Channel", HUD_COL_TEXT);

    var tag: u8[>..] = [];
    tag.append(str(hud_codec_name(codec.video_codec), " ", scopes_frame_type_name(codec.frame_type)));
    let t_tm = hud_measure_text(font_ui, 10.0, tag[..], false);
    let _ = raven::dl_push_text(
        dl, font_ui, 10.0, dlay.codec_x + dlay.codec_w - in_pad - t_tm.width_px, hdr_y + 1.0,
        tag[..], 0xE5A00DCC,
    );

    let ov_tabs: (const u8[:])[4] = ["Off", "MV", "QP", "Blk"];
    scopes_draw_seg_strip(dl, font_ui, dlay.otab_x, dlay.otab_y, dlay.otab_w, dlay.otab_h, ov_tabs[..], overlay_mode);

    let ch_tabs: (const u8[:])[5] = ["RGB", "Y", "Cb", "Cr", "FC"];
    scopes_draw_seg_strip(dl, font_ui, dlay.ctab_x, dlay.ctab_y, dlay.ctab_w, dlay.ctab_h, ch_tabs[..], channel_mode);

    let iw = hud_max_f32(dlay.codec_w - in_pad * 2.0, 40.0);
    var m_buf: u8[>..] = [];
    scopes_format_codec_metrics(codec, m_buf);
    var m_trunc: u8[>..] = [];
    hud_truncate_utf8(font_mono, 10.0, m_buf[..], iw, m_trunc);
    let m_y = dlay.ctab_y + dlay.ctab_h + 6.0;
    let _ = raven::dl_push_text(dl, font_mono, 10.0, dlay.codec_x + in_pad, m_y, m_trunc[..], HUD_COL_TEXT);

    let ip, pp, sp = scopes_calc_block_pcts(codec);
    let blk_txt = str("Blk I ", ip, "%  P ", pp, "%  S ", sp, "%   |   GOP bytes");
    var blk_trunc: u8[>..] = [];
    hud_truncate_utf8(font_mono, 10.0, blk_txt[..], iw, blk_trunc);
    let _ = raven::dl_push_text(
        dl, font_mono, 10.0, dlay.codec_x + in_pad, m_y + 15.0, blk_trunc[..], HUD_COL_TEXT_MUTED,
    );
    scopes_draw_block_bar(dl, dlay.codec_x + in_pad, m_y + 29.0, iw, ip, pp);

    let sp_y = m_y + 37.0;
    let sp_h = hud_max_f32(dlay.codec_y + dlay.codec_h - 10.0 - sp_y, 12.0);
    scopes_draw_bitrate_sparkline(dl, codec.bitrate_hist, dlay.codec_x + in_pad, sp_y, iw, sp_h);
}

fn scopes_fft_band_color(level: f32) -> u32 {
    if level > 0.80 { return SCOPES_COL_CORAL; }
    if level > 0.55 { return SCOPES_COL_AMBER; }
    if level > 0.25 { return SCOPES_COL_EMERALD; }
    return SCOPES_COL_CYAN;
}

fn scopes_draw_fft_bars(
    dl:    raven::DisplayList&,
    audio: const ScopeAudioSnapshot&,
    x:     f32,
    y:     f32,
    w:     f32,
    h:     f32,
) {
    guard w > 32.0 && h > 14.0 else { return; }
    let _ = raven::dl_push_rect(dl, x, y, w, h, 2.0, SCOPES_COL_WELL);
    let slot_w = (w - 6.0) / 32.0;
    let bar_w = hud_max_f32(slot_w - 1.2, 1.5);
    let max_bh = h - 4.0;
    for g in 1..4 {
        let gf: f32 = g;
        let gy = y + 2.0 + max_bh * (gf * 0.25);
        let _ = raven::dl_push_rect(dl, x + 3.0, gy, w - 6.0, 1.0, 0.0, 0xFFFFFF10);
    }
    for b in 32 {
        let lvl = hud_clamp_f32(audio.bands[b], 0.0, 1.0);
        let pk = hud_clamp_f32(audio.peaks[b], 0.0, 1.0);
        let b_f: f32 = b;
        let bx = x + 3.0 + b_f * slot_w;
        let bh = hud_max_f32(lvl * max_bh, 1.5);
        let by = y + h - 2.0 - bh;
        let _ = raven::dl_push_rect(dl, bx, by, bar_w, bh, 1.0, scopes_fft_band_color(lvl));
        if pk > 0.02 {
            let py = y + h - 2.0 - pk * max_bh;
            let _ = raven::dl_push_rect(dl, bx, py, bar_w, 1.5, 0.0, 0xF2EDE4FF);
        }
    }
}

fn scopes_draw_corr_bar(
    dl:      raven::DisplayList&,
    corr_lr: f32,
    x:       f32,
    y:       f32,
    w:       f32,
) {
    let h: f32 = 5.0;
    let _ = raven::dl_push_rect(dl, x, y, w, h, 2.0, 0xFFFFFF18);
    let mid = x + w * 0.5;
    let c = hud_clamp_f32(corr_lr, -1.0, 1.0);
    let fill_col = if c < 0.0 { SCOPES_COL_CORAL } else { SCOPES_COL_EMERALD };
    let dx = c * (w * 0.5);
    if dx >= 0.0 {
        let _ = raven::dl_push_rect(dl, mid, y, hud_max_f32(dx, 2.0), h, 2.0, fill_col);
    } else {
        let fw = hud_max_f32(-dx, 2.0);
        let _ = raven::dl_push_rect(dl, mid - fw, y, fw, h, 2.0, fill_col);
    }
    let _ = raven::dl_push_rect(dl, mid - 0.5, y - 1.0, 1.0, h + 2.0, 0.0, 0xF2EDE4AA);
}

fn scopes_format_lufs_line(audio: const ScopeAudioSnapshot&, out: u8[>..]&) {
    out.clear();
    if !audio.has_audio {
        out.append("No audio track");
        return;
    }
    if !audio.ready {
        out.append("Meter inactive");
        return;
    }
    out.append("M ");
    scopes_append_fixed1(audio.momentary_lufs, out);
    out.append(" S ");
    scopes_append_fixed1(audio.short_term_lufs, out);
    out.append(" I ");
    scopes_append_fixed1(audio.integrated_lufs, out);
    out.append(" TP ");
    scopes_append_fixed1(audio.true_peak_db, out);
}

fn scopes_draw_audio_section(
    dl:        raven::DisplayList&,
    dlay:      const ScopeDockLayout&,
    audio:     const ScopeAudioSnapshot&,
    font_ui:   u32,
    font_mono: u32,
) {
    let in_pad: f32 = 12.0;
    let hdr_y = dlay.audio_y + 10.0;
    let _ = raven::dl_push_text(dl, font_ui, 11.5, dlay.audio_x + in_pad, hdr_y, "Audio DSP", HUD_COL_TEXT);

    var corr_buf: u8[>..] = [];
    if audio.has_audio {
        corr_buf.append("Phase L/R ");
        scopes_append_fixed2(audio.corr_lr, corr_buf, true);
    } else {
        corr_buf.append("Phase --");
    }
    let c_tm = hud_measure_text(font_mono, 10.0, corr_buf[..], true);
    let c_col = if audio.corr_lr < 0.0 { SCOPES_COL_CORAL } else { HUD_COL_TEXT_MUTED };
    let _ = raven::dl_push_text(
        dl, font_mono, 10.0, dlay.audio_x + dlay.audio_w - in_pad - c_tm.width_px, hdr_y + 1.0, corr_buf[..], c_col,
    );

    let iw = hud_max_f32(dlay.audio_w - in_pad * 2.0, 40.0);
    let fft_y = hdr_y + 20.0;
    let fft_h = hud_max_f32(dlay.audio_h - 60.0, 18.0);
    scopes_draw_fft_bars(dl, audio, dlay.audio_x + in_pad, fft_y, iw, fft_h);

    var lufs_buf: u8[>..] = [];
    scopes_format_lufs_line(audio, lufs_buf);
    var lufs_trunc: u8[>..] = [];
    hud_truncate_utf8(font_mono, 10.0, lufs_buf[..], iw, lufs_trunc);
    let lufs_y = dlay.audio_y + dlay.audio_h - 31.0;
    let _ = raven::dl_push_text(dl, font_mono, 10.0, dlay.audio_x + in_pad, lufs_y, lufs_trunc[..], HUD_COL_TEXT);

    scopes_draw_corr_bar(dl, audio.corr_lr, dlay.audio_x + in_pad, dlay.audio_y + dlay.audio_h - 13.0, iw);
}

// Draws the flush F2 Studio Inspector sidebar into `dl`.
fn scopes_draw_dock(
    dl:           raven::DisplayList&,
    dlay:         const ScopeDockLayout&,
    mode:         ScopeDockMode,
    tex:          const ScopeDockTextures&,
    luma:         const kometa_av::FrameLumaStats&,
    codec:        const ScopeCodecSnapshot&,
    audio:        const ScopeAudioSnapshot&,
    font_ui:      u32,
    font_mono:    u32,
    overlay_mode: i32 = 0,
    channel_mode: i32 = 0,
) {
    guard dlay.visible else { return; }
    let _ = raven::dl_push_rect(dl, dlay.dock_x, dlay.dock_y, dlay.dock_w, dlay.dock_h, 0.0, SCOPES_COL_BG);
    let _ = raven::dl_push_rect(dl, dlay.dock_x, dlay.dock_y, 1.0, dlay.dock_h, 0.0, SCOPES_COL_BORDER);
    let _ = raven::dl_push_rect(dl, dlay.dock_x + 1.0, dlay.codec_y, dlay.dock_w - 1.0, 1.0, 0.0, SCOPES_COL_BORDER);
    let _ = raven::dl_push_rect(dl, dlay.dock_x + 1.0, dlay.audio_y, dlay.dock_w - 1.0, 1.0, 0.0, SCOPES_COL_BORDER);

    scopes_draw_video_section(dl, dlay, mode, tex, luma, font_ui, font_mono);
    scopes_draw_codec_section(dl, dlay, codec, font_ui, font_mono, overlay_mode, channel_mode);
    scopes_draw_audio_section(dl, dlay, audio, font_ui, font_mono);
}
