// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

#include "video_simd.h"
#include <stdlib.h>
#include <string.h>

#if defined(_WIN32)
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#include <windows.h>
#endif

#if KTV_X86 && (defined(__GNUC__) || defined(__clang__))
#define KTV_TARGET_SSE2 __attribute__((target("sse2")))
#else
#define KTV_TARGET_SSE2
#endif
#if defined(__GNUC__) || defined(__clang__)
#define KTV_NOINLINE __attribute__((noinline))
#else
#define KTV_NOINLINE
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
    // Task 1 shared decode-stage buffers (zero-malloc)
    const uint8_t *prev_seg;
    int64_t prev_seg_len;
    uint8_t *cur_seg;
    int64_t cur_seg_len;
    uint8_t *lf_level;
    int64_t lf_level_len;
    uint8_t *tx_lpf_re_y;
    int64_t tx_lpf_re_y_len;
    uint8_t *tx_lpf_re_uv;
    int64_t tx_lpf_re_uv_len;
    uint8_t *actx_tx_y;
    int64_t actx_tx_y_len;
    uint8_t *actx_tx_uv;
    int64_t actx_tx_uv_len;
    uint16_t *lf_masks_u16;
    int64_t lf_masks_u16_len;
    uint8_t *lf_cdef_u8;
    int64_t lf_cdef_u8_len;
    uint8_t *lr_units_u8;
    int64_t lr_units_u8_len;
    uint32_t *rp_pool_mv;
    int64_t rp_pool_mv_len;
    uint8_t *rp_pool_ref;
    int64_t rp_pool_ref_len;
    int64_t b4_stride;
    int64_t align_h;
    int64_t rp_stride;
    int64_t rp_frame_len;
    int32_t ss_hor;
    int32_t ss_ver;
    int32_t sb128w;
    int32_t sb128h;
    int32_t sr_sb128w;
    int32_t sr_sb128h;
    int32_t sb128;
    int32_t iw8;
    int32_t ih8;
    // Task 2 shared post-filter snapshot buffers and counters
    uint8_t *post_lf_y;
    uint8_t *post_lf_u;
    uint8_t *post_lf_v;
    int64_t post_lf_y_len;
    int64_t post_lf_u_len;
    int64_t post_lf_v_len;
    uint16_t *post_lf_y16;
    uint16_t *post_lf_u16;
    uint16_t *post_lf_v16;
    int64_t post_lf_y16_len;
    int64_t post_lf_u16_len;
    int64_t post_lf_v16_len;
    uint8_t *pre_lr_y;
    uint8_t *pre_lr_u;
    uint8_t *pre_lr_v;
    int64_t pre_lr_y_len;
    int64_t pre_lr_u_len;
    int64_t pre_lr_v_len;
    uint16_t *pre_lr_y16;
    uint16_t *pre_lr_u16;
    uint16_t *pre_lr_v16;
    int64_t pre_lr_y16_len;
    int64_t pre_lr_u16_len;
    int64_t pre_lr_v16_len;
    int32_t lf_iw4;
    int32_t lf_ih4;
    int32_t lf_uv;
    int32_t lf_ready;
    uint8_t lf_lut_e[64];
    uint8_t lf_lut_i[64];
    int32_t lf_next_v_row;
    int32_t lf_next_h_col;
    int32_t cdef_pw;
    int32_t cdef_ph;
    int32_t cdef_iw4;
    int32_t cdef_ih4;
    int32_t cdef_damping;
    int32_t cdef_src_pre_lr;
    int32_t cdef_ready;
    int32_t cdef_y_str[8];
    int32_t cdef_uv_str[8];
    int32_t cdef_next_sby;
    int64_t lr_dst_slot;
    int32_t lr_w1;
    int32_t lr_h;
    int32_t lr_sr_sbh;
    int32_t lr_rp;
    int32_t lr_same_post_lf;
    int32_t lr_ready;
    int32_t lr_ulog2[2];
    int32_t lr_rest_type[3];
    int32_t lr_next_task;
    // Zero-copy per-frame RO metadata & tile work stealing
    const int32_t *meta_i32;
    int64_t meta_i32_len;
    const uint16_t *in_cdf_u16;
    int64_t in_cdf_u16_len;
    uint16_t *out_cdf_u16;
    int64_t out_cdf_u16_len;
    const uint8_t *pkt;
    int64_t pkt_len;
    int32_t n_tiles;
    int32_t next_tile;
    int32_t tile_err;
    int32_t got_out_cdf;
    int32_t tile_order[1024];
    // Fused post-filter state & atomic phase barrier
    int32_t pf_n_threads;
    int32_t pf_do_fused;
    int32_t pf_do_lf;
    int32_t pf_do_cdef;
    int32_t pf_do_lr;
    int32_t pf_snap_cdef_h;
    int32_t pf_snap_cdef_ch;
    int32_t pf_snap_lr_h;
    int32_t pf_snap_lr_ch;
    int32_t pf_snap_next_row;
    int32_t pf_lr_snap_next_row;
    int32_t pf_bar_count[7];
    int32_t pf_waiters[7];
#if defined(_WIN32)
    SRWLOCK pf_lock;
    CONDITION_VARIABLE pf_cv;
#endif
    int32_t lf_tiling_cols;
    int32_t lf_tiling_rows;
    int32_t lf_sb_shift;
    int32_t lf_col_start_sb[65];
    int32_t lf_row_start_sb[65];
    // Cross-packet Frame-MT state (zero-malloc, atomic progress + CondVar wakeup)
    int64_t fm_gen;
    int32_t fm_active;
    int32_t fm_seq;
    int32_t fm_frame_h;
    int32_t fm_ref_slot[7];
    int32_t fm_ref_ctx[7];
    int32_t fm_ref_pending_mask;
    int64_t fm_ref_gen[7];
    int32_t fm_primary_ctx;
    int64_t fm_primary_gen;
    int32_t fm_tiles_rem;
    int32_t fm_tile_cols;
    int32_t fm_sbh;
    int32_t fm_ctx_upd_tile;
    int32_t fm_cdf_ready;
    _Alignas(64) int32_t fm_done_y;
    int32_t fm_pf_done;
    int32_t fm_err;
    _Alignas(64) int32_t fm_pf_busy;
    int32_t fm_pf_force;
    int32_t fm_has_lf;
    int32_t fm_has_cdef;
    int32_t fm_has_lr;
    int32_t fm_lf_v_y4;
    int32_t fm_lf_h_y4;
    int32_t fm_snap_post_y;
    int32_t fm_cdef_y4;
    int32_t fm_snap_lr_y;
    int32_t fm_lr_sby_done;
    int32_t fm_lr_prev_row_h;
    _Alignas(64) int32_t fm_waiters;
    _Alignas(64) int32_t fm_sby_cols_done[64];
#if defined(_WIN32)
    CONDITION_VARIABLE fm_cv;
#endif
} ktv_av1_mt_ctx;

typedef struct {
    int32_t valid;
    int32_t ctx_id;
    int64_t gen;
    int32_t fm_seq;
    int32_t tidx;
} ktv_av1_fm_task;

#define KTV_AV1_FM_Q_CAP 256
static ktv_av1_fm_task g_fm_q[KTV_AV1_FM_Q_CAP];
static int32_t g_fm_q_count = 0;
static int32_t g_fm_q_quit = 0;
static int32_t g_fm_q_seq_ctr = 0;
#if defined(_WIN32)
static SRWLOCK g_fm_lock = SRWLOCK_INIT;
static CONDITION_VARIABLE g_fm_cv = CONDITION_VARIABLE_INIT;
#endif

static ktv_av1_mt_ctx g_av1_mt_ctxs[KTV_AV1_MT_MAX_CTX];
static volatile int32_t g_av1_mt_lock = 0;

static inline void av1_fm_wake_ctx(ktv_av1_mt_ctx *c) {
#if defined(_WIN32)
    if (__atomic_load_n(&c->fm_waiters, __ATOMIC_SEQ_CST) > 0) {
        AcquireSRWLockExclusive(&g_fm_lock);
        WakeAllConditionVariable(&c->fm_cv);
        ReleaseSRWLockExclusive(&g_fm_lock);
    }
#else
    (void)c;
#endif
}

static inline void av1_fm_wait_rows_raw(int32_t rctx, int64_t rgen, int32_t need_y) {
    if (rctx < 0 || rctx >= KTV_AV1_MT_MAX_CTX || need_y <= 0) return;
    ktv_av1_mt_ctx *r = &g_av1_mt_ctxs[rctx];
    if (__atomic_load_n(&r->fm_gen, __ATOMIC_ACQUIRE) != rgen ||
        __atomic_load_n(&r->fm_done_y, __ATOMIC_ACQUIRE) >= need_y ||
        __atomic_load_n(&r->fm_pf_done, __ATOMIC_ACQUIRE) ||
        __atomic_load_n(&r->fm_err, __ATOMIC_ACQUIRE)) {
        return;
    }
#if KTV_X86
    for (int sp = 0; sp < 512; sp++) {
        __builtin_ia32_pause();
        if ((sp & 15) == 15) {
            if (__atomic_load_n(&r->fm_gen, __ATOMIC_ACQUIRE) != rgen ||
                __atomic_load_n(&r->fm_done_y, __ATOMIC_ACQUIRE) >= need_y ||
                __atomic_load_n(&r->fm_pf_done, __ATOMIC_ACQUIRE) ||
                __atomic_load_n(&r->fm_err, __ATOMIC_ACQUIRE)) {
                return;
            }
        }
    }
#endif
#if defined(_WIN32)
    AcquireSRWLockExclusive(&g_fm_lock);
    __atomic_fetch_add(&r->fm_waiters, 1, __ATOMIC_SEQ_CST);
    while (__atomic_load_n(&r->fm_gen, __ATOMIC_SEQ_CST) == rgen &&
           __atomic_load_n(&r->fm_done_y, __ATOMIC_SEQ_CST) < need_y &&
           !__atomic_load_n(&r->fm_pf_done, __ATOMIC_SEQ_CST) &&
           !__atomic_load_n(&r->fm_err, __ATOMIC_SEQ_CST)) {
        SleepConditionVariableSRW(&r->fm_cv, &g_fm_lock, INFINITE, 0);
    }
    __atomic_fetch_sub(&r->fm_waiters, 1, __ATOMIC_RELAXED);
    ReleaseSRWLockExclusive(&g_fm_lock);
#endif
}

static inline void av1_fm_wait_ref_y(const ktv_av1_mt_ctx *c, int64_t ref_slot, int32_t pl, int64_t need_y) {
    if (!c->fm_active || need_y <= 0 || __atomic_load_n(&c->fm_ref_pending_mask, __ATOMIC_ACQUIRE) == 0) return;
    int32_t ri = -1;
    for (int k = 0; k < 7; k++) {
        if (c->fm_ref_slot[k] == (int32_t)ref_slot) { ri = k; break; }
    }
    if (ri < 0) return;
    int32_t rctx = __atomic_load_n(&c->fm_ref_ctx[ri], __ATOMIC_ACQUIRE);
    if (rctx < 0) return;
    int32_t luma_y = (pl != 0 && c->ss_ver) ? (int32_t)(need_y * 2 + 2) : (int32_t)need_y;
    av1_fm_wait_rows_raw(rctx, c->fm_ref_gen[ri], luma_y);
}

static inline void av1_mt_spin_lock(void) {
    while (__atomic_exchange_n(&g_av1_mt_lock, 1, __ATOMIC_ACQUIRE) != 0) {
#if defined(__x86_64__) || defined(__i386__)
        __builtin_ia32_pause();
#endif
    }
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
#if defined(_WIN32)
            InitializeSRWLock(&g_av1_mt_ctxs[i].pf_lock);
            InitializeConditionVariable(&g_av1_mt_ctxs[i].pf_cv);
#endif
            __atomic_store_n(&g_av1_mt_ctxs[i].in_use, 1, __ATOMIC_RELEASE);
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
    __atomic_store_n(&g_av1_mt_ctxs[id].in_use, 0, __ATOMIC_SEQ_CST);
    memset(&g_av1_mt_ctxs[id], 0, sizeof(ktv_av1_mt_ctx));
    av1_mt_spin_unlock();
}

void ktv_av1_mt_begin_frame(
    int64_t id,
    ktv_bytes_rw pool_y, ktv_bytes_rw pool_u, ktv_bytes_rw pool_v,
    ktv_u16_rw pool_y16, ktv_u16_rw pool_u16, ktv_u16_rw pool_v16,
    int64_t y_slot_cap, int64_t uv_slot_cap, int64_t cur_slot,
    int64_t y_stride, int64_t uv_stride, int32_t bd, int32_t has_chroma) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !__atomic_load_n(&g_av1_mt_ctxs[id].in_use, __ATOMIC_ACQUIRE)) return;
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
    if (c->fm_active) av1_fm_wait_ref_y(c, ref_slot, pl, av1_iclip((int32_t)(y0 + bh), 0, (int32_t)ph));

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
    if (c->fm_active) av1_fm_wait_ref_y(c, ref_slot, pl, av1_iclip((int32_t)(y0 + bh), 0, (int32_t)ph));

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

static uint8_t *av1_mt_tile_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    int64_t *out_off, int64_t *out_stride, int64_t *out_cap) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || pl < 0 || pl > 2 || w <= 0 || h <= 0) return NULL;
    if (tx0 < 0 || ty0 < 0 || tx1 <= tx0 || ty1 <= ty0) return NULL;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return NULL;
    int32_t sh = (pl != 0) ? c->ss_hor : 0;
    int32_t sv = (pl != 0) ? c->ss_ver : 0;
    int64_t tx1s = 0, ty1s = 0, x1 = 0, y1 = 0, d_off = 0;
    if (!ktv_add_i64_ok(tx1, sh, &tx1s) || !ktv_add_i64_ok(ty1, sv, &ty1s)) return NULL;
    if (!ktv_add_i64_ok(x, w, &x1) || !ktv_add_i64_ok(y, h, &y1)) return NULL;
    int64_t px0 = tx0 >> sh, py0 = ty0 >> sv, px1 = tx1s >> sh, py1 = ty1s >> sv;
    if (x < px0 || y < py0 || x1 > px1 || y1 > py1) return NULL;
    uint8_t *dst = (pl == 0) ? c->dst_y : ((pl == 1) ? c->dst_u : c->dst_v);
    int64_t dstride = (pl == 0) ? c->y_stride : c->uv_stride;
    int64_t dcap = (pl == 0) ? c->y_slot_cap : c->uv_slot_cap;
    if (!dst || dstride <= 0 || !ktv_mul_i64_ok(y, dstride, &d_off) || !ktv_add_i64_ok(d_off, x, &d_off)) return NULL;
    if (!ktv_plane_bounds_ok(dcap, d_off, dstride, w, h)) return NULL;
    *out_off = d_off;
    *out_stride = dstride;
    *out_cap = dcap;
    return dst;
}

static uint16_t *av1_mt_tile_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    int64_t *out_off, int64_t *out_stride, int64_t *out_cap) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || pl < 0 || pl > 2 || w <= 0 || h <= 0) return NULL;
    if (tx0 < 0 || ty0 < 0 || tx1 <= tx0 || ty1 <= ty0) return NULL;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return NULL;
    int32_t sh = (pl != 0) ? c->ss_hor : 0;
    int32_t sv = (pl != 0) ? c->ss_ver : 0;
    int64_t tx1s = 0, ty1s = 0, x1 = 0, y1 = 0, d_off = 0;
    if (!ktv_add_i64_ok(tx1, sh, &tx1s) || !ktv_add_i64_ok(ty1, sv, &ty1s)) return NULL;
    if (!ktv_add_i64_ok(x, w, &x1) || !ktv_add_i64_ok(y, h, &y1)) return NULL;
    int64_t px0 = tx0 >> sh, py0 = ty0 >> sv, px1 = tx1s >> sh, py1 = ty1s >> sv;
    if (x < px0 || y < py0 || x1 > px1 || y1 > py1) return NULL;
    uint16_t *dst = (pl == 0) ? c->dst_y16 : ((pl == 1) ? c->dst_u16 : c->dst_v16);
    int64_t dstride = (pl == 0) ? c->y_stride : c->uv_stride;
    int64_t dcap = (pl == 0) ? c->y_slot_cap : c->uv_slot_cap;
    if (!dst || dstride <= 0 || !ktv_mul_i64_ok(y, dstride, &d_off) || !ktv_add_i64_ok(d_off, x, &d_off)) return NULL;
    if (!ktv_plane_bounds_ok(dcap, d_off, dstride, w, h)) return NULL;
    *out_off = d_off;
    *out_stride = dstride;
    *out_cap = dcap;
    return dst;
}

void ktv_av1_mt_dst_read_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride) {
    if (!dst.data || !ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    int64_t s_off = 0, sstride = 0, scap = 0;
    const uint8_t *src = av1_mt_tile_dst_u8(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &s_off, &sstride, &scap);
    if (!src) return;
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst.data + dst_off + r * dst_stride, src + s_off + r * sstride, (size_t)w);
    }
}

void ktv_av1_mt_dst_write_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_bytes_ro src, int64_t src_off, int64_t src_stride) {
    if (!src.data || !ktv_plane_bounds_ok(src.len, src_off, src_stride, w, h)) return;
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint8_t *dst = av1_mt_tile_dst_u8(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst + d_off + r * dstride, src.data + src_off + r * src_stride, (size_t)w);
    }
}

void ktv_av1_mt_dst_read_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride) {
    if (!dst.data || !ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    int64_t s_off = 0, sstride = 0, scap = 0;
    const uint16_t *src = av1_mt_tile_dst_u16(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &s_off, &sstride, &scap);
    if (!src) return;
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst.data + dst_off + r * dst_stride, src + s_off + r * sstride, (size_t)w * sizeof(uint16_t));
    }
}

void ktv_av1_mt_dst_write_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_u16_ro src, int64_t src_off, int64_t src_stride) {
    if (!src.data || !ktv_plane_bounds_ok(src.len, src_off, src_stride, w, h)) return;
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint16_t *dst = av1_mt_tile_dst_u16(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    for (int64_t r = 0; r < h; r++) {
        memcpy(dst + d_off + r * dstride, src.data + src_off + r * src_stride, (size_t)w * sizeof(uint16_t));
    }
}

void ktv_av1_mt_setup_tile_bufs(
    int64_t id,
    ktv_bytes_ro prev_seg, ktv_bytes_rw cur_seg, ktv_bytes_rw lf_level,
    ktv_bytes_rw tx_lpf_re_y, ktv_bytes_rw tx_lpf_re_uv,
    ktv_bytes_rw actx_tx_y, ktv_bytes_rw actx_tx_uv,
    ktv_u16_rw lf_masks_u16, ktv_bytes_rw lf_cdef_u8, ktv_bytes_rw lr_units_u8,
    ktv_u32_rw rp_pool_mv, ktv_bytes_rw rp_pool_ref,
    int64_t b4_stride, int64_t align_h, int64_t rp_stride, int64_t rp_frame_len,
    int32_t ss_hor, int32_t ss_ver, int32_t sb128w, int32_t sb128h,
    int32_t sr_sb128w, int32_t sr_sb128h, int32_t sb128, int32_t iw8, int32_t ih8) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !g_av1_mt_ctxs[id].in_use) return;
    if (b4_stride <= 0 || align_h < 0 || rp_stride < 0 || rp_frame_len < 0 ||
        sb128w <= 0 || sb128h <= 0 || sr_sb128w <= 0 || sr_sb128h <= 0 ||
        ss_hor < 0 || ss_hor > 1 || ss_ver < 0 || ss_ver > 1 || iw8 < 0 || ih8 < 0) return;
    int64_t sb_cnt = 0, sr_cnt = 0, need_lf = 0, need_cdef = 0, need_lr = 0;
    if (!ktv_mul_i64_ok(sb128w, sb128h, &sb_cnt) ||
        !ktv_mul_i64_ok(sr_sb128w, sr_sb128h, &sr_cnt) ||
        !ktv_mul_i64_ok(sb_cnt, 672, &need_lf) ||
        !ktv_mul_i64_ok(sb_cnt, 4, &need_cdef) ||
        !ktv_mul_i64_ok(sr_cnt, 108, &need_lr)) return;
    if (!lf_masks_u16.data || lf_masks_u16.len < need_lf ||
        !lf_cdef_u8.data || lf_cdef_u8.len < need_cdef ||
        !lr_units_u8.data || lr_units_u8.len < need_lr) return;

    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    c->prev_seg = prev_seg.data; c->prev_seg_len = prev_seg.len;
    c->cur_seg = cur_seg.data; c->cur_seg_len = cur_seg.len;
    c->lf_level = lf_level.data; c->lf_level_len = lf_level.len;
    c->tx_lpf_re_y = tx_lpf_re_y.data; c->tx_lpf_re_y_len = tx_lpf_re_y.len;
    c->tx_lpf_re_uv = tx_lpf_re_uv.data; c->tx_lpf_re_uv_len = tx_lpf_re_uv.len;
    c->actx_tx_y = actx_tx_y.data; c->actx_tx_y_len = actx_tx_y.len;
    c->actx_tx_uv = actx_tx_uv.data; c->actx_tx_uv_len = actx_tx_uv.len;
    c->lf_masks_u16 = lf_masks_u16.data; c->lf_masks_u16_len = lf_masks_u16.len;
    c->lf_cdef_u8 = lf_cdef_u8.data; c->lf_cdef_u8_len = lf_cdef_u8.len;
    c->lr_units_u8 = lr_units_u8.data; c->lr_units_u8_len = lr_units_u8.len;
    c->rp_pool_mv = rp_pool_mv.data; c->rp_pool_mv_len = rp_pool_mv.len;
    c->rp_pool_ref = rp_pool_ref.data; c->rp_pool_ref_len = rp_pool_ref.len;
    c->b4_stride = b4_stride;
    c->align_h = align_h;
    c->rp_stride = rp_stride;
    c->rp_frame_len = rp_frame_len;
    c->ss_hor = ss_hor;
    c->ss_ver = ss_ver;
    c->sb128w = sb128w;
    c->sb128h = sb128h;
    c->sr_sb128w = sr_sb128w;
    c->sr_sb128h = sr_sb128h;
    c->sb128 = sb128;
    c->iw8 = iw8;
    c->ih8 = ih8;
    c->lf_ready = 0;
    c->cdef_ready = 0;
    c->lr_ready = 0;
    memset(lf_masks_u16.data, 0, (size_t)need_lf * sizeof(uint16_t));
    memset(lf_cdef_u8.data, 0xff, (size_t)need_cdef);
    memset(lr_units_u8.data, 0xff, (size_t)need_lr);
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

void ktv_av1_mt_setup_post_bufs(
    int64_t id,
    ktv_bytes_rw post_lf_y, ktv_bytes_rw post_lf_u, ktv_bytes_rw post_lf_v,
    ktv_u16_rw post_lf_y16, ktv_u16_rw post_lf_u16, ktv_u16_rw post_lf_v16,
    ktv_bytes_rw pre_lr_y, ktv_bytes_rw pre_lr_u, ktv_bytes_rw pre_lr_v,
    ktv_u16_rw pre_lr_y16, ktv_u16_rw pre_lr_u16, ktv_u16_rw pre_lr_v16) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !g_av1_mt_ctxs[id].in_use) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    c->post_lf_y = post_lf_y.data; c->post_lf_y_len = post_lf_y.len;
    c->post_lf_u = post_lf_u.data; c->post_lf_u_len = post_lf_u.len;
    c->post_lf_v = post_lf_v.data; c->post_lf_v_len = post_lf_v.len;
    c->post_lf_y16 = post_lf_y16.data; c->post_lf_y16_len = post_lf_y16.len;
    c->post_lf_u16 = post_lf_u16.data; c->post_lf_u16_len = post_lf_u16.len;
    c->post_lf_v16 = post_lf_v16.data; c->post_lf_v16_len = post_lf_v16.len;
    c->pre_lr_y = pre_lr_y.data; c->pre_lr_y_len = pre_lr_y.len;
    c->pre_lr_u = pre_lr_u.data; c->pre_lr_u_len = pre_lr_u.len;
    c->pre_lr_v = pre_lr_v.data; c->pre_lr_v_len = pre_lr_v.len;
    c->pre_lr_y16 = pre_lr_y16.data; c->pre_lr_y16_len = pre_lr_y16.len;
    c->pre_lr_u16 = pre_lr_u16.data; c->pre_lr_u16_len = pre_lr_u16.len;
    c->pre_lr_v16 = pre_lr_v16.data; c->pre_lr_v16_len = pre_lr_v16.len;
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

void ktv_av1_mt_setup_frame_ro(
    int64_t id, ktv_i32_ro meta_i32, ktv_u16_ro in_cdf_u16, ktv_u16_rw out_cdf_u16,
    ktv_bytes_ro pkt, int32_t n_tiles);
int32_t ktv_av1_mt_next_tile(int64_t id);
void ktv_av1_mt_mark_tile_err(int64_t id);
int32_t ktv_av1_mt_has_tile_err(int64_t id);
int32_t ktv_av1_mt_has_out_cdf(int64_t id);
int32_t ktv_av1_mt_pull_meta(int64_t id, ktv_i32_rw dst_meta);
int32_t ktv_av1_mt_pull_in_cdf(int64_t id, ktv_u16_rw dst_cdf);
void ktv_av1_mt_commit_out_cdf(int64_t id, ktv_u16_ro src_cdf);
int32_t ktv_av1_mt_pull_tile_bytes(int64_t id, int64_t data_start, int64_t data_end, ktv_bytes_rw dst);

void ktv_av1_mt_setup_frame_ro(
    int64_t id, ktv_i32_ro meta_i32, ktv_u16_ro in_cdf_u16, ktv_u16_rw out_cdf_u16,
    ktv_bytes_ro pkt, int32_t n_tiles) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !g_av1_mt_ctxs[id].in_use) return;
    if (!meta_i32.data || meta_i32.len <= 0 || !in_cdf_u16.data || in_cdf_u16.len <= 0) return;
    if (!pkt.data || pkt.len <= 0 || n_tiles <= 0) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    c->meta_i32 = meta_i32.data; c->meta_i32_len = meta_i32.len;
    c->in_cdf_u16 = in_cdf_u16.data; c->in_cdf_u16_len = in_cdf_u16.len;
    c->out_cdf_u16 = out_cdf_u16.data; c->out_cdf_u16_len = out_cdf_u16.len;
    c->pkt = pkt.data; c->pkt_len = pkt.len;
    c->n_tiles = n_tiles;
    int32_t ord_n = (n_tiles <= 1024) ? n_tiles : 1024;
    int64_t tdesc_base = (int64_t)meta_i32.data[0];
    int64_t tlens[1024];
    int32_t can_sort = (tdesc_base >= 0 && ktv_mul_i64_ok(ord_n, 10, &(int64_t){0}) &&
                        ktv_add_i64_ok(tdesc_base, (int64_t)ord_n * 10, &(int64_t){0}) &&
                        tdesc_base + (int64_t)ord_n * 10 <= meta_i32.len);
    for (int32_t i = 0; i < ord_n; i++) {
        c->tile_order[i] = i;
        if (can_sort) {
            int64_t p = tdesc_base + (int64_t)i * 10;
            int64_t d0 = (int64_t)(uint32_t)meta_i32.data[p + 6] | ((int64_t)meta_i32.data[p + 7] << 32);
            int64_t d1 = (int64_t)(uint32_t)meta_i32.data[p + 8] | ((int64_t)meta_i32.data[p + 9] << 32);
            tlens[i] = d1 - d0;
        } else {
            tlens[i] = 0;
        }
    }
    if (can_sort && ord_n > 1) {
        for (int32_t i = 1; i < ord_n; i++) {
            int32_t oi = c->tile_order[i];
            int64_t li = tlens[i];
            int32_t j = i - 1;
            while (j >= 0 && tlens[j] < li) {
                c->tile_order[j + 1] = c->tile_order[j];
                tlens[j + 1] = tlens[j];
                j--;
            }
            c->tile_order[j + 1] = oi;
            tlens[j + 1] = li;
        }
    }
    __atomic_store_n(&c->next_tile, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->tile_err, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->got_out_cdf, 0, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

int32_t ktv_av1_mt_next_tile(int64_t id) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return -1;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use) return -1;
    int32_t t = __atomic_fetch_add(&c->next_tile, 1, __ATOMIC_RELAXED);
    if (t < 0 || t >= c->n_tiles) return -1;
    return (t < 1024) ? c->tile_order[t] : t;
}

void ktv_av1_mt_mark_tile_err(int64_t id) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use) return;
    __atomic_store_n(&c->tile_err, 1, __ATOMIC_RELEASE);
}

int32_t ktv_av1_mt_has_tile_err(int64_t id) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return 1;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use) return 1;
    return __atomic_load_n(&c->tile_err, __ATOMIC_ACQUIRE);
}

int32_t ktv_av1_mt_has_out_cdf(int64_t id) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return 0;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use) return 0;
    return __atomic_load_n(&c->got_out_cdf, __ATOMIC_ACQUIRE);
}

int32_t ktv_av1_mt_pull_meta(int64_t id, ktv_i32_rw dst_meta) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !dst_meta.data) return 0;
    __atomic_thread_fence(__ATOMIC_ACQUIRE);
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->meta_i32 || c->meta_i32_len <= 0 || dst_meta.len < c->meta_i32_len) return 0;
    memcpy(dst_meta.data, c->meta_i32, (size_t)c->meta_i32_len * sizeof(int32_t));
    return 1;
}

int32_t ktv_av1_mt_pull_in_cdf(int64_t id, ktv_u16_rw dst_cdf) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !dst_cdf.data) return 0;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->in_cdf_u16 || c->in_cdf_u16_len <= 0 || dst_cdf.len < c->in_cdf_u16_len) return 0;
    memcpy(dst_cdf.data, c->in_cdf_u16, (size_t)c->in_cdf_u16_len * sizeof(uint16_t));
    return 1;
}

void ktv_av1_mt_commit_out_cdf(int64_t id, ktv_u16_ro src_cdf) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !src_cdf.data) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->out_cdf_u16 || c->out_cdf_u16_len <= 0 || src_cdf.len < c->out_cdf_u16_len) return;
    memcpy(c->out_cdf_u16, src_cdf.data, (size_t)c->out_cdf_u16_len * sizeof(uint16_t));
    __atomic_store_n(&c->got_out_cdf, 1, __ATOMIC_RELEASE);
}

int32_t ktv_av1_mt_pull_tile_bytes(int64_t id, int64_t data_start, int64_t data_end, ktv_bytes_rw dst) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !dst.data || data_start < 0 || data_end < data_start) return 0;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    int64_t sz = data_end - data_start;
    if (!c->in_use || !c->pkt || !ktv_span_bounds_ok(c->pkt_len, data_start, sz) || dst.len < sz) return 0;
    if (sz > 0) memcpy(dst.data, c->pkt + data_start, (size_t)sz);
    return 1;
}

void ktv_av1_mt_pull_seg_u8(
    int64_t id, ktv_bytes_rw dst_prev_seg, int32_t x0, int32_t y0, int32_t w, int32_t h) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !dst_prev_seg.data || x0 < 0 || y0 < 0 || w <= 0 || h <= 0) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->prev_seg || c->b4_stride <= 0) return;
    int64_t off = 0, xw = 0;
    if (!ktv_add_i64_ok(x0, w, &xw) || c->b4_stride < xw) return;
    if (!ktv_mul_i64_ok(y0, c->b4_stride, &off) || !ktv_add_i64_ok(off, x0, &off)) return;
    if (!ktv_plane_bounds_ok(c->prev_seg_len, off, c->b4_stride, w, h) ||
        !ktv_plane_bounds_ok(dst_prev_seg.len, off, c->b4_stride, w, h)) return;
    for (int32_t r = 0; r < h; r++) {
        int64_t ro = off + (int64_t)r * c->b4_stride;
        memcpy(dst_prev_seg.data + ro, c->prev_seg + ro, (size_t)w);
    }
}

void ktv_av1_mt_commit_seg_u8(
    int64_t id, ktv_bytes_ro src_cur_seg, int32_t x0, int32_t y0, int32_t w, int32_t h) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !src_cur_seg.data || x0 < 0 || y0 < 0 || w <= 0 || h <= 0) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->cur_seg || c->b4_stride <= 0) return;
    int64_t off = 0, xw = 0;
    if (!ktv_add_i64_ok(x0, w, &xw) || c->b4_stride < xw) return;
    if (!ktv_mul_i64_ok(y0, c->b4_stride, &off) || !ktv_add_i64_ok(off, x0, &off)) return;
    if (!ktv_plane_bounds_ok(src_cur_seg.len, off, c->b4_stride, w, h) ||
        !ktv_plane_bounds_ok(c->cur_seg_len, off, c->b4_stride, w, h)) return;
    for (int32_t r = 0; r < h; r++) {
        int64_t ro = off + (int64_t)r * c->b4_stride;
        memcpy(c->cur_seg + ro, src_cur_seg.data + ro, (size_t)w);
    }
}

void ktv_av1_mt_commit_lf_level(
    int64_t id, ktv_bytes_ro src_lf_lvl, int32_t x0, int32_t y0, int32_t w, int32_t h, int32_t slot) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !src_lf_lvl.data || x0 < 0 || y0 < 0 || w <= 0 || h <= 0) return;
    if (slot != 0 && slot != 2) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->lf_level || c->b4_stride <= 0) return;
    int64_t xw = 0, s4 = 0, off = 0;
    if (!ktv_add_i64_ok(x0, w, &xw) || c->b4_stride < xw || !ktv_mul_i64_ok(c->b4_stride, 4, &s4)) return;
    int64_t row_off = 0, col_off = 0;
    if (!ktv_mul_i64_ok(y0, s4, &row_off) || !ktv_mul_i64_ok(x0, 4, &col_off) ||
        !ktv_add_i64_ok(row_off, col_off, &off) || !ktv_add_i64_ok(off, slot, &off)) return;
    int64_t w_span = 0;
    if (!ktv_mul_i64_ok(w - 1, 4, &w_span) || !ktv_add_i64_ok(w_span, 2, &w_span)) return;
    if (!ktv_plane_bounds_ok(src_lf_lvl.len, off, s4, w_span, h) ||
        !ktv_plane_bounds_ok(c->lf_level_len, off, s4, w_span, h)) return;
    for (int32_t r = 0; r < h; r++) {
        int64_t base = off + (int64_t)r * s4;
        const uint8_t *s = src_lf_lvl.data + base;
        uint8_t *d = c->lf_level + base;
        for (int32_t k = 0; k < w; k++) {
            memcpy(d + k * 4, s + k * 4, 2);
        }
    }
}

void ktv_av1_mt_commit_tx_re(
    int64_t id, ktv_bytes_ro src_re_y, ktv_bytes_ro src_re_uv,
    int32_t tc, int32_t y0, int32_t y1, int32_t lf_uv) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || tc < 0 || y0 < 0 || y1 <= y0) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || c->align_h <= 0 || !src_re_y.data || !c->tx_lpf_re_y) return;
    int64_t h = (int64_t)(y1 - y0), off_y = 0, tc_base = 0;
    if (!ktv_mul_i64_ok(tc, c->align_h, &tc_base) || !ktv_add_i64_ok(tc_base, y0, &off_y)) return;
    if (ktv_span_bounds_ok(src_re_y.len, off_y, h) && ktv_span_bounds_ok(c->tx_lpf_re_y_len, off_y, h)) {
        memcpy(c->tx_lpf_re_y + off_y, src_re_y.data + off_y, (size_t)h);
    }
    if (lf_uv && src_re_uv.data && c->tx_lpf_re_uv) {
        int64_t uv_h = c->align_h >> c->ss_ver;
        int64_t uv_y0 = y0 >> c->ss_ver;
        int64_t uv_y1 = (y1 + c->ss_ver) >> c->ss_ver;
        int64_t uh = uv_y1 - uv_y0, ubase = 0, off_uv = 0;
        if (uh > 0 && ktv_mul_i64_ok(tc, uv_h, &ubase) && ktv_add_i64_ok(ubase, uv_y0, &off_uv) &&
            ktv_span_bounds_ok(src_re_uv.len, off_uv, uh) && ktv_span_bounds_ok(c->tx_lpf_re_uv_len, off_uv, uh)) {
            memcpy(c->tx_lpf_re_uv + off_uv, src_re_uv.data + off_uv, (size_t)uh);
        }
    }
}

void ktv_av1_mt_commit_actx_slice(
    int64_t id, int32_t tr, int32_t sbx, int32_t sub0, int32_t sub1,
    ktv_bytes_ro tx_y, ktv_bytes_ro tx_uv) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || tr < 0 || sbx < 0 || sub0 < 0 || sub1 <= sub0 || sub1 > 32) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->actx_tx_y || !c->actx_tx_uv || sbx >= c->sb128w) return;
    if (!tx_y.data || tx_y.len < sub1 || !tx_uv.data || tx_uv.len < 32) return;
    int64_t a_off = 0, base = 0;
    if (!ktv_mul_i64_ok(tr, c->sb128w, &a_off) || !ktv_add_i64_ok(a_off, sbx, &a_off) ||
        !ktv_mul_i64_ok(a_off, 32, &base)) return;
    if (!ktv_span_bounds_ok(c->actx_tx_y_len, base + sub0, sub1 - sub0) ||
        !ktv_span_bounds_ok(c->actx_tx_uv_len, base, 32)) return;
    memcpy(c->actx_tx_y + base + sub0, tx_y.data + sub0, (size_t)(sub1 - sub0));
    int32_t sh = c->ss_hor;
    for (int32_t x = sub0; x < sub1; x++) {
        int32_t ux = x >> sh;
        c->actx_tx_uv[base + ux] = tx_uv.data[ux];
    }
}

void ktv_av1_mt_commit_lf_sb(
    int64_t id, int64_t sb_idx,
    ktv_u16_ro filter_y, ktv_u16_ro filter_uv, ktv_u16_ro noskip_mask,
    int32_t c0, int32_t c1, int32_t c2, int32_t c3) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || sb_idx < 0) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->lf_masks_u16 || !c->lf_cdef_u8) return;
    if (!filter_y.data || filter_y.len < 384 || !filter_uv.data || filter_uv.len < 256 ||
        !noskip_mask.data || noskip_mask.len < 32) return;
    int64_t off_m = 0, off_c = 0;
    if (!ktv_mul_i64_ok(sb_idx, 672, &off_m) || !ktv_mul_i64_ok(sb_idx, 4, &off_c) ||
        !ktv_span_bounds_ok(c->lf_masks_u16_len, off_m, 672) ||
        !ktv_span_bounds_ok(c->lf_cdef_u8_len, off_c, 4)) return;
    uint16_t *dst = c->lf_masks_u16 + off_m;
    if (c->sb128) {
        memcpy(dst, filter_y.data, 384 * sizeof(uint16_t));
        memcpy(dst + 384, filter_uv.data, 256 * sizeof(uint16_t));
        memcpy(dst + 640, noskip_mask.data, 32 * sizeof(uint16_t));
    } else {
        for (int i = 0; i < 384; i++) {
            if (filter_y.data[i]) __atomic_fetch_or(&dst[i], filter_y.data[i], __ATOMIC_RELAXED);
        }
        for (int i = 0; i < 256; i++) {
            if (filter_uv.data[i]) __atomic_fetch_or(&dst[384 + i], filter_uv.data[i], __ATOMIC_RELAXED);
        }
        for (int i = 0; i < 32; i++) {
            if (noskip_mask.data[i]) __atomic_fetch_or(&dst[640 + i], noskip_mask.data[i], __ATOMIC_RELAXED);
        }
    }
    uint8_t *cd = c->lf_cdef_u8 + off_c;
    if (c0 != -1) cd[0] = (uint8_t)(int8_t)c0;
    if (c1 != -1) cd[1] = (uint8_t)(int8_t)c1;
    if (c2 != -1) cd[2] = (uint8_t)(int8_t)c2;
    if (c3 != -1) cd[3] = (uint8_t)(int8_t)c3;
}

void ktv_av1_mt_commit_lr_sb(int64_t id, int64_t sb_idx, ktv_bytes_ro packed_108) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || sb_idx < 0 || !packed_108.data || packed_108.len < 108) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->lr_units_u8) return;
    int64_t off = 0;
    if (!ktv_mul_i64_ok(sb_idx, 108, &off) || !ktv_span_bounds_ok(c->lr_units_u8_len, off, 108)) return;
    for (int k = 0; k < 12; k++) {
        if (packed_108.data[k * 9] != 255) {
            memcpy(c->lr_units_u8 + off + k * 9, packed_108.data + k * 9, 9);
        }
    }
}

void ktv_av1_mt_pull_tmv_tile(
    int64_t id, ktv_u32_rw dst_mv, ktv_bytes_rw dst_ref,
    ktv_bytes_ro ref_slots, int32_t n_mfmvs,
    int32_t col0_8, int32_t col1_8, int32_t row0_8, int32_t row1_8) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || n_mfmvs <= 0 || n_mfmvs > 3 || !ref_slots.data || ref_slots.len < n_mfmvs) return;
    if (!dst_mv.data || !dst_ref.data) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->rp_pool_mv || !c->rp_pool_ref || c->rp_stride <= 0 || c->rp_frame_len <= 0) return;
    int32_t x0 = av1_imax(col0_8 - 8, 0);
    int32_t x1 = av1_imin(col1_8 + 8, c->iw8);
    int32_t y0 = av1_imax(row0_8, 0);
    int32_t y1 = av1_imin(row1_8, c->ih8);
    int32_t w = x1 - x0;
    if (w <= 0 || y1 <= y0 || c->rp_stride < x1) return;
    for (int32_t n = 0; n < n_mfmvs; n++) {
        uint8_t s = ref_slots.data[n];
        if (s >= 8) continue;
        int64_t base = 0, off = 0;
        if (!ktv_mul_i64_ok(s, c->rp_frame_len, &base) || !ktv_mul_i64_ok(y0, c->rp_stride, &off) ||
            !ktv_add_i64_ok(off, x0, &off) || !ktv_add_i64_ok(base, off, &off)) return;
        if (!ktv_plane_bounds_ok(c->rp_pool_mv_len, off, c->rp_stride, w, y1 - y0) ||
            !ktv_plane_bounds_ok(dst_mv.len, off, c->rp_stride, w, y1 - y0) ||
            !ktv_plane_bounds_ok(c->rp_pool_ref_len, off, c->rp_stride, w, y1 - y0) ||
            !ktv_plane_bounds_ok(dst_ref.len, off, c->rp_stride, w, y1 - y0)) return;
        for (int32_t y = y0; y < y1; y++) {
            int64_t ro = base + (int64_t)y * c->rp_stride + x0;
            memcpy(dst_mv.data + ro, c->rp_pool_mv + ro, (size_t)w * sizeof(uint32_t));
            memcpy(dst_ref.data + ro, c->rp_pool_ref + ro, (size_t)w);
        }
    }
}

void ktv_av1_mt_commit_tmv_rect(
    int64_t id, ktv_u32_ro src_mv, ktv_bytes_ro src_ref,
    int32_t col0_8, int32_t col1_8, int32_t row0_8, int32_t row1_8) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !src_mv.data || !src_ref.data) return;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->rp_pool_mv || !c->rp_pool_ref || c->rp_stride <= 0 || c->rp_frame_len <= 0) return;
    int32_t x0 = av1_imax(col0_8, 0);
    int32_t x1 = av1_imin(col1_8, c->iw8);
    int32_t y0 = av1_imax(row0_8, 0);
    int32_t y1 = av1_imin(row1_8, c->ih8);
    int32_t w = x1 - x0;
    if (w <= 0 || y1 <= y0 || c->rp_stride < x1) return;
    int64_t base = 0, off = 0;
    if (!ktv_mul_i64_ok(8, c->rp_frame_len, &base) || !ktv_mul_i64_ok(y0, c->rp_stride, &off) ||
        !ktv_add_i64_ok(off, x0, &off) || !ktv_add_i64_ok(base, off, &off)) return;
    if (!ktv_plane_bounds_ok(src_mv.len, off, c->rp_stride, w, y1 - y0) ||
        !ktv_plane_bounds_ok(c->rp_pool_mv_len, off, c->rp_stride, w, y1 - y0) ||
        !ktv_plane_bounds_ok(src_ref.len, off, c->rp_stride, w, y1 - y0) ||
        !ktv_plane_bounds_ok(c->rp_pool_ref_len, off, c->rp_stride, w, y1 - y0)) return;
    for (int32_t y = y0; y < y1; y++) {
        int64_t ro = base + (int64_t)y * c->rp_stride + x0;
        memcpy(c->rp_pool_mv + ro, src_mv.data + ro, (size_t)w * sizeof(uint32_t));
        memcpy(c->rp_pool_ref + ro, src_ref.data + ro, (size_t)w);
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

#if KTV_X86
static inline int32_t av1_pack_f8(const int8_t *f, int idx) {
    return (int32_t)((uint32_t)(uint16_t)(int16_t)f[idx] | ((uint32_t)(uint16_t)(int16_t)f[idx + 1] << 16));
}

static inline int16_t av1_pack_fu8(const int8_t *f, int idx) {
    return (int16_t)((uint16_t)(uint8_t)f[idx] | ((uint16_t)(uint8_t)f[idx + 1] << 8));
}

#define AV1_MADD8_ROW_ACC_256(sp, st, f01, f23, f45, f67, lo, hi) do { \
    __m256i ra_ = _mm256_loadu_si256((const __m256i *)((sp) - 3 * (st))); \
    __m256i rb_ = _mm256_loadu_si256((const __m256i *)((sp) - 2 * (st))); \
    (lo) = _mm256_madd_epi16(_mm256_unpacklo_epi16(ra_, rb_), (f01)); \
    (hi) = _mm256_madd_epi16(_mm256_unpackhi_epi16(ra_, rb_), (f01)); \
    ra_ = _mm256_loadu_si256((const __m256i *)((sp) - 1 * (st))); \
    rb_ = _mm256_loadu_si256((const __m256i *)((sp) + 0 * (st))); \
    (lo) = _mm256_add_epi32((lo), _mm256_madd_epi16(_mm256_unpacklo_epi16(ra_, rb_), (f23))); \
    (hi) = _mm256_add_epi32((hi), _mm256_madd_epi16(_mm256_unpackhi_epi16(ra_, rb_), (f23))); \
    ra_ = _mm256_loadu_si256((const __m256i *)((sp) + 1 * (st))); \
    rb_ = _mm256_loadu_si256((const __m256i *)((sp) + 2 * (st))); \
    (lo) = _mm256_add_epi32((lo), _mm256_madd_epi16(_mm256_unpacklo_epi16(ra_, rb_), (f45))); \
    (hi) = _mm256_add_epi32((hi), _mm256_madd_epi16(_mm256_unpackhi_epi16(ra_, rb_), (f45))); \
    ra_ = _mm256_loadu_si256((const __m256i *)((sp) + 3 * (st))); \
    rb_ = _mm256_loadu_si256((const __m256i *)((sp) + 4 * (st))); \
    (lo) = _mm256_add_epi32((lo), _mm256_madd_epi16(_mm256_unpacklo_epi16(ra_, rb_), (f67))); \
    (hi) = _mm256_add_epi32((hi), _mm256_madd_epi16(_mm256_unpackhi_epi16(ra_, rb_), (f67))); \
} while (0)

#define AV1_MADD8_H_ACC_256(p0, sh, f01, f23, f45, f67, lo, hi) do { \
    __m256i rb_ = _mm256_alignr_epi8((sh), (p0), 2); \
    (lo) = _mm256_madd_epi16(_mm256_unpacklo_epi16((p0), rb_), (f01)); \
    (hi) = _mm256_madd_epi16(_mm256_unpackhi_epi16((p0), rb_), (f01)); \
    __m256i ra_ = _mm256_alignr_epi8((sh), (p0), 4); \
    rb_ = _mm256_alignr_epi8((sh), (p0), 6); \
    (lo) = _mm256_add_epi32((lo), _mm256_madd_epi16(_mm256_unpacklo_epi16(ra_, rb_), (f23))); \
    (hi) = _mm256_add_epi32((hi), _mm256_madd_epi16(_mm256_unpackhi_epi16(ra_, rb_), (f23))); \
    ra_ = _mm256_alignr_epi8((sh), (p0), 8); \
    rb_ = _mm256_alignr_epi8((sh), (p0), 10); \
    (lo) = _mm256_add_epi32((lo), _mm256_madd_epi16(_mm256_unpacklo_epi16(ra_, rb_), (f45))); \
    (hi) = _mm256_add_epi32((hi), _mm256_madd_epi16(_mm256_unpackhi_epi16(ra_, rb_), (f45))); \
    ra_ = _mm256_alignr_epi8((sh), (p0), 12); \
    rb_ = _mm256_alignr_epi8((sh), (p0), 14); \
    (lo) = _mm256_add_epi32((lo), _mm256_madd_epi16(_mm256_unpacklo_epi16(ra_, rb_), (f67))); \
    (hi) = _mm256_add_epi32((hi), _mm256_madd_epi16(_mm256_unpackhi_epi16(ra_, rb_), (f67))); \
} while (0)

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_horiz_u8_to_i16_4tap_avx2(
    int16_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    const __m256i f23 = _mm256_set1_epi16(av1_pack_fu8(f, 2));
    const __m256i f45 = _mm256_set1_epi16(av1_pack_fu8(f, 4));
    const __m128i f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45);
    const __m256i rnd16 = _mm256_set1_epi16(2);
    const __m128i rnd16_128 = _mm_set1_epi16(2);
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *s = src + y * src_stride - 3;
        int16_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m128i p2 = _mm_loadu_si128((const __m128i *)(s + x + 2));
            __m128i hi = _mm_srli_si128(_mm_loadl_epi64((const __m128i *)(s + x + 13)), 5);
            __m128i p3 = _mm_alignr_epi8(hi, p2, 1);
            __m128i p4 = _mm_alignr_epi8(hi, p2, 2);
            __m128i p5 = _mm_alignr_epi8(hi, p2, 3);
            __m256i s23 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p2, p3), _mm_unpacklo_epi8(p2, p3)), f23);
            __m256i s45 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p4, p5), _mm_unpacklo_epi8(p4, p5)), f45);
            _mm256_storeu_si256((__m256i *)(d + x), _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(s23, s45), rnd16), 2));
        }
        if (x + 8 <= w) {
            __m128i p2 = _mm_loadl_epi64((const __m128i *)(s + x + 2));
            __m128i q = _mm_loadl_epi64((const __m128i *)(s + x + 5));
            __m128i v16 = _mm_unpacklo_epi64(p2, _mm_srli_si128(q, 5));
            __m128i p3 = _mm_srli_si128(v16, 1);
            __m128i p4 = _mm_srli_si128(v16, 2);
            __m128i p5 = _mm_srli_si128(v16, 3);
            __m128i sum16 = _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128),
                                          _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128));
            _mm_storeu_si128((__m128i *)(d + x), _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 2));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i p2 = _mm_loadl_epi64((const __m128i *)(s + x + 2));
            __m128i p3 = _mm_srli_si128(p2, 1);
            __m128i p4 = _mm_srli_si128(p2, 2);
            __m128i p5 = _mm_srli_si128(p2, 3);
            __m128i sum16 = _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128),
                                          _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128));
            _mm_storel_epi64((__m128i *)(d + x), _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 2));
            x += 4;
        }
        for (; x < w; x++) d[x] = (int16_t)((tap8_u8_scalar(src + y * src_stride + x, 1, f) + 2) >> 2);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_horiz_u8_to_i16_8tap_avx2(
    int16_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    const __m256i f01 = _mm256_set1_epi16(av1_pack_fu8(f, 0));
    const __m256i f23 = _mm256_set1_epi16(av1_pack_fu8(f, 2));
    const __m256i f45 = _mm256_set1_epi16(av1_pack_fu8(f, 4));
    const __m256i f67 = _mm256_set1_epi16(av1_pack_fu8(f, 6));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd16 = _mm256_set1_epi16(2);
    const __m128i rnd16_128 = _mm_set1_epi16(2);
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *s = src + y * src_stride - 3;
        int16_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s + x));
            __m128i hi16 = _mm_srli_si128(_mm_loadl_epi64((const __m128i *)(s + x + 15)), 1);
            __m128i pa = p0, pb = _mm_alignr_epi8(hi16, p0, 1);
            __m256i sum16 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(pa, pb), _mm_unpacklo_epi8(pa, pb)), f01);
            pa = _mm_alignr_epi8(hi16, p0, 2); pb = _mm_alignr_epi8(hi16, p0, 3);
            sum16 = _mm256_add_epi16(sum16, _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(pa, pb), _mm_unpacklo_epi8(pa, pb)), f23));
            pa = _mm_alignr_epi8(hi16, p0, 4); pb = _mm_alignr_epi8(hi16, p0, 5);
            sum16 = _mm256_add_epi16(sum16, _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(pa, pb), _mm_unpacklo_epi8(pa, pb)), f45));
            pa = _mm_alignr_epi8(hi16, p0, 6); pb = _mm_alignr_epi8(hi16, p0, 7);
            sum16 = _mm256_add_epi16(sum16, _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(pa, pb), _mm_unpacklo_epi8(pa, pb)), f67));
            _mm256_storeu_si256((__m256i *)(d + x), _mm256_srai_epi16(_mm256_add_epi16(sum16, rnd16), 2));
        }
        if (x + 8 <= w) {
            __m128i p0 = _mm_loadl_epi64((const __m128i *)(s + x));
            __m128i q0 = _mm_loadl_epi64((const __m128i *)(s + x + 7));
            __m128i v16 = _mm_unpacklo_epi64(p0, _mm_srli_si128(q0, 1));
            __m128i sum16 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p0, _mm_srli_si128(v16, 1)), f01_128);
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 2), _mm_srli_si128(v16, 3)), f23_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 4), _mm_srli_si128(v16, 5)), f45_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 6), _mm_srli_si128(v16, 7)), f67_128));
            _mm_storeu_si128((__m128i *)(d + x), _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 2));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i p0 = _mm_loadl_epi64((const __m128i *)(s + x));
            __m128i q0 = _mm_loadl_epi64((const __m128i *)(s + x + 3));
            __m128i v16 = _mm_unpacklo_epi64(p0, _mm_srli_si128(q0, 5));
            __m128i sum16 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p0, _mm_srli_si128(v16, 1)), f01_128);
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 2), _mm_srli_si128(v16, 3)), f23_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 4), _mm_srli_si128(v16, 5)), f45_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 6), _mm_srli_si128(v16, 7)), f67_128));
            _mm_storel_epi64((__m128i *)(d + x), _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 2));
            x += 4;
        }
        for (; x < w; x++) d[x] = (int16_t)((tap8_u8_scalar(src + y * src_stride + x, 1, f) + 2) >> 2);
    }
}

static inline void mc_horiz_u8_to_i16_avx2(
    int16_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    if (f[0] == 0 && f[1] == 0 && f[6] == 0 && f[7] == 0) {
        mc_horiz_u8_to_i16_4tap_avx2(dst, dst_stride, src, src_stride, w, h, f);
    } else {
        mc_horiz_u8_to_i16_8tap_avx2(dst, dst_stride, src, src_stride, w, h, f);
    }
}

KTV_TARGET_AVX2 static void mc_vert_i16_to_i16_avx2(
    int16_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    const __m256i f01 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[0] | ((uint32_t)(uint16_t)(int16_t)f[1] << 16)));
    const __m256i f23 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[2] | ((uint32_t)(uint16_t)(int16_t)f[3] << 16)));
    const __m256i f45 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[4] | ((uint32_t)(uint16_t)(int16_t)f[5] << 16)));
    const __m256i f67 = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)f[6] | ((uint32_t)(uint16_t)(int16_t)f[7] << 16)));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd = _mm256_set1_epi32(32);
    const __m128i rnd128 = _mm_set1_epi32(32);
    const int is4 = (f[0] == 0 && f[1] == 0 && f[6] == 0 && f[7] == 0);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const int16_t *sp = src + x;
        int16_t *dp = dst + x;
        if (is4) {
            __m256i r2 = _mm256_loadu_si256((const __m256i *)(sp - 1 * src_stride));
            __m256i r3 = _mm256_loadu_si256((const __m256i *)(sp + 0 * src_stride));
            __m256i r4 = _mm256_loadu_si256((const __m256i *)(sp + 1 * src_stride));
            const int16_t *s_in = sp + 2 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m256i r5 = _mm256_loadu_si256((const __m256i *)s_in);
                __m256i lo = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(r2, r3), f23),
                                              _mm256_madd_epi16(_mm256_unpacklo_epi16(r4, r5), f45));
                __m256i hi = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(r2, r3), f23),
                                              _mm256_madd_epi16(_mm256_unpackhi_epi16(r4, r5), f45));
                lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 6);
                hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 6);
                _mm256_storeu_si256((__m256i *)dp, _mm256_packs_epi32(lo, hi));
                r2 = r3; r3 = r4; r4 = r5;
            }
        } else {
            __m256i r0 = _mm256_loadu_si256((const __m256i *)(sp - 3 * src_stride));
            __m256i r1 = _mm256_loadu_si256((const __m256i *)(sp - 2 * src_stride));
            __m256i r2 = _mm256_loadu_si256((const __m256i *)(sp - 1 * src_stride));
            __m256i r3 = _mm256_loadu_si256((const __m256i *)(sp + 0 * src_stride));
            __m256i r4 = _mm256_loadu_si256((const __m256i *)(sp + 1 * src_stride));
            __m256i r5 = _mm256_loadu_si256((const __m256i *)(sp + 2 * src_stride));
            __m256i r6 = _mm256_loadu_si256((const __m256i *)(sp + 3 * src_stride));
            const int16_t *s_in = sp + 4 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m256i r7 = _mm256_loadu_si256((const __m256i *)s_in);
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
                _mm256_storeu_si256((__m256i *)dp, _mm256_packs_epi32(lo, hi));
                r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
            }
        }
    }
    if (x + 8 <= w) {
        const int16_t *sp = src + x;
        int16_t *dp = dst + x;
        if (is4) {
            __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
            __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
            __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
            const int16_t *s_in = sp + 2 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m128i r5 = _mm_loadu_si128((const __m128i *)s_in);
                __m128i lo = _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), f23_128),
                                           _mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), f45_128));
                __m128i hi = _mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(r2, r3), f23_128),
                                           _mm_madd_epi16(_mm_unpackhi_epi16(r4, r5), f45_128));
                lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6);
                hi = _mm_srai_epi32(_mm_add_epi32(hi, rnd128), 6);
                _mm_storeu_si128((__m128i *)dp, _mm_packs_epi32(lo, hi));
                r2 = r3; r3 = r4; r4 = r5;
            }
        } else {
            __m128i r0 = _mm_loadu_si128((const __m128i *)(sp - 3 * src_stride));
            __m128i r1 = _mm_loadu_si128((const __m128i *)(sp - 2 * src_stride));
            __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
            __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
            __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
            __m128i r5 = _mm_loadu_si128((const __m128i *)(sp + 2 * src_stride));
            __m128i r6 = _mm_loadu_si128((const __m128i *)(sp + 3 * src_stride));
            const int16_t *s_in = sp + 4 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m128i r7 = _mm_loadu_si128((const __m128i *)s_in);
                __m128i lo = _mm_add_epi32(
                    _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r0, r1), f01_128),
                                  _mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), f23_128)),
                    _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), f45_128),
                                  _mm_madd_epi16(_mm_unpacklo_epi16(r6, r7), f67_128)));
                __m128i hi = _mm_add_epi32(
                    _mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(r0, r1), f01_128),
                                  _mm_madd_epi16(_mm_unpackhi_epi16(r2, r3), f23_128)),
                    _mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(r4, r5), f45_128),
                                  _mm_madd_epi16(_mm_unpackhi_epi16(r6, r7), f67_128)));
                lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6);
                hi = _mm_srai_epi32(_mm_add_epi32(hi, rnd128), 6);
                _mm_storeu_si128((__m128i *)dp, _mm_packs_epi32(lo, hi));
                r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
            }
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const int16_t *sp = src + x;
        int16_t *dp = dst + x;
        if (is4) {
            __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
            __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
            __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
            const int16_t *s_in = sp + 2 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m128i r5 = _mm_loadl_epi64((const __m128i *)s_in);
                __m128i lo = _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), f23_128),
                                           _mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), f45_128));
                lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6);
                _mm_storel_epi64((__m128i *)dp, _mm_packs_epi32(lo, lo));
                r2 = r3; r3 = r4; r4 = r5;
            }
        } else {
            __m128i r0 = _mm_loadl_epi64((const __m128i *)(sp - 3 * src_stride));
            __m128i r1 = _mm_loadl_epi64((const __m128i *)(sp - 2 * src_stride));
            __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
            __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
            __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
            __m128i r5 = _mm_loadl_epi64((const __m128i *)(sp + 2 * src_stride));
            __m128i r6 = _mm_loadl_epi64((const __m128i *)(sp + 3 * src_stride));
            const int16_t *s_in = sp + 4 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m128i r7 = _mm_loadl_epi64((const __m128i *)s_in);
                __m128i lo = _mm_add_epi32(
                    _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r0, r1), f01_128),
                                  _mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), f23_128)),
                    _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), f45_128),
                                  _mm_madd_epi16(_mm_unpacklo_epi16(r6, r7), f67_128)));
                lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6);
                _mm_storel_epi64((__m128i *)dp, _mm_packs_epi32(lo, lo));
                r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
            }
        }
        x += 4;
    }
    for (; x < w; x++) {
        for (int64_t y = 0; y < h; y++) dst[y * dst_stride + x] = (int16_t)((tap8_i16_scalar(src + y * src_stride + x, src_stride, f) + 32) >> 6);
    }
}

KTV_TARGET_AVX2 static void mc_vert_u8_to_i16_avx2(
    int16_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    const __m256i f01 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[0] | ((uint16_t)(uint8_t)f[1] << 8)));
    const __m256i f23 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[2] | ((uint16_t)(uint8_t)f[3] << 8)));
    const __m256i f45 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[4] | ((uint16_t)(uint8_t)f[5] << 8)));
    const __m256i f67 = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)f[6] | ((uint16_t)(uint8_t)f[7] << 8)));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd16 = _mm256_set1_epi16(2);
    const __m128i rnd16_128 = _mm_set1_epi16(2);
    const int is4 = (f[0] == 0 && f[1] == 0 && f[6] == 0 && f[7] == 0);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const uint8_t *sp = src + x;
        int16_t *dp = dst + x;
        if (is4) {
            __m128i p2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
            __m128i p3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
            __m128i p4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
            const uint8_t *s_in = sp + 2 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m128i p5 = _mm_loadu_si128((const __m128i *)s_in);
                __m256i s23 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p2, p3), _mm_unpacklo_epi8(p2, p3)), f23);
                __m256i s45 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p4, p5), _mm_unpacklo_epi8(p4, p5)), f45);
                _mm256_storeu_si256((__m256i *)dp, _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(s23, s45), rnd16), 2));
                p2 = p3; p3 = p4; p4 = p5;
            }
        } else {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(sp - 3 * src_stride));
            __m128i p1 = _mm_loadu_si128((const __m128i *)(sp - 2 * src_stride));
            __m128i p2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
            __m128i p3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
            __m128i p4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
            __m128i p5 = _mm_loadu_si128((const __m128i *)(sp + 2 * src_stride));
            __m128i p6 = _mm_loadu_si128((const __m128i *)(sp + 3 * src_stride));
            const uint8_t *s_in = sp + 4 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m128i p7 = _mm_loadu_si128((const __m128i *)s_in);
                __m256i s01 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p0, p1), _mm_unpacklo_epi8(p0, p1)), f01);
                __m256i s23 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p2, p3), _mm_unpacklo_epi8(p2, p3)), f23);
                __m256i s45 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p4, p5), _mm_unpacklo_epi8(p4, p5)), f45);
                __m256i s67 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p6, p7), _mm_unpacklo_epi8(p6, p7)), f67);
                __m256i sum16 = _mm256_add_epi16(_mm256_add_epi16(s01, s23), _mm256_add_epi16(s45, s67));
                _mm256_storeu_si256((__m256i *)dp, _mm256_srai_epi16(_mm256_add_epi16(sum16, rnd16), 2));
                p0 = p1; p1 = p2; p2 = p3; p3 = p4; p4 = p5; p5 = p6; p6 = p7;
            }
        }
    }
    if (x + 8 <= w) {
        const uint8_t *sp = src + x;
        int16_t *dp = dst + x;
        if (is4) {
            __m128i p2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
            __m128i p3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
            __m128i p4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
            const uint8_t *s_in = sp + 2 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m128i p5 = _mm_loadl_epi64((const __m128i *)s_in);
                __m128i sum16 = _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128),
                                              _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128));
                _mm_storeu_si128((__m128i *)dp, _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 2));
                p2 = p3; p3 = p4; p4 = p5;
            }
        } else {
            __m128i p0 = _mm_loadl_epi64((const __m128i *)(sp - 3 * src_stride));
            __m128i p1 = _mm_loadl_epi64((const __m128i *)(sp - 2 * src_stride));
            __m128i p2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
            __m128i p3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
            __m128i p4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
            __m128i p5 = _mm_loadl_epi64((const __m128i *)(sp + 2 * src_stride));
            __m128i p6 = _mm_loadl_epi64((const __m128i *)(sp + 3 * src_stride));
            const uint8_t *s_in = sp + 4 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                __m128i p7 = _mm_loadl_epi64((const __m128i *)s_in);
                __m128i sum16 = _mm_add_epi16(
                    _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p0, p1), f01_128),
                                  _mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128)),
                    _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128),
                                  _mm_maddubs_epi16(_mm_unpacklo_epi8(p6, p7), f67_128)));
                _mm_storeu_si128((__m128i *)dp, _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 2));
                p0 = p1; p1 = p2; p2 = p3; p3 = p4; p4 = p5; p5 = p6; p6 = p7;
            }
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const uint8_t *sp = src + x;
        int16_t *dp = dst + x;
        if (is4) {
            uint32_t u2, u3, u4, u5;
            memcpy(&u2, sp - 1 * src_stride, 4); memcpy(&u3, sp + 0 * src_stride, 4); memcpy(&u4, sp + 1 * src_stride, 4);
            __m128i p2 = _mm_cvtsi32_si128((int32_t)u2), p3 = _mm_cvtsi32_si128((int32_t)u3), p4 = _mm_cvtsi32_si128((int32_t)u4);
            const uint8_t *s_in = sp + 2 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                memcpy(&u5, s_in, 4);
                __m128i p5 = _mm_cvtsi32_si128((int32_t)u5);
                __m128i sum16 = _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128),
                                              _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128));
                _mm_storel_epi64((__m128i *)dp, _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 2));
                p2 = p3; p3 = p4; p4 = p5;
            }
        } else {
            uint32_t u0, u1, u2, u3, u4, u5, u6, u7;
            memcpy(&u0, sp - 3 * src_stride, 4); memcpy(&u1, sp - 2 * src_stride, 4);
            memcpy(&u2, sp - 1 * src_stride, 4); memcpy(&u3, sp + 0 * src_stride, 4);
            memcpy(&u4, sp + 1 * src_stride, 4); memcpy(&u5, sp + 2 * src_stride, 4);
            memcpy(&u6, sp + 3 * src_stride, 4);
            __m128i p0 = _mm_cvtsi32_si128((int32_t)u0), p1 = _mm_cvtsi32_si128((int32_t)u1);
            __m128i p2 = _mm_cvtsi32_si128((int32_t)u2), p3 = _mm_cvtsi32_si128((int32_t)u3);
            __m128i p4 = _mm_cvtsi32_si128((int32_t)u4), p5 = _mm_cvtsi32_si128((int32_t)u5);
            __m128i p6 = _mm_cvtsi32_si128((int32_t)u6);
            const uint8_t *s_in = sp + 4 * src_stride;
            for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
                memcpy(&u7, s_in, 4);
                __m128i p7 = _mm_cvtsi32_si128((int32_t)u7);
                __m128i sum16 = _mm_add_epi16(
                    _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p0, p1), f01_128),
                                  _mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128)),
                    _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128),
                                  _mm_maddubs_epi16(_mm_unpacklo_epi8(p6, p7), f67_128)));
                _mm_storel_epi64((__m128i *)dp, _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 2));
                p0 = p1; p1 = p2; p2 = p3; p3 = p4; p4 = p5; p5 = p6; p6 = p7;
            }
        }
        x += 4;
    }
    for (; x < w; x++) {
        for (int64_t y = 0; y < h; y++) dst[y * dst_stride + x] = (int16_t)((tap8_u8_scalar(src + y * src_stride + x, src_stride, f) + 2) >> 2);
    }
}

KTV_TARGET_AVX2 static void mc_shl4_u8_to_i16_avx2(
    int16_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride, int64_t w, int64_t h) {
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *sr = src + y * src_stride;
        int16_t *tr = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i v = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(sr + x)));
            _mm256_storeu_si256((__m256i *)(tr + x), _mm256_slli_epi16(v, 4));
        }
        if (x + 8 <= w) {
            __m128i v = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(sr + x)));
            _mm_storeu_si128((__m128i *)(tr + x), _mm_slli_epi16(v, 4));
            x += 8;
        }
        if (x + 4 <= w) {
            uint32_t u;
            memcpy(&u, sr + x, 4);
            __m128i v = _mm_cvtepu8_epi16(_mm_cvtsi32_si128((int32_t)u));
            _mm_storel_epi64((__m128i *)(tr + x), _mm_slli_epi16(v, 4));
            x += 4;
        }
        for (; x < w; x++) tr[x] = (int16_t)((int32_t)sr[x] << 4);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_vert_i16_to_u8_4tap_avx2(
    uint8_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m128i f23_128 = _mm256_castsi256_si128(f23), f45_128 = _mm256_castsi256_si128(f45);
    const __m256i rnd = _mm256_set1_epi32(512);
    const __m128i rnd128 = _mm_set1_epi32(512);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const int16_t *sp = src + x;
        uint8_t *dp = dst + x;
        __m256i r2 = _mm256_loadu_si256((const __m256i *)(sp - 1 * src_stride));
        __m256i r3 = _mm256_loadu_si256((const __m256i *)(sp + 0 * src_stride));
        __m256i r4 = _mm256_loadu_si256((const __m256i *)(sp + 1 * src_stride));
        const int16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m256i r5 = _mm256_loadu_si256((const __m256i *)s_in);
            __m256i lo = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(r2, r3), f23),
                                          _mm256_madd_epi16(_mm256_unpacklo_epi16(r4, r5), f45));
            __m256i hi = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(r2, r3), f23),
                                          _mm256_madd_epi16(_mm256_unpackhi_epi16(r4, r5), f45));
            lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 10);
            hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 10);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            _mm_storeu_si128((__m128i *)dp, _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
            r2 = r3; r3 = r4; r4 = r5;
        }
    }
    if (x + 8 <= w) {
        const int16_t *sp = src + x;
        uint8_t *dp = dst + x;
        __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
        const int16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r5 = _mm_loadu_si128((const __m128i *)s_in);
            __m128i lo = _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), f23_128),
                                       _mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), f45_128));
            __m128i hi = _mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(r2, r3), f23_128),
                                       _mm_madd_epi16(_mm_unpackhi_epi16(r4, r5), f45_128));
            lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd128), 10);
            hi = _mm_srai_epi32(_mm_add_epi32(hi, rnd128), 10);
            __m128i p16 = _mm_packs_epi32(lo, hi);
            _mm_storel_epi64((__m128i *)dp, _mm_packus_epi16(p16, p16));
            r2 = r3; r3 = r4; r4 = r5;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const int16_t *sp = src + x;
        uint8_t *dp = dst + x;
        __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
        const int16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r5 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i lo = _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), f23_128),
                                       _mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), f45_128));
            lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd128), 10);
            __m128i p16 = _mm_packs_epi32(lo, lo);
            uint32_t out = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(p16, p16));
            memcpy(dp, &out, 4);
            r2 = r3; r3 = r4; r4 = r5;
        }
        x += 4;
    }
    for (; x < w; x++) {
        for (int64_t y = 0; y < h; y++) dst[y * dst_stride + x] = av1_clamp_u8((tap8_i16_scalar(src + y * src_stride + x, src_stride, f) + 512) >> 10);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_vert_i16_to_u8_8tap_avx2(
    uint8_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    const __m256i f01 = _mm256_set1_epi32(av1_pack_f8(f, 0));
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m256i f67 = _mm256_set1_epi32(av1_pack_f8(f, 6));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd = _mm256_set1_epi32(512);
    const __m128i rnd128 = _mm_set1_epi32(512);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const int16_t *sp = src + x;
        uint8_t *dp = dst + x;
        for (int64_t y = 0; y < h; y++, sp += src_stride, dp += dst_stride) {
            __m256i lo, hi;
            AV1_MADD8_ROW_ACC_256(sp, src_stride, f01, f23, f45, f67, lo, hi);
            lo = _mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 10);
            hi = _mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 10);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            _mm_storeu_si128((__m128i *)dp, _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
        }
    }
    if (x + 8 <= w) {
        const int16_t *sp = src + x;
        uint8_t *dp = dst + x;
        __m128i r0 = _mm_loadu_si128((const __m128i *)(sp - 3 * src_stride));
        __m128i r1 = _mm_loadu_si128((const __m128i *)(sp - 2 * src_stride));
        __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
        __m128i r5 = _mm_loadu_si128((const __m128i *)(sp + 2 * src_stride));
        __m128i r6 = _mm_loadu_si128((const __m128i *)(sp + 3 * src_stride));
        const int16_t *s_in = sp + 4 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r7 = _mm_loadu_si128((const __m128i *)s_in);
            __m128i lo = _mm_add_epi32(
                _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r0, r1), f01_128),
                              _mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), f23_128)),
                _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), f45_128),
                              _mm_madd_epi16(_mm_unpacklo_epi16(r6, r7), f67_128)));
            __m128i hi = _mm_add_epi32(
                _mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(r0, r1), f01_128),
                              _mm_madd_epi16(_mm_unpackhi_epi16(r2, r3), f23_128)),
                _mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(r4, r5), f45_128),
                              _mm_madd_epi16(_mm_unpackhi_epi16(r6, r7), f67_128)));
            lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd128), 10);
            hi = _mm_srai_epi32(_mm_add_epi32(hi, rnd128), 10);
            __m128i p16 = _mm_packs_epi32(lo, hi);
            _mm_storel_epi64((__m128i *)dp, _mm_packus_epi16(p16, p16));
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const int16_t *sp = src + x;
        uint8_t *dp = dst + x;
        __m128i r0 = _mm_loadl_epi64((const __m128i *)(sp - 3 * src_stride));
        __m128i r1 = _mm_loadl_epi64((const __m128i *)(sp - 2 * src_stride));
        __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
        __m128i r5 = _mm_loadl_epi64((const __m128i *)(sp + 2 * src_stride));
        __m128i r6 = _mm_loadl_epi64((const __m128i *)(sp + 3 * src_stride));
        const int16_t *s_in = sp + 4 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r7 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i lo = _mm_add_epi32(
                _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r0, r1), f01_128),
                              _mm_madd_epi16(_mm_unpacklo_epi16(r2, r3), f23_128)),
                _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(r4, r5), f45_128),
                              _mm_madd_epi16(_mm_unpacklo_epi16(r6, r7), f67_128)));
            lo = _mm_srai_epi32(_mm_add_epi32(lo, rnd128), 10);
            __m128i p16 = _mm_packs_epi32(lo, lo);
            uint32_t out = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(p16, p16));
            memcpy(dp, &out, 4);
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        x += 4;
    }
    for (; x < w; x++) {
        for (int64_t y = 0; y < h; y++) dst[y * dst_stride + x] = av1_clamp_u8((tap8_i16_scalar(src + y * src_stride + x, src_stride, f) + 512) >> 10);
    }
}

static inline void mc_vert_i16_to_u8_avx2(
    uint8_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f) {
    if (f[0] == 0 && f[1] == 0 && f[6] == 0 && f[7] == 0) {
        mc_vert_i16_to_u8_4tap_avx2(dst, dst_stride, src, src_stride, w, h, f);
    } else {
        mc_vert_i16_to_u8_8tap_avx2(dst, dst_stride, src, src_stride, w, h, f);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_1d_u8_to_u8_h4_avx2(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int32_t rnd_val) {
    const __m256i f23 = _mm256_set1_epi16(av1_pack_fu8(f, 2));
    const __m256i f45 = _mm256_set1_epi16(av1_pack_fu8(f, 4));
    const __m128i f23_128 = _mm256_castsi256_si128(f23), f45_128 = _mm256_castsi256_si128(f45);
    const __m256i rnd16 = _mm256_set1_epi16((int16_t)rnd_val);
    const __m128i rnd16_128 = _mm_set1_epi16((int16_t)rnd_val);
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *s = src + y * src_stride - 3;
        uint8_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m128i p2 = _mm_loadu_si128((const __m128i *)(s + x + 2));
            __m128i hi = _mm_srli_si128(_mm_loadl_epi64((const __m128i *)(s + x + 13)), 5);
            __m128i p3 = _mm_alignr_epi8(hi, p2, 1);
            __m128i p4 = _mm_alignr_epi8(hi, p2, 2);
            __m128i p5 = _mm_alignr_epi8(hi, p2, 3);
            __m256i s23 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p2, p3), _mm_unpacklo_epi8(p2, p3)), f23);
            __m256i s45 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p4, p5), _mm_unpacklo_epi8(p4, p5)), f45);
            __m256i p16 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(s23, s45), rnd16), 6);
            _mm_storeu_si128((__m128i *)(d + x), _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
        }
        if (x + 8 <= w) {
            __m128i p2 = _mm_loadl_epi64((const __m128i *)(s + x + 2));
            __m128i q = _mm_loadl_epi64((const __m128i *)(s + x + 5));
            __m128i v16 = _mm_unpacklo_epi64(p2, _mm_srli_si128(q, 5));
            __m128i sum16 = _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p2, _mm_srli_si128(v16, 1)), f23_128),
                                          _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 2), _mm_srli_si128(v16, 3)), f45_128));
            __m128i p16 = _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 6);
            _mm_storel_epi64((__m128i *)(d + x), _mm_packus_epi16(p16, p16));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i p2 = _mm_loadl_epi64((const __m128i *)(s + x + 2));
            __m128i sum16 = _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p2, _mm_srli_si128(p2, 1)), f23_128),
                                          _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(p2, 2), _mm_srli_si128(p2, 3)), f45_128));
            __m128i p16 = _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 6);
            uint32_t out = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(p16, p16));
            memcpy(d + x, &out, 4);
            x += 4;
        }
        for (; x < w; x++) d[x] = av1_clamp_u8((tap8_u8_scalar(src + y * src_stride + x, 1, f) + rnd_val) >> 6);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_1d_u8_to_u8_h8_avx2(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int32_t rnd_val) {
    const __m256i f01 = _mm256_set1_epi16(av1_pack_fu8(f, 0));
    const __m256i f23 = _mm256_set1_epi16(av1_pack_fu8(f, 2));
    const __m256i f45 = _mm256_set1_epi16(av1_pack_fu8(f, 4));
    const __m256i f67 = _mm256_set1_epi16(av1_pack_fu8(f, 6));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd16 = _mm256_set1_epi16((int16_t)rnd_val);
    const __m128i rnd16_128 = _mm_set1_epi16((int16_t)rnd_val);
    for (int64_t y = 0; y < h; y++) {
        const uint8_t *s = src + y * src_stride - 3;
        uint8_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s + x));
            __m128i hi16 = _mm_srli_si128(_mm_loadl_epi64((const __m128i *)(s + x + 15)), 1);
            __m128i pa = p0, pb = _mm_alignr_epi8(hi16, p0, 1);
            __m256i sum16 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(pa, pb), _mm_unpacklo_epi8(pa, pb)), f01);
            pa = _mm_alignr_epi8(hi16, p0, 2); pb = _mm_alignr_epi8(hi16, p0, 3);
            sum16 = _mm256_add_epi16(sum16, _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(pa, pb), _mm_unpacklo_epi8(pa, pb)), f23));
            pa = _mm_alignr_epi8(hi16, p0, 4); pb = _mm_alignr_epi8(hi16, p0, 5);
            sum16 = _mm256_add_epi16(sum16, _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(pa, pb), _mm_unpacklo_epi8(pa, pb)), f45));
            pa = _mm_alignr_epi8(hi16, p0, 6); pb = _mm_alignr_epi8(hi16, p0, 7);
            sum16 = _mm256_add_epi16(sum16, _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(pa, pb), _mm_unpacklo_epi8(pa, pb)), f67));
            __m256i p16 = _mm256_srai_epi16(_mm256_add_epi16(sum16, rnd16), 6);
            _mm_storeu_si128((__m128i *)(d + x), _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
        }
        if (x + 8 <= w) {
            __m128i p0 = _mm_loadl_epi64((const __m128i *)(s + x));
            __m128i q0 = _mm_loadl_epi64((const __m128i *)(s + x + 7));
            __m128i v16 = _mm_unpacklo_epi64(p0, _mm_srli_si128(q0, 1));
            __m128i sum16 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p0, _mm_srli_si128(v16, 1)), f01_128);
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 2), _mm_srli_si128(v16, 3)), f23_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 4), _mm_srli_si128(v16, 5)), f45_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 6), _mm_srli_si128(v16, 7)), f67_128));
            __m128i p16 = _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 6);
            _mm_storel_epi64((__m128i *)(d + x), _mm_packus_epi16(p16, p16));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i p0 = _mm_loadl_epi64((const __m128i *)(s + x));
            __m128i q0 = _mm_loadl_epi64((const __m128i *)(s + x + 3));
            __m128i v16 = _mm_unpacklo_epi64(p0, _mm_srli_si128(q0, 5));
            __m128i sum16 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p0, _mm_srli_si128(v16, 1)), f01_128);
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 2), _mm_srli_si128(v16, 3)), f23_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 4), _mm_srli_si128(v16, 5)), f45_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(_mm_srli_si128(v16, 6), _mm_srli_si128(v16, 7)), f67_128));
            __m128i p16 = _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 6);
            uint32_t out = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(p16, p16));
            memcpy(d + x, &out, 4);
            x += 4;
        }
        for (; x < w; x++) d[x] = av1_clamp_u8((tap8_u8_scalar(src + y * src_stride + x, 1, f) + rnd_val) >> 6);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_1d_u8_to_u8_v4_avx2(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val) {
    const __m256i f23 = _mm256_set1_epi16(av1_pack_fu8(f, 2));
    const __m256i f45 = _mm256_set1_epi16(av1_pack_fu8(f, 4));
    const __m128i f23_128 = _mm256_castsi256_si128(f23), f45_128 = _mm256_castsi256_si128(f45);
    const __m256i rnd16 = _mm256_set1_epi16((int16_t)rnd_val);
    const __m128i rnd16_128 = _mm_set1_epi16((int16_t)rnd_val);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const uint8_t *sp = src + x;
        uint8_t *dp = dst + x;
        __m128i p2 = _mm_loadu_si128((const __m128i *)(sp - 1 * tap_s));
        __m128i p3 = _mm_loadu_si128((const __m128i *)(sp + 0 * tap_s));
        __m128i p4 = _mm_loadu_si128((const __m128i *)(sp + 1 * tap_s));
        const uint8_t *s_in = sp + 2 * tap_s;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i p5 = _mm_loadu_si128((const __m128i *)s_in);
            __m256i s23 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p2, p3), _mm_unpacklo_epi8(p2, p3)), f23);
            __m256i s45 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p4, p5), _mm_unpacklo_epi8(p4, p5)), f45);
            __m256i p16 = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(s23, s45), rnd16), 6);
            _mm_storeu_si128((__m128i *)dp, _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
            p2 = p3; p3 = p4; p4 = p5;
        }
    }
    if (x + 8 <= w) {
        const uint8_t *sp = src + x;
        uint8_t *dp = dst + x;
        __m128i p2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * tap_s));
        __m128i p3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * tap_s));
        __m128i p4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * tap_s));
        const uint8_t *s_in = sp + 2 * tap_s;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i p5 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i sum16 = _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128),
                                          _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128));
            __m128i p16 = _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 6);
            _mm_storel_epi64((__m128i *)dp, _mm_packus_epi16(p16, p16));
            p2 = p3; p3 = p4; p4 = p5;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const uint8_t *sp = src + x;
        uint8_t *dp = dst + x;
        uint32_t u2, u3, u4, u5;
        memcpy(&u2, sp - 1 * tap_s, 4); memcpy(&u3, sp + 0 * tap_s, 4); memcpy(&u4, sp + 1 * tap_s, 4);
        __m128i p2 = _mm_cvtsi32_si128((int32_t)u2), p3 = _mm_cvtsi32_si128((int32_t)u3), p4 = _mm_cvtsi32_si128((int32_t)u4);
        const uint8_t *s_in = sp + 2 * tap_s;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            memcpy(&u5, s_in, 4);
            __m128i p5 = _mm_cvtsi32_si128((int32_t)u5);
            __m128i sum16 = _mm_add_epi16(_mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128),
                                          _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128));
            __m128i p16 = _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 6);
            uint32_t out = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(p16, p16));
            memcpy(dp, &out, 4);
            p2 = p3; p3 = p4; p4 = p5;
        }
        x += 4;
    }
    for (; x < w; x++) {
        for (int64_t y = 0; y < h; y++) dst[y * dst_stride + x] = av1_clamp_u8((tap8_u8_scalar(src + y * src_stride + x, tap_s, f) + rnd_val) >> 6);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_1d_u8_to_u8_v8_avx2(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val) {
    const __m256i f01 = _mm256_set1_epi16(av1_pack_fu8(f, 0));
    const __m256i f23 = _mm256_set1_epi16(av1_pack_fu8(f, 2));
    const __m256i f45 = _mm256_set1_epi16(av1_pack_fu8(f, 4));
    const __m256i f67 = _mm256_set1_epi16(av1_pack_fu8(f, 6));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd16 = _mm256_set1_epi16((int16_t)rnd_val);
    const __m128i rnd16_128 = _mm_set1_epi16((int16_t)rnd_val);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const uint8_t *sp = src + x;
        uint8_t *dp = dst + x;
        __m128i p0 = _mm_loadu_si128((const __m128i *)(sp - 3 * tap_s));
        __m128i p1 = _mm_loadu_si128((const __m128i *)(sp - 2 * tap_s));
        __m128i p2 = _mm_loadu_si128((const __m128i *)(sp - 1 * tap_s));
        __m128i p3 = _mm_loadu_si128((const __m128i *)(sp + 0 * tap_s));
        __m128i p4 = _mm_loadu_si128((const __m128i *)(sp + 1 * tap_s));
        __m128i p5 = _mm_loadu_si128((const __m128i *)(sp + 2 * tap_s));
        __m128i p6 = _mm_loadu_si128((const __m128i *)(sp + 3 * tap_s));
        const uint8_t *s_in = sp + 4 * tap_s;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i p7 = _mm_loadu_si128((const __m128i *)s_in);
            __m256i sum16 = _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p0, p1), _mm_unpacklo_epi8(p0, p1)), f01);
            sum16 = _mm256_add_epi16(sum16, _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p2, p3), _mm_unpacklo_epi8(p2, p3)), f23));
            sum16 = _mm256_add_epi16(sum16, _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p4, p5), _mm_unpacklo_epi8(p4, p5)), f45));
            sum16 = _mm256_add_epi16(sum16, _mm256_maddubs_epi16(_mm256_set_m128i(_mm_unpackhi_epi8(p6, p7), _mm_unpacklo_epi8(p6, p7)), f67));
            __m256i p16 = _mm256_srai_epi16(_mm256_add_epi16(sum16, rnd16), 6);
            _mm_storeu_si128((__m128i *)dp, _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
            p0 = p1; p1 = p2; p2 = p3; p3 = p4; p4 = p5; p5 = p6; p6 = p7;
        }
    }
    if (x + 8 <= w) {
        const uint8_t *sp = src + x;
        uint8_t *dp = dst + x;
        __m128i p0 = _mm_loadl_epi64((const __m128i *)(sp - 3 * tap_s));
        __m128i p1 = _mm_loadl_epi64((const __m128i *)(sp - 2 * tap_s));
        __m128i p2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * tap_s));
        __m128i p3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * tap_s));
        __m128i p4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * tap_s));
        __m128i p5 = _mm_loadl_epi64((const __m128i *)(sp + 2 * tap_s));
        __m128i p6 = _mm_loadl_epi64((const __m128i *)(sp + 3 * tap_s));
        const uint8_t *s_in = sp + 4 * tap_s;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i p7 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i sum16 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p0, p1), f01_128);
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(p6, p7), f67_128));
            __m128i p16 = _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 6);
            _mm_storel_epi64((__m128i *)dp, _mm_packus_epi16(p16, p16));
            p0 = p1; p1 = p2; p2 = p3; p3 = p4; p4 = p5; p5 = p6; p6 = p7;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const uint8_t *sp = src + x;
        uint8_t *dp = dst + x;
        uint32_t u0, u1, u2, u3, u4, u5, u6, u7;
        memcpy(&u0, sp - 3 * tap_s, 4); memcpy(&u1, sp - 2 * tap_s, 4);
        memcpy(&u2, sp - 1 * tap_s, 4); memcpy(&u3, sp + 0 * tap_s, 4);
        memcpy(&u4, sp + 1 * tap_s, 4); memcpy(&u5, sp + 2 * tap_s, 4);
        memcpy(&u6, sp + 3 * tap_s, 4);
        __m128i p0 = _mm_cvtsi32_si128((int32_t)u0), p1 = _mm_cvtsi32_si128((int32_t)u1);
        __m128i p2 = _mm_cvtsi32_si128((int32_t)u2), p3 = _mm_cvtsi32_si128((int32_t)u3);
        __m128i p4 = _mm_cvtsi32_si128((int32_t)u4), p5 = _mm_cvtsi32_si128((int32_t)u5);
        __m128i p6 = _mm_cvtsi32_si128((int32_t)u6);
        const uint8_t *s_in = sp + 4 * tap_s;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            memcpy(&u7, s_in, 4);
            __m128i p7 = _mm_cvtsi32_si128((int32_t)u7);
            __m128i sum16 = _mm_maddubs_epi16(_mm_unpacklo_epi8(p0, p1), f01_128);
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(p2, p3), f23_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(p4, p5), f45_128));
            sum16 = _mm_add_epi16(sum16, _mm_maddubs_epi16(_mm_unpacklo_epi8(p6, p7), f67_128));
            __m128i p16 = _mm_srai_epi16(_mm_add_epi16(sum16, rnd16_128), 6);
            uint32_t out = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(p16, p16));
            memcpy(dp, &out, 4);
            p0 = p1; p1 = p2; p2 = p3; p3 = p4; p4 = p5; p5 = p6; p6 = p7;
        }
        x += 4;
    }
    for (; x < w; x++) {
        for (int64_t y = 0; y < h; y++) dst[y * dst_stride + x] = av1_clamp_u8((tap8_u8_scalar(src + y * src_stride + x, tap_s, f) + rnd_val) >> 6);
    }
}

static inline void mc_1d_u8_to_u8_avx2(
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val) {
    const int is4 = (f[0] == 0 && f[1] == 0 && f[6] == 0 && f[7] == 0);
    if (tap_s == 1) {
        if (is4) mc_1d_u8_to_u8_h4_avx2(dst, dst_stride, src, src_stride, w, h, f, rnd_val);
        else mc_1d_u8_to_u8_h8_avx2(dst, dst_stride, src, src_stride, w, h, f, rnd_val);
    } else {
        if (is4) mc_1d_u8_to_u8_v4_avx2(dst, dst_stride, src, src_stride, w, h, f, tap_s, rnd_val);
        else mc_1d_u8_to_u8_v8_avx2(dst, dst_stride, src, src_stride, w, h, f, tap_s, rnd_val);
    }
}
#endif

void ktv_av1_mc_put_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    ktv_bytes_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid) {
    if (!dst.data || !src.data) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    if (!av1_mc_src_bounds_ok(src.len, src_off, src_stride, w, h, fh_off, fv_off)) return;
#if KTV_X86
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
#endif
    uint8_t *d = dst.data + dst_off;
    const uint8_t *s = src.data + src_off;
    if (fh_off >= 0 && fv_off >= 0) {
        if (!mid.data || (h + 7) * 128 > mid.len || w > 128) return;
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
#if KTV_X86
        if (use_avx2 && w >= 4) {
            mc_horiz_u8_to_i16_avx2(mid.data, 128, s - 3 * src_stride, src_stride, w, h + 7, fh);
            mc_vert_i16_to_u8_avx2(d, dst_stride, mid.data + 3 * 128, 128, w, h, fv);
        } else
#endif
        {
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
#if KTV_X86
        if (use_avx2 && w >= 4) {
            mc_1d_u8_to_u8_avx2(d, dst_stride, s, src_stride, w, h, f, tap_s, rnd);
        } else
#endif
        {
            for (int64_t y = 0; y < h; y++) {
                const uint8_t *sr = s + y * src_stride;
                uint8_t *dr = d + y * dst_stride;
                for (int64_t x = 0; x < w; x++) dr[x] = av1_clamp_u8((tap8_u8_scalar(sr + x, tap_s, f) + rnd) >> 6);
            }
        }
    } else {
        if (w == 4) {
            for (int64_t y = 0; y < h; y++) {
                uint32_t v;
                memcpy(&v, s + y * src_stride, 4);
                memcpy(d + y * dst_stride, &v, 4);
            }
        } else if (w == 8) {
            for (int64_t y = 0; y < h; y++) {
                uint64_t v;
                memcpy(&v, s + y * src_stride, 8);
                memcpy(d + y * dst_stride, &v, 8);
            }
        } else if (w == 16) {
            for (int64_t y = 0; y < h; y++) memcpy(d + y * dst_stride, s + y * src_stride, 16);
        } else {
            for (int64_t y = 0; y < h; y++) memcpy(d + y * dst_stride, s + y * src_stride, (size_t)w);
        }
    }
}

void ktv_av1_mc_prep_u8(
    ktv_i16_rw tmp, ktv_bytes_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid) {
    if (!tmp.data || !src.data) return;
    if (!av1_mc_src_bounds_ok(src.len, src_off, src_stride, w, h, fh_off, fv_off)) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, w, w, h)) return;
#if KTV_X86
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
#endif
    const uint8_t *s = src.data + src_off;
    if (fh_off >= 0 && fv_off >= 0) {
        if (!mid.data || (h + 7) * 128 > mid.len || w > 128) return;
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
#if KTV_X86
        if (use_avx2 && w >= 4) {
            mc_horiz_u8_to_i16_avx2(mid.data, 128, s - 3 * src_stride, src_stride, w, h + 7, fh);
            mc_vert_i16_to_i16_avx2(tmp.data, w, mid.data + 3 * 128, 128, w, h, fv);
        } else
#endif
        {
            for (int64_t y = 0; y < h + 7; y++) {
                const uint8_t *sr = s + (y - 3) * src_stride;
                int16_t *mr = mid.data + y * 128;
                for (int64_t x = 0; x < w; x++) mr[x] = (int16_t)((tap8_u8_scalar(sr + x, 1, fh) + 2) >> 2);
            }
            for (int64_t y = 0; y < h; y++) {
                const int16_t *mr = mid.data + (y + 3) * 128;
                int16_t *tr = tmp.data + y * w;
                for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)((tap8_i16_scalar(mr + x, 128, fv) + 32) >> 6);
            }
        }
    } else if (fh_off >= 0) {
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
#if KTV_X86
        if (use_avx2 && w >= 4) {
            mc_horiz_u8_to_i16_avx2(tmp.data, w, s, src_stride, w, h, fh);
        } else
#endif
        {
            for (int64_t y = 0; y < h; y++) {
                const uint8_t *sr = s + y * src_stride;
                int16_t *tr = tmp.data + y * w;
                for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)((tap8_u8_scalar(sr + x, 1, fh) + 2) >> 2);
            }
        }
    } else if (fv_off >= 0) {
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
#if KTV_X86
        if (use_avx2 && w >= 4) {
            mc_vert_u8_to_i16_avx2(tmp.data, w, s, src_stride, w, h, fv);
        } else
#endif
        {
            for (int64_t y = 0; y < h; y++) {
                const uint8_t *sr = s + y * src_stride;
                int16_t *tr = tmp.data + y * w;
                for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)((tap8_u8_scalar(sr + x, src_stride, fv) + 2) >> 2);
            }
        }
    } else {
#if KTV_X86
        if (use_avx2 && w >= 4) {
            mc_shl4_u8_to_i16_avx2(tmp.data, w, s, src_stride, w, h);
        } else
#endif
        {
            for (int64_t y = 0; y < h; y++) {
                const uint8_t *sr = s + y * src_stride;
                int16_t *tr = tmp.data + y * w;
                for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)((int32_t)sr[x] << 4);
            }
        }
    }
}

#if KTV_X86
#define AV1_MADD8_256(r0, r1, r2, r3, r4, r5, r6, r7, f01, f23, f45, f67, lo_out, hi_out) do { \
    (lo_out) = _mm256_add_epi32( \
        _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16((r0), (r1)), (f01)), \
                         _mm256_madd_epi16(_mm256_unpacklo_epi16((r2), (r3)), (f23))), \
        _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16((r4), (r5)), (f45)), \
                         _mm256_madd_epi16(_mm256_unpacklo_epi16((r6), (r7)), (f67)))); \
    (hi_out) = _mm256_add_epi32( \
        _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16((r0), (r1)), (f01)), \
                         _mm256_madd_epi16(_mm256_unpackhi_epi16((r2), (r3)), (f23))), \
        _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16((r4), (r5)), (f45)), \
                         _mm256_madd_epi16(_mm256_unpackhi_epi16((r6), (r7)), (f67)))); \
} while (0)

#define AV1_MADD4_256(r2, r3, r4, r5, f23, f45, lo_out, hi_out) do { \
    (lo_out) = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16((r2), (r3)), (f23)), \
                                _mm256_madd_epi16(_mm256_unpacklo_epi16((r4), (r5)), (f45))); \
    (hi_out) = _mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16((r2), (r3)), (f23)), \
                                _mm256_madd_epi16(_mm256_unpackhi_epi16((r4), (r5)), (f45))); \
} while (0)

#define AV1_MADD8_128(r0, r1, r2, r3, r4, r5, r6, r7, f01, f23, f45, f67, lo_out, hi_out) do { \
    (lo_out) = _mm_add_epi32( \
        _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16((r0), (r1)), (f01)), \
                      _mm_madd_epi16(_mm_unpacklo_epi16((r2), (r3)), (f23))), \
        _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16((r4), (r5)), (f45)), \
                      _mm_madd_epi16(_mm_unpacklo_epi16((r6), (r7)), (f67)))); \
    (hi_out) = _mm_add_epi32( \
        _mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16((r0), (r1)), (f01)), \
                      _mm_madd_epi16(_mm_unpackhi_epi16((r2), (r3)), (f23))), \
        _mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16((r4), (r5)), (f45)), \
                      _mm_madd_epi16(_mm_unpackhi_epi16((r6), (r7)), (f67)))); \
} while (0)

#define AV1_MADD4_128(r2, r3, r4, r5, f23, f45, lo_out, hi_out) do { \
    (lo_out) = _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16((r2), (r3)), (f23)), \
                             _mm_madd_epi16(_mm_unpacklo_epi16((r4), (r5)), (f45))); \
    (hi_out) = _mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16((r2), (r3)), (f23)), \
                             _mm_madd_epi16(_mm_unpackhi_epi16((r4), (r5)), (f45))); \
} while (0)

#define AV1_MADD8_128_LO(r0, r1, r2, r3, r4, r5, r6, r7, f01, f23, f45, f67) \
    _mm_add_epi32( \
        _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16((r0), (r1)), (f01)), \
                      _mm_madd_epi16(_mm_unpacklo_epi16((r2), (r3)), (f23))), \
        _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16((r4), (r5)), (f45)), \
                      _mm_madd_epi16(_mm_unpacklo_epi16((r6), (r7)), (f67))))

#define AV1_MADD4_128_LO(r2, r3, r4, r5, f23, f45) \
    _mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16((r2), (r3)), (f23)), \
                  _mm_madd_epi16(_mm_unpacklo_epi16((r4), (r5)), (f45)))

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_1d_u16_to_u16_v4_avx2(
    uint16_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val, int32_t max_px) {
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m128i f23_128 = _mm256_castsi256_si128(f23), f45_128 = _mm256_castsi256_si128(f45);
    const __m256i rnd = _mm256_set1_epi32(rnd_val), vmax = _mm256_set1_epi32(max_px), vzero = _mm256_setzero_si256();
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vmax128 = _mm256_castsi256_si128(vmax), vzero128 = _mm256_castsi256_si128(vzero);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const uint16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m256i r2 = _mm256_loadu_si256((const __m256i *)(sp - 1 * src_stride));
        __m256i r3 = _mm256_loadu_si256((const __m256i *)(sp + 0 * src_stride));
        __m256i r4 = _mm256_loadu_si256((const __m256i *)(sp + 1 * src_stride));
        const uint16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m256i r5 = _mm256_loadu_si256((const __m256i *)s_in);
            __m256i lo, hi;
            AV1_MADD4_256(r2, r3, r4, r5, f23, f45, lo, hi);
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 6), vzero), vmax);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 6), vzero), vmax);
            _mm256_storeu_si256((__m256i *)dp, _mm256_packus_epi32(lo, hi));
            r2 = r3; r3 = r4; r4 = r5;
        }
    }
    if (x + 8 <= w) {
        const uint16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
        const uint16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r5 = _mm_loadu_si128((const __m128i *)s_in);
            __m128i lo, hi;
            AV1_MADD4_128(r2, r3, r4, r5, f23_128, f45_128, lo, hi);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6), vzero128), vmax128);
            hi = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(hi, rnd128), 6), vzero128), vmax128);
            _mm_storeu_si128((__m128i *)dp, _mm_packus_epi32(lo, hi));
            r2 = r3; r3 = r4; r4 = r5;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const uint16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
        const uint16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r5 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i lo = AV1_MADD4_128_LO(r2, r3, r4, r5, f23_128, f45_128);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6), vzero128), vmax128);
            _mm_storel_epi64((__m128i *)dp, _mm_packus_epi32(lo, lo));
            r2 = r3; r3 = r4; r4 = r5;
        }
        x += 4;
    }
    if (x < w) {
        for (int64_t y = 0; y < h; y++) {
            const uint16_t *s = src + y * src_stride;
            uint16_t *d = dst + y * dst_stride;
            for (int64_t xx = x; xx < w; xx++) d[xx] = (uint16_t)av1_iclip((tap8_u16_scalar(s + xx, tap_s, f) + rnd_val) >> 6, 0, max_px);
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_1d_u16_to_u16_v8_avx2(
    uint16_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val, int32_t max_px) {
    const __m256i f01 = _mm256_set1_epi32(av1_pack_f8(f, 0));
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m256i f67 = _mm256_set1_epi32(av1_pack_f8(f, 6));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd = _mm256_set1_epi32(rnd_val), vmax = _mm256_set1_epi32(max_px), vzero = _mm256_setzero_si256();
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vmax128 = _mm256_castsi256_si128(vmax), vzero128 = _mm256_castsi256_si128(vzero);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const uint16_t *sp = src + x;
        uint16_t *dp = dst + x;
        for (int64_t y = 0; y < h; y++, sp += src_stride, dp += dst_stride) {
            __m256i lo, hi;
            AV1_MADD8_ROW_ACC_256(sp, src_stride, f01, f23, f45, f67, lo, hi);
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 6), vzero), vmax);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 6), vzero), vmax);
            _mm256_storeu_si256((__m256i *)dp, _mm256_packus_epi32(lo, hi));
        }
    }
    if (x + 8 <= w) {
        const uint16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m128i r0 = _mm_loadu_si128((const __m128i *)(sp - 3 * src_stride));
        __m128i r1 = _mm_loadu_si128((const __m128i *)(sp - 2 * src_stride));
        __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
        __m128i r5 = _mm_loadu_si128((const __m128i *)(sp + 2 * src_stride));
        __m128i r6 = _mm_loadu_si128((const __m128i *)(sp + 3 * src_stride));
        const uint16_t *s_in = sp + 4 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r7 = _mm_loadu_si128((const __m128i *)s_in);
            __m128i lo, hi;
            AV1_MADD8_128(r0, r1, r2, r3, r4, r5, r6, r7, f01_128, f23_128, f45_128, f67_128, lo, hi);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6), vzero128), vmax128);
            hi = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(hi, rnd128), 6), vzero128), vmax128);
            _mm_storeu_si128((__m128i *)dp, _mm_packus_epi32(lo, hi));
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const uint16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m128i r0 = _mm_loadl_epi64((const __m128i *)(sp - 3 * src_stride));
        __m128i r1 = _mm_loadl_epi64((const __m128i *)(sp - 2 * src_stride));
        __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
        __m128i r5 = _mm_loadl_epi64((const __m128i *)(sp + 2 * src_stride));
        __m128i r6 = _mm_loadl_epi64((const __m128i *)(sp + 3 * src_stride));
        const uint16_t *s_in = sp + 4 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r7 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i lo = AV1_MADD8_128_LO(r0, r1, r2, r3, r4, r5, r6, r7, f01_128, f23_128, f45_128, f67_128);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6), vzero128), vmax128);
            _mm_storel_epi64((__m128i *)dp, _mm_packus_epi32(lo, lo));
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        x += 4;
    }
    if (x < w) {
        for (int64_t y = 0; y < h; y++) {
            const uint16_t *s = src + y * src_stride;
            uint16_t *d = dst + y * dst_stride;
            for (int64_t xx = x; xx < w; xx++) d[xx] = (uint16_t)av1_iclip((tap8_u16_scalar(s + xx, tap_s, f) + rnd_val) >> 6, 0, max_px);
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_1d_u16_to_u16_h4_avx2(
    uint16_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int32_t rnd_val, int32_t max_px) {
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m128i f23_128 = _mm256_castsi256_si128(f23), f45_128 = _mm256_castsi256_si128(f45);
    const __m256i rnd = _mm256_set1_epi32(rnd_val), vmax = _mm256_set1_epi32(max_px), vzero = _mm256_setzero_si256();
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vmax128 = _mm256_castsi256_si128(vmax), vzero128 = _mm256_castsi256_si128(vzero);
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *s = src + y * src_stride;
        uint16_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i p0 = _mm256_loadu_si256((const __m256i *)(s - 1 + x));
            __m128i p1 = _mm_loadl_epi64((const __m128i *)(s + 15 + x));
            __m256i sh = _mm256_permute2x128_si256(p0, _mm256_castsi128_si256(p1), 0x21);
            __m256i lo, hi;
            AV1_MADD4_256(p0, _mm256_alignr_epi8(sh, p0, 2), _mm256_alignr_epi8(sh, p0, 4), _mm256_alignr_epi8(sh, p0, 6), f23, f45, lo, hi);
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 6), vzero), vmax);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 6), vzero), vmax);
            _mm256_storeu_si256((__m256i *)(d + x), _mm256_packus_epi32(lo, hi));
        }
        if (x + 8 <= w) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s - 1 + x));
            __m128i p1 = _mm_loadl_epi64((const __m128i *)(s + 7 + x));
            __m128i lo, hi;
            AV1_MADD4_128(p0, _mm_alignr_epi8(p1, p0, 2), _mm_alignr_epi8(p1, p0, 4), _mm_alignr_epi8(p1, p0, 6), f23_128, f45_128, lo, hi);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6), vzero128), vmax128);
            hi = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(hi, rnd128), 6), vzero128), vmax128);
            _mm_storeu_si128((__m128i *)(d + x), _mm_packus_epi32(lo, hi));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s - 1 + x));
            __m128i lo = AV1_MADD4_128_LO(p0, _mm_srli_si128(p0, 2), _mm_srli_si128(p0, 4), _mm_srli_si128(p0, 6), f23_128, f45_128);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6), vzero128), vmax128);
            _mm_storel_epi64((__m128i *)(d + x), _mm_packus_epi32(lo, lo));
            x += 4;
        }
        for (; x < w; x++) d[x] = (uint16_t)av1_iclip((tap8_u16_scalar(s + x, 1, f) + rnd_val) >> 6, 0, max_px);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_1d_u16_to_u16_h8_avx2(
    uint16_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int32_t rnd_val, int32_t max_px) {
    const __m256i f01 = _mm256_set1_epi32(av1_pack_f8(f, 0));
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m256i f67 = _mm256_set1_epi32(av1_pack_f8(f, 6));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd = _mm256_set1_epi32(rnd_val), vmax = _mm256_set1_epi32(max_px), vzero = _mm256_setzero_si256();
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vmax128 = _mm256_castsi256_si128(vmax), vzero128 = _mm256_castsi256_si128(vzero);
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *s = src + y * src_stride;
        uint16_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i p0 = _mm256_loadu_si256((const __m256i *)(s - 3 + x));
            __m128i p1 = _mm_srli_si128(_mm_loadu_si128((const __m128i *)(s + 12 + x)), 2);
            __m256i sh = _mm256_permute2x128_si256(p0, _mm256_castsi128_si256(p1), 0x21);
            __m256i lo, hi;
            AV1_MADD8_H_ACC_256(p0, sh, f01, f23, f45, f67, lo, hi);
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 6), vzero), vmax);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 6), vzero), vmax);
            _mm256_storeu_si256((__m256i *)(d + x), _mm256_packus_epi32(lo, hi));
        }
        if (x + 8 <= w) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s - 3 + x));
            __m128i sh = _mm_srli_si128(_mm_loadu_si128((const __m128i *)(s + 4 + x)), 2);
            __m128i lo, hi;
            AV1_MADD8_128(p0, _mm_alignr_epi8(sh, p0, 2), _mm_alignr_epi8(sh, p0, 4), _mm_alignr_epi8(sh, p0, 6),
                          _mm_alignr_epi8(sh, p0, 8), _mm_alignr_epi8(sh, p0, 10), _mm_alignr_epi8(sh, p0, 12), _mm_alignr_epi8(sh, p0, 14),
                          f01_128, f23_128, f45_128, f67_128, lo, hi);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6), vzero128), vmax128);
            hi = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(hi, rnd128), 6), vzero128), vmax128);
            _mm_storeu_si128((__m128i *)(d + x), _mm_packus_epi32(lo, hi));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s - 3 + x));
            __m128i sh = _mm_srli_si128(_mm_loadl_epi64((const __m128i *)(s + 4 + x)), 2);
            __m128i lo = AV1_MADD8_128_LO(p0, _mm_alignr_epi8(sh, p0, 2), _mm_alignr_epi8(sh, p0, 4), _mm_alignr_epi8(sh, p0, 6),
                                          _mm_alignr_epi8(sh, p0, 8), _mm_alignr_epi8(sh, p0, 10), _mm_alignr_epi8(sh, p0, 12), _mm_alignr_epi8(sh, p0, 14),
                                          f01_128, f23_128, f45_128, f67_128);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 6), vzero128), vmax128);
            _mm_storel_epi64((__m128i *)(d + x), _mm_packus_epi32(lo, lo));
            x += 4;
        }
        for (; x < w; x++) d[x] = (uint16_t)av1_iclip((tap8_u16_scalar(s + x, 1, f) + rnd_val) >> 6, 0, max_px);
    }
}

static inline void mc_1d_u16_to_u16_avx2(
    uint16_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val, int32_t max_px) {
    const int is4 = (f[0] == 0 && f[1] == 0 && f[6] == 0 && f[7] == 0);
    if (tap_s != 1) {
        if (is4) mc_1d_u16_to_u16_v4_avx2(dst, dst_stride, src, src_stride, w, h, f, tap_s, rnd_val, max_px);
        else mc_1d_u16_to_u16_v8_avx2(dst, dst_stride, src, src_stride, w, h, f, tap_s, rnd_val, max_px);
    } else {
        if (is4) mc_1d_u16_to_u16_h4_avx2(dst, dst_stride, src, src_stride, w, h, f, rnd_val, max_px);
        else mc_1d_u16_to_u16_h8_avx2(dst, dst_stride, src, src_stride, w, h, f, rnd_val, max_px);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_16_to_i16_v4_avx2(
    int16_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val, int32_t sh, int32_t bias) {
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m128i f23_128 = _mm256_castsi256_si128(f23), f45_128 = _mm256_castsi256_si128(f45);
    const __m256i rnd = _mm256_set1_epi32(rnd_val), vbias = _mm256_set1_epi32(bias);
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vbias128 = _mm256_castsi256_si128(vbias);
    const __m128i vsh = _mm_cvtsi32_si128(sh);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const int16_t *sp = src + x;
        int16_t *dp = dst + x;
        __m256i r2 = _mm256_loadu_si256((const __m256i *)(sp - 1 * src_stride));
        __m256i r3 = _mm256_loadu_si256((const __m256i *)(sp + 0 * src_stride));
        __m256i r4 = _mm256_loadu_si256((const __m256i *)(sp + 1 * src_stride));
        const int16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m256i r5 = _mm256_loadu_si256((const __m256i *)s_in);
            __m256i lo, hi;
            AV1_MADD4_256(r2, r3, r4, r5, f23, f45, lo, hi);
            lo = _mm256_sub_epi32(_mm256_sra_epi32(_mm256_add_epi32(lo, rnd), vsh), vbias);
            hi = _mm256_sub_epi32(_mm256_sra_epi32(_mm256_add_epi32(hi, rnd), vsh), vbias);
            _mm256_storeu_si256((__m256i *)dp, _mm256_packs_epi32(lo, hi));
            r2 = r3; r3 = r4; r4 = r5;
        }
    }
    if (x + 8 <= w) {
        const int16_t *sp = src + x;
        int16_t *dp = dst + x;
        __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
        const int16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r5 = _mm_loadu_si128((const __m128i *)s_in);
            __m128i lo, hi;
            AV1_MADD4_128(r2, r3, r4, r5, f23_128, f45_128, lo, hi);
            lo = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(lo, rnd128), vsh), vbias128);
            hi = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(hi, rnd128), vsh), vbias128);
            _mm_storeu_si128((__m128i *)dp, _mm_packs_epi32(lo, hi));
            r2 = r3; r3 = r4; r4 = r5;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const int16_t *sp = src + x;
        int16_t *dp = dst + x;
        __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
        const int16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r5 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i lo = AV1_MADD4_128_LO(r2, r3, r4, r5, f23_128, f45_128);
            lo = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(lo, rnd128), vsh), vbias128);
            _mm_storel_epi64((__m128i *)dp, _mm_packs_epi32(lo, lo));
            r2 = r3; r3 = r4; r4 = r5;
        }
        x += 4;
    }
    if (x < w) {
        for (int64_t y = 0; y < h; y++) {
            const int16_t *s = src + y * src_stride;
            int16_t *d = dst + y * dst_stride;
            for (int64_t xx = x; xx < w; xx++) d[xx] = (int16_t)(((tap8_i16_scalar(s + xx, tap_s, f) + rnd_val) >> sh) - bias);
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_16_to_i16_v8_avx2(
    int16_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val, int32_t sh, int32_t bias) {
    const __m256i f01 = _mm256_set1_epi32(av1_pack_f8(f, 0));
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m256i f67 = _mm256_set1_epi32(av1_pack_f8(f, 6));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd = _mm256_set1_epi32(rnd_val), vbias = _mm256_set1_epi32(bias);
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vbias128 = _mm256_castsi256_si128(vbias);
    const __m128i vsh = _mm_cvtsi32_si128(sh);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const int16_t *sp = src + x;
        int16_t *dp = dst + x;
        for (int64_t y = 0; y < h; y++, sp += src_stride, dp += dst_stride) {
            __m256i lo, hi;
            AV1_MADD8_ROW_ACC_256(sp, src_stride, f01, f23, f45, f67, lo, hi);
            lo = _mm256_sub_epi32(_mm256_sra_epi32(_mm256_add_epi32(lo, rnd), vsh), vbias);
            hi = _mm256_sub_epi32(_mm256_sra_epi32(_mm256_add_epi32(hi, rnd), vsh), vbias);
            _mm256_storeu_si256((__m256i *)dp, _mm256_packs_epi32(lo, hi));
        }
    }
    if (x + 8 <= w) {
        const int16_t *sp = src + x;
        int16_t *dp = dst + x;
        __m128i r0 = _mm_loadu_si128((const __m128i *)(sp - 3 * src_stride));
        __m128i r1 = _mm_loadu_si128((const __m128i *)(sp - 2 * src_stride));
        __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
        __m128i r5 = _mm_loadu_si128((const __m128i *)(sp + 2 * src_stride));
        __m128i r6 = _mm_loadu_si128((const __m128i *)(sp + 3 * src_stride));
        const int16_t *s_in = sp + 4 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r7 = _mm_loadu_si128((const __m128i *)s_in);
            __m128i lo, hi;
            AV1_MADD8_128(r0, r1, r2, r3, r4, r5, r6, r7, f01_128, f23_128, f45_128, f67_128, lo, hi);
            lo = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(lo, rnd128), vsh), vbias128);
            hi = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(hi, rnd128), vsh), vbias128);
            _mm_storeu_si128((__m128i *)dp, _mm_packs_epi32(lo, hi));
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const int16_t *sp = src + x;
        int16_t *dp = dst + x;
        __m128i r0 = _mm_loadl_epi64((const __m128i *)(sp - 3 * src_stride));
        __m128i r1 = _mm_loadl_epi64((const __m128i *)(sp - 2 * src_stride));
        __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
        __m128i r5 = _mm_loadl_epi64((const __m128i *)(sp + 2 * src_stride));
        __m128i r6 = _mm_loadl_epi64((const __m128i *)(sp + 3 * src_stride));
        const int16_t *s_in = sp + 4 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r7 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i lo = AV1_MADD8_128_LO(r0, r1, r2, r3, r4, r5, r6, r7, f01_128, f23_128, f45_128, f67_128);
            lo = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(lo, rnd128), vsh), vbias128);
            _mm_storel_epi64((__m128i *)dp, _mm_packs_epi32(lo, lo));
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        x += 4;
    }
    if (x < w) {
        for (int64_t y = 0; y < h; y++) {
            const int16_t *s = src + y * src_stride;
            int16_t *d = dst + y * dst_stride;
            for (int64_t xx = x; xx < w; xx++) d[xx] = (int16_t)(((tap8_i16_scalar(s + xx, tap_s, f) + rnd_val) >> sh) - bias);
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_16_to_i16_h4_avx2(
    int16_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int32_t rnd_val, int32_t sh, int32_t bias) {
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m128i f23_128 = _mm256_castsi256_si128(f23), f45_128 = _mm256_castsi256_si128(f45);
    const __m256i rnd = _mm256_set1_epi32(rnd_val), vbias = _mm256_set1_epi32(bias);
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vbias128 = _mm256_castsi256_si128(vbias);
    const __m128i vsh = _mm_cvtsi32_si128(sh);
    for (int64_t y = 0; y < h; y++) {
        const int16_t *s = src + y * src_stride;
        int16_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i p0 = _mm256_loadu_si256((const __m256i *)(s - 1 + x));
            __m128i p1 = _mm_loadl_epi64((const __m128i *)(s + 15 + x));
            __m256i shv = _mm256_permute2x128_si256(p0, _mm256_castsi128_si256(p1), 0x21);
            __m256i lo, hi;
            AV1_MADD4_256(p0, _mm256_alignr_epi8(shv, p0, 2), _mm256_alignr_epi8(shv, p0, 4), _mm256_alignr_epi8(shv, p0, 6), f23, f45, lo, hi);
            lo = _mm256_sub_epi32(_mm256_sra_epi32(_mm256_add_epi32(lo, rnd), vsh), vbias);
            hi = _mm256_sub_epi32(_mm256_sra_epi32(_mm256_add_epi32(hi, rnd), vsh), vbias);
            _mm256_storeu_si256((__m256i *)(d + x), _mm256_packs_epi32(lo, hi));
        }
        if (x + 8 <= w) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s - 1 + x));
            __m128i p1 = _mm_loadl_epi64((const __m128i *)(s + 7 + x));
            __m128i lo, hi;
            AV1_MADD4_128(p0, _mm_alignr_epi8(p1, p0, 2), _mm_alignr_epi8(p1, p0, 4), _mm_alignr_epi8(p1, p0, 6), f23_128, f45_128, lo, hi);
            lo = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(lo, rnd128), vsh), vbias128);
            hi = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(hi, rnd128), vsh), vbias128);
            _mm_storeu_si128((__m128i *)(d + x), _mm_packs_epi32(lo, hi));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s - 1 + x));
            __m128i lo = AV1_MADD4_128_LO(p0, _mm_srli_si128(p0, 2), _mm_srli_si128(p0, 4), _mm_srli_si128(p0, 6), f23_128, f45_128);
            lo = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(lo, rnd128), vsh), vbias128);
            _mm_storel_epi64((__m128i *)(d + x), _mm_packs_epi32(lo, lo));
            x += 4;
        }
        for (; x < w; x++) d[x] = (int16_t)(((tap8_i16_scalar(s + x, 1, f) + rnd_val) >> sh) - bias);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_16_to_i16_h8_avx2(
    int16_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int32_t rnd_val, int32_t sh, int32_t bias) {
    const __m256i f01 = _mm256_set1_epi32(av1_pack_f8(f, 0));
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m256i f67 = _mm256_set1_epi32(av1_pack_f8(f, 6));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd = _mm256_set1_epi32(rnd_val), vbias = _mm256_set1_epi32(bias);
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vbias128 = _mm256_castsi256_si128(vbias);
    const __m128i vsh = _mm_cvtsi32_si128(sh);
    for (int64_t y = 0; y < h; y++) {
        const int16_t *s = src + y * src_stride;
        int16_t *d = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i p0 = _mm256_loadu_si256((const __m256i *)(s - 3 + x));
            __m128i p1 = _mm_srli_si128(_mm_loadu_si128((const __m128i *)(s + 12 + x)), 2);
            __m256i shv = _mm256_permute2x128_si256(p0, _mm256_castsi128_si256(p1), 0x21);
            __m256i lo, hi;
            AV1_MADD8_H_ACC_256(p0, shv, f01, f23, f45, f67, lo, hi);
            lo = _mm256_sub_epi32(_mm256_sra_epi32(_mm256_add_epi32(lo, rnd), vsh), vbias);
            hi = _mm256_sub_epi32(_mm256_sra_epi32(_mm256_add_epi32(hi, rnd), vsh), vbias);
            _mm256_storeu_si256((__m256i *)(d + x), _mm256_packs_epi32(lo, hi));
        }
        if (x + 8 <= w) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s - 3 + x));
            __m128i shv = _mm_srli_si128(_mm_loadu_si128((const __m128i *)(s + 4 + x)), 2);
            __m128i lo, hi;
            AV1_MADD8_128(p0, _mm_alignr_epi8(shv, p0, 2), _mm_alignr_epi8(shv, p0, 4), _mm_alignr_epi8(shv, p0, 6),
                          _mm_alignr_epi8(shv, p0, 8), _mm_alignr_epi8(shv, p0, 10), _mm_alignr_epi8(shv, p0, 12), _mm_alignr_epi8(shv, p0, 14),
                          f01_128, f23_128, f45_128, f67_128, lo, hi);
            lo = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(lo, rnd128), vsh), vbias128);
            hi = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(hi, rnd128), vsh), vbias128);
            _mm_storeu_si128((__m128i *)(d + x), _mm_packs_epi32(lo, hi));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i p0 = _mm_loadu_si128((const __m128i *)(s - 3 + x));
            __m128i shv = _mm_srli_si128(_mm_loadl_epi64((const __m128i *)(s + 4 + x)), 2);
            __m128i lo = AV1_MADD8_128_LO(p0, _mm_alignr_epi8(shv, p0, 2), _mm_alignr_epi8(shv, p0, 4), _mm_alignr_epi8(shv, p0, 6),
                                          _mm_alignr_epi8(shv, p0, 8), _mm_alignr_epi8(shv, p0, 10), _mm_alignr_epi8(shv, p0, 12), _mm_alignr_epi8(shv, p0, 14),
                                          f01_128, f23_128, f45_128, f67_128);
            lo = _mm_sub_epi32(_mm_sra_epi32(_mm_add_epi32(lo, rnd128), vsh), vbias128);
            _mm_storel_epi64((__m128i *)(d + x), _mm_packs_epi32(lo, lo));
            x += 4;
        }
        for (; x < w; x++) d[x] = (int16_t)(((tap8_i16_scalar(s + x, 1, f) + rnd_val) >> sh) - bias);
    }
}

static inline void mc_16_to_i16_avx2(
    int16_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int64_t tap_s, int32_t rnd_val, int32_t sh, int32_t bias) {
    const int is4 = (f[0] == 0 && f[1] == 0 && f[6] == 0 && f[7] == 0);
    if (tap_s != 1) {
        if (is4) mc_16_to_i16_v4_avx2(dst, dst_stride, src, src_stride, w, h, f, tap_s, rnd_val, sh, bias);
        else mc_16_to_i16_v8_avx2(dst, dst_stride, src, src_stride, w, h, f, tap_s, rnd_val, sh, bias);
    } else {
        if (is4) mc_16_to_i16_h4_avx2(dst, dst_stride, src, src_stride, w, h, f, rnd_val, sh, bias);
        else mc_16_to_i16_h8_avx2(dst, dst_stride, src, src_stride, w, h, f, rnd_val, sh, bias);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_vert_i16_to_u16_4tap_avx2(
    uint16_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int32_t max_px) {
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m128i f23_128 = _mm256_castsi256_si128(f23), f45_128 = _mm256_castsi256_si128(f45);
    const __m256i rnd = _mm256_set1_epi32(512), vmax = _mm256_set1_epi32(max_px), vzero = _mm256_setzero_si256();
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vmax128 = _mm256_castsi256_si128(vmax), vzero128 = _mm256_castsi256_si128(vzero);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const int16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m256i r2 = _mm256_loadu_si256((const __m256i *)(sp - 1 * src_stride));
        __m256i r3 = _mm256_loadu_si256((const __m256i *)(sp + 0 * src_stride));
        __m256i r4 = _mm256_loadu_si256((const __m256i *)(sp + 1 * src_stride));
        const int16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m256i r5 = _mm256_loadu_si256((const __m256i *)s_in);
            __m256i lo, hi;
            AV1_MADD4_256(r2, r3, r4, r5, f23, f45, lo, hi);
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 10), vzero), vmax);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 10), vzero), vmax);
            _mm256_storeu_si256((__m256i *)dp, _mm256_packus_epi32(lo, hi));
            r2 = r3; r3 = r4; r4 = r5;
        }
    }
    if (x + 8 <= w) {
        const int16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
        const int16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r5 = _mm_loadu_si128((const __m128i *)s_in);
            __m128i lo, hi;
            AV1_MADD4_128(r2, r3, r4, r5, f23_128, f45_128, lo, hi);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 10), vzero128), vmax128);
            hi = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(hi, rnd128), 10), vzero128), vmax128);
            _mm_storeu_si128((__m128i *)dp, _mm_packus_epi32(lo, hi));
            r2 = r3; r3 = r4; r4 = r5;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const int16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
        const int16_t *s_in = sp + 2 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r5 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i lo = AV1_MADD4_128_LO(r2, r3, r4, r5, f23_128, f45_128);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 10), vzero128), vmax128);
            _mm_storel_epi64((__m128i *)dp, _mm_packus_epi32(lo, lo));
            r2 = r3; r3 = r4; r4 = r5;
        }
        x += 4;
    }
    if (x < w) {
        for (int64_t y = 0; y < h; y++) {
            const int16_t *s = src + y * src_stride;
            uint16_t *d = dst + y * dst_stride;
            for (int64_t xx = x; xx < w; xx++) d[xx] = (uint16_t)av1_iclip((tap8_i16_scalar(s + xx, src_stride, f) + 512) >> 10, 0, max_px);
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void mc_vert_i16_to_u16_8tap_avx2(
    uint16_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int32_t max_px) {
    const __m256i f01 = _mm256_set1_epi32(av1_pack_f8(f, 0));
    const __m256i f23 = _mm256_set1_epi32(av1_pack_f8(f, 2));
    const __m256i f45 = _mm256_set1_epi32(av1_pack_f8(f, 4));
    const __m256i f67 = _mm256_set1_epi32(av1_pack_f8(f, 6));
    const __m128i f01_128 = _mm256_castsi256_si128(f01), f23_128 = _mm256_castsi256_si128(f23);
    const __m128i f45_128 = _mm256_castsi256_si128(f45), f67_128 = _mm256_castsi256_si128(f67);
    const __m256i rnd = _mm256_set1_epi32(512), vmax = _mm256_set1_epi32(max_px), vzero = _mm256_setzero_si256();
    const __m128i rnd128 = _mm256_castsi256_si128(rnd), vmax128 = _mm256_castsi256_si128(vmax), vzero128 = _mm256_castsi256_si128(vzero);
    int64_t x = 0;
    for (; x + 16 <= w; x += 16) {
        const int16_t *sp = src + x;
        uint16_t *dp = dst + x;
        for (int64_t y = 0; y < h; y++, sp += src_stride, dp += dst_stride) {
            __m256i lo, hi;
            AV1_MADD8_ROW_ACC_256(sp, src_stride, f01, f23, f45, f67, lo, hi);
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, rnd), 10), vzero), vmax);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, rnd), 10), vzero), vmax);
            _mm256_storeu_si256((__m256i *)dp, _mm256_packus_epi32(lo, hi));
        }
    }
    if (x + 8 <= w) {
        const int16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m128i r0 = _mm_loadu_si128((const __m128i *)(sp - 3 * src_stride));
        __m128i r1 = _mm_loadu_si128((const __m128i *)(sp - 2 * src_stride));
        __m128i r2 = _mm_loadu_si128((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadu_si128((const __m128i *)(sp + 1 * src_stride));
        __m128i r5 = _mm_loadu_si128((const __m128i *)(sp + 2 * src_stride));
        __m128i r6 = _mm_loadu_si128((const __m128i *)(sp + 3 * src_stride));
        const int16_t *s_in = sp + 4 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r7 = _mm_loadu_si128((const __m128i *)s_in);
            __m128i lo, hi;
            AV1_MADD8_128(r0, r1, r2, r3, r4, r5, r6, r7, f01_128, f23_128, f45_128, f67_128, lo, hi);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 10), vzero128), vmax128);
            hi = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(hi, rnd128), 10), vzero128), vmax128);
            _mm_storeu_si128((__m128i *)dp, _mm_packus_epi32(lo, hi));
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        x += 8;
    }
    if (x + 4 <= w) {
        const int16_t *sp = src + x;
        uint16_t *dp = dst + x;
        __m128i r0 = _mm_loadl_epi64((const __m128i *)(sp - 3 * src_stride));
        __m128i r1 = _mm_loadl_epi64((const __m128i *)(sp - 2 * src_stride));
        __m128i r2 = _mm_loadl_epi64((const __m128i *)(sp - 1 * src_stride));
        __m128i r3 = _mm_loadl_epi64((const __m128i *)(sp + 0 * src_stride));
        __m128i r4 = _mm_loadl_epi64((const __m128i *)(sp + 1 * src_stride));
        __m128i r5 = _mm_loadl_epi64((const __m128i *)(sp + 2 * src_stride));
        __m128i r6 = _mm_loadl_epi64((const __m128i *)(sp + 3 * src_stride));
        const int16_t *s_in = sp + 4 * src_stride;
        for (int64_t y = 0; y < h; y++, s_in += src_stride, dp += dst_stride) {
            __m128i r7 = _mm_loadl_epi64((const __m128i *)s_in);
            __m128i lo = AV1_MADD8_128_LO(r0, r1, r2, r3, r4, r5, r6, r7, f01_128, f23_128, f45_128, f67_128);
            lo = _mm_min_epi32(_mm_max_epi32(_mm_srai_epi32(_mm_add_epi32(lo, rnd128), 10), vzero128), vmax128);
            _mm_storel_epi64((__m128i *)dp, _mm_packus_epi32(lo, lo));
            r0 = r1; r1 = r2; r2 = r3; r3 = r4; r4 = r5; r5 = r6; r6 = r7;
        }
        x += 4;
    }
    if (x < w) {
        for (int64_t y = 0; y < h; y++) {
            const int16_t *s = src + y * src_stride;
            uint16_t *d = dst + y * dst_stride;
            for (int64_t xx = x; xx < w; xx++) d[xx] = (uint16_t)av1_iclip((tap8_i16_scalar(s + xx, src_stride, f) + 512) >> 10, 0, max_px);
        }
    }
}

static inline void mc_vert_i16_to_u16_avx2(
    uint16_t *dst, int64_t dst_stride, const int16_t *src, int64_t src_stride,
    int64_t w, int64_t h, const int8_t *f, int32_t max_px) {
    if (f[0] == 0 && f[1] == 0 && f[6] == 0 && f[7] == 0) {
        mc_vert_i16_to_u16_4tap_avx2(dst, dst_stride, src, src_stride, w, h, f, max_px);
    } else {
        mc_vert_i16_to_u16_8tap_avx2(dst, dst_stride, src, src_stride, w, h, f, max_px);
    }
}

KTV_TARGET_AVX2 static void mc_copy_clip_u16_avx2(
    uint16_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride,
    int64_t w, int64_t h, int32_t max_px) {
    const __m256i vmax = _mm256_set1_epi16((int16_t)(uint16_t)av1_iclip(max_px, 0, 65535));
    const __m128i vmax128 = _mm256_castsi256_si128(vmax);
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *sr = src + y * src_stride;
        uint16_t *dr = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            _mm256_storeu_si256((__m256i *)(dr + x), _mm256_min_epu16(_mm256_loadu_si256((const __m256i *)(sr + x)), vmax));
        }
        if (x + 8 <= w) {
            _mm_storeu_si128((__m128i *)(dr + x), _mm_min_epu16(_mm_loadu_si128((const __m128i *)(sr + x)), vmax128));
            x += 8;
        }
        if (x + 4 <= w) {
            _mm_storel_epi64((__m128i *)(dr + x), _mm_min_epu16(_mm_loadl_epi64((const __m128i *)(sr + x)), vmax128));
            x += 4;
        }
        for (; x < w; x++) dr[x] = (uint16_t)av1_iclip(sr[x], 0, max_px);
    }
}

KTV_TARGET_AVX2 static void mc_shl4_bias_u16_to_i16_avx2(
    int16_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride,
    int64_t w, int64_t h, int32_t bias) {
    const __m256i vbias = _mm256_set1_epi16((int16_t)(uint16_t)bias);
    const __m128i vbias128 = _mm256_castsi256_si128(vbias);
    for (int64_t y = 0; y < h; y++) {
        const uint16_t *sr = src + y * src_stride;
        int16_t *tr = dst + y * dst_stride;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i v = _mm256_loadu_si256((const __m256i *)(sr + x));
            _mm256_storeu_si256((__m256i *)(tr + x), _mm256_sub_epi16(_mm256_slli_epi16(v, 4), vbias));
        }
        if (x + 8 <= w) {
            __m128i v = _mm_loadu_si128((const __m128i *)(sr + x));
            _mm_storeu_si128((__m128i *)(tr + x), _mm_sub_epi16(_mm_slli_epi16(v, 4), vbias128));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i v = _mm_loadl_epi64((const __m128i *)(sr + x));
            _mm_storel_epi64((__m128i *)(tr + x), _mm_sub_epi16(_mm_slli_epi16(v, 4), vbias128));
            x += 4;
        }
        for (; x < w; x++) tr[x] = (int16_t)(((int32_t)sr[x] << 4) - bias);
    }
}
#endif

void ktv_av1_mc_put_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride,
    ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, int32_t max_px) {
    if (!dst.data || !src.data || max_px < 0) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, dst_stride, w, h)) return;
    if (!av1_mc_src_bounds_ok(src.len, src_off, src_stride, w, h, fh_off, fv_off)) return;
#if KTV_X86
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
#endif
    uint16_t *d = dst.data + dst_off;
    const uint16_t *s = src.data + src_off;
    if (fh_off >= 0 && fv_off >= 0) {
        if (!mid.data || (h + 7) * 128 > mid.len || w > 128) return;
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
#if KTV_X86
        if (use_avx2 && w >= 4 && max_px <= 4095) {
            mc_16_to_i16_avx2(mid.data, 128, (const int16_t *)(s - 3 * src_stride), src_stride, w, h + 7, fh, 1, 2, 2, 0);
            mc_vert_i16_to_u16_avx2(d, dst_stride, mid.data + 3 * 128, 128, w, h, fv, max_px);
        } else
#endif
        {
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
        }
    } else if (fh_off >= 0 || fv_off >= 0) {
        const int8_t *f = AV1_MC_SUBPEL_FILTERS_C + (fh_off >= 0 ? fh_off : fv_off);
        int64_t tap_s = (fh_off >= 0) ? 1 : src_stride;
        int32_t rnd = (fh_off >= 0) ? 34 : 32;
#if KTV_X86
        if (use_avx2 && w >= 4) {
            mc_1d_u16_to_u16_avx2(d, dst_stride, s, src_stride, w, h, f, tap_s, rnd, max_px);
        } else
#endif
        {
            for (int64_t y = 0; y < h; y++) {
                const uint16_t *sr = s + y * src_stride;
                uint16_t *dr = d + y * dst_stride;
                for (int64_t x = 0; x < w; x++) dr[x] = (uint16_t)av1_iclip((tap8_u16_scalar(sr + x, tap_s, f) + rnd) >> 6, 0, max_px);
            }
        }
    } else {
#if KTV_X86
        if (use_avx2 && w >= 4) {
            mc_copy_clip_u16_avx2(d, dst_stride, s, src_stride, w, h, max_px);
        } else
#endif
        {
            for (int64_t y = 0; y < h; y++) {
                const uint16_t *sr = s + y * src_stride;
                uint16_t *dr = d + y * dst_stride;
                for (int64_t x = 0; x < w; x++) dr[x] = (uint16_t)av1_iclip(sr[x], 0, max_px);
            }
        }
    }
}

void ktv_av1_mc_prep_u16(
    ktv_i16_rw tmp, ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, int32_t bias) {
    if (!tmp.data || !src.data) return;
    if (!av1_mc_src_bounds_ok(src.len, src_off, src_stride, w, h, fh_off, fv_off)) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, w, w, h)) return;
#if KTV_X86
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
#endif
    const uint16_t *s = src.data + src_off;
    if (fh_off >= 0 && fv_off >= 0) {
        if (!mid.data || (h + 7) * 128 > mid.len || w > 128) return;
        const int8_t *fh = AV1_MC_SUBPEL_FILTERS_C + fh_off;
        const int8_t *fv = AV1_MC_SUBPEL_FILTERS_C + fv_off;
#if KTV_X86
        if (use_avx2 && w >= 4 && bias >= 0 && bias <= 32768) {
            mc_16_to_i16_avx2(mid.data, 128, (const int16_t *)(s - 3 * src_stride), src_stride, w, h + 7, fh, 1, 2, 2, 0);
            mc_16_to_i16_avx2(tmp.data, w, mid.data + 3 * 128, 128, w, h, fv, 128, 32, 6, bias);
        } else
#endif
        {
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
        }
    } else if (fh_off >= 0 || fv_off >= 0) {
        const int8_t *f = AV1_MC_SUBPEL_FILTERS_C + (fh_off >= 0 ? fh_off : fv_off);
        int64_t tap_s = (fh_off >= 0) ? 1 : src_stride;
#if KTV_X86
        if (use_avx2 && w >= 4 && bias >= 0 && bias <= 32768) {
            mc_16_to_i16_avx2(tmp.data, w, (const int16_t *)s, src_stride, w, h, f, tap_s, 2, 2, bias);
        } else
#endif
        {
            for (int64_t y = 0; y < h; y++) {
                const uint16_t *sr = s + y * src_stride;
                int16_t *tr = tmp.data + y * w;
                for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)(((tap8_u16_scalar(sr + x, tap_s, f) + 2) >> 2) - bias);
            }
        }
    } else {
#if KTV_X86
        if (use_avx2 && w >= 4) {
            mc_shl4_bias_u16_to_i16_avx2(tmp.data, w, s, src_stride, w, h, bias);
        } else
#endif
        {
            for (int64_t y = 0; y < h; y++) {
                const uint16_t *sr = s + y * src_stride;
                int16_t *tr = tmp.data + y * w;
                for (int64_t x = 0; x < w; x++) tr[x] = (int16_t)(((int32_t)sr[x] << 4) - bias);
            }
        }
    }
}

static inline int64_t av1_iclip64_c(int64_t v, int64_t lo, int64_t hi) {
    return (v < lo) ? lo : ((v > hi) ? hi : v);
}

static void av1_emu_edge_u8_raw(
    int64_t bw, int64_t bh, int64_t iw, int64_t ih, int64_t x, int64_t y,
    uint8_t *dst, int64_t dst_stride, const uint8_t *src, int64_t src_stride) {
    int64_t x_hi = 0, y_hi = 0, rx_ext = 0, by_ext = 0;
    int64_t left_ext = 0, right_ext = 0, top_ext = 0, bot_ext = 0, cw = 0, ch = 0;
    int64_t ry = av1_iclip64_c(y, 0, ih - 1);
    int64_t rx = av1_iclip64_c(x, 0, iw - 1);
    int32_t fast_ok = (x != INT64_MIN && y != INT64_MIN &&
        ktv_add_i64_ok(x, bw, &x_hi) && ktv_add_i64_ok(y, bh, &y_hi) &&
        ktv_sub_i64_ok(x_hi, iw, &rx_ext) && ktv_sub_i64_ok(y_hi, ih, &by_ext));
    if (fast_ok) {
        left_ext = av1_iclip64_c(-x, 0, bw - 1);
        right_ext = av1_iclip64_c(rx_ext, 0, bw - 1);
        top_ext = av1_iclip64_c(-y, 0, bh - 1);
        bot_ext = av1_iclip64_c(by_ext, 0, bh - 1);
        cw = bw - left_ext - right_ext;
        ch = bh - top_ext - bot_ext;
    }
    if (!fast_ok || cw <= 0 || ch <= 0 || cw > iw - rx || ch > ih - ry ||
        left_ext + cw + right_ext != bw || top_ext + ch + bot_ext != bh) {
        for (int64_t r = 0; r < bh; r++) {
            const uint8_t *sr = src + av1_clamp_coord_add(y, r, ih) * src_stride;
            uint8_t *dr = dst + r * dst_stride;
            for (int64_t c = 0; c < bw; c++) dr[c] = sr[av1_clamp_coord_add(x, c, iw)];
        }
        return;
    }
    const uint8_t *rb = src + ry * src_stride + rx;
    uint8_t *blk = dst + top_ext * dst_stride;
    for (int64_t r = 0; r < ch; r++, rb += src_stride, blk += dst_stride) {
        memcpy(blk + left_ext, rb, (size_t)cw);
        if (left_ext > 0) memset(blk, blk[left_ext], (size_t)left_ext);
        if (right_ext > 0) memset(blk + left_ext + cw, blk[left_ext + cw - 1], (size_t)right_ext);
    }
    const uint8_t *first_row = dst + top_ext * dst_stride;
    for (int64_t ty = 0; ty < top_ext; ty++) memcpy(dst + ty * dst_stride, first_row, (size_t)bw);
    const uint8_t *last_row = dst + (top_ext + ch - 1) * dst_stride;
    for (int64_t by = 0; by < bot_ext; by++) memcpy(dst + (top_ext + ch + by) * dst_stride, last_row, (size_t)bw);
}

static void av1_emu_edge_u16_raw(
    int64_t bw, int64_t bh, int64_t iw, int64_t ih, int64_t x, int64_t y,
    uint16_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride,
    int32_t max_px, uint16_t mask, int32_t use_mask) {
    int64_t x_hi = 0, y_hi = 0, rx_ext = 0, by_ext = 0;
    int64_t left_ext = 0, right_ext = 0, top_ext = 0, bot_ext = 0, cw = 0, ch = 0;
    int64_t ry = av1_iclip64_c(y, 0, ih - 1);
    int64_t rx = av1_iclip64_c(x, 0, iw - 1);
    int32_t fast_ok = (x != INT64_MIN && y != INT64_MIN &&
        ktv_add_i64_ok(x, bw, &x_hi) && ktv_add_i64_ok(y, bh, &y_hi) &&
        ktv_sub_i64_ok(x_hi, iw, &rx_ext) && ktv_sub_i64_ok(y_hi, ih, &by_ext));
    if (fast_ok) {
        left_ext = av1_iclip64_c(-x, 0, bw - 1);
        right_ext = av1_iclip64_c(rx_ext, 0, bw - 1);
        top_ext = av1_iclip64_c(-y, 0, bh - 1);
        bot_ext = av1_iclip64_c(by_ext, 0, bh - 1);
        cw = bw - left_ext - right_ext;
        ch = bh - top_ext - bot_ext;
    }
    if (!fast_ok || cw <= 0 || ch <= 0 || cw > iw - rx || ch > ih - ry ||
        left_ext + cw + right_ext != bw || top_ext + ch + bot_ext != bh) {
        for (int64_t r = 0; r < bh; r++) {
            const uint16_t *sr = src + av1_clamp_coord_add(y, r, ih) * src_stride;
            uint16_t *dr = dst + r * dst_stride;
            if (use_mask) {
                for (int64_t c = 0; c < bw; c++) dr[c] = sr[av1_clamp_coord_add(x, c, iw)] & mask;
            } else {
                for (int64_t c = 0; c < bw; c++) dr[c] = (uint16_t)av1_iclip(sr[av1_clamp_coord_add(x, c, iw)], 0, max_px);
            }
        }
        return;
    }
    const uint16_t *rb = src + ry * src_stride + rx;
    uint16_t *blk = dst + top_ext * dst_stride;
    for (int64_t r = 0; r < ch; r++, rb += src_stride, blk += dst_stride) {
        if (use_mask) {
            for (int64_t i = 0; i < cw; i++) blk[left_ext + i] = rb[i] & mask;
        } else {
            for (int64_t i = 0; i < cw; i++) blk[left_ext + i] = (uint16_t)av1_iclip(rb[i], 0, max_px);
        }
        uint16_t lv = blk[left_ext];
        for (int64_t i = 0; i < left_ext; i++) blk[i] = lv;
        uint16_t rv = blk[left_ext + cw - 1];
        for (int64_t i = 0; i < right_ext; i++) blk[left_ext + cw + i] = rv;
    }
    const uint16_t *first_row = dst + top_ext * dst_stride;
    for (int64_t ty = 0; ty < top_ext; ty++) memcpy(dst + ty * dst_stride, first_row, (size_t)bw * sizeof(uint16_t));
    const uint16_t *last_row = dst + (top_ext + ch - 1) * dst_stride;
    for (int64_t by = 0; by < bot_ext; by++) memcpy(dst + (top_ext + ch + by) * dst_stride, last_row, (size_t)bw * sizeof(uint16_t));
}

void ktv_av1_emu_edge_u8(
    int64_t bw, int64_t bh, int64_t iw, int64_t ih, int64_t x, int64_t y,
    ktv_bytes_rw dst, int64_t dst_stride, ktv_bytes_ro ref_px, int64_t ref_off, int64_t ref_stride) {
    if (!dst.data || !ref_px.data || bw <= 0 || bh <= 0 || iw <= 0 || ih <= 0 || ref_off < 0) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, dst_stride, bw, bh) ||
        !ktv_plane_bounds_ok(ref_px.len, ref_off, ref_stride, iw, ih)) return;
    av1_emu_edge_u8_raw(bw, bh, iw, ih, x, y, dst.data, dst_stride, ref_px.data + ref_off, ref_stride);
}

void ktv_av1_emu_edge_u16(
    int64_t bw, int64_t bh, int64_t iw, int64_t ih, int64_t x, int64_t y,
    ktv_u16_rw dst, int64_t dst_stride, ktv_u16_ro ref_px, int64_t ref_off, int64_t ref_stride, int32_t max_px) {
    if (!dst.data || !ref_px.data || bw <= 0 || bh <= 0 || iw <= 0 || ih <= 0 || ref_off < 0 || max_px < 0) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, dst_stride, bw, bh) ||
        !ktv_plane_bounds_ok(ref_px.len, ref_off, ref_stride, iw, ih)) return;
    av1_emu_edge_u16_raw(bw, bh, iw, ih, x, y, dst.data, dst_stride, ref_px.data + ref_off, ref_stride, max_px, 0, 0);
}

#if KTV_X86
KTV_TARGET_AVX2 static void pack_u16_le_plane_avx2(
    uint8_t *dst, int64_t dst_stride, const uint16_t *src, int64_t src_stride, int64_t w, int64_t h) {
    const __m256i vmask = _mm256_set1_epi16(0x03ff);
    const __m128i vmask128 = _mm256_castsi256_si128(vmask);
    for (int64_t r = 0; r < h; r++) {
        uint8_t *dr = dst + r * dst_stride;
        const uint16_t *sr = src + r * src_stride;
        int64_t c = 0;
        for (; c + 16 <= w; c += 16) {
            _mm256_storeu_si256((__m256i *)(dr + c * 2), _mm256_and_si256(_mm256_loadu_si256((const __m256i *)(sr + c)), vmask));
        }
        if (c + 8 <= w) {
            _mm_storeu_si128((__m128i *)(dr + c * 2), _mm_and_si128(_mm_loadu_si128((const __m128i *)(sr + c)), vmask128));
            c += 8;
        }
        for (; c < w; c++) {
            uint16_t v = sr[c] & 0x03ffu;
            dr[c * 2] = (uint8_t)(v & 0xffu);
            dr[c * 2 + 1] = (uint8_t)(v >> 8);
        }
    }
}
#endif

void ktv_av1_pack_u16_le_plane(
    ktv_bytes_rw dst, int64_t dst_stride, ktv_u16_ro src, int64_t src_origin, int64_t src_stride, int64_t w, int64_t h) {
    if (!dst.data || !src.data || w <= 0 || h <= 0 || dst_stride <= 0 || (dst_stride & 1) != 0 || (dst_stride >> 1) < w) return;
    if (!ktv_plane_bounds_ok(dst.len >> 1, 0, dst_stride >> 1, w, h) ||
        !ktv_plane_bounds_ok(src.len, src_origin, src_stride, w, h)) return;
    const uint16_t *s = src.data + src_origin;
#if KTV_X86
    if (w >= 8 && ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        pack_u16_le_plane_avx2(dst.data, dst_stride, s, src_stride, w, h);
        return;
    }
#endif
    for (int64_t r = 0; r < h; r++) {
        uint8_t *dr = dst.data + r * dst_stride;
        const uint16_t *sr = s + r * src_stride;
        for (int64_t c = 0; c < w; c++) {
            uint16_t v = sr[c] & 0x03ffu;
            dr[c * 2] = (uint8_t)(v & 0xffu);
            dr[c * 2 + 1] = (uint8_t)(v >> 8);
        }
    }
}

static int32_t av1_mt_resolve_src_u8(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t bw, int64_t bh, int64_t pw, int64_t ph,
    int64_t dx, int64_t dy, int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    ktv_bytes_rw emu, int64_t emu_stride,
    ktv_bytes_ro *out_src, int64_t *out_off, int64_t *out_stride) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || ref_slot < 0 || pl < 0 || pl > 2) return 0;
    if (pw <= 0 || ph <= 0 || bw <= 0 || bh <= 0 || emu_stride <= 0) return 0;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return 0;
    const uint8_t *rbase = (pl == 0) ? c->pool_y : ((pl == 1) ? c->pool_u : c->pool_v);
    int64_t rlen = (pl == 0) ? c->pool_y_len : ((pl == 1) ? c->pool_u_len : c->pool_v_len);
    int64_t rcap = (pl == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t rstride = (pl == 0) ? c->y_stride : c->uv_stride;
    int64_t ro = 0;
    if (!rbase || rcap <= 0 || !ktv_mul_i64_ok(ref_slot, rcap, &ro)) return 0;
    if (!ktv_plane_bounds_ok(rlen, ro, rstride, pw, ph)) return 0;
    const uint8_t *src = rbase + ro;
    int64_t pp = 0, hp = 0, vp = 0, ew = 0, eh = 0, hx = 0, hy = 0, x0 = 0, y0 = 0, y_end = 0;
    if (!ktv_add_i64_ok(pre, post, &pp) ||
        !ktv_mul_i64_ok(hmx, pp, &hp) || !ktv_mul_i64_ok(hmy, pp, &vp) ||
        !ktv_add_i64_ok(bw, hp, &ew) || !ktv_add_i64_ok(bh, vp, &eh) ||
        !ktv_mul_i64_ok(hmx, pre, &hx) || !ktv_mul_i64_ok(hmy, pre, &hy) ||
        !ktv_sub_i64_ok(dx, hx, &x0) || !ktv_sub_i64_ok(dy, hy, &y0) ||
        !ktv_add_i64_ok(y0, eh, &y_end) || ew <= 0 || eh <= 0) return 0;
    int64_t y_wait = (y_end < 0) ? 0 : ((y_end > ph) ? ph : y_end);
    if (y_wait > INT32_MAX) y_wait = INT32_MAX;
    if (c->fm_active) av1_fm_wait_ref_y(c, ref_slot, pl, (int32_t)y_wait);
    if (x0 >= 0 && y0 >= 0 && ew <= pw - x0 && eh <= ph - y0 &&
        dx >= 0 && dy >= 0 && dx < pw && dy < ph) {
        out_src->data = src;
        out_src->len = rlen - ro;
        *out_off = dy * rstride + dx;
        *out_stride = rstride;
        return 1;
    }
    if (!emu.data || !ktv_plane_bounds_ok(emu.len, 0, emu_stride, ew, eh)) return 0;
    av1_emu_edge_u8_raw(ew, eh, pw, ph, x0, y0, emu.data, emu_stride, src, rstride);
    out_src->data = emu.data;
    out_src->len = emu.len;
    *out_off = emu_stride * hmy * pre + hmx * pre;
    *out_stride = emu_stride;
    return 1;
}

static int32_t av1_mt_resolve_src_u16(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t bw, int64_t bh, int64_t pw, int64_t ph,
    int64_t dx, int64_t dy, int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    ktv_u16_rw emu, int64_t emu_stride, int32_t bd,
    ktv_u16_ro *out_src, int64_t *out_off, int64_t *out_stride) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || ref_slot < 0 || pl < 0 || pl > 2 || bd < 1 || bd > 16) return 0;
    if (pw <= 0 || ph <= 0 || bw <= 0 || bh <= 0 || emu_stride <= 0) return 0;
    const ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return 0;
    const uint16_t *rbase = (pl == 0) ? c->pool_y16 : ((pl == 1) ? c->pool_u16 : c->pool_v16);
    int64_t rlen = (pl == 0) ? c->pool_y16_len : ((pl == 1) ? c->pool_u16_len : c->pool_v16_len);
    int64_t rcap = (pl == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t rstride = (pl == 0) ? c->y_stride : c->uv_stride;
    int64_t ro = 0;
    if (!rbase || rcap <= 0 || !ktv_mul_i64_ok(ref_slot, rcap, &ro)) return 0;
    if (!ktv_plane_bounds_ok(rlen, ro, rstride, pw, ph)) return 0;
    const uint16_t *src = rbase + ro;
    int64_t pp = 0, hp = 0, vp = 0, ew = 0, eh = 0, hx = 0, hy = 0, x0 = 0, y0 = 0, y_end = 0;
    if (!ktv_add_i64_ok(pre, post, &pp) ||
        !ktv_mul_i64_ok(hmx, pp, &hp) || !ktv_mul_i64_ok(hmy, pp, &vp) ||
        !ktv_add_i64_ok(bw, hp, &ew) || !ktv_add_i64_ok(bh, vp, &eh) ||
        !ktv_mul_i64_ok(hmx, pre, &hx) || !ktv_mul_i64_ok(hmy, pre, &hy) ||
        !ktv_sub_i64_ok(dx, hx, &x0) || !ktv_sub_i64_ok(dy, hy, &y0) ||
        !ktv_add_i64_ok(y0, eh, &y_end) || ew <= 0 || eh <= 0) return 0;
    int64_t y_wait = (y_end < 0) ? 0 : ((y_end > ph) ? ph : y_end);
    if (y_wait > INT32_MAX) y_wait = INT32_MAX;
    if (c->fm_active) av1_fm_wait_ref_y(c, ref_slot, pl, (int32_t)y_wait);
    if (x0 >= 0 && y0 >= 0 && ew <= pw - x0 && eh <= ph - y0 &&
        dx >= 0 && dy >= 0 && dx < pw && dy < ph) {
        out_src->data = src;
        out_src->len = rlen - ro;
        *out_off = dy * rstride + dx;
        *out_stride = rstride;
        return 1;
    }
    if (!emu.data || !ktv_plane_bounds_ok(emu.len, 0, emu_stride, ew, eh)) return 0;
    uint16_t mask = (uint16_t)((1u << (uint32_t)bd) - 1u);
    av1_emu_edge_u16_raw(ew, eh, pw, ph, x0, y0, emu.data, emu_stride, src, rstride, 0, mask, 1);
    out_src->data = emu.data;
    out_src->len = emu.len;
    *out_off = emu_stride * hmy * pre + hmx * pre;
    *out_stride = emu_stride;
    return 1;
}

void ktv_av1_mt_mc_put_u8(
    int64_t id, int64_t ref_slot, int32_t pl,
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy,
    int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off,
    ktv_i16_rw mid, ktv_bytes_rw emu) {
    ktv_bytes_ro src_ro = {0, 0};
    int64_t src_off = 0, src_stride = 0;
    if (!av1_mt_resolve_src_u8(id, ref_slot, pl, w, h, pw, ph, dx, dy, pre, post, hmx, hmy, emu, 192, &src_ro, &src_off, &src_stride)) return;
    ktv_av1_mc_put_u8(dst, dst_off, dst_stride, src_ro, src_off, src_stride, w, h, fh_off, fv_off, mid);
}

void ktv_av1_mt_mc_prep_u8(
    int64_t id, int64_t ref_slot, int32_t pl,
    ktv_i16_rw tmp,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy,
    int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off,
    ktv_i16_rw mid, ktv_bytes_rw emu) {
    ktv_bytes_ro src_ro = {0, 0};
    int64_t src_off = 0, src_stride = 0;
    if (!av1_mt_resolve_src_u8(id, ref_slot, pl, w, h, pw, ph, dx, dy, pre, post, hmx, hmy, emu, 192, &src_ro, &src_off, &src_stride)) return;
    ktv_av1_mc_prep_u8(tmp, src_ro, src_off, src_stride, w, h, fh_off, fv_off, mid);
}

void ktv_av1_mt_mc_put_u16(
    int64_t id, int64_t ref_slot, int32_t pl,
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy,
    int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off,
    ktv_i16_rw mid, ktv_u16_rw emu, int32_t bd, int32_t max_px) {
    ktv_u16_ro src_ro = {0, 0};
    int64_t src_off = 0, src_stride = 0;
    if (!av1_mt_resolve_src_u16(id, ref_slot, pl, w, h, pw, ph, dx, dy, pre, post, hmx, hmy, emu, 192, bd, &src_ro, &src_off, &src_stride)) return;
    ktv_av1_mc_put_u16(dst, dst_off, dst_stride, src_ro, src_off, src_stride, w, h, fh_off, fv_off, mid, max_px);
}

void ktv_av1_mt_mc_prep_u16(
    int64_t id, int64_t ref_slot, int32_t pl,
    ktv_i16_rw tmp,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy,
    int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off,
    ktv_i16_rw mid, ktv_u16_rw emu, int32_t bd, int32_t bias) {
    ktv_u16_ro src_ro = {0, 0};
    int64_t src_off = 0, src_stride = 0;
    if (!av1_mt_resolve_src_u16(id, ref_slot, pl, w, h, pw, ph, dx, dy, pre, post, hmx, hmy, emu, 192, bd, &src_ro, &src_off, &src_stride)) return;
    ktv_av1_mc_prep_u16(tmp, src_ro, src_off, src_stride, w, h, fh_off, fv_off, mid, bias);
}

void ktv_av1_mt_mc_put_dst_u8(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy,
    int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off,
    ktv_i16_rw mid, ktv_bytes_rw emu) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint8_t *dst = av1_mt_tile_dst_u8(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_bytes_ro src_ro = {0, 0};
    int64_t src_off = 0, src_stride = 0;
    if (!av1_mt_resolve_src_u8(id, ref_slot, pl, w, h, pw, ph, dx, dy, pre, post, hmx, hmy, emu, 192, &src_ro, &src_off, &src_stride)) return;
    ktv_bytes_rw dst_rw = { dst, dcap };
    ktv_av1_mc_put_u8(dst_rw, d_off, dstride, src_ro, src_off, src_stride, w, h, fh_off, fv_off, mid);
}

void ktv_av1_mt_mc_put_dst_u16(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy,
    int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off,
    ktv_i16_rw mid, ktv_u16_rw emu, int32_t bd, int32_t max_px) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint16_t *dst = av1_mt_tile_dst_u16(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_u16_ro src_ro = {0, 0};
    int64_t src_off = 0, src_stride = 0;
    if (!av1_mt_resolve_src_u16(id, ref_slot, pl, w, h, pw, ph, dx, dy, pre, post, hmx, hmy, emu, 192, bd, &src_ro, &src_off, &src_stride)) return;
    ktv_u16_rw dst_rw = { dst, dcap };
    ktv_av1_mc_put_u16(dst_rw, d_off, dstride, src_ro, src_off, src_stride, w, h, fh_off, fv_off, mid, max_px);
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

static void dct4_1d_core(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx, int tx64) {
    int32_t in0 = c[off], in1 = c[off + s];
    int32_t t0, t1, t2, t3;
    if (tx64) {
        t0 = (in0 * 181 + 128) >> 8; t1 = t0;
        t2 = (in1 * 1567 + 2048) >> 12; t3 = (in1 * 3784 + 2048) >> 12;
    } else {
        int32_t in2 = c[off + 2 * s], in3 = c[off + 3 * s];
        t0 = ((in0 + in2) * 181 + 128) >> 8;
        t1 = ((in0 - in2) * 181 + 128) >> 8;
        t2 = ((in1 * 1567 - in3 * (3784 - 4096) + 2048) >> 12) - in3;
        t3 = ((in1 * (3784 - 4096) + in3 * 1567 + 2048) >> 12) + in1;
    }
    c[off] = av1_iclip(t0 + t3, mn, mx); c[off + s] = av1_iclip(t1 + t2, mn, mx);
    c[off + 2 * s] = av1_iclip(t1 - t2, mn, mx); c[off + 3 * s] = av1_iclip(t0 - t3, mn, mx);
}

static void dct8_1d_core(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx, int tx64) {
    dct4_1d_core(c, off, s * 2, mn, mx, tx64);
    int32_t in1 = c[off + s], in3 = c[off + 3 * s];
    int32_t t4a, t5a, t6a, t7a;
    if (tx64) {
        t4a = (in1 * 799 + 2048) >> 12; t5a = (in3 * -2276 + 2048) >> 12;
        t6a = (in3 * 3406 + 2048) >> 12; t7a = (in1 * 4017 + 2048) >> 12;
    } else {
        int32_t in5 = c[off + 5 * s], in7 = c[off + 7 * s];
        t4a = ((in1 * 799 - in7 * (4017 - 4096) + 2048) >> 12) - in7;
        t5a = (in5 * 1703 - in3 * 1138 + 1024) >> 11;
        t6a = (in5 * 1138 + in3 * 1703 + 1024) >> 11;
        t7a = ((in1 * (4017 - 4096) + in7 * 799 + 2048) >> 12) + in1;
    }
    int32_t t4 = av1_iclip(t4a + t5a, mn, mx), t5d = av1_iclip(t4a - t5a, mn, mx);
    int32_t t7 = av1_iclip(t7a + t6a, mn, mx), t6d = av1_iclip(t7a - t6a, mn, mx);
    int32_t t5 = ((t6d - t5d) * 181 + 128) >> 8, t6 = ((t6d + t5d) * 181 + 128) >> 8;
    int32_t t0 = c[off], t1 = c[off + 2 * s], t2 = c[off + 4 * s], t3 = c[off + 6 * s];
    c[off] = av1_iclip(t0 + t7, mn, mx); c[off + s] = av1_iclip(t1 + t6, mn, mx);
    c[off + 2 * s] = av1_iclip(t2 + t5, mn, mx); c[off + 3 * s] = av1_iclip(t3 + t4, mn, mx);
    c[off + 4 * s] = av1_iclip(t3 - t4, mn, mx); c[off + 5 * s] = av1_iclip(t2 - t5, mn, mx);
    c[off + 6 * s] = av1_iclip(t1 - t6, mn, mx); c[off + 7 * s] = av1_iclip(t0 - t7, mn, mx);
}

static void dct16_1d_core(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx, int tx64) {
    dct8_1d_core(c, off, s * 2, mn, mx, tx64);
    int32_t in1 = c[off + s], in3 = c[off + 3 * s], in5 = c[off + 5 * s], in7 = c[off + 7 * s];
    int32_t t8a, t9a, t10a, t11a, t12a, t13a, t14a, t15a;
    if (tx64) {
        t8a = (in1 * 401 + 2048) >> 12; t9a = (in7 * -2598 + 2048) >> 12;
        t10a = (in5 * 1931 + 2048) >> 12; t11a = (in3 * -1189 + 2048) >> 12;
        t12a = (in3 * 3920 + 2048) >> 12; t13a = (in5 * 3612 + 2048) >> 12;
        t14a = (in7 * 3166 + 2048) >> 12; t15a = (in1 * 4076 + 2048) >> 12;
    } else {
        int32_t in9 = c[off + 9 * s], in11 = c[off + 11 * s], in13 = c[off + 13 * s], in15 = c[off + 15 * s];
        t8a = ((in1 * 401 - in15 * (4076 - 4096) + 2048) >> 12) - in15;
        t9a = (in9 * 1583 - in7 * 1299 + 1024) >> 11;
        t10a = ((in5 * 1931 - in11 * (3612 - 4096) + 2048) >> 12) - in11;
        t11a = ((in13 * (3920 - 4096) - in3 * 1189 + 2048) >> 12) + in13;
        t12a = ((in13 * 1189 + in3 * (3920 - 4096) + 2048) >> 12) + in3;
        t13a = ((in5 * (3612 - 4096) + in11 * 1931 + 2048) >> 12) + in5;
        t14a = (in9 * 1299 + in7 * 1583 + 1024) >> 11;
        t15a = ((in1 * (4076 - 4096) + in15 * 401 + 2048) >> 12) + in1;
    }
    int32_t t8 = av1_iclip(t8a + t9a, mn, mx), t9 = av1_iclip(t8a - t9a, mn, mx);
    int32_t t10 = av1_iclip(t11a - t10a, mn, mx), t11 = av1_iclip(t11a + t10a, mn, mx);
    int32_t t12 = av1_iclip(t12a + t13a, mn, mx), t13 = av1_iclip(t12a - t13a, mn, mx);
    int32_t t14 = av1_iclip(t15a - t14a, mn, mx), t15 = av1_iclip(t15a + t14a, mn, mx);
    t9a = ((t14 * 1567 - t9 * (3784 - 4096) + 2048) >> 12) - t9;
    t14a = ((t14 * (3784 - 4096) + t9 * 1567 + 2048) >> 12) + t14;
    t10a = ((-(t13 * (3784 - 4096) + t10 * 1567) + 2048) >> 12) - t13;
    t13a = ((t13 * 1567 - t10 * (3784 - 4096) + 2048) >> 12) - t10;
    t8a = av1_iclip(t8 + t11, mn, mx); t9 = av1_iclip(t9a + t10a, mn, mx);
    t10 = av1_iclip(t9a - t10a, mn, mx); t11a = av1_iclip(t8 - t11, mn, mx);
    t12a = av1_iclip(t15 - t12, mn, mx); t13 = av1_iclip(t14a - t13a, mn, mx);
    t14 = av1_iclip(t14a + t13a, mn, mx); t15a = av1_iclip(t15 + t12, mn, mx);
    t10a = ((t13 - t10) * 181 + 128) >> 8; t13a = ((t13 + t10) * 181 + 128) >> 8;
    t11 = ((t12a - t11a) * 181 + 128) >> 8; t12 = ((t12a + t11a) * 181 + 128) >> 8;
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

static void dct32_1d_core(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx, int tx64) {
    dct16_1d_core(c, off, s * 2, mn, mx, tx64);
    int32_t w[16];
    int32_t in1 = c[off + s], in3 = c[off + 3 * s], in5 = c[off + 5 * s], in7 = c[off + 7 * s];
    int32_t in9 = c[off + 9 * s], in11 = c[off + 11 * s], in13 = c[off + 13 * s], in15 = c[off + 15 * s];
    if (tx64) {
        w[0] = (in1 * 201 + 2048) >> 12; w[1] = (in15 * -2751 + 2048) >> 12;
        w[2] = (in9 * 1751 + 2048) >> 12; w[3] = (in7 * -1380 + 2048) >> 12;
        w[4] = (in5 * 995 + 2048) >> 12; w[5] = (in11 * -2106 + 2048) >> 12;
        w[6] = (in13 * 2440 + 2048) >> 12; w[7] = (in3 * -601 + 2048) >> 12;
        w[8] = (in3 * 4052 + 2048) >> 12; w[9] = (in13 * 3290 + 2048) >> 12;
        w[10] = (in11 * 3513 + 2048) >> 12; w[11] = (in5 * 3973 + 2048) >> 12;
        w[12] = (in7 * 3857 + 2048) >> 12; w[13] = (in9 * 3703 + 2048) >> 12;
        w[14] = (in15 * 3035 + 2048) >> 12; w[15] = (in1 * 4091 + 2048) >> 12;
    } else {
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
    }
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
        int base = q * 4;
        for (int i = 0; i < 2; i++) {
            int32_t a = w[base + i], b = w[base + 3 - i];
            w[base + i] = av1_iclip((q & 1) ? (b - a) : (a + b), mn, mx);
            w[base + 3 - i] = av1_iclip((q & 1) ? (b + a) : (a - b), mn, mx);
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

static void dct64_1d(int32_t *c, int64_t off, int64_t s, int32_t mn, int32_t mx) {
    dct32_1d_core(c, off, s * 2, mn, mx, 1);
    int32_t w[32];
    int32_t in1 = c[off + s], in3 = c[off + 3 * s], in5 = c[off + 5 * s], in7 = c[off + 7 * s];
    int32_t in9 = c[off + 9 * s], in11 = c[off + 11 * s], in13 = c[off + 13 * s], in15 = c[off + 15 * s];
    int32_t in17 = c[off + 17 * s], in19 = c[off + 19 * s], in21 = c[off + 21 * s], in23 = c[off + 23 * s];
    int32_t in25 = c[off + 25 * s], in27 = c[off + 27 * s], in29 = c[off + 29 * s], in31 = c[off + 31 * s];
    w[0] = (in1 * 101 + 2048) >> 12; w[1] = (in31 * -2824 + 2048) >> 12;
    w[2] = (in17 * 1660 + 2048) >> 12; w[3] = (in15 * -1474 + 2048) >> 12;
    w[4] = (in9 * 897 + 2048) >> 12; w[5] = (in23 * -2191 + 2048) >> 12;
    w[6] = (in25 * 2359 + 2048) >> 12; w[7] = (in7 * -700 + 2048) >> 12;
    w[8] = (in5 * 501 + 2048) >> 12; w[9] = (in27 * -2520 + 2048) >> 12;
    w[10] = (in21 * 2019 + 2048) >> 12; w[11] = (in11 * -1092 + 2048) >> 12;
    w[12] = (in13 * 1285 + 2048) >> 12; w[13] = (in19 * -1842 + 2048) >> 12;
    w[14] = (in29 * 2675 + 2048) >> 12; w[15] = (in3 * -301 + 2048) >> 12;
    w[16] = (in3 * 4085 + 2048) >> 12; w[17] = (in29 * 3102 + 2048) >> 12;
    w[18] = (in19 * 3659 + 2048) >> 12; w[19] = (in13 * 3889 + 2048) >> 12;
    w[20] = (in11 * 3948 + 2048) >> 12; w[21] = (in21 * 3564 + 2048) >> 12;
    w[22] = (in27 * 3229 + 2048) >> 12; w[23] = (in5 * 4065 + 2048) >> 12;
    w[24] = (in7 * 4036 + 2048) >> 12; w[25] = (in25 * 3349 + 2048) >> 12;
    w[26] = (in23 * 3461 + 2048) >> 12; w[27] = (in9 * 3996 + 2048) >> 12;
    w[28] = (in15 * 3822 + 2048) >> 12; w[29] = (in17 * 3745 + 2048) >> 12;
    w[30] = (in31 * 2967 + 2048) >> 12; w[31] = (in1 * 4095 + 2048) >> 12;
    for (int p = 0; p < 8; p++) {
        int a = p * 4, b = a + 2;
        int32_t x0 = w[a], x1 = w[a + 1], y0 = w[b], y1 = w[b + 1];
        w[a] = av1_iclip(x0 + x1, mn, mx); w[a + 1] = av1_iclip(x0 - x1, mn, mx);
        w[b] = av1_iclip(y1 - y0, mn, mx); w[b + 1] = av1_iclip(y1 + y0, mn, mx);
    }
    int32_t n1 = ((w[1] * 20 + w[30] * 401 + 2048) >> 12) - w[1];
    int32_t n30 = ((w[1] * 401 + w[30] * -20 + 2048) >> 12) + w[30];
    int32_t n2 = ((w[2] * -401 + w[29] * 20 + 2048) >> 12) - w[29];
    int32_t n29 = ((w[2] * 20 + w[29] * 401 + 2048) >> 12) - w[2];
    int32_t n5 = (w[5] * -1299 + w[26] * 1583 + 1024) >> 11;
    int32_t n26 = (w[5] * 1583 + w[26] * 1299 + 1024) >> 11;
    int32_t n6 = (w[6] * -1583 + w[25] * -1299 + 1024) >> 11;
    int32_t n25 = (w[6] * -1299 + w[25] * 1583 + 1024) >> 11;
    int32_t n9 = ((w[9] * 484 + w[22] * 1931 + 2048) >> 12) - w[9];
    int32_t n22 = ((w[9] * 1931 + w[22] * -484 + 2048) >> 12) + w[22];
    int32_t n10 = ((w[10] * -1931 + w[21] * 484 + 2048) >> 12) - w[21];
    int32_t n21 = ((w[10] * 484 + w[21] * 1931 + 2048) >> 12) - w[10];
    int32_t n13 = ((w[13] * -1189 + w[18] * -176 + 2048) >> 12) + w[18];
    int32_t n18 = ((w[13] * -176 + w[18] * 1189 + 2048) >> 12) + w[13];
    int32_t n14 = ((w[14] * 176 + w[17] * -1189 + 2048) >> 12) - w[14];
    int32_t n17 = ((w[14] * -1189 + w[17] * -176 + 2048) >> 12) + w[17];
    w[1] = n1; w[30] = n30; w[2] = n2; w[29] = n29; w[5] = n5; w[26] = n26; w[6] = n6; w[25] = n25;
    w[9] = n9; w[22] = n22; w[10] = n10; w[21] = n21; w[13] = n13; w[18] = n18; w[14] = n14; w[17] = n17;
    for (int q = 0; q < 8; q++) {
        int base = q * 4;
        for (int i = 0; i < 2; i++) {
            int32_t a = w[base + i], b = w[base + 3 - i];
            w[base + i] = av1_iclip((q & 1) ? (b - a) : (a + b), mn, mx);
            w[base + 3 - i] = av1_iclip((q & 1) ? (b + a) : (a - b), mn, mx);
        }
    }
    for (int k = 0; k < 2; k++) {
        int i = 2 + k, j = 31 - i; int32_t a = w[i], b = w[j];
        w[i] = ((a * 79 + b * 799 + 2048) >> 12) - a;
        w[j] = ((a * 799 + b * -79 + 2048) >> 12) + b;
    }
    for (int k = 0; k < 2; k++) {
        int i = 4 + k, j = 31 - i; int32_t a = w[i], b = w[j];
        w[i] = ((a * -799 + b * 79 + 2048) >> 12) - b;
        w[j] = ((a * 79 + b * 799 + 2048) >> 12) - a;
    }
    for (int k = 0; k < 2; k++) {
        int i = 10 + k, j = 31 - i; int32_t a = w[i], b = w[j];
        w[i] = (a * -1138 + b * 1703 + 1024) >> 11;
        w[j] = (a * 1703 + b * 1138 + 1024) >> 11;
    }
    for (int k = 0; k < 2; k++) {
        int i = 12 + k, j = 31 - i; int32_t a = w[i], b = w[j];
        w[i] = (a * -1703 + b * -1138 + 1024) >> 11;
        w[j] = (a * -1138 + b * 1703 + 1024) >> 11;
    }
    for (int o = 0; o < 4; o++) {
        int base = o * 8;
        for (int i = 0; i < 4; i++) {
            int32_t a = w[base + i], b = w[base + 7 - i];
            w[base + i] = av1_iclip((o & 1) ? (b - a) : (a + b), mn, mx);
            w[base + 7 - i] = av1_iclip((o & 1) ? (b + a) : (a - b), mn, mx);
        }
    }
    for (int k = 0; k < 4; k++) {
        int i = 4 + k, j = 31 - i; int32_t a = w[i], b = w[j];
        w[i] = ((a * 312 + b * 1567 + 2048) >> 12) - a;
        w[j] = ((a * 1567 + b * -312 + 2048) >> 12) + b;
    }
    for (int k = 0; k < 4; k++) {
        int i = 8 + k, j = 31 - i; int32_t a = w[i], b = w[j];
        w[i] = ((a * -1567 + b * 312 + 2048) >> 12) - b;
        w[j] = ((a * 312 + b * 1567 + 2048) >> 12) - a;
    }
    for (int i = 0; i < 8; i++) {
        int32_t a = w[i], b = w[15 - i], c0 = w[16 + i], c1 = w[31 - i];
        w[i] = av1_iclip(a + b, mn, mx); w[15 - i] = av1_iclip(a - b, mn, mx);
        w[16 + i] = av1_iclip(c1 - c0, mn, mx); w[31 - i] = av1_iclip(c1 + c0, mn, mx);
    }
    for (int k = 0; k < 8; k++) {
        int i = 8 + k; int32_t a = w[i], b = w[31 - i];
        w[i] = ((b - a) * 181 + 128) >> 8;
        w[31 - i] = ((b + a) * 181 + 128) >> 8;
    }
    int32_t even[32];
    for (int k = 0; k < 32; k++) even[k] = c[off + 2 * k * s];
    for (int k = 0; k < 32; k++) {
        c[off + k * s] = av1_iclip(even[k] + w[31 - k], mn, mx);
        c[off + (63 - k) * s] = av1_iclip(even[k] - w[31 - k], mn, mx);
    }
}

static void apply_1d_tx(int32_t *c, int64_t off, int64_t s, int32_t lsz, int32_t t1d, int32_t mn, int32_t mx) {
    if (t1d == 0) {
        if (lsz == 0) dct4_1d(c, off, s, mn, mx);
        else if (lsz == 1) dct8_1d(c, off, s, mn, mx);
        else if (lsz == 2) dct16_1d(c, off, s, mn, mx);
        else if (lsz == 3) dct32_1d(c, off, s, mn, mx);
        else dct64_1d(c, off, s, mn, mx);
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

#if KTV_X86 && !(defined(__GNUC__) && !defined(__clang__) && !defined(__AVX__) && defined(_WIN32))
#define AV1_CLIP_V8(v, mn, mx) _mm256_min_epi32(_mm256_max_epi32((v), (mn)), (mx))
#define AV1_MAC2_S12(a, ca, b, cb, r2048) \
    _mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(_mm256_mullo_epi32((a), (ca)), _mm256_mullo_epi32((b), (cb))), (r2048)), 12)
#define AV1_MAC2_S11(a, ca, b, cb, r1024) \
    _mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(_mm256_mullo_epi32((a), (ca)), _mm256_mullo_epi32((b), (cb))), (r1024)), 11)
#define AV1_MUL181_S8(x, c181, r128) \
    _mm256_srai_epi32(_mm256_add_epi32(_mm256_mullo_epi32((x), (c181)), (r128)), 8)
#define AV1_MUL_S12(a, ca, r2048) \
    _mm256_srai_epi32(_mm256_add_epi32(_mm256_mullo_epi32((a), _mm256_set1_epi32(ca)), (r2048)), 12)
#define KTV_AV1_ALIGN32 _Alignas(32)

KTV_TARGET_AVX2 static void dct4_tx64_v8(__m256i *c, int64_t s, __m256i v_mn, __m256i v_mx) {
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128), r2048 = _mm256_set1_epi32(2048);
    __m256i in0 = c[0], in1 = c[s];
    __m256i t0 = AV1_MUL181_S8(in0, c181, r128);
    __m256i t2 = AV1_MUL_S12(in1, 1567, r2048);
    __m256i t3 = AV1_MUL_S12(in1, 3784, r2048);
    c[0] = AV1_CLIP_V8(_mm256_add_epi32(t0, t3), v_mn, v_mx);
    c[s] = AV1_CLIP_V8(_mm256_add_epi32(t0, t2), v_mn, v_mx);
    c[2 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t0, t2), v_mn, v_mx);
    c[3 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t0, t3), v_mn, v_mx);
}

KTV_TARGET_AVX2 static void dct8_tx64_v8(__m256i *c, int64_t s, __m256i v_mn, __m256i v_mx) {
    dct4_tx64_v8(c, s * 2, v_mn, v_mx);
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128), r2048 = _mm256_set1_epi32(2048);
    __m256i in1 = c[s], in3 = c[3 * s];
    __m256i t4a = AV1_MUL_S12(in1, 799, r2048), t5a = AV1_MUL_S12(in3, -2276, r2048);
    __m256i t6a = AV1_MUL_S12(in3, 3406, r2048), t7a = AV1_MUL_S12(in1, 4017, r2048);
    __m256i t4 = AV1_CLIP_V8(_mm256_add_epi32(t4a, t5a), v_mn, v_mx);
    __m256i t5d = AV1_CLIP_V8(_mm256_sub_epi32(t4a, t5a), v_mn, v_mx);
    __m256i t7 = AV1_CLIP_V8(_mm256_add_epi32(t7a, t6a), v_mn, v_mx);
    __m256i t6d = AV1_CLIP_V8(_mm256_sub_epi32(t7a, t6a), v_mn, v_mx);
    __m256i t5 = AV1_MUL181_S8(_mm256_sub_epi32(t6d, t5d), c181, r128);
    __m256i t6 = AV1_MUL181_S8(_mm256_add_epi32(t6d, t5d), c181, r128);
    __m256i t0 = c[0], t1 = c[2 * s], t2 = c[4 * s], t3 = c[6 * s];
    c[0] = AV1_CLIP_V8(_mm256_add_epi32(t0, t7), v_mn, v_mx);
    c[s] = AV1_CLIP_V8(_mm256_add_epi32(t1, t6), v_mn, v_mx);
    c[2 * s] = AV1_CLIP_V8(_mm256_add_epi32(t2, t5), v_mn, v_mx);
    c[3 * s] = AV1_CLIP_V8(_mm256_add_epi32(t3, t4), v_mn, v_mx);
    c[4 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t3, t4), v_mn, v_mx);
    c[5 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t2, t5), v_mn, v_mx);
    c[6 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t1, t6), v_mn, v_mx);
    c[7 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t0, t7), v_mn, v_mx);
}

KTV_TARGET_AVX2 static void dct16_tx64_v8(__m256i *c, int64_t s, __m256i v_mn, __m256i v_mx) {
    dct8_tx64_v8(c, s * 2, v_mn, v_mx);
    const __m256i r2048 = _mm256_set1_epi32(2048), c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128);
    const __m256i c1567 = _mm256_set1_epi32(1567), c312 = _mm256_set1_epi32(312), cm312 = _mm256_set1_epi32(-312);
    __m256i in1 = c[s], in3 = c[3 * s], in5 = c[5 * s], in7 = c[7 * s];
    __m256i t8a = AV1_MUL_S12(in1, 401, r2048), t9a = AV1_MUL_S12(in7, -2598, r2048);
    __m256i t10a = AV1_MUL_S12(in5, 1931, r2048), t11a = AV1_MUL_S12(in3, -1189, r2048);
    __m256i t12a = AV1_MUL_S12(in3, 3920, r2048), t13a = AV1_MUL_S12(in5, 3612, r2048);
    __m256i t14a = AV1_MUL_S12(in7, 3166, r2048), t15a = AV1_MUL_S12(in1, 4076, r2048);
    __m256i t8 = AV1_CLIP_V8(_mm256_add_epi32(t8a, t9a), v_mn, v_mx), t9 = AV1_CLIP_V8(_mm256_sub_epi32(t8a, t9a), v_mn, v_mx);
    __m256i t10 = AV1_CLIP_V8(_mm256_sub_epi32(t11a, t10a), v_mn, v_mx), t11 = AV1_CLIP_V8(_mm256_add_epi32(t11a, t10a), v_mn, v_mx);
    __m256i t12 = AV1_CLIP_V8(_mm256_add_epi32(t12a, t13a), v_mn, v_mx), t13 = AV1_CLIP_V8(_mm256_sub_epi32(t12a, t13a), v_mn, v_mx);
    __m256i t14 = AV1_CLIP_V8(_mm256_sub_epi32(t15a, t14a), v_mn, v_mx), t15 = AV1_CLIP_V8(_mm256_add_epi32(t15a, t14a), v_mn, v_mx);
    t9a = _mm256_sub_epi32(AV1_MAC2_S12(t14, c1567, t9, c312, r2048), t9);
    t14a = _mm256_add_epi32(AV1_MAC2_S12(t14, cm312, t9, c1567, r2048), t14);
    t10a = _mm256_sub_epi32(AV1_MAC2_S12(t13, c312, t10, _mm256_set1_epi32(-1567), r2048), t13);
    t13a = _mm256_sub_epi32(AV1_MAC2_S12(t13, c1567, t10, c312, r2048), t10);
    t8a = AV1_CLIP_V8(_mm256_add_epi32(t8, t11), v_mn, v_mx);
    t9 = AV1_CLIP_V8(_mm256_add_epi32(t9a, t10a), v_mn, v_mx);
    t10 = AV1_CLIP_V8(_mm256_sub_epi32(t9a, t10a), v_mn, v_mx);
    t11a = AV1_CLIP_V8(_mm256_sub_epi32(t8, t11), v_mn, v_mx);
    t12a = AV1_CLIP_V8(_mm256_sub_epi32(t15, t12), v_mn, v_mx);
    t13 = AV1_CLIP_V8(_mm256_sub_epi32(t14a, t13a), v_mn, v_mx);
    t14 = AV1_CLIP_V8(_mm256_add_epi32(t14a, t13a), v_mn, v_mx);
    t15a = AV1_CLIP_V8(_mm256_add_epi32(t15, t12), v_mn, v_mx);
    t10a = AV1_MUL181_S8(_mm256_sub_epi32(t13, t10), c181, r128);
    t13a = AV1_MUL181_S8(_mm256_add_epi32(t13, t10), c181, r128);
    t11 = AV1_MUL181_S8(_mm256_sub_epi32(t12a, t11a), c181, r128);
    t12 = AV1_MUL181_S8(_mm256_add_epi32(t12a, t11a), c181, r128);
    __m256i t0 = c[0], t1 = c[2 * s], t2 = c[4 * s], t3 = c[6 * s];
    __m256i t4 = c[8 * s], t5 = c[10 * s], t6 = c[12 * s], t7 = c[14 * s];
    c[0] = AV1_CLIP_V8(_mm256_add_epi32(t0, t15a), v_mn, v_mx); c[s] = AV1_CLIP_V8(_mm256_add_epi32(t1, t14), v_mn, v_mx);
    c[2 * s] = AV1_CLIP_V8(_mm256_add_epi32(t2, t13a), v_mn, v_mx); c[3 * s] = AV1_CLIP_V8(_mm256_add_epi32(t3, t12), v_mn, v_mx);
    c[4 * s] = AV1_CLIP_V8(_mm256_add_epi32(t4, t11), v_mn, v_mx); c[5 * s] = AV1_CLIP_V8(_mm256_add_epi32(t5, t10a), v_mn, v_mx);
    c[6 * s] = AV1_CLIP_V8(_mm256_add_epi32(t6, t9), v_mn, v_mx); c[7 * s] = AV1_CLIP_V8(_mm256_add_epi32(t7, t8a), v_mn, v_mx);
    c[8 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t7, t8a), v_mn, v_mx); c[9 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t6, t9), v_mn, v_mx);
    c[10 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t5, t10a), v_mn, v_mx); c[11 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t4, t11), v_mn, v_mx);
    c[12 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t3, t12), v_mn, v_mx); c[13 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t2, t13a), v_mn, v_mx);
    c[14 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t1, t14), v_mn, v_mx); c[15 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t0, t15a), v_mn, v_mx);
}

KTV_TARGET_AVX2 static void dct32_tx64_v8(__m256i *c, int64_t s, __m256i v_mn, __m256i v_mx) {
    dct16_tx64_v8(c, s * 2, v_mn, v_mx);
    const __m256i r1024 = _mm256_set1_epi32(1024), r2048 = _mm256_set1_epi32(2048);
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128);
    const __m256i c799 = _mm256_set1_epi32(799), c79 = _mm256_set1_epi32(79), cm79 = _mm256_set1_epi32(-79), cm799 = _mm256_set1_epi32(-799);
    const __m256i c1703 = _mm256_set1_epi32(1703), c1138 = _mm256_set1_epi32(1138), cm1138 = _mm256_set1_epi32(-1138), cm1703 = _mm256_set1_epi32(-1703);
    const __m256i c1567 = _mm256_set1_epi32(1567), c312 = _mm256_set1_epi32(312), cm312 = _mm256_set1_epi32(-312), cm1567 = _mm256_set1_epi32(-1567);
    KTV_AV1_ALIGN32 __m256i w[16];
    __m256i in1 = c[s], in3 = c[3 * s], in5 = c[5 * s], in7 = c[7 * s];
    __m256i in9 = c[9 * s], in11 = c[11 * s], in13 = c[13 * s], in15 = c[15 * s];
    w[0] = AV1_MUL_S12(in1, 201, r2048); w[1] = AV1_MUL_S12(in15, -2751, r2048);
    w[2] = AV1_MUL_S12(in9, 1751, r2048); w[3] = AV1_MUL_S12(in7, -1380, r2048);
    w[4] = AV1_MUL_S12(in5, 995, r2048); w[5] = AV1_MUL_S12(in11, -2106, r2048);
    w[6] = AV1_MUL_S12(in13, 2440, r2048); w[7] = AV1_MUL_S12(in3, -601, r2048);
    w[8] = AV1_MUL_S12(in3, 4052, r2048); w[9] = AV1_MUL_S12(in13, 3290, r2048);
    w[10] = AV1_MUL_S12(in11, 3513, r2048); w[11] = AV1_MUL_S12(in5, 3973, r2048);
    w[12] = AV1_MUL_S12(in7, 3857, r2048); w[13] = AV1_MUL_S12(in9, 3703, r2048);
    w[14] = AV1_MUL_S12(in15, 3035, r2048); w[15] = AV1_MUL_S12(in1, 4091, r2048);
    for (int p = 0; p < 4; p++) {
        int a = p * 4, b = a + 2;
        __m256i x0 = w[a], x1 = w[a + 1], y0 = w[b], y1 = w[b + 1];
        w[a] = AV1_CLIP_V8(_mm256_add_epi32(x0, x1), v_mn, v_mx); w[a + 1] = AV1_CLIP_V8(_mm256_sub_epi32(x0, x1), v_mn, v_mx);
        w[b] = AV1_CLIP_V8(_mm256_sub_epi32(y1, y0), v_mn, v_mx); w[b + 1] = AV1_CLIP_V8(_mm256_add_epi32(y1, y0), v_mn, v_mx);
    }
    __m256i n1 = _mm256_sub_epi32(AV1_MAC2_S12(w[14], c799, w[1], c79, r2048), w[1]);
    __m256i n14 = _mm256_add_epi32(AV1_MAC2_S12(w[14], cm79, w[1], c799, r2048), w[14]);
    __m256i n2 = _mm256_sub_epi32(AV1_MAC2_S12(w[13], c79, w[2], cm799, r2048), w[13]);
    __m256i n13 = _mm256_sub_epi32(AV1_MAC2_S12(w[13], c799, w[2], c79, r2048), w[2]);
    __m256i n5 = AV1_MAC2_S11(w[10], c1703, w[5], cm1138, r1024);
    __m256i n10 = AV1_MAC2_S11(w[10], c1138, w[5], c1703, r1024);
    __m256i n6 = AV1_MAC2_S11(w[9], cm1138, w[6], cm1703, r1024);
    __m256i n9 = AV1_MAC2_S11(w[9], c1703, w[6], cm1138, r1024);
    w[1] = n1; w[14] = n14; w[2] = n2; w[13] = n13; w[5] = n5; w[10] = n10; w[6] = n6; w[9] = n9;
    for (int q = 0; q < 4; q++) {
        int base = q * 4;
        for (int i = 0; i < 2; i++) {
            __m256i a = w[base + i], b = w[base + 3 - i];
            w[base + i] = AV1_CLIP_V8((q & 1) ? _mm256_sub_epi32(b, a) : _mm256_add_epi32(a, b), v_mn, v_mx);
            w[base + 3 - i] = AV1_CLIP_V8((q & 1) ? _mm256_add_epi32(b, a) : _mm256_sub_epi32(a, b), v_mn, v_mx);
        }
    }
    n2 = _mm256_sub_epi32(AV1_MAC2_S12(w[13], c1567, w[2], c312, r2048), w[2]);
    n13 = _mm256_add_epi32(AV1_MAC2_S12(w[13], cm312, w[2], c1567, r2048), w[13]);
    __m256i n3 = _mm256_sub_epi32(AV1_MAC2_S12(w[12], c1567, w[3], c312, r2048), w[3]);
    __m256i n12 = _mm256_add_epi32(AV1_MAC2_S12(w[12], cm312, w[3], c1567, r2048), w[12]);
    __m256i n4 = _mm256_sub_epi32(AV1_MAC2_S12(w[11], c312, w[4], cm1567, r2048), w[11]);
    __m256i n11 = _mm256_sub_epi32(AV1_MAC2_S12(w[11], c1567, w[4], c312, r2048), w[4]);
    n5 = _mm256_sub_epi32(AV1_MAC2_S12(w[10], c312, w[5], cm1567, r2048), w[10]);
    n10 = _mm256_sub_epi32(AV1_MAC2_S12(w[10], c1567, w[5], c312, r2048), w[5]);
    w[2] = n2; w[13] = n13; w[3] = n3; w[12] = n12; w[4] = n4; w[11] = n11; w[5] = n5; w[10] = n10;
    for (int i = 0; i < 4; i++) {
        __m256i a = w[i], b = w[7 - i], c0 = w[8 + i], c1 = w[15 - i];
        w[i] = AV1_CLIP_V8(_mm256_add_epi32(a, b), v_mn, v_mx); w[7 - i] = AV1_CLIP_V8(_mm256_sub_epi32(a, b), v_mn, v_mx);
        w[8 + i] = AV1_CLIP_V8(_mm256_sub_epi32(c1, c0), v_mn, v_mx); w[15 - i] = AV1_CLIP_V8(_mm256_add_epi32(c1, c0), v_mn, v_mx);
    }
    for (int i = 0; i < 4; i++) {
        int idx = 4 + i;
        __m256i a = w[idx], b = w[15 - idx];
        w[idx] = AV1_MUL181_S8(_mm256_sub_epi32(b, a), c181, r128);
        w[15 - idx] = AV1_MUL181_S8(_mm256_add_epi32(b, a), c181, r128);
    }
    KTV_AV1_ALIGN32 __m256i even[16];
    for (int k = 0; k < 16; k++) even[k] = c[2 * k * s];
    for (int k = 0; k < 16; k++) {
        c[k * s] = AV1_CLIP_V8(_mm256_add_epi32(even[k], w[15 - k]), v_mn, v_mx);
        c[(31 - k) * s] = AV1_CLIP_V8(_mm256_sub_epi32(even[k], w[15 - k]), v_mn, v_mx);
    }
}

KTV_TARGET_AVX2 static void dct64_v8(__m256i *c, __m256i v_mn, __m256i v_mx) {
    dct32_tx64_v8(c, 2, v_mn, v_mx);
    const __m256i r1024 = _mm256_set1_epi32(1024), r2048 = _mm256_set1_epi32(2048);
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128);
    KTV_AV1_ALIGN32 __m256i w[32];
    __m256i in1 = c[1], in3 = c[3], in5 = c[5], in7 = c[7], in9 = c[9], in11 = c[11], in13 = c[13], in15 = c[15];
    __m256i in17 = c[17], in19 = c[19], in21 = c[21], in23 = c[23], in25 = c[25], in27 = c[27], in29 = c[29], in31 = c[31];
    w[0] = AV1_MUL_S12(in1, 101, r2048); w[1] = AV1_MUL_S12(in31, -2824, r2048);
    w[2] = AV1_MUL_S12(in17, 1660, r2048); w[3] = AV1_MUL_S12(in15, -1474, r2048);
    w[4] = AV1_MUL_S12(in9, 897, r2048); w[5] = AV1_MUL_S12(in23, -2191, r2048);
    w[6] = AV1_MUL_S12(in25, 2359, r2048); w[7] = AV1_MUL_S12(in7, -700, r2048);
    w[8] = AV1_MUL_S12(in5, 501, r2048); w[9] = AV1_MUL_S12(in27, -2520, r2048);
    w[10] = AV1_MUL_S12(in21, 2019, r2048); w[11] = AV1_MUL_S12(in11, -1092, r2048);
    w[12] = AV1_MUL_S12(in13, 1285, r2048); w[13] = AV1_MUL_S12(in19, -1842, r2048);
    w[14] = AV1_MUL_S12(in29, 2675, r2048); w[15] = AV1_MUL_S12(in3, -301, r2048);
    w[16] = AV1_MUL_S12(in3, 4085, r2048); w[17] = AV1_MUL_S12(in29, 3102, r2048);
    w[18] = AV1_MUL_S12(in19, 3659, r2048); w[19] = AV1_MUL_S12(in13, 3889, r2048);
    w[20] = AV1_MUL_S12(in11, 3948, r2048); w[21] = AV1_MUL_S12(in21, 3564, r2048);
    w[22] = AV1_MUL_S12(in27, 3229, r2048); w[23] = AV1_MUL_S12(in5, 4065, r2048);
    w[24] = AV1_MUL_S12(in7, 4036, r2048); w[25] = AV1_MUL_S12(in25, 3349, r2048);
    w[26] = AV1_MUL_S12(in23, 3461, r2048); w[27] = AV1_MUL_S12(in9, 3996, r2048);
    w[28] = AV1_MUL_S12(in15, 3822, r2048); w[29] = AV1_MUL_S12(in17, 3745, r2048);
    w[30] = AV1_MUL_S12(in31, 2967, r2048); w[31] = AV1_MUL_S12(in1, 4095, r2048);
    for (int p = 0; p < 8; p++) {
        int a = p * 4, b = a + 2;
        __m256i x0 = w[a], x1 = w[a + 1], y0 = w[b], y1 = w[b + 1];
        w[a] = AV1_CLIP_V8(_mm256_add_epi32(x0, x1), v_mn, v_mx); w[a + 1] = AV1_CLIP_V8(_mm256_sub_epi32(x0, x1), v_mn, v_mx);
        w[b] = AV1_CLIP_V8(_mm256_sub_epi32(y1, y0), v_mn, v_mx); w[b + 1] = AV1_CLIP_V8(_mm256_add_epi32(y1, y0), v_mn, v_mx);
    }
    const __m256i c20 = _mm256_set1_epi32(20), cm20 = _mm256_set1_epi32(-20), c401 = _mm256_set1_epi32(401), cm401 = _mm256_set1_epi32(-401);
    const __m256i c1299 = _mm256_set1_epi32(1299), cm1299 = _mm256_set1_epi32(-1299), c1583 = _mm256_set1_epi32(1583), cm1583 = _mm256_set1_epi32(-1583);
    const __m256i c484 = _mm256_set1_epi32(484), cm484 = _mm256_set1_epi32(-484), c1931 = _mm256_set1_epi32(1931), cm1931 = _mm256_set1_epi32(-1931);
    const __m256i c1189 = _mm256_set1_epi32(1189), cm1189 = _mm256_set1_epi32(-1189), c176 = _mm256_set1_epi32(176), cm176 = _mm256_set1_epi32(-176);
    __m256i n1 = _mm256_sub_epi32(AV1_MAC2_S12(w[1], c20, w[30], c401, r2048), w[1]);
    __m256i n30 = _mm256_add_epi32(AV1_MAC2_S12(w[1], c401, w[30], cm20, r2048), w[30]);
    __m256i n2 = _mm256_sub_epi32(AV1_MAC2_S12(w[2], cm401, w[29], c20, r2048), w[29]);
    __m256i n29 = _mm256_sub_epi32(AV1_MAC2_S12(w[2], c20, w[29], c401, r2048), w[2]);
    __m256i n5 = AV1_MAC2_S11(w[5], cm1299, w[26], c1583, r1024);
    __m256i n26 = AV1_MAC2_S11(w[5], c1583, w[26], c1299, r1024);
    __m256i n6 = AV1_MAC2_S11(w[6], cm1583, w[25], cm1299, r1024);
    __m256i n25 = AV1_MAC2_S11(w[6], cm1299, w[25], c1583, r1024);
    __m256i n9 = _mm256_sub_epi32(AV1_MAC2_S12(w[9], c484, w[22], c1931, r2048), w[9]);
    __m256i n22 = _mm256_add_epi32(AV1_MAC2_S12(w[9], c1931, w[22], cm484, r2048), w[22]);
    __m256i n10 = _mm256_sub_epi32(AV1_MAC2_S12(w[10], cm1931, w[21], c484, r2048), w[21]);
    __m256i n21 = _mm256_sub_epi32(AV1_MAC2_S12(w[10], c484, w[21], c1931, r2048), w[10]);
    __m256i n13 = _mm256_add_epi32(AV1_MAC2_S12(w[13], cm1189, w[18], cm176, r2048), w[18]);
    __m256i n18 = _mm256_add_epi32(AV1_MAC2_S12(w[13], cm176, w[18], c1189, r2048), w[13]);
    __m256i n14 = _mm256_sub_epi32(AV1_MAC2_S12(w[14], c176, w[17], cm1189, r2048), w[14]);
    __m256i n17 = _mm256_add_epi32(AV1_MAC2_S12(w[14], cm1189, w[17], cm176, r2048), w[17]);
    w[1] = n1; w[30] = n30; w[2] = n2; w[29] = n29; w[5] = n5; w[26] = n26; w[6] = n6; w[25] = n25;
    w[9] = n9; w[22] = n22; w[10] = n10; w[21] = n21; w[13] = n13; w[18] = n18; w[14] = n14; w[17] = n17;
    for (int q = 0; q < 8; q++) {
        int base = q * 4;
        for (int i = 0; i < 2; i++) {
            __m256i a = w[base + i], b = w[base + 3 - i];
            w[base + i] = AV1_CLIP_V8((q & 1) ? _mm256_sub_epi32(b, a) : _mm256_add_epi32(a, b), v_mn, v_mx);
            w[base + 3 - i] = AV1_CLIP_V8((q & 1) ? _mm256_add_epi32(b, a) : _mm256_sub_epi32(a, b), v_mn, v_mx);
        }
    }
    const __m256i c79 = _mm256_set1_epi32(79), cm79 = _mm256_set1_epi32(-79), c799 = _mm256_set1_epi32(799), cm799 = _mm256_set1_epi32(-799);
    const __m256i c1138 = _mm256_set1_epi32(1138), cm1138 = _mm256_set1_epi32(-1138), c1703 = _mm256_set1_epi32(1703), cm1703 = _mm256_set1_epi32(-1703);
    for (int k = 0; k < 2; k++) {
        int i = 2 + k, j = 31 - i; __m256i a = w[i], b = w[j];
        w[i] = _mm256_sub_epi32(AV1_MAC2_S12(a, c79, b, c799, r2048), a);
        w[j] = _mm256_add_epi32(AV1_MAC2_S12(a, c799, b, cm79, r2048), b);
    }
    for (int k = 0; k < 2; k++) {
        int i = 4 + k, j = 31 - i; __m256i a = w[i], b = w[j];
        w[i] = _mm256_sub_epi32(AV1_MAC2_S12(a, cm799, b, c79, r2048), b);
        w[j] = _mm256_sub_epi32(AV1_MAC2_S12(a, c79, b, c799, r2048), a);
    }
    for (int k = 0; k < 2; k++) {
        int i = 10 + k, j = 31 - i; __m256i a = w[i], b = w[j];
        w[i] = AV1_MAC2_S11(a, cm1138, b, c1703, r1024);
        w[j] = AV1_MAC2_S11(a, c1703, b, c1138, r1024);
    }
    for (int k = 0; k < 2; k++) {
        int i = 12 + k, j = 31 - i; __m256i a = w[i], b = w[j];
        w[i] = AV1_MAC2_S11(a, cm1703, b, cm1138, r1024);
        w[j] = AV1_MAC2_S11(a, cm1138, b, c1703, r1024);
    }
    for (int o = 0; o < 4; o++) {
        int base = o * 8;
        for (int i = 0; i < 4; i++) {
            __m256i a = w[base + i], b = w[base + 7 - i];
            w[base + i] = AV1_CLIP_V8((o & 1) ? _mm256_sub_epi32(b, a) : _mm256_add_epi32(a, b), v_mn, v_mx);
            w[base + 7 - i] = AV1_CLIP_V8((o & 1) ? _mm256_add_epi32(b, a) : _mm256_sub_epi32(a, b), v_mn, v_mx);
        }
    }
    const __m256i c312 = _mm256_set1_epi32(312), cm312 = _mm256_set1_epi32(-312), c1567 = _mm256_set1_epi32(1567), cm1567 = _mm256_set1_epi32(-1567);
    for (int k = 0; k < 4; k++) {
        int i = 4 + k, j = 31 - i; __m256i a = w[i], b = w[j];
        w[i] = _mm256_sub_epi32(AV1_MAC2_S12(a, c312, b, c1567, r2048), a);
        w[j] = _mm256_add_epi32(AV1_MAC2_S12(a, c1567, b, cm312, r2048), b);
    }
    for (int k = 0; k < 4; k++) {
        int i = 8 + k, j = 31 - i; __m256i a = w[i], b = w[j];
        w[i] = _mm256_sub_epi32(AV1_MAC2_S12(a, cm1567, b, c312, r2048), b);
        w[j] = _mm256_sub_epi32(AV1_MAC2_S12(a, c312, b, c1567, r2048), a);
    }
    for (int i = 0; i < 8; i++) {
        __m256i a = w[i], b = w[15 - i], c0 = w[16 + i], c1 = w[31 - i];
        w[i] = AV1_CLIP_V8(_mm256_add_epi32(a, b), v_mn, v_mx); w[15 - i] = AV1_CLIP_V8(_mm256_sub_epi32(a, b), v_mn, v_mx);
        w[16 + i] = AV1_CLIP_V8(_mm256_sub_epi32(c1, c0), v_mn, v_mx); w[31 - i] = AV1_CLIP_V8(_mm256_add_epi32(c1, c0), v_mn, v_mx);
    }
    for (int k = 0; k < 8; k++) {
        int i = 8 + k; __m256i a = w[i], b = w[31 - i];
        w[i] = AV1_MUL181_S8(_mm256_sub_epi32(b, a), c181, r128);
        w[31 - i] = AV1_MUL181_S8(_mm256_add_epi32(b, a), c181, r128);
    }
    KTV_AV1_ALIGN32 __m256i even[32];
    for (int k = 0; k < 32; k++) even[k] = c[2 * k];
    for (int k = 0; k < 32; k++) {
        c[k] = AV1_CLIP_V8(_mm256_add_epi32(even[k], w[31 - k]), v_mn, v_mx);
        c[63 - k] = AV1_CLIP_V8(_mm256_sub_epi32(even[k], w[31 - k]), v_mn, v_mx);
    }
}

KTV_TARGET_AVX2 static void dct4_v8(__m256i *c, int64_t s, __m256i v_mn, __m256i v_mx) {
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128);
    const __m256i c1567 = _mm256_set1_epi32(1567), c312 = _mm256_set1_epi32(312);
    const __m256i cm312 = _mm256_set1_epi32(-312), r2048 = _mm256_set1_epi32(2048);
    __m256i in0 = c[0], in1 = c[s], in2 = c[2 * s], in3 = c[3 * s];
    __m256i t0 = AV1_MUL181_S8(_mm256_add_epi32(in0, in2), c181, r128);
    __m256i t1 = AV1_MUL181_S8(_mm256_sub_epi32(in0, in2), c181, r128);
    __m256i t2 = _mm256_sub_epi32(AV1_MAC2_S12(in1, c1567, in3, c312, r2048), in3);
    __m256i t3 = _mm256_add_epi32(AV1_MAC2_S12(in1, cm312, in3, c1567, r2048), in1);
    c[0] = AV1_CLIP_V8(_mm256_add_epi32(t0, t3), v_mn, v_mx);
    c[s] = AV1_CLIP_V8(_mm256_add_epi32(t1, t2), v_mn, v_mx);
    c[2 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t1, t2), v_mn, v_mx);
    c[3 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t0, t3), v_mn, v_mx);
}

KTV_TARGET_AVX2 static void dct8_v8(__m256i *c, int64_t s, __m256i v_mn, __m256i v_mx) {
    dct4_v8(c, s * 2, v_mn, v_mx);
    const __m256i c799 = _mm256_set1_epi32(799), c79 = _mm256_set1_epi32(79), cm79 = _mm256_set1_epi32(-79);
    const __m256i c1703 = _mm256_set1_epi32(1703), c1138 = _mm256_set1_epi32(1138), cm1138 = _mm256_set1_epi32(-1138);
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128);
    const __m256i r1024 = _mm256_set1_epi32(1024), r2048 = _mm256_set1_epi32(2048);
    __m256i in1 = c[s], in3 = c[3 * s], in5 = c[5 * s], in7 = c[7 * s];
    __m256i t4a = _mm256_sub_epi32(AV1_MAC2_S12(in1, c799, in7, c79, r2048), in7);
    __m256i t5a = AV1_MAC2_S11(in5, c1703, in3, cm1138, r1024);
    __m256i t6a = AV1_MAC2_S11(in5, c1138, in3, c1703, r1024);
    __m256i t7a = _mm256_add_epi32(AV1_MAC2_S12(in1, cm79, in7, c799, r2048), in1);
    __m256i t4 = AV1_CLIP_V8(_mm256_add_epi32(t4a, t5a), v_mn, v_mx);
    __m256i t5d = AV1_CLIP_V8(_mm256_sub_epi32(t4a, t5a), v_mn, v_mx);
    __m256i t7 = AV1_CLIP_V8(_mm256_add_epi32(t7a, t6a), v_mn, v_mx);
    __m256i t6d = AV1_CLIP_V8(_mm256_sub_epi32(t7a, t6a), v_mn, v_mx);
    __m256i t5 = AV1_MUL181_S8(_mm256_sub_epi32(t6d, t5d), c181, r128);
    __m256i t6 = AV1_MUL181_S8(_mm256_add_epi32(t6d, t5d), c181, r128);
    __m256i t0 = c[0], t1 = c[2 * s], t2 = c[4 * s], t3 = c[6 * s];
    c[0] = AV1_CLIP_V8(_mm256_add_epi32(t0, t7), v_mn, v_mx);
    c[s] = AV1_CLIP_V8(_mm256_add_epi32(t1, t6), v_mn, v_mx);
    c[2 * s] = AV1_CLIP_V8(_mm256_add_epi32(t2, t5), v_mn, v_mx);
    c[3 * s] = AV1_CLIP_V8(_mm256_add_epi32(t3, t4), v_mn, v_mx);
    c[4 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t3, t4), v_mn, v_mx);
    c[5 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t2, t5), v_mn, v_mx);
    c[6 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t1, t6), v_mn, v_mx);
    c[7 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t0, t7), v_mn, v_mx);
}

KTV_TARGET_AVX2 static void dct16_v8(__m256i *c, int64_t s, __m256i v_mn, __m256i v_mx) {
    dct8_v8(c, s * 2, v_mn, v_mx);
    const __m256i r1024 = _mm256_set1_epi32(1024), r2048 = _mm256_set1_epi32(2048);
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128);
    const __m256i c1567 = _mm256_set1_epi32(1567), c312 = _mm256_set1_epi32(312), cm312 = _mm256_set1_epi32(-312);
    __m256i in1 = c[s], in3 = c[3 * s], in5 = c[5 * s], in7 = c[7 * s];
    __m256i in9 = c[9 * s], in11 = c[11 * s], in13 = c[13 * s], in15 = c[15 * s];
    __m256i t8a = _mm256_sub_epi32(AV1_MAC2_S12(in1, _mm256_set1_epi32(401), in15, _mm256_set1_epi32(20), r2048), in15);
    __m256i t9a = AV1_MAC2_S11(in9, _mm256_set1_epi32(1583), in7, _mm256_set1_epi32(-1299), r1024);
    __m256i t10a = _mm256_sub_epi32(AV1_MAC2_S12(in5, _mm256_set1_epi32(1931), in11, _mm256_set1_epi32(484), r2048), in11);
    __m256i t11a = _mm256_add_epi32(AV1_MAC2_S12(in13, _mm256_set1_epi32(-176), in3, _mm256_set1_epi32(-1189), r2048), in13);
    __m256i t12a = _mm256_add_epi32(AV1_MAC2_S12(in13, _mm256_set1_epi32(1189), in3, _mm256_set1_epi32(-176), r2048), in3);
    __m256i t13a = _mm256_add_epi32(AV1_MAC2_S12(in5, _mm256_set1_epi32(-484), in11, _mm256_set1_epi32(1931), r2048), in5);
    __m256i t14a = AV1_MAC2_S11(in9, _mm256_set1_epi32(1299), in7, _mm256_set1_epi32(1583), r1024);
    __m256i t15a = _mm256_add_epi32(AV1_MAC2_S12(in1, _mm256_set1_epi32(-20), in15, _mm256_set1_epi32(401), r2048), in1);
    __m256i t8 = AV1_CLIP_V8(_mm256_add_epi32(t8a, t9a), v_mn, v_mx), t9 = AV1_CLIP_V8(_mm256_sub_epi32(t8a, t9a), v_mn, v_mx);
    __m256i t10 = AV1_CLIP_V8(_mm256_sub_epi32(t11a, t10a), v_mn, v_mx), t11 = AV1_CLIP_V8(_mm256_add_epi32(t11a, t10a), v_mn, v_mx);
    __m256i t12 = AV1_CLIP_V8(_mm256_add_epi32(t12a, t13a), v_mn, v_mx), t13 = AV1_CLIP_V8(_mm256_sub_epi32(t12a, t13a), v_mn, v_mx);
    __m256i t14 = AV1_CLIP_V8(_mm256_sub_epi32(t15a, t14a), v_mn, v_mx), t15 = AV1_CLIP_V8(_mm256_add_epi32(t15a, t14a), v_mn, v_mx);
    t9a = _mm256_sub_epi32(AV1_MAC2_S12(t14, c1567, t9, c312, r2048), t9);
    t14a = _mm256_add_epi32(AV1_MAC2_S12(t14, cm312, t9, c1567, r2048), t14);
    t10a = _mm256_sub_epi32(AV1_MAC2_S12(t13, c312, t10, _mm256_set1_epi32(-1567), r2048), t13);
    t13a = _mm256_sub_epi32(AV1_MAC2_S12(t13, c1567, t10, c312, r2048), t10);
    t8a = AV1_CLIP_V8(_mm256_add_epi32(t8, t11), v_mn, v_mx);
    t9 = AV1_CLIP_V8(_mm256_add_epi32(t9a, t10a), v_mn, v_mx);
    t10 = AV1_CLIP_V8(_mm256_sub_epi32(t9a, t10a), v_mn, v_mx);
    t11a = AV1_CLIP_V8(_mm256_sub_epi32(t8, t11), v_mn, v_mx);
    t12a = AV1_CLIP_V8(_mm256_sub_epi32(t15, t12), v_mn, v_mx);
    t13 = AV1_CLIP_V8(_mm256_sub_epi32(t14a, t13a), v_mn, v_mx);
    t14 = AV1_CLIP_V8(_mm256_add_epi32(t14a, t13a), v_mn, v_mx);
    t15a = AV1_CLIP_V8(_mm256_add_epi32(t15, t12), v_mn, v_mx);
    t10a = AV1_MUL181_S8(_mm256_sub_epi32(t13, t10), c181, r128);
    t13a = AV1_MUL181_S8(_mm256_add_epi32(t13, t10), c181, r128);
    t11 = AV1_MUL181_S8(_mm256_sub_epi32(t12a, t11a), c181, r128);
    t12 = AV1_MUL181_S8(_mm256_add_epi32(t12a, t11a), c181, r128);
    __m256i t0 = c[0], t1 = c[2 * s], t2 = c[4 * s], t3 = c[6 * s];
    __m256i t4 = c[8 * s], t5 = c[10 * s], t6 = c[12 * s], t7 = c[14 * s];
    c[0] = AV1_CLIP_V8(_mm256_add_epi32(t0, t15a), v_mn, v_mx); c[s] = AV1_CLIP_V8(_mm256_add_epi32(t1, t14), v_mn, v_mx);
    c[2 * s] = AV1_CLIP_V8(_mm256_add_epi32(t2, t13a), v_mn, v_mx); c[3 * s] = AV1_CLIP_V8(_mm256_add_epi32(t3, t12), v_mn, v_mx);
    c[4 * s] = AV1_CLIP_V8(_mm256_add_epi32(t4, t11), v_mn, v_mx); c[5 * s] = AV1_CLIP_V8(_mm256_add_epi32(t5, t10a), v_mn, v_mx);
    c[6 * s] = AV1_CLIP_V8(_mm256_add_epi32(t6, t9), v_mn, v_mx); c[7 * s] = AV1_CLIP_V8(_mm256_add_epi32(t7, t8a), v_mn, v_mx);
    c[8 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t7, t8a), v_mn, v_mx); c[9 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t6, t9), v_mn, v_mx);
    c[10 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t5, t10a), v_mn, v_mx); c[11 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t4, t11), v_mn, v_mx);
    c[12 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t3, t12), v_mn, v_mx); c[13 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t2, t13a), v_mn, v_mx);
    c[14 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t1, t14), v_mn, v_mx); c[15 * s] = AV1_CLIP_V8(_mm256_sub_epi32(t0, t15a), v_mn, v_mx);
}

KTV_TARGET_AVX2 static void dct32_v8(__m256i *c, __m256i v_mn, __m256i v_mx) {
    dct16_v8(c, 2, v_mn, v_mx);
    const __m256i r1024 = _mm256_set1_epi32(1024), r2048 = _mm256_set1_epi32(2048);
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128);
    const __m256i c799 = _mm256_set1_epi32(799), c79 = _mm256_set1_epi32(79), cm79 = _mm256_set1_epi32(-79), cm799 = _mm256_set1_epi32(-799);
    const __m256i c1703 = _mm256_set1_epi32(1703), c1138 = _mm256_set1_epi32(1138), cm1138 = _mm256_set1_epi32(-1138), cm1703 = _mm256_set1_epi32(-1703);
    const __m256i c1567 = _mm256_set1_epi32(1567), c312 = _mm256_set1_epi32(312), cm312 = _mm256_set1_epi32(-312), cm1567 = _mm256_set1_epi32(-1567);
    KTV_AV1_ALIGN32 __m256i w[16];
    __m256i in1 = c[1], in3 = c[3], in5 = c[5], in7 = c[7], in9 = c[9], in11 = c[11], in13 = c[13], in15 = c[15];
    __m256i in17 = c[17], in19 = c[19], in21 = c[21], in23 = c[23], in25 = c[25], in27 = c[27], in29 = c[29], in31 = c[31];
    w[0] = _mm256_sub_epi32(AV1_MAC2_S12(in1, _mm256_set1_epi32(201), in31, _mm256_set1_epi32(5), r2048), in31);
    w[1] = _mm256_add_epi32(AV1_MAC2_S12(in17, _mm256_set1_epi32(-1061), in15, _mm256_set1_epi32(-2751), r2048), in17);
    w[2] = _mm256_sub_epi32(AV1_MAC2_S12(in9, _mm256_set1_epi32(1751), in23, _mm256_set1_epi32(393), r2048), in23);
    w[3] = _mm256_add_epi32(AV1_MAC2_S12(in25, _mm256_set1_epi32(-239), in7, _mm256_set1_epi32(-1380), r2048), in25);
    w[4] = _mm256_sub_epi32(AV1_MAC2_S12(in5, _mm256_set1_epi32(995), in27, _mm256_set1_epi32(123), r2048), in27);
    w[5] = _mm256_add_epi32(AV1_MAC2_S12(in21, _mm256_set1_epi32(-583), in11, _mm256_set1_epi32(-2106), r2048), in21);
    w[6] = AV1_MAC2_S11(in13, _mm256_set1_epi32(1220), in19, _mm256_set1_epi32(-1645), r1024);
    w[7] = _mm256_add_epi32(AV1_MAC2_S12(in29, _mm256_set1_epi32(-44), in3, _mm256_set1_epi32(-601), r2048), in29);
    w[8] = _mm256_add_epi32(AV1_MAC2_S12(in29, _mm256_set1_epi32(601), in3, _mm256_set1_epi32(-44), r2048), in3);
    w[9] = AV1_MAC2_S11(in13, _mm256_set1_epi32(1645), in19, _mm256_set1_epi32(1220), r1024);
    w[10] = _mm256_add_epi32(AV1_MAC2_S12(in21, _mm256_set1_epi32(2106), in11, _mm256_set1_epi32(-583), r2048), in11);
    w[11] = _mm256_add_epi32(AV1_MAC2_S12(in5, _mm256_set1_epi32(-123), in27, _mm256_set1_epi32(995), r2048), in5);
    w[12] = _mm256_add_epi32(AV1_MAC2_S12(in25, _mm256_set1_epi32(1380), in7, _mm256_set1_epi32(-239), r2048), in7);
    w[13] = _mm256_add_epi32(AV1_MAC2_S12(in9, _mm256_set1_epi32(-393), in23, _mm256_set1_epi32(1751), r2048), in9);
    w[14] = _mm256_add_epi32(AV1_MAC2_S12(in17, _mm256_set1_epi32(2751), in15, _mm256_set1_epi32(-1061), r2048), in15);
    w[15] = _mm256_add_epi32(AV1_MAC2_S12(in1, _mm256_set1_epi32(-5), in31, _mm256_set1_epi32(201), r2048), in1);
    for (int p = 0; p < 4; p++) {
        int a = p * 4, b = a + 2;
        __m256i x0 = w[a], x1 = w[a + 1], y0 = w[b], y1 = w[b + 1];
        w[a] = AV1_CLIP_V8(_mm256_add_epi32(x0, x1), v_mn, v_mx); w[a + 1] = AV1_CLIP_V8(_mm256_sub_epi32(x0, x1), v_mn, v_mx);
        w[b] = AV1_CLIP_V8(_mm256_sub_epi32(y1, y0), v_mn, v_mx); w[b + 1] = AV1_CLIP_V8(_mm256_add_epi32(y1, y0), v_mn, v_mx);
    }
    __m256i n1 = _mm256_sub_epi32(AV1_MAC2_S12(w[14], c799, w[1], c79, r2048), w[1]);
    __m256i n14 = _mm256_add_epi32(AV1_MAC2_S12(w[14], cm79, w[1], c799, r2048), w[14]);
    __m256i n2 = _mm256_sub_epi32(AV1_MAC2_S12(w[13], c79, w[2], cm799, r2048), w[13]);
    __m256i n13 = _mm256_sub_epi32(AV1_MAC2_S12(w[13], c799, w[2], c79, r2048), w[2]);
    __m256i n5 = AV1_MAC2_S11(w[10], c1703, w[5], cm1138, r1024);
    __m256i n10 = AV1_MAC2_S11(w[10], c1138, w[5], c1703, r1024);
    __m256i n6 = AV1_MAC2_S11(w[9], cm1138, w[6], cm1703, r1024);
    __m256i n9 = AV1_MAC2_S11(w[9], c1703, w[6], cm1138, r1024);
    w[1] = n1; w[14] = n14; w[2] = n2; w[13] = n13;
    w[5] = n5; w[10] = n10; w[6] = n6; w[9] = n9;
    for (int q = 0; q < 4; q++) {
        int base = q * 4;
        for (int i = 0; i < 2; i++) {
            __m256i a = w[base + i], b = w[base + 3 - i];
            if (q & 1) {
                w[base + i] = AV1_CLIP_V8(_mm256_sub_epi32(b, a), v_mn, v_mx);
                w[base + 3 - i] = AV1_CLIP_V8(_mm256_add_epi32(b, a), v_mn, v_mx);
            } else {
                w[base + i] = AV1_CLIP_V8(_mm256_add_epi32(a, b), v_mn, v_mx);
                w[base + 3 - i] = AV1_CLIP_V8(_mm256_sub_epi32(a, b), v_mn, v_mx);
            }
        }
    }
    n2 = _mm256_sub_epi32(AV1_MAC2_S12(w[13], c1567, w[2], c312, r2048), w[2]);
    n13 = _mm256_add_epi32(AV1_MAC2_S12(w[13], cm312, w[2], c1567, r2048), w[13]);
    __m256i n3 = _mm256_sub_epi32(AV1_MAC2_S12(w[12], c1567, w[3], c312, r2048), w[3]);
    __m256i n12 = _mm256_add_epi32(AV1_MAC2_S12(w[12], cm312, w[3], c1567, r2048), w[12]);
    __m256i n4 = _mm256_sub_epi32(AV1_MAC2_S12(w[11], c312, w[4], cm1567, r2048), w[11]);
    __m256i n11 = _mm256_sub_epi32(AV1_MAC2_S12(w[11], c1567, w[4], c312, r2048), w[4]);
    n5 = _mm256_sub_epi32(AV1_MAC2_S12(w[10], c312, w[5], cm1567, r2048), w[10]);
    n10 = _mm256_sub_epi32(AV1_MAC2_S12(w[10], c1567, w[5], c312, r2048), w[5]);
    w[2] = n2; w[13] = n13; w[3] = n3; w[12] = n12;
    w[4] = n4; w[11] = n11; w[5] = n5; w[10] = n10;
    for (int i = 0; i < 4; i++) {
        __m256i a = w[i], b = w[7 - i], c0 = w[8 + i], c1 = w[15 - i];
        w[i] = AV1_CLIP_V8(_mm256_add_epi32(a, b), v_mn, v_mx); w[7 - i] = AV1_CLIP_V8(_mm256_sub_epi32(a, b), v_mn, v_mx);
        w[8 + i] = AV1_CLIP_V8(_mm256_sub_epi32(c1, c0), v_mn, v_mx); w[15 - i] = AV1_CLIP_V8(_mm256_add_epi32(c1, c0), v_mn, v_mx);
    }
    for (int i = 0; i < 4; i++) {
        int idx = 4 + i;
        __m256i a = w[idx], b = w[15 - idx];
        w[idx] = AV1_MUL181_S8(_mm256_sub_epi32(b, a), c181, r128);
        w[15 - idx] = AV1_MUL181_S8(_mm256_add_epi32(b, a), c181, r128);
    }
    KTV_AV1_ALIGN32 __m256i even[16];
    for (int k = 0; k < 16; k++) even[k] = c[2 * k];
    for (int k = 0; k < 16; k++) {
        c[k] = AV1_CLIP_V8(_mm256_add_epi32(even[k], w[15 - k]), v_mn, v_mx);
        c[31 - k] = AV1_CLIP_V8(_mm256_sub_epi32(even[k], w[15 - k]), v_mn, v_mx);
    }
}

KTV_TARGET_AVX2 static void adst4_v8(__m256i *c, int64_t out_off, int64_t os) {
    const __m256i r2048 = _mm256_set1_epi32(2048), c1321 = _mm256_set1_epi32(1321);
    const __m256i cm293 = _mm256_set1_epi32(-293), cm1614 = _mm256_set1_epi32(-1614), cm752 = _mm256_set1_epi32(-752);
    const __m256i c209 = _mm256_set1_epi32(209), r128 = _mm256_set1_epi32(128);
    __m256i in0 = c[0], in1 = c[1], in2 = c[2], in3 = c[3];
    __m256i s0 = _mm256_add_epi32(_mm256_mullo_epi32(c1321, in0), _mm256_mullo_epi32(cm293, in2));
    s0 = _mm256_add_epi32(s0, _mm256_add_epi32(_mm256_mullo_epi32(cm1614, in3), _mm256_mullo_epi32(cm752, in1)));
    c[out_off] = _mm256_add_epi32(_mm256_srai_epi32(_mm256_add_epi32(s0, r2048), 12), _mm256_add_epi32(_mm256_add_epi32(in2, in3), in1));
    __m256i s1 = _mm256_sub_epi32(_mm256_mullo_epi32(cm1614, in0), _mm256_mullo_epi32(c1321, in2));
    s1 = _mm256_add_epi32(s1, _mm256_sub_epi32(_mm256_mullo_epi32(cm752, in1), _mm256_mullo_epi32(cm293, in3)));
    c[out_off + os] = _mm256_add_epi32(_mm256_srai_epi32(_mm256_add_epi32(s1, r2048), 12), _mm256_add_epi32(_mm256_sub_epi32(in0, in3), in1));
    c[out_off + 2 * os] = _mm256_srai_epi32(_mm256_add_epi32(_mm256_mullo_epi32(c209, _mm256_add_epi32(_mm256_sub_epi32(in0, in2), in3)), r128), 8);
    __m256i s3 = _mm256_add_epi32(_mm256_mullo_epi32(cm293, in0), _mm256_mullo_epi32(cm1614, in2));
    s3 = _mm256_sub_epi32(s3, _mm256_add_epi32(_mm256_mullo_epi32(c1321, in3), _mm256_mullo_epi32(cm752, in1)));
    c[out_off + 3 * os] = _mm256_sub_epi32(_mm256_add_epi32(_mm256_srai_epi32(_mm256_add_epi32(s3, r2048), 12), _mm256_add_epi32(in0, in2)), in1);
}

KTV_TARGET_AVX2 static void adst8_v8(__m256i *c, __m256i v_mn, __m256i v_mx, int64_t out_off, int64_t os) {
    const __m256i r1024 = _mm256_set1_epi32(1024), r2048 = _mm256_set1_epi32(2048);
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128), zero = _mm256_setzero_si256();
    const __m256i c1567 = _mm256_set1_epi32(1567), cm312 = _mm256_set1_epi32(-312), cm1567 = _mm256_set1_epi32(-1567);
    __m256i in0 = c[0], in1 = c[1], in2 = c[2], in3 = c[3], in4 = c[4], in5 = c[5], in6 = c[6], in7 = c[7];
    __m256i t0a = _mm256_add_epi32(AV1_MAC2_S12(in7, _mm256_set1_epi32(-20), in0, _mm256_set1_epi32(401), r2048), in7);
    __m256i t1a = _mm256_sub_epi32(AV1_MAC2_S12(in7, _mm256_set1_epi32(401), in0, _mm256_set1_epi32(20), r2048), in0);
    __m256i t2a = _mm256_add_epi32(AV1_MAC2_S12(in5, _mm256_set1_epi32(-484), in2, _mm256_set1_epi32(1931), r2048), in5);
    __m256i t3a = _mm256_sub_epi32(AV1_MAC2_S12(in5, _mm256_set1_epi32(1931), in2, _mm256_set1_epi32(484), r2048), in2);
    __m256i t4a = AV1_MAC2_S11(in3, _mm256_set1_epi32(1299), in4, _mm256_set1_epi32(1583), r1024);
    __m256i t5a = AV1_MAC2_S11(in3, _mm256_set1_epi32(1583), in4, _mm256_set1_epi32(-1299), r1024);
    __m256i t6a = _mm256_add_epi32(AV1_MAC2_S12(in1, _mm256_set1_epi32(1189), in6, _mm256_set1_epi32(-176), r2048), in6);
    __m256i t7a = _mm256_add_epi32(AV1_MAC2_S12(in1, _mm256_set1_epi32(-176), in6, _mm256_set1_epi32(-1189), r2048), in1);
    __m256i t0 = AV1_CLIP_V8(_mm256_add_epi32(t0a, t4a), v_mn, v_mx), t1 = AV1_CLIP_V8(_mm256_add_epi32(t1a, t5a), v_mn, v_mx);
    __m256i t2 = AV1_CLIP_V8(_mm256_add_epi32(t2a, t6a), v_mn, v_mx), t3 = AV1_CLIP_V8(_mm256_add_epi32(t3a, t7a), v_mn, v_mx);
    __m256i t4 = AV1_CLIP_V8(_mm256_sub_epi32(t0a, t4a), v_mn, v_mx), t5 = AV1_CLIP_V8(_mm256_sub_epi32(t1a, t5a), v_mn, v_mx);
    __m256i t6 = AV1_CLIP_V8(_mm256_sub_epi32(t2a, t6a), v_mn, v_mx), t7 = AV1_CLIP_V8(_mm256_sub_epi32(t3a, t7a), v_mn, v_mx);
    t4a = _mm256_add_epi32(AV1_MAC2_S12(t4, cm312, t5, c1567, r2048), t4);
    t5a = _mm256_sub_epi32(AV1_MAC2_S12(t4, c1567, t5, _mm256_set1_epi32(312), r2048), t5);
    t6a = _mm256_add_epi32(AV1_MAC2_S12(t7, cm312, t6, cm1567, r2048), t7);
    t7a = _mm256_add_epi32(AV1_MAC2_S12(t7, c1567, t6, cm312, r2048), t6);
    c[out_off] = AV1_CLIP_V8(_mm256_add_epi32(t0, t2), v_mn, v_mx);
    c[out_off + 7 * os] = _mm256_sub_epi32(zero, AV1_CLIP_V8(_mm256_add_epi32(t1, t3), v_mn, v_mx));
    t2 = AV1_CLIP_V8(_mm256_sub_epi32(t0, t2), v_mn, v_mx); t3 = AV1_CLIP_V8(_mm256_sub_epi32(t1, t3), v_mn, v_mx);
    c[out_off + os] = _mm256_sub_epi32(zero, AV1_CLIP_V8(_mm256_add_epi32(t4a, t6a), v_mn, v_mx));
    c[out_off + 6 * os] = AV1_CLIP_V8(_mm256_add_epi32(t5a, t7a), v_mn, v_mx);
    __m256i t6o = AV1_CLIP_V8(_mm256_sub_epi32(t4a, t6a), v_mn, v_mx), t7o = AV1_CLIP_V8(_mm256_sub_epi32(t5a, t7a), v_mn, v_mx);
    c[out_off + 3 * os] = _mm256_sub_epi32(zero, AV1_MUL181_S8(_mm256_add_epi32(t2, t3), c181, r128));
    c[out_off + 4 * os] = AV1_MUL181_S8(_mm256_sub_epi32(t2, t3), c181, r128);
    c[out_off + 2 * os] = AV1_MUL181_S8(_mm256_add_epi32(t6o, t7o), c181, r128);
    c[out_off + 5 * os] = _mm256_sub_epi32(zero, AV1_MUL181_S8(_mm256_sub_epi32(t6o, t7o), c181, r128));
}

KTV_TARGET_AVX2 static void adst16_v8(__m256i *c, __m256i v_mn, __m256i v_mx, int64_t out_off, int64_t os) {
    const __m256i r1024 = _mm256_set1_epi32(1024), r2048 = _mm256_set1_epi32(2048);
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128), zero = _mm256_setzero_si256();
    const __m256i c799 = _mm256_set1_epi32(799), c79 = _mm256_set1_epi32(79), cm79 = _mm256_set1_epi32(-79), cm799 = _mm256_set1_epi32(-799);
    const __m256i c2276 = _mm256_set1_epi32(2276), cm2276 = _mm256_set1_epi32(-2276), c690 = _mm256_set1_epi32(690), cm690 = _mm256_set1_epi32(-690);
    const __m256i c1567 = _mm256_set1_epi32(1567), c312 = _mm256_set1_epi32(312), cm312 = _mm256_set1_epi32(-312), cm1567 = _mm256_set1_epi32(-1567);
    KTV_AV1_ALIGN32 __m256i w[16];
    w[0] = _mm256_add_epi32(AV1_MAC2_S12(c[15], _mm256_set1_epi32(-5), c[0], _mm256_set1_epi32(201), r2048), c[15]);
    w[1] = _mm256_sub_epi32(AV1_MAC2_S12(c[15], _mm256_set1_epi32(201), c[0], _mm256_set1_epi32(5), r2048), c[0]);
    w[2] = _mm256_add_epi32(AV1_MAC2_S12(c[13], _mm256_set1_epi32(-123), c[2], _mm256_set1_epi32(995), r2048), c[13]);
    w[3] = _mm256_sub_epi32(AV1_MAC2_S12(c[13], _mm256_set1_epi32(995), c[2], _mm256_set1_epi32(123), r2048), c[2]);
    w[4] = _mm256_add_epi32(AV1_MAC2_S12(c[11], _mm256_set1_epi32(-393), c[4], _mm256_set1_epi32(1751), r2048), c[11]);
    w[5] = _mm256_sub_epi32(AV1_MAC2_S12(c[11], _mm256_set1_epi32(1751), c[4], _mm256_set1_epi32(393), r2048), c[4]);
    w[6] = AV1_MAC2_S11(c[9], _mm256_set1_epi32(1645), c[6], _mm256_set1_epi32(1220), r1024);
    w[7] = AV1_MAC2_S11(c[9], _mm256_set1_epi32(1220), c[6], _mm256_set1_epi32(-1645), r1024);
    w[8] = _mm256_add_epi32(AV1_MAC2_S12(c[7], _mm256_set1_epi32(2751), c[8], _mm256_set1_epi32(-1061), r2048), c[8]);
    w[9] = _mm256_add_epi32(AV1_MAC2_S12(c[7], _mm256_set1_epi32(-1061), c[8], _mm256_set1_epi32(-2751), r2048), c[7]);
    w[10] = _mm256_add_epi32(AV1_MAC2_S12(c[5], _mm256_set1_epi32(2106), c[10], _mm256_set1_epi32(-583), r2048), c[10]);
    w[11] = _mm256_add_epi32(AV1_MAC2_S12(c[5], _mm256_set1_epi32(-583), c[10], _mm256_set1_epi32(-2106), r2048), c[5]);
    w[12] = _mm256_add_epi32(AV1_MAC2_S12(c[3], _mm256_set1_epi32(1380), c[12], _mm256_set1_epi32(-239), r2048), c[12]);
    w[13] = _mm256_add_epi32(AV1_MAC2_S12(c[3], _mm256_set1_epi32(-239), c[12], _mm256_set1_epi32(-1380), r2048), c[3]);
    w[14] = _mm256_add_epi32(AV1_MAC2_S12(c[1], _mm256_set1_epi32(601), c[14], _mm256_set1_epi32(-44), r2048), c[14]);
    w[15] = _mm256_add_epi32(AV1_MAC2_S12(c[1], _mm256_set1_epi32(-44), c[14], _mm256_set1_epi32(-601), r2048), c[1]);
    for (int k = 0; k < 8; k++) {
        __m256i a = w[k], b = w[8 + k];
        w[k] = AV1_CLIP_V8(_mm256_add_epi32(a, b), v_mn, v_mx); w[8 + k] = AV1_CLIP_V8(_mm256_sub_epi32(a, b), v_mn, v_mx);
    }
    __m256i t8 = _mm256_add_epi32(AV1_MAC2_S12(w[8], cm79, w[9], c799, r2048), w[8]);
    __m256i t9 = _mm256_sub_epi32(AV1_MAC2_S12(w[8], c799, w[9], c79, r2048), w[9]);
    __m256i t10 = _mm256_add_epi32(AV1_MAC2_S12(w[10], c2276, w[11], cm690, r2048), w[11]);
    __m256i t11 = _mm256_add_epi32(AV1_MAC2_S12(w[10], cm690, w[11], cm2276, r2048), w[10]);
    __m256i t12 = _mm256_add_epi32(AV1_MAC2_S12(w[13], cm79, w[12], cm799, r2048), w[13]);
    __m256i t13 = _mm256_add_epi32(AV1_MAC2_S12(w[13], c799, w[12], cm79, r2048), w[12]);
    __m256i t14 = _mm256_sub_epi32(AV1_MAC2_S12(w[15], c2276, w[14], c690, r2048), w[14]);
    __m256i t15 = _mm256_add_epi32(AV1_MAC2_S12(w[15], cm690, w[14], c2276, r2048), w[15]);
    w[8] = t8; w[9] = t9; w[10] = t10; w[11] = t11; w[12] = t12; w[13] = t13; w[14] = t14; w[15] = t15;
    for (int k = 0; k < 4; k++) {
        __m256i a = w[k], b = w[4 + k], c0 = w[8 + k], c1 = w[12 + k];
        w[k] = AV1_CLIP_V8(_mm256_add_epi32(a, b), v_mn, v_mx); w[4 + k] = AV1_CLIP_V8(_mm256_sub_epi32(a, b), v_mn, v_mx);
        w[8 + k] = AV1_CLIP_V8(_mm256_add_epi32(c0, c1), v_mn, v_mx); w[12 + k] = AV1_CLIP_V8(_mm256_sub_epi32(c0, c1), v_mn, v_mx);
    }
    __m256i u4 = _mm256_add_epi32(AV1_MAC2_S12(w[4], cm312, w[5], c1567, r2048), w[4]);
    __m256i u5 = _mm256_sub_epi32(AV1_MAC2_S12(w[4], c1567, w[5], c312, r2048), w[5]);
    __m256i u6 = _mm256_add_epi32(AV1_MAC2_S12(w[7], cm312, w[6], cm1567, r2048), w[7]);
    __m256i u7 = _mm256_add_epi32(AV1_MAC2_S12(w[7], c1567, w[6], cm312, r2048), w[6]);
    __m256i u12 = _mm256_add_epi32(AV1_MAC2_S12(w[12], cm312, w[13], c1567, r2048), w[12]);
    __m256i u13 = _mm256_sub_epi32(AV1_MAC2_S12(w[12], c1567, w[13], c312, r2048), w[13]);
    __m256i u14 = _mm256_add_epi32(AV1_MAC2_S12(w[15], cm312, w[14], cm1567, r2048), w[15]);
    __m256i u15 = _mm256_add_epi32(AV1_MAC2_S12(w[15], c1567, w[14], cm312, r2048), w[14]);
    c[out_off] = AV1_CLIP_V8(_mm256_add_epi32(w[0], w[2]), v_mn, v_mx);
    c[out_off + 15 * os] = _mm256_sub_epi32(zero, AV1_CLIP_V8(_mm256_add_epi32(w[1], w[3]), v_mn, v_mx));
    __m256i t2a = AV1_CLIP_V8(_mm256_sub_epi32(w[0], w[2]), v_mn, v_mx), t3a = AV1_CLIP_V8(_mm256_sub_epi32(w[1], w[3]), v_mn, v_mx);
    c[out_off + 3 * os] = _mm256_sub_epi32(zero, AV1_CLIP_V8(_mm256_add_epi32(u4, u6), v_mn, v_mx));
    c[out_off + 12 * os] = AV1_CLIP_V8(_mm256_add_epi32(u5, u7), v_mn, v_mx);
    __m256i t6 = AV1_CLIP_V8(_mm256_sub_epi32(u4, u6), v_mn, v_mx), t7 = AV1_CLIP_V8(_mm256_sub_epi32(u5, u7), v_mn, v_mx);
    c[out_off + os] = _mm256_sub_epi32(zero, AV1_CLIP_V8(_mm256_add_epi32(w[8], w[10]), v_mn, v_mx));
    c[out_off + 14 * os] = AV1_CLIP_V8(_mm256_add_epi32(w[9], w[11]), v_mn, v_mx);
    __m256i t10o = AV1_CLIP_V8(_mm256_sub_epi32(w[8], w[10]), v_mn, v_mx), t11o = AV1_CLIP_V8(_mm256_sub_epi32(w[9], w[11]), v_mn, v_mx);
    c[out_off + 2 * os] = AV1_CLIP_V8(_mm256_add_epi32(u12, u14), v_mn, v_mx);
    c[out_off + 13 * os] = _mm256_sub_epi32(zero, AV1_CLIP_V8(_mm256_add_epi32(u13, u15), v_mn, v_mx));
    __m256i t14a = AV1_CLIP_V8(_mm256_sub_epi32(u12, u14), v_mn, v_mx), t15a = AV1_CLIP_V8(_mm256_sub_epi32(u13, u15), v_mn, v_mx);
    c[out_off + 7 * os] = _mm256_sub_epi32(zero, AV1_MUL181_S8(_mm256_add_epi32(t2a, t3a), c181, r128));
    c[out_off + 8 * os] = AV1_MUL181_S8(_mm256_sub_epi32(t2a, t3a), c181, r128);
    c[out_off + 4 * os] = AV1_MUL181_S8(_mm256_add_epi32(t6, t7), c181, r128);
    c[out_off + 11 * os] = _mm256_sub_epi32(zero, AV1_MUL181_S8(_mm256_sub_epi32(t6, t7), c181, r128));
    c[out_off + 6 * os] = AV1_MUL181_S8(_mm256_add_epi32(t10o, t11o), c181, r128);
    c[out_off + 9 * os] = _mm256_sub_epi32(zero, AV1_MUL181_S8(_mm256_sub_epi32(t10o, t11o), c181, r128));
    c[out_off + 5 * os] = _mm256_sub_epi32(zero, AV1_MUL181_S8(_mm256_add_epi32(t14a, t15a), c181, r128));
    c[out_off + 10 * os] = AV1_MUL181_S8(_mm256_sub_epi32(t14a, t15a), c181, r128);
}

KTV_TARGET_AVX2 static void apply_1d_tx_v8(__m256i *v, int32_t lsz, int32_t t1d, __m256i v_mn, __m256i v_mx) {
    if (t1d == 0) {
        if (lsz == 0) dct4_v8(v, 1, v_mn, v_mx);
        else if (lsz == 1) dct8_v8(v, 1, v_mn, v_mx);
        else if (lsz == 2) dct16_v8(v, 1, v_mn, v_mx);
        else if (lsz == 3) dct32_v8(v, v_mn, v_mx);
        else dct64_v8(v, v_mn, v_mx);
    } else if (t1d == 1 || t1d == 2) {
        int64_t n = (int64_t)4 << lsz;
        int64_t out_off = (t1d == 2) ? (n - 1) : 0;
        int64_t os = (t1d == 2) ? -1 : 1;
        if (lsz == 0) adst4_v8(v, out_off, os);
        else if (lsz == 1) adst8_v8(v, v_mn, v_mx, out_off, os);
        else adst16_v8(v, v_mn, v_mx, out_off, os);
    } else {
        int64_t n = (int64_t)4 << lsz;
        if (lsz == 0) {
            const __m256i c1697 = _mm256_set1_epi32(1697), r2048 = _mm256_set1_epi32(2048);
            for (int64_t i = 0; i < n; i++) {
                v[i] = _mm256_add_epi32(v[i], _mm256_srai_epi32(_mm256_add_epi32(_mm256_mullo_epi32(v[i], c1697), r2048), 12));
            }
        } else if (lsz == 1) {
            for (int64_t i = 0; i < n; i++) v[i] = _mm256_slli_epi32(v[i], 1);
        } else if (lsz == 2) {
            const __m256i c1697 = _mm256_set1_epi32(1697), r1024 = _mm256_set1_epi32(1024);
            for (int64_t i = 0; i < n; i++) {
                __m256i t = _mm256_slli_epi32(v[i], 1);
                v[i] = _mm256_add_epi32(t, _mm256_srai_epi32(_mm256_add_epi32(_mm256_mullo_epi32(v[i], c1697), r1024), 11));
            }
        } else {
            for (int64_t i = 0; i < n; i++) v[i] = _mm256_slli_epi32(v[i], 2);
        }
    }
}

KTV_TARGET_AVX2 static inline void av1_transpose8x8_store_i32(__m256i *v, int32_t *dst, int64_t dst_stride) {
    __m256i t0 = _mm256_unpacklo_epi32(v[0], v[1]);
    __m256i t1 = _mm256_unpackhi_epi32(v[0], v[1]);
    __m256i t2 = _mm256_unpacklo_epi32(v[2], v[3]);
    __m256i t3 = _mm256_unpackhi_epi32(v[2], v[3]);
    __m256i t4 = _mm256_unpacklo_epi32(v[4], v[5]);
    __m256i t5 = _mm256_unpackhi_epi32(v[4], v[5]);
    __m256i t6 = _mm256_unpacklo_epi32(v[6], v[7]);
    __m256i t7 = _mm256_unpackhi_epi32(v[6], v[7]);
    __m256i q0 = _mm256_unpacklo_epi64(t0, t2);
    __m256i q1 = _mm256_unpackhi_epi64(t0, t2);
    __m256i q2 = _mm256_unpacklo_epi64(t1, t3);
    __m256i q3 = _mm256_unpackhi_epi64(t1, t3);
    __m256i q4 = _mm256_unpacklo_epi64(t4, t6);
    __m256i q5 = _mm256_unpackhi_epi64(t4, t6);
    __m256i q6 = _mm256_unpacklo_epi64(t5, t7);
    __m256i q7 = _mm256_unpackhi_epi64(t5, t7);
    _mm256_storeu_si256((__m256i *)(dst + 0 * dst_stride), _mm256_permute2x128_si256(q0, q4, 0x20));
    _mm256_storeu_si256((__m256i *)(dst + 1 * dst_stride), _mm256_permute2x128_si256(q1, q5, 0x20));
    _mm256_storeu_si256((__m256i *)(dst + 2 * dst_stride), _mm256_permute2x128_si256(q2, q6, 0x20));
    _mm256_storeu_si256((__m256i *)(dst + 3 * dst_stride), _mm256_permute2x128_si256(q3, q7, 0x20));
    _mm256_storeu_si256((__m256i *)(dst + 4 * dst_stride), _mm256_permute2x128_si256(q0, q4, 0x31));
    _mm256_storeu_si256((__m256i *)(dst + 5 * dst_stride), _mm256_permute2x128_si256(q1, q5, 0x31));
    _mm256_storeu_si256((__m256i *)(dst + 6 * dst_stride), _mm256_permute2x128_si256(q2, q6, 0x31));
    _mm256_storeu_si256((__m256i *)(dst + 7 * dst_stride), _mm256_permute2x128_si256(q3, q7, 0x31));
}

KTV_TARGET_AVX2 static inline void av1_transpose4x4_store_i32(const __m256i *v, int32_t *dst, int64_t dst_stride, int32_t do_hi) {
    __m256i t0 = _mm256_unpacklo_epi32(v[0], v[1]);
    __m256i t1 = _mm256_unpackhi_epi32(v[0], v[1]);
    __m256i t2 = _mm256_unpacklo_epi32(v[2], v[3]);
    __m256i t3 = _mm256_unpackhi_epi32(v[2], v[3]);
    __m256i r0 = _mm256_unpacklo_epi64(t0, t2);
    __m256i r1 = _mm256_unpackhi_epi64(t0, t2);
    __m256i r2 = _mm256_unpacklo_epi64(t1, t3);
    __m256i r3 = _mm256_unpackhi_epi64(t1, t3);
    _mm_storeu_si128((__m128i *)(dst + 0 * dst_stride), _mm256_castsi256_si128(r0));
    _mm_storeu_si128((__m128i *)(dst + 1 * dst_stride), _mm256_castsi256_si128(r1));
    _mm_storeu_si128((__m128i *)(dst + 2 * dst_stride), _mm256_castsi256_si128(r2));
    _mm_storeu_si128((__m128i *)(dst + 3 * dst_stride), _mm256_castsi256_si128(r3));
    if (do_hi) {
        int32_t *dhi = dst + 4 * dst_stride;
        _mm_storeu_si128((__m128i *)(dhi + 0 * dst_stride), _mm256_extracti128_si256(r0, 1));
        _mm_storeu_si128((__m128i *)(dhi + 1 * dst_stride), _mm256_extracti128_si256(r1, 1));
        _mm_storeu_si128((__m128i *)(dhi + 2 * dst_stride), _mm256_extracti128_si256(r2, 1));
        _mm_storeu_si128((__m128i *)(dhi + 3 * dst_stride), _mm256_extracti128_si256(r3, 1));
    }
}

KTV_TARGET_AVX2 static void inv_txfm_2d_row_avx2(
    int32_t *coeff, int32_t *tmp, int64_t w, int64_t h, int32_t lw,
    int32_t r1d, int32_t shift, int32_t rect2, int64_t lcol,
    int32_t row_mn, int32_t row_mx, int32_t col_mn, int32_t col_mx) {
    const __m256i v_rmn = _mm256_set1_epi32(row_mn), v_rmx = _mm256_set1_epi32(row_mx);
    const __m256i v_cmn = _mm256_set1_epi32(col_mn), v_cmx = _mm256_set1_epi32(col_mx);
    const __m256i c181 = _mm256_set1_epi32(181), r128 = _mm256_set1_epi32(128);
    const __m256i v_rnd = _mm256_set1_epi32((1 << shift) >> 1);
    const __m128i v_sh = _mm_cvtsi32_si128(shift);
    int64_t sw = (w < 32) ? w : 32;
    int64_t sh = (h < 32) ? h : 32;
    int64_t row_step = (sh == 4) ? 4 : 8;
    int64_t y0 = 0;
    for (; y0 <= lcol; y0 += row_step) {
        KTV_AV1_ALIGN32 __m256i v[64];
        if (sh == 4) {
            for (int64_t x = 0; x < sw; x++) v[x] = _mm256_castsi128_si256(_mm_loadu_si128((const __m128i *)(coeff + x * sh)));
        } else {
            for (int64_t x = 0; x < sw; x++) v[x] = _mm256_loadu_si256((const __m256i *)(coeff + x * sh + y0));
        }
        if (rect2) {
            for (int64_t x = 0; x < sw; x++) v[x] = AV1_MUL181_S8(v[x], c181, r128);
        }
        apply_1d_tx_v8(v, lw, r1d, v_rmn, v_rmx);
        for (int64_t x = 0; x < w; x++) {
            v[x] = AV1_CLIP_V8(_mm256_sra_epi32(_mm256_add_epi32(v[x], v_rnd), v_sh), v_cmn, v_cmx);
        }
        if (w >= 8 && sh >= 8) {
            for (int64_t x0 = 0; x0 < w; x0 += 8) av1_transpose8x8_store_i32(v + x0, tmp + y0 * w + x0, w);
        } else {
            for (int64_t x0 = 0; x0 < w; x0 += 4) av1_transpose4x4_store_i32(v + x0, tmp + y0 * w + x0, w, sh >= 8);
        }
    }
    if (y0 < sh) memset(tmp + y0 * w, 0, (size_t)((sh - y0) * w) * sizeof(int32_t));
    memset(coeff, 0, (size_t)(sw * sh) * sizeof(int32_t));
}

KTV_TARGET_AVX2 static void inv_txfm_2d_add_u8_avx2(
    uint8_t *dst, int64_t stride, int32_t *coeff, int32_t *tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol) {
    inv_txfm_2d_row_avx2(coeff, tmp, w, h, lw, r1d, shift, rect2, lcol, -32768, 32767, -32768, 32767);
    const __m256i v_lim = _mm256_set1_epi32(32767), v_nlim = _mm256_set1_epi32(-32768);
    const __m256i eight = _mm256_set1_epi32(8);
    const __m128i eight128 = _mm_set1_epi32(8);
    int64_t sh = (h < 32) ? h : 32;
    if (w == 4) {
        KTV_AV1_ALIGN32 __m256i v[32];
        for (int64_t y = 0; y < sh; y++) v[y] = _mm256_castsi128_si256(_mm_loadu_si128((const __m128i *)(tmp + y * 4)));
        apply_1d_tx_v8(v, lh, c1d, v_nlim, v_lim);
        for (int64_t y = 0; y < h; y++) {
            uint8_t *d = dst + y * stride;
            int32_t raw = 0;
            memcpy(&raw, d, 4);
            __m128i pv = _mm_cvtepu8_epi32(_mm_cvtsi32_si128(raw));
            __m128i tv = _mm_srai_epi32(_mm_add_epi32(_mm256_castsi256_si128(v[y]), eight128), 4);
            __m128i sum = _mm_add_epi32(pv, tv);
            __m128i p16 = _mm_packs_epi32(sum, sum);
            __m128i p8 = _mm_packus_epi16(p16, p16);
            raw = _mm_cvtsi128_si32(p8);
            memcpy(d, &raw, 4);
        }
        return;
    }
    for (int64_t x0 = 0; x0 < w; x0 += 8) {
        KTV_AV1_ALIGN32 __m256i v[64];
        for (int64_t y = 0; y < sh; y++) v[y] = _mm256_loadu_si256((const __m256i *)(tmp + y * w + x0));
        apply_1d_tx_v8(v, lh, c1d, v_nlim, v_lim);
        for (int64_t y = 0; y < h; y++) {
            uint8_t *d = dst + y * stride + x0;
            __m256i tv = _mm256_srai_epi32(_mm256_add_epi32(v[y], eight), 4);
            __m256i pv = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)d));
            __m256i sum = _mm256_add_epi32(pv, tv);
            __m128i p16 = _mm_packs_epi32(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1));
            _mm_storel_epi64((__m128i *)d, _mm_packus_epi16(p16, p16));
        }
    }
}

KTV_TARGET_AVX2 static void inv_txfm_2d_add_u16_avx2(
    uint16_t *dst, int64_t stride, int32_t *coeff, int32_t *tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol, int32_t rlim, int32_t clim, int32_t max_px) {
    inv_txfm_2d_row_avx2(coeff, tmp, w, h, lw, r1d, shift, rect2, lcol, -rlim - 1, rlim, -clim - 1, clim);
    const __m256i v_cmn = _mm256_set1_epi32(-clim - 1), v_cmx = _mm256_set1_epi32(clim);
    const __m256i eight = _mm256_set1_epi32(8), vmax = _mm256_set1_epi32(max_px), vzero = _mm256_setzero_si256();
    const __m128i eight128 = _mm_set1_epi32(8), vmax128 = _mm_set1_epi32(max_px), vzero128 = _mm_setzero_si128();
    int64_t sh = (h < 32) ? h : 32;
    if (w == 4) {
        KTV_AV1_ALIGN32 __m256i v[32];
        for (int64_t y = 0; y < sh; y++) v[y] = _mm256_castsi128_si256(_mm_loadu_si128((const __m128i *)(tmp + y * 4)));
        apply_1d_tx_v8(v, lh, c1d, v_cmn, v_cmx);
        for (int64_t y = 0; y < h; y++) {
            uint16_t *d = dst + y * stride;
            __m128i pv = _mm_cvtepu16_epi32(_mm_loadl_epi64((const __m128i *)d));
            __m128i tv = _mm_srai_epi32(_mm_add_epi32(_mm256_castsi256_si128(v[y]), eight128), 4);
            __m128i sum = _mm_min_epi32(_mm_max_epi32(_mm_add_epi32(pv, tv), vzero128), vmax128);
            _mm_storel_epi64((__m128i *)d, _mm_packus_epi32(sum, sum));
        }
        return;
    }
    for (int64_t x0 = 0; x0 < w; x0 += 8) {
        KTV_AV1_ALIGN32 __m256i v[64];
        for (int64_t y = 0; y < sh; y++) v[y] = _mm256_loadu_si256((const __m256i *)(tmp + y * w + x0));
        apply_1d_tx_v8(v, lh, c1d, v_cmn, v_cmx);
        for (int64_t y = 0; y < h; y++) {
            uint16_t *d = dst + y * stride + x0;
            __m256i tv = _mm256_srai_epi32(_mm256_add_epi32(v[y], eight), 4);
            __m256i pv = _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)d));
            __m256i sum = _mm256_min_epi32(_mm256_max_epi32(_mm256_add_epi32(pv, tv), vzero), vmax);
            _mm_storeu_si128((__m128i *)d, _mm_packus_epi32(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1)));
        }
    }
}
#endif

static void inv_txfm_2d_core_c(
    int32_t *coeff, int32_t *tmp, int64_t w, int64_t h, int32_t lw, int32_t lh,
    int32_t r1d, int32_t c1d, int32_t shift, int32_t rect2, int64_t lcol,
    int32_t row_mn, int32_t row_mx, int32_t col_mn, int32_t col_mx) {
    int64_t sw = (w < 32) ? w : 32;
    int64_t sh = (h < 32) ? h : 32;
    for (int64_t y = 0; y <= lcol; y++) {
        int64_t base = y * w;
        for (int64_t x = 0; x < sw; x++) {
            int32_t v = coeff[y + x * sh];
            tmp[base + x] = rect2 ? ((v * 181 + 128) >> 8) : v;
        }
        for (int64_t x = sw; x < w; x++) tmp[base + x] = 0;
        apply_1d_tx(tmp, base, 1, lw, r1d, row_mn, row_mx);
    }
    if (lcol + 1 < sh) memset(tmp + (lcol + 1) * w, 0, (size_t)((sh - lcol - 1) * w) * sizeof(int32_t));
    memset(coeff, 0, (size_t)(sw * sh) * sizeof(int32_t));
    int32_t rnd = (1 << shift) >> 1;
    for (int64_t i = 0; i < w * sh; i++) tmp[i] = av1_iclip((tmp[i] + rnd) >> shift, col_mn, col_mx);
    if (sh < h) memset(tmp + w * sh, 0, (size_t)(w * (h - sh)) * sizeof(int32_t));
    for (int64_t x = 0; x < w; x++) apply_1d_tx(tmp, x, w, lh, c1d, col_mn, col_mx);
}

void ktv_av1_inv_txfm_add_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol) {
    if (!dst.data || !coeff.data || !tmp.data || w <= 0 || h <= 0 || w > 64 || h > 64) return;
    if (lw < 0 || lw > 4 || lh < 0 || lh > 4 || ((int64_t)4 << lw) != w || ((int64_t)4 << lh) != h) return;
    if (r1d < 0 || r1d > 3 || c1d < 0 || c1d > 3 || shift < 0 || shift > 16) return;
    if ((w == 64 || h == 64) && (r1d != 0 || c1d != 0)) return;
    int64_t sw = (w < 32) ? w : 32, sh = (h < 32) ? h : 32;
    int64_t cn = 0, tn = 0;
    if (lcol < 0 || lcol >= sh) return;
    if (!ktv_mul_i64_ok(sw, sh, &cn) || !ktv_mul_i64_ok(w, h, &tn)) return;
    if (cn > coeff.len || tn > tmp.len || !ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
#if KTV_X86 && !(defined(__GNUC__) && !defined(__clang__) && !defined(__AVX__) && defined(_WIN32))
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        inv_txfm_2d_add_u8_avx2(dst.data + dst_off, stride, coeff.data, tmp.data, w, h, lw, lh, r1d, c1d, shift, rect2, lcol);
        return;
    }
#endif
    inv_txfm_2d_core_c(coeff.data, tmp.data, w, h, lw, lh, r1d, c1d, shift, rect2, lcol, -32768, 32767, -32768, 32767);
    for (int64_t y = 0; y < h; y++) {
        uint8_t *d = dst.data + dst_off + y * stride;
        const int32_t *t = tmp.data + y * w;
        for (int64_t x = 0; x < w; x++) d[x] = av1_clamp_u8((int32_t)d[x] + ((t[x] + 8) >> 4));
    }
}

void ktv_av1_inv_txfm_add_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol, int32_t bd) {
    if (!dst.data || !coeff.data || !tmp.data || w <= 0 || h <= 0 || w > 64 || h > 64 || bd < 1 || bd > 16) return;
    if (lw < 0 || lw > 4 || lh < 0 || lh > 4 || ((int64_t)4 << lw) != w || ((int64_t)4 << lh) != h) return;
    if (r1d < 0 || r1d > 3 || c1d < 0 || c1d > 3 || shift < 0 || shift > 16) return;
    if ((w == 64 || h == 64) && (r1d != 0 || c1d != 0)) return;
    int64_t sw = (w < 32) ? w : 32, sh = (h < 32) ? h : 32;
    int64_t cn = 0, tn = 0;
    if (lcol < 0 || lcol >= sh) return;
    if (!ktv_mul_i64_ok(sw, sh, &cn) || !ktv_mul_i64_ok(w, h, &tn)) return;
    if (cn > coeff.len || tn > tmp.len || !ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    int32_t rlim = (1 << (bd + 7)) - 1;
    int32_t clim = (1 << av1_imax(15, bd + 5)) - 1;
    int32_t max_px = (1 << bd) - 1;
#if KTV_X86 && !(defined(__GNUC__) && !defined(__clang__) && !defined(__AVX__) && defined(_WIN32))
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        inv_txfm_2d_add_u16_avx2(dst.data + dst_off, stride, coeff.data, tmp.data, w, h, lw, lh, r1d, c1d, shift, rect2, lcol, rlim, clim, max_px);
        return;
    }
#endif
    inv_txfm_2d_core_c(coeff.data, tmp.data, w, h, lw, lh, r1d, c1d, shift, rect2, lcol, -rlim - 1, rlim, -clim - 1, clim);
    for (int64_t y = 0; y < h; y++) {
        uint16_t *d = dst.data + dst_off + y * stride;
        const int32_t *t = tmp.data + y * w;
        for (int64_t x = 0; x < w; x++) d[x] = (uint16_t)av1_iclip((int32_t)d[x] + ((t[x] + 8) >> 4), 0, max_px);
    }
}

static inline int32_t av1_dc_only_val(int32_t *coeff, int32_t shift, int32_t rect2) {
    int32_t dc = coeff[0];
    coeff[0] = 0;
    if (rect2) dc = (dc * 181 + 128) >> 8;
    dc = (dc * 181 + 128) >> 8;
    int32_t rnd = (1 << shift) >> 1;
    dc = (dc + rnd) >> shift;
    return (dc * 181 + 128 + 2048) >> 12;
}

#if KTV_X86
KTV_TARGET_AVX2 static void dc_add_u8_avx2(uint8_t *dst, int64_t stride, int64_t w, int64_t h, int32_t res) {
    if (res == 0) return;
    if (res > 0) {
        uint8_t d = (uint8_t)(res > 255 ? 255 : res);
        const __m256i vd = _mm256_set1_epi8((char)d);
        const __m128i vd128 = _mm256_castsi256_si128(vd);
        for (int64_t y = 0; y < h; y++) {
            uint8_t *r = dst + y * stride;
            if (w == 4) {
                uint32_t u;
                memcpy(&u, r, 4);
                u = (uint32_t)_mm_cvtsi128_si32(_mm_adds_epu8(_mm_cvtsi32_si128((int32_t)u), vd128));
                memcpy(r, &u, 4);
            } else if (w == 8) {
                __m128i v = _mm_adds_epu8(_mm_loadl_epi64((const __m128i *)r), vd128);
                _mm_storel_epi64((__m128i *)r, v);
            } else if (w == 16) {
                __m128i v = _mm_adds_epu8(_mm_loadu_si128((const __m128i *)r), vd128);
                _mm_storeu_si128((__m128i *)r, v);
            } else {
                for (int64_t x = 0; x + 32 <= w; x += 32) {
                    __m256i v = _mm256_adds_epu8(_mm256_loadu_si256((const __m256i *)(r + x)), vd);
                    _mm256_storeu_si256((__m256i *)(r + x), v);
                }
            }
        }
    } else {
        int32_t neg = -res;
        uint8_t d = (uint8_t)(neg > 255 ? 255 : neg);
        const __m256i vd = _mm256_set1_epi8((char)d);
        const __m128i vd128 = _mm256_castsi256_si128(vd);
        for (int64_t y = 0; y < h; y++) {
            uint8_t *r = dst + y * stride;
            if (w == 4) {
                uint32_t u;
                memcpy(&u, r, 4);
                u = (uint32_t)_mm_cvtsi128_si32(_mm_subs_epu8(_mm_cvtsi32_si128((int32_t)u), vd128));
                memcpy(r, &u, 4);
            } else if (w == 8) {
                __m128i v = _mm_subs_epu8(_mm_loadl_epi64((const __m128i *)r), vd128);
                _mm_storel_epi64((__m128i *)r, v);
            } else if (w == 16) {
                __m128i v = _mm_subs_epu8(_mm_loadu_si128((const __m128i *)r), vd128);
                _mm_storeu_si128((__m128i *)r, v);
            } else {
                for (int64_t x = 0; x + 32 <= w; x += 32) {
                    __m256i v = _mm256_subs_epu8(_mm256_loadu_si256((const __m256i *)(r + x)), vd);
                    _mm256_storeu_si256((__m256i *)(r + x), v);
                }
            }
        }
    }
}

KTV_TARGET_AVX2 static void dc_add_u16_avx2(uint16_t *dst, int64_t stride, int64_t w, int64_t h, int32_t res, int32_t max_px) {
    const __m256i vmax = _mm256_set1_epi16((int16_t)(uint16_t)max_px);
    const __m128i vmax128 = _mm256_castsi256_si128(vmax);
    if (res >= 0) {
        uint16_t d = (uint16_t)(res > 65535 ? 65535 : res);
        const __m256i vd = _mm256_set1_epi16((int16_t)d);
        const __m128i vd128 = _mm256_castsi256_si128(vd);
        for (int64_t y = 0; y < h; y++) {
            uint16_t *r = dst + y * stride;
            if (w == 4) {
                __m128i v = _mm_min_epu16(_mm_adds_epu16(_mm_loadl_epi64((const __m128i *)r), vd128), vmax128);
                _mm_storel_epi64((__m128i *)r, v);
            } else if (w == 8) {
                __m128i v = _mm_min_epu16(_mm_adds_epu16(_mm_loadu_si128((const __m128i *)r), vd128), vmax128);
                _mm_storeu_si128((__m128i *)r, v);
            } else {
                for (int64_t x = 0; x + 16 <= w; x += 16) {
                    __m256i v = _mm256_min_epu16(_mm256_adds_epu16(_mm256_loadu_si256((const __m256i *)(r + x)), vd), vmax);
                    _mm256_storeu_si256((__m256i *)(r + x), v);
                }
            }
        }
    } else {
        int32_t neg = (res < -65535) ? 65535 : -res;
        const __m256i vd = _mm256_set1_epi16((int16_t)(uint16_t)neg);
        const __m128i vd128 = _mm256_castsi256_si128(vd);
        for (int64_t y = 0; y < h; y++) {
            uint16_t *r = dst + y * stride;
            if (w == 4) {
                __m128i v = _mm_min_epu16(_mm_subs_epu16(_mm_loadl_epi64((const __m128i *)r), vd128), vmax128);
                _mm_storel_epi64((__m128i *)r, v);
            } else if (w == 8) {
                __m128i v = _mm_min_epu16(_mm_subs_epu16(_mm_loadu_si128((const __m128i *)r), vd128), vmax128);
                _mm_storeu_si128((__m128i *)r, v);
            } else {
                for (int64_t x = 0; x + 16 <= w; x += 16) {
                    __m256i v = _mm256_min_epu16(_mm256_subs_epu16(_mm256_loadu_si256((const __m256i *)(r + x)), vd), vmax);
                    _mm256_storeu_si256((__m256i *)(r + x), v);
                }
            }
        }
    }
}
#endif

void ktv_av1_dc_add_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff,
    int64_t w, int64_t h, int32_t shift, int32_t rect2) {
    if (!dst.data || !coeff.data || coeff.len < 1 || w <= 0 || h <= 0 || shift < 0 || shift > 16) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    int32_t res = av1_dc_only_val(coeff.data, shift, rect2);
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2) && (w == 4 || w == 8 || w == 16 || w == 32 || w == 64)) {
        dc_add_u8_avx2(dst.data + dst_off, stride, w, h, res);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint8_t *r = dst.data + dst_off + y * stride;
        for (int64_t x = 0; x < w; x++) r[x] = av1_clamp_u8((int32_t)r[x] + res);
    }
}

void ktv_av1_dc_add_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff,
    int64_t w, int64_t h, int32_t shift, int32_t rect2, int32_t bd) {
    if (!dst.data || !coeff.data || coeff.len < 1 || w <= 0 || h <= 0 || shift < 0 || shift > 16) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    int32_t max_px = (int32_t)((1u << (uint32_t)av1_iclip(bd, 1, 16)) - 1u);
    int32_t res = av1_dc_only_val(coeff.data, shift, rect2);
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2) && (w == 4 || w == 8 || w == 16 || w == 32 || w == 64)) {
        dc_add_u16_avx2(dst.data + dst_off, stride, w, h, res, max_px);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint16_t *r = dst.data + dst_off + y * stride;
        for (int64_t x = 0; x < w; x++) r[x] = (uint16_t)av1_iclip((int32_t)r[x] + res, 0, max_px);
    }
}

void ktv_av1_mt_inv_txfm_add_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint8_t *dst = av1_mt_tile_dst_u8(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_bytes_rw dst_rw = { dst, dcap };
    ktv_av1_inv_txfm_add_u8(dst_rw, d_off, dstride, coeff, tmp, w, h, lw, lh, r1d, c1d, shift, rect2, lcol);
}

void ktv_av1_mt_inv_txfm_add_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol, int32_t bd) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint16_t *dst = av1_mt_tile_dst_u16(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_u16_rw dst_rw = { dst, dcap };
    ktv_av1_inv_txfm_add_u16(dst_rw, d_off, dstride, coeff, tmp, w, h, lw, lh, r1d, c1d, shift, rect2, lcol, bd);
}

void ktv_av1_mt_dc_add_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i32_rw coeff, int64_t w, int64_t h, int32_t shift, int32_t rect2) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint8_t *dst = av1_mt_tile_dst_u8(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_bytes_rw dst_rw = { dst, dcap };
    ktv_av1_dc_add_u8(dst_rw, d_off, dstride, coeff, w, h, shift, rect2);
}

void ktv_av1_mt_dc_add_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i32_rw coeff, int64_t w, int64_t h, int32_t shift, int32_t rect2, int32_t bd) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint16_t *dst = av1_mt_tile_dst_u16(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_u16_rw dst_rw = { dst, dcap };
    ktv_av1_dc_add_u16(dst_rw, d_off, dstride, coeff, w, h, shift, rect2, bd);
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

#if KTV_X86
KTV_TARGET_AVX2 static inline int32_t cdef_hsum4_epi32(__m128i v) {
    __m128i s = _mm_add_epi32(v, _mm_srli_si128(v, 8));
    s = _mm_add_epi32(s, _mm_srli_si128(s, 4));
    return _mm_cvtsi128_si32(s);
}

KTV_TARGET_AVX2 static inline void cdef_alt_cost_pair_avx2(
    __m256i lo, __m256i hi, int32_t *cost_lo, int32_t *cost_hi) {
    const __m256i rev3_mask = _mm256_setr_epi8(
        4, 5, 2, 3, 0, 1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1,
        4, 5, 2, 3, 0, 1, -1, -1, -1, -1, -1, -1, -1, -1, -1, -1);
    const __m256i w_outer = _mm256_setr_epi32(420, 210, 140, 105, 420, 210, 140, 105);
    __m256i rev_hi = _mm256_shuffle_epi8(hi, rev3_mask);
    __m256i outer_pairs = _mm256_unpacklo_epi16(lo, rev_hi);
    __m256i c_outer = _mm256_mullo_epi32(_mm256_madd_epi16(outer_pairs, outer_pairs), w_outer);
    __m256i mid_v = _mm256_srli_si256(lo, 8);
    __m256i c_mid = _mm256_mullo_epi32(_mm256_madd_epi16(mid_v, mid_v), _mm256_set1_epi32(105));
    __m256i tot = _mm256_add_epi32(c_outer, c_mid);
    *cost_lo = cdef_hsum4_epi32(_mm256_castsi256_si128(tot));
    *cost_hi = cdef_hsum4_epi32(_mm256_extracti128_si256(tot, 1));
}

KTV_TARGET_AVX2 static inline int32_t cdef_find_dir_rows_avx2(
    __m128i r0, __m128i r1, __m128i r2, __m128i r3,
    __m128i r4, __m128i r5, __m128i r6, __m128i r7,
    int32_t *out_var) {
    const __m128i rev16_128 = _mm_setr_epi8(14, 15, 12, 13, 10, 11, 8, 9, 6, 7, 4, 5, 2, 3, 0, 1);
    const __m256i rev16_256 = _mm256_set_m128i(rev16_128, rev16_128);
    const __m128i mask64 = _mm_setr_epi32(-1, -1, 0, 0);

    /* Dirs 0 and 4: diagonal sums dg[0..14] (lane 0) and dg[15..29] (lane 1) */
    __m256i lo_04 = _mm256_set_m128i(_mm_shuffle_epi8(r0, rev16_128), r0);
    __m256i hi_04 = _mm256_setzero_si256();
#define CDEF_DG_ROW(RV, Y) do { \
        __m256i v_ = _mm256_set_m128i(_mm_shuffle_epi8((RV), rev16_128), (RV)); \
        lo_04 = _mm256_add_epi16(lo_04, _mm256_slli_si256(v_, (Y) * 2)); \
        hi_04 = _mm256_add_epi16(hi_04, _mm256_srli_si256(v_, (8 - (Y)) * 2)); \
    } while (0)
    CDEF_DG_ROW(r1, 1); CDEF_DG_ROW(r2, 2); CDEF_DG_ROW(r3, 3);
    CDEF_DG_ROW(r4, 4); CDEF_DG_ROW(r5, 5); CDEF_DG_ROW(r6, 6); CDEF_DG_ROW(r7, 7);
#undef CDEF_DG_ROW

    __m256i rhi_04 = _mm256_srli_si256(_mm256_shuffle_epi8(hi_04, rev16_256), 2);
    __m256i p_lo = _mm256_unpacklo_epi16(lo_04, rhi_04);
    __m256i p_hi = _mm256_unpackhi_epi16(lo_04, rhi_04);
    __m256i c_04 = _mm256_add_epi32(
        _mm256_mullo_epi32(_mm256_madd_epi16(p_lo, p_lo), _mm256_setr_epi32(840, 420, 280, 210, 840, 420, 280, 210)),
        _mm256_mullo_epi32(_mm256_madd_epi16(p_hi, p_hi), _mm256_setr_epi32(168, 140, 120, 105, 168, 140, 120, 105)));

    /* Pairs of adjacent rows for dir 6, 5, 7; adjacent col-pairs for dir 2, 1, 3 */
    __m128i s0 = _mm_add_epi16(r0, r1), s1 = _mm_add_epi16(r2, r3);
    __m128i s2 = _mm_add_epi16(r4, r5), s3 = _mm_add_epi16(r6, r7);
    __m128i v_col = _mm_add_epi16(_mm_add_epi16(s0, s1), _mm_add_epi16(s2, s3));

    __m128i h01 = _mm_hadd_epi16(r0, r1);
    __m128i h23 = _mm_hadd_epi16(r2, r3);
    __m128i h45 = _mm_hadd_epi16(r4, r5);
    __m128i h67 = _mm_hadd_epi16(r6, r7);
    __m128i v_row = _mm_hadd_epi16(_mm_hadd_epi16(h01, h23), _mm_hadd_epi16(h45, h67));

    __m256i hv_vec = _mm256_set_m128i(v_col, v_row);
    __m256i c_26 = _mm256_mullo_epi32(_mm256_madd_epi16(hv_vec, hv_vec), _mm256_set1_epi32(105));

    /* Dirs 7 (lane 0) and 5 (lane 1) */
    __m256i lo_75 = _mm256_set_m128i(s3, s0);
    __m256i w1 = _mm256_set_m128i(s2, s1);
    __m256i w2 = _mm256_set_m128i(s1, s2);
    __m256i w3 = _mm256_set_m128i(s0, s3);
    lo_75 = _mm256_add_epi16(lo_75, _mm256_slli_si256(w1, 2));
    lo_75 = _mm256_add_epi16(lo_75, _mm256_slli_si256(w2, 4));
    lo_75 = _mm256_add_epi16(lo_75, _mm256_slli_si256(w3, 6));
    __m256i hi_75 = _mm256_add_epi16(
        _mm256_add_epi16(_mm256_srli_si256(w1, 14), _mm256_srli_si256(w2, 12)),
        _mm256_srli_si256(w3, 10));

    /* Dirs 1 (lane 0) and 3 (lane 1) */
    __m128i hy0 = _mm_and_si128(h01, mask64), hy1 = _mm_srli_si128(h01, 8);
    __m128i hy2 = _mm_and_si128(h23, mask64), hy3 = _mm_srli_si128(h23, 8);
    __m128i hy4 = _mm_and_si128(h45, mask64), hy5 = _mm_srli_si128(h45, 8);
    __m128i hy6 = _mm_and_si128(h67, mask64), hy7 = _mm_srli_si128(h67, 8);
    __m256i lo_13 = _mm256_set_m128i(_mm_shufflelo_epi16(hy0, 0x1B), hy0);
    __m256i hi_13 = _mm256_setzero_si256();
#define CDEF_ALT13_LO(HV, Y) do { \
        __m256i v_ = _mm256_set_m128i(_mm_shufflelo_epi16((HV), 0x1B), (HV)); \
        lo_13 = _mm256_add_epi16(lo_13, _mm256_slli_si256(v_, (Y) * 2)); \
    } while (0)
#define CDEF_ALT13_HI(HV, Y) do { \
        __m256i v_ = _mm256_set_m128i(_mm_shufflelo_epi16((HV), 0x1B), (HV)); \
        lo_13 = _mm256_add_epi16(lo_13, _mm256_slli_si256(v_, (Y) * 2)); \
        hi_13 = _mm256_add_epi16(hi_13, _mm256_srli_si256(v_, (8 - (Y)) * 2)); \
    } while (0)
    CDEF_ALT13_LO(hy1, 1); CDEF_ALT13_LO(hy2, 2); CDEF_ALT13_LO(hy3, 3); CDEF_ALT13_LO(hy4, 4);
    CDEF_ALT13_HI(hy5, 5); CDEF_ALT13_HI(hy6, 6); CDEF_ALT13_HI(hy7, 7);
#undef CDEF_ALT13_LO
#undef CDEF_ALT13_HI

    int32_t cost[8];
    cost[0] = cdef_hsum4_epi32(_mm256_castsi256_si128(c_04));
    cost[4] = cdef_hsum4_epi32(_mm256_extracti128_si256(c_04, 1));
    cost[2] = cdef_hsum4_epi32(_mm256_castsi256_si128(c_26));
    cost[6] = cdef_hsum4_epi32(_mm256_extracti128_si256(c_26, 1));
    cdef_alt_cost_pair_avx2(lo_13, hi_13, &cost[1], &cost[3]);
    cdef_alt_cost_pair_avx2(lo_75, hi_75, &cost[7], &cost[5]);

    int32_t best_dir = 0, best_cost = cost[0];
    for (int n = 1; n < 8; n++) {
        if (cost[n] > best_cost) { best_cost = cost[n]; best_dir = n; }
    }
    if (out_var) *out_var = (best_cost - cost[best_dir ^ 4]) >> 10;
    return best_dir;
}

KTV_TARGET_AVX2 static inline int32_t cdef_find_dir_u8_avx2_inline(const uint8_t *src, int64_t stride, int32_t *out_var) {
    const __m128i bias = _mm_set1_epi16(128);
    __m128i r0 = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(src + 0 * stride))), bias);
    __m128i r1 = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(src + 1 * stride))), bias);
    __m128i r2 = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(src + 2 * stride))), bias);
    __m128i r3 = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(src + 3 * stride))), bias);
    __m128i r4 = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(src + 4 * stride))), bias);
    __m128i r5 = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(src + 5 * stride))), bias);
    __m128i r6 = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(src + 6 * stride))), bias);
    __m128i r7 = _mm_sub_epi16(_mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(src + 7 * stride))), bias);
    return cdef_find_dir_rows_avx2(r0, r1, r2, r3, r4, r5, r6, r7, out_var);
}

KTV_TARGET_AVX2 static int32_t cdef_find_dir_u8_avx2(const uint8_t *src, int64_t stride, int32_t *out_var) {
    return cdef_find_dir_u8_avx2_inline(src, stride, out_var);
}

KTV_TARGET_AVX2 static inline int32_t cdef_find_dir_u16_avx2_inline(
    const uint16_t *src, int64_t stride, int32_t bd_min8, int32_t *out_var) {
    const __m128i bias = _mm_set1_epi16(128);
    const __m128i v_sh = _mm_cvtsi32_si128(bd_min8);
    __m128i r0 = _mm_sub_epi16(_mm_srl_epi16(_mm_loadu_si128((const __m128i *)(src + 0 * stride)), v_sh), bias);
    __m128i r1 = _mm_sub_epi16(_mm_srl_epi16(_mm_loadu_si128((const __m128i *)(src + 1 * stride)), v_sh), bias);
    __m128i r2 = _mm_sub_epi16(_mm_srl_epi16(_mm_loadu_si128((const __m128i *)(src + 2 * stride)), v_sh), bias);
    __m128i r3 = _mm_sub_epi16(_mm_srl_epi16(_mm_loadu_si128((const __m128i *)(src + 3 * stride)), v_sh), bias);
    __m128i r4 = _mm_sub_epi16(_mm_srl_epi16(_mm_loadu_si128((const __m128i *)(src + 4 * stride)), v_sh), bias);
    __m128i r5 = _mm_sub_epi16(_mm_srl_epi16(_mm_loadu_si128((const __m128i *)(src + 5 * stride)), v_sh), bias);
    __m128i r6 = _mm_sub_epi16(_mm_srl_epi16(_mm_loadu_si128((const __m128i *)(src + 6 * stride)), v_sh), bias);
    __m128i r7 = _mm_sub_epi16(_mm_srl_epi16(_mm_loadu_si128((const __m128i *)(src + 7 * stride)), v_sh), bias);
    return cdef_find_dir_rows_avx2(r0, r1, r2, r3, r4, r5, r6, r7, out_var);
}

KTV_TARGET_AVX2 static int32_t cdef_find_dir_u16_avx2(
    const uint16_t *src, int64_t stride, int32_t bd_min8, int32_t *out_var) {
    return cdef_find_dir_u16_avx2_inline(src, stride, bd_min8, out_var);
}
#endif

static int32_t av1_cdef_find_dir_u8_fast(
    const uint8_t *src, int64_t stride, int32_t *ov, int32_t simd_avx2) {
#if KTV_X86
    if (simd_avx2) {
        return cdef_find_dir_u8_avx2(src, stride, ov);
    }
#else
    (void)simd_avx2;
#endif
    int32_t hv[16] = {0}, dg[30] = {0}, alt[44] = {0};
    for (int y = 0; y < 8; y++) {
        const uint8_t *r = src + y * stride;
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
    if (ov) *ov = (best_cost - cost[best_dir ^ 4]) >> 10;
    return best_dir;
}

int32_t ktv_av1_cdef_find_dir_u8(ktv_bytes_ro src, int64_t off, int64_t stride, ktv_i32_rw out_var) {
    if (!src.data || !ktv_plane_bounds_ok(src.len, off, stride, 8, 8)) return 0;
    int32_t *ov = (out_var.data && out_var.len > 0) ? &out_var.data[0] : NULL;
    int32_t simd_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    return av1_cdef_find_dir_u8_fast(src.data + off, stride, ov, simd_avx2);
}

#if KTV_X86
#define CDEF_TMP_LOAD2(tr, off) \
    _mm256_set_m128i(_mm_loadu_si128((const __m128i *)((tr) + 12 + (off))), _mm_loadu_si128((const __m128i *)((tr) + (off))))

#define CDEF_TAP_CONSTRAIN_256(q, px, mn, mx, sum, v_thr, v_sh, v_wt, v_zero, v_neg1, check_neg) do { \
    __m256i q_ = (q); \
    if (check_neg) { \
        q_ = _mm256_blendv_epi8((px), q_, _mm256_cmpgt_epi16(q_, (v_neg1))); \
    } \
    (mn) = _mm256_min_epi16((mn), q_); \
    (mx) = _mm256_max_epi16((mx), q_); \
    __m256i diff_ = _mm256_sub_epi16(q_, (px)); \
    __m256i adiff_ = _mm256_abs_epi16(diff_); \
    __m256i v_ = _mm256_max_epi16((v_zero), _mm256_sub_epi16((v_thr), _mm256_sra_epi16(adiff_, (v_sh)))); \
    __m256i c_ = _mm256_sign_epi16(_mm256_min_epi16(adiff_, v_), diff_); \
    (sum) = _mm256_add_epi16((sum), _mm256_mullo_epi16(c_, (v_wt))); \
} while (0)

KTV_TARGET_AVX2 static inline void cdef_compute_offs(
    int32_t dir, int32_t pri, int32_t sec, int32_t ptap, int32_t offs_out[12], __m256i wts_out[6]) {
    int32_t pk = ptap;
    for (int k = 0; k < 2; k++) {
        if (pri) {
            int32_t off1 = AV1_CDEF_DIRS_C[(dir + 2) * 2 + k];
            offs_out[k * 2 + 0] = off1;
            offs_out[k * 2 + 1] = -off1;
            wts_out[k] = _mm256_set1_epi16((int16_t)pk);
            pk = (pk & 3) | 2;
        }
        if (sec) {
            int32_t off2 = AV1_CDEF_DIRS_C[(dir + 4) * 2 + k];
            int32_t off3 = AV1_CDEF_DIRS_C[dir * 2 + k];
            offs_out[4 + k * 4 + 0] = off2;
            offs_out[4 + k * 4 + 1] = -off2;
            offs_out[4 + k * 4 + 2] = off3;
            offs_out[4 + k * 4 + 3] = -off3;
            wts_out[2 + k] = _mm256_set1_epi16((int16_t)(2 - k));
        }
    }
}

static const int8_t AV1_CDEF_DY[8][12] = {
    {-1,  1, -2,  2,  0,  0,  1, -1,  0,  0,  2, -2},
    { 0,  0, -1,  1,  0,  0,  1, -1,  1, -1,  2, -2},
    { 0,  0,  0,  0,  1, -1, -1,  1,  2, -2, -2,  2},
    { 0,  0,  1, -1,  1, -1,  0,  0,  2, -2, -1,  1},
    { 1, -1,  2, -2,  1, -1,  0,  0,  2, -2,  0,  0},
    { 1, -1,  2, -2,  1, -1,  0,  0,  2, -2,  1, -1},
    { 1, -1,  2, -2, -1,  1,  1, -1, -2,  2,  2, -2},
    { 1, -1,  2, -2,  0,  0,  1, -1, -1,  1,  2, -2},
};
static const int8_t AV1_CDEF_DX[8][12] = {
    { 1, -1,  2, -2,  1, -1,  0,  0,  2, -2,  0,  0},
    { 1, -1,  2, -2,  1, -1,  0,  0,  2, -2, -1,  1},
    { 1, -1,  2, -2,  1, -1,  1, -1,  2, -2,  2, -2},
    { 1, -1,  2, -2,  0,  0,  1, -1,  1, -1,  2, -2},
    { 1, -1,  2, -2,  0,  0,  1, -1,  0,  0,  2, -2},
    { 0,  0,  1, -1,  0,  0,  1, -1, -1,  1,  2, -2},
    { 0,  0,  0,  0,  1, -1,  1, -1,  2, -2,  2, -2},
    { 0,  0, -1,  1,  1, -1,  0,  0,  2, -2,  1, -1},
};

#define CDEF_TAP_ACC_256(q, px, mn, mx, acc, v_thr, v_sh, update_mm) do { \
    __m256i q_ = (q); \
    if (update_mm) { (mn) = _mm256_min_epi16((mn), q_); (mx) = _mm256_max_epi16((mx), q_); } \
    __m256i diff_ = _mm256_sub_epi16(q_, (px)); \
    __m256i adiff_ = _mm256_abs_epi16(diff_); \
    __m256i v_ = _mm256_subs_epu16((v_thr), _mm256_srl_epi16(adiff_, (v_sh))); \
    (acc) = _mm256_add_epi16((acc), _mm256_sign_epi16(_mm256_min_epi16(adiff_, v_), diff_)); \
} while (0)

#define CDEF_TAP_ACC_U8_256(q, px, mn, mx, acc, neg_cnt, v_thr, v_sh, v_shmask, v_zero, use_sh, update_mm) do { \
    __m256i q_ = (q); \
    if (update_mm) { (mn) = _mm256_min_epu8((mn), q_); (mx) = _mm256_max_epu8((mx), q_); } \
    __m256i pos_ = _mm256_subs_epu8(q_, (px)); \
    __m256i adiff_ = _mm256_or_si256(pos_, _mm256_subs_epu8((px), q_)); \
    __m256i shr_ = (use_sh) ? _mm256_and_si256(_mm256_srl_epi16(adiff_, (v_sh)), (v_shmask)) : adiff_; \
    __m256i mag_ = _mm256_min_epu8(adiff_, _mm256_subs_epu8((v_thr), shr_)); \
    __m256i is_neg_ = _mm256_cmpeq_epi8(pos_, (v_zero)); \
    (acc) = _mm256_add_epi8((acc), _mm256_xor_si256(mag_, is_neg_)); \
    (neg_cnt) = _mm256_add_epi8((neg_cnt), is_neg_); \
} while (0)

#define CDEF_TAP_ACC_U8_128(q, px, mn, mx, acc, neg_cnt, v_thr, v_sh, v_shmask, v_zero, use_sh, update_mm) do { \
    __m128i q_ = (q); \
    if (update_mm) { (mn) = _mm_min_epu8((mn), q_); (mx) = _mm_max_epu8((mx), q_); } \
    __m128i pos_ = _mm_subs_epu8(q_, (px)); \
    __m128i adiff_ = _mm_or_si128(pos_, _mm_subs_epu8((px), q_)); \
    __m128i shr_ = (use_sh) ? _mm_and_si128(_mm_srl_epi16(adiff_, (v_sh)), (v_shmask)) : adiff_; \
    __m128i mag_ = _mm_min_epu8(adiff_, _mm_subs_epu8((v_thr), shr_)); \
    __m128i is_neg_ = _mm_cmpeq_epi8(pos_, (v_zero)); \
    (acc) = _mm_add_epi8((acc), _mm_xor_si128(mag_, is_neg_)); \
    (neg_cnt) = _mm_add_epi8((neg_cnt), is_neg_); \
} while (0)

KTV_TARGET_AVX2 static inline __m128i cdef_u8_shuf_mask(int32_t dx) {
    static const int8_t M[5][16] = {
        {0, 1, 2, 3, 4, 5, 6, 7, -1, -1, -1, -1, -1, -1, -1, -1},
        {1, 2, 3, 4, 5, 6, 7, 8, -1, -1, -1, -1, -1, -1, -1, -1},
        {2, 3, 4, 5, 6, 7, 8, 9, -1, -1, -1, -1, -1, -1, -1, -1},
        {3, 4, 5, 6, 7, 8, 9, 10, -1, -1, -1, -1, -1, -1, -1, -1},
        {4, 5, 6, 7, 8, 9, 10, 11, -1, -1, -1, -1, -1, -1, -1, -1},
    };
    return _mm_loadu_si128((const __m128i *)M[dx + 2]);
}

KTV_TARGET_AVX2 static inline __m128i cdef_u16_shuf_mask(int32_t dx) {
    static const int8_t M[5][16] = {
        {0, 1, 2, 3, 4, 5, 6, 7, -1, -1, -1, -1, -1, -1, -1, -1},
        {2, 3, 4, 5, 6, 7, 8, 9, -1, -1, -1, -1, -1, -1, -1, -1},
        {4, 5, 6, 7, 8, 9, 10, 11, -1, -1, -1, -1, -1, -1, -1, -1},
        {6, 7, 8, 9, 10, 11, 12, 13, -1, -1, -1, -1, -1, -1, -1, -1},
        {8, 9, 10, 11, 12, 13, 14, 15, -1, -1, -1, -1, -1, -1, -1, -1},
    };
    return _mm_loadu_si128((const __m128i *)M[dx + 2]);
}

KTV_TARGET_AVX2 static inline void cdef_offs_to_stride_tbl(int32_t dir, int64_t stride, int64_t p_offs[12]) {
    const int8_t *dy = AV1_CDEF_DY[dir & 7];
    const int8_t *dx = AV1_CDEF_DX[dir & 7];
    for (int i = 0; i < 12; i++) p_offs[i] = (int64_t)dy[i] * stride + dx[i];
}

#define CDEF_U8_MEM4X8(p0, p1, p2, p3, poff) \
    _mm256_set_m128i( \
        _mm_unpacklo_epi64(_mm_loadl_epi64((const __m128i *)((p2) + (poff))), _mm_loadl_epi64((const __m128i *)((p3) + (poff)))), \
        _mm_unpacklo_epi64(_mm_loadl_epi64((const __m128i *)((p0) + (poff))), _mm_loadl_epi64((const __m128i *)((p1) + (poff)))))

#define CDEF_U8_PACK4X4(rows, rbase, mdx) \
    _mm_unpacklo_epi64( \
        _mm_unpacklo_epi32(_mm_shuffle_epi8((rows)[(rbase) + 0], (mdx)), _mm_shuffle_epi8((rows)[(rbase) + 1], (mdx))), \
        _mm_unpacklo_epi32(_mm_shuffle_epi8((rows)[(rbase) + 2], (mdx)), _mm_shuffle_epi8((rows)[(rbase) + 3], (mdx))))

#define CDEF_U16_PACK4X4(rows, rbase, mdx) \
    _mm256_set_m128i( \
        _mm_unpacklo_epi64(_mm_shuffle_epi8((rows)[(rbase) + 2], (mdx)), _mm_shuffle_epi8((rows)[(rbase) + 3], (mdx))), \
        _mm_unpacklo_epi64(_mm_shuffle_epi8((rows)[(rbase) + 0], (mdx)), _mm_shuffle_epi8((rows)[(rbase) + 1], (mdx))))

KTV_TARGET_AVX2 static void cdef_filter_8x8_u8_fast_avx2(
    uint8_t *dst, const uint8_t *pre, int64_t stride,
    int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap) {
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_pri = _mm256_set1_epi8((int8_t)pri);
    const __m256i v_sec = _mm256_set1_epi8((int8_t)sec);
    const __m256i v_pmask = _mm256_set1_epi8((int8_t)(psh >= 8 ? 0 : (0xFFu >> (uint32_t)psh)));
    const __m256i v_smask = _mm256_set1_epi8((int8_t)(ssh >= 8 ? 0 : (0xFFu >> (uint32_t)ssh)));
    const __m128i v_psh = _mm_cvtsi32_si128(psh < 8 ? psh : 0);
    const __m128i v_ssh = _mm_cvtsi32_si128(ssh < 8 ? ssh : 0);
    const int pk1 = (ptap & 3) | 2;
    const __m256i w_p = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)ptap | ((uint16_t)(uint8_t)pk1 << 8)));
    const __m256i w_s = _mm256_set1_epi16((int16_t)(2u | (1u << 8)));
    const __m256i v_eight = _mm256_set1_epi16(8);
    int64_t p_offs[12];
    cdef_offs_to_stride_tbl(dir, stride, p_offs);

    const int both = pri && sec;
    for (int half = 0; half < 2; half++) {
        const uint8_t *pr0 = pre + (int64_t)(half * 4) * stride;
        const uint8_t *pr1 = pr0 + stride;
        const uint8_t *pr2 = pr1 + stride;
        const uint8_t *pr3 = pr2 + stride;
        __m256i px = CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, 0);
        __m256i mn = px, mx = px;
        __m256i p0 = v_zero, p1 = v_zero, pn0 = v_zero, pn1 = v_zero;
        __m256i s0 = v_zero, s1 = v_zero, sn0 = v_zero, sn1 = v_zero;
        if (pri) {
            if (both) {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[0]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[1]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[2]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[3]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 1);
            } else {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[0]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[1]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[2]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[3]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 0);
            }
            p0 = _mm256_sub_epi8(p0, pn0);
            p1 = _mm256_sub_epi8(p1, pn1);
        }
        if (sec) {
            if (both) {
                for (int i = 0; i < 4; i++) {
                    CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[4 + i]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
                }
                for (int i = 4; i < 8; i++) {
                    CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[4 + i]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
                }
            } else {
                for (int i = 0; i < 4; i++) {
                    CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[4 + i]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
                }
                for (int i = 4; i < 8; i++) {
                    CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8(pr0, pr1, pr2, pr3, p_offs[4 + i]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
                }
            }
            s0 = _mm256_sub_epi8(s0, sn0);
            s1 = _mm256_sub_epi8(s1, sn1);
        }
        __m256i sum_lo = _mm256_add_epi16(
            _mm256_maddubs_epi16(w_p, _mm256_unpacklo_epi8(p0, p1)),
            _mm256_maddubs_epi16(w_s, _mm256_unpacklo_epi8(s0, s1)));
        __m256i sum_hi = _mm256_add_epi16(
            _mm256_maddubs_epi16(w_p, _mm256_unpackhi_epi8(p0, p1)),
            _mm256_maddubs_epi16(w_s, _mm256_unpackhi_epi8(s0, s1)));
        __m256i adj_lo = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum_lo, _mm256_cmpgt_epi16(v_zero, sum_lo)), v_eight), 4);
        __m256i adj_hi = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum_hi, _mm256_cmpgt_epi16(v_zero, sum_hi)), v_eight), 4);
        __m256i out_lo = _mm256_add_epi16(_mm256_unpacklo_epi8(px, v_zero), adj_lo);
        __m256i out_hi = _mm256_add_epi16(_mm256_unpackhi_epi8(px, v_zero), adj_hi);
        __m256i out = _mm256_packus_epi16(out_lo, out_hi);
        if (both) out = _mm256_min_epu8(_mm256_max_epu8(out, mn), mx);
        uint8_t *dr = dst + (int64_t)(half * 4) * stride;
        __m128i o01 = _mm256_castsi256_si128(out);
        __m128i o23 = _mm256_extracti128_si256(out, 1);
        _mm_storel_epi64((__m128i *)(dr + 0 * stride), o01);
        _mm_storel_epi64((__m128i *)(dr + 1 * stride), _mm_srli_si128(o01, 8));
        _mm_storel_epi64((__m128i *)(dr + 2 * stride), o23);
        _mm_storel_epi64((__m128i *)(dr + 3 * stride), _mm_srli_si128(o23, 8));
    }
}

KTV_TARGET_AVX2 static void cdef_filter_4x4_u8_fast_avx2(
    uint8_t *dst, const uint8_t *pre, int64_t stride,
    int32_t max_h, int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap) {
    const __m128i v_zero = _mm_setzero_si128();
    const __m128i v_pri = _mm_set1_epi8((int8_t)pri);
    const __m128i v_sec = _mm_set1_epi8((int8_t)sec);
    const __m128i v_pmask = _mm_set1_epi8((int8_t)(psh >= 8 ? 0 : (0xFFu >> (uint32_t)psh)));
    const __m128i v_smask = _mm_set1_epi8((int8_t)(ssh >= 8 ? 0 : (0xFFu >> (uint32_t)ssh)));
    const __m128i v_psh = _mm_cvtsi32_si128(psh < 8 ? psh : 0);
    const __m128i v_ssh = _mm_cvtsi32_si128(ssh < 8 ? ssh : 0);
    const int pk1 = (ptap & 3) | 2;
    const __m128i w_p = _mm_set1_epi16((int16_t)((uint16_t)(uint8_t)ptap | ((uint16_t)(uint8_t)pk1 << 8)));
    const __m128i w_s = _mm_set1_epi16((int16_t)(2u | (1u << 8)));
    const __m128i v_eight = _mm_set1_epi16(8);
    const int8_t *dy = AV1_CDEF_DY[dir & 7];
    const int8_t *dx = AV1_CDEF_DX[dir & 7];
    __m128i rows[8];
    const uint8_t *pr = pre - 2 * stride - 2;
    for (int r = 0; r < max_h + 4; r++) rows[r] = _mm_loadl_epi64((const __m128i *)(pr + (int64_t)r * stride));
    for (int r = max_h + 4; r < 8; r++) rows[r] = rows[max_h + 3];

    const int both = pri && sec;
    __m128i px = CDEF_U8_PACK4X4(rows, 2, cdef_u8_shuf_mask(0));
    __m128i mn = px, mx = px;
    __m128i p0 = v_zero, p1 = v_zero, pn0 = v_zero, pn1 = v_zero;
    __m128i s0 = v_zero, s1 = v_zero, sn0 = v_zero, sn1 = v_zero;
    if (pri) {
        if (both) {
            CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[0], cdef_u8_shuf_mask(dx[0])), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[1], cdef_u8_shuf_mask(dx[1])), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[2], cdef_u8_shuf_mask(dx[2])), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[3], cdef_u8_shuf_mask(dx[3])), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 1);
        } else {
            CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[0], cdef_u8_shuf_mask(dx[0])), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[1], cdef_u8_shuf_mask(dx[1])), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[2], cdef_u8_shuf_mask(dx[2])), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[3], cdef_u8_shuf_mask(dx[3])), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 0);
        }
        p0 = _mm_sub_epi8(p0, pn0);
        p1 = _mm_sub_epi8(p1, pn1);
    }
    if (sec) {
        if (both) {
            for (int i = 0; i < 4; i++) {
                CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[4 + i], cdef_u8_shuf_mask(dx[4 + i])), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            }
            for (int i = 4; i < 8; i++) {
                CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[4 + i], cdef_u8_shuf_mask(dx[4 + i])), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            }
        } else {
            for (int i = 0; i < 4; i++) {
                CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[4 + i], cdef_u8_shuf_mask(dx[4 + i])), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            }
            for (int i = 4; i < 8; i++) {
                CDEF_TAP_ACC_U8_128(CDEF_U8_PACK4X4(rows, 2 + dy[4 + i], cdef_u8_shuf_mask(dx[4 + i])), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            }
        }
        s0 = _mm_sub_epi8(s0, sn0);
        s1 = _mm_sub_epi8(s1, sn1);
    }
    __m128i sum_lo = _mm_add_epi16(
        _mm_maddubs_epi16(w_p, _mm_unpacklo_epi8(p0, p1)),
        _mm_maddubs_epi16(w_s, _mm_unpacklo_epi8(s0, s1)));
    __m128i sum_hi = _mm_add_epi16(
        _mm_maddubs_epi16(w_p, _mm_unpackhi_epi8(p0, p1)),
        _mm_maddubs_epi16(w_s, _mm_unpackhi_epi8(s0, s1)));
    __m128i adj_lo = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(sum_lo, _mm_cmpgt_epi16(v_zero, sum_lo)), v_eight), 4);
    __m128i adj_hi = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(sum_hi, _mm_cmpgt_epi16(v_zero, sum_hi)), v_eight), 4);
    __m128i out = _mm_packus_epi16(
        _mm_add_epi16(_mm_unpacklo_epi8(px, v_zero), adj_lo),
        _mm_add_epi16(_mm_unpackhi_epi8(px, v_zero), adj_hi));
    if (both) out = _mm_min_epu8(_mm_max_epu8(out, mn), mx);
    uint32_t v0 = (uint32_t)_mm_cvtsi128_si32(out);
    memcpy(dst + 0 * stride, &v0, 4);
    if (max_h > 1) { uint32_t v1 = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(out, 4)); memcpy(dst + 1 * stride, &v1, 4); }
    if (max_h > 2) { uint32_t v2 = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(out, 8)); memcpy(dst + 2 * stride, &v2, 4); }
    if (max_h > 3) { uint32_t v3 = (uint32_t)_mm_cvtsi128_si32(_mm_srli_si128(out, 12)); memcpy(dst + 3 * stride, &v3, 4); }
}

#define CDEF_U8_INTERIOR_LOAD2(pr0, pr1, poff) \
    _mm256_cvtepu8_epi16(_mm_unpacklo_epi64( \
        _mm_loadl_epi64((const __m128i *)((pr0) + (poff))), \
        _mm_loadl_epi64((const __m128i *)((pr1) + (poff)))))

KTV_TARGET_AVX2 static void cdef_filter_8x8_u8_interior_avx2(
    uint8_t *dst, const uint8_t *pre, int64_t stride,
    int32_t max_w, int32_t max_h, int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap) {
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_pri = _mm256_set1_epi16((int16_t)pri);
    const __m256i v_sec = _mm256_set1_epi16((int16_t)sec);
    const __m256i v_eight = _mm256_set1_epi16(8);
    const __m256i v_maxpx = _mm256_set1_epi16(255);
    const __m128i v_psh = _mm_cvtsi32_si128(psh);
    const __m128i v_ssh = _mm_cvtsi32_si128(ssh);
    int64_t p_offs[12];
    cdef_offs_to_stride_tbl(dir, stride, p_offs);
    const int both = pri && sec;
    const int pk1 = (ptap & 3) | 2;

    for (int32_t row = 0; row < max_h; row += 2) {
        const uint8_t *pr0 = pre + row * stride;
        const uint8_t *pr1 = (row + 1 < max_h) ? pr0 + stride : pr0;
        __m256i px = CDEF_U8_INTERIOR_LOAD2(pr0, pr1, 0);
        __m256i sum = v_zero, mn = px, mx = px;
        if (pri) {
            __m256i p0 = v_zero, p1 = v_zero;
            if (both) {
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[0]), px, mn, mx, p0, v_pri, v_psh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[1]), px, mn, mx, p0, v_pri, v_psh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[2]), px, mn, mx, p1, v_pri, v_psh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[3]), px, mn, mx, p1, v_pri, v_psh, 1);
            } else {
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[0]), px, mn, mx, p0, v_pri, v_psh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[1]), px, mn, mx, p0, v_pri, v_psh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[2]), px, mn, mx, p1, v_pri, v_psh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[3]), px, mn, mx, p1, v_pri, v_psh, 0);
            }
            __m256i wp0 = (ptap == 4) ? _mm256_slli_epi16(p0, 2) : _mm256_add_epi16(_mm256_slli_epi16(p0, 1), p0);
            __m256i wp1 = (pk1 == 2) ? _mm256_slli_epi16(p1, 1) : _mm256_add_epi16(_mm256_slli_epi16(p1, 1), p1);
            sum = _mm256_add_epi16(wp0, wp1);
        }
        if (sec) {
            __m256i s0 = v_zero, s1 = v_zero;
            if (both) {
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[4]), px, mn, mx, s0, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[5]), px, mn, mx, s0, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[6]), px, mn, mx, s0, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[7]), px, mn, mx, s0, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[8]), px, mn, mx, s1, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[9]), px, mn, mx, s1, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[10]), px, mn, mx, s1, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[11]), px, mn, mx, s1, v_sec, v_ssh, 1);
            } else {
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[4]), px, mn, mx, s0, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[5]), px, mn, mx, s0, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[6]), px, mn, mx, s0, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[7]), px, mn, mx, s0, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[8]), px, mn, mx, s1, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[9]), px, mn, mx, s1, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[10]), px, mn, mx, s1, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U8_INTERIOR_LOAD2(pr0, pr1, p_offs[11]), px, mn, mx, s1, v_sec, v_ssh, 0);
            }
            sum = _mm256_add_epi16(sum, _mm256_add_epi16(_mm256_slli_epi16(s0, 1), s1));
        }
        __m256i sign_fix = _mm256_cmpgt_epi16(v_zero, sum);
        __m256i adj = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum, sign_fix), v_eight), 4);
        __m256i out = _mm256_add_epi16(px, adj);
        if (pri && sec) {
            out = _mm256_min_epi16(_mm256_max_epi16(out, mn), mx);
        } else {
            out = _mm256_min_epi16(_mm256_max_epi16(out, v_zero), v_maxpx);
        }
        __m256i p8 = _mm256_packus_epi16(out, out);
        uint8_t *dr0 = dst + row * stride;
        if (max_w == 8) {
            _mm_storel_epi64((__m128i *)dr0, _mm256_castsi256_si128(p8));
            if (row + 1 < max_h) {
                _mm_storel_epi64((__m128i *)(dr0 + stride), _mm256_extracti128_si256(p8, 1));
            }
        } else {
            int32_t v0 = _mm_cvtsi128_si32(_mm256_castsi256_si128(p8));
            memcpy(dr0, &v0, 4);
            if (row + 1 < max_h) {
                int32_t v1 = _mm_cvtsi128_si32(_mm256_extracti128_si256(p8, 1));
                memcpy(dr0 + stride, &v1, 4);
            }
        }
    }
}

KTV_TARGET_AVX2 static void cdef_filter_8x8_u8_avx2(
    uint8_t *dst, int64_t stride, const int16_t *tmp,
    int32_t max_w, int32_t max_h, int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap) {
    const __m256i v_neg1 = _mm256_set1_epi16(-1);
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_pri = _mm256_set1_epi16((int16_t)pri);
    const __m256i v_sec = _mm256_set1_epi16((int16_t)sec);
    const __m256i v_eight = _mm256_set1_epi16(8);
    const __m256i v_maxpx = _mm256_set1_epi16(255);
    const __m128i v_psh = _mm_cvtsi32_si128(psh);
    const __m128i v_ssh = _mm_cvtsi32_si128(ssh);
    int32_t offs[12] = {0};
    __m256i wts[6];
    cdef_compute_offs(dir, pri, sec, ptap, offs, wts);

    for (int32_t row = 0; row < max_h; row += 2) {
        const int16_t *tr0 = tmp + (row + 2) * 12 + 2;
        const int16_t *tr1 = (row + 1 < max_h) ? tr0 + 12 : tr0;
        __m256i px = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)tr1), _mm_loadu_si128((const __m128i *)tr0));
        __m256i sum = v_zero, mn = px, mx = px;
        if (pri) {
            for (int i = 0; i < 4; i++) {
                CDEF_TAP_CONSTRAIN_256(
                    _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(tr1 + offs[i])), _mm_loadu_si128((const __m128i *)(tr0 + offs[i]))),
                    px, mn, mx, sum, v_pri, v_psh, wts[i >> 1], v_zero, v_neg1, 1);
            }
        }
        if (sec) {
            for (int i = 0; i < 8; i++) {
                CDEF_TAP_CONSTRAIN_256(
                    _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(tr1 + offs[4 + i])), _mm_loadu_si128((const __m128i *)(tr0 + offs[4 + i]))),
                    px, mn, mx, sum, v_sec, v_ssh, wts[2 + (i >> 2)], v_zero, v_neg1, 1);
            }
        }
        __m256i sign_fix = _mm256_cmpgt_epi16(v_zero, sum);
        __m256i adj = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum, sign_fix), v_eight), 4);
        __m256i out = _mm256_add_epi16(px, adj);
        if (pri && sec) {
            out = _mm256_min_epi16(_mm256_max_epi16(out, mn), mx);
        } else {
            out = _mm256_min_epi16(_mm256_max_epi16(out, v_zero), v_maxpx);
        }
        uint8_t *dr0 = dst + row * stride;
        if (max_w == 8) {
            __m256i p8 = _mm256_packus_epi16(out, out);
            _mm_storel_epi64((__m128i *)dr0, _mm256_castsi256_si128(p8));
            if (row + 1 < max_h) _mm_storel_epi64((__m128i *)(dr0 + stride), _mm256_extracti128_si256(p8, 1));
        } else {
            int16_t tmp_out[16];
            _mm256_storeu_si256((__m256i *)tmp_out, out);
            for (int32_t col = 0; col < max_w; col++) dr0[col] = (uint8_t)tmp_out[col];
            if (row + 1 < max_h) {
                uint8_t *dr1 = dr0 + stride;
                for (int32_t col = 0; col < max_w; col++) dr1[col] = (uint8_t)tmp_out[8 + col];
            }
        }
    }
}
#endif

static void cdef_filter_8x8_u8_scalar(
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
            if (pri && sec) {
                dr[col] = (uint8_t)av1_iclip(px + ((8 + sum - (sum < 0 ? 1 : 0)) >> 4), mn, mx);
            } else {
                dr[col] = av1_clamp_u8(px + ((8 + sum - (sum < 0 ? 1 : 0)) >> 4));
            }
        }
    }
}

static void av1_cdef_filter_block_u8_rows(
    uint8_t *dst_base, const uint8_t *pre_base, int64_t stride,
    int32_t x0, int32_t dy0, int32_t py0, int32_t bw, int32_t bh,
    int32_t pw, int32_t dph, int32_t pph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping, int32_t simd_avx2) {
    if (pri == 0 && sec == 0) return;
    int32_t max_h = av1_imin(bh, dph - dy0);
    int32_t max_w = av1_imin(bw, pw - x0);
    if (max_w <= 0 || max_h <= 0) return;
    int32_t psh = 0, ssh = 0;
    if (pri > 0) { int l2 = 31 - __builtin_clz((uint32_t)pri); psh = av1_imax(0, damping - l2); }
    if (sec > 0) { int l2 = 31 - __builtin_clz((uint32_t)sec); ssh = av1_imax(0, damping - l2); }
    int32_t ptap = 4 - (pri & 1);
#if KTV_X86
    if (simd_avx2 && pri <= 15 && sec <= 4) {
        if (max_w == 8 && max_h == 8 && x0 >= 2 && x0 + 10 <= pw && py0 >= 2 && py0 + 10 <= pph) {
            cdef_filter_8x8_u8_fast_avx2(
                dst_base + (int64_t)dy0 * stride + x0, pre_base + (int64_t)py0 * stride + x0,
                stride, pri, sec, dir, psh, ssh, ptap);
            return;
        }
        if (max_w == 4 && max_h <= 4 && x0 >= 2 && x0 + 6 <= pw && py0 >= 2 && py0 + max_h + 2 <= pph) {
            cdef_filter_4x4_u8_fast_avx2(
                dst_base + (int64_t)dy0 * stride + x0, pre_base + (int64_t)py0 * stride + x0,
                stride, max_h, pri, sec, dir, psh, ssh, ptap);
            return;
        }
    }
    if (simd_avx2 && (max_w == 8 || max_w == 4) &&
        x0 >= 2 && x0 + 10 <= pw && py0 >= 2 && py0 + max_h + 2 <= pph) {
        cdef_filter_8x8_u8_interior_avx2(
            dst_base + (int64_t)dy0 * stride + x0, pre_base + (int64_t)py0 * stride + x0,
            stride, max_w, max_h, pri, sec, dir, psh, ssh, ptap);
        return;
    }
#endif
    int16_t tmp[144];
    for (int32_t r = -2; r < bh + 2; r++) {
        int32_t sy = py0 + r;
        int16_t *tr = tmp + (r + 2) * 12;
        if (sy < 0 || sy >= pph) {
            for (int32_t c = 0; c < 12; c++) tr[c] = -1;
        } else {
            const uint8_t *sr = pre_base + (int64_t)sy * stride;
            for (int32_t c = -2; c < 10; c++) {
                int32_t sx = x0 + c;
                tr[c + 2] = (c < bw + 2 && sx >= 0 && sx < pw) ? (int16_t)sr[sx] : -1;
            }
        }
    }
#if KTV_X86
    if (simd_avx2) {
        cdef_filter_8x8_u8_avx2(dst_base + (int64_t)dy0 * stride + x0, stride, tmp,
                                max_w, max_h, pri, sec, dir, psh, ssh, ptap);
    } else
#else
    (void)simd_avx2;
#endif
    {
        cdef_filter_8x8_u8_scalar(dst_base + (int64_t)dy0 * stride + x0, pre_base + (int64_t)py0 * stride + x0,
                                  stride, tmp, max_w, max_h, pri, sec, dir, psh, ssh, ptap);
    }
}

static void av1_cdef_filter_block_u8_fast(
    uint8_t *dst_base, const uint8_t *pre_base, int64_t stride,
    int32_t x0, int32_t y0, int32_t bw, int32_t bh, int32_t pw, int32_t ph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping, int32_t simd_avx2) {
    av1_cdef_filter_block_u8_rows(dst_base, pre_base, stride, x0, y0, y0, bw, bh, pw, ph, ph, pri, sec, dir, damping, simd_avx2);
}

void ktv_av1_cdef_filter_block_u8(
    ktv_bytes_rw dst, ktv_bytes_ro pre, int64_t stride,
    int32_t x0, int32_t y0, int32_t bw, int32_t bh, int32_t pw, int32_t ph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping) {
    if (!dst.data || !pre.data || (pri == 0 && sec == 0)) return;
    if (bw <= 0 || bw > 8 || bh <= 0 || bh > 8 || pw <= 0 || ph <= 0) return;
    if (x0 < 0 || y0 < 0 || x0 >= pw || y0 >= ph || dir < 0 || dir >= 8 || damping < 0 || damping > 31) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, stride, pw, ph) || !ktv_plane_bounds_ok(pre.len, 0, stride, pw, ph)) return;
    int32_t simd_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    av1_cdef_filter_block_u8_fast(dst.data, pre.data, stride, x0, y0, bw, bh, pw, ph, pri, sec, dir, damping, simd_avx2);
}

static int32_t av1_cdef_find_dir_u16_fast(
    const uint16_t *src, int64_t stride, int32_t bd_min8, int32_t *ov, int32_t simd_avx2) {
#if KTV_X86
    if (simd_avx2) {
        return cdef_find_dir_u16_avx2(src, stride, bd_min8, ov);
    }
#else
    (void)simd_avx2;
#endif
    int32_t hv[16] = {0}, dg[30] = {0}, alt[44] = {0};
    const uint32_t sh = (uint32_t)bd_min8;
    for (int y = 0; y < 8; y++) {
        const uint16_t *r = src + y * stride;
        for (int x = 0; x < 8; x++) {
            int32_t px = ((int32_t)r[x] >> sh) - 128;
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
    if (ov) *ov = (best_cost - cost[best_dir ^ 4]) >> 10;
    return best_dir;
}

int32_t ktv_av1_cdef_find_dir_u16(ktv_u16_ro src, int64_t off, int64_t stride, ktv_i32_rw out_var, int32_t bd_min8) {
    if (!src.data || bd_min8 < 0 || bd_min8 > 8 || !ktv_plane_bounds_ok(src.len, off, stride, 8, 8)) return 0;
    int32_t *ov = (out_var.data && out_var.len > 0) ? &out_var.data[0] : NULL;
    int32_t simd_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    return av1_cdef_find_dir_u16_fast(src.data + off, stride, bd_min8, ov, simd_avx2);
}

#if KTV_X86
KTV_TARGET_AVX2 static void cdef_filter_4x4_u16_fast_avx2(
    uint16_t *dst, const uint16_t *pre, int64_t dst_stride, int64_t pre_stride,
    int32_t max_h, int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap, int32_t max_px) {
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_pri = _mm256_set1_epi16((int16_t)pri);
    const __m256i v_sec = _mm256_set1_epi16((int16_t)sec);
    const __m256i v_eight = _mm256_set1_epi16(8);
    const __m256i v_maxpx = _mm256_set1_epi16((int16_t)max_px);
    const __m128i v_psh = _mm_cvtsi32_si128(psh);
    const __m128i v_ssh = _mm_cvtsi32_si128(ssh);
    const int8_t *dy = AV1_CDEF_DY[dir & 7];
    const int8_t *dx = AV1_CDEF_DX[dir & 7];

    __m128i rows[8];
    const uint16_t *pr = pre - 2 * pre_stride - 2;
    for (int r = 0; r < max_h + 4; r++) rows[r] = _mm_loadu_si128((const __m128i *)(pr + (int64_t)r * pre_stride));
    for (int r = max_h + 4; r < 8; r++) rows[r] = rows[max_h + 3];

    const int both = pri && sec;
    const int pk1 = (ptap & 3) | 2;
    __m256i px = CDEF_U16_PACK4X4(rows, 2, cdef_u16_shuf_mask(0));
    __m256i sum = v_zero, mn = px, mx = px;
    if (pri) {
        __m256i p0 = v_zero, p1 = v_zero;
        if (both) {
            CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[0], cdef_u16_shuf_mask(dx[0])), px, mn, mx, p0, v_pri, v_psh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[1], cdef_u16_shuf_mask(dx[1])), px, mn, mx, p0, v_pri, v_psh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[2], cdef_u16_shuf_mask(dx[2])), px, mn, mx, p1, v_pri, v_psh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[3], cdef_u16_shuf_mask(dx[3])), px, mn, mx, p1, v_pri, v_psh, 1);
        } else {
            CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[0], cdef_u16_shuf_mask(dx[0])), px, mn, mx, p0, v_pri, v_psh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[1], cdef_u16_shuf_mask(dx[1])), px, mn, mx, p0, v_pri, v_psh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[2], cdef_u16_shuf_mask(dx[2])), px, mn, mx, p1, v_pri, v_psh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[3], cdef_u16_shuf_mask(dx[3])), px, mn, mx, p1, v_pri, v_psh, 0);
        }
        __m256i wp0 = (ptap == 4) ? _mm256_slli_epi16(p0, 2) : _mm256_add_epi16(_mm256_slli_epi16(p0, 1), p0);
        __m256i wp1 = (pk1 == 2) ? _mm256_slli_epi16(p1, 1) : _mm256_add_epi16(_mm256_slli_epi16(p1, 1), p1);
        sum = _mm256_add_epi16(wp0, wp1);
    }
    if (sec) {
        __m256i s0 = v_zero, s1 = v_zero;
        if (both) {
            for (int i = 0; i < 4; i++) {
                CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[4 + i], cdef_u16_shuf_mask(dx[4 + i])), px, mn, mx, s0, v_sec, v_ssh, 1);
            }
            for (int i = 4; i < 8; i++) {
                CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[4 + i], cdef_u16_shuf_mask(dx[4 + i])), px, mn, mx, s1, v_sec, v_ssh, 1);
            }
        } else {
            for (int i = 0; i < 4; i++) {
                CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[4 + i], cdef_u16_shuf_mask(dx[4 + i])), px, mn, mx, s0, v_sec, v_ssh, 0);
            }
            for (int i = 4; i < 8; i++) {
                CDEF_TAP_ACC_256(CDEF_U16_PACK4X4(rows, 2 + dy[4 + i], cdef_u16_shuf_mask(dx[4 + i])), px, mn, mx, s1, v_sec, v_ssh, 0);
            }
        }
        sum = _mm256_add_epi16(sum, _mm256_add_epi16(_mm256_slli_epi16(s0, 1), s1));
    }
    __m256i sign_fix = _mm256_cmpgt_epi16(v_zero, sum);
    __m256i adj = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum, sign_fix), v_eight), 4);
    __m256i out = _mm256_add_epi16(px, adj);
    if (both) out = _mm256_min_epi16(_mm256_max_epi16(out, mn), mx);
    out = _mm256_min_epi16(_mm256_max_epi16(out, v_zero), v_maxpx);
    __m128i o01 = _mm256_castsi256_si128(out);
    __m128i o23 = _mm256_extracti128_si256(out, 1);
    _mm_storel_epi64((__m128i *)(dst + 0 * dst_stride), o01);
    if (max_h > 1) _mm_storel_epi64((__m128i *)(dst + 1 * dst_stride), _mm_srli_si128(o01, 8));
    if (max_h > 2) _mm_storel_epi64((__m128i *)(dst + 2 * dst_stride), o23);
    if (max_h > 3) _mm_storel_epi64((__m128i *)(dst + 3 * dst_stride), _mm_srli_si128(o23, 8));
}

KTV_TARGET_AVX2 static void cdef_filter_8x8_u16_interior_avx2(
    uint16_t *dst, const uint16_t *pre, int64_t dst_stride, int64_t pre_stride,
    int32_t max_w, int32_t max_h, int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap, int32_t max_px) {
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_pri = _mm256_set1_epi16((int16_t)pri);
    const __m256i v_sec = _mm256_set1_epi16((int16_t)sec);
    const __m256i v_eight = _mm256_set1_epi16(8);
    const __m256i v_maxpx = _mm256_set1_epi16((int16_t)max_px);
    const __m128i v_psh = _mm_cvtsi32_si128(psh);
    const __m128i v_ssh = _mm_cvtsi32_si128(ssh);
    int64_t p_offs[12];
    cdef_offs_to_stride_tbl(dir, pre_stride, p_offs);
    const int both = pri && sec;
    const int pk1 = (ptap & 3) | 2;

    for (int32_t row = 0; row < max_h; row += 2) {
        const uint16_t *pr0 = pre + row * pre_stride;
        const uint16_t *pr1 = (row + 1 < max_h) ? pr0 + pre_stride : pr0;
        __m256i px = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)pr1), _mm_loadu_si128((const __m128i *)pr0));
        __m256i sum = v_zero, mn = px, mx = px;
        if (pri) {
            __m256i p0 = v_zero, p1 = v_zero;
            if (both) {
                CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[0])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[0]))), px, mn, mx, p0, v_pri, v_psh, 1);
                CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[1])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[1]))), px, mn, mx, p0, v_pri, v_psh, 1);
                CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[2])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[2]))), px, mn, mx, p1, v_pri, v_psh, 1);
                CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[3])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[3]))), px, mn, mx, p1, v_pri, v_psh, 1);
            } else {
                CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[0])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[0]))), px, mn, mx, p0, v_pri, v_psh, 0);
                CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[1])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[1]))), px, mn, mx, p0, v_pri, v_psh, 0);
                CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[2])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[2]))), px, mn, mx, p1, v_pri, v_psh, 0);
                CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[3])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[3]))), px, mn, mx, p1, v_pri, v_psh, 0);
            }
            __m256i wp0 = (ptap == 4) ? _mm256_slli_epi16(p0, 2) : _mm256_add_epi16(_mm256_slli_epi16(p0, 1), p0);
            __m256i wp1 = (pk1 == 2) ? _mm256_slli_epi16(p1, 1) : _mm256_add_epi16(_mm256_slli_epi16(p1, 1), p1);
            sum = _mm256_add_epi16(wp0, wp1);
        }
        if (sec) {
            __m256i s0 = v_zero, s1 = v_zero;
            if (both) {
                for (int i = 0; i < 4; i++) {
                    CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[4 + i])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[4 + i]))), px, mn, mx, s0, v_sec, v_ssh, 1);
                }
                for (int i = 4; i < 8; i++) {
                    CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[4 + i])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[4 + i]))), px, mn, mx, s1, v_sec, v_ssh, 1);
                }
            } else {
                for (int i = 0; i < 4; i++) {
                    CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[4 + i])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[4 + i]))), px, mn, mx, s0, v_sec, v_ssh, 0);
                }
                for (int i = 4; i < 8; i++) {
                    CDEF_TAP_ACC_256(_mm256_set_m128i(_mm_loadu_si128((const __m128i *)(pr1 + p_offs[4 + i])), _mm_loadu_si128((const __m128i *)(pr0 + p_offs[4 + i]))), px, mn, mx, s1, v_sec, v_ssh, 0);
                }
            }
            sum = _mm256_add_epi16(sum, _mm256_add_epi16(_mm256_slli_epi16(s0, 1), s1));
        }
        __m256i sign_fix = _mm256_cmpgt_epi16(v_zero, sum);
        __m256i adj = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum, sign_fix), v_eight), 4);
        __m256i out = _mm256_add_epi16(px, adj);
        if (both) out = _mm256_min_epi16(_mm256_max_epi16(out, mn), mx);
        out = _mm256_min_epi16(_mm256_max_epi16(out, v_zero), v_maxpx);
        uint16_t *dr0 = dst + row * dst_stride;
        if (max_w == 8) {
            _mm_storeu_si128((__m128i *)dr0, _mm256_castsi256_si128(out));
            if (row + 1 < max_h) _mm_storeu_si128((__m128i *)(dr0 + dst_stride), _mm256_extracti128_si256(out, 1));
        } else {
            _mm_storel_epi64((__m128i *)dr0, _mm256_castsi256_si128(out));
            if (row + 1 < max_h) _mm_storel_epi64((__m128i *)(dr0 + dst_stride), _mm256_extracti128_si256(out, 1));
        }
    }
}

KTV_TARGET_AVX2 static void cdef_filter_8x8_u16_avx2(
    uint16_t *dst, int64_t stride, const int16_t *tmp,
    int32_t max_w, int32_t max_h, int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap, int32_t max_px) {
    const __m256i v_neg1 = _mm256_set1_epi16(-1);
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_pri = _mm256_set1_epi16((int16_t)pri);
    const __m256i v_sec = _mm256_set1_epi16((int16_t)sec);
    const __m256i v_eight = _mm256_set1_epi16(8);
    const __m256i v_maxpx = _mm256_set1_epi16((int16_t)max_px);
    const __m128i v_psh = _mm_cvtsi32_si128(psh);
    const __m128i v_ssh = _mm_cvtsi32_si128(ssh);
    int32_t offs[12] = {0};
    __m256i wts[6];
    cdef_compute_offs(dir, pri, sec, ptap, offs, wts);

    for (int32_t row = 0; row < max_h; row += 2) {
        const int16_t *tr0 = tmp + (row + 2) * 12 + 2;
        const int16_t *tr1 = (row + 1 < max_h) ? tr0 + 12 : tr0;
        __m256i px = _mm256_set_m128i(_mm_loadu_si128((const __m128i *)tr1), _mm_loadu_si128((const __m128i *)tr0));
        __m256i sum = v_zero, mn = px, mx = px;
        if (pri) {
            for (int i = 0; i < 4; i++) {
                CDEF_TAP_CONSTRAIN_256(
                    _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(tr1 + offs[i])), _mm_loadu_si128((const __m128i *)(tr0 + offs[i]))),
                    px, mn, mx, sum, v_pri, v_psh, wts[i >> 1], v_zero, v_neg1, 1);
            }
        }
        if (sec) {
            for (int i = 0; i < 8; i++) {
                CDEF_TAP_CONSTRAIN_256(
                    _mm256_set_m128i(_mm_loadu_si128((const __m128i *)(tr1 + offs[4 + i])), _mm_loadu_si128((const __m128i *)(tr0 + offs[4 + i]))),
                    px, mn, mx, sum, v_sec, v_ssh, wts[2 + (i >> 2)], v_zero, v_neg1, 1);
            }
        }
        __m256i sign_fix = _mm256_cmpgt_epi16(v_zero, sum);
        __m256i adj = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum, sign_fix), v_eight), 4);
        __m256i out = _mm256_add_epi16(px, adj);
        if (pri && sec) out = _mm256_min_epi16(_mm256_max_epi16(out, mn), mx);
        out = _mm256_min_epi16(_mm256_max_epi16(out, v_zero), v_maxpx);
        uint16_t *dr0 = dst + row * stride;
        if (max_w == 8) {
            _mm_storeu_si128((__m128i *)dr0, _mm256_castsi256_si128(out));
            if (row + 1 < max_h) _mm_storeu_si128((__m128i *)(dr0 + stride), _mm256_extracti128_si256(out, 1));
        } else if (max_w == 4) {
            _mm_storel_epi64((__m128i *)dr0, _mm256_castsi256_si128(out));
            if (row + 1 < max_h) _mm_storel_epi64((__m128i *)(dr0 + stride), _mm256_extracti128_si256(out, 1));
        } else {
            int16_t tmp_out[16];
            _mm256_storeu_si256((__m256i *)tmp_out, out);
            for (int32_t col = 0; col < max_w; col++) dr0[col] = (uint16_t)tmp_out[col];
            if (row + 1 < max_h) {
                uint16_t *dr1 = dr0 + stride;
                for (int32_t col = 0; col < max_w; col++) dr1[col] = (uint16_t)tmp_out[8 + col];
            }
        }
    }
}
#endif

static void cdef_filter_8x8_u16_scalar(
    uint16_t *dst, const uint16_t *pre, int64_t stride, const int16_t *tmp,
    int32_t max_w, int32_t max_h, int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap, int32_t max_px) {
    for (int32_t row = 0; row < max_h; row++) {
        const uint16_t *pr = pre + row * stride;
        uint16_t *dr = dst + row * stride;
        const int16_t *tr = tmp + (row + 2) * 12 + 2;
        for (int32_t col = 0; col < max_w; col++) {
            int32_t px = (int32_t)pr[col];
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
            if (pri && sec) {
                dr[col] = (uint16_t)av1_iclip(av1_iclip(px + ((8 + sum - (sum < 0 ? 1 : 0)) >> 4), mn, mx), 0, max_px);
            } else {
                dr[col] = (uint16_t)av1_iclip(px + ((8 + sum - (sum < 0 ? 1 : 0)) >> 4), 0, max_px);
            }
        }
    }
}

static void av1_cdef_filter_block_u16_rows_ps(
    uint16_t *dst_base, const uint16_t *pre_base, int64_t dst_stride, int64_t pre_stride,
    int32_t dx0, int32_t px0, int32_t dy0, int32_t py0, int32_t bw, int32_t bh,
    int32_t pw, int32_t pre_pw, int32_t dph, int32_t pph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping, int32_t bd_min8, int32_t max_px, int32_t simd_avx2) {
    if (pri == 0 && sec == 0) return;
    int32_t max_h = av1_imin(bh, dph - dy0);
    int32_t max_w = av1_imin(bw, pw - dx0);
    if (max_w <= 0 || max_h <= 0) return;
    int32_t psh = 0, ssh = 0;
    if (pri > 0) { int l2 = 31 - __builtin_clz((uint32_t)pri); psh = av1_imax(0, damping - l2); }
    if (sec > 0) { int l2 = 31 - __builtin_clz((uint32_t)sec); ssh = av1_imax(0, damping - l2); }
    int32_t ptap = 4 - ((pri >> (uint32_t)bd_min8) & 1);
#if KTV_X86
    const int use_avx2 = simd_avx2 && max_px <= 1023 && pri <= 32767 && sec <= 32767;
    if (use_avx2 && max_w == 4 && max_h <= 4 &&
        px0 >= 2 && px0 + 6 <= pre_pw && py0 >= 2 && py0 + max_h + 2 <= pph) {
        cdef_filter_4x4_u16_fast_avx2(
            dst_base + (int64_t)dy0 * dst_stride + dx0, pre_base + (int64_t)py0 * pre_stride + px0,
            dst_stride, pre_stride, max_h, pri, sec, dir, psh, ssh, ptap, max_px);
        return;
    }
    if (use_avx2 && (max_w == 8 || max_w == 4) &&
        px0 >= 2 && px0 + 10 <= pre_pw && py0 >= 2 && py0 + max_h + 2 <= pph) {
        cdef_filter_8x8_u16_interior_avx2(
            dst_base + (int64_t)dy0 * dst_stride + dx0, pre_base + (int64_t)py0 * pre_stride + px0,
            dst_stride, pre_stride, max_w, max_h, pri, sec, dir, psh, ssh, ptap, max_px);
        return;
    }
#endif
    int16_t tmp[144];
    for (int32_t r = -2; r < bh + 2; r++) {
        int32_t sy = py0 + r;
        int16_t *tr = tmp + (r + 2) * 12;
        if (sy < 0 || sy >= pph) {
            for (int32_t c = 0; c < 12; c++) tr[c] = -32768;
        } else {
            const uint16_t *sr = pre_base + (int64_t)sy * pre_stride;
            for (int32_t c = -2; c < 10; c++) {
                int32_t sx = px0 + c;
                tr[c + 2] = (c < bw + 2 && sx >= 0 && sx < pre_pw) ? (int16_t)(sr[sx] & 0x7fffu) : -32768;
            }
        }
    }
#if KTV_X86
    if (use_avx2) {
        cdef_filter_8x8_u16_avx2(dst_base + (int64_t)dy0 * dst_stride + dx0, dst_stride, tmp,
                                 max_w, max_h, pri, sec, dir, psh, ssh, ptap, max_px);
        return;
    }
#else
    (void)simd_avx2;
#endif
    for (int32_t row = 0; row < max_h; row++) {
        const uint16_t *pr = pre_base + (int64_t)(py0 + row) * pre_stride + px0;
        uint16_t *dr = dst_base + (int64_t)(dy0 + row) * dst_stride + dx0;
        const int16_t *tr = tmp + (row + 2) * 12 + 2;
        for (int32_t col = 0; col < max_w; col++) {
            int32_t px = (int32_t)pr[col];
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
            if (pri && sec) {
                dr[col] = (uint16_t)av1_iclip(av1_iclip(px + ((8 + sum - (sum < 0 ? 1 : 0)) >> 4), mn, mx), 0, max_px);
            } else {
                dr[col] = (uint16_t)av1_iclip(px + ((8 + sum - (sum < 0 ? 1 : 0)) >> 4), 0, max_px);
            }
        }
    }
}

static void av1_cdef_filter_block_u16_rows(
    uint16_t *dst_base, const uint16_t *pre_base, int64_t stride,
    int32_t x0, int32_t dy0, int32_t py0, int32_t bw, int32_t bh,
    int32_t pw, int32_t dph, int32_t pph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping, int32_t bd_min8, int32_t max_px, int32_t simd_avx2) {
    av1_cdef_filter_block_u16_rows_ps(dst_base, pre_base, stride, stride, x0, x0, dy0, py0, bw, bh, pw, pw, dph, pph, pri, sec, dir, damping, bd_min8, max_px, simd_avx2);
}

static void av1_cdef_filter_block_u16_fast(
    uint16_t *dst_base, const uint16_t *pre_base, int64_t stride,
    int32_t x0, int32_t y0, int32_t bw, int32_t bh, int32_t pw, int32_t ph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping, int32_t bd_min8, int32_t max_px, int32_t simd_avx2) {
    av1_cdef_filter_block_u16_rows(dst_base, pre_base, stride, x0, y0, y0, bw, bh, pw, ph, ph, pri, sec, dir, damping, bd_min8, max_px, simd_avx2);
}

void ktv_av1_cdef_filter_block_u16(
    ktv_u16_rw dst, ktv_u16_ro pre, int64_t stride,
    int32_t x0, int32_t y0, int32_t bw, int32_t bh, int32_t pw, int32_t ph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping, int32_t bd_min8, int32_t max_px) {
    if (!dst.data || !pre.data || (pri == 0 && sec == 0)) return;
    if (bw <= 0 || bw > 8 || bh <= 0 || bh > 8 || pw <= 0 || ph <= 0) return;
    if (x0 < 0 || y0 < 0 || x0 >= pw || y0 >= ph || dir < 0 || dir >= 8 ||
        damping < 0 || damping > 31 || bd_min8 < 0 || bd_min8 > 8 || max_px < 0) return;
    if (!ktv_plane_bounds_ok(dst.len, 0, stride, pw, ph) || !ktv_plane_bounds_ok(pre.len, 0, stride, pw, ph)) return;
    int32_t simd_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    av1_cdef_filter_block_u16_fast(dst.data, pre.data, stride, x0, y0, bw, bh, pw, ph, pri, sec, dir, damping, bd_min8, max_px, simd_avx2);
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

static inline int32_t lf_mask_ok_u16_c(const uint16_t *buf, int64_t off, int64_t step, int32_t lim, int32_t blim, int32_t wd) {
    int32_t p1 = buf[off - 2 * step], p0 = buf[off - step], q0 = buf[off], q1 = buf[off + step];
    if (av1_iabs(p1 - p0) > blim || av1_iabs(q1 - q0) > blim || (av1_iabs(p0 - q0) * 2 + (av1_iabs(p1 - q1) >> 1)) > lim) return 0;
    if (wd <= 4) return 1;
    if (av1_iabs(buf[off - 3 * step] - p1) > blim || av1_iabs(buf[off + 2 * step] - q1) > blim) return 0;
    if (wd <= 6) return 1;
    return av1_iabs(buf[off - 4 * step] - buf[off - 3 * step]) <= blim &&
           av1_iabs(buf[off + 3 * step] - buf[off + 2 * step]) <= blim;
}

static inline int32_t lf_flat8in_u16_c(const uint16_t *buf, int64_t off, int64_t step, int32_t wd, int32_t f_scale) {
    if (wd < 6) return 0;
    int32_t p0 = buf[off - step], q0 = buf[off];
    for (int k = 1; k <= 2; k++) {
        if (av1_iabs(buf[off - (k + 1) * step] - p0) > f_scale || av1_iabs(buf[off + k * step] - q0) > f_scale) return 0;
    }
    if (wd < 8) return 1;
    return av1_iabs(buf[off - 4 * step] - p0) <= f_scale && av1_iabs(buf[off + 3 * step] - q0) <= f_scale;
}

static inline int32_t lf_flat8out_u16_c(const uint16_t *buf, int64_t off, int64_t step, int32_t f_scale) {
    int32_t p0 = buf[off - step], q0 = buf[off];
    for (int k = 4; k <= 6; k++) {
        if (av1_iabs(buf[off - (k + 1) * step] - p0) > f_scale || av1_iabs(buf[off + k * step] - q0) > f_scale) return 0;
    }
    return 1;
}

static void lf_edge_u16_scalar(
    uint16_t *buf, int64_t off, int64_t sa, int64_t sb,
    int32_t e, int32_t i, int32_t h, int32_t wd, int32_t f_scale, int32_t max_px) {
    int32_t diff_lim = 128 * f_scale;
    for (int64_t idx = 0; idx < 4; idx++) {
        int64_t o = off + idx * sa;
        if (!lf_mask_ok_u16_c(buf, o, sb, e, i, wd)) continue;
        int32_t fl_in = lf_flat8in_u16_c(buf, o, sb, wd, f_scale);
        if (wd >= 16 && fl_in && lf_flat8out_u16_c(buf, o, sb, f_scale)) {
            int32_t p6 = buf[o - 7 * sb], p5 = buf[o - 6 * sb], p4 = buf[o - 5 * sb];
            int32_t p3 = buf[o - 4 * sb], p2 = buf[o - 3 * sb], p1 = buf[o - 2 * sb], p0 = buf[o - sb];
            int32_t q0 = buf[o], q1 = buf[o + sb], q2 = buf[o + 2 * sb], q3 = buf[o + 3 * sb];
            int32_t q4 = buf[o + 4 * sb], q5 = buf[o + 5 * sb], q6 = buf[o + 6 * sb];
            buf[o - 6 * sb] = (uint16_t)((7 * p6 + 2 * p5 + 2 * p4 + p3 + p2 + p1 + p0 + q0 + 8) >> 4);
            buf[o - 5 * sb] = (uint16_t)((5 * p6 + 2 * p5 + 2 * p4 + 2 * p3 + p2 + p1 + p0 + q0 + q1 + 8) >> 4);
            buf[o - 4 * sb] = (uint16_t)((4 * p6 + p5 + 2 * p4 + 2 * p3 + 2 * p2 + p1 + p0 + q0 + q1 + q2 + 8) >> 4);
            buf[o - 3 * sb] = (uint16_t)((3 * p6 + p5 + p4 + 2 * p3 + 2 * p2 + 2 * p1 + p0 + q0 + q1 + q2 + q3 + 8) >> 4);
            buf[o - 2 * sb] = (uint16_t)((2 * p6 + p5 + p4 + p3 + 2 * p2 + 2 * p1 + 2 * p0 + q0 + q1 + q2 + q3 + q4 + 8) >> 4);
            buf[o - sb] = (uint16_t)((p6 + p5 + p4 + p3 + p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + q2 + q3 + q4 + q5 + 8) >> 4);
            buf[o] = (uint16_t)((p5 + p4 + p3 + p2 + p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + q3 + q4 + q5 + q6 + 8) >> 4);
            buf[o + sb] = (uint16_t)((p4 + p3 + p2 + p1 + p0 + 2 * q0 + 2 * q1 + 2 * q2 + q3 + q4 + q5 + 2 * q6 + 8) >> 4);
            buf[o + 2 * sb] = (uint16_t)((p3 + p2 + p1 + p0 + q0 + 2 * q1 + 2 * q2 + 2 * q3 + q4 + q5 + 3 * q6 + 8) >> 4);
            buf[o + 3 * sb] = (uint16_t)((p2 + p1 + p0 + q0 + q1 + 2 * q2 + 2 * q3 + 2 * q4 + q5 + 4 * q6 + 8) >> 4);
            buf[o + 4 * sb] = (uint16_t)((p1 + p0 + q0 + q1 + q2 + 2 * q3 + 2 * q4 + 2 * q5 + 5 * q6 + 8) >> 4);
            buf[o + 5 * sb] = (uint16_t)((p0 + q0 + q1 + q2 + q3 + 2 * q4 + 2 * q5 + 7 * q6 + 8) >> 4);
        } else if (wd >= 8 && fl_in) {
            int32_t p3 = buf[o - 4 * sb], p2 = buf[o - 3 * sb], p1 = buf[o - 2 * sb], p0 = buf[o - sb];
            int32_t q0 = buf[o], q1 = buf[o + sb], q2 = buf[o + 2 * sb], q3 = buf[o + 3 * sb];
            buf[o - 3 * sb] = (uint16_t)((3 * p3 + 2 * p2 + p1 + p0 + q0 + 4) >> 3);
            buf[o - 2 * sb] = (uint16_t)((2 * p3 + p2 + 2 * p1 + p0 + q0 + q1 + 4) >> 3);
            buf[o - sb] = (uint16_t)((p3 + p2 + p1 + 2 * p0 + q0 + q1 + q2 + 4) >> 3);
            buf[o] = (uint16_t)((p2 + p1 + p0 + 2 * q0 + q1 + q2 + q3 + 4) >> 3);
            buf[o + sb] = (uint16_t)((p1 + p0 + q0 + 2 * q1 + q2 + 2 * q3 + 4) >> 3);
            buf[o + 2 * sb] = (uint16_t)((p0 + q0 + q1 + 2 * q2 + 3 * q3 + 4) >> 3);
        } else if (wd == 6 && fl_in) {
            int32_t p2 = buf[o - 3 * sb], p1 = buf[o - 2 * sb], p0 = buf[o - sb];
            int32_t q0 = buf[o], q1 = buf[o + sb], q2 = buf[o + 2 * sb];
            buf[o - 2 * sb] = (uint16_t)((3 * p2 + 2 * p1 + 2 * p0 + q0 + 4) >> 3);
            buf[o - sb] = (uint16_t)((p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + 4) >> 3);
            buf[o] = (uint16_t)((p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + 4) >> 3);
            buf[o + sb] = (uint16_t)((p0 + 2 * q0 + 2 * q1 + 3 * q2 + 4) >> 3);
        } else {
            int32_t p1 = buf[o - 2 * sb], p0 = buf[o - sb], q0 = buf[o], q1 = buf[o + sb];
            int32_t hev = av1_iabs(p1 - p0) > h || av1_iabs(q1 - q0) > h;
            int32_t f = hev ? av1_iclip(p1 - q1, -diff_lim, diff_lim - 1) : 0;
            f = av1_iclip(3 * (q0 - p0) + f, -diff_lim, diff_lim - 1);
            int32_t f1 = av1_imin(f + 4, diff_lim - 1) >> 3;
            int32_t f2 = av1_imin(f + 3, diff_lim - 1) >> 3;
            buf[o - sb] = (uint16_t)av1_iclip(p0 + f2, 0, max_px);
            buf[o] = (uint16_t)av1_iclip(q0 - f1, 0, max_px);
            if (!hev) {
                int32_t fo = (f1 + 1) >> 1;
                buf[o - 2 * sb] = (uint16_t)av1_iclip(p1 + fo, 0, max_px);
                buf[o + sb] = (uint16_t)av1_iclip(q1 - fo, 0, max_px);
            }
        }
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void lf_edge_u16_avx2_core(
    uint16_t *buf, int64_t off, int64_t sa, int64_t sb,
    int32_t e, int32_t i, int32_t h, int32_t wd, int32_t f_scale, int32_t max_px) {
    __m128i p3, p2, p1, p0, q0, q1, q2, q3;
    __m128i p6 = _mm_setzero_si128(), p5 = p6, p4 = p6, q4 = p6, q5 = p6, q6 = p6;
    if (sa == 1) {
        p1 = _mm_loadl_epi64((const __m128i *)(buf + off - 2 * sb));
        p0 = _mm_loadl_epi64((const __m128i *)(buf + off - sb));
        q0 = _mm_loadl_epi64((const __m128i *)(buf + off));
        q1 = _mm_loadl_epi64((const __m128i *)(buf + off + sb));
        p2 = (wd > 4) ? _mm_loadl_epi64((const __m128i *)(buf + off - 3 * sb)) : _mm_setzero_si128();
        q2 = (wd > 4) ? _mm_loadl_epi64((const __m128i *)(buf + off + 2 * sb)) : _mm_setzero_si128();
        p3 = (wd > 6) ? _mm_loadl_epi64((const __m128i *)(buf + off - 4 * sb)) : _mm_setzero_si128();
        q3 = (wd > 6) ? _mm_loadl_epi64((const __m128i *)(buf + off + 3 * sb)) : _mm_setzero_si128();
    } else {
        __m128i r0 = _mm_loadu_si128((const __m128i *)(buf + off + 0 * sa - 4));
        __m128i r1 = _mm_loadu_si128((const __m128i *)(buf + off + 1 * sa - 4));
        __m128i r2 = _mm_loadu_si128((const __m128i *)(buf + off + 2 * sa - 4));
        __m128i r3 = _mm_loadu_si128((const __m128i *)(buf + off + 3 * sa - 4));
        __m128i lo01 = _mm_unpacklo_epi16(r0, r1);
        __m128i lo23 = _mm_unpacklo_epi16(r2, r3);
        __m128i hi01 = _mm_unpackhi_epi16(r0, r1);
        __m128i hi23 = _mm_unpackhi_epi16(r2, r3);
        p3 = _mm_unpacklo_epi32(lo01, lo23);
        p2 = _mm_srli_si128(p3, 8);
        p1 = _mm_unpackhi_epi32(lo01, lo23);
        p0 = _mm_srli_si128(p1, 8);
        q0 = _mm_unpacklo_epi32(hi01, hi23);
        q1 = _mm_srli_si128(q0, 8);
        q2 = _mm_unpackhi_epi32(hi01, hi23);
        q3 = _mm_srli_si128(q2, 8);
    }

    const __m128i v_blim = _mm_set1_epi16((int16_t)i);
    const __m128i v_elim = _mm_set1_epi16((int16_t)e);
    __m128i bad = _mm_or_si128(
        _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p1, p0)), v_blim),
        _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q1, q0)), v_blim));
    __m128i d0 = _mm_abs_epi16(_mm_sub_epi16(p0, q0));
    __m128i d1 = _mm_abs_epi16(_mm_sub_epi16(p1, q1));
    __m128i elim_chk = _mm_add_epi16(_mm_add_epi16(d0, d0), _mm_srai_epi16(d1, 1));
    bad = _mm_or_si128(bad, _mm_cmpgt_epi16(elim_chk, v_elim));
    if (wd > 4) {
        bad = _mm_or_si128(bad, _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p2, p1)), v_blim));
        bad = _mm_or_si128(bad, _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q2, q1)), v_blim));
        if (wd > 6) {
            bad = _mm_or_si128(bad, _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p3, p2)), v_blim));
            bad = _mm_or_si128(bad, _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q3, q2)), v_blim));
        }
    }
    __m128i ok = _mm_xor_si128(bad, _mm_set1_epi16(-1));
    if ((_mm_movemask_epi8(ok) & 0xff) == 0) return;

    __m128i v_fscale = _mm_set1_epi16((int16_t)f_scale);
    __m128i fl_in = _mm_setzero_si128();
    if (wd >= 6) {
        __m128i bfl = _mm_or_si128(
            _mm_or_si128(_mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p1, p0)), v_fscale),
                         _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q1, q0)), v_fscale)),
            _mm_or_si128(_mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p2, p0)), v_fscale),
                         _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q2, q0)), v_fscale)));
        if (wd >= 8) {
            bfl = _mm_or_si128(bfl, _mm_or_si128(
                _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p3, p0)), v_fscale),
                _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q3, q0)), v_fscale)));
        }
        fl_in = _mm_and_si128(ok, _mm_xor_si128(bfl, _mm_set1_epi16(-1)));
    }
    __m128i fl_out = _mm_setzero_si128();
    if (wd >= 16 && (_mm_movemask_epi8(fl_in) & 0xff) != 0) {
        if (sa == 1) {
            p4 = _mm_loadl_epi64((const __m128i *)(buf + off - 5 * sb));
            p5 = _mm_loadl_epi64((const __m128i *)(buf + off - 6 * sb));
            p6 = _mm_loadl_epi64((const __m128i *)(buf + off - 7 * sb));
            q4 = _mm_loadl_epi64((const __m128i *)(buf + off + 4 * sb));
            q5 = _mm_loadl_epi64((const __m128i *)(buf + off + 5 * sb));
            q6 = _mm_loadl_epi64((const __m128i *)(buf + off + 6 * sb));
        } else {
            __m128i l0 = _mm_loadl_epi64((const __m128i *)(buf + off + 0 * sa - 7));
            __m128i l1 = _mm_loadl_epi64((const __m128i *)(buf + off + 1 * sa - 7));
            __m128i l2 = _mm_loadl_epi64((const __m128i *)(buf + off + 2 * sa - 7));
            __m128i l3 = _mm_loadl_epi64((const __m128i *)(buf + off + 3 * sa - 7));
            __m128i l01 = _mm_unpacklo_epi16(l0, l1), l23 = _mm_unpacklo_epi16(l2, l3);
            p6 = _mm_unpacklo_epi32(l01, l23);
            p5 = _mm_srli_si128(p6, 8);
            p4 = _mm_unpackhi_epi32(l01, l23);
            __m128i g0 = _mm_loadl_epi64((const __m128i *)(buf + off + 0 * sa + 4));
            __m128i g1 = _mm_loadl_epi64((const __m128i *)(buf + off + 1 * sa + 4));
            __m128i g2 = _mm_loadl_epi64((const __m128i *)(buf + off + 2 * sa + 4));
            __m128i g3 = _mm_loadl_epi64((const __m128i *)(buf + off + 3 * sa + 4));
            __m128i g01 = _mm_unpacklo_epi16(g0, g1), g23 = _mm_unpacklo_epi16(g2, g3);
            q4 = _mm_unpacklo_epi32(g01, g23);
            q5 = _mm_srli_si128(q4, 8);
            q6 = _mm_unpackhi_epi32(g01, g23);
        }
        __m128i bout = _mm_or_si128(
            _mm_or_si128(_mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p4, p0)), v_fscale),
                         _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q4, q0)), v_fscale)),
            _mm_or_si128(
                _mm_or_si128(_mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p5, p0)), v_fscale),
                             _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q5, q0)), v_fscale)),
                _mm_or_si128(_mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p6, p0)), v_fscale),
                             _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q6, q0)), v_fscale))));
        fl_out = _mm_and_si128(fl_in, _mm_xor_si128(bout, _mm_set1_epi16(-1)));
    }

    const __m128i v_zero = _mm_setzero_si128();
    const __m128i v_maxpx = _mm_set1_epi16((int16_t)max_px);
    const __m128i v_hlim = _mm_set1_epi16((int16_t)h);
    const __m128i v_dlo = _mm_set1_epi16((int16_t)(-128 * f_scale));
    const __m128i v_dhi = _mm_set1_epi16((int16_t)(128 * f_scale - 1));
    const __m128i v_three = _mm_set1_epi16(3);
    const __m128i v_four = _mm_set1_epi16(4);
    const __m128i v_one = _mm_set1_epi16(1);

    // 4-tap path for all lanes
    __m128i hev = _mm_or_si128(
        _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(p1, p0)), v_hlim),
        _mm_cmpgt_epi16(_mm_abs_epi16(_mm_sub_epi16(q1, q0)), v_hlim));
    __m128i f_hev = _mm_min_epi16(_mm_max_epi16(_mm_sub_epi16(p1, q1), v_dlo), v_dhi);
    __m128i f = _mm_and_si128(hev, f_hev);
    __m128i qm = _mm_sub_epi16(q0, p0);
    f = _mm_add_epi16(_mm_add_epi16(qm, _mm_add_epi16(qm, qm)), f);
    f = _mm_min_epi16(_mm_max_epi16(f, v_dlo), v_dhi);
    __m128i f1 = _mm_srai_epi16(_mm_min_epi16(_mm_add_epi16(f, v_four), v_dhi), 3);
    __m128i f2 = _mm_srai_epi16(_mm_min_epi16(_mm_add_epi16(f, v_three), v_dhi), 3);
    __m128i np0 = _mm_min_epi16(_mm_max_epi16(_mm_add_epi16(p0, f2), v_zero), v_maxpx);
    __m128i nq0 = _mm_min_epi16(_mm_max_epi16(_mm_sub_epi16(q0, f1), v_zero), v_maxpx);
    __m128i fo = _mm_srai_epi16(_mm_add_epi16(f1, v_one), 1);
    __m128i np1 = _mm_blendv_epi8(_mm_min_epi16(_mm_max_epi16(_mm_add_epi16(p1, fo), v_zero), v_maxpx), p1, hev);
    __m128i nq1 = _mm_blendv_epi8(_mm_min_epi16(_mm_max_epi16(_mm_sub_epi16(q1, fo), v_zero), v_maxpx), q1, hev);

    __m128i out_p5 = p5, out_p4 = p4, out_p3 = p3, out_p2 = p2;
    __m128i out_p1 = _mm_blendv_epi8(p1, np1, ok);
    __m128i out_p0 = _mm_blendv_epi8(p0, np0, ok);
    __m128i out_q0 = _mm_blendv_epi8(q0, nq0, ok);
    __m128i out_q1 = _mm_blendv_epi8(q1, nq1, ok);
    __m128i out_q2 = q2, out_q3 = q3, out_q4 = q4, out_q5 = q5;

    if (wd == 6 && (_mm_movemask_epi8(fl_in) & 0xff) != 0) {
        __m128i s_p2 = _mm_add_epi16(p2, p2), s_p1 = _mm_add_epi16(p1, p1), s_p0 = _mm_add_epi16(p0, p0);
        __m128i s_q0 = _mm_add_epi16(q0, q0), s_q1 = _mm_add_epi16(q1, q1), s_q2 = _mm_add_epi16(q2, q2);
        __m128i wp1 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(s_p2, p2), _mm_add_epi16(s_p1, s_p0)), _mm_add_epi16(q0, v_four)), 3);
        __m128i wp0 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p2, _mm_add_epi16(s_p1, s_p0)), _mm_add_epi16(_mm_add_epi16(s_q0, q1), v_four)), 3);
        __m128i wq0 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p1, _mm_add_epi16(s_p0, s_q0)), _mm_add_epi16(_mm_add_epi16(s_q1, q2), v_four)), 3);
        __m128i wq1 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p0, _mm_add_epi16(s_q0, s_q1)), _mm_add_epi16(_mm_add_epi16(s_q2, q2), v_four)), 3);
        out_p1 = _mm_blendv_epi8(out_p1, wp1, fl_in);
        out_p0 = _mm_blendv_epi8(out_p0, wp0, fl_in);
        out_q0 = _mm_blendv_epi8(out_q0, wq0, fl_in);
        out_q1 = _mm_blendv_epi8(out_q1, wq1, fl_in);
    } else if (wd >= 8 && (_mm_movemask_epi8(fl_in) & 0xff) != 0) {
        __m128i wp2 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_mullo_epi16(p3, v_three), _mm_add_epi16(p2, p2)), _mm_add_epi16(_mm_add_epi16(p1, p0), _mm_add_epi16(q0, v_four))), 3);
        __m128i wp1 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p3, p3), _mm_add_epi16(p2, _mm_add_epi16(p1, p1))), _mm_add_epi16(_mm_add_epi16(p0, q0), _mm_add_epi16(q1, v_four))), 3);
        __m128i wp0 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p3, p2), _mm_add_epi16(p1, _mm_add_epi16(p0, p0))), _mm_add_epi16(_mm_add_epi16(q0, q1), _mm_add_epi16(q2, v_four))), 3);
        __m128i wq0 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p2, p1), _mm_add_epi16(p0, _mm_add_epi16(q0, q0))), _mm_add_epi16(_mm_add_epi16(q1, q2), _mm_add_epi16(q3, v_four))), 3);
        __m128i wq1 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p1, p0), _mm_add_epi16(q0, _mm_add_epi16(q1, q1))), _mm_add_epi16(_mm_add_epi16(q2, _mm_add_epi16(q3, q3)), v_four)), 3);
        __m128i wq2 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p0, _mm_add_epi16(q0, q1)), _mm_add_epi16(_mm_add_epi16(q2, q2), _mm_add_epi16(_mm_mullo_epi16(q3, v_three), v_four))), 3);
        out_p2 = _mm_blendv_epi8(out_p2, wp2, fl_in);
        out_p1 = _mm_blendv_epi8(out_p1, wp1, fl_in);
        out_p0 = _mm_blendv_epi8(out_p0, wp0, fl_in);
        out_q0 = _mm_blendv_epi8(out_q0, wq0, fl_in);
        out_q1 = _mm_blendv_epi8(out_q1, wq1, fl_in);
        out_q2 = _mm_blendv_epi8(out_q2, wq2, fl_in);
    }

    int32_t out_mask = (_mm_movemask_epi8(fl_out) & 0xff);
    if (wd >= 16 && out_mask != 0) {
        const __m128i v_eight = _mm_set1_epi16(8);
        __m128i p6_2 = _mm_add_epi16(p6, p6), p6_3 = _mm_add_epi16(p6_2, p6), p6_4 = _mm_add_epi16(p6_2, p6_2);
        __m128i p6_5 = _mm_add_epi16(p6_4, p6), p6_7 = _mm_add_epi16(p6_4, p6_3);
        __m128i q6_2 = _mm_add_epi16(q6, q6), q6_3 = _mm_add_epi16(q6_2, q6), q6_4 = _mm_add_epi16(q6_2, q6_2);
        __m128i q6_5 = _mm_add_epi16(q6_4, q6), q6_7 = _mm_add_epi16(q6_4, q6_3);
        __m128i base = _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p5, p4), _mm_add_epi16(p3, p2)),
                                     _mm_add_epi16(_mm_add_epi16(p1, p0), _mm_add_epi16(q0, v_eight)));
        __m128i xp5 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p6_7, _mm_add_epi16(p5, p4)), base), 4);
        base = _mm_add_epi16(base, q1);
        __m128i xp4 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p6_5, _mm_add_epi16(p5, _mm_add_epi16(p4, p3))), base), 4);
        base = _mm_add_epi16(_mm_sub_epi16(base, p5), q2);
        __m128i xp3 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p6_4, _mm_add_epi16(p5, _mm_add_epi16(p4, _mm_add_epi16(p3, p2)))), base), 4);
        base = _mm_add_epi16(_mm_sub_epi16(base, p4), q3);
        __m128i xp2 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p6_3, _mm_add_epi16(p5, _mm_add_epi16(p4, _mm_add_epi16(p3, _mm_add_epi16(p2, p1))))), base), 4);
        base = _mm_add_epi16(_mm_sub_epi16(base, p3), q4);
        __m128i xp1 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p6_2, _mm_add_epi16(p5, _mm_add_epi16(p4, _mm_add_epi16(p3, _mm_add_epi16(p2, _mm_add_epi16(p1, p0)))))), base), 4);
        base = _mm_add_epi16(_mm_sub_epi16(base, p2), q5);
        __m128i xp0 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p6, _mm_add_epi16(p5, _mm_add_epi16(p4, _mm_add_epi16(p3, _mm_add_epi16(p2, _mm_add_epi16(p1, _mm_add_epi16(p0, q0))))))), base), 4);
        base = _mm_add_epi16(_mm_sub_epi16(base, p1), q6);
        __m128i xq0 = _mm_srai_epi16(_mm_add_epi16(_mm_sub_epi16(base, p6), _mm_add_epi16(_mm_add_epi16(p0, q0), q1)), 4);
        base = _mm_sub_epi16(base, p0);
        __m128i xq1 = _mm_srai_epi16(_mm_add_epi16(_mm_sub_epi16(base, p6), _mm_add_epi16(q6, _mm_add_epi16(q0, _mm_add_epi16(q1, q2)))), 4);
        base = _mm_sub_epi16(base, q0);
        __m128i xq2 = _mm_srai_epi16(_mm_add_epi16(_mm_sub_epi16(base, p6), _mm_add_epi16(q6_2, _mm_add_epi16(q1, _mm_add_epi16(q2, q3)))), 4);
        base = _mm_sub_epi16(base, q1);
        __m128i xq3 = _mm_srai_epi16(_mm_add_epi16(_mm_sub_epi16(base, p6), _mm_add_epi16(q6_3, _mm_add_epi16(q2, _mm_add_epi16(q3, q4)))), 4);
        base = _mm_sub_epi16(base, q2);
        __m128i xq4 = _mm_srai_epi16(_mm_add_epi16(_mm_sub_epi16(base, p6), _mm_add_epi16(q6_4, _mm_add_epi16(q3, _mm_add_epi16(q4, q5)))), 4);
        base = _mm_sub_epi16(base, q3);
        __m128i xq5 = _mm_srai_epi16(_mm_add_epi16(_mm_sub_epi16(base, p6), _mm_add_epi16(q6_5, _mm_add_epi16(q4, _mm_add_epi16(q5, q6)))), 4);
        (void)xq5;
        // Exact 14-tap formulas for each tap
        xp5 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p6_7, _mm_add_epi16(p5, p5)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p4, p4), p3), _mm_add_epi16(_mm_add_epi16(p2, p1), _mm_add_epi16(_mm_add_epi16(p0, q0), v_eight)))), 4);
        xp4 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(p6_5, _mm_add_epi16(p5, p5)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p4, p4), _mm_add_epi16(p3, p3)), _mm_add_epi16(_mm_add_epi16(p2, p1), _mm_add_epi16(_mm_add_epi16(p0, q0), _mm_add_epi16(q1, v_eight))))), 4);
        xp3 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p6_4, p5), _mm_add_epi16(p4, p4)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p3, p3), _mm_add_epi16(p2, p2)), _mm_add_epi16(_mm_add_epi16(p1, p0), _mm_add_epi16(_mm_add_epi16(q0, q1), _mm_add_epi16(q2, v_eight))))), 4);
        xp2 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p6_3, p5), _mm_add_epi16(p4, _mm_add_epi16(p3, p3))), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p2, p2), _mm_add_epi16(p1, p1)), _mm_add_epi16(_mm_add_epi16(p0, q0), _mm_add_epi16(_mm_add_epi16(q1, q2), _mm_add_epi16(q3, v_eight))))), 4);
        xp1 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p6_2, p5), _mm_add_epi16(p4, p3)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p2, p2), _mm_add_epi16(p1, p1)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p0, p0), q0), _mm_add_epi16(_mm_add_epi16(q1, q2), _mm_add_epi16(_mm_add_epi16(q3, q4), v_eight))))), 4);
        xp0 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p6, p5), _mm_add_epi16(p4, p3)), _mm_add_epi16(_mm_add_epi16(p2, _mm_add_epi16(p1, p1)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p0, p0), _mm_add_epi16(q0, q0)), _mm_add_epi16(_mm_add_epi16(q1, q2), _mm_add_epi16(_mm_add_epi16(q3, q4), _mm_add_epi16(q5, v_eight)))))), 4);
        xq0 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p5, p4), _mm_add_epi16(p3, p2)), _mm_add_epi16(_mm_add_epi16(p1, _mm_add_epi16(p0, p0)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(q0, q0), _mm_add_epi16(q1, q1)), _mm_add_epi16(_mm_add_epi16(q2, q3), _mm_add_epi16(_mm_add_epi16(q4, q5), _mm_add_epi16(q6, v_eight)))))), 4);
        xq1 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p4, p3), _mm_add_epi16(p2, p1)), _mm_add_epi16(_mm_add_epi16(p0, _mm_add_epi16(q0, q0)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(q1, q1), _mm_add_epi16(q2, q2)), _mm_add_epi16(_mm_add_epi16(q3, q4), _mm_add_epi16(_mm_add_epi16(q5, q6_2), v_eight))))), 4);
        xq2 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p3, p2), _mm_add_epi16(p1, p0)), _mm_add_epi16(_mm_add_epi16(q0, _mm_add_epi16(q1, q1)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(q2, q2), _mm_add_epi16(q3, q3)), _mm_add_epi16(_mm_add_epi16(q4, q5), _mm_add_epi16(q6_3, v_eight))))), 4);
        xq3 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p2, p1), _mm_add_epi16(p0, q0)), _mm_add_epi16(_mm_add_epi16(q1, _mm_add_epi16(q2, q2)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(q3, q3), _mm_add_epi16(q4, q4)), _mm_add_epi16(_mm_add_epi16(q5, q6_4), v_eight)))), 4);
        xq4 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p1, p0), _mm_add_epi16(q0, q1)), _mm_add_epi16(_mm_add_epi16(q2, _mm_add_epi16(q3, q3)), _mm_add_epi16(_mm_add_epi16(_mm_add_epi16(q4, q4), _mm_add_epi16(q5, q5)), _mm_add_epi16(q6_5, v_eight)))), 4);
        xq5 = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(_mm_add_epi16(p0, q0), _mm_add_epi16(q1, q2)), _mm_add_epi16(_mm_add_epi16(q3, _mm_add_epi16(q4, q4)), _mm_add_epi16(_mm_add_epi16(q5, q5), _mm_add_epi16(q6_7, v_eight)))), 4);

        out_p5 = _mm_blendv_epi8(out_p5, xp5, fl_out);
        out_p4 = _mm_blendv_epi8(out_p4, xp4, fl_out);
        out_p3 = _mm_blendv_epi8(out_p3, xp3, fl_out);
        out_p2 = _mm_blendv_epi8(out_p2, xp2, fl_out);
        out_p1 = _mm_blendv_epi8(out_p1, xp1, fl_out);
        out_p0 = _mm_blendv_epi8(out_p0, xp0, fl_out);
        out_q0 = _mm_blendv_epi8(out_q0, xq0, fl_out);
        out_q1 = _mm_blendv_epi8(out_q1, xq1, fl_out);
        out_q2 = _mm_blendv_epi8(out_q2, xq2, fl_out);
        out_q3 = _mm_blendv_epi8(out_q3, xq3, fl_out);
        out_q4 = _mm_blendv_epi8(out_q4, xq4, fl_out);
        out_q5 = _mm_blendv_epi8(out_q5, xq5, fl_out);
    }

    if (sa == 1) {
        _mm_storel_epi64((__m128i *)(buf + off - 2 * sb), out_p1);
        _mm_storel_epi64((__m128i *)(buf + off - sb), out_p0);
        _mm_storel_epi64((__m128i *)(buf + off), out_q0);
        _mm_storel_epi64((__m128i *)(buf + off + sb), out_q1);
        if (wd >= 6) {
            _mm_storel_epi64((__m128i *)(buf + off - 3 * sb), out_p2);
            _mm_storel_epi64((__m128i *)(buf + off + 2 * sb), out_q2);
        }
        if (wd >= 8) {
            _mm_storel_epi64((__m128i *)(buf + off - 4 * sb), out_p3);
            _mm_storel_epi64((__m128i *)(buf + off + 3 * sb), out_q3);
        }
        if (wd >= 16 && out_mask != 0) {
            _mm_storel_epi64((__m128i *)(buf + off - 6 * sb), out_p5);
            _mm_storel_epi64((__m128i *)(buf + off - 5 * sb), out_p4);
            _mm_storel_epi64((__m128i *)(buf + off + 4 * sb), out_q4);
            _mm_storel_epi64((__m128i *)(buf + off + 5 * sb), out_q5);
        }
        return;
    }

    // Transpose back and store for sb == 1
    __m128i w_p32_01 = _mm_unpacklo_epi16(out_p3, out_p2);
    __m128i w_p10_01 = _mm_unpacklo_epi16(out_p1, out_p0);
    __m128i w_q01_01 = _mm_unpacklo_epi16(out_q0, out_q1);
    __m128i w_q23_01 = _mm_unpacklo_epi16(out_q2, out_q3);
    __m128i wr01_lo = _mm_unpacklo_epi32(w_p32_01, w_p10_01);
    __m128i wr23_lo = _mm_unpackhi_epi32(w_p32_01, w_p10_01);
    __m128i wr01_hi = _mm_unpacklo_epi32(w_q01_01, w_q23_01);
    __m128i wr23_hi = _mm_unpackhi_epi32(w_q01_01, w_q23_01);
    __m128i out_r0 = _mm_unpacklo_epi64(wr01_lo, wr01_hi);
    __m128i out_r1 = _mm_unpackhi_epi64(wr01_lo, wr01_hi);
    __m128i out_r2 = _mm_unpacklo_epi64(wr23_lo, wr23_hi);
    __m128i out_r3 = _mm_unpackhi_epi64(wr23_lo, wr23_hi);
    _mm_storeu_si128((__m128i *)(buf + off + 0 * sa - 4), out_r0);
    _mm_storeu_si128((__m128i *)(buf + off + 1 * sa - 4), out_r1);
    _mm_storeu_si128((__m128i *)(buf + off + 2 * sa - 4), out_r2);
    _mm_storeu_si128((__m128i *)(buf + off + 3 * sa - 4), out_r3);
    if (wd >= 16 && out_mask != 0) {
        __m128i w_p54 = _mm_unpacklo_epi16(out_p5, out_p4);
        __m128i w_q45 = _mm_unpacklo_epi16(out_q4, out_q5);
        uint32_t vp54[4], vq45[4];
        _mm_storeu_si128((__m128i *)vp54, w_p54);
        _mm_storeu_si128((__m128i *)vq45, w_q45);
        for (int r = 0; r < 4; r++) {
            memcpy(buf + off + r * sa - 6, &vp54[r], 4);
            memcpy(buf + off + r * sa + 4, &vq45[r], 4);
        }
    }
}
#endif

void ktv_av1_loop_filter_edge_u16(
    ktv_u16_rw buf, int64_t off, int64_t sa, int64_t sb,
    int32_t e, int32_t i, int32_t h, int32_t wd, int32_t f_scale, int32_t max_px) {
    if (!buf.data || off < 0 || sa <= 0 || sb <= 0 || f_scale < 1 || max_px < 0) return;
    int64_t max_reach = (wd >= 16) ? 7 : ((wd >= 8) ? 4 : ((wd == 6) ? 3 : 2));
    int64_t back = 0, fwd_a = 0, fwd_b = 0, fwd = 0, end = 0;
    if (!ktv_mul_i64_ok(max_reach, sb, &back) || off < back) return;
    if (!ktv_mul_i64_ok(3, sa, &fwd_a) || !ktv_mul_i64_ok(max_reach - 1, sb, &fwd_b) ||
        !ktv_add_i64_ok(fwd_a, fwd_b, &fwd) || !ktv_add_i64_ok(off, fwd, &end) || end >= buf.len) return;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2) &&
        (sa == 1 || sb == 1) && max_px <= 1023 && f_scale <= 4 && e >= 0 && e <= 1023 && i >= 0 && i <= 1023 && h >= 0 && h <= 1023) {
        lf_edge_u16_avx2_core(buf.data, off, sa, sb, e, i, h, wd, f_scale, max_px);
    } else
#endif
    {
        lf_edge_u16_scalar(buf.data, off, sa, sb, e, i, h, wd, f_scale, max_px);
    }
}

// ============================================================================
// 5. Loop Restoration (Padding, 7-Tap Wiener, 3x3 & 5x5 SGR, 8-bit & 10-bit)
// ============================================================================

static const int32_t AV1_SGR_X_BY_X_I32[256] = {
    255, 128, 85, 64, 51, 43, 37, 32, 28, 26, 23, 21, 20, 18, 17, 16,
    15, 14, 13, 13, 12, 12, 11, 11, 10, 10, 9, 9, 9, 9, 8, 8,
    8, 8, 7, 7, 7, 7, 7, 6, 6, 6, 6, 6, 6, 6, 5, 5,
    5, 5, 5, 5, 5, 5, 5, 5, 4, 4, 4, 4, 4, 4, 4, 4,
    4, 4, 4, 4, 4, 4, 4, 4, 4, 3, 3, 3, 3, 3, 3, 3,
    3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3, 3,
    3, 3, 3, 3, 3, 3, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 2,
    2, 2, 2, 2, 2, 2, 2, 2, 2, 2, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1,
    1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 1, 0,
};

#define AV1_LR_STRIDE_C 392

static void lr_pad_u8_raw(
    uint8_t *tmp, const uint8_t *pre_lr, const uint8_t *post_lf, int64_t stride,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, int32_t pw, int32_t ph,
    int32_t has_top, int32_t has_bot) {
    int32_t ye = sh + 3;
    for (int32_t dy = -3; dy < ye; dy++) {
        int32_t use_top = has_top && dy < 0;
        int32_t use_bot = has_bot && dy >= sh;
        int32_t ry = av1_iclip(y0 + dy, y0, y0 + sh - 1);
        if (use_top) {
            ry = y0 + (dy == -1 ? -1 : -2);
        } else if (use_bot) {
            int32_t off = (dy == sh) ? 0 : 1;
            ry = av1_imin(ph - 1, y0 + sh + off);
        }
        const uint8_t *src = ((use_top || use_bot) ? post_lf : pre_lr) + (int64_t)ry * stride;
        uint8_t *dst = tmp + (int64_t)(dy + 3) * AV1_LR_STRIDE_C;
        if (x0 >= 3 && x0 + uw + 3 <= pw) {
            memcpy(dst, src + x0 - 3, (size_t)(uw + 6));
        } else {
            for (int32_t dx = -3; dx < uw + 3; dx++) {
                dst[dx + 3] = src[av1_iclip(x0 + dx, 0, pw - 1)];
            }
        }
    }
}

static void lr_pad_u16_raw(
    uint16_t *tmp, const uint16_t *pre_lr, const uint16_t *post_lf, int64_t stride,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, int32_t pw, int32_t ph,
    int32_t has_top, int32_t has_bot) {
    int32_t ye = sh + 3;
    for (int32_t dy = -3; dy < ye; dy++) {
        int32_t use_top = has_top && dy < 0;
        int32_t use_bot = has_bot && dy >= sh;
        int32_t ry = av1_iclip(y0 + dy, y0, y0 + sh - 1);
        if (use_top) {
            ry = y0 + (dy == -1 ? -1 : -2);
        } else if (use_bot) {
            int32_t off = (dy == sh) ? 0 : 1;
            ry = av1_imin(ph - 1, y0 + sh + off);
        }
        const uint16_t *src = ((use_top || use_bot) ? post_lf : pre_lr) + (int64_t)ry * stride;
        uint16_t *dst = tmp + (int64_t)(dy + 3) * AV1_LR_STRIDE_C;
        if (x0 >= 3 && x0 + uw + 3 <= pw) {
            memcpy(dst, src + x0 - 3, (size_t)(uw + 6) * sizeof(uint16_t));
        } else {
            for (int32_t dx = -3; dx < uw + 3; dx++) {
                dst[dx + 3] = src[av1_iclip(x0 + dx, 0, pw - 1)];
            }
        }
    }
}

void ktv_av1_lr_pad_u8(
    ktv_bytes_rw tmp, ktv_bytes_ro pre_lr, ktv_bytes_ro post_lf, int64_t stride,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, int32_t pw, int32_t ph,
    int32_t has_top, int32_t has_bot) {
    if (!tmp.data || !pre_lr.data || !post_lf.data) return;
    if (uw <= 0 || uw > 384 || sh <= 0 || sh > 64 || pw <= 0 || ph <= 0) return;
    if (x0 < 0 || y0 < 0 || x0 + uw > pw || y0 + sh > ph) return;
    if (has_top && y0 < 2) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 6)) return;
    if (!ktv_plane_bounds_ok(pre_lr.len, 0, stride, pw, ph) || !ktv_plane_bounds_ok(post_lf.len, 0, stride, pw, ph)) return;
    lr_pad_u8_raw(tmp.data, pre_lr.data, post_lf.data, stride, x0, y0, uw, sh, pw, ph, has_top, has_bot);
}

void ktv_av1_lr_pad_u16(
    ktv_u16_rw tmp, ktv_u16_ro pre_lr, ktv_u16_ro post_lf, int64_t stride,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, int32_t pw, int32_t ph,
    int32_t has_top, int32_t has_bot) {
    if (!tmp.data || !pre_lr.data || !post_lf.data) return;
    if (uw <= 0 || uw > 384 || sh <= 0 || sh > 64 || pw <= 0 || ph <= 0) return;
    if (x0 < 0 || y0 < 0 || x0 + uw > pw || y0 + sh > ph) return;
    if (has_top && y0 < 2) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 6)) return;
    if (!ktv_plane_bounds_ok(pre_lr.len, 0, stride, pw, ph) || !ktv_plane_bounds_ok(post_lf.len, 0, stride, pw, ph)) return;
    lr_pad_u16_raw(tmp.data, pre_lr.data, post_lf.data, stride, x0, y0, uw, sh, pw, ph, has_top, has_bot);
}

#if KTV_X86
KTV_TARGET_AVX2 static KTV_NOINLINE void lr_wiener_u8_h_avx2(
    uint16_t *hor, const uint8_t *tmp, int32_t uw, int32_t nr, const int16_t *fh) {
    const __m256i h01 = _mm256_set1_epi32(ktv_pack_i16x2(fh[0], fh[1]));
    const __m256i h23 = _mm256_set1_epi32(ktv_pack_i16x2(fh[2], 128 + fh[3]));
    const __m256i h45 = _mm256_set1_epi32(ktv_pack_i16x2(fh[4], fh[5]));
    const __m256i h67 = _mm256_set1_epi32(ktv_pack_i16x2(fh[6], 0));
    const __m256i hrnd = _mm256_set1_epi32(16384 + 4);
    const __m256i vzero = _mm256_setzero_si256();
    const __m256i vhmax = _mm256_set1_epi32(8191);
    for (int32_t r = 0; r < nr; r++) {
        const uint8_t *t = tmp + (int64_t)r * AV1_LR_STRIDE_C;
        uint16_t *h = hor + (int64_t)r * AV1_LR_STRIDE_C;
        int32_t i = 0;
        for (; i + 16 <= uw; i += 16) {
            __m256i pa = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(t + i)));
            __m256i pb = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(t + i + 1)));
            __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(pa, pb), h01);
            __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(pa, pb), h01);
            pa = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(t + i + 2)));
            pb = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(t + i + 3)));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(pa, pb), h23));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(pa, pb), h23));
            pa = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(t + i + 4)));
            pb = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(t + i + 5)));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(pa, pb), h45));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(pa, pb), h45));
            pa = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(t + i + 6)));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(pa, vzero), h67));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(pa, vzero), h67));
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, hrnd), 3), vzero), vhmax);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, hrnd), 3), vzero), vhmax);
            _mm256_storeu_si256((__m256i *)(h + i), _mm256_packus_epi32(lo, hi));
        }
        for (; i < uw; i++) {
            int32_t s = 16384 + (int32_t)t[i + 3] * 128;
            for (int k = 0; k < 7; k++) s += (int32_t)t[i + k] * fh[k];
            h[i] = (uint16_t)av1_iclip((s + 4) >> 3, 0, 8191);
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void lr_wiener_u8_v_avx2(
    uint8_t *dst, int64_t stride, const uint16_t *hor, int32_t uw, int32_t sh, const int16_t *fv) {
    const __m256i v01 = _mm256_set1_epi32(ktv_pack_i16x2(fv[0], fv[1]));
    const __m256i v23 = _mm256_set1_epi32(ktv_pack_i16x2(fv[2], fv[3]));
    const __m256i v45 = _mm256_set1_epi32(ktv_pack_i16x2(fv[4], fv[5]));
    const __m256i v67 = _mm256_set1_epi32(ktv_pack_i16x2(fv[6], 0));
    const __m256i vrnd = _mm256_set1_epi32(-262144 + 1024);
    const __m256i vzero = _mm256_setzero_si256();
    for (int32_t j = 0; j < sh; j++) {
        uint8_t *d = dst + (int64_t)j * stride;
        const uint16_t *h0 = hor + (int64_t)j * AV1_LR_STRIDE_C;
        int32_t i = 0;
        for (; i + 16 <= uw; i += 16) {
            __m256i ra = _mm256_loadu_si256((const __m256i *)(h0 + 0 * AV1_LR_STRIDE_C + i));
            __m256i rb = _mm256_loadu_si256((const __m256i *)(h0 + 1 * AV1_LR_STRIDE_C + i));
            __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(ra, rb), v01);
            __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(ra, rb), v01);
            ra = _mm256_loadu_si256((const __m256i *)(h0 + 2 * AV1_LR_STRIDE_C + i));
            rb = _mm256_loadu_si256((const __m256i *)(h0 + 3 * AV1_LR_STRIDE_C + i));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(ra, rb), v23));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(ra, rb), v23));
            ra = _mm256_loadu_si256((const __m256i *)(h0 + 4 * AV1_LR_STRIDE_C + i));
            rb = _mm256_loadu_si256((const __m256i *)(h0 + 5 * AV1_LR_STRIDE_C + i));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(ra, rb), v45));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(ra, rb), v45));
            ra = _mm256_loadu_si256((const __m256i *)(h0 + 6 * AV1_LR_STRIDE_C + i));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(ra, vzero), v67));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(ra, vzero), v67));
            lo = _mm256_srai_epi32(_mm256_add_epi32(lo, vrnd), 11);
            hi = _mm256_srai_epi32(_mm256_add_epi32(hi, vrnd), 11);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            __m128i p8 = _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1));
            _mm_storeu_si128((__m128i *)(d + i), p8);
        }
        for (; i < uw; i++) {
            int32_t s = -262144;
            for (int k = 0; k < 7; k++) s += (int32_t)h0[(int64_t)k * AV1_LR_STRIDE_C + i] * fv[k];
            d[i] = av1_clamp_u8((s + 1024) >> 11);
        }
    }
}

static void lr_wiener_u8_avx2(
    uint8_t *dst, int64_t stride, const uint8_t *tmp, uint16_t *hor,
    int32_t uw, int32_t sh, const int16_t *fh, const int16_t *fv) {
    lr_wiener_u8_h_avx2(hor, tmp, uw, sh + 6, fh);
    lr_wiener_u8_v_avx2(dst, stride, hor, uw, sh, fv);
}
#endif

static void lr_wiener_u8_scalar(
    uint8_t *dst, int64_t stride, const uint8_t *tmp, uint16_t *hor,
    int32_t uw, int32_t sh, const int16_t *fh, const int16_t *fv) {
    int32_t nr = sh + 6;
    for (int32_t r = 0; r < nr; r++) {
        const uint8_t *t = tmp + (int64_t)r * AV1_LR_STRIDE_C;
        uint16_t *h = hor + (int64_t)r * AV1_LR_STRIDE_C;
        for (int32_t i = 0; i < uw; i++) {
            int32_t s = 16384 + (int32_t)t[i + 3] * 128;
            for (int k = 0; k < 7; k++) s += (int32_t)t[i + k] * fh[k];
            h[i] = (uint16_t)av1_iclip((s + 4) >> 3, 0, 8191);
        }
    }
    for (int32_t j = 0; j < sh; j++) {
        uint8_t *d = dst + (int64_t)j * stride;
        const uint16_t *h0 = hor + (int64_t)j * AV1_LR_STRIDE_C;
        for (int32_t i = 0; i < uw; i++) {
            int32_t s = -262144;
            for (int k = 0; k < 7; k++) s += (int32_t)h0[(int64_t)k * AV1_LR_STRIDE_C + i] * fv[k];
            d[i] = av1_clamp_u8((s + 1024) >> 11);
        }
    }
}

void ktv_av1_lr_wiener_u8(
    ktv_bytes_rw dst, int64_t stride, ktv_bytes_ro tmp, ktv_u16_rw hor,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, ktv_i16_ro fh, ktv_i16_ro fv) {
    if (!dst.data || !tmp.data || !hor.data || !fh.data || !fv.data) return;
    if (uw <= 0 || uw > 384 || sh <= 0 || sh > 64 || x0 < 0 || y0 < 0) return;
    if (fh.len < 7 || fv.len < 7) return;
    int64_t doff = 0;
    if (!ktv_mul_i64_ok(y0, stride, &doff) || !ktv_add_i64_ok(doff, x0, &doff)) return;
    if (!ktv_plane_bounds_ok(dst.len, doff, stride, uw, sh)) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 6)) return;
    if (!ktv_plane_bounds_ok(hor.len, 0, AV1_LR_STRIDE_C, uw, sh + 6)) return;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2) && uw >= 16) {
        lr_wiener_u8_avx2(dst.data + doff, stride, tmp.data, hor.data, uw, sh, fh.data, fv.data);
    } else
#endif
    {
        lr_wiener_u8_scalar(dst.data + doff, stride, tmp.data, hor.data, uw, sh, fh.data, fv.data);
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static KTV_NOINLINE void lr_wiener_u16_h_avx2(
    uint16_t *hor, const uint16_t *tmp, int32_t uw, int32_t nr, const int16_t *fh, int32_t hor_off, int32_t hor_max) {
    const __m256i h01 = _mm256_set1_epi32(ktv_pack_i16x2(fh[0], fh[1]));
    const __m256i h23 = _mm256_set1_epi32(ktv_pack_i16x2(fh[2], 128 + fh[3]));
    const __m256i h45 = _mm256_set1_epi32(ktv_pack_i16x2(fh[4], fh[5]));
    const __m256i h67 = _mm256_set1_epi32(ktv_pack_i16x2(fh[6], 0));
    const __m256i hrnd = _mm256_set1_epi32(hor_off + 4);
    const __m256i vzero = _mm256_setzero_si256();
    const __m256i vhmax = _mm256_set1_epi32(hor_max);
    for (int32_t r = 0; r < nr; r++) {
        const uint16_t *t = tmp + (int64_t)r * AV1_LR_STRIDE_C;
        uint16_t *h = hor + (int64_t)r * AV1_LR_STRIDE_C;
        int32_t i = 0;
        for (; i + 16 <= uw; i += 16) {
            __m256i pa = _mm256_loadu_si256((const __m256i *)(t + i));
            __m256i pb = _mm256_loadu_si256((const __m256i *)(t + i + 1));
            __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(pa, pb), h01);
            __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(pa, pb), h01);
            pa = _mm256_loadu_si256((const __m256i *)(t + i + 2));
            pb = _mm256_loadu_si256((const __m256i *)(t + i + 3));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(pa, pb), h23));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(pa, pb), h23));
            pa = _mm256_loadu_si256((const __m256i *)(t + i + 4));
            pb = _mm256_loadu_si256((const __m256i *)(t + i + 5));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(pa, pb), h45));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(pa, pb), h45));
            pa = _mm256_loadu_si256((const __m256i *)(t + i + 6));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(pa, vzero), h67));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(pa, vzero), h67));
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, hrnd), 3), vzero), vhmax);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, hrnd), 3), vzero), vhmax);
            _mm256_storeu_si256((__m256i *)(h + i), _mm256_packus_epi32(lo, hi));
        }
        for (; i < uw; i++) {
            int32_t s = hor_off + (int32_t)t[i + 3] * 128;
            for (int k = 0; k < 7; k++) s += (int32_t)t[i + k] * fh[k];
            h[i] = (uint16_t)av1_iclip((s + 4) >> 3, 0, hor_max);
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void lr_wiener_u16_v_avx2(
    uint16_t *dst, int64_t stride, const uint16_t *hor, int32_t uw, int32_t sh, const int16_t *fv, int32_t ver_off, int32_t max_px) {
    const __m256i v01 = _mm256_set1_epi32(ktv_pack_i16x2(fv[0], fv[1]));
    const __m256i v23 = _mm256_set1_epi32(ktv_pack_i16x2(fv[2], fv[3]));
    const __m256i v45 = _mm256_set1_epi32(ktv_pack_i16x2(fv[4], fv[5]));
    const __m256i v67 = _mm256_set1_epi32(ktv_pack_i16x2(fv[6], 0));
    const __m256i vrnd = _mm256_set1_epi32(ver_off + 1024);
    const __m256i vzero = _mm256_setzero_si256();
    const __m256i vmaxpx = _mm256_set1_epi32(max_px);
    for (int32_t j = 0; j < sh; j++) {
        uint16_t *d = dst + (int64_t)j * stride;
        const uint16_t *h0 = hor + (int64_t)j * AV1_LR_STRIDE_C;
        int32_t i = 0;
        for (; i + 16 <= uw; i += 16) {
            __m256i ra = _mm256_loadu_si256((const __m256i *)(h0 + 0 * AV1_LR_STRIDE_C + i));
            __m256i rb = _mm256_loadu_si256((const __m256i *)(h0 + 1 * AV1_LR_STRIDE_C + i));
            __m256i lo = _mm256_madd_epi16(_mm256_unpacklo_epi16(ra, rb), v01);
            __m256i hi = _mm256_madd_epi16(_mm256_unpackhi_epi16(ra, rb), v01);
            ra = _mm256_loadu_si256((const __m256i *)(h0 + 2 * AV1_LR_STRIDE_C + i));
            rb = _mm256_loadu_si256((const __m256i *)(h0 + 3 * AV1_LR_STRIDE_C + i));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(ra, rb), v23));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(ra, rb), v23));
            ra = _mm256_loadu_si256((const __m256i *)(h0 + 4 * AV1_LR_STRIDE_C + i));
            rb = _mm256_loadu_si256((const __m256i *)(h0 + 5 * AV1_LR_STRIDE_C + i));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(ra, rb), v45));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(ra, rb), v45));
            ra = _mm256_loadu_si256((const __m256i *)(h0 + 6 * AV1_LR_STRIDE_C + i));
            lo = _mm256_add_epi32(lo, _mm256_madd_epi16(_mm256_unpacklo_epi16(ra, vzero), v67));
            hi = _mm256_add_epi32(hi, _mm256_madd_epi16(_mm256_unpackhi_epi16(ra, vzero), v67));
            lo = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(lo, vrnd), 11), vzero), vmaxpx);
            hi = _mm256_min_epi32(_mm256_max_epi32(_mm256_srai_epi32(_mm256_add_epi32(hi, vrnd), 11), vzero), vmaxpx);
            _mm256_storeu_si256((__m256i *)(d + i), _mm256_packus_epi32(lo, hi));
        }
        for (; i < uw; i++) {
            int32_t s = ver_off;
            for (int k = 0; k < 7; k++) s += (int32_t)h0[(int64_t)k * AV1_LR_STRIDE_C + i] * fv[k];
            d[i] = (uint16_t)av1_iclip((s + 1024) >> 11, 0, max_px);
        }
    }
}

static inline void lr_wiener_u16_avx2(
    uint16_t *dst, int64_t stride, const uint16_t *tmp, uint16_t *hor,
    int32_t uw, int32_t sh, const int16_t *fh, const int16_t *fv, int32_t bd) {
    const int32_t hor_off = 1 << (uint32_t)(bd + 6);
    const int32_t hor_max = (1 << (uint32_t)(bd + 5)) - 1;
    const int32_t ver_off = -(int32_t)(1u << (uint32_t)(bd + 10));
    const int32_t max_px = (1 << (uint32_t)bd) - 1;
    lr_wiener_u16_h_avx2(hor, tmp, uw, sh + 6, fh, hor_off, hor_max);
    lr_wiener_u16_v_avx2(dst, stride, hor, uw, sh, fv, ver_off, max_px);
}
#endif

static void lr_wiener_u16_scalar(
    uint16_t *dst, int64_t stride, const uint16_t *tmp, uint16_t *hor,
    int32_t uw, int32_t sh, const int16_t *fh, const int16_t *fv, int32_t bd) {
    int32_t hor_off = 1 << (uint32_t)(bd + 6);
    int32_t hor_max = (1 << (uint32_t)(bd + 5)) - 1;
    int32_t ver_off = -(int32_t)(1u << (uint32_t)(bd + 10));
    int32_t max_px = (1 << (uint32_t)bd) - 1;
    int32_t nr = sh + 6;
    for (int32_t r = 0; r < nr; r++) {
        const uint16_t *t = tmp + (int64_t)r * AV1_LR_STRIDE_C;
        uint16_t *h = hor + (int64_t)r * AV1_LR_STRIDE_C;
        for (int32_t i = 0; i < uw; i++) {
            int32_t s = hor_off + (int32_t)t[i + 3] * 128;
            for (int k = 0; k < 7; k++) s += (int32_t)t[i + k] * fh[k];
            h[i] = (uint16_t)av1_iclip((s + 4) >> 3, 0, hor_max);
        }
    }
    for (int32_t j = 0; j < sh; j++) {
        uint16_t *d = dst + (int64_t)j * stride;
        const uint16_t *h0 = hor + (int64_t)j * AV1_LR_STRIDE_C;
        for (int32_t i = 0; i < uw; i++) {
            int32_t s = ver_off;
            for (int k = 0; k < 7; k++) s += (int32_t)h0[(int64_t)k * AV1_LR_STRIDE_C + i] * fv[k];
            d[i] = (uint16_t)av1_iclip((s + 1024) >> 11, 0, max_px);
        }
    }
}

void ktv_av1_lr_wiener_u16(
    ktv_u16_rw dst, int64_t stride, ktv_u16_ro tmp, ktv_u16_rw hor,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, ktv_i16_ro fh, ktv_i16_ro fv, int32_t bd) {
    if (!dst.data || !tmp.data || !hor.data || !fh.data || !fv.data) return;
    if (uw <= 0 || uw > 384 || sh <= 0 || sh > 64 || x0 < 0 || y0 < 0 || bd < 8 || bd > 12) return;
    if (fh.len < 7 || fv.len < 7) return;
    int64_t doff = 0;
    if (!ktv_mul_i64_ok(y0, stride, &doff) || !ktv_add_i64_ok(doff, x0, &doff)) return;
    if (!ktv_plane_bounds_ok(dst.len, doff, stride, uw, sh)) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 6)) return;
    if (!ktv_plane_bounds_ok(hor.len, 0, AV1_LR_STRIDE_C, uw, sh + 6)) return;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2) && uw >= 16 && bd <= 10) {
        lr_wiener_u16_avx2(dst.data + doff, stride, tmp.data, hor.data, uw, sh, fh.data, fv.data, bd);
    } else
#endif
    {
        lr_wiener_u16_scalar(dst.data + doff, stride, tmp.data, hor.data, uw, sh, fh.data, fv.data, bd);
    }
}

static inline int32_t lr_sgr_six_n_c(const int32_t *p, int64_t idx) {
    return (p[idx - AV1_LR_STRIDE_C] + p[idx + AV1_LR_STRIDE_C]) * 6 +
           (p[idx - 1 - AV1_LR_STRIDE_C] + p[idx - 1 + AV1_LR_STRIDE_C] +
            p[idx + 1 - AV1_LR_STRIDE_C] + p[idx + 1 + AV1_LR_STRIDE_C]) * 5;
}

static inline int32_t lr_sgr_eight_n_c(const int32_t *p, int64_t idx) {
    return (p[idx] + p[idx - 1] + p[idx + 1] + p[idx - AV1_LR_STRIDE_C] + p[idx + AV1_LR_STRIDE_C]) * 4 +
           (p[idx - 1 - AV1_LR_STRIDE_C] + p[idx - 1 + AV1_LR_STRIDE_C] +
            p[idx + 1 - AV1_LR_STRIDE_C] + p[idx + 1 + AV1_LR_STRIDE_C]) * 3;
}

static void lr_sgr_boxsum_scalar(
    const uint8_t *tmp8, const uint16_t *tmp16, int32_t *sum, int32_t *sumsq,
    int32_t w, int32_t h, int32_t is_16, int32_t rad) {
    const int64_t s = AV1_LR_STRIDE_C;
    if (rad == 3) {
        for (int32_t x = 1; x < w - 1; x++) {
            int32_t a = is_16 ? tmp16[s + x] : tmp8[s + x], a2 = a * a;
            int32_t b = is_16 ? tmp16[2 * s + x] : tmp8[2 * s + x], b2 = b * b;
            for (int32_t row = 1; row < h - 3; row++) {
                int32_t c = is_16 ? tmp16[(row + 2) * s + x] : tmp8[(row + 2) * s + x];
                int32_t c2 = c * c;
                sum[row * s + x] = a + b + c;
                sumsq[row * s + x] = a2 + b2 + c2;
                a = b; a2 = b2; b = c; b2 = c2;
            }
        }
        for (int32_t row = 1; row < h - 3; row++) {
            int64_t off = (int64_t)row * s;
            int32_t a = sum[off + 1], a2 = sumsq[off + 1];
            int32_t b = sum[off + 2], b2 = sumsq[off + 2];
            for (int32_t x = 2; x < w - 2; x++) {
                int32_t c = sum[off + x + 1], c2 = sumsq[off + x + 1];
                sum[off + x] = a + b + c;
                sumsq[off + x] = a2 + b2 + c2;
                a = b; a2 = b2; b = c; b2 = c2;
            }
        }
        return;
    }
    for (int32_t x = 0; x < w; x++) {
        int32_t a = is_16 ? tmp16[x] : tmp8[x], a2 = a * a;
        int32_t b = is_16 ? tmp16[s + x] : tmp8[s + x], b2 = b * b;
        int32_t c = is_16 ? tmp16[2 * s + x] : tmp8[2 * s + x], c2 = c * c;
        int32_t d = is_16 ? tmp16[3 * s + x] : tmp8[3 * s + x], d2 = d * d;
        for (int32_t row = 1; row < h - 3; row++) {
            int32_t e = is_16 ? tmp16[(row + 3) * s + x] : tmp8[(row + 3) * s + x];
            int32_t e2 = e * e;
            sum[row * s + x] = a + b + c + d + e;
            sumsq[row * s + x] = a2 + b2 + c2 + d2 + e2;
            a = b; a2 = b2; b = c; b2 = c2; c = d; c2 = d2; d = e; d2 = e2;
        }
    }
    for (int32_t row = 1; row < h - 3; row++) {
        int64_t off = (int64_t)row * s;
        int32_t a = sum[off], a2 = sumsq[off];
        int32_t b = sum[off + 1], b2 = sumsq[off + 1];
        int32_t c = sum[off + 2], c2 = sumsq[off + 2];
        int32_t d = sum[off + 3], d2 = sumsq[off + 3];
        for (int32_t x = 2; x < w - 2; x++) {
            int32_t e = sum[off + x + 2], e2 = sumsq[off + x + 2];
            sum[off + x] = a + b + c + d + e;
            sumsq[off + x] = a2 + b2 + c2 + d2 + e2;
            a = b; a2 = b2; b = c; b2 = c2; c = d; c2 = d2; d = e; d2 = e2;
        }
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void lr_sgr_boxsum_avx2(
    const uint8_t *tmp8, const uint16_t *tmp16, int32_t *sum, int32_t *sumsq,
    int32_t w, int32_t h, int32_t is_16, int32_t rad) {
    const int64_t s = AV1_LR_STRIDE_C;
    int32_t rs[AV1_LR_STRIDE_C];
    int32_t rsq[AV1_LR_STRIDE_C];
    if (rad == 3) {
        int32_t x = 1;
        for (; x + 8 <= w - 1; x += 8) {
            __m256i a = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + s + x)))
                              : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + s + x)));
            __m256i a2 = _mm256_mullo_epi32(a, a);
            __m256i b = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + 2 * s + x)))
                              : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + 2 * s + x)));
            __m256i b2 = _mm256_mullo_epi32(b, b);
            for (int32_t row = 1; row < h - 3; row++) {
                __m256i c = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + (row + 2) * s + x)))
                                  : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + (row + 2) * s + x)));
                __m256i c2 = _mm256_mullo_epi32(c, c);
                _mm256_storeu_si256((__m256i *)(sum + row * s + x), _mm256_add_epi32(_mm256_add_epi32(a, b), c));
                _mm256_storeu_si256((__m256i *)(sumsq + row * s + x), _mm256_add_epi32(_mm256_add_epi32(a2, b2), c2));
                a = b; a2 = b2; b = c; b2 = c2;
            }
        }
        for (; x < w - 1; x++) {
            int32_t a = is_16 ? tmp16[s + x] : tmp8[s + x], a2 = a * a;
            int32_t b = is_16 ? tmp16[2 * s + x] : tmp8[2 * s + x], b2 = b * b;
            for (int32_t row = 1; row < h - 3; row++) {
                int32_t c = is_16 ? tmp16[(row + 2) * s + x] : tmp8[(row + 2) * s + x], c2 = c * c;
                sum[row * s + x] = a + b + c;
                sumsq[row * s + x] = a2 + b2 + c2;
                a = b; a2 = b2; b = c; b2 = c2;
            }
        }
        for (int32_t row = 1; row < h - 3; row++) {
            int64_t off = (int64_t)row * s;
            memcpy(rs + 1, sum + off + 1, (size_t)(w - 2) * sizeof(int32_t));
            memcpy(rsq + 1, sumsq + off + 1, (size_t)(w - 2) * sizeof(int32_t));
            int32_t x2 = 2;
            for (; x2 + 8 <= w - 2; x2 += 8) {
                __m256i s0 = _mm256_add_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(rs + x2 - 1)),
                                                               _mm256_loadu_si256((const __m256i *)(rs + x2))),
                                              _mm256_loadu_si256((const __m256i *)(rs + x2 + 1)));
                __m256i q0 = _mm256_add_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(rsq + x2 - 1)),
                                                               _mm256_loadu_si256((const __m256i *)(rsq + x2))),
                                              _mm256_loadu_si256((const __m256i *)(rsq + x2 + 1)));
                _mm256_storeu_si256((__m256i *)(sum + off + x2), s0);
                _mm256_storeu_si256((__m256i *)(sumsq + off + x2), q0);
            }
            for (; x2 < w - 2; x2++) {
                sum[off + x2] = rs[x2 - 1] + rs[x2] + rs[x2 + 1];
                sumsq[off + x2] = rsq[x2 - 1] + rsq[x2] + rsq[x2 + 1];
            }
        }
        return;
    }
    int32_t x = 0;
    for (; x + 8 <= w; x += 8) {
        __m256i a = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + x)))
                          : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + x)));
        __m256i a2 = _mm256_mullo_epi32(a, a);
        __m256i b = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + s + x)))
                          : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + s + x)));
        __m256i b2 = _mm256_mullo_epi32(b, b);
        __m256i c = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + 2 * s + x)))
                          : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + 2 * s + x)));
        __m256i c2 = _mm256_mullo_epi32(c, c);
        __m256i d = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + 3 * s + x)))
                          : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + 3 * s + x)));
        __m256i d2 = _mm256_mullo_epi32(d, d);
        for (int32_t row = 1; row < h - 3; row++) {
            __m256i e = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + (row + 3) * s + x)))
                              : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + (row + 3) * s + x)));
            __m256i e2 = _mm256_mullo_epi32(e, e);
            _mm256_storeu_si256((__m256i *)(sum + row * s + x), _mm256_add_epi32(_mm256_add_epi32(_mm256_add_epi32(a, b), _mm256_add_epi32(c, d)), e));
            _mm256_storeu_si256((__m256i *)(sumsq + row * s + x), _mm256_add_epi32(_mm256_add_epi32(_mm256_add_epi32(a2, b2), _mm256_add_epi32(c2, d2)), e2));
            a = b; a2 = b2; b = c; b2 = c2; c = d; c2 = d2; d = e; d2 = e2;
        }
    }
    for (; x < w; x++) {
        int32_t a = is_16 ? tmp16[x] : tmp8[x], a2 = a * a;
        int32_t b = is_16 ? tmp16[s + x] : tmp8[s + x], b2 = b * b;
        int32_t c = is_16 ? tmp16[2 * s + x] : tmp8[2 * s + x], c2 = c * c;
        int32_t d = is_16 ? tmp16[3 * s + x] : tmp8[3 * s + x], d2 = d * d;
        for (int32_t row = 1; row < h - 3; row++) {
            int32_t e = is_16 ? tmp16[(row + 3) * s + x] : tmp8[(row + 3) * s + x], e2 = e * e;
            sum[row * s + x] = a + b + c + d + e;
            sumsq[row * s + x] = a2 + b2 + c2 + d2 + e2;
            a = b; a2 = b2; b = c; b2 = c2; c = d; c2 = d2; d = e; d2 = e2;
        }
    }
    for (int32_t row = 1; row < h - 3; row++) {
        int64_t off = (int64_t)row * s;
        memcpy(rs, sum + off, (size_t)w * sizeof(int32_t));
        memcpy(rsq, sumsq + off, (size_t)w * sizeof(int32_t));
        int32_t x2 = 2;
        for (; x2 + 8 <= w - 2; x2 += 8) {
            __m256i s0 = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(rs + x2 - 2)),
                                                  _mm256_loadu_si256((const __m256i *)(rs + x2 - 1))),
                                 _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(rs + x2)),
                                                  _mm256_loadu_si256((const __m256i *)(rs + x2 + 1)))),
                _mm256_loadu_si256((const __m256i *)(rs + x2 + 2)));
            __m256i q0 = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(rsq + x2 - 2)),
                                                  _mm256_loadu_si256((const __m256i *)(rsq + x2 - 1))),
                                 _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(rsq + x2)),
                                                  _mm256_loadu_si256((const __m256i *)(rsq + x2 + 1)))),
                _mm256_loadu_si256((const __m256i *)(rsq + x2 + 2)));
            _mm256_storeu_si256((__m256i *)(sum + off + x2), s0);
            _mm256_storeu_si256((__m256i *)(sumsq + off + x2), q0);
        }
        for (; x2 < w - 2; x2++) {
            sum[off + x2] = rs[x2 - 2] + rs[x2 - 1] + rs[x2] + rs[x2 + 1] + rs[x2 + 2];
            sumsq[off + x2] = rsq[x2 - 2] + rsq[x2 - 1] + rsq[x2] + rsq[x2 + 1] + rsq[x2 + 2];
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void lr_sgr_xbyx_avx2(
    int32_t *sumsq, int32_t *sum, int32_t uw, int32_t sh, int32_t n, uint32_t sp, int32_t bd) {
    const int32_t step = (n == 25) ? 2 : 1;
    const uint64_t one_by_x = (n == 25) ? 164ull : 455ull;
    const int64_t s = AV1_LR_STRIDE_C;
    const int32_t bd_min8 = bd - 8;
    const uint32_t sh1 = (uint32_t)bd_min8;
    const uint32_t sh2 = (uint32_t)(2 * bd_min8);
    const int32_t r1 = (1 << sh1) >> 1;
    const int32_t r2 = (1 << sh2) >> 1;
    const __m256i v_n = _mm256_set1_epi32(n);
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_sp64 = _mm256_set1_epi64x((int64_t)sp);
    const __m256i v_half20 = _mm256_set1_epi64x(524288);
    const __m256i v_255 = _mm256_set1_epi32(255);
    const __m256i v_onebyx = _mm256_set1_epi64x((int64_t)one_by_x);
    const __m256i v_2048 = _mm256_set1_epi64x(2048);
    const __m256i v_r1 = _mm256_set1_epi32(r1);
    const __m256i v_r2 = _mm256_set1_epi32(r2);
    const __m128i v_sh1 = _mm_cvtsi32_si128((int32_t)sh1);
    const __m128i v_sh2 = _mm_cvtsi32_si128((int32_t)sh2);
    const __m256i v_odd_mask = _mm256_set_epi32(-1, 0, -1, 0, -1, 0, -1, 0);
    for (int32_t r = -1; r < sh + 1; r += step) {
        int64_t roff = (int64_t)(r + 2) * s + 3;
        int32_t i = -1;
        for (; i + 8 <= uw + 1; i += 8) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(sumsq + roff + i));
            __m256i b = _mm256_loadu_si256((const __m256i *)(sum + roff + i));
            __m256i a_s = a, b_s = b;
            if (bd > 8) {
                a_s = _mm256_sra_epi32(_mm256_add_epi32(a, v_r2), v_sh2);
                b_s = _mm256_sra_epi32(_mm256_add_epi32(b, v_r1), v_sh1);
            }
            __m256i p = _mm256_max_epi32(_mm256_sub_epi32(_mm256_mullo_epi32(a_s, v_n), _mm256_mullo_epi32(b_s, b_s)), v_zero);
            __m256i p_ev = _mm256_srli_epi64(_mm256_add_epi64(_mm256_mul_epu32(p, v_sp64), v_half20), 20);
            __m256i p_od = _mm256_srli_epi64(_mm256_add_epi64(_mm256_mul_epu32(_mm256_srli_epi64(p, 32), v_sp64), v_half20), 20);
            __m256i z = _mm256_min_epi32(_mm256_blendv_epi8(p_ev, _mm256_slli_epi64(p_od, 32), v_odd_mask), v_255);
            __m256i x = _mm256_i32gather_epi32(AV1_SGR_X_BY_X_I32, z, 4);
            _mm256_storeu_si256((__m256i *)(sum + roff + i), x);
            __m256i xb_ev = _mm256_mul_epu32(x, b);
            __m256i xb_od = _mm256_mul_epu32(_mm256_srli_epi64(x, 32), _mm256_srli_epi64(b, 32));
            __m256i r_ev = _mm256_srli_epi64(_mm256_add_epi64(_mm256_mul_epu32(xb_ev, v_onebyx), v_2048), 12);
            __m256i r_od = _mm256_srli_epi64(_mm256_add_epi64(_mm256_mul_epu32(xb_od, v_onebyx), v_2048), 12);
            _mm256_storeu_si256((__m256i *)(sumsq + roff + i), _mm256_blendv_epi8(r_ev, _mm256_slli_epi64(r_od, 32), v_odd_mask));
        }
        for (; i < uw + 1; i++) {
            int32_t a = sumsq[roff + i], b = sum[roff + i];
            int32_t a_s = (bd > 8) ? ((a + r2) >> sh2) : a;
            int32_t b_s = (bd > 8) ? ((b + r1) >> sh1) : b;
            uint64_t p = (uint64_t)av1_imax(a_s * n - b_s * b_s, 0);
            int32_t z = (int32_t)((p * sp + 524288ull) >> 20);
            uint64_t x = (uint64_t)AV1_SGR_X_BY_X_I32[av1_imin(z, 255)];
            sumsq[roff + i] = (int32_t)((x * (uint64_t)b * one_by_x + 2048ull) >> 12);
            sum[roff + i] = (int32_t)x;
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void lr_sgr_fin_n25_avx2(
    const uint8_t *tmp8, const uint16_t *tmp16, const int32_t *sumsq, const int32_t *sum, int32_t *dst,
    int32_t uw, int32_t sh, int32_t is_16) {
    const int64_t s = AV1_LR_STRIDE_C;
    const __m256i v_6 = _mm256_set1_epi32(6);
    const __m256i v_5 = _mm256_set1_epi32(5);
    const __m256i v_256 = _mm256_set1_epi32(256);
    const __m256i v_128 = _mm256_set1_epi32(128);
    int32_t j = 0;
    while (j < sh - 1) {
        int64_t off = (int64_t)(j + 2) * s + 3;
        int64_t soff = (int64_t)(j + 3) * s + 3;
        int64_t doff = (int64_t)j * s;
        int32_t i = 0;
        for (; i + 8 <= uw; i += 8) {
            int64_t idx = off + i;
            __m256i a = _mm256_add_epi32(
                _mm256_mullo_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx - s)),
                                                    _mm256_loadu_si256((const __m256i *)(sum + idx + s))), v_6),
                _mm256_mullo_epi32(_mm256_add_epi32(
                    _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx - 1 - s)),
                                     _mm256_loadu_si256((const __m256i *)(sum + idx - 1 + s))),
                    _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx + 1 - s)),
                                     _mm256_loadu_si256((const __m256i *)(sum + idx + 1 + s)))), v_5));
            __m256i b = _mm256_add_epi32(
                _mm256_mullo_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx - s)),
                                                    _mm256_loadu_si256((const __m256i *)(sumsq + idx + s))), v_6),
                _mm256_mullo_epi32(_mm256_add_epi32(
                    _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx - 1 - s)),
                                     _mm256_loadu_si256((const __m256i *)(sumsq + idx - 1 + s))),
                    _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx + 1 - s)),
                                     _mm256_loadu_si256((const __m256i *)(sumsq + idx + 1 + s)))), v_5));
            __m256i px = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + soff + i)))
                               : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + soff + i)));
            _mm256_storeu_si256((__m256i *)(dst + doff + i), _mm256_srai_epi32(_mm256_add_epi32(_mm256_sub_epi32(b, _mm256_mullo_epi32(a, px)), v_256), 9));
        }
        for (; i < uw; i++) {
            int32_t a = lr_sgr_six_n_c(sum, off + i);
            int32_t b = lr_sgr_six_n_c(sumsq, off + i);
            int32_t px = is_16 ? tmp16[soff + i] : tmp8[soff + i];
            dst[doff + i] = (b - a * px + 256) >> 9;
        }
        int64_t off1 = (int64_t)(j + 3) * s + 3;
        int64_t soff1 = (int64_t)(j + 4) * s + 3;
        int64_t doff1 = (int64_t)(j + 1) * s;
        i = 0;
        for (; i + 8 <= uw; i += 8) {
            int64_t idx = off1 + i;
            __m256i a = _mm256_add_epi32(
                _mm256_mullo_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx)), v_6),
                _mm256_mullo_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx - 1)),
                                                    _mm256_loadu_si256((const __m256i *)(sum + idx + 1))), v_5));
            __m256i b = _mm256_add_epi32(
                _mm256_mullo_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx)), v_6),
                _mm256_mullo_epi32(_mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx - 1)),
                                                    _mm256_loadu_si256((const __m256i *)(sumsq + idx + 1))), v_5));
            __m256i px = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + soff1 + i)))
                               : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + soff1 + i)));
            _mm256_storeu_si256((__m256i *)(dst + doff1 + i), _mm256_srai_epi32(_mm256_add_epi32(_mm256_sub_epi32(b, _mm256_mullo_epi32(a, px)), v_128), 8));
        }
        for (; i < uw; i++) {
            int32_t a = sum[off1 + i] * 6 + (sum[off1 + i - 1] + sum[off1 + i + 1]) * 5;
            int32_t b = sumsq[off1 + i] * 6 + (sumsq[off1 + i - 1] + sumsq[off1 + i + 1]) * 5;
            int32_t px = is_16 ? tmp16[soff1 + i] : tmp8[soff1 + i];
            dst[doff1 + i] = (b - a * px + 128) >> 8;
        }
        j += 2;
    }
    if (j + 1 == sh) {
        int64_t off = (int64_t)(j + 2) * s + 3;
        int64_t soff = (int64_t)(j + 3) * s + 3;
        int64_t doff = (int64_t)j * s;
        for (int32_t i = 0; i < uw; i++) {
            int32_t a = lr_sgr_six_n_c(sum, off + i);
            int32_t b = lr_sgr_six_n_c(sumsq, off + i);
            int32_t px = is_16 ? tmp16[soff + i] : tmp8[soff + i];
            dst[doff + i] = (b - a * px + 256) >> 9;
        }
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void lr_sgr_fin_n9_avx2(
    const uint8_t *tmp8, const uint16_t *tmp16, const int32_t *sumsq, const int32_t *sum, int32_t *dst,
    int32_t uw, int32_t sh, int32_t is_16) {
    const int64_t s = AV1_LR_STRIDE_C;
    const __m256i v_4 = _mm256_set1_epi32(4);
    const __m256i v_3 = _mm256_set1_epi32(3);
    const __m256i v_256 = _mm256_set1_epi32(256);
    for (int32_t j = 0; j < sh; j++) {
        int64_t off = (int64_t)(j + 2) * s + 3;
        int64_t soff = (int64_t)(j + 3) * s + 3;
        int64_t doff = (int64_t)j * s;
        int32_t i = 0;
        for (; i + 8 <= uw; i += 8) {
            int64_t idx = off + i;
            __m256i a_c = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx)),
                                 _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx - 1)),
                                                  _mm256_loadu_si256((const __m256i *)(sum + idx + 1)))),
                _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx - s)),
                                 _mm256_loadu_si256((const __m256i *)(sum + idx + s))));
            __m256i a_d = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx - 1 - s)),
                                 _mm256_loadu_si256((const __m256i *)(sum + idx - 1 + s))),
                _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sum + idx + 1 - s)),
                                 _mm256_loadu_si256((const __m256i *)(sum + idx + 1 + s))));
            __m256i a = _mm256_add_epi32(_mm256_mullo_epi32(a_c, v_4), _mm256_mullo_epi32(a_d, v_3));
            __m256i b_c = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx)),
                                 _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx - 1)),
                                                  _mm256_loadu_si256((const __m256i *)(sumsq + idx + 1)))),
                _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx - s)),
                                 _mm256_loadu_si256((const __m256i *)(sumsq + idx + s))));
            __m256i b_d = _mm256_add_epi32(
                _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx - 1 - s)),
                                 _mm256_loadu_si256((const __m256i *)(sumsq + idx - 1 + s))),
                _mm256_add_epi32(_mm256_loadu_si256((const __m256i *)(sumsq + idx + 1 - s)),
                                 _mm256_loadu_si256((const __m256i *)(sumsq + idx + 1 + s))));
            __m256i b = _mm256_add_epi32(_mm256_mullo_epi32(b_c, v_4), _mm256_mullo_epi32(b_d, v_3));
            __m256i px = is_16 ? _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(tmp16 + soff + i)))
                               : _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(tmp8 + soff + i)));
            _mm256_storeu_si256((__m256i *)(dst + doff + i), _mm256_srai_epi32(_mm256_add_epi32(_mm256_sub_epi32(b, _mm256_mullo_epi32(a, px)), v_256), 9));
        }
        for (; i < uw; i++) {
            int32_t a = lr_sgr_eight_n_c(sum, off + i);
            int32_t b = lr_sgr_eight_n_c(sumsq, off + i);
            int32_t px = is_16 ? tmp16[soff + i] : tmp8[soff + i];
            dst[doff + i] = (b - a * px + 256) >> 9;
        }
    }
}

static inline void lr_sgr_selfguided_avx2(
    const uint8_t *tmp8, const uint16_t *tmp16, int32_t *sumsq, int32_t *sum, int32_t *dst,
    int32_t uw, int32_t sh, int32_t n, uint32_t sp, int32_t bd, int32_t is_16) {
    lr_sgr_boxsum_avx2(tmp8, tmp16, sum, sumsq, uw + 6, sh + 6, is_16, (n == 25) ? 5 : 3);
    lr_sgr_xbyx_avx2(sumsq, sum, uw, sh, n, sp, bd);
    if (n == 25) lr_sgr_fin_n25_avx2(tmp8, tmp16, sumsq, sum, dst, uw, sh, is_16);
    else lr_sgr_fin_n9_avx2(tmp8, tmp16, sumsq, sum, dst, uw, sh, is_16);
}
#endif

static void lr_sgr_selfguided_scalar(
    const uint8_t *tmp8, const uint16_t *tmp16, int32_t *sumsq, int32_t *sum, int32_t *dst,
    int32_t uw, int32_t sh, int32_t n, uint32_t sp, int32_t bd, int32_t is_16) {
    int32_t step = (n == 25) ? 2 : 1;
    uint64_t one_by_x = (n == 25) ? 164ull : 455ull;
    lr_sgr_boxsum_scalar(tmp8, tmp16, sum, sumsq, uw + 6, sh + 6, is_16, (n == 25) ? 5 : 3);
    const int64_t s = AV1_LR_STRIDE_C;
    int32_t bd_min8 = bd - 8;
    uint32_t sh1 = (uint32_t)bd_min8;
    uint32_t sh2 = (uint32_t)(2 * bd_min8);
    int32_t r1 = (1 << sh1) >> 1;
    int32_t r2 = (1 << sh2) >> 1;
    for (int32_t r = -1; r < sh + 1; r += step) {
        int64_t roff = (int64_t)(r + 2) * s + 3;
        for (int32_t i = -1; i < uw + 1; i++) {
            int32_t a = sumsq[roff + i], b = sum[roff + i];
            int32_t a_s = (bd > 8) ? ((a + r2) >> sh2) : a;
            int32_t b_s = (bd > 8) ? ((b + r1) >> sh1) : b;
            uint64_t p = (uint64_t)av1_imax(a_s * n - b_s * b_s, 0);
            int32_t z = (int32_t)((p * sp + 524288ull) >> 20);
            uint64_t x = (uint64_t)AV1_SGR_X_BY_X_I32[av1_imin(z, 255)];
            sumsq[roff + i] = (int32_t)((x * (uint64_t)b * one_by_x + 2048ull) >> 12);
            sum[roff + i] = (int32_t)x;
        }
    }
    if (n == 25) {
        int32_t j = 0;
        while (j < sh - 1) {
            int64_t off = (int64_t)(j + 2) * s + 3, soff = (int64_t)(j + 3) * s + 3, doff = (int64_t)j * s;
            for (int32_t i = 0; i < uw; i++) {
                int32_t a = lr_sgr_six_n_c(sum, off + i), b = lr_sgr_six_n_c(sumsq, off + i);
                int32_t px = is_16 ? tmp16[soff + i] : tmp8[soff + i];
                dst[doff + i] = (b - a * px + 256) >> 9;
            }
            int64_t off1 = (int64_t)(j + 3) * s + 3, soff1 = (int64_t)(j + 4) * s + 3, doff1 = (int64_t)(j + 1) * s;
            for (int32_t i = 0; i < uw; i++) {
                int32_t a = sum[off1 + i] * 6 + (sum[off1 + i - 1] + sum[off1 + i + 1]) * 5;
                int32_t b = sumsq[off1 + i] * 6 + (sumsq[off1 + i - 1] + sumsq[off1 + i + 1]) * 5;
                int32_t px = is_16 ? tmp16[soff1 + i] : tmp8[soff1 + i];
                dst[doff1 + i] = (b - a * px + 128) >> 8;
            }
            j += 2;
        }
        if (j + 1 == sh) {
            int64_t off = (int64_t)(j + 2) * s + 3, soff = (int64_t)(j + 3) * s + 3, doff = (int64_t)j * s;
            for (int32_t i = 0; i < uw; i++) {
                int32_t a = lr_sgr_six_n_c(sum, off + i), b = lr_sgr_six_n_c(sumsq, off + i);
                int32_t px = is_16 ? tmp16[soff + i] : tmp8[soff + i];
                dst[doff + i] = (b - a * px + 256) >> 9;
            }
        }
        return;
    }
    for (int32_t j = 0; j < sh; j++) {
        int64_t off = (int64_t)(j + 2) * s + 3, soff = (int64_t)(j + 3) * s + 3, doff = (int64_t)j * s;
        for (int32_t i = 0; i < uw; i++) {
            int32_t a = lr_sgr_eight_n_c(sum, off + i), b = lr_sgr_eight_n_c(sumsq, off + i);
            int32_t px = is_16 ? tmp16[soff + i] : tmp8[soff + i];
            dst[doff + i] = (b - a * px + 256) >> 9;
        }
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void lr_sgr_blend_u8_avx2(
    uint8_t *dst, int64_t stride, const int32_t *d0, const int32_t *d1,
    int32_t uw, int32_t sh, uint32_t s0, uint32_t s1, int32_t w0, int32_t w1) {
    const __m256i vw0 = _mm256_set1_epi32(w0);
    const __m256i vw1 = _mm256_set1_epi32(w1);
    const __m256i vrnd = _mm256_set1_epi32(1024);
    for (int32_t j = 0; j < sh; j++) {
        uint8_t *d = dst + (int64_t)j * stride;
        const int32_t *p0 = d0 + (int64_t)j * AV1_LR_STRIDE_C;
        const int32_t *p1 = d1 + (int64_t)j * AV1_LR_STRIDE_C;
        int32_t i = 0;
        for (; i + 8 <= uw; i += 8) {
            __m256i v = _mm256_setzero_si256();
            if (s0) v = _mm256_add_epi32(v, _mm256_mullo_epi32(_mm256_loadu_si256((const __m256i *)(p0 + i)), vw0));
            if (s1) v = _mm256_add_epi32(v, _mm256_mullo_epi32(_mm256_loadu_si256((const __m256i *)(p1 + i)), vw1));
            __m256i cur = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(d + i)));
            __m256i sum = _mm256_add_epi32(cur, _mm256_srai_epi32(_mm256_add_epi32(v, vrnd), 11));
            __m128i p16 = _mm_packs_epi32(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1));
            _mm_storel_epi64((__m128i *)(d + i), _mm_packus_epi16(p16, p16));
        }
        for (; i < uw; i++) {
            int32_t v = (s0 ? w0 * p0[i] : 0) + (s1 ? w1 * p1[i] : 0);
            d[i] = av1_clamp_u8((int32_t)d[i] + ((v + 1024) >> 11));
        }
    }
}

KTV_TARGET_AVX2 static void lr_sgr_blend_u16_avx2(
    uint16_t *dst, int64_t stride, const int32_t *d0, const int32_t *d1,
    int32_t uw, int32_t sh, uint32_t s0, uint32_t s1, int32_t w0, int32_t w1, int32_t max_px) {
    const __m256i vw0 = _mm256_set1_epi32(w0);
    const __m256i vw1 = _mm256_set1_epi32(w1);
    const __m256i vrnd = _mm256_set1_epi32(1024);
    const __m256i vzero = _mm256_setzero_si256();
    const __m256i vmaxpx = _mm256_set1_epi32(max_px);
    for (int32_t j = 0; j < sh; j++) {
        uint16_t *d = dst + (int64_t)j * stride;
        const int32_t *p0 = d0 + (int64_t)j * AV1_LR_STRIDE_C;
        const int32_t *p1 = d1 + (int64_t)j * AV1_LR_STRIDE_C;
        int32_t i = 0;
        for (; i + 8 <= uw; i += 8) {
            __m256i v = _mm256_setzero_si256();
            if (s0) v = _mm256_add_epi32(v, _mm256_mullo_epi32(_mm256_loadu_si256((const __m256i *)(p0 + i)), vw0));
            if (s1) v = _mm256_add_epi32(v, _mm256_mullo_epi32(_mm256_loadu_si256((const __m256i *)(p1 + i)), vw1));
            __m256i cur = _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(d + i)));
            __m256i sum = _mm256_min_epi32(_mm256_max_epi32(_mm256_add_epi32(cur, _mm256_srai_epi32(_mm256_add_epi32(v, vrnd), 11)), vzero), vmaxpx);
            __m128i p16 = _mm_packus_epi32(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1));
            _mm_storeu_si128((__m128i *)(d + i), p16);
        }
        for (; i < uw; i++) {
            int32_t v = (s0 ? w0 * p0[i] : 0) + (s1 ? w1 * p1[i] : 0);
            d[i] = (uint16_t)av1_iclip((int32_t)d[i] + ((v + 1024) >> 11), 0, max_px);
        }
    }
}
#endif

static void lr_sgr_u8_raw(
    uint8_t *dst, int64_t stride, const uint8_t *tmp,
    int32_t *sumsq, int32_t *sum, int32_t *d0, int32_t *d1,
    int32_t uw, int32_t sh, uint32_t s0, uint32_t s1, int32_t w0, int32_t w1, int32_t use_avx2) {
#if KTV_X86
    if (use_avx2 && uw >= 8) {
        if (s0) lr_sgr_selfguided_avx2(tmp, NULL, sumsq, sum, d0, uw, sh, 25, s0, 8, 0);
        if (s1) lr_sgr_selfguided_avx2(tmp, NULL, sumsq, sum, d1, uw, sh, 9, s1, 8, 0);
        lr_sgr_blend_u8_avx2(dst, stride, d0, d1, uw, sh, s0, s1, w0, w1);
        return;
    }
#else
    (void)use_avx2;
#endif
    if (s0) lr_sgr_selfguided_scalar(tmp, NULL, sumsq, sum, d0, uw, sh, 25, s0, 8, 0);
    if (s1) lr_sgr_selfguided_scalar(tmp, NULL, sumsq, sum, d1, uw, sh, 9, s1, 8, 0);
    for (int32_t j = 0; j < sh; j++) {
        uint8_t *d = dst + (int64_t)j * stride;
        const int32_t *p0 = d0 + (int64_t)j * AV1_LR_STRIDE_C;
        const int32_t *p1 = d1 + (int64_t)j * AV1_LR_STRIDE_C;
        for (int32_t i = 0; i < uw; i++) {
            int32_t v = (s0 ? w0 * p0[i] : 0) + (s1 ? w1 * p1[i] : 0);
            d[i] = av1_clamp_u8((int32_t)d[i] + ((v + 1024) >> 11));
        }
    }
}

static void lr_sgr_u16_raw(
    uint16_t *dst, int64_t stride, const uint16_t *tmp16,
    int32_t *sumsq, int32_t *sum, int32_t *d0, int32_t *d1,
    int32_t uw, int32_t sh, uint32_t s0, uint32_t s1, int32_t w0, int32_t w1, int32_t bd, int32_t use_avx2) {
    int32_t max_px = (1 << (uint32_t)bd) - 1;
#if KTV_X86
    if (use_avx2 && uw >= 8 && bd <= 10) {
        if (s0) lr_sgr_selfguided_avx2(NULL, tmp16, sumsq, sum, d0, uw, sh, 25, s0, bd, 1);
        if (s1) lr_sgr_selfguided_avx2(NULL, tmp16, sumsq, sum, d1, uw, sh, 9, s1, bd, 1);
        lr_sgr_blend_u16_avx2(dst, stride, d0, d1, uw, sh, s0, s1, w0, w1, max_px);
        return;
    }
#else
    (void)use_avx2;
#endif
    if (s0) lr_sgr_selfguided_scalar(NULL, tmp16, sumsq, sum, d0, uw, sh, 25, s0, bd, 1);
    if (s1) lr_sgr_selfguided_scalar(NULL, tmp16, sumsq, sum, d1, uw, sh, 9, s1, bd, 1);
    for (int32_t j = 0; j < sh; j++) {
        uint16_t *d = dst + (int64_t)j * stride;
        const int32_t *p0 = d0 + (int64_t)j * AV1_LR_STRIDE_C;
        const int32_t *p1 = d1 + (int64_t)j * AV1_LR_STRIDE_C;
        for (int32_t i = 0; i < uw; i++) {
            int32_t v = (s0 ? w0 * p0[i] : 0) + (s1 ? w1 * p1[i] : 0);
            d[i] = (uint16_t)av1_iclip((int32_t)d[i] + ((v + 1024) >> 11), 0, max_px);
        }
    }
}

void ktv_av1_lr_sgr_u8(
    ktv_bytes_rw dst, int64_t stride, ktv_bytes_ro tmp,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh,
    uint32_t s0, uint32_t s1, int32_t w0, int32_t w1) {
    if (!dst.data || !tmp.data || !sumsq.data || !sum.data || !d0.data || !d1.data) return;
    if (uw <= 0 || uw > 384 || sh <= 0 || sh > 64 || x0 < 0 || y0 < 0) return;
    int64_t doff = 0;
    if (!ktv_mul_i64_ok(y0, stride, &doff) || !ktv_add_i64_ok(doff, x0, &doff)) return;
    if (!ktv_plane_bounds_ok(dst.len, doff, stride, uw, sh)) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 6)) return;
    if (!ktv_plane_bounds_ok(sumsq.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 3) ||
        !ktv_plane_bounds_ok(sum.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 3)) return;
    if (!ktv_plane_bounds_ok(d0.len, 0, AV1_LR_STRIDE_C, uw, sh) ||
        !ktv_plane_bounds_ok(d1.len, 0, AV1_LR_STRIDE_C, uw, sh)) return;
    int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    lr_sgr_u8_raw(dst.data + doff, stride, tmp.data, sumsq.data, sum.data, d0.data, d1.data,
                  uw, sh, s0, s1, w0, w1, use_avx2);
}

void ktv_av1_lr_sgr_u16(
    ktv_u16_rw dst, int64_t stride, ktv_u16_ro tmp,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh,
    uint32_t s0, uint32_t s1, int32_t w0, int32_t w1, int32_t bd) {
    if (!dst.data || !tmp.data || !sumsq.data || !sum.data || !d0.data || !d1.data) return;
    if (uw <= 0 || uw > 384 || sh <= 0 || sh > 64 || x0 < 0 || y0 < 0 || bd < 8 || bd > 12) return;
    int64_t doff = 0;
    if (!ktv_mul_i64_ok(y0, stride, &doff) || !ktv_add_i64_ok(doff, x0, &doff)) return;
    if (!ktv_plane_bounds_ok(dst.len, doff, stride, uw, sh)) return;
    if (!ktv_plane_bounds_ok(tmp.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 6)) return;
    if (!ktv_plane_bounds_ok(sumsq.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 3) ||
        !ktv_plane_bounds_ok(sum.len, 0, AV1_LR_STRIDE_C, uw + 6, sh + 3)) return;
    if (!ktv_plane_bounds_ok(d0.len, 0, AV1_LR_STRIDE_C, uw, sh) ||
        !ktv_plane_bounds_ok(d1.len, 0, AV1_LR_STRIDE_C, uw, sh)) return;
    int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    lr_sgr_u16_raw(dst.data + doff, stride, tmp.data, sumsq.data, sum.data, d0.data, d1.data,
                   uw, sh, s0, s1, w0, w1, bd, use_avx2);
}

// ============================================================================
// 6. Parallel AV1 Post-Filters (Loop Filter, CDEF, Loop Restoration)
// ============================================================================

static inline int32_t av1_fy_idx_c(int32_t hv, int32_t cr, int32_t tx, int32_t s) {
    return hv * 192 + cr * 6 + tx * 2 + s;
}

static inline int32_t av1_fuv_idx_c(int32_t hv, int32_t cr, int32_t tx, int32_t s) {
    return hv * 128 + cr * 4 + tx * 2 + s;
}

static inline int32_t av1_noskip_idx_c(int32_t y8, int32_t s) {
    return y8 * 2 + s;
}

static inline uint32_t av1_lf_span_mask_c(int32_t n) {
    uint32_t k = (uint32_t)av1_iclip(n, 0, 32);
    if (k >= 32) return 0xffffffffU;
    return (uint32_t)(((UINT64_C(1)) << k) - 1);
}

static void av1_fix_tile_axis_y_c(
    uint16_t *fy, int32_t hv, int32_t cr, int32_t p0, int32_t p1,
    const uint8_t *tx_arr, int64_t tx_off, int64_t tx_len) {
    if (!tx_arr) return;
    for (int32_t pos = p0; pos < p1; pos++) {
        int64_t ti = tx_off + (pos - p0);
        if (ti < 0 || ti >= tx_len) continue;
        int32_t sidx = (pos >= 16) ? 1 : 0;
        uint16_t smask = (uint16_t)(1U << (pos & 15));
        int32_t t2 = (fy[av1_fy_idx_c(hv, cr, 2, sidx)] & smask) ? 2 : 0;
        int32_t t1 = (fy[av1_fy_idx_c(hv, cr, 1, sidx)] & smask) ? 1 : 0;
        for (int32_t t = 0; t < 3; t++) fy[av1_fy_idx_c(hv, cr, t, sidx)] &= (uint16_t)(~smask);
        int32_t ntx = av1_imin(t2 + t1, (int32_t)tx_arr[ti]);
        fy[av1_fy_idx_c(hv, cr, ntx, sidx)] |= smask;
    }
}

static void av1_fix_tile_axis_uv_c(
    uint16_t *fuv, int32_t hv, int32_t cr, int32_t p0, int32_t p1, int32_t lim,
    const uint8_t *tx_arr, int64_t tx_off, int64_t tx_len) {
    if (!tx_arr || lim <= 0) return;
    for (int32_t pos = p0; pos < p1; pos++) {
        int64_t ti = tx_off + (pos - p0);
        if (ti < 0 || ti >= tx_len) continue;
        int32_t sidx = (pos >= lim) ? 1 : 0;
        uint16_t smask = (uint16_t)(1U << (pos - sidx * lim));
        int32_t t1 = (fuv[av1_fuv_idx_c(hv, cr, 1, sidx)] & smask) ? 1 : 0;
        fuv[av1_fuv_idx_c(hv, cr, 0, sidx)] &= (uint16_t)(~smask);
        fuv[av1_fuv_idx_c(hv, cr, 1, sidx)] &= (uint16_t)(~smask);
        int32_t ntx = av1_imin(t1, (int32_t)tx_arr[ti]);
        fuv[av1_fuv_idx_c(hv, cr, ntx, sidx)] |= smask;
    }
}

static void av1_mt_fix_lf_tile_edges(ktv_av1_mt_ctx *c) {
    int32_t iw4 = c->lf_iw4, ih4 = c->lf_ih4, lf_uv = c->lf_uv;
    int32_t sb_shift = c->lf_sb_shift;
    for (int32_t tc = 1; tc < c->lf_tiling_cols; tc++) {
        int32_t col_bx4 = c->lf_col_start_sb[tc] << sb_shift;
        if (col_bx4 < 0 || col_bx4 >= iw4) continue;
        int32_t sb128_x = col_bx4 >> 5;
        int32_t bx4 = col_bx4 & 31;
        int32_t cbx4 = bx4 >> c->ss_hor;
        if (sb128_x >= c->sb128w) continue;
        for (int32_t sby = 0; sby < c->sb128h; sby++) {
            int32_t y_e = av1_imin(32, ih4 - sby * 32);
            int64_t sb_idx = (int64_t)sby * c->sb128w + sb128_x;
            uint16_t *fm = c->lf_masks_u16 + sb_idx * 672;
            int64_t off_y = c->align_h * (tc - 1) + (int64_t)sby * 32;
            av1_fix_tile_axis_y_c(fm, 0, bx4, 0, y_e, c->tx_lpf_re_y, off_y, c->tx_lpf_re_y_len);
            if (lf_uv) {
                int64_t off_uv = (c->align_h >> c->ss_ver) * (tc - 1) + (((int64_t)sby * 32) >> c->ss_ver);
                av1_fix_tile_axis_uv_c(fm + 384, 0, cbx4, 0, (y_e + c->ss_ver) >> c->ss_ver, 16 >> c->ss_ver,
                                       c->tx_lpf_re_uv, off_uv, c->tx_lpf_re_uv_len);
            }
        }
    }
    for (int32_t tr = 1; tr < c->lf_tiling_rows; tr++) {
        int32_t row_by4 = c->lf_row_start_sb[tr] << sb_shift;
        if (row_by4 < 0 || row_by4 >= ih4) continue;
        int32_t sb128_y = row_by4 >> 5;
        int32_t by4 = row_by4 & 31;
        int32_t cby4 = by4 >> c->ss_ver;
        if (sb128_y >= c->sb128h) continue;
        for (int32_t sbx = 0; sbx < c->sb128w; sbx++) {
            int32_t w4 = av1_imin(32, iw4 - sbx * 32);
            int64_t sb_idx = (int64_t)sb128_y * c->sb128w + sbx;
            uint16_t *fm = c->lf_masks_u16 + sb_idx * 672;
            int64_t a_off = ((int64_t)(tr - 1) * c->sb128w + sbx) * 32;
            av1_fix_tile_axis_y_c(fm, 1, by4, 0, w4, c->actx_tx_y, a_off, c->actx_tx_y_len);
            if (lf_uv) {
                av1_fix_tile_axis_uv_c(fm + 384, 1, cby4, 0, (w4 + c->ss_hor) >> c->ss_hor, 16 >> c->ss_hor,
                                       c->actx_tx_uv, a_off, c->actx_tx_uv_len);
            }
        }
    }
}

void ktv_av1_mt_lf_setup(
    int64_t id, int32_t iw4, int32_t ih4, int32_t lf_uv, int32_t sharpness,
    int32_t tiling_cols, int32_t tiling_rows, int32_t sb_shift,
    ktv_i32_ro col_start_sb, ktv_i32_ro row_start_sb) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    c->lf_ready = 0;
    if (!c->in_use || iw4 <= 0 || ih4 <= 0 || sharpness < 0 || sharpness > 7) return;
    if (tiling_cols <= 0 || tiling_rows <= 0 || tiling_cols > 65 || tiling_rows > 65 || sb_shift < 4 || sb_shift > 5) return;
    if (!col_start_sb.data || col_start_sb.len < tiling_cols || !row_start_sb.data || row_start_sb.len < tiling_rows) return;
    if (!c->lf_masks_u16 || !c->lf_level || c->b4_stride < iw4) return;
    if (((iw4 + 31) >> 5) > c->sb128w || ((ih4 + 31) >> 5) > c->sb128h) return;
    if (!ktv_plane_bounds_ok(c->lf_level_len, 0, c->b4_stride * 4, (int64_t)iw4 * 4, ih4)) return;
    if (c->bd > 8) {
        if (!c->dst_y16 || !ktv_plane_bounds_ok(c->y_slot_cap, 0, c->y_stride, (int64_t)iw4 * 4, (int64_t)ih4 * 4)) return;
        if (lf_uv && (!c->dst_u16 || !c->dst_v16 ||
            !ktv_plane_bounds_ok(c->uv_slot_cap, 0, c->uv_stride, (int64_t)((iw4 + c->ss_hor) >> c->ss_hor) * 4, (int64_t)((ih4 + c->ss_ver) >> c->ss_ver) * 4))) return;
    } else {
        if (!c->dst_y || !ktv_plane_bounds_ok(c->y_slot_cap, 0, c->y_stride, (int64_t)iw4 * 4, (int64_t)ih4 * 4)) return;
        if (lf_uv && (!c->dst_u || !c->dst_v ||
            !ktv_plane_bounds_ok(c->uv_slot_cap, 0, c->uv_stride, (int64_t)((iw4 + c->ss_hor) >> c->ss_hor) * 4, (int64_t)((ih4 + c->ss_ver) >> c->ss_ver) * 4))) return;
    }

    for (int32_t lvl = 0; lvl < 64; lvl++) {
        int32_t lim = lvl;
        if (sharpness > 0) {
            lim >>= (sharpness + 3) >> 2;
            lim = av1_imin(lim, 9 - sharpness);
        }
        lim = av1_imax(lim, 1);
        c->lf_lut_i[lvl] = (uint8_t)lim;
        c->lf_lut_e[lvl] = (uint8_t)(2 * (lvl + 2) + lim);
    }

    c->lf_iw4 = iw4;
    c->lf_ih4 = ih4;
    c->lf_uv = lf_uv;
    c->lf_tiling_cols = tiling_cols;
    c->lf_tiling_rows = tiling_rows;
    c->lf_sb_shift = sb_shift;
    for (int32_t tc = 0; tc < tiling_cols; tc++) c->lf_col_start_sb[tc] = col_start_sb.data[tc];
    for (int32_t tr = 0; tr < tiling_rows; tr++) c->lf_row_start_sb[tr] = row_start_sb.data[tr];
    if (!c->pf_do_fused) av1_mt_fix_lf_tile_edges(c);
    c->lf_ready = 1;
    __atomic_store_n(&c->lf_next_v_row, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->lf_next_h_col, 0, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

static void av1_lf_sb_line_c(
    const ktv_av1_mt_ctx *c, ktv_bytes_rw dst8, ktv_u16_rw dst16,
    int64_t dst_off, int64_t sa, int64_t sb,
    uint32_t m0, uint32_t m1, uint32_t m2,
    int64_t lvl_off, int64_t b4_sa, int64_t b4_sb,
    int32_t is_uv, int32_t sh, int32_t f_scale, int32_t max_px) {
    uint32_t vm = m0 | m1 | m2;
    int64_t off = dst_off;
    int64_t loff = lvl_off;
    uint32_t xy = 1;
    uint32_t rem = vm;
    while (rem != 0) {
        if ((vm & xy) != 0) {
            int32_t l = (int32_t)c->lf_level[loff];
            if (l == 0) l = (int32_t)c->lf_level[loff - 4 * b4_sb];
            if (l != 0) {
                int32_t wd = is_uv ? (((m1 & xy) != 0) ? 6 : 4) : (((m2 & xy) != 0) ? 16 : (((m1 & xy) != 0) ? 8 : 4));
                int32_t e = (int32_t)c->lf_lut_e[l] << sh;
                int32_t i = (int32_t)c->lf_lut_i[l] << sh;
                int32_t h = (l >> 4) << sh;
                if (c->bd > 8) {
                    ktv_av1_loop_filter_edge_u16(dst16, off, sa, sb, e, i, h, wd, f_scale, max_px);
                } else {
                    ktv_av1_loop_filter_edge_u8(dst8, off, sa, sb, e, i, h, wd);
                }
            }
        }
        rem &= ~xy;
        xy <<= 1;
        off += 4 * sa;
        loff += 4 * b4_sa;
    }
}

static void av1_lf_filter_sb_v_slice_c(const ktv_av1_mt_ctx *c, int32_t sbx, int32_t sby, int32_t y0_4, int32_t y1_4) {
    int32_t w4 = av1_imin(32, c->lf_iw4 - sbx * 32);
    int32_t endy4 = av1_imin(32, c->lf_ih4 - sby * 32);
    int32_t y1 = av1_imin(y1_4, endy4);
    if (y0_4 >= y1) return;
    const uint16_t *fy = c->lf_masks_u16 + ((int64_t)sby * c->sb128w + sbx) * 672;
    const uint16_t *fuv = fy + 384;
    int32_t sh = (c->bd > 8) ? (c->bd - 8) : 0;
    int32_t f_scale = 1 << sh;
    int32_t max_px = (1 << c->bd) - 1;
    ktv_bytes_rw y8 = {c->dst_y, c->y_slot_cap}, u8 = {c->dst_u, c->uv_slot_cap}, v8 = {c->dst_v, c->uv_slot_cap};
    ktv_u16_rw y16 = {c->dst_y16, c->y_slot_cap}, u16 = {c->dst_u16, c->uv_slot_cap}, v16 = {c->dst_v16, c->uv_slot_cap};
    int32_t base_y4 = sby * 32, base_x4 = sbx * 32;
    uint32_t emask = av1_lf_span_mask_c(y1 - y0_4);
    for (int32_t x = 0; x < w4; x++) {
        if (sbx == 0 && x == 0) continue;
        uint32_t fm0 = (uint32_t)fy[av1_fy_idx_c(0, x, 0, 0)] | (endy4 > 16 ? ((uint32_t)fy[av1_fy_idx_c(0, x, 0, 1)] << 16) : 0);
        uint32_t fm1 = (uint32_t)fy[av1_fy_idx_c(0, x, 1, 0)] | (endy4 > 16 ? ((uint32_t)fy[av1_fy_idx_c(0, x, 1, 1)] << 16) : 0);
        uint32_t fm2 = (uint32_t)fy[av1_fy_idx_c(0, x, 2, 0)] | (endy4 > 16 ? ((uint32_t)fy[av1_fy_idx_c(0, x, 2, 1)] << 16) : 0);
        uint32_t m0 = (fm0 >> y0_4) & emask;
        uint32_t m1 = (fm1 >> y0_4) & emask;
        uint32_t m2 = (fm2 >> y0_4) & emask;
        if ((m0 | m1 | m2) == 0) continue;
        int64_t doff = (int64_t)((base_y4 + y0_4) * 4) * c->y_stride + (base_x4 + x) * 4;
        int64_t loff = ((int64_t)(base_y4 + y0_4) * c->b4_stride + base_x4 + x) * 4;
        av1_lf_sb_line_c(c, y8, y16, doff, c->y_stride, 1, m0, m1, m2, loff, c->b4_stride, 1, 0, sh, f_scale, max_px);
    }
    if (c->lf_uv) {
        int32_t cw4 = (w4 + c->ss_hor) >> c->ss_hor;
        int32_t cy_end = (endy4 + c->ss_ver) >> c->ss_ver;
        int32_t cy0 = y0_4 >> c->ss_ver;
        int32_t cy1 = av1_imin((y1 + c->ss_ver) >> c->ss_ver, cy_end);
        if (cy0 >= cy1) return;
        int32_t base_cx4 = (sbx * 32) >> c->ss_hor, base_cy4 = (sby * 32) >> c->ss_ver;
        int32_t uv_sh = 16 >> c->ss_ver;
        int32_t hi = cy_end > uv_sh;
        uint32_t umask = av1_lf_span_mask_c(cy1 - cy0);
        for (int32_t x = 0; x < cw4; x++) {
            if (sbx == 0 && x == 0) continue;
            uint32_t fm0 = (uint32_t)fuv[av1_fuv_idx_c(0, x, 0, 0)] | (hi ? ((uint32_t)fuv[av1_fuv_idx_c(0, x, 0, 1)] << uv_sh) : 0);
            uint32_t fm1 = (uint32_t)fuv[av1_fuv_idx_c(0, x, 1, 0)] | (hi ? ((uint32_t)fuv[av1_fuv_idx_c(0, x, 1, 1)] << uv_sh) : 0);
            uint32_t m0 = (fm0 >> cy0) & umask;
            uint32_t m1 = (fm1 >> cy0) & umask;
            if ((m0 | m1) == 0) continue;
            int64_t doff = (int64_t)((base_cy4 + cy0) * 4) * c->uv_stride + (base_cx4 + x) * 4;
            int64_t loff = ((int64_t)(base_cy4 + cy0) * c->b4_stride + base_cx4 + x) * 4;
            av1_lf_sb_line_c(c, u8, u16, doff, c->uv_stride, 1, m0, m1, 0, loff + 2, c->b4_stride, 1, 1, sh, f_scale, max_px);
            av1_lf_sb_line_c(c, v8, v16, doff, c->uv_stride, 1, m0, m1, 0, loff + 3, c->b4_stride, 1, 1, sh, f_scale, max_px);
        }
    }
}

static void av1_lf_filter_sb_h_slice_c(const ktv_av1_mt_ctx *c, int32_t sbx, int32_t sby, int32_t x0_4, int32_t x1_4) {
    int32_t w4 = av1_imin(32, c->lf_iw4 - sbx * 32);
    int32_t endy4 = av1_imin(32, c->lf_ih4 - sby * 32);
    int32_t x1 = av1_imin(x1_4, w4);
    if (x0_4 >= x1) return;
    const uint16_t *fy = c->lf_masks_u16 + ((int64_t)sby * c->sb128w + sbx) * 672;
    const uint16_t *fuv = fy + 384;
    int32_t sh = (c->bd > 8) ? (c->bd - 8) : 0;
    int32_t f_scale = 1 << sh;
    int32_t max_px = (1 << c->bd) - 1;
    ktv_bytes_rw y8 = {c->dst_y, c->y_slot_cap}, u8 = {c->dst_u, c->uv_slot_cap}, v8 = {c->dst_v, c->uv_slot_cap};
    ktv_u16_rw y16 = {c->dst_y16, c->y_slot_cap}, u16 = {c->dst_u16, c->uv_slot_cap}, v16 = {c->dst_v16, c->uv_slot_cap};
    int32_t base_y4 = sby * 32, base_x4 = sbx * 32;
    uint32_t wmask = av1_lf_span_mask_c(x1 - x0_4);
    for (int32_t y = 0; y < endy4; y++) {
        if (sby == 0 && y == 0) continue;
        uint32_t fm0 = (uint32_t)fy[av1_fy_idx_c(1, y, 0, 0)] | ((uint32_t)fy[av1_fy_idx_c(1, y, 0, 1)] << 16);
        uint32_t fm1 = (uint32_t)fy[av1_fy_idx_c(1, y, 1, 0)] | ((uint32_t)fy[av1_fy_idx_c(1, y, 1, 1)] << 16);
        uint32_t fm2 = (uint32_t)fy[av1_fy_idx_c(1, y, 2, 0)] | ((uint32_t)fy[av1_fy_idx_c(1, y, 2, 1)] << 16);
        uint32_t m0 = (fm0 >> x0_4) & wmask;
        uint32_t m1 = (fm1 >> x0_4) & wmask;
        uint32_t m2 = (fm2 >> x0_4) & wmask;
        if ((m0 | m1 | m2) == 0) continue;
        int64_t doff = (int64_t)((base_y4 + y) * 4) * c->y_stride + (base_x4 + x0_4) * 4;
        int64_t loff = ((int64_t)(base_y4 + y) * c->b4_stride + base_x4 + x0_4) * 4;
        av1_lf_sb_line_c(c, y8, y16, doff, 1, c->y_stride, m0, m1, m2, loff + 1, 1, c->b4_stride, 0, sh, f_scale, max_px);
    }
    if (c->lf_uv) {
        int32_t cw4 = (w4 + c->ss_hor) >> c->ss_hor;
        int32_t cy_end = (endy4 + c->ss_ver) >> c->ss_ver;
        int32_t cx0 = x0_4 >> c->ss_hor;
        int32_t cx1 = av1_imin((x1 + c->ss_hor) >> c->ss_hor, cw4);
        if (cx0 >= cx1) return;
        int32_t base_cx4 = (sbx * 32) >> c->ss_hor, base_cy4 = (sby * 32) >> c->ss_ver;
        int32_t uv_sh = 16 >> c->ss_hor;
        uint32_t umask = av1_lf_span_mask_c(cx1 - cx0);
        for (int32_t y = 0; y < cy_end; y++) {
            if (sby == 0 && y == 0) continue;
            uint32_t fm0 = (uint32_t)fuv[av1_fuv_idx_c(1, y, 0, 0)] | ((uint32_t)fuv[av1_fuv_idx_c(1, y, 0, 1)] << uv_sh);
            uint32_t fm1 = (uint32_t)fuv[av1_fuv_idx_c(1, y, 1, 0)] | ((uint32_t)fuv[av1_fuv_idx_c(1, y, 1, 1)] << uv_sh);
            uint32_t m0 = (fm0 >> cx0) & umask;
            uint32_t m1 = (fm1 >> cx0) & umask;
            if ((m0 | m1) == 0) continue;
            int64_t doff = (int64_t)((base_cy4 + y) * 4) * c->uv_stride + (base_cx4 + cx0) * 4;
            int64_t loff = ((int64_t)(base_cy4 + y) * c->b4_stride + base_cx4 + cx0) * 4;
            av1_lf_sb_line_c(c, u8, u16, doff, 1, c->uv_stride, m0, m1, 0, loff + 2, 1, c->b4_stride, 1, sh, f_scale, max_px);
            av1_lf_sb_line_c(c, v8, v16, doff, 1, c->uv_stride, m0, m1, 0, loff + 3, 1, c->b4_stride, 1, sh, f_scale, max_px);
        }
    }
}

void ktv_av1_mt_lf_v_worker_run(int64_t id) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->lf_ready) return;
    int32_t n_stripes = (c->lf_ih4 + 7) >> 3;
    for (;;) {
        int32_t stripe = __atomic_fetch_add(&c->lf_next_v_row, 1, __ATOMIC_RELAXED);
        if (stripe < 0 || stripe >= n_stripes) break;
        int32_t sby = stripe >> 2;
        int32_t y0_4 = (stripe & 3) * 8;
        if (sby >= c->sb128h) break;
        for (int32_t sbx = 0; sbx < c->sb128w; sbx++) av1_lf_filter_sb_v_slice_c(c, sbx, sby, y0_4, y0_4 + 8);
    }
}

void ktv_av1_mt_lf_h_worker_run(int64_t id) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->lf_ready) return;
    int32_t n_stripes = (c->lf_iw4 + 15) >> 4;
    for (;;) {
        int32_t stripe = __atomic_fetch_add(&c->lf_next_h_col, 1, __ATOMIC_RELAXED);
        if (stripe < 0 || stripe >= n_stripes) break;
        int32_t sbx = stripe >> 1;
        int32_t x0_4 = (stripe & 1) * 16;
        if (sbx >= c->sb128w) break;
        for (int32_t sby = 0; sby < c->sb128h; sby++) av1_lf_filter_sb_h_slice_c(c, sbx, sby, x0_4, x0_4 + 16);
    }
}

void ktv_av1_mt_cdef_setup(
    int64_t id, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t damping, int32_t src_is_pre_lr, ktv_i32_ro y_str, ktv_i32_ro uv_str) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    c->cdef_ready = 0;
    if (!c->in_use || pw <= 0 || ph <= 0 || iw4 <= 0 || ih4 <= 0 || damping < 0 || damping > 16) return;
    if (!y_str.data || y_str.len < 8 || !uv_str.data || uv_str.len < 8) return;
    if (!c->lf_masks_u16 || !c->lf_cdef_u8) return;
    if (((iw4 + 31) >> 5) > c->sb128w || ((ih4 + 31) >> 5) > c->sb128h) return;
    int32_t upw = (pw + c->ss_hor) >> c->ss_hor, uph = (ph + c->ss_ver) >> c->ss_ver;
    if (c->bd > 8) {
        const uint16_t *sy = src_is_pre_lr ? c->pre_lr_y16 : c->post_lf_y16;
        int64_t syl = src_is_pre_lr ? c->pre_lr_y16_len : c->post_lf_y16_len;
        if (!c->dst_y16 || !sy || !ktv_plane_bounds_ok(c->y_slot_cap, 0, c->y_stride, pw, ph) ||
            !ktv_plane_bounds_ok(syl, 0, c->y_stride, pw, ph)) return;
        if (c->has_chroma) {
            const uint16_t *su = src_is_pre_lr ? c->pre_lr_u16 : c->post_lf_u16;
            const uint16_t *sv = src_is_pre_lr ? c->pre_lr_v16 : c->post_lf_v16;
            int64_t sul = src_is_pre_lr ? c->pre_lr_u16_len : c->post_lf_u16_len;
            int64_t svl = src_is_pre_lr ? c->pre_lr_v16_len : c->post_lf_v16_len;
            if (!c->dst_u16 || !c->dst_v16 || !su || !sv ||
                !ktv_plane_bounds_ok(c->uv_slot_cap, 0, c->uv_stride, upw, uph) ||
                !ktv_plane_bounds_ok(sul, 0, c->uv_stride, upw, uph) ||
                !ktv_plane_bounds_ok(svl, 0, c->uv_stride, upw, uph)) return;
        }
    } else {
        const uint8_t *sy = src_is_pre_lr ? c->pre_lr_y : c->post_lf_y;
        int64_t syl = src_is_pre_lr ? c->pre_lr_y_len : c->post_lf_y_len;
        if (!c->dst_y || !sy || !ktv_plane_bounds_ok(c->y_slot_cap, 0, c->y_stride, pw, ph) ||
            !ktv_plane_bounds_ok(syl, 0, c->y_stride, pw, ph)) return;
        if (c->has_chroma) {
            const uint8_t *su = src_is_pre_lr ? c->pre_lr_u : c->post_lf_u;
            const uint8_t *sv = src_is_pre_lr ? c->pre_lr_v : c->post_lf_v;
            int64_t sul = src_is_pre_lr ? c->pre_lr_u_len : c->post_lf_u_len;
            int64_t svl = src_is_pre_lr ? c->pre_lr_v_len : c->post_lf_v_len;
            if (!c->dst_u || !c->dst_v || !su || !sv ||
                !ktv_plane_bounds_ok(c->uv_slot_cap, 0, c->uv_stride, upw, uph) ||
                !ktv_plane_bounds_ok(sul, 0, c->uv_stride, upw, uph) ||
                !ktv_plane_bounds_ok(svl, 0, c->uv_stride, upw, uph)) return;
        }
    }

    c->cdef_pw = pw; c->cdef_ph = ph;
    c->cdef_iw4 = iw4; c->cdef_ih4 = ih4;
    c->cdef_damping = damping;
    c->cdef_src_pre_lr = src_is_pre_lr;
    for (int i = 0; i < 8; i++) { c->cdef_y_str[i] = y_str.data[i]; c->cdef_uv_str[i] = uv_str.data[i]; }
    c->cdef_ready = 1;
    __atomic_store_n(&c->cdef_next_sby, 0, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

static inline int32_t av1_cdef_adj_c(int32_t strength, int32_t variance) {
    if (variance == 0) return 0;
    int32_t v = variance >> 6;
    int32_t i = (v > 1) ? av1_imin(12, 31 - __builtin_clz((uint32_t)v)) : 0;
    return (strength * (4 + i) + 8) >> 4;
}

static inline int32_t av1_cdef_sec_c(int32_t lvl) {
    int32_t s = lvl & 3;
    return (s == 3) ? 4 : s;
}

static void av1_cdef_run_by_range(
    int32_t sby, int32_t by_start, int32_t by_end_in, int32_t bd, int32_t sb128w, int32_t iw4, int32_t ih4,
    int32_t pw, int32_t ph, int32_t ss_hor, int32_t ss_ver, int32_t has_chroma,
    int32_t damping, const int32_t *y_str, const int32_t *uv_str,
    const uint8_t *cdef_idx_base, const uint16_t *nsm_base, int64_t nsm_sb_stride,
    int64_t y_stride, int64_t uv_stride,
    ktv_bytes_rw dy8, ktv_bytes_rw du8, ktv_bytes_rw dv8,
    ktv_bytes_ro py8, ktv_bytes_ro pu8, ktv_bytes_ro pv8,
    ktv_u16_rw dy16, ktv_u16_rw du16, ktv_u16_rw dv16,
    ktv_u16_ro py16, ktv_u16_ro pu16, ktv_u16_ro pv16) {
    static const int32_t UV_DIRS_422_C[8] = { 7, 0, 2, 4, 5, 6, 6, 6 };
    int32_t bd_min8 = (bd > 8) ? (bd - 8) : 0;
    int32_t max_px = (1 << bd) - 1;
    int32_t damping_eff = damping + bd_min8;
    int32_t uv_damping = av1_imax(0, damping - 1);
    int32_t uv_damping_eff = av1_imax(0, damping_eff - 1);
    int32_t simd_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
    int32_t upw = (pw + ss_hor) >> ss_hor, uph = (ph + ss_ver) >> ss_ver;
    int32_t uv_w = 8 >> ss_hor, uv_h = 8 >> ss_ver;
    int32_t by_end = av1_imin(by_end_in, av1_imin((sby + 1) * 32, ih4));
    for (int32_t by = by_start; by < by_end; by += 2) {
        int32_t by_idx = (by & 30) >> 1;
        for (int32_t bx = 0; bx < iw4; bx += 2) {
            int64_t sb_idx = (int64_t)sby * sb128w + (bx >> 5);
            int32_t sb64_idx = ((by & 16) >> 3) + ((bx & 16) >> 4);
            int32_t cidx = (int8_t)cdef_idx_base[sb_idx * 4 + sb64_idx];
            if (cidx < 0 || cidx >= 8) continue;
            int32_t y_lvl = y_str[cidx], uv_lvl = uv_str[cidx];
            if (y_lvl == 0 && uv_lvl == 0) continue;
            const uint16_t *nsm_arr = nsm_base + sb_idx * nsm_sb_stride;
            uint32_t nsm = (uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 0)] |
                           ((uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 1)] << 16);
            if ((nsm & (3U << (bx & 30))) == 0) continue;
            int32_t y_pri = (y_lvl >> 2) << bd_min8;
            int32_t uv_pri = (uv_lvl >> 2) << bd_min8;
            int32_t variance = 0, dir = 0;
            if (y_pri != 0 || uv_pri != 0) {
                int64_t y_off = (int64_t)(by * 4) * y_stride + bx * 4;
                dir = (bd > 8) ?
                    av1_cdef_find_dir_u16_fast(py16.data + y_off, y_stride, bd_min8, &variance, simd_avx2) :
                    av1_cdef_find_dir_u8_fast(py8.data + y_off, y_stride, &variance, simd_avx2);
            }
            int32_t y_sec = av1_cdef_sec_c(y_lvl) << bd_min8;
            int32_t adj_pri = (y_pri != 0) ? av1_cdef_adj_c(y_pri, variance) : 0;
            if (adj_pri != 0 || y_sec != 0) {
                int32_t y_dir = (y_pri != 0) ? dir : 0;
                if (bd > 8) {
                    av1_cdef_filter_block_u16_fast(dy16.data, py16.data, y_stride, bx * 4, by * 4, 8, 8, pw, ph, adj_pri, y_sec, y_dir, damping_eff, bd_min8, max_px, simd_avx2);
                } else {
                    av1_cdef_filter_block_u8_fast(dy8.data, py8.data, y_stride, bx * 4, by * 4, 8, 8, pw, ph, adj_pri, y_sec, y_dir, damping, simd_avx2);
                }
            }
            if (has_chroma && uv_lvl != 0) {
                int32_t uv_sec = av1_cdef_sec_c(uv_lvl) << bd_min8;
                int32_t uv_dir = (uv_pri != 0) ? ((ss_hor == 1 && ss_ver == 0) ? UV_DIRS_422_C[dir] : dir) : 0;
                int32_t ux0 = (bx * 4) >> ss_hor, uy0 = (by * 4) >> ss_ver;
                if (bd > 8) {
                    av1_cdef_filter_block_u16_fast(du16.data, pu16.data, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph, uv_pri, uv_sec, uv_dir, uv_damping_eff, bd_min8, max_px, simd_avx2);
                    av1_cdef_filter_block_u16_fast(dv16.data, pv16.data, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph, uv_pri, uv_sec, uv_dir, uv_damping_eff, bd_min8, max_px, simd_avx2);
                } else {
                    av1_cdef_filter_block_u8_fast(du8.data, pu8.data, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph, uv_pri, uv_sec, uv_dir, uv_damping, simd_avx2);
                    av1_cdef_filter_block_u8_fast(dv8.data, pv8.data, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph, uv_pri, uv_sec, uv_dir, uv_damping, simd_avx2);
                }
            }
        }
    }
}

#define KTV_AV1_CDEF_IP_MAX_YS  2176
#define KTV_AV1_CDEF_IP_MAX_UVS 1152

#define KTV_AV1_CDEF_TILE_W   256
#define KTV_AV1_CDEF_TILE_YS  264
#define KTV_AV1_CDEF_TILE_UVS 264

#if KTV_X86
#define CDEF_U8_MEM4X8_RP(rp, base, dy, dx) \
    _mm256_set_m128i( \
        _mm_unpacklo_epi64(_mm_loadl_epi64((const __m128i *)((rp)[(base) + (dy) + 2] + (dx))), _mm_loadl_epi64((const __m128i *)((rp)[(base) + (dy) + 3] + (dx)))), \
        _mm_unpacklo_epi64(_mm_loadl_epi64((const __m128i *)((rp)[(base) + (dy) + 0] + (dx))), _mm_loadl_epi64((const __m128i *)((rp)[(base) + (dy) + 1] + (dx)))))

#define CDEF_U16_MEM2X8_RP(rp, base, dy, dx) \
    _mm256_set_m128i( \
        _mm_loadu_si128((const __m128i *)((rp)[(base) + (dy) + 1] + (dx))), \
        _mm_loadu_si128((const __m128i *)((rp)[(base) + (dy) + 0] + (dx))))

static inline uint32_t cdef_rd_u32(const uint8_t *p) { uint32_t v; memcpy(&v, p, 4); return v; }

#define CDEF_U8_MEM4X4_256(urp, vrp, dy, dx) \
    _mm256_set_m128i( \
        _mm_set_epi32((int32_t)cdef_rd_u32((vrp)[2 + (dy) + 3] + (dx)), (int32_t)cdef_rd_u32((vrp)[2 + (dy) + 2] + (dx)), \
                      (int32_t)cdef_rd_u32((vrp)[2 + (dy) + 1] + (dx)), (int32_t)cdef_rd_u32((vrp)[2 + (dy) + 0] + (dx))), \
        _mm_set_epi32((int32_t)cdef_rd_u32((urp)[2 + (dy) + 3] + (dx)), (int32_t)cdef_rd_u32((urp)[2 + (dy) + 2] + (dx)), \
                      (int32_t)cdef_rd_u32((urp)[2 + (dy) + 1] + (dx)), (int32_t)cdef_rd_u32((urp)[2 + (dy) + 0] + (dx))))

#define CDEF_U16_MEM4X4_RP(rp, dy, dx) \
    _mm256_set_m128i( \
        _mm_unpacklo_epi64(_mm_loadl_epi64((const __m128i *)((rp)[2 + (dy) + 2] + (dx))), _mm_loadl_epi64((const __m128i *)((rp)[2 + (dy) + 3] + (dx)))), \
        _mm_unpacklo_epi64(_mm_loadl_epi64((const __m128i *)((rp)[2 + (dy) + 0] + (dx))), _mm_loadl_epi64((const __m128i *)((rp)[2 + (dy) + 1] + (dx)))))

KTV_TARGET_AVX2 static KTV_NOINLINE void cdef_filter_8x8_u8_rp_avx2(
    uint8_t *dst8, const uint8_t *rp[12],
    int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap) {
    const int8_t *dy = AV1_CDEF_DY[dir & 7];
    const int8_t *dx = AV1_CDEF_DX[dir & 7];
    const int pk1 = (ptap & 3) | 2;
    const int16_t wp_val = (int16_t)((uint16_t)(uint8_t)ptap | ((uint16_t)(uint8_t)pk1 << 8));
    const int16_t ws_val = (int16_t)(2u | (1u << 8));
    const int8_t pmask_b = (int8_t)(psh >= 8 ? 0 : (0xFFu >> (uint32_t)psh));
    const int8_t smask_b = (int8_t)(ssh >= 8 ? 0 : (0xFFu >> (uint32_t)ssh));
    const int psh_c = psh < 8 ? psh : 0;
    const int ssh_c = ssh < 8 ? ssh : 0;
    const int both = pri && sec;

    for (int half = 0; half < 2; half++) {
        const int base = 2 + half * 4;
        const __m256i v_zero = _mm256_setzero_si256();
        __m256i px = CDEF_U8_MEM4X8_RP(rp, base, 0, 0);
        __m256i mn = px, mx = px;
        __m256i sum_lo = v_zero, sum_hi = v_zero;
        if (pri) {
            const __m256i v_pri = _mm256_set1_epi8((int8_t)pri);
            const __m256i v_pmask = _mm256_set1_epi8(pmask_b);
            const __m128i v_psh = _mm_cvtsi32_si128(psh_c);
            __m256i p0 = v_zero, pn0 = v_zero;
            if (both) {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[0], dx[0]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[1], dx[1]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 1);
            } else {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[0], dx[0]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[1], dx[1]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 0);
            }
            p0 = _mm256_sub_epi8(p0, pn0);
            __m256i p1 = v_zero, pn1 = v_zero;
            if (both) {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[2], dx[2]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[3], dx[3]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 1);
            } else {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[2], dx[2]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[3], dx[3]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 0);
            }
            p1 = _mm256_sub_epi8(p1, pn1);
            const __m256i w_p = _mm256_set1_epi16(wp_val);
            sum_lo = _mm256_maddubs_epi16(w_p, _mm256_unpacklo_epi8(p0, p1));
            sum_hi = _mm256_maddubs_epi16(w_p, _mm256_unpackhi_epi8(p0, p1));
        }
        if (sec) {
            const __m256i v_sec = _mm256_set1_epi8((int8_t)sec);
            const __m256i v_smask = _mm256_set1_epi8(smask_b);
            const __m128i v_ssh = _mm_cvtsi32_si128(ssh_c);
            __m256i s0 = v_zero, sn0 = v_zero;
            if (both) {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[4], dx[4]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[5], dx[5]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[6], dx[6]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[7], dx[7]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            } else {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[4], dx[4]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[5], dx[5]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[6], dx[6]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[7], dx[7]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            }
            s0 = _mm256_sub_epi8(s0, sn0);
            __m256i s1 = v_zero, sn1 = v_zero;
            if (both) {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[8], dx[8]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[9], dx[9]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[10], dx[10]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[11], dx[11]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            } else {
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[8], dx[8]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[9], dx[9]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[10], dx[10]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
                CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X8_RP(rp, base, dy[11], dx[11]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            }
            s1 = _mm256_sub_epi8(s1, sn1);
            const __m256i w_s = _mm256_set1_epi16(ws_val);
            sum_lo = _mm256_add_epi16(sum_lo, _mm256_maddubs_epi16(w_s, _mm256_unpacklo_epi8(s0, s1)));
            sum_hi = _mm256_add_epi16(sum_hi, _mm256_maddubs_epi16(w_s, _mm256_unpackhi_epi8(s0, s1)));
        }
        const __m256i v_eight = _mm256_set1_epi16(8);
        __m256i adj_lo = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum_lo, _mm256_cmpgt_epi16(v_zero, sum_lo)), v_eight), 4);
        __m256i adj_hi = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum_hi, _mm256_cmpgt_epi16(v_zero, sum_hi)), v_eight), 4);
        __m256i out = _mm256_packus_epi16(_mm256_add_epi16(_mm256_unpacklo_epi8(px, v_zero), adj_lo), _mm256_add_epi16(_mm256_unpackhi_epi8(px, v_zero), adj_hi));
        if (both) out = _mm256_min_epu8(_mm256_max_epu8(out, mn), mx);
        _mm256_storeu_si256((__m256i *)(dst8 + half * 32), out);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void cdef_filter_4x4_uv_u8_rp_avx2(
    uint8_t u_out[16], uint8_t v_out[16], const uint8_t *urp[8], const uint8_t *vrp[8],
    int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap) {
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_eight = _mm256_set1_epi16(8);
    const int8_t *dy = AV1_CDEF_DY[dir & 7];
    const int8_t *dx = AV1_CDEF_DX[dir & 7];
    const int both = pri && sec;
    const int pk1 = (ptap & 3) | 2;
    const __m256i w_p = _mm256_set1_epi16((int16_t)((uint16_t)(uint8_t)ptap | ((uint16_t)(uint8_t)pk1 << 8)));
    const __m256i w_s = _mm256_set1_epi16((int16_t)(2u | (1u << 8)));

    __m256i px = CDEF_U8_MEM4X4_256(urp, vrp, 0, 0);
    __m256i mn = px, mx = px;
    __m256i sum_lo = v_zero, sum_hi = v_zero;
    if (pri) {
        const __m256i v_pri = _mm256_set1_epi8((int8_t)pri);
        const __m256i v_pmask = _mm256_set1_epi8((int8_t)(psh >= 8 ? 0 : (0xFFu >> (uint32_t)psh)));
        const __m128i v_psh = _mm_cvtsi32_si128(psh < 8 ? psh : 0);
        __m256i p0 = v_zero, p1 = v_zero, pn0 = v_zero, pn1 = v_zero;
        if (both) {
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[0], dx[0]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[1], dx[1]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[2], dx[2]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[3], dx[3]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 1);
        } else {
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[0], dx[0]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[1], dx[1]), px, mn, mx, p0, pn0, v_pri, v_psh, v_pmask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[2], dx[2]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[3], dx[3]), px, mn, mx, p1, pn1, v_pri, v_psh, v_pmask, v_zero, 1, 0);
        }
        p0 = _mm256_sub_epi8(p0, pn0);
        p1 = _mm256_sub_epi8(p1, pn1);
        sum_lo = _mm256_maddubs_epi16(w_p, _mm256_unpacklo_epi8(p0, p1));
        sum_hi = _mm256_maddubs_epi16(w_p, _mm256_unpackhi_epi8(p0, p1));
    }
    if (sec) {
        const __m256i v_sec = _mm256_set1_epi8((int8_t)sec);
        const __m256i v_smask = _mm256_set1_epi8((int8_t)(ssh >= 8 ? 0 : (0xFFu >> (uint32_t)ssh)));
        const __m128i v_ssh = _mm_cvtsi32_si128(ssh < 8 ? ssh : 0);
        __m256i s0 = v_zero, s1 = v_zero, sn0 = v_zero, sn1 = v_zero;
        if (both) {
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[4], dx[4]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[5], dx[5]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[6], dx[6]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[7], dx[7]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[8], dx[8]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[9], dx[9]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[10], dx[10]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[11], dx[11]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 1);
        } else {
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[4], dx[4]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[5], dx[5]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[6], dx[6]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[7], dx[7]), px, mn, mx, s0, sn0, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[8], dx[8]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[9], dx[9]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[10], dx[10]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
            CDEF_TAP_ACC_U8_256(CDEF_U8_MEM4X4_256(urp, vrp, dy[11], dx[11]), px, mn, mx, s1, sn1, v_sec, v_ssh, v_smask, v_zero, 1, 0);
        }
        s0 = _mm256_sub_epi8(s0, sn0);
        s1 = _mm256_sub_epi8(s1, sn1);
        sum_lo = _mm256_add_epi16(sum_lo, _mm256_maddubs_epi16(w_s, _mm256_unpacklo_epi8(s0, s1)));
        sum_hi = _mm256_add_epi16(sum_hi, _mm256_maddubs_epi16(w_s, _mm256_unpackhi_epi8(s0, s1)));
    }
    __m256i adj_lo = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum_lo, _mm256_cmpgt_epi16(v_zero, sum_lo)), v_eight), 4);
    __m256i adj_hi = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum_hi, _mm256_cmpgt_epi16(v_zero, sum_hi)), v_eight), 4);
    __m256i out = _mm256_packus_epi16(
        _mm256_add_epi16(_mm256_unpacklo_epi8(px, v_zero), adj_lo),
        _mm256_add_epi16(_mm256_unpackhi_epi8(px, v_zero), adj_hi));
    if (both) out = _mm256_min_epu8(_mm256_max_epu8(out, mn), mx);
    _mm_storeu_si128((__m128i *)u_out, _mm256_castsi256_si128(out));
    _mm_storeu_si128((__m128i *)v_out, _mm256_extracti128_si256(out, 1));
}

KTV_TARGET_AVX2 static KTV_NOINLINE void cdef_filter_8x8_u16_rp_avx2(
    uint16_t dst8[64], const uint16_t *rp[12],
    int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap, int32_t max_px) {
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_eight = _mm256_set1_epi16(8);
    const __m256i v_maxpx = _mm256_set1_epi16((int16_t)max_px);
    const int8_t *dy = AV1_CDEF_DY[dir & 7];
    const int8_t *dx = AV1_CDEF_DX[dir & 7];
    const int both = pri && sec;
    const int pk1 = (ptap & 3) | 2;

    for (int32_t row = 0; row < 8; row += 2) {
        const int base = 2 + row;
        __m256i px = CDEF_U16_MEM2X8_RP(rp, base, 0, 0);
        __m256i sum = v_zero, mn = px, mx = px;
        if (pri) {
            const __m256i v_pri = _mm256_set1_epi16((int16_t)pri);
            const __m128i v_psh = _mm_cvtsi32_si128(psh);
            __m256i p0 = v_zero, p1 = v_zero;
            if (both) {
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[0], dx[0]), px, mn, mx, p0, v_pri, v_psh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[1], dx[1]), px, mn, mx, p0, v_pri, v_psh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[2], dx[2]), px, mn, mx, p1, v_pri, v_psh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[3], dx[3]), px, mn, mx, p1, v_pri, v_psh, 1);
            } else {
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[0], dx[0]), px, mn, mx, p0, v_pri, v_psh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[1], dx[1]), px, mn, mx, p0, v_pri, v_psh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[2], dx[2]), px, mn, mx, p1, v_pri, v_psh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[3], dx[3]), px, mn, mx, p1, v_pri, v_psh, 0);
            }
            __m256i wp0 = (ptap == 4) ? _mm256_slli_epi16(p0, 2) : _mm256_add_epi16(_mm256_slli_epi16(p0, 1), p0);
            __m256i wp1 = (pk1 == 2) ? _mm256_slli_epi16(p1, 1) : _mm256_add_epi16(_mm256_slli_epi16(p1, 1), p1);
            sum = _mm256_add_epi16(wp0, wp1);
        }
        if (sec) {
            const __m256i v_sec = _mm256_set1_epi16((int16_t)sec);
            const __m128i v_ssh = _mm_cvtsi32_si128(ssh);
            __m256i s0 = v_zero, s1 = v_zero;
            if (both) {
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[4], dx[4]), px, mn, mx, s0, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[5], dx[5]), px, mn, mx, s0, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[6], dx[6]), px, mn, mx, s0, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[7], dx[7]), px, mn, mx, s0, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[8], dx[8]), px, mn, mx, s1, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[9], dx[9]), px, mn, mx, s1, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[10], dx[10]), px, mn, mx, s1, v_sec, v_ssh, 1);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[11], dx[11]), px, mn, mx, s1, v_sec, v_ssh, 1);
            } else {
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[4], dx[4]), px, mn, mx, s0, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[5], dx[5]), px, mn, mx, s0, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[6], dx[6]), px, mn, mx, s0, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[7], dx[7]), px, mn, mx, s0, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[8], dx[8]), px, mn, mx, s1, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[9], dx[9]), px, mn, mx, s1, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[10], dx[10]), px, mn, mx, s1, v_sec, v_ssh, 0);
                CDEF_TAP_ACC_256(CDEF_U16_MEM2X8_RP(rp, base, dy[11], dx[11]), px, mn, mx, s1, v_sec, v_ssh, 0);
            }
            sum = _mm256_add_epi16(sum, _mm256_add_epi16(_mm256_slli_epi16(s0, 1), s1));
        }
        __m256i adj = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum, _mm256_cmpgt_epi16(v_zero, sum)), v_eight), 4);
        __m256i out = _mm256_add_epi16(px, adj);
        if (both) out = _mm256_min_epi16(_mm256_max_epi16(out, mn), mx);
        out = _mm256_min_epi16(_mm256_max_epi16(out, v_zero), v_maxpx);
        _mm256_storeu_si256((__m256i *)(dst8 + row * 8), out);
    }
}

KTV_TARGET_AVX2 static KTV_NOINLINE void cdef_filter_4x4_u16_rp_avx2(
    uint16_t dst4[16], const uint16_t *rp[8],
    int32_t pri, int32_t sec, int32_t dir,
    int32_t psh, int32_t ssh, int32_t ptap, int32_t max_px) {
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_eight = _mm256_set1_epi16(8);
    const __m256i v_maxpx = _mm256_set1_epi16((int16_t)max_px);
    const int8_t *dy = AV1_CDEF_DY[dir & 7];
    const int8_t *dx = AV1_CDEF_DX[dir & 7];
    const int both = pri && sec;
    const int pk1 = (ptap & 3) | 2;
    __m256i px = CDEF_U16_MEM4X4_RP(rp, 0, 0);
    __m256i sum = v_zero, mn = px, mx = px;
    if (pri) {
        const __m256i v_pri = _mm256_set1_epi16((int16_t)pri);
        const __m128i v_psh = _mm_cvtsi32_si128(psh);
        __m256i p0 = v_zero, p1 = v_zero;
        if (both) {
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[0], dx[0]), px, mn, mx, p0, v_pri, v_psh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[1], dx[1]), px, mn, mx, p0, v_pri, v_psh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[2], dx[2]), px, mn, mx, p1, v_pri, v_psh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[3], dx[3]), px, mn, mx, p1, v_pri, v_psh, 1);
        } else {
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[0], dx[0]), px, mn, mx, p0, v_pri, v_psh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[1], dx[1]), px, mn, mx, p0, v_pri, v_psh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[2], dx[2]), px, mn, mx, p1, v_pri, v_psh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[3], dx[3]), px, mn, mx, p1, v_pri, v_psh, 0);
        }
        __m256i wp0 = (ptap == 4) ? _mm256_slli_epi16(p0, 2) : _mm256_add_epi16(_mm256_slli_epi16(p0, 1), p0);
        __m256i wp1 = (pk1 == 2) ? _mm256_slli_epi16(p1, 1) : _mm256_add_epi16(_mm256_slli_epi16(p1, 1), p1);
        sum = _mm256_add_epi16(wp0, wp1);
    }
    if (sec) {
        const __m256i v_sec = _mm256_set1_epi16((int16_t)sec);
        const __m128i v_ssh = _mm_cvtsi32_si128(ssh);
        __m256i s0 = v_zero, s1 = v_zero;
        if (both) {
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[4], dx[4]), px, mn, mx, s0, v_sec, v_ssh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[5], dx[5]), px, mn, mx, s0, v_sec, v_ssh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[6], dx[6]), px, mn, mx, s0, v_sec, v_ssh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[7], dx[7]), px, mn, mx, s0, v_sec, v_ssh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[8], dx[8]), px, mn, mx, s1, v_sec, v_ssh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[9], dx[9]), px, mn, mx, s1, v_sec, v_ssh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[10], dx[10]), px, mn, mx, s1, v_sec, v_ssh, 1);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[11], dx[11]), px, mn, mx, s1, v_sec, v_ssh, 1);
        } else {
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[4], dx[4]), px, mn, mx, s0, v_sec, v_ssh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[5], dx[5]), px, mn, mx, s0, v_sec, v_ssh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[6], dx[6]), px, mn, mx, s0, v_sec, v_ssh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[7], dx[7]), px, mn, mx, s0, v_sec, v_ssh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[8], dx[8]), px, mn, mx, s1, v_sec, v_ssh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[9], dx[9]), px, mn, mx, s1, v_sec, v_ssh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[10], dx[10]), px, mn, mx, s1, v_sec, v_ssh, 0);
            CDEF_TAP_ACC_256(CDEF_U16_MEM4X4_RP(rp, dy[11], dx[11]), px, mn, mx, s1, v_sec, v_ssh, 0);
        }
        sum = _mm256_add_epi16(sum, _mm256_add_epi16(_mm256_slli_epi16(s0, 1), s1));
    }
    __m256i adj = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(sum, _mm256_cmpgt_epi16(v_zero, sum)), v_eight), 4);
    __m256i out = _mm256_add_epi16(px, adj);
    if (both) out = _mm256_min_epi16(_mm256_max_epi16(out, mn), mx);
    out = _mm256_min_epi16(_mm256_max_epi16(out, v_zero), v_maxpx);
    _mm256_storeu_si256((__m256i *)dst4, out);
}

static inline void cdef_flush_u8_8x8(uint8_t *dst, int64_t stride, const uint8_t buf[64]) {
    for (int r = 0; r < 8; r++) memcpy(dst + r * stride, buf + r * 8, 8);
}
static inline void cdef_flush_u8_4x4(uint8_t *dst, int64_t stride, const uint8_t buf[16]) {
    for (int r = 0; r < 4; r++) memcpy(dst + r * stride, buf + r * 4, 4);
}
static inline void cdef_flush_u16_8x8(uint16_t *dst, int64_t stride, const uint16_t buf[64]) {
    for (int r = 0; r < 8; r++) memcpy(dst + r * stride, buf + r * 8, 16);
}
static inline void cdef_flush_u16_4x4(uint16_t *dst, int64_t stride, const uint16_t buf[16]) {
    for (int r = 0; r < 4; r++) memcpy(dst + r * stride, buf + r * 4, 8);
}

static void cdef_fill_tmp_u8_top2(
    int16_t tmp[144], const uint8_t *src, const uint8_t *top2, int64_t top_s,
    int64_t stride, int32_t x0, int32_t y0, int32_t bw, int32_t bh, int32_t pw, int32_t ph) {
    for (int32_t r = -2; r < bh + 2; r++) {
        int32_t sy = y0 + r;
        int16_t *tr = tmp + (r + 2) * 12;
        if (sy < 0 || sy >= ph) {
            for (int32_t c = 0; c < 12; c++) tr[c] = -1;
        } else {
            const uint8_t *sr = (r < 0) ? (top2 + (int64_t)(r + 2) * top_s) : (src + (int64_t)sy * stride);
            for (int32_t c = -2; c < 10; c++) {
                int32_t sx = x0 + c;
                tr[c + 2] = (c < bw + 2 && sx >= 0 && sx < pw) ? (int16_t)sr[sx] : -1;
            }
        }
    }
}

static void cdef_fill_tmp_u16_top2(
    int16_t tmp[144], const uint16_t *src, const uint16_t *top2, int64_t top_s,
    int64_t stride, int32_t x0, int32_t y0, int32_t bw, int32_t bh, int32_t pw, int32_t ph) {
    for (int32_t r = -2; r < bh + 2; r++) {
        int32_t sy = y0 + r;
        int16_t *tr = tmp + (r + 2) * 12;
        if (sy < 0 || sy >= ph) {
            for (int32_t c = 0; c < 12; c++) tr[c] = -32768;
        } else {
            const uint16_t *sr = (r < 0) ? (top2 + (int64_t)(r + 2) * top_s) : (src + (int64_t)sy * stride);
            for (int32_t c = -2; c < 10; c++) {
                int32_t sx = x0 + c;
                tr[c + 2] = (c < bw + 2 && sx >= 0 && sx < pw) ? (int16_t)(sr[sx] & 0x7fffu) : -32768;
            }
        }
    }
}

KTV_TARGET_AVX2 static void av1_cdef_run_inplace_u8_band_avx2(
    uint8_t *y, uint8_t *u, uint8_t *v,
    const uint8_t *prev_y, const uint8_t *prev_u, const uint8_t *prev_v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t by_start, int32_t by_end,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    const int32_t *y_str, const int32_t *uv_str, const uint8_t *cdef_idx_base,
    const uint16_t *nsm_base, int64_t nsm_sb_stride, int32_t sb128w) {
    static const int32_t UV_DIRS_422_C[8] = { 7, 0, 2, 4, 5, 6, 6, 6 };
    _Alignas(32) uint8_t y_tbuf[2][2 * KTV_AV1_CDEF_IP_MAX_YS];
    _Alignas(32) uint8_t u_tbuf[2][2 * KTV_AV1_CDEF_IP_MAX_UVS];
    _Alignas(32) uint8_t v_tbuf[2][2 * KTV_AV1_CDEF_IP_MAX_UVS];
    int32_t uv_damping = av1_imax(0, damping - 1);
    int32_t upw = (pw + ss_hor) >> ss_hor, uph = (ph + ss_ver) >> ss_ver;
    int32_t uv_w = 8 >> ss_hor, uv_h = 8 >> ss_ver;
    int64_t y_top_s = y_stride, uv_top_s = uv_stride;
    const uint8_t *y_top = y_tbuf[0], *u_top = u_tbuf[0], *v_top = v_tbuf[0];
    int32_t y_ti = 0, uv_ti = 0;
    int32_t y_start = by_start * 4;
    if (y_start >= 2) {
        const uint8_t *src_py = prev_y ? prev_y : y;
        memcpy(y_tbuf[0], src_py + (int64_t)(y_start - 2) * y_stride, (size_t)pw);
        memcpy(y_tbuf[0] + y_top_s, src_py + (int64_t)(y_start - 1) * y_stride, (size_t)pw);
    }
    if (has_uv) {
        int32_t uy_start = y_start >> ss_ver;
        if (uy_start >= 2) {
            const uint8_t *src_pu = prev_u ? prev_u : u;
            const uint8_t *src_pv = prev_v ? prev_v : v;
            memcpy(u_tbuf[0], src_pu + (int64_t)(uy_start - 2) * uv_stride, (size_t)upw);
            memcpy(u_tbuf[0] + uv_top_s, src_pu + (int64_t)(uy_start - 1) * uv_stride, (size_t)upw);
            memcpy(v_tbuf[0], src_pv + (int64_t)(uy_start - 2) * uv_stride, (size_t)upw);
            memcpy(v_tbuf[0] + uv_top_s, src_pv + (int64_t)(uy_start - 1) * uv_stride, (size_t)upw);
        }
    }
    for (int32_t by = by_start; by < by_end && by < ih4; by += 2) {
        int32_t y0 = by * 4;
        int32_t uy0 = y0 >> ss_ver;
        int32_t sby = by >> 5;
        int32_t by_idx = (by & 30) >> 1;
        int32_t need_next = (by + 2 < by_end && y0 + 8 < ph) ? 1 : 0;
        int32_t need_next_uv = (has_uv && by + 2 < by_end && uy0 + 4 < uph) ? 1 : 0;
        uint8_t *y_tnext = y_tbuf[y_ti ^ 1];
        uint8_t *u_tnext = u_tbuf[uv_ti ^ 1];
        uint8_t *v_tnext = v_tbuf[uv_ti ^ 1];
        int32_t copied_next_y = 0, copied_next_uv = 0;

        uint8_t y_pend[2][64], u_pend[2][16], v_pend[2][16];
        int32_t yp_idx = 0, uvp_idx = 0;
        int32_t yp_valid = 0, yp_x = 0, yp_w = 0, yp_h = 0;
        int32_t uvp_valid = 0, uvp_x = 0, uvp_w = 0, uvp_h = 0;

        int32_t max_h_y = av1_imin(8, ph - y0);
        int32_t max_h_uv = av1_imin(uv_h, uph - uy0);
        int32_t interior_y_row = (max_h_y == 8 && y0 >= 2 && y0 + 10 <= ph) ? 1 : 0;
        int32_t interior_uv_row = (uv_w == 4 && max_h_uv == 4 && uy0 >= 2 && uy0 + 6 <= uph) ? 1 : 0;

        for (int32_t bx = 0; bx < iw4; bx += 2) {
            int64_t sb_idx = (int64_t)sby * sb128w + (bx >> 5);
            int32_t sb64_idx = ((by & 16) >> 3) + ((bx & 16) >> 4);
            int32_t cidx = (int8_t)cdef_idx_base[sb_idx * 4 + sb64_idx];
            if (cidx < 0 || cidx >= 8) continue;
            int32_t y_lvl = y_str[cidx], uv_lvl = uv_str[cidx];
            if (y_lvl == 0 && uv_lvl == 0) continue;
            const uint16_t *nsm_arr = nsm_base + sb_idx * nsm_sb_stride;
            uint32_t nsm = (uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 0)] |
                           ((uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 1)] << 16);
            if ((nsm & (3U << (bx & 30))) == 0) continue;

            int32_t x0 = bx * 4;
            int32_t y_pri = y_lvl >> 2, uv_pri = uv_lvl >> 2;
            int32_t variance = 0, dir = 0;
            if (y_pri != 0 || uv_pri != 0) {
                dir = cdef_find_dir_u8_avx2_inline(y + (int64_t)y0 * y_stride + x0, y_stride, &variance);
            }
            int32_t y_sec = av1_cdef_sec_c(y_lvl);
            int32_t adj_pri = (y_pri != 0) ? av1_cdef_adj_c(y_pri, variance) : 0;
            if (adj_pri != 0 || y_sec != 0) {
                if (!copied_next_y && need_next) {
                    memcpy(y_tnext, y + (int64_t)(y0 + 6) * y_stride, (size_t)pw);
                    memcpy(y_tnext + y_top_s, y + (int64_t)(y0 + 7) * y_stride, (size_t)pw);
                    copied_next_y = 1;
                }
                int32_t psh = adj_pri > 0 ? av1_imax(0, damping - (31 - __builtin_clz((uint32_t)adj_pri))) : 0;
                int32_t ssh = y_sec > 0 ? av1_imax(0, damping - (31 - __builtin_clz((uint32_t)y_sec))) : 0;
                int32_t ptap = 4 - (adj_pri & 1);
                int32_t y_dir = (y_pri != 0) ? dir : 0;
                uint8_t *cur_o = y_pend[yp_idx];
                int32_t max_w_y = av1_imin(8, pw - x0);
                if (interior_y_row && max_w_y == 8 && x0 >= 2 && x0 + 10 <= pw && adj_pri <= 15 && y_sec <= 4) {
                    const uint8_t *rp[12];
                    rp[0] = y_top + x0;
                    rp[1] = y_top + y_top_s + x0;
                    const uint8_t *yr = y + (int64_t)y0 * y_stride + x0;
                    for (int r = 0; r < 10; r++) rp[2 + r] = yr + (int64_t)r * y_stride;
                    cdef_filter_8x8_u8_rp_avx2(cur_o, rp, adj_pri, y_sec, y_dir, psh, ssh, ptap);
                } else {
                    int16_t tmp[144];
                    cdef_fill_tmp_u8_top2(tmp, y, y_top, y_top_s, y_stride, x0, y0, 8, 8, pw, ph);
                    cdef_filter_8x8_u8_avx2(cur_o, 8, tmp, max_w_y, max_h_y, adj_pri, y_sec, y_dir, psh, ssh, ptap);
                }
                if (yp_valid) {
                    if (yp_w == 8 && yp_h == 8) cdef_flush_u8_8x8(y + (int64_t)y0 * y_stride + yp_x, y_stride, y_pend[yp_idx ^ 1]);
                    else {
                        const uint8_t *pb = y_pend[yp_idx ^ 1];
                        for (int r = 0; r < yp_h; r++) memcpy(y + (int64_t)(y0 + r) * y_stride + yp_x, pb + r * 8, (size_t)yp_w);
                    }
                }
                yp_valid = 1; yp_x = x0; yp_w = max_w_y; yp_h = max_h_y; yp_idx ^= 1;
            }
            if (has_uv && uv_lvl != 0) {
                if (!copied_next_uv && need_next_uv) {
                    memcpy(u_tnext, u + (int64_t)(uy0 + 2) * uv_stride, (size_t)upw);
                    memcpy(u_tnext + uv_top_s, u + (int64_t)(uy0 + 3) * uv_stride, (size_t)upw);
                    memcpy(v_tnext, v + (int64_t)(uy0 + 2) * uv_stride, (size_t)upw);
                    memcpy(v_tnext + uv_top_s, v + (int64_t)(uy0 + 3) * uv_stride, (size_t)upw);
                    copied_next_uv = 1;
                }
                int32_t uv_sec = av1_cdef_sec_c(uv_lvl);
                int32_t uv_dir = (uv_pri != 0) ? ((ss_hor == 1 && ss_ver == 0) ? UV_DIRS_422_C[dir] : dir) : 0;
                int32_t ux0 = x0 >> ss_hor;
                int32_t max_w_uv = av1_imin(uv_w, upw - ux0);
                int32_t psh = uv_pri > 0 ? av1_imax(0, uv_damping - (31 - __builtin_clz((uint32_t)uv_pri))) : 0;
                int32_t ssh = uv_sec > 0 ? av1_imax(0, uv_damping - (31 - __builtin_clz((uint32_t)uv_sec))) : 0;
                int32_t ptap = 4 - (uv_pri & 1);
                uint8_t *cur_u = u_pend[uvp_idx], *cur_v = v_pend[uvp_idx];
                if (interior_uv_row && max_w_uv == 4 && ux0 >= 2 && ux0 + 6 <= upw && uv_pri <= 15 && uv_sec <= 4) {
                    const uint8_t *urp[8], *vrp[8];
                    urp[0] = u_top + ux0; urp[1] = u_top + uv_top_s + ux0;
                    vrp[0] = v_top + ux0; vrp[1] = v_top + uv_top_s + ux0;
                    const uint8_t *ur = u + (int64_t)uy0 * uv_stride + ux0;
                    const uint8_t *vr = v + (int64_t)uy0 * uv_stride + ux0;
                    for (int r = 0; r < 6; r++) { urp[2 + r] = ur + (int64_t)r * uv_stride; vrp[2 + r] = vr + (int64_t)r * uv_stride; }
                    cdef_filter_4x4_uv_u8_rp_avx2(cur_u, cur_v, urp, vrp, uv_pri, uv_sec, uv_dir, psh, ssh, ptap);
                } else {
                    int16_t tmp[144];
                    cdef_fill_tmp_u8_top2(tmp, u, u_top, uv_top_s, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph);
                    cdef_filter_8x8_u8_avx2(cur_u, uv_w, tmp, max_w_uv, max_h_uv, uv_pri, uv_sec, uv_dir, psh, ssh, ptap);
                    cdef_fill_tmp_u8_top2(tmp, v, v_top, uv_top_s, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph);
                    cdef_filter_8x8_u8_avx2(cur_v, uv_w, tmp, max_w_uv, max_h_uv, uv_pri, uv_sec, uv_dir, psh, ssh, ptap);
                }
                if (uvp_valid) {
                    if (uvp_w == 4 && uvp_h == 4) {
                        cdef_flush_u8_4x4(u + (int64_t)uy0 * uv_stride + uvp_x, uv_stride, u_pend[uvp_idx ^ 1]);
                        cdef_flush_u8_4x4(v + (int64_t)uy0 * uv_stride + uvp_x, uv_stride, v_pend[uvp_idx ^ 1]);
                    } else {
                        const uint8_t *ub = u_pend[uvp_idx ^ 1], *vb = v_pend[uvp_idx ^ 1];
                        for (int r = 0; r < uvp_h; r++) {
                            memcpy(u + (int64_t)(uy0 + r) * uv_stride + uvp_x, ub + r * uv_w, (size_t)uvp_w);
                            memcpy(v + (int64_t)(uy0 + r) * uv_stride + uvp_x, vb + r * uv_w, (size_t)uvp_w);
                        }
                    }
                }
                uvp_valid = 1; uvp_x = ux0; uvp_w = max_w_uv; uvp_h = max_h_uv; uvp_idx ^= 1;
            }
        }
        if (yp_valid) {
            if (yp_w == 8 && yp_h == 8) cdef_flush_u8_8x8(y + (int64_t)y0 * y_stride + yp_x, y_stride, y_pend[yp_idx ^ 1]);
            else {
                const uint8_t *pb = y_pend[yp_idx ^ 1];
                for (int r = 0; r < yp_h; r++) memcpy(y + (int64_t)(y0 + r) * y_stride + yp_x, pb + r * 8, (size_t)yp_w);
            }
        }
        if (uvp_valid) {
            if (uvp_w == 4 && uvp_h == 4) {
                cdef_flush_u8_4x4(u + (int64_t)uy0 * uv_stride + uvp_x, uv_stride, u_pend[uvp_idx ^ 1]);
                cdef_flush_u8_4x4(v + (int64_t)uy0 * uv_stride + uvp_x, uv_stride, v_pend[uvp_idx ^ 1]);
            } else {
                const uint8_t *ub = u_pend[uvp_idx ^ 1], *vb = v_pend[uvp_idx ^ 1];
                for (int r = 0; r < uvp_h; r++) {
                    memcpy(u + (int64_t)(uy0 + r) * uv_stride + uvp_x, ub + r * uv_w, (size_t)uvp_w);
                    memcpy(v + (int64_t)(uy0 + r) * uv_stride + uvp_x, vb + r * uv_w, (size_t)uvp_w);
                }
            }
        }
        if (need_next) {
            if (copied_next_y) { y_top = y_tnext; y_ti ^= 1; }
            else { y_top = y + (int64_t)(y0 + 6) * y_stride; }
        }
        if (need_next_uv) {
            if (copied_next_uv) { u_top = u_tnext; v_top = v_tnext; uv_ti ^= 1; }
            else { u_top = u + (int64_t)(uy0 + 2) * uv_stride; v_top = v + (int64_t)(uy0 + 2) * uv_stride; }
        }
    }
}

KTV_TARGET_AVX2 static void av1_cdef_run_inplace_u16_band_avx2(
    uint16_t *y, uint16_t *u, uint16_t *v,
    const uint16_t *prev_y, const uint16_t *prev_u, const uint16_t *prev_v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t by_start, int32_t by_end,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    const int32_t *y_str, const int32_t *uv_str, const uint8_t *cdef_idx_base,
    const uint16_t *nsm_base, int64_t nsm_sb_stride, int32_t sb128w, int32_t bd) {
    static const int32_t UV_DIRS_422_C[8] = { 7, 0, 2, 4, 5, 6, 6, 6 };
    _Alignas(32) uint16_t y_tbuf[2][2 * KTV_AV1_CDEF_IP_MAX_YS];
    _Alignas(32) uint16_t u_tbuf[2][2 * KTV_AV1_CDEF_IP_MAX_UVS];
    _Alignas(32) uint16_t v_tbuf[2][2 * KTV_AV1_CDEF_IP_MAX_UVS];
    int32_t bd_min8 = (bd > 8) ? (bd - 8) : 0;
    int32_t max_px = (1 << bd) - 1;
    int32_t damping_eff = damping + bd_min8;
    int32_t uv_damping_eff = av1_imax(0, damping_eff - 1);
    int32_t upw = (pw + ss_hor) >> ss_hor, uph = (ph + ss_ver) >> ss_ver;
    int32_t uv_w = 8 >> ss_hor, uv_h = 8 >> ss_ver;
    size_t y_bytes = (size_t)pw * sizeof(uint16_t);
    size_t u_bytes = (size_t)upw * sizeof(uint16_t);
    int64_t y_top_s = y_stride, uv_top_s = uv_stride;
    const uint16_t *y_top = y_tbuf[0], *u_top = u_tbuf[0], *v_top = v_tbuf[0];
    int32_t y_ti = 0, uv_ti = 0;
    int32_t y_start = by_start * 4;
    if (y_start >= 2) {
        const uint16_t *src_py = prev_y ? prev_y : y;
        memcpy(y_tbuf[0], src_py + (int64_t)(y_start - 2) * y_stride, y_bytes);
        memcpy(y_tbuf[0] + y_top_s, src_py + (int64_t)(y_start - 1) * y_stride, y_bytes);
    }
    if (has_uv) {
        int32_t uy_start = y_start >> ss_ver;
        if (uy_start >= 2) {
            const uint16_t *src_pu = prev_u ? prev_u : u;
            const uint16_t *src_pv = prev_v ? prev_v : v;
            memcpy(u_tbuf[0], src_pu + (int64_t)(uy_start - 2) * uv_stride, u_bytes);
            memcpy(u_tbuf[0] + uv_top_s, src_pu + (int64_t)(uy_start - 1) * uv_stride, u_bytes);
            memcpy(v_tbuf[0], src_pv + (int64_t)(uy_start - 2) * uv_stride, u_bytes);
            memcpy(v_tbuf[0] + uv_top_s, src_pv + (int64_t)(uy_start - 1) * uv_stride, u_bytes);
        }
    }
    const int use_avx2 = max_px <= 1023;
    for (int32_t by = by_start; by < by_end && by < ih4; by += 2) {
        int32_t y0 = by * 4;
        int32_t uy0 = y0 >> ss_ver;
        int32_t sby = by >> 5;
        int32_t by_idx = (by & 30) >> 1;
        int32_t need_next = (by + 2 < by_end && y0 + 8 < ph) ? 1 : 0;
        int32_t need_next_uv = (has_uv && by + 2 < by_end && uy0 + 4 < uph) ? 1 : 0;
        uint16_t *y_tnext = y_tbuf[y_ti ^ 1];
        uint16_t *u_tnext = u_tbuf[uv_ti ^ 1];
        uint16_t *v_tnext = v_tbuf[uv_ti ^ 1];
        int32_t copied_next_y = 0, copied_next_uv = 0;

        uint16_t y_pend[2][64], u_pend[2][16], v_pend[2][16];
        int32_t yp_idx = 0, uvp_idx = 0;
        int32_t yp_valid = 0, yp_x = 0, yp_w = 0, yp_h = 0;
        int32_t uvp_valid = 0, uvp_x = 0, uvp_w = 0, uvp_h = 0;

        int32_t max_h_y = av1_imin(8, ph - y0);
        int32_t max_h_uv = av1_imin(uv_h, uph - uy0);
        int32_t interior_y_row = (use_avx2 && max_h_y == 8 && y0 >= 2 && y0 + 10 <= ph) ? 1 : 0;
        int32_t interior_uv_row = (use_avx2 && uv_w == 4 && max_h_uv == 4 && uy0 >= 2 && uy0 + 6 <= uph) ? 1 : 0;

        for (int32_t bx = 0; bx < iw4; bx += 2) {
            int64_t sb_idx = (int64_t)sby * sb128w + (bx >> 5);
            int32_t sb64_idx = ((by & 16) >> 3) + ((bx & 16) >> 4);
            int32_t cidx = (int8_t)cdef_idx_base[sb_idx * 4 + sb64_idx];
            if (cidx < 0 || cidx >= 8) continue;
            int32_t y_lvl = y_str[cidx], uv_lvl = uv_str[cidx];
            if (y_lvl == 0 && uv_lvl == 0) continue;
            const uint16_t *nsm_arr = nsm_base + sb_idx * nsm_sb_stride;
            uint32_t nsm = (uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 0)] |
                           ((uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 1)] << 16);
            if ((nsm & (3U << (bx & 30))) == 0) continue;

            int32_t x0 = bx * 4;
            int32_t y_pri = (y_lvl >> 2) << bd_min8, uv_pri = (uv_lvl >> 2) << bd_min8;
            int32_t variance = 0, dir = 0;
            if (y_pri != 0 || uv_pri != 0) {
                dir = cdef_find_dir_u16_avx2_inline(y + (int64_t)y0 * y_stride + x0, y_stride, bd_min8, &variance);
            }
            int32_t y_sec = av1_cdef_sec_c(y_lvl) << bd_min8;
            int32_t adj_pri = (y_pri != 0) ? av1_cdef_adj_c(y_pri, variance) : 0;
            if (adj_pri != 0 || y_sec != 0) {
                if (!copied_next_y && need_next) {
                    memcpy(y_tnext, y + (int64_t)(y0 + 6) * y_stride, y_bytes);
                    memcpy(y_tnext + y_top_s, y + (int64_t)(y0 + 7) * y_stride, y_bytes);
                    copied_next_y = 1;
                }
                int32_t psh = adj_pri > 0 ? av1_imax(0, damping_eff - (31 - __builtin_clz((uint32_t)adj_pri))) : 0;
                int32_t ssh = y_sec > 0 ? av1_imax(0, damping_eff - (31 - __builtin_clz((uint32_t)y_sec))) : 0;
                int32_t ptap = 4 - ((adj_pri >> (uint32_t)bd_min8) & 1);
                int32_t y_dir = (y_pri != 0) ? dir : 0;
                uint16_t *cur_o = y_pend[yp_idx];
                int32_t max_w_y = av1_imin(8, pw - x0);
                if (interior_y_row && max_w_y == 8 && x0 >= 2 && x0 + 10 <= pw && adj_pri <= 32767 && y_sec <= 32767) {
                    const uint16_t *rp[12];
                    rp[0] = y_top + x0;
                    rp[1] = y_top + y_top_s + x0;
                    const uint16_t *yr = y + (int64_t)y0 * y_stride + x0;
                    for (int r = 0; r < 10; r++) rp[2 + r] = yr + (int64_t)r * y_stride;
                    cdef_filter_8x8_u16_rp_avx2(cur_o, rp, adj_pri, y_sec, y_dir, psh, ssh, ptap, max_px);
                } else {
                    int16_t tmp[144];
                    cdef_fill_tmp_u16_top2(tmp, y, y_top, y_top_s, y_stride, x0, y0, 8, 8, pw, ph);
                    if (use_avx2 && adj_pri <= 32767 && y_sec <= 32767) {
                        cdef_filter_8x8_u16_avx2(cur_o, 8, tmp, max_w_y, max_h_y, adj_pri, y_sec, y_dir, psh, ssh, ptap, max_px);
                    } else {
                        cdef_filter_8x8_u16_scalar(cur_o, y + (int64_t)y0 * y_stride + x0, 8, tmp, max_w_y, max_h_y, adj_pri, y_sec, y_dir, psh, ssh, ptap, max_px);
                    }
                }
                if (yp_valid) {
                    if (yp_w == 8 && yp_h == 8) cdef_flush_u16_8x8(y + (int64_t)y0 * y_stride + yp_x, y_stride, y_pend[yp_idx ^ 1]);
                    else {
                        const uint16_t *pb = y_pend[yp_idx ^ 1];
                        for (int r = 0; r < yp_h; r++) memcpy(y + (int64_t)(y0 + r) * y_stride + yp_x, pb + r * 8, (size_t)yp_w * sizeof(uint16_t));
                    }
                }
                yp_valid = 1; yp_x = x0; yp_w = max_w_y; yp_h = max_h_y; yp_idx ^= 1;
            }
            if (has_uv && uv_lvl != 0) {
                if (!copied_next_uv && need_next_uv) {
                    memcpy(u_tnext, u + (int64_t)(uy0 + 2) * uv_stride, u_bytes);
                    memcpy(u_tnext + uv_top_s, u + (int64_t)(uy0 + 3) * uv_stride, u_bytes);
                    memcpy(v_tnext, v + (int64_t)(uy0 + 2) * uv_stride, u_bytes);
                    memcpy(v_tnext + uv_top_s, v + (int64_t)(uy0 + 3) * uv_stride, u_bytes);
                    copied_next_uv = 1;
                }
                int32_t uv_sec = av1_cdef_sec_c(uv_lvl) << bd_min8;
                int32_t uv_dir = (uv_pri != 0) ? ((ss_hor == 1 && ss_ver == 0) ? UV_DIRS_422_C[dir] : dir) : 0;
                int32_t ux0 = x0 >> ss_hor;
                int32_t max_w_uv = av1_imin(uv_w, upw - ux0);
                int32_t psh = uv_pri > 0 ? av1_imax(0, uv_damping_eff - (31 - __builtin_clz((uint32_t)uv_pri))) : 0;
                int32_t ssh = uv_sec > 0 ? av1_imax(0, uv_damping_eff - (31 - __builtin_clz((uint32_t)uv_sec))) : 0;
                int32_t ptap = 4 - ((uv_pri >> (uint32_t)bd_min8) & 1);
                uint16_t *cur_u = u_pend[uvp_idx], *cur_v = v_pend[uvp_idx];
                if (interior_uv_row && max_w_uv == 4 && ux0 >= 2 && ux0 + 6 <= upw && uv_pri <= 32767 && uv_sec <= 32767) {
                    const uint16_t *urp[8], *vrp[8];
                    urp[0] = u_top + ux0; urp[1] = u_top + uv_top_s + ux0;
                    vrp[0] = v_top + ux0; vrp[1] = v_top + uv_top_s + ux0;
                    const uint16_t *ur = u + (int64_t)uy0 * uv_stride + ux0;
                    const uint16_t *vr = v + (int64_t)uy0 * uv_stride + ux0;
                    for (int r = 0; r < 6; r++) { urp[2 + r] = ur + (int64_t)r * uv_stride; vrp[2 + r] = vr + (int64_t)r * uv_stride; }
                    cdef_filter_4x4_u16_rp_avx2(cur_u, urp, uv_pri, uv_sec, uv_dir, psh, ssh, ptap, max_px);
                    cdef_filter_4x4_u16_rp_avx2(cur_v, vrp, uv_pri, uv_sec, uv_dir, psh, ssh, ptap, max_px);
                } else {
                    int16_t tmp[144];
                    cdef_fill_tmp_u16_top2(tmp, u, u_top, uv_top_s, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph);
                    if (use_avx2 && uv_pri <= 32767 && uv_sec <= 32767) {
                        cdef_filter_8x8_u16_avx2(cur_u, uv_w, tmp, max_w_uv, max_h_uv, uv_pri, uv_sec, uv_dir, psh, ssh, ptap, max_px);
                    } else {
                        cdef_filter_8x8_u16_scalar(cur_u, u + (int64_t)uy0 * uv_stride + ux0, uv_w, tmp, max_w_uv, max_h_uv, uv_pri, uv_sec, uv_dir, psh, ssh, ptap, max_px);
                    }
                    cdef_fill_tmp_u16_top2(tmp, v, v_top, uv_top_s, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph);
                    if (use_avx2 && uv_pri <= 32767 && uv_sec <= 32767) {
                        cdef_filter_8x8_u16_avx2(cur_v, uv_w, tmp, max_w_uv, max_h_uv, uv_pri, uv_sec, uv_dir, psh, ssh, ptap, max_px);
                    } else {
                        cdef_filter_8x8_u16_scalar(cur_v, v + (int64_t)uy0 * uv_stride + ux0, uv_w, tmp, max_w_uv, max_h_uv, uv_pri, uv_sec, uv_dir, psh, ssh, ptap, max_px);
                    }
                }
                if (uvp_valid) {
                    if (uvp_w == 4 && uvp_h == 4) {
                        cdef_flush_u16_4x4(u + (int64_t)uy0 * uv_stride + uvp_x, uv_stride, u_pend[uvp_idx ^ 1]);
                        cdef_flush_u16_4x4(v + (int64_t)uy0 * uv_stride + uvp_x, uv_stride, v_pend[uvp_idx ^ 1]);
                    } else {
                        const uint16_t *ub = u_pend[uvp_idx ^ 1], *vb = v_pend[uvp_idx ^ 1];
                        for (int r = 0; r < uvp_h; r++) {
                            memcpy(u + (int64_t)(uy0 + r) * uv_stride + uvp_x, ub + r * uv_w, (size_t)uvp_w * sizeof(uint16_t));
                            memcpy(v + (int64_t)(uy0 + r) * uv_stride + uvp_x, vb + r * uv_w, (size_t)uvp_w * sizeof(uint16_t));
                        }
                    }
                }
                uvp_valid = 1; uvp_x = ux0; uvp_w = max_w_uv; uvp_h = max_h_uv; uvp_idx ^= 1;
            }
        }
        if (yp_valid) {
            if (yp_w == 8 && yp_h == 8) cdef_flush_u16_8x8(y + (int64_t)y0 * y_stride + yp_x, y_stride, y_pend[yp_idx ^ 1]);
            else {
                const uint16_t *pb = y_pend[yp_idx ^ 1];
                for (int r = 0; r < yp_h; r++) memcpy(y + (int64_t)(y0 + r) * y_stride + yp_x, pb + r * 8, (size_t)yp_w * sizeof(uint16_t));
            }
        }
        if (uvp_valid) {
            if (uvp_w == 4 && uvp_h == 4) {
                cdef_flush_u16_4x4(u + (int64_t)uy0 * uv_stride + uvp_x, uv_stride, u_pend[uvp_idx ^ 1]);
                cdef_flush_u16_4x4(v + (int64_t)uy0 * uv_stride + uvp_x, uv_stride, v_pend[uvp_idx ^ 1]);
            } else {
                const uint16_t *ub = u_pend[uvp_idx ^ 1], *vb = v_pend[uvp_idx ^ 1];
                for (int r = 0; r < uvp_h; r++) {
                    memcpy(u + (int64_t)(uy0 + r) * uv_stride + uvp_x, ub + r * uv_w, (size_t)uvp_w * sizeof(uint16_t));
                    memcpy(v + (int64_t)(uy0 + r) * uv_stride + uvp_x, vb + r * uv_w, (size_t)uvp_w * sizeof(uint16_t));
                }
            }
        }
        if (need_next) {
            if (copied_next_y) { y_top = y_tnext; y_ti ^= 1; }
            else { y_top = y + (int64_t)(y0 + 6) * y_stride; }
        }
        if (need_next_uv) {
            if (copied_next_uv) { u_top = u_tnext; v_top = v_tnext; uv_ti ^= 1; }
            else { u_top = u + (int64_t)(uy0 + 2) * uv_stride; v_top = v + (int64_t)(uy0 + 2) * uv_stride; }
        }
    }
}
#endif

static void av1_cdef_run_inplace_u8_band(
    uint8_t *y, uint8_t *u, uint8_t *v,
    const uint8_t *prev_y, const uint8_t *prev_u, const uint8_t *prev_v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t by_start, int32_t by_end,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    const int32_t *y_str, const int32_t *uv_str, const uint8_t *cdef_idx_base,
    const uint16_t *nsm_base, int64_t nsm_sb_stride, int32_t sb128w) {
    static const int32_t UV_DIRS_422_C[8] = { 7, 0, 2, 4, 5, 6, 6, 6 };
    if (by_start >= by_end) return;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        av1_cdef_run_inplace_u8_band_avx2(y, u, v, prev_y, prev_u, prev_v, y_stride, uv_stride,
            pw, ph, iw4, ih4, by_start, by_end, ss_hor, ss_ver, has_uv, damping,
            y_str, uv_str, cdef_idx_base, nsm_base, nsm_sb_stride, sb128w);
        return;
    }
#endif
    _Alignas(32) uint8_t y_strip[12 * KTV_AV1_CDEF_IP_MAX_YS];
    _Alignas(32) uint8_t u_strip[8 * KTV_AV1_CDEF_IP_MAX_UVS];
    _Alignas(32) uint8_t v_strip[8 * KTV_AV1_CDEF_IP_MAX_UVS];
    int32_t uv_damping = av1_imax(0, damping - 1);
    int32_t upw = (pw + ss_hor) >> ss_hor, uph = (ph + ss_ver) >> ss_ver;
    int32_t uv_w = 8 >> ss_hor, uv_h = 8 >> ss_ver;
    int32_t y_start = by_start * 4;
    if (y_start >= 2 && prev_y) {
        memcpy(y_strip, prev_y + (int64_t)(y_start - 2) * y_stride, (size_t)pw);
        memcpy(y_strip + y_stride, prev_y + (int64_t)(y_start - 1) * y_stride, (size_t)pw);
    }
    int32_t n0y = av1_imin(ph - y_start, 10);
    for (int32_t r = 0; r < n0y; r++) memcpy(y_strip + (int64_t)(2 + r) * y_stride, y + (int64_t)(y_start + r) * y_stride, (size_t)pw);
    if (has_uv) {
        int32_t uy_start = y_start >> ss_ver;
        if (uy_start >= 2 && prev_u && prev_v) {
            memcpy(u_strip, prev_u + (int64_t)(uy_start - 2) * uv_stride, (size_t)upw);
            memcpy(u_strip + uv_stride, prev_u + (int64_t)(uy_start - 1) * uv_stride, (size_t)upw);
            memcpy(v_strip, prev_v + (int64_t)(uy_start - 2) * uv_stride, (size_t)upw);
            memcpy(v_strip + uv_stride, prev_v + (int64_t)(uy_start - 1) * uv_stride, (size_t)upw);
        }
        int32_t n0u = av1_imin(uph - uy_start, 6);
        for (int32_t r = 0; r < n0u; r++) {
            memcpy(u_strip + (int64_t)(2 + r) * uv_stride, u + (int64_t)(uy_start + r) * uv_stride, (size_t)upw);
            memcpy(v_strip + (int64_t)(2 + r) * uv_stride, v + (int64_t)(uy_start + r) * uv_stride, (size_t)upw);
        }
    }
    for (int32_t by = by_start; by < by_end && by < ih4; by += 2) {
        int32_t y0 = by * 4;
        int32_t sby = by >> 5;
        int32_t by_idx = (by & 30) >> 1;
        int32_t py0 = (y0 >= 2) ? 2 : 0;
        const uint8_t *py_base = (y0 >= 2) ? y_strip : (y_strip + 2 * y_stride);
        if (by > by_start) {
            int32_t ncopy = av1_imin(8, av1_imax(0, ph - (y0 + 2)));
            for (int32_t r = 0; r < ncopy; r++) memcpy(y_strip + (int64_t)(4 + r) * y_stride, y + (int64_t)(y0 + 2 + r) * y_stride, (size_t)pw);
        }
        int32_t pph = py0 + av1_imin(ph - y0, 10);
        int32_t uy0 = y0 >> ss_ver;
        int32_t upy0 = (uy0 >= 2) ? 2 : 0;
        const uint8_t *pu_base = (uy0 >= 2) ? u_strip : (u_strip + 2 * uv_stride);
        const uint8_t *pv_base = (uy0 >= 2) ? v_strip : (v_strip + 2 * uv_stride);
        if (has_uv && by > by_start) {
            int32_t ncopy_u = av1_imin(4, av1_imax(0, uph - (uy0 + 2)));
            for (int32_t r = 0; r < ncopy_u; r++) {
                memcpy(u_strip + (int64_t)(4 + r) * uv_stride, u + (int64_t)(uy0 + 2 + r) * uv_stride, (size_t)upw);
                memcpy(v_strip + (int64_t)(4 + r) * uv_stride, v + (int64_t)(uy0 + 2 + r) * uv_stride, (size_t)upw);
            }
        }
        int32_t upph = upy0 + av1_imin(uph - uy0, 6);
        for (int32_t bx = 0; bx < iw4; bx += 2) {
            int64_t sb_idx = (int64_t)sby * sb128w + (bx >> 5);
            int32_t sb64_idx = ((by & 16) >> 3) + ((bx & 16) >> 4);
            int32_t cidx = (int8_t)cdef_idx_base[sb_idx * 4 + sb64_idx];
            if (cidx < 0 || cidx >= 8) continue;
            int32_t y_lvl = y_str[cidx], uv_lvl = uv_str[cidx];
            if (y_lvl == 0 && uv_lvl == 0) continue;
            const uint16_t *nsm_arr = nsm_base + sb_idx * nsm_sb_stride;
            uint32_t nsm = (uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 0)] |
                           ((uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 1)] << 16);
            if ((nsm & (3U << (bx & 30))) == 0) continue;
            int32_t y_pri = y_lvl >> 2, uv_pri = uv_lvl >> 2;
            int32_t variance = 0, dir = 0;
            if (y_pri != 0 || uv_pri != 0) {
                dir = av1_cdef_find_dir_u8_fast(py_base + (int64_t)py0 * y_stride + bx * 4, y_stride, &variance, 0);
            }
            int32_t y_sec = av1_cdef_sec_c(y_lvl);
            int32_t adj_pri = (y_pri != 0) ? av1_cdef_adj_c(y_pri, variance) : 0;
            if (adj_pri != 0 || y_sec != 0) {
                av1_cdef_filter_block_u8_rows(y, py_base, y_stride, bx * 4, y0, py0, 8, 8, pw, ph, pph,
                    adj_pri, y_sec, (y_pri != 0) ? dir : 0, damping, 0);
            }
            if (has_uv && uv_lvl != 0) {
                int32_t uv_sec = av1_cdef_sec_c(uv_lvl);
                int32_t uv_dir = (uv_pri != 0) ? ((ss_hor == 1 && ss_ver == 0) ? UV_DIRS_422_C[dir] : dir) : 0;
                int32_t ux0 = (bx * 4) >> ss_hor;
                av1_cdef_filter_block_u8_rows(u, pu_base, uv_stride, ux0, uy0, upy0, uv_w, uv_h, upw, uph, upph,
                    uv_pri, uv_sec, uv_dir, uv_damping, 0);
                av1_cdef_filter_block_u8_rows(v, pv_base, uv_stride, ux0, uy0, upy0, uv_w, uv_h, upw, uph, upph,
                    uv_pri, uv_sec, uv_dir, uv_damping, 0);
            }
        }
        if (by + 2 < by_end && y0 + 8 < ph) {
            int32_t nkeep = av1_imin(4, ph - (y0 + 6));
            for (int32_t r = 0; r < nkeep; r++) memcpy(y_strip + (int64_t)r * y_stride, y_strip + (int64_t)(8 + r) * y_stride, (size_t)pw);
        }
        if (has_uv && by + 2 < by_end && uy0 + 4 < uph) {
            int32_t nkeep_u = av1_imin(4, uph - (uy0 + 2));
            for (int32_t r = 0; r < nkeep_u; r++) {
                memcpy(u_strip + (int64_t)r * uv_stride, u_strip + (int64_t)(4 + r) * uv_stride, (size_t)upw);
                memcpy(v_strip + (int64_t)r * uv_stride, v_strip + (int64_t)(4 + r) * uv_stride, (size_t)upw);
            }
        }
    }
}

static void av1_cdef_run_inplace_u8(
    uint8_t *y, uint8_t *u, uint8_t *v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    const int32_t *y_str, const int32_t *uv_str, const uint8_t *cdef_idx_base,
    const uint16_t *nsm_base, int32_t sb128w) {
    av1_cdef_run_inplace_u8_band(y, u, v, NULL, NULL, NULL, y_stride, uv_stride, pw, ph, iw4, ih4, 0, ih4,
        ss_hor, ss_ver, has_uv, damping, y_str, uv_str, cdef_idx_base, nsm_base, 32, sb128w);
}

static void av1_cdef_run_inplace_u16_band(
    uint16_t *y, uint16_t *u, uint16_t *v,
    const uint16_t *prev_y, const uint16_t *prev_u, const uint16_t *prev_v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t by_start, int32_t by_end,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    const int32_t *y_str, const int32_t *uv_str, const uint8_t *cdef_idx_base,
    const uint16_t *nsm_base, int64_t nsm_sb_stride, int32_t sb128w, int32_t bd) {
    static const int32_t UV_DIRS_422_C[8] = { 7, 0, 2, 4, 5, 6, 6, 6 };
    if (by_start >= by_end) return;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        av1_cdef_run_inplace_u16_band_avx2(y, u, v, prev_y, prev_u, prev_v, y_stride, uv_stride,
            pw, ph, iw4, ih4, by_start, by_end, ss_hor, ss_ver, has_uv, damping,
            y_str, uv_str, cdef_idx_base, nsm_base, nsm_sb_stride, sb128w, bd);
        return;
    }
#endif
    _Alignas(32) uint16_t y_strip[12 * KTV_AV1_CDEF_IP_MAX_YS];
    _Alignas(32) uint16_t u_strip[8 * KTV_AV1_CDEF_IP_MAX_UVS];
    _Alignas(32) uint16_t v_strip[8 * KTV_AV1_CDEF_IP_MAX_UVS];
    int32_t bd_min8 = (bd > 8) ? (bd - 8) : 0;
    int32_t max_px = (1 << bd) - 1;
    int32_t damping_eff = damping + bd_min8;
    int32_t uv_damping_eff = av1_imax(0, damping_eff - 1);
    int32_t upw = (pw + ss_hor) >> ss_hor, uph = (ph + ss_ver) >> ss_ver;
    int32_t uv_w = 8 >> ss_hor, uv_h = 8 >> ss_ver;
    size_t y_bytes = (size_t)pw * sizeof(uint16_t);
    size_t u_bytes = (size_t)upw * sizeof(uint16_t);
    int32_t y_start = by_start * 4;
    if (y_start >= 2 && prev_y) {
        memcpy(y_strip, prev_y + (int64_t)(y_start - 2) * y_stride, y_bytes);
        memcpy(y_strip + y_stride, prev_y + (int64_t)(y_start - 1) * y_stride, y_bytes);
    }
    int32_t n0y = av1_imin(ph - y_start, 10);
    for (int32_t r = 0; r < n0y; r++) memcpy(y_strip + (int64_t)(2 + r) * y_stride, y + (int64_t)(y_start + r) * y_stride, y_bytes);
    if (has_uv) {
        int32_t uy_start = y_start >> ss_ver;
        if (uy_start >= 2 && prev_u && prev_v) {
            memcpy(u_strip, prev_u + (int64_t)(uy_start - 2) * uv_stride, u_bytes);
            memcpy(u_strip + uv_stride, prev_u + (int64_t)(uy_start - 1) * uv_stride, u_bytes);
            memcpy(v_strip, prev_v + (int64_t)(uy_start - 2) * uv_stride, u_bytes);
            memcpy(v_strip + uv_stride, prev_v + (int64_t)(uy_start - 1) * uv_stride, u_bytes);
        }
        int32_t n0u = av1_imin(uph - uy_start, 6);
        for (int32_t r = 0; r < n0u; r++) {
            memcpy(u_strip + (int64_t)(2 + r) * uv_stride, u + (int64_t)(uy_start + r) * uv_stride, u_bytes);
            memcpy(v_strip + (int64_t)(2 + r) * uv_stride, v + (int64_t)(uy_start + r) * uv_stride, u_bytes);
        }
    }
    for (int32_t by = by_start; by < by_end && by < ih4; by += 2) {
        int32_t y0 = by * 4;
        int32_t sby = by >> 5;
        int32_t by_idx = (by & 30) >> 1;
        int32_t py0 = (y0 >= 2) ? 2 : 0;
        const uint16_t *py_base = (y0 >= 2) ? y_strip : (y_strip + 2 * y_stride);
        if (by > by_start) {
            int32_t ncopy = av1_imin(8, av1_imax(0, ph - (y0 + 2)));
            for (int32_t r = 0; r < ncopy; r++) memcpy(y_strip + (int64_t)(4 + r) * y_stride, y + (int64_t)(y0 + 2 + r) * y_stride, y_bytes);
        }
        int32_t pph = py0 + av1_imin(ph - y0, 10);
        int32_t uy0 = y0 >> ss_ver;
        int32_t upy0 = (uy0 >= 2) ? 2 : 0;
        const uint16_t *pu_base = (uy0 >= 2) ? u_strip : (u_strip + 2 * uv_stride);
        const uint16_t *pv_base = (uy0 >= 2) ? v_strip : (v_strip + 2 * uv_stride);
        if (has_uv && by > by_start) {
            int32_t ncopy_u = av1_imin(4, av1_imax(0, uph - (uy0 + 2)));
            for (int32_t r = 0; r < ncopy_u; r++) {
                memcpy(u_strip + (int64_t)(4 + r) * uv_stride, u + (int64_t)(uy0 + 2 + r) * uv_stride, u_bytes);
                memcpy(v_strip + (int64_t)(4 + r) * uv_stride, v + (int64_t)(uy0 + 2 + r) * uv_stride, u_bytes);
            }
        }
        int32_t upph = upy0 + av1_imin(uph - uy0, 6);
        for (int32_t bx = 0; bx < iw4; bx += 2) {
            int64_t sb_idx = (int64_t)sby * sb128w + (bx >> 5);
            int32_t sb64_idx = ((by & 16) >> 3) + ((bx & 16) >> 4);
            int32_t cidx = (int8_t)cdef_idx_base[sb_idx * 4 + sb64_idx];
            if (cidx < 0 || cidx >= 8) continue;
            int32_t y_lvl = y_str[cidx], uv_lvl = uv_str[cidx];
            if (y_lvl == 0 && uv_lvl == 0) continue;
            const uint16_t *nsm_arr = nsm_base + sb_idx * nsm_sb_stride;
            uint32_t nsm = (uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 0)] |
                           ((uint32_t)nsm_arr[av1_noskip_idx_c(by_idx, 1)] << 16);
            if ((nsm & (3U << (bx & 30))) == 0) continue;
            int32_t y_pri = (y_lvl >> 2) << bd_min8, uv_pri = (uv_lvl >> 2) << bd_min8;
            int32_t variance = 0, dir = 0;
            if (y_pri != 0 || uv_pri != 0) {
                dir = av1_cdef_find_dir_u16_fast(py_base + (int64_t)py0 * y_stride + bx * 4, y_stride, bd_min8, &variance, 0);
            }
            int32_t y_sec = av1_cdef_sec_c(y_lvl) << bd_min8;
            int32_t adj_pri = (y_pri != 0) ? av1_cdef_adj_c(y_pri, variance) : 0;
            if (adj_pri != 0 || y_sec != 0) {
                av1_cdef_filter_block_u16_rows(y, py_base, y_stride, bx * 4, y0, py0, 8, 8, pw, ph, pph,
                    adj_pri, y_sec, (y_pri != 0) ? dir : 0, damping_eff, bd_min8, max_px, 0);
            }
            if (has_uv && uv_lvl != 0) {
                int32_t uv_sec = av1_cdef_sec_c(uv_lvl) << bd_min8;
                int32_t uv_dir = (uv_pri != 0) ? ((ss_hor == 1 && ss_ver == 0) ? UV_DIRS_422_C[dir] : dir) : 0;
                int32_t ux0 = (bx * 4) >> ss_hor;
                av1_cdef_filter_block_u16_rows(u, pu_base, uv_stride, ux0, uy0, upy0, uv_w, uv_h, upw, uph, upph,
                    uv_pri, uv_sec, uv_dir, uv_damping_eff, bd_min8, max_px, 0);
                av1_cdef_filter_block_u16_rows(v, pv_base, uv_stride, ux0, uy0, upy0, uv_w, uv_h, upw, uph, upph,
                    uv_pri, uv_sec, uv_dir, uv_damping_eff, bd_min8, max_px, 0);
            }
        }
        if (by + 2 < by_end && y0 + 8 < ph) {
            int32_t nkeep = av1_imin(4, ph - (y0 + 6));
            for (int32_t r = 0; r < nkeep; r++) memcpy(y_strip + (int64_t)r * y_stride, y_strip + (int64_t)(8 + r) * y_stride, y_bytes);
        }
        if (has_uv && by + 2 < by_end && uy0 + 4 < uph) {
            int32_t nkeep_u = av1_imin(4, uph - (uy0 + 2));
            for (int32_t r = 0; r < nkeep_u; r++) {
                memcpy(u_strip + (int64_t)r * uv_stride, u_strip + (int64_t)(4 + r) * uv_stride, u_bytes);
                memcpy(v_strip + (int64_t)r * uv_stride, v_strip + (int64_t)(4 + r) * uv_stride, u_bytes);
            }
        }
    }
}

static void av1_cdef_run_inplace_u16(
    uint16_t *y, uint16_t *u, uint16_t *v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    const int32_t *y_str, const int32_t *uv_str, const uint8_t *cdef_idx_base,
    const uint16_t *nsm_base, int32_t sb128w, int32_t bd) {
    av1_cdef_run_inplace_u16_band(y, u, v, NULL, NULL, NULL, y_stride, uv_stride, pw, ph, iw4, ih4, 0, ih4,
        ss_hor, ss_ver, has_uv, damping, y_str, uv_str, cdef_idx_base, nsm_base, 32, sb128w, bd);
}

void ktv_av1_cdef_frame_u8(
    ktv_bytes_rw y, ktv_bytes_rw u, ktv_bytes_rw v,
    ktv_bytes_ro pre_y, ktv_bytes_ro pre_u, ktv_bytes_ro pre_v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    ktv_i32_ro y_str, ktv_i32_ro uv_str, ktv_bytes_ro cdef_idx, ktv_u16_ro noskip,
    int32_t sb128w, int32_t sb128h) {
    if (pw <= 0 || ph <= 0 || iw4 <= 0 || ih4 <= 0 || sb128w <= 0 || sb128h <= 0 || damping < 0 || damping > 16) return;
    if (((iw4 + 31) >> 5) > sb128w || ((ih4 + 31) >> 5) > sb128h) return;
    int64_t nsb = 0;
    if (!ktv_mul_i64_ok(sb128w, sb128h, &nsb) || !y_str.data || y_str.len < 8 || !uv_str.data || uv_str.len < 8) return;
    if (!cdef_idx.data || cdef_idx.len < nsb * 4 || !noskip.data || noskip.len < nsb * 32) return;
    if (!y.data || !pre_y.data || !ktv_plane_bounds_ok(y.len, 0, y_stride, pw, ph) || !ktv_plane_bounds_ok(pre_y.len, 0, y_stride, pw, ph)) return;
    if (has_uv) {
        int32_t upw = (pw + ss_hor) >> ss_hor, uph = (ph + ss_ver) >> ss_ver;
        if (!u.data || !v.data || !pre_u.data || !pre_v.data ||
            !ktv_plane_bounds_ok(u.len, 0, uv_stride, upw, uph) || !ktv_plane_bounds_ok(v.len, 0, uv_stride, upw, uph) ||
            !ktv_plane_bounds_ok(pre_u.len, 0, uv_stride, upw, uph) || !ktv_plane_bounds_ok(pre_v.len, 0, uv_stride, upw, uph)) return;
    }
    if (pre_y.data == y.data && (!has_uv || (pre_u.data == u.data && pre_v.data == v.data)) &&
        y_stride <= KTV_AV1_CDEF_IP_MAX_YS && (!has_uv || (ss_ver == 1 && uv_stride <= KTV_AV1_CDEF_IP_MAX_UVS))) {
        av1_cdef_run_inplace_u8(y.data, u.data, v.data, y_stride, uv_stride, pw, ph, iw4, ih4,
            ss_hor, ss_ver, has_uv, damping, y_str.data, uv_str.data, cdef_idx.data, noskip.data, sb128w);
        return;
    }
    ktv_u16_rw z16w = {0, 0};
    ktv_u16_ro z16r = {0, 0};
    for (int32_t sby = 0; sby < sb128h; sby++) {
        av1_cdef_run_by_range(sby, sby * 32, (sby + 1) * 32, 8, sb128w, iw4, ih4, pw, ph, ss_hor, ss_ver, has_uv,
            damping, y_str.data, uv_str.data, cdef_idx.data, noskip.data, 32,
            y_stride, uv_stride, y, u, v, pre_y, pre_u, pre_v,
            z16w, z16w, z16w, z16r, z16r, z16r);
    }
}

void ktv_av1_cdef_frame_u16(
    ktv_u16_rw y, ktv_u16_rw u, ktv_u16_rw v,
    ktv_u16_ro pre_y, ktv_u16_ro pre_u, ktv_u16_ro pre_v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    ktv_i32_ro y_str, ktv_i32_ro uv_str, ktv_bytes_ro cdef_idx, ktv_u16_ro noskip,
    int32_t sb128w, int32_t sb128h, int32_t bd) {
    if (bd < 9 || bd > 16 || pw <= 0 || ph <= 0 || iw4 <= 0 || ih4 <= 0 || sb128w <= 0 || sb128h <= 0 || damping < 0 || damping > 16) return;
    if (((iw4 + 31) >> 5) > sb128w || ((ih4 + 31) >> 5) > sb128h) return;
    int64_t nsb = 0;
    if (!ktv_mul_i64_ok(sb128w, sb128h, &nsb) || !y_str.data || y_str.len < 8 || !uv_str.data || uv_str.len < 8) return;
    if (!cdef_idx.data || cdef_idx.len < nsb * 4 || !noskip.data || noskip.len < nsb * 32) return;
    if (!y.data || !pre_y.data || !ktv_plane_bounds_ok(y.len, 0, y_stride, pw, ph) || !ktv_plane_bounds_ok(pre_y.len, 0, y_stride, pw, ph)) return;
    if (has_uv) {
        int32_t upw = (pw + ss_hor) >> ss_hor, uph = (ph + ss_ver) >> ss_ver;
        if (!u.data || !v.data || !pre_u.data || !pre_v.data ||
            !ktv_plane_bounds_ok(u.len, 0, uv_stride, upw, uph) || !ktv_plane_bounds_ok(v.len, 0, uv_stride, upw, uph) ||
            !ktv_plane_bounds_ok(pre_u.len, 0, uv_stride, upw, uph) || !ktv_plane_bounds_ok(pre_v.len, 0, uv_stride, upw, uph)) return;
    }
    if (pre_y.data == y.data && (!has_uv || (pre_u.data == u.data && pre_v.data == v.data)) &&
        y_stride <= KTV_AV1_CDEF_IP_MAX_YS && (!has_uv || (ss_ver == 1 && uv_stride <= KTV_AV1_CDEF_IP_MAX_UVS))) {
        av1_cdef_run_inplace_u16(y.data, u.data, v.data, y_stride, uv_stride, pw, ph, iw4, ih4,
            ss_hor, ss_ver, has_uv, damping, y_str.data, uv_str.data, cdef_idx.data, noskip.data, sb128w, bd);
        return;
    }
    ktv_bytes_rw z8w = {0, 0};
    ktv_bytes_ro z8r = {0, 0};
    for (int32_t sby = 0; sby < sb128h; sby++) {
        av1_cdef_run_by_range(sby, sby * 32, (sby + 1) * 32, bd, sb128w, iw4, ih4, pw, ph, ss_hor, ss_ver, has_uv,
            damping, y_str.data, uv_str.data, cdef_idx.data, noskip.data, 32,
            y_stride, uv_stride, z8w, z8w, z8w, z8r, z8r, z8r,
            y, u, v, pre_y, pre_u, pre_v);
    }
}

void ktv_av1_mt_cdef_worker_run(int64_t id) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->cdef_ready) return;
    const uint8_t *sy8 = c->cdef_src_pre_lr ? c->pre_lr_y : c->post_lf_y;
    const uint8_t *su8 = c->cdef_src_pre_lr ? c->pre_lr_u : c->post_lf_u;
    const uint8_t *sv8 = c->cdef_src_pre_lr ? c->pre_lr_v : c->post_lf_v;
    int64_t sy8l = c->cdef_src_pre_lr ? c->pre_lr_y_len : c->post_lf_y_len;
    int64_t su8l = c->cdef_src_pre_lr ? c->pre_lr_u_len : c->post_lf_u_len;
    int64_t sv8l = c->cdef_src_pre_lr ? c->pre_lr_v_len : c->post_lf_v_len;
    const uint16_t *sy16 = c->cdef_src_pre_lr ? c->pre_lr_y16 : c->post_lf_y16;
    const uint16_t *su16 = c->cdef_src_pre_lr ? c->pre_lr_u16 : c->post_lf_u16;
    const uint16_t *sv16 = c->cdef_src_pre_lr ? c->pre_lr_v16 : c->post_lf_v16;
    int64_t sy16l = c->cdef_src_pre_lr ? c->pre_lr_y16_len : c->post_lf_y16_len;
    int64_t su16l = c->cdef_src_pre_lr ? c->pre_lr_u16_len : c->post_lf_u16_len;
    int64_t sv16l = c->cdef_src_pre_lr ? c->pre_lr_v16_len : c->post_lf_v16_len;

    ktv_bytes_rw dy8 = {c->dst_y, c->y_slot_cap}, du8 = {c->dst_u, c->uv_slot_cap}, dv8 = {c->dst_v, c->uv_slot_cap};
    ktv_bytes_ro py8 = {sy8, sy8l}, pu8 = {su8, su8l}, pv8 = {sv8, sv8l};
    ktv_u16_rw dy16 = {c->dst_y16, c->y_slot_cap}, du16 = {c->dst_u16, c->uv_slot_cap}, dv16 = {c->dst_v16, c->uv_slot_cap};
    ktv_u16_ro py16 = {sy16, sy16l}, pu16 = {su16, su16l}, pv16 = {sv16, sv16l};

    int32_t n_stripes = (c->cdef_ih4 + 7) >> 3;
    for (;;) {
        int32_t stripe = __atomic_fetch_add(&c->cdef_next_sby, 1, __ATOMIC_RELAXED);
        if (stripe < 0 || stripe >= n_stripes) break;
        int32_t by_start = stripe * 8;
        int32_t sby = by_start >> 5;
        if (sby >= c->sb128h) break;
        av1_cdef_run_by_range(sby, by_start, by_start + 8, c->bd, c->sb128w, c->cdef_iw4, c->cdef_ih4,
            c->cdef_pw, c->cdef_ph, c->ss_hor, c->ss_ver, c->has_chroma,
            c->cdef_damping, c->cdef_y_str, c->cdef_uv_str,
            c->lf_cdef_u8, c->lf_masks_u16 + 640, 672,
            c->y_stride, c->uv_stride, dy8, du8, dv8, py8, pu8, pv8,
            dy16, du16, dv16, py16, pu16, pv16);
    }
}

void ktv_av1_mt_lr_setup(
    int64_t id, int64_t dst_slot, int32_t w1, int32_t h, int32_t sr_sbh, int32_t rp,
    int32_t same_post_lf, int32_t ulog2_y, int32_t ulog2_uv,
    int32_t rtype_y, int32_t rtype_u, int32_t rtype_v) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    c->lr_ready = 0;
    if (!c->in_use || dst_slot < 0 || w1 <= 0 || h <= 0 || sr_sbh <= 0 || !c->lr_units_u8) return;
    if (ulog2_y < 6 || ulog2_y > 8 || ulog2_uv < 6 || ulog2_uv > 8) return;
    int64_t sy = 0, suv = 0;
    if (!ktv_mul_i64_ok(dst_slot, c->y_slot_cap, &sy) || !ktv_mul_i64_ok(dst_slot, c->uv_slot_cap, &suv)) return;
    int32_t cw1 = (w1 + c->ss_hor) >> c->ss_hor, ch = (h + c->ss_ver) >> c->ss_ver;
    int32_t allow_ip = (!c->sb128 && !same_post_lf && c->cdef_ready &&
        c->y_stride <= KTV_AV1_CDEF_IP_MAX_YS &&
        (!c->has_chroma || (c->ss_ver == 1 && c->uv_stride <= KTV_AV1_CDEF_IP_MAX_UVS))) ? 1 : 0;
    if (c->bd > 8) {
        if ((rp & 1) && (!c->pool_y16 || !ktv_span_bounds_ok(c->pool_y16_len, sy, c->y_slot_cap) ||
            (allow_ip ? (!c->post_lf_y16 || !ktv_plane_bounds_ok(c->post_lf_y16_len, 0, c->y_stride, w1, h)) :
                        (!c->pre_lr_y16 || (!same_post_lf && !c->post_lf_y16) || !ktv_plane_bounds_ok(c->pre_lr_y16_len, 0, c->y_stride, w1, h))))) return;
        if (c->has_chroma && (rp & 2) && (!c->pool_u16 || !ktv_span_bounds_ok(c->pool_u16_len, suv, c->uv_slot_cap) ||
            (allow_ip ? (!c->post_lf_u16 || !ktv_plane_bounds_ok(c->post_lf_u16_len, 0, c->uv_stride, cw1, ch)) :
                        (!c->pre_lr_u16 || (!same_post_lf && !c->post_lf_u16) || !ktv_plane_bounds_ok(c->pre_lr_u16_len, 0, c->uv_stride, cw1, ch))))) return;
        if (c->has_chroma && (rp & 4) && (!c->pool_v16 || !ktv_span_bounds_ok(c->pool_v16_len, suv, c->uv_slot_cap) ||
            (allow_ip ? (!c->post_lf_v16 || !ktv_plane_bounds_ok(c->post_lf_v16_len, 0, c->uv_stride, cw1, ch)) :
                        (!c->pre_lr_v16 || (!same_post_lf && !c->post_lf_v16) || !ktv_plane_bounds_ok(c->pre_lr_v16_len, 0, c->uv_stride, cw1, ch))))) return;
    } else {
        if ((rp & 1) && (!c->pool_y || !ktv_span_bounds_ok(c->pool_y_len, sy, c->y_slot_cap) ||
            (allow_ip ? (!c->post_lf_y || !ktv_plane_bounds_ok(c->post_lf_y_len, 0, c->y_stride, w1, h)) :
                        (!c->pre_lr_y || (!same_post_lf && !c->post_lf_y) || !ktv_plane_bounds_ok(c->pre_lr_y_len, 0, c->y_stride, w1, h))))) return;
        if (c->has_chroma && (rp & 2) && (!c->pool_u || !ktv_span_bounds_ok(c->pool_u_len, suv, c->uv_slot_cap) ||
            (allow_ip ? (!c->post_lf_u || !ktv_plane_bounds_ok(c->post_lf_u_len, 0, c->uv_stride, cw1, ch)) :
                        (!c->pre_lr_u || (!same_post_lf && !c->post_lf_u) || !ktv_plane_bounds_ok(c->pre_lr_u_len, 0, c->uv_stride, cw1, ch))))) return;
        if (c->has_chroma && (rp & 4) && (!c->pool_v || !ktv_span_bounds_ok(c->pool_v_len, suv, c->uv_slot_cap) ||
            (allow_ip ? (!c->post_lf_v || !ktv_plane_bounds_ok(c->post_lf_v_len, 0, c->uv_stride, cw1, ch)) :
                        (!c->pre_lr_v || (!same_post_lf && !c->post_lf_v) || !ktv_plane_bounds_ok(c->pre_lr_v_len, 0, c->uv_stride, cw1, ch))))) return;
    }

    c->lr_dst_slot = dst_slot;
    c->lr_w1 = w1; c->lr_h = h;
    c->lr_sr_sbh = sr_sbh;
    c->lr_rp = rp;
    c->lr_same_post_lf = same_post_lf;
    c->lr_ulog2[0] = ulog2_y; c->lr_ulog2[1] = ulog2_uv;
    c->lr_rest_type[0] = rtype_y; c->lr_rest_type[1] = rtype_u; c->lr_rest_type[2] = rtype_v;
    c->lr_ready = 1;
    __atomic_store_n(&c->lr_next_task, 0, __ATOMIC_RELAXED);
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

static int32_t av1_lr_mt_run_unit_ip(
    const ktv_av1_mt_ctx *c, int32_t plane, int64_t sb_idx, int32_t u_idx,
    int32_t x0, int32_t y0_in, int32_t unit_w, int32_t row_h,
    int32_t pw, int32_t ph, int32_t ssv,
    ktv_bytes_rw dst8, ktv_bytes_ro pre8, ktv_bytes_ro post8,
    ktv_u16_rw dst16, ktv_u16_ro pre16, ktv_u16_ro post16, int64_t stride,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1,
    int32_t use_ip, int32_t *have_left3, uint8_t left3_8[192], uint16_t left3_16[192]) {
    static const uint16_t AV1_SGR_PARAMS_C[32] = {
        140, 3236, 112, 2158, 93, 1618, 80, 1438, 70, 1295, 58, 1177, 47, 1079, 37, 996,
        30, 925, 25, 863, 0, 2589, 0, 1618, 0, 1177, 0, 925, 56, 0, 22, 0
    };
    int64_t u_off = (sb_idx * 12 + (int64_t)plane * 4 + u_idx) * 9;
    if (u_off < 0 || u_off + 9 > c->lr_units_u8_len) { if (have_left3) *have_left3 = 0; return 0; }
    const uint8_t *lu = c->lr_units_u8 + u_off;
    uint8_t rest_type = lu[0];
    if (rest_type == 0 || rest_type == 255) { if (have_left3) *have_left3 = 0; return 0; }

    int32_t mode = 0, w0 = 0, w1 = 0;
    uint32_t s0 = 0, s1 = 0;
    int16_t fh[7] = {0}, fv[7] = {0};
    if (rest_type == 2) {
        for (int k = 0; k < 3; k++) {
            int16_t hval = (int8_t)lu[1 + k], vval = (int8_t)lu[4 + k];
            fh[k] = hval; fh[6 - k] = hval;
            fv[k] = vval; fv[6 - k] = vval;
        }
        fh[3] = (int16_t)(-(fh[0] + fh[1] + fh[2]) * 2);
        fv[3] = (int16_t)(128 - (fv[0] + fv[1] + fv[2]) * 2);
    } else {
        int32_t idx = (int32_t)rest_type - 3;
        if (idx < 0 || idx >= 16) { if (have_left3) *have_left3 = 0; return 0; }
        s0 = AV1_SGR_PARAMS_C[idx * 2];
        s1 = AV1_SGR_PARAMS_C[idx * 2 + 1];
        w0 = (int8_t)lu[7];
        w1 = 128 - (w0 + (int8_t)lu[8]);
        mode = (s0 != 0 ? 1 : 0) + (s1 != 0 ? 2 : 0);
    }

    int32_t cy = y0_in;
    int32_t first_h = (cy == 0 ? 56 : 64) >> ssv;
    int32_t sh = av1_imin(first_h, row_h - cy);
    ktv_i16_ro fh_ro = {fh, 7}, fv_ro = {fv, 7};
    ktv_bytes_ro tmp_ro = {tmp.data, tmp.len};
    ktv_u16_ro tmp16_ro = {tmp16.data, tmp16.len};
    uint8_t next8[192];
    uint16_t next16[192];
    int32_t save_next = (use_ip && have_left3 && x0 + unit_w < pw && unit_w >= 3 && sh > 0 && sh <= 64) ? 1 : 0;
    while (sh > 0 && cy + sh <= row_h) {
        int32_t has_top = (cy > 0) ? 1 : 0;
        int32_t has_bot = (cy + sh < ph) ? 1 : 0;
        if (c->bd > 8) {
            ktv_av1_lr_pad_u16(tmp16, pre16, post16, stride, x0, cy, unit_w, sh, pw, ph, has_top, has_bot);
            if (use_ip && have_left3 && *have_left3 && x0 >= 3 && sh <= 64) {
                for (int32_t dy = 0; dy < sh; dy++) {
                    memcpy(tmp16.data + (int64_t)(dy + 3) * AV1_LR_STRIDE_C, left3_16 + dy * 3, 3 * sizeof(uint16_t));
                }
            }
            if (save_next) {
                for (int32_t dy = 0; dy < sh; dy++) {
                    memcpy(next16 + dy * 3, dst16.data + (int64_t)(cy + dy) * stride + (x0 + unit_w - 3), 3 * sizeof(uint16_t));
                }
            }
            if (mode == 0) {
                ktv_av1_lr_wiener_u16(dst16, stride, tmp16_ro, hor, x0, cy, unit_w, sh, fh_ro, fv_ro, c->bd);
            } else {
                ktv_av1_lr_sgr_u16(dst16, stride, tmp16_ro, sumsq, sum, d0, d1, x0, cy, unit_w, sh, s0, s1, w0, w1, c->bd);
            }
            if (save_next) memcpy(left3_16, next16, (size_t)sh * 3 * sizeof(uint16_t));
        } else {
            ktv_av1_lr_pad_u8(tmp, pre8, post8, stride, x0, cy, unit_w, sh, pw, ph, has_top, has_bot);
            if (use_ip && have_left3 && *have_left3 && x0 >= 3 && sh <= 64) {
                for (int32_t dy = 0; dy < sh; dy++) {
                    memcpy(tmp.data + (int64_t)(dy + 3) * AV1_LR_STRIDE_C, left3_8 + dy * 3, 3);
                }
            }
            if (save_next) {
                for (int32_t dy = 0; dy < sh; dy++) {
                    memcpy(next8 + dy * 3, dst8.data + (int64_t)(cy + dy) * stride + (x0 + unit_w - 3), 3);
                }
            }
            if (mode == 0) {
                ktv_av1_lr_wiener_u8(dst8, stride, tmp_ro, hor, x0, cy, unit_w, sh, fh_ro, fv_ro);
            } else {
                ktv_av1_lr_sgr_u8(dst8, stride, tmp_ro, sumsq, sum, d0, d1, x0, cy, unit_w, sh, s0, s1, w0, w1);
            }
            if (save_next) memcpy(left3_8, next8, (size_t)sh * 3);
        }
        if (have_left3) *have_left3 = save_next;
        cy += sh;
        sh = av1_imin(64 >> ssv, row_h - cy);
    }
    return 1;
}

static void av1_lr_mt_run_unit(
    const ktv_av1_mt_ctx *c, int32_t plane, int64_t sb_idx, int32_t u_idx,
    int32_t x0, int32_t y0_in, int32_t unit_w, int32_t row_h,
    int32_t pw, int32_t ph, int32_t ssv,
    ktv_bytes_rw dst8, ktv_bytes_ro pre8, ktv_bytes_ro post8,
    ktv_u16_rw dst16, ktv_u16_ro pre16, ktv_u16_ro post16, int64_t stride,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1) {
    (void)av1_lr_mt_run_unit_ip(c, plane, sb_idx, u_idx, x0, y0_in, unit_w, row_h, pw, ph, ssv,
        dst8, pre8, post8, dst16, pre16, post16, stride, tmp, tmp16, hor, sumsq, sum, d0, d1, 0, NULL, NULL, NULL);
}

void ktv_av1_mt_lr_worker_run(
    int64_t id, ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use || !c->lr_ready) return;
    const int32_t n_chunks = 4;
    int32_t per_plane = c->lr_sr_sbh * n_chunks;
    int32_t total = 3 * per_plane;
    int32_t sb_shift = c->sb128 ? 7 : 6;
    int64_t sb_cnt = (int64_t)c->sr_sb128w * c->sr_sb128h;
    for (;;) {
        int32_t task = __atomic_fetch_add(&c->lr_next_task, 1, __ATOMIC_RELAXED);
        if (task < 0 || task >= total) break;
        int32_t plane = task / per_plane;
        int32_t rem = task % per_plane;
        int32_t sby = rem / n_chunks;
        int32_t chunk = rem % n_chunks;
        if ((c->lr_rp & (1 << plane)) == 0 || c->lr_rest_type[plane] == 0) continue;
        if (plane != 0 && !c->has_chroma) continue;

        int32_t ssh = (plane != 0) ? c->ss_hor : 0, ssv = (plane != 0) ? c->ss_ver : 0;
        int32_t pw = (c->lr_w1 + ssh) >> ssh, ph = (c->lr_h + ssv) >> ssv;
        int64_t stride = (plane == 0) ? c->y_stride : c->uv_stride;
        int32_t unit_log2 = c->lr_ulog2[plane != 0 ? 1 : 0];
        int32_t unit_size = 1 << unit_log2, max_unit = unit_size + (unit_size >> 1);
        int32_t off_y = (sby > 0 ? 8 : 0) >> ssv;
        int32_t not_last = (sby + 1 < c->lr_sr_sbh) ? 1 : 0;
        int32_t next_y = ((sby + 1) << sb_shift) >> ssv;
        int32_t row_h = av1_imin(next_y - not_last * (8 >> ssv), ph);
        int32_t y_stripe = ((sby << sb_shift) >> ssv) - off_y;
        int32_t row_y = y_stripe + (y_stripe != 0 ? (8 >> ssv) : 0);
        int32_t ay = row_y & ~(unit_size - 1);
        if (ay != 0 && ay + (unit_size >> 1) > ph) ay -= unit_size;
        ay <<= ssv;
        int64_t sb_base = (int64_t)(ay >> 7) * c->sr_sb128w;
        int32_t u_row = ((ay >> 6) & 1) << 1;
        int32_t sh_hor = 7 - ssh, sh_col = 6 - ssh;

        int64_t cap = (plane == 0) ? c->y_slot_cap : c->uv_slot_cap;
        int64_t so = c->lr_dst_slot * cap;
        ktv_bytes_rw dst8 = {NULL, 0}; ktv_bytes_ro pre8 = {NULL, 0}, post8 = {NULL, 0};
        ktv_u16_rw dst16 = {NULL, 0}; ktv_u16_ro pre16 = {NULL, 0}, post16 = {NULL, 0};
        if (c->bd > 8) {
            if (plane == 0) {
                dst16 = (ktv_u16_rw){c->pool_y16 + so, cap};
                pre16 = (ktv_u16_ro){c->pre_lr_y16, c->pre_lr_y16_len};
                post16 = c->lr_same_post_lf ? pre16 : (ktv_u16_ro){c->post_lf_y16, c->post_lf_y16_len};
            } else if (plane == 1) {
                dst16 = (ktv_u16_rw){c->pool_u16 + so, cap};
                pre16 = (ktv_u16_ro){c->pre_lr_u16, c->pre_lr_u16_len};
                post16 = c->lr_same_post_lf ? pre16 : (ktv_u16_ro){c->post_lf_u16, c->post_lf_u16_len};
            } else {
                dst16 = (ktv_u16_rw){c->pool_v16 + so, cap};
                pre16 = (ktv_u16_ro){c->pre_lr_v16, c->pre_lr_v16_len};
                post16 = c->lr_same_post_lf ? pre16 : (ktv_u16_ro){c->post_lf_v16, c->post_lf_v16_len};
            }
        } else {
            if (plane == 0) {
                dst8 = (ktv_bytes_rw){c->pool_y + so, cap};
                pre8 = (ktv_bytes_ro){c->pre_lr_y, c->pre_lr_y_len};
                post8 = c->lr_same_post_lf ? pre8 : (ktv_bytes_ro){c->post_lf_y, c->post_lf_y_len};
            } else if (plane == 1) {
                dst8 = (ktv_bytes_rw){c->pool_u + so, cap};
                pre8 = (ktv_bytes_ro){c->pre_lr_u, c->pre_lr_u_len};
                post8 = c->lr_same_post_lf ? pre8 : (ktv_bytes_ro){c->post_lf_u, c->post_lf_u_len};
            } else {
                dst8 = (ktv_bytes_rw){c->pool_v + so, cap};
                pre8 = (ktv_bytes_ro){c->pre_lr_v, c->pre_lr_v_len};
                post8 = c->lr_same_post_lf ? pre8 : (ktv_bytes_ro){c->post_lf_v, c->post_lf_v_len};
            }
        }

        int32_t x = 0;
        int32_t uidx = 0;
        while (x + max_unit <= pw) {
            if ((uidx & (n_chunks - 1)) == chunk) {
                int64_t sb_idx = sb_base + (x >> sh_hor);
                if (sb_idx >= 0 && sb_idx < sb_cnt) {
                    int32_t u_idx = u_row + ((x >> sh_col) & 1);
                    av1_lr_mt_run_unit(c, plane, sb_idx, u_idx, x, y_stripe, unit_size, row_h, pw, ph, ssv,
                                       dst8, pre8, post8, dst16, pre16, post16, stride, tmp, tmp16, hor, sumsq, sum, d0, d1);
                }
            }
            x += unit_size;
            uidx++;
        }
        if (x < pw && (uidx & (n_chunks - 1)) == chunk) {
            int64_t sb_idx = sb_base + (x >> sh_hor);
            if (sb_idx >= 0 && sb_idx < sb_cnt) {
                int32_t u_idx = u_row + ((x >> sh_col) & 1);
                av1_lr_mt_run_unit(c, plane, sb_idx, u_idx, x, y_stripe, pw - x, row_h, pw, ph, ssv,
                                   dst8, pre8, post8, dst16, pre16, post16, stride, tmp, tmp16, hor, sumsq, sum, d0, d1);
            }
        }
    }
}

static inline void av1_mt_wake_waiters(ktv_av1_mt_ctx *c, int32_t phase) {
    if (__atomic_load_n(&c->pf_waiters[phase], __ATOMIC_SEQ_CST) > 0) {
#if defined(_WIN32)
        AcquireSRWLockExclusive(&c->pf_lock);
        WakeAllConditionVariable(&c->pf_cv);
        ReleaseSRWLockExclusive(&c->pf_lock);
#endif
    }
}

static inline void av1_mt_wait_barrier_ge(ktv_av1_mt_ctx *c, int32_t phase, int32_t bar_idx, int32_t target) {
    (void)phase;
    for (int32_t spin = 0; spin < 2048; spin++) {
        if (__atomic_load_n(&c->pf_bar_count[bar_idx], __ATOMIC_ACQUIRE) >= target) return;
#if defined(__x86_64__) || defined(__i386__)
        __builtin_ia32_pause();
#endif
    }
#if defined(_WIN32)
    for (int32_t y = 0; y < 16; y++) {
        if (__atomic_load_n(&c->pf_bar_count[bar_idx], __ATOMIC_ACQUIRE) >= target) return;
        SwitchToThread();
    }
    AcquireSRWLockExclusive(&c->pf_lock);
    __atomic_add_fetch(&c->pf_waiters[phase], 1, __ATOMIC_SEQ_CST);
    while (__atomic_load_n(&c->pf_bar_count[bar_idx], __ATOMIC_SEQ_CST) < target) {
        SleepConditionVariableSRW(&c->pf_cv, &c->pf_lock, INFINITE, 0);
    }
    __atomic_sub_fetch(&c->pf_waiters[phase], 1, __ATOMIC_RELAXED);
    ReleaseSRWLockExclusive(&c->pf_lock);
#else
    while (__atomic_load_n(&c->pf_bar_count[bar_idx], __ATOMIC_ACQUIRE) < target) {
#if defined(__x86_64__) || defined(__i386__)
        __builtin_ia32_pause();
#endif
    }
#endif
}

static inline void av1_mt_phase_barrier(ktv_av1_mt_ctx *c, int32_t phase) {
    int32_t target = c->pf_n_threads;
    if (target <= 1) return;
    int32_t arrived = __atomic_add_fetch(&c->pf_bar_count[phase], 1, __ATOMIC_SEQ_CST);
    if (arrived == target) {
        av1_mt_wake_waiters(c, phase);
        return;
    }
    av1_mt_wait_barrier_ge(c, phase, phase, target);
}

static void av1_mt_snap_cdef_rows(const ktv_av1_mt_ctx *c, int32_t y0, int32_t y1) {
    int32_t nrows_y = y1 - y0;
    if (nrows_y <= 0) return;
    int64_t off_y = (int64_t)y0 * c->y_stride;
    int64_t cnt_y = (int64_t)nrows_y * c->y_stride;
    int32_t cy0 = y0 >> c->ss_ver;
    int32_t cy1 = av1_imin((y1 + c->ss_ver) >> c->ss_ver, c->pf_snap_cdef_ch);
    int32_t nrows_uv = cy1 - cy0;
    int64_t off_uv = (int64_t)cy0 * c->uv_stride;
    int64_t cnt_uv = (int64_t)nrows_uv * c->uv_stride;
    if (c->bd > 8) {
        uint16_t *dy = c->cdef_src_pre_lr ? c->pre_lr_y16 : c->post_lf_y16;
        memcpy(dy + off_y, c->dst_y16 + off_y, (size_t)cnt_y * sizeof(uint16_t));
        if (c->has_chroma && nrows_uv > 0) {
            uint16_t *du = c->cdef_src_pre_lr ? c->pre_lr_u16 : c->post_lf_u16;
            uint16_t *dv = c->cdef_src_pre_lr ? c->pre_lr_v16 : c->post_lf_v16;
            memcpy(du + off_uv, c->dst_u16 + off_uv, (size_t)cnt_uv * sizeof(uint16_t));
            memcpy(dv + off_uv, c->dst_v16 + off_uv, (size_t)cnt_uv * sizeof(uint16_t));
        }
        return;
    }
    uint8_t *dy = c->cdef_src_pre_lr ? c->pre_lr_y : c->post_lf_y;
    memcpy(dy + off_y, c->dst_y + off_y, (size_t)cnt_y);
    if (c->has_chroma && nrows_uv > 0) {
        uint8_t *du = c->cdef_src_pre_lr ? c->pre_lr_u : c->post_lf_u;
        uint8_t *dv = c->cdef_src_pre_lr ? c->pre_lr_v : c->post_lf_v;
        memcpy(du + off_uv, c->dst_u + off_uv, (size_t)cnt_uv);
        memcpy(dv + off_uv, c->dst_v + off_uv, (size_t)cnt_uv);
    }
}

static void av1_mt_snap_lr_rows(const ktv_av1_mt_ctx *c, int32_t y0, int32_t y1) {
    int32_t nrows_y = y1 - y0;
    if (nrows_y <= 0) return;
    int64_t sy = c->lr_dst_slot * c->y_slot_cap;
    int64_t off_y = (int64_t)y0 * c->y_stride;
    int64_t cnt_y = (int64_t)nrows_y * c->y_stride;
    int32_t cy0 = y0 >> c->ss_ver;
    int32_t cy1 = av1_imin((y1 + c->ss_ver) >> c->ss_ver, c->pf_snap_lr_ch);
    int32_t nrows_uv = cy1 - cy0;
    int64_t suv = c->lr_dst_slot * c->uv_slot_cap;
    int64_t off_uv = (int64_t)cy0 * c->uv_stride;
    int64_t cnt_uv = (int64_t)nrows_uv * c->uv_stride;
    if (c->bd > 8) {
        if (c->lr_rp & 1) memcpy(c->pre_lr_y16 + off_y, c->pool_y16 + sy + off_y, (size_t)cnt_y * sizeof(uint16_t));
        if (c->has_chroma && nrows_uv > 0) {
            if (c->lr_rp & 2) memcpy(c->pre_lr_u16 + off_uv, c->pool_u16 + suv + off_uv, (size_t)cnt_uv * sizeof(uint16_t));
            if (c->lr_rp & 4) memcpy(c->pre_lr_v16 + off_uv, c->pool_v16 + suv + off_uv, (size_t)cnt_uv * sizeof(uint16_t));
        }
        return;
    }
    if (c->lr_rp & 1) memcpy(c->pre_lr_y + off_y, c->pool_y + sy + off_y, (size_t)cnt_y);
    if (c->has_chroma && nrows_uv > 0) {
        if (c->lr_rp & 2) memcpy(c->pre_lr_u + off_uv, c->pool_u + suv + off_uv, (size_t)cnt_uv);
        if (c->lr_rp & 4) memcpy(c->pre_lr_v + off_uv, c->pool_v + suv + off_uv, (size_t)cnt_uv);
    }
}

void ktv_av1_mt_pf_setup(
    int64_t id, int32_t n_threads, int32_t fused,
    int32_t do_lf, int32_t iw4, int32_t ih4, int32_t lf_uv, int32_t sharpness,
    int32_t tiling_cols, int32_t tiling_rows, int32_t sb_shift,
    ktv_i32_ro col_start_sb, ktv_i32_ro row_start_sb,
    int32_t do_cdef, int32_t pw, int32_t ph, int32_t damping, int32_t src_is_pre_lr,
    ktv_i32_ro y_str, ktv_i32_ro uv_str, int32_t snap_cdef_h, int32_t snap_cdef_ch,
    int32_t do_lr, int64_t lr_dst_slot, int32_t w1, int32_t h, int32_t sr_sbh, int32_t rp,
    int32_t same_post_lf, int32_t ulog2_y, int32_t ulog2_uv,
    int32_t rtype_y, int32_t rtype_u, int32_t rtype_v, int32_t snap_lr_h, int32_t snap_lr_ch);

void ktv_av1_mt_pf_worker_run(
    int64_t id, ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1);

void ktv_av1_mt_pf_setup(
    int64_t id, int32_t n_threads, int32_t fused,
    int32_t do_lf, int32_t iw4, int32_t ih4, int32_t lf_uv, int32_t sharpness,
    int32_t tiling_cols, int32_t tiling_rows, int32_t sb_shift,
    ktv_i32_ro col_start_sb, ktv_i32_ro row_start_sb,
    int32_t do_cdef, int32_t pw, int32_t ph, int32_t damping, int32_t src_is_pre_lr,
    ktv_i32_ro y_str, ktv_i32_ro uv_str, int32_t snap_cdef_h, int32_t snap_cdef_ch,
    int32_t do_lr, int64_t lr_dst_slot, int32_t w1, int32_t h, int32_t sr_sbh, int32_t rp,
    int32_t same_post_lf, int32_t ulog2_y, int32_t ulog2_uv,
    int32_t rtype_y, int32_t rtype_u, int32_t rtype_v, int32_t snap_lr_h, int32_t snap_lr_ch) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    c->pf_do_lf = 0; c->pf_do_cdef = 0; c->pf_do_lr = 0; c->pf_do_fused = 0; c->pf_n_threads = 0;
    __atomic_store_n(&c->pf_snap_next_row, 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->pf_lr_snap_next_row, 0, __ATOMIC_RELAXED);
    for (int i = 0; i < 7; i++) {
        __atomic_store_n(&c->pf_bar_count[i], 0, __ATOMIC_RELAXED);
        __atomic_store_n(&c->pf_waiters[i], 0, __ATOMIC_RELAXED);
    }
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE) || n_threads <= 0) {
        __atomic_thread_fence(__ATOMIC_RELEASE);
        return;
    }
    int32_t ok_lf = 0, ok_cdef = 0, ok_lr = 0;
    if (do_lf) {
        ktv_av1_mt_lf_setup(id, iw4, ih4, lf_uv, sharpness, tiling_cols, tiling_rows, sb_shift, col_start_sb, row_start_sb);
        if (!c->lf_ready) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
        ok_lf = 1;
    }
    if (do_cdef) {
        ktv_av1_mt_cdef_setup(id, pw, ph, iw4, ih4, damping, src_is_pre_lr, y_str, uv_str);
        if (!c->cdef_ready || snap_cdef_h <= 0 || snap_cdef_ch < 0) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
        int64_t yn = 0, uvn = 0;
        if (!ktv_mul_i64_ok(snap_cdef_h, c->y_stride, &yn) || !ktv_span_bounds_ok(c->y_slot_cap, 0, yn)) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
        int64_t dy_len = (c->bd > 8) ? (src_is_pre_lr ? c->pre_lr_y16_len : c->post_lf_y16_len)
                                     : (src_is_pre_lr ? c->pre_lr_y_len : c->post_lf_y_len);
        if (!ktv_span_bounds_ok(dy_len, 0, yn)) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
        if (c->has_chroma && snap_cdef_ch > 0) {
            if (!ktv_mul_i64_ok(snap_cdef_ch, c->uv_stride, &uvn) || !ktv_span_bounds_ok(c->uv_slot_cap, 0, uvn)) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
            int64_t du_len = (c->bd > 8) ? (src_is_pre_lr ? c->pre_lr_u16_len : c->post_lf_u16_len)
                                         : (src_is_pre_lr ? c->pre_lr_u_len : c->post_lf_u_len);
            int64_t dv_len = (c->bd > 8) ? (src_is_pre_lr ? c->pre_lr_v16_len : c->post_lf_v16_len)
                                         : (src_is_pre_lr ? c->pre_lr_v_len : c->post_lf_v_len);
            if (!ktv_span_bounds_ok(du_len, 0, uvn) || !ktv_span_bounds_ok(dv_len, 0, uvn)) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
        }
        c->pf_snap_cdef_h = snap_cdef_h;
        c->pf_snap_cdef_ch = snap_cdef_ch;
        ok_cdef = 1;
    }
    if (do_lr) {
        ktv_av1_mt_lr_setup(id, lr_dst_slot, w1, h, sr_sbh, rp, same_post_lf, ulog2_y, ulog2_uv, rtype_y, rtype_u, rtype_v);
        if (!c->lr_ready || snap_lr_h <= 0 || snap_lr_ch < 0) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
        int64_t yn = 0, uvn = 0;
        if (!ktv_mul_i64_ok(snap_lr_h, c->y_stride, &yn) || !ktv_span_bounds_ok(c->y_slot_cap, 0, yn)) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
        if ((rp & 1) && !ktv_span_bounds_ok((c->bd > 8) ? c->pre_lr_y16_len : c->pre_lr_y_len, 0, yn)) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
        if (c->has_chroma && snap_lr_ch > 0) {
            if (!ktv_mul_i64_ok(snap_lr_ch, c->uv_stride, &uvn) || !ktv_span_bounds_ok(c->uv_slot_cap, 0, uvn)) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
            if ((rp & 2) && !ktv_span_bounds_ok((c->bd > 8) ? c->pre_lr_u16_len : c->pre_lr_u_len, 0, uvn)) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
            if ((rp & 4) && !ktv_span_bounds_ok((c->bd > 8) ? c->pre_lr_v16_len : c->pre_lr_v_len, 0, uvn)) { __atomic_thread_fence(__ATOMIC_RELEASE); return; }
        }
        c->pf_snap_lr_h = snap_lr_h;
        c->pf_snap_lr_ch = snap_lr_ch;
        ok_lr = 1;
    }
    c->pf_do_lf = ok_lf;
    c->pf_do_cdef = ok_cdef;
    c->pf_do_lr = ok_lr;
    c->pf_do_fused = fused ? 1 : 0;
    c->pf_n_threads = n_threads;
    __atomic_thread_fence(__ATOMIC_RELEASE);
}

void ktv_av1_mt_pf_barrier_wait(int64_t id, int32_t phase) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || phase < 0 || phase >= 7) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return;
    if (phase == 6) {
        int32_t target = c->pf_n_threads;
        if (target <= 1) {
            if (c->pf_do_fused && c->pf_do_lf && c->lf_ready && !__atomic_load_n(&c->tile_err, __ATOMIC_ACQUIRE)) {
                av1_mt_fix_lf_tile_edges(c);
            }
            return;
        }
        int32_t arrived = __atomic_add_fetch(&c->pf_bar_count[5], 1, __ATOMIC_ACQ_REL);
        if (arrived == target) {
            if (c->pf_do_fused && c->pf_do_lf && c->lf_ready && !__atomic_load_n(&c->tile_err, __ATOMIC_ACQUIRE)) {
                av1_mt_fix_lf_tile_edges(c);
            }
            __atomic_store_n(&c->pf_bar_count[6], 1, __ATOMIC_SEQ_CST);
            av1_mt_wake_waiters(c, 6);
            return;
        }
        av1_mt_wait_barrier_ge(c, 6, 6, 1);
        return;
    }
    av1_mt_phase_barrier(c, phase);
}

void ktv_av1_mt_pf_worker_run(
    int64_t id, ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!c->in_use) return;
    if (c->pf_do_lf) {
        ktv_av1_mt_lf_v_worker_run(id);
        av1_mt_phase_barrier(c, 0);
        ktv_av1_mt_lf_h_worker_run(id);
        if (c->pf_do_cdef || c->pf_do_lr) av1_mt_phase_barrier(c, 1);
    }
    if (c->pf_do_cdef) {
        for (;;) {
            int32_t y0 = __atomic_fetch_add(&c->pf_snap_next_row, 64, __ATOMIC_RELAXED);
            if (y0 < 0 || y0 >= c->pf_snap_cdef_h) break;
            int32_t y1 = av1_imin(y0 + 64, c->pf_snap_cdef_h);
            av1_mt_snap_cdef_rows(c, y0, y1);
        }
        av1_mt_phase_barrier(c, 2);
        ktv_av1_mt_cdef_worker_run(id);
        if (c->pf_do_lr) av1_mt_phase_barrier(c, 3);
    }
    if (c->pf_do_lr) {
        for (;;) {
            int32_t y0 = __atomic_fetch_add(&c->pf_lr_snap_next_row, 64, __ATOMIC_RELAXED);
            if (y0 < 0 || y0 >= c->pf_snap_lr_h) break;
            int32_t y1 = av1_imin(y0 + 64, c->pf_snap_lr_h);
            av1_mt_snap_lr_rows(c, y0, y1);
        }
        av1_mt_phase_barrier(c, 4);
        ktv_av1_mt_lr_worker_run(id, tmp, tmp16, hor, sumsq, sum, d0, d1);
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void fill_lf_lvl_plane_avx2(
    uint8_t *base, int64_t step, int32_t w4, int32_t h4,
    uint16_t val16, int64_t slot) {
    uint32_t mask32 = (slot == 0) ? 0xffff0000U : 0x0000ffffU;
    uint32_t fill32 = (uint32_t)val16 << ((slot == 0) ? 0 : 16);
    const __m256i vmask = _mm256_set1_epi32((int32_t)mask32);
    const __m256i vfill = _mm256_set1_epi32((int32_t)fill32);
    const __m128i vmask128 = _mm256_castsi256_si128(vmask);
    const __m128i vfill128 = _mm256_castsi256_si128(vfill);
    for (int32_t r = 0; r < h4; r++) {
        uint8_t *row = base + (int64_t)r * step;
        int32_t dx = 0;
        for (; dx + 8 <= w4; dx += 8) {
            __m256i cur = _mm256_loadu_si256((const __m256i *)(row + (int64_t)dx * 4));
            _mm256_storeu_si256((__m256i *)(row + (int64_t)dx * 4), _mm256_or_si256(_mm256_and_si256(cur, vmask), vfill));
        }
        if (dx + 4 <= w4) {
            __m128i cur = _mm_loadu_si128((const __m128i *)(row + (int64_t)dx * 4));
            _mm_storeu_si128((__m128i *)(row + (int64_t)dx * 4), _mm_or_si128(_mm_and_si128(cur, vmask128), vfill128));
            dx += 4;
        }
        for (; dx < w4; dx++) {
            memcpy(row + (int64_t)dx * 4 + slot, &val16, 2);
        }
    }
}
#endif

void ktv_av1_fill_lf_lvl_plane(
    ktv_bytes_rw lvl, int64_t b4_stride, int32_t bx4, int32_t by4,
    int32_t w4, int32_t h4, uint8_t v0, uint8_t v1, int64_t slot);

void ktv_av1_fill_lf_lvl_plane(
    ktv_bytes_rw lvl, int64_t b4_stride, int32_t bx4, int32_t by4,
    int32_t w4, int32_t h4, uint8_t v0, uint8_t v1, int64_t slot) {
    if (!lvl.data || bx4 < 0 || by4 < 0 || w4 <= 0 || h4 <= 0) return;
    if (slot != 0 && slot != 2) return;
    int64_t xend = 0, step = 0, by_step = 0, bx4_off = 0, base_off = 0, span_m1 = 0, row_span = 0;
    if (!ktv_add_i64_ok(bx4, w4, &xend) || b4_stride < xend) return;
    if (!ktv_mul_i64_ok(b4_stride, 4, &step) || !ktv_mul_i64_ok(by4, step, &by_step) ||
        !ktv_mul_i64_ok(bx4, 4, &bx4_off) || !ktv_add_i64_ok(by_step, bx4_off, &base_off)) return;
    if (!ktv_mul_i64_ok((int64_t)w4 - 1, 4, &span_m1) || !ktv_add_i64_ok(span_m1, 2, &row_span)) return;
    int64_t chk_off = 0;
    if (!ktv_add_i64_ok(base_off, slot, &chk_off) || !ktv_plane_bounds_ok(lvl.len, chk_off, step, row_span, h4)) return;
    uint16_t val16 = (uint16_t)v0 | ((uint16_t)v1 << 8);
#if KTV_X86
    if (w4 >= 4 && ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        fill_lf_lvl_plane_avx2(lvl.data + base_off, step, w4, h4, val16, slot);
        return;
    }
#endif
    for (int32_t r = 0; r < h4; r++) {
        uint8_t *row = lvl.data + chk_off + (int64_t)r * step;
        for (int32_t dx = 0; dx < w4; dx++) {
            memcpy(row + (int64_t)dx * 4, &val16, 2);
        }
    }
}

/* ---- Intra Prediction (u8 & u16) ---- */

#if KTV_X86
KTV_TARGET_AVX2 static void intra_splat_u8_avx2(uint8_t *dst, int64_t stride, int64_t w, int64_t h, uint8_t dc) {
    if (w >= 32) {
        const __m256i v = _mm256_set1_epi8((char)dc);
        for (int64_t y = 0; y < h; y++) {
            uint8_t *row = dst + y * stride;
            for (int64_t x = 0; x < w; x += 32) _mm256_storeu_si256((__m256i *)(row + x), v);
        }
    } else if (w == 16) {
        const __m128i v = _mm_set1_epi8((char)dc);
        for (int64_t y = 0; y < h; y++) _mm_storeu_si128((__m128i *)(dst + y * stride), v);
    } else {
        for (int64_t y = 0; y < h; y++) memset(dst + y * stride, dc, (size_t)w);
    }
}

KTV_TARGET_AVX2 static void intra_paeth_u8_avx2(
    uint8_t *dst, int64_t stride, const uint8_t *edge, int64_t w, int64_t h) {
    const __m256i v_tl = _mm256_set1_epi16((int16_t)edge[128]);
    const __m256i v_tl2 = _mm256_add_epi16(v_tl, v_tl);
    const __m256i v_ones = _mm256_set1_epi16(-1);
    const uint8_t *top = edge + 129;
    for (int64_t y = 0; y < h; y++) {
        uint8_t *row = dst + y * stride;
        const int16_t left_s = (int16_t)edge[127 - y];
        const __m256i v_left = _mm256_set1_epi16(left_s);
        const __m256i v_td = _mm256_abs_epi16(_mm256_sub_epi16(v_tl, v_left));
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i v_top = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(top + x)));
            __m256i v_ld = _mm256_abs_epi16(_mm256_sub_epi16(v_tl, v_top));
            __m256i v_tld = _mm256_abs_epi16(_mm256_sub_epi16(v_tl2, _mm256_add_epi16(v_left, v_top)));
            __m256i gt_td_tld = _mm256_cmpgt_epi16(v_td, v_tld);
            __m256i res = _mm256_blendv_epi8(v_top, v_tl, gt_td_tld);
            __m256i gt_l = _mm256_or_si256(_mm256_cmpgt_epi16(v_ld, v_td), _mm256_cmpgt_epi16(v_ld, v_tld));
            __m256i le_l = _mm256_xor_si256(gt_l, v_ones);
            res = _mm256_blendv_epi8(res, v_left, le_l);
            __m128i lo = _mm256_castsi256_si128(res);
            __m128i hi = _mm256_extracti128_si256(res, 1);
            _mm_storeu_si128((__m128i *)(row + x), _mm_packus_epi16(lo, hi));
        }
        if (x + 8 <= w) {
            __m128i vt = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(top + x)));
            __m128i vl = _mm256_castsi256_si128(v_left);
            __m128i vtl = _mm256_castsi256_si128(v_tl);
            __m128i vtl2 = _mm256_castsi256_si128(v_tl2);
            __m128i vtd = _mm256_castsi256_si128(v_td);
            __m128i vld = _mm_abs_epi16(_mm_sub_epi16(vtl, vt));
            __m128i vtld = _mm_abs_epi16(_mm_sub_epi16(vtl2, _mm_add_epi16(vl, vt)));
            __m128i res = _mm_blendv_epi8(vt, vtl, _mm_cmpgt_epi16(vtd, vtld));
            __m128i gt_l = _mm_or_si128(_mm_cmpgt_epi16(vld, vtd), _mm_cmpgt_epi16(vld, vtld));
            res = _mm_blendv_epi8(vl, res, gt_l);
            _mm_storel_epi64((__m128i *)(row + x), _mm_packus_epi16(res, res));
            x += 8;
        }
        for (; x < w; x++) {
            int32_t t = top[x];
            int32_t tl = edge[128];
            int32_t base = left_s + t - tl;
            int32_t ld = av1_iabs(left_s - base);
            int32_t td = av1_iabs(t - base);
            int32_t tld = av1_iabs(tl - base);
            row[x] = (uint8_t)((ld <= td && ld <= tld) ? left_s : ((td <= tld) ? t : tl));
        }
    }
}

KTV_TARGET_AVX2 static void intra_smooth_u8_avx2(
    uint8_t *dst, int64_t stride, const uint8_t *edge, const uint8_t *sm,
    int64_t w, int64_t h, int32_t mode) {
    const uint8_t *top = edge + 129;
    const int32_t right = edge[128 + w];
    const int32_t bot = edge[128 - h];
    const uint8_t *sm_x = sm + w;
    const __m256i v256 = _mm256_set1_epi32(256);
    const __m256i v128 = _mm256_set1_epi32(128);
    for (int64_t y = 0; y < h; y++) {
        uint8_t *row = dst + y * stride;
        const int32_t wy = sm[h + y];
        const int32_t left = edge[127 - y];
        const __m256i v_wy = _mm256_set1_epi32(wy);
        const __m256i v_bot_t = _mm256_set1_epi32((256 - wy) * bot);
        const __m256i v_left = _mm256_set1_epi32(left);
        const __m256i v_right = _mm256_set1_epi32(right);
        int64_t x = 0;
        for (; x + 8 <= w; x += 8) {
            __m256i vt = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(top + x)));
            __m256i vwx = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(sm_x + x)));
            __m256i sum;
            if (mode == 6) {
                __m256i vy = _mm256_add_epi32(_mm256_mullo_epi32(v_wy, vt), v_bot_t);
                __m256i vx = _mm256_add_epi32(_mm256_mullo_epi32(vwx, v_left), _mm256_mullo_epi32(_mm256_sub_epi32(v256, vwx), v_right));
                sum = _mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(vy, vx), v256), 9);
            } else if (mode == 7) {
                sum = _mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(_mm256_mullo_epi32(v_wy, vt), v_bot_t), v128), 8);
            } else {
                __m256i vx = _mm256_add_epi32(_mm256_mullo_epi32(vwx, v_left), _mm256_mullo_epi32(_mm256_sub_epi32(v256, vwx), v_right));
                sum = _mm256_srai_epi32(_mm256_add_epi32(vx, v128), 8);
            }
            __m128i lo = _mm256_castsi256_si128(sum);
            __m128i hi = _mm256_extracti128_si256(sum, 1);
            __m128i p16 = _mm_packus_epi32(lo, hi);
            _mm_storel_epi64((__m128i *)(row + x), _mm_packus_epi16(p16, p16));
        }
        for (; x < w; x++) {
            int32_t wx = sm_x[x];
            int32_t t = top[x];
            int32_t px;
            if (mode == 6) px = (wy * t + (256 - wy) * bot + wx * left + (256 - wx) * right + 256) >> 9;
            else if (mode == 7) px = (wy * t + (256 - wy) * bot + 128) >> 8;
            else px = (wx * left + (256 - wx) * right + 128) >> 8;
            row[x] = (uint8_t)px;
        }
    }
}
#endif

void ktv_av1_intra_pred_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_bytes_ro edge,
    int64_t w, int64_t h, int32_t mode, int32_t dc_val, ktv_bytes_ro sm_w);

void ktv_av1_intra_pred_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_bytes_ro edge,
    int64_t w, int64_t h, int32_t mode, int32_t dc_val, ktv_bytes_ro sm_w) {
    if (!dst.data || w <= 0 || h <= 0 || w > 64 || h > 64) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    uint8_t *d = dst.data + dst_off;
#if KTV_X86
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
#endif
    if (mode == 0 || mode == 11 || mode == 12 || mode == 13) {
        uint8_t dc = (uint8_t)av1_iclip(dc_val, 0, 255);
#if KTV_X86
        if (use_avx2 && w >= 16) intra_splat_u8_avx2(d, stride, w, h, dc);
        else
#endif
        for (int64_t y = 0; y < h; y++) memset(d + y * stride, dc, (size_t)w);
        return;
    }
    if (!edge.data || edge.len < 129 + w) return;
    if (mode == 1) {
        const uint8_t *top = edge.data + 129;
        for (int64_t y = 0; y < h; y++) memcpy(d + y * stride, top, (size_t)w);
        return;
    }
    if (mode == 2) {
        for (int64_t y = 0; y < h; y++) memset(d + y * stride, edge.data[127 - y], (size_t)w);
        return;
    }
    if (mode == 9) {
#if KTV_X86
        if (use_avx2 && w >= 8) { intra_paeth_u8_avx2(d, stride, edge.data, w, h); return; }
#endif
        int32_t tl = edge.data[128];
        const uint8_t *top = edge.data + 129;
        for (int64_t y = 0; y < h; y++) {
            uint8_t *row = d + y * stride;
            int32_t left = edge.data[127 - y];
            for (int64_t x = 0; x < w; x++) {
                int32_t t = top[x];
                int32_t base = left + t - tl;
                int32_t ld = av1_iabs(left - base);
                int32_t td = av1_iabs(t - base);
                int32_t tld = av1_iabs(tl - base);
                row[x] = (uint8_t)((ld <= td && ld <= tld) ? left : ((td <= tld) ? t : tl));
            }
        }
        return;
    }
    if (!sm_w.data || sm_w.len < w + w || sm_w.len < h + h) return;
#if KTV_X86
    if (use_avx2 && w >= 8) { intra_smooth_u8_avx2(d, stride, edge.data, sm_w.data, w, h, mode); return; }
#endif
    const uint8_t *top = edge.data + 129;
    int32_t right = edge.data[128 + w];
    int32_t bot = edge.data[128 - h];
    const uint8_t *sm_x = sm_w.data + w;
    for (int64_t y = 0; y < h; y++) {
        uint8_t *row = d + y * stride;
        int32_t wy = sm_w.data[h + y];
        int32_t left = edge.data[127 - y];
        for (int64_t x = 0; x < w; x++) {
            int32_t wx = sm_x[x];
            int32_t t = top[x];
            int32_t px;
            if (mode == 6) px = (wy * t + (256 - wy) * bot + wx * left + (256 - wx) * right + 256) >> 9;
            else if (mode == 7) px = (wy * t + (256 - wy) * bot + 128) >> 8;
            else px = (wx * left + (256 - wx) * right + 128) >> 8;
            row[x] = (uint8_t)px;
        }
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void intra_splat_u16_avx2(uint16_t *dst, int64_t stride, int64_t w, int64_t h, uint16_t dc) {
    if (w >= 16) {
        const __m256i v = _mm256_set1_epi16((int16_t)dc);
        for (int64_t y = 0; y < h; y++) {
            uint16_t *row = dst + y * stride;
            for (int64_t x = 0; x < w; x += 16) _mm256_storeu_si256((__m256i *)(row + x), v);
        }
    } else if (w == 8) {
        const __m128i v = _mm_set1_epi16((int16_t)dc);
        for (int64_t y = 0; y < h; y++) _mm_storeu_si128((__m128i *)(dst + y * stride), v);
    } else {
        for (int64_t y = 0; y < h; y++) {
            uint16_t *row = dst + y * stride;
            for (int64_t x = 0; x < w; x++) row[x] = dc;
        }
    }
}

KTV_TARGET_AVX2 static void intra_paeth_u16_avx2(
    uint16_t *dst, int64_t stride, const uint16_t *edge, int64_t w, int64_t h, int32_t max_px) {
    const __m256i v_tl = _mm256_set1_epi16((int16_t)edge[128]);
    const __m256i v_tl2 = _mm256_add_epi16(v_tl, v_tl);
    const __m256i v_ones = _mm256_set1_epi16(-1);
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_max = _mm256_set1_epi16((int16_t)max_px);
    const uint16_t *top = edge + 129;
    for (int64_t y = 0; y < h; y++) {
        uint16_t *row = dst + y * stride;
        const int16_t left_s = (int16_t)edge[127 - y];
        const __m256i v_left = _mm256_set1_epi16(left_s);
        const __m256i v_td = _mm256_abs_epi16(_mm256_sub_epi16(v_tl, v_left));
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i v_top = _mm256_loadu_si256((const __m256i *)(top + x));
            __m256i v_ld = _mm256_abs_epi16(_mm256_sub_epi16(v_tl, v_top));
            __m256i v_tld = _mm256_abs_epi16(_mm256_sub_epi16(v_tl2, _mm256_add_epi16(v_left, v_top)));
            __m256i res = _mm256_blendv_epi8(v_top, v_tl, _mm256_cmpgt_epi16(v_td, v_tld));
            __m256i gt_l = _mm256_or_si256(_mm256_cmpgt_epi16(v_ld, v_td), _mm256_cmpgt_epi16(v_ld, v_tld));
            res = _mm256_blendv_epi8(res, v_left, _mm256_xor_si256(gt_l, v_ones));
            res = _mm256_min_epi16(_mm256_max_epi16(res, v_zero), v_max);
            _mm256_storeu_si256((__m256i *)(row + x), res);
        }
        if (x + 8 <= w) {
            __m128i vt = _mm_loadu_si128((const __m128i *)(top + x));
            __m128i vl = _mm256_castsi256_si128(v_left);
            __m128i vtl = _mm256_castsi256_si128(v_tl);
            __m128i vtl2 = _mm256_castsi256_si128(v_tl2);
            __m128i vtd = _mm256_castsi256_si128(v_td);
            __m128i vld = _mm_abs_epi16(_mm_sub_epi16(vtl, vt));
            __m128i vtld = _mm_abs_epi16(_mm_sub_epi16(vtl2, _mm_add_epi16(vl, vt)));
            __m128i res = _mm_blendv_epi8(vt, vtl, _mm_cmpgt_epi16(vtd, vtld));
            __m128i gt_l = _mm_or_si128(_mm_cmpgt_epi16(vld, vtd), _mm_cmpgt_epi16(vld, vtld));
            res = _mm_blendv_epi8(vl, res, gt_l);
            res = _mm_min_epi16(_mm_max_epi16(res, _mm_setzero_si128()), _mm256_castsi256_si128(v_max));
            _mm_storeu_si128((__m128i *)(row + x), res);
            x += 8;
        }
        for (; x < w; x++) {
            int32_t t = top[x];
            int32_t tl = edge[128];
            int32_t base = left_s + t - tl;
            int32_t ld = av1_iabs(left_s - base);
            int32_t td = av1_iabs(t - base);
            int32_t tld = av1_iabs(tl - base);
            int32_t px = (ld <= td && ld <= tld) ? left_s : ((td <= tld) ? t : tl);
            row[x] = (uint16_t)av1_iclip(px, 0, max_px);
        }
    }
}

KTV_TARGET_AVX2 static void intra_smooth_u16_avx2(
    uint16_t *dst, int64_t stride, const uint16_t *edge, const uint8_t *sm,
    int64_t w, int64_t h, int32_t mode, int32_t max_px) {
    const uint16_t *top = edge + 129;
    const int32_t right = edge[128 + w];
    const int32_t bot = edge[128 - h];
    const uint8_t *sm_x = sm + w;
    const __m256i v256 = _mm256_set1_epi32(256);
    const __m256i v128 = _mm256_set1_epi32(128);
    const __m256i v_zero = _mm256_setzero_si256();
    const __m256i v_max = _mm256_set1_epi32(max_px);
    for (int64_t y = 0; y < h; y++) {
        uint16_t *row = dst + y * stride;
        const int32_t wy = sm[h + y];
        const int32_t left = edge[127 - y];
        const __m256i v_wy = _mm256_set1_epi32(wy);
        const __m256i v_bot_t = _mm256_set1_epi32((256 - wy) * bot);
        const __m256i v_left = _mm256_set1_epi32(left);
        const __m256i v_right = _mm256_set1_epi32(right);
        int64_t x = 0;
        for (; x + 8 <= w; x += 8) {
            __m256i vt = _mm256_cvtepu16_epi32(_mm_loadu_si128((const __m128i *)(top + x)));
            __m256i vwx = _mm256_cvtepu8_epi32(_mm_loadl_epi64((const __m128i *)(sm_x + x)));
            __m256i sum;
            if (mode == 6) {
                __m256i vy = _mm256_add_epi32(_mm256_mullo_epi32(v_wy, vt), v_bot_t);
                __m256i vx = _mm256_add_epi32(_mm256_mullo_epi32(vwx, v_left), _mm256_mullo_epi32(_mm256_sub_epi32(v256, vwx), v_right));
                sum = _mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(vy, vx), v256), 9);
            } else if (mode == 7) {
                sum = _mm256_srai_epi32(_mm256_add_epi32(_mm256_add_epi32(_mm256_mullo_epi32(v_wy, vt), v_bot_t), v128), 8);
            } else {
                __m256i vx = _mm256_add_epi32(_mm256_mullo_epi32(vwx, v_left), _mm256_mullo_epi32(_mm256_sub_epi32(v256, vwx), v_right));
                sum = _mm256_srai_epi32(_mm256_add_epi32(vx, v128), 8);
            }
            sum = _mm256_min_epi32(_mm256_max_epi32(sum, v_zero), v_max);
            __m128i lo = _mm256_castsi256_si128(sum);
            __m128i hi = _mm256_extracti128_si256(sum, 1);
            _mm_storeu_si128((__m128i *)(row + x), _mm_packus_epi32(lo, hi));
        }
        if (x + 4 <= w) {
            int32_t sm4 = 0;
            memcpy(&sm4, sm_x + x, 4);
            __m128i vt = _mm_cvtepu16_epi32(_mm_loadl_epi64((const __m128i *)(top + x)));
            __m128i vwx = _mm_cvtepu8_epi32(_mm_cvtsi32_si128(sm4));
            __m128i sum;
            if (mode == 6) {
                __m128i vy = _mm_add_epi32(_mm_mullo_epi32(_mm256_castsi256_si128(v_wy), vt), _mm256_castsi256_si128(v_bot_t));
                __m128i vx = _mm_add_epi32(_mm_mullo_epi32(vwx, _mm256_castsi256_si128(v_left)),
                    _mm_mullo_epi32(_mm_sub_epi32(_mm256_castsi256_si128(v256), vwx), _mm256_castsi256_si128(v_right)));
                sum = _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(vy, vx), _mm256_castsi256_si128(v256)), 9);
            } else if (mode == 7) {
                sum = _mm_srai_epi32(_mm_add_epi32(_mm_add_epi32(_mm_mullo_epi32(_mm256_castsi256_si128(v_wy), vt), _mm256_castsi256_si128(v_bot_t)), _mm256_castsi256_si128(v128)), 8);
            } else {
                __m128i vx = _mm_add_epi32(_mm_mullo_epi32(vwx, _mm256_castsi256_si128(v_left)),
                    _mm_mullo_epi32(_mm_sub_epi32(_mm256_castsi256_si128(v256), vwx), _mm256_castsi256_si128(v_right)));
                sum = _mm_srai_epi32(_mm_add_epi32(vx, _mm256_castsi256_si128(v128)), 8);
            }
            sum = _mm_min_epi32(_mm_max_epi32(sum, _mm_setzero_si128()), _mm256_castsi256_si128(v_max));
            _mm_storel_epi64((__m128i *)(row + x), _mm_packus_epi32(sum, sum));
            x += 4;
        }
        for (; x < w; x++) {
            int32_t wx = sm_x[x];
            int32_t t = top[x];
            int32_t px;
            if (mode == 6) px = (wy * t + (256 - wy) * bot + wx * left + (256 - wx) * right + 256) >> 9;
            else if (mode == 7) px = (wy * t + (256 - wy) * bot + 128) >> 8;
            else px = (wx * left + (256 - wx) * right + 128) >> 8;
            row[x] = (uint16_t)av1_iclip(px, 0, max_px);
        }
    }
}
#endif

void ktv_av1_intra_pred_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_u16_ro edge,
    int64_t w, int64_t h, int32_t mode, int32_t dc_val, ktv_bytes_ro sm_w, int32_t max_px);

void ktv_av1_intra_pred_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_u16_ro edge,
    int64_t w, int64_t h, int32_t mode, int32_t dc_val, ktv_bytes_ro sm_w, int32_t max_px) {
    if (!dst.data || w <= 0 || h <= 0 || w > 64 || h > 64 || max_px < 0) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    uint16_t *d = dst.data + dst_off;
#if KTV_X86
    const int32_t use_avx2 = ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2);
#endif
    if (mode == 0 || mode == 11 || mode == 12 || mode == 13) {
        uint16_t dc = (uint16_t)av1_iclip(dc_val, 0, max_px);
#if KTV_X86
        if (use_avx2 && w >= 8) intra_splat_u16_avx2(d, stride, w, h, dc);
        else
#endif
        {
            for (int64_t y = 0; y < h; y++) {
                uint16_t *row = d + y * stride;
                for (int64_t x = 0; x < w; x++) row[x] = dc;
            }
        }
        return;
    }
    if (!edge.data || edge.len < 129 + w) return;
    if (mode == 1) {
        const uint16_t *top = edge.data + 129;
        for (int64_t y = 0; y < h; y++) memcpy(d + y * stride, top, (size_t)w * 2);
        return;
    }
    if (mode == 2) {
        for (int64_t y = 0; y < h; y++) {
            uint16_t px = edge.data[127 - y];
            uint16_t *row = d + y * stride;
#if KTV_X86
            if (use_avx2 && w >= 16) {
                intra_splat_u16_avx2(row, w, w, 1, px);
            } else
#endif
            {
                for (int64_t x = 0; x < w; x++) row[x] = px;
            }
        }
        return;
    }
    if (mode == 9) {
#if KTV_X86
        if (use_avx2 && max_px <= 4095 && w >= 8) { intra_paeth_u16_avx2(d, stride, edge.data, w, h, max_px); return; }
#endif
        int32_t tl = edge.data[128];
        const uint16_t *top = edge.data + 129;
        for (int64_t y = 0; y < h; y++) {
            uint16_t *row = d + y * stride;
            int32_t left = edge.data[127 - y];
            for (int64_t x = 0; x < w; x++) {
                int32_t t = top[x];
                int32_t base = left + t - tl;
                int32_t ld = av1_iabs(left - base);
                int32_t td = av1_iabs(t - base);
                int32_t tld = av1_iabs(tl - base);
                int32_t px = (ld <= td && ld <= tld) ? left : ((td <= tld) ? t : tl);
                row[x] = (uint16_t)av1_iclip(px, 0, max_px);
            }
        }
        return;
    }
    if (!sm_w.data || sm_w.len < w + w || sm_w.len < h + h) return;
#if KTV_X86
    if (use_avx2 && max_px <= 4095) { intra_smooth_u16_avx2(d, stride, edge.data, sm_w.data, w, h, mode, max_px); return; }
#endif
    const uint16_t *top = edge.data + 129;
    int32_t right = edge.data[128 + w];
    int32_t bot = edge.data[128 - h];
    const uint8_t *sm_x = sm_w.data + w;
    for (int64_t y = 0; y < h; y++) {
        uint16_t *row = d + y * stride;
        int32_t wy = sm_w.data[h + y];
        int32_t left = edge.data[127 - y];
        for (int64_t x = 0; x < w; x++) {
            int32_t wx = sm_x[x];
            int32_t t = top[x];
            int32_t px;
            if (mode == 6) px = (wy * t + (256 - wy) * bot + wx * left + (256 - wx) * right + 256) >> 9;
            else if (mode == 7) px = (wy * t + (256 - wy) * bot + 128) >> 8;
            else px = (wx * left + (256 - wx) * right + 128) >> 8;
            row[x] = (uint16_t)av1_iclip(px, 0, max_px);
        }
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void cfl_pred_u8_avx2(
    uint8_t *dst, int64_t stride, const int16_t *ac, int64_t w, int64_t h, int32_t dc, int32_t alpha) {
    const __m256i valpha = _mm256_set1_epi32(alpha);
    const __m256i v32 = _mm256_set1_epi32(32);
    const __m256i vdc = _mm256_set1_epi32(dc);
    for (int64_t y = 0; y < h; y++) {
        uint8_t *row = dst + y * stride;
        const int16_t *ar = ac + y * w;
        int64_t x = 0;
        for (; x + 8 <= w; x += 8) {
            __m256i vac = _mm256_cvtepi16_epi32(_mm_loadu_si128((const __m128i *)(ar + x)));
            __m256i prod = _mm256_mullo_epi32(vac, valpha);
            __m256i mag = _mm256_srai_epi32(_mm256_add_epi32(_mm256_abs_epi32(prod), v32), 6);
            __m256i sum = _mm256_add_epi32(vdc, _mm256_sign_epi32(mag, prod));
            __m128i p16 = _mm_packs_epi32(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1));
            _mm_storel_epi64((__m128i *)(row + x), _mm_packus_epi16(p16, p16));
        }
        if (x + 4 <= w) {
            __m128i vac = _mm_cvtepi16_epi32(_mm_loadl_epi64((const __m128i *)(ar + x)));
            __m128i prod = _mm_mullo_epi32(vac, _mm256_castsi256_si128(valpha));
            __m128i mag = _mm_srai_epi32(_mm_add_epi32(_mm_abs_epi32(prod), _mm256_castsi256_si128(v32)), 6);
            __m128i sum = _mm_add_epi32(_mm256_castsi256_si128(vdc), _mm_sign_epi32(mag, prod));
            __m128i p16 = _mm_packs_epi32(sum, sum);
            uint32_t v4 = (uint32_t)_mm_cvtsi128_si32(_mm_packus_epi16(p16, p16));
            memcpy(row + x, &v4, 4);
            x += 4;
        }
        for (; x < w; x++) {
            int32_t d = alpha * (int32_t)ar[x];
            int32_t m = (av1_iabs(d) + 32) >> 6;
            row[x] = av1_clamp_u8(dc + ((d < 0) ? -m : m));
        }
    }
}
#endif

void ktv_av1_cfl_pred_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro ac,
    int64_t w, int64_t h, int32_t dc, int32_t alpha);

void ktv_av1_cfl_pred_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro ac,
    int64_t w, int64_t h, int32_t dc, int32_t alpha) {
    int64_t wh = 0;
    if (!dst.data || !ac.data || w <= 0 || h <= 0 || !ktv_mul_i64_ok(w, h, &wh) || wh > ac.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    uint8_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        cfl_pred_u8_avx2(d, stride, ac.data, w, h, dc, alpha);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint8_t *row = d + y * stride;
        const int16_t *ar = ac.data + y * w;
        for (int64_t x = 0; x < w; x++) {
            int32_t diff = alpha * (int32_t)ar[x];
            int32_t mag = (av1_iabs(diff) + 32) >> 6;
            row[x] = av1_clamp_u8(dc + ((diff < 0) ? -mag : mag));
        }
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void cfl_pred_u16_avx2(
    uint16_t *dst, int64_t stride, const int16_t *ac, int64_t w, int64_t h,
    int32_t dc, int32_t alpha, int32_t max_px) {
    const __m256i valpha = _mm256_set1_epi32(alpha);
    const __m256i v32 = _mm256_set1_epi32(32);
    const __m256i vdc = _mm256_set1_epi32(dc);
    const __m256i vzero = _mm256_setzero_si256();
    const __m256i vmax = _mm256_set1_epi32(max_px);
    for (int64_t y = 0; y < h; y++) {
        uint16_t *row = dst + y * stride;
        const int16_t *ar = ac + y * w;
        int64_t x = 0;
        for (; x + 8 <= w; x += 8) {
            __m256i vac = _mm256_cvtepi16_epi32(_mm_loadu_si128((const __m128i *)(ar + x)));
            __m256i prod = _mm256_mullo_epi32(vac, valpha);
            __m256i mag = _mm256_srai_epi32(_mm256_add_epi32(_mm256_abs_epi32(prod), v32), 6);
            __m256i sum = _mm256_add_epi32(vdc, _mm256_sign_epi32(mag, prod));
            sum = _mm256_min_epi32(_mm256_max_epi32(sum, vzero), vmax);
            _mm_storeu_si128((__m128i *)(row + x), _mm_packus_epi32(_mm256_castsi256_si128(sum), _mm256_extracti128_si256(sum, 1)));
        }
        if (x + 4 <= w) {
            __m128i vac = _mm_cvtepi16_epi32(_mm_loadl_epi64((const __m128i *)(ar + x)));
            __m128i prod = _mm_mullo_epi32(vac, _mm256_castsi256_si128(valpha));
            __m128i mag = _mm_srai_epi32(_mm_add_epi32(_mm_abs_epi32(prod), _mm256_castsi256_si128(v32)), 6);
            __m128i sum = _mm_add_epi32(_mm256_castsi256_si128(vdc), _mm_sign_epi32(mag, prod));
            sum = _mm_min_epi32(_mm_max_epi32(sum, _mm_setzero_si128()), _mm256_castsi256_si128(vmax));
            _mm_storel_epi64((__m128i *)(row + x), _mm_packus_epi32(sum, sum));
            x += 4;
        }
        for (; x < w; x++) {
            int32_t d = alpha * (int32_t)ar[x];
            int32_t m = (av1_iabs(d) + 32) >> 6;
            row[x] = (uint16_t)av1_iclip(dc + ((d < 0) ? -m : m), 0, max_px);
        }
    }
}
#endif

void ktv_av1_cfl_pred_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro ac,
    int64_t w, int64_t h, int32_t dc, int32_t alpha, int32_t max_px);

void ktv_av1_cfl_pred_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro ac,
    int64_t w, int64_t h, int32_t dc, int32_t alpha, int32_t max_px) {
    int64_t wh = 0;
    if (!dst.data || !ac.data || w <= 0 || h <= 0 || max_px < 0 || !ktv_mul_i64_ok(w, h, &wh) || wh > ac.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    uint16_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        cfl_pred_u16_avx2(d, stride, ac.data, w, h, dc, alpha, max_px);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint16_t *row = d + y * stride;
        const int16_t *ar = ac.data + y * w;
        for (int64_t x = 0; x < w; x++) {
            int32_t diff = alpha * (int32_t)ar[x];
            int32_t mag = (av1_iabs(diff) + 32) >> 6;
            row[x] = (uint16_t)av1_iclip(dc + ((diff < 0) ? -mag : mag), 0, max_px);
        }
    }
}

/* ---- Inter Compound & Blend (u8 & u16) ---- */

#if KTV_X86
KTV_TARGET_AVX2 static void comp_avg_u8_avx2(
    uint8_t *dst, int64_t stride, const int16_t *t1, const int16_t *t2, int64_t w, int64_t h) {
    const __m256i v16 = _mm256_set1_epi16(16);
    for (int64_t y = 0; y < h; y++) {
        uint8_t *dr = dst + y * stride;
        const int16_t *r1 = t1 + y * w;
        const int16_t *r2 = t2 + y * w;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(r1 + x));
            __m256i b = _mm256_loadu_si256((const __m256i *)(r2 + x));
            __m256i s = _mm256_srai_epi16(_mm256_add_epi16(_mm256_add_epi16(a, b), v16), 5);
            __m128i lo = _mm256_castsi256_si128(s);
            __m128i hi = _mm256_extracti128_si256(s, 1);
            _mm_storeu_si128((__m128i *)(dr + x), _mm_packus_epi16(lo, hi));
        }
        if (x + 8 <= w) {
            __m128i a = _mm_loadu_si128((const __m128i *)(r1 + x));
            __m128i b = _mm_loadu_si128((const __m128i *)(r2 + x));
            __m128i s = _mm_srai_epi16(_mm_add_epi16(_mm_add_epi16(a, b), _mm256_castsi256_si128(v16)), 5);
            _mm_storel_epi64((__m128i *)(dr + x), _mm_packus_epi16(s, s));
            x += 8;
        }
        for (; x < w; x++) dr[x] = av1_clamp_u8(((int32_t)r1[x] + (int32_t)r2[x] + 16) >> 5);
    }
}
#endif

void ktv_av1_comp_avg_u8(ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h);

void ktv_av1_comp_avg_u8(ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h) {
    int64_t wh = 0;
    if (!dst.data || !t1.data || !t2.data || w <= 0 || h <= 0 || !ktv_mul_i64_ok(w, h, &wh) || wh > t1.len || wh > t2.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    uint8_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        comp_avg_u8_avx2(d, stride, t1.data, t2.data, w, h);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint8_t *dr = d + y * stride;
        const int16_t *r1 = t1.data + y * w;
        const int16_t *r2 = t2.data + y * w;
        for (int64_t x = 0; x < w; x++) dr[x] = av1_clamp_u8(((int32_t)r1[x] + (int32_t)r2[x] + 16) >> 5);
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void comp_w_avg_u8_avx2(
    uint8_t *dst, int64_t stride, const int16_t *t1, const int16_t *t2, int64_t w, int64_t h, int32_t wt) {
    const __m256i vw = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)wt | ((uint32_t)(uint16_t)(int16_t)(16 - wt) << 16)));
    const __m256i v128 = _mm256_set1_epi32(128);
    const __m128i vw128 = _mm256_castsi256_si128(vw);
    const __m128i v128_128 = _mm256_castsi256_si128(v128);
    for (int64_t y = 0; y < h; y++) {
        uint8_t *dr = dst + y * stride;
        const int16_t *r1 = t1 + y * w;
        const int16_t *r2 = t2 + y * w;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(r1 + x));
            __m256i b = _mm256_loadu_si256((const __m256i *)(r2 + x));
            __m256i lo = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(a, b), vw), v128), 8);
            __m256i hi = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(a, b), vw), v128), 8);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            _mm_storeu_si128((__m128i *)(dr + x), _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
        }
        if (x + 8 <= w) {
            __m128i a = _mm_loadu_si128((const __m128i *)(r1 + x));
            __m128i b = _mm_loadu_si128((const __m128i *)(r2 + x));
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), vw128), v128_128), 8);
            __m128i hi = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(a, b), vw128), v128_128), 8);
            __m128i p16 = _mm_packs_epi32(lo, hi);
            _mm_storel_epi64((__m128i *)(dr + x), _mm_packus_epi16(p16, p16));
            x += 8;
        }
        for (; x < w; x++) dr[x] = av1_clamp_u8(((int32_t)r1[x] * wt + (int32_t)r2[x] * (16 - wt) + 128) >> 8);
    }
}
#endif

void ktv_av1_comp_w_avg_u8(ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt);

void ktv_av1_comp_w_avg_u8(ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt) {
    int64_t wh = 0;
    if (!dst.data || !t1.data || !t2.data || w <= 0 || h <= 0 || !ktv_mul_i64_ok(w, h, &wh) || wh > t1.len || wh > t2.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    uint8_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        comp_w_avg_u8_avx2(d, stride, t1.data, t2.data, w, h, wt);
        return;
    }
#endif
    int32_t w2 = 16 - wt;
    for (int64_t y = 0; y < h; y++) {
        uint8_t *dr = d + y * stride;
        const int16_t *r1 = t1.data + y * w;
        const int16_t *r2 = t2.data + y * w;
        for (int64_t x = 0; x < w; x++) dr[x] = av1_clamp_u8(((int32_t)r1[x] * wt + (int32_t)r2[x] * w2 + 128) >> 8);
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void comp_mask_u8_avx2(
    uint8_t *dst, int64_t stride, const int16_t *t1, const int16_t *t2,
    int64_t w, int64_t h, const uint8_t *mask) {
    const __m256i v64 = _mm256_set1_epi16(64);
    const __m256i v512 = _mm256_set1_epi32(512);
    const __m128i v64_128 = _mm256_castsi256_si128(v64);
    const __m128i v512_128 = _mm256_castsi256_si128(v512);
    for (int64_t y = 0; y < h; y++) {
        uint8_t *dr = dst + y * stride;
        const int16_t *r1 = t1 + y * w;
        const int16_t *r2 = t2 + y * w;
        const uint8_t *mr = mask + y * w;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(r1 + x));
            __m256i b = _mm256_loadu_si256((const __m256i *)(r2 + x));
            __m256i m1 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(mr + x)));
            __m256i m2 = _mm256_sub_epi16(v64, m1);
            __m256i lo = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(a, b), _mm256_unpacklo_epi16(m1, m2)), v512), 10);
            __m256i hi = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(a, b), _mm256_unpackhi_epi16(m1, m2)), v512), 10);
            __m256i p16 = _mm256_packs_epi32(lo, hi);
            _mm_storeu_si128((__m128i *)(dr + x), _mm_packus_epi16(_mm256_castsi256_si128(p16), _mm256_extracti128_si256(p16, 1)));
        }
        if (x + 8 <= w) {
            __m128i a = _mm_loadu_si128((const __m128i *)(r1 + x));
            __m128i b = _mm_loadu_si128((const __m128i *)(r2 + x));
            __m128i m1 = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(mr + x)));
            __m128i m2 = _mm_sub_epi16(v64_128, m1);
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), _mm_unpacklo_epi16(m1, m2)), v512_128), 10);
            __m128i hi = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(a, b), _mm_unpackhi_epi16(m1, m2)), v512_128), 10);
            __m128i p16 = _mm_packs_epi32(lo, hi);
            _mm_storel_epi64((__m128i *)(dr + x), _mm_packus_epi16(p16, p16));
            x += 8;
        }
        for (; x < w; x++) {
            int32_t m = mr[x];
            dr[x] = av1_clamp_u8(((int32_t)r1[x] * m + (int32_t)r2[x] * (64 - m) + 512) >> 10);
        }
    }
}
#endif

void ktv_av1_comp_mask_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off);

void ktv_av1_comp_mask_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off) {
    int64_t wh = 0, mend = 0;
    if (!dst.data || !t1.data || !t2.data || !mask.data || w <= 0 || h <= 0 || mask_off < 0) return;
    if (!ktv_mul_i64_ok(w, h, &wh) || wh > t1.len || wh > t2.len || !ktv_add_i64_ok(mask_off, wh, &mend) || mend > mask.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    uint8_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        comp_mask_u8_avx2(d, stride, t1.data, t2.data, w, h, mask.data + mask_off);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint8_t *dr = d + y * stride;
        const int16_t *r1 = t1.data + y * w;
        const int16_t *r2 = t2.data + y * w;
        const uint8_t *mr = mask.data + mask_off + y * w;
        for (int64_t x = 0; x < w; x++) {
            int32_t m = mr[x];
            dr[x] = av1_clamp_u8(((int32_t)r1[x] * m + (int32_t)r2[x] * (64 - m) + 512) >> 10);
        }
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void blend_u8_avx2(
    uint8_t *dst, int64_t stride, const uint8_t *tmp, int64_t w, int64_t h, const uint8_t *mask) {
    const __m256i v64 = _mm256_set1_epi16(64);
    const __m256i v32 = _mm256_set1_epi16(32);
    for (int64_t y = 0; y < h; y++) {
        uint8_t *dr = dst + y * stride;
        const uint8_t *tr = tmp + y * w;
        const uint8_t *mr = mask + y * w;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i a = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(dr + x)));
            __m256i b = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(tr + x)));
            __m256i m = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(mr + x)));
            __m256i s = _mm256_srai_epi16(_mm256_add_epi16(
                _mm256_add_epi16(_mm256_mullo_epi16(a, _mm256_sub_epi16(v64, m)), _mm256_mullo_epi16(b, m)), v32), 6);
            __m128i lo = _mm256_castsi256_si128(s);
            __m128i hi = _mm256_extracti128_si256(s, 1);
            _mm_storeu_si128((__m128i *)(dr + x), _mm_packus_epi16(lo, hi));
        }
        if (x + 8 <= w) {
            __m128i a = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(dr + x)));
            __m128i b = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(tr + x)));
            __m128i m = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(mr + x)));
            __m128i s = _mm_srai_epi16(_mm_add_epi16(
                _mm_add_epi16(_mm_mullo_epi16(a, _mm_sub_epi16(_mm256_castsi256_si128(v64), m)), _mm_mullo_epi16(b, m)),
                _mm256_castsi256_si128(v32)), 6);
            _mm_storel_epi64((__m128i *)(dr + x), _mm_packus_epi16(s, s));
            x += 8;
        }
        for (; x < w; x++) {
            int32_t a = dr[x], b = tr[x], m = mr[x];
            dr[x] = (uint8_t)((a * (64 - m) + b * m + 32) >> 6);
        }
    }
}
#endif

void ktv_av1_blend_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_bytes_ro tmp,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off);

void ktv_av1_blend_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_bytes_ro tmp,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off) {
    int64_t wh = 0, mend = 0;
    if (!dst.data || !tmp.data || !mask.data || w <= 0 || h <= 0 || mask_off < 0) return;
    if (!ktv_mul_i64_ok(w, h, &wh) || wh > tmp.len || !ktv_add_i64_ok(mask_off, wh, &mend) || mend > mask.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    uint8_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        blend_u8_avx2(d, stride, tmp.data, w, h, mask.data + mask_off);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint8_t *dr = d + y * stride;
        const uint8_t *tr = tmp.data + y * w;
        const uint8_t *mr = mask.data + mask_off + y * w;
        for (int64_t x = 0; x < w; x++) {
            int32_t a = dr[x], b = tr[x], m = mr[x];
            dr[x] = (uint8_t)((a * (64 - m) + b * m + 32) >> 6);
        }
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void comp_avg_u16_avx2(
    uint16_t *dst, int64_t stride, const int16_t *t1, const int16_t *t2,
    int64_t w, int64_t h, int32_t rnd, int32_t max_px) {
    const __m256i vone = _mm256_set1_epi16(1);
    const __m256i vrnd = _mm256_set1_epi32(rnd);
    const __m256i vzero16 = _mm256_setzero_si256();
    const __m256i vmax16 = _mm256_set1_epi16((int16_t)max_px);
    const __m128i vone128 = _mm256_castsi256_si128(vone);
    const __m128i vrnd128 = _mm256_castsi256_si128(vrnd);
    const __m128i vzero128 = _mm256_castsi256_si128(vzero16);
    const __m128i vmax128 = _mm256_castsi256_si128(vmax16);
    for (int64_t y = 0; y < h; y++) {
        uint16_t *dr = dst + y * stride;
        const int16_t *r1 = t1 + y * w;
        const int16_t *r2 = t2 + y * w;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(r1 + x));
            __m256i b = _mm256_loadu_si256((const __m256i *)(r2 + x));
            __m256i lo = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(a, b), vone), vrnd), 5);
            __m256i hi = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(a, b), vone), vrnd), 5);
            __m256i p16 = _mm256_min_epi16(_mm256_max_epi16(_mm256_packs_epi32(lo, hi), vzero16), vmax16);
            _mm256_storeu_si256((__m256i *)(dr + x), p16);
        }
        if (x + 8 <= w) {
            __m128i a = _mm_loadu_si128((const __m128i *)(r1 + x));
            __m128i b = _mm_loadu_si128((const __m128i *)(r2 + x));
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), vone128), vrnd128), 5);
            __m128i hi = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(a, b), vone128), vrnd128), 5);
            _mm_storeu_si128((__m128i *)(dr + x), _mm_min_epi16(_mm_max_epi16(_mm_packs_epi32(lo, hi), vzero128), vmax128));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i a = _mm_loadl_epi64((const __m128i *)(r1 + x));
            __m128i b = _mm_loadl_epi64((const __m128i *)(r2 + x));
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), vone128), vrnd128), 5);
            _mm_storel_epi64((__m128i *)(dr + x), _mm_min_epi16(_mm_max_epi16(_mm_packs_epi32(lo, lo), vzero128), vmax128));
            x += 4;
        }
        for (; x < w; x++) dr[x] = (uint16_t)av1_iclip(((int32_t)r1[x] + (int32_t)r2[x] + rnd) >> 5, 0, max_px);
    }
}
#endif

void ktv_av1_comp_avg_u16(ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t bd);

void ktv_av1_comp_avg_u16(ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t bd) {
    int64_t wh = 0;
    if (!dst.data || !t1.data || !t2.data || w <= 0 || h <= 0 || bd < 8 || bd > 12) return;
    if (!ktv_mul_i64_ok(w, h, &wh) || wh > t1.len || wh > t2.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    int32_t max_px = (1 << bd) - 1;
    int32_t rnd = 16 + ((bd > 8) ? 16384 : 0);
    uint16_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        comp_avg_u16_avx2(d, stride, t1.data, t2.data, w, h, rnd, max_px);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint16_t *dr = d + y * stride;
        const int16_t *r1 = t1.data + y * w;
        const int16_t *r2 = t2.data + y * w;
        for (int64_t x = 0; x < w; x++) dr[x] = (uint16_t)av1_iclip(((int32_t)r1[x] + (int32_t)r2[x] + rnd) >> 5, 0, max_px);
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void comp_w_avg_u16_avx2(
    uint16_t *dst, int64_t stride, const int16_t *t1, const int16_t *t2,
    int64_t w, int64_t h, int32_t wt, int32_t rnd, int32_t max_px) {
    const __m256i vw = _mm256_set1_epi32((int32_t)((uint32_t)(uint16_t)(int16_t)wt | ((uint32_t)(uint16_t)(int16_t)(16 - wt) << 16)));
    const __m256i vrnd = _mm256_set1_epi32(rnd);
    const __m256i vzero16 = _mm256_setzero_si256();
    const __m256i vmax16 = _mm256_set1_epi16((int16_t)max_px);
    const __m128i vw128 = _mm256_castsi256_si128(vw);
    const __m128i vrnd128 = _mm256_castsi256_si128(vrnd);
    const __m128i vzero128 = _mm256_castsi256_si128(vzero16);
    const __m128i vmax128 = _mm256_castsi256_si128(vmax16);
    for (int64_t y = 0; y < h; y++) {
        uint16_t *dr = dst + y * stride;
        const int16_t *r1 = t1 + y * w;
        const int16_t *r2 = t2 + y * w;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(r1 + x));
            __m256i b = _mm256_loadu_si256((const __m256i *)(r2 + x));
            __m256i lo = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(a, b), vw), vrnd), 8);
            __m256i hi = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(a, b), vw), vrnd), 8);
            __m256i p16 = _mm256_min_epi16(_mm256_max_epi16(_mm256_packs_epi32(lo, hi), vzero16), vmax16);
            _mm256_storeu_si256((__m256i *)(dr + x), p16);
        }
        if (x + 8 <= w) {
            __m128i a = _mm_loadu_si128((const __m128i *)(r1 + x));
            __m128i b = _mm_loadu_si128((const __m128i *)(r2 + x));
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), vw128), vrnd128), 8);
            __m128i hi = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(a, b), vw128), vrnd128), 8);
            _mm_storeu_si128((__m128i *)(dr + x), _mm_min_epi16(_mm_max_epi16(_mm_packs_epi32(lo, hi), vzero128), vmax128));
            x += 8;
        }
        if (x + 4 <= w) {
            __m128i a = _mm_loadl_epi64((const __m128i *)(r1 + x));
            __m128i b = _mm_loadl_epi64((const __m128i *)(r2 + x));
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), vw128), vrnd128), 8);
            _mm_storel_epi64((__m128i *)(dr + x), _mm_min_epi16(_mm_max_epi16(_mm_packs_epi32(lo, lo), vzero128), vmax128));
            x += 4;
        }
        for (; x < w; x++) dr[x] = (uint16_t)av1_iclip(((int32_t)r1[x] * wt + (int32_t)r2[x] * (16 - wt) + rnd) >> 8, 0, max_px);
    }
}
#endif

void ktv_av1_comp_w_avg_u16(ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt, int32_t bd);

void ktv_av1_comp_w_avg_u16(ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt, int32_t bd) {
    int64_t wh = 0;
    if (!dst.data || !t1.data || !t2.data || w <= 0 || h <= 0 || bd < 8 || bd > 12) return;
    if (!ktv_mul_i64_ok(w, h, &wh) || wh > t1.len || wh > t2.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    int32_t max_px = (1 << bd) - 1;
    int32_t rnd = 128 + ((bd > 8) ? 8192 * 16 : 0);
    uint16_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        comp_w_avg_u16_avx2(d, stride, t1.data, t2.data, w, h, wt, rnd, max_px);
        return;
    }
#endif
    int32_t w2 = 16 - wt;
    for (int64_t y = 0; y < h; y++) {
        uint16_t *dr = d + y * stride;
        const int16_t *r1 = t1.data + y * w;
        const int16_t *r2 = t2.data + y * w;
        for (int64_t x = 0; x < w; x++) dr[x] = (uint16_t)av1_iclip(((int32_t)r1[x] * wt + (int32_t)r2[x] * w2 + rnd) >> 8, 0, max_px);
    }
}

#if KTV_X86
KTV_TARGET_AVX2 static void comp_mask_u16_avx2(
    uint16_t *dst, int64_t stride, const int16_t *t1, const int16_t *t2,
    int64_t w, int64_t h, const uint8_t *mask, int32_t rnd, int32_t max_px) {
    const __m256i v64 = _mm256_set1_epi16(64);
    const __m256i vrnd = _mm256_set1_epi32(rnd);
    const __m256i vzero16 = _mm256_setzero_si256();
    const __m256i vmax16 = _mm256_set1_epi16((int16_t)max_px);
    const __m128i v64_128 = _mm256_castsi256_si128(v64);
    const __m128i vrnd128 = _mm256_castsi256_si128(vrnd);
    const __m128i vzero128 = _mm256_castsi256_si128(vzero16);
    const __m128i vmax128 = _mm256_castsi256_si128(vmax16);
    for (int64_t y = 0; y < h; y++) {
        uint16_t *dr = dst + y * stride;
        const int16_t *r1 = t1 + y * w;
        const int16_t *r2 = t2 + y * w;
        const uint8_t *mr = mask + y * w;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(r1 + x));
            __m256i b = _mm256_loadu_si256((const __m256i *)(r2 + x));
            __m256i m1 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(mr + x)));
            __m256i m2 = _mm256_sub_epi16(v64, m1);
            __m256i lo = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(a, b), _mm256_unpacklo_epi16(m1, m2)), vrnd), 10);
            __m256i hi = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(a, b), _mm256_unpackhi_epi16(m1, m2)), vrnd), 10);
            _mm256_storeu_si256((__m256i *)(dr + x), _mm256_min_epi16(_mm256_max_epi16(_mm256_packs_epi32(lo, hi), vzero16), vmax16));
        }
        if (x + 8 <= w) {
            __m128i a = _mm_loadu_si128((const __m128i *)(r1 + x));
            __m128i b = _mm_loadu_si128((const __m128i *)(r2 + x));
            __m128i m1 = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(mr + x)));
            __m128i m2 = _mm_sub_epi16(v64_128, m1);
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), _mm_unpacklo_epi16(m1, m2)), vrnd128), 10);
            __m128i hi = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(a, b), _mm_unpackhi_epi16(m1, m2)), vrnd128), 10);
            _mm_storeu_si128((__m128i *)(dr + x), _mm_min_epi16(_mm_max_epi16(_mm_packs_epi32(lo, hi), vzero128), vmax128));
            x += 8;
        }
        if (x + 4 <= w) {
            int32_t m4 = 0;
            memcpy(&m4, mr + x, 4);
            __m128i a = _mm_loadl_epi64((const __m128i *)(r1 + x));
            __m128i b = _mm_loadl_epi64((const __m128i *)(r2 + x));
            __m128i m1 = _mm_cvtepu8_epi16(_mm_cvtsi32_si128(m4));
            __m128i m2 = _mm_sub_epi16(v64_128, m1);
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), _mm_unpacklo_epi16(m1, m2)), vrnd128), 10);
            _mm_storel_epi64((__m128i *)(dr + x), _mm_min_epi16(_mm_max_epi16(_mm_packs_epi32(lo, lo), vzero128), vmax128));
            x += 4;
        }
        for (; x < w; x++) {
            int32_t m = mr[x];
            dr[x] = (uint16_t)av1_iclip(((int32_t)r1[x] * m + (int32_t)r2[x] * (64 - m) + rnd) >> 10, 0, max_px);
        }
    }
}
#endif

void ktv_av1_comp_mask_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off, int32_t bd);

void ktv_av1_comp_mask_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i16_ro t1, ktv_i16_ro t2,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off, int32_t bd) {
    int64_t wh = 0, mend = 0;
    if (!dst.data || !t1.data || !t2.data || !mask.data || w <= 0 || h <= 0 || mask_off < 0 || bd < 8 || bd > 12) return;
    if (!ktv_mul_i64_ok(w, h, &wh) || wh > t1.len || wh > t2.len || !ktv_add_i64_ok(mask_off, wh, &mend) || mend > mask.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    int32_t max_px = (1 << bd) - 1;
    int32_t rnd = 512 + ((bd > 8) ? 8192 * 64 : 0);
    uint16_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        comp_mask_u16_avx2(d, stride, t1.data, t2.data, w, h, mask.data + mask_off, rnd, max_px);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint16_t *dr = d + y * stride;
        const int16_t *r1 = t1.data + y * w;
        const int16_t *r2 = t2.data + y * w;
        const uint8_t *mr = mask.data + mask_off + y * w;
        for (int64_t x = 0; x < w; x++) {
            int32_t m = mr[x];
            dr[x] = (uint16_t)av1_iclip(((int32_t)r1[x] * m + (int32_t)r2[x] * (64 - m) + rnd) >> 10, 0, max_px);
        }
    }
}

void ktv_av1_mt_comp_avg_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint8_t *dst = av1_mt_tile_dst_u8(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_bytes_rw dst_rw = { dst, dcap };
    ktv_av1_comp_avg_u8(dst_rw, d_off, dstride, t1, t2, w, h);
}

void ktv_av1_mt_comp_w_avg_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint8_t *dst = av1_mt_tile_dst_u8(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_bytes_rw dst_rw = { dst, dcap };
    ktv_av1_comp_w_avg_u8(dst_rw, d_off, dstride, t1, t2, w, h, wt);
}

void ktv_av1_mt_comp_mask_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint8_t *dst = av1_mt_tile_dst_u8(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_bytes_rw dst_rw = { dst, dcap };
    ktv_av1_comp_mask_u8(dst_rw, d_off, dstride, t1, t2, w, h, mask, mask_off);
}

void ktv_av1_mt_comp_avg_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t bd) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint16_t *dst = av1_mt_tile_dst_u16(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_u16_rw dst_rw = { dst, dcap };
    ktv_av1_comp_avg_u16(dst_rw, d_off, dstride, t1, t2, w, h, bd);
}

void ktv_av1_mt_comp_w_avg_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt, int32_t bd) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint16_t *dst = av1_mt_tile_dst_u16(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_u16_rw dst_rw = { dst, dcap };
    ktv_av1_comp_w_avg_u16(dst_rw, d_off, dstride, t1, t2, w, h, wt, bd);
}

void ktv_av1_mt_comp_mask_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off, int32_t bd) {
    int64_t d_off = 0, dstride = 0, dcap = 0;
    uint16_t *dst = av1_mt_tile_dst_u16(id, pl, x, y, w, h, tx0, ty0, tx1, ty1, &d_off, &dstride, &dcap);
    if (!dst) return;
    ktv_u16_rw dst_rw = { dst, dcap };
    ktv_av1_comp_mask_u16(dst_rw, d_off, dstride, t1, t2, w, h, mask, mask_off, bd);
}

#if KTV_X86
KTV_TARGET_AVX2 static void blend_u16_avx2(
    uint16_t *dst, int64_t stride, const uint16_t *tmp, int64_t w, int64_t h, const uint8_t *mask, int32_t max_px) {
    const __m256i v64 = _mm256_set1_epi16(64);
    const __m256i v32 = _mm256_set1_epi32(32);
    const __m256i vzero16 = _mm256_setzero_si256();
    const __m256i vmax16 = _mm256_set1_epi16((int16_t)max_px);
    const __m128i v64_128 = _mm256_castsi256_si128(v64);
    const __m128i v32_128 = _mm256_castsi256_si128(v32);
    const __m128i vzero128 = _mm256_castsi256_si128(vzero16);
    const __m128i vmax128 = _mm256_castsi256_si128(vmax16);
    for (int64_t y = 0; y < h; y++) {
        uint16_t *dr = dst + y * stride;
        const uint16_t *tr = tmp + y * w;
        const uint8_t *mr = mask + y * w;
        int64_t x = 0;
        for (; x + 16 <= w; x += 16) {
            __m256i a = _mm256_loadu_si256((const __m256i *)(dr + x));
            __m256i b = _mm256_loadu_si256((const __m256i *)(tr + x));
            __m256i m1 = _mm256_cvtepu8_epi16(_mm_loadu_si128((const __m128i *)(mr + x)));
            __m256i m0 = _mm256_sub_epi16(v64, m1);
            __m256i lo = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpacklo_epi16(a, b), _mm256_unpacklo_epi16(m0, m1)), v32), 6);
            __m256i hi = _mm256_srai_epi32(_mm256_add_epi32(_mm256_madd_epi16(_mm256_unpackhi_epi16(a, b), _mm256_unpackhi_epi16(m0, m1)), v32), 6);
            _mm256_storeu_si256((__m256i *)(dr + x), _mm256_min_epi16(_mm256_max_epi16(_mm256_packs_epi32(lo, hi), vzero16), vmax16));
        }
        if (x + 8 <= w) {
            __m128i a = _mm_loadu_si128((const __m128i *)(dr + x));
            __m128i b = _mm_loadu_si128((const __m128i *)(tr + x));
            __m128i m1 = _mm_cvtepu8_epi16(_mm_loadl_epi64((const __m128i *)(mr + x)));
            __m128i m0 = _mm_sub_epi16(v64_128, m1);
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), _mm_unpacklo_epi16(m0, m1)), v32_128), 6);
            __m128i hi = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpackhi_epi16(a, b), _mm_unpackhi_epi16(m0, m1)), v32_128), 6);
            _mm_storeu_si128((__m128i *)(dr + x), _mm_min_epi16(_mm_max_epi16(_mm_packs_epi32(lo, hi), vzero128), vmax128));
            x += 8;
        }
        if (x + 4 <= w) {
            int32_t m4 = 0;
            memcpy(&m4, mr + x, 4);
            __m128i a = _mm_loadl_epi64((const __m128i *)(dr + x));
            __m128i b = _mm_loadl_epi64((const __m128i *)(tr + x));
            __m128i m1 = _mm_cvtepu8_epi16(_mm_cvtsi32_si128(m4));
            __m128i m0 = _mm_sub_epi16(v64_128, m1);
            __m128i lo = _mm_srai_epi32(_mm_add_epi32(_mm_madd_epi16(_mm_unpacklo_epi16(a, b), _mm_unpacklo_epi16(m0, m1)), v32_128), 6);
            _mm_storel_epi64((__m128i *)(dr + x), _mm_min_epi16(_mm_max_epi16(_mm_packs_epi32(lo, lo), vzero128), vmax128));
            x += 4;
        }
        for (; x < w; x++) {
            int32_t a = dr[x], b = tr[x], m = mr[x];
            dr[x] = (uint16_t)av1_iclip((a * (64 - m) + b * m + 32) >> 6, 0, max_px);
        }
    }
}
#endif

void ktv_av1_blend_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_u16_ro tmp,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off, int32_t bd);

void ktv_av1_blend_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_u16_ro tmp,
    int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off, int32_t bd) {
    int64_t wh = 0, mend = 0;
    if (!dst.data || !tmp.data || !mask.data || w <= 0 || h <= 0 || mask_off < 0 || bd < 8 || bd > 12) return;
    if (!ktv_mul_i64_ok(w, h, &wh) || wh > tmp.len || !ktv_add_i64_ok(mask_off, wh, &mend) || mend > mask.len) return;
    if (!ktv_plane_bounds_ok(dst.len, dst_off, stride, w, h)) return;
    int32_t max_px = (1 << bd) - 1;
    uint16_t *d = dst.data + dst_off;
#if KTV_X86
    if (ktv_simd_is_enabled() && (ktv_simd_caps() & KTV_CAP_AVX2)) {
        blend_u16_avx2(d, stride, tmp.data, w, h, mask.data + mask_off, max_px);
        return;
    }
#endif
    for (int64_t y = 0; y < h; y++) {
        uint16_t *dr = d + y * stride;
        const uint16_t *tr = tmp.data + y * w;
        const uint8_t *mr = mask.data + mask_off + y * w;
        for (int64_t x = 0; x < w; x++) {
            int32_t a = dr[x], b = tr[x], m = mr[x];
            dr[x] = (uint16_t)av1_iclip((a * (64 - m) + b * m + 32) >> 6, 0, max_px);
        }
    }
}

// ============================================================================
// Cross-Packet Frame-MT Helpers (zero-malloc, atomic + SRWLock/CondVar)
// ============================================================================

void ktv_av1_fm_init_job(
    int64_t id, int64_t gen, int32_t frame_h,
    int32_t primary_ref_ctx, int64_t primary_ref_gen,
    ktv_i32_ro ref_slots, ktv_i32_ro ref_ctxs, ktv_i64_ro ref_gens,
    int32_t n_tiles, int32_t tile_cols, int32_t sbh, int32_t ctx_upd_tile,
    int32_t has_lf, int32_t has_cdef, int32_t has_lr);
void ktv_av1_fm_enqueue_tiles(int64_t id, int64_t gen, ktv_i32_ro tile_order, int32_t n_tiles);
int32_t ktv_av1_fm_pop_task(ktv_i32_rw out4);
void ktv_av1_fm_signal_quit(void);
void ktv_av1_fm_reset_queue(void);
int32_t ktv_av1_fm_wait_cdf(int64_t id, int64_t gen, ktv_u16_rw dst_cdf);
void ktv_av1_fm_mark_cdf_ready(int64_t id, int64_t gen);
void ktv_av1_fm_mark_err(int64_t id, int64_t gen);
void ktv_av1_fm_retire_job(int64_t job_ctx_id, int64_t job_gen);
void ktv_av1_fm_sbrow_done(
    int64_t id, int64_t gen, int32_t sby,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1);
void ktv_av1_fm_tile_done(
    int64_t id, int64_t gen,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1);
int32_t ktv_av1_fm_wait_job(int64_t id, int64_t gen);

static void av1_fm_lf_fix_v_rows(ktv_av1_mt_ctx *c, int32_t y0_4, int32_t y1_4) {
    if (!c->fm_has_lf || y0_4 >= y1_4) return;
    int32_t sb_shift = c->lf_sb_shift, ih4 = c->lf_ih4;
    for (int32_t tc = 1; tc < c->lf_tiling_cols; tc++) {
        int32_t col_bx4 = c->lf_col_start_sb[tc] << sb_shift;
        if (col_bx4 < 0 || col_bx4 >= c->lf_iw4) continue;
        int32_t sb128_x = col_bx4 >> 5;
        if (sb128_x >= c->sb128w) continue;
        int32_t bx4 = col_bx4 & 31, cbx4 = bx4 >> c->ss_hor;
        for (int32_t sby = y0_4 >> 5; sby <= ((y1_4 - 1) >> 5) && sby < c->sb128h; sby++) {
            int32_t p0 = av1_imax(0, y0_4 - sby * 32);
            int32_t p1 = av1_imin(av1_imin(32, ih4 - sby * 32), y1_4 - sby * 32);
            if (p0 >= p1) continue;
            uint16_t *fm = c->lf_masks_u16 + ((int64_t)sby * c->sb128w + sb128_x) * 672;
            int64_t off_y = c->align_h * (tc - 1) + (int64_t)sby * 32 + p0;
            av1_fix_tile_axis_y_c(fm, 0, bx4, p0, p1, c->tx_lpf_re_y, off_y, c->tx_lpf_re_y_len);
            if (c->lf_uv) {
                int32_t cp0 = p0 >> c->ss_ver, cp1 = (p1 + c->ss_ver) >> c->ss_ver;
                int64_t off_uv = (c->align_h >> c->ss_ver) * (tc - 1) + (((int64_t)sby * 32) >> c->ss_ver) + cp0;
                av1_fix_tile_axis_uv_c(fm + 384, 0, cbx4, cp0, cp1, 16 >> c->ss_ver, c->tx_lpf_re_uv, off_uv, c->tx_lpf_re_uv_len);
            }
        }
    }
}

static void av1_fm_lf_fix_h_rows(ktv_av1_mt_ctx *c, int32_t hy0_4, int32_t hy1_4) {
    if (!c->fm_has_lf || hy0_4 >= hy1_4) return;
    int32_t sb_shift = c->lf_sb_shift, iw4 = c->lf_iw4;
    for (int32_t tr = 1; tr < c->lf_tiling_rows; tr++) {
        int32_t row_by4 = c->lf_row_start_sb[tr] << sb_shift;
        if (row_by4 < hy0_4 || row_by4 >= hy1_4 || row_by4 >= c->lf_ih4) continue;
        int32_t sb128_y = row_by4 >> 5;
        if (sb128_y >= c->sb128h) continue;
        int32_t by4 = row_by4 & 31, cby4 = by4 >> c->ss_ver;
        for (int32_t sbx = 0; sbx < c->sb128w; sbx++) {
            int32_t w4 = av1_imin(32, iw4 - sbx * 32);
            uint16_t *fm = c->lf_masks_u16 + ((int64_t)sb128_y * c->sb128w + sbx) * 672;
            int64_t a_off = ((int64_t)(tr - 1) * c->sb128w + sbx) * 32;
            av1_fix_tile_axis_y_c(fm, 1, by4, 0, w4, c->actx_tx_y, a_off, c->actx_tx_y_len);
            if (c->lf_uv) {
                av1_fix_tile_axis_uv_c(fm + 384, 1, cby4, 0, (w4 + c->ss_hor) >> c->ss_hor, 16 >> c->ss_hor, c->actx_tx_uv, a_off, c->actx_tx_uv_len);
            }
        }
    }
}

static void av1_fm_lf_h_rows_c(const ktv_av1_mt_ctx *c, int32_t hy0_4, int32_t hy1_4) {
    int32_t sh = (c->bd > 8) ? (c->bd - 8) : 0;
    int32_t f_scale = 1 << sh, max_px = (1 << c->bd) - 1;
    ktv_bytes_rw y8 = {c->dst_y, c->y_slot_cap}, u8 = {c->dst_u, c->uv_slot_cap}, v8 = {c->dst_v, c->uv_slot_cap};
    ktv_u16_rw y16 = {c->dst_y16, c->y_slot_cap}, u16 = {c->dst_u16, c->uv_slot_cap}, v16 = {c->dst_v16, c->uv_slot_cap};
    int32_t uv_sh = 16 >> c->ss_hor;
    for (int32_t y4 = hy0_4; y4 < hy1_4; y4++) {
        if (y4 <= 0 || y4 >= c->lf_ih4) continue;
        int32_t sby = y4 >> 5, ly = y4 & 31;
        int32_t do_uv = c->lf_uv && ((y4 & c->ss_ver) == 0);
        int32_t cy = ly >> c->ss_ver;
        for (int32_t sbx = 0; sbx < c->sb128w; sbx++) {
            int32_t w4 = av1_imin(32, c->lf_iw4 - sbx * 32);
            const uint16_t *fy = c->lf_masks_u16 + ((int64_t)sby * c->sb128w + sbx) * 672;
            uint32_t wmask = av1_lf_span_mask_c(w4);
            uint32_t m0 = ((uint32_t)fy[av1_fy_idx_c(1, ly, 0, 0)] | ((uint32_t)fy[av1_fy_idx_c(1, ly, 0, 1)] << 16)) & wmask;
            uint32_t m1 = ((uint32_t)fy[av1_fy_idx_c(1, ly, 1, 0)] | ((uint32_t)fy[av1_fy_idx_c(1, ly, 1, 1)] << 16)) & wmask;
            uint32_t m2 = ((uint32_t)fy[av1_fy_idx_c(1, ly, 2, 0)] | ((uint32_t)fy[av1_fy_idx_c(1, ly, 2, 1)] << 16)) & wmask;
            if ((m0 | m1 | m2) != 0) {
                int64_t doff = (int64_t)(y4 * 4) * c->y_stride + (int64_t)sbx * 128;
                int64_t loff = ((int64_t)y4 * c->b4_stride + (int64_t)sbx * 32) * 4;
                av1_lf_sb_line_c(c, y8, y16, doff, 1, c->y_stride, m0, m1, m2, loff + 1, 1, c->b4_stride, 0, sh, f_scale, max_px);
            }
            if (do_uv) {
                const uint16_t *fuv = fy + 384;
                int32_t cw4 = (w4 + c->ss_hor) >> c->ss_hor;
                uint32_t umask = av1_lf_span_mask_c(cw4);
                uint32_t um0 = ((uint32_t)fuv[av1_fuv_idx_c(1, cy, 0, 0)] | ((uint32_t)fuv[av1_fuv_idx_c(1, cy, 0, 1)] << uv_sh)) & umask;
                uint32_t um1 = ((uint32_t)fuv[av1_fuv_idx_c(1, cy, 1, 0)] | ((uint32_t)fuv[av1_fuv_idx_c(1, cy, 1, 1)] << uv_sh)) & umask;
                if ((um0 | um1) != 0) {
                    int32_t cy4 = y4 >> c->ss_ver;
                    int64_t doff = (int64_t)(cy4 * 4) * c->uv_stride + (((int64_t)sbx * 32) >> c->ss_hor) * 4;
                    int64_t loff = ((int64_t)cy4 * c->b4_stride + (((int64_t)sbx * 32) >> c->ss_hor)) * 4;
                    av1_lf_sb_line_c(c, u8, u16, doff, 1, c->uv_stride, um0, um1, 0, loff + 2, 1, c->b4_stride, 1, sh, f_scale, max_px);
                    av1_lf_sb_line_c(c, v8, v16, doff, 1, c->uv_stride, um0, um1, 0, loff + 3, 1, c->b4_stride, 1, sh, f_scale, max_px);
                }
            }
        }
    }
}

static void av1_fm_copy_rows_dst_to_buf(const ktv_av1_mt_ctx *c, int32_t y0, int32_t y1, int32_t to_pre_lr) {
    if (y0 >= y1) return;
    int32_t nrows = y1 - y0;
    int32_t cy0 = y0 >> c->ss_ver, cy1 = (y1 + c->ss_ver) >> c->ss_ver;
    int32_t do_y = !to_pre_lr || ((c->lr_rp & 1) && c->lr_rest_type[0] != 0);
    int32_t do_u = c->has_chroma && cy1 > cy0 && (!to_pre_lr || ((c->lr_rp & 2) && c->lr_rest_type[1] != 0));
    int32_t do_v = c->has_chroma && cy1 > cy0 && (!to_pre_lr || ((c->lr_rp & 4) && c->lr_rest_type[2] != 0));
    if (c->bd > 8) {
        uint16_t *dy = to_pre_lr ? c->pre_lr_y16 : c->post_lf_y16;
        uint16_t *du = to_pre_lr ? c->pre_lr_u16 : c->post_lf_u16;
        uint16_t *dv = to_pre_lr ? c->pre_lr_v16 : c->post_lf_v16;
        int64_t dyl = to_pre_lr ? c->pre_lr_y16_len : c->post_lf_y16_len;
        int64_t dul = to_pre_lr ? c->pre_lr_u16_len : c->post_lf_u16_len;
        int64_t dvl = to_pre_lr ? c->pre_lr_v16_len : c->post_lf_v16_len;
        int64_t oy = (int64_t)y0 * c->y_stride, cnty = (int64_t)nrows * c->y_stride;
        if (do_y && dy && c->dst_y16 && oy + cnty <= dyl && oy + cnty <= c->y_slot_cap) {
            memcpy(dy + oy, c->dst_y16 + oy, (size_t)cnty * sizeof(uint16_t));
        }
        if (do_u || do_v) {
            int64_t ou = (int64_t)cy0 * c->uv_stride, cntu = (int64_t)(cy1 - cy0) * c->uv_stride;
            if (do_u && du && c->dst_u16 && ou + cntu <= dul && ou + cntu <= c->uv_slot_cap) memcpy(du + ou, c->dst_u16 + ou, (size_t)cntu * sizeof(uint16_t));
            if (do_v && dv && c->dst_v16 && ou + cntu <= dvl && ou + cntu <= c->uv_slot_cap) memcpy(dv + ou, c->dst_v16 + ou, (size_t)cntu * sizeof(uint16_t));
        }
    } else {
        uint8_t *dy = to_pre_lr ? c->pre_lr_y : c->post_lf_y;
        uint8_t *du = to_pre_lr ? c->pre_lr_u : c->post_lf_u;
        uint8_t *dv = to_pre_lr ? c->pre_lr_v : c->post_lf_v;
        int64_t dyl = to_pre_lr ? c->pre_lr_y_len : c->post_lf_y_len;
        int64_t dul = to_pre_lr ? c->pre_lr_u_len : c->post_lf_u_len;
        int64_t dvl = to_pre_lr ? c->pre_lr_v_len : c->post_lf_v_len;
        int64_t oy = (int64_t)y0 * c->y_stride, cnty = (int64_t)nrows * c->y_stride;
        if (do_y && dy && c->dst_y && oy + cnty <= dyl && oy + cnty <= c->y_slot_cap) {
            memcpy(dy + oy, c->dst_y + oy, (size_t)cnty);
        }
        if (do_u || do_v) {
            int64_t ou = (int64_t)cy0 * c->uv_stride, cntu = (int64_t)(cy1 - cy0) * c->uv_stride;
            if (do_u && du && c->dst_u && ou + cntu <= dul && ou + cntu <= c->uv_slot_cap) memcpy(du + ou, c->dst_u + ou, (size_t)cntu);
            if (do_v && dv && c->dst_v && ou + cntu <= dvl && ou + cntu <= c->uv_slot_cap) memcpy(dv + ou, c->dst_v + ou, (size_t)cntu);
        }
    }
}

static void av1_fm_copy_one_row_dst_to_post(const ktv_av1_mt_ctx *c, int32_t pl, int32_t r) {
    int32_t ssv = (pl != 0) ? c->ss_ver : 0;
    int32_t ph = (c->cdef_ph + ssv) >> ssv;
    if (r < 0 || r >= ph) return;
    int64_t st = (pl == 0) ? c->y_stride : c->uv_stride;
    int64_t cap = (pl == 0) ? c->y_slot_cap : c->uv_slot_cap;
    int64_t off = (int64_t)r * st;
    if (off + st > cap) return;
    if (c->bd > 8) {
        uint16_t *dst = (pl == 0) ? c->post_lf_y16 : ((pl == 1) ? c->post_lf_u16 : c->post_lf_v16);
        const uint16_t *src = (pl == 0) ? c->dst_y16 : ((pl == 1) ? c->dst_u16 : c->dst_v16);
        int64_t dlen = (pl == 0) ? c->post_lf_y16_len : ((pl == 1) ? c->post_lf_u16_len : c->post_lf_v16_len);
        if (dst && src && off + st <= dlen) memcpy(dst + off, src + off, (size_t)st * sizeof(uint16_t));
    } else {
        uint8_t *dst = (pl == 0) ? c->post_lf_y : ((pl == 1) ? c->post_lf_u : c->post_lf_v);
        const uint8_t *src = (pl == 0) ? c->dst_y : ((pl == 1) ? c->dst_u : c->dst_v);
        int64_t dlen = (pl == 0) ? c->post_lf_y_len : ((pl == 1) ? c->post_lf_u_len : c->post_lf_v_len);
        if (dst && src && off + st <= dlen) memcpy(dst + off, src + off, (size_t)st);
    }
}

static void av1_fm_save_lr_post_rows(const ktv_av1_mt_ctx *c, int32_t y0, int32_t y1) {
    if (!c->fm_has_lr || !c->lr_ready || y0 >= y1) return;
    int32_t sb_shift = c->sb128 ? 7 : 6;
    int32_t lr_y = (c->lr_rp & 1) && c->lr_rest_type[0] != 0;
    int32_t lr_u = c->has_chroma && (c->lr_rp & 2) && c->lr_rest_type[1] != 0;
    int32_t lr_v = c->has_chroma && (c->lr_rp & 4) && c->lr_rest_type[2] != 0;
    if (!lr_y && !lr_u && !lr_v) return;
    for (int32_t sby = 0; sby + 1 < c->lr_sr_sbh; sby++) {
        int32_t sy = ((sby + 1) << sb_shift) - 8;
        if (lr_y) {
            for (int32_t r = sy - 2; r < sy + 2; r++) {
                if (r >= y0 && r < y1) av1_fm_copy_one_row_dst_to_post(c, 0, r);
            }
        }
        if (lr_u || lr_v) {
            int32_t csy = sy >> c->ss_ver;
            int32_t cy0 = y0 >> c->ss_ver, cy1 = (y1 + c->ss_ver) >> c->ss_ver;
            for (int32_t r = csy - 2; r < csy + 2; r++) {
                if (r >= cy0 && r < cy1) {
                    if (lr_u) av1_fm_copy_one_row_dst_to_post(c, 1, r);
                    if (lr_v) av1_fm_copy_one_row_dst_to_post(c, 2, r);
                }
            }
        }
    }
}

static void av1_fm_save_cdef_border_rows(const ktv_av1_mt_ctx *c, int32_t y1, int32_t all_done) {
    if (!all_done && y1 >= 2) {
        av1_fm_copy_one_row_dst_to_post(c, 0, y1 - 2);
        av1_fm_copy_one_row_dst_to_post(c, 0, y1 - 1);
        if (c->has_chroma) {
            int32_t uy1 = y1 >> c->ss_ver;
            if (uy1 >= 2) {
                av1_fm_copy_one_row_dst_to_post(c, 1, uy1 - 2);
                av1_fm_copy_one_row_dst_to_post(c, 1, uy1 - 1);
                av1_fm_copy_one_row_dst_to_post(c, 2, uy1 - 2);
                av1_fm_copy_one_row_dst_to_post(c, 2, uy1 - 1);
            }
        }
    }
}

static void av1_fm_run_lr_sby(
    const ktv_av1_mt_ctx *c, int32_t sby, int32_t use_ip,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1) {
    int32_t sb_shift = c->sb128 ? 7 : 6;
    int64_t sb_cnt = (int64_t)c->sr_sb128w * c->sr_sb128h;
    uint8_t left3_8[192];
    uint16_t left3_16[192];
    for (int32_t plane = 0; plane < 3; plane++) {
        if ((c->lr_rp & (1 << plane)) == 0 || c->lr_rest_type[plane] == 0) continue;
        if (plane != 0 && !c->has_chroma) continue;
        int32_t ssh = (plane != 0) ? c->ss_hor : 0, ssv = (plane != 0) ? c->ss_ver : 0;
        int32_t pw = (c->lr_w1 + ssh) >> ssh, ph = (c->lr_h + ssv) >> ssv;
        int64_t stride = (plane == 0) ? c->y_stride : c->uv_stride;
        int32_t unit_log2 = c->lr_ulog2[plane != 0 ? 1 : 0];
        int32_t unit_size = 1 << unit_log2, max_unit = unit_size + (unit_size >> 1);
        int32_t off_y = (sby > 0 ? 8 : 0) >> ssv;
        int32_t not_last = (sby + 1 < c->lr_sr_sbh) ? 1 : 0;
        int32_t next_y = ((sby + 1) << sb_shift) >> ssv;
        int32_t row_h = av1_imin(next_y - not_last * (8 >> ssv), ph);
        int32_t y_stripe = ((sby << sb_shift) >> ssv) - off_y;
        int32_t row_y = y_stripe + (y_stripe != 0 ? (8 >> ssv) : 0);
        int32_t ay = row_y & ~(unit_size - 1);
        if (ay != 0 && ay + (unit_size >> 1) > ph) ay -= unit_size;
        ay <<= ssv;
        int64_t sb_base = (int64_t)(ay >> 7) * c->sr_sb128w;
        int32_t u_row = ((ay >> 6) & 1) << 1;
        int32_t sh_hor = 7 - ssh, sh_col = 6 - ssh;
        int64_t cap = (plane == 0) ? c->y_slot_cap : c->uv_slot_cap;
        int64_t so = c->lr_dst_slot * cap;
        ktv_bytes_rw dst8 = {NULL, 0}; ktv_bytes_ro pre8 = {NULL, 0}, post8 = {NULL, 0};
        ktv_u16_rw dst16 = {NULL, 0}; ktv_u16_ro pre16 = {NULL, 0}, post16 = {NULL, 0};
        if (c->bd > 8) {
            if (plane == 0) {
                dst16 = (ktv_u16_rw){c->pool_y16 + so, cap};
                pre16 = use_ip ? (ktv_u16_ro){dst16.data, cap} : (ktv_u16_ro){c->pre_lr_y16, c->pre_lr_y16_len};
                post16 = (!use_ip && c->lr_same_post_lf) ? pre16 : (ktv_u16_ro){c->post_lf_y16, c->post_lf_y16_len};
            } else if (plane == 1) {
                dst16 = (ktv_u16_rw){c->pool_u16 + so, cap};
                pre16 = use_ip ? (ktv_u16_ro){dst16.data, cap} : (ktv_u16_ro){c->pre_lr_u16, c->pre_lr_u16_len};
                post16 = (!use_ip && c->lr_same_post_lf) ? pre16 : (ktv_u16_ro){c->post_lf_u16, c->post_lf_u16_len};
            } else {
                dst16 = (ktv_u16_rw){c->pool_v16 + so, cap};
                pre16 = use_ip ? (ktv_u16_ro){dst16.data, cap} : (ktv_u16_ro){c->pre_lr_v16, c->pre_lr_v16_len};
                post16 = (!use_ip && c->lr_same_post_lf) ? pre16 : (ktv_u16_ro){c->post_lf_v16, c->post_lf_v16_len};
            }
        } else {
            if (plane == 0) {
                dst8 = (ktv_bytes_rw){c->pool_y + so, cap};
                pre8 = use_ip ? (ktv_bytes_ro){dst8.data, cap} : (ktv_bytes_ro){c->pre_lr_y, c->pre_lr_y_len};
                post8 = (!use_ip && c->lr_same_post_lf) ? pre8 : (ktv_bytes_ro){c->post_lf_y, c->post_lf_y_len};
            } else if (plane == 1) {
                dst8 = (ktv_bytes_rw){c->pool_u + so, cap};
                pre8 = use_ip ? (ktv_bytes_ro){dst8.data, cap} : (ktv_bytes_ro){c->pre_lr_u, c->pre_lr_u_len};
                post8 = (!use_ip && c->lr_same_post_lf) ? pre8 : (ktv_bytes_ro){c->post_lf_u, c->post_lf_u_len};
            } else {
                dst8 = (ktv_bytes_rw){c->pool_v + so, cap};
                pre8 = use_ip ? (ktv_bytes_ro){dst8.data, cap} : (ktv_bytes_ro){c->pre_lr_v, c->pre_lr_v_len};
                post8 = (!use_ip && c->lr_same_post_lf) ? pre8 : (ktv_bytes_ro){c->post_lf_v, c->post_lf_v_len};
            }
        }
        int32_t have_left3 = 0;
        int32_t x = 0;
        while (x + max_unit <= pw) {
            int64_t sb_idx = sb_base + (x >> sh_hor);
            if (sb_idx >= 0 && sb_idx < sb_cnt) {
                int32_t u_idx = u_row + ((x >> sh_col) & 1);
                (void)av1_lr_mt_run_unit_ip(c, plane, sb_idx, u_idx, x, y_stripe, unit_size, row_h, pw, ph, ssv,
                    dst8, pre8, post8, dst16, pre16, post16, stride, tmp, tmp16, hor, sumsq, sum, d0, d1,
                    use_ip, &have_left3, left3_8, left3_16);
            } else {
                have_left3 = 0;
            }
            x += unit_size;
        }
        if (x < pw) {
            int64_t sb_idx = sb_base + (x >> sh_hor);
            if (sb_idx >= 0 && sb_idx < sb_cnt) {
                int32_t u_idx = u_row + ((x >> sh_col) & 1);
                (void)av1_lr_mt_run_unit_ip(c, plane, sb_idx, u_idx, x, y_stripe, pw - x, row_h, pw, ph, ssv,
                    dst8, pre8, post8, dst16, pre16, post16, stride, tmp, tmp16, hor, sumsq, sum, d0, d1,
                    use_ip, &have_left3, left3_8, left3_16);
            }
        }
    }
}

static void av1_fm_try_pf_advance(
    ktv_av1_mt_ctx *c, int32_t force_final,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1) {
    if (force_final) __atomic_store_n(&c->fm_pf_force, 1, __ATOMIC_SEQ_CST);
    if (__atomic_exchange_n(&c->fm_pf_busy, 1, __ATOMIC_SEQ_CST) != 0) return;
    for (;;) {
        int32_t avail = -1;
        while (avail + 1 < c->fm_sbh && avail + 1 < 64 &&
               __atomic_load_n(&c->fm_sby_cols_done[avail + 1], __ATOMIC_ACQUIRE) >= c->fm_tile_cols) {
            avail++;
        }
        if (__atomic_load_n(&c->fm_pf_done, __ATOMIC_ACQUIRE) ||
            __atomic_load_n(&c->fm_err, __ATOMIC_ACQUIRE)) {
            if (__atomic_load_n(&c->fm_err, __ATOMIC_ACQUIRE) &&
                !__atomic_load_n(&c->fm_pf_done, __ATOMIC_RELAXED)) {
                __atomic_store_n(&c->fm_pf_done, 1, __ATOMIC_SEQ_CST);
                av1_fm_wake_ctx(c);
            }
            __atomic_store_n(&c->fm_pf_busy, 0, __ATOMIC_SEQ_CST);
            return;
        }
        int32_t forced = __atomic_load_n(&c->fm_pf_force, __ATOMIC_ACQUIRE);
        int32_t all_done = forced ? 1 : 0;
        if (!all_done && avail < 0) {
            __atomic_store_n(&c->fm_pf_busy, 0, __ATOMIC_SEQ_CST);
            if (!__atomic_load_n(&c->fm_pf_done, __ATOMIC_ACQUIRE) &&
                __atomic_load_n(&c->fm_pf_force, __ATOMIC_SEQ_CST)) {
                if (__atomic_exchange_n(&c->fm_pf_busy, 1, __ATOMIC_SEQ_CST) == 0) continue;
            }
            return;
        }
        int32_t ph = c->fm_frame_h;
        int32_t sb_px = c->sb128 ? 128 : 64;
        int32_t ih4 = c->fm_has_lf ? c->lf_ih4 : (c->fm_has_cdef ? c->cdef_ih4 : ((ph + 3) >> 2));
        int32_t dec_end_4 = all_done ? ih4 : av1_imin(ih4, ((avail + 1) * sb_px) >> 2);
        int32_t snap_max_y = c->fm_has_cdef ? c->cdef_ph : ph;

        if (c->fm_has_lf && c->lf_ready) {
            if (dec_end_4 > c->fm_lf_v_y4) {
                av1_fm_lf_fix_v_rows(c, c->fm_lf_v_y4, dec_end_4);
                for (int32_t sby128 = c->fm_lf_v_y4 >> 5; sby128 <= ((dec_end_4 - 1) >> 5) && sby128 < c->sb128h; sby128++) {
                    int32_t p0 = av1_imax(0, c->fm_lf_v_y4 - sby128 * 32);
                    int32_t p1 = av1_imin(32, dec_end_4 - sby128 * 32);
                    if (p0 < p1) {
                        for (int32_t sbx = 0; sbx < c->sb128w; sbx++) av1_lf_filter_sb_v_slice_c(c, sbx, sby128, p0, p1);
                    }
                }
                c->fm_lf_v_y4 = dec_end_4;
            }
            int32_t hy_end_4 = all_done ? ih4 : av1_imax(0, dec_end_4 - 2);
            if (hy_end_4 > c->fm_lf_h_y4) {
                av1_fm_lf_fix_h_rows(c, c->fm_lf_h_y4, hy_end_4);
                av1_fm_lf_h_rows_c(c, c->fm_lf_h_y4, hy_end_4);
                c->fm_lf_h_y4 = hy_end_4;
            }
        } else {
            c->fm_lf_v_y4 = dec_end_4;
            c->fm_lf_h_y4 = all_done ? ih4 : av1_imax(0, dec_end_4 - 2);
        }

        int32_t safe_post_y = all_done ? snap_max_y : av1_imax(0, (c->fm_lf_h_y4 - 2) * 4);
        if (safe_post_y > snap_max_y) safe_post_y = snap_max_y;
        int32_t can_ip_cdef = (c->fm_has_cdef && c->cdef_ready &&
            c->y_stride <= KTV_AV1_CDEF_IP_MAX_YS &&
            (!c->has_chroma || (c->ss_ver == 1 && c->uv_stride <= KTV_AV1_CDEF_IP_MAX_UVS))) ? 1 : 0;
        if (safe_post_y > c->fm_snap_post_y) {
            if (can_ip_cdef) {
                av1_fm_save_lr_post_rows(c, c->fm_snap_post_y, safe_post_y);
            } else if (c->fm_has_cdef && c->cdef_ready) {
                av1_fm_copy_rows_dst_to_buf(c, c->fm_snap_post_y, safe_post_y, 0);
            }
            c->fm_snap_post_y = safe_post_y;
        }

        int32_t cdef_done_px = av1_imin(ph, safe_post_y);
        // Invariant(av1_fm_try_pf_advance): LF and post-LF snapshots advance per completed SB row, while CDEF and LR execute once at all_done after every tile commits lf_cdef_u8, noskip_mask, and lr_units_u8.
        // Cost: deferring CDEF and LR until all_done delays cross-frame row availability until frame postfilter completes instead of overlapping CDEF/LR with trailing tile rows.
        if (all_done && c->fm_has_cdef && c->cdef_ready) {
            int32_t cdef_end_4 = c->cdef_ih4;
            if (cdef_end_4 > c->fm_cdef_y4) {
                if (can_ip_cdef) {
                    av1_fm_save_cdef_border_rows(c, av1_imin(c->cdef_ph, cdef_end_4 * 4), all_done);
                    if (c->bd > 8) {
                        av1_cdef_run_inplace_u16_band(c->dst_y16, c->dst_u16, c->dst_v16,
                            c->post_lf_y16, c->post_lf_u16, c->post_lf_v16,
                            c->y_stride, c->uv_stride, c->cdef_pw, c->cdef_ph, c->cdef_iw4, c->cdef_ih4,
                            c->fm_cdef_y4, cdef_end_4, c->ss_hor, c->ss_ver, c->has_chroma, c->cdef_damping,
                            c->cdef_y_str, c->cdef_uv_str, c->lf_cdef_u8, c->lf_masks_u16 + 640, 672, c->sb128w, c->bd);
                    } else {
                        av1_cdef_run_inplace_u8_band(c->dst_y, c->dst_u, c->dst_v,
                            c->post_lf_y, c->post_lf_u, c->post_lf_v,
                            c->y_stride, c->uv_stride, c->cdef_pw, c->cdef_ph, c->cdef_iw4, c->cdef_ih4,
                            c->fm_cdef_y4, cdef_end_4, c->ss_hor, c->ss_ver, c->has_chroma, c->cdef_damping,
                            c->cdef_y_str, c->cdef_uv_str, c->lf_cdef_u8, c->lf_masks_u16 + 640, 672, c->sb128w);
                    }
                } else {
                    ktv_bytes_rw dy8 = {c->dst_y, c->y_slot_cap}, du8 = {c->dst_u, c->uv_slot_cap}, dv8 = {c->dst_v, c->uv_slot_cap};
                    ktv_bytes_ro py8 = {c->post_lf_y, c->post_lf_y_len}, pu8 = {c->post_lf_u, c->post_lf_u_len}, pv8 = {c->post_lf_v, c->post_lf_v_len};
                    ktv_u16_rw dy16 = {c->dst_y16, c->y_slot_cap}, du16 = {c->dst_u16, c->uv_slot_cap}, dv16 = {c->dst_v16, c->uv_slot_cap};
                    ktv_u16_ro py16 = {c->post_lf_y16, c->post_lf_y16_len}, pu16 = {c->post_lf_u16, c->post_lf_u16_len}, pv16 = {c->post_lf_v16, c->post_lf_v16_len};
                    int32_t by0 = c->fm_cdef_y4;
                    while (by0 < cdef_end_4) {
                        int32_t sby128 = by0 >> 5;
                        int32_t by1 = av1_imin(cdef_end_4, (sby128 + 1) * 32);
                        av1_cdef_run_by_range(sby128, by0, by1, c->bd, c->sb128w, c->cdef_iw4, c->cdef_ih4,
                            c->cdef_pw, c->cdef_ph, c->ss_hor, c->ss_ver, c->has_chroma,
                            c->cdef_damping, c->cdef_y_str, c->cdef_uv_str,
                            c->lf_cdef_u8, c->lf_masks_u16 + 640, 672,
                            c->y_stride, c->uv_stride, dy8, du8, dv8, py8, pu8, pv8,
                            dy16, du16, dv16, py16, pu16, pv16);
                        by0 = by1;
                    }
                }
                c->fm_cdef_y4 = cdef_end_4;
            }
            cdef_done_px = all_done ? ph : av1_imin(ph, c->fm_cdef_y4 * 4);
        }

        int32_t new_done_y = all_done ? ph : 0;
        if (all_done && c->fm_has_lr && c->lr_ready) {
            int32_t ip_lr = (!c->sb128 && can_ip_cdef && c->fm_has_cdef && c->cdef_ready && !c->lr_same_post_lf) ? 1 : 0;
            if (!ip_lr && cdef_done_px > c->fm_snap_lr_y) {
                av1_fm_copy_rows_dst_to_buf(c, c->fm_snap_lr_y, cdef_done_px, 1);
                c->fm_snap_lr_y = cdef_done_px;
            }
            int32_t sb_shift = c->sb128 ? 7 : 6;
            while (c->fm_lr_sby_done < c->lr_sr_sbh) {
                int32_t lsby = c->fm_lr_sby_done;
                int32_t not_last = (lsby + 1 < c->lr_sr_sbh) ? 1 : 0;
                int32_t row_h = av1_imin(((lsby + 1) << sb_shift) - not_last * 8, ph);
                if (!all_done && (row_h > cdef_done_px || row_h + 2 > safe_post_y)) break;
                av1_fm_run_lr_sby(c, lsby, ip_lr, tmp, tmp16, hor, sumsq, sum, d0, d1);
                c->fm_lr_prev_row_h = row_h;
                c->fm_lr_sby_done++;
            }
            new_done_y = all_done ? ph : c->fm_lr_prev_row_h;
        } else if (all_done) {
            new_done_y = ph;
        }

        int32_t prev_y = __atomic_load_n(&c->fm_done_y, __ATOMIC_RELAXED);
        int32_t woke = 0;
        if (new_done_y > prev_y) {
            __atomic_store_n(&c->fm_done_y, new_done_y, __ATOMIC_SEQ_CST);
            woke = 1;
        }
        if (all_done && !__atomic_load_n(&c->fm_pf_done, __ATOMIC_RELAXED)) {
            __atomic_store_n(&c->fm_pf_done, 1, __ATOMIC_SEQ_CST);
            woke = 1;
        }
        if (woke) av1_fm_wake_ctx(c);
        __atomic_store_n(&c->fm_pf_busy, 0, __ATOMIC_SEQ_CST);
        if (all_done || __atomic_load_n(&c->fm_pf_done, __ATOMIC_ACQUIRE)) return;
        int32_t next_avail = -1;
        while (next_avail + 1 < c->fm_sbh && next_avail + 1 < 64 &&
               __atomic_load_n(&c->fm_sby_cols_done[next_avail + 1], __ATOMIC_ACQUIRE) >= c->fm_tile_cols) {
            next_avail++;
        }
        if (next_avail <= avail && !__atomic_load_n(&c->fm_pf_force, __ATOMIC_SEQ_CST)) return;
        if (__atomic_exchange_n(&c->fm_pf_busy, 1, __ATOMIC_SEQ_CST) != 0) return;
    }
}

void ktv_av1_fm_init_job(
    int64_t id, int64_t gen, int32_t frame_h,
    int32_t primary_ref_ctx, int64_t primary_ref_gen,
    ktv_i32_ro ref_slots, ktv_i32_ro ref_ctxs, ktv_i64_ro ref_gens,
    int32_t n_tiles, int32_t tile_cols, int32_t sbh, int32_t ctx_upd_tile,
    int32_t has_lf, int32_t has_cdef, int32_t has_lr) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || frame_h <= 0 || n_tiles <= 0 || tile_cols <= 0 || sbh <= 0 || sbh > 64) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (!__atomic_load_n(&c->in_use, __ATOMIC_ACQUIRE)) return;
    c->fm_active = 1;
    c->fm_frame_h = frame_h;
    c->fm_primary_ctx = primary_ref_ctx;
    c->fm_primary_gen = primary_ref_gen;
    int32_t pmask = 0;
    for (int k = 0; k < 7; k++) {
        c->fm_ref_slot[k] = (ref_slots.data && ref_slots.len > k) ? ref_slots.data[k] : -1;
        c->fm_ref_ctx[k] = (ref_ctxs.data && ref_ctxs.len > k) ? ref_ctxs.data[k] : -1;
        c->fm_ref_gen[k] = (ref_gens.data && ref_gens.len > k) ? ref_gens.data[k] : 0;
        if (c->fm_ref_ctx[k] >= 0) pmask |= (1 << k);
    }
    __atomic_store_n(&c->fm_ref_pending_mask, pmask, __ATOMIC_RELEASE);
    c->fm_tiles_rem = n_tiles;
    c->fm_tile_cols = tile_cols;
    c->fm_sbh = sbh;
    c->fm_ctx_upd_tile = ctx_upd_tile;
    c->fm_cdf_ready = 0;
    c->fm_done_y = 0;
    c->fm_pf_done = 0;
    c->fm_err = 0;
    c->fm_pf_busy = 0;
    c->fm_pf_force = 0;
    c->fm_has_lf = has_lf;
    c->fm_has_cdef = has_cdef;
    c->fm_has_lr = has_lr;
    c->fm_lf_v_y4 = 0;
    c->fm_lf_h_y4 = 0;
    c->fm_snap_post_y = 0;
    c->fm_cdef_y4 = 0;
    c->fm_snap_lr_y = 0;
    c->fm_lr_sby_done = 0;
    c->fm_lr_prev_row_h = 0;
    for (int i = 0; i < 64; i++) __atomic_store_n(&c->fm_sby_cols_done[i], 0, __ATOMIC_RELAXED);
    __atomic_store_n(&c->fm_gen, gen, __ATOMIC_RELEASE);
}

void ktv_av1_fm_enqueue_tiles(int64_t id, int64_t gen, ktv_i32_ro tile_order, int32_t n_tiles) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !tile_order.data || n_tiles <= 0 || tile_order.len < n_tiles) return;
#if defined(_WIN32)
    AcquireSRWLockExclusive(&g_fm_lock);
    int32_t fseq = ++g_fm_q_seq_ctr;
    g_av1_mt_ctxs[id].fm_seq = fseq;
    for (int32_t t = 0; t < n_tiles; t++) {
        while (g_fm_q_count >= KTV_AV1_FM_Q_CAP && !g_fm_q_quit) {
            SleepConditionVariableSRW(&g_fm_cv, &g_fm_lock, INFINITE, 0);
        }
        if (g_fm_q_quit) break;
        for (int32_t slot = 0; slot < KTV_AV1_FM_Q_CAP; slot++) {
            if (!g_fm_q[slot].valid) {
                g_fm_q[slot].valid = 1;
                g_fm_q[slot].ctx_id = (int32_t)id;
                g_fm_q[slot].gen = gen;
                g_fm_q[slot].fm_seq = fseq;
                g_fm_q[slot].tidx = tile_order.data[t];
                g_fm_q_count++;
                break;
            }
        }
    }
    WakeAllConditionVariable(&g_fm_cv);
    ReleaseSRWLockExclusive(&g_fm_lock);
#else
    (void)gen;
#endif
}

int32_t ktv_av1_fm_pop_task(ktv_i32_rw out4) {
    if (!out4.data || out4.len < 4) return 0;
#if defined(_WIN32)
    AcquireSRWLockExclusive(&g_fm_lock);
    for (;;) {
        if (g_fm_q_count > 0) {
            int32_t best = -1;
            int32_t best_seq = 0x7fffffff;
            for (int32_t i = 0; i < KTV_AV1_FM_Q_CAP; i++) {
                if (g_fm_q[i].valid && g_fm_q[i].fm_seq < best_seq) {
                    best_seq = g_fm_q[i].fm_seq;
                    best = i;
                }
            }
            if (best >= 0) {
                uint64_t ug = (uint64_t)g_fm_q[best].gen;
                out4.data[0] = g_fm_q[best].ctx_id;
                out4.data[1] = (int32_t)(ug & 0xffffffffu);
                out4.data[2] = (int32_t)(ug >> 32);
                out4.data[3] = g_fm_q[best].tidx;
                g_fm_q[best].valid = 0;
                g_fm_q_count--;
                WakeAllConditionVariable(&g_fm_cv);
                ReleaseSRWLockExclusive(&g_fm_lock);
                return 1;
            }
        }
        if (g_fm_q_quit) {
            ReleaseSRWLockExclusive(&g_fm_lock);
            return 0;
        }
        SleepConditionVariableSRW(&g_fm_cv, &g_fm_lock, INFINITE, 0);
    }
#else
    return 0;
#endif
}

void ktv_av1_fm_signal_quit(void) {
#if defined(_WIN32)
    AcquireSRWLockExclusive(&g_fm_lock);
    g_fm_q_quit = 1;
    WakeAllConditionVariable(&g_fm_cv);
    ReleaseSRWLockExclusive(&g_fm_lock);
#endif
}

void ktv_av1_fm_reset_queue(void) {
#if defined(_WIN32)
    AcquireSRWLockExclusive(&g_fm_lock);
    memset(g_fm_q, 0, sizeof(g_fm_q));
    g_fm_q_count = 0;
    g_fm_q_quit = 0;
    g_fm_q_seq_ctr = 0;
    ReleaseSRWLockExclusive(&g_fm_lock);
#endif
}

int32_t ktv_av1_fm_wait_cdf(int64_t id, int64_t gen, ktv_u16_rw dst_cdf) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !dst_cdf.data) return 0;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
#if defined(_WIN32)
    AcquireSRWLockExclusive(&g_fm_lock);
    int32_t pctx = c->fm_primary_ctx;
    int64_t pgen = c->fm_primary_gen;
    if (pctx >= 0 && pctx < KTV_AV1_MT_MAX_CTX) {
        ktv_av1_mt_ctx *p = &g_av1_mt_ctxs[pctx];
        __atomic_fetch_add(&p->fm_waiters, 1, __ATOMIC_SEQ_CST);
        while (__atomic_load_n(&p->fm_gen, __ATOMIC_SEQ_CST) == pgen &&
               !__atomic_load_n(&p->fm_cdf_ready, __ATOMIC_SEQ_CST) &&
               !__atomic_load_n(&p->fm_err, __ATOMIC_SEQ_CST) &&
               c->fm_primary_ctx == pctx && c->fm_primary_gen == pgen) {
            SleepConditionVariableSRW(&p->fm_cv, &g_fm_lock, INFINITE, 0);
        }
        __atomic_fetch_sub(&p->fm_waiters, 1, __ATOMIC_RELAXED);
        if (c->fm_primary_ctx == pctx && c->fm_primary_gen == pgen &&
            __atomic_load_n(&p->fm_gen, __ATOMIC_ACQUIRE) == pgen) {
            if (__atomic_load_n(&p->fm_err, __ATOMIC_ACQUIRE)) {
                ReleaseSRWLockExclusive(&g_fm_lock);
                return 0;
            }
            if (p->out_cdf_u16 && p->out_cdf_u16_len > 0 && p->out_cdf_u16_len <= dst_cdf.len) {
                memcpy(dst_cdf.data, p->out_cdf_u16, (size_t)p->out_cdf_u16_len * sizeof(uint16_t));
                ReleaseSRWLockExclusive(&g_fm_lock);
                return 1;
            }
        }
    }
    int32_t ok_in = 0;
    if (c->in_cdf_u16 && c->in_cdf_u16_len > 0 && c->in_cdf_u16_len <= dst_cdf.len) {
        memcpy(dst_cdf.data, c->in_cdf_u16, (size_t)c->in_cdf_u16_len * sizeof(uint16_t));
        ok_in = 1;
    }
    ReleaseSRWLockExclusive(&g_fm_lock);
    (void)gen;
    return ok_in;
#else
    (void)gen;
    if (c->in_cdf_u16 && c->in_cdf_u16_len > 0 && c->in_cdf_u16_len <= dst_cdf.len) {
        memcpy(dst_cdf.data, c->in_cdf_u16, (size_t)c->in_cdf_u16_len * sizeof(uint16_t));
        return 1;
    }
    return 0;
#endif
}

void ktv_av1_fm_retire_job(int64_t job_ctx_id, int64_t job_gen) {
    if (job_ctx_id < 0 || job_ctx_id >= KTV_AV1_MT_MAX_CTX) return;
#if defined(_WIN32)
    AcquireSRWLockExclusive(&g_fm_lock);
    ktv_av1_mt_ctx *j = &g_av1_mt_ctxs[job_ctx_id];
    for (int i = 0; i < KTV_AV1_MT_MAX_CTX; i++) {
        if (i == job_ctx_id || !g_av1_mt_ctxs[i].in_use || !g_av1_mt_ctxs[i].fm_active) continue;
        ktv_av1_mt_ctx *k = &g_av1_mt_ctxs[i];
        if (k->fm_primary_ctx == (int32_t)job_ctx_id && k->fm_primary_gen == job_gen) {
            if (j->out_cdf_u16 && k->in_cdf_u16 && j->out_cdf_u16_len > 0 &&
                j->out_cdf_u16_len <= k->in_cdf_u16_len) {
                memcpy((void *)k->in_cdf_u16, j->out_cdf_u16, (size_t)j->out_cdf_u16_len * sizeof(uint16_t));
            }
            k->fm_primary_ctx = -1;
        }
        int32_t rem_mask = 0;
        for (int r = 0; r < 7; r++) {
            if (k->fm_ref_ctx[r] == (int32_t)job_ctx_id && k->fm_ref_gen[r] == job_gen) {
                __atomic_store_n(&k->fm_ref_ctx[r], -1, __ATOMIC_RELEASE);
            } else if (k->fm_ref_ctx[r] >= 0) {
                rem_mask |= (1 << r);
            }
        }
        __atomic_store_n(&k->fm_ref_pending_mask, rem_mask, __ATOMIC_RELEASE);
    }
    j->fm_active = 0;
    __atomic_store_n(&j->fm_gen, 0, __ATOMIC_SEQ_CST);
    WakeAllConditionVariable(&j->fm_cv);
    WakeAllConditionVariable(&g_fm_cv);
    ReleaseSRWLockExclusive(&g_fm_lock);
#else
    (void)job_gen;
#endif
}

void ktv_av1_fm_mark_cdf_ready(int64_t id, int64_t gen) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (__atomic_load_n(&c->fm_gen, __ATOMIC_ACQUIRE) != gen) return;
    __atomic_store_n(&c->fm_cdf_ready, 1, __ATOMIC_SEQ_CST);
    av1_fm_wake_ctx(c);
}

void ktv_av1_fm_mark_err(int64_t id, int64_t gen) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (__atomic_load_n(&c->fm_gen, __ATOMIC_ACQUIRE) != gen) return;
    __atomic_store_n(&c->fm_err, 1, __ATOMIC_SEQ_CST);
    __atomic_store_n(&c->tile_err, 1, __ATOMIC_SEQ_CST);
    av1_fm_wake_ctx(c);
}

void ktv_av1_fm_sbrow_done(
    int64_t id, int64_t gen, int32_t sby,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || sby < 0 || sby >= 64) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (__atomic_load_n(&c->fm_gen, __ATOMIC_ACQUIRE) != gen) return;
    int32_t prev = __atomic_fetch_add(&c->fm_sby_cols_done[sby], 1, __ATOMIC_RELEASE);
    if (prev + 1 >= c->fm_tile_cols) {
        av1_fm_try_pf_advance(c, 0, tmp, tmp16, hor, sumsq, sum, d0, d1);
    }
}

void ktv_av1_fm_tile_done(
    int64_t id, int64_t gen,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (__atomic_load_n(&c->fm_gen, __ATOMIC_ACQUIRE) != gen) return;
    int32_t rem = __atomic_sub_fetch(&c->fm_tiles_rem, 1, __ATOMIC_ACQ_REL);
    if (rem == 0) {
        if (!__atomic_load_n(&c->fm_err, __ATOMIC_ACQUIRE)) {
            av1_fm_try_pf_advance(c, 1, tmp, tmp16, hor, sumsq, sum, d0, d1);
        } else {
            while (__atomic_exchange_n(&c->fm_pf_busy, 1, __ATOMIC_SEQ_CST) != 0) {
#if defined(_WIN32)
                YieldProcessor();
#endif
            }
            __atomic_store_n(&c->fm_pf_done, 1, __ATOMIC_SEQ_CST);
            av1_fm_wake_ctx(c);
            __atomic_store_n(&c->fm_pf_busy, 0, __ATOMIC_SEQ_CST);
        }
    }
}

int32_t ktv_av1_fm_wait_or_pop(int64_t id, int64_t gen, ktv_i32_rw out4) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX || !out4.data || out4.len < 4) return 0;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
    if (__atomic_load_n(&c->fm_gen, __ATOMIC_ACQUIRE) != gen) return 1;
    if (__atomic_load_n(&c->fm_pf_done, __ATOMIC_ACQUIRE)) {
        return __atomic_load_n(&c->fm_err, __ATOMIC_ACQUIRE) ? 0 : 1;
    }
    if (__atomic_load_n(&c->fm_err, __ATOMIC_ACQUIRE)) return 0;
#if defined(_WIN32)
    AcquireSRWLockExclusive(&g_fm_lock);
    __atomic_fetch_add(&c->fm_waiters, 1, __ATOMIC_SEQ_CST);
    for (;;) {
        if (__atomic_load_n(&c->fm_gen, __ATOMIC_SEQ_CST) != gen) {
            __atomic_fetch_sub(&c->fm_waiters, 1, __ATOMIC_RELAXED);
            ReleaseSRWLockExclusive(&g_fm_lock);
            return 1;
        }
        if (__atomic_load_n(&c->fm_err, __ATOMIC_SEQ_CST)) {
            __atomic_fetch_sub(&c->fm_waiters, 1, __ATOMIC_RELAXED);
            ReleaseSRWLockExclusive(&g_fm_lock);
            return 0;
        }
        if (__atomic_load_n(&c->fm_pf_done, __ATOMIC_SEQ_CST)) {
            __atomic_fetch_sub(&c->fm_waiters, 1, __ATOMIC_RELAXED);
            ReleaseSRWLockExclusive(&g_fm_lock);
            return 1;
        }
        if (g_fm_q_count > 0) {
            int32_t max_seq = c->fm_seq;
            int32_t best = -1;
            int32_t best_seq = 0x7fffffff;
            for (int32_t i = 0; i < KTV_AV1_FM_Q_CAP; i++) {
                if (g_fm_q[i].valid && g_fm_q[i].fm_seq <= max_seq && g_fm_q[i].fm_seq < best_seq) {
                    best_seq = g_fm_q[i].fm_seq;
                    best = i;
                }
            }
            if (best >= 0) {
                uint64_t ug = (uint64_t)g_fm_q[best].gen;
                out4.data[0] = g_fm_q[best].ctx_id;
                out4.data[1] = (int32_t)(ug & 0xffffffffu);
                out4.data[2] = (int32_t)(ug >> 32);
                out4.data[3] = g_fm_q[best].tidx;
                g_fm_q[best].valid = 0;
                g_fm_q_count--;
                __atomic_fetch_sub(&c->fm_waiters, 1, __ATOMIC_RELAXED);
                WakeAllConditionVariable(&g_fm_cv);
                ReleaseSRWLockExclusive(&g_fm_lock);
                return 2;
            }
        }
        SleepConditionVariableSRW(&c->fm_cv, &g_fm_lock, INFINITE, 0);
    }
#else
    return ktv_av1_fm_wait_job(id, gen);
#endif
}

int32_t ktv_av1_fm_wait_job(int64_t id, int64_t gen) {
    if (id < 0 || id >= KTV_AV1_MT_MAX_CTX) return 0;
    ktv_av1_mt_ctx *c = &g_av1_mt_ctxs[id];
#if defined(_WIN32)
    if (__atomic_load_n(&c->fm_gen, __ATOMIC_ACQUIRE) == gen &&
        !__atomic_load_n(&c->fm_pf_done, __ATOMIC_ACQUIRE) &&
        !__atomic_load_n(&c->fm_err, __ATOMIC_ACQUIRE)) {
        AcquireSRWLockExclusive(&g_fm_lock);
        __atomic_fetch_add(&c->fm_waiters, 1, __ATOMIC_SEQ_CST);
        while (__atomic_load_n(&c->fm_gen, __ATOMIC_SEQ_CST) == gen &&
               !__atomic_load_n(&c->fm_pf_done, __ATOMIC_SEQ_CST) &&
               !__atomic_load_n(&c->fm_err, __ATOMIC_SEQ_CST)) {
            SleepConditionVariableSRW(&c->fm_cv, &g_fm_lock, INFINITE, 0);
        }
        __atomic_fetch_sub(&c->fm_waiters, 1, __ATOMIC_RELAXED);
        ReleaseSRWLockExclusive(&g_fm_lock);
    }
#endif
    if (__atomic_load_n(&c->fm_gen, __ATOMIC_ACQUIRE) != gen) return 1;
    return __atomic_load_n(&c->fm_err, __ATOMIC_ACQUIRE) ? 0 : 1;
}
