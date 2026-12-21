// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// C11 AVX2 / SSE2 acceleration kernels for VP8, VP9 (8-bit & 10-bit), and VP9 MT shared slots.

#include "video_simd.h"
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#else
#include <sched.h>
#endif

static inline int32_t ktv_iclip(int32_t v, int32_t lo, int32_t hi) {
    if (v < lo) return lo;
    if (v > hi) return hi;
    return v;
}

static inline uint8_t ktv_clamp_u8(int32_t v) {
    if (v < 0) return 0;
    if (v > 255) return 255;
    return (uint8_t)v;
}

static inline int32_t ktv_iabs(int32_t v) {
    return v < 0 ? -v : v;
}

static inline int32_t ktv_sra32(int32_t v, int32_t bits) {
    if (v >= 0) return v >> bits;
    int32_t mask = (1 << bits) - 1;
    return -((-v + mask) >> bits);
}

static inline int64_t ktv_sra64(int64_t v, int32_t bits) {
    if (v >= 0) return v >> bits;
    int64_t mask = ((int64_t)1 << bits) - 1;
    return -((-v + mask) >> bits);
}

static inline int64_t ktv_clamp_coord_add(int64_t base, int64_t delta, int64_t limit) {
    if (delta >= 0 && base > limit - delta) return limit - 1;
    if (delta < 0 && base < -delta) return 0;
    int64_t v = base + delta;
    if (v < 0) return 0;
    if (v >= limit) return limit - 1;
    return v;
}

static inline uint32_t ktv_load_u32_unaligned(const void *p) {
    uint32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline void ktv_store_u32_unaligned(void *p, uint32_t v) {
    memcpy(p, &v, sizeof(v));
}

#if defined(__GNUC__) || defined(__clang__)
#define KTV_NOINLINE __attribute__((noinline))
#elif defined(_MSC_VER)
#define KTV_NOINLINE __declspec(noinline)
#else
#define KTV_NOINLINE
#endif

// ============================================================================
// VP8 Kernels (6-tap/bilinear MC, WHT4x4, IDCT4x4, Loopfilter, Intra)
// ============================================================================

static const int16_t KTV_VP8_SIXTAP[8][6] = {
    { 0,   0, 128,   0,   0,  0 },
    { 0,  -6, 123,  12,  -1,  0 },
    { 2, -11, 108,  36,  -8,  1 },
    { 0,  -9,  93,  50,  -6,  0 },
    { 3, -16,  77,  77, -16,  3 },
    { 0,  -6,  50,  93,  -9,  0 },
    { 1,  -8,  36, 108, -11,  2 },
    { 0,  -1,  12, 123,  -6,  0 },
};

static const int16_t KTV_VP8_BILINEAR[8][6] = {
    { 0, 0, 128,   0, 0, 0 },
    { 0, 0, 112,  16, 0, 0 },
    { 0, 0,  96,  32, 0, 0 },
    { 0, 0,  80,  48, 0, 0 },
    { 0, 0,  64,  64, 0, 0 },
    { 0, 0,  48,  80, 0, 0 },
    { 0, 0,  32,  96, 0, 0 },
    { 0, 0,  16, 112, 0, 0 },
};

static inline int32_t ktv_vp8_mv_full(int32_t v) {
    if (v >= 0) return v >> 3;
    return (int32_t)(-((7LL - (int64_t)v) >> 3));
}

static inline void ktv_vp8_copy_rows_scalar(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride, int64_t w, int64_t h) {
    if (w == 16) {
        for (int64_t r = 0; r < h; r++) {
            memcpy(dst + r * dst_stride, src + r * src_stride, 16);
        }
        return;
    }
    if (w == 8) {
        for (int64_t r = 0; r < h; r++) {
            uint64_t v;
            memcpy(&v, src + r * src_stride, 8);
            memcpy(dst + r * dst_stride, &v, 8);
        }
        return;
    }
    if (w == 4) {
        for (int64_t r = 0; r < h; r++) {
            uint32_t v;
            memcpy(&v, src + r * src_stride, 4);
            memcpy(dst + r * dst_stride, &v, 4);
        }
        return;
    }
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst + r * dst_stride, src + r * src_stride, (size_t)w);
    }
}

static void ktv_vp8_horiz_scalar(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int16_t *f) {
    const int32_t f0 = f[0], f1 = f[1], f2 = f[2], f3 = f[3], f4 = f[4], f5 = f[5];
    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst + r * dst_stride;
        const uint8_t *s = src + r * src_stride;
        for (int64_t c = 0; c < w; c++) {
            int32_t sum = s[c - 2] * f0 + s[c - 1] * f1 + s[c] * f2 +
                          s[c + 1] * f3 + s[c + 2] * f4 + s[c + 3] * f5 + 64;
            d[c] = ktv_clamp_u8(ktv_sra32(sum, 7));
        }
    }
}

static void ktv_vp8_vert_scalar(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int16_t *f) {
    const int32_t f0 = f[0], f1 = f[1], f2 = f[2], f3 = f[3], f4 = f[4], f5 = f[5];
    const int64_t s2 = 2 * src_stride;
    const int64_t s3 = 3 * src_stride;
    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst + r * dst_stride;
        const uint8_t *s = src + r * src_stride;
        for (int64_t c = 0; c < w; c++) {
            int32_t sum = s[c - s2] * f0 + s[c - src_stride] * f1 + s[c] * f2 +
                          s[c + src_stride] * f3 + s[c + s2] * f4 + s[c + s3] * f5 + 64;
            d[c] = ktv_clamp_u8(ktv_sra32(sum, 7));
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)

KTV_TARGET_AVX2
static inline int16_t ktv_vp8_pack_i8x2(int16_t a, int16_t b) {
    return (int16_t)(((uint16_t)(uint8_t)(int8_t)a) | ((uint16_t)(uint8_t)(int8_t)b << 8));
}

KTV_TARGET_AVX2
static inline __m256i ktv_vp8_conv_finish_256(__m256i pA, __m256i pB, __m256i pC) {
    // Defense(int16-conv): VP8 six-tap and bilinear sums satisfy [-8160, 40800] and pairs [-4080, 32640].
    // Cost: shifting by 16320 adds one sub/add pair while avoiding 32-bit widening per 16 pixels.
    const __m256i bias = _mm256_set1_epi16(16320);
    const __m256i c128 = _mm256_set1_epi16(128);
    __m256i sum = _mm256_add_epi16(pA, _mm256_add_epi16(pB, pC));
    return _mm256_add_epi16(_mm256_srai_epi16(_mm256_sub_epi16(sum, bias), 7), c128);
}

KTV_TARGET_AVX2
static inline __m128i ktv_vp8_conv_finish_128(__m128i pA, __m128i pB, __m128i pC) {
    const __m128i bias = _mm_set1_epi16(16320);
    const __m128i c128 = _mm_set1_epi16(128);
    __m128i sum = _mm_add_epi16(pA, _mm_add_epi16(pB, pC));
    return _mm_add_epi16(_mm_srai_epi16(_mm_sub_epi16(sum, bias), 7), c128);
}

KTV_TARGET_AVX2
static void ktv_vp8_horiz_avx2(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int16_t *f) {
    if (f[2] > 127 || f[2] < -128 || f[3] > 127 || f[3] < -128) {
        ktv_vp8_horiz_scalar(dst, dst_stride, src, src_stride, w, h, f);
        return;
    }
    const __m256i k02 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[0], f[2]));
    const __m256i k13 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[1], f[3]));
    const __m256i k45 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[4], f[5]));

    if (w == 16) {
        if (f[0] == 0 && f[5] == 0) {
            const __m256i k24 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[2], f[4]));
            const __m256i sh13 = _mm256_broadcastsi128_si256(_mm_setr_epi8(0, 2, 1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 8, 7, 9));
            const __m256i sh24 = _mm256_broadcastsi128_si256(_mm_setr_epi8(1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 8, 7, 9, 8, 10));
            for (int64_t r = 0; r < h; r++) {
                const uint8_t *s = src + r * src_stride;
                __m256i lane = _mm256_inserti128_si256(
                    _mm256_castsi128_si256(_mm_loadu_si128((const __m128i *)(s - 1))),
                    _mm_loadu_si128((const __m128i *)(s + 7)), 1);
                __m256i pA = _mm256_maddubs_epi16(_mm256_shuffle_epi8(lane, sh13), k13);
                __m256i pB = _mm256_maddubs_epi16(_mm256_shuffle_epi8(lane, sh24), k24);
                __m256i r16 = ktv_vp8_conv_finish_256(pA, pB, _mm256_setzero_si256());
                _mm_storeu_si128((__m128i *)(dst + r * dst_stride),
                    _mm_packus_epi16(_mm256_castsi256_si128(r16), _mm256_extracti128_si256(r16, 1)));
            }
            return;
        }
        const __m256i sh02 = _mm256_setr_epi8(
            0, 2, 1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 8, 7, 9,
            3, 5, 4, 6, 5, 7, 6, 8, 7, 9, 8, 10, 9, 11, 10, 12);
        const __m256i sh13 = _mm256_setr_epi8(
            1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 8, 7, 9, 8, 10,
            4, 6, 5, 7, 6, 8, 7, 9, 8, 10, 9, 11, 10, 12, 11, 13);
        const __m256i sh45 = _mm256_setr_epi8(
            4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12,
            7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14, 14, 15);
        for (int64_t r = 0; r < h; r++) {
            const uint8_t *s = src + r * src_stride;
            __m128i lo_src = _mm_loadu_si128((const __m128i *)(s - 2));
            __m128i hi_src = _mm_loadu_si128((const __m128i *)(s + 3));
            __m256i lane = _mm256_inserti128_si256(_mm256_castsi128_si256(lo_src), hi_src, 1);

            __m256i pA = _mm256_maddubs_epi16(_mm256_shuffle_epi8(lane, sh02), k02);
            __m256i pB = _mm256_maddubs_epi16(_mm256_shuffle_epi8(lane, sh13), k13);
            __m256i pC = _mm256_maddubs_epi16(_mm256_shuffle_epi8(lane, sh45), k45);
            __m256i r16 = ktv_vp8_conv_finish_256(pA, pB, pC);
            __m128i out = _mm_packus_epi16(_mm256_castsi256_si128(r16), _mm256_extracti128_si256(r16, 1));
            _mm_storeu_si128((__m128i *)(dst + r * dst_stride), out);
        }
        return;
    }

    const __m128i k02_128 = _mm256_castsi256_si128(k02);
    const __m128i k13_128 = _mm256_castsi256_si128(k13);
    const __m128i k45_128 = _mm256_castsi256_si128(k45);
    const __m128i sh02_8 = _mm_setr_epi8(0, 2, 1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 11, 7, 12);
    const __m128i sh13_8 = _mm_setr_epi8(1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 11, 7, 12, 11, 13);
    const __m128i sh45_8 = _mm_setr_epi8(4, 5, 5, 6, 6, 7, 7, 11, 11, 12, 12, 13, 13, 14, 14, 15);
    const __m128i sh02_4 = _mm_setr_epi8(0, 2, 1, 3, 2, 4, 3, 5, -1, -1, -1, -1, -1, -1, -1, -1);
    const __m128i sh13_4 = _mm_setr_epi8(1, 3, 2, 4, 3, 5, 4, 6, -1, -1, -1, -1, -1, -1, -1, -1);
    const __m128i sh45_4 = _mm_setr_epi8(4, 5, 5, 6, 6, 7, 7, 8, -1, -1, -1, -1, -1, -1, -1, -1);

    for (int64_t r = 0; r < h; r++) {
        const uint8_t *s = src + r * src_stride;
        __m128i pA, pB, pC;
        if (w == 8) {
            __m128i v = _mm_unpacklo_epi64(_mm_loadl_epi64((const __m128i *)(s - 2)), _mm_loadl_epi64((const __m128i *)(s + 3)));
            pA = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh02_8), k02_128);
            pB = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh13_8), k13_128);
            pC = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh45_8), k45_128);
        } else {
            __m128i v = _mm_insert_epi8(_mm_loadl_epi64((const __m128i *)(s - 2)), (int)s[6], 8);
            pA = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh02_4), k02_128);
            pB = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh13_4), k13_128);
            pC = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh45_4), k45_128);
        }
        __m128i r16 = ktv_vp8_conv_finish_128(pA, pB, pC);
        __m128i out = _mm_packus_epi16(r16, r16);
        if (w == 8) _mm_storel_epi64((__m128i *)(dst + r * dst_stride), out);
        else ktv_store_u32_unaligned(dst + r * dst_stride, (uint32_t)_mm_cvtsi128_si32(out));
    }
}

KTV_TARGET_AVX2
static void ktv_vp8_vert_avx2(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int16_t *f) {
    if (f[2] > 127 || f[2] < -128 || f[3] > 127 || f[3] < -128) {
        ktv_vp8_vert_scalar(dst, dst_stride, src, src_stride, w, h, f);
        return;
    }
    const __m256i k02 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[0], f[2]));
    const __m256i k13 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[1], f[3]));
    const __m256i k45 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[4], f[5]));
    const int64_t s2 = 2 * src_stride;
    const int64_t s3 = 3 * src_stride;

    if (w == 16 && h > 0) {
        if (f[0] == 0 && f[5] == 0) {
            const __m256i k24 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[2], f[4]));
            const __m256i z = _mm256_setzero_si256();
            __m128i r0 = _mm_loadu_si128((const __m128i *)(src - src_stride));
            __m128i r1 = _mm_loadu_si128((const __m128i *)src);
            __m128i r2 = _mm_loadu_si128((const __m128i *)(src + src_stride));
            __m256i x_prev = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r0, r2)), _mm_unpackhi_epi8(r0, r2), 1);
            for (int64_t r = 0; r < h; r++) {
                __m128i r3 = _mm_loadu_si128((const __m128i *)(src + r * src_stride + s2));
                __m256i x_cur = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r1, r3)), _mm_unpackhi_epi8(r1, r3), 1);
                __m256i r16 = ktv_vp8_conv_finish_256(
                    _mm256_maddubs_epi16(x_prev, k13),
                    _mm256_maddubs_epi16(x_cur, k24),
                    z);
                _mm_storeu_si128((__m128i *)(dst + r * dst_stride),
                    _mm_packus_epi16(_mm256_castsi256_si128(r16), _mm256_extracti128_si256(r16, 1)));
                r1 = r2; r2 = r3; x_prev = x_cur;
            }
            return;
        }
        __m128i r0 = _mm_loadu_si128((const __m128i *)(src - s2));
        __m128i r1 = _mm_loadu_si128((const __m128i *)(src - src_stride));
        __m128i r2 = _mm_loadu_si128((const __m128i *)(src));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(src + src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(src + s2));
        __m256i x02 = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r0, r2)), _mm_unpackhi_epi8(r0, r2), 1);
        __m256i x13 = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r1, r3)), _mm_unpackhi_epi8(r1, r3), 1);
        __m256i x24 = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r2, r4)), _mm_unpackhi_epi8(r2, r4), 1);
        for (int64_t r = 0; r < h; r++) {
            __m128i r5 = _mm_loadu_si128((const __m128i *)(src + r * src_stride + s3));
            __m256i x35 = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r3, r5)), _mm_unpackhi_epi8(r3, r5), 1);
            __m256i x45 = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r4, r5)), _mm_unpackhi_epi8(r4, r5), 1);
            __m256i r16 = ktv_vp8_conv_finish_256(
                _mm256_maddubs_epi16(x02, k02),
                _mm256_maddubs_epi16(x13, k13),
                _mm256_maddubs_epi16(x45, k45));
            __m128i out = _mm_packus_epi16(_mm256_castsi256_si128(r16), _mm256_extracti128_si256(r16, 1));
            _mm_storeu_si128((__m128i *)(dst + r * dst_stride), out);
            x02 = x13; x13 = x24; x24 = x35;
            r3 = r4; r4 = r5;
        }
        return;
    }
    const __m128i k02_128 = _mm256_castsi256_si128(k02);
    const __m128i k13_128 = _mm256_castsi256_si128(k13);
    const __m128i k45_128 = _mm256_castsi256_si128(k45);
    __m128i r0 = _mm_loadl_epi64((const __m128i *)(src - s2));
    __m128i r1 = _mm_loadl_epi64((const __m128i *)(src - src_stride));
    __m128i r2 = _mm_loadl_epi64((const __m128i *)src);
    __m128i r3 = _mm_loadl_epi64((const __m128i *)(src + src_stride));
    __m128i r4 = _mm_loadl_epi64((const __m128i *)(src + s2));
    for (int64_t r = 0; r < h; r++) {
        __m128i r5 = _mm_loadl_epi64((const __m128i *)(src + r * src_stride + s3));
        __m128i pA = _mm_maddubs_epi16(_mm_unpacklo_epi8(r0, r2), k02_128);
        __m128i pB = _mm_maddubs_epi16(_mm_unpacklo_epi8(r1, r3), k13_128);
        __m128i pC = _mm_maddubs_epi16(_mm_unpacklo_epi8(r4, r5), k45_128);
        __m128i r16 = ktv_vp8_conv_finish_128(pA, pB, pC);
        __m128i out = _mm_packus_epi16(r16, r16);
        if (w == 8) {
            _mm_storel_epi64((__m128i *)(dst + r * dst_stride), out);
        } else {
            ktv_store_u32_unaligned(dst + r * dst_stride, (uint32_t)_mm_cvtsi128_si32(out));
        }
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5;
    }
}

#endif

static void ktv_vp8_inter_pred_raw(
    uint8_t *dst_ptr, int64_t dst_stride,
    const uint8_t *ref_base, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    int64_t bx, int64_t by, int32_t mv_x, int32_t mv_y,
    int64_t w, int64_t h, int32_t is_bilinear, int32_t use_avx2) {
    (void)use_avx2;
    const int32_t full_x = ktv_vp8_mv_full(mv_x);
    const int32_t full_y = ktv_vp8_mv_full(mv_y);
    const int32_t mx = mv_x - full_x * 8;
    const int32_t my = mv_y - full_y * 8;
    int64_t rx = 0, ry = 0;
    if (!ktv_add_i64_ok(bx, full_x, &rx)) rx = (bx < 0) ? INT64_MIN : INT64_MAX;
    if (!ktv_add_i64_ok(by, full_y, &ry)) ry = (by < 0) ? INT64_MIN : INT64_MAX;

    uint8_t emul[24 * 24];
    const uint8_t *src_ptr = NULL;
    int64_t src_stride = 0;

    if (rx < 2 || ry < 2 || w + 2 >= ref_w - rx || h + 2 >= ref_h - ry) {
        const int64_t ew = w + 5;
        const int64_t eh = h + 5;
        for (int64_t r = 0; r < eh; r++) {
            int64_t cy = ktv_clamp_coord_add(ry, r - 2, ref_h);
            const uint8_t *rrow = ref_base + cy * ref_stride;
            uint8_t *erow = emul + r * 24;
            for (int64_t c = 0; c < ew; c++) {
                erow[c] = rrow[ktv_clamp_coord_add(rx, c - 2, ref_w)];
            }
        }
        src_ptr = emul + 2 * 24 + 2;
        src_stride = 24;
    } else {
        src_ptr = ref_base + ry * ref_stride + rx;
        src_stride = ref_stride;
    }

    if (mx == 0 && my == 0) {
        ktv_vp8_copy_rows_scalar(dst_ptr, dst_stride, src_ptr, src_stride, w, h);
        return;
    }

    const int16_t *fx = is_bilinear ? KTV_VP8_BILINEAR[mx & 7] : KTV_VP8_SIXTAP[mx & 7];
    const int16_t *fy = is_bilinear ? KTV_VP8_BILINEAR[my & 7] : KTV_VP8_SIXTAP[my & 7];

    if (my == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2) { ktv_vp8_horiz_avx2(dst_ptr, dst_stride, src_ptr, src_stride, w, h, fx); return; }
#endif
        ktv_vp8_horiz_scalar(dst_ptr, dst_stride, src_ptr, src_stride, w, h, fx);
        return;
    }
    if (mx == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2) { ktv_vp8_vert_avx2(dst_ptr, dst_stride, src_ptr, src_stride, w, h, fy); return; }
#endif
        ktv_vp8_vert_scalar(dst_ptr, dst_stride, src_ptr, src_stride, w, h, fy);
        return;
    }

    uint8_t tmp[24 * 16];
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2) {
        ktv_vp8_horiz_avx2(tmp, 16, src_ptr - 2 * src_stride, src_stride, w, h + 5, fx);
        ktv_vp8_vert_avx2(dst_ptr, dst_stride, tmp + 2 * 16, 16, w, h, fy);
        return;
    }
#endif
    ktv_vp8_horiz_scalar(tmp, 16, src_ptr - 2 * src_stride, src_stride, w, h + 5, fx);
    ktv_vp8_vert_scalar(dst_ptr, dst_stride, tmp + 2 * 16, 16, w, h, fy);
}

void ktv_vp8_inter_pred_block(
    ktv_bytes_rw dst,
    int64_t dst_off,
    int64_t dst_stride,
    ktv_bytes_ro ref,
    int64_t ref_origin,
    int64_t ref_stride,
    int64_t ref_w,
    int64_t ref_h,
    int64_t bx,
    int64_t by,
    int32_t mv_x,
    int32_t mv_y,
    int64_t w,
    int64_t h,
    int32_t is_bilinear) {
    if (!dst.data || !ref.data) return;
    if (w != 4 && w != 8 && w != 16) return;
    if (h != 4 && h != 8 && h != 16) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    if (!ktv_plane_bounds_ok(ref.len, ref_origin, ref_stride, ref_w, ref_h)) return;
    const int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    ktv_vp8_inter_pred_raw(
        dst.data + dst_off, dst_stride, ref.data + ref_origin, ref_stride, ref_w, ref_h,
        bx, by, mv_x, mv_y, w, h, is_bilinear, use_avx2);
}

static inline void ktv_vp8_walsh4x4_raw(const int16_t *in, int16_t *out) {
    int16_t tmp[16];
    for (int i = 0; i < 4; i++) {
        int32_t i0 = in[i], i1 = in[i + 4], i2 = in[i + 8], i3 = in[i + 12];
        int32_t a1 = i0 + i3, b1 = i1 + i2, c1 = i1 - i2, d1 = i0 - i3;
        tmp[i] = (int16_t)(a1 + b1);
        tmp[i + 4] = (int16_t)(c1 + d1);
        tmp[i + 8] = (int16_t)(a1 - b1);
        tmp[i + 12] = (int16_t)(d1 - c1);
    }
    for (int i = 0; i < 4; i++) {
        int r = i * 4;
        int32_t t0 = tmp[r], t1 = tmp[r + 1], t2 = tmp[r + 2], t3 = tmp[r + 3];
        int32_t a1 = t0 + t3, b1 = t1 + t2, c1 = t1 - t2, d1 = t0 - t3;
        out[r] = (int16_t)((a1 + b1 + 3) >> 3);
        out[r + 1] = (int16_t)((c1 + d1 + 3) >> 3);
        out[r + 2] = (int16_t)((a1 - b1 + 3) >> 3);
        out[r + 3] = (int16_t)((d1 - c1 + 3) >> 3);
    }
}

void ktv_vp8_walsh4x4(ktv_i16_ro inp, ktv_i16_rw out) {
    if (!inp.data || !out.data || inp.len < 16 || out.len < 16) return;
    ktv_vp8_walsh4x4_raw(inp.data, out.data);
}

static inline void ktv_vp8_dc_only_add_raw(uint8_t *recon, const uint8_t *pred, int64_t stride, int16_t dc) {
    int16_t diff = (int16_t)(((int32_t)dc + 4) >> 3);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    __m128i vd = _mm_set1_epi16(diff);
    __m128i z = _mm_setzero_si128();
    for (int r = 0; r < 4; r++) {
        __m128i p32 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pred + r * stride));
        __m128i p16 = _mm_unpacklo_epi8(p32, z);
        __m128i out = _mm_packus_epi16(_mm_add_epi16(p16, vd), z);
        ktv_store_u32_unaligned(recon + r * stride, (uint32_t)_mm_cvtsi128_si32(out));
    }
#else
    for (int r = 0; r < 4; r++) {
        uint8_t *rp = recon + r * stride;
        const uint8_t *pp = pred + r * stride;
        rp[0] = ktv_clamp_u8((int32_t)pp[0] + diff);
        rp[1] = ktv_clamp_u8((int32_t)pp[1] + diff);
        rp[2] = ktv_clamp_u8((int32_t)pp[2] + diff);
        rp[3] = ktv_clamp_u8((int32_t)pp[3] + diff);
    }
#endif
}

#if KTV_X86
static inline __m128i ktv_sse2_cvtepi16_epi32(__m128i v) {
    return _mm_unpacklo_epi16(v, _mm_srai_epi16(v, 15));
}
#endif

static inline void ktv_vp8_idct_add_raw(uint8_t *recon, const uint8_t *pred, int64_t stride, const int16_t *c) {
    enum { C1 = 20091, C2 = 35468 };
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    const __m128i vc1 = _mm_set1_epi16((int16_t)C1);
    const __m128i vc2m = _mm_set1_epi16((int16_t)(C2 - 65536));
    const __m128i r0 = _mm_loadl_epi64((const __m128i *)(c + 0));
    const __m128i r1 = _mm_loadl_epi64((const __m128i *)(c + 4));
    const __m128i r2 = _mm_loadl_epi64((const __m128i *)(c + 8));
    const __m128i r3 = _mm_loadl_epi64((const __m128i *)(c + 12));

    __m128i a1_0 = _mm_add_epi16(r0, r2);
    __m128i b1_0 = _mm_sub_epi16(r0, r2);
    __m128i c1_1_0 = _mm_mulhi_epi16(r1, vc1);
    __m128i c1_2_0 = _mm_add_epi16(r1, _mm_mulhi_epi16(r1, vc2m));
    __m128i c3_1_0 = _mm_mulhi_epi16(r3, vc1);
    __m128i c3_2_0 = _mm_add_epi16(r3, _mm_mulhi_epi16(r3, vc2m));
    __m128i d_c0 = _mm_sub_epi16(c1_2_0, _mm_add_epi16(r3, c3_1_0));
    __m128i d_d0 = _mm_add_epi16(_mm_add_epi16(r1, c1_1_0), c3_2_0);
    __m128i p0 = _mm_add_epi16(a1_0, d_d0);
    __m128i p1 = _mm_add_epi16(b1_0, d_c0);
    __m128i p2 = _mm_sub_epi16(b1_0, d_c0);
    __m128i p3 = _mm_sub_epi16(a1_0, d_d0);

    __m128i u0 = _mm_unpacklo_epi16(p0, p1);
    __m128i u1 = _mm_unpacklo_epi16(p2, p3);
    __m128i q01 = _mm_unpacklo_epi32(u0, u1);
    __m128i q23 = _mm_unpackhi_epi32(u0, u1);
    __m128i t16_0 = q01;
    __m128i t16_1 = _mm_srli_si128(q01, 8);
    __m128i t16_2 = q23;
    __m128i t16_3 = _mm_srli_si128(q23, 8);

    __m128i x0 = ktv_sse2_cvtepi16_epi32(t16_0);
    __m128i x1 = ktv_sse2_cvtepi16_epi32(t16_1);
    __m128i x2 = ktv_sse2_cvtepi16_epi32(t16_2);
    __m128i x3 = ktv_sse2_cvtepi16_epi32(t16_3);
    __m128i c1_1 = ktv_sse2_cvtepi16_epi32(_mm_mulhi_epi16(t16_1, vc1));
    __m128i c1_2 = _mm_add_epi32(x1, ktv_sse2_cvtepi16_epi32(_mm_mulhi_epi16(t16_1, vc2m)));
    __m128i c3_1 = ktv_sse2_cvtepi16_epi32(_mm_mulhi_epi16(t16_3, vc1));
    __m128i c3_2 = _mm_add_epi32(x3, ktv_sse2_cvtepi16_epi32(_mm_mulhi_epi16(t16_3, vc2m)));
    __m128i a1 = _mm_add_epi32(x0, x2);
    __m128i b1 = _mm_sub_epi32(x0, x2);
    __m128i d_c1 = _mm_sub_epi32(c1_2, _mm_add_epi32(x3, c3_1));
    __m128i d_d1 = _mm_add_epi32(_mm_add_epi32(x1, c1_1), c3_2);
    __m128i o0 = _mm_add_epi32(a1, d_d1);
    __m128i o1 = _mm_add_epi32(b1, d_c1);
    __m128i o2 = _mm_sub_epi32(b1, d_c1);
    __m128i o3 = _mm_sub_epi32(a1, d_d1);

    __m128i t0 = _mm_unpacklo_epi32(o0, o1);
    __m128i t1 = _mm_unpackhi_epi32(o0, o1);
    __m128i t2 = _mm_unpacklo_epi32(o2, o3);
    __m128i t3 = _mm_unpackhi_epi32(o2, o3);
    const __m128i v4 = _mm_set1_epi32(4);
    const __m128i z = _mm_setzero_si128();
    __m128i d0 = _mm_srai_epi32(_mm_add_epi32(_mm_unpacklo_epi64(t0, t2), v4), 3);
    __m128i d1 = _mm_srai_epi32(_mm_add_epi32(_mm_unpackhi_epi64(t0, t2), v4), 3);
    __m128i d2 = _mm_srai_epi32(_mm_add_epi32(_mm_unpacklo_epi64(t1, t3), v4), 3);
    __m128i d3 = _mm_srai_epi32(_mm_add_epi32(_mm_unpackhi_epi64(t1, t3), v4), 3);
    __m128i d01 = _mm_packs_epi32(d0, d1);
    __m128i d23 = _mm_packs_epi32(d2, d3);
    __m128i pr01 = _mm_unpacklo_epi32(
        _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pred + 0 * stride)),
        _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pred + 1 * stride)));
    __m128i pr23 = _mm_unpacklo_epi32(
        _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pred + 2 * stride)),
        _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pred + 3 * stride)));
    __m128i u8_01 = _mm_packus_epi16(_mm_add_epi16(_mm_unpacklo_epi8(pr01, z), d01), z);
    __m128i u8_23 = _mm_packus_epi16(_mm_add_epi16(_mm_unpacklo_epi8(pr23, z), d23), z);
    ktv_store_u32_unaligned(recon + 0 * stride, (uint32_t)_mm_cvtsi128_si32(u8_01));
    ktv_store_u32_unaligned(recon + 1 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(u8_01, 4)));
    ktv_store_u32_unaligned(recon + 2 * stride, (uint32_t)_mm_cvtsi128_si32(u8_23));
    ktv_store_u32_unaligned(recon + 3 * stride, (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(u8_23, 4)));
#else
    int16_t tmp[16];
    for (int i = 0; i < 4; i++) {
        int32_t c0 = c[i], c1 = c[i + 4], c2 = c[i + 8], c3 = c[i + 12];
        int32_t a1 = c0 + c2, b1 = c0 - c2;
        int32_t d_c1 = ((c1 * C2) >> 16) - (c3 + ((c3 * C1) >> 16));
        int32_t d_d1 = (c1 + ((c1 * C1) >> 16)) + ((c3 * C2) >> 16);
        tmp[i] = (int16_t)(a1 + d_d1);
        tmp[i + 12] = (int16_t)(a1 - d_d1);
        tmp[i + 4] = (int16_t)(b1 + d_c1);
        tmp[i + 8] = (int16_t)(b1 - d_c1);
    }
    for (int r = 0; r < 4; r++) {
        int k = r * 4;
        int32_t t0 = tmp[k], t1 = tmp[k + 1], t2 = tmp[k + 2], t3 = tmp[k + 3];
        int32_t a1 = t0 + t2, b1 = t0 - t2;
        int32_t c1 = ((t1 * C2) >> 16) - (t3 + ((t3 * C1) >> 16));
        int32_t d1 = (t1 + ((t1 * C1) >> 16)) + ((t3 * C2) >> 16);
        uint8_t *rp = recon + r * stride;
        const uint8_t *pp = pred + r * stride;
        rp[0] = ktv_clamp_u8((int32_t)pp[0] + ((a1 + d1 + 4) >> 3));
        rp[1] = ktv_clamp_u8((int32_t)pp[1] + ((b1 + c1 + 4) >> 3));
        rp[2] = ktv_clamp_u8((int32_t)pp[2] + ((b1 - c1 + 4) >> 3));
        rp[3] = ktv_clamp_u8((int32_t)pp[3] + ((a1 - d1 + 4) >> 3));
    }
#endif
}

void ktv_vp8_dc_only_add(
    ktv_bytes_rw recon, int64_t recon_off, ktv_bytes_ro pred, int64_t pred_off, int64_t stride, int16_t dc) {
    if (!recon.data || !pred.data) return;
    if (!ktv_plane_bounds_ok(recon.len, recon_off, stride, 4, 4)) return;
    if (!ktv_plane_bounds_ok(pred.len, pred_off, stride, 4, 4)) return;
    ktv_vp8_dc_only_add_raw(recon.data + recon_off, pred.data + pred_off, stride, dc);
}

void ktv_vp8_idct_add(
    ktv_bytes_rw recon, int64_t recon_off, ktv_bytes_ro pred, int64_t pred_off, int64_t stride, ktv_i16_ro coeffs) {
    if (!recon.data || !pred.data || !coeffs.data || coeffs.len < 16) return;
    if (!ktv_plane_bounds_ok(recon.len, recon_off, stride, 4, 4)) return;
    if (!ktv_plane_bounds_ok(pred.len, pred_off, stride, 4, 4)) return;
    ktv_vp8_idct_add_raw(recon.data + recon_off, pred.data + pred_off, stride, coeffs.data);
}

void ktv_vp8_reconstruct_y2_blocks(
    ktv_bytes_rw plane_y, int64_t y_off, int64_t stride,
    ktv_i16_rw coeffs, int64_t c_base, ktv_i32_ro eobs, int64_t e_base) {
    if (!plane_y.data || !coeffs.data || !eobs.data) return;
    if (!ktv_plane_bounds_ok(plane_y.len, y_off, stride, 16, 16)) return;
    if (!ktv_span_bounds_ok(coeffs.len, c_base, 400)) return;
    if (!ktv_span_bounds_ok(eobs.len, e_base, 16)) return;

    int16_t y2_dc[16] = {0};
    if (!ktv_span_bounds_ok(eobs.len, e_base, 25) || eobs.data[e_base + 24] != 0) {
        ktv_vp8_walsh4x4_raw(coeffs.data + c_base + 24 * 16, y2_dc);
    }
    for (int64_t b = 0; b < 16; b++) {
        int64_t coff = c_base + b * 16;
        coeffs.data[coff] = y2_dc[b];
        int32_t eb = eobs.data[e_base + b];
        if (eb == 0 && y2_dc[b] != 0) eb = 1;
        if (eb == 0) continue;
        int64_t bx = (b & 3) * 4;
        int64_t by = (b >> 2) * 4;
        uint8_t *p = plane_y.data + y_off + by * stride + bx;
        if (eb == 1) {
            ktv_vp8_dc_only_add_raw(p, p, stride, y2_dc[b]);
        } else {
            ktv_vp8_idct_add_raw(p, p, stride, coeffs.data + coff);
        }
    }
}

void ktv_vp8_apply_uv_residuals(
    ktv_bytes_rw plane_u, ktv_bytes_rw plane_v, int64_t uv_off, int64_t stride,
    ktv_i16_ro coeffs, int64_t c_base, ktv_i32_ro eobs, int64_t e_base) {
    if (!plane_u.data || !plane_v.data || !coeffs.data || !eobs.data) return;
    if (!ktv_plane_bounds_ok(plane_u.len, uv_off, stride, 8, 8)) return;
    if (!ktv_plane_bounds_ok(plane_v.len, uv_off, stride, 8, 8)) return;
    if (!ktv_span_bounds_ok(coeffs.len, c_base, 400) || !ktv_span_bounds_ok(eobs.len, e_base, 24)) return;

    for (int64_t b = 0; b < 4; b++) {
        int64_t bx = (b & 1) * 4;
        int64_t by = (b >> 1) * 4;
        int64_t off = uv_off + by * stride + bx;
        int32_t eu = eobs.data[e_base + 16 + b];
        if (eu != 0) {
            int64_t cu = c_base + (16 + b) * 16;
            uint8_t *pu = plane_u.data + off;
            if (eu == 1) ktv_vp8_dc_only_add_raw(pu, pu, stride, coeffs.data[cu]);
            else ktv_vp8_idct_add_raw(pu, pu, stride, coeffs.data + cu);
        }
        int32_t ev = eobs.data[e_base + 20 + b];
        if (ev != 0) {
            int64_t cv = c_base + (20 + b) * 16;
            uint8_t *pv = plane_v.data + off;
            if (ev == 1) ktv_vp8_dc_only_add_raw(pv, pv, stride, coeffs.data[cv]);
            else ktv_vp8_idct_add_raw(pv, pv, stride, coeffs.data + cv);
        }
    }
}

// --- VP8 Loopfilter (SSE2 / AVX2 16-pixel vector + scalar fallback) ---

static inline void ktv_vp8_lf_edge_scalar(
    uint8_t *buf, int64_t off, int64_t step, int64_t adv, int64_t count,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh, int32_t is_mb_edge) {
    int32_t limit = 2 * edge_lim + int_lim;
    for (int64_t i = 0; i < count; i++) {
        int64_t pos = off + i * adv;
        int32_t p3 = buf[pos - 4 * step], p2 = buf[pos - 3 * step], p1 = buf[pos - 2 * step], p0 = buf[pos - step];
        int32_t q0 = buf[pos], q1 = buf[pos + step], q2 = buf[pos + 2 * step], q3 = buf[pos + 3 * step];
        if (ktv_iabs(p0 - q0) * 2 + (ktv_iabs(p1 - q1) >> 1) > limit) continue;
        if (ktv_iabs(p3 - p2) > int_lim || ktv_iabs(p2 - p1) > int_lim || ktv_iabs(p1 - p0) > int_lim ||
            ktv_iabs(q3 - q2) > int_lim || ktv_iabs(q2 - q1) > int_lim || ktv_iabs(q1 - q0) > int_lim) continue;
        int32_t hev = (ktv_iabs(p1 - p0) > hev_thresh || ktv_iabs(q1 - q0) > hev_thresh);
        if (!is_mb_edge || hev) {
            int32_t a = 3 * (q0 - p0) + (hev ? ktv_iclip(p1 - q1, -128, 127) : 0);
            a = ktv_iclip(a, -128, 127);
            int32_t f1 = ktv_sra32(a + 4 > 127 ? 127 : a + 4, 3);
            int32_t f2 = ktv_sra32(a + 3 > 127 ? 127 : a + 3, 3);
            buf[pos - step] = ktv_clamp_u8(p0 + f2);
            buf[pos] = ktv_clamp_u8(q0 - f1);
            if (!hev) {
                int32_t d = ktv_sra32(f1 + 1, 1);
                buf[pos - 2 * step] = ktv_clamp_u8(p1 + d);
                buf[pos + step] = ktv_clamp_u8(q1 - d);
            }
        } else {
            int32_t w = ktv_iclip(ktv_iclip(p1 - q1, -128, 127) + 3 * (q0 - p0), -128, 127);
            int32_t a0 = ktv_sra32(27 * w + 63, 7);
            int32_t a1 = ktv_sra32(18 * w + 63, 7);
            int32_t a2 = ktv_sra32(9 * w + 63, 7);
            buf[pos - step] = ktv_clamp_u8(p0 + a0);
            buf[pos] = ktv_clamp_u8(q0 - a0);
            buf[pos - 2 * step] = ktv_clamp_u8(p1 + a1);
            buf[pos + step] = ktv_clamp_u8(q1 - a1);
            buf[pos - 3 * step] = ktv_clamp_u8(p2 + a2);
            buf[pos + 2 * step] = ktv_clamp_u8(q2 - a2);
        }
    }
}

static inline void ktv_vp8_lf_simple_scalar(uint8_t *buf, int64_t off, int64_t step, int64_t adv, int32_t filter_lim) {
    for (int64_t i = 0; i < 16; i++) {
        int64_t pos = off + i * adv;
        int32_t p1 = buf[pos - 2 * step], p0 = buf[pos - step], q0 = buf[pos], q1 = buf[pos + step];
        if (ktv_iabs(p0 - q0) * 2 + (ktv_iabs(p1 - q1) >> 1) <= filter_lim) {
            int32_t a = ktv_iclip(3 * (q0 - p0) + ktv_iclip(p1 - q1, -128, 127), -128, 127);
            int32_t f1 = ktv_sra32(a + 4 > 127 ? 127 : a + 4, 3);
            int32_t f2 = ktv_sra32(a + 3 > 127 ? 127 : a + 3, 3);
            buf[pos - step] = ktv_clamp_u8(p0 + f2);
            buf[pos] = ktv_clamp_u8(q0 - f1);
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)

KTV_TARGET_AVX2
static inline __m256i ktv_vp8_absdiff_i16(__m256i a, __m256i b) {
    return _mm256_sub_epi16(_mm256_max_epi16(a, b), _mm256_min_epi16(a, b));
}

KTV_TARGET_AVX2
static inline __m128i ktv_vp8_absdiff_u8_128(__m128i a, __m128i b) {
    return _mm_or_si128(_mm_subs_epu8(a, b), _mm_subs_epu8(b, a));
}

KTV_TARGET_AVX2 KTV_NOINLINE
static int ktv_vp8_lf_filter_16_slow_avx2(
    __m128i *vp3, __m128i *vp2, __m128i *vp1, __m128i *vp0,
    __m128i *vq0, __m128i *vq1, __m128i *vq2, __m128i *vq3,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh, int32_t is_mb_edge) {
    const __m256i p3 = _mm256_cvtepu8_epi16(*vp3);
    const __m256i p2 = _mm256_cvtepu8_epi16(*vp2);
    const __m256i p1 = _mm256_cvtepu8_epi16(*vp1);
    const __m256i p0 = _mm256_cvtepu8_epi16(*vp0);
    const __m256i q0 = _mm256_cvtepu8_epi16(*vq0);
    const __m256i q1 = _mm256_cvtepu8_epi16(*vq1);
    const __m256i q2 = _mm256_cvtepu8_epi16(*vq2);
    const __m256i q3 = _mm256_cvtepu8_epi16(*vq3);

    const __m256i v_ilim = _mm256_set1_epi16((int16_t)int_lim);
    const __m256i v_elim = _mm256_set1_epi16((int16_t)(2 * edge_lim + int_lim));
    const __m256i v_hev_thr = _mm256_set1_epi16((int16_t)hev_thresh);

    __m256i flat = _mm256_max_epi16(ktv_vp8_absdiff_i16(p3, p2), ktv_vp8_absdiff_i16(p2, p1));
    flat = _mm256_max_epi16(flat, ktv_vp8_absdiff_i16(p1, p0));
    flat = _mm256_max_epi16(flat, ktv_vp8_absdiff_i16(q3, q2));
    flat = _mm256_max_epi16(flat, ktv_vp8_absdiff_i16(q2, q1));
    flat = _mm256_max_epi16(flat, ktv_vp8_absdiff_i16(q1, q0));
    __m256i mask_flat = _mm256_cmpgt_epi16(flat, v_ilim);

    __m256i edge_d = _mm256_add_epi16(
        _mm256_slli_epi16(ktv_vp8_absdiff_i16(p0, q0), 1),
        _mm256_srai_epi16(ktv_vp8_absdiff_i16(p1, q1), 1));
    __m256i mask_edge = _mm256_cmpgt_epi16(edge_d, v_elim);
    __m256i active = _mm256_andnot_si256(_mm256_or_si256(mask_flat, mask_edge), _mm256_set1_epi16(-1));
    if (_mm256_testz_si256(active, active)) return 0;

    __m256i hev_d = _mm256_max_epi16(ktv_vp8_absdiff_i16(p1, p0), ktv_vp8_absdiff_i16(q1, q0));
    __m256i hev = _mm256_cmpgt_epi16(hev_d, v_hev_thr);

    const __m256i v_m128 = _mm256_set1_epi16(-128);
    const __m256i v_127 = _mm256_set1_epi16(127);
    const __m256i v_3 = _mm256_set1_epi16(3);
    const __m256i v_4 = _mm256_set1_epi16(4);
    const __m256i v_1 = _mm256_set1_epi16(1);

    __m256i p1_q1 = _mm256_min_epi16(_mm256_max_epi16(_mm256_sub_epi16(p1, q1), v_m128), v_127);
    __m256i q0_p0_3 = _mm256_mullo_epi16(_mm256_sub_epi16(q0, p0), v_3);

    __m256i a_common = _mm256_add_epi16(q0_p0_3, _mm256_and_si256(hev, p1_q1));
    a_common = _mm256_min_epi16(_mm256_max_epi16(a_common, v_m128), v_127);
    __m256i f1 = _mm256_srai_epi16(_mm256_min_epi16(_mm256_add_epi16(a_common, v_4), v_127), 3);
    __m256i f2 = _mm256_srai_epi16(_mm256_min_epi16(_mm256_add_epi16(a_common, v_3), v_127), 3);
    __m256i d_outer = _mm256_andnot_si256(hev, _mm256_srai_epi16(_mm256_add_epi16(f1, v_1), 1));

    __m256i np0 = _mm256_add_epi16(p0, f2);
    __m256i nq0 = _mm256_sub_epi16(q0, f1);
    __m256i np1 = _mm256_add_epi16(p1, d_outer);
    __m256i nq1 = _mm256_sub_epi16(q1, d_outer);
    __m256i np2 = p2;
    __m256i nq2 = q2;

    if (is_mb_edge) {
        __m256i mb_mask = _mm256_andnot_si256(hev, active);
        if (!_mm256_testz_si256(mb_mask, mb_mask)) {
            __m256i w = _mm256_min_epi16(_mm256_max_epi16(_mm256_add_epi16(p1_q1, q0_p0_3), v_m128), v_127);
            const __m256i v_63 = _mm256_set1_epi16(63);
            __m256i a0 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_mullo_epi16(w, _mm256_set1_epi16(27)), v_63), 7);
            __m256i a1 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_mullo_epi16(w, _mm256_set1_epi16(18)), v_63), 7);
            __m256i a2 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_mullo_epi16(w, _mm256_set1_epi16(9)), v_63), 7);

            np0 = _mm256_blendv_epi8(np0, _mm256_add_epi16(p0, a0), mb_mask);
            nq0 = _mm256_blendv_epi8(nq0, _mm256_sub_epi16(q0, a0), mb_mask);
            np1 = _mm256_blendv_epi8(np1, _mm256_add_epi16(p1, a1), mb_mask);
            nq1 = _mm256_blendv_epi8(nq1, _mm256_sub_epi16(q1, a1), mb_mask);
            np2 = _mm256_blendv_epi8(np2, _mm256_add_epi16(p2, a2), mb_mask);
            nq2 = _mm256_blendv_epi8(nq2, _mm256_sub_epi16(q2, a2), mb_mask);
        }
    }

    np0 = _mm256_blendv_epi8(p0, np0, active);
    nq0 = _mm256_blendv_epi8(q0, nq0, active);
    np1 = _mm256_blendv_epi8(p1, np1, active);
    nq1 = _mm256_blendv_epi8(q1, nq1, active);
    np2 = _mm256_blendv_epi8(p2, np2, active);
    nq2 = _mm256_blendv_epi8(q2, nq2, active);

    *vp0 = _mm_packus_epi16(_mm256_castsi256_si128(np0), _mm256_extracti128_si256(np0, 1));
    *vq0 = _mm_packus_epi16(_mm256_castsi256_si128(nq0), _mm256_extracti128_si256(nq0, 1));
    *vp1 = _mm_packus_epi16(_mm256_castsi256_si128(np1), _mm256_extracti128_si256(np1, 1));
    *vq1 = _mm_packus_epi16(_mm256_castsi256_si128(nq1), _mm256_extracti128_si256(nq1, 1));
    *vp2 = _mm_packus_epi16(_mm256_castsi256_si128(np2), _mm256_extracti128_si256(np2, 1));
    *vq2 = _mm_packus_epi16(_mm256_castsi256_si128(nq2), _mm256_extracti128_si256(nq2, 1));
    return 1;
}

KTV_TARGET_AVX2
static inline int ktv_vp8_lf_filter_16_fast_avx2(
    __m128i *vp3, __m128i *vp2, __m128i *vp1, __m128i *vp0,
    __m128i *vq0, __m128i *vq1, __m128i *vq2, __m128i *vq3,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh, int32_t is_mb_edge) {
    const int32_t mblim = 2 * edge_lim + int_lim;
    const __m128i z8 = _mm_setzero_si128();
    const __m128i p3 = *vp3, p2 = *vp2, p1 = *vp1, p0 = *vp0;
    const __m128i q0 = *vq0, q1 = *vq1, q2 = *vq2, q3 = *vq3;
    __m128i f8 = _mm_max_epu8(ktv_vp8_absdiff_u8_128(p3, p2), ktv_vp8_absdiff_u8_128(p2, p1));
    f8 = _mm_max_epu8(f8, ktv_vp8_absdiff_u8_128(p1, p0));
    f8 = _mm_max_epu8(f8, ktv_vp8_absdiff_u8_128(q3, q2));
    f8 = _mm_max_epu8(f8, ktv_vp8_absdiff_u8_128(q2, q1));
    f8 = _mm_max_epu8(f8, ktv_vp8_absdiff_u8_128(q1, q0));
    __m128i ok_flat = _mm_cmpeq_epi8(_mm_subs_epu8(f8, _mm_set1_epi8((char)(uint8_t)int_lim)), z8);

    __m128i d0 = ktv_vp8_absdiff_u8_128(p0, q0);
    __m128i d1h = _mm_and_si128(_mm_srli_epi16(ktv_vp8_absdiff_u8_128(p1, q1), 1), _mm_set1_epi8(0x7f));
    __m128i ed8 = _mm_adds_epu8(_mm_adds_epu8(d0, d0), d1h);
    __m128i ok_edge = _mm_cmpeq_epi8(_mm_subs_epu8(ed8, _mm_set1_epi8((char)(uint8_t)mblim)), z8);
    __m128i active = _mm_and_si128(ok_flat, ok_edge);
    if (_mm_testz_si128(active, active)) return 0;

    const __m128i sign80 = _mm_set1_epi8((char)0x80);
    __m128i ps1 = _mm_xor_si128(p1, sign80), ps0 = _mm_xor_si128(p0, sign80);
    __m128i qs0 = _mm_xor_si128(q0, sign80), qs1 = _mm_xor_si128(q1, sign80);
    __m128i hev_d = _mm_max_epu8(ktv_vp8_absdiff_u8_128(p1, p0), ktv_vp8_absdiff_u8_128(q1, q0));
    __m128i hev = _mm_xor_si128(_mm_cmpeq_epi8(_mm_subs_epu8(hev_d, _mm_set1_epi8((char)(uint8_t)hev_thresh)), z8), _mm_set1_epi8(-1));
    __m128i ps1_qs1 = _mm_subs_epi8(ps1, qs1);
    __m128i q0_sub_p0 = _mm_subs_epi8(qs0, ps0);

    __m128i flt = _mm_and_si128(hev, ps1_qs1);
    flt = _mm_adds_epi8(_mm_adds_epi8(_mm_adds_epi8(flt, q0_sub_p0), q0_sub_p0), q0_sub_p0);
    __m128i f1_s = _mm_adds_epi8(flt, _mm_set1_epi8(4));
    __m128i f2_s = _mm_adds_epi8(flt, _mm_set1_epi8(3));
    __m128i f1 = _mm_sub_epi8(_mm_and_si128(_mm_srli_epi16(_mm_xor_si128(f1_s, sign80), 3), _mm_set1_epi8(0x1f)), _mm_set1_epi8(16));
    __m128i f2 = _mm_sub_epi8(_mm_and_si128(_mm_srli_epi16(_mm_xor_si128(f2_s, sign80), 3), _mm_set1_epi8(0x1f)), _mm_set1_epi8(16));
    __m128i o_q0 = _mm_xor_si128(_mm_subs_epi8(qs0, f1), sign80);
    __m128i o_p0 = _mm_xor_si128(_mm_adds_epi8(ps0, f2), sign80);
    __m128i fout = _mm_sub_epi8(_mm_avg_epu8(_mm_xor_si128(f1, sign80), z8), _mm_set1_epi8(64));
    __m128i o_q1 = _mm_xor_si128(_mm_subs_epi8(qs1, fout), sign80);
    __m128i o_p1 = _mm_xor_si128(_mm_adds_epi8(ps1, fout), sign80);
    __m128i outer_m = _mm_andnot_si128(hev, active);
    __m128i np0 = _mm_blendv_epi8(p0, o_p0, active);
    __m128i nq0 = _mm_blendv_epi8(q0, o_q0, active);
    __m128i np1 = _mm_blendv_epi8(p1, o_p1, outer_m);
    __m128i nq1 = _mm_blendv_epi8(q1, o_q1, outer_m);
    __m128i np2 = p2, nq2 = q2;

    if (is_mb_edge && !_mm_testz_si128(outer_m, outer_m)) {
        __m128i w8 = _mm_adds_epi8(_mm_adds_epi8(_mm_adds_epi8(ps1_qs1, q0_sub_p0), q0_sub_p0), q0_sub_p0);
        __m256i w16 = _mm256_cvtepi8_epi16(w8);
        const __m256i v63 = _mm256_set1_epi16(63);
        __m256i w9 = _mm256_add_epi16(_mm256_slli_epi16(w16, 3), w16);
        __m256i w18 = _mm256_add_epi16(w9, w9);
        __m256i w27 = _mm256_add_epi16(w18, w9);
        __m256i a0_16 = _mm256_srai_epi16(_mm256_add_epi16(w27, v63), 7);
        __m256i a1_16 = _mm256_srai_epi16(_mm256_add_epi16(w18, v63), 7);
        __m256i a2_16 = _mm256_srai_epi16(_mm256_add_epi16(w9, v63), 7);
        __m128i a0_8 = _mm_packs_epi16(_mm256_castsi256_si128(a0_16), _mm256_extracti128_si256(a0_16, 1));
        __m128i a1_8 = _mm_packs_epi16(_mm256_castsi256_si128(a1_16), _mm256_extracti128_si256(a1_16, 1));
        __m128i a2_8 = _mm_packs_epi16(_mm256_castsi256_si128(a2_16), _mm256_extracti128_si256(a2_16, 1));
        __m128i ps2 = _mm_xor_si128(p2, sign80), qs2 = _mm_xor_si128(q2, sign80);
        np0 = _mm_blendv_epi8(np0, _mm_xor_si128(_mm_adds_epi8(ps0, a0_8), sign80), outer_m);
        nq0 = _mm_blendv_epi8(nq0, _mm_xor_si128(_mm_subs_epi8(qs0, a0_8), sign80), outer_m);
        np1 = _mm_blendv_epi8(np1, _mm_xor_si128(_mm_adds_epi8(ps1, a1_8), sign80), outer_m);
        nq1 = _mm_blendv_epi8(nq1, _mm_xor_si128(_mm_subs_epi8(qs1, a1_8), sign80), outer_m);
        np2 = _mm_blendv_epi8(np2, _mm_xor_si128(_mm_adds_epi8(ps2, a2_8), sign80), outer_m);
        nq2 = _mm_blendv_epi8(nq2, _mm_xor_si128(_mm_subs_epi8(qs2, a2_8), sign80), outer_m);
    }
    *vp0 = np0; *vq0 = nq0;
    *vp1 = np1; *vq1 = nq1;
    *vp2 = np2; *vq2 = nq2;
    return 1;
}

KTV_TARGET_AVX2
static inline int ktv_vp8_lf_filter_16_avx2(
    __m128i *vp3, __m128i *vp2, __m128i *vp1, __m128i *vp0,
    __m128i *vq0, __m128i *vq1, __m128i *vq2, __m128i *vq3,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh, int32_t is_mb_edge) {
    const int32_t mblim = 2 * edge_lim + int_lim;
    if ((uint32_t)int_lim >= 255u || (uint32_t)mblim >= 255u || (uint32_t)hev_thresh >= 255u) {
        return ktv_vp8_lf_filter_16_slow_avx2(vp3, vp2, vp1, vp0, vq0, vq1, vq2, vq3, edge_lim, int_lim, hev_thresh, is_mb_edge);
    }
    return ktv_vp8_lf_filter_16_fast_avx2(vp3, vp2, vp1, vp0, vq0, vq1, vq2, vq3, edge_lim, int_lim, hev_thresh, is_mb_edge);
}

KTV_TARGET_AVX2 KTV_NOINLINE
static void ktv_vp8_lf_vert_uv_avx2(
    uint8_t *bu, uint8_t *bv, int64_t off, int64_t stride,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh, int32_t is_mb_edge) {
    uint8_t *pu = bu + off - 4, *pv = bv + off - 4;
    __m128i r_lo[8], r_hi[8];
    for (int i = 0; i < 8; i++) {
        r_lo[i] = _mm_loadl_epi64((const __m128i *)(pu + i * stride));
        r_hi[i] = _mm_loadl_epi64((const __m128i *)(pv + i * stride));
    }
    __m128i t0 = _mm_unpacklo_epi8(r_lo[0], r_lo[1]);
    __m128i t1 = _mm_unpacklo_epi8(r_lo[2], r_lo[3]);
    __m128i t2 = _mm_unpacklo_epi8(r_lo[4], r_lo[5]);
    __m128i t3 = _mm_unpacklo_epi8(r_lo[6], r_lo[7]);
    __m128i u0 = _mm_unpacklo_epi16(t0, t1);
    __m128i u1 = _mm_unpackhi_epi16(t0, t1);
    __m128i u2 = _mm_unpacklo_epi16(t2, t3);
    __m128i u3 = _mm_unpackhi_epi16(t2, t3);
    __m128i c0 = _mm_unpacklo_epi32(u0, u2);
    __m128i c1 = _mm_unpackhi_epi32(u0, u2);
    __m128i c2 = _mm_unpacklo_epi32(u1, u3);
    __m128i c3 = _mm_unpackhi_epi32(u1, u3);

    __m128i s0 = _mm_unpacklo_epi8(r_hi[0], r_hi[1]);
    __m128i s1 = _mm_unpacklo_epi8(r_hi[2], r_hi[3]);
    __m128i s2 = _mm_unpacklo_epi8(r_hi[4], r_hi[5]);
    __m128i s3 = _mm_unpacklo_epi8(r_hi[6], r_hi[7]);
    __m128i v0 = _mm_unpacklo_epi16(s0, s1);
    __m128i v1 = _mm_unpackhi_epi16(s0, s1);
    __m128i v2 = _mm_unpacklo_epi16(s2, s3);
    __m128i v3 = _mm_unpackhi_epi16(s2, s3);
    __m128i d0 = _mm_unpacklo_epi32(v0, v2);
    __m128i d1 = _mm_unpackhi_epi32(v0, v2);
    __m128i d2 = _mm_unpacklo_epi32(v1, v3);
    __m128i d3 = _mm_unpackhi_epi32(v1, v3);

    __m128i vp3 = _mm_unpacklo_epi64(c0, d0);
    __m128i vp2 = _mm_unpackhi_epi64(c0, d0);
    __m128i vp1 = _mm_unpacklo_epi64(c1, d1);
    __m128i vp0 = _mm_unpackhi_epi64(c1, d1);
    __m128i vq0 = _mm_unpacklo_epi64(c2, d2);
    __m128i vq1 = _mm_unpackhi_epi64(c2, d2);
    __m128i vq2 = _mm_unpacklo_epi64(c3, d3);
    __m128i vq3 = _mm_unpackhi_epi64(c3, d3);

    if (!ktv_vp8_lf_filter_16_avx2(
        &vp3, &vp2, &vp1, &vp0, &vq0, &vq1, &vq2, &vq3,
        edge_lim, int_lim, hev_thresh, is_mb_edge)) return;

    __m128i x0 = _mm_unpacklo_epi8(vp3, vp2);
    __m128i x1 = _mm_unpacklo_epi8(vp1, vp0);
    __m128i x2 = _mm_unpacklo_epi8(vq0, vq1);
    __m128i x3 = _mm_unpacklo_epi8(vq2, vq3);
    __m128i y0 = _mm_unpacklo_epi16(x0, x1);
    __m128i y1 = _mm_unpackhi_epi16(x0, x1);
    __m128i y2 = _mm_unpacklo_epi16(x2, x3);
    __m128i y3 = _mm_unpackhi_epi16(x2, x3);
    __m128i z0 = _mm_unpacklo_epi32(y0, y2);
    __m128i z1 = _mm_unpackhi_epi32(y0, y2);
    __m128i z2 = _mm_unpacklo_epi32(y1, y3);
    __m128i z3 = _mm_unpackhi_epi32(y1, y3);
    _mm_storel_epi64((__m128i *)(pu + 0 * stride), z0);
    _mm_storel_epi64((__m128i *)(pu + 1 * stride), _mm_srli_si128(z0, 8));
    _mm_storel_epi64((__m128i *)(pu + 2 * stride), z1);
    _mm_storel_epi64((__m128i *)(pu + 3 * stride), _mm_srli_si128(z1, 8));
    _mm_storel_epi64((__m128i *)(pu + 4 * stride), z2);
    _mm_storel_epi64((__m128i *)(pu + 5 * stride), _mm_srli_si128(z2, 8));
    _mm_storel_epi64((__m128i *)(pu + 6 * stride), z3);
    _mm_storel_epi64((__m128i *)(pu + 7 * stride), _mm_srli_si128(z3, 8));

    __m128i hx0 = _mm_unpackhi_epi8(vp3, vp2);
    __m128i hx1 = _mm_unpackhi_epi8(vp1, vp0);
    __m128i hx2 = _mm_unpackhi_epi8(vq0, vq1);
    __m128i hx3 = _mm_unpackhi_epi8(vq2, vq3);
    __m128i hy0 = _mm_unpacklo_epi16(hx0, hx1);
    __m128i hy1 = _mm_unpackhi_epi16(hx0, hx1);
    __m128i hy2 = _mm_unpacklo_epi16(hx2, hx3);
    __m128i hy3 = _mm_unpackhi_epi16(hx2, hx3);
    __m128i hz0 = _mm_unpacklo_epi32(hy0, hy2);
    __m128i hz1 = _mm_unpackhi_epi32(hy0, hy2);
    __m128i hz2 = _mm_unpacklo_epi32(hy1, hy3);
    __m128i hz3 = _mm_unpackhi_epi32(hy1, hy3);
    _mm_storel_epi64((__m128i *)(pv + 0 * stride), hz0);
    _mm_storel_epi64((__m128i *)(pv + 1 * stride), _mm_srli_si128(hz0, 8));
    _mm_storel_epi64((__m128i *)(pv + 2 * stride), hz1);
    _mm_storel_epi64((__m128i *)(pv + 3 * stride), _mm_srli_si128(hz1, 8));
    _mm_storel_epi64((__m128i *)(pv + 4 * stride), hz2);
    _mm_storel_epi64((__m128i *)(pv + 5 * stride), _mm_srli_si128(hz2, 8));
    _mm_storel_epi64((__m128i *)(pv + 6 * stride), hz3);
    _mm_storel_epi64((__m128i *)(pv + 7 * stride), _mm_srli_si128(hz3, 8));
}

KTV_TARGET_AVX2
static void ktv_vp8_lf_horiz_avx2(
    uint8_t *buf, int64_t off, int64_t stride, int64_t count,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh, int32_t is_mb_edge) {
    uint8_t *p = buf + off;
    __m128i vp3 = _mm_loadu_si128((const __m128i *)(p - 4 * stride));
    __m128i vp2 = _mm_loadu_si128((const __m128i *)(p - 3 * stride));
    __m128i vp1 = _mm_loadu_si128((const __m128i *)(p - 2 * stride));
    __m128i vp0 = _mm_loadu_si128((const __m128i *)(p - stride));
    __m128i vq0 = _mm_loadu_si128((const __m128i *)(p));
    __m128i vq1 = _mm_loadu_si128((const __m128i *)(p + stride));
    __m128i vq2 = _mm_loadu_si128((const __m128i *)(p + 2 * stride));
    __m128i vq3 = _mm_loadu_si128((const __m128i *)(p + 3 * stride));

    if (!ktv_vp8_lf_filter_16_avx2(
        &vp3, &vp2, &vp1, &vp0, &vq0, &vq1, &vq2, &vq3,
        edge_lim, int_lim, hev_thresh, is_mb_edge)) return;

    if (count == 16) {
        _mm_storeu_si128((__m128i *)(p - 3 * stride), vp2);
        _mm_storeu_si128((__m128i *)(p - 2 * stride), vp1);
        _mm_storeu_si128((__m128i *)(p - stride), vp0);
        _mm_storeu_si128((__m128i *)(p), vq0);
        _mm_storeu_si128((__m128i *)(p + stride), vq1);
        _mm_storeu_si128((__m128i *)(p + 2 * stride), vq2);
    } else {
        _mm_storel_epi64((__m128i *)(p - 3 * stride), vp2);
        _mm_storel_epi64((__m128i *)(p - 2 * stride), vp1);
        _mm_storel_epi64((__m128i *)(p - stride), vp0);
        _mm_storel_epi64((__m128i *)(p), vq0);
        _mm_storel_epi64((__m128i *)(p + stride), vq1);
        _mm_storel_epi64((__m128i *)(p + 2 * stride), vq2);
    }
}

KTV_TARGET_AVX2
static void ktv_vp8_lf_vert_avx2(
    uint8_t *buf, int64_t off, int64_t stride, int64_t count,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh, int32_t is_mb_edge) {
    uint8_t *p = buf + off - 4;
    __m128i r_lo[8], r_hi[8];
    for (int i = 0; i < 8; i++) {
        r_lo[i] = _mm_loadl_epi64((const __m128i *)(p + i * stride));
    }
    if (count == 16) {
        for (int i = 0; i < 8; i++) {
            r_hi[i] = _mm_loadl_epi64((const __m128i *)(p + (i + 8) * stride));
        }
    } else {
        for (int i = 0; i < 8; i++) r_hi[i] = _mm_setzero_si128();
    }

    // Full 8x8 byte transpose via 16-bit/32-bit/64-bit unpacks:
    __m128i t0 = _mm_unpacklo_epi8(r_lo[0], r_lo[1]);
    __m128i t1 = _mm_unpacklo_epi8(r_lo[2], r_lo[3]);
    __m128i t2 = _mm_unpacklo_epi8(r_lo[4], r_lo[5]);
    __m128i t3 = _mm_unpacklo_epi8(r_lo[6], r_lo[7]);
    __m128i u0 = _mm_unpacklo_epi16(t0, t1);
    __m128i u1 = _mm_unpackhi_epi16(t0, t1);
    __m128i u2 = _mm_unpacklo_epi16(t2, t3);
    __m128i u3 = _mm_unpackhi_epi16(t2, t3);
    __m128i c0 = _mm_unpacklo_epi32(u0, u2);
    __m128i c1 = _mm_unpackhi_epi32(u0, u2);
    __m128i c2 = _mm_unpacklo_epi32(u1, u3);
    __m128i c3 = _mm_unpackhi_epi32(u1, u3);

    __m128i vp3 = c0, vp2 = _mm_srli_si128(c0, 8);
    __m128i vp1 = c1, vp0 = _mm_srli_si128(c1, 8);
    __m128i vq0 = c2, vq1 = _mm_srli_si128(c2, 8);
    __m128i vq2 = c3, vq3 = _mm_srli_si128(c3, 8);

    if (count == 16) {
        __m128i s0 = _mm_unpacklo_epi8(r_hi[0], r_hi[1]);
        __m128i s1 = _mm_unpacklo_epi8(r_hi[2], r_hi[3]);
        __m128i s2 = _mm_unpacklo_epi8(r_hi[4], r_hi[5]);
        __m128i s3 = _mm_unpacklo_epi8(r_hi[6], r_hi[7]);
        __m128i v0 = _mm_unpacklo_epi16(s0, s1);
        __m128i v1 = _mm_unpackhi_epi16(s0, s1);
        __m128i v2 = _mm_unpacklo_epi16(s2, s3);
        __m128i v3 = _mm_unpackhi_epi16(s2, s3);
        __m128i d0 = _mm_unpacklo_epi32(v0, v2);
        __m128i d1 = _mm_unpackhi_epi32(v0, v2);
        __m128i d2 = _mm_unpacklo_epi32(v1, v3);
        __m128i d3 = _mm_unpackhi_epi32(v1, v3);
        vp3 = _mm_unpacklo_epi64(vp3, d0);
        vp2 = _mm_unpacklo_epi64(vp2, _mm_srli_si128(d0, 8));
        vp1 = _mm_unpacklo_epi64(vp1, d1);
        vp0 = _mm_unpacklo_epi64(vp0, _mm_srli_si128(d1, 8));
        vq0 = _mm_unpacklo_epi64(vq0, d2);
        vq1 = _mm_unpacklo_epi64(vq1, _mm_srli_si128(d2, 8));
        vq2 = _mm_unpacklo_epi64(vq2, d3);
        vq3 = _mm_unpacklo_epi64(vq3, _mm_srli_si128(d3, 8));
    }

    if (!ktv_vp8_lf_filter_16_avx2(
        &vp3, &vp2, &vp1, &vp0, &vq0, &vq1, &vq2, &vq3,
        edge_lim, int_lim, hev_thresh, is_mb_edge)) return;

    // Transpose back: [p3 p2 p1 p0 q0 q1 q2 q3] -> rows
    __m128i x0 = _mm_unpacklo_epi8(vp3, vp2);
    __m128i x1 = _mm_unpacklo_epi8(vp1, vp0);
    __m128i x2 = _mm_unpacklo_epi8(vq0, vq1);
    __m128i x3 = _mm_unpacklo_epi8(vq2, vq3);
    __m128i y0 = _mm_unpacklo_epi16(x0, x1);
    __m128i y1 = _mm_unpackhi_epi16(x0, x1);
    __m128i y2 = _mm_unpacklo_epi16(x2, x3);
    __m128i y3 = _mm_unpackhi_epi16(x2, x3);
    __m128i z0 = _mm_unpacklo_epi32(y0, y2);
    __m128i z1 = _mm_unpackhi_epi32(y0, y2);
    __m128i z2 = _mm_unpacklo_epi32(y1, y3);
    __m128i z3 = _mm_unpackhi_epi32(y1, y3);
    _mm_storel_epi64((__m128i *)(p + 0 * stride), z0);
    _mm_storel_epi64((__m128i *)(p + 1 * stride), _mm_srli_si128(z0, 8));
    _mm_storel_epi64((__m128i *)(p + 2 * stride), z1);
    _mm_storel_epi64((__m128i *)(p + 3 * stride), _mm_srli_si128(z1, 8));
    _mm_storel_epi64((__m128i *)(p + 4 * stride), z2);
    _mm_storel_epi64((__m128i *)(p + 5 * stride), _mm_srli_si128(z2, 8));
    _mm_storel_epi64((__m128i *)(p + 6 * stride), z3);
    _mm_storel_epi64((__m128i *)(p + 7 * stride), _mm_srli_si128(z3, 8));

    if (count == 16) {
        __m128i hx0 = _mm_unpackhi_epi8(vp3, vp2);
        __m128i hx1 = _mm_unpackhi_epi8(vp1, vp0);
        __m128i hx2 = _mm_unpackhi_epi8(vq0, vq1);
        __m128i hx3 = _mm_unpackhi_epi8(vq2, vq3);
        __m128i hy0 = _mm_unpacklo_epi16(hx0, hx1);
        __m128i hy1 = _mm_unpackhi_epi16(hx0, hx1);
        __m128i hy2 = _mm_unpacklo_epi16(hx2, hx3);
        __m128i hy3 = _mm_unpackhi_epi16(hx2, hx3);
        __m128i hz0 = _mm_unpacklo_epi32(hy0, hy2);
        __m128i hz1 = _mm_unpackhi_epi32(hy0, hy2);
        __m128i hz2 = _mm_unpacklo_epi32(hy1, hy3);
        __m128i hz3 = _mm_unpackhi_epi32(hy1, hy3);
        _mm_storel_epi64((__m128i *)(p + 8 * stride), hz0);
        _mm_storel_epi64((__m128i *)(p + 9 * stride), _mm_srli_si128(hz0, 8));
        _mm_storel_epi64((__m128i *)(p + 10 * stride), hz1);
        _mm_storel_epi64((__m128i *)(p + 11 * stride), _mm_srli_si128(hz1, 8));
        _mm_storel_epi64((__m128i *)(p + 12 * stride), hz2);
        _mm_storel_epi64((__m128i *)(p + 13 * stride), _mm_srli_si128(hz2, 8));
        _mm_storel_epi64((__m128i *)(p + 14 * stride), hz3);
        _mm_storel_epi64((__m128i *)(p + 15 * stride), _mm_srli_si128(hz3, 8));
    }
}

#endif

void ktv_vp8_lf_mb_normal(
    ktv_bytes_rw plane_y, int64_t y_off, int64_t y_stride,
    ktv_bytes_rw plane_u, ktv_bytes_rw plane_v, int64_t uv_off, int64_t uv_stride,
    int64_t col, int64_t row, int32_t subblocks,
    int32_t edge_lim, int32_t int_lim, int32_t hev) {
    if (!plane_y.data || !plane_u.data || !plane_v.data) return;
    if (!ktv_plane_bounds_ok(plane_y.len, y_off, y_stride, 16, 16)) return;
    if (!ktv_plane_bounds_ok(plane_u.len, uv_off, uv_stride, 8, 8)) return;
    if (!ktv_plane_bounds_ok(plane_v.len, uv_off, uv_stride, 8, 8)) return;
    int64_t y_back = 0, uv_back = 0;
    if (!ktv_mul_i64_ok(4, y_stride, &y_back) || y_off < y_back || y_off < 4) return;
    if (!ktv_mul_i64_ok(4, uv_stride, &uv_back) || uv_off < uv_back || uv_off < 4) return;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2)) {
        if (col > 0) {
            ktv_vp8_lf_vert_avx2(plane_y.data, y_off, y_stride, 16, edge_lim + 2, int_lim, hev, 1);
            ktv_vp8_lf_vert_avx2(plane_u.data, uv_off, uv_stride, 8, edge_lim + 2, int_lim, hev, 1);
            ktv_vp8_lf_vert_avx2(plane_v.data, uv_off, uv_stride, 8, edge_lim + 2, int_lim, hev, 1);
        }
        if (subblocks) {
            ktv_vp8_lf_vert_avx2(plane_y.data, y_off + 4, y_stride, 16, edge_lim, int_lim, hev, 0);
            ktv_vp8_lf_vert_avx2(plane_y.data, y_off + 8, y_stride, 16, edge_lim, int_lim, hev, 0);
            ktv_vp8_lf_vert_avx2(plane_y.data, y_off + 12, y_stride, 16, edge_lim, int_lim, hev, 0);
            ktv_vp8_lf_vert_avx2(plane_u.data, uv_off + 4, uv_stride, 8, edge_lim, int_lim, hev, 0);
            ktv_vp8_lf_vert_avx2(plane_v.data, uv_off + 4, uv_stride, 8, edge_lim, int_lim, hev, 0);
        }
        if (row > 0) {
            ktv_vp8_lf_horiz_avx2(plane_y.data, y_off, y_stride, 16, edge_lim + 2, int_lim, hev, 1);
            ktv_vp8_lf_horiz_avx2(plane_u.data, uv_off, uv_stride, 8, edge_lim + 2, int_lim, hev, 1);
            ktv_vp8_lf_horiz_avx2(plane_v.data, uv_off, uv_stride, 8, edge_lim + 2, int_lim, hev, 1);
        }
        if (subblocks) {
            ktv_vp8_lf_horiz_avx2(plane_y.data, y_off + 4 * y_stride, y_stride, 16, edge_lim, int_lim, hev, 0);
            ktv_vp8_lf_horiz_avx2(plane_y.data, y_off + 8 * y_stride, y_stride, 16, edge_lim, int_lim, hev, 0);
            ktv_vp8_lf_horiz_avx2(plane_y.data, y_off + 12 * y_stride, y_stride, 16, edge_lim, int_lim, hev, 0);
            ktv_vp8_lf_horiz_avx2(plane_u.data, uv_off + 4 * uv_stride, uv_stride, 8, edge_lim, int_lim, hev, 0);
            ktv_vp8_lf_horiz_avx2(plane_v.data, uv_off + 4 * uv_stride, uv_stride, 8, edge_lim, int_lim, hev, 0);
        }
        return;
    }
#endif
    if (col > 0) {
        ktv_vp8_lf_edge_scalar(plane_y.data, y_off, 1, y_stride, 16, edge_lim + 2, int_lim, hev, 1);
        ktv_vp8_lf_edge_scalar(plane_u.data, uv_off, 1, uv_stride, 8, edge_lim + 2, int_lim, hev, 1);
        ktv_vp8_lf_edge_scalar(plane_v.data, uv_off, 1, uv_stride, 8, edge_lim + 2, int_lim, hev, 1);
    }
    if (subblocks) {
        ktv_vp8_lf_edge_scalar(plane_y.data, y_off + 4, 1, y_stride, 16, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_edge_scalar(plane_y.data, y_off + 8, 1, y_stride, 16, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_edge_scalar(plane_y.data, y_off + 12, 1, y_stride, 16, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_edge_scalar(plane_u.data, uv_off + 4, 1, uv_stride, 8, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_edge_scalar(plane_v.data, uv_off + 4, 1, uv_stride, 8, edge_lim, int_lim, hev, 0);
    }
    if (row > 0) {
        ktv_vp8_lf_edge_scalar(plane_y.data, y_off, y_stride, 1, 16, edge_lim + 2, int_lim, hev, 1);
        ktv_vp8_lf_edge_scalar(plane_u.data, uv_off, uv_stride, 1, 8, edge_lim + 2, int_lim, hev, 1);
        ktv_vp8_lf_edge_scalar(plane_v.data, uv_off, uv_stride, 1, 8, edge_lim + 2, int_lim, hev, 1);
    }
    if (subblocks) {
        ktv_vp8_lf_edge_scalar(plane_y.data, y_off + 4 * y_stride, y_stride, 1, 16, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_edge_scalar(plane_y.data, y_off + 8 * y_stride, y_stride, 1, 16, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_edge_scalar(plane_y.data, y_off + 12 * y_stride, y_stride, 1, 16, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_edge_scalar(plane_u.data, uv_off + 4 * uv_stride, uv_stride, 1, 8, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_edge_scalar(plane_v.data, uv_off + 4 * uv_stride, uv_stride, 1, 8, edge_lim, int_lim, hev, 0);
    }
}

void ktv_vp8_lf_mb_simple(
    ktv_bytes_rw plane_y, int64_t y_off, int64_t y_stride,
    int64_t col, int64_t row, int32_t subblocks, int32_t edge_lim, int32_t int_lim) {
    if (!plane_y.data || !ktv_plane_bounds_ok(plane_y.len, y_off, y_stride, 16, 16)) return;
    int64_t y_back = 0;
    if (!ktv_mul_i64_ok(2, y_stride, &y_back) || y_off < y_back || y_off < 2) return;
    int32_t mb_lim = (edge_lim + 2) * 2 + int_lim;
    int32_t b_lim = edge_lim * 2 + int_lim;
    if (col > 0) ktv_vp8_lf_simple_scalar(plane_y.data, y_off, 1, y_stride, mb_lim);
    if (subblocks) {
        ktv_vp8_lf_simple_scalar(plane_y.data, y_off + 4, 1, y_stride, b_lim);
        ktv_vp8_lf_simple_scalar(plane_y.data, y_off + 8, 1, y_stride, b_lim);
        ktv_vp8_lf_simple_scalar(plane_y.data, y_off + 12, 1, y_stride, b_lim);
    }
    if (row > 0) ktv_vp8_lf_simple_scalar(plane_y.data, y_off, y_stride, 1, mb_lim);
    if (subblocks) {
        ktv_vp8_lf_simple_scalar(plane_y.data, y_off + 4 * y_stride, y_stride, 1, b_lim);
        ktv_vp8_lf_simple_scalar(plane_y.data, y_off + 8 * y_stride, y_stride, 1, b_lim);
        ktv_vp8_lf_simple_scalar(plane_y.data, y_off + 12 * y_stride, y_stride, 1, b_lim);
    }
}

void ktv_vp8_predict_nxn(ktv_bytes_rw plane, int64_t off, int64_t stride, int64_t n, int32_t mode) {
    if (!plane.data || (n != 8 && n != 16) || mode < 0 || mode > 3) return;
    if (!ktv_plane_bounds_ok(plane.len, off, stride, n, n)) return;
    int64_t tl_need = 0;
    if (!ktv_add_i64_ok(stride, 1, &tl_need) || off < tl_need) return;
    uint8_t *p = plane.data + off;
    if (mode == 0) { // DC
        int32_t sum = 0;
        for (int64_t i = 0; i < n; i++) sum += p[i * stride - 1] + p[-stride + i];
        uint8_t dc = (uint8_t)(n == 16 ? ((sum + 16) >> 5) : ((sum + 8) >> 4));
        for (int64_t r = 0; r < n; r++) memset(p + r * stride, dc, (size_t)n);
    } else if (mode == 1) { // V
        for (int64_t r = 0; r < n; r++) memcpy(p + r * stride, p - stride, (size_t)n);
    } else if (mode == 2) { // H
        for (int64_t r = 0; r < n; r++) memset(p + r * stride, p[r * stride - 1], (size_t)n);
    } else if (mode == 3) { // TM
        int32_t tl = p[-stride - 1];
        for (int64_t r = 0; r < n; r++) {
            int32_t l_tl = (int32_t)p[r * stride - 1] - tl;
            uint8_t *rp = p + r * stride;
            const uint8_t *abv = p - stride;
            for (int64_t c = 0; c < n; c++) rp[c] = ktv_clamp_u8((int32_t)abv[c] + l_tl);
        }
    }
}

// ============================================================================
// VP9 Kernels (8-tap u16 MC, Transforms 4..32, Loopfilter u16, Intra u16)
// ============================================================================

static const int16_t KTV_VP9_SUBPEL_FILTERS[4][16][8] = {
    {
        { 0, 0, 0, 128, 0, 0, 0, 0 }, { 0, 1, -5, 126, 8, -3, 1, 0 },
        { -1, 3, -10, 122, 18, -6, 2, 0 }, { -1, 4, -13, 118, 27, -9, 3, -1 },
        { -1, 4, -16, 112, 37, -11, 4, -1 }, { -1, 5, -18, 105, 48, -14, 4, -1 },
        { -1, 5, -19, 97, 58, -16, 5, -1 }, { -1, 6, -19, 88, 68, -18, 5, -1 },
        { -1, 6, -19, 78, 78, -19, 6, -1 }, { -1, 5, -18, 68, 88, -19, 6, -1 },
        { -1, 5, -16, 58, 97, -19, 5, -1 }, { -1, 4, -14, 48, 105, -18, 5, -1 },
        { -1, 4, -11, 37, 112, -16, 4, -1 }, { -1, 3, -9, 27, 118, -13, 4, -1 },
        { 0, 2, -6, 18, 122, -10, 3, -1 }, { 0, 1, -3, 8, 126, -5, 1, 0 },
    },
    {
        { 0, 0, 0, 128, 0, 0, 0, 0 }, { -3, -1, 32, 64, 38, 1, -3, 0 },
        { -2, -2, 29, 63, 41, 2, -3, 0 }, { -2, -2, 26, 63, 43, 4, -4, 0 },
        { -2, -3, 24, 62, 46, 5, -4, 0 }, { -2, -3, 21, 60, 49, 7, -4, 0 },
        { -1, -4, 18, 59, 51, 9, -4, 0 }, { -1, -4, 16, 57, 53, 12, -4, -1 },
        { -1, -4, 14, 55, 55, 14, -4, -1 }, { -1, -4, 12, 53, 57, 16, -4, -1 },
        { 0, -4, 9, 51, 59, 18, -4, -1 }, { 0, -4, 7, 49, 60, 21, -3, -2 },
        { 0, -4, 5, 46, 62, 24, -3, -2 }, { 0, -4, 4, 43, 63, 26, -2, -2 },
        { 0, -3, 2, 41, 63, 29, -2, -2 }, { 0, -3, 1, 38, 64, 32, -1, -3 },
    },
    {
        { 0, 0, 0, 128, 0, 0, 0, 0 }, { -1, 3, -7, 127, 8, -3, 1, 0 },
        { -2, 5, -13, 125, 17, -6, 3, -1 }, { -3, 7, -17, 121, 27, -10, 5, -2 },
        { -4, 9, -20, 115, 37, -13, 6, -2 }, { -4, 10, -23, 108, 48, -16, 8, -3 },
        { -4, 10, -24, 100, 59, -19, 9, -3 }, { -4, 11, -24, 90, 70, -21, 10, -4 },
        { -4, 11, -23, 80, 80, -23, 11, -4 }, { -4, 10, -21, 70, 90, -24, 11, -4 },
        { -3, 9, -19, 59, 100, -24, 10, -4 }, { -3, 8, -16, 48, 108, -23, 10, -4 },
        { -2, 6, -13, 37, 115, -20, 9, -4 }, { -2, 5, -10, 27, 121, -17, 7, -3 },
        { -1, 3, -6, 17, 125, -13, 5, -2 }, { 0, 1, -3, 8, 127, -7, 3, -1 },
    },
    {
        { 0, 0, 0, 128, 0, 0, 0, 0 }, { 0, 0, 0, 120, 8, 0, 0, 0 },
        { 0, 0, 0, 112, 16, 0, 0, 0 }, { 0, 0, 0, 104, 24, 0, 0, 0 },
        { 0, 0, 0, 96, 32, 0, 0, 0 }, { 0, 0, 0, 88, 40, 0, 0, 0 },
        { 0, 0, 0, 80, 48, 0, 0, 0 }, { 0, 0, 0, 72, 56, 0, 0, 0 },
        { 0, 0, 0, 64, 64, 0, 0, 0 }, { 0, 0, 0, 56, 72, 0, 0, 0 },
        { 0, 0, 0, 48, 80, 0, 0, 0 }, { 0, 0, 0, 40, 88, 0, 0, 0 },
        { 0, 0, 0, 32, 96, 0, 0, 0 }, { 0, 0, 0, 24, 104, 0, 0, 0 },
        { 0, 0, 0, 16, 112, 0, 0, 0 }, { 0, 0, 0, 8, 120, 0, 0, 0 },
    },
};

static inline uint16_t ktv_vp9_clamp_bd(int32_t v, int32_t max_v) {
    if (v < 0) return 0;
    if (v > max_v) return (uint16_t)max_v;
    return (uint16_t)v;
}

static void ktv_vp9_copy_avg_scalar(
    const uint16_t *src, int64_t sstride, uint16_t *dst, int64_t dstride, int64_t w, int64_t h, int32_t avg) {
    if (!avg) {
        for (int64_t y = 0; y < h; y++) memcpy(dst + y * dstride, src + y * sstride, (size_t)w * 2);
        return;
    }
    for (int64_t y = 0; y < h; y++) {
        uint16_t *d = dst + y * dstride;
        const uint16_t *s = src + y * sstride;
        for (int64_t x = 0; x < w; x++) d[x] = (uint16_t)(((int32_t)d[x] + (int32_t)s[x] + 1) >> 1);
    }
}

static void ktv_vp9_convolve_h_scalar(
    const uint16_t *src, int64_t sstride, uint16_t *dst, int64_t dstride,
    int64_t w, int64_t h, const int16_t *f, int32_t avg, int32_t max_v) {
    const int32_t f0 = f[0], f1 = f[1], f2 = f[2], f3 = f[3], f4 = f[4], f5 = f[5], f6 = f[6], f7 = f[7];
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *s = src + y * sstride;
        uint16_t *d = dst + y * dstride;
        for (int64_t x = 0; x < w; x++) {
            int32_t sum = s[x - 3] * f0 + s[x - 2] * f1 + s[x - 1] * f2 + s[x] * f3 +
                          s[x + 1] * f4 + s[x + 2] * f5 + s[x + 3] * f6 + s[x + 4] * f7 + 64;
            uint16_t v = ktv_vp9_clamp_bd(ktv_sra32(sum, 7), max_v);
            d[x] = avg ? (uint16_t)(((int32_t)d[x] + (int32_t)v + 1) >> 1) : v;
        }
    }
}

static void ktv_vp9_convolve_v_scalar(
    const uint16_t *src, int64_t sstride, uint16_t *dst, int64_t dstride,
    int64_t w, int64_t h, const int16_t *f, int32_t avg, int32_t max_v) {
    const int32_t f0 = f[0], f1 = f[1], f2 = f[2], f3 = f[3], f4 = f[4], f5 = f[5], f6 = f[6], f7 = f[7];
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *s = src + y * sstride;
        uint16_t *d = dst + y * dstride;
        for (int64_t x = 0; x < w; x++) {
            int32_t sum = s[x - s3] * f0 + s[x - s2] * f1 + s[x - sstride] * f2 + s[x] * f3 +
                          s[x + sstride] * f4 + s[x + s2] * f5 + s[x + s3] * f6 + s[x + s4] * f7 + 64;
            uint16_t v = ktv_vp9_clamp_bd(ktv_sra32(sum, 7), max_v);
            d[x] = avg ? (uint16_t)(((int32_t)d[x] + (int32_t)v + 1) >> 1) : v;
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)

KTV_TARGET_AVX2
static void ktv_vp9_copy_avg_avx2(
    const uint16_t *src, int64_t sstride, uint16_t *dst, int64_t dstride, int64_t w, int64_t h, int32_t avg) {
    if (!avg) {
        for (int64_t y = 0; y < h; y++) {
            const uint16_t *s = src + y * sstride;
            uint16_t *d = dst + y * dstride;
            if (w >= 16) {
                for (int64_t x = 0; x < w; x += 16) {
                    _mm256_storeu_si256((__m256i *)(d + x), _mm256_loadu_si256((const __m256i *)(s + x)));
                }
            } else if (w == 8) {
                _mm_storeu_si128((__m128i *)d, _mm_loadu_si128((const __m128i *)s));
            } else {
                _mm_storel_epi64((__m128i *)d, _mm_loadl_epi64((const __m128i *)s));
            }
        }
        return;
    }
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *s = src + y * sstride;
        uint16_t *d = dst + y * dstride;
        if (w >= 16) {
            for (int64_t x = 0; x < w; x += 16) {
                __m256i sv = _mm256_loadu_si256((const __m256i *)(s + x));
                __m256i dv = _mm256_loadu_si256((const __m256i *)(d + x));
                _mm256_storeu_si256((__m256i *)(d + x), _mm256_avg_epu16(dv, sv));
            }
        } else if (w == 8) {
            __m128i sv = _mm_loadu_si128((const __m128i *)s);
            __m128i dv = _mm_loadu_si128((const __m128i *)d);
            _mm_storeu_si128((__m128i *)d, _mm_avg_epu16(dv, sv));
        } else {
            __m128i sv = _mm_loadl_epi64((const __m128i *)s);
            __m128i dv = _mm_loadl_epi64((const __m128i *)d);
            _mm_storel_epi64((__m128i *)d, _mm_avg_epu16(dv, sv));
        }
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_h_avx2(
    const uint16_t *src, int64_t sstride, uint16_t *dst, int64_t dstride,
    int64_t w, int64_t h, const int16_t *f, int32_t avg, int32_t max_v) {
    const __m256i k01 = _mm256_set1_epi32(ktv_pack_i16x2(f[0], f[1]));
    const __m256i k23 = _mm256_set1_epi32(ktv_pack_i16x2(f[2], f[3]));
    const __m256i k45 = _mm256_set1_epi32(ktv_pack_i16x2(f[4], f[5]));
    const __m256i k67 = _mm256_set1_epi32(ktv_pack_i16x2(f[6], f[7]));
    const __m256i rnd = _mm256_set1_epi32(64);
    const __m256i vmax = _mm256_set1_epi16((int16_t)max_v);

    if (w >= 16) {
        const int32_t is_bilin = (f[0] == 0 && f[1] == 0 && f[2] == 0 && f[5] == 0 && f[6] == 0 && f[7] == 0);
        for (int64_t y = 0; y < h; y++) {
            const uint16_t *s = src + y * sstride - 3;
            uint16_t *d = dst + y * dstride;
            for (int64_t x = 0; x < w; x += 16) {
                const uint16_t *p = s + x;
                __m256i even, odd;
                if (is_bilin) {
                    even = _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 2)), k23);
                    even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 4)), k45));
                    odd = _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 3)), k23);
                    odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 5)), k45));
                } else {
                    even = _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 0)), k01);
                    even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 2)), k23));
                    even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 4)), k45));
                    even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 6)), k67));
                    odd = _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 1)), k01);
                    odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 3)), k23));
                    odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 5)), k45));
                    odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_loadu_si256((const __m256i *)(p + 7)), k67));
                }
                even = _mm256_srai_epi32(_mm256_add_epi32(even, rnd), 7);
                odd = _mm256_srai_epi32(_mm256_add_epi32(odd, rnd), 7);
                __m256i lo = _mm256_unpacklo_epi32(even, odd);
                __m256i hi = _mm256_unpackhi_epi32(even, odd);
                __m256i res = _mm256_min_epu16(_mm256_packus_epi32(lo, hi), vmax);
                if (avg) {
                    res = _mm256_avg_epu16(_mm256_loadu_si256((const __m256i *)(d + x)), res);
                }
                _mm256_storeu_si256((__m256i *)(d + x), res);
            }
        }
        return;
    }

    int64_t y = 0;
    if (w == 8) {
        const int32_t is_bilin = (f[0] == 0 && f[1] == 0 && f[2] == 0 && f[5] == 0 && f[6] == 0 && f[7] == 0);
        for (; y + 1 < h; y += 2) {
            const uint16_t *p0 = src + y * sstride - 3;
            const uint16_t *p1 = p0 + sstride;
            uint16_t *d0 = dst + y * dstride;
            uint16_t *d1 = d0 + dstride;
            __m256i even, odd;
            if (is_bilin) {
                even = _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 2)), _mm_loadu_si128((const __m128i *)(p0 + 2))), k23);
                even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 4)), _mm_loadu_si128((const __m128i *)(p0 + 4))), k45));
                odd = _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 3)), _mm_loadu_si128((const __m128i *)(p0 + 3))), k23);
                odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 5)), _mm_loadu_si128((const __m128i *)(p0 + 5))), k45));
            } else {
                even = _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 0)), _mm_loadu_si128((const __m128i *)(p0 + 0))), k01);
                even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 2)), _mm_loadu_si128((const __m128i *)(p0 + 2))), k23));
                even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 4)), _mm_loadu_si128((const __m128i *)(p0 + 4))), k45));
                even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 6)), _mm_loadu_si128((const __m128i *)(p0 + 6))), k67));
                odd = _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 1)), _mm_loadu_si128((const __m128i *)(p0 + 1))), k01);
                odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 3)), _mm_loadu_si128((const __m128i *)(p0 + 3))), k23));
                odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 5)), _mm_loadu_si128((const __m128i *)(p0 + 5))), k45));
                odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 7)), _mm_loadu_si128((const __m128i *)(p0 + 7))), k67));
            }
            even = _mm256_srai_epi32(_mm256_add_epi32(even, rnd), 7);
            odd = _mm256_srai_epi32(_mm256_add_epi32(odd, rnd), 7);
            __m256i res = _mm256_min_epu16(_mm256_packus_epi32(_mm256_unpacklo_epi32(even, odd), _mm256_unpackhi_epi32(even, odd)), vmax);
            if (avg) {
                res = _mm256_avg_epu16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)d1), _mm_loadu_si128((const __m128i *)d0)), res);
            }
            _mm_storeu_si128((__m128i *)d0, _mm256_castsi256_si128(res));
            _mm_storeu_si128((__m128i *)d1, _mm256_extracti128_si256(res, 1));
        }
    }

    const __m128i k01_128 = _mm256_castsi256_si128(k01);
    const __m128i k23_128 = _mm256_castsi256_si128(k23);
    const __m128i k45_128 = _mm256_castsi256_si128(k45);
    const __m128i k67_128 = _mm256_castsi256_si128(k67);
    const __m128i rnd_128 = _mm256_castsi256_si128(rnd);
    const __m128i vmax_128 = _mm256_castsi256_si128(vmax);
    for (; y < h; y++) {
        const uint16_t *p = src + y * sstride;
        uint16_t *d = dst + y * dstride;
        __m128i a = _mm_loadu_si128((const __m128i *)(p - 3));
        __m128i b = _mm_loadu_si128((const __m128i *)(p + 5));
        __m128i r0 = a;
        __m128i r1 = _mm_alignr_epi8(b, a, 2);
        __m128i r2 = _mm_alignr_epi8(b, a, 4);
        __m128i r3 = _mm_alignr_epi8(b, a, 6);
        __m128i r4 = _mm_alignr_epi8(b, a, 8);
        __m128i r5 = _mm_alignr_epi8(b, a, 10);
        __m128i r6 = _mm_alignr_epi8(b, a, 12);
        __m128i r7 = _mm_alignr_epi8(b, a, 14);

        __m128i lo = _mm_madd_epi16(_mm_unpacklo_epi16(r0, r1), k01_128);
        __m128i hi = _mm_madd_epi16(_mm_unpackhi_epi16(r0, r1), k01_128);
        lo = _mm_add_epi32(lo, _mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), k23_128));
        hi = _mm_add_epi32(hi, _mm_madd_epi16(_mm_unpackhi_epi16(r2, r3), k23_128));
        lo = _mm_add_epi32(lo, _mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), k45_128));
        hi = _mm_add_epi32(hi, _mm_madd_epi16(_mm_unpackhi_epi16(r4, r5), k45_128));
        lo = _mm_add_epi32(lo, _mm_madd_epi16(_mm_unpacklo_epi16(r6, r7), k67_128));
        hi = _mm_add_epi32(hi, _mm_madd_epi16(_mm_unpackhi_epi16(r6, r7), k67_128));

        lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd_128), 7);
        hi = _mm_srai_epi32(_mm_add_epi32(hi, rnd_128), 7);
        __m128i res = _mm_min_epu16(_mm_packus_epi32(lo, hi), vmax_128);
        if (w == 8) {
            if (avg) res = _mm_avg_epu16(_mm_loadu_si128((const __m128i *)d), res);
            _mm_storeu_si128((__m128i *)d, res);
        } else {
            if (avg) res = _mm_avg_epu16(_mm_loadl_epi64((const __m128i *)d), res);
            _mm_storel_epi64((__m128i *)d, res);
        }
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_v_avx2(
    const uint16_t *src, int64_t sstride, uint16_t *dst, int64_t dstride,
    int64_t w, int64_t h, const int16_t *f, int32_t avg, int32_t max_v) {
    const __m256i k01 = _mm256_set1_epi32(ktv_pack_i16x2(f[0], f[1]));
    const __m256i k23 = _mm256_set1_epi32(ktv_pack_i16x2(f[2], f[3]));
    const __m256i k45 = _mm256_set1_epi32(ktv_pack_i16x2(f[4], f[5]));
    const __m256i k67 = _mm256_set1_epi32(ktv_pack_i16x2(f[6], f[7]));
    const __m256i rnd = _mm256_set1_epi32(64);
    const __m256i vmax = _mm256_set1_epi16((int16_t)max_v);
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;

    if (w >= 16) {
        if (h >= 8 && (h & 1) == 0) {
            _Alignas(32) const __m256i kv[4] = { k01, k23, k45, k67 };
            for (int64_t x = 0; x < w; x += 16) {
                for (int64_t parity = 0; parity < 2; parity++) {
                    const uint16_t *p = src + x + (parity - 3) * sstride;
                    uint16_t *d = dst + x + parity * dstride;
                    __m256i r0 = _mm256_loadu_si256((const __m256i *)p);
                    __m256i r1 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                    __m256i pl = _mm256_unpacklo_epi16(r0, r1), ph = _mm256_unpackhi_epi16(r0, r1);
                    __m256i a0l = _mm256_madd_epi16(pl, kv[0]), a0h = _mm256_madd_epi16(ph, kv[0]);
                    p += s2;
                    r0 = _mm256_loadu_si256((const __m256i *)p);
                    r1 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                    pl = _mm256_unpacklo_epi16(r0, r1); ph = _mm256_unpackhi_epi16(r0, r1);
                    a0l = _mm256_add_epi32(a0l, _mm256_madd_epi16(pl, kv[1]));
                    a0h = _mm256_add_epi32(a0h, _mm256_madd_epi16(ph, kv[1]));
                    __m256i a1l = _mm256_madd_epi16(pl, kv[0]), a1h = _mm256_madd_epi16(ph, kv[0]);
                    p += s2;
                    r0 = _mm256_loadu_si256((const __m256i *)p);
                    r1 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                    pl = _mm256_unpacklo_epi16(r0, r1); ph = _mm256_unpackhi_epi16(r0, r1);
                    a0l = _mm256_add_epi32(a0l, _mm256_madd_epi16(pl, kv[2]));
                    a0h = _mm256_add_epi32(a0h, _mm256_madd_epi16(ph, kv[2]));
                    a1l = _mm256_add_epi32(a1l, _mm256_madd_epi16(pl, kv[1]));
                    a1h = _mm256_add_epi32(a1h, _mm256_madd_epi16(ph, kv[1]));
                    __m256i a2l = _mm256_madd_epi16(pl, kv[0]), a2h = _mm256_madd_epi16(ph, kv[0]);
                    p += s2;
                    const int64_t d2 = dstride * 2;
                    for (int64_t y = parity; y < h; y += 2, p += s2, d += d2) {
                        r0 = _mm256_loadu_si256((const __m256i *)p);
                        r1 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                        pl = _mm256_unpacklo_epi16(r0, r1); ph = _mm256_unpackhi_epi16(r0, r1);
                        __m256i ol = _mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(a0l, _mm256_madd_epi16(pl, kv[3])), rnd), 7);
                        __m256i oh = _mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(a0h, _mm256_madd_epi16(ph, kv[3])), rnd), 7);
                        __m256i res = _mm256_min_epu16(_mm256_packus_epi32(ol, oh), vmax);
                        if (avg) res = _mm256_avg_epu16(_mm256_loadu_si256((const __m256i *)d), res);
                        _mm256_storeu_si256((__m256i *)d, res);
                        a0l = _mm256_add_epi32(a1l, _mm256_madd_epi16(pl, kv[2]));
                        a0h = _mm256_add_epi32(a1h, _mm256_madd_epi16(ph, kv[2]));
                        a1l = _mm256_add_epi32(a2l, _mm256_madd_epi16(pl, kv[1]));
                        a1h = _mm256_add_epi32(a2h, _mm256_madd_epi16(ph, kv[1]));
                        a2l = _mm256_madd_epi16(pl, kv[0]);
                        a2h = _mm256_madd_epi16(ph, kv[0]);
                    }
                }
            }
            return;
        }
        for (int64_t x = 0; x < w; x += 16) {
            const uint16_t *p = src + x;
            __m256i r0 = _mm256_loadu_si256((const __m256i *)(p - s3));
            __m256i r1 = _mm256_loadu_si256((const __m256i *)(p - s2));
            __m256i r2 = _mm256_loadu_si256((const __m256i *)(p - sstride));
            __m256i r3 = _mm256_loadu_si256((const __m256i *)(p));
            __m256i r4 = _mm256_loadu_si256((const __m256i *)(p + sstride));
            __m256i r5 = _mm256_loadu_si256((const __m256i *)(p + s2));
            __m256i r6 = _mm256_loadu_si256((const __m256i *)(p + s3));
            const uint16_t *p7 = p + s4;
            uint16_t *d = dst + x;
            for (int64_t y = 0; y < h; y++, p7 += sstride, d += dstride) {
                __m256i r7 = _mm256_loadu_si256((const __m256i *)p7);
                __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(r0, r1), k01);
                __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(r0, r1), k01);
                lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(r2, r3), k23));
                hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(r2, r3), k23));
                lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(r4, r5), k45));
                hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(r4, r5), k45));
                lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(r6, r7), k67));
                hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(r6, r7), k67));
                lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
                hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
                __m256i res = _mm256_min_epu16(_mm256_packus_epi32(lo, hi), vmax);
                if (avg) res = _mm256_avg_epu16(_mm256_loadu_si256((const __m256i *)d), res);
                _mm256_storeu_si256((__m256i *)d, res);
                r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
            }
        }
        return;
    }

    __m128i r0 = _mm_loadu_si128((const __m128i *)(src - s3));
    __m128i r1 = _mm_loadu_si128((const __m128i *)(src - s2));
    __m128i r2 = _mm_loadu_si128((const __m128i *)(src - sstride));
    __m128i r3 = _mm_loadu_si128((const __m128i *)(src));
    __m128i r4 = _mm_loadu_si128((const __m128i *)(src + sstride));
    __m128i r5 = _mm_loadu_si128((const __m128i *)(src + s2));
    __m128i r6 = _mm_loadu_si128((const __m128i *)(src + s3));
        int64_t y = 0;
        if (w == 8) {
            _Alignas(32) const __m256i kv[4] = { k01, k23, k45, k67 };
            if (h >= 2) {
                __m128i r7 = _mm_loadu_si128((const __m128i *)(src + s4));
                __m128i r8 = _mm_loadu_si128((const __m128i *)(src + s4 + sstride));
                __m256i u0 = _mm256_set_m128i(r1, r0), u1 = _mm256_set_m128i(r2, r1);
                __m256i u2 = _mm256_set_m128i(r3, r2), u3 = _mm256_set_m128i(r4, r3);
                __m256i u4 = _mm256_set_m128i(r5, r4), u5 = _mm256_set_m128i(r6, r5);
                __m256i p0l = _mm256_unpacklo_epi16(u0, u1), p0h = _mm256_unpackhi_epi16(u0, u1);
                __m256i p1l = _mm256_unpacklo_epi16(u2, u3), p1h = _mm256_unpackhi_epi16(u2, u3);
                __m256i p2l = _mm256_unpacklo_epi16(u4, u5), p2h = _mm256_unpackhi_epi16(u4, u5);
                __m128i prev = r6;
                for (; y + 1 < h; y += 2) {
                    uint16_t *d0 = dst + y * dstride;
                    uint16_t *d1 = d0 + dstride;
                    if (y > 0) {
                        r7 = _mm_loadu_si128((const __m128i *)(src + y * sstride + s4));
                        r8 = _mm_loadu_si128((const __m128i *)(src + (y + 1) * sstride + s4));
                    }
                    __m256i u6 = _mm256_set_m128i(r7, prev), u7 = _mm256_set_m128i(r8, r7);
                    __m256i p3l = _mm256_unpacklo_epi16(u6, u7), p3h = _mm256_unpackhi_epi16(u6, u7);
                    __m256i lo = _mm256_madd_epi16(p0l, kv[0]);
                    __m256i hi = _mm256_madd_epi16(p0h, kv[0]);
                    lo = _mm256_add_epi32(lo, _mm256_madd_epi16(p1l, kv[1]));
                    hi = _mm256_add_epi32(hi, _mm256_madd_epi16(p1h, kv[1]));
                    lo = _mm256_add_epi32(lo, _mm256_madd_epi16(p2l, kv[2]));
                    hi = _mm256_add_epi32(hi, _mm256_madd_epi16(p2h, kv[2]));
                    lo = _mm256_add_epi32(lo, _mm256_madd_epi16(p3l, kv[3]));
                    hi = _mm256_add_epi32(hi, _mm256_madd_epi16(p3h, kv[3]));
                    lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
                    hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
                    __m256i res = _mm256_min_epu16(_mm256_packus_epi32(lo, hi), vmax);
                    if (avg) {
                        __m256i pv = _mm256_set_m128i(
                            _mm_loadu_si128((const __m128i *)d1),
                            _mm_loadu_si128((const __m128i *)d0));
                        res = _mm256_avg_epu16(pv, res);
                    }
                    _mm_storeu_si128((__m128i *)d0, _mm256_castsi256_si128(res));
                    _mm_storeu_si128((__m128i *)d1, _mm256_extracti128_si256(res, 1));
                    p0l = p1l; p0h = p1h;
                    p1l = p2l; p1h = p2h;
                    p2l = p3l; p2h = p3h;
                    prev = r8;
                }
                if (y < h) {
                    const uint16_t *t = src + y * sstride;
                    r0 = _mm_loadu_si128((const __m128i *)(t - s3));
                    r1 = _mm_loadu_si128((const __m128i *)(t - s2));
                    r2 = _mm_loadu_si128((const __m128i *)(t - sstride));
                    r3 = _mm_loadu_si128((const __m128i *)t);
                    r4 = _mm_loadu_si128((const __m128i *)(t + sstride));
                    r5 = _mm_loadu_si128((const __m128i *)(t + s2));
                    r6 = _mm_loadu_si128((const __m128i *)(t + s3));
                }
            }
        }
    const __m128i k01_128 = _mm256_castsi256_si128(k01);
    const __m128i k23_128 = _mm256_castsi256_si128(k23);
    const __m128i k45_128 = _mm256_castsi256_si128(k45);
    const __m128i k67_128 = _mm256_castsi256_si128(k67);
    const __m128i rnd_128 = _mm256_castsi256_si128(rnd);
    const __m128i vmax_128 = _mm256_castsi256_si128(vmax);
    for (; y < h; y++) {
        uint16_t *d = dst + y * dstride;
        __m128i r7 = _mm_loadu_si128((const __m128i *)(src + y * sstride + s4));

        __m128i lo = _mm_madd_epi16(_mm_unpacklo_epi16(r0, r1), k01_128);
        __m128i hi = _mm_madd_epi16(_mm_unpackhi_epi16(r0, r1), k01_128);
        lo = _mm_add_epi32(lo, _mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), k23_128));
        hi = _mm_add_epi32(hi, _mm_madd_epi16(_mm_unpackhi_epi16(r2, r3), k23_128));
        lo = _mm_add_epi32(lo, _mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), k45_128));
        hi = _mm_add_epi32(hi, _mm_madd_epi16(_mm_unpackhi_epi16(r4, r5), k45_128));
        lo = _mm_add_epi32(lo, _mm_madd_epi16(_mm_unpacklo_epi16(r6, r7), k67_128));
        hi = _mm_add_epi32(hi, _mm_madd_epi16(_mm_unpackhi_epi16(r6, r7), k67_128));

        lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd_128), 7);
        hi = _mm_srai_epi32(_mm_add_epi32(hi, rnd_128), 7);
        __m128i res = _mm_min_epu16(_mm_packus_epi32(lo, hi), vmax_128);
        if (w == 8) {
            if (avg) res = _mm_avg_epu16(_mm_loadu_si128((const __m128i *)d), res);
            _mm_storeu_si128((__m128i *)d, res);
        } else {
            if (avg) res = _mm_avg_epu16(_mm_loadl_epi64((const __m128i *)d), res);
            _mm_storel_epi64((__m128i *)d, res);
        }
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
    }
}

#endif

static KTV_NOINLINE void ktv_vp9_predict_unscaled_2d_u16(
    const uint16_t *src_ptr, int64_t sstride, uint16_t *dst_ptr, int64_t dst_stride,
    const int16_t *fx, const int16_t *fy, int64_t w, int64_t h, int32_t avg, int32_t max_v,
    int32_t use_avx2, int32_t aligned_w) {
    uint16_t tmp[72 * 64];
    const int64_t ts = (w <= 8) ? 8 : ((w <= 16) ? 16 : w);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && aligned_w) {
        ktv_vp9_convolve_h_avx2(src_ptr - 3 * sstride, sstride, tmp, ts, w, h + 7, fx, 0, max_v);
        ktv_vp9_convolve_v_avx2(tmp + 3 * ts, ts, dst_ptr, dst_stride, w, h, fy, avg, max_v);
        return;
    }
#endif
    (void)use_avx2;
    (void)aligned_w;
    ktv_vp9_convolve_h_scalar(src_ptr - 3 * sstride, sstride, tmp, ts, w, h + 7, fx, 0, max_v);
    ktv_vp9_convolve_v_scalar(tmp + 3 * ts, ts, dst_ptr, dst_stride, w, h, fy, avg, max_v);
}

static inline void ktv_vp9_predict_unscaled_inner_u16(
    const uint16_t *src_ptr, int64_t sstride, uint16_t *dst_ptr, int64_t dst_stride,
    int32_t flt, int32_t subpel_x, int32_t subpel_y, int64_t w, int64_t h, int32_t avg, int32_t bd,
    int32_t use_avx2) {
    const int32_t max_v = (1 << bd) - 1;
    const int32_t aligned_w = (w == 4 || w == 8 || w == 16 || w == 32 || w == 64);

    if (subpel_x == 0 && subpel_y == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2 && aligned_w) { ktv_vp9_copy_avg_avx2(src_ptr, sstride, dst_ptr, dst_stride, w, h, avg); return; }
#endif
        ktv_vp9_copy_avg_scalar(src_ptr, sstride, dst_ptr, dst_stride, w, h, avg);
        return;
    }

    const int16_t *fx = KTV_VP9_SUBPEL_FILTERS[flt & 3][subpel_x & 15];
    const int16_t *fy = KTV_VP9_SUBPEL_FILTERS[flt & 3][subpel_y & 15];

    if (subpel_y == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2 && aligned_w) { ktv_vp9_convolve_h_avx2(src_ptr, sstride, dst_ptr, dst_stride, w, h, fx, avg, max_v); return; }
#endif
        ktv_vp9_convolve_h_scalar(src_ptr, sstride, dst_ptr, dst_stride, w, h, fx, avg, max_v);
        return;
    }
    if (subpel_x == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2 && aligned_w) { ktv_vp9_convolve_v_avx2(src_ptr, sstride, dst_ptr, dst_stride, w, h, fy, avg, max_v); return; }
#endif
        ktv_vp9_convolve_v_scalar(src_ptr, sstride, dst_ptr, dst_stride, w, h, fy, avg, max_v);
        return;
    }

    ktv_vp9_predict_unscaled_2d_u16(src_ptr, sstride, dst_ptr, dst_stride, fx, fy, w, h, avg, max_v, use_avx2, aligned_w);
}

static inline void ktv_vp9_fill_border_row_u16(
    uint16_t *erow, int64_t ew, const uint16_t *rrow, int64_t ref_w, int64_t x0,
    int64_t lfill, int64_t mid, int64_t cx_lo) {
    if (lfill > 0) {
        uint16_t lv = rrow[0];
        for (int64_t c = 0; c < lfill; c++) erow[c] = lv;
    }
    if (mid > 0) {
        memcpy(erow + lfill, rrow + cx_lo, (size_t)mid * sizeof(uint16_t));
    }
    int64_t rf = lfill + mid;
    if (rf < ew) {
        uint16_t rv = rrow[ref_w - 1];
        for (int64_t c = rf; c < ew; c++) erow[c] = rv;
    }
    (void)x0;
}

static inline void ktv_vp9_calc_border_span(
    int64_t x0, int64_t ew, int64_t ref_w, int64_t *lfill, int64_t *cx_lo, int64_t *mid) {
    int64_t x_hi = x0 + ew;
    int64_t lf = (x0 < 0) ? ((x_hi < 0) ? ew : -x0) : 0;
    int64_t lo = (x0 > 0) ? x0 : 0;
    int64_t hi = (x_hi < ref_w) ? x_hi : ref_w;
    *lfill = lf;
    *cx_lo = lo;
    *mid = (hi > lo) ? (hi - lo) : 0;
}

static KTV_NOINLINE void ktv_vp9_predict_unscaled_border_u16(
    const uint16_t *ref_ptr, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    uint16_t *dst_ptr, int64_t dst_stride, int64_t px0, int64_t py0,
    int32_t flt, int32_t subpel_x, int32_t subpel_y, int64_t w, int64_t h, int32_t avg, int32_t bd,
    int32_t use_avx2) {
    if (w <= 0 || h <= 0 || w > 64 || h > 64 || ref_w <= 0 || ref_h <= 0) return;
    if (subpel_x == 0 && subpel_y == 0 &&
        ref_w <= (1 << 30) && ref_h <= (1 << 30) &&
        px0 >= -1024 && px0 <= ref_w + 1024 && py0 >= -1024 && py0 <= ref_h + 1024) {
        int64_t lfill = 0, cx_lo = 0, mid = 0;
        ktv_vp9_calc_border_span(px0, w, ref_w, &lfill, &cx_lo, &mid);
        uint16_t rowbuf[64];
        int64_t prev_cy = -1;
        for (int64_t r = 0; r < h; r++) {
            int64_t cy = py0 + r;
            if (cy < 0) cy = 0;
            else if (cy >= ref_h) cy = ref_h - 1;
            uint16_t *drow = dst_ptr + r * dst_stride;
            const uint16_t *rrow = ref_ptr + cy * ref_stride;
            if (!avg) {
                ktv_vp9_fill_border_row_u16(drow, w, rrow, ref_w, px0, lfill, mid, cx_lo);
            } else {
                if (cy != prev_cy) {
                    ktv_vp9_fill_border_row_u16(rowbuf, w, rrow, ref_w, px0, lfill, mid, cx_lo);
                    prev_cy = cy;
                }
                for (int64_t c = 0; c < w; c++) {
                    drow[c] = (uint16_t)((drow[c] + rowbuf[c] + 1) >> 1);
                }
            }
        }
        return;
    }
    uint16_t emul[72 * 72];
    const int64_t ew = w + 7;
    const int64_t eh = h + 7;
    if (ref_w <= (1 << 30) && ref_h <= (1 << 30) &&
        px0 >= -1024 && px0 <= ref_w + 1024 && py0 >= -1024 && py0 <= ref_h + 1024) {
        int64_t x0 = px0 - 3, lfill = 0, cx_lo = 0, mid = 0;
        ktv_vp9_calc_border_span(x0, ew, ref_w, &lfill, &cx_lo, &mid);
        const int64_t r_lo = (subpel_y == 0) ? 3 : 0;
        const int64_t r_hi = (subpel_y == 0) ? (3 + h) : eh;
        int64_t prev_cy = -1;
        const uint16_t *prev_erow = NULL;
        for (int64_t r = r_lo; r < r_hi; r++) {
            int64_t cy = py0 + (r - 3);
            if (cy < 0) cy = 0;
            else if (cy >= ref_h) cy = ref_h - 1;
            uint16_t *erow = emul + r * 72;
            if (prev_erow && cy == prev_cy) {
                memcpy(erow, prev_erow, (size_t)ew * sizeof(uint16_t));
            } else {
                ktv_vp9_fill_border_row_u16(erow, ew, ref_ptr + cy * ref_stride, ref_w, x0, lfill, mid, cx_lo);
                prev_cy = cy;
                prev_erow = erow;
            }
        }
    } else {
        for (int64_t r = 0; r < eh; r++) {
            int64_t cy = ktv_clamp_coord_add(py0, r - 3, ref_h);
            const uint16_t *rrow = ref_ptr + cy * ref_stride;
            uint16_t *erow = emul + r * 72;
            for (int64_t c = 0; c < ew; c++) {
                erow[c] = rrow[ktv_clamp_coord_add(px0, c - 3, ref_w)];
            }
        }
    }
    ktv_vp9_predict_unscaled_inner_u16(
        emul + 3 * 72 + 3, 72, dst_ptr, dst_stride, flt, subpel_x, subpel_y, w, h, avg, bd, use_avx2);
}

static void ktv_vp9_predict_unscaled_raw(
    const uint16_t *ref_ptr, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    uint16_t *dst_ptr, int64_t dst_stride, int64_t px0, int64_t py0,
    int32_t flt, int32_t subpel_x, int32_t subpel_y, int64_t w, int64_t h, int32_t avg, int32_t bd,
    int32_t use_avx2) {
    if (px0 < 3 || py0 < 3 || w + 4 >= ref_w - px0 || h + 4 >= ref_h - py0) {
        ktv_vp9_predict_unscaled_border_u16(
            ref_ptr, ref_stride, ref_w, ref_h, dst_ptr, dst_stride, px0, py0,
            flt, subpel_x, subpel_y, w, h, avg, bd, use_avx2);
        return;
    }
    ktv_vp9_predict_unscaled_inner_u16(
        ref_ptr + py0 * ref_stride + px0, ref_stride, dst_ptr, dst_stride,
        flt, subpel_x, subpel_y, w, h, avg, bd, use_avx2);
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
KTV_TARGET_AVX2
static void ktv_vp9_convolve_h_uv8_u16_avx2(
    const uint16_t *su, const uint16_t *sv, int64_t sstride,
    uint16_t *du, uint16_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg, int32_t max_v) {
    const __m256i k01 = _mm256_set1_epi32(ktv_pack_i16x2(f[0], f[1]));
    const __m256i k23 = _mm256_set1_epi32(ktv_pack_i16x2(f[2], f[3]));
    const __m256i k45 = _mm256_set1_epi32(ktv_pack_i16x2(f[4], f[5]));
    const __m256i k67 = _mm256_set1_epi32(ktv_pack_i16x2(f[6], f[7]));
    const __m256i rnd = _mm256_set1_epi32(64);
    const __m256i vmax = _mm256_set1_epi16((int16_t)max_v);
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *pu = su + y * sstride - 3, *pv = sv + y * sstride - 3;
        __m256i even = _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 0)), _mm_loadu_si128((const __m128i *)(pu + 0))), k01);
        even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 2)), _mm_loadu_si128((const __m128i *)(pu + 2))), k23));
        even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 4)), _mm_loadu_si128((const __m128i *)(pu + 4))), k45));
        even = _mm256_add_epi32(even, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 6)), _mm_loadu_si128((const __m128i *)(pu + 6))), k67));
        __m256i odd = _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 1)), _mm_loadu_si128((const __m128i *)(pu + 1))), k01);
        odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 3)), _mm_loadu_si128((const __m128i *)(pu + 3))), k23));
        odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 5)), _mm_loadu_si128((const __m128i *)(pu + 5))), k45));
        odd = _mm256_add_epi32(odd, _mm256_madd_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 7)), _mm_loadu_si128((const __m128i *)(pu + 7))), k67));
        even = _mm256_srai_epi32(_mm256_add_epi32(even, rnd), 7);
        odd = _mm256_srai_epi32(_mm256_add_epi32(odd, rnd), 7);
        __m256i res = _mm256_min_epu16(_mm256_packus_epi32(_mm256_unpacklo_epi32(even, odd), _mm256_unpackhi_epi32(even, odd)), vmax);
        uint16_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            __m256i prev = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)ov), _mm_loadu_si128((const __m128i *)ou));
            res = _mm256_avg_epu16(prev, res);
        }
        _mm_storeu_si128((__m128i *)ou, _mm256_castsi256_si128(res));
        _mm_storeu_si128((__m128i *)ov, _mm256_extracti128_si256(res, 1));
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_v_uv8_u16_avx2(
    const uint16_t *su, const uint16_t *sv, int64_t sstride,
    uint16_t *du, uint16_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg, int32_t max_v) {
    const __m256i k01 = _mm256_set1_epi32(ktv_pack_i16x2(f[0], f[1]));
    const __m256i k23 = _mm256_set1_epi32(ktv_pack_i16x2(f[2], f[3]));
    const __m256i k45 = _mm256_set1_epi32(ktv_pack_i16x2(f[4], f[5]));
    const __m256i k67 = _mm256_set1_epi32(ktv_pack_i16x2(f[6], f[7]));
    const __m256i rnd = _mm256_set1_epi32(64);
    const __m256i vmax = _mm256_set1_epi16((int16_t)max_v);
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;
    __m256i r0 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv - s3)), _mm_loadu_si128((const __m128i *)(su - s3)));
    __m256i r1 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv - s2)), _mm_loadu_si128((const __m128i *)(su - s2)));
    __m256i r2 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv - sstride)), _mm_loadu_si128((const __m128i *)(su - sstride)));
    __m256i r3 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)sv), _mm_loadu_si128((const __m128i *)su));
    __m256i r4 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv + sstride)), _mm_loadu_si128((const __m128i *)(su + sstride)));
    __m256i r5 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv + s2)), _mm_loadu_si128((const __m128i *)(su + s2)));
    __m256i r6 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv + s3)), _mm_loadu_si128((const __m128i *)(su + s3)));
    const uint16_t *pu7 = su + s4, *pv7 = sv + s4;
    for (int64_t y = 0; y < h; y++, pu7 += sstride, pv7 += sstride) {
        __m256i r7 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)pv7), _mm_loadu_si128((const __m128i *)pu7));
        __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(r0, r1), k01);
        __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(r0, r1), k01);
        lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(r2, r3), k23));
        hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(r2, r3), k23));
        lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(r4, r5), k45));
        hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(r4, r5), k45));
        lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(r6, r7), k67));
        hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(r6, r7), k67));
        lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
        hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
        __m256i res = _mm256_min_epu16(_mm256_packus_epi32(lo, hi), vmax);
        uint16_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            __m256i prev = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)ov), _mm_loadu_si128((const __m128i *)ou));
            res = _mm256_avg_epu16(prev, res);
        }
        _mm_storeu_si128((__m128i *)ou, _mm256_castsi256_si128(res));
        _mm_storeu_si128((__m128i *)ov, _mm256_extracti128_si256(res, 1));
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_h_uv4_u16_avx2(
    const uint16_t *su, const uint16_t *sv, int64_t sstride,
    uint16_t *du, uint16_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg, int32_t max_v) {
    const __m256i k01 = _mm256_set1_epi32(ktv_pack_i16x2(f[0], f[1]));
    const __m256i k23 = _mm256_set1_epi32(ktv_pack_i16x2(f[2], f[3]));
    const __m256i k45 = _mm256_set1_epi32(ktv_pack_i16x2(f[4], f[5]));
    const __m256i k67 = _mm256_set1_epi32(ktv_pack_i16x2(f[6], f[7]));
    const __m256i rnd = _mm256_set1_epi32(64);
    const __m256i vmax = _mm256_set1_epi16((int16_t)max_v);
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *pu = su + y * sstride - 3, *pv = sv + y * sstride - 3;
        __m256i a = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)pv), _mm_loadu_si128((const __m128i *)pu));
        __m256i b = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 3)), _mm_loadu_si128((const __m128i *)(pu + 3)));
        __m256i s = _mm256_madd_epi16(_mm256_unpacklo_epi16(a, _mm256_srli_si256(a, 2)), k01);
        s = _mm256_add_epi32(s, _mm256_madd_epi16(_mm256_unpacklo_epi16(_mm256_srli_si256(a, 4), b), k23));
        s = _mm256_add_epi32(s, _mm256_madd_epi16(_mm256_unpacklo_epi16(_mm256_srli_si256(b, 2), _mm256_srli_si256(b, 4)), k45));
        s = _mm256_add_epi32(s, _mm256_madd_epi16(_mm256_unpacklo_epi16(_mm256_srli_si256(b, 6), _mm256_srli_si256(b, 8)), k67));
        s = _mm256_srai_epi32(_mm256_add_epi32(s, rnd), 7);
        __m256i res = _mm256_min_epu16(_mm256_packus_epi32(s, s), vmax);
        uint16_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            __m256i prev = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)ov), _mm_loadl_epi64((const __m128i *)ou));
            res = _mm256_avg_epu16(prev, res);
        }
        _mm_storel_epi64((__m128i *)ou, _mm256_castsi256_si128(res));
        _mm_storel_epi64((__m128i *)ov, _mm256_extracti128_si256(res, 1));
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_v_uv4_u16_avx2(
    const uint16_t *su, const uint16_t *sv, int64_t sstride,
    uint16_t *du, uint16_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg, int32_t max_v) {
    const __m256i k01 = _mm256_set1_epi32(ktv_pack_i16x2(f[0], f[1]));
    const __m256i k23 = _mm256_set1_epi32(ktv_pack_i16x2(f[2], f[3]));
    const __m256i k45 = _mm256_set1_epi32(ktv_pack_i16x2(f[4], f[5]));
    const __m256i k67 = _mm256_set1_epi32(ktv_pack_i16x2(f[6], f[7]));
    const __m256i rnd = _mm256_set1_epi32(64);
    const __m256i vmax = _mm256_set1_epi16((int16_t)max_v);
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;
    __m256i r0 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - s3)), _mm_loadl_epi64((const __m128i *)(su - s3)));
    __m256i r1 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - s2)), _mm_loadl_epi64((const __m128i *)(su - s2)));
    __m256i r2 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - sstride)), _mm_loadl_epi64((const __m128i *)(su - sstride)));
    __m256i r3 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)sv), _mm_loadl_epi64((const __m128i *)su));
    __m256i r4 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + sstride)), _mm_loadl_epi64((const __m128i *)(su + sstride)));
    __m256i r5 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + s2)), _mm_loadl_epi64((const __m128i *)(su + s2)));
    __m256i r6 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + s3)), _mm_loadl_epi64((const __m128i *)(su + s3)));
    const uint16_t *pu7 = su + s4, *pv7 = sv + s4;
    for (int64_t y = 0; y < h; y++, pu7 += sstride, pv7 += sstride) {
        __m256i r7 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)pv7), _mm_loadl_epi64((const __m128i *)pu7));
        __m256i s = _mm256_madd_epi16(_mm256_unpacklo_epi16(r0, r1), k01);
        s = _mm256_add_epi32(s, _mm256_madd_epi16(_mm256_unpacklo_epi16(r2, r3), k23));
        s = _mm256_add_epi32(s, _mm256_madd_epi16(_mm256_unpacklo_epi16(r4, r5), k45));
        s = _mm256_add_epi32(s, _mm256_madd_epi16(_mm256_unpacklo_epi16(r6, r7), k67));
        s = _mm256_srai_epi32(_mm256_add_epi32(s, rnd), 7);
        __m256i res = _mm256_min_epu16(_mm256_packus_epi32(s, s), vmax);
        uint16_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            __m256i prev = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)ov), _mm_loadl_epi64((const __m128i *)ou));
            res = _mm256_avg_epu16(prev, res);
        }
        _mm_storel_epi64((__m128i *)ou, _mm256_castsi256_si128(res));
        _mm_storel_epi64((__m128i *)ov, _mm256_extracti128_si256(res, 1));
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_predict_uv_u16_avx2(
    const uint16_t *ru, const uint16_t *rv, int64_t rstride, int64_t rw, int64_t rh,
    uint16_t *du, uint16_t *dv, int64_t dstride, int64_t px0, int64_t py0,
    int32_t flt, int32_t sx, int32_t sy, int64_t w, int64_t h, int32_t avg, int32_t bd) {
    if ((w == 16 || w == 8 || w == 4) && px0 >= 3 && py0 >= 3 && w + 4 < rw - px0 && h + 4 < rh - py0) {
        const uint16_t *su = ru + py0 * rstride + px0;
        const uint16_t *sv = rv + py0 * rstride + px0;
        const int32_t max_v = (1 << bd) - 1;
        if (sx == 0 && sy == 0) {
            if (w == 16) {
                for (int64_t y = 0; y < h; y++) {
                    __m256i u = _mm256_loadu_si256((const __m256i *)(su + y * rstride));
                    __m256i v = _mm256_loadu_si256((const __m256i *)(sv + y * rstride));
                    uint16_t *ou = du + y * dstride, *ov = dv + y * dstride;
                    if (avg) {
                        u = _mm256_avg_epu16(_mm256_loadu_si256((const __m256i *)ou), u);
                        v = _mm256_avg_epu16(_mm256_loadu_si256((const __m256i *)ov), v);
                    }
                    _mm256_storeu_si256((__m256i *)ou, u);
                    _mm256_storeu_si256((__m256i *)ov, v);
                }
            } else if (w == 8) {
                for (int64_t y = 0; y < h; y++) {
                    __m256i s = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv + y * rstride)), _mm_loadu_si128((const __m128i *)(su + y * rstride)));
                    uint16_t *ou = du + y * dstride, *ov = dv + y * dstride;
                    if (avg) {
                        __m256i p = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)ov), _mm_loadu_si128((const __m128i *)ou));
                        s = _mm256_avg_epu16(p, s);
                    }
                    _mm_storeu_si128((__m128i *)ou, _mm256_castsi256_si128(s));
                    _mm_storeu_si128((__m128i *)ov, _mm256_extracti128_si256(s, 1));
                }
            } else {
                for (int64_t y = 0; y < h; y++) {
                    __m256i s = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + y * rstride)), _mm_loadl_epi64((const __m128i *)(su + y * rstride)));
                    uint16_t *ou = du + y * dstride, *ov = dv + y * dstride;
                    if (avg) {
                        __m256i p = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)ov), _mm_loadl_epi64((const __m128i *)ou));
                        s = _mm256_avg_epu16(p, s);
                    }
                    _mm_storel_epi64((__m128i *)ou, _mm256_castsi256_si128(s));
                    _mm_storel_epi64((__m128i *)ov, _mm256_extracti128_si256(s, 1));
                }
            }
            return;
        }
        const int16_t *fx = KTV_VP9_SUBPEL_FILTERS[flt & 3][sx & 15];
        const int16_t *fy = KTV_VP9_SUBPEL_FILTERS[flt & 3][sy & 15];
        if (w == 16) {
            if (sy == 0) {
                ktv_vp9_convolve_h_avx2(su, rstride, du, dstride, 16, h, fx, avg, max_v);
                ktv_vp9_convolve_h_avx2(sv, rstride, dv, dstride, 16, h, fx, avg, max_v);
                return;
            }
            if (sx == 0) {
                ktv_vp9_convolve_v_avx2(su, rstride, du, dstride, 16, h, fy, avg, max_v);
                ktv_vp9_convolve_v_avx2(sv, rstride, dv, dstride, 16, h, fy, avg, max_v);
                return;
            }
            uint16_t tmp[72 * 16];
            ktv_vp9_convolve_h_avx2(su - 3 * rstride, rstride, tmp, 16, 16, h + 7, fx, 0, max_v);
            ktv_vp9_convolve_v_avx2(tmp + 3 * 16, 16, du, dstride, 16, h, fy, avg, max_v);
            ktv_vp9_convolve_h_avx2(sv - 3 * rstride, rstride, tmp, 16, 16, h + 7, fx, 0, max_v);
            ktv_vp9_convolve_v_avx2(tmp + 3 * 16, 16, dv, dstride, 16, h, fy, avg, max_v);
            return;
        }
        if (w == 8) {
            if (sy == 0) { ktv_vp9_convolve_h_uv8_u16_avx2(su, sv, rstride, du, dv, dstride, h, fx, avg, max_v); return; }
            if (sx == 0) { ktv_vp9_convolve_v_uv8_u16_avx2(su, sv, rstride, du, dv, dstride, h, fy, avg, max_v); return; }
            uint16_t tmp_u[72 * 8], tmp_v[72 * 8];
            ktv_vp9_convolve_h_uv8_u16_avx2(su - 3 * rstride, sv - 3 * rstride, rstride, tmp_u, tmp_v, 8, h + 7, fx, 0, max_v);
            ktv_vp9_convolve_v_uv8_u16_avx2(tmp_u + 3 * 8, tmp_v + 3 * 8, 8, du, dv, dstride, h, fy, avg, max_v);
            return;
        }
        if (sy == 0) { ktv_vp9_convolve_h_uv4_u16_avx2(su, sv, rstride, du, dv, dstride, h, fx, avg, max_v); return; }
        if (sx == 0) { ktv_vp9_convolve_v_uv4_u16_avx2(su, sv, rstride, du, dv, dstride, h, fy, avg, max_v); return; }
        uint16_t tmp_u[72 * 4], tmp_v[72 * 4];
        ktv_vp9_convolve_h_uv4_u16_avx2(su - 3 * rstride, sv - 3 * rstride, rstride, tmp_u, tmp_v, 4, h + 7, fx, 0, max_v);
        ktv_vp9_convolve_v_uv4_u16_avx2(tmp_u + 3 * 4, tmp_v + 3 * 4, 4, du, dv, dstride, h, fy, avg, max_v);
        return;
    }
    ktv_vp9_predict_unscaled_raw(ru, rstride, rw, rh, du, dstride, px0, py0, flt, sx, sy, w, h, avg, bd, 1);
    ktv_vp9_predict_unscaled_raw(rv, rstride, rw, rh, dv, dstride, px0, py0, flt, sx, sy, w, h, avg, bd, 1);
}
#endif

void ktv_vp9_predict_inter_unscaled_u16(
    ktv_u16_ro ref_plane, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t px0, int64_t py0, int32_t flt, int32_t subpel_x, int32_t subpel_y,
    int64_t w, int64_t h, int32_t avg, int32_t bd) {
    if (!ref_plane.data || !dst.data || w <= 0 || h <= 0 || w > 64 || h > 64 || bd < 1 || bd > 16) return;
    if (!ktv_plane_bounds_ok(ref_plane.len, 0, ref_stride, ref_w, ref_h)) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    const int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    ktv_vp9_predict_unscaled_raw(
        ref_plane.data, ref_stride, ref_w, ref_h,
        dst.data + dst_off, dst_stride, px0, py0, flt, subpel_x, subpel_y, w, h, avg, bd, use_avx2);
}

// --- VP9 Transforms (4x4, 8x8, 16x16, 32x32 IDCT/IADST + IWHT4x4 + DC-only) ---

static const int32_t KTV_VP9_COSPI[32] = {
    16384, 16364, 16305, 16207, 16069, 15893, 15679, 15426, 15137, 14811, 14449, 14053, 13623, 13160, 12665, 12140,
    11585, 11003, 10394, 9760, 9102, 8423, 7723, 7005, 6270, 5520, 4756, 3981, 3196, 2404, 1606, 804,
};

static inline int32_t ktv_vp9_tx_clamp(int32_t v, int32_t bd) {
    if (bd <= 8) return (int16_t)v;
    int32_t lim = 1 << (bd + 7);
    return ktv_iclip(v, -lim, lim - 1);
}

static inline int32_t ktv_vp9_dct_round(int64_t v, int32_t bd) {
    int32_t s = (int32_t)ktv_sra64(v + 8192, 14);
    return ktv_vp9_tx_clamp(s, bd);
}

static inline void ktv_vp9_dct_rot(int32_t a, int32_t b, int ca_i, int cb_i, int32_t bd, int32_t *o0, int32_t *o1) {
    int64_t a64 = a, b64 = b;
    int64_t ca = KTV_VP9_COSPI[ca_i], cb = KTV_VP9_COSPI[cb_i];
    *o0 = ktv_vp9_dct_round(a64 * ca - b64 * cb, bd);
    *o1 = ktv_vp9_dct_round(a64 * cb + b64 * ca, bd);
}

static inline void ktv_vp9_dct_rot_inv(int32_t a, int32_t b, int ca_i, int cb_i, int32_t bd, int32_t *o0, int32_t *o1) {
    int64_t a64 = a, b64 = b;
    int64_t ca = KTV_VP9_COSPI[ca_i], cb = KTV_VP9_COSPI[cb_i];
    *o0 = ktv_vp9_dct_round(-a64 * ca + b64 * cb, bd);
    *o1 = ktv_vp9_dct_round(a64 * cb + b64 * ca, bd);
}

static inline void ktv_vp9_dct_half_rot(int32_t s, int32_t d, int32_t bd, int32_t *o0, int32_t *o1) {
    int64_t c16 = KTV_VP9_COSPI[16];
    *o0 = ktv_vp9_dct_round((int64_t)s * c16, bd);
    *o1 = ktv_vp9_dct_round((int64_t)d * c16, bd);
}

static inline void ktv_vp9_adst_pair(int32_t a, int32_t b, int ca_i, int cb_i, int64_t *o0, int64_t *o1) {
    int64_t a64 = a, b64 = b, ca = KTV_VP9_COSPI[ca_i], cb = KTV_VP9_COSPI[cb_i];
    *o0 = a64 * ca + b64 * cb;
    *o1 = a64 * cb - b64 * ca;
}

static inline void ktv_vp9_adst_pair_rev(int32_t a, int32_t b, int ca_i, int cb_i, int64_t *o0, int64_t *o1) {
    int64_t a64 = a, b64 = b, ca = KTV_VP9_COSPI[ca_i], cb = KTV_VP9_COSPI[cb_i];
    *o0 = -a64 * ca + b64 * cb;
    *o1 = a64 * cb + b64 * ca;
}

static inline uint16_t ktv_vp9_clip_pixel_add(uint16_t pred, int32_t trans, int32_t bd, int32_t max_v) {
    return ktv_vp9_clamp_bd((int32_t)pred + ktv_vp9_tx_clamp(trans, bd), max_v);
}

static void ktv_vp9_iwht4x4_add_raw(uint16_t *plane, int64_t stride, const int32_t *inp, int32_t eob, int32_t bd) {
    int32_t max_v = (1 << bd) - 1;
    if (eob <= 1) {
        int32_t a0 = ktv_sra32(ktv_vp9_tx_clamp(inp[0], bd), 2);
        int32_t e0 = ktv_sra32(a0, 1);
        int32_t r0 = ktv_vp9_tx_clamp(a0 - e0, bd);
        int32_t re = ktv_vp9_tx_clamp(e0, bd);
        for (int c = 0; c < 4; c++) {
            int32_t v = (c == 0) ? r0 : re;
            int32_t ce = ktv_sra32(v, 1);
            int32_t ca = v - ce;
            plane[c] = ktv_vp9_clip_pixel_add(plane[c], ca, bd, max_v);
            plane[stride + c] = ktv_vp9_clip_pixel_add(plane[stride + c], ce, bd, max_v);
            plane[2 * stride + c] = ktv_vp9_clip_pixel_add(plane[2 * stride + c], ce, bd, max_v);
            plane[3 * stride + c] = ktv_vp9_clip_pixel_add(plane[3 * stride + c], ce, bd, max_v);
        }
        return;
    }
    int32_t tmp[16];
    for (int r = 0; r < 4; r++) {
        int b = r * 4;
        int32_t x0 = ktv_sra32(ktv_vp9_tx_clamp(inp[b], bd), 2);
        int32_t x1 = ktv_sra32(ktv_vp9_tx_clamp(inp[b + 1], bd), 2);
        int32_t x2 = ktv_sra32(ktv_vp9_tx_clamp(inp[b + 2], bd), 2);
        int32_t x3 = ktv_sra32(ktv_vp9_tx_clamp(inp[b + 3], bd), 2);
        int32_t a1 = x0 + x1, d1 = x2 - x3, e1 = ktv_sra32(a1 - d1, 1);
        int32_t b1 = e1 - x3, c1 = e1 - x1;
        tmp[b] = ktv_vp9_tx_clamp(a1 - b1, bd);
        tmp[b + 1] = ktv_vp9_tx_clamp(b1, bd);
        tmp[b + 2] = ktv_vp9_tx_clamp(c1, bd);
        tmp[b + 3] = ktv_vp9_tx_clamp(d1 + c1, bd);
    }
    for (int c = 0; c < 4; c++) {
        int32_t x0 = tmp[c], x1 = tmp[4 + c], x2 = tmp[8 + c], x3 = tmp[12 + c];
        int32_t a1 = x0 + x1, d1 = x2 - x3, e1 = ktv_sra32(a1 - d1, 1);
        int32_t b1 = e1 - x3, c1 = e1 - x1;
        plane[c] = ktv_vp9_clip_pixel_add(plane[c], a1 - b1, bd, max_v);
        plane[stride + c] = ktv_vp9_clip_pixel_add(plane[stride + c], b1, bd, max_v);
        plane[2 * stride + c] = ktv_vp9_clip_pixel_add(plane[2 * stride + c], c1, bd, max_v);
        plane[3 * stride + c] = ktv_vp9_clip_pixel_add(plane[3 * stride + c], d1 + c1, bd, max_v);
    }
}

static void ktv_vp9_idct4_1d(const int32_t *in, int32_t *out, int32_t bd) {
    int32_t i0 = ktv_vp9_tx_clamp(in[0], bd), i1 = ktv_vp9_tx_clamp(in[1], bd);
    int32_t i2 = ktv_vp9_tx_clamp(in[2], bd), i3 = ktv_vp9_tx_clamp(in[3], bd);
    int32_t s0, s1, s2, s3;
    ktv_vp9_dct_half_rot(i0 + i2, i0 - i2, bd, &s0, &s1);
    ktv_vp9_dct_rot(i1, i3, 24, 8, bd, &s2, &s3);
    out[0] = ktv_vp9_tx_clamp(s0 + s3, bd);
    out[1] = ktv_vp9_tx_clamp(s1 + s2, bd);
    out[2] = ktv_vp9_tx_clamp(s1 - s2, bd);
    out[3] = ktv_vp9_tx_clamp(s0 - s3, bd);
}

static void ktv_vp9_iadst4_1d(const int32_t *in, int32_t *out, int32_t bd) {
    enum { S1 = 5283, S2 = 9929, S3 = 13377, S4 = 15212 };
    int64_t x0 = ktv_vp9_tx_clamp(in[0], bd), x1 = ktv_vp9_tx_clamp(in[1], bd);
    int64_t x2 = ktv_vp9_tx_clamp(in[2], bd), x3 = ktv_vp9_tx_clamp(in[3], bd);
    if ((x0 | x1 | x2 | x3) == 0) { out[0] = out[1] = out[2] = out[3] = 0; return; }
    int64_t s0 = S1 * x0 + S4 * x2 + S2 * x3;
    int64_t s1 = S2 * x0 - S1 * x2 - S4 * x3;
    int64_t s3 = S3 * x1;
    int64_t w7 = ktv_vp9_tx_clamp((int32_t)(x0 - x2 + x3), bd);
    int64_t s2 = S3 * w7;
    out[0] = ktv_vp9_dct_round(s0 + s3, bd);
    out[1] = ktv_vp9_dct_round(s1 + s3, bd);
    out[2] = ktv_vp9_dct_round(s2, bd);
    out[3] = ktv_vp9_dct_round(s0 + s1 - s3, bd);
}

static void ktv_vp9_idct8_1d(const int32_t *in, int32_t *out, int32_t bd) {
    int32_t a0 = ktv_vp9_tx_clamp(in[0], bd), a1 = ktv_vp9_tx_clamp(in[2], bd);
    int32_t a2 = ktv_vp9_tx_clamp(in[4], bd), a3 = ktv_vp9_tx_clamp(in[6], bd);
    int32_t b0, b1, b2, b3;
    ktv_vp9_dct_half_rot(a0 + a2, a0 - a2, bd, &b0, &b1);
    ktv_vp9_dct_rot(a1, a3, 24, 8, bd, &b2, &b3);
    int32_t c0 = ktv_vp9_tx_clamp(b0 + b3, bd), c1 = ktv_vp9_tx_clamp(b1 + b2, bd);
    int32_t c2 = ktv_vp9_tx_clamp(b1 - b2, bd), c3 = ktv_vp9_tx_clamp(b0 - b3, bd);
    int32_t p4, p5, p6, p7, c5, c6;
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[1], bd), ktv_vp9_tx_clamp(in[7], bd), 28, 4, bd, &p4, &p7);
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[5], bd), ktv_vp9_tx_clamp(in[3], bd), 12, 20, bd, &p5, &p6);
    int32_t q4 = ktv_vp9_tx_clamp(p4 + p5, bd), q5 = ktv_vp9_tx_clamp(p4 - p5, bd);
    int32_t q6 = ktv_vp9_tx_clamp(-p6 + p7, bd), q7 = ktv_vp9_tx_clamp(p6 + p7, bd);
    ktv_vp9_dct_half_rot(q6 - q5, q5 + q6, bd, &c5, &c6);
    out[0] = ktv_vp9_tx_clamp(c0 + q7, bd); out[1] = ktv_vp9_tx_clamp(c1 + c6, bd);
    out[2] = ktv_vp9_tx_clamp(c2 + c5, bd); out[3] = ktv_vp9_tx_clamp(c3 + q4, bd);
    out[4] = ktv_vp9_tx_clamp(c3 - q4, bd); out[5] = ktv_vp9_tx_clamp(c2 - c5, bd);
    out[6] = ktv_vp9_tx_clamp(c1 - c6, bd); out[7] = ktv_vp9_tx_clamp(c0 - q7, bd);
}

static void ktv_vp9_iadst8_1d(const int32_t *in, int32_t *out, int32_t bd) {
    int32_t x0 = ktv_vp9_tx_clamp(in[7], bd), x1 = ktv_vp9_tx_clamp(in[0], bd);
    int32_t x2 = ktv_vp9_tx_clamp(in[5], bd), x3 = ktv_vp9_tx_clamp(in[2], bd);
    int32_t x4 = ktv_vp9_tx_clamp(in[3], bd), x5 = ktv_vp9_tx_clamp(in[4], bd);
    int32_t x6 = ktv_vp9_tx_clamp(in[1], bd), x7 = ktv_vp9_tx_clamp(in[6], bd);
    if ((x0 | x1 | x2 | x3 | x4 | x5 | x6 | x7) == 0) { memset(out, 0, 8 * sizeof(int32_t)); return; }
    int64_t s0, s1, s2, s3, s4, s5, s6, s7, r4, r5, r6, r7;
    ktv_vp9_adst_pair(x0, x1, 2, 30, &s0, &s1);
    ktv_vp9_adst_pair(x2, x3, 10, 22, &s2, &s3);
    ktv_vp9_adst_pair(x4, x5, 18, 14, &s4, &s5);
    ktv_vp9_adst_pair(x6, x7, 26, 6, &s6, &s7);
    x0 = ktv_vp9_dct_round(s0 + s4, bd); x1 = ktv_vp9_dct_round(s1 + s5, bd);
    x2 = ktv_vp9_dct_round(s2 + s6, bd); x3 = ktv_vp9_dct_round(s3 + s7, bd);
    x4 = ktv_vp9_dct_round(s0 - s4, bd); x5 = ktv_vp9_dct_round(s1 - s5, bd);
    x6 = ktv_vp9_dct_round(s2 - s6, bd); x7 = ktv_vp9_dct_round(s3 - s7, bd);
    ktv_vp9_adst_pair(x4, x5, 8, 24, &r4, &r5);
    ktv_vp9_adst_pair_rev(x6, x7, 24, 8, &r6, &r7);
    int32_t y0 = ktv_vp9_tx_clamp(x0 + x2, bd), y1 = ktv_vp9_tx_clamp(x1 + x3, bd);
    int32_t y2, y3, y6, y7;
    ktv_vp9_dct_half_rot(ktv_vp9_tx_clamp(x0 - x2, bd) + ktv_vp9_tx_clamp(x1 - x3, bd),
                         ktv_vp9_tx_clamp(x0 - x2, bd) - ktv_vp9_tx_clamp(x1 - x3, bd), bd, &y2, &y3);
    int32_t y4 = ktv_vp9_dct_round(r4 + r6, bd), y5 = ktv_vp9_dct_round(r5 + r7, bd);
    int32_t t6 = ktv_vp9_dct_round(r4 - r6, bd), t7 = ktv_vp9_dct_round(r5 - r7, bd);
    ktv_vp9_dct_half_rot(t6 + t7, t6 - t7, bd, &y6, &y7);
    out[0] = y0; out[1] = ktv_vp9_tx_clamp(-y4, bd); out[2] = y6; out[3] = ktv_vp9_tx_clamp(-y2, bd);
    out[4] = y3; out[5] = ktv_vp9_tx_clamp(-y7, bd); out[6] = y5; out[7] = ktv_vp9_tx_clamp(-y1, bd);
}

static void ktv_vp9_idct16_core(int32_t *s1, int32_t *s2, int32_t bd) {
    for (int k = 0; k < 8; k++) s2[k] = s1[k];
    ktv_vp9_dct_rot(s1[8], s1[15], 30, 2, bd, &s2[8], &s2[15]);
    ktv_vp9_dct_rot(s1[9], s1[14], 14, 18, bd, &s2[9], &s2[14]);
    ktv_vp9_dct_rot(s1[10], s1[13], 22, 10, bd, &s2[10], &s2[13]);
    ktv_vp9_dct_rot(s1[11], s1[12], 6, 26, bd, &s2[11], &s2[12]);

    for (int k = 0; k < 4; k++) s1[k] = s2[k];
    ktv_vp9_dct_rot(s2[4], s2[7], 28, 4, bd, &s1[4], &s1[7]);
    ktv_vp9_dct_rot(s2[5], s2[6], 12, 20, bd, &s1[5], &s1[6]);
    s1[8] = ktv_vp9_tx_clamp(s2[8] + s2[9], bd); s1[9] = ktv_vp9_tx_clamp(s2[8] - s2[9], bd);
    s1[10] = ktv_vp9_tx_clamp(-s2[10] + s2[11], bd); s1[11] = ktv_vp9_tx_clamp(s2[10] + s2[11], bd);
    s1[12] = ktv_vp9_tx_clamp(s2[12] + s2[13], bd); s1[13] = ktv_vp9_tx_clamp(s2[12] - s2[13], bd);
    s1[14] = ktv_vp9_tx_clamp(-s2[14] + s2[15], bd); s1[15] = ktv_vp9_tx_clamp(s2[14] + s2[15], bd);

    ktv_vp9_dct_half_rot(s1[0] + s1[1], s1[0] - s1[1], bd, &s2[0], &s2[1]);
    ktv_vp9_dct_rot(s1[2], s1[3], 24, 8, bd, &s2[2], &s2[3]);
    s2[4] = ktv_vp9_tx_clamp(s1[4] + s1[5], bd); s2[5] = ktv_vp9_tx_clamp(s1[4] - s1[5], bd);
    s2[6] = ktv_vp9_tx_clamp(-s1[6] + s1[7], bd); s2[7] = ktv_vp9_tx_clamp(s1[6] + s1[7], bd);
    s2[8] = s1[8]; s2[15] = s1[15];
    ktv_vp9_dct_rot_inv(s1[9], s1[14], 8, 24, bd, &s2[9], &s2[14]);
    ktv_vp9_dct_rot(-s1[10], s1[13], 24, 8, bd, &s2[10], &s2[13]);
    s2[11] = s1[11]; s2[12] = s1[12];

    s1[0] = ktv_vp9_tx_clamp(s2[0] + s2[3], bd); s1[1] = ktv_vp9_tx_clamp(s2[1] + s2[2], bd);
    s1[2] = ktv_vp9_tx_clamp(s2[1] - s2[2], bd); s1[3] = ktv_vp9_tx_clamp(s2[0] - s2[3], bd);
    s1[4] = s2[4]; s1[7] = s2[7];
    ktv_vp9_dct_half_rot(s2[6] - s2[5], s2[5] + s2[6], bd, &s1[5], &s1[6]);
    s1[8] = ktv_vp9_tx_clamp(s2[8] + s2[11], bd); s1[9] = ktv_vp9_tx_clamp(s2[9] + s2[10], bd);
    s1[10] = ktv_vp9_tx_clamp(s2[9] - s2[10], bd); s1[11] = ktv_vp9_tx_clamp(s2[8] - s2[11], bd);
    s1[12] = ktv_vp9_tx_clamp(-s2[12] + s2[15], bd); s1[13] = ktv_vp9_tx_clamp(-s2[13] + s2[14], bd);
    s1[14] = ktv_vp9_tx_clamp(s2[13] + s2[14], bd); s1[15] = ktv_vp9_tx_clamp(s2[12] + s2[15], bd);

    for (int k = 0; k < 4; k++) {
        s2[k] = ktv_vp9_tx_clamp(s1[k] + s1[7 - k], bd);
        s2[7 - k] = ktv_vp9_tx_clamp(s1[k] - s1[7 - k], bd);
    }
    s2[8] = s1[8]; s2[9] = s1[9]; s2[14] = s1[14]; s2[15] = s1[15];
    ktv_vp9_dct_half_rot(s1[13] - s1[10], s1[10] + s1[13], bd, &s2[10], &s2[13]);
    ktv_vp9_dct_half_rot(s1[12] - s1[11], s1[11] + s1[12], bd, &s2[11], &s2[12]);

    for (int k = 0; k < 8; k++) {
        s1[k] = ktv_vp9_tx_clamp(s2[k] + s2[15 - k], bd);
        s1[15 - k] = ktv_vp9_tx_clamp(s2[k] - s2[15 - k], bd);
    }
}

static void ktv_vp9_idct16_1d(const int32_t *in, int32_t *out, int32_t bd) {
    static const int EVEN[16] = { 0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15 };
    int32_t s1[16], s2[16];
    for (int k = 0; k < 16; k++) s1[k] = ktv_vp9_tx_clamp(in[EVEN[k]], bd);
    ktv_vp9_idct16_core(s1, s2, bd);
    memcpy(out, s1, 16 * sizeof(int32_t));
}

static void ktv_vp9_iadst16_1d(const int32_t *in, int32_t *out, int32_t bd) {
    static const int PERM[16] = { 15, 0, 13, 2, 11, 4, 9, 6, 7, 8, 5, 10, 3, 12, 1, 14 };
    int32_t x[16], nz = 0;
    for (int k = 0; k < 16; k++) { x[k] = ktv_vp9_tx_clamp(in[PERM[k]], bd); nz |= x[k]; }
    if (nz == 0) { memset(out, 0, 16 * sizeof(int32_t)); return; }

    int64_t p0, p1;
    static const int C1[8] = { 1, 5, 9, 13, 17, 21, 25, 29 };
    static const int C2[8] = { 31, 27, 23, 19, 15, 11, 7, 3 };
    int64_t st[16];
    for (int k = 0; k < 8; k++) {
        ktv_vp9_adst_pair(x[k * 2], x[k * 2 + 1], C1[k], C2[k], &p0, &p1);
        st[k * 2] = p0; st[k * 2 + 1] = p1;
    }
    for (int k = 0; k < 4; k++) {
        x[k * 2] = ktv_vp9_dct_round(st[k * 2] + st[k * 2 + 8], bd);
        x[k * 2 + 1] = ktv_vp9_dct_round(st[k * 2 + 1] + st[k * 2 + 9], bd);
        x[k * 2 + 8] = ktv_vp9_dct_round(st[k * 2] - st[k * 2 + 8], bd);
        x[k * 2 + 9] = ktv_vp9_dct_round(st[k * 2 + 1] - st[k * 2 + 9], bd);
    }
    for (int k = 0; k < 4; k++) {
        int32_t a = x[k], b = x[k + 4];
        x[k] = ktv_vp9_tx_clamp(a + b, bd); x[k + 4] = ktv_vp9_tx_clamp(a - b, bd);
    }
    int64_t s8, s9, s10, s11, s12, s13, s14, s15;
    ktv_vp9_adst_pair(x[8], x[9], 4, 28, &s8, &s9);
    ktv_vp9_adst_pair(x[10], x[11], 20, 12, &s10, &s11);
    ktv_vp9_adst_pair_rev(x[12], x[13], 28, 4, &s12, &s13);
    ktv_vp9_adst_pair_rev(x[14], x[15], 12, 20, &s14, &s15);
    x[8] = ktv_vp9_dct_round(s8 + s12, bd); x[9] = ktv_vp9_dct_round(s9 + s13, bd);
    x[10] = ktv_vp9_dct_round(s10 + s14, bd); x[11] = ktv_vp9_dct_round(s11 + s15, bd);
    x[12] = ktv_vp9_dct_round(s8 - s12, bd); x[13] = ktv_vp9_dct_round(s9 - s13, bd);
    x[14] = ktv_vp9_dct_round(s10 - s14, bd); x[15] = ktv_vp9_dct_round(s11 - s15, bd);

    int64_t t4, t5, t6, t7, t12, t13, t14, t15;
    ktv_vp9_adst_pair(x[4], x[5], 8, 24, &t4, &t5);
    ktv_vp9_adst_pair_rev(x[6], x[7], 24, 8, &t6, &t7);
    ktv_vp9_adst_pair(x[12], x[13], 8, 24, &t12, &t13);
    ktv_vp9_adst_pair_rev(x[14], x[15], 24, 8, &t14, &t15);
    for (int k = 0; k < 2; k++) {
        int32_t a0 = x[k], b0 = x[k + 2];
        x[k] = ktv_vp9_tx_clamp(a0 + b0, bd); x[k + 2] = ktv_vp9_tx_clamp(a0 - b0, bd);
        int32_t a1 = x[8 + k], b1 = x[10 + k];
        x[8 + k] = ktv_vp9_tx_clamp(a1 + b1, bd); x[10 + k] = ktv_vp9_tx_clamp(a1 - b1, bd);
    }
    x[4] = ktv_vp9_dct_round(t4 + t6, bd); x[5] = ktv_vp9_dct_round(t5 + t7, bd);
    x[6] = ktv_vp9_dct_round(t4 - t6, bd); x[7] = ktv_vp9_dct_round(t5 - t7, bd);
    x[12] = ktv_vp9_dct_round(t12 + t14, bd); x[13] = ktv_vp9_dct_round(t13 + t15, bd);
    x[14] = ktv_vp9_dct_round(t12 - t14, bd); x[15] = ktv_vp9_dct_round(t13 - t15, bd);

    ktv_vp9_dct_half_rot(-(x[2] + x[3]), x[2] - x[3], bd, &x[2], &x[3]);
    ktv_vp9_dct_half_rot(x[6] + x[7], x[7] - x[6], bd, &x[6], &x[7]);
    ktv_vp9_dct_half_rot(x[10] + x[11], x[11] - x[10], bd, &x[10], &x[11]);
    ktv_vp9_dct_half_rot(-(x[14] + x[15]), x[14] - x[15], bd, &x[14], &x[15]);

    out[0] = ktv_vp9_tx_clamp(x[0], bd); out[1] = ktv_vp9_tx_clamp(-x[8], bd);
    out[2] = ktv_vp9_tx_clamp(x[12], bd); out[3] = ktv_vp9_tx_clamp(-x[4], bd);
    out[4] = ktv_vp9_tx_clamp(x[6], bd); out[5] = ktv_vp9_tx_clamp(x[14], bd);
    out[6] = ktv_vp9_tx_clamp(x[10], bd); out[7] = ktv_vp9_tx_clamp(x[2], bd);
    out[8] = ktv_vp9_tx_clamp(x[3], bd); out[9] = ktv_vp9_tx_clamp(x[11], bd);
    out[10] = ktv_vp9_tx_clamp(x[15], bd); out[11] = ktv_vp9_tx_clamp(x[7], bd);
    out[12] = ktv_vp9_tx_clamp(x[5], bd); out[13] = ktv_vp9_tx_clamp(-x[13], bd);
    out[14] = ktv_vp9_tx_clamp(x[9], bd); out[15] = ktv_vp9_tx_clamp(-x[1], bd);
}

static void ktv_vp9_idct32_1d(const int32_t *in, int32_t *out, int32_t bd) {
    static const int EVEN[16] = { 0, 16, 8, 24, 4, 20, 12, 28, 2, 18, 10, 26, 6, 22, 14, 30 };
    int32_t s1[32], s2[32];
    for (int k = 0; k < 16; k++) s1[k] = ktv_vp9_tx_clamp(in[EVEN[k]], bd);
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[1], bd), ktv_vp9_tx_clamp(in[31], bd), 31, 1, bd, &s1[16], &s1[31]);
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[17], bd), ktv_vp9_tx_clamp(in[15], bd), 15, 17, bd, &s1[17], &s1[30]);
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[9], bd), ktv_vp9_tx_clamp(in[23], bd), 23, 9, bd, &s1[18], &s1[29]);
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[25], bd), ktv_vp9_tx_clamp(in[7], bd), 7, 25, bd, &s1[19], &s1[28]);
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[5], bd), ktv_vp9_tx_clamp(in[27], bd), 27, 5, bd, &s1[20], &s1[27]);
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[21], bd), ktv_vp9_tx_clamp(in[11], bd), 11, 21, bd, &s1[21], &s1[26]);
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[13], bd), ktv_vp9_tx_clamp(in[19], bd), 19, 13, bd, &s1[22], &s1[25]);
    ktv_vp9_dct_rot(ktv_vp9_tx_clamp(in[29], bd), ktv_vp9_tx_clamp(in[3], bd), 3, 29, bd, &s1[23], &s1[24]);

    ktv_vp9_idct16_core(s1, s2, bd);

    for (int k = 0; k < 4; k++) {
        int b = 16 + k * 4;
        s2[b] = ktv_vp9_tx_clamp(s1[b] + s1[b + 1], bd);
        s2[b + 1] = ktv_vp9_tx_clamp(s1[b] - s1[b + 1], bd);
        s2[b + 2] = ktv_vp9_tx_clamp(-s1[b + 2] + s1[b + 3], bd);
        s2[b + 3] = ktv_vp9_tx_clamp(s1[b + 2] + s1[b + 3], bd);
    }
    s1[16] = s2[16]; s1[31] = s2[31];
    ktv_vp9_dct_rot_inv(s2[17], s2[30], 4, 28, bd, &s1[17], &s1[30]);
    ktv_vp9_dct_rot(-s2[18], s2[29], 28, 4, bd, &s1[18], &s1[29]);
    s1[19] = s2[19]; s1[20] = s2[20];
    ktv_vp9_dct_rot_inv(s2[21], s2[26], 20, 12, bd, &s1[21], &s1[26]);
    ktv_vp9_dct_rot(-s2[22], s2[25], 12, 20, bd, &s1[22], &s1[25]);
    s1[23] = s2[23]; s1[24] = s2[24]; s1[27] = s2[27]; s1[28] = s2[28];

    s2[16] = ktv_vp9_tx_clamp(s1[16] + s1[19], bd); s2[17] = ktv_vp9_tx_clamp(s1[17] + s1[18], bd);
    s2[18] = ktv_vp9_tx_clamp(s1[17] - s1[18], bd); s2[19] = ktv_vp9_tx_clamp(s1[16] - s1[19], bd);
    s2[20] = ktv_vp9_tx_clamp(-s1[20] + s1[23], bd); s2[21] = ktv_vp9_tx_clamp(-s1[21] + s1[22], bd);
    s2[22] = ktv_vp9_tx_clamp(s1[21] + s1[22], bd); s2[23] = ktv_vp9_tx_clamp(s1[20] + s1[23], bd);
    s2[24] = ktv_vp9_tx_clamp(s1[24] + s1[27], bd); s2[25] = ktv_vp9_tx_clamp(s1[25] + s1[26], bd);
    s2[26] = ktv_vp9_tx_clamp(s1[25] - s1[26], bd); s2[27] = ktv_vp9_tx_clamp(s1[24] - s1[27], bd);
    s2[28] = ktv_vp9_tx_clamp(-s1[28] + s1[31], bd); s2[29] = ktv_vp9_tx_clamp(-s1[29] + s1[30], bd);
    s2[30] = ktv_vp9_tx_clamp(s1[29] + s1[30], bd); s2[31] = ktv_vp9_tx_clamp(s1[28] + s1[31], bd);

    s1[16] = s2[16]; s1[17] = s2[17];
    ktv_vp9_dct_rot_inv(s2[18], s2[29], 8, 24, bd, &s1[18], &s1[29]);
    ktv_vp9_dct_rot_inv(s2[19], s2[28], 8, 24, bd, &s1[19], &s1[28]);
    ktv_vp9_dct_rot(-s2[20], s2[27], 24, 8, bd, &s1[20], &s1[27]);
    ktv_vp9_dct_rot(-s2[21], s2[26], 24, 8, bd, &s1[21], &s1[26]);
    for (int k = 0; k < 4; k++) s1[22 + k] = s2[22 + k];
    s1[30] = s2[30]; s1[31] = s2[31];

    for (int k = 0; k < 4; k++) {
        s2[16 + k] = ktv_vp9_tx_clamp(s1[16 + k] + s1[23 - k], bd);
        s2[23 - k] = ktv_vp9_tx_clamp(s1[16 + k] - s1[23 - k], bd);
        s2[24 + k] = ktv_vp9_tx_clamp(-s1[24 + k] + s1[31 - k], bd);
        s2[31 - k] = ktv_vp9_tx_clamp(s1[24 + k] + s1[31 - k], bd);
    }
    for (int k = 0; k < 4; k++) {
        s1[16 + k] = s2[16 + k]; s1[28 + k] = s2[28 + k];
        ktv_vp9_dct_half_rot(s2[27 - k] - s2[20 + k], s2[20 + k] + s2[27 - k], bd, &s1[20 + k], &s1[27 - k]);
    }
    for (int k = 0; k < 16; k++) {
        out[k] = ktv_vp9_tx_clamp(s1[k] + s1[31 - k], bd);
        out[31 - k] = ktv_vp9_tx_clamp(s1[k] - s1[31 - k], bd);
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)

KTV_TARGET_AVX2
static inline __m256i ktv_vp9_tx_clamp8_avx2(__m256i v) {
    return _mm256_srai_epi32(_mm256_slli_epi32(v, 16), 16);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_dct_rot8_avx2(
    __m256i a, __m256i b, int ca_i, int cb_i, __m256i *o0, __m256i *o1) {
    const __m256i ca = _mm256_set1_epi32(KTV_VP9_COSPI[ca_i]);
    const __m256i cb = _mm256_set1_epi32(KTV_VP9_COSPI[cb_i]);
    const __m256i rnd = _mm256_set1_epi32(8192);
    __m256i p0 = _mm256_sub_epi32(_mm256_mullo_epi32(a, ca), _mm256_mullo_epi32(b, cb));
    __m256i p1 = _mm256_add_epi32(_mm256_mullo_epi32(a, cb), _mm256_mullo_epi32(b, ca));
    *o0 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(p0, rnd), 14));
    *o1 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(p1, rnd), 14));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_dct_rot_inv8_avx2(
    __m256i a, __m256i b, int ca_i, int cb_i, __m256i *o0, __m256i *o1) {
    const __m256i ca = _mm256_set1_epi32(KTV_VP9_COSPI[ca_i]);
    const __m256i cb = _mm256_set1_epi32(KTV_VP9_COSPI[cb_i]);
    const __m256i rnd = _mm256_set1_epi32(8192);
    __m256i p0 = _mm256_sub_epi32(_mm256_mullo_epi32(b, cb), _mm256_mullo_epi32(a, ca));
    __m256i p1 = _mm256_add_epi32(_mm256_mullo_epi32(a, cb), _mm256_mullo_epi32(b, ca));
    *o0 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(p0, rnd), 14));
    *o1 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(p1, rnd), 14));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_dct_half_rot8_avx2(__m256i s, __m256i d, __m256i *o0, __m256i *o1) {
    const __m256i c16 = _mm256_set1_epi32(KTV_VP9_COSPI[16]);
    const __m256i rnd = _mm256_set1_epi32(8192);
    *o0 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_mullo_epi32(s, c16), rnd), 14));
    *o1 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_mullo_epi32(d, c16), rnd), 14));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_transpose_8x8_i32(__m256i r[8]) {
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

KTV_TARGET_AVX2
static inline void ktv_vp9_idct8_8cols_avx2(__m256i x[8]) {
    for (int k = 0; k < 8; k++) x[k] = ktv_vp9_tx_clamp8_avx2(x[k]);
    __m256i b0, b1, b2, b3, p4, p5, p6, p7, c5, c6;
    ktv_vp9_dct_half_rot8_avx2(_mm256_add_epi32(x[0], x[4]), _mm256_sub_epi32(x[0], x[4]), &b0, &b1);
    ktv_vp9_dct_rot8_avx2(x[2], x[6], 24, 8, &b2, &b3);
    __m256i c0 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(b0, b3));
    __m256i c1 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(b1, b2));
    __m256i c2 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(b1, b2));
    __m256i c3 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(b0, b3));

    ktv_vp9_dct_rot8_avx2(x[1], x[7], 28, 4, &p4, &p7);
    ktv_vp9_dct_rot8_avx2(x[5], x[3], 12, 20, &p5, &p6);
    __m256i q4 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(p4, p5));
    __m256i q5 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(p4, p5));
    __m256i q6 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(p7, p6));
    __m256i q7 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(p6, p7));
    ktv_vp9_dct_half_rot8_avx2(_mm256_sub_epi32(q6, q5), _mm256_add_epi32(q5, q6), &c5, &c6);

    x[0] = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(c0, q7));
    x[1] = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(c1, c6));
    x[2] = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(c2, c5));
    x[3] = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(c3, q4));
    x[4] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(c3, q4));
    x[5] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(c2, c5));
    x[6] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(c1, c6));
    x[7] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(c0, q7));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct8_8cols_4active_avx2(__m256i x[8]) {
    for (int k = 0; k < 4; k++) x[k] = ktv_vp9_tx_clamp8_avx2(x[k]);
    __m256i b0, b2, b3, p4, p7, p5, p6, c5, c6;
    ktv_vp9_dct_half_rot8_avx2(x[0], x[0], &b0, &b0);
    ktv_vp9_dct_rot8_avx2(x[2], _mm256_setzero_si256(), 24, 8, &b2, &b3);
    __m256i c0 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(b0, b3));
    __m256i c1 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(b0, b2));
    __m256i c2 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(b0, b2));
    __m256i c3 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(b0, b3));

    const __m256i z = _mm256_setzero_si256();
    ktv_vp9_dct_rot8_avx2(x[1], z, 28, 4, &p4, &p7);
    ktv_vp9_dct_rot8_avx2(z, x[3], 12, 20, &p5, &p6);
    __m256i q4 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(p4, p5));
    __m256i q5 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(p4, p5));
    __m256i q6 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(p7, p6));
    __m256i q7 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(p6, p7));
    ktv_vp9_dct_half_rot8_avx2(_mm256_sub_epi32(q6, q5), _mm256_add_epi32(q5, q6), &c5, &c6);

    x[0] = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(c0, q7));
    x[1] = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(c1, c6));
    x[2] = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(c2, c5));
    x[3] = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(c3, q4));
    x[4] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(c3, q4));
    x[5] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(c2, c5));
    x[6] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(c1, c6));
    x[7] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(c0, q7));
}

KTV_TARGET_AVX2
static void ktv_vp9_idct8x8_8bit_avx2(uint16_t *plane, int64_t stride, const int32_t *inp, int64_t active_rows) {
    __m256i r[8];
    const __m256i z = _mm256_setzero_si256();
    if (active_rows <= 4) {
        for (int i = 0; i < 4; i++) r[i] = _mm256_loadu_si256((const __m256i *)(inp + i * 8));
        for (int i = 4; i < 8; i++) r[i] = z;
        ktv_vp9_transpose_8x8_i32(r);
        ktv_vp9_idct8_8cols_4active_avx2(r);
        ktv_vp9_transpose_8x8_i32(r);
        ktv_vp9_idct8_8cols_4active_avx2(r);
    } else {
        for (int i = 0; i < 8; i++) r[i] = _mm256_loadu_si256((const __m256i *)(inp + i * 8));
        ktv_vp9_transpose_8x8_i32(r);
        ktv_vp9_idct8_8cols_avx2(r);
        ktv_vp9_transpose_8x8_i32(r);
        ktv_vp9_idct8_8cols_avx2(r);
    }

    const __m256i rnd = _mm256_set1_epi32(16);
    const __m256i vmax = _mm256_set1_epi32(255);
    for (int i = 0; i < 8; i++) {
        __m256i delta = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(r[i], rnd), 5));
        __m128i p16 = _mm_loadu_si128((const __m128i *)(plane + i * stride));
        __m256i p32 = _mm256_cvtepu16_epi32(p16);
        __m256i sum = _mm256_min_epi32(_mm256_max_epi32(_mm256_add_epi32(p32, delta), z), vmax);
        __m256i packed = _mm256_packus_epi32(sum, z);
        __m128i lo = _mm256_castsi256_si128(packed);
        __m128i hi = _mm256_extracti128_si256(packed, 1);
        _mm_storeu_si128((__m128i *)(plane + i * stride), _mm_unpacklo_epi64(lo, hi));
    }
}

KTV_TARGET_AVX2
static inline __m256i ktv_vp9_tx_clamp8_bd_avx2(__m256i v, int32_t bd) {
    const int32_t lim = 1 << (bd + 7);
    return _mm256_max_epi32(_mm256_set1_epi32(-lim), _mm256_min_epi32(_mm256_set1_epi32(lim - 1), v));
}

KTV_TARGET_AVX2
static inline __m256i ktv_vp9_sra14_round8_bd_avx2(__m256i ev64, __m256i od64, int32_t bd) {
    const __m256i bias64 = _mm256_set1_epi64x((1LL << 34) + 8192LL);
    const __m256i unbias32 = _mm256_set1_epi32(1 << 20);
    __m256i e = _mm256_srli_epi64(_mm256_add_epi64(ev64, bias64), 14);
    __m256i o = _mm256_srli_epi64(_mm256_add_epi64(od64, bias64), 14);
    __m256i comb = _mm256_blend_epi32(e, _mm256_slli_epi64(o, 32), 0xAA);
    return ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(comb, unbias32), bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_dct_rot8_bd_avx2(
    __m256i a, __m256i b, int ca_i, int cb_i, int32_t bd, __m256i *o0, __m256i *o1) {
    const __m256i ca = _mm256_set1_epi64x(KTV_VP9_COSPI[ca_i]);
    const __m256i cb = _mm256_set1_epi64x(KTV_VP9_COSPI[cb_i]);
    __m256i a_od = _mm256_srli_epi64(a, 32);
    __m256i b_od = _mm256_srli_epi64(b, 32);
    __m256i e0 = _mm256_sub_epi64(_mm256_mul_epi32(a, ca), _mm256_mul_epi32(b, cb));
    __m256i od0 = _mm256_sub_epi64(_mm256_mul_epi32(a_od, ca), _mm256_mul_epi32(b_od, cb));
    __m256i e1 = _mm256_add_epi64(_mm256_mul_epi32(a, cb), _mm256_mul_epi32(b, ca));
    __m256i od1 = _mm256_add_epi64(_mm256_mul_epi32(a_od, cb), _mm256_mul_epi32(b_od, ca));
    *o0 = ktv_vp9_sra14_round8_bd_avx2(e0, od0, bd);
    *o1 = ktv_vp9_sra14_round8_bd_avx2(e1, od1, bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_dct_rot_inv8_bd_avx2(
    __m256i a, __m256i b, int ca_i, int cb_i, int32_t bd, __m256i *o0, __m256i *o1) {
    const __m256i ca = _mm256_set1_epi64x(KTV_VP9_COSPI[ca_i]);
    const __m256i cb = _mm256_set1_epi64x(KTV_VP9_COSPI[cb_i]);
    __m256i a_od = _mm256_srli_epi64(a, 32);
    __m256i b_od = _mm256_srli_epi64(b, 32);
    __m256i e0 = _mm256_sub_epi64(_mm256_mul_epi32(b, cb), _mm256_mul_epi32(a, ca));
    __m256i od0 = _mm256_sub_epi64(_mm256_mul_epi32(b_od, cb), _mm256_mul_epi32(a_od, ca));
    __m256i e1 = _mm256_add_epi64(_mm256_mul_epi32(a, cb), _mm256_mul_epi32(b, ca));
    __m256i od1 = _mm256_add_epi64(_mm256_mul_epi32(a_od, cb), _mm256_mul_epi32(b_od, ca));
    *o0 = ktv_vp9_sra14_round8_bd_avx2(e0, od0, bd);
    *o1 = ktv_vp9_sra14_round8_bd_avx2(e1, od1, bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_dct_half_rot8_bd_avx2(
    __m256i s, __m256i d, int32_t bd, __m256i *o0, __m256i *o1) {
    const __m256i c16 = _mm256_set1_epi64x(KTV_VP9_COSPI[16]);
    __m256i e0 = _mm256_mul_epi32(s, c16);
    __m256i od0 = _mm256_mul_epi32(_mm256_srli_epi64(s, 32), c16);
    __m256i e1 = _mm256_mul_epi32(d, c16);
    __m256i od1 = _mm256_mul_epi32(_mm256_srli_epi64(d, 32), c16);
    *o0 = ktv_vp9_sra14_round8_bd_avx2(e0, od0, bd);
    *o1 = ktv_vp9_sra14_round8_bd_avx2(e1, od1, bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_transpose_4x4_i32(__m128i r[4]) {
    __m128i t0 = _mm_unpacklo_epi32(r[0], r[1]);
    __m128i t1 = _mm_unpackhi_epi32(r[0], r[1]);
    __m128i t2 = _mm_unpacklo_epi32(r[2], r[3]);
    __m128i t3 = _mm_unpackhi_epi32(r[2], r[3]);
    r[0] = _mm_unpacklo_epi64(t0, t2);
    r[1] = _mm_unpackhi_epi64(t0, t2);
    r[2] = _mm_unpacklo_epi64(t1, t3);
    r[3] = _mm_unpackhi_epi64(t1, t3);
}

KTV_TARGET_AVX2
static void ktv_vp9_idct4x4_avx2(uint16_t *plane, int64_t stride, const int32_t *inp, int32_t bd) {
    __m128i r[4];
    for (int i = 0; i < 4; i++) r[i] = _mm_loadu_si128((const __m128i *)(inp + i * 4));
    ktv_vp9_transpose_4x4_i32(r);
    __m256i z = _mm256_setzero_si256();
    __m256i v0 = _mm256_inserti128_si256(z, r[0], 0);
    __m256i v1 = _mm256_inserti128_si256(z, r[1], 0);
    __m256i v2 = _mm256_inserti128_si256(z, r[2], 0);
    __m256i v3 = _mm256_inserti128_si256(z, r[3], 0);
    for (int pass = 0; pass < 2; pass++) {
        if (bd <= 8) {
            v0 = ktv_vp9_tx_clamp8_avx2(v0);
            v1 = ktv_vp9_tx_clamp8_avx2(v1);
            v2 = ktv_vp9_tx_clamp8_avx2(v2);
            v3 = ktv_vp9_tx_clamp8_avx2(v3);
            __m256i s0, s1, s2, s3;
            ktv_vp9_dct_half_rot8_avx2(_mm256_add_epi32(v0, v2), _mm256_sub_epi32(v0, v2), &s0, &s1);
            ktv_vp9_dct_rot8_avx2(v1, v3, 24, 8, &s2, &s3);
            v0 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(s0, s3));
            v1 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(s1, s2));
            v2 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(s1, s2));
            v3 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(s0, s3));
        } else {
            v0 = ktv_vp9_tx_clamp8_bd_avx2(v0, bd);
            v1 = ktv_vp9_tx_clamp8_bd_avx2(v1, bd);
            v2 = ktv_vp9_tx_clamp8_bd_avx2(v2, bd);
            v3 = ktv_vp9_tx_clamp8_bd_avx2(v3, bd);
            __m256i s0, s1, s2, s3;
            ktv_vp9_dct_half_rot8_bd_avx2(_mm256_add_epi32(v0, v2), _mm256_sub_epi32(v0, v2), bd, &s0, &s1);
            ktv_vp9_dct_rot8_bd_avx2(v1, v3, 24, 8, bd, &s2, &s3);
            v0 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s0, s3), bd);
            v1 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1, s2), bd);
            v2 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1, s2), bd);
            v3 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s0, s3), bd);
        }
        if (pass == 0) {
            r[0] = _mm256_castsi256_si128(v0);
            r[1] = _mm256_castsi256_si128(v1);
            r[2] = _mm256_castsi256_si128(v2);
            r[3] = _mm256_castsi256_si128(v3);
            ktv_vp9_transpose_4x4_i32(r);
            v0 = _mm256_inserti128_si256(z, r[0], 0);
            v1 = _mm256_inserti128_si256(z, r[1], 0);
            v2 = _mm256_inserti128_si256(z, r[2], 0);
            v3 = _mm256_inserti128_si256(z, r[3], 0);
        }
    }
    const __m128i zero128 = _mm_setzero_si128();
    const __m128i vmax = _mm_set1_epi32((1 << bd) - 1);
    const __m256i rnd8 = _mm256_set1_epi32(8);
    __m128i out4[4];
    if (bd <= 8) {
        out4[0] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(v0, rnd8), 4)));
        out4[1] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(v1, rnd8), 4)));
        out4[2] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(v2, rnd8), 4)));
        out4[3] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(v3, rnd8), 4)));
    } else {
        out4[0] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_srai_epi32(_mm256_add_epi32(v0, rnd8), 4), bd));
        out4[1] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_srai_epi32(_mm256_add_epi32(v1, rnd8), 4), bd));
        out4[2] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_srai_epi32(_mm256_add_epi32(v2, rnd8), 4), bd));
        out4[3] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_srai_epi32(_mm256_add_epi32(v3, rnd8), 4), bd));
    }
    for (int i = 0; i < 4; i++) {
        __m128i p16 = _mm_loadl_epi64((const __m128i *)(plane + i * stride));
        __m128i p32 = _mm_cvtepu16_epi32(p16);
        __m128i sum = _mm_min_epi32(_mm_max_epi32(_mm_add_epi32(p32, out4[i]), zero128), vmax);
        _mm_storel_epi64((__m128i *)(plane + i * stride), _mm_packus_epi32(sum, zero128));
    }
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct8_8cols_bd_avx2(__m256i x[8], int32_t bd) {
    if (bd <= 8) { ktv_vp9_idct8_8cols_avx2(x); return; }
    for (int k = 0; k < 8; k++) x[k] = ktv_vp9_tx_clamp8_bd_avx2(x[k], bd);
    __m256i b0, b1, b2, b3, p4, p5, p6, p7, c5, c6;
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_add_epi32(x[0], x[4]), _mm256_sub_epi32(x[0], x[4]), bd, &b0, &b1);
    ktv_vp9_dct_rot8_bd_avx2(x[2], x[6], 24, 8, bd, &b2, &b3);
    __m256i c0 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(b0, b3), bd);
    __m256i c1 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(b1, b2), bd);
    __m256i c2 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(b1, b2), bd);
    __m256i c3 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(b0, b3), bd);

    ktv_vp9_dct_rot8_bd_avx2(x[1], x[7], 28, 4, bd, &p4, &p7);
    ktv_vp9_dct_rot8_bd_avx2(x[5], x[3], 12, 20, bd, &p5, &p6);
    __m256i q4 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(p4, p5), bd);
    __m256i q5 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(p4, p5), bd);
    __m256i q6 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(p7, p6), bd);
    __m256i q7 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(p6, p7), bd);
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_sub_epi32(q6, q5), _mm256_add_epi32(q5, q6), bd, &c5, &c6);

    x[0] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(c0, q7), bd);
    x[1] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(c1, c6), bd);
    x[2] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(c2, c5), bd);
    x[3] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(c3, q4), bd);
    x[4] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(c3, q4), bd);
    x[5] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(c2, c5), bd);
    x[6] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(c1, c6), bd);
    x[7] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(c0, q7), bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_store_add_8cols_avx2(
    uint16_t *plane, int64_t stride, int64_t n, const __m256i *rows, int32_t shift, int32_t bd) {
    const __m256i rnd = _mm256_set1_epi32(1 << (shift - 1));
    const __m256i z = _mm256_setzero_si256();
    const __m256i vmax = _mm256_set1_epi32((1 << bd) - 1);
    for (int64_t i = 0; i < n; i++) {
        __m256i sh = _mm256_srai_epi32(_mm256_add_epi32(rows[i], rnd), shift);
        __m256i delta = (bd <= 8) ? ktv_vp9_tx_clamp8_avx2(sh) : ktv_vp9_tx_clamp8_bd_avx2(sh, bd);
        __m128i p16 = _mm_loadu_si128((const __m128i *)(plane + i * stride));
        __m256i p32 = _mm256_cvtepu16_epi32(p16);
        __m256i sum = _mm256_min_epi32(_mm256_max_epi32(_mm256_add_epi32(p32, delta), z), vmax);
        __m256i packed = _mm256_packus_epi32(sum, z);
        __m128i lo = _mm256_castsi256_si128(packed);
        __m128i hi = _mm256_extracti128_si256(packed, 1);
        _mm_storeu_si128((__m128i *)(plane + i * stride), _mm_unpacklo_epi64(lo, hi));
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_idct8x8_bd_avx2(uint16_t *plane, int64_t stride, const int32_t *inp, int64_t active_rows, int32_t bd) {
    __m256i r[8];
    const __m256i z = _mm256_setzero_si256();
    if (active_rows <= 4) {
        for (int i = 0; i < 4; i++) r[i] = _mm256_loadu_si256((const __m256i *)(inp + i * 8));
        for (int i = 4; i < 8; i++) r[i] = z;
    } else {
        for (int i = 0; i < 8; i++) r[i] = _mm256_loadu_si256((const __m256i *)(inp + i * 8));
    }
    ktv_vp9_transpose_8x8_i32(r);
    ktv_vp9_idct8_8cols_bd_avx2(r, bd);
    ktv_vp9_transpose_8x8_i32(r);
    ktv_vp9_idct8_8cols_bd_avx2(r, bd);
    ktv_vp9_store_add_8cols_avx2(plane, stride, 8, r, 5, bd);
}

KTV_TARGET_AVX2
static inline __m256i ktv_vp9_sra14_round8_bd_wide_avx2(__m256i ev64, __m256i od64, int32_t bd) {
    // Defense(i64-bias): bd=12 IADST intermediate reaches ~2.43e10, exceeding the 1<<34 IDCT bias.
    // Cost: none on the hot path; identical instruction count with a 1<<36 bias and 1<<22 unbias.
    const __m256i bias64 = _mm256_set1_epi64x((1LL << 36) + 8192LL);
    const __m256i unbias32 = _mm256_set1_epi32(1 << 22);
    __m256i e = _mm256_srli_epi64(_mm256_add_epi64(ev64, bias64), 14);
    __m256i o = _mm256_srli_epi64(_mm256_add_epi64(od64, bias64), 14);
    __m256i comb = _mm256_blend_epi32(e, _mm256_slli_epi64(o, 32), 0xAA);
    return ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(comb, unbias32), bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct4_4cols_u8_avx2(__m128i r[4]) {
    const __m256i z = _mm256_setzero_si256();
    __m256i v0 = ktv_vp9_tx_clamp8_avx2(_mm256_inserti128_si256(z, r[0], 0));
    __m256i v1 = ktv_vp9_tx_clamp8_avx2(_mm256_inserti128_si256(z, r[1], 0));
    __m256i v2 = ktv_vp9_tx_clamp8_avx2(_mm256_inserti128_si256(z, r[2], 0));
    __m256i v3 = ktv_vp9_tx_clamp8_avx2(_mm256_inserti128_si256(z, r[3], 0));
    __m256i s0, s1, s2, s3;
    ktv_vp9_dct_half_rot8_avx2(_mm256_add_epi32(v0, v2), _mm256_sub_epi32(v0, v2), &s0, &s1);
    ktv_vp9_dct_rot8_avx2(v1, v3, 24, 8, &s2, &s3);
    r[0] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(s0, s3)));
    r[1] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(s1, s2)));
    r[2] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(s1, s2)));
    r[3] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(s0, s3)));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct4_4cols_bd_avx2(__m128i r[4], int32_t bd) {
    const __m256i z = _mm256_setzero_si256();
    __m256i v0 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_inserti128_si256(z, r[0], 0), bd);
    __m256i v1 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_inserti128_si256(z, r[1], 0), bd);
    __m256i v2 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_inserti128_si256(z, r[2], 0), bd);
    __m256i v3 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_inserti128_si256(z, r[3], 0), bd);
    __m256i s0, s1, s2, s3;
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_add_epi32(v0, v2), _mm256_sub_epi32(v0, v2), bd, &s0, &s1);
    ktv_vp9_dct_rot8_bd_avx2(v1, v3, 24, 8, bd, &s2, &s3);
    r[0] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s0, s3), bd));
    r[1] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1, s2), bd));
    r[2] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1, s2), bd));
    r[3] = _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s0, s3), bd));
}

KTV_TARGET_AVX2
static inline __m128i ktv_vp9_tx_clamp4_u8_avx2(__m128i v) {
    return _mm_srai_epi32(_mm_slli_epi32(v, 16), 16);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_iadst4_4cols_u8_avx2(__m128i r[4]) {
    // Defense(i32-iadst4): |s0|, |s1|, |s0+s1| <= 30424*32768 and |s3| <= 13377*32768, so ((s0+s1)-s3)+8192 fits in i32.
    // Cost: none; avoids 64-bit widening on 8-bit 4x4 ADST blocks.
    const __m128i k1 = _mm_set1_epi32(5283), k2 = _mm_set1_epi32(9929);
    const __m128i k3 = _mm_set1_epi32(13377), k4 = _mm_set1_epi32(15212);
    const __m128i rnd = _mm_set1_epi32(8192);
    __m128i x0 = ktv_vp9_tx_clamp4_u8_avx2(r[0]);
    __m128i x1 = ktv_vp9_tx_clamp4_u8_avx2(r[1]);
    __m128i x2 = ktv_vp9_tx_clamp4_u8_avx2(r[2]);
    __m128i x3 = ktv_vp9_tx_clamp4_u8_avx2(r[3]);
    __m128i s0 = _mm_add_epi32(_mm_add_epi32(_mm_mullo_epi32(k1, x0), _mm_mullo_epi32(k4, x2)), _mm_mullo_epi32(k2, x3));
    __m128i s1 = _mm_sub_epi32(_mm_sub_epi32(_mm_mullo_epi32(k2, x0), _mm_mullo_epi32(k1, x2)), _mm_mullo_epi32(k4, x3));
    __m128i s3 = _mm_mullo_epi32(k3, x1);
    __m128i w7 = ktv_vp9_tx_clamp4_u8_avx2(_mm_add_epi32(_mm_sub_epi32(x0, x2), x3));
    __m128i s2 = _mm_mullo_epi32(k3, w7);
    r[0] = ktv_vp9_tx_clamp4_u8_avx2(_mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(s0, s3), rnd), 14));
    r[1] = ktv_vp9_tx_clamp4_u8_avx2(_mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(s1, s3), rnd), 14));
    r[2] = ktv_vp9_tx_clamp4_u8_avx2(_mm_srai_epi32(_mm_add_epi32(s2, rnd), 14));
    r[3] = ktv_vp9_tx_clamp4_u8_avx2(_mm_srai_epi32(_mm_add_epi32(_mm_sub_epi32(_mm_add_epi32(s0, s1), s3), rnd), 14));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_iadst4_4cols_bd_avx2(__m128i r[4], int32_t bd) {
    const __m256i z = _mm256_setzero_si256();
    const __m256i k1 = _mm256_set1_epi64x(5283), k2 = _mm256_set1_epi64x(9929);
    const __m256i k3 = _mm256_set1_epi64x(13377), k4 = _mm256_set1_epi64x(15212);
    __m256i x0 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_inserti128_si256(z, r[0], 0), bd);
    __m256i x1 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_inserti128_si256(z, r[1], 0), bd);
    __m256i x2 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_inserti128_si256(z, r[2], 0), bd);
    __m256i x3 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_inserti128_si256(z, r[3], 0), bd);
    __m256i w7 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(_mm256_sub_epi32(x0, x2), x3), bd);
    __m256i x0o = _mm256_srli_epi64(x0, 32), x1o = _mm256_srli_epi64(x1, 32);
    __m256i x2o = _mm256_srli_epi64(x2, 32), x3o = _mm256_srli_epi64(x3, 32), w7o = _mm256_srli_epi64(w7, 32);
    __m256i s0e = _mm256_add_epi64(_mm256_add_epi64(_mm256_mul_epi32(k1, x0), _mm256_mul_epi32(k4, x2)), _mm256_mul_epi32(k2, x3));
    __m256i s0o = _mm256_add_epi64(_mm256_add_epi64(_mm256_mul_epi32(k1, x0o), _mm256_mul_epi32(k4, x2o)), _mm256_mul_epi32(k2, x3o));
    __m256i s1e = _mm256_sub_epi64(_mm256_sub_epi64(_mm256_mul_epi32(k2, x0), _mm256_mul_epi32(k1, x2)), _mm256_mul_epi32(k4, x3));
    __m256i s1o = _mm256_sub_epi64(_mm256_sub_epi64(_mm256_mul_epi32(k2, x0o), _mm256_mul_epi32(k1, x2o)), _mm256_mul_epi32(k4, x3o));
    __m256i s3e = _mm256_mul_epi32(k3, x1), s3o = _mm256_mul_epi32(k3, x1o);
    __m256i s2e = _mm256_mul_epi32(k3, w7), s2o = _mm256_mul_epi32(k3, w7o);
    r[0] = _mm256_castsi256_si128(ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_add_epi64(s0e, s3e), _mm256_add_epi64(s0o, s3o), bd));
    r[1] = _mm256_castsi256_si128(ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_add_epi64(s1e, s3e), _mm256_add_epi64(s1o, s3o), bd));
    r[2] = _mm256_castsi256_si128(ktv_vp9_sra14_round8_bd_wide_avx2(s2e, s2o, bd));
    r[3] = _mm256_castsi256_si128(ktv_vp9_sra14_round8_bd_wide_avx2(
        _mm256_sub_epi64(_mm256_add_epi64(s0e, s1e), s3e), _mm256_sub_epi64(_mm256_add_epi64(s0o, s1o), s3o), bd));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_adst_pair8_raw_u8_avx2(
    __m256i a, __m256i b, int ca_i, int cb_i, __m256i *o0, __m256i *o1) {
    const __m256i ca = _mm256_set1_epi32(KTV_VP9_COSPI[ca_i]);
    const __m256i cb = _mm256_set1_epi32(KTV_VP9_COSPI[cb_i]);
    *o0 = _mm256_add_epi32(_mm256_mullo_epi32(a, ca), _mm256_mullo_epi32(b, cb));
    *o1 = _mm256_sub_epi32(_mm256_mullo_epi32(a, cb), _mm256_mullo_epi32(b, ca));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_adst_pair8_rev_raw_u8_avx2(
    __m256i a, __m256i b, int ca_i, int cb_i, __m256i *o0, __m256i *o1) {
    const __m256i ca = _mm256_set1_epi32(KTV_VP9_COSPI[ca_i]);
    const __m256i cb = _mm256_set1_epi32(KTV_VP9_COSPI[cb_i]);
    *o0 = _mm256_sub_epi32(_mm256_mullo_epi32(b, cb), _mm256_mullo_epi32(a, ca));
    *o1 = _mm256_add_epi32(_mm256_mullo_epi32(a, cb), _mm256_mullo_epi32(b, ca));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_iadst8_8cols_u8_avx2(__m256i x[8]) {
    // Defense(i32-iadst8): max |s_i| <= 23170*32768 = 759M, so |s_i +- s_j + 8192| <= 1.52e9 < 2^31.
    // Cost: none; avoids 64-bit widening on 8-bit 8x8 ADST blocks.
    const __m256i rnd = _mm256_set1_epi32(8192);
    const __m256i zero = _mm256_setzero_si256();
    __m256i i0 = ktv_vp9_tx_clamp8_avx2(x[7]), i1 = ktv_vp9_tx_clamp8_avx2(x[0]);
    __m256i i2 = ktv_vp9_tx_clamp8_avx2(x[5]), i3 = ktv_vp9_tx_clamp8_avx2(x[2]);
    __m256i i4 = ktv_vp9_tx_clamp8_avx2(x[3]), i5 = ktv_vp9_tx_clamp8_avx2(x[4]);
    __m256i i6 = ktv_vp9_tx_clamp8_avx2(x[1]), i7 = ktv_vp9_tx_clamp8_avx2(x[6]);
    __m256i s0, s1, s2, s3, s4, s5, s6, s7, r4, r5, r6, r7;
    ktv_vp9_adst_pair8_raw_u8_avx2(i0, i1, 2, 30, &s0, &s1);
    ktv_vp9_adst_pair8_raw_u8_avx2(i2, i3, 10, 22, &s2, &s3);
    ktv_vp9_adst_pair8_raw_u8_avx2(i4, i5, 18, 14, &s4, &s5);
    ktv_vp9_adst_pair8_raw_u8_avx2(i6, i7, 26, 6, &s6, &s7);
    __m256i a0 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(s0, s4), rnd), 14));
    __m256i a1 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(s1, s5), rnd), 14));
    __m256i a2 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(s2, s6), rnd), 14));
    __m256i a3 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(s3, s7), rnd), 14));
    __m256i a4 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_sub_epi32(s0, s4), rnd), 14));
    __m256i a5 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_sub_epi32(s1, s5), rnd), 14));
    __m256i a6 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_sub_epi32(s2, s6), rnd), 14));
    __m256i a7 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_sub_epi32(s3, s7), rnd), 14));
    ktv_vp9_adst_pair8_raw_u8_avx2(a4, a5, 8, 24, &r4, &r5);
    ktv_vp9_adst_pair8_rev_raw_u8_avx2(a6, a7, 24, 8, &r6, &r7);
    __m256i y0 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(a0, a2));
    __m256i y1 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(a1, a3));
    __m256i d02 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(a0, a2));
    __m256i d13 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(a1, a3));
    __m256i y2, y3, y6, y7;
    ktv_vp9_dct_half_rot8_avx2(_mm256_add_epi32(d02, d13), _mm256_sub_epi32(d02, d13), &y2, &y3);
    __m256i y4 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(r4, r6), rnd), 14));
    __m256i y5 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(r5, r7), rnd), 14));
    __m256i t6 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_sub_epi32(r4, r6), rnd), 14));
    __m256i t7 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(_mm256_sub_epi32(r5, r7), rnd), 14));
    ktv_vp9_dct_half_rot8_avx2(_mm256_add_epi32(t6, t7), _mm256_sub_epi32(t6, t7), &y6, &y7);
    x[0] = y0; x[1] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(zero, y4));
    x[2] = y6; x[3] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(zero, y2));
    x[4] = y3; x[5] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(zero, y7));
    x[6] = y5; x[7] = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(zero, y1));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_adst_pair8_raw_bd_avx2(
    __m256i a, __m256i b, int ca_i, int cb_i,
    __m256i *e0, __m256i *o0, __m256i *e1, __m256i *o1) {
    const __m256i ca = _mm256_set1_epi64x(KTV_VP9_COSPI[ca_i]);
    const __m256i cb = _mm256_set1_epi64x(KTV_VP9_COSPI[cb_i]);
    __m256i ao = _mm256_srli_epi64(a, 32), bo = _mm256_srli_epi64(b, 32);
    *e0 = _mm256_add_epi64(_mm256_mul_epi32(a, ca), _mm256_mul_epi32(b, cb));
    *o0 = _mm256_add_epi64(_mm256_mul_epi32(ao, ca), _mm256_mul_epi32(bo, cb));
    *e1 = _mm256_sub_epi64(_mm256_mul_epi32(a, cb), _mm256_mul_epi32(b, ca));
    *o1 = _mm256_sub_epi64(_mm256_mul_epi32(ao, cb), _mm256_mul_epi32(bo, ca));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_adst_pair8_rev_raw_bd_avx2(
    __m256i a, __m256i b, int ca_i, int cb_i,
    __m256i *e0, __m256i *o0, __m256i *e1, __m256i *o1) {
    const __m256i ca = _mm256_set1_epi64x(KTV_VP9_COSPI[ca_i]);
    const __m256i cb = _mm256_set1_epi64x(KTV_VP9_COSPI[cb_i]);
    __m256i ao = _mm256_srli_epi64(a, 32), bo = _mm256_srli_epi64(b, 32);
    *e0 = _mm256_sub_epi64(_mm256_mul_epi32(b, cb), _mm256_mul_epi32(a, ca));
    *o0 = _mm256_sub_epi64(_mm256_mul_epi32(bo, cb), _mm256_mul_epi32(ao, ca));
    *e1 = _mm256_add_epi64(_mm256_mul_epi32(a, cb), _mm256_mul_epi32(b, ca));
    *o1 = _mm256_add_epi64(_mm256_mul_epi32(ao, cb), _mm256_mul_epi32(bo, ca));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_iadst8_8cols_bd_avx2(__m256i x[8], int32_t bd) {
    const __m256i zero = _mm256_setzero_si256();
    __m256i i0 = ktv_vp9_tx_clamp8_bd_avx2(x[7], bd), i1 = ktv_vp9_tx_clamp8_bd_avx2(x[0], bd);
    __m256i i2 = ktv_vp9_tx_clamp8_bd_avx2(x[5], bd), i3 = ktv_vp9_tx_clamp8_bd_avx2(x[2], bd);
    __m256i i4 = ktv_vp9_tx_clamp8_bd_avx2(x[3], bd), i5 = ktv_vp9_tx_clamp8_bd_avx2(x[4], bd);
    __m256i i6 = ktv_vp9_tx_clamp8_bd_avx2(x[1], bd), i7 = ktv_vp9_tx_clamp8_bd_avx2(x[6], bd);
    __m256i s0e, s0o, s1e, s1o, s2e, s2o, s3e, s3o, s4e, s4o, s5e, s5o, s6e, s6o, s7e, s7o;
    ktv_vp9_adst_pair8_raw_bd_avx2(i0, i1, 2, 30, &s0e, &s0o, &s1e, &s1o);
    ktv_vp9_adst_pair8_raw_bd_avx2(i2, i3, 10, 22, &s2e, &s2o, &s3e, &s3o);
    ktv_vp9_adst_pair8_raw_bd_avx2(i4, i5, 18, 14, &s4e, &s4o, &s5e, &s5o);
    ktv_vp9_adst_pair8_raw_bd_avx2(i6, i7, 26, 6, &s6e, &s6o, &s7e, &s7o);
    __m256i a0 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_add_epi64(s0e, s4e), _mm256_add_epi64(s0o, s4o), bd);
    __m256i a1 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_add_epi64(s1e, s5e), _mm256_add_epi64(s1o, s5o), bd);
    __m256i a2 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_add_epi64(s2e, s6e), _mm256_add_epi64(s2o, s6o), bd);
    __m256i a3 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_add_epi64(s3e, s7e), _mm256_add_epi64(s3o, s7o), bd);
    __m256i a4 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_sub_epi64(s0e, s4e), _mm256_sub_epi64(s0o, s4o), bd);
    __m256i a5 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_sub_epi64(s1e, s5e), _mm256_sub_epi64(s1o, s5o), bd);
    __m256i a6 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_sub_epi64(s2e, s6e), _mm256_sub_epi64(s2o, s6o), bd);
    __m256i a7 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_sub_epi64(s3e, s7e), _mm256_sub_epi64(s3o, s7o), bd);
    __m256i r4e, r4o, r5e, r5o, r6e, r6o, r7e, r7o;
    ktv_vp9_adst_pair8_raw_bd_avx2(a4, a5, 8, 24, &r4e, &r4o, &r5e, &r5o);
    ktv_vp9_adst_pair8_rev_raw_bd_avx2(a6, a7, 24, 8, &r6e, &r6o, &r7e, &r7o);
    __m256i y0 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(a0, a2), bd);
    __m256i y1 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(a1, a3), bd);
    __m256i d02 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(a0, a2), bd);
    __m256i d13 = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(a1, a3), bd);
    __m256i y2, y3, y6, y7;
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_add_epi32(d02, d13), _mm256_sub_epi32(d02, d13), bd, &y2, &y3);
    __m256i y4 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_add_epi64(r4e, r6e), _mm256_add_epi64(r4o, r6o), bd);
    __m256i y5 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_add_epi64(r5e, r7e), _mm256_add_epi64(r5o, r7o), bd);
    __m256i t6 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_sub_epi64(r4e, r6e), _mm256_sub_epi64(r4o, r6o), bd);
    __m256i t7 = ktv_vp9_sra14_round8_bd_wide_avx2(_mm256_sub_epi64(r5e, r7e), _mm256_sub_epi64(r5o, r7o), bd);
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_add_epi32(t6, t7), _mm256_sub_epi32(t6, t7), bd, &y6, &y7);
    x[0] = y0; x[1] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(zero, y4), bd);
    x[2] = y6; x[3] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(zero, y2), bd);
    x[4] = y3; x[5] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(zero, y7), bd);
    x[6] = y5; x[7] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(zero, y1), bd);
}

KTV_TARGET_AVX2
static void ktv_vp9_txfm4x4_type_u16_avx2(
    uint16_t *plane, int64_t stride, const int32_t *inp, int32_t tx_type, int32_t bd) {
    __m128i r[4];
    for (int i = 0; i < 4; i++) r[i] = _mm_loadu_si128((const __m128i *)(inp + i * 4));
    ktv_vp9_transpose_4x4_i32(r);
    if (bd <= 8) {
        if (tx_type & 2) ktv_vp9_iadst4_4cols_u8_avx2(r); else ktv_vp9_idct4_4cols_u8_avx2(r);
        ktv_vp9_transpose_4x4_i32(r);
        if (tx_type & 1) ktv_vp9_iadst4_4cols_u8_avx2(r); else ktv_vp9_idct4_4cols_u8_avx2(r);
    } else {
        if (tx_type & 2) ktv_vp9_iadst4_4cols_bd_avx2(r, bd); else ktv_vp9_idct4_4cols_bd_avx2(r, bd);
        ktv_vp9_transpose_4x4_i32(r);
        if (tx_type & 1) ktv_vp9_iadst4_4cols_bd_avx2(r, bd); else ktv_vp9_idct4_4cols_bd_avx2(r, bd);
    }
    const __m128i rnd = _mm_set1_epi32(8), z = _mm_setzero_si128();
    const __m128i vmax = _mm_set1_epi32((1 << bd) - 1);
    const __m128i lim = _mm_set1_epi32((1 << (bd + 7)) - 1), nlim = _mm_set1_epi32(-(1 << (bd + 7)));
    for (int i = 0; i < 4; i++) {
        __m128i sh = _mm_srai_epi32(_mm_add_epi32(r[i], rnd), 4);
        __m128i delta = (bd <= 8) ? ktv_vp9_tx_clamp4_u8_avx2(sh) : _mm_max_epi32(nlim, _mm_min_epi32(lim, sh));
        __m128i p32 = _mm_cvtepu16_epi32(_mm_loadl_epi64((const __m128i *)(plane + i * stride)));
        __m128i sum = _mm_min_epi32(_mm_max_epi32(_mm_add_epi32(p32, delta), z), vmax);
        _mm_storel_epi64((__m128i *)(plane + i * stride), _mm_packus_epi32(sum, z));
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_txfm8x8_type_u16_avx2(
    uint16_t *plane, int64_t stride, const int32_t *inp, int32_t tx_type, int32_t bd) {
    __m256i r[8];
    for (int i = 0; i < 8; i++) r[i] = _mm256_loadu_si256((const __m256i *)(inp + i * 8));
    ktv_vp9_transpose_8x8_i32(r);
    if (bd <= 8) {
        if (tx_type & 2) ktv_vp9_iadst8_8cols_u8_avx2(r); else ktv_vp9_idct8_8cols_avx2(r);
        ktv_vp9_transpose_8x8_i32(r);
        if (tx_type & 1) ktv_vp9_iadst8_8cols_u8_avx2(r); else ktv_vp9_idct8_8cols_avx2(r);
    } else {
        if (tx_type & 2) ktv_vp9_iadst8_8cols_bd_avx2(r, bd); else ktv_vp9_idct8_8cols_bd_avx2(r, bd);
        ktv_vp9_transpose_8x8_i32(r);
        if (tx_type & 1) ktv_vp9_iadst8_8cols_bd_avx2(r, bd); else ktv_vp9_idct8_8cols_bd_avx2(r, bd);
    }
    ktv_vp9_store_add_8cols_avx2(plane, stride, 8, r, 5, bd);
}

#define KTV_VP9_IDCT16_CORE_BODY(CLAMP, ROT, ROT_INV, HALF_ROT) \
    do { \
        const __m256i zero = _mm256_setzero_si256(); \
        for (int k = 0; k < 8; k++) s2[k] = s1[k]; \
        ROT(s1[8], s1[15], 30, 2, &s2[8], &s2[15]); \
        ROT(s1[9], s1[14], 14, 18, &s2[9], &s2[14]); \
        ROT(s1[10], s1[13], 22, 10, &s2[10], &s2[13]); \
        ROT(s1[11], s1[12], 6, 26, &s2[11], &s2[12]); \
        for (int k = 0; k < 4; k++) s1[k] = s2[k]; \
        ROT(s2[4], s2[7], 28, 4, &s1[4], &s1[7]); \
        ROT(s2[5], s2[6], 12, 20, &s1[5], &s1[6]); \
        s1[8] = CLAMP(_mm256_add_epi32(s2[8], s2[9])); \
        s1[9] = CLAMP(_mm256_sub_epi32(s2[8], s2[9])); \
        s1[10] = CLAMP(_mm256_sub_epi32(s2[11], s2[10])); \
        s1[11] = CLAMP(_mm256_add_epi32(s2[10], s2[11])); \
        s1[12] = CLAMP(_mm256_add_epi32(s2[12], s2[13])); \
        s1[13] = CLAMP(_mm256_sub_epi32(s2[12], s2[13])); \
        s1[14] = CLAMP(_mm256_sub_epi32(s2[15], s2[14])); \
        s1[15] = CLAMP(_mm256_add_epi32(s2[14], s2[15])); \
        HALF_ROT(_mm256_add_epi32(s1[0], s1[1]), _mm256_sub_epi32(s1[0], s1[1]), &s2[0], &s2[1]); \
        ROT(s1[2], s1[3], 24, 8, &s2[2], &s2[3]); \
        s2[4] = CLAMP(_mm256_add_epi32(s1[4], s1[5])); \
        s2[5] = CLAMP(_mm256_sub_epi32(s1[4], s1[5])); \
        s2[6] = CLAMP(_mm256_sub_epi32(s1[7], s1[6])); \
        s2[7] = CLAMP(_mm256_add_epi32(s1[6], s1[7])); \
        s2[8] = s1[8]; s2[15] = s1[15]; \
        ROT_INV(s1[9], s1[14], 8, 24, &s2[9], &s2[14]); \
        ROT(_mm256_sub_epi32(zero, s1[10]), s1[13], 24, 8, &s2[10], &s2[13]); \
        s2[11] = s1[11]; s2[12] = s1[12]; \
        s1[0] = CLAMP(_mm256_add_epi32(s2[0], s2[3])); \
        s1[1] = CLAMP(_mm256_add_epi32(s2[1], s2[2])); \
        s1[2] = CLAMP(_mm256_sub_epi32(s2[1], s2[2])); \
        s1[3] = CLAMP(_mm256_sub_epi32(s2[0], s2[3])); \
        s1[4] = s2[4]; s1[7] = s2[7]; \
        HALF_ROT(_mm256_sub_epi32(s2[6], s2[5]), _mm256_add_epi32(s2[5], s2[6]), &s1[5], &s1[6]); \
        s1[8] = CLAMP(_mm256_add_epi32(s2[8], s2[11])); \
        s1[9] = CLAMP(_mm256_add_epi32(s2[9], s2[10])); \
        s1[10] = CLAMP(_mm256_sub_epi32(s2[9], s2[10])); \
        s1[11] = CLAMP(_mm256_sub_epi32(s2[8], s2[11])); \
        s1[12] = CLAMP(_mm256_sub_epi32(s2[15], s2[12])); \
        s1[13] = CLAMP(_mm256_sub_epi32(s2[14], s2[13])); \
        s1[14] = CLAMP(_mm256_add_epi32(s2[13], s2[14])); \
        s1[15] = CLAMP(_mm256_add_epi32(s2[12], s2[15])); \
        for (int k = 0; k < 4; k++) { \
            s2[k] = CLAMP(_mm256_add_epi32(s1[k], s1[7 - k])); \
            s2[7 - k] = CLAMP(_mm256_sub_epi32(s1[k], s1[7 - k])); \
        } \
        s2[8] = s1[8]; s2[9] = s1[9]; s2[14] = s1[14]; s2[15] = s1[15]; \
        HALF_ROT(_mm256_sub_epi32(s1[13], s1[10]), _mm256_add_epi32(s1[10], s1[13]), &s2[10], &s2[13]); \
        HALF_ROT(_mm256_sub_epi32(s1[12], s1[11]), _mm256_add_epi32(s1[11], s1[12]), &s2[11], &s2[12]); \
        for (int k = 0; k < 8; k++) { \
            s1[k] = CLAMP(_mm256_add_epi32(s2[k], s2[15 - k])); \
            s1[15 - k] = CLAMP(_mm256_sub_epi32(s2[k], s2[15 - k])); \
        } \
    } while (0)

#define KTV_VP9_IDCT16_4ACT_BODY(CLAMP, ROT, ROT_INV, HALF_ROT) \
    do { \
        const __m256i zero = _mm256_setzero_si256(); \
        const __m256i i0 = CLAMP(in[0]); \
        const __m256i i1 = CLAMP(in[1]); \
        const __m256i i2 = CLAMP(in[2]); \
        const __m256i i3 = CLAMP(in[3]); \
        __m256i s1[16], s2[16]; \
        s2[0] = i0; s2[4] = i2; \
        ROT(i1, zero, 30, 2, &s2[8], &s2[15]); \
        ROT(zero, i3, 6, 26, &s2[11], &s2[12]); \
        s1[0] = i0; \
        ROT(i2, zero, 28, 4, &s1[4], &s1[7]); \
        s1[8] = s2[8]; s1[9] = s2[8]; \
        s1[10] = s2[11]; s1[11] = s2[11]; \
        s1[12] = s2[12]; s1[13] = s2[12]; \
        s1[14] = s2[15]; s1[15] = s2[15]; \
        HALF_ROT(i0, i0, &s2[0], &s2[1]); \
        s2[4] = s1[4]; s2[5] = s1[4]; s2[6] = s1[7]; s2[7] = s1[7]; \
        s2[8] = s1[8]; s2[15] = s1[15]; \
        ROT_INV(s1[9], s1[14], 8, 24, &s2[9], &s2[14]); \
        ROT(_mm256_sub_epi32(zero, s1[10]), s1[13], 24, 8, &s2[10], &s2[13]); \
        s2[11] = s1[11]; s2[12] = s1[12]; \
        s1[0] = s2[0]; s1[1] = s2[1]; s1[2] = s2[1]; s1[3] = s2[0]; \
        s1[4] = s2[4]; s1[7] = s2[7]; \
        HALF_ROT(_mm256_sub_epi32(s2[6], s2[5]), _mm256_add_epi32(s2[5], s2[6]), &s1[5], &s1[6]); \
        s1[8] = CLAMP(_mm256_add_epi32(s2[8], s2[11])); \
        s1[9] = CLAMP(_mm256_add_epi32(s2[9], s2[10])); \
        s1[10] = CLAMP(_mm256_sub_epi32(s2[9], s2[10])); \
        s1[11] = CLAMP(_mm256_sub_epi32(s2[8], s2[11])); \
        s1[12] = CLAMP(_mm256_sub_epi32(s2[15], s2[12])); \
        s1[13] = CLAMP(_mm256_sub_epi32(s2[14], s2[13])); \
        s1[14] = CLAMP(_mm256_add_epi32(s2[13], s2[14])); \
        s1[15] = CLAMP(_mm256_add_epi32(s2[12], s2[15])); \
        for (int k = 0; k < 4; k++) { \
            s2[k] = CLAMP(_mm256_add_epi32(s1[k], s1[7 - k])); \
            s2[7 - k] = CLAMP(_mm256_sub_epi32(s1[k], s1[7 - k])); \
        } \
        s2[8] = s1[8]; s2[9] = s1[9]; s2[14] = s1[14]; s2[15] = s1[15]; \
        HALF_ROT(_mm256_sub_epi32(s1[13], s1[10]), _mm256_add_epi32(s1[10], s1[13]), &s2[10], &s2[13]); \
        HALF_ROT(_mm256_sub_epi32(s1[12], s1[11]), _mm256_add_epi32(s1[11], s1[12]), &s2[11], &s2[12]); \
        for (int k = 0; k < 8; k++) { \
            out[k] = CLAMP(_mm256_add_epi32(s2[k], s2[15 - k])); \
            out[15 - k] = CLAMP(_mm256_sub_epi32(s2[k], s2[15 - k])); \
        } \
    } while (0)

#define KTV_VP9_IDCT32_8COLS_BODY(CLAMP, ROT, ROT_INV, HALF_ROT, CORE16) \
    do { \
        static const int EVEN[16] = { 0, 16, 8, 24, 4, 20, 12, 28, 2, 18, 10, 26, 6, 22, 14, 30 }; \
        const __m256i zero = _mm256_setzero_si256(); \
        __m256i s1[32], s2[32]; \
        for (int k = 0; k < 16; k++) s1[k] = CLAMP(in[EVEN[k]]); \
        ROT(CLAMP(in[1]), CLAMP(in[31]), 31, 1, &s1[16], &s1[31]); \
        ROT(CLAMP(in[17]), CLAMP(in[15]), 15, 17, &s1[17], &s1[30]); \
        ROT(CLAMP(in[9]), CLAMP(in[23]), 23, 9, &s1[18], &s1[29]); \
        ROT(CLAMP(in[25]), CLAMP(in[7]), 7, 25, &s1[19], &s1[28]); \
        ROT(CLAMP(in[5]), CLAMP(in[27]), 27, 5, &s1[20], &s1[27]); \
        ROT(CLAMP(in[21]), CLAMP(in[11]), 11, 21, &s1[21], &s1[26]); \
        ROT(CLAMP(in[13]), CLAMP(in[19]), 19, 13, &s1[22], &s1[25]); \
        ROT(CLAMP(in[29]), CLAMP(in[3]), 3, 29, &s1[23], &s1[24]); \
        CORE16(s1, s2); \
        for (int k = 0; k < 4; k++) { \
            int b = 16 + k * 4; \
            s2[b] = CLAMP(_mm256_add_epi32(s1[b], s1[b + 1])); \
            s2[b + 1] = CLAMP(_mm256_sub_epi32(s1[b], s1[b + 1])); \
            s2[b + 2] = CLAMP(_mm256_sub_epi32(s1[b + 3], s1[b + 2])); \
            s2[b + 3] = CLAMP(_mm256_add_epi32(s1[b + 2], s1[b + 3])); \
        } \
        s1[16] = s2[16]; s1[31] = s2[31]; \
        ROT_INV(s2[17], s2[30], 4, 28, &s1[17], &s1[30]); \
        ROT(_mm256_sub_epi32(zero, s2[18]), s2[29], 28, 4, &s1[18], &s1[29]); \
        s1[19] = s2[19]; s1[20] = s2[20]; \
        ROT_INV(s2[21], s2[26], 20, 12, &s1[21], &s1[26]); \
        ROT(_mm256_sub_epi32(zero, s2[22]), s2[25], 12, 20, &s1[22], &s1[25]); \
        s1[23] = s2[23]; s1[24] = s2[24]; s1[27] = s2[27]; s1[28] = s2[28]; \
        s2[16] = CLAMP(_mm256_add_epi32(s1[16], s1[19])); \
        s2[17] = CLAMP(_mm256_add_epi32(s1[17], s1[18])); \
        s2[18] = CLAMP(_mm256_sub_epi32(s1[17], s1[18])); \
        s2[19] = CLAMP(_mm256_sub_epi32(s1[16], s1[19])); \
        s2[20] = CLAMP(_mm256_sub_epi32(s1[23], s1[20])); \
        s2[21] = CLAMP(_mm256_sub_epi32(s1[22], s1[21])); \
        s2[22] = CLAMP(_mm256_add_epi32(s1[21], s1[22])); \
        s2[23] = CLAMP(_mm256_add_epi32(s1[20], s1[23])); \
        s2[24] = CLAMP(_mm256_add_epi32(s1[24], s1[27])); \
        s2[25] = CLAMP(_mm256_add_epi32(s1[25], s1[26])); \
        s2[26] = CLAMP(_mm256_sub_epi32(s1[25], s1[26])); \
        s2[27] = CLAMP(_mm256_sub_epi32(s1[24], s1[27])); \
        s2[28] = CLAMP(_mm256_sub_epi32(s1[31], s1[28])); \
        s2[29] = CLAMP(_mm256_sub_epi32(s1[30], s1[29])); \
        s2[30] = CLAMP(_mm256_add_epi32(s1[29], s1[30])); \
        s2[31] = CLAMP(_mm256_add_epi32(s1[28], s1[31])); \
        s1[16] = s2[16]; s1[17] = s2[17]; \
        ROT_INV(s2[18], s2[29], 8, 24, &s1[18], &s1[29]); \
        ROT_INV(s2[19], s2[28], 8, 24, &s1[19], &s1[28]); \
        ROT(_mm256_sub_epi32(zero, s2[20]), s2[27], 24, 8, &s1[20], &s1[27]); \
        ROT(_mm256_sub_epi32(zero, s2[21]), s2[26], 24, 8, &s1[21], &s1[26]); \
        for (int k = 0; k < 4; k++) s1[22 + k] = s2[22 + k]; \
        s1[30] = s2[30]; s1[31] = s2[31]; \
        for (int k = 0; k < 4; k++) { \
            s2[16 + k] = CLAMP(_mm256_add_epi32(s1[16 + k], s1[23 - k])); \
            s2[23 - k] = CLAMP(_mm256_sub_epi32(s1[16 + k], s1[23 - k])); \
            s2[24 + k] = CLAMP(_mm256_sub_epi32(s1[31 - k], s1[24 + k])); \
            s2[31 - k] = CLAMP(_mm256_add_epi32(s1[24 + k], s1[31 - k])); \
        } \
        for (int k = 0; k < 4; k++) { \
            s1[16 + k] = s2[16 + k]; s1[28 + k] = s2[28 + k]; \
            HALF_ROT(_mm256_sub_epi32(s2[27 - k], s2[20 + k]), _mm256_add_epi32(s2[20 + k], s2[27 - k]), &s1[20 + k], &s1[27 - k]); \
        } \
        for (int k = 0; k < 16; k++) { \
            out[k] = CLAMP(_mm256_add_epi32(s1[k], s1[31 - k])); \
            out[31 - k] = CLAMP(_mm256_sub_epi32(s1[k], s1[31 - k])); \
        } \
    } while (0)

KTV_TARGET_AVX2
static inline void ktv_vp9_idct16_core_8cols_u8_avx2(__m256i s1[16], __m256i s2[16]) {
    KTV_VP9_IDCT16_CORE_BODY(
        ktv_vp9_tx_clamp8_avx2, ktv_vp9_dct_rot8_avx2, ktv_vp9_dct_rot_inv8_avx2, ktv_vp9_dct_half_rot8_avx2);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct16_core_8cols_bd_avx2(__m256i s1[16], __m256i s2[16], int32_t bd) {
#define KTV_CL(v) ktv_vp9_tx_clamp8_bd_avx2((v), bd)
#define KTV_R(a, b, ci, si, o0, o1) ktv_vp9_dct_rot8_bd_avx2((a), (b), (ci), (si), bd, (o0), (o1))
#define KTV_RI(a, b, ci, si, o0, o1) ktv_vp9_dct_rot_inv8_bd_avx2((a), (b), (ci), (si), bd, (o0), (o1))
#define KTV_HR(s, d, o0, o1) ktv_vp9_dct_half_rot8_bd_avx2((s), (d), bd, (o0), (o1))
    KTV_VP9_IDCT16_CORE_BODY(KTV_CL, KTV_R, KTV_RI, KTV_HR);
#undef KTV_CL
#undef KTV_R
#undef KTV_RI
#undef KTV_HR
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct16_perm_clamp_8cols_avx2(__m256i s1[16], const __m256i in[16], int32_t bd) {
    static const int EVEN[16] = { 0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15 };
    if (bd <= 8) {
        for (int k = 0; k < 16; k++) s1[k] = ktv_vp9_tx_clamp8_avx2(in[EVEN[k]]);
    } else {
        for (int k = 0; k < 16; k++) s1[k] = ktv_vp9_tx_clamp8_bd_avx2(in[EVEN[k]], bd);
    }
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct16_core_4active_u8_avx2(const __m256i in[4], __m256i out[16]) {
    KTV_VP9_IDCT16_4ACT_BODY(
        ktv_vp9_tx_clamp8_avx2, ktv_vp9_dct_rot8_avx2, ktv_vp9_dct_rot_inv8_avx2, ktv_vp9_dct_half_rot8_avx2);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct16_core_4active_bd_avx2(const __m256i in[4], __m256i out[16], int32_t bd) {
#define KTV_CL(v) ktv_vp9_tx_clamp8_bd_avx2((v), bd)
#define KTV_R(a, b, ci, si, o0, o1) ktv_vp9_dct_rot8_bd_avx2((a), (b), (ci), (si), bd, (o0), (o1))
#define KTV_RI(a, b, ci, si, o0, o1) ktv_vp9_dct_rot_inv8_bd_avx2((a), (b), (ci), (si), bd, (o0), (o1))
#define KTV_HR(s, d, o0, o1) ktv_vp9_dct_half_rot8_bd_avx2((s), (d), bd, (o0), (o1))
    KTV_VP9_IDCT16_4ACT_BODY(KTV_CL, KTV_R, KTV_RI, KTV_HR);
#undef KTV_CL
#undef KTV_R
#undef KTV_RI
#undef KTV_HR
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct16_core_8cols_avx2(__m256i s1[16], __m256i s2[16], int32_t bd) {
    if (bd <= 8) ktv_vp9_idct16_core_8cols_u8_avx2(s1, s2);
    else ktv_vp9_idct16_core_8cols_bd_avx2(s1, s2, bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct16_core_4active_avx2(const __m256i in[4], __m256i out[16], int32_t bd) {
    if (bd <= 8) ktv_vp9_idct16_core_4active_u8_avx2(in, out);
    else ktv_vp9_idct16_core_4active_bd_avx2(in, out, bd);
}

#undef KTV_VP9_IDCT16_CORE_BODY
#undef KTV_VP9_IDCT16_4ACT_BODY

KTV_TARGET_AVX2 KTV_NOINLINE
static void ktv_vp9_idct16x16_4active_avx2(uint16_t *plane, int64_t stride, const int32_t *inp, int32_t bd) {
    const __m256i zero = _mm256_setzero_si256();
    __m256i l8[8], r8[8], raw4[4], s1[16], out[16];
    for (int r = 0; r < 4; r++) l8[r] = _mm256_loadu_si256((const __m256i *)(inp + r * 16));
    for (int r = 4; r < 8; r++) l8[r] = zero;
    ktv_vp9_transpose_8x8_i32(l8);
    for (int k = 0; k < 4; k++) raw4[k] = l8[k];
    ktv_vp9_idct16_core_4active_avx2(raw4, s1, bd);
    for (int k = 0; k < 8; k++) { l8[k] = s1[k]; r8[k] = s1[8 + k]; }
    ktv_vp9_transpose_8x8_i32(l8);
    ktv_vp9_transpose_8x8_i32(r8);
    ktv_vp9_idct16_core_4active_avx2(l8, out, bd);
    ktv_vp9_store_add_8cols_avx2(plane, stride, 16, out, 6, bd);
    ktv_vp9_idct16_core_4active_avx2(r8, out, bd);
    ktv_vp9_store_add_8cols_avx2(plane + 8, stride, 16, out, 6, bd);
}

KTV_TARGET_AVX2
static void ktv_vp9_idct16x16_avx2(
    uint16_t *plane, int64_t stride, const int32_t *inp, int64_t active_rows, int32_t bd) {
    if (active_rows <= 4) {
        ktv_vp9_idct16x16_4active_avx2(plane, stride, inp, bd);
        return;
    }
    __m256i col0[16], col1[16], s1[16], s2[16];
    const __m256i zero = _mm256_setzero_si256();
    for (int k = 0; k < 16; k++) { col0[k] = zero; col1[k] = zero; }
    int bands = (active_rows <= 8) ? 1 : 2;
    for (int b = 0; b < bands; b++) {
        __m256i l8[8], r8[8], raw[16];
        const int32_t *base = inp + b * 8 * 16;
        for (int r = 0; r < 8; r++) {
            l8[r] = _mm256_loadu_si256((const __m256i *)(base + r * 16));
            r8[r] = (active_rows <= 8) ? zero : _mm256_loadu_si256((const __m256i *)(base + r * 16 + 8));
        }
        ktv_vp9_transpose_8x8_i32(l8);
        if (active_rows <= 8) {
            for (int k = 0; k < 8; k++) { raw[k] = l8[k]; raw[8 + k] = zero; }
        } else {
            ktv_vp9_transpose_8x8_i32(r8);
            for (int k = 0; k < 8; k++) { raw[k] = l8[k]; raw[8 + k] = r8[k]; }
        }
        ktv_vp9_idct16_perm_clamp_8cols_avx2(s1, raw, bd);
        ktv_vp9_idct16_core_8cols_avx2(s1, s2, bd);
        for (int k = 0; k < 8; k++) { l8[k] = s1[k]; r8[k] = s1[8 + k]; }
        ktv_vp9_transpose_8x8_i32(l8);
        ktv_vp9_transpose_8x8_i32(r8);
        for (int k = 0; k < 8; k++) { col0[b * 8 + k] = l8[k]; col1[b * 8 + k] = r8[k]; }
    }
    ktv_vp9_idct16_perm_clamp_8cols_avx2(s1, col0, bd);
    ktv_vp9_idct16_core_8cols_avx2(s1, s2, bd);
    ktv_vp9_store_add_8cols_avx2(plane, stride, 16, s1, 6, bd);
    ktv_vp9_idct16_perm_clamp_8cols_avx2(s1, col1, bd);
    ktv_vp9_idct16_core_8cols_avx2(s1, s2, bd);
    ktv_vp9_store_add_8cols_avx2(plane + 8, stride, 16, s1, 6, bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct32_8cols_u8_avx2(const __m256i in[32], __m256i out[32]) {
    KTV_VP9_IDCT32_8COLS_BODY(
        ktv_vp9_tx_clamp8_avx2, ktv_vp9_dct_rot8_avx2, ktv_vp9_dct_rot_inv8_avx2, ktv_vp9_dct_half_rot8_avx2, ktv_vp9_idct16_core_8cols_u8_avx2);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct32_8cols_bd_avx2(const __m256i in[32], __m256i out[32], int32_t bd) {
#define KTV_CL(v) ktv_vp9_tx_clamp8_bd_avx2((v), bd)
#define KTV_R(a, b, ci, si, o0, o1) ktv_vp9_dct_rot8_bd_avx2((a), (b), (ci), (si), bd, (o0), (o1))
#define KTV_RI(a, b, ci, si, o0, o1) ktv_vp9_dct_rot_inv8_bd_avx2((a), (b), (ci), (si), bd, (o0), (o1))
#define KTV_HR(s, d, o0, o1) ktv_vp9_dct_half_rot8_bd_avx2((s), (d), bd, (o0), (o1))
#define KTV_C16(x, y) ktv_vp9_idct16_core_8cols_bd_avx2((x), (y), bd)
    KTV_VP9_IDCT32_8COLS_BODY(KTV_CL, KTV_R, KTV_RI, KTV_HR, KTV_C16);
#undef KTV_CL
#undef KTV_R
#undef KTV_RI
#undef KTV_HR
#undef KTV_C16
}

#undef KTV_VP9_IDCT32_8COLS_BODY

KTV_TARGET_AVX2
static inline void ktv_vp9_idct32_8cols_avx2(const __m256i in[32], __m256i out[32], int32_t bd) {
    if (bd <= 8) ktv_vp9_idct32_8cols_u8_avx2(in, out);
    else ktv_vp9_idct32_8cols_bd_avx2(in, out, bd);
}

KTV_TARGET_AVX2
static void ktv_vp9_idct32x32_avx2(
    uint16_t *plane, int64_t stride, const int32_t *inp, int64_t active_rows, int32_t bd) {
    __m256i cols[4][32];
    const __m256i zero = _mm256_setzero_si256();
    for (int q = 0; q < 4; q++) {
        for (int k = 0; k < 32; k++) cols[q][k] = zero;
    }
    int bands = (active_rows <= 8) ? 1 : (active_rows <= 16 ? 2 : 4);
    for (int b = 0; b < bands; b++) {
        __m256i raw[32], res[32];
        const int32_t *base = inp + b * 8 * 32;
        for (int q = 0; q < 4; q++) {
            __m256i blk[8];
            for (int r = 0; r < 8; r++) {
                blk[r] = _mm256_loadu_si256((const __m256i *)(base + r * 32 + q * 8));
            }
            ktv_vp9_transpose_8x8_i32(blk);
            for (int k = 0; k < 8; k++) raw[q * 8 + k] = blk[k];
        }
        ktv_vp9_idct32_8cols_avx2(raw, res, bd);
        for (int q = 0; q < 4; q++) {
            __m256i blk[8];
            for (int k = 0; k < 8; k++) blk[k] = res[q * 8 + k];
            ktv_vp9_transpose_8x8_i32(blk);
            for (int k = 0; k < 8; k++) cols[q][b * 8 + k] = blk[k];
        }
    }
    for (int q = 0; q < 4; q++) {
        __m256i res[32];
        ktv_vp9_idct32_8cols_avx2(cols[q], res, bd);
        ktv_vp9_store_add_8cols_avx2(plane + q * 8, stride, 32, res, 6, bd);
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_dc_add_avx2(uint16_t *plane, int64_t stride, int64_t n, int32_t delta, int32_t max_v) {
    const __m256i vd = _mm256_set1_epi16((int16_t)delta);
    const __m256i zero = _mm256_setzero_si256();
    const __m256i vmax = _mm256_set1_epi16((int16_t)max_v);
    if (n >= 16) {
        for (int64_t r = 0; r < n; r++) {
            uint16_t *p = plane + r * stride;
            for (int64_t c = 0; c < n; c += 16) {
                __m256i pv = _mm256_loadu_si256((const __m256i *)(p + c));
                __m256i sum = _mm256_add_epi16(pv, vd);
                sum = _mm256_min_epi16(_mm256_max_epi16(sum, zero), vmax);
                _mm256_storeu_si256((__m256i *)(p + c), sum);
            }
        }
        return;
    }
    const __m128i vd128 = _mm256_castsi256_si128(vd);
    const __m128i z128 = _mm256_castsi256_si128(zero);
    const __m128i vm128 = _mm256_castsi256_si128(vmax);
    for (int64_t r = 0; r < n; r++) {
        uint16_t *p = plane + r * stride;
        __m128i pv = (n == 8) ? _mm_loadu_si128((const __m128i *)p) : _mm_loadl_epi64((const __m128i *)p);
        __m128i sum = _mm_min_epi16(_mm_max_epi16(_mm_add_epi16(pv, vd128), z128), vm128);
        if (n == 8) _mm_storeu_si128((__m128i *)p, sum);
        else _mm_storel_epi64((__m128i *)p, sum);
    }
}

#endif

void ktv_vp9_inv_txfm_add_u16(
    ktv_u16_rw plane, int64_t off, int64_t stride,
    ktv_i32_ro inp, int32_t tx_size, int32_t tx_type, int32_t lossless, int32_t eob, int32_t bd) {
    static const int32_t SHIFT_BY_SIZE[4] = { 4, 5, 6, 6 };
    if (!plane.data || !inp.data || eob <= 0 || tx_size < 0 || tx_size > 3 || tx_type < 0 || tx_type > 3) return;
    if (bd < 1 || bd > 16) return;
    int64_t n = (int64_t)4 << tx_size;
    if (!ktv_plane_bounds_ok(plane.len, off, stride, n, n) || inp.len < n * n) return;
    uint16_t *dst = plane.data + off;
    int32_t max_v = (1 << bd) - 1;

    if (lossless && tx_size == 0) {
        ktv_vp9_iwht4x4_add_raw(dst, stride, inp.data, eob, bd);
        return;
    }

    int32_t shift = SHIFT_BY_SIZE[tx_size];
    int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    (void)use_avx2;

    if (tx_type == 0 && eob == 1) {
        int64_t c16 = KTV_VP9_COSPI[16];
        int64_t dc = ktv_vp9_tx_clamp(inp.data[0], bd);
        int64_t t = ktv_vp9_dct_round(dc * c16, bd);
        int32_t t2 = ktv_vp9_dct_round(t * c16, bd);
        int32_t a1 = ktv_vp9_tx_clamp(ktv_sra32(t2 + (1 << (shift - 1)), shift), bd);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2 && a1 >= -16384 && a1 <= 16384) {
            ktv_vp9_dc_add_avx2(dst, stride, n, a1, max_v);
            return;
        }
#endif
        for (int64_t r = 0; r < n; r++) {
            uint16_t *rp = dst + r * stride;
            for (int64_t c = 0; c < n; c++) rp[c] = ktv_vp9_clamp_bd((int32_t)rp[c] + a1, max_v);
        }
        return;
    }

    int64_t active_rows = n;
    if (tx_type == 0) {
        if (tx_size == 1 && eob <= 12) active_rows = 4;
        else if (tx_size == 2) active_rows = (eob <= 10) ? 4 : (eob <= 38 ? 8 : n);
        else if (tx_size == 3) active_rows = (eob <= 34) ? 8 : (eob <= 135 ? 16 : n);
    }

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2) {
        if (tx_type == 0) {
            if (tx_size == 0) { ktv_vp9_idct4x4_avx2(dst, stride, inp.data, bd); return; }
            if (tx_size == 1) {
                if (bd <= 8) ktv_vp9_idct8x8_8bit_avx2(dst, stride, inp.data, active_rows);
                else ktv_vp9_idct8x8_bd_avx2(dst, stride, inp.data, active_rows, bd);
                return;
            }
            if (tx_size == 2) { ktv_vp9_idct16x16_avx2(dst, stride, inp.data, active_rows, bd); return; }
            if (tx_size == 3) { ktv_vp9_idct32x32_avx2(dst, stride, inp.data, active_rows, bd); return; }
        } else if (bd <= 12) {
            if (tx_size == 0) { ktv_vp9_txfm4x4_type_u16_avx2(dst, stride, inp.data, tx_type, bd); return; }
            if (tx_size == 1) { ktv_vp9_txfm8x8_type_u16_avx2(dst, stride, inp.data, tx_type, bd); return; }
        }
    }
#endif
    int32_t eff_type = (tx_size == 3) ? 0 : tx_type;
    int32_t row_adst = (eff_type & 2) != 0;
    int32_t col_adst = (eff_type & 1) != 0;

    int32_t out[1024];
    if (active_rows < n) memset(out + active_rows * n, 0, (size_t)((n - active_rows) * n) * sizeof(int32_t));
    for (int64_t r = 0; r < active_rows; r++) {
        const int32_t *ri = inp.data + r * n;
        int32_t *ro = out + r * n;
        int32_t acc = 0;
        for (int64_t k = 0; k < n; k++) acc |= ri[k];
        if (acc == 0) {
            memset(ro, 0, (size_t)n * sizeof(int32_t));
            continue;
        }
        if (n == 4) { if (row_adst) ktv_vp9_iadst4_1d(ri, ro, bd); else ktv_vp9_idct4_1d(ri, ro, bd); }
        else if (n == 8) { if (row_adst) ktv_vp9_iadst8_1d(ri, ro, bd); else ktv_vp9_idct8_1d(ri, ro, bd); }
        else if (n == 16) { if (row_adst) ktv_vp9_iadst16_1d(ri, ro, bd); else ktv_vp9_idct16_1d(ri, ro, bd); }
        else { ktv_vp9_idct32_1d(ri, ro, bd); }
    }

    int32_t tmp_in[32], tmp_out[32];
    int32_t half_round = 1 << (shift - 1);
    for (int64_t c = 0; c < n; c++) {
        for (int64_t r = 0; r < n; r++) tmp_in[r] = out[r * n + c];
        if (n == 4) { if (col_adst) ktv_vp9_iadst4_1d(tmp_in, tmp_out, bd); else ktv_vp9_idct4_1d(tmp_in, tmp_out, bd); }
        else if (n == 8) { if (col_adst) ktv_vp9_iadst8_1d(tmp_in, tmp_out, bd); else ktv_vp9_idct8_1d(tmp_in, tmp_out, bd); }
        else if (n == 16) { if (col_adst) ktv_vp9_iadst16_1d(tmp_in, tmp_out, bd); else ktv_vp9_idct16_1d(tmp_in, tmp_out, bd); }
        else { ktv_vp9_idct32_1d(tmp_in, tmp_out, bd); }
        for (int64_t r = 0; r < n; r++) {
            int32_t delta = ktv_sra32(tmp_out[r] + half_round, shift);
            uint16_t *p = dst + r * stride + c;
            *p = ktv_vp9_clip_pixel_add(*p, delta, bd, max_v);
        }
    }
}

// --- VP9 Loopfilter (SSE2 8-pixel vector + scalar fallback) ---

static void ktv_vp9_lf_edge_scalar(
    uint16_t *buf, int64_t len, int64_t off, int64_t step, int64_t adv,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr, int32_t bd) {
    int64_t half_w = (taps == 16) ? 8 : 4;
    int32_t thresh = 1 << (bd - 8);
    int32_t max_px = (1 << bd) - 1;
    int32_t half = 1 << (bd - 1);
    int32_t s_min = -half, s_max = half - 1;

    for (int64_t i = 0; i < 8; i++) {
        int64_t iadv = 0, o = 0, back = 0, fwd = 0, end = 0;
        if (!ktv_mul_i64_ok(i, adv, &iadv) || !ktv_add_i64_ok(off, iadv, &o)) continue;
        if (!ktv_mul_i64_ok(half_w, step, &back) || o < back) continue;
        if (!ktv_mul_i64_ok(half_w - 1, step, &fwd) || !ktv_add_i64_ok(o, fwd, &end) || end >= len) continue;
        int32_t p3 = buf[o - 4 * step], p2 = buf[o - 3 * step], p1 = buf[o - 2 * step], p0 = buf[o - step];
        int32_t q0 = buf[o], q1 = buf[o + step], q2 = buf[o + 2 * step], q3 = buf[o + 3 * step];
        if (ktv_iabs(p3 - p2) > lim || ktv_iabs(p2 - p1) > lim || ktv_iabs(p1 - p0) > lim ||
            ktv_iabs(q1 - q0) > lim || ktv_iabs(q2 - q1) > lim || ktv_iabs(q3 - q2) > lim) continue;
        if (ktv_iabs(p0 - q0) * 2 + (ktv_iabs(p1 - q1) >> 1) > mblim) continue;

        int32_t flat4 = ktv_iabs(p1 - p0) <= thresh && ktv_iabs(q1 - q0) <= thresh &&
                        ktv_iabs(p2 - p0) <= thresh && ktv_iabs(q2 - q0) <= thresh &&
                        ktv_iabs(p3 - p0) <= thresh && ktv_iabs(q3 - q0) <= thresh;
        if (taps == 4 || !flat4) {
            int32_t ps1 = p1 - half, ps0 = p0 - half, qs0 = q0 - half, qs1 = q1 - half;
            int32_t hev = ktv_iabs(p1 - p0) > hev_thr || ktv_iabs(q1 - q0) > hev_thr;
            int32_t flt = hev ? ktv_iclip(ps1 - qs1, s_min, s_max) : 0;
            flt = ktv_iclip(flt + 3 * (qs0 - ps0), s_min, s_max);
            int32_t f1 = ktv_sra32(ktv_iclip(flt + 4, s_min, s_max), 3);
            int32_t f2 = ktv_sra32(ktv_iclip(flt + 3, s_min, s_max), 3);
            buf[o] = (uint16_t)(ktv_iclip(qs0 - f1, s_min, s_max) + half);
            buf[o - step] = (uint16_t)(ktv_iclip(ps0 + f2, s_min, s_max) + half);
            if (!hev) {
                int32_t f_out = ktv_sra32(f1 + 1, 1);
                buf[o + step] = (uint16_t)(ktv_iclip(qs1 - f_out, s_min, s_max) + half);
                buf[o - 2 * step] = (uint16_t)(ktv_iclip(ps1 + f_out, s_min, s_max) + half);
            }
            continue;
        }
        int32_t flat5 = (taps == 16) &&
                        ktv_iabs((int32_t)buf[o - 5 * step] - p0) <= thresh && ktv_iabs((int32_t)buf[o + 4 * step] - q0) <= thresh &&
                        ktv_iabs((int32_t)buf[o - 6 * step] - p0) <= thresh && ktv_iabs((int32_t)buf[o + 5 * step] - q0) <= thresh &&
                        ktv_iabs((int32_t)buf[o - 7 * step] - p0) <= thresh && ktv_iabs((int32_t)buf[o + 6 * step] - q0) <= thresh &&
                        ktv_iabs((int32_t)buf[o - 8 * step] - p0) <= thresh && ktv_iabs((int32_t)buf[o + 7 * step] - q0) <= thresh;
        if (taps == 8 || !flat5) {
            buf[o - 3 * step] = (uint16_t)ktv_iclip((p3 * 3 + 2 * p2 + p1 + p0 + q0 + 4) >> 3, 0, max_px);
            buf[o - 2 * step] = (uint16_t)ktv_iclip((p3 * 2 + p2 + 2 * p1 + p0 + q0 + q1 + 4) >> 3, 0, max_px);
            buf[o - step] = (uint16_t)ktv_iclip((p3 + p2 + p1 + 2 * p0 + q0 + q1 + q2 + 4) >> 3, 0, max_px);
            buf[o] = (uint16_t)ktv_iclip((p2 + p1 + p0 + 2 * q0 + q1 + q2 + q3 + 4) >> 3, 0, max_px);
            buf[o + step] = (uint16_t)ktv_iclip((p1 + p0 + q0 + 2 * q1 + q2 + 2 * q3 + 4) >> 3, 0, max_px);
            buf[o + 2 * step] = (uint16_t)ktv_iclip((p0 + q0 + q1 + 2 * q2 + 3 * q3 + 4) >> 3, 0, max_px);
        } else {
            int32_t win[16];
            for (int k = 0; k < 16; k++) win[k] = buf[o + (k - 8) * step];
            for (int u = 1; u < 15; u++) {
                int32_t s = 8 + win[u];
                for (int k = 0; k < 15; k++) s += win[ktv_iclip(u + k - 7, 0, 15)];
                buf[o + (u - 8) * step] = (uint16_t)ktv_iclip(s >> 4, 0, max_px);
            }
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)

KTV_TARGET_AVX2
static inline __m128i ktv_absdiff16_128(__m128i a, __m128i b) {
    return _mm_sub_epi16(_mm_max_epi16(a, b), _mm_min_epi16(a, b));
}

KTV_TARGET_AVX2
static inline void ktv_transpose_8x8_u16(__m128i r[8]) {
    __m128i t0 = _mm_unpacklo_epi16(r[0], r[1]);
    __m128i t1 = _mm_unpackhi_epi16(r[0], r[1]);
    __m128i t2 = _mm_unpacklo_epi16(r[2], r[3]);
    __m128i t3 = _mm_unpackhi_epi16(r[2], r[3]);
    __m128i t4 = _mm_unpacklo_epi16(r[4], r[5]);
    __m128i t5 = _mm_unpackhi_epi16(r[4], r[5]);
    __m128i t6 = _mm_unpacklo_epi16(r[6], r[7]);
    __m128i t7 = _mm_unpackhi_epi16(r[6], r[7]);
    __m128i u0 = _mm_unpacklo_epi32(t0, t2);
    __m128i u1 = _mm_unpackhi_epi32(t0, t2);
    __m128i u2 = _mm_unpacklo_epi32(t1, t3);
    __m128i u3 = _mm_unpackhi_epi32(t1, t3);
    __m128i u4 = _mm_unpacklo_epi32(t4, t6);
    __m128i u5 = _mm_unpackhi_epi32(t4, t6);
    __m128i u6 = _mm_unpacklo_epi32(t5, t7);
    __m128i u7 = _mm_unpackhi_epi32(t5, t7);
    r[0] = _mm_unpacklo_epi64(u0, u4);
    r[1] = _mm_unpackhi_epi64(u0, u4);
    r[2] = _mm_unpacklo_epi64(u1, u5);
    r[3] = _mm_unpackhi_epi64(u1, u5);
    r[4] = _mm_unpacklo_epi64(u2, u6);
    r[5] = _mm_unpackhi_epi64(u2, u6);
    r[6] = _mm_unpacklo_epi64(u3, u7);
    r[7] = _mm_unpackhi_epi64(u3, u7);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_lf_16tap_8_avx2(
    const __m128i p[8], const __m128i q[8], __m128i f5_mask, __m128i vmax,
    __m128i np[8], __m128i nq[8]) {
    __m128i win[16];
    for (int i = 0; i < 8; i++) { win[i] = p[i]; win[8 + i] = q[i]; }
    const __m128i v8 = _mm_set1_epi16(8);
    __m128i s_base = _mm_add_epi16(v8, _mm_sub_epi16(_mm_slli_epi16(win[0], 3), win[0]));
    for (int k = 1; k <= 8; k++) s_base = _mm_add_epi16(s_base, win[k]);
    for (int u = 1; u < 15; u++) {
        __m128i s = _mm_add_epi16(s_base, win[u]);
        __m128i res = _mm_min_epu16(_mm_srli_epi16(s, 4), vmax);
        if (u < 8) np[u] = _mm_blendv_epi8(np[u], res, f5_mask);
        else nq[u - 8] = _mm_blendv_epi8(nq[u - 8], res, f5_mask);
        if (u < 14) {
            int drop_idx = (u - 7 < 0) ? 0 : (u - 7);
            int add_idx = (u + 8 > 15) ? 15 : (u + 8);
            s_base = _mm_add_epi16(_mm_sub_epi16(s_base, win[drop_idx]), win[add_idx]);
        }
    }
}

KTV_TARGET_AVX2 KTV_NOINLINE
static int ktv_vp9_lf_f4_16_avx2(
    const __m256i p[8], const __m256i q[8], int32_t taps, int32_t bd,
    __m256i f4_mask, __m256i np[8], __m256i nq[8]) {
    __m256i f5_mask = _mm256_setzero_si256();
    const __m256i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m256i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];
    if (taps == 16) {
        __m256i vthr = _mm256_set1_epi16((int16_t)(1 << (bd - 8)));
        __m256i f5 = _mm256_max_epi16(ktv_vp8_absdiff_i16(p[3], p0), ktv_vp8_absdiff_i16(q[4], q0));
        f5 = _mm256_max_epi16(f5, _mm256_max_epi16(ktv_vp8_absdiff_i16(p[2], p0), ktv_vp8_absdiff_i16(q[5], q0)));
        f5 = _mm256_max_epi16(f5, _mm256_max_epi16(ktv_vp8_absdiff_i16(p[1], p0), ktv_vp8_absdiff_i16(q[6], q0)));
        f5 = _mm256_max_epi16(f5, _mm256_max_epi16(ktv_vp8_absdiff_i16(p[0], p0), ktv_vp8_absdiff_i16(q[7], q0)));
        f5_mask = _mm256_andnot_si256(_mm256_cmpgt_epi16(f5, vthr), f4_mask);
    }

    __m256i mask8 = _mm256_andnot_si256(f5_mask, f4_mask);
    const __m256i v4 = _mm256_set1_epi16(4);
    const __m256i vmax = _mm256_set1_epi16((int16_t)((1 << bd) - 1));
    const __m256i zero = _mm256_setzero_si256();
    int mk = 2;

    if (!_mm256_testz_si256(mask8, mask8)) {
        __m256i sum_p1_q0 = _mm256_add_epi16(_mm256_add_epi16(p1, p0), q0);
        __m256i o_p2 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_mullo_epi16(p3, _mm256_set1_epi16(3)), _mm256_slli_epi16(p2, 1)), _mm256_add_epi16(sum_p1_q0, v4)), 3);
        __m256i o_p1 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_slli_epi16(p3, 1), p2), _mm256_add_epi16(_mm256_add_epi16(p1, sum_p1_q0), _mm256_add_epi16(q1, v4))), 3);
        __m256i mid = _mm256_add_epi16(_mm256_add_epi16(p2, sum_p1_q0), _mm256_add_epi16(q1, q2));
        __m256i o_p0 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(p3, _mm256_add_epi16(mid, p0)), v4), 3);
        __m256i o_q0 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(q3, _mm256_add_epi16(mid, q0)), v4), 3);
        __m256i sum_q1_p0 = _mm256_add_epi16(_mm256_add_epi16(p0, q0), q1);
        __m256i o_q1 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_slli_epi16(q3, 1), q2), _mm256_add_epi16(_mm256_add_epi16(q1, sum_q1_p0), _mm256_add_epi16(p1, v4))), 3);
        __m256i o_q2 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_mullo_epi16(q3, _mm256_set1_epi16(3)), _mm256_slli_epi16(q2, 1)), _mm256_add_epi16(sum_q1_p0, v4)), 3);

        np[5] = _mm256_blendv_epi8(np[5], _mm256_min_epi16(_mm256_max_epi16(o_p2, zero), vmax), mask8);
        np[6] = _mm256_blendv_epi8(np[6], _mm256_min_epi16(_mm256_max_epi16(o_p1, zero), vmax), mask8);
        np[7] = _mm256_blendv_epi8(np[7], _mm256_min_epi16(_mm256_max_epi16(o_p0, zero), vmax), mask8);
        nq[0] = _mm256_blendv_epi8(nq[0], _mm256_min_epi16(_mm256_max_epi16(o_q0, zero), vmax), mask8);
        nq[1] = _mm256_blendv_epi8(nq[1], _mm256_min_epi16(_mm256_max_epi16(o_q1, zero), vmax), mask8);
        nq[2] = _mm256_blendv_epi8(nq[2], _mm256_min_epi16(_mm256_max_epi16(o_q2, zero), vmax), mask8);
    }

    if (!_mm256_testz_si256(f5_mask, f5_mask)) {
        mk = 3;
        __m256i win[16];
        for (int i = 0; i < 8; i++) { win[i] = p[i]; win[8 + i] = q[i]; }
        const __m256i v8 = _mm256_set1_epi16(8);
        __m256i s_base = _mm256_add_epi16(v8, _mm256_sub_epi16(_mm256_slli_epi16(win[0], 3), win[0]));
        for (int k = 1; k <= 8; k++) s_base = _mm256_add_epi16(s_base, win[k]);
        for (int u = 1; u < 15; u++) {
            __m256i s = _mm256_add_epi16(s_base, win[u]);
            __m256i res = _mm256_min_epu16(_mm256_srli_epi16(s, 4), vmax);
            if (u < 8) np[u] = _mm256_blendv_epi8(np[u], res, f5_mask);
            else nq[u - 8] = _mm256_blendv_epi8(nq[u - 8], res, f5_mask);
            if (u < 14) {
                int drop_idx = (u - 7 < 0) ? 0 : (u - 7);
                int add_idx = (u + 8 > 15) ? 15 : (u + 8);
                s_base = _mm256_add_epi16(_mm256_sub_epi16(s_base, win[drop_idx]), win[add_idx]);
            }
        }
    }
    return mk;
}

KTV_TARGET_AVX2
static int ktv_vp9_lf_filter_16_vec_v(
    __m256i p[8], __m256i q[8], int32_t taps, __m256i v_mblim, __m256i v_lim, __m256i v_hev, int32_t bd) {
    const __m256i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m256i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];

    __m256i flat_d = _mm256_max_epi16(ktv_vp8_absdiff_i16(p3, p2), ktv_vp8_absdiff_i16(p2, p1));
    flat_d = _mm256_max_epi16(flat_d, ktv_vp8_absdiff_i16(p1, p0));
    flat_d = _mm256_max_epi16(flat_d, ktv_vp8_absdiff_i16(q3, q2));
    flat_d = _mm256_max_epi16(flat_d, ktv_vp8_absdiff_i16(q2, q1));
    flat_d = _mm256_max_epi16(flat_d, ktv_vp8_absdiff_i16(q1, q0));
    __m256i bad_lim = _mm256_cmpgt_epi16(flat_d, v_lim);

    __m256i edge_d = _mm256_add_epi16(
        _mm256_slli_epi16(ktv_vp8_absdiff_i16(p0, q0), 1),
        _mm256_srai_epi16(ktv_vp8_absdiff_i16(p1, q1), 1));
    __m256i bad_mblim = _mm256_cmpgt_epi16(edge_d, v_mblim);
    __m256i active = _mm256_andnot_si256(_mm256_or_si256(bad_lim, bad_mblim), _mm256_set1_epi16(-1));
    if (_mm256_testz_si256(active, active)) return 0;

    __m256i f4_mask = _mm256_setzero_si256();
    if (taps > 4) {
        __m256i vthr = _mm256_set1_epi16((int16_t)(1 << (bd - 8)));
        __m256i f4 = _mm256_max_epi16(ktv_vp8_absdiff_i16(p1, p0), ktv_vp8_absdiff_i16(q1, q0));
        f4 = _mm256_max_epi16(f4, _mm256_max_epi16(ktv_vp8_absdiff_i16(p2, p0), ktv_vp8_absdiff_i16(q2, q0)));
        f4 = _mm256_max_epi16(f4, _mm256_max_epi16(ktv_vp8_absdiff_i16(p3, p0), ktv_vp8_absdiff_i16(q3, q0)));
        f4_mask = _mm256_andnot_si256(_mm256_cmpgt_epi16(f4, vthr), active);
    }

    __m256i mask4 = _mm256_andnot_si256(f4_mask, active);
    __m256i mp6 = p[6], mp7 = p[7], mq0 = q[0], mq1 = q[1];

    if (!_mm256_testz_si256(mask4, mask4)) {
        const __m256i half = _mm256_set1_epi16((int16_t)(1 << (bd - 1)));
        const __m256i s_min = _mm256_set1_epi16((int16_t)(-(1 << (bd - 1))));
        const __m256i s_max = _mm256_set1_epi16((int16_t)((1 << (bd - 1)) - 1));
        __m256i ps1 = _mm256_sub_epi16(p1, half), ps0 = _mm256_sub_epi16(p0, half);
        __m256i qs0 = _mm256_sub_epi16(q0, half), qs1 = _mm256_sub_epi16(q1, half);
        __m256i hev_d = _mm256_max_epi16(ktv_vp8_absdiff_i16(p1, p0), ktv_vp8_absdiff_i16(q1, q0));
        __m256i hev = _mm256_cmpgt_epi16(hev_d, v_hev);
        __m256i flt = _mm256_and_si256(hev, _mm256_min_epi16(_mm256_max_epi16(_mm256_sub_epi16(ps1, qs1), s_min), s_max));
        __m256i q0_p0_3 = _mm256_mullo_epi16(_mm256_sub_epi16(qs0, ps0), _mm256_set1_epi16(3));
        flt = _mm256_min_epi16(_mm256_max_epi16(_mm256_add_epi16(flt, q0_p0_3), s_min), s_max);
        __m256i f1 = _mm256_srai_epi16(_mm256_min_epi16(_mm256_max_epi16(_mm256_add_epi16(flt, _mm256_set1_epi16(4)), s_min), s_max), 3);
        __m256i f2 = _mm256_srai_epi16(_mm256_min_epi16(_mm256_max_epi16(_mm256_add_epi16(flt, _mm256_set1_epi16(3)), s_min), s_max), 3);
        __m256i o_q0 = _mm256_add_epi16(_mm256_min_epi16(_mm256_max_epi16(_mm256_sub_epi16(qs0, f1), s_min), s_max), half);
        __m256i o_p0 = _mm256_add_epi16(_mm256_min_epi16(_mm256_max_epi16(_mm256_add_epi16(ps0, f2), s_min), s_max), half);
        __m256i fout = _mm256_srai_epi16(_mm256_add_epi16(f1, _mm256_set1_epi16(1)), 1);
        __m256i o_q1 = _mm256_add_epi16(_mm256_min_epi16(_mm256_max_epi16(_mm256_sub_epi16(qs1, fout), s_min), s_max), half);
        __m256i o_p1 = _mm256_add_epi16(_mm256_min_epi16(_mm256_max_epi16(_mm256_add_epi16(ps1, fout), s_min), s_max), half);
        __m256i outer_m = _mm256_andnot_si256(hev, mask4);
        mp7 = _mm256_blendv_epi8(mp7, o_p0, mask4);
        mq0 = _mm256_blendv_epi8(mq0, o_q0, mask4);
        mp6 = _mm256_blendv_epi8(mp6, o_p1, outer_m);
        mq1 = _mm256_blendv_epi8(mq1, o_q1, outer_m);
    }

    if (_mm256_testz_si256(f4_mask, f4_mask)) {
        p[6] = mp6; p[7] = mp7; q[0] = mq0; q[1] = mq1;
        return 1;
    }

    __m256i np[8], nq[8];
    for (int i = 0; i < 8; i++) { np[i] = p[i]; nq[i] = q[i]; }
    np[6] = mp6; np[7] = mp7; nq[0] = mq0; nq[1] = mq1;
    int mk = ktv_vp9_lf_f4_16_avx2(p, q, taps, bd, f4_mask, np, nq);

    for (int i = 0; i < 8; i++) { p[i] = np[i]; q[i] = nq[i]; }
    return mk;
}

KTV_TARGET_AVX2 KTV_NOINLINE
static void ktv_vp9_lf_f4_8_vec_avx2(
    __m128i p[8], __m128i q[8], int32_t taps, int32_t bd,
    __m128i f4_mask, __m128i mp6, __m128i mp7, __m128i mq0, __m128i mq1) {
    const __m128i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m128i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];
    __m128i np[8], nq[8];
    for (int i = 0; i < 8; i++) { np[i] = p[i]; nq[i] = q[i]; }
    np[6] = mp6; np[7] = mp7; nq[0] = mq0; nq[1] = mq1;

    __m128i f5_mask = _mm_setzero_si128();
    if (taps == 16) {
        __m128i vthr = _mm_set1_epi16((int16_t)(1 << (bd - 8)));
        __m128i f5 = _mm_max_epi16(ktv_absdiff16_128(p[3], p0), ktv_absdiff16_128(q[4], q0));
        f5 = _mm_max_epi16(f5, _mm_max_epi16(ktv_absdiff16_128(p[2], p0), ktv_absdiff16_128(q[5], q0)));
        f5 = _mm_max_epi16(f5, _mm_max_epi16(ktv_absdiff16_128(p[1], p0), ktv_absdiff16_128(q[6], q0)));
        f5 = _mm_max_epi16(f5, _mm_max_epi16(ktv_absdiff16_128(p[0], p0), ktv_absdiff16_128(q[7], q0)));
        f5_mask = _mm_andnot_si128(_mm_cmpgt_epi16(f5, vthr), f4_mask);
    }

    __m128i mask8 = _mm_andnot_si128(f5_mask, f4_mask);
    const __m128i v4 = _mm_set1_epi16(4);
    const __m128i vmax = _mm_set1_epi16((int16_t)((1 << bd) - 1));
    const __m128i zero = _mm_setzero_si128();

    if (!_mm_testz_si128(mask8, mask8)) {
        __m128i sum_p1_q0 = _mm_add_epi16(_mm_add_epi16(p1, p0), q0);
        __m128i o_p2 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_mullo_epi16(p3, _mm_set1_epi16(3)), _mm_slli_epi16(p2, 1)), _mm_add_epi16(sum_p1_q0, v4)), 3);
        __m128i o_p1 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_slli_epi16(p3, 1), p2), _mm_add_epi16(_mm_add_epi16(p1, sum_p1_q0), _mm_add_epi16(q1, v4))), 3);
        __m128i mid = _mm_add_epi16(_mm_add_epi16(p2, sum_p1_q0), _mm_add_epi16(q1, q2));
        __m128i o_p0 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p3, _mm_add_epi16(mid, p0)), v4), 3);
        __m128i o_q0 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(q3, _mm_add_epi16(mid, q0)), v4), 3);
        __m128i sum_q1_p0 = _mm_add_epi16(_mm_add_epi16(p0, q0), q1);
        __m128i o_q1 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_slli_epi16(q3, 1), q2), _mm_add_epi16(_mm_add_epi16(q1, sum_q1_p0), _mm_add_epi16(p1, v4))), 3);
        __m128i o_q2 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_mullo_epi16(q3, _mm_set1_epi16(3)), _mm_slli_epi16(q2, 1)), _mm_add_epi16(sum_q1_p0, v4)), 3);

        np[5] = _mm_blendv_epi8(np[5], _mm_min_epi16(_mm_max_epi16(o_p2, zero), vmax), mask8);
        np[6] = _mm_blendv_epi8(np[6], _mm_min_epi16(_mm_max_epi16(o_p1, zero), vmax), mask8);
        np[7] = _mm_blendv_epi8(np[7], _mm_min_epi16(_mm_max_epi16(o_p0, zero), vmax), mask8);
        nq[0] = _mm_blendv_epi8(nq[0], _mm_min_epi16(_mm_max_epi16(o_q0, zero), vmax), mask8);
        nq[1] = _mm_blendv_epi8(nq[1], _mm_min_epi16(_mm_max_epi16(o_q1, zero), vmax), mask8);
        nq[2] = _mm_blendv_epi8(nq[2], _mm_min_epi16(_mm_max_epi16(o_q2, zero), vmax), mask8);
    }

    if (!_mm_testz_si128(f5_mask, f5_mask)) {
        ktv_vp9_lf_16tap_8_avx2(p, q, f5_mask, vmax, np, nq);
    }
    for (int i = 0; i < 8; i++) { p[i] = np[i]; q[i] = nq[i]; }
}

KTV_TARGET_AVX2
static int ktv_vp9_lf_filter_8_vec(
    __m128i p[8], __m128i q[8], int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr, int32_t bd) {
    const __m128i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m128i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];

    __m128i flat_d = _mm_max_epi16(ktv_absdiff16_128(p3, p2), ktv_absdiff16_128(p2, p1));
    flat_d = _mm_max_epi16(flat_d, ktv_absdiff16_128(p1, p0));
    flat_d = _mm_max_epi16(flat_d, ktv_absdiff16_128(q3, q2));
    flat_d = _mm_max_epi16(flat_d, ktv_absdiff16_128(q2, q1));
    flat_d = _mm_max_epi16(flat_d, ktv_absdiff16_128(q1, q0));
    __m128i bad_lim = _mm_cmpgt_epi16(flat_d, _mm_set1_epi16((int16_t)lim));

    __m128i edge_d = _mm_add_epi16(
        _mm_slli_epi16(ktv_absdiff16_128(p0, q0), 1),
        _mm_srai_epi16(ktv_absdiff16_128(p1, q1), 1));
    __m128i bad_mblim = _mm_cmpgt_epi16(edge_d, _mm_set1_epi16((int16_t)mblim));
    __m128i active = _mm_andnot_si128(_mm_or_si128(bad_lim, bad_mblim), _mm_set1_epi16(-1));
    if (_mm_testz_si128(active, active)) return 0;

    __m128i f4_mask = _mm_setzero_si128();
    if (taps > 4) {
        __m128i vthr = _mm_set1_epi16((int16_t)(1 << (bd - 8)));
        __m128i f4 = _mm_max_epi16(ktv_absdiff16_128(p1, p0), ktv_absdiff16_128(q1, q0));
        f4 = _mm_max_epi16(f4, _mm_max_epi16(ktv_absdiff16_128(p2, p0), ktv_absdiff16_128(q2, q0)));
        f4 = _mm_max_epi16(f4, _mm_max_epi16(ktv_absdiff16_128(p3, p0), ktv_absdiff16_128(q3, q0)));
        f4_mask = _mm_andnot_si128(_mm_cmpgt_epi16(f4, vthr), active);
    }

    __m128i mask4 = _mm_andnot_si128(f4_mask, active);
    __m128i mp6 = p[6], mp7 = p[7], mq0 = q[0], mq1 = q[1];

    if (!_mm_testz_si128(mask4, mask4)) {
        const __m128i half = _mm_set1_epi16((int16_t)(1 << (bd - 1)));
        const __m128i s_min = _mm_set1_epi16((int16_t)(-(1 << (bd - 1))));
        const __m128i s_max = _mm_set1_epi16((int16_t)((1 << (bd - 1)) - 1));
        __m128i ps1 = _mm_sub_epi16(p1, half), ps0 = _mm_sub_epi16(p0, half);
        __m128i qs0 = _mm_sub_epi16(q0, half), qs1 = _mm_sub_epi16(q1, half);
        __m128i hev_d = _mm_max_epi16(ktv_absdiff16_128(p1, p0), ktv_absdiff16_128(q1, q0));
        __m128i hev = _mm_cmpgt_epi16(hev_d, _mm_set1_epi16((int16_t)hev_thr));
        __m128i flt = _mm_and_si128(hev, _mm_min_epi16(_mm_max_epi16(_mm_sub_epi16(ps1, qs1), s_min), s_max));
        __m128i q0_p0_3 = _mm_mullo_epi16(_mm_sub_epi16(qs0, ps0), _mm_set1_epi16(3));
        flt = _mm_min_epi16(_mm_max_epi16(_mm_add_epi16(flt, q0_p0_3), s_min), s_max);
        __m128i f1 = _mm_srai_epi16(_mm_min_epi16(_mm_max_epi16(_mm_add_epi16(flt, _mm_set1_epi16(4)), s_min), s_max), 3);
        __m128i f2 = _mm_srai_epi16(_mm_min_epi16(_mm_max_epi16(_mm_add_epi16(flt, _mm_set1_epi16(3)), s_min), s_max), 3);
        __m128i o_q0 = _mm_add_epi16(_mm_min_epi16(_mm_max_epi16(_mm_sub_epi16(qs0, f1), s_min), s_max), half);
        __m128i o_p0 = _mm_add_epi16(_mm_min_epi16(_mm_max_epi16(_mm_add_epi16(ps0, f2), s_min), s_max), half);
        __m128i fout = _mm_srai_epi16(_mm_add_epi16(f1, _mm_set1_epi16(1)), 1);
        __m128i o_q1 = _mm_add_epi16(_mm_min_epi16(_mm_max_epi16(_mm_sub_epi16(qs1, fout), s_min), s_max), half);
        __m128i o_p1 = _mm_add_epi16(_mm_min_epi16(_mm_max_epi16(_mm_add_epi16(ps1, fout), s_min), s_max), half);
        __m128i outer_m = _mm_andnot_si128(hev, mask4);
        mp7 = _mm_blendv_epi8(mp7, o_p0, mask4);
        mq0 = _mm_blendv_epi8(mq0, o_q0, mask4);
        mp6 = _mm_blendv_epi8(mp6, o_p1, outer_m);
        mq1 = _mm_blendv_epi8(mq1, o_q1, outer_m);
    }

    if (_mm_testz_si128(f4_mask, f4_mask)) {
        p[6] = mp6; p[7] = mp7; q[0] = mq0; q[1] = mq1;
        return 1;
    }

    ktv_vp9_lf_f4_8_vec_avx2(p, q, taps, bd, f4_mask, mp6, mp7, mq0, mq1);
    return 1;
}

KTV_TARGET_AVX2
static inline __m256i ktv_vp9_vec_i16x2(int32_t v0, int32_t v1) {
    return _mm256_set_m128i(_mm_set1_epi16((int16_t)v1), _mm_set1_epi16((int16_t)v0));
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge16_u16_vec_avx2(
    uint16_t *buf, int64_t off, int64_t step,
    int32_t taps, int32_t mb0, int32_t lm0, int32_t hv0,
    int32_t mb1, int32_t lm1, int32_t hv1, int32_t bd) {
    __m256i p[8], q[8];
    uint16_t *ptr = buf + off;
    __m256i v_mb = ktv_vp9_vec_i16x2(mb0, mb1);
    __m256i v_lm = ktv_vp9_vec_i16x2(lm0, lm1);
    __m256i v_hv = ktv_vp9_vec_i16x2(hv0, hv1);
    if (taps == 16) {
        for (int i = 0; i < 8; i++) {
            p[i] = _mm256_loadu_si256((const __m256i *)(ptr + (i - 8) * step));
            q[i] = _mm256_loadu_si256((const __m256i *)(ptr + i * step));
        }
        int mk = ktv_vp9_lf_filter_16_vec_v(p, q, 16, v_mb, v_lm, v_hv, bd);
        if (!mk) return;
        if (mk == 1) {
            _mm256_storeu_si256((__m256i *)(ptr - 2 * step), p[6]);
            _mm256_storeu_si256((__m256i *)(ptr - 1 * step), p[7]);
            _mm256_storeu_si256((__m256i *)(ptr + 0 * step), q[0]);
            _mm256_storeu_si256((__m256i *)(ptr + 1 * step), q[1]);
        } else if (mk == 2) {
            for (int i = 5; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 3; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
        } else {
            for (int i = 1; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 7; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
        }
    } else {
        for (int i = 0; i < 4; i++) p[i] = q[i + 4] = _mm256_setzero_si256();
        for (int i = 4; i < 8; i++) p[i] = _mm256_loadu_si256((const __m256i *)(ptr + (i - 8) * step));
        for (int i = 0; i < 4; i++) q[i] = _mm256_loadu_si256((const __m256i *)(ptr + i * step));
        int mk = ktv_vp9_lf_filter_16_vec_v(p, q, taps, v_mb, v_lm, v_hv, bd);
        if (!mk) return;
        if (mk == 1) {
            _mm256_storeu_si256((__m256i *)(ptr - 2 * step), p[6]);
            _mm256_storeu_si256((__m256i *)(ptr - 1 * step), p[7]);
            _mm256_storeu_si256((__m256i *)(ptr + 0 * step), q[0]);
            _mm256_storeu_si256((__m256i *)(ptr + 1 * step), q[1]);
        } else {
            for (int i = 5; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 3; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
        }
    }
}

KTV_TARGET_AVX2
static inline void ktv_transpose_8x8x2_u16(__m256i r[8]) {
    __m256i t0 = _mm256_unpacklo_epi16(r[0], r[1]);
    __m256i t1 = _mm256_unpackhi_epi16(r[0], r[1]);
    __m256i t2 = _mm256_unpacklo_epi16(r[2], r[3]);
    __m256i t3 = _mm256_unpackhi_epi16(r[2], r[3]);
    __m256i t4 = _mm256_unpacklo_epi16(r[4], r[5]);
    __m256i t5 = _mm256_unpackhi_epi16(r[4], r[5]);
    __m256i t6 = _mm256_unpacklo_epi16(r[6], r[7]);
    __m256i t7 = _mm256_unpackhi_epi16(r[6], r[7]);
    __m256i u0 = _mm256_unpacklo_epi32(t0, t2);
    __m256i u1 = _mm256_unpackhi_epi32(t0, t2);
    __m256i u2 = _mm256_unpacklo_epi32(t1, t3);
    __m256i u3 = _mm256_unpackhi_epi32(t1, t3);
    __m256i u4 = _mm256_unpacklo_epi32(t4, t6);
    __m256i u5 = _mm256_unpackhi_epi32(t4, t6);
    __m256i u6 = _mm256_unpacklo_epi32(t5, t7);
    __m256i u7 = _mm256_unpackhi_epi32(t5, t7);
    r[0] = _mm256_unpacklo_epi64(u0, u4);
    r[1] = _mm256_unpackhi_epi64(u0, u4);
    r[2] = _mm256_unpacklo_epi64(u1, u5);
    r[3] = _mm256_unpackhi_epi64(u1, u5);
    r[4] = _mm256_unpacklo_epi64(u2, u6);
    r[5] = _mm256_unpackhi_epi64(u2, u6);
    r[6] = _mm256_unpacklo_epi64(u3, u7);
    r[7] = _mm256_unpackhi_epi64(u3, u7);
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge16_vert_u16_vec_avx2(
    uint16_t *buf, int64_t off, int64_t stride,
    int32_t taps, int32_t mb0, int32_t lm0, int32_t hv0,
    int32_t mb1, int32_t lm1, int32_t hv1, int32_t bd) {
    uint16_t *ptr = buf + off;
    __m256i p[8], q[8];
    if (taps == 16) {
        for (int r = 0; r < 8; r++) {
            p[r] = _mm256_set_m128i(
                _mm_loadu_si128((const __m128i *)(ptr + (r + 8) * stride - 8)),
                _mm_loadu_si128((const __m128i *)(ptr + r * stride - 8)));
        }
        ktv_transpose_8x8x2_u16(p);
        for (int r = 0; r < 8; r++) {
            q[r] = _mm256_set_m128i(
                _mm_loadu_si128((const __m128i *)(ptr + (r + 8) * stride)),
                _mm_loadu_si128((const __m128i *)(ptr + r * stride)));
        }
        ktv_transpose_8x8x2_u16(q);
        int mk = ktv_vp9_lf_filter_16_vec_v(
            p, q, 16, ktv_vp9_vec_i16x2(mb0, mb1), ktv_vp9_vec_i16x2(lm0, lm1), ktv_vp9_vec_i16x2(hv0, hv1), bd);
        if (!mk) return;
        if (mk < 3) {
            __m256i blk[8] = { p[4], p[5], p[6], p[7], q[0], q[1], q[2], q[3] };
            ktv_transpose_8x8x2_u16(blk);
            for (int r = 0; r < 8; r++) {
                _mm_storeu_si128((__m128i *)(ptr + r * stride - 4), _mm256_castsi256_si128(blk[r]));
                _mm_storeu_si128((__m128i *)(ptr + (r + 8) * stride - 4), _mm256_extracti128_si256(blk[r], 1));
            }
            return;
        }
        ktv_transpose_8x8x2_u16(p);
        ktv_transpose_8x8x2_u16(q);
        for (int r = 0; r < 8; r++) {
            _mm_storeu_si128((__m128i *)(ptr + r * stride - 8), _mm256_castsi256_si128(p[r]));
            _mm_storeu_si128((__m128i *)(ptr + r * stride), _mm256_castsi256_si128(q[r]));
            _mm_storeu_si128((__m128i *)(ptr + (r + 8) * stride - 8), _mm256_extracti128_si256(p[r], 1));
            _mm_storeu_si128((__m128i *)(ptr + (r + 8) * stride), _mm256_extracti128_si256(q[r], 1));
        }
    } else {
        __m256i blk[8];
        for (int r = 0; r < 8; r++) {
            blk[r] = _mm256_set_m128i(
                _mm_loadu_si128((const __m128i *)(ptr + (r + 8) * stride - 4)),
                _mm_loadu_si128((const __m128i *)(ptr + r * stride - 4)));
        }
        ktv_transpose_8x8x2_u16(blk);
        for (int i = 0; i < 4; i++) {
            p[i] = _mm256_setzero_si256();
            p[4 + i] = blk[i];
            q[i] = blk[4 + i];
            q[4 + i] = _mm256_setzero_si256();
        }
        if (!ktv_vp9_lf_filter_16_vec_v(
                p, q, taps, ktv_vp9_vec_i16x2(mb0, mb1), ktv_vp9_vec_i16x2(lm0, lm1), ktv_vp9_vec_i16x2(hv0, hv1), bd)) return;
        for (int i = 0; i < 4; i++) { blk[i] = p[4 + i]; blk[4 + i] = q[i]; }
        ktv_transpose_8x8x2_u16(blk);
        for (int r = 0; r < 8; r++) {
            _mm_storeu_si128((__m128i *)(ptr + r * stride - 4), _mm256_castsi256_si128(blk[r]));
            _mm_storeu_si128((__m128i *)(ptr + (r + 8) * stride - 4), _mm256_extracti128_si256(blk[r], 1));
        }
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge_avx2(
    uint16_t *buf, int64_t off, int64_t step, int64_t adv,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr, int32_t bd) {
    __m128i p[8], q[8];
    if (adv == 1) {
        uint16_t *ptr = buf + off;
        if (taps == 16) {
            for (int i = 0; i < 8; i++) {
                p[i] = _mm_loadu_si128((const __m128i *)(ptr + (i - 8) * step));
                q[i] = _mm_loadu_si128((const __m128i *)(ptr + i * step));
            }
            if (!ktv_vp9_lf_filter_8_vec(p, q, 16, mblim, lim, hev_thr, bd)) return;
            for (int i = 1; i < 8; i++) _mm_storeu_si128((__m128i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 7; i++) _mm_storeu_si128((__m128i *)(ptr + i * step), q[i]);
        } else {
            for (int i = 0; i < 4; i++) p[i] = q[i + 4] = _mm_setzero_si128();
            for (int i = 4; i < 8; i++) p[i] = _mm_loadu_si128((const __m128i *)(ptr + (i - 8) * step));
            for (int i = 0; i < 4; i++) q[i] = _mm_loadu_si128((const __m128i *)(ptr + i * step));
            if (!ktv_vp9_lf_filter_8_vec(p, q, taps, mblim, lim, hev_thr, bd)) return;
            for (int i = 5; i < 8; i++) _mm_storeu_si128((__m128i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 3; i++) _mm_storeu_si128((__m128i *)(ptr + i * step), q[i]);
        }
        return;
    }

    uint16_t *ptr = buf + off;
    if (taps == 16) {
        for (int r = 0; r < 8; r++) {
            p[r] = _mm_loadu_si128((const __m128i *)(ptr + r * adv - 8));
            q[r] = _mm_loadu_si128((const __m128i *)(ptr + r * adv));
        }
        ktv_transpose_8x8_u16(p);
        ktv_transpose_8x8_u16(q);
        if (!ktv_vp9_lf_filter_8_vec(p, q, 16, mblim, lim, hev_thr, bd)) return;
        ktv_transpose_8x8_u16(p);
        ktv_transpose_8x8_u16(q);
        for (int r = 0; r < 8; r++) {
            _mm_storeu_si128((__m128i *)(ptr + r * adv - 8), p[r]);
            _mm_storeu_si128((__m128i *)(ptr + r * adv), q[r]);
        }
    } else {
        __m128i blk[8];
        for (int r = 0; r < 8; r++) blk[r] = _mm_loadu_si128((const __m128i *)(ptr + r * adv - 4));
        ktv_transpose_8x8_u16(blk);
        for (int i = 0; i < 4; i++) { p[i] = _mm_setzero_si128(); p[4 + i] = blk[i]; q[i] = blk[4 + i]; q[4 + i] = _mm_setzero_si128(); }
        if (!ktv_vp9_lf_filter_8_vec(p, q, taps, mblim, lim, hev_thr, bd)) return;
        for (int i = 0; i < 4; i++) { blk[i] = p[4 + i]; blk[4 + i] = q[i]; }
        ktv_transpose_8x8_u16(blk);
        for (int r = 0; r < 8; r++) _mm_storeu_si128((__m128i *)(ptr + r * adv - 4), blk[r]);
    }
}

#endif

void ktv_vp9_lf_edge_n_u16(
    ktv_u16_rw buf, int64_t off, int64_t step, int64_t adv,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr, int32_t bd) {
    if (!buf.data || buf.len <= 0 || step <= 0 || adv <= 0 || bd < 8 || bd > 16) return;
    if (taps != 4 && taps != 8 && taps != 16) return;
    int64_t half = (taps == 16) ? 8 : 4;
    int64_t back = 0;
    if (!ktv_mul_i64_ok(half, step, &back) || off < back) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2)) {
        int64_t a7 = 0, st = 0, tail = 0, max_idx = 0;
        if ((adv == 1 || step == 1) &&
            ktv_mul_i64_ok(7, adv, &a7) && ktv_mul_i64_ok(half - 1, step, &st) &&
            ktv_add_i64_ok(a7, st, &tail) && ktv_add_i64_ok(off, tail, &max_idx) &&
            max_idx < buf.len) {
            ktv_vp9_lf_edge_avx2(buf.data, off, step, adv, taps, mblim, lim, hev_thr, bd);
            return;
        }
    }
#endif
    ktv_vp9_lf_edge_scalar(buf.data, buf.len, off, step, adv, taps, mblim, lim, hev_thr, bd);
}

// --- VP9 Intra Prediction Helpers (u16) ---

void ktv_vp9_pred_intra_basic_u16(
    ktv_u16_rw dst, int64_t off, int64_t stride, int64_t bs,
    ktv_u16_ro above, ktv_u16_ro left, int32_t mode, int32_t have_top, int32_t have_left, int32_t bd) {
    if (!dst.data || !above.data || !left.data || bs <= 0 || bs > 64 || bd < 1 || bd > 16) return;
    if (mode != 0 && mode != 1 && mode != 2 && mode != 9) return;
    if (!ktv_plane_bounds_ok(dst.len, off, stride, bs, bs)) return;
    if (above.len < bs + 1 || left.len < bs) return;

    uint16_t *d = dst.data + off;
    if (mode == 0) { // DC
        uint16_t dc = (uint16_t)(1 << (bd - 1));
        if (have_top && have_left) {
            int32_t sum = 0;
            for (int64_t i = 0; i < bs; i++) sum += (int32_t)above.data[1 + i] + (int32_t)left.data[i];
            dc = (uint16_t)((sum + (int32_t)bs) / (2 * (int32_t)bs));
        } else if (have_top) {
            int32_t sum = 0;
            for (int64_t i = 0; i < bs; i++) sum += (int32_t)above.data[1 + i];
            dc = (uint16_t)((sum + ((int32_t)bs >> 1)) / (int32_t)bs);
        } else if (have_left) {
            int32_t sum = 0;
            for (int64_t i = 0; i < bs; i++) sum += (int32_t)left.data[i];
            dc = (uint16_t)((sum + ((int32_t)bs >> 1)) / (int32_t)bs);
        }
        for (int64_t r = 0; r < bs; r++) {
            uint16_t *rp = d + r * stride;
            for (int64_t c = 0; c < bs; c++) rp[c] = dc;
        }
    } else if (mode == 1) { // V
        const uint16_t *abv = above.data + 1;
        for (int64_t r = 0; r < bs; r++) memcpy(d + r * stride, abv, (size_t)bs * 2);
    } else if (mode == 2) { // H
        for (int64_t r = 0; r < bs; r++) {
            uint16_t v = left.data[r];
            uint16_t *rp = d + r * stride;
            for (int64_t c = 0; c < bs; c++) rp[c] = v;
        }
    } else if (mode == 9) { // TM
        int32_t tl = above.data[0];
        int32_t max_v = (1 << bd) - 1;
        const uint16_t *abv = above.data + 1;
        for (int64_t r = 0; r < bs; r++) {
            int32_t l_tl = (int32_t)left.data[r] - tl;
            uint16_t *rp = d + r * stride;
            for (int64_t c = 0; c < bs; c++) rp[c] = ktv_vp9_clamp_bd((int32_t)abv[c] + l_tl, max_v);
        }
    }
}

void ktv_vp9_fill_i32(ktv_i32_rw dst, int32_t val) {
    if (!dst.data || dst.len <= 0 || (uint64_t)dst.len > SIZE_MAX / sizeof(int32_t)) return;
    if (val == 0) {
        memset(dst.data, 0, (size_t)dst.len * sizeof(int32_t));
    } else if (val == -1) {
        memset(dst.data, 0xFF, (size_t)dst.len * sizeof(int32_t));
    } else {
        for (int64_t i = 0; i < dst.len; i++) dst.data[i] = val;
    }
}

// ============================================================================
// VP9 Native 8-bit (u8) Kernels (MC, Intra, Transforms, Loopfilter)
// ============================================================================

static void ktv_vp9_copy_avg_u8_scalar(
    const uint8_t *src, int64_t sstride, uint8_t *dst, int64_t dstride, int64_t w, int64_t h, int32_t avg) {
    if (!avg) {
        for (int64_t y = 0; y < h; y++) memcpy(dst + y * dstride, src + y * sstride, (size_t)w);
        return;
    }
    for (int64_t y = 0; y < h; y++) {
        uint8_t *d = dst + y * dstride;
        const uint8_t *s = src + y * sstride;
        for (int64_t x = 0; x < w; x++) d[x] = (uint8_t)(((int32_t)d[x] + (int32_t)s[x] + 1) >> 1);
    }
}

static void ktv_vp9_convolve_h_u8_scalar(
    const uint8_t *src, int64_t sstride, uint8_t *dst, int64_t dstride,
    int64_t w, int64_t h, const int16_t *f, int32_t avg) {
    const int32_t f0 = f[0], f1 = f[1], f2 = f[2], f3 = f[3], f4 = f[4], f5 = f[5], f6 = f[6], f7 = f[7];
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *s = src + y * sstride;
        uint8_t *d = dst + y * dstride;
        for (int64_t x = 0; x < w; x++) {
            int32_t sum = s[x - 3] * f0 + s[x - 2] * f1 + s[x - 1] * f2 + s[x] * f3 +
                          s[x + 1] * f4 + s[x + 2] * f5 + s[x + 3] * f6 + s[x + 4] * f7 + 64;
            uint8_t v = ktv_clamp_u8(ktv_sra32(sum, 7));
            d[x] = avg ? (uint8_t)(((int32_t)d[x] + (int32_t)v + 1) >> 1) : v;
        }
    }
}

static void ktv_vp9_convolve_v_u8_scalar(
    const uint8_t *src, int64_t sstride, uint8_t *dst, int64_t dstride,
    int64_t w, int64_t h, const int16_t *f, int32_t avg) {
    const int32_t f0 = f[0], f1 = f[1], f2 = f[2], f3 = f[3], f4 = f[4], f5 = f[5], f6 = f[6], f7 = f[7];
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *s = src + y * sstride;
        uint8_t *d = dst + y * dstride;
        for (int64_t x = 0; x < w; x++) {
            int32_t sum = s[x - s3] * f0 + s[x - s2] * f1 + s[x - sstride] * f2 + s[x] * f3 +
                          s[x + sstride] * f4 + s[x + s2] * f5 + s[x + s3] * f6 + s[x + s4] * f7 + 64;
            uint8_t v = ktv_clamp_u8(ktv_sra32(sum, 7));
            d[x] = avg ? (uint8_t)(((int32_t)d[x] + (int32_t)v + 1) >> 1) : v;
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)

KTV_TARGET_AVX2
static void ktv_vp9_copy_avg_u8_avx2(
    const uint8_t *src, int64_t sstride, uint8_t *dst, int64_t dstride, int64_t w, int64_t h, int32_t avg) {
    if (!avg) {
        if (w >= 32) {
            for (int64_t y = 0; y < h; y++) {
                const uint8_t *s = src + y * sstride;
                uint8_t *d = dst + y * dstride;
                for (int64_t x = 0; x < w; x += 32) {
                    _mm256_storeu_si256((__m256i *)(d + x), _mm256_loadu_si256((const __m256i *)(s + x)));
                }
            }
        } else if (w == 16) {
            for (int64_t y = 0; y < h; y++) {
                _mm_storeu_si128((__m128i *)(dst + y * dstride), _mm_loadu_si128((const __m128i *)(src + y * sstride)));
            }
        } else if (w == 8) {
            for (int64_t y = 0; y < h; y++) {
                _mm_storel_epi64((__m128i *)(dst + y * dstride), _mm_loadl_epi64((const __m128i *)(src + y * sstride)));
            }
        } else {
            for (int64_t y = 0; y < h; y++) {
                ktv_store_u32_unaligned(dst + y * dstride, ktv_load_u32_unaligned(src + y * sstride));
            }
        }
        return;
    }
    if (w >= 32) {
        for (int64_t y = 0; y < h; y++) {
            const uint8_t *s = src + y * sstride;
            uint8_t *d = dst + y * dstride;
            for (int64_t x = 0; x < w; x += 32) {
                __m256i sv = _mm256_loadu_si256((const __m256i *)(s + x));
                __m256i dv = _mm256_loadu_si256((const __m256i *)(d + x));
                _mm256_storeu_si256((__m256i *)(d + x), _mm256_avg_epu8(dv, sv));
            }
        }
    } else if (w == 16) {
        for (int64_t y = 0; y < h; y++) {
            __m128i sv = _mm_loadu_si128((const __m128i *)(src + y * sstride));
            __m128i dv = _mm_loadu_si128((const __m128i *)(dst + y * dstride));
            _mm_storeu_si128((__m128i *)(dst + y * dstride), _mm_avg_epu8(dv, sv));
        }
    } else if (w == 8) {
        for (int64_t y = 0; y < h; y++) {
            __m128i sv = _mm_loadl_epi64((const __m128i *)(src + y * sstride));
            __m128i dv = _mm_loadl_epi64((const __m128i *)(dst + y * dstride));
            _mm_storel_epi64((__m128i *)(dst + y * dstride), _mm_avg_epu8(dv, sv));
        }
    } else {
        for (int64_t y = 0; y < h; y++) {
            __m128i sv = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(src + y * sstride));
            __m128i dv = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(dst + y * dstride));
            ktv_store_u32_unaligned(dst + y * dstride, (uint32_t)_mm_cvtsi128_si32(_mm_avg_epu8(dv, sv)));
        }
    }
}

static inline int16_t ktv_pack_i8x2(int16_t a, int16_t b) {
    return (int16_t)((uint16_t)(uint8_t)(int8_t)a | ((uint16_t)(uint8_t)(int8_t)b << 8));
}

KTV_TARGET_AVX2
static inline __m256i ktv_vp9_conv_u8_finish_256(__m256i s01, __m256i s23, __m256i s45, __m256i s67) {
    // Defense(int16-conv): all 64 VP9 8-tap phases yield sum in [-13770, 46410] and pair products in [-6120, 32640].
    // Cost: shifting by 16320 adds one sub/add pair while avoiding 32-bit widening per 16 pixels.
    const __m256i bias = _mm256_set1_epi16(16320);
    const __m256i c128 = _mm256_set1_epi16(128);
    __m256i sum = _mm256_add_epi16(_mm256_add_epi16(s01, s23), _mm256_add_epi16(s45, s67));
    return _mm256_add_epi16(_mm256_srai_epi16(_mm256_sub_epi16(sum, bias), 7), c128);
}

KTV_TARGET_AVX2
static inline __m128i ktv_vp9_conv_u8_finish_128(__m128i s01, __m128i s23, __m128i s45, __m128i s67) {
    const __m128i bias = _mm_set1_epi16(16320);
    const __m128i c128 = _mm_set1_epi16(128);
    __m128i sum = _mm_add_epi16(_mm_add_epi16(s01, s23), _mm_add_epi16(s45, s67));
    return _mm_add_epi16(_mm_srai_epi16(_mm_sub_epi16(sum, bias), 7), c128);
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_h_u8_avx2(
    const uint8_t *src, int64_t sstride, uint8_t *dst, int64_t dstride,
    int64_t w, int64_t h, const int16_t *f, int32_t avg) {
    const __m256i f01 = _mm256_set1_epi16(ktv_pack_i8x2(f[0], f[1]));
    const __m256i f23 = _mm256_set1_epi16(ktv_pack_i8x2(f[2], f[3]));
    const __m256i f45 = _mm256_set1_epi16(ktv_pack_i8x2(f[4], f[5]));
    const __m256i f67 = _mm256_set1_epi16(ktv_pack_i8x2(f[6], f[7]));

    if (w >= 32) {
        for (int64_t y = 0; y < h; y++) {
            const uint8_t *s = src + y * sstride - 3;
            uint8_t *d = dst + y * dstride;
            for (int64_t x = 0; x < w; x += 32) {
                const uint8_t *p = s + x;
                __m256i ev = ktv_vp9_conv_u8_finish_256(
                    _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i *)(p + 0)), f01),
                    _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i *)(p + 2)), f23),
                    _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i *)(p + 4)), f45),
                    _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i *)(p + 6)), f67));
                __m256i od = ktv_vp9_conv_u8_finish_256(
                    _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i *)(p + 1)), f01),
                    _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i *)(p + 3)), f23),
                    _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i *)(p + 5)), f45),
                    _mm256_maddubs_epi16(_mm256_loadu_si256((const __m256i *)(p + 7)), f67));
                __m256i res = _mm256_packus_epi16(_mm256_unpacklo_epi16(ev, od), _mm256_unpackhi_epi16(ev, od));
                if (avg) res = _mm256_avg_epu8(_mm256_loadu_si256((const __m256i *)(d + x)), res);
                _mm256_storeu_si256((__m256i *)(d + x), res);
            }
        }
        return;
    }

    const __m128i f01_128 = _mm256_castsi256_si128(f01);
    const __m128i f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45);
    const __m128i f67_128 = _mm256_castsi256_si128(f67);
    if (w >= 16) {
        const __m256i f01_2 = f01, f23_2 = f23, f45_2 = f45, f67_2 = f67;
        int64_t y = 0;
        for (; y + 1 < h; y += 2) {
            const uint8_t *p0 = src + y * sstride - 3;
            const uint8_t *p1 = p0 + sstride;
            uint8_t *d0 = dst + y * dstride;
            uint8_t *d1 = d0 + dstride;
            __m256i ev = ktv_vp9_conv_u8_finish_256(
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 0)), _mm_loadu_si128((const __m128i *)(p0 + 0))), f01_2),
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 2)), _mm_loadu_si128((const __m128i *)(p0 + 2))), f23_2),
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 4)), _mm_loadu_si128((const __m128i *)(p0 + 4))), f45_2),
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 6)), _mm_loadu_si128((const __m128i *)(p0 + 6))), f67_2));
            __m256i od = ktv_vp9_conv_u8_finish_256(
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 1)), _mm_loadu_si128((const __m128i *)(p0 + 1))), f01_2),
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 3)), _mm_loadu_si128((const __m128i *)(p0 + 3))), f23_2),
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 5)), _mm_loadu_si128((const __m128i *)(p0 + 5))), f45_2),
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(p1 + 7)), _mm_loadu_si128((const __m128i *)(p0 + 7))), f67_2));
            __m256i res = _mm256_packus_epi16(_mm256_unpacklo_epi16(ev, od), _mm256_unpackhi_epi16(ev, od));
            if (avg) res = _mm256_avg_epu8(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)d1), _mm_loadu_si128((const __m128i *)d0)), res);
            _mm_storeu_si128((__m128i *)d0, _mm256_castsi256_si128(res));
            _mm_storeu_si128((__m128i *)d1, _mm256_extracti128_si256(res, 1));
        }
        for (; y < h; y++) {
            const uint8_t *p = src + y * sstride - 3;
            uint8_t *d = dst + y * dstride;
            __m128i ev = ktv_vp9_conv_u8_finish_128(
                _mm_maddubs_epi16(_mm_loadu_si128((const __m128i *)(p + 0)), f01_128),
                _mm_maddubs_epi16(_mm_loadu_si128((const __m128i *)(p + 2)), f23_128),
                _mm_maddubs_epi16(_mm_loadu_si128((const __m128i *)(p + 4)), f45_128),
                _mm_maddubs_epi16(_mm_loadu_si128((const __m128i *)(p + 6)), f67_128));
            __m128i od = ktv_vp9_conv_u8_finish_128(
                _mm_maddubs_epi16(_mm_loadu_si128((const __m128i *)(p + 1)), f01_128),
                _mm_maddubs_epi16(_mm_loadu_si128((const __m128i *)(p + 3)), f23_128),
                _mm_maddubs_epi16(_mm_loadu_si128((const __m128i *)(p + 5)), f45_128),
                _mm_maddubs_epi16(_mm_loadu_si128((const __m128i *)(p + 7)), f67_128));
            __m128i res = _mm_packus_epi16(_mm_unpacklo_epi16(ev, od), _mm_unpackhi_epi16(ev, od));
            if (avg) res = _mm_avg_epu8(_mm_loadu_si128((const __m128i *)d), res);
            _mm_storeu_si128((__m128i *)d, res);
        }
        return;
    }

    if (w == 8) {
        const __m256i sh01 = _mm256_broadcastsi128_si256(_mm_setr_epi8(0, 1, 1, 2, 2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8));
        const __m256i sh23 = _mm256_broadcastsi128_si256(_mm_setr_epi8(2, 3, 3, 4, 4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10));
        const __m256i sh45 = _mm256_broadcastsi128_si256(_mm_setr_epi8(4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12));
        const __m256i sh67 = _mm256_broadcastsi128_si256(_mm_setr_epi8(6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12, 12, 13, 13, 14));
        int64_t y = 0;
        for (; y + 1 < h; y += 2) {
            const uint8_t *p0 = src + y * sstride - 3;
            const uint8_t *p1 = p0 + sstride;
            uint8_t *d0 = dst + y * dstride;
            uint8_t *d1 = d0 + dstride;
            __m256i v = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)p1), _mm_loadu_si128((const __m128i *)p0));
            __m256i r16 = ktv_vp9_conv_u8_finish_256(
                _mm256_maddubs_epi16(_mm256_shuffle_epi8(v, sh01), f01),
                _mm256_maddubs_epi16(_mm256_shuffle_epi8(v, sh23), f23),
                _mm256_maddubs_epi16(_mm256_shuffle_epi8(v, sh45), f45),
                _mm256_maddubs_epi16(_mm256_shuffle_epi8(v, sh67), f67));
            __m256i res = _mm256_packus_epi16(r16, r16);
            __m128i r_lo = _mm256_castsi256_si128(res);
            __m128i r_hi = _mm256_extracti128_si256(res, 1);
            if (avg) {
                r_lo = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)d0), r_lo);
                r_hi = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)d1), r_hi);
            }
            _mm_storel_epi64((__m128i *)d0, r_lo);
            _mm_storel_epi64((__m128i *)d1, r_hi);
        }
        const __m128i sh01_128 = _mm256_castsi256_si128(sh01);
        const __m128i sh23_128 = _mm256_castsi256_si128(sh23);
        const __m128i sh45_128 = _mm256_castsi256_si128(sh45);
        const __m128i sh67_128 = _mm256_castsi256_si128(sh67);
        for (; y < h; y++) {
            const uint8_t *p = src + y * sstride - 3;
            uint8_t *d = dst + y * dstride;
            __m128i v = _mm_loadu_si128((const __m128i *)p);
            __m128i r16 = ktv_vp9_conv_u8_finish_128(
                _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh01_128), f01_128),
                _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh23_128), f23_128),
                _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh45_128), f45_128),
                _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh67_128), f67_128));
            __m128i res = _mm_packus_epi16(r16, r16);
            if (avg) res = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)d), res);
            _mm_storel_epi64((__m128i *)d, res);
        }
        return;
    }

    const __m128i sh01 = _mm_setr_epi8(0, 1, 1, 2, 2, 3, 3, 4, -1, -1, -1, -1, -1, -1, -1, -1);
    const __m128i sh23 = _mm_setr_epi8(2, 3, 3, 4, 4, 5, 5, 6, -1, -1, -1, -1, -1, -1, -1, -1);
    const __m128i sh45 = _mm_setr_epi8(4, 5, 5, 6, 6, 7, 7, 8, -1, -1, -1, -1, -1, -1, -1, -1);
    const __m128i sh67 = _mm_setr_epi8(6, 7, 7, 8, 8, 9, 9, 10, -1, -1, -1, -1, -1, -1, -1, -1);
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *p = src + y * sstride - 3;
        uint8_t *d = dst + y * dstride;
        __m128i v = _mm_insert_epi32(_mm_loadl_epi64((const __m128i *)p), (int)ktv_load_u32_unaligned(p + 8), 2);
        __m128i s01 = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh01), f01_128);
        __m128i s23 = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh23), f23_128);
        __m128i s45 = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh45), f45_128);
        __m128i s67 = _mm_maddubs_epi16(_mm_shuffle_epi8(v, sh67), f67_128);
        __m128i r16 = ktv_vp9_conv_u8_finish_128(s01, s23, s45, s67);
        __m128i res = _mm_packus_epi16(r16, r16);
        if (avg) res = _mm_avg_epu8(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(d)), res);
        ktv_store_u32_unaligned(d, (uint32_t)_mm_cvtsi128_si32(res));
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_v_u8_avx2(
    const uint8_t *src, int64_t sstride, uint8_t *dst, int64_t dstride,
    int64_t w, int64_t h, const int16_t *f, int32_t avg) {
    const __m256i f01 = _mm256_set1_epi16(ktv_pack_i8x2(f[0], f[1]));
    const __m256i f23 = _mm256_set1_epi16(ktv_pack_i8x2(f[2], f[3]));
    const __m256i f45 = _mm256_set1_epi16(ktv_pack_i8x2(f[4], f[5]));
    const __m256i f67 = _mm256_set1_epi16(ktv_pack_i8x2(f[6], f[7]));
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;

    if (w >= 32) {
        if (h >= 8 && (h & 1) == 0) {
            _Alignas(32) const __m256i fv[4] = { f01, f23, f45, f67 };
            const __m256i bias = _mm256_set1_epi16(16320);
            const __m256i c128 = _mm256_set1_epi16(128);
            const int64_t d2 = dstride * 2;
            for (int64_t x = 0; x < w; x += 32) {
                for (int64_t parity = 0; parity < 2; parity++) {
                    const uint8_t *p = src + x + (parity - 3) * sstride;
                    uint8_t *d = dst + x + parity * dstride;
                    __m256i r0 = _mm256_loadu_si256((const __m256i *)p);
                    __m256i r1 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                    __m256i pl = _mm256_unpacklo_epi8(r0, r1), ph = _mm256_unpackhi_epi8(r0, r1);
                    __m256i a0l = _mm256_maddubs_epi16(pl, fv[0]), a0h = _mm256_maddubs_epi16(ph, fv[0]);
                    p += s2;
                    r0 = _mm256_loadu_si256((const __m256i *)p);
                    r1 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                    pl = _mm256_unpacklo_epi8(r0, r1); ph = _mm256_unpackhi_epi8(r0, r1);
                    a0l = _mm256_add_epi16(a0l, _mm256_maddubs_epi16(pl, fv[1]));
                    a0h = _mm256_add_epi16(a0h, _mm256_maddubs_epi16(ph, fv[1]));
                    __m256i a1l = _mm256_maddubs_epi16(pl, fv[0]), a1h = _mm256_maddubs_epi16(ph, fv[0]);
                    p += s2;
                    r0 = _mm256_loadu_si256((const __m256i *)p);
                    r1 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                    pl = _mm256_unpacklo_epi8(r0, r1); ph = _mm256_unpackhi_epi8(r0, r1);
                    a0l = _mm256_add_epi16(a0l, _mm256_maddubs_epi16(pl, fv[2]));
                    a0h = _mm256_add_epi16(a0h, _mm256_maddubs_epi16(ph, fv[2]));
                    a1l = _mm256_add_epi16(a1l, _mm256_maddubs_epi16(pl, fv[1]));
                    a1h = _mm256_add_epi16(a1h, _mm256_maddubs_epi16(ph, fv[1]));
                    __m256i a2l = _mm256_maddubs_epi16(pl, fv[0]), a2h = _mm256_maddubs_epi16(ph, fv[0]);
                    p += s2;
                    for (int64_t y = parity; y < h; y += 2, p += s2, d += d2) {
                        r0 = _mm256_loadu_si256((const __m256i *)p);
                        r1 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                        pl = _mm256_unpacklo_epi8(r0, r1); ph = _mm256_unpackhi_epi8(r0, r1);
                        __m256i ol = _mm256_add_epi16(_mm256_srai_epi16(_mm256_sub_epi16(_mm256_add_epi16(a0l, _mm256_maddubs_epi16(pl, fv[3])), bias), 7), c128);
                        __m256i oh = _mm256_add_epi16(_mm256_srai_epi16(_mm256_sub_epi16(_mm256_add_epi16(a0h, _mm256_maddubs_epi16(ph, fv[3])), bias), 7), c128);
                        __m256i res = _mm256_packus_epi16(ol, oh);
                        if (avg) res = _mm256_avg_epu8(_mm256_loadu_si256((const __m256i *)d), res);
                        _mm256_storeu_si256((__m256i *)d, res);
                        a0l = _mm256_add_epi16(a1l, _mm256_maddubs_epi16(pl, fv[2]));
                        a0h = _mm256_add_epi16(a1h, _mm256_maddubs_epi16(ph, fv[2]));
                        a1l = _mm256_add_epi16(a2l, _mm256_maddubs_epi16(pl, fv[1]));
                        a1h = _mm256_add_epi16(a2h, _mm256_maddubs_epi16(ph, fv[1]));
                        a2l = _mm256_maddubs_epi16(pl, fv[0]);
                        a2h = _mm256_maddubs_epi16(ph, fv[0]);
                    }
                }
            }
            return;
        }
        for (int64_t x = 0; x < w; x += 32) {
            const uint8_t *p = src + x;
            __m256i r0 = _mm256_loadu_si256((const __m256i *)(p - s3));
            __m256i r1 = _mm256_loadu_si256((const __m256i *)(p - s2));
            __m256i r2 = _mm256_loadu_si256((const __m256i *)(p - sstride));
            __m256i r3 = _mm256_loadu_si256((const __m256i *)(p));
            __m256i r4 = _mm256_loadu_si256((const __m256i *)(p + sstride));
            __m256i r5 = _mm256_loadu_si256((const __m256i *)(p + s2));
            __m256i r6 = _mm256_loadu_si256((const __m256i *)(p + s3));
            const uint8_t *p7 = p + s4;
            uint8_t *d = dst + x;
            for (int64_t y = 0; y < h; y++, p7 += sstride, d += dstride) {
                __m256i r7 = _mm256_loadu_si256((const __m256i *)p7);
                __m256i l16 = ktv_vp9_conv_u8_finish_256(
                    _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r0, r1), f01),
                    _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r2, r3), f23),
                    _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r4, r5), f45),
                    _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r6, r7), f67));
                __m256i h16 = ktv_vp9_conv_u8_finish_256(
                    _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r0, r1), f01),
                    _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r2, r3), f23),
                    _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r4, r5), f45),
                    _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r6, r7), f67));
                __m256i res = _mm256_packus_epi16(l16, h16);
                if (avg) res = _mm256_avg_epu8(_mm256_loadu_si256((const __m256i *)d), res);
                _mm256_storeu_si256((__m256i *)d, res);
                r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
            }
        }
        return;
    }

    if (w >= 16) {
        _Alignas(32) const __m256i fv[4] = { f01, f23, f45, f67 };
        const __m256i bias = _mm256_set1_epi16(16320);
        const __m256i c128 = _mm256_set1_epi16(128);
        __m128i r0 = _mm_loadu_si128((const __m128i *)(src - s3));
        __m128i r1 = _mm_loadu_si128((const __m128i *)(src - s2));
        __m128i r2 = _mm_loadu_si128((const __m128i *)(src - sstride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)src);
        __m128i r4 = _mm_loadu_si128((const __m128i *)(src + sstride));
        __m128i r5 = _mm_loadu_si128((const __m128i *)(src + s2));
        __m128i r6 = _mm_loadu_si128((const __m128i *)(src + s3));
        int64_t y = 0;
        if (h >= 2) {
            __m128i r7 = _mm_loadu_si128((const __m128i *)(src + s4));
            __m128i r8 = _mm_loadu_si128((const __m128i *)(src + s4 + sstride));
            __m256i u0 = _mm256_set_m128i(r1, r0), u1 = _mm256_set_m128i(r2, r1);
            __m256i u2 = _mm256_set_m128i(r3, r2), u3 = _mm256_set_m128i(r4, r3);
            __m256i u4 = _mm256_set_m128i(r5, r4), u5 = _mm256_set_m128i(r6, r5);
            __m256i p0l = _mm256_unpacklo_epi8(u0, u1), p0h = _mm256_unpackhi_epi8(u0, u1);
            __m256i p1l = _mm256_unpacklo_epi8(u2, u3), p1h = _mm256_unpackhi_epi8(u2, u3);
            __m256i p2l = _mm256_unpacklo_epi8(u4, u5), p2h = _mm256_unpackhi_epi8(u4, u5);
            __m128i prev = r6;
            for (; y + 1 < h; y += 2) {
                uint8_t *d0 = dst + y * dstride, *d1 = d0 + dstride;
                if (y > 0) {
                    r7 = _mm_loadu_si128((const __m128i *)(src + y * sstride + s4));
                    r8 = _mm_loadu_si128((const __m128i *)(src + (y + 1) * sstride + s4));
                }
                __m256i u6 = _mm256_set_m128i(r7, prev), u7 = _mm256_set_m128i(r8, r7);
                __m256i p3l = _mm256_unpacklo_epi8(u6, u7), p3h = _mm256_unpackhi_epi8(u6, u7);
                __m256i l16 = _mm256_maddubs_epi16(p0l, fv[0]);
                __m256i h16 = _mm256_maddubs_epi16(p0h, fv[0]);
                l16 = _mm256_add_epi16(l16, _mm256_maddubs_epi16(p1l, fv[1]));
                h16 = _mm256_add_epi16(h16, _mm256_maddubs_epi16(p1h, fv[1]));
                l16 = _mm256_add_epi16(l16, _mm256_maddubs_epi16(p2l, fv[2]));
                h16 = _mm256_add_epi16(h16, _mm256_maddubs_epi16(p2h, fv[2]));
                l16 = _mm256_add_epi16(l16, _mm256_maddubs_epi16(p3l, fv[3]));
                h16 = _mm256_add_epi16(h16, _mm256_maddubs_epi16(p3h, fv[3]));
                l16 = _mm256_add_epi16(_mm256_srai_epi16(_mm256_sub_epi16(l16, bias), 7), c128);
                h16 = _mm256_add_epi16(_mm256_srai_epi16(_mm256_sub_epi16(h16, bias), 7), c128);
                __m256i res = _mm256_packus_epi16(l16, h16);
                if (avg) {
                    res = _mm256_avg_epu8(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)d1), _mm_loadu_si128((const __m128i *)d0)), res);
                }
                _mm_storeu_si128((__m128i *)d0, _mm256_castsi256_si128(res));
                _mm_storeu_si128((__m128i *)d1, _mm256_extracti128_si256(res, 1));
                p0l = p1l; p0h = p1h;
                p1l = p2l; p1h = p2h;
                p2l = p3l; p2h = p3h;
                prev = r8;
            }
            if (y < h) {
                const uint8_t *t = src + y * sstride;
                r0 = _mm_loadu_si128((const __m128i *)(t - s3));
                r1 = _mm_loadu_si128((const __m128i *)(t - s2));
                r2 = _mm_loadu_si128((const __m128i *)(t - sstride));
                r3 = _mm_loadu_si128((const __m128i *)t);
                r4 = _mm_loadu_si128((const __m128i *)(t + sstride));
                r5 = _mm_loadu_si128((const __m128i *)(t + s2));
                r6 = _mm_loadu_si128((const __m128i *)(t + s3));
            }
        }
        for (; y < h; y++) {
            uint8_t *d = dst + y * dstride;
            __m128i r7 = _mm_loadu_si128((const __m128i *)(src + y * sstride + s4));
            __m256i r16 = ktv_vp9_conv_u8_finish_256(
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(r0, r1), _mm_unpacklo_epi8(r0, r1)), f01),
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(r2, r3), _mm_unpacklo_epi8(r2, r3)), f23),
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(r4, r5), _mm_unpacklo_epi8(r4, r5)), f45),
                _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(r6, r7), _mm_unpacklo_epi8(r6, r7)), f67));
            __m128i res = _mm_packus_epi16(_mm256_castsi256_si128(r16), _mm256_extracti128_si256(r16, 1));
            if (avg) res = _mm_avg_epu8(_mm_loadu_si128((const __m128i *)d), res);
            _mm_storeu_si128((__m128i *)d, res);
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        return;
    }

    const __m128i f01_128 = _mm256_castsi256_si128(f01);
    const __m128i f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45);
    const __m128i f67_128 = _mm256_castsi256_si128(f67);
    if (w == 8) {
        __m128i r0 = _mm_loadl_epi64((const __m128i *)(src - s3));
        __m128i r1 = _mm_loadl_epi64((const __m128i *)(src - s2));
        __m128i r2 = _mm_loadl_epi64((const __m128i *)(src - sstride));
        __m128i r3 = _mm_loadl_epi64((const __m128i *)src);
        __m128i r4 = _mm_loadl_epi64((const __m128i *)(src + sstride));
        __m128i r5 = _mm_loadl_epi64((const __m128i *)(src + s2));
        __m128i r6 = _mm_loadl_epi64((const __m128i *)(src + s3));
        int64_t y = 0;
        for (; y + 1 < h; y += 2) {
            uint8_t *d0 = dst + y * dstride, *d1 = d0 + dstride;
            __m128i r7 = _mm_loadl_epi64((const __m128i *)(src + y * sstride + s4));
            __m128i r8 = _mm_loadl_epi64((const __m128i *)(src + (y + 1) * sstride + s4));
            __m256i a0 = _mm256_set_m128i(r1, r0), a1 = _mm256_set_m128i(r2, r1);
            __m256i a2 = _mm256_set_m128i(r3, r2), a3 = _mm256_set_m128i(r4, r3);
            __m256i a4 = _mm256_set_m128i(r5, r4), a5 = _mm256_set_m128i(r6, r5);
            __m256i a6 = _mm256_set_m128i(r7, r6), a7 = _mm256_set_m128i(r8, r7);
            __m256i r16 = ktv_vp9_conv_u8_finish_256(
                _mm256_maddubs_epi16(_mm256_unpacklo_epi8(a0, a1), f01),
                _mm256_maddubs_epi16(_mm256_unpacklo_epi8(a2, a3), f23),
                _mm256_maddubs_epi16(_mm256_unpacklo_epi8(a4, a5), f45),
                _mm256_maddubs_epi16(_mm256_unpacklo_epi8(a6, a7), f67));
            __m256i res = _mm256_packus_epi16(r16, r16);
            __m128i o0 = _mm256_castsi256_si128(res), o1 = _mm256_extracti128_si256(res, 1);
            if (avg) {
                o0 = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)d0), o0);
                o1 = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)d1), o1);
            }
            _mm_storel_epi64((__m128i *)d0, o0);
            _mm_storel_epi64((__m128i *)d1, o1);
            r0 = r2; r1 = r3; r2 = r4; r3 = r5; r4 = r6; r5 = r7; r6 = r8;
        }
        for (; y < h; y++) {
            uint8_t *d = dst + y * dstride;
            __m128i r7 = _mm_loadl_epi64((const __m128i *)(src + y * sstride + s4));
            __m128i r16 = ktv_vp9_conv_u8_finish_128(
                _mm_maddubs_epi16(_mm_unpacklo_epi8(r0, r1), f01_128),
                _mm_maddubs_epi16(_mm_unpacklo_epi8(r2, r3), f23_128),
                _mm_maddubs_epi16(_mm_unpacklo_epi8(r4, r5), f45_128),
                _mm_maddubs_epi16(_mm_unpacklo_epi8(r6, r7), f67_128));
            __m128i res = _mm_packus_epi16(r16, r16);
            if (avg) res = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)d), res);
            _mm_storel_epi64((__m128i *)d, res);
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        return;
    }

    __m128i r0 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(src - s3));
    __m128i r1 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(src - s2));
    __m128i r2 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(src - sstride));
    __m128i r3 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(src));
    __m128i r4 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(src + sstride));
    __m128i r5 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(src + s2));
    __m128i r6 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(src + s3));
    for (int64_t y = 0; y < h; y++) {
        uint8_t *d = dst + y * dstride;
        __m128i r7 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(src + y * sstride + s4));
        __m128i r16 = ktv_vp9_conv_u8_finish_128(
            _mm_maddubs_epi16(_mm_unpacklo_epi8(r0, r1), f01_128),
            _mm_maddubs_epi16(_mm_unpacklo_epi8(r2, r3), f23_128),
            _mm_maddubs_epi16(_mm_unpacklo_epi8(r4, r5), f45_128),
            _mm_maddubs_epi16(_mm_unpacklo_epi8(r6, r7), f67_128));
        __m128i res = _mm_packus_epi16(r16, r16);
        if (avg) res = _mm_avg_epu8(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(d)), res);
        ktv_store_u32_unaligned(d, (uint32_t)_mm_cvtsi128_si32(res));
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
    }
}

#endif

static KTV_NOINLINE void ktv_vp9_predict_unscaled_2d_u8(
    const uint8_t *src_ptr, int64_t sstride, uint8_t *dst_ptr, int64_t dst_stride,
    const int16_t *fx, const int16_t *fy, int64_t w, int64_t h, int32_t avg,
    int32_t use_avx2, int32_t aligned_w) {
    uint8_t tmp[72 * 64];
    const int64_t ts = (w <= 8) ? 8 : ((w <= 16) ? 16 : w);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && aligned_w) {
        ktv_vp9_convolve_h_u8_avx2(src_ptr - 3 * sstride, sstride, tmp, ts, w, h + 7, fx, 0);
        ktv_vp9_convolve_v_u8_avx2(tmp + 3 * ts, ts, dst_ptr, dst_stride, w, h, fy, avg);
        return;
    }
#endif
    (void)use_avx2;
    (void)aligned_w;
    ktv_vp9_convolve_h_u8_scalar(src_ptr - 3 * sstride, sstride, tmp, ts, w, h + 7, fx, 0);
    ktv_vp9_convolve_v_u8_scalar(tmp + 3 * ts, ts, dst_ptr, dst_stride, w, h, fy, avg);
}

static inline void ktv_vp9_predict_unscaled_inner_u8(
    const uint8_t *src_ptr, int64_t sstride, uint8_t *dst_ptr, int64_t dst_stride,
    int32_t flt, int32_t subpel_x, int32_t subpel_y, int64_t w, int64_t h, int32_t avg,
    int32_t use_avx2) {
    const int32_t aligned_w = (w == 4 || w == 8 || w == 16 || w == 32 || w == 64);

    if (subpel_x == 0 && subpel_y == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2 && aligned_w) { ktv_vp9_copy_avg_u8_avx2(src_ptr, sstride, dst_ptr, dst_stride, w, h, avg); return; }
#endif
        ktv_vp9_copy_avg_u8_scalar(src_ptr, sstride, dst_ptr, dst_stride, w, h, avg);
        return;
    }

    const int16_t *fx = KTV_VP9_SUBPEL_FILTERS[flt & 3][subpel_x & 15];
    const int16_t *fy = KTV_VP9_SUBPEL_FILTERS[flt & 3][subpel_y & 15];

    if (subpel_y == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2 && aligned_w) { ktv_vp9_convolve_h_u8_avx2(src_ptr, sstride, dst_ptr, dst_stride, w, h, fx, avg); return; }
#endif
        ktv_vp9_convolve_h_u8_scalar(src_ptr, sstride, dst_ptr, dst_stride, w, h, fx, avg);
        return;
    }
    if (subpel_x == 0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2 && aligned_w) { ktv_vp9_convolve_v_u8_avx2(src_ptr, sstride, dst_ptr, dst_stride, w, h, fy, avg); return; }
#endif
        ktv_vp9_convolve_v_u8_scalar(src_ptr, sstride, dst_ptr, dst_stride, w, h, fy, avg);
        return;
    }

    ktv_vp9_predict_unscaled_2d_u8(src_ptr, sstride, dst_ptr, dst_stride, fx, fy, w, h, avg, use_avx2, aligned_w);
}

static inline void ktv_vp9_fill_border_row_u8(
    uint8_t *erow, int64_t ew, const uint8_t *rrow, int64_t ref_w,
    int64_t lfill, int64_t mid, int64_t cx_lo) {
    if (lfill > 0) memset(erow, rrow[0], (size_t)lfill);
    if (mid > 0) memcpy(erow + lfill, rrow + cx_lo, (size_t)mid);
    int64_t rf = lfill + mid;
    if (rf < ew) memset(erow + rf, rrow[ref_w - 1], (size_t)(ew - rf));
}

static KTV_NOINLINE void ktv_vp9_predict_unscaled_border_u8(
    const uint8_t *ref_ptr, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    uint8_t *dst_ptr, int64_t dst_stride, int64_t px0, int64_t py0,
    int32_t flt, int32_t subpel_x, int32_t subpel_y, int64_t w, int64_t h, int32_t avg, int32_t use_avx2) {
    if (w <= 0 || h <= 0 || w > 64 || h > 64 || ref_w <= 0 || ref_h <= 0) return;
    if (subpel_x == 0 && subpel_y == 0 &&
        ref_w <= (1 << 30) && ref_h <= (1 << 30) &&
        px0 >= -1024 && px0 <= ref_w + 1024 && py0 >= -1024 && py0 <= ref_h + 1024) {
        int64_t lfill = 0, cx_lo = 0, mid = 0;
        ktv_vp9_calc_border_span(px0, w, ref_w, &lfill, &cx_lo, &mid);
        uint8_t rowbuf[64];
        int64_t prev_cy = -1;
        for (int64_t r = 0; r < h; r++) {
            int64_t cy = py0 + r;
            if (cy < 0) cy = 0;
            else if (cy >= ref_h) cy = ref_h - 1;
            uint8_t *drow = dst_ptr + r * dst_stride;
            const uint8_t *rrow = ref_ptr + cy * ref_stride;
            if (!avg) {
                ktv_vp9_fill_border_row_u8(drow, w, rrow, ref_w, lfill, mid, cx_lo);
            } else {
                if (cy != prev_cy) {
                    ktv_vp9_fill_border_row_u8(rowbuf, w, rrow, ref_w, lfill, mid, cx_lo);
                    prev_cy = cy;
                }
                for (int64_t c = 0; c < w; c++) {
                    drow[c] = (uint8_t)((drow[c] + rowbuf[c] + 1) >> 1);
                }
            }
        }
        return;
    }
    uint8_t emul[72 * 72];
    const int64_t ew = w + 7;
    const int64_t eh = h + 7;
    if (ref_w <= (1 << 30) && ref_h <= (1 << 30) &&
        px0 >= -1024 && px0 <= ref_w + 1024 && py0 >= -1024 && py0 <= ref_h + 1024) {
        int64_t lfill = 0, cx_lo = 0, mid = 0;
        ktv_vp9_calc_border_span(px0 - 3, ew, ref_w, &lfill, &cx_lo, &mid);
        const int64_t r_lo = (subpel_y == 0) ? 3 : 0;
        const int64_t r_hi = (subpel_y == 0) ? (3 + h) : eh;
        int64_t prev_cy = -1;
        const uint8_t *prev_erow = NULL;
        for (int64_t r = r_lo; r < r_hi; r++) {
            int64_t cy = py0 + (r - 3);
            if (cy < 0) cy = 0;
            else if (cy >= ref_h) cy = ref_h - 1;
            uint8_t *erow = emul + r * 72;
            if (prev_erow && cy == prev_cy) {
                memcpy(erow, prev_erow, (size_t)ew);
            } else {
                ktv_vp9_fill_border_row_u8(erow, ew, ref_ptr + cy * ref_stride, ref_w, lfill, mid, cx_lo);
                prev_cy = cy;
                prev_erow = erow;
            }
        }
    } else {
        for (int64_t r = 0; r < eh; r++) {
            int64_t cy = ktv_clamp_coord_add(py0, r - 3, ref_h);
            const uint8_t *rrow = ref_ptr + cy * ref_stride;
            uint8_t *erow = emul + r * 72;
            for (int64_t c = 0; c < ew; c++) {
                erow[c] = rrow[ktv_clamp_coord_add(px0, c - 3, ref_w)];
            }
        }
    }
    ktv_vp9_predict_unscaled_inner_u8(
        emul + 3 * 72 + 3, 72, dst_ptr, dst_stride, flt, subpel_x, subpel_y, w, h, avg, use_avx2);
}

static void ktv_vp9_predict_unscaled_u8_raw(
    const uint8_t *ref_ptr, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    uint8_t *dst_ptr, int64_t dst_stride, int64_t px0, int64_t py0,
    int32_t flt, int32_t subpel_x, int32_t subpel_y, int64_t w, int64_t h, int32_t avg, int32_t use_avx2) {
    if (px0 < 3 || py0 < 3 || w + 4 >= ref_w - px0 || h + 4 >= ref_h - py0) {
        ktv_vp9_predict_unscaled_border_u8(
            ref_ptr, ref_stride, ref_w, ref_h, dst_ptr, dst_stride, px0, py0,
            flt, subpel_x, subpel_y, w, h, avg, use_avx2);
        return;
    }
    ktv_vp9_predict_unscaled_inner_u8(
        ref_ptr + py0 * ref_stride + px0, ref_stride, dst_ptr, dst_stride,
        flt, subpel_x, subpel_y, w, h, avg, use_avx2);
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
KTV_TARGET_AVX2
static void ktv_vp9_convolve_h_uv8_u8_avx2(
    const uint8_t *su, const uint8_t *sv, int64_t sstride,
    uint8_t *du, uint8_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg) {
    const __m256i f01 = _mm256_set1_epi16(ktv_pack_i8x2(f[0], f[1]));
    const __m256i f23 = _mm256_set1_epi16(ktv_pack_i8x2(f[2], f[3]));
    const __m256i f45 = _mm256_set1_epi16(ktv_pack_i8x2(f[4], f[5]));
    const __m256i f67 = _mm256_set1_epi16(ktv_pack_i8x2(f[6], f[7]));
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *pu = su + y * sstride - 3, *pv = sv + y * sstride - 3;
        __m128i u = _mm_loadu_si128((const __m128i *)pu);
        __m128i v = _mm_loadu_si128((const __m128i *)pv);
        __m256i a = _mm256_set_m128i(v, u);
        __m256i b = _mm256_set_m128i(_mm_srli_si128(v, 8), _mm_srli_si128(u, 8));
        __m256i p0 = a;
        __m256i p1 = _mm256_alignr_epi8(b, a, 1);
        __m256i p2 = _mm256_alignr_epi8(b, a, 2);
        __m256i p3 = _mm256_alignr_epi8(b, a, 3);
        __m256i p4 = _mm256_alignr_epi8(b, a, 4);
        __m256i p5 = _mm256_alignr_epi8(b, a, 5);
        __m256i p6 = _mm256_alignr_epi8(b, a, 6);
        __m256i p7 = _mm256_alignr_epi8(b, a, 7);
        __m256i r16 = ktv_vp9_conv_u8_finish_256(
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(p0, p1), f01),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(p2, p3), f23),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(p4, p5), f45),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(p6, p7), f67));
        __m256i res = _mm256_packus_epi16(r16, r16);
        __m128i ru = _mm256_castsi256_si128(res);
        __m128i rv = _mm256_extracti128_si256(res, 1);
        uint8_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            ru = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)ou), ru);
            rv = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)ov), rv);
        }
        _mm_storel_epi64((__m128i *)ou, ru);
        _mm_storel_epi64((__m128i *)ov, rv);
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_v_uv8_u8_avx2(
    const uint8_t *su, const uint8_t *sv, int64_t sstride,
    uint8_t *du, uint8_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg) {
    const __m256i f01 = _mm256_set1_epi16(ktv_pack_i8x2(f[0], f[1]));
    const __m256i f23 = _mm256_set1_epi16(ktv_pack_i8x2(f[2], f[3]));
    const __m256i f45 = _mm256_set1_epi16(ktv_pack_i8x2(f[4], f[5]));
    const __m256i f67 = _mm256_set1_epi16(ktv_pack_i8x2(f[6], f[7]));
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;
    __m256i r0 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - s3)), _mm_loadl_epi64((const __m128i *)(su - s3)));
    __m256i r1 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - s2)), _mm_loadl_epi64((const __m128i *)(su - s2)));
    __m256i r2 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - sstride)), _mm_loadl_epi64((const __m128i *)(su - sstride)));
    __m256i r3 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)sv), _mm_loadl_epi64((const __m128i *)su));
    __m256i r4 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + sstride)), _mm_loadl_epi64((const __m128i *)(su + sstride)));
    __m256i r5 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + s2)), _mm_loadl_epi64((const __m128i *)(su + s2)));
    __m256i r6 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + s3)), _mm_loadl_epi64((const __m128i *)(su + s3)));
    const uint8_t *pu7 = su + s4, *pv7 = sv + s4;
    for (int64_t y = 0; y < h; y++, pu7 += sstride, pv7 += sstride) {
        __m256i r7 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)pv7), _mm_loadl_epi64((const __m128i *)pu7));
        __m256i r16 = ktv_vp9_conv_u8_finish_256(
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r0, r1), f01),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r2, r3), f23),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r4, r5), f45),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r6, r7), f67));
        __m256i res = _mm256_packus_epi16(r16, r16);
        __m128i ru = _mm256_castsi256_si128(res);
        __m128i rv = _mm256_extracti128_si256(res, 1);
        uint8_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            ru = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)ou), ru);
            rv = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)ov), rv);
        }
        _mm_storel_epi64((__m128i *)ou, ru);
        _mm_storel_epi64((__m128i *)ov, rv);
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_h_uv4_u8_avx2(
    const uint8_t *su, const uint8_t *sv, int64_t sstride,
    uint8_t *du, uint8_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg) {
    const __m256i f01 = _mm256_set1_epi16(ktv_pack_i8x2(f[0], f[1]));
    const __m256i f23 = _mm256_set1_epi16(ktv_pack_i8x2(f[2], f[3]));
    const __m256i f45 = _mm256_set1_epi16(ktv_pack_i8x2(f[4], f[5]));
    const __m256i f67 = _mm256_set1_epi16(ktv_pack_i8x2(f[6], f[7]));
    const __m256i sh01 = _mm256_broadcastsi128_si256(_mm_setr_epi8(0, 1, 1, 2, 2, 3, 3, 4, -1, -1, -1, -1, -1, -1, -1, -1));
    const __m256i sh23 = _mm256_broadcastsi128_si256(_mm_setr_epi8(2, 3, 3, 4, 4, 5, 5, 6, -1, -1, -1, -1, -1, -1, -1, -1));
    const __m256i sh45 = _mm256_broadcastsi128_si256(_mm_setr_epi8(4, 5, 5, 6, 6, 7, 7, 8, -1, -1, -1, -1, -1, -1, -1, -1));
    const __m256i sh67 = _mm256_broadcastsi128_si256(_mm_setr_epi8(6, 7, 7, 8, 8, 9, 9, 10, -1, -1, -1, -1, -1, -1, -1, -1));
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *pu = su + y * sstride - 3, *pv = sv + y * sstride - 3;
        __m128i u = _mm_insert_epi32(_mm_loadl_epi64((const __m128i *)pu), (int)ktv_load_u32_unaligned(pu + 8), 2);
        __m128i v = _mm_insert_epi32(_mm_loadl_epi64((const __m128i *)pv), (int)ktv_load_u32_unaligned(pv + 8), 2);
        __m256i in = _mm256_set_m128i(v, u);
        __m256i r16 = ktv_vp9_conv_u8_finish_256(
            _mm256_maddubs_epi16(_mm256_shuffle_epi8(in, sh01), f01),
            _mm256_maddubs_epi16(_mm256_shuffle_epi8(in, sh23), f23),
            _mm256_maddubs_epi16(_mm256_shuffle_epi8(in, sh45), f45),
            _mm256_maddubs_epi16(_mm256_shuffle_epi8(in, sh67), f67));
        __m256i res = _mm256_packus_epi16(r16, r16);
        __m128i ru = _mm256_castsi256_si128(res), rv = _mm256_extracti128_si256(res, 1);
        uint8_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            ru = _mm_avg_epu8(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(ou)), ru);
            rv = _mm_avg_epu8(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(ov)), rv);
        }
        ktv_store_u32_unaligned(ou, (uint32_t)_mm_cvtsi128_si32(ru));
        ktv_store_u32_unaligned(ov, (uint32_t)_mm_cvtsi128_si32(rv));
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_v_uv4_u8_avx2(
    const uint8_t *su, const uint8_t *sv, int64_t sstride,
    uint8_t *du, uint8_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg) {
    const __m256i f01 = _mm256_set1_epi16(ktv_pack_i8x2(f[0], f[1]));
    const __m256i f23 = _mm256_set1_epi16(ktv_pack_i8x2(f[2], f[3]));
    const __m256i f45 = _mm256_set1_epi16(ktv_pack_i8x2(f[4], f[5]));
    const __m256i f67 = _mm256_set1_epi16(ktv_pack_i8x2(f[6], f[7]));
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;
    __m256i r0 = _mm256_set_m128i(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(sv - s3)), _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(su - s3)));
    __m256i r1 = _mm256_set_m128i(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(sv - s2)), _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(su - s2)));
    __m256i r2 = _mm256_set_m128i(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(sv - sstride)), _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(su - sstride)));
    __m256i r3 = _mm256_set_m128i(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(sv)), _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(su)));
    __m256i r4 = _mm256_set_m128i(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(sv + sstride)), _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(su + sstride)));
    __m256i r5 = _mm256_set_m128i(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(sv + s2)), _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(su + s2)));
    __m256i r6 = _mm256_set_m128i(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(sv + s3)), _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(su + s3)));
    const uint8_t *pu7 = su + s4, *pv7 = sv + s4;
    for (int64_t y = 0; y < h; y++, pu7 += sstride, pv7 += sstride) {
        __m256i r7 = _mm256_set_m128i(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pv7)), _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pu7)));
        __m256i r16 = ktv_vp9_conv_u8_finish_256(
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r0, r1), f01),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r2, r3), f23),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r4, r5), f45),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r6, r7), f67));
        __m256i res = _mm256_packus_epi16(r16, r16);
        __m128i ru = _mm256_castsi256_si128(res), rv = _mm256_extracti128_si256(res, 1);
        uint8_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            ru = _mm_avg_epu8(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(ou)), ru);
            rv = _mm_avg_epu8(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(ov)), rv);
        }
        ktv_store_u32_unaligned(ou, (uint32_t)_mm_cvtsi128_si32(ru));
        ktv_store_u32_unaligned(ov, (uint32_t)_mm_cvtsi128_si32(rv));
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_h_uv16_u8_avx2(
    const uint8_t *su, const uint8_t *sv, int64_t sstride,
    uint8_t *du, uint8_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg) {
    const __m256i f01 = _mm256_set1_epi16(ktv_pack_i8x2(f[0], f[1]));
    const __m256i f23 = _mm256_set1_epi16(ktv_pack_i8x2(f[2], f[3]));
    const __m256i f45 = _mm256_set1_epi16(ktv_pack_i8x2(f[4], f[5]));
    const __m256i f67 = _mm256_set1_epi16(ktv_pack_i8x2(f[6], f[7]));
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *pu = su + y * sstride - 3, *pv = sv + y * sstride - 3;
        __m256i ev = ktv_vp9_conv_u8_finish_256(
            _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 0)), _mm_loadu_si128((const __m128i *)(pu + 0))), f01),
            _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 2)), _mm_loadu_si128((const __m128i *)(pu + 2))), f23),
            _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 4)), _mm_loadu_si128((const __m128i *)(pu + 4))), f45),
            _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 6)), _mm_loadu_si128((const __m128i *)(pu + 6))), f67));
        __m256i od = ktv_vp9_conv_u8_finish_256(
            _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 1)), _mm_loadu_si128((const __m128i *)(pu + 1))), f01),
            _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 3)), _mm_loadu_si128((const __m128i *)(pu + 3))), f23),
            _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 5)), _mm_loadu_si128((const __m128i *)(pu + 5))), f45),
            _mm256_maddubs_epi16(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 7)), _mm_loadu_si128((const __m128i *)(pu + 7))), f67));
        __m256i res = _mm256_packus_epi16(_mm256_unpacklo_epi16(ev, od), _mm256_unpackhi_epi16(ev, od));
        uint8_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            res = _mm256_avg_epu8(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)ov), _mm_loadu_si128((const __m128i *)ou)), res);
        }
        _mm_storeu_si128((__m128i *)ou, _mm256_castsi256_si128(res));
        _mm_storeu_si128((__m128i *)ov, _mm256_extracti128_si256(res, 1));
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_convolve_v_uv16_u8_avx2(
    const uint8_t *su, const uint8_t *sv, int64_t sstride,
    uint8_t *du, uint8_t *dv, int64_t dstride,
    int64_t h, const int16_t *f, int32_t avg) {
    const __m256i f01 = _mm256_set1_epi16(ktv_pack_i8x2(f[0], f[1]));
    const __m256i f23 = _mm256_set1_epi16(ktv_pack_i8x2(f[2], f[3]));
    const __m256i f45 = _mm256_set1_epi16(ktv_pack_i8x2(f[4], f[5]));
    const __m256i f67 = _mm256_set1_epi16(ktv_pack_i8x2(f[6], f[7]));
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;
    __m256i r0 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv - s3)), _mm_loadu_si128((const __m128i *)(su - s3)));
    __m256i r1 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv - s2)), _mm_loadu_si128((const __m128i *)(su - s2)));
    __m256i r2 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv - sstride)), _mm_loadu_si128((const __m128i *)(su - sstride)));
    __m256i r3 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)sv), _mm_loadu_si128((const __m128i *)su));
    __m256i r4 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv + sstride)), _mm_loadu_si128((const __m128i *)(su + sstride)));
    __m256i r5 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv + s2)), _mm_loadu_si128((const __m128i *)(su + s2)));
    __m256i r6 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(sv + s3)), _mm_loadu_si128((const __m128i *)(su + s3)));
    const uint8_t *pu7 = su + s4, *pv7 = sv + s4;
    for (int64_t y = 0; y < h; y++, pu7 += sstride, pv7 += sstride) {
        __m256i r7 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)pv7), _mm_loadu_si128((const __m128i *)pu7));
        __m256i lo = ktv_vp9_conv_u8_finish_256(
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r0, r1), f01),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r2, r3), f23),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r4, r5), f45),
            _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r6, r7), f67));
        __m256i hi = ktv_vp9_conv_u8_finish_256(
            _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r0, r1), f01),
            _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r2, r3), f23),
            _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r4, r5), f45),
            _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r6, r7), f67));
        __m256i res = _mm256_packus_epi16(lo, hi);
        uint8_t *ou = du + y * dstride, *ov = dv + y * dstride;
        if (avg) {
            res = _mm256_avg_epu8(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)ov), _mm_loadu_si128((const __m128i *)ou)), res);
        }
        _mm_storeu_si128((__m128i *)ou, _mm256_castsi256_si128(res));
        _mm_storeu_si128((__m128i *)ov, _mm256_extracti128_si256(res, 1));
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_predict_uv_u8_avx2(
    const uint8_t *ru, const uint8_t *rv, int64_t rstride, int64_t rw, int64_t rh,
    uint8_t *du, uint8_t *dv, int64_t dstride, int64_t px0, int64_t py0,
    int32_t flt, int32_t sx, int32_t sy, int64_t w, int64_t h, int32_t avg) {
    if ((w == 16 || w == 8 || w == 4) && px0 >= 3 && py0 >= 3 && w + 4 < rw - px0 && h + 4 < rh - py0) {
        const uint8_t *su = ru + py0 * rstride + px0;
        const uint8_t *sv = rv + py0 * rstride + px0;
        if (sx == 0 && sy == 0) {
            if (w == 16) {
                for (int64_t y = 0; y < h; y++) {
                    __m128i u = _mm_loadu_si128((const __m128i *)(su + y * rstride));
                    __m128i v = _mm_loadu_si128((const __m128i *)(sv + y * rstride));
                    uint8_t *ou = du + y * dstride, *ov = dv + y * dstride;
                    if (avg) {
                        u = _mm_avg_epu8(_mm_loadu_si128((const __m128i *)ou), u);
                        v = _mm_avg_epu8(_mm_loadu_si128((const __m128i *)ov), v);
                    }
                    _mm_storeu_si128((__m128i *)ou, u);
                    _mm_storeu_si128((__m128i *)ov, v);
                }
            } else if (w == 8) {
                for (int64_t y = 0; y < h; y++) {
                    __m128i u = _mm_loadl_epi64((const __m128i *)(su + y * rstride));
                    __m128i v = _mm_loadl_epi64((const __m128i *)(sv + y * rstride));
                    uint8_t *ou = du + y * dstride, *ov = dv + y * dstride;
                    if (avg) {
                        u = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)ou), u);
                        v = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)ov), v);
                    }
                    _mm_storel_epi64((__m128i *)ou, u);
                    _mm_storel_epi64((__m128i *)ov, v);
                }
            } else {
                for (int64_t y = 0; y < h; y++) {
                    __m128i u = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(su + y * rstride));
                    __m128i v = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(sv + y * rstride));
                    uint8_t *ou = du + y * dstride, *ov = dv + y * dstride;
                    if (avg) {
                        u = _mm_avg_epu8(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(ou)), u);
                        v = _mm_avg_epu8(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(ov)), v);
                    }
                    ktv_store_u32_unaligned(ou, (uint32_t)_mm_cvtsi128_si32(u));
                    ktv_store_u32_unaligned(ov, (uint32_t)_mm_cvtsi128_si32(v));
                }
            }
            return;
        }
        const int16_t *fx = KTV_VP9_SUBPEL_FILTERS[flt & 3][sx & 15];
        const int16_t *fy = KTV_VP9_SUBPEL_FILTERS[flt & 3][sy & 15];
        if (w == 16) {
            if (sy == 0) { ktv_vp9_convolve_h_uv16_u8_avx2(su, sv, rstride, du, dv, dstride, h, fx, avg); return; }
            if (sx == 0) { ktv_vp9_convolve_v_uv16_u8_avx2(su, sv, rstride, du, dv, dstride, h, fy, avg); return; }
            uint8_t tmp_u[72 * 16], tmp_v[72 * 16];
            ktv_vp9_convolve_h_uv16_u8_avx2(su - 3 * rstride, sv - 3 * rstride, rstride, tmp_u, tmp_v, 16, h + 7, fx, 0);
            ktv_vp9_convolve_v_uv16_u8_avx2(tmp_u + 3 * 16, tmp_v + 3 * 16, 16, du, dv, dstride, h, fy, avg);
            return;
        }
        if (w == 8) {
            if (sy == 0) { ktv_vp9_convolve_h_uv8_u8_avx2(su, sv, rstride, du, dv, dstride, h, fx, avg); return; }
            if (sx == 0) { ktv_vp9_convolve_v_uv8_u8_avx2(su, sv, rstride, du, dv, dstride, h, fy, avg); return; }
            uint8_t tmp_u[72 * 8], tmp_v[72 * 8];
            ktv_vp9_convolve_h_uv8_u8_avx2(su - 3 * rstride, sv - 3 * rstride, rstride, tmp_u, tmp_v, 8, h + 7, fx, 0);
            ktv_vp9_convolve_v_uv8_u8_avx2(tmp_u + 3 * 8, tmp_v + 3 * 8, 8, du, dv, dstride, h, fy, avg);
            return;
        }
        if (sy == 0) { ktv_vp9_convolve_h_uv4_u8_avx2(su, sv, rstride, du, dv, dstride, h, fx, avg); return; }
        if (sx == 0) { ktv_vp9_convolve_v_uv4_u8_avx2(su, sv, rstride, du, dv, dstride, h, fy, avg); return; }
        uint8_t tmp_u[72 * 4], tmp_v[72 * 4];
        ktv_vp9_convolve_h_uv4_u8_avx2(su - 3 * rstride, sv - 3 * rstride, rstride, tmp_u, tmp_v, 4, h + 7, fx, 0);
        ktv_vp9_convolve_v_uv4_u8_avx2(tmp_u + 3 * 4, tmp_v + 3 * 4, 4, du, dv, dstride, h, fy, avg);
        return;
    }
    ktv_vp9_predict_unscaled_u8_raw(ru, rstride, rw, rh, du, dstride, px0, py0, flt, sx, sy, w, h, avg, 1);
    ktv_vp9_predict_unscaled_u8_raw(rv, rstride, rw, rh, dv, dstride, px0, py0, flt, sx, sy, w, h, avg, 1);
}
#endif

void ktv_vp9_predict_inter_unscaled_u8(
    ktv_bytes_ro ref_plane, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t px0, int64_t py0, int32_t flt, int32_t subpel_x, int32_t subpel_y,
    int64_t w, int64_t h, int32_t avg) {
    if (!ref_plane.data || !dst.data || w <= 0 || h <= 0 || w > 64 || h > 64) return;
    if (!ktv_plane_bounds_ok(ref_plane.len, 0, ref_stride, ref_w, ref_h)) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    const int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    ktv_vp9_predict_unscaled_u8_raw(
        ref_plane.data, ref_stride, ref_w, ref_h,
        dst.data + dst_off, dst_stride, px0, py0, flt, subpel_x, subpel_y, w, h, avg, use_avx2);
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)

KTV_TARGET_AVX2
static void ktv_vp9_pred_intra_tm_u8_avx2(
    uint8_t *d, int64_t stride, int64_t bs, const uint8_t *abv, const uint8_t *left, int32_t tl) {
    const __m256i vtl = _mm256_set1_epi16((int16_t)tl);
    if (bs == 32) {
        __m256i a_lo = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)abv));
        __m256i a_hi = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(abv + 16)));
        __m256i da_lo = _mm256_sub_epi16(a_lo, vtl);
        __m256i da_hi = _mm256_sub_epi16(a_hi, vtl);
        for (int64_t r = 0; r < 32; r++) {
            __m256i vl = _mm256_set1_epi16((int16_t)left[r]);
            __m256i s0 = _mm256_add_epi16(da_lo, vl);
            __m256i s1 = _mm256_add_epi16(da_hi, vl);
            __m256i p8 = _mm256_permute4x64_epi64(_mm256_packus_epi16(s0, s1), 0xD8);
            _mm256_storeu_si256((__m256i *)(d + r * stride), p8);
        }
        return;
    }
    if (bs == 16) {
        __m256i da = _mm256_sub_epi16(_mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)abv)), vtl);
        for (int64_t r = 0; r < 16; r++) {
            __m256i s = _mm256_add_epi16(da, _mm256_set1_epi16((int16_t)left[r]));
            __m128i lo = _mm256_castsi256_si128(s);
            __m128i hi = _mm256_extracti128_si256(s, 1);
            _mm_storeu_si128((__m128i *)(d + r * stride), _mm_packus_epi16(lo, hi));
        }
        return;
    }
    __m128i vtl128 = _mm256_castsi256_si128(vtl);
    __m128i da8 = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)abv)), vtl128);
    for (int64_t r = 0; r < 8; r++) {
        __m128i s = _mm_add_epi16(da8, _mm_set1_epi16((int16_t)left[r]));
        _mm_storel_epi64((__m128i *)(d + r * stride), _mm_packus_epi16(s, s));
    }
}

#endif

void ktv_vp9_pred_intra_basic_u8(
    ktv_bytes_rw dst, int64_t off, int64_t stride, int64_t bs,
    ktv_bytes_ro above, ktv_bytes_ro left, int32_t mode, int32_t have_top, int32_t have_left) {
    if (!dst.data || !above.data || !left.data || bs <= 0 || bs > 64) return;
    if (mode != 0 && mode != 1 && mode != 2 && mode != 9) return;
    if (!ktv_plane_bounds_ok(dst.len, off, stride, bs, bs)) return;
    if (above.len < bs + 1 || left.len < bs) return;

    uint8_t *d = dst.data + off;
    if (mode == 0) {
        uint8_t dc = 128;
        if (have_top && have_left) {
            int32_t sum = 0;
            for (int64_t i = 0; i < bs; i++) sum += (int32_t)above.data[1 + i] + (int32_t)left.data[i];
            dc = (uint8_t)((sum + (int32_t)bs) / (2 * (int32_t)bs));
        } else if (have_top) {
            int32_t sum = 0;
            for (int64_t i = 0; i < bs; i++) sum += (int32_t)above.data[1 + i];
            dc = (uint8_t)((sum + ((int32_t)bs >> 1)) / (int32_t)bs);
        } else if (have_left) {
            int32_t sum = 0;
            for (int64_t i = 0; i < bs; i++) sum += (int32_t)left.data[i];
            dc = (uint8_t)((sum + ((int32_t)bs >> 1)) / (int32_t)bs);
        }
        for (int64_t r = 0; r < bs; r++) memset(d + r * stride, dc, (size_t)bs);
    } else if (mode == 1) {
        const uint8_t *abv = above.data + 1;
        for (int64_t r = 0; r < bs; r++) memcpy(d + r * stride, abv, (size_t)bs);
    } else if (mode == 2) {
        for (int64_t r = 0; r < bs; r++) memset(d + r * stride, left.data[r], (size_t)bs);
    } else {
        int32_t tl = above.data[0];
        const uint8_t *abv = above.data + 1;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if ((bs == 8 || bs == 16 || bs == 32) && (ktv_simd_active_caps() & KTV_CAP_AVX2)) {
            ktv_vp9_pred_intra_tm_u8_avx2(d, stride, bs, abv, left.data, tl);
            return;
        }
#endif
        for (int64_t r = 0; r < bs; r++) {
            int32_t l_tl = (int32_t)left.data[r] - tl;
            uint8_t *rp = d + r * stride;
            for (int64_t c = 0; c < bs; c++) rp[c] = ktv_clamp_u8((int32_t)abv[c] + l_tl);
        }
    }
}

static inline uint8_t ktv_vp9_clip_pixel_add_u8(uint8_t pred, int32_t trans) {
    return ktv_clamp_u8((int32_t)pred + ktv_vp9_tx_clamp(trans, 8));
}

static void ktv_vp9_iwht4x4_add_u8_raw(uint8_t *plane, int64_t stride, const int32_t *inp, int32_t eob) {
    if (eob <= 1) {
        int32_t a0 = ktv_sra32(ktv_vp9_tx_clamp(inp[0], 8), 2);
        int32_t e0 = ktv_sra32(a0, 1);
        int32_t r0 = ktv_vp9_tx_clamp(a0 - e0, 8);
        int32_t re = ktv_vp9_tx_clamp(e0, 8);
        for (int c = 0; c < 4; c++) {
            int32_t v = (c == 0) ? r0 : re;
            int32_t ce = ktv_sra32(v, 1);
            int32_t ca = v - ce;
            plane[c] = ktv_vp9_clip_pixel_add_u8(plane[c], ca);
            plane[stride + c] = ktv_vp9_clip_pixel_add_u8(plane[stride + c], ce);
            plane[2 * stride + c] = ktv_vp9_clip_pixel_add_u8(plane[2 * stride + c], ce);
            plane[3 * stride + c] = ktv_vp9_clip_pixel_add_u8(plane[3 * stride + c], ce);
        }
        return;
    }
    int32_t tmp[16];
    for (int r = 0; r < 4; r++) {
        int b = r * 4;
        int32_t x0 = ktv_sra32(ktv_vp9_tx_clamp(inp[b], 8), 2);
        int32_t x1 = ktv_sra32(ktv_vp9_tx_clamp(inp[b + 1], 8), 2);
        int32_t x2 = ktv_sra32(ktv_vp9_tx_clamp(inp[b + 2], 8), 2);
        int32_t x3 = ktv_sra32(ktv_vp9_tx_clamp(inp[b + 3], 8), 2);
        int32_t a1 = x0 + x1, d1 = x2 - x3, e1 = ktv_sra32(a1 - d1, 1);
        int32_t b1 = e1 - x3, c1 = e1 - x1;
        tmp[b] = ktv_vp9_tx_clamp(a1 - b1, 8);
        tmp[b + 1] = ktv_vp9_tx_clamp(b1, 8);
        tmp[b + 2] = ktv_vp9_tx_clamp(c1, 8);
        tmp[b + 3] = ktv_vp9_tx_clamp(d1 + c1, 8);
    }
    for (int c = 0; c < 4; c++) {
        int32_t x0 = tmp[c], x1 = tmp[4 + c], x2 = tmp[8 + c], x3 = tmp[12 + c];
        int32_t a1 = x0 + x1, d1 = x2 - x3, e1 = ktv_sra32(a1 - d1, 1);
        int32_t b1 = e1 - x3, c1 = e1 - x1;
        plane[c] = ktv_vp9_clip_pixel_add_u8(plane[c], a1 - b1);
        plane[stride + c] = ktv_vp9_clip_pixel_add_u8(plane[stride + c], b1);
        plane[2 * stride + c] = ktv_vp9_clip_pixel_add_u8(plane[2 * stride + c], c1);
        plane[3 * stride + c] = ktv_vp9_clip_pixel_add_u8(plane[3 * stride + c], d1 + c1);
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)

KTV_TARGET_AVX2
static void ktv_vp9_dc_add_u8_avx2(uint8_t *plane, int64_t stride, int64_t n, int32_t delta) {
    if (delta >= 0) {
        uint8_t d8 = (delta > 255) ? 255 : (uint8_t)delta;
        const __m256i vd = _mm256_set1_epi8((char)d8);
        const __m128i vd128 = _mm256_castsi256_si128(vd);
        if (n == 32) {
            for (int64_t r = 0; r < 32; r++) {
                uint8_t *p = plane + r * stride;
                _mm256_storeu_si256((__m256i *)p, _mm256_adds_epu8(_mm256_loadu_si256((const __m256i *)p), vd));
            }
        } else if (n == 16) {
            for (int64_t r = 0; r < 16; r++) {
                uint8_t *p = plane + r * stride;
                _mm_storeu_si128((__m128i *)p, _mm_adds_epu8(_mm_loadu_si128((const __m128i *)p), vd128));
            }
        } else if (n == 8) {
            for (int64_t r = 0; r < 8; r++) {
                uint8_t *p = plane + r * stride;
                _mm_storel_epi64((__m128i *)p, _mm_adds_epu8(_mm_loadl_epi64((const __m128i *)p), vd128));
            }
        } else {
            for (int64_t r = 0; r < 4; r++) {
                uint8_t *p = plane + r * stride;
                __m128i pv = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p));
                ktv_store_u32_unaligned(p, (uint32_t)_mm_cvtsi128_si32(_mm_adds_epu8(pv, vd128)));
            }
        }
        return;
    }
    int32_t nd = -delta;
    uint8_t d8 = (nd > 255) ? 255 : (uint8_t)nd;
    const __m256i vd = _mm256_set1_epi8((char)d8);
    const __m128i vd128 = _mm256_castsi256_si128(vd);
    if (n == 32) {
        for (int64_t r = 0; r < 32; r++) {
            uint8_t *p = plane + r * stride;
            _mm256_storeu_si256((__m256i *)p, _mm256_subs_epu8(_mm256_loadu_si256((const __m256i *)p), vd));
        }
    } else if (n == 16) {
        for (int64_t r = 0; r < 16; r++) {
            uint8_t *p = plane + r * stride;
            _mm_storeu_si128((__m128i *)p, _mm_subs_epu8(_mm_loadu_si128((const __m128i *)p), vd128));
        }
    } else if (n == 8) {
        for (int64_t r = 0; r < 8; r++) {
            uint8_t *p = plane + r * stride;
            _mm_storel_epi64((__m128i *)p, _mm_subs_epu8(_mm_loadl_epi64((const __m128i *)p), vd128));
        }
    } else {
        for (int64_t r = 0; r < 4; r++) {
            uint8_t *p = plane + r * stride;
            __m128i pv = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p));
            ktv_store_u32_unaligned(p, (uint32_t)_mm_cvtsi128_si32(_mm_subs_epu8(pv, vd128)));
        }
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_idct4x4_u8_avx2(uint8_t *plane, int64_t stride, const int32_t *inp) {
    __m128i r[4];
    for (int i = 0; i < 4; i++) r[i] = _mm_loadu_si128((const __m128i *)(inp + i * 4));
    ktv_vp9_transpose_4x4_i32(r);
    __m256i z = _mm256_setzero_si256();
    __m256i v0 = _mm256_inserti128_si256(z, r[0], 0);
    __m256i v1 = _mm256_inserti128_si256(z, r[1], 0);
    __m256i v2 = _mm256_inserti128_si256(z, r[2], 0);
    __m256i v3 = _mm256_inserti128_si256(z, r[3], 0);
    for (int pass = 0; pass < 2; pass++) {
        v0 = ktv_vp9_tx_clamp8_avx2(v0);
        v1 = ktv_vp9_tx_clamp8_avx2(v1);
        v2 = ktv_vp9_tx_clamp8_avx2(v2);
        v3 = ktv_vp9_tx_clamp8_avx2(v3);
        __m256i s0, s1, s2, s3;
        ktv_vp9_dct_half_rot8_avx2(_mm256_add_epi32(v0, v2), _mm256_sub_epi32(v0, v2), &s0, &s1);
        ktv_vp9_dct_rot8_avx2(v1, v3, 24, 8, &s2, &s3);
        v0 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(s0, s3));
        v1 = ktv_vp9_tx_clamp8_avx2(_mm256_add_epi32(s1, s2));
        v2 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(s1, s2));
        v3 = ktv_vp9_tx_clamp8_avx2(_mm256_sub_epi32(s0, s3));
        if (pass == 0) {
            r[0] = _mm256_castsi256_si128(v0);
            r[1] = _mm256_castsi256_si128(v1);
            r[2] = _mm256_castsi256_si128(v2);
            r[3] = _mm256_castsi256_si128(v3);
            ktv_vp9_transpose_4x4_i32(r);
            v0 = _mm256_inserti128_si256(z, r[0], 0);
            v1 = _mm256_inserti128_si256(z, r[1], 0);
            v2 = _mm256_inserti128_si256(z, r[2], 0);
            v3 = _mm256_inserti128_si256(z, r[3], 0);
        }
    }
    const __m256i rnd = _mm256_set1_epi32(8);
    __m128i out4[4] = {
        _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(v0, rnd), 4))),
        _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(v1, rnd), 4))),
        _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(v2, rnd), 4))),
        _mm256_castsi256_si128(ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(v3, rnd), 4))),
    };
    for (int i = 0; i < 4; i++) {
        uint8_t *row = plane + i * stride;
        __m128i p32 = _mm_cvtepu8_epi32(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(row)));
        __m128i sum = _mm_add_epi32(p32, out4[i]);
        __m128i p16 = _mm_packs_epi32(sum, sum);
        ktv_store_u32_unaligned(row, (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(p16, p16)));
    }
}

KTV_TARGET_AVX2
static inline void ktv_vp9_store_add_8cols_u8_avx2(
    uint8_t *plane, int64_t stride, int64_t n, const __m256i *rows, int32_t shift) {
    const __m256i rnd = _mm256_set1_epi32(1 << (shift - 1));
    for (int64_t i = 0; i < n; i += 2) {
        uint8_t *r0 = plane + i * stride;
        uint8_t *r1 = r0 + stride;
        __m256i d0 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(rows[i], rnd), shift));
        __m256i d1 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(rows[i + 1], rnd), shift));
        __m256i p32_0 = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)r0));
        __m256i p32_1 = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)r1));
        __m256i s0 = _mm256_add_epi32(p32_0, d0);
        __m256i s1 = _mm256_add_epi32(p32_1, d1);
        __m256i p16 = _mm256_permute4x64_epi64(_mm256_packs_epi32(s0, s1), 0xD8);
        __m128i p8 = _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1));
        _mm_storel_epi64((__m128i *)r0, p8);
        _mm_storel_epi64((__m128i *)r1, _mm_srli_si128(p8, 8));
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_idct8x8_u8_avx2(uint8_t *plane, int64_t stride, const int32_t *inp, int64_t active_rows) {
    __m256i r[8];
    const __m256i z = _mm256_setzero_si256();
    if (active_rows <= 4) {
        for (int i = 0; i < 4; i++) r[i] = _mm256_loadu_si256((const __m256i *)(inp + i * 8));
        for (int i = 4; i < 8; i++) r[i] = z;
        ktv_vp9_transpose_8x8_i32(r);
        ktv_vp9_idct8_8cols_4active_avx2(r);
        ktv_vp9_transpose_8x8_i32(r);
        ktv_vp9_idct8_8cols_4active_avx2(r);
    } else {
        for (int i = 0; i < 8; i++) r[i] = _mm256_loadu_si256((const __m256i *)(inp + i * 8));
        ktv_vp9_transpose_8x8_i32(r);
        ktv_vp9_idct8_8cols_avx2(r);
        ktv_vp9_transpose_8x8_i32(r);
        ktv_vp9_idct8_8cols_avx2(r);
    }
    ktv_vp9_store_add_8cols_u8_avx2(plane, stride, 8, r, 5);
}

KTV_TARGET_AVX2
static void ktv_vp9_txfm4x4_type_u8_avx2(uint8_t *plane, int64_t stride, const int32_t *inp, int32_t tx_type) {
    __m128i r[4];
    for (int i = 0; i < 4; i++) r[i] = _mm_loadu_si128((const __m128i *)(inp + i * 4));
    ktv_vp9_transpose_4x4_i32(r);
    if (tx_type & 2) ktv_vp9_iadst4_4cols_u8_avx2(r); else ktv_vp9_idct4_4cols_u8_avx2(r);
    ktv_vp9_transpose_4x4_i32(r);
    if (tx_type & 1) ktv_vp9_iadst4_4cols_u8_avx2(r); else ktv_vp9_idct4_4cols_u8_avx2(r);
    const __m128i rnd = _mm_set1_epi32(8);
    for (int i = 0; i < 4; i++) {
        uint8_t *row = plane + i * stride;
        __m128i d = ktv_vp9_tx_clamp4_u8_avx2(_mm_srai_epi32(_mm_add_epi32(r[i], rnd), 4));
        __m128i p32 = _mm_cvtepu8_epi32(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(row)));
        __m128i p16 = _mm_packs_epi32(_mm_add_epi32(p32, d), _mm_setzero_si128());
        ktv_store_u32_unaligned(row, (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(p16, p16)));
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_txfm8x8_type_u8_avx2(uint8_t *plane, int64_t stride, const int32_t *inp, int32_t tx_type) {
    __m256i r[8];
    for (int i = 0; i < 8; i++) r[i] = _mm256_loadu_si256((const __m256i *)(inp + i * 8));
    ktv_vp9_transpose_8x8_i32(r);
    if (tx_type & 2) ktv_vp9_iadst8_8cols_u8_avx2(r); else ktv_vp9_idct8_8cols_avx2(r);
    ktv_vp9_transpose_8x8_i32(r);
    if (tx_type & 1) ktv_vp9_iadst8_8cols_u8_avx2(r); else ktv_vp9_idct8_8cols_avx2(r);
    ktv_vp9_store_add_8cols_u8_avx2(plane, stride, 8, r, 5);
}

KTV_TARGET_AVX2 KTV_NOINLINE
static void ktv_vp9_idct16x16_u8_4active_avx2(uint8_t *plane, int64_t stride, const int32_t *inp) {
    const __m256i zero = _mm256_setzero_si256();
    __m256i l8[8], r8[8], raw4[4], s1[16], out[16];
    for (int r = 0; r < 4; r++) l8[r] = _mm256_loadu_si256((const __m256i *)(inp + r * 16));
    for (int r = 4; r < 8; r++) l8[r] = zero;
    ktv_vp9_transpose_8x8_i32(l8);
    for (int k = 0; k < 4; k++) raw4[k] = l8[k];
    ktv_vp9_idct16_core_4active_u8_avx2(raw4, s1);
    for (int k = 0; k < 8; k++) { l8[k] = s1[k]; r8[k] = s1[8 + k]; }
    ktv_vp9_transpose_8x8_i32(l8);
    ktv_vp9_transpose_8x8_i32(r8);
    ktv_vp9_idct16_core_4active_u8_avx2(l8, out);
    ktv_vp9_store_add_8cols_u8_avx2(plane, stride, 16, out, 6);
    ktv_vp9_idct16_core_4active_u8_avx2(r8, out);
    ktv_vp9_store_add_8cols_u8_avx2(plane + 8, stride, 16, out, 6);
}

KTV_TARGET_AVX2
static void ktv_vp9_idct16x16_u8_avx2(uint8_t *plane, int64_t stride, const int32_t *inp, int64_t active_rows) {
    if (active_rows <= 4) {
        ktv_vp9_idct16x16_u8_4active_avx2(plane, stride, inp);
        return;
    }
    __m256i col0[16], col1[16], s1[16], s2[16];
    const __m256i zero = _mm256_setzero_si256();
    for (int k = 0; k < 16; k++) { col0[k] = zero; col1[k] = zero; }
    int bands = (active_rows <= 8) ? 1 : 2;
    for (int b = 0; b < bands; b++) {
        __m256i l8[8], r8[8], raw[16];
        const int32_t *base = inp + b * 8 * 16;
        for (int r = 0; r < 8; r++) {
            l8[r] = _mm256_loadu_si256((const __m256i *)(base + r * 16));
            r8[r] = (active_rows <= 8) ? zero : _mm256_loadu_si256((const __m256i *)(base + r * 16 + 8));
        }
        ktv_vp9_transpose_8x8_i32(l8);
        if (active_rows <= 8) {
            for (int k = 0; k < 8; k++) { raw[k] = l8[k]; raw[8 + k] = zero; }
        } else {
            ktv_vp9_transpose_8x8_i32(r8);
            for (int k = 0; k < 8; k++) { raw[k] = l8[k]; raw[8 + k] = r8[k]; }
        }
        ktv_vp9_idct16_perm_clamp_8cols_avx2(s1, raw, 8);
        ktv_vp9_idct16_core_8cols_u8_avx2(s1, s2);
        for (int k = 0; k < 8; k++) { l8[k] = s1[k]; r8[k] = s1[8 + k]; }
        ktv_vp9_transpose_8x8_i32(l8);
        ktv_vp9_transpose_8x8_i32(r8);
        for (int k = 0; k < 8; k++) { col0[b * 8 + k] = l8[k]; col1[b * 8 + k] = r8[k]; }
    }
    ktv_vp9_idct16_perm_clamp_8cols_avx2(s1, col0, 8);
    ktv_vp9_idct16_core_8cols_u8_avx2(s1, s2);
    ktv_vp9_store_add_8cols_u8_avx2(plane, stride, 16, s1, 6);
    ktv_vp9_idct16_perm_clamp_8cols_avx2(s1, col1, 8);
    ktv_vp9_idct16_core_8cols_u8_avx2(s1, s2);
    ktv_vp9_store_add_8cols_u8_avx2(plane + 8, stride, 16, s1, 6);
}

KTV_TARGET_AVX2
static void ktv_vp9_idct32x32_u8_avx2(uint8_t *plane, int64_t stride, const int32_t *inp, int64_t active_rows) {
    __m256i cols[4][32];
    const __m256i zero = _mm256_setzero_si256();
    for (int q = 0; q < 4; q++) {
        for (int k = 0; k < 32; k++) cols[q][k] = zero;
    }
    int bands = (active_rows <= 8) ? 1 : (active_rows <= 16 ? 2 : 4);
    for (int b = 0; b < bands; b++) {
        __m256i raw[32], res[32];
        const int32_t *base = inp + b * 8 * 32;
        for (int q = 0; q < 4; q++) {
            __m256i blk[8];
            for (int r = 0; r < 8; r++) blk[r] = _mm256_loadu_si256((const __m256i *)(base + r * 32 + q * 8));
            ktv_vp9_transpose_8x8_i32(blk);
            for (int k = 0; k < 8; k++) raw[q * 8 + k] = blk[k];
        }
        ktv_vp9_idct32_8cols_u8_avx2(raw, res);
        for (int q = 0; q < 4; q++) {
            __m256i blk[8];
            for (int k = 0; k < 8; k++) blk[k] = res[q * 8 + k];
            ktv_vp9_transpose_8x8_i32(blk);
            for (int k = 0; k < 8; k++) cols[q][b * 8 + k] = blk[k];
        }
    }
    for (int q = 0; q < 4; q++) {
        __m256i res[32];
        ktv_vp9_idct32_8cols_u8_avx2(cols[q], res);
        ktv_vp9_store_add_8cols_u8_avx2(plane + q * 8, stride, 32, res, 6);
    }
}

#endif

void ktv_vp9_inv_txfm_add_u8(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    ktv_i32_ro inp, int32_t tx_size, int32_t tx_type, int32_t lossless, int32_t eob) {
    static const int32_t SHIFT_BY_SIZE[4] = { 4, 5, 6, 6 };
    if (!plane.data || !inp.data || eob <= 0 || tx_size < 0 || tx_size > 3 || tx_type < 0 || tx_type > 3) return;
    int64_t n = (int64_t)4 << tx_size;
    if (!ktv_plane_bounds_ok(plane.len, off, stride, n, n) || inp.len < n * n) return;
    uint8_t *dst = plane.data + off;

    if (lossless && tx_size == 0) {
        ktv_vp9_iwht4x4_add_u8_raw(dst, stride, inp.data, eob);
        return;
    }

    int32_t shift = SHIFT_BY_SIZE[tx_size];
    int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    (void)use_avx2;

    if (tx_type == 0 && eob == 1) {
        int64_t c16 = KTV_VP9_COSPI[16];
        int64_t dc = ktv_vp9_tx_clamp(inp.data[0], 8);
        int64_t t = ktv_vp9_dct_round(dc * c16, 8);
        int32_t t2 = ktv_vp9_dct_round(t * c16, 8);
        int32_t a1 = ktv_vp9_tx_clamp(ktv_sra32(t2 + (1 << (shift - 1)), shift), 8);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2) {
            ktv_vp9_dc_add_u8_avx2(dst, stride, n, a1);
            return;
        }
#endif
        for (int64_t r = 0; r < n; r++) {
            uint8_t *rp = dst + r * stride;
            for (int64_t c = 0; c < n; c++) rp[c] = ktv_clamp_u8((int32_t)rp[c] + a1);
        }
        return;
    }

    int64_t active_rows = n;
    if (tx_type == 0) {
        if (tx_size == 1 && eob <= 12) active_rows = 4;
        else if (tx_size == 2) active_rows = (eob <= 10) ? 4 : (eob <= 38 ? 8 : n);
        else if (tx_size == 3) active_rows = (eob <= 34) ? 8 : (eob <= 135 ? 16 : n);
    }

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2) {
        if (tx_type == 0) {
            if (tx_size == 0) { ktv_vp9_idct4x4_u8_avx2(dst, stride, inp.data); return; }
            if (tx_size == 1) { ktv_vp9_idct8x8_u8_avx2(dst, stride, inp.data, active_rows); return; }
            if (tx_size == 2) { ktv_vp9_idct16x16_u8_avx2(dst, stride, inp.data, active_rows); return; }
            if (tx_size == 3) { ktv_vp9_idct32x32_u8_avx2(dst, stride, inp.data, active_rows); return; }
        } else {
            if (tx_size == 0) { ktv_vp9_txfm4x4_type_u8_avx2(dst, stride, inp.data, tx_type); return; }
            if (tx_size == 1) { ktv_vp9_txfm8x8_type_u8_avx2(dst, stride, inp.data, tx_type); return; }
        }
    }
#endif

    int32_t eff_type = (tx_size == 3) ? 0 : tx_type;
    int32_t row_adst = (eff_type & 2) != 0;
    int32_t col_adst = (eff_type & 1) != 0;

    int32_t out[1024];
    if (active_rows < n) memset(out + active_rows * n, 0, (size_t)((n - active_rows) * n) * sizeof(int32_t));
    for (int64_t r = 0; r < active_rows; r++) {
        const int32_t *ri = inp.data + r * n;
        int32_t *ro = out + r * n;
        int32_t acc = 0;
        for (int64_t k = 0; k < n; k++) acc |= ri[k];
        if (acc == 0) {
            memset(ro, 0, (size_t)n * sizeof(int32_t));
            continue;
        }
        if (n == 4) { if (row_adst) ktv_vp9_iadst4_1d(ri, ro, 8); else ktv_vp9_idct4_1d(ri, ro, 8); }
        else if (n == 8) { if (row_adst) ktv_vp9_iadst8_1d(ri, ro, 8); else ktv_vp9_idct8_1d(ri, ro, 8); }
        else if (n == 16) { if (row_adst) ktv_vp9_iadst16_1d(ri, ro, 8); else ktv_vp9_idct16_1d(ri, ro, 8); }
        else { ktv_vp9_idct32_1d(ri, ro, 8); }
    }

    int32_t tmp_in[32], tmp_out[32];
    int32_t half_round = 1 << (shift - 1);
    for (int64_t c = 0; c < n; c++) {
        for (int64_t r = 0; r < n; r++) tmp_in[r] = out[r * n + c];
        if (n == 4) { if (col_adst) ktv_vp9_iadst4_1d(tmp_in, tmp_out, 8); else ktv_vp9_idct4_1d(tmp_in, tmp_out, 8); }
        else if (n == 8) { if (col_adst) ktv_vp9_iadst8_1d(tmp_in, tmp_out, 8); else ktv_vp9_idct8_1d(tmp_in, tmp_out, 8); }
        else if (n == 16) { if (col_adst) ktv_vp9_iadst16_1d(tmp_in, tmp_out, 8); else ktv_vp9_idct16_1d(tmp_in, tmp_out, 8); }
        else { ktv_vp9_idct32_1d(tmp_in, tmp_out, 8); }
        for (int64_t r = 0; r < n; r++) {
            int32_t delta = ktv_sra32(tmp_out[r] + half_round, shift);
            uint8_t *p = dst + r * stride + c;
            *p = ktv_vp9_clip_pixel_add_u8(*p, delta);
        }
    }
}

static void ktv_vp9_lf_edge_u8_scalar(
    uint8_t *buf, int64_t len, int64_t off, int64_t step, int64_t adv,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr) {
    int64_t half_w = (taps == 16) ? 8 : 4;
    for (int64_t i = 0; i < 8; i++) {
        int64_t iadv = 0, o = 0, back = 0, fwd = 0, end = 0;
        if (!ktv_mul_i64_ok(i, adv, &iadv) || !ktv_add_i64_ok(off, iadv, &o)) continue;
        if (!ktv_mul_i64_ok(half_w, step, &back) || o < back) continue;
        if (!ktv_mul_i64_ok(half_w - 1, step, &fwd) || !ktv_add_i64_ok(o, fwd, &end) || end >= len) continue;
        int32_t p3 = buf[o - 4 * step], p2 = buf[o - 3 * step], p1 = buf[o - 2 * step], p0 = buf[o - step];
        int32_t q0 = buf[o], q1 = buf[o + step], q2 = buf[o + 2 * step], q3 = buf[o + 3 * step];
        if (ktv_iabs(p3 - p2) > lim || ktv_iabs(p2 - p1) > lim || ktv_iabs(p1 - p0) > lim ||
            ktv_iabs(q1 - q0) > lim || ktv_iabs(q2 - q1) > lim || ktv_iabs(q3 - q2) > lim) continue;
        if (ktv_iabs(p0 - q0) * 2 + (ktv_iabs(p1 - q1) >> 1) > mblim) continue;

        int32_t flat4 = ktv_iabs(p1 - p0) <= 1 && ktv_iabs(q1 - q0) <= 1 &&
                        ktv_iabs(p2 - p0) <= 1 && ktv_iabs(q2 - q0) <= 1 &&
                        ktv_iabs(p3 - p0) <= 1 && ktv_iabs(q3 - q0) <= 1;
        if (taps == 4 || !flat4) {
            int32_t ps1 = p1 - 128, ps0 = p0 - 128, qs0 = q0 - 128, qs1 = q1 - 128;
            int32_t hev = ktv_iabs(p1 - p0) > hev_thr || ktv_iabs(q1 - q0) > hev_thr;
            int32_t flt = hev ? ktv_iclip(ps1 - qs1, -128, 127) : 0;
            flt = ktv_iclip(flt + 3 * (qs0 - ps0), -128, 127);
            int32_t f1 = ktv_sra32(ktv_iclip(flt + 4, -128, 127), 3);
            int32_t f2 = ktv_sra32(ktv_iclip(flt + 3, -128, 127), 3);
            buf[o] = (uint8_t)(ktv_iclip(qs0 - f1, -128, 127) + 128);
            buf[o - step] = (uint8_t)(ktv_iclip(ps0 + f2, -128, 127) + 128);
            if (!hev) {
                int32_t f_out = ktv_sra32(f1 + 1, 1);
                buf[o + step] = (uint8_t)(ktv_iclip(qs1 - f_out, -128, 127) + 128);
                buf[o - 2 * step] = (uint8_t)(ktv_iclip(ps1 + f_out, -128, 127) + 128);
            }
            continue;
        }
        int32_t flat5 = (taps == 16) &&
                        ktv_iabs((int32_t)buf[o - 5 * step] - p0) <= 1 && ktv_iabs((int32_t)buf[o + 4 * step] - q0) <= 1 &&
                        ktv_iabs((int32_t)buf[o - 6 * step] - p0) <= 1 && ktv_iabs((int32_t)buf[o + 5 * step] - q0) <= 1 &&
                        ktv_iabs((int32_t)buf[o - 7 * step] - p0) <= 1 && ktv_iabs((int32_t)buf[o + 6 * step] - q0) <= 1 &&
                        ktv_iabs((int32_t)buf[o - 8 * step] - p0) <= 1 && ktv_iabs((int32_t)buf[o + 7 * step] - q0) <= 1;
        if (taps == 8 || !flat5) {
            buf[o - 3 * step] = ktv_clamp_u8((p3 * 3 + 2 * p2 + p1 + p0 + q0 + 4) >> 3);
            buf[o - 2 * step] = ktv_clamp_u8((p3 * 2 + p2 + 2 * p1 + p0 + q0 + q1 + 4) >> 3);
            buf[o - step] = ktv_clamp_u8((p3 + p2 + p1 + 2 * p0 + q0 + q1 + q2 + 4) >> 3);
            buf[o] = ktv_clamp_u8((p2 + p1 + p0 + 2 * q0 + q1 + q2 + q3 + 4) >> 3);
            buf[o + step] = ktv_clamp_u8((p1 + p0 + q0 + 2 * q1 + q2 + 2 * q3 + 4) >> 3);
            buf[o + 2 * step] = ktv_clamp_u8((p0 + q0 + q1 + 2 * q2 + 3 * q3 + 4) >> 3);
        } else {
            int32_t win[16];
            for (int k = 0; k < 16; k++) win[k] = buf[o + (k - 8) * step];
            for (int u = 1; u < 15; u++) {
                int32_t s = 8 + win[u];
                for (int k = 0; k < 15; k++) s += win[ktv_iclip(u + k - 7, 0, 15)];
                buf[o + (u - 8) * step] = ktv_clamp_u8(s >> 4);
            }
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)

KTV_TARGET_AVX2
static inline void ktv_transpose_8x8_u8(const __m128i rows[8], __m128i cols[8]) {
    __m128i a0 = _mm_unpacklo_epi8(rows[0], rows[1]);
    __m128i a1 = _mm_unpacklo_epi8(rows[2], rows[3]);
    __m128i a2 = _mm_unpacklo_epi8(rows[4], rows[5]);
    __m128i a3 = _mm_unpacklo_epi8(rows[6], rows[7]);
    __m128i b0 = _mm_unpacklo_epi16(a0, a1);
    __m128i b1 = _mm_unpackhi_epi16(a0, a1);
    __m128i b2 = _mm_unpacklo_epi16(a2, a3);
    __m128i b3 = _mm_unpackhi_epi16(a2, a3);
    __m128i c0 = _mm_unpacklo_epi32(b0, b2);
    __m128i c1 = _mm_unpackhi_epi32(b0, b2);
    __m128i c2 = _mm_unpacklo_epi32(b1, b3);
    __m128i c3 = _mm_unpackhi_epi32(b1, b3);
    cols[0] = c0;
    cols[1] = _mm_srli_si128(c0, 8);
    cols[2] = c1;
    cols[3] = _mm_srli_si128(c1, 8);
    cols[4] = c2;
    cols[5] = _mm_srli_si128(c2, 8);
    cols[6] = c3;
    cols[7] = _mm_srli_si128(c3, 8);
}

KTV_TARGET_AVX2
static inline __m256i ktv_vp9_absdiff_u8_256(__m256i a, __m256i b) {
    return _mm256_or_si256(_mm256_subs_epu8(a, b), _mm256_subs_epu8(b, a));
}

KTV_TARGET_AVX2
static inline void ktv_vp9_lf_f8_only_16_avx2(
    __m128i p3_8, __m128i p2_8, __m128i p1_8, __m128i p0_8,
    __m128i q0_8, __m128i q1_8, __m128i q2_8, __m128i q3_8,
    __m128i mask8_8,
    __m128i *np2, __m128i *np1, __m128i *np0,
    __m128i *nq0, __m128i *nq1, __m128i *nq2) {
    const __m256i p3 = _mm256_cvtepu8_epi16(p3_8), p2 = _mm256_cvtepu8_epi16(p2_8);
    const __m256i p1 = _mm256_cvtepu8_epi16(p1_8), p0 = _mm256_cvtepu8_epi16(p0_8);
    const __m256i q0 = _mm256_cvtepu8_epi16(q0_8), q1 = _mm256_cvtepu8_epi16(q1_8);
    const __m256i q2 = _mm256_cvtepu8_epi16(q2_8), q3 = _mm256_cvtepu8_epi16(q3_8);
    const __m256i v4 = _mm256_set1_epi16(4);
    __m256i sum_p1_q0 = _mm256_add_epi16(_mm256_add_epi16(p1, p0), q0);
    __m256i o_p2 = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_mullo_epi16(p3, _mm256_set1_epi16(3)), _mm256_slli_epi16(p2, 1)), _mm256_add_epi16(sum_p1_q0, v4)), 3);
    __m256i o_p1 = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_slli_epi16(p3, 1), p2), _mm256_add_epi16(_mm256_add_epi16(p1, sum_p1_q0), _mm256_add_epi16(q1, v4))), 3);
    __m256i mid = _mm256_add_epi16(_mm256_add_epi16(p2, sum_p1_q0), _mm256_add_epi16(q1, q2));
    __m256i o_p0 = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(p3, _mm256_add_epi16(mid, p0)), v4), 3);
    __m256i o_q0 = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(q3, _mm256_add_epi16(mid, q0)), v4), 3);
    __m256i sum_q1_p0 = _mm256_add_epi16(_mm256_add_epi16(p0, q0), q1);
    __m256i o_q1 = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_slli_epi16(q3, 1), q2), _mm256_add_epi16(_mm256_add_epi16(q1, sum_q1_p0), _mm256_add_epi16(p1, v4))), 3);
    __m256i o_q2 = _mm256_srli_epi16(_mm256_add_epi16(_mm256_add_epi16(_mm256_mullo_epi16(q3, _mm256_set1_epi16(3)), _mm256_slli_epi16(q2, 1)), _mm256_add_epi16(sum_q1_p0, v4)), 3);

    __m128i r_p2 = _mm_packus_epi16(_mm256_castsi256_si128(o_p2), _mm256_extracti128_si256(o_p2, 1));
    __m128i r_p1 = _mm_packus_epi16(_mm256_castsi256_si128(o_p1), _mm256_extracti128_si256(o_p1, 1));
    __m128i r_p0 = _mm_packus_epi16(_mm256_castsi256_si128(o_p0), _mm256_extracti128_si256(o_p0, 1));
    __m128i r_q0 = _mm_packus_epi16(_mm256_castsi256_si128(o_q0), _mm256_extracti128_si256(o_q0, 1));
    __m128i r_q1 = _mm_packus_epi16(_mm256_castsi256_si128(o_q1), _mm256_extracti128_si256(o_q1, 1));
    __m128i r_q2 = _mm_packus_epi16(_mm256_castsi256_si128(o_q2), _mm256_extracti128_si256(o_q2, 1));
    *np2 = _mm_blendv_epi8(*np2, r_p2, mask8_8);
    *np1 = _mm_blendv_epi8(*np1, r_p1, mask8_8);
    *np0 = _mm_blendv_epi8(*np0, r_p0, mask8_8);
    *nq0 = _mm_blendv_epi8(*nq0, r_q0, mask8_8);
    *nq1 = _mm_blendv_epi8(*nq1, r_q1, mask8_8);
    *nq2 = _mm_blendv_epi8(*nq2, r_q2, mask8_8);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_lf_f16_only_16_avx2(
    const __m128i p8[8], const __m128i q8[8], __m128i f5_8, __m128i np8[8], __m128i nq8[8]) {
    __m256i win[16];
    for (int i = 0; i < 8; i++) {
        win[i] = _mm256_cvtepu8_epi16(p8[i]);
        win[8 + i] = _mm256_cvtepu8_epi16(q8[i]);
    }
    const __m256i v8 = _mm256_set1_epi16(8);
    __m256i s_base = _mm256_add_epi16(v8, _mm256_sub_epi16(_mm256_slli_epi16(win[0], 3), win[0]));
    for (int k = 1; k <= 8; k++) s_base = _mm256_add_epi16(s_base, win[k]);
    for (int u = 1; u < 15; u++) {
        __m256i s = _mm256_add_epi16(s_base, win[u]);
        __m256i res16 = _mm256_srli_epi16(s, 4);
        __m128i res8 = _mm_packus_epi16(_mm256_castsi256_si128(res16), _mm256_extracti128_si256(res16, 1));
        if (u < 8) np8[u] = _mm_blendv_epi8(np8[u], res8, f5_8);
        else nq8[u - 8] = _mm_blendv_epi8(nq8[u - 8], res8, f5_8);
        if (u < 14) {
            int drop_idx = (u - 7 < 0) ? 0 : (u - 7);
            int add_idx = (u + 8 > 15) ? 15 : (u + 8);
            s_base = _mm256_add_epi16(_mm256_sub_epi16(s_base, win[drop_idx]), win[add_idx]);
        }
    }
}

KTV_TARGET_AVX2
static inline int ktv_vp9_thr_u8_ok(int32_t mblim, int32_t lim, int32_t hev) {
    return (uint32_t)mblim < 255u && (uint32_t)lim < 255u && (uint32_t)hev < 255u;
}

KTV_TARGET_AVX2
static inline __m128i ktv_vp9_vec_u8x2(int32_t v0, int32_t v1) {
    return _mm_set_epi64x(
        (int64_t)(0x0101010101010101ULL * (uint64_t)(uint8_t)v1),
        (int64_t)(0x0101010101010101ULL * (uint64_t)(uint8_t)v0));
}

KTV_TARGET_AVX2
static inline __m256i ktv_vp9_vec_u8x4(int32_t v0, int32_t v1, int32_t v2, int32_t v3) {
    return _mm256_set_epi64x(
        (int64_t)(0x0101010101010101ULL * (uint64_t)(uint8_t)v3),
        (int64_t)(0x0101010101010101ULL * (uint64_t)(uint8_t)v2),
        (int64_t)(0x0101010101010101ULL * (uint64_t)(uint8_t)v1),
        (int64_t)(0x0101010101010101ULL * (uint64_t)(uint8_t)v0));
}

KTV_TARGET_AVX2 KTV_NOINLINE
static int ktv_vp9_lf_f4_u8_128_avx2(
    __m128i p[8], __m128i q[8], int32_t taps,
    __m128i f4_mask, __m128i mp6, __m128i mp7, __m128i mq0, __m128i mq1) {
    const __m128i zero = _mm_setzero_si128();
    const __m128i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m128i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];
    __m128i np[8], nq[8];
    for (int i = 0; i < 8; i++) { np[i] = p[i]; nq[i] = q[i]; }
    np[6] = mp6; np[7] = mp7; nq[0] = mq0; nq[1] = mq1;

    int mk = 2;
    __m128i f5_mask = zero;
    if (taps == 16) {
        __m128i f5 = _mm_max_epu8(ktv_vp8_absdiff_u8_128(p[3], p0), ktv_vp8_absdiff_u8_128(q[4], q0));
        f5 = _mm_max_epu8(f5, _mm_max_epu8(ktv_vp8_absdiff_u8_128(p[2], p0), ktv_vp8_absdiff_u8_128(q[5], q0)));
        f5 = _mm_max_epu8(f5, _mm_max_epu8(ktv_vp8_absdiff_u8_128(p[1], p0), ktv_vp8_absdiff_u8_128(q[6], q0)));
        f5 = _mm_max_epu8(f5, _mm_max_epu8(ktv_vp8_absdiff_u8_128(p[0], p0), ktv_vp8_absdiff_u8_128(q[7], q0)));
        f5_mask = _mm_and_si128(_mm_cmpeq_epi8(_mm_subs_epu8(f5, _mm_set1_epi8(1)), zero), f4_mask);
    }
    __m128i mask8 = _mm_andnot_si128(f5_mask, f4_mask);
    if (!_mm_testz_si128(mask8, mask8)) {
        ktv_vp9_lf_f8_only_16_avx2(p3, p2, p1, p0, q0, q1, q2, q3, mask8, &np[5], &np[6], &np[7], &nq[0], &nq[1], &nq[2]);
    }
    if (!_mm_testz_si128(f5_mask, f5_mask)) {
        mk = 3;
        ktv_vp9_lf_f16_only_16_avx2(p, q, f5_mask, np, nq);
    }
    for (int i = 0; i < 8; i++) { p[i] = np[i]; q[i] = nq[i]; }
    return mk;
}

KTV_TARGET_AVX2 KTV_NOINLINE
static int ktv_vp9_lf_filter_u8_128_v(
    __m128i p[8], __m128i q[8], int32_t taps, __m128i v_mblim, __m128i v_lim, __m128i v_hev, int32_t lanes_16) {
    const __m128i zero = _mm_setzero_si128();
    const __m128i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m128i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];

    __m128i flat_d = _mm_max_epu8(ktv_vp8_absdiff_u8_128(p3, p2), ktv_vp8_absdiff_u8_128(p2, p1));
    flat_d = _mm_max_epu8(flat_d, ktv_vp8_absdiff_u8_128(p1, p0));
    flat_d = _mm_max_epu8(flat_d, ktv_vp8_absdiff_u8_128(q3, q2));
    flat_d = _mm_max_epu8(flat_d, ktv_vp8_absdiff_u8_128(q2, q1));
    flat_d = _mm_max_epu8(flat_d, ktv_vp8_absdiff_u8_128(q1, q0));
    __m128i ok_lim = _mm_cmpeq_epi8(_mm_subs_epu8(flat_d, v_lim), zero);

    __m128i d0 = ktv_vp8_absdiff_u8_128(p0, q0);
    __m128i d1h = _mm_and_si128(_mm_srli_epi16(ktv_vp8_absdiff_u8_128(p1, q1), 1), _mm_set1_epi8(0x7f));
    __m128i edge_d = _mm_adds_epu8(_mm_adds_epu8(d0, d0), d1h);
    __m128i ok_mb = _mm_cmpeq_epi8(_mm_subs_epu8(edge_d, v_mblim), zero);
    __m128i active = _mm_and_si128(ok_lim, ok_mb);
    if (!lanes_16) active = _mm_and_si128(active, _mm_set_epi64x(0, -1LL));
    if (_mm_testz_si128(active, active)) return 0;

    __m128i f4_mask = zero;
    if (taps > 4) {
        __m128i f4 = _mm_max_epu8(ktv_vp8_absdiff_u8_128(p1, p0), ktv_vp8_absdiff_u8_128(q1, q0));
        f4 = _mm_max_epu8(f4, _mm_max_epu8(ktv_vp8_absdiff_u8_128(p2, p0), ktv_vp8_absdiff_u8_128(q2, q0)));
        f4 = _mm_max_epu8(f4, _mm_max_epu8(ktv_vp8_absdiff_u8_128(p3, p0), ktv_vp8_absdiff_u8_128(q3, q0)));
        f4_mask = _mm_and_si128(_mm_cmpeq_epi8(_mm_subs_epu8(f4, _mm_set1_epi8(1)), zero), active);
    }

    __m128i mask4 = _mm_andnot_si128(f4_mask, active);
    __m128i mp6 = p[6], mp7 = p[7], mq0 = q[0], mq1 = q[1];

    if (!_mm_testz_si128(mask4, mask4)) {
        const __m128i sign80 = _mm_set1_epi8((char)0x80);
        __m128i ps1 = _mm_xor_si128(p1, sign80), ps0 = _mm_xor_si128(p0, sign80);
        __m128i qs0 = _mm_xor_si128(q0, sign80), qs1 = _mm_xor_si128(q1, sign80);
        __m128i hev_d = _mm_max_epu8(ktv_vp8_absdiff_u8_128(p1, p0), ktv_vp8_absdiff_u8_128(q1, q0));
        __m128i hev = _mm_xor_si128(_mm_cmpeq_epi8(_mm_subs_epu8(hev_d, v_hev), zero), _mm_set1_epi8(-1));
        __m128i flt = _mm_and_si128(hev, _mm_subs_epi8(ps1, qs1));
        __m128i q0_sub_p0 = _mm_subs_epi8(qs0, ps0);
        flt = _mm_adds_epi8(_mm_adds_epi8(_mm_adds_epi8(flt, q0_sub_p0), q0_sub_p0), q0_sub_p0);
        __m128i f1_s = _mm_adds_epi8(flt, _mm_set1_epi8(4));
        __m128i f2_s = _mm_adds_epi8(flt, _mm_set1_epi8(3));
        __m128i f1 = _mm_sub_epi8(_mm_and_si128(_mm_srli_epi16(_mm_xor_si128(f1_s, sign80), 3), _mm_set1_epi8(0x1f)), _mm_set1_epi8(16));
        __m128i f2 = _mm_sub_epi8(_mm_and_si128(_mm_srli_epi16(_mm_xor_si128(f2_s, sign80), 3), _mm_set1_epi8(0x1f)), _mm_set1_epi8(16));
        __m128i o_q0 = _mm_xor_si128(_mm_subs_epi8(qs0, f1), sign80);
        __m128i o_p0 = _mm_xor_si128(_mm_adds_epi8(ps0, f2), sign80);
        __m128i fout = _mm_sub_epi8(_mm_avg_epu8(_mm_xor_si128(f1, sign80), zero), _mm_set1_epi8(64));
        __m128i o_q1 = _mm_xor_si128(_mm_subs_epi8(qs1, fout), sign80);
        __m128i o_p1 = _mm_xor_si128(_mm_adds_epi8(ps1, fout), sign80);
        __m128i outer_m = _mm_andnot_si128(hev, mask4);
        mp7 = _mm_blendv_epi8(mp7, o_p0, mask4);
        mq0 = _mm_blendv_epi8(mq0, o_q0, mask4);
        mp6 = _mm_blendv_epi8(mp6, o_p1, outer_m);
        mq1 = _mm_blendv_epi8(mq1, o_q1, outer_m);
    }

    if (_mm_testz_si128(f4_mask, f4_mask)) {
        p[6] = mp6; p[7] = mp7; q[0] = mq0; q[1] = mq1;
        return 1;
    }
    return ktv_vp9_lf_f4_u8_128_avx2(p, q, taps, f4_mask, mp6, mp7, mq0, mq1);
}

KTV_TARGET_AVX2 KTV_NOINLINE
static int ktv_vp9_lf_filter_u8_128_slow_avx2(
    __m128i p[8], __m128i q[8], int32_t taps,
    int32_t mb0, int32_t lm0, int32_t hv0, int32_t mb1, int32_t lm1, int32_t hv1) {
    __m256i pw[8], qw[8];
    for (int i = 0; i < 8; i++) {
        pw[i] = _mm256_cvtepu8_epi16(p[i]);
        qw[i] = _mm256_cvtepu8_epi16(q[i]);
    }
    int mk = ktv_vp9_lf_filter_16_vec_v(
        pw, qw, taps, ktv_vp9_vec_i16x2(mb0, mb1), ktv_vp9_vec_i16x2(lm0, lm1), ktv_vp9_vec_i16x2(hv0, hv1), 8);
    if (!mk) return 0;
    for (int i = 0; i < 8; i++) {
        __m128i lo = _mm256_castsi256_si128(pw[i]), hi = _mm256_extracti128_si256(pw[i], 1);
        p[i] = _mm_packus_epi16(lo, hi);
        lo = _mm256_castsi256_si128(qw[i]); hi = _mm256_extracti128_si256(qw[i], 1);
        q[i] = _mm_packus_epi16(lo, hi);
    }
    return mk;
}

KTV_TARGET_AVX2
static int ktv_vp9_lf_filter_u8_128_vec(
    __m128i p[8], __m128i q[8], int32_t taps,
    int32_t mb0, int32_t lm0, int32_t hv0, int32_t mb1, int32_t lm1, int32_t hv1) {
    if (!ktv_vp9_thr_u8_ok(mb0, lm0, hv0) || !ktv_vp9_thr_u8_ok(mb1, lm1, hv1)) {
        return ktv_vp9_lf_filter_u8_128_slow_avx2(p, q, taps, mb0, lm0, hv0, mb1, lm1, hv1);
    }
    return ktv_vp9_lf_filter_u8_128_v(
        p, q, taps, ktv_vp9_vec_u8x2(mb0, mb1), ktv_vp9_vec_u8x2(lm0, lm1), ktv_vp9_vec_u8x2(hv0, hv1), 1);
}

KTV_TARGET_AVX2 KTV_NOINLINE
static int ktv_vp9_lf_filter_u8_256_slow_avx2(
    __m256i p[8], __m256i q[8], int32_t taps,
    int32_t mb0, int32_t lm0, int32_t hv0, int32_t mb1, int32_t lm1, int32_t hv1,
    int32_t mb2, int32_t lm2, int32_t hv2, int32_t mb3, int32_t lm3, int32_t hv3) {
    __m128i plo[8], qlo[8], phi[8], qhi[8];
    for (int i = 0; i < 8; i++) {
        plo[i] = _mm256_castsi256_si128(p[i]);
        qlo[i] = _mm256_castsi256_si128(q[i]);
        phi[i] = _mm256_extracti128_si256(p[i], 1);
        qhi[i] = _mm256_extracti128_si256(q[i], 1);
    }
    int r0 = ktv_vp9_lf_filter_u8_128_vec(plo, qlo, taps, mb0, lm0, hv0, mb1, lm1, hv1);
    int r1 = ktv_vp9_lf_filter_u8_128_vec(phi, qhi, taps, mb2, lm2, hv2, mb3, lm3, hv3);
    int mk = r0 > r1 ? r0 : r1;
    if (!mk) return 0;
    for (int i = 0; i < 8; i++) {
        p[i] = _mm256_inserti128_si256(_mm256_castsi128_si256(plo[i]), phi[i], 1);
        q[i] = _mm256_inserti128_si256(_mm256_castsi128_si256(qlo[i]), qhi[i], 1);
    }
    return mk;
}

KTV_TARGET_AVX2 KTV_NOINLINE
static int ktv_vp9_lf_f4_u8_256_avx2(
    __m256i p[8], __m256i q[8], int32_t taps,
    __m256i f4_mask, __m256i mp6, __m256i mp7, __m256i mq0, __m256i mq1) {
    const __m256i zero = _mm256_setzero_si256();
    const __m256i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m256i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];
    __m256i np[8], nq[8];
    for (int i = 0; i < 8; i++) { np[i] = p[i]; nq[i] = q[i]; }
    np[6] = mp6; np[7] = mp7; nq[0] = mq0; nq[1] = mq1;

    int mk = 2;
    __m256i f5_mask = zero;
    if (taps == 16) {
        __m256i f5 = _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p[3], p0), ktv_vp9_absdiff_u8_256(q[4], q0));
        f5 = _mm256_max_epu8(f5, _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p[2], p0), ktv_vp9_absdiff_u8_256(q[5], q0)));
        f5 = _mm256_max_epu8(f5, _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p[1], p0), ktv_vp9_absdiff_u8_256(q[6], q0)));
        f5 = _mm256_max_epu8(f5, _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p[0], p0), ktv_vp9_absdiff_u8_256(q[7], q0)));
        f5_mask = _mm256_and_si256(_mm256_cmpeq_epi8(_mm256_subs_epu8(f5, _mm256_set1_epi8(1)), zero), f4_mask);
    }
    __m256i mask8 = _mm256_andnot_si256(f5_mask, f4_mask);
    __m128i m8_lo = _mm256_castsi256_si128(mask8);
    __m128i m8_hi = _mm256_extracti128_si256(mask8, 1);
    if (!_mm_testz_si128(m8_lo, m8_lo)) {
        __m128i np5 = _mm256_castsi256_si128(np[5]), np6 = _mm256_castsi256_si128(np[6]), np7 = _mm256_castsi256_si128(np[7]);
        __m128i nq0 = _mm256_castsi256_si128(nq[0]), nq1 = _mm256_castsi256_si128(nq[1]), nq2 = _mm256_castsi256_si128(nq[2]);
        ktv_vp9_lf_f8_only_16_avx2(
            _mm256_castsi256_si128(p3), _mm256_castsi256_si128(p2), _mm256_castsi256_si128(p1), _mm256_castsi256_si128(p0),
            _mm256_castsi256_si128(q0), _mm256_castsi256_si128(q1), _mm256_castsi256_si128(q2), _mm256_castsi256_si128(q3),
            m8_lo, &np5, &np6, &np7, &nq0, &nq1, &nq2);
        np[5] = _mm256_inserti128_si256(np[5], np5, 0); np[6] = _mm256_inserti128_si256(np[6], np6, 0); np[7] = _mm256_inserti128_si256(np[7], np7, 0);
        nq[0] = _mm256_inserti128_si256(nq[0], nq0, 0); nq[1] = _mm256_inserti128_si256(nq[1], nq1, 0); nq[2] = _mm256_inserti128_si256(nq[2], nq2, 0);
    }
    if (!_mm_testz_si128(m8_hi, m8_hi)) {
        __m128i np5 = _mm256_extracti128_si256(np[5], 1), np6 = _mm256_extracti128_si256(np[6], 1), np7 = _mm256_extracti128_si256(np[7], 1);
        __m128i nq0 = _mm256_extracti128_si256(nq[0], 1), nq1 = _mm256_extracti128_si256(nq[1], 1), nq2 = _mm256_extracti128_si256(nq[2], 1);
        ktv_vp9_lf_f8_only_16_avx2(
            _mm256_extracti128_si256(p3, 1), _mm256_extracti128_si256(p2, 1), _mm256_extracti128_si256(p1, 1), _mm256_extracti128_si256(p0, 1),
            _mm256_extracti128_si256(q0, 1), _mm256_extracti128_si256(q1, 1), _mm256_extracti128_si256(q2, 1), _mm256_extracti128_si256(q3, 1),
            m8_hi, &np5, &np6, &np7, &nq0, &nq1, &nq2);
        np[5] = _mm256_inserti128_si256(np[5], np5, 1); np[6] = _mm256_inserti128_si256(np[6], np6, 1); np[7] = _mm256_inserti128_si256(np[7], np7, 1);
        nq[0] = _mm256_inserti128_si256(nq[0], nq0, 1); nq[1] = _mm256_inserti128_si256(nq[1], nq1, 1); nq[2] = _mm256_inserti128_si256(nq[2], nq2, 1);
    }
    if (!_mm256_testz_si256(f5_mask, f5_mask)) {
        mk = 3;
        __m128i f5_lo = _mm256_castsi256_si128(f5_mask);
        if (!_mm_testz_si128(f5_lo, f5_lo)) {
            __m128i plo[8], qlo[8], nplo[8], nqlo[8];
            for (int i = 0; i < 8; i++) {
                plo[i] = _mm256_castsi256_si128(p[i]); qlo[i] = _mm256_castsi256_si128(q[i]);
                nplo[i] = _mm256_castsi256_si128(np[i]); nqlo[i] = _mm256_castsi256_si128(nq[i]);
            }
            ktv_vp9_lf_f16_only_16_avx2(plo, qlo, f5_lo, nplo, nqlo);
            for (int i = 1; i < 8; i++) np[i] = _mm256_inserti128_si256(np[i], nplo[i], 0);
            for (int i = 0; i < 7; i++) nq[i] = _mm256_inserti128_si256(nq[i], nqlo[i], 0);
        }
        __m128i f5_hi = _mm256_extracti128_si256(f5_mask, 1);
        if (!_mm_testz_si128(f5_hi, f5_hi)) {
            __m128i phi[8], qhi[8], nphi[8], nqhi[8];
            for (int i = 0; i < 8; i++) {
                phi[i] = _mm256_extracti128_si256(p[i], 1); qhi[i] = _mm256_extracti128_si256(q[i], 1);
                nphi[i] = _mm256_extracti128_si256(np[i], 1); nqhi[i] = _mm256_extracti128_si256(nq[i], 1);
            }
            ktv_vp9_lf_f16_only_16_avx2(phi, qhi, f5_hi, nphi, nqhi);
            for (int i = 1; i < 8; i++) np[i] = _mm256_inserti128_si256(np[i], nphi[i], 1);
            for (int i = 0; i < 7; i++) nq[i] = _mm256_inserti128_si256(nq[i], nqhi[i], 1);
        }
    }
    for (int i = 0; i < 8; i++) { p[i] = np[i]; q[i] = nq[i]; }
    return mk;
}

KTV_TARGET_AVX2
static int ktv_vp9_lf_filter_u8_256_vec(
    __m256i p[8], __m256i q[8], int32_t taps,
    int32_t mb0, int32_t lm0, int32_t hv0, int32_t mb1, int32_t lm1, int32_t hv1,
    int32_t mb2, int32_t lm2, int32_t hv2, int32_t mb3, int32_t lm3, int32_t hv3) {
    if (!ktv_vp9_thr_u8_ok(mb0, lm0, hv0) || !ktv_vp9_thr_u8_ok(mb1, lm1, hv1) ||
        !ktv_vp9_thr_u8_ok(mb2, lm2, hv2) || !ktv_vp9_thr_u8_ok(mb3, lm3, hv3)) {
        return ktv_vp9_lf_filter_u8_256_slow_avx2(p, q, taps, mb0, lm0, hv0, mb1, lm1, hv1, mb2, lm2, hv2, mb3, lm3, hv3);
    }

    const __m256i v_lim = ktv_vp9_vec_u8x4(lm0, lm1, lm2, lm3);
    const __m256i v_mblim = ktv_vp9_vec_u8x4(mb0, mb1, mb2, mb3);
    const __m256i v_hev = ktv_vp9_vec_u8x4(hv0, hv1, hv2, hv3);
    const __m256i zero = _mm256_setzero_si256();
    const __m256i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m256i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];

    __m256i flat_d = _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p3, p2), ktv_vp9_absdiff_u8_256(p2, p1));
    flat_d = _mm256_max_epu8(flat_d, ktv_vp9_absdiff_u8_256(p1, p0));
    flat_d = _mm256_max_epu8(flat_d, ktv_vp9_absdiff_u8_256(q3, q2));
    flat_d = _mm256_max_epu8(flat_d, ktv_vp9_absdiff_u8_256(q2, q1));
    flat_d = _mm256_max_epu8(flat_d, ktv_vp9_absdiff_u8_256(q1, q0));
    __m256i ok_lim = _mm256_cmpeq_epi8(_mm256_subs_epu8(flat_d, v_lim), zero);

    __m256i d0 = ktv_vp9_absdiff_u8_256(p0, q0);
    __m256i d1h = _mm256_and_si256(_mm256_srli_epi16(ktv_vp9_absdiff_u8_256(p1, q1), 1), _mm256_set1_epi8(0x7f));
    __m256i edge_d = _mm256_adds_epu8(_mm256_adds_epu8(d0, d0), d1h);
    __m256i ok_mb = _mm256_cmpeq_epi8(_mm256_subs_epu8(edge_d, v_mblim), zero);
    __m256i active = _mm256_and_si256(ok_lim, ok_mb);
    if (_mm256_testz_si256(active, active)) return 0;

    __m256i f4_mask = zero;
    if (taps > 4) {
        __m256i f4 = _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p1, p0), ktv_vp9_absdiff_u8_256(q1, q0));
        f4 = _mm256_max_epu8(f4, _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p2, p0), ktv_vp9_absdiff_u8_256(q2, q0)));
        f4 = _mm256_max_epu8(f4, _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p3, p0), ktv_vp9_absdiff_u8_256(q3, q0)));
        f4_mask = _mm256_and_si256(_mm256_cmpeq_epi8(_mm256_subs_epu8(f4, _mm256_set1_epi8(1)), zero), active);
    }

    __m256i mask4 = _mm256_andnot_si256(f4_mask, active);
    __m256i mp6 = p[6], mp7 = p[7], mq0 = q[0], mq1 = q[1];

    if (!_mm256_testz_si256(mask4, mask4)) {
        const __m256i sign80 = _mm256_set1_epi8((char)0x80);
        __m256i ps1 = _mm256_xor_si256(p1, sign80), ps0 = _mm256_xor_si256(p0, sign80);
        __m256i qs0 = _mm256_xor_si256(q0, sign80), qs1 = _mm256_xor_si256(q1, sign80);
        __m256i hev_d = _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p1, p0), ktv_vp9_absdiff_u8_256(q1, q0));
        __m256i hev = _mm256_xor_si256(_mm256_cmpeq_epi8(_mm256_subs_epu8(hev_d, v_hev), zero), _mm256_set1_epi8(-1));
        __m256i flt = _mm256_and_si256(hev, _mm256_subs_epi8(ps1, qs1));
        __m256i q0_sub_p0 = _mm256_subs_epi8(qs0, ps0);
        flt = _mm256_adds_epi8(_mm256_adds_epi8(_mm256_adds_epi8(flt, q0_sub_p0), q0_sub_p0), q0_sub_p0);
        __m256i f1_s = _mm256_adds_epi8(flt, _mm256_set1_epi8(4));
        __m256i f2_s = _mm256_adds_epi8(flt, _mm256_set1_epi8(3));
        __m256i f1 = _mm256_sub_epi8(_mm256_and_si256(_mm256_srli_epi16(_mm256_xor_si256(f1_s, sign80), 3), _mm256_set1_epi8(0x1f)), _mm256_set1_epi8(16));
        __m256i f2 = _mm256_sub_epi8(_mm256_and_si256(_mm256_srli_epi16(_mm256_xor_si256(f2_s, sign80), 3), _mm256_set1_epi8(0x1f)), _mm256_set1_epi8(16));
        __m256i o_q0 = _mm256_xor_si256(_mm256_subs_epi8(qs0, f1), sign80);
        __m256i o_p0 = _mm256_xor_si256(_mm256_adds_epi8(ps0, f2), sign80);
        __m256i fout = _mm256_sub_epi8(_mm256_avg_epu8(_mm256_xor_si256(f1, sign80), zero), _mm256_set1_epi8(64));
        __m256i o_q1 = _mm256_xor_si256(_mm256_subs_epi8(qs1, fout), sign80);
        __m256i o_p1 = _mm256_xor_si256(_mm256_adds_epi8(ps1, fout), sign80);
        __m256i outer_m = _mm256_andnot_si256(hev, mask4);
        mp7 = _mm256_blendv_epi8(mp7, o_p0, mask4);
        mq0 = _mm256_blendv_epi8(mq0, o_q0, mask4);
        mp6 = _mm256_blendv_epi8(mp6, o_p1, outer_m);
        mq1 = _mm256_blendv_epi8(mq1, o_q1, outer_m);
    }

    if (_mm256_testz_si256(f4_mask, f4_mask)) {
        p[6] = mp6; p[7] = mp7; q[0] = mq0; q[1] = mq1;
        return 1;
    }
    return ktv_vp9_lf_f4_u8_256_avx2(p, q, taps, f4_mask, mp6, mp7, mq0, mq1);
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge32_u8_vec_avx2(
    uint8_t *buf, int64_t off, int64_t step, int32_t taps,
    int32_t mb0, int32_t lm0, int32_t hv0, int32_t mb1, int32_t lm1, int32_t hv1,
    int32_t mb2, int32_t lm2, int32_t hv2, int32_t mb3, int32_t lm3, int32_t hv3) {
    __m256i p[8], q[8];
    uint8_t *ptr = buf + off;
    if (taps == 16) {
        for (int i = 0; i < 8; i++) {
            p[i] = _mm256_loadu_si256((const __m256i *)(ptr + (i - 8) * step));
            q[i] = _mm256_loadu_si256((const __m256i *)(ptr + i * step));
        }
        int mk = ktv_vp9_lf_filter_u8_256_vec(p, q, 16, mb0, lm0, hv0, mb1, lm1, hv1, mb2, lm2, hv2, mb3, lm3, hv3);
        if (!mk) return;
        if (mk == 1) {
            _mm256_storeu_si256((__m256i *)(ptr - 2 * step), p[6]);
            _mm256_storeu_si256((__m256i *)(ptr - 1 * step), p[7]);
            _mm256_storeu_si256((__m256i *)(ptr + 0 * step), q[0]);
            _mm256_storeu_si256((__m256i *)(ptr + 1 * step), q[1]);
        } else if (mk == 2) {
            for (int i = 5; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 3; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
        } else {
            for (int i = 1; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 7; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
        }
    } else {
        for (int i = 0; i < 4; i++) p[i] = q[i + 4] = _mm256_setzero_si256();
        for (int i = 4; i < 8; i++) p[i] = _mm256_loadu_si256((const __m256i *)(ptr + (i - 8) * step));
        for (int i = 0; i < 4; i++) q[i] = _mm256_loadu_si256((const __m256i *)(ptr + i * step));
        int mk = ktv_vp9_lf_filter_u8_256_vec(p, q, taps, mb0, lm0, hv0, mb1, lm1, hv1, mb2, lm2, hv2, mb3, lm3, hv3);
        if (!mk) return;
        if (mk == 1) {
            _mm256_storeu_si256((__m256i *)(ptr - 2 * step), p[6]);
            _mm256_storeu_si256((__m256i *)(ptr - 1 * step), p[7]);
            _mm256_storeu_si256((__m256i *)(ptr + 0 * step), q[0]);
            _mm256_storeu_si256((__m256i *)(ptr + 1 * step), q[1]);
        } else {
            for (int i = 5; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 3; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
        }
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge16_u8_vec_avx2(
    uint8_t *buf, int64_t off, int64_t step, int32_t taps,
    int32_t mb0, int32_t lm0, int32_t hv0, int32_t mb1, int32_t lm1, int32_t hv1) {
    __m128i p[8], q[8];
    uint8_t *ptr = buf + off;
    if (taps == 16) {
        for (int i = 0; i < 8; i++) {
            p[i] = _mm_loadu_si128((const __m128i *)(ptr + (i - 8) * step));
            q[i] = _mm_loadu_si128((const __m128i *)(ptr + i * step));
        }
        int mk = ktv_vp9_lf_filter_u8_128_vec(p, q, 16, mb0, lm0, hv0, mb1, lm1, hv1);
        if (!mk) return;
        if (mk == 1) {
            _mm_storeu_si128((__m128i *)(ptr - 2 * step), p[6]);
            _mm_storeu_si128((__m128i *)(ptr - 1 * step), p[7]);
            _mm_storeu_si128((__m128i *)(ptr + 0 * step), q[0]);
            _mm_storeu_si128((__m128i *)(ptr + 1 * step), q[1]);
        } else if (mk == 2) {
            for (int i = 5; i < 8; i++) _mm_storeu_si128((__m128i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 3; i++) _mm_storeu_si128((__m128i *)(ptr + i * step), q[i]);
        } else {
            for (int i = 1; i < 8; i++) _mm_storeu_si128((__m128i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 7; i++) _mm_storeu_si128((__m128i *)(ptr + i * step), q[i]);
        }
    } else {
        for (int i = 0; i < 4; i++) p[i] = q[i + 4] = _mm_setzero_si128();
        for (int i = 4; i < 8; i++) p[i] = _mm_loadu_si128((const __m128i *)(ptr + (i - 8) * step));
        for (int i = 0; i < 4; i++) q[i] = _mm_loadu_si128((const __m128i *)(ptr + i * step));
        int mk = ktv_vp9_lf_filter_u8_128_vec(p, q, taps, mb0, lm0, hv0, mb1, lm1, hv1);
        if (!mk) return;
        if (mk == 1) {
            _mm_storeu_si128((__m128i *)(ptr - 2 * step), p[6]);
            _mm_storeu_si128((__m128i *)(ptr - 1 * step), p[7]);
            _mm_storeu_si128((__m128i *)(ptr + 0 * step), q[0]);
            _mm_storeu_si128((__m128i *)(ptr + 1 * step), q[1]);
        } else {
            for (int i = 5; i < 8; i++) _mm_storeu_si128((__m128i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 3; i++) _mm_storeu_si128((__m128i *)(ptr + i * step), q[i]);
        }
    }
}

KTV_TARGET_AVX2 KTV_NOINLINE
static int ktv_vp9_lf_edge_u8_filt(
    __m128i p[8], __m128i q[8], int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr,
    __m128i v_mb, __m128i v_lm, __m128i v_hv, int32_t fast) {
    return fast
        ? ktv_vp9_lf_filter_u8_128_v(p, q, taps, v_mb, v_lm, v_hv, 0)
        : ktv_vp9_lf_filter_u8_128_slow_avx2(p, q, taps, mblim, lim, hev_thr, 0, -1, 0);
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge_u8_avx2(
    uint8_t *buf, int64_t off, int64_t step, int64_t adv,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr) {
    const int32_t fast = ktv_vp9_thr_u8_ok(mblim, lim, hev_thr);
    const __m128i v_mb = _mm_set1_epi8((char)(uint8_t)mblim);
    const __m128i v_lm = _mm_set1_epi8((char)(uint8_t)lim);
    const __m128i v_hv = _mm_set1_epi8((char)(uint8_t)hev_thr);
    __m128i p[8], q[8];
    uint8_t *ptr = buf + off;
    if (adv == 1) {
        if (taps == 16) {
            for (int i = 0; i < 8; i++) {
                p[i] = _mm_loadl_epi64((const __m128i *)(ptr + (i - 8) * step));
                q[i] = _mm_loadl_epi64((const __m128i *)(ptr + i * step));
            }
            if (!ktv_vp9_lf_edge_u8_filt(p, q, 16, mblim, lim, hev_thr, v_mb, v_lm, v_hv, fast)) return;
            for (int i = 1; i < 8; i++) _mm_storel_epi64((__m128i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 7; i++) _mm_storel_epi64((__m128i *)(ptr + i * step), q[i]);
        } else {
            for (int i = 0; i < 4; i++) p[i] = q[i + 4] = _mm_setzero_si128();
            for (int i = 4; i < 8; i++) p[i] = _mm_loadl_epi64((const __m128i *)(ptr + (i - 8) * step));
            for (int i = 0; i < 4; i++) q[i] = _mm_loadl_epi64((const __m128i *)(ptr + i * step));
            if (!ktv_vp9_lf_edge_u8_filt(p, q, taps, mblim, lim, hev_thr, v_mb, v_lm, v_hv, fast)) return;
            for (int i = 5; i < 8; i++) _mm_storel_epi64((__m128i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 3; i++) _mm_storel_epi64((__m128i *)(ptr + i * step), q[i]);
        }
        return;
    }

    if (taps == 16) {
        {
            __m128i pr[8];
            for (int r = 0; r < 8; r++) pr[r] = _mm_loadl_epi64((const __m128i *)(ptr + r * adv - 8));
            ktv_transpose_8x8_u8(pr, p);
        }
        {
            __m128i qr[8];
            for (int r = 0; r < 8; r++) qr[r] = _mm_loadl_epi64((const __m128i *)(ptr + r * adv));
            ktv_transpose_8x8_u8(qr, q);
        }
        if (!ktv_vp9_lf_edge_u8_filt(p, q, 16, mblim, lim, hev_thr, v_mb, v_lm, v_hv, fast)) return;
        __m128i pr[8];
        ktv_transpose_8x8_u8(p, pr);
        for (int r = 0; r < 8; r++) _mm_storel_epi64((__m128i *)(ptr + r * adv - 8), pr[r]);
        ktv_transpose_8x8_u8(q, pr);
        for (int r = 0; r < 8; r++) _mm_storel_epi64((__m128i *)(ptr + r * adv), pr[r]);
    } else {
        __m128i blk_r[8], blk_c[8];
        for (int r = 0; r < 8; r++) blk_r[r] = _mm_loadl_epi64((const __m128i *)(ptr + r * adv - 4));
        ktv_transpose_8x8_u8(blk_r, blk_c);
        for (int i = 0; i < 4; i++) {
            p[i] = _mm_setzero_si128();
            p[4 + i] = blk_c[i];
            q[i] = blk_c[4 + i];
            q[4 + i] = _mm_setzero_si128();
        }
        if (!ktv_vp9_lf_edge_u8_filt(p, q, taps, mblim, lim, hev_thr, v_mb, v_lm, v_hv, fast)) return;
        for (int i = 0; i < 4; i++) { blk_c[i] = p[4 + i]; blk_c[4 + i] = q[i]; }
        ktv_transpose_8x8_u8(blk_c, blk_r);
        for (int r = 0; r < 8; r++) _mm_storel_epi64((__m128i *)(ptr + r * adv - 4), blk_r[r]);
    }
}

#endif

void ktv_vp9_lf_edge_n_u8(
    ktv_bytes_rw buf, int64_t off, int64_t step, int64_t adv,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr) {
    if (!buf.data || buf.len <= 0 || step <= 0 || adv <= 0) return;
    if (taps != 4 && taps != 8 && taps != 16) return;
    int64_t half = (taps == 16) ? 8 : 4;
    int64_t back = 0;
    if (!ktv_mul_i64_ok(half, step, &back) || off < back) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2)) {
        int64_t a7 = 0, st = 0, tail = 0, max_idx = 0;
        if ((adv == 1 || step == 1) &&
            ktv_mul_i64_ok(7, adv, &a7) && ktv_mul_i64_ok(half - 1, step, &st) &&
            ktv_add_i64_ok(a7, st, &tail) && ktv_add_i64_ok(off, tail, &max_idx) &&
            max_idx < buf.len) {
            ktv_vp9_lf_edge_u8_avx2(buf.data, off, step, adv, taps, mblim, lim, hev_thr);
            return;
        }
    }
#endif
    ktv_vp9_lf_edge_u8_scalar(buf.data, buf.len, off, step, adv, taps, mblim, lim, hev_thr);
}

// ============================================================================
// VP9 Zero-Copy Shared Frame & Wavefront Loopfilter MT Context
// ============================================================================

#define KTV_VP9_MT_MAX_CTX 8

typedef struct {
    int32_t in_use;
    const uint16_t *pool_y;
    const uint16_t *pool_u;
    const uint16_t *pool_v;
    int64_t pool_y_len;
    int64_t pool_u_len;
    int64_t pool_v_len;
    const uint8_t *pool_y8;
    const uint8_t *pool_u8;
    const uint8_t *pool_v8;
    int64_t pool_y8_len;
    int64_t pool_u8_len;
    int64_t pool_v8_len;
    int64_t y_slot_cap;
    int64_t uv_slot_cap;
    int64_t cur_slot;
    int64_t slot_y_stride[10];
    int64_t slot_uv_stride[10];
    uint16_t *dst_y;
    uint16_t *dst_u;
    uint16_t *dst_v;
    int64_t dst_y_len;
    int64_t dst_u_len;
    int64_t dst_v_len;
    uint8_t *dst_y8;
    uint8_t *dst_u8;
    uint8_t *dst_v8;
    int64_t dst_y8_len;
    int64_t dst_u8_len;
    int64_t dst_v8_len;
    const uint8_t *full_coef;
    int64_t full_coef_len;
    const uint8_t *prev_seg;
    uint8_t *cur_seg;
    int64_t seg_len;
    uint32_t *pool_mv0;
    uint32_t *pool_mv1;
    uint8_t *pool_mv_ref;
    int64_t mv_pool_len;
    int64_t mv_slot_cap;
    int64_t mi_rows;
    int64_t mi_cols;
    int32_t *mi_grid;
    int64_t mi_grid_len;
    uint16_t *lf_masks_u16_rw;
    int64_t lf_masks_u16_len;
    int64_t lf_sb_rows;
    int64_t lf_sb_cols;
    int64_t lf_mi_rows;
    int32_t lf_ssx;
    int32_t lf_ssy;
    int32_t lf_bd;
    int32_t lf_lim[64];
    int32_t lf_mblim[64];
    int32_t lf_hev[64];
    const uint16_t *lf_masks_u16;
    int64_t lf_masks_len;
    volatile int32_t lf_next_row;
    volatile int32_t lf_plane_role;
    volatile int32_t lf_done[256 * 16];
    const uint8_t *tile_src;
    int64_t tile_src_len;
    int64_t tile_starts[64];
    int64_t tile_ends[64];
    int32_t tile_order[64];
    int32_t tile_cols;
    volatile int32_t next_tile;
    volatile int32_t tile_err;
    int32_t fused_n_threads;
    int32_t fused_do_lf;
    int32_t fused_do_exp;
    volatile int32_t fused_bar_count;
    volatile int32_t fused_bar2_count;
    volatile int32_t fused_waiters;
#if defined(_WIN32)
    SRWLOCK fused_lock;
    CONDITION_VARIABLE fused_cv;
#endif
    int32_t exp_bd;
    int64_t exp_w;
    int64_t exp_h;
    int64_t exp_cw;
    int64_t exp_ch;
    int64_t exp_dst_ys;
    int64_t exp_dst_uvs;
    uint8_t *exp_dst_y;
    uint8_t *exp_dst_u;
    uint8_t *exp_dst_v;
    int64_t exp_dst_y_len;
    int64_t exp_dst_u_len;
    int64_t exp_dst_v_len;
    volatile int32_t exp_next_chunk;
    int32_t exp_y_chunks;
    int32_t exp_c_chunks;
    int32_t exp_total_chunks;
} ktv_vp9_mt_ctx;

static inline void ktv_vp9_load_lf_mask(const uint16_t *src_u16, uint64_t out[18]) {
    memcpy(out, src_u16, 18 * sizeof(uint64_t));
}

static ktv_vp9_mt_ctx g_vp9_mt_ctxs[KTV_VP9_MT_MAX_CTX];
static volatile int32_t g_vp9_mt_lock = 0;

static inline void ktv_vp9_mt_spin_lock(void) {
    while (__atomic_exchange_n(&g_vp9_mt_lock, 1, __ATOMIC_ACQUIRE) != 0) {}
}

static inline void ktv_vp9_mt_spin_unlock(void) {
    __atomic_store_n(&g_vp9_mt_lock, 0, __ATOMIC_RELEASE);
}

int64_t ktv_vp9_mt_alloc_ctx(void) {
    ktv_vp9_mt_spin_lock();
    int64_t found = -1;
    for (int64_t i = 0; i < KTV_VP9_MT_MAX_CTX; i++) {
        if (!g_vp9_mt_ctxs[i].in_use) {
            memset(&g_vp9_mt_ctxs[i], 0, sizeof(ktv_vp9_mt_ctx));
#if defined(_WIN32)
            InitializeSRWLock(&g_vp9_mt_ctxs[i].fused_lock);
            InitializeConditionVariable(&g_vp9_mt_ctxs[i].fused_cv);
#endif
            __atomic_store_n(&g_vp9_mt_ctxs[i].in_use, 1, __ATOMIC_RELEASE);
            found = i;
            break;
        }
    }
    ktv_vp9_mt_spin_unlock();
    return found;
}

void ktv_vp9_mt_free_ctx(int64_t id) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX) return;
    ktv_vp9_mt_spin_lock();
    __atomic_store_n(&g_vp9_mt_ctxs[id].in_use, 0, __ATOMIC_SEQ_CST);
    memset(&g_vp9_mt_ctxs[id], 0, sizeof(ktv_vp9_mt_ctx));
    ktv_vp9_mt_spin_unlock();
}

void ktv_vp9_mt_begin_frame(
    int64_t id,
    ktv_u16_rw pool_y, ktv_u16_rw pool_u, ktv_u16_rw pool_v,
    int64_t y_slot_cap, int64_t uv_slot_cap, int64_t cur_slot,
    ktv_i32_ro y_strides, ktv_i32_ro uv_strides) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return;
    if (!y_strides.data || !uv_strides.data || y_strides.len < 10 || uv_strides.len < 10) return;
    if (y_slot_cap <= 0 || uv_slot_cap <= 0) return;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    c->pool_y = pool_y.data; c->pool_y_len = pool_y.len;
    c->pool_u = pool_u.data; c->pool_u_len = pool_u.len;
    c->pool_v = pool_v.data; c->pool_v_len = pool_v.len;
    c->y_slot_cap = y_slot_cap;
    c->uv_slot_cap = uv_slot_cap;
    c->cur_slot = cur_slot;
    for (int i = 0; i < 10; i++) {
        c->slot_y_stride[i] = y_strides.data[i];
        c->slot_uv_stride[i] = uv_strides.data[i];
    }
    c->dst_y = NULL; c->dst_u = NULL; c->dst_v = NULL;
    c->dst_y_len = 0; c->dst_u_len = 0; c->dst_v_len = 0;
    c->dst_y8 = NULL; c->dst_u8 = NULL; c->dst_v8 = NULL;
    c->dst_y8_len = 0; c->dst_u8_len = 0; c->dst_v8_len = 0;
    if (cur_slot >= 0 && cur_slot < 10) {
        int64_t yo = 0, uvo = 0;
        if (ktv_mul_i64_ok(cur_slot, y_slot_cap, &yo) && ktv_mul_i64_ok(cur_slot, uv_slot_cap, &uvo)) {
            if (pool_y.data && ktv_span_bounds_ok(pool_y.len, yo, y_slot_cap)) {
                c->dst_y = pool_y.data + yo;
                c->dst_y_len = y_slot_cap;
            }
            if (pool_u.data && ktv_span_bounds_ok(pool_u.len, uvo, uv_slot_cap)) {
                c->dst_u = pool_u.data + uvo;
                c->dst_u_len = uv_slot_cap;
            }
            if (pool_v.data && ktv_span_bounds_ok(pool_v.len, uvo, uv_slot_cap)) {
                c->dst_v = pool_v.data + uvo;
                c->dst_v_len = uv_slot_cap;
            }
        }
    }
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

void ktv_vp9_mt_predict_inter_ref(
    int64_t id, int64_t plane, int64_t ref_slot, int64_t ref_w, int64_t ref_h,
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t px0, int64_t py0, int32_t flt, int32_t subpel_x, int32_t subpel_y,
    int64_t w, int64_t h, int32_t avg, int32_t bd) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || plane < 0 || plane > 2 || ref_slot < 0 || ref_slot >= 10) return;
    if (!dst.data || w <= 0 || h <= 0 || w > 64 || h > 64 || ref_w <= 0 || ref_h <= 0 || bd < 1 || bd > 16) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return;
    const uint16_t *rbase = (plane == 0) ? c->pool_y : ((plane == 1) ? c->pool_u : c->pool_v);
    int64_t rlen = (plane == 0) ? c->pool_y_len : ((plane == 1) ? c->pool_u_len : c->pool_v_len);
    int64_t rcap = (plane == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t rstride = (plane == 0) ? c->slot_y_stride[ref_slot] : c->slot_uv_stride[ref_slot];
    int64_t ro = 0;
    if (!rbase || rcap <= 0 || !ktv_mul_i64_ok(ref_slot, rcap, &ro)) return;
    if (!ktv_span_bounds_ok(rlen, ro, rcap) || !ktv_plane_bounds_ok(rcap, 0, rstride, ref_w, ref_h)) return;
    const int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    ktv_vp9_predict_unscaled_raw(
        rbase + ro, rstride, ref_w, ref_h,
        dst.data + dst_off, dst_stride, px0, py0, flt, subpel_x, subpel_y, w, h, avg, bd, use_avx2);
}

void ktv_vp9_mt_commit_tile_rect(
    int64_t id, int64_t plane,
    ktv_u16_ro src, int64_t src_stride,
    int64_t x0, int64_t w, int64_t h) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || plane < 0 || plane > 2 || !src.data || w <= 0 || h <= 0 || x0 < 0) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || c->cur_slot < 0 || c->cur_slot >= 10) return;
    uint16_t *dst_base = (plane == 0) ? c->dst_y : ((plane == 1) ? c->dst_u : c->dst_v);
    int64_t dst_len = (plane == 0) ? c->dst_y_len : ((plane == 1) ? c->dst_u_len : c->dst_v_len);
    int64_t dstride = (plane == 0) ? c->slot_y_stride[c->cur_slot] : c->slot_uv_stride[c->cur_slot];
    if (!dst_base) return;
    if (!ktv_plane_bounds_ok(dst_len, x0, dstride, w, h)) return;
    if (!ktv_plane_bounds_ok(src.len, x0, src_stride, w, h)) return;
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst_base + r * dstride + x0, src.data + r * src_stride + x0, (size_t)w * sizeof(uint16_t));
    }
}

static inline void ktv_vp9_lf_unit_ptr(
    uint16_t *buf, int64_t len, int64_t off, int64_t step, int64_t adv,
    uint32_t m16, uint32_t m8, uint32_t m4, uint32_t m4i,
    const ktv_vp9_mt_ctx *ctx, uint8_t lvl, int32_t bd, int32_t use_avx2) {
    (void)use_avx2;
    if (off < 0 || step <= 0 || adv <= 0) return;
    int32_t shift = bd - 8;
    int32_t li = lvl & 63;
    int32_t scale = 1 << shift;
    int32_t mb = ctx->lf_mblim[li] * scale;
    int32_t lm = ctx->lf_lim[li] * scale;
    int32_t hv = ctx->lf_hev[li] * scale;
    int32_t taps = (m16 != 0) ? 16 : ((m8 != 0) ? 8 : ((m4 != 0) ? 4 : 0));
    if (taps != 0) {
        int64_t half = (taps == 16) ? 8 : 4;
        int64_t back = 0;
        if (ktv_mul_i64_ok(half, step, &back) && off >= back) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
            int64_t a7 = 0, st = 0, tail = 0, max_idx = 0;
            if (use_avx2 && (adv == 1 || step == 1) &&
                ktv_mul_i64_ok(7, adv, &a7) && ktv_mul_i64_ok(half - 1, step, &st) &&
                ktv_add_i64_ok(a7, st, &tail) && ktv_add_i64_ok(off, tail, &max_idx) &&
                max_idx < len) {
                ktv_vp9_lf_edge_avx2(buf, off, step, adv, taps, mb, lm, hv, bd);
            } else
#endif
            {
                ktv_vp9_lf_edge_scalar(buf, len, off, step, adv, taps, mb, lm, hv, bd);
            }
        }
    }
    if (m16 == 0 && m4i != 0) {
        int64_t step4 = 0, o4 = 0;
        if (ktv_mul_i64_ok(4, step, &step4) && ktv_add_i64_ok(off, step4, &o4)) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
            int64_t a7 = 0, st = 0, tail = 0, max_idx = 0;
            if (use_avx2 && (adv == 1 || step == 1) &&
                ktv_mul_i64_ok(7, adv, &a7) && ktv_mul_i64_ok(3, step, &st) &&
                ktv_add_i64_ok(a7, st, &tail) && ktv_add_i64_ok(o4, tail, &max_idx) &&
                max_idx < len) {
                ktv_vp9_lf_edge_avx2(buf, o4, step, adv, 4, mb, lm, hv, bd);
            } else
#endif
            {
                ktv_vp9_lf_edge_scalar(buf, len, o4, step, adv, 4, mb, lm, hv, bd);
            }
        }
    }
}

#if KTV_X86
static inline int32_t ktv_vp9_unit_taps(uint32_t m16, uint32_t m8, uint32_t m4, int c) {
    uint32_t bit = 1u << c;
    if (m16 & bit) return 16;
    if (m8 & bit) return 8;
    if (m4 & bit) return 4;
    return 0;
}
#endif

static void ktv_vp9_lf_row_ptr(
    uint16_t *buf, int64_t len, int64_t off, int64_t step, int64_t adv, int64_t n_units,
    uint32_t m16, uint32_t m8, uint32_t m4, uint32_t m4i,
    const ktv_vp9_mt_ctx *ctx, const uint8_t *lfl, int32_t bd, int32_t use_avx2) {
    (void)n_units;
    uint32_t any = m16 | m8 | m4 | m4i;
    if (!any) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && adv == 1 && step > 0) {
        int32_t scale = 1 << (bd - 8);
        uint32_t m_edge = m16 | m8 | m4;
        for (int c = 0; m_edge && c < n_units;) {
            if (!((m_edge >> c) & 1u)) { c++; continue; }
            int32_t taps = ktv_vp9_unit_taps(m16, m8, m4, c);
            int32_t li0 = lfl[c] & 63;
            int64_t uoff = 0;
            if (taps != 0 && ktv_add_i64_ok(off, (int64_t)c * 8, &uoff)) {
                int64_t half = (taps == 16) ? 8 : 4;
                int64_t back = 0, st = 0, tail = 0, max_idx = 0;
                if (c + 1 < n_units && ktv_vp9_unit_taps(m16, m8, m4, c + 1) == taps &&
                    ktv_mul_i64_ok(half, step, &back) && uoff >= back &&
                    ktv_mul_i64_ok(half - 1, step, &st) && ktv_add_i64_ok(15, st, &tail) &&
                    ktv_add_i64_ok(uoff, tail, &max_idx) && max_idx < len) {
                    int32_t li1 = lfl[c + 1] & 63;
                    ktv_vp9_lf_edge16_u16_vec_avx2(
                        buf, uoff, step, taps,
                        ctx->lf_mblim[li0] * scale, ctx->lf_lim[li0] * scale, ctx->lf_hev[li0] * scale,
                        ctx->lf_mblim[li1] * scale, ctx->lf_lim[li1] * scale, ctx->lf_hev[li1] * scale, bd);
                    c += 2;
                    continue;
                }
                ktv_vp9_lf_unit_ptr(buf, len, uoff, step, adv, m16 & (1u << c), m8 & (1u << c), m4 & (1u << c), 0u, ctx, lfl[c], bd, use_avx2);
            }
            c++;
        }
        uint32_t rem_i = m4i & ~m16;
        for (int c = 0; rem_i && c < n_units;) {
            if (rem_i & (1u << c)) {
                int32_t li0 = lfl[c] & 63;
                int64_t uoff = 0, step4 = 0, o4 = 0, back = 0, st = 0, tail = 0, max_idx = 0;
                if (ktv_add_i64_ok(off, (int64_t)c * 8, &uoff) && ktv_mul_i64_ok(4, step, &step4) && ktv_add_i64_ok(uoff, step4, &o4)) {
                    if (c + 1 < n_units && (rem_i & (1u << (c + 1))) &&
                        ktv_mul_i64_ok(4, step, &back) && o4 >= back &&
                        ktv_mul_i64_ok(3, step, &st) && ktv_add_i64_ok(15, st, &tail) &&
                        ktv_add_i64_ok(o4, tail, &max_idx) && max_idx < len) {
                        int32_t li1 = lfl[c + 1] & 63;
                        ktv_vp9_lf_edge16_u16_vec_avx2(
                            buf, o4, step, 4,
                            ctx->lf_mblim[li0] * scale, ctx->lf_lim[li0] * scale, ctx->lf_hev[li0] * scale,
                            ctx->lf_mblim[li1] * scale, ctx->lf_lim[li1] * scale, ctx->lf_hev[li1] * scale, bd);
                        c += 2;
                        continue;
                    }
                    ktv_vp9_lf_unit_ptr(buf, len, uoff, step, adv, 0u, 0u, 0u, 1u << c, ctx, lfl[c], bd, use_avx2);
                }
            }
            c++;
        }
        return;
    }
#endif
    while (any) {
        int c = __builtin_ctz(any);
        uint32_t bit = 1u << c;
        int64_t uoff = 0;
        if (ktv_add_i64_ok(off, (int64_t)c * 8, &uoff)) {
            ktv_vp9_lf_unit_ptr(
                buf, len, uoff, step, adv, m16 & bit, m8 & bit, m4 & bit, m4i & bit, ctx,
                lfl[c], bd, use_avx2);
        }
        any &= any - 1u;
    }
}

static void ktv_vp9_lf_sb_ss00(
    const ktv_vp9_mt_ctx *ctx, const uint64_t *m, uint16_t *dst, int64_t dst_len,
    int64_t base, int64_t stride, int64_t mi_row, int32_t use_avx2) {
    const uint8_t *lfl = (const uint8_t *)(m + 10);
    int64_t rows = ctx->lf_mi_rows;
    int32_t bd = ctx->lf_bd;
    uint64_t lm4 = m[0], lm8 = m[1], lm16 = m[2], lmi = m[6];
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && stride > 0) {
        int32_t scale = 1 << (bd - 8);
        for (int64_t r = 0; r < 8 && mi_row + r < rows;) {
            uint32_t a16 = (uint32_t)(lm16 & 0xffu), a8 = (uint32_t)(lm8 & 0xffu), a4 = (uint32_t)(lm4 & 0xffu), ai = (uint32_t)(lmi & 0xffu);
            if (r + 1 < 8 && mi_row + r + 1 < rows) {
                uint32_t b16 = (uint32_t)((lm16 >> 8) & 0xffu), b8 = (uint32_t)((lm8 >> 8) & 0xffu), b4 = (uint32_t)((lm4 >> 8) & 0xffu), bi = (uint32_t)((lmi >> 8) & 0xffu);
                int64_t rs = 0, ro = 0, s15 = 0, tail = 0, mx = 0;
                if (ktv_mul_i64_ok(r * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro) &&
                    ktv_mul_i64_ok(15, stride, &s15)) {
                    const uint32_t orig_a16 = a16, orig_b16 = b16;
                    ai &= ~orig_a16; bi &= ~orig_b16;
                    for (int c = 0; c < 8; c++) {
                        uint32_t bit = 1u << c;
                        int32_t t0 = ktv_vp9_unit_taps(a16, a8, a4, c);
                        int32_t t1 = ktv_vp9_unit_taps(b16, b8, b4, c);
                        uint32_t int0 = (ai & ~orig_a16) & bit;
                        uint32_t int1 = (bi & ~orig_b16) & bit;
                        if (t0 == 0 && t1 == 0 && int0 == 0 && int1 == 0) continue;
                        int32_t l0 = lfl[r * 8 + c] & 63;
                        int32_t l1 = lfl[(r + 1) * 8 + c] & 63;
                        int64_t uoff = ro + (int64_t)c * 8;
                        if (t0 != t1 || int0 != int1) {
                            if (a16 & bit || a8 & bit || a4 & bit || int0) {
                                ktv_vp9_lf_unit_ptr(dst, dst_len, uoff, 1, stride, a16 & bit, a8 & bit, a4 & bit, int0, ctx, lfl[r * 8 + c], bd, use_avx2);
                                a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; ai &= ~bit;
                            }
                            if (b16 & bit || b8 & bit || b4 & bit || int1) {
                                ktv_vp9_lf_unit_ptr(dst, dst_len, uoff + 8 * stride, 1, stride, b16 & bit, b8 & bit, b4 & bit, int1, ctx, lfl[(r + 1) * 8 + c], bd, use_avx2);
                                b16 &= ~bit; b8 &= ~bit; b4 &= ~bit; bi &= ~bit;
                            }
                            continue;
                        }
                        if (t0 != 0) {
                            int64_t half = (t0 == 16) ? 8 : 4;
                            if (uoff < half || !ktv_add_i64_ok(s15, half - 1, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u16_vec_avx2(
                                dst, uoff, stride, t0,
                                ctx->lf_mblim[l0] * scale, ctx->lf_lim[l0] * scale, ctx->lf_hev[l0] * scale,
                                ctx->lf_mblim[l1] * scale, ctx->lf_lim[l1] * scale, ctx->lf_hev[l1] * scale, bd);
                            a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; b16 &= ~bit; b8 &= ~bit; b4 &= ~bit;
                        }
                        if (int0) {
                            if (uoff + 4 < 4 || !ktv_add_i64_ok(s15, 7, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u16_vec_avx2(
                                dst, uoff + 4, stride, 4,
                                ctx->lf_mblim[l0] * scale, ctx->lf_lim[l0] * scale, ctx->lf_hev[l0] * scale,
                                ctx->lf_mblim[l1] * scale, ctx->lf_lim[l1] * scale, ctx->lf_hev[l1] * scale, bd);
                            ai &= ~bit; bi &= ~bit;
                        }
                    }
                    if (a16 | a8 | a4 | ai) ktv_vp9_lf_row_ptr(dst, dst_len, ro, 1, stride, 8, a16, a8, a4, ai, ctx, lfl + r * 8, bd, use_avx2);
                    if (b16 | b8 | b4 | bi) ktv_vp9_lf_row_ptr(dst, dst_len, ro + 8 * stride, 1, stride, 8, b16, b8, b4, bi, ctx, lfl + (r + 1) * 8, bd, use_avx2);
                }
                lm16 >>= 16; lm8 >>= 16; lm4 >>= 16; lmi >>= 16; r += 2; continue;
            }
            int64_t rs = 0, ro = 0;
            if (ktv_mul_i64_ok(r * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
                ktv_vp9_lf_row_ptr(dst, dst_len, ro, 1, stride, 8, a16, a8, a4, ai, ctx, lfl + r * 8, bd, use_avx2);
            }
            lm16 >>= 8; lm8 >>= 8; lm4 >>= 8; lmi >>= 8; r++;
        }
    } else
#endif
    for (int64_t r = 0; r < 8 && mi_row + r < rows; r++) {
        int64_t rs = 0, ro = 0;
        if (ktv_mul_i64_ok(r * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
            ktv_vp9_lf_row_ptr(
                dst, dst_len, ro, 1, stride, 8,
                (uint32_t)(lm16 & 0xffu), (uint32_t)(lm8 & 0xffu), (uint32_t)(lm4 & 0xffu), (uint32_t)(lmi & 0xffu),
                ctx, lfl + r * 8, bd, use_avx2);
        }
        lm16 >>= 8; lm8 >>= 8; lm4 >>= 8; lmi >>= 8;
    }
    uint64_t am4 = m[3], am8 = m[4], am16 = m[5], ami = m[6];
    for (int64_t r = 0; r < 8 && mi_row + r < rows; r++) {
        int32_t top_ok = (mi_row + r > 0);
        int64_t rs = 0, ro = 0;
        if (ktv_mul_i64_ok(r * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
            ktv_vp9_lf_row_ptr(
                dst, dst_len, ro, stride, 1, 8,
                top_ok ? (uint32_t)(am16 & 0xffu) : 0u,
                top_ok ? (uint32_t)(am8 & 0xffu) : 0u,
                top_ok ? (uint32_t)(am4 & 0xffu) : 0u,
                (uint32_t)(ami & 0xffu),
                ctx, lfl + r * 8, bd, use_avx2);
        }
        am16 >>= 8; am8 >>= 8; am4 >>= 8; ami >>= 8;
    }
}

static void ktv_vp9_lf_sb_ss11(
    const ktv_vp9_mt_ctx *ctx, const uint64_t *m, uint16_t *dst, int64_t dst_len,
    int64_t base, int64_t stride, int64_t mi_row, int32_t use_avx2) {
    if (!(m[7] | m[8] | m[9])) return;
    const uint8_t *lfl_y = (const uint8_t *)(m + 10);
    uint8_t lfl_uv[16] = { 0 };
    int64_t rows = ctx->lf_mi_rows;
    int32_t bd = ctx->lf_bd;
    for (int64_t ry = 0; ry < 4; ry++) {
        if (mi_row + ry * 2 >= rows) break;
        for (int64_t c = 0; c < 4; c++) lfl_uv[ry * 4 + c] = lfl_y[ry * 16 + c * 2];
    }
    uint32_t lm4 = (uint32_t)(m[7] & 0xffffu), lm8 = (uint32_t)((m[7] >> 16) & 0xffffu), lm16 = (uint32_t)((m[7] >> 32) & 0xffffu);
    uint32_t lmi = (uint32_t)(m[9] & 0xffffu);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && stride > 0) {
        int32_t scale = 1 << (bd - 8);
        for (int64_t ry = 0; ry < 4 && mi_row + ry * 2 < rows;) {
            uint32_t a16 = lm16 & 15u, a8 = lm8 & 15u, a4 = lm4 & 15u, ai = lmi & 15u;
            if (ry + 1 < 4 && mi_row + (ry + 1) * 2 < rows) {
                uint32_t b16 = (lm16 >> 4) & 15u, b8 = (lm8 >> 4) & 15u, b4 = (lm4 >> 4) & 15u, bi = (lmi >> 4) & 15u;
                int64_t rs = 0, ro = 0, s15 = 0, tail = 0, mx = 0;
                if (ktv_mul_i64_ok(ry * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro) && ktv_mul_i64_ok(15, stride, &s15)) {
                    const uint32_t orig_a16 = a16, orig_b16 = b16;
                    ai &= ~orig_a16; bi &= ~orig_b16;
                    for (int c = 0; c < 4; c++) {
                        uint32_t bit = 1u << c;
                        int32_t t0 = ktv_vp9_unit_taps(a16, a8, a4, c);
                        int32_t t1 = ktv_vp9_unit_taps(b16, b8, b4, c);
                        uint32_t int0 = ai & bit, int1 = bi & bit;
                        if (!(t0 | t1 | int0 | int1)) continue;
                        int32_t l0 = lfl_uv[ry * 4 + c] & 63, l1 = lfl_uv[(ry + 1) * 4 + c] & 63;
                        int64_t uoff = ro + (int64_t)c * 8;
                        if (t0 != t1 || int0 != int1) {
                            if ((a16 | a8 | a4 | int0) & bit) {
                                ktv_vp9_lf_unit_ptr(dst, dst_len, uoff, 1, stride, a16 & bit, a8 & bit, a4 & bit, int0, ctx, lfl_uv[ry * 4 + c], bd, use_avx2);
                                a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; ai &= ~bit;
                            }
                            if ((b16 | b8 | b4 | int1) & bit) {
                                ktv_vp9_lf_unit_ptr(dst, dst_len, uoff + 8 * stride, 1, stride, b16 & bit, b8 & bit, b4 & bit, int1, ctx, lfl_uv[(ry + 1) * 4 + c], bd, use_avx2);
                                b16 &= ~bit; b8 &= ~bit; b4 &= ~bit; bi &= ~bit;
                            }
                            continue;
                        }
                        if (t0 != 0) {
                            int64_t half = (t0 == 16) ? 8 : 4;
                            if (uoff < half || !ktv_add_i64_ok(s15, half - 1, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u16_vec_avx2(
                                dst, uoff, stride, t0,
                                ctx->lf_mblim[l0] * scale, ctx->lf_lim[l0] * scale, ctx->lf_hev[l0] * scale,
                                ctx->lf_mblim[l1] * scale, ctx->lf_lim[l1] * scale, ctx->lf_hev[l1] * scale, bd);
                            a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; b16 &= ~bit; b8 &= ~bit; b4 &= ~bit;
                        }
                        if (int0) {
                            if (uoff + 4 < 4 || !ktv_add_i64_ok(s15, 7, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u16_vec_avx2(
                                dst, uoff + 4, stride, 4,
                                ctx->lf_mblim[l0] * scale, ctx->lf_lim[l0] * scale, ctx->lf_hev[l0] * scale,
                                ctx->lf_mblim[l1] * scale, ctx->lf_lim[l1] * scale, ctx->lf_hev[l1] * scale, bd);
                            ai &= ~bit; bi &= ~bit;
                        }
                    }
                    if (a16 | a8 | a4 | ai) ktv_vp9_lf_row_ptr(dst, dst_len, ro, 1, stride, 4, a16, a8, a4, ai, ctx, lfl_uv + ry * 4, bd, use_avx2);
                    if (b16 | b8 | b4 | bi) ktv_vp9_lf_row_ptr(dst, dst_len, ro + 8 * stride, 1, stride, 4, b16, b8, b4, bi, ctx, lfl_uv + (ry + 1) * 4, bd, use_avx2);
                }
                lm16 >>= 8; lm8 >>= 8; lm4 >>= 8; lmi >>= 8; ry += 2; continue;
            }
            int64_t rs = 0, ro = 0;
            if (ktv_mul_i64_ok(ry * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
                ktv_vp9_lf_row_ptr(dst, dst_len, ro, 1, stride, 4, a16, a8, a4, ai, ctx, lfl_uv + ry * 4, bd, use_avx2);
            }
            lm16 >>= 4; lm8 >>= 4; lm4 >>= 4; lmi >>= 4; ry++;
        }
    } else
#endif
    for (int64_t r = 0; r < 8 && mi_row + r < rows; r += 2) {
        int64_t rs = 0, ro = 0;
        if (ktv_mul_i64_ok((r >> 1) * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
            ktv_vp9_lf_row_ptr(dst, dst_len, ro, 1, stride, 4, lm16 & 15u, lm8 & 15u, lm4 & 15u, lmi & 15u, ctx, lfl_uv + r * 2, bd, use_avx2);
        }
        lm16 >>= 4; lm8 >>= 4; lm4 >>= 4; lmi >>= 4;
    }
    uint32_t am4 = (uint32_t)(m[8] & 0xffffu), am8 = (uint32_t)((m[8] >> 16) & 0xffffu), am16 = (uint32_t)((m[8] >> 32) & 0xffffu);
    uint32_t ami = (uint32_t)(m[9] & 0xffffu);
    for (int64_t r = 0; r < 8 && mi_row + r < rows; r += 2) {
        int64_t rs = 0, ro = 0;
        int32_t top_ok = (mi_row + r > 0);
        uint32_t hm4i = (mi_row + r == rows - 1) ? 0u : (ami & 15u);
        if (ktv_mul_i64_ok((r >> 1) * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
            ktv_vp9_lf_row_ptr(
                dst, dst_len, ro, stride, 1, 4,
                top_ok ? (am16 & 15u) : 0u, top_ok ? (am8 & 15u) : 0u, top_ok ? (am4 & 15u) : 0u, hm4i,
                ctx, lfl_uv + r * 2, bd, use_avx2);
        }
        am16 >>= 4; am8 >>= 4; am4 >>= 4; ami >>= 4;
    }
}

void ktv_vp9_lf_frame_u16(
    ktv_u16_rw py, int64_t yo, int64_t ys,
    ktv_u16_rw pu, ktv_u16_rw pv, int64_t uvo, int64_t uvs,
    int64_t y_cap, int64_t uv_cap,
    int64_t sb_rows, int64_t sb_cols, int64_t mi_rows,
    int32_t ssx, int32_t ssy, int32_t bd,
    ktv_i32_ro lim, ktv_i32_ro mblim, ktv_i32_ro hev, ktv_u16_ro masks_u16) {
    if (!py.data || !pu.data || !pv.data || !lim.data || !mblim.data || !hev.data || !masks_u16.data) return;
    if (lim.len < 64 || mblim.len < 64 || hev.len < 64) return;
    if (sb_rows <= 0 || sb_cols <= 0 || mi_rows <= 0 || ys <= 0 || uvs <= 0 || y_cap <= 0 || uv_cap <= 0) return;
    if (bd < 8 || bd > 16 || (ssx != 0 && ssx != 1) || (ssy != 0 && ssy != 1)) return;
    int64_t sb_tot = 0, need_masks = 0;
    if (!ktv_mul_i64_ok(sb_rows, sb_cols, &sb_tot) || !ktv_mul_i64_ok(sb_tot, 72, &need_masks)) return;
    if (masks_u16.len < need_masks) return;
    if (!ktv_span_bounds_ok(py.len, yo, y_cap) || !ktv_span_bounds_ok(pu.len, uvo, uv_cap) ||
        !ktv_span_bounds_ok(pv.len, uvo, uv_cap)) return;

    int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    ktv_vp9_mt_ctx ctx;
    memset(&ctx, 0, offsetof(ktv_vp9_mt_ctx, lf_done));
    ctx.lf_sb_rows = sb_rows;
    ctx.lf_sb_cols = sb_cols;
    ctx.lf_mi_rows = mi_rows;
    ctx.lf_ssx = ssx;
    ctx.lf_ssy = ssy;
    ctx.lf_bd = bd;
    memcpy(ctx.lf_lim, lim.data, 64 * sizeof(int32_t));
    memcpy(ctx.lf_mblim, mblim.data, 64 * sizeof(int32_t));
    memcpy(ctx.lf_hev, hev.data, 64 * sizeof(int32_t));
    uint16_t *dy = py.data + yo, *du = pu.data + uvo, *dv = pv.data + uvo;

    for (int64_t r = 0; r < sb_rows; r++) {
        int64_t mi_row = r * 8;
        int64_t y_row_off = 0, uv_row_off = 0;
        if (!ktv_mul_i64_ok(mi_row << 3, ys, &y_row_off) ||
            !ktv_mul_i64_ok((mi_row << 3) >> ssy, uvs, &uv_row_off)) break;
        for (int64_t c = 0; c < sb_cols; c++) {
            uint64_t m[18];
            ktv_vp9_load_lf_mask(masks_u16.data + (r * sb_cols + c) * 72, m);
            int64_t mi_col = c * 8;
            int64_t y_off = 0, uv_off = 0;
            if (ktv_add_i64_ok(y_row_off, mi_col << 3, &y_off)) {
                ktv_vp9_lf_sb_ss00(&ctx, m, dy, y_cap, y_off, ys, mi_row, use_avx2);
            }
            if (ktv_add_i64_ok(uv_row_off, (mi_col << 3) >> ssx, &uv_off)) {
                if (ssx == 1 && ssy == 1) {
                    ktv_vp9_lf_sb_ss11(&ctx, m, du, uv_cap, uv_off, uvs, mi_row, use_avx2);
                    ktv_vp9_lf_sb_ss11(&ctx, m, dv, uv_cap, uv_off, uvs, mi_row, use_avx2);
                } else {
                    ktv_vp9_lf_sb_ss00(&ctx, m, du, uv_cap, uv_off, uvs, mi_row, use_avx2);
                    ktv_vp9_lf_sb_ss00(&ctx, m, dv, uv_cap, uv_off, uvs, mi_row, use_avx2);
                }
            }
        }
    }
}

void ktv_vp9_mt_lf_setup(
    int64_t id, int64_t sb_rows, int64_t sb_cols, int64_t mi_rows, int32_t ssx, int32_t ssy, int32_t bd,
    ktv_i32_ro lim, ktv_i32_ro mblim, ktv_i32_ro hev, ktv_u16_ro masks_u16) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return;
    if (!lim.data || !mblim.data || !hev.data || !masks_u16.data) return;
    if (lim.len < 64 || mblim.len < 64 || hev.len < 64) return;
    if (sb_rows <= 0 || sb_rows > 256 || sb_cols <= 0 || mi_rows <= 0) return;
    if (bd < 8 || bd > 16 || (ssx != 0 && ssx != 1) || (ssy != 0 && ssy != 1)) return;
    int64_t sb_tot = 0, need_masks = 0;
    if (!ktv_mul_i64_ok(sb_rows, sb_cols, &sb_tot) || !ktv_mul_i64_ok(sb_tot, 72, &need_masks)) return;
    if (masks_u16.len < need_masks) return;
    ktv_vp9_mt_ctx *ctx = &g_vp9_mt_ctxs[id];
    ctx->lf_sb_rows = sb_rows;
    ctx->lf_sb_cols = sb_cols;
    ctx->lf_mi_rows = mi_rows;
    ctx->lf_ssx = ssx;
    ctx->lf_ssy = ssy;
    ctx->lf_bd = bd;
    memcpy(ctx->lf_lim, lim.data, 64 * sizeof(int32_t));
    memcpy(ctx->lf_mblim, mblim.data, 64 * sizeof(int32_t));
    memcpy(ctx->lf_hev, hev.data, 64 * sizeof(int32_t));
    ctx->lf_masks_u16 = masks_u16.data;
    ctx->lf_masks_len = masks_u16.len;
    for (int64_t r = 0; r < sb_rows; r++) ctx->lf_done[r * 16] = 0;
    __atomic_store_n(&ctx->lf_plane_role, 0, __ATOMIC_RELEASE);
    __atomic_store_n(&ctx->lf_next_row, 0, __ATOMIC_RELEASE);
}

static inline void ktv_vp9_lf_unit_u8_ptr(
    uint8_t *buf, int64_t len, int64_t off, int64_t step, int64_t adv,
    uint32_t m16, uint32_t m8, uint32_t m4, uint32_t m4i,
    const ktv_vp9_mt_ctx *ctx, uint8_t lvl, int32_t use_avx2) {
    (void)use_avx2;
    if (off < 0 || step <= 0 || adv <= 0) return;
    int32_t li = lvl & 63;
    int32_t mb = ctx->lf_mblim[li];
    int32_t lm = ctx->lf_lim[li];
    int32_t hv = ctx->lf_hev[li];
    int32_t taps = (m16 != 0) ? 16 : ((m8 != 0) ? 8 : ((m4 != 0) ? 4 : 0));
    if (taps != 0) {
        int64_t half = (taps == 16) ? 8 : 4;
        int64_t back = 0;
        if (ktv_mul_i64_ok(half, step, &back) && off >= back) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
            int64_t a7 = 0, st = 0, tail = 0, max_idx = 0;
            if (use_avx2 && (adv == 1 || step == 1) &&
                ktv_mul_i64_ok(7, adv, &a7) && ktv_mul_i64_ok(half - 1, step, &st) &&
                ktv_add_i64_ok(a7, st, &tail) && ktv_add_i64_ok(off, tail, &max_idx) &&
                max_idx < len) {
                ktv_vp9_lf_edge_u8_avx2(buf, off, step, adv, taps, mb, lm, hv);
            } else
#endif
            {
                ktv_vp9_lf_edge_u8_scalar(buf, len, off, step, adv, taps, mb, lm, hv);
            }
        }
    }
    if (m16 == 0 && m4i != 0) {
        int64_t step4 = 0, o4 = 0;
        if (ktv_mul_i64_ok(4, step, &step4) && ktv_add_i64_ok(off, step4, &o4)) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
            int64_t a7 = 0, st = 0, tail = 0, max_idx = 0;
            if (use_avx2 && (adv == 1 || step == 1) &&
                ktv_mul_i64_ok(7, adv, &a7) && ktv_mul_i64_ok(3, step, &st) &&
                ktv_add_i64_ok(a7, st, &tail) && ktv_add_i64_ok(o4, tail, &max_idx) &&
                max_idx < len) {
                ktv_vp9_lf_edge_u8_avx2(buf, o4, step, adv, 4, mb, lm, hv);
            } else
#endif
            {
                ktv_vp9_lf_edge_u8_scalar(buf, len, o4, step, adv, 4, mb, lm, hv);
            }
        }
    }
}

static void ktv_vp9_lf_row_u8_ptr(
    uint8_t *buf, int64_t len, int64_t off, int64_t step, int64_t adv,
    uint32_t m16, uint32_t m8, uint32_t m4, uint32_t m4i,
    const ktv_vp9_mt_ctx *ctx, const uint8_t *lfl, int32_t use_avx2) {
    uint32_t any = m16 | m8 | m4 | m4i;
    if (!any) return;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && adv == 1 && step > 0) {
        uint32_t m_edge = m16 | m8 | m4;
        for (int c = 0; m_edge && c < 8;) {
            if (!((m_edge >> c) & 1u)) { c++; continue; }
            int32_t taps = ktv_vp9_unit_taps(m16, m8, m4, c);
            int32_t l0 = lfl[c] & 63;
            int64_t uoff = 0;
            if (taps != 0 && ktv_add_i64_ok(off, (int64_t)c * 8, &uoff)) {
                int64_t half = (taps == 16) ? 8 : 4;
                int64_t back = 0, st = 0, tail32 = 0, tail16 = 0, max32 = 0, max16 = 0;
                if (c + 3 < 8 &&
                    ktv_vp9_unit_taps(m16, m8, m4, c + 1) == taps &&
                    ktv_vp9_unit_taps(m16, m8, m4, c + 2) == taps &&
                    ktv_vp9_unit_taps(m16, m8, m4, c + 3) == taps &&
                    ktv_mul_i64_ok(half, step, &back) && uoff >= back &&
                    ktv_mul_i64_ok(half - 1, step, &st) && ktv_add_i64_ok(31, st, &tail32) &&
                    ktv_add_i64_ok(uoff, tail32, &max32) && max32 < len) {
                    int32_t l1 = lfl[c + 1] & 63, l2 = lfl[c + 2] & 63, l3 = lfl[c + 3] & 63;
                    ktv_vp9_lf_edge32_u8_vec_avx2(
                        buf, uoff, step, taps,
                        ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                        ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1],
                        ctx->lf_mblim[l2], ctx->lf_lim[l2], ctx->lf_hev[l2],
                        ctx->lf_mblim[l3], ctx->lf_lim[l3], ctx->lf_hev[l3]);
                    c += 4;
                    continue;
                }
                if (c + 1 < 8 &&
                    ktv_vp9_unit_taps(m16, m8, m4, c + 1) == taps &&
                    ktv_mul_i64_ok(half, step, &back) && uoff >= back &&
                    ktv_mul_i64_ok(half - 1, step, &st) && ktv_add_i64_ok(15, st, &tail16) &&
                    ktv_add_i64_ok(uoff, tail16, &max16) && max16 < len) {
                    int32_t l1 = lfl[c + 1] & 63;
                    ktv_vp9_lf_edge16_u8_vec_avx2(
                        buf, uoff, step, taps,
                        ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                        ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1]);
                    c += 2;
                    continue;
                }
                ktv_vp9_lf_unit_u8_ptr(buf, len, uoff, step, adv, m16 & (1u << c), m8 & (1u << c), m4 & (1u << c), 0u, ctx, lfl[c], use_avx2);
            }
            c++;
        }
        uint32_t rem_i = m4i & ~m16;
        for (int c = 0; rem_i && c < 8;) {
            if (rem_i & (1u << c)) {
                int32_t l0 = lfl[c] & 63;
                int64_t uoff = 0, step4 = 0, o4 = 0, back = 0, st = 0, tail32 = 0, tail16 = 0, max32 = 0, max16 = 0;
                if (ktv_add_i64_ok(off, (int64_t)c * 8, &uoff) && ktv_mul_i64_ok(4, step, &step4) && ktv_add_i64_ok(uoff, step4, &o4)) {
                    if (c + 3 < 8 &&
                        (rem_i & (1u << (c + 1))) &&
                        (rem_i & (1u << (c + 2))) &&
                        (rem_i & (1u << (c + 3))) &&
                        ktv_mul_i64_ok(4, step, &back) && o4 >= back &&
                        ktv_mul_i64_ok(3, step, &st) && ktv_add_i64_ok(31, st, &tail32) &&
                        ktv_add_i64_ok(o4, tail32, &max32) && max32 < len) {
                        int32_t l1 = lfl[c + 1] & 63, l2 = lfl[c + 2] & 63, l3 = lfl[c + 3] & 63;
                        ktv_vp9_lf_edge32_u8_vec_avx2(
                            buf, o4, step, 4,
                            ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                            ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1],
                            ctx->lf_mblim[l2], ctx->lf_lim[l2], ctx->lf_hev[l2],
                            ctx->lf_mblim[l3], ctx->lf_lim[l3], ctx->lf_hev[l3]);
                        c += 4;
                        continue;
                    }
                    if (c + 1 < 8 && (rem_i & (1u << (c + 1))) &&
                        ktv_mul_i64_ok(4, step, &back) && o4 >= back &&
                        ktv_mul_i64_ok(3, step, &st) && ktv_add_i64_ok(15, st, &tail16) &&
                        ktv_add_i64_ok(o4, tail16, &max16) && max16 < len) {
                        int32_t l1 = lfl[c + 1] & 63;
                        ktv_vp9_lf_edge16_u8_vec_avx2(
                            buf, o4, step, 4,
                            ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                            ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1]);
                        c += 2;
                        continue;
                    }
                    ktv_vp9_lf_unit_u8_ptr(buf, len, uoff, step, adv, 0u, 0u, 0u, 1u << c, ctx, lfl[c], use_avx2);
                }
            }
            c++;
        }
        return;
    }
#endif
    while (any) {
        int c = __builtin_ctz(any);
        uint32_t bit = 1u << c;
        int64_t uoff = 0;
        if (ktv_add_i64_ok(off, (int64_t)c * 8, &uoff)) {
            ktv_vp9_lf_unit_u8_ptr(
                buf, len, uoff, step, adv, m16 & bit, m8 & bit, m4 & bit, m4i & bit, ctx,
                lfl[c], use_avx2);
        }
        any &= any - 1u;
    }
}

#if KTV_X86
KTV_TARGET_AVX2
static inline void ktv_vp8_tr_16x8_to_8x16(const __m128i rows[16], __m128i cols[8]) {
    __m128i t0 = _mm_unpacklo_epi8(rows[0], rows[1]);
    __m128i t1 = _mm_unpacklo_epi8(rows[2], rows[3]);
    __m128i t2 = _mm_unpacklo_epi8(rows[4], rows[5]);
    __m128i t3 = _mm_unpacklo_epi8(rows[6], rows[7]);
    __m128i u0 = _mm_unpacklo_epi16(t0, t1);
    __m128i u1 = _mm_unpackhi_epi16(t0, t1);
    __m128i u2 = _mm_unpacklo_epi16(t2, t3);
    __m128i u3 = _mm_unpackhi_epi16(t2, t3);
    __m128i c0 = _mm_unpacklo_epi32(u0, u2);
    __m128i c1 = _mm_unpackhi_epi32(u0, u2);
    __m128i c2 = _mm_unpacklo_epi32(u1, u3);
    __m128i c3 = _mm_unpackhi_epi32(u1, u3);

    __m128i s0 = _mm_unpacklo_epi8(rows[8], rows[9]);
    __m128i s1 = _mm_unpacklo_epi8(rows[10], rows[11]);
    __m128i s2 = _mm_unpacklo_epi8(rows[12], rows[13]);
    __m128i s3 = _mm_unpacklo_epi8(rows[14], rows[15]);
    __m128i v0 = _mm_unpacklo_epi16(s0, s1);
    __m128i v1 = _mm_unpackhi_epi16(s0, s1);
    __m128i v2 = _mm_unpacklo_epi16(s2, s3);
    __m128i v3 = _mm_unpackhi_epi16(s2, s3);
    __m128i d0 = _mm_unpacklo_epi32(v0, v2);
    __m128i d1 = _mm_unpackhi_epi32(v0, v2);
    __m128i d2 = _mm_unpacklo_epi32(v1, v3);
    __m128i d3 = _mm_unpackhi_epi32(v1, v3);

    cols[0] = _mm_unpacklo_epi64(c0, d0);
    cols[1] = _mm_unpackhi_epi64(c0, d0);
    cols[2] = _mm_unpacklo_epi64(c1, d1);
    cols[3] = _mm_unpackhi_epi64(c1, d1);
    cols[4] = _mm_unpacklo_epi64(c2, d2);
    cols[5] = _mm_unpackhi_epi64(c2, d2);
    cols[6] = _mm_unpacklo_epi64(c3, d3);
    cols[7] = _mm_unpackhi_epi64(c3, d3);
}

KTV_TARGET_AVX2
static inline void ktv_vp8_tr_16x8_to_8x16_256(const __m256i rows[16], __m256i cols[8]) {
    __m256i t0 = _mm256_unpacklo_epi8(rows[0], rows[1]);
    __m256i t1 = _mm256_unpacklo_epi8(rows[2], rows[3]);
    __m256i t2 = _mm256_unpacklo_epi8(rows[4], rows[5]);
    __m256i t3 = _mm256_unpacklo_epi8(rows[6], rows[7]);
    __m256i u0 = _mm256_unpacklo_epi16(t0, t1);
    __m256i u1 = _mm256_unpackhi_epi16(t0, t1);
    __m256i u2 = _mm256_unpacklo_epi16(t2, t3);
    __m256i u3 = _mm256_unpackhi_epi16(t2, t3);
    __m256i c0 = _mm256_unpacklo_epi32(u0, u2);
    __m256i c1 = _mm256_unpackhi_epi32(u0, u2);
    __m256i c2 = _mm256_unpacklo_epi32(u1, u3);
    __m256i c3 = _mm256_unpackhi_epi32(u1, u3);

    __m256i s0 = _mm256_unpacklo_epi8(rows[8], rows[9]);
    __m256i s1 = _mm256_unpacklo_epi8(rows[10], rows[11]);
    __m256i s2 = _mm256_unpacklo_epi8(rows[12], rows[13]);
    __m256i s3 = _mm256_unpacklo_epi8(rows[14], rows[15]);
    __m256i v0 = _mm256_unpacklo_epi16(s0, s1);
    __m256i v1 = _mm256_unpackhi_epi16(s0, s1);
    __m256i v2 = _mm256_unpacklo_epi16(s2, s3);
    __m256i v3 = _mm256_unpackhi_epi16(s2, s3);
    __m256i d0 = _mm256_unpacklo_epi32(v0, v2);
    __m256i d1 = _mm256_unpackhi_epi32(v0, v2);
    __m256i d2 = _mm256_unpacklo_epi32(v1, v3);
    __m256i d3 = _mm256_unpackhi_epi32(v1, v3);

    cols[0] = _mm256_unpacklo_epi64(c0, d0);
    cols[1] = _mm256_unpackhi_epi64(c0, d0);
    cols[2] = _mm256_unpacklo_epi64(c1, d1);
    cols[3] = _mm256_unpackhi_epi64(c1, d1);
    cols[4] = _mm256_unpacklo_epi64(c2, d2);
    cols[5] = _mm256_unpackhi_epi64(c2, d2);
    cols[6] = _mm256_unpacklo_epi64(c3, d3);
    cols[7] = _mm256_unpackhi_epi64(c3, d3);
}

KTV_TARGET_AVX2
static inline void ktv_vp8_store_8x16_to_16x8(uint8_t *p, int64_t stride, const __m128i cols[8]) {
    __m128i x0 = _mm_unpacklo_epi8(cols[0], cols[1]);
    __m128i x1 = _mm_unpacklo_epi8(cols[2], cols[3]);
    __m128i x2 = _mm_unpacklo_epi8(cols[4], cols[5]);
    __m128i x3 = _mm_unpacklo_epi8(cols[6], cols[7]);
    __m128i y0 = _mm_unpacklo_epi16(x0, x1);
    __m128i y1 = _mm_unpackhi_epi16(x0, x1);
    __m128i y2 = _mm_unpacklo_epi16(x2, x3);
    __m128i y3 = _mm_unpackhi_epi16(x2, x3);
    __m128i z0 = _mm_unpacklo_epi32(y0, y2);
    __m128i z1 = _mm_unpackhi_epi32(y0, y2);
    __m128i z2 = _mm_unpacklo_epi32(y1, y3);
    __m128i z3 = _mm_unpackhi_epi32(y1, y3);
    _mm_storel_epi64((__m128i *)(p + 0 * stride), z0);
    _mm_storel_epi64((__m128i *)(p + 1 * stride), _mm_srli_si128(z0, 8));
    _mm_storel_epi64((__m128i *)(p + 2 * stride), z1);
    _mm_storel_epi64((__m128i *)(p + 3 * stride), _mm_srli_si128(z1, 8));
    _mm_storel_epi64((__m128i *)(p + 4 * stride), z2);
    _mm_storel_epi64((__m128i *)(p + 5 * stride), _mm_srli_si128(z2, 8));
    _mm_storel_epi64((__m128i *)(p + 6 * stride), z3);
    _mm_storel_epi64((__m128i *)(p + 7 * stride), _mm_srli_si128(z3, 8));

    __m128i hx0 = _mm_unpackhi_epi8(cols[0], cols[1]);
    __m128i hx1 = _mm_unpackhi_epi8(cols[2], cols[3]);
    __m128i hx2 = _mm_unpackhi_epi8(cols[4], cols[5]);
    __m128i hx3 = _mm_unpackhi_epi8(cols[6], cols[7]);
    __m128i hy0 = _mm_unpacklo_epi16(hx0, hx1);
    __m128i hy1 = _mm_unpackhi_epi16(hx0, hx1);
    __m128i hy2 = _mm_unpacklo_epi16(hx2, hx3);
    __m128i hy3 = _mm_unpackhi_epi16(hx2, hx3);
    __m128i hz0 = _mm_unpacklo_epi32(hy0, hy2);
    __m128i hz1 = _mm_unpackhi_epi32(hy0, hy2);
    __m128i hz2 = _mm_unpacklo_epi32(hy1, hy3);
    __m128i hz3 = _mm_unpackhi_epi32(hy1, hy3);
    _mm_storel_epi64((__m128i *)(p + 8 * stride), hz0);
    _mm_storel_epi64((__m128i *)(p + 9 * stride), _mm_srli_si128(hz0, 8));
    _mm_storel_epi64((__m128i *)(p + 10 * stride), hz1);
    _mm_storel_epi64((__m128i *)(p + 11 * stride), _mm_srli_si128(hz1, 8));
    _mm_storel_epi64((__m128i *)(p + 12 * stride), hz2);
    _mm_storel_epi64((__m128i *)(p + 13 * stride), _mm_srli_si128(hz2, 8));
    _mm_storel_epi64((__m128i *)(p + 14 * stride), hz3);
    _mm_storel_epi64((__m128i *)(p + 15 * stride), _mm_srli_si128(hz3, 8));
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge16_vert_u8_vec_avx2(
    uint8_t *buf, int64_t off, int64_t stride, int32_t taps,
    int32_t mb0, int32_t lm0, int32_t hv0, int32_t mb1, int32_t lm1, int32_t hv1) {
    uint8_t *ptr = buf + off;
    __m128i p[8], q[8];
    if (taps == 16) {
        {
            __m128i pr[16];
            for (int r = 0; r < 16; r++) pr[r] = _mm_loadl_epi64((const __m128i *)(ptr + r * stride - 8));
            ktv_vp8_tr_16x8_to_8x16(pr, p);
        }
        {
            __m128i qr[16];
            for (int r = 0; r < 16; r++) qr[r] = _mm_loadl_epi64((const __m128i *)(ptr + r * stride));
            ktv_vp8_tr_16x8_to_8x16(qr, q);
        }
        int mk = ktv_vp9_lf_filter_u8_128_vec(p, q, 16, mb0, lm0, hv0, mb1, lm1, hv1);
        if (!mk) return;
        if (mk < 3) {
            __m128i cc[8] = { p[4], p[5], p[6], p[7], q[0], q[1], q[2], q[3] };
            ktv_vp8_store_8x16_to_16x8(ptr - 4, stride, cc);
            return;
        }
        ktv_vp8_store_8x16_to_16x8(ptr - 8, stride, p);
        ktv_vp8_store_8x16_to_16x8(ptr, stride, q);
    } else {
        __m128i rr[16], cc[8];
        for (int r = 0; r < 16; r++) rr[r] = _mm_loadl_epi64((const __m128i *)(ptr + r * stride - 4));
        ktv_vp8_tr_16x8_to_8x16(rr, cc);
        for (int i = 0; i < 4; i++) {
            p[i] = _mm_setzero_si128(); p[4 + i] = cc[i];
            q[i] = cc[4 + i]; q[4 + i] = _mm_setzero_si128();
        }
        if (!ktv_vp9_lf_filter_u8_128_vec(p, q, taps, mb0, lm0, hv0, mb1, lm1, hv1)) return;
        for (int i = 0; i < 4; i++) { cc[i] = p[4 + i]; cc[4 + i] = q[i]; }
        ktv_vp8_store_8x16_to_16x8(ptr - 4, stride, cc);
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge32_vert_u8_vec_avx2(
    uint8_t *buf, int64_t off, int64_t stride, int32_t taps,
    int32_t mb0, int32_t lm0, int32_t hv0, int32_t mb1, int32_t lm1, int32_t hv1,
    int32_t mb2, int32_t lm2, int32_t hv2, int32_t mb3, int32_t lm3, int32_t hv3) {
    uint8_t *ptr = buf + off;
    __m256i p[8], q[8];
    if (taps == 16) {
        {
            __m256i rp[16];
            for (int r = 0; r < 16; r++) {
                rp[r] = _mm256_set_m128i(
                    _mm_loadl_epi64((const __m128i *)(ptr + (r + 16) * stride - 8)),
                    _mm_loadl_epi64((const __m128i *)(ptr + r * stride - 8)));
            }
            ktv_vp8_tr_16x8_to_8x16_256(rp, p);
        }
        {
            __m256i rq[16];
            for (int r = 0; r < 16; r++) {
                rq[r] = _mm256_set_m128i(
                    _mm_loadl_epi64((const __m128i *)(ptr + (r + 16) * stride)),
                    _mm_loadl_epi64((const __m128i *)(ptr + r * stride)));
            }
            ktv_vp8_tr_16x8_to_8x16_256(rq, q);
        }
        int mk = ktv_vp9_lf_filter_u8_256_vec(p, q, 16, mb0, lm0, hv0, mb1, lm1, hv1, mb2, lm2, hv2, mb3, lm3, hv3);
        if (!mk) return;
        __m128i tmp[8];
        if (mk < 3) {
            for (int i = 0; i < 4; i++) {
                tmp[i] = _mm256_castsi256_si128(p[4 + i]);
                tmp[4 + i] = _mm256_castsi256_si128(q[i]);
            }
            ktv_vp8_store_8x16_to_16x8(ptr - 4, stride, tmp);
            for (int i = 0; i < 4; i++) {
                tmp[i] = _mm256_extracti128_si256(p[4 + i], 1);
                tmp[4 + i] = _mm256_extracti128_si256(q[i], 1);
            }
            ktv_vp8_store_8x16_to_16x8(ptr + 16 * stride - 4, stride, tmp);
            return;
        }
        for (int i = 0; i < 8; i++) tmp[i] = _mm256_castsi256_si128(p[i]);
        ktv_vp8_store_8x16_to_16x8(ptr - 8, stride, tmp);
        for (int i = 0; i < 8; i++) tmp[i] = _mm256_castsi256_si128(q[i]);
        ktv_vp8_store_8x16_to_16x8(ptr, stride, tmp);
        for (int i = 0; i < 8; i++) tmp[i] = _mm256_extracti128_si256(p[i], 1);
        ktv_vp8_store_8x16_to_16x8(ptr + 16 * stride - 8, stride, tmp);
        for (int i = 0; i < 8; i++) tmp[i] = _mm256_extracti128_si256(q[i], 1);
        ktv_vp8_store_8x16_to_16x8(ptr + 16 * stride, stride, tmp);
    } else {
        __m256i rr[16], cc[8];
        for (int r = 0; r < 16; r++) {
            __m128i row0 = _mm_loadl_epi64((const __m128i *)(ptr + r * stride - 4));
            __m128i row1 = _mm_loadl_epi64((const __m128i *)(ptr + (r + 16) * stride - 4));
            rr[r] = _mm256_set_m128i(row1, row0);
        }
        ktv_vp8_tr_16x8_to_8x16_256(rr, cc);
        for (int i = 0; i < 4; i++) {
            p[i] = _mm256_setzero_si256();
            p[4 + i] = cc[i];
            q[i] = cc[4 + i];
            q[4 + i] = _mm256_setzero_si256();
        }
        if (!ktv_vp9_lf_filter_u8_256_vec(p, q, taps, mb0, lm0, hv0, mb1, lm1, hv1, mb2, lm2, hv2, mb3, lm3, hv3)) return;
        __m128i tmp[8];
        for (int i = 0; i < 4; i++) {
            tmp[i] = _mm256_castsi256_si128(p[4 + i]);
            tmp[4 + i] = _mm256_castsi256_si128(q[i]);
        }
        ktv_vp8_store_8x16_to_16x8(ptr - 4, stride, tmp);
        for (int i = 0; i < 4; i++) {
            tmp[i] = _mm256_extracti128_si256(p[4 + i], 1);
            tmp[4 + i] = _mm256_extracti128_si256(q[i], 1);
        }
        ktv_vp8_store_8x16_to_16x8(ptr + 16 * stride - 4, stride, tmp);
    }
}
#endif

static void ktv_vp9_lf_sb_ss00_u8(
    const ktv_vp9_mt_ctx *ctx, const uint64_t *m, uint8_t *dst, int64_t dst_len,
    int64_t base, int64_t stride, int64_t mi_row, int32_t use_avx2) {
    const uint8_t *lfl = (const uint8_t *)(m + 10);
    int64_t rows = ctx->lf_mi_rows;
    uint64_t lm4 = m[0], lm8 = m[1], lm16 = m[2], lmi = m[6];
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && stride > 0) {
        for (int64_t r = 0; r < 8 && mi_row + r < rows;) {
            if ((r & 3) == 0 && r + 3 < 8 && mi_row + r + 3 < rows) {
                uint32_t a16[4], a8[4], a4[4], ai[4], orig_a16[4];
                for (int k = 0; k < 4; k++) {
                    a16[k] = (uint32_t)((lm16 >> (k * 8)) & 0xffu);
                    a8[k] = (uint32_t)((lm8 >> (k * 8)) & 0xffu);
                    a4[k] = (uint32_t)((lm4 >> (k * 8)) & 0xffu);
                    orig_a16[k] = a16[k];
                    ai[k] = (uint32_t)((lmi >> (k * 8)) & 0xffu) & ~orig_a16[k];
                }
                int64_t rs = 0, ro = 0, s31 = 0, s15 = 0;
                if (ktv_mul_i64_ok(r * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro) &&
                    ktv_mul_i64_ok(31, stride, &s31) && ktv_mul_i64_ok(15, stride, &s15)) {
                    for (int c = 0; c < 8; c++) {
                        uint32_t bit = 1u << c;
                        int32_t t0 = ktv_vp9_unit_taps(a16[0], a8[0], a4[0], c);
                        int32_t t1 = ktv_vp9_unit_taps(a16[1], a8[1], a4[1], c);
                        int32_t t2 = ktv_vp9_unit_taps(a16[2], a8[2], a4[2], c);
                        int32_t t3 = ktv_vp9_unit_taps(a16[3], a8[3], a4[3], c);
                        uint32_t int0 = (ai[0] & ~orig_a16[0]) & bit;
                        uint32_t int1 = (ai[1] & ~orig_a16[1]) & bit;
                        uint32_t int2 = (ai[2] & ~orig_a16[2]) & bit;
                        uint32_t int3 = (ai[3] & ~orig_a16[3]) & bit;
                        if (!(t0 | t1 | t2 | t3 | int0 | int1 | int2 | int3)) continue;
                        int32_t l0 = lfl[(r + 0) * 8 + c] & 63, l1 = lfl[(r + 1) * 8 + c] & 63;
                        int32_t l2 = lfl[(r + 2) * 8 + c] & 63, l3 = lfl[(r + 3) * 8 + c] & 63;
                        int64_t uoff = ro + (int64_t)c * 8;
                        if (t0 == t1 && t0 == t2 && t0 == t3 && int0 == int1 && int0 == int2 && int0 == int3) {
                            int ok = 1;
                            if (t0 != 0) {
                                int64_t half = (t0 == 16) ? 8 : 4, tail = 0, mx = 0;
                                if (uoff >= half && ktv_add_i64_ok(s31, half - 1, &tail) && ktv_add_i64_ok(uoff, tail, &mx) && mx < dst_len) {
                                    ktv_vp9_lf_edge32_vert_u8_vec_avx2(
                                        dst, uoff, stride, t0,
                                        ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                                        ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1],
                                        ctx->lf_mblim[l2], ctx->lf_lim[l2], ctx->lf_hev[l2],
                                        ctx->lf_mblim[l3], ctx->lf_lim[l3], ctx->lf_hev[l3]);
                                    for (int k = 0; k < 4; k++) { a16[k] &= ~bit; a8[k] &= ~bit; a4[k] &= ~bit; }
                                } else ok = 0;
                            }
                            if (ok && int0) {
                                int64_t tail = 0, mx = 0;
                                if (uoff + 4 >= 4 && ktv_add_i64_ok(s31, 7, &tail) && ktv_add_i64_ok(uoff, tail, &mx) && mx < dst_len) {
                                    ktv_vp9_lf_edge32_vert_u8_vec_avx2(
                                        dst, uoff + 4, stride, 4,
                                        ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                                        ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1],
                                        ctx->lf_mblim[l2], ctx->lf_lim[l2], ctx->lf_hev[l2],
                                        ctx->lf_mblim[l3], ctx->lf_lim[l3], ctx->lf_hev[l3]);
                                    for (int k = 0; k < 4; k++) ai[k] &= ~bit;
                                }
                            }
                        }
                        for (int p = 0; p < 2; p++) {
                            int k0 = p * 2, k1 = p * 2 + 1;
                            int32_t tk0 = ktv_vp9_unit_taps(a16[k0], a8[k0], a4[k0], c);
                            int32_t tk1 = ktv_vp9_unit_taps(a16[k1], a8[k1], a4[k1], c);
                            uint32_t ik0 = (ai[k0] & ~orig_a16[k0]) & bit;
                            uint32_t ik1 = (ai[k1] & ~orig_a16[k1]) & bit;
                            if (!(tk0 | tk1 | ik0 | ik1)) continue;
                            int64_t pro = ro + (int64_t)k0 * 8 * stride;
                            int64_t puoff = pro + (int64_t)c * 8;
                            int32_t lk0 = lfl[(r + k0) * 8 + c] & 63, lk1 = lfl[(r + k1) * 8 + c] & 63;
                            if (tk0 == tk1 && ik0 == ik1) {
                                int ok2 = 1;
                                if (tk0 != 0) {
                                    int64_t half = (tk0 == 16) ? 8 : 4, tail = 0, mx = 0;
                                    if (puoff >= half && ktv_add_i64_ok(s15, half - 1, &tail) && ktv_add_i64_ok(puoff, tail, &mx) && mx < dst_len) {
                                        ktv_vp9_lf_edge16_vert_u8_vec_avx2(
                                            dst, puoff, stride, tk0,
                                            ctx->lf_mblim[lk0], ctx->lf_lim[lk0], ctx->lf_hev[lk0],
                                            ctx->lf_mblim[lk1], ctx->lf_lim[lk1], ctx->lf_hev[lk1]);
                                        a16[k0] &= ~bit; a8[k0] &= ~bit; a4[k0] &= ~bit;
                                        a16[k1] &= ~bit; a8[k1] &= ~bit; a4[k1] &= ~bit;
                                    } else ok2 = 0;
                                }
                                if (ok2 && ik0) {
                                    int64_t tail = 0, mx = 0;
                                    if (puoff + 4 >= 4 && ktv_add_i64_ok(s15, 7, &tail) && ktv_add_i64_ok(puoff, tail, &mx) && mx < dst_len) {
                                        ktv_vp9_lf_edge16_vert_u8_vec_avx2(
                                            dst, puoff + 4, stride, 4,
                                            ctx->lf_mblim[lk0], ctx->lf_lim[lk0], ctx->lf_hev[lk0],
                                            ctx->lf_mblim[lk1], ctx->lf_lim[lk1], ctx->lf_hev[lk1]);
                                        ai[k0] &= ~bit; ai[k1] &= ~bit;
                                    }
                                }
                            }
                            if ((a16[k0] | a8[k0] | a4[k0] | ai[k0]) & bit) {
                                ktv_vp9_lf_unit_u8_ptr(dst, dst_len, puoff, 1, stride, a16[k0] & bit, a8[k0] & bit, a4[k0] & bit, ai[k0] & bit, ctx, lfl[(r + k0) * 8 + c], use_avx2);
                            }
                            if ((a16[k1] | a8[k1] | a4[k1] | ai[k1]) & bit) {
                                ktv_vp9_lf_unit_u8_ptr(dst, dst_len, puoff + 8 * stride, 1, stride, a16[k1] & bit, a8[k1] & bit, a4[k1] & bit, ai[k1] & bit, ctx, lfl[(r + k1) * 8 + c], use_avx2);
                            }
                        }
                    }
                    lm16 >>= 32; lm8 >>= 32; lm4 >>= 32; lmi >>= 32; r += 4; continue;
                }
            }
            uint32_t a16 = (uint32_t)(lm16 & 0xffu), a8 = (uint32_t)(lm8 & 0xffu), a4 = (uint32_t)(lm4 & 0xffu), ai = (uint32_t)(lmi & 0xffu);
            if (r + 1 < 8 && mi_row + r + 1 < rows) {
                uint32_t b16 = (uint32_t)((lm16 >> 8) & 0xffu), b8 = (uint32_t)((lm8 >> 8) & 0xffu), b4 = (uint32_t)((lm4 >> 8) & 0xffu), bi = (uint32_t)((lmi >> 8) & 0xffu);
                int64_t rs = 0, ro = 0, s15 = 0, tail = 0, mx = 0;
                if (ktv_mul_i64_ok(r * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro) &&
                    ktv_mul_i64_ok(15, stride, &s15)) {
                    const uint32_t orig_a16 = a16, orig_b16 = b16;
                    ai &= ~orig_a16; bi &= ~orig_b16;
                    for (int c = 0; c < 8; c++) {
                        uint32_t bit = 1u << c;
                        int32_t t0 = ktv_vp9_unit_taps(a16, a8, a4, c);
                        int32_t t1 = ktv_vp9_unit_taps(b16, b8, b4, c);
                        uint32_t int0 = (ai & ~orig_a16) & bit;
                        uint32_t int1 = (bi & ~orig_b16) & bit;
                        if (t0 == 0 && t1 == 0 && int0 == 0 && int1 == 0) continue;
                        int32_t l0 = lfl[r * 8 + c] & 63;
                        int32_t l1 = lfl[(r + 1) * 8 + c] & 63;
                        int64_t uoff = ro + (int64_t)c * 8;
                        if (t0 != t1 || int0 != int1) {
                            if (a16 & bit || a8 & bit || a4 & bit || int0) {
                                ktv_vp9_lf_unit_u8_ptr(dst, dst_len, uoff, 1, stride, a16 & bit, a8 & bit, a4 & bit, int0, ctx, lfl[r * 8 + c], use_avx2);
                                a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; ai &= ~bit;
                            }
                            if (b16 & bit || b8 & bit || b4 & bit || int1) {
                                ktv_vp9_lf_unit_u8_ptr(dst, dst_len, uoff + 8 * stride, 1, stride, b16 & bit, b8 & bit, b4 & bit, int1, ctx, lfl[(r + 1) * 8 + c], use_avx2);
                                b16 &= ~bit; b8 &= ~bit; b4 &= ~bit; bi &= ~bit;
                            }
                            continue;
                        }
                        if (t0 != 0) {
                            int64_t half = (t0 == 16) ? 8 : 4;
                            if (uoff < half || !ktv_add_i64_ok(s15, half - 1, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u8_vec_avx2(
                                dst, uoff, stride, t0,
                                ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                                ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1]);
                            a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; b16 &= ~bit; b8 &= ~bit; b4 &= ~bit;
                        }
                        if (int0) {
                            if (uoff + 4 < 4 || !ktv_add_i64_ok(s15, 7, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u8_vec_avx2(
                                dst, uoff + 4, stride, 4,
                                ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                                ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1]);
                            ai &= ~bit; bi &= ~bit;
                        }
                    }
                    if (a16 | a8 | a4 | ai) ktv_vp9_lf_row_u8_ptr(dst, dst_len, ro, 1, stride, a16, a8, a4, ai, ctx, lfl + r * 8, use_avx2);
                    if (b16 | b8 | b4 | bi) ktv_vp9_lf_row_u8_ptr(dst, dst_len, ro + 8 * stride, 1, stride, b16, b8, b4, bi, ctx, lfl + (r + 1) * 8, use_avx2);
                }
                lm16 >>= 16; lm8 >>= 16; lm4 >>= 16; lmi >>= 16; r += 2; continue;
            }
            int64_t rs = 0, ro = 0;
            if (ktv_mul_i64_ok(r * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
                ktv_vp9_lf_row_u8_ptr(dst, dst_len, ro, 1, stride, a16, a8, a4, ai, ctx, lfl + r * 8, use_avx2);
            }
            lm16 >>= 8; lm8 >>= 8; lm4 >>= 8; lmi >>= 8; r++;
        }
    } else
#endif
    for (int64_t r = 0; r < 8 && mi_row + r < rows; r++) {
        int64_t rs = 0, ro = 0;
        if (ktv_mul_i64_ok(r * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
            ktv_vp9_lf_row_u8_ptr(
                dst, dst_len, ro, 1, stride,
                (uint32_t)(lm16 & 0xffu), (uint32_t)(lm8 & 0xffu), (uint32_t)(lm4 & 0xffu), (uint32_t)(lmi & 0xffu),
                ctx, lfl + r * 8, use_avx2);
        }
        lm16 >>= 8; lm8 >>= 8; lm4 >>= 8; lmi >>= 8;
    }
    uint64_t am4 = m[3], am8 = m[4], am16 = m[5], ami = m[6];
    for (int64_t r = 0; r < 8 && mi_row + r < rows; r++) {
        int32_t top_ok = (mi_row + r > 0);
        int64_t rs = 0, ro = 0;
        if (ktv_mul_i64_ok(r * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
            ktv_vp9_lf_row_u8_ptr(
                dst, dst_len, ro, stride, 1,
                top_ok ? (uint32_t)(am16 & 0xffu) : 0u,
                top_ok ? (uint32_t)(am8 & 0xffu) : 0u,
                top_ok ? (uint32_t)(am4 & 0xffu) : 0u,
                (uint32_t)(ami & 0xffu),
                ctx, lfl + r * 8, use_avx2);
        }
        am16 >>= 8; am8 >>= 8; am4 >>= 8; ami >>= 8;
    }
}

static void ktv_vp9_lf_sb_ss11_u8(
    const ktv_vp9_mt_ctx *ctx, const uint64_t *m, uint8_t *dst, int64_t dst_len,
    int64_t base, int64_t stride, int64_t mi_row, int32_t use_avx2) {
    if (!(m[7] | m[8] | m[9])) return;
    const uint8_t *lfl_y = (const uint8_t *)(m + 10);
    uint8_t lfl_uv[16] = { 0 };
    int64_t rows = ctx->lf_mi_rows;
    for (int64_t ry = 0; ry < 4; ry++) {
        if (mi_row + ry * 2 >= rows) break;
        for (int64_t c = 0; c < 4; c++) lfl_uv[ry * 4 + c] = lfl_y[ry * 16 + c * 2];
    }
    uint32_t lm4 = (uint32_t)(m[7] & 0xffffu), lm8 = (uint32_t)((m[7] >> 16) & 0xffffu), lm16 = (uint32_t)((m[7] >> 32) & 0xffffu);
    uint32_t lmi = (uint32_t)(m[9] & 0xffffu);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && stride > 0) {
        for (int64_t ry = 0; ry < 4 && mi_row + ry * 2 < rows;) {
            if (ry == 0 && mi_row + 6 < rows) {
                uint32_t a16[4], a8[4], a4[4], ai[4], orig_a16[4];
                for (int k = 0; k < 4; k++) {
                    a16[k] = (lm16 >> (k * 4)) & 15u;
                    a8[k] = (lm8 >> (k * 4)) & 15u;
                    a4[k] = (lm4 >> (k * 4)) & 15u;
                    orig_a16[k] = a16[k];
                    ai[k] = ((lmi >> (k * 4)) & 15u) & ~orig_a16[k];
                }
                int64_t s31 = 0, s15 = 0;
                if (ktv_mul_i64_ok(31, stride, &s31) && ktv_mul_i64_ok(15, stride, &s15)) {
                    for (int c = 0; c < 4; c++) {
                        uint32_t bit = 1u << c;
                        int32_t t0 = ktv_vp9_unit_taps(a16[0], a8[0], a4[0], c);
                        int32_t t1 = ktv_vp9_unit_taps(a16[1], a8[1], a4[1], c);
                        int32_t t2 = ktv_vp9_unit_taps(a16[2], a8[2], a4[2], c);
                        int32_t t3 = ktv_vp9_unit_taps(a16[3], a8[3], a4[3], c);
                        uint32_t int0 = ai[0] & bit, int1 = ai[1] & bit, int2 = ai[2] & bit, int3 = ai[3] & bit;
                        if (!(t0 | t1 | t2 | t3 | int0 | int1 | int2 | int3)) continue;
                        int32_t l0 = lfl_uv[c] & 63, l1 = lfl_uv[4 + c] & 63, l2 = lfl_uv[8 + c] & 63, l3 = lfl_uv[12 + c] & 63;
                        int64_t uoff = base + (int64_t)c * 8;
                        if (t0 == t1 && t0 == t2 && t0 == t3 && int0 == int1 && int0 == int2 && int0 == int3) {
                            int ok = 1;
                            if (t0 != 0) {
                                int64_t half = (t0 == 16) ? 8 : 4, tail = 0, mx = 0;
                                if (uoff >= half && ktv_add_i64_ok(s31, half - 1, &tail) && ktv_add_i64_ok(uoff, tail, &mx) && mx < dst_len) {
                                    ktv_vp9_lf_edge32_vert_u8_vec_avx2(
                                        dst, uoff, stride, t0,
                                        ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                                        ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1],
                                        ctx->lf_mblim[l2], ctx->lf_lim[l2], ctx->lf_hev[l2],
                                        ctx->lf_mblim[l3], ctx->lf_lim[l3], ctx->lf_hev[l3]);
                                    for (int k = 0; k < 4; k++) { a16[k] &= ~bit; a8[k] &= ~bit; a4[k] &= ~bit; }
                                } else ok = 0;
                            }
                            if (ok && int0) {
                                int64_t tail = 0, mx = 0;
                                if (uoff + 4 >= 4 && ktv_add_i64_ok(s31, 7, &tail) && ktv_add_i64_ok(uoff, tail, &mx) && mx < dst_len) {
                                    ktv_vp9_lf_edge32_vert_u8_vec_avx2(
                                        dst, uoff + 4, stride, 4,
                                        ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0],
                                        ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1],
                                        ctx->lf_mblim[l2], ctx->lf_lim[l2], ctx->lf_hev[l2],
                                        ctx->lf_mblim[l3], ctx->lf_lim[l3], ctx->lf_hev[l3]);
                                    for (int k = 0; k < 4; k++) ai[k] &= ~bit;
                                }
                            }
                        }
                        for (int p = 0; p < 2; p++) {
                            int k0 = p * 2, k1 = p * 2 + 1;
                            int32_t tk0 = ktv_vp9_unit_taps(a16[k0], a8[k0], a4[k0], c);
                            int32_t tk1 = ktv_vp9_unit_taps(a16[k1], a8[k1], a4[k1], c);
                            uint32_t ik0 = ai[k0] & bit, ik1 = ai[k1] & bit;
                            if (!(tk0 | tk1 | ik0 | ik1)) continue;
                            int64_t pro = base + (int64_t)k0 * 8 * stride, puoff = pro + (int64_t)c * 8;
                            int32_t lk0 = lfl_uv[k0 * 4 + c] & 63, lk1 = lfl_uv[k1 * 4 + c] & 63;
                            if (tk0 == tk1 && ik0 == ik1) {
                                int ok2 = 1;
                                if (tk0 != 0) {
                                    int64_t half = (tk0 == 16) ? 8 : 4, tail = 0, mx = 0;
                                    if (puoff >= half && ktv_add_i64_ok(s15, half - 1, &tail) && ktv_add_i64_ok(puoff, tail, &mx) && mx < dst_len) {
                                        ktv_vp9_lf_edge16_vert_u8_vec_avx2(
                                            dst, puoff, stride, tk0,
                                            ctx->lf_mblim[lk0], ctx->lf_lim[lk0], ctx->lf_hev[lk0],
                                            ctx->lf_mblim[lk1], ctx->lf_lim[lk1], ctx->lf_hev[lk1]);
                                        a16[k0] &= ~bit; a8[k0] &= ~bit; a4[k0] &= ~bit;
                                        a16[k1] &= ~bit; a8[k1] &= ~bit; a4[k1] &= ~bit;
                                    } else ok2 = 0;
                                }
                                if (ok2 && ik0) {
                                    int64_t tail = 0, mx = 0;
                                    if (puoff + 4 >= 4 && ktv_add_i64_ok(s15, 7, &tail) && ktv_add_i64_ok(puoff, tail, &mx) && mx < dst_len) {
                                        ktv_vp9_lf_edge16_vert_u8_vec_avx2(
                                            dst, puoff + 4, stride, 4,
                                            ctx->lf_mblim[lk0], ctx->lf_lim[lk0], ctx->lf_hev[lk0],
                                            ctx->lf_mblim[lk1], ctx->lf_lim[lk1], ctx->lf_hev[lk1]);
                                        ai[k0] &= ~bit; ai[k1] &= ~bit;
                                    }
                                }
                            }
                            if ((a16[k0] | a8[k0] | a4[k0] | ai[k0]) & bit) {
                                ktv_vp9_lf_unit_u8_ptr(dst, dst_len, puoff, 1, stride, a16[k0] & bit, a8[k0] & bit, a4[k0] & bit, ai[k0] & bit, ctx, lfl_uv[k0 * 4 + c], use_avx2);
                            }
                            if ((a16[k1] | a8[k1] | a4[k1] | ai[k1]) & bit) {
                                ktv_vp9_lf_unit_u8_ptr(dst, dst_len, puoff + 8 * stride, 1, stride, a16[k1] & bit, a8[k1] & bit, a4[k1] & bit, ai[k1] & bit, ctx, lfl_uv[k1 * 4 + c], use_avx2);
                            }
                        }
                    }
                    break;
                }
            }
            uint32_t a16 = lm16 & 15u, a8 = lm8 & 15u, a4 = lm4 & 15u, ai = lmi & 15u;
            if (ry + 1 < 4 && mi_row + (ry + 1) * 2 < rows) {
                uint32_t b16 = (lm16 >> 4) & 15u, b8 = (lm8 >> 4) & 15u, b4 = (lm4 >> 4) & 15u, bi = (lmi >> 4) & 15u;
                int64_t rs = 0, ro = 0, s15 = 0, tail = 0, mx = 0;
                if (ktv_mul_i64_ok(ry * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro) && ktv_mul_i64_ok(15, stride, &s15)) {
                    ai &= ~a16; bi &= ~b16;
                    for (int c = 0; c < 4; c++) {
                        uint32_t bit = 1u << c;
                        int32_t t0 = ktv_vp9_unit_taps(a16, a8, a4, c), t1 = ktv_vp9_unit_taps(b16, b8, b4, c);
                        uint32_t int0 = ai & bit, int1 = bi & bit;
                        if (!(t0 | t1 | int0 | int1)) continue;
                        int32_t l0 = lfl_uv[ry * 4 + c] & 63, l1 = lfl_uv[(ry + 1) * 4 + c] & 63;
                        int64_t uoff = ro + (int64_t)c * 8;
                        if (t0 != t1 || int0 != int1) {
                            if ((a16 | a8 | a4 | int0) & bit) {
                                ktv_vp9_lf_unit_u8_ptr(dst, dst_len, uoff, 1, stride, a16 & bit, a8 & bit, a4 & bit, int0, ctx, lfl_uv[ry * 4 + c], use_avx2);
                                a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; ai &= ~bit;
                            }
                            if ((b16 | b8 | b4 | int1) & bit) {
                                ktv_vp9_lf_unit_u8_ptr(dst, dst_len, uoff + 8 * stride, 1, stride, b16 & bit, b8 & bit, b4 & bit, int1, ctx, lfl_uv[(ry + 1) * 4 + c], use_avx2);
                                b16 &= ~bit; b8 &= ~bit; b4 &= ~bit; bi &= ~bit;
                            }
                            continue;
                        }
                        if (t0 != 0) {
                            int64_t half = (t0 == 16) ? 8 : 4;
                            if (uoff < half || !ktv_add_i64_ok(s15, half - 1, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u8_vec_avx2(dst, uoff, stride, t0, ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0], ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1]);
                            a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; b16 &= ~bit; b8 &= ~bit; b4 &= ~bit;
                        }
                        if (int0) {
                            if (uoff + 4 < 4 || !ktv_add_i64_ok(s15, 7, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u8_vec_avx2(dst, uoff + 4, stride, 4, ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0], ctx->lf_mblim[l1], ctx->lf_lim[l1], ctx->lf_hev[l1]);
                            ai &= ~bit; bi &= ~bit;
                        }
                    }
                    if (a16 | a8 | a4 | ai) ktv_vp9_lf_row_u8_ptr(dst, dst_len, ro, 1, stride, a16, a8, a4, ai, ctx, lfl_uv + ry * 4, use_avx2);
                    if (b16 | b8 | b4 | bi) ktv_vp9_lf_row_u8_ptr(dst, dst_len, ro + 8 * stride, 1, stride, b16, b8, b4, bi, ctx, lfl_uv + (ry + 1) * 4, use_avx2);
                }
                lm16 >>= 8; lm8 >>= 8; lm4 >>= 8; lmi >>= 8; ry += 2; continue;
            }
            int64_t rs = 0, ro = 0;
            if (ktv_mul_i64_ok(ry * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
                ktv_vp9_lf_row_u8_ptr(dst, dst_len, ro, 1, stride, a16, a8, a4, ai, ctx, lfl_uv + ry * 4, use_avx2);
            }
            lm16 >>= 4; lm8 >>= 4; lm4 >>= 4; lmi >>= 4; ry++;
        }
    } else
#endif
    for (int64_t r = 0; r < 8 && mi_row + r < rows; r += 2) {
        int64_t rs = 0, ro = 0;
        if (ktv_mul_i64_ok((r >> 1) * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
            ktv_vp9_lf_row_u8_ptr(dst, dst_len, ro, 1, stride, lm16 & 15u, lm8 & 15u, lm4 & 15u, lmi & 15u, ctx, lfl_uv + r * 2, use_avx2);
        }
        lm16 >>= 4; lm8 >>= 4; lm4 >>= 4; lmi >>= 4;
    }
    uint32_t am4 = (uint32_t)(m[8] & 0xffffu), am8 = (uint32_t)((m[8] >> 16) & 0xffffu), am16 = (uint32_t)((m[8] >> 32) & 0xffffu);
    uint32_t ami = (uint32_t)(m[9] & 0xffffu);
    for (int64_t r = 0; r < 8 && mi_row + r < rows; r += 2) {
        int64_t rs = 0, ro = 0;
        int32_t top_ok = (mi_row + r > 0);
        uint32_t hm4i = (mi_row + r == rows - 1) ? 0u : (ami & 15u);
        if (ktv_mul_i64_ok((r >> 1) * 8, stride, &rs) && ktv_add_i64_ok(base, rs, &ro)) {
            ktv_vp9_lf_row_u8_ptr(
                dst, dst_len, ro, stride, 1,
                top_ok ? (am16 & 15u) : 0u, top_ok ? (am8 & 15u) : 0u, top_ok ? (am4 & 15u) : 0u, hm4i,
                ctx, lfl_uv + r * 2, use_avx2);
        }
        am16 >>= 4; am8 >>= 4; am4 >>= 4; ami >>= 4;
    }
}

void ktv_vp9_lf_frame_u8(
    ktv_bytes_rw py, int64_t yo, int64_t ys,
    ktv_bytes_rw pu, ktv_bytes_rw pv, int64_t uvo, int64_t uvs,
    int64_t y_cap, int64_t uv_cap,
    int64_t sb_rows, int64_t sb_cols, int64_t mi_rows,
    int32_t ssx, int32_t ssy,
    ktv_i32_ro lim, ktv_i32_ro mblim, ktv_i32_ro hev, ktv_u16_ro masks_u16) {
    if (!py.data || !pu.data || !pv.data || !lim.data || !mblim.data || !hev.data || !masks_u16.data) return;
    if (lim.len < 64 || mblim.len < 64 || hev.len < 64) return;
    if (sb_rows <= 0 || sb_cols <= 0 || mi_rows <= 0 || ys <= 0 || uvs <= 0 || y_cap <= 0 || uv_cap <= 0) return;
    if ((ssx != 0 && ssx != 1) || (ssy != 0 && ssy != 1)) return;
    int64_t sb_tot = 0, need_masks = 0;
    if (!ktv_mul_i64_ok(sb_rows, sb_cols, &sb_tot) || !ktv_mul_i64_ok(sb_tot, 72, &need_masks)) return;
    if (masks_u16.len < need_masks) return;
    if (!ktv_span_bounds_ok(py.len, yo, y_cap) || !ktv_span_bounds_ok(pu.len, uvo, uv_cap) ||
        !ktv_span_bounds_ok(pv.len, uvo, uv_cap)) return;

    int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    ktv_vp9_mt_ctx ctx;
    memset(&ctx, 0, offsetof(ktv_vp9_mt_ctx, lf_done));
    ctx.lf_sb_rows = sb_rows;
    ctx.lf_sb_cols = sb_cols;
    ctx.lf_mi_rows = mi_rows;
    ctx.lf_ssx = ssx;
    ctx.lf_ssy = ssy;
    ctx.lf_bd = 8;
    memcpy(ctx.lf_lim, lim.data, 64 * sizeof(int32_t));
    memcpy(ctx.lf_mblim, mblim.data, 64 * sizeof(int32_t));
    memcpy(ctx.lf_hev, hev.data, 64 * sizeof(int32_t));
    uint8_t *dy = py.data + yo, *du = pu.data + uvo, *dv = pv.data + uvo;

    for (int64_t r = 0; r < sb_rows; r++) {
        int64_t mi_row = r * 8;
        int64_t y_row_off = 0, uv_row_off = 0;
        if (!ktv_mul_i64_ok(mi_row << 3, ys, &y_row_off) ||
            !ktv_mul_i64_ok((mi_row << 3) >> ssy, uvs, &uv_row_off)) break;
        for (int64_t c = 0; c < sb_cols; c++) {
            uint64_t m[18];
            ktv_vp9_load_lf_mask(masks_u16.data + (r * sb_cols + c) * 72, m);
            int64_t mi_col = c * 8;
            int64_t y_off = 0, uv_off = 0;
            if (ktv_add_i64_ok(y_row_off, mi_col << 3, &y_off)) {
                ktv_vp9_lf_sb_ss00_u8(&ctx, m, dy, y_cap, y_off, ys, mi_row, use_avx2);
            }
            if (ktv_add_i64_ok(uv_row_off, (mi_col << 3) >> ssx, &uv_off)) {
                if (ssx == 1 && ssy == 1) {
                    ktv_vp9_lf_sb_ss11_u8(&ctx, m, du, uv_cap, uv_off, uvs, mi_row, use_avx2);
                    ktv_vp9_lf_sb_ss11_u8(&ctx, m, dv, uv_cap, uv_off, uvs, mi_row, use_avx2);
                } else {
                    ktv_vp9_lf_sb_ss00_u8(&ctx, m, du, uv_cap, uv_off, uvs, mi_row, use_avx2);
                    ktv_vp9_lf_sb_ss00_u8(&ctx, m, dv, uv_cap, uv_off, uvs, mi_row, use_avx2);
                }
            }
        }
    }
}

static void ktv_vp9_mt_lf_run_chroma_plane(
    const ktv_vp9_mt_ctx *ctx, int32_t plane, int64_t sb_rows, int64_t sb_cols,
    int64_t uvs, int32_t use_u8, int32_t use_avx2) {
    uint8_t *dst8 = (plane == 1) ? ctx->dst_u8 : ctx->dst_v8;
    int64_t len8 = (plane == 1) ? ctx->dst_u8_len : ctx->dst_v8_len;
    uint16_t *dst16 = (plane == 1) ? ctx->dst_u : ctx->dst_v;
    int64_t len16 = (plane == 1) ? ctx->dst_u_len : ctx->dst_v_len;
    const int32_t is_420 = (ctx->lf_ssx == 1 && ctx->lf_ssy == 1);
    for (int64_t r = 0; r < sb_rows; r++) {
        int64_t mi_row = r * 8;
        int64_t uv_row_off = 0;
        if (!ktv_mul_i64_ok((mi_row << 3) >> ctx->lf_ssy, uvs, &uv_row_off)) break;
        for (int64_t c = 0; c < sb_cols; c++) {
            uint64_t m[18];
            ktv_vp9_load_lf_mask(ctx->lf_masks_u16 + (r * sb_cols + c) * 72, m);
            int64_t uv_off = 0;
            if (!ktv_add_i64_ok(uv_row_off, (c * 64) >> ctx->lf_ssx, &uv_off)) continue;
            if (is_420) {
                if (use_u8) ktv_vp9_lf_sb_ss11_u8(ctx, m, dst8, len8, uv_off, uvs, mi_row, use_avx2);
                else ktv_vp9_lf_sb_ss11(ctx, m, dst16, len16, uv_off, uvs, mi_row, use_avx2);
            } else {
                if (use_u8) ktv_vp9_lf_sb_ss00_u8(ctx, m, dst8, len8, uv_off, uvs, mi_row, use_avx2);
                else ktv_vp9_lf_sb_ss00(ctx, m, dst16, len16, uv_off, uvs, mi_row, use_avx2);
            }
        }
    }
}

void ktv_vp9_mt_lf_worker_run(int64_t id) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX) return;
    ktv_vp9_mt_ctx *ctx = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&ctx->in_use, __ATOMIC_ACQUIRE) || ctx->cur_slot < 0 || ctx->cur_slot >= 10) return;
    const int64_t sb_rows = ctx->lf_sb_rows;
    const int64_t sb_cols = ctx->lf_sb_cols;
    if (sb_rows <= 0 || sb_rows > 256 || sb_cols <= 0 || ctx->lf_mi_rows <= 0) return;
    int64_t sb_tot = 0, need_u16 = 0;
    if (!ktv_mul_i64_ok(sb_rows, sb_cols, &sb_tot) || !ktv_mul_i64_ok(sb_tot, 72, &need_u16)) return;
    if (ctx->lf_bd < 8 || ctx->lf_bd > 16 || !ctx->lf_masks_u16 || ctx->lf_masks_len < need_u16) return;
    const int32_t use_u8 = (ctx->lf_bd == 8 && ctx->dst_y8 && ctx->dst_u8 && ctx->dst_v8);
    if (!use_u8 && (!ctx->dst_y || !ctx->dst_u || !ctx->dst_v)) return;
    const int64_t ys = ctx->slot_y_stride[ctx->cur_slot];
    const int64_t uvs = ctx->slot_uv_stride[ctx->cur_slot];
    if (ys <= 0 || uvs <= 0) return;
    const int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);

    // Split U and V planes onto dedicated spin-free workers when >= 4 threads are active.
    const int32_t split_uv = (ctx->fused_n_threads >= 4);
    if (split_uv) {
        int32_t role = __atomic_fetch_add(&ctx->lf_plane_role, 1, __ATOMIC_ACQ_REL);
        if (role == 0 || role == 1) {
            ktv_vp9_mt_lf_run_chroma_plane(ctx, role + 1, sb_rows, sb_cols, uvs, use_u8, use_avx2);
        }
    }

    for (;;) {
        int32_t r = __atomic_fetch_add(&ctx->lf_next_row, 1, __ATOMIC_ACQ_REL);
        if (r >= sb_rows) break;
        int64_t mi_row = (int64_t)r * 8;
        int64_t y_row_off = 0, uv_row_off = 0;
        int ok_row = ktv_mul_i64_ok(mi_row << 3, ys, &y_row_off) &&
                     ktv_mul_i64_ok((mi_row << 3) >> ctx->lf_ssy, uvs, &uv_row_off);
        for (int64_t c = 0; c < sb_cols; c++) {
            if (r > 0) {
                int32_t need = (c + 1 < sb_cols) ? (int32_t)(c + 2) : (int32_t)sb_cols;
                for (int32_t spin = 0; __atomic_load_n(&ctx->lf_done[(r - 1) * 16], __ATOMIC_ACQUIRE) < need; spin++) {
                    if (spin < 1024) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
                        __builtin_ia32_pause();
#endif
                    } else {
#if defined(_WIN32)
                        SwitchToThread();
#else
                        sched_yield();
#endif
                    }
                }
            }
            if (ok_row) {
                uint64_t m[18];
                ktv_vp9_load_lf_mask(ctx->lf_masks_u16 + ((int64_t)r * sb_cols + c) * 72, m);
                int64_t mi_col = c * 8;
                int64_t y_off = 0, uv_off = 0;
                if (ktv_add_i64_ok(y_row_off, mi_col << 3, &y_off)) {
                    if (use_u8) ktv_vp9_lf_sb_ss00_u8(ctx, m, ctx->dst_y8, ctx->dst_y8_len, y_off, ys, mi_row, use_avx2);
                    else ktv_vp9_lf_sb_ss00(ctx, m, ctx->dst_y, ctx->dst_y_len, y_off, ys, mi_row, use_avx2);
                }
                if (!split_uv && ktv_add_i64_ok(uv_row_off, (mi_col << 3) >> ctx->lf_ssx, &uv_off)) {
                    if (ctx->lf_ssx == 1 && ctx->lf_ssy == 1) {
                        if (use_u8) {
                            ktv_vp9_lf_sb_ss11_u8(ctx, m, ctx->dst_u8, ctx->dst_u8_len, uv_off, uvs, mi_row, use_avx2);
                            ktv_vp9_lf_sb_ss11_u8(ctx, m, ctx->dst_v8, ctx->dst_v8_len, uv_off, uvs, mi_row, use_avx2);
                        } else {
                            ktv_vp9_lf_sb_ss11(ctx, m, ctx->dst_u, ctx->dst_u_len, uv_off, uvs, mi_row, use_avx2);
                            ktv_vp9_lf_sb_ss11(ctx, m, ctx->dst_v, ctx->dst_v_len, uv_off, uvs, mi_row, use_avx2);
                        }
                    } else {
                        if (use_u8) {
                            ktv_vp9_lf_sb_ss00_u8(ctx, m, ctx->dst_u8, ctx->dst_u8_len, uv_off, uvs, mi_row, use_avx2);
                            ktv_vp9_lf_sb_ss00_u8(ctx, m, ctx->dst_v8, ctx->dst_v8_len, uv_off, uvs, mi_row, use_avx2);
                        } else {
                            ktv_vp9_lf_sb_ss00(ctx, m, ctx->dst_u, ctx->dst_u_len, uv_off, uvs, mi_row, use_avx2);
                            ktv_vp9_lf_sb_ss00(ctx, m, ctx->dst_v, ctx->dst_v_len, uv_off, uvs, mi_row, use_avx2);
                        }
                    }
                }
            }
            __atomic_store_n(&ctx->lf_done[r * 16], (int32_t)(c + 1), __ATOMIC_RELEASE);
        }
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
KTV_TARGET_AVX2
static void ktv_vp8_inter_pred_avx2_inline(
    uint8_t *dst_ptr, int64_t dst_stride,
    const uint8_t *ref_base, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    int64_t bx, int64_t by, int32_t mv_x, int32_t mv_y,
    int64_t w, int64_t h, int32_t is_bilinear) {
    const int32_t full_x = ktv_vp8_mv_full(mv_x);
    const int32_t full_y = ktv_vp8_mv_full(mv_y);
    const int32_t mx = mv_x - full_x * 8;
    const int32_t my = mv_y - full_y * 8;
    int64_t rx = 0, ry = 0;
    if (!ktv_add_i64_ok(bx, full_x, &rx)) rx = (bx < 0) ? INT64_MIN : INT64_MAX;
    if (!ktv_add_i64_ok(by, full_y, &ry)) ry = (by < 0) ? INT64_MIN : INT64_MAX;

    uint8_t emul[24 * 24];
    const uint8_t *src_ptr = NULL;
    int64_t src_stride = 0;

    if (rx < 2 || ry < 2 || w + 2 >= ref_w - rx || h + 2 >= ref_h - ry) {
        const int64_t ew = w + 5;
        const int64_t eh = h + 5;
        for (int64_t r = 0; r < eh; r++) {
            int64_t cy = ktv_clamp_coord_add(ry, r - 2, ref_h);
            const uint8_t *rrow = ref_base + cy * ref_stride;
            uint8_t *erow = emul + r * 24;
            for (int64_t c = 0; c < ew; c++) {
                erow[c] = rrow[ktv_clamp_coord_add(rx, c - 2, ref_w)];
            }
        }
        src_ptr = emul + 2 * 24 + 2;
        src_stride = 24;
    } else {
        src_ptr = ref_base + ry * ref_stride + rx;
        src_stride = ref_stride;
    }

    if (mx == 0 && my == 0) {
        if (w == 16) {
            for (int64_t r = 0; r < h; r++) {
                _mm_storeu_si128((__m128i *)(dst_ptr + r * dst_stride), _mm_loadu_si128((const __m128i *)(src_ptr + r * src_stride)));
            }
        } else if (w == 8) {
            for (int64_t r = 0; r < h; r++) {
                _mm_storel_epi64((__m128i *)(dst_ptr + r * dst_stride), _mm_loadl_epi64((const __m128i *)(src_ptr + r * src_stride)));
            }
        } else if (w == 4) {
            for (int64_t r = 0; r < h; r++) {
                ktv_store_u32_unaligned(dst_ptr + r * dst_stride, ktv_load_u32_unaligned(src_ptr + r * src_stride));
            }
        } else {
            ktv_vp8_copy_rows_scalar(dst_ptr, dst_stride, src_ptr, src_stride, w, h);
        }
        return;
    }

    const int16_t *fx = is_bilinear ? KTV_VP8_BILINEAR[mx & 7] : KTV_VP8_SIXTAP[mx & 7];
    const int16_t *fy = is_bilinear ? KTV_VP8_BILINEAR[my & 7] : KTV_VP8_SIXTAP[my & 7];

    if (my == 0) { ktv_vp8_horiz_avx2(dst_ptr, dst_stride, src_ptr, src_stride, w, h, fx); return; }
    if (mx == 0) { ktv_vp8_vert_avx2(dst_ptr, dst_stride, src_ptr, src_stride, w, h, fy); return; }

    uint8_t tmp[24 * 16];
    if (fy[0] == 0 && fy[5] == 0) {
        ktv_vp8_horiz_avx2(tmp, 16, src_ptr - src_stride, src_stride, w, h + 3, fx);
        ktv_vp8_vert_avx2(dst_ptr, dst_stride, tmp + 16, 16, w, h, fy);
    } else {
        ktv_vp8_horiz_avx2(tmp, 16, src_ptr - 2 * src_stride, src_stride, w, h + 5, fx);
        ktv_vp8_vert_avx2(dst_ptr, dst_stride, tmp + 2 * 16, 16, w, h, fy);
    }
}

KTV_TARGET_AVX2
static void ktv_vp8_horiz_uv8_avx2(
    const uint8_t *su, const uint8_t *sv, int64_t sstride,
    uint8_t *du, uint8_t *dv, int64_t dstride,
    int64_t h, const int16_t *f) {
    if (f[2] > 127 || f[2] < -128 || f[3] > 127 || f[3] < -128) {
        ktv_vp8_horiz_scalar(du, dstride, su, sstride, 8, h, f);
        ktv_vp8_horiz_scalar(dv, dstride, sv, sstride, 8, h, f);
        return;
    }
    if (f[0] == 0 && f[5] == 0) {
        const __m256i k13 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[1], f[3]));
        const __m256i k24 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[2], f[4]));
        const __m256i sh13 = _mm256_broadcastsi128_si256(_mm_setr_epi8(0, 2, 1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 8, 7, 9));
        const __m256i sh24 = _mm256_broadcastsi128_si256(_mm_setr_epi8(1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 8, 7, 9, 8, 10));
        const __m256i z = _mm256_setzero_si256();
        for (int64_t y = 0; y < h; y++) {
            __m256i v = _mm256_inserti128_si256(
                _mm256_castsi128_si256(_mm_loadu_si128((const __m128i *)(su + y * sstride - 1))),
                _mm_loadu_si128((const __m128i *)(sv + y * sstride - 1)), 1);
            __m256i pA = _mm256_maddubs_epi16(_mm256_shuffle_epi8(v, sh13), k13);
            __m256i pB = _mm256_maddubs_epi16(_mm256_shuffle_epi8(v, sh24), k24);
            __m256i r16 = ktv_vp8_conv_finish_256(pA, pB, z);
            __m256i res = _mm256_packus_epi16(r16, r16);
            _mm_storel_epi64((__m128i *)(du + y * dstride), _mm256_castsi256_si128(res));
            _mm_storel_epi64((__m128i *)(dv + y * dstride), _mm256_extracti128_si256(res, 1));
        }
        return;
    }
    const __m256i k02 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[0], f[2]));
    const __m256i k13 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[1], f[3]));
    const __m256i k45 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[4], f[5]));
    const __m256i sh02 = _mm256_broadcastsi128_si256(_mm_setr_epi8(0, 2, 1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 8, 7, 9));
    const __m256i sh13 = _mm256_broadcastsi128_si256(_mm_setr_epi8(1, 3, 2, 4, 3, 5, 4, 6, 5, 7, 6, 8, 7, 9, 8, 10));
    const __m256i sh45 = _mm256_broadcastsi128_si256(_mm_setr_epi8(4, 5, 5, 6, 6, 7, 7, 8, 8, 9, 9, 10, 10, 11, 11, 12));
    for (int64_t y = 0; y < h; y++) {
        __m256i v = _mm256_set_m128i(
            _mm_loadu_si128((const __m128i *)(sv + y * sstride - 2)),
            _mm_loadu_si128((const __m128i *)(su + y * sstride - 2)));
        __m256i pA = _mm256_maddubs_epi16(_mm256_shuffle_epi8(v, sh02), k02);
        __m256i pB = _mm256_maddubs_epi16(_mm256_shuffle_epi8(v, sh13), k13);
        __m256i pC = _mm256_maddubs_epi16(_mm256_shuffle_epi8(v, sh45), k45);
        __m256i r16 = ktv_vp8_conv_finish_256(pA, pB, pC);
        __m256i res = _mm256_packus_epi16(r16, r16);
        _mm_storel_epi64((__m128i *)(du + y * dstride), _mm256_castsi256_si128(res));
        _mm_storel_epi64((__m128i *)(dv + y * dstride), _mm256_extracti128_si256(res, 1));
    }
}

KTV_TARGET_AVX2
static void ktv_vp8_vert_uv8_avx2(
    const uint8_t *su, const uint8_t *sv, int64_t sstride,
    uint8_t *du, uint8_t *dv, int64_t dstride,
    int64_t h, const int16_t *f) {
    if (f[2] > 127 || f[2] < -128 || f[3] > 127 || f[3] < -128) {
        ktv_vp8_vert_scalar(du, dstride, su, sstride, 8, h, f);
        ktv_vp8_vert_scalar(dv, dstride, sv, sstride, 8, h, f);
        return;
    }
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride;
    if (f[0] == 0 && f[5] == 0) {
        const __m256i k13 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[1], f[3]));
        const __m256i k24 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[2], f[4]));
        const __m256i z = _mm256_setzero_si256();
        __m256i r0 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - sstride)), _mm_loadl_epi64((const __m128i *)(su - sstride)));
        __m256i r1 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)sv), _mm_loadl_epi64((const __m128i *)su));
        __m256i r2 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + sstride)), _mm_loadl_epi64((const __m128i *)(su + sstride)));
        __m256i x_prev = _mm256_unpacklo_epi8(r0, r2);
        for (int64_t y = 0; y < h; y++) {
            __m256i r3 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + y * sstride + s2)), _mm_loadl_epi64((const __m128i *)(su + y * sstride + s2)));
            __m256i x_cur = _mm256_unpacklo_epi8(r1, r3);
            __m256i pA = _mm256_maddubs_epi16(x_prev, k13);
            __m256i pB = _mm256_maddubs_epi16(x_cur, k24);
            __m256i r16 = ktv_vp8_conv_finish_256(pA, pB, z);
            __m256i res = _mm256_packus_epi16(r16, r16);
            _mm_storel_epi64((__m128i *)(du + y * dstride), _mm256_castsi256_si128(res));
            _mm_storel_epi64((__m128i *)(dv + y * dstride), _mm256_extracti128_si256(res, 1));
            r1 = r2; r2 = r3; x_prev = x_cur;
        }
        return;
    }
    const __m256i k02 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[0], f[2]));
    const __m256i k13 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[1], f[3]));
    const __m256i k45 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[4], f[5]));
    __m256i r0 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - s2)), _mm_loadl_epi64((const __m128i *)(su - s2)));
    __m256i r1 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - sstride)), _mm_loadl_epi64((const __m128i *)(su - sstride)));
    __m256i r2 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)sv), _mm_loadl_epi64((const __m128i *)su));
    __m256i r3 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + sstride)), _mm_loadl_epi64((const __m128i *)(su + sstride)));
    __m256i r4 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + s2)), _mm_loadl_epi64((const __m128i *)(su + s2)));
    __m256i x02 = _mm256_unpacklo_epi8(r0, r2);
    __m256i x13 = _mm256_unpacklo_epi8(r1, r3);
    __m256i x24 = _mm256_unpacklo_epi8(r2, r4);
    for (int64_t y = 0; y < h; y++) {
        __m256i r5 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + y * sstride + s3)), _mm_loadl_epi64((const __m128i *)(su + y * sstride + s3)));
        __m256i x35 = _mm256_unpacklo_epi8(r3, r5);
        __m256i pA = _mm256_maddubs_epi16(x02, k02);
        __m256i pB = _mm256_maddubs_epi16(x13, k13);
        __m256i pC = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r4, r5), k45);
        __m256i r16 = ktv_vp8_conv_finish_256(pA, pB, pC);
        __m256i res = _mm256_packus_epi16(r16, r16);
        _mm_storel_epi64((__m128i *)(du + y * dstride), _mm256_castsi256_si128(res));
        _mm_storel_epi64((__m128i *)(dv + y * dstride), _mm256_extracti128_si256(res, 1));
        x02 = x13; x13 = x24; x24 = x35;
        r3 = r4; r4 = r5;
    }
}

KTV_TARGET_AVX2
static void ktv_vp8_pred_uv8_avx2(
    uint8_t *du, uint8_t *dv, const uint8_t *ru, const uint8_t *rv,
    int64_t uv_stride, int64_t uv_w, int64_t uv_h,
    int64_t bx, int64_t by, int32_t mv_x, int32_t mv_y, int32_t is_bilinear) {
    const int32_t full_x = ktv_vp8_mv_full(mv_x);
    const int32_t full_y = ktv_vp8_mv_full(mv_y);
    const int32_t mx = mv_x - full_x * 8;
    const int32_t my = mv_y - full_y * 8;
    int64_t rx = 0, ry = 0;
    if (ktv_add_i64_ok(bx, full_x, &rx) && ktv_add_i64_ok(by, full_y, &ry) &&
        rx >= 2 && ry >= 2 && 10 < uv_w - rx && 10 < uv_h - ry) {
        const uint8_t *su = ru + ry * uv_stride + rx;
        const uint8_t *sv = rv + ry * uv_stride + rx;
        if (mx == 0 && my == 0) {
            for (int64_t r = 0; r < 8; r++) {
                _mm_storel_epi64((__m128i *)(du + r * uv_stride), _mm_loadl_epi64((const __m128i *)(su + r * uv_stride)));
                _mm_storel_epi64((__m128i *)(dv + r * uv_stride), _mm_loadl_epi64((const __m128i *)(sv + r * uv_stride)));
            }
            return;
        }
        const int16_t *fx = is_bilinear ? KTV_VP8_BILINEAR[mx & 7] : KTV_VP8_SIXTAP[mx & 7];
        const int16_t *fy = is_bilinear ? KTV_VP8_BILINEAR[my & 7] : KTV_VP8_SIXTAP[my & 7];
        if (my == 0) { ktv_vp8_horiz_uv8_avx2(su, sv, uv_stride, du, dv, uv_stride, 8, fx); return; }
        if (mx == 0) { ktv_vp8_vert_uv8_avx2(su, sv, uv_stride, du, dv, uv_stride, 8, fy); return; }
        uint8_t tu[13 * 8], tv[13 * 8];
        if (fy[0] == 0 && fy[5] == 0) {
            ktv_vp8_horiz_uv8_avx2(su - uv_stride, sv - uv_stride, uv_stride, tu, tv, 8, 11, fx);
            ktv_vp8_vert_uv8_avx2(tu + 8, tv + 8, 8, du, dv, uv_stride, 8, fy);
        } else {
            ktv_vp8_horiz_uv8_avx2(su - 2 * uv_stride, sv - 2 * uv_stride, uv_stride, tu, tv, 8, 13, fx);
            ktv_vp8_vert_uv8_avx2(tu + 16, tv + 16, 8, du, dv, uv_stride, 8, fy);
        }
        return;
    }
    ktv_vp8_inter_pred_avx2_inline(du, uv_stride, ru, uv_stride, uv_w, uv_h, bx, by, mv_x, mv_y, 8, 8, is_bilinear);
    ktv_vp8_inter_pred_avx2_inline(dv, uv_stride, rv, uv_stride, uv_w, uv_h, bx, by, mv_x, mv_y, 8, 8, is_bilinear);
}

KTV_TARGET_AVX2
static void ktv_vp8_reconstruct_inter_range_avx2(
    uint8_t *buf_y, uint8_t *buf_u, uint8_t *buf_v,
    int64_t y_slot_sz, int64_t uv_slot_sz, int64_t cur_slot,
    int64_t y_stride, int64_t uv_stride, int64_t mb_cols, int64_t mb_rows,
    int64_t row, int64_t col_start, int64_t col_end,
    int32_t full_pix, int32_t is_bilin,
    const int32_t *inter_info, int16_t *row_coeffs, const int32_t *row_eobs) {
    const int64_t y_origin = 16 * y_stride + 16;
    const int64_t uv_origin = 16 * uv_stride + 16;
    const int64_t y_w = mb_cols * 16, y_h = mb_rows * 16;
    const int64_t uv_w = mb_cols * 8, uv_h = mb_rows * 8;
    uint8_t *cy_base = buf_y + cur_slot * y_slot_sz;
    uint8_t *cu_base = buf_u + cur_slot * uv_slot_sz;
    uint8_t *cv_base = buf_v + cur_slot * uv_slot_sz;
    const int64_t row_y_off = y_origin + row * 16 * y_stride;
    const int64_t row_uv_off = uv_origin + row * 8 * uv_stride;

    for (int64_t col = col_start; col < col_end; col++) {
        const int32_t ref_s = inter_info[col * 4];
        if (ref_s < 0 || ref_s >= 4 || ref_s == cur_slot) continue;
        const int32_t mv_x = inter_info[col * 4 + 1];
        const int32_t mv_y = inter_info[col * 4 + 2];
        const int32_t has_nz = inter_info[col * 4 + 3];

        int32_t cmx = (mv_x >= 0) ? ((mv_x + 1) / 2) : -((-mv_x + 1) / 2);
        int32_t cmy = (mv_y >= 0) ? ((mv_y + 1) / 2) : -((-mv_y + 1) / 2);
        if (full_pix) {
            cmx = ktv_vp8_mv_full(cmx) * 8;
            cmy = ktv_vp8_mv_full(cmy) * 8;
        }

        uint8_t *dy = cy_base + row_y_off + col * 16;
        uint8_t *du = cu_base + row_uv_off + col * 8;
        uint8_t *dv = cv_base + row_uv_off + col * 8;
        const uint8_t *ry = buf_y + ref_s * y_slot_sz + y_origin;
        const uint8_t *ru = buf_u + ref_s * uv_slot_sz + uv_origin;
        const uint8_t *rv = buf_v + ref_s * uv_slot_sz + uv_origin;

        ktv_vp8_inter_pred_avx2_inline(dy, y_stride, ry, y_stride, y_w, y_h, col * 16, row * 16, mv_x, mv_y, 16, 16, is_bilin);
        ktv_vp8_pred_uv8_avx2(du, dv, ru, rv, uv_stride, uv_w, uv_h, col * 8, row * 8, cmx, cmy, is_bilin);

        if (!has_nz) continue;

        int16_t *mc = row_coeffs + col * 400;
        const int32_t *me = row_eobs + col * 25;
        if (me[24] != 0) {
            int16_t y2_dc[16] = {0};
            ktv_vp8_walsh4x4_raw(mc + 24 * 16, y2_dc);
            for (int64_t b = 0; b < 16; b++) {
                int64_t coff = b * 16;
                mc[coff] = y2_dc[b];
                int32_t eb = me[b];
                if (eb == 0 && y2_dc[b] != 0) eb = 1;
                if (eb == 0) continue;
                uint8_t *p = dy + (b >> 2) * 4 * y_stride + (b & 3) * 4;
                if (eb == 1) ktv_vp8_dc_only_add_raw(p, p, y_stride, y2_dc[b]);
                else ktv_vp8_idct_add_raw(p, p, y_stride, mc + coff);
            }
        } else {
            for (int64_t b = 0; b < 16; b++) {
                if (me[b] <= 1) continue;
                int64_t coff = b * 16;
                mc[coff] = 0;
                uint8_t *p = dy + (b >> 2) * 4 * y_stride + (b & 3) * 4;
                ktv_vp8_idct_add_raw(p, p, y_stride, mc + coff);
            }
        }
        for (int64_t b = 0; b < 4; b++) {
            int64_t off = (b >> 1) * 4 * uv_stride + (b & 1) * 4;
            int32_t eu = me[16 + b];
            if (eu != 0) {
                int64_t cu = (16 + b) * 16;
                uint8_t *pu = du + off;
                if (eu == 1) ktv_vp8_dc_only_add_raw(pu, pu, uv_stride, mc[cu]);
                else ktv_vp8_idct_add_raw(pu, pu, uv_stride, mc + cu);
            }
            int32_t ev = me[20 + b];
            if (ev != 0) {
                int64_t cv = (20 + b) * 16;
                uint8_t *pv = dv + off;
                if (ev == 1) ktv_vp8_dc_only_add_raw(pv, pv, uv_stride, mc[cv]);
                else ktv_vp8_idct_add_raw(pv, pv, uv_stride, mc + cv);
            }
        }
    }
}
#endif

void ktv_vp8_reconstruct_inter_mb(
    ktv_bytes_rw dst_y, ktv_bytes_ro ref_y, int64_t y_off, int64_t y_stride,
    int64_t y_origin, int64_t y_w, int64_t y_h,
    ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, ktv_bytes_ro ref_u, ktv_bytes_ro ref_v,
    int64_t uv_off, int64_t uv_stride, int64_t uv_origin, int64_t uv_w, int64_t uv_h,
    int64_t col, int64_t row, int32_t mv_x, int32_t mv_y,
    int32_t cmv_x, int32_t cmv_y, int32_t is_bilin, int32_t has_nonzero,
    ktv_i16_rw coeffs, int64_t c_base, ktv_i32_ro eobs, int64_t e_base) {
    if (!dst_y.data || !ref_y.data || !dst_u.data || !dst_v.data || !ref_u.data || !ref_v.data) return;
    if (!ktv_plane_bounds_ok(dst_y.len, y_off, y_stride, 16, 16)) return;
    if (!ktv_plane_bounds_ok(dst_u.len, uv_off, uv_stride, 8, 8)) return;
    if (!ktv_plane_bounds_ok(dst_v.len, uv_off, uv_stride, 8, 8)) return;
    if (!ktv_plane_bounds_ok(ref_y.len, y_origin, y_stride, y_w, y_h)) return;
    if (!ktv_plane_bounds_ok(ref_u.len, uv_origin, uv_stride, uv_w, uv_h)) return;
    if (!ktv_plane_bounds_ok(ref_v.len, uv_origin, uv_stride, uv_w, uv_h)) return;
    if (has_nonzero) {
        if (!coeffs.data || !eobs.data) return;
        if (!ktv_span_bounds_ok(coeffs.len, c_base, 400) || !ktv_span_bounds_ok(eobs.len, e_base, 16)) return;
    }

    const int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    uint8_t *dy = dst_y.data + y_off;
    uint8_t *du = dst_u.data + uv_off;
    uint8_t *dv = dst_v.data + uv_off;
    int64_t bx = 0, by = 0, uvx = 0, uvy = 0;
    if (!ktv_mul_i64_ok(col, 16, &bx) || !ktv_mul_i64_ok(row, 16, &by) ||
        !ktv_mul_i64_ok(col, 8, &uvx) || !ktv_mul_i64_ok(row, 8, &uvy)) return;
    ktv_vp8_inter_pred_raw(dy, y_stride, ref_y.data + y_origin, y_stride, y_w, y_h, bx, by, mv_x, mv_y, 16, 16, is_bilin, use_avx2);
    ktv_vp8_inter_pred_raw(du, uv_stride, ref_u.data + uv_origin, uv_stride, uv_w, uv_h, uvx, uvy, cmv_x, cmv_y, 8, 8, is_bilin, use_avx2);
    ktv_vp8_inter_pred_raw(dv, uv_stride, ref_v.data + uv_origin, uv_stride, uv_w, uv_h, uvx, uvy, cmv_x, cmv_y, 8, 8, is_bilin, use_avx2);
    if (!has_nonzero) return;
    ktv_vp8_reconstruct_y2_blocks(dst_y, y_off, y_stride, coeffs, c_base, eobs, e_base);
    ktv_i16_ro cro = { coeffs.data, coeffs.len };
    ktv_vp8_apply_uv_residuals(dst_u, dst_v, uv_off, uv_stride, cro, c_base, eobs, e_base);
}

void ktv_vp8_reconstruct_inter_range(
    ktv_bytes_rw buf_y, ktv_bytes_rw buf_u, ktv_bytes_rw buf_v,
    int64_t y_slot_sz, int64_t uv_slot_sz, int64_t cur_slot,
    int64_t y_stride, int64_t uv_stride, int64_t mb_cols, int64_t mb_rows,
    int64_t row, int64_t col_start, int64_t col_end,
    int32_t full_pix, int32_t is_bilin,
    ktv_i32_ro inter_info, ktv_i16_rw row_coeffs, ktv_i32_ro row_eobs) {
    if (!buf_y.data || !buf_u.data || !buf_v.data || !inter_info.data || !row_coeffs.data || !row_eobs.data) return;
    if (cur_slot < 0 || cur_slot >= 4 || mb_cols <= 0 || mb_rows <= 0 || row < 0 || row >= mb_rows) return;
    if (col_start < 0 || col_end > mb_cols || col_start >= col_end) return;
    if (y_slot_sz <= 0 || uv_slot_sz <= 0) return;
    int64_t y_w = 0, y_h = 0, uv_w = 0, uv_h = 0;
    int64_t y_min_str = 0, uv_min_str = 0, y_tot = 0, uv_tot = 0;
    if (!ktv_mul_i64_ok(mb_cols, 16, &y_w) || !ktv_mul_i64_ok(mb_rows, 16, &y_h) ||
        !ktv_mul_i64_ok(mb_cols, 8, &uv_w) || !ktv_mul_i64_ok(mb_rows, 8, &uv_h)) return;
    if (!ktv_add_i64_ok(y_w, 16, &y_min_str) || !ktv_add_i64_ok(uv_w, 16, &uv_min_str)) return;
    if (y_stride < y_min_str || uv_stride < uv_min_str) return;
    if (!ktv_mul_i64_ok(4, y_slot_sz, &y_tot) || !ktv_mul_i64_ok(4, uv_slot_sz, &uv_tot)) return;
    if (y_tot > buf_y.len || uv_tot > buf_u.len || uv_tot > buf_v.len) return;
    int64_t y_origin = 0, uv_origin = 0;
    if (!ktv_mul_i64_ok(16, y_stride, &y_origin) || !ktv_add_i64_ok(y_origin, 16, &y_origin)) return;
    if (!ktv_mul_i64_ok(16, uv_stride, &uv_origin) || !ktv_add_i64_ok(uv_origin, 16, &uv_origin)) return;
    if (!ktv_plane_bounds_ok(y_slot_sz, y_origin, y_stride, y_w, y_h)) return;
    if (!ktv_plane_bounds_ok(uv_slot_sz, uv_origin, uv_stride, uv_w, uv_h)) return;
    int64_t info_need = 0, coeff_need = 0, eob_need = 0;
    if (!ktv_mul_i64_ok(mb_cols, 4, &info_need) || !ktv_mul_i64_ok(mb_cols, 400, &coeff_need) ||
        !ktv_mul_i64_ok(mb_cols, 25, &eob_need)) return;
    if (inter_info.len < info_need || row_coeffs.len < coeff_need || row_eobs.len < eob_need) return;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2)) {
        ktv_vp8_reconstruct_inter_range_avx2(
            buf_y.data, buf_u.data, buf_v.data, y_slot_sz, uv_slot_sz, cur_slot,
            y_stride, uv_stride, mb_cols, mb_rows, row, col_start, col_end,
            full_pix, is_bilin, inter_info.data, row_coeffs.data, row_eobs.data);
        return;
    }
#endif
    for (int64_t col = col_start; col < col_end; col++) {
        int32_t ref_s = inter_info.data[col * 4];
        if (ref_s < 0 || ref_s >= 4 || ref_s == cur_slot) continue;
        int32_t mv_x = inter_info.data[col * 4 + 1], mv_y = inter_info.data[col * 4 + 2], has_nz = inter_info.data[col * 4 + 3];
        int32_t cmx = (mv_x >= 0) ? ((mv_x + 1) / 2) : -((-mv_x + 1) / 2);
        int32_t cmy = (mv_y >= 0) ? ((mv_y + 1) / 2) : -((-mv_y + 1) / 2);
        if (full_pix) { cmx = ktv_vp8_mv_full(cmx) * 8; cmy = ktv_vp8_mv_full(cmy) * 8; }
        ktv_bytes_rw dy = { buf_y.data + cur_slot * y_slot_sz, y_slot_sz };
        ktv_bytes_ro ry = { buf_y.data + ref_s * y_slot_sz, y_slot_sz };
        ktv_bytes_rw du = { buf_u.data + cur_slot * uv_slot_sz, uv_slot_sz };
        ktv_bytes_rw dv = { buf_v.data + cur_slot * uv_slot_sz, uv_slot_sz };
        ktv_bytes_ro ru = { buf_u.data + ref_s * uv_slot_sz, uv_slot_sz };
        ktv_bytes_ro rv = { buf_v.data + ref_s * uv_slot_sz, uv_slot_sz };
        ktv_vp8_reconstruct_inter_mb(
            dy, ry, y_origin + row * 16 * y_stride + col * 16, y_stride, y_origin, mb_cols * 16, mb_rows * 16,
            du, dv, ru, rv, uv_origin + row * 8 * uv_stride + col * 8, uv_stride, uv_origin, mb_cols * 8, mb_rows * 8,
            col, row, mv_x, mv_y, cmx, cmy, is_bilin, has_nz, row_coeffs, col * 400, row_eobs, col * 25);
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
// Moved ktv_vp8_tr_16x8_to_8x16 and ktv_vp8_store_8x16_to_16x8 above VP9 LF.

KTV_TARGET_AVX2
KTV_TARGET_AVX2
static inline void ktv_vp8_tr_16x4_to_4x16(const __m128i rows[16], __m128i cols[4]) {
    __m128i t0 = _mm_unpacklo_epi8(rows[0], rows[1]);
    __m128i t1 = _mm_unpacklo_epi8(rows[2], rows[3]);
    __m128i t2 = _mm_unpacklo_epi8(rows[4], rows[5]);
    __m128i t3 = _mm_unpacklo_epi8(rows[6], rows[7]);
    __m128i u0 = _mm_unpacklo_epi16(t0, t1);
    __m128i u2 = _mm_unpacklo_epi16(t2, t3);
    __m128i c0 = _mm_unpacklo_epi32(u0, u2);
    __m128i c1 = _mm_unpackhi_epi32(u0, u2);

    __m128i s0 = _mm_unpacklo_epi8(rows[8], rows[9]);
    __m128i s1 = _mm_unpacklo_epi8(rows[10], rows[11]);
    __m128i s2 = _mm_unpacklo_epi8(rows[12], rows[13]);
    __m128i s3 = _mm_unpacklo_epi8(rows[14], rows[15]);
    __m128i v0 = _mm_unpacklo_epi16(s0, s1);
    __m128i v2 = _mm_unpacklo_epi16(s2, s3);
    __m128i d0 = _mm_unpacklo_epi32(v0, v2);
    __m128i d1 = _mm_unpackhi_epi32(v0, v2);

    cols[0] = _mm_unpacklo_epi64(c0, d0);
    cols[1] = _mm_unpackhi_epi64(c0, d0);
    cols[2] = _mm_unpacklo_epi64(c1, d1);
    cols[3] = _mm_unpackhi_epi64(c1, d1);
}

KTV_TARGET_AVX2
static inline void ktv_vp8_store_u32_4(uint8_t *p, int64_t stride, __m128i v) {
    uint32_t r0 = (uint32_t)_mm_cvtsi128_si32(v);
    uint32_t r1 = (uint32_t)_mm_extract_epi32(v, 1);
    uint32_t r2 = (uint32_t)_mm_extract_epi32(v, 2);
    uint32_t r3 = (uint32_t)_mm_extract_epi32(v, 3);
    memcpy(p + 0 * stride, &r0, 4);
    memcpy(p + 1 * stride, &r1, 4);
    memcpy(p + 2 * stride, &r2, 4);
    memcpy(p + 3 * stride, &r3, 4);
}

KTV_TARGET_AVX2
static inline void ktv_vp8_store_4x16_to_16x4(uint8_t *p, int64_t stride, const __m128i cols[4]) {
    __m128i x0 = _mm_unpacklo_epi8(cols[0], cols[1]);
    __m128i x1 = _mm_unpacklo_epi8(cols[2], cols[3]);
    ktv_vp8_store_u32_4(p + 0 * stride, stride, _mm_unpacklo_epi16(x0, x1));
    ktv_vp8_store_u32_4(p + 4 * stride, stride, _mm_unpackhi_epi16(x0, x1));
    __m128i hx0 = _mm_unpackhi_epi8(cols[0], cols[1]);
    __m128i hx1 = _mm_unpackhi_epi8(cols[2], cols[3]);
    ktv_vp8_store_u32_4(p + 8 * stride, stride, _mm_unpacklo_epi16(hx0, hx1));
    ktv_vp8_store_u32_4(p + 12 * stride, stride, _mm_unpackhi_epi16(hx0, hx1));
}

KTV_TARGET_AVX2
static inline void ktv_vp8_store_16x16_from_8x16(
    uint8_t *p, int64_t stride, const __m128i lo_cols[8], const __m128i hi_cols[8]) {
    __m128i lx0 = _mm_unpacklo_epi8(lo_cols[0], lo_cols[1]);
    __m128i lx1 = _mm_unpacklo_epi8(lo_cols[2], lo_cols[3]);
    __m128i lx2 = _mm_unpacklo_epi8(lo_cols[4], lo_cols[5]);
    __m128i lx3 = _mm_unpacklo_epi8(lo_cols[6], lo_cols[7]);
    __m128i ly0 = _mm_unpacklo_epi16(lx0, lx1), ly1 = _mm_unpackhi_epi16(lx0, lx1);
    __m128i ly2 = _mm_unpacklo_epi16(lx2, lx3), ly3 = _mm_unpackhi_epi16(lx2, lx3);
    __m128i lz0 = _mm_unpacklo_epi32(ly0, ly2), lz1 = _mm_unpackhi_epi32(ly0, ly2);
    __m128i lz2 = _mm_unpacklo_epi32(ly1, ly3), lz3 = _mm_unpackhi_epi32(ly1, ly3);
    __m128i rx0 = _mm_unpacklo_epi8(hi_cols[0], hi_cols[1]);
    __m128i rx1 = _mm_unpacklo_epi8(hi_cols[2], hi_cols[3]);
    __m128i rx2 = _mm_unpacklo_epi8(hi_cols[4], hi_cols[5]);
    __m128i rx3 = _mm_unpacklo_epi8(hi_cols[6], hi_cols[7]);
    __m128i ry0 = _mm_unpacklo_epi16(rx0, rx1), ry1 = _mm_unpackhi_epi16(rx0, rx1);
    __m128i ry2 = _mm_unpacklo_epi16(rx2, rx3), ry3 = _mm_unpackhi_epi16(rx2, rx3);
    __m128i rz0 = _mm_unpacklo_epi32(ry0, ry2), rz1 = _mm_unpackhi_epi32(ry0, ry2);
    __m128i rz2 = _mm_unpacklo_epi32(ry1, ry3), rz3 = _mm_unpackhi_epi32(ry1, ry3);
    _mm_storeu_si128((__m128i *)(p + 0 * stride), _mm_unpacklo_epi64(lz0, rz0));
    _mm_storeu_si128((__m128i *)(p + 1 * stride), _mm_unpackhi_epi64(lz0, rz0));
    _mm_storeu_si128((__m128i *)(p + 2 * stride), _mm_unpacklo_epi64(lz1, rz1));
    _mm_storeu_si128((__m128i *)(p + 3 * stride), _mm_unpackhi_epi64(lz1, rz1));
    _mm_storeu_si128((__m128i *)(p + 4 * stride), _mm_unpacklo_epi64(lz2, rz2));
    _mm_storeu_si128((__m128i *)(p + 5 * stride), _mm_unpackhi_epi64(lz2, rz2));
    _mm_storeu_si128((__m128i *)(p + 6 * stride), _mm_unpacklo_epi64(lz3, rz3));
    _mm_storeu_si128((__m128i *)(p + 7 * stride), _mm_unpackhi_epi64(lz3, rz3));

    __m128i hlx0 = _mm_unpackhi_epi8(lo_cols[0], lo_cols[1]);
    __m128i hlx1 = _mm_unpackhi_epi8(lo_cols[2], lo_cols[3]);
    __m128i hlx2 = _mm_unpackhi_epi8(lo_cols[4], lo_cols[5]);
    __m128i hlx3 = _mm_unpackhi_epi8(lo_cols[6], lo_cols[7]);
    __m128i hly0 = _mm_unpacklo_epi16(hlx0, hlx1), hly1 = _mm_unpackhi_epi16(hlx0, hlx1);
    __m128i hly2 = _mm_unpacklo_epi16(hlx2, hlx3), hly3 = _mm_unpackhi_epi16(hlx2, hlx3);
    __m128i hlz0 = _mm_unpacklo_epi32(hly0, hly2), hlz1 = _mm_unpackhi_epi32(hly0, hly2);
    __m128i hlz2 = _mm_unpacklo_epi32(hly1, hly3), hlz3 = _mm_unpackhi_epi32(hly1, hly3);
    __m128i hrx0 = _mm_unpackhi_epi8(hi_cols[0], hi_cols[1]);
    __m128i hrx1 = _mm_unpackhi_epi8(hi_cols[2], hi_cols[3]);
    __m128i hrx2 = _mm_unpackhi_epi8(hi_cols[4], hi_cols[5]);
    __m128i hrx3 = _mm_unpackhi_epi8(hi_cols[6], hi_cols[7]);
    __m128i hry0 = _mm_unpacklo_epi16(hrx0, hrx1), hry1 = _mm_unpackhi_epi16(hrx0, hrx1);
    __m128i hry2 = _mm_unpacklo_epi16(hrx2, hrx3), hry3 = _mm_unpackhi_epi16(hrx2, hrx3);
    __m128i hrz0 = _mm_unpacklo_epi32(hry0, hry2), hrz1 = _mm_unpackhi_epi32(hry0, hry2);
    __m128i hrz2 = _mm_unpacklo_epi32(hry1, hry3), hrz3 = _mm_unpackhi_epi32(hry1, hry3);
    _mm_storeu_si128((__m128i *)(p + 8 * stride), _mm_unpacklo_epi64(hlz0, hrz0));
    _mm_storeu_si128((__m128i *)(p + 9 * stride), _mm_unpackhi_epi64(hlz0, hrz0));
    _mm_storeu_si128((__m128i *)(p + 10 * stride), _mm_unpacklo_epi64(hlz1, hrz1));
    _mm_storeu_si128((__m128i *)(p + 11 * stride), _mm_unpackhi_epi64(hlz1, hrz1));
    _mm_storeu_si128((__m128i *)(p + 12 * stride), _mm_unpacklo_epi64(hlz2, hrz2));
    _mm_storeu_si128((__m128i *)(p + 13 * stride), _mm_unpackhi_epi64(hlz2, hrz2));
    _mm_storeu_si128((__m128i *)(p + 14 * stride), _mm_unpacklo_epi64(hlz3, hrz3));
    _mm_storeu_si128((__m128i *)(p + 15 * stride), _mm_unpackhi_epi64(hlz3, hrz3));
}

KTV_TARGET_AVX2
static inline void ktv_vp8_store_uv_4x8(uint8_t *pu, uint8_t *pv, int64_t stride, const __m128i cols[4]) {
    __m128i x0 = _mm_unpacklo_epi8(cols[0], cols[1]);
    __m128i x1 = _mm_unpacklo_epi8(cols[2], cols[3]);
    ktv_vp8_store_u32_4(pu + 0 * stride, stride, _mm_unpacklo_epi16(x0, x1));
    ktv_vp8_store_u32_4(pu + 4 * stride, stride, _mm_unpackhi_epi16(x0, x1));
    __m128i hx0 = _mm_unpackhi_epi8(cols[0], cols[1]);
    __m128i hx1 = _mm_unpackhi_epi8(cols[2], cols[3]);
    ktv_vp8_store_u32_4(pv + 0 * stride, stride, _mm_unpacklo_epi16(hx0, hx1));
    ktv_vp8_store_u32_4(pv + 4 * stride, stride, _mm_unpackhi_epi16(hx0, hx1));
}

KTV_TARGET_AVX2
static inline void ktv_vp8_store_uv_8x8(uint8_t *pu, uint8_t *pv, int64_t stride, const __m128i cols[8]) {
    __m128i x0 = _mm_unpacklo_epi8(cols[0], cols[1]);
    __m128i x1 = _mm_unpacklo_epi8(cols[2], cols[3]);
    __m128i x2 = _mm_unpacklo_epi8(cols[4], cols[5]);
    __m128i x3 = _mm_unpacklo_epi8(cols[6], cols[7]);
    __m128i y0 = _mm_unpacklo_epi16(x0, x1);
    __m128i y1 = _mm_unpackhi_epi16(x0, x1);
    __m128i y2 = _mm_unpacklo_epi16(x2, x3);
    __m128i y3 = _mm_unpackhi_epi16(x2, x3);
    __m128i z0 = _mm_unpacklo_epi32(y0, y2);
    __m128i z1 = _mm_unpackhi_epi32(y0, y2);
    __m128i z2 = _mm_unpacklo_epi32(y1, y3);
    __m128i z3 = _mm_unpackhi_epi32(y1, y3);
    _mm_storel_epi64((__m128i *)(pu + 0 * stride), z0);
    _mm_storel_epi64((__m128i *)(pu + 1 * stride), _mm_srli_si128(z0, 8));
    _mm_storel_epi64((__m128i *)(pu + 2 * stride), z1);
    _mm_storel_epi64((__m128i *)(pu + 3 * stride), _mm_srli_si128(z1, 8));
    _mm_storel_epi64((__m128i *)(pu + 4 * stride), z2);
    _mm_storel_epi64((__m128i *)(pu + 5 * stride), _mm_srli_si128(z2, 8));
    _mm_storel_epi64((__m128i *)(pu + 6 * stride), z3);
    _mm_storel_epi64((__m128i *)(pu + 7 * stride), _mm_srli_si128(z3, 8));

    __m128i hx0 = _mm_unpackhi_epi8(cols[0], cols[1]);
    __m128i hx1 = _mm_unpackhi_epi8(cols[2], cols[3]);
    __m128i hx2 = _mm_unpackhi_epi8(cols[4], cols[5]);
    __m128i hx3 = _mm_unpackhi_epi8(cols[6], cols[7]);
    __m128i hy0 = _mm_unpacklo_epi16(hx0, hx1);
    __m128i hy1 = _mm_unpackhi_epi16(hx0, hx1);
    __m128i hy2 = _mm_unpacklo_epi16(hx2, hx3);
    __m128i hy3 = _mm_unpackhi_epi16(hx2, hx3);
    __m128i hz0 = _mm_unpacklo_epi32(hy0, hy2);
    __m128i hz1 = _mm_unpackhi_epi32(hy0, hy2);
    __m128i hz2 = _mm_unpacklo_epi32(hy1, hy3);
    __m128i hz3 = _mm_unpackhi_epi32(hy1, hy3);
    _mm_storel_epi64((__m128i *)(pv + 0 * stride), hz0);
    _mm_storel_epi64((__m128i *)(pv + 1 * stride), _mm_srli_si128(hz0, 8));
    _mm_storel_epi64((__m128i *)(pv + 2 * stride), hz1);
    _mm_storel_epi64((__m128i *)(pv + 3 * stride), _mm_srli_si128(hz1, 8));
    _mm_storel_epi64((__m128i *)(pv + 4 * stride), hz2);
    _mm_storel_epi64((__m128i *)(pv + 5 * stride), _mm_srli_si128(hz2, 8));
    _mm_storel_epi64((__m128i *)(pv + 6 * stride), hz3);
    _mm_storel_epi64((__m128i *)(pv + 7 * stride), _mm_srli_si128(hz3, 8));
}

KTV_TARGET_AVX2
static inline __m256i ktv_vp8_absdiff_u8_256(__m256i a, __m256i b) {
    return _mm256_or_si256(_mm256_subs_epu8(a, b), _mm256_subs_epu8(b, a));
}

KTV_TARGET_AVX2
static inline uint64_t ktv_vp8_lf_filter_32_avx2(
    __m256i *vp3, __m256i *vp2, __m256i *vp1, __m256i *vp0,
    __m256i *vq0, __m256i *vq1, __m256i *vq2, __m256i *vq3,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh, int32_t is_mb_edge) {
    const int32_t mblim = 2 * edge_lim + int_lim;
    const __m256i z8 = _mm256_setzero_si256();
    const __m256i p3 = *vp3, p2 = *vp2, p1 = *vp1, p0 = *vp0;
    const __m256i q0 = *vq0, q1 = *vq1, q2 = *vq2, q3 = *vq3;
    __m256i f8 = _mm256_max_epu8(ktv_vp8_absdiff_u8_256(p3, p2), ktv_vp8_absdiff_u8_256(p2, p1));
    f8 = _mm256_max_epu8(f8, ktv_vp8_absdiff_u8_256(p1, p0));
    f8 = _mm256_max_epu8(f8, ktv_vp8_absdiff_u8_256(q3, q2));
    f8 = _mm256_max_epu8(f8, ktv_vp8_absdiff_u8_256(q2, q1));
    f8 = _mm256_max_epu8(f8, ktv_vp8_absdiff_u8_256(q1, q0));
    __m256i ok_flat = _mm256_cmpeq_epi8(_mm256_subs_epu8(f8, _mm256_set1_epi8((char)(uint8_t)int_lim)), z8);

    __m256i d0 = ktv_vp8_absdiff_u8_256(p0, q0);
    __m256i d1h = _mm256_and_si256(_mm256_srli_epi16(ktv_vp8_absdiff_u8_256(p1, q1), 1), _mm256_set1_epi8(0x7f));
    __m256i ed8 = _mm256_adds_epu8(_mm256_adds_epu8(d0, d0), d1h);
    __m256i ok_edge = _mm256_cmpeq_epi8(_mm256_subs_epu8(ed8, _mm256_set1_epi8((char)(uint8_t)mblim)), z8);
    __m256i active = _mm256_and_si256(ok_flat, ok_edge);
    uint32_t act_mask = (uint32_t)_mm256_movemask_epi8(active);
    if (!act_mask) return 0u;

    const __m256i sign80 = _mm256_set1_epi8((char)0x80);
    __m256i ps1 = _mm256_xor_si256(p1, sign80), ps0 = _mm256_xor_si256(p0, sign80);
    __m256i qs0 = _mm256_xor_si256(q0, sign80), qs1 = _mm256_xor_si256(q1, sign80);
    __m256i hev_d = _mm256_max_epu8(ktv_vp8_absdiff_u8_256(p1, p0), ktv_vp8_absdiff_u8_256(q1, q0));
    __m256i hev = _mm256_xor_si256(_mm256_cmpeq_epi8(_mm256_subs_epu8(hev_d, _mm256_set1_epi8((char)(uint8_t)hev_thresh)), z8), _mm256_set1_epi8(-1));
    __m256i ps1_qs1 = _mm256_subs_epi8(ps1, qs1);
    __m256i q0_sub_p0 = _mm256_subs_epi8(qs0, ps0);

    __m256i flt = _mm256_and_si256(hev, ps1_qs1);
    flt = _mm256_adds_epi8(_mm256_adds_epi8(_mm256_adds_epi8(flt, q0_sub_p0), q0_sub_p0), q0_sub_p0);
    __m256i f1_s = _mm256_adds_epi8(flt, _mm256_set1_epi8(4));
    __m256i f2_s = _mm256_adds_epi8(flt, _mm256_set1_epi8(3));
    __m256i f1 = _mm256_sub_epi8(_mm256_and_si256(_mm256_srli_epi16(_mm256_xor_si256(f1_s, sign80), 3), _mm256_set1_epi8(0x1f)), _mm256_set1_epi8(16));
    __m256i f2 = _mm256_sub_epi8(_mm256_and_si256(_mm256_srli_epi16(_mm256_xor_si256(f2_s, sign80), 3), _mm256_set1_epi8(0x1f)), _mm256_set1_epi8(16));
    __m256i o_q0 = _mm256_xor_si256(_mm256_subs_epi8(qs0, f1), sign80);
    __m256i o_p0 = _mm256_xor_si256(_mm256_adds_epi8(ps0, f2), sign80);
    __m256i outer_m = _mm256_andnot_si256(hev, active);
    uint32_t outer_mask = (uint32_t)_mm256_movemask_epi8(outer_m);
    __m256i np0 = _mm256_blendv_epi8(p0, o_p0, active);
    __m256i nq0 = _mm256_blendv_epi8(q0, o_q0, active);
    __m256i np1 = p1, nq1 = q1, np2 = p2, nq2 = q2;

    if (outer_mask) {
        if (!is_mb_edge) {
            __m256i fout = _mm256_sub_epi8(_mm256_avg_epu8(_mm256_xor_si256(f1, sign80), z8), _mm256_set1_epi8(64));
            __m256i o_q1 = _mm256_xor_si256(_mm256_subs_epi8(qs1, fout), sign80);
            __m256i o_p1 = _mm256_xor_si256(_mm256_adds_epi8(ps1, fout), sign80);
            np1 = _mm256_blendv_epi8(p1, o_p1, outer_m);
            nq1 = _mm256_blendv_epi8(q1, o_q1, outer_m);
        } else {
            __m256i w8 = _mm256_adds_epi8(_mm256_adds_epi8(_mm256_adds_epi8(ps1_qs1, q0_sub_p0), q0_sub_p0), q0_sub_p0);
            __m256i w16_lo = _mm256_cvtepi8_epi16(_mm256_castsi256_si128(w8));
            __m256i w16_hi = _mm256_cvtepi8_epi16(_mm256_extracti128_si256(w8, 1));
            const __m256i v63 = _mm256_set1_epi16(63);
            __m256i l9 = _mm256_add_epi16(_mm256_slli_epi16(w16_lo, 3), w16_lo);
            __m256i h9 = _mm256_add_epi16(_mm256_slli_epi16(w16_hi, 3), w16_hi);
            __m256i l18 = _mm256_add_epi16(l9, l9), h18 = _mm256_add_epi16(h9, h9);
            __m256i l27 = _mm256_add_epi16(l18, l9), h27 = _mm256_add_epi16(h18, h9);
            __m256i a0_8 = _mm256_permute4x64_epi64(_mm256_packs_epi16(
                _mm256_srai_epi16(_mm256_add_epi16(l27, v63), 7),
                _mm256_srai_epi16(_mm256_add_epi16(h27, v63), 7)), 0xD8);
            __m256i a1_8 = _mm256_permute4x64_epi64(_mm256_packs_epi16(
                _mm256_srai_epi16(_mm256_add_epi16(l18, v63), 7),
                _mm256_srai_epi16(_mm256_add_epi16(h18, v63), 7)), 0xD8);
            __m256i a2_8 = _mm256_permute4x64_epi64(_mm256_packs_epi16(
                _mm256_srai_epi16(_mm256_add_epi16(l9, v63), 7),
                _mm256_srai_epi16(_mm256_add_epi16(h9, v63), 7)), 0xD8);
            __m256i ps2 = _mm256_xor_si256(p2, sign80), qs2 = _mm256_xor_si256(q2, sign80);
            np0 = _mm256_blendv_epi8(np0, _mm256_xor_si256(_mm256_adds_epi8(ps0, a0_8), sign80), outer_m);
            nq0 = _mm256_blendv_epi8(nq0, _mm256_xor_si256(_mm256_subs_epi8(qs0, a0_8), sign80), outer_m);
            np1 = _mm256_blendv_epi8(np1, _mm256_xor_si256(_mm256_adds_epi8(ps1, a1_8), sign80), outer_m);
            nq1 = _mm256_blendv_epi8(nq1, _mm256_xor_si256(_mm256_subs_epi8(qs1, a1_8), sign80), outer_m);
            np2 = _mm256_blendv_epi8(np2, _mm256_xor_si256(_mm256_adds_epi8(ps2, a2_8), sign80), outer_m);
            nq2 = _mm256_blendv_epi8(nq2, _mm256_xor_si256(_mm256_subs_epi8(qs2, a2_8), sign80), outer_m);
        }
    }
    *vp0 = np0; *vq0 = nq0;
    *vp1 = np1; *vq1 = nq1;
    *vp2 = np2; *vq2 = nq2;
    return (uint64_t)act_mask | ((uint64_t)outer_mask << 32);
}

KTV_TARGET_AVX2 KTV_NOINLINE
static void ktv_vp8_lf_vert_yuv_mb_avx2(
    uint8_t *by, int64_t y_off, int64_t y_stride,
    uint8_t *bu, uint8_t *bv, int64_t uv_off, int64_t uv_stride,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh) {
    uint8_t *py = by + y_off;
    uint8_t *pu = bu + uv_off, *pv = bv + uv_off;
    __m256i ca256[8], cb256[8];
    __m128i cc[4];
    {
        __m256i ra256[16];
        for (int r = 0; r < 8; r++) {
            __m128i yr = _mm_loadl_epi64((const __m128i *)(py + r * y_stride - 4));
            __m128i ur0 = _mm_loadl_epi64((const __m128i *)(pu + r * uv_stride - 4));
            ra256[r] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), ur0, 1);
        }
        for (int r = 0; r < 8; r++) {
            __m128i yr = _mm_loadl_epi64((const __m128i *)(py + (r + 8) * y_stride - 4));
            __m128i vr0 = _mm_loadl_epi64((const __m128i *)(pv + r * uv_stride - 4));
            ra256[8 + r] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), vr0, 1);
        }
        ktv_vp8_tr_16x8_to_8x16_256(ra256, ca256);
    }
    uint32_t m0 = (uint32_t)ktv_vp8_lf_filter_32_avx2(&ca256[0], &ca256[1], &ca256[2], &ca256[3], &ca256[4], &ca256[5], &ca256[6], &ca256[7], edge_lim + 2, int_lim, hev_thresh, 1);
    {
        __m256i rb256[16];
        for (int r = 0; r < 8; r++) {
            __m128i yr = _mm_loadl_epi64((const __m128i *)(py + r * y_stride + 4));
            __m128i ur1 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pu + r * uv_stride + 4));
            rb256[r] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), ur1, 1);
        }
        for (int r = 0; r < 8; r++) {
            __m128i yr = _mm_loadl_epi64((const __m128i *)(py + (r + 8) * y_stride + 4));
            __m128i vr1 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pv + r * uv_stride + 4));
            rb256[8 + r] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), vr1, 1);
        }
        ktv_vp8_tr_16x8_to_8x16_256(rb256, cb256);
    }
    uint32_t m1 = (uint32_t)ktv_vp8_lf_filter_32_avx2(&ca256[4], &ca256[5], &ca256[6], &ca256[7], &cb256[0], &cb256[1], &cb256[2], &cb256[3], edge_lim, int_lim, hev_thresh, 0);

    uint32_t uvm0 = m0 >> 16;
    uint32_t uvm1 = m1 >> 16;
    if (uvm0) {
        __m128i ca_uv[4] = {
            _mm256_extracti128_si256(ca256[0], 1),
            _mm256_extracti128_si256(ca256[1], 1),
            _mm256_extracti128_si256(ca256[2], 1),
            _mm256_extracti128_si256(ca256[3], 1),
        };
        ktv_vp8_store_uv_4x8(pu - 4, pv - 4, uv_stride, ca_uv);
    }
    if (uvm0 | uvm1) {
        __m128i mid_uv[8] = {
            _mm256_extracti128_si256(ca256[4], 1),
            _mm256_extracti128_si256(ca256[5], 1),
            _mm256_extracti128_si256(ca256[6], 1),
            _mm256_extracti128_si256(ca256[7], 1),
            _mm256_extracti128_si256(cb256[0], 1),
            _mm256_extracti128_si256(cb256[1], 1),
            _mm256_extracti128_si256(cb256[2], 1),
            _mm256_extracti128_si256(cb256[3], 1),
        };
        ktv_vp8_store_uv_8x8(pu, pv, uv_stride, mid_uv);
    }

    __m128i ca_y[8], cb_y[8];
    for (int i = 0; i < 8; i++) ca_y[i] = _mm256_castsi256_si128(ca256[i]);
    for (int i = 0; i < 8; i++) cb_y[i] = _mm256_castsi256_si128(cb256[i]);
    int ym2 = ktv_vp8_lf_filter_16_fast_avx2(&cb_y[0], &cb_y[1], &cb_y[2], &cb_y[3], &cb_y[4], &cb_y[5], &cb_y[6], &cb_y[7], edge_lim, int_lim, hev_thresh, 0);
    {
        __m128i rc[16];
        for (int r = 0; r < 16; r++) {
            rc[r] = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(py + r * y_stride + 12));
        }
        ktv_vp8_tr_16x4_to_4x16(rc, cc);
    }
    int ym3 = ktv_vp8_lf_filter_16_fast_avx2(&cb_y[4], &cb_y[5], &cb_y[6], &cb_y[7], &cc[0], &cc[1], &cc[2], &cc[3], edge_lim, int_lim, hev_thresh, 0);
    uint32_t ym0 = m0 & 0xffffu;
    uint32_t ym1 = m1 & 0xffffu;
    if (ym0) ktv_vp8_store_4x16_to_16x4(py - 4, y_stride, ca_y);
    if (ym0 | ym1 | (uint32_t)ym2 | (uint32_t)ym3) {
        __m128i lo8[8] = { ca_y[4], ca_y[5], ca_y[6], ca_y[7], cb_y[0], cb_y[1], cb_y[2], cb_y[3] };
        __m128i hi8[8] = { cb_y[4], cb_y[5], cb_y[6], cb_y[7], cc[0], cc[1], cc[2], cc[3] };
        ktv_vp8_store_16x16_from_8x16(py, y_stride, lo8, hi8);
    }
}

KTV_TARGET_AVX2 KTV_NOINLINE
static void ktv_vp8_lf_horiz_yuv_mb_avx2(
    uint8_t *by, int64_t y_off, int64_t y_stride,
    uint8_t *bu, uint8_t *bv, int64_t uv_off, int64_t uv_stride,
    int64_t row, int32_t edge_lim, int32_t int_lim, int32_t hev_thresh) {
    uint8_t *py = by + y_off;
    uint8_t *pu = bu + uv_off, *pv = bv + uv_off;
    __m256i r[12];
    uint32_t d0 = 0;
    if (row > 0) {
        for (int i = 0; i < 8; i++) {
            __m128i yr = _mm_loadu_si128((const __m128i *)(py + (i - 4) * y_stride));
            __m128i uvr = _mm_unpacklo_epi64(
                _mm_loadl_epi64((const __m128i *)(pu + (i - 4) * uv_stride)),
                _mm_loadl_epi64((const __m128i *)(pv + (i - 4) * uv_stride)));
            r[i] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), uvr, 1);
        }
        d0 = (uint32_t)ktv_vp8_lf_filter_32_avx2(&r[0], &r[1], &r[2], &r[3], &r[4], &r[5], &r[6], &r[7], edge_lim + 2, int_lim, hev_thresh, 1);
    } else {
        for (int i = 4; i < 8; i++) {
            __m128i yr = _mm_loadu_si128((const __m128i *)(py + (i - 4) * y_stride));
            __m128i uvr = _mm_unpacklo_epi64(
                _mm_loadl_epi64((const __m128i *)(pu + (i - 4) * uv_stride)),
                _mm_loadl_epi64((const __m128i *)(pv + (i - 4) * uv_stride)));
            r[i] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), uvr, 1);
        }
    }
    for (int i = 8; i < 12; i++) {
        __m128i yr = _mm_loadu_si128((const __m128i *)(py + (i - 4) * y_stride));
        __m128i uvr = _mm_unpacklo_epi64(
            _mm_loadl_epi64((const __m128i *)(pu + (i - 4) * uv_stride)),
            _mm_loadl_epi64((const __m128i *)(pv + (i - 4) * uv_stride)));
        r[i] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), uvr, 1);
    }
    uint32_t d1 = (uint32_t)ktv_vp8_lf_filter_32_avx2(&r[4], &r[5], &r[6], &r[7], &r[8], &r[9], &r[10], &r[11], edge_lim, int_lim, hev_thresh, 0);

    uint32_t uv_d0 = d0 >> 16, uv_d1 = d1 >> 16;
    if (uv_d0) {
        for (int i = 1; i <= 5; i++) {
            __m128i uvr = _mm256_extracti128_si256(r[i], 1);
            _mm_storel_epi64((__m128i *)(pu + (i - 4) * uv_stride), uvr);
            _mm_storel_epi64((__m128i *)(pv + (i - 4) * uv_stride), _mm_srli_si128(uvr, 8));
        }
        if (!uv_d1) {
            __m128i uvr = _mm256_extracti128_si256(r[6], 1);
            _mm_storel_epi64((__m128i *)(pu + 2 * uv_stride), uvr);
            _mm_storel_epi64((__m128i *)(pv + 2 * uv_stride), _mm_srli_si128(uvr, 8));
        }
    }
    if (uv_d1) {
        for (int i = 6; i <= 9; i++) {
            __m128i uvr = _mm256_extracti128_si256(r[i], 1);
            _mm_storel_epi64((__m128i *)(pu + (i - 4) * uv_stride), uvr);
            _mm_storel_epi64((__m128i *)(pv + (i - 4) * uv_stride), _mm_srli_si128(uvr, 8));
        }
    }

    uint32_t y_d0 = d0 & 0xffffu, y_d1 = d1 & 0xffffu;
    if (y_d0) {
        for (int i = 1; i <= 5; i++) {
            _mm_storeu_si128((__m128i *)(py + (i - 4) * y_stride), _mm256_castsi256_si128(r[i]));
        }
        if (!y_d1) _mm_storeu_si128((__m128i *)(py + 2 * y_stride), _mm256_castsi256_si128(r[6]));
    }
    if (y_d1) {
        for (int i = 6; i <= 9; i++) {
            _mm_storeu_si128((__m128i *)(py + (i - 4) * y_stride), _mm256_castsi256_si128(r[i]));
        }
    }

    __m128i ry[12];
    for (int i = 0; i < 4; i++) ry[i] = _mm256_castsi256_si128(r[8 + i]);
    for (int i = 4; i < 12; i++) ry[i] = _mm_loadu_si128((const __m128i *)(py + (i + 4) * y_stride));
    int d2 = ktv_vp8_lf_filter_16_fast_avx2(&ry[0], &ry[1], &ry[2], &ry[3], &ry[4], &ry[5], &ry[6], &ry[7], edge_lim, int_lim, hev_thresh, 0);
    int d3 = ktv_vp8_lf_filter_16_fast_avx2(&ry[4], &ry[5], &ry[6], &ry[7], &ry[8], &ry[9], &ry[10], &ry[11], edge_lim, int_lim, hev_thresh, 0);
    if (d2) {
        _mm_storeu_si128((__m128i *)(py + 6 * y_stride), ry[2]);
        _mm_storeu_si128((__m128i *)(py + 7 * y_stride), ry[3]);
        _mm_storeu_si128((__m128i *)(py + 8 * y_stride), ry[4]);
        _mm_storeu_si128((__m128i *)(py + 9 * y_stride), ry[5]);
    }
    if (d3) {
        _mm_storeu_si128((__m128i *)(py + 10 * y_stride), ry[6]);
        _mm_storeu_si128((__m128i *)(py + 11 * y_stride), ry[7]);
        _mm_storeu_si128((__m128i *)(py + 12 * y_stride), ry[8]);
        _mm_storeu_si128((__m128i *)(py + 13 * y_stride), ry[9]);
    }
}

KTV_TARGET_AVX2 KTV_NOINLINE
static void ktv_vp8_lf_mb_sub_avx2(
    uint8_t *py, int64_t y_off, int64_t y_stride,
    uint8_t *pu, uint8_t *pv, int64_t uv_off, int64_t uv_stride,
    int64_t col, int64_t row, int32_t edge_lim, int32_t int_lim, int32_t hev) {
    if (col > 0) {
        ktv_vp8_lf_vert_yuv_mb_avx2(py, y_off, y_stride, pu, pv, uv_off, uv_stride, edge_lim, int_lim, hev);
    } else {
        ktv_vp8_lf_vert_avx2(py, y_off + 4, y_stride, 16, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_vert_avx2(py, y_off + 8, y_stride, 16, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_vert_avx2(py, y_off + 12, y_stride, 16, edge_lim, int_lim, hev, 0);
        ktv_vp8_lf_vert_uv_avx2(pu, pv, uv_off + 4, uv_stride, edge_lim, int_lim, hev, 0);
    }
    ktv_vp8_lf_horiz_yuv_mb_avx2(py, y_off, y_stride, pu, pv, uv_off, uv_stride, row, edge_lim, int_lim, hev);
}

KTV_TARGET_AVX2
static inline void ktv_vp8_lf_vert_yuv_edge_avx2(
    uint8_t *by, int64_t y_off, int64_t y_stride,
    uint8_t *bu, uint8_t *bv, int64_t uv_off, int64_t uv_stride,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh) {
    uint8_t *py = by + y_off;
    uint8_t *pu = bu + uv_off, *pv = bv + uv_off;
    __m256i r256[16], c256[8];
    for (int r = 0; r < 8; r++) {
        __m128i yr = _mm_loadl_epi64((const __m128i *)(py + r * y_stride - 4));
        __m128i ur = _mm_loadl_epi64((const __m128i *)(pu + r * uv_stride - 4));
        r256[r] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), ur, 1);
    }
    for (int r = 0; r < 8; r++) {
        __m128i yr = _mm_loadl_epi64((const __m128i *)(py + (r + 8) * y_stride - 4));
        __m128i vr = _mm_loadl_epi64((const __m128i *)(pv + r * uv_stride - 4));
        r256[8 + r] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), vr, 1);
    }
    ktv_vp8_tr_16x8_to_8x16_256(r256, c256);
    uint64_t mkw = ktv_vp8_lf_filter_32_avx2(&c256[0], &c256[1], &c256[2], &c256[3], &c256[4], &c256[5], &c256[6], &c256[7], edge_lim, int_lim, hev_thresh, 1);
    uint32_t mk = (uint32_t)mkw;
    if (!mk) return;
    uint32_t om = (uint32_t)(mkw >> 32);
    if (mk & 0xffffu) {
        __m128i p0y = _mm256_castsi256_si128(c256[3]);
        __m128i q0y = _mm256_castsi256_si128(c256[4]);
        if (!(om & 0xffffu)) {
            uint16_t pqb[8], pqhb[8];
            _mm_storeu_si128((__m128i *)pqb, _mm_unpacklo_epi8(p0y, q0y));
            _mm_storeu_si128((__m128i *)pqhb, _mm_unpackhi_epi8(p0y, q0y));
            for (int r = 0; r < 8; r++) {
                memcpy(py + r * y_stride - 1, &pqb[r], 2);
                memcpy(py + (r + 8) * y_stride - 1, &pqhb[r], 2);
            }
        } else {
            __m128i ca[8];
            for (int i = 0; i < 8; i++) ca[i] = _mm256_castsi256_si128(c256[i]);
            __m128i x0 = _mm_unpacklo_epi8(ca[4], ca[5]);
            __m128i x1 = _mm_unpacklo_epi8(ca[6], ca[7]);
            __m128i hx0 = _mm_unpackhi_epi8(ca[4], ca[5]);
            __m128i hx1 = _mm_unpackhi_epi8(ca[6], ca[7]);
            __m128i w0 = _mm_unpacklo_epi16(x0, x1);
            __m128i w1 = _mm_unpackhi_epi16(x0, x1);
            __m128i w2 = _mm_unpacklo_epi16(hx0, hx1);
            __m128i w3 = _mm_unpackhi_epi16(hx0, hx1);
            ktv_vp8_store_4x16_to_16x4(py - 4, y_stride, ca);
            ktv_vp8_store_u32_4(py + 0 * y_stride, y_stride, w0);
            ktv_vp8_store_u32_4(py + 4 * y_stride, y_stride, w1);
            ktv_vp8_store_u32_4(py + 8 * y_stride, y_stride, w2);
            ktv_vp8_store_u32_4(py + 12 * y_stride, y_stride, w3);
        }
    }
    if (mk >> 16) {
        if (!(om >> 16)) {
            __m128i p0uv = _mm256_extracti128_si256(c256[3], 1);
            __m128i q0uv = _mm256_extracti128_si256(c256[4], 1);
            uint16_t pqub[8], pqvb[8];
            _mm_storeu_si128((__m128i *)pqub, _mm_unpacklo_epi8(p0uv, q0uv));
            _mm_storeu_si128((__m128i *)pqvb, _mm_unpackhi_epi8(p0uv, q0uv));
            for (int r = 0; r < 8; r++) {
                memcpy(pu + r * uv_stride - 1, &pqub[r], 2);
                memcpy(pv + r * uv_stride - 1, &pqvb[r], 2);
            }
        } else {
            __m128i cu[8];
            for (int i = 0; i < 8; i++) cu[i] = _mm256_extracti128_si256(c256[i], 1);
            __m128i x0 = _mm_unpacklo_epi8(cu[4], cu[5]);
            __m128i x1 = _mm_unpacklo_epi8(cu[6], cu[7]);
            __m128i hx0 = _mm_unpackhi_epi8(cu[4], cu[5]);
            __m128i hx1 = _mm_unpackhi_epi8(cu[6], cu[7]);
            __m128i u0 = _mm_unpacklo_epi16(x0, x1), u1 = _mm_unpackhi_epi16(x0, x1);
            __m128i v0 = _mm_unpacklo_epi16(hx0, hx1), v1 = _mm_unpackhi_epi16(hx0, hx1);
            ktv_vp8_store_uv_4x8(pu - 4, pv - 4, uv_stride, cu);
            ktv_vp8_store_u32_4(pu + 0 * uv_stride, uv_stride, u0);
            ktv_vp8_store_u32_4(pu + 4 * uv_stride, uv_stride, u1);
            ktv_vp8_store_u32_4(pv + 0 * uv_stride, uv_stride, v0);
            ktv_vp8_store_u32_4(pv + 4 * uv_stride, uv_stride, v1);
        }
    }
}

KTV_TARGET_AVX2
static inline void ktv_vp8_lf_horiz_yuv_edge_avx2(
    uint8_t *by, int64_t y_off, int64_t y_stride,
    uint8_t *bu, uint8_t *bv, int64_t uv_off, int64_t uv_stride,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh) {
    uint8_t *py = by + y_off;
    uint8_t *pu = bu + uv_off, *pv = bv + uv_off;
    __m256i r[8];
    for (int i = 0; i < 8; i++) {
        __m128i yr = _mm_loadu_si128((const __m128i *)(py + (i - 4) * y_stride));
        __m128i uvr = _mm_unpacklo_epi64(
            _mm_loadl_epi64((const __m128i *)(pu + (i - 4) * uv_stride)),
            _mm_loadl_epi64((const __m128i *)(pv + (i - 4) * uv_stride)));
        r[i] = _mm256_inserti128_si256(_mm256_castsi128_si256(yr), uvr, 1);
    }
    uint64_t mkw = ktv_vp8_lf_filter_32_avx2(&r[0], &r[1], &r[2], &r[3], &r[4], &r[5], &r[6], &r[7], edge_lim, int_lim, hev_thresh, 1);
    uint32_t mk = (uint32_t)mkw;
    if (!mk) return;
    uint32_t om = (uint32_t)(mkw >> 32);
    if (mk & 0xffffu) {
        if (!(om & 0xffffu)) {
            _mm_storeu_si128((__m128i *)(py - y_stride), _mm256_castsi256_si128(r[3]));
            _mm_storeu_si128((__m128i *)(py), _mm256_castsi256_si128(r[4]));
        } else {
            for (int i = 1; i <= 6; i++) {
                _mm_storeu_si128((__m128i *)(py + (i - 4) * y_stride), _mm256_castsi256_si128(r[i]));
            }
        }
    }
    if (mk >> 16) {
        if (!(om >> 16)) {
            __m128i uvr3 = _mm256_extracti128_si256(r[3], 1);
            __m128i uvr4 = _mm256_extracti128_si256(r[4], 1);
            _mm_storel_epi64((__m128i *)(pu - uv_stride), uvr3);
            _mm_storel_epi64((__m128i *)(pv - uv_stride), _mm_srli_si128(uvr3, 8));
            _mm_storel_epi64((__m128i *)(pu), uvr4);
            _mm_storel_epi64((__m128i *)(pv), _mm_srli_si128(uvr4, 8));
        } else {
            for (int i = 1; i <= 6; i++) {
                __m128i uvr = _mm256_extracti128_si256(r[i], 1);
                _mm_storel_epi64((__m128i *)(pu + (i - 4) * uv_stride), uvr);
                _mm_storel_epi64((__m128i *)(pv + (i - 4) * uv_stride), _mm_srli_si128(uvr, 8));
            }
        }
    }
}

KTV_TARGET_AVX2
static void ktv_vp8_lf_row_normal_avx2(
    ktv_bytes_rw plane_y, int64_t y_off, int64_t y_stride,
    ktv_bytes_rw plane_u, ktv_bytes_rw plane_v, int64_t uv_off, int64_t uv_stride,
    int64_t row, int64_t mb_cols, const int32_t *mb_params) {
    uint8_t *py = plane_y.data;
    uint8_t *pu = plane_u.data;
    uint8_t *pv = plane_v.data;
    for (int64_t col = 0; col < mb_cols; col++) {
        int32_t edge_lim = mb_params[col * 4];
        if (edge_lim > 0) {
            int32_t int_lim = mb_params[col * 4 + 1];
            int32_t hev = mb_params[col * 4 + 2];
            int32_t sub = mb_params[col * 4 + 3];
            if ((uint32_t)edge_lim <= 90u && (uint32_t)int_lim <= 63u && (uint32_t)hev < 255u) {
                if (sub) {
                    ktv_vp8_lf_mb_sub_avx2(py, y_off, y_stride, pu, pv, uv_off, uv_stride, col, row, edge_lim, int_lim, hev);
                } else {
                    if (col > 0) {
                        ktv_vp8_lf_vert_yuv_edge_avx2(py, y_off, y_stride, pu, pv, uv_off, uv_stride, edge_lim + 2, int_lim, hev);
                    }
                    if (row > 0) {
                        ktv_vp8_lf_horiz_yuv_edge_avx2(py, y_off, y_stride, pu, pv, uv_off, uv_stride, edge_lim + 2, int_lim, hev);
                    }
                }
            } else {
                ktv_vp8_lf_mb_normal(plane_y, y_off, y_stride, plane_u, plane_v, uv_off, uv_stride, col, row, sub, edge_lim, int_lim, hev);
            }
        }
        y_off += 16;
        uv_off += 8;
    }
}
#endif

void ktv_vp8_lf_row_normal(
    ktv_bytes_rw plane_y, int64_t y_origin, int64_t y_stride,
    ktv_bytes_rw plane_u, ktv_bytes_rw plane_v, int64_t uv_origin, int64_t uv_stride,
    int64_t row, int64_t mb_cols, ktv_i32_ro mb_params) {
    if (!plane_y.data || !plane_u.data || !plane_v.data || !mb_params.data) return;
    int64_t param_need = 0, y_w = 0, uv_w = 0, y_r = 0, uv_r = 0, y_off = 0, uv_off = 0, y_back = 0, uv_back = 0;
    if (mb_cols <= 0 || row < 0 || y_origin < 0 || uv_origin < 0) return;
    if (!ktv_mul_i64_ok(mb_cols, 4, &param_need) || mb_params.len < param_need) return;
    if (!ktv_mul_i64_ok(mb_cols, 16, &y_w) || !ktv_mul_i64_ok(mb_cols, 8, &uv_w)) return;
    if (!ktv_mul_i64_ok(row, 16, &y_r) || !ktv_mul_i64_ok(y_r, y_stride, &y_r) || !ktv_add_i64_ok(y_origin, y_r, &y_off)) return;
    if (!ktv_mul_i64_ok(row, 8, &uv_r) || !ktv_mul_i64_ok(uv_r, uv_stride, &uv_r) || !ktv_add_i64_ok(uv_origin, uv_r, &uv_off)) return;
    if (!ktv_plane_bounds_ok(plane_y.len, y_off, y_stride, y_w, 16)) return;
    if (!ktv_plane_bounds_ok(plane_u.len, uv_off, uv_stride, uv_w, 8)) return;
    if (!ktv_plane_bounds_ok(plane_v.len, uv_off, uv_stride, uv_w, 8)) return;
    if (!ktv_mul_i64_ok(4, y_stride, &y_back) || y_off < y_back || y_off < 4) return;
    if (!ktv_mul_i64_ok(4, uv_stride, &uv_back) || uv_off < uv_back || uv_off < 4) return;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((ktv_simd_active_caps() & KTV_CAP_AVX2)) {
        ktv_vp8_lf_row_normal_avx2(
            plane_y, y_off, y_stride, plane_u, plane_v, uv_off, uv_stride,
            row, mb_cols, mb_params.data);
        return;
    }
#endif
    for (int64_t col = 0; col < mb_cols; col++) {
        int32_t edge_lim = mb_params.data[col * 4];
        if (edge_lim > 0) {
            int32_t int_lim = mb_params.data[col * 4 + 1];
            int32_t hev = mb_params.data[col * 4 + 2];
            int32_t sub = mb_params.data[col * 4 + 3];
            ktv_vp8_lf_mb_normal(plane_y, y_off, y_stride, plane_u, plane_v, uv_off, uv_stride, col, row, sub, edge_lim, int_lim, hev);
        }
        y_off += 16;
        uv_off += 8;
    }
}

void ktv_vp9_pack_u16_to_u8_rect(
    ktv_bytes_rw dst, int64_t dst_stride, ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h) {
    if (!dst.data || !src.data) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, dst_stride, w, h)) return;
    if (!ktv_plane_bounds_ok(src.len, src_off, src_stride, w, h)) return;
    for (int64_t r = 0; r < h; r++) {
        ktv_bytes_rw dr = { dst.data + r * dst_stride, w };
        ktv_u16_ro sr = { src.data + src_off + r * src_stride, w };
        ktv_pack_u16_to_u8_avx2(dr, sr, w);
    }
}

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
KTV_TARGET_AVX2
static void ktv_stream_copy_bytes_avx2(uint8_t *dst, const uint8_t *src, int64_t n) {
    int64_t x = 0;
    uintptr_t mis = (uintptr_t)dst & 31u;
    if (mis != 0) {
        int64_t head = (int64_t)(32u - mis);
        if (head > n) head = n;
        memcpy(dst, src, (size_t)head);
        x = head;
    }
    for (; x + 32 <= n; x += 32) {
        _mm256_stream_si256((__m256i *)(dst + x), _mm256_loadu_si256((const __m256i *)(src + x)));
    }
    if (x < n) {
        memcpy(dst + x, src + x, (size_t)(n - x));
    }
}
#endif

void ktv_vp9_copy_u16_to_u8_le_rect(
    ktv_bytes_rw dst, int64_t dst_stride, ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h) {
    if (!dst.data || !src.data || w <= 0 || h <= 0 || dst_stride <= 0 || src_stride <= 0 || src_off < 0) return;
    int64_t w_bytes = 0;
    if (!ktv_mul_i64_ok(w, 2, &w_bytes)) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, dst_stride, w_bytes, h)) return;
    if (!ktv_plane_bounds_ok(src.len, src_off, src_stride, w, h)) return;
    int64_t dst_span = 0, src_span = 0, dst_tail = 0, src_tail = 0, src_stride_b = 0;
    if (!ktv_mul_i64_ok(src_stride, 2, &src_stride_b)) return;
    if (!ktv_mul_i64_ok(h - 1, dst_stride, &dst_tail) || !ktv_add_i64_ok(dst_tail, w_bytes, &dst_span)) return;
    if (!ktv_mul_i64_ok(h - 1, src_stride_b, &src_tail) || !ktv_add_i64_ok(src_tail, w_bytes, &src_span)) return;
    uintptr_t d0 = (uintptr_t)dst.data;
    uintptr_t s0 = (uintptr_t)(src.data + src_off);
    if (d0 > UINTPTR_MAX - (uintptr_t)dst_span || s0 > UINTPTR_MAX - (uintptr_t)src_span) return;
    uintptr_t d1 = d0 + (uintptr_t)dst_span;
    uintptr_t s1 = s0 + (uintptr_t)src_span;
    if (s1 <= d0 || d1 <= s0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (w_bytes >= 256 && h >= 16 && (ktv_simd_active_caps() & KTV_CAP_AVX2)) {
            for (int64_t r = 0; r < h; r++) {
                ktv_stream_copy_bytes_avx2(dst.data + r * dst_stride, (const uint8_t *)(src.data + src_off + r * src_stride), w_bytes);
            }
            _mm_sfence();
            return;
        }
#endif
        for (int64_t r = 0; r < h; r++) {
            memcpy(dst.data + r * dst_stride, src.data + src_off + r * src_stride, (size_t)w_bytes);
        }
        return;
    }
    if (d0 <= s0 && d1 <= s1) {
        for (int64_t r = 0; r < h; r++) {
            memmove(dst.data + r * dst_stride, src.data + src_off + r * src_stride, (size_t)w_bytes);
        }
    } else if (d0 >= s0 && d1 >= s1) {
        for (int64_t r = h - 1; r >= 0; r--) {
            memmove(dst.data + r * dst_stride, src.data + src_off + r * src_stride, (size_t)w_bytes);
        }
    }
}

static inline int32_t ktv_vp9_mt_tile_col_px(
    const ktv_vp9_mt_ctx *c, int32_t tc, int32_t ssx, int64_t *tx0_out, int64_t *tx1_out) {
    if (!c || !__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || c->tile_cols <= 0 || c->tile_cols > 64) return 0;
    if ((c->tile_cols & (c->tile_cols - 1)) != 0) return 0;
    if (tc < 0 || tc >= c->tile_cols || c->mi_cols <= 0 || ssx < 0 || ssx > 1) return 0;
    int32_t log2_tc = 0;
    int32_t tmp = c->tile_cols;
    while (tmp > 1) { log2_tc++; tmp >>= 1; }
    int64_t sb = (c->mi_cols + 7) >> 3;
    int64_t c0 = (((int64_t)tc * sb) >> log2_tc) << 3;
    int64_t c1 = (((int64_t)(tc + 1) * sb) >> log2_tc) << 3;
    if (c0 > c->mi_cols) c0 = c->mi_cols;
    if (c1 > c->mi_cols) c1 = c->mi_cols;
    if (c1 <= c0) return 0;
    *tx0_out = (c0 * 8) >> ssx;
    *tx1_out = (c1 * 8) >> ssx;
    return 1;
}

void ktv_vp9_build_inter_sb_unscaled(
    int64_t mt_ctx_id, int64_t slot_idx, int64_t cur_s, int64_t y_cap, int64_t uv_cap,
    ktv_u16_rw py, ktv_u16_rw pu, ktv_u16_rw pv,
    int64_t y_dstride, int64_t uv_dstride, int64_t y_rstride, int64_t uv_rstride,
    int64_t fw, int64_t fh, int32_t ssx, int32_t ssy,
    int64_t mi_x, int64_t mi_y, int64_t bw_px, int64_t bh_px,
    int32_t mv_x, int32_t mv_y, int32_t flt, int32_t avg, int32_t bd) {
    if (slot_idx < 0 || slot_idx >= 10) return;
    if (ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1 || bd < 1 || bd > 16) return;
    if (bw_px <= 0 || bh_px <= 0 || bw_px > 64 || bh_px > 64 || fw <= 0 || fh <= 0 || mi_x < 0 || mi_y < 0) return;
    int64_t uv_w = bw_px >> ssx, uv_h = bh_px >> ssy;
    int64_t cw = (fw + ssx) >> ssx, ch = (fh + ssy) >> ssy;
    if (uv_w <= 0 || uv_h <= 0 || cw <= 0 || ch <= 0) return;
    int64_t uv_x = mi_x >> ssx, uv_y = mi_y >> ssy;
    int32_t y_sx = (int32_t)(((uint32_t)mv_x << 1) & 15u), y_sy = (int32_t)(((uint32_t)mv_y << 1) & 15u);
    int64_t y_px0 = mi_x + (((int64_t)mv_x * 2) >> 4), y_py0 = mi_y + (((int64_t)mv_y * 2) >> 4);
    int32_t uv_sx = (int32_t)(((uint32_t)mv_x << (1 - ssx)) & 15u), uv_sy = (int32_t)(((uint32_t)mv_y << (1 - ssy)) & 15u);
    int64_t uv_px0 = uv_x + (((int64_t)mv_x * (1 << (1 - ssx))) >> 4);
    int64_t uv_py0 = uv_y + (((int64_t)mv_y * (1 << (1 - ssy))) >> 4);
    const int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);

    if (mt_ctx_id >= 0 && py.len == 0 && pu.len == 0 && pv.len == 0 && cur_s < 0) {
        if (mt_ctx_id >= KTV_VP9_MT_MAX_CTX || cur_s < -64) return;
        const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[mt_ctx_id];
        int32_t tc = (int32_t)(-(cur_s + 1));
        int64_t y_tx0 = 0, y_tx1 = 0, uv_tx0 = 0, uv_tx1 = 0;
        if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || c->cur_slot < 0 || c->cur_slot >= 10) return;
        if (!ktv_vp9_mt_tile_col_px(c, tc, 0, &y_tx0, &y_tx1)) return;
        if (!ktv_vp9_mt_tile_col_px(c, tc, ssx, &uv_tx0, &uv_tx1)) return;
        int64_t y_fh = c->mi_rows * 8, uv_fh = (c->mi_rows * 8) >> ssy;
        if (mi_x < y_tx0 || mi_x > y_tx1 - bw_px || mi_y < 0 || mi_y >= y_fh) return;
        if (uv_x < uv_tx0 || uv_x > uv_tx1 - uv_w || uv_y < 0 || uv_y >= uv_fh) return;
        if (!c->dst_y || !c->dst_u || !c->dst_v || !c->pool_y || !c->pool_u || !c->pool_v) return;
        if (c->y_slot_cap <= 0 || c->uv_slot_cap <= 0) return;
        int64_t yds = c->slot_y_stride[c->cur_slot], uvds = c->slot_uv_stride[c->cur_slot];
        int64_t yrs = c->slot_y_stride[slot_idx], uvrs = c->slot_uv_stride[slot_idx];
        int64_t ry0 = 0, ruv0 = 0, mi_yr = 0, uv_yr = 0, y_doff = 0, uv_doff = 0;
        if (!ktv_mul_i64_ok(slot_idx, c->y_slot_cap, &ry0) || !ktv_mul_i64_ok(slot_idx, c->uv_slot_cap, &ruv0)) return;
        if (!ktv_mul_i64_ok(mi_y, yds, &mi_yr) || !ktv_add_i64_ok(mi_yr, mi_x, &y_doff)) return;
        if (!ktv_mul_i64_ok(uv_y, uvds, &uv_yr) || !ktv_add_i64_ok(uv_yr, uv_x, &uv_doff)) return;
        if (!ktv_span_bounds_ok(c->pool_y_len, ry0, c->y_slot_cap) ||
            !ktv_span_bounds_ok(c->pool_u_len, ruv0, c->uv_slot_cap) ||
            !ktv_span_bounds_ok(c->pool_v_len, ruv0, c->uv_slot_cap)) return;
        if (!ktv_plane_bounds_ok(c->y_slot_cap, 0, yrs, fw, fh) ||
            !ktv_plane_bounds_ok(c->uv_slot_cap, 0, uvrs, cw, ch)) return;
        if (!ktv_plane_bounds_ok(c->dst_y_len, y_doff, yds, bw_px, bh_px) ||
            !ktv_plane_bounds_ok(c->dst_u_len, uv_doff, uvds, uv_w, uv_h) ||
            !ktv_plane_bounds_ok(c->dst_v_len, uv_doff, uvds, uv_w, uv_h)) return;
        ktv_vp9_predict_unscaled_raw(
            c->pool_y + ry0, yrs, fw, fh, c->dst_y + y_doff, yds,
            y_px0, y_py0, flt, y_sx, y_sy, bw_px, bh_px, avg, bd, use_avx2);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2 && (uv_w == 8 || uv_w == 4)) {
            ktv_vp9_predict_uv_u16_avx2(
                c->pool_u + ruv0, c->pool_v + ruv0, uvrs, cw, ch,
                c->dst_u + uv_doff, c->dst_v + uv_doff, uvds,
                uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, bd);
            return;
        }
#endif
        ktv_vp9_predict_unscaled_raw(
            c->pool_u + ruv0, uvrs, cw, ch, c->dst_u + uv_doff, uvds,
            uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, bd, use_avx2);
        ktv_vp9_predict_unscaled_raw(
            c->pool_v + ruv0, uvrs, cw, ch, c->dst_v + uv_doff, uvds,
            uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, bd, use_avx2);
        return;
    }

    if (!py.data || !pu.data || !pv.data) return;
    int64_t dy0 = 0, duv0 = 0, y_doff = 0, uv_doff = 0, mi_yr = 0, uv_yr = 0;
    if (mt_ctx_id < 0) {
        if (cur_s < 0 || cur_s >= 10 || y_cap <= 0 || uv_cap <= 0) return;
        if (!ktv_mul_i64_ok(cur_s, y_cap, &dy0) || !ktv_mul_i64_ok(cur_s, uv_cap, &duv0)) return;
    }
    if (!ktv_mul_i64_ok(mi_y, y_dstride, &mi_yr) || !ktv_add_i64_ok(dy0, mi_yr, &y_doff) ||
        !ktv_add_i64_ok(y_doff, mi_x, &y_doff)) return;
    if (!ktv_mul_i64_ok(uv_y, uv_dstride, &uv_yr) || !ktv_add_i64_ok(duv0, uv_yr, &uv_doff) ||
        !ktv_add_i64_ok(uv_doff, uv_x, &uv_doff)) return;

    if (mt_ctx_id >= 0) {
        if (mt_ctx_id >= KTV_VP9_MT_MAX_CTX) return;
        ktv_vp9_mt_predict_inter_ref(mt_ctx_id, 0, slot_idx, fw, fh, py, y_doff, y_dstride, y_px0, y_py0, flt, y_sx, y_sy, bw_px, bh_px, avg, bd);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[mt_ctx_id];
        int64_t ruv0 = 0;
        if (use_avx2 && (uv_w == 8 || uv_w == 4) && __atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) && c->pool_u && c->pool_v && c->uv_slot_cap > 0 &&
            ktv_mul_i64_ok(slot_idx, c->uv_slot_cap, &ruv0) &&
            ktv_span_bounds_ok(c->pool_u_len, ruv0, c->uv_slot_cap) &&
            ktv_span_bounds_ok(c->pool_v_len, ruv0, c->uv_slot_cap) &&
            ktv_plane_bounds_ok(c->uv_slot_cap, 0, c->slot_uv_stride[slot_idx], cw, ch) &&
            ktv_plane_bounds_ok(pu.len, uv_doff, uv_dstride, uv_w, uv_h) &&
            ktv_plane_bounds_ok(pv.len, uv_doff, uv_dstride, uv_w, uv_h)) {
            ktv_vp9_predict_uv_u16_avx2(c->pool_u + ruv0, c->pool_v + ruv0, c->slot_uv_stride[slot_idx], cw, ch, pu.data + uv_doff, pv.data + uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, bd);
            return;
        }
#endif
        ktv_vp9_mt_predict_inter_ref(mt_ctx_id, 1, slot_idx, cw, ch, pu, uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, bd);
        ktv_vp9_mt_predict_inter_ref(mt_ctx_id, 2, slot_idx, cw, ch, pv, uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, bd);
        return;
    }
    int64_t ry0 = 0, ruv0 = 0;
    if (!ktv_mul_i64_ok(slot_idx, y_cap, &ry0) || !ktv_mul_i64_ok(slot_idx, uv_cap, &ruv0)) return;
    if (!ktv_span_bounds_ok(py.len, ry0, y_cap) || !ktv_span_bounds_ok(pu.len, ruv0, uv_cap) ||
        !ktv_span_bounds_ok(pv.len, ruv0, uv_cap)) return;
    if (!ktv_plane_bounds_ok(y_cap, 0, y_rstride, fw, fh) ||
        !ktv_plane_bounds_ok(uv_cap, 0, uv_rstride, cw, ch)) return;
    if (!ktv_plane_bounds_ok(py.len, y_doff, y_dstride, bw_px, bh_px)) return;
    if (!ktv_plane_bounds_ok(pu.len, uv_doff, uv_dstride, uv_w, uv_h) ||
        !ktv_plane_bounds_ok(pv.len, uv_doff, uv_dstride, uv_w, uv_h)) return;
    ktv_vp9_predict_unscaled_raw(py.data + ry0, y_rstride, fw, fh, py.data + y_doff, y_dstride, y_px0, y_py0, flt, y_sx, y_sy, bw_px, bh_px, avg, bd, use_avx2);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && (uv_w == 8 || uv_w == 4)) {
        ktv_vp9_predict_uv_u16_avx2(pu.data + ruv0, pv.data + ruv0, uv_rstride, cw, ch, pu.data + uv_doff, pv.data + uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, bd);
        return;
    }
#endif
    ktv_vp9_predict_unscaled_raw(pu.data + ruv0, uv_rstride, cw, ch, pu.data + uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, bd, use_avx2);
    ktv_vp9_predict_unscaled_raw(pv.data + ruv0, uv_rstride, cw, ch, pv.data + uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, bd, use_avx2);
}

void ktv_vp9_mt_begin_frame_u8(
    int64_t id,
    ktv_bytes_rw pool_y8, ktv_bytes_rw pool_u8, ktv_bytes_rw pool_v8,
    int64_t y_slot_cap, int64_t uv_slot_cap, int64_t cur_slot,
    ktv_i32_ro y_strides, ktv_i32_ro uv_strides) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return;
    if (!y_strides.data || !uv_strides.data || y_strides.len < 10 || uv_strides.len < 10) return;
    if (y_slot_cap <= 0 || uv_slot_cap <= 0) return;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    c->pool_y8 = pool_y8.data; c->pool_y8_len = pool_y8.len;
    c->pool_u8 = pool_u8.data; c->pool_u8_len = pool_u8.len;
    c->pool_v8 = pool_v8.data; c->pool_v8_len = pool_v8.len;
    c->y_slot_cap = y_slot_cap;
    c->uv_slot_cap = uv_slot_cap;
    c->cur_slot = cur_slot;
    for (int i = 0; i < 10; i++) {
        c->slot_y_stride[i] = y_strides.data[i];
        c->slot_uv_stride[i] = uv_strides.data[i];
    }
    c->dst_y = NULL; c->dst_u = NULL; c->dst_v = NULL;
    c->dst_y_len = 0; c->dst_u_len = 0; c->dst_v_len = 0;
    c->dst_y8 = NULL; c->dst_u8 = NULL; c->dst_v8 = NULL;
    c->dst_y8_len = 0; c->dst_u8_len = 0; c->dst_v8_len = 0;
    if (cur_slot >= 0 && cur_slot < 10) {
        int64_t yo = 0, uvo = 0;
        if (ktv_mul_i64_ok(cur_slot, y_slot_cap, &yo) && ktv_mul_i64_ok(cur_slot, uv_slot_cap, &uvo)) {
            if (pool_y8.data && ktv_span_bounds_ok(pool_y8.len, yo, y_slot_cap)) {
                c->dst_y8 = pool_y8.data + yo;
                c->dst_y8_len = y_slot_cap;
            }
            if (pool_u8.data && ktv_span_bounds_ok(pool_u8.len, uvo, uv_slot_cap)) {
                c->dst_u8 = pool_u8.data + uvo;
                c->dst_u8_len = uv_slot_cap;
            }
            if (pool_v8.data && ktv_span_bounds_ok(pool_v8.len, uvo, uv_slot_cap)) {
                c->dst_v8 = pool_v8.data + uvo;
                c->dst_v8_len = uv_slot_cap;
            }
        }
    }
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

void ktv_vp9_mt_predict_inter_ref_u8(
    int64_t id, int64_t plane, int64_t ref_slot, int64_t ref_w, int64_t ref_h,
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t px0, int64_t py0, int32_t flt, int32_t subpel_x, int32_t subpel_y,
    int64_t w, int64_t h, int32_t avg) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || plane < 0 || plane > 2 || ref_slot < 0 || ref_slot >= 10) return;
    if (!dst.data || w <= 0 || h <= 0 || w > 64 || h > 64 || ref_w <= 0 || ref_h <= 0) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return;
    const uint8_t *rbase = (plane == 0) ? c->pool_y8 : ((plane == 1) ? c->pool_u8 : c->pool_v8);
    int64_t rlen = (plane == 0) ? c->pool_y8_len : ((plane == 1) ? c->pool_u8_len : c->pool_v8_len);
    int64_t rcap = (plane == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t rstride = (plane == 0) ? c->slot_y_stride[ref_slot] : c->slot_uv_stride[ref_slot];
    int64_t ro = 0;
    if (!rbase || rcap <= 0 || !ktv_mul_i64_ok(ref_slot, rcap, &ro)) return;
    if (!ktv_span_bounds_ok(rlen, ro, rcap) || !ktv_plane_bounds_ok(rcap, 0, rstride, ref_w, ref_h)) return;
    const int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);
    ktv_vp9_predict_unscaled_u8_raw(
        rbase + ro, rstride, ref_w, ref_h,
        dst.data + dst_off, dst_stride, px0, py0, flt, subpel_x, subpel_y, w, h, avg, use_avx2);
}

void ktv_vp9_mt_commit_tile_rect_u8(
    int64_t id, int64_t plane,
    ktv_bytes_ro src, int64_t src_stride,
    int64_t x0, int64_t w, int64_t h) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || plane < 0 || plane > 2 || !src.data || w <= 0 || h <= 0 || x0 < 0) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || c->cur_slot < 0 || c->cur_slot >= 10) return;
    uint8_t *dst_base = (plane == 0) ? c->dst_y8 : ((plane == 1) ? c->dst_u8 : c->dst_v8);
    int64_t dst_len = (plane == 0) ? c->dst_y8_len : ((plane == 1) ? c->dst_u8_len : c->dst_v8_len);
    int64_t dstride = (plane == 0) ? c->slot_y_stride[c->cur_slot] : c->slot_uv_stride[c->cur_slot];
    if (!dst_base) return;
    if (!ktv_plane_bounds_ok(dst_len, x0, dstride, w, h)) return;
    if (!ktv_plane_bounds_ok(src.len, x0, src_stride, w, h)) return;
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst_base + r * dstride + x0, src.data + r * src_stride + x0, (size_t)w);
    }
}

void ktv_vp9_build_inter_sb_unscaled_u8(
    int64_t mt_ctx_id, int64_t slot_idx, int64_t cur_s, int64_t y_cap, int64_t uv_cap,
    ktv_bytes_rw py, ktv_bytes_rw pu, ktv_bytes_rw pv,
    int64_t y_dstride, int64_t uv_dstride, int64_t y_rstride, int64_t uv_rstride,
    int64_t fw, int64_t fh, int32_t ssx, int32_t ssy,
    int64_t mi_x, int64_t mi_y, int64_t bw_px, int64_t bh_px,
    int32_t mv_x, int32_t mv_y, int32_t flt, int32_t avg) {
    if (slot_idx < 0 || slot_idx >= 10) return;
    if (ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1) return;
    if (bw_px <= 0 || bh_px <= 0 || bw_px > 64 || bh_px > 64 || fw <= 0 || fh <= 0 || mi_x < 0 || mi_y < 0) return;
    int64_t uv_w = bw_px >> ssx, uv_h = bh_px >> ssy;
    int64_t cw = (fw + ssx) >> ssx, ch = (fh + ssy) >> ssy;
    if (uv_w <= 0 || uv_h <= 0 || cw <= 0 || ch <= 0) return;
    int64_t uv_x = mi_x >> ssx, uv_y = mi_y >> ssy;
    int32_t y_sx = (int32_t)(((uint32_t)mv_x << 1) & 15u), y_sy = (int32_t)(((uint32_t)mv_y << 1) & 15u);
    int64_t y_px0 = mi_x + (((int64_t)mv_x * 2) >> 4), y_py0 = mi_y + (((int64_t)mv_y * 2) >> 4);
    int32_t uv_sx = (int32_t)(((uint32_t)mv_x << (1 - ssx)) & 15u), uv_sy = (int32_t)(((uint32_t)mv_y << (1 - ssy)) & 15u);
    int64_t uv_px0 = uv_x + (((int64_t)mv_x * (1 << (1 - ssx))) >> 4);
    int64_t uv_py0 = uv_y + (((int64_t)mv_y * (1 << (1 - ssy))) >> 4);
    const int32_t use_avx2 = (ktv_simd_active_caps() & KTV_CAP_AVX2);

    if (mt_ctx_id >= 0 && py.len == 0 && pu.len == 0 && pv.len == 0 && cur_s < 0) {
        if (mt_ctx_id >= KTV_VP9_MT_MAX_CTX || cur_s < -64) return;
        const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[mt_ctx_id];
        int32_t tc = (int32_t)(-(cur_s + 1));
        int64_t y_tx0 = 0, y_tx1 = 0, uv_tx0 = 0, uv_tx1 = 0;
        if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || c->cur_slot < 0 || c->cur_slot >= 10) return;
        if (!ktv_vp9_mt_tile_col_px(c, tc, 0, &y_tx0, &y_tx1)) return;
        if (!ktv_vp9_mt_tile_col_px(c, tc, ssx, &uv_tx0, &uv_tx1)) return;
        int64_t y_fh = c->mi_rows * 8, uv_fh = (c->mi_rows * 8) >> ssy;
        if (mi_x < y_tx0 || mi_x > y_tx1 - bw_px || mi_y < 0 || mi_y >= y_fh) return;
        if (uv_x < uv_tx0 || uv_x > uv_tx1 - uv_w || uv_y < 0 || uv_y >= uv_fh) return;
        if (!c->dst_y8 || !c->dst_u8 || !c->dst_v8 || !c->pool_y8 || !c->pool_u8 || !c->pool_v8) return;
        if (c->y_slot_cap <= 0 || c->uv_slot_cap <= 0) return;
        int64_t yds = c->slot_y_stride[c->cur_slot], uvds = c->slot_uv_stride[c->cur_slot];
        int64_t yrs = c->slot_y_stride[slot_idx], uvrs = c->slot_uv_stride[slot_idx];
        int64_t ry0 = 0, ruv0 = 0, mi_yr = 0, uv_yr = 0, y_doff = 0, uv_doff = 0;
        if (!ktv_mul_i64_ok(slot_idx, c->y_slot_cap, &ry0) || !ktv_mul_i64_ok(slot_idx, c->uv_slot_cap, &ruv0)) return;
        if (!ktv_mul_i64_ok(mi_y, yds, &mi_yr) || !ktv_add_i64_ok(mi_yr, mi_x, &y_doff)) return;
        if (!ktv_mul_i64_ok(uv_y, uvds, &uv_yr) || !ktv_add_i64_ok(uv_yr, uv_x, &uv_doff)) return;
        if (!ktv_span_bounds_ok(c->pool_y8_len, ry0, c->y_slot_cap) ||
            !ktv_span_bounds_ok(c->pool_u8_len, ruv0, c->uv_slot_cap) ||
            !ktv_span_bounds_ok(c->pool_v8_len, ruv0, c->uv_slot_cap)) return;
        if (!ktv_plane_bounds_ok(c->y_slot_cap, 0, yrs, fw, fh) ||
            !ktv_plane_bounds_ok(c->uv_slot_cap, 0, uvrs, cw, ch)) return;
        if (!ktv_plane_bounds_ok(c->dst_y8_len, y_doff, yds, bw_px, bh_px) ||
            !ktv_plane_bounds_ok(c->dst_u8_len, uv_doff, uvds, uv_w, uv_h) ||
            !ktv_plane_bounds_ok(c->dst_v8_len, uv_doff, uvds, uv_w, uv_h)) return;
        ktv_vp9_predict_unscaled_u8_raw(
            c->pool_y8 + ry0, yrs, fw, fh, c->dst_y8 + y_doff, yds,
            y_px0, y_py0, flt, y_sx, y_sy, bw_px, bh_px, avg, use_avx2);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_avx2 && (uv_w == 8 || uv_w == 4)) {
            ktv_vp9_predict_uv_u8_avx2(
                c->pool_u8 + ruv0, c->pool_v8 + ruv0, uvrs, cw, ch,
                c->dst_u8 + uv_doff, c->dst_v8 + uv_doff, uvds,
                uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg);
            return;
        }
#endif
        ktv_vp9_predict_unscaled_u8_raw(
            c->pool_u8 + ruv0, uvrs, cw, ch, c->dst_u8 + uv_doff, uvds,
            uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, use_avx2);
        ktv_vp9_predict_unscaled_u8_raw(
            c->pool_v8 + ruv0, uvrs, cw, ch, c->dst_v8 + uv_doff, uvds,
            uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, use_avx2);
        return;
    }

    if (!py.data || !pu.data || !pv.data) return;
    int64_t dy0 = 0, duv0 = 0, y_doff = 0, uv_doff = 0, mi_yr = 0, uv_yr = 0;
    if (mt_ctx_id < 0) {
        if (cur_s < 0 || cur_s >= 10 || y_cap <= 0 || uv_cap <= 0) return;
        if (!ktv_mul_i64_ok(cur_s, y_cap, &dy0) || !ktv_mul_i64_ok(cur_s, uv_cap, &duv0)) return;
    }
    if (!ktv_mul_i64_ok(mi_y, y_dstride, &mi_yr) || !ktv_add_i64_ok(dy0, mi_yr, &y_doff) ||
        !ktv_add_i64_ok(y_doff, mi_x, &y_doff)) return;
    if (!ktv_mul_i64_ok(uv_y, uv_dstride, &uv_yr) || !ktv_add_i64_ok(duv0, uv_yr, &uv_doff) ||
        !ktv_add_i64_ok(uv_doff, uv_x, &uv_doff)) return;

    if (mt_ctx_id >= 0) {
        if (mt_ctx_id >= KTV_VP9_MT_MAX_CTX) return;
        ktv_vp9_mt_predict_inter_ref_u8(mt_ctx_id, 0, slot_idx, fw, fh, py, y_doff, y_dstride, y_px0, y_py0, flt, y_sx, y_sy, bw_px, bh_px, avg);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[mt_ctx_id];
        int64_t ruv0 = 0;
        if (use_avx2 && (uv_w == 8 || uv_w == 4) && __atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) && c->pool_u8 && c->pool_v8 && c->uv_slot_cap > 0 &&
            ktv_mul_i64_ok(slot_idx, c->uv_slot_cap, &ruv0) &&
            ktv_span_bounds_ok(c->pool_u8_len, ruv0, c->uv_slot_cap) &&
            ktv_span_bounds_ok(c->pool_v8_len, ruv0, c->uv_slot_cap) &&
            ktv_plane_bounds_ok(c->uv_slot_cap, 0, c->slot_uv_stride[slot_idx], cw, ch) &&
            ktv_plane_bounds_ok(pu.len, uv_doff, uv_dstride, uv_w, uv_h) &&
            ktv_plane_bounds_ok(pv.len, uv_doff, uv_dstride, uv_w, uv_h)) {
            ktv_vp9_predict_uv_u8_avx2(c->pool_u8 + ruv0, c->pool_v8 + ruv0, c->slot_uv_stride[slot_idx], cw, ch, pu.data + uv_doff, pv.data + uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg);
            return;
        }
#endif
        ktv_vp9_mt_predict_inter_ref_u8(mt_ctx_id, 1, slot_idx, cw, ch, pu, uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg);
        ktv_vp9_mt_predict_inter_ref_u8(mt_ctx_id, 2, slot_idx, cw, ch, pv, uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg);
        return;
    }
    int64_t ry0 = 0, ruv0 = 0;
    if (!ktv_mul_i64_ok(slot_idx, y_cap, &ry0) || !ktv_mul_i64_ok(slot_idx, uv_cap, &ruv0)) return;
    if (!ktv_span_bounds_ok(py.len, ry0, y_cap) || !ktv_span_bounds_ok(pu.len, ruv0, uv_cap) ||
        !ktv_span_bounds_ok(pv.len, ruv0, uv_cap)) return;
    if (!ktv_plane_bounds_ok(y_cap, 0, y_rstride, fw, fh) ||
        !ktv_plane_bounds_ok(uv_cap, 0, uv_rstride, cw, ch)) return;
    if (!ktv_plane_bounds_ok(py.len, y_doff, y_dstride, bw_px, bh_px)) return;
    if (!ktv_plane_bounds_ok(pu.len, uv_doff, uv_dstride, uv_w, uv_h) ||
        !ktv_plane_bounds_ok(pv.len, uv_doff, uv_dstride, uv_w, uv_h)) return;
    ktv_vp9_predict_unscaled_u8_raw(py.data + ry0, y_rstride, fw, fh, py.data + y_doff, y_dstride, y_px0, y_py0, flt, y_sx, y_sy, bw_px, bh_px, avg, use_avx2);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && (uv_w == 8 || uv_w == 4)) {
        ktv_vp9_predict_uv_u8_avx2(pu.data + ruv0, pv.data + ruv0, uv_rstride, cw, ch, pu.data + uv_doff, pv.data + uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg);
        return;
    }
#endif
    ktv_vp9_predict_unscaled_u8_raw(pu.data + ruv0, uv_rstride, cw, ch, pu.data + uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, use_avx2);
    ktv_vp9_predict_unscaled_u8_raw(pv.data + ruv0, uv_rstride, cw, ch, pv.data + uv_doff, uv_dstride, uv_px0, uv_py0, flt, uv_sx, uv_sy, uv_w, uv_h, avg, use_avx2);
}

void ktv_vp9_mt_setup_tile_bufs(
    int64_t id,
    ktv_bytes_ro full_coef, ktv_bytes_ro prev_seg, ktv_bytes_rw cur_seg,
    ktv_u32_rw pool_mv0, ktv_u32_rw pool_mv1, ktv_bytes_rw pool_mv_ref,
    ktv_i32_rw mi_grid, ktv_u16_rw lf_masks_u16,
    int64_t mv_slot_cap, int64_t mi_rows, int64_t mi_cols) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    c->full_coef = full_coef.data;
    c->full_coef_len = full_coef.len;
    c->prev_seg = prev_seg.data;
    c->cur_seg = cur_seg.data;
    c->seg_len = (prev_seg.len < cur_seg.len) ? prev_seg.len : cur_seg.len;
    c->pool_mv0 = pool_mv0.data;
    c->pool_mv1 = pool_mv1.data;
    c->pool_mv_ref = pool_mv_ref.data;
    int64_t mlen = pool_mv0.len;
    if (pool_mv1.len < mlen) mlen = pool_mv1.len;
    if (pool_mv_ref.len < mlen) mlen = pool_mv_ref.len;
    c->mv_pool_len = mlen;
    c->mv_slot_cap = mv_slot_cap;
    c->mi_rows = mi_rows;
    c->mi_cols = mi_cols;
    c->mi_grid = mi_grid.data;
    c->mi_grid_len = mi_grid.len;
    c->lf_masks_u16_rw = lf_masks_u16.data;
    c->lf_masks_u16_len = lf_masks_u16.len;
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

void ktv_vp9_mt_pull_full_coef(int64_t id, ktv_bytes_rw dst) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !dst.data || dst.len <= 0) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || !c->full_coef || c->full_coef_len <= 0) return;
    int64_t n = (dst.len < c->full_coef_len) ? dst.len : c->full_coef_len;
    memcpy(dst.data, c->full_coef, (size_t)n);
}

void ktv_vp9_mt_init_tile_cols(
    int64_t id, ktv_i32_rw mi_grid, ktv_bytes_rw cur_seg, ktv_bytes_rw prev_seg,
    int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols, int32_t do_seg, int32_t do_prev_seg) {
    if (c0 < 0 || tw <= 0 || mi_rows <= 0 || mi_cols < c0 + tw) return;
    if (!mi_grid.data || !ktv_plane_bounds_ok(mi_grid.len, c0, mi_cols, tw, mi_rows)) return;
    if (do_seg && (!cur_seg.data || !ktv_plane_bounds_ok(cur_seg.len, c0, mi_cols, tw, mi_rows))) do_seg = 0;
    const ktv_vp9_mt_ctx *c = (id >= 0 && id < KTV_VP9_MT_MAX_CTX) ? &g_vp9_mt_ctxs[id] : NULL;
    if (do_prev_seg && (!c || !__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || !c->prev_seg || !prev_seg.data ||
        !ktv_plane_bounds_ok(c->seg_len, c0, mi_cols, tw, mi_rows) ||
        !ktv_plane_bounds_ok(prev_seg.len, c0, mi_cols, tw, mi_rows))) {
        do_prev_seg = 0;
    }
    for (int64_t r = 0; r < mi_rows; r++) {
        int64_t ro = r * mi_cols + c0;
        memset(mi_grid.data + ro, 0xFF, (size_t)tw * sizeof(int32_t));
        if (do_seg) memset(cur_seg.data + ro, 0, (size_t)tw);
        if (do_prev_seg) memcpy(prev_seg.data + ro, c->prev_seg + ro, (size_t)tw);
    }
}

void ktv_vp9_mt_commit_seg_u8(
    int64_t id, ktv_bytes_ro src_cur_seg, int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !src_cur_seg.data || c0 < 0 || tw <= 0 || mi_rows <= 0 || mi_cols < c0 + tw) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || !c->cur_seg) return;
    if (!ktv_plane_bounds_ok(src_cur_seg.len, c0, mi_cols, tw, mi_rows) ||
        !ktv_plane_bounds_ok(c->seg_len, c0, mi_cols, tw, mi_rows)) return;
    for (int64_t r = 0; r < mi_rows; r++) {
        int64_t ro = r * mi_cols + c0;
        memcpy(c->cur_seg + ro, src_cur_seg.data + ro, (size_t)tw);
    }
}

void ktv_vp9_mt_pull_mv_cols(
    int64_t id, ktv_u32_rw dst_mv0, ktv_u32_rw dst_mv1, ktv_bytes_rw dst_ref,
    int64_t prev_s, int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || prev_s < 0 || prev_s >= 10) return;
    if (c0 < 0 || tw <= 0 || mi_rows <= 0 || mi_cols < c0 + tw) return;
    if (!dst_mv0.data || !dst_mv1.data || !dst_ref.data) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || !c->pool_mv0 || !c->pool_mv1 || !c->pool_mv_ref || c->mv_slot_cap <= 0) return;
    int64_t s_off = 0, d_off = c->mv_slot_cap;
    if (!ktv_mul_i64_ok(prev_s, c->mv_slot_cap, &s_off)) return;
    if (!ktv_span_bounds_ok(c->mv_pool_len, s_off, c->mv_slot_cap)) return;
    if (!ktv_plane_bounds_ok(c->mv_slot_cap, c0, mi_cols, tw, mi_rows)) return;
    int64_t need_dst = 0;
    if (!ktv_add_i64_ok(d_off, c->mv_slot_cap, &need_dst)) return;
    if (dst_mv0.len < need_dst || dst_mv1.len < need_dst || dst_ref.len < need_dst) return;
    for (int64_t r = 0; r < mi_rows; r++) {
        int64_t ro = r * mi_cols + c0;
        memcpy(dst_mv0.data + d_off + ro, c->pool_mv0 + s_off + ro, (size_t)tw * sizeof(uint32_t));
        memcpy(dst_mv1.data + d_off + ro, c->pool_mv1 + s_off + ro, (size_t)tw * sizeof(uint32_t));
        memcpy(dst_ref.data + d_off + ro, c->pool_mv_ref + s_off + ro, (size_t)tw);
    }
}

void ktv_vp9_mt_commit_mv_cols(
    int64_t id, ktv_u32_ro src_mv0, ktv_u32_ro src_mv1, ktv_bytes_ro src_ref,
    int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || c0 < 0 || tw <= 0 || mi_rows <= 0 || mi_cols < c0 + tw) return;
    if (!src_mv0.data || !src_mv1.data || !src_ref.data) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || c->cur_slot < 0 || c->cur_slot >= 10 || !c->pool_mv0 || !c->pool_mv1 || !c->pool_mv_ref || c->mv_slot_cap <= 0) return;
    int64_t d_off = 0;
    if (!ktv_mul_i64_ok(c->cur_slot, c->mv_slot_cap, &d_off)) return;
    if (!ktv_span_bounds_ok(c->mv_pool_len, d_off, c->mv_slot_cap)) return;
    if (!ktv_plane_bounds_ok(c->mv_slot_cap, c0, mi_cols, tw, mi_rows)) return;
    if (!ktv_plane_bounds_ok(src_mv0.len, c0, mi_cols, tw, mi_rows) ||
        !ktv_plane_bounds_ok(src_mv1.len, c0, mi_cols, tw, mi_rows) ||
        !ktv_plane_bounds_ok(src_ref.len, c0, mi_cols, tw, mi_rows)) return;
    for (int64_t r = 0; r < mi_rows; r++) {
        int64_t ro = r * mi_cols + c0;
        memcpy(c->pool_mv0 + d_off + ro, src_mv0.data + ro, (size_t)tw * sizeof(uint32_t));
        memcpy(c->pool_mv1 + d_off + ro, src_mv1.data + ro, (size_t)tw * sizeof(uint32_t));
        memcpy(c->pool_mv_ref + d_off + ro, src_ref.data + ro, (size_t)tw);
    }
}

void ktv_vp9_mt_commit_mi_grid(
    int64_t id, ktv_i32_ro src_grid, int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !src_grid.data || c0 < 0 || tw <= 0 || mi_rows <= 0 || mi_cols < c0 + tw) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || !c->mi_grid) return;
    if (!ktv_plane_bounds_ok(src_grid.len, c0, mi_cols, tw, mi_rows) ||
        !ktv_plane_bounds_ok(c->mi_grid_len, c0, mi_cols, tw, mi_rows)) return;
    for (int64_t r = 0; r < mi_rows; r++) {
        int64_t ro = r * mi_cols + c0;
        memcpy(c->mi_grid + ro, src_grid.data + ro, (size_t)tw * sizeof(int32_t));
    }
}

void ktv_vp9_mt_commit_lf_masks(
    int64_t id, int64_t sb_c0, int64_t sb_c1, int64_t sb_rows, int64_t sb_cols, ktv_u16_ro src_masks_u16) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !src_masks_u16.data || sb_c0 < 0 || sb_c1 <= sb_c0 || sb_rows <= 0 || sb_cols < sb_c1) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || !c->lf_masks_u16_rw) return;
    int64_t sb_tw = sb_c1 - sb_c0;
    int64_t row_u16 = 0, src_tot = 0, dst_tot = 0, sb_tot = 0;
    if (!ktv_mul_i64_ok(sb_tw, 72, &row_u16) || !ktv_mul_i64_ok(sb_rows, row_u16, &src_tot)) return;
    if (!ktv_mul_i64_ok(sb_rows, sb_cols, &sb_tot) || !ktv_mul_i64_ok(sb_tot, 72, &dst_tot)) return;
    if (src_masks_u16.len < src_tot || c->lf_masks_u16_len < dst_tot) return;
    for (int64_t r = 0; r < sb_rows; r++) {
        int64_t s0 = r * row_u16;
        int64_t d0 = (r * sb_cols + sb_c0) * 72;
        memcpy(c->lf_masks_u16_rw + d0, src_masks_u16.data + s0, (size_t)row_u16 * sizeof(uint16_t));
    }
}

void ktv_vp9_mt_set_tiles(
    int64_t id, ktv_bytes_ro tile_src, ktv_i64_ro starts, ktv_i64_ro ends, int32_t tile_cols) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return;
    if (!tile_src.data || !starts.data || !ends.data || tile_cols <= 0 || tile_cols > 64) return;
    if (starts.len < tile_cols || ends.len < tile_cols) return;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    c->tile_src = tile_src.data;
    c->tile_src_len = tile_src.len;
    for (int32_t i = 0; i < tile_cols; i++) {
        c->tile_starts[i] = starts.data[i];
        c->tile_ends[i] = ends.data[i];
        int32_t ins = i;
        int64_t sz_i = ends.data[i] - starts.data[i];
        while (ins > 0) {
            int32_t prev = c->tile_order[ins - 1];
            int64_t sz_p = ends.data[prev] - starts.data[prev];
            if (sz_p >= sz_i) break;
            c->tile_order[ins] = prev;
            ins--;
        }
        c->tile_order[ins] = i;
    }
    c->tile_cols = tile_cols;
    __atomic_store_n(&c->next_tile, 0, __ATOMIC_RELEASE);
}

int32_t ktv_vp9_mt_claim_tile(int64_t id) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return -1;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    int32_t idx = __atomic_fetch_add(&c->next_tile, 1, __ATOMIC_ACQ_REL);
    return (idx >= 0 && idx < c->tile_cols) ? c->tile_order[idx] : -1;
}

int64_t ktv_vp9_mt_tile_len(int64_t id, int32_t tc) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX) return -1;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || tc < 0 || tc >= c->tile_cols || !c->tile_src) return -1;
    int64_t s = c->tile_starts[tc], e = c->tile_ends[tc];
    if (s < 0 || e < s || e > c->tile_src_len) return -1;
    return e - s;
}

int64_t ktv_vp9_mt_pull_tile_bytes(int64_t id, int32_t tc, ktv_bytes_rw dst) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !dst.data) return -1;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || tc < 0 || tc >= c->tile_cols || !c->tile_src) return -1;
    int64_t s = c->tile_starts[tc], e = c->tile_ends[tc];
    if (s < 0 || e < s || e > c->tile_src_len) return -1;
    int64_t n = e - s;
    if (dst.len < n) return -1;
    if (n > 0) memcpy(dst.data, c->tile_src + s, (size_t)n);
    return n;
}

static inline void ktv_vp9_mt_wake_waiters(ktv_vp9_mt_ctx *c) {
    if (__atomic_load_n(&c->fused_waiters, __ATOMIC_SEQ_CST) > 0) {
#if defined(_WIN32)
        AcquireSRWLockExclusive(&c->fused_lock);
        WakeAllConditionVariable(&c->fused_cv);
        ReleaseSRWLockExclusive(&c->fused_lock);
#endif
    }
}

static void ktv_vp9_mt_wait_barrier(ktv_vp9_mt_ctx *c, volatile int32_t *bar_counter) {
    int32_t target = c->fused_n_threads;
    if (target <= 1) return;
    int32_t arrived = __atomic_add_fetch(bar_counter, 1, __ATOMIC_SEQ_CST);
    if (arrived == target) {
        ktv_vp9_mt_wake_waiters(c);
        return;
    }
    int32_t done = 0;
    for (int32_t spin = 0; spin < 2048; spin++) {
        if (__atomic_load_n(bar_counter, __ATOMIC_ACQUIRE) >= target) { done = 1; break; }
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        __builtin_ia32_pause();
#endif
    }
#if defined(_WIN32)
    if (!done) {
        for (int32_t y = 0; y < 16; y++) {
            if (__atomic_load_n(bar_counter, __ATOMIC_ACQUIRE) >= target) { done = 1; break; }
            SwitchToThread();
        }
    }
    if (!done) {
        AcquireSRWLockExclusive(&c->fused_lock);
        __atomic_add_fetch(&c->fused_waiters, 1, __ATOMIC_SEQ_CST);
        while (__atomic_load_n(bar_counter, __ATOMIC_SEQ_CST) < target) {
            SleepConditionVariableSRW(&c->fused_cv, &c->fused_lock, INFINITE, 0);
        }
        __atomic_sub_fetch(&c->fused_waiters, 1, __ATOMIC_RELAXED);
        ReleaseSRWLockExclusive(&c->fused_lock);
    }
#else
    while (!done && __atomic_load_n(bar_counter, __ATOMIC_ACQUIRE) < target) {
        sched_yield();
    }
#endif
}

void ktv_vp9_mt_fused_setup(int64_t id, int32_t n_threads, int32_t do_lf) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    c->fused_n_threads = (n_threads > 0) ? n_threads : 1;
    c->fused_do_lf = do_lf ? 1 : 0;
    c->fused_do_exp = 0;
    c->exp_dst_y = NULL;
    c->exp_dst_u = NULL;
    c->exp_dst_v = NULL;
    c->exp_dst_y_len = 0;
    c->exp_dst_u_len = 0;
    c->exp_dst_v_len = 0;
    __atomic_store_n(&c->tile_err, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->fused_bar_count, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->fused_bar2_count, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->fused_waiters, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->exp_next_chunk, 0, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

int32_t ktv_vp9_mt_tile_barrier(int64_t id, int32_t ok_flag) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return 0;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!ok_flag) __atomic_store_n(&c->tile_err, 1, __ATOMIC_RELEASE);
    ktv_vp9_mt_wait_barrier(c, &c->fused_bar_count);
    if (__atomic_load_n(&c->tile_err, __ATOMIC_ACQUIRE) != 0) return 0;
    return (c->fused_do_lf ? 1 : 0) | (c->fused_do_exp ? 2 : 0);
}

static inline int32_t ktv_vp9_span_disjoint_ok(
    const void *a, int64_t a_bytes, const void *b, int64_t b_bytes) {
    if (a_bytes <= 0 || b_bytes <= 0) return 0;
    uintptr_t a0 = (uintptr_t)a, b0 = (uintptr_t)b;
    if (a0 > UINTPTR_MAX - (uintptr_t)a_bytes || b0 > UINTPTR_MAX - (uintptr_t)b_bytes) return 0;
    return (a0 + (uintptr_t)a_bytes <= b0) || (b0 + (uintptr_t)b_bytes <= a0);
}

static inline int32_t ktv_vp9_plane_span_bytes(int64_t h, int64_t stride, int64_t w_bytes, int64_t *out) {
    int64_t tail = 0;
    return h > 0 && stride > 0 && w_bytes > 0 &&
        ktv_mul_i64_ok(h - 1, stride, &tail) && ktv_add_i64_ok(tail, w_bytes, out);
}

int32_t ktv_vp9_mt_export_setup(
    int64_t id, int32_t cur_slot, int32_t bd,
    int64_t w, int64_t h, int64_t cw, int64_t ch,
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t dst_ys, int64_t dst_uvs) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return 0;
    if (cur_slot < 0 || cur_slot >= 10 || (bd != 8 && bd != 10 && bd != 12)) return 0;
    if (w <= 0 || h <= 0 || cw <= 0 || ch <= 0 || dst_ys <= 0 || dst_uvs <= 0) return 0;
    if (!dst_y.data || !dst_u.data || !dst_v.data) return 0;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    c->fused_do_exp = 0;
    if (cur_slot != c->cur_slot) return 0;
    const int64_t ys = c->slot_y_stride[cur_slot];
    const int64_t uvs = c->slot_uv_stride[cur_slot];
    const int64_t pb = (bd > 8) ? 2 : 1;
    int64_t wy_bytes = 0, wc_bytes = 0;
    int64_t dsy_b = 0, dsu_b = 0;
    if (!ktv_mul_i64_ok(w, pb, &wy_bytes) || !ktv_mul_i64_ok(cw, pb, &wc_bytes)) return 0;
    if (!ktv_plane_bounds_ok(dst_y.len, 0, dst_ys, wy_bytes, h) ||
        !ktv_plane_bounds_ok(dst_u.len, 0, dst_uvs, wc_bytes, ch) ||
        !ktv_plane_bounds_ok(dst_v.len, 0, dst_uvs, wc_bytes, ch)) return 0;
    if (!ktv_vp9_plane_span_bytes(h, dst_ys, wy_bytes, &dsy_b) ||
        !ktv_vp9_plane_span_bytes(ch, dst_uvs, wc_bytes, &dsu_b)) return 0;
    const int32_t use_u8 = (bd == 8 && c->dst_y8 && c->dst_u8 && c->dst_v8);
    const void *sy_ptr = NULL, *su_ptr = NULL, *sv_ptr = NULL;
    int64_t sy_b = 0, su_b = 0;
    if (use_u8) {
        if (!ktv_plane_bounds_ok(c->dst_y8_len, 0, ys, w, h) ||
            !ktv_plane_bounds_ok(c->dst_u8_len, 0, uvs, cw, ch) ||
            !ktv_plane_bounds_ok(c->dst_v8_len, 0, uvs, cw, ch)) return 0;
        if (!ktv_vp9_plane_span_bytes(h, ys, w, &sy_b) ||
            !ktv_vp9_plane_span_bytes(ch, uvs, cw, &su_b)) return 0;
        sy_ptr = c->dst_y8; su_ptr = c->dst_u8; sv_ptr = c->dst_v8;
    } else {
        int64_t ys_b = 0, uvs_b = 0, w16_b = 0, c16_b = 0;
        if (!c->dst_y || !c->dst_u || !c->dst_v) return 0;
        if (!ktv_plane_bounds_ok(c->dst_y_len, 0, ys, w, h) ||
            !ktv_plane_bounds_ok(c->dst_u_len, 0, uvs, cw, ch) ||
            !ktv_plane_bounds_ok(c->dst_v_len, 0, uvs, cw, ch)) return 0;
        if (!ktv_mul_i64_ok(ys, 2, &ys_b) || !ktv_mul_i64_ok(uvs, 2, &uvs_b) ||
            !ktv_mul_i64_ok(w, 2, &w16_b) || !ktv_mul_i64_ok(cw, 2, &c16_b)) return 0;
        if (!ktv_vp9_plane_span_bytes(h, ys_b, w16_b, &sy_b) ||
            !ktv_vp9_plane_span_bytes(ch, uvs_b, c16_b, &su_b)) return 0;
        sy_ptr = c->dst_y; su_ptr = c->dst_u; sv_ptr = c->dst_v;
    }
    const void *dy_p[3] = { dst_y.data, dst_u.data, dst_v.data };
    const int64_t dy_b[3] = { dsy_b, dsu_b, dsu_b };
    const void *sp_p[3] = { sy_ptr, su_ptr, sv_ptr };
    const int64_t sp_b[3] = { sy_b, su_b, su_b };
    for (int i = 0; i < 3; i++) {
        for (int j = i + 1; j < 3; j++) {
            if (!ktv_vp9_span_disjoint_ok(dy_p[i], dy_b[i], dy_p[j], dy_b[j])) return 0;
        }
        for (int j = 0; j < 3; j++) {
            if (!ktv_vp9_span_disjoint_ok(dy_p[i], dy_b[i], sp_p[j], sp_b[j])) return 0;
        }
    }
    int64_t yc = (h + 63) / 64;
    int64_t cc = (ch + 63) / 64;
    if (yc <= 0 || cc <= 0 || yc > 1024 || cc > 1024) return 0;
    c->exp_bd = bd;
    c->exp_w = w;
    c->exp_h = h;
    c->exp_cw = cw;
    c->exp_ch = ch;
    c->exp_dst_ys = dst_ys;
    c->exp_dst_uvs = dst_uvs;
    c->exp_dst_y = dst_y.data;
    c->exp_dst_u = dst_u.data;
    c->exp_dst_v = dst_v.data;
    c->exp_dst_y_len = dst_y.len;
    c->exp_dst_u_len = dst_u.len;
    c->exp_dst_v_len = dst_v.len;
    c->exp_y_chunks = (int32_t)yc;
    c->exp_c_chunks = (int32_t)cc;
    c->exp_total_chunks = (int32_t)(yc + cc + cc);
    c->fused_do_exp = 1;
    __atomic_store_n(&c->exp_next_chunk, 0, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
    return 1;
}

static void ktv_vp9_mt_export_band(
    const ktv_vp9_mt_ctx *c, int32_t use_u8, int32_t use_nt, int32_t plane,
    int64_t r0, int64_t r1, int64_t w, int64_t src_s, int64_t dst_s) {
    uint8_t *dst_base = (plane == 0) ? c->exp_dst_y : ((plane == 1) ? c->exp_dst_u : c->exp_dst_v);
    if (use_u8) {
        const uint8_t *src_base = (plane == 0) ? c->dst_y8 : ((plane == 1) ? c->dst_u8 : c->dst_v8);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_nt && w >= 256 && r1 - r0 >= 16) {
            for (int64_t r = r0; r < r1; r++) {
                ktv_stream_copy_bytes_avx2(dst_base + r * dst_s, src_base + r * src_s, w);
            }
            return;
        }
#else
        (void)use_nt;
#endif
        for (int64_t r = r0; r < r1; r++) {
            memcpy(dst_base + r * dst_s, src_base + r * src_s, (size_t)w);
        }
    } else if (c->exp_bd > 8) {
        const uint16_t *src_base = (plane == 0) ? c->dst_y : ((plane == 1) ? c->dst_u : c->dst_v);
        int64_t w_bytes = w * 2;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (use_nt && w_bytes >= 256 && r1 - r0 >= 16) {
            for (int64_t r = r0; r < r1; r++) {
                ktv_stream_copy_bytes_avx2(dst_base + r * dst_s, (const uint8_t *)(src_base + r * src_s), w_bytes);
            }
            return;
        }
#endif
        for (int64_t r = r0; r < r1; r++) {
            memcpy(dst_base + r * dst_s, src_base + r * src_s, (size_t)w_bytes);
        }
    } else {
        const uint16_t *src_base = (plane == 0) ? c->dst_y : ((plane == 1) ? c->dst_u : c->dst_v);
        for (int64_t r = r0; r < r1; r++) {
            ktv_bytes_rw dr = { dst_base + r * dst_s, w };
            ktv_u16_ro sr = { src_base + r * src_s, w };
            ktv_pack_u16_to_u8_avx2(dr, sr, w);
        }
    }
}

void ktv_vp9_mt_export_worker_run(int64_t id) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !__atomic_load_n(&g_vp9_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!c->fused_do_exp) return;
    if (c->fused_do_lf) {
        ktv_vp9_mt_wait_barrier(c, &c->fused_bar2_count);
    }
    if (__atomic_load_n(&c->tile_err, __ATOMIC_ACQUIRE) != 0) return;
    if (c->cur_slot < 0 || c->cur_slot >= 10) return;
    const int64_t ys = c->slot_y_stride[c->cur_slot];
    const int64_t uvs = c->slot_uv_stride[c->cur_slot];
    const int32_t use_u8 = (c->exp_bd == 8 && c->dst_y8 && c->dst_u8 && c->dst_v8);
    int32_t use_nt = 0;
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    use_nt = (use_u8 || c->exp_bd > 8) && (ktv_simd_active_caps() & KTV_CAP_AVX2);
#endif
    const int32_t n_y = c->exp_y_chunks;
    const int32_t n_c = c->exp_c_chunks;
    const int32_t total = c->exp_total_chunks;
    for (;;) {
        int32_t idx = __atomic_fetch_add(&c->exp_next_chunk, 1, __ATOMIC_ACQ_REL);
        if (idx >= total) break;
        if (idx < n_y) {
            int64_t r0 = (int64_t)idx * 64;
            int64_t r1 = r0 + 64;
            if (r1 > c->exp_h) r1 = c->exp_h;
            ktv_vp9_mt_export_band(c, use_u8, use_nt, 0, r0, r1, c->exp_w, ys, c->exp_dst_ys);
        } else {
            int32_t c_idx = idx - n_y;
            int32_t plane = (c_idx < n_c) ? 1 : 2;
            int32_t band = (c_idx < n_c) ? c_idx : (c_idx - n_c);
            int64_t r0 = (int64_t)band * 64;
            int64_t r1 = r0 + 64;
            if (r1 > c->exp_ch) r1 = c->exp_ch;
            ktv_vp9_mt_export_band(c, use_u8, use_nt, plane, r0, r1, c->exp_cw, uvs, c->exp_dst_uvs);
        }
    }
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_nt) _mm_sfence();
#endif
}

void ktv_vp8_copy_plane_rect(
    ktv_bytes_rw dst, int64_t dst_stride,
    ktv_bytes_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h) {
    if (!dst.data || !src.data || w <= 0 || h <= 0 || dst_stride <= 0 || src_stride <= 0 || src_off < 0) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, dst_stride, w, h)) return;
    if (!ktv_plane_bounds_ok(src.len, src_off, src_stride, w, h)) return;
    int64_t dst_span = 0, src_span = 0, dst_tail = 0, src_tail = 0;
    if (!ktv_mul_i64_ok(h - 1, dst_stride, &dst_tail) || !ktv_add_i64_ok(dst_tail, w, &dst_span)) return;
    if (!ktv_mul_i64_ok(h - 1, src_stride, &src_tail) || !ktv_add_i64_ok(src_tail, w, &src_span)) return;
    uintptr_t d0 = (uintptr_t)dst.data;
    uintptr_t s0 = (uintptr_t)(src.data + src_off);
    if (d0 > UINTPTR_MAX - (uintptr_t)dst_span || s0 > UINTPTR_MAX - (uintptr_t)src_span) return;
    uintptr_t d1 = d0 + (uintptr_t)dst_span;
    uintptr_t s1 = s0 + (uintptr_t)src_span;
    if (s1 <= d0 || d1 <= s0) {
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if (w >= 256 && h >= 16 && (ktv_simd_active_caps() & KTV_CAP_AVX2)) {
            if (dst_stride == w && src_stride == w) {
                ktv_stream_copy_bytes_avx2(dst.data, src.data + src_off, dst_span);
            } else {
                for (int64_t r = 0; r < h; r++) {
                    ktv_stream_copy_bytes_avx2(dst.data + r * dst_stride, src.data + src_off + r * src_stride, w);
                }
            }
            _mm_sfence();
            return;
        }
#endif
        if (dst_stride == w && src_stride == w) {
            memcpy(dst.data, src.data + src_off, (size_t)dst_span);
            return;
        }
        for (int64_t r = 0; r < h; r++) {
            memcpy(dst.data + r * dst_stride, src.data + src_off + r * src_stride, (size_t)w);
        }
        return;
    }
    if (d0 <= s0 && d1 <= s1) {
        for (int64_t r = 0; r < h; r++) {
            memmove(dst.data + r * dst_stride, src.data + src_off + r * src_stride, (size_t)w);
        }
    } else if (d0 >= s0 && d1 >= s1) {
        for (int64_t r = h - 1; r >= 0; r--) {
            memmove(dst.data + r * dst_stride, src.data + src_off + r * src_stride, (size_t)w);
        }
    }
}

static inline int32_t ktv_vp9_mt_resolve_dst_u8(
    const ktv_vp9_mt_ctx *c, int64_t plane, uint8_t **base_out, int64_t *len_out, int64_t *stride_out) {
    if (!c || !__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || c->cur_slot < 0 || c->cur_slot >= 10 || plane < 0 || plane > 2) return 0;
    uint8_t *b = (plane == 0) ? c->dst_y8 : ((plane == 1) ? c->dst_u8 : c->dst_v8);
    int64_t l = (plane == 0) ? c->dst_y8_len : ((plane == 1) ? c->dst_u8_len : c->dst_v8_len);
    int64_t s = (plane == 0) ? c->slot_y_stride[c->cur_slot] : c->slot_uv_stride[c->cur_slot];
    if (!b || l <= 0 || s <= 0) return 0;
    *base_out = b;
    *len_out = l;
    *stride_out = s;
    return 1;
}

static inline int32_t ktv_vp9_mt_resolve_dst_u16(
    const ktv_vp9_mt_ctx *c, int64_t plane, uint16_t **base_out, int64_t *len_out, int64_t *stride_out) {
    if (!c || !__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || c->cur_slot < 0 || c->cur_slot >= 10 || plane < 0 || plane > 2) return 0;
    uint16_t *b = (plane == 0) ? c->dst_y : ((plane == 1) ? c->dst_u : c->dst_v);
    int64_t l = (plane == 0) ? c->dst_y_len : ((plane == 1) ? c->dst_u_len : c->dst_v_len);
    int64_t s = (plane == 0) ? c->slot_y_stride[c->cur_slot] : c->slot_uv_stride[c->cur_slot];
    if (!b || l <= 0 || s <= 0) return 0;
    *base_out = b;
    *len_out = l;
    *stride_out = s;
    return 1;
}

static void ktv_vp9_load_borders_tile_u8(
    const uint8_t *dst, int64_t dst_len, int64_t off, int64_t stride,
    int64_t x0, int64_t y0, int64_t tx0, int64_t tx1, int64_t fh,
    int64_t bs, int32_t mode, int32_t have_top, int32_t have_left, int32_t have_tr,
    uint8_t *above, int64_t above_len, uint8_t *left, int64_t left_len) {
    static const int32_t EXTEND_MASK[10] = { 6, 4, 2, 8, 6, 6, 6, 2, 8, 6 };
    if (mode < 0 || mode >= 10 || bs <= 0 || bs > 32) return;
    int32_t mask = EXTEND_MASK[mode];
    if ((mask & 2) != 0 && left && left_len >= bs) {
        if (!have_left || x0 <= tx0 || off < 1 || stride < bs) {
            memset(left, 129, (size_t)bs);
        } else if (y0 + bs <= fh) {
            for (int64_t i = 0; i < bs; i++) {
                int64_t idx = off + i * stride - 1;
                if (idx < 0 || idx >= dst_len) break;
                left[i] = dst[idx];
            }
        } else {
            int64_t valid_h = fh - y0;
            if (valid_h <= 0) {
                memset(left, 129, (size_t)bs);
            } else {
                if (valid_h > bs) valid_h = bs;
                for (int64_t i = 0; i < valid_h; i++) {
                    int64_t idx = off + i * stride - 1;
                    if (idx < 0 || idx >= dst_len) return;
                    left[i] = dst[idx];
                }
                memset(left + valid_h, left[valid_h - 1], (size_t)(bs - valid_h));
            }
        }
    }
    if ((mask & 12) != 0 && above) {
        int32_t need_ar = (mask & 8) != 0;
        int64_t total = need_ar ? (2 * bs) : bs;
        if (above_len < total + 1) return;
        if (!have_top || y0 <= 0 || off < stride) {
            memset(above, 127, (size_t)(total + 1));
            return;
        }
        int64_t aro = off - stride;
        if (aro < 0 || aro >= dst_len) return;
        above[0] = (have_left && x0 > tx0 && aro >= 1) ? dst[aro - 1] : 129;
        int64_t avail_w = tx1 - x0;
        int64_t copy_max = (need_ar && bs == 4 && have_tr && avail_w >= 8) ? 8 : bs;
        int64_t n_copy = (avail_w <= 0) ? 0 : ((avail_w < copy_max) ? avail_w : copy_max);
        if (aro + n_copy > dst_len) n_copy = dst_len - aro;
        if (n_copy > 0) memcpy(above + 1, dst + aro, (size_t)n_copy);
        uint8_t tail_v = (n_copy > 0) ? above[n_copy] : 127;
        if (total > n_copy) memset(above + 1 + n_copy, tail_v, (size_t)(total - n_copy));
    }
}

static void ktv_vp9_load_borders_tile_u16(
    const uint16_t *dst, int64_t dst_len, int64_t off, int64_t stride,
    int64_t x0, int64_t y0, int64_t tx0, int64_t tx1, int64_t fh,
    int64_t bs, int32_t mode, int32_t have_top, int32_t have_left, int32_t have_tr, int32_t bd,
    uint16_t *above, int64_t above_len, uint16_t *left, int64_t left_len) {
    static const int32_t EXTEND_MASK[10] = { 6, 4, 2, 8, 6, 6, 6, 2, 8, 6 };
    if (mode < 0 || mode >= 10 || bs <= 0 || bs > 32 || bd < 1 || bd > 16) return;
    uint16_t above_def = (uint16_t)((1 << (bd - 1)) - 1);
    uint16_t tl_def = (uint16_t)((1 << (bd - 1)) + 1);
    int32_t mask = EXTEND_MASK[mode];
    if ((mask & 2) != 0 && left && left_len >= bs) {
        if (!have_left || x0 <= tx0 || off < 1 || stride < bs) {
            for (int64_t i = 0; i < bs; i++) left[i] = tl_def;
        } else if (y0 + bs <= fh) {
            for (int64_t i = 0; i < bs; i++) {
                int64_t idx = off + i * stride - 1;
                if (idx < 0 || idx >= dst_len) break;
                left[i] = dst[idx];
            }
        } else {
            int64_t valid_h = fh - y0;
            if (valid_h <= 0) {
                for (int64_t i = 0; i < bs; i++) left[i] = tl_def;
            } else {
                if (valid_h > bs) valid_h = bs;
                for (int64_t i = 0; i < valid_h; i++) {
                    int64_t idx = off + i * stride - 1;
                    if (idx < 0 || idx >= dst_len) return;
                    left[i] = dst[idx];
                }
                uint16_t fill_l = left[valid_h - 1];
                for (int64_t i = valid_h; i < bs; i++) left[i] = fill_l;
            }
        }
    }
    if ((mask & 12) != 0 && above) {
        int32_t need_ar = (mask & 8) != 0;
        int64_t total = need_ar ? (2 * bs) : bs;
        if (above_len < total + 1) return;
        if (!have_top || y0 <= 0 || off < stride) {
            for (int64_t i = 0; i <= total; i++) above[i] = above_def;
            return;
        }
        int64_t aro = off - stride;
        if (aro < 0 || aro >= dst_len) return;
        above[0] = (have_left && x0 > tx0 && aro >= 1) ? dst[aro - 1] : tl_def;
        int64_t avail_w = tx1 - x0;
        int64_t copy_max = (need_ar && bs == 4 && have_tr && avail_w >= 8) ? 8 : bs;
        int64_t n_copy = (avail_w <= 0) ? 0 : ((avail_w < copy_max) ? avail_w : copy_max);
        if (aro + n_copy > dst_len) n_copy = dst_len - aro;
        if (n_copy > 0) memcpy(above + 1, dst + aro, (size_t)n_copy * sizeof(uint16_t));
        uint16_t tail_v = (n_copy > 0) ? above[n_copy] : above_def;
        for (int64_t i = 1 + n_copy; i <= total; i++) above[i] = tail_v;
    }
}

void ktv_vp9_mt_inv_txfm_add_u8(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, ktv_i32_ro inp, int32_t tx_size, int32_t tx_type, int32_t lossless, int32_t eob) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || eob <= 0 || tx_size < 0 || tx_size > 3 || tx_type < 0 || tx_type > 3) return;
    if (ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1 || !inp.data) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    int64_t tx0 = 0, tx1 = 0, dst_len = 0, stride = 0, yr = 0, off = 0;
    uint8_t *dst_base = NULL;
    if (!ktv_vp9_mt_tile_col_px(c, tc, ssx, &tx0, &tx1)) return;
    if (!ktv_vp9_mt_resolve_dst_u8(c, plane, &dst_base, &dst_len, &stride)) return;
    int64_t fh = (c->mi_rows * 8) >> ssy;
    int64_t n = (int64_t)4 << tx_size;
    if (x < tx0 || y < 0 || tx1 - tx0 < n || x > tx1 - n || y >= fh) return;
    if (!ktv_mul_i64_ok(y, stride, &yr) || !ktv_add_i64_ok(yr, x, &off)) return;
    if (!ktv_plane_bounds_ok(dst_len, off, stride, n, n) || inp.len < n * n) return;
    ktv_bytes_rw dr = { dst_base, dst_len };
    ktv_vp9_inv_txfm_add_u8(dr, off, stride, inp, tx_size, tx_type, lossless, eob);
}

void ktv_vp9_mt_inv_txfm_add(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, ktv_i32_ro inp, int32_t tx_size, int32_t tx_type, int32_t lossless, int32_t eob, int32_t bd) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || eob <= 0 || tx_size < 0 || tx_size > 3 || tx_type < 0 || tx_type > 3) return;
    if (ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1 || bd < 1 || bd > 16 || !inp.data) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    int64_t tx0 = 0, tx1 = 0, dst_len = 0, stride = 0, yr = 0, off = 0;
    uint16_t *dst_base = NULL;
    if (!ktv_vp9_mt_tile_col_px(c, tc, ssx, &tx0, &tx1)) return;
    if (!ktv_vp9_mt_resolve_dst_u16(c, plane, &dst_base, &dst_len, &stride)) return;
    int64_t fh = (c->mi_rows * 8) >> ssy;
    int64_t n = (int64_t)4 << tx_size;
    if (x < tx0 || y < 0 || tx1 - tx0 < n || x > tx1 - n || y >= fh) return;
    if (!ktv_mul_i64_ok(y, stride, &yr) || !ktv_add_i64_ok(yr, x, &off)) return;
    if (!ktv_plane_bounds_ok(dst_len, off, stride, n, n) || inp.len < n * n) return;
    ktv_u16_rw dr = { dst_base, dst_len };
    ktv_vp9_inv_txfm_add_u16(dr, off, stride, inp, tx_size, tx_type, lossless, eob, bd);
}

void ktv_vp9_mt_pred_intra_basic_u8(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, int64_t bs, int32_t mode, int32_t have_top, int32_t have_left) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || (bs != 4 && bs != 8 && bs != 16 && bs != 32)) return;
    if (mode != 0 && mode != 1 && mode != 2 && mode != 9) return;
    if (ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    int64_t tx0 = 0, tx1 = 0, dst_len = 0, stride = 0, yr = 0, off = 0;
    uint8_t *dst_base = NULL;
    if (!ktv_vp9_mt_tile_col_px(c, tc, ssx, &tx0, &tx1)) return;
    if (!ktv_vp9_mt_resolve_dst_u8(c, plane, &dst_base, &dst_len, &stride)) return;
    int64_t fh = (c->mi_rows * 8) >> ssy;
    if (x < tx0 || y < 0 || tx1 - tx0 < bs || x > tx1 - bs || y >= fh) return;
    if (!ktv_mul_i64_ok(y, stride, &yr) || !ktv_add_i64_ok(yr, x, &off)) return;
    if (!ktv_plane_bounds_ok(dst_len, off, stride, bs, bs)) return;
    uint8_t above[65];
    uint8_t left[32];
    ktv_vp9_load_borders_tile_u8(dst_base, dst_len, off, stride, x, y, tx0, tx1, fh, bs, mode, have_top, have_left, 0, above, 65, left, 32);
    ktv_bytes_rw dr = { dst_base, dst_len };
    ktv_bytes_ro ar = { above, 65 };
    ktv_bytes_ro lr = { left, 32 };
    ktv_vp9_pred_intra_basic_u8(dr, off, stride, bs, ar, lr, mode, have_top, have_left);
}

void ktv_vp9_mt_pred_intra_basic(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, int64_t bs, int32_t mode, int32_t have_top, int32_t have_left, int32_t bd) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || (bs != 4 && bs != 8 && bs != 16 && bs != 32)) return;
    if (mode != 0 && mode != 1 && mode != 2 && mode != 9) return;
    if (ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1 || bd < 1 || bd > 16) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    int64_t tx0 = 0, tx1 = 0, dst_len = 0, stride = 0, yr = 0, off = 0;
    uint16_t *dst_base = NULL;
    if (!ktv_vp9_mt_tile_col_px(c, tc, ssx, &tx0, &tx1)) return;
    if (!ktv_vp9_mt_resolve_dst_u16(c, plane, &dst_base, &dst_len, &stride)) return;
    int64_t fh = (c->mi_rows * 8) >> ssy;
    if (x < tx0 || y < 0 || tx1 - tx0 < bs || x > tx1 - bs || y >= fh) return;
    if (!ktv_mul_i64_ok(y, stride, &yr) || !ktv_add_i64_ok(yr, x, &off)) return;
    if (!ktv_plane_bounds_ok(dst_len, off, stride, bs, bs)) return;
    uint16_t above[65];
    uint16_t left[32];
    ktv_vp9_load_borders_tile_u16(dst_base, dst_len, off, stride, x, y, tx0, tx1, fh, bs, mode, have_top, have_left, 0, bd, above, 65, left, 32);
    ktv_u16_rw dr = { dst_base, dst_len };
    ktv_u16_ro ar = { above, 65 };
    ktv_u16_ro lr = { left, 32 };
    ktv_vp9_pred_intra_basic_u16(dr, off, stride, bs, ar, lr, mode, have_top, have_left, bd);
}

void ktv_vp9_mt_copy_intra_border_u8(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, int64_t bw, int64_t bh, int32_t mode, int32_t flags, int32_t dir,
    ktv_bytes_rw above, ktv_bytes_rw left, ktv_bytes_rw blk) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1) return;
    if (bw <= 0 || bh <= 0 || bw > 64 || bh > 64) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    int64_t tx0 = 0, tx1 = 0, dst_len = 0, stride = 0, yr = 0, off = 0;
    uint8_t *dst_base = NULL;
    if (!ktv_vp9_mt_tile_col_px(c, tc, ssx, &tx0, &tx1)) return;
    if (!ktv_vp9_mt_resolve_dst_u8(c, plane, &dst_base, &dst_len, &stride)) return;
    int64_t fh = (c->mi_rows * 8) >> ssy;
    if (x < tx0 || y < 0 || tx1 - tx0 < bw || x > tx1 - bw || y >= fh) return;
    if (!ktv_mul_i64_ok(y, stride, &yr) || !ktv_add_i64_ok(yr, x, &off)) return;
    if (!ktv_plane_bounds_ok(dst_len, off, stride, bw, bh)) return;
    if (dir == 0) {
        if (bw != bh || bw > 32) return;
        ktv_vp9_load_borders_tile_u8(
            dst_base, dst_len, off, stride, x, y, tx0, tx1, fh, bw, mode,
            (flags & 1) != 0, (flags & 2) != 0, (flags & 4) != 0,
            above.data, above.len, left.data, left.len);
        return;
    }
    int64_t n_px = 0;
    if (!blk.data || !ktv_mul_i64_ok(bw, bh, &n_px) || blk.len < n_px) return;
    int64_t dst_tail = 0, dst_span = 0;
    if (!ktv_mul_i64_ok(bh - 1, stride, &dst_tail) || !ktv_add_i64_ok(dst_tail, bw, &dst_span)) return;
    uintptr_t d0 = (uintptr_t)(dst_base + off), b0 = (uintptr_t)blk.data;
    if (d0 > UINTPTR_MAX - (uintptr_t)dst_span || b0 > UINTPTR_MAX - (uintptr_t)n_px) return;
    int32_t disjoint = (b0 + (uintptr_t)n_px <= d0 || d0 + (uintptr_t)dst_span <= b0);
    if (dir == 1) {
        if (disjoint) {
            for (int64_t r = 0; r < bh; r++) memcpy(dst_base + off + r * stride, blk.data + r * bw, (size_t)bw);
        } else {
            for (int64_t r = 0; r < bh; r++) memmove(dst_base + off + r * stride, blk.data + r * bw, (size_t)bw);
        }
    } else if (dir == 2) {
        if (disjoint) {
            for (int64_t r = 0; r < bh; r++) memcpy(blk.data + r * bw, dst_base + off + r * stride, (size_t)bw);
        } else {
            for (int64_t r = 0; r < bh; r++) memmove(blk.data + r * bw, dst_base + off + r * stride, (size_t)bw);
        }
    }
}

void ktv_vp9_mt_copy_intra_border(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, int64_t bw, int64_t bh, int32_t mode, int32_t flags, int32_t dir,
    ktv_u16_rw above, ktv_u16_rw left, ktv_u16_rw blk, int32_t bd) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1 || bd < 1 || bd > 16) return;
    if (bw <= 0 || bh <= 0 || bw > 64 || bh > 64) return;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    int64_t tx0 = 0, tx1 = 0, dst_len = 0, stride = 0, yr = 0, off = 0;
    uint16_t *dst_base = NULL;
    if (!ktv_vp9_mt_tile_col_px(c, tc, ssx, &tx0, &tx1)) return;
    if (!ktv_vp9_mt_resolve_dst_u16(c, plane, &dst_base, &dst_len, &stride)) return;
    int64_t fh = (c->mi_rows * 8) >> ssy;
    if (x < tx0 || y < 0 || tx1 - tx0 < bw || x > tx1 - bw || y >= fh) return;
    if (!ktv_mul_i64_ok(y, stride, &yr) || !ktv_add_i64_ok(yr, x, &off)) return;
    if (!ktv_plane_bounds_ok(dst_len, off, stride, bw, bh)) return;
    if (dir == 0) {
        if (bw != bh || bw > 32) return;
        ktv_vp9_load_borders_tile_u16(
            dst_base, dst_len, off, stride, x, y, tx0, tx1, fh, bw, mode,
            (flags & 1) != 0, (flags & 2) != 0, (flags & 4) != 0, bd,
            above.data, above.len, left.data, left.len);
        return;
    }
    int64_t n_px = 0, dst_tail = 0, dst_span = 0, n_bytes = 0, dst_bytes = 0;
    if (!blk.data || !ktv_mul_i64_ok(bw, bh, &n_px) || blk.len < n_px) return;
    if (!ktv_mul_i64_ok(n_px, 2, &n_bytes)) return;
    if (!ktv_mul_i64_ok(bh - 1, stride, &dst_tail) || !ktv_add_i64_ok(dst_tail, bw, &dst_span) || !ktv_mul_i64_ok(dst_span, 2, &dst_bytes)) return;
    uintptr_t d0 = (uintptr_t)(dst_base + off), b0 = (uintptr_t)blk.data;
    if (d0 > UINTPTR_MAX - (uintptr_t)dst_bytes || b0 > UINTPTR_MAX - (uintptr_t)n_bytes) return;
    int32_t disjoint = (b0 + (uintptr_t)n_bytes <= d0 || d0 + (uintptr_t)dst_bytes <= b0);
    size_t row_bytes = (size_t)bw * sizeof(uint16_t);
    if (dir == 1) {
        if (disjoint) {
            for (int64_t r = 0; r < bh; r++) memcpy(dst_base + off + r * stride, blk.data + r * bw, row_bytes);
        } else {
            for (int64_t r = 0; r < bh; r++) memmove(dst_base + off + r * stride, blk.data + r * bw, row_bytes);
        }
    } else if (dir == 2) {
        if (disjoint) {
            for (int64_t r = 0; r < bh; r++) memcpy(blk.data + r * bw, dst_base + off + r * stride, row_bytes);
        } else {
            for (int64_t r = 0; r < bh; r++) memmove(blk.data + r * bw, dst_base + off + r * stride, row_bytes);
        }
    }
}
