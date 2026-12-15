// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

#include "video_simd.h"
#include <stdlib.h>
#include <string.h>

#if defined(__GNUC__) || defined(__clang__)
#define KTV_TARGET_SSE2 __attribute__((target("sse2")))
#else
#define KTV_TARGET_SSE2
#endif

static inline int32_t av1_iclip(int32_t v, int32_t lo, int32_t hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static inline uint8_t av1_clamp_u8(int32_t v) {
    return (uint8_t)((v < 0) ? 0 : ((v > 255) ? 255 : v));
}

static inline int32_t av1_iabs(int32_t v) {
    return (v < 0) ? -v : v;
}

static inline int32_t av1_imin(int32_t a, int32_t b) { return (a < b) ? a : b; }
static inline int32_t av1_imax(int32_t a, int32_t b) { return (a > b) ? a : b; }

static inline int64_t av1_clamp_coord_add(int64_t base, int64_t delta, int64_t limit) {
    if (delta >= 0 && base > limit - delta) return limit - 1;
    if (delta < 0 && base < -delta) return 0;
    int64_t v = base + delta;
    if (v < 0) return 0;
    if (v >= limit) return limit - 1;
    return v;
}

static inline bool av1_mc_src_bounds_ok(
    int64_t src_len, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off) {
    if (w <= 0 || h <= 0 || w > 128 || h > 128) return false;
    if (fh_off >= 0 && fh_off > 720 - 8) return false;
    if (fv_off >= 0 && fv_off > 720 - 8) return false;
    int64_t pad_l = (fh_off >= 0) ? 3 : 0;
    int64_t pad_r = (fh_off >= 0) ? 4 : 0;
    int64_t pad_t = (fv_off >= 0) ? 3 : 0;
    int64_t pad_b = (fv_off >= 0) ? 4 : 0;
    if (src_stride < w + pad_l + pad_r) return false;
    int64_t top_off = 0;
    int64_t s_start = 0;
    if (!ktv_mul_i64_ok(pad_t, src_stride, &top_off)) return false;
    if (!ktv_sub_i64_ok(src_off, top_off, &s_start)) return false;
    if (!ktv_sub_i64_ok(s_start, pad_l, &s_start)) return false;
    return ktv_plane_bounds_ok(src_len, s_start, src_stride, w + pad_l + pad_r, h + pad_t + pad_b);
}

// ============================================================================
// 1. Zero-Copy Multi-Threaded Context (ktv_av1_mt_ctx)
// ============================================================================

#define KTV_AV1_MT_MAX_CTX 16

typedef struct {
    int32_t in_use;
    int32_t bd;
    int32_t has_chroma;
    uint8_t *pool_y;
    uint8_t *pool_u;
    uint8_t *pool_v;
    int64_t pool_y_len;
    int64_t pool_u_len;
    int64_t pool_v_len;
    uint16_t *pool_y16;
    uint16_t *pool_u16;
    uint16_t *pool_v16;
    int64_t pool_y16_len;
    int64_t pool_u16_len;
    int64_t pool_v16_len;
    int64_t y_slot_cap;
    int64_t uv_slot_cap;
    int64_t cur_slot;
    int64_t y_stride;
    int64_t uv_stride;
    uint8_t *dst_y;
    uint8_t *dst_u;
    uint8_t *dst_v;
    uint16_t *dst_y16;
    uint16_t *dst_u16;
    uint16_t *dst_v16;
} ktv_av1_mt_ctx;

static ktv_av1_mt_ctx g_av1_mt_ctxs[KTV_AV1_MT_MAX_CTX];
static volatile int32_t g_av1_mt_lock = 0;

static inline void av1_mt_spin_lock(void) {
    while (__atomic_exchange_n(&g_av1_mt_lock, 1, __ATOMIC_ACQUIRE) != 0) {}
}

static inline void av1_mt_spin_unlock(void) {
    __atomic_store_n(&g_av1_mt_lock, 0, __ATOMIC_RELEASE);
}

int64_t ktv_av1_mt_alloc_ctx(void) {
    av1_mt_spin_lock();
    int64_t found = -1;
    for (int64_t i = 0; i < KTV_AV1_MT_MAX_CTX; i++) {
        if (!g_av1_mt_ctxs[i].in_use) {
            memset(&g_av1_mt_ctxs[i], 0, sizeof(ktv_av1_mt_ctx));
            g_av1_mt_ctxs[i].in_use = 1;
            found = i;
            break;
        }
    }
    av1_mt_spin_unlock();
    return found;
}

void ktv_av1_mt_free_ctx(int64_t id) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    av1_mt_spin_lock();
    memset(&g_av1_mt_ctxs[id], 0, sizeof(ktv_av1_mt_ctx));
    av1_mt_spin_unlock();
}

void ktv_av1_mt_begin_frame(
    int64_t id,
    ktv_bytes_rw pool_y, ktv_bytes_rw pool_u, ktv_bytes_rw pool_v,
    ktv_u16_rw pool_y16, ktv_u16_rw pool_u16, ktv_u16_rw pool_v16,
    int64_t y_slot_cap, int64_t uv_slot_cap, int64_t cur_slot,
    int64_t y_stride, int64_t uv_stride, int32_t bd, int32_t has_chroma) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !g_av1_mt_ctxs[id].in_use) return;
    if (y_slot_cap <= 0 || uv_slot_cap <= 0 || y_stride <= 0 || uv_stride <= 0 || bd < 1 || bd > 16) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    c->bd = bd;
    c->has_chroma = has_chroma;
    c->pool_y = pool_y.data; c->pool_y_len = pool_y.len;
    c->pool_u = pool_u.data; c->pool_u_len = pool_u.len;
    c->pool_v = pool_v.data; c->pool_v_len = pool_v.len;
    c->pool_y16 = pool_y16.data; c->pool_y16_len = pool_y16.len;
    c->pool_u16 = pool_u16.data; c->pool_u16_len = pool_u16.len;
    c->pool_v16 = pool_v16.data; c->pool_v16_len = pool_v16.len;
    c->y_slot_cap = y_slot_cap;
    c->uv_slot_cap = uv_slot_cap;
    c->cur_slot = cur_slot;
    c->y_stride = y_stride;
    c->uv_stride = uv_stride;
    c->dst_y = NULL; c->dst_u = NULL; c->dst_v = NULL;
    c->dst_y16 = NULL; c->dst_u16 = NULL; c->dst_v16 = NULL;
    if (cur_slot >= 0) {
        int64_t yo = 0, uvo = 0;
        if (ktv_mul_i64_ok(cur_slot, y_slot_cap, &yo) && ktv_mul_i64_ok(cur_slot, uv_slot_cap, &uvo)) {
            if (bd > 8) {
                if (pool_y16.data && ktv_span_bounds_ok(pool_y16.len, yo, y_slot_cap)) c->dst_y16 = pool_y16.data + yo;
                if (has_chroma) {
                    if (pool_u16.data && ktv_span_bounds_ok(pool_u16.len, uvo, uv_slot_cap)) c->dst_u16 = pool_u16.data + uvo;
                    if (pool_v16.data && ktv_span_bounds_ok(pool_v16.len, uvo, uv_slot_cap)) c->dst_v16 = pool_v16.data + uvo;
                }
            } else {
                if (pool_y.data && ktv_span_bounds_ok(pool_y.len, yo, y_slot_cap)) c->dst_y = pool_y.data + yo;
                if (has_chroma) {
                    if (pool_u.data && ktv_span_bounds_ok(pool_u.len, uvo, uv_slot_cap)) c->dst_u = pool_u.data + uvo;
                    if (pool_v.data && ktv_span_bounds_ok(pool_v.len, uvo, uv_slot_cap)) c->dst_v = pool_v.data + uvo;
                }
            }
        }
    }
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

void ktv_av1_mt_emu_edge_u8(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t bw, int64_t bh, int64_t pw, int64_t ph, int64_t x0, int64_t y0,
    ktv_bytes_rw dst, int64_t dst_stride) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || ref_slot < 0 || pl < 0 || pl > 2) return;
    if (!dst.data || pw <= 0 || ph <= 0 || !ktv_plane_bounds_ok(dst.len, 0, dst_stride, bw, bh)) return;
    __atomic_thread_fence(__ATOMIC_ACQUIRE);
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use) return;
    const uint8_t *rbase = (pl == 0) ? c->pool_y : ((pl == 1) ? c->pool_u : c->pool_v);
    int64_t rlen = (pl == 0) ? c->pool_y_len : ((pl == 1) ? c->pool_u_len : c->pool_v_len);
    int64_t rcap = (pl == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t rstride = (pl == 0) ? c->y_stride : c->uv_stride;
    int64_t ro = 0;
    if (!rbase || rcap <= 0 || !ktv_mul_i64_ok(ref_slot, rcap, &ro)) return;
    if (!ktv_plane_bounds_ok(rlen, ro, rstride, pw, ph)) return;
    const uint8_t *src = rbase + ro;

    if (x0 >= 0 && y0 >= 0 && bw <= pw - x0 && bh <= ph - y0) {
        for (int64_t y = 0; y < bh; y++) {
            memcpy(dst.data + y * dst_stride, src + (y0 + y) * rstride + x0, (size_t)bw);
        }
        return;
    }
    for (int64_t y = 0; y < bh; y++) {
        int64_t sy = av1_clamp_coord_add(y0, y, ph);
        const uint8_t *srow = src + sy * rstride;
        uint8_t *drow = dst.data + y * dst_stride;
        for (int64_t x = 0; x < bw; x++) {
            drow[x] = srow[av1_clamp_coord_add(x0, x, pw)];
        }
    }
}

void ktv_av1_mt_emu_edge_u16(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t bw, int64_t bh, int64_t pw, int64_t ph, int64_t x0, int64_t y0,
    ktv_u16_rw dst, int64_t dst_stride, int32_t bd) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || ref_slot < 0 || pl < 0 || pl > 2 || bd < 1 || bd > 16) return;
    if (!dst.data || pw <= 0 || ph <= 0 || !ktv_plane_bounds_ok(dst.len, 0, dst_stride, bw, bh)) return;
    __atomic_thread_fence(__ATOMIC_ACQUIRE);
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use) return;
    const uint16_t *rbase = (pl == 0) ? c->pool_y16 : ((pl == 1) ? c->pool_u16 : c->pool_v16);
    int64_t rlen = (pl == 0) ? c->pool_y16_len : ((pl == 1) ? c->pool_u16_len : c->pool_v16_len);
    int64_t rcap = (pl == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t rstride = (pl == 0) ? c->y_stride : c->uv_stride;
    int64_t ro = 0;
    if (!rbase || rcap <= 0 || !ktv_mul_i64_ok(ref_slot, rcap, &ro)) return;
    if (!ktv_plane_bounds_ok(rlen, ro, rstride, pw, ph)) return;
    const uint16_t *src = rbase + ro;
    uint16_t mask = (uint16_t)((1u << (uint32_t)bd) - 1u);

    if (x0 >= 0 && y0 >= 0 && bw <= pw - x0 && bh <= ph - y0) {
        for (int64_t y = 0; y < bh; y++) {
            const uint16_t *srow = src + (y0 + y) * rstride + x0;
            uint16_t *drow = dst.data + y * dst_stride;
            for (int64_t x = 0; x < bw; x++) drow[x] = srow[x] & mask;
        }
        return;
    }
    for (int64_t y = 0; y < bh; y++) {
        int64_t sy = av1_clamp_coord_add(y0, y, ph);
        const uint16_t *srow = src + sy * rstride;
        uint16_t *drow = dst.data + y * dst_stride;
        for (int64_t x = 0; x < bw; x++) {
            drow[x] = srow[av1_clamp_coord_add(x0, x, pw)] & mask;
        }
    }
}

void ktv_av1_mt_commit_tile_rect_u8(
    int64_t id, int32_t pl, ktv_bytes_ro src, int64_t src_base, int64_t src_stride,
    int64_t x0, int64_t y0, int64_t w, int64_t h) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || pl < 0 || pl > 2 || !src.data || w <= 0 || h <= 0) return;
    if (x0 < 0 || y0 < 0 || src_base < 0 || src_stride <= 0) return;
    int64_t sx0 = 0, s_off = 0, x0w = 0;
    if (!ktv_add_i64_ok(x0, w, &x0w) || src_stride < x0w) return;
    if (!ktv_mul_i64_ok(y0, src_stride, &sx0) || !ktv_add_i64_ok(sx0, x0, &sx0) ||
        !ktv_add_i64_ok(src_base, sx0, &s_off)) return;
    if (!ktv_plane_bounds_ok(src.len, s_off, src_stride, w, h)) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use) return;
    uint8_t *dst = (pl == 0) ? c->dst_y : ((pl == 1) ? c->dst_u : c->dst_v);
    int64_t dstride = (pl == 0) ? c->y_stride : c->uv_stride;
    int64_t dcap = (pl == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t d_off = 0;
    if (!dst || dstride < x0w || !ktv_mul_i64_ok(y0, dstride, &d_off) || !ktv_add_i64_ok(d_off, x0, &d_off)) return;
    if (!ktv_plane_bounds_ok(dcap, d_off, dstride, w, h)) return;
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst + (y0 + r) * dstride + x0, src.data + src_base + (y0 + r) * src_stride + x0, (size_t)w);
    }
}

void ktv_av1_mt_commit_tile_rect_u16(
    int64_t id, int32_t pl, ktv_u16_ro src, int64_t src_base, int64_t src_stride,
    int64_t x0, int64_t y0, int64_t w, int64_t h) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || pl < 0 || pl > 2 || !src.data || w <= 0 || h <= 0) return;
    if (x0 < 0 || y0 < 0 || src_base < 0 || src_stride <= 0) return;
    int64_t sx0 = 0, s_off = 0, x0w = 0;
    if (!ktv_add_i64_ok(x0, w, &x0w) || src_stride < x0w) return;
    if (!ktv_mul_i64_ok(y0, src_stride, &sx0) || !ktv_add_i64_ok(sx0, x0, &sx0) ||
        !ktv_add_i64_ok(src_base, sx0, &s_off)) return;
    if (!ktv_plane_bounds_ok(src.len, s_off, src_stride, w, h)) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use) return;
    uint16_t *dst = (pl == 0) ? c->dst_y16 : ((pl == 1) ? c->dst_u16 : c->dst_v16);
    int64_t dstride = (pl == 0) ? c->y_stride : c->uv_stride;
    int64_t dcap = (pl == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t d_off = 0;
    if (!dst || dstride < x0w || !ktv_mul_i64_ok(y0, dstride, &d_off) || !ktv_add_i64_ok(d_off, x0, &d_off)) return;
    if (!ktv_plane_bounds_ok(dcap, d_off, dstride, w, h)) return;
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst + (y0 + r) * dstride + x0, src.data + src_base + (y0 + r) * src_stride + x0, (size_t)w * sizeof(uint16_t));
    }
}

// ============================================================================
// 2. 8-Tap Subpel Convolve (8-bit & 10-bit, Put & Prep)
// ============================================================================

static const int8_t AV1_MC_SUBPEL_FILTERS_C[720] = {
    0, 1, -3, 63, 4, -1, 0, 0, 0, 1, -5, 61, 9, -2, 0, 0,
    0, 1, -6, 58, 14, -4, 1, 0, 0, 1, -7, 55, 19, -5, 1, 0,
    0, 1, -7, 51, 24, -6, 1, 0, 0, 1, -8, 47, 29, -6, 1, 0,
    0, 1, -7, 42, 33, -6, 1, 0, 0, 1, -7, 38, 38, -7, 1, 0,
    0, 1, -6, 33, 42, -7, 1, 0, 0, 1, -6, 29, 47, -8, 1, 0,
    0, 1, -6, 24, 51, -7, 1, 0, 0, 1, -5, 19, 55, -7, 1, 0,
    0, 1, -4, 14, 58, -6, 1, 0, 0, 0, -2, 9, 61, -5, 1, 0,
    0, 0, -1, 4, 63, -3, 1, 0, 0, 1, 14, 31, 17, 1, 0, 0,
    0, 0, 13, 31, 18, 2, 0, 0, 0, 0, 11, 31, 20, 2, 0, 0,
    0, 0, 10, 30, 21, 3, 0, 0, 0, 0, 9, 29, 22, 4, 0, 0,
    0, 0, 8, 28, 23, 5, 0, 0, 0, -1, 8, 27, 24, 6, 0, 0,
    0, -1, 7, 26, 26, 7, -1, 0, 0, 0, 6, 24, 27, 8, -1, 0,
    0, 0, 5, 23, 28, 8, 0, 0, 0, 0, 4, 22, 29, 9, 0, 0,
    0, 0, 3, 21, 30, 10, 0, 0, 0, 0, 2, 20, 31, 11, 0, 0,
    0, 0, 2, 18, 31, 13, 0, 0, 0, 0, 1, 17, 31, 14, 1, 0,
    -1, 1, -3, 63, 4, -1, 1, 0, -1, 3, -6, 62, 8, -3, 2, -1,
    -1, 4, -9, 60, 13, -5, 3, -1, -2, 5, -11, 58, 19, -7, 3, -1,
    -2, 5, -11, 54, 24, -9, 4, -1, -2, 5, -12, 50, 30, -10, 4, -1,
    -2, 5, -12, 45, 35, -11, 5, -1, -2, 6, -12, 40, 40, -12, 6, -2,
    -1, 5, -11, 35, 45, -12, 5, -2, -1, 4, -10, 30, 50, -12, 5, -2,
    -1, 4, -9, 24, 54, -11, 5, -2, -1, 3, -7, 19, 58, -11, 5, -2,
    -1, 3, -5, 13, 60, -9, 4, -1, -1, 2, -3, 8, 62, -6, 3, -1,
    0, 1, -1, 4, 63, -3, 1, -1, 0, 0, -2, 63, 4, -1, 0, 0,
    0, 0, -4, 61, 9, -2, 0, 0, 0, 0, -5, 58, 14, -3, 0, 0,
    0, 0, -6, 55, 19, -4, 0, 0, 0, 0, -6, 51, 24, -5, 0, 0,
    0, 0, -7, 47, 29, -5, 0, 0, 0, 0, -6, 42, 33, -5, 0, 0,
    0, 0, -6, 38, 38, -6, 0, 0, 0, 0, -5, 33, 42, -6, 0, 0,
    0, 0, -5, 29, 47, -7, 0, 0, 0, 0, -5, 24, 51, -6, 0, 0,
    0, 0, -4, 19, 55, -6, 0, 0, 0, 0, -3, 14, 58, -5, 0, 0,
    0, 0, -2, 9, 61, -4, 0, 0, 0, 0, -1, 4, 63, -2, 0, 0,
    0, 0, 15, 31, 17, 1, 0, 0, 0, 0, 13, 31, 18, 2, 0, 0,
    0, 0, 11, 31, 20, 2, 0, 0, 0, 0, 10, 30, 21, 3, 0, 0,
    0, 0, 9, 29, 22, 4, 0, 0, 0, 0, 8, 28, 23, 5, 0, 0,
    0, 0, 7, 27, 24, 6, 0, 0, 0, 0, 6, 26, 26, 6, 0, 0,
    0, 0, 6, 24, 27, 7, 0, 0, 0, 0, 5, 23, 28, 8, 0, 0,
    0, 0, 4, 22, 29, 9, 0, 0, 0, 0, 3, 21, 30, 10, 0, 0,
    0, 0, 2, 20, 31, 11, 0, 0, 0, 0, 2, 18, 31, 13, 0, 0,
    0, 0, 1, 17, 31, 15, 0, 0, 0, 0, 0, 60, 4, 0, 0, 0,
    0, 0, 0, 56, 8, 0, 0, 0, 0, 0, 0, 52, 12, 0, 0, 0,
    0, 0, 0, 48, 16, 0, 0, 0, 0, 0, 0, 44, 20, 0, 0, 0,
    0, 0, 0, 40, 24, 0, 0, 0, 0, 0, 0, 36, 28, 0, 0, 0,
    0, 0, 0, 32, 32, 0, 0, 0, 0, 0, 0, 28, 36, 0, 0, 0,
    0, 0, 0, 24, 40, 0, 0, 0, 0, 0, 0, 20, 44, 0, 0, 0,
    0, 0, 0, 16, 48, 0, 0, 0, 0, 0, 0, 12, 52, 0, 0, 0,
    0, 0, 0, 8, 56, 0, 0, 0, 0, 0, 0, 4, 60, 0, 0, 0,
};

static inline int32_t tap8_u8_scalar(const uint8_t *p, int64_t s, const int8_t *f) {
    return f[0] * p[-3 * s] + f[1] * p[-2 * s] + f[2] * p[-s] + f[3] * p[0] +
           f[4] * p[s] + f[5] * p[2 * s] + f[6] * p[3 * s] + f[7] * p[4 * s];
}

static inline int32_t tap8_i16_scalar(const int16_t *p, int64_t s, const int8_t *f) {
    return f[0] * p[-3 * s] + f[1] * p[-2 * s] + f[2] * p[-s] + f[3] * p[0] +
           f[4] * p[s] + f[5] * p[2 * s] + f[6] * p[3 * s] + f[7] * p[4 * s];
}

static inline int32_t tap8_u16_scalar(const uint16_t *p, int64_t s, const int8_t *f) {
    return f[0] * (int32_t)p[-3 * s] + f[1] * (int32_t)p[-2 * s] + f[2] * (int32_t)p[-s] + f[3] * (int32_t)p[0] +
           f[4] * (int32_t)p[s] + f[5] * (int32_t)p[2 * s] + f[6] * (int32_t)p[3 * s] + f[7] * (int32_t)p[4 * s];
}

KTV_TARGET_AVX2 static void mc_horiz_u8_to_i16_avx2(
    int16_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    const __m256i f01 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[0] | ((uint16_t)(uint8_t)f[1] << 8)));
    const __m256i f23 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[2] | ((uint16_t)(uint8_t)f[3] << 8)));
    const __m256i f45 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[4] | ((uint16_t)(uint8_t)f[5] << 8)));
    const __m256i f67 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[6] | ((uint16_t)(uint8_t)f[7] << 8)));
    const __m256i rnd = _mm256_set1_epi32(2);
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *s = src + y * src_stride - 3;
        int16_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s + x));
            __m128i p1 = _mm_loadu_si128((const __m128i *)(s + x + 1));
            __m128i p2 = _mm_loadu_si128((const __m128i *)(s + x + 2));
            __m128i p3 = _mm_loadu_si128((const __m128i *)(s + x + 3));
            __m128i p4 = _mm_loadu_si128((const __m128i *)(s + x + 4));
            __m128i p5 = _mm_loadu_si128((const __m128i *)(s + x + 5));
            __m128i p6 = _mm_loadu_si128((const __m128i *)(s + x + 6));
            __m128i p7 = _mm_loadu_si128((const __m128i *)(s + x + 7));
            // Use maddubs on 16 bytes directly for exact 8-bit x signed-8-bit
            __m256i u01 = _mm256_set_m128i(_mm_unpackhi_epi8(p0, p1), _mm_unpacklo_epi8(p0, p1));
            __m256i u23 = _mm256_set_m128i(_mm_unpackhi_epi8(p2, p3), _mm_unpacklo_epi8(p2, p3));
            __m256i u45 = _mm256_set_m128i(_mm_unpackhi_epi8(p4, p5), _mm_unpacklo_epi8(p4, p5));
            __m256i u67 = _mm256_set_m128i(_mm_unpackhi_epi8(p6, p7), _mm_unpacklo_epi8(p6, p7));
            __m256i s01 = _mm256_maddubs_epi16(u01, f01);
            __m256i s23 = _mm256_maddubs_epi16(u23, f23);
            __m256i s45 = _mm256_maddubs_epi16(u45, f45);
            __m256i s67 = _mm256_maddubs_epi16(u67, f67);
            __m256i lo = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_cvtepi16_epi32(_mm256_castsi256_si128(s01)),
                                 _mm256_cvtepi16_epi32(_mm256_castsi256_si128(s23))),
                _mm256_add_epi32(_mm256_cvtepi16_epi32(_mm256_castsi256_si128(s45)),
                                 _mm256_cvtepi16_epi32(_mm256_castsi256_si128(s67))));
            __m256i hi = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_cvtepi16_epi32(_mm256_extracti128_si256(s01, 1)),
                                 _mm256_cvtepi16_epi32(_mm256_extracti128_si256(s23, 1))),
                _mm256_add_epi32(_mm256_cvtepi16_epi32(_mm256_extracti128_si256(s45, 1)),
                                 _mm256_cvtepi16_epi32(_mm256_extracti128_si256(s67, 1))));
            lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 2);
            hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 2);
            __m256i packed = _mm256_packs_epi32(lo, hi);
            packed = _mm256_permute4x64_epi64(packed, 0xD8);
            _mm256_storeu_si256((__m256i *)(d + x), packed);
        }
        for (; x < w; x++) {
            d[x] = (int16_t)((tap8_u8_scalar(src + y * src_stride + x, 1, f) + 2) >> 2);
        }
    }
}

KTV_TARGET_AVX2 static void mc_vert_i16_to_u8_avx2(
    uint8_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    const __m256i f01 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[0] | ((uint32_t)(uint16_t)(int16_t)f[1] << 16)));
    const __m256i f23 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[2] | ((uint32_t)(uint16_t)(int16_t)f[3] << 16)));
    const __m256i f45 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[4] | ((uint32_t)(uint16_t)(int16_t)f[5] << 16)));
    const __m256i f67 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[6] | ((uint32_t)(uint16_t)(int16_t)f[7] << 16)));
    const __m256i rnd = _mm256_set1_epi32(512);
    for (int64_t y = 0; y < h; y++) {
        const int16_t *s = src + y * src_stride;
        uint8_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i r0 = _mm256_loadu_si256((const __m256i *)(s - 3 * src_stride + x));
            __m256i r1 = _mm256_loadu_si256((const __m256i *)(s - 2 * src_stride + x));
            __m256i r2 = _mm256_loadu_si256((const __m256i *)(s - 1 * src_stride + x));
            __m256i r3 = _mm256_loadu_si256((const __m256i *)(s + 0 * src_stride + x));
            __m256i r4 = _mm256_loadu_si256((const __m256i *)(s + 1 * src_stride + x));
            __m256i r5 = _mm256_loadu_si256((const __m256i *)(s + 2 * src_stride + x));
            __m256i r6 = _mm256_loadu_si256((const __m256i *)(s + 3 * src_stride + x));
            __m256i r7 = _mm256_loadu_si256((const __m256i *)(s + 4 * src_stride + x));
            __m256i lo = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(r0, r1), f01),
                                 _mm256_madd_epi16(_mm256_unpacklo_epi16(r2, r3), f23)),
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(r4, r5), f45),
                                 _mm256_madd_epi16(_mm256_unpacklo_epi16(r6, r7), f67)));
            __m256i hi = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(r0, r1), f01),
                                 _mm256_madd_epi16(_mm256_unpackhi_epi16(r2, r3), f23)),
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(r4, r5), f45),
                                 _mm256_madd_epi16(_mm256_unpackhi_epi16(r6, r7), f67)));
            lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 10);
            hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 10);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            __m128i p8 = _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1));
            _mm_storeu_si128((__m128i *)(d + x), p8);
        }
        for (; x < w; x++) {
            d[x] = av1_clamp_u8((tap8_i16_scalar(s + x, src_stride, f) + 512) >> 10);
        }
    }
}

KTV_TARGET_AVX2 static void mc_1d_u8_to_u8_avx2(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val) {
    if (tap_s == 1) {
        const __m256i f01 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[0] | ((uint16_t)(uint8_t)f[1] << 8)));
        const __m256i f23 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[2] | ((uint16_t)(uint8_t)f[3] << 8)));
        const __m256i f45 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[4] | ((uint16_t)(uint8_t)f[5] << 8)));
        const __m256i f67 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[6] | ((uint16_t)(uint8_t)f[7] << 8)));
        const __m256i rnd = _mm256_set1_epi32(rnd_val);
        for (int64_t y = 0; y < h; y++) {
            const uint8_t *s = src + y * src_stride - 3;
            uint8_t *d = dst + y * dst_stride;
            int64_t x = 0;
            for (; x + 16 <= w; x += 16) {
                __m128i p0 = _mm_loadu_si128((const __m128i *)(s + x));
                __m128i p1 = _mm_loadu_si128((const __m128i *)(s + x + 1));
                __m128i p2 = _mm_loadu_si128((const __m128i *)(s + x + 2));
                __m128i p3 = _mm_loadu_si128((const __m128i *)(s + x + 3));
                __m128i p4 = _mm_loadu_si128((const __m128i *)(s + x + 4));
                __m128i p5 = _mm_loadu_si128((const __m128i *)(s + x + 5));
                __m128i p6 = _mm_loadu_si128((const __m128i *)(s + x + 6));
                __m128i p7 = _mm_loadu_si128((const __m128i *)(s + x + 7));
                __m256i s01 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p0, p1), _mm_unpacklo_epi8(p0, p1)), f01);
                __m256i s23 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p2, p3), _mm_unpacklo_epi8(p2, p3)), f23);
                __m256i s45 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p4, p5), _mm_unpacklo_epi8(p4, p5)), f45);
                __m256i s67 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p6, p7), _mm_unpacklo_epi8(p6, p7)), f67);
                __m256i lo = _mm256_add_epi32(
                    _mm256_add_epi32(_mm256_cvtepi16_epi32(_mm256_castsi256_si128(s01)),
                                     _mm256_cvtepi16_epi32(_mm256_castsi256_si128(s23))),
                    _mm256_add_epi32(_mm256_cvtepi16_epi32(_mm256_castsi256_si128(s45)),
                                     _mm256_cvtepi16_epi32(_mm256_castsi256_si128(s67))));
                __m256i hi = _mm256_add_epi32(
                    _mm256_add_epi32(_mm256_cvtepi16_epi32(_mm256_extracti128_si256(s01, 1)),
                                     _mm256_cvtepi16_epi32(_mm256_extracti128_si256(s23, 1))),
                    _mm256_add_epi32(_mm256_cvtepi16_epi32(_mm256_extracti128_si256(s45, 1)),
                                     _mm256_cvtepi16_epi32(_mm256_extracti128_si256(s67, 1))));
                lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 6);
                hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 6);
                __m256i p16 = _mm256_packs_epi32(lo, hi);
                p16 = _mm256_permute4x64_epi64(p16, 0xD8);
                _mm_storeu_si128((__m128i *)(d + x), _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
            }
            for (; x < w; x++) {
                d[x] = av1_clamp_u8((tap8_u8_scalar(src + y * src_stride + x, 1, f) + rnd_val) >> 6);
            }
        }
        return;
    }
    const __m256i f01 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[0] | ((uint32_t)(uint16_t)(int16_t)f[1] << 16)));
    const __m256i f23 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[2] | ((uint32_t)(uint16_t)(int16_t)f[3] << 16)));
    const __m256i f45 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[4] | ((uint32_t)(uint16_t)(int16_t)f[5] << 16)));
    const __m256i f67 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[6] | ((uint32_t)(uint16_t)(int16_t)f[7] << 16)));
    const __m256i rnd = _mm256_set1_epi32(rnd_val);
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *s = src + y * src_stride;
        uint8_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i r0 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(s - 3 * tap_s + x)));
            __m256i r1 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(s - 2 * tap_s + x)));
            __m256i r2 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(s - 1 * tap_s + x)));
            __m256i r3 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(s + 0 * tap_s + x)));
            __m256i r4 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(s + 1 * tap_s + x)));
            __m256i r5 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(s + 2 * tap_s + x)));
            __m256i r6 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(s + 3 * tap_s + x)));
            __m256i r7 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(s + 4 * tap_s + x)));
            __m256i lo = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(r0, r1), f01),
                                 _mm256_madd_epi16(_mm256_unpacklo_epi16(r2, r3), f23)),
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(r4, r5), f45),
                                 _mm256_madd_epi16(_mm256_unpacklo_epi16(r6, r7), f67)));
            __m256i hi = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(r0, r1), f01),
                                 _mm256_madd_epi16(_mm256_unpackhi_epi16(r2, r3), f23)),
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(r4, r5), f45),
                                 _mm256_madd_epi16(_mm256_unpackhi_epi16(r6, r7), f67)));
            lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 6);
            hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 6);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            _mm_storeu_si128((__m128i *)(d + x), _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
        }
        for (; x < w; x++) {
            d[x] = av1_clamp_u8((tap8_u8_scalar(s + x, tap_s, f) + rnd_val) >> 6);
        }
    }
}

void ktv_av1_mc_put_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    ktv_bytes_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid) {
    if (!dst.data || !src.data) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    if (!av1_mc_src_bounds_ok(src.len, src_off, src_stride, w, h, fh_off, fv_off)) return;
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    uint8_t *d = dst.data + dst_off;
    const uint8_t *s = src.data + src_off;
    if (fh_off >= 0 && fv_off >= 0) {
        if (!mid.data || (h + 7) * 128 > mid.len || w > 128) return;
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
        if (use_avx2 && w >= 16) {
            mc_horiz_u8_to_i16_avx2(mid.data, 128, s - 3 * src_stride, src_stride, w, h + 7, fh);
            mc_vert_i16_to_u8_avx2(d, dst_stride, mid.data + 3 * 128, 128, w, h, fv);
        } else {
            for (int64_t y = 0; y < h + 7; y++) {
                const uint8_t *sr = s + (y - 3) * src_stride;
                int16_t *mr = mid.data + y * 128;
                for (int64_t x = 0; x < w; x++) mr[x] = (int16_t)((tap8_u8_scalar(sr + x, 1, fh) + 2) >> 2);
            }
            for (int64_t y = 0; y < h; y++) {
                const int16_t *mr = mid.data + (y + 3) * 128;
                uint8_t *dr = d + y * dst_stride;
                for (int64_t x = 0; x < w; x++) dr[x] = av1_clamp_u8((tap8_i16_scalar(mr + x, 128, fv) + 512) >> 10);
            }
        }
    } else if (fh_off >= 0 || fv_off >= 0) {
        const int8_t *f = AV1_MC_SUBPEL_FILTERS_C + (fh_off >= 0 ? fh_off : fv_off);
        int64_t tap_s = (fh_off >= 0) ? 1 : src_stride;
        int32_t rnd = (fh_off >= 0) ? 34 : 32;
        if (use_avx2 && w >= 16) {
            mc_1d_u8_to_u8_avx2(d, dst_stride, s, src_stride, w, h, f, tap_s, rnd);
        } else {
            for (int64_t y = 0; y < h; y++) {
                const uint8_t *sr = s + y * src_stride;
                uint8_t *dr = d + y * dst_stride;
                for (int64_t x = 0; x < w; x++) dr[x] = av1_clamp_u8((tap8_u8_scalar(sr + x, tap_s, f) + rnd) >> 6);
            }
        }
    } else {
        for (int64_t y = 0; y < h; y++) memcpy(d + y * dst_stride, s + y * src_stride, (size_t)w);
    }
}

void ktv_av1_mc_prep_u8(
    ktv_i16_rw tmp, ktv_bytes_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid) {
    if (!tmp.data || !src.data) return;
    if (!av1_mc_src_bounds_ok(src.len, src_off, src_stride, w, h, fh_off, fv_off)) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, w, w, h)) return;
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    const uint8_t *s = src.data + src_off;
    if (fh_off >= 0 && fv_off >= 0) {
        if (!mid.data || (h + 7) * 128 > mid.len || w > 128) return;
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
        if (use_avx2 && w >= 16) {
            mc_horiz_u8_to_i16_avx2(mid.data, 128, s - 3 * src_stride, src_stride, w, h + 7, fh);
        } else {
            for (int64_t y = 0; y < h + 7; y++) {
                const uint8_t *sr = s + (y - 3) * src_stride;
                int16_t *mr = mid.data + y * 128;
                for (int64_t x = 0; x < w; x++) mr[x] = (int16_t)((tap8_u8_scalar(sr + x, 1, fh) + 2) >> 2);
            }
        }
        for (int64_t y = 0; y < h; y++) {
            const int16_t *mr = mid.data + (y + 3) * 128;
            int16_t *tr = tmp.data + y * w;
            for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)((tap8_i16_scalar(mr + x, 128, fv) + 32) >> 6);
        }
    } else if (fh_off >= 0) {
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
        if (use_avx2 && w >= 16) {
            mc_horiz_u8_to_i16_avx2(tmp.data, w, s, src_stride, w, h, fh);
        } else {
            for (int64_t y = 0; y < h; y++) {
                const uint8_t *sr = s + y * src_stride;
                int16_t *tr = tmp.data + y * w;
                for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)((tap8_u8_scalar(sr + x, 1, fh) + 2) >> 2);
            }
        }
    } else if (fv_off >= 0) {
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
        for (int64_t y = 0; y < h; y++) {
            const uint8_t *sr = s + y * src_stride;
            int16_t *tr = tmp.data + y * w;
            for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)((tap8_u8_scalar(sr + x, src_stride, fv) + 2) >> 2);
        }
    } else {
        for (int64_t y = 0; y < h; y++) {
            const uint8_t *sr = s + y * src_stride;
            int16_t *tr = tmp.data + y * w;
            for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)((int32_t)sr[x] << 4);
        }
    }
}

KTV_TARGET_AVX2 static void mc_1d_u16_to_u16_avx2(
    uint16_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val, int32_t max_px) {
    const __m256i f01 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[0] | ((uint32_t)(uint16_t)(int16_t)f[1] << 16)));
    const __m256i f23 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[2] | ((uint32_t)(uint16_t)(int16_t)f[3] << 16)));
    const __m256i f45 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[4] | ((uint32_t)(uint16_t)(int16_t)f[5] << 16)));
    const __m256i f67 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[6] | ((uint32_t)(uint16_t)(int16_t)f[7] << 16)));
    const __m256i rnd = _mm256_set1_epi32(rnd_val);
    const __m256i vmax = _mm256_set1_epi32(max_px);
    const __m256i vzero = _mm256_setzero_si256();
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *s = src + y * src_stride;
        uint16_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i r0 = _mm256_loadu_si256((const __m256i *)(s - 3 * tap_s + x));
            __m256i r1 = _mm256_loadu_si256((const __m256i *)(s - 2 * tap_s + x));
            __m256i r2 = _mm256_loadu_si256((const __m256i *)(s - 1 * tap_s + x));
            __m256i r3 = _mm256_loadu_si256((const __m256i *)(s + 0 * tap_s + x));
            __m256i r4 = _mm256_loadu_si256((const __m256i *)(s + 1 * tap_s + x));
            __m256i r5 = _mm256_loadu_si256((const __m256i *)(s + 2 * tap_s + x));
            __m256i r6 = _mm256_loadu_si256((const __m256i *)(s + 3 * tap_s + x));
            __m256i r7 = _mm256_loadu_si256((const __m256i *)(s + 4 * tap_s + x));
            __m256i lo = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(r0, r1), f01),
                                 _mm256_madd_epi16(_mm256_unpacklo_epi16(r2, r3), f23)),
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(r4, r5), f45),
                                 _mm256_madd_epi16(_mm256_unpacklo_epi16(r6, r7), f67)));
            __m256i hi = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(r0, r1), f01),
                                 _mm256_madd_epi16(_mm256_unpackhi_epi16(r2, r3), f23)),
                _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(r4, r5), f45),
                                 _mm256_madd_epi16(_mm256_unpackhi_epi16(r6, r7), f67)));
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 6), vzero), vmax);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 6), vzero), vmax);
            _mm256_storeu_si256((__m256i *)(d + x), _mm256_packus_epi32(lo, hi));
        }
        for (; x < w; x++) {
            d[x] = (uint16_t)av1_iclip((tap8_u16_scalar(s + x, tap_s, f) + rnd_val) >> 6, 0, max_px);
        }
    }
}

void ktv_av1_mc_put_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride,
    ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, int32_t max_px) {
    if (!dst.data || !src.data || max_px < 0) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    if (!av1_mc_src_bounds_ok(src.len, src_off, src_stride, w, h, fh_off, fv_off)) return;
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    uint16_t *d = dst.data + dst_off;
    const uint16_t *s = src.data + src_off;
    if (fh_off >= 0 && fv_off >= 0) {
        if (!mid.data || (h + 7) * 128 > mid.len || w > 128) return;
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
        for (int64_t y = 0; y < h + 7; y++) {
            const uint16_t *sr = s + (y - 3) * src_stride;
            int16_t *mr = mid.data + y * 128;
            for (int64_t x = 0; x < w; x++) mr[x] = (int16_t)((tap8_u16_scalar(sr + x, 1, fh) + 2) >> 2);
        }
        for (int64_t y = 0; y < h; y++) {
            const int16_t *mr = mid.data + (y + 3) * 128;
            uint16_t *dr = d + y * dst_stride;
            for (int64_t x = 0; x < w; x++) dr[x] = (uint16_t)av1_iclip((tap8_i16_scalar(mr + x, 128, fv) + 512) >> 10, 0, max_px);
        }
    } else if (fh_off >= 0 || fv_off >= 0) {
        const int8_t *f = AV1_MC_SUBPEL_FILTERS_C + (fh_off >= 0 ? fh_off : fv_off);
        int64_t tap_s = (fh_off >= 0) ? 1 : src_stride;
        int32_t rnd = (fh_off >= 0) ? 34 : 32;
        if (use_avx2 && w >= 16) {
            mc_1d_u16_to_u16_avx2(d, dst_stride, s, src_stride, w, h, f, tap_s, rnd, max_px);
        } else {
            for (int64_t y = 0; y < h; y++) {
                const uint16_t *sr = s + y * src_stride;
                uint16_t *dr = d + y * dst_stride;
                for (int64_t x = 0; x < w; x++) dr[x] = (uint16_t)av1_iclip((tap8_u16_scalar(sr + x, tap_s, f) + rnd) >> 6, 0, max_px);
            }
        }
    } else {
        for (int64_t y = 0; y < h; y++) {
            const uint16_t *sr = s + y * src_stride;
            uint16_t *dr = d + y * dst_stride;
            for (int64_t x = 0; x < w; x++) dr[x] = (uint16_t)av1_iclip(sr[x], 0, max_px);
        }
    }
}

void ktv_av1_mc_prep_u16(
    ktv_i16_rw tmp, ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, int32_t bias) {
    if (!tmp.data || !src.data) return;
    if (!av1_mc_src_bounds_ok(src.len, src_off, src_stride, w, h, fh_off, fv_off)) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, w, w, h)) return;
    const uint16_t *s = src.data + src_off;
    if (fh_off >= 0 && fv_off >= 0) {
        if (!mid.data || (h + 7) * 128 > mid.len || w > 128) return;
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
        for (int64_t y = 0; y < h + 7; y++) {
            const uint16_t *sr = s + (y - 3) * src_stride;
            int16_t *mr = mid.data + y * 128;
            for (int64_t x = 0; x < w; x++) mr[x] = (int16_t)((tap8_u16_scalar(sr + x, 1, fh) + 2) >> 2);
        }
        for (int64_t y = 0; y < h; y++) {
            const int16_t *mr = mid.data + (y + 3) * 128;
            int16_t *tr = tmp.data + y * w;
            for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)(((tap8_i16_scalar(mr + x, 128, fv) + 32) >> 6) - bias);
        }
    } else if (fh_off >= 0 || fv_off >= 0) {
        const int8_t *f = AV1_MC_SUBPEL_FILTERS_C + (fh_off >= 0 ? fh_off : fv_off);
        int64_t tap_s = (fh_off >= 0) ? 1 : src_stride;
        for (int64_t y = 0; y < h; y++) {
            const uint16_t *sr = s + y * src_stride;
            int16_t *tr = tmp.data + y * w;
            for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)(((tap8_u16_scalar(sr + x, tap_s, f) + 2) >> 2) - bias);
        }
    } else {
        for (int64_t y = 0; y < h; y++) {
            const uint16_t *sr = s + y * src_stride;
            int16_t *tr = tmp.data + y * w;
            for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)(((int32_t)sr[x] << 4) - bias);
        }
    }
}

// ============================================================================
// 3. Inverse Transforms (4x4, 8x8, 16x16, 32x32 DCT/ADST/FLIPADST/IDENTITY)
// ============================================================================

static void dct4_1d(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx) {
    int32_t in0 = c[off], in1 = c[off + s], in2 = c[off + 2 * s], in3 = c[off + 3 * s];
    int32_t t0 = ((in0 + in2) * 181 + 128) >> 8;
    int32_t t1 = ((in0 - in2) * 181 + 128) >> 8;
    int32_t t2 = ((in1 * 1567 - in3 * (3784 - 4096) + 2048) >> 12) - in3;
    int32_t t3 = ((in1 * (3784 - 4096) + in3 * 1567 + 2048) >> 12) + in1;
    c[off] = av1_iclip(t0 + t3, mn, mx);
    c[off + s] = av1_iclip(t1 + t2, mn, mx);
    c[off + 2 * s] = av1_iclip(t1 - t2, mn, mx);
    c[off + 3 * s] = av1_iclip(t0 - t3, mn, mx);
}

static void dct8_1d(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx) {
    dct4_1d(c, off, s * 2, mn, mx);
    int32_t in1 = c[off + s], in3 = c[off + 3 * s], in5 = c[off + 5 * s], in7 = c[off + 7 * s];
    int32_t t4a = ((in1 * 799 - in7 * (4017 - 4096) + 2048) >> 12) - in7;
    int32_t t5a = (in5 * 1703 - in3 * 1138 + 1024) >> 11;
    int32_t t6a = (in5 * 1138 + in3 * 1703 + 1024) >> 11;
    int32_t t7a = ((in1 * (4017 - 4096) + in7 * 799 + 2048) >> 12) + in1;
    int32_t t4 = av1_iclip(t4a + t5a, mn, mx);
    int32_t t5d = av1_iclip(t4a - t5a, mn, mx);
    int32_t t7 = av1_iclip(t7a + t6a, mn, mx);
    int32_t t6d = av1_iclip(t7a - t6a, mn, mx);
    int32_t t5 = ((t6d - t5d) * 181 + 128) >> 8;
    int32_t t6 = ((t6d + t5d) * 181 + 128) >> 8;
    int32_t t0 = c[off], t1 = c[off + 2 * s], t2 = c[off + 4 * s], t3 = c[off + 6 * s];
    c[off] = av1_iclip(t0 + t7, mn, mx);
    c[off + s] = av1_iclip(t1 + t6, mn, mx);
    c[off + 2 * s] = av1_iclip(t2 + t5, mn, mx);
    c[off + 3 * s] = av1_iclip(t3 + t4, mn, mx);
    c[off + 4 * s] = av1_iclip(t3 - t4, mn, mx);
    c[off + 5 * s] = av1_iclip(t2 - t5, mn, mx);
    c[off + 6 * s] = av1_iclip(t1 - t6, mn, mx);
    c[off + 7 * s] = av1_iclip(t0 - t7, mn, mx);
}

static void dct16_1d(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx) {
    dct8_1d(c, off, s * 2, mn, mx);
    int32_t in1 = c[off + s], in3 = c[off + 3 * s], in5 = c[off + 5 * s], in7 = c[off + 7 * s];
    int32_t in9 = c[off + 9 * s], in11 = c[off + 11 * s], in13 = c[off + 13 * s], in15 = c[off + 15 * s];
    int32_t t8a = ((in1 * 401 - in15 * (4076 - 4096) + 2048) >> 12) - in15;
    int32_t t9a = (in9 * 1583 - in7 * 1299 + 1024) >> 11;
    int32_t t10a = ((in5 * 1931 - in11 * (3612 - 4096) + 2048) >> 12) - in11;
    int32_t t11a = ((in13 * (3920 - 4096) - in3 * 1189 + 2048) >> 12) + in13;
    int32_t t12a = ((in13 * 1189 + in3 * (3920 - 4096) + 2048) >> 12) + in3;
    int32_t t13a = ((in5 * (3612 - 4096) + in11 * 1931 + 2048) >> 12) + in5;
    int32_t t14a = (in9 * 1299 + in7 * 1583 + 1024) >> 11;
    int32_t t15a = ((in1 * (4076 - 4096) + in15 * 401 + 2048) >> 12) + in1;
    int32_t t8 = av1_iclip(t8a + t9a, mn, mx), t9 = av1_iclip(t8a - t9a, mn, mx);
    int32_t t10 = av1_iclip(t11a - t10a, mn, mx), t11 = av1_iclip(t11a + t10a, mn, mx);
    int32_t t12 = av1_iclip(t12a + t13a, mn, mx), t13 = av1_iclip(t12a - t13a, mn, mx);
    int32_t t14 = av1_iclip(t15a - t14a, mn, mx), t15 = av1_iclip(t15a + t14a, mn, mx);
    t9a = ((t14 * 1567 - t9 * (3784 - 4096) + 2048) >> 12) - t9;
    t14a = ((t14 * (3784 - 4096) + t9 * 1567 + 2048) >> 12) + t14;
    t10a = ((-(t13 * (3784 - 4096) + t10 * 1567) + 2048) >> 12) - t13;
    t13a = ((t13 * 1567 - t10 * (3784 - 4096) + 2048) >> 12) - t10;
    t8a = av1_iclip(t8 + t11, mn, mx);
    t9 = av1_iclip(t9a + t10a, mn, mx);
    t10 = av1_iclip(t9a - t10a, mn, mx);
    t11a = av1_iclip(t8 - t11, mn, mx);
    t12a = av1_iclip(t15 - t12, mn, mx);
    t13 = av1_iclip(t14a - t13a, mn, mx);
    t14 = av1_iclip(t14a + t13a, mn, mx);
    t15a = av1_iclip(t15 + t12, mn, mx);
    t10a = ((t13 - t10) * 181 + 128) >> 8;
    t13a = ((t13 + t10) * 181 + 128) >> 8;
    t11 = ((t12a - t11a) * 181 + 128) >> 8;
    t12 = ((t12a + t11a) * 181 + 128) >> 8;
    int32_t t0 = c[off], t1 = c[off + 2 * s], t2 = c[off + 4 * s], t3 = c[off + 6 * s];
    int32_t t4 = c[off + 8 * s], t5 = c[off + 10 * s], t6 = c[off + 12 * s], t7 = c[off + 14 * s];
    c[off] = av1_iclip(t0 + t15a, mn, mx); c[off + s] = av1_iclip(t1 + t14, mn, mx);
    c[off + 2 * s] = av1_iclip(t2 + t13a, mn, mx); c[off + 3 * s] = av1_iclip(t3 + t12, mn, mx);
    c[off + 4 * s] = av1_iclip(t4 + t11, mn, mx); c[off + 5 * s] = av1_iclip(t5 + t10a, mn, mx);
    c[off + 6 * s] = av1_iclip(t6 + t9, mn, mx); c[off + 7 * s] = av1_iclip(t7 + t8a, mn, mx);
    c[off + 8 * s] = av1_iclip(t7 - t8a, mn, mx); c[off + 9 * s] = av1_iclip(t6 - t9, mn, mx);
    c[off + 10 * s] = av1_iclip(t5 - t10a, mn, mx); c[off + 11 * s] = av1_iclip(t4 - t11, mn, mx);
    c[off + 12 * s] = av1_iclip(t3 - t12, mn, mx); c[off + 13 * s] = av1_iclip(t2 - t13a, mn, mx);
    c[off + 14 * s] = av1_iclip(t1 - t14, mn, mx); c[off + 15 * s] = av1_iclip(t0 - t15a, mn, mx);
}

static void dct32_1d(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx) {
    dct16_1d(c, off, s * 2, mn, mx);
    int32_t w[16];
    int32_t in1 = c[off + s], in3 = c[off + 3 * s], in5 = c[off + 5 * s], in7 = c[off + 7 * s];
    int32_t in9 = c[off + 9 * s], in11 = c[off + 11 * s], in13 = c[off + 13 * s], in15 = c[off + 15 * s];
    int32_t in17 = c[off + 17 * s], in19 = c[off + 19 * s], in21 = c[off + 21 * s], in23 = c[off + 23 * s];
    int32_t in25 = c[off + 25 * s], in27 = c[off + 27 * s], in29 = c[off + 29 * s], in31 = c[off + 31 * s];
    w[0] = ((in1 * 201 - in31 * (4091 - 4096) + 2048) >> 12) - in31;
    w[1] = ((in17 * (3035 - 4096) - in15 * 2751 + 2048) >> 12) + in17;
    w[2] = ((in9 * 1751 - in23 * (3703 - 4096) + 2048) >> 12) - in23;
    w[3] = ((in25 * (3857 - 4096) - in7 * 1380 + 2048) >> 12) + in25;
    w[4] = ((in5 * 995 - in27 * (3973 - 4096) + 2048) >> 12) - in27;
    w[5] = ((in21 * (3513 - 4096) - in11 * 2106 + 2048) >> 12) + in21;
    w[6] = (in13 * 1220 - in19 * 1645 + 1024) >> 11;
    w[7] = ((in29 * (4052 - 4096) - in3 * 601 + 2048) >> 12) + in29;
    w[8] = ((in29 * 601 + in3 * (4052 - 4096) + 2048) >> 12) + in3;
    w[9] = (in13 * 1645 + in19 * 1220 + 1024) >> 11;
    w[10] = ((in21 * 2106 + in11 * (3513 - 4096) + 2048) >> 12) + in11;
    w[11] = ((in5 * (3973 - 4096) + in27 * 995 + 2048) >> 12) + in5;
    w[12] = ((in25 * 1380 + in7 * (3857 - 4096) + 2048) >> 12) + in7;
    w[13] = ((in9 * (3703 - 4096) + in23 * 1751 + 2048) >> 12) + in9;
    w[14] = ((in17 * 2751 + in15 * (3035 - 4096) + 2048) >> 12) + in15;
    w[15] = ((in1 * (4091 - 4096) + in31 * 201 + 2048) >> 12) + in1;
    for (int p = 0; p < 4; p++) {
        int a = p * 4, b = a + 2;
        int32_t x0 = w[a], x1 = w[a + 1], y0 = w[b], y1 = w[b + 1];
        w[a] = av1_iclip(x0 + x1, mn, mx); w[a + 1] = av1_iclip(x0 - x1, mn, mx);
        w[b] = av1_iclip(y1 - y0, mn, mx); w[b + 1] = av1_iclip(y1 + y0, mn, mx);
    }
    int32_t n1 = ((w[14] * 799 - w[1] * (4017 - 4096) + 2048) >> 12) - w[1];
    int32_t n14 = ((w[14] * (4017 - 4096) + w[1] * 799 + 2048) >> 12) + w[14];
    int32_t n2 = ((-(w[13] * (4017 - 4096) + w[2] * 799) + 2048) >> 12) - w[13];
    int32_t n13 = ((w[13] * 799 - w[2] * (4017 - 4096) + 2048) >> 12) - w[2];
    int32_t n5 = (w[10] * 1703 - w[5] * 1138 + 1024) >> 11;
    int32_t n10 = (w[10] * 1138 + w[5] * 1703 + 1024) >> 11;
    int32_t n6 = (-(w[9] * 1138 + w[6] * 1703) + 1024) >> 11;
    int32_t n9 = (w[9] * 1703 - w[6] * 1138 + 1024) >> 11;
    w[1] = n1; w[14] = n14; w[2] = n2; w[13] = n13;
    w[5] = n5; w[10] = n10; w[6] = n6; w[9] = n9;
    for (int q = 0; q < 4; q++) {
        int base = q * 4, rev = (q & 1) != 0;
        for (int i = 0; i < 2; i++) {
            int32_t a = w[base + i], b = w[base + 3 - i];
            w[base + i] = av1_iclip(rev ? (b - a) : (a + b), mn, mx);
            w[base + 3 - i] = av1_iclip(rev ? (b + a) : (a - b), mn, mx);
        }
    }
    n2 = ((w[13] * 1567 - w[2] * (3784 - 4096) + 2048) >> 12) - w[2];
    n13 = ((w[13] * (3784 - 4096) + w[2] * 1567 + 2048) >> 12) + w[13];
    int32_t n3 = ((w[12] * 1567 - w[3] * (3784 - 4096) + 2048) >> 12) - w[3];
    int32_t n12 = ((w[12] * (3784 - 4096) + w[3] * 1567 + 2048) >> 12) + w[12];
    int32_t n4 = ((-(w[11] * (3784 - 4096) + w[4] * 1567) + 2048) >> 12) - w[11];
    int32_t n11 = ((w[11] * 1567 - w[4] * (3784 - 4096) + 2048) >> 12) - w[4];
    n5 = ((-(w[10] * (3784 - 4096) + w[5] * 1567) + 2048) >> 12) - w[10];
    n10 = ((w[10] * 1567 - w[5] * (3784 - 4096) + 2048) >> 12) - w[5];
    w[2] = n2; w[13] = n13; w[3] = n3; w[12] = n12;
    w[4] = n4; w[11] = n11; w[5] = n5; w[10] = n10;
    for (int i = 0; i < 4; i++) {
        int32_t a = w[i], b = w[7 - i], c0 = w[8 + i], c1 = w[15 - i];
        w[i] = av1_iclip(a + b, mn, mx); w[7 - i] = av1_iclip(a - b, mn, mx);
        w[8 + i] = av1_iclip(c1 - c0, mn, mx); w[15 - i] = av1_iclip(c1 + c0, mn, mx);
    }
    for (int i = 0; i < 4; i++) {
        int idx = 4 + i;
        int32_t a = w[idx], b = w[15 - idx];
        w[idx] = ((b - a) * 181 + 128) >> 8;
        w[15 - idx] = ((b + a) * 181 + 128) >> 8;
    }
    int32_t even[16];
    for (int k = 0; k < 16; k++) even[k] = c[off + 2 * k * s];
    for (int k = 0; k < 16; k++) {
        c[off + k * s] = av1_iclip(even[k] + w[15 - k], mn, mx);
        c[off + (31 - k) * s] = av1_iclip(even[k] - w[15 - k], mn, mx);
    }
}

static void adst4_1d(int32_t *c, int64_t off, int64_t s, int64_t out_off, int64_t os) {
    int32_t in0 = c[off], in1 = c[off + s], in2 = c[off + 2 * s], in3 = c[off + 3 * s];
    c[out_off] = ((1321 * in0 + (3803 - 4096) * in2 + (2482 - 4096) * in3 + (3344 - 4096) * in1 + 2048) >> 12) + in2 + in3 + in1;
    c[out_off + os] = (((2482 - 4096) * in0 - 1321 * in2 - (3803 - 4096) * in3 + (3344 - 4096) * in1 + 2048) >> 12) + in0 - in3 + in1;
    c[out_off + 2 * os] = (209 * (in0 - in2 + in3) + 128) >> 8;
    c[out_off + 3 * os] = (((3803 - 4096) * in0 + (2482 - 4096) * in2 - 1321 * in3 - (3344 - 4096) * in1 + 2048) >> 12) + in0 + in2 - in1;
}

static void adst8_1d(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx, int64_t out_off, int64_t os) {
    int32_t in0 = c[off], in1 = c[off + s], in2 = c[off + 2 * s], in3 = c[off + 3 * s];
    int32_t in4 = c[off + 4 * s], in5 = c[off + 5 * s], in6 = c[off + 6 * s], in7 = c[off + 7 * s];
    int32_t t0a = (((4076 - 4096) * in7 + 401 * in0 + 2048) >> 12) + in7;
    int32_t t1a = ((401 * in7 - (4076 - 4096) * in0 + 2048) >> 12) - in0;
    int32_t t2a = (((3612 - 4096) * in5 + 1931 * in2 + 2048) >> 12) + in5;
    int32_t t3a = ((1931 * in5 - (3612 - 4096) * in2 + 2048) >> 12) - in2;
    int32_t t4a = (1299 * in3 + 1583 * in4 + 1024) >> 11;
    int32_t t5a = (1583 * in3 - 1299 * in4 + 1024) >> 11;
    int32_t t6a = ((1189 * in1 + (3920 - 4096) * in6 + 2048) >> 12) + in6;
    int32_t t7a = (((3920 - 4096) * in1 - 1189 * in6 + 2048) >> 12) + in1;
    int32_t t0 = av1_iclip(t0a + t4a, mn, mx), t1 = av1_iclip(t1a + t5a, mn, mx);
    int32_t t2 = av1_iclip(t2a + t6a, mn, mx), t3 = av1_iclip(t3a + t7a, mn, mx);
    int32_t t4 = av1_iclip(t0a - t4a, mn, mx), t5 = av1_iclip(t1a - t5a, mn, mx);
    int32_t t6 = av1_iclip(t2a - t6a, mn, mx), t7 = av1_iclip(t3a - t7a, mn, mx);
    t4a = (((3784 - 4096) * t4 + 1567 * t5 + 2048) >> 12) + t4;
    t5a = ((1567 * t4 - (3784 - 4096) * t5 + 2048) >> 12) - t5;
    t6a = (((3784 - 4096) * t7 - 1567 * t6 + 2048) >> 12) + t7;
    t7a = ((1567 * t7 + (3784 - 4096) * t6 + 2048) >> 12) + t6;
    c[out_off] = av1_iclip(t0 + t2, mn, mx); c[out_off + 7 * os] = -av1_iclip(t1 + t3, mn, mx);
    t2 = av1_iclip(t0 - t2, mn, mx); t3 = av1_iclip(t1 - t3, mn, mx);
    c[out_off + os] = -av1_iclip(t4a + t6a, mn, mx); c[out_off + 6 * os] = av1_iclip(t5a + t7a, mn, mx);
    int32_t t6o = av1_iclip(t4a - t6a, mn, mx), t7o = av1_iclip(t5a - t7a, mn, mx);
    c[out_off + 3 * os] = -(((t2 + t3) * 181 + 128) >> 8);
    c[out_off + 4 * os] = ((t2 - t3) * 181 + 128) >> 8;
    c[out_off + 2 * os] = ((t6o + t7o) * 181 + 128) >> 8;
    c[out_off + 5 * os] = -(((t6o - t7o) * 181 + 128) >> 8);
}

static void adst16_1d(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx, int64_t out_off, int64_t os) {
    int32_t w[16];
    int32_t in0 = c[off], in1 = c[off + s], in2 = c[off + 2 * s], in3 = c[off + 3 * s];
    int32_t in4 = c[off + 4 * s], in5 = c[off + 5 * s], in6 = c[off + 6 * s], in7 = c[off + 7 * s];
    int32_t in8 = c[off + 8 * s], in9 = c[off + 9 * s], in10 = c[off + 10 * s], in11 = c[off + 11 * s];
    int32_t in12 = c[off + 12 * s], in13 = c[off + 13 * s], in14 = c[off + 14 * s], in15 = c[off + 15 * s];
    w[0] = ((in15 * (4091 - 4096) + in0 * 201 + 2048) >> 12) + in15;
    w[1] = ((in15 * 201 - in0 * (4091 - 4096) + 2048) >> 12) - in0;
    w[2] = ((in13 * (3973 - 4096) + in2 * 995 + 2048) >> 12) + in13;
    w[3] = ((in13 * 995 - in2 * (3973 - 4096) + 2048) >> 12) - in2;
    w[4] = ((in11 * (3703 - 4096) + in4 * 1751 + 2048) >> 12) + in11;
    w[5] = ((in11 * 1751 - in4 * (3703 - 4096) + 2048) >> 12) - in4;
    w[6] = (in9 * 1645 + in6 * 1220 + 1024) >> 11;
    w[7] = (in9 * 1220 - in6 * 1645 + 1024) >> 11;
    w[8] = ((in7 * 2751 + in8 * (3035 - 4096) + 2048) >> 12) + in8;
    w[9] = ((in7 * (3035 - 4096) - in8 * 2751 + 2048) >> 12) + in7;
    w[10] = ((in5 * 2106 + in10 * (3513 - 4096) + 2048) >> 12) + in10;
    w[11] = ((in5 * (3513 - 4096) - in10 * 2106 + 2048) >> 12) + in5;
    w[12] = ((in3 * 1380 + in12 * (3857 - 4096) + 2048) >> 12) + in12;
    w[13] = ((in3 * (3857 - 4096) - in12 * 1380 + 2048) >> 12) + in3;
    w[14] = ((in1 * 601 + in14 * (4052 - 4096) + 2048) >> 12) + in14;
    w[15] = ((in1 * (4052 - 4096) - in14 * 601 + 2048) >> 12) + in1;
    for (int k = 0; k < 8; k++) {
        int32_t a = w[k], b = w[8 + k];
        w[k] = av1_iclip(a + b, mn, mx); w[8 + k] = av1_iclip(a - b, mn, mx);
    }
    int32_t t8 = ((w[8] * (4017 - 4096) + w[9] * 799 + 2048) >> 12) + w[8];
    int32_t t9 = ((w[8] * 799 - w[9] * (4017 - 4096) + 2048) >> 12) - w[9];
    int32_t t10 = ((w[10] * 2276 + w[11] * (3406 - 4096) + 2048) >> 12) + w[11];
    int32_t t11 = ((w[10] * (3406 - 4096) - w[11] * 2276 + 2048) >> 12) + w[10];
    int32_t t12 = ((w[13] * (4017 - 4096) - w[12] * 799 + 2048) >> 12) + w[13];
    int32_t t13 = ((w[13] * 799 + w[12] * (4017 - 4096) + 2048) >> 12) + w[12];
    int32_t t14 = ((w[15] * 2276 - w[14] * (3406 - 4096) + 2048) >> 12) - w[14];
    int32_t t15 = ((w[15] * (3406 - 4096) + w[14] * 2276 + 2048) >> 12) + w[15];
    w[8] = t8; w[9] = t9; w[10] = t10; w[11] = t11; w[12] = t12; w[13] = t13; w[14] = t14; w[15] = t15;
    for (int k = 0; k < 4; k++) {
        int32_t a = w[k], b = w[4 + k], c0 = w[8 + k], c1 = w[12 + k];
        w[k] = av1_iclip(a + b, mn, mx); w[4 + k] = av1_iclip(a - b, mn, mx);
        w[8 + k] = av1_iclip(c0 + c1, mn, mx); w[12 + k] = av1_iclip(c0 - c1, mn, mx);
    }
    int32_t u4 = ((w[4] * (3784 - 4096) + w[5] * 1567 + 2048) >> 12) + w[4];
    int32_t u5 = ((w[4] * 1567 - w[5] * (3784 - 4096) + 2048) >> 12) - w[5];
    int32_t u6 = ((w[7] * (3784 - 4096) - w[6] * 1567 + 2048) >> 12) + w[7];
    int32_t u7 = ((w[7] * 1567 + w[6] * (3784 - 4096) + 2048) >> 12) + w[6];
    int32_t u12 = ((w[12] * (3784 - 4096) + w[13] * 1567 + 2048) >> 12) + w[12];
    int32_t u13 = ((w[12] * 1567 - w[13] * (3784 - 4096) + 2048) >> 12) - w[13];
    int32_t u14 = ((w[15] * (3784 - 4096) - w[14] * 1567 + 2048) >> 12) + w[15];
    int32_t u15 = ((w[15] * 1567 + w[14] * (3784 - 4096) + 2048) >> 12) + w[14];
    c[out_off] = av1_iclip(w[0] + w[2], mn, mx); c[out_off + 15 * os] = -av1_iclip(w[1] + w[3], mn, mx);
    int32_t t2a = av1_iclip(w[0] - w[2], mn, mx), t3a = av1_iclip(w[1] - w[3], mn, mx);
    c[out_off + 3 * os] = -av1_iclip(u4 + u6, mn, mx); c[out_off + 12 * os] = av1_iclip(u5 + u7, mn, mx);
    int32_t t6 = av1_iclip(u4 - u6, mn, mx), t7 = av1_iclip(u5 - u7, mn, mx);
    c[out_off + os] = -av1_iclip(w[8] + w[10], mn, mx); c[out_off + 14 * os] = av1_iclip(w[9] + w[11], mn, mx);
    int32_t t10o = av1_iclip(w[8] - w[10], mn, mx), t11o = av1_iclip(w[9] - w[11], mn, mx);
    c[out_off + 2 * os] = av1_iclip(u12 + u14, mn, mx); c[out_off + 13 * os] = -av1_iclip(u13 + u15, mn, mx);
    int32_t t14a = av1_iclip(u12 - u14, mn, mx), t15a = av1_iclip(u13 - u15, mn, mx);
    c[out_off + 7 * os] = -(((t2a + t3a) * 181 + 128) >> 8);
    c[out_off + 8 * os] = ((t2a - t3a) * 181 + 128) >> 8;
    c[out_off + 4 * os] = ((t6 + t7) * 181 + 128) >> 8;
    c[out_off + 11 * os] = -(((t6 - t7) * 181 + 128) >> 8);
    c[out_off + 6 * os] = ((t10o + t11o) * 181 + 128) >> 8;
    c[out_off + 9 * os] = -(((t10o - t11o) * 181 + 128) >> 8);
    c[out_off + 5 * os] = -(((t14a + t15a) * 181 + 128) >> 8);
    c[out_off + 10 * os] = ((t14a - t15a) * 181 + 128) >> 8;
}

static void apply_1d_tx(int32_t *c, int64_t off, int64_t s, int32_t lsz, int32_t t1d, int32_t mn, int32_t mx) {
    if (t1d == 0) {
        if (lsz == 0) dct4_1d(c, off, s, mn, mx);
        else if (lsz == 1) dct8_1d(c, off, s, mn, mx);
        else if (lsz == 2) dct16_1d(c, off, s, mn, mx);
        else dct32_1d(c, off, s, mn, mx);
    } else if (t1d == 1 || t1d == 2) {
        int64_t n = 4 << lsz;
        int64_t out_off = (t1d == 2) ? (off + (n - 1) * s) : off;
        int64_t os = (t1d == 2) ? -s : s;
        if (lsz == 0) adst4_1d(c, off, s, out_off, os);
        else if (lsz == 1) adst8_1d(c, off, s, mn, mx, out_off, os);
        else adst16_1d(c, off, s, mn, mx, out_off, os);
    } else {
        int64_t n = 4 << lsz;
        if (lsz == 0) {
            for (int64_t i = 0; i < n; i++) { int32_t v = c[off + i * s]; c[off + i * s] = v + ((v * 1697 + 2048) >> 12); }
        } else if (lsz == 1) {
            for (int64_t i = 0; i < n; i++) c[off + i * s] *= 2;
        } else if (lsz == 2) {
            for (int64_t i = 0; i < n; i++) { int32_t v = c[off + i * s]; c[off + i * s] = 2 * v + ((v * 1697 + 1024) >> 11); }
        } else {
            for (int64_t i = 0; i < n; i++) c[off + i * s] *= 4;
        }
    }
}

KTV_TARGET_AVX2 static void txfm_add_u8_avx2(uint8_t *dst, int64_t stride, const int32_t *tmp, int64_t w, int64_t h) {
    const __m256i eight = _mm256_set1_epi32(8);
    for (int64_t y = 0; y < h; y++) {
        uint8_t *d = dst + y * stride;
        const int32_t *t = tmp + y * w;
        int64_t x = 0;
        for (; x + 8 <= w; x += 8) {
            __m256i tv = _mm256_srai_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(t + x)), eight), 4);
            __m256i pv = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(d + x)));
            __m256i sum = _mm256_add_epi32(pv, tv);
            __m128i lo = _mm256_castsi256_si128(sum);
            __m128i hi = _mm256_extracti128_si256(sum, 1);
            __m128i p16 = _mm_packs_epi32(lo, hi);
            __m128i p8 = _mm_packus_epi16(p16, p16);
            _mm_storel_epi64((__m128i *)(d + x), p8);
        }
        for (; x < w; x++) d[x] = av1_clamp_u8((int32_t)d[x] + ((t[x] + 8) >> 4));
    }
}

KTV_TARGET_AVX2 static void txfm_add_u16_avx2(uint16_t *dst, int64_t stride, const int32_t *tmp, int64_t w, int64_t h, int32_t max_px) {
    const __m256i eight = _mm256_set1_epi32(8);
    const __m256i vmax = _mm256_set1_epi32(max_px);
    const __m256i vzero = _mm256_setzero_si256();
    for (int64_t y = 0; y < h; y++) {
        uint16_t *d = dst + y * stride;
        const int32_t *t = tmp + y * w;
        int64_t x = 0;
        for (; x + 8 <= w; x += 8) {
            __m256i tv = _mm256_srai_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(t + x)), eight), 4);
            __m256i pv = _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(d + x)));
            __m256i sum = _mm256_min_epi32(_mm256_max_epi32(_mm256_add_epi32(pv, tv), vzero), vmax);
            __m128i p16 = _mm_packus_epi32(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1));
            _mm_storeu_si128((__m128i *)(d + x), p16);
        }
        for (; x < w; x++) d[x] = (uint16_t)av1_iclip((int32_t)d[x] + ((t[x] + 8) >> 4), 0, max_px);
    }
}

static void inv_txfm_2d_core_c(
    int32_t *coeff, int32_t *tmp, int64_t w, int64_t h, int32_t lw, int32_t lh,
    int32_t r1d, int32_t c1d, int32_t shift, int32_t rect2, int64_t lcol,
    int32_t row_mn, int32_t row_mx, int32_t col_mn, int32_t col_mx) {
    for (int64_t y = 0; y <= lcol; y++) {
        int64_t base = y * w;
        for (int64_t x = 0; x < w; x++) {
            int32_t v = coeff[y + x * h];
            tmp[base + x] = rect2 ? ((v * 181 + 128) >> 8) : v;
        }
        apply_1d_tx(tmp, base, 1, lw, r1d, row_mn, row_mx);
    }
    if (lcol + 1 < h) memset(tmp + (lcol + 1) * w, 0, (size_t)((h - lcol - 1) * w) * sizeof(int32_t));
    memset(coeff, 0, (size_t)(w * h) * sizeof(int32_t));
    int32_t rnd = (1 << shift) >> 1;
    for (int64_t i = 0; i < w * h; i++) tmp[i] = av1_iclip((tmp[i] + rnd) >> shift, col_mn, col_mx);
    for (int64_t x = 0; x < w; x++) apply_1d_tx(tmp, x, w, lh, c1d, col_mn, col_mx);
}

void ktv_av1_inv_txfm_add_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol) {
    if (!dst.data || !coeff.data || !tmp.data || w <= 0 || h <= 0 || w > 32 || h > 32) return;
    if (lw < 0 || lw > 3 || lh < 0 || lh > 3 || ((int64_t)4 << lw) != w || ((int64_t)4 << lh) != h) return;
    if (r1d < 0 || r1d > 3 || c1d < 0 || c1d > 3 || shift < 0 || shift > 16 || lcol < 0 || lcol >= h) return;
    if (w * h > coeff.len || w * h > tmp.len || !ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    inv_txfm_2d_core_c(coeff.data, tmp.data, w, h, lw, lh, r1d, c1d, shift, rect2, lcol, -32768, 32767, -32768, 32767);
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2) && w >= 8) {
        txfm_add_u8_avx2(dst.data + dst_off, stride, tmp.data, w, h);
    } else {
        for (int64_t y = 0; y < h; y++) {
            uint8_t *d = dst.data + dst_off + y * stride;
            const int32_t *t = tmp.data + y * w;
            for (int64_t x = 0; x < w; x++) d[x] = av1_clamp_u8((int32_t)d[x] + ((t[x] + 8) >> 4));
        }
    }
}

void ktv_av1_inv_txfm_add_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol, int32_t bd) {
    if (!dst.data || !coeff.data || !tmp.data || w <= 0 || h <= 0 || w > 32 || h > 32 || bd < 1 || bd > 16) return;
    if (lw < 0 || lw > 3 || lh < 0 || lh > 3 || ((int64_t)4 << lw) != w || ((int64_t)4 << lh) != h) return;
    if (r1d < 0 || r1d > 3 || c1d < 0 || c1d > 3 || shift < 0 || shift > 16 || lcol < 0 || lcol >= h) return;
    if (w * h > coeff.len || w * h > tmp.len || !ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    int32_t rlim = (1 << (bd + 7)) - 1;
    int32_t clim = (1 << av1_imax(15, bd + 5)) - 1;
    inv_txfm_2d_core_c(coeff.data, tmp.data, w, h, lw, lh, r1d, c1d, shift, rect2, lcol, -rlim - 1, rlim, -clim - 1, clim);
    int32_t max_px = (1 << bd) - 1;
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2) && w >= 8) {
        txfm_add_u16_avx2(dst.data + dst_off, stride, tmp.data, w, h, max_px);
    } else {
        for (int64_t y = 0; y < h; y++) {
            uint16_t *d = dst.data + dst_off + y * stride;
            const int32_t *t = tmp.data + y * w;
            for (int64_t x = 0; x < w; x++) d[x] = (uint16_t)av1_iclip((int32_t)d[x] + ((t[x] + 8) >> 4), 0, max_px);
        }
    }
}

// ============================================================================
// 4. CDEF 8x8 + Direction Finding & Loop Filter Kernels
// ============================================================================

static const uint16_t AV1_CDEF_DIV_C[7] = { 840, 420, 280, 210, 168, 140, 120 };
static const int8_t AV1_CDEF_DIRS_C[24] = {
    12, 24, 12, 23, -11, -22, 1, -10, 1, 2, 1, 14,
    13, 26, 12, 25, 12, 24, 12, 23, -11, -22, 1, -10,
};

static inline int32_t cdef_constrain(int32_t diff, int32_t thr, int32_t sh) {
    if (thr == 0 || diff == 0) return 0;
    int32_t ad = av1_iabs(diff);
    int32_t v = thr - (ad >> sh);
    if (v <= 0) return 0;
    return (diff < 0) ? -av1_imin(ad, v) : av1_imin(ad, v);
}

int32_t ktv_av1_cdef_find_dir_u8(ktv_bytes_ro src, int64_t off, int64_t stride, ktv_i32_rw out_var) {
    if (!src.data || !ktv_plane_bounds_ok(src.len, off, stride, 8, 8)) return 0;
    int32_t hv[16] = {0}, dg[30] = {0}, alt[44] = {0};
    for (int y = 0; y < 8; y++) {
        const uint8_t *r = src.data + off + y * stride;
        for (int x = 0; x < 8; x++) {
            int32_t px = (int32_t)r[x] - 128;
            dg[y + x] += px;
            alt[y + (x >> 1)] += px;
            hv[y] += px;
            alt[11 + 3 + y - (x >> 1)] += px;
            dg[15 + 7 + y - x] += px;
            alt[22 + 3 - (y >> 1) + x] += px;
            hv[8 + x] += px;
            alt[33 + (y >> 1) + x] += px;
        }
    }
    int32_t cost[8] = {0};
    for (int n = 0; n < 8; n++) { cost[2] += hv[n] * hv[n]; cost[6] += hv[8 + n] * hv[8 + n]; }
    cost[2] *= 105; cost[6] *= 105;
    for (int n = 0; n < 7; n++) {
        int32_t d = AV1_CDEF_DIV_C[n];
        cost[0] += (dg[n] * dg[n] + dg[14 - n] * dg[14 - n]) * d;
        cost[4] += (dg[15 + n] * dg[15 + n] + dg[29 - n] * dg[29 - n]) * d;
    }
    cost[0] += dg[7] * dg[7] * 105;
    cost[4] += dg[22] * dg[22] * 105;
    for (int n = 0; n < 4; n++) {
        int a = n * 11;
        int32_t c = 0;
        for (int m = 0; m < 5; m++) { int32_t v = alt[a + 3 + m]; c += v * v; }
        c *= 105;
        for (int m = 0; m < 3; m++) {
            int32_t v0 = alt[a + m], v1 = alt[a + 10 - m];
            c += (v0 * v0 + v1 * v1) * AV1_CDEF_DIV_C[2 * m + 1];
        }
        cost[n * 2 + 1] = c;
    }
    int32_t best_dir = 0, best_cost = cost[0];
    for (int n = 1; n < 8; n++) {
        if (cost[n] > best_cost) { best_cost = cost[n]; best_dir = n; }
    }
    if (out_var.data && out_var.len > 0) out_var.data[0] = (best_cost - cost[best_dir ^ 4]) >> 10;
    return best_dir;
}

KTV_TARGET_AVX2 static void cdef_filter_8x8_avx2(
    uint8_t *dst, const uint8_t *pre, int64_t stride, const int16_t *tmp,
    int32_t max_w, int32_t max_h, int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap) {
    for (int32_t row = 0; row < max_h; row++) {
        const uint8_t *pr = pre + row * stride;
        uint8_t *dr = dst + row * stride;
        const int16_t *tr = tmp + (row + 2) * 12 + 2;
        for (int32_t col = 0; col < max_w; col++) {
            int32_t px = pr[col];
            int32_t sum = 0, mn = px, mx = px;
            int32_t pk = ptap;
            for (int k = 0; k < 2; k++) {
                if (pri) {
                    int32_t off1 = AV1_CDEF_DIRS_C[(dir + 2) * 2 + k];
                    int16_t p0 = tr[col + off1], p1 = tr[col - off1];
                    if (p0 >= 0) { sum += pk * cdef_constrain(p0 - px, pri, psh); mn = av1_imin(mn, p0); mx = av1_imax(mx, p0); }
                    if (p1 >= 0) { sum += pk * cdef_constrain(p1 - px, pri, psh); mn = av1_imin(mn, p1); mx = av1_imax(mx, p1); }
                    pk = (pk & 3) | 2;
                }
                if (sec) {
                    int32_t off2 = AV1_CDEF_DIRS_C[(dir + 4) * 2 + k];
                    int32_t off3 = AV1_CDEF_DIRS_C[dir * 2 + k];
                    int32_t sk = 2 - k;
                    int16_t q0 = tr[col + off2], q1 = tr[col - off2];
                    int16_t q2 = tr[col + off3], q3 = tr[col - off3];
                    if (q0 >= 0) { sum += sk * cdef_constrain(q0 - px, sec, ssh); mn = av1_imin(mn, q0); mx = av1_imax(mx, q0); }
                    if (q1 >= 0) { sum += sk * cdef_constrain(q1 - px, sec, ssh); mn = av1_imin(mn, q1); mx = av1_imax(mx, q1); }
                    if (q2 >= 0) { sum += sk * cdef_constrain(q2 - px, sec, ssh); mn = av1_imin(mn, q2); mx = av1_imax(mx, q2); }
                    if (q3 >= 0) { sum += sk * cdef_constrain(q3 - px, sec, ssh); mn = av1_imin(mn, q3); mx = av1_imax(mx, q3); }
                }
            }
            dr[col] = (uint8_t)av1_iclip(px + ((8 + sum - (sum < 0 ? 1 : 0)) >> 4), mn, mx);
        }
    }
}

void ktv_av1_cdef_filter_block_u8(
    ktv_bytes_rw dst, ktv_bytes_ro pre, int64_t stride,
    int32_t x0, int32_t y0, int32_t bw, int32_t bh, int32_t pw, int32_t ph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping) {
    if (!dst.data || !pre.data || (pri == 0 && sec == 0)) return;
    if (bw <= 0 || bw > 8 || bh <= 0 || bh > 8 || pw <= 0 || ph <= 0) return;
    if (x0 < 0 || y0 < 0 || x0 >= pw || y0 >= ph || dir < 0 || dir >= 8 || damping < 0 || damping > 31) return;
    int32_t max_h = av1_imin(bh, ph - y0);
    int32_t max_w = av1_imin(bw, pw - x0);
    if (max_w <= 0 || max_h <= 0) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, stride, pw, ph) || !ktv_plane_bounds_ok(pre.len, 0, stride, pw, ph)) return;
    int16_t tmp[144];
    for (int32_t r = -2; r < bh + 2; r++) {
        int32_t sy = y0 + r;
        int16_t *tr = tmp + (r + 2) * 12;
        if (sy < 0 || sy >= ph) {
            for (int32_t c = 0; c < bw + 4; c++) tr[c] = -1;
        } else {
            const uint8_t *sr = pre.data + (int64_t)sy * stride;
            for (int32_t c = -2; c < bw + 2; c++) {
                int32_t sx = x0 + c;
                tr[c + 2] = (sx >= 0 && sx < pw) ? (int16_t)sr[sx] : -1;
            }
        }
    }
    int32_t psh = 0, ssh = 0;
    if (pri > 0) { int l2 = 31 - __builtin_clz((uint32_t)pri); psh = av1_imax(0, damping - l2); }
    if (sec > 0) { int l2 = 31 - __builtin_clz((uint32_t)sec); ssh = av1_imax(0, damping - l2); }
    int32_t ptap = 4 - (pri & 1);
    (void)ktv_simd_is_enabled();
    cdef_filter_8x8_avx2(dst.data + (int64_t)y0 * stride + x0, pre.data + (int64_t)y0 * stride + x0,
                         stride, tmp, max_w, max_h, pri, sec, dir, psh, ssh, ptap);
}

static inline int32_t lf_mask_ok_c(const uint8_t *buf, int64_t off, int64_t step, int32_t lim, int32_t blim, int32_t wd) {
    int32_t p1 = buf[off - 2 * step], p0 = buf[off - step], q0 = buf[off], q1 = buf[off + step];
    if (av1_iabs(p1 - p0) > blim || av1_iabs(q1 - q0) > blim || (av1_iabs(p0 - q0) * 2 + (av1_iabs(p1 - q1) >> 1)) > lim) return 0;
    if (wd <= 4) return 1;
    if (av1_iabs(buf[off - 3 * step] - p1) > blim || av1_iabs(buf[off + 2 * step] - q1) > blim) return 0;
    if (wd <= 6) return 1;
    return av1_iabs(buf[off - 4 * step] - buf[off - 3 * step]) <= blim &&
           av1_iabs(buf[off + 3 * step] - buf[off + 2 * step]) <= blim;
}

static inline int32_t lf_flat8in_c(const uint8_t *buf, int64_t off, int64_t step, int32_t wd) {
    if (wd < 6) return 0;
    int32_t p0 = buf[off - step], q0 = buf[off];
    for (int k = 1; k <= 2; k++) {
        if (av1_iabs(buf[off - (k + 1) * step] - p0) > 1 || av1_iabs(buf[off + k * step] - q0) > 1) return 0;
    }
    if (wd < 8) return 1;
    return av1_iabs(buf[off - 4 * step] - p0) <= 1 && av1_iabs(buf[off + 3 * step] - q0) <= 1;
}

static inline int32_t lf_flat8out_c(const uint8_t *buf, int64_t off, int64_t step) {
    int32_t p0 = buf[off - step], q0 = buf[off];
    for (int k = 4; k <= 6; k++) {
        if (av1_iabs(buf[off - (k + 1) * step] - p0) > 1 || av1_iabs(buf[off + k * step] - q0) > 1) return 0;
    }
    return 1;
}

void ktv_av1_loop_filter_edge_u8(
    ktv_bytes_rw buf, int64_t off, int64_t sa, int64_t sb,
    int32_t e, int32_t i, int32_t h, int32_t wd) {
    if (!buf.data || off < 0 || sa <= 0 || sb <= 0) return;
    int64_t max_reach = (wd >= 16) ? 7 : ((wd >= 8) ? 4 : ((wd == 6) ? 3 : 2));
    int64_t back = 0, fwd_a = 0, fwd_b = 0, fwd = 0, end = 0;
    if (!ktv_mul_i64_ok(max_reach, sb, &back) || off < back) return;
    if (!ktv_mul_i64_ok(3, sa, &fwd_a) || !ktv_mul_i64_ok(max_reach - 1, sb, &fwd_b) ||
        !ktv_add_i64_ok(fwd_a, fwd_b, &fwd) || !ktv_add_i64_ok(off, fwd, &end) || end >= buf.len) return;
    for (int64_t idx = 0; idx < 4; idx++) {
        int64_t o = off + idx * sa;
        if (!lf_mask_ok_c(buf.data, o, sb, e, i, wd)) continue;
        int32_t fl_in = lf_flat8in_c(buf.data, o, sb, wd);
        if (wd >= 16 && fl_in && lf_flat8out_c(buf.data, o, sb)) {
            int32_t p6 = buf.data[o - 7 * sb], p5 = buf.data[o - 6 * sb], p4 = buf.data[o - 5 * sb];
            int32_t p3 = buf.data[o - 4 * sb], p2 = buf.data[o - 3 * sb], p1 = buf.data[o - 2 * sb], p0 = buf.data[o - sb];
            int32_t q0 = buf.data[o], q1 = buf.data[o + sb], q2 = buf.data[o + 2 * sb], q3 = buf.data[o + 3 * sb];
            int32_t q4 = buf.data[o + 4 * sb], q5 = buf.data[o + 5 * sb], q6 = buf.data[o + 6 * sb];
            buf.data[o - 6 * sb] = (uint8_t)((7 * p6 + 2 * p5 + 2 * p4 + p3 + p2 + p1 + p0 + q0 + 8) >> 4);
            buf.data[o - 5 * sb] = (uint8_t)((5 * p6 + 2 * p5 + 2 * p4 + 2 * p3 + p2 + p1 + p0 + q0 + q1 + 8) >> 4);
            buf.data[o - 4 * sb] = (uint8_t)((4 * p6 + p5 + 2 * p4 + 2 * p3 + 2 * p2 + p1 + p0 + q0 + q1 + q2 + 8) >> 4);
            buf.data[o - 3 * sb] = (uint8_t)((3 * p6 + p5 + p4 + 2 * p3 + 2 * p2 + 2 * p1 + p0 + q0 + q1 + q2 + q3 + 8) >> 4);
            buf.data[o - 2 * sb] = (uint8_t)((2 * p6 + p5 + p4 + p3 + 2 * p2 + 2 * p1 + 2 * p0 + q0 + q1 + q2 + q3 + q4 + 8) >> 4);
            buf.data[o - sb] = (uint8_t)((p6 + p5 + p4 + p3 + p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + q2 + q3 + q4 + q5 + 8) >> 4);
            buf.data[o] = (uint8_t)((p5 + p4 + p3 + p2 + p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + q3 + q4 + q5 + q6 + 8) >> 4);
            buf.data[o + sb] = (uint8_t)((p4 + p3 + p2 + p1 + p0 + 2 * q0 + 2 * q1 + 2 * q2 + q3 + q4 + q5 + 2 * q6 + 8) >> 4);
            buf.data[o + 2 * sb] = (uint8_t)((p3 + p2 + p1 + p0 + q0 + 2 * q1 + 2 * q2 + 2 * q3 + q4 + q5 + 3 * q6 + 8) >> 4);
            buf.data[o + 3 * sb] = (uint8_t)((p2 + p1 + p0 + q0 + q1 + 2 * q2 + 2 * q3 + 2 * q4 + q5 + 4 * q6 + 8) >> 4);
            buf.data[o + 4 * sb] = (uint8_t)((p1 + p0 + q0 + q1 + q2 + 2 * q3 + 2 * q4 + 2 * q5 + 5 * q6 + 8) >> 4);
            buf.data[o + 5 * sb] = (uint8_t)((p0 + q0 + q1 + q2 + q3 + 2 * q4 + 2 * q5 + 7 * q6 + 8) >> 4);
        } else if (wd >= 8 && fl_in) {
            int32_t p3 = buf.data[o - 4 * sb], p2 = buf.data[o - 3 * sb], p1 = buf.data[o - 2 * sb], p0 = buf.data[o - sb];
            int32_t q0 = buf.data[o], q1 = buf.data[o + sb], q2 = buf.data[o + 2 * sb], q3 = buf.data[o + 3 * sb];
            buf.data[o - 3 * sb] = (uint8_t)((3 * p3 + 2 * p2 + p1 + p0 + q0 + 4) >> 3);
            buf.data[o - 2 * sb] = (uint8_t)((2 * p3 + p2 + 2 * p1 + p0 + q0 + q1 + 4) >> 3);
            buf.data[o - sb] = (uint8_t)((p3 + p2 + p1 + 2 * p0 + q0 + q1 + q2 + 4) >> 3);
            buf.data[o] = (uint8_t)((p2 + p1 + p0 + 2 * q0 + q1 + q2 + q3 + 4) >> 3);
            buf.data[o + sb] = (uint8_t)((p1 + p0 + q0 + 2 * q1 + q2 + 2 * q3 + 4) >> 3);
            buf.data[o + 2 * sb] = (uint8_t)((p0 + q0 + q1 + 2 * q2 + 3 * q3 + 4) >> 3);
        } else if (wd == 6 && fl_in) {
            int32_t p2 = buf.data[o - 3 * sb], p1 = buf.data[o - 2 * sb], p0 = buf.data[o - sb];
            int32_t q0 = buf.data[o], q1 = buf.data[o + sb], q2 = buf.data[o + 2 * sb];
            buf.data[o - 2 * sb] = (uint8_t)((3 * p2 + 2 * p1 + 2 * p0 + q0 + 4) >> 3);
            buf.data[o - sb] = (uint8_t)((p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + 4) >> 3);
            buf.data[o] = (uint8_t)((p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + 4) >> 3);
            buf.data[o + sb] = (uint8_t)((p0 + 2 * q0 + 2 * q1 + 3 * q2 + 4) >> 3);
        } else {
            int32_t p1 = buf.data[o - 2 * sb], p0 = buf.data[o - sb], q0 = buf.data[o], q1 = buf.data[o + sb];
            int32_t hev = av1_iabs(p1 - p0) > h || av1_iabs(q1 - q0) > h;
            int32_t f = hev ? av1_iclip(p1 - q1, -128, 127) : 0;
            f = av1_iclip(3 * (q0 - p0) + f, -128, 127);
            int32_t f1 = av1_imin(f + 4, 127) >> 3;
            int32_t f2 = av1_imin(f + 3, 127) >> 3;
            buf.data[o - sb] = av1_clamp_u8(p0 + f2);
            buf.data[o] = av1_clamp_u8(q0 - f1);
            if (!hev) {
                int32_t fo = (f1 + 1) >> 1;
                buf.data[o - 2 * sb] = av1_clamp_u8(p1 + fo);
                buf.data[o + sb] = av1_clamp_u8(q1 - fo);
            }
        }
    }
}
