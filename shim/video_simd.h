// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

#ifndef KOMETA_VIDEO_SIMD_H
#define KOMETA_VIDEO_SIMD_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if defined(_MSC_VER)
#include <intrin.h>
#elif defined(__x86_64__) || defined(__i386__)
#include <cpuid.h>
#include <immintrin.h>
#endif

#pragma pack(push, 1)
typedef struct {
    const uint8_t *data;
    int64_t len;
} ktv_bytes_ro;

typedef struct {
    uint8_t *data;
    int64_t len;
} ktv_bytes_rw;

typedef struct {
    const uint16_t *data;
    int64_t len;
} ktv_u16_ro;

typedef struct {
    uint16_t *data;
    int64_t len;
} ktv_u16_rw;

typedef struct {
    const int16_t *data;
    int64_t len;
} ktv_i16_ro;

typedef struct {
    int16_t *data;
    int64_t len;
} ktv_i16_rw;

typedef struct {
    const int32_t *data;
    int64_t len;
} ktv_i32_ro;

typedef struct {
    int32_t *data;
    int64_t len;
} ktv_i32_rw;

typedef struct {
    const uint32_t *data;
    int64_t len;
} ktv_u32_ro;

typedef struct {
    uint32_t *data;
    int64_t len;
} ktv_u32_rw;
#pragma pack(pop)

_Static_assert(sizeof(ktv_bytes_ro) == sizeof(void *) + sizeof(int64_t), "ktv_bytes_ro ABI mismatch");
_Static_assert(offsetof(ktv_bytes_ro, len) == sizeof(void *), "ktv_bytes_ro len offset mismatch");
_Static_assert(sizeof(ktv_bytes_rw) == sizeof(void *) + sizeof(int64_t), "ktv_bytes_rw ABI mismatch");
_Static_assert(offsetof(ktv_bytes_rw, len) == sizeof(void *), "ktv_bytes_rw len offset mismatch");
_Static_assert(sizeof(ktv_u16_ro) == sizeof(void *) + sizeof(int64_t), "ktv_u16_ro ABI mismatch");
_Static_assert(offsetof(ktv_u16_ro, len) == sizeof(void *), "ktv_u16_ro len offset mismatch");
_Static_assert(sizeof(ktv_u16_rw) == sizeof(void *) + sizeof(int64_t), "ktv_u16_rw ABI mismatch");
_Static_assert(offsetof(ktv_u16_rw, len) == sizeof(void *), "ktv_u16_rw len offset mismatch");
_Static_assert(sizeof(ktv_i16_ro) == sizeof(void *) + sizeof(int64_t), "ktv_i16_ro ABI mismatch");
_Static_assert(offsetof(ktv_i16_ro, len) == sizeof(void *), "ktv_i16_ro len offset mismatch");
_Static_assert(sizeof(ktv_i16_rw) == sizeof(void *) + sizeof(int64_t), "ktv_i16_rw ABI mismatch");
_Static_assert(offsetof(ktv_i16_rw, len) == sizeof(void *), "ktv_i16_rw len offset mismatch");
_Static_assert(sizeof(ktv_i32_ro) == sizeof(void *) + sizeof(int64_t), "ktv_i32_ro ABI mismatch");
_Static_assert(offsetof(ktv_i32_ro, len) == sizeof(void *), "ktv_i32_ro len offset mismatch");
_Static_assert(sizeof(ktv_i32_rw) == sizeof(void *) + sizeof(int64_t), "ktv_i32_rw ABI mismatch");
_Static_assert(offsetof(ktv_i32_rw, len) == sizeof(void *), "ktv_i32_rw len offset mismatch");
_Static_assert(sizeof(ktv_u32_ro) == sizeof(void *) + sizeof(int64_t), "ktv_u32_ro ABI mismatch");
_Static_assert(offsetof(ktv_u32_ro, len) == sizeof(void *), "ktv_u32_ro len offset mismatch");
_Static_assert(sizeof(ktv_u32_rw) == sizeof(void *) + sizeof(int64_t), "ktv_u32_rw ABI mismatch");
_Static_assert(offsetof(ktv_u32_rw, len) == sizeof(void *), "ktv_u32_rw len offset mismatch");

#if defined(__GNUC__) || defined(__clang__)
#define KTV_TARGET_AVX2  __attribute__((target("avx2,fma")))
#define KTV_TARGET_SSSE3 __attribute__((target("ssse3")))
#else
#define KTV_TARGET_AVX2
#define KTV_TARGET_SSSE3
#endif

#define KTV_CAP_SSSE3 (1 << 0)
#define KTV_CAP_AVX2  (1 << 1)
#define KTV_CAP_FMA   (1 << 2)

int32_t ktv_simd_caps(void);
void ktv_set_simd_enable(int32_t enable);
int32_t ktv_simd_is_enabled(void);

int32_t ktv_yuv420_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_ro u,
    ktv_bytes_ro v,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t uv_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra);

int32_t ktv_yuv422_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_ro u,
    ktv_bytes_ro v,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t uv_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra);

int32_t ktv_yuv444_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_ro u,
    ktv_bytes_ro v,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t uv_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra);

int32_t ktv_yuv420p10_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_ro u,
    ktv_bytes_ro v,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t uv_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra);

int32_t ktv_yuv422p10_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_ro u,
    ktv_bytes_ro v,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t uv_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra);

int32_t ktv_yuv444p10_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_ro u,
    ktv_bytes_ro v,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t uv_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra);

int32_t ktv_gray8_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy);

int32_t ktv_gray10_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy);

int32_t ktv_rgba8_to_bgra(
    ktv_bytes_ro src,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t src_stride,
    int64_t dst_stride);

int32_t ktv_hdr10_to_rgba8(
    ktv_bytes_ro y,
    ktv_bytes_ro u,
    ktv_bytes_ro v,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t uv_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t transfer_chars,
    int32_t use_2020,
    int32_t subsampling,
    int32_t is_10,
    int32_t bgra);

void ktv_pack_u16_to_u8_avx2(ktv_bytes_rw dst, ktv_u16_ro src, int64_t width);
void ktv_zero_u8(ktv_bytes_rw dst);
void ktv_zero_u16(ktv_u16_rw dst);
void ktv_zero_i32(ktv_i32_rw dst);
void ktv_copy_u8(ktv_bytes_rw dst, ktv_bytes_ro src);
void ktv_copy_u16(ktv_u16_rw dst, ktv_u16_ro src);

#endif /* KOMETA_VIDEO_SIMD_H */
