// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Opt-in multi-threaded AV1 tile & post-filter decoder using Goose thread_fn workers and zero-copy shared C context.
namespace kometa_av1_mt;

import std;
import kometa_video from "..";

extern fn ktv_av1_mt_alloc_ctx() -> i64 = "ktv_av1_mt_alloc_ctx";
extern fn ktv_av1_mt_free_ctx(id: i64) = "ktv_av1_mt_free_ctx";
extern fn ktv_av1_mt_begin_frame(
    id:          i64,
    pool_y:      u8[:],
    pool_u:      u8[:],
    pool_v:      u8[:],
    pool_y16:    u16[:],
    pool_u16:    u16[:],
    pool_v16:    u16[:],
    y_slot_cap:  i64,
    uv_slot_cap: i64,
    cur_slot:    i64,
    y_stride:    i64,
    uv_stride:   i64,
    bd:          i32,
    has_chroma:  i32,
) = "ktv_av1_mt_begin_frame";
extern fn ktv_av1_mt_commit_tile_rect_u8(
    id:         i64,
    pl:         i32,
    src:        const u8[:],
    src_base:   i64,
    src_stride: i64,
    x0:         i64,
    y0:         i64,
    w:          i64,
    h:          i64,
) = "ktv_av1_mt_commit_tile_rect_u8";
extern fn ktv_av1_mt_commit_tile_rect_u16(
    id:         i64,
    pl:         i32,
    src:        const u16[:],
    src_base:   i64,
    src_stride: i64,
    x0:         i64,
    y0:         i64,
    w:          i64,
    h:          i64,
) = "ktv_av1_mt_commit_tile_rect_u16";
extern fn ktv_av1_mt_setup_tile_bufs(
    id:           i64,
    prev_seg:     const u8[:],
    cur_seg:      u8[:],
    lf_level:     u8[:],
    tx_lpf_re_y:  u8[:],
    tx_lpf_re_uv: u8[:],
    actx_tx_y:    u8[:],
    actx_tx_uv:   u8[:],
    lf_masks_u16: u16[:],
    lf_cdef_u8:   u8[:],
    lr_units_u8:  u8[:],
    rp_pool_mv:   u32[:],
    rp_pool_ref:  u8[:],
    b4_stride:    i64,
    align_h:      i64,
    rp_stride:    i64,
    rp_frame_len: i64,
    ss_hor:       i32,
    ss_ver:       i32,
    sb128w:       i32,
    sb128h:       i32,
    sr_sb128w:    i32,
    sr_sb128h:    i32,
    sb128:        i32,
    iw8:          i32,
    ih8:          i32,
) = "ktv_av1_mt_setup_tile_bufs";
extern fn ktv_av1_mt_setup_post_bufs(
    id:          i64,
    post_lf_y:   u8[:],
    post_lf_u:   u8[:],
    post_lf_v:   u8[:],
    post_lf_y16: u16[:],
    post_lf_u16: u16[:],
    post_lf_v16: u16[:],
    pre_lr_y:    u8[:],
    pre_lr_u:    u8[:],
    pre_lr_v:    u8[:],
    pre_lr_y16:  u16[:],
    pre_lr_u16:  u16[:],
    pre_lr_v16:  u16[:],
) = "ktv_av1_mt_setup_post_bufs";
extern fn ktv_av1_mt_pull_seg_u8(id: i64, dst: u8[:], x0: i32, y0: i32, w: i32, h: i32) = "ktv_av1_mt_pull_seg_u8";
extern fn ktv_av1_mt_commit_seg_u8(id: i64, src: const u8[:], x0: i32, y0: i32, w: i32, h: i32) = "ktv_av1_mt_commit_seg_u8";
extern fn ktv_av1_mt_commit_lf_level(id: i64, src: const u8[:], x0: i32, y0: i32, w: i32, h: i32, slot: i32) = "ktv_av1_mt_commit_lf_level";
extern fn ktv_av1_mt_commit_tx_re(id: i64, ry: const u8[:], ruv: const u8[:], tc: i32, y0: i32, y1: i32, lf_uv: i32) = "ktv_av1_mt_commit_tx_re";
extern fn ktv_av1_mt_commit_actx_slice(id: i64, tr: i32, sbx: i32, sub0: i32, sub1: i32, tx_y: const u8[:], tx_uv: const u8[:]) = "ktv_av1_mt_commit_actx_slice";
extern fn ktv_av1_mt_commit_lf_sb(
    id:     i64,
    sb_idx: i64,
    fy:     const u16[:],
    fuv:    const u16[:],
    nsm:    const u16[:],
    c0:     i32,
    c1:     i32,
    c2:     i32,
    c3:     i32,
) = "ktv_av1_mt_commit_lf_sb";
extern fn ktv_av1_mt_commit_lr_sb(id: i64, sb_idx: i64, packed_108: const u8[:]) = "ktv_av1_mt_commit_lr_sb";
extern fn ktv_av1_mt_pull_tmv_tile(
    id:        i64,
    dst_mv:    u32[:],
    dst_ref:   u8[:],
    ref_slots: const u8[:],
    n_mfmvs:   i32,
    col0_8:    i32,
    col1_8:    i32,
    row0_8:    i32,
    row1_8:    i32,
) = "ktv_av1_mt_pull_tmv_tile";
extern fn ktv_av1_mt_commit_tmv_rect(
    id:      i64,
    src_mv:  const u32[:],
    src_ref: const u8[:],
    col0_8:  i32,
    col1_8:  i32,
    row0_8:  i32,
    row1_8:  i32,
) = "ktv_av1_mt_commit_tmv_rect";
extern fn ktv_av1_mt_lf_setup(
    id:           i64,
    iw4:          i32,
    ih4:          i32,
    lf_uv:        i32,
    sharpness:    i32,
    tiling_cols:  i32,
    tiling_rows:  i32,
    sb_shift:     i32,
    col_start_sb: const i32[:],
    row_start_sb: const i32[:],
) = "ktv_av1_mt_lf_setup";
extern fn ktv_av1_mt_lf_v_worker_run(id: i64) = "ktv_av1_mt_lf_v_worker_run";
extern fn ktv_av1_mt_lf_h_worker_run(id: i64) = "ktv_av1_mt_lf_h_worker_run";
extern fn ktv_av1_mt_cdef_setup(
    id:            i64,
    pw:            i32,
    ph:            i32,
    iw4:           i32,
    ih4:           i32,
    damping:       i32,
    src_is_pre_lr: i32,
    y_str:         const i32[:],
    uv_str:        const i32[:],
) = "ktv_av1_mt_cdef_setup";
extern fn ktv_av1_mt_cdef_worker_run(id: i64) = "ktv_av1_mt_cdef_worker_run";
extern fn ktv_av1_mt_lr_setup(
    id:           i64,
    dst_slot:     i64,
    w1:           i32,
    h:            i32,
    sr_sbh:       i32,
    rp:           i32,
    same_post_lf: i32,
    ulog2_y:      i32,
    ulog2_uv:     i32,
    rtype_y:      i32,
    rtype_u:      i32,
    rtype_v:      i32,
) = "ktv_av1_mt_lr_setup";
extern fn ktv_av1_mt_lr_worker_run(
    id:    i64,
    tmp:   u8[:],
    tmp16: u16[:],
    hor:   u16[:],
    sumsq: i32[:],
    sum:   i32[:],
    d0:    i32[:],
    d1:    i32[:],
) = "ktv_av1_mt_lr_worker_run";

struct Av1MtTileJob {
    quit:                 bool                        = false,
    job_kind:             i32                         = 0, // 0=tile, 1=lf_v, 2=lf_h, 3=cdef, 4=lr
    mt_ctx_id:            i64                         = -1,
    seq_gen:              i64                         = 0,
    tidx:                 i64                         = 0,
    want_cdf:             bool                        = false,
    dec:                  kometa_video::Av1Decoder    = kometa_video::Av1Decoder {},
    ts:                   kometa_video::Av1TileState  = kometa_video::Av1TileState {},
    tile_bytes:           u8[]                        = [],
    cur_slot:             i64                         = 0,
    sr_slot:              i64                         = 0,
    y_stride:             i64                         = 0,
    uv_stride:            i64                         = 0,
    slot_cap_y:           i64                         = 0,
    slot_cap_uv:          i64                         = 0,
    restore_planes:       i32                         = 0,
    lf_sharpness:         i32                         = -1,
    lf_lut:               kometa_video::Av1FilterLUT  = kometa_video::Av1FilterLUT {},
    lflvl_frame:          u8[512]                     = [0; 512],
    dq_frame:             u16[48]                     = [0; 48],
    jnt_weights:          i32[64]                     = [0; 64],
    gmv_warp_allow:       bool[7]                     = [false; 7],
    ref_scale_x:          i32[7]                      = [0; 7],
    ref_step_x:           i32[7]                      = [0; 7],
    ref_scale_y:          i32[7]                      = [0; 7],
    ref_step_y:           i32[7]                      = [0; 7],
    ref_poc:              i32[7]                      = [0; 7],
    ref_slot:             i32[7]                      = [-1; 7],
    in_cdf:               kometa_video::Av1CdfContext = kometa_video::Av1CdfContext {},
    has_prev_seg:         bool                        = false,
    seg_len:              i64                         = 0,
    rf_use_ref_frame_mvs: bool                        = false,
    rf_hp:                bool                        = false,
    rf_force_int:         bool                        = false,
    rf_sign_bias:         u8[7]                       = [0; 7],
    rf_mfmv_sign:         u8[7]                       = [0; 7],
    rf_pocdiff:           i8[7]                       = [0; 7],
    rf_mfmv_ref:          u8[3]                       = [0; 3],
    rf_mfmv_ref2cur:      i8[3]                       = [0; 3],
    rf_mfmv_ref2ref:      u8[21]                      = [0; 21],
    rf_n_mfmvs:           i32                         = 0,
    rf_cur_rp_slot:       i32                         = 0,
    rf_ref_rp_slot:       i32[7]                      = [-1; 7],
    rf_rp_stride:         i64                         = 0,
    rf_rp_frame_len:      i64                         = 0,
}

struct Av1MtTileResult {
    seq_gen: i64                         = 0,
    ok:      bool                        = false,
    has_cdf: bool                        = false,
    out_cdf: kometa_video::Av1CdfContext = kometa_video::Av1CdfContext {},
}

// Persistent worker thread pool and shared frame-level post-filter scratch arrays for multi-tile AV1 decoding.
root struct Av1MtPool {
    workers:      i64[>..] = [],
    num_workers:  i64      = 0,
    seq_gen:      i64      = 0,
    mt_ctx_id:    i64      = -1,
    actx_tx_y:    u8[>..]  = [],
    actx_tx_uv:   u8[>..]  = [],
    lf_masks_u16: u16[>..] = [],
    lf_cdef_u8:   u8[>..]  = [],
    lr_units_u8:  u8[>..]  = [],
}

fn mt_copy_u8_arr(src: const u8[:]) -> u8[] {
    let out: u8[] = src;
    return out;
}

fn mt_init_job_rf(job: Av1MtTileJob&, rf: const kometa_video::Av1RefMvFrame&) {
    job.rf_use_ref_frame_mvs = rf.use_ref_frame_mvs;
    job.rf_hp = rf.hp;
    job.rf_force_int = rf.force_integer_mv;
    job.rf_sign_bias = rf.sign_bias;
    job.rf_mfmv_sign = rf.mfmv_sign;
    job.rf_pocdiff = rf.pocdiff;
    job.rf_mfmv_ref = rf.mfmv_ref;
    job.rf_mfmv_ref2cur = rf.mfmv_ref2cur;
    job.rf_mfmv_ref2ref = rf.mfmv_ref2ref;
    job.rf_n_mfmvs = rf.n_mfmvs;
    job.rf_cur_rp_slot = rf.cur_rp_slot;
    job.rf_ref_rp_slot = rf.ref_rp_slot;
    job.rf_rp_stride = rf.rp_stride;
    job.rf_rp_frame_len = rf.rp_frame_len;
}

fn mt_make_tile_job(
    mt_ctx_id: i64,
    dec:       const kometa_video::Av1Decoder&,
    w:         const kometa_video::Av1TileWork&,
    rf:        const kometa_video::Av1RefMvFrame&,
    pkt:       const u8[:],
    tidx:      i64,
    seq_gen:   i64,
) -> Av1MtTileJob {
    var ts = w.ts[tidx];
    let tile_len = ts.data_end - ts.data_start;
    ts.data_start = 0;
    ts.data_end = tile_len;
    let want_cdf = dec.hdr.refresh_context && tidx == dec.hdr.tiling.context_update;
    var job = Av1MtTileJob {
        mt_ctx_id:    mt_ctx_id, seq_gen: seq_gen, tidx: tidx, want_cdf: want_cdf,
        dec:          dec, ts: ts, tile_bytes: mt_copy_u8_arr(pkt[(w.ts[tidx].data_start)..(w.ts[tidx].data_end)]),
        cur_slot:     w.cur_slot, sr_slot: w.sr_slot, y_stride: w.y_stride, uv_stride: w.uv_stride,
        slot_cap_y:   w.slot_cap_y, slot_cap_uv: w.slot_cap_uv, restore_planes: w.restore_planes,
        lf_sharpness: w.lf_sharpness, lf_lut: w.lf_lut, lflvl_frame: w.lflvl_frame,
        dq_frame:     w.dq_frame, jnt_weights: w.jnt_weights, gmv_warp_allow: w.gmv_warp_allow,
        ref_scale_x:  w.ref_scale_x, ref_step_x: w.ref_step_x, ref_scale_y: w.ref_scale_y,
        ref_step_y:   w.ref_step_y, ref_poc: w.ref_poc, ref_slot: w.ref_slot, in_cdf: w.in_cdf,
        has_prev_seg: w.prev_seg.len > 0, seg_len: w.cur_seg.len,
    };
    mt_init_job_rf(job, rf);
    return job;
}

fn mt_worker_ensure_pools(lw: kometa_video::Av1TileWork&, job: const Av1MtTileJob&) {
    lw.mt_ctx_id = job.mt_ctx_id;
    lw.y_stride = job.y_stride;
    lw.uv_stride = job.uv_stride;
    lw.slot_cap_y = job.slot_cap_y;
    lw.slot_cap_uv = job.slot_cap_uv;
    lw.cur_slot = 0;
    lw.sr_slot = 0;
    if job.dec.seq.bit_depth > 8 {
        if lw.pool_y16.len < job.slot_cap_y { lw.pool_y16.resize(job.slot_cap_y, 0); }
        if job.slot_cap_uv > 0 && lw.pool_u16.len < job.slot_cap_uv {
            lw.pool_u16.resize(job.slot_cap_uv, 0);
            lw.pool_v16.resize(job.slot_cap_uv, 0);
        }
        return;
    }
    if lw.pool_y.len < job.slot_cap_y { lw.pool_y.resize(job.slot_cap_y, 0); }
    if job.slot_cap_uv > 0 && lw.pool_u.len < job.slot_cap_uv {
        lw.pool_u.resize(job.slot_cap_uv, 0);
        lw.pool_v.resize(job.slot_cap_uv, 0);
    }
}

fn mt_zero_u8(buf: u8[:], start: i64, cnt: i64) {
    guard start >= 0 && cnt > 0 && start + cnt <= buf.len else { return; }
    kometa_video::simd_zero_u8(buf[start..(start + cnt)]);
}

fn mt_zero_u16(buf: u16[:], start: i64, cnt: i64) {
    guard start >= 0 && cnt > 0 && start + cnt <= buf.len else { return; }
    kometa_video::simd_zero_u16(buf[start..(start + cnt)]);
}

fn mt_zero_u8_rect(buf: u8[:], stride: i64, x0: i32, y0: i32, w: i32, h: i32) {
    guard x0 >= 0 && y0 >= 0 && w > 0 && h > 0 && stride >= x0 + w else { return; }
    for r in 0..h {
        mt_zero_u8(buf, (y0 + r) * stride + x0, w);
    }
}

fn mt_clear_worker_pixels(lw: kometa_video::Av1TileWork&, bd: i32, cap_y: i64, cap_uv: i64) {
    if bd > 8 {
        mt_zero_u16(lw.pool_y16[..], 0, cap_y);
        if lw.has_chroma {
            mt_zero_u16(lw.pool_u16[..], 0, cap_uv);
            mt_zero_u16(lw.pool_v16[..], 0, cap_uv);
        }
        return;
    }
    mt_zero_u8(lw.pool_y[..], 0, cap_y);
    if lw.has_chroma {
        mt_zero_u8(lw.pool_u[..], 0, cap_uv);
        mt_zero_u8(lw.pool_v[..], 0, cap_uv);
    }
}

fn mt_worker_clear_tile(lw: kometa_video::Av1TileWork&, job: const Av1MtTileJob&) {
    mt_clear_worker_pixels(lw, job.dec.seq.bit_depth, job.slot_cap_y, job.slot_cap_uv);
    let sbx0:  i64 = job.ts.col_start >> 5;
    let sbx1:  i64 = (job.ts.col_end + 31) >> 5;
    let sby0:  i64 = job.ts.row_start >> 5;
    let sby1:  i64 = (job.ts.row_end + 31) >> 5;
    let sbw64: i64 = lw.sb128w;
    for sy in sby0..sby1 {
        for sx in sbx0..sbx1 {
            let idx = sy * sbw64 + sx;
            if idx >= 0 && idx < lw.lf_masks.len { lw.lf_masks[idx] = kometa_video::Av1Filter {}; }
        }
    }
    let sent = kometa_video::Av1LrUnit { rest_type: 255 };
    for i in 0..lw.lr_masks.len {
        for k in 12 { lw.lr_masks[i].lr[k] = sent; }
    }
}

fn mt_worker_setup_seg(lw: kometa_video::Av1TileWork&, job: const Av1MtTileJob&) {
    let ts = job.ts;
    let mi_w = ts.col_end - ts.col_start;
    let mi_h = ts.row_end - ts.row_start;
    if job.has_prev_seg && job.seg_len > 0 {
        if lw.prev_seg.len < job.seg_len { lw.prev_seg.resize(job.seg_len, 0); }
        ktv_av1_mt_pull_seg_u8(job.mt_ctx_id, lw.prev_seg[..], ts.col_start, ts.row_start, mi_w, mi_h);
    } else {
        lw.prev_seg.clear();
    }
    if !job.dec.hdr.seg.enabled || job.seg_len <= 0 {
        lw.cur_seg.clear();
        return;
    }
    if lw.cur_seg.len < job.seg_len { lw.cur_seg.resize(job.seg_len, 0); }
    if !job.dec.hdr.seg.update_map && job.has_prev_seg {
        ktv_av1_mt_pull_seg_u8(job.mt_ctx_id, lw.cur_seg[..], ts.col_start, ts.row_start, mi_w, mi_h);
    } else {
        mt_zero_u8_rect(lw.cur_seg[..], lw.b4_stride, ts.col_start, ts.row_start, mi_w, mi_h);
    }
}

fn mt_worker_pull_tmv(lrf: kometa_video::Av1RefMvFrame&, job: const Av1MtTileJob&) {
    guard job.rf_use_ref_frame_mvs && job.rf_n_mfmvs > 0 && job.rf_rp_frame_len > 0 else { return; }
    var rslots: u8[3] = [0; 3];
    for n in 0..job.rf_n_mfmvs {
        let ri = job.rf_mfmv_ref[n] as! i64;
        let s = if ri >= 0 && ri < 7 { job.rf_ref_rp_slot[ri] } else { -1 };
        rslots[n] = if s >= 0 && s < 8 { s as! u8 } else { 255 };
    }
    ktv_av1_mt_pull_tmv_tile(
        job.mt_ctx_id, lrf.rp_pool_mv[..], lrf.rp_pool_ref[..], rslots[..], job.rf_n_mfmvs,
        job.ts.col_start >> 1, job.ts.col_end >> 1, job.ts.row_start >> 1, job.ts.row_end >> 1,
    );
}

fn mt_worker_alloc_rf(lrf: kometa_video::Av1RefMvFrame&, job: const Av1MtTileJob&) {
    let r_stride: i64 = (lrf.iw4 + 7) & ~7;
    lrf.r_stride = r_stride;
    let need_r = 37 * r_stride;
    if lrf.r.len < need_r {
        lrf.r.resize(need_r, kometa_video::Av1RefMvBlock { mv0: kometa_video::av1_mv_zero(), mv1: kometa_video::av1_mv_zero(), ref0: 0, ref1: -1, bs: 0, mf: 0 });
    }
    let need_proj = 16 * job.rf_rp_stride;
    if lrf.rp_proj.len < need_proj {
        lrf.rp_proj.resize(need_proj, kometa_video::Av1TempMvBlock { mv: kometa_video::av1_mv_invalid(), ref_idx: 0 });
    }
    if job.rf_rp_frame_len > 0 && lrf.rp_pool_mv.len < 9 * job.rf_rp_frame_len {
        lrf.rp_pool_mv.resize(9 * job.rf_rp_frame_len, 0);
        lrf.rp_pool_ref.resize(9 * job.rf_rp_frame_len, 0);
    }
}

fn mt_worker_setup_rf(lrf: kometa_video::Av1RefMvFrame&, job: const Av1MtTileJob&) {
    lrf.iw4 = job.dec.hdr.width[0] >> 2;
    lrf.ih4 = job.dec.hdr.height >> 2;
    lrf.iw8 = (lrf.iw4 + 1) >> 1;
    lrf.ih8 = (lrf.ih4 + 1) >> 1;
    lrf.sbsz = if job.dec.seq.sb128 { 32 } else { 16 };
    lrf.use_ref_frame_mvs = job.rf_use_ref_frame_mvs;
    lrf.hp = job.rf_hp;
    lrf.force_integer_mv = job.rf_force_int;
    lrf.sign_bias = job.rf_sign_bias;
    lrf.mfmv_sign = job.rf_mfmv_sign;
    lrf.pocdiff = job.rf_pocdiff;
    lrf.mfmv_ref = job.rf_mfmv_ref;
    lrf.mfmv_ref2cur = job.rf_mfmv_ref2cur;
    lrf.mfmv_ref2ref = job.rf_mfmv_ref2ref;
    lrf.n_mfmvs = job.rf_n_mfmvs;
    lrf.cur_rp_slot = job.rf_cur_rp_slot;
    lrf.ref_rp_slot = job.rf_ref_rp_slot;
    lrf.rp_stride = job.rf_rp_stride;
    lrf.rp_frame_len = job.rf_rp_frame_len;
    mt_worker_alloc_rf(lrf, job);
    mt_worker_pull_tmv(lrf, job);
}

fn mt_worker_setup(lw: kometa_video::Av1TileWork&, lrf: kometa_video::Av1RefMvFrame&, job: const Av1MtTileJob&) {
    lw.bd = job.dec.seq.bit_depth;
    kometa_video::av1_dec_alloc_frame_buffers(lw, job.dec.seq, job.dec.hdr);
    mt_worker_ensure_pools(lw, job);
    mt_worker_clear_tile(lw, job);
    lw.restore_planes = job.restore_planes;
    lw.lf_sharpness = job.lf_sharpness;
    lw.lf_lut = job.lf_lut;
    lw.lflvl_frame = job.lflvl_frame;
    lw.dq_frame = job.dq_frame;
    lw.jnt_weights = job.jnt_weights;
    lw.gmv_warp_allow = job.gmv_warp_allow;
    lw.ref_scale_x = job.ref_scale_x;
    lw.ref_step_x = job.ref_step_x;
    lw.ref_scale_y = job.ref_scale_y;
    lw.ref_step_y = job.ref_step_y;
    lw.ref_poc = job.ref_poc;
    lw.ref_slot = job.ref_slot;
    lw.in_cdf = job.in_cdf;
    mt_worker_setup_seg(lw, job);
    let is_ki = job.dec.hdr.frame_type == kometa_video::AV1_FRAME_KEY || job.dec.hdr.frame_type == kometa_video::AV1_FRAME_INTRA;
    let tr: i64 = job.ts.row;
    for c in 0..lw.sb128w {
        kometa_video::av1_reset_block_ctx(lw.a_ctx[tr * lw.sb128w + c], is_ki);
    }
    if lw.ts.len < 1 { lw.ts.resize(1, kometa_video::Av1TileState {}); }
    lw.ts[0] = job.ts;
    mt_worker_setup_rf(lrf, job);
}

fn mt_commit_tile_pixels(lw: const kometa_video::Av1TileWork&, job: const Av1MtTileJob&) {
    let ts = lw.ts[0];
    let pw = kometa_video::imin(ts.col_end * 4, lw.w4 * 4) - ts.col_start * 4;
    let ph = kometa_video::imin(ts.row_end * 4, lw.h4 * 4) - ts.row_start * 4;
    guard pw > 0 && ph > 0 else { return; }
    let px0: i64 = ts.col_start * 4;
    let py0: i64 = ts.row_start * 4;
    let cpx0 = px0 >> (lw.ss_hor as! u32);
    let cpy0 = py0 >> (lw.ss_ver as! u32);
    let cpw = (pw + lw.ss_hor) >> (lw.ss_hor as! u32);
    let cph = (ph + lw.ss_ver) >> (lw.ss_ver as! u32);
    if job.dec.seq.bit_depth > 8 {
        ktv_av1_mt_commit_tile_rect_u16(job.mt_ctx_id, 0, lw.pool_y16[..], 0, lw.y_stride, px0, py0, pw, ph);
        if lw.has_chroma {
            ktv_av1_mt_commit_tile_rect_u16(job.mt_ctx_id, 1, lw.pool_u16[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
            ktv_av1_mt_commit_tile_rect_u16(job.mt_ctx_id, 2, lw.pool_v16[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
        }
        return;
    }
    ktv_av1_mt_commit_tile_rect_u8(job.mt_ctx_id, 0, lw.pool_y[..], 0, lw.y_stride, px0, py0, pw, ph);
    if lw.has_chroma {
        ktv_av1_mt_commit_tile_rect_u8(job.mt_ctx_id, 1, lw.pool_u[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
        ktv_av1_mt_commit_tile_rect_u8(job.mt_ctx_id, 2, lw.pool_v[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
    }
}

fn mt_lr_sb_active(u: const kometa_video::Av1Restoration&) -> bool {
    for k in 12 {
        if u.lr[k].rest_type != 255 { return true; }
    }
    return false;
}

fn mt_commit_lr_sb_entry(ctx_id: i64, sb_idx: i64, u: const kometa_video::Av1Restoration&) {
    var buf: u8[108] = [255; 108];
    for k in 12 {
        let lu = u.lr[k];
        if lu.rest_type == 255 { continue; }
        let b = k * 9;
        buf[b] = lu.rest_type;
        buf[b + 1] = lu.filter_h[0] as! u8;
        buf[b + 2] = lu.filter_h[1] as! u8;
        buf[b + 3] = lu.filter_h[2] as! u8;
        buf[b + 4] = lu.filter_v[0] as! u8;
        buf[b + 5] = lu.filter_v[1] as! u8;
        buf[b + 6] = lu.filter_v[2] as! u8;
        buf[b + 7] = lu.sgr_weights[0] as! u8;
        buf[b + 8] = lu.sgr_weights[1] as! u8;
    }
    ktv_av1_mt_commit_lr_sb(ctx_id, sb_idx, buf[..]);
}

fn mt_commit_actx(ctx_id: i64, lw: const kometa_video::Av1TileWork&, ts: const kometa_video::Av1TileState&) {
    let sbw64: i64 = lw.sb128w;
    let sbx0 = ts.col_start >> 5;
    let sbx1 = (ts.col_end + 31) >> 5;
    for sbx in sbx0..sbx1 {
        let a_off = ts.row * sbw64 + sbx;
        guard a_off >= 0 && a_off < lw.a_ctx.len else { continue; }
        let sub0 = kometa_video::imax(0, ts.col_start - sbx * 32);
        let sub1 = kometa_video::imin(32, ts.col_end - sbx * 32);
        if sub1 > sub0 {
            ktv_av1_mt_commit_actx_slice(ctx_id, ts.row, sbx, sub0, sub1, lw.a_ctx[a_off].tx_lpf_y[..], lw.a_ctx[a_off].tx_lpf_uv[..]);
        }
    }
}

fn mt_commit_sbs(ctx_id: i64, lw: const kometa_video::Av1TileWork&, x0: i32, y0: i32, x1: i32, y1: i32) {
    let sbx0:  i64 = x0 >> 5;
    let sbx1:  i64 = (x1 + 31) >> 5;
    let sby0:  i64 = y0 >> 5;
    let sby1:  i64 = (y1 + 31) >> 5;
    let sbw64: i64 = lw.sb128w;
    for sy in sby0..sby1 {
        for sx in sbx0..sbx1 {
            let idx = sy * sbw64 + sx;
            if idx >= 0 && idx < lw.lf_masks.len {
                let f = lw.lf_masks[idx];
                ktv_av1_mt_commit_lf_sb(
                    ctx_id, idx, f.filter_y[..], f.filter_uv[..], f.noskip_mask[..],
                    f.cdef_idx[0], f.cdef_idx[1], f.cdef_idx[2], f.cdef_idx[3],
                );
            }
        }
    }
    for i in 0..lw.lr_masks.len {
        if mt_lr_sb_active(lw.lr_masks[i]) { mt_commit_lr_sb_entry(ctx_id, i, lw.lr_masks[i]); }
    }
}

fn mt_commit_lf_tile_data(lw: const kometa_video::Av1TileWork&, job: const Av1MtTileJob&, mi_w: i32, mi_h: i32) {
    let hdr = job.dec.hdr;
    guard hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0 else { return; }
    let ts = lw.ts[0];
    let lf_uv: i32 = if lw.has_chroma && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0) { 1 } else { 0 };
    ktv_av1_mt_commit_lf_level(job.mt_ctx_id, lw.lf_level[..], ts.col_start, ts.row_start, mi_w, mi_h, 0);
    if lw.has_chroma {
        let cx0 = ts.col_start >> (lw.ss_hor as! u32);
        let cx1 = (ts.col_end + lw.ss_hor) >> (lw.ss_hor as! u32);
        let cy0 = ts.row_start >> (lw.ss_ver as! u32);
        let cy1 = (ts.row_end + lw.ss_ver) >> (lw.ss_ver as! u32);
        ktv_av1_mt_commit_lf_level(job.mt_ctx_id, lw.lf_level[..], cx0, cy0, cx1 - cx0, cy1 - cy0, 2);
    }
    if ts.col < hdr.tiling.cols - 1 {
        ktv_av1_mt_commit_tx_re(job.mt_ctx_id, lw.tx_lpf_re_y[..], lw.tx_lpf_re_uv[..], ts.col, ts.row_start, ts.row_end, lf_uv);
    }
    if ts.row < hdr.tiling.rows - 1 { mt_commit_actx(job.mt_ctx_id, lw, ts); }
}

fn mt_commit_tile(
    lw:  const kometa_video::Av1TileWork&,
    lrf: const kometa_video::Av1RefMvFrame&,
    job: const Av1MtTileJob&,
    ok:  bool,
) -> Av1MtTileResult {
    var res = Av1MtTileResult { seq_gen: job.seq_gen, ok: ok };
    if !ok { return res; }
    let ts = lw.ts[0];
    let hdr = job.dec.hdr;
    let mi_w = ts.col_end - ts.col_start;
    let mi_h = ts.row_end - ts.row_start;
    mt_commit_tile_pixels(lw, job);
    if hdr.seg.enabled && hdr.seg.update_map && lw.cur_seg.len > 0 {
        ktv_av1_mt_commit_seg_u8(job.mt_ctx_id, lw.cur_seg[..], ts.col_start, ts.row_start, mi_w, mi_h);
    }
    mt_commit_lf_tile_data(lw, job, mi_w, mi_h);
    mt_commit_sbs(job.mt_ctx_id, lw, ts.col_start, ts.row_start, ts.col_end, ts.row_end);
    if hdr.frame_type != kometa_video::AV1_FRAME_KEY && hdr.frame_type != kometa_video::AV1_FRAME_INTRA && job.dec.seq.ref_frame_mvs {
        ktv_av1_mt_commit_tmv_rect(
            job.mt_ctx_id, lrf.rp_pool_mv[..], lrf.rp_pool_ref[..],
            ts.col_start >> 1, ts.col_end >> 1, ts.row_start >> 1, ts.row_end >> 1,
        );
    }
    if job.want_cdf {
        res.has_cdf = true;
        res.out_cdf = ts.cdf;
    }
    return res;
}

fn mt_run_pf_job(job: const Av1MtTileJob&, llr: kometa_video::Av1LrScratch&) {
    if job.job_kind == 1 {
        ktv_av1_mt_lf_v_worker_run(job.mt_ctx_id);
    } else if job.job_kind == 2 {
        ktv_av1_mt_lf_h_worker_run(job.mt_ctx_id);
    } else if job.job_kind == 3 {
        ktv_av1_mt_cdef_worker_run(job.mt_ctx_id);
    } else if job.job_kind == 4 {
        kometa_video::av1_lr_scratch_init(llr);
        ktv_av1_mt_lr_worker_run(
            job.mt_ctx_id, llr.tmp[..], llr.tmp16[..], llr.hor[..],
            llr.sumsq[..], llr.sum[..], llr.d0[..], llr.d1[..],
        );
    }
}

thread_fn av1_mt_worker() {
    var lw = kometa_video::Av1TileWork {};
    var lrf = kometa_video::Av1RefMvFrame {};
    var lwm = kometa_video::Av1WedgeMaster { data: [] };
    var llr = kometa_video::Av1LrScratch {};
    kometa_video::av1_work_init(lw);
    kometa_video::av1_wedge_master_init(lwm);
    while true {
        let job = qget<Av1MtTileJob>();
        if job.quit { break; }
        if job.job_kind != 0 {
            mt_run_pf_job(job, llr);
            let _ = qput(Av1MtTileResult { seq_gen: job.seq_gen, ok: true });
            continue;
        }
        mt_worker_setup(lw, lrf, job);
        let ok = kometa_video::av1_dec_decode_single_tile(job.dec, lw, lrf, lwm, job.tile_bytes, 0);
        let _ = qput(mt_commit_tile(lw, lrf, job, ok));
    }
}

fn mt_setup_pool_bufs(
    pool: Av1MtPool&,
    dec:  const kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
) {
    let sb_cnt:    i64 = (w.sb128w as! i64) * w.sb128h;
    let sr_cnt:    i64 = (w.sr_sb128w as! i64) * w.sb128h;
    let need_actx: i64 = (w.sb128w as! i64) * dec.hdr.tiling.rows * 32;
    if pool.actx_tx_y.len < need_actx { pool.actx_tx_y.resize(need_actx, 2); }
    if pool.actx_tx_uv.len < need_actx { pool.actx_tx_uv.resize(need_actx, 1); }
    if pool.lf_masks_u16.len < sb_cnt * 672 { pool.lf_masks_u16.resize(sb_cnt * 672, 0); }
    if pool.lf_cdef_u8.len < sb_cnt * 4 { pool.lf_cdef_u8.resize(sb_cnt * 4, 255); }
    if pool.lr_units_u8.len < sr_cnt * 108 { pool.lr_units_u8.resize(sr_cnt * 108, 255); }
    let align_h = ((w.bh as! i64) + 31) & ~31;
    ktv_av1_mt_begin_frame(
        pool.mt_ctx_id, w.pool_y[..], w.pool_u[..], w.pool_v[..],
        w.pool_y16[..], w.pool_u16[..], w.pool_v16[..],
        w.slot_cap_y, w.slot_cap_uv, w.cur_slot, w.y_stride, w.uv_stride,
        w.bd, if w.has_chroma { 1 } else { 0 },
    );
    ktv_av1_mt_setup_tile_bufs(
        pool.mt_ctx_id, w.prev_seg[..], w.cur_seg[..], w.lf_level[..],
        w.tx_lpf_re_y[..], w.tx_lpf_re_uv[..], pool.actx_tx_y[..], pool.actx_tx_uv[..],
        pool.lf_masks_u16[..], pool.lf_cdef_u8[..], pool.lr_units_u8[..],
        rf.rp_pool_mv[..], rf.rp_pool_ref[..],
        w.b4_stride, align_h, rf.rp_stride, rf.rp_frame_len,
        w.ss_hor, w.ss_ver, w.sb128w, w.sb128h, w.sr_sb128w, w.sb128h,
        if dec.seq.sb128 { 1 } else { 0 }, rf.iw8, rf.ih8,
    );
}

fn mt_decode_inline(
    dec: const kometa_video::Av1Decoder&,
    w:   kometa_video::Av1TileWork&,
    rf:  kometa_video::Av1RefMvFrame&,
    wm:  const kometa_video::Av1WedgeMaster&,
    pkt: const u8[:],
) -> bool {
    let nt = dec.n_tiles_exp as! i64;
    for tidx in 0..nt {
        if !kometa_video::av1_dec_decode_single_tile(dec, w, rf, wm, pkt, tidx) { return false; }
    }
    return true;
}

fn mt_decode_parallel(
    pool: Av1MtPool&,
    dec:  const kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   const kometa_video::Av1RefMvFrame&,
    pkt:  const u8[:],
) -> bool {
    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    let nt = dec.n_tiles_exp as! i64;
    for tidx in 0..nt {
        let _ = qput(mt_make_tile_job(pool.mt_ctx_id, dec, w, rf, pkt, tidx, gen));
    }
    var all_ok = true;
    for _ in 0..nt {
        let res = qget<Av1MtTileResult>();
        if res.seq_gen == gen && res.ok {
            if res.has_cdf { w.ts[dec.hdr.tiling.context_update].cdf = res.out_cdf; }
        } else {
            all_ok = false;
        }
    }
    return all_ok;
}

fn mt_dispatch_pf(pool: Av1MtPool&, kind: i32, lr: kometa_video::Av1LrScratch&) {
    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    for _ in 0..pool.num_workers {
        let _ = qput(Av1MtTileJob { job_kind: kind, mt_ctx_id: pool.mt_ctx_id, seq_gen: gen });
    }
    if kind == 1 {
        ktv_av1_mt_lf_v_worker_run(pool.mt_ctx_id);
    } else if kind == 2 {
        ktv_av1_mt_lf_h_worker_run(pool.mt_ctx_id);
    } else if kind == 3 {
        ktv_av1_mt_cdef_worker_run(pool.mt_ctx_id);
    } else if kind == 4 {
        kometa_video::av1_lr_scratch_init(lr);
        ktv_av1_mt_lr_worker_run(
            pool.mt_ctx_id, lr.tmp[..], lr.tmp16[..], lr.hor[..],
            lr.sumsq[..], lr.sum[..], lr.d0[..], lr.d1[..],
        );
    }
    for _ in 0..pool.num_workers {
        let _ = qget<Av1MtTileResult>();
    }
}

fn mt_setup_post_bufs(pool: const Av1MtPool&, w: kometa_video::Av1TileWork&) {
    ktv_av1_mt_setup_post_bufs(
        pool.mt_ctx_id,
        w.post_lf_y[..], w.post_lf_u[..], w.post_lf_v[..],
        w.post_lf_y16[..], w.post_lf_u16[..], w.post_lf_v16[..],
        w.pre_lr_y[..], w.pre_lr_u[..], w.pre_lr_v[..],
        w.pre_lr_y16[..], w.pre_lr_u16[..], w.pre_lr_v16[..],
    );
}

fn mt_run_cdef_pf(pool: Av1MtPool&, dec: const kometa_video::Av1Decoder&, w: kometa_video::Av1TileWork&, src_pre_lr: i32, lr: kometa_video::Av1LrScratch&) {
    let hdr = dec.hdr;
    ktv_av1_mt_cdef_setup(
        pool.mt_ctx_id, w.bw * 4, w.bh * 4, w.bw, w.bh,
        hdr.cdef.damping, src_pre_lr, hdr.cdef.y_strength[..], hdr.cdef.uv_strength[..],
    );
    mt_dispatch_pf(pool, 3, lr);
}

fn mt_run_lr_pf(pool: Av1MtPool&, dec: const kometa_video::Av1Decoder&, w: kometa_video::Av1TileWork&, lr: kometa_video::Av1LrScratch&, slot: i64, same_post_lf: bool) {
    let hdr = dec.hdr;
    let h = hdr.height as! i64;
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    if w.bd > 8 { kometa_video::av1_dec_snapshot_lr_u16(w, slot, h, ch); } else { kometa_video::av1_dec_snapshot_lr(w, slot, h, ch); }
    mt_setup_post_bufs(pool, w);
    ktv_av1_mt_lr_setup(
        pool.mt_ctx_id, slot, hdr.width[1], hdr.height, w.sbh, w.restore_planes,
        if same_post_lf { 1 } else { 0 },
        hdr.lr.unit_size[0], hdr.lr.unit_size[1],
        hdr.lr.rest_type[0], hdr.lr.rest_type[1], hdr.lr.rest_type[2],
    );
    mt_dispatch_pf(pool, 4, lr);
}

fn mt_postfilter_nosr(pool: Av1MtPool&, dec: const kometa_video::Av1Decoder&, w: kometa_video::Av1TileWork&, lr: kometa_video::Av1LrScratch&) {
    let cdef_on = kometa_video::av1_dec_cdef_active(dec.seq, dec.hdr);
    let lr_on = w.restore_planes != 0;
    if !cdef_on && !lr_on { return; }
    if cdef_on {
        let cdef_h = (w.bh as! i64) * 4;
        let cdef_ch = cdef_h >> (w.ss_ver as! u32);
        if w.bd > 8 {
            kometa_video::av1_dec_snapshot_slots_u16(w, w.cur_slot, w.post_lf_y16[..], w.post_lf_u16[..], w.post_lf_v16[..], cdef_h, cdef_ch);
        } else {
            kometa_video::av1_dec_snapshot_slots(w, w.cur_slot, w.post_lf_y[..], w.post_lf_u[..], w.post_lf_v[..], cdef_h, cdef_ch);
        }
        mt_setup_post_bufs(pool, w);
        mt_run_cdef_pf(pool, dec, w, 0, lr);
    }
    if lr_on { mt_run_lr_pf(pool, dec, w, lr, w.cur_slot, !cdef_on); }
}

fn mt_sr_scale_planes(w: kometa_video::Av1TileWork&, w0: i32, w1: i32, h: i32) {
    let cw0 = (w0 + w.ss_hor) >> (w.ss_hor as! u32);
    let cw1 = (w1 + w.ss_hor) >> (w.ss_hor as! u32);
    let ch = (h + w.ss_ver) >> (w.ss_ver as! u32);
    let cy = w.cur_slot * w.slot_cap_y;
    let sy = w.sr_slot * w.slot_cap_y;
    if w.bd > 8 {
        kometa_video::av1_superres_frame_plane_u16(w.pool_y16[sy..], w.y_stride, w.pool_y16[cy..], w.y_stride, w1, w0, h, w.bd);
        if w.has_chroma {
            let cuv = w.cur_slot * w.slot_cap_uv;
            let suv = w.sr_slot * w.slot_cap_uv;
            kometa_video::av1_superres_frame_plane_u16(w.pool_u16[suv..], w.uv_stride, w.pool_u16[cuv..], w.uv_stride, cw1, cw0, ch, w.bd);
            kometa_video::av1_superres_frame_plane_u16(w.pool_v16[suv..], w.uv_stride, w.pool_v16[cuv..], w.uv_stride, cw1, cw0, ch, w.bd);
        }
        return;
    }
    kometa_video::av1_superres_frame_plane(w.pool_y[sy..], w.y_stride, w.pool_y[cy..], w.y_stride, w1, w0, h);
    if w.has_chroma {
        let cuv = w.cur_slot * w.slot_cap_uv;
        let suv = w.sr_slot * w.slot_cap_uv;
        kometa_video::av1_superres_frame_plane(w.pool_u[suv..], w.uv_stride, w.pool_u[cuv..], w.uv_stride, cw1, cw0, ch);
        kometa_video::av1_superres_frame_plane(w.pool_v[suv..], w.uv_stride, w.pool_v[cuv..], w.uv_stride, cw1, cw0, ch);
    }
}

fn mt_postfilter_sr(pool: Av1MtPool&, dec: const kometa_video::Av1Decoder&, w: kometa_video::Av1TileWork&, lr: kometa_video::Av1LrScratch&) {
    let cdef_on = kometa_video::av1_dec_cdef_active(dec.seq, dec.hdr);
    let lr_on = w.restore_planes != 0;
    if cdef_on && lr_on {
        if w.bd > 8 { kometa_video::av1_dec_sr_post_lf_u16(w, dec.hdr); } else { kometa_video::av1_dec_sr_post_lf_8(w, dec.hdr); }
    }
    if cdef_on {
        let cdef_h = (w.bh as! i64) * 4;
        let cdef_ch = cdef_h >> (w.ss_ver as! u32);
        if w.bd > 8 {
            kometa_video::av1_dec_snapshot_slots_u16(w, w.cur_slot, w.pre_lr_y16[..], w.pre_lr_u16[..], w.pre_lr_v16[..], cdef_h, cdef_ch);
        } else {
            kometa_video::av1_dec_snapshot_slots(w, w.cur_slot, w.pre_lr_y[..], w.pre_lr_u[..], w.pre_lr_v[..], cdef_h, cdef_ch);
        }
        mt_setup_post_bufs(pool, w);
        mt_run_cdef_pf(pool, dec, w, 1, lr);
    }
    mt_sr_scale_planes(w, dec.hdr.width[0], dec.hdr.width[1], dec.hdr.height);
    if lr_on { mt_run_lr_pf(pool, dec, w, lr, w.sr_slot, !cdef_on); }
}

fn mt_postfilter_parallel(pool: Av1MtPool&, dec: const kometa_video::Av1Decoder&, w: kometa_video::Av1TileWork&, lr: kometa_video::Av1LrScratch&) {
    let hdr = dec.hdr;
    if hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0 {
        let lf_uv: i32 = if w.has_chroma && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0) { 1 } else { 0 };
        ktv_av1_mt_lf_setup(
            pool.mt_ctx_id, w.w4, w.h4, lf_uv, hdr.lf.sharpness,
            hdr.tiling.cols, hdr.tiling.rows, w.sb_shift as! i32,
            hdr.tiling.col_start_sb[..], hdr.tiling.row_start_sb[..],
        );
        mt_dispatch_pf(pool, 1, lr);
        mt_dispatch_pf(pool, 2, lr);
    }
    if hdr.width[0] == hdr.width[1] {
        mt_postfilter_nosr(pool, dec, w, lr);
    } else {
        mt_postfilter_sr(pool, dec, w, lr);
    }
}

// Initializes persistent worker threads (`n_workers`) for multi-tile AV1 decoding.
fn av1_mt_init(pool: Av1MtPool&, n_workers: i64) {
    av1_mt_shutdown(pool);
    let cnt = if n_workers > 16 { 16 } else if n_workers > 1 { n_workers } else { 0 };
    if cnt > 1 { pool.mt_ctx_id = ktv_av1_mt_alloc_ctx(); }
    for _ in 0..cnt { pool.workers.push(thread_spawn(av1_mt_worker)); }
    pool.num_workers = cnt;
}

// Stops all worker threads in `pool` and joins them cleanly.
fn av1_mt_shutdown(pool: Av1MtPool&) {
    for _ in 0..pool.workers.len {
        let _ = qput(Av1MtTileJob { quit: true });
    }
    for i in 0..pool.workers.len {
        let _ = thread_wait(pool.workers[i]);
    }
    pool.workers.clear();
    pool.num_workers = 0;
    if pool.mt_ctx_id >= 0 {
        ktv_av1_mt_free_ctx(pool.mt_ctx_id);
        pool.mt_ctx_id = -1;
    }
}

fn mt_run_tile_frame(
    pool:      Av1MtPool&,
    dec:       kometa_video::Av1Decoder&,
    w:         kometa_video::Av1TileWork&,
    rf:        kometa_video::Av1RefMvFrame&,
    wm:        const kometa_video::Av1WedgeMaster&,
    lr:        kometa_video::Av1LrScratch&,
    pkt:       const u8[:],
    out:       kometa_video::VideoFrame&,
    shown_any: bool&,
) -> kometa_video::VideoError {
    let use_mt_tiles = dec.n_tiles_exp > 1 && pool.num_workers > 1 && pool.mt_ctx_id >= 0;
    if use_mt_tiles { mt_setup_pool_bufs(pool, dec, w, rf); }
    let ok_tiles = if use_mt_tiles { mt_decode_parallel(pool, dec, w, rf, pkt) } else { mt_decode_inline(dec, w, rf, wm, pkt) };
    if !ok_tiles {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        return kometa_video::VideoError.CorruptedBitstream;
    }
    if use_mt_tiles {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        mt_postfilter_parallel(pool, dec, w, lr);
        return kometa_video::av1_dec_finish_frame(dec, w, rf, out, shown_any);
    }
    return kometa_video::av1_dec_finish_tile_frame(dec, w, rf, lr, out, shown_any);
}

// Decodes one AV1 temporal unit packet using parallel tile workers when a frame has >1 tile and `pool.num_workers > 1`.
fn av1_mt_decode_packet(
    pool: Av1MtPool&,
    dec:  kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    wm:   const kometa_video::Av1WedgeMaster&,
    lr:   kometa_video::Av1LrScratch&,
    pkt:  const u8[:],
    out:  kometa_video::VideoFrame&,
) -> kometa_video::VideoError {
    dec.last_shown = false;
    let pkt_len = pkt.len;
    guard pkt_len > 0 else { return kometa_video::VideoError.CorruptedBitstream; }
    var shown_any = false;
    var pos: i64 = 0;
    while pos < pkt_len {
        let err, ready = kometa_video::av1_dec_setup_tile_frame(dec, w, rf, pkt, pos, out, shown_any);
        if !kometa_video::ok(err) { return err; }
        if !ready { continue; }
        let ferr = mt_run_tile_frame(pool, dec, w, rf, wm, lr, pkt, out, shown_any);
        if !kometa_video::ok(ferr) { return ferr; }
    }
    dec.last_shown = shown_any;
    return kometa_video::VideoError.Ok;
}
