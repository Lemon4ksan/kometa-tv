// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Flat zero-copy playback IR and caller-owned ledger types for kometa_stage.
//
// === Stage module data flow ===
// +------------------+    PacketSpan     +----------------+
// | adapter_demux    | ----------------> | stage::step    |
// | (MP4/WebM/audio) |                   | (StageState&)  |
// +------------------+                   +----------------+
//                                          |            ^
// +------------------+    StageEffect      v            | StageInput
// | adapter_av       | <-----------------+         +----+-----------+
// | (AvSession/MSE/  |                             | clock_rule     |
// |  VideoPipeline)  |                             | (Sync Arbiter) |
// +------------------+                             +----------------+
//                                          ^
// +------------------+    seeded faults    |
// | sim.goose        | --------------------+
// | (Split Harness)  |
// +------------------+
// ==============================
namespace kometa_stage;

const PKT_FLAG_KEYFRAME:      u8 = 1;
const PKT_FLAG_DISCONTINUITY: u8 = 2;
const PKT_FLAG_EOS:           u8 = 4;

const STAGE_KEYFRAME_CAP:       i64 = 128;
const STAGE_MAX_FAULTS:         u32 = 3;
const STAGE_MAX_BUF_BYTES:      u32 = 67_108_864;
const STAGE_DEFAULT_HIGH_WATER: u32 = 262_144;
const STAGE_DEFAULT_LOW_WATER:  u32 = 65_536;

const STAGE_SPEED_MIN_MILLI:     u16 = 250;
const STAGE_SPEED_MAX_MILLI:     u16 = 4000;
const STAGE_SPEED_DEFAULT_MILLI: u16 = 1000;
const STAGE_EARLY_US:            i64 = 2_000;
const STAGE_DEFAULT_LATE_US:     i64 = 33_333;
const STAGE_MAX_AUDIO_JUMP_US:   i64 = 2_000_000;
const STAGE_MAX_I64:             i64 = 9_223_372_036_854_775_807;

enum TrackRole {
    Video,
    Audio,
    Subtitle,
}

enum ContainerTag {
    Unknown,
    Mp4,
    Webm,
    Ivf,
    AnnexBH264,
}

enum CodecTag {
    Unknown,
    H264,
    Vp8,
    Vp9,
    Av1,
    Aac,
    Opus,
    Vorbis,
    Flac,
    Pcm,
    Srt,
    Vtt,
    Ass,
}

enum DemuxStatusTag {
    Ok,
    End,
    NeedMoreInput,
    InvalidHeader,
    Corrupted,
}

// Placeholder format tags; kometa-tv has no HLS/M3U8 or XMLTV parser.
enum PlaylistFormat {
    M3u8,
    Xmltv,
}

enum StagePhase {
    Idle,
    Probing,
    Buffering,
    Playing,
    Paused,
    Seeking,
    Flushing,
    Recovering,
    Eos,
    Faulted,
}

enum StageStatus {
    Ok,
    Unsupported,
    InvalidArg,
    BufferOverflow,
    DemuxError,
    Discontinuity,
    ClockFallback,
    TrackMissing,
    Closed,
}

enum SyncDecision {
    Wait,
    Present,
    DropLate,
}

// Zero-copy elementary packet view indexing into caller-owned segment bytes.
struct PacketSpan {
    track:     TrackRole    = TrackRole.Video,
    container: ContainerTag = ContainerTag.Unknown,
    codec:     CodecTag     = CodecTag.Unknown,
    off:       u32          = 0,
    len:       u32          = 0,
    pts_us:    i64          = 0,
    dts_us:    i64          = 0,
    dur_us:    i64          = 0,
    epoch:     u32          = 0,
    flags:     u8           = 0,
}

enum StageCmd {
    Play,
    Pause,
    Step,
    SetAbLoop { a_us: i64, b_us: i64 },
    ClearAbLoop,
    Close,
}

enum StageInput {
    OpenStream {
        container:   ContainerTag,
        video_codec: CodecTag,
        audio_codec: CodecTag,
        duration_us: i64,
        now_ns:      u64,
    },
    AppendSegment {
        track:       TrackRole,
        off:         u32,
        len:         u32,
        base_pts_us: i64,
        now_ns:      u64,
        eos:         bool,
    },
    PacketReady { pkt: PacketSpan },
    SwitchTrack { track: TrackRole, index: u16, target_pts_us: i64 },
    Seek { target_us: i64, accurate: bool, now_ns: u64 },
    ClockTick { audio_hw_us: i64, audio_valid: bool, wall_ns: u64, speed_milli: u16 },
    PlaybackCmd { cmd: StageCmd },
    StreamFault { track: TrackRole, code: DemuxStatusTag },
    PlaylistText { kind: PlaylistFormat, off: u32, len: u32 },
}

enum StageEffect {
    NeedBytes { track: TrackRole, file_off: u64, min_bytes: u32 },
    DecodePacket { pkt: PacketSpan },
    PresentFrame { pts_us: i64, drop_late: bool },
    WaitUntil { wake_ns: u64 },
    FlushDecoder { track: TrackRole },
    SeekToKeyframe { track: TrackRole, key_pts_us: i64, file_off: u64 },
    EmitSubtitle { cue_idx: u16, start_us: i64, end_us: i64 },
    SwitchAudioTrack { index: u16, resync_pts_us: i64 },
    RecoverFallbackClock { wall_ns: u64 },
    Fault { status: StageStatus },
}

struct KeyframeSlot {
    pts_us:   i64 = 0,
    file_off: u64 = 0,
}

struct TrackWatermark {
    buffered_bytes: u32      = 0,
    high_water:     u32      = STAGE_DEFAULT_HIGH_WATER,
    low_water:      u32      = STAGE_DEFAULT_LOW_WATER,
    eos:            bool     = false,
    faulted:        bool     = false,
    last_pts_us:    i64      = -1,
    last_dts_us:    i64      = -1,
    fault_streak:   u32      = 0,
    codec:          CodecTag = CodecTag.Unknown,
}

struct SyncClockState {
    using_audio:      bool = false,
    audio_valid:      bool = false,
    audio_base_us:    i64  = 0,
    audio_hw_base_us: i64  = 0,
    wall_pos_us:      i64  = 0,
    wall_frac_milli:  i64  = 0,
    last_wall_ns:     u64  = 0,
    speed_milli:      u16  = STAGE_SPEED_DEFAULT_MILLI,
    paused:           bool = false,
    last_emitted_us:  i64  = 0,
    fallback_count:   u32  = 0,
}

// Caller-owned flat playback ledger; zero heap growth and zero module globals.
struct StageState {
    phase:                 StagePhase                         = StagePhase.Idle,
    container:             ContainerTag                       = ContainerTag.Unknown,
    duration_us:           i64                                = 0,
    video:                 TrackWatermark                     = TrackWatermark { .. },
    audio:                 TrackWatermark                     = TrackWatermark { .. },
    sub:                   TrackWatermark                     = TrackWatermark { .. },
    clock:                 SyncClockState                     = SyncClockState { .. },
    video_idx:             u16                                = 0,
    audio_idx:             u16                                = 0,
    sub_idx:               u16                                = 0,
    keyframes:             KeyframeSlot[..STAGE_KEYFRAME_CAP] = [],
    ab_enabled:            bool                               = false,
    ab_a_us:               i64                                = 0,
    ab_b_us:               i64                                = 0,
    seek_target_us:        i64                                = 0,
    seek_accurate:         bool                               = false,
    seek_flushed:          bool                               = false,
    last_presented_pts_us: i64                                = -1,
    dropped_frames:        u64                                = 0,
    decoded_packets:       u64                                = 0,
    fault_count:           u32                                = 0,
    discontinuity_epoch:   u32                                = 0,
    close_emitted:         bool                               = false,
    now_ns:                u64                                = 0,
}

fn pkt_is_keyframe(pkt: const PacketSpan&) -> bool {
    return (pkt.flags & PKT_FLAG_KEYFRAME) != 0;
}

fn pkt_is_discontinuity(pkt: const PacketSpan&) -> bool {
    return (pkt.flags & PKT_FLAG_DISCONTINUITY) != 0;
}

fn pkt_is_eos(pkt: const PacketSpan&) -> bool {
    return (pkt.flags & PKT_FLAG_EOS) != 0;
}

fn stage_init(st: StageState&) {
    st = StageState { .. };
}

// Records a keyframe in ascending PTS order inside the bounded inline table.
fn stage_record_keyframe(st: StageState&, pts_us: i64, file_off: u64) {
    guard pts_us >= 0 else { return; }
    let n = st.keyframes.len;
    if n > 0 && st.keyframes[n - 1].pts_us == pts_us {
        return;
    }
    if n < STAGE_KEYFRAME_CAP {
        st.keyframes.push(KeyframeSlot { pts_us: pts_us, file_off: file_off });
        return;
    }
    // Keep table bounded by replacing the oldest entry when full and shifting left.
    var i: i64 = 1;
    while i < n {
        st.keyframes[i - 1] = st.keyframes[i];
        i += 1;
    }
    st.keyframes[n - 1] = KeyframeSlot { pts_us: pts_us, file_off: file_off };
}

// Finds the last keyframe with `pts_us <= target_us`, falling back to offset 0 if empty.
fn stage_find_keyframe(st: const StageState&, target_us: i64) -> i64, u64 {
    let n = st.keyframes.len;
    if n == 0 {
        return 0, 0;
    }
    var best_pts: i64 = st.keyframes[0].pts_us;
    var best_off: u64 = st.keyframes[0].file_off;
    for i in n {
        let slot = st.keyframes[i];
        if slot.pts_us <= target_us && slot.pts_us >= best_pts {
            best_pts = slot.pts_us;
            best_off = slot.file_off;
        }
    }
    if best_pts > target_us {
        return 0, 0;
    }
    return best_pts, best_off;
}
