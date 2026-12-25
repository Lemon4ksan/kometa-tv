# AGENTS.md

Operational notes for coding agents working in `kometa-tv`.

## Repository layout

- `kometa_video.goose` / `kometa_video.build` (`namespace kometa_video`): freestanding video codecs (`codec/`) and color conversion (`render/`).
- `kometa_tv.goose` / `kometa_tv.build` (`namespace kometa_tv`): video-only demuxers (`media/`) and decoding pipeline (`player/`).
- `av/` (`namespace kometa_av`): Sans-IO A/V clock, `AvSession`, and split DASH/MSE session (`av_mse.goose`).
- `mt/` (`namespace kometa_av1_mt`): opt-in multi-threaded AV1, VP9, and H.264 workers.
- `ui/` (`namespace kometa_tv_ui`): Raven DisplayList HUD and analyzer dock.
- `app/`: desktop player (`main.goose`, `main.build`, `win32_shell.c`).
- `shim/`: stateless zero-malloc C11 AVX2/SSSE3 kernels (`video_simd*.c`, `video_simd.h`).
- `stage/` (`namespace kometa_stage`, `stage/stage.build`): additive pure playback ledger, sync arbiter, demux/AV adapters, and seeded simulator. Excluded from `kometa_tv.build` and `kometa_video.build`.
- Do not rename existing public APIs in `kometa_video`, `kometa_tv`, `kometa_av`, or `kometa_tv_ui` without explicit approval.

## Domain scope

- Implemented: local-file and in-memory DASH/MSE split-buffer playback for MP4/fMP4, WebM/EBML, IVF, and H.264 Annex B with H.264, VP8, VP9, and AV1.
- Not implemented: HLS, M3U8, or XMLTV ingest (`av/av_playlist.goose` handles local directory and clipboard file paths only). `stage/` models `StageInput.PlaylistText` (`M3u8`, `Xmltv`) and returns `StageStatus.Unsupported`.

## Verification commands

- Logbook: `just logbook` (`python tools/logbook.py`) and `just logbook-check` (`python tools/logbook.py --check`).
- Python lint and syntax: `ruff check tools/` and `python -m py_compile` (CI checks the explicit script list in `.github/workflows/ci.yml`, including `tools/logbook.py`).
- Licensing: `kometa-tv` has no `tools/licensing.py`, but keep SPDX `Apache-2.0` headers (`Copyright (c) 2026 Lemon4ksan`) on every new `.goose`, `.py`, `.build`, `.c`, and `.h` file.
- Goose checks: `goose format --check .`, `goose-lit check .`, `goose check app/main.goose`, `goose-lit gate . 25`, `goose-lit sloc . --smells --no-baseline`.
- Offload builds/tests: check `laptop-run --status` first. Do not run full `kometa-tv` builds in parallel with `kometa-fm` or when laptop free RAM is under 6 GB. Use `-j 2` to `-j 4` and keep `lto = "none"` (`clutch.toml`).
- On Windows without `clutch`, `Justfile` and CI set `GOOSE_CC` to `tools/gcc_noavx.cmd`. On CI `py_compile`, keep `tools/logbook.py` in the list.

## Logbook annotation contract

`tools/logbook.py` parses `.goose`, `.c`, and `.h` files (excluding `vendor`, `tests`, `examples`, `bench`, `tools`, `scripts`, `scratch`, `docs`, `.lit`, `build`, `target`, `.gemini`) and generates `docs/internals.md`:

- Tags: `// Defense(<class>):`, `// Invariant(<ref>):`, `// Quirk(<peer/OS>):`.
- Every tag requires a reason >= 15 chars and a `Cost:` (or `Without this:` / `If removed:` / `Removing:`) clause >= 15 chars.
- ASCII diagrams are scanned only in lines 1-80 using `===` comment fences.
- Do not add `TODO`/`FIXME`/`HACK`/`XXX`, buzzwords (`crucial`, `robust`, `seamless`, `leverage`, `pivotal`, `comprehensive`, `does not panic`, `never panics`), or line-by-line `if/else` narration.
- `ruff` enforces UP lints on `tools/logbook.py`; keep `from __future__ import annotations` for Python 3.9+ compatibility.

## Known traps and latent bugs

- `.build` auto-discovery: `kometa_tv.build` and `kometa_video.build` auto-include unknown top-level directories unless listed in `exclude` (both exclude `"stage"`).
- Missing baselines: `.litconfig` names `.lit/baseline` and `.lit/sloc-baseline`, neither of which exists on disk (only `.lit/sloc-map` is committed). `Justfile` and CI pass `--no-baseline` to `goose-lit sloc`.
- Orphaned C test: `tests/shim_safety_test.c` (1,521 lines) is referenced in `README.md` but not wired into `Justfile`, `.litconfig`, or `.github/workflows/ci.yml`.
- `shim/video_simd_h264.c:3914`: `ktv_h264_mt_bind_dpb` reads `g_h264_mt_ctxs[id].in_use` and writes DPB fields without holding `g_h264_mt_lock`; the release fence at line 3937 does not serialize against concurrent `ktv_h264_mt_free_ctx`.
- `av/av_mse.goose:104`: `mse_has_suffix_ci(s, prefix_lower)` is a misnamed case-insensitive prefix check with at least 1 trailing byte (calls `mse_starts_ci`); all 6 call sites (`av/av_mse.goose:147-157`) and `tests/av_mse_test.goose:525-565` expect prefix matching.
- Transitive `goose-etch` and `kometa` imports: Goose requires every root entry file that imports `av` or `kometa-fm` to declare `import kometa from "github.com/Lemon4ksan/kometa-fm@v0.2.0";` and `import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";` (because `kometa-fm/kometa.goose:8` imports `etch`). Do not remove those declarations from `app/main.goose`, `av/av.goose`, `av/av_audio_meter.goose`, `ui/ui.goose`, `stage/stage.goose`, `tests/*.goose`, or `tools/fuzz_soak.goose` even when zero `etch::` or `kometa::` tokens appear in the file.
- Pre-existing format drift: `codec/av1_recon.goose` fails `goose format --check` on `main`; do not reformat unrelated lines during focused changes.
- Mutable globals: 14 in production Goose (`player/decoder.goose`: 10 `g_default_*`, `av/av_session.goose`: 3 `g_default_av_*`, `av/av_mse.goose`: 1 `g_default_mse_audio_dec`), 29 `static` in production C (`app/win32_shell.c`, `shim/video_simd*.c`), and 154 in `tests/*.goose`. Isolate or reset globals when merging test suites.
- `app/main.build`: `goose build v2026.5` omits `c_flags_*` during final linking, so `tools/stamp_win32_exe.py` stamps `IMAGE_SUBSYSTEM_WINDOWS_GUI` post-link.

## Agent rules

- Do not delete existing `tests/*.goose` files until consolidated suites are green (see `docs/test_consolidation_plan.md`).
- Do not silence skipped tests or missing-tool checks.
- Do not edit unrelated files or fix out-of-scope latent bugs silently; record them in reports or issues instead.
- Do not push or merge to `main` without user approval.
