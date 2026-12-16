// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av prefs tests ok

import std;
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.1.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import av from "../av";

fn approx_eq(a: f32, b: f32, eps: f32 = 0.01) -> bool {
    let d = a - b;
    return d >= -eps && d <= eps;
}

fn test_ab_loop() {
    var st = kometa_av::AbLoopState { .. };
    assert(st.a_us == -1 && st.b_us == -1 && !st.active);
    let tgt0, wrap0 = kometa_av::ab_loop_should_wrap(st, 5_000_000);
    assert(!wrap0 && tgt0 == 0);

    // Cycle 1: set A.
    kometa_av::ab_loop_cycle(st, 2_000_000);
    assert(st.a_us == 2_000_000 && st.b_us == -1 && !st.active);
    let _, wrap1 = kometa_av::ab_loop_should_wrap(st, 10_000_000);
    assert(!wrap1);

    // Cycle 2: set B > A -> active.
    kometa_av::ab_loop_cycle(st, 5_000_000);
    assert(st.a_us == 2_000_000 && st.b_us == 5_000_000 && st.active);
    let _, wrap_before = kometa_av::ab_loop_should_wrap(st, 4_999_999);
    assert(!wrap_before);
    let tgt_at, wrap_at = kometa_av::ab_loop_should_wrap(st, 5_000_000);
    assert(wrap_at && tgt_at == 2_000_000);
    let tgt_past, wrap_past = kometa_av::ab_loop_should_wrap(st, 6_000_000);
    assert(wrap_past && tgt_past == 2_000_000);

    // Cycle 3: reset.
    kometa_av::ab_loop_cycle(st, 3_000_000);
    assert(st.a_us == -1 && st.b_us == -1 && !st.active);

    // Setting B earlier than A swaps endpoints cleanly.
    kometa_av::ab_loop_cycle(st, 8_000_000);
    kometa_av::ab_loop_cycle(st, 3_000_000);
    assert(st.a_us == 3_000_000 && st.b_us == 8_000_000 && st.active);
    let tgt_sw, wrap_sw = kometa_av::ab_loop_should_wrap(st, 8_500_000);
    assert(wrap_sw && tgt_sw == 3_000_000);

    // Same-point cycle clears instead of creating a zero-width loop.
    kometa_av::ab_loop_clear(st);
    kometa_av::ab_loop_cycle(st, 4_000_000);
    kometa_av::ab_loop_cycle(st, 4_000_000);
    assert(st.a_us == -1 && st.b_us == -1 && !st.active);

    // Negative position clamps to 0.
    kometa_av::ab_loop_cycle(st, -500);
    assert(st.a_us == 0 && !st.active);
}

fn test_view_transform_cycles_and_dims() {
    var vt = kometa_av::VideoViewTransform { .. };
    assert(vt.rotation_deg == 0);
    assert(vt.zoom_mode == kometa_av::VideoZoomMode.Fit);
    assert(vt.aspect_override == kometa_av::VideoAspectOverride.Auto);

    // Rotation cycle 0 -> 90 -> 180 -> 270 -> 0 and reverse.
    kometa_av::view_rotate_90(vt);
    assert(vt.rotation_deg == 90);
    kometa_av::view_rotate_90(vt);
    assert(vt.rotation_deg == 180);
    kometa_av::view_rotate_90(vt);
    assert(vt.rotation_deg == 270);
    kometa_av::view_rotate_90(vt);
    assert(vt.rotation_deg == 0);
    kometa_av::view_rotate_90(vt, -1);
    assert(vt.rotation_deg == 270);

    // Effective dims swap on 90/270.
    let w0, h0 = kometa_av::view_eff_dims(1920, 1080, 0);
    assert(w0 == 1920 && h0 == 1080);
    let w90, h90 = kometa_av::view_eff_dims(1920, 1080, 90);
    assert(w90 == 1080 && h90 == 1920);
    let w180, h180 = kometa_av::view_eff_dims(1920, 1080, 180);
    assert(w180 == 1920 && h180 == 1080);
    let w270, h270 = kometa_av::view_eff_dims(1920, 1080, 270);
    assert(w270 == 1080 && h270 == 1920);
    let wbad, hbad = kometa_av::view_eff_dims(0, 1080, 90);
    assert(wbad == 0 && hbad == 0);

    // Zoom cycle.
    kometa_av::view_cycle_zoom(vt);
    assert(vt.zoom_mode == kometa_av::VideoZoomMode.Fill);
    kometa_av::view_cycle_zoom(vt);
    assert(vt.zoom_mode == kometa_av::VideoZoomMode.OneToOne);
    kometa_av::view_cycle_zoom(vt);
    assert(vt.zoom_mode == kometa_av::VideoZoomMode.Fit);

    // Aspect cycle.
    kometa_av::view_cycle_aspect(vt);
    assert(vt.aspect_override == kometa_av::VideoAspectOverride.R16_9);
    kometa_av::view_cycle_aspect(vt);
    assert(vt.aspect_override == kometa_av::VideoAspectOverride.R4_3);
    kometa_av::view_cycle_aspect(vt);
    assert(vt.aspect_override == kometa_av::VideoAspectOverride.R21_9);
    kometa_av::view_cycle_aspect(vt);
    assert(vt.aspect_override == kometa_av::VideoAspectOverride.Auto);
}

fn test_view_fit_dest_rect() {
    var vt = kometa_av::VideoViewTransform { .. };

    // 4:3 video in 1920x1080 Fit -> pillarboxed 1440x1080 at x=240.
    let x1, y1, w1, h1 = kometa_av::view_fit_dest_rect(vt, 1920.0, 1080.0, 640, 480);
    assert(approx_eq(x1, 240.0) && approx_eq(y1, 0.0));
    assert(approx_eq(w1, 1440.0) && approx_eq(h1, 1080.0));

    // Fill -> covers 1920x1440 at y=-180.
    vt.zoom_mode = kometa_av::VideoZoomMode.Fill;
    let x2, y2, w2, h2 = kometa_av::view_fit_dest_rect(vt, 1920.0, 1080.0, 640, 480);
    assert(approx_eq(x2, 0.0) && approx_eq(y2, -180.0));
    assert(approx_eq(w2, 1920.0) && approx_eq(h2, 1440.0));

    // OneToOne -> exact pixel dims centered.
    vt.zoom_mode = kometa_av::VideoZoomMode.OneToOne;
    let x3, y3, w3, h3 = kometa_av::view_fit_dest_rect(vt, 1920.0, 1080.0, 640, 480);
    assert(approx_eq(x3, 640.0) && approx_eq(y3, 300.0));
    assert(approx_eq(w3, 640.0) && approx_eq(h3, 480.0));

    // Aspect override 16:9 in Fit stretches 640x480 to full 1920x1080.
    vt.zoom_mode = kometa_av::VideoZoomMode.Fit;
    vt.aspect_override = kometa_av::VideoAspectOverride.R16_9;
    let x4, y4, w4, h4 = kometa_av::view_fit_dest_rect(vt, 1920.0, 1080.0, 640, 480);
    assert(approx_eq(x4, 0.0) && approx_eq(y4, 0.0));
    assert(approx_eq(w4, 1920.0) && approx_eq(h4, 1080.0));

    // Rotation 90 with Auto aspect swaps 1920x1080 -> 1080x1920 in 1920x1080 canvas.
    vt.aspect_override = kometa_av::VideoAspectOverride.Auto;
    vt.rotation_deg = 90;
    let x5, y5, w5, h5 = kometa_av::view_fit_dest_rect(vt, 1920.0, 1080.0, 1920, 1080);
    assert(approx_eq(y5, 0.0) && approx_eq(h5, 1080.0));
    assert(approx_eq(w5, 607.5) && approx_eq(x5, 656.25));

    // Invalid inputs return zero rect.
    let xb, yb, wb, hb = kometa_av::view_fit_dest_rect(vt, 0.0, 1080.0, 640, 480);
    assert(xb == 0.0 && yb == 0.0 && wb == 0.0 && hb == 0.0);
}

fn push_indexed_path(out: u8[>..]&, idx: i64) {
    out.clear();
    out.append("C:\\media\\clip_");
    let d1 = ((idx / 10) % 10) as! u8;
    let d0 = (idx % 10) as! u8;
    out.push('0' + d1);
    out.push('0' + d0);
    out.append(".mp4");
}

fn test_resume_store_upsert_evict_and_roundtrip() {
    var st = kometa_av::ResumeStore { .. };
    assert(kometa_av::resume_count(st) == 0);

    // Skip positions < 3_000_000 or within 3_000_000 of duration_us.
    kometa_av::resume_upsert(st, "a.mp4", 2_999_999, 60_000_000);
    assert(kometa_av::resume_count(st) == 0);
    kometa_av::resume_upsert(st, "a.mp4", 57_000_000, 60_000_000);
    assert(kometa_av::resume_count(st) == 0);

    // Valid position inserts.
    kometa_av::resume_upsert(st, "a.mp4", 3_000_000, 60_000_000);
    assert(kometa_av::resume_count(st) == 1);
    let p_a, ok_a = kometa_av::resume_lookup(st, "a.mp4");
    assert(ok_a && p_a == 3_000_000);

    // Updating near end removes existing entry.
    kometa_av::resume_upsert(st, "a.mp4", 58_000_000, 60_000_000);
    assert(kometa_av::resume_count(st) == 0);
    let _, ok_gone = kometa_av::resume_lookup(st, "a.mp4");
    assert(!ok_gone);

    // Bounded to 64 entries with MRU eviction.
    var pbuf: u8[>..] = [];
    for i in 70 {
        push_indexed_path(pbuf, i);
        kometa_av::resume_upsert(st, pbuf[..], 10_000_000 + i * 1_000_000, 120_000_000);
    }
    assert(kometa_av::resume_count(st) == 64);

    // Oldest 6 entries (0..5) were evicted; 6..69 remain.
    push_indexed_path(pbuf, 0);
    let _, ok_0 = kometa_av::resume_lookup(st, pbuf[..]);
    assert(!ok_0);
    push_indexed_path(pbuf, 5);
    let _, ok_5 = kometa_av::resume_lookup(st, pbuf[..]);
    assert(!ok_5);
    push_indexed_path(pbuf, 6);
    let pos_6, ok_6 = kometa_av::resume_lookup(st, pbuf[..]);
    assert(ok_6 && pos_6 == 16_000_000);

    // Serialize + parse round-trip preserves entries and order.
    var serialized: u8[>..] = [];
    kometa_av::resume_serialize(st, serialized);
    assert(serialized.len > 0);

    var st2 = kometa_av::ResumeStore { .. };
    let parsed_cnt = kometa_av::resume_parse(st2, serialized[..]);
    assert(parsed_cnt == 64 && kometa_av::resume_count(st2) == 64);
    let pos_6_rt, ok_6_rt = kometa_av::resume_lookup(st2, pbuf[..]);
    assert(ok_6_rt && pos_6_rt == 16_000_000);
    assert(kometa_av::resume_entry_path(st2, 0) == pbuf[..]);

    // Malformed lines are skipped; CRLF and comments supported.
    let messy = "# comment\r\n\r\nbadline\r\nabc\tfoo.mp4\r\n9000000\tC:\\vid\\my movie.mkv\r\n";
    assert(kometa_av::resume_parse(st2, messy) == 1);
    let pos_m, ok_m = kometa_av::resume_lookup(st2, "C:\\vid\\my movie.mkv");
    assert(ok_m && pos_m == 9_000_000);
}

fn test_clipboard_path_normalization_and_lines() {
    var norm: u8[>..] = [];
    assert(kometa_av::playlist_normalize_clipboard_path(
        "  \"C:\\Users\\senya\\Desktop\\! @dvachannel !.mp4\" \r\n", norm,
    ));
    assert(norm[..] == "C:\\Users\\senya\\Desktop\\! @dvachannel !.mp4");

    assert(kometa_av::playlist_normalize_clipboard_path(
        "file:///C:/Users/senya/my%20clip%21.mp4", norm,
    ));
    assert(norm[..] == "C:\\Users\\senya\\my clip!.mp4");

    assert(kometa_av::playlist_normalize_clipboard_path(
        "file://localhost/C:/vid/test%202.mkv", norm,
    ));
    assert(norm[..] == "C:\\vid\\test 2.mkv");

    assert(!kometa_av::playlist_normalize_clipboard_path("   \"\"  ", norm));

    let multi = "\r\n  C:\\a\\first.mp4  \r\n\r\n\"C:\\b\\second file.mkv\"\n";
    var pos:  i64     = 0;
    var line: u8[>..] = [];
    assert(kometa_av::playlist_extract_next_path_line(multi, pos, line));
    assert(kometa_av::playlist_normalize_clipboard_path(line[..], norm));
    assert(norm[..] == "C:\\a\\first.mp4");
    assert(kometa_av::playlist_extract_next_path_line(multi, pos, line));
    assert(kometa_av::playlist_normalize_clipboard_path(line[..], norm));
    assert(norm[..] == "C:\\b\\second file.mkv");
    assert(!kometa_av::playlist_extract_next_path_line(multi, pos, line));
}

fn test_persisted_prefs_and_png_roundtrip() {
    var p = kometa_av::PersistedPrefs {
        volume_pct:     140,
        muted:          true,
        loop_enabled:   true,
        sub_enabled:    false,
        show_remaining: true,
        analyzer_open:  true,
        scope_mode:     9,
    };
    var txt: u8[>..] = [];
    kometa_av::prefs_serialize(p, txt);
    assert(txt.len > 0);

    var p2 = kometa_av::PersistedPrefs { .. };
    let applied = kometa_av::prefs_parse(p2, txt[..]);
    assert(applied == 7);
    assert(p2.volume_pct == 100 && p2.muted && p2.loop_enabled);
    assert(!p2.sub_enabled && p2.show_remaining && p2.analyzer_open && p2.scope_mode == 0);

    var p3 = kometa_av::PersistedPrefs { .. };
    let bad = "# comment\r\nbad\r\nvolume_pct=abc\r\nscope_mode=2\r\nloop=1\r\n";
    assert(kometa_av::prefs_parse(p3, bad) == 2);
    assert(p3.volume_pct == 85 && p3.scope_mode == 2 && p3.loop_enabled);

    // Encode a 3x2 RGBA image to PNG and round-trip decode through kometa_tv APNG/PNG decoder.
    const PX: u8[24] = [
        255, 0, 0, 255, 0, 255, 0, 255, 0, 0, 255, 128,
        10, 20, 30, 255, 200, 150, 100, 64, 255, 255, 255, 255,
    ];
    var png: u8[>..] = [];
    assert(kometa_av::encode_rgba_png(PX[..], 3, 2, png));
    assert(png.len > 40);

    var dec = kometa_tv::AnimImageDecoder { .. };
    var canvas = kometa_tv::AnimCanvas { .. };
    var vp8 = kometa_video::Vp8Decoder { .. };
    var yuv = kometa_video::VideoFrame { .. };
    var meta = kometa_tv::AnimFrameMeta { .. };
    let info, st_init = kometa_tv::anim_init(dec, png[..], canvas);
    assert(kometa_tv::ok(st_init));
    assert(info.width == 3 && info.height == 2);
    assert(kometa_tv::ok(kometa_tv::anim_next_frame(dec, png[..], canvas, vp8, yuv, meta)));
    assert(canvas.rgba.len >= 24);
    for i in 24 {
        assert(canvas.rgba[i] == PX[i]);
    }
    assert(!kometa_av::encode_rgba_png(PX[..], 0, 2, png));
}

fn main() {
    test_ab_loop();
    test_view_transform_cycles_and_dims();
    test_view_fit_dest_rect();
    test_resume_store_upsert_evict_and_roundtrip();
    test_clipboard_path_normalization_and_lines();
    test_persisted_prefs_and_png_roundtrip();
    print("av prefs tests ok\n");
}
