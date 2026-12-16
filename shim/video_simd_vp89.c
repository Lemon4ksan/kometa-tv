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
    const __m256i one16 = _mm256_set1_epi16(1);
    const __m256i rnd = _mm256_set1_epi32(64);
    const __m256i zero = _mm256_setzero_si256();

    if (w == 16) {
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
            __m256i pBC = _mm256_add_epi16(pB, pC);

            __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(pA, pBC), one16);
            __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(pA, pBC), one16);
            lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
            hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            __m128i out = _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1));
            _mm_storeu_si128((__m128i *)(dst + r * dst_stride), out);
        }
        return;
    }

    const __m128i k02_128 = _mm256_castsi256_si128(k02);
    const __m128i k13_128 = _mm256_castsi256_si128(k13);
    const __m128i k45_128 = _mm256_castsi256_si128(k45);
    const __m128i one16_128 = _mm256_castsi256_si128(one16);
    const __m128i rnd_128 = _mm256_castsi256_si128(rnd);
    const __m128i z128 = _mm256_castsi256_si128(zero);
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
        __m128i pBC = _mm_add_epi16(pB, pC);
        __m128i lo = _mm_madd_epi16(_mm_unpacklo_epi16(pA, pBC), one16_128);
        __m128i hi = _mm_madd_epi16(_mm_unpackhi_epi16(pA, pBC), one16_128);
        lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd_128), 7);
        hi = _mm_srai_epi32(_mm_add_epi32(hi, rnd_128), 7);
        __m128i out = _mm_packus_epi16(_mm_packs_epi32(lo, hi), z128);
        if (w == 8) _mm_storel_epi64((__m128i *)(dst + r * dst_stride), out);
        else *(uint32_t *)(dst + r * dst_stride) = (uint32_t)_mm_cvtsi128_si32(out);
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
    const __m256i one16 = _mm256_set1_epi16(1);
    const __m256i rnd = _mm256_set1_epi32(64);
    const int64_t s2 = 2 * src_stride;
    const int64_t s3 = 3 * src_stride;

    if (w == 16 && h > 0) {
        __m128i r0 = _mm_loadu_si128((const __m128i *)(src - s2));
        __m128i r1 = _mm_loadu_si128((const __m128i *)(src - src_stride));
        __m128i r2 = _mm_loadu_si128((const __m128i *)(src));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(src + src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(src + s2));
        for (int64_t r = 0; r < h; r++) {
            __m128i r5 = _mm_loadu_si128((const __m128i *)(src + r * src_stride + s3));

            __m256i x02 = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r0, r2)), _mm_unpackhi_epi8(r0, r2), 1);
            __m256i x13 = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r1, r3)), _mm_unpackhi_epi8(r1, r3), 1);
            __m256i x45 = _mm256_inserti128_si256(_mm256_castsi128_si256(_mm_unpacklo_epi8(r4, r5)), _mm_unpackhi_epi8(r4, r5), 1);

            __m256i pA = _mm256_maddubs_epi16(x02, k02);
            __m256i pB = _mm256_maddubs_epi16(x13, k13);
            __m256i pC = _mm256_maddubs_epi16(x45, k45);
            __m256i pBC = _mm256_add_epi16(pB, pC);

            __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(pA, pBC), one16);
            __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(pA, pBC), one16);
            lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
            hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            __m128i out = _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1));
            _mm_storeu_si128((__m128i *)(dst + r * dst_stride), out);
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5;
        }
        return;
    }
    const __m128i k02_128 = _mm256_castsi256_si128(k02);
    const __m128i k13_128 = _mm256_castsi256_si128(k13);
    const __m128i k45_128 = _mm256_castsi256_si128(k45);
    const __m128i one16_128 = _mm256_castsi256_si128(one16);
    const __m128i rnd_128 = _mm256_castsi256_si128(rnd);
    const __m128i z128 = _mm_setzero_si128();
    for (int64_t r = 0; r < h; r++) {
        const uint8_t *s = src + r * src_stride;
        __m128i b0 = _mm_loadl_epi64((const __m128i *)(s - s2));
        __m128i b1 = _mm_loadl_epi64((const __m128i *)(s - src_stride));
        __m128i b2 = _mm_loadl_epi64((const __m128i *)(s));
        __m128i b3 = _mm_loadl_epi64((const __m128i *)(s + src_stride));
        __m128i b4 = _mm_loadl_epi64((const __m128i *)(s + s2));
        __m128i b5 = _mm_loadl_epi64((const __m128i *)(s + s3));

        __m128i pA = _mm_maddubs_epi16(_mm_unpacklo_epi8(b0, b2), k02_128);
        __m128i pB = _mm_maddubs_epi16(_mm_unpacklo_epi8(b1, b3), k13_128);
        __m128i pC = _mm_maddubs_epi16(_mm_unpacklo_epi8(b4, b5), k45_128);
        __m128i pBC = _mm_add_epi16(pB, pC);

        __m128i lo = _mm_madd_epi16(_mm_unpacklo_epi16(pA, pBC), one16_128);
        __m128i hi = _mm_madd_epi16(_mm_unpackhi_epi16(pA, pBC), one16_128);
        lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd_128), 7);
        hi = _mm_srai_epi32(_mm_add_epi32(hi, rnd_128), 7);
        __m128i out = _mm_packus_epi16(_mm_packs_epi32(lo, hi), z128);
        if (w == 8) {
            _mm_storel_epi64((__m128i *)(dst + r * dst_stride), out);
        } else {
            *(uint32_t *)(dst + r * dst_stride) = (uint32_t)_mm_cvtsi128_si32(out);
        }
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
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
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
        __m128i p32 = _mm_cvtsi32_si128(*(const int32_t *)(pred + r * stride));
        __m128i p16 = _mm_unpacklo_epi8(p32, z);
        __m128i out = _mm_packus_epi16(_mm_add_epi16(p16, vd), z);
        *(uint32_t *)(recon + r * stride) = (uint32_t)_mm_cvtsi128_si32(out);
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
        _mm_cvtsi32_si128(*(const int32_t *)(pred + 0 * stride)),
        _mm_cvtsi32_si128(*(const int32_t *)(pred + 1 * stride)));
    __m128i pr23 = _mm_unpacklo_epi32(
        _mm_cvtsi32_si128(*(const int32_t *)(pred + 2 * stride)),
        _mm_cvtsi32_si128(*(const int32_t *)(pred + 3 * stride)));
    __m128i u8_01 = _mm_packus_epi16(_mm_add_epi16(_mm_unpacklo_epi8(pr01, z), d01), z);
    __m128i u8_23 = _mm_packus_epi16(_mm_add_epi16(_mm_unpacklo_epi8(pr23, z), d23), z);
    *(uint32_t *)(recon + 0 * stride) = (uint32_t)_mm_cvtsi128_si32(u8_01);
    *(uint32_t *)(recon + 1 * stride) = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(u8_01, 4));
    *(uint32_t *)(recon + 2 * stride) = (uint32_t)_mm_cvtsi128_si32(u8_23);
    *(uint32_t *)(recon + 3 * stride) = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(u8_23, 4));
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

KTV_TARGET_AVX2
static inline int ktv_vp8_lf_filter_16_avx2(
    __m128i *vp3, __m128i *vp2, __m128i *vp1, __m128i *vp0,
    __m128i *vq0, __m128i *vq1, __m128i *vq2, __m128i *vq3,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh, int32_t is_mb_edge) {
    const int32_t mblim = 2 * edge_lim + int_lim;
    if ((uint32_t)int_lim < 255u && (uint32_t)mblim < 255u && (uint32_t)hev_thresh < 255u) {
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
            __m256i a0_16 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_mullo_epi16(w16, _mm256_set1_epi16(27)), v63), 7);
            __m256i a1_16 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_mullo_epi16(w16, _mm256_set1_epi16(18)), v63), 7);
            __m256i a2_16 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_mullo_epi16(w16, _mm256_set1_epi16(9)), v63), 7);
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
    // flat <= int_lim  <=>  !(flat > int_lim)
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

    const __m256i zero = _mm256_setzero_si256();
    *vp0 = _mm_packus_epi16(_mm256_castsi256_si128(np0), _mm256_extracti128_si256(np0, 1));
    *vq0 = _mm_packus_epi16(_mm256_castsi256_si128(nq0), _mm256_extracti128_si256(nq0, 1));
    *vp1 = _mm_packus_epi16(_mm256_castsi256_si128(np1), _mm256_extracti128_si256(np1, 1));
    *vq1 = _mm_packus_epi16(_mm256_castsi256_si128(nq1), _mm256_extracti128_si256(nq1, 1));
    *vp2 = _mm_packus_epi16(_mm256_castsi256_si128(np2), _mm256_extracti128_si256(np2, 1));
    *vq2 = _mm_packus_epi16(_mm256_castsi256_si128(nq2), _mm256_extracti128_si256(nq2, 1));
    (void)zero;
    return 1;
}

KTV_TARGET_AVX2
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
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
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
        for (int64_t y = 0; y < h; y++) {
            const uint16_t *s = src + y * sstride;
            uint16_t *d = dst + y * dstride;
            for (int64_t x = 0; x < w; x += 16) {
                const uint16_t *p = s + x;
                __m256i a = _mm256_loadu_si256((const __m256i *)(p - 3));
                __m256i b = _mm256_loadu_si256((const __m256i *)(p + 5));
                __m256i r0 = a;
                __m256i r1 = _mm256_alignr_epi8(b, a, 2);
                __m256i r2 = _mm256_alignr_epi8(b, a, 4);
                __m256i r3 = _mm256_alignr_epi8(b, a, 6);
                __m256i r4 = _mm256_alignr_epi8(b, a, 8);
                __m256i r5 = _mm256_alignr_epi8(b, a, 10);
                __m256i r6 = _mm256_alignr_epi8(b, a, 12);
                __m256i r7 = _mm256_alignr_epi8(b, a, 14);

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
                if (avg) {
                    res = _mm256_avg_epu16(_mm256_loadu_si256((const __m256i *)(d + x)), res);
                }
                _mm256_storeu_si256((__m256i *)(d + x), res);
            }
        }
        return;
    }

    const __m128i k01_128 = _mm256_castsi256_si128(k01);
    const __m128i k23_128 = _mm256_castsi256_si128(k23);
    const __m128i k45_128 = _mm256_castsi256_si128(k45);
    const __m128i k67_128 = _mm256_castsi256_si128(k67);
    const __m128i rnd_128 = _mm256_castsi256_si128(rnd);
    const __m128i vmax_128 = _mm256_castsi256_si128(vmax);
    for (int64_t y = 0; y < h; y++) {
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

    if (w == 16) {
        __m256i r0 = _mm256_loadu_si256((const __m256i *)(src - s3));
        __m256i r1 = _mm256_loadu_si256((const __m256i *)(src - s2));
        __m256i r2 = _mm256_loadu_si256((const __m256i *)(src - sstride));
        __m256i r3 = _mm256_loadu_si256((const __m256i *)(src));
        __m256i r4 = _mm256_loadu_si256((const __m256i *)(src + sstride));
        __m256i r5 = _mm256_loadu_si256((const __m256i *)(src + s2));
        __m256i r6 = _mm256_loadu_si256((const __m256i *)(src + s3));
        for (int64_t y = 0; y < h; y++) {
            uint16_t *d = dst + y * dstride;
            __m256i r7 = _mm256_loadu_si256((const __m256i *)(src + y * sstride + s4));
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
        return;
    }
    if (w >= 16) {
        for (int64_t y = 0; y < h; y++) {
            const uint16_t *s = src + y * sstride;
            uint16_t *d = dst + y * dstride;
            for (int64_t x = 0; x < w; x += 16) {
                const uint16_t *p = s + x;
                __m256i r0 = _mm256_loadu_si256((const __m256i *)(p - s3));
                __m256i r1 = _mm256_loadu_si256((const __m256i *)(p - s2));
                __m256i r2 = _mm256_loadu_si256((const __m256i *)(p - sstride));
                __m256i r3 = _mm256_loadu_si256((const __m256i *)(p));
                __m256i r4 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                __m256i r5 = _mm256_loadu_si256((const __m256i *)(p + s2));
                __m256i r6 = _mm256_loadu_si256((const __m256i *)(p + s3));
                __m256i r7 = _mm256_loadu_si256((const __m256i *)(p + s4));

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
                if (avg) {
                    res = _mm256_avg_epu16(_mm256_loadu_si256((const __m256i *)(d + x)), res);
                }
                _mm256_storeu_si256((__m256i *)(d + x), res);
            }
        }
        return;
    }

    const __m128i k01_128 = _mm256_castsi256_si128(k01);
    const __m128i k23_128 = _mm256_castsi256_si128(k23);
    const __m128i k45_128 = _mm256_castsi256_si128(k45);
    const __m128i k67_128 = _mm256_castsi256_si128(k67);
    const __m128i rnd_128 = _mm256_castsi256_si128(rnd);
    const __m128i vmax_128 = _mm256_castsi256_si128(vmax);
    __m128i r0 = _mm_loadu_si128((const __m128i *)(src - s3));
    __m128i r1 = _mm_loadu_si128((const __m128i *)(src - s2));
    __m128i r2 = _mm_loadu_si128((const __m128i *)(src - sstride));
    __m128i r3 = _mm_loadu_si128((const __m128i *)(src));
    __m128i r4 = _mm_loadu_si128((const __m128i *)(src + sstride));
    __m128i r5 = _mm_loadu_si128((const __m128i *)(src + s2));
    __m128i r6 = _mm_loadu_si128((const __m128i *)(src + s3));
    for (int64_t y = 0; y < h; y++) {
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

static void ktv_vp9_predict_unscaled_raw(
    const uint16_t *ref_ptr, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    uint16_t *dst_ptr, int64_t dst_stride, int64_t px0, int64_t py0,
    int32_t flt, int32_t subpel_x, int32_t subpel_y, int64_t w, int64_t h, int32_t avg, int32_t bd,
    int32_t use_avx2) {
    (void)use_avx2;
    const int32_t max_v = (1 << bd) - 1;
    uint16_t emul[72 * 72];
    const uint16_t *src_ptr = NULL;
    int64_t sstride = 0;

    if (px0 < 3 || py0 < 3 || w + 4 >= ref_w - px0 || h + 4 >= ref_h - py0) {
        const int64_t ew = w + 7;
        const int64_t eh = h + 7;
        for (int64_t r = 0; r < eh; r++) {
            int64_t cy = ktv_clamp_coord_add(py0, r - 3, ref_h);
            const uint16_t *rrow = ref_ptr + cy * ref_stride;
            uint16_t *erow = emul + r * 72;
            for (int64_t c = 0; c < ew; c++) {
                erow[c] = rrow[ktv_clamp_coord_add(px0, c - 3, ref_w)];
            }
        }
        src_ptr = emul + 3 * 72 + 3;
        sstride = 72;
    } else {
        src_ptr = ref_ptr + py0 * ref_stride + px0;
        sstride = ref_stride;
    }

    const int32_t aligned_w = (w == 4 || w == 8 || w == 16 || w == 32 || w == 64);
    (void)aligned_w;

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

    uint16_t tmp[72 * 64];
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && aligned_w) {
        ktv_vp9_convolve_h_avx2(src_ptr - 3 * sstride, sstride, tmp, 64, w, h + 7, fx, 0, max_v);
        ktv_vp9_convolve_v_avx2(tmp + 3 * 64, 64, dst_ptr, dst_stride, w, h, fy, avg, max_v);
        return;
    }
#endif
    ktv_vp9_convolve_h_scalar(src_ptr - 3 * sstride, sstride, tmp, 64, w, h + 7, fx, 0, max_v);
    ktv_vp9_convolve_v_scalar(tmp + 3 * 64, 64, dst_ptr, dst_stride, w, h, fy, avg, max_v);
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
        const uint16_t *pu = su + y * sstride, *pv = sv + y * sstride;
        __m256i ua = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv - 3)), _mm_loadu_si128((const __m128i *)(pu - 3)));
        __m256i ub = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + 5)), _mm_loadu_si128((const __m128i *)(pu + 5)));
        __m256i r0 = ua;
        __m256i r1 = _mm256_alignr_epi8(ub, ua, 2);
        __m256i r2 = _mm256_alignr_epi8(ub, ua, 4);
        __m256i r3 = _mm256_alignr_epi8(ub, ua, 6);
        __m256i r4 = _mm256_alignr_epi8(ub, ua, 8);
        __m256i r5 = _mm256_alignr_epi8(ub, ua, 10);
        __m256i r6 = _mm256_alignr_epi8(ub, ua, 12);
        __m256i r7 = _mm256_alignr_epi8(ub, ua, 14);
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
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *pu = su + y * sstride, *pv = sv + y * sstride;
        __m256i r0 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv - s3)), _mm_loadu_si128((const __m128i *)(pu - s3)));
        __m256i r1 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv - s2)), _mm_loadu_si128((const __m128i *)(pu - s2)));
        __m256i r2 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv - sstride)), _mm_loadu_si128((const __m128i *)(pu - sstride)));
        __m256i r3 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv)), _mm_loadu_si128((const __m128i *)(pu)));
        __m256i r4 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + sstride)), _mm_loadu_si128((const __m128i *)(pu + sstride)));
        __m256i r5 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + s2)), _mm_loadu_si128((const __m128i *)(pu + s2)));
        __m256i r6 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + s3)), _mm_loadu_si128((const __m128i *)(pu + s3)));
        __m256i r7 = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pv + s4)), _mm_loadu_si128((const __m128i *)(pu + s4)));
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
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_predict_uv_u16_avx2(
    const uint16_t *ru, const uint16_t *rv, int64_t rstride, int64_t rw, int64_t rh,
    uint16_t *du, uint16_t *dv, int64_t dstride, int64_t px0, int64_t py0,
    int32_t flt, int32_t sx, int32_t sy, int64_t w, int64_t h, int32_t avg, int32_t bd) {
    if (w == 8 && px0 >= 3 && py0 >= 3 && w + 4 < rw - px0 && h + 4 < rh - py0) {
        const uint16_t *su = ru + py0 * rstride + px0;
        const uint16_t *sv = rv + py0 * rstride + px0;
        const int32_t max_v = (1 << bd) - 1;
        if (sx == 0 && sy == 0) {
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
            return;
        }
        const int16_t *fx = KTV_VP9_SUBPEL_FILTERS[flt & 3][sx & 15];
        const int16_t *fy = KTV_VP9_SUBPEL_FILTERS[flt & 3][sy & 15];
        if (sy == 0) { ktv_vp9_convolve_h_uv8_u16_avx2(su, sv, rstride, du, dv, dstride, h, fx, avg, max_v); return; }
        if (sx == 0) { ktv_vp9_convolve_v_uv8_u16_avx2(su, sv, rstride, du, dv, dstride, h, fy, avg, max_v); return; }
        uint16_t tmp_u[72 * 8], tmp_v[72 * 8];
        ktv_vp9_convolve_h_uv8_u16_avx2(su - 3 * rstride, sv - 3 * rstride, rstride, tmp_u, tmp_v, 8, h + 7, fx, 0, max_v);
        ktv_vp9_convolve_v_uv8_u16_avx2(tmp_u + 3 * 8, tmp_v + 3 * 8, 8, du, dv, dstride, h, fy, avg, max_v);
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
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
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
    if (bd <= 8) return _mm256_srai_epi32(_mm256_slli_epi32(v, 16), 16);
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
    if (bd <= 8) {
        ktv_vp9_dct_rot8_avx2(a, b, ca_i, cb_i, o0, o1);
        return;
    }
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
    if (bd <= 8) {
        const __m256i ca = _mm256_set1_epi32(KTV_VP9_COSPI[ca_i]);
        const __m256i cb = _mm256_set1_epi32(KTV_VP9_COSPI[cb_i]);
        const __m256i rnd = _mm256_set1_epi32(8192);
        __m256i p0 = _mm256_sub_epi32(_mm256_mullo_epi32(b, cb), _mm256_mullo_epi32(a, ca));
        __m256i p1 = _mm256_add_epi32(_mm256_mullo_epi32(a, cb), _mm256_mullo_epi32(b, ca));
        *o0 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(p0, rnd), 14));
        *o1 = ktv_vp9_tx_clamp8_avx2(_mm256_srai_epi32(_mm256_add_epi32(p1, rnd), 14));
        return;
    }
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
    if (bd <= 8) {
        ktv_vp9_dct_half_rot8_avx2(s, d, o0, o1);
        return;
    }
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
    const __m128i rnd = _mm_set1_epi32(8);
    const __m128i zero128 = _mm_setzero_si128();
    const __m128i vmax = _mm_set1_epi32((1 << bd) - 1);
    __m128i out4[4] = {
        _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_srai_epi32(_mm256_add_epi32(v0, _mm256_set1_epi32(8)), 4), bd)),
        _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_srai_epi32(_mm256_add_epi32(v1, _mm256_set1_epi32(8)), 4), bd)),
        _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_srai_epi32(_mm256_add_epi32(v2, _mm256_set1_epi32(8)), 4), bd)),
        _mm256_castsi256_si128(ktv_vp9_tx_clamp8_bd_avx2(_mm256_srai_epi32(_mm256_add_epi32(v3, _mm256_set1_epi32(8)), 4), bd)),
    };
    (void)rnd;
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
        __m256i delta = ktv_vp9_tx_clamp8_bd_avx2(_mm256_srai_epi32(_mm256_add_epi32(rows[i], rnd), shift), bd);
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
static inline void ktv_vp9_idct16_core_8cols_avx2(__m256i s1[16], __m256i s2[16], int32_t bd) {
    const __m256i zero = _mm256_setzero_si256();
    for (int k = 0; k < 8; k++) s2[k] = s1[k];
    ktv_vp9_dct_rot8_bd_avx2(s1[8], s1[15], 30, 2, bd, &s2[8], &s2[15]);
    ktv_vp9_dct_rot8_bd_avx2(s1[9], s1[14], 14, 18, bd, &s2[9], &s2[14]);
    ktv_vp9_dct_rot8_bd_avx2(s1[10], s1[13], 22, 10, bd, &s2[10], &s2[13]);
    ktv_vp9_dct_rot8_bd_avx2(s1[11], s1[12], 6, 26, bd, &s2[11], &s2[12]);

    for (int k = 0; k < 4; k++) s1[k] = s2[k];
    ktv_vp9_dct_rot8_bd_avx2(s2[4], s2[7], 28, 4, bd, &s1[4], &s1[7]);
    ktv_vp9_dct_rot8_bd_avx2(s2[5], s2[6], 12, 20, bd, &s1[5], &s1[6]);
    s1[8] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[8], s2[9]), bd);
    s1[9] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[8], s2[9]), bd);
    s1[10] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[11], s2[10]), bd);
    s1[11] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[10], s2[11]), bd);
    s1[12] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[12], s2[13]), bd);
    s1[13] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[12], s2[13]), bd);
    s1[14] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[15], s2[14]), bd);
    s1[15] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[14], s2[15]), bd);

    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_add_epi32(s1[0], s1[1]), _mm256_sub_epi32(s1[0], s1[1]), bd, &s2[0], &s2[1]);
    ktv_vp9_dct_rot8_bd_avx2(s1[2], s1[3], 24, 8, bd, &s2[2], &s2[3]);
    s2[4] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[4], s1[5]), bd);
    s2[5] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[4], s1[5]), bd);
    s2[6] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[7], s1[6]), bd);
    s2[7] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[6], s1[7]), bd);
    s2[8] = s1[8]; s2[15] = s1[15];
    ktv_vp9_dct_rot_inv8_bd_avx2(s1[9], s1[14], 8, 24, bd, &s2[9], &s2[14]);
    ktv_vp9_dct_rot8_bd_avx2(_mm256_sub_epi32(zero, s1[10]), s1[13], 24, 8, bd, &s2[10], &s2[13]);
    s2[11] = s1[11]; s2[12] = s1[12];

    s1[0] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[0], s2[3]), bd);
    s1[1] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[1], s2[2]), bd);
    s1[2] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[1], s2[2]), bd);
    s1[3] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[0], s2[3]), bd);
    s1[4] = s2[4]; s1[7] = s2[7];
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_sub_epi32(s2[6], s2[5]), _mm256_add_epi32(s2[5], s2[6]), bd, &s1[5], &s1[6]);
    s1[8] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[8], s2[11]), bd);
    s1[9] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[9], s2[10]), bd);
    s1[10] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[9], s2[10]), bd);
    s1[11] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[8], s2[11]), bd);
    s1[12] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[15], s2[12]), bd);
    s1[13] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[14], s2[13]), bd);
    s1[14] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[13], s2[14]), bd);
    s1[15] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[12], s2[15]), bd);

    for (int k = 0; k < 4; k++) {
        s2[k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[k], s1[7 - k]), bd);
        s2[7 - k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[k], s1[7 - k]), bd);
    }
    s2[8] = s1[8]; s2[9] = s1[9]; s2[14] = s1[14]; s2[15] = s1[15];
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_sub_epi32(s1[13], s1[10]), _mm256_add_epi32(s1[10], s1[13]), bd, &s2[10], &s2[13]);
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_sub_epi32(s1[12], s1[11]), _mm256_add_epi32(s1[11], s1[12]), bd, &s2[11], &s2[12]);

    for (int k = 0; k < 8; k++) {
        s1[k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[k], s2[15 - k]), bd);
        s1[15 - k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[k], s2[15 - k]), bd);
    }
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct16_perm_clamp_8cols_avx2(__m256i s1[16], const __m256i in[16], int32_t bd) {
    static const int EVEN[16] = { 0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15 };
    for (int k = 0; k < 16; k++) s1[k] = ktv_vp9_tx_clamp8_bd_avx2(in[EVEN[k]], bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct16_core_4active_avx2(const __m256i in[4], __m256i out[16], int32_t bd) {
    const __m256i zero = _mm256_setzero_si256();
    const __m256i i0 = ktv_vp9_tx_clamp8_bd_avx2(in[0], bd);
    const __m256i i1 = ktv_vp9_tx_clamp8_bd_avx2(in[1], bd);
    const __m256i i2 = ktv_vp9_tx_clamp8_bd_avx2(in[2], bd);
    const __m256i i3 = ktv_vp9_tx_clamp8_bd_avx2(in[3], bd);
    __m256i s1[16], s2[16];

    // Stage 1: only s1[0]=i0, s1[4]=i2, s1[8]=i1, s1[12]=i3 are non-zero.
    s2[0] = i0; s2[4] = i2;
    ktv_vp9_dct_rot8_bd_avx2(i1, zero, 30, 2, bd, &s2[8], &s2[15]);
    ktv_vp9_dct_rot8_bd_avx2(zero, i3, 6, 26, bd, &s2[11], &s2[12]);

    // Stage 2:
    s1[0] = i0;
    ktv_vp9_dct_rot8_bd_avx2(i2, zero, 28, 4, bd, &s1[4], &s1[7]);
    s1[8] = s2[8]; s1[9] = s2[8];
    s1[10] = s2[11];
    s1[11] = s2[11];
    s1[12] = s2[12];
    s1[13] = s2[12];
    s1[14] = s2[15];
    s1[15] = s2[15];

    // Stage 3:
    ktv_vp9_dct_half_rot8_bd_avx2(i0, i0, bd, &s2[0], &s2[1]);
    s2[4] = s1[4]; s2[5] = s1[4]; s2[6] = s1[7]; s2[7] = s1[7];
    s2[8] = s1[8]; s2[15] = s1[15];
    ktv_vp9_dct_rot_inv8_bd_avx2(s1[9], s1[14], 8, 24, bd, &s2[9], &s2[14]);
    ktv_vp9_dct_rot8_bd_avx2(_mm256_sub_epi32(zero, s1[10]), s1[13], 24, 8, bd, &s2[10], &s2[13]);
    s2[11] = s1[11]; s2[12] = s1[12];

    // Stage 4: s2[2]==0, s2[3]==0, s2[1]==s2[0]
    s1[0] = s2[0]; s1[1] = s2[1]; s1[2] = s2[1]; s1[3] = s2[0];
    s1[4] = s2[4]; s1[7] = s2[7];
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_sub_epi32(s2[6], s2[5]), _mm256_add_epi32(s2[5], s2[6]), bd, &s1[5], &s1[6]);
    s1[8] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[8], s2[11]), bd);
    s1[9] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[9], s2[10]), bd);
    s1[10] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[9], s2[10]), bd);
    s1[11] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[8], s2[11]), bd);
    s1[12] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[15], s2[12]), bd);
    s1[13] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[14], s2[13]), bd);
    s1[14] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[13], s2[14]), bd);
    s1[15] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[12], s2[15]), bd);

    // Stage 5:
    for (int k = 0; k < 4; k++) {
        s2[k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[k], s1[7 - k]), bd);
        s2[7 - k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[k], s1[7 - k]), bd);
    }
    s2[8] = s1[8]; s2[9] = s1[9]; s2[14] = s1[14]; s2[15] = s1[15];
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_sub_epi32(s1[13], s1[10]), _mm256_add_epi32(s1[10], s1[13]), bd, &s2[10], &s2[13]);
    ktv_vp9_dct_half_rot8_bd_avx2(_mm256_sub_epi32(s1[12], s1[11]), _mm256_add_epi32(s1[11], s1[12]), bd, &s2[11], &s2[12]);

    // Stage 6:
    for (int k = 0; k < 8; k++) {
        out[k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s2[k], s2[15 - k]), bd);
        out[15 - k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s2[k], s2[15 - k]), bd);
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_idct16x16_avx2(
    uint16_t *plane, int64_t stride, const int32_t *inp, int64_t active_rows, int32_t bd) {
    __m256i col0[16], col1[16];
    const __m256i zero = _mm256_setzero_si256();
    if (active_rows <= 4) {
        __m256i l8[8], r8[8], raw4[4], s1[16];
        for (int r = 0; r < 4; r++) l8[r] = _mm256_loadu_si256((const __m256i *)(inp + r * 16));
        for (int r = 4; r < 8; r++) l8[r] = zero;
        ktv_vp9_transpose_8x8_i32(l8);
        for (int k = 0; k < 4; k++) raw4[k] = l8[k];
        ktv_vp9_idct16_core_4active_avx2(raw4, s1, bd);
        for (int k = 0; k < 8; k++) { l8[k] = s1[k]; r8[k] = s1[8 + k]; }
        ktv_vp9_transpose_8x8_i32(l8);
        ktv_vp9_transpose_8x8_i32(r8);
        __m256i out_a[16], out_b[16];
        ktv_vp9_idct16_core_4active_avx2(l8, out_a, bd);
        ktv_vp9_store_add_8cols_avx2(plane, stride, 16, out_a, 6, bd);
        ktv_vp9_idct16_core_4active_avx2(r8, out_b, bd);
        ktv_vp9_store_add_8cols_avx2(plane + 8, stride, 16, out_b, 6, bd);
        return;
    }
    for (int k = 0; k < 16; k++) { col0[k] = zero; col1[k] = zero; }
    int bands = (active_rows <= 8) ? 1 : 2;
    for (int b = 0; b < bands; b++) {
        __m256i l8[8], r8[8], raw[16], s1[16], s2[16];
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
    __m256i s1a[16], s2a[16], s1b[16], s2b[16];
    ktv_vp9_idct16_perm_clamp_8cols_avx2(s1a, col0, bd);
    ktv_vp9_idct16_core_8cols_avx2(s1a, s2a, bd);
    ktv_vp9_store_add_8cols_avx2(plane, stride, 16, s1a, 6, bd);
    ktv_vp9_idct16_perm_clamp_8cols_avx2(s1b, col1, bd);
    ktv_vp9_idct16_core_8cols_avx2(s1b, s2b, bd);
    ktv_vp9_store_add_8cols_avx2(plane + 8, stride, 16, s1b, 6, bd);
}

KTV_TARGET_AVX2
static inline void ktv_vp9_idct32_8cols_avx2(const __m256i in[32], __m256i out[32], int32_t bd) {
    static const int EVEN[16] = { 0, 16, 8, 24, 4, 20, 12, 28, 2, 18, 10, 26, 6, 22, 14, 30 };
    const __m256i zero = _mm256_setzero_si256();
    __m256i s1[32], s2[32];
    for (int k = 0; k < 16; k++) s1[k] = ktv_vp9_tx_clamp8_bd_avx2(in[EVEN[k]], bd);
    ktv_vp9_dct_rot8_bd_avx2(ktv_vp9_tx_clamp8_bd_avx2(in[1], bd), ktv_vp9_tx_clamp8_bd_avx2(in[31], bd), 31, 1, bd, &s1[16], &s1[31]);
    ktv_vp9_dct_rot8_bd_avx2(ktv_vp9_tx_clamp8_bd_avx2(in[17], bd), ktv_vp9_tx_clamp8_bd_avx2(in[15], bd), 15, 17, bd, &s1[17], &s1[30]);
    ktv_vp9_dct_rot8_bd_avx2(ktv_vp9_tx_clamp8_bd_avx2(in[9], bd), ktv_vp9_tx_clamp8_bd_avx2(in[23], bd), 23, 9, bd, &s1[18], &s1[29]);
    ktv_vp9_dct_rot8_bd_avx2(ktv_vp9_tx_clamp8_bd_avx2(in[25], bd), ktv_vp9_tx_clamp8_bd_avx2(in[7], bd), 7, 25, bd, &s1[19], &s1[28]);
    ktv_vp9_dct_rot8_bd_avx2(ktv_vp9_tx_clamp8_bd_avx2(in[5], bd), ktv_vp9_tx_clamp8_bd_avx2(in[27], bd), 27, 5, bd, &s1[20], &s1[27]);
    ktv_vp9_dct_rot8_bd_avx2(ktv_vp9_tx_clamp8_bd_avx2(in[21], bd), ktv_vp9_tx_clamp8_bd_avx2(in[11], bd), 11, 21, bd, &s1[21], &s1[26]);
    ktv_vp9_dct_rot8_bd_avx2(ktv_vp9_tx_clamp8_bd_avx2(in[13], bd), ktv_vp9_tx_clamp8_bd_avx2(in[19], bd), 19, 13, bd, &s1[22], &s1[25]);
    ktv_vp9_dct_rot8_bd_avx2(ktv_vp9_tx_clamp8_bd_avx2(in[29], bd), ktv_vp9_tx_clamp8_bd_avx2(in[3], bd), 3, 29, bd, &s1[23], &s1[24]);

    ktv_vp9_idct16_core_8cols_avx2(s1, s2, bd);

    for (int k = 0; k < 4; k++) {
        int b = 16 + k * 4;
        s2[b] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[b], s1[b + 1]), bd);
        s2[b + 1] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[b], s1[b + 1]), bd);
        s2[b + 2] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[b + 3], s1[b + 2]), bd);
        s2[b + 3] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[b + 2], s1[b + 3]), bd);
    }
    s1[16] = s2[16]; s1[31] = s2[31];
    ktv_vp9_dct_rot_inv8_bd_avx2(s2[17], s2[30], 4, 28, bd, &s1[17], &s1[30]);
    ktv_vp9_dct_rot8_bd_avx2(_mm256_sub_epi32(zero, s2[18]), s2[29], 28, 4, bd, &s1[18], &s1[29]);
    s1[19] = s2[19]; s1[20] = s2[20];
    ktv_vp9_dct_rot_inv8_bd_avx2(s2[21], s2[26], 20, 12, bd, &s1[21], &s1[26]);
    ktv_vp9_dct_rot8_bd_avx2(_mm256_sub_epi32(zero, s2[22]), s2[25], 12, 20, bd, &s1[22], &s1[25]);
    s1[23] = s2[23]; s1[24] = s2[24]; s1[27] = s2[27]; s1[28] = s2[28];

    s2[16] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[16], s1[19]), bd);
    s2[17] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[17], s1[18]), bd);
    s2[18] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[17], s1[18]), bd);
    s2[19] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[16], s1[19]), bd);
    s2[20] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[23], s1[20]), bd);
    s2[21] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[22], s1[21]), bd);
    s2[22] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[21], s1[22]), bd);
    s2[23] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[20], s1[23]), bd);
    s2[24] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[24], s1[27]), bd);
    s2[25] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[25], s1[26]), bd);
    s2[26] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[25], s1[26]), bd);
    s2[27] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[24], s1[27]), bd);
    s2[28] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[31], s1[28]), bd);
    s2[29] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[30], s1[29]), bd);
    s2[30] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[29], s1[30]), bd);
    s2[31] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[28], s1[31]), bd);

    s1[16] = s2[16]; s1[17] = s2[17];
    ktv_vp9_dct_rot_inv8_bd_avx2(s2[18], s2[29], 8, 24, bd, &s1[18], &s1[29]);
    ktv_vp9_dct_rot_inv8_bd_avx2(s2[19], s2[28], 8, 24, bd, &s1[19], &s1[28]);
    ktv_vp9_dct_rot8_bd_avx2(_mm256_sub_epi32(zero, s2[20]), s2[27], 24, 8, bd, &s1[20], &s1[27]);
    ktv_vp9_dct_rot8_bd_avx2(_mm256_sub_epi32(zero, s2[21]), s2[26], 24, 8, bd, &s1[21], &s1[26]);
    for (int k = 0; k < 4; k++) s1[22 + k] = s2[22 + k];
    s1[30] = s2[30]; s1[31] = s2[31];

    for (int k = 0; k < 4; k++) {
        s2[16 + k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[16 + k], s1[23 - k]), bd);
        s2[23 - k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[16 + k], s1[23 - k]), bd);
        s2[24 + k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[31 - k], s1[24 + k]), bd);
        s2[31 - k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[24 + k], s1[31 - k]), bd);
    }
    for (int k = 0; k < 4; k++) {
        s1[16 + k] = s2[16 + k]; s1[28 + k] = s2[28 + k];
        ktv_vp9_dct_half_rot8_bd_avx2(
            _mm256_sub_epi32(s2[27 - k], s2[20 + k]),
            _mm256_add_epi32(s2[20 + k], s2[27 - k]),
            bd, &s1[20 + k], &s1[27 - k]);
    }
    for (int k = 0; k < 16; k++) {
        out[k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_add_epi32(s1[k], s1[31 - k]), bd);
        out[31 - k] = ktv_vp9_tx_clamp8_bd_avx2(_mm256_sub_epi32(s1[k], s1[31 - k]), bd);
    }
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
    int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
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
    if (use_avx2 && tx_type == 0) {
        if (tx_size == 0) { ktv_vp9_idct4x4_avx2(dst, stride, inp.data, bd); return; }
        if (tx_size == 1) {
            if (bd <= 8) ktv_vp9_idct8x8_8bit_avx2(dst, stride, inp.data, active_rows);
            else ktv_vp9_idct8x8_bd_avx2(dst, stride, inp.data, active_rows, bd);
            return;
        }
        if (tx_size == 2) { ktv_vp9_idct16x16_avx2(dst, stride, inp.data, active_rows, bd); return; }
        if (tx_size == 3) { ktv_vp9_idct32x32_avx2(dst, stride, inp.data, active_rows, bd); return; }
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

KTV_TARGET_AVX2
static inline void ktv_vp9_lf_f4_16_avx2(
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
}

KTV_TARGET_AVX2
static int ktv_vp9_lf_filter_16_vec(
    __m256i p[8], __m256i q[8], int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr, int32_t bd) {
    const __m256i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m256i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];

    __m256i flat_d = _mm256_max_epi16(ktv_vp8_absdiff_i16(p3, p2), ktv_vp8_absdiff_i16(p2, p1));
    flat_d = _mm256_max_epi16(flat_d, ktv_vp8_absdiff_i16(p1, p0));
    flat_d = _mm256_max_epi16(flat_d, ktv_vp8_absdiff_i16(q3, q2));
    flat_d = _mm256_max_epi16(flat_d, ktv_vp8_absdiff_i16(q2, q1));
    flat_d = _mm256_max_epi16(flat_d, ktv_vp8_absdiff_i16(q1, q0));
    __m256i bad_lim = _mm256_cmpgt_epi16(flat_d, _mm256_set1_epi16((int16_t)lim));

    __m256i edge_d = _mm256_add_epi16(
        _mm256_slli_epi16(ktv_vp8_absdiff_i16(p0, q0), 1),
        _mm256_srai_epi16(ktv_vp8_absdiff_i16(p1, q1), 1));
    __m256i bad_mblim = _mm256_cmpgt_epi16(edge_d, _mm256_set1_epi16((int16_t)mblim));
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
    __m256i np[8], nq[8];
    for (int i = 0; i < 8; i++) { np[i] = p[i]; nq[i] = q[i]; }

    if (!_mm256_testz_si256(mask4, mask4)) {
        const __m256i half = _mm256_set1_epi16((int16_t)(1 << (bd - 1)));
        const __m256i s_min = _mm256_set1_epi16((int16_t)(-(1 << (bd - 1))));
        const __m256i s_max = _mm256_set1_epi16((int16_t)((1 << (bd - 1)) - 1));
        __m256i ps1 = _mm256_sub_epi16(p1, half), ps0 = _mm256_sub_epi16(p0, half);
        __m256i qs0 = _mm256_sub_epi16(q0, half), qs1 = _mm256_sub_epi16(q1, half);
        __m256i hev_d = _mm256_max_epi16(ktv_vp8_absdiff_i16(p1, p0), ktv_vp8_absdiff_i16(q1, q0));
        __m256i hev = _mm256_cmpgt_epi16(hev_d, _mm256_set1_epi16((int16_t)hev_thr));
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
        np[7] = _mm256_blendv_epi8(np[7], o_p0, mask4);
        nq[0] = _mm256_blendv_epi8(nq[0], o_q0, mask4);
        np[6] = _mm256_blendv_epi8(np[6], o_p1, outer_m);
        nq[1] = _mm256_blendv_epi8(nq[1], o_q1, outer_m);
    }

    if (!_mm256_testz_si256(f4_mask, f4_mask)) {
        ktv_vp9_lf_f4_16_avx2(p, q, taps, bd, f4_mask, np, nq);
    }

    for (int i = 0; i < 8; i++) { p[i] = np[i]; q[i] = nq[i]; }
    return 1;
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
    __m128i np[8], nq[8];
    for (int i = 0; i < 8; i++) { np[i] = p[i]; nq[i] = q[i]; }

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
        np[7] = _mm_blendv_epi8(np[7], o_p0, mask4);
        nq[0] = _mm_blendv_epi8(nq[0], o_q0, mask4);
        np[6] = _mm_blendv_epi8(np[6], o_p1, outer_m);
        nq[1] = _mm_blendv_epi8(nq[1], o_q1, outer_m);
    }

    if (!_mm_testz_si128(f4_mask, f4_mask)) {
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
    }

    for (int i = 0; i < 8; i++) { p[i] = np[i]; q[i] = nq[i]; }
    return 1;
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge16_u16_avx2(
    uint16_t *buf, int64_t off, int64_t step,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr, int32_t bd) {
    __m256i p[8], q[8];
    uint16_t *ptr = buf + off;
    if (taps == 16) {
        for (int i = 0; i < 8; i++) {
            p[i] = _mm256_loadu_si256((const __m256i *)(ptr + (i - 8) * step));
            q[i] = _mm256_loadu_si256((const __m256i *)(ptr + i * step));
        }
        if (!ktv_vp9_lf_filter_16_vec(p, q, 16, mblim, lim, hev_thr, bd)) return;
        for (int i = 1; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
        for (int i = 0; i < 7; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
    } else {
        for (int i = 0; i < 4; i++) p[i] = q[i + 4] = _mm256_setzero_si256();
        for (int i = 4; i < 8; i++) p[i] = _mm256_loadu_si256((const __m256i *)(ptr + (i - 8) * step));
        for (int i = 0; i < 4; i++) q[i] = _mm256_loadu_si256((const __m256i *)(ptr + i * step));
        if (!ktv_vp9_lf_filter_16_vec(p, q, taps, mblim, lim, hev_thr, bd)) return;
        for (int i = 5; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
        for (int i = 0; i < 3; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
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
static void ktv_vp9_lf_edge16_vert_u16_avx2(
    uint16_t *buf, int64_t off, int64_t stride,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr, int32_t bd) {
    uint16_t *ptr = buf + off;
    __m256i p[8], q[8];
    if (taps == 16) {
        for (int r = 0; r < 8; r++) {
            p[r] = _mm256_set_m128i(
                _mm_loadu_si128((const __m128i *)(ptr + (r + 8) * stride - 8)),
                _mm_loadu_si128((const __m128i *)(ptr + r * stride - 8)));
            q[r] = _mm256_set_m128i(
                _mm_loadu_si128((const __m128i *)(ptr + (r + 8) * stride)),
                _mm_loadu_si128((const __m128i *)(ptr + r * stride)));
        }
        ktv_transpose_8x8x2_u16(p);
        ktv_transpose_8x8x2_u16(q);
        if (!ktv_vp9_lf_filter_16_vec(p, q, 16, mblim, lim, hev_thr, bd)) return;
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
        if (!ktv_vp9_lf_filter_16_vec(p, q, taps, mblim, lim, hev_thr, bd)) return;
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
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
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

static inline uint32_t ktv_load_u32_unaligned(const void *p) {
    uint32_t v;
    memcpy(&v, p, sizeof(v));
    return v;
}

static inline void ktv_store_u32_unaligned(void *p, uint32_t v) {
    memcpy(p, &v, sizeof(v));
}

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
static void ktv_vp9_convolve_h_u8_avx2(
    const uint8_t *src, int64_t sstride, uint8_t *dst, int64_t dstride,
    int64_t w, int64_t h, const int16_t *f, int32_t avg) {
    const __m256i f01 = _mm256_set1_epi16(ktv_pack_i8x2(f[0], f[1]));
    const __m256i f23 = _mm256_set1_epi16(ktv_pack_i8x2(f[2], f[3]));
    const __m256i f45 = _mm256_set1_epi16(ktv_pack_i8x2(f[4], f[5]));
    const __m256i f67 = _mm256_set1_epi16(ktv_pack_i8x2(f[6], f[7]));
    const __m256i rnd = _mm256_set1_epi32(64);

    const __m256i one16 = _mm256_set1_epi16(1);
    if (w >= 16) {
        for (int64_t y = 0; y < h; y++) {
            const uint8_t *s = src + y * sstride - 3;
            uint8_t *d = dst + y * dstride;
            for (int64_t x = 0; x < w; x += 16) {
                const uint8_t *p = s + x;
                __m128i a = _mm_loadu_si128((const __m128i *)p);
                __m128i b = _mm_loadl_epi64((const __m128i *)(p + 16));
                __m128i p0 = a;
                __m128i p1 = _mm_alignr_epi8(b, a, 1);
                __m128i p2 = _mm_alignr_epi8(b, a, 2);
                __m128i p3 = _mm_alignr_epi8(b, a, 3);
                __m128i p4 = _mm_alignr_epi8(b, a, 4);
                __m128i p5 = _mm_alignr_epi8(b, a, 5);
                __m128i p6 = _mm_alignr_epi8(b, a, 6);
                __m128i p7 = _mm_alignr_epi8(b, a, 7);
                __m256i s01 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p0, p1), _mm_unpacklo_epi8(p0, p1)), f01);
                __m256i s23 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p2, p3), _mm_unpacklo_epi8(p2, p3)), f23);
                __m256i s45 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p4, p5), _mm_unpacklo_epi8(p4, p5)), f45);
                __m256i s67 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p6, p7), _mm_unpacklo_epi8(p6, p7)), f67);
                __m256i s0167 = _mm256_add_epi16(s01, s67);
                __m256i lo = _mm256_add_epi32(
                    _mm256_madd_epi16(_mm256_unpacklo_epi16(s23, s45), one16),
                    _mm256_srai_epi32(_mm256_unpacklo_epi16(s0167, s0167), 16));
                __m256i hi = _mm256_add_epi32(
                    _mm256_madd_epi16(_mm256_unpackhi_epi16(s23, s45), one16),
                    _mm256_srai_epi32(_mm256_unpackhi_epi16(s0167, s0167), 16));
                lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
                hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
                __m256i p16 = _mm256_packs_epi32(lo, hi);
                __m128i res = _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1));
                if (avg) res = _mm_avg_epu8(_mm_loadu_si128((const __m128i *)(d + x)), res);
                _mm_storeu_si128((__m128i *)(d + x), res);
            }
        }
        return;
    }

    const __m128i f01_128 = _mm256_castsi256_si128(f01);
    const __m128i f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45);
    const __m128i f67_128 = _mm256_castsi256_si128(f67);
    if (w == 8) {
        for (int64_t y = 0; y < h; y++) {
            const uint8_t *p = src + y * sstride - 3;
            uint8_t *d = dst + y * dstride;
            __m128i p0 = _mm_loadl_epi64((const __m128i *)p);
            __m128i p1 = _mm_loadl_epi64((const __m128i *)(p + 1));
            __m128i p2 = _mm_loadl_epi64((const __m128i *)(p + 2));
            __m128i p3 = _mm_loadl_epi64((const __m128i *)(p + 3));
            __m128i p4 = _mm_loadl_epi64((const __m128i *)(p + 4));
            __m128i p5 = _mm_loadl_epi64((const __m128i *)(p + 5));
            __m128i p6 = _mm_loadl_epi64((const __m128i *)(p + 6));
            __m128i p7 = _mm_loadl_epi64((const __m128i *)(p + 7));
            __m128i s01 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p0, p1), f01_128);
            __m128i s23 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128);
            __m128i s45 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128);
            __m128i s67 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p6, p7), f67_128);
            __m256i sum = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_cvtepi16_epi32(s01), _mm256_cvtepi16_epi32(s23)),
                _mm256_add_epi32(_mm256_cvtepi16_epi32(s45), _mm256_cvtepi16_epi32(s67)));
            sum = _mm256_srai_epi32(_mm256_add_epi32(sum, rnd), 7);
            __m256i p16 = _mm256_permute4x64_epi64(_mm256_packs_epi32(sum, sum), 0xD8);
            __m128i res = _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_castsi256_si128(p16));
            if (avg) res = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)d), res);
            _mm_storel_epi64((__m128i *)d, res);
        }
        return;
    }

    const __m128i rnd_128 = _mm256_castsi256_si128(rnd);
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *p = src + y * sstride - 3;
        uint8_t *d = dst + y * dstride;
        __m128i p0 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p));
        __m128i p1 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p + 1));
        __m128i p2 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p + 2));
        __m128i p3 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p + 3));
        __m128i p4 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p + 4));
        __m128i p5 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p + 5));
        __m128i p6 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p + 6));
        __m128i p7 = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(p + 7));
        __m128i s01 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p0, p1), f01_128);
        __m128i s23 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128);
        __m128i s45 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128);
        __m128i s67 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p6, p7), f67_128);
        __m128i sum = _mm_add_epi32(
            _mm_add_epi32(_mm_cvtepi16_epi32(s01), _mm_cvtepi16_epi32(s23)),
            _mm_add_epi32(_mm_cvtepi16_epi32(s45), _mm_cvtepi16_epi32(s67)));
        sum = _mm_srai_epi32(_mm_add_epi32(sum, rnd_128), 7);
        __m128i p16 = _mm_packs_epi32(sum, sum);
        __m128i res = _mm_packus_epi16(p16, p16);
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
    const __m256i rnd = _mm256_set1_epi32(64);
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;
    const __m256i one16 = _mm256_set1_epi16(1);

    if (w == 32) {
        __m256i r0 = _mm256_loadu_si256((const __m256i *)(src - s3));
        __m256i r1 = _mm256_loadu_si256((const __m256i *)(src - s2));
        __m256i r2 = _mm256_loadu_si256((const __m256i *)(src - sstride));
        __m256i r3 = _mm256_loadu_si256((const __m256i *)(src));
        __m256i r4 = _mm256_loadu_si256((const __m256i *)(src + sstride));
        __m256i r5 = _mm256_loadu_si256((const __m256i *)(src + s2));
        __m256i r6 = _mm256_loadu_si256((const __m256i *)(src + s3));
        for (int64_t y = 0; y < h; y++) {
            uint8_t *d = dst + y * dstride;
            __m256i r7 = _mm256_loadu_si256((const __m256i *)(src + y * sstride + s4));
            __m256i l01 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r0, r1), f01);
            __m256i h01 = _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r0, r1), f01);
            __m256i l23 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r2, r3), f23);
            __m256i h23 = _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r2, r3), f23);
            __m256i l45 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r4, r5), f45);
            __m256i h45 = _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r4, r5), f45);
            __m256i l67 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r6, r7), f67);
            __m256i h67 = _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r6, r7), f67);
            __m256i l0167 = _mm256_add_epi16(l01, l67);
            __m256i h0167 = _mm256_add_epi16(h01, h67);
            __m256i l0 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(l23, l45), one16), _mm256_srai_epi32(_mm256_unpacklo_epi16(l0167, l0167), 16));
            __m256i l1 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(l23, l45), one16), _mm256_srai_epi32(_mm256_unpackhi_epi16(l0167, l0167), 16));
            __m256i h0 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(h23, h45), one16), _mm256_srai_epi32(_mm256_unpacklo_epi16(h0167, h0167), 16));
            __m256i h1 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(h23, h45), one16), _mm256_srai_epi32(_mm256_unpackhi_epi16(h0167, h0167), 16));
            l0 = _mm256_srai_epi32(_mm256_add_epi32(l0, rnd), 7);
            l1 = _mm256_srai_epi32(_mm256_add_epi32(l1, rnd), 7);
            h0 = _mm256_srai_epi32(_mm256_add_epi32(h0, rnd), 7);
            h1 = _mm256_srai_epi32(_mm256_add_epi32(h1, rnd), 7);
            __m256i res = _mm256_packus_epi16(_mm256_packs_epi32(l0, l1), _mm256_packs_epi32(h0, h1));
            if (avg) res = _mm256_avg_epu8(_mm256_loadu_si256((const __m256i *)d), res);
            _mm256_storeu_si256((__m256i *)d, res);
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        return;
    }

    if (w >= 32) {
        for (int64_t y = 0; y < h; y++) {
            const uint8_t *s = src + y * sstride;
            uint8_t *d = dst + y * dstride;
            for (int64_t x = 0; x < w; x += 32) {
                const uint8_t *p = s + x;
                __m256i r0 = _mm256_loadu_si256((const __m256i *)(p - s3));
                __m256i r1 = _mm256_loadu_si256((const __m256i *)(p - s2));
                __m256i r2 = _mm256_loadu_si256((const __m256i *)(p - sstride));
                __m256i r3 = _mm256_loadu_si256((const __m256i *)(p));
                __m256i r4 = _mm256_loadu_si256((const __m256i *)(p + sstride));
                __m256i r5 = _mm256_loadu_si256((const __m256i *)(p + s2));
                __m256i r6 = _mm256_loadu_si256((const __m256i *)(p + s3));
                __m256i r7 = _mm256_loadu_si256((const __m256i *)(p + s4));
                __m256i l01 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r0, r1), f01);
                __m256i h01 = _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r0, r1), f01);
                __m256i l23 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r2, r3), f23);
                __m256i h23 = _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r2, r3), f23);
                __m256i l45 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r4, r5), f45);
                __m256i h45 = _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r4, r5), f45);
                __m256i l67 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r6, r7), f67);
                __m256i h67 = _mm256_maddubs_epi16(_mm256_unpackhi_epi8(r6, r7), f67);
                __m256i l0167 = _mm256_add_epi16(l01, l67);
                __m256i h0167 = _mm256_add_epi16(h01, h67);
                __m256i l0 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(l23, l45), one16), _mm256_srai_epi32(_mm256_unpacklo_epi16(l0167, l0167), 16));
                __m256i l1 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(l23, l45), one16), _mm256_srai_epi32(_mm256_unpackhi_epi16(l0167, l0167), 16));
                __m256i h0 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(h23, h45), one16), _mm256_srai_epi32(_mm256_unpacklo_epi16(h0167, h0167), 16));
                __m256i h1 = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(h23, h45), one16), _mm256_srai_epi32(_mm256_unpackhi_epi16(h0167, h0167), 16));
                l0 = _mm256_srai_epi32(_mm256_add_epi32(l0, rnd), 7);
                l1 = _mm256_srai_epi32(_mm256_add_epi32(l1, rnd), 7);
                h0 = _mm256_srai_epi32(_mm256_add_epi32(h0, rnd), 7);
                h1 = _mm256_srai_epi32(_mm256_add_epi32(h1, rnd), 7);
                __m256i res = _mm256_packus_epi16(_mm256_packs_epi32(l0, l1), _mm256_packs_epi32(h0, h1));
                if (avg) res = _mm256_avg_epu8(_mm256_loadu_si256((const __m256i *)(d + x)), res);
                _mm256_storeu_si256((__m256i *)(d + x), res);
            }
        }
        return;
    }

    if (w >= 16) {
        __m128i r0 = _mm_loadu_si128((const __m128i *)(src - s3));
        __m128i r1 = _mm_loadu_si128((const __m128i *)(src - s2));
        __m128i r2 = _mm_loadu_si128((const __m128i *)(src - sstride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)src);
        __m128i r4 = _mm_loadu_si128((const __m128i *)(src + sstride));
        __m128i r5 = _mm_loadu_si128((const __m128i *)(src + s2));
        __m128i r6 = _mm_loadu_si128((const __m128i *)(src + s3));
        for (int64_t y = 0; y < h; y++) {
            uint8_t *d = dst + y * dstride;
            __m128i r7 = _mm_loadu_si128((const __m128i *)(src + y * sstride + s4));
            __m256i s01 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(r0, r1), _mm_unpacklo_epi8(r0, r1)), f01);
            __m256i s23 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(r2, r3), _mm_unpacklo_epi8(r2, r3)), f23);
            __m256i s45 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(r4, r5), _mm_unpacklo_epi8(r4, r5)), f45);
            __m256i s67 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(r6, r7), _mm_unpacklo_epi8(r6, r7)), f67);
            __m256i s0167 = _mm256_add_epi16(s01, s67);
            __m256i lo = _mm256_add_epi32(
                _mm256_madd_epi16(_mm256_unpacklo_epi16(s23, s45), one16),
                _mm256_srai_epi32(_mm256_unpacklo_epi16(s0167, s0167), 16));
            __m256i hi = _mm256_add_epi32(
                _mm256_madd_epi16(_mm256_unpackhi_epi16(s23, s45), one16),
                _mm256_srai_epi32(_mm256_unpackhi_epi16(s0167, s0167), 16));
            lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
            hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            __m128i res = _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1));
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
        for (int64_t y = 0; y < h; y++) {
            uint8_t *d = dst + y * dstride;
            __m128i r7 = _mm_loadl_epi64((const __m128i *)(src + y * sstride + s4));
            __m128i s01 = _mm_maddubs_epi16(_mm_unpacklo_epi8(r0, r1), f01_128);
            __m128i s23 = _mm_maddubs_epi16(_mm_unpacklo_epi8(r2, r3), f23_128);
            __m128i s45 = _mm_maddubs_epi16(_mm_unpacklo_epi8(r4, r5), f45_128);
            __m128i s67 = _mm_maddubs_epi16(_mm_unpacklo_epi8(r6, r7), f67_128);
            __m256i sum = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_cvtepi16_epi32(s01), _mm256_cvtepi16_epi32(s23)),
                _mm256_add_epi32(_mm256_cvtepi16_epi32(s45), _mm256_cvtepi16_epi32(s67)));
            sum = _mm256_srai_epi32(_mm256_add_epi32(sum, rnd), 7);
            __m256i p16 = _mm256_permute4x64_epi64(_mm256_packs_epi32(sum, sum), 0xD8);
            __m128i res = _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_castsi256_si128(p16));
            if (avg) res = _mm_avg_epu8(_mm_loadl_epi64((const __m128i *)d), res);
            _mm_storel_epi64((__m128i *)d, res);
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        return;
    }

    const __m128i rnd_128 = _mm256_castsi256_si128(rnd);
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
        __m128i s01 = _mm_maddubs_epi16(_mm_unpacklo_epi8(r0, r1), f01_128);
        __m128i s23 = _mm_maddubs_epi16(_mm_unpacklo_epi8(r2, r3), f23_128);
        __m128i s45 = _mm_maddubs_epi16(_mm_unpacklo_epi8(r4, r5), f45_128);
        __m128i s67 = _mm_maddubs_epi16(_mm_unpacklo_epi8(r6, r7), f67_128);
        __m128i sum = _mm_add_epi32(
            _mm_add_epi32(_mm_cvtepi16_epi32(s01), _mm_cvtepi16_epi32(s23)),
            _mm_add_epi32(_mm_cvtepi16_epi32(s45), _mm_cvtepi16_epi32(s67)));
        sum = _mm_srai_epi32(_mm_add_epi32(sum, rnd_128), 7);
        __m128i p16 = _mm_packs_epi32(sum, sum);
        __m128i res = _mm_packus_epi16(p16, p16);
        if (avg) res = _mm_avg_epu8(_mm_cvtsi32_si128((int)ktv_load_u32_unaligned(d)), res);
        ktv_store_u32_unaligned(d, (uint32_t)_mm_cvtsi128_si32(res));
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
    }
}

#endif

static void ktv_vp9_predict_unscaled_u8_raw(
    const uint8_t *ref_ptr, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    uint8_t *dst_ptr, int64_t dst_stride, int64_t px0, int64_t py0,
    int32_t flt, int32_t subpel_x, int32_t subpel_y, int64_t w, int64_t h, int32_t avg, int32_t use_avx2) {
    (void)use_avx2;
    uint8_t emul[72 * 72];
    const uint8_t *src_ptr = NULL;
    int64_t sstride = 0;

    if (px0 < 3 || py0 < 3 || w + 4 >= ref_w - px0 || h + 4 >= ref_h - py0) {
        const int64_t ew = w + 7;
        const int64_t eh = h + 7;
        for (int64_t r = 0; r < eh; r++) {
            int64_t cy = ktv_clamp_coord_add(py0, r - 3, ref_h);
            const uint8_t *rrow = ref_ptr + cy * ref_stride;
            uint8_t *erow = emul + r * 72;
            for (int64_t c = 0; c < ew; c++) {
                erow[c] = rrow[ktv_clamp_coord_add(px0, c - 3, ref_w)];
            }
        }
        src_ptr = emul + 3 * 72 + 3;
        sstride = 72;
    } else {
        src_ptr = ref_ptr + py0 * ref_stride + px0;
        sstride = ref_stride;
    }

    const int32_t aligned_w = (w == 4 || w == 8 || w == 16 || w == 32 || w == 64);
    (void)aligned_w;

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

    uint8_t tmp[72 * 64];
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if (use_avx2 && aligned_w) {
        ktv_vp9_convolve_h_u8_avx2(src_ptr - 3 * sstride, sstride, tmp, 64, w, h + 7, fx, 0);
        ktv_vp9_convolve_v_u8_avx2(tmp + 3 * 64, 64, dst_ptr, dst_stride, w, h, fy, avg);
        return;
    }
#endif
    ktv_vp9_convolve_h_u8_scalar(src_ptr - 3 * sstride, sstride, tmp, 64, w, h + 7, fx, 0);
    ktv_vp9_convolve_v_u8_scalar(tmp + 3 * 64, 64, dst_ptr, dst_stride, w, h, fy, avg);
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
    const __m256i one16 = _mm256_set1_epi16(1);
    const __m256i rnd = _mm256_set1_epi32(64);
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
        __m256i s01 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(p0, p1), f01);
        __m256i s23 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(p2, p3), f23);
        __m256i s45 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(p4, p5), f45);
        __m256i s67 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(p6, p7), f67);
        __m256i s0167 = _mm256_add_epi16(s01, s67);
        __m256i lo = _mm256_add_epi32(
            _mm256_madd_epi16(_mm256_unpacklo_epi16(s23, s45), one16),
            _mm256_srai_epi32(_mm256_unpacklo_epi16(s0167, s0167), 16));
        __m256i hi = _mm256_add_epi32(
            _mm256_madd_epi16(_mm256_unpackhi_epi16(s23, s45), one16),
            _mm256_srai_epi32(_mm256_unpackhi_epi16(s0167, s0167), 16));
        lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
        hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
        __m256i res = _mm256_packus_epi16(_mm256_packs_epi32(lo, hi), _mm256_setzero_si256());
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
    const __m256i one16 = _mm256_set1_epi16(1);
    const __m256i rnd = _mm256_set1_epi32(64);
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride, s4 = 4 * sstride;
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *pu = su + y * sstride, *pv = sv + y * sstride;
        __m256i r0 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(pv - s3)), _mm_loadl_epi64((const __m128i *)(pu - s3)));
        __m256i r1 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(pv - s2)), _mm_loadl_epi64((const __m128i *)(pu - s2)));
        __m256i r2 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(pv - sstride)), _mm_loadl_epi64((const __m128i *)(pu - sstride)));
        __m256i r3 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(pv)), _mm_loadl_epi64((const __m128i *)(pu)));
        __m256i r4 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(pv + sstride)), _mm_loadl_epi64((const __m128i *)(pu + sstride)));
        __m256i r5 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(pv + s2)), _mm_loadl_epi64((const __m128i *)(pu + s2)));
        __m256i r6 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(pv + s3)), _mm_loadl_epi64((const __m128i *)(pu + s3)));
        __m256i r7 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(pv + s4)), _mm_loadl_epi64((const __m128i *)(pu + s4)));
        __m256i s01 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r0, r1), f01);
        __m256i s23 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r2, r3), f23);
        __m256i s45 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r4, r5), f45);
        __m256i s67 = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r6, r7), f67);
        __m256i s0167 = _mm256_add_epi16(s01, s67);
        __m256i lo = _mm256_add_epi32(
            _mm256_madd_epi16(_mm256_unpacklo_epi16(s23, s45), one16),
            _mm256_srai_epi32(_mm256_unpacklo_epi16(s0167, s0167), 16));
        __m256i hi = _mm256_add_epi32(
            _mm256_madd_epi16(_mm256_unpackhi_epi16(s23, s45), one16),
            _mm256_srai_epi32(_mm256_unpackhi_epi16(s0167, s0167), 16));
        lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
        hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
        __m256i res = _mm256_packus_epi16(_mm256_packs_epi32(lo, hi), _mm256_setzero_si256());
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
static void ktv_vp9_predict_uv_u8_avx2(
    const uint8_t *ru, const uint8_t *rv, int64_t rstride, int64_t rw, int64_t rh,
    uint8_t *du, uint8_t *dv, int64_t dstride, int64_t px0, int64_t py0,
    int32_t flt, int32_t sx, int32_t sy, int64_t w, int64_t h, int32_t avg) {
    if (w == 8 && px0 >= 3 && py0 >= 3 && w + 4 < rw - px0 && h + 4 < rh - py0) {
        const uint8_t *su = ru + py0 * rstride + px0;
        const uint8_t *sv = rv + py0 * rstride + px0;
        if (sx == 0 && sy == 0) {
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
            return;
        }
        const int16_t *fx = KTV_VP9_SUBPEL_FILTERS[flt & 3][sx & 15];
        const int16_t *fy = KTV_VP9_SUBPEL_FILTERS[flt & 3][sy & 15];
        if (sy == 0) { ktv_vp9_convolve_h_uv8_u8_avx2(su, sv, rstride, du, dv, dstride, h, fx, avg); return; }
        if (sx == 0) { ktv_vp9_convolve_v_uv8_u8_avx2(su, sv, rstride, du, dv, dstride, h, fy, avg); return; }
        uint8_t tmp_u[72 * 8], tmp_v[72 * 8];
        ktv_vp9_convolve_h_uv8_u8_avx2(su - 3 * rstride, sv - 3 * rstride, rstride, tmp_u, tmp_v, 8, h + 7, fx, 0);
        ktv_vp9_convolve_v_uv8_u8_avx2(tmp_u + 3 * 8, tmp_v + 3 * 8, 8, du, dv, dstride, h, fy, avg);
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
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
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
        if ((bs == 8 || bs == 16 || bs == 32) && ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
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
static void ktv_vp9_idct16x16_u8_avx2(uint8_t *plane, int64_t stride, const int32_t *inp, int64_t active_rows) {
    __m256i col0[16], col1[16];
    const __m256i zero = _mm256_setzero_si256();
    if (active_rows <= 4) {
        __m256i l8[8], r8[8], raw4[4], s1[16];
        for (int r = 0; r < 4; r++) l8[r] = _mm256_loadu_si256((const __m256i *)(inp + r * 16));
        for (int r = 4; r < 8; r++) l8[r] = zero;
        ktv_vp9_transpose_8x8_i32(l8);
        for (int k = 0; k < 4; k++) raw4[k] = l8[k];
        ktv_vp9_idct16_core_4active_avx2(raw4, s1, 8);
        for (int k = 0; k < 8; k++) { l8[k] = s1[k]; r8[k] = s1[8 + k]; }
        ktv_vp9_transpose_8x8_i32(l8);
        ktv_vp9_transpose_8x8_i32(r8);
        __m256i out_a[16], out_b[16];
        ktv_vp9_idct16_core_4active_avx2(l8, out_a, 8);
        ktv_vp9_store_add_8cols_u8_avx2(plane, stride, 16, out_a, 6);
        ktv_vp9_idct16_core_4active_avx2(r8, out_b, 8);
        ktv_vp9_store_add_8cols_u8_avx2(plane + 8, stride, 16, out_b, 6);
        return;
    }
    for (int k = 0; k < 16; k++) { col0[k] = zero; col1[k] = zero; }
    int bands = (active_rows <= 8) ? 1 : 2;
    for (int b = 0; b < bands; b++) {
        __m256i l8[8], r8[8], raw[16], s1[16], s2[16];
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
        ktv_vp9_idct16_core_8cols_avx2(s1, s2, 8);
        for (int k = 0; k < 8; k++) { l8[k] = s1[k]; r8[k] = s1[8 + k]; }
        ktv_vp9_transpose_8x8_i32(l8);
        ktv_vp9_transpose_8x8_i32(r8);
        for (int k = 0; k < 8; k++) { col0[b * 8 + k] = l8[k]; col1[b * 8 + k] = r8[k]; }
    }
    __m256i s1a[16], s2a[16], s1b[16], s2b[16];
    ktv_vp9_idct16_perm_clamp_8cols_avx2(s1a, col0, 8);
    ktv_vp9_idct16_core_8cols_avx2(s1a, s2a, 8);
    ktv_vp9_store_add_8cols_u8_avx2(plane, stride, 16, s1a, 6);
    ktv_vp9_idct16_perm_clamp_8cols_avx2(s1b, col1, 8);
    ktv_vp9_idct16_core_8cols_avx2(s1b, s2b, 8);
    ktv_vp9_store_add_8cols_u8_avx2(plane + 8, stride, 16, s1b, 6);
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
        ktv_vp9_idct32_8cols_avx2(raw, res, 8);
        for (int q = 0; q < 4; q++) {
            __m256i blk[8];
            for (int k = 0; k < 8; k++) blk[k] = res[q * 8 + k];
            ktv_vp9_transpose_8x8_i32(blk);
            for (int k = 0; k < 8; k++) cols[q][b * 8 + k] = blk[k];
        }
    }
    for (int q = 0; q < 4; q++) {
        __m256i res[32];
        ktv_vp9_idct32_8cols_avx2(cols[q], res, 8);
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
    int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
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
    if (use_avx2 && tx_type == 0) {
        if (tx_size == 0) { ktv_vp9_idct4x4_u8_avx2(dst, stride, inp.data); return; }
        if (tx_size == 1) { ktv_vp9_idct8x8_u8_avx2(dst, stride, inp.data, active_rows); return; }
        if (tx_size == 2) { ktv_vp9_idct16x16_u8_avx2(dst, stride, inp.data, active_rows); return; }
        if (tx_size == 3) { ktv_vp9_idct32x32_u8_avx2(dst, stride, inp.data, active_rows); return; }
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
static int ktv_vp9_lf_filter_u8_128(
    __m128i p[8], __m128i q[8], int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr, int32_t lanes_16) {
    if ((uint32_t)lim >= 255u || (uint32_t)mblim >= 255u || (uint32_t)hev_thr >= 255u) {
        __m256i pw[8], qw[8];
        for (int i = 0; i < 8; i++) {
            pw[i] = _mm256_cvtepu8_epi16(p[i]);
            qw[i] = _mm256_cvtepu8_epi16(q[i]);
        }
        if (!ktv_vp9_lf_filter_16_vec(pw, qw, taps, mblim, lim, hev_thr, 8)) return 0;
        for (int i = 0; i < 8; i++) {
            __m128i lo = _mm256_castsi256_si128(pw[i]), hi = _mm256_extracti128_si256(pw[i], 1);
            p[i] = _mm_packus_epi16(lo, hi);
            lo = _mm256_castsi256_si128(qw[i]); hi = _mm256_extracti128_si256(qw[i], 1);
            q[i] = _mm_packus_epi16(lo, hi);
        }
        return 1;
    }

    const __m128i zero = _mm_setzero_si128();
    const __m128i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m128i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];

    __m128i flat_d = _mm_max_epu8(ktv_vp8_absdiff_u8_128(p3, p2), ktv_vp8_absdiff_u8_128(p2, p1));
    flat_d = _mm_max_epu8(flat_d, ktv_vp8_absdiff_u8_128(p1, p0));
    flat_d = _mm_max_epu8(flat_d, ktv_vp8_absdiff_u8_128(q3, q2));
    flat_d = _mm_max_epu8(flat_d, ktv_vp8_absdiff_u8_128(q2, q1));
    flat_d = _mm_max_epu8(flat_d, ktv_vp8_absdiff_u8_128(q1, q0));
    __m128i ok_lim = _mm_cmpeq_epi8(_mm_subs_epu8(flat_d, _mm_set1_epi8((char)(uint8_t)lim)), zero);

    __m128i d0 = ktv_vp8_absdiff_u8_128(p0, q0);
    __m128i d1h = _mm_and_si128(_mm_srli_epi16(ktv_vp8_absdiff_u8_128(p1, q1), 1), _mm_set1_epi8(0x7f));
    __m128i edge_d = _mm_adds_epu8(_mm_adds_epu8(d0, d0), d1h);
    __m128i ok_mb = _mm_cmpeq_epi8(_mm_subs_epu8(edge_d, _mm_set1_epi8((char)(uint8_t)mblim)), zero);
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
    __m128i np[8], nq[8];
    for (int i = 0; i < 8; i++) { np[i] = p[i]; nq[i] = q[i]; }

    if (!_mm_testz_si128(mask4, mask4)) {
        const __m128i sign80 = _mm_set1_epi8((char)0x80);
        __m128i ps1 = _mm_xor_si128(p1, sign80), ps0 = _mm_xor_si128(p0, sign80);
        __m128i qs0 = _mm_xor_si128(q0, sign80), qs1 = _mm_xor_si128(q1, sign80);
        __m128i hev_d = _mm_max_epu8(ktv_vp8_absdiff_u8_128(p1, p0), ktv_vp8_absdiff_u8_128(q1, q0));
        __m128i hev = _mm_xor_si128(_mm_cmpeq_epi8(_mm_subs_epu8(hev_d, _mm_set1_epi8((char)(uint8_t)hev_thr)), zero), _mm_set1_epi8(-1));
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
        np[7] = _mm_blendv_epi8(np[7], o_p0, mask4);
        nq[0] = _mm_blendv_epi8(nq[0], o_q0, mask4);
        np[6] = _mm_blendv_epi8(np[6], o_p1, outer_m);
        nq[1] = _mm_blendv_epi8(nq[1], o_q1, outer_m);
    }

    if (!_mm_testz_si128(f4_mask, f4_mask)) {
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
            ktv_vp9_lf_f16_only_16_avx2(p, q, f5_mask, np, nq);
        }
    }

    for (int i = 0; i < 8; i++) { p[i] = np[i]; q[i] = nq[i]; }
    return 1;
}

KTV_TARGET_AVX2
static int ktv_vp9_lf_filter_u8_256(
    __m256i p[8], __m256i q[8], int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr) {
    if ((uint32_t)lim >= 255u || (uint32_t)mblim >= 255u || (uint32_t)hev_thr >= 255u) {
        __m128i plo[8], qlo[8], phi[8], qhi[8];
        for (int i = 0; i < 8; i++) {
            plo[i] = _mm256_castsi256_si128(p[i]);
            qlo[i] = _mm256_castsi256_si128(q[i]);
            phi[i] = _mm256_extracti128_si256(p[i], 1);
            qhi[i] = _mm256_extracti128_si256(q[i], 1);
        }
        int r0 = ktv_vp9_lf_filter_u8_128(plo, qlo, taps, mblim, lim, hev_thr, 1);
        int r1 = ktv_vp9_lf_filter_u8_128(phi, qhi, taps, mblim, lim, hev_thr, 1);
        if (!r0 && !r1) return 0;
        for (int i = 0; i < 8; i++) {
            p[i] = _mm256_inserti128_si256(_mm256_castsi128_si256(plo[i]), phi[i], 1);
            q[i] = _mm256_inserti128_si256(_mm256_castsi128_si256(qlo[i]), qhi[i], 1);
        }
        return 1;
    }

    const __m256i zero = _mm256_setzero_si256();
    const __m256i p3 = p[4], p2 = p[5], p1 = p[6], p0 = p[7];
    const __m256i q0 = q[0], q1 = q[1], q2 = q[2], q3 = q[3];

    __m256i flat_d = _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p3, p2), ktv_vp9_absdiff_u8_256(p2, p1));
    flat_d = _mm256_max_epu8(flat_d, ktv_vp9_absdiff_u8_256(p1, p0));
    flat_d = _mm256_max_epu8(flat_d, ktv_vp9_absdiff_u8_256(q3, q2));
    flat_d = _mm256_max_epu8(flat_d, ktv_vp9_absdiff_u8_256(q2, q1));
    flat_d = _mm256_max_epu8(flat_d, ktv_vp9_absdiff_u8_256(q1, q0));
    __m256i ok_lim = _mm256_cmpeq_epi8(_mm256_subs_epu8(flat_d, _mm256_set1_epi8((char)(uint8_t)lim)), zero);

    __m256i d0 = ktv_vp9_absdiff_u8_256(p0, q0);
    __m256i d1h = _mm256_and_si256(_mm256_srli_epi16(ktv_vp9_absdiff_u8_256(p1, q1), 1), _mm256_set1_epi8(0x7f));
    __m256i edge_d = _mm256_adds_epu8(_mm256_adds_epu8(d0, d0), d1h);
    __m256i ok_mb = _mm256_cmpeq_epi8(_mm256_subs_epu8(edge_d, _mm256_set1_epi8((char)(uint8_t)mblim)), zero);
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
    __m256i np[8], nq[8];
    for (int i = 0; i < 8; i++) { np[i] = p[i]; nq[i] = q[i]; }

    if (!_mm256_testz_si256(mask4, mask4)) {
        const __m256i sign80 = _mm256_set1_epi8((char)0x80);
        __m256i ps1 = _mm256_xor_si256(p1, sign80), ps0 = _mm256_xor_si256(p0, sign80);
        __m256i qs0 = _mm256_xor_si256(q0, sign80), qs1 = _mm256_xor_si256(q1, sign80);
        __m256i hev_d = _mm256_max_epu8(ktv_vp9_absdiff_u8_256(p1, p0), ktv_vp9_absdiff_u8_256(q1, q0));
        __m256i hev = _mm256_xor_si256(_mm256_cmpeq_epi8(_mm256_subs_epu8(hev_d, _mm256_set1_epi8((char)(uint8_t)hev_thr)), zero), _mm256_set1_epi8(-1));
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
        np[7] = _mm256_blendv_epi8(np[7], o_p0, mask4);
        nq[0] = _mm256_blendv_epi8(nq[0], o_q0, mask4);
        np[6] = _mm256_blendv_epi8(np[6], o_p1, outer_m);
        nq[1] = _mm256_blendv_epi8(nq[1], o_q1, outer_m);
    }

    if (!_mm256_testz_si256(f4_mask, f4_mask)) {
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
    }

    for (int i = 0; i < 8; i++) { p[i] = np[i]; q[i] = nq[i]; }
    return 1;
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge32_u8_avx2(
    uint8_t *buf, int64_t off, int64_t step,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr) {
    __m256i p[8], q[8];
    uint8_t *ptr = buf + off;
    if (taps == 16) {
        for (int i = 0; i < 8; i++) {
            p[i] = _mm256_loadu_si256((const __m256i *)(ptr + (i - 8) * step));
            q[i] = _mm256_loadu_si256((const __m256i *)(ptr + i * step));
        }
        if (!ktv_vp9_lf_filter_u8_256(p, q, 16, mblim, lim, hev_thr)) return;
        for (int i = 1; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
        for (int i = 0; i < 7; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
    } else {
        for (int i = 0; i < 4; i++) p[i] = q[i + 4] = _mm256_setzero_si256();
        for (int i = 4; i < 8; i++) p[i] = _mm256_loadu_si256((const __m256i *)(ptr + (i - 8) * step));
        for (int i = 0; i < 4; i++) q[i] = _mm256_loadu_si256((const __m256i *)(ptr + i * step));
        if (!ktv_vp9_lf_filter_u8_256(p, q, taps, mblim, lim, hev_thr)) return;
        for (int i = 5; i < 8; i++) _mm256_storeu_si256((__m256i *)(ptr + (i - 8) * step), p[i]);
        for (int i = 0; i < 3; i++) _mm256_storeu_si256((__m256i *)(ptr + i * step), q[i]);
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge16_u8_avx2(
    uint8_t *buf, int64_t off, int64_t step,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr) {
    __m128i p[8], q[8];
    uint8_t *ptr = buf + off;
    if (taps == 16) {
        for (int i = 0; i < 8; i++) {
            p[i] = _mm_loadu_si128((const __m128i *)(ptr + (i - 8) * step));
            q[i] = _mm_loadu_si128((const __m128i *)(ptr + i * step));
        }
        if (!ktv_vp9_lf_filter_u8_128(p, q, 16, mblim, lim, hev_thr, 1)) return;
        for (int i = 1; i < 8; i++) _mm_storeu_si128((__m128i *)(ptr + (i - 8) * step), p[i]);
        for (int i = 0; i < 7; i++) _mm_storeu_si128((__m128i *)(ptr + i * step), q[i]);
    } else {
        for (int i = 0; i < 4; i++) p[i] = q[i + 4] = _mm_setzero_si128();
        for (int i = 4; i < 8; i++) p[i] = _mm_loadu_si128((const __m128i *)(ptr + (i - 8) * step));
        for (int i = 0; i < 4; i++) q[i] = _mm_loadu_si128((const __m128i *)(ptr + i * step));
        if (!ktv_vp9_lf_filter_u8_128(p, q, taps, mblim, lim, hev_thr, 1)) return;
        for (int i = 5; i < 8; i++) _mm_storeu_si128((__m128i *)(ptr + (i - 8) * step), p[i]);
        for (int i = 0; i < 3; i++) _mm_storeu_si128((__m128i *)(ptr + i * step), q[i]);
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge_u8_avx2(
    uint8_t *buf, int64_t off, int64_t step, int64_t adv,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr) {
    __m128i p[8], q[8];
    uint8_t *ptr = buf + off;
    if (adv == 1) {
        if (taps == 16) {
            for (int i = 0; i < 8; i++) {
                p[i] = _mm_loadl_epi64((const __m128i *)(ptr + (i - 8) * step));
                q[i] = _mm_loadl_epi64((const __m128i *)(ptr + i * step));
            }
            if (!ktv_vp9_lf_filter_u8_128(p, q, 16, mblim, lim, hev_thr, 0)) return;
            for (int i = 1; i < 8; i++) _mm_storel_epi64((__m128i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 7; i++) _mm_storel_epi64((__m128i *)(ptr + i * step), q[i]);
        } else {
            for (int i = 0; i < 4; i++) p[i] = q[i + 4] = _mm_setzero_si128();
            for (int i = 4; i < 8; i++) p[i] = _mm_loadl_epi64((const __m128i *)(ptr + (i - 8) * step));
            for (int i = 0; i < 4; i++) q[i] = _mm_loadl_epi64((const __m128i *)(ptr + i * step));
            if (!ktv_vp9_lf_filter_u8_128(p, q, taps, mblim, lim, hev_thr, 0)) return;
            for (int i = 5; i < 8; i++) _mm_storel_epi64((__m128i *)(ptr + (i - 8) * step), p[i]);
            for (int i = 0; i < 3; i++) _mm_storel_epi64((__m128i *)(ptr + i * step), q[i]);
        }
        return;
    }

    if (taps == 16) {
        __m128i pr[8], qr[8];
        for (int r = 0; r < 8; r++) {
            __m128i row = _mm_loadu_si128((const __m128i *)(ptr + r * adv - 8));
            pr[r] = row;
            qr[r] = _mm_srli_si128(row, 8);
        }
        ktv_transpose_8x8_u8(pr, p);
        ktv_transpose_8x8_u8(qr, q);
        if (!ktv_vp9_lf_filter_u8_128(p, q, 16, mblim, lim, hev_thr, 0)) return;
        ktv_transpose_8x8_u8(p, pr);
        ktv_transpose_8x8_u8(q, qr);
        for (int r = 0; r < 8; r++) {
            _mm_storeu_si128((__m128i *)(ptr + r * adv - 8), _mm_unpacklo_epi64(pr[r], qr[r]));
        }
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
        if (!ktv_vp9_lf_filter_u8_128(p, q, taps, mblim, lim, hev_thr, 0)) return;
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
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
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
    const uint64_t *lf_masks;
    int64_t lf_masks_len;
    volatile int32_t lf_next_row;
    volatile int32_t lf_done[256];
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
    volatile int32_t fused_bar_count;
    volatile int32_t fused_waiters;
#if defined(_WIN32)
    SRWLOCK fused_lock;
    CONDITION_VARIABLE fused_cv;
#endif
} ktv_vp9_mt_ctx;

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
            g_vp9_mt_ctxs[i].in_use = 1;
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
    memset(&g_vp9_mt_ctxs[id], 0, sizeof(ktv_vp9_mt_ctx));
    ktv_vp9_mt_spin_unlock();
}

void ktv_vp9_mt_begin_frame(
    int64_t id,
    ktv_u16_rw pool_y, ktv_u16_rw pool_u, ktv_u16_rw pool_v,
    int64_t y_slot_cap, int64_t uv_slot_cap, int64_t cur_slot,
    ktv_i32_ro y_strides, ktv_i32_ro uv_strides) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !g_vp9_mt_ctxs[id].in_use) return;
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
    if (!c->in_use) return;
    const uint16_t *rbase = (plane == 0) ? c->pool_y : ((plane == 1) ? c->pool_u : c->pool_v);
    int64_t rlen = (plane == 0) ? c->pool_y_len : ((plane == 1) ? c->pool_u_len : c->pool_v_len);
    int64_t rcap = (plane == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t rstride = (plane == 0) ? c->slot_y_stride[ref_slot] : c->slot_uv_stride[ref_slot];
    int64_t ro = 0;
    if (!rbase || rcap <= 0 || !ktv_mul_i64_ok(ref_slot, rcap, &ro)) return;
    if (!ktv_span_bounds_ok(rlen, ro, rcap) || !ktv_plane_bounds_ok(rcap, 0, rstride, ref_w, ref_h)) return;
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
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
    if (!c->in_use || c->cur_slot < 0 || c->cur_slot >= 10) return;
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
            int32_t li = lfl[c] & 63;
            int64_t uoff = 0;
            if (taps != 0 && ktv_add_i64_ok(off, (int64_t)c * 8, &uoff)) {
                int64_t half = (taps == 16) ? 8 : 4;
                int64_t back = 0, st = 0, tail = 0, max_idx = 0;
                if (c + 1 < n_units && ktv_vp9_unit_taps(m16, m8, m4, c + 1) == taps && (lfl[c + 1] & 63) == li &&
                    ktv_mul_i64_ok(half, step, &back) && uoff >= back &&
                    ktv_mul_i64_ok(half - 1, step, &st) && ktv_add_i64_ok(15, st, &tail) &&
                    ktv_add_i64_ok(uoff, tail, &max_idx) && max_idx < len) {
                    ktv_vp9_lf_edge16_u16_avx2(buf, uoff, step, taps, ctx->lf_mblim[li] * scale, ctx->lf_lim[li] * scale, ctx->lf_hev[li] * scale, bd);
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
                int32_t li = lfl[c] & 63;
                int64_t uoff = 0, step4 = 0, o4 = 0, back = 0, st = 0, tail = 0, max_idx = 0;
                if (ktv_add_i64_ok(off, (int64_t)c * 8, &uoff) && ktv_mul_i64_ok(4, step, &step4) && ktv_add_i64_ok(uoff, step4, &o4)) {
                    if (c + 1 < n_units && (rem_i & (1u << (c + 1))) && (lfl[c + 1] & 63) == li &&
                        ktv_mul_i64_ok(4, step, &back) && o4 >= back &&
                        ktv_mul_i64_ok(3, step, &st) && ktv_add_i64_ok(15, st, &tail) &&
                        ktv_add_i64_ok(o4, tail, &max_idx) && max_idx < len) {
                        ktv_vp9_lf_edge16_u16_avx2(buf, o4, step, 4, ctx->lf_mblim[li] * scale, ctx->lf_lim[li] * scale, ctx->lf_hev[li] * scale, bd);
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
                        int32_t li = lfl[r * 8 + c] & 63;
                        int64_t uoff = ro + (int64_t)c * 8;
                        if ((lfl[(r + 1) * 8 + c] & 63) != li || t0 != t1 || int0 != int1) {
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
                            ktv_vp9_lf_edge16_vert_u16_avx2(dst, uoff, stride, t0, ctx->lf_mblim[li] * scale, ctx->lf_lim[li] * scale, ctx->lf_hev[li] * scale, bd);
                            a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; b16 &= ~bit; b8 &= ~bit; b4 &= ~bit;
                        }
                        if (int0) {
                            if (uoff + 4 < 4 || !ktv_add_i64_ok(s15, 7, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u16_avx2(dst, uoff + 4, stride, 4, ctx->lf_mblim[li] * scale, ctx->lf_lim[li] * scale, ctx->lf_hev[li] * scale, bd);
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

    int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    ktv_vp9_mt_ctx ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.lf_sb_rows = sb_rows;
    ctx.lf_sb_cols = sb_cols;
    ctx.lf_mi_rows = mi_rows;
    ctx.lf_ssx = ssx;
    ctx.lf_ssy = ssy;
    ctx.lf_bd = bd;
    memcpy(ctx.lf_lim, lim.data, 64 * sizeof(int32_t));
    memcpy(ctx.lf_mblim, mblim.data, 64 * sizeof(int32_t));
    memcpy(ctx.lf_hev, hev.data, 64 * sizeof(int32_t));
    const uint64_t *masks = (const uint64_t *)masks_u16.data;
    uint16_t *dy = py.data + yo, *du = pu.data + uvo, *dv = pv.data + uvo;

    for (int64_t r = 0; r < sb_rows; r++) {
        int64_t mi_row = r * 8;
        int64_t y_row_off = 0, uv_row_off = 0;
        if (!ktv_mul_i64_ok(mi_row << 3, ys, &y_row_off) ||
            !ktv_mul_i64_ok((mi_row << 3) >> ssy, uvs, &uv_row_off)) break;
        for (int64_t c = 0; c < sb_cols; c++) {
            const uint64_t *m = masks + (r * sb_cols + c) * 18;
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
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !g_vp9_mt_ctxs[id].in_use) return;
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
    ctx->lf_masks = (const uint64_t *)masks_u16.data;
    ctx->lf_masks_len = masks_u16.len / 4;
    for (int64_t r = 0; r < sb_rows; r++) ctx->lf_done[r] = 0;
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
            int32_t li = lfl[c] & 63;
            int64_t uoff = 0;
            if (taps != 0 && ktv_add_i64_ok(off, (int64_t)c * 8, &uoff)) {
                int64_t half = (taps == 16) ? 8 : 4;
                int64_t back = 0, st = 0, tail32 = 0, tail16 = 0, max32 = 0, max16 = 0;
                if (c + 3 < 8 &&
                    ktv_vp9_unit_taps(m16, m8, m4, c + 1) == taps && (lfl[c + 1] & 63) == li &&
                    ktv_vp9_unit_taps(m16, m8, m4, c + 2) == taps && (lfl[c + 2] & 63) == li &&
                    ktv_vp9_unit_taps(m16, m8, m4, c + 3) == taps && (lfl[c + 3] & 63) == li &&
                    ktv_mul_i64_ok(half, step, &back) && uoff >= back &&
                    ktv_mul_i64_ok(half - 1, step, &st) && ktv_add_i64_ok(31, st, &tail32) &&
                    ktv_add_i64_ok(uoff, tail32, &max32) && max32 < len) {
                    ktv_vp9_lf_edge32_u8_avx2(buf, uoff, step, taps, ctx->lf_mblim[li], ctx->lf_lim[li], ctx->lf_hev[li]);
                    c += 4;
                    continue;
                }
                if (c + 1 < 8 &&
                    ktv_vp9_unit_taps(m16, m8, m4, c + 1) == taps && (lfl[c + 1] & 63) == li &&
                    ktv_mul_i64_ok(half, step, &back) && uoff >= back &&
                    ktv_mul_i64_ok(half - 1, step, &st) && ktv_add_i64_ok(15, st, &tail16) &&
                    ktv_add_i64_ok(uoff, tail16, &max16) && max16 < len) {
                    ktv_vp9_lf_edge16_u8_avx2(buf, uoff, step, taps, ctx->lf_mblim[li], ctx->lf_lim[li], ctx->lf_hev[li]);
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
                int32_t li = lfl[c] & 63;
                int64_t uoff = 0, step4 = 0, o4 = 0, back = 0, st = 0, tail32 = 0, tail16 = 0, max32 = 0, max16 = 0;
                if (ktv_add_i64_ok(off, (int64_t)c * 8, &uoff) && ktv_mul_i64_ok(4, step, &step4) && ktv_add_i64_ok(uoff, step4, &o4)) {
                    if (c + 3 < 8 &&
                        (rem_i & (1u << (c + 1))) && (lfl[c + 1] & 63) == li &&
                        (rem_i & (1u << (c + 2))) && (lfl[c + 2] & 63) == li &&
                        (rem_i & (1u << (c + 3))) && (lfl[c + 3] & 63) == li &&
                        ktv_mul_i64_ok(4, step, &back) && o4 >= back &&
                        ktv_mul_i64_ok(3, step, &st) && ktv_add_i64_ok(31, st, &tail32) &&
                        ktv_add_i64_ok(o4, tail32, &max32) && max32 < len) {
                        ktv_vp9_lf_edge32_u8_avx2(buf, o4, step, 4, ctx->lf_mblim[li], ctx->lf_lim[li], ctx->lf_hev[li]);
                        c += 4;
                        continue;
                    }
                    if (c + 1 < 8 && (rem_i & (1u << (c + 1))) && (lfl[c + 1] & 63) == li &&
                        ktv_mul_i64_ok(4, step, &back) && o4 >= back &&
                        ktv_mul_i64_ok(3, step, &st) && ktv_add_i64_ok(15, st, &tail16) &&
                        ktv_add_i64_ok(o4, tail16, &max16) && max16 < len) {
                        ktv_vp9_lf_edge16_u8_avx2(buf, o4, step, 4, ctx->lf_mblim[li], ctx->lf_lim[li], ctx->lf_hev[li]);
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
static void ktv_vp9_lf_edge16_vert_u8_avx2(
    uint8_t *buf, int64_t off, int64_t stride,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr) {
    uint8_t *ptr = buf + off;
    __m128i p[8], q[8];
    if (taps == 16) {
        __m128i pr[16], qr[16];
        for (int r = 0; r < 16; r++) {
            __m128i row = _mm_loadu_si128((const __m128i *)(ptr + r * stride - 8));
            pr[r] = row;
            qr[r] = _mm_srli_si128(row, 8);
        }
        ktv_vp8_tr_16x8_to_8x16(pr, p);
        ktv_vp8_tr_16x8_to_8x16(qr, q);
        if (!ktv_vp9_lf_filter_u8_128(p, q, 16, mblim, lim, hev_thr, 1)) return;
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
        if (!ktv_vp9_lf_filter_u8_128(p, q, taps, mblim, lim, hev_thr, 1)) return;
        for (int i = 0; i < 4; i++) { cc[i] = p[4 + i]; cc[4 + i] = q[i]; }
        ktv_vp8_store_8x16_to_16x8(ptr - 4, stride, cc);
    }
}

KTV_TARGET_AVX2
static void ktv_vp9_lf_edge32_vert_u8_avx2(
    uint8_t *buf, int64_t off, int64_t stride,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr) {
    uint8_t *ptr = buf + off;
    __m256i p[8], q[8];
    if (taps == 16) {
        __m128i pr0[16], qr0[16], pr1[16], qr1[16];
        __m128i p0[8], q0[8], p1[8], q1[8];
        for (int r = 0; r < 16; r++) {
            __m128i row0 = _mm_loadu_si128((const __m128i *)(ptr + r * stride - 8));
            __m128i row1 = _mm_loadu_si128((const __m128i *)(ptr + (r + 16) * stride - 8));
            pr0[r] = row0; qr0[r] = _mm_srli_si128(row0, 8);
            pr1[r] = row1; qr1[r] = _mm_srli_si128(row1, 8);
        }
        ktv_vp8_tr_16x8_to_8x16(pr0, p0);
        ktv_vp8_tr_16x8_to_8x16(qr0, q0);
        ktv_vp8_tr_16x8_to_8x16(pr1, p1);
        ktv_vp8_tr_16x8_to_8x16(qr1, q1);
        for (int i = 0; i < 8; i++) {
            p[i] = _mm256_set_m128i(p1[i], p0[i]);
            q[i] = _mm256_set_m128i(q1[i], q0[i]);
        }
        if (!ktv_vp9_lf_filter_u8_256(p, q, 16, mblim, lim, hev_thr)) return;
        for (int i = 0; i < 8; i++) {
            p0[i] = _mm256_castsi256_si128(p[i]); p1[i] = _mm256_extracti128_si256(p[i], 1);
            q0[i] = _mm256_castsi256_si128(q[i]); q1[i] = _mm256_extracti128_si256(q[i], 1);
        }
        ktv_vp8_store_8x16_to_16x8(ptr - 8, stride, p0);
        ktv_vp8_store_8x16_to_16x8(ptr, stride, q0);
        ktv_vp8_store_8x16_to_16x8(ptr + 16 * stride - 8, stride, p1);
        ktv_vp8_store_8x16_to_16x8(ptr + 16 * stride, stride, q1);
    } else {
        __m128i rr0[16], rr1[16], cc0[8], cc1[8];
        for (int r = 0; r < 16; r++) {
            rr0[r] = _mm_loadl_epi64((const __m128i *)(ptr + r * stride - 4));
            rr1[r] = _mm_loadl_epi64((const __m128i *)(ptr + (r + 16) * stride - 4));
        }
        ktv_vp8_tr_16x8_to_8x16(rr0, cc0);
        ktv_vp8_tr_16x8_to_8x16(rr1, cc1);
        for (int i = 0; i < 4; i++) {
            p[i] = _mm256_setzero_si256();
            p[4 + i] = _mm256_set_m128i(cc1[i], cc0[i]);
            q[i] = _mm256_set_m128i(cc1[4 + i], cc0[4 + i]);
            q[4 + i] = _mm256_setzero_si256();
        }
        if (!ktv_vp9_lf_filter_u8_256(p, q, taps, mblim, lim, hev_thr)) return;
        for (int i = 0; i < 4; i++) {
            cc0[i] = _mm256_castsi256_si128(p[4 + i]); cc1[i] = _mm256_extracti128_si256(p[4 + i], 1);
            cc0[4 + i] = _mm256_castsi256_si128(q[i]); cc1[4 + i] = _mm256_extracti128_si256(q[i], 1);
        }
        ktv_vp8_store_8x16_to_16x8(ptr - 4, stride, cc0);
        ktv_vp8_store_8x16_to_16x8(ptr + 16 * stride - 4, stride, cc1);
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
                        if (t0 == t1 && t0 == t2 && t0 == t3 && int0 == int1 && int0 == int2 && int0 == int3 &&
                            l0 == l1 && l0 == l2 && l0 == l3) {
                            int ok = 1;
                            if (t0 != 0) {
                                int64_t half = (t0 == 16) ? 8 : 4, tail = 0, mx = 0;
                                if (uoff >= half && ktv_add_i64_ok(s31, half - 1, &tail) && ktv_add_i64_ok(uoff, tail, &mx) && mx < dst_len) {
                                    ktv_vp9_lf_edge32_vert_u8_avx2(dst, uoff, stride, t0, ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0]);
                                    for (int k = 0; k < 4; k++) { a16[k] &= ~bit; a8[k] &= ~bit; a4[k] &= ~bit; }
                                } else ok = 0;
                            }
                            if (ok && int0) {
                                int64_t tail = 0, mx = 0;
                                if (uoff + 4 >= 4 && ktv_add_i64_ok(s31, 7, &tail) && ktv_add_i64_ok(uoff, tail, &mx) && mx < dst_len) {
                                    ktv_vp9_lf_edge32_vert_u8_avx2(dst, uoff + 4, stride, 4, ctx->lf_mblim[l0], ctx->lf_lim[l0], ctx->lf_hev[l0]);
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
                            if (tk0 == tk1 && ik0 == ik1 && lk0 == lk1) {
                                int ok2 = 1;
                                if (tk0 != 0) {
                                    int64_t half = (tk0 == 16) ? 8 : 4, tail = 0, mx = 0;
                                    if (puoff >= half && ktv_add_i64_ok(s15, half - 1, &tail) && ktv_add_i64_ok(puoff, tail, &mx) && mx < dst_len) {
                                        ktv_vp9_lf_edge16_vert_u8_avx2(dst, puoff, stride, tk0, ctx->lf_mblim[lk0], ctx->lf_lim[lk0], ctx->lf_hev[lk0]);
                                        a16[k0] &= ~bit; a8[k0] &= ~bit; a4[k0] &= ~bit;
                                        a16[k1] &= ~bit; a8[k1] &= ~bit; a4[k1] &= ~bit;
                                    } else ok2 = 0;
                                }
                                if (ok2 && ik0) {
                                    int64_t tail = 0, mx = 0;
                                    if (puoff + 4 >= 4 && ktv_add_i64_ok(s15, 7, &tail) && ktv_add_i64_ok(puoff, tail, &mx) && mx < dst_len) {
                                        ktv_vp9_lf_edge16_vert_u8_avx2(dst, puoff + 4, stride, 4, ctx->lf_mblim[lk0], ctx->lf_lim[lk0], ctx->lf_hev[lk0]);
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
                        int32_t li = lfl[r * 8 + c] & 63;
                        int64_t uoff = ro + (int64_t)c * 8;
                        if ((lfl[(r + 1) * 8 + c] & 63) != li || t0 != t1 || int0 != int1) {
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
                            ktv_vp9_lf_edge16_vert_u8_avx2(dst, uoff, stride, t0, ctx->lf_mblim[li], ctx->lf_lim[li], ctx->lf_hev[li]);
                            a16 &= ~bit; a8 &= ~bit; a4 &= ~bit; b16 &= ~bit; b8 &= ~bit; b4 &= ~bit;
                        }
                        if (int0) {
                            if (uoff + 4 < 4 || !ktv_add_i64_ok(s15, 7, &tail) || !ktv_add_i64_ok(uoff, tail, &mx) || mx >= dst_len) break;
                            ktv_vp9_lf_edge16_vert_u8_avx2(dst, uoff + 4, stride, 4, ctx->lf_mblim[li], ctx->lf_lim[li], ctx->lf_hev[li]);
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
    const uint8_t *lfl_y = (const uint8_t *)(m + 10);
    uint8_t lfl_uv[16] = { 0 };
    int64_t rows = ctx->lf_mi_rows;
    for (int64_t ry = 0; ry < 4; ry++) {
        if (mi_row + ry * 2 >= rows) break;
        for (int64_t c = 0; c < 4; c++) lfl_uv[ry * 4 + c] = lfl_y[ry * 16 + c * 2];
    }
    uint32_t lm4 = (uint32_t)(m[7] & 0xffffu), lm8 = (uint32_t)((m[7] >> 16) & 0xffffu), lm16 = (uint32_t)((m[7] >> 32) & 0xffffu);
    uint32_t lmi = (uint32_t)(m[9] & 0xffffu);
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

    int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    ktv_vp9_mt_ctx ctx;
    memset(&ctx, 0, sizeof(ctx));
    ctx.lf_sb_rows = sb_rows;
    ctx.lf_sb_cols = sb_cols;
    ctx.lf_mi_rows = mi_rows;
    ctx.lf_ssx = ssx;
    ctx.lf_ssy = ssy;
    ctx.lf_bd = 8;
    memcpy(ctx.lf_lim, lim.data, 64 * sizeof(int32_t));
    memcpy(ctx.lf_mblim, mblim.data, 64 * sizeof(int32_t));
    memcpy(ctx.lf_hev, hev.data, 64 * sizeof(int32_t));
    const uint64_t *masks = (const uint64_t *)masks_u16.data;
    uint8_t *dy = py.data + yo, *du = pu.data + uvo, *dv = pv.data + uvo;

    for (int64_t r = 0; r < sb_rows; r++) {
        int64_t mi_row = r * 8;
        int64_t y_row_off = 0, uv_row_off = 0;
        if (!ktv_mul_i64_ok(mi_row << 3, ys, &y_row_off) ||
            !ktv_mul_i64_ok((mi_row << 3) >> ssy, uvs, &uv_row_off)) break;
        for (int64_t c = 0; c < sb_cols; c++) {
            const uint64_t *m = masks + (r * sb_cols + c) * 18;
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

void ktv_vp9_mt_lf_worker_run(int64_t id) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX) return;
    ktv_vp9_mt_ctx *ctx = &g_vp9_mt_ctxs[id];
    if (!ctx->in_use || ctx->cur_slot < 0 || ctx->cur_slot >= 10) return;
    const int64_t sb_rows = ctx->lf_sb_rows;
    const int64_t sb_cols = ctx->lf_sb_cols;
    if (sb_rows <= 0 || sb_rows > 256 || sb_cols <= 0 || ctx->lf_mi_rows <= 0) return;
    if (ctx->lf_bd < 8 || ctx->lf_bd > 16 || !ctx->lf_masks) return;
    if (ctx->lf_masks_len < sb_rows * sb_cols * 18) return;
    const int32_t use_u8 = (ctx->lf_bd == 8 && ctx->dst_y8 && ctx->dst_u8 && ctx->dst_v8);
    if (!use_u8 && (!ctx->dst_y || !ctx->dst_u || !ctx->dst_v)) return;
    const int64_t ys = ctx->slot_y_stride[ctx->cur_slot];
    const int64_t uvs = ctx->slot_uv_stride[ctx->cur_slot];
    if (ys <= 0 || uvs <= 0) return;
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);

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
                for (int32_t spin = 0; __atomic_load_n(&ctx->lf_done[r - 1], __ATOMIC_ACQUIRE) < need; spin++) {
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
                const uint64_t *m = ctx->lf_masks + ((int64_t)r * sb_cols + c) * 18;
                int64_t mi_col = c * 8;
                int64_t y_off = 0, uv_off = 0;
                if (ktv_add_i64_ok(y_row_off, mi_col << 3, &y_off)) {
                    if (use_u8) ktv_vp9_lf_sb_ss00_u8(ctx, m, ctx->dst_y8, ctx->dst_y8_len, y_off, ys, mi_row, use_avx2);
                    else ktv_vp9_lf_sb_ss00(ctx, m, ctx->dst_y, ctx->dst_y_len, y_off, ys, mi_row, use_avx2);
                }
                if (ktv_add_i64_ok(uv_row_off, (mi_col << 3) >> ctx->lf_ssx, &uv_off)) {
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
            __atomic_store_n(&ctx->lf_done[r], (int32_t)(c + 1), __ATOMIC_RELEASE);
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
        ktv_vp8_copy_rows_scalar(dst_ptr, dst_stride, src_ptr, src_stride, w, h);
        return;
    }

    const int16_t *fx = is_bilinear ? KTV_VP8_BILINEAR[mx & 7] : KTV_VP8_SIXTAP[mx & 7];
    const int16_t *fy = is_bilinear ? KTV_VP8_BILINEAR[my & 7] : KTV_VP8_SIXTAP[my & 7];

    if (my == 0) { ktv_vp8_horiz_avx2(dst_ptr, dst_stride, src_ptr, src_stride, w, h, fx); return; }
    if (mx == 0) { ktv_vp8_vert_avx2(dst_ptr, dst_stride, src_ptr, src_stride, w, h, fy); return; }

    uint8_t tmp[24 * 16];
    ktv_vp8_horiz_avx2(tmp, 16, src_ptr - 2 * src_stride, src_stride, w, h + 5, fx);
    ktv_vp8_vert_avx2(dst_ptr, dst_stride, tmp + 2 * 16, 16, w, h, fy);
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
    const __m256i k02 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[0], f[2]));
    const __m256i k13 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[1], f[3]));
    const __m256i k45 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[4], f[5]));
    const __m256i one16 = _mm256_set1_epi16(1);
    const __m256i rnd = _mm256_set1_epi32(64);
    const __m256i zero = _mm256_setzero_si256();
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
        __m256i pBC = _mm256_add_epi16(pB, pC);
        __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(pA, pBC), one16);
        __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(pA, pBC), one16);
        lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
        hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
        __m256i res = _mm256_packus_epi16(_mm256_packs_epi32(lo, hi), zero);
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
    const __m256i k02 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[0], f[2]));
    const __m256i k13 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[1], f[3]));
    const __m256i k45 = _mm256_set1_epi16(ktv_vp8_pack_i8x2(f[4], f[5]));
    const __m256i one16 = _mm256_set1_epi16(1);
    const __m256i rnd = _mm256_set1_epi32(64);
    const __m256i zero = _mm256_setzero_si256();
    const int64_t s2 = 2 * sstride, s3 = 3 * sstride;
    __m256i r0 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - s2)), _mm_loadl_epi64((const __m128i *)(su - s2)));
    __m256i r1 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv - sstride)), _mm_loadl_epi64((const __m128i *)(su - sstride)));
    __m256i r2 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)sv), _mm_loadl_epi64((const __m128i *)su));
    __m256i r3 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + sstride)), _mm_loadl_epi64((const __m128i *)(su + sstride)));
    __m256i r4 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + s2)), _mm_loadl_epi64((const __m128i *)(su + s2)));
    for (int64_t y = 0; y < h; y++) {
        __m256i r5 = _mm256_set_m128i(_mm_loadl_epi64((const __m128i *)(sv + y * sstride + s3)), _mm_loadl_epi64((const __m128i *)(su + y * sstride + s3)));
        __m256i pA = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r0, r2), k02);
        __m256i pB = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r1, r3), k13);
        __m256i pC = _mm256_maddubs_epi16(_mm256_unpacklo_epi8(r4, r5), k45);
        __m256i pBC = _mm256_add_epi16(pB, pC);
        __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(pA, pBC), one16);
        __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(pA, pBC), one16);
        lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 7);
        hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 7);
        __m256i res = _mm256_packus_epi16(_mm256_packs_epi32(lo, hi), zero);
        _mm_storel_epi64((__m128i *)(du + y * dstride), _mm256_castsi256_si128(res));
        _mm_storel_epi64((__m128i *)(dv + y * dstride), _mm256_extracti128_si256(res, 1));
        r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5;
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
        ktv_vp8_horiz_uv8_avx2(su - 2 * uv_stride, sv - 2 * uv_stride, uv_stride, tu, tv, 8, 13, fx);
        ktv_vp8_vert_uv8_avx2(tu + 16, tv + 16, 8, du, dv, uv_stride, 8, fy);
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
        int16_t y2_dc[16] = {0};
        if (me[24] != 0) ktv_vp8_walsh4x4_raw(mc + 24 * 16, y2_dc);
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

    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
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
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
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
static void ktv_vp8_lf_vert_y_mb_avx2(
    uint8_t *buf, int64_t off, int64_t stride,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh) {
    uint8_t *p = buf + off;
    __m128i ra[16], rb[16], rc[16];
    for (int r = 0; r < 16; r++) {
        __m128i row16 = _mm_loadu_si128((const __m128i *)(p + r * stride - 4));
        ra[r] = row16;
        rb[r] = _mm_srli_si128(row16, 8);
        uint32_t v4;
        memcpy(&v4, p + r * stride + 12, 4);
        rc[r] = _mm_cvtsi32_si128((int)v4);
    }
    __m128i ca[8], cb[8], cc[8];
    ktv_vp8_tr_16x8_to_8x16(ra, ca);
    ktv_vp8_tr_16x8_to_8x16(rb, cb);
    ktv_vp8_tr_16x8_to_8x16(rc, cc);

    int m0 = ktv_vp8_lf_filter_16_avx2(&ca[0], &ca[1], &ca[2], &ca[3], &ca[4], &ca[5], &ca[6], &ca[7], edge_lim + 2, int_lim, hev_thresh, 1);
    int m1 = ktv_vp8_lf_filter_16_avx2(&ca[4], &ca[5], &ca[6], &ca[7], &cb[0], &cb[1], &cb[2], &cb[3], edge_lim, int_lim, hev_thresh, 0);
    int m2 = ktv_vp8_lf_filter_16_avx2(&cb[0], &cb[1], &cb[2], &cb[3], &cb[4], &cb[5], &cb[6], &cb[7], edge_lim, int_lim, hev_thresh, 0);
    int m3 = ktv_vp8_lf_filter_16_avx2(&cb[4], &cb[5], &cb[6], &cb[7], &cc[0], &cc[1], &cc[2], &cc[3], edge_lim, int_lim, hev_thresh, 0);

    if (m0 | m1) ktv_vp8_store_8x16_to_16x8(p - 4, stride, ca);
    if (m1 | m2 | m3) ktv_vp8_store_8x16_to_16x8(p + 4, stride, cb);
    if (m3) {
        __m128i tmp[8];
        for (int i = 0; i < 4; i++) { tmp[i] = cb[4 + i]; tmp[4 + i] = cc[i]; }
        ktv_vp8_store_8x16_to_16x8(p + 8, stride, tmp);
    }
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
static void ktv_vp8_lf_vert_uv_mb_avx2(
    uint8_t *bu, uint8_t *bv, int64_t off, int64_t stride,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh) {
    uint8_t *pu = bu + off - 4, *pv = bv + off - 4;
    __m128i r_lo[16], r_hi[16];
    for (int r = 0; r < 8; r++) {
        r_lo[r] = _mm_loadl_epi64((const __m128i *)(pu + r * stride));
        r_lo[8 + r] = _mm_loadl_epi64((const __m128i *)(pv + r * stride));
        r_hi[r] = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pu + r * stride + 8));
        r_hi[8 + r] = _mm_cvtsi32_si128((int)ktv_load_u32_unaligned(pv + r * stride + 8));
    }
    __m128i ca[8], cb[8];
    ktv_vp8_tr_16x8_to_8x16(r_lo, ca);
    ktv_vp8_tr_16x8_to_8x16(r_hi, cb);

    int m0 = ktv_vp8_lf_filter_16_avx2(&ca[0], &ca[1], &ca[2], &ca[3], &ca[4], &ca[5], &ca[6], &ca[7], edge_lim + 2, int_lim, hev_thresh, 1);
    int m1 = ktv_vp8_lf_filter_16_avx2(&ca[4], &ca[5], &ca[6], &ca[7], &cb[0], &cb[1], &cb[2], &cb[3], edge_lim, int_lim, hev_thresh, 0);
    if (m0 | m1) ktv_vp8_store_uv_8x8(pu, pv, stride, ca);
    if (m1) {
        __m128i tmp[8];
        for (int i = 0; i < 4; i++) { tmp[i] = ca[4 + i]; tmp[4 + i] = cb[i]; }
        ktv_vp8_store_uv_8x8(pu + 4, pv + 4, stride, tmp);
    }
}

KTV_TARGET_AVX2
static void ktv_vp8_lf_horiz_y_mb_avx2(
    uint8_t *buf, int64_t off, int64_t stride, int64_t row, int32_t sub,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh) {
    uint8_t *p = buf + off;
    __m128i r[20];
    int dirty = 0;
    if (row > 0) {
        for (int i = 0; i < 8; i++) r[i] = _mm_loadu_si128((const __m128i *)(p + (i - 4) * stride));
        if (ktv_vp8_lf_filter_16_avx2(&r[0], &r[1], &r[2], &r[3], &r[4], &r[5], &r[6], &r[7], edge_lim + 2, int_lim, hev_thresh, 1)) {
            dirty |= (0x3f << 1);
        }
        if (sub) {
            for (int i = 8; i < 20; i++) r[i] = _mm_loadu_si128((const __m128i *)(p + (i - 4) * stride));
        }
    } else if (sub) {
        for (int i = 4; i < 20; i++) r[i] = _mm_loadu_si128((const __m128i *)(p + (i - 4) * stride));
    }
    if (sub) {
        if (ktv_vp8_lf_filter_16_avx2(&r[4], &r[5], &r[6], &r[7], &r[8], &r[9], &r[10], &r[11], edge_lim, int_lim, hev_thresh, 0)) {
            dirty |= (0x0f << 6);
        }
        if (ktv_vp8_lf_filter_16_avx2(&r[8], &r[9], &r[10], &r[11], &r[12], &r[13], &r[14], &r[15], edge_lim, int_lim, hev_thresh, 0)) {
            dirty |= (0x0f << 10);
        }
        if (ktv_vp8_lf_filter_16_avx2(&r[12], &r[13], &r[14], &r[15], &r[16], &r[17], &r[18], &r[19], edge_lim, int_lim, hev_thresh, 0)) {
            dirty |= (0x0f << 14);
        }
    }
    for (int i = 1; dirty && i < 19; i++) {
        if (dirty & (1 << i)) _mm_storeu_si128((__m128i *)(p + (i - 4) * stride), r[i]);
    }
}

KTV_TARGET_AVX2
static void ktv_vp8_lf_horiz_uv_mb_avx2(
    uint8_t *bu, uint8_t *bv, int64_t off, int64_t stride, int64_t row, int32_t sub,
    int32_t edge_lim, int32_t int_lim, int32_t hev_thresh) {
    uint8_t *pu = bu + off, *pv = bv + off;
    __m128i r[12];
    int dirty = 0;
    if (row > 0) {
        for (int i = 0; i < 8; i++) {
            r[i] = _mm_unpacklo_epi64(
                _mm_loadl_epi64((const __m128i *)(pu + (i - 4) * stride)),
                _mm_loadl_epi64((const __m128i *)(pv + (i - 4) * stride)));
        }
        if (ktv_vp8_lf_filter_16_avx2(&r[0], &r[1], &r[2], &r[3], &r[4], &r[5], &r[6], &r[7], edge_lim + 2, int_lim, hev_thresh, 1)) {
            dirty |= (0x3f << 1);
        }
        if (sub) {
            for (int i = 8; i < 12; i++) {
                r[i] = _mm_unpacklo_epi64(
                    _mm_loadl_epi64((const __m128i *)(pu + (i - 4) * stride)),
                    _mm_loadl_epi64((const __m128i *)(pv + (i - 4) * stride)));
            }
        }
    } else if (sub) {
        for (int i = 4; i < 12; i++) {
            r[i] = _mm_unpacklo_epi64(
                _mm_loadl_epi64((const __m128i *)(pu + (i - 4) * stride)),
                _mm_loadl_epi64((const __m128i *)(pv + (i - 4) * stride)));
        }
    }
    if (sub) {
        if (ktv_vp8_lf_filter_16_avx2(&r[4], &r[5], &r[6], &r[7], &r[8], &r[9], &r[10], &r[11], edge_lim, int_lim, hev_thresh, 0)) {
            dirty |= (0x0f << 6);
        }
    }
    for (int i = 1; dirty && i < 11; i++) {
        if (dirty & (1 << i)) {
            _mm_storel_epi64((__m128i *)(pu + (i - 4) * stride), r[i]);
            _mm_storel_epi64((__m128i *)(pv + (i - 4) * stride), _mm_srli_si128(r[i], 8));
        }
    }
}

KTV_TARGET_AVX2
static void ktv_vp8_lf_row_normal_avx2(
    uint8_t *py, int64_t y_off, int64_t y_stride,
    uint8_t *pu, uint8_t *pv, int64_t uv_off, int64_t uv_stride,
    int64_t row, int64_t mb_cols, const int32_t *mb_params) {
    for (int64_t col = 0; col < mb_cols; col++) {
        int32_t edge_lim = mb_params[col * 4];
        if (edge_lim > 0) {
            int32_t int_lim = mb_params[col * 4 + 1];
            int32_t hev = mb_params[col * 4 + 2];
            int32_t sub = mb_params[col * 4 + 3];
            if (col > 0 && sub) {
                ktv_vp8_lf_vert_y_mb_avx2(py, y_off, y_stride, edge_lim, int_lim, hev);
                ktv_vp8_lf_vert_uv_mb_avx2(pu, pv, uv_off, uv_stride, edge_lim, int_lim, hev);
            } else {
                if (col > 0) {
                    ktv_vp8_lf_vert_avx2(py, y_off, y_stride, 16, edge_lim + 2, int_lim, hev, 1);
                    ktv_vp8_lf_vert_uv_avx2(pu, pv, uv_off, uv_stride, edge_lim + 2, int_lim, hev, 1);
                }
                if (sub) {
                    ktv_vp8_lf_vert_avx2(py, y_off + 4, y_stride, 16, edge_lim, int_lim, hev, 0);
                    ktv_vp8_lf_vert_avx2(py, y_off + 8, y_stride, 16, edge_lim, int_lim, hev, 0);
                    ktv_vp8_lf_vert_avx2(py, y_off + 12, y_stride, 16, edge_lim, int_lim, hev, 0);
                    ktv_vp8_lf_vert_uv_avx2(pu, pv, uv_off + 4, uv_stride, edge_lim, int_lim, hev, 0);
                }
            }
            if (row > 0 || sub) {
                ktv_vp8_lf_horiz_y_mb_avx2(py, y_off, y_stride, row, sub, edge_lim, int_lim, hev);
                ktv_vp8_lf_horiz_uv_mb_avx2(pu, pv, uv_off, uv_stride, row, sub, edge_lim, int_lim, hev);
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
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        ktv_vp8_lf_row_normal_avx2(
            plane_y.data, y_off, y_stride, plane_u.data, plane_v.data, uv_off, uv_stride,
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

void ktv_vp9_copy_u16_to_u8_le_rect(
    ktv_bytes_rw dst, int64_t dst_stride, ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h) {
    if (!dst.data || !src.data || w <= 0 || h <= 0) return;
    int64_t w_bytes = 0;
    if (!ktv_mul_i64_ok(w, 2, &w_bytes)) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, dst_stride, w_bytes, h)) return;
    if (!ktv_plane_bounds_ok(src.len, src_off, src_stride, w, h)) return;
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst.data + r * dst_stride, src.data + src_off + r * src_stride, (size_t)w_bytes);
    }
}

void ktv_vp9_build_inter_sb_unscaled(
    int64_t mt_ctx_id, int64_t slot_idx, int64_t cur_s, int64_t y_cap, int64_t uv_cap,
    ktv_u16_rw py, ktv_u16_rw pu, ktv_u16_rw pv,
    int64_t y_dstride, int64_t uv_dstride, int64_t y_rstride, int64_t uv_rstride,
    int64_t fw, int64_t fh, int32_t ssx, int32_t ssy,
    int64_t mi_x, int64_t mi_y, int64_t bw_px, int64_t bh_px,
    int32_t mv_x, int32_t mv_y, int32_t flt, int32_t avg, int32_t bd) {
    if (!py.data || !pu.data || !pv.data || slot_idx < 0 || slot_idx >= 10) return;
    if (ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1 || bd < 1 || bd > 16) return;
    if (bw_px <= 0 || bh_px <= 0 || bw_px > 64 || bh_px > 64 || fw <= 0 || fh <= 0 || mi_x < 0 || mi_y < 0) return;
    int64_t uv_w = bw_px >> ssx, uv_h = bh_px >> ssy;
    int64_t cw = (fw + ssx) >> ssx, ch = (fh + ssy) >> ssy;
    if (uv_w <= 0 || uv_h <= 0 || cw <= 0 || ch <= 0) return;
    int64_t dy0 = 0, duv0 = 0, y_doff = 0, uv_doff = 0, mi_yr = 0, uv_yr = 0;
    if (mt_ctx_id < 0) {
        if (cur_s < 0 || cur_s >= 10 || y_cap <= 0 || uv_cap <= 0) return;
        if (!ktv_mul_i64_ok(cur_s, y_cap, &dy0) || !ktv_mul_i64_ok(cur_s, uv_cap, &duv0)) return;
    }
    int64_t uv_x = mi_x >> ssx, uv_y = mi_y >> ssy;
    if (!ktv_mul_i64_ok(mi_y, y_dstride, &mi_yr) || !ktv_add_i64_ok(dy0, mi_yr, &y_doff) ||
        !ktv_add_i64_ok(y_doff, mi_x, &y_doff)) return;
    if (!ktv_mul_i64_ok(uv_y, uv_dstride, &uv_yr) || !ktv_add_i64_ok(duv0, uv_yr, &uv_doff) ||
        !ktv_add_i64_ok(uv_doff, uv_x, &uv_doff)) return;

    int32_t y_sx = (int32_t)(((uint32_t)mv_x << 1) & 15u), y_sy = (int32_t)(((uint32_t)mv_y << 1) & 15u);
    int64_t y_px0 = mi_x + (((int64_t)mv_x * 2) >> 4), y_py0 = mi_y + (((int64_t)mv_y * 2) >> 4);
    int32_t uv_sx = (int32_t)(((uint32_t)mv_x << (1 - ssx)) & 15u), uv_sy = (int32_t)(((uint32_t)mv_y << (1 - ssy)) & 15u);
    int64_t uv_px0 = uv_x + (((int64_t)mv_x * (1 << (1 - ssx))) >> 4);
    int64_t uv_py0 = uv_y + (((int64_t)mv_y * (1 << (1 - ssy))) >> 4);

    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    if (mt_ctx_id >= 0) {
        ktv_vp9_mt_predict_inter_ref(mt_ctx_id, 0, slot_idx, fw, fh, py, y_doff, y_dstride, y_px0, y_py0, flt, y_sx, y_sy, bw_px, bh_px, avg, bd);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[mt_ctx_id];
        int64_t ruv0 = 0;
        if (use_avx2 && uv_w == 8 && c->in_use && c->pool_u && c->pool_v && c->uv_slot_cap > 0 &&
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
    if (use_avx2 && uv_w == 8) {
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
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !g_vp9_mt_ctxs[id].in_use) return;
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
    if (!c->in_use) return;
    const uint8_t *rbase = (plane == 0) ? c->pool_y8 : ((plane == 1) ? c->pool_u8 : c->pool_v8);
    int64_t rlen = (plane == 0) ? c->pool_y8_len : ((plane == 1) ? c->pool_u8_len : c->pool_v8_len);
    int64_t rcap = (plane == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t rstride = (plane == 0) ? c->slot_y_stride[ref_slot] : c->slot_uv_stride[ref_slot];
    int64_t ro = 0;
    if (!rbase || rcap <= 0 || !ktv_mul_i64_ok(ref_slot, rcap, &ro)) return;
    if (!ktv_span_bounds_ok(rlen, ro, rcap) || !ktv_plane_bounds_ok(rcap, 0, rstride, ref_w, ref_h)) return;
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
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
    if (!c->in_use || c->cur_slot < 0 || c->cur_slot >= 10) return;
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
    if (!py.data || !pu.data || !pv.data || slot_idx < 0 || slot_idx >= 10) return;
    if (ssx < 0 || ssx > 1 || ssy < 0 || ssy > 1) return;
    if (bw_px <= 0 || bh_px <= 0 || bw_px > 64 || bh_px > 64 || fw <= 0 || fh <= 0 || mi_x < 0 || mi_y < 0) return;
    int64_t uv_w = bw_px >> ssx, uv_h = bh_px >> ssy;
    int64_t cw = (fw + ssx) >> ssx, ch = (fh + ssy) >> ssy;
    if (uv_w <= 0 || uv_h <= 0 || cw <= 0 || ch <= 0) return;
    int64_t dy0 = 0, duv0 = 0, y_doff = 0, uv_doff = 0, mi_yr = 0, uv_yr = 0;
    if (mt_ctx_id < 0) {
        if (cur_s < 0 || cur_s >= 10 || y_cap <= 0 || uv_cap <= 0) return;
        if (!ktv_mul_i64_ok(cur_s, y_cap, &dy0) || !ktv_mul_i64_ok(cur_s, uv_cap, &duv0)) return;
    }
    int64_t uv_x = mi_x >> ssx, uv_y = mi_y >> ssy;
    if (!ktv_mul_i64_ok(mi_y, y_dstride, &mi_yr) || !ktv_add_i64_ok(dy0, mi_yr, &y_doff) ||
        !ktv_add_i64_ok(y_doff, mi_x, &y_doff)) return;
    if (!ktv_mul_i64_ok(uv_y, uv_dstride, &uv_yr) || !ktv_add_i64_ok(duv0, uv_yr, &uv_doff) ||
        !ktv_add_i64_ok(uv_doff, uv_x, &uv_doff)) return;

    int32_t y_sx = (int32_t)(((uint32_t)mv_x << 1) & 15u), y_sy = (int32_t)(((uint32_t)mv_y << 1) & 15u);
    int64_t y_px0 = mi_x + (((int64_t)mv_x * 2) >> 4), y_py0 = mi_y + (((int64_t)mv_y * 2) >> 4);
    int32_t uv_sx = (int32_t)(((uint32_t)mv_x << (1 - ssx)) & 15u), uv_sy = (int32_t)(((uint32_t)mv_y << (1 - ssy)) & 15u);
    int64_t uv_px0 = uv_x + (((int64_t)mv_x * (1 << (1 - ssx))) >> 4);
    int64_t uv_py0 = uv_y + (((int64_t)mv_y * (1 << (1 - ssy))) >> 4);

    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    if (mt_ctx_id >= 0) {
        ktv_vp9_mt_predict_inter_ref_u8(mt_ctx_id, 0, slot_idx, fw, fh, py, y_doff, y_dstride, y_px0, y_py0, flt, y_sx, y_sy, bw_px, bh_px, avg);
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[mt_ctx_id];
        int64_t ruv0 = 0;
        if (use_avx2 && uv_w == 8 && c->in_use && c->pool_u8 && c->pool_v8 && c->uv_slot_cap > 0 &&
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
    if (use_avx2 && uv_w == 8) {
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
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !g_vp9_mt_ctxs[id].in_use) return;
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
    if (!c->in_use || !c->full_coef || c->full_coef_len <= 0) return;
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
    if (do_prev_seg && (!c || !c->in_use || !c->prev_seg || !prev_seg.data ||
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
    if (!c->in_use || !c->cur_seg) return;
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
    if (!c->in_use || !c->pool_mv0 || !c->pool_mv1 || !c->pool_mv_ref || c->mv_slot_cap <= 0) return;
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
    if (!c->in_use || c->cur_slot < 0 || c->cur_slot >= 10 || !c->pool_mv0 || !c->pool_mv1 || !c->pool_mv_ref || c->mv_slot_cap <= 0) return;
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
    if (!c->in_use || !c->mi_grid) return;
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
    if (!c->in_use || !c->lf_masks_u16_rw) return;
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
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !g_vp9_mt_ctxs[id].in_use) return;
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
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !g_vp9_mt_ctxs[id].in_use) return -1;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    int32_t idx = __atomic_fetch_add(&c->next_tile, 1, __ATOMIC_ACQ_REL);
    return (idx >= 0 && idx < c->tile_cols) ? c->tile_order[idx] : -1;
}

int64_t ktv_vp9_mt_tile_len(int64_t id, int32_t tc) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX) return -1;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!c->in_use || tc < 0 || tc >= c->tile_cols || !c->tile_src) return -1;
    int64_t s = c->tile_starts[tc], e = c->tile_ends[tc];
    if (s < 0 || e < s || e > c->tile_src_len) return -1;
    return e - s;
}

int64_t ktv_vp9_mt_pull_tile_bytes(int64_t id, int32_t tc, ktv_bytes_rw dst) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !dst.data) return -1;
    const ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!c->in_use || tc < 0 || tc >= c->tile_cols || !c->tile_src) return -1;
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

void ktv_vp9_mt_fused_setup(int64_t id, int32_t n_threads, int32_t do_lf) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !g_vp9_mt_ctxs[id].in_use) return;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    c->fused_n_threads = (n_threads > 0) ? n_threads : 1;
    c->fused_do_lf = do_lf ? 1 : 0;
    __atomic_store_n(&c->tile_err, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->fused_bar_count, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->fused_waiters, 0, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

int32_t ktv_vp9_mt_tile_barrier(int64_t id, int32_t ok_flag) {
    if (id < 0 || id >= KTV_VP9_MT_MAX_CTX || !g_vp9_mt_ctxs[id].in_use) return 0;
    ktv_vp9_mt_ctx *c = &g_vp9_mt_ctxs[id];
    if (!ok_flag) __atomic_store_n(&c->tile_err, 1, __ATOMIC_RELEASE);
    int32_t target = c->fused_n_threads;
    if (target > 1) {
        int32_t arrived = __atomic_add_fetch(&c->fused_bar_count, 1, __ATOMIC_SEQ_CST);
        if (arrived == target) {
            ktv_vp9_mt_wake_waiters(c);
        } else {
            int32_t done = 0;
            for (int32_t spin = 0; spin < 2048; spin++) {
                if (__atomic_load_n(&c->fused_bar_count, __ATOMIC_ACQUIRE) >= target) { done = 1; break; }
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
                __builtin_ia32_pause();
#endif
            }
#if defined(_WIN32)
            if (!done) {
                for (int32_t y = 0; y < 16; y++) {
                    if (__atomic_load_n(&c->fused_bar_count, __ATOMIC_ACQUIRE) >= target) { done = 1; break; }
                    SwitchToThread();
                }
            }
            if (!done) {
                AcquireSRWLockExclusive(&c->fused_lock);
                __atomic_add_fetch(&c->fused_waiters, 1, __ATOMIC_SEQ_CST);
                while (__atomic_load_n(&c->fused_bar_count, __ATOMIC_SEQ_CST) < target) {
                    SleepConditionVariableSRW(&c->fused_cv, &c->fused_lock, INFINITE, 0);
                }
                __atomic_sub_fetch(&c->fused_waiters, 1, __ATOMIC_RELAXED);
                ReleaseSRWLockExclusive(&c->fused_lock);
            }
#else
            while (!done && __atomic_load_n(&c->fused_bar_count, __ATOMIC_ACQUIRE) < target) {
                sched_yield();
            }
#endif
        }
    }
    return (__atomic_load_n(&c->tile_err, __ATOMIC_ACQUIRE) == 0 && c->fused_do_lf) ? 1 : 0;
}
