// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Sans-IO master A/V clock and frame pacing state machine.
namespace kometa_av;

const AV_CLOCK_MAX_I64:        i64 = 9_223_372_036_854_775_807;
const AV_CLOCK_MAX_SEC:        u64 = 9_223_372_036_854;
const AV_SYNC_EARLY_US:        i64 = 2_000;
const AV_SYNC_DEFAULT_LATE_US: i64 = 33_333;

// Pacing decision returned by `av_clock_decide` for the next decoded video frame.
enum AvSyncAction {
    Wait,
    Present,
    StepVideo,
}

// Master media clock state switching continuously between audio hardware progress and wall fallback.
struct AvClock {
    has_audio:         bool = false,
    paused:            bool = false,
    muted:             bool = false,
    sample_rate:       u32  = 0,
    audio_base_us:     i64  = 0,
    audio_played_base: u64  = 0,
    wall_pos_us:       i64  = 0,
}

fn av_clock_add_sat_i64(a: i64, b: i64) -> i64 {
    if b > 0 && a > AV_CLOCK_MAX_I64 - b {
        return AV_CLOCK_MAX_I64;
    }
    return a + b;
}

fn av_clock_frames_to_us(delta_frames: u64, sample_rate: u32) -> i64 {
    guard delta_frames > 0 && sample_rate > 0 else { return 0; }
    let sr: u64 = sample_rate;
    let sec = delta_frames / sr;
    if sec >= AV_CLOCK_MAX_SEC {
        return AV_CLOCK_MAX_I64;
    }
    let rem = delta_frames % sr;
    let us = sec * 1_000_000 + (rem * 1_000_000) / sr;
    return us as! i64;
}

fn av_clock_anchor(clk: AvClock&, to_wall: bool, played_frames: u64) {
    if to_wall {
        clk.wall_pos_us = av_clock_media_us(clk, played_frames);
    } else {
        clk.audio_base_us = clk.wall_pos_us;
        clk.audio_played_base = played_frames;
    }
}

// Initializes `clk` with optional audio master clocking at `sample_rate`.
fn av_clock_init(clk: AvClock&, has_audio: bool, sample_rate: u32) {
    clk.has_audio = has_audio;
    clk.paused = false;
    clk.muted = false;
    clk.sample_rate = sample_rate;
    clk.audio_base_us = 0;
    clk.audio_played_base = 0;
    clk.wall_pos_us = 0;
}

// Returns the current media playback position in microseconds.
fn av_clock_media_us(clk: const AvClock&, played_frames: u64) -> i64 {
    if clk.has_audio && !clk.muted && !clk.paused && clk.sample_rate > 0 {
        let delta_frames = if played_frames > clk.audio_played_base {
            played_frames - clk.audio_played_base
        } else {
            0
        };
        let delta_us = av_clock_frames_to_us(delta_frames, clk.sample_rate);
        return av_clock_add_sat_i64(clk.audio_base_us, delta_us);
    }
    return clk.wall_pos_us;
}

// Advances the wall fallback position when audio master clocking is inactive and unpaused.
fn av_clock_advance_wall(clk: AvClock&, delta_us: i64) {
    if delta_us > 0 && !clk.paused && (!clk.has_audio || clk.muted) {
        clk.wall_pos_us = av_clock_add_sat_i64(clk.wall_pos_us, delta_us);
    }
}

// Pauses or resumes `clk` while preserving clock continuity across the transition.
fn av_clock_set_paused(clk: AvClock&, paused: bool, played_frames: u64) {
    if clk.paused == paused {
        return;
    }
    av_clock_anchor(clk, paused, played_frames);
    clk.paused = paused;
}

// Mutes or unmutes `clk` while preserving clock continuity across the transition.
fn av_clock_set_muted(clk: AvClock&, muted: bool, played_frames: u64) {
    if clk.muted == muted {
        return;
    }
    av_clock_anchor(clk, muted, played_frames);
    clk.muted = muted;
}

// Re-anchors audio and wall positions after seeking to `seek_pts_us`.
fn av_clock_on_audio_seek(clk: AvClock&, seek_pts_us: i64, played_frames: u64) {
    let pos_us = if seek_pts_us > 0 { seek_pts_us } else { 0 };
    clk.audio_base_us = pos_us;
    clk.audio_played_base = played_frames;
    clk.wall_pos_us = pos_us;
}

// Decides whether to wait, present, or step past a video frame at `frame_pts_us`.
fn av_clock_decide(media_us: i64, frame_pts_us: i64, frame_dur_us: i64) -> AvSyncAction {
    if frame_pts_us > av_clock_add_sat_i64(media_us, AV_SYNC_EARLY_US) {
        return AvSyncAction.Wait;
    }
    let late_window = if frame_dur_us > 0 {
        if frame_dur_us > AV_CLOCK_MAX_I64 / 2 { AV_CLOCK_MAX_I64 } else { frame_dur_us * 2 }
    } else {
        AV_SYNC_DEFAULT_LATE_US
    };
    if av_clock_add_sat_i64(frame_pts_us, late_window) < media_us {
        return AvSyncAction.StepVideo;
    }
    return AvSyncAction.Present;
}
