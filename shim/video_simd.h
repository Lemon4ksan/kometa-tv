// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

#ifndef KOMETA_VIDEO_SIMD_H
#define KOMETA_VIDEO_SIMD_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#if !defined(__STDC_NO_ATOMICS__) && (!defined(_MSC_VER) || defined(__clang__))
#define KTV_USE_C11_ATOMICS 1
#include <stdatomic.h>
#else
#define KTV_USE_C11_ATOMICS 0
#endif

#ifndef KTV_X86
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
#define KTV_X86 1
#else
#define KTV_X86 0
#endif
#endif

#if KTV_X86 && defined(_MSC_VER)
#include <intrin.h>
#elif KTV_X86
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

typedef struct {
    const int64_t *data;
    int64_t len;
} ktv_i64_ro;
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

#if KTV_X86 && (defined(__GNUC__) || defined(__clang__))
#define KTV_TARGET_AVX2  __attribute__((target("avx2,fma")))
#define KTV_TARGET_SSSE3 __attribute__((target("ssse3")))
#else
#define KTV_TARGET_AVX2
#define KTV_TARGET_SSSE3
#endif

#define KTV_CAP_SSSE3 (1 << 0)
#define KTV_CAP_AVX2  (1 << 1)
#define KTV_CAP_FMA   (1 << 2)

#if KTV_USE_C11_ATOMICS
extern _Atomic int32_t g_ktv_simd_caps_cache;
#else
extern volatile long g_ktv_simd_caps_cache;
#endif

int32_t ktv_simd_caps(void);
void ktv_set_simd_enable(int32_t enable);
int32_t ktv_simd_is_enabled(void);

static inline int32_t ktv_simd_active_caps(void) {
#if KTV_USE_C11_ATOMICS
    int32_t caps = atomic_load_explicit(&g_ktv_simd_caps_cache, memory_order_acquire);
#else
    int32_t caps = (int32_t)_InterlockedCompareExchange(&g_ktv_simd_caps_cache, -1, -1);
#endif
    if (caps >= 0) return caps;
    return ktv_simd_caps();
}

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
void ktv_copy_u10_to_u8_le_rect(
    ktv_bytes_rw dst,
    int64_t dst_stride,
    ktv_u16_ro src,
    int64_t src_off,
    int64_t src_stride,
    int64_t w,
    int64_t h);

static inline int32_t ktv_pack_i16x2(int32_t lo, int32_t hi) {
    return (int32_t)(((uint32_t)(uint16_t)(int16_t)hi << 16) | (uint16_t)(int16_t)lo);
}

static inline bool ktv_add_i64_ok(int64_t a, int64_t b, int64_t *out) {
#if defined(__GNUC__) || defined(__clang__)
    return !__builtin_add_overflow(a, b, out);
#else
    if ((b > 0 && a > INT64_MAX - b) || (b < 0 && a < INT64_MIN - b)) return false;
    *out = a + b;
    return true;
#endif
}

static inline bool ktv_sub_i64_ok(int64_t a, int64_t b, int64_t *out) {
#if defined(__GNUC__) || defined(__clang__)
    return !__builtin_sub_overflow(a, b, out);
#else
    if ((b < 0 && a > INT64_MAX + b) || (b > 0 && a < INT64_MIN + b)) return false;
    *out = a - b;
    return true;
#endif
}

static inline bool ktv_mul_i64_ok(int64_t a, int64_t b, int64_t *out) {
#if defined(__GNUC__) || defined(__clang__)
    return !__builtin_mul_overflow(a, b, out);
#else
    if (a == 0 || b == 0) {
        *out = 0;
        return true;
    }
    if ((a == -1 && b == INT64_MIN) || (b == -1 && a == INT64_MIN)) return false;
    int64_t res = (int64_t)((uint64_t)a * (uint64_t)b);
    if (res / a != b) return false;
    *out = res;
    return true;
#endif
}

static inline bool ktv_span_bounds_ok(int64_t len, int64_t off, int64_t count) {
    if (len < 0 || off < 0 || count < 0) return false;
    int64_t end = 0;
    if (!ktv_add_i64_ok(off, count, &end)) return false;
    return end <= len;
}

static inline bool ktv_plane_bounds_ok(int64_t len, int64_t off, int64_t stride, int64_t w, int64_t h) {
    if (len <= 0 || off < 0 || w <= 0 || h <= 0 || stride < w) return false;
    int64_t row_span = 0;
    int64_t plane_span = 0;
    int64_t end = 0;
    if (!ktv_mul_i64_ok(h - 1, stride, &row_span)) return false;
    if (!ktv_add_i64_ok(row_span, w, &plane_span)) return false;
    if (!ktv_add_i64_ok(off, plane_span, &end)) return false;
    return end <= len;
}

void ktv_vp9_copy_u16_to_u8_le_rect(
    ktv_bytes_rw dst, int64_t dst_stride, ktv_u16_ro src, int64_t src_off, int64_t src_stride, int64_t w, int64_t h);

/* Wave F H.264 batched MC & MB-wide deblock kernels */
void ktv_h264_mc_yuv_batch(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_plane_bytes, int64_t c_plane_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts);
void ktv_h264_deblock_mb_avx2(
    ktv_bytes_rw y_plane, ktv_bytes_rw u_plane, ktv_bytes_rw v_plane,
    int64_t mb_x, int64_t mb_y, int64_t y_str, int64_t c_str,
    int64_t v_bs, int64_t h_bs, ktv_i32_ro qp_params);

/* Wave F AV1 LF-lvl fill, intra/CfL prediction, compound, and blend kernels */
void ktv_av1_fill_lf_lvl_plane(
    ktv_bytes_rw lvl, int64_t b4_stride, int32_t bx4, int32_t by4,
    int32_t w4, int32_t h4, uint8_t v0, uint8_t v1, int64_t slot);
void ktv_av1_intra_pred_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_bytes_ro edge,
    int64_t w, int64_t h, int32_t mode, int32_t dc_val, ktv_bytes_ro sm_w);
void ktv_av1_intra_pred_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_u16_ro edge,
    int64_t w, int64_t h, int32_t mode, int32_t dc_val, ktv_bytes_ro sm_w, int32_t max_px);
void ktv_av1_cfl_pred_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro ac,
    int64_t w, int64_t h, int32_t dc, int32_t alpha);
void ktv_av1_cfl_pred_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro ac,
    int64_t w, int64_t h, int32_t dc, int32_t alpha, int32_t max_px);
void ktv_av1_comp_avg_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h);
void ktv_av1_comp_w_avg_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt);
void ktv_av1_comp_mask_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off);
void ktv_av1_blend_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_bytes_ro tmp,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off);
void ktv_av1_comp_avg_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t bd);
void ktv_av1_comp_w_avg_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt, int32_t bd);
void ktv_av1_comp_mask_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off, int32_t bd);
void ktv_av1_blend_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_u16_ro tmp,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off, int32_t bd);

int32_t ktv_cpu_count(void);
void ktv_vp9_mt_fused_setup(int64_t id, int32_t n_threads, int32_t do_lf);
int32_t ktv_vp9_mt_tile_barrier(int64_t id, int32_t ok_flag);

/* H.264 Multi-Threaded Non-Reference B-Frame Bridge */
int64_t ktv_h264_mt_alloc_ctx(void);
void ktv_h264_mt_free_ctx(int64_t id);
void ktv_h264_mt_bind_dpb(
    int64_t id,
    ktv_bytes_rw pool_y, ktv_bytes_rw pool_u, ktv_bytes_rw pool_v, ktv_i32_ro col_mvs_i32,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes, int64_t n4);
int32_t ktv_h264_mt_pull_slot(
    int64_t id, int32_t slot,
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, ktv_i32_rw dst_col_i32);
int32_t ktv_h264_mt_commit_slot(
    int64_t id, int32_t slot, ktv_bytes_ro src_y, ktv_bytes_ro src_u, ktv_bytes_ro src_v);
void ktv_h264_mt_begin_job(int64_t id, int32_t job_idx);
void ktv_h264_mt_finish_job(int64_t id, int32_t job_idx, int32_t ok_flag);
int32_t ktv_h264_mt_wait_job(int64_t id, int32_t job_idx);

#endif /* KOMETA_VIDEO_SIMD_H */
