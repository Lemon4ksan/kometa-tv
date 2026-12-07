# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Lemon4ksan

"""Differential conformance oracle comparing pure-Goose VP8 + IVF/WebM
against local reference `ffmpeg` (`yuv420p` raw frames)."""

from __future__ import annotations

import argparse
import dataclasses
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ORACLE_DIR = ROOT / "benches" / "data" / "oracle"
RUNNER_BIN = ROOT / "bin" / "vp8_diff_runner.exe"


@dataclasses.dataclass
class Vp8Case:
    name: str
    fmt: str
    lavfi_src: str
    width: int
    height: int
    frames: int
    extra_args: list[str]


CASES: list[Vp8Case] = [
    Vp8Case(
        name="vp8_ivf_317x193_life",
        fmt="ivf",
        lavfi_src="life=s=317x193:rate=25:mold=10",
        width=317,
        height=193,
        frames=15,
        extra_args=["-b:v", "200k"],
    ),
    Vp8Case(
        name="vp8_ivf_160x120_mandelbrot",
        fmt="ivf",
        lavfi_src="mandelbrot=s=160x120:rate=25",
        width=160,
        height=120,
        frames=15,
        extra_args=["-b:v", "120k"],
    ),
    Vp8Case(
        name="vp8_ivf_4partitions",
        fmt="ivf",
        lavfi_src="testsrc2=s=128x96:rate=25",
        width=128,
        height=96,
        frames=12,
        extra_args=["-slices", "2", "-b:v", "150k"],
    ),
    Vp8Case(
        name="vp8_webm_altref",
        fmt="webm",
        lavfi_src="testsrc2=s=112x80:rate=25",
        width=112,
        height=80,
        frames=16,
        extra_args=["-auto-alt-ref", "1", "-lag-in-frames", "8", "-aq-mode", "1", "-b:v", "120k"],
    ),
    Vp8Case(
        name="vp8_ivf_profile1_simple_lf",
        fmt="ivf",
        lavfi_src="testsrc2=s=96x64:rate=25",
        width=96,
        height=64,
        frames=12,
        extra_args=["-profile:v", "1", "-b:v", "100k"],
    ),
    Vp8Case(
        name="vp8_ivf_profile3_fullpel",
        fmt="ivf",
        lavfi_src="smptebars=s=96x64:rate=25",
        width=96,
        height=64,
        frames=12,
        extra_args=["-profile:v", "3", "-b:v", "80k"],
    ),
    Vp8Case(
        name="vp8_ivf_highqp",
        fmt="ivf",
        lavfi_src="testsrc2=s=160x96:rate=25",
        width=160,
        height=96,
        frames=12,
        extra_args=["-crf", "55", "-b:v", "0", "-qmin", "45", "-qmax", "63"],
    ),
    Vp8Case(
        name="vp8_ivf_highrate_cat6",
        fmt="ivf",
        lavfi_src="rgbtestsrc=s=192x128:rate=25",
        width=192,
        height=128,
        frames=10,
        extra_args=["-crf", "4", "-b:v", "2000k"],
    ),
    Vp8Case(
        name="vp8_ivf_multi_kf",
        fmt="ivf",
        lavfi_src="testsrc2=s=80x60:rate=25",
        width=80,
        height=60,
        frames=14,
        extra_args=["-g", "4", "-b:v", "120k"],
    ),
]


def run_cmd(cmd: list[str], cwd: Path = ROOT) -> subprocess.CompletedProcess[str]:
    proc = subprocess.run(cmd, cwd=cwd, capture_output=True, text=True)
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
        "laptop-run -- goose build -O2 -o bin/vp8_diff_runner.exe tools/vp8_diff_runner.goose; "
        "if ($LASTEXITCODE -eq 0) { laptop-run --pull bin/vp8_diff_runner.exe }",
    ])


def generate_and_ref_decode(spec: Vp8Case) -> tuple[Path, Path]:
    ORACLE_DIR.mkdir(parents=True, exist_ok=True)
    in_path = ORACLE_DIR / f"{spec.name}.{spec.fmt}"
    ref_path = ORACLE_DIR / f"{spec.name}.ref.yuv"
    enc_cmd = [
        "ffmpeg", "-y", "-f", "lavfi", "-i", spec.lavfi_src,
        "-frames:v", str(spec.frames),
        "-pix_fmt", "yuv420p",
        "-c:v", "libvpx", *spec.extra_args,
        "-f", spec.fmt, str(in_path),
    ]
    run_cmd(enc_cmd)
    dec_cmd = [
        "ffmpeg", "-y", "-i", str(in_path),
        "-f", "rawvideo", "-pix_fmt", "yuv420p", str(ref_path),
    ]
    run_cmd(dec_cmd)
    return in_path, ref_path


def find_first_diff(got: bytes, ref: bytes, w: int, h: int) -> str:
    cw = (w + 1) // 2
    ch = (h + 1) // 2
    y_sz = w * h
    uv_sz = cw * ch
    frame_sz = y_sz + 2 * uv_sz
    limit = min(len(got), len(ref))
    for i in range(limit):
        if got[i] != ref[i]:
            fidx = i // frame_sz
            rem = i % frame_sz
            if rem < y_sz:
                plane, r, c = "Y", rem // w, rem % w
            elif rem < y_sz + uv_sz:
                off = rem - y_sz
                plane, r, c = "U", off // cw, off % cw
            else:
                off = rem - y_sz - uv_sz
                plane, r, c = "V", off // cw, off % cw
            return f"frame={fidx} {plane}({r},{c}) got={got[i]} ref={ref[i]}"
    return f"length mismatch got={len(got)} ref={len(ref)}"


def verify_case(spec: Vp8Case) -> bool:
    in_path, ref_path = generate_and_ref_decode(spec)
    got_path = ORACLE_DIR / f"{spec.name}.got.yuv"
    proc = run_cmd([str(RUNNER_BIN), str(in_path), str(got_path)])
    got = got_path.read_bytes()
    ref = ref_path.read_bytes()
    if got == ref:
        summary = proc.stdout.strip()
        print(f"[PASS] {spec.name}: exact match ({len(got)} bytes) | {summary}")
        return True
    diff_cnt = sum(1 for a, b in zip(got, ref) if a != b) + abs(len(got) - len(ref))
    detail = find_first_diff(got, ref, spec.width, spec.height)
    print(f"[FAIL] {spec.name}: {diff_cnt} differing bytes, first {detail}")
    return False


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--rebuild", action="store_true", help="Rebuild vp8_diff_runner.exe on laptop")
    args = parser.parse_args()
    if args.rebuild or not RUNNER_BIN.exists():
        print("Building vp8_diff_runner.exe on laptop...")
        build_runner()
    ok_all = True
    for spec in CASES:
        if not verify_case(spec):
            ok_all = False
    return 0 if ok_all else 1


if __name__ == "__main__":
    sys.exit(main())
