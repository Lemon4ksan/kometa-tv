// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// kometa_tv: video-only container demuxers and decoding pipeline for browser and standalone use.
namespace kometa_tv;

import std;

import media.types;
import media.ebml;
import media.ivf;
import media.webm;

const KOMETA_TV_VERSION: const u8[:] = "0.1.0";

// Returns the current semantic version string of kometa_tv.
fn version() -> const u8[:] {
    return KOMETA_TV_VERSION;
}
