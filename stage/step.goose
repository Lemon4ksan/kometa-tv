// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure state transition function unifying playback lifecycle, MSE watermarks, and epoch gating.
namespace kometa_stage;

fn stage_emit(out_fx: StageEffect[:], count: i64&, fx: StageEffect) -> bool {
    guard count >= 0 && count < out_fx.len else { return false; }
    out_fx[count] = fx;
    count += 1;
    return true;
}

fn stage_has_video(st: const StageState&) -> bool {
    return st.video.codec != CodecTag.Unknown;
}

fn stage_has_audio(st: const StageState&) -> bool {
    return st.audio.codec != CodecTag.Unknown;
}

fn stage_buffers_ready(st: const StageState&) -> bool {
    let v_ok = !stage_has_video(st) || st.video.eos || st.video.buffered_bytes >= st.video.low_water;
    let a_ok = !stage_has_audio(st) || st.audio.eos || st.audio.buffered_bytes >= st.audio.low_water;
    return v_ok && a_ok;
}

fn stage_all_eos(st: const StageState&) -> bool {
    let v_done = !stage_has_video(st) || st.video.eos;
    let a_done = !stage_has_audio(st) || st.audio.eos;
    return v_done && a_done;
}

fn stage_handle_open(
    st:          StageState&,
    container:   ContainerTag,
    video_codec: CodecTag,
    audio_codec: CodecTag,
    duration_us: i64,
    now_ns:      u64,
    out_fx:      StageEffect[:],
    count:       i64&,
) {
    let next_epoch = st.discontinuity_epoch + 1;
    st = StageState {
        phase:               StagePhase.Probing,
        container:           container,
        duration_us:         if duration_us > 0 { duration_us } else { 0 },
        discontinuity_epoch: next_epoch,
        close_emitted:       false,
        now_ns:              now_ns,
        ..
    };
    st.video.codec = video_codec;
    st.audio.codec = audio_codec;
    clock_reset(st.clock, audio_codec != CodecTag.Unknown, 0, now_ns);
    if video_codec != CodecTag.Unknown {
        let _ = stage_emit(out_fx, count, StageEffect.NeedBytes {
            track:     TrackRole.Video,
            file_off:  0,
            min_bytes: st.video.low_water,
        });
    } else if audio_codec != CodecTag.Unknown {
        let _ = stage_emit(out_fx, count, StageEffect.NeedBytes {
            track:     TrackRole.Audio,
            file_off:  0,
            min_bytes: st.audio.low_water,
        });
    }
}

fn stage_emit_need_bytes_if_low(
    tr:     const TrackWatermark&,
    track:  TrackRole,
    off:    u32,
    out_fx: StageEffect[:],
    count:  i64&,
) {
    if tr.buffered_bytes < tr.low_water && !tr.eos {
        let _ = stage_emit(out_fx, count, StageEffect.NeedBytes {
            track:     track,
            file_off:  off,
            min_bytes: tr.low_water - tr.buffered_bytes,
        });
    }
}

fn stage_update_append_pts(
    st:          StageState&,
    tr:          TrackWatermark&,
    track:       TrackRole,
    base_pts_us: i64,
    out_fx:      StageEffect[:],
    count:       i64&,
) {
    guard base_pts_us >= 0 else { return; }
    // Negative segment base jump marks a timeline discontinuity in split MSE feeds.
    if tr.last_pts_us >= 0 && base_pts_us < tr.last_pts_us {
        st.discontinuity_epoch += 1;
        tr.last_pts_us = base_pts_us;
        tr.last_dts_us = -1;
        let _ = stage_emit(out_fx, count, StageEffect.FlushDecoder { track: track });
    } else if tr.last_pts_us < 0 {
        tr.last_pts_us = base_pts_us;
    }
}

fn stage_append_track(
    st:          StageState&,
    tr:          TrackWatermark&,
    track:       TrackRole,
    off:         u32,
    len:         u32,
    base_pts_us: i64,
    eos:         bool,
    out_fx:      StageEffect[:],
    count:       i64&,
) {
    if len > STAGE_MAX_BUF_BYTES || tr.buffered_bytes > STAGE_MAX_BUF_BYTES - len {
        st.fault_count += 1;
        let _ = stage_emit(out_fx, count, StageEffect.Fault { status: StageStatus.BufferOverflow });
        return;
    }
    tr.buffered_bytes += len;
    if eos {
        tr.eos = true;
    }
    stage_update_append_pts(st, tr, track, base_pts_us, out_fx, count);
    if st.phase == StagePhase.Probing || st.phase == StagePhase.Buffering {
        if stage_buffers_ready(st) {
            st.phase = if st.clock.paused { StagePhase.Paused } else { StagePhase.Playing };
            return;
        }
        st.phase = StagePhase.Buffering;
    }
    stage_emit_need_bytes_if_low(tr, track, off, out_fx, count);
}

fn stage_handle_append(
    st:          StageState&,
    track:       TrackRole,
    off:         u32,
    len:         u32,
    base_pts_us: i64,
    now_ns:      u64,
    eos:         bool,
    out_fx:      StageEffect[:],
    count:       i64&,
) {
    if now_ns > st.now_ns {
        st.now_ns = now_ns;
    }
    match track {
        Video => {
            var tr = st.video;
            stage_append_track(st, tr, track, off, len, base_pts_us, eos, out_fx, count);
            st.video = tr;
        },
        Audio => {
            var tr = st.audio;
            stage_append_track(st, tr, track, off, len, base_pts_us, eos, out_fx, count);
            st.audio = tr;
        },
        Subtitle => {
            var tr = st.sub;
            stage_append_track(st, tr, track, off, len, base_pts_us, eos, out_fx, count);
            st.sub = tr;
        },
    }
}

fn stage_update_track_on_packet(tr: TrackWatermark&, pkt: const PacketSpan&) -> bool {
    if pkt.dts_us < 0 || (tr.last_dts_us >= 0 && pkt.dts_us < tr.last_dts_us) {
        return false;
    }
    tr.last_dts_us = pkt.dts_us;
    tr.last_pts_us = pkt.pts_us;
    tr.fault_streak = 0;
    tr.faulted = false;
    if tr.buffered_bytes >= pkt.len {
        tr.buffered_bytes -= pkt.len;
    } else {
        tr.buffered_bytes = 0;
    }
    if pkt_is_eos(pkt) {
        tr.eos = true;
    }
    return true;
}

fn stage_track_low_water_rem(st: const StageState&, track: TrackRole) -> u32, bool {
    match track {
        Video => {
            if st.video.buffered_bytes < st.video.low_water && !st.video.eos {
                return st.video.low_water - st.video.buffered_bytes, true;
            }
            return 0, false;
        },
        Audio => {
            if st.audio.buffered_bytes < st.audio.low_water && !st.audio.eos {
                return st.audio.low_water - st.audio.buffered_bytes, true;
            }
            return 0, false;
        },
        Subtitle => {
            if st.sub.buffered_bytes < st.sub.low_water && !st.sub.eos {
                return st.sub.low_water - st.sub.buffered_bytes, true;
            }
            return 0, false;
        },
    }
}

fn stage_apply_packet_track(st: StageState&, pkt: const PacketSpan&) -> bool {
    match pkt.track {
        Video => { return stage_update_track_on_packet(st.video, pkt); },
        Audio => { return stage_update_track_on_packet(st.audio, pkt); },
        Subtitle => { return stage_update_track_on_packet(st.sub, pkt); },
    }
}

fn stage_emit_ab_loop_seek(st: StageState&, out_fx: StageEffect[:], count: i64&) {
    st.discontinuity_epoch += 1;
    st.seek_target_us = st.ab_a_us;
    st.seek_flushed = true;
    st.phase = StagePhase.Seeking;
    clock_seek(st.clock, st.ab_a_us, st.now_ns);
    let key_pts, key_off = stage_find_keyframe(st, st.ab_a_us);
    let _ = stage_emit(out_fx, count, StageEffect.FlushDecoder { track: TrackRole.Video });
    if stage_has_audio(st) {
        let _ = stage_emit(out_fx, count, StageEffect.FlushDecoder { track: TrackRole.Audio });
    }
    let _ = stage_emit(out_fx, count, StageEffect.SeekToKeyframe {
        track:      TrackRole.Video,
        key_pts_us: key_pts,
        file_off:   key_off,
    });
}

fn stage_emit_packet_output(st: StageState&, pkt: const PacketSpan&, out_fx: StageEffect[:], count: i64&) {
    if pkt.track == TrackRole.Video {
        let dec = clock_decide(st.clock.last_emitted_us, pkt.pts_us, pkt.dur_us);
        match dec {
            Wait => {
                let wake = clock_wait_wake_ns(st.now_ns, st.clock.last_emitted_us, pkt.pts_us, st.clock.speed_milli);
                let _ = stage_emit(out_fx, count, StageEffect.WaitUntil { wake_ns: wake });
            },
            Present => {
                st.last_presented_pts_us = pkt.pts_us;
                let _ = stage_emit(out_fx, count, StageEffect.PresentFrame { pts_us: pkt.pts_us, drop_late: false });
            },
            DropLate => {
                st.dropped_frames += 1;
                let _ = stage_emit(out_fx, count, StageEffect.PresentFrame { pts_us: pkt.pts_us, drop_late: true });
            },
        }
    } else if pkt.track == TrackRole.Subtitle {
        let end_us = stage_sat_add_i64(pkt.pts_us, if pkt.dur_us > 0 { pkt.dur_us } else { 2_000_000 });
        let _ = stage_emit(out_fx, count, StageEffect.EmitSubtitle {
            cue_idx:  st.sub_idx,
            start_us: pkt.pts_us,
            end_us:   end_us,
        });
    }
}

fn stage_finish_packet_tail(st: StageState&, pkt: const PacketSpan&, out_fx: StageEffect[:], count: i64&) {
    if pkt_is_eos(pkt) {
        if stage_all_eos(st) {
            st.phase = StagePhase.Eos;
        }
        return;
    }
    let rem, need_more = stage_track_low_water_rem(st, pkt.track);
    if need_more {
        let _ = stage_emit(out_fx, count, StageEffect.NeedBytes {
            track:     pkt.track,
            file_off:  (pkt.off as! u64) + pkt.len,
            min_bytes: rem,
        });
    }
}

fn stage_handle_packet(
    st:     StageState&,
    pkt:    PacketSpan,
    out_fx: StageEffect[:],
    count:  i64&,
) {
    // Defense(EpochGate): reject packets tagged from a prior seek or track-switch epoch.
    // Cost: if removed, pre-seek or old-track frames corrupt output after Seek or SwitchTrack.
    if pkt.epoch != st.discontinuity_epoch {
        return;
    }
    if pkt_is_discontinuity(pkt) {
        st.discontinuity_epoch += 1;
        let _ = stage_emit(out_fx, count, StageEffect.FlushDecoder { track: pkt.track });
        return;
    }
    if !stage_apply_packet_track(st, pkt) {
        st.fault_count += 1;
        let _ = stage_emit(out_fx, count, StageEffect.Fault { status: StageStatus.DemuxError });
        return;
    }
    if pkt.track == TrackRole.Video && pkt_is_keyframe(pkt) {
        stage_record_keyframe(st, pkt.pts_us, pkt.off);
    }
    if st.ab_enabled && pkt.track == TrackRole.Video && pkt.pts_us >= st.ab_b_us {
        stage_emit_ab_loop_seek(st, out_fx, count);
        return;
    }
    if st.phase == StagePhase.Seeking && !st.seek_flushed {
        return;
    }
    if st.phase == StagePhase.Seeking || st.phase == StagePhase.Recovering {
        st.phase = if st.clock.paused { StagePhase.Paused } else { StagePhase.Playing };
    }
    st.decoded_packets += 1;
    let _ = stage_emit(out_fx, count, StageEffect.DecodePacket { pkt: pkt });
    stage_emit_packet_output(st, pkt, out_fx, count);
    stage_finish_packet_tail(st, pkt, out_fx, count);
}

fn stage_handle_seek(
    st:        StageState&,
    target_us: i64,
    accurate:  bool,
    now_ns:    u64,
    out_fx:    StageEffect[:],
    count:     i64&,
) {
    var clamped = if target_us > 0 { target_us } else { 0 };
    if st.duration_us > 0 && clamped > st.duration_us {
        clamped = st.duration_us;
    }
    if now_ns > st.now_ns {
        st.now_ns = now_ns;
    }
    st.discontinuity_epoch += 1;
    st.seek_target_us = clamped;
    st.seek_accurate = accurate;
    st.seek_flushed = true;
    st.phase = StagePhase.Seeking;
    st.video.eos = false;
    st.video.last_dts_us = -1;
    st.audio.eos = false;
    st.audio.last_dts_us = -1;
    clock_seek(st.clock, clamped, now_ns);

    let key_pts, key_off = stage_find_keyframe(st, clamped);
    let _ = stage_emit(out_fx, count, StageEffect.FlushDecoder { track: TrackRole.Video });
    if stage_has_audio(st) {
        let _ = stage_emit(out_fx, count, StageEffect.FlushDecoder { track: TrackRole.Audio });
    }
    let _ = stage_emit(out_fx, count, StageEffect.SeekToKeyframe {
        track:      TrackRole.Video,
        key_pts_us: key_pts,
        file_off:   key_off,
    });
}

fn stage_handle_switch_track(
    st:            StageState&,
    track:         TrackRole,
    index:         u16,
    target_pts_us: i64,
    out_fx:        StageEffect[:],
    count:         i64&,
) {
    let resync = if target_pts_us >= 0 { target_pts_us } else { st.clock.last_emitted_us };
    match track {
        Video => {
            st.video_idx = index;
            st.discontinuity_epoch += 1;
            st.video.last_dts_us = -1;
            let key_pts, key_off = stage_find_keyframe(st, resync);
            let _ = stage_emit(out_fx, count, StageEffect.FlushDecoder { track: TrackRole.Video });
            let _ = stage_emit(out_fx, count, StageEffect.SeekToKeyframe {
                track:      TrackRole.Video,
                key_pts_us: key_pts,
                file_off:   key_off,
            });
        },
        Audio => {
            st.audio_idx = index;
            st.discontinuity_epoch += 1;
            st.audio.last_dts_us = -1;
            let _ = stage_emit(out_fx, count, StageEffect.FlushDecoder { track: TrackRole.Audio });
            let _ = stage_emit(out_fx, count, StageEffect.SwitchAudioTrack {
                index:         index,
                resync_pts_us: resync,
            });
        },
        Subtitle => {
            st.sub_idx = index;
            let _ = stage_emit(out_fx, count, StageEffect.EmitSubtitle {
                cue_idx:  index,
                start_us: resync,
                end_us:   resync,
            });
        },
    }
}

fn stage_cmd_set_ab_loop(
    st:     StageState&,
    a_us:   i64,
    b_us:   i64,
    out_fx: StageEffect[:],
    count:  i64&,
) {
    if a_us < 0 || a_us >= b_us {
        st.fault_count += 1;
        let _ = stage_emit(out_fx, count, StageEffect.Fault { status: StageStatus.InvalidArg });
        return;
    }
    st.ab_enabled = true;
    st.ab_a_us = a_us;
    st.ab_b_us = b_us;
}

fn stage_handle_cmd(st: StageState&, cmd: StageCmd, out_fx: StageEffect[:], count: i64&) {
    match cmd {
        Play => {
            clock_set_paused(st.clock, false, st.now_ns);
            if st.phase == StagePhase.Paused || st.phase == StagePhase.Eos {
                st.phase = StagePhase.Playing;
            }
        },
        Pause => {
            clock_set_paused(st.clock, true, st.now_ns);
            if st.phase == StagePhase.Playing {
                st.phase = StagePhase.Paused;
            }
        },
        Step => {
            if st.phase == StagePhase.Paused || st.phase == StagePhase.Playing {
                let _ = stage_emit(out_fx, count, StageEffect.NeedBytes {
                    track:     TrackRole.Video,
                    file_off:  0,
                    min_bytes: 1,
                });
            }
        },
        SetAbLoop ab => {
            stage_cmd_set_ab_loop(st, ab.a_us, ab.b_us, out_fx, count);
        },
        ClearAbLoop => {
            st.ab_enabled = false;
            st.ab_a_us = 0;
            st.ab_b_us = 0;
        },
        Close => {
            st.phase = StagePhase.Idle;
            st.close_emitted = true;
            st.ab_enabled = false;
            st.video.buffered_bytes = 0;
            st.audio.buffered_bytes = 0;
            st.sub.buffered_bytes = 0;
            st.keyframes.clear();
        },
    }
}

fn stage_mark_track_fault(tr: TrackWatermark&) -> u32 {
    tr.fault_streak += 1;
    tr.faulted = true;
    return tr.fault_streak;
}

fn stage_track_low_water(st: const StageState&, track: TrackRole) -> u32 {
    match track {
        Video => { return st.video.low_water; },
        Audio => { return st.audio.low_water; },
        Subtitle => { return st.sub.low_water; },
    }
}

fn stage_handle_corrupted(st: StageState&, track: TrackRole, out_fx: StageEffect[:], count: i64&) {
    st.fault_count += 1;
    var streak: u32 = 0;
    match track {
        Video => { streak = stage_mark_track_fault(st.video); },
        Audio => { streak = stage_mark_track_fault(st.audio); },
        Subtitle => { streak = stage_mark_track_fault(st.sub); },
    }
    st.discontinuity_epoch += 1;
    let _ = stage_emit(out_fx, count, StageEffect.FlushDecoder { track: track });
    let _ = stage_emit(out_fx, count, StageEffect.Fault { status: StageStatus.DemuxError });
    st.phase = if streak >= STAGE_MAX_FAULTS {
        StagePhase.Faulted
    } else {
        StagePhase.Recovering
    };
}

fn stage_handle_fault(
    st:     StageState&,
    track:  TrackRole,
    code:   DemuxStatusTag,
    out_fx: StageEffect[:],
    count:  i64&,
) {
    match code {
        Ok => {},
        NeedMoreInput => {
            let _ = stage_emit(out_fx, count, StageEffect.NeedBytes {
                track:     track,
                file_off:  0,
                min_bytes: stage_track_low_water(st, track),
            });
        },
        End => {
            match track {
                Video => { st.video.eos = true; },
                Audio => { st.audio.eos = true; },
                Subtitle => { st.sub.eos = true; },
            }
            if stage_all_eos(st) {
                st.phase = StagePhase.Eos;
            }
        },
        InvalidHeader, Corrupted => {
            stage_handle_corrupted(st, track, out_fx, count);
        },
    }
}

// Pure transition writing up to `out_fx.len` effects and returning the count written.
fn step(st: StageState&, input: StageInput, out_fx: StageEffect[:]) -> i64 {
    var count: i64 = 0;

    // After Close, ignore every input except a new OpenStream.
    if st.close_emitted {
        match input {
            OpenStream o => {
                stage_handle_open(st, o.container, o.video_codec, o.audio_codec, o.duration_us, o.now_ns, out_fx, count);
            },
            _ => {},
        }
        return count;
    }

    match input {
        OpenStream o => {
            stage_handle_open(st, o.container, o.video_codec, o.audio_codec, o.duration_us, o.now_ns, out_fx, count);
        },
        AppendSegment a => {
            stage_handle_append(st, a.track, a.off, a.len, a.base_pts_us, a.now_ns, a.eos, out_fx, count);
        },
        PacketReady p => {
            stage_handle_packet(st, p.pkt, out_fx, count);
        },
        SwitchTrack sw => {
            stage_handle_switch_track(st, sw.track, sw.index, sw.target_pts_us, out_fx, count);
        },
        Seek sk => {
            stage_handle_seek(st, sk.target_us, sk.accurate, sk.now_ns, out_fx, count);
        },
        ClockTick ct => {
            if ct.wall_ns > st.now_ns {
                st.now_ns = ct.wall_ns;
            }
            let _media_us, fell_back = clock_tick(st.clock, ct.audio_hw_us, ct.audio_valid, ct.wall_ns, ct.speed_milli);
            if fell_back {
                let _ = stage_emit(out_fx, count, StageEffect.RecoverFallbackClock { wall_ns: ct.wall_ns });
            }
        },
        PlaybackCmd c => {
            stage_handle_cmd(st, c.cmd, out_fx, count);
        },
        StreamFault f => {
            stage_handle_fault(st, f.track, f.code, out_fx, count);
        },
        PlaylistText _ => {
            // kometa-tv has no HLS/M3U8 or XMLTV ingest; reject explicitly.
            let _ = stage_emit(out_fx, count, StageEffect.Fault { status: StageStatus.Unsupported });
        },
    }
    return count;
}
