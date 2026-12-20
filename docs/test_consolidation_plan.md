# Test consolidation plan

This document maps a future consolidation of the `tests/` suite without deleting or altering any existing test files.

## Current inventory

Pre-existing tests (before adding `tests/stage_sim_test.goose`): 57 `.goose` files totaling 18,786 non-blank, non-comment SLOC, plus 1 orphaned C file (`tests/shim_safety_test.c`, 1,521 lines).

With `tests/stage_sim_test.goose` (133 SLOC), `tests/` holds 58 `.goose` files (18,919 SLOC) and 1 C test file.

- `codec_h264_*.goose`: 13 files, 1,773 SLOC
- `codec_av1_*.goose`: 8 files, 1,670 SLOC
- `codec_vp9_*.goose`: 6 files, 909 SLOC
- `codec_vp8*.goose`: 6 files, 1,026 SLOC (5 `codec_vp8_*` files at 588 SLOC + `codec_vp8l_test.goose` at 438 SLOC)
- Other codec tests (`bool_decoder`, `deflate`, `gif_lzw`, `telemetry`): 4 files, 998 SLOC
- `media_*.goose`: 5 files, 2,599 SLOC
- `av_*.goose`: 11 files, 5,679 SLOC
- Standalone (`player_test`, `hud_test`, `render_yuv_test`, `fuzz_media_test`, `stage_sim_test`): 5 files, 4,265 SLOC

## Target 8 thematic suites

1. `tests/suite_codec_h264.goose`: fold the 13 `codec_h264_*` files (keep `codec_h264_fuzz_test.goose` as a separate sub-function or standalone target if runtime dominates).
2. `tests/suite_codec_av1.goose`: fold the 8 `codec_av1_*` files.
3. `tests/suite_codec_vp9.goose`: fold the 6 `codec_vp9_*` files.
4. `tests/suite_codec_vp8_img.goose`: fold the 5 `codec_vp8_*` files, `codec_vp8l_test.goose`, `codec_bool_decoder_test.goose`, `codec_deflate_test.goose`, `codec_gif_lzw_test.goose`, and `codec_telemetry_test.goose`.
5. `tests/suite_media.goose`: fold the 5 `media_*` files (`anim`, `ebml`, `ivf`, `mp4`, `webm`), keeping `fuzz_media_test.goose` isolated if soak time grows.
6. `tests/suite_av_pure.goose`: fold stateless/caller-owned `av_*` tests (`av_clock`, `av_ckpt`, `av_ctrl`, `av_playlist`, `av_prefs`, `av_scopes`, `av_sub`, `av_audio_meter`).
7. `tests/suite_av_session_player.goose`: group `av_session`, `av_stream`, `av_mse`, and `player_test` with explicit reset calls or separate processes (see global isolation below).
8. `tests/suite_ui_render_stage.goose` (or keep `hud_test.goose`, `render_yuv_test.goose`, and `stage_sim_test.goose` separate so UI tests stay decoupled from codec-only CI filters).

## Global state isolation

Phase 1 static audit counted:

- 154 mutable module-scope `var` globals across `tests/*.goose`. Before concatenating files into a suite, convert file-scope test scratch buffers into local variables inside each `test_*` function or prefix them per module section so merged files do not collide or leak state across test cases.
- 14 production Goose globals across 3 files: `player/decoder.goose` (10 `g_default_*` work structs), `av/av_session.goose` (3 `g_default_av_*` structs), and `av/av_mse.goose` (1 `g_default_mse_audio_dec`). Tests calling `default_codec_work()` or `default_av_work()` must either run in separate processes or explicitly reset the returned struct before each sub-test.
- 29 production C `static` globals (including `app/win32_shell.c` and `shim/video_simd*.c` MT context pools). Any MT or shell test must free its context (`ktv_*_mt_free_ctx`) before the next sub-test runs.

## Orphaned `tests/shim_safety_test.c`

`tests/shim_safety_test.c` is referenced in `README.md` but is not compiled or run by `Justfile`, `.litconfig`, or `.github/workflows/ci.yml`. Wire it as a separate C check:

1. Add a `test-shim-c` recipe in `Justfile` compiling `tests/shim_safety_test.c` together with `shim/video_simd.c`, `shim/video_simd_vp89.c`, `shim/video_simd_h264.c`, and `shim/video_simd_av1.c` using `-std=c11 -O1 -Wall -Wextra -Werror` (and `-fsanitize=address,undefined` on Linux/macOS CI).
2. Add a run step in the `c-shims` CI job after object compilation succeeds (skip sanitizer flags on MinGW if unavailable).
3. Run both default SIMD and `KOMETA_SIMD_DISABLE=1` scalar modes.

## Restoring missing `.lit/baseline` and `.lit/sloc-baseline`

`.litconfig` declares `baseline = .lit/baseline` and `sloc_baseline = .lit/sloc-baseline`, but neither file exists on disk (`.lit/sloc-map` is committed). CI and `Justfile` currently pass `--no-baseline` to `goose-lit sloc`.

To restore ratcheting safely:

1. Run a clean single-threaded `goose-lit gate . 25 --save-baseline` (or equivalent `goose-lit` baseline save command) on the pinned CI Goose version so `.lit/baseline` matches CI.
2. Run `goose-lit sloc . --save-baseline` after confirming `stage/` exclusion rules in `.litconfig` match the intended scope (`sloc_exclude` currently excludes `tests/, tools/, benches/, docs/`).
3. Update `Justfile:50` and `.github/workflows/ci.yml:195` to drop `--no-baseline` once both baseline files are committed and verified on CI.
4. Keep `sloc_bce_entries` in `.litconfig` updated when adding standalone entry points.
