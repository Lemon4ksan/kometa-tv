// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

#include "video_simd.h"
#include <string.h>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <sched.h>
#endif

#if defined(__GNUC__) || defined(__clang__)
// Quirk(Avx2PerFn): apply target("avx2") per kernel instead of -mavx2 globally so baseline x64 CPUs stay safe.
// Cost: removing emits AVX2 instructions in scalar paths and crashes older CPUs.
#define H264_TARGET_AVX2 __attribute__((target("avx2")))
#define H264_TARGET_SSE2 __attribute__((target("sse2")))
#else
#define H264_TARGET_AVX2
#define H264_TARGET_SSE2
#endif

static inline uint8_t h264_clamp_u8(int32_t v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return (uint8_t)v;
}

static inline uint8_t h264_avg2_u8(uint8_t a, uint8_t b) {
    return (uint8_t)(((int32_t)a + (int32_t)b + 1) >> 1);
}

static inline void h264_store_u16(uint8_t *p, uint16_t v) {
    memcpy(p, &v, 2);
}

static inline void h264_store_u32(uint8_t *p, uint32_t v) {
    memcpy(p, &v, 4);
}

static inline void h264_store_u64(uint8_t *p, uint64_t v) {
    memcpy(p, &v, 8);
}

static inline uint16_t h264_load_u16(const uint8_t *p) {
    uint16_t v = 0;
    memcpy(&v, p, 2);
    return v;
}

static inline uint32_t h264_load_u32(const uint8_t *p) {
    uint32_t v = 0;
    memcpy(&v, p, 4);
    return v;
}

static inline uint64_t h264_load_u64(const uint8_t *p) {
    uint64_t v = 0;
    memcpy(&v, p, 8);
    return v;
}

static inline int64_t h264_clamp_coord_add(int64_t base, int64_t delta, int64_t limit) {
    // Defense(SignedOverflow): compare base against limit - delta and -delta before addition to avoid signed i64 overflow.
    // Cost: removing triggers undefined signed overflow on extreme motion vectors.
    if (delta >= 0 && base > limit - delta) return limit - 1;
    if (delta < 0 && base < -delta) return 0;
    int64_t v = base + delta;
    if (v < 0) return 0;
    if (v >= limit) return limit - 1;
    return v;
}

static inline int32_t h264_tap6_i32(int32_t p0, int32_t p1, int32_t p2, int32_t p3, int32_t p4, int32_t p5) {
    return p0 - 5 * p1 + 20 * p2 + 20 * p3 - 5 * p4 + p5;
}

/* =========================================================================
 * 1. Luma 6-tap MC, Chroma Bilinear MC, Bi-Pred & Weighted Prediction
 * ========================================================================= */

static void h264_mc_copy_scalar(uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h) {
    if (w == 16) {
        for (int64_t r = 0; r < h; r++) {
            uint64_t lo = h264_load_u64(src + r * src_str);
            uint64_t hi = h264_load_u64(src + r * src_str + 8);
            h264_store_u64(dst + r * dst_str, lo);
            h264_store_u64(dst + r * dst_str + 8, hi);
        }
    } else if (w == 8) {
        for (int64_t r = 0; r < h; r++) {
            h264_store_u64(dst + r * dst_str, h264_load_u64(src + r * src_str));
        }
    } else if (w == 4) {
        for (int64_t r = 0; r < h; r++) {
            h264_store_u32(dst + r * dst_str, h264_load_u32(src + r * src_str));
        }
    } else if (w == 2) {
        for (int64_t r = 0; r < h; r++) {
            h264_store_u16(dst + r * dst_str, h264_load_u16(src + r * src_str));
        }
    } else {
        for (int64_t r = 0; r < h; r++) {
            memcpy(dst + r * dst_str, src + r * src_str, (size_t)w);
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
static inline void h264_mc_copy_avx2(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h) {
    if (w == 16) {
        int64_t r = 0;
        for (; r + 3 < h; r += 4) {
            if (r + 7 < h) {
                _mm_prefetch((const char *)(src + (r + 4) * src_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(src + (r + 5) * src_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(src + (r + 6) * src_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(src + (r + 7) * src_str), _MM_HINT_T0);
            }
            __m128i a0 = _mm_loadu_si128((const __m128i *)(src + (r + 0) * src_str));
            __m128i a1 = _mm_loadu_si128((const __m128i *)(src + (r + 1) * src_str));
            __m128i a2 = _mm_loadu_si128((const __m128i *)(src + (r + 2) * src_str));
            __m128i a3 = _mm_loadu_si128((const __m128i *)(src + (r + 3) * src_str));
            _mm_storeu_si128((__m128i *)(dst + (r + 0) * dst_str), a0);
            _mm_storeu_si128((__m128i *)(dst + (r + 1) * dst_str), a1);
            _mm_storeu_si128((__m128i *)(dst + (r + 2) * dst_str), a2);
            _mm_storeu_si128((__m128i *)(dst + (r + 3) * dst_str), a3);
        }
        for (; r < h; r++) {
            _mm_storeu_si128((__m128i *)(dst + r * dst_str), _mm_loadu_si128((const __m128i *)(src + r * src_str)));
        }
        return;
    }
    if (w == 8) {
        int64_t r = 0;
        for (; r + 3 < h; r += 4) {
            uint64_t v0 = h264_load_u64(src + (r + 0) * src_str);
            uint64_t v1 = h264_load_u64(src + (r + 1) * src_str);
            uint64_t v2 = h264_load_u64(src + (r + 2) * src_str);
            uint64_t v3 = h264_load_u64(src + (r + 3) * src_str);
            h264_store_u64(dst + (r + 0) * dst_str, v0);
            h264_store_u64(dst + (r + 1) * dst_str, v1);
            h264_store_u64(dst + (r + 2) * dst_str, v2);
            h264_store_u64(dst + (r + 3) * dst_str, v3);
        }
        for (; r < h; r++) {
            h264_store_u64(dst + r * dst_str, h264_load_u64(src + r * src_str));
        }
        return;
    }
    if (w == 4) {
        int64_t r = 0;
        for (; r + 3 < h; r += 4) {
            uint32_t v0 = h264_load_u32(src + (r + 0) * src_str);
            uint32_t v1 = h264_load_u32(src + (r + 1) * src_str);
            uint32_t v2 = h264_load_u32(src + (r + 2) * src_str);
            uint32_t v3 = h264_load_u32(src + (r + 3) * src_str);
            h264_store_u32(dst + (r + 0) * dst_str, v0);
            h264_store_u32(dst + (r + 1) * dst_str, v1);
            h264_store_u32(dst + (r + 2) * dst_str, v2);
            h264_store_u32(dst + (r + 3) * dst_str, v3);
        }
        for (; r < h; r++) {
            h264_store_u32(dst + r * dst_str, h264_load_u32(src + r * src_str));
        }
        return;
    }
    if (w == 2) {
        for (int64_t r = 0; r < h; r++) {
            h264_store_u16(dst + r * dst_str, h264_load_u16(src + r * src_str));
        }
        return;
    }
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst + r * dst_str, src + r * src_str, (size_t)w);
    }
}

static inline void h264_mc_copy_avg_avx2(
    uint8_t *dst, int64_t dst_str, const uint8_t *s0, int64_t s0_str, const uint8_t *s1, int64_t s1_str,
    int64_t w, int64_t h) {
    if (w == 16) {
        int64_t r = 0;
        for (; r + 3 < h; r += 4) {
            if (r + 7 < h) {
                _mm_prefetch((const char *)(s0 + (r + 4) * s0_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(s1 + (r + 4) * s1_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(s0 + (r + 5) * s0_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(s1 + (r + 5) * s1_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(s0 + (r + 6) * s0_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(s1 + (r + 6) * s1_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(s0 + (r + 7) * s0_str), _MM_HINT_T0);
                _mm_prefetch((const char *)(s1 + (r + 7) * s1_str), _MM_HINT_T0);
            }
            __m128i a0 = _mm_loadu_si128((const __m128i *)(s0 + (r + 0) * s0_str));
            __m128i b0 = _mm_loadu_si128((const __m128i *)(s1 + (r + 0) * s1_str));
            __m128i a1 = _mm_loadu_si128((const __m128i *)(s0 + (r + 1) * s0_str));
            __m128i b1 = _mm_loadu_si128((const __m128i *)(s1 + (r + 1) * s1_str));
            __m128i a2 = _mm_loadu_si128((const __m128i *)(s0 + (r + 2) * s0_str));
            __m128i b2 = _mm_loadu_si128((const __m128i *)(s1 + (r + 2) * s1_str));
            __m128i a3 = _mm_loadu_si128((const __m128i *)(s0 + (r + 3) * s0_str));
            __m128i b3 = _mm_loadu_si128((const __m128i *)(s1 + (r + 3) * s1_str));
            _mm_storeu_si128((__m128i *)(dst + (r + 0) * dst_str), _mm_avg_epu8(a0, b0));
            _mm_storeu_si128((__m128i *)(dst + (r + 1) * dst_str), _mm_avg_epu8(a1, b1));
            _mm_storeu_si128((__m128i *)(dst + (r + 2) * dst_str), _mm_avg_epu8(a2, b2));
            _mm_storeu_si128((__m128i *)(dst + (r + 3) * dst_str), _mm_avg_epu8(a3, b3));
        }
        for (; r < h; r++) {
            __m128i a = _mm_loadu_si128((const __m128i *)(s0 + r * s0_str));
            __m128i b = _mm_loadu_si128((const __m128i *)(s1 + r * s1_str));
            _mm_storeu_si128((__m128i *)(dst + r * dst_str), _mm_avg_epu8(a, b));
        }
        return;
    }
    if (w == 8) {
        int64_t r = 0;
        for (; r + 3 < h; r += 4) {
            __m128i a0 = _mm_loadl_epi64((const __m128i *)(s0 + (r + 0) * s0_str));
            __m128i b0 = _mm_loadl_epi64((const __m128i *)(s1 + (r + 0) * s1_str));
            __m128i a1 = _mm_loadl_epi64((const __m128i *)(s0 + (r + 1) * s0_str));
            __m128i b1 = _mm_loadl_epi64((const __m128i *)(s1 + (r + 1) * s1_str));
            __m128i a2 = _mm_loadl_epi64((const __m128i *)(s0 + (r + 2) * s0_str));
            __m128i b2 = _mm_loadl_epi64((const __m128i *)(s1 + (r + 2) * s1_str));
            __m128i a3 = _mm_loadl_epi64((const __m128i *)(s0 + (r + 3) * s0_str));
            __m128i b3 = _mm_loadl_epi64((const __m128i *)(s1 + (r + 3) * s1_str));
            _mm_storel_epi64((__m128i *)(dst + (r + 0) * dst_str), _mm_avg_epu8(a0, b0));
            _mm_storel_epi64((__m128i *)(dst + (r + 1) * dst_str), _mm_avg_epu8(a1, b1));
            _mm_storel_epi64((__m128i *)(dst + (r + 2) * dst_str), _mm_avg_epu8(a2, b2));
            _mm_storel_epi64((__m128i *)(dst + (r + 3) * dst_str), _mm_avg_epu8(a3, b3));
        }
        for (; r < h; r++) {
            __m128i a = _mm_loadl_epi64((const __m128i *)(s0 + r * s0_str));
            __m128i b = _mm_loadl_epi64((const __m128i *)(s1 + r * s1_str));
            _mm_storel_epi64((__m128i *)(dst + r * dst_str), _mm_avg_epu8(a, b));
        }
        return;
    }
    if (w == 4) {
        for (int64_t r = 0; r < h; r++) {
            __m128i a = _mm_cvtsi32_si128((int32_t)h264_load_u32(s0 + r * s0_str));
            __m128i b = _mm_cvtsi32_si128((int32_t)h264_load_u32(s1 + r * s1_str));
            h264_store_u32(dst + r * dst_str, (uint32_t)_mm_cvtsi128_si32(_mm_avg_epu8(a, b)));
        }
        return;
    }
    for (int64_t r = 0; r < h; r++) {
        uint16_t a = h264_load_u16(s0 + r * s0_str);
        uint16_t b = h264_load_u16(s1 + r * s1_str);
        __m128i va = _mm_cvtsi32_si128((int32_t)a);
        __m128i vb = _mm_cvtsi32_si128((int32_t)b);
        h264_store_u16(dst + r * dst_str, (uint16_t)_mm_cvtsi128_si32(_mm_avg_epu8(va, vb)));
    }
}
#endif

static void h264_mc_luma_h_scalar(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h, int64_t dx) {
    const uint8_t *s_base = src - 2;
    int64_t int_off = (dx == 1) ? 2 : 3;
    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst + r * dst_str;
        const uint8_t *s = s_base + r * src_str;
        for (int64_t c = 0; c < w; c++) {
            int32_t t = h264_tap6_i32(s[c], s[c + 1], s[c + 2], s[c + 3], s[c + 4], s[c + 5]);
            uint8_t hp = h264_clamp_u8((t + 16) >> 5);
            d[c] = (dx == 2) ? hp : h264_avg2_u8(s[c + int_off], hp);
        }
    }
}

static void h264_mc_luma_v_scalar(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h, int64_t dy) {
    const uint8_t *s_base = src - 2 * src_str;
    int64_t int_mul = (dy == 1) ? 2 : 3;
    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst + r * dst_str;
        const uint8_t *s0 = s_base + r * src_str;
        const uint8_t *s1 = s0 + src_str;
        const uint8_t *s2 = s1 + src_str;
        const uint8_t *s3 = s2 + src_str;
        const uint8_t *s4 = s3 + src_str;
        const uint8_t *s5 = s4 + src_str;
        const uint8_t *si = s0 + int_mul * src_str;
        for (int64_t c = 0; c < w; c++) {
            int32_t t = h264_tap6_i32(s0[c], s1[c], s2[c], s3[c], s4[c], s5[c]);
            uint8_t vp = h264_clamp_u8((t + 16) >> 5);
            d[c] = (dy == 2) ? vp : h264_avg2_u8(si[c], vp);
        }
    }
}

static void h264_mc_luma_2d_scalar(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h, int64_t dx, int64_t dy) {
    const uint8_t *s_base = src - 2 * src_str - 2;
    if (dx != 2 && dy != 2) {
        int64_t hr_off = (dy == 1) ? 2 : 3;
        int64_t vc_off = (dx == 1) ? 2 : 3;
        for (int64_t r = 0; r < h; r++) {
            uint8_t *d = dst + r * dst_str;
            const uint8_t *hs = s_base + (r + hr_off) * src_str;
            const uint8_t *v0 = s_base + r * src_str + vc_off;
            for (int64_t c = 0; c < w; c++) {
                uint8_t hp = h264_clamp_u8((h264_tap6_i32(hs[c], hs[c + 1], hs[c + 2], hs[c + 3], hs[c + 4], hs[c + 5]) + 16) >> 5);
                uint8_t vp = h264_clamp_u8((h264_tap6_i32(v0[c], v0[c + src_str], v0[c + 2 * src_str],
                                                         v0[c + 3 * src_str], v0[c + 4 * src_str], v0[c + 5 * src_str]) + 16) >> 5);
                d[c] = h264_avg2_u8(hp, vp);
            }
        }
        return;
    }

    int32_t h_raw[21][16];
    for (int64_t rr = 0; rr < h + 5; rr++) {
        const uint8_t *s = s_base + rr * src_str;
        for (int64_t c = 0; c < w; c++) {
            h_raw[rr][c] = h264_tap6_i32(s[c], s[c + 1], s[c + 2], s[c + 3], s[c + 4], s[c + 5]);
        }
    }
    int64_t vc_off = (dx == 1) ? 2 : 3;
    int64_t hr_idx = (dy == 1) ? 2 : 3;
    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst + r * dst_str;
        const uint8_t *v0 = s_base + r * src_str + vc_off;
        for (int64_t c = 0; c < w; c++) {
            int32_t j = h264_tap6_i32(h_raw[r][c], h_raw[r + 1][c], h_raw[r + 2][c],
                                      h_raw[r + 3][c], h_raw[r + 4][c], h_raw[r + 5][c]);
            uint8_t jp = h264_clamp_u8((j + 512) >> 10);
            if (dx == 2 && dy == 2) {
                d[c] = jp;
            } else if (dy == 2) {
                uint8_t vp = h264_clamp_u8((h264_tap6_i32(v0[c], v0[c + src_str], v0[c + 2 * src_str],
                                                         v0[c + 3 * src_str], v0[c + 4 * src_str], v0[c + 5 * src_str]) + 16) >> 5);
                d[c] = h264_avg2_u8(jp, vp);
            } else {
                uint8_t hp = h264_clamp_u8((h_raw[r + hr_idx][c] + 16) >> 5);
                d[c] = h264_avg2_u8(jp, hp);
            }
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static inline __m256i h264_load_u8_to_i16_avx2(const uint8_t *p, int64_t w) {
    __m128i v;
    if (w == 16) {
        v = _mm_loadu_si128((const __m128i *)p);
    } else if (w == 8) {
        v = _mm_loadl_epi64((const __m128i *)p);
    } else {
        uint32_t x = 0;
        memcpy(&x, p, 4);
        v = _mm_cvtsi32_si128((int32_t)x);
    }
    return _mm256_cvtepu8_epi16(v);
}

H264_TARGET_AVX2 static inline __m128i h264_load_u8_vec128(const uint8_t *p, int64_t w) {
    if (w == 16) return _mm_loadu_si128((const __m128i *)p);
    if (w == 8) return _mm_loadl_epi64((const __m128i *)p);
    uint32_t x = 0;
    memcpy(&x, p, 4);
    return _mm_cvtsi32_si128((int32_t)x);
}

H264_TARGET_AVX2 static inline void h264_store_u8_vec128(uint8_t *p, __m128i v, int64_t w) {
    if (w == 16) {
        _mm_storeu_si128((__m128i *)p, v);
    } else if (w == 8) {
        _mm_storel_epi64((__m128i *)p, v);
    } else {
        uint32_t x = (uint32_t)_mm_cvtsi128_si32(v);
        memcpy(p, &x, 4);
    }
}

H264_TARGET_AVX2 static inline __m128i h264_pack_i16_to_u8_avx2(__m256i x) {
    __m128i lo = _mm256_castsi256_si128(x);
    __m128i hi = _mm256_extracti128_si256(x, 1);
    return _mm_packus_epi16(lo, hi);
}

H264_TARGET_AVX2 static inline __m256i h264_tap6_i16_avx2(
    __m256i p0, __m256i p1, __m256i p2, __m256i p3, __m256i p4, __m256i p5) {
    __m256i c5 = _mm256_set1_epi16(5);
    __m256i c20 = _mm256_set1_epi16(20);
    __m256i s05 = _mm256_add_epi16(p0, p5);
    __m256i s14 = _mm256_mullo_epi16(_mm256_add_epi16(p1, p4), c5);
    __m256i s23 = _mm256_mullo_epi16(_mm256_add_epi16(p2, p3), c20);
    return _mm256_sub_epi16(_mm256_add_epi16(s05, s23), s14);
}

H264_TARGET_AVX2 static void h264_mc_luma_h_avx2(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h, int64_t dx) {
    const uint8_t *s_base = src - 2;
    int64_t int_off = (dx == 1) ? 2 : 3;
    __m256i rnd = _mm256_set1_epi16(16);
    for (int64_t r = 0; r < h; r++) {
        const uint8_t *s = s_base + r * src_str;
        __m256i p0 = h264_load_u8_to_i16_avx2(s, w);
        __m256i p1 = h264_load_u8_to_i16_avx2(s + 1, w);
        __m256i p2 = h264_load_u8_to_i16_avx2(s + 2, w);
        __m256i p3 = h264_load_u8_to_i16_avx2(s + 3, w);
        __m256i p4 = h264_load_u8_to_i16_avx2(s + 4, w);
        __m256i p5 = h264_load_u8_to_i16_avx2(s + 5, w);
        __m256i t = _mm256_srai_epi16(_mm256_add_epi16(h264_tap6_i16_avx2(p0, p1, p2, p3, p4, p5), rnd), 5);
        __m128i hp = h264_pack_i16_to_u8_avx2(t);
        if (dx != 2) {
            __m128i ip = h264_load_u8_vec128(s + int_off, w);
            hp = _mm_avg_epu8(hp, ip);
        }
        h264_store_u8_vec128(dst + r * dst_str, hp, w);
    }
}

H264_TARGET_AVX2 static void h264_mc_luma_v_avx2(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h, int64_t dy) {
    const uint8_t *s_base = src - 2 * src_str;
    int64_t int_mul = (dy == 1) ? 2 : 3;
    __m256i rnd = _mm256_set1_epi16(16);
    for (int64_t r = 0; r < h; r++) {
        const uint8_t *s0 = s_base + r * src_str;
        __m256i p0 = h264_load_u8_to_i16_avx2(s0, w);
        __m256i p1 = h264_load_u8_to_i16_avx2(s0 + src_str, w);
        __m256i p2 = h264_load_u8_to_i16_avx2(s0 + 2 * src_str, w);
        __m256i p3 = h264_load_u8_to_i16_avx2(s0 + 3 * src_str, w);
        __m256i p4 = h264_load_u8_to_i16_avx2(s0 + 4 * src_str, w);
        __m256i p5 = h264_load_u8_to_i16_avx2(s0 + 5 * src_str, w);
        __m256i t = _mm256_srai_epi16(_mm256_add_epi16(h264_tap6_i16_avx2(p0, p1, p2, p3, p4, p5), rnd), 5);
        __m128i vp = h264_pack_i16_to_u8_avx2(t);
        if (dy != 2) {
            __m128i ip = h264_load_u8_vec128(s0 + int_mul * src_str, w);
            vp = _mm_avg_epu8(vp, ip);
        }
        h264_store_u8_vec128(dst + r * dst_str, vp, w);
    }
}

H264_TARGET_AVX2 static void h264_mc_luma_2d_avx2(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h, int64_t dx, int64_t dy) {
    const uint8_t *s_base = src - 2 * src_str - 2;
    __m256i rnd16 = _mm256_set1_epi16(16);
    if (dx != 2 && dy != 2) {
        int64_t hr_off = (dy == 1) ? 2 : 3;
        int64_t vc_off = (dx == 1) ? 2 : 3;
        for (int64_t r = 0; r < h; r++) {
            const uint8_t *hs = s_base + (r + hr_off) * src_str;
            __m256i hp0 = h264_load_u8_to_i16_avx2(hs, w);
            __m256i hp1 = h264_load_u8_to_i16_avx2(hs + 1, w);
            __m256i hp2 = h264_load_u8_to_i16_avx2(hs + 2, w);
            __m256i hp3 = h264_load_u8_to_i16_avx2(hs + 3, w);
            __m256i hp4 = h264_load_u8_to_i16_avx2(hs + 4, w);
            __m256i hp5 = h264_load_u8_to_i16_avx2(hs + 5, w);
            __m128i hp = h264_pack_i16_to_u8_avx2(
                _mm256_srai_epi16(_mm256_add_epi16(h264_tap6_i16_avx2(hp0, hp1, hp2, hp3, hp4, hp5), rnd16), 5));

            const uint8_t *v0 = s_base + r * src_str + vc_off;
            __m256i vp0 = h264_load_u8_to_i16_avx2(v0, w);
            __m256i vp1 = h264_load_u8_to_i16_avx2(v0 + src_str, w);
            __m256i vp2 = h264_load_u8_to_i16_avx2(v0 + 2 * src_str, w);
            __m256i vp3 = h264_load_u8_to_i16_avx2(v0 + 3 * src_str, w);
            __m256i vp4 = h264_load_u8_to_i16_avx2(v0 + 4 * src_str, w);
            __m256i vp5 = h264_load_u8_to_i16_avx2(v0 + 5 * src_str, w);
            __m128i vp = h264_pack_i16_to_u8_avx2(
                _mm256_srai_epi16(_mm256_add_epi16(h264_tap6_i16_avx2(vp0, vp1, vp2, vp3, vp4, vp5), rnd16), 5));

            h264_store_u8_vec128(dst + r * dst_str, _mm_avg_epu8(hp, vp), w);
        }
        return;
    }

    int16_t h_raw[21][16];
    for (int64_t rr = 0; rr < h + 5; rr++) {
        const uint8_t *s = s_base + rr * src_str;
        __m256i p0 = h264_load_u8_to_i16_avx2(s, w);
        __m256i p1 = h264_load_u8_to_i16_avx2(s + 1, w);
        __m256i p2 = h264_load_u8_to_i16_avx2(s + 2, w);
        __m256i p3 = h264_load_u8_to_i16_avx2(s + 3, w);
        __m256i p4 = h264_load_u8_to_i16_avx2(s + 4, w);
        __m256i p5 = h264_load_u8_to_i16_avx2(s + 5, w);
        _mm256_storeu_si256((__m256i *)h_raw[rr], h264_tap6_i16_avx2(p0, p1, p2, p3, p4, p5));
    }

    __m256i c5_32 = _mm256_set1_epi32(5);
    __m256i c20_32 = _mm256_set1_epi32(20);
    __m256i rnd512 = _mm256_set1_epi32(512);
    int64_t vc_off = (dx == 1) ? 2 : 3;
    int64_t hr_idx = (dy == 1) ? 2 : 3;
    for (int64_t r = 0; r < h; r++) {
        int32_t j_cols = (w == 16) ? 16 : 8;
        int16_t j16[16] = {0};
        for (int64_t c = 0; c < j_cols; c += 8) {
            __m256i h0 = _mm256_cvtepi16_epi32(_mm_loadu_si128((const __m128i *)(h_raw[r] + c)));
            __m256i h1 = _mm256_cvtepi16_epi32(_mm_loadu_si128((const __m128i *)(h_raw[r + 1] + c)));
            __m256i h2 = _mm256_cvtepi16_epi32(_mm_loadu_si128((const __m128i *)(h_raw[r + 2] + c)));
            __m256i h3 = _mm256_cvtepi16_epi32(_mm_loadu_si128((const __m128i *)(h_raw[r + 3] + c)));
            __m256i h4 = _mm256_cvtepi16_epi32(_mm_loadu_si128((const __m128i *)(h_raw[r + 4] + c)));
            __m256i h5 = _mm256_cvtepi16_epi32(_mm_loadu_si128((const __m128i *)(h_raw[r + 5] + c)));
            __m256i s05 = _mm256_add_epi32(h0, h5);
            __m256i s14 = _mm256_mullo_epi32(_mm256_add_epi32(h1, h4), c5_32);
            __m256i s23 = _mm256_mullo_epi32(_mm256_add_epi32(h2, h3), c20_32);
            __m256i sum = _mm256_add_epi32(_mm256_sub_epi32(_mm256_add_epi32(s05, s23), s14), rnd512);
            __m256i sh = _mm256_srai_epi32(sum, 10);
            __m128i lo = _mm256_castsi256_si128(sh);
            __m128i hi = _mm256_extracti128_si256(sh, 1);
            _mm_storeu_si128((__m128i *)(j16 + c), _mm_packs_epi32(lo, hi));
        }
        __m128i jp = _mm_packus_epi16(_mm_loadu_si128((const __m128i *)j16), _mm_loadu_si128((const __m128i *)(j16 + 8)));
        if (dx == 2 && dy == 2) {
            h264_store_u8_vec128(dst + r * dst_str, jp, w);
        } else if (dy == 2) {
            const uint8_t *v0 = s_base + r * src_str + vc_off;
            __m256i vp0 = h264_load_u8_to_i16_avx2(v0, w);
            __m256i vp1 = h264_load_u8_to_i16_avx2(v0 + src_str, w);
            __m256i vp2 = h264_load_u8_to_i16_avx2(v0 + 2 * src_str, w);
            __m256i vp3 = h264_load_u8_to_i16_avx2(v0 + 3 * src_str, w);
            __m256i vp4 = h264_load_u8_to_i16_avx2(v0 + 4 * src_str, w);
            __m256i vp5 = h264_load_u8_to_i16_avx2(v0 + 5 * src_str, w);
            __m128i vp = h264_pack_i16_to_u8_avx2(
                _mm256_srai_epi16(_mm256_add_epi16(h264_tap6_i16_avx2(vp0, vp1, vp2, vp3, vp4, vp5), rnd16), 5));
            h264_store_u8_vec128(dst + r * dst_str, _mm_avg_epu8(jp, vp), w);
        } else {
            __m256i hr = _mm256_loadu_si256((const __m256i *)h_raw[r + hr_idx]);
            __m128i hp = h264_pack_i16_to_u8_avx2(_mm256_srai_epi16(_mm256_add_epi16(hr, rnd16), 5));
            h264_store_u8_vec128(dst + r * dst_str, _mm_avg_epu8(jp, hp), w);
        }
    }
}
#endif

static inline void h264_mc_luma_exec(
    uint8_t *d, int64_t dst_str,
    const uint8_t *ref_data, int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int64_t dx, int64_t dy, int64_t w, int64_t h, int use_avx2) {
    uint8_t patch[21 * 21];
    const uint8_t *src = NULL;
    int64_t s_str = 0;
    int64_t pad_l = (dx != 0) ? 2 : 0;
    int64_t pad_r = (dx != 0) ? 3 : 0;
    int64_t pad_t = (dy != 0) ? 2 : 0;
    int64_t pad_b = (dy != 0) ? 3 : 0;

    if (ix >= pad_l && iy >= pad_t && w + pad_r <= ref_w - ix && h + pad_b <= ref_h - iy) {
        src = ref_data + iy * ref_str + ix;
        s_str = ref_str;
    } else {
        int64_t pw = w + 5;
        int64_t ph = h + 5;
        for (int64_t pr = 0; pr < ph; pr++) {
            int64_t sy = h264_clamp_coord_add(iy, pr - 2, ref_h);
            const uint8_t *srow = ref_data + sy * ref_str;
            uint8_t *prow = patch + pr * pw;
            for (int64_t pc = 0; pc < pw; pc++) {
                prow[pc] = srow[h264_clamp_coord_add(ix, pc - 2, ref_w)];
            }
        }
        src = patch + 2 * pw + 2;
        s_str = pw;
    }

    if (dx == 0 && dy == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if ((w == 16 || w == 8 || w == 4) && use_avx2) {
            h264_mc_copy_avx2(d, dst_str, src, s_str, w, h);
            return;
        }
#else
        (void)use_avx2;
#endif
        h264_mc_copy_scalar(d, dst_str, src, s_str, w, h);
        return;
    }

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((w == 4 || w == 8 || w == 16) && use_avx2) {
        if (dy == 0) {
            h264_mc_luma_h_avx2(d, dst_str, src, s_str, w, h, dx);
        } else if (dx == 0) {
            h264_mc_luma_v_avx2(d, dst_str, src, s_str, w, h, dy);
        } else {
            h264_mc_luma_2d_avx2(d, dst_str, src, s_str, w, h, dx, dy);
        }
        return;
    }
#endif

    if (dy == 0) {
        h264_mc_luma_h_scalar(d, dst_str, src, s_str, w, h, dx);
    } else if (dx == 0) {
        h264_mc_luma_v_scalar(d, dst_str, src, s_str, w, h, dy);
    } else {
        h264_mc_luma_2d_scalar(d, dst_str, src, s_str, w, h, dx, dy);
    }
}

void ktv_h264_mc_luma(
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_str,
    ktv_bytes_ro ref_plane, int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int64_t dx, int64_t dy, int64_t w, int64_t h) {
    if (!dst.data || !ref_plane.data) return;
    if (w < 4 || w > 16 || h < 4 || h > 16 || dx < 0 || dx > 3 || dy < 0 || dy > 3) return;
    // Defense(PlaneBounds): require non-null planes, valid block sizes, and ktv_plane_bounds_ok before SIMD or scalar MC.
    // Cost: removing allows out-of-bounds memory loads or writes inside AVX2 kernels.
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_str, w, h)) return;
    if (!ktv_plane_bounds_ok(ref_plane.len, 0, ref_str, ref_w, ref_h)) return;
    int use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0;
    h264_mc_luma_exec(dst.data + dst_off, dst_str, ref_plane.data, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h, use_avx2);
}

static void h264_mc_chroma_inbounds_scalar(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h, int32_t dx, int32_t dy) {
    if (dx == 0 && dy == 0) {
        h264_mc_copy_scalar(dst, dst_str, src, src_str, w, h);
    } else if (dy == 0) {
        int32_t w0 = 8 - dx;
        for (int64_t r = 0; r < h; r++) {
            uint8_t *d = dst + r * dst_str;
            const uint8_t *s = src + r * src_str;
            for (int64_t c = 0; c < w; c++) {
                d[c] = (uint8_t)((w0 * s[c] + dx * s[c + 1] + 4) >> 3);
            }
        }
    } else if (dx == 0) {
        int32_t w0 = 8 - dy;
        for (int64_t r = 0; r < h; r++) {
            uint8_t *d = dst + r * dst_str;
            const uint8_t *s0 = src + r * src_str;
            const uint8_t *s1 = s0 + src_str;
            for (int64_t c = 0; c < w; c++) {
                d[c] = (uint8_t)((w0 * s0[c] + dy * s1[c] + 4) >> 3);
            }
        }
    } else {
        int32_t w00 = (8 - dx) * (8 - dy);
        int32_t w10 = dx * (8 - dy);
        int32_t w01 = (8 - dx) * dy;
        int32_t w11 = dx * dy;
        for (int64_t r = 0; r < h; r++) {
            uint8_t *d = dst + r * dst_str;
            const uint8_t *s0 = src + r * src_str;
            const uint8_t *s1 = s0 + src_str;
            for (int64_t c = 0; c < w; c++) {
                d[c] = (uint8_t)((w00 * s0[c] + w10 * s0[c + 1] + w01 * s1[c] + w11 * s1[c + 1] + 32) >> 6);
            }
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static inline __m128i h264_chroma_load_pair_1d(const uint8_t *s, int64_t w) {
    if (w == 8) {
        __m128i a0 = _mm_loadl_epi64((const __m128i *)s);
        __m128i a1 = _mm_loadl_epi64((const __m128i *)(s + 1));
        return _mm_unpacklo_epi8(a0, a1);
    }
    uint32_t x0 = 0, x1 = 0;
    memcpy(&x0, s, 4);
    memcpy(&x1, s + 1, 4);
    return _mm_unpacklo_epi8(_mm_cvtsi32_si128((int32_t)x0), _mm_cvtsi32_si128((int32_t)x1));
}

H264_TARGET_AVX2 static void h264_mc_chroma_inbounds_avx2(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h, int32_t dx, int32_t dy) {
    if (dy == 0) {
        int16_t wpack = (int16_t)((8 - dx) | (dx << 8));
        __m256i vw = _mm256_set1_epi16(wpack);
        __m256i vrnd = _mm256_set1_epi16(4);
        int64_t r = 0;
        for (; r + 1 < h; r += 2) {
            __m128i lo = h264_chroma_load_pair_1d(src + r * src_str, w);
            __m128i hi = h264_chroma_load_pair_1d(src + (r + 1) * src_str, w);
            __m256i p = _mm256_inserti128_si256(_mm256_castsi128_si256(lo), hi, 1);
            __m256i sum = _mm256_srai_epi16(_mm256_add_epi16(_mm256_maddubs_epi16(p, vw), vrnd), 3);
            __m128i out = _mm_packus_epi16(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1));
            if (w == 8) {
                _mm_storel_epi64((__m128i *)(dst + r * dst_str), out);
                _mm_storel_epi64((__m128i *)(dst + (r + 1) * dst_str), _mm_srli_si128(out, 8));
            } else {
                uint32_t o0 = (uint32_t)_mm_cvtsi128_si32(out);
                uint32_t o1 = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(out, 8));
                memcpy(dst + r * dst_str, &o0, 4);
                memcpy(dst + (r + 1) * dst_str, &o1, 4);
            }
        }
        if (r < h) {
            __m128i lo = h264_chroma_load_pair_1d(src + r * src_str, w);
            __m128i sum = _mm_srai_epi16(_mm_add_epi16(_mm_maddubs_epi16(lo, _mm256_castsi256_si128(vw)),
                                                       _mm256_castsi256_si128(vrnd)), 3);
            __m128i out = _mm_packus_epi16(sum, sum);
            if (w == 8) {
                _mm_storel_epi64((__m128i *)(dst + r * dst_str), out);
            } else {
                uint32_t o0 = (uint32_t)_mm_cvtsi128_si32(out);
                memcpy(dst + r * dst_str, &o0, 4);
            }
        }
        return;
    }
    if (dx == 0) {
        int16_t wpack = (int16_t)((8 - dy) | (dy << 8));
        __m256i vw = _mm256_set1_epi16(wpack);
        __m256i vrnd = _mm256_set1_epi16(4);
        int64_t r = 0;
        for (; r + 1 < h; r += 2) {
            const uint8_t *s0 = src + r * src_str;
            const uint8_t *s1 = s0 + src_str;
            const uint8_t *s2 = s1 + src_str;
            __m128i lo, hi;
            if (w == 8) {
                __m128i v0 = _mm_loadl_epi64((const __m128i *)s0);
                __m128i v1 = _mm_loadl_epi64((const __m128i *)s1);
                __m128i v2 = _mm_loadl_epi64((const __m128i *)s2);
                lo = _mm_unpacklo_epi8(v0, v1);
                hi = _mm_unpacklo_epi8(v1, v2);
            } else {
                uint32_t x0 = 0, x1 = 0, x2 = 0;
                memcpy(&x0, s0, 4);
                memcpy(&x1, s1, 4);
                memcpy(&x2, s2, 4);
                __m128i v0 = _mm_cvtsi32_si128((int32_t)x0);
                __m128i v1 = _mm_cvtsi32_si128((int32_t)x1);
                __m128i v2 = _mm_cvtsi32_si128((int32_t)x2);
                lo = _mm_unpacklo_epi8(v0, v1);
                hi = _mm_unpacklo_epi8(v1, v2);
            }
            __m256i p = _mm256_inserti128_si256(_mm256_castsi128_si256(lo), hi, 1);
            __m256i sum = _mm256_srai_epi16(_mm256_add_epi16(_mm256_maddubs_epi16(p, vw), vrnd), 3);
            __m128i out = _mm_packus_epi16(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1));
            if (w == 8) {
                _mm_storel_epi64((__m128i *)(dst + r * dst_str), out);
                _mm_storel_epi64((__m128i *)(dst + (r + 1) * dst_str), _mm_srli_si128(out, 8));
            } else {
                uint32_t o0 = (uint32_t)_mm_cvtsi128_si32(out);
                uint32_t o1 = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(out, 8));
                memcpy(dst + r * dst_str, &o0, 4);
                memcpy(dst + (r + 1) * dst_str, &o1, 4);
            }
        }
        if (r < h) {
            const uint8_t *s0 = src + r * src_str;
            const uint8_t *s1 = s0 + src_str;
            __m128i lo;
            if (w == 8) {
                lo = _mm_unpacklo_epi8(_mm_loadl_epi64((const __m128i *)s0), _mm_loadl_epi64((const __m128i *)s1));
            } else {
                uint32_t x0 = 0, x1 = 0;
                memcpy(&x0, s0, 4);
                memcpy(&x1, s1, 4);
                lo = _mm_unpacklo_epi8(_mm_cvtsi32_si128((int32_t)x0), _mm_cvtsi32_si128((int32_t)x1));
            }
            __m128i sum = _mm_srai_epi16(_mm_add_epi16(_mm_maddubs_epi16(lo, _mm256_castsi256_si128(vw)),
                                                       _mm256_castsi256_si128(vrnd)), 3);
            __m128i out = _mm_packus_epi16(sum, sum);
            if (w == 8) {
                _mm_storel_epi64((__m128i *)(dst + r * dst_str), out);
            } else {
                uint32_t o0 = (uint32_t)_mm_cvtsi128_si32(out);
                memcpy(dst + r * dst_str, &o0, 4);
            }
        }
        return;
    }

    int32_t w00 = (8 - dx) * (8 - dy);
    int32_t w10 = dx * (8 - dy);
    int32_t w01 = (8 - dx) * dy;
    int32_t w11 = dx * dy;
    __m256i vw0 = _mm256_set1_epi16((int16_t)(w00 | (w10 << 8)));
    __m256i vw1 = _mm256_set1_epi16((int16_t)(w01 | (w11 << 8)));
    __m256i vrnd = _mm256_set1_epi16(32);

    int64_t r = 0;
    for (; r + 1 < h; r += 2) {
        const uint8_t *s0 = src + r * src_str;
        const uint8_t *s1 = s0 + src_str;
        const uint8_t *s2 = s1 + src_str;
        __m128i p0 = h264_chroma_load_pair_1d(s0, w);
        __m128i p1 = h264_chroma_load_pair_1d(s1, w);
        __m128i p2 = h264_chroma_load_pair_1d(s2, w);
        __m256i top = _mm256_inserti128_si256(_mm256_castsi128_si256(p0), p1, 1);
        __m256i bot = _mm256_inserti128_si256(_mm256_castsi128_si256(p1), p2, 1);
        __m256i sum = _mm256_add_epi16(_mm256_maddubs_epi16(top, vw0), _mm256_maddubs_epi16(bot, vw1));
        sum = _mm256_srai_epi16(_mm256_add_epi16(sum, vrnd), 6);
        __m128i out = _mm_packus_epi16(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1));
        if (w == 8) {
            _mm_storel_epi64((__m128i *)(dst + r * dst_str), out);
            _mm_storel_epi64((__m128i *)(dst + (r + 1) * dst_str), _mm_srli_si128(out, 8));
        } else {
            uint32_t o0 = (uint32_t)_mm_cvtsi128_si32(out);
            uint32_t o1 = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(out, 8));
            memcpy(dst + r * dst_str, &o0, 4);
            memcpy(dst + (r + 1) * dst_str, &o1, 4);
        }
    }
    if (r < h) {
        const uint8_t *s0 = src + r * src_str;
        const uint8_t *s1 = s0 + src_str;
        __m128i p0 = h264_chroma_load_pair_1d(s0, w);
        __m128i p1 = h264_chroma_load_pair_1d(s1, w);
        __m128i sum = _mm_add_epi16(_mm_maddubs_epi16(p0, _mm256_castsi256_si128(vw0)),
                                    _mm_maddubs_epi16(p1, _mm256_castsi256_si128(vw1)));
        sum = _mm_srai_epi16(_mm_add_epi16(sum, _mm256_castsi256_si128(vrnd)), 6);
        __m128i out = _mm_packus_epi16(sum, sum);
        if (w == 8) {
            _mm_storel_epi64((__m128i *)(dst + r * dst_str), out);
        } else {
            uint32_t o0 = (uint32_t)_mm_cvtsi128_si32(out);
            memcpy(dst + r * dst_str, &o0, 4);
        }
    }
}

H264_TARGET_SSE2 static void h264_mc_chroma_inbounds_sse2(
    uint8_t *dst, int64_t dst_str, const uint8_t *src, int64_t src_str, int64_t w, int64_t h, int32_t dx, int32_t dy) {
    __m128i zero = _mm_setzero_si128();
    __m128i vw00 = _mm_set1_epi16((int16_t)((8 - dx) * (8 - dy)));
    __m128i vw10 = _mm_set1_epi16((int16_t)(dx * (8 - dy)));
    __m128i vw01 = _mm_set1_epi16((int16_t)((8 - dx) * dy));
    __m128i vw11 = _mm_set1_epi16((int16_t)(dx * dy));
    __m128i vrnd = _mm_set1_epi16(32);

    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst + r * dst_str;
        const uint8_t *s0 = src + r * src_str;
        const uint8_t *s1 = s0 + src_str;
        __m128i a0, a1, b0, b1;
        if (w == 8) {
            a0 = _mm_unpacklo_epi8(_mm_loadl_epi64((const __m128i *)s0), zero);
            a1 = _mm_unpacklo_epi8(_mm_loadl_epi64((const __m128i *)(s0 + 1)), zero);
            b0 = _mm_unpacklo_epi8(_mm_loadl_epi64((const __m128i *)s1), zero);
            b1 = _mm_unpacklo_epi8(_mm_loadl_epi64((const __m128i *)(s1 + 1)), zero);
        } else {
            uint32_t x00 = 0, x01 = 0, x10 = 0, x11 = 0;
            memcpy(&x00, s0, 4);
            memcpy(&x01, s0 + 1, 4);
            memcpy(&x10, s1, 4);
            memcpy(&x11, s1 + 1, 4);
            a0 = _mm_unpacklo_epi8(_mm_cvtsi32_si128((int32_t)x00), zero);
            a1 = _mm_unpacklo_epi8(_mm_cvtsi32_si128((int32_t)x01), zero);
            b0 = _mm_unpacklo_epi8(_mm_cvtsi32_si128((int32_t)x10), zero);
            b1 = _mm_unpacklo_epi8(_mm_cvtsi32_si128((int32_t)x11), zero);
        }
        __m128i sum = _mm_add_epi16(_mm_mullo_epi16(a0, vw00), _mm_mullo_epi16(a1, vw10));
        sum = _mm_add_epi16(sum, _mm_mullo_epi16(b0, vw01));
        sum = _mm_add_epi16(sum, _mm_mullo_epi16(b1, vw11));
        sum = _mm_srai_epi16(_mm_add_epi16(sum, vrnd), 6);
        __m128i out = _mm_packus_epi16(sum, zero);
        if (w == 8) {
            _mm_storel_epi64((__m128i *)d, out);
        } else {
            uint32_t xo = (uint32_t)_mm_cvtsi128_si32(out);
            memcpy(d, &xo, 4);
        }
    }
}
#endif

void ktv_h264_mc_chroma(
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_str,
    ktv_bytes_ro ref_plane, int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int32_t dx, int32_t dy, int64_t w, int64_t h) {
    if (!dst.data || !ref_plane.data) return;
    if (w < 1 || w > 8 || h < 1 || h > 8 || dx < 0 || dx > 7 || dy < 0 || dy > 7) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_str, w, h)) return;
    if (!ktv_plane_bounds_ok(ref_plane.len, 0, ref_str, ref_w, ref_h)) return;

    int64_t pad_x = (dx != 0) ? 1 : 0;
    int64_t pad_y = (dy != 0) ? 1 : 0;
    if (ix >= 0 && iy >= 0 && w + pad_x <= ref_w - ix && h + pad_y <= ref_h - iy) {
        uint8_t *d = dst.data + dst_off;
        const uint8_t *s = ref_plane.data + iy * ref_str + ix;
        if (dx == 0 && dy == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
            if ((w == 8 || w == 4 || w == 2) && (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
                h264_mc_copy_avx2(d, dst_str, s, ref_str, w, h);
                return;
            }
#endif
            h264_mc_copy_scalar(d, dst_str, s, ref_str, w, h);
            return;
        }
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        int32_t _ac = (w == 4 || w == 8) ? ktv_simd_active_caps() : 0;
        if (_ac != 0) {
            if (_ac & KTV_CAP_AVX2) {
                h264_mc_chroma_inbounds_avx2(d, dst_str, s, ref_str, w, h, dx, dy);
                return;
            }
            if (dx != 0 && dy != 0) {
                h264_mc_chroma_inbounds_sse2(d, dst_str, s, ref_str, w, h, dx, dy);
                return;
            }
        }
#endif
        h264_mc_chroma_inbounds_scalar(d, dst_str, s, ref_str, w, h, dx, dy);
        return;
    }

    int32_t w00 = (8 - dx) * (8 - dy);
    int32_t w10 = dx * (8 - dy);
    int32_t w01 = (8 - dx) * dy;
    int32_t w11 = dx * dy;
    for (int64_t r = 0; r < h; r++) {
        int64_t ry0 = h264_clamp_coord_add(iy, r, ref_h);
        int64_t ry1 = h264_clamp_coord_add(iy, r + 1, ref_h);
        const uint8_t *r0 = ref_plane.data + ry0 * ref_str;
        const uint8_t *r1 = ref_plane.data + ry1 * ref_str;
        uint8_t *d = dst.data + dst_off + r * dst_str;
        for (int64_t c = 0; c < w; c++) {
            int64_t x0 = h264_clamp_coord_add(ix, c, ref_w);
            int64_t x1 = h264_clamp_coord_add(ix, c + 1, ref_w);
            d[c] = (uint8_t)((w00 * r0[x0] + w10 * r0[x1] + w01 * r1[x0] + w11 * r1[x1] + 32) >> 6);
        }
    }
}

static void h264_mc_chroma_clamped_scalar(
    uint8_t *dst, int64_t dst_str, const uint8_t *ref_p, int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int32_t dx, int32_t dy, int64_t w, int64_t h) {
    int32_t w00 = (8 - dx) * (8 - dy);
    int32_t w10 = dx * (8 - dy);
    int32_t w01 = (8 - dx) * dy;
    int32_t w11 = dx * dy;
    for (int64_t r = 0; r < h; r++) {
        int64_t ry0 = h264_clamp_coord_add(iy, r, ref_h);
        int64_t ry1 = h264_clamp_coord_add(iy, r + 1, ref_h);
        const uint8_t *r0 = ref_p + ry0 * ref_str;
        const uint8_t *r1 = ref_p + ry1 * ref_str;
        uint8_t *d = dst + r * dst_str;
        for (int64_t c = 0; c < w; c++) {
            int64_t x0 = h264_clamp_coord_add(ix, c, ref_w);
            int64_t x1 = h264_clamp_coord_add(ix, c + 1, ref_w);
            d[c] = (uint8_t)((w00 * r0[x0] + w10 * r0[x1] + w01 * r1[x0] + w11 * r1[x1] + 32) >> 6);
        }
    }
}

static inline void h264_mc_chroma_uv_exec(
    uint8_t *du, uint8_t *dv, int64_t dst_str,
    const uint8_t *ref_u_data, const uint8_t *ref_v_data,
    int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int32_t dx, int32_t dy, int64_t w, int64_t h, int simd_on, int use_avx2) {
    int64_t pad_x = (dx != 0) ? 1 : 0;
    int64_t pad_y = (dy != 0) ? 1 : 0;
    if (ix >= 0 && iy >= 0 && w + pad_x <= ref_w - ix && h + pad_y <= ref_h - iy) {
        int64_t s_off = iy * ref_str + ix;
        const uint8_t *su = ref_u_data + s_off;
        const uint8_t *sv = ref_v_data + s_off;
        if (dx == 0 && dy == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
            if ((w == 8 || w == 4 || w == 2) && use_avx2) {
                h264_mc_copy_avx2(du, dst_str, su, ref_str, w, h);
                h264_mc_copy_avx2(dv, dst_str, sv, ref_str, w, h);
                return;
            }
#else
            (void)use_avx2;
#endif
            h264_mc_copy_scalar(du, dst_str, su, ref_str, w, h);
            h264_mc_copy_scalar(dv, dst_str, sv, ref_str, w, h);
            return;
        }
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if ((w == 4 || w == 8) && simd_on) {
            if (use_avx2) {
                h264_mc_chroma_inbounds_avx2(du, dst_str, su, ref_str, w, h, dx, dy);
                h264_mc_chroma_inbounds_avx2(dv, dst_str, sv, ref_str, w, h, dx, dy);
                return;
            }
            if (dx != 0 && dy != 0) {
                h264_mc_chroma_inbounds_sse2(du, dst_str, su, ref_str, w, h, dx, dy);
                h264_mc_chroma_inbounds_sse2(dv, dst_str, sv, ref_str, w, h, dx, dy);
                return;
            }
        }
#else
        (void)simd_on;
#endif
        h264_mc_chroma_inbounds_scalar(du, dst_str, su, ref_str, w, h, dx, dy);
        h264_mc_chroma_inbounds_scalar(dv, dst_str, sv, ref_str, w, h, dx, dy);
        return;
    }

    h264_mc_chroma_clamped_scalar(du, dst_str, ref_u_data, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h);
    h264_mc_chroma_clamped_scalar(dv, dst_str, ref_v_data, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h);
}

void ktv_h264_mc_chroma_uv(
    ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t dst_off, int64_t dst_str,
    ktv_bytes_ro ref_u, ktv_bytes_ro ref_v, int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int32_t dx, int32_t dy, int64_t w, int64_t h) {
    if (!dst_u.data || !dst_v.data || !ref_u.data || !ref_v.data || dx < 0 || dx > 7 || dy < 0 || dy > 7) return;
    if (!ktv_plane_bounds_ok(dst_u.len, dst_off, dst_str, w, h)) return;
    if (!ktv_plane_bounds_ok(dst_v.len, dst_off, dst_str, w, h)) return;
    if (!ktv_plane_bounds_ok(ref_u.len, 0, ref_str, ref_w, ref_h)) return;
    if (!ktv_plane_bounds_ok(ref_v.len, 0, ref_str, ref_w, ref_h)) return;

    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    h264_mc_chroma_uv_exec(dst_u.data + dst_off, dst_v.data + dst_off, dst_str,
                           ref_u.data, ref_v.data, ref_w, ref_h, ref_str,
                           ix, iy, dx, dy, w, h, simd_on, use_avx2);
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static void h264_blend_bi_unweighted_inplace_avx2(
    uint8_t *dst, int64_t d_str, const uint8_t *s1, int64_t w, int64_t h);
H264_TARGET_AVX2 static void h264_blend_bi_weighted_strided_avx2(
    uint8_t *dst, int64_t d_str, const uint8_t *s0, int64_t s0_str,
    const uint8_t *s1, int64_t s1_str, int64_t w, int64_t h,
    int32_t w0, int32_t w1, int32_t bias, int32_t sh_amt, int32_t off_comb);
#endif

static inline int h264_weight_params_ok(int32_t log_wd, int32_t w0, int32_t o0, int32_t w1, int32_t o1) {
    return log_wd >= 0 && log_wd <= 7 &&
           w0 >= -128 && w0 <= 128 && w1 >= -128 && w1 <= 128 &&
           o0 >= -128 && o0 <= 128 && o1 >= -128 && o1 <= 128;
}

static inline void h264_blend_bi_weighted_strided_exec(
    uint8_t *dst, int64_t d_str,
    const uint8_t *s0, int64_t s0_str,
    const uint8_t *s1, int64_t s1_str,
    int64_t w, int64_t h,
    int32_t log_wd, int32_t w0, int32_t o0, int32_t w1, int32_t o1,
    int simd_on, int use_avx2) {
    int32_t bias = 1 << (uint32_t)log_wd;
    int32_t sh_amt = log_wd + 1;
    int32_t off_comb = (o0 + o1 + 1) >> 1;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((w == 4 || w == 8 || w == 16) && simd_on && use_avx2) {
        h264_blend_bi_weighted_strided_avx2(dst, d_str, s0, s0_str, s1, s1_str, w, h, w0, w1, bias, sh_amt, off_comb);
        return;
    }
#else
    (void)simd_on;
    (void)use_avx2;
#endif
    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst + r * d_str;
        const uint8_t *p0 = s0 + r * s0_str;
        const uint8_t *p1 = s1 + r * s1_str;
        for (int64_t c = 0; c < w; c++) {
            int32_t v = (((int32_t)p0[c] * w0 + (int32_t)p1[c] * w1 + bias) >> (uint32_t)sh_amt) + off_comb;
            d[c] = h264_clamp_u8(v);
        }
    }
}

static inline void h264_blend_bi_inplace_exec(
    uint8_t *dst, int64_t d_str, const uint8_t *s1, int64_t w, int64_t h, int simd_on, int use_avx2) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((w == 4 || w == 8 || w == 16) && simd_on) {
        if (use_avx2) {
            h264_blend_bi_unweighted_inplace_avx2(dst, d_str, s1, w, h);
            return;
        }
        for (int64_t r = 0; r < h; r++) {
            uint8_t *d = dst + r * d_str;
            const uint8_t *p1 = s1 + r * w;
            if (w == 16) {
                __m128i a = _mm_loadu_si128((const __m128i *)d);
                __m128i b = _mm_loadu_si128((const __m128i *)p1);
                _mm_storeu_si128((__m128i *)d, _mm_avg_epu8(a, b));
            } else if (w == 8) {
                __m128i a = _mm_loadl_epi64((const __m128i *)d);
                __m128i b = _mm_loadl_epi64((const __m128i *)p1);
                _mm_storel_epi64((__m128i *)d, _mm_avg_epu8(a, b));
            } else {
                uint32_t x0 = h264_load_u32(d);
                uint32_t x1 = h264_load_u32(p1);
                __m128i avg = _mm_avg_epu8(_mm_cvtsi32_si128((int32_t)x0), _mm_cvtsi32_si128((int32_t)x1));
                h264_store_u32(d, (uint32_t)_mm_cvtsi128_si32(avg));
            }
        }
        return;
    }
#else
    (void)simd_on;
    (void)use_avx2;
#endif
    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst + r * d_str;
        const uint8_t *p1 = s1 + r * w;
        for (int64_t c = 0; c < w; c++) {
            d[c] = h264_avg2_u8(d[c], p1[c]);
        }
    }
}

static inline void h264_mc_yuv_exec(
    uint8_t *dy, uint8_t *du, uint8_t *dv, int64_t y_str, int64_t c_str,
    const uint8_t *ry, const uint8_t *ru, const uint8_t *rv,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv_x, int32_t mv_y, int64_t w, int64_t h,
    int simd_on, int use_avx2) {
    int64_t cw = w >> 1;
    int64_t ch = h >> 1;
    int64_t ref_cw = ref_w >> 1;
    int64_t ref_ch = ref_h >> 1;
    h264_mc_luma_exec(dy, y_str, ry, ref_w, ref_h, ref_y_str,
                      gx4 + (mv_x >> 2), gy4 + (mv_y >> 2), mv_x & 3, mv_y & 3, w, h, use_avx2);
    h264_mc_chroma_uv_exec(du, dv, c_str, ru, rv, ref_cw, ref_ch, ref_c_str,
                           (gx4 >> 1) + (mv_x >> 3), (gy4 >> 1) + (mv_y >> 3), mv_x & 7, mv_y & 7,
                           cw, ch, simd_on, use_avx2);
}

static inline void h264_mc_yuv_bipred_exec(
    uint8_t *dy, uint8_t *du, uint8_t *dv, int64_t y_str, int64_t c_str,
    const uint8_t *r0y, const uint8_t *r0u, const uint8_t *r0v,
    const uint8_t *r1y, const uint8_t *r1u, const uint8_t *r1v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y, int32_t mv1_x, int32_t mv1_y,
    int64_t w, int64_t h, int simd_on, int use_avx2) {
    int64_t cw = w >> 1;
    int64_t ch = h >> 1;
    int64_t ref_cw = ref_w >> 1;
    int64_t ref_ch = ref_h >> 1;

    int64_t ix0 = gx4 + (mv0_x >> 2);
    int64_t iy0 = gy4 + (mv0_y >> 2);
    int64_t dx0 = mv0_x & 3;
    int64_t dy0 = mv0_y & 3;
    int64_t ix1 = gx4 + (mv1_x >> 2);
    int64_t iy1 = gy4 + (mv1_y >> 2);
    int64_t dx1 = mv1_x & 3;
    int64_t dy1 = mv1_y & 3;
    int int0_y = (dx0 == 0 && dy0 == 0 && ix0 >= 0 && iy0 >= 0 && w <= ref_w - ix0 && h <= ref_h - iy0);
    int int1_y = (dx1 == 0 && dy1 == 0 && ix1 >= 0 && iy1 >= 0 && w <= ref_w - ix1 && h <= ref_h - iy1);
    if (int0_y && int1_y) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2) {
            h264_mc_copy_avg_avx2(dy, y_str, r0y + iy0 * ref_y_str + ix0, ref_y_str,
                                  r1y + iy1 * ref_y_str + ix1, ref_y_str, w, h);
        } else
#endif
        {
            const uint8_t *p0 = r0y + iy0 * ref_y_str + ix0;
            const uint8_t *p1 = r1y + iy1 * ref_y_str + ix1;
            for (int64_t r = 0; r < h; r++) {
                for (int64_t c = 0; c < w; c++) {
                    dy[r * y_str + c] = h264_avg2_u8(p0[r * ref_y_str + c], p1[r * ref_y_str + c]);
                }
            }
        }
    } else if (int0_y) {
        h264_mc_luma_exec(dy, y_str, r1y, ref_w, ref_h, ref_y_str, ix1, iy1, dx1, dy1, w, h, use_avx2);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2) {
            h264_mc_copy_avg_avx2(dy, y_str, dy, y_str, r0y + iy0 * ref_y_str + ix0, ref_y_str, w, h);
        } else
#endif
        {
            const uint8_t *p0 = r0y + iy0 * ref_y_str + ix0;
            for (int64_t r = 0; r < h; r++) {
                for (int64_t c = 0; c < w; c++) {
                    dy[r * y_str + c] = h264_avg2_u8(p0[r * ref_y_str + c], dy[r * y_str + c]);
                }
            }
        }
    } else if (int1_y) {
        h264_mc_luma_exec(dy, y_str, r0y, ref_w, ref_h, ref_y_str, ix0, iy0, dx0, dy0, w, h, use_avx2);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2) {
            h264_mc_copy_avg_avx2(dy, y_str, dy, y_str, r1y + iy1 * ref_y_str + ix1, ref_y_str, w, h);
        } else
#endif
        {
            const uint8_t *p1 = r1y + iy1 * ref_y_str + ix1;
            for (int64_t r = 0; r < h; r++) {
                for (int64_t c = 0; c < w; c++) {
                    dy[r * y_str + c] = h264_avg2_u8(dy[r * y_str + c], p1[r * ref_y_str + c]);
                }
            }
        }
    } else {
        uint8_t tmp_y[256];
        h264_mc_luma_exec(dy, y_str, r0y, ref_w, ref_h, ref_y_str, ix0, iy0, dx0, dy0, w, h, use_avx2);
        h264_mc_luma_exec(tmp_y, w, r1y, ref_w, ref_h, ref_y_str, ix1, iy1, dx1, dy1, w, h, use_avx2);
        h264_blend_bi_inplace_exec(dy, y_str, tmp_y, w, h, simd_on, use_avx2);
    }

    int64_t gx2 = gx4 >> 1;
    int64_t gy2 = gy4 >> 1;
    int64_t cix0 = gx2 + (mv0_x >> 3);
    int64_t ciy0 = gy2 + (mv0_y >> 3);
    int32_t cdx0 = mv0_x & 7;
    int32_t cdy0 = mv0_y & 7;
    int64_t cix1 = gx2 + (mv1_x >> 3);
    int64_t ciy1 = gy2 + (mv1_y >> 3);
    int32_t cdx1 = mv1_x & 7;
    int32_t cdy1 = mv1_y & 7;
    int int0_c = (cdx0 == 0 && cdy0 == 0 && cix0 >= 0 && ciy0 >= 0 && cw <= ref_cw - cix0 && ch <= ref_ch - ciy0);
    int int1_c = (cdx1 == 0 && cdy1 == 0 && cix1 >= 0 && ciy1 >= 0 && cw <= ref_cw - cix1 && ch <= ref_ch - ciy1);
    if (int0_c && int1_c) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2) {
            h264_mc_copy_avg_avx2(du, c_str, r0u + ciy0 * ref_c_str + cix0, ref_c_str,
                                  r1u + ciy1 * ref_c_str + cix1, ref_c_str, cw, ch);
            h264_mc_copy_avg_avx2(dv, c_str, r0v + ciy0 * ref_c_str + cix0, ref_c_str,
                                  r1v + ciy1 * ref_c_str + cix1, ref_c_str, cw, ch);
            return;
        }
#endif
        const uint8_t *pu0 = r0u + ciy0 * ref_c_str + cix0;
        const uint8_t *pu1 = r1u + ciy1 * ref_c_str + cix1;
        const uint8_t *pv0 = r0v + ciy0 * ref_c_str + cix0;
        const uint8_t *pv1 = r1v + ciy1 * ref_c_str + cix1;
        for (int64_t r = 0; r < ch; r++) {
            for (int64_t c = 0; c < cw; c++) {
                du[r * c_str + c] = h264_avg2_u8(pu0[r * ref_c_str + c], pu1[r * ref_c_str + c]);
                dv[r * c_str + c] = h264_avg2_u8(pv0[r * ref_c_str + c], pv1[r * ref_c_str + c]);
            }
        }
        return;
    }

    if (cw <= 0 || ch <= 0 || cw > 8 || ch > 8) return;
    uint8_t tmp_u[64];
    uint8_t tmp_v[64];
    h264_mc_chroma_uv_exec(du, dv, c_str, r0u, r0v, ref_cw, ref_ch, ref_c_str,
                           cix0, ciy0, cdx0, cdy0, cw, ch, simd_on, use_avx2);
    h264_mc_chroma_uv_exec(tmp_u, tmp_v, cw, r1u, r1v, ref_cw, ref_ch, ref_c_str,
                           cix1, ciy1, cdx1, cdy1, cw, ch, simd_on, use_avx2);
    h264_blend_bi_inplace_exec(du, c_str, tmp_u, cw, ch, simd_on, use_avx2);
    h264_blend_bi_inplace_exec(dv, c_str, tmp_v, cw, ch, simd_on, use_avx2);
}

void ktv_h264_mc_yuv(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    ktv_bytes_ro ref_y, ktv_bytes_ro ref_u, ktv_bytes_ro ref_v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv_x, int32_t mv_y, int64_t w, int64_t h) {
    if (!dst_y.data || !dst_u.data || !dst_v.data || !ref_y.data || !ref_u.data || !ref_v.data) return;
    if (w < 4 || w > 16 || h < 4 || h > 16 || (w & 1) != 0 || (h & 1) != 0) return;
    int64_t cw = w >> 1;
    int64_t ch = h >> 1;
    int64_t ref_cw = ref_w >> 1;
    int64_t ref_ch = ref_h >> 1;
    if (!ktv_plane_bounds_ok(dst_y.len, y_off, y_str, w, h)) return;
    if (!ktv_plane_bounds_ok(dst_u.len, c_off, c_str, cw, ch)) return;
    if (!ktv_plane_bounds_ok(dst_v.len, c_off, c_str, cw, ch)) return;
    if (!ktv_plane_bounds_ok(ref_y.len, 0, ref_y_str, ref_w, ref_h)) return;
    if (!ktv_plane_bounds_ok(ref_u.len, 0, ref_c_str, ref_cw, ref_ch)) return;
    if (!ktv_plane_bounds_ok(ref_v.len, 0, ref_c_str, ref_cw, ref_ch)) return;

    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    h264_mc_yuv_exec(dst_y.data + y_off, dst_u.data + c_off, dst_v.data + c_off, y_str, c_str,
                     ref_y.data, ref_u.data, ref_v.data, ref_w, ref_h, ref_y_str, ref_c_str,
                     gx4, gy4, mv_x, mv_y, w, h, simd_on, use_avx2);
}

static inline void h264_mc_yuv_bipred_w_exec(
    uint8_t *dy, uint8_t *du, uint8_t *dv, int64_t y_str, int64_t c_str,
    const uint8_t *r0y, const uint8_t *r0u, const uint8_t *r0v,
    const uint8_t *r1y, const uint8_t *r1u, const uint8_t *r1v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y, int32_t mv1_x, int32_t mv1_y,
    int64_t w, int64_t h, int32_t log_wd, int32_t w0, int32_t o0, int32_t w1, int32_t o1,
    int simd_on, int use_avx2) {
    if (log_wd == 5 && w0 == 32 && o0 == 0 && w1 == 32 && o1 == 0) {
        h264_mc_yuv_bipred_exec(dy, du, dv, y_str, c_str, r0y, r0u, r0v, r1y, r1u, r1v,
                                ref_w, ref_h, ref_y_str, ref_c_str, gx4, gy4,
                                mv0_x, mv0_y, mv1_x, mv1_y, w, h, simd_on, use_avx2);
        return;
    }
    int64_t cw = w >> 1;
    int64_t ch = h >> 1;
    int64_t ref_cw = ref_w >> 1;
    int64_t ref_ch = ref_h >> 1;
    if (cw <= 0 || ch <= 0 || cw > 8 || ch > 8) return;

    int64_t ix0 = gx4 + (mv0_x >> 2);
    int64_t iy0 = gy4 + (mv0_y >> 2);
    int64_t dx0 = mv0_x & 3;
    int64_t dy0 = mv0_y & 3;
    int64_t ix1 = gx4 + (mv1_x >> 2);
    int64_t iy1 = gy4 + (mv1_y >> 2);
    int64_t dx1 = mv1_x & 3;
    int64_t dy1 = mv1_y & 3;

    uint8_t tmp_y0[256];
    uint8_t tmp_y1[256];
    const uint8_t *py0;
    const uint8_t *py1;
    int64_t py0_str;
    int64_t py1_str;
    if (dx0 == 0 && dy0 == 0 && ix0 >= 0 && iy0 >= 0 && w <= ref_w - ix0 && h <= ref_h - iy0) {
        py0 = r0y + iy0 * ref_y_str + ix0;
        py0_str = ref_y_str;
    } else {
        h264_mc_luma_exec(tmp_y0, w, r0y, ref_w, ref_h, ref_y_str, ix0, iy0, dx0, dy0, w, h, use_avx2);
        py0 = tmp_y0;
        py0_str = w;
    }
    if (dx1 == 0 && dy1 == 0 && ix1 >= 0 && iy1 >= 0 && w <= ref_w - ix1 && h <= ref_h - iy1) {
        py1 = r1y + iy1 * ref_y_str + ix1;
        py1_str = ref_y_str;
    } else {
        h264_mc_luma_exec(tmp_y1, w, r1y, ref_w, ref_h, ref_y_str, ix1, iy1, dx1, dy1, w, h, use_avx2);
        py1 = tmp_y1;
        py1_str = w;
    }
    h264_blend_bi_weighted_strided_exec(dy, y_str, py0, py0_str, py1, py1_str, w, h,
                                        log_wd, w0, o0, w1, o1, simd_on, use_avx2);

    int64_t gx2 = gx4 >> 1;
    int64_t gy2 = gy4 >> 1;
    int64_t cix0 = gx2 + (mv0_x >> 3);
    int64_t ciy0 = gy2 + (mv0_y >> 3);
    int32_t cdx0 = mv0_x & 7;
    int32_t cdy0 = mv0_y & 7;
    int64_t cix1 = gx2 + (mv1_x >> 3);
    int64_t ciy1 = gy2 + (mv1_y >> 3);
    int32_t cdx1 = mv1_x & 7;
    int32_t cdy1 = mv1_y & 7;

    uint8_t tmp_u0[64], tmp_v0[64];
    uint8_t tmp_u1[64], tmp_v1[64];
    const uint8_t *pu0, *pv0, *pu1, *pv1;
    int64_t pc0_str, pc1_str;
    if (cdx0 == 0 && cdy0 == 0 && cix0 >= 0 && ciy0 >= 0 && cw <= ref_cw - cix0 && ch <= ref_ch - ciy0) {
        int64_t off0 = ciy0 * ref_c_str + cix0;
        pu0 = r0u + off0;
        pv0 = r0v + off0;
        pc0_str = ref_c_str;
    } else {
        h264_mc_chroma_uv_exec(tmp_u0, tmp_v0, cw, r0u, r0v, ref_cw, ref_ch, ref_c_str,
                               cix0, ciy0, cdx0, cdy0, cw, ch, simd_on, use_avx2);
        pu0 = tmp_u0;
        pv0 = tmp_v0;
        pc0_str = cw;
    }
    if (cdx1 == 0 && cdy1 == 0 && cix1 >= 0 && ciy1 >= 0 && cw <= ref_cw - cix1 && ch <= ref_ch - ciy1) {
        int64_t off1 = ciy1 * ref_c_str + cix1;
        pu1 = r1u + off1;
        pv1 = r1v + off1;
        pc1_str = ref_c_str;
    } else {
        h264_mc_chroma_uv_exec(tmp_u1, tmp_v1, cw, r1u, r1v, ref_cw, ref_ch, ref_c_str,
                               cix1, ciy1, cdx1, cdy1, cw, ch, simd_on, use_avx2);
        pu1 = tmp_u1;
        pv1 = tmp_v1;
        pc1_str = cw;
    }
    h264_blend_bi_weighted_strided_exec(du, c_str, pu0, pc0_str, pu1, pc1_str, cw, ch,
                                        log_wd, w0, o0, w1, o1, simd_on, use_avx2);
    h264_blend_bi_weighted_strided_exec(dv, c_str, pv0, pc0_str, pv1, pc1_str, cw, ch,
                                        log_wd, w0, o0, w1, o1, simd_on, use_avx2);
}

static inline int h264_mc_bipred_bounds_ok(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    ktv_bytes_ro ref0_y, ktv_bytes_ro ref0_u, ktv_bytes_ro ref0_v,
    ktv_bytes_ro ref1_y, ktv_bytes_ro ref1_u, ktv_bytes_ro ref1_v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t w, int64_t h) {
    if (!dst_y.data || !dst_u.data || !dst_v.data) return 0;
    if (!ref0_y.data || !ref0_u.data || !ref0_v.data || !ref1_y.data || !ref1_u.data || !ref1_v.data) return 0;
    if (w < 4 || w > 16 || h < 4 || h > 16 || (w & 1) != 0 || (h & 1) != 0) return 0;
    int64_t cw = w >> 1, ch = h >> 1;
    int64_t ref_cw = ref_w >> 1, ref_ch = ref_h >> 1;
    return ktv_plane_bounds_ok(dst_y.len, y_off, y_str, w, h) &&
           ktv_plane_bounds_ok(dst_u.len, c_off, c_str, cw, ch) &&
           ktv_plane_bounds_ok(dst_v.len, c_off, c_str, cw, ch) &&
           ktv_plane_bounds_ok(ref0_y.len, 0, ref_y_str, ref_w, ref_h) &&
           ktv_plane_bounds_ok(ref0_u.len, 0, ref_c_str, ref_cw, ref_ch) &&
           ktv_plane_bounds_ok(ref0_v.len, 0, ref_c_str, ref_cw, ref_ch) &&
           ktv_plane_bounds_ok(ref1_y.len, 0, ref_y_str, ref_w, ref_h) &&
           ktv_plane_bounds_ok(ref1_u.len, 0, ref_c_str, ref_cw, ref_ch) &&
           ktv_plane_bounds_ok(ref1_v.len, 0, ref_c_str, ref_cw, ref_ch);
}

void ktv_h264_mc_yuv_bipred(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    ktv_bytes_ro ref0_y, ktv_bytes_ro ref0_u, ktv_bytes_ro ref0_v,
    ktv_bytes_ro ref1_y, ktv_bytes_ro ref1_u, ktv_bytes_ro ref1_v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y,
    int32_t mv1_x, int32_t mv1_y, int64_t w, int64_t h) {
    if (!h264_mc_bipred_bounds_ok(dst_y, dst_u, dst_v, y_off, y_str, c_off, c_str,
                                   ref0_y, ref0_u, ref0_v, ref1_y, ref1_u, ref1_v,
                                   ref_w, ref_h, ref_y_str, ref_c_str, w, h)) return;
    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    h264_mc_yuv_bipred_exec(dst_y.data + y_off, dst_u.data + c_off, dst_v.data + c_off, y_str, c_str,
                            ref0_y.data, ref0_u.data, ref0_v.data, ref1_y.data, ref1_u.data, ref1_v.data,
                            ref_w, ref_h, ref_y_str, ref_c_str, gx4, gy4, mv0_x, mv0_y, mv1_x, mv1_y,
                            w, h, simd_on, use_avx2);
}

void ktv_h264_mc_yuv_bipred_w(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    ktv_bytes_ro ref0_y, ktv_bytes_ro ref0_u, ktv_bytes_ro ref0_v,
    ktv_bytes_ro ref1_y, ktv_bytes_ro ref1_u, ktv_bytes_ro ref1_v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y,
    int32_t mv1_x, int32_t mv1_y, int64_t w, int64_t h,
    int32_t log_wd, int32_t w0, int32_t o0, int32_t w1, int32_t o1) {
    if (!h264_weight_params_ok(log_wd, w0, o0, w1, o1)) return;
    if (!h264_mc_bipred_bounds_ok(dst_y, dst_u, dst_v, y_off, y_str, c_off, c_str,
                                   ref0_y, ref0_u, ref0_v, ref1_y, ref1_u, ref1_v,
                                   ref_w, ref_h, ref_y_str, ref_c_str, w, h)) return;
    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    h264_mc_yuv_bipred_w_exec(dst_y.data + y_off, dst_u.data + c_off, dst_v.data + c_off, y_str, c_str,
                              ref0_y.data, ref0_u.data, ref0_v.data, ref1_y.data, ref1_u.data, ref1_v.data,
                              ref_w, ref_h, ref_y_str, ref_c_str, gx4, gy4, mv0_x, mv0_y, mv1_x, mv1_y,
                              w, h, log_wd, w0, o0, w1, o1, simd_on, use_avx2);
}

static inline int h264_pool_bounds_ok(
    int64_t pool_len, int64_t num_slots, int64_t plane_bytes, int64_t str, int64_t w, int64_t h) {
    int64_t last_base = 0;
    if (num_slots < 1 || plane_bytes < 0 || !ktv_mul_i64_ok(num_slots - 1, plane_bytes, &last_base)) return 0;
    return ktv_plane_bounds_ok(pool_len, last_base, str, w, h);
}

static inline void h264_mc_yuv_batch_common(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_plane_bytes, int64_t c_plane_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts,
    int use_w, int32_t log_wd, const int32_t *weights) {
    if (!dst_y.data || !dst_u.data || !dst_v.data || !pool_y.data || !pool_u.data || !pool_v.data || !parts.data) return;
    if (n_parts < 1 || n_parts > 16 || parts.len < n_parts * 5) return;
    if (ref_w < 16 || ref_h < 16 || (ref_w & 15) != 0 || (ref_h & 15) != 0 || num_slots > 17) return;
    int64_t ref_cw = ref_w >> 1;
    int64_t ref_ch = ref_h >> 1;
    if (!ktv_plane_bounds_ok(dst_y.len, 0, y_str, ref_w, ref_h)) return;
    if (!ktv_plane_bounds_ok(dst_u.len, 0, c_str, ref_cw, ref_ch)) return;
    if (!ktv_plane_bounds_ok(dst_v.len, 0, c_str, ref_cw, ref_ch)) return;
    if (!h264_pool_bounds_ok(pool_y.len, num_slots, y_plane_bytes, ref_y_str, ref_w, ref_h)) return;
    if (!h264_pool_bounds_ok(pool_u.len, num_slots, c_plane_bytes, ref_c_str, ref_cw, ref_ch)) return;
    if (!h264_pool_bounds_ok(pool_v.len, num_slots, c_plane_bytes, ref_c_str, ref_cw, ref_ch)) return;

    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    int64_t max_gx = ref_w >> 2;
    int64_t max_gy = ref_h >> 2;
    for (int64_t p = 0; p < n_parts; p++) {
        const int32_t *d = parts.data + p * 5;
        int64_t gx = (int64_t)d[0];
        int64_t gy = (int64_t)d[1];
        uint32_t meta = (uint32_t)d[2];
        int64_t bw = (int64_t)(meta & 0xFU);
        int64_t bh = (int64_t)((meta >> 4) & 0xFU);
        int use0 = (int)((meta >> 8) & 1U);
        int use1 = (int)((meta >> 9) & 1U);
        int64_t s0 = (int64_t)((meta >> 16) & 0xFFU);
        int64_t s1 = (int64_t)((meta >> 24) & 0xFFU);
        if ((bw != 1 && bw != 2 && bw != 4) || (bh != 1 && bh != 2 && bh != 4)) continue;
        if (gx < 0 || gy < 0 || gx + bw > max_gx || gy + bh > max_gy) continue;
        int32_t mv0_x = (int32_t)(int16_t)((uint32_t)d[3] & 0xFFFFU);
        int32_t mv0_y = (int32_t)(int16_t)((uint32_t)d[3] >> 16);
        int32_t mv1_x = (int32_t)(int16_t)((uint32_t)d[4] & 0xFFFFU);
        int32_t mv1_y = (int32_t)(int16_t)((uint32_t)d[4] >> 16);
        uint8_t *dy = dst_y.data + (gy * 4) * y_str + gx * 4;
        uint8_t *du = dst_u.data + (gy * 2) * c_str + gx * 2;
        uint8_t *dv = dst_v.data + (gy * 2) * c_str + gx * 2;
        int64_t w = bw * 4;
        int64_t h = bh * 4;
        if (use0 && use1) {
            if (s0 >= num_slots || s1 >= num_slots) continue;
            if (use_w) {
                uint32_t wp = (uint32_t)weights[p];
                int32_t w0 = (int32_t)(int16_t)(wp & 0xFFFFU);
                int32_t w1 = (int32_t)(int16_t)(wp >> 16);
                if (!h264_weight_params_ok(log_wd, w0, 0, w1, 0)) continue;
                h264_mc_yuv_bipred_w_exec(
                    dy, du, dv, y_str, c_str,
                    pool_y.data + s0 * y_plane_bytes, pool_u.data + s0 * c_plane_bytes, pool_v.data + s0 * c_plane_bytes,
                    pool_y.data + s1 * y_plane_bytes, pool_u.data + s1 * c_plane_bytes, pool_v.data + s1 * c_plane_bytes,
                    ref_w, ref_h, ref_y_str, ref_c_str, gx * 4, gy * 4, mv0_x, mv0_y, mv1_x, mv1_y,
                    w, h, log_wd, w0, 0, w1, 0, simd_on, use_avx2);
            } else {
                h264_mc_yuv_bipred_exec(
                    dy, du, dv, y_str, c_str,
                    pool_y.data + s0 * y_plane_bytes, pool_u.data + s0 * c_plane_bytes, pool_v.data + s0 * c_plane_bytes,
                    pool_y.data + s1 * y_plane_bytes, pool_u.data + s1 * c_plane_bytes, pool_v.data + s1 * c_plane_bytes,
                    ref_w, ref_h, ref_y_str, ref_c_str, gx * 4, gy * 4, mv0_x, mv0_y, mv1_x, mv1_y,
                    w, h, simd_on, use_avx2);
            }
        } else if (use0) {
            if (s0 >= num_slots) continue;
            h264_mc_yuv_exec(
                dy, du, dv, y_str, c_str,
                pool_y.data + s0 * y_plane_bytes, pool_u.data + s0 * c_plane_bytes, pool_v.data + s0 * c_plane_bytes,
                ref_w, ref_h, ref_y_str, ref_c_str, gx * 4, gy * 4, mv0_x, mv0_y,
                w, h, simd_on, use_avx2);
        } else if (use1) {
            if (s1 >= num_slots) continue;
            h264_mc_yuv_exec(
                dy, du, dv, y_str, c_str,
                pool_y.data + s1 * y_plane_bytes, pool_u.data + s1 * c_plane_bytes, pool_v.data + s1 * c_plane_bytes,
                ref_w, ref_h, ref_y_str, ref_c_str, gx * 4, gy * 4, mv1_x, mv1_y,
                w, h, simd_on, use_avx2);
        }
    }
}

void ktv_h264_mc_yuv_batch(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_plane_bytes, int64_t c_plane_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts) {
    h264_mc_yuv_batch_common(dst_y, dst_u, dst_v, y_str, c_str, pool_y, pool_u, pool_v,
                             num_slots, y_plane_bytes, c_plane_bytes, ref_w, ref_h,
                             ref_y_str, ref_c_str, parts, n_parts, 0, 0, NULL);
}

void ktv_h264_mc_yuv_batch_w(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_plane_bytes, int64_t c_plane_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts, int32_t log_wd, ktv_i32_ro weights) {
    if (!weights.data || n_parts < 1 || weights.len < n_parts || log_wd < 0 || log_wd > 7) return;
    h264_mc_yuv_batch_common(dst_y, dst_u, dst_v, y_str, c_str, pool_y, pool_u, pool_v,
                             num_slots, y_plane_bytes, c_plane_bytes, ref_w, ref_h,
                             ref_y_str, ref_c_str, parts, n_parts, 1, log_wd, weights.data);
}

void ktv_h264_mc_yuv_bi_avg(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    ktv_bytes_ro ref_y, ktv_bytes_ro ref_u, ktv_bytes_ro ref_v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv_x, int32_t mv_y, int64_t w, int64_t h) {
    if (!dst_y.data || !dst_u.data || !dst_v.data || !ref_y.data || !ref_u.data || !ref_v.data) return;
    if (w < 4 || w > 16 || h < 4 || h > 16 || (w & 1) != 0 || (h & 1) != 0) return;
    int64_t cw = w >> 1;
    int64_t ch = h >> 1;
    int64_t ref_cw = ref_w >> 1;
    int64_t ref_ch = ref_h >> 1;
    if (!ktv_plane_bounds_ok(dst_y.len, y_off, y_str, w, h)) return;
    if (!ktv_plane_bounds_ok(dst_u.len, c_off, c_str, cw, ch)) return;
    if (!ktv_plane_bounds_ok(dst_v.len, c_off, c_str, cw, ch)) return;
    if (!ktv_plane_bounds_ok(ref_y.len, 0, ref_y_str, ref_w, ref_h)) return;
    if (!ktv_plane_bounds_ok(ref_u.len, 0, ref_c_str, ref_cw, ref_ch)) return;
    if (!ktv_plane_bounds_ok(ref_v.len, 0, ref_c_str, ref_cw, ref_ch)) return;

    uint8_t tmp_y[256];
    if (cw <= 0 || ch <= 0 || cw > 8 || ch > 8) return;
    uint8_t tmp_u[64];
    uint8_t tmp_v[64];
    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    int64_t ix_y = gx4 + (mv_x >> 2);
    int64_t iy_y = gy4 + (mv_y >> 2);
    int64_t dx_y = mv_x & 3;
    int64_t dy_y = mv_y & 3;
    h264_mc_luma_exec(tmp_y, w, ref_y.data, ref_w, ref_h, ref_y_str, ix_y, iy_y, dx_y, dy_y, w, h, use_avx2);
    h264_blend_bi_inplace_exec(dst_y.data + y_off, y_str, tmp_y, w, h, simd_on, use_avx2);

    int64_t ix_c = (gx4 >> 1) + (mv_x >> 3);
    int64_t iy_c = (gy4 >> 1) + (mv_y >> 3);
    int32_t dx_c = mv_x & 7;
    int32_t dy_c = mv_y & 7;
    h264_mc_chroma_uv_exec(tmp_u, tmp_v, cw, ref_u.data, ref_v.data, ref_cw, ref_ch, ref_c_str,
                           ix_c, iy_c, dx_c, dy_c, cw, ch, simd_on, use_avx2);
    h264_blend_bi_inplace_exec(dst_u.data + c_off, c_str, tmp_u, cw, ch, simd_on, use_avx2);
    h264_blend_bi_inplace_exec(dst_v.data + c_off, c_str, tmp_v, cw, ch, simd_on, use_avx2);
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static void h264_blend_bi_unweighted_avx2(
    uint8_t *dst, int64_t d_str, const uint8_t *s0, const uint8_t *s1, int64_t w, int64_t h) {
    if (w == 16) {
        int64_t r = 0;
        for (; r + 1 < h; r += 2) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(s0 + r * 16));
            __m256i b = _mm256_loadu_si256((const __m256i *)(s1 + r * 16));
            __m256i avg = _mm256_avg_epu8(a, b);
            _mm_storeu_si128((__m128i *)(dst + r * d_str), _mm256_castsi256_si128(avg));
            _mm_storeu_si128((__m128i *)(dst + (r + 1) * d_str), _mm256_extracti128_si256(avg, 1));
        }
        if (r < h) {
            __m128i a = _mm_loadu_si128((const __m128i *)(s0 + r * 16));
            __m128i b = _mm_loadu_si128((const __m128i *)(s1 + r * 16));
            _mm_storeu_si128((__m128i *)(dst + r * d_str), _mm_avg_epu8(a, b));
        }
        return;
    }
    if (w == 8) {
        int64_t r = 0;
        for (; r + 3 < h; r += 4) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(s0 + r * 8));
            __m256i b = _mm256_loadu_si256((const __m256i *)(s1 + r * 8));
            __m256i avg = _mm256_avg_epu8(a, b);
            __m128i lo = _mm256_castsi256_si128(avg);
            __m128i hi = _mm256_extracti128_si256(avg, 1);
            _mm_storel_epi64((__m128i *)(dst + r * d_str), lo);
            _mm_storel_epi64((__m128i *)(dst + (r + 1) * d_str), _mm_srli_si128(lo, 8));
            _mm_storel_epi64((__m128i *)(dst + (r + 2) * d_str), hi);
            _mm_storel_epi64((__m128i *)(dst + (r + 3) * d_str), _mm_srli_si128(hi, 8));
        }
        for (; r < h; r++) {
            __m128i a = _mm_loadl_epi64((const __m128i *)(s0 + r * 8));
            __m128i b = _mm_loadl_epi64((const __m128i *)(s1 + r * 8));
            _mm_storel_epi64((__m128i *)(dst + r * d_str), _mm_avg_epu8(a, b));
        }
        return;
    }
    int64_t r = 0;
    for (; r + 3 < h; r += 4) {
        __m128i a = _mm_loadu_si128((const __m128i *)(s0 + r * 4));
        __m128i b = _mm_loadu_si128((const __m128i *)(s1 + r * 4));
        __m128i avg = _mm_avg_epu8(a, b);
        uint32_t o0 = (uint32_t)_mm_cvtsi128_si32(avg);
        uint32_t o1 = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(avg, 4));
        uint32_t o2 = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(avg, 8));
        uint32_t o3 = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(avg, 12));
        memcpy(dst + r * d_str, &o0, 4);
        memcpy(dst + (r + 1) * d_str, &o1, 4);
        memcpy(dst + (r + 2) * d_str, &o2, 4);
        memcpy(dst + (r + 3) * d_str, &o3, 4);
    }
    for (; r < h; r++) {
        uint32_t x0 = 0, x1 = 0;
        memcpy(&x0, s0 + r * 4, 4);
        memcpy(&x1, s1 + r * 4, 4);
        __m128i a = _mm_cvtsi32_si128((int32_t)x0);
        __m128i b = _mm_cvtsi32_si128((int32_t)x1);
        uint32_t xo = (uint32_t)_mm_cvtsi128_si32(_mm_avg_epu8(a, b));
        memcpy(dst + r * d_str, &xo, 4);
    }
}
#endif

void ktv_h264_blend_bi_unweighted(
    ktv_bytes_rw dst, int64_t d_off, int64_t d_str,
    ktv_bytes_ro s0, ktv_bytes_ro s1, int64_t w, int64_t h) {
    if (!dst.data || !s0.data || !s1.data) return;
    if (!ktv_plane_bounds_ok(dst.len, d_off, d_str, w, h)) return;
    if (!ktv_plane_bounds_ok(s0.len, 0, w, w, h) || !ktv_plane_bounds_ok(s1.len, 0, w, w, h)) return;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    int32_t _ac = (w == 4 || w == 8 || w == 16) ? ktv_simd_active_caps() : 0;
    if (_ac != 0) {
        if (_ac & KTV_CAP_AVX2) {
            h264_blend_bi_unweighted_avx2(dst.data + d_off, d_str, s0.data, s1.data, w, h);
            return;
        }
        for (int64_t r = 0; r < h; r++) {
            uint8_t *d = dst.data + d_off + r * d_str;
            const uint8_t *p0 = s0.data + r * w;
            const uint8_t *p1 = s1.data + r * w;
            if (w == 16) {
                __m128i a = _mm_loadu_si128((const __m128i *)p0);
                __m128i b = _mm_loadu_si128((const __m128i *)p1);
                _mm_storeu_si128((__m128i *)d, _mm_avg_epu8(a, b));
            } else if (w == 8) {
                __m128i a = _mm_loadl_epi64((const __m128i *)p0);
                __m128i b = _mm_loadl_epi64((const __m128i *)p1);
                _mm_storel_epi64((__m128i *)d, _mm_avg_epu8(a, b));
            } else {
                uint32_t x0 = 0, x1 = 0;
                memcpy(&x0, p0, 4);
                memcpy(&x1, p1, 4);
                __m128i a = _mm_cvtsi32_si128((int32_t)x0);
                __m128i b = _mm_cvtsi32_si128((int32_t)x1);
                uint32_t xo = (uint32_t)_mm_cvtsi128_si32(_mm_avg_epu8(a, b));
                memcpy(d, &xo, 4);
            }
        }
        return;
    }
#endif

    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst.data + d_off + r * d_str;
        const uint8_t *p0 = s0.data + r * w;
        const uint8_t *p1 = s1.data + r * w;
        for (int64_t c = 0; c < w; c++) {
            d[c] = h264_avg2_u8(p0[c], p1[c]);
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static void h264_blend_bi_unweighted_inplace_avx2(
    uint8_t *dst, int64_t d_str, const uint8_t *s1, int64_t w, int64_t h) {
    if (w == 16) {
        int64_t r = 0;
        for (; r + 1 < h; r += 2) {
            __m128i d0 = _mm_loadu_si128((const __m128i *)(dst + r * d_str));
            __m128i d1 = _mm_loadu_si128((const __m128i *)(dst + (r + 1) * d_str));
            __m256i a = _mm256_inserti128_si256(_mm256_castsi128_si256(d0), d1, 1);
            __m256i b = _mm256_loadu_si256((const __m256i *)(s1 + r * 16));
            __m256i avg = _mm256_avg_epu8(a, b);
            _mm_storeu_si128((__m128i *)(dst + r * d_str), _mm256_castsi256_si128(avg));
            _mm_storeu_si128((__m128i *)(dst + (r + 1) * d_str), _mm256_extracti128_si256(avg, 1));
        }
        if (r < h) {
            __m128i a = _mm_loadu_si128((const __m128i *)(dst + r * d_str));
            __m128i b = _mm_loadu_si128((const __m128i *)(s1 + r * 16));
            _mm_storeu_si128((__m128i *)(dst + r * d_str), _mm_avg_epu8(a, b));
        }
        return;
    }
    if (w == 8) {
        for (int64_t r = 0; r < h; r++) {
            __m128i a = _mm_loadl_epi64((const __m128i *)(dst + r * d_str));
            __m128i b = _mm_loadl_epi64((const __m128i *)(s1 + r * 8));
            _mm_storel_epi64((__m128i *)(dst + r * d_str), _mm_avg_epu8(a, b));
        }
        return;
    }
    for (int64_t r = 0; r < h; r++) {
        uint32_t x0 = h264_load_u32(dst + r * d_str);
        uint32_t x1 = h264_load_u32(s1 + r * 4);
        __m128i avg = _mm_avg_epu8(_mm_cvtsi32_si128((int32_t)x0), _mm_cvtsi32_si128((int32_t)x1));
        h264_store_u32(dst + r * d_str, (uint32_t)_mm_cvtsi128_si32(avg));
    }
}
#endif

void ktv_h264_blend_bi_unweighted_inplace(
    ktv_bytes_rw dst, int64_t d_off, int64_t d_str, ktv_bytes_ro s1, int64_t w, int64_t h) {
    if (!dst.data || !s1.data) return;
    if (!ktv_plane_bounds_ok(dst.len, d_off, d_str, w, h)) return;
    if (!ktv_plane_bounds_ok(s1.len, 0, w, w, h)) return;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    int32_t _ac = (w == 4 || w == 8 || w == 16) ? ktv_simd_active_caps() : 0;
    if (_ac != 0) {
        if (_ac & KTV_CAP_AVX2) {
            h264_blend_bi_unweighted_inplace_avx2(dst.data + d_off, d_str, s1.data, w, h);
            return;
        }
        for (int64_t r = 0; r < h; r++) {
            uint8_t *d = dst.data + d_off + r * d_str;
            const uint8_t *p1 = s1.data + r * w;
            if (w == 16) {
                __m128i a = _mm_loadu_si128((const __m128i *)d);
                __m128i b = _mm_loadu_si128((const __m128i *)p1);
                _mm_storeu_si128((__m128i *)d, _mm_avg_epu8(a, b));
            } else if (w == 8) {
                __m128i a = _mm_loadl_epi64((const __m128i *)d);
                __m128i b = _mm_loadl_epi64((const __m128i *)p1);
                _mm_storel_epi64((__m128i *)d, _mm_avg_epu8(a, b));
            } else {
                uint32_t x0 = h264_load_u32(d);
                uint32_t x1 = h264_load_u32(p1);
                __m128i avg = _mm_avg_epu8(_mm_cvtsi32_si128((int32_t)x0), _mm_cvtsi32_si128((int32_t)x1));
                h264_store_u32(d, (uint32_t)_mm_cvtsi128_si32(avg));
            }
        }
        return;
    }
#endif

    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst.data + d_off + r * d_str;
        const uint8_t *p1 = s1.data + r * w;
        for (int64_t c = 0; c < w; c++) {
            d[c] = h264_avg2_u8(d[c], p1[c]);
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static void h264_blend_bi_weighted_strided_avx2(
    uint8_t *dst, int64_t d_str, const uint8_t *s0, int64_t s0_str,
    const uint8_t *s1, int64_t s1_str, int64_t w, int64_t h,
    int32_t w0, int32_t w1, int32_t bias, int32_t sh_amt, int32_t off_comb) {
    if (w >= 8) {
        __m256i vw0 = _mm256_set1_epi32(w0);
        __m256i vw1 = _mm256_set1_epi32(w1);
        __m256i vbias = _mm256_set1_epi32(bias);
        __m256i voff = _mm256_set1_epi32(off_comb);
        __m128i vsh = _mm_cvtsi32_si128(sh_amt);
        for (int64_t r = 0; r < h; r++) {
            uint8_t *d = dst + r * d_str;
            const uint8_t *p0 = s0 + r * s0_str;
            const uint8_t *p1 = s1 + r * s1_str;
            for (int64_t c = 0; c < w; c += 8) {
                __m256i a = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(p0 + c)));
                __m256i b = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(p1 + c)));
                __m256i sum = _mm256_add_epi32(_mm256_mullo_epi32(a, vw0), _mm256_mullo_epi32(b, vw1));
                __m256i v = _mm256_add_epi32(_mm256_sra_epi32(_mm256_add_epi32(sum, vbias), vsh), voff);
                __m128i lo = _mm256_castsi256_si128(v);
                __m128i hi = _mm256_extracti128_si256(v, 1);
                __m128i p16 = _mm_packs_epi32(lo, hi);
                __m128i p8 = _mm_packus_epi16(p16, p16);
                _mm_storel_epi64((__m128i *)(d + c), p8);
            }
        }
        return;
    }
    if (w == 4) {
        __m128i vw0 = _mm_set1_epi32(w0);
        __m128i vw1 = _mm_set1_epi32(w1);
        __m128i vbias = _mm_set1_epi32(bias);
        __m128i voff = _mm_set1_epi32(off_comb);
        __m128i vsh = _mm_cvtsi32_si128(sh_amt);
        for (int64_t r = 0; r < h; r++) {
            uint8_t *d = dst + r * d_str;
            const uint8_t *p0 = s0 + r * s0_str;
            const uint8_t *p1 = s1 + r * s1_str;
            __m128i a = _mm_cvtepu8_epi32(_mm_cvtsi32_si128((int32_t)h264_load_u32(p0)));
            __m128i b = _mm_cvtepu8_epi32(_mm_cvtsi32_si128((int32_t)h264_load_u32(p1)));
            __m128i sum = _mm_add_epi32(_mm_mullo_epi32(a, vw0), _mm_mullo_epi32(b, vw1));
            __m128i v = _mm_add_epi32(_mm_sra_epi32(_mm_add_epi32(sum, vbias), vsh), voff);
            __m128i p16 = _mm_packs_epi32(v, v);
            __m128i p8 = _mm_packus_epi16(p16, p16);
            h264_store_u32(d, (uint32_t)_mm_cvtsi128_si32(p8));
        }
    }
}
#endif

void ktv_h264_blend_bi_weighted(
    ktv_bytes_rw dst, int64_t d_off, int64_t d_str,
    ktv_bytes_ro s0, ktv_bytes_ro s1, int64_t w, int64_t h,
    int32_t log_wd, int32_t w0, int32_t o0, int32_t w1, int32_t o1) {
    if (!dst.data || !s0.data || !s1.data || log_wd < 0 || log_wd > 7) return;
    if (!ktv_plane_bounds_ok(dst.len, d_off, d_str, w, h)) return;
    if (!ktv_plane_bounds_ok(s0.len, 0, w, w, h) || !ktv_plane_bounds_ok(s1.len, 0, w, w, h)) return;

    int32_t bias = 1 << (uint32_t)log_wd;
    int32_t sh_amt = log_wd + 1;
    int32_t off_comb = (o0 + o1 + 1) >> 1;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((w == 8 || w == 16) && (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_blend_bi_weighted_strided_avx2(dst.data + d_off, d_str, s0.data, w, s1.data, w, w, h, w0, w1, bias, sh_amt, off_comb);
        return;
    }
#endif

    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst.data + d_off + r * d_str;
        const uint8_t *p0 = s0.data + r * w;
        const uint8_t *p1 = s1.data + r * w;
        for (int64_t c = 0; c < w; c++) {
            int32_t v = (((int32_t)p0[c] * w0 + (int32_t)p1[c] * w1 + bias) >> (uint32_t)sh_amt) + off_comb;
            d[c] = h264_clamp_u8(v);
        }
    }
}

void ktv_h264_weight_plane_inplace(
    ktv_bytes_rw plane, int64_t off, int64_t str, int64_t w, int64_t h,
    int32_t log_wd, int32_t wt, int32_t bias_off) {
    if (!plane.data || log_wd < 0 || log_wd > 7) return;
    if (!ktv_plane_bounds_ok(plane.len, off, str, w, h)) return;
    int32_t bias = (log_wd >= 1) ? (1 << (uint32_t)(log_wd - 1)) : 0;

    for (int64_t r = 0; r < h; r++) {
        uint8_t *row = plane.data + off + r * str;
        if (log_wd >= 1) {
            uint32_t sh = (uint32_t)log_wd;
            for (int64_t c = 0; c < w; c++) {
                int32_t v = (((int32_t)row[c] * wt + bias) >> sh) + bias_off;
                row[c] = h264_clamp_u8(v);
            }
        } else {
            for (int64_t c = 0; c < w; c++) {
                row[c] = h264_clamp_u8((int32_t)row[c] * wt + bias_off);
            }
        }
    }
}

/* =========================================================================
 * 2. 4x4 & 8x8 Integer Inverse Transform + Add
 * ========================================================================= */

static void h264_idct4x4_add_scalar(uint8_t *dst, int64_t stride, const int32_t *c) {
    int32_t hor[16];
    for (int r = 0; r < 4; r++) {
        int b = r * 4;
        int32_t d0 = c[b], d1 = c[b + 1], d2 = c[b + 2], d3 = c[b + 3];
        int32_t e0 = d0 + d2, e1 = d0 - d2;
        int32_t e2 = (d1 >> 1) - d3, e3 = d1 + (d3 >> 1);
        hor[b] = e0 + e3;
        hor[b + 1] = e1 + e2;
        hor[b + 2] = e1 - e2;
        hor[b + 3] = e0 - e3;
    }
    for (int col = 0; col < 4; col++) {
        int32_t g0 = hor[col], g1 = hor[4 + col], g2 = hor[8 + col], g3 = hor[12 + col];
        int32_t h0 = g0 + g2, h1 = g0 - g2;
        int32_t h2 = (g1 >> 1) - g3, h3 = g1 + (g3 >> 1);
        dst[col] = h264_clamp_u8((int32_t)dst[col] + ((h0 + h3 + 32) >> 6));
        dst[stride + col] = h264_clamp_u8((int32_t)dst[stride + col] + ((h1 + h2 + 32) >> 6));
        dst[2 * stride + col] = h264_clamp_u8((int32_t)dst[2 * stride + col] + ((h1 - h2 + 32) >> 6));
        dst[3 * stride + col] = h264_clamp_u8((int32_t)dst[3 * stride + col] + ((h0 - h3 + 32) >> 6));
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_SSE2 static inline void h264_transpose4x4_i32_sse2(__m128i *r0, __m128i *r1, __m128i *r2, __m128i *r3) {
    __m128i t0 = _mm_unpacklo_epi32(*r0, *r1);
    __m128i t1 = _mm_unpacklo_epi32(*r2, *r3);
    __m128i t2 = _mm_unpackhi_epi32(*r0, *r1);
    __m128i t3 = _mm_unpackhi_epi32(*r2, *r3);
    *r0 = _mm_unpacklo_epi64(t0, t1);
    *r1 = _mm_unpackhi_epi64(t0, t1);
    *r2 = _mm_unpacklo_epi64(t2, t3);
    *r3 = _mm_unpackhi_epi64(t2, t3);
}

H264_TARGET_SSE2 static inline void h264_idct4_1d_sse2(__m128i *d0, __m128i *d1, __m128i *d2, __m128i *d3) {
    __m128i e0 = _mm_add_epi32(*d0, *d2);
    __m128i e1 = _mm_sub_epi32(*d0, *d2);
    __m128i e2 = _mm_sub_epi32(_mm_srai_epi32(*d1, 1), *d3);
    __m128i e3 = _mm_add_epi32(*d1, _mm_srai_epi32(*d3, 1));
    *d0 = _mm_add_epi32(e0, e3);
    *d1 = _mm_add_epi32(e1, e2);
    *d2 = _mm_sub_epi32(e1, e2);
    *d3 = _mm_sub_epi32(e0, e3);
}

H264_TARGET_SSE2 static void h264_idct4x4_add_sse2(uint8_t *dst, int64_t stride, const int32_t *c) {
    __m128i r0 = _mm_loadu_si128((const __m128i *)(c));
    __m128i r1 = _mm_loadu_si128((const __m128i *)(c + 4));
    __m128i r2 = _mm_loadu_si128((const __m128i *)(c + 8));
    __m128i r3 = _mm_loadu_si128((const __m128i *)(c + 12));

    h264_transpose4x4_i32_sse2(&r0, &r1, &r2, &r3);
    h264_idct4_1d_sse2(&r0, &r1, &r2, &r3);
    h264_transpose4x4_i32_sse2(&r0, &r1, &r2, &r3);
    h264_idct4_1d_sse2(&r0, &r1, &r2, &r3);

    __m128i rnd = _mm_set1_epi32(32);
    __m128i zero = _mm_setzero_si128();
    __m128i rows[4] = {r0, r1, r2, r3};
    for (int r = 0; r < 4; r++) {
        __m128i res = _mm_srai_epi32(_mm_add_epi32(rows[r], rnd), 6);
        uint32_t px = 0;
        memcpy(&px, dst + r * stride, 4);
        __m128i p = _mm_unpacklo_epi16(_mm_unpacklo_epi8(_mm_cvtsi32_si128((int32_t)px), zero), zero);
        __m128i sum = _mm_add_epi32(p, res);
        __m128i p16 = _mm_packs_epi32(sum, zero);
        __m128i p8 = _mm_packus_epi16(p16, zero);
        uint32_t out = (uint32_t)_mm_cvtsi128_si32(p8);
        memcpy(dst + r * stride, &out, 4);
    }
}
#endif

void ktv_h264_idct4x4_add_inplace(ktv_bytes_rw plane, int64_t off, int64_t stride, ktv_i32_ro c) {
    if (!plane.data || !c.data || c.len < 16) return;
    if (!ktv_plane_bounds_ok(plane.len, off, stride, 4, 4)) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (ktv_simd_active_caps() != 0) {
        h264_idct4x4_add_sse2(plane.data + off, stride, c.data);
        return;
    }
#endif
    h264_idct4x4_add_scalar(plane.data + off, stride, c.data);
}

static void h264_idct8_1d_scalar(
    int32_t d0, int32_t d1, int32_t d2, int32_t d3, int32_t d4, int32_t d5, int32_t d6, int32_t d7, int32_t *out) {
    int32_t e0 = d0 + d4, e2 = d0 - d4;
    int32_t e4 = (d2 >> 1) - d6, e6 = d2 + (d6 >> 1);
    int32_t f0 = e0 + e6, f2 = e2 + e4, f4 = e2 - e4, f6 = e0 - e6;

    int32_t e1 = -d3 + d5 - d7 - (d7 >> 1);
    int32_t e3 = d1 + d7 - d3 - (d3 >> 1);
    int32_t e5 = -d1 + d7 + d5 + (d5 >> 1);
    int32_t e7 = d3 + d5 + d1 + (d1 >> 1);
    int32_t f1 = (e7 >> 2) + e1;
    int32_t f3 = e3 + (e5 >> 2);
    int32_t f5 = (e3 >> 2) - e5;
    int32_t f7 = e7 - (e1 >> 2);

    out[0] = f0 + f7;
    out[1] = f2 + f5;
    out[2] = f4 + f3;
    out[3] = f6 + f1;
    out[4] = f6 - f1;
    out[5] = f4 - f3;
    out[6] = f2 - f5;
    out[7] = f0 - f7;
}

static void h264_idct8x8_add_scalar(uint8_t *dst, int64_t stride, const int32_t *c) {
    int32_t hor[64];
    int32_t tmp[8];
    for (int r = 0; r < 8; r++) {
        int b = r * 8;
        h264_idct8_1d_scalar(c[b], c[b + 1], c[b + 2], c[b + 3], c[b + 4], c[b + 5], c[b + 6], c[b + 7], hor + b);
    }
    for (int col = 0; col < 8; col++) {
        h264_idct8_1d_scalar(hor[col], hor[8 + col], hor[16 + col], hor[24 + col],
                             hor[32 + col], hor[40 + col], hor[48 + col], hor[56 + col], tmp);
        for (int r = 0; r < 8; r++) {
            uint8_t *p = dst + r * stride + col;
            *p = h264_clamp_u8((int32_t)*p + ((tmp[r] + 32) >> 6));
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static inline void h264_transpose8x8_i32_avx2(__m256i r[8]) {
    __m256i t0 = _mm256_unpacklo_epi32(r[0], r[1]);
    __m256i t1 = _mm256_unpackhi_epi32(r[0], r[1]);
    __m256i t2 = _mm256_unpacklo_epi32(r[2], r[3]);
    __m256i t3 = _mm256_unpackhi_epi32(r[2], r[3]);
    __m256i t4 = _mm256_unpacklo_epi32(r[4], r[5]);
    __m256i t5 = _mm256_unpackhi_epi32(r[4], r[5]);
    __m256i t6 = _mm256_unpacklo_epi32(r[6], r[7]);
    __m256i t7 = _mm256_unpackhi_epi32(r[6], r[7]);

    __m256i u0 = _mm256_unpacklo_epi64(t0, t2);
    __m256i u1 = _mm256_unpackhi_epi64(t0, t2);
    __m256i u2 = _mm256_unpacklo_epi64(t1, t3);
    __m256i u3 = _mm256_unpackhi_epi64(t1, t3);
    __m256i u4 = _mm256_unpacklo_epi64(t4, t6);
    __m256i u5 = _mm256_unpackhi_epi64(t4, t6);
    __m256i u6 = _mm256_unpacklo_epi64(t5, t7);
    __m256i u7 = _mm256_unpackhi_epi64(t5, t7);

    r[0] = _mm256_permute2x128_si256(u0, u4, 0x20);
    r[1] = _mm256_permute2x128_si256(u1, u5, 0x20);
    r[2] = _mm256_permute2x128_si256(u2, u6, 0x20);
    r[3] = _mm256_permute2x128_si256(u3, u7, 0x20);
    r[4] = _mm256_permute2x128_si256(u0, u4, 0x31);
    r[5] = _mm256_permute2x128_si256(u1, u5, 0x31);
    r[6] = _mm256_permute2x128_si256(u2, u6, 0x31);
    r[7] = _mm256_permute2x128_si256(u3, u7, 0x31);
}

H264_TARGET_AVX2 static inline void h264_idct8_1d_avx2(__m256i r[8]) {
    __m256i d0 = r[0], d1 = r[1], d2 = r[2], d3 = r[3];
    __m256i d4 = r[4], d5 = r[5], d6 = r[6], d7 = r[7];

    __m256i e0 = _mm256_add_epi32(d0, d4);
    __m256i e2 = _mm256_sub_epi32(d0, d4);
    __m256i e4 = _mm256_sub_epi32(_mm256_srai_epi32(d2, 1), d6);
    __m256i e6 = _mm256_add_epi32(d2, _mm256_srai_epi32(d6, 1));
    __m256i f0 = _mm256_add_epi32(e0, e6);
    __m256i f2 = _mm256_add_epi32(e2, e4);
    __m256i f4 = _mm256_sub_epi32(e2, e4);
    __m256i f6 = _mm256_sub_epi32(e0, e6);

    __m256i e1 = _mm256_sub_epi32(_mm256_sub_epi32(d5, d3), _mm256_add_epi32(d7, _mm256_srai_epi32(d7, 1)));
    __m256i e3 = _mm256_sub_epi32(_mm256_add_epi32(d1, d7), _mm256_add_epi32(d3, _mm256_srai_epi32(d3, 1)));
    __m256i e5 = _mm256_add_epi32(_mm256_sub_epi32(d7, d1), _mm256_add_epi32(d5, _mm256_srai_epi32(d5, 1)));
    __m256i e7 = _mm256_add_epi32(_mm256_add_epi32(d3, d5), _mm256_add_epi32(d1, _mm256_srai_epi32(d1, 1)));

    __m256i f1 = _mm256_add_epi32(_mm256_srai_epi32(e7, 2), e1);
    __m256i f3 = _mm256_add_epi32(e3, _mm256_srai_epi32(e5, 2));
    __m256i f5 = _mm256_sub_epi32(_mm256_srai_epi32(e3, 2), e5);
    __m256i f7 = _mm256_sub_epi32(e7, _mm256_srai_epi32(e1, 2));

    r[0] = _mm256_add_epi32(f0, f7);
    r[1] = _mm256_add_epi32(f2, f5);
    r[2] = _mm256_add_epi32(f4, f3);
    r[3] = _mm256_add_epi32(f6, f1);
    r[4] = _mm256_sub_epi32(f6, f1);
    r[5] = _mm256_sub_epi32(f4, f3);
    r[6] = _mm256_sub_epi32(f2, f5);
    r[7] = _mm256_sub_epi32(f0, f7);
}

H264_TARGET_AVX2 static void h264_idct8x8_add_avx2(uint8_t *dst, int64_t stride, const int32_t *c) {
    __m256i r[8];
    for (int i = 0; i < 8; i++) {
        r[i] = _mm256_loadu_si256((const __m256i *)(c + i * 8));
    }
    h264_transpose8x8_i32_avx2(r);
    h264_idct8_1d_avx2(r);
    h264_transpose8x8_i32_avx2(r);
    h264_idct8_1d_avx2(r);

    __m256i rnd = _mm256_set1_epi32(32);
    for (int i = 0; i < 8; i++) {
        __m256i res = _mm256_srai_epi32(_mm256_add_epi32(r[i], rnd), 6);
        __m256i p = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(dst + i * stride)));
        __m256i sum = _mm256_add_epi32(p, res);
        __m128i lo = _mm256_castsi256_si128(sum);
        __m128i hi = _mm256_extracti128_si256(sum, 1);
        __m128i p16 = _mm_packs_epi32(lo, hi);
        __m128i p8 = _mm_packus_epi16(p16, p16);
        _mm_storel_epi64((__m128i *)(dst + i * stride), p8);
    }
}
#endif

void ktv_h264_idct8x8_add_inplace(ktv_bytes_rw plane, int64_t off, int64_t stride, ktv_i32_ro c) {
    if (!plane.data || !c.data || c.len < 64) return;
    if (!ktv_plane_bounds_ok(plane.len, off, stride, 8, 8)) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_idct8x8_add_avx2(plane.data + off, stride, c.data);
        return;
    }
#endif
    h264_idct8x8_add_scalar(plane.data + off, stride, c.data);
}

/* =========================================================================
 * 3. Luma & Chroma Deblocking Filter Edge Loops (bS = 1..4)
 * ========================================================================= */

static inline int32_t h264_abs_diff(uint8_t a, uint8_t b) {
    int32_t d = (int32_t)a - (int32_t)b;
    return d < 0 ? -d : d;
}

static inline int32_t h264_iclip(int32_t v, int32_t lo, int32_t hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline void h264_deblock_normal_tap(
    uint8_t p2_u, uint8_t *p1_u, uint8_t *p0_u, uint8_t *q0_u, uint8_t *q1_u, uint8_t q2_u,
    int32_t alpha, int32_t beta, int32_t tc0) {
    if (h264_abs_diff(*p0_u, *q0_u) >= alpha) return;
    if (h264_abs_diff(*p1_u, *p0_u) >= beta || h264_abs_diff(*q1_u, *q0_u) >= beta) return;

    int32_t p2 = p2_u, p1 = *p1_u, p0 = *p0_u, q0 = *q0_u, q1 = *q1_u, q2 = q2_u;
    int32_t tc = tc0;
    int32_t p0q0_half = (p0 + q0 + 1) >> 1;
    if (h264_abs_diff(p2_u, *p0_u) < beta) {
        int32_t dp1 = h264_iclip((p2 + p0q0_half - (p1 << 1)) >> 1, -tc0, tc0);
        *p1_u = h264_clamp_u8(p1 + dp1);
        tc += 1;
    }
    if (h264_abs_diff(q2_u, *q0_u) < beta) {
        int32_t dq1 = h264_iclip((q2 + p0q0_half - (q1 << 1)) >> 1, -tc0, tc0);
        *q1_u = h264_clamp_u8(q1 + dq1);
        tc += 1;
    }
    int32_t delta = h264_iclip(((q0 - p0) * 4 + (p1 - q1) + 4) >> 3, -tc, tc);
    *p0_u = h264_clamp_u8(p0 + delta);
    *q0_u = h264_clamp_u8(q0 - delta);
}

static inline void h264_deblock_strong_side_c(
    int32_t v0, int32_t v1, int32_t v2, int32_t v3, int32_t o0, int32_t o1,
    int32_t small_gap, int32_t beta, uint8_t *out0, uint8_t *out1, uint8_t *out2) {
    int32_t diff2 = v2 - v0;
    if (diff2 < 0) diff2 = -diff2;
    if (small_gap && diff2 < beta) {
        *out0 = (uint8_t)((v2 + 2 * v1 + 2 * v0 + 2 * o0 + o1 + 4) >> 3);
        *out1 = (uint8_t)((v2 + v1 + v0 + o0 + 2) >> 2);
        *out2 = (uint8_t)((2 * v3 + 3 * v2 + v1 + v0 + o0 + 4) >> 3);
    } else {
        *out0 = (uint8_t)((2 * v1 + v0 + o1 + 2) >> 2);
        *out1 = (uint8_t)v1;
        *out2 = (uint8_t)v2;
    }
}

static inline void h264_deblock_strong_tap(
    uint8_t p3_u, uint8_t *p2_u, uint8_t *p1_u, uint8_t *p0_u,
    uint8_t *q0_u, uint8_t *q1_u, uint8_t *q2_u, uint8_t q3_u,
    int32_t alpha, int32_t beta) {
    if (h264_abs_diff(*p0_u, *q0_u) >= alpha) return;
    if (h264_abs_diff(*p1_u, *p0_u) >= beta || h264_abs_diff(*q1_u, *q0_u) >= beta) return;

    int32_t small_gap = h264_abs_diff(*p0_u, *q0_u) < ((alpha >> 2) + 2);
    int32_t p3 = p3_u, p2 = *p2_u, p1 = *p1_u, p0 = *p0_u;
    int32_t q0 = *q0_u, q1 = *q1_u, q2 = *q2_u, q3 = q3_u;
    uint8_t np0, np1, np2, nq0, nq1, nq2;
    h264_deblock_strong_side_c(p0, p1, p2, p3, q0, q1, small_gap, beta, &np0, &np1, &np2);
    h264_deblock_strong_side_c(q0, q1, q2, q3, p0, p1, small_gap, beta, &nq0, &nq1, &nq2);
    *p2_u = np2;
    *p1_u = np1;
    *p0_u = np0;
    *q0_u = nq0;
    *q1_u = nq1;
    *q2_u = nq2;
}

static const uint8_t k_h264_deblock_tc0[156] = {
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0,
    0, 0, 1, 0, 0, 1, 0, 0, 1, 0, 0, 1,
    0, 1, 1, 0, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 2, 1, 1, 2, 1, 1, 2, 1, 1, 2,
    1, 2, 3, 1, 2, 3,
    2, 2, 3,
    2, 2, 4,
    2, 3, 4, 2, 3, 4,
    3, 3, 5,
    3, 4, 6, 3, 4, 6,
    4, 5, 7,
    4, 5, 8,
    4, 6, 9,
    5, 7, 10,
    6, 8, 11,
    6, 8, 13,
    7, 10, 14,
    8, 11, 16,
    9, 12, 18,
    10, 13, 20,
    11, 15, 23,
    13, 17, 25,
};

static inline int32_t h264_deblock_tc0_lookup(int32_t idx_a, int32_t bsk) {
    if (idx_a < 0 || idx_a >= 52 || bsk < 1 || bsk > 3) return 0;
    return (int32_t)k_h264_deblock_tc0[idx_a * 3 + (bsk - 1)];
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static inline void h264_transpose_8x8_u8(
    __m128i r0, __m128i r1, __m128i r2, __m128i r3,
    __m128i r4, __m128i r5, __m128i r6, __m128i r7,
    __m128i *c01, __m128i *c23, __m128i *c45, __m128i *c67) {
    __m128i t0 = _mm_unpacklo_epi8(r0, r1);
    __m128i t1 = _mm_unpacklo_epi8(r2, r3);
    __m128i t2 = _mm_unpacklo_epi8(r4, r5);
    __m128i t3 = _mm_unpacklo_epi8(r6, r7);
    __m128i u0 = _mm_unpacklo_epi16(t0, t1);
    __m128i u1 = _mm_unpackhi_epi16(t0, t1);
    __m128i u2 = _mm_unpacklo_epi16(t2, t3);
    __m128i u3 = _mm_unpackhi_epi16(t2, t3);
    *c01 = _mm_unpacklo_epi32(u0, u2);
    *c23 = _mm_unpackhi_epi32(u0, u2);
    if (c45) *c45 = _mm_unpacklo_epi32(u1, u3);
    if (c67) *c67 = _mm_unpackhi_epi32(u1, u3);
}

H264_TARGET_AVX2 static inline void h264_load_16x6_transposed_avx2(
    const uint8_t *ro_ptr, int64_t str,
    __m128i *p2, __m128i *p1, __m128i *p0, __m128i *q0, __m128i *q1, __m128i *q2) {
    __m128i r[16];
    for (int i = 0; i < 16; i++) {
        const uint8_t *w = ro_ptr + i * str;
        r[i] = _mm_insert_epi16(_mm_cvtsi32_si128((int32_t)h264_load_u32(w)), (int32_t)h264_load_u16(w + 4), 2);
    }
    __m128i t01, t23, t45, b01, b23, b45;
    h264_transpose_8x8_u8(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7], &t01, &t23, &t45, NULL);
    h264_transpose_8x8_u8(r[8], r[9], r[10], r[11], r[12], r[13], r[14], r[15], &b01, &b23, &b45, NULL);
    *p2 = _mm_unpacklo_epi64(t01, b01);
    *p1 = _mm_unpackhi_epi64(t01, b01);
    *p0 = _mm_unpacklo_epi64(t23, b23);
    *q0 = _mm_unpackhi_epi64(t23, b23);
    *q1 = _mm_unpacklo_epi64(t45, b45);
    *q2 = _mm_unpackhi_epi64(t45, b45);
}

H264_TARGET_AVX2 static inline void h264_load_16x8_transposed_avx2(
    const uint8_t *ro_ptr, int64_t str,
    __m128i *p3, __m128i *p2, __m128i *p1, __m128i *p0,
    __m128i *q0, __m128i *q1, __m128i *q2, __m128i *q3) {
    __m128i r[16];
    for (int i = 0; i < 16; i++) {
        r[i] = _mm_loadl_epi64((const __m128i *)(ro_ptr + i * str));
    }
    __m128i t01, t23, t45, t67, b01, b23, b45, b67;
    h264_transpose_8x8_u8(r[0], r[1], r[2], r[3], r[4], r[5], r[6], r[7], &t01, &t23, &t45, &t67);
    h264_transpose_8x8_u8(r[8], r[9], r[10], r[11], r[12], r[13], r[14], r[15], &b01, &b23, &b45, &b67);
    *p3 = _mm_unpacklo_epi64(t01, b01);
    *p2 = _mm_unpackhi_epi64(t01, b01);
    *p1 = _mm_unpacklo_epi64(t23, b23);
    *p0 = _mm_unpackhi_epi64(t23, b23);
    *q0 = _mm_unpacklo_epi64(t45, b45);
    *q1 = _mm_unpackhi_epi64(t45, b45);
    *q2 = _mm_unpacklo_epi64(t67, b67);
    *q3 = _mm_unpackhi_epi64(t67, b67);
}

H264_TARGET_AVX2 static inline void h264_store_16x4_transposed_avx2(
    uint8_t *dst_col1, int64_t str, __m128i np1, __m128i np0, __m128i nq0, __m128i nq1) {
    __m128i a0 = _mm_unpacklo_epi8(np1, np0);
    __m128i a1 = _mm_unpackhi_epi8(np1, np0);
    __m128i b0 = _mm_unpacklo_epi8(nq0, nq1);
    __m128i b1 = _mm_unpackhi_epi8(nq0, nq1);
    __m128i w[4] = {
        _mm_unpacklo_epi16(a0, b0),
        _mm_unpackhi_epi16(a0, b0),
        _mm_unpacklo_epi16(a1, b1),
        _mm_unpackhi_epi16(a1, b1),
    };
    for (int g = 0; g < 4; g++) {
        uint8_t *p = dst_col1 + (g * 4) * str;
        h264_store_u32(p + 0 * str, (uint32_t)_mm_cvtsi128_si32(w[g]));
        h264_store_u32(p + 1 * str, (uint32_t)_mm_extract_epi32(w[g], 1));
        h264_store_u32(p + 2 * str, (uint32_t)_mm_extract_epi32(w[g], 2));
        h264_store_u32(p + 3 * str, (uint32_t)_mm_extract_epi32(w[g], 3));
    }
}

H264_TARGET_AVX2 static inline void h264_deblock_luma_normal_vec_avx2(
    __m128i vp2, __m128i vp1, __m128i vp0, __m128i vq0, __m128i vq1, __m128i vq2,
    int32_t alpha, int32_t beta, __m256i vtc0, __m256i vmask_bs,
    __m128i *out_p1, __m128i *out_p0, __m128i *out_q0, __m128i *out_q1) {
    __m256i p2 = _mm256_cvtepu8_epi16(vp2);
    __m256i p1 = _mm256_cvtepu8_epi16(vp1);
    __m256i p0 = _mm256_cvtepu8_epi16(vp0);
    __m256i q0 = _mm256_cvtepu8_epi16(vq0);
    __m256i q1 = _mm256_cvtepu8_epi16(vq1);
    __m256i q2 = _mm256_cvtepu8_epi16(vq2);

    __m256i valpha = _mm256_set1_epi16((int16_t)alpha);
    __m256i vbeta = _mm256_set1_epi16((int16_t)beta);
    __m256i vntc0 = _mm256_sub_epi16(_mm256_setzero_si256(), vtc0);
    __m256i vone = _mm256_set1_epi16(1);

    __m256i m_p0q0 = _mm256_cmpgt_epi16(valpha, _mm256_abs_epi16(_mm256_sub_epi16(p0, q0)));
    __m256i m_p1p0 = _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(p1, p0)));
    __m256i m_q1q0 = _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(q1, q0)));
    __m256i mask = _mm256_and_si256(vmask_bs, _mm256_and_si256(m_p0q0, _mm256_and_si256(m_p1p0, m_q1q0)));

    __m256i m_p2 = _mm256_and_si256(mask, _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(p2, p0))));
    __m256i m_q2 = _mm256_and_si256(mask, _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(q2, q0))));

    __m256i p0q0_half = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(p0, q0), vone), 1);

    __m256i dp1_raw = _mm256_srai_epi16(_mm256_sub_epi16(_mm256_add_epi16(p2, p0q0_half), _mm256_slli_epi16(p1, 1)), 1);
    __m256i dp1 = _mm256_max_epi16(vntc0, _mm256_min_epi16(vtc0, dp1_raw));
    __m256i np1 = _mm256_blendv_epi8(p1, _mm256_add_epi16(p1, dp1), m_p2);

    __m256i dq1_raw = _mm256_srai_epi16(_mm256_sub_epi16(_mm256_add_epi16(q2, p0q0_half), _mm256_slli_epi16(q1, 1)), 1);
    __m256i dq1 = _mm256_max_epi16(vntc0, _mm256_min_epi16(vtc0, dq1_raw));
    __m256i nq1 = _mm256_blendv_epi8(q1, _mm256_add_epi16(q1, dq1), m_q2);

    __m256i tc = _mm256_sub_epi16(vtc0, _mm256_add_epi16(m_p2, m_q2));
    __m256i ntc = _mm256_sub_epi16(_mm256_setzero_si256(), tc);

    __m256i d_raw = _mm256_add_epi16(_mm256_slli_epi16(_mm256_sub_epi16(q0, p0), 2),
                                     _mm256_add_epi16(_mm256_sub_epi16(p1, q1), _mm256_set1_epi16(4)));
    __m256i delta = _mm256_max_epi16(ntc, _mm256_min_epi16(tc, _mm256_srai_epi16(d_raw, 3)));
    __m256i np0 = _mm256_blendv_epi8(p0, _mm256_add_epi16(p0, delta), mask);
    __m256i nq0 = _mm256_blendv_epi8(q0, _mm256_sub_epi16(q0, delta), mask);

    *out_p1 = h264_pack_i16_to_u8_avx2(np1);
    *out_p0 = h264_pack_i16_to_u8_avx2(np0);
    *out_q0 = h264_pack_i16_to_u8_avx2(nq0);
    *out_q1 = h264_pack_i16_to_u8_avx2(nq1);
}

H264_TARGET_AVX2 static void h264_deblock_h_luma_normal_16_avx2(
    const uint8_t *rm3, uint8_t *rm2, uint8_t *rm1, uint8_t *r0, uint8_t *rp1, const uint8_t *rp2,
    int32_t alpha, int32_t beta, int32_t tc0) {
    __m128i np1, np0, nq0, nq1;
    h264_deblock_luma_normal_vec_avx2(
        _mm_loadu_si128((const __m128i *)rm3),
        _mm_loadu_si128((const __m128i *)rm2),
        _mm_loadu_si128((const __m128i *)rm1),
        _mm_loadu_si128((const __m128i *)r0),
        _mm_loadu_si128((const __m128i *)rp1),
        _mm_loadu_si128((const __m128i *)rp2),
        alpha, beta, _mm256_set1_epi16((int16_t)tc0), _mm256_set1_epi16(-1),
        &np1, &np0, &nq0, &nq1);
    _mm_storeu_si128((__m128i *)rm2, np1);
    _mm_storeu_si128((__m128i *)rm1, np0);
    _mm_storeu_si128((__m128i *)r0, nq0);
    _mm_storeu_si128((__m128i *)rp1, nq1);
}

H264_TARGET_AVX2 static inline void h264_deblock_strong_side_avx2(
    __m256i v0, __m256i v1, __m256i v2, __m256i v3, __m256i o0, __m256i o1,
    __m256i mask, __m256i sg_mask, __m256i vbeta,
    __m128i *out0, __m128i *out1, __m128i *out2) {
    __m256i cond = _mm256_and_si256(sg_mask, _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(v2, v0))));
    __m256i v01 = _mm256_add_epi16(v0, v1);
    __m256i s_sum = _mm256_add_epi16(v01, _mm256_add_epi16(v2, o0));
    __m256i c2 = _mm256_set1_epi16(2);
    __m256i c4 = _mm256_set1_epi16(4);
    __m256i n1_sg = _mm256_srai_epi16(_mm256_add_epi16(s_sum, c2), 2);
    __m256i n0_sg = _mm256_srai_epi16(
        _mm256_add_epi16(_mm256_add_epi16(s_sum, v01), _mm256_add_epi16(_mm256_add_epi16(o0, o1), c4)), 3);
    __m256i n2_sg = _mm256_srai_epi16(
        _mm256_add_epi16(_mm256_add_epi16(s_sum, _mm256_slli_epi16(_mm256_add_epi16(v3, v2), 1)), c4), 3);
    __m256i n0_wk = _mm256_srai_epi16(
        _mm256_add_epi16(_mm256_add_epi16(_mm256_slli_epi16(v1, 1), v0), _mm256_add_epi16(o1, c2)), 2);

    __m256i res0 = _mm256_blendv_epi8(v0, _mm256_blendv_epi8(n0_wk, n0_sg, cond), mask);
    __m256i res1 = _mm256_blendv_epi8(v1, n1_sg, cond);
    __m256i res2 = _mm256_blendv_epi8(v2, n2_sg, cond);
    *out0 = h264_pack_i16_to_u8_avx2(res0);
    *out1 = h264_pack_i16_to_u8_avx2(res1);
    *out2 = h264_pack_i16_to_u8_avx2(res2);
}

H264_TARGET_AVX2 static void h264_deblock_luma_strong_vec_avx2(
    __m128i vp3, __m128i vp2, __m128i vp1, __m128i vp0,
    __m128i vq0, __m128i vq1, __m128i vq2, __m128i vq3,
    int32_t alpha, int32_t beta,
    __m128i *out_p2, __m128i *out_p1, __m128i *out_p0,
    __m128i *out_q0, __m128i *out_q1, __m128i *out_q2) {
    __m256i p3 = _mm256_cvtepu8_epi16(vp3);
    __m256i p2 = _mm256_cvtepu8_epi16(vp2);
    __m256i p1 = _mm256_cvtepu8_epi16(vp1);
    __m256i p0 = _mm256_cvtepu8_epi16(vp0);
    __m256i q0 = _mm256_cvtepu8_epi16(vq0);
    __m256i q1 = _mm256_cvtepu8_epi16(vq1);
    __m256i q2 = _mm256_cvtepu8_epi16(vq2);
    __m256i q3 = _mm256_cvtepu8_epi16(vq3);

    __m256i valpha = _mm256_set1_epi16((int16_t)alpha);
    __m256i vbeta = _mm256_set1_epi16((int16_t)beta);
    __m256i vsg = _mm256_set1_epi16((int16_t)((alpha >> 2) + 2));

    __m256i diff_p0q0 = _mm256_abs_epi16(_mm256_sub_epi16(p0, q0));
    __m256i m_p0q0 = _mm256_cmpgt_epi16(valpha, diff_p0q0);
    __m256i m_p1p0 = _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(p1, p0)));
    __m256i m_q1q0 = _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(q1, q0)));
    __m256i mask = _mm256_and_si256(m_p0q0, _mm256_and_si256(m_p1p0, m_q1q0));
    __m256i sg_mask = _mm256_and_si256(mask, _mm256_cmpgt_epi16(vsg, diff_p0q0));

    h264_deblock_strong_side_avx2(p0, p1, p2, p3, q0, q1, mask, sg_mask, vbeta, out_p0, out_p1, out_p2);
    h264_deblock_strong_side_avx2(q0, q1, q2, q3, p0, p1, mask, sg_mask, vbeta, out_q0, out_q1, out_q2);
}

H264_TARGET_AVX2 static void h264_deblock_h_luma_strong_16_avx2(
    const uint8_t *rm4, uint8_t *rm3, uint8_t *rm2, uint8_t *rm1,
    uint8_t *r0, uint8_t *rp1, uint8_t *rp2, const uint8_t *rp3,
    int32_t alpha, int32_t beta) {
    __m128i np2, np1, np0, nq0, nq1, nq2;
    h264_deblock_luma_strong_vec_avx2(
        _mm_loadu_si128((const __m128i *)rm4),
        _mm_loadu_si128((const __m128i *)rm3),
        _mm_loadu_si128((const __m128i *)rm2),
        _mm_loadu_si128((const __m128i *)rm1),
        _mm_loadu_si128((const __m128i *)r0),
        _mm_loadu_si128((const __m128i *)rp1),
        _mm_loadu_si128((const __m128i *)rp2),
        _mm_loadu_si128((const __m128i *)rp3),
        alpha, beta, &np2, &np1, &np0, &nq0, &nq1, &nq2);
    _mm_storeu_si128((__m128i *)rm3, np2);
    _mm_storeu_si128((__m128i *)rm2, np1);
    _mm_storeu_si128((__m128i *)rm1, np0);
    _mm_storeu_si128((__m128i *)r0, nq0);
    _mm_storeu_si128((__m128i *)rp1, nq1);
    _mm_storeu_si128((__m128i *)rp2, nq2);
}

H264_TARGET_AVX2 static void h264_deblock_v_luma_strong_16_avx2(
    uint8_t *plane_data, int64_t ro, int64_t str, int32_t alpha, int32_t beta) {
    __m128i p3, p2, p1, p0, q0, q1, q2, q3, np2, np1, np0, nq0, nq1, nq2;
    h264_load_16x8_transposed_avx2(plane_data + ro, str, &p3, &p2, &p1, &p0, &q0, &q1, &q2, &q3);
    h264_deblock_luma_strong_vec_avx2(
        p3, p2, p1, p0, q0, q1, q2, q3, alpha, beta, &np2, &np1, &np0, &nq0, &nq1, &nq2);
    h264_store_16x4_transposed_avx2(plane_data + ro + 1, str, np2, np1, np0, nq0);
    __m128i c0 = _mm_unpacklo_epi8(nq1, nq2);
    __m128i c1 = _mm_unpackhi_epi8(nq1, nq2);
    uint8_t *dst5 = plane_data + ro + 5;
    h264_store_u16(dst5 + 0 * str, (uint16_t)_mm_cvtsi128_si32(c0));
    h264_store_u16(dst5 + 1 * str, (uint16_t)_mm_extract_epi16(c0, 1));
    h264_store_u16(dst5 + 2 * str, (uint16_t)_mm_extract_epi16(c0, 2));
    h264_store_u16(dst5 + 3 * str, (uint16_t)_mm_extract_epi16(c0, 3));
    h264_store_u16(dst5 + 4 * str, (uint16_t)_mm_extract_epi16(c0, 4));
    h264_store_u16(dst5 + 5 * str, (uint16_t)_mm_extract_epi16(c0, 5));
    h264_store_u16(dst5 + 6 * str, (uint16_t)_mm_extract_epi16(c0, 6));
    h264_store_u16(dst5 + 7 * str, (uint16_t)_mm_extract_epi16(c0, 7));
    h264_store_u16(dst5 + 8 * str, (uint16_t)_mm_cvtsi128_si32(c1));
    h264_store_u16(dst5 + 9 * str, (uint16_t)_mm_extract_epi16(c1, 1));
    h264_store_u16(dst5 + 10 * str, (uint16_t)_mm_extract_epi16(c1, 2));
    h264_store_u16(dst5 + 11 * str, (uint16_t)_mm_extract_epi16(c1, 3));
    h264_store_u16(dst5 + 12 * str, (uint16_t)_mm_extract_epi16(c1, 4));
    h264_store_u16(dst5 + 13 * str, (uint16_t)_mm_extract_epi16(c1, 5));
    h264_store_u16(dst5 + 14 * str, (uint16_t)_mm_extract_epi16(c1, 6));
    h264_store_u16(dst5 + 15 * str, (uint16_t)_mm_extract_epi16(c1, 7));
}

H264_TARGET_AVX2 static inline void h264_deblock_chroma_vec_avx2(
    __m128i vp1, __m128i vp0, __m128i vq0, __m128i vq1,
    __m256i valpha, __m256i vbeta, __m256i vtc0, __m256i vmask_bs, __m256i vis_strong,
    __m128i *out_p0, __m128i *out_q0) {
    __m256i p1 = _mm256_cvtepu8_epi16(vp1);
    __m256i p0 = _mm256_cvtepu8_epi16(vp0);
    __m256i q0 = _mm256_cvtepu8_epi16(vq0);
    __m256i q1 = _mm256_cvtepu8_epi16(vq1);

    __m256i m_p0q0 = _mm256_cmpgt_epi16(valpha, _mm256_abs_epi16(_mm256_sub_epi16(p0, q0)));
    __m256i m_p1p0 = _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(p1, p0)));
    __m256i m_q1q0 = _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(q1, q0)));
    __m256i mask = _mm256_and_si256(vmask_bs, _mm256_and_si256(m_p0q0, _mm256_and_si256(m_p1p0, m_q1q0)));

    __m256i tc = _mm256_add_epi16(vtc0, _mm256_set1_epi16(1));
    __m256i ntc = _mm256_sub_epi16(_mm256_setzero_si256(), tc);
    __m256i d_raw = _mm256_add_epi16(_mm256_slli_epi16(_mm256_sub_epi16(q0, p0), 2),
                                     _mm256_add_epi16(_mm256_sub_epi16(p1, q1), _mm256_set1_epi16(4)));
    __m256i delta = _mm256_max_epi16(ntc, _mm256_min_epi16(tc, _mm256_srai_epi16(d_raw, 3)));
    __m256i np0_n = _mm256_add_epi16(p0, delta);
    __m256i nq0_n = _mm256_sub_epi16(q0, delta);

    __m256i c2 = _mm256_set1_epi16(2);
    __m256i np0_s = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_slli_epi16(p1, 1), p0),
                                                         _mm256_add_epi16(q1, c2)), 2);
    __m256i nq0_s = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_slli_epi16(q1, 1), q0),
                                                         _mm256_add_epi16(p1, c2)), 2);

    __m256i np0 = _mm256_blendv_epi8(p0, _mm256_blendv_epi8(np0_n, np0_s, vis_strong), mask);
    __m256i nq0 = _mm256_blendv_epi8(q0, _mm256_blendv_epi8(nq0_n, nq0_s, vis_strong), mask);

    *out_p0 = h264_pack_i16_to_u8_avx2(np0);
    *out_q0 = h264_pack_i16_to_u8_avx2(nq0);
}

H264_TARGET_AVX2 static void h264_deblock_v_luma_normal_16_avx2(
    uint8_t *plane_data, int64_t ro, int64_t str, int32_t alpha, int32_t beta, int32_t tc0) {
    __m128i p2, p1, p0, q0, q1, q2, np1, np0, nq0, nq1;
    h264_load_16x6_transposed_avx2(plane_data + ro, str, &p2, &p1, &p0, &q0, &q1, &q2);
    h264_deblock_luma_normal_vec_avx2(
        p2, p1, p0, q0, q1, q2, alpha, beta,
        _mm256_set1_epi16((int16_t)tc0), _mm256_set1_epi16(-1),
        &np1, &np0, &nq0, &nq1);
    h264_store_16x4_transposed_avx2(plane_data + ro + 1, str, np1, np0, nq0, nq1);
}

H264_TARGET_AVX2 static void h264_deblock_v_luma_normal_bs_avx2(
    uint8_t *plane_data, int64_t ro, int64_t str, int32_t alpha, int32_t beta, int32_t idx_a, const int32_t *bs) {
    int16_t t0 = (int16_t)(bs[0] > 0 ? h264_deblock_tc0_lookup(idx_a, bs[0]) : 0);
    int16_t t1 = (int16_t)(bs[1] > 0 ? h264_deblock_tc0_lookup(idx_a, bs[1]) : 0);
    int16_t t2 = (int16_t)(bs[2] > 0 ? h264_deblock_tc0_lookup(idx_a, bs[2]) : 0);
    int16_t t3 = (int16_t)(bs[3] > 0 ? h264_deblock_tc0_lookup(idx_a, bs[3]) : 0);
    __m256i vtc0 = _mm256_setr_epi16(t0, t0, t0, t0, t1, t1, t1, t1, t2, t2, t2, t2, t3, t3, t3, t3);
    int16_t m0 = (int16_t)(bs[0] > 0 ? -1 : 0);
    int16_t m1 = (int16_t)(bs[1] > 0 ? -1 : 0);
    int16_t m2 = (int16_t)(bs[2] > 0 ? -1 : 0);
    int16_t m3 = (int16_t)(bs[3] > 0 ? -1 : 0);
    __m256i vmask = _mm256_setr_epi16(m0, m0, m0, m0, m1, m1, m1, m1, m2, m2, m2, m2, m3, m3, m3, m3);
    __m128i p2, p1, p0, q0, q1, q2, np1, np0, nq0, nq1;
    h264_load_16x6_transposed_avx2(plane_data + ro, str, &p2, &p1, &p0, &q0, &q1, &q2);
    h264_deblock_luma_normal_vec_avx2(p2, p1, p0, q0, q1, q2, alpha, beta, vtc0, vmask, &np1, &np0, &nq0, &nq1);
    h264_store_16x4_transposed_avx2(plane_data + ro + 1, str, np1, np0, nq0, nq1);
}

H264_TARGET_AVX2 static void h264_deblock_h_luma_normal_bs_avx2(
    uint8_t *plane_data, int64_t base, int64_t str, int32_t alpha, int32_t beta, int32_t idx_a, const int32_t *bs) {
    int16_t t0 = (int16_t)(bs[0] > 0 ? h264_deblock_tc0_lookup(idx_a, bs[0]) : 0);
    int16_t t1 = (int16_t)(bs[1] > 0 ? h264_deblock_tc0_lookup(idx_a, bs[1]) : 0);
    int16_t t2 = (int16_t)(bs[2] > 0 ? h264_deblock_tc0_lookup(idx_a, bs[2]) : 0);
    int16_t t3 = (int16_t)(bs[3] > 0 ? h264_deblock_tc0_lookup(idx_a, bs[3]) : 0);
    __m256i vtc0 = _mm256_setr_epi16(t0, t0, t0, t0, t1, t1, t1, t1, t2, t2, t2, t2, t3, t3, t3, t3);
    int16_t m0 = (int16_t)(bs[0] > 0 ? -1 : 0);
    int16_t m1 = (int16_t)(bs[1] > 0 ? -1 : 0);
    int16_t m2 = (int16_t)(bs[2] > 0 ? -1 : 0);
    int16_t m3 = (int16_t)(bs[3] > 0 ? -1 : 0);
    __m256i vmask = _mm256_setr_epi16(m0, m0, m0, m0, m1, m1, m1, m1, m2, m2, m2, m2, m3, m3, m3, m3);
    const uint8_t *rm3 = plane_data + base - 3 * str;
    uint8_t *rm2 = plane_data + base - 2 * str;
    uint8_t *rm1 = plane_data + base - str;
    uint8_t *r0 = plane_data + base;
    uint8_t *rp1 = plane_data + base + str;
    const uint8_t *rp2 = plane_data + base + 2 * str;
    __m128i np1, np0, nq0, nq1;
    h264_deblock_luma_normal_vec_avx2(
        _mm_loadu_si128((const __m128i *)rm3),
        _mm_loadu_si128((const __m128i *)rm2),
        _mm_loadu_si128((const __m128i *)rm1),
        _mm_loadu_si128((const __m128i *)r0),
        _mm_loadu_si128((const __m128i *)rp1),
        _mm_loadu_si128((const __m128i *)rp2),
        alpha, beta, vtc0, vmask, &np1, &np0, &nq0, &nq1);
    _mm_storeu_si128((__m128i *)rm2, np1);
    _mm_storeu_si128((__m128i *)rm1, np0);
    _mm_storeu_si128((__m128i *)r0, nq0);
    _mm_storeu_si128((__m128i *)rp1, nq1);
}

H264_TARGET_AVX2 static void h264_deblock_luma_intra_internal_avx2(
    uint8_t *plane_data, int64_t mb_base, int64_t str, int32_t is_vert,
    int32_t alpha, int32_t beta, int32_t tc0, int32_t is_8x8) {
    if (is_vert) {
        if (!is_8x8) h264_deblock_v_luma_normal_16_avx2(plane_data, mb_base + 1, str, alpha, beta, tc0);
        h264_deblock_v_luma_normal_16_avx2(plane_data, mb_base + 5, str, alpha, beta, tc0);
        if (!is_8x8) h264_deblock_v_luma_normal_16_avx2(plane_data, mb_base + 9, str, alpha, beta, tc0);
        return;
    }
    for (int e = 1; e <= 3; e++) {
        if (is_8x8 && e != 2) continue;
        uint8_t *b = plane_data + mb_base + (int64_t)(e * 4) * str;
        h264_deblock_h_luma_normal_16_avx2(b - 3 * str, b - 2 * str, b - str, b, b + str, b + 2 * str, alpha, beta, tc0);
    }
}

H264_TARGET_AVX2 static void h264_deblock_h_chroma_8_avx2(
    const uint8_t *rm2, uint8_t *rm1, uint8_t *r0, const uint8_t *rp1,
    int32_t alpha, int32_t beta, int32_t tc0, int32_t is_strong) {
    __m128i np0, nq0;
    h264_deblock_chroma_vec_avx2(
        _mm_loadl_epi64((const __m128i *)rm2),
        _mm_loadl_epi64((const __m128i *)rm1),
        _mm_loadl_epi64((const __m128i *)r0),
        _mm_loadl_epi64((const __m128i *)rp1),
        _mm256_set1_epi16((int16_t)alpha), _mm256_set1_epi16((int16_t)beta),
        _mm256_set1_epi16((int16_t)tc0), _mm256_set1_epi16(-1),
        _mm256_set1_epi16(is_strong ? -1 : 0), &np0, &nq0);
    _mm_storel_epi64((__m128i *)rm1, np0);
    _mm_storel_epi64((__m128i *)r0, nq0);
}

H264_TARGET_AVX2 static void h264_deblock_v_chroma_8_avx2(
    uint8_t *plane_data, int64_t ro, int64_t str,
    int32_t alpha, int32_t beta, int32_t tc0, int32_t is_strong) {
    const uint8_t *rp = plane_data + ro;
    __m128i c01, c23;
    h264_transpose_8x8_u8(
        _mm_cvtsi32_si128((int32_t)h264_load_u32(rp + 0 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(rp + 1 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(rp + 2 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(rp + 3 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(rp + 4 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(rp + 5 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(rp + 6 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(rp + 7 * str)),
        &c01, &c23, NULL, NULL);
    __m128i np0, nq0;
    h264_deblock_chroma_vec_avx2(
        c01, _mm_srli_si128(c01, 8), c23, _mm_srli_si128(c23, 8),
        _mm256_set1_epi16((int16_t)alpha), _mm256_set1_epi16((int16_t)beta),
        _mm256_set1_epi16((int16_t)tc0), _mm256_set1_epi16(-1),
        _mm256_set1_epi16(is_strong ? -1 : 0), &np0, &nq0);
    __m128i pairs = _mm_unpacklo_epi8(np0, nq0);
    uint8_t *dp = plane_data + ro + 1;
    h264_store_u16(dp + 0 * str, (uint16_t)_mm_cvtsi128_si32(pairs));
    h264_store_u16(dp + 1 * str, (uint16_t)_mm_extract_epi16(pairs, 1));
    h264_store_u16(dp + 2 * str, (uint16_t)_mm_extract_epi16(pairs, 2));
    h264_store_u16(dp + 3 * str, (uint16_t)_mm_extract_epi16(pairs, 3));
    h264_store_u16(dp + 4 * str, (uint16_t)_mm_extract_epi16(pairs, 4));
    h264_store_u16(dp + 5 * str, (uint16_t)_mm_extract_epi16(pairs, 5));
    h264_store_u16(dp + 6 * str, (uint16_t)_mm_extract_epi16(pairs, 6));
    h264_store_u16(dp + 7 * str, (uint16_t)_mm_extract_epi16(pairs, 7));
}

H264_TARGET_AVX2 static void h264_deblock_chroma_pair_setup_avx2(
    int32_t alpha_u, int32_t beta_u, int32_t idx_u,
    int32_t alpha_v, int32_t beta_v, int32_t idx_v, const int32_t *bs,
    __m256i *valpha, __m256i *vbeta, __m256i *vtc0, __m256i *vmask, __m256i *vis_strong) {
    int16_t au = (alpha_u > 0 && beta_u > 0) ? (int16_t)alpha_u : 0;
    int16_t bu = (alpha_u > 0 && beta_u > 0) ? (int16_t)beta_u : 0;
    int16_t av = (alpha_v > 0 && beta_v > 0) ? (int16_t)alpha_v : 0;
    int16_t bv = (alpha_v > 0 && beta_v > 0) ? (int16_t)beta_v : 0;
    *valpha = _mm256_setr_epi16(au, au, au, au, au, au, au, au, av, av, av, av, av, av, av, av);
    *vbeta = _mm256_setr_epi16(bu, bu, bu, bu, bu, bu, bu, bu, bv, bv, bv, bv, bv, bv, bv, bv);
    int16_t tu[4], tv[4], mk[4], sg[4];
    for (int k = 0; k < 4; k++) {
        mk[k] = (bs[k] > 0) ? -1 : 0;
        sg[k] = (bs[k] == 4) ? -1 : 0;
        tu[k] = (bs[k] >= 1 && bs[k] <= 3) ? (int16_t)h264_deblock_tc0_lookup(idx_u, bs[k]) : 0;
        tv[k] = (bs[k] >= 1 && bs[k] <= 3) ? (int16_t)h264_deblock_tc0_lookup(idx_v, bs[k]) : 0;
    }
    *vtc0 = _mm256_setr_epi16(
        tu[0], tu[0], tu[1], tu[1], tu[2], tu[2], tu[3], tu[3],
        tv[0], tv[0], tv[1], tv[1], tv[2], tv[2], tv[3], tv[3]);
    *vmask = _mm256_setr_epi16(
        mk[0], mk[0], mk[1], mk[1], mk[2], mk[2], mk[3], mk[3],
        mk[0], mk[0], mk[1], mk[1], mk[2], mk[2], mk[3], mk[3]);
    *vis_strong = _mm256_setr_epi16(
        sg[0], sg[0], sg[1], sg[1], sg[2], sg[2], sg[3], sg[3],
        sg[0], sg[0], sg[1], sg[1], sg[2], sg[2], sg[3], sg[3]);
}

H264_TARGET_AVX2 static void h264_deblock_h_chroma_pair_avx2(
    uint8_t *u_data, uint8_t *v_data, int64_t base, int64_t str,
    int32_t alpha_u, int32_t beta_u, int32_t idx_u,
    int32_t alpha_v, int32_t beta_v, int32_t idx_v, const int32_t *bs) {
    __m256i valpha, vbeta, vtc0, vmask, vis_strong;
    h264_deblock_chroma_pair_setup_avx2(
        alpha_u, beta_u, idx_u, alpha_v, beta_v, idx_v, bs,
        &valpha, &vbeta, &vtc0, &vmask, &vis_strong);
    int64_t o_m2 = base - 2 * str;
    __m128i p1 = _mm_unpacklo_epi64(
        _mm_loadl_epi64((const __m128i *)(u_data + o_m2)),
        _mm_loadl_epi64((const __m128i *)(v_data + o_m2)));
    __m128i p0 = _mm_unpacklo_epi64(
        _mm_loadl_epi64((const __m128i *)(u_data + base - str)),
        _mm_loadl_epi64((const __m128i *)(v_data + base - str)));
    __m128i q0 = _mm_unpacklo_epi64(
        _mm_loadl_epi64((const __m128i *)(u_data + base)),
        _mm_loadl_epi64((const __m128i *)(v_data + base)));
    __m128i q1 = _mm_unpacklo_epi64(
        _mm_loadl_epi64((const __m128i *)(u_data + base + str)),
        _mm_loadl_epi64((const __m128i *)(v_data + base + str)));
    __m128i np0, nq0;
    h264_deblock_chroma_vec_avx2(p1, p0, q0, q1, valpha, vbeta, vtc0, vmask, vis_strong, &np0, &nq0);
    _mm_storel_epi64((__m128i *)(u_data + base - str), np0);
    _mm_storel_epi64((__m128i *)(v_data + base - str), _mm_unpackhi_epi64(np0, np0));
    _mm_storel_epi64((__m128i *)(u_data + base), nq0);
    _mm_storel_epi64((__m128i *)(v_data + base), _mm_unpackhi_epi64(nq0, nq0));
}

H264_TARGET_AVX2 static void h264_deblock_v_chroma_pair_avx2(
    uint8_t *u_data, uint8_t *v_data, int64_t ro, int64_t str,
    int32_t alpha_u, int32_t beta_u, int32_t idx_u,
    int32_t alpha_v, int32_t beta_v, int32_t idx_v, const int32_t *bs) {
    __m256i valpha, vbeta, vtc0, vmask, vis_strong;
    h264_deblock_chroma_pair_setup_avx2(
        alpha_u, beta_u, idx_u, alpha_v, beta_v, idx_v, bs,
        &valpha, &vbeta, &vtc0, &vmask, &vis_strong);
    const uint8_t *up = u_data + ro;
    const uint8_t *vp = v_data + ro;
    __m128i u01, u23, v01, v23;
    h264_transpose_8x8_u8(
        _mm_cvtsi32_si128((int32_t)h264_load_u32(up + 0 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(up + 1 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(up + 2 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(up + 3 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(up + 4 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(up + 5 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(up + 6 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(up + 7 * str)),
        &u01, &u23, NULL, NULL);
    h264_transpose_8x8_u8(
        _mm_cvtsi32_si128((int32_t)h264_load_u32(vp + 0 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(vp + 1 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(vp + 2 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(vp + 3 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(vp + 4 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(vp + 5 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(vp + 6 * str)),
        _mm_cvtsi32_si128((int32_t)h264_load_u32(vp + 7 * str)),
        &v01, &v23, NULL, NULL);
    __m128i np0, nq0;
    h264_deblock_chroma_vec_avx2(
        _mm_unpacklo_epi64(u01, v01), _mm_unpackhi_epi64(u01, v01),
        _mm_unpacklo_epi64(u23, v23), _mm_unpackhi_epi64(u23, v23),
        valpha, vbeta, vtc0, vmask, vis_strong, &np0, &nq0);
    __m128i u_pairs = _mm_unpacklo_epi8(np0, nq0);
    __m128i v_pairs = _mm_unpackhi_epi8(np0, nq0);
    uint8_t *du = u_data + ro + 1;
    uint8_t *dv = v_data + ro + 1;
    h264_store_u16(du + 0 * str, (uint16_t)_mm_cvtsi128_si32(u_pairs));
    h264_store_u16(du + 1 * str, (uint16_t)_mm_extract_epi16(u_pairs, 1));
    h264_store_u16(du + 2 * str, (uint16_t)_mm_extract_epi16(u_pairs, 2));
    h264_store_u16(du + 3 * str, (uint16_t)_mm_extract_epi16(u_pairs, 3));
    h264_store_u16(du + 4 * str, (uint16_t)_mm_extract_epi16(u_pairs, 4));
    h264_store_u16(du + 5 * str, (uint16_t)_mm_extract_epi16(u_pairs, 5));
    h264_store_u16(du + 6 * str, (uint16_t)_mm_extract_epi16(u_pairs, 6));
    h264_store_u16(du + 7 * str, (uint16_t)_mm_extract_epi16(u_pairs, 7));
    h264_store_u16(dv + 0 * str, (uint16_t)_mm_cvtsi128_si32(v_pairs));
    h264_store_u16(dv + 1 * str, (uint16_t)_mm_extract_epi16(v_pairs, 1));
    h264_store_u16(dv + 2 * str, (uint16_t)_mm_extract_epi16(v_pairs, 2));
    h264_store_u16(dv + 3 * str, (uint16_t)_mm_extract_epi16(v_pairs, 3));
    h264_store_u16(dv + 4 * str, (uint16_t)_mm_extract_epi16(v_pairs, 4));
    h264_store_u16(dv + 5 * str, (uint16_t)_mm_extract_epi16(v_pairs, 5));
    h264_store_u16(dv + 6 * str, (uint16_t)_mm_extract_epi16(v_pairs, 6));
    h264_store_u16(dv + 7 * str, (uint16_t)_mm_extract_epi16(v_pairs, 7));
}
#endif

void ktv_h264_deblock_h_luma_normal_span(
    ktv_bytes_ro rm3, ktv_bytes_rw rm2, ktv_bytes_rw rm1,
    ktv_bytes_rw r0, ktv_bytes_rw rp1, ktv_bytes_ro rp2,
    int64_t start, int64_t len, int32_t alpha, int32_t beta, int32_t tc0) {
    if (!rm3.data || !rm2.data || !rm1.data || !r0.data || !rp1.data || !rp2.data) return;
    if (alpha <= 0 || beta <= 0 || start < 0 || len < 1) return;
    if (!ktv_span_bounds_ok(rm3.len, start, len) || !ktv_span_bounds_ok(rm2.len, start, len) ||
        !ktv_span_bounds_ok(rm1.len, start, len) || !ktv_span_bounds_ok(r0.len, start, len) ||
        !ktv_span_bounds_ok(rp1.len, start, len) || !ktv_span_bounds_ok(rp2.len, start, len)) return;
    int64_t end = start + len;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (len == 16 && (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_deblock_h_luma_normal_16_avx2(
            rm3.data + start, rm2.data + start, rm1.data + start,
            r0.data + start, rp1.data + start, rp2.data + start,
            alpha, beta, tc0);
        return;
    }
#endif

    for (int64_t x = start; x < end; x++) {
        h264_deblock_normal_tap(rm3.data[x], &rm2.data[x], &rm1.data[x], &r0.data[x], &rp1.data[x], rp2.data[x],
                                alpha, beta, tc0);
    }
}

void ktv_h264_deblock_h_luma_strong_span(
    ktv_bytes_ro rm4, ktv_bytes_rw rm3, ktv_bytes_rw rm2, ktv_bytes_rw rm1,
    ktv_bytes_rw r0, ktv_bytes_rw rp1, ktv_bytes_rw rp2, ktv_bytes_ro rp3,
    int64_t start, int64_t len, int32_t alpha, int32_t beta) {
    if (!rm4.data || !rm3.data || !rm2.data || !rm1.data ||
        !r0.data || !rp1.data || !rp2.data || !rp3.data) return;
    if (alpha <= 0 || beta <= 0 || start < 0 || len < 1) return;
    if (!ktv_span_bounds_ok(rm4.len, start, len) || !ktv_span_bounds_ok(rm3.len, start, len) ||
        !ktv_span_bounds_ok(rm2.len, start, len) || !ktv_span_bounds_ok(rm1.len, start, len) ||
        !ktv_span_bounds_ok(r0.len, start, len) || !ktv_span_bounds_ok(rp1.len, start, len) ||
        !ktv_span_bounds_ok(rp2.len, start, len) || !ktv_span_bounds_ok(rp3.len, start, len)) return;
    int64_t end = start + len;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (len == 16 && (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_deblock_h_luma_strong_16_avx2(
            rm4.data + start, rm3.data + start, rm2.data + start, rm1.data + start,
            r0.data + start, rp1.data + start, rp2.data + start, rp3.data + start,
            alpha, beta);
        return;
    }
#endif

    for (int64_t x = start; x < end; x++) {
        h264_deblock_strong_tap(rm4.data[x], &rm3.data[x], &rm2.data[x], &rm1.data[x],
                                &r0.data[x], &rp1.data[x], &rp2.data[x], rp3.data[x],
                                alpha, beta);
    }
}

void ktv_h264_deblock_v_luma_normal(
    ktv_bytes_rw plane, int64_t base, int64_t str, int64_t rows,
    int32_t alpha, int32_t beta, int32_t tc0) {
    if (!plane.data || alpha <= 0 || beta <= 0 || rows <= 0 || str < 6 || base < 3) return;
    int64_t ro = base - 3;
    if (!ktv_plane_bounds_ok(plane.len, ro, str, 6, rows)) return;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (rows == 16 && (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_deblock_v_luma_normal_16_avx2(plane.data, ro, str, alpha, beta, tc0);
        return;
    }
#endif

    for (int64_t r = 0; r < rows; r++) {
        uint8_t *w = plane.data + ro + r * str;
        h264_deblock_normal_tap(w[0], &w[1], &w[2], &w[3], &w[4], w[5], alpha, beta, tc0);
    }
}

void ktv_h264_deblock_v_luma_strong(
    ktv_bytes_rw plane, int64_t base, int64_t str, int64_t rows,
    int32_t alpha, int32_t beta) {
    if (!plane.data || alpha <= 0 || beta <= 0 || rows <= 0 || str < 8 || base < 4) return;
    int64_t ro = base - 4;
    if (!ktv_plane_bounds_ok(plane.len, ro, str, 8, rows)) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (rows == 16 && (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_deblock_v_luma_strong_16_avx2(plane.data, ro, str, alpha, beta);
        return;
    }
#endif
    for (int64_t r = 0; r < rows; r++) {
        uint8_t *w = plane.data + ro + r * str;
        h264_deblock_strong_tap(w[0], &w[1], &w[2], &w[3], &w[4], &w[5], &w[6], w[7], alpha, beta);
    }
}

static inline void h264_deblock_chroma_tap_c(
    uint8_t p1_u, uint8_t *p0_u, uint8_t *q0_u, uint8_t q1_u,
    int32_t alpha, int32_t beta, int32_t tc0, int32_t is_strong) {
    if (h264_abs_diff(*p0_u, *q0_u) >= alpha) return;
    if (h264_abs_diff(p1_u, *p0_u) >= beta || h264_abs_diff(q1_u, *q0_u) >= beta) return;

    int32_t p1 = p1_u, p0 = *p0_u, q0 = *q0_u, q1 = q1_u;
    if (is_strong) {
        *p0_u = (uint8_t)((2 * p1 + p0 + q1 + 2) >> 2);
        *q0_u = (uint8_t)((2 * q1 + q0 + p1 + 2) >> 2);
    } else {
        int32_t tc = tc0 + 1;
        int32_t delta = h264_iclip(((q0 - p0) * 4 + (p1 - q1) + 4) >> 3, -tc, tc);
        *p0_u = h264_clamp_u8(p0 + delta);
        *q0_u = h264_clamp_u8(q0 - delta);
    }
}

void ktv_h264_deblock_h_chroma_span(
    ktv_bytes_ro rm2, ktv_bytes_rw rm1, ktv_bytes_rw r0, ktv_bytes_ro rp1,
    int64_t start, int64_t len, int32_t alpha, int32_t beta, int32_t tc0, int32_t is_strong) {
    if (!rm2.data || !rm1.data || !r0.data || !rp1.data) return;
    if (alpha <= 0 || beta <= 0 || start < 0 || len < 1) return;
    if (!ktv_span_bounds_ok(rm2.len, start, len) || !ktv_span_bounds_ok(rm1.len, start, len) ||
        !ktv_span_bounds_ok(r0.len, start, len) || !ktv_span_bounds_ok(rp1.len, start, len)) return;
    int64_t end = start + len;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (len == 8 && (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_deblock_h_chroma_8_avx2(
            rm2.data + start, rm1.data + start, r0.data + start, rp1.data + start,
            alpha, beta, tc0, is_strong);
        return;
    }
#endif
    for (int64_t x = start; x < end; x++) {
        h264_deblock_chroma_tap_c(rm2.data[x], &rm1.data[x], &r0.data[x], rp1.data[x], alpha, beta, tc0, is_strong);
    }
}

void ktv_h264_deblock_v_chroma_rows(
    ktv_bytes_rw plane, int64_t base, int64_t str, int64_t rows,
    int32_t alpha, int32_t beta, int32_t tc0, int32_t is_strong) {
    if (!plane.data || alpha <= 0 || beta <= 0 || rows <= 0 || str < 4 || base < 2) return;
    int64_t ro = base - 2;
    if (!ktv_plane_bounds_ok(plane.len, ro, str, 4, rows)) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (rows == 8 && (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_deblock_v_chroma_8_avx2(plane.data, ro, str, alpha, beta, tc0, is_strong);
        return;
    }
#endif
    for (int64_t r = 0; r < rows; r++) {
        uint8_t *w = plane.data + ro + r * str;
        h264_deblock_chroma_tap_c(w[0], &w[1], &w[2], w[3], alpha, beta, tc0, is_strong);
    }
}

static inline void h264_deblock_h_luma_bs_exec(
    ktv_bytes_rw plane, int64_t base, int64_t str,
    int32_t alpha, int32_t beta, int32_t idx_a, int32_t bs_pack, int use_avx2) {
    if (!plane.data || alpha <= 0 || beta <= 0 || str < 16 || bs_pack == 0) return;
    int32_t bs[4] = {bs_pack & 0xF, (bs_pack >> 4) & 0xF, (bs_pack >> 8) & 0xF, (bs_pack >> 12) & 0xF};
    int has_strong = (bs[0] == 4 || bs[1] == 4 || bs[2] == 4 || bs[3] == 4);
    int64_t need_before = has_strong ? 4 : 3;
    int64_t need_rows = has_strong ? 8 : 6;
    int64_t need_str = 0;
    if (!ktv_mul_i64_ok(need_before, str, &need_str) || base < need_str) return;
    int64_t ro = base - need_str;
    if (!ktv_plane_bounds_ok(plane.len, ro, str, 16, need_rows)) return;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2) {
        if (bs_pack == 0x4444) {
            h264_deblock_h_luma_strong_16_avx2(
                plane.data + base - 4 * str, plane.data + base - 3 * str,
                plane.data + base - 2 * str, plane.data + base - str,
                plane.data + base, plane.data + base + str,
                plane.data + base + 2 * str, plane.data + base + 3 * str,
                alpha, beta);
            return;
        }
        if (!has_strong) {
            if (bs_pack == bs[0] * 0x1111) {
                h264_deblock_h_luma_normal_16_avx2(
                    plane.data + base - 3 * str, plane.data + base - 2 * str,
                    plane.data + base - str, plane.data + base,
                    plane.data + base + str, plane.data + base + 2 * str,
                    alpha, beta, h264_deblock_tc0_lookup(idx_a, bs[0]));
            } else {
                h264_deblock_h_luma_normal_bs_avx2(plane.data, base, str, alpha, beta, idx_a, bs);
            }
            return;
        }
    }
#else
    (void)use_avx2;
#endif

    uint8_t *rm4 = has_strong ? (plane.data + base - 4 * str) : NULL;
    uint8_t *rm3 = plane.data + base - 3 * str;
    uint8_t *rm2 = plane.data + base - 2 * str;
    uint8_t *rm1 = plane.data + base - str;
    uint8_t *r0 = plane.data + base;
    uint8_t *rp1 = plane.data + base + str;
    uint8_t *rp2 = plane.data + base + 2 * str;
    uint8_t *rp3 = has_strong ? (plane.data + base + 3 * str) : NULL;
    for (int k = 0; k < 4; k++) {
        int32_t bsk = bs[k];
        if (bsk <= 0) continue;
        int x0 = k * 4;
        if (bsk == 4) {
            for (int x = x0; x < x0 + 4; x++) {
                h264_deblock_strong_tap(rm4[x], &rm3[x], &rm2[x], &rm1[x], &r0[x], &rp1[x], &rp2[x], rp3[x], alpha, beta);
            }
        } else {
            int32_t tc0 = h264_deblock_tc0_lookup(idx_a, bsk);
            for (int x = x0; x < x0 + 4; x++) {
                h264_deblock_normal_tap(rm3[x], &rm2[x], &rm1[x], &r0[x], &rp1[x], rp2[x], alpha, beta, tc0);
            }
        }
    }
}

void ktv_h264_deblock_h_luma_bs(
    ktv_bytes_rw plane, int64_t base, int64_t str,
    int32_t alpha, int32_t beta, int32_t idx_a, int32_t bs_pack) {
    if (alpha <= 0 || beta <= 0 || bs_pack == 0) return;
    int use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0;
    h264_deblock_h_luma_bs_exec(plane, base, str, alpha, beta, idx_a, bs_pack, use_avx2);
}

static inline void h264_deblock_v_luma_bs_exec(
    ktv_bytes_rw plane, int64_t base, int64_t str,
    int32_t alpha, int32_t beta, int32_t idx_a, int32_t bs_pack, int use_avx2) {
    if (!plane.data || alpha <= 0 || beta <= 0 || bs_pack == 0) return;
    int32_t bs[4] = {bs_pack & 0xF, (bs_pack >> 4) & 0xF, (bs_pack >> 8) & 0xF, (bs_pack >> 12) & 0xF};
    int has_strong = (bs[0] == 4 || bs[1] == 4 || bs[2] == 4 || bs[3] == 4);
    int64_t need_before = has_strong ? 4 : 3;
    int64_t need_cols = has_strong ? 8 : 6;
    if (str < need_cols || base < need_before) return;
    int64_t ro = base - need_before;
    if (!ktv_plane_bounds_ok(plane.len, ro, str, need_cols, 16)) return;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2) {
        if (bs_pack == 0x4444) {
            h264_deblock_v_luma_strong_16_avx2(plane.data, ro, str, alpha, beta);
            return;
        }
        if (!has_strong) {
            if (bs_pack == bs[0] * 0x1111) {
                h264_deblock_v_luma_normal_16_avx2(plane.data, ro, str, alpha, beta, h264_deblock_tc0_lookup(idx_a, bs[0]));
            } else {
                h264_deblock_v_luma_normal_bs_avx2(plane.data, ro, str, alpha, beta, idx_a, bs);
            }
            return;
        }
    }
#else
    (void)use_avx2;
#endif

    for (int k = 0; k < 4; k++) {
        int32_t bsk = bs[k];
        if (bsk <= 0) continue;
        int64_t seg_ro = ro + (int64_t)(k * 4) * str;
        if (bsk == 4) {
            for (int r = 0; r < 4; r++) {
                uint8_t *w = plane.data + seg_ro + r * str;
                h264_deblock_strong_tap(w[0], &w[1], &w[2], &w[3], &w[4], &w[5], &w[6], w[7], alpha, beta);
            }
        } else {
            int32_t tc0 = h264_deblock_tc0_lookup(idx_a, bsk);
            for (int r = 0; r < 4; r++) {
                uint8_t *w = plane.data + seg_ro + r * str;
                h264_deblock_normal_tap(w[0], &w[1], &w[2], &w[3], &w[4], w[5], alpha, beta, tc0);
            }
        }
    }
}

void ktv_h264_deblock_v_luma_bs(
    ktv_bytes_rw plane, int64_t base, int64_t str,
    int32_t alpha, int32_t beta, int32_t idx_a, int32_t bs_pack) {
    if (alpha <= 0 || beta <= 0 || bs_pack == 0) return;
    int use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0;
    h264_deblock_v_luma_bs_exec(plane, base, str, alpha, beta, idx_a, bs_pack, use_avx2);
}

void ktv_h264_deblock_luma_intra_internal(
    ktv_bytes_rw plane, int64_t mb_base, int64_t str, int32_t is_vert,
    int32_t alpha, int32_t beta, int32_t tc0, int32_t is_8x8) {
    if (!plane.data || alpha <= 0 || beta <= 0 || mb_base < 0) return;
    if (is_vert) {
        if (str < 16 || !ktv_plane_bounds_ok(plane.len, mb_base, str, 16, 16)) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if ((ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
            h264_deblock_luma_intra_internal_avx2(plane.data, mb_base, str, 1, alpha, beta, tc0, is_8x8);
            return;
        }
#endif
        int edges[3] = {4, 8, 12};
        for (int e = 0; e < 3; e++) {
            if (is_8x8 && e != 1) continue;
            int64_t ro = mb_base + edges[e] - 3;
            for (int r = 0; r < 16; r++) {
                uint8_t *w = plane.data + ro + r * str;
                h264_deblock_normal_tap(w[0], &w[1], &w[2], &w[3], &w[4], w[5], alpha, beta, tc0);
            }
        }
        return;
    }
    int64_t off_rows = 0;
    int64_t first_off = 0;
    if (str < 16 || !ktv_mul_i64_ok(is_8x8 ? 5 : 1, str, &off_rows) ||
        !ktv_add_i64_ok(mb_base, off_rows, &first_off)) return;
    int64_t need_rows = is_8x8 ? 6 : 14;
    if (!ktv_plane_bounds_ok(plane.len, first_off, str, 16, need_rows)) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_deblock_luma_intra_internal_avx2(plane.data, mb_base, str, 0, alpha, beta, tc0, is_8x8);
        return;
    }
#endif
    for (int e = 1; e <= 3; e++) {
        if (is_8x8 && e != 2) continue;
        uint8_t *b = plane.data + mb_base + (int64_t)(e * 4) * str;
        for (int x = 0; x < 16; x++) {
            h264_deblock_normal_tap(b[-3 * str + x], &b[-2 * str + x], &b[-str + x], &b[x], &b[str + x], b[2 * str + x],
                                    alpha, beta, tc0);
        }
    }
}

static inline void h264_deblock_h_chroma_pair_exec(
    ktv_bytes_rw u_plane, ktv_bytes_rw v_plane, int64_t base, int64_t str,
    int32_t alpha_u, int32_t beta_u, int32_t idx_u,
    int32_t alpha_v, int32_t beta_v, int32_t idx_v, int32_t bs_pack, int use_avx2) {
    int64_t two_str = 0;
    if (!u_plane.data || !v_plane.data || str < 8 ||
        !ktv_mul_i64_ok(2, str, &two_str) || base < two_str || bs_pack == 0) return;
    int64_t o_m2 = base - two_str;
    if (!ktv_plane_bounds_ok(u_plane.len, o_m2, str, 8, 4) ||
        !ktv_plane_bounds_ok(v_plane.len, o_m2, str, 8, 4)) return;
    int32_t bs[4] = {bs_pack & 0xF, (bs_pack >> 4) & 0xF, (bs_pack >> 8) & 0xF, (bs_pack >> 12) & 0xF};

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2) {
        h264_deblock_h_chroma_pair_avx2(
            u_plane.data, v_plane.data, base, str,
            alpha_u, beta_u, idx_u, alpha_v, beta_v, idx_v, bs);
        return;
    }
#else
    (void)use_avx2;
#endif

    for (int p = 0; p < 2; p++) {
        uint8_t *pd = (p == 0) ? u_plane.data : v_plane.data;
        int32_t a = (p == 0) ? alpha_u : alpha_v;
        int32_t b = (p == 0) ? beta_u : beta_v;
        int32_t idx = (p == 0) ? idx_u : idx_v;
        if (a <= 0 || b <= 0) continue;
        const uint8_t *rm2 = pd + o_m2;
        uint8_t *rm1 = pd + base - str;
        uint8_t *r0 = pd + base;
        const uint8_t *rp1 = pd + base + str;
        for (int k = 0; k < 4; k++) {
            int32_t bsk = bs[k];
            if (bsk <= 0) continue;
            int32_t tc0 = h264_deblock_tc0_lookup(idx, bsk);
            int32_t is_s = (bsk == 4);
            h264_deblock_chroma_tap_c(rm2[k * 2], &rm1[k * 2], &r0[k * 2], rp1[k * 2], a, b, tc0, is_s);
            h264_deblock_chroma_tap_c(rm2[k * 2 + 1], &rm1[k * 2 + 1], &r0[k * 2 + 1], rp1[k * 2 + 1], a, b, tc0, is_s);
        }
    }
}

void ktv_h264_deblock_h_chroma_pair(
    ktv_bytes_rw u_plane, ktv_bytes_rw v_plane, int64_t base, int64_t str,
    int32_t alpha_u, int32_t beta_u, int32_t idx_u,
    int32_t alpha_v, int32_t beta_v, int32_t idx_v, int32_t bs_pack) {
    if (bs_pack == 0) return;
    int use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0;
    h264_deblock_h_chroma_pair_exec(u_plane, v_plane, base, str, alpha_u, beta_u, idx_u, alpha_v, beta_v, idx_v, bs_pack, use_avx2);
}

static inline void h264_deblock_v_chroma_pair_exec(
    ktv_bytes_rw u_plane, ktv_bytes_rw v_plane, int64_t base, int64_t str,
    int32_t alpha_u, int32_t beta_u, int32_t idx_u,
    int32_t alpha_v, int32_t beta_v, int32_t idx_v, int32_t bs_pack, int use_avx2) {
    if (!u_plane.data || !v_plane.data || str < 4 || base < 2 || bs_pack == 0) return;
    int64_t ro = base - 2;
    if (!ktv_plane_bounds_ok(u_plane.len, ro, str, 4, 8) ||
        !ktv_plane_bounds_ok(v_plane.len, ro, str, 4, 8)) return;
    int32_t bs[4] = {bs_pack & 0xF, (bs_pack >> 4) & 0xF, (bs_pack >> 8) & 0xF, (bs_pack >> 12) & 0xF};

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2) {
        h264_deblock_v_chroma_pair_avx2(
            u_plane.data, v_plane.data, ro, str,
            alpha_u, beta_u, idx_u, alpha_v, beta_v, idx_v, bs);
        return;
    }
#else
    (void)use_avx2;
#endif

    for (int p = 0; p < 2; p++) {
        uint8_t *pd = (p == 0) ? u_plane.data : v_plane.data;
        int32_t a = (p == 0) ? alpha_u : alpha_v;
        int32_t b = (p == 0) ? beta_u : beta_v;
        int32_t idx = (p == 0) ? idx_u : idx_v;
        if (a <= 0 || b <= 0) continue;
        for (int k = 0; k < 4; k++) {
            int32_t bsk = bs[k];
            if (bsk <= 0) continue;
            int32_t tc0 = h264_deblock_tc0_lookup(idx, bsk);
            int32_t is_s = (bsk == 4);
            for (int r = 0; r < 2; r++) {
                uint8_t *w = pd + ro + (int64_t)(k * 2 + r) * str;
                h264_deblock_chroma_tap_c(w[0], &w[1], &w[2], w[3], a, b, tc0, is_s);
            }
        }
    }
}

void ktv_h264_deblock_v_chroma_pair(
    ktv_bytes_rw u_plane, ktv_bytes_rw v_plane, int64_t base, int64_t str,
    int32_t alpha_u, int32_t beta_u, int32_t idx_u,
    int32_t alpha_v, int32_t beta_v, int32_t idx_v, int32_t bs_pack) {
    if (bs_pack == 0) return;
    int use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0;
    h264_deblock_v_chroma_pair_exec(u_plane, v_plane, base, str, alpha_u, beta_u, idx_u, alpha_v, beta_v, idx_v, bs_pack, use_avx2);
}

typedef struct {
    int32_t idx;
    int32_t alpha;
    int32_t beta;
} h264_deb_qp_t;

static inline h264_deb_qp_t h264_unpack_deb_qp(int32_t packed) {
    h264_deb_qp_t q;
    q.idx = packed & 0xFF;
    q.alpha = (packed >> 8) & 0xFF;
    q.beta = (packed >> 16) & 0xFF;
    return q;
}

static inline void h264_deblock_mb_pass_exec(
    ktv_bytes_rw y_plane, ktv_bytes_rw u_plane, ktv_bytes_rw v_plane,
    int64_t y_mb, int64_t c_mb, int64_t y_str, int64_t c_str,
    int64_t bs64, int is_vert,
    h264_deb_qp_t qy0, h264_deb_qp_t qu0, h264_deb_qp_t qv0,
    h264_deb_qp_t qyi, h264_deb_qp_t qui, h264_deb_qp_t qvi,
    int use_avx2) {
    if (bs64 == 0) return;
    for (int e = 0; e < 4; e++) {
        int32_t bsp = (int32_t)((bs64 >> (e * 16)) & 0xFFFF);
        if (bsp == 0) continue;
        h264_deb_qp_t qy = (e == 0) ? qy0 : qyi;
        h264_deb_qp_t qu = (e == 0) ? qu0 : qui;
        h264_deb_qp_t qv = (e == 0) ? qv0 : qvi;
        if (qy.alpha > 0 && qy.beta > 0) {
            int64_t y_off = is_vert ? (y_mb + e * 4) : (y_mb + (int64_t)(e * 4) * y_str);
            if (is_vert) {
                h264_deblock_v_luma_bs_exec(y_plane, y_off, y_str, qy.alpha, qy.beta, qy.idx, bsp, use_avx2);
            } else {
                h264_deblock_h_luma_bs_exec(y_plane, y_off, y_str, qy.alpha, qy.beta, qy.idx, bsp, use_avx2);
            }
        }
        if ((e & 1) == 0 && c_str >= 8 && ((qu.alpha > 0 && qu.beta > 0) || (qv.alpha > 0 && qv.beta > 0))) {
            int64_t c_off = is_vert ? (c_mb + e * 2) : (c_mb + (int64_t)(e * 2) * c_str);
            if (is_vert) {
                h264_deblock_v_chroma_pair_exec(
                    u_plane, v_plane, c_off, c_str,
                    qu.alpha, qu.beta, qu.idx, qv.alpha, qv.beta, qv.idx, bsp, use_avx2);
            } else {
                h264_deblock_h_chroma_pair_exec(
                    u_plane, v_plane, c_off, c_str,
                    qu.alpha, qu.beta, qu.idx, qv.alpha, qv.beta, qv.idx, bsp, use_avx2);
            }
        }
    }
}

void ktv_h264_deblock_mb_avx2(
    ktv_bytes_rw y_plane, ktv_bytes_rw u_plane, ktv_bytes_rw v_plane,
    int64_t mb_x, int64_t mb_y, int64_t y_str, int64_t c_str,
    int64_t v_bs, int64_t h_bs, ktv_i32_ro qp_params) {
    if (!y_plane.data || !u_plane.data || !v_plane.data || !qp_params.data || qp_params.len < 9) return;
    if (mb_x < 0 || mb_y < 0 || y_str < 16 || (v_bs | h_bs) == 0) return;
    int64_t ym16 = 0, xm16 = 0, y_row = 0, y_mb = 0;
    if (!ktv_mul_i64_ok(mb_y, 16, &ym16) || !ktv_mul_i64_ok(ym16, y_str, &y_row) ||
        !ktv_mul_i64_ok(mb_x, 16, &xm16) || !ktv_add_i64_ok(y_row, xm16, &y_mb)) return;
    if (!ktv_plane_bounds_ok(y_plane.len, y_mb, y_str, 16, 16)) return;
    int64_t c_mb = 0;
    if (c_str >= 8) {
        int64_t cm8 = 0, xm8 = 0, c_row = 0;
        if (!ktv_mul_i64_ok(mb_y, 8, &cm8) || !ktv_mul_i64_ok(cm8, c_str, &c_row) ||
            !ktv_mul_i64_ok(mb_x, 8, &xm8) || !ktv_add_i64_ok(c_row, xm8, &c_mb)) return;
        if (!ktv_plane_bounds_ok(u_plane.len, c_mb, c_str, 8, 8)) return;
        if (!ktv_plane_bounds_ok(v_plane.len, c_mb, c_str, 8, 8)) return;
    }
    int use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0;
    h264_deb_qp_t qyi = h264_unpack_deb_qp(qp_params.data[0]);
    h264_deb_qp_t qui = h264_unpack_deb_qp(qp_params.data[1]);
    h264_deb_qp_t qvi = h264_unpack_deb_qp(qp_params.data[2]);
    h264_deb_qp_t qyv = h264_unpack_deb_qp(qp_params.data[3]);
    h264_deb_qp_t quv = h264_unpack_deb_qp(qp_params.data[4]);
    h264_deb_qp_t qvv = h264_unpack_deb_qp(qp_params.data[5]);
    h264_deb_qp_t qyh = h264_unpack_deb_qp(qp_params.data[6]);
    h264_deb_qp_t quh = h264_unpack_deb_qp(qp_params.data[7]);
    h264_deb_qp_t qvh = h264_unpack_deb_qp(qp_params.data[8]);
    h264_deblock_mb_pass_exec(y_plane, u_plane, v_plane, y_mb, c_mb, y_str, c_str, v_bs, 1,
                              qyv, quv, qvv, qyi, qui, qvi, use_avx2);
    h264_deblock_mb_pass_exec(y_plane, u_plane, v_plane, y_mb, c_mb, y_str, c_str, h_bs, 0,
                              qyh, quh, qvh, qyi, qui, qvi, use_avx2);
}

void ktv_h264_deblock_mb_inter(
    ktv_bytes_rw y_plane, ktv_bytes_rw u_plane, ktv_bytes_rw v_plane,
    int64_t mb_x, int64_t mb_y, int64_t y_str, int64_t c_str,
    int64_t v_bs, int64_t h_bs,
    int32_t idx_y, int32_t alpha_y, int32_t beta_y,
    int32_t idx_u, int32_t alpha_u, int32_t beta_u,
    int32_t idx_v, int32_t alpha_v, int32_t beta_v) {
    if (!y_plane.data || !u_plane.data || !v_plane.data || mb_x < 0 || mb_y < 0 || y_str < 16) return;
    int use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2) != 0;
    int64_t y_mb = (mb_y * 16) * y_str + mb_x * 16;
    int64_t c_mb = (mb_y * 8) * c_str + mb_x * 8;
    h264_deb_qp_t qy = {idx_y, alpha_y, beta_y};
    h264_deb_qp_t qu = {idx_u, alpha_u, beta_u};
    h264_deb_qp_t qv = {idx_v, alpha_v, beta_v};
    h264_deblock_mb_pass_exec(y_plane, u_plane, v_plane, y_mb, c_mb, y_str, c_str, v_bs, 1,
                              qy, qu, qv, qy, qu, qv, use_avx2);
    h264_deblock_mb_pass_exec(y_plane, u_plane, v_plane, y_mb, c_mb, y_str, c_str, h_bs, 0,
                              qy, qu, qv, qy, qu, qv, use_avx2);
}

/* =========================================================================
 * 4. Spatial Intra Prediction (4x4, 8x8, 16x16, Chroma 8x8)
 * ========================================================================= */

static inline uint8_t h264_avg3_u8(uint8_t a, uint8_t b, uint8_t c) {
    return (uint8_t)(((int32_t)a + 2 * (int32_t)b + (int32_t)c + 2) >> 2);
}

static inline void h264_load_intra_neighbors(
    const uint8_t *data, int64_t len, int64_t off, int64_t stride, int64_t n,
    int32_t avail_t, int32_t avail_l, int32_t avail_tl, int32_t avail_tr,
    uint8_t *t, uint8_t *l, uint8_t *tl_out, int32_t load_tr) {
    memset(t, 128, (size_t)(load_tr ? 2 * n : n));
    if (avail_t && off >= stride) {
        int64_t top_off = off - stride;
        memcpy(t, data + top_off, (size_t)n);
        if (load_tr) {
            if (avail_tr && ktv_span_bounds_ok(len, top_off, 2 * n)) {
                memcpy(t + n, data + top_off + n, (size_t)n);
            } else {
                memset(t + n, t[n - 1], (size_t)n);
            }
        }
    }
    if (avail_l && off >= 1) {
        for (int64_t i = 0; i < n; i++) {
            l[i] = data[off + i * stride - 1];
        }
    } else {
        memset(l, 128, (size_t)n);
    }
    if (avail_tl && off >= 1 && (off - 1) >= stride) {
        *tl_out = data[off - stride - 1];
    } else {
        *tl_out = 128;
    }
}

static inline int32_t h264_intra_nxn_mode_ok(int32_t mode, int32_t avail_t, int32_t avail_l, int32_t avail_tl) {
    switch (mode) {
        case 2: return 1;
        case 0:
        case 3:
        case 7: return avail_t != 0;
        case 1:
        case 8: return avail_l != 0;
        case 4:
        case 5:
        case 6: return avail_t != 0 && avail_l != 0 && avail_tl != 0;
        default: return 0;
    }
}

static void h264_pred_intra4x4_scalar(
    uint8_t *dst, int64_t stride, int32_t mode,
    const uint8_t *t, const uint8_t *l, uint8_t tl, int32_t avail_t, int32_t avail_l) {
    switch (mode) {
        case 0: {
            uint32_t r = h264_load_u32(t);
            for (int y = 0; y < 4; y++) h264_store_u32(dst + y * stride, r);
            break;
        }
        case 1: {
            for (int y = 0; y < 4; y++) h264_store_u32(dst + y * stride, (uint32_t)l[y] * 0x01010101u);
            break;
        }
        case 2: {
            int32_t sum = 0, cnt = 0;
            if (avail_t) {
                sum += t[0] + t[1] + t[2] + t[3];
                cnt += 4;
            }
            if (avail_l) {
                sum += l[0] + l[1] + l[2] + l[3];
                cnt += 4;
            }
            uint8_t dc = cnt > 0 ? (uint8_t)((sum + (cnt >> 1)) / cnt) : 128;
            uint32_t r = (uint32_t)dc * 0x01010101u;
            for (int y = 0; y < 4; y++) h264_store_u32(dst + y * stride, r);
            break;
        }
        case 3: {
            uint8_t d[7];
            for (int k = 0; k < 6; k++) d[k] = h264_avg3_u8(t[k], t[k + 1], t[k + 2]);
            d[6] = h264_avg3_u8(t[6], t[7], t[7]);
            for (int y = 0; y < 4; y++) memcpy(dst + y * stride, d + y, 4);
            break;
        }
        case 4: {
            uint8_t seq[9] = {l[3], l[2], l[1], l[0], tl, t[0], t[1], t[2], t[3]};
            uint8_t d[7];
            for (int k = 0; k < 7; k++) d[k] = h264_avg3_u8(seq[k], seq[k + 1], seq[k + 2]);
            for (int y = 0; y < 4; y++) memcpy(dst + y * stride, d + (3 - y), 4);
            break;
        }
        case 5: {
            uint8_t e0 = h264_avg2_u8(tl, t[0]);
            uint8_t e1 = h264_avg2_u8(t[0], t[1]);
            uint8_t e2 = h264_avg2_u8(t[1], t[2]);
            uint8_t e3 = h264_avg2_u8(t[2], t[3]);
            uint8_t o0 = h264_avg3_u8(l[2], l[1], l[0]);
            uint8_t o1 = h264_avg3_u8(l[1], l[0], tl);
            uint8_t o2 = h264_avg3_u8(l[0], tl, t[0]);
            uint8_t o3 = h264_avg3_u8(tl, t[0], t[1]);
            uint8_t o4 = h264_avg3_u8(t[0], t[1], t[2]);
            uint8_t o5 = h264_avg3_u8(t[1], t[2], t[3]);
            uint8_t rows[4][4] = {
                {e0, e1, e2, e3},
                {o2, o3, o4, o5},
                {o1, e0, e1, e2},
                {o0, o2, o3, o4},
            };
            for (int y = 0; y < 4; y++) memcpy(dst + y * stride, rows[y], 4);
            break;
        }
        case 6: {
            uint8_t e0 = h264_avg2_u8(tl, l[0]);
            uint8_t e1 = h264_avg2_u8(l[0], l[1]);
            uint8_t e2 = h264_avg2_u8(l[1], l[2]);
            uint8_t e3 = h264_avg2_u8(l[2], l[3]);
            uint8_t o0 = h264_avg3_u8(t[2], t[1], t[0]);
            uint8_t o1 = h264_avg3_u8(t[1], t[0], tl);
            uint8_t o2 = h264_avg3_u8(t[0], tl, l[0]);
            uint8_t o3 = h264_avg3_u8(tl, l[0], l[1]);
            uint8_t o4 = h264_avg3_u8(l[0], l[1], l[2]);
            uint8_t o5 = h264_avg3_u8(l[1], l[2], l[3]);
            uint8_t rows[4][4] = {
                {e0, o2, o1, o0},
                {e1, o3, e0, o2},
                {e2, o4, e1, o3},
                {e3, o5, e2, o4},
            };
            for (int y = 0; y < 4; y++) memcpy(dst + y * stride, rows[y], 4);
            break;
        }
        case 7: {
            uint8_t ev[5], od[5];
            for (int k = 0; k < 5; k++) {
                ev[k] = h264_avg2_u8(t[k], t[k + 1]);
                od[k] = h264_avg3_u8(t[k], t[k + 1], t[k + 2]);
            }
            memcpy(dst + 0 * stride, ev + 0, 4);
            memcpy(dst + 1 * stride, od + 0, 4);
            memcpy(dst + 2 * stride, ev + 1, 4);
            memcpy(dst + 3 * stride, od + 1, 4);
            break;
        }
        case 8: {
            uint8_t e0 = h264_avg2_u8(l[0], l[1]);
            uint8_t e1 = h264_avg2_u8(l[1], l[2]);
            uint8_t e2 = h264_avg2_u8(l[2], l[3]);
            uint8_t o0 = h264_avg3_u8(l[0], l[1], l[2]);
            uint8_t o1 = h264_avg3_u8(l[1], l[2], l[3]);
            uint8_t o2 = h264_avg3_u8(l[2], l[3], l[3]);
            uint8_t l3 = l[3];
            uint8_t rows[4][4] = {
                {e0, o0, e1, o1},
                {e1, o1, e2, o2},
                {e2, o2, l3, l3},
                {l3, l3, l3, l3},
            };
            for (int y = 0; y < 4; y++) memcpy(dst + y * stride, rows[y], 4);
            break;
        }
        default: break;
    }
}

static void h264_filter_1d_ref_scalar(uint8_t *buf, int len, uint8_t tl, int32_t avail_tl) {
    uint8_t raw[16];
    memcpy(raw, buf, (size_t)len);
    uint8_t prev0 = avail_tl ? tl : raw[0];
    buf[0] = h264_avg3_u8(prev0, raw[0], raw[1]);
    for (int i = 1; i < len - 1; i++) {
        buf[i] = h264_avg3_u8(raw[i - 1], raw[i], raw[i + 1]);
    }
    buf[len - 1] = h264_avg3_u8(raw[len - 2], raw[len - 1], raw[len - 1]);
}

static void h264_pred_vr_hd_8_scalar(
    uint8_t *dst, int64_t stride, const uint8_t *pri, const uint8_t *sec, uint8_t tl, int transpose) {
    uint8_t seq[16];
    for (int i = 0; i < 7; i++) seq[6 - i] = sec[i];
    seq[7] = tl;
    memcpy(seq + 8, pri, 8);
    uint8_t ev[8];
    for (int k = 0; k < 8; k++) ev[k] = h264_avg2_u8(seq[7 + k], seq[8 + k]);
    uint8_t od[14];
    for (int k = 0; k < 14; k++) od[k] = h264_avg3_u8(seq[k], seq[k + 1], seq[k + 2]);
    uint8_t blk[8][8];
    memcpy(blk[0], ev, 8);
    memcpy(blk[1], od + 6, 8);
    blk[2][0] = od[5]; memcpy(blk[2] + 1, ev, 7);
    blk[3][0] = od[4]; memcpy(blk[3] + 1, od + 6, 7);
    blk[4][0] = od[3]; blk[4][1] = od[5]; memcpy(blk[4] + 2, ev, 6);
    blk[5][0] = od[2]; blk[5][1] = od[4]; memcpy(blk[5] + 2, od + 6, 6);
    blk[6][0] = od[1]; blk[6][1] = od[3]; blk[6][2] = od[5]; memcpy(blk[6] + 3, ev, 5);
    blk[7][0] = od[0]; blk[7][1] = od[2]; blk[7][2] = od[4]; memcpy(blk[7] + 3, od + 6, 5);
    if (!transpose) {
        for (int y = 0; y < 8; y++) memcpy(dst + y * stride, blk[y], 8);
    } else {
        for (int y = 0; y < 8; y++) {
            uint8_t *row = dst + y * stride;
            for (int x = 0; x < 8; x++) row[x] = blk[x][y];
        }
    }
}

static void h264_pred_intra8x8_scalar(
    uint8_t *dst, int64_t stride, int32_t mode,
    const uint8_t *t, const uint8_t *l, uint8_t tl, int32_t avail_t, int32_t avail_l) {
    switch (mode) {
        case 0: {
            uint64_t r = h264_load_u64(t);
            for (int y = 0; y < 8; y++) h264_store_u64(dst + y * stride, r);
            break;
        }
        case 1: {
            for (int y = 0; y < 8; y++) h264_store_u64(dst + y * stride, (uint64_t)l[y] * 0x0101010101010101ULL);
            break;
        }
        case 2: {
            int32_t sum = 0, cnt = 0;
            if (avail_t) {
                for (int i = 0; i < 8; i++) sum += t[i];
                cnt += 8;
            }
            if (avail_l) {
                for (int i = 0; i < 8; i++) sum += l[i];
                cnt += 8;
            }
            uint8_t dc = cnt > 0 ? (uint8_t)((sum + (cnt >> 1)) / cnt) : 128;
            uint64_t r = (uint64_t)dc * 0x0101010101010101ULL;
            for (int y = 0; y < 8; y++) h264_store_u64(dst + y * stride, r);
            break;
        }
        case 3: {
            uint8_t d[15];
            for (int k = 0; k < 14; k++) d[k] = h264_avg3_u8(t[k], t[k + 1], t[k + 2]);
            d[14] = h264_avg3_u8(t[14], t[15], t[15]);
            for (int y = 0; y < 8; y++) memcpy(dst + y * stride, d + y, 8);
            break;
        }
        case 4: {
            uint8_t seq[17];
            for (int i = 0; i < 8; i++) seq[7 - i] = l[i];
            seq[8] = tl;
            memcpy(seq + 9, t, 8);
            uint8_t d[15];
            for (int k = 0; k < 15; k++) d[k] = h264_avg3_u8(seq[k], seq[k + 1], seq[k + 2]);
            for (int y = 0; y < 8; y++) memcpy(dst + y * stride, d + (7 - y), 8);
            break;
        }
        case 5: h264_pred_vr_hd_8_scalar(dst, stride, t, l, tl, 0); break;
        case 6: h264_pred_vr_hd_8_scalar(dst, stride, l, t, tl, 1); break;
        case 7: {
            uint8_t ev[11], od[11];
            for (int k = 0; k < 11; k++) {
                ev[k] = h264_avg2_u8(t[k], t[k + 1]);
                od[k] = h264_avg3_u8(t[k], t[k + 1], t[k + 2]);
            }
            for (int y = 0; y < 8; y++) {
                memcpy(dst + y * stride, ((y & 1) ? od : ev) + (y >> 1), 8);
            }
            break;
        }
        case 8: {
            uint8_t hu[24];
            for (int k = 0; k < 7; k++) {
                hu[2 * k] = h264_avg2_u8(l[k], l[k + 1]);
                uint8_t l2 = (k < 6) ? l[k + 2] : l[7];
                hu[2 * k + 1] = h264_avg3_u8(l[k], l[k + 1], l2);
            }
            memset(hu + 14, l[7], 10);
            for (int y = 0; y < 8; y++) memcpy(dst + y * stride, hu + 2 * y, 8);
            break;
        }
        default: break;
    }
}

static inline int32_t h264_plane_grad_scalar(const uint8_t *src, uint8_t tl, int n) {
    int half = n >> 1;
    int32_t grad = 0;
    for (int k = 0; k < half; k++) {
        int hi = (int32_t)src[half + k];
        int lo_idx = half - 2 - k;
        int lo = (lo_idx >= 0) ? (int32_t)src[lo_idx] : (int32_t)tl;
        grad += (k + 1) * (hi - lo);
    }
    return grad;
}

static void h264_pred_intra16x16_scalar(
    uint8_t *dst, int64_t stride, int32_t mode,
    const uint8_t *t, const uint8_t *l, uint8_t tl, int32_t avail_t, int32_t avail_l) {
    switch (mode) {
        case 0: {
            for (int y = 0; y < 16; y++) memcpy(dst + y * stride, t, 16);
            break;
        }
        case 1: {
            for (int y = 0; y < 16; y++) memset(dst + y * stride, l[y], 16);
            break;
        }
        case 2: {
            int32_t sum = 0, cnt = 0;
            if (avail_t) {
                for (int i = 0; i < 16; i++) sum += t[i];
                cnt += 16;
            }
            if (avail_l) {
                for (int i = 0; i < 16; i++) sum += l[i];
                cnt += 16;
            }
            uint8_t dc = cnt > 0 ? (uint8_t)((sum + (cnt >> 1)) / cnt) : 128;
            for (int y = 0; y < 16; y++) memset(dst + y * stride, dc, 16);
            break;
        }
        case 3: {
            int32_t hv = h264_plane_grad_scalar(t, tl, 16);
            int32_t vv = h264_plane_grad_scalar(l, tl, 16);
            int32_t a = 16 * ((int32_t)l[15] + (int32_t)t[15]);
            int32_t b = (5 * hv + 32) >> 6;
            int32_t c = (5 * vv + 32) >> 6;
            for (int y = 0; y < 16; y++) {
                uint8_t *row = dst + y * stride;
                int32_t base = a + c * (y - 7) + 16;
                for (int x = 0; x < 16; x++) {
                    row[x] = h264_clamp_u8((base + b * (x - 7)) >> 5);
                }
            }
            break;
        }
        default: break;
    }
}

static inline uint8_t h264_dc4_val(const uint8_t *t, const uint8_t *l, int32_t use_t, int32_t use_l) {
    int32_t sum = 0, cnt = 0;
    if (use_t) {
        sum += t[0] + t[1] + t[2] + t[3];
        cnt += 4;
    }
    if (use_l) {
        sum += l[0] + l[1] + l[2] + l[3];
        cnt += 4;
    }
    return cnt > 0 ? (uint8_t)((sum + (cnt >> 1)) / cnt) : 128;
}

static void h264_pred_chroma8x8_scalar(
    uint8_t *dst, int64_t stride, int32_t mode,
    const uint8_t *t, const uint8_t *l, uint8_t tl, int32_t avail_t, int32_t avail_l) {
    switch (mode) {
        case 0: {
            uint8_t dc_tl = h264_dc4_val(t, l, avail_t, avail_l);
            uint8_t dc_tr = h264_dc4_val(t + 4, l, avail_t, !avail_t && avail_l);
            uint8_t dc_bl = h264_dc4_val(t, l + 4, !avail_l && avail_t, avail_l);
            uint8_t dc_br = h264_dc4_val(t + 4, l + 4, avail_t, avail_l);
            uint64_t top_row = ((uint64_t)dc_tl * 0x01010101ULL) | (((uint64_t)dc_tr * 0x01010101ULL) << 32);
            uint64_t bot_row = ((uint64_t)dc_bl * 0x01010101ULL) | (((uint64_t)dc_br * 0x01010101ULL) << 32);
            for (int y = 0; y < 4; y++) h264_store_u64(dst + y * stride, top_row);
            for (int y = 4; y < 8; y++) h264_store_u64(dst + y * stride, bot_row);
            break;
        }
        case 1: {
            for (int y = 0; y < 8; y++) h264_store_u64(dst + y * stride, (uint64_t)l[y] * 0x0101010101010101ULL);
            break;
        }
        case 2: {
            uint64_t r = h264_load_u64(t);
            for (int y = 0; y < 8; y++) h264_store_u64(dst + y * stride, r);
            break;
        }
        case 3: {
            int32_t hv = h264_plane_grad_scalar(t, tl, 8);
            int32_t vv = h264_plane_grad_scalar(l, tl, 8);
            int32_t a = 16 * ((int32_t)l[7] + (int32_t)t[7]);
            int32_t b = (34 * hv + 32) >> 6;
            int32_t c = (34 * vv + 32) >> 6;
            for (int y = 0; y < 8; y++) {
                uint8_t *row = dst + y * stride;
                int32_t base = a + c * (y - 3) + 16;
                for (int x = 0; x < 8; x++) {
                    row[x] = h264_clamp_u8((base + b * (x - 3)) >> 5);
                }
            }
            break;
        }
        default: break;
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static inline __m128i h264_avg3_epi8_128(__m128i va, __m128i vb, __m128i vc) {
    __m128i a16 = _mm_cvtepu8_epi16(va);
    __m128i b16 = _mm_cvtepu8_epi16(vb);
    __m128i c16 = _mm_cvtepu8_epi16(vc);
    __m128i s = _mm_add_epi16(_mm_add_epi16(a16, _mm_slli_epi16(b16, 1)), _mm_add_epi16(c16, _mm_set1_epi16(2)));
    __m128i r = _mm_srli_epi16(s, 2);
    return _mm_packus_epi16(r, r);
}

H264_TARGET_AVX2 static inline __m128i h264_avg3_epi8_256(__m128i va, __m128i vb, __m128i vc) {
    __m256i a16 = _mm256_cvtepu8_epi16(va);
    __m256i b16 = _mm256_cvtepu8_epi16(vb);
    __m256i c16 = _mm256_cvtepu8_epi16(vc);
    __m256i s = _mm256_add_epi16(_mm256_add_epi16(a16, _mm256_slli_epi16(b16, 1)),
                                 _mm256_add_epi16(c16, _mm256_set1_epi16(2)));
    return h264_pack_i16_to_u8_avx2(_mm256_srli_epi16(s, 2));
}

H264_TARGET_AVX2 static void h264_pred_intra4x4_avx2(
    uint8_t *dst, int64_t stride, int32_t mode,
    const uint8_t *t, const uint8_t *l, uint8_t tl, int32_t avail_t, int32_t avail_l) {
    switch (mode) {
        case 0:
        case 1:
        case 2:
            h264_pred_intra4x4_scalar(dst, stride, mode, t, l, tl, avail_t, avail_l);
            break;
        case 3: {
            __m128i vt = _mm_loadl_epi64((const __m128i *)t);
            __m128i vt1 = _mm_shuffle_epi8(vt, _mm_setr_epi8(1, 2, 3, 4, 5, 6, 7, 7, -1, -1, -1, -1, -1, -1, -1, -1));
            __m128i vt2 = _mm_shuffle_epi8(vt, _mm_setr_epi8(2, 3, 4, 5, 6, 7, 7, 7, -1, -1, -1, -1, -1, -1, -1, -1));
            __m128i d = h264_avg3_epi8_128(vt, vt1, vt2);
            h264_store_u32(dst + 0 * stride, (uint32_t)_mm_cvtsi128_si32(d));
            h264_store_u32(dst + 1 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(d, 1)));
            h264_store_u32(dst + 2 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(d, 2)));
            h264_store_u32(dst + 3 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(d, 3)));
            break;
        }
        case 4: {
            uint8_t seq[16] = {l[3], l[2], l[1], l[0], tl, t[0], t[1], t[2], t[3], 0, 0, 0, 0, 0, 0, 0};
            __m128i vs = _mm_loadu_si128((const __m128i *)seq);
            __m128i d = h264_avg3_epi8_128(vs, _mm_srli_si128(vs, 1), _mm_srli_si128(vs, 2));
            h264_store_u32(dst + 0 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(d, 3)));
            h264_store_u32(dst + 1 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(d, 2)));
            h264_store_u32(dst + 2 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(d, 1)));
            h264_store_u32(dst + 3 * stride, (uint32_t)_mm_cvtsi128_si32(d));
            break;
        }
        case 5: {
            uint8_t seq[8] = {l[2], l[1], l[0], tl, t[0], t[1], t[2], t[3]};
            __m128i vs = _mm_loadl_epi64((const __m128i *)seq);
            __m128i ev = _mm_avg_epu8(_mm_srli_si128(vs, 3), _mm_srli_si128(vs, 4));
            __m128i od = h264_avg3_epi8_128(vs, _mm_srli_si128(vs, 1), _mm_srli_si128(vs, 2));
            __m128i comb = _mm_unpacklo_epi64(ev, od);
            const __m128i shuf = _mm_setr_epi8(
                0, 1, 2, 3,
                10, 11, 12, 13,
                9, 0, 1, 2,
                8, 10, 11, 12);
            __m128i blk = _mm_shuffle_epi8(comb, shuf);
            h264_store_u32(dst + 0 * stride, (uint32_t)_mm_cvtsi128_si32(blk));
            h264_store_u32(dst + 1 * stride, (uint32_t)_mm_extract_epi32(blk, 1));
            h264_store_u32(dst + 2 * stride, (uint32_t)_mm_extract_epi32(blk, 2));
            h264_store_u32(dst + 3 * stride, (uint32_t)_mm_extract_epi32(blk, 3));
            break;
        }
        case 6: {
            uint8_t seq[8] = {t[2], t[1], t[0], tl, l[0], l[1], l[2], l[3]};
            __m128i vs = _mm_loadl_epi64((const __m128i *)seq);
            __m128i ev = _mm_avg_epu8(_mm_srli_si128(vs, 3), _mm_srli_si128(vs, 4));
            __m128i od = h264_avg3_epi8_128(vs, _mm_srli_si128(vs, 1), _mm_srli_si128(vs, 2));
            __m128i comb = _mm_unpacklo_epi64(ev, od);
            const __m128i shuf = _mm_setr_epi8(
                0, 10, 9, 8,
                1, 11, 0, 10,
                2, 12, 1, 11,
                3, 13, 2, 12);
            __m128i blk = _mm_shuffle_epi8(comb, shuf);
            h264_store_u32(dst + 0 * stride, (uint32_t)_mm_cvtsi128_si32(blk));
            h264_store_u32(dst + 1 * stride, (uint32_t)_mm_extract_epi32(blk, 1));
            h264_store_u32(dst + 2 * stride, (uint32_t)_mm_extract_epi32(blk, 2));
            h264_store_u32(dst + 3 * stride, (uint32_t)_mm_extract_epi32(blk, 3));
            break;
        }
        case 7: {
            __m128i vt = _mm_loadl_epi64((const __m128i *)t);
            __m128i vt1 = _mm_srli_si128(vt, 1);
            __m128i ev = _mm_avg_epu8(vt, vt1);
            __m128i od = h264_avg3_epi8_128(vt, vt1, _mm_srli_si128(vt, 2));
            h264_store_u32(dst + 0 * stride, (uint32_t)_mm_cvtsi128_si32(ev));
            h264_store_u32(dst + 1 * stride, (uint32_t)_mm_cvtsi128_si32(od));
            h264_store_u32(dst + 2 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(ev, 1)));
            h264_store_u32(dst + 3 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(od, 1)));
            break;
        }
        case 8: {
            uint8_t lp[8] = {l[0], l[1], l[2], l[3], l[3], l[3], l[3], l[3]};
            __m128i vl = _mm_loadl_epi64((const __m128i *)lp);
            __m128i ev = _mm_avg_epu8(vl, _mm_srli_si128(vl, 1));
            __m128i od = h264_avg3_epi8_128(vl, _mm_srli_si128(vl, 1), _mm_srli_si128(vl, 2));
            __m128i comb = _mm_unpacklo_epi64(ev, od);
            const __m128i shuf = _mm_setr_epi8(
                0, 8, 1, 9,
                1, 9, 2, 10,
                2, 10, 3, 3,
                3, 3, 3, 3);
            __m128i blk = _mm_shuffle_epi8(comb, shuf);
            h264_store_u32(dst + 0 * stride, (uint32_t)_mm_cvtsi128_si32(blk));
            h264_store_u32(dst + 1 * stride, (uint32_t)_mm_extract_epi32(blk, 1));
            h264_store_u32(dst + 2 * stride, (uint32_t)_mm_extract_epi32(blk, 2));
            h264_store_u32(dst + 3 * stride, (uint32_t)_mm_extract_epi32(blk, 3));
            break;
        }
        default: break;
    }
}

H264_TARGET_AVX2 static void h264_filter_intra8x8_ref_avx2(
    uint8_t *t16, uint8_t *l8, uint8_t tl_raw,
    int32_t avail_t, int32_t avail_l, int32_t avail_tl, uint8_t *tl_out) {
    uint8_t t0_raw = t16[0];
    uint8_t l0_raw = l8[0];
    if (avail_t) {
        __m128i vt = _mm_loadu_si128((const __m128i *)t16);
        uint8_t prev0 = avail_tl ? tl_raw : t0_raw;
        __m128i va = _mm_alignr_epi8(vt, _mm_set1_epi8((char)prev0), 15);
        __m128i vc = _mm_alignr_epi8(_mm_set1_epi8((char)t16[15]), vt, 1);
        _mm_storeu_si128((__m128i *)t16, h264_avg3_epi8_256(va, vt, vc));
    }
    if (avail_l) {
        __m128i vl = _mm_loadl_epi64((const __m128i *)l8);
        uint8_t prev0 = avail_tl ? tl_raw : l0_raw;
        __m128i va = _mm_or_si128(_mm_slli_si128(vl, 1), _mm_cvtsi32_si128((int32_t)prev0));
        __m128i vc = _mm_or_si128(_mm_srli_si128(vl, 1), _mm_slli_si128(_mm_cvtsi32_si128((int32_t)l8[7]), 7));
        _mm_storel_epi64((__m128i *)l8, h264_avg3_epi8_128(va, vl, vc));
    }
    if (!avail_tl) {
        *tl_out = 128;
        return;
    }
    uint8_t le = avail_l ? l0_raw : tl_raw;
    uint8_t te = avail_t ? t0_raw : tl_raw;
    *tl_out = h264_avg3_u8(le, tl_raw, te);
}

H264_TARGET_AVX2 static void h264_pred_vr_hd_8_avx2(
    uint8_t *dst, int64_t stride, const uint8_t *pri, const uint8_t *sec, uint8_t tl, int transpose) {
    uint8_t seq[16];
    for (int i = 0; i < 7; i++) seq[6 - i] = sec[i];
    seq[7] = tl;
    memcpy(seq + 8, pri, 8);
    __m128i vs = _mm_loadu_si128((const __m128i *)seq);
    __m128i vs_hi = _mm_srli_si128(vs, 7);
    __m128i vev = _mm_avg_epu8(vs_hi, _mm_srli_si128(vs_hi, 1));
    __m128i vod = h264_avg3_epi8_256(vs, _mm_srli_si128(vs, 1), _mm_srli_si128(vs, 2));

    uint8_t od[16];
    _mm_storeu_si128((__m128i *)od, vod);

    __m128i r0 = vev;
    __m128i r1 = _mm_srli_si128(vod, 6);
    __m128i r2 = _mm_or_si128(_mm_slli_si128(r0, 1), _mm_cvtsi32_si128((int32_t)od[5]));
    __m128i r3 = _mm_or_si128(_mm_slli_si128(r1, 1), _mm_cvtsi32_si128((int32_t)od[4]));
    __m128i r4 = _mm_or_si128(_mm_slli_si128(r2, 1), _mm_cvtsi32_si128((int32_t)od[3]));
    __m128i r5 = _mm_or_si128(_mm_slli_si128(r3, 1), _mm_cvtsi32_si128((int32_t)od[2]));
    __m128i r6 = _mm_or_si128(_mm_slli_si128(r4, 1), _mm_cvtsi32_si128((int32_t)od[1]));
    __m128i r7 = _mm_or_si128(_mm_slli_si128(r5, 1), _mm_cvtsi32_si128((int32_t)od[0]));

    if (!transpose) {
        _mm_storel_epi64((__m128i *)(dst + 0 * stride), r0);
        _mm_storel_epi64((__m128i *)(dst + 1 * stride), r1);
        _mm_storel_epi64((__m128i *)(dst + 2 * stride), r2);
        _mm_storel_epi64((__m128i *)(dst + 3 * stride), r3);
        _mm_storel_epi64((__m128i *)(dst + 4 * stride), r4);
        _mm_storel_epi64((__m128i *)(dst + 5 * stride), r5);
        _mm_storel_epi64((__m128i *)(dst + 6 * stride), r6);
        _mm_storel_epi64((__m128i *)(dst + 7 * stride), r7);
        return;
    }

    __m128i t0 = _mm_unpacklo_epi8(r0, r1);
    __m128i t1 = _mm_unpacklo_epi8(r2, r3);
    __m128i t2 = _mm_unpacklo_epi8(r4, r5);
    __m128i t3 = _mm_unpacklo_epi8(r6, r7);
    __m128i u0 = _mm_unpacklo_epi16(t0, t1);
    __m128i u1 = _mm_unpackhi_epi16(t0, t1);
    __m128i u2 = _mm_unpacklo_epi16(t2, t3);
    __m128i u3 = _mm_unpackhi_epi16(t2, t3);
    __m128i c01 = _mm_unpacklo_epi32(u0, u2);
    __m128i c23 = _mm_unpackhi_epi32(u0, u2);
    __m128i c45 = _mm_unpacklo_epi32(u1, u3);
    __m128i c67 = _mm_unpackhi_epi32(u1, u3);
    _mm_storel_epi64((__m128i *)(dst + 0 * stride), c01);
    _mm_storel_epi64((__m128i *)(dst + 1 * stride), _mm_unpackhi_epi64(c01, c01));
    _mm_storel_epi64((__m128i *)(dst + 2 * stride), c23);
    _mm_storel_epi64((__m128i *)(dst + 3 * stride), _mm_unpackhi_epi64(c23, c23));
    _mm_storel_epi64((__m128i *)(dst + 4 * stride), c45);
    _mm_storel_epi64((__m128i *)(dst + 5 * stride), _mm_unpackhi_epi64(c45, c45));
    _mm_storel_epi64((__m128i *)(dst + 6 * stride), c67);
    _mm_storel_epi64((__m128i *)(dst + 7 * stride), _mm_unpackhi_epi64(c67, c67));
}

H264_TARGET_AVX2 static void h264_pred_intra8x8_avx2(
    uint8_t *dst, int64_t stride, int32_t mode,
    const uint8_t *t, const uint8_t *l, uint8_t tl, int32_t avail_t, int32_t avail_l) {
    switch (mode) {
        case 0:
        case 1:
        case 2:
            h264_pred_intra8x8_scalar(dst, stride, mode, t, l, tl, avail_t, avail_l);
            break;
        case 3: {
            __m128i vt = _mm_loadu_si128((const __m128i *)t);
            __m128i t15 = _mm_set1_epi8((char)t[15]);
            __m128i vt1 = _mm_alignr_epi8(t15, vt, 1);
            __m128i vt2 = _mm_alignr_epi8(t15, vt, 2);
            uint8_t d[16];
            _mm_storeu_si128((__m128i *)d, h264_avg3_epi8_256(vt, vt1, vt2));
            for (int y = 0; y < 8; y++) memcpy(dst + y * stride, d + y, 8);
            break;
        }
        case 4: {
            uint8_t seq[18];
            for (int i = 0; i < 8; i++) seq[7 - i] = l[i];
            seq[8] = tl;
            memcpy(seq + 9, t, 8);
            seq[17] = 0;
            __m128i vs0 = _mm_loadu_si128((const __m128i *)seq);
            __m128i vs1 = _mm_loadu_si128((const __m128i *)(seq + 1));
            __m128i vs2 = _mm_loadu_si128((const __m128i *)(seq + 2));
            uint8_t d[16];
            _mm_storeu_si128((__m128i *)d, h264_avg3_epi8_256(vs0, vs1, vs2));
            for (int y = 0; y < 8; y++) memcpy(dst + y * stride, d + (7 - y), 8);
            break;
        }
        case 5: h264_pred_vr_hd_8_avx2(dst, stride, t, l, tl, 0); break;
        case 6: h264_pred_vr_hd_8_avx2(dst, stride, l, t, tl, 1); break;
        case 7: {
            __m128i vt = _mm_loadu_si128((const __m128i *)t);
            __m128i t15 = _mm_set1_epi8((char)t[15]);
            __m128i vt1 = _mm_alignr_epi8(t15, vt, 1);
            __m128i vt2 = _mm_alignr_epi8(t15, vt, 2);
            uint8_t ev[16], od[16];
            _mm_storeu_si128((__m128i *)ev, _mm_avg_epu8(vt, vt1));
            _mm_storeu_si128((__m128i *)od, h264_avg3_epi8_256(vt, vt1, vt2));
            for (int y = 0; y < 8; y++) {
                memcpy(dst + y * stride, ((y & 1) ? od : ev) + (y >> 1), 8);
            }
            break;
        }
        case 8: {
            uint8_t lp[16];
            memcpy(lp, l, 8);
            memset(lp + 8, l[7], 8);
            __m128i vl = _mm_loadl_epi64((const __m128i *)lp);
            __m128i vl1 = _mm_loadl_epi64((const __m128i *)(lp + 1));
            __m128i vl2 = _mm_loadl_epi64((const __m128i *)(lp + 2));
            __m128i ev = _mm_avg_epu8(vl, vl1);
            __m128i od = h264_avg3_epi8_128(vl, vl1, vl2);
            __m128i interleaved = _mm_unpacklo_epi8(ev, od);
            uint8_t hu[24];
            _mm_storeu_si128((__m128i *)hu, interleaved);
            memset(hu + 14, l[7], 10);
            for (int y = 0; y < 8; y++) memcpy(dst + y * stride, hu + 2 * y, 8);
            break;
        }
        default: break;
    }
}

H264_TARGET_AVX2 static void h264_pred_intra16x16_avx2(
    uint8_t *dst, int64_t stride, int32_t mode,
    const uint8_t *t, const uint8_t *l, uint8_t tl, int32_t avail_t, int32_t avail_l) {
    switch (mode) {
        case 0: {
            __m128i row = _mm_loadu_si128((const __m128i *)t);
            for (int y = 0; y < 16; y++) _mm_storeu_si128((__m128i *)(dst + y * stride), row);
            break;
        }
        case 1: {
            for (int y = 0; y < 16; y++) {
                _mm_storeu_si128((__m128i *)(dst + y * stride), _mm_set1_epi8((char)l[y]));
            }
            break;
        }
        case 2: {
            __m128i zero = _mm_setzero_si128();
            int32_t sum = 0, cnt = 0;
            if (avail_t) {
                __m128i s = _mm_sad_epu8(_mm_loadu_si128((const __m128i *)t), zero);
                sum += _mm_cvtsi128_si32(s) + _mm_extract_epi32(s, 2);
                cnt += 16;
            }
            if (avail_l) {
                __m128i s = _mm_sad_epu8(_mm_loadu_si128((const __m128i *)l), zero);
                sum += _mm_cvtsi128_si32(s) + _mm_extract_epi32(s, 2);
                cnt += 16;
            }
            uint8_t dc = cnt > 0 ? (uint8_t)((sum + (cnt >> 1)) / cnt) : 128;
            __m128i row = _mm_set1_epi8((char)dc);
            for (int y = 0; y < 16; y++) _mm_storeu_si128((__m128i *)(dst + y * stride), row);
            break;
        }
        case 3: {
            int32_t hv = h264_plane_grad_scalar(t, tl, 16);
            int32_t vv = h264_plane_grad_scalar(l, tl, 16);
            int32_t a = 16 * ((int32_t)l[15] + (int32_t)t[15]);
            int32_t b = (5 * hv + 32) >> 6;
            int32_t c = (5 * vv + 32) >> 6;
            __m256i vdx = _mm256_setr_epi16(-7, -6, -5, -4, -3, -2, -1, 0, 1, 2, 3, 4, 5, 6, 7, 8);
            __m256i vb = _mm256_set1_epi16((int16_t)b);
            __m256i base_row = _mm256_add_epi16(_mm256_set1_epi16((int16_t)(a + 16)), _mm256_mullo_epi16(vb, vdx));
            __m256i vc = _mm256_set1_epi16((int16_t)c);
            __m256i acc = _mm256_sub_epi16(base_row, _mm256_mullo_epi16(vc, _mm256_set1_epi16(7)));
            for (int y = 0; y < 16; y++) {
                __m128i row = h264_pack_i16_to_u8_avx2(_mm256_srai_epi16(acc, 5));
                _mm_storeu_si128((__m128i *)(dst + y * stride), row);
                acc = _mm256_add_epi16(acc, vc);
            }
            break;
        }
        default: break;
    }
}

H264_TARGET_AVX2 static void h264_pred_chroma8x8_avx2(
    uint8_t *dst, int64_t stride, int32_t mode,
    const uint8_t *t, const uint8_t *l, uint8_t tl, int32_t avail_t, int32_t avail_l) {
    if (mode != 3) {
        h264_pred_chroma8x8_scalar(dst, stride, mode, t, l, tl, avail_t, avail_l);
        return;
    }
    int32_t hv = h264_plane_grad_scalar(t, tl, 8);
    int32_t vv = h264_plane_grad_scalar(l, tl, 8);
    int32_t a = 16 * ((int32_t)l[7] + (int32_t)t[7]);
    int32_t b = (34 * hv + 32) >> 6;
    int32_t c = (34 * vv + 32) >> 6;
    __m256i vdx = _mm256_setr_epi16(-3, -2, -1, 0, 1, 2, 3, 4, -3, -2, -1, 0, 1, 2, 3, 4);
    __m256i vdy = _mm256_setr_epi16(-3, -3, -3, -3, -3, -3, -3, -3, -2, -2, -2, -2, -2, -2, -2, -2);
    __m256i vb = _mm256_set1_epi16((int16_t)b);
    __m256i vc = _mm256_set1_epi16((int16_t)c);
    __m256i vc2 = _mm256_slli_epi16(vc, 1);
    __m256i acc = _mm256_add_epi16(
        _mm256_add_epi16(_mm256_set1_epi16((int16_t)(a + 16)), _mm256_mullo_epi16(vb, vdx)),
        _mm256_mullo_epi16(vc, vdy));
    for (int y = 0; y < 8; y += 2) {
        __m128i pair = h264_pack_i16_to_u8_avx2(_mm256_srai_epi16(acc, 5));
        _mm_storel_epi64((__m128i *)(dst + y * stride), pair);
        _mm_storel_epi64((__m128i *)(dst + (y + 1) * stride), _mm_unpackhi_epi64(pair, pair));
        acc = _mm256_add_epi16(acc, vc2);
    }
}
#endif

int32_t ktv_h264_pred_intra4x4(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    int32_t mode, int32_t avail_t, int32_t avail_l, int32_t avail_tl, int32_t avail_tr) {
    if (!plane.data || !ktv_plane_bounds_ok(plane.len, off, stride, 4, 4)) return 0;
    if (!h264_intra_nxn_mode_ok(mode, avail_t, avail_l, avail_tl)) return 0;
    uint8_t t[8], l[4], tl = 128;
    int32_t diag = (avail_t && avail_l && avail_tl) ? 1 : 0;
    h264_load_intra_neighbors(plane.data, plane.len, off, stride, 4, avail_t, avail_l, diag, avail_tr, t, l, &tl, 1);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_pred_intra4x4_avx2(plane.data + off, stride, mode, t, l, tl, avail_t, avail_l);
        return 1;
    }
#endif
    h264_pred_intra4x4_scalar(plane.data + off, stride, mode, t, l, tl, avail_t, avail_l);
    return 1;
}

int32_t ktv_h264_pred_intra8x8(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    int32_t mode, int32_t avail_t, int32_t avail_l, int32_t avail_tl, int32_t avail_tr) {
    if (!plane.data || !ktv_plane_bounds_ok(plane.len, off, stride, 8, 8)) return 0;
    if (!h264_intra_nxn_mode_ok(mode, avail_t, avail_l, avail_tl)) return 0;
    uint8_t t[16], l[8], tl_raw = 128, tl = 128;
    h264_load_intra_neighbors(plane.data, plane.len, off, stride, 8, avail_t, avail_l, avail_tl, avail_tr, t, l, &tl_raw, 1);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_filter_intra8x8_ref_avx2(t, l, tl_raw, avail_t, avail_l, avail_tl, &tl);
        h264_pred_intra8x8_avx2(plane.data + off, stride, mode, t, l, tl, avail_t, avail_l);
        return 1;
    }
#endif
    uint8_t t0_raw = t[0], l0_raw = l[0];
    if (avail_t) h264_filter_1d_ref_scalar(t, 16, tl_raw, avail_tl);
    if (avail_l) h264_filter_1d_ref_scalar(l, 8, tl_raw, avail_tl);
    tl = avail_tl ? h264_avg3_u8(avail_l ? l0_raw : tl_raw, tl_raw, avail_t ? t0_raw : tl_raw) : 128;
    h264_pred_intra8x8_scalar(plane.data + off, stride, mode, t, l, tl, avail_t, avail_l);
    return 1;
}

int32_t ktv_h264_pred_intra16x16(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    int32_t mode, int32_t avail_t, int32_t avail_l, int32_t avail_tl) {
    if (!plane.data || !ktv_plane_bounds_ok(plane.len, off, stride, 16, 16)) return 0;
    if (mode == 0 && !avail_t) return 0;
    if (mode == 1 && !avail_l) return 0;
    if (mode == 3 && (!avail_t || !avail_l || !avail_tl)) return 0;
    if (mode < 0 || mode > 3) return 0;
    uint8_t t[16], l[16], tl = 128;
    int32_t diag = (avail_t && avail_l && avail_tl) ? 1 : 0;
    h264_load_intra_neighbors(plane.data, plane.len, off, stride, 16, avail_t, avail_l, diag, 0, t, l, &tl, 0);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_pred_intra16x16_avx2(plane.data + off, stride, mode, t, l, tl, avail_t, avail_l);
        return 1;
    }
#endif
    h264_pred_intra16x16_scalar(plane.data + off, stride, mode, t, l, tl, avail_t, avail_l);
    return 1;
}

int32_t ktv_h264_pred_chroma8x8(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    int32_t mode, int32_t avail_t, int32_t avail_l, int32_t avail_tl) {
    if (!plane.data || !ktv_plane_bounds_ok(plane.len, off, stride, 8, 8)) return 0;
    if (mode == 1 && !avail_l) return 0;
    if (mode == 2 && !avail_t) return 0;
    if (mode == 3 && (!avail_t || !avail_l || !avail_tl)) return 0;
    if (mode < 0 || mode > 3) return 0;
    uint8_t t[8], l[8], tl = 128;
    int32_t diag = (avail_t && avail_l && avail_tl) ? 1 : 0;
    h264_load_intra_neighbors(plane.data, plane.len, off, stride, 8, avail_t, avail_l, diag, 0, t, l, &tl, 0);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2) != 0) {
        h264_pred_chroma8x8_avx2(plane.data + off, stride, mode, t, l, tl, avail_t, avail_l);
        return 1;
    }
#endif
    h264_pred_chroma8x8_scalar(plane.data + off, stride, mode, t, l, tl, avail_t, avail_l);
    return 1;
}

/* =========================================================================
 * Stateless H.264 Multi-Threaded Non-Reference B-Frame Bridge
 * ========================================================================= */

#define KTV_H264_MT_MAX_CTX  8
#define KTV_H264_MT_MAX_JOBS 32
#define KTV_H264_MT_MAX_BUFS 32

typedef struct {
    int32_t in_use;
    uint8_t *pool_y;
    uint8_t *pool_u;
    uint8_t *pool_v;
    int64_t pool_y_len;
    int64_t pool_u_len;
    int64_t pool_v_len;
    const int32_t *col_mvs_i32;
    int64_t col_mvs_len;
    int64_t num_slots;
    int64_t y_bytes;
    int64_t c_bytes;
    int64_t n4;
    uint8_t *mt_y;
    uint8_t *mt_u;
    uint8_t *mt_v;
    int64_t mt_y_len;
    int64_t mt_u_len;
    int64_t mt_v_len;
    int32_t *mt_col_i32;
    int64_t mt_col_len;
    int64_t mt_num_bufs;
    int64_t mt_y_bytes;
    int64_t mt_c_bytes;
    int64_t mt_n4;
    int64_t mt_y_str;
    int64_t mt_c_str;
    int64_t mt_frame_h;
    int64_t mt_mb_h;
    _Alignas(64) volatile int32_t job_state[KTV_H264_MT_MAX_JOBS];
    _Alignas(64) volatile int32_t job_waiters[KTV_H264_MT_MAX_JOBS];
    struct { _Alignas(64) volatile int32_t v; } buf_gen_cl[KTV_H264_MT_MAX_BUFS];
    struct {
        _Alignas(64) volatile int32_t row_px;
        volatile int32_t col_mby;
        volatile int32_t aborted;
    } buf_prog[KTV_H264_MT_MAX_BUFS];
    _Alignas(64) volatile int32_t row_waiters;
#if defined(_WIN32)
    _Alignas(64) SRWLOCK job_lock;
    CONDITION_VARIABLE job_cv;
    SRWLOCK row_lock;
    CONDITION_VARIABLE row_cv;
#endif
} ktv_h264_mt_ctx;

static ktv_h264_mt_ctx g_h264_mt_ctxs[KTV_H264_MT_MAX_CTX];
static volatile int32_t g_h264_mt_lock = 0;

static inline void ktv_h264_mt_spin_lock(void) {
    // Invariant(H264MtLock): serialize MT context table allocation and free via acquire/release atomic spinlock on g_h264_mt_lock.
    // Cost: removing lets concurrent decoders allocate or clear the same slot.
    while (__atomic_exchange_n(&g_h264_mt_lock, 1, __ATOMIC_ACQUIRE) != 0) {}
}

static inline void ktv_h264_mt_spin_unlock(void) {
    __atomic_store_n(&g_h264_mt_lock, 0, __ATOMIC_RELEASE);
}

static inline void ktv_h264_mt_wake_rows(ktv_h264_mt_ctx *c) {
    if (__atomic_load_n(&c->row_waiters, __ATOMIC_SEQ_CST) > 0) {
#if defined(_WIN32)
        AcquireSRWLockExclusive(&c->row_lock);
        WakeAllConditionVariable(&c->row_cv);
        ReleaseSRWLockExclusive(&c->row_lock);
#endif
    }
}

int64_t ktv_h264_mt_alloc_ctx(void) {
    ktv_h264_mt_spin_lock();
    int64_t found = -1;
    for (int64_t i = 0; i < KTV_H264_MT_MAX_CTX; i++) {
        if (!__atomic_load_n(&g_h264_mt_ctxs[i].in_use, __ATOMIC_ACQUIRE)) {
            memset(&g_h264_mt_ctxs[i], 0, sizeof(ktv_h264_mt_ctx));
#if defined(_WIN32)
            InitializeSRWLock(&g_h264_mt_ctxs[i].job_lock);
            InitializeConditionVariable(&g_h264_mt_ctxs[i].job_cv);
            InitializeSRWLock(&g_h264_mt_ctxs[i].row_lock);
            InitializeConditionVariable(&g_h264_mt_ctxs[i].row_cv);
#endif
            __atomic_store_n(&g_h264_mt_ctxs[i].in_use, 1, __ATOMIC_RELEASE);
            found = i;
            break;
        }
    }
    ktv_h264_mt_spin_unlock();
    return found;
}

void ktv_h264_mt_free_ctx(int64_t id) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX) return;
    ktv_h264_mt_spin_lock();
    __atomic_store_n(&g_h264_mt_ctxs[id].in_use, 0, __ATOMIC_SEQ_CST);
    memset(&g_h264_mt_ctxs[id], 0, sizeof(ktv_h264_mt_ctx));
    ktv_h264_mt_spin_unlock();
}

void ktv_h264_mt_bind_dpb(
    int64_t id,
    ktv_bytes_rw pool_y, ktv_bytes_rw pool_u, ktv_bytes_rw pool_v, ktv_i32_ro col_mvs_i32,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes, int64_t n4) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX) return;
    if (num_slots <= 0 || num_slots > 17 || y_bytes <= 0 || c_bytes <= 0 || n4 < 0) return;
    int64_t py = 0, pc = 0, cm = 0, cn4 = 0;
    if (!ktv_mul_i64_ok(num_slots, y_bytes, &py) ||
        !ktv_mul_i64_ok(num_slots, c_bytes, &pc) ||
        !ktv_mul_i64_ok(n4, 4, &cn4) ||
        !ktv_mul_i64_ok(num_slots, cn4, &cm)) return;
    if (!pool_y.data || !pool_u.data || !pool_v.data) return;
    if (pool_y.len < py || pool_u.len < pc || pool_v.len < pc) return;
    if (cm > 0 && (!col_mvs_i32.data || col_mvs_i32.len < cm)) return;
    ktv_h264_mt_spin_lock();
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) {
        c->pool_y = pool_y.data;
        c->pool_u = pool_u.data;
        c->pool_v = pool_v.data;
        c->pool_y_len = pool_y.len;
        c->pool_u_len = pool_u.len;
        c->pool_v_len = pool_v.len;
        c->col_mvs_i32 = col_mvs_i32.data;
        c->col_mvs_len = col_mvs_i32.len;
        c->num_slots = num_slots;
        c->y_bytes = y_bytes;
        c->c_bytes = c_bytes;
        c->n4 = n4;
        // Invariant(H264MtDpbFence): issue release fence after publishing DPB pointers, lengths, and n4 into the MT context slot.
        // Cost: removing allows worker threads to observe stale pointers or lengths.
        __atomic_thread_fence(__ATOMIC_RELEASE);
    }
    ktv_h264_mt_spin_unlock();
}

int32_t ktv_h264_mt_bind_bufs(
    int64_t id,
    ktv_bytes_rw mt_y, ktv_bytes_rw mt_u, ktv_bytes_rw mt_v, ktv_i32_rw mt_col_i32,
    int64_t num_bufs, int64_t y_bytes, int64_t c_bytes, int64_t n4,
    int64_t y_str, int64_t c_str, int64_t mb_h) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX) return 0;
    if (num_bufs <= 0 || num_bufs > KTV_H264_MT_MAX_BUFS || y_bytes <= 0 || c_bytes <= 0 || n4 < 0) return 0;
    if (y_str < 16 || c_str < 8 || mb_h <= 0 || mb_h > 512) return 0;
    int64_t frame_h = 0, ch = 0, min_yb = 0, min_cb = 0;
    if (!ktv_mul_i64_ok(mb_h, 16, &frame_h) || !ktv_mul_i64_ok(mb_h, 8, &ch) ||
        !ktv_mul_i64_ok(frame_h, y_str, &min_yb) || !ktv_mul_i64_ok(ch, c_str, &min_cb)) return 0;
    if (y_bytes < min_yb || c_bytes < min_cb) return 0;
    if (n4 > 0 && (n4 % mb_h) != 0) return 0;
    int64_t py = 0, pc = 0, cn4 = 0, cm = 0;
    if (!ktv_mul_i64_ok(num_bufs, y_bytes, &py) ||
        !ktv_mul_i64_ok(num_bufs, c_bytes, &pc) ||
        !ktv_mul_i64_ok(n4, 4, &cn4) ||
        !ktv_mul_i64_ok(num_bufs, cn4, &cm)) return 0;
    if (!mt_y.data || !mt_u.data || !mt_v.data) return 0;
    if (mt_y.len < py || mt_u.len < pc || mt_v.len < pc) return 0;
    if (cm > 0 && (!mt_col_i32.data || mt_col_i32.len < cm)) return 0;
    int32_t bound = 0;
    ktv_h264_mt_spin_lock();
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) {
        c->mt_y = mt_y.data;
        c->mt_u = mt_u.data;
        c->mt_v = mt_v.data;
        c->mt_y_len = mt_y.len;
        c->mt_u_len = mt_u.len;
        c->mt_v_len = mt_v.len;
        c->mt_col_i32 = mt_col_i32.data;
        c->mt_col_len = mt_col_i32.len;
        c->mt_num_bufs = num_bufs;
        c->mt_y_bytes = y_bytes;
        c->mt_c_bytes = c_bytes;
        c->mt_n4 = n4;
        c->mt_y_str = y_str;
        c->mt_c_str = c_str;
        c->mt_frame_h = frame_h;
        c->mt_mb_h = mb_h;
        for (int64_t b = 0; b < KTV_H264_MT_MAX_BUFS; b++) {
            __atomic_store_n(&c->buf_gen_cl[b].v, 0, __ATOMIC_RELAXED);
            __atomic_store_n(&c->buf_prog[b].row_px, 0, __ATOMIC_RELAXED);
            __atomic_store_n(&c->buf_prog[b].col_mby, 0, __ATOMIC_RELAXED);
            __atomic_store_n(&c->buf_prog[b].aborted, 0, __ATOMIC_RELAXED);
        }
        __atomic_thread_fence(__ATOMIC_RELEASE);
        bound = 1;
    }
    ktv_h264_mt_spin_unlock();
    return bound;
}

static inline int h264_mt_spans_disjoint(const void *a, size_t a_bytes, const void *b, size_t b_bytes) {
    if (a_bytes == 0 || b_bytes == 0) return 1;
    uintptr_t aa = (uintptr_t)a;
    uintptr_t bb = (uintptr_t)b;
    return (aa >= bb) ? ((aa - bb) >= b_bytes) : ((bb - aa) >= a_bytes);
}

int32_t ktv_h264_mt_reset_buf(int64_t id, int32_t buf_id, int32_t gen) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || gen <= 0) return 0;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return 0;
    if (buf_id < 0 || buf_id >= c->mt_num_bufs) return 0;
    // Invariant(H264MtBufGen): clear progress and abort state before publishing the new positive generation id.
    // Cost: removing lets waiting workers observe stale completion rows from the prior generation.
    __atomic_store_n(&c->buf_prog[buf_id].row_px, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->buf_prog[buf_id].col_mby, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->buf_prog[buf_id].aborted, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->buf_gen_cl[buf_id].v, gen, __ATOMIC_SEQ_CST);
    ktv_h264_mt_wake_rows(c);
    return 1;
}

void ktv_h264_mt_abort_buf(int64_t id, int32_t buf_id, int32_t gen) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || gen <= 0) return;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return;
    if (buf_id < 0 || buf_id >= c->mt_num_bufs) return;
    if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return;
    __atomic_store_n(&c->buf_prog[buf_id].aborted, 1, __ATOMIC_SEQ_CST);
    ktv_h264_mt_wake_rows(c);
}

int32_t ktv_h264_mt_commit_rows(
    int64_t id, int32_t buf_id, int32_t gen,
    ktv_bytes_ro src_y, ktv_bytes_ro src_u, ktv_bytes_ro src_v,
    int32_t y_from, int32_t y_to, int32_t ready_px) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || gen <= 0) return 0;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return 0;
    if (buf_id < 0 || buf_id >= c->mt_num_bufs || !c->mt_y || !c->mt_u || !c->mt_v) return 0;
    if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return 0;
    int64_t fh = c->mt_frame_h;
    if (y_from < 0 || y_to < y_from || y_to > fh || (y_from & 1) != 0 || (y_to & 1) != 0) return 0;
    if (ready_px < 0 || ready_px > fh) return 0;
    if (!src_y.data || !src_u.data || !src_v.data) return 0;
    int64_t rows = (int64_t)y_to - (int64_t)y_from;
    if (rows > 0) {
        int64_t c_from = (int64_t)y_from >> 1;
        int64_t c_rows = rows >> 1;
        int64_t src_y_off = 0, src_c_off = 0, y_span = 0, c_span = 0;
        int64_t base_y = 0, base_c = 0, dst_y_off = 0, dst_c_off = 0;
        if (!ktv_mul_i64_ok(y_from, c->mt_y_str, &src_y_off) ||
            !ktv_mul_i64_ok(c_from, c->mt_c_str, &src_c_off) ||
            !ktv_mul_i64_ok(rows, c->mt_y_str, &y_span) ||
            !ktv_mul_i64_ok(c_rows, c->mt_c_str, &c_span) ||
            !ktv_mul_i64_ok(buf_id, c->mt_y_bytes, &base_y) ||
            !ktv_mul_i64_ok(buf_id, c->mt_c_bytes, &base_c) ||
            !ktv_add_i64_ok(base_y, src_y_off, &dst_y_off) ||
            !ktv_add_i64_ok(base_c, src_c_off, &dst_c_off)) return 0;
        if (!ktv_span_bounds_ok(src_y.len, src_y_off, y_span) ||
            !ktv_span_bounds_ok(src_u.len, src_c_off, c_span) ||
            !ktv_span_bounds_ok(src_v.len, src_c_off, c_span) ||
            !ktv_span_bounds_ok(c->mt_y_len, dst_y_off, y_span) ||
            !ktv_span_bounds_ok(c->mt_u_len, dst_c_off, c_span) ||
            !ktv_span_bounds_ok(c->mt_v_len, dst_c_off, c_span)) return 0;
        if (!h264_mt_spans_disjoint(c->mt_y + dst_y_off, (size_t)y_span, src_y.data + src_y_off, (size_t)y_span) ||
            !h264_mt_spans_disjoint(c->mt_u + dst_c_off, (size_t)c_span, src_u.data + src_c_off, (size_t)c_span) ||
            !h264_mt_spans_disjoint(c->mt_v + dst_c_off, (size_t)c_span, src_v.data + src_c_off, (size_t)c_span))
            return 0;
        memcpy(c->mt_y + dst_y_off, src_y.data + src_y_off, (size_t)y_span);
        memcpy(c->mt_u + dst_c_off, src_u.data + src_c_off, (size_t)c_span);
        memcpy(c->mt_v + dst_c_off, src_v.data + src_c_off, (size_t)c_span);
    }
    __atomic_store_n(&c->buf_prog[buf_id].row_px, ready_px, __ATOMIC_SEQ_CST);
    ktv_h264_mt_wake_rows(c);
    return 1;
}

static inline int32_t h264_mt_wait_rows_impl(
    ktv_h264_mt_ctx *c, int32_t buf_id, int32_t gen, int32_t need_px) {
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return -1;
    if (buf_id < 0 || buf_id >= c->mt_num_bufs || !c->mt_y || !c->mt_u || !c->mt_v) return -1;
    int64_t fh = c->mt_frame_h;
    if (need_px < 0 || need_px > fh) return -1;
    if (need_px == 0) {
        if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return -1;
        return 0;
    }

    int32_t cur_px = __atomic_load_n(&c->buf_prog[buf_id].row_px, __ATOMIC_ACQUIRE);
    if (cur_px < need_px) {
        for (int32_t spin = 0; spin < 2048; spin++) {
            if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return -1;
            cur_px = __atomic_load_n(&c->buf_prog[buf_id].row_px, __ATOMIC_ACQUIRE);
            if (cur_px >= need_px || __atomic_load_n(&c->buf_prog[buf_id].aborted, __ATOMIC_ACQUIRE)) break;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
            __builtin_ia32_pause();
#endif
        }
#if defined(_WIN32)
        if (cur_px < need_px && !__atomic_load_n(&c->buf_prog[buf_id].aborted, __ATOMIC_ACQUIRE)) {
            AcquireSRWLockExclusive(&c->row_lock);
            __atomic_add_fetch(&c->row_waiters, 1, __ATOMIC_SEQ_CST);
            while (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_SEQ_CST) == gen &&
                   !__atomic_load_n(&c->buf_prog[buf_id].aborted, __ATOMIC_SEQ_CST)) {
                cur_px = __atomic_load_n(&c->buf_prog[buf_id].row_px, __ATOMIC_SEQ_CST);
                if (cur_px >= need_px) break;
                SleepConditionVariableSRW(&c->row_cv, &c->row_lock, INFINITE, 0);
            }
            __atomic_sub_fetch(&c->row_waiters, 1, __ATOMIC_RELAXED);
            ReleaseSRWLockExclusive(&c->row_lock);
        }
#else
        while (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) == gen &&
               !__atomic_load_n(&c->buf_prog[buf_id].aborted, __ATOMIC_ACQUIRE)) {
            cur_px = __atomic_load_n(&c->buf_prog[buf_id].row_px, __ATOMIC_ACQUIRE);
            if (cur_px >= need_px) break;
            sched_yield();
        }
#endif
        if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return -1;
        if (cur_px < need_px) return -1;
    }
    if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return -1;
    int64_t avail = cur_px;
    if (avail > fh) avail = fh;
    avail &= ~((int64_t)1);
    if (avail < need_px) return -1;
    return (int32_t)avail;
}

int32_t ktv_h264_mt_wait_rows(int64_t id, int32_t buf_id, int32_t gen, int32_t need_px) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || gen <= 0) return -1;
    return h264_mt_wait_rows_impl(&g_h264_mt_ctxs[id], buf_id, gen, need_px);
}

int32_t ktv_h264_mt_pull_rows(
    int64_t id, int32_t buf_id, int32_t gen, int32_t from_px, int32_t need_px,
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || gen <= 0) return -1;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (from_px < 0 || need_px < from_px || (from_px & 1) != 0) return -1;
    if (!dst_y.data || !dst_u.data || !dst_v.data) return -1;

    int32_t avail_i32 = h264_mt_wait_rows_impl(c, buf_id, gen, need_px);
    if (avail_i32 < 0) return -1;
    if (dst_y.len < c->mt_y_bytes || dst_u.len < c->mt_c_bytes || dst_v.len < c->mt_c_bytes) return -1;
    int64_t avail = avail_i32;
    int64_t rows = avail - (int64_t)from_px;
    if (rows > 0) {
        int64_t c_from = (int64_t)from_px >> 1;
        int64_t c_rows = rows >> 1;
        int64_t dst_y_off = 0, dst_c_off = 0, y_span = 0, c_span = 0;
        int64_t base_y = 0, base_c = 0, src_y_off = 0, src_c_off = 0;
        if (!ktv_mul_i64_ok(from_px, c->mt_y_str, &dst_y_off) ||
            !ktv_mul_i64_ok(c_from, c->mt_c_str, &dst_c_off) ||
            !ktv_mul_i64_ok(rows, c->mt_y_str, &y_span) ||
            !ktv_mul_i64_ok(c_rows, c->mt_c_str, &c_span) ||
            !ktv_mul_i64_ok(buf_id, c->mt_y_bytes, &base_y) ||
            !ktv_mul_i64_ok(buf_id, c->mt_c_bytes, &base_c) ||
            !ktv_add_i64_ok(base_y, dst_y_off, &src_y_off) ||
            !ktv_add_i64_ok(base_c, dst_c_off, &src_c_off)) return -1;
        if (!ktv_span_bounds_ok(dst_y.len, dst_y_off, y_span) ||
            !ktv_span_bounds_ok(dst_u.len, dst_c_off, c_span) ||
            !ktv_span_bounds_ok(dst_v.len, dst_c_off, c_span) ||
            !ktv_span_bounds_ok(c->mt_y_len, src_y_off, y_span) ||
            !ktv_span_bounds_ok(c->mt_u_len, src_c_off, c_span) ||
            !ktv_span_bounds_ok(c->mt_v_len, src_c_off, c_span)) return -1;
        if (!h264_mt_spans_disjoint(dst_y.data + dst_y_off, (size_t)y_span, c->mt_y + src_y_off, (size_t)y_span) ||
            !h264_mt_spans_disjoint(dst_u.data + dst_c_off, (size_t)c_span, c->mt_u + src_c_off, (size_t)c_span) ||
            !h264_mt_spans_disjoint(dst_v.data + dst_c_off, (size_t)c_span, c->mt_v + src_c_off, (size_t)c_span))
            return -1;
        memcpy(dst_y.data + dst_y_off, c->mt_y + src_y_off, (size_t)y_span);
        memcpy(dst_u.data + dst_c_off, c->mt_u + src_c_off, (size_t)c_span);
        memcpy(dst_v.data + dst_c_off, c->mt_v + src_c_off, (size_t)c_span);
    }
    return avail_i32;
}

int32_t ktv_h264_mt_commit_col_rows(
    int64_t id, int32_t buf_id, int32_t gen, ktv_i32_ro src_col_i32,
    int32_t mby_from, int32_t mby_to, int32_t ready_mby) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || gen <= 0) return 0;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return 0;
    if (buf_id < 0 || buf_id >= c->mt_num_bufs || c->mt_mb_h <= 0) return 0;
    if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return 0;
    if (mby_from < 0 || mby_to < mby_from || mby_to > c->mt_mb_h || ready_mby < 0 || ready_mby > c->mt_mb_h) return 0;
    int64_t rows = (int64_t)mby_to - (int64_t)mby_from;
    if (rows > 0 && c->mt_n4 > 0) {
        int64_t row_n4 = c->mt_n4 / c->mt_mb_h;
        int64_t row_i32 = 0, src_off = 0, span = 0, base = 0, dst_off = 0, buf_i32 = 0;
        if (!ktv_mul_i64_ok(row_n4, 4, &row_i32) ||
            !ktv_mul_i64_ok(c->mt_n4, 4, &buf_i32) ||
            !ktv_mul_i64_ok(mby_from, row_i32, &src_off) ||
            !ktv_mul_i64_ok(rows, row_i32, &span) ||
            !ktv_mul_i64_ok(buf_id, buf_i32, &base) ||
            !ktv_add_i64_ok(base, src_off, &dst_off)) return 0;
        if (!src_col_i32.data || !c->mt_col_i32 ||
            !ktv_span_bounds_ok(src_col_i32.len, src_off, span) ||
            !ktv_span_bounds_ok(c->mt_col_len, dst_off, span)) return 0;
        memcpy(c->mt_col_i32 + dst_off, src_col_i32.data + src_off, (size_t)span * sizeof(int32_t));
    }
    __atomic_store_n(&c->buf_prog[buf_id].col_mby, ready_mby, __ATOMIC_SEQ_CST);
    ktv_h264_mt_wake_rows(c);
    return 1;
}

static inline int32_t h264_mt_wait_col_rows_impl(
    ktv_h264_mt_ctx *c, int32_t buf_id, int32_t gen, int32_t from_mby, int32_t need_mby) {
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return -1;
    if (buf_id < 0 || buf_id >= c->mt_num_bufs || c->mt_mb_h <= 0) return -1;
    if (from_mby < 0 || need_mby < from_mby || need_mby > c->mt_mb_h) return -1;
    int32_t cur_r = __atomic_load_n(&c->buf_prog[buf_id].col_mby, __ATOMIC_ACQUIRE);
    if (cur_r < need_mby) {
        for (int32_t spin = 0; spin < 2048; spin++) {
            if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return -1;
            cur_r = __atomic_load_n(&c->buf_prog[buf_id].col_mby, __ATOMIC_ACQUIRE);
            if (cur_r >= need_mby || __atomic_load_n(&c->buf_prog[buf_id].aborted, __ATOMIC_ACQUIRE)) break;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
            __builtin_ia32_pause();
#endif
        }
#if defined(_WIN32)
        if (cur_r < need_mby && !__atomic_load_n(&c->buf_prog[buf_id].aborted, __ATOMIC_ACQUIRE)) {
            AcquireSRWLockExclusive(&c->row_lock);
            __atomic_add_fetch(&c->row_waiters, 1, __ATOMIC_SEQ_CST);
            while (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_SEQ_CST) == gen &&
                   !__atomic_load_n(&c->buf_prog[buf_id].aborted, __ATOMIC_SEQ_CST)) {
                cur_r = __atomic_load_n(&c->buf_prog[buf_id].col_mby, __ATOMIC_SEQ_CST);
                if (cur_r >= need_mby) break;
                SleepConditionVariableSRW(&c->row_cv, &c->row_lock, INFINITE, 0);
            }
            __atomic_sub_fetch(&c->row_waiters, 1, __ATOMIC_RELAXED);
            ReleaseSRWLockExclusive(&c->row_lock);
        }
#else
        while (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) == gen &&
               !__atomic_load_n(&c->buf_prog[buf_id].aborted, __ATOMIC_ACQUIRE)) {
            cur_r = __atomic_load_n(&c->buf_prog[buf_id].col_mby, __ATOMIC_ACQUIRE);
            if (cur_r >= need_mby) break;
            sched_yield();
        }
#endif
        if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return -1;
        if (cur_r < need_mby) return -1;
    }
    if (__atomic_load_n(&c->buf_gen_cl[buf_id].v, __ATOMIC_ACQUIRE) != gen) return -1;
    int64_t avail = cur_r > c->mt_mb_h ? c->mt_mb_h : cur_r;
    return avail < need_mby ? -1 : (int32_t)avail;
}

int32_t ktv_h264_mt_pull_col_rows(
    int64_t id, int32_t buf_id, int32_t gen, int32_t from_mby, int32_t need_mby, ktv_i32_rw dst_col_i32) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || gen <= 0) return -1;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    int32_t avail32 = h264_mt_wait_col_rows_impl(c, buf_id, gen, from_mby, need_mby);
    if (avail32 < 0) return -1;
    int64_t avail = (int64_t)avail32;
    int64_t rows = avail - (int64_t)from_mby;
    if (rows > 0 && c->mt_n4 > 0) {
        int64_t row_n4 = c->mt_n4 / c->mt_mb_h;
        int64_t row_i32 = 0, dst_off = 0, span = 0, base = 0, src_off = 0, buf_i32 = 0;
        if (!ktv_mul_i64_ok(row_n4, 4, &row_i32) ||
            !ktv_mul_i64_ok(c->mt_n4, 4, &buf_i32) ||
            !ktv_mul_i64_ok(from_mby, row_i32, &dst_off) ||
            !ktv_mul_i64_ok(rows, row_i32, &span) ||
            !ktv_mul_i64_ok(buf_id, buf_i32, &base) ||
            !ktv_add_i64_ok(base, dst_off, &src_off)) return -1;
        if (!dst_col_i32.data || !c->mt_col_i32 ||
            !ktv_span_bounds_ok(dst_col_i32.len, dst_off, span) ||
            !ktv_span_bounds_ok(c->mt_col_len, src_off, span)) return -1;
        memcpy(dst_col_i32.data + dst_off, c->mt_col_i32 + src_off, (size_t)span * sizeof(int32_t));
    }
    return avail32;
}

static inline uint8_t h264_col_is_zero_entry(const int32_t *p) {
    int32_t ridx = p[3];
    if (ridx != 0) return 0;
    uint32_t xy = (uint32_t)p[0];
    int32_t x = (int32_t)(int16_t)(xy & 0xFFFFU);
    int32_t y = (int32_t)(int16_t)(xy >> 16);
    return (x >= -1 && x <= 1 && y >= -1 && y <= 1) ? 1U : 0U;
}

int32_t ktv_h264_mt_pull_col_zero_rows(
    int64_t id, int32_t buf_id, int32_t gen, int32_t from_mby, int32_t need_mby,
    ktv_bytes_rw dst_zero, int64_t mb_w) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || gen <= 0 || mb_w <= 0) return -1;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    int32_t avail32 = h264_mt_wait_col_rows_impl(c, buf_id, gen, from_mby, need_mby);
    if (avail32 < 0) return -1;
    int64_t avail = (int64_t)avail32;
    int64_t rows = avail - (int64_t)from_mby;
    if (rows > 0 && c->mt_n4 > 0) {
        int64_t row_n4 = c->mt_n4 / c->mt_mb_h;
        int64_t expect_n4 = 0, buf_i32 = 0, base = 0, n_mb = 0;
        if (!ktv_mul_i64_ok(mb_w, 16, &expect_n4) || row_n4 != expect_n4 ||
            !ktv_mul_i64_ok(mb_w, c->mt_mb_h, &n_mb) ||
            !ktv_mul_i64_ok(c->mt_n4, 4, &buf_i32) ||
            !ktv_mul_i64_ok(buf_id, buf_i32, &base)) return -1;
        if (!dst_zero.data || !c->mt_col_i32 || dst_zero.len < n_mb ||
            !ktv_span_bounds_ok(c->mt_col_len, base, buf_i32)) return -1;
        const int32_t *src = c->mt_col_i32 + base;
        int64_t s4_i32 = mb_w * 16;
        int64_t row3_i32 = 3 * s4_i32;
        for (int64_t my = from_mby; my < avail; my++) {
            const int32_t *r0 = src + my * row_n4 * 4;
            const int32_t *r3 = r0 + row3_i32;
            uint8_t *dz = dst_zero.data + my * mb_w;
            for (int64_t mx = 0; mx < mb_w; mx++) {
                const int32_t *p0 = r0 + mx * 16;
                const int32_t *p3 = r3 + mx * 16;
                uint8_t m = h264_col_is_zero_entry(p0);
                m |= (uint8_t)(h264_col_is_zero_entry(p0 + 12) << 1);
                m |= (uint8_t)(h264_col_is_zero_entry(p3) << 2);
                m |= (uint8_t)(h264_col_is_zero_entry(p3 + 12) << 3);
                dz[mx] = m;
            }
        }
    }
    return avail32;
}

int32_t ktv_h264_mt_poll_job(int64_t id, int32_t job_idx) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || job_idx < 0 || job_idx >= KTV_H264_MT_MAX_JOBS) return 0;
    const ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return 0;
    return __atomic_load_n(&c->job_state[job_idx], __ATOMIC_ACQUIRE);
}

int32_t ktv_h264_mt_pull_slot(
    int64_t id, int32_t slot,
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, ktv_i32_rw dst_col_i32) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX) return 0;
    const ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || slot < 0 || slot >= c->num_slots) return 0;
    int64_t y_off = 0, c_off = 0, m_off = 0, m_cnt = 0;
    if (!ktv_mul_i64_ok(slot, c->y_bytes, &y_off) ||
        !ktv_mul_i64_ok(slot, c->c_bytes, &c_off) ||
        !ktv_mul_i64_ok(c->n4, 4, &m_cnt) ||
        !ktv_mul_i64_ok(slot, m_cnt, &m_off)) return 0;
    if (!ktv_span_bounds_ok(c->pool_y_len, y_off, c->y_bytes) ||
        !ktv_span_bounds_ok(c->pool_u_len, c_off, c->c_bytes) ||
        !ktv_span_bounds_ok(c->pool_v_len, c_off, c->c_bytes)) return 0;
    if (!dst_y.data || !dst_u.data || !dst_v.data) return 0;
    if (dst_y.len < c->y_bytes || dst_u.len < c->c_bytes || dst_v.len < c->c_bytes) return 0;
    memcpy(dst_y.data, c->pool_y + y_off, (size_t)c->y_bytes);
    memcpy(dst_u.data, c->pool_u + c_off, (size_t)c->c_bytes);
    memcpy(dst_v.data, c->pool_v + c_off, (size_t)c->c_bytes);
    if (m_cnt > 0) {
        if (!c->col_mvs_i32 || !dst_col_i32.data || dst_col_i32.len < m_cnt ||
            !ktv_span_bounds_ok(c->col_mvs_len, m_off, m_cnt)) return 0;
        memcpy(dst_col_i32.data, c->col_mvs_i32 + m_off, (size_t)m_cnt * sizeof(int32_t));
    }
    return 1;
}

int32_t ktv_h264_mt_commit_slot(
    int64_t id, int32_t slot, ktv_bytes_ro src_y, ktv_bytes_ro src_u, ktv_bytes_ro src_v) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX) return 0;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || slot < 0 || slot >= c->num_slots) return 0;
    int64_t y_off = 0, c_off = 0;
    if (!ktv_mul_i64_ok(slot, c->y_bytes, &y_off) ||
        !ktv_mul_i64_ok(slot, c->c_bytes, &c_off)) return 0;
    if (!ktv_span_bounds_ok(c->pool_y_len, y_off, c->y_bytes) ||
        !ktv_span_bounds_ok(c->pool_u_len, c_off, c->c_bytes) ||
        !ktv_span_bounds_ok(c->pool_v_len, c_off, c->c_bytes)) return 0;
    if (!src_y.data || !src_u.data || !src_v.data) return 0;
    if (src_y.len < c->y_bytes || src_u.len < c->c_bytes || src_v.len < c->c_bytes) return 0;
    memcpy(c->pool_y + y_off, src_y.data, (size_t)c->y_bytes);
    memcpy(c->pool_u + c_off, src_u.data, (size_t)c->c_bytes);
    memcpy(c->pool_v + c_off, src_v.data, (size_t)c->c_bytes);
    return 1;
}

void ktv_h264_mt_begin_job(int64_t id, int32_t job_idx) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || job_idx < 0 || job_idx >= KTV_H264_MT_MAX_JOBS) return;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return;
    __atomic_store_n(&c->job_waiters[job_idx], 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->job_state[job_idx], 1, __ATOMIC_RELEASE);
}

void ktv_h264_mt_finish_job(int64_t id, int32_t job_idx, int32_t ok_flag) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || job_idx < 0 || job_idx >= KTV_H264_MT_MAX_JOBS) return;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return;
    __atomic_store_n(&c->job_state[job_idx], ok_flag ? 2 : 3, __ATOMIC_SEQ_CST);
    if (__atomic_load_n(&c->job_waiters[job_idx], __ATOMIC_SEQ_CST) > 0) {
#if defined(_WIN32)
        AcquireSRWLockExclusive(&c->job_lock);
        WakeAllConditionVariable(&c->job_cv);
        ReleaseSRWLockExclusive(&c->job_lock);
#endif
    }
}

int32_t ktv_h264_mt_wait_job(int64_t id, int32_t job_idx) {
    if (id < 0 || id >= KTV_H264_MT_MAX_CTX || job_idx < 0 || job_idx >= KTV_H264_MT_MAX_JOBS) return 0;
    ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return 0;
    for (int32_t spin = 0; spin < 2048; spin++) {
        int32_t st = __atomic_load_n(&c->job_state[job_idx], __ATOMIC_ACQUIRE);
        if (st >= 2) {
            __atomic_store_n(&c->job_state[job_idx], 0, __ATOMIC_RELAXED);
            return st == 2 ? 1 : 0;
        }
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        __builtin_ia32_pause();
#endif
    }
#if defined(_WIN32)
    for (int32_t y = 0; y < 16; y++) {
        int32_t st = __atomic_load_n(&c->job_state[job_idx], __ATOMIC_ACQUIRE);
        if (st >= 2) {
            __atomic_store_n(&c->job_state[job_idx], 0, __ATOMIC_RELAXED);
            return st == 2 ? 1 : 0;
        }
        SwitchToThread();
    }
    AcquireSRWLockExclusive(&c->job_lock);
    __atomic_add_fetch(&c->job_waiters[job_idx], 1, __ATOMIC_SEQ_CST);
    while (__atomic_load_n(&c->job_state[job_idx], __ATOMIC_SEQ_CST) < 2) {
        SleepConditionVariableSRW(&c->job_cv, &c->job_lock, INFINITE, 0);
    }
    __atomic_sub_fetch(&c->job_waiters[job_idx], 1, __ATOMIC_RELAXED);
    ReleaseSRWLockExclusive(&c->job_lock);
#else
    while (__atomic_load_n(&c->job_state[job_idx], __ATOMIC_ACQUIRE) < 2) {
        sched_yield();
    }
#endif
    int32_t st = __atomic_load_n(&c->job_state[job_idx], __ATOMIC_ACQUIRE);
    __atomic_store_n(&c->job_state[job_idx], 0, __ATOMIC_RELAXED);
    return st == 2 ? 1 : 0;
}

static inline int h264_mt_resolve_ref_ptrs(
    int64_t mt_ctx_id, int64_t slot, int32_t ref_buf, int32_t ref_gen,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    const uint8_t **ry_out, const uint8_t **ru_out, const uint8_t **rv_out) {
    int64_t ref_cw = ref_w >> 1;
    int64_t ref_ch = ref_h >> 1;
    if (ref_buf >= 0) {
        if (mt_ctx_id < 0 || mt_ctx_id >= KTV_H264_MT_MAX_CTX || ref_gen <= 0) return 0;
        const ktv_h264_mt_ctx *c = &g_h264_mt_ctxs[mt_ctx_id];
        if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return 0;
        if (ref_buf >= c->mt_num_bufs || !c->mt_y || !c->mt_u || !c->mt_v) return 0;
        if (__atomic_load_n(&c->buf_gen_cl[ref_buf].v, __ATOMIC_ACQUIRE) != ref_gen) return 0;
        if (c->mt_y_str != ref_y_str || c->mt_c_str != ref_c_str || c->mt_frame_h != ref_h) return 0;
        if (ref_w <= 0 || ref_w > ref_y_str || ref_cw <= 0 || ref_cw > ref_c_str) return 0;
        if (c->mt_y_bytes < 0 || c->mt_c_bytes < 0) return 0;
        // Invariant(H264MtRefBounds): ktv_h264_mt_bind_bufs verified mt_num_bufs*y_bytes<=mt_y_len and y_bytes>=mt_frame_h*mt_y_str (and chroma).
        // Cost: removing those bind checks would permit out-of-bounds plane reads here.
        int64_t yo = (int64_t)ref_buf * c->mt_y_bytes;
        int64_t co = (int64_t)ref_buf * c->mt_c_bytes;
        *ry_out = c->mt_y + yo;
        *ru_out = c->mt_u + co;
        *rv_out = c->mt_v + co;
        return 1;
    }
    if (slot < 0 || slot >= num_slots || y_bytes < 0 || c_bytes < 0) return 0;
    if (!pool_y.data || !pool_u.data || !pool_v.data) return 0;
    int64_t yo = 0, co = 0;
    if (!ktv_mul_i64_ok(slot, y_bytes, &yo) || !ktv_mul_i64_ok(slot, c_bytes, &co)) return 0;
    if (!ktv_plane_bounds_ok(pool_y.len, yo, ref_y_str, ref_w, ref_h) ||
        !ktv_plane_bounds_ok(pool_u.len, co, ref_c_str, ref_cw, ref_ch) ||
        !ktv_plane_bounds_ok(pool_v.len, co, ref_c_str, ref_cw, ref_ch)) return 0;
    *ry_out = pool_y.data + yo;
    *ru_out = pool_u.data + co;
    *rv_out = pool_v.data + co;
    return 1;
}

void ktv_h264_mt_mc_yuv(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    int64_t mt_ctx_id, int64_t slot, int32_t ref_buf, int32_t ref_gen,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv_x, int32_t mv_y, int64_t w, int64_t h) {
    if (!dst_y.data || !dst_u.data || !dst_v.data) return;
    if (w < 4 || w > 16 || h < 4 || h > 16 || (w & 1) != 0 || (h & 1) != 0) return;
    int64_t cw = w >> 1, ch = h >> 1;
    if (!ktv_plane_bounds_ok(dst_y.len, y_off, y_str, w, h) ||
        !ktv_plane_bounds_ok(dst_u.len, c_off, c_str, cw, ch) ||
        !ktv_plane_bounds_ok(dst_v.len, c_off, c_str, cw, ch)) return;
    const uint8_t *ry = NULL, *ru = NULL, *rv = NULL;
    if (!h264_mt_resolve_ref_ptrs(mt_ctx_id, slot, ref_buf, ref_gen, pool_y, pool_u, pool_v,
                                  num_slots, y_bytes, c_bytes, ref_w, ref_h, ref_y_str, ref_c_str,
                                  &ry, &ru, &rv)) return;
    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    h264_mc_yuv_exec(dst_y.data + y_off, dst_u.data + c_off, dst_v.data + c_off, y_str, c_str,
                     ry, ru, rv, ref_w, ref_h, ref_y_str, ref_c_str,
                     gx4, gy4, mv_x, mv_y, w, h, simd_on, use_avx2);
}

static inline int h264_mt_bipred_bounds_ok(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str, int64_t w, int64_t h) {
    if (!dst_y.data || !dst_u.data || !dst_v.data) return 0;
    if (w < 4 || w > 16 || h < 4 || h > 16 || (w & 1) != 0 || (h & 1) != 0) return 0;
    int64_t cw = w >> 1, ch = h >> 1;
    return ktv_plane_bounds_ok(dst_y.len, y_off, y_str, w, h) &&
           ktv_plane_bounds_ok(dst_u.len, c_off, c_str, cw, ch) &&
           ktv_plane_bounds_ok(dst_v.len, c_off, c_str, cw, ch);
}

void ktv_h264_mt_mc_yuv_bipred(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    int64_t mt_ctx_id,
    int64_t s0, int32_t rb0, int32_t rg0,
    int64_t s1, int32_t rb1, int32_t rg1,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y,
    int32_t mv1_x, int32_t mv1_y, int64_t w, int64_t h) {
    if (!h264_mt_bipred_bounds_ok(dst_y, dst_u, dst_v, y_off, y_str, c_off, c_str, w, h)) return;
    const uint8_t *r0y = NULL, *r0u = NULL, *r0v = NULL;
    const uint8_t *r1y = NULL, *r1u = NULL, *r1v = NULL;
    if (!h264_mt_resolve_ref_ptrs(mt_ctx_id, s0, rb0, rg0, pool_y, pool_u, pool_v,
                                  num_slots, y_bytes, c_bytes, ref_w, ref_h, ref_y_str, ref_c_str,
                                  &r0y, &r0u, &r0v)) return;
    if (rb0 >= 0 && rb0 == rb1 && rg0 == rg1) {
        r1y = r0y;
        r1u = r0u;
        r1v = r0v;
    } else if (!h264_mt_resolve_ref_ptrs(mt_ctx_id, s1, rb1, rg1, pool_y, pool_u, pool_v,
                                         num_slots, y_bytes, c_bytes, ref_w, ref_h, ref_y_str, ref_c_str,
                                         &r1y, &r1u, &r1v)) return;
    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    h264_mc_yuv_bipred_exec(dst_y.data + y_off, dst_u.data + c_off, dst_v.data + c_off, y_str, c_str,
                            r0y, r0u, r0v, r1y, r1u, r1v,
                            ref_w, ref_h, ref_y_str, ref_c_str, gx4, gy4, mv0_x, mv0_y, mv1_x, mv1_y,
                            w, h, simd_on, use_avx2);
}

void ktv_h264_mt_mc_yuv_bipred_w(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    int64_t mt_ctx_id,
    int64_t s0, int32_t rb0, int32_t rg0,
    int64_t s1, int32_t rb1, int32_t rg1,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y,
    int32_t mv1_x, int32_t mv1_y, int64_t w, int64_t h,
    int32_t log_wd, int32_t w0, int32_t o0, int32_t w1, int32_t o1) {
    if (!h264_weight_params_ok(log_wd, w0, o0, w1, o1)) return;
    if (!h264_mt_bipred_bounds_ok(dst_y, dst_u, dst_v, y_off, y_str, c_off, c_str, w, h)) return;
    const uint8_t *r0y = NULL, *r0u = NULL, *r0v = NULL;
    const uint8_t *r1y = NULL, *r1u = NULL, *r1v = NULL;
    if (!h264_mt_resolve_ref_ptrs(mt_ctx_id, s0, rb0, rg0, pool_y, pool_u, pool_v,
                                  num_slots, y_bytes, c_bytes, ref_w, ref_h, ref_y_str, ref_c_str,
                                  &r0y, &r0u, &r0v)) return;
    if (rb0 >= 0 && rb0 == rb1 && rg0 == rg1) {
        r1y = r0y;
        r1u = r0u;
        r1v = r0v;
    } else if (!h264_mt_resolve_ref_ptrs(mt_ctx_id, s1, rb1, rg1, pool_y, pool_u, pool_v,
                                         num_slots, y_bytes, c_bytes, ref_w, ref_h, ref_y_str, ref_c_str,
                                         &r1y, &r1u, &r1v)) return;
    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    h264_mc_yuv_bipred_w_exec(dst_y.data + y_off, dst_u.data + c_off, dst_v.data + c_off, y_str, c_str,
                              r0y, r0u, r0v, r1y, r1u, r1v,
                              ref_w, ref_h, ref_y_str, ref_c_str, gx4, gy4, mv0_x, mv0_y, mv1_x, mv1_y,
                              w, h, log_wd, w0, o0, w1, o1, simd_on, use_avx2);
}

static inline void h264_mt_mc_yuv_batch_common(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    int64_t mt_ctx_id, ktv_i32_ro ref_bufs, ktv_i32_ro ref_gens,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts,
    int use_w, int32_t log_wd, const int32_t *weights) {
    if (!dst_y.data || !dst_u.data || !dst_v.data || !parts.data || !ref_bufs.data || !ref_gens.data) return;
    if (n_parts < 1 || n_parts > 16 || parts.len < n_parts * 5) return;
    if (ref_w < 16 || ref_h < 16 || (ref_w & 15) != 0 || (ref_h & 15) != 0 || num_slots <= 0 || num_slots > 17) return;
    if (ref_bufs.len < num_slots || ref_gens.len < num_slots) return;
    int64_t ref_cw = ref_w >> 1, ref_ch = ref_h >> 1;
    if (!ktv_plane_bounds_ok(dst_y.len, 0, y_str, ref_w, ref_h) ||
        !ktv_plane_bounds_ok(dst_u.len, 0, c_str, ref_cw, ref_ch) ||
        !ktv_plane_bounds_ok(dst_v.len, 0, c_str, ref_cw, ref_ch)) return;

    const uint8_t *slot_y[17] = {0}, *slot_u[17] = {0}, *slot_v[17] = {0};
    uint8_t resolved[17] = {0};
    int32_t caps = ktv_simd_active_caps();
    int simd_on = caps != 0;
    int use_avx2 = (caps & KTV_CAP_AVX2) != 0;
    int64_t max_gx = ref_w >> 2;
    int64_t max_gy = ref_h >> 2;
    for (int64_t p = 0; p < n_parts; p++) {
        const int32_t *d = parts.data + p * 5;
        int64_t gx = (int64_t)d[0];
        int64_t gy = (int64_t)d[1];
        uint32_t meta = (uint32_t)d[2];
        int64_t bw = (int64_t)(meta & 0xFU);
        int64_t bh = (int64_t)((meta >> 4) & 0xFU);
        int use0 = (int)((meta >> 8) & 1U);
        int use1 = (int)((meta >> 9) & 1U);
        int64_t s0 = (int64_t)((meta >> 16) & 0xFFU);
        int64_t s1 = (int64_t)((meta >> 24) & 0xFFU);
        if ((bw != 1 && bw != 2 && bw != 4) || (bh != 1 && bh != 2 && bh != 4)) continue;
        if (gx < 0 || gy < 0 || gx + bw > max_gx || gy + bh > max_gy) continue;
        if (use0) {
            if (s0 >= num_slots) continue;
            if (!resolved[s0]) {
                if (!h264_mt_resolve_ref_ptrs(mt_ctx_id, s0, ref_bufs.data[s0], ref_gens.data[s0],
                                              pool_y, pool_u, pool_v, num_slots, y_bytes, c_bytes,
                                              ref_w, ref_h, ref_y_str, ref_c_str,
                                              &slot_y[s0], &slot_u[s0], &slot_v[s0])) continue;
                resolved[s0] = 1;
            }
        }
        if (use1) {
            if (s1 >= num_slots) continue;
            if (!resolved[s1]) {
                if (!h264_mt_resolve_ref_ptrs(mt_ctx_id, s1, ref_bufs.data[s1], ref_gens.data[s1],
                                              pool_y, pool_u, pool_v, num_slots, y_bytes, c_bytes,
                                              ref_w, ref_h, ref_y_str, ref_c_str,
                                              &slot_y[s1], &slot_u[s1], &slot_v[s1])) continue;
                resolved[s1] = 1;
            }
        }
        int32_t mv0_x = (int32_t)(int16_t)((uint32_t)d[3] & 0xFFFFU);
        int32_t mv0_y = (int32_t)(int16_t)((uint32_t)d[3] >> 16);
        int32_t mv1_x = (int32_t)(int16_t)((uint32_t)d[4] & 0xFFFFU);
        int32_t mv1_y = (int32_t)(int16_t)((uint32_t)d[4] >> 16);
        uint8_t *dy = dst_y.data + (gy * 4) * y_str + gx * 4;
        uint8_t *du = dst_u.data + (gy * 2) * c_str + gx * 2;
        uint8_t *dv = dst_v.data + (gy * 2) * c_str + gx * 2;
        int64_t w = bw * 4;
        int64_t h = bh * 4;
        if (use0 && use1) {
            if (use_w) {
                uint32_t wp = (uint32_t)weights[p];
                int32_t w0 = (int32_t)(int16_t)(wp & 0xFFFFU);
                int32_t w1 = (int32_t)(int16_t)(wp >> 16);
                if (!h264_weight_params_ok(log_wd, w0, 0, w1, 0)) continue;
                h264_mc_yuv_bipred_w_exec(
                    dy, du, dv, y_str, c_str,
                    slot_y[s0], slot_u[s0], slot_v[s0], slot_y[s1], slot_u[s1], slot_v[s1],
                    ref_w, ref_h, ref_y_str, ref_c_str, gx * 4, gy * 4, mv0_x, mv0_y, mv1_x, mv1_y,
                    w, h, log_wd, w0, 0, w1, 0, simd_on, use_avx2);
            } else {
                h264_mc_yuv_bipred_exec(
                    dy, du, dv, y_str, c_str,
                    slot_y[s0], slot_u[s0], slot_v[s0], slot_y[s1], slot_u[s1], slot_v[s1],
                    ref_w, ref_h, ref_y_str, ref_c_str, gx * 4, gy * 4, mv0_x, mv0_y, mv1_x, mv1_y,
                    w, h, simd_on, use_avx2);
            }
        } else if (use0) {
            h264_mc_yuv_exec(
                dy, du, dv, y_str, c_str, slot_y[s0], slot_u[s0], slot_v[s0],
                ref_w, ref_h, ref_y_str, ref_c_str, gx * 4, gy * 4, mv0_x, mv0_y, w, h, simd_on, use_avx2);
        } else if (use1) {
            h264_mc_yuv_exec(
                dy, du, dv, y_str, c_str, slot_y[s1], slot_u[s1], slot_v[s1],
                ref_w, ref_h, ref_y_str, ref_c_str, gx * 4, gy * 4, mv1_x, mv1_y, w, h, simd_on, use_avx2);
        }
    }
}

void ktv_h264_mt_mc_yuv_batch(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    int64_t mt_ctx_id, ktv_i32_ro ref_bufs, ktv_i32_ro ref_gens,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts) {
    h264_mt_mc_yuv_batch_common(dst_y, dst_u, dst_v, y_str, c_str, mt_ctx_id, ref_bufs, ref_gens,
                                pool_y, pool_u, pool_v, num_slots, y_bytes, c_bytes,
                                ref_w, ref_h, ref_y_str, ref_c_str, parts, n_parts, 0, 0, NULL);
}

void ktv_h264_mt_mc_yuv_batch_w(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    int64_t mt_ctx_id, ktv_i32_ro ref_bufs, ktv_i32_ro ref_gens,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts, int32_t log_wd, ktv_i32_ro weights) {
    if (!weights.data || n_parts < 1 || weights.len < n_parts || log_wd < 0 || log_wd > 7) return;
    h264_mt_mc_yuv_batch_common(dst_y, dst_u, dst_v, y_str, c_str, mt_ctx_id, ref_bufs, ref_gens,
                                pool_y, pool_u, pool_v, num_slots, y_bytes, c_bytes,
                                ref_w, ref_h, ref_y_str, ref_c_str, parts, n_parts, 1, log_wd, weights.data);
}
