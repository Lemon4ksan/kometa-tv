// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// kometa_video: freestanding pure-Goose video codec and color conversion package.
namespace kometa_video;

import std;

import render.frame;
import render.yuv_rgb;
import codec.bool_decoder;
import codec.vp8_tables;
import codec.vp8_idct;
import codec.vp8_intra;
import codec.vp8_inter;
import codec.vp8_loopfilter;
import codec.vp8_entropy;
import codec.vp8_tokens;
import codec.vp8;
import codec.h264_bits;
import codec.h264_ps;
import codec.h264_tables;
import codec.h264_transform;
import codec.h264_cavlc;
import codec.h264_intra;
import codec.h264_inter;
import codec.h264_deblock;
import codec.h264_dpb;
import codec.h264_ctx;
import codec.h264_b_inter;
import codec.h264_mb;
import codec.h264_cabac_tables;
import codec.h264_cabac;
import codec.h264_cabac_ctx;
import codec.h264_cabac_res;
import codec.h264_cabac_mb;
import codec.h264_cabac_b;
import codec.h264;

const VIDEO_CODEC_VERSION: const u8[:] = "0.1.0";

// Returns the current semantic version string of kometa_video.
fn video_codec_version() -> const u8[:] {
    return VIDEO_CODEC_VERSION;
}
