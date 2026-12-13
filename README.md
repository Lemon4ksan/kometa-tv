# kometa-tv

[![Goose Language](https://img.shields.io/badge/lang-goose-blue.svg?style=flat-square)](https://github.com/aardappel/goose)
[![License](https://img.shields.io/badge/license-Apache%202.0-lightgrey.svg?style=flat-square)](LICENSE)
[![Platform: Linux x64](https://img.shields.io/badge/platform-Linux%20x64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)
[![Platform: macOS arm64](https://img.shields.io/badge/platform-macOS%20arm64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)
[![Platform: Windows x64](https://img.shields.io/badge/platform-Windows%20x64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)

Pure-Goose video codecs, container demuxers, Sans-IO A/V playback engine, and desktop media player written in [Goose](https://github.com/aardappel/goose).

`kometa_video` and `kometa_tv` are strictly video-only for embedders such as the [`anser`](https://github.com/anser-web/anser) browser engine that route audio independently. `kometa_av` (`av/`) and the desktop player (`app/main.goose`) pair them with [`kometa-fm`](https://github.com/Lemon4ksan/kometa-fm) for audio decoding, clock synchronization, and audio DSP metering.

## Architecture

- `codec/` (`namespace kometa_video`): freestanding Sans-IO video decoders for H.264, VP8, VP9, and AV1, image codecs (GIF LZW, Deflate, WebP VP8L), and opt-in per-frame `FrameTelemetry` and `BitrateHistory`.
- `render/` (`namespace kometa_video`): planar `VideoFrame` buffers (8-bit and 10-bit YUV 4:2:0, 4:2:2, 4:4:4, Gray, RGBA8) and BT.601/BT.709/BT.2020 color conversion (`to_rgba8`).
- `media/` (`namespace kometa_tv`): Sans-IO container demuxers for MP4/fMP4, MKV/WebM (with video, audio, and subtitle track inspection), IVF, H.264 Annex B, and animated GIF/APNG/WebP.
- `player/` (`namespace kometa_tv`): unified `VideoDecoder` facade and progressive/streaming `VideoStreamPipeline`.
- `av/` (`namespace kometa_av`): Sans-IO `AvSession`, `AvClock`, `KeyCache` / `VideoWorkerCtrl`, H.264 seek checkpoints (`SeekCkptStore`), `MediaPlaylist`, SRT/WebVTT subtitle parser, `AbLoopState` / `VideoViewTransform` / `ResumeStore`, video signal scopes (`av_scopes.goose`), and `AudioAnalyzer` (`av_audio_meter.goose`).
- `ui/` (`namespace kometa_tv_ui`): Raven DisplayList HUD, vector icons, and Signal & Codec Analyzer dock (`scopes_ui.goose`).
- `app/main.goose`: desktop A/V player binary powered by `kometa_av`, `kometa_tv_ui`, `kometa_audio`, and `raven`.
- `mt/`: multi-threaded AV1 tile decode workers.
- `tests/`, `benches/`, `tools/`: LIT unit tests, `benches/codec_bench.goose`, `tools/diff_oracle.py` (`ffmpeg` pixel-exactness oracle), and `tools/package_dist.py` (release packager).

## Supported formats

- Video containers and elementary streams: `MP4` / `fMP4`, `MKV` / `WebM`, `IVF`, `H.264 Annex B`
- Video codecs: `H.264` (Baseline, Main, High; CAVLC and CABAC), `VP8` (RFC 6386), `VP9`, `AV1`
- Audio codecs (via `kometa-fm` `DeckSource` and `AudioDecoder`): `AAC`, `Opus`, `Vorbis`, `FLAC`, `WAV` (plus `ALAC`, `MP3`, `AC-3`, `E-AC-3`, and `PCM`)
- Animated images: `GIF`, `APNG`, animated `WebP`
- Subtitles: external `.srt` and `.vtt` sidecar files and embedded MKV/WebM UTF-8, VTT, and SSA/ASS tracks

## Desktop player

Launching `kometa-tv` with zero arguments opens a drag-and-drop landing screen (`Ctrl+O` opens the file browser, `Ctrl+V` pastes a file path from the clipboard). Passing a single file loads sibling media files in the same directory into the playlist; passing two or more paths builds an explicit playlist. Playback positions are saved per path in `%LOCALAPPDATA%/kometa-tv/resume.kv` (or `kometa_tv_resume.kv` as fallback).

| Shortcut | Action |
| --- | --- |
| `Space` / `K` | Play, pause, or replay |
| `Left` / `Right` | Seek -/+5 s (`Shift` 1 s, `Ctrl` 30 s) |
| `J` / `L` | Seek -/+10 s |
| `0`–`9`, `Home`, `End` | Jump 0–90%, start, or end |
| `.` / `,` | Step forward / backward 1 frame |
| `[` / `]` / `Backspace` | Playback speed down / up / reset (`1.0x`) |
| `Up` / `Down` / `M` | Volume up / down / mute (wheel adjusts volume; `Shift` + wheel seeks) |
| `R` / `Shift+L` | Toggle track loop / cycle A-B loop (`A -> B -> off`) |
| `Alt+R` / `Z` / `T` | Rotate 90° clockwise / cycle zoom (`Fit`, `Fill`, `OneToOne`) / always on top |
| `V` or `S` / `C` | Toggle subtitles / cycle subtitle track (external + embedded) |
| `N` / `P` | Next / previous playlist track |
| `Ctrl+O` / `Ctrl+V` | Open file picker / paste file path |
| `I` / `Shift+S` or `F12` | Toggle stats overlay / save BMP screenshot (`<stem>_shot_<sec>s.bmp`) |
| `F` / `F11` / Double-click | Toggle maximize / fullscreen |
| `H` / `F1` / Right-click | Toggle shortcuts overlay |
| `Esc` / `Q` | Quit |

## Signal and codec analyzer

Press `F2` to toggle the right-side Signal & Codec Analyzer dock (`ui/scopes_ui.goose`):

- Video Signal Scope (`av/av_scopes.goose`): real-time Waveform, RGB Parade, and Vectorscope with 0–100 IRE `min` / `mean` / `max` readouts and low/high clipping percentages.
- Codec Probe (`codec/telemetry.goose`): active codec, coded frame type (`Intra`, `Inter`, `B-Frm`, `AltRef`), bitrate (`kbps`), fps, `QP min/avg/max`, `I` / `P` / `S` block breakdown, and a 64-frame bitrate sparkline.
- Audio DSP (`av/av_audio_meter.goose` via `kometa_dsp` in `kometa-fm`): 32-band FFT spectrum (`20 Hz` to `20 kHz`) with peak-hold markers, EBU R128 Momentary / Short-Term / Integrated LUFS and True Peak dB, and L/R stereo phase correlation (`[-1, +1]`).

Analyzer hotkeys:

- `F2`: Toggle Signal & Codec Analyzer dock
- `F3`: Cycle bitstream overlay over the video quad (`Off -> MV Vectors -> QP Heatmap -> Block Mode Grid -> Off`)
- `F4`: Cycle channel and exposure inspector (`Normal -> Luma Y -> Chroma Cb -> Chroma Cr -> False Color (IRE) -> Alpha -> Normal`)
- `F5`: Cycle scope view inside the dock (`Waveform -> RGB Parade -> Vectorscope -> All 3 -> Waveform`)

## Headless embedding (`anser`)

All modules outside `ui/` and `app/` (`kometa_video.goose`, `kometa_tv.goose`, `av/av.goose`, `codec/`, `media/`, `player/`, `render/`, `mt/`) are Sans-IO and have no dependency on `raven` or windowing APIs.

- Video-only chunked streaming (`player/pipeline.goose`): initialize a `VideoStreamPipeline` with `pipeline_init`, append arbitrary byte chunks with `feed_bytes`, call `mark_eos` at end-of-stream, advance with `decode_step` or `decode_step_rgba8` until `PipelineStatus.NeedMoreInput` or `PipelineStatus.Eos`, query `stream_info`, and reclaim consumed bytes with `compact`.
- Dual-track A/V and headless inspection (`av/av_session.goose`): initialize `AvSession` with `av_reset` or `av_reset_video`, satisfy `av_need` byte-range requests via `av_feed_read` / `av_feed_video_read` (or use `av_open_memory` / `av_open_video_memory`), step frames with `av_step_video_with_telemetry` and `av_step_audio_with_analyzer`, seek via `av_seek_us`, and render scopes headlessly via `compute_frame_luma_stats`, `render_luma_waveform`, `render_rgb_parade`, `render_vectorscope`, and `apply_channel_view`.

## Build, verification, and packaging

Prerequisites: Goose `v2026.5+`, `goose-lit`, a C compiler (`gcc` or `clang`; Windows tests/builds use `tools/gcc_noavx.cmd`), optional `just`, `ruff` (Python linting), and `ffmpeg` (for `tools/diff_oracle.py`).

```bash
just check        # goose-lit check .
just check-entry  # goose check app/main.goose
just test         # run LIT test suite under tests/
just gate         # goose-lit gate . 25
just sloc         # goose-lit sloc . --smells --no-baseline
just fmt-check    # goose format --check .
just lint         # ruff check tools/
just build        # build bin/kometa-tv(.exe) locally
just package      # stage release files and build dist/kometa-tv-<version>-win64.zip
```

For offloaded Windows builds via `laptop-run`:

```powershell
laptop-run -- goose build -O2 -o bin/kometa-tv.exe app/main.goose
laptop-run --pull bin/kometa-tv.exe
```

To customize release packaging (defaulting `--version` to the git short hash or `dev`):

```bash
python tools/package_dist.py --dry-run
python tools/package_dist.py --bin-dir bin --out-dir dist --version 0.1.0
```

## License

`kometa-tv` uses the Apache License, Version 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE) for details.

Copyright (c) 2026 Lemon4ksan (Komolov Arsenii).
