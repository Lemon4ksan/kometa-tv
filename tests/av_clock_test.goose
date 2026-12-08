// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av clock tests ok

import std;
import kometa_tv from "..";
import kometa from "../vendor/kometa-fm";
import etch from "../vendor/goose-etch";
import av from "../av";

fn test_audio_math_and_under_base_clamp() {
    var clk = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(clk, true, 48_000);
    assert(clk.has_audio && !clk.paused && !clk.muted);
    assert(clk.sample_rate == 48_000 && clk.audio_base_us == 0);
    assert(clk.audio_played_base == 0 && clk.wall_pos_us == 0);

    assert(kometa_av::av_clock_media_us(clk, 0) == 0);
    assert(kometa_av::av_clock_media_us(clk, 24_000) == 500_000);
    assert(kometa_av::av_clock_media_us(clk, 48_000) == 1_000_000);
    assert(kometa_av::av_clock_media_us(clk, 48_001) == 1_000_020);

    // Large frame counts where `delta_frames * 1_000_000` would overflow u64.
    var clk44 = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(clk44, true, 44_100);
    let large_frames: u64 = 44_100 * 500_000_000;
    assert(kometa_av::av_clock_media_us(clk44, large_frames) == 500_000_000_000_000);
    assert(kometa_av::av_clock_media_us(clk44, 0xFFFF_FFFF_FFFF_FFFF) > 0);

    // Under-base clamp after seek.
    kometa_av::av_clock_on_audio_seek(clk, 2_500_000, 10_000);
    assert(kometa_av::av_clock_media_us(clk, 5_000) == 2_500_000);
    assert(kometa_av::av_clock_media_us(clk, 10_000) == 2_500_000);
    assert(kometa_av::av_clock_media_us(clk, 34_000) == 3_000_000);

    // Sample rate 0 with audio falls back to wall_pos_us.
    var bad_sr = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(bad_sr, true, 0);
    kometa_av::av_clock_on_audio_seek(bad_sr, 123_456, 100);
    assert(kometa_av::av_clock_media_us(bad_sr, 5_000) == 123_456);
}

fn test_wall_clock_and_pause_freeze() {
    var vclk = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(vclk, false, 0);
    kometa_av::av_clock_advance_wall(vclk, 16_667);
    kometa_av::av_clock_advance_wall(vclk, 0);
    kometa_av::av_clock_advance_wall(vclk, -5_000);
    kometa_av::av_clock_advance_wall(vclk, 33_333);
    assert(kometa_av::av_clock_media_us(vclk, 99_999) == 50_000);

    kometa_av::av_clock_set_paused(vclk, true, 0);
    kometa_av::av_clock_advance_wall(vclk, 100_000);
    assert(kometa_av::av_clock_media_us(vclk, 0) == 50_000);

    var aclk = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(aclk, true, 48_000);
    assert(kometa_av::av_clock_media_us(aclk, 96_000) == 2_000_000);

    kometa_av::av_clock_set_paused(aclk, true, 96_000);
    assert(aclk.paused && aclk.wall_pos_us == 2_000_000);
    kometa_av::av_clock_advance_wall(aclk, 500_000);
    assert(kometa_av::av_clock_media_us(aclk, 144_000) == 2_000_000);

    // Idempotent pause does not corrupt frozen timestamp.
    kometa_av::av_clock_set_paused(aclk, true, 144_000);
    assert(kometa_av::av_clock_media_us(aclk, 144_000) == 2_000_000);

    // Resume re-anchors audio base continuously at the new played_frames offset.
    kometa_av::av_clock_set_paused(aclk, false, 144_000);
    assert(!aclk.paused && kometa_av::av_clock_media_us(aclk, 144_000) == 2_000_000);
    assert(kometa_av::av_clock_media_us(aclk, 168_000) == 2_500_000);

    // Idempotent unpause does not revert to stale wall_pos_us.
    kometa_av::av_clock_set_paused(aclk, false, 168_000);
    assert(kometa_av::av_clock_media_us(aclk, 168_000) == 2_500_000);
}

fn test_mute_wall_unmute_continuity() {
    var clk = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(clk, true, 48_000);
    assert(kometa_av::av_clock_media_us(clk, 48_000) == 1_000_000);

    // Unmuted audio clock ignores wall advance.
    kometa_av::av_clock_advance_wall(clk, 500_000);
    assert(kometa_av::av_clock_media_us(clk, 48_000) == 1_000_000);

    // Mute -> wall advance -> unmute preserves continuous position.
    kometa_av::av_clock_set_muted(clk, true, 48_000);
    assert(clk.muted && kometa_av::av_clock_media_us(clk, 48_000) == 1_000_000);
    kometa_av::av_clock_advance_wall(clk, 750_000);
    assert(kometa_av::av_clock_media_us(clk, 96_000) == 1_750_000);

    kometa_av::av_clock_set_muted(clk, false, 120_000);
    assert(!clk.muted && kometa_av::av_clock_media_us(clk, 120_000) == 1_750_000);
    assert(kometa_av::av_clock_media_us(clk, 144_000) == 2_250_000);

    // Idempotent unmute preserves live audio position.
    kometa_av::av_clock_set_muted(clk, false, 144_000);
    assert(kometa_av::av_clock_media_us(clk, 144_000) == 2_250_000);
}

fn test_audio_seek_and_decide_boundaries() {
    var clk = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(clk, true, 48_000);
    kometa_av::av_clock_on_audio_seek(clk, 4_250_000, 200_000);
    assert(clk.audio_base_us == 4_250_000);
    assert(clk.wall_pos_us == 4_250_000);
    assert(clk.audio_played_base == 200_000);
    assert(kometa_av::av_clock_media_us(clk, 224_000) == 4_750_000);

    // Negative seek clamps to 0.
    kometa_av::av_clock_on_audio_seek(clk, -250_000, 250_000);
    assert(clk.audio_base_us == 0 && clk.wall_pos_us == 0 && clk.audio_played_base == 250_000);

    // Decide thresholds with explicit frame_dur_us = 16_667 (late window = 33_334).
    assert(kometa_av::av_clock_decide(100_000, 102_001, 16_667) == kometa_av::AvSyncAction.Wait);
    assert(kometa_av::av_clock_decide(100_000, 102_000, 16_667) == kometa_av::AvSyncAction.Present);
    assert(kometa_av::av_clock_decide(100_000, 100_000, 16_667) == kometa_av::AvSyncAction.Present);
    assert(kometa_av::av_clock_decide(100_000, 66_666, 16_667) == kometa_av::AvSyncAction.Present);
    assert(kometa_av::av_clock_decide(100_000, 66_665, 16_667) == kometa_av::AvSyncAction.StepVideo);

    // Decide thresholds with unknown/zero/negative frame_dur_us (late window = 33_333).
    assert(kometa_av::av_clock_decide(100_000, 66_667, 0) == kometa_av::AvSyncAction.Present);
    assert(kometa_av::av_clock_decide(100_000, 66_666, 0) == kometa_av::AvSyncAction.StepVideo);
    assert(kometa_av::av_clock_decide(100_000, 66_667, -1) == kometa_av::AvSyncAction.Present);
    assert(kometa_av::av_clock_decide(100_000, 66_666, -1) == kometa_av::AvSyncAction.StepVideo);

    // Saturation boundaries without overflow.
    let max_i64: i64 = 9_223_372_036_854_775_807;
    assert(kometa_av::av_clock_decide(max_i64, max_i64, 33_333) == kometa_av::AvSyncAction.Present);
}

fn main() {
    test_audio_math_and_under_base_clamp();
    test_wall_clock_and_pause_freeze();
    test_mute_wall_unmute_continuity();
    test_audio_seek_and_decide_boundaries();
    print("av clock tests ok\n");
}
