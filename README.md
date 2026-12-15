# kometa-tv

[![Goose Language](https://img.shields.io/badge/lang-goose-blue.svg?style=flat-square)](https://github.com/aardappel/goose)
[![License](https://img.shields.io/badge/license-Apache%202.0-lightgrey.svg?style=flat-square)](LICENSE)
[![Platform: Linux x64](https://img.shields.io/badge/platform-Linux%20x64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)
[![Platform: macOS arm64](https://img.shields.io/badge/platform-macOS%20arm64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)
[![Platform: Windows x64](https://img.shields.io/badge/platform-Windows%20x64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)

Pure-Goose video codecs, container demuxers, Sans-IO A/V playback engine, and desktop media player written in [Goose](https://github.com/aardappel/goose).

`kometa_video` and `kometa_tv` are strictly video-only for embedders such as the [`anser`](https://github.com/anser-web/anser) browser engine that route audio independently. `kometa_av` (`av/`) and the desktop player (`app/main.goose`) pair them with [`kometa-fm`](https://github.com/Lemon4ksan/kometa-fm) for audio decoding, clock synchronization, and audio DSP metering.

## Architecture

- `codec/` (`namespace kometa_video`): freestanding Sans-IO video decoders for H.264 (CAVLC/CABAC, Main/High B-slices), VP8, VP9 (8-bit Profiles 0/1 and 10-bit Profiles 2/3), and AV1 (8-bit and 10-bit), image codecs (GIF LZW, Deflate, WebP VP8L), and opt-in per-frame `FrameTelemetry` and `BitrateHistory`.
- `render/` (`namespace kometa_video`): planar `VideoFrame` buffers (8-bit and 10-bit YUV 4:2:0, 4:2:2, 4:4:4, Gray, RGBA8), BT.601/BT.709/BT.2020 color conversion (`to_rgba8`), and HDR10 PQ (ST 2084) / HLG (ARIB STD-B67) tone mapping with BT.2020-to-BT.709 gamut mapping to sRGB.
- `media/` (`namespace kometa_tv`): Sans-IO container demuxers for MP4/fMP4 and MKV/WebM (with chapter extraction plus multi-audio and embedded subtitle track inspection), IVF, H.264 Annex B, and animated GIF/APNG/WebP.
- `player/` (`namespace kometa_tv`): unified `VideoDecoder` facade and progressive/streaming `VideoStreamPipeline`.
- `av/` (`namespace kometa_av`): Sans-IO `AvSession`, `AvClock`, `KeyCache` / `VideoWorkerCtrl`, H.264 seek checkpoints (`SeekCkptStore`), `MediaPlaylist`, SRT/WebVTT subtitle parser, `AbLoopState` / `VideoViewTransform` / `ResumeStore` / `PersistedPrefs`, video signal scopes (`av_scopes.goose`), `AudioAnalyzer` (`av_audio_meter.goose`), PNG encoder (`av_png.goose`), and telemetry ring buffer CSV/JSON exporter (`av_export.goose`).
- `ui/` (`namespace kometa_tv_ui`): Raven DisplayList HUD, 4x4 supersampled SDF vector icons, and Signal & Codec Analyzer dock (`scopes_ui.goose`).
- `app/`: desktop A/V player binary (`main.goose`), native Win32 OLE drop/clipboard/icon/console bridge (`win32_shell.c`), build sidecar (`main.build`), and Win32 icon/manifest assets (`kometa_tv.ico`, `kometa_tv.manifest`).
- `mt/`: multi-threaded AV1 tile decode workers.
- `tests/`, `benches/`, `tools/`: LIT unit tests, `benches/codec_bench.goose`, `tools/diff_oracle.py` (`ffmpeg` pixel-exactness oracle), `tools/setup_vendor.py`, `tools/gen_win32_assets.py`, `tools/stamp_win32_exe.py`, `tools/register_windows_assoc.ps1`, and `tools/package_dist.py`.

## Supported formats

- Video containers and elementary streams: `MP4` / `fMP4`, `MKV` / `WebM`, `IVF`, `H.264 Annex B`
- Video codecs:
  - `H.264` (Baseline, Main, High; CAVLC and CABAC; I/P/B slices)
  - `VP8` (RFC 6386)
  - `VP9` (Profiles 0/1 8-bit and Profiles 2/3 10-bit `Yuv420p10le` / `Yuv422p10le` / `Yuv444p10le`)
  - `AV1` (8-bit and 10-bit)
- Color & HDR: BT.601, BT.709, BT.2020, and HDR10 PQ (`transfer_chars == 16`) / HLG (`transfer_chars == 18`) tone mapping to SDR sRGB
- Audio codecs (via `kometa-fm` `DeckSource` and `AudioDecoder`, with multi-track cycling in MP4/MKV/WebM): `AAC`, `Opus`, `Vorbis`, `FLAC`, `WAV` (plus `ALAC`, `MP3`, `AC-3`, `E-AC-3`, and `PCM`)
- Animated images: `GIF`, `APNG`, animated `WebP`
- Subtitles: external `.srt` and `.vtt` sidecar files and embedded MP4/MKV/WebM UTF-8, VTT, and SSA/ASS tracks
- Chapters: MP4 (`chpl` / `trak` text) and MKV/WebM `Chapters` markers on the seek bar

## Desktop player

Launching `kometa-tv` with zero arguments opens a drag-and-drop standby screen (`Ctrl+O` opens the file browser, `Ctrl+V` pastes a file path from the clipboard). Passing a single file loads sibling media files in the same directory into the playlist; passing two or more paths builds an explicit playlist. Playback positions and player preferences are saved under `%LOCALAPPDATA%/kometa-tv/resume.kv` and `prefs.kv` (falling back to `kometa_tv_resume.kv` and `kometa_tv_prefs.kv`).

### CLI flags

```text
kometa-tv [options] [<path/to/video> ...]
  -h, --help      Show help message and exit
  -V, --version   Show version and exit
      --loop      Enable playback loop
      --analyze   Open F2 Signal & Codec Inspector on start
      --scope     Alias for --analyze
      --no-audio  Mute/disable audio track playback
```

### Shortcuts

| Shortcut | Action |
| --- | --- |
| `Space` / `K` | Play, pause, or replay |
| `Left` / `Right` | Seek -/+5 s (`Shift` 1 s, `Ctrl` 30 s) |
| `J` / `L` | Seek -/+10 s |
| `0`–`9`, `Home`, `End` | Jump 0–90%, start, or end |
| `PgUp` / `PgDn` | Jump to previous / next chapter |
| `.` / `,` | Step forward / backward 1 frame |
| `[` / `]` / `Backspace` | Playback speed down / up / reset (`1.0x`) |
| `Up` / `Down` / `M` | Volume up / down / mute (wheel adjusts volume; `Shift` + wheel seeks) |
| `A` | Cycle embedded audio track (MP4 / MKV / WebM) |
| `R` / `Shift+L` | Toggle track loop / cycle A-B loop (`A -> B -> off`) |
| `Alt+R` / `Z` / `T` | Rotate 90° clockwise / cycle zoom (`Fit`, `Fill`, `OneToOne`) / always on top |
| `V` or `S` / `C` | Toggle subtitles / cycle subtitle track (external + embedded) |
| `N` / `P` | Next / previous playlist track |
| `Ctrl+O` / `Ctrl+V` | Open file picker / paste file path |
| `Ctrl+C` | Copy current video frame to clipboard (RGBA DIB) |
| `Shift+S` or `F12` | Save PNG screenshot (`<stem>_shot_<sec>s.png`) |
| `I` | Toggle stats overlay |
| `F` / `F11` / Double-click | Toggle maximize / fullscreen |
| `H` / `F1` / Right-click | Toggle shortcuts overlay |
| `Esc` / `Q` | Close help overlay or quit |

## Signal and codec analyzer

Press `F2` (or pass `--analyze` / `--scope`) to toggle the right-side Signal & Codec Analyzer dock (`ui/scopes_ui.goose`):

- Video Signal Scope (`av/av_scopes.goose`): real-time Waveform, RGB Parade, and Vectorscope with 0–100 IRE `min` / `mean` / `max` readouts and low/high clipping percentages.
- Codec Probe (`codec/telemetry.goose`): active codec, coded frame type (`Intra`, `Inter`, `B-Frm`, `AltRef`), bitrate (`kbps`), fps, `QP min/avg/max`, `I` / `P` / `S` block breakdown, and a 64-frame bitrate sparkline.
- Audio DSP (`av/av_audio_meter.goose` via `kometa_dsp` in `kometa-fm`): 32-band FFT spectrum (`20 Hz` to `20 kHz`) with peak-hold markers, EBU R128 Momentary / Short-Term / Integrated LUFS and True Peak dB, and L/R stereo phase correlation (`[-1, +1]`).
- Telemetry Export (`av/av_export.goose`): rolling 4096-frame `TelemetryLog` exporting per-frame metrics as CSV (`telem_export_csv`) or JSON (`telem_export_json`).

Analyzer hotkeys:

- `F2`: Toggle Signal & Codec Analyzer dock
- `F3`: Cycle bitstream overlay over the video quad (`Off -> MV Vectors -> QP Heatmap -> Block Mode Grid -> Off`)
- `F4`: Cycle channel and exposure inspector (`Normal -> Luma Y -> Chroma Cb -> Chroma Cr -> False Color (IRE) -> Alpha -> Normal`)
- `F5`: Cycle scope view inside the dock (`Waveform -> RGB Parade -> Vectorscope -> All 3 -> Waveform`)
- `Ctrl+E` / `Ctrl+Shift+E` (or dock `CSV` button): Export telemetry log to CSV / JSON

## Headless embedding (`anser`)

All modules outside `ui/` and `app/` (`kometa_video.goose`, `kometa_tv.goose`, `av/av.goose`, `codec/`, `media/`, `player/`, `render/`, `mt/`) are Sans-IO and have no dependency on `raven` or windowing APIs.

- Video-only chunked streaming (`player/pipeline.goose`): initialize a `VideoStreamPipeline` with `pipeline_init`, append arbitrary byte chunks with `feed_bytes`, call `mark_eos` at end-of-stream, advance with `decode_step` or `decode_step_rgba8` until `PipelineStatus.NeedMoreInput` or `PipelineStatus.Eos`, query `stream_info`, and reclaim consumed bytes with `compact`.
- Dual-track A/V and headless inspection (`av/av_session.goose`): initialize `AvSession` with `av_reset` or `av_reset_video`, satisfy `av_need` byte-range requests via `av_feed_read` / `av_feed_video_read` (or use `av_open_memory` / `av_open_video_memory`), step frames with `av_step_video_with_telemetry` and `av_step_audio_with_analyzer`, seek via `av_seek_us`, render scopes headlessly via `compute_frame_luma_stats`, `render_luma_waveform`, `render_rgb_parade`, `render_vectorscope`, and `apply_channel_view`, and export telemetry via `telem_export_csv` / `telem_export_json`.

## Build, Windows assets, and packaging

Prerequisites: Goose `v2026.5+`, `goose-lit`, a C compiler (`gcc` or `clang`; Windows tests/builds use `tools/gcc_noavx.cmd`), optional `just`, `ruff` (Python linting), and `ffmpeg` (for `tools/diff_oracle.py`).

Set up `vendor/` (`goose-etch`, `goose-raven`, `kometa-fm`) via sibling NTFS junctions / POSIX symlinks or shallow clones:

```bash
python tools/setup_vendor.py        # or: just vendor
python tools/setup_vendor.py --check
```

Common tasks:

```bash
just check        # goose-lit check .
just check-entry  # goose check app/main.goose
just test         # run LIT test suite under tests/
just gate         # goose-lit gate . 25
just sloc         # goose-lit sloc . --smells --no-baseline
just fmt-check    # goose format --check .
just lint         # ruff check tools/
just assets       # regenerate app/kometa_tv.ico and app/kometa_tv.manifest
just build        # build bin/kometa-tv(.exe) (stamps Win32 GUI/resources on Windows)
just package      # stage release files, verify PE headers, and build dist/*.zip + SHA256SUMS.txt
```

Win32 PE stamping, verification, and per-user file associations (`.mp4`, `.mkv`, `.webm`, `.gif`, `.webp`, `.apng`, `.ivf`, `.h264`):

```powershell
python tools/gen_win32_assets.py
python tools/stamp_win32_exe.py bin/kometa-tv.exe --version 0.1.0 --verify
powershell -ExecutionPolicy Bypass -File tools/register_windows_assoc.ps1
powershell -ExecutionPolicy Bypass -File tools/register_windows_assoc.ps1 -Unregister
```

For offloaded Windows builds via `laptop-run`:

```powershell
laptop-run -- goose build -O2 -o bin/kometa-tv.exe app/main.goose
laptop-run --pull bin/kometa-tv.exe
python tools/stamp_win32_exe.py bin/kometa-tv.exe --version 0.1.0 --verify
```

To customize release packaging (defaulting `--version` to the git short hash or `dev`):

```bash
python tools/package_dist.py --dry-run
python tools/package_dist.py --bin-dir bin --out-dir dist --version 0.1.0
```

## License

`kometa-tv` uses the Apache License, Version 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE) for details.

Copyright (c) 2026 Lemon4ksan (Komolov Arsenii).
