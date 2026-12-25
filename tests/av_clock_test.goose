// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av clock tests ok

import std;
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.2.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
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

fn test_speed_clamp_step_and_scale() {
    assert(kometa_av::AV_SPEED_MIN_MILLI == 250);
    assert(kometa_av::AV_SPEED_MAX_MILLI == 4000);
    assert(kometa_av::AV_SPEED_DEFAULT_MILLI == 1000);

    // Clamp boundaries.
    assert(kometa_av::av_clock_clamp_speed(-100) == 250);
    assert(kometa_av::av_clock_clamp_speed(249) == 250);
    assert(kometa_av::av_clock_clamp_speed(250) == 250);
    assert(kometa_av::av_clock_clamp_speed(1337) == 1337);
    assert(kometa_av::av_clock_clamp_speed(4000) == 4000);
    assert(kometa_av::av_clock_clamp_speed(4001) == 4000);
    assert(kometa_av::av_clock_clamp_speed(10_000) == 4000);

    // Step up & down across all presets.
    let expected: i32[9] = [250, 500, 750, 1000, 1250, 1500, 2000, 3000, 4000];
    var cur: i32 = 250;
    for i in 8 {
        cur = kometa_av::av_clock_step_speed(cur, 1);
        assert(cur == expected[i + 1]);
    }
    assert(kometa_av::av_clock_step_speed(4000, 1) == 4000);

    for i in 8 {
        cur = kometa_av::av_clock_step_speed(cur, -1);
        assert(cur == expected[7 - i]);
    }
    assert(kometa_av::av_clock_step_speed(250, -1) == 250);

    // Intermediate speeds and dir == 0.
    assert(kometa_av::av_clock_step_speed(1100, 1) == 1250);
    assert(kometa_av::av_clock_step_speed(1100, -1) == 1000);
    assert(kometa_av::av_clock_step_speed(100, 1) == 250);
    assert(kometa_av::av_clock_step_speed(5000, -1) == 4000);
    assert(kometa_av::av_clock_step_speed(1100, 0) == 1100);
    assert(kometa_av::av_clock_step_speed(100, 0) == 250);

    // Overflow-safe scaling math.
    assert(kometa_av::av_clock_scale_us(0, 2000) == 0);
    assert(kometa_av::av_clock_scale_us(-100, 2000) == 0);
    assert(kometa_av::av_clock_scale_us(10_000, 0) == 0);
    assert(kometa_av::av_clock_scale_us(12_345, 1000) == 12_345);
    assert(kometa_av::av_clock_scale_us(1_234, 250) == 308);
    assert(kometa_av::av_clock_scale_us(1_234, 500) == 617);
    assert(kometa_av::av_clock_scale_us(1_000_000, 1500) == 1_500_000);

    let big_us: i64 = 5_000_000_000_000_000;
    assert(kometa_av::av_clock_scale_us(big_us, 4000) == 20_000_000_000_000_000);
    let max_i64: i64 = 9_223_372_036_854_775_807;
    assert(kometa_av::av_clock_scale_us(max_i64, 4000) == max_i64);
}

fn test_wall_fractional_accumulation_and_speed_continuity() {
    // Low-speed wall accumulation never drifts via `wall_frac_milli`.
    var wclk = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(wclk, false, 0);
    assert(wclk.speed_milli == 1000 && wclk.wall_frac_milli == 0);

    kometa_av::av_clock_set_speed(wclk, 250, 0);
    assert(wclk.speed_milli == 250);
    kometa_av::av_clock_advance_wall(wclk, 1);
    assert(wclk.wall_pos_us == 0 && wclk.wall_frac_milli == 250);
    kometa_av::av_clock_advance_wall(wclk, 1);
    assert(wclk.wall_pos_us == 0 && wclk.wall_frac_milli == 500);
    kometa_av::av_clock_advance_wall(wclk, 1);
    assert(wclk.wall_pos_us == 0 && wclk.wall_frac_milli == 750);
    kometa_av::av_clock_advance_wall(wclk, 1);
    assert(wclk.wall_pos_us == 1 && wclk.wall_frac_milli == 0);

    // 1000 micro-ticks at 0.75x advance by exactly 750 us.
    kometa_av::av_clock_set_speed(wclk, 750, 0);
    for _i in 1000 {
        kometa_av::av_clock_advance_wall(wclk, 1);
    }
    assert(wclk.wall_pos_us == 751 && wclk.wall_frac_milli == 0);

    // Overflow-safe wall advance for huge deltas.
    var huge_clk = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(huge_clk, false, 0);
    kometa_av::av_clock_set_speed(huge_clk, 4000, 0);
    kometa_av::av_clock_advance_wall(huge_clk, 5_000_000_000_000_000);
    assert(huge_clk.wall_pos_us == 20_000_000_000_000_000);
    let max_i64: i64 = 9_223_372_036_854_775_807;
    kometa_av::av_clock_advance_wall(huge_clk, max_i64);
    assert(huge_clk.wall_pos_us == max_i64 && huge_clk.wall_frac_milli == 0);

    // Audio clock continuous re-anchoring across speed changes.
    var aclk = kometa_av::AvClock { .. };
    kometa_av::av_clock_init(aclk, true, 48_000);
    assert(kometa_av::av_clock_media_us(aclk, 48_000) == 1_000_000);

    kometa_av::av_clock_set_speed(aclk, 2000, 48_000);
    assert(aclk.speed_milli == 2000 && aclk.wall_frac_milli == 0);
    assert(aclk.wall_pos_us == 1_000_000 && aclk.audio_base_us == 1_000_000);
    assert(aclk.audio_played_base == 48_000);
    assert(kometa_av::av_clock_media_us(aclk, 48_000) == 1_000_000);
    assert(kometa_av::av_clock_media_us(aclk, 72_000) == 2_000_000);

    // Switch down to clamped minimum (50 -> 250) and verify continuity + 0.25x slope.
    kometa_av::av_clock_set_speed(aclk, 50, 72_000);
    assert(aclk.speed_milli == 250);
    assert(kometa_av::av_clock_media_us(aclk, 72_000) == 2_000_000);
    assert(kometa_av::av_clock_media_us(aclk, 120_000) == 2_250_000);

    // Muted audio uses scaled wall clock and stays continuous across unmute.
    kometa_av::av_clock_set_muted(aclk, true, 120_000);
    kometa_av::av_clock_set_speed(aclk, 1500, 120_000);
    kometa_av::av_clock_advance_wall(aclk, 400_000);
    assert(kometa_av::av_clock_media_us(aclk, 120_000) == 2_850_000);
    kometa_av::av_clock_set_muted(aclk, false, 144_000);
    assert(kometa_av::av_clock_media_us(aclk, 144_000) == 2_850_000);
    assert(kometa_av::av_clock_media_us(aclk, 168_000) == 3_600_000);

    // `av_clock_init` resets speed & remainder.
    kometa_av::av_clock_init(aclk, true, 48_000);
    assert(aclk.speed_milli == 1000 && aclk.wall_frac_milli == 0);
}

fn main() {
    test_audio_math_and_under_base_clamp();
    test_wall_clock_and_pause_freeze();
    test_mute_wall_unmute_continuity();
    test_audio_seek_and_decide_boundaries();
    test_speed_clamp_step_and_scale();
    test_wall_fractional_accumulation_and_speed_continuity();
    print("av clock tests ok\n");
}
