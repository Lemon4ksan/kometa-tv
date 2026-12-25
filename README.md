<p align="center">
  <img src=".github/assets/kometa_tv.svg#gh-dark-mode-only" alt="kometa-tv" width="60">
  <img src=".github/assets/kometa_tv-light.svg#gh-light-mode-only" alt="kometa-tv" width="60">
</p>
<h1 align="center">kometa-tv</h1>
<p align="center">
  Pure-Goose video decoders (H.264, VP8, VP9, AV1), container demuxers,<br>
  Sans-IO A/V engine, and desktop media player with zero-malloc SIMD leaf kernels.
</p>
<p align="center">
  <a href="https://github.com/Lemon4ksan/kometa-tv/actions/workflows/ci.yml"><img src="https://img.shields.io/github/actions/workflow/status/Lemon4ksan/kometa-tv/ci.yml?branch=main&style=flat-square" alt="CI"></a>
  <a href="https://github.com/Lemon4ksan/kometa-tv/releases"><img src="https://img.shields.io/github/v/release/Lemon4ksan/kometa-tv?style=flat-square" alt="Release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache%202.0-lightgrey.svg?style=flat-square" alt="License"></a>
  <a href="https://github.com/aardappel/goose"><img src="https://img.shields.io/badge/goose-v2026.5+-1f2328.svg?style=flat-square" alt="Goose"></a>
</p>
<p align="center">
  <a href="#quick-start">Quick start</a> ·
  <a href="#1080p-performance">Benchmarks</a> ·
  <a href="#supported-formats">Formats</a> ·
  <a href="#headless-embedding">Embedding</a> ·
  <a href="docs/architecture.md">Architecture</a>
</p>

`kometa_video` and `kometa_tv` stay video-only for embedders such as [`anser`](https://github.com/anser-web/anser). The A/V engine (`av/`) and desktop player (`app/main.goose`) pair them with [`kometa-fm`](https://github.com/Lemon4ksan/kometa-fm) for audio decoding, clock sync, and audio metering.

<p align="center">
  <img src=".github/assets/bench-1080p-dark.svg#gh-dark-mode-only" alt="kometa-tv vs ffmpeg 9.0.2 at 1080p" width="760">
  <img src=".github/assets/bench-1080p-light.svg#gh-light-mode-only" alt="kometa-tv vs ffmpeg 9.0.2 at 1080p" width="760">
</p>

## Quick start

Prerequisites: Goose `v2026.5+`, `goose-lit`, a C compiler (GCC or Clang; Windows fallback `tools/gcc_noavx.cmd`), and optional `just`, `clutch`, and `ffmpeg` (for `tools/diff_oracle.py`).

```bash
goose fetch app/main.goose
just build
./bin/kometa-tv path/to/video.mp4
```

Launch with `--analyze` (or press `F2`) to open the Signal & Codec Analyzer dock (`F3` overlays MV vectors / QP heatmap / block grid, `F4` switches Y/Cb/Cr/IRE/Alpha, `F5` cycles Waveform / RGB Parade / Vectorscope).

## 1080p performance

Measured with `tools/bench_vs_ref.py --runs 3` on Windows x64 (i5-12400F, 12 logical cores) against `ffmpeg 9.0.2` (note: this run overlapped with unrelated background CPU load, so FFmpeg throughput was lower than earlier calm baselines). All 57 cases in `tools/diff_oracle.py` match `ffmpeg` bit-for-bit across AVX2/SSSE3 and scalar `KOMETA_SIMD_DISABLE=1`.

| Case | T | Kometa (fps) | FFmpeg (fps) | Kometa / FFmpeg |
| :--- | ---: | ---: | ---: | ---: |
| `h264_1080p_1t` / `mt` | 1 / 6 | 175.25 / 496.96 | 237.26 / 786.71 | 0.739x / 0.632x |
| `vp8_1080p_1t` | 1 | 308.25 | 388.10 | 0.794x |
| `vp9_8bit_1080p_1t` / `mt` | 1 / 6 | 165.69 / 348.27 | 207.63 / 369.27 | 0.798x / 0.943x |
| `vp9_10bit_1080p_1t` / `mt` | 1 / 6 | 143.65 / 273.54 | 174.63 / 282.26 | 0.823x / 0.969x |
| `av1_8bit_1080p_1t` / `mt` | 1 / 6 | 141.85 / 263.46 | 223.38 / 819.65 | 0.635x / 0.321x |
| `av1_10bit_1080p_1t` / `mt` | 1 / 6 | 118.47 / 271.93 | 172.49 / 744.71 | 0.687x / 0.365x |
| `yuv8_rgba_1080p` | 1 | 1800.98 | 314.07 | 5.734x |
| `yuv10_rgba_1080p` | 1 | 1497.97 | 236.55 | 6.333x |
| `hdr10_rgba_1080p` | 1 | 207.79 | 90.15 | 2.305x |

## Supported formats

- Containers and streams: `MP4` / `fMP4`, `MKV` / `WebM`, `IVF`, `H.264 Annex B`.
- Video codecs: H.264 (CAVLC/CABAC, Main/High B-slices), VP8, VP9 (8-bit and 10-bit), AV1 (8-bit and 10-bit).
- Color and HDR: BT.601, BT.709, BT.2020, HDR10 PQ / HLG tone mapping to SDR sRGB.
- Audio (via `kometa-fm`): AAC, Opus, Vorbis, FLAC, WAV, ALAC, MP3, AC-3, E-AC-3, PCM.
- Animated images: GIF, APNG, animated WebP.
- Subtitles and chapters: `.srt`, `.vtt`, embedded UTF-8/VTT/SSA/ASS, MP4/MKV chapter markers.

## Headless embedding

Modules outside `ui/` and `app/` are Sans-IO and have zero dependency on `raven` or windowing APIs.

```goose
import kometa_tv from "github.com/Lemon4ksan/kometa-tv@v0.1.0";

fn decode_clip(raw: const u8[:]) {
    var pipe = kometa_tv::VideoStreamPipeline { work: kometa_tv::default_codec_work() };
    var frm  = kometa_video::VideoFrame { .. };
    var rgba: u8[>..] = [];

    if kometa_tv::open_video_bytes(pipe, raw) == kometa_tv::PipelineStatus.Ok {
        while kometa_tv::decode_next_rgba(pipe, frm, rgba) == kometa_tv::PipelineStatus.FrameReady {
            // packed RGBA8 pixels at frm.pts_us
        }
    }
}
```

<details>
<summary>Architecture, CLI flags, and packaging commands</summary>

100% of demuxing, bitstream parsing, entropy decoding, and DPB management stay in pure Goose. Thin stateless C11 AVX2/SSSE3 leaf shims (`shim/*.c`, zero `malloc`/`free`, runtime CPUID dispatch) accelerate transforms, prediction, filtering, and color conversion.

CLI flags: `-h`/`--help`, `-V`/`--version`, `--loop`, `--analyze`/`--scope`, `--no-audio`. Export telemetry via `Ctrl+E` (CSV) or `Ctrl+Shift+E` (JSON).

Common tasks: `just check`, `just test`, `just gate`, `just sloc`, `just fmt-check`, `just lint`, `just assets`, `just package`. Windows asset stamping: `tools/gen_win32_assets.py`, `tools/stamp_win32_exe.py`, `tools/register_windows_assoc.ps1`.

</details>

See [docs/architecture.md](docs/architecture.md), [docs/internals.md](docs/internals.md), and [docs/test_consolidation_plan.md](docs/test_consolidation_plan.md).

## License

Apache License 2.0. See [LICENSE](LICENSE) and [NOTICE](NOTICE).

Copyright (c) 2026 Lemon4ksan (Komolov Arsenii).
