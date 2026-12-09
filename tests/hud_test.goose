// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: hud tests ok

import std;
import av from "../av";
import kometa_tv from "..";
import kometa from "../vendor/kometa-fm";
import etch from "../vendor/goose-etch";
import ui from "../ui";
import raven from "../vendor/goose-raven";

fn near_f32(a: f32, b: f32, eps: f32 = 0.01) -> bool {
    let d = a - b;
    let abs_d = if d < 0.0 { -d } else { d };
    return abs_d <= eps;
}

fn assert_layout_non_negative(lay: const kometa_tv_ui::HudLayout&) {
    assert(lay.video_x >= 0.0 && lay.video_y >= 0.0 && lay.video_w >= 0.0 && lay.video_h >= 0.0);
    assert(lay.top_x >= 0.0 && lay.top_y >= 0.0 && lay.top_w >= 0.0 && lay.top_h >= 0.0);
    assert(lay.min_x >= 0.0 && lay.min_y >= 0.0 && lay.min_w >= 0.0 && lay.min_h >= 0.0);
    assert(lay.max_x >= 0.0 && lay.max_y >= 0.0 && lay.max_w >= 0.0 && lay.max_h >= 0.0);
    assert(lay.close_x >= 0.0 && lay.close_y >= 0.0 && lay.close_w >= 0.0 && lay.close_h >= 0.0);
    assert(lay.bar_x >= 0.0 && lay.bar_y >= 0.0 && lay.bar_w >= 0.0 && lay.bar_h >= 0.0);
    assert(lay.track_x >= 0.0 && lay.track_y >= 0.0 && lay.track_w >= 0.0 && lay.track_h >= 0.0);
    assert(lay.play_x >= 0.0 && lay.play_y >= 0.0 && lay.play_w >= 0.0 && lay.play_h >= 0.0);
    assert(lay.mute_x >= 0.0 && lay.mute_y >= 0.0 && lay.mute_w >= 0.0 && lay.mute_h >= 0.0);
    assert(lay.vol_x >= 0.0 && lay.vol_y >= 0.0 && lay.vol_w >= 0.0 && lay.vol_h >= 0.0);
    assert(lay.fs_x >= 0.0 && lay.fs_y >= 0.0 && lay.fs_w >= 0.0 && lay.fs_h >= 0.0);
}

fn test_layout_aspect_and_bounds() {
    let hd = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1920, 1080);
    assert_layout_non_negative(hd);
    assert(near_f32(hd.video_x, 0.0) && near_f32(hd.video_y, 0.0));
    assert(near_f32(hd.video_w, 1280.0) && near_f32(hd.video_h, 720.0));
    assert(near_f32(hd.top_x, 12.0) && near_f32(hd.top_y, 10.0) && near_f32(hd.top_w, 1256.0) && near_f32(hd.top_h, 40.0));
    assert(hd.min_x + hd.min_w < hd.max_x && hd.max_x + hd.max_w < hd.close_x);
    assert(near_f32(hd.bar_x, 230.0) && near_f32(hd.bar_w, 820.0) && near_f32(hd.bar_h, 74.0));
    assert(near_f32(hd.bar_y, 630.0));
    assert(hd.track_x >= hd.bar_x && hd.track_x + hd.track_w <= hd.bar_x + hd.bar_w);
    assert(hd.play_y >= hd.track_y + hd.track_h);
    assert(hd.play_x + hd.play_w < hd.mute_x && hd.mute_x + hd.mute_w < hd.vol_x);
    assert(near_f32(hd.vol_w, 64.0) && hd.vol_x + hd.vol_w < hd.fs_x);

    // Portrait clip in refined frame keeps volume slider and centers video cleanly.
    let port = kometa_tv_ui::hud_compute_layout(560.0, 780.0, 720, 1280);
    assert_layout_non_negative(port);
    assert(near_f32(port.video_w, 438.75) && near_f32(port.video_h, 780.0));
    assert(near_f32(port.video_x, 60.625) && near_f32(port.bar_w, 532.0));
    assert(near_f32(port.vol_w, 64.0));

    // Narrow dock < 380px gracefully hides inline volume slider.
    let narrow = kometa_tv_ui::hud_compute_layout(340.0, 480.0, 640, 360);
    assert_layout_non_negative(narrow);
    assert(narrow.bar_w < 380.0 && near_f32(narrow.vol_w, 0.0));

    // Tall viewport letterboxes 16:9 video vertically.
    let tall = kometa_tv_ui::hud_compute_layout(600.0, 900.0, 1280, 720);
    assert_layout_non_negative(tall);
    assert(near_f32(tall.video_w, 600.0) && near_f32(tall.video_h, 337.5));
    assert(near_f32(tall.video_x, 0.0) && near_f32(tall.video_y, 281.25));

    // Wide viewport pillarboxes 4:3 video horizontally.
    let wide = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 640, 480);
    assert_layout_non_negative(wide);
    assert(near_f32(wide.video_w, 960.0) && near_f32(wide.video_h, 720.0));
    assert(near_f32(wide.video_x, 160.0) && near_f32(wide.video_y, 0.0));

    // Tiny and 0x0 bounds stay clamped >= 0 without negative sizes or overlap.
    let tiny = kometa_tv_ui::hud_compute_layout(40.0, 28.0, 640, 360);
    assert_layout_non_negative(tiny);
    assert(tiny.bar_x + tiny.bar_w <= 40.01 && tiny.bar_y + tiny.bar_h <= 28.01);

    let zero = kometa_tv_ui::hud_compute_layout(0.0, 0.0, 1280, 720);
    assert_layout_non_negative(zero);
    assert(near_f32(zero.video_w, 0.0) && near_f32(zero.bar_w, 0.0));

    let neg = kometa_tv_ui::hud_compute_layout(-320.0, 100.0, 0, 0);
    assert_layout_non_negative(neg);
    assert(near_f32(neg.video_w, 0.0) && near_f32(neg.bar_w, 0.0));
}

fn test_visibility_timeout() {
    var st = kometa_tv_ui::HudState { .. };
    st.paused = false;
    st.dragging_seek = false;
    st.last_activity_us = 1_000_000;
    st.now_us = 3_500_000;
    assert(kometa_tv_ui::hud_is_visible(st));

    st.now_us = 3_500_001;
    assert(!kometa_tv_ui::hud_is_visible(st));

    st.paused = true;
    assert(kometa_tv_ui::hud_is_visible(st));

    st.paused = false;
    st.dragging_seek = true;
    assert(kometa_tv_ui::hud_is_visible(st));

    st.dragging_seek = false;
    st.video_error = true;
    assert(kometa_tv_ui::hud_is_visible(st));
}

fn test_hit_testing() {
    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 640, 360);

    let act_mid, ratio_mid = kometa_tv_ui::hud_hit_test(
        lay,
        true,
        lay.track_x + lay.track_w * 0.5,
        lay.track_y - 6.0,
    );
    assert(act_mid == kometa_tv_ui::HudHitAction.SeekRatio && near_f32(ratio_mid, 0.5));

    let act_left, ratio_left = kometa_tv_ui::hud_hit_test(lay, true, lay.track_x - 4.0, lay.track_y + 2.0);
    assert(act_left == kometa_tv_ui::HudHitAction.SeekRatio && near_f32(ratio_left, 0.0));

    let act_right, ratio_right = kometa_tv_ui::hud_hit_test(
        lay,
        true,
        lay.track_x + lay.track_w + 4.0,
        lay.track_y + 2.0,
    );
    assert(act_right == kometa_tv_ui::HudHitAction.SeekRatio && near_f32(ratio_right, 1.0));

    let act_play, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.play_x + 8.0, lay.play_y + 8.0);
    assert(act_play == kometa_tv_ui::HudHitAction.TogglePlay);

    let act_mute, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.mute_x + 8.0, lay.mute_y + 8.0);
    assert(act_mute == kometa_tv_ui::HudHitAction.ToggleMute);

    let act_vol, vol_ratio = kometa_tv_ui::hud_hit_test(lay, true, lay.vol_x + lay.vol_w * 0.5, lay.vol_y + 12.0);
    assert(act_vol == kometa_tv_ui::HudHitAction.VolumeRatio && near_f32(vol_ratio, 0.5));

    let act_min, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.min_x + 8.0, lay.min_y + 8.0);
    assert(act_min == kometa_tv_ui::HudHitAction.WinMinimize);

    let act_max, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.max_x + 8.0, lay.max_y + 8.0);
    assert(act_max == kometa_tv_ui::HudHitAction.WinMaximize);

    let act_close, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.close_x + 8.0, lay.close_y + 8.0);
    assert(act_close == kometa_tv_ui::HudHitAction.WinClose);

    let act_drag, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.top_x + 80.0, lay.top_y + 10.0);
    assert(act_drag == kometa_tv_ui::HudHitAction.DragWindow);

    let act_drag_top, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.top_x + 80.0, 2.0);
    assert(act_drag_top == kometa_tv_ui::HudHitAction.DragWindow);

    let act_fs, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.fs_x + 8.0, lay.fs_y + 8.0);
    assert(act_fs == kometa_tv_ui::HudHitAction.ToggleFullscreen);

    let act_bar, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.fs_x - 30.0, lay.play_y + 8.0);
    assert(act_bar == kometa_tv_ui::HudHitAction.None);

    let act_canvas, _ = kometa_tv_ui::hud_hit_test(lay, true, 640.0, 200.0);
    assert(act_canvas == kometa_tv_ui::HudHitAction.CanvasBlank);

    let act_hidden, _ = kometa_tv_ui::hud_hit_test(lay, false, lay.close_x + 8.0, lay.close_y + 8.0);
    assert(act_hidden == kometa_tv_ui::HudHitAction.CanvasBlank);
}

fn test_formatting() {
    var buf: u8[>..] = [];
    kometa_tv_ui::hud_format_timecode(65_000_000, 150_000_000, buf);
    assert(buf[..] == "01:05 / 02:30");

    kometa_tv_ui::hud_format_timecode(-5_000_000, -1, buf);
    assert(buf[..] == "00:00 / 00:00");

    kometa_tv_ui::hud_format_timecode(3_661_000_000, 7_200_000_000, buf);
    assert(buf[..] == "01:01:01 / 02:00:00");

    var info = kometa_av::AvMediaInfo { .. };
    info.video_codec = kometa_tv::VideoCodec.H264;
    info.width = 640;
    info.height = 360;
    info.sample_rate = 48_000;
    kometa_tv_ui::hud_format_status(info, true, false, 0.85, buf);
    assert(buf[..] == "H.264 640x360 | 48kHz");

    info.video_codec = kometa_tv::VideoCodec.Vp9;
    info.sample_rate = 0;
    kometa_tv_ui::hud_format_status(info, false, false, 0.85, buf);
    assert(buf[..] == "VP9 640x360 | No Audio");

    kometa_tv_ui::hud_format_status(info, true, false, 0.85, buf, true, kometa_video::VideoError.CorruptedBitstream);
    assert(buf[..] == "VIDEO ERR: Corrupt");
    kometa_tv_ui::hud_format_status(info, true, false, 0.85, buf, true, kometa_video::VideoError.UnsupportedFormat);
    assert(buf[..] == "VIDEO ERR: Unsupported");
    kometa_tv_ui::hud_format_status(info, true, false, 0.85, buf, true, kometa_video::VideoError.Ok);
    assert(buf[..] == "VIDEO ERR");
}

fn count_cmd_kind(dl: const raven::DisplayList&, kind: u32) -> i64 {
    var cnt: i64 = 0;
    for i in dl.cmds.len {
        if dl.cmds[i].kind == kind { cnt += 1; }
    }
    return cnt;
}

fn has_text_slice(dl: const raven::DisplayList&, needle: const u8[:]) -> bool {
    for i in dl.cmds.len {
        let cmd = dl.cmds[i];
        if cmd.kind == raven::CMD_TEXT {
            let s: i64 = cmd.text_start;
            let e: i64 = s + cmd.text_len;
            if s >= 0 && e <= dl.text_buf.len && dl.text_buf[s..e] == needle {
                return true;
            }
        }
    }
    return false;
}

fn has_outline_rgba(dl: const raven::DisplayList&, rgba: u32, min_w: f32) -> bool {
    for i in dl.cmds.len {
        let cmd = dl.cmds[i];
        if cmd.kind == raven::CMD_RECT_OUTLINE && cmd.rgba == rgba && cmd.w >= min_w {
            return true;
        }
    }
    return false;
}

fn test_render_display_list() {
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    let icons = kometa_tv_ui::HudIcons { .. };

    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 640, 360);
    var st = kometa_tv_ui::HudState { .. };
    st.win_w = 1280.0;
    st.win_h = 720.0;
    st.paused = false;
    st.muted = false;
    st.volume = 0.85;
    st.pos_us = 30_000_000;
    st.duration_us = 120_000_000;
    st.has_audio = true;
    st.last_activity_us = 100;
    st.now_us = 200;

    var info = kometa_av::AvMediaInfo { .. };
    info.video_codec = kometa_tv::VideoCodec.H264;
    info.width = 640;
    info.height = 360;
    info.sample_rate = 48_000;
    info.has_video = true;
    info.has_audio = true;

    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 1, "sample_av.mp4");
    assert(dl.cmds.len > 15 && dl.cmds.len < 96);
    assert(dl.cmds[0].kind == raven::CMD_RECT && dl.cmds[0].rgba == kometa_tv_ui::HUD_COL_BACKDROP);
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 1);
    assert(count_cmd_kind(dl, raven::CMD_SHADOW) == 2);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 2);
    assert(count_cmd_kind(dl, raven::CMD_CIRCLE) == 4);
    assert(has_text_slice(dl, "sample_av.mp4"));
    assert(has_text_slice(dl, "H.264 640x360 | 48kHz"));
    assert(has_text_slice(dl, "85%"));
    assert(has_text_slice(dl, "00:30 / 02:00"));

    // Letterboxed video emits 1px hairline video frame; paused + hovered seek emits medallion + tooltip.
    let p_lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 640, 480);
    st.paused = true;
    st.pointer_in = true;
    st.hover_action = kometa_tv_ui::HudHitAction.SeekRatio;
    st.hover_x = p_lay.track_x + p_lay.track_w * 0.5;
    kometa_tv_ui::hud_render(dl, 7, icons, p_lay, st, info, 0, 0, 1, "clip.mp4");
    assert(has_outline_rgba(dl, kometa_tv_ui::HUD_COL_VIDEO_FRAME, 900.0));
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 3);
    assert(has_outline_rgba(dl, 0xFFFFFF35, 64.0));
    assert(has_text_slice(dl, "01:00"));

    // Hidden HUD skips bar, glass, circle, and text commands.
    st.paused = false;
    st.pointer_in = false;
    st.now_us = 5_000_000;
    kometa_tv_ui::hud_render(dl, 0, icons, lay, st, info, 0, 0, 1);
    assert(dl.cmds.len == 1);
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 0);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 0);
}

fn has_accent_text(dl: const raven::DisplayList&, needle: const u8[:]) -> bool {
    for i in dl.cmds.len {
        let cmd = dl.cmds[i];
        if cmd.kind == raven::CMD_TEXT && cmd.rgba == kometa_tv_ui::HUD_COL_MUTE_ACCENT {
            let s: i64 = cmd.text_start;
            let e: i64 = s + cmd.text_len;
            if s >= 0 && e <= dl.text_buf.len && dl.text_buf[s..e] == needle {
                return true;
            }
        }
    }
    return false;
}

fn has_centered_error_outline(dl: const raven::DisplayList&, lay: const kometa_tv_ui::HudLayout&) -> bool {
    for i in dl.cmds.len {
        let cmd = dl.cmds[i];
        if cmd.kind == raven::CMD_RECT_OUTLINE && cmd.rgba == kometa_tv_ui::HUD_COL_MUTE_ACCENT {
            if cmd.w > 40.0 && cmd.h > 20.0 && cmd.y + cmd.h <= lay.bar_y {
                return true;
            }
        }
    }
    return false;
}

fn test_top_bar_truncation_and_icons() {
    let m = kometa_tv_ui::hud_measure_text(0, 13.5, "Kometa TV", false);
    assert(m.ok && m.width_px > 40.0);

    let utf8_name = "Фильм_Очень_Длинное_Название_2026_1080p.mp4";
    var out: u8[>..] = [];
    kometa_tv_ui::hud_truncate_utf8(0, 13.5, utf8_name, 110.0, out);
    assert(out.len >= 3 && out.len < utf8_name.len);
    assert(out[out.len - 3..out.len] == "...");
    let prefix_len = out.len - 3;
    assert(prefix_len > 0);
    var lead: i64 = 0;
    for i in prefix_len {
        if (out[i] & 0xC0) != 0x80 { lead = i; }
    }
    let lead_b = out[lead];
    let expect_bytes: i64 = if (lead_b & 0xE0) == 0xC0 {
        2
    } else if (lead_b & 0xF0) == 0xE0 {
        3
    } else if (lead_b & 0xF8) == 0xF0 {
        4
    } else {
        1
    };
    assert(lead + expect_bytes == prefix_len);
    assert(kometa_tv_ui::hud_measure_text(0, 13.5, out[..], false).width_px <= 110.01);

    let no_gpu_icons = kometa_tv_ui::hud_icons_create();
    assert(no_gpu_icons.play == 0 && no_gpu_icons.win_close == 0);

    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    var gpu_icons = kometa_tv_ui::HudIcons { .. };
    gpu_icons.play = 42;
    kometa_tv_ui::hud_draw_icon(dl, gpu_icons, kometa_tv_ui::HudIconKind.Play, 0.0, 0.0, 20.0, 0xFFFFFFFF);
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 1 && dl.cmds[0].resource_id == 42);
}

fn test_render_video_error_ui() {
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    let icons = kometa_tv_ui::HudIcons { .. };

    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 640, 360);
    var st = kometa_tv_ui::HudState { .. };
    st.win_w = 1280.0;
    st.win_h = 720.0;
    st.has_audio = true;
    st.last_activity_us = 0;
    st.now_us = 10_000_000;
    st.video_error = true;
    st.video_err = kometa_video::VideoError.CorruptedBitstream;

    var info = kometa_av::AvMediaInfo { .. };
    info.video_codec = kometa_tv::VideoCodec.H264;
    info.width = 640;
    info.height = 360;
    info.sample_rate = 48_000;
    info.has_video = true;
    info.has_audio = true;

    // Frame-0 video error (tex_id == 0) keeps HUD visible and renders frosted error card.
    assert(kometa_tv_ui::hud_is_visible(st));
    kometa_tv_ui::hud_render(dl, 0, icons, lay, st, info, 0, 0, 1, "broken.mp4");
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 0);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 3);
    assert(has_centered_error_outline(dl, lay));
    assert(has_text_slice(dl, "Video stream unavailable"));
    assert(has_accent_text(dl, "Audio only - Seek or check stream"));
    assert(has_accent_text(dl, "VIDEO ERR: Corrupt"));

    // Mid-stream video error (tex_id != 0) keeps last frame and shows error status without blocking card.
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 1, "broken.mp4");
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 1);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 2);
    assert(!has_centered_error_outline(dl, lay));
    assert(has_accent_text(dl, "VIDEO ERR: Corrupt"));
}

fn test_headless_null_backend_sdf_icons() {
    let cfg = raven::GfxConfig {
        backend:               raven::GfxBackend.Null,
        headless:              true,
        disable_render_thread: true,
    };
    var ierr = raven::gfx_init(cfg, "bin/raven.dll");
    if ierr == raven::GfxError.LibraryNotFound {
        ierr = raven::gfx_init(cfg);
    }
    if ierr == raven::GfxError.LibraryNotFound {
        return;
    }
    assert(ierr == raven::GfxError.Ok);
    defer raven::gfx_shutdown();

    var icons = kometa_tv_ui::hud_icons_create();
    defer kometa_tv_ui::hud_icons_destroy(icons);
    assert(icons.play != 0 && icons.pause != 0 && icons.vol_on != 0 && icons.vol_mute != 0);
    assert(icons.fs_enter != 0 && icons.fs_exit != 0 && icons.win_close != 0);
    let iw, ih, iok = raven::texture_size(icons.play);
    assert(iok && iw == kometa_tv_ui::ICON_TEX_SIZE && ih == kometa_tv_ui::ICON_TEX_SIZE);

    let f_ui = raven::font_default();
    let f_bold = raven::font_variant(f_ui, raven::FontVariant.Bold);
    let f_mono = raven::font_monospace();
    let m = kometa_tv_ui::hud_measure_text(f_ui, 13.5, "Kometa TV", false);
    assert(m.ok && m.width_px > 0.0);

    var win, werr = raven::create_canvas_window_ex("Kometa TV", 560, 780, raven::WIN_FLAG_CUSTOM_HEADER);
    assert(werr == raven::GfxError.Ok);
    defer raven::destroy_window(win);
    raven::set_window_clear_color(win, kometa_tv_ui::HUD_COL_BACKDROP);

    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    let lay = kometa_tv_ui::hud_compute_layout(560.0, 780.0, 720, 1280);
    var st = kometa_tv_ui::HudState { .. };
    st.win_w = 560.0;
    st.win_h = 780.0;
    st.paused = true;
    st.has_audio = true;
    st.duration_us = 60_000_000;
    var info = kometa_av::AvMediaInfo { .. };
    info.video_codec = kometa_tv::VideoCodec.H264;
    info.width = 720;
    info.height = 1280;
    info.sample_rate = 44_100;
    info.has_video = true;
    info.has_audio = true;

    kometa_tv_ui::hud_render(dl, 0, icons, lay, st, info, f_ui, f_bold, f_mono, "portrait_clip.mp4");
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 7);
    assert(raven::submit_display_list(win, dl) == raven::GfxError.Ok);
    assert(raven::gfx_draw_frame());
}

fn main() {
    test_layout_aspect_and_bounds();
    test_visibility_timeout();
    test_hit_testing();
    test_formatting();
    test_render_display_list();
    test_top_bar_truncation_and_icons();
    test_render_video_error_ui();
    test_headless_null_backend_sdf_icons();
    print("hud tests ok\n");
}
