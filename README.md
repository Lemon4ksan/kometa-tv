# kometa-tv

[![Goose Language](https://img.shields.io/badge/lang-goose-blue.svg?style=flat-square)](https://github.com/aardappel/goose)
[![License](https://img.shields.io/badge/license-Apache%202.0-lightgrey.svg?style=flat-square)](LICENSE)
[![Platform: Linux x64](https://img.shields.io/badge/platform-Linux%20x64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)
[![Platform: macOS arm64](https://img.shields.io/badge/platform-macOS%20arm64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)
[![Platform: Windows x64](https://img.shields.io/badge/platform-Windows%20x64-blue.svg?style=flat-square)](https://github.com/Lemon4ksan/kometa-tv)

Pure-Goose video decoding, container video-track demuxing, and frame color conversion library written in the [Goose programming language](https://github.com/aardappel/goose).

`kometa-tv` is strictly video-only (no audio decoders, no audio output). In the [`anser`](https://github.com/anser-web/anser) browser engine, audio tracks are routed separately to [`kometa-fm`](https://github.com/Lemon4ksan/kometa-fm).

## Architecture

- `codec/`: Freestanding pure-Goose Sans-IO video decoders (`namespace kometa_video;`), rolled out in waves: VP8 (RFC 6386), H.264/AVC (Baseline/Main), VP9, and AV1.
- `render/`: Planar `VideoFrame` buffers (YUV420/422/444), BT.601/BT.709/BT.2020 color conversion to `RGBA8`/`BGRA8`, and frame surface utilities.
- `media/`: Pure-Goose video-track container demuxers (IVF, WebM/Matroska, MP4/fMP4) extracting coded video packets, codec config records (`avcC`, `vpcC`, `av1C`), keyframe flags, and PTS/DTS.
- `tests/` & `tools/`: LIT unit suites and `ffmpeg` differential pixel-exactness oracle.

## Quick start

Prerequisites: Goose `v2026.5+`, `goose-lit`, GCC or Clang, and optional [`just`](https://github.com/casey/just).

```bash
just check
just test
just fmt-check
```

## Patent & Standards Notice

`kometa-tv` provides original pure-Goose source code implementing published video coding standards, including ITU-T H.264 / ISO/IEC 14496-10 (AVC), RFC 6386 (VP8), VP9, and AV1. Following the precedent of projects such as FFmpeg, this repository distributes source code only and grants no rights or licenses under any third-party patents that may be essential to practicing those standards. Building and commercial distribution of compiled binaries in jurisdictions with active software or codec patents are the sole responsibility of the downstream builder or distributor.

## License

`kometa-tv` uses the Apache License, Version 2.0. See [LICENSE](LICENSE) for
details.

Copyright (c) 2026 Lemon4ksan (Komolov Arsenii).
