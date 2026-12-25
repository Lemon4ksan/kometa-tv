# kometa-tv

[![Goose Language](https://img.shields.io/badge/lang-goose-blue.svg?style=flat-square)](https://github.com/aardappel/goose)
[![License](https://img.shields.io/badge/license-Apache%202.0-lightgrey.svg?style=flat-square)](LICENSE)
[![Platform: Linux x64](https://img.shields.io/badge/platform-Linux%20x64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)
[![Platform: macOS arm64](https://img.shields.io/badge/platform-macOS%20arm64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)
[![Platform: Windows x64](https://img.shields.io/badge/platform-Windows%20x64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)

Pure-Goose video codecs, container demuxers, Sans-IO A/V playback engine, and desktop media player written in [Goose](https://github.com/aardappel/goose).

`kometa_video` and `kometa_tv` are strictly video-only for embedders such as the [`anser`](https://github.com/anser-web/anser) browser engine that route audio independently. `kometa_av` (`av/`) and the desktop player (`app/main.goose`) pair them with [`kometa-fm`](https://github.com/Lemon4ksan/kometa-fm) for audio decoding, clock synchronization, and audio DSP metering.

## Architecture

`kometa-tv` keeps **100% of container demuxing, bitstream parsing, entropy decoding (CABAC/CAVLC, VP8/VP9/AV1 bool/symbol entropy), and DPB state management in pure Goose**, paired with thin, zero-malloc, stateless AVX2/SSSE3 numeric leaf shims (`shim/*.c`) for transforms, intra/inter prediction, loop/deblock/CDEF filtering, and YUV/HDR-to-RGBA8 color conversion:

- `codec/` (`namespace kometa_video`): freestanding Sans-IO video decoders for H.264 (CAVLC/CABAC, Main/High B-slices), VP8, VP9 (8-bit Profiles 0/1 and 10-bit Profiles 2/3), and AV1 (8-bit and 10-bit), image codecs (GIF LZW, Deflate, WebP VP8L), runtime SIMD dispatch bridge (`codec/simd_bridge.goose`), and opt-in per-frame `FrameTelemetry` and `BitrateHistory`.
- `shim/` (`video_simd.h` 446 lines, `video_simd.c` 1,926 lines, `video_simd_vp89.c` 10,263 lines, `video_simd_h264.c` 5,058 lines, `video_simd_av1.c` 11,902 lines; `29,595` lines total): zero-malloc (`0` `malloc`/`calloc`/`realloc`/`free` calls, `0` C bitstream/entropy parsers), stateless C11 AVX2/SSSE3 leaf kernels with runtime CPUID detection, `KOMETA_SIMD_DISABLE=1` scalar parity, and UBSan + adversarial bounds verification via `tests/shim_safety_test.c`.
- `render/` (`namespace kometa_video`): planar `VideoFrame` buffers (8-bit and 10-bit YUV 4:2:0, 4:2:2, 4:4:4, Gray, RGBA8), BT.601/BT.709/BT.2020 color conversion (`to_rgba8`), and HDR10 PQ (ST 2084) / HLG (ARIB STD-B67) tone mapping with BT.2020-to-BT.709 gamut mapping to sRGB.
- `media/` (`namespace kometa_tv`): Sans-IO container demuxers for MP4/fMP4 (including `Mp4AudioCursor` fragmented audio demuxing) and MKV/WebM (with chapter extraction plus multi-audio and embedded subtitle track inspection), IVF, H.264 Annex B, and animated GIF/APNG/WebP.
- `player/` (`namespace kometa_tv`): unified `VideoDecoder` facade, `default_codec_work()` single-call codec workspace builder, and progressive/streaming `VideoStreamPipeline` (`open_video_bytes`, `decode_next_rgba`, `pipeline_seek_ms`).
- `av/` (`namespace kometa_av`): Sans-IO `AvSession`, split video/audio DASH/MSE session helpers (`av/av_mse.goose`: `MseSplitSession`, `av_mse_is_type_supported`, `mse_append_video_init` with live quality/codec switching, `mse_append_audio_init`, `mse_step_video`, `mse_step_audio`, `mse_sync_decide`, `mse_evict_consumed`), workspace helpers (`default_av_work()`, `open_video_bytes`, `open_av_bytes`, `open_video_file`, `open_av_file`, `decode_next_frame`, `decode_next_rgba`, `av_seek_ms`), `AvClock`, `KeyCache` / `VideoWorkerCtrl`, H.264 seek checkpoints (`SeekCkptStore`), `MediaPlaylist`, SRT/WebVTT subtitle parser, `AbLoopState` / `VideoViewTransform` / `ResumeStore` / `PersistedPrefs`, video signal scopes (`av_scopes.goose`), `AudioAnalyzer` (`av_audio_meter.goose`), PNG encoder (`av_png.goose`), and telemetry ring buffer CSV/JSON exporter (`av_export.goose`).
- `ui/` (`namespace kometa_tv_ui`): Raven DisplayList HUD, 4x4 supersampled SDF vector icons, and Signal & Codec Analyzer dock (`scopes_ui.goose`).
- `app/`: desktop A/V player binary (`main.goose`), native Win32 OLE drop/clipboard/icon/console bridge (`win32_shell.c`), build sidecar (`main.build`), and Win32 icon/manifest assets (`kometa_tv.svg`, `kometa_tv.ico`, `kometa_tv.manifest`).
- `mt/`: multi-threaded AV1 tile+postfilter, VP9 fused tile+loopfilter, and H.264 non-reference B-frame workers (`mt/av1_mt.goose`, `mt/vp9_mt.goose`, `mt/h264_mt.goose`), wired into `app/main.goose` (up to 6 threads via `ktv_cpu_count`, automatic 1T fallback while `F2` signal/codec telemetry is enabled, keeping `av/` 100% Sans-IO).
- `tests/`, `benches/`, `tools/`: LIT unit tests, `tests/shim_safety_test.c`, `benches/codec_bench.goose`, `tools/diff_oracle.py` (`ffmpeg` pixel-exactness oracle), `tools/bench_vs_ref.py`, `tools/gen_win32_assets.py`, `tools/stamp_win32_exe.py`, `tools/register_windows_assoc.ps1`, and `tools/package_dist.py`.

See [docs/architecture.md](docs/architecture.md) for the `stage/` slice and glossary, [docs/internals.md](docs/internals.md) for generated annotation records, and [docs/test_consolidation_plan.md](docs/test_consolidation_plan.md) for the test suite plan.

## 1080p performance

Measured via `tools/bench_vs_ref.py --runs 3` on Windows x64 (`Intel64 Family 6 Model 151 Stepping 5`, i5-12400F, 12 logical cores) comparing the pre-optimization baseline (`465ee0f`) -> current (`perf/beat-ffmpeg`, merged from `240737f`) against `ffmpeg 9.0.2`:

| Case | Mode | T | Baseline (fps) | Kometa (fps) | Speedup | Current (MPix/s) | FFmpeg (fps) | Kometa/FFmpeg |
| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| `h264_1080p_1t` | `h264_decode` | 1 | 51.17 | 175.25 | 3.42x | 363.40 | 237.26 | 0.739x |
| `h264_1080p_mt` | `h264_decode` | 6 | - | 496.96 | - | 1030.50 | 786.71 | 0.632x |
| `vp8_1080p_1t` | `vp8_decode` | 1 | 56.90 | 308.25 | 5.42x | 639.20 | 388.10 | 0.794x |
| `vp9_8bit_1080p_1t` | `vp9_decode` | 1 | 20.76 | 165.69 | 7.98x | 343.56 | 207.63 | 0.798x |
| `vp9_8bit_1080p_mt` | `vp9_decode` | 6 | 22.53 | 348.27 | 15.46x | 722.17 | 369.27 | 0.943x |
| `vp9_10bit_1080p_1t` | `vp9_decode` | 1 | 22.56 | 143.65 | 6.37x | 297.88 | 174.63 | 0.823x |
| `vp9_10bit_1080p_mt` | `vp9_decode` | 6 | 23.30 | 273.54 | 11.74x | 567.22 | 282.26 | 0.969x |
| `av1_8bit_1080p_1t` | `av1_decode` | 1 | 16.87 | 141.85 | 8.41x | 294.14 | 223.38 | 0.635x |
| `av1_8bit_1080p_mt` | `av1_decode` | 6 | 11.34 | 263.46 | 23.23x | 546.31 | 819.65 | 0.321x |
| `av1_10bit_1080p_1t` | `av1_decode` | 1 | 23.72 | 118.47 | 4.99x | 245.67 | 172.49 | 0.687x |
| `av1_10bit_1080p_mt` | `av1_decode` | 6 | 8.13 | 271.93 | 33.45x | 563.87 | 744.71 | 0.365x |
| `yuv8_rgba_1080p` | `yuv8_rgba` | 1 | 609.88 | 1800.98 | 2.95x | 3734.51 | 314.07 | 5.734x |
| `yuv10_rgba_1080p` | `yuv10_rgba` | 1 | 680.00 | 1497.97 | 2.20x | 3106.20 | 236.55 | 6.333x |
| `hdr10_rgba_1080p` | `hdr10_rgba` | 1 | 30.11 | 207.79 | 6.90x | 430.87 | 90.15 | 2.305x |

All 57 cases in `tools/diff_oracle.py` match `ffmpeg` bit-for-bit across both AVX2/SSSE3 and scalar `KOMETA_SIMD_DISABLE=1` execution. Color conversion runs `2.31x` to `6.33x` faster than FFmpeg (`hdr10_rgba_1080p`, `yuv8_rgba_1080p`, `yuv10_rgba_1080p`). Video decoding remains below `1.0x` FFmpeg because container parsing, bitstream/entropy decoding (CABAC/CAVLC, VP8/VP9/AV1 bool/symbol entropy), and DPB control stay in pure Goose: 1T decode reaches `0.635x` to `0.823x` of FFmpeg (`118.47`–`308.25` fps), while 6T reaches `0.943x` on 8-bit VP9 (`2.10x` scaling), `0.969x` on 10-bit VP9 (`1.90x`), `0.632x` on H.264 (`2.84x`), and `0.321x`–`0.365x` on AV1 (`1.86x`–`2.30x`, with incremental CDEF+LR overlap and `fm_done_y` gated at `all_done` for race safety). Note: this run overlapped with unrelated background CPU load (FFmpeg throughput was lower than the earlier `06f068d` calm run).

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

All modules outside `ui/` and `app/` (`kometa_video.goose`, `kometa_tv.goose`, `av/av.goose`, `codec/`, `media/`, `player/`, `render/`, `mt/`) are Sans-IO (except optional `open_video_file`/`open_av_file` helpers in `av/`) and have no dependency on `raven` or windowing APIs.

- **Video-only pipeline (`kometa_tv`)**: pair `VideoStreamPipeline { work: kometa_tv::default_codec_work() }` with a `VideoFrame`, open bytes via `open_video_bytes` (or stream chunks via `pipeline_init` / `feed_bytes` / `mark_eos` / `compact`), and decode packed RGBA8/BGRA8 frames with `decode_next_rgba` (or `decode_step` / `decode_step_rgba8`).
- **Dual-track A/V and headless inspection (`kometa_av`)**: pair `AvSession` with `kometa_tv::default_codec_work()` and `kometa_av::default_av_work()`, open streams via `open_video_bytes` / `open_av_bytes` / `open_video_file` / `open_av_file` (or pump `av_need` byte-range requests via `av_feed_read` / `av_feed_video_read`), decode frames via `decode_next_frame` / `decode_next_rgba` (or `av_step_video_with_telemetry` / `av_step_audio_with_analyzer`), seek via `av_seek_ms` / `av_seek_us`, render scopes headlessly via `compute_frame_luma_stats`, `render_luma_waveform`, `render_rgb_parade`, `render_vectorscope`, and `apply_channel_view`, and export telemetry via `telem_export_csv` / `telem_export_json`.
- **Split DASH/MSE streaming (`av/av_mse.goose`)**: feed separate video and audio fMP4 (`Mp4AudioCursor`, `Mp4VideoCursor`) or WebM init + media segments into `MseSplitSession` (`av_mse_is_type_supported`, `mse_append_video_init`, `mse_append_video_segment`, `mse_append_audio_init`, `mse_append_audio_segment`, `mse_step_video`, `mse_step_audio`, `mse_sync_decide`, `mse_evict_consumed`), supporting live mid-stream quality/codec switches (`MseStatus.Reconfigured`) without disrupting audio playback or shared `AvClock` A/V sync.

```goose
import kometa_tv from "github.com/Lemon4ksan/kometa-tv@v0.1.0";

fn decode_clip(raw: const u8[:]) {
    var pipe = kometa_tv::VideoStreamPipeline { work: kometa_tv::default_codec_work() };
    var frm  = kometa_video::VideoFrame { .. };
    var rgba: u8[>..] = [];

    if kometa_tv::open_video_bytes(pipe, raw) == kometa_tv::PipelineStatus.Ok {
        while kometa_tv::decode_next_rgba(pipe, frm, rgba) == kometa_tv::PipelineStatus.FrameReady {
            // `rgba[0 .. frm.width * frm.height * 4]` holds packed RGBA8 pixels at `frm.pts_us`.
        }
    }
}
```

Setting `KOMETA_SIMD_DISABLE=1` in the environment (or calling `kometa_video::simd_set_enabled(false)`) forces pure scalar execution with bit-identical output across all codecs and color converters.

## Build, Windows assets, and packaging

Prerequisites: Goose `v2026.5+`, `goose-lit`, [`clutch`](https://github.com/Lemon4ksan/clutch) (optional modular C backend configured via `clutch.toml`), a C compiler (`gcc` or `clang`; Windows non-`clutch` fallback uses `tools/gcc_noavx.cmd`), optional `just`, `ruff` (Python linting), and `ffmpeg` (for `tools/diff_oracle.py`).

`kometa` (`github.com/Lemon4ksan/kometa-fm@v0.1.0`), `etch` (`github.com/Lemon4ksan/goose-etch@v0.1.0`), `audio` (`github.com/Lemon4ksan/goose-audio@v0.1.0`), and `raven` (`github.com/Lemon4ksan/goose-raven@v0.6.1`) are Goose package dependencies fetched automatically into `~/.goose/pkg/` (or explicitly via `goose fetch app/main.goose`):

```bash
goose fetch app/main.goose
```

Common tasks:

```bash
just check         # goose-lit check .
just check-entry   # goose check app/main.goose
just test          # run LIT test suite under tests/ (uses clutch when available)
just gate          # goose-lit gate . 25
just sloc          # goose-lit sloc . --smells --no-baseline
just fmt-check     # goose format --check .
just lint          # ruff check tools/
just clutch-doctor # inspect clutch toolchain & configuration
just bloat         # report top binary bloat contributors from last clutch build
just assets        # regenerate app/kometa_tv.ico and app/kometa_tv.manifest from app/kometa_tv.svg
just build         # build bin/kometa-tv(.exe) (uses clutch + stamps Win32 GUI/resources on Windows)
just package       # stage release files, verify PE headers, and build dist/*.zip + SHA256SUMS.txt
```

Win32 PE stamping, verification, and per-user file associations (`.mp4`, `.mkv`, `.webm`, `.gif`, `.webp`, `.apng`, `.ivf`, `.h264`):

```powershell
python tools/gen_win32_assets.py --version 0.1.0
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
