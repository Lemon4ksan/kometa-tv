# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Lemon4ksan

"""Stage and package a clean Windows x64 release archive for kometa-tv."""

from __future__ import annotations

import argparse
import hashlib
import os
import re
import shutil
import subprocess
import sys
import zipfile
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def sanitize_version(raw: str) -> str:
    cleaned = re.sub(r"[^A-Za-z0-9._+-]+", "-", raw.strip()).strip("-.")
    return cleaned or "dev"


def resolve_version(explicit: str | None) -> str:
    if explicit and explicit.strip():
        return sanitize_version(explicit)
    try:
        proc = subprocess.run(
            ["git", "rev-parse", "--short", "HEAD"],
            cwd=ROOT,
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode == 0:
            short_hash = proc.stdout.strip()
            if short_hash:
                return sanitize_version(short_hash)
    except OSError:
        pass
    return "dev"


def resolve_path(raw: str) -> Path:
    p = Path(raw)
    return p if p.is_absolute() else (ROOT / p)


def collect_stage_files(bin_dir: Path) -> list[tuple[Path, str]]:
    exe_path = bin_dir / "kometa-tv.exe"
    if not exe_path.is_file():
        raise FileNotFoundError(
            f"Missing release binary: {exe_path}\n"
            "Build it first (for example via `just build` / `laptop-run -- goose build -O2 -o bin/kometa-tv.exe app/main.goose`)."
        )

    staged: list[tuple[Path, str]] = [(exe_path, "kometa-tv.exe")]

    raven_candidates = [bin_dir / "raven.dll"]
    if raw_raven := os.environ.get("RAVEN_LIB_PATH"):
        raven_candidates.append(Path(raw_raven))
    for candidate in raven_candidates:
        if candidate.is_file():
            staged.append((candidate, "raven.dll"))
            break

    assoc_script = ROOT / "tools" / "register_windows_assoc.ps1"
    if assoc_script.is_file():
        staged.append((assoc_script, "register_windows_assoc.ps1"))

    for doc_name in ("README.md", "LICENSE", "NOTICE"):
        doc_path = ROOT / doc_name
        if doc_path.is_file():
            staged.append((doc_path, doc_name))

    return staged


def format_size(num_bytes: int) -> str:
    if num_bytes >= 1024 * 1024:
        return f"{num_bytes / (1024 * 1024):.2f} MiB"
    if num_bytes >= 1024:
        return f"{num_bytes / 1024:.1f} KiB"
    return f"{num_bytes} B"


def sha256_file(path: Path) -> str:
    digest = hashlib.sha256()
    with path.open("rb") as fh:
        while True:
            chunk = fh.read(65536)
            if not chunk:
                break
            digest.update(chunk)
    return digest.hexdigest()


def run_stamp_and_verify(
    exe_path: Path,
    version: str,
    skip_stamp: bool,
    no_verify: bool,
) -> None:
    stamper = ROOT / "tools" / "stamp_win32_exe.py"
    if not stamper.is_file():
        raise FileNotFoundError(f"Missing PE stamper script: {stamper}")

    cmd = [sys.executable, str(stamper), str(exe_path)]
    if not skip_stamp and sys.platform == "win32":
        cmd.extend(["--version", version])
    if not no_verify:
        cmd.append("--verify")

    if len(cmd) == 3:
        return

    proc = subprocess.run(cmd, cwd=ROOT, check=False)
    if proc.returncode != 0:
        raise RuntimeError(f"stamp_win32_exe.py failed (exit {proc.returncode}) for {exe_path}")


def write_sha256_manifest(stage_dir: Path, rel_names: list[str]) -> Path:
    lines: list[str] = []
    for rel_name in sorted(rel_names):
        digest = sha256_file(stage_dir / rel_name)
        lines.append(f"{digest}  {rel_name}\n")
    sums_path = stage_dir / "SHA256SUMS.txt"
    sums_path.write_text("".join(lines), encoding="utf-8")
    return sums_path


def build_package(
    bin_dir: Path,
    out_dir: Path,
    version: str,
    dry_run: bool,
    keep_dir: bool,
    skip_stamp: bool = False,
    no_verify: bool = False,
) -> int:
    staged = collect_stage_files(bin_dir)
    release_name = f"kometa-tv-{version}-win64"
    stage_dir = out_dir / release_name
    zip_path = out_dir / f"{release_name}.zip"
    dist_sums_path = out_dir / "SHA256SUMS.txt"

    print(f"Release  : {release_name}")
    print(f"Bin dir  : {bin_dir}")
    print(f"Out dir  : {out_dir}")
    print(f"Archive  : {zip_path}")
    print("Files    :")
    for src, rel_name in staged:
        print(f"  - {rel_name:<28} <- {src} ({format_size(src.stat().st_size)})")
    print(f"  - {'SHA256SUMS.txt':<28} <- generated SHA-256 manifest")

    if dry_run:
        print("Dry run  : no files written.")
        return 0

    out_dir.mkdir(parents=True, exist_ok=True)
    if stage_dir.exists():
        shutil.rmtree(stage_dir)
    if zip_path.exists():
        zip_path.unlink()

    stage_dir.mkdir(parents=True, exist_ok=True)
    try:
        for src, rel_name in staged:
            shutil.copy2(src, stage_dir / rel_name)

        staged_exe = stage_dir / "kometa-tv.exe"
        run_stamp_and_verify(staged_exe, version, skip_stamp=skip_stamp, no_verify=no_verify)

        rel_names = [rel_name for _, rel_name in staged]
        write_sha256_manifest(stage_dir, rel_names)
        archive_names = [*rel_names, "SHA256SUMS.txt"]

        with zipfile.ZipFile(zip_path, "w", compression=zipfile.ZIP_DEFLATED, compresslevel=9) as zf:
            for rel_name in archive_names:
                zf.write(stage_dir / rel_name, arcname=f"{release_name}/{rel_name}")
    finally:
        if not keep_dir and stage_dir.exists():
            shutil.rmtree(stage_dir)

    zip_sha = sha256_file(zip_path)
    dist_sums_path.write_text(f"{zip_sha}  {zip_path.name}\n", encoding="utf-8")

    print(f"Packaged : {zip_path} ({format_size(zip_path.stat().st_size)})")
    print(f"SHA256   : {dist_sums_path} ({zip_sha})")
    if keep_dir:
        print(f"Staged   : {stage_dir}")
    return 0


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Stage kometa-tv Windows x64 release files and build kometa-tv-<version>-win64.zip."
    )
    parser.add_argument("--bin-dir", default="bin", help="Directory containing kometa-tv.exe (default: bin)")
    parser.add_argument("--out-dir", default="dist", help="Output directory for release archive (default: dist)")
    parser.add_argument("--version", default=None, help="Release version tag (default: git short hash or 'dev')")
    parser.add_argument("--dry-run", action="store_true", help="Print staging plan without writing files")
    parser.add_argument("--keep-dir", action="store_true", help="Keep staged release directory alongside the zip")
    parser.add_argument("--skip-stamp", action="store_true", help="Skip stamping icon/manifest/version before zipping")
    parser.add_argument("--no-verify", action="store_true", help="Skip PE Subsystem/RSRC verification check")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    bin_dir = resolve_path(args.bin_dir)
    out_dir = resolve_path(args.out_dir)
    version = resolve_version(args.version)
    try:
        return build_package(
            bin_dir,
            out_dir,
            version,
            dry_run=args.dry_run,
            keep_dir=args.keep_dir,
            skip_stamp=args.skip_stamp,
            no_verify=args.no_verify,
        )
    except (FileNotFoundError, RuntimeError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
