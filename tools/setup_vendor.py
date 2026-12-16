# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Lemon4ksan

"""Set up `vendor/` dependencies (`goose-raven`, and `kometa-fm` for `audio/`).

`kometa-fm@v0.1.0` (`kometa`) and `goose-etch@v0.1.0` (`etch`) are resolved by
Goose directly from `github.com/Lemon4ksan/...` imports (`goose fetch`).
`vendor/` is still used for `goose-raven` and the `../vendor/kometa-fm/audio`
subpath (`kometa_audio`) imported by `app/main.goose`.

Uses sibling checkouts when available (NTFS junctions on Windows, symlinks on POSIX),
or shallow-clones upstream repositories when missing.
"""

from __future__ import annotations

import argparse
import os
import shutil
import stat
import subprocess
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
VENDOR_DIR = ROOT / "vendor"


@dataclass(frozen=True)
class VendorDep:
    name: str
    url: str
    marker: str
    default_branch: str | None = None


DEPS: tuple[VendorDep, ...] = (
    VendorDep("goose-raven", "https://github.com/Lemon4ksan/goose-raven.git", "raven.goose"),
    VendorDep(
        "kometa-fm",
        "https://github.com/Lemon4ksan/kometa-fm.git",
        "audio/kometa_audio.goose",
        default_branch="v0.1.0",
    ),
)


def _is_reparse_or_link(path: Path) -> bool:
    if path.is_symlink():
        return True
    if os.name == "nt":
        is_junction = getattr(path, "is_junction", None)
        if callable(is_junction) and is_junction():
            return True
        try:
            st = os.lstat(path)
            attrs = getattr(st, "st_file_attributes", 0)
            return bool(attrs & getattr(stat, "FILE_ATTRIBUTE_REPARSE_POINT", 0x400))
        except OSError:
            return False
    return False


def _remove_existing(path: Path) -> None:
    if _is_reparse_or_link(path):
        if os.name == "nt" and not path.is_symlink():
            path.rmdir()
        else:
            path.unlink()
    elif path.is_dir():
        shutil.rmtree(path)
    elif path.exists():
        path.unlink()


def _create_link(link_path: Path, target_path: Path, dry_run: bool) -> None:
    print(f"[link]  {link_path} -> {target_path}")
    if dry_run:
        return
    if os.name == "nt":
        proc = subprocess.run(
            ["cmd", "/c", "mklink", "/J", str(link_path), str(target_path)],
            capture_output=True,
            text=True,
            check=False,
        )
        if proc.returncode != 0:
            raise RuntimeError(
                f"mklink /J failed ({proc.returncode}): {proc.stderr.strip() or proc.stdout.strip()}"
            )
    else:
        os.symlink(target_path, link_path, target_is_directory=True)


def _git_clone(url: str, dest: Path, branch: str | None, dry_run: bool) -> None:
    cmd = ["git", "clone", "--depth", "1", "--recurse-submodules", "--shallow-submodules"]
    if branch:
        cmd.extend(["--branch", branch])
    cmd.extend([url, str(dest)])
    print(f"[clone] {' '.join(cmd)}")
    if dry_run:
        return
    proc = subprocess.run(cmd, check=False)
    if proc.returncode != 0:
        raise RuntimeError(f"git clone failed ({proc.returncode}) for {url}")


def _verify_dep(dep: VendorDep) -> bool:
    dst = VENDOR_DIR / dep.name
    marker = dst / dep.marker
    return dst.exists() and marker.is_file()


def setup_dependencies(
    siblings_dir: Path,
    mode: str,
    branch: str | None,
    force: bool,
    dry_run: bool,
) -> int:
    if not dry_run:
        VENDOR_DIR.mkdir(parents=True, exist_ok=True)

    for dep in DEPS:
        dst = VENDOR_DIR / dep.name
        sibling = siblings_dir / dep.name
        already_ok = _verify_dep(dep)

        if already_ok and not force:
            kind = "link" if _is_reparse_or_link(dst) else "dir"
            print(f"[ok]    vendor/{dep.name} ({kind}, {dep.marker} present)")
            continue

        if (dst.exists() or _is_reparse_or_link(dst)) and (force or not already_ok):
            print(f"[clean] removing stale {dst}")
            if not dry_run:
                _remove_existing(dst)

        use_sibling = mode == "link" or (mode == "auto" and sibling.is_dir() and (sibling / dep.marker).is_file())
        effective_branch = branch or dep.default_branch
        if use_sibling:
            if not sibling.is_dir():
                print(f"error: sibling checkout not found: {sibling}", file=sys.stderr)
                return 1
            _create_link(dst, sibling.resolve(), dry_run=dry_run)
        elif mode == "clone-siblings":
            if not sibling.exists():
                _git_clone(dep.url, sibling, branch=effective_branch, dry_run=dry_run)
            _create_link(dst, sibling.resolve(), dry_run=dry_run)
        else:
            _git_clone(dep.url, dst, branch=effective_branch, dry_run=dry_run)

    if not dry_run:
        missing = [dep.name for dep in DEPS if not _verify_dep(dep)]
        if missing:
            print(f"error: vendor setup incomplete, missing markers for: {', '.join(missing)}", file=sys.stderr)
            return 1
    return 0


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Link sibling vendor checkouts or clone upstream dependencies into vendor/."
    )
    parser.add_argument(
        "--siblings-dir",
        default=str(ROOT.parent),
        help=f"Directory holding sibling checkouts (default: {ROOT.parent})",
    )
    parser.add_argument(
        "--mode",
        choices=("auto", "link", "clone", "clone-siblings"),
        default="auto",
        help="auto: link sibling if present else clone into vendor/; link: require siblings; "
        "clone: clone into vendor/; clone-siblings: clone into siblings-dir then link",
    )
    parser.add_argument("--branch", default=None, help="Optional branch/tag to clone")
    parser.add_argument("--force", action="store_true", help="Replace existing vendor entries")
    parser.add_argument("--check", action="store_true", help="Verify vendor dependencies without modifying disk")
    parser.add_argument("--dry-run", action="store_true", help="Print actions without modifying disk")
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    if args.check:
        failed = False
        for dep in DEPS:
            ok = _verify_dep(dep)
            status = "ok" if ok else "MISSING"
            print(f"[{status}] vendor/{dep.name} ({dep.marker})")
            if not ok:
                failed = True
        return 1 if failed else 0

    try:
        return setup_dependencies(
            siblings_dir=Path(args.siblings_dir),
            mode=args.mode,
            branch=args.branch,
            force=args.force,
            dry_run=args.dry_run,
        )
    except (OSError, RuntimeError) as exc:
        print(f"error: {exc}", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
