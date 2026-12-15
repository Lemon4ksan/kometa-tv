# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Lemon4ksan

"""Generate Windows desktop icon (`app/kometa_tv.ico`) and manifest (`app/kometa_tv.manifest`).

Uses only the Python standard library (pure PNG + ICO/DIB encoders, no Pillow).
"""

from __future__ import annotations

import argparse
import binascii
import math
import struct
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ICO_SIZES = (16, 32, 48, 256)


def _clamp(val: float, lo: float, hi: float) -> float:
    if val < lo:
        return lo
    if val > hi:
        return hi
    return val


def _sdf_round_box(px: float, py: float, cx: float, cy: float, hx: float, hy: float, r: float) -> float:
    qx = abs(px - cx) - (hx - r)
    qy = abs(py - cy) - (hy - r)
    ox = max(0.0, qx)
    oy = max(0.0, qy)
    inside = min(max(qx, qy), 0.0)
    return math.hypot(ox, oy) + inside - r


def _tri_edge(
    px: float,
    py: float,
    ax: float,
    ay: float,
    bx: float,
    by: float,
    sign: float,
) -> tuple[float, float]:
    ex = bx - ax
    ey = by - ay
    vx = px - ax
    vy = py - ay
    ee = ex * ex + ey * ey
    t = _clamp((vx * ex + vy * ey) / ee, 0.0, 1.0) if ee > 1e-6 else 0.0
    pqx = vx - ex * t
    pqy = vy - ey * t
    return pqx * pqx + pqy * pqy, sign * (vx * ey - vy * ex)


def _sdf_triangle(
    px: float,
    py: float,
    ax: float,
    ay: float,
    bx: float,
    by: float,
    cx: float,
    cy: float,
) -> float:
    cross = (bx - ax) * (ay - cy) - (by - ay) * (ax - cx)
    sign = -1.0 if cross < 0.0 else 1.0
    d0, o0 = _tri_edge(px, py, ax, ay, bx, by, sign)
    d1, o1 = _tri_edge(px, py, bx, by, cx, cy, sign)
    d2, o2 = _tri_edge(px, py, cx, cy, ax, ay, sign)
    md = min(d0, d1, d2)
    mo = min(o0, o1, o2)
    mag = math.sqrt(md)
    return -mag if mo > 0.0 else mag


def _over_pm(
    pr: float,
    pg: float,
    pb: float,
    ca: float,
    sr: float,
    sg: float,
    sb: float,
    sa: float,
) -> tuple[float, float, float, float]:
    inv = 1.0 - sa
    return (
        sr * sa + pr * inv,
        sg * sa + pg * inv,
        sb * sa + pb * inv,
        sa + ca * inv,
    )


def _eval_icon_sample(px: float, py: float) -> tuple[float, float, float, float]:
    """Evaluate one subpixel sample in the 64x64 Kometa TV dark+blue comet motif."""
    d_tile = _sdf_round_box(px, py, 32.0, 32.0, 29.0, 29.0, 13.0)
    tile_a = _clamp(0.75 - d_tile, 0.0, 1.0)
    if tile_a <= 0.0:
        return 0.0, 0.0, 0.0, 0.0

    # Deep Studio D65 dark backdrop with subtle midnight-blue radial glow toward the comet.
    gx = (px - 39.0) / 36.0
    gy = (py - 24.0) / 36.0
    glow = math.exp(-(gx * gx + gy * gy) * 2.2)
    br = 0.043 + 0.042 * glow
    bg = 0.047 + 0.098 * glow
    bb = 0.062 + 0.215 * glow
    pr, pg, pb, ca = br * tile_a, bg * tile_a, bb * tile_a, tile_a

    # Subtle slate-blue inner rim inside the rounded tile.
    d_rim = abs(d_tile + 1.0) - 0.65
    rim_a = _clamp(0.65 - d_rim, 0.0, 1.0) * tile_a * 0.68
    if rim_a > 0.0:
        pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 0.22, 0.34, 0.56, rim_a)

    # Comet-Play Aperture SDF matching ui/icons.goose & app/win32_shell.c geometry.
    d_play = _sdf_triangle(px, py, 45.5, 32.5, 24.0, 19.5, 24.0, 45.5) - 1.8
    gap_mask = _clamp((d_play - 0.6) * 0.8, 0.0, 1.0)

    dx = px - 31.0
    dy = py - 32.5
    r_len = math.hypot(dx, dy)

    # Upper orbital comet tail sweeping toward nucleus at (47.5, 16.0).
    d_ring = abs(r_len - 22.8) - 2.0
    ring_cov = _clamp(0.75 - d_ring, 0.0, 1.0)
    if ring_cov > 0.0 and gap_mask > 0.0:
        half_plane = -(dx + dy) * 0.7071
        sector_cov = _clamp((half_plane + 4.0) * 0.25, 0.0, 1.0)
        t = _clamp(((dx - dy) * 0.7071 + 22.8) / 45.6, 0.0, 1.0)
        arc_a = ring_cov * sector_cov * (0.22 + 0.78 * t * t) * gap_mask
        if arc_a > 0.0:
            pr, pg, pb, ca = _over_pm(
                pr,
                pg,
                pb,
                ca,
                0.15 + 0.28 * t,
                0.48 + 0.36 * t,
                0.92 + 0.08 * t,
                arc_a,
            )

    # Secondary lower orbital arc.
    d_low = abs(r_len - 17.8) - 1.2
    low_cov = _clamp(0.75 - d_low, 0.0, 1.0)
    if low_cov > 0.0 and gap_mask > 0.0:
        bot_cov = _clamp((dy - dx * 0.25 - 5.5) * 0.25, 0.0, 1.0)
        r_clip = _clamp((14.0 - dx) * 0.35, 0.0, 1.0)
        low_a = low_cov * bot_cov * r_clip * 0.62 * gap_mask
        if low_a > 0.0:
            pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 0.20, 0.56, 0.96, low_a)

    # Play aperture triangle in D65 ivory with cool cyan-tinted tip.
    play_a = _clamp(0.65 - d_play, 0.0, 1.0)
    if play_a > 0.0:
        tip_t = _clamp((px - 24.0) / 21.5, 0.0, 1.0)
        pr, pg, pb, ca = _over_pm(
            pr,
            pg,
            pb,
            ca,
            0.94 - 0.08 * tip_t,
            0.96 - 0.02 * tip_t,
            0.98,
            play_a,
        )

    # Luminous blue-white comet nucleus at (47.0, 16.5).
    nr = math.hypot(px - 47.0, py - 16.5)
    halo_a = _clamp(5.2 - nr, 0.0, 1.0) * 0.35 * tile_a
    if halo_a > 0.0:
        pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 0.28, 0.72, 1.0, halo_a)
    nuc_a = _clamp(3.7 - nr, 0.0, 1.0)
    if nuc_a > 0.0:
        pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 0.36, 0.78, 1.0, nuc_a)
    core_a = _clamp(1.8 - nr, 0.0, 1.0)
    if core_a > 0.0:
        pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 0.94, 0.98, 1.0, core_a)

    if ca <= 0.001:
        return 0.0, 0.0, 0.0, 0.0
    return pr / ca, pg / ca, pb / ca, ca


def render_icon_rgba(size: int) -> bytes:
    """Render an RGBA8 buffer of dimension `size x size` using 4x4 supersampling."""
    out = bytearray(size * size * 4)
    scale = 64.0 / float(size)
    samples = 4
    inv_samples = 1.0 / float(samples * samples)
    for iy in range(size):
        for ix in range(size):
            rr = gg = bb = aa = 0.0
            for sy in range(samples):
                py = (iy + (sy + 0.5) * 0.25) * scale
                for sx in range(samples):
                    px = (ix + (sx + 0.5) * 0.25) * scale
                    sr, sg, sb, sa = _eval_icon_sample(px, py)
                    rr += sr * sa
                    gg += sg * sa
                    bb += sb * sa
                    aa += sa
            off = (iy * size + ix) * 4
            if aa > 0.001:
                inv = 255.0 / aa
                out[off + 0] = int(_clamp(rr * inv + 0.5, 0.0, 255.0))
                out[off + 1] = int(_clamp(gg * inv + 0.5, 0.0, 255.0))
                out[off + 2] = int(_clamp(bb * inv + 0.5, 0.0, 255.0))
                out[off + 3] = int(_clamp(aa * (255.0 * inv_samples) + 0.5, 0.0, 255.0))
    return bytes(out)


def encode_png_rgba(width: int, height: int, rgba: bytes) -> bytes:
    """Encode raw top-down RGBA8 bytes as a valid RGBA PNG using zlib."""
    if len(rgba) != width * height * 4:
        raise ValueError("RGBA buffer length mismatch")

    def chunk(tag: bytes, payload: bytes) -> bytes:
        crc = binascii.crc32(tag + payload) & 0xFFFFFFFF
        return struct.pack(">I", len(payload)) + tag + payload + struct.pack(">I", crc)

    row_bytes = width * 4
    raw = bytearray((row_bytes + 1) * height)
    for y in range(height):
        dst_off = y * (row_bytes + 1)
        raw[dst_off] = 0  # Filter type 0 (None)
        src_off = y * row_bytes
        raw[dst_off + 1 : dst_off + 1 + row_bytes] = rgba[src_off : src_off + row_bytes]

    ihdr = struct.pack(">IIBBBBB", width, height, 8, 6, 0, 0, 0)
    idat = zlib.compress(bytes(raw), level=9)
    return b"\x89PNG\r\n\x1a\n" + chunk(b"IHDR", ihdr) + chunk(b"IDAT", idat) + chunk(b"IEND", b"")


def encode_dib_rgba(size: int, rgba: bytes) -> bytes:
    """Encode a 32-bit BGRA DIB + 1bpp AND mask suitable for ICO entries <= 48px."""
    if len(rgba) != size * size * 4:
        raise ValueError("RGBA buffer length mismatch")

    img_bytes = size * size * 4
    bih = struct.pack(
        "<IiiHHIIiiII",
        40,  # biSize
        size,  # biWidth
        size * 2,  # biHeight (XOR + AND)
        1,  # biPlanes
        32,  # biBitCount
        0,  # biCompression (BI_RGB)
        img_bytes,  # biSizeImage
        0,
        0,
        0,
        0,
    )
    xor_buf = bytearray(img_bytes)
    and_stride = ((size + 31) // 32) * 4
    and_buf = bytearray(and_stride * size)

    # Bottom-up BGRA scanlines + 1bpp AND mask (1 = fully transparent).
    for y in range(size):
        src_row = (size - 1 - y) * size * 4
        dst_row = y * size * 4
        and_row = y * and_stride
        for x in range(size):
            so = src_row + x * 4
            do = dst_row + x * 4
            r, g, b, a = rgba[so], rgba[so + 1], rgba[so + 2], rgba[so + 3]
            xor_buf[do + 0] = b
            xor_buf[do + 1] = g
            xor_buf[do + 2] = r
            xor_buf[do + 3] = a
            if a == 0:
                and_buf[and_row + (x >> 3)] |= 0x80 >> (x & 7)

    return bih + bytes(xor_buf) + bytes(and_buf)


def build_ico(sizes: tuple[int, ...] = ICO_SIZES) -> bytes:
    """Build a multi-resolution Windows `.ico` file containing DIB (<=48) and PNG (256) frames."""
    frames: list[tuple[int, bytes]] = []
    for sz in sizes:
        rgba = render_icon_rgba(sz)
        payload = encode_png_rgba(sz, sz, rgba) if sz >= 256 else encode_dib_rgba(sz, rgba)
        frames.append((sz, payload))

    header = struct.pack("<HHH", 0, 1, len(frames))
    dir_size = 6 + 16 * len(frames)
    offset = dir_size
    entries = bytearray()
    blobs = bytearray()

    for sz, payload in frames:
        dim = 0 if sz >= 256 else sz
        entries.extend(
            struct.pack(
                "<BBBBHHII",
                dim,
                dim,
                0,
                0,
                1,
                32,
                len(payload),
                offset,
            )
        )
        blobs.extend(payload)
        offset += len(payload)

    return header + bytes(entries) + bytes(blobs)


def build_manifest(version: str = "0.1.0") -> str:
    """Return a UTF-8 Win32 application manifest for Kometa TV."""
    parts = [p for p in version.lstrip("v").split("-")[0].split(".") if p.isdigit()]
    nums = [int(p) for p in parts[:4]]
    while len(nums) < 4:
        nums.append(0)
    win_ver = ".".join(str(n) for n in nums)

    manifest = f"""<?xml version="1.0" encoding="UTF-8" standalone="yes"?>
<assembly xmlns="urn:schemas-microsoft-com:asm.v1" manifestVersion="1.0">
  <assemblyIdentity
    version="{win_ver}"
    processorArchitecture="amd64"
    name="Lemon4ksan.KometaTV"
    type="win32"
  />
  <description>Kometa TV Media Player and Signal Analyzer</description>
  <dependency>
    <dependentAssembly>
      <assemblyIdentity
        type="win32"
        name="Microsoft.Windows.Common-Controls"
        version="6.0.0.0"
        processorArchitecture="*"
        publicKeyToken="6595b64144ccf1df"
        language="*"
      />
    </dependentAssembly>
  </dependency>
  <compatibility xmlns="urn:schemas-microsoft-com:compatibility.v1">
    <application>
      <!-- Windows 10 and Windows 11 -->
      <supportedOS Id="{{8e0f7a12-bfb3-4fe8-b9a5-48fd50a15a9a}}"/>
      <!-- Windows 8.1 -->
      <supportedOS Id="{{1f676c76-80e1-4239-95bb-83d0f6d0da78}}"/>
    </application>
  </compatibility>
  <trustInfo xmlns="urn:schemas-microsoft-com:asm.v3">
    <security>
      <requestedPrivileges>
        <requestedExecutionLevel level="asInvoker" uiAccess="false"/>
      </requestedPrivileges>
    </security>
  </trustInfo>
  <application xmlns="urn:schemas-microsoft-com:asm.v3">
    <windowsSettings>
      <dpiAware xmlns="http://schemas.microsoft.com/SMI/2005/WindowsSettings">true/pm</dpiAware>
      <dpiAwareness xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">PerMonitorV2</dpiAwareness>
      <longPathAware xmlns="http://schemas.microsoft.com/SMI/2016/WindowsSettings">true</longPathAware>
    </windowsSettings>
  </application>
</assembly>
"""
    ET.fromstring(manifest.encode("utf-8"))
    return manifest


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(description="Generate Win32 ICO and application manifest assets.")
    parser.add_argument(
        "--out-dir",
        default=str(ROOT / "app"),
        help="Destination directory for kometa_tv.ico and kometa_tv.manifest (default: app/)",
    )
    parser.add_argument(
        "--version",
        default="0.1.0",
        help="Assembly version embedded in kometa_tv.manifest (default: 0.1.0)",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    out_dir = Path(args.out_dir)
    out_dir.mkdir(parents=True, exist_ok=True)

    ico_path = out_dir / "kometa_tv.ico"
    manifest_path = out_dir / "kometa_tv.manifest"

    ico_bytes = build_ico()
    manifest_text = build_manifest(args.version)

    ico_path.write_bytes(ico_bytes)
    manifest_path.write_bytes(manifest_text.encode("utf-8"))

    print(f"Generated {ico_path} ({len(ico_bytes)} bytes, sizes={list(ICO_SIZES)})")
    print(f"Generated {manifest_path} ({len(manifest_text.encode('utf-8'))} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
