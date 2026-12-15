// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// kometa_tv: video-only container demuxers and decoding pipeline for browser and standalone use.
namespace kometa_tv;

import std;

import media.types;
import media.ebml;
import media.ivf;
import media.webm;
import media.isobmff;
import media.mp4;
import media.anim_types;
import media.anim_gif;
import media.anim_png_px;
import media.anim_apng;
import media.anim_webp;
import media.anim_img;

import render.frame;
import render.yuv_rgb;
import codec.common;
import codec.simd_bridge;
import codec.telemetry;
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
import codec.h264_cavlc_b;
import codec.h264;
import codec.vp9_tables;
import codec.vp9_scan;
import codec.vp9_transform;
import codec.vp9_prob;
import codec.vp9_header;
import codec.vp9_predict;
import codec.vp9_mv;
import codec.vp9_loopfilter;
import codec.vp9_tile;
import codec.vp9;
import codec.av1_tables;
import codec.av1_scan;
import codec.av1_entropy;
import codec.av1_cdf_data;
import codec.av1_cdf;
import codec.av1_obu;
import codec.av1_frame_hdr;
import codec.av1_grain;
import codec.av1_tx1d;
import codec.av1_transform;
import codec.av1_predict_intra;
import codec.av1_predict_inter;
import codec.av1_mv;
import codec.av1_filter;
import codec.av1_qm;
import codec.av1_ctx;
import codec.av1_recon;
import codec.av1_tile;
import codec.av1;
import codec.deflate;
import codec.gif_lzw;
import codec.vp8l;
import player.decoder;
import player.pipeline;

const KOMETA_TV_VERSION: const u8[:] = "0.1.0";

// Returns the current semantic version string of kometa_tv.
fn version() -> const u8[:] {
    return KOMETA_TV_VERSION;
}
