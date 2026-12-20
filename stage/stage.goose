// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// kometa_stage: pure playback control ledger, sync arbiter, and deterministic simulator.
namespace kometa_stage;

import std;
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.1.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import av from "../av";

import .ir;
import .clock_rule;
import .step;
import .adapter_demux;
import .adapter_av;
import .sim;

const KOMETA_STAGE_VERSION: const u8[:] = "0.1.0";

// Returns the semantic version string of kometa_stage.
fn stage_version() -> const u8[:] {
    return KOMETA_STAGE_VERSION;
}
