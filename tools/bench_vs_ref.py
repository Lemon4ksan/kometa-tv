# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Lemon4ksan

"""Head-to-head 1080p decode & RGBA render benchmark comparing kometa-tv vs local FFmpeg."""

from __future__ import annotations

import argparse
import dataclasses
import datetime
import json
import math
import os
import platform
import statistics
import subprocess
import sys
import time
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
CLIPS_DIR = ROOT / "scratch" / "bench_clips"
SCRATCH_DIR = ROOT / "scratch"
DEFAULT_RUNNER = ROOT / "bin" / "video_bench_runner.exe"
DEFAULT_BASELINE_JSON = SCRATCH_DIR / "perf_baseline.json"
DEFAULT_LATEST_JSON = SCRATCH_DIR / "perf_latest.json"
DEFAULT_REPORT_MD = SCRATCH_DIR / "perf_report.md"


@dataclasses.dataclass(frozen=True)
class ClipSpec:
    filename: str
    frames: int
    width: int
    height: int
    cmd: list[str]


@dataclasses.dataclass(frozen=True)
class BenchCase:
    name: str
    mode: str
    clip: str
    frames_per_pass: int
    width: int
    height: int
    threads: int
    simd: int
    ff_decoder: str
    ff_threads: int
    ff_raw_pix_fmt: str = ""
    ff_vf: str = ""
    init_kometa_iters: int = 1
    init_ff_loops: int = 1


CLIPS: dict[str, ClipSpec] = {
    "h264_1080p_high.mp4": ClipSpec(
        filename="h264_1080p_high.mp4",
        frames=120,
        width=1920,
        height=1080,
        cmd=[
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30:d=4",
            "-frames:v", "120", "-pix_fmt", "yuv420p",
            "-c:v", "libx264", "-profile:v", "high", "-preset", "medium", "-crf", "22",
            str(CLIPS_DIR / "h264_1080p_high.mp4"),
        ],
    ),
    "vp8_1080p.ivf": ClipSpec(
        filename="vp8_1080p.ivf",
        frames=120,
        width=1920,
        height=1080,
        cmd=[
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30:d=4",
            "-frames:v", "120", "-pix_fmt", "yuv420p",
            "-c:v", "libvpx", "-b:v", "4000k", "-threads", "4",
            str(CLIPS_DIR / "vp8_1080p.ivf"),
        ],
    ),
    "vp9_1080p_8bit.ivf": ClipSpec(
        filename="vp9_1080p_8bit.ivf",
        frames=120,
        width=1920,
        height=1080,
        cmd=[
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30:d=4",
            "-frames:v", "120", "-pix_fmt", "yuv420p",
            "-c:v", "libvpx-vp9", "-tile-columns", "2", "-row-mt", "1", "-threads", "4",
            "-b:v", "0", "-crf", "30", "-speed", "4",
            str(CLIPS_DIR / "vp9_1080p_8bit.ivf"),
        ],
    ),
    "vp9_1080p_10bit.ivf": ClipSpec(
        filename="vp9_1080p_10bit.ivf",
        frames=120,
        width=1920,
        height=1080,
        cmd=[
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30:d=4",
            "-frames:v", "120", "-pix_fmt", "yuv420p10le",
            "-c:v", "libvpx-vp9", "-profile:v", "2", "-tile-columns", "2", "-row-mt", "1",
            "-threads", "4", "-b:v", "0", "-crf", "30", "-speed", "4",
            str(CLIPS_DIR / "vp9_1080p_10bit.ivf"),
        ],
    ),
    "av1_1080p_8bit.ivf": ClipSpec(
        filename="av1_1080p_8bit.ivf",
        frames=90,
        width=1920,
        height=1080,
        cmd=[
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30:d=3",
            "-frames:v", "90", "-pix_fmt", "yuv420p",
            "-c:v", "libsvtav1", "-preset", "8", "-crf", "30",
            "-svtav1-params", "tile-columns=2:tile-rows=1",
            str(CLIPS_DIR / "av1_1080p_8bit.ivf"),
        ],
    ),
    "av1_1080p_10bit.ivf": ClipSpec(
        filename="av1_1080p_10bit.ivf",
        frames=90,
        width=1920,
        height=1080,
        cmd=[
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30:d=3",
            "-frames:v", "90", "-pix_fmt", "yuv420p10le",
            "-c:v", "libsvtav1", "-preset", "8", "-crf", "30",
            "-svtav1-params", "tile-columns=2:tile-rows=1",
            str(CLIPS_DIR / "av1_1080p_10bit.ivf"),
        ],
    ),
    "yuv8_1080p.yuv": ClipSpec(
        filename="yuv8_1080p.yuv",
        frames=1,
        width=1920,
        height=1080,
        cmd=[
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30",
            "-frames:v", "1", "-pix_fmt", "yuv420p", "-f", "rawvideo",
            str(CLIPS_DIR / "yuv8_1080p.yuv"),
        ],
    ),
    "yuv10_1080p.yuv": ClipSpec(
        filename="yuv10_1080p.yuv",
        frames=1,
        width=1920,
        height=1080,
        cmd=[
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30",
            "-frames:v", "1", "-pix_fmt", "yuv420p10le", "-f", "rawvideo",
            str(CLIPS_DIR / "yuv10_1080p.yuv"),
        ],
    ),
    "hdr10_1080p.yuv": ClipSpec(
        filename="hdr10_1080p.yuv",
        frames=1,
        width=1920,
        height=1080,
        cmd=[
            "ffmpeg", "-hide_banner", "-loglevel", "error", "-y",
            "-f", "lavfi", "-i", "testsrc2=s=1920x1080:r=30",
            "-frames:v", "1",
            "-vf", "zscale=pin=bt709:tin=bt709:min=bt709:rin=tv:p=bt2020:t=smpte2084:m=bt2020nc:r=tv,format=yuv420p10le",
            "-f", "rawvideo",
            str(CLIPS_DIR / "hdr10_1080p.yuv"),
        ],
    ),
}

HDR10_FF_VF = (
    "zscale=pin=bt2020:tin=smpte2084:min=bt2020nc:rin=tv:p=bt709:t=linear:npl=100,"
    "format=gbrpf32le,tonemap=reinhard,zscale=t=bt709:r=pc,format=rgba"
)

CASES: list[BenchCase] = [
    BenchCase("h264_1080p_1t", "h264_decode", "h264_1080p_high.mp4", 120, 1920, 1080, 1, 1, "h264", 1),
    BenchCase("h264_1080p_mt", "h264_decode", "h264_1080p_high.mp4", 120, 1920, 1080, 6, 1, "h264", 6),
    BenchCase("vp8_1080p_1t", "vp8_decode", "vp8_1080p.ivf", 120, 1920, 1080, 1, 1, "vp8", 1),
    BenchCase("vp9_8bit_1080p_1t", "vp9_decode", "vp9_1080p_8bit.ivf", 120, 1920, 1080, 1, 1, "vp9", 1),
    BenchCase("vp9_8bit_1080p_mt", "vp9_decode", "vp9_1080p_8bit.ivf", 120, 1920, 1080, 6, 1, "vp9", 0),
    BenchCase("vp9_10bit_1080p_1t", "vp9_decode", "vp9_1080p_10bit.ivf", 120, 1920, 1080, 1, 1, "vp9", 1),
    BenchCase("vp9_10bit_1080p_mt", "vp9_decode", "vp9_1080p_10bit.ivf", 120, 1920, 1080, 6, 1, "vp9", 0),
    BenchCase("av1_8bit_1080p_1t", "av1_decode", "av1_1080p_8bit.ivf", 90, 1920, 1080, 1, 1, "libdav1d", 1),
    BenchCase("av1_8bit_1080p_mt", "av1_decode", "av1_1080p_8bit.ivf", 90, 1920, 1080, 6, 1, "libdav1d", 0),
    BenchCase("av1_10bit_1080p_1t", "av1_decode", "av1_1080p_10bit.ivf", 90, 1920, 1080, 1, 1, "libdav1d", 1),
    BenchCase("av1_10bit_1080p_mt", "av1_decode", "av1_1080p_10bit.ivf", 90, 1920, 1080, 6, 1, "libdav1d", 0),
    BenchCase(
        "yuv8_rgba_1080p",
        "yuv8_rgba",
        "yuv8_1080p.yuv",
        1,
        1920,
        1080,
        1,
        1,
        "",
        1,
        ff_raw_pix_fmt="yuv420p",
        ff_vf="format=rgba",
        init_kometa_iters=150,
        init_ff_loops=180,
    ),
    BenchCase(
        "yuv10_rgba_1080p",
        "yuv10_rgba",
        "yuv10_1080p.yuv",
        1,
        1920,
        1080,
        1,
        1,
        "",
        1,
        ff_raw_pix_fmt="yuv420p10le",
        ff_vf="format=rgba",
        init_kometa_iters=100,
        init_ff_loops=120,
    ),
    BenchCase(
        "hdr10_rgba_1080p",
        "hdr10_rgba",
        "hdr10_1080p.yuv",
        1,
        1920,
        1080,
        1,
        1,
        "",
        1,
        ff_raw_pix_fmt="yuv420p10le",
        ff_vf=HDR10_FF_VF,
        init_kometa_iters=30,
        init_ff_loops=30,
    ),
]


def run_checked(cmd: list[str], env: dict[str, str] | None = None) -> tuple[subprocess.CompletedProcess[str], float]:
    t0 = time.perf_counter()
    proc = subprocess.run(cmd, cwd=ROOT, env=env, capture_output=True, text=True, check=False)
    elapsed_ms = (time.perf_counter() - t0) * 1000.0
    if proc.returncode != 0:
        raise RuntimeError(
            f"Command failed ({proc.returncode}): {' '.join(cmd)}\nstdout:\n{proc.stdout}\nstderr:\n{proc.stderr}"
        )
    return proc, elapsed_ms


def ensure_clips(regen: bool) -> None:
    CLIPS_DIR.mkdir(parents=True, exist_ok=True)
    for name, spec in CLIPS.items():
        path = CLIPS_DIR / name
        if regen or not path.exists() or path.stat().st_size == 0:
            print(f"[gen] {name} ...", flush=True)
            run_checked(spec.cmd)


def parse_kv_line(line: str) -> dict[str, str]:
    out: dict[str, str] = {}
    for tok in line.strip().split():
        if "=" in tok:
            k, v = tok.split("=", 1)
            out[k] = v
    return out


def run_kometa_once(runner: Path, case: BenchCase, iters: int) -> dict[str, float | int | str]:
    clip_path = CLIPS_DIR / case.clip
    env = os.environ.copy()
    if case.simd == 0:
        env["KOMETA_SIMD_DISABLE"] = "1"
    else:
        env.pop("KOMETA_SIMD_DISABLE", None)
    cmd = [
        str(runner),
        case.mode,
        str(clip_path),
        str(iters),
        str(case.threads),
        str(case.simd),
    ]
    proc, _ = run_checked(cmd, env=env)
    flat = "".join(ln.rstrip("\r\n") for ln in proc.stdout.splitlines())
    if "elapsed_ms=" not in flat or "frames=" not in flat:
        raise RuntimeError(f"Unexpected runner output for {case.name}:\n{proc.stdout}")
    kv = parse_kv_line(flat)
    return {
        "mode": kv.get("mode", case.mode),
        "frames": int(kv["frames"]),
        "iters": int(kv["iters"]),
        "w": int(kv["w"]),
        "h": int(kv["h"]),
        "threads": int(kv["threads"]),
        "simd": int(kv["simd"]),
        "elapsed_ms": float(kv["elapsed_ms"]),
        "fps": float(kv["fps"]),
        "mpix_s": float(kv["mpix_s"]),
        "checksum": kv["checksum"],
    }


def benchmark_kometa(runner: Path, case: BenchCase, runs: int, min_ms: float) -> dict[str, float | int | str]:
    iters = case.init_kometa_iters
    probe = run_kometa_once(runner, case, iters)
    probe_ms = float(probe["elapsed_ms"])
    if probe_ms < min_ms:
        scale = min_ms / max(0.5, probe_ms)
        iters = max(iters + 1, min(2000, math.ceil(iters * scale)))

    samples: list[dict[str, float | int | str]] = []
    for _ in range(runs):
        samples.append(run_kometa_once(runner, case, iters))

    checksums = {str(s["checksum"]) for s in samples}
    if len(checksums) != 1:
        raise RuntimeError(f"Non-deterministic checksum for {case.name}: {checksums}")

    fps_med = statistics.median(float(s["fps"]) for s in samples)
    ms_med = statistics.median(float(s["elapsed_ms"]) for s in samples)
    mpix_med = statistics.median(float(s["mpix_s"]) for s in samples)
    return {
        "frames": int(samples[0]["frames"]),
        "iters": iters,
        "elapsed_ms": round(ms_med, 3),
        "fps": round(fps_med, 3),
        "mpix_s": round(mpix_med, 3),
        "checksum": str(samples[0]["checksum"]),
    }


def measure_ffmpeg_startup_ms(runs: int) -> float:
    cmd = [
        "ffmpeg", "-hide_banner", "-loglevel", "error",
        "-f", "lavfi", "-i", "color=s=16x16:r=30",
        "-frames:v", "1", "-f", "null", "-",
    ]
    run_checked(cmd)
    times = [run_checked(cmd)[1] for _ in range(runs)]
    return round(statistics.median(times), 3)


def build_ffmpeg_cmd(case: BenchCase, loops: int) -> list[str]:
    clip_path = CLIPS_DIR / case.clip
    cmd = ["ffmpeg", "-hide_banner", "-loglevel", "error"]
    if case.ff_raw_pix_fmt:
        cmd.extend([
            "-threads", str(case.ff_threads),
            "-f", "rawvideo",
            "-pix_fmt", case.ff_raw_pix_fmt,
            "-s", f"{case.width}x{case.height}",
        ])
        if loops > 1:
            cmd.extend(["-stream_loop", str(loops - 1)])
        cmd.extend(["-i", str(clip_path)])
        if case.ff_vf:
            cmd.extend(["-vf", case.ff_vf])
        cmd.extend(["-f", "null", "-"])
        return cmd

    if case.ff_decoder:
        cmd.extend(["-c:v", case.ff_decoder])
    cmd.extend(["-threads", str(case.ff_threads)])
    if loops > 1:
        cmd.extend(["-stream_loop", str(loops - 1)])
    cmd.extend(["-i", str(clip_path), "-f", "null", "-"])
    return cmd


def benchmark_ffmpeg(case: BenchCase, startup_ms: float, runs: int, min_ms: float) -> dict[str, float | int | str]:
    loops = case.init_ff_loops
    warm_cmd = build_ffmpeg_cmd(case, loops)
    _, warm_ms = run_checked(warm_cmd)
    net_warm = max(1.0, warm_ms - startup_ms)
    if net_warm < min_ms:
        scale = min_ms / net_warm
        loops = max(loops + 1, min(1500, math.ceil(loops * scale)))

    cmd = build_ffmpeg_cmd(case, loops)
    raw_times: list[float] = []
    for _ in range(runs):
        _, ms = run_checked(cmd)
        raw_times.append(ms)

    net_times = [max(1.0, t - startup_ms) for t in raw_times]
    net_med = statistics.median(net_times)
    total_frames = case.frames_per_pass * loops
    fps = total_frames * 1000.0 / net_med
    mpix_s = fps * (case.width * case.height) / 1_000_000.0
    return {
        "codec": case.ff_decoder or "raw_vf",
        "threads": case.ff_threads,
        "loops": loops,
        "frames": total_frames,
        "net_ms": round(net_med, 3),
        "fps": round(fps, 3),
        "mpix_s": round(mpix_s, 3),
    }


def ffmpeg_version_line() -> str:
    proc, _ = run_checked(["ffmpeg", "-version"])
    return proc.stdout.splitlines()[0].strip() if proc.stdout else "unknown"


def render_markdown_report(data: dict[str, object], baseline_map: dict[str, dict[str, object]] | None) -> str:
    lines: list[str] = [
        "# Kometa TV vs FFmpeg 1080p Benchmark Report",
        "",
        f"- Generated: `{data['generated_at']}`",
        f"- Host: `{data['cpu']}`",
        f"- FFmpeg: `{data['ffmpeg_version']}` (startup overhead median: `{data['ffmpeg_startup_ms']} ms`)",
        f"- Runner: `{data['runner']}`",
        "",
    ]
    cases = data["cases"]
    assert isinstance(cases, list)
    has_base = baseline_map is not None and len(baseline_map) > 0
    if has_base:
        lines.append(
            "| Case | Mode | T | Baseline (fps) | Current (fps) | Speedup | Current (MPix/s) | FFmpeg (fps) | Kometa/FFmpeg | Checksum |"
        )
        lines.append("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | --- |")
    else:
        lines.append(
            "| Case | Mode | T | Kometa (fps) | Kometa (MPix/s) | FFmpeg (fps) | FFmpeg (MPix/s) | Kometa/FFmpeg | Checksum |"
        )
        lines.append("| --- | --- | ---: | ---: | ---: | ---: | ---: | ---: | --- |")

    for entry in cases:
        assert isinstance(entry, dict)
        name = str(entry["name"])
        mode = str(entry["mode"])
        threads = int(entry["threads"])
        kom = entry.get("kometa")
        ff = entry.get("ffmpeg")
        k_fps_str = f"{kom['fps']:.2f}" if isinstance(kom, dict) else "-"
        k_mpix_str = f"{kom['mpix_s']:.2f}" if isinstance(kom, dict) else "-"
        k_sum_str = f"`{kom['checksum']}`" if isinstance(kom, dict) else "-"
        f_fps_str = f"{ff['fps']:.2f}" if isinstance(ff, dict) else "-"
        f_mpix_str = f"{ff['mpix_s']:.2f}" if isinstance(ff, dict) else "-"
        ratio_str = f"{entry['ratio_vs_ffmpeg']:.3f}x" if entry.get("ratio_vs_ffmpeg") is not None else "-"
        if has_base:
            assert baseline_map is not None
            b_entry = baseline_map.get(name)
            b_kom = b_entry.get("kometa") if isinstance(b_entry, dict) else None
            b_fps_str = f"{b_kom['fps']:.2f}" if isinstance(b_kom, dict) else "-"
            if isinstance(kom, dict) and isinstance(b_kom, dict) and float(b_kom["fps"]) > 0:
                sp = float(kom["fps"]) / float(b_kom["fps"])
                sp_str = f"{sp:.2f}x"
            else:
                sp_str = "-"
            lines.append(
                f"| `{name}` | `{mode}` | {threads} | {b_fps_str} | {k_fps_str} | {sp_str} | "
                f"{k_mpix_str} | {f_fps_str} | {ratio_str} | {k_sum_str} |"
            )
        else:
            lines.append(
                f"| `{name}` | `{mode}` | {threads} | {k_fps_str} | {k_mpix_str} | "
                f"{f_fps_str} | {f_mpix_str} | {ratio_str} | {k_sum_str} |"
            )
    lines.append("")
    return "\n".join(lines)


def load_baseline_map(path: Path) -> dict[str, dict[str, object]]:
    if not path.exists():
        return {}
    raw = json.loads(path.read_text(encoding="utf-8"))
    out: dict[str, dict[str, object]] = {}
    for entry in raw.get("cases", []):
        if isinstance(entry, dict) and "name" in entry:
            out[str(entry["name"])] = entry
    return out


def parse_args() -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Benchmark kometa-tv 1080p decode/render vs FFmpeg.")
    parser.add_argument("--baseline", action="store_true", help="Write baseline JSON to scratch/perf_baseline.json")
    parser.add_argument("--out", type=Path, default=None, help="Output JSON path")
    parser.add_argument("--report", type=Path, default=DEFAULT_REPORT_MD, help="Output markdown report path")
    parser.add_argument("--runner", type=Path, default=DEFAULT_RUNNER, help="Path to video_bench_runner.exe")
    parser.add_argument("--filter", type=str, default="", help="Only run cases containing this substring")
    parser.add_argument("--runs", type=int, default=3, help="Number of timed runs per case (median)")
    parser.add_argument("--min-ms", type=float, default=300.0, help="Minimum run duration target in ms")
    parser.add_argument("--regen", action="store_true", help="Force regenerate 1080p benchmark clips")
    parser.add_argument("--gen-only", action="store_true", help="Only generate missing clips and exit")
    parser.add_argument("--skip-ffmpeg", action="store_true", help="Skip FFmpeg reference benchmarks")
    parser.add_argument("--skip-kometa", action="store_true", help="Skip Kometa runner benchmarks")
    return parser.parse_args()


def main() -> int:
    args = parse_args()
    ensure_clips(args.regen)
    if args.gen_only:
        print(f"All 1080p benchmark clips ready in {CLIPS_DIR}")
        return 0

    if not args.skip_kometa and not args.runner.exists():
        print(f"Missing runner binary: {args.runner}", file=sys.stderr)
        return 1

    selected = [c for c in CASES if args.filter in c.name] if args.filter else CASES
    if not selected:
        print(f"No cases matched --filter {args.filter!r}", file=sys.stderr)
        return 1

    startup_ms = 0.0 if args.skip_ffmpeg else measure_ffmpeg_startup_ms(args.runs)
    results: list[dict[str, object]] = []
    for case in selected:
        entry: dict[str, object] = {
            "name": case.name,
            "mode": case.mode,
            "clip": case.clip,
            "threads": case.threads,
            "simd": case.simd,
        }
        kom_res: dict[str, float | int | str] | None = None
        ff_res: dict[str, float | int | str] | None = None
        if not args.skip_kometa:
            kom_res = benchmark_kometa(args.runner, case, args.runs, args.min_ms)
            entry["kometa"] = kom_res
        if not args.skip_ffmpeg:
            ff_res = benchmark_ffmpeg(case, startup_ms, args.runs, args.min_ms)
            entry["ffmpeg"] = ff_res
        if kom_res is not None and ff_res is not None and float(ff_res["fps"]) > 0:
            entry["ratio_vs_ffmpeg"] = round(float(kom_res["fps"]) / float(ff_res["fps"]), 4)
        else:
            entry["ratio_vs_ffmpeg"] = None
        k_str = f"kometa={kom_res['fps']:.2f}fps" if kom_res else "kometa=skip"
        f_str = f"ffmpeg={ff_res['fps']:.2f}fps" if ff_res else "ffmpeg=skip"
        r_str = f"ratio={entry['ratio_vs_ffmpeg']:.3f}x" if entry["ratio_vs_ffmpeg"] is not None else ""
        print(f"[bench] {case.name:<20} {k_str:<18} {f_str:<18} {r_str}", flush=True)
        results.append(entry)

    payload: dict[str, object] = {
        "generated_at": datetime.datetime.now(datetime.UTC).isoformat(timespec="seconds"),
        "cpu": f"{platform.processor() or platform.machine()} ({os.cpu_count()} logical)",
        "ffmpeg_version": ffmpeg_version_line(),
        "ffmpeg_startup_ms": startup_ms,
        "runner": str(args.runner.relative_to(ROOT)) if args.runner.is_relative_to(ROOT) else str(args.runner),
        "cases": results,
    }

    SCRATCH_DIR.mkdir(parents=True, exist_ok=True)
    out_path = args.out or (DEFAULT_BASELINE_JSON if args.baseline else DEFAULT_LATEST_JSON)
    out_path.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")
    if args.baseline:
        DEFAULT_LATEST_JSON.write_text(json.dumps(payload, indent=2) + "\n", encoding="utf-8")

    baseline_map = {} if args.baseline else load_baseline_map(DEFAULT_BASELINE_JSON)
    report_text = render_markdown_report(payload, baseline_map)
    args.report.write_text(report_text, encoding="utf-8")
    print(f"Saved JSON  : {out_path}")
    print(f"Saved report: {args.report}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
