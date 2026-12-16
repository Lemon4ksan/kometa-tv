// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av ctrl tests ok

import std;
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.1.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import av from "../av";

fn fill_pattern(buf: u8[:], val: u8) {
    for i in buf.len {
        buf[i] = val;
    }
}

fn check_slot_bytes(kc: const kometa_av::KeyCache&, slot_idx: i64, kidx: i64, expect_val: u8) {
    let pix, sl, ok = kometa_av::key_cache_slot_slice(kc, slot_idx);
    assert(ok && sl.valid && sl.kidx == kidx);
    assert(pix.len > 0 && pix[0] == expect_val && pix[pix.len - 1] == expect_val);
}

fn test_key_cache_lru_and_budget() {
    var kc = kometa_av::KeyCache { .. };
    var frame: u8[256] = [0; 256];

    // Fill all 16 slots (`kidx = 0..15`).
    for k in 16 {
        fill_pattern(frame[..], (k + 1) as! u8);
        kometa_av::key_cache_put(kc, k, k * 1000, 1000, 8, 8, frame[..]);
    }
    assert(kc.cap_slots == 16 && kc.frame_bytes == 256);

    // Touch `kidx = 0` so `kidx = 1` becomes LRU victim.
    let s0 = kometa_av::key_cache_find(kc, 0);
    assert(s0 >= 0);
    fill_pattern(frame[..], 99);
    kometa_av::key_cache_put(kc, 16, 16_000, 1000, 8, 8, frame[..]);

    assert(kometa_av::key_cache_find(kc, 1) < 0);
    let s0_after = kometa_av::key_cache_find(kc, 0);
    let s16 = kometa_av::key_cache_find(kc, 16);
    assert(s0_after >= 0 && s16 >= 0);
    check_slot_bytes(kc, s0_after, 0, 1);
    check_slot_bytes(kc, s16, 16, 99);

    // Budget cap: 8 MiB frames -> 8 slots (`64 MiB`), minimum floor is 2 slots for huge frames.
    kometa_av::key_cache_init(kc, 8_388_608);
    assert(kc.cap_slots == 8 && kc.data.len == 67_108_864);
    kometa_av::key_cache_init(kc, 40_000_000);
    assert(kc.cap_slots == 2 && kc.data.len == 80_000_000);

    // Reject oversized dimensions (> 8192) and negative kidx / empty slices.
    var bad_frm = kometa_video::VideoFrame { width: 8193, height: 4, .. };
    var rgba_tmp: u8[>..] = [];
    let _, _, _, conv_ok = kometa_av::convert_frame_to_rgba(bad_frm, rgba_tmp);
    assert(!conv_ok && rgba_tmp.len == 0);
    kometa_av::key_cache_init(kc, 256);
    kometa_av::key_cache_put(kc, -1, 0, 1000, 8, 8, frame[..]);
    assert(kometa_av::key_cache_pick_victim(kc) == 0);
}

fn test_key_cache_resolution_change_reinit() {
    var kc = kometa_av::KeyCache { .. };
    var f256: u8[256] = [0x11; 256];
    kometa_av::key_cache_put(kc, 5, 500, 33, 8, 8, f256[..]);
    assert(kometa_av::key_cache_find(kc, 5) == 0);
    assert(kc.cap_slots == 16 && kc.frame_bytes == 256);

    // Changing frame byte size re-initializes slots cleanly and resizes backing storage directly.
    var f512: u8[512] = [0xAB; 512];
    kometa_av::key_cache_put(kc, 2, 200, 40, 16, 8, f512[..]);
    assert(kc.cap_slots == 16 && kc.frame_bytes == 512 && kc.data.len == 16 * 512);
    assert(kometa_av::key_cache_find(kc, 5) < 0);
    let slot2 = kometa_av::key_cache_find(kc, 2);
    assert(slot2 == 0);
    check_slot_bytes(kc, slot2, 2, 0xAB);
    let pix, sl, ok = kometa_av::key_cache_slot_slice(kc, slot2);
    assert(ok && pix.len == 512 && sl.pts_us == 200 && sl.dur_us == 40 && sl.width == 16 && sl.height == 8);
}

fn test_worker_ctrl_coalescing_and_epochs() {
    var ctrl = kometa_av::VideoWorkerCtrl { epoch: 2, playing: true, .. };

    // ScrubPreview coalesces in place: newest target/epoch wins.
    kometa_av::worker_accept_cmd(ctrl, kometa_av::VideoCmd {
        epoch: 3, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: 100_000, playing: false,
    });
    kometa_av::worker_accept_cmd(ctrl, kometa_av::VideoCmd {
        epoch: 4, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: 250_000, playing: false,
    });
    assert(ctrl.has_pending_cmd && ctrl.pending_cmd.epoch == 4 && ctrl.pending_cmd.target_us == 250_000);

    // Stale SetPlaying (`epoch < ctrl.epoch`) is ignored; current/newer updates playing & ExactSeek.playing.
    kometa_av::worker_accept_cmd(ctrl, kometa_av::VideoCmd {
        epoch: 1, kind: kometa_av::VideoCmdKind.SetPlaying, target_us: 0, playing: false,
    });
    assert(ctrl.playing);

    kometa_av::worker_accept_cmd(ctrl, kometa_av::VideoCmd {
        epoch: 5, kind: kometa_av::VideoCmdKind.ExactSeek, target_us: 500_000, playing: true,
    });
    kometa_av::worker_accept_cmd(ctrl, kometa_av::VideoCmd {
        epoch: 5, kind: kometa_av::VideoCmdKind.SetPlaying, target_us: 0, playing: false,
    });
    assert(!ctrl.playing && ctrl.has_pending_cmd && !ctrl.pending_cmd.playing);

    let popped, got = kometa_av::worker_take_pending_cmd(ctrl);
    assert(got && popped.kind == kometa_av::VideoCmdKind.ExactSeek && !popped.playing && !ctrl.has_pending_cmd);

    // Quit wins over queued ScrubPreview/ExactSeek commands.
    kometa_av::worker_accept_cmd(ctrl, kometa_av::VideoCmd {
        epoch: 6, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: 700_000, playing: false,
    });
    kometa_av::worker_accept_cmd(ctrl, kometa_av::VideoCmd {
        epoch: 0, kind: kometa_av::VideoCmdKind.Quit, target_us: 0, playing: false,
    });
    assert(ctrl.quit && !ctrl.has_pending_cmd);
}

fn test_scrub_plan_shown_kidx_and_exact_seek() {
    var ctrl = kometa_av::VideoWorkerCtrl { .. };
    var kc = kometa_av::KeyCache { .. };
    var pix: u8[64] = [0x3C; 64];

    // Clamp & ratio math.
    assert(kometa_av::clamp_seek_target(1_000_000, -50) == 0);
    assert(kometa_av::clamp_seek_target(1_000_000, 1_500_000) == 1_000_000);
    assert(kometa_av::seek_target_from_ratio(1_000_000, 0.25) == 250_000);
    assert(kometa_av::seek_target_from_ratio(0, 0.5) == 0);

    // WebM path (`kidx < 0`) plans WebmScrub and updates epoch + playing.
    let wplan = kometa_av::worker_plan_scrub_for_kidx(ctrl, kc, -1, kometa_av::VideoCmd {
        epoch: 2, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: -10, playing: false,
    });
    assert(wplan.action == kometa_av::ScrubAction.WebmScrub && wplan.target_us == 0);
    assert(ctrl.epoch == 2 && !ctrl.playing);

    // Unseen GOP keyframe plans DecodeKeyframe, then same-GOP scrub returns NoOpSameGop.
    let dplan = kometa_av::worker_plan_scrub_for_kidx(ctrl, kc, 12, kometa_av::VideoCmd {
        epoch: 3, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: 400_000, playing: false,
    });
    assert(dplan.action == kometa_av::ScrubAction.DecodeKeyframe && dplan.kidx == 12);
    kometa_av::key_cache_put(kc, 12, 380_000, 33_333, 4, 4, pix[..]);
    kometa_av::worker_record_keyframe_shown(ctrl, 12);

    let noop = kometa_av::worker_plan_scrub_for_kidx(ctrl, kc, 12, kometa_av::VideoCmd {
        epoch: 4, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: 420_000, playing: false,
    });
    assert(noop.action == kometa_av::ScrubAction.NoOpSameGop && noop.kidx == 12);

    // Move to another GOP, then scrub back to 12 -> CacheHit.
    kometa_av::worker_record_keyframe_shown(ctrl, 24);
    let cplan = kometa_av::worker_plan_scrub_for_kidx(ctrl, kc, 12, kometa_av::VideoCmd {
        epoch: 5, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: 390_000, playing: false,
    });
    assert(cplan.action == kometa_av::ScrubAction.CacheHit && cplan.cache_slot >= 0);

    // ExactSeek resets eos, updates playing/epoch, and avoids duplicate preview on shown_kidx.
    ctrl.eos = true;
    let e_same = kometa_av::worker_begin_exact_seek(ctrl, kc, 24, kometa_av::VideoCmd {
        epoch: 6, kind: kometa_av::VideoCmdKind.ExactSeek, target_us: 800_000, playing: true,
    });
    assert(e_same.action == kometa_av::ScrubAction.NoOpSameGop && ctrl.epoch == 6 && ctrl.playing && !ctrl.eos);

    let e_hit = kometa_av::worker_begin_exact_seek(ctrl, kc, 12, kometa_av::VideoCmd {
        epoch: 7, kind: kometa_av::VideoCmdKind.ExactSeek, target_us: 390_000, playing: false,
    });
    assert(e_hit.action == kometa_av::ScrubAction.CacheHit && ctrl.epoch == 7 && !ctrl.playing);
}

fn test_webm_wait_throttle_and_preemption() {
    assert(kometa_av::worker_webm_scrub_wait_ms(0, 500_000) == 0);
    assert(kometa_av::worker_webm_scrub_wait_ms(100_000, 220_000) == 0);
    assert(kometa_av::worker_webm_scrub_wait_ms(100_000, 100_001) == 120);
    assert(kometa_av::worker_webm_scrub_wait_ms(100_000, 219_500) == 1);

    var ctrl = kometa_av::VideoWorkerCtrl { epoch: 3, .. };
    var cur_cmd = kometa_av::VideoCmd {
        epoch: 3, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: 100_000, playing: false,
    };

    // Newer ScrubPreview coalesces into `cur_cmd` and keeps waiting (`true`).
    let keep1 = kometa_av::worker_accept_webm_wait_cmd(ctrl, cur_cmd, kometa_av::VideoCmd {
        epoch: 4, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: 350_000, playing: false,
    });
    assert(keep1 && cur_cmd.epoch == 4 && cur_cmd.target_us == 350_000 && ctrl.epoch == 4 && !ctrl.has_pending_cmd);

    // ExactSeek interrupts WebM throttle wait (`false`) and remains queued.
    let keep2 = kometa_av::worker_accept_webm_wait_cmd(ctrl, cur_cmd, kometa_av::VideoCmd {
        epoch: 5, kind: kometa_av::VideoCmdKind.ExactSeek, target_us: 400_000, playing: true,
    });
    assert(!keep2 && ctrl.has_pending_cmd && ctrl.pending_cmd.kind == kometa_av::VideoCmdKind.ExactSeek);

    // Quit interrupts wait and drops queued ExactSeek.
    let keep3 = kometa_av::worker_accept_webm_wait_cmd(ctrl, cur_cmd, kometa_av::VideoCmd {
        epoch: 0, kind: kometa_av::VideoCmdKind.Quit, target_us: 0, playing: false,
    });
    assert(!keep3 && ctrl.quit && !ctrl.has_pending_cmd);
}

fn test_decoded_state_and_seq_helpers() {
    var ctrl = kometa_av::VideoWorkerCtrl { .. };
    assert(kometa_av::worker_next_seq(ctrl) == 1);
    assert(kometa_av::worker_next_seq(ctrl) == 2);

    var sess = kometa_av::AvSession { .. };
    sess.info.container = kometa_av::AvContainer.Mp4;
    sess.cur_gop_kidx = 7;
    sess.video_eos = true;
    var kf_frm = kometa_video::VideoFrame { keyframe: true, .. };
    var p_frm = kometa_video::VideoFrame { keyframe: false, .. };
    assert(kometa_av::worker_decode_cache_kidx(sess, kf_frm) == 7);
    assert(kometa_av::worker_decode_cache_kidx(sess, p_frm) < 0);

    kometa_av::worker_record_decoded_state(ctrl, sess, true);
    assert(ctrl.shown_kidx == 7 && ctrl.eos);
}

fn test_scrub_drag_threshold() {
    assert(kometa_av::SCRUB_CLICK_HOLD_US == 110_000);
    assert(kometa_av::SCRUB_DRAG_PX_THRESH == 3.0);

    // Quick click (< 3.0 px in either direction and < 110_000 us) stays false.
    assert(!kometa_av::should_activate_scrub_drag(false, 100.0, 100.0, 0));
    assert(!kometa_av::should_activate_scrub_drag(false, 100.0, 102.9, 109_999));
    assert(!kometa_av::should_activate_scrub_drag(false, 100.0, 97.1, 50_000));
    assert(!kometa_av::should_activate_scrub_drag(false, 100.0, 100.0, -500));

    // Movement >= 3.0 px in either direction activates immediately.
    assert(kometa_av::should_activate_scrub_drag(false, 100.0, 103.0, 0));
    assert(kometa_av::should_activate_scrub_drag(false, 100.0, 97.0, 0));
    assert(kometa_av::should_activate_scrub_drag(false, 100.0, 120.5, 15_000));

    // Hold >= 110_000 us activates even without pointer movement.
    assert(kometa_av::should_activate_scrub_drag(false, 100.0, 100.0, 110_000));
    assert(kometa_av::should_activate_scrub_drag(false, 100.0, 101.5, 250_000));

    // Already sent suppresses duplicate activation while caller's sent flag stays true.
    var sent = false;
    sent = sent || kometa_av::should_activate_scrub_drag(sent, 100.0, 100.0, 50_000);
    assert(!sent);
    sent = sent || kometa_av::should_activate_scrub_drag(sent, 100.0, 103.0, 50_000);
    assert(sent);
    assert(!kometa_av::should_activate_scrub_drag(sent, 100.0, 100.0, 0));
    assert(!kometa_av::should_activate_scrub_drag(sent, 100.0, 150.0, 500_000));
    assert(sent);
}

fn test_step_frame_and_pure_helpers() {
    // StepFrame sets playing = false, updates epoch, and queues pending command.
    var ctrl = kometa_av::VideoWorkerCtrl { epoch: 2, playing: true, .. };
    kometa_av::worker_accept_cmd(ctrl, kometa_av::VideoCmd {
        epoch: 7, kind: kometa_av::VideoCmdKind.StepFrame, target_us: 0, playing: true,
    });
    assert(!ctrl.playing && ctrl.epoch == 7 && ctrl.has_pending_cmd);
    assert(ctrl.pending_cmd.kind == kometa_av::VideoCmdKind.StepFrame);

    // Stale SetPlaying (`epoch < 7`) cannot unpause after StepFrame updated epoch.
    kometa_av::worker_accept_cmd(ctrl, kometa_av::VideoCmd {
        epoch: 6, kind: kometa_av::VideoCmdKind.SetPlaying, target_us: 0, playing: true,
    });
    assert(!ctrl.playing);

    let step_cmd, got_step = kometa_av::worker_take_pending_cmd(ctrl);
    assert(got_step && step_cmd.kind == kometa_av::VideoCmdKind.StepFrame && !ctrl.has_pending_cmd);

    // StepFrame preempts WebM scrub throttle wait.
    var cur_cmd = kometa_av::VideoCmd {
        epoch: 7, kind: kometa_av::VideoCmdKind.ScrubPreview, target_us: 100_000, playing: false,
    };
    let keep = kometa_av::worker_accept_webm_wait_cmd(ctrl, cur_cmd, kometa_av::VideoCmd {
        epoch: 8, kind: kometa_av::VideoCmdKind.StepFrame, target_us: 0, playing: false,
    });
    assert(!keep && ctrl.epoch == 8 && !ctrl.playing && ctrl.has_pending_cmd);
    assert(ctrl.pending_cmd.kind == kometa_av::VideoCmdKind.StepFrame);

    // av_seek_percent (`0..9` -> `0%..90%`, clamped and overflow-safe).
    assert(kometa_av::av_seek_percent(0, 5) == 0);
    assert(kometa_av::av_seek_percent(-100, 5) == 0);
    assert(kometa_av::av_seek_percent(10_000_000, 0) == 0);
    assert(kometa_av::av_seek_percent(10_000_000, 1) == 1_000_000);
    assert(kometa_av::av_seek_percent(10_000_000, 5) == 5_000_000);
    assert(kometa_av::av_seek_percent(10_000_000, 9) == 9_000_000);
    assert(kometa_av::av_seek_percent(10_000_000, -1) == 0);
    assert(kometa_av::av_seek_percent(10_000_000, 12) == 9_000_000);
    assert(kometa_av::av_seek_percent(105, 3) == 31);
    let max_i64: i64 = 9_223_372_036_854_775_807;
    assert(kometa_av::av_seek_percent(max_i64, 9) == 8_301_034_833_169_298_226);

    // av_step_back_target (`max(0, pos_us - max(last_dur_us, 40_000))`).
    assert(kometa_av::av_step_back_target(100_000, 16_667) == 60_000);
    assert(kometa_av::av_step_back_target(100_000, 0) == 60_000);
    assert(kometa_av::av_step_back_target(100_000, -500) == 60_000);
    assert(kometa_av::av_step_back_target(100_000, 50_000) == 50_000);
    assert(kometa_av::av_step_back_target(40_000, 16_667) == 0);
    assert(kometa_av::av_step_back_target(20_000, 16_667) == 0);
    assert(kometa_av::av_step_back_target(-50, 16_667) == 0);
    assert(kometa_av::av_step_back_target(100_000, max_i64) == 0);

    // av_osd_is_active.
    assert(!kometa_av::av_osd_is_active(0, 0));
    assert(!kometa_av::av_osd_is_active(100, 0));
    assert(!kometa_av::av_osd_is_active(100, -1));
    assert(!kometa_av::av_osd_is_active(-1, 1000));
    assert(kometa_av::av_osd_is_active(0, 1000));
    assert(kometa_av::av_osd_is_active(1000, 1000));
    assert(!kometa_av::av_osd_is_active(1001, 1000));
}

fn main() {
    test_key_cache_lru_and_budget();
    test_key_cache_resolution_change_reinit();
    test_worker_ctrl_coalescing_and_epochs();
    test_scrub_plan_shown_kidx_and_exact_seek();
    test_webm_wait_throttle_and_preemption();
    test_decoded_state_and_seq_helpers();
    test_scrub_drag_threshold();
    test_step_frame_and_pure_helpers();
    print("av ctrl tests ok\n");
}
