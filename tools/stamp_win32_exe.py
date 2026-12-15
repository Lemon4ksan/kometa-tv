# SPDX-License-Identifier: Apache-2.0
# Copyright (c) 2026 Lemon4ksan

"""Stamp Win32 PE resources (icon, manifest, version) and GUI subsystem, and verify PE headers."""

from __future__ import annotations

import argparse
import ctypes
import re
import struct
import sys
from dataclasses import dataclass
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent

RT_ICON = 3
RT_GROUP_ICON = 14
RT_VERSION = 16
RT_MANIFEST = 24
LANG_EN_US = 0x0409

IMAGE_SUBSYSTEM_WINDOWS_GUI = 2
IMAGE_SUBSYSTEM_WINDOWS_CUI = 3
PE32_MAGIC = 0x10B
PE32PLUS_MAGIC = 0x20B

RESOURCE_TYPE_NAMES = {
    1: "RT_CURSOR",
    2: "RT_BITMAP",
    3: "RT_ICON",
    4: "RT_MENU",
    5: "RT_DIALOG",
    6: "RT_STRING",
    9: "RT_ACCELERATOR",
    10: "RT_RCDATA",
    12: "RT_GROUP_CURSOR",
    14: "RT_GROUP_ICON",
    16: "RT_VERSION",
    24: "RT_MANIFEST",
}


@dataclass(frozen=True)
class PeSection:
    name: str
    virtual_size: int
    virtual_address: int
    raw_size: int
    raw_offset: int


@dataclass(frozen=True)
class PeInfo:
    machine: int
    magic: int
    subsystem: int
    checksum: int
    rsrc_va: int
    rsrc_size: int
    opt_header_offset: int
    checksum_offset: int
    subsystem_offset: int
    sections: tuple[PeSection, ...]
    resource_types: tuple[int, ...]


def _rva_to_offset(sections: tuple[PeSection, ...], rva: int) -> int | None:
    for sec in sections:
        span = max(sec.virtual_size, sec.raw_size)
        if sec.virtual_address <= rva < sec.virtual_address + span:
            rel = rva - sec.virtual_address
            if rel < sec.raw_size:
                return sec.raw_offset + rel
    return None


def _parse_rsrc_types(data: bytes, sections: tuple[PeSection, ...], rsrc_va: int, rsrc_size: int) -> tuple[int, ...]:
    if rsrc_va == 0 or rsrc_size == 0:
        return ()
    base_off = _rva_to_offset(sections, rsrc_va)
    if base_off is None or base_off + 16 > len(data):
        return ()
    num_named, num_id = struct.unpack_from("<HH", data, base_off + 12)
    total = num_named + num_id
    types: list[int] = []
    pos = base_off + 16
    for idx in range(total):
        if pos + 8 > len(data):
            break
        name_or_id, _ = struct.unpack_from("<II", data, pos)
        if idx >= num_named:
            types.append(name_or_id & 0xFFFF)
        pos += 8
    return tuple(types)


def parse_pe_info(exe_path: Path) -> PeInfo:
    """Parse PE32/PE32+ headers, Subsystem, DataDirectory[2] (.rsrc), and top-level resource types."""
    data = exe_path.read_bytes()
    if len(data) < 0x40 or data[:2] != b"MZ":
        raise ValueError(f"Not a valid MZ/PE executable: {exe_path}")

    pe_off = struct.unpack_from("<I", data, 0x3C)[0]
    if pe_off + 24 > len(data) or data[pe_off : pe_off + 4] != b"PE\x00\x00":
        raise ValueError(f"Missing PE signature at 0x{pe_off:x}: {exe_path}")

    machine, num_sections, _, _, _, opt_size, _ = struct.unpack_from("<HHIIIHH", data, pe_off + 4)
    opt_off = pe_off + 24
    if opt_off + opt_size > len(data) or opt_size < 96:
        raise ValueError(f"Truncated PE Optional Header in {exe_path}")

    magic = struct.unpack_from("<H", data, opt_off)[0]
    if magic == PE32PLUS_MAGIC:
        num_rva_off = opt_off + 108
        data_dir_off = opt_off + 112
    elif magic == PE32_MAGIC:
        num_rva_off = opt_off + 92
        data_dir_off = opt_off + 96
    else:
        raise ValueError(f"Unsupported PE Optional Header magic 0x{magic:04x} in {exe_path}")

    checksum_offset = opt_off + 64
    subsystem_offset = opt_off + 68
    checksum = struct.unpack_from("<I", data, checksum_offset)[0]
    subsystem = struct.unpack_from("<H", data, subsystem_offset)[0]
    num_rva = struct.unpack_from("<I", data, num_rva_off)[0]

    if num_rva > 2 and data_dir_off + 24 <= opt_off + opt_size:
        rsrc_va, rsrc_size = struct.unpack_from("<II", data, data_dir_off + 2 * 8)
    else:
        rsrc_va, rsrc_size = 0, 0

    sec_off = opt_off + opt_size
    sections: list[PeSection] = []
    for i in range(num_sections):
        entry_off = sec_off + i * 40
        if entry_off + 40 > len(data):
            break
        raw_name = data[entry_off : entry_off + 8].split(b"\x00", 1)[0].decode("ascii", errors="replace")
        vsize, va, rsize, roff = struct.unpack_from("<IIII", data, entry_off + 8)
        sections.append(PeSection(raw_name, vsize, va, rsize, roff))

    sec_tuple = tuple(sections)
    rsrc_types = _parse_rsrc_types(data, sec_tuple, rsrc_va, rsrc_size)

    return PeInfo(
        machine=machine,
        magic=magic,
        subsystem=subsystem,
        checksum=checksum,
        rsrc_va=rsrc_va,
        rsrc_size=rsrc_size,
        opt_header_offset=opt_off,
        checksum_offset=checksum_offset,
        subsystem_offset=subsystem_offset,
        sections=sec_tuple,
        resource_types=rsrc_types,
    )


def compute_pe_checksum(data: bytes, checksum_offset: int) -> int:
    """Compute standard PE/COFF CheckSum (16-bit add-with-carry + file length)."""
    acc = 0
    length = len(data)
    limit = length & ~1
    for i in range(0, limit, 2):
        if i == checksum_offset or i == checksum_offset + 2:
            continue
        word = data[i] | (data[i + 1] << 8)
        acc += word
        acc = (acc & 0xFFFF) + (acc >> 16)
    if length & 1:
        acc += data[length - 1]
        acc = (acc & 0xFFFF) + (acc >> 16)
    acc = (acc & 0xFFFF) + (acc >> 16)
    return (acc + length) & 0xFFFFFFFF


def set_pe_subsystem(exe_path: Path, subsystem: int) -> None:
    """Patch PE Optional Header Subsystem and update PE CheckSum."""
    info = parse_pe_info(exe_path)
    buf = bytearray(exe_path.read_bytes())
    struct.pack_into("<H", buf, info.subsystem_offset, subsystem)
    new_sum = compute_pe_checksum(bytes(buf), info.checksum_offset)
    struct.pack_into("<I", buf, info.checksum_offset, new_sum)
    exe_path.write_bytes(bytes(buf))


def parse_ico_images(ico_bytes: bytes) -> tuple[bytes, list[bytes]]:
    """Parse an `.ico` payload into `(GRPICONDIR_bytes, [RT_ICON_bytes, ...])`."""
    if len(ico_bytes) < 6:
        raise ValueError("ICO file too small")
    reserved, img_type, count = struct.unpack_from("<HHH", ico_bytes, 0)
    if reserved != 0 or img_type != 1 or count == 0:
        raise ValueError(f"Invalid ICO header (reserved={reserved}, type={img_type}, count={count})")
    if len(ico_bytes) < 6 + count * 16:
        raise ValueError("Truncated ICO directory")

    grp = bytearray(struct.pack("<HHH", 0, 1, count))
    icons: list[bytes] = []
    for idx in range(count):
        width, height, color_count, res, planes, bpp, size, offset = struct.unpack_from(
            "<BBBBHHII", ico_bytes, 6 + idx * 16
        )
        if offset + size > len(ico_bytes):
            raise ValueError(f"ICO frame {idx} out of bounds")
        icons.append(ico_bytes[offset : offset + size])
        grp.extend(
            struct.pack(
                "<BBBBHHIH",
                width,
                height,
                color_count,
                res,
                planes or 1,
                bpp or 32,
                size,
                idx + 1,
            )
        )
    return bytes(grp), icons


def parse_version_quad(version: str) -> tuple[int, int, int, int]:
    """Extract numeric 4-part version tuple `(major, minor, patch, build)` from a version string."""
    match = re.match(r"^[vV]?(\d+)(?:\.(\d+))?(?:\.(\d+))?(?:\.(\d+))?", version.strip())
    if not match:
        return (0, 1, 0, 0)
    parts = [int(g) if g is not None else 0 for g in match.groups()]
    return (
        parts[0] & 0xFFFF,
        parts[1] & 0xFFFF,
        parts[2] & 0xFFFF,
        parts[3] & 0xFFFF,
    )


def _pad4(buf: bytearray) -> None:
    rem = len(buf) & 3
    if rem:
        buf.extend(b"\x00" * (4 - rem))


def _pack_version_block(
    key: str,
    w_type: int,
    value: bytes,
    value_len_field: int,
    children: list[bytes],
) -> bytes:
    buf = bytearray(6)  # wLength, wValueLength, wType patched at end
    buf.extend((key + "\x00").encode("utf-16-le"))
    _pad4(buf)
    if value:
        buf.extend(value)
        _pad4(buf)
    for child in children:
        _pad4(buf)
        buf.extend(child)
    struct.pack_into("<HHH", buf, 0, len(buf), value_len_field, w_type)
    return bytes(buf)


def build_vs_version_info(version: str) -> bytes:
    """Build a binary `VS_VERSION_INFO` (`RT_VERSION`) resource block."""
    major, minor, patch, build = parse_version_quad(version)
    ver_str = version.strip() or "0.1.0"

    fixed_info = struct.pack(
        "<13I",
        0xFEEF04BD,  # dwSignature
        0x00010000,  # dwStrucVersion
        (major << 16) | minor,  # dwFileVersionMS
        (patch << 16) | build,  # dwFileVersionLS
        (major << 16) | minor,  # dwProductVersionMS
        (patch << 16) | build,  # dwProductVersionLS
        0x0000003F,  # dwFileFlagsMask
        0x00000000,  # dwFileFlags
        0x00040004,  # dwFileOS (VOS_NT_WINDOWS32)
        0x00000001,  # dwFileType (VFT_APP)
        0x00000000,  # dwFileSubtype
        0x00000000,  # dwFileDateMS
        0x00000000,  # dwFileDateLS
    )

    strings = [
        ("CompanyName", "Lemon4ksan"),
        ("FileDescription", "Kometa TV Media Player & Signal Analyzer"),
        ("FileVersion", ver_str),
        ("InternalName", "kometa-tv"),
        ("LegalCopyright", "Copyright (c) 2026 Lemon4ksan (Apache-2.0)"),
        ("OriginalFilename", "kometa-tv.exe"),
        ("ProductName", "Kometa TV"),
        ("ProductVersion", ver_str),
    ]
    string_children: list[bytes] = []
    for k, v in strings:
        v_utf16 = (v + "\x00").encode("utf-16-le")
        v_chars = len(v) + 1  # String entries report wValueLength in UTF-16 code units.
        string_children.append(_pack_version_block(k, 1, v_utf16, v_chars, []))

    string_table = _pack_version_block("040904b0", 1, b"", 0, string_children)
    string_file_info = _pack_version_block("StringFileInfo", 1, b"", 0, [string_table])

    trans_val = struct.pack("<HH", LANG_EN_US, 0x04B0)
    var_trans = _pack_version_block("Translation", 0, trans_val, len(trans_val), [])
    var_file_info = _pack_version_block("VarFileInfo", 1, b"", 0, [var_trans])

    return _pack_version_block(
        "VS_VERSION_INFO",
        0,
        fixed_info,
        len(fixed_info),
        [string_file_info, var_file_info],
    )


def stamp_win32_resources(
    exe_path: Path,
    ico_path: Path,
    manifest_path: Path,
    version: str,
    subsystem: int | None = IMAGE_SUBSYSTEM_WINDOWS_GUI,
) -> None:
    """Stamp ICO, manifest, and version info via kernel32 BeginUpdateResourceW/UpdateResourceW/EndUpdateResourceW."""
    if sys.platform != "win32":
        raise RuntimeError("Win32 resource stamping requires Windows (kernel32.dll)")

    ico_bytes = ico_path.read_bytes()
    grp_bytes, icon_frames = parse_ico_images(ico_bytes)
    manifest_bytes = manifest_path.read_bytes()
    version_bytes = build_vs_version_info(version)

    kernel32 = ctypes.WinDLL("kernel32", use_last_error=True)

    kernel32.BeginUpdateResourceW.argtypes = [ctypes.c_wchar_p, ctypes.c_int]
    kernel32.BeginUpdateResourceW.restype = ctypes.c_void_p

    kernel32.UpdateResourceW.argtypes = [
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_void_p,
        ctypes.c_uint16,
        ctypes.c_void_p,
        ctypes.c_uint32,
    ]
    kernel32.UpdateResourceW.restype = ctypes.c_int

    kernel32.EndUpdateResourceW.argtypes = [ctypes.c_void_p, ctypes.c_int]
    kernel32.EndUpdateResourceW.restype = ctypes.c_int

    h_update = kernel32.BeginUpdateResourceW(str(exe_path), 0)
    if not h_update:
        err = ctypes.get_last_error()
        raise ctypes.WinError(err, f"BeginUpdateResourceW failed for {exe_path}")

    def _update_int_res(res_type: int, res_id: int, payload: bytes) -> None:
        buf = ctypes.create_string_buffer(payload, len(payload))
        ok = kernel32.UpdateResourceW(
            h_update,
            ctypes.c_void_p(res_type),
            ctypes.c_void_p(res_id),
            LANG_EN_US,
            buf,
            len(payload),
        )
        if not ok:
            err = ctypes.get_last_error()
            raise ctypes.WinError(err, f"UpdateResourceW failed (type={res_type}, id={res_id})")

    discard = 1
    try:
        for idx, frame in enumerate(icon_frames, start=1):
            _update_int_res(RT_ICON, idx, frame)
        _update_int_res(RT_GROUP_ICON, 1, grp_bytes)
        _update_int_res(RT_MANIFEST, 1, manifest_bytes)
        _update_int_res(RT_VERSION, 1, version_bytes)
        discard = 0
    finally:
        ok = kernel32.EndUpdateResourceW(h_update, discard)
        if not ok and discard == 0:
            err = ctypes.get_last_error()
            raise ctypes.WinError(err, f"EndUpdateResourceW failed for {exe_path}")

    if subsystem is not None:
        set_pe_subsystem(exe_path, subsystem)


def verify_pe(exe_path: Path) -> bool:
    """Verify `PE Subsystem == 2` and `RSRC > 0`; print summary and return True on pass."""
    info = parse_pe_info(exe_path)
    type_labels = [RESOURCE_TYPE_NAMES.get(t, str(t)) for t in info.resource_types]
    print(
        f"PE {exe_path}: magic=0x{info.magic:04x}, machine=0x{info.machine:04x}, "
        f"Subsystem={info.subsystem}, RSRC=(va=0x{info.rsrc_va:x}, size={info.rsrc_size}), "
        f"resources={type_labels}"
    )

    errors: list[str] = []
    if info.subsystem != IMAGE_SUBSYSTEM_WINDOWS_GUI:
        errors.append(f"PE Subsystem is {info.subsystem}, expected {IMAGE_SUBSYSTEM_WINDOWS_GUI} (WINDOWS_GUI)")
    if info.rsrc_va == 0 or info.rsrc_size == 0:
        errors.append(f"PE Resource DataDirectory is empty (va=0x{info.rsrc_va:x}, size={info.rsrc_size})")

    if errors:
        for msg in errors:
            print(f"error: {msg}", file=sys.stderr)
        return False
    return True


def parse_args(argv: list[str] | None = None) -> argparse.Namespace:
    parser = argparse.ArgumentParser(
        description="Stamp Win32 ICO, manifest, version info, and GUI subsystem into a PE executable."
    )
    parser.add_argument(
        "exe",
        nargs="?",
        default=str(ROOT / "bin" / "kometa-tv.exe"),
        help="Target PE executable path (default: bin/kometa-tv.exe)",
    )
    parser.add_argument(
        "--ico",
        default=None,
        help="Path to .ico asset (default: app/kometa_tv.ico)",
    )
    parser.add_argument(
        "--manifest",
        default=None,
        help="Path to .manifest XML asset (default: app/kometa_tv.manifest)",
    )
    parser.add_argument(
        "--version",
        default=None,
        help="Version string X.Y.Z stamped into VS_VERSION_INFO (default: 0.1.0)",
    )
    parser.add_argument(
        "--subsystem",
        choices=("windows", "keep"),
        default=None,
        help="Set PE Optional Header Subsystem to WINDOWS_GUI (2) or keep existing (default: windows)",
    )
    parser.add_argument(
        "--stamp",
        action="store_true",
        help="Force stamping even when combined with --verify",
    )
    parser.add_argument(
        "--verify",
        action="store_true",
        help="Verify PE Subsystem == 2 and RSRC > 0 (verify-only unless stamping options are passed)",
    )
    parser.add_argument(
        "--verify-only",
        action="store_true",
        help="Only verify PE headers without modifying the executable",
    )
    return parser.parse_args(argv)


def main(argv: list[str] | None = None) -> int:
    args = parse_args(argv)
    exe_path = Path(args.exe)
    if not exe_path.is_file():
        print(f"error: executable not found: {exe_path}", file=sys.stderr)
        return 1

    has_stamp_opts = any(
        (
            args.stamp,
            args.version is not None,
            args.ico is not None,
            args.manifest is not None,
            args.subsystem is not None,
        )
    )
    do_verify = args.verify or args.verify_only
    do_stamp = (not args.verify_only) and (not args.verify or has_stamp_opts)

    if do_stamp:
        ico_path = Path(args.ico) if args.ico else (ROOT / "app" / "kometa_tv.ico")
        manifest_path = Path(args.manifest) if args.manifest else (ROOT / "app" / "kometa_tv.manifest")
        if not ico_path.is_file():
            print(f"error: icon not found: {ico_path}", file=sys.stderr)
            return 1
        if not manifest_path.is_file():
            print(f"error: manifest not found: {manifest_path}", file=sys.stderr)
            return 1
        version = args.version or "0.1.0"
        subsystem = None if args.subsystem == "keep" else IMAGE_SUBSYSTEM_WINDOWS_GUI
        stamp_win32_resources(exe_path, ico_path, manifest_path, version, subsystem=subsystem)
        print(f"Stamped {exe_path} (version={version}, ico={ico_path.name}, manifest={manifest_path.name})")

    if do_verify and not verify_pe(exe_path):
        return 1

    return 0


if __name__ == "__main__":
    raise SystemExit(main())
