// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

#include "video_simd.h"

#include <math.h>
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <unistd.h>
#endif

/* =========================================================================
 * Runtime CPUID & Enable Gate
 * ========================================================================= */

static int32_t ktv_detect_hw_caps(void) {
#if KTV_X86
#if defined(_MSC_VER)
    static volatile long cached = -1;
    long v = _InterlockedCompareExchange(&cached, -1, -1);
    if (v >= 0) return (int32_t)v;
    int32_t caps = 0;
    int info[4] = {0};
    __cpuid(info, 0);
    int max_leaf = info[0];
    if (max_leaf >= 1) {
        __cpuid(info, 1);
        int has_ssse3 = (info[2] & (1 << 9)) != 0;
        int has_fma = (info[2] & (1 << 12)) != 0;
        int has_osxsave = (info[2] & (1 << 27)) != 0;
        int has_avx = (info[2] & (1 << 28)) != 0;
        if (has_ssse3) caps |= KTV_CAP_SSSE3;
        if (max_leaf >= 7 && has_osxsave && has_avx) {
            uint64_t xcr0 = _xgetbv(0);
            if ((xcr0 & 0x6ULL) == 0x6ULL) {
                int info7[4] = {0};
                __cpuidex(info7, 7, 0);
                if (info7[1] & (1 << 5)) {
                    caps |= KTV_CAP_AVX2;
                    if (has_fma) caps |= KTV_CAP_FMA;
                }
            }
        }
    }
    _InterlockedExchange(&cached, (long)caps);
    return caps;
#else
#if KTV_USE_C11_ATOMICS
    static _Atomic int32_t cached = -1;
    int32_t v = atomic_load_explicit(&cached, memory_order_relaxed);
#else
    static int32_t cached = -1;
    int32_t v = __atomic_load_n(&cached, __ATOMIC_RELAXED);
#endif
    if (v >= 0) return v;
    int32_t caps = 0;
    unsigned int eax = 0, ebx = 0, ecx = 0, edx = 0;
    unsigned int max_leaf = __get_cpuid_max(0, NULL);
    if (max_leaf >= 1) {
        __cpuid_count(1, 0, eax, ebx, ecx, edx);
        int has_ssse3 = (ecx & (1u << 9)) != 0;
        int has_fma = (ecx & (1u << 12)) != 0;
        int has_osxsave = (ecx & (1u << 27)) != 0;
        int has_avx = (ecx & (1u << 28)) != 0;
        if (has_ssse3) caps |= KTV_CAP_SSSE3;
        if (max_leaf >= 7 && has_osxsave && has_avx) {
            uint32_t xlo = 0, xhi = 0;
            __asm__ __volatile__("xgetbv" : "=a"(xlo), "=d"(xhi) : "c"(0));
            uint64_t xcr0 = ((uint64_t)xhi << 32) | xlo;
            if ((xcr0 & 0x6ULL) == 0x6ULL) {
                __cpuid_count(7, 0, eax, ebx, ecx, edx);
                if (ebx & (1u << 5)) {
                    caps |= KTV_CAP_AVX2;
                    if (has_fma) caps |= KTV_CAP_FMA;
                }
            }
        }
    }
#if KTV_USE_C11_ATOMICS
    atomic_store_explicit(&cached, caps, memory_order_relaxed);
#else
    __atomic_store_n(&cached, caps, __ATOMIC_RELAXED);
#endif
    return caps;
#endif
#else
    return 0;
#endif
}

/* -1 = uninitialized, >= 0 = cached active capability bitmask (0 when disabled) */
#if KTV_USE_C11_ATOMICS
_Atomic int32_t g_ktv_simd_caps_cache = -1;
#else
volatile long g_ktv_simd_caps_cache = -1;
#endif

static int32_t ktv_env_simd_enable(void) {
    const char *env = getenv("KOMETA_SIMD_DISABLE");
    return (env != NULL && strcmp(env, "1") == 0) ? 0 : 1;
}

void ktv_set_simd_enable(int32_t enable) {
    int32_t next_caps = (enable != 0) ? ktv_detect_hw_caps() : 0;
#if KTV_USE_C11_ATOMICS
    atomic_store_explicit(&g_ktv_simd_caps_cache, next_caps, memory_order_release);
#else
    _InterlockedExchange(&g_ktv_simd_caps_cache, (long)next_caps);
#endif
}

int32_t ktv_simd_caps(void) {
#if KTV_USE_C11_ATOMICS
    int32_t cached = atomic_load_explicit(&g_ktv_simd_caps_cache, memory_order_acquire);
    if (cached >= 0) return cached;
    int32_t init_caps = ktv_env_simd_enable() ? ktv_detect_hw_caps() : 0;
    int32_t expected = -1;
    // CAS from -1 prevents cold init from overwriting a concurrent ktv_set_simd_enable().
    if (atomic_compare_exchange_strong_explicit(&g_ktv_simd_caps_cache, &expected, init_caps, memory_order_acq_rel,
                                                memory_order_acquire)) {
        return init_caps;
    }
    return expected;
#else
    long cached = _InterlockedCompareExchange(&g_ktv_simd_caps_cache, -1, -1);
    if (cached >= 0) return (int32_t)cached;
    int32_t init_caps = ktv_env_simd_enable() ? ktv_detect_hw_caps() : 0;
    long prev = _InterlockedCompareExchange(&g_ktv_simd_caps_cache, (long)init_caps, -1L);
    return (prev < 0) ? init_caps : (int32_t)prev;
#endif
}

int32_t ktv_simd_is_enabled(void) {
    return ktv_simd_active_caps() != 0 ? 1 : 0;
}

/* =========================================================================
 * Common Helpers & Bounds Checks
 * ========================================================================= */

static inline uint8_t ktv_clamp_u8(int32_t v) {
    int32_t x = v & ~(v >> 31);
    return (uint8_t)((x | ((255 - x) >> 31)) & 255);
}

static inline int32_t ktv_clamp_i32(int32_t v, int32_t lo, int32_t hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline int32_t ktv_read_u10_le(const uint8_t *row, int64_t idx) {
    int64_t off = idx * 2;
    return ((int32_t)row[off] | ((int32_t)row[off + 1] << 8)) & 1023;
}

static inline void ktv_write_px4(uint8_t *dst, int64_t off, uint8_t r, uint8_t g, uint8_t b, int32_t bgra) {
    if (bgra) {
        dst[off] = b;
        dst[off + 1] = g;
        dst[off + 2] = r;
    } else {
        dst[off] = r;
        dst[off + 1] = g;
        dst[off + 2] = b;
    }
    dst[off + 3] = 255;
}

static int ktv_validate_planar_bounds(
    ktv_bytes_ro y,
    ktv_bytes_ro u,
    ktv_bytes_ro v,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t uv_stride,
    int64_t dst_stride,
    int32_t subsampling, /* 0=420, 1=422, 2=444, 3=gray */
    int32_t pb) {
    if (width <= 0 || height <= 0 || width > 16384 || height > 16384) return 0;
    if (subsampling < 0 || subsampling > 3 || (pb != 1 && pb != 2)) return 0;
    if (!y.data || !dst.data) return 0;
    int64_t y_row_bytes = width * pb;
    int64_t dst_row_bytes = width * 4;
    if (!ktv_plane_bounds_ok(y.len, 0, y_stride, y_row_bytes, height)) return 0;
    if (!ktv_plane_bounds_ok(dst.len, 0, dst_stride, dst_row_bytes, height)) return 0;
    if (subsampling == 3) return 1;
    if (!u.data || !v.data) return 0;
    int64_t cw = (subsampling == 2) ? width : ((width + 1) >> 1);
    int64_t ch = (subsampling == 0) ? ((height + 1) >> 1) : height;
    int64_t uv_row_bytes = cw * pb;
    if (!ktv_plane_bounds_ok(u.len, 0, uv_stride, uv_row_bytes, ch)) return 0;
    if (!ktv_plane_bounds_ok(v.len, 0, uv_stride, uv_row_bytes, ch)) return 0;
    return 1;
}

/* =========================================================================
 * Scalar Fallbacks for 8-bit & 10-bit YUV / Gray / BGRA
 * ========================================================================= */

static inline void ktv_yuv8_row_subx_scalar(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t start_x,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    for (int64_t x = start_x; x < width; x++) {
        int64_t cx = x >> 1;
        int32_t yy = ((int32_t)y_row[x] - y_off) * cy + 8192;
        int32_t du = (int32_t)u_row[cx] - 128;
        int32_t dv = (int32_t)v_row[cx] - 128;
        uint8_t r = ktv_clamp_u8((yy + rv * dv) >> 14);
        uint8_t g = ktv_clamp_u8((yy - gu * du - gv * dv) >> 14);
        uint8_t b = ktv_clamp_u8((yy + bu * du) >> 14);
        ktv_write_px4(dst_row, x * 4, r, g, b, bgra);
    }
}

static inline void ktv_yuv8_row_444_scalar(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t start_x,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    for (int64_t x = start_x; x < width; x++) {
        int32_t yy = ((int32_t)y_row[x] - y_off) * cy + 8192;
        int32_t du = (int32_t)u_row[x] - 128;
        int32_t dv = (int32_t)v_row[x] - 128;
        uint8_t r = ktv_clamp_u8((yy + rv * dv) >> 14);
        uint8_t g = ktv_clamp_u8((yy - gu * du - gv * dv) >> 14);
        uint8_t b = ktv_clamp_u8((yy + bu * du) >> 14);
        ktv_write_px4(dst_row, x * 4, r, g, b, bgra);
    }
}

static inline void ktv_yuv10_row_subx_scalar(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t start_x,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    for (int64_t x = start_x; x < width; x++) {
        int64_t cx = x >> 1;
        int32_t yy = (ktv_read_u10_le(y_row, x) - y_off) * cy + 32768;
        int32_t du = ktv_read_u10_le(u_row, cx) - 512;
        int32_t dv = ktv_read_u10_le(v_row, cx) - 512;
        uint8_t r = ktv_clamp_u8((yy + rv * dv) >> 16);
        uint8_t g = ktv_clamp_u8((yy - gu * du - gv * dv) >> 16);
        uint8_t b = ktv_clamp_u8((yy + bu * du) >> 16);
        ktv_write_px4(dst_row, x * 4, r, g, b, bgra);
    }
}

static inline void ktv_yuv10_row_444_scalar(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t start_x,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    for (int64_t x = start_x; x < width; x++) {
        int32_t yy = (ktv_read_u10_le(y_row, x) - y_off) * cy + 32768;
        int32_t du = ktv_read_u10_le(u_row, x) - 512;
        int32_t dv = ktv_read_u10_le(v_row, x) - 512;
        uint8_t r = ktv_clamp_u8((yy + rv * dv) >> 16);
        uint8_t g = ktv_clamp_u8((yy - gu * du - gv * dv) >> 16);
        uint8_t b = ktv_clamp_u8((yy + bu * du) >> 16);
        ktv_write_px4(dst_row, x * 4, r, g, b, bgra);
    }
}

/* =========================================================================
 * x86_64 AVX2 & SSSE3 YUV -> RGBA/BGRA Kernels
 * ========================================================================= */

#if defined(__x86_64__) || defined(_M_X64)

KTV_TARGET_AVX2
static inline void ktv_store_rgba32_avx2(
    uint8_t *dst,
    __m256i r0,
    __m256i r1,
    __m256i r2,
    __m256i r3,
    __m256i g0,
    __m256i g1,
    __m256i g2,
    __m256i g3,
    __m256i b0,
    __m256i b1,
    __m256i b2,
    __m256i b3,
    __m256i a_u8,
    int32_t bgra) {
    __m256i c0_u8 = _mm256_packus_epi16(_mm256_packs_epi32(bgra ? b0 : r0, bgra ? b1 : r1),
                                        _mm256_packs_epi32(bgra ? b2 : r2, bgra ? b3 : r3));
    __m256i g_u8 = _mm256_packus_epi16(_mm256_packs_epi32(g0, g1), _mm256_packs_epi32(g2, g3));
    __m256i c2_u8 = _mm256_packus_epi16(_mm256_packs_epi32(bgra ? r0 : b0, bgra ? r1 : b1),
                                        _mm256_packs_epi32(bgra ? r2 : b2, bgra ? r3 : b3));

    __m256i rg_lo = _mm256_unpacklo_epi8(c0_u8, g_u8);
    __m256i rg_hi = _mm256_unpackhi_epi8(c0_u8, g_u8);
    __m256i ba_lo = _mm256_unpacklo_epi8(c2_u8, a_u8);
    __m256i ba_hi = _mm256_unpackhi_epi8(c2_u8, a_u8);

    __m256i px0 = _mm256_unpacklo_epi16(rg_lo, ba_lo);
    __m256i px1 = _mm256_unpackhi_epi16(rg_lo, ba_lo);
    __m256i px2 = _mm256_unpacklo_epi16(rg_hi, ba_hi);
    __m256i px3 = _mm256_unpackhi_epi16(rg_hi, ba_hi);

    _mm256_storeu_si256((__m256i *)(dst), _mm256_permute2x128_si256(px0, px1, 0x20));
    _mm256_storeu_si256((__m256i *)(dst + 32), _mm256_permute2x128_si256(px2, px3, 0x20));
    _mm256_storeu_si256((__m256i *)(dst + 64), _mm256_permute2x128_si256(px0, px1, 0x31));
    _mm256_storeu_si256((__m256i *)(dst + 96), _mm256_permute2x128_si256(px2, px3, 0x31));
}

KTV_TARGET_AVX2
static inline void ktv_store_rgba16_from_i32_avx2(
    uint8_t *dst,
    __m256i r0,
    __m256i r1,
    __m256i g0,
    __m256i g1,
    __m256i b0,
    __m256i b1,
    __m256i a16,
    int32_t bgra) {
    __m256i c0_16 = _mm256_packs_epi32(bgra ? b0 : r0, bgra ? b1 : r1);
    __m256i g_16 = _mm256_packs_epi32(g0, g1);
    __m256i c2_16 = _mm256_packs_epi32(bgra ? r0 : b0, bgra ? r1 : b1);

    __m256i rg_u8 = _mm256_packus_epi16(_mm256_unpacklo_epi16(c0_16, g_16), _mm256_unpackhi_epi16(c0_16, g_16));
    __m256i ba_u8 = _mm256_packus_epi16(_mm256_unpacklo_epi16(c2_16, a16), _mm256_unpackhi_epi16(c2_16, a16));

    __m256i px_lo = _mm256_unpacklo_epi16(rg_u8, ba_u8);
    __m256i px_hi = _mm256_unpackhi_epi16(rg_u8, ba_u8);

    _mm256_storeu_si256((__m256i *)(dst), _mm256_permute2x128_si256(px_lo, px_hi, 0x20));
    _mm256_storeu_si256((__m256i *)(dst + 32), _mm256_permute2x128_si256(px_lo, px_hi, 0x31));
}

KTV_TARGET_AVX2
static void ktv_yuv8_row_subx_avx2(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    int16_t bu_lo = (int16_t)(bu >> 1);
    int16_t bu_hi = (int16_t)(bu - bu_lo);
    const __m256i zero = _mm256_setzero_si256();
    const __m256i ones16 = _mm256_set1_epi16(1);
    const __m256i vy_off = _mm256_set1_epi16((int16_t)y_off);
    const __m256i v128 = _mm256_set1_epi16(128);
    const __m256i cy_8192 = _mm256_set1_epi32(ktv_pack_i16x2(cy, 8192));
    const __m256i c_0_rv = _mm256_set1_epi32(ktv_pack_i16x2(0, rv));
    const __m256i c_ngugv = _mm256_set1_epi32(ktv_pack_i16x2(-gu, -gv));
    const __m256i c_bu = _mm256_set1_epi32(ktv_pack_i16x2(bu_lo, bu_hi));
    const __m256i a_u8 = _mm256_set1_epi8((char)0xFF);

    int64_t x = 0;
    for (; x + 32 <= width; x += 32) {
        int64_t cx = x >> 1;
        __m256i u16 = _mm256_sub_epi16(_mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(u_row + cx))), v128);
        __m256i v16 = _mm256_sub_epi16(_mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(v_row + cx))), v128);

        __m256i duv_a = _mm256_unpacklo_epi16(u16, v16);
        __m256i duv_b = _mm256_unpackhi_epi16(u16, v16);
        __m256i duu_a = _mm256_unpacklo_epi16(u16, u16);
        __m256i duu_b = _mm256_unpackhi_epi16(u16, u16);

        __m256i r_a = _mm256_madd_epi16(duv_a, c_0_rv);
        __m256i r_b = _mm256_madd_epi16(duv_b, c_0_rv);
        __m256i g_a = _mm256_madd_epi16(duv_a, c_ngugv);
        __m256i g_b = _mm256_madd_epi16(duv_b, c_ngugv);
        __m256i b_a = _mm256_madd_epi16(duu_a, c_bu);
        __m256i b_b = _mm256_madd_epi16(duu_b, c_bu);

        __m256i y32 = _mm256_loadu_si256((const __m256i *)(y_row + x));
        __m256i y_lo = _mm256_sub_epi16(_mm256_unpacklo_epi8(y32, zero), vy_off);
        __m256i y_hi = _mm256_sub_epi16(_mm256_unpackhi_epi8(y32, zero), vy_off);

        __m256i yy0 = _mm256_madd_epi16(_mm256_unpacklo_epi16(y_lo, ones16), cy_8192);
        __m256i yy1 = _mm256_madd_epi16(_mm256_unpackhi_epi16(y_lo, ones16), cy_8192);
        __m256i yy2 = _mm256_madd_epi16(_mm256_unpacklo_epi16(y_hi, ones16), cy_8192);
        __m256i yy3 = _mm256_madd_epi16(_mm256_unpackhi_epi16(y_hi, ones16), cy_8192);

        __m256i r0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_unpacklo_epi32(r_a, r_a)), 14);
        __m256i r1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_unpackhi_epi32(r_a, r_a)), 14);
        __m256i r2 = _mm256_srai_epi32(_mm256_add_epi32(yy2, _mm256_unpacklo_epi32(r_b, r_b)), 14);
        __m256i r3 = _mm256_srai_epi32(_mm256_add_epi32(yy3, _mm256_unpackhi_epi32(r_b, r_b)), 14);

        __m256i g0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_unpacklo_epi32(g_a, g_a)), 14);
        __m256i g1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_unpackhi_epi32(g_a, g_a)), 14);
        __m256i g2 = _mm256_srai_epi32(_mm256_add_epi32(yy2, _mm256_unpacklo_epi32(g_b, g_b)), 14);
        __m256i g3 = _mm256_srai_epi32(_mm256_add_epi32(yy3, _mm256_unpackhi_epi32(g_b, g_b)), 14);

        __m256i b0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_unpacklo_epi32(b_a, b_a)), 14);
        __m256i b1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_unpackhi_epi32(b_a, b_a)), 14);
        __m256i b2 = _mm256_srai_epi32(_mm256_add_epi32(yy2, _mm256_unpacklo_epi32(b_b, b_b)), 14);
        __m256i b3 = _mm256_srai_epi32(_mm256_add_epi32(yy3, _mm256_unpackhi_epi32(b_b, b_b)), 14);

        ktv_store_rgba32_avx2(dst_row + x * 4, r0, r1, r2, r3, g0, g1, g2, g3, b0, b1, b2, b3, a_u8, bgra);
    }
    if (x < width) {
        ktv_yuv8_row_subx_scalar(y_row, u_row, v_row, dst_row, x, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
}

KTV_TARGET_AVX2
static void ktv_yuv8_2rows_subx_avx2(
    const uint8_t *y0_row,
    const uint8_t *y1_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst0_row,
    uint8_t *dst1_row,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    int16_t bu_lo = (int16_t)(bu >> 1);
    int16_t bu_hi = (int16_t)(bu - bu_lo);
    const __m256i zero = _mm256_setzero_si256();
    const __m256i ones16 = _mm256_set1_epi16(1);
    const __m256i vy_off = _mm256_set1_epi16((int16_t)y_off);
    const __m256i v128 = _mm256_set1_epi16(128);
    const __m256i cy_8192 = _mm256_set1_epi32(ktv_pack_i16x2(cy, 8192));
    const __m256i c_0_rv = _mm256_set1_epi32(ktv_pack_i16x2(0, rv));
    const __m256i c_ngugv = _mm256_set1_epi32(ktv_pack_i16x2(-gu, -gv));
    const __m256i c_bu = _mm256_set1_epi32(ktv_pack_i16x2(bu_lo, bu_hi));
    const __m256i a_u8 = _mm256_set1_epi8((char)0xFF);

    int64_t x = 0;
    for (; x + 32 <= width; x += 32) {
        int64_t cx = x >> 1;
        __m256i u16 = _mm256_sub_epi16(_mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(u_row + cx))), v128);
        __m256i v16 = _mm256_sub_epi16(_mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(v_row + cx))), v128);

        __m256i duv_a = _mm256_unpacklo_epi16(u16, v16);
        __m256i duv_b = _mm256_unpackhi_epi16(u16, v16);
        __m256i duu_a = _mm256_unpacklo_epi16(u16, u16);
        __m256i duu_b = _mm256_unpackhi_epi16(u16, u16);

        __m256i r_a = _mm256_madd_epi16(duv_a, c_0_rv);
        __m256i r_b = _mm256_madd_epi16(duv_b, c_0_rv);
        __m256i g_a = _mm256_madd_epi16(duv_a, c_ngugv);
        __m256i g_b = _mm256_madd_epi16(duv_b, c_ngugv);
        __m256i b_a = _mm256_madd_epi16(duu_a, c_bu);
        __m256i b_b = _mm256_madd_epi16(duu_b, c_bu);

        __m256i cr0 = _mm256_unpacklo_epi32(r_a, r_a);
        __m256i cr1 = _mm256_unpackhi_epi32(r_a, r_a);
        __m256i cr2 = _mm256_unpacklo_epi32(r_b, r_b);
        __m256i cr3 = _mm256_unpackhi_epi32(r_b, r_b);
        __m256i cg0 = _mm256_unpacklo_epi32(g_a, g_a);
        __m256i cg1 = _mm256_unpackhi_epi32(g_a, g_a);
        __m256i cg2 = _mm256_unpacklo_epi32(g_b, g_b);
        __m256i cg3 = _mm256_unpackhi_epi32(g_b, g_b);
        __m256i cb0 = _mm256_unpacklo_epi32(b_a, b_a);
        __m256i cb1 = _mm256_unpackhi_epi32(b_a, b_a);
        __m256i cb2 = _mm256_unpacklo_epi32(b_b, b_b);
        __m256i cb3 = _mm256_unpackhi_epi32(b_b, b_b);

        /* Row 0 */
        {
            __m256i y32 = _mm256_loadu_si256((const __m256i *)(y0_row + x));
            __m256i y_lo = _mm256_sub_epi16(_mm256_unpacklo_epi8(y32, zero), vy_off);
            __m256i y_hi = _mm256_sub_epi16(_mm256_unpackhi_epi8(y32, zero), vy_off);
            __m256i yy0 = _mm256_madd_epi16(_mm256_unpacklo_epi16(y_lo, ones16), cy_8192);
            __m256i yy1 = _mm256_madd_epi16(_mm256_unpackhi_epi16(y_lo, ones16), cy_8192);
            __m256i yy2 = _mm256_madd_epi16(_mm256_unpacklo_epi16(y_hi, ones16), cy_8192);
            __m256i yy3 = _mm256_madd_epi16(_mm256_unpackhi_epi16(y_hi, ones16), cy_8192);
            ktv_store_rgba32_avx2(
                dst0_row + x * 4,
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cr0), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cr1), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy2, cr2), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy3, cr3), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cg0), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cg1), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy2, cg2), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy3, cg3), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cb0), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cb1), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy2, cb2), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy3, cb3), 14),
                a_u8, bgra);
        }

        /* Row 1 */
        {
            __m256i y32 = _mm256_loadu_si256((const __m256i *)(y1_row + x));
            __m256i y_lo = _mm256_sub_epi16(_mm256_unpacklo_epi8(y32, zero), vy_off);
            __m256i y_hi = _mm256_sub_epi16(_mm256_unpackhi_epi8(y32, zero), vy_off);
            __m256i yy0 = _mm256_madd_epi16(_mm256_unpacklo_epi16(y_lo, ones16), cy_8192);
            __m256i yy1 = _mm256_madd_epi16(_mm256_unpackhi_epi16(y_lo, ones16), cy_8192);
            __m256i yy2 = _mm256_madd_epi16(_mm256_unpacklo_epi16(y_hi, ones16), cy_8192);
            __m256i yy3 = _mm256_madd_epi16(_mm256_unpackhi_epi16(y_hi, ones16), cy_8192);
            ktv_store_rgba32_avx2(
                dst1_row + x * 4,
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cr0), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cr1), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy2, cr2), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy3, cr3), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cg0), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cg1), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy2, cg2), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy3, cg3), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cb0), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cb1), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy2, cb2), 14),
                _mm256_srai_epi32(_mm256_add_epi32(yy3, cb3), 14),
                a_u8, bgra);
        }
    }
    if (x < width) {
        ktv_yuv8_row_subx_scalar(y0_row, u_row, v_row, dst0_row, x, width, y_off, cy, rv, gu, gv, bu, bgra);
        ktv_yuv8_row_subx_scalar(y1_row, u_row, v_row, dst1_row, x, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
}

KTV_TARGET_AVX2
static void ktv_yuv8_row_444_avx2(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    int16_t bu_lo = (int16_t)(bu >> 1);
    int16_t bu_hi = (int16_t)(bu - bu_lo);
    const __m256i zero = _mm256_setzero_si256();
    const __m256i ones16 = _mm256_set1_epi16(1);
    const __m256i vy_off = _mm256_set1_epi16((int16_t)y_off);
    const __m256i v128 = _mm256_set1_epi16(128);
    const __m256i cy_8192 = _mm256_set1_epi32(ktv_pack_i16x2(cy, 8192));
    const __m256i c_0_rv = _mm256_set1_epi32(ktv_pack_i16x2(0, rv));
    const __m256i c_ngugv = _mm256_set1_epi32(ktv_pack_i16x2(-gu, -gv));
    const __m256i c_bu = _mm256_set1_epi32(ktv_pack_i16x2(bu_lo, bu_hi));
    const __m256i a_u8 = _mm256_set1_epi8((char)0xFF);

    int64_t x = 0;
    for (; x + 32 <= width; x += 32) {
        __m256i y32 = _mm256_loadu_si256((const __m256i *)(y_row + x));
        __m256i u32 = _mm256_loadu_si256((const __m256i *)(u_row + x));
        __m256i v32 = _mm256_loadu_si256((const __m256i *)(v_row + x));

        __m256i y_lo = _mm256_sub_epi16(_mm256_unpacklo_epi8(y32, zero), vy_off);
        __m256i y_hi = _mm256_sub_epi16(_mm256_unpackhi_epi8(y32, zero), vy_off);
        __m256i u_lo = _mm256_sub_epi16(_mm256_unpacklo_epi8(u32, zero), v128);
        __m256i u_hi = _mm256_sub_epi16(_mm256_unpackhi_epi8(u32, zero), v128);
        __m256i v_lo = _mm256_sub_epi16(_mm256_unpacklo_epi8(v32, zero), v128);
        __m256i v_hi = _mm256_sub_epi16(_mm256_unpackhi_epi8(v32, zero), v128);

        __m256i yy0 = _mm256_madd_epi16(_mm256_unpacklo_epi16(y_lo, ones16), cy_8192);
        __m256i yy1 = _mm256_madd_epi16(_mm256_unpackhi_epi16(y_lo, ones16), cy_8192);
        __m256i yy2 = _mm256_madd_epi16(_mm256_unpacklo_epi16(y_hi, ones16), cy_8192);
        __m256i yy3 = _mm256_madd_epi16(_mm256_unpackhi_epi16(y_hi, ones16), cy_8192);

        __m256i duv0 = _mm256_unpacklo_epi16(u_lo, v_lo);
        __m256i duv1 = _mm256_unpackhi_epi16(u_lo, v_lo);
        __m256i duv2 = _mm256_unpacklo_epi16(u_hi, v_hi);
        __m256i duv3 = _mm256_unpackhi_epi16(u_hi, v_hi);

        __m256i duu0 = _mm256_unpacklo_epi16(u_lo, u_lo);
        __m256i duu1 = _mm256_unpackhi_epi16(u_lo, u_lo);
        __m256i duu2 = _mm256_unpacklo_epi16(u_hi, u_hi);
        __m256i duu3 = _mm256_unpackhi_epi16(u_hi, u_hi);

        __m256i r0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_madd_epi16(duv0, c_0_rv)), 14);
        __m256i r1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_madd_epi16(duv1, c_0_rv)), 14);
        __m256i r2 = _mm256_srai_epi32(_mm256_add_epi32(yy2, _mm256_madd_epi16(duv2, c_0_rv)), 14);
        __m256i r3 = _mm256_srai_epi32(_mm256_add_epi32(yy3, _mm256_madd_epi16(duv3, c_0_rv)), 14);

        __m256i g0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_madd_epi16(duv0, c_ngugv)), 14);
        __m256i g1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_madd_epi16(duv1, c_ngugv)), 14);
        __m256i g2 = _mm256_srai_epi32(_mm256_add_epi32(yy2, _mm256_madd_epi16(duv2, c_ngugv)), 14);
        __m256i g3 = _mm256_srai_epi32(_mm256_add_epi32(yy3, _mm256_madd_epi16(duv3, c_ngugv)), 14);

        __m256i b0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_madd_epi16(duu0, c_bu)), 14);
        __m256i b1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_madd_epi16(duu1, c_bu)), 14);
        __m256i b2 = _mm256_srai_epi32(_mm256_add_epi32(yy2, _mm256_madd_epi16(duu2, c_bu)), 14);
        __m256i b3 = _mm256_srai_epi32(_mm256_add_epi32(yy3, _mm256_madd_epi16(duu3, c_bu)), 14);

        ktv_store_rgba32_avx2(dst_row + x * 4, r0, r1, r2, r3, g0, g1, g2, g3, b0, b1, b2, b3, a_u8, bgra);
    }
    if (x < width) {
        ktv_yuv8_row_444_scalar(y_row, u_row, v_row, dst_row, x, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
}

KTV_TARGET_AVX2
static void ktv_yuv10_row_subx_avx2(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    int16_t bu_lo = (int16_t)(bu >> 1);
    int16_t bu_hi = (int16_t)(bu - bu_lo);
    const __m256i zero = _mm256_setzero_si256();
    const __m256i mask10 = _mm256_set1_epi16(1023);
    const __m128i mask10_128 = _mm_set1_epi16(1023);
    const __m256i vy_off = _mm256_set1_epi16((int16_t)y_off);
    const __m128i v512_128 = _mm_set1_epi16(512);
    const __m256i v32768 = _mm256_set1_epi32(32768);
    const __m256i c_cy_0 = _mm256_set1_epi32((int32_t)(uint16_t)cy);
    const __m256i c_0_rv = _mm256_set1_epi32(ktv_pack_i16x2(0, rv));
    const __m256i c_ngugv = _mm256_set1_epi32(ktv_pack_i16x2(-gu, -gv));
    const __m256i c_bu = _mm256_set1_epi32(ktv_pack_i16x2(bu_lo, bu_hi));
    const __m256i a16 = _mm256_set1_epi16(255);

    int64_t x = 0;
    for (; x + 16 <= width; x += 16) {
        int64_t cx = x >> 1;
        __m128i du = _mm_sub_epi16(_mm_and_si128(_mm_loadu_si128((const __m128i *)(u_row + cx * 2)), mask10_128),
                                   v512_128);
        __m128i dv = _mm_sub_epi16(_mm_and_si128(_mm_loadu_si128((const __m128i *)(v_row + cx * 2)), mask10_128),
                                   v512_128);
        __m256i duv = _mm256_set_m128i(_mm_unpackhi_epi16(du, dv), _mm_unpacklo_epi16(du, dv));
        __m256i duu = _mm256_set_m128i(_mm_unpackhi_epi16(du, du), _mm_unpacklo_epi16(du, du));

        __m256i r_c = _mm256_madd_epi16(duv, c_0_rv);
        __m256i g_c = _mm256_madd_epi16(duv, c_ngugv);
        __m256i b_c = _mm256_madd_epi16(duu, c_bu);

        __m256i y16 = _mm256_sub_epi16(
            _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(y_row + x * 2)), mask10), vy_off);
        __m256i yy0 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(y16, zero), c_cy_0), v32768);
        __m256i yy1 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(y16, zero), c_cy_0), v32768);

        __m256i r0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_unpacklo_epi32(r_c, r_c)), 16);
        __m256i r1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_unpackhi_epi32(r_c, r_c)), 16);
        __m256i g0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_unpacklo_epi32(g_c, g_c)), 16);
        __m256i g1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_unpackhi_epi32(g_c, g_c)), 16);
        __m256i b0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_unpacklo_epi32(b_c, b_c)), 16);
        __m256i b1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_unpackhi_epi32(b_c, b_c)), 16);

        ktv_store_rgba16_from_i32_avx2(dst_row + x * 4, r0, r1, g0, g1, b0, b1, a16, bgra);
    }
    if (x < width) {
        ktv_yuv10_row_subx_scalar(y_row, u_row, v_row, dst_row, x, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
}

KTV_TARGET_AVX2
static void ktv_yuv10_2rows_subx_avx2(
    const uint8_t *y0_row,
    const uint8_t *y1_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst0_row,
    uint8_t *dst1_row,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    int16_t bu_lo = (int16_t)(bu >> 1);
    int16_t bu_hi = (int16_t)(bu - bu_lo);
    const __m256i zero = _mm256_setzero_si256();
    const __m256i mask10 = _mm256_set1_epi16(1023);
    const __m128i mask10_128 = _mm_set1_epi16(1023);
    const __m256i vy_off = _mm256_set1_epi16((int16_t)y_off);
    const __m128i v512_128 = _mm_set1_epi16(512);
    const __m256i v32768 = _mm256_set1_epi32(32768);
    const __m256i c_cy_0 = _mm256_set1_epi32((int32_t)(uint16_t)cy);
    const __m256i c_0_rv = _mm256_set1_epi32(ktv_pack_i16x2(0, rv));
    const __m256i c_ngugv = _mm256_set1_epi32(ktv_pack_i16x2(-gu, -gv));
    const __m256i c_bu = _mm256_set1_epi32(ktv_pack_i16x2(bu_lo, bu_hi));
    const __m256i a16 = _mm256_set1_epi16(255);

    int64_t x = 0;
    for (; x + 16 <= width; x += 16) {
        int64_t cx = x >> 1;
        __m128i du = _mm_sub_epi16(_mm_and_si128(_mm_loadu_si128((const __m128i *)(u_row + cx * 2)), mask10_128),
                                   v512_128);
        __m128i dv = _mm_sub_epi16(_mm_and_si128(_mm_loadu_si128((const __m128i *)(v_row + cx * 2)), mask10_128),
                                   v512_128);
        __m256i duv = _mm256_set_m128i(_mm_unpackhi_epi16(du, dv), _mm_unpacklo_epi16(du, dv));
        __m256i duu = _mm256_set_m128i(_mm_unpackhi_epi16(du, du), _mm_unpacklo_epi16(du, du));

        __m256i r_c = _mm256_madd_epi16(duv, c_0_rv);
        __m256i g_c = _mm256_madd_epi16(duv, c_ngugv);
        __m256i b_c = _mm256_madd_epi16(duu, c_bu);

        __m256i cr0 = _mm256_unpacklo_epi32(r_c, r_c);
        __m256i cr1 = _mm256_unpackhi_epi32(r_c, r_c);
        __m256i cg0 = _mm256_unpacklo_epi32(g_c, g_c);
        __m256i cg1 = _mm256_unpackhi_epi32(g_c, g_c);
        __m256i cb0 = _mm256_unpacklo_epi32(b_c, b_c);
        __m256i cb1 = _mm256_unpackhi_epi32(b_c, b_c);

        {
            __m256i y16 = _mm256_sub_epi16(
                _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(y0_row + x * 2)), mask10), vy_off);
            __m256i yy0 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(y16, zero), c_cy_0), v32768);
            __m256i yy1 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(y16, zero), c_cy_0), v32768);
            ktv_store_rgba16_from_i32_avx2(
                dst0_row + x * 4,
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cr0), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cr1), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cg0), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cg1), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cb0), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cb1), 16),
                a16, bgra);
        }

        {
            __m256i y16 = _mm256_sub_epi16(
                _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(y1_row + x * 2)), mask10), vy_off);
            __m256i yy0 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(y16, zero), c_cy_0), v32768);
            __m256i yy1 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(y16, zero), c_cy_0), v32768);
            ktv_store_rgba16_from_i32_avx2(
                dst1_row + x * 4,
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cr0), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cr1), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cg0), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cg1), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy0, cb0), 16),
                _mm256_srai_epi32(_mm256_add_epi32(yy1, cb1), 16),
                a16, bgra);
        }
    }
    if (x < width) {
        ktv_yuv10_row_subx_scalar(y0_row, u_row, v_row, dst0_row, x, width, y_off, cy, rv, gu, gv, bu, bgra);
        ktv_yuv10_row_subx_scalar(y1_row, u_row, v_row, dst1_row, x, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
}

KTV_TARGET_AVX2
static void ktv_yuv10_row_444_avx2(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    int16_t bu_lo = (int16_t)(bu >> 1);
    int16_t bu_hi = (int16_t)(bu - bu_lo);
    const __m256i zero = _mm256_setzero_si256();
    const __m256i mask10 = _mm256_set1_epi16(1023);
    const __m256i vy_off = _mm256_set1_epi16((int16_t)y_off);
    const __m256i v512 = _mm256_set1_epi16(512);
    const __m256i v32768 = _mm256_set1_epi32(32768);
    const __m256i c_cy_0 = _mm256_set1_epi32((int32_t)(uint16_t)cy);
    const __m256i c_0_rv = _mm256_set1_epi32(ktv_pack_i16x2(0, rv));
    const __m256i c_ngugv = _mm256_set1_epi32(ktv_pack_i16x2(-gu, -gv));
    const __m256i c_bu = _mm256_set1_epi32(ktv_pack_i16x2(bu_lo, bu_hi));
    const __m256i a16 = _mm256_set1_epi16(255);

    int64_t x = 0;
    for (; x + 16 <= width; x += 16) {
        __m256i y16 = _mm256_sub_epi16(
            _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(y_row + x * 2)), mask10), vy_off);
        __m256i u16 = _mm256_sub_epi16(
            _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(u_row + x * 2)), mask10), v512);
        __m256i v16 = _mm256_sub_epi16(
            _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(v_row + x * 2)), mask10), v512);

        __m256i yy0 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(y16, zero), c_cy_0), v32768);
        __m256i yy1 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(y16, zero), c_cy_0), v32768);

        __m256i duv0 = _mm256_unpacklo_epi16(u16, v16);
        __m256i duv1 = _mm256_unpackhi_epi16(u16, v16);
        __m256i duu0 = _mm256_unpacklo_epi16(u16, u16);
        __m256i duu1 = _mm256_unpackhi_epi16(u16, u16);

        __m256i r0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_madd_epi16(duv0, c_0_rv)), 16);
        __m256i r1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_madd_epi16(duv1, c_0_rv)), 16);
        __m256i g0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_madd_epi16(duv0, c_ngugv)), 16);
        __m256i g1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_madd_epi16(duv1, c_ngugv)), 16);
        __m256i b0 = _mm256_srai_epi32(_mm256_add_epi32(yy0, _mm256_madd_epi16(duu0, c_bu)), 16);
        __m256i b1 = _mm256_srai_epi32(_mm256_add_epi32(yy1, _mm256_madd_epi16(duu1, c_bu)), 16);

        ktv_store_rgba16_from_i32_avx2(dst_row + x * 4, r0, r1, g0, g1, b0, b1, a16, bgra);
    }
    if (x < width) {
        ktv_yuv10_row_444_scalar(y_row, u_row, v_row, dst_row, x, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
}

KTV_TARGET_AVX2
static void ktv_gray8_row_avx2(const uint8_t *y_row, uint8_t *dst_row, int64_t width, int32_t y_off, int32_t cy) {
    const __m256i zero = _mm256_setzero_si256();
    const __m256i ones16 = _mm256_set1_epi16(1);
    const __m256i vy_off = _mm256_set1_epi16((int16_t)y_off);
    const __m256i cy_8192 = _mm256_set1_epi32(ktv_pack_i16x2(cy, 8192));
    const __m256i a_u8 = _mm256_set1_epi8((char)0xFF);
    int64_t x = 0;
    for (; x + 32 <= width; x += 32) {
        __m256i y32 = _mm256_loadu_si256((const __m256i *)(y_row + x));
        __m256i y_lo = _mm256_sub_epi16(_mm256_unpacklo_epi8(y32, zero), vy_off);
        __m256i y_hi = _mm256_sub_epi16(_mm256_unpackhi_epi8(y32, zero), vy_off);
        __m256i l0 = _mm256_srai_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(y_lo, ones16), cy_8192), 14);
        __m256i l1 = _mm256_srai_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(y_lo, ones16), cy_8192), 14);
        __m256i l2 = _mm256_srai_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(y_hi, ones16), cy_8192), 14);
        __m256i l3 = _mm256_srai_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(y_hi, ones16), cy_8192), 14);
        ktv_store_rgba32_avx2(dst_row + x * 4, l0, l1, l2, l3, l0, l1, l2, l3, l0, l1, l2, l3, a_u8, 0);
    }
    for (; x < width; x++) {
        uint8_t luma = ktv_clamp_u8((((int32_t)y_row[x] - y_off) * cy + 8192) >> 14);
        ktv_write_px4(dst_row, x * 4, luma, luma, luma, 0);
    }
}

KTV_TARGET_AVX2
static void ktv_gray10_row_avx2(const uint8_t *y_row, uint8_t *dst_row, int64_t width, int32_t y_off, int32_t cy) {
    const __m256i zero = _mm256_setzero_si256();
    const __m256i mask10 = _mm256_set1_epi16(1023);
    const __m256i vy_off = _mm256_set1_epi16((int16_t)y_off);
    const __m256i v32768 = _mm256_set1_epi32(32768);
    const __m256i c_cy_0 = _mm256_set1_epi32((int32_t)(uint16_t)cy);
    const __m256i a16 = _mm256_set1_epi16(255);
    int64_t x = 0;
    for (; x + 16 <= width; x += 16) {
        __m256i y16 = _mm256_sub_epi16(
            _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(y_row + x * 2)), mask10), vy_off);
        __m256i l0 = _mm256_srai_epi32(
            _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(y16, zero), c_cy_0), v32768), 16);
        __m256i l1 = _mm256_srai_epi32(
            _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(y16, zero), c_cy_0), v32768), 16);
        ktv_store_rgba16_from_i32_avx2(dst_row + x * 4, l0, l1, l0, l1, l0, l1, a16, 0);
    }
    for (; x < width; x++) {
        uint8_t luma = ktv_clamp_u8(((ktv_read_u10_le(y_row, x) - y_off) * cy + 32768) >> 16);
        ktv_write_px4(dst_row, x * 4, luma, luma, luma, 0);
    }
}

KTV_TARGET_AVX2
static void ktv_rgba8_to_bgra_row_avx2(const uint8_t *src_row, uint8_t *dst_row, int64_t width) {
    const __m256i shuf = _mm256_setr_epi8(
        2, 1, 0, 3, 6, 5, 4, 7, 10, 9, 8, 11, 14, 13, 12, 15,
        2, 1, 0, 3, 6, 5, 4, 7, 10, 9, 8, 11, 14, 13, 12, 15);
    int64_t x = 0;
    for (; x + 8 <= width; x += 8) {
        __m256i v = _mm256_loadu_si256((const __m256i *)(src_row + x * 4));
        _mm256_storeu_si256((__m256i *)(dst_row + x * 4), _mm256_shuffle_epi8(v, shuf));
    }
    for (; x < width; x++) {
        int64_t p = x * 4;
        dst_row[p] = src_row[p + 2];
        dst_row[p + 1] = src_row[p + 1];
        dst_row[p + 2] = src_row[p];
        dst_row[p + 3] = src_row[p + 3];
    }
}

/* SSSE3 8-bit 4:2:0 / 4:2:2 fallback (8 pixels/iter) */
KTV_TARGET_SSSE3
static void ktv_yuv8_row_subx_ssse3(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t width,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    int32_t bgra) {
    int16_t bu_lo = (int16_t)(bu >> 1);
    int16_t bu_hi = (int16_t)(bu - bu_lo);
    const __m128i zero = _mm_setzero_si128();
    const __m128i ones16 = _mm_set1_epi16(1);
    const __m128i vy_off = _mm_set1_epi16((int16_t)y_off);
    const __m128i v128 = _mm_set1_epi16(128);
    const __m128i cy_8192 = _mm_set1_epi32(ktv_pack_i16x2(cy, 8192));
    const __m128i c_0_rv = _mm_set1_epi32(ktv_pack_i16x2(0, rv));
    const __m128i c_ngugv = _mm_set1_epi32(ktv_pack_i16x2(-gu, -gv));
    const __m128i c_bu = _mm_set1_epi32(ktv_pack_i16x2(bu_lo, bu_hi));
    const __m128i a16 = _mm_set1_epi16(255);

    int64_t x = 0;
    for (; x + 8 <= width; x += 8) {
        int64_t cx = x >> 1;
        __m128i u4 = _mm_cvtsi32_si128(*(const int32_t *)(u_row + cx));
        __m128i v4 = _mm_cvtsi32_si128(*(const int32_t *)(v_row + cx));
        __m128i du = _mm_sub_epi16(_mm_unpacklo_epi8(u4, zero), v128);
        __m128i dv = _mm_sub_epi16(_mm_unpacklo_epi8(v4, zero), v128);
        __m128i duv = _mm_unpacklo_epi16(du, dv);
        __m128i duu = _mm_unpacklo_epi16(du, du);

        __m128i r_c = _mm_madd_epi16(duv, c_0_rv);
        __m128i g_c = _mm_madd_epi16(duv, c_ngugv);
        __m128i b_c = _mm_madd_epi16(duu, c_bu);

        __m128i y8 = _mm_loadl_epi64((const __m128i *)(y_row + x));
        __m128i y16 = _mm_sub_epi16(_mm_unpacklo_epi8(y8, zero), vy_off);
        __m128i yy0 = _mm_madd_epi16(_mm_unpacklo_epi16(y16, ones16), cy_8192);
        __m128i yy1 = _mm_madd_epi16(_mm_unpackhi_epi16(y16, ones16), cy_8192);

        __m128i r0 = _mm_srai_epi32(_mm_add_epi32(yy0, _mm_unpacklo_epi32(r_c, r_c)), 14);
        __m128i r1 = _mm_srai_epi32(_mm_add_epi32(yy1, _mm_unpackhi_epi32(r_c, r_c)), 14);
        __m128i g0 = _mm_srai_epi32(_mm_add_epi32(yy0, _mm_unpacklo_epi32(g_c, g_c)), 14);
        __m128i g1 = _mm_srai_epi32(_mm_add_epi32(yy1, _mm_unpackhi_epi32(g_c, g_c)), 14);
        __m128i b0 = _mm_srai_epi32(_mm_add_epi32(yy0, _mm_unpacklo_epi32(b_c, b_c)), 14);
        __m128i b1 = _mm_srai_epi32(_mm_add_epi32(yy1, _mm_unpackhi_epi32(b_c, b_c)), 14);

        __m128i c0_16 = _mm_packs_epi32(bgra ? b0 : r0, bgra ? b1 : r1);
        __m128i g_16 = _mm_packs_epi32(g0, g1);
        __m128i c2_16 = _mm_packs_epi32(bgra ? r0 : b0, bgra ? r1 : b1);

        __m128i rg_u8 = _mm_packus_epi16(_mm_unpacklo_epi16(c0_16, g_16), _mm_unpackhi_epi16(c0_16, g_16));
        __m128i ba_u8 = _mm_packus_epi16(_mm_unpacklo_epi16(c2_16, a16), _mm_unpackhi_epi16(c2_16, a16));
        _mm_storeu_si128((__m128i *)(dst_row + x * 4), _mm_unpacklo_epi16(rg_u8, ba_u8));
        _mm_storeu_si128((__m128i *)(dst_row + x * 4 + 16), _mm_unpackhi_epi16(rg_u8, ba_u8));
    }
    if (x < width) {
        ktv_yuv8_row_subx_scalar(y_row, u_row, v_row, dst_row, x, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
}

#endif /* __x86_64__ || _M_X64 */

/* =========================================================================
 * Public YUV / Gray / BGRA Entrypoints
 * ========================================================================= */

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
    int32_t bgra) {
    if (!ktv_validate_planar_bounds(y, u, v, dst, width, height, y_stride, uv_stride, dst_stride, 0, 1)) return -1;
    int32_t caps = ktv_simd_active_caps();
    int64_t pair_rows = height >> 1;
#if defined(__x86_64__) || defined(_M_X64)
    if (caps & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < pair_rows; r++) {
            int64_t r0 = r * 2;
            const uint8_t *ur = u.data + r * uv_stride;
            const uint8_t *vr = v.data + r * uv_stride;
            ktv_yuv8_2rows_subx_avx2(
                y.data + r0 * y_stride, y.data + (r0 + 1) * y_stride, ur, vr,
                dst.data + r0 * dst_stride, dst.data + (r0 + 1) * dst_stride,
                width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        if ((pair_rows * 2) < height) {
            int64_t lr = pair_rows * 2;
            ktv_yuv8_row_subx_avx2(
                y.data + lr * y_stride, u.data + pair_rows * uv_stride, v.data + pair_rows * uv_stride,
                dst.data + lr * dst_stride, width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        return 0;
    }
    if (caps & KTV_CAP_SSSE3) {
        for (int64_t r = 0; r < height; r++) {
            int64_t uv_r = r >> 1;
            ktv_yuv8_row_subx_ssse3(
                y.data + r * y_stride, u.data + uv_r * uv_stride, v.data + uv_r * uv_stride,
                dst.data + r * dst_stride, width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        return 0;
    }
#else
    (void)caps;
    (void)pair_rows;
#endif
    for (int64_t r = 0; r < height; r++) {
        int64_t uv_r = r >> 1;
        ktv_yuv8_row_subx_scalar(
            y.data + r * y_stride, u.data + uv_r * uv_stride, v.data + uv_r * uv_stride,
            dst.data + r * dst_stride, 0, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
    return 0;
}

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
    int32_t bgra) {
    if (!ktv_validate_planar_bounds(y, u, v, dst, width, height, y_stride, uv_stride, dst_stride, 1, 1)) return -1;
    int32_t caps = ktv_simd_active_caps();
#if defined(__x86_64__) || defined(_M_X64)
    if (caps & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < height; r++) {
            ktv_yuv8_row_subx_avx2(
                y.data + r * y_stride, u.data + r * uv_stride, v.data + r * uv_stride,
                dst.data + r * dst_stride, width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        return 0;
    }
    if (caps & KTV_CAP_SSSE3) {
        for (int64_t r = 0; r < height; r++) {
            ktv_yuv8_row_subx_ssse3(
                y.data + r * y_stride, u.data + r * uv_stride, v.data + r * uv_stride,
                dst.data + r * dst_stride, width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        return 0;
    }
#else
    (void)caps;
#endif
    for (int64_t r = 0; r < height; r++) {
        ktv_yuv8_row_subx_scalar(
            y.data + r * y_stride, u.data + r * uv_stride, v.data + r * uv_stride,
            dst.data + r * dst_stride, 0, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
    return 0;
}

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
    int32_t bgra) {
    if (!ktv_validate_planar_bounds(y, u, v, dst, width, height, y_stride, uv_stride, dst_stride, 2, 1)) return -1;
    int32_t caps = ktv_simd_active_caps();
#if defined(__x86_64__) || defined(_M_X64)
    if (caps & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < height; r++) {
            ktv_yuv8_row_444_avx2(
                y.data + r * y_stride, u.data + r * uv_stride, v.data + r * uv_stride,
                dst.data + r * dst_stride, width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        return 0;
    }
#else
    (void)caps;
#endif
    for (int64_t r = 0; r < height; r++) {
        ktv_yuv8_row_444_scalar(
            y.data + r * y_stride, u.data + r * uv_stride, v.data + r * uv_stride,
            dst.data + r * dst_stride, 0, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
    return 0;
}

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
    int32_t bgra) {
    if (!ktv_validate_planar_bounds(y, u, v, dst, width, height, y_stride, uv_stride, dst_stride, 0, 2)) return -1;
    int32_t caps = ktv_simd_active_caps();
    int64_t pair_rows = height >> 1;
#if defined(__x86_64__) || defined(_M_X64)
    if (caps & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < pair_rows; r++) {
            int64_t r0 = r * 2;
            const uint8_t *ur = u.data + r * uv_stride;
            const uint8_t *vr = v.data + r * uv_stride;
            ktv_yuv10_2rows_subx_avx2(
                y.data + r0 * y_stride, y.data + (r0 + 1) * y_stride, ur, vr,
                dst.data + r0 * dst_stride, dst.data + (r0 + 1) * dst_stride,
                width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        if ((pair_rows * 2) < height) {
            int64_t lr = pair_rows * 2;
            ktv_yuv10_row_subx_avx2(
                y.data + lr * y_stride, u.data + pair_rows * uv_stride, v.data + pair_rows * uv_stride,
                dst.data + lr * dst_stride, width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        return 0;
    }
#else
    (void)caps;
    (void)pair_rows;
#endif
    for (int64_t r = 0; r < height; r++) {
        int64_t uv_r = r >> 1;
        ktv_yuv10_row_subx_scalar(
            y.data + r * y_stride, u.data + uv_r * uv_stride, v.data + uv_r * uv_stride,
            dst.data + r * dst_stride, 0, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
    return 0;
}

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
    int32_t bgra) {
    if (!ktv_validate_planar_bounds(y, u, v, dst, width, height, y_stride, uv_stride, dst_stride, 1, 2)) return -1;
    int32_t caps = ktv_simd_active_caps();
#if defined(__x86_64__) || defined(_M_X64)
    if (caps & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < height; r++) {
            ktv_yuv10_row_subx_avx2(
                y.data + r * y_stride, u.data + r * uv_stride, v.data + r * uv_stride,
                dst.data + r * dst_stride, width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        return 0;
    }
#else
    (void)caps;
#endif
    for (int64_t r = 0; r < height; r++) {
        ktv_yuv10_row_subx_scalar(
            y.data + r * y_stride, u.data + r * uv_stride, v.data + r * uv_stride,
            dst.data + r * dst_stride, 0, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
    return 0;
}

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
    int32_t bgra) {
    if (!ktv_validate_planar_bounds(y, u, v, dst, width, height, y_stride, uv_stride, dst_stride, 2, 2)) return -1;
    int32_t caps = ktv_simd_active_caps();
#if defined(__x86_64__) || defined(_M_X64)
    if (caps & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < height; r++) {
            ktv_yuv10_row_444_avx2(
                y.data + r * y_stride, u.data + r * uv_stride, v.data + r * uv_stride,
                dst.data + r * dst_stride, width, y_off, cy, rv, gu, gv, bu, bgra);
        }
        return 0;
    }
#else
    (void)caps;
#endif
    for (int64_t r = 0; r < height; r++) {
        ktv_yuv10_row_444_scalar(
            y.data + r * y_stride, u.data + r * uv_stride, v.data + r * uv_stride,
            dst.data + r * dst_stride, 0, width, y_off, cy, rv, gu, gv, bu, bgra);
    }
    return 0;
}

int32_t ktv_gray8_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy) {
    ktv_bytes_ro empty = {NULL, 0};
    if (!ktv_validate_planar_bounds(y, empty, empty, dst, width, height, y_stride, 0, dst_stride, 3, 1)) return -1;
    int32_t caps = ktv_simd_active_caps();
#if defined(__x86_64__) || defined(_M_X64)
    if (caps & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < height; r++) {
            ktv_gray8_row_avx2(y.data + r * y_stride, dst.data + r * dst_stride, width, y_off, cy);
        }
        return 0;
    }
#else
    (void)caps;
#endif
    for (int64_t r = 0; r < height; r++) {
        const uint8_t *yr = y.data + r * y_stride;
        uint8_t *dr = dst.data + r * dst_stride;
        for (int64_t x = 0; x < width; x++) {
            uint8_t luma = ktv_clamp_u8((((int32_t)yr[x] - y_off) * cy + 8192) >> 14);
            ktv_write_px4(dr, x * 4, luma, luma, luma, 0);
        }
    }
    return 0;
}

int32_t ktv_gray10_to_rgba(
    ktv_bytes_ro y,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t y_stride,
    int64_t dst_stride,
    int32_t y_off,
    int32_t cy) {
    ktv_bytes_ro empty = {NULL, 0};
    if (!ktv_validate_planar_bounds(y, empty, empty, dst, width, height, y_stride, 0, dst_stride, 3, 2)) return -1;
    int32_t caps = ktv_simd_active_caps();
#if defined(__x86_64__) || defined(_M_X64)
    if (caps & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < height; r++) {
            ktv_gray10_row_avx2(y.data + r * y_stride, dst.data + r * dst_stride, width, y_off, cy);
        }
        return 0;
    }
#else
    (void)caps;
#endif
    for (int64_t r = 0; r < height; r++) {
        const uint8_t *yr = y.data + r * y_stride;
        uint8_t *dr = dst.data + r * dst_stride;
        for (int64_t x = 0; x < width; x++) {
            uint8_t luma = ktv_clamp_u8(((ktv_read_u10_le(yr, x) - y_off) * cy + 32768) >> 16);
            ktv_write_px4(dr, x * 4, luma, luma, luma, 0);
        }
    }
    return 0;
}

int32_t ktv_rgba8_to_bgra(
    ktv_bytes_ro src,
    ktv_bytes_rw dst,
    int64_t width,
    int64_t height,
    int64_t src_stride,
    int64_t dst_stride) {
    if (width <= 0 || height <= 0 || width > 16384 || height > 16384 || !src.data || !dst.data) return -1;
    int64_t row_bytes = width * 4;
    if (!ktv_plane_bounds_ok(src.len, 0, src_stride, row_bytes, height)) return -1;
    if (!ktv_plane_bounds_ok(dst.len, 0, dst_stride, row_bytes, height)) return -1;
    int32_t caps = ktv_simd_active_caps();
#if defined(__x86_64__) || defined(_M_X64)
    if (caps & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < height; r++) {
            ktv_rgba8_to_bgra_row_avx2(src.data + r * src_stride, dst.data + r * dst_stride, width);
        }
        return 0;
    }
#else
    (void)caps;
#endif
    for (int64_t r = 0; r < height; r++) {
        const uint8_t *sr = src.data + r * src_stride;
        uint8_t *dr = dst.data + r * dst_stride;
        for (int64_t x = 0; x < width; x++) {
            int64_t p = x * 4;
            dr[p] = sr[p + 2];
            dr[p + 1] = sr[p + 1];
            dr[p + 2] = sr[p];
            dr[p + 3] = sr[p + 3];
        }
    }
    return 0;
}

/* =========================================================================
 * HDR10 (PQ / HLG) + BT.2020->BT.709 + Tone Mapping + sRGB LUT AVX2+FMA
 * ========================================================================= */

static float g_ktv_pq_eotf_lut[1024];
static float g_ktv_hlg_eotf_lut[1024];
static uint32_t g_ktv_srgb_lut32[4096];

static float ktv_pq_eotf_sdr(double v) {
    if (v <= 0.0) return 0.0f;
    double vp = pow(v, 1.0 / 78.84375);
    double num = vp - 0.8359375;
    if (num <= 0.0) return 0.0f;
    double den = 18.8515625 - 18.6875 * vp;
    if (den <= 1e-12) return 0.0f;
    double lin = pow(num / den, 1.0 / 0.1593017578125);
    return (float)(lin * (10000.0 / 203.0));
}

static float ktv_hlg_eotf_sdr(double v) {
    if (v <= 0.0) return 0.0f;
    double e = 0.0;
    if (v <= 0.5) {
        e = (v * v) / 3.0;
    } else {
        const double a = 0.17883277;
        const double b = 0.28466892;
        const double c = 0.55991073;
        e = (exp((v - c) / a) + b) / 12.0;
    }
    if (e <= 0.0) return 0.0f;
    return (float)(pow(e, 1.2) * (1000.0 / 203.0));
}

static void ktv_populate_hdr_luts(void) {
    for (int i = 0; i < 1024; i++) {
        double v = (double)i / 1023.0;
        g_ktv_pq_eotf_lut[i] = ktv_pq_eotf_sdr(v);
        g_ktv_hlg_eotf_lut[i] = ktv_hlg_eotf_sdr(v);
    }
    for (int i = 0; i < 4096; i++) {
        double x = (double)i / 4095.0;
        double s = (x <= 0.0031308) ? (12.92 * x) : (1.055 * pow(x, 1.0 / 2.4) - 0.055);
        g_ktv_srgb_lut32[i] = (uint32_t)ktv_clamp_u8((int32_t)(s * 255.0 + 0.5));
    }
}

#if defined(_WIN32)
static INIT_ONCE g_ktv_hdr_lut_once = INIT_ONCE_STATIC_INIT;
static BOOL CALLBACK ktv_hdr_lut_init_cb(PINIT_ONCE once, PVOID param, PVOID *ctx) {
    (void)once;
    (void)param;
    (void)ctx;
    ktv_populate_hdr_luts();
    return TRUE;
}
#elif defined(__GNUC__) || defined(__clang__)
static volatile int g_ktv_hdr_luts_ready = 0;
#else
static int g_ktv_hdr_luts_ready = 0;
#endif

static void ktv_hdr_ensure_luts(void) {
#if defined(_WIN32)
    (void)InitOnceExecuteOnce(&g_ktv_hdr_lut_once, ktv_hdr_lut_init_cb, NULL, NULL);
#elif defined(__GNUC__) || defined(__clang__)
    if (__atomic_load_n(&g_ktv_hdr_luts_ready, __ATOMIC_ACQUIRE) == 2) return;
    int expected = 0;
    if (__atomic_compare_exchange_n(&g_ktv_hdr_luts_ready, &expected, 1, 0, __ATOMIC_ACQ_REL, __ATOMIC_ACQUIRE)) {
        ktv_populate_hdr_luts();
        __atomic_store_n(&g_ktv_hdr_luts_ready, 2, __ATOMIC_RELEASE);
        return;
    }
    while (__atomic_load_n(&g_ktv_hdr_luts_ready, __ATOMIC_ACQUIRE) != 2) {
#if defined(__x86_64__) || defined(__i386__)
        __builtin_ia32_pause();
#endif
    }
#else
    if (g_ktv_hdr_luts_ready == 2) return;
    ktv_populate_hdr_luts();
    g_ktv_hdr_luts_ready = 2;
#endif
}

static inline void ktv_hdr_tonemap_write_scalar(
    uint8_t *dst_row,
    int64_t x,
    int32_t r_i,
    int32_t g_i,
    int32_t b_i,
    const float *eotf_lut,
    int32_t use_2020,
    float inv_lw2,
    int32_t bgra) {
    float r = eotf_lut[ktv_clamp_i32(r_i, 0, 1023)];
    float g = eotf_lut[ktv_clamp_i32(g_i, 0, 1023)];
    float b = eotf_lut[ktv_clamp_i32(b_i, 0, 1023)];
    if (use_2020) {
        float r7 = 1.6604910f * r - 0.5876411f * g - 0.0728499f * b;
        float g7 = -0.1245505f * r + 1.1328999f * g - 0.0083494f * b;
        float b7 = -0.0181508f * r - 0.1005789f * g + 1.1187297f * b;
        r = r7 > 0.0f ? r7 : 0.0f;
        g = g7 > 0.0f ? g7 : 0.0f;
        b = b7 > 0.0f ? b7 : 0.0f;
    }
    float lum = 0.2126f * r + 0.7152f * g + 0.0722f * b;
    float scale = (1.0f + lum * inv_lw2) / (1.0f + lum);
    float rs = r * scale;
    float gs = g * scale;
    float bs = b * scale;
    uint8_t ru = (rs <= 0.0f) ? 0 : (rs >= 1.0f ? 255 : (uint8_t)g_ktv_srgb_lut32[(int32_t)(rs * 4095.0f + 0.5f) & 4095]);
    uint8_t gu = (gs <= 0.0f) ? 0 : (gs >= 1.0f ? 255 : (uint8_t)g_ktv_srgb_lut32[(int32_t)(gs * 4095.0f + 0.5f) & 4095]);
    uint8_t bu = (bs <= 0.0f) ? 0 : (bs >= 1.0f ? 255 : (uint8_t)g_ktv_srgb_lut32[(int32_t)(bs * 4095.0f + 0.5f) & 4095]);
    ktv_write_px4(dst_row, x * 4, ru, gu, bu, bgra);
}

static void ktv_hdr_row_scalar(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t start_x,
    int64_t width,
    int64_t cw,
    int32_t c_shift,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    const float *eotf_lut,
    float inv_lw2,
    int32_t use_2020,
    int32_t subsampling,
    int32_t is_10,
    int32_t bgra) {
    int32_t c_mid = is_10 ? 512 : 128;
    int32_t round = is_10 ? 8192 : 2048;
    int32_t shift = is_10 ? 14 : 12;
    for (int64_t x = start_x; x < width; x++) {
        int32_t y_v = is_10 ? ktv_read_u10_le(y_row, x) : (int32_t)y_row[x];
        if (subsampling == 3) {
            int32_t luma_i = ((y_v - y_off) * cy + round) >> shift;
            ktv_hdr_tonemap_write_scalar(dst_row, x, luma_i, luma_i, luma_i, eotf_lut, use_2020, inv_lw2, bgra);
            continue;
        }
        int64_t cx = x >> c_shift;
        if (cx >= cw) cx = cw - 1;
        int32_t u_v = is_10 ? ktv_read_u10_le(u_row, cx) : (int32_t)u_row[cx];
        int32_t v_v = is_10 ? ktv_read_u10_le(v_row, cx) : (int32_t)v_row[cx];
        int32_t yy = (y_v - y_off) * cy + round;
        int32_t du = u_v - c_mid;
        int32_t dv = v_v - c_mid;
        int32_t r_i = (yy + rv * dv) >> shift;
        int32_t g_i = (yy - gu * du - gv * dv) >> shift;
        int32_t b_i = (yy + bu * du) >> shift;
        ktv_hdr_tonemap_write_scalar(dst_row, x, r_i, g_i, b_i, eotf_lut, use_2020, inv_lw2, bgra);
    }
}

#if defined(__x86_64__) || defined(_M_X64)

KTV_TARGET_AVX2
static inline void ktv_hdr_tonemap_8px_avx2(
    uint8_t *dst_px,
    __m256i r_i,
    __m256i g_i,
    __m256i b_i,
    const float *eotf_lut,
    float inv_lw2,
    int32_t use_2020,
    int32_t bgra) {
    const __m256i vzero_i = _mm256_setzero_si256();
    const __m256i v1023_i = _mm256_set1_epi32(1023);
    r_i = _mm256_min_epi32(_mm256_max_epi32(r_i, vzero_i), v1023_i);
    g_i = _mm256_min_epi32(_mm256_max_epi32(g_i, vzero_i), v1023_i);
    b_i = _mm256_min_epi32(_mm256_max_epi32(b_i, vzero_i), v1023_i);

    __m256 r = _mm256_i32gather_ps(eotf_lut, r_i, 4);
    __m256 g = _mm256_i32gather_ps(eotf_lut, g_i, 4);
    __m256 b = _mm256_i32gather_ps(eotf_lut, b_i, 4);

    const __m256 vzero_f = _mm256_setzero_ps();
    if (use_2020) {
        __m256 r7 = _mm256_fmadd_ps(_mm256_set1_ps(1.6604910f), r,
                                    _mm256_fmadd_ps(_mm256_set1_ps(-0.5876411f), g,
                                                    _mm256_mul_ps(_mm256_set1_ps(-0.0728499f), b)));
        __m256 g7 = _mm256_fmadd_ps(_mm256_set1_ps(-0.1245505f), r,
                                    _mm256_fmadd_ps(_mm256_set1_ps(1.1328999f), g,
                                                    _mm256_mul_ps(_mm256_set1_ps(-0.0083494f), b)));
        __m256 b7 = _mm256_fmadd_ps(_mm256_set1_ps(-0.0181508f), r,
                                    _mm256_fmadd_ps(_mm256_set1_ps(-0.1005789f), g,
                                                    _mm256_mul_ps(_mm256_set1_ps(1.1187297f), b)));
        r = _mm256_max_ps(r7, vzero_f);
        g = _mm256_max_ps(g7, vzero_f);
        b = _mm256_max_ps(b7, vzero_f);
    }

    __m256 lum = _mm256_fmadd_ps(_mm256_set1_ps(0.2126f), r,
                                 _mm256_fmadd_ps(_mm256_set1_ps(0.7152f), g,
                                                 _mm256_mul_ps(_mm256_set1_ps(0.0722f), b)));
    const __m256 vone_f = _mm256_set1_ps(1.0f);
    __m256 num = _mm256_fmadd_ps(lum, _mm256_set1_ps(inv_lw2), vone_f);
    __m256 den = _mm256_add_ps(lum, vone_f);
    __m256 scale = _mm256_div_ps(num, den);

    __m256 rs = _mm256_min_ps(_mm256_max_ps(_mm256_mul_ps(r, scale), vzero_f), vone_f);
    __m256 gs = _mm256_min_ps(_mm256_max_ps(_mm256_mul_ps(g, scale), vzero_f), vone_f);
    __m256 bs = _mm256_min_ps(_mm256_max_ps(_mm256_mul_ps(b, scale), vzero_f), vone_f);

    const __m256 c4095 = _mm256_set1_ps(4095.0f);
    const __m256 c0_5 = _mm256_set1_ps(0.5f);
    __m256i ir = _mm256_cvttps_epi32(_mm256_fmadd_ps(rs, c4095, c0_5));
    __m256i ig = _mm256_cvttps_epi32(_mm256_fmadd_ps(gs, c4095, c0_5));
    __m256i ib = _mm256_cvttps_epi32(_mm256_fmadd_ps(bs, c4095, c0_5));

    __m256i sr = _mm256_i32gather_epi32((const int *)g_ktv_srgb_lut32, ir, 4);
    __m256i sg = _mm256_i32gather_epi32((const int *)g_ktv_srgb_lut32, ig, 4);
    __m256i sb = _mm256_i32gather_epi32((const int *)g_ktv_srgb_lut32, ib, 4);

    const __m256i valpha = _mm256_set1_epi32((int32_t)0xFF000000U);
    __m256i c0 = bgra ? sb : sr;
    __m256i c2 = bgra ? sr : sb;
    __m256i px = _mm256_or_si256(_mm256_or_si256(c0, _mm256_slli_epi32(sg, 8)),
                                 _mm256_or_si256(_mm256_slli_epi32(c2, 16), valpha));
    _mm256_storeu_si256((__m256i *)dst_px, px);
}

KTV_TARGET_AVX2
static void ktv_hdr_row_avx2(
    const uint8_t *y_row,
    const uint8_t *u_row,
    const uint8_t *v_row,
    uint8_t *dst_row,
    int64_t width,
    int64_t cw,
    int32_t c_shift,
    int32_t y_off,
    int32_t cy,
    int32_t rv,
    int32_t gu,
    int32_t gv,
    int32_t bu,
    const float *eotf_lut,
    float inv_lw2,
    int32_t use_2020,
    int32_t subsampling,
    int32_t is_10,
    int32_t bgra) {
    int32_t c_mid = is_10 ? 512 : 128;
    int32_t round = is_10 ? 8192 : 2048;
    const __m256i vy_off = _mm256_set1_epi32(y_off);
    const __m256i vcmid = _mm256_set1_epi32(c_mid);
    const __m256i vround = _mm256_set1_epi32(round);
    const __m256i vmask10 = _mm256_set1_epi32(1023);
    const __m256i vcy = _mm256_set1_epi32(cy);
    const __m256i vrv = _mm256_set1_epi32(rv);
    const __m256i vgu = _mm256_set1_epi32(gu);
    const __m256i vgv = _mm256_set1_epi32(gv);
    const __m256i vbu = _mm256_set1_epi32(bu);

    int64_t x = 0;
    for (; x + 8 <= width; x += 8) {
        __m256i yv;
        if (is_10) {
            yv = _mm256_and_si256(_mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(y_row + x * 2))), vmask10);
        } else {
            yv = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(y_row + x)));
        }
        __m256i yy = _mm256_add_epi32(_mm256_mullo_epi32(_mm256_sub_epi32(yv, vy_off), vcy), vround);

        if (subsampling == 3) {
            __m256i luma = is_10 ? _mm256_srai_epi32(yy, 14) : _mm256_srai_epi32(yy, 12);
            ktv_hdr_tonemap_8px_avx2(dst_row + x * 4, luma, luma, luma, eotf_lut, inv_lw2, use_2020, bgra);
            continue;
        }

        __m256i uv, vv;
        if (subsampling == 2) {
            if (is_10) {
                uv = _mm256_and_si256(_mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(u_row + x * 2))),
                                      vmask10);
                vv = _mm256_and_si256(_mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(v_row + x * 2))),
                                      vmask10);
            } else {
                uv = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(u_row + x)));
                vv = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(v_row + x)));
            }
        } else {
            int64_t cx = x >> 1;
            if (is_10) {
                __m128i u4 = _mm_loadl_epi64((const __m128i *)(u_row + cx * 2));
                __m128i v4 = _mm_loadl_epi64((const __m128i *)(v_row + cx * 2));
                uv = _mm256_and_si256(_mm256_cvtepu16_epi32(_mm_unpacklo_epi16(u4, u4)), vmask10);
                vv = _mm256_and_si256(_mm256_cvtepu16_epi32(_mm_unpacklo_epi16(v4, v4)), vmask10);
            } else {
                __m128i u4 = _mm_cvtsi32_si128(*(const int32_t *)(u_row + cx));
                __m128i v4 = _mm_cvtsi32_si128(*(const int32_t *)(v_row + cx));
                uv = _mm256_cvtepu8_epi32(_mm_unpacklo_epi8(u4, u4));
                vv = _mm256_cvtepu8_epi32(_mm_unpacklo_epi8(v4, v4));
            }
        }

        __m256i du = _mm256_sub_epi32(uv, vcmid);
        __m256i dv = _mm256_sub_epi32(vv, vcmid);

        __m256i r_raw = _mm256_add_epi32(yy, _mm256_mullo_epi32(vrv, dv));
        __m256i g_raw = _mm256_sub_epi32(_mm256_sub_epi32(yy, _mm256_mullo_epi32(vgu, du)),
                                         _mm256_mullo_epi32(vgv, dv));
        __m256i b_raw = _mm256_add_epi32(yy, _mm256_mullo_epi32(vbu, du));

        __m256i r_i = is_10 ? _mm256_srai_epi32(r_raw, 14) : _mm256_srai_epi32(r_raw, 12);
        __m256i g_i = is_10 ? _mm256_srai_epi32(g_raw, 14) : _mm256_srai_epi32(g_raw, 12);
        __m256i b_i = is_10 ? _mm256_srai_epi32(b_raw, 14) : _mm256_srai_epi32(b_raw, 12);

        ktv_hdr_tonemap_8px_avx2(dst_row + x * 4, r_i, g_i, b_i, eotf_lut, inv_lw2, use_2020, bgra);
    }
    if (x < width) {
        ktv_hdr_row_scalar(
            y_row, u_row, v_row, dst_row, x, width, cw, c_shift, y_off, cy, rv, gu, gv, bu,
            eotf_lut, inv_lw2, use_2020, subsampling, is_10, bgra);
    }
}

#endif /* __x86_64__ || _M_X64 */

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
    int32_t bgra) {
    int32_t pb = is_10 ? 2 : 1;
    if (subsampling < 0 || subsampling > 3) return -1;
    if (!ktv_validate_planar_bounds(y, u, v, dst, width, height, y_stride, uv_stride, dst_stride, subsampling, pb)) {
        return -1;
    }

    ktv_hdr_ensure_luts();
    int32_t is_hlg = (transfer_chars == 18) ? 1 : 0;
    const float *eotf_lut = is_hlg ? g_ktv_hlg_eotf_lut : g_ktv_pq_eotf_lut;
    float l_white = is_hlg ? (1000.0f / 203.0f) : (10000.0f / 203.0f);
    float inv_lw2 = 1.0f / (l_white * l_white);
    int64_t cw = (subsampling == 2) ? width : ((width + 1) >> 1);
    int32_t c_shift = (subsampling == 2) ? 0 : 1;
    int32_t is_420 = (subsampling == 0) ? 1 : 0;

    int32_t caps = ktv_simd_active_caps();
#if defined(__x86_64__) || defined(_M_X64)
    if ((caps & (KTV_CAP_AVX2 | KTV_CAP_FMA)) == (KTV_CAP_AVX2 | KTV_CAP_FMA)) {
        for (int64_t r = 0; r < height; r++) {
            int64_t uv_r = is_420 ? (r >> 1) : r;
            const uint8_t *ur = (subsampling == 3) ? NULL : (u.data + uv_r * uv_stride);
            const uint8_t *vr = (subsampling == 3) ? NULL : (v.data + uv_r * uv_stride);
            ktv_hdr_row_avx2(
                y.data + r * y_stride, ur, vr, dst.data + r * dst_stride, width, cw, c_shift,
                y_off, cy, rv, gu, gv, bu, eotf_lut, inv_lw2, use_2020, subsampling, is_10, bgra);
        }
        return 0;
    }
#else
    (void)caps;
#endif

    for (int64_t r = 0; r < height; r++) {
        int64_t uv_r = is_420 ? (r >> 1) : r;
        const uint8_t *ur = (subsampling == 3) ? NULL : (u.data + uv_r * uv_stride);
        const uint8_t *vr = (subsampling == 3) ? NULL : (v.data + uv_r * uv_stride);
        ktv_hdr_row_scalar(
            y.data + r * y_stride, ur, vr, dst.data + r * dst_stride, 0, width, cw, c_shift,
            y_off, cy, rv, gu, gv, bu, eotf_lut, inv_lw2, use_2020, subsampling, is_10, bgra);
    }
    return 0;
}

/* =========================================================================
 * Shared Memory / Pack Primitives
 * ========================================================================= */

#if defined(__x86_64__) || defined(_M_X64)

KTV_TARGET_AVX2
static void ktv_pack_u16_to_u8_avx2_impl(uint8_t *dst, const uint16_t *src, int64_t width) {
    const __m256i c255 = _mm256_set1_epi16(255);
    int64_t x = 0;
    for (; x + 32 <= width; x += 32) {
        __m256i v0 = _mm256_min_epu16(_mm256_loadu_si256((const __m256i *)(src + x)), c255);
        __m256i v1 = _mm256_min_epu16(_mm256_loadu_si256((const __m256i *)(src + x + 16)), c255);
        __m256i p = _mm256_packus_epi16(v0, v1);
        _mm256_storeu_si256((__m256i *)(dst + x), _mm256_permute4x64_epi64(p, 0xD8));
    }
    for (; x + 16 <= width; x += 16) {
        __m128i v0 = _mm_min_epu16(_mm_loadu_si128((const __m128i *)(src + x)), _mm_set1_epi16(255));
        __m128i v1 = _mm_min_epu16(_mm_loadu_si128((const __m128i *)(src + x + 8)), _mm_set1_epi16(255));
        _mm_storeu_si128((__m128i *)(dst + x), _mm_packus_epi16(v0, v1));
    }
    for (; x < width; x++) {
        uint16_t v = src[x];
        dst[x] = (v > 255) ? 255 : (uint8_t)v;
    }
}

KTV_TARGET_AVX2
static void ktv_copy_u10_to_u8_le_row_avx2(uint8_t *dst, const uint16_t *src, int64_t w) {
    const __m256i mask10 = _mm256_set1_epi16(0x03FF);
    int64_t x = 0;
    for (; x + 32 <= w; x += 32) {
        __m256i v0 = _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(const void *)(src + x)), mask10);
        __m256i v1 = _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(const void *)(src + x + 16)), mask10);
        _mm256_storeu_si256((__m256i *)(void *)(dst + x * 2), v0);
        _mm256_storeu_si256((__m256i *)(void *)(dst + (x + 16) * 2), v1);
    }
    for (; x + 16 <= w; x += 16) {
        __m256i v0 = _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(const void *)(src + x)), mask10);
        _mm256_storeu_si256((__m256i *)(void *)(dst + x * 2), v0);
    }
    for (; x < w; x++) {
        uint16_t v = src[x];
        dst[x * 2] = (uint8_t)(v & 0xFFu);
        dst[x * 2 + 1] = (uint8_t)((v >> 8) & 0x03u);
    }
}

#endif

void ktv_pack_u16_to_u8_avx2(ktv_bytes_rw dst, ktv_u16_ro src, int64_t width) {
    if (!dst.data || !src.data || width <= 0) return;
    if (width > dst.len) width = dst.len;
    if (width > src.len) width = src.len;
    if (width <= 0) return;
#if defined(__x86_64__) || defined(_M_X64)
    if (ktv_simd_active_caps() & KTV_CAP_AVX2) {
        ktv_pack_u16_to_u8_avx2_impl(dst.data, src.data, width);
        return;
    }
#endif
    for (int64_t x = 0; x < width; x++) {
        uint16_t v = src.data[x];
        dst.data[x] = (v > 255) ? 255 : (uint8_t)v;
    }
}

void ktv_zero_u8(ktv_bytes_rw dst) {
    if (!dst.data || dst.len <= 0) return;
    memset(dst.data, 0, (size_t)dst.len);
}

void ktv_zero_u16(ktv_u16_rw dst) {
    if (!dst.data || dst.len <= 0 || (uint64_t)dst.len > SIZE_MAX / sizeof(uint16_t)) return;
    memset(dst.data, 0, (size_t)dst.len * sizeof(uint16_t));
}

void ktv_zero_i32(ktv_i32_rw dst) {
    if (!dst.data || dst.len <= 0 || (uint64_t)dst.len > SIZE_MAX / sizeof(int32_t)) return;
    memset(dst.data, 0, (size_t)dst.len * sizeof(int32_t));
}

void ktv_copy_u8(ktv_bytes_rw dst, ktv_bytes_ro src) {
    if (!dst.data || !src.data) return;
    int64_t n = dst.len < src.len ? dst.len : src.len;
    if (n <= 0) return;
    memmove(dst.data, src.data, (size_t)n);
}

void ktv_copy_u16(ktv_u16_rw dst, ktv_u16_ro src) {
    if (!dst.data || !src.data) return;
    int64_t n = dst.len < src.len ? dst.len : src.len;
    if (n <= 0 || (uint64_t)n > SIZE_MAX / sizeof(uint16_t)) return;
    memmove(dst.data, src.data, (size_t)n * sizeof(uint16_t));
}

void ktv_copy_u10_to_u8_le_rect(
    ktv_bytes_rw dst,
    int64_t dst_stride,
    ktv_u16_ro src,
    int64_t src_off,
    int64_t src_stride,
    int64_t w,
    int64_t h) {
    if (!dst.data || !src.data || w <= 0 || h <= 0 || (dst_stride & 1) != 0) return;
    int64_t w_bytes = 0;
    if (!ktv_mul_i64_ok(w, 2, &w_bytes)) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, dst_stride, w_bytes, h)) return;
    if (!ktv_plane_bounds_ok(src.len, src_off, src_stride, w, h)) return;

    int64_t dst_span = 0, src_row_span = 0, src_elems = 0, src_span_bytes = 0, src_off_bytes = 0;
    if (!ktv_mul_i64_ok(h - 1, dst_stride, &dst_span) || !ktv_add_i64_ok(dst_span, w_bytes, &dst_span)) return;
    if (!ktv_mul_i64_ok(h - 1, src_stride, &src_row_span) || !ktv_add_i64_ok(src_row_span, w, &src_elems)) return;
    if (!ktv_mul_i64_ok(src_elems, 2, &src_span_bytes) || !ktv_mul_i64_ok(src_off, 2, &src_off_bytes)) return;
    if (dst_span <= 0 || src_span_bytes <= 0) return;
    const uintptr_t d_lo = (uintptr_t)dst.data;
    const uintptr_t s_lo = (uintptr_t)src.data + (size_t)src_off_bytes;
    if (d_lo <= s_lo) {
        if (s_lo - d_lo < (size_t)dst_span) return;
    } else {
        if (d_lo - s_lo < (size_t)src_span_bytes) return;
    }

#if defined(__x86_64__) || defined(_M_X64)
    if (ktv_simd_active_caps() & KTV_CAP_AVX2) {
        for (int64_t r = 0; r < h; r++) {
            ktv_copy_u10_to_u8_le_row_avx2(dst.data + r * dst_stride, src.data + src_off + r * src_stride, w);
        }
        return;
    }
#endif
    for (int64_t r = 0; r < h; r++) {
        uint8_t *dr = dst.data + r * dst_stride;
        const uint16_t *sr = src.data + src_off + r * src_stride;
        for (int64_t x = 0; x < w; x++) {
            uint16_t v = sr[x];
            dr[x * 2] = (uint8_t)(v & 0xFFu);
            dr[x * 2 + 1] = (uint8_t)((v >> 8) & 0x03u);
        }
    }
}

int32_t ktv_cpu_count(void) {
    int32_t n = 4;
#if defined(_WIN32)
    SYSTEM_INFO si;
    GetSystemInfo(&si);
    if (si.dwNumberOfProcessors > 0) {
        n = (si.dwNumberOfProcessors > 64) ? 64 : (int32_t)si.dwNumberOfProcessors;
    }
#elif defined(_SC_NPROCESSORS_ONLN)
    long v = sysconf(_SC_NPROCESSORS_ONLN);
    if (v > 0) {
        n = (v > 64) ? 64 : (int32_t)v;
    }
#endif
    return n < 1 ? 1 : n;
}
