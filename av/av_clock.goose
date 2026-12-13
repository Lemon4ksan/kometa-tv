// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Sans-IO master A/V clock and frame pacing state machine.
namespace kometa_av;

const AV_CLOCK_MAX_I64:        i64    = 9_223_372_036_854_775_807;
const AV_CLOCK_MAX_SEC:        u64    = 9_223_372_036_854;
const AV_SYNC_EARLY_US:        i64    = 2_000;
const AV_SYNC_DEFAULT_LATE_US: i64    = 33_333;
const AV_SPEED_MIN_MILLI:      i32    = 250;
const AV_SPEED_MAX_MILLI:      i32    = 4000;
const AV_SPEED_DEFAULT_MILLI:  i32    = 1000;
const AV_SPEED_PRESETS:        i32[9] = [250, 500, 750, 1000, 1250, 1500, 2000, 3000, 4000];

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
    speed_milli:       i32  = 1000,
    audio_base_us:     i64  = 0,
    audio_played_base: u64  = 0,
    wall_pos_us:       i64  = 0,
    wall_frac_milli:   i64  = 0,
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
        clk.wall_frac_milli = 0;
    } else {
        clk.audio_base_us = clk.wall_pos_us;
        clk.audio_played_base = played_frames;
    }
}

// Clamps playback speed in milli-units into `[AV_SPEED_MIN_MILLI, AV_SPEED_MAX_MILLI]`.
fn av_clock_clamp_speed(speed_milli: i32) -> i32 {
    if speed_milli < AV_SPEED_MIN_MILLI { return AV_SPEED_MIN_MILLI; }
    if speed_milli > AV_SPEED_MAX_MILLI { return AV_SPEED_MAX_MILLI; }
    return speed_milli;
}

// Steps `cur_milli` up (`dir > 0`) or down (`dir < 0`) along standard speed presets.
fn av_clock_step_speed(cur_milli: i32, dir: i32) -> i32 {
    if dir > 0 {
        for i in 9 {
            let p = AV_SPEED_PRESETS[i];
            if p > cur_milli {
                return p;
            }
        }
        return AV_SPEED_MAX_MILLI;
    }
    if dir < 0 {
        var best = AV_SPEED_MIN_MILLI;
        for i in 9 {
            let p = AV_SPEED_PRESETS[i];
            if p < cur_milli {
                best = p;
            }
        }
        return best;
    }
    return av_clock_clamp_speed(cur_milli);
}

// Scales `delta_us` by `speed_milli / 1000` without overflowing intermediate products.
fn av_clock_scale_us(delta_us: i64, speed_milli: i32) -> i64 {
    guard delta_us > 0 && speed_milli > 0 else { return 0; }
    if speed_milli == AV_SPEED_DEFAULT_MILLI {
        return delta_us;
    }
    let sp: i64 = speed_milli;
    let q = delta_us / 1000;
    let r = delta_us % 1000;
    if q > AV_CLOCK_MAX_I64 / sp {
        return AV_CLOCK_MAX_I64;
    }
    let whole = q * sp;
    let frac = (r * sp) / 1000;
    return av_clock_add_sat_i64(whole, frac);
}

// Initializes `clk` with optional audio master clocking at `sample_rate`.
fn av_clock_init(clk: AvClock&, has_audio: bool, sample_rate: u32) {
    clk.has_audio = has_audio;
    clk.paused = false;
    clk.muted = false;
    clk.sample_rate = sample_rate;
    clk.speed_milli = AV_SPEED_DEFAULT_MILLI;
    clk.audio_base_us = 0;
    clk.audio_played_base = 0;
    clk.wall_pos_us = 0;
    clk.wall_frac_milli = 0;
}

// Returns the current media playback position in microseconds.
fn av_clock_media_us(clk: const AvClock&, played_frames: u64) -> i64 {
    if clk.has_audio && !clk.muted && !clk.paused && clk.sample_rate > 0 {
        let delta_frames = if played_frames > clk.audio_played_base {
            played_frames - clk.audio_played_base
        } else {
            0
        };
        var delta_us = av_clock_frames_to_us(delta_frames, clk.sample_rate);
        if clk.speed_milli != AV_SPEED_DEFAULT_MILLI {
            delta_us = av_clock_scale_us(delta_us, clk.speed_milli);
        }
        return av_clock_add_sat_i64(clk.audio_base_us, delta_us);
    }
    return clk.wall_pos_us;
}

// Advances the wall fallback position when audio master clocking is inactive and unpaused.
fn av_clock_advance_wall(clk: AvClock&, delta_us: i64) {
    guard delta_us > 0 && !clk.paused && (!clk.has_audio || clk.muted) else { return; }
    if clk.speed_milli == AV_SPEED_DEFAULT_MILLI {
        clk.wall_pos_us = av_clock_add_sat_i64(clk.wall_pos_us, delta_us);
        return;
    }
    let sp: i64 = av_clock_clamp_speed(clk.speed_milli);
    let q = delta_us / 1000;
    let r = delta_us % 1000;
    if q > AV_CLOCK_MAX_I64 / sp {
        clk.wall_pos_us = AV_CLOCK_MAX_I64;
        clk.wall_frac_milli = 0;
        return;
    }
    let rem_milli = clk.wall_frac_milli + r * sp;
    let add_us = av_clock_add_sat_i64(q * sp, rem_milli / 1000);
    clk.wall_pos_us = av_clock_add_sat_i64(clk.wall_pos_us, add_us);
    clk.wall_frac_milli = rem_milli % 1000;
}

// Sets playback speed (clamped to `[250, 4000]` milli) while preserving clock continuity.
fn av_clock_set_speed(clk: AvClock&, speed_milli: i32, played_frames: u64) {
    let clamped = av_clock_clamp_speed(speed_milli);
    if clk.speed_milli == clamped {
        return;
    }
    let pos_us = av_clock_media_us(clk, played_frames);
    clk.wall_pos_us = pos_us;
    clk.wall_frac_milli = 0;
    clk.audio_base_us = pos_us;
    clk.audio_played_base = played_frames;
    clk.speed_milli = clamped;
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
    clk.wall_frac_milli = 0;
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
