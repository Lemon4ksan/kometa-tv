// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

#include "video_simd.h"
#include <string.h>

#if defined(__GNUC__) || defined(__clang__)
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

static inline int64_t h264_clamp_coord_add(int64_t base, int64_t delta, int64_t limit) {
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
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst + r * dst_str, src + r * src_str, (size_t)w);
    }
}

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

void ktv_h264_mc_luma(
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_str,
    ktv_bytes_ro ref_plane, int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int64_t dx, int64_t dy, int64_t w, int64_t h) {
    if (!dst.data || !ref_plane.data) return;
    if (w < 4 || w > 16 || h < 4 || h > 16 || dx < 0 || dx > 3 || dy < 0 || dy > 3) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_str, w, h)) return;
    if (!ktv_plane_bounds_ok(ref_plane.len, 0, ref_str, ref_w, ref_h)) return;

    uint8_t patch[21 * 21];
    const uint8_t *src = NULL;
    int64_t s_str = 0;
    int64_t pad_l = (dx != 0) ? 2 : 0;
    int64_t pad_r = (dx != 0) ? 3 : 0;
    int64_t pad_t = (dy != 0) ? 2 : 0;
    int64_t pad_b = (dy != 0) ? 3 : 0;

    if (ix >= pad_l && iy >= pad_t && w + pad_r <= ref_w - ix && h + pad_b <= ref_h - iy) {
        src = ref_plane.data + iy * ref_str + ix;
        s_str = ref_str;
    } else {
        int64_t pw = w + 5;
        int64_t ph = h + 5;
        for (int64_t pr = 0; pr < ph; pr++) {
            int64_t sy = h264_clamp_coord_add(iy, pr - 2, ref_h);
            const uint8_t *srow = ref_plane.data + sy * ref_str;
            uint8_t *prow = patch + pr * pw;
            for (int64_t pc = 0; pc < pw; pc++) {
                prow[pc] = srow[h264_clamp_coord_add(ix, pc - 2, ref_w)];
            }
        }
        src = patch + 2 * pw + 2;
        s_str = pw;
    }

    uint8_t *d = dst.data + dst_off;
    if (dx == 0 && dy == 0) {
        h264_mc_copy_scalar(d, dst_str, src, s_str, w, h);
        return;
    }

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((w == 4 || w == 8 || w == 16) && ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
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
            h264_mc_copy_scalar(d, dst_str, s, ref_str, w, h);
            return;
        }
#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
        if ((w == 4 || w == 8) && dx != 0 && dy != 0 && ktv_simd_is_enabled()) {
            h264_mc_chroma_inbounds_sse2(d, dst_str, s, ref_str, w, h, dx, dy);
            return;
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

void ktv_h264_blend_bi_unweighted(
    ktv_bytes_rw dst, int64_t d_off, int64_t d_str,
    ktv_bytes_ro s0, ktv_bytes_ro s1, int64_t w, int64_t h) {
    if (!dst.data || !s0.data || !s1.data) return;
    if (!ktv_plane_bounds_ok(dst.len, d_off, d_str, w, h)) return;
    if (!ktv_plane_bounds_ok(s0.len, 0, w, w, h) || !ktv_plane_bounds_ok(s1.len, 0, w, w, h)) return;

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
    if ((w == 4 || w == 8 || w == 16) && ktv_simd_is_enabled()) {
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
H264_TARGET_AVX2 static void h264_blend_bi_weighted_avx2(
    uint8_t *dst, int64_t d_str, const uint8_t *s0, const uint8_t *s1, int64_t w, int64_t h,
    int32_t w0, int32_t w1, int32_t bias, int32_t sh_amt, int32_t off_comb) {
    __m256i vw0 = _mm256_set1_epi32(w0);
    __m256i vw1 = _mm256_set1_epi32(w1);
    __m256i vbias = _mm256_set1_epi32(bias);
    __m256i voff = _mm256_set1_epi32(off_comb);
    __m128i vsh = _mm_cvtsi32_si128(sh_amt);
    for (int64_t r = 0; r < h; r++) {
        uint8_t *d = dst + r * d_str;
        const uint8_t *p0 = s0 + r * w;
        const uint8_t *p1 = s1 + r * w;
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
    if ((w == 8 || w == 16) && ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        h264_blend_bi_weighted_avx2(dst.data + d_off, d_str, s0.data, s1.data, w, h, w0, w1, bias, sh_amt, off_comb);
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
    if (ktv_simd_is_enabled()) {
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
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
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

#if defined(__x86_64__) || defined(_M_X64) || defined(__i386__) || defined(_M_IX86)
H264_TARGET_AVX2 static void h264_deblock_h_luma_normal_16_avx2(
    const uint8_t *rm3, uint8_t *rm2, uint8_t *rm1, uint8_t *r0, uint8_t *rp1, const uint8_t *rp2,
    int32_t alpha, int32_t beta, int32_t tc0) {
    __m256i p2 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)rm3));
    __m256i p1 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)rm2));
    __m256i p0 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)rm1));
    __m256i q0 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)r0));
    __m256i q1 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)rp1));
    __m256i q2 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)rp2));

    __m256i valpha = _mm256_set1_epi16((int16_t)alpha);
    __m256i vbeta = _mm256_set1_epi16((int16_t)beta);
    __m256i vtc0 = _mm256_set1_epi16((int16_t)tc0);
    __m256i vntc0 = _mm256_set1_epi16((int16_t)(-tc0));
    __m256i vone = _mm256_set1_epi16(1);

    __m256i m_p0q0 = _mm256_cmpgt_epi16(valpha, _mm256_abs_epi16(_mm256_sub_epi16(p0, q0)));
    __m256i m_p1p0 = _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(p1, p0)));
    __m256i m_q1q0 = _mm256_cmpgt_epi16(vbeta, _mm256_abs_epi16(_mm256_sub_epi16(q1, q0)));
    __m256i mask = _mm256_and_si256(m_p0q0, _mm256_and_si256(m_p1p0, m_q1q0));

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

    _mm_storeu_si128((__m128i *)rm2, h264_pack_i16_to_u8_avx2(np1));
    _mm_storeu_si128((__m128i *)rm1, h264_pack_i16_to_u8_avx2(np0));
    _mm_storeu_si128((__m128i *)r0, h264_pack_i16_to_u8_avx2(nq0));
    _mm_storeu_si128((__m128i *)rp1, h264_pack_i16_to_u8_avx2(nq1));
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
    if (len == 16 && ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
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
    if (rows == 16 && ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        uint8_t buf[6][16];
        for (int r = 0; r < 16; r++) {
            const uint8_t *w = plane.data + ro + r * str;
            buf[0][r] = w[0];
            buf[1][r] = w[1];
            buf[2][r] = w[2];
            buf[3][r] = w[3];
            buf[4][r] = w[4];
            buf[5][r] = w[5];
        }
        h264_deblock_h_luma_normal_16_avx2(buf[0], buf[1], buf[2], buf[3], buf[4], buf[5], alpha, beta, tc0);
        for (int r = 0; r < 16; r++) {
            uint8_t *w = plane.data + ro + r * str;
            w[1] = buf[1][r];
            w[2] = buf[2][r];
            w[3] = buf[3][r];
            w[4] = buf[4][r];
        }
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
    for (int64_t r = 0; r < rows; r++) {
        uint8_t *w = plane.data + ro + r * str;
        h264_deblock_chroma_tap_c(w[0], &w[1], &w[2], w[3], alpha, beta, tc0, is_strong);
    }
}
