# Architecture

`kometa-tv` separates pure-Goose bitstream decoding, container demuxing, and playback state from stateless C11 SIMD kernels (`shim/*.c`) and the desktop Win32/Raven shell (`app/`). Existing public APIs in `kometa_video`, `kometa_tv`, `kometa_av`, and `kometa_tv_ui` are not renamed in this slice.

For generated annotation diagrams and `Defense`/`Invariant`/`Quirk` records, see [docs/internals.md](internals.md). For test suite consolidation, see [docs/test_consolidation_plan.md](test_consolidation_plan.md).

## Scope and domain limits

`kometa-tv` implements local-file and in-memory DASH/MSE split-buffer playback over MP4/ISOBMFF, fMP4, WebM/EBML, IVF, and H.264 Annex B with H.264, VP8, VP9, and AV1 codecs. There is no HLS, M3U8, or XMLTV parser in the repository (`av/av_playlist.goose` handles local directory and clipboard file paths). In `stage/`, `StageInput.PlaylistText` models `M3u8` and `Xmltv` explicitly and returns `StageStatus.Unsupported`.

## The `stage/` vertical slice

`stage/` (`namespace kometa_stage`, excluded from `kometa_tv.build` and `kometa_video.build` via sidecar `stage/stage.build`) sits alongside existing packages with zero module globals and zero growable `[>..]` allocations in `step()` and `clock_rule.goose`.

- `stage/ir.goose`: flat zero-copy IR (`PacketSpan`, `StageInput`, `StageEffect`, `StageState`) with inline `KeyframeSlot[..128]` storage.
- `stage/clock_rule.goose`: integer A/V clock and sync policy mirroring `av/av_clock.goose` speed bounds (`250..4000` milli-units) and wall fallback rules.
- `stage/step.goose`: pure `step(st, input, out_fx)` transition handling open, append watermarks, packet epoch checks, seeks, track switches, A/B loops, faults, close fencing, and `PlaylistText` rejection.
- `stage/adapter_demux.goose`: packet normalizers over `media/mp4.goose` and `media/webm.goose` cursors (`normalize_nal_len`, `can_continue_*`, `pull_*_span`).
- `stage/adapter_av.goose`: adapters translating between `kometa_stage` IR and existing `AvSession`, `MseSplitSession`, `AvClock`, and `VideoStreamPipeline`.
- `stage/sim.goose`: seeded SplitMix64 fault simulator asserting monotonicity, flush-before-seek ordering, buffer caps, close fencing, `Unsupported` rejection, and FNV-1a trace determinism.

## Internal mechanism glossary

Standard protocol and codec terms keep their standard names: DASH, MSE, MP4, ISOBMFF, WebM, EBML, IVF, H.264, VP8, VP9, AV1, DPB, PTS, DTS, GOP, HLS, M3U8, XMLTV.

- Stage Ledger (`StageState`): caller-owned playback phase, clock, track watermark, and inline keyframe state.
- Packet Span (`PacketSpan`): offset-and-length view into caller-owned elementary packet bytes with epoch and flags.
- Sync Arbiter (`stage/clock_rule.goose`): integer audio-versus-wall clock transition and frame-pacing rule.
- Epoch Gate (`discontinuity_epoch`): monotonic counter that drops stale packets after seek, discontinuity, or track switch.
- Split Harness (`stage/sim.goose`): seeded simulator covering asymmetric MSE appends, stalls, clock skew, faults, and track switches.

## Deferred public API items

The following changes require separate approval and are not performed here:

- Merging duplicated packet/demux helpers across `av/av_mse.goose`, `av/av_session.goose`, and `player/pipeline.goose`.
- Removing module-level mutable defaults in `player/decoder.goose` (10 `g_default_*` globals), `av/av_session.goose` (3), and `av/av_mse.goose` (1).
- Shrinking 14-to-16-parameter functions in `app/main.goose` (`emit_video_frame_msg`, `try_qput_video_frame`, `poll_window_events`, `run_frame_loop`).
