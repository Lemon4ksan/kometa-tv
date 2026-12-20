// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Adapters translating kometa_stage IR against existing AvSession, MseSplitSession, and VideoStreamPipeline.
namespace kometa_stage;

fn map_av_container(c: kometa_av::AvContainer) -> ContainerTag {
    match c {
        Mp4 => { return ContainerTag.Mp4; },
        Webm => { return ContainerTag.Webm; },
        Ivf => { return ContainerTag.Ivf; },
        AnnexBH264 => { return ContainerTag.AnnexBH264; },
        Unknown, AnimImage => { return ContainerTag.Unknown; },
    }
}

fn map_mse_container(c: kometa_av::MseTrackContainer) -> ContainerTag {
    match c {
        Mp4 => { return ContainerTag.Mp4; },
        Webm => { return ContainerTag.Webm; },
        None => { return ContainerTag.Unknown; },
    }
}

fn sync_decision_to_av_action(d: SyncDecision) -> kometa_av::AvSyncAction {
    match d {
        Wait => { return kometa_av::AvSyncAction.Wait; },
        Present => { return kometa_av::AvSyncAction.Present; },
        DropLate => { return kometa_av::AvSyncAction.StepVideo; },
    }
}

fn av_status_to_stage_status(st: kometa_av::AvStatus) -> StageStatus {
    match st {
        Ok, Ready, VideoFrame, AudioPcm, Eos, NeedRead => { return StageStatus.Ok; },
        Error => { return StageStatus.DemuxError; },
    }
}

fn mse_status_to_stage_status(st: kometa_av::MseStatus) -> StageStatus {
    match st {
        Ok, NeedMoreData, VideoFrame, AudioPcm, Eos => { return StageStatus.Ok; },
        Reconfigured => { return StageStatus.Discontinuity; },
        Error => { return StageStatus.DemuxError; },
    }
}

fn pipeline_status_to_stage_status(st: kometa_tv::PipelineStatus) -> StageStatus {
    match st {
        Ok, FrameReady, NeedMoreInput, Eos => { return StageStatus.Ok; },
        Unsupported => { return StageStatus.Unsupported; },
        InvalidHeader, Corrupted => { return StageStatus.DemuxError; },
    }
}

fn snapshot_av_clock(clk: const kometa_av::AvClock&, played_frames: u64, now_ns: u64) -> StageInput {
    let media_us = kometa_av::av_clock_media_us(clk, played_frames);
    let audio_valid = clk.has_audio && !clk.muted && !clk.paused && clk.sample_rate > 0;
    let sp = if clk.speed_milli > 0 { clk.speed_milli as! u16 } else { STAGE_SPEED_DEFAULT_MILLI };
    return StageInput.ClockTick {
        audio_hw_us: media_us,
        audio_valid: audio_valid,
        wall_ns:     now_ns,
        speed_milli: sp,
    };
}

fn stage_open_from_av_session(s: const kometa_av::AvSession&, now_ns: u64) -> StageInput {
    let v_codec = if s.info.has_video { map_video_codec(s.info.video_codec) } else { CodecTag.Unknown };
    let a_codec = if s.info.has_audio { CodecTag.Pcm } else { CodecTag.Unknown };
    return StageInput.OpenStream {
        container:   map_av_container(s.info.container),
        video_codec: v_codec,
        audio_codec: a_codec,
        duration_us: s.info.duration_us,
        now_ns:      now_ns,
    };
}

fn stage_open_from_mse(s: const kometa_av::MseSplitSession&, now_ns: u64) -> StageInput {
    let v_codec = if s.video.active { map_video_codec(s.video.codec) } else { CodecTag.Unknown };
    let a_codec = if s.audio.active { CodecTag.Pcm } else { CodecTag.Unknown };
    let cont = if s.video.active {
        map_mse_container(s.video.container)
    } else {
        map_mse_container(s.audio.container)
    };
    return StageInput.OpenStream {
        container:   cont,
        video_codec: v_codec,
        audio_codec: a_codec,
        duration_us: 0,
        now_ns:      now_ns,
    };
}

fn stage_open_from_pipeline(p: const kometa_tv::VideoStreamPipeline&, now_ns: u64) -> StageInput {
    let info = p.stream_info();
    return StageInput.OpenStream {
        container:   map_container_tag(info.container),
        video_codec: map_video_codec(info.codec),
        audio_codec: CodecTag.Unknown,
        duration_us: info.duration_us,
        now_ns:      now_ns,
    };
}

// Applies stage control effects onto an existing `AvSession` without modifying `av_session.goose`.
fn apply_stage_effect_to_av(
    fx:   StageEffect,
    s:    kometa_av::AvSession&,
    vid:  kometa_tv::VideoCodecWork&,
    work: kometa_av::AvWork&,
) -> bool {
    match fx {
        SeekToKeyframe sk => {
            if sk.track == TrackRole.Video {
                let st = kometa_av::av_seek_us(s, vid, work, sk.key_pts_us);
                return st == kometa_av::AvStatus.Ok || st == kometa_av::AvStatus.NeedRead;
            }
            return false;
        },
        FlushDecoder fl => {
            if fl.track == TrackRole.Video {
                s.video_flushing = true;
                return true;
            }
            if fl.track == TrackRole.Audio {
                s.audio_eos = false;
                return true;
            }
            return false;
        },
        RecoverFallbackClock _ => {
            kometa_av::av_clock_set_muted(s.clock, true, 0);
            return true;
        },
        _ => { return false; },
    }
}

// Applies stage control effects onto an existing `MseSplitSession` without modifying `av_mse.goose`.
fn apply_stage_effect_to_mse(fx: StageEffect, s: kometa_av::MseSplitSession&) -> bool {
    match fx {
        FlushDecoder fl => {
            if fl.track == TrackRole.Video {
                s.video.flushing = true;
                return true;
            }
            if fl.track == TrackRole.Audio {
                s.audio.demux_eos = false;
                return true;
            }
            return false;
        },
        RecoverFallbackClock _ => {
            kometa_av::av_clock_set_muted(s.clock, true, 0);
            return true;
        },
        _ => { return false; },
    }
}

// Applies stage seek effects onto an existing `VideoStreamPipeline` without modifying `pipeline.goose`.
fn apply_stage_effect_to_pipeline(fx: StageEffect, p: kometa_tv::VideoStreamPipeline&) -> bool {
    match fx {
        SeekToKeyframe sk => {
            if sk.track == TrackRole.Video {
                let target_ms = if sk.key_pts_us > 0 { sk.key_pts_us / 1000 } else { 0 };
                return kometa_tv::pipeline_seek_ms(p, target_ms) == kometa_tv::PipelineStatus.Ok;
            }
            return false;
        },
        _ => { return false; },
    }
}
