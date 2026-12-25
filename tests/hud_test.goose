// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: hud tests ok

import std;
import av from "../av";
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.2.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import ui from "../ui";
import raven from "github.com/Lemon4ksan/goose-raven@v0.6.1";

fn near_f32(a: f32, b: f32, eps: f32 = 0.01) -> bool {
    let d = a - b;
    let abs_d = if d < 0.0 { -d } else { d };
    return abs_d <= eps;
}

fn assert_rect_non_neg(x: f32, y: f32, w: f32, h: f32) {
    assert(x >= 0.0 && y >= 0.0 && w >= 0.0 && h >= 0.0);
}

fn assert_layout_non_negative(lay: const kometa_tv_ui::HudLayout&) {
    assert_rect_non_neg(lay.video_x, lay.video_y, lay.video_w, lay.video_h);
    assert_rect_non_neg(lay.top_x, lay.top_y, lay.top_w, lay.top_h);
    assert_rect_non_neg(lay.open_x, lay.open_y, lay.open_w, lay.open_h);
    assert_rect_non_neg(lay.min_x, lay.min_y, lay.min_w, lay.min_h);
    assert_rect_non_neg(lay.max_x, lay.max_y, lay.max_w, lay.max_h);
    assert_rect_non_neg(lay.close_x, lay.close_y, lay.close_w, lay.close_h);
    assert_rect_non_neg(lay.bar_x, lay.bar_y, lay.bar_w, lay.bar_h);
    assert_rect_non_neg(lay.track_x, lay.track_y, lay.track_w, lay.track_h);
    assert_rect_non_neg(lay.play_x, lay.play_y, lay.play_w, lay.play_h);
    assert_rect_non_neg(lay.step_b_x, lay.step_b_y, lay.step_b_w, lay.step_b_h);
    assert_rect_non_neg(lay.step_f_x, lay.step_f_y, lay.step_f_w, lay.step_f_h);
    assert_rect_non_neg(lay.prev_x, lay.prev_y, lay.prev_w, lay.prev_h);
    assert_rect_non_neg(lay.next_x, lay.next_y, lay.next_w, lay.next_h);
    assert_rect_non_neg(lay.mute_x, lay.mute_y, lay.mute_w, lay.mute_h);
    assert_rect_non_neg(lay.vol_x, lay.vol_y, lay.vol_w, lay.vol_h);
    assert_rect_non_neg(lay.speed_x, lay.speed_y, lay.speed_w, lay.speed_h);
    assert_rect_non_neg(lay.loop_x, lay.loop_y, lay.loop_w, lay.loop_h);
    assert_rect_non_neg(lay.sub_x, lay.sub_y, lay.sub_w, lay.sub_h);
    assert_rect_non_neg(lay.anlz_x, lay.anlz_y, lay.anlz_w, lay.anlz_h);
    assert_rect_non_neg(lay.fs_x, lay.fs_y, lay.fs_w, lay.fs_h);
}

fn test_layout_aspect_and_bounds() {
    let hd = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1920, 1080);
    assert_layout_non_negative(hd);
    assert(near_f32(hd.video_x, 0.0) && near_f32(hd.video_y, 0.0));
    assert(near_f32(hd.video_w, 1280.0) && near_f32(hd.video_h, 720.0));
    assert(near_f32(hd.top_x, 0.0) && near_f32(hd.top_y, 0.0) && near_f32(hd.top_w, 1280.0) && near_f32(hd.top_h, 32.0));
    assert(hd.open_w > 0.0 && hd.open_x + hd.open_w < hd.min_x);
    assert(hd.min_x + hd.min_w <= hd.max_x && hd.max_x + hd.max_w <= hd.close_x);
    assert(near_f32(hd.bar_x, 0.0) && near_f32(hd.bar_w, 1280.0) && near_f32(hd.bar_h, 46.0));
    assert(near_f32(hd.bar_y, 674.0));
    assert(near_f32(hd.track_x, 0.0) && near_f32(hd.track_w, 1280.0) && near_f32(hd.track_y, 674.0));
    assert(hd.play_y >= hd.track_y + hd.track_h);
    assert(near_f32(hd.prev_w, 0.0) && near_f32(hd.next_w, 0.0));
    assert(hd.step_b_w > 0.0 && hd.step_f_w > 0.0);
    assert(hd.speed_w > 0.0 && hd.loop_w > 0.0 && hd.sub_w > 0.0 && hd.anlz_w > 0.0);
    assert(hd.play_x + hd.play_w < hd.step_b_x && hd.step_b_x + hd.step_b_w < hd.step_f_x);
    assert(hd.step_f_x + hd.step_f_w < hd.tc_x && hd.tc_x + hd.tc_w < hd.mute_x && hd.mute_x + hd.mute_w < hd.vol_x);
    assert(near_f32(hd.vol_w, 56.0) && hd.vol_x + hd.vol_w < hd.speed_x);
    assert(hd.speed_x + hd.speed_w < hd.loop_x && hd.loop_x + hd.loop_w < hd.sub_x && hd.sub_x + hd.sub_w < hd.anlz_x && hd.anlz_x + hd.anlz_w < hd.fs_x);

    // Multi-track playlist enables prev/next buttons inside the left transport cluster.
    let pl = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1920, 1080, 3);
    assert_layout_non_negative(pl);
    assert(pl.prev_w > 0.0 && pl.next_w > 0.0);
    assert(pl.play_x + pl.play_w < pl.prev_x && pl.prev_x + pl.prev_w < pl.next_x && pl.next_x + pl.next_w < pl.step_b_x);

    // Wide and tall viewport letterbox/pillarbox assertions live in test_layout_letterbox_bounds.
}

fn test_layout_letterbox_bounds() {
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
}

fn test_layout_extra_controls() {
    // Portrait clip in compact frame keeps volume slider + speed/loop/sub/scope while hiding prev/next.
    let port = kometa_tv_ui::hud_compute_layout(560.0, 780.0, 720, 1280);
    assert_layout_non_negative(port);
    assert(near_f32(port.video_w, 438.75) && near_f32(port.video_h, 780.0));
    assert(near_f32(port.video_x, 60.625) && near_f32(port.bar_w, 560.0));
    assert(port.vol_w > 0.0 && port.speed_w > 0.0 && port.loop_w > 0.0 && port.sub_w > 0.0 && port.anlz_w > 0.0);
    assert(near_f32(port.prev_w, 0.0) && near_f32(port.next_w, 0.0));

    // Compact square deck (< 470px) keeps volume, loop, and speed while hiding subs/prev/next.
    let sq = kometa_tv_ui::hud_compute_layout(450.0, 480.0, 374, 374);
    assert_layout_non_negative(sq);
    assert(sq.bar_w >= 410.0 && sq.bar_w < 470.0);
    assert(sq.vol_w > 0.0 && sq.loop_w > 0.0 && sq.speed_w > 0.0);
    assert(near_f32(sq.sub_w, 0.0) && near_f32(sq.prev_w, 0.0) && near_f32(sq.next_w, 0.0));

    // Mid deck (500px) enables subtitles and Scope while hiding prev/next.
    let mid = kometa_tv_ui::hud_compute_layout(500.0, 600.0, 640, 360);
    assert_layout_non_negative(mid);
    assert(mid.bar_w >= 470.0 && mid.bar_w < 640.0);
    assert(mid.vol_w > 0.0 && mid.speed_w > 0.0 && mid.loop_w > 0.0 && mid.sub_w > 0.0 && mid.anlz_w > 0.0);
    assert(near_f32(mid.prev_w, 0.0) && near_f32(mid.next_w, 0.0));

    // Narrow deck < 380px gracefully hides inline volume slider.
    let narrow = kometa_tv_ui::hud_compute_layout(340.0, 480.0, 640, 360);
    assert_layout_non_negative(narrow);
    assert(narrow.bar_w < 380.0 && near_f32(narrow.vol_w, 0.0));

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
    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 640, 360, 2);

    let act_mid, ratio_mid = kometa_tv_ui::hud_hit_test(
        lay,
        true,
        lay.track_x + lay.track_w * 0.5,
        lay.track_y - 3.0,
    );
    assert(act_mid == kometa_tv_ui::HudHitAction.SeekRatio && near_f32(ratio_mid, 0.5));

    let act_left, ratio_left = kometa_tv_ui::hud_hit_test(lay, true, lay.track_x, lay.track_y + 1.0);
    assert(act_left == kometa_tv_ui::HudHitAction.SeekRatio && near_f32(ratio_left, 0.0));

    let act_right, ratio_right = kometa_tv_ui::hud_hit_test(
        lay,
        true,
        lay.track_x + lay.track_w,
        lay.track_y + 1.0,
    );
    assert(act_right == kometa_tv_ui::HudHitAction.SeekRatio && near_f32(ratio_right, 1.0));

    let act_play, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.play_x + 8.0, lay.play_y + 8.0);
    assert(act_play == kometa_tv_ui::HudHitAction.TogglePlay);

    let act_mute, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.mute_x + 8.0, lay.mute_y + 8.0);
    assert(act_mute == kometa_tv_ui::HudHitAction.ToggleMute);

    let act_vol, vol_ratio = kometa_tv_ui::hud_hit_test(lay, true, lay.vol_x + lay.vol_w * 0.5, lay.vol_y + 12.0);
    assert(act_vol == kometa_tv_ui::HudHitAction.VolumeRatio && near_f32(vol_ratio, 0.5));

    let act_open, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.open_x + 8.0, lay.open_y + 8.0);
    assert(act_open == kometa_tv_ui::HudHitAction.OpenFile);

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

    let act_sb, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.step_b_x + 8.0, lay.step_b_y + 8.0);
    assert(act_sb == kometa_tv_ui::HudHitAction.StepBackward);

    let act_sf, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.step_f_x + 8.0, lay.step_f_y + 8.0);
    assert(act_sf == kometa_tv_ui::HudHitAction.StepForward);

    let act_prev, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.prev_x + 8.0, lay.prev_y + 8.0);
    assert(act_prev == kometa_tv_ui::HudHitAction.PrevTrack);

    let act_next, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.next_x + 8.0, lay.next_y + 8.0);
    assert(act_next == kometa_tv_ui::HudHitAction.NextTrack);

    let act_speed, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.speed_x + 8.0, lay.speed_y + 8.0);
    assert(act_speed == kometa_tv_ui::HudHitAction.CycleSpeed);

    let act_loop, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.loop_x + 8.0, lay.loop_y + 8.0);
    assert(act_loop == kometa_tv_ui::HudHitAction.ToggleLoop);

    let act_sub, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.sub_x + 8.0, lay.sub_y + 8.0);
    assert(act_sub == kometa_tv_ui::HudHitAction.ToggleSubs);

    let act_anlz, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.anlz_x + 8.0, lay.anlz_y + 8.0);
    assert(act_anlz == kometa_tv_ui::HudHitAction.ToggleAnalyzer);

    assert(lay.tc_w > 0.0);
    let act_tc, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.tc_x + 8.0, lay.tc_y + 8.0);
    assert(act_tc == kometa_tv_ui::HudHitAction.ToggleTimeMode);

    let act_fs, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.fs_x + 8.0, lay.fs_y + 8.0);
    assert(act_fs == kometa_tv_ui::HudHitAction.ToggleFullscreen);

    let act_bar, _ = kometa_tv_ui::hud_hit_test(lay, true, (lay.vol_x + lay.vol_w + lay.speed_x) * 0.5, lay.play_y + 8.0);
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

    // Timecode clamps pos_us to dur_us when dur_us > 0 and formats remaining mode cleanly.
    kometa_tv_ui::hud_format_timecode(7_000_000, 3_000_000, buf);
    assert(buf[..] == "00:03 / 00:03");

    kometa_tv_ui::hud_format_timecode_ex(1_000_000, 3_000_000, true, buf);
    assert(buf[..] == "-00:02 / 00:03");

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

    info.video_codec = kometa_tv::VideoCodec.Gif;
    kometa_tv_ui::hud_format_status(info, false, false, 0.85, buf);
    assert(buf[..] == "GIF 640x360 | No Audio");
    info.video_codec = kometa_tv::VideoCodec.Apng;
    kometa_tv_ui::hud_format_status(info, false, false, 0.85, buf);
    assert(buf[..] == "APNG 640x360 | No Audio");
    info.video_codec = kometa_tv::VideoCodec.Webp;
    kometa_tv_ui::hud_format_status(info, false, false, 0.85, buf);
    assert(buf[..] == "WebP 640x360 | No Audio");

    kometa_tv_ui::hud_format_status(info, true, false, 0.85, buf, true, kometa_video::VideoError.CorruptedBitstream);
    assert(buf[..] == "VIDEO ERR: Corrupt");
    kometa_tv_ui::hud_format_status(info, true, false, 0.85, buf, true, kometa_video::VideoError.UnsupportedFormat);
    assert(buf[..] == "VIDEO ERR: Unsupported");
    kometa_tv_ui::hud_format_status(info, true, false, 0.85, buf, true, kometa_video::VideoError.Ok);
    assert(buf[..] == "VIDEO ERR");

    kometa_tv_ui::hud_format_speed(250, buf);
    assert(buf[..] == "0.25x");
    kometa_tv_ui::hud_format_speed(500, buf);
    assert(buf[..] == "0.5x");
    kometa_tv_ui::hud_format_speed(1000, buf);
    assert(buf[..] == "1.0x");
    kometa_tv_ui::hud_format_speed(1250, buf);
    assert(buf[..] == "1.25x");
    kometa_tv_ui::hud_format_speed(1500, buf);
    assert(buf[..] == "1.5x");
    kometa_tv_ui::hud_format_speed(2000, buf);
    assert(buf[..] == "2.0x");
    kometa_tv_ui::hud_format_speed(1050, buf);
    assert(buf[..] == "1.05x");
    kometa_tv_ui::hud_format_speed(0, buf);
    assert(buf[..] == "0.0x");

    var st = kometa_tv_ui::HudState { .. };
    kometa_tv_ui::hud_set_osd(st, "Speed: 1.5x", 1_000_000);
    assert(st.osd_len == 11);
    assert(st.osd_expire_us == 2_300_000);
    assert(st.osd_text[0..11] == "Speed: 1.5x");

    // Long UTF-8 OSD text snaps cleanly without splitting multi-byte scalars.
    var long_utf8: u8[>..] = [];
    for _ in 30 {
        long_utf8.append("Фб"); // 4 bytes per pair -> 120 bytes
    }
    kometa_tv_ui::hud_set_osd(st, long_utf8[..], 2_000_000, 500_000);
    assert(st.osd_len > 90 && st.osd_len <= 96);
    assert(st.osd_len % 2 == 0);
    assert(st.osd_expire_us == 2_500_000);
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
    assert(dl.cmds.len > 15 && dl.cmds.len < 130);
    assert(dl.cmds[0].kind == raven::CMD_RECT && dl.cmds[0].rgba == kometa_tv_ui::HUD_COL_BACKDROP);
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 1);
    assert(count_cmd_kind(dl, raven::CMD_SHADOW) == 0);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 0);
    assert(count_cmd_kind(dl, raven::CMD_CIRCLE) == 2); // seek rest knob + volume knob
    assert(has_text_slice(dl, "sample_av.mp4"));
    assert(has_text_slice(dl, "H.264 640x360 | 48kHz"));
    assert(has_text_slice(dl, "85%"));
    assert(has_text_slice(dl, "00:30 / 02:00"));

    // Letterboxed video emits 1px hairline video frame; paused + hovered seek emits tooltip without medallion shadow.
    let p_lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 640, 480);
    st.paused = true;
    st.pointer_in = true;
    st.hover_action = kometa_tv_ui::HudHitAction.SeekRatio;
    st.hover_x = p_lay.track_x + p_lay.track_w * 0.5;
    kometa_tv_ui::hud_render(dl, 7, icons, p_lay, st, info, 0, 0, 1, "clip.mp4");
    assert(has_outline_rgba(dl, kometa_tv_ui::HUD_COL_VIDEO_FRAME, 900.0));
    assert(count_cmd_kind(dl, raven::CMD_SHADOW) == 1); // seek tooltip only (no center medallion)
    assert(!has_outline_rgba(dl, kometa_tv_ui::HUD_COL_BAR_BORDER, 200.0));
    assert(has_text_slice(dl, "01:00"));

    // Hidden HUD skips bar, glass, circle, and text commands.
    st.paused = false;
    st.pointer_in = false;
    st.now_us = 5_000_000;
    kometa_tv_ui::hud_render(dl, 0, icons, lay, st, info, 0, 0, 1);
    assert(dl.cmds.len == 1);
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 0);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 0);

    // Playlist counter and custom speed pill appear when HUD is visible.
    st.now_us = 200;
    st.playlist_idx = 1;
    st.playlist_count = 4;
    st.speed_milli = 1500;
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 1, "sample_av.mp4");
    assert(has_text_slice(dl, "2/4"));
    assert(has_text_slice(dl, "1.5x"));

    // Hidden HUD still renders subtitles (when enabled), active OSD toast, and stats overlay.
    st.now_us = 5_000_000;
    assert(!kometa_tv_ui::hud_is_visible(st));
    kometa_tv_ui::hud_set_osd(st, "Loop: On", 5_000_000, 1_300_000);
    st.sub_enabled = true;
    st.show_stats = true;
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 1, "sample_av.mp4", "Hello world\nSecond line");
    assert(has_text_slice(dl, "Hello world"));
    assert(has_text_slice(dl, "Second line"));
    assert(has_text_slice(dl, "Loop: On"));
    assert(has_text_slice(dl, "Stream Stats"));
    assert(has_text_slice(dl, "Video: H.264 640x360"));
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 2); // OSD toast + stats card (no top/bottom HUD glass)

    // Help overlay renders even when HUD is hidden.
    st.show_stats = false;
    st.now_us = 6_300_001;
    st.show_help = true;
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 1, "sample_av.mp4", "");
    assert(has_text_slice(dl, "Monitor Shortcuts (F1 / H)"));
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 1);

    // Subtitles disabled and expired OSD are omitted while HUD remains hidden.
    st.show_help = false;
    st.sub_enabled = false;
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 1, "sample_av.mp4", "Hidden line");
    assert(!has_text_slice(dl, "Hidden line"));
    assert(!has_text_slice(dl, "Loop: On"));
    assert(!has_text_slice(dl, "Stream Stats"));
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
    gpu_icons.replay = 41;
    gpu_icons.prev = 43;
    gpu_icons.next = 44;
    gpu_icons.loop_icon = 45;
    gpu_icons.subs = 46;
    kometa_tv_ui::hud_draw_icon(dl, gpu_icons, kometa_tv_ui::HudIconKind.Play, 0.0, 0.0, 20.0, 0xFFFFFFFF);
    kometa_tv_ui::hud_draw_icon(dl, gpu_icons, kometa_tv_ui::HudIconKind.Replay, 10.0, 0.0, 20.0, 0xFFFFFFFF);
    kometa_tv_ui::hud_draw_icon(dl, gpu_icons, kometa_tv_ui::HudIconKind.Prev, 20.0, 0.0, 20.0, 0xFFFFFFFF);
    kometa_tv_ui::hud_draw_icon(dl, gpu_icons, kometa_tv_ui::HudIconKind.Next, 40.0, 0.0, 20.0, 0xFFFFFFFF);
    kometa_tv_ui::hud_draw_icon(dl, gpu_icons, kometa_tv_ui::HudIconKind.Loop, 60.0, 0.0, 20.0, 0xFFFFFFFF);
    kometa_tv_ui::hud_draw_icon(dl, gpu_icons, kometa_tv_ui::HudIconKind.Subs, 80.0, 0.0, 20.0, 0xFFFFFFFF);
    assert(dl.cmds.len == 6 && count_cmd_kind(dl, raven::CMD_IMAGE) == 6 && dl.cmds[0].resource_id == 42 && dl.cmds[1].resource_id == 41 && dl.cmds[5].resource_id == 46);

    raven::dl_clear(dl);
    kometa_tv_ui::draw_icon_fallback(dl, kometa_tv_ui::HudIconKind.Replay, 0.0, 0.0, 20.0, 0xFFFFFFFF);
    kometa_tv_ui::draw_icon_fallback(dl, kometa_tv_ui::HudIconKind.Prev, 0.0, 0.0, 20.0, 0xFFFFFFFF);
    kometa_tv_ui::draw_icon_fallback(dl, kometa_tv_ui::HudIconKind.Next, 20.0, 0.0, 20.0, 0xFFFFFFFF);
    kometa_tv_ui::draw_icon_fallback(dl, kometa_tv_ui::HudIconKind.Loop, 40.0, 0.0, 20.0, 0xFFFFFFFF);
    kometa_tv_ui::draw_icon_fallback(dl, kometa_tv_ui::HudIconKind.Subs, 60.0, 0.0, 20.0, 0xFFFFFFFF);
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 0 && dl.cmds.len >= 12);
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

    // Frame-0 video error (tex_id == 0) keeps HUD visible and renders error pill.
    assert(kometa_tv_ui::hud_is_visible(st));
    kometa_tv_ui::hud_render(dl, 0, icons, lay, st, info, 0, 0, 1, "broken.mp4");
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 0);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 1);
    assert(has_centered_error_outline(dl, lay));
    assert(has_text_slice(dl, "Video stream unavailable"));
    assert(has_accent_text(dl, "Audio only - Seek or check stream"));
    assert(has_accent_text(dl, "VIDEO ERR: Corrupt"));

    // Mid-stream video error (tex_id != 0) keeps last frame and shows error status without blocking card.
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 1, "broken.mp4");
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 1);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 0);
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
    assert(icons.play != 0 && icons.pause != 0 && icons.replay != 0 && icons.vol_on != 0 && icons.vol_mute != 0);
    assert(icons.prev != 0 && icons.next != 0 && icons.step_back != 0 && icons.step_fwd != 0);
    assert(icons.loop_icon != 0 && icons.subs != 0 && icons.scope != 0 && icons.open != 0 && icons.brand_mark != 0);
    assert(icons.fs_enter != 0 && icons.fs_exit != 0 && icons.win_close != 0);
    let iw, ih, iok = raven::texture_size(icons.play);
    assert(iok && iw == kometa_tv_ui::ICON_TEX_SIZE && ih == kometa_tv_ui::ICON_TEX_SIZE);
    let bmw, bmh, bmok = raven::texture_size(icons.brand_mark);
    assert(bmok && bmw == 64 && bmh == 64);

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
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 11);
    assert(raven::submit_display_list(win, dl) == raven::GfxError.Ok);
    assert(raven::gfx_draw_frame());

    let wide_lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1280, 720);
    st.win_w = 1280.0;
    st.win_h = 720.0;
    kometa_tv_ui::hud_render(dl, 0, icons, wide_lay, st, info, f_ui, f_bold, f_mono, "wide_clip.mp4");
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 13);
}

fn has_rect_rgba(dl: const raven::DisplayList&, rgba: u32) -> bool {
    for i in dl.cmds.len {
        let cmd = dl.cmds[i];
        if cmd.kind == raven::CMD_RECT && cmd.rgba == rgba {
            return true;
        }
    }
    return false;
}

fn count_rect_rgba(dl: const raven::DisplayList&, rgba: u32) -> i64 {
    var cnt: i64 = 0;
    for i in dl.cmds.len {
        let cmd = dl.cmds[i];
        if cmd.kind == raven::CMD_RECT && cmd.rgba == rgba {
            cnt += 1;
        }
    }
    return cnt;
}

fn find_rect_rgba(dl: const raven::DisplayList&, rgba: u32) -> raven::DisplayCmd, bool {
    for i in dl.cmds.len {
        let cmd = dl.cmds[i];
        if cmd.kind == raven::CMD_RECT && cmd.rgba == rgba {
            return cmd, true;
        }
    }
    return raven::DisplayCmd { .. }, false;
}

fn test_empty_state_and_drop_overlay() {
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    let eicons = kometa_tv_ui::HudIcons { .. };

    kometa_tv_ui::hud_draw_empty_state(dl, eicons, 1280.0, 720.0, 0, 0, 0, false);
    assert(dl.cmds[0].kind == raven::CMD_RECT && dl.cmds[0].rgba == kometa_tv_ui::HUD_COL_BACKDROP);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 0);
    assert(count_cmd_kind(dl, raven::CMD_SHADOW) == 0);
    assert(has_text_slice(dl, "Kometa TV"));
    assert(has_text_slice(dl, "Open File (Ctrl+O)"));
    assert(has_text_slice(dl, "Paste (Ctrl+V)"));
    assert(has_text_slice(dl, "Shortcuts (F1)"));
    assert(!has_outline_rgba(dl, kometa_tv_ui::HUD_COL_DROP_BORDER, 100.0));

    let el = kometa_tv_ui::hud_compute_empty_layout(1280.0, 720.0);
    assert(kometa_tv_ui::hud_empty_hit_test(el, el.open_x + 8.0, el.open_y + 8.0) == kometa_tv_ui::EmptyHitAction.OpenFile);
    assert(kometa_tv_ui::hud_empty_hit_test(el, el.paste_x + 8.0, el.paste_y + 8.0) == kometa_tv_ui::EmptyHitAction.PasteClipboard);
    assert(kometa_tv_ui::hud_empty_hit_test(el, el.help_x + 8.0, el.help_y + 8.0) == kometa_tv_ui::EmptyHitAction.ToggleHelp);
    assert(kometa_tv_ui::hud_empty_hit_test(el, 5.0, 5.0) == kometa_tv_ui::EmptyHitAction.None);

    // Standby top bar reports No Signal rather than VIDEO | No Audio.
    var empty_info = kometa_av::AvMediaInfo { .. };
    var est = kometa_tv_ui::HudState { .. };
    est.win_w = 1280.0;
    est.win_h = 720.0;
    let elay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 0, 0);
    kometa_tv_ui::hud_draw_top_bar(dl, eicons, elay, est, empty_info, 0, 0, "Kometa TV");
    assert(has_text_slice(dl, "No Signal"));
    assert(!has_text_slice(dl, "VIDEO | No Audio"));

    kometa_tv_ui::hud_draw_empty_state(dl, eicons, 1280.0, 720.0, 0, 0, 0, true);
    assert(has_text_slice(dl, "Kometa TV"));
    assert(has_rect_rgba(dl, kometa_tv_ui::HUD_COL_DROP_TINT));
    assert(has_outline_rgba(dl, kometa_tv_ui::HUD_COL_DROP_BORDER, 1200.0));
    assert(has_outline_rgba(dl, kometa_tv_ui::HUD_COL_DROP_GLOW, 1200.0));

    kometa_tv_ui::hud_draw_empty_state(dl, eicons, 0.0, 0.0, 0, 0, 0, true);
    assert(dl.cmds.len == 0);
    kometa_tv_ui::hud_draw_empty_state(dl, eicons, 100.0, 60.0, 0, 0, 0, true);
    assert(dl.cmds.len == 1);

    // Drop border overlay also draws over video frames in hud_render even when HUD is hidden.
    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1280, 720);
    var st = kometa_tv_ui::HudState { .. };
    st.win_w = 1280.0;
    st.win_h = 720.0;
    st.last_activity_us = 100;
    st.now_us = 5_000_000;
    st.drop_active = true;
    var info = kometa_av::AvMediaInfo { .. };
    info.video_codec = kometa_tv::VideoCodec.H264;
    info.width = 1280;
    info.height = 720;
    info.duration_us = 120_000_000;
    info.has_video = true;

    let icons = kometa_tv_ui::HudIcons { .. };
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 0, "clip.mp4");
    assert(has_rect_rgba(dl, kometa_tv_ui::HUD_COL_DROP_TINT));
    assert(has_outline_rgba(dl, kometa_tv_ui::HUD_COL_DROP_BORDER, 1200.0));
}

fn test_ab_loop_and_top_badges_and_help() {
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    let icons = kometa_tv_ui::HudIcons { .. };
    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1280, 720);

    var st = kometa_tv_ui::HudState { .. };
    st.win_w = 1280.0;
    st.win_h = 720.0;
    st.paused = true;
    st.pos_us = 15_000_000;
    st.duration_us = 120_000_000;
    st.ab_a_us = 30_000_000;
    st.ab_b_us = 90_000_000;
    st.topmost = true;
    st.rotation_deg = 90;
    st.zoom_mode = 0;

    var info = kometa_av::AvMediaInfo { .. };
    info.video_codec = kometa_tv::VideoCodec.Av1;
    info.width = 1280;
    info.height = 720;
    info.duration_us = 120_000_000;
    info.has_video = true;

    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 0, "ab_clip.mp4");
    assert(count_rect_rgba(dl, kometa_tv_ui::HUD_COL_AB_SEG) == 1);
    assert(count_rect_rgba(dl, kometa_tv_ui::HUD_COL_AB_MARK) == 2);
    let seg_cmd, seg_ok = find_rect_rgba(dl, kometa_tv_ui::HUD_COL_AB_SEG);
    assert(seg_ok);
    assert(near_f32(seg_cmd.x, lay.track_x + lay.track_w * 0.25, 0.5));
    assert(near_f32(seg_cmd.w, lay.track_w * 0.50, 0.5));
    assert(has_text_slice(dl, "PIN"));
    assert(has_text_slice(dl, "90deg"));

    // Only A set emits single tick marker without segment highlight; Fill zoom badge renders cleanly.
    st.ab_b_us = -1;
    st.topmost = false;
    st.rotation_deg = 0;
    st.zoom_mode = 1;
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 0, "ab_clip.mp4");
    assert(count_rect_rgba(dl, kometa_tv_ui::HUD_COL_AB_SEG) == 0);
    assert(count_rect_rgba(dl, kometa_tv_ui::HUD_COL_AB_MARK) == 1);
    assert(!has_text_slice(dl, "PIN"));
    assert(has_text_slice(dl, "Fill"));

    // Combined rotation + 1:1 zoom badge.
    st.rotation_deg = 270;
    st.zoom_mode = 2;
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 0, "ab_clip.mp4");
    assert(has_text_slice(dl, "270deg | 1:1"));

    // Zero duration suppresses A-B markers.
    st.duration_us = 0;
    info.duration_us = 0;
    st.ab_b_us = 90_000_000;
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 0, "ab_clip.mp4");
    assert(count_rect_rgba(dl, kometa_tv_ui::HUD_COL_AB_SEG) == 0);
    assert(count_rect_rgba(dl, kometa_tv_ui::HUD_COL_AB_MARK) == 0);

    // Help overlay includes grouped shortcut sections and clickable close button.
    st.paused = false;
    st.now_us = 10_000_000;
    st.show_help = true;
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 0, "ab_clip.mp4");
    assert(has_text_slice(dl, "Monitor Shortcuts (F1 / H)"));
    assert(has_text_slice(dl, "PLAYBACK"));
    assert(has_text_slice(dl, "MEDIA & WINDOW"));
    assert(has_text_slice(dl, "SIGNAL ANALYZER"));
    assert(has_text_slice(dl, "Ctrl+O / Ctrl+V Open / Paste path"));
    assert(has_text_slice(dl, "F2 / F5         Dock / Scope mode"));
    let hcx, hcy, _, _ = kometa_tv_ui::hud_help_close_rect(st);
    assert(kometa_tv_ui::hud_help_close_hit(st, hcx + 4.0, hcy + 4.0));
    assert(!kometa_tv_ui::hud_help_close_hit(st, 10.0, 10.0));
}

fn test_scopes_ui_modes_and_layout() {
    var ov = kometa_tv_ui::BitstreamOverlayMode.Off;
    assert(kometa_tv_ui::scopes_overlay_to_i32(ov) == 0);
    assert(kometa_tv_ui::scopes_overlay_badge(0) == "");
    ov = kometa_tv_ui::scopes_cycle_overlay(ov);
    assert(ov == kometa_tv_ui::BitstreamOverlayMode.MvVectors);
    assert(kometa_tv_ui::scopes_overlay_badge(kometa_tv_ui::scopes_overlay_to_i32(ov)) == "F3 MV");
    ov = kometa_tv_ui::scopes_cycle_overlay(ov);
    assert(ov == kometa_tv_ui::BitstreamOverlayMode.QpHeatmap);
    assert(kometa_tv_ui::scopes_overlay_badge(kometa_tv_ui::scopes_overlay_to_i32(ov)) == "F3 QP");
    ov = kometa_tv_ui::scopes_cycle_overlay(ov);
    assert(ov == kometa_tv_ui::BitstreamOverlayMode.BlockModeGrid);
    assert(kometa_tv_ui::scopes_overlay_badge(kometa_tv_ui::scopes_overlay_to_i32(ov)) == "F3 BLK");
    ov = kometa_tv_ui::scopes_cycle_overlay(ov);
    assert(ov == kometa_tv_ui::BitstreamOverlayMode.Off);

    var dm = kometa_tv_ui::ScopeDockMode.Waveform;
    assert(kometa_tv_ui::scopes_dock_mode_label(dm) == "Waveform");
    dm = kometa_tv_ui::scopes_cycle_dock_mode(dm);
    assert(dm == kometa_tv_ui::ScopeDockMode.RgbParade && kometa_tv_ui::scopes_dock_mode_label(dm) == "RGB Parade");
    dm = kometa_tv_ui::scopes_cycle_dock_mode(dm);
    assert(dm == kometa_tv_ui::ScopeDockMode.Vectorscope && kometa_tv_ui::scopes_dock_mode_label(dm) == "Vectorscope");
    dm = kometa_tv_ui::scopes_cycle_dock_mode(dm);
    assert(dm == kometa_tv_ui::ScopeDockMode.All && kometa_tv_ui::scopes_dock_mode_label(dm) == "All 3");
    dm = kometa_tv_ui::scopes_cycle_dock_mode(dm);
    assert(dm == kometa_tv_ui::ScopeDockMode.Waveform);

    var cm = kometa_av::ScopeViewMode.Normal;
    assert(kometa_tv_ui::scopes_channel_badge(0) == "");
    cm = kometa_tv_ui::scopes_cycle_channel(cm);
    assert(cm == kometa_av::ScopeViewMode.LumaY && kometa_tv_ui::scopes_channel_badge(1) == "F4 Y");
    cm = kometa_tv_ui::scopes_cycle_channel(cm);
    assert(cm == kometa_av::ScopeViewMode.ChromaCb && kometa_tv_ui::scopes_channel_badge(2) == "F4 Cb");
    cm = kometa_tv_ui::scopes_cycle_channel(cm);
    assert(cm == kometa_av::ScopeViewMode.ChromaCr && kometa_tv_ui::scopes_channel_badge(3) == "F4 Cr");
    cm = kometa_tv_ui::scopes_cycle_channel(cm);
    assert(cm == kometa_av::ScopeViewMode.FalseColor && kometa_tv_ui::scopes_channel_badge(4) == "F4 FC");
    cm = kometa_tv_ui::scopes_cycle_channel(cm);
    assert(cm == kometa_av::ScopeViewMode.Alpha && kometa_tv_ui::scopes_channel_badge(5) == "F4 A");
    cm = kometa_tv_ui::scopes_cycle_channel(cm);
    assert(cm == kometa_av::ScopeViewMode.Normal);

    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1280, 720);
    let dlay = kometa_tv_ui::scopes_compute_dock_layout(1280.0, 720.0, lay, true);
    assert(dlay.visible);
    assert(near_f32(dlay.dock_x + dlay.dock_w, 1280.0));
    assert(near_f32(dlay.dock_y, lay.top_y + lay.top_h));
    assert(near_f32(dlay.dock_y + dlay.dock_h, lay.bar_y));
    assert(near_f32(dlay.scope_y + dlay.scope_h, dlay.codec_y));
    assert(near_f32(dlay.codec_y + dlay.codec_h, dlay.audio_y));
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.close_x + 4.0, dlay.close_y + 4.0) == kometa_tv_ui::ScopeHitAction.CloseDock);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.stab_x + dlay.stab_w * 0.125, dlay.stab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetScopeWave);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.stab_x + dlay.stab_w * 0.375, dlay.stab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetScopeParade);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.stab_x + dlay.stab_w * 0.625, dlay.stab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetScopeVec);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.stab_x + dlay.stab_w * 0.875, dlay.stab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetScopeAll);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.otab_x + dlay.otab_w * 0.125, dlay.otab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetOverlayOff);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.otab_x + dlay.otab_w * 0.375, dlay.otab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetOverlayMv);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.otab_x + dlay.otab_w * 0.625, dlay.otab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetOverlayQp);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.otab_x + dlay.otab_w * 0.875, dlay.otab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetOverlayBlk);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.ctab_x + dlay.ctab_w * 0.10, dlay.ctab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetChanNormal);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.ctab_x + dlay.ctab_w * 0.30, dlay.ctab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetChanY);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.ctab_x + dlay.ctab_w * 0.50, dlay.ctab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetChanCb);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.ctab_x + dlay.ctab_w * 0.70, dlay.ctab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetChanCr);
    assert(kometa_tv_ui::scopes_hit_test(dlay, dlay.ctab_x + dlay.ctab_w * 0.90, dlay.ctab_y + 6.0) == kometa_tv_ui::ScopeHitAction.SetChanFc);
    assert(kometa_tv_ui::scopes_hit_test(dlay, 10.0, 10.0) == kometa_tv_ui::ScopeHitAction.None);

    let tiny_d = kometa_tv_ui::scopes_compute_dock_layout(300.0, 220.0, lay, false);
    assert(!tiny_d.visible);
}

fn test_scopes_ui_dock_and_overlay_render() {
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    let icons = kometa_tv_ui::HudIcons { .. };
    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 640, 360);

    var st = kometa_tv_ui::HudState { .. };
    st.win_w = 1280.0;
    st.win_h = 720.0;
    st.paused = true;
    st.has_audio = true;
    st.duration_us = 60_000_000;
    st.analyzer_open = true;
    st.overlay_mode = 1;
    st.channel_mode = 4;
    st.scope_mode = 3;

    var info = kometa_av::AvMediaInfo { .. };
    info.video_codec = kometa_tv::VideoCodec.H264;
    info.width = 640;
    info.height = 360;
    info.sample_rate = 48_000;
    info.channels = 2;
    info.has_video = true;
    info.has_audio = true;

    var cells: kometa_video::BlockOverlayCell[4] = [
        kometa_video::BlockOverlayCell { mode: kometa_video::TELEM_MODE_INTRA, qp: 20, mv_x: 0, mv_y: 0 },
        kometa_video::BlockOverlayCell { mode: kometa_video::TELEM_MODE_INTER, qp: 24, mv_x: 16, mv_y: -8 },
        kometa_video::BlockOverlayCell { mode: kometa_video::TELEM_MODE_SKIP, qp: 28, mv_x: 0, mv_y: 0 },
        kometa_video::BlockOverlayCell { mode: kometa_video::TELEM_MODE_INTER, qp: 32, mv_x: -12, mv_y: 20 },
    ];
    var hist = kometa_video::BitrateHistory { .. };
    kometa_video::bitrate_history_push(hist, 4096, 33_333, kometa_video::CodecFrameType.Intra, 20);
    kometa_video::bitrate_history_push(hist, 2048, 33_333, kometa_video::CodecFrameType.Inter, 26);

    let codec_snap = kometa_tv_ui::scopes_codec_from_parts(
        true, kometa_tv::VideoCodec.H264, kometa_video::CodecFrameType.Inter,
        2048, 20, 26, 32, 1, 2, 1, 2, 2, 16, hist,
    );
    var aa = kometa_av::AudioAnalyzer { .. };
    kometa_av::audio_analyzer_init(aa, 48000, 2);
    aa.bands[4] = 0.75;
    aa.peaks[4] = 0.90;
    aa.corr_lr = 0.94;
    let audio_snap = kometa_tv_ui::scopes_audio_from_analyzer(aa, true);

    let dtex = kometa_tv_ui::ScopeDockTextures {
        wave_tex:   11,
        parade_tex: 12,
        vec_tex:    13,
        wave_w:     256,
        wave_h:     144,
        parade_w:   256,
        parade_h:   144,
        vec_w:      192,
        vec_h:      192,
    };
    let luma = kometa_av::FrameLumaStats {
        min_ire:       5,
        max_ire:       96,
        mean_ire:      48,
        clip_low_pct:  1,
        clip_high_pct: 2,
        ..
    };

    kometa_tv_ui::hud_render_with_analyzer(
        dl, 7, icons, lay, st, info, 0, 0, 0, "probe.mp4", "",
        cells[..], 32, 32, dtex, luma, codec_snap, audio_snap,
    );
    assert(!has_text_slice(dl, "F2 ANLZ"));
    assert(!has_text_slice(dl, "F3 MV"));
    assert(!has_text_slice(dl, "F4 FC"));
    assert(has_text_slice(dl, "Signal Scopes"));
    assert(has_text_slice(dl, "Parade"));
    assert(has_text_slice(dl, "Bitstream & Channel"));
    assert(has_text_slice(dl, "Audio DSP"));
    assert(count_cmd_kind(dl, raven::CMD_PUSH_CLIP) == 1);
    assert(count_cmd_kind(dl, raven::CMD_LINE) >= 2);
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 4); // 1 video quad + 3 scope textures

    // Closed inspector surfaces active F3/F4 state tags in the top bar without duplicating F2 ANLZ.
    st.analyzer_open = false;
    kometa_tv_ui::hud_render_with_analyzer(
        dl, 7, icons, lay, st, info, 0, 0, 0, "probe.mp4", "",
        cells[..], 32, 32, dtex, luma, codec_snap, audio_snap,
    );
    assert(!has_text_slice(dl, "F2 ANLZ"));
    assert(has_text_slice(dl, "F3 MV"));
    assert(has_text_slice(dl, "F4 FC"));
    st.analyzer_open = true;

    // QP Heatmap and Block Mode Grid overlays emit grid lines + cell rects cleanly even rotated 90deg.
    st.overlay_mode = 2;
    st.rotation_deg = 90;
    st.scope_mode = 0;
    kometa_tv_ui::hud_render_with_analyzer(
        dl, 7, icons, lay, st, info, 0, 0, 0, "probe.mp4", "",
        cells[..], 32, 32, dtex, luma, codec_snap, audio_snap,
    );
    assert(has_text_slice(dl, "Wave"));
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 2); // 1 video quad + 1 waveform texture
    assert(count_cmd_kind(dl, raven::CMD_LINE) >= 2);

    st.analyzer_open = false;
    kometa_tv_ui::hud_render_with_analyzer(
        dl, 7, icons, lay, st, info, 0, 0, 0, "probe.mp4", "",
        cells[..], 32, 32, dtex, luma, codec_snap, audio_snap,
    );
    assert(has_text_slice(dl, "F3 QP"));

    st.overlay_mode = 3;
    kometa_tv_ui::hud_render_with_analyzer(
        dl, 7, icons, lay, st, info, 0, 0, 0, "probe.mp4", "",
        cells[..], 32, 32, dtex, luma, codec_snap, audio_snap,
    );
    assert(has_text_slice(dl, "F3 BLK"));
}

fn test_chapter_ticks_render() {
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    let icons = kometa_tv_ui::HudIcons { .. };
    let lay = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1280, 720);
    var st = kometa_tv_ui::HudState { .. };
    st.win_w = 1280.0;
    st.win_h = 720.0;
    st.duration_us = 100_000_000;
    st.pos_us = 20_000_000;
    st.last_activity_us = 1_000_000;
    st.now_us = 1_100_000;
    st.chapter_count = 3;
    st.chapter_ratios[0] = 0.0;
    st.chapter_ratios[1] = 0.25;
    st.chapter_ratios[2] = 0.75;
    var info = kometa_av::AvMediaInfo { .. };
    info.duration_us = 100_000_000;
    kometa_tv_ui::hud_render(dl, 7, icons, lay, st, info, 0, 0, 0, "chap.mkv");
    assert(count_rect_rgba(dl, 0xFFFFFF58) == 2);
}

fn main() {
    test_layout_aspect_and_bounds();
    test_layout_letterbox_bounds();
    test_layout_extra_controls();
    test_visibility_timeout();
    test_hit_testing();
    test_formatting();
    test_render_display_list();
    test_top_bar_truncation_and_icons();
    test_render_video_error_ui();
    test_empty_state_and_drop_overlay();
    test_ab_loop_and_top_badges_and_help();
    test_scopes_ui_modes_and_layout();
    test_scopes_ui_dock_and_overlay_render();
    test_headless_null_backend_sdf_icons();
    test_chapter_ticks_render();
    print("hud tests ok\n");
}
