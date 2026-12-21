// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Runtime SIMD capability bridge and C11 AVX2 kernel bindings for kometa_video.
namespace kometa_video;

extern fn ktv_simd_caps() -> i32 = "ktv_simd_caps";
extern fn ktv_set_simd_enable(enable: i32) = "ktv_set_simd_enable";
extern fn ktv_simd_is_enabled() -> i32 = "ktv_simd_is_enabled";

extern fn ktv_pack_u16_to_u8_avx2(dst: u8[:], src: const u16[:], width: i64) = "ktv_pack_u16_to_u8_avx2";
extern fn ktv_zero_u8(dst: u8[:]) = "ktv_zero_u8";
extern fn ktv_zero_u16(dst: u16[:]) = "ktv_zero_u16";
extern fn ktv_zero_i32(dst: i32[:]) = "ktv_zero_i32";
extern fn ktv_copy_u8(dst: u8[:], src: const u8[:]) = "ktv_copy_u8";
extern fn ktv_copy_u16(dst: u16[:], src: const u16[:]) = "ktv_copy_u16";

extern fn ktv_yuv420_to_rgba(
    y:          const u8[:],
    u:          const u8[:],
    v:          const u8[:],
    dst:        u8[:],
    width:      i64,
    height:     i64,
    y_stride:   i64,
    uv_stride:  i64,
    dst_stride: i64,
    y_off:      i32,
    cy:         i32,
    rv:         i32,
    gu:         i32,
    gv:         i32,
    bu:         i32,
    bgra:       i32,
) -> i32 = "ktv_yuv420_to_rgba";

extern fn ktv_yuv422_to_rgba(
    y:          const u8[:],
    u:          const u8[:],
    v:          const u8[:],
    dst:        u8[:],
    width:      i64,
    height:     i64,
    y_stride:   i64,
    uv_stride:  i64,
    dst_stride: i64,
    y_off:      i32,
    cy:         i32,
    rv:         i32,
    gu:         i32,
    gv:         i32,
    bu:         i32,
    bgra:       i32,
) -> i32 = "ktv_yuv422_to_rgba";

extern fn ktv_yuv444_to_rgba(
    y:          const u8[:],
    u:          const u8[:],
    v:          const u8[:],
    dst:        u8[:],
    width:      i64,
    height:     i64,
    y_stride:   i64,
    uv_stride:  i64,
    dst_stride: i64,
    y_off:      i32,
    cy:         i32,
    rv:         i32,
    gu:         i32,
    gv:         i32,
    bu:         i32,
    bgra:       i32,
) -> i32 = "ktv_yuv444_to_rgba";

extern fn ktv_yuv420p10_to_rgba(
    y:          const u8[:],
    u:          const u8[:],
    v:          const u8[:],
    dst:        u8[:],
    width:      i64,
    height:     i64,
    y_stride:   i64,
    uv_stride:  i64,
    dst_stride: i64,
    y_off:      i32,
    cy:         i32,
    rv:         i32,
    gu:         i32,
    gv:         i32,
    bu:         i32,
    bgra:       i32,
) -> i32 = "ktv_yuv420p10_to_rgba";

extern fn ktv_yuv422p10_to_rgba(
    y:          const u8[:],
    u:          const u8[:],
    v:          const u8[:],
    dst:        u8[:],
    width:      i64,
    height:     i64,
    y_stride:   i64,
    uv_stride:  i64,
    dst_stride: i64,
    y_off:      i32,
    cy:         i32,
    rv:         i32,
    gu:         i32,
    gv:         i32,
    bu:         i32,
    bgra:       i32,
) -> i32 = "ktv_yuv422p10_to_rgba";

extern fn ktv_yuv444p10_to_rgba(
    y:          const u8[:],
    u:          const u8[:],
    v:          const u8[:],
    dst:        u8[:],
    width:      i64,
    height:     i64,
    y_stride:   i64,
    uv_stride:  i64,
    dst_stride: i64,
    y_off:      i32,
    cy:         i32,
    rv:         i32,
    gu:         i32,
    gv:         i32,
    bu:         i32,
    bgra:       i32,
) -> i32 = "ktv_yuv444p10_to_rgba";

extern fn ktv_gray8_to_rgba(
    y:          const u8[:],
    dst:        u8[:],
    width:      i64,
    height:     i64,
    y_stride:   i64,
    dst_stride: i64,
    y_off:      i32,
    cy:         i32,
) -> i32 = "ktv_gray8_to_rgba";

extern fn ktv_gray10_to_rgba(
    y:          const u8[:],
    dst:        u8[:],
    width:      i64,
    height:     i64,
    y_stride:   i64,
    dst_stride: i64,
    y_off:      i32,
    cy:         i32,
) -> i32 = "ktv_gray10_to_rgba";

extern fn ktv_rgba8_to_bgra(
    src:        const u8[:],
    dst:        u8[:],
    width:      i64,
    height:     i64,
    src_stride: i64,
    dst_stride: i64,
) -> i32 = "ktv_rgba8_to_bgra";

extern fn ktv_hdr10_to_rgba8(
    y:              const u8[:],
    u:              const u8[:],
    v:              const u8[:],
    dst:            u8[:],
    width:          i64,
    height:         i64,
    y_stride:       i64,
    uv_stride:      i64,
    dst_stride:     i64,
    y_off:          i32,
    cy:             i32,
    rv:             i32,
    gu:             i32,
    gv:             i32,
    bu:             i32,
    transfer_chars: i32,
    use_2020:       i32,
    subsampling:    i32,
    is_10:          i32,
    bgra:           i32,
) -> i32 = "ktv_hdr10_to_rgba8";

// Returns the active SIMD capability bitmask (`0` when disabled or unsupported).
inline fn simd_caps() -> i32 {
    return ktv_simd_caps();
}

// Returns true when hardware SIMD kernels are enabled and supported at runtime.
inline fn simd_enabled() -> bool {
    return ktv_simd_is_enabled() != 0;
}

// Enables or disables runtime SIMD dispatch (`false` matches `KOMETA_SIMD_DISABLE=1`).
inline fn simd_set_enabled(enable: bool) {
    ktv_set_simd_enable(if enable { 1 } else { 0 });
}

// Packs `width` 16-bit samples clamped to `[0, 255]` into `dst` bytes.
checkfree inline fn simd_pack_u16_to_u8(dst: u8[:], src: const u16[:], width: i64) {
    guard width > 0 && dst.len >= width && src.len >= width else { return; }
    if simd_enabled() {
        ktv_pack_u16_to_u8_avx2(dst, src, width);
        return;
    }
    for x in width {
        let v: i32 = src[x];
        dst[x] = (if v > 255 { 255 } else { v }) as! u8;
    }
}

// Zeroes `dst` bytes inline for short spans and via `ktv_zero_u8` for larger spans when SIMD is active.
checkfree inline fn simd_zero_u8(dst: u8[:]) {
    guard dst.len > 0 else { return; }
    if dst.len < 64 || !simd_enabled() {
        fill(dst, 0);
        return;
    }
    ktv_zero_u8(dst);
}

// Zeroes `dst` 16-bit elements inline for short spans and via `ktv_zero_u16` for larger spans when SIMD is active.
checkfree inline fn simd_zero_u16(dst: u16[:]) {
    guard dst.len > 0 else { return; }
    if dst.len < 32 || !simd_enabled() {
        fill(dst, 0);
        return;
    }
    ktv_zero_u16(dst);
}

// Zeroes `dst` 32-bit signed elements inline for short spans and via `ktv_zero_i32` for larger spans when SIMD is active.
checkfree inline fn simd_zero_i32(dst: i32[:]) {
    guard dst.len > 0 else { return; }
    if dst.len < 16 || !simd_enabled() {
        fill(dst, 0);
        return;
    }
    ktv_zero_i32(dst);
}

// Copies `min(dst.len, src.len)` bytes inline for short spans and via `ktv_copy_u8` for larger spans when SIMD is active.
checkfree inline fn simd_copy_u8(dst: u8[:], src: const u8[:]) {
    let n = min(dst.len, src.len);
    guard n > 0 else { return; }
    if n < 64 || !simd_enabled() {
        dst[0..n].move_from(src[0..n]);
        return;
    }
    ktv_copy_u8(dst, src);
}

// Copies `min(dst.len, src.len)` 16-bit elements inline for short spans and via `ktv_copy_u16` for larger spans when SIMD is active.
checkfree inline fn simd_copy_u16(dst: u16[:], src: const u16[:]) {
    let n = min(dst.len, src.len);
    guard n > 0 else { return; }
    if n < 32 || !simd_enabled() {
        dst[0..n].move_from(src[0..n]);
        return;
    }
    ktv_copy_u16(dst, src);
}
