# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Lemon4ksan

"""Generate Windows desktop icon (`app/kometa_tv.ico`) and manifest (`app/kometa_tv.manifest`).

Rasterizes `app/kometa_tv.svg` directly via `resvg_py` (or `resvg` CLI / `cairosvg`) when
available, and falls back to an exact stdlib-only analytical SDF/polygon renderer for
Concept 1C (`Heavy Monolith K`) with pure Python PNG/ICO/DIB encoders.
"""

from __future__ import annotations

import argparse
import binascii
import io
import math
import shutil
import struct
import subprocess
import tempfile
import xml.etree.ElementTree as ET
import zlib
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
ICO_SIZES = (16, 24, 32, 48, 256)

# Concept 1C: Heavy Monolith K geometry in 64x64 viewBox space.
_UPPER_SLASH_POLY = ((40.0, 10.0), (54.0, 10.0), (34.0, 30.0), (25.0, 30.0), (25.0, 25.0))
_LOWER_LEG_POLY = ((25.0, 35.0), (37.0, 35.0), (54.0, 54.0), (40.0, 54.0))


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


def _poly_edge(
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


def _sdf_convex_poly(px: float, py: float, pts: tuple[tuple[float, float], ...]) -> float:
    n = len(pts)
    ax, ay = pts[0]
    bx, by = pts[1]
    cx, cy = pts[-1]
    cross = (bx - ax) * (ay - cy) - (by - ay) * (ax - cx)
    sign = -1.0 if cross < 0.0 else 1.0
    min_d = float("inf")
    min_o = float("inf")
    for i in range(n):
        p0x, p0y = pts[i]
        p1x, p1y = pts[(i + 1) % n]
        d2, o = _poly_edge(px, py, p0x, p0y, p1x, p1y, sign)
        min_d = min(min_d, d2)
        min_o = min(min_o, o)
    mag = math.sqrt(min_d)
    return -mag if min_o > 0.0 else mag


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
    """Evaluate one subpixel sample in the 64x64 Concept 1C Heavy Monolith K motif."""
    d_tile = _sdf_round_box(px, py, 32.0, 32.0, 28.0, 28.0, 4.0)
    if d_tile > 1.75:
        return 0.0, 0.0, 0.0, 0.0

    # Fill: #08080A (8, 8, 10)
    pr, pg, pb, ca = 0.0, 0.0, 0.0, 0.0
    tile_a = _clamp(0.5 - d_tile, 0.0, 1.0)
    if tile_a > 0.0:
        pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 8.0 / 255.0, 8.0 / 255.0, 10.0 / 255.0, tile_a)

    # Stroke: 2px #282832 (40, 40, 50) centered on rect edge
    stroke_a = _clamp(0.5 - (abs(d_tile) - 1.0), 0.0, 1.0)
    if stroke_a > 0.0:
        pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 40.0 / 255.0, 40.0 / 255.0, 50.0 / 255.0, stroke_a)

    # Extra-heavy stencil pillar: rect(10, 10, 11, 44) #F4F4F6 (244, 244, 246)
    d_pillar = _sdf_round_box(px, py, 15.5, 32.0, 5.5, 22.0, 0.0)
    pillar_a = _clamp(0.5 - d_pillar, 0.0, 1.0)
    if pillar_a > 0.0:
        pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 244.0 / 255.0, 244.0 / 255.0, 246.0 / 255.0, pillar_a)

    # Acid Volt upper slash: polygon(40,10 54,10 34,30 25,30 25,25) #D4FF00 (212, 255, 0)
    d_slash = _sdf_convex_poly(px, py, _UPPER_SLASH_POLY)
    slash_a = _clamp(0.5 - d_slash, 0.0, 1.0)
    if slash_a > 0.0:
        pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 212.0 / 255.0, 1.0, 0.0, slash_a)

    # Ivory lower leg: polygon(25,35 37,35 54,54 40,54) #F4F4F6 (244, 244, 246)
    d_leg = _sdf_convex_poly(px, py, _LOWER_LEG_POLY)
    leg_a = _clamp(0.5 - d_leg, 0.0, 1.0)
    if leg_a > 0.0:
        pr, pg, pb, ca = _over_pm(pr, pg, pb, ca, 244.0 / 255.0, 244.0 / 255.0, 246.0 / 255.0, leg_a)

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


def _paeth(a: int, b: int, c: int) -> int:
    p = a + b - c
    pa = abs(p - a)
    pb = abs(p - b)
    pc = abs(p - c)
    if pa <= pb and pa <= pc:
        return a
    if pb <= pc:
        return b
    return c


def _decode_png_rgba(png_bytes: bytes, expected_size: int) -> bytes:
    """Decode an 8-bit RGBA PNG into raw RGBA8 bytes (uses Pillow if present, else stdlib zlib)."""
    try:
        from PIL import Image  # type: ignore[import-not-found]

        with Image.open(io.BytesIO(png_bytes)) as img:
            rgba_img = img.convert("RGBA")
            if rgba_img.size != (expected_size, expected_size):
                raise ValueError(f"Expected {expected_size}x{expected_size}, got {rgba_img.size}")
            return rgba_img.tobytes()
    except ImportError:
        pass

    if png_bytes[:8] != b"\x89PNG\r\n\x1a\n":
        raise ValueError("Invalid PNG signature")
    pos = 8
    w = h = 0
    bit_depth = color_type = 0
    idat_parts: list[bytes] = []
    while pos + 8 <= len(png_bytes):
        length = struct.unpack(">I", png_bytes[pos : pos + 4])[0]
        tag = png_bytes[pos + 4 : pos + 8]
        payload = png_bytes[pos + 8 : pos + 8 + length]
        pos += 12 + length
        if tag == b"IHDR":
            w, h, bit_depth, color_type, comp, flt, interlace = struct.unpack(">IIBBBBB", payload)
            if (w, h) != (expected_size, expected_size) or bit_depth != 8 or color_type != 6:
                raise ValueError(f"Unsupported PNG IHDR: {(w, h, bit_depth, color_type)}")
            if comp != 0 or flt != 0 or interlace != 0:
                raise ValueError("Unsupported interlaced/compressed PNG")
        elif tag == b"IDAT":
            idat_parts.append(payload)
        elif tag == b"IEND":
            break

    raw = zlib.decompress(b"".join(idat_parts))
    stride = w * 4
    out = bytearray(stride * h)
    prev = bytearray(stride)
    for y in range(h):
        row_off = y * (stride + 1)
        ftype = raw[row_off]
        src = raw[row_off + 1 : row_off + 1 + stride]
        cur = bytearray(stride)
        if ftype == 0:
            cur[:] = src
        elif ftype == 1:
            for i in range(stride):
                left = cur[i - 4] if i >= 4 else 0
                cur[i] = (src[i] + left) & 0xFF
        elif ftype == 2:
            for i in range(stride):
                cur[i] = (src[i] + prev[i]) & 0xFF
        elif ftype == 3:
            for i in range(stride):
                left = cur[i - 4] if i >= 4 else 0
                cur[i] = (src[i] + ((left + prev[i]) >> 1)) & 0xFF
        elif ftype == 4:
            for i in range(stride):
                left = cur[i - 4] if i >= 4 else 0
                up = prev[i]
                ul = prev[i - 4] if i >= 4 else 0
                cur[i] = (src[i] + _paeth(left, up, ul)) & 0xFF
        else:
            raise ValueError(f"Unsupported PNG filter {ftype}")
        out[y * stride : (y + 1) * stride] = cur
        prev = cur
    return bytes(out)


def render_svg_rgba(svg_text: str, size: int) -> tuple[bytes, str] | None:
    """Rasterize `svg_text` to `(rgba8_bytes, backend)` if an SVG rasterizer is installed."""
    try:
        import resvg_py  # type: ignore[import-not-found]

        png_bytes = resvg_py.svg_to_bytes(
            svg_string=svg_text,
            width=size,
            height=size,
            shape_rendering="geometric_precision",
        )
        return _decode_png_rgba(png_bytes, size), "resvg_py"
    except ImportError:
        pass

    resvg_bin = shutil.which("resvg")
    if resvg_bin:
        with tempfile.TemporaryDirectory() as tmpdir:
            svg_file = Path(tmpdir) / "icon.svg"
            png_file = Path(tmpdir) / "icon.png"
            svg_file.write_text(svg_text, encoding="utf-8")
            subprocess.run(
                [resvg_bin, "-w", str(size), "-h", str(size), str(svg_file), str(png_file)],
                check=True,
                capture_output=True,
            )
            return _decode_png_rgba(png_file.read_bytes(), size), "resvg-cli"

    try:
        import cairosvg  # type: ignore[import-not-found]

        png_bytes = cairosvg.svg2png(bytestring=svg_text.encode("utf-8"), output_width=size, output_height=size)
        return _decode_png_rgba(png_bytes, size), "cairosvg"
    except ImportError:
        pass

    return None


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
    """Encode a 32-bit BGRA DIB + 1bpp AND mask suitable for ICO entries < 256px."""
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


def build_ico(sizes: tuple[int, ...] = ICO_SIZES, svg_text: str | None = None) -> tuple[bytes, str]:
    """Build a multi-resolution Windows `.ico` file containing DIB (<256) and PNG (256) frames."""
    frames: list[tuple[int, bytes]] = []
    backend = "sdf-fallback"
    for sz in sizes:
        svg_res = render_svg_rgba(svg_text, sz) if svg_text is not None else None
        if svg_res is not None:
            rgba, backend = svg_res
        else:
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

    return header + bytes(entries) + bytes(blobs), backend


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
        "--svg",
        default=str(ROOT / "app" / "kometa_tv.svg"),
        help="Canonical source SVG icon path (default: app/kometa_tv.svg)",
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

    svg_path = Path(args.svg)
    svg_text = svg_path.read_text(encoding="utf-8") if svg_path.exists() else None

    ico_path = out_dir / "kometa_tv.ico"
    manifest_path = out_dir / "kometa_tv.manifest"

    ico_bytes, backend = build_ico(ICO_SIZES, svg_text=svg_text)
    manifest_text = build_manifest(args.version)

    ico_path.write_bytes(ico_bytes)
    manifest_path.write_bytes(manifest_text.encode("utf-8"))

    print(f"Generated {ico_path} ({len(ico_bytes)} bytes, sizes={list(ICO_SIZES)}, backend={backend})")
    print(f"Generated {manifest_path} ({len(manifest_text.encode('utf-8'))} bytes)")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
