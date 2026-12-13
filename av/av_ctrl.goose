// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure Sans-IO seek planning, keyframe LRU cache, and video worker command state controller.
namespace kometa_av;

const KEY_CACHE_MAX_SLOTS:       i64 = 16;
const KEY_CACHE_BYTE_BUDGET:     i64 = 67_108_864;
const KEY_CACHE_MAX_DIM:         i64 = 8192;
const KEY_CACHE_MAX_FRAME_BYTES: i64 = KEY_CACHE_MAX_DIM * KEY_CACHE_MAX_DIM * 4;
const WEBM_SCRUB_INTERVAL_US:    i64 = 120_000;
const WEBM_SCRUB_MAX_WAIT_MS:    i64 = 120;
const SCRUB_CLICK_HOLD_US:       i64 = 110_000;
const SCRUB_DRAG_PX_THRESH:      f32 = 3.0;
const STEP_BACK_MIN_US:          i64 = 40_000;

// Control commands dispatched from UI/clock thread to the async video decode worker.
enum VideoCmdKind {
    SetPlaying,
    ScrubPreview,
    ExactSeek,
    StepFrame,
    Quit,
}

// Asynchronous video worker control message tagged with monotonic seek `epoch`.
struct VideoCmd {
    epoch:     i64          = 0,
    kind:      VideoCmdKind = VideoCmdKind.SetPlaying,
    target_us: i64          = 0,
    playing:   bool         = false,
}

// Single RGBA keyframe entry metadata inside `KeyCache`.
struct CacheSlot {
    valid:    bool = false,
    kidx:     i64  = -1,
    pts_us:   i64  = 0,
    dur_us:   i64  = 0,
    width:    i32  = 0,
    height:   i32  = 0,
    byte_off: i64  = 0,
    byte_len: i64  = 0,
    last_use: i64  = 0,
}

// Bounded RGBA keyframe LRU cache (`<= 16` slots, 64 MiB default budget).
root struct KeyCache {
    slots:       CacheSlot[16] = [CacheSlot { .. }; 16],
    cap_slots:   i64           = 0,
    frame_bytes: i64           = 0,
    use_tick:    i64           = 0,
    data:        u8[>..]       = [],
}

// Pure worker state machine governing coalesced scrub/seek commands, epoch, and GOP deduplication.
struct VideoWorkerCtrl {
    playing:            bool     = true,
    quit:               bool     = false,
    eos:                bool     = false,
    epoch:              i64      = 0,
    seq:                i64      = 0,
    shown_kidx:         i64      = -1,
    last_webm_scrub_us: i64      = 0,
    has_pending_cmd:    bool     = false,
    pending_cmd:        VideoCmd = VideoCmd { .. },
}

// High-level action selected by `worker_plan_scrub_for_kidx` / `worker_plan_scrub_preview`.
enum ScrubAction {
    NoOpSameGop,
    CacheHit,
    DecodeKeyframe,
    WebmScrub,
}

// Pure plan describing how a scrub preview or initial exact-seek preview should proceed.
struct ScrubPlan {
    action:     ScrubAction = ScrubAction.NoOpSameGop,
    target_us:  i64         = 0,
    kidx:       i64         = -1,
    cache_slot: i64         = -1,
}

// Overlap-safe bounded byte range copy from `src` into `dst[dst_off..]`.
fn copy_bytes_range(dst: u8[:], dst_off: i64, src: const u8[:]) {
    let n = src.len;
    guard dst_off >= 0 && dst_off <= dst.len && n > 0 else { return; }
    let tail = dst[dst_off..];
    guard n <= tail.len else { return; }
    tail[0..n].move_from(src);
}

// Converts a decoded `VideoFrame` into packed RGBA8 inside `rgba_buf`, growing storage as needed.
fn convert_frame_to_rgba(
    frm:      const kometa_video::VideoFrame&,
    rgba_buf: u8[>..]&,
) -> i64, i32, i32, bool {
    guard frm.width > 0 && frm.height > 0 && frm.width <= KEY_CACHE_MAX_DIM &&
        frm.height <= KEY_CACHE_MAX_DIM else {
        return 0, 0, 0, false;
    }
    let w = frm.width as! i32;
    let h = frm.height as! i32;
    let need = frm.width * frm.height * 4;
    if rgba_buf.len < need {
        rgba_buf.resize(need, 0);
    }
    guard need > 0 && rgba_buf.len >= need else { return 0, 0, 0, false; }
    let err = kometa_video::to_rgba8(frm, rgba_buf[0..need], 0, kometa_video::RgbaOrder.Rgba);
    guard kometa_video::ok(err) else { return 0, 0, 0, false; }
    return need, w, h, true;
}

// Initializes or reconfigures `kc` for frames of `frame_bytes` bytes without shrinking to zero first.
fn key_cache_init(kc: KeyCache&, frame_bytes: i64) {
    guard frame_bytes > 0 && frame_bytes <= KEY_CACHE_MAX_FRAME_BYTES else { return; }
    var cap = KEY_CACHE_BYTE_BUDGET / frame_bytes;
    if cap < 2 { cap = 2; }
    if cap > KEY_CACHE_MAX_SLOTS { cap = KEY_CACHE_MAX_SLOTS; }
    kc.cap_slots = cap;
    kc.frame_bytes = frame_bytes;
    kc.use_tick = 0;
    for i in 16 {
        kc.slots[i] = CacheSlot { .. };
    }
    kc.data.resize(cap * frame_bytes, 0);
}

// Looks up `kidx` in `kc`; on hit, bumps LRU timestamp and returns slot index, else `-1`.
fn key_cache_find(kc: KeyCache&, kidx: i64) -> i64 {
    let cap = kc.cap_slots;
    guard kidx >= 0 && cap > 0 && cap <= KEY_CACHE_MAX_SLOTS else { return -1; }
    for i in cap {
        let sl .= kc.slots[i];
        if sl.valid && sl.kidx == kidx {
            kc.use_tick += 1;
            sl.last_use = kc.use_tick;
            return i;
        }
    }
    return -1;
}

// Picks the first invalid slot, or the least-recently-used valid slot index.
fn key_cache_pick_victim(kc: const KeyCache&) -> i64 {
    let cap = kc.cap_slots;
    guard cap > 0 && cap <= KEY_CACHE_MAX_SLOTS else { return 0; }
    var best: i64 = 0;
    var best_use = kc.slots[0].last_use;
    for i in cap {
        let sl .= kc.slots[i];
        if !sl.valid { return i; }
        if sl.last_use < best_use {
            best = i;
            best_use = sl.last_use;
        }
    }
    return best;
}

// Returns the pixel slice and metadata for `slot_idx`, or `(empty, default, false)` when invalid.
fn key_cache_slot_slice(kc: const KeyCache&, slot_idx: i64) -> const u8[:], CacheSlot, bool {
    guard slot_idx >= 0 && slot_idx < KEY_CACHE_MAX_SLOTS else {
        return kc.data[0..0], CacheSlot { .. }, false;
    }
    let sl = kc.slots[slot_idx];
    guard sl.valid else { return kc.data[0..0], sl, false; }
    let pix = kometa_tv::slice_range(kc.data[..], sl.byte_off, sl.byte_len);
    guard sl.byte_len > 0 && pix.len == sl.byte_len else {
        return kc.data[0..0], sl, false;
    }
    return pix, sl, true;
}

// Inserts or refreshes RGBA keyframe `kidx` inside `kc`, reinitializing storage when `rgba.len` changes.
fn key_cache_put(
    kc:     KeyCache&,
    kidx:   i64,
    pts_us: i64,
    dur_us: i64,
    w:      i32,
    h:      i32,
    rgba:   const u8[:],
) {
    guard kidx >= 0 && rgba.len > 0 && rgba.len <= KEY_CACHE_MAX_FRAME_BYTES else { return; }
    if kc.cap_slots == 0 || kc.frame_bytes != rgba.len {
        key_cache_init(kc, rgba.len);
    }
    guard kc.cap_slots > 0 && kc.cap_slots <= KEY_CACHE_MAX_SLOTS &&
        kc.frame_bytes == rgba.len else {
        return;
    }
    var slot_idx = key_cache_find(kc, kidx);
    if slot_idx < 0 {
        slot_idx = key_cache_pick_victim(kc);
    }
    guard slot_idx >= 0 && slot_idx < kc.cap_slots && slot_idx < KEY_CACHE_MAX_SLOTS else { return; }
    let off = slot_idx * kc.frame_bytes;
    guard off >= 0 && off <= kc.data.len && rgba.len <= kc.data.len - off else { return; }
    copy_bytes_range(kc.data[..], off, rgba);
    kc.use_tick += 1;
    kc.slots[slot_idx] = CacheSlot {
        valid:    true,
        kidx:     kidx,
        pts_us:   pts_us,
        dur_us:   dur_us,
        width:    w,
        height:   h,
        byte_off: off,
        byte_len: rgba.len,
        last_use: kc.use_tick,
    };
}

// Clamps a seek target timestamp into `[0, dur]` (or `[0, +inf)` when `dur <= 0`).
fn clamp_seek_target(dur: i64, target_us: i64) -> i64 {
    if target_us <= 0 { return 0; }
    if dur > 0 && target_us > dur { return dur; }
    return target_us;
}

// Computes a clamped microsecond seek target from normalized scrub bar `ratio` in `[0, 1]`.
fn seek_target_from_ratio(dur: i64, ratio: f32) -> i64 {
    guard dur > 0 else { return 0; }
    let r_f64: f64 = ratio;
    let d_f64: f64 = dur;
    return clamp_seek_target(dur, (r_f64 * d_f64 + 0.5) as! i64);
}

// Applies incoming command `cmd` into `ctrl` with `Quit` priority and seek coalescing.
fn worker_accept_cmd(ctrl: VideoWorkerCtrl&, cmd: VideoCmd) {
    if cmd.kind == VideoCmdKind.Quit {
        ctrl.quit = true;
        ctrl.has_pending_cmd = false;
        return;
    }
    if cmd.kind == VideoCmdKind.SetPlaying {
        if cmd.epoch >= ctrl.epoch {
            ctrl.playing = cmd.playing;
            if ctrl.has_pending_cmd && ctrl.pending_cmd.kind == VideoCmdKind.ExactSeek {
                ctrl.pending_cmd.playing = cmd.playing;
            }
        }
        return;
    }
    if cmd.kind == VideoCmdKind.StepFrame {
        ctrl.playing = false;
        ctrl.epoch = cmd.epoch;
    }
    ctrl.pending_cmd = cmd;
    ctrl.has_pending_cmd = true;
}

// Pops and returns the queued pending command when present.
fn worker_take_pending_cmd(ctrl: VideoWorkerCtrl&) -> VideoCmd, bool {
    if !ctrl.has_pending_cmd { return VideoCmd { .. }, false; }
    let cmd = ctrl.pending_cmd;
    ctrl.has_pending_cmd = false;
    return cmd, true;
}

// Applies a command received during WebM scrub throttling, updating `cur_cmd` on coalesced scrub.
// Returns true to keep waiting/proceeding with `cur_cmd`, or false when interrupted (`Quit` / `ExactSeek`).
fn worker_accept_webm_wait_cmd(
    ctrl:     VideoWorkerCtrl&,
    cur_cmd:  VideoCmd&,
    next_cmd: VideoCmd,
) -> bool {
    worker_accept_cmd(ctrl, next_cmd);
    if ctrl.quit { return false; }
    if ctrl.has_pending_cmd && ctrl.pending_cmd.kind == VideoCmdKind.ScrubPreview {
        cur_cmd = ctrl.pending_cmd;
        ctrl.epoch = cur_cmd.epoch;
        ctrl.has_pending_cmd = false;
        return true;
    }
    return !ctrl.has_pending_cmd;
}

// Returns clamped wait milliseconds `[1, 120]` remaining before the next WebM scrub, or `0` if ready.
fn worker_webm_scrub_wait_ms(last_webm_scrub_us: i64, now_us: i64) -> i64 {
    if last_webm_scrub_us == 0 || now_us - last_webm_scrub_us >= WEBM_SCRUB_INTERVAL_US {
        return 0;
    }
    let rem_us = WEBM_SCRUB_INTERVAL_US - (now_us - last_webm_scrub_us);
    var rem_ms = (rem_us + 999) / 1000;
    if rem_ms < 1 { rem_ms = 1; }
    if rem_ms > WEBM_SCRUB_MAX_WAIT_MS { rem_ms = WEBM_SCRUB_MAX_WAIT_MS; }
    return rem_ms;
}

// Increments and returns the next worker output sequence number.
fn worker_next_seq(ctrl: VideoWorkerCtrl&) -> i64 {
    ctrl.seq += 1;
    return ctrl.seq;
}

// Records that keyframe `kidx` is currently displayed on screen.
fn worker_record_keyframe_shown(ctrl: VideoWorkerCtrl&, kidx: i64) {
    ctrl.shown_kidx = kidx;
}

// Plans a scrub preview transition from explicit keyframe index `kidx` (`< 0` selects `WebmScrub`).
fn worker_plan_scrub_for_kidx(
    ctrl: VideoWorkerCtrl&,
    kc:   KeyCache&,
    kidx: i64,
    cmd:  VideoCmd,
) -> ScrubPlan {
    ctrl.epoch = cmd.epoch;
    ctrl.playing = false;
    let tgt = if cmd.target_us > 0 { cmd.target_us } else { 0 };
    if kidx < 0 {
        return ScrubPlan {
            action:     ScrubAction.WebmScrub,
            target_us:  tgt,
            kidx:       -1,
            cache_slot: -1,
        };
    }
    if kidx == ctrl.shown_kidx {
        return ScrubPlan {
            action:     ScrubAction.NoOpSameGop,
            target_us:  tgt,
            kidx:       kidx,
            cache_slot: -1,
        };
    }
    let hit = key_cache_find(kc, kidx);
    if hit >= 0 {
        return ScrubPlan {
            action:     ScrubAction.CacheHit,
            target_us:  tgt,
            kidx:       kidx,
            cache_slot: hit,
        };
    }
    return ScrubPlan {
        action:     ScrubAction.DecodeKeyframe,
        target_us:  tgt,
        kidx:       kidx,
        cache_slot: -1,
    };
}

// Updates `ctrl` and returns the scrub execution plan for `cmd` against active session `s`.
fn worker_plan_scrub_preview(
    ctrl: VideoWorkerCtrl&,
    kc:   KeyCache&,
    s:    const AvSession&,
    cmd:  VideoCmd,
) -> ScrubPlan {
    let tgt = if cmd.target_us > 0 { cmd.target_us } else { 0 };
    let kidx = av_peek_seek_keyframe(s, tgt);
    return worker_plan_scrub_for_kidx(ctrl, kc, kidx, cmd);
}

// Applies exact-seek epoch/playing state and returns any instant preview keyframe plan (`CacheHit`/`DecodeKeyframe`).
fn worker_begin_exact_seek(
    ctrl: VideoWorkerCtrl&,
    kc:   KeyCache&,
    kidx: i64,
    cmd:  VideoCmd,
) -> ScrubPlan {
    ctrl.epoch = cmd.epoch;
    ctrl.playing = cmd.playing;
    ctrl.eos = false;
    let tgt = if cmd.target_us > 0 { cmd.target_us } else { 0 };
    guard kidx >= 0 && kidx != ctrl.shown_kidx else {
        return ScrubPlan {
            action:     ScrubAction.NoOpSameGop,
            target_us:  tgt,
            kidx:       kidx,
            cache_slot: -1,
        };
    }
    let hit = key_cache_find(kc, kidx);
    if hit >= 0 {
        return ScrubPlan {
            action:     ScrubAction.CacheHit,
            target_us:  tgt,
            kidx:       kidx,
            cache_slot: hit,
        };
    }
    return ScrubPlan {
        action:     ScrubAction.DecodeKeyframe,
        target_us:  tgt,
        kidx:       kidx,
        cache_slot: -1,
    };
}

// Updates `ctrl` and plans initial instant preview for exact seek command `cmd` on session `s`.
fn worker_plan_exact_seek(
    ctrl: VideoWorkerCtrl&,
    kc:   KeyCache&,
    s:    const AvSession&,
    cmd:  VideoCmd,
) -> ScrubPlan {
    let tgt = if cmd.target_us > 0 { cmd.target_us } else { 0 };
    let kidx = av_peek_seek_keyframe(s, tgt);
    return worker_begin_exact_seek(ctrl, kc, kidx, cmd);
}

// Returns the cacheable MP4 keyframe index when `frm` is a keyframe from `s`, else `-1`.
fn worker_decode_cache_kidx(
    s:   const AvSession&,
    frm: const kometa_video::VideoFrame&,
) -> i64 {
    if s.info.container == AvContainer.Mp4 && frm.keyframe && s.cur_gop_kidx >= 0 {
        return s.cur_gop_kidx;
    }
    return -1;
}

// Records displayed GOP keyframe and session EOS status after emitting a playback/preroll frame.
fn worker_record_decoded_state(
    ctrl:    VideoWorkerCtrl&,
    s:       const AvSession&,
    emitted: bool,
) {
    if emitted && s.info.container == AvContainer.Mp4 && s.cur_gop_kidx >= 0 {
        ctrl.shown_kidx = s.cur_gop_kidx;
    }
    if s.video_eos {
        ctrl.eos = true;
    }
}

// Returns true when pointer drag distance or hold time crosses click-vs-drag threshold for first activation.
fn should_activate_scrub_drag(already_sent: bool, press_x: f32, cur_x: f32, elapsed_us: i64) -> bool {
    guard !already_sent else { return false; }
    let dx = abs(cur_x - press_x);
    return dx >= SCRUB_DRAG_PX_THRESH || elapsed_us >= SCRUB_CLICK_HOLD_US;
}

// Computes an overflow-safe seek target at `digit * 10%` of `dur_us` (`digit` clamped to `0..9`).
fn av_seek_percent(dur_us: i64, digit: i32) -> i64 {
    guard dur_us > 0 else { return 0; }
    var d = digit;
    if d < 0 { d = 0; }
    if d > 9 { d = 9; }
    let d64: i64 = d;
    return (dur_us / 10) * d64 + ((dur_us % 10) * d64) / 10;
}

// Computes backward single-step seek target clamped at `0`, stepping back by at least `40_000` us.
fn av_step_back_target(pos_us: i64, last_dur_us: i64) -> i64 {
    let step = if last_dur_us > STEP_BACK_MIN_US { last_dur_us } else { STEP_BACK_MIN_US };
    if pos_us <= step {
        return 0;
    }
    return pos_us - step;
}

// Returns true when an OSD toast with expiry `expire_us` should be visible at `now_us`.
fn av_osd_is_active(now_us: i64, expire_us: i64) -> bool {
    return expire_us > 0 && now_us >= 0 && now_us <= expire_us;
}
