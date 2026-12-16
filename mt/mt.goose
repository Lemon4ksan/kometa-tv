// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// kometa_av1_mt: Opt-in multi-threaded AV1 tile pool layered above kometa_video Sans-IO entrypoints.
namespace kometa_av1_mt;

import std;
import kometa_tv from "..";

import .av1_mt;
import .vp9_mt;
import .h264_mt;

const AV1_MT_VERSION: const u8[:] = "0.1.0";

// Returns the semantic version string of kometa_av1_mt.
fn av1_mt_version() -> const u8[:] {
    return AV1_MT_VERSION;
}
