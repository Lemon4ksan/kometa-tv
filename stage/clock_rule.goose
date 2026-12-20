// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure integer A/V sync arbiter mirroring av/av_clock.goose with explicit fallback rules.
namespace kometa_stage;

fn stage_sat_add_i64(a: i64, b: i64) -> i64 {
    if b > 0 && a > STAGE_MAX_I64 - b {
        return STAGE_MAX_I64;
    }
    if b < 0 && a < -STAGE_MAX_I64 - b {
        return -STAGE_MAX_I64;
    }
    return a + b;
}

fn stage_clamp_speed(speed_milli: u16) -> u16 {
    if speed_milli < STAGE_SPEED_MIN_MILLI {
        return STAGE_SPEED_MIN_MILLI;
    }
    if speed_milli > STAGE_SPEED_MAX_MILLI {
        return STAGE_SPEED_MAX_MILLI;
    }
    return speed_milli;
}

fn stage_scale_us(delta_us: i64, speed_milli: u16) -> i64 {
    guard delta_us > 0 else { return 0; }
    let clamped = stage_clamp_speed(speed_milli);
    if clamped == STAGE_SPEED_DEFAULT_MILLI {
        return delta_us;
    }
    let sp: i64 = clamped;
    let q = delta_us / 1000;
    let r = delta_us % 1000;
    if q > STAGE_MAX_I64 / sp {
        return STAGE_MAX_I64;
    }
    return stage_sat_add_i64(q * sp, (r * sp) / 1000);
}

fn clock_reset(clk: SyncClockState&, has_audio: bool, start_us: i64, wall_ns: u64) {
    let pos = if start_us > 0 { start_us } else { 0 };
    clk.using_audio = has_audio;
    clk.audio_valid = has_audio;
    clk.audio_base_us = pos;
    clk.audio_hw_base_us = 0;
    clk.wall_pos_us = pos;
    clk.wall_frac_milli = 0;
    clk.last_wall_ns = wall_ns;
    clk.speed_milli = STAGE_SPEED_DEFAULT_MILLI;
    clk.paused = false;
    clk.last_emitted_us = pos;
    clk.fallback_count = 0;
}

fn clock_advance_wall(clk: SyncClockState&, wall_ns: u64) {
    let prev_ns = clk.last_wall_ns;
    if wall_ns <= prev_ns {
        return;
    }
    clk.last_wall_ns = wall_ns;
    guard !clk.paused else { return; }
    let delta_us_u64 = (wall_ns - prev_ns) / 1000;
    let delta_us: i64 = if delta_us_u64 > (STAGE_MAX_I64 as! u64) {
        STAGE_MAX_I64
    } else {
        delta_us_u64 as! i64
    };
    guard delta_us > 0 else { return; }
    let sp: i64 = stage_clamp_speed(clk.speed_milli);
    if sp == (STAGE_SPEED_DEFAULT_MILLI as! i64) {
        clk.wall_pos_us = stage_sat_add_i64(clk.wall_pos_us, delta_us);
        return;
    }
    let q = delta_us / 1000;
    let r = delta_us % 1000;
    if q > STAGE_MAX_I64 / sp {
        clk.wall_pos_us = STAGE_MAX_I64;
        clk.wall_frac_milli = 0;
        return;
    }
    let rem_milli = clk.wall_frac_milli + r * sp;
    let add_us = stage_sat_add_i64(q * sp, rem_milli / 1000);
    clk.wall_pos_us = stage_sat_add_i64(clk.wall_pos_us, add_us);
    clk.wall_frac_milli = rem_milli % 1000;
}

fn clock_enter_fallback(clk: SyncClockState&, wall_ns: u64) {
    clk.using_audio = false;
    clk.audio_valid = false;
    clk.wall_pos_us = clk.last_emitted_us;
    clk.wall_frac_milli = 0;
    if wall_ns > clk.last_wall_ns {
        clk.last_wall_ns = wall_ns;
    }
    clk.fallback_count += 1;
}

fn clock_set_speed_keep_pos(clk: SyncClockState&, speed_milli: u16) {
    let clamped = stage_clamp_speed(speed_milli);
    if clk.speed_milli == clamped {
        return;
    }
    clk.wall_pos_us = clk.last_emitted_us;
    clk.wall_frac_milli = 0;
    clk.audio_base_us = clk.last_emitted_us;
    clk.speed_milli = clamped;
}

// Advances the unified clock and returns `(media_us, fell_back_to_wall)`.
// Invariant(stage/clock_rule.goose): emitted `media_us` never moves backward on a tick.
// Cost: if removed, audio clock stalls or negative jumps rewind video pacing.
fn clock_tick(
    clk:         SyncClockState&,
    audio_hw_us: i64,
    audio_valid: bool,
    wall_ns:     u64,
    speed_milli: u16,
) -> i64, bool {
    clock_set_speed_keep_pos(clk, speed_milli);
    var fell_back = false;

    if clk.paused {
        if wall_ns > clk.last_wall_ns {
            clk.last_wall_ns = wall_ns;
        }
        return clk.last_emitted_us, false;
    }

    if audio_valid {
        if !clk.using_audio {
            // Clean re-entry from wall fallback onto hardware audio position.
            clk.using_audio = true;
            clk.audio_valid = true;
            clk.audio_base_us = clk.last_emitted_us;
            clk.audio_hw_base_us = audio_hw_us;
            if wall_ns > clk.last_wall_ns {
                clk.last_wall_ns = wall_ns;
            }
            return clk.last_emitted_us, false;
        }
        if audio_hw_us < clk.audio_hw_base_us {
            clock_enter_fallback(clk, wall_ns);
            fell_back = true;
        } else {
            let hw_delta = audio_hw_us - clk.audio_hw_base_us;
            if hw_delta > STAGE_MAX_AUDIO_JUMP_US {
                clock_enter_fallback(clk, wall_ns);
                fell_back = true;
            } else {
                let scaled = stage_scale_us(hw_delta, clk.speed_milli);
                let cand = stage_sat_add_i64(clk.audio_base_us, scaled);
                if cand >= clk.last_emitted_us {
                    clk.last_emitted_us = cand;
                }
                clk.wall_pos_us = clk.last_emitted_us;
                if wall_ns > clk.last_wall_ns {
                    clk.last_wall_ns = wall_ns;
                }
                return clk.last_emitted_us, false;
            }
        }
    } else if clk.using_audio {
        clock_enter_fallback(clk, wall_ns);
        fell_back = true;
    }

    clock_advance_wall(clk, wall_ns);
    if clk.wall_pos_us >= clk.last_emitted_us {
        clk.last_emitted_us = clk.wall_pos_us;
    }
    return clk.last_emitted_us, fell_back;
}

fn clock_seek(clk: SyncClockState&, target_us: i64, wall_ns: u64) {
    let pos = if target_us > 0 { target_us } else { 0 };
    clk.audio_base_us = pos;
    clk.wall_pos_us = pos;
    clk.wall_frac_milli = 0;
    clk.last_emitted_us = pos;
    if wall_ns > clk.last_wall_ns {
        clk.last_wall_ns = wall_ns;
    }
}

fn clock_set_paused(clk: SyncClockState&, paused: bool, wall_ns: u64) {
    if clk.paused == paused {
        return;
    }
    clk.paused = paused;
    clk.wall_pos_us = clk.last_emitted_us;
    clk.wall_frac_milli = 0;
    clk.audio_base_us = clk.last_emitted_us;
    if wall_ns > clk.last_wall_ns {
        clk.last_wall_ns = wall_ns;
    }
}

fn clock_decide(media_us: i64, frame_pts_us: i64, frame_dur_us: i64) -> SyncDecision {
    if frame_pts_us > stage_sat_add_i64(media_us, STAGE_EARLY_US) {
        return SyncDecision.Wait;
    }
    let late_win = if frame_dur_us > 0 {
        if frame_dur_us > STAGE_MAX_I64 / 2 { STAGE_MAX_I64 } else { frame_dur_us * 2 }
    } else {
        STAGE_DEFAULT_LATE_US
    };
    if stage_sat_add_i64(frame_pts_us, late_win) < media_us {
        return SyncDecision.DropLate;
    }
    return SyncDecision.Present;
}

fn clock_wait_wake_ns(now_ns: u64, media_us: i64, frame_pts_us: i64, speed_milli: u16) -> u64 {
    guard frame_pts_us > media_us else { return now_ns; }
    let ahead_us = frame_pts_us - media_us;
    let sp: i64 = stage_clamp_speed(speed_milli);
    let wait_us = (ahead_us * 1000) / sp;
    let wait_ns: u64 = if wait_us > (STAGE_MAX_I64 / 1000) {
        (STAGE_MAX_I64 as! u64)
    } else {
        (wait_us as! u64) * 1000
    };
    if now_ns > (STAGE_MAX_I64 as! u64) - wait_ns {
        return STAGE_MAX_I64 as! u64;
    }
    return now_ns + wait_ns;
}
