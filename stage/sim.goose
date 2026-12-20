// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Deterministic seeded simulator covering MSE races, clock skew, track switches, and faults.
namespace kometa_stage;

const SIM_FNV_OFFSET: u64 = 14_695_981_039_346_656_037;
const SIM_FNV_PRIME:  u64 = 1_099_511_628_211;
const SIM_FX_CAP:     i64 = 16;

struct SimReport {
    steps:                i64  = 0,
    effects:              i64  = 0,
    faults:               i64  = 0,
    fallbacks:            i64  = 0,
    drops:                i64  = 0,
    seeks:                i64  = 0,
    switches:             i64  = 0,
    unsupported_rejected: i64  = 0,
    trace_hash:           u64  = SIM_FNV_OFFSET,
    ok:                   bool = true,
}

fn sim_next_u64(rng: u64&) -> u64 {
    rng = rng + 0x9E37_79B9_7F4A_7C15;
    var z = rng;
    z = (z ^ (z >> 30)) * 0xBF58_476D_1CE4_E5B9;
    z = (z ^ (z >> 27)) * 0x94D0_49BB_1331_11EB;
    return z ^ (z >> 31);
}

fn sim_hash_u64(h: u64&, v: u64) {
    h = (h ^ v) * SIM_FNV_PRIME;
}

fn sim_hash_effect(h: u64&, fx: StageEffect) {
    match fx {
        NeedBytes nb => {
            sim_hash_u64(h, 1);
            sim_hash_u64(h, nb.file_off);
            sim_hash_u64(h, nb.min_bytes);
        },
        DecodePacket dp => {
            sim_hash_u64(h, 2);
            sim_hash_u64(h, dp.pkt.off);
            sim_hash_u64(h, dp.pkt.pts_us as! u64);
            sim_hash_u64(h, dp.pkt.epoch);
        },
        PresentFrame pf => {
            sim_hash_u64(h, 3);
            sim_hash_u64(h, pf.pts_us as! u64);
            sim_hash_u64(h, if pf.drop_late { 1 } else { 0 });
        },
        WaitUntil wu => {
            sim_hash_u64(h, 4);
            sim_hash_u64(h, wu.wake_ns);
        },
        FlushDecoder _ => {
            sim_hash_u64(h, 5);
        },
        SeekToKeyframe sk => {
            sim_hash_u64(h, 6);
            sim_hash_u64(h, sk.key_pts_us as! u64);
            sim_hash_u64(h, sk.file_off);
        },
        EmitSubtitle es => {
            sim_hash_u64(h, 7);
            sim_hash_u64(h, es.cue_idx);
            sim_hash_u64(h, es.start_us as! u64);
        },
        SwitchAudioTrack sw => {
            sim_hash_u64(h, 8);
            sim_hash_u64(h, sw.index);
            sim_hash_u64(h, sw.resync_pts_us as! u64);
        },
        RecoverFallbackClock rf => {
            sim_hash_u64(h, 9);
            sim_hash_u64(h, rf.wall_ns);
        },
        Fault ft => {
            sim_hash_u64(h, 10);
            match ft.status {
                Unsupported => { sim_hash_u64(h, 101); },
                InvalidArg => { sim_hash_u64(h, 102); },
                BufferOverflow => { sim_hash_u64(h, 103); },
                DemuxError => { sim_hash_u64(h, 104); },
                _ => { sim_hash_u64(h, 100); },
            }
        },
    }
}

fn sim_is_flush_video(fx: StageEffect) -> bool {
    match fx {
        FlushDecoder fl => { return fl.track == TrackRole.Video; },
        _ => { return false; },
    }
}

fn sim_is_seek_video(fx: StageEffect) -> bool {
    match fx {
        SeekToKeyframe sk => { return sk.track == TrackRole.Video; },
        _ => { return false; },
    }
}

fn sim_is_unsupported(fx: StageEffect) -> bool {
    match fx {
        Fault ft => { return ft.status == StageStatus.Unsupported; },
        _ => { return false; },
    }
}

fn sim_check_post_state(
    st:         const StageState&,
    rep:        SimReport&,
    n:          i64,
    prev_media: i64,
    was_closed: bool,
    is_reopen:  bool,
    is_tick:    bool,
) {
    let closed_leak = was_closed && !is_reopen && n != 0;
    let buf_over = st.video.buffered_bytes > STAGE_MAX_BUF_BYTES || st.audio.buffered_bytes > STAGE_MAX_BUF_BYTES;
    let bad_speed = st.clock.speed_milli < STAGE_SPEED_MIN_MILLI || st.clock.speed_milli > STAGE_SPEED_MAX_MILLI;
    let clock_back = is_tick && !was_closed && st.clock.last_emitted_us < prev_media;
    if closed_leak || buf_over || bad_speed || clock_back {
        rep.ok = false;
    }
}

fn sim_record_effect(
    rep:             SimReport&,
    fx:              StageEffect,
    is_seek:         bool,
    saw_flush:       bool&,
    saw_unsupported: bool&,
) {
    sim_hash_effect(rep.trace_hash, fx);
    if sim_is_flush_video(fx) {
        saw_flush = true;
    }
    if is_seek && sim_is_seek_video(fx) && !saw_flush {
        rep.ok = false;
    }
    match fx {
        RecoverFallbackClock _ => { rep.fallbacks += 1; },
        PresentFrame pf => { if pf.drop_late { rep.drops += 1; } },
        Fault ft => {
            rep.faults += 1;
            if ft.status == StageStatus.Unsupported {
                saw_unsupported = true;
                rep.unsupported_rejected += 1;
            }
        },
        _ => {},
    }
}

fn sim_step_and_check(
    st:         StageState&,
    rep:        SimReport&,
    input:      StageInput,
    fx_buf:     StageEffect[:],
    was_closed: bool,
    is_reopen:  bool,
    is_seek:    bool,
    is_tick:    bool,
    is_pl:      bool,
) {
    let prev_media = st.clock.last_emitted_us;
    let n = step(st, input, fx_buf);
    rep.steps += 1;
    rep.effects += n;
    sim_check_post_state(st, rep, n, prev_media, was_closed, is_reopen, is_tick);

    var saw_flush = false;
    var saw_unsupported = false;
    for i in n {
        sim_record_effect(rep, fx_buf[i], is_seek, saw_flush, saw_unsupported);
    }
    if is_pl && !was_closed && !saw_unsupported {
        rep.ok = false;
    }
}

struct SimCtx {
    rng:         u64                     = 0,
    st:          StageState              = StageState { .. },
    rep:         SimReport               = SimReport { .. },
    fx_buf:      StageEffect[SIM_FX_CAP] = [StageEffect.Fault { status: StageStatus.Ok }; SIM_FX_CAP],
    now_ns:      u64                     = 1_000_000,
    audio_hw_us: i64                     = 0,
    next_pts_us: i64                     = 0,
    next_off:    u32                     = 0,
    closed:      bool                    = false,
}

fn sim_op_append(ctx: SimCtx&, r: u64) {
    // Asymmetric MSE video/audio append, sometimes overflowing or empty EOS.
    let is_vid = ((r >> 16) & 1) == 0;
    let track = if is_vid { TrackRole.Video } else { TrackRole.Audio };
    let seg_len: u32 = if ((r >> 20) % 16) == 0 {
        STAGE_MAX_BUF_BYTES
    } else {
        32_768 + (((r >> 24) % 98_304) as! u32)
    };
    let base = if ((r >> 32) % 8) == 0 && ctx.next_pts_us > 50_000 { ctx.next_pts_us - 40_000 } else { ctx.next_pts_us };
    sim_step_and_check(
        ctx.st, ctx.rep,
        StageInput.AppendSegment { track: track, off: ctx.next_off, len: seg_len, base_pts_us: base, now_ns: ctx.now_ns, eos: false },
        ctx.fx_buf[..], ctx.closed, false, false, false, false,
    );
    ctx.next_off += 4096;
}

fn sim_op_packet(ctx: SimCtx&, r: u64) {
    // Normal, stale-epoch, or truncated/non-monotonic DTS packets.
    let stale = ((r >> 17) % 7) == 0;
    let bad_dts = ((r >> 21) % 9) == 0;
    let is_kf = ((r >> 25) % 4) == 0;
    let is_audio = ((r >> 28) % 3) == 0;
    let ep = if stale && ctx.st.discontinuity_epoch > 0 { ctx.st.discontinuity_epoch - 1 } else { ctx.st.discontinuity_epoch };
    let dts = if bad_dts { -500 } else { ctx.next_pts_us };
    let fl: u8 = if is_kf { PKT_FLAG_KEYFRAME } else { 0 };
    let pkt = PacketSpan {
        track:     if is_audio { TrackRole.Audio } else { TrackRole.Video },
        container: ctx.st.container,
        codec:     if is_audio { CodecTag.Aac } else { CodecTag.H264 },
        off:       ctx.next_off,
        len:       16_384,
        pts_us:    ctx.next_pts_us,
        dts_us:    dts,
        dur_us:    33_333,
        epoch:     ep,
        flags:     fl,
    };
    sim_step_and_check(ctx.st, ctx.rep, StageInput.PacketReady { pkt: pkt }, ctx.fx_buf[..], ctx.closed, false, false, false, false);
    if !bad_dts && !stale {
        ctx.next_pts_us += 33_333;
    }
    ctx.next_off += 1024;
}

fn sim_op_clock_tick(ctx: SimCtx&, r: u64) {
    // Clock skew, +/-10s jump, stall, valid->invalid->valid, and speed clamp extremes.
    let mode = (r >> 19) % 5;
    var a_valid = true;
    if mode == 0 {
        a_valid = false;
    } else if mode == 1 {
        ctx.audio_hw_us += 10_000_000;
    } else if mode == 2 {
        ctx.audio_hw_us = if ctx.audio_hw_us > 1_000_000 { ctx.audio_hw_us - 1_000_000 } else { -100 };
    } else {
        ctx.audio_hw_us += 25_000;
    }
    let raw_sp: u16 = match ((r >> 27) % 4) {
        0 => 100,
        1 => 8000,
        2 => 1500,
        _ => 1000,
    };
    sim_step_and_check(
        ctx.st, ctx.rep,
        StageInput.ClockTick { audio_hw_us: ctx.audio_hw_us, audio_valid: a_valid, wall_ns: ctx.now_ns, speed_milli: raw_sp },
        ctx.fx_buf[..], ctx.closed, false, false, true, false,
    );
}

fn sim_op_seek(ctx: SimCtx&, r: u64) {
    let tgt = ((r >> 15) % 130_000_000) as! i64;
    let seek_t = if ((r >> 33) & 1) == 0 { tgt } else { -5000 };
    ctx.rep.seeks += 1;
    sim_step_and_check(
        ctx.st, ctx.rep,
        StageInput.Seek { target_us: seek_t, accurate: ((r >> 34) & 1) == 0, now_ns: ctx.now_ns },
        ctx.fx_buf[..], ctx.closed, false, true, false, false,
    );
    ctx.next_pts_us = if seek_t > 0 { seek_t } else { 0 };
}

fn sim_op_switch_track(ctx: SimCtx&, r: u64) {
    let sw_role = match ((r >> 18) % 3) {
        0 => TrackRole.Video,
        1 => TrackRole.Audio,
        _ => TrackRole.Subtitle,
    };
    ctx.rep.switches += 1;
    sim_step_and_check(
        ctx.st, ctx.rep,
        StageInput.SwitchTrack { track: sw_role, index: ((r >> 22) % 4) as! u16, target_pts_us: ctx.next_pts_us },
        ctx.fx_buf[..], ctx.closed, false, false, false, false,
    );
}

fn sim_op_stream_fault(ctx: SimCtx&, r: u64) {
    let fcode = if ((r >> 16) & 1) == 0 { DemuxStatusTag.Corrupted } else { DemuxStatusTag.NeedMoreInput };
    sim_step_and_check(
        ctx.st, ctx.rep,
        StageInput.StreamFault { track: TrackRole.Video, code: fcode },
        ctx.fx_buf[..], ctx.closed, false, false, false, false,
    );
}

fn sim_op_cmd_or_reopen(ctx: SimCtx&, r: u64) {
    let cmd_sel = (r >> 14) % 5;
    if cmd_sel == 0 {
        sim_step_and_check(
            ctx.st, ctx.rep,
            StageInput.PlaybackCmd { cmd: StageCmd.SetAbLoop { a_us: 50_000, b_us: 50_000 } },
            ctx.fx_buf[..], ctx.closed, false, false, false, false,
        );
    } else if cmd_sel == 1 {
        sim_step_and_check(
            ctx.st, ctx.rep,
            StageInput.PlaybackCmd { cmd: StageCmd.Pause },
            ctx.fx_buf[..], ctx.closed, false, false, false, false,
        );
    } else if cmd_sel == 2 {
        sim_step_and_check(
            ctx.st, ctx.rep,
            StageInput.PlaybackCmd { cmd: StageCmd.Play },
            ctx.fx_buf[..], ctx.closed, false, false, false, false,
        );
    } else if cmd_sel == 3 {
        sim_step_and_check(
            ctx.st, ctx.rep,
            StageInput.PlaybackCmd { cmd: StageCmd.Close },
            ctx.fx_buf[..], ctx.closed, false, false, false, false,
        );
        ctx.closed = true;
    } else {
        sim_step_and_check(
            ctx.st, ctx.rep,
            StageInput.OpenStream {
                container:   ContainerTag.Mp4,
                video_codec: CodecTag.Av1,
                audio_codec: CodecTag.Opus,
                duration_us: 60_000_000,
                now_ns:      ctx.now_ns,
            },
            ctx.fx_buf[..], ctx.closed, true, false, false, false,
        );
        ctx.closed = false;
        ctx.next_pts_us = 0;
        ctx.audio_hw_us = 0;
    }
}

fn sim_op_playlist(ctx: SimCtx&, r: u64) {
    let fmt = if ((r >> 12) & 1) == 0 { PlaylistFormat.M3u8 } else { PlaylistFormat.Xmltv };
    sim_step_and_check(
        ctx.st, ctx.rep,
        StageInput.PlaylistText { kind: fmt, off: 0, len: 128 },
        ctx.fx_buf[..], ctx.closed, false, false, false, true,
    );
}

fn sim_run_one_step(ctx: SimCtx&) {
    let r = sim_next_u64(ctx.rng);
    let op = r % 12;
    ctx.now_ns += 16_667_000 + ((r >> 8) % 20_000_000);

    if op <= 1 {
        sim_op_append(ctx, r);
    } else if op <= 4 {
        sim_op_packet(ctx, r);
    } else if op <= 6 {
        sim_op_clock_tick(ctx, r);
    } else if op == 7 {
        sim_op_seek(ctx, r);
    } else if op == 8 {
        sim_op_switch_track(ctx, r);
    } else if op == 9 {
        sim_op_stream_fault(ctx, r);
    } else if op == 10 {
        sim_op_cmd_or_reopen(ctx, r);
    } else {
        sim_op_playlist(ctx, r);
    }
}

// Runs a deterministic fault simulation for `seed` across `total_steps` events.
fn run_sim(seed: u64, total_steps: i64) -> SimReport {
    var ctx = SimCtx { rng: seed, .. };

    let open_in = StageInput.OpenStream {
        container:   if (sim_next_u64(ctx.rng) & 1) == 0 { ContainerTag.Mp4 } else { ContainerTag.Webm },
        video_codec: CodecTag.H264,
        audio_codec: CodecTag.Aac,
        duration_us: 120_000_000,
        now_ns:      ctx.now_ns,
    };
    sim_step_and_check(ctx.st, ctx.rep, open_in, ctx.fx_buf[..], false, true, false, false, false);

    // Explicitly exercise PlaylistText Unsupported rejection early on every seed.
    let pl_fmt = if (seed & 1) == 0 { PlaylistFormat.M3u8 } else { PlaylistFormat.Xmltv };
    sim_step_and_check(
        ctx.st, ctx.rep,
        StageInput.PlaylistText { kind: pl_fmt, off: 0, len: 64 },
        ctx.fx_buf[..], false, false, false, false, true,
    );

    let steps_to_run = if total_steps > 0 { total_steps } else { 1 };
    for _ in steps_to_run {
        sim_run_one_step(ctx);
    }
    return ctx.rep;
}
