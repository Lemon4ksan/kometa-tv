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
    assert(lay.bar_x >= 0.0 && lay.bar_y >= 0.0 && lay.bar_w >= 0.0 && lay.bar_h >= 0.0);
    assert(lay.track_x >= 0.0 && lay.track_y >= 0.0 && lay.track_w >= 0.0 && lay.track_h >= 0.0);
    assert(lay.play_x >= 0.0 && lay.play_y >= 0.0 && lay.play_w >= 0.0 && lay.play_h >= 0.0);
    assert(lay.mute_x >= 0.0 && lay.mute_y >= 0.0 && lay.mute_w >= 0.0 && lay.mute_h >= 0.0);
    assert(lay.fs_x >= 0.0 && lay.fs_y >= 0.0 && lay.fs_w >= 0.0 && lay.fs_h >= 0.0);
}

fn test_layout_aspect_and_bounds() {
    let hd = kometa_tv_ui::hud_compute_layout(1280.0, 720.0, 1920, 1080);
    assert_layout_non_negative(hd);
    assert(near_f32(hd.video_x, 0.0) && near_f32(hd.video_y, 0.0));
    assert(near_f32(hd.video_w, 1280.0) && near_f32(hd.video_h, 720.0));
    assert(near_f32(hd.bar_x, 16.0) && near_f32(hd.bar_w, 1248.0) && near_f32(hd.bar_h, 68.0));
    assert(near_f32(hd.bar_y, 636.0));
    assert(hd.track_x >= hd.bar_x && hd.track_x + hd.track_w <= hd.bar_x + hd.bar_w);
    assert(hd.play_y >= hd.track_y + hd.track_h);
    assert(hd.play_x + hd.play_w < hd.mute_x && hd.mute_x + hd.mute_w < hd.fs_x);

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

    let act_fs, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.fs_x + 8.0, lay.fs_y + 8.0);
    assert(act_fs == kometa_tv_ui::HudHitAction.ToggleFullscreen);

    let act_bar, _ = kometa_tv_ui::hud_hit_test(lay, true, lay.mute_x + lay.mute_w + 40.0, lay.play_y + 8.0);
    assert(act_bar == kometa_tv_ui::HudHitAction.None);

    let act_canvas, _ = kometa_tv_ui::hud_hit_test(lay, true, 640.0, 200.0);
    assert(act_canvas == kometa_tv_ui::HudHitAction.CanvasBlank);

    let act_hidden, _ = kometa_tv_ui::hud_hit_test(lay, false, lay.play_x + 8.0, lay.play_y + 8.0);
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
}

fn count_cmd_kind(dl: const raven::DisplayList&, kind: u32) -> i64 {
    var cnt: i64 = 0;
    for i in dl.cmds.len {
        if dl.cmds[i].kind == kind { cnt += 1; }
    }
    return cnt;
}

fn test_render_display_list() {
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);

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

    kometa_tv_ui::hud_render(dl, 7, lay, st, info, 0, 1);
    assert(dl.cmds.len > 10 && dl.cmds.len < 64);
    assert(dl.cmds[0].kind == raven::CMD_RECT && dl.cmds[0].rgba == 0x11111BFF);
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 1);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 1);
    assert(count_cmd_kind(dl, raven::CMD_CIRCLE) == 1);
    assert(count_cmd_kind(dl, raven::CMD_TEXT) == 5);
    assert(dl.text_buf.len > 0);

    // Hidden HUD skips bar, glass, circle, and text commands.
    st.now_us = 5_000_000;
    kometa_tv_ui::hud_render(dl, 0, lay, st, info, 0, 1);
    assert(dl.cmds.len == 1);
    assert(count_cmd_kind(dl, raven::CMD_IMAGE) == 0);
    assert(count_cmd_kind(dl, raven::CMD_GLASS) == 0);
}

fn main() {
    test_layout_aspect_and_bounds();
    test_visibility_timeout();
    test_hit_testing();
    test_formatting();
    test_render_display_list();
    print("hud tests ok\n");
}
