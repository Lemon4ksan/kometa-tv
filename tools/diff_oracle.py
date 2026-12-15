# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Lemon4ksan

"""Differential conformance oracle comparing pure-Goose VP8/VP9/H.264/AV1 + IVF/WebM/MKV/MP4
and animated GIF/APNG/WebP against local reference `ffmpeg` raw frames."""

from __future__ import annotations

import argparse
import dataclasses
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ORACLE_DIR = ROOT / "benches" / "data" / "oracle"
RUNNER_BIN = ROOT / "bin" / "video_diff_runner.exe"


@dataclasses.dataclass
class OracleCase:
    name: str
    fmt: str
    codec: str
    lavfi_src: str
    width: int
    height: int
    frames: int
    extra_args: list[str]
    pix_fmt: str = "yuv420p"
    mux_fmt: str = ""
    enc_pix_fmt: str = ""
    audio_src: str = ""
    audio_args: list[str] = dataclasses.field(default_factory=list)


CASES: list[OracleCase] = [
    OracleCase(
        name="vp8_ivf_317x193_life",
        fmt="ivf",
        codec="libvpx",
        lavfi_src="life=s=317x193:rate=25:mold=10:seed=14",
        width=317,
        height=193,
        frames=15,
        extra_args=["-b:v", "200k"],
    ),
    OracleCase(
        name="vp8_ivf_160x120_mandelbrot",
        fmt="ivf",
        codec="libvpx",
        lavfi_src="mandelbrot=s=160x120:rate=25",
        width=160,
        height=120,
        frames=15,
        extra_args=["-b:v", "120k"],
    ),
    OracleCase(
        name="vp8_ivf_4partitions",
        fmt="ivf",
        codec="libvpx",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=12,
        extra_args=["-slices", "2", "-b:v", "150k"],
    ),
    OracleCase(
        name="vp8_webm_altref",
        fmt="webm",
        codec="libvpx",
        lavfi_src="testsrc2=s=112x80:rate=25",
        width=112,
        height=80,
        frames=16,
        extra_args=["-auto-alt-ref", "1", "-lag-in-frames", "8", "-aq-mode", "1", "-b:v", "120k"],
    ),
    OracleCase(
        name="vp8_ivf_profile1_simple_lf",
        fmt="ivf",
        codec="libvpx",
        lavfi_src="testsrc2=s=96x64:rate=25",
        width=96,
        height=64,
        frames=12,
        extra_args=["-profile:v", "1", "-b:v", "100k"],
    ),
    OracleCase(
        name="vp8_ivf_profile3_fullpel",
        fmt="ivf",
        codec="libvpx",
        lavfi_src="smptebars=s=96x64:rate=25",
        width=96,
        height=64,
        frames=12,
        extra_args=["-profile:v", "3", "-b:v", "80k"],
    ),
    OracleCase(
        name="vp8_ivf_highqp",
        fmt="ivf",
        codec="libvpx",
        lavfi_src="testsrc2=s=160x96:rate=25",
        width=160,
        height=96,
        frames=12,
        extra_args=["-crf", "55", "-b:v", "0", "-qmin", "45", "-qmax", "63"],
    ),
    OracleCase(
        name="vp8_ivf_highrate_cat6",
        fmt="ivf",
        codec="libvpx",
        lavfi_src="rgbtestsrc=s=192x128:rate=25",
        width=192,
        height=128,
        frames=10,
        extra_args=["-crf", "4", "-b:v", "2000k"],
    ),
    OracleCase(
        name="vp8_ivf_multi_kf",
        fmt="ivf",
        codec="libvpx",
        lavfi_src="testsrc2=s=80x60:rate=25",
        width=80,
        height=60,
        frames=14,
        extra_args=["-g", "4", "-b:v", "120k"],
    ),
    OracleCase(
        name="h264_base_317x193_life",
        fmt="h264",
        codec="libx264",
        lavfi_src="life=s=318x194:rate=25:mold=10",
        width=318,
        height=194,
        frames=15,
        extra_args=["-profile:v", "baseline", "-refs", "3", "-crf", "22"],
    ),
    OracleCase(
        name="h264_base_mp4_mandelbrot",
        fmt="mp4",
        codec="libx264",
        lavfi_src="mandelbrot=s=160x120:rate=25",
        width=160,
        height=120,
        frames=16,
        extra_args=["-profile:v", "baseline", "-refs", "4", "-crf", "24"],
    ),
    OracleCase(
        name="h264_base_multislice_sub8x8",
        fmt="h264",
        codec="libx264",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=12,
        extra_args=["-profile:v", "baseline", "-slices", "3", "-partitions", "all", "-refs", "3", "-crf", "20"],
    ),
    OracleCase(
        name="h264_main_cavlc_fmp4_highqp",
        fmt="mp4",
        codec="libx264",
        lavfi_src="rgbtestsrc=s=192x128:rate=25",
        width=192,
        height=128,
        frames=12,
        extra_args=["-profile:v", "main", "-coder", "0", "-bf", "0", "-weightp", "0", "-crf", "36", "-movflags", "frag_keyframe+empty_moov+default_base_moof"],
    ),
    OracleCase(
        name="h264_base_multi_kf_crop",
        fmt="mp4",
        codec="libx264",
        lavfi_src="testsrc2=s=82x62:rate=25",
        width=82,
        height=62,
        frames=14,
        extra_args=["-profile:v", "baseline", "-g", "5", "-keyint_min", "5", "-crf", "14"],
    ),
    OracleCase(
        name="h264_main_cabac_ip_mp4",
        fmt="mp4",
        codec="libx264",
        lavfi_src="life=s=162x122:rate=25:mold=10",
        width=162,
        height=122,
        frames=16,
        extra_args=["-profile:v", "main", "-bf", "0", "-weightp", "0", "-refs", "4", "-partitions", "all", "-crf", "20"],
    ),
    OracleCase(
        name="h264_main_cabac_multislice_h264",
        fmt="h264",
        codec="libx264",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=12,
        extra_args=["-profile:v", "main", "-bf", "0", "-weightp", "0", "-slices", "3", "-refs", "3", "-crf", "16"],
    ),
    OracleCase(
        name="h264_main_cavlc_weightp_h264",
        fmt="h264",
        codec="libx264",
        lavfi_src="life=s=128x96:rate=25:mold=10",
        width=128,
        height=96,
        frames=16,
        extra_args=[
            "-profile:v", "main", "-coder", "0", "-bf", "0", "-weightp", "2", "-refs", "3", "-crf", "22",
        ],
    ),
    OracleCase(
        name="h264_main_cavlc_b_mp4",
        fmt="mp4",
        codec="libx264",
        lavfi_src="life=s=160x120:rate=25:mold=10",
        width=160,
        height=120,
        frames=18,
        extra_args=["-profile:v", "main", "-coder", "0", "-bf", "2", "-refs", "3", "-crf", "20"],
    ),
    OracleCase(
        name="h264_main_b_default_mp4",
        fmt="mp4",
        codec="libx264",
        lavfi_src="life=s=160x120:rate=25:mold=10",
        width=160,
        height=120,
        frames=18,
        extra_args=["-profile:v", "main", "-refs", "3", "-bf", "3", "-crf", "20"],
    ),
    OracleCase(
        name="h264_main_b_temporal_h264",
        fmt="h264",
        codec="libx264",
        lavfi_src="life=s=128x96:rate=25:mold=10",
        width=128,
        height=96,
        frames=16,
        extra_args=["-profile:v", "main", "-refs", "3", "-bf", "3", "-direct-pred", "temporal", "-crf", "20"],
    ),
    OracleCase(
        name="h264_main_b_spatial_nopy_h264",
        fmt="h264",
        codec="libx264",
        lavfi_src="life=s=128x96:rate=25:mold=10",
        width=128,
        height=96,
        frames=16,
        extra_args=["-profile:v", "main", "-refs", "3", "-bf", "2", "-direct-pred", "spatial", "-b-pyramid", "none", "-crf", "20"],
    ),
    OracleCase(
        name="h264_main_b_fmp4_refs4",
        fmt="mp4",
        codec="libx264",
        lavfi_src="testsrc2=s=162x122:rate=25",
        width=162,
        height=122,
        frames=18,
        extra_args=["-profile:v", "main", "-bf", "3", "-refs", "4", "-partitions", "all", "-crf", "18", "-movflags", "frag_keyframe+empty_moov+default_base_moof"],
    ),
    OracleCase(
        name="h264_main_b_multislice_h264",
        fmt="h264",
        codec="libx264",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=16,
        extra_args=["-profile:v", "main", "-bf", "2", "-slices", "3", "-refs", "3", "-crf", "20"],
    ),
    OracleCase(
        name="h264_high_cabac_8x8_mp4",
        fmt="mp4",
        codec="libx264",
        lavfi_src="mandelbrot=s=160x120:rate=25",
        width=160,
        height=120,
        frames=16,
        extra_args=[
            "-profile:v", "high", "-coder", "1", "-bf", "0", "-weightp", "0",
            "-partitions", "all", "-x264-params", "8x8dct=1", "-crf", "18",
        ],
    ),
    OracleCase(
        name="h264_high_cavlc_8x8_cqm_h264",
        fmt="h264",
        codec="libx264",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=12,
        extra_args=[
            "-profile:v", "high", "-coder", "0", "-bf", "0", "-weightp", "0",
            "-partitions", "all", "-x264-params", "8x8dct=1:cqm=jvt", "-crf", "20",
        ],
    ),
    OracleCase(
        name="h264_high_weightp_cabac_h264",
        fmt="h264",
        codec="libx264",
        lavfi_src="life=s=128x96:rate=25:mold=10",
        width=128,
        height=96,
        frames=16,
        extra_args=[
            "-profile:v", "high", "-coder", "1", "-bf", "0", "-weightp", "2",
            "-refs", "3", "-x264-params", "8x8dct=1", "-crf", "20",
        ],
    ),
    OracleCase(
        name="h264_high_b_pyramid_mp4",
        fmt="mp4",
        codec="libx264",
        lavfi_src="life=s=160x120:rate=25:mold=10",
        width=160,
        height=120,
        frames=20,
        extra_args=[
            "-profile:v", "high", "-coder", "1", "-bf", "3", "-b_strategy", "2",
            "-b-pyramid", "normal", "-refs", "3", "-weightp", "2", "-partitions", "all",
            "-x264-params", "8x8dct=1:weightb=1", "-crf", "18",
        ],
    ),
    OracleCase(
        name="h264_high_318x194_crop_cabac",
        fmt="h264",
        codec="libx264",
        # Nearest even non-mod-16 crop to 317x193 supported by H.264 4:2:0 (matches h264_base_317x193_life).
        lavfi_src="life=s=318x194:rate=25:mold=10",
        width=318,
        height=194,
        frames=16,
        extra_args=[
            "-profile:v", "high", "-coder", "1", "-bf", "3", "-b_strategy", "2",
            "-b-pyramid", "normal", "-refs", "3", "-weightp", "2", "-partitions", "all",
            "-x264-params", "8x8dct=1:cqm=jvt", "-crf", "20",
        ],
    ),
    OracleCase(
        name="h264_high_fmp4_b_spatial",
        fmt="mp4",
        codec="libx264",
        lavfi_src="testsrc2=s=162x122:rate=25",
        width=162,
        height=122,
        frames=18,
        extra_args=[
            "-profile:v", "high", "-coder", "1", "-bf", "3", "-b_strategy", "2",
            "-b-pyramid", "strict", "-direct-pred", "spatial", "-refs", "3",
            "-partitions", "all", "-x264-params", "8x8dct=1", "-crf", "18",
            "-movflags", "frag_keyframe+empty_moov+default_base_moof",
        ],
    ),
    OracleCase(
        name="vp9_ivf_317x193_life",
        fmt="ivf",
        codec="libvpx-vp9",
        lavfi_src="life=s=317x193:rate=25:mold=10:seed=14",
        width=317,
        height=193,
        frames=14,
        extra_args=["-b:v", "200k"],
    ),
    OracleCase(
        name="vp9_ivf_lossless_iwht",
        fmt="ivf",
        codec="libvpx-vp9",
        lavfi_src="testsrc2=s=96x64:rate=25",
        width=96,
        height=64,
        frames=10,
        extra_args=["-lossless", "1"],
    ),
    OracleCase(
        name="vp9_webm_altref_aq",
        fmt="webm",
        codec="libvpx-vp9",
        lavfi_src="mandelbrot=s=128x96:rate=25",
        width=128,
        height=96,
        frames=16,
        extra_args=["-auto-alt-ref", "1", "-lag-in-frames", "8", "-aq-mode", "1", "-b:v", "140k"],
    ),
    OracleCase(
        name="vp9_ivf_multitile",
        fmt="ivf",
        codec="libvpx-vp9",
        lavfi_src="testsrc2=s=512x128:rate=25",
        width=512,
        height=128,
        frames=8,
        extra_args=["-tile-columns", "1", "-tile-rows", "1", "-b:v", "300k"],
    ),
    OracleCase(
        name="vp9_mp4_multikf_crop",
        fmt="mp4",
        codec="libvpx-vp9",
        lavfi_src="testsrc2=s=162x122:rate=25",
        width=162,
        height=122,
        frames=14,
        extra_args=["-g", "5", "-crf", "24", "-b:v", "0"],
    ),
    OracleCase(
        name="vp9_ivf_profile1_yuv444p",
        fmt="ivf",
        codec="libvpx-vp9",
        lavfi_src="rgbtestsrc=s=96x64:rate=25",
        width=96,
        height=64,
        frames=10,
        extra_args=["-profile:v", "1", "-b:v", "160k"],
        pix_fmt="yuv444p",
    ),
    OracleCase(
        name="vp9_ivf_profile2_10bit",
        fmt="ivf",
        codec="libvpx-vp9",
        lavfi_src="testsrc2=s=162x122:rate=25",
        width=162,
        height=122,
        frames=10,
        extra_args=["-profile:v", "2", "-g", "5", "-crf", "26", "-b:v", "0"],
        pix_fmt="yuv420p10le",
    ),
    OracleCase(
        name="av1_ivf_317x193_life",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="life=s=317x193:rate=25:mold=10:seed=14",
        width=317,
        height=193,
        frames=10,
        extra_args=["-threads", "1", "-cpu-used", "8", "-crf", "30", "-b:v", "0"],
    ),
    OracleCase(
        name="av1_ivf_lossless",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="testsrc2=s=96x64:rate=25",
        width=96,
        height=64,
        frames=6,
        extra_args=["-threads", "1", "-cpu-used", "8", "-aom-params", "lossless=1"],
    ),
    OracleCase(
        name="av1_webm_altref",
        fmt="webm",
        codec="libaom-av1",
        lavfi_src="mandelbrot=s=128x96:rate=25",
        width=128,
        height=96,
        frames=12,
        extra_args=[
            "-threads", "1", "-cpu-used", "8", "-auto-alt-ref", "1", "-lag-in-frames", "8",
            "-aq-mode", "1", "-crf", "28", "-b:v", "0",
        ],
    ),
    OracleCase(
        name="av1_ivf_multitile",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="testsrc2=s=512x128:rate=25",
        width=512,
        height=128,
        frames=5,
        extra_args=["-threads", "1", "-cpu-used", "8", "-tiles", "2x2", "-crf", "30", "-b:v", "0"],
    ),
    OracleCase(
        name="av1_mp4_multikf",
        fmt="mp4",
        codec="libaom-av1",
        lavfi_src="testsrc2=s=162x122:rate=25",
        width=162,
        height=122,
        frames=10,
        extra_args=["-threads", "1", "-cpu-used", "8", "-g", "5", "-crf", "28", "-b:v", "0"],
    ),
    OracleCase(
        name="av1_fmp4_empty_av1c",
        fmt="mp4",
        codec="libaom-av1",
        lavfi_src="rgbtestsrc=s=160x120:rate=25",
        width=160,
        height=120,
        frames=8,
        extra_args=[
            "-threads", "1", "-cpu-used", "8", "-g", "4", "-crf", "28", "-b:v", "0",
            "-movflags", "frag_keyframe+empty_moov+default_base_moof",
        ],
    ),
    OracleCase(
        name="av1_ivf_scc_intrabc_palette",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="testsrc2=s=256x128:rate=25",
        width=256,
        height=128,
        frames=4,
        extra_args=[
            "-threads", "1", "-cpu-used", "8", "-usage", "allintra", "-crf", "24", "-b:v", "0",
            "-enable-intrabc", "1", "-enable-palette", "1",
        ],
    ),
    OracleCase(
        name="av1_ivf_yuv422p",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="smptebars=s=128x96:rate=25",
        width=128,
        height=96,
        frames=6,
        extra_args=["-threads", "1", "-cpu-used", "8", "-crf", "26", "-b:v", "0"],
        pix_fmt="yuv422p",
    ),
    OracleCase(
        name="av1_ivf_profile1_yuv444p",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="rgbtestsrc=s=96x64:rate=25",
        width=96,
        height=64,
        frames=6,
        extra_args=["-threads", "1", "-cpu-used", "8", "-profile:v", "1", "-crf", "26", "-b:v", "0"],
        pix_fmt="yuv444p",
    ),
    OracleCase(
        name="av1_ivf_monochrome_gray",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="life=s=96x64:rate=25:mold=10",
        width=96,
        height=64,
        frames=6,
        extra_args=["-threads", "1", "-cpu-used", "8", "-crf", "26", "-b:v", "0"],
        pix_fmt="gray",
    ),
    # Wave 3A: AV1 film grain and 10-bit (main profile, alt-ref + loop restoration, film grain)
    OracleCase(
        name="av1_ivf_film_grain",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=8,
        extra_args=["-threads", "1", "-cpu-used", "8", "-crf", "28", "-b:v", "0", "-aom-params", "film-grain-test=1"],
        pix_fmt="yuv420p",
    ),
    OracleCase(
        name="av1_ivf_10bit",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="testsrc2=s=162x122:rate=25",
        width=162,
        height=122,
        frames=8,
        extra_args=["-threads", "1", "-cpu-used", "8", "-g", "4", "-crf", "26", "-b:v", "0"],
        pix_fmt="yuv420p10le",
    ),
    OracleCase(
        name="av1_ivf_10bit_altref_lr",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="mandelbrot=s=128x96:rate=25",
        width=128,
        height=96,
        frames=10,
        extra_args=[
            "-threads", "1", "-cpu-used", "8", "-auto-alt-ref", "1", "-lag-in-frames", "6",
            "-crf", "26", "-b:v", "0",
        ],
        pix_fmt="yuv420p10le",
    ),
    OracleCase(
        name="av1_ivf_10bit_film_grain",
        fmt="ivf",
        codec="libaom-av1",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=6,
        extra_args=["-threads", "1", "-cpu-used", "8", "-crf", "26", "-b:v", "0", "-aom-params", "film-grain-test=1"],
        pix_fmt="yuv420p10le",
    ),
    # Wave 2: MKV container (H.264, VP9, AV1, audio track alongside H.264)
    OracleCase(
        name="h264_mkv_cabac_high",
        fmt="mkv",
        mux_fmt="matroska",
        codec="libx264",
        lavfi_src="life=s=160x120:rate=25:mold=10",
        width=160,
        height=120,
        frames=16,
        extra_args=["-profile:v", "high", "-coder", "1", "-bf", "2", "-x264-params", "8x8dct=1", "-crf", "20"],
    ),
    OracleCase(
        name="vp9_mkv_multikf",
        fmt="mkv",
        mux_fmt="matroska",
        codec="libvpx-vp9",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=12,
        extra_args=["-g", "5", "-crf", "26", "-b:v", "0"],
    ),
    OracleCase(
        name="av1_mkv_altref",
        fmt="mkv",
        mux_fmt="matroska",
        codec="libaom-av1",
        lavfi_src="mandelbrot=s=128x96:rate=25",
        width=128,
        height=96,
        frames=10,
        extra_args=[
            "-threads", "1", "-cpu-used", "8", "-auto-alt-ref", "1", "-lag-in-frames", "6",
            "-crf", "28", "-b:v", "0",
        ],
    ),
    OracleCase(
        name="mkv_laced_audio_h264",
        fmt="mkv",
        mux_fmt="matroska",
        codec="libx264",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=12,
        extra_args=["-profile:v", "main", "-bf", "2", "-crf", "22"],
        audio_src="sine=frequency=1000:sample_rate=48000",
        audio_args=["-shortest", "-c:a", "aac", "-b:a", "64k"],
    ),
    # Wave 2: Animated images (GIF, APNG, lossless Animated WebP)
    OracleCase(
        name="anim_gif_testsrc",
        fmt="gif",
        codec="gif",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=8,
        extra_args=[],
        pix_fmt="rgba",
        enc_pix_fmt="pal8",
    ),
    OracleCase(
        name="anim_apng_rgba",
        fmt="png",
        mux_fmt="apng",
        codec="apng",
        lavfi_src=(
            "color=c=black@0.0:s=96x64:r=25,format=rgba,"
            "geq=r='if(lt(abs(X-(12+N*8)),10)*lt(abs(Y-32),10),255,if(lt(X,20)*lt(Y,20),40,0))'"
            ":g='if(lt(abs(X-(12+N*8)),10)*lt(abs(Y-32),10),120,if(lt(X,20)*lt(Y,20),200,0))'"
            ":b='if(lt(abs(X-(12+N*8)),10)*lt(abs(Y-32),10),60,if(lt(X,20)*lt(Y,20),220,0))'"
            ":a='if(lt(abs(X-(12+N*8)),10)*lt(abs(Y-32),10),200,if(lt(X,20)*lt(Y,20),128,0))'"
        ),
        width=96,
        height=64,
        frames=8,
        extra_args=["-plays", "0"],
        pix_fmt="rgba",
    ),
    OracleCase(
        name="anim_webp_lossless",
        fmt="webp",
        codec="libwebp_anim",
        lavfi_src=(
            "testsrc2=s=96x64:rate=25,format=rgba,"
            "geq=r='r(X,Y)':g='g(X,Y)':b='b(X,Y)'"
            ":a='if(lt(mod(X+N*8,96),48),255,if(lt(Y,32),0,128))'"
        ),
        width=96,
        height=64,
        frames=8,
        extra_args=["-lossless", "1", "-loop", "0"],
        pix_fmt="rgba",
        enc_pix_fmt="bgra",
    ),
]


def run_cmd(cmd: list[str], cwd: Path = ROOT) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(cmd, check=False, cwd=cwd, capture_output=True, text=True)
    if proc.returncode != 0:
        raise RuntimeError(
            f"Command failed ({proc.returncode}): {' '.join(cmd)}\n"
            f"stdout:\n{proc.stdout}\nstderr:\n{proc.stderr}"
        )
    return proc


def build_runner() -> None:
    (ROOT / "bin").mkdir(parents=True, exist_ok=True)
    run_cmd([
        "pwsh", "-NoProfile", "-Command",
        (
            "laptop-run -- goose build -O2 -o bin/video_diff_runner.exe tools/video_diff_runner.goose; "
            "if ($LASTEXITCODE -eq 0) { laptop-run --pull bin/video_diff_runner.exe }"
        ),
    ])


def generate_and_ref_decode(spec: OracleCase) -> tuple[Path, Path]:
    ORACLE_DIR.mkdir(parents=True, exist_ok=True)
    in_path = ORACLE_DIR / f"{spec.name}.{spec.fmt}"
    raw_ext = "rgba" if spec.pix_fmt == "rgba" else "yuv"
    ref_path = ORACLE_DIR / f"{spec.name}.ref.{raw_ext}"
    out_mux_fmt = spec.mux_fmt or spec.fmt
    enc_pf = spec.enc_pix_fmt or spec.pix_fmt
    enc_cmd = ["ffmpeg", "-y", "-f", "lavfi", "-i", spec.lavfi_src]
    if spec.audio_src:
        enc_cmd.extend(["-f", "lavfi", "-i", spec.audio_src])
    enc_cmd.extend([
        "-frames:v", str(spec.frames),
        "-pix_fmt", enc_pf,
        "-c:v", spec.codec, *spec.extra_args,
    ])
    if spec.audio_src:
        enc_cmd.extend(["-map", "0:v:0", "-map", "1:a:0", *spec.audio_args])
    enc_cmd.extend(["-f", out_mux_fmt, str(in_path)])
    run_cmd(enc_cmd)
    dec_cmd = [
        "ffmpeg", "-y", "-i", str(in_path),
        "-map", "0:v:0",
        "-f", "rawvideo", "-pix_fmt", spec.pix_fmt, str(ref_path),
    ]
    run_cmd(dec_cmd)
    return in_path, ref_path


def find_first_diff(got: bytes, ref: bytes, w: int, h: int, pix_fmt: str) -> str:
    if pix_fmt == "rgba":
        frame_sz = w * h * 4
        if frame_sz == 0:
            return f"empty frame dimensions w={w} h={h} pix_fmt={pix_fmt}"
        limit = min(len(got), len(ref))
        for i in range(limit):
            if got[i] != ref[i]:
                fidx = i // frame_sz
                rem = i % frame_sz
                px = rem // 4
                ch = rem % 4
                r, c = px // w, px % w
                return f"frame={fidx} RGBA({r},{c}) ch={ch} got={got[i]} ref={ref[i]}"
        return f"length mismatch got={len(got)} ref={len(ref)}"
    if pix_fmt in ("gray", "gray8", "gray10le"):
        cw, ch = 0, 0
    elif pix_fmt in ("yuv444p", "yuv444p10le"):
        cw, ch = w, h
    elif pix_fmt in ("yuv422p", "yuv422p10le"):
        cw, ch = (w + 1) // 2, h
    else:
        cw, ch = (w + 1) // 2, (h + 1) // 2
    bps = 2 if pix_fmt.endswith("10le") else 1
    y_sz = w * h * bps
    uv_sz = cw * ch * bps
    frame_sz = y_sz + 2 * uv_sz
    if frame_sz == 0:
        return f"empty frame dimensions w={w} h={h} pix_fmt={pix_fmt}"
    limit = min(len(got), len(ref))
    for i in range(limit):
        if got[i] != ref[i]:
            fidx = i // frame_sz
            rem = i % frame_sz
            if rem < y_sz:
                sample_off = rem // bps
                plane, r, c = "Y", sample_off // w, sample_off % w
            elif uv_sz > 0 and rem < y_sz + uv_sz:
                sample_off = (rem - y_sz) // bps
                plane, r, c = "U", sample_off // cw, sample_off % cw
            elif uv_sz > 0:
                sample_off = (rem - y_sz - uv_sz) // bps
                plane, r, c = "V", sample_off // cw, sample_off % cw
            else:
                sample_off = rem // bps
                plane, r, c = "Y", sample_off // w, sample_off % w
            if bps == 2:
                s_idx = (i // 2) * 2
                if s_idx + 1 < limit:
                    got_val = int.from_bytes(got[s_idx : s_idx + 2], "little")
                    ref_val = int.from_bytes(ref[s_idx : s_idx + 2], "little")
                else:
                    got_val, ref_val = got[i], ref[i]
            else:
                got_val, ref_val = got[i], ref[i]
            return f"frame={fidx} {plane}({r},{c}) got={got_val} ref={ref_val}"
    return f"length mismatch got={len(got)} ref={len(ref)}"


def verify_case(spec: OracleCase) -> bool:
    in_path, ref_path = generate_and_ref_decode(spec)
    raw_ext = "rgba" if spec.pix_fmt == "rgba" else "yuv"
    got_path = ORACLE_DIR / f"{spec.name}.got.{raw_ext}"
    proc = run_cmd([str(RUNNER_BIN), str(in_path), str(got_path)])
    got = got_path.read_bytes()
    ref = ref_path.read_bytes()
    if got == ref:
        summary = proc.stdout.strip()
        print(f"[PASS] {spec.name}: exact match ({len(got)} bytes) | {summary}")
        return True
    diff_cnt = sum(1 for a, b in zip(got, ref) if a != b) + abs(len(got) - len(ref))
    detail = find_first_diff(got, ref, spec.width, spec.height, spec.pix_fmt)
    print(f"[FAIL] {spec.name}: {diff_cnt} differing bytes, first {detail}")
    return False


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--rebuild", action="store_true", help="Rebuild video_diff_runner.exe on laptop")
    parser.add_argument(
        "--filter", type=str, default="", help="Only run cases whose name contains this substring"
    )
    args = parser.parse_args()
    selected = [spec for spec in CASES if args.filter in spec.name] if args.filter else CASES
    if not selected:
        print(f"No oracle cases matched --filter {args.filter!r}")
        return 1
    if args.rebuild or not RUNNER_BIN.exists():
        print("Building video_diff_runner.exe on laptop...")
        build_runner()
    ok_all = True
    for spec in selected:
        if not verify_case(spec):
            ok_all = False
    return 0 if ok_all else 1


if __name__ == "__main__":
    sys.exit(main())
