// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Opt-in multi-threaded AV1 tile & post-filter decoder using Goose thread_fn workers and zero-copy shared C context.
namespace kometa_av1_mt;

import std;
import kometa_tv from "..";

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
extern fn ktv_av1_mt_setup_frame_ro(
    id:          i64,
    meta_i32:    const i32[:],
    in_cdf_u16:  const u16[:],
    out_cdf_u16: u16[:],
    pkt:         const u8[:],
    n_tiles:     i32,
) = "ktv_av1_mt_setup_frame_ro";
extern fn ktv_av1_mt_next_tile(id: i64) -> i32 = "ktv_av1_mt_next_tile";
extern fn ktv_av1_mt_mark_tile_err(id: i64) = "ktv_av1_mt_mark_tile_err";
extern fn ktv_av1_mt_has_tile_err(id: i64) -> i32 = "ktv_av1_mt_has_tile_err";
extern fn ktv_av1_mt_has_out_cdf(id: i64) -> i32 = "ktv_av1_mt_has_out_cdf";
extern fn ktv_av1_mt_pull_meta(id: i64, dst_meta: i32[:]) -> i32 = "ktv_av1_mt_pull_meta";
extern fn ktv_av1_mt_pull_in_cdf(id: i64, dst_cdf: u16[:]) -> i32 = "ktv_av1_mt_pull_in_cdf";
extern fn ktv_av1_mt_commit_out_cdf(id: i64, src_cdf: const u16[:]) = "ktv_av1_mt_commit_out_cdf";
extern fn ktv_av1_mt_pull_tile_bytes(id: i64, data_start: i64, data_end: i64, dst: u8[:]) -> i32 = "ktv_av1_mt_pull_tile_bytes";
extern fn ktv_av1_mt_pf_setup(
    id:            i64,
    n_threads:     i32,
    fused:         i32,
    do_lf:         i32,
    iw4:           i32,
    ih4:           i32,
    lf_uv:         i32,
    sharpness:     i32,
    tiling_cols:   i32,
    tiling_rows:   i32,
    sb_shift:      i32,
    col_start_sb:  const i32[:],
    row_start_sb:  const i32[:],
    do_cdef:       i32,
    pw:            i32,
    ph:            i32,
    damping:       i32,
    src_is_pre_lr: i32,
    y_str:         const i32[:],
    uv_str:        const i32[:],
    snap_cdef_h:   i32,
    snap_cdef_ch:  i32,
    do_lr:         i32,
    lr_dst_slot:   i64,
    w1:            i32,
    h:             i32,
    sr_sbh:        i32,
    rp:            i32,
    same_post_lf:  i32,
    ulog2_y:       i32,
    ulog2_uv:      i32,
    rtype_y:       i32,
    rtype_u:       i32,
    rtype_v:       i32,
    snap_lr_h:     i32,
    snap_lr_ch:    i32,
) = "ktv_av1_mt_pf_setup";
extern fn ktv_av1_mt_pf_worker_run(
    id:    i64,
    tmp:   u8[:],
    tmp16: u16[:],
    hor:   u16[:],
    sumsq: i32[:],
    sum:   i32[:],
    d0:    i32[:],
    d1:    i32[:],
) = "ktv_av1_mt_pf_worker_run";
extern fn ktv_av1_mt_pf_barrier_wait(id: i64, phase: i32) = "ktv_av1_mt_pf_barrier_wait";
extern fn ktv_av1_fm_init_job(
    id:              i64,
    gen:             i64,
    frame_h:         i32,
    primary_ref_ctx: i32,
    primary_ref_gen: i64,
    ref_slots:       const i32[:],
    ref_ctxs:        const i32[:],
    ref_gens:        const i64[:],
    n_tiles:         i32,
    tile_cols:       i32,
    sbh:             i32,
    ctx_upd_tile:    i32,
    has_lf:          i32,
    has_cdef:        i32,
    has_lr:          i32,
) = "ktv_av1_fm_init_job";
extern fn ktv_av1_fm_enqueue_tiles(id: i64, gen: i64, tile_order: const i32[:], n_tiles: i32) = "ktv_av1_fm_enqueue_tiles";
extern fn ktv_av1_fm_pop_task(out4: i32[:]) -> i32 = "ktv_av1_fm_pop_task";
extern fn ktv_av1_fm_signal_quit() = "ktv_av1_fm_signal_quit";
extern fn ktv_av1_fm_reset_queue() = "ktv_av1_fm_reset_queue";
extern fn ktv_av1_fm_wait_cdf(id: i64, gen: i64, dst_cdf: u16[:]) -> i32 = "ktv_av1_fm_wait_cdf";
extern fn ktv_av1_fm_mark_cdf_ready(id: i64, gen: i64) = "ktv_av1_fm_mark_cdf_ready";
extern fn ktv_av1_fm_mark_err(id: i64, gen: i64) = "ktv_av1_fm_mark_err";
extern fn ktv_av1_fm_retire_job(job_ctx_id: i64, job_gen: i64) = "ktv_av1_fm_retire_job";
extern fn ktv_av1_fm_sbrow_done(
    id:    i64,
    gen:   i64,
    sby:   i32,
    tmp:   u8[:],
    tmp16: u16[:],
    hor:   u16[:],
    sumsq: i32[:],
    sum:   i32[:],
    d0:    i32[:],
    d1:    i32[:],
) = "ktv_av1_fm_sbrow_done";
extern fn ktv_av1_fm_tile_done(
    id:    i64,
    gen:   i64,
    tmp:   u8[:],
    tmp16: u16[:],
    hor:   u16[:],
    sumsq: i32[:],
    sum:   i32[:],
    d0:    i32[:],
    d1:    i32[:],
) = "ktv_av1_fm_tile_done";
extern fn ktv_av1_fm_wait_job(id: i64, gen: i64) -> i32 = "ktv_av1_fm_wait_job";
extern fn ktv_av1_fm_wait_or_pop(id: i64, gen: i64, out4: i32[:]) -> i32 = "ktv_av1_fm_wait_or_pop";

const AV1_FM_MAX_JOBS: i64 = 4;
const AV1_FM_SLOTS:    i64 = 18;

struct Av1FmJobMeta {
    mt_ctx_id:       i64    = -1,
    active:          bool   = false,
    gen:             i64    = 0,
    fm_slot:         i64    = -1,
    refresh_flags:   i32    = 0,
    refresh_context: bool   = false,
    ref_slots:       i32[7] = [-1; 7],
}

struct Av1FmDisplay {
    fm_slot:           i64  = -1,
    job_idx:           i64  = -1,
    job_gen:           i64  = 0,
    width:             i32  = 0,
    height:            i32  = 0,
    render_width:      i32  = 0,
    render_height:     i32  = 0,
    bit_depth:         i32  = 8,
    monochrome:        bool = false,
    ss_hor:            i32  = 1,
    ss_ver:            i32  = 1,
    matrix_coeffs:     i32  = 2,
    color_range:       i32  = 0,
    color_primaries:   i32  = 2,
    transfer_chars:    i32  = 2,
    chroma_sample_pos: i32  = 0,
    is_key:            bool = false,
}

struct Av1MtTileJob {
    quit:      bool = false,
    job_kind:  i32  = 0, // 0=tiles, 1=fused_pf, 2=tiles+fused_pf, 3=frame_mt_loop
    mt_ctx_id: i64  = -1,
    seq_gen:   i64  = 0,
}

struct Av1MtTileResult {
    seq_gen: i64  = 0,
    ok:      bool = false,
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
    meta_i32:     i32[>..] = [],
    in_cdf_u16:   u16[>..] = [],
    out_cdf_u16:  u16[>..] = [],
    // Cross-packet Frame-MT state (initialized lazily on first av1_mt_decode_packet_async call)
    fm_inited:       bool              = false,
    fm_workers_on:   bool              = false,
    fm_gen_ctr:      i64               = 0,
    fm_y_stride:     i64               = 0,
    fm_uv_stride:    i64               = 0,
    fm_cap_y:        i64               = 0,
    fm_cap_uv:       i64               = 0,
    fm_bd:           i32               = 0,
    fm_pool_y:       u8[>..]           = [],
    fm_pool_u:       u8[>..]           = [],
    fm_pool_v:       u8[>..]           = [],
    fm_pool_y16:     u16[>..]          = [],
    fm_pool_u16:     u16[>..]          = [],
    fm_pool_v16:     u16[>..]          = [],
    fm_slot_cdf:     u16[>..]          = [],
    fm_slot_refs:    i32[24]           = [0; 24],
    fm_dpb_slot:     i32[8]            = [-1; 8],
    fm_dpb_job:      i32[8]            = [-1; 8],
    fm_dpb_gen:      i64[8]            = [0; 8],
    fm_jobs:         Av1FmJobMeta[>..] = [],
    fm_disp_q:       Av1FmDisplay[>..] = [],
    fm_disp_head:    i64               = 0,
    fm_pkt_cap:      i64               = 0,
    fm_meta_cap:     i64               = 0,
    fm_actx_cap:     i64               = 0,
    fm_masks_cap:    i64               = 0,
    fm_cdef_cap:     i64               = 0,
    fm_lr_cap:       i64               = 0,
    fm_lvl_cap:      i64               = 0,
    fm_re_y_cap:     i64               = 0,
    fm_re_uv_cap:    i64               = 0,
    fm_post_cap_y:   i64               = 0,
    fm_post_cap_uv:  i64               = 0,
    fm_pre_cap_y:    i64               = 0,
    fm_pre_cap_uv:   i64               = 0,
    fm_j_pkt:        u8[>..]           = [],
    fm_j_meta:       i32[>..]          = [],
    fm_j_in_cdf:     u16[>..]          = [],
    fm_j_out_cdf:    u16[>..]          = [],
    fm_j_actx_y:     u8[>..]           = [],
    fm_j_actx_uv:    u8[>..]           = [],
    fm_j_lf_masks:   u16[>..]          = [],
    fm_j_lf_cdef:    u8[>..]           = [],
    fm_j_lr_units:   u8[>..]           = [],
    fm_j_cur_seg:    u8[>..]           = [],
    fm_j_prev_seg:   u8[>..]           = [],
    fm_j_lf_level:   u8[>..]           = [],
    fm_j_re_y:       u8[>..]           = [],
    fm_j_re_uv:      u8[>..]           = [],
    fm_j_rp_mv:      u32[>..]          = [],
    fm_j_rp_ref:     u8[>..]           = [],
    fm_j_post_y:     u8[>..]           = [],
    fm_j_post_u:     u8[>..]           = [],
    fm_j_post_v:     u8[>..]           = [],
    fm_j_post_y16:   u16[>..]          = [],
    fm_j_post_u16:   u16[>..]          = [],
    fm_j_post_v16:   u16[>..]          = [],
    fm_j_pre_y:      u8[>..]           = [],
    fm_j_pre_u:      u8[>..]           = [],
    fm_j_pre_v:      u8[>..]           = [],
    fm_j_pre_y16:    u16[>..]          = [],
    fm_j_pre_u16:    u16[>..]          = [],
    fm_j_pre_v16:    u16[>..]          = [],
    fm_helping:      bool              = false,
    fm_help_meta:    i32[>..]          = [],
    fm_help_in_cdf:  u16[>..]          = [],
    fm_help_out_cdf: u16[>..]          = [],
    fm_help_tile:    u8[>..]           = [],
}

inline fn mt_put_i32(buf: i32[:], pos: i64&, v: i32) {
    guard pos >= 0 && pos < buf.len else { return; }
    buf[pos] = v;
    pos += 1;
}

inline fn mt_get_i32(buf: const i32[:], pos: i64&) -> i32 {
    guard pos >= 0 && pos < buf.len else { return 0; }
    let v = buf[pos];
    pos += 1;
    return v;
}

inline fn mt_put_bool(buf: i32[:], pos: i64&, v: bool) {
    mt_put_i32(buf, pos, if v { 1 } else { 0 });
}

inline fn mt_get_bool(buf: const i32[:], pos: i64&) -> bool {
    return mt_get_i32(buf, pos) != 0;
}

inline fn mt_put_i64(buf: i32[:], pos: i64&, v: i64) {
    mt_put_i32(buf, pos, (v & 0xffffffff) as! i32);
    mt_put_i32(buf, pos, (v >> 32) as! i32);
}

inline fn mt_get_i64(buf: const i32[:], pos: i64&) -> i64 {
    let lo = (mt_get_i32(buf, pos) as! u32) as! i64;
    let hi = mt_get_i32(buf, pos) as! i64;
    return (hi << 32) | lo;
}

fn mt_pack_seq(buf: i32[:], pos: i64&, seq: const kometa_video::Av1SequenceHeader&) {
    mt_put_bool(buf, pos, seq.valid);
    mt_put_i32(buf, pos, seq.profile);
    mt_put_bool(buf, pos, seq.sb128);
    mt_put_bool(buf, pos, seq.filter_intra);
    mt_put_bool(buf, pos, seq.intra_edge_filter);
    mt_put_bool(buf, pos, seq.inter_intra);
    mt_put_bool(buf, pos, seq.masked_compound);
    mt_put_bool(buf, pos, seq.warped_motion);
    mt_put_bool(buf, pos, seq.dual_filter);
    mt_put_bool(buf, pos, seq.order_hint);
    mt_put_bool(buf, pos, seq.jnt_comp);
    mt_put_bool(buf, pos, seq.ref_frame_mvs);
    mt_put_i32(buf, pos, seq.screen_content_tools);
    mt_put_i32(buf, pos, seq.force_integer_mv);
    mt_put_i32(buf, pos, seq.order_hint_n_bits);
    mt_put_bool(buf, pos, seq.super_res);
    mt_put_bool(buf, pos, seq.cdef);
    mt_put_bool(buf, pos, seq.restoration);
    mt_put_i32(buf, pos, seq.bit_depth);
    mt_put_bool(buf, pos, seq.monochrome);
    mt_put_i32(buf, pos, seq.ss_hor);
    mt_put_i32(buf, pos, seq.ss_ver);
    mt_put_bool(buf, pos, seq.separate_uv_delta_q);
}

fn mt_unpack_seq(buf: const i32[:], pos: i64&, seq: kometa_video::Av1SequenceHeader&) {
    seq.valid = mt_get_bool(buf, pos);
    seq.profile = mt_get_i32(buf, pos);
    seq.sb128 = mt_get_bool(buf, pos);
    seq.filter_intra = mt_get_bool(buf, pos);
    seq.intra_edge_filter = mt_get_bool(buf, pos);
    seq.inter_intra = mt_get_bool(buf, pos);
    seq.masked_compound = mt_get_bool(buf, pos);
    seq.warped_motion = mt_get_bool(buf, pos);
    seq.dual_filter = mt_get_bool(buf, pos);
    seq.order_hint = mt_get_bool(buf, pos);
    seq.jnt_comp = mt_get_bool(buf, pos);
    seq.ref_frame_mvs = mt_get_bool(buf, pos);
    seq.screen_content_tools = mt_get_i32(buf, pos);
    seq.force_integer_mv = mt_get_i32(buf, pos);
    seq.order_hint_n_bits = mt_get_i32(buf, pos);
    seq.super_res = mt_get_bool(buf, pos);
    seq.cdef = mt_get_bool(buf, pos);
    seq.restoration = mt_get_bool(buf, pos);
    seq.bit_depth = mt_get_i32(buf, pos);
    seq.monochrome = mt_get_bool(buf, pos);
    seq.ss_hor = mt_get_i32(buf, pos);
    seq.ss_ver = mt_get_i32(buf, pos);
    seq.separate_uv_delta_q = mt_get_bool(buf, pos);
}

fn mt_pack_hdr_core(buf: i32[:], pos: i64&, hdr: const kometa_video::Av1FrameHeader&) {
    mt_put_i32(buf, pos, hdr.frame_type);
    mt_put_bool(buf, pos, hdr.disable_cdf_update);
    mt_put_bool(buf, pos, hdr.allow_screen_content_tools);
    mt_put_bool(buf, pos, hdr.force_integer_mv);
    mt_put_i32(buf, pos, hdr.frame_offset);
    mt_put_i32(buf, pos, hdr.refresh_frame_flags as! i32);
    mt_put_bool(buf, pos, hdr.allow_intrabc);
    for i in 7 { mt_put_i32(buf, pos, hdr.refidx[i]); }
    mt_put_i32(buf, pos, hdr.width[0]);
    mt_put_i32(buf, pos, hdr.width[1]);
    mt_put_i32(buf, pos, hdr.height);
    mt_put_bool(buf, pos, hdr.superres_enabled);
    mt_put_i32(buf, pos, hdr.superres_denom);
    mt_put_bool(buf, pos, hdr.hp);
    mt_put_i32(buf, pos, hdr.subpel_filter_mode);
    mt_put_bool(buf, pos, hdr.switchable_motion_mode);
    mt_put_bool(buf, pos, hdr.use_ref_frame_mvs);
    mt_put_bool(buf, pos, hdr.refresh_context);
    mt_put_bool(buf, pos, hdr.delta_q_present);
    mt_put_i32(buf, pos, hdr.delta_q_res_log2);
    mt_put_bool(buf, pos, hdr.delta_lf_present);
    mt_put_i32(buf, pos, hdr.delta_lf_res_log2);
    mt_put_bool(buf, pos, hdr.delta_lf_multi);
    mt_put_bool(buf, pos, hdr.all_lossless);
    mt_put_i32(buf, pos, hdr.txfm_mode);
    mt_put_bool(buf, pos, hdr.switchable_comp_refs);
    mt_put_bool(buf, pos, hdr.skip_mode_allowed);
    mt_put_bool(buf, pos, hdr.skip_mode_enabled);
    mt_put_i32(buf, pos, hdr.skip_mode_refs[0]);
    mt_put_i32(buf, pos, hdr.skip_mode_refs[1]);
    mt_put_bool(buf, pos, hdr.warp_motion);
    mt_put_bool(buf, pos, hdr.reduced_txtp_set);
    mt_put_i32(buf, pos, hdr.tiling.cols);
    mt_put_i32(buf, pos, hdr.tiling.rows);
    mt_put_i32(buf, pos, hdr.tiling.context_update);
    for i in 0..kometa_video::av1_imin(65, hdr.tiling.cols + 1) { mt_put_i32(buf, pos, hdr.tiling.col_start_sb[i]); }
    for i in 0..kometa_video::av1_imin(65, hdr.tiling.rows + 1) { mt_put_i32(buf, pos, hdr.tiling.row_start_sb[i]); }
}

fn mt_unpack_hdr_core(buf: const i32[:], pos: i64&, hdr: kometa_video::Av1FrameHeader&) {
    hdr.frame_type = mt_get_i32(buf, pos);
    hdr.disable_cdf_update = mt_get_bool(buf, pos);
    hdr.allow_screen_content_tools = mt_get_bool(buf, pos);
    hdr.force_integer_mv = mt_get_bool(buf, pos);
    hdr.frame_offset = mt_get_i32(buf, pos);
    hdr.refresh_frame_flags = mt_get_i32(buf, pos) as! u32;
    hdr.allow_intrabc = mt_get_bool(buf, pos);
    for i in 7 { hdr.refidx[i] = mt_get_i32(buf, pos); }
    hdr.width[0] = mt_get_i32(buf, pos);
    hdr.width[1] = mt_get_i32(buf, pos);
    hdr.height = mt_get_i32(buf, pos);
    hdr.superres_enabled = mt_get_bool(buf, pos);
    hdr.superres_denom = mt_get_i32(buf, pos);
    hdr.hp = mt_get_bool(buf, pos);
    hdr.subpel_filter_mode = mt_get_i32(buf, pos);
    hdr.switchable_motion_mode = mt_get_bool(buf, pos);
    hdr.use_ref_frame_mvs = mt_get_bool(buf, pos);
    hdr.refresh_context = mt_get_bool(buf, pos);
    hdr.delta_q_present = mt_get_bool(buf, pos);
    hdr.delta_q_res_log2 = mt_get_i32(buf, pos);
    hdr.delta_lf_present = mt_get_bool(buf, pos);
    hdr.delta_lf_res_log2 = mt_get_i32(buf, pos);
    hdr.delta_lf_multi = mt_get_bool(buf, pos);
    hdr.all_lossless = mt_get_bool(buf, pos);
    hdr.txfm_mode = mt_get_i32(buf, pos);
    hdr.switchable_comp_refs = mt_get_bool(buf, pos);
    hdr.skip_mode_allowed = mt_get_bool(buf, pos);
    hdr.skip_mode_enabled = mt_get_bool(buf, pos);
    hdr.skip_mode_refs[0] = mt_get_i32(buf, pos);
    hdr.skip_mode_refs[1] = mt_get_i32(buf, pos);
    hdr.warp_motion = mt_get_bool(buf, pos);
    hdr.reduced_txtp_set = mt_get_bool(buf, pos);
    hdr.tiling.cols = mt_get_i32(buf, pos);
    hdr.tiling.rows = mt_get_i32(buf, pos);
    hdr.tiling.context_update = mt_get_i32(buf, pos);
    for i in 0..kometa_video::av1_imin(65, hdr.tiling.cols + 1) { hdr.tiling.col_start_sb[i] = mt_get_i32(buf, pos); }
    for i in 0..kometa_video::av1_imin(65, hdr.tiling.rows + 1) { hdr.tiling.row_start_sb[i] = mt_get_i32(buf, pos); }
}

fn mt_pack_hdr_sub(buf: i32[:], pos: i64&, hdr: const kometa_video::Av1FrameHeader&) {
    mt_put_i32(buf, pos, hdr.quant.yac);
    mt_put_i32(buf, pos, hdr.quant.ydc_delta);
    mt_put_i32(buf, pos, hdr.quant.udc_delta);
    mt_put_i32(buf, pos, hdr.quant.uac_delta);
    mt_put_i32(buf, pos, hdr.quant.vdc_delta);
    mt_put_i32(buf, pos, hdr.quant.vac_delta);
    mt_put_bool(buf, pos, hdr.quant.qm);
    mt_put_i32(buf, pos, hdr.quant.qm_y);
    mt_put_i32(buf, pos, hdr.quant.qm_u);
    mt_put_i32(buf, pos, hdr.quant.qm_v);
    mt_put_bool(buf, pos, hdr.seg.enabled);
    mt_put_bool(buf, pos, hdr.seg.update_map);
    mt_put_bool(buf, pos, hdr.seg.temporal);
    mt_put_bool(buf, pos, hdr.seg.update_data);
    mt_put_i32(buf, pos, hdr.seg.seg_data.last_active_segid);
    mt_put_bool(buf, pos, hdr.seg.seg_data.preskip);
    for i in 8 {
        mt_put_i32(buf, pos, hdr.seg.qidx[i]);
        mt_put_bool(buf, pos, hdr.seg.lossless[i]);
        mt_put_i32(buf, pos, hdr.seg.seg_data.d[i].delta_q);
        mt_put_i32(buf, pos, hdr.seg.seg_data.d[i].delta_lf_y_v);
        mt_put_i32(buf, pos, hdr.seg.seg_data.d[i].delta_lf_y_h);
        mt_put_i32(buf, pos, hdr.seg.seg_data.d[i].delta_lf_u);
        mt_put_i32(buf, pos, hdr.seg.seg_data.d[i].delta_lf_v);
        mt_put_i32(buf, pos, hdr.seg.seg_data.d[i].ref_frame);
        mt_put_bool(buf, pos, hdr.seg.seg_data.d[i].skip);
        mt_put_bool(buf, pos, hdr.seg.seg_data.d[i].globalmv);
    }
    mt_put_i32(buf, pos, hdr.lf.level_y[0]);
    mt_put_i32(buf, pos, hdr.lf.level_y[1]);
    mt_put_i32(buf, pos, hdr.lf.level_u);
    mt_put_i32(buf, pos, hdr.lf.level_v);
    mt_put_i32(buf, pos, hdr.lf.sharpness);
    mt_put_bool(buf, pos, hdr.lf.mode_ref_delta_enabled);
    mt_put_bool(buf, pos, hdr.lf.mode_ref_delta_update);
    for i in 8 { mt_put_i32(buf, pos, hdr.lf.mode_ref_deltas.ref_delta[i]); }
    mt_put_i32(buf, pos, hdr.lf.mode_ref_deltas.mode_delta[0]);
    mt_put_i32(buf, pos, hdr.lf.mode_ref_deltas.mode_delta[1]);
    mt_put_i32(buf, pos, hdr.cdef.damping);
    mt_put_i32(buf, pos, hdr.cdef.n_bits);
    for i in 8 {
        mt_put_i32(buf, pos, hdr.cdef.y_strength[i]);
        mt_put_i32(buf, pos, hdr.cdef.uv_strength[i]);
    }
    for i in 3 { mt_put_i32(buf, pos, hdr.lr.rest_type[i]); }
    mt_put_i32(buf, pos, hdr.lr.unit_size[0]);
    mt_put_i32(buf, pos, hdr.lr.unit_size[1]);
    for i in 7 {
        mt_put_i32(buf, pos, hdr.gmv[i].wm_type);
        for k in 6 { mt_put_i32(buf, pos, hdr.gmv[i].matrix[k]); }
        mt_put_i32(buf, pos, hdr.gmv[i].alpha);
        mt_put_i32(buf, pos, hdr.gmv[i].beta);
        mt_put_i32(buf, pos, hdr.gmv[i].gamma);
        mt_put_i32(buf, pos, hdr.gmv[i].delta);
    }
}

fn mt_unpack_hdr_sub(buf: const i32[:], pos: i64&, hdr: kometa_video::Av1FrameHeader&) {
    hdr.quant.yac = mt_get_i32(buf, pos);
    hdr.quant.ydc_delta = mt_get_i32(buf, pos);
    hdr.quant.udc_delta = mt_get_i32(buf, pos);
    hdr.quant.uac_delta = mt_get_i32(buf, pos);
    hdr.quant.vdc_delta = mt_get_i32(buf, pos);
    hdr.quant.vac_delta = mt_get_i32(buf, pos);
    hdr.quant.qm = mt_get_bool(buf, pos);
    hdr.quant.qm_y = mt_get_i32(buf, pos);
    hdr.quant.qm_u = mt_get_i32(buf, pos);
    hdr.quant.qm_v = mt_get_i32(buf, pos);
    hdr.seg.enabled = mt_get_bool(buf, pos);
    hdr.seg.update_map = mt_get_bool(buf, pos);
    hdr.seg.temporal = mt_get_bool(buf, pos);
    hdr.seg.update_data = mt_get_bool(buf, pos);
    hdr.seg.seg_data.last_active_segid = mt_get_i32(buf, pos);
    hdr.seg.seg_data.preskip = mt_get_bool(buf, pos);
    for i in 8 {
        hdr.seg.qidx[i] = mt_get_i32(buf, pos);
        hdr.seg.lossless[i] = mt_get_bool(buf, pos);
        hdr.seg.seg_data.d[i].delta_q = mt_get_i32(buf, pos);
        hdr.seg.seg_data.d[i].delta_lf_y_v = mt_get_i32(buf, pos);
        hdr.seg.seg_data.d[i].delta_lf_y_h = mt_get_i32(buf, pos);
        hdr.seg.seg_data.d[i].delta_lf_u = mt_get_i32(buf, pos);
        hdr.seg.seg_data.d[i].delta_lf_v = mt_get_i32(buf, pos);
        hdr.seg.seg_data.d[i].ref_frame = mt_get_i32(buf, pos);
        hdr.seg.seg_data.d[i].skip = mt_get_bool(buf, pos);
        hdr.seg.seg_data.d[i].globalmv = mt_get_bool(buf, pos);
    }
    hdr.lf.level_y[0] = mt_get_i32(buf, pos);
    hdr.lf.level_y[1] = mt_get_i32(buf, pos);
    hdr.lf.level_u = mt_get_i32(buf, pos);
    hdr.lf.level_v = mt_get_i32(buf, pos);
    hdr.lf.sharpness = mt_get_i32(buf, pos);
    hdr.lf.mode_ref_delta_enabled = mt_get_bool(buf, pos);
    hdr.lf.mode_ref_delta_update = mt_get_bool(buf, pos);
    for i in 8 { hdr.lf.mode_ref_deltas.ref_delta[i] = mt_get_i32(buf, pos); }
    hdr.lf.mode_ref_deltas.mode_delta[0] = mt_get_i32(buf, pos);
    hdr.lf.mode_ref_deltas.mode_delta[1] = mt_get_i32(buf, pos);
    hdr.cdef.damping = mt_get_i32(buf, pos);
    hdr.cdef.n_bits = mt_get_i32(buf, pos);
    for i in 8 {
        hdr.cdef.y_strength[i] = mt_get_i32(buf, pos);
        hdr.cdef.uv_strength[i] = mt_get_i32(buf, pos);
    }
    for i in 3 { hdr.lr.rest_type[i] = mt_get_i32(buf, pos); }
    hdr.lr.unit_size[0] = mt_get_i32(buf, pos);
    hdr.lr.unit_size[1] = mt_get_i32(buf, pos);
    for i in 7 {
        hdr.gmv[i].wm_type = mt_get_i32(buf, pos);
        for k in 6 { hdr.gmv[i].matrix[k] = mt_get_i32(buf, pos); }
        hdr.gmv[i].alpha = mt_get_i32(buf, pos);
        hdr.gmv[i].beta = mt_get_i32(buf, pos);
        hdr.gmv[i].gamma = mt_get_i32(buf, pos);
        hdr.gmv[i].delta = mt_get_i32(buf, pos);
    }
}

fn mt_pack_work_rf(
    buf: i32[:],
    pos: i64&,
    dec: const kometa_video::Av1Decoder&,
    w:   const kometa_video::Av1TileWork&,
    rf:  const kometa_video::Av1RefMvFrame&,
) {
    for i in 10 {
        mt_put_bool(buf, pos, dec.pool_refs[i].valid);
        mt_put_i32(buf, pos, dec.pool_refs[i].width);
        mt_put_i32(buf, pos, dec.pool_refs[i].height);
    }
    mt_put_i64(buf, pos, w.y_stride);
    mt_put_i64(buf, pos, w.uv_stride);
    mt_put_i64(buf, pos, w.slot_cap_y);
    mt_put_i64(buf, pos, w.slot_cap_uv);
    mt_put_i32(buf, pos, w.restore_planes);
    mt_put_i32(buf, pos, w.lf_sharpness);
    mt_put_bool(buf, pos, w.prev_seg.len > 0);
    mt_put_i64(buf, pos, w.cur_seg.len);
    for i in 64 {
        mt_put_i32(buf, pos, w.lf_lut.e[i]);
        mt_put_i32(buf, pos, w.lf_lut.i[i]);
        mt_put_i32(buf, pos, w.jnt_weights[i]);
    }
    for i in 128 {
        let b = i * 4;
        let v: u32 = w.lflvl_frame[b] | ((w.lflvl_frame[b + 1] as! u32) << 8) |
                     ((w.lflvl_frame[b + 2] as! u32) << 16) | ((w.lflvl_frame[b + 3] as! u32) << 24);
        mt_put_i32(buf, pos, v as! i32);
    }
    for i in 48 { mt_put_i32(buf, pos, w.dq_frame[i]); }
    for i in 7 {
        mt_put_bool(buf, pos, w.gmv_warp_allow[i]);
        mt_put_i32(buf, pos, w.ref_scale_x[i]);
        mt_put_i32(buf, pos, w.ref_step_x[i]);
        mt_put_i32(buf, pos, w.ref_scale_y[i]);
        mt_put_i32(buf, pos, w.ref_step_y[i]);
        mt_put_i32(buf, pos, w.ref_poc[i]);
        mt_put_i32(buf, pos, w.ref_slot[i]);
    }
    mt_put_bool(buf, pos, rf.use_ref_frame_mvs);
    mt_put_bool(buf, pos, rf.hp);
    mt_put_bool(buf, pos, rf.force_integer_mv);
    mt_put_i32(buf, pos, rf.n_mfmvs);
    mt_put_i32(buf, pos, rf.cur_rp_slot);
    mt_put_i64(buf, pos, rf.rp_stride);
    mt_put_i64(buf, pos, rf.rp_frame_len);
    for i in 7 {
        mt_put_i32(buf, pos, rf.sign_bias[i]);
        mt_put_i32(buf, pos, rf.mfmv_sign[i]);
        mt_put_i32(buf, pos, rf.pocdiff[i]);
        mt_put_i32(buf, pos, rf.ref_rp_slot[i]);
    }
    for i in 3 {
        mt_put_i32(buf, pos, rf.mfmv_ref[i]);
        mt_put_i32(buf, pos, rf.mfmv_ref2cur[i]);
    }
    for i in 21 { mt_put_i32(buf, pos, rf.mfmv_ref2ref[i]); }
}

fn mt_unpack_work_rf(
    buf:     const i32[:],
    pos:     i64&,
    dec:     kometa_video::Av1Decoder&,
    lw:      kometa_video::Av1TileWork&,
    lrf:     kometa_video::Av1RefMvFrame&,
    has_ps:  bool&,
    seg_len: i64&,
) {
    for i in 10 {
        dec.pool_refs[i].valid = mt_get_bool(buf, pos);
        dec.pool_refs[i].width = mt_get_i32(buf, pos);
        dec.pool_refs[i].height = mt_get_i32(buf, pos);
    }
    lw.y_stride = mt_get_i64(buf, pos);
    lw.uv_stride = mt_get_i64(buf, pos);
    lw.slot_cap_y = mt_get_i64(buf, pos);
    lw.slot_cap_uv = mt_get_i64(buf, pos);
    lw.restore_planes = mt_get_i32(buf, pos);
    lw.lf_sharpness = mt_get_i32(buf, pos);
    has_ps = mt_get_bool(buf, pos);
    seg_len = mt_get_i64(buf, pos);
    for i in 64 {
        lw.lf_lut.e[i] = mt_get_i32(buf, pos) as! u8;
        lw.lf_lut.i[i] = mt_get_i32(buf, pos) as! u8;
        lw.jnt_weights[i] = mt_get_i32(buf, pos);
    }
    for i in 128 {
        let v = mt_get_i32(buf, pos) as! u32;
        let b = i * 4;
        lw.lflvl_frame[b] = (v & 0xff) as! u8;
        lw.lflvl_frame[b + 1] = ((v >> 8) & 0xff) as! u8;
        lw.lflvl_frame[b + 2] = ((v >> 16) & 0xff) as! u8;
        lw.lflvl_frame[b + 3] = ((v >> 24) & 0xff) as! u8;
    }
    for i in 48 { lw.dq_frame[i] = mt_get_i32(buf, pos) as! u16; }
    for i in 7 {
        lw.gmv_warp_allow[i] = mt_get_bool(buf, pos);
        lw.ref_scale_x[i] = mt_get_i32(buf, pos);
        lw.ref_step_x[i] = mt_get_i32(buf, pos);
        lw.ref_scale_y[i] = mt_get_i32(buf, pos);
        lw.ref_step_y[i] = mt_get_i32(buf, pos);
        lw.ref_poc[i] = mt_get_i32(buf, pos);
        lw.ref_slot[i] = mt_get_i32(buf, pos);
    }
    lrf.use_ref_frame_mvs = mt_get_bool(buf, pos);
    lrf.hp = mt_get_bool(buf, pos);
    lrf.force_integer_mv = mt_get_bool(buf, pos);
    lrf.n_mfmvs = mt_get_i32(buf, pos);
    lrf.cur_rp_slot = mt_get_i32(buf, pos);
    lrf.rp_stride = mt_get_i64(buf, pos);
    lrf.rp_frame_len = mt_get_i64(buf, pos);
    for i in 7 {
        lrf.sign_bias[i] = mt_get_i32(buf, pos) as! u8;
        lrf.mfmv_sign[i] = mt_get_i32(buf, pos) as! u8;
        lrf.pocdiff[i] = mt_get_i32(buf, pos) as! i8;
        lrf.ref_rp_slot[i] = mt_get_i32(buf, pos);
    }
    for i in 3 {
        lrf.mfmv_ref[i] = mt_get_i32(buf, pos) as! u8;
        lrf.mfmv_ref2cur[i] = mt_get_i32(buf, pos) as! i8;
    }
    for i in 21 { lrf.mfmv_ref2ref[i] = mt_get_i32(buf, pos) as! u8; }
}

fn mt_pack_frame_meta(
    buf: i32[:],
    dec: const kometa_video::Av1Decoder&,
    w:   const kometa_video::Av1TileWork&,
    rf:  const kometa_video::Av1RefMvFrame&,
    nt:  i64,
) {
    var pos: i64 = 1; // slot 0 holds tile_base
    mt_pack_seq(buf, pos, dec.seq);
    mt_pack_hdr_core(buf, pos, dec.hdr);
    mt_pack_hdr_sub(buf, pos, dec.hdr);
    mt_pack_work_rf(buf, pos, dec, w, rf);
    guard pos < buf.len else { return; }
    buf[0] = pos as! i32;
    let hdr = dec.hdr;
    for tr in 0..hdr.tiling.rows {
        let row_sb_start = hdr.tiling.row_start_sb[tr];
        let row_sb_end = hdr.tiling.row_start_sb[tr + 1];
        let r0 = row_sb_start << w.sb_shift;
        let r1 = kometa_video::av1_imin(row_sb_end << w.sb_shift, w.bh);
        for tc in 0..hdr.tiling.cols {
            let tidx = (tr as! i64) * hdr.tiling.cols + tc;
            guard tidx < nt else { continue; }
            let col_sb_start = hdr.tiling.col_start_sb[tc];
            let col_sb_end = hdr.tiling.col_start_sb[tc + 1];
            let c0 = col_sb_start << w.sb_shift;
            let c1 = kometa_video::av1_imin(col_sb_end << w.sb_shift, w.bw);
            mt_put_i32(buf, pos, tr);
            mt_put_i32(buf, pos, tc);
            mt_put_i32(buf, pos, c0);
            mt_put_i32(buf, pos, c1);
            mt_put_i32(buf, pos, r0);
            mt_put_i32(buf, pos, r1);
            mt_put_i64(buf, pos, w.ts[tidx].data_start);
            mt_put_i64(buf, pos, w.ts[tidx].data_end);
        }
    }
}

fn mt_zero_u8(buf: u8[:], start: i64, cnt: i64) {
    guard start >= 0 && cnt > 0 && start + cnt <= buf.len else { return; }
    kometa_video::simd_zero_u8(buf[start..(start + cnt)]);
}

fn mt_zero_u8_rect(buf: u8[:], stride: i64, x0: i32, y0: i32, w: i32, h: i32) {
    guard x0 >= 0 && y0 >= 0 && w > 0 && h > 0 && stride >= x0 + w else { return; }
    for r in 0..h {
        mt_zero_u8(buf, (y0 + r) * stride + x0, w);
    }
}

fn mt_worker_ensure_zc_pools(lw: kometa_video::Av1TileWork&, bd: i32) {
    if bd > 8 {
        if lw.zc_tmp16.len < 25600 { lw.zc_tmp16.resize(25600, 0); }
        if lw.zc_top_y16.len < lw.y_stride { lw.zc_top_y16.resize(lw.y_stride, 0); }
        if lw.uv_stride > 0 && lw.zc_top_u16.len < lw.uv_stride {
            lw.zc_top_u16.resize(lw.uv_stride, 0);
            lw.zc_top_v16.resize(lw.uv_stride, 0);
        }
        return;
    }
    if lw.zc_tmp.len < 25600 { lw.zc_tmp.resize(25600, 0); }
    if lw.zc_top_y.len < lw.y_stride { lw.zc_top_y.resize(lw.y_stride, 0); }
    if lw.uv_stride > 0 && lw.zc_top_u.len < lw.uv_stride {
        lw.zc_top_u.resize(lw.uv_stride, 0);
        lw.zc_top_v.resize(lw.uv_stride, 0);
    }
}

fn mt_worker_ensure_std_pools(lw: kometa_video::Av1TileWork&, bd: i32) {
    if bd > 8 {
        if lw.pool_y16.len < lw.slot_cap_y { lw.pool_y16.resize(lw.slot_cap_y, 0); }
        if lw.slot_cap_uv > 0 && lw.pool_u16.len < lw.slot_cap_uv {
            lw.pool_u16.resize(lw.slot_cap_uv, 0);
            lw.pool_v16.resize(lw.slot_cap_uv, 0);
        }
        return;
    }
    if lw.pool_y.len < lw.slot_cap_y { lw.pool_y.resize(lw.slot_cap_y, 0); }
    if lw.slot_cap_uv > 0 && lw.pool_u.len < lw.slot_cap_uv {
        lw.pool_u.resize(lw.slot_cap_uv, 0);
        lw.pool_v.resize(lw.slot_cap_uv, 0);
    }
}

fn mt_worker_ensure_pools(lw: kometa_video::Av1TileWork&, bd: i32) {
    lw.cur_slot = 0;
    lw.sr_slot = 0;
    if lw.mt_zc {
        mt_worker_ensure_zc_pools(lw, bd);
        return;
    }
    mt_worker_ensure_std_pools(lw, bd);
}

fn mt_worker_ensure_refmv(lrf: kometa_video::Av1RefMvFrame&, dec: const kometa_video::Av1Decoder&) {
    lrf.iw4 = dec.hdr.width[0] >> 2;
    lrf.ih4 = dec.hdr.height >> 2;
    lrf.iw8 = (lrf.iw4 + 1) >> 1;
    lrf.ih8 = (lrf.ih4 + 1) >> 1;
    lrf.sbsz = if dec.seq.sb128 { 32 } else { 16 };
    let r_stride: i64 = (lrf.iw4 + 7) & ~7;
    lrf.r_stride = r_stride;
    let need_r = 37 * r_stride;
    if lrf.r.len < need_r {
        lrf.r.resize(need_r, kometa_video::Av1RefMvBlock { mv0: kometa_video::av1_mv_zero(), mv1: kometa_video::av1_mv_zero(), ref0: 0, ref1: -1, bs: 0, mf: 0 });
    }
    let need_proj = 16 * lrf.rp_stride;
    if lrf.rp_proj.len < need_proj {
        lrf.rp_proj.resize(need_proj, kometa_video::Av1TempMvBlock { mv: kometa_video::av1_mv_invalid(), ref_idx: 0 });
    }
    if lrf.rp_frame_len > 0 && lrf.rp_pool_mv.len < 9 * lrf.rp_frame_len {
        lrf.rp_pool_mv.resize(9 * lrf.rp_frame_len, 0);
        lrf.rp_pool_ref.resize(9 * lrf.rp_frame_len, 0);
    }
}

fn mt_worker_ensure_bufs(
    lw:  kometa_video::Av1TileWork&,
    lrf: kometa_video::Av1RefMvFrame&,
    dec: const kometa_video::Av1Decoder&,
) {
    lw.bd = dec.seq.bit_depth;
    kometa_video::av1_dec_set_frame_dims(lw, dec.seq, dec.hdr);
    let n_actx = (dec.hdr.tiling.rows as! i64) * lw.sb128w;
    if lw.a_ctx.len < n_actx { lw.a_ctx.resize(n_actx, kometa_video::Av1BlockCtx {}); }
    let n_lf = (lw.sb128w as! i64) * lw.sb128h;
    if lw.lf_masks.len < n_lf { lw.lf_masks.resize(n_lf, kometa_video::Av1Filter {}); }
    let n_lr = (lw.sb128h as! i64) * lw.sr_sb128w;
    if lw.lr_masks.len < n_lr { lw.lr_masks.resize(n_lr, kometa_video::Av1Restoration {}); }
    let need_lvl = lw.b4_stride * lw.sb128h * 32 * 4;
    if lw.lf_level.len < need_lvl { lw.lf_level.resize(need_lvl, 0); }
    let align_h = (lw.bh + 31) & ~31;
    let need_re_y = align_h * dec.hdr.tiling.cols;
    if lw.tx_lpf_re_y.len < need_re_y { lw.tx_lpf_re_y.resize(need_re_y, 2); }
    let need_re_uv = (align_h >> (lw.ss_ver as! u32)) * dec.hdr.tiling.cols;
    if lw.tx_lpf_re_uv.len < need_re_uv { lw.tx_lpf_re_uv.resize(need_re_uv, 1); }
    mt_worker_ensure_pools(lw, dec.seq.bit_depth);
    mt_worker_ensure_refmv(lrf, dec);
}

fn mt_worker_clear_lr_sbs(
    lw:   kometa_video::Av1TileWork&,
    hdr:  const kometa_video::Av1FrameHeader&,
    sbx0: i64, sbx1: i64, sby0: i64, sby1: i64,
) {
    let sent = kometa_video::Av1LrUnit { rest_type: 255 };
    let is_sr = hdr.width[0] != hdr.width[1];
    let lrx0: i64 = if is_sr { 0 } else { sbx0 };
    let lrx1: i64 = if is_sr { lw.sr_sb128w } else { sbx1 };
    let lrw:  i64 = lw.sr_sb128w;
    for sy in sby0..sby1 {
        for sx in lrx0..lrx1 {
            let idx = sy * lrw + sx;
            if idx >= 0 && idx < lw.lr_masks.len {
                for k in 12 { lw.lr_masks[idx].lr[k] = sent; }
            }
        }
    }
}

fn mt_worker_clear_tile_sbs(
    lw:  kometa_video::Av1TileWork&,
    ts:  const kometa_video::Av1TileState&,
    hdr: const kometa_video::Av1FrameHeader&,
) {
    let sbx0:  i64 = ts.col_start >> 5;
    let sbx1:  i64 = (ts.col_end + 31) >> 5;
    let sby0:  i64 = ts.row_start >> 5;
    let sby1:  i64 = (ts.row_end + 31) >> 5;
    let sbw64: i64 = lw.sb128w;
    for sy in sby0..sby1 {
        for sx in sbx0..sbx1 {
            let idx = sy * sbw64 + sx;
            if idx >= 0 && idx < lw.lf_masks.len { lw.lf_masks[idx] = kometa_video::Av1Filter {}; }
        }
    }
    if lw.restore_planes != 0 {
        mt_worker_clear_lr_sbs(lw, hdr, sbx0, sbx1, sby0, sby1);
    }
}

fn mt_worker_setup_seg(
    lw:           kometa_video::Av1TileWork&,
    mt_ctx_id:    i64,
    ts:           const kometa_video::Av1TileState&,
    hdr:          const kometa_video::Av1FrameHeader&,
    has_prev_seg: bool,
    seg_len:      i64,
) {
    let mi_w = ts.col_end - ts.col_start;
    let mi_h = ts.row_end - ts.row_start;
    if has_prev_seg && seg_len > 0 {
        if lw.prev_seg.len < seg_len { lw.prev_seg.resize(seg_len, 0); }
        ktv_av1_mt_pull_seg_u8(mt_ctx_id, lw.prev_seg[..], ts.col_start, ts.row_start, mi_w, mi_h);
    } else {
        lw.prev_seg.clear();
    }
    if !hdr.seg.enabled || seg_len <= 0 {
        lw.cur_seg.clear();
        return;
    }
    if lw.cur_seg.len < seg_len { lw.cur_seg.resize(seg_len, 0); }
    if !hdr.seg.update_map && has_prev_seg {
        ktv_av1_mt_pull_seg_u8(mt_ctx_id, lw.cur_seg[..], ts.col_start, ts.row_start, mi_w, mi_h);
    } else {
        mt_zero_u8_rect(lw.cur_seg[..], lw.b4_stride, ts.col_start, ts.row_start, mi_w, mi_h);
    }
}

fn mt_worker_pull_tmv(
    lrf:       kometa_video::Av1RefMvFrame&,
    mt_ctx_id: i64,
    ts:        const kometa_video::Av1TileState&,
) {
    guard lrf.use_ref_frame_mvs && lrf.n_mfmvs > 0 && lrf.rp_frame_len > 0 else { return; }
    var rslots: u8[3] = [0; 3];
    for n in 0..lrf.n_mfmvs {
        let ri = lrf.mfmv_ref[n] as! i64;
        let s = if ri >= 0 && ri < 7 { lrf.ref_rp_slot[ri] } else { -1 };
        rslots[n] = if s >= 0 && s < 8 { s as! u8 } else { 255 };
    }
    ktv_av1_mt_pull_tmv_tile(
        mt_ctx_id, lrf.rp_pool_mv[..], lrf.rp_pool_ref[..], rslots[..], lrf.n_mfmvs,
        ts.col_start >> 1, ts.col_end >> 1, ts.row_start >> 1, ts.row_end >> 1,
    );
}

fn mt_init_tile_state_for_tile(
    w:          const kometa_video::Av1TileWork&,
    ts:         kometa_video::Av1TileState&,
    hdr:        const kometa_video::Av1FrameHeader&,
    tile_bytes: const u8[:],
) {
    ts.last_qidx = hdr.quant.yac;
    ts.last_dlf = [0; 4];
    ts.last_dlf_u32 = 0;
    ts.use_frame_dq = true;
    ts.use_frame_lf = true;
    kometa_video::av1_msac_init(ts.msac, tile_bytes, hdr.disable_cdf_update);
    for p in 3 {
        if ((w.restore_planes >> (p as! u32)) & 1) == 0 { continue; }
        ts.lr_ref[p] = kometa_video::Av1LrUnit {
            rest_type:   0,
            filter_h:    [3, -7, 15],
            filter_v:    [3, -7, 15],
            sgr_weights: [-32, 31],
        };
    }
}

fn mt_commit_tile_pixels(lw: const kometa_video::Av1TileWork&, mt_ctx_id: i64, ts: const kometa_video::Av1TileState&, bd: i32) {
    let pw = kometa_video::av1_imin(ts.col_end * 4, lw.w4 * 4) - ts.col_start * 4;
    let ph = kometa_video::av1_imin(ts.row_end * 4, lw.h4 * 4) - ts.row_start * 4;
    guard pw > 0 && ph > 0 else { return; }
    let px0: i64 = ts.col_start * 4;
    let py0: i64 = ts.row_start * 4;
    let cpx0 = px0 >> (lw.ss_hor as! u32);
    let cpy0 = py0 >> (lw.ss_ver as! u32);
    let cpw = (pw + lw.ss_hor) >> (lw.ss_hor as! u32);
    let cph = (ph + lw.ss_ver) >> (lw.ss_ver as! u32);
    if bd > 8 {
        ktv_av1_mt_commit_tile_rect_u16(mt_ctx_id, 0, lw.pool_y16[..], 0, lw.y_stride, px0, py0, pw, ph);
        if lw.has_chroma {
            ktv_av1_mt_commit_tile_rect_u16(mt_ctx_id, 1, lw.pool_u16[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
            ktv_av1_mt_commit_tile_rect_u16(mt_ctx_id, 2, lw.pool_v16[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
        }
        return;
    }
    ktv_av1_mt_commit_tile_rect_u8(mt_ctx_id, 0, lw.pool_y[..], 0, lw.y_stride, px0, py0, pw, ph);
    if lw.has_chroma {
        ktv_av1_mt_commit_tile_rect_u8(mt_ctx_id, 1, lw.pool_u[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
        ktv_av1_mt_commit_tile_rect_u8(mt_ctx_id, 2, lw.pool_v[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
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
        let sub0 = kometa_video::av1_imax(0, ts.col_start - sbx * 32);
        let sub1 = kometa_video::av1_imin(32, ts.col_end - sbx * 32);
        if sub1 > sub0 {
            ktv_av1_mt_commit_actx_slice(ctx_id, ts.row, sbx, sub0, sub1, lw.a_ctx[a_off].tx_lpf_y[..], lw.a_ctx[a_off].tx_lpf_uv[..]);
        }
    }
}

fn mt_commit_lr_sbs(
    ctx_id: i64,
    lw:     const kometa_video::Av1TileWork&,
    hdr:    const kometa_video::Av1FrameHeader&,
    sbx0:   i64, sbx1: i64, sby0: i64, sby1: i64,
) {
    let is_sr = hdr.width[0] != hdr.width[1];
    let lrx0: i64 = if is_sr { 0 } else { sbx0 };
    let lrx1: i64 = if is_sr { lw.sr_sb128w } else { sbx1 };
    let lrw:  i64 = lw.sr_sb128w;
    for sy in sby0..sby1 {
        for sx in lrx0..lrx1 {
            let idx = sy * lrw + sx;
            if idx >= 0 && idx < lw.lr_masks.len && mt_lr_sb_active(lw.lr_masks[idx]) {
                mt_commit_lr_sb_entry(ctx_id, idx, lw.lr_masks[idx]);
            }
        }
    }
}

fn mt_commit_sbs(
    ctx_id:       i64,
    lw:           const kometa_video::Av1TileWork&,
    hdr:          const kometa_video::Av1FrameHeader&,
    x0:           i32,
    y0:           i32,
    x1:           i32,
    y1:           i32,
    commit_lf_sb: bool,
) {
    let sbx0:  i64 = x0 >> 5;
    let sbx1:  i64 = (x1 + 31) >> 5;
    let sby0:  i64 = y0 >> 5;
    let sby1:  i64 = (y1 + 31) >> 5;
    let sbw64: i64 = lw.sb128w;
    if commit_lf_sb {
        for sy in sby0..sby1 {
            for sx in sbx0..sbx1 {
                let idx = sy * sbw64 + sx;
                if idx >= 0 && idx < lw.lf_masks.len {
                    ktv_av1_mt_commit_lf_sb(
                        ctx_id, idx,
                        lw.lf_masks[idx].filter_y[..], lw.lf_masks[idx].filter_uv[..],
                        lw.lf_masks[idx].noskip_mask[..],
                        lw.lf_masks[idx].cdef_idx[0], lw.lf_masks[idx].cdef_idx[1],
                        lw.lf_masks[idx].cdef_idx[2], lw.lf_masks[idx].cdef_idx[3],
                    );
                }
            }
        }
    }
    if lw.restore_planes != 0 {
        mt_commit_lr_sbs(ctx_id, lw, hdr, sbx0, sbx1, sby0, sby1);
    }
}

fn mt_commit_lf_tile_data(
    lw:        const kometa_video::Av1TileWork&,
    mt_ctx_id: i64,
    ts:        const kometa_video::Av1TileState&,
    hdr:       const kometa_video::Av1FrameHeader&,
    mi_w:      i32,
    mi_h:      i32,
) {
    guard hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0 else { return; }
    let lf_uv: i32 = if lw.has_chroma && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0) { 1 } else { 0 };
    ktv_av1_mt_commit_lf_level(mt_ctx_id, lw.lf_level[..], ts.col_start, ts.row_start, mi_w, mi_h, 0);
    if lw.has_chroma {
        let cx0 = ts.col_start >> (lw.ss_hor as! u32);
        let cx1 = (ts.col_end + lw.ss_hor) >> (lw.ss_hor as! u32);
        let cy0 = ts.row_start >> (lw.ss_ver as! u32);
        let cy1 = (ts.row_end + lw.ss_ver) >> (lw.ss_ver as! u32);
        ktv_av1_mt_commit_lf_level(mt_ctx_id, lw.lf_level[..], cx0, cy0, cx1 - cx0, cy1 - cy0, 2);
    }
    if ts.col < hdr.tiling.cols - 1 {
        ktv_av1_mt_commit_tx_re(mt_ctx_id, lw.tx_lpf_re_y[..], lw.tx_lpf_re_uv[..], ts.col, ts.row_start, ts.row_end, lf_uv);
    }
    if ts.row < hdr.tiling.rows - 1 { mt_commit_actx(mt_ctx_id, lw, ts); }
}

fn mt_reset_tile_actx(w: kometa_video::Av1TileWork&, ts: const kometa_video::Av1TileState&, is_ki: bool) {
    let sbx0: i64 = ts.col_start >> 5;
    let sbx1: i64 = (ts.col_end + 31) >> 5;
    let tr:   i64 = ts.row;
    for c in sbx0..sbx1 {
        let idx = tr * w.sb128w + c;
        if idx >= 0 && idx < w.a_ctx.len { kometa_video::av1_reset_block_ctx(w.a_ctx[idx], is_ki); }
    }
}

fn mt_commit_worker_tile(
    lw:        const kometa_video::Av1TileWork&,
    lrf:       const kometa_video::Av1RefMvFrame&,
    dec:       const kometa_video::Av1Decoder&,
    ts:        const kometa_video::Av1TileState&,
    tidx:      i32,
    mt_ctx_id: i64,
    cdf_buf:   u16[:],
) {
    let hdr = dec.hdr;
    let mi_w = ts.col_end - ts.col_start;
    let mi_h = ts.row_end - ts.row_start;
    mt_commit_tile_pixels(lw, mt_ctx_id, ts, dec.seq.bit_depth);
    if hdr.seg.enabled && hdr.seg.update_map && lw.cur_seg.len > 0 {
        ktv_av1_mt_commit_seg_u8(mt_ctx_id, lw.cur_seg[..], ts.col_start, ts.row_start, mi_w, mi_h);
    }
    mt_commit_lf_tile_data(lw, mt_ctx_id, ts, hdr, mi_w, mi_h);
    let lf_or_cdef = hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0 || kometa_video::av1_dec_cdef_active(dec.seq, hdr);
    mt_commit_sbs(mt_ctx_id, lw, hdr, ts.col_start, ts.row_start, ts.col_end, ts.row_end, lf_or_cdef);
    if hdr.refresh_frame_flags != 0 && hdr.frame_type != kometa_video::AV1_FRAME_KEY && hdr.frame_type != kometa_video::AV1_FRAME_INTRA && dec.seq.ref_frame_mvs {
        ktv_av1_mt_commit_tmv_rect(
            mt_ctx_id, lrf.rp_pool_mv[..], lrf.rp_pool_ref[..],
            ts.col_start >> 1, ts.col_end >> 1, ts.row_start >> 1, ts.row_end >> 1,
        );
    }
    if hdr.refresh_frame_flags != 0 && hdr.refresh_context && tidx == hdr.tiling.context_update {
        kometa_video::av1_cdf_pack(ts.cdf, cdf_buf);
        ktv_av1_mt_commit_out_cdf(mt_ctx_id, cdf_buf);
    }
}

fn mt_read_tile_desc(
    meta: const i32[:],
    tidx: i32,
    ts:   kometa_video::Av1TileState&,
    d0:   i64&,
    d1:   i64&,
) {
    let base: i64 = meta[0] + (tidx as! i64) * 10;
    var pos = base;
    ts.row = mt_get_i32(meta, pos);
    ts.col = mt_get_i32(meta, pos);
    ts.col_start = mt_get_i32(meta, pos);
    ts.col_end = mt_get_i32(meta, pos);
    ts.row_start = mt_get_i32(meta, pos);
    ts.row_end = mt_get_i32(meta, pos);
    d0 = mt_get_i64(meta, pos);
    d1 = mt_get_i64(meta, pos);
}

fn mt_worker_prepare_frame(
    mt_ctx_id: i64,
    lw:        kometa_video::Av1TileWork&,
    lrf:       kometa_video::Av1RefMvFrame&,
    ldec:      kometa_video::Av1Decoder&,
    meta_buf:  i32[:],
    has_ps:    bool&,
    seg_len:   i64&,
) -> bool {
    guard ktv_av1_mt_pull_meta(mt_ctx_id, meta_buf) != 0 else { return false; }
    var pos: i64 = 1;
    mt_unpack_seq(meta_buf, pos, ldec.seq);
    mt_unpack_hdr_core(meta_buf, pos, ldec.hdr);
    mt_unpack_hdr_sub(meta_buf, pos, ldec.hdr);
    mt_unpack_work_rf(meta_buf, pos, ldec, lw, lrf, has_ps, seg_len);
    lw.mt_ctx_id = mt_ctx_id;
    fill(lw.cf[..], 0);
    mt_worker_ensure_bufs(lw, lrf, ldec);
    return true;
}

fn mt_worker_run_one_tile(
    mt_ctx_id:    i64,
    lw:           kometa_video::Av1TileWork&,
    lrf:          kometa_video::Av1RefMvFrame&,
    lwm:          const kometa_video::Av1WedgeMaster&,
    ldec:         kometa_video::Av1Decoder&,
    meta_buf:     const i32[:],
    in_cdf_buf:   u16[:],
    out_cdf_buf:  u16[:],
    tile_buf:     u8[>..]&,
    cur_ts:       kometa_video::Av1TileState&,
    base_cdf:     kometa_video::Av1CdfContext&,
    cdf_unpacked: bool&,
    tidx:         i32,
    is_ki:        bool,
    has_ps:       bool,
    seg_len:      i64,
) -> bool {
    var d0: i64 = 0;
    var d1: i64 = 0;
    mt_read_tile_desc(meta_buf, tidx, cur_ts, d0, d1);
    let tlen = d1 - d0;
    if tlen <= 0 { ktv_av1_mt_mark_tile_err(mt_ctx_id); return false; }
    if tile_buf.len < tlen { tile_buf.resize(tlen, 0); }
    if ktv_av1_mt_pull_tile_bytes(mt_ctx_id, d0, d1, tile_buf[0..tlen]) == 0 {
        ktv_av1_mt_mark_tile_err(mt_ctx_id);
        return false;
    }
    cur_ts.data_start = 0;
    cur_ts.data_end = tlen;
    if !cdf_unpacked {
        if ktv_av1_mt_pull_in_cdf(mt_ctx_id, in_cdf_buf) == 0 {
            ktv_av1_mt_mark_tile_err(mt_ctx_id);
            return false;
        }
        kometa_video::av1_cdf_unpack(in_cdf_buf, base_cdf);
        cdf_unpacked = true;
    }
    cur_ts.cdf = base_cdf;
    mt_init_tile_state_for_tile(lw, cur_ts, ldec.hdr, tile_buf[0..tlen]);
    mt_worker_clear_tile_sbs(lw, cur_ts, ldec.hdr);
    mt_worker_setup_seg(lw, mt_ctx_id, cur_ts, ldec.hdr, has_ps, seg_len);
    mt_reset_tile_actx(lw, cur_ts, is_ki);
    mt_worker_pull_tmv(lrf, mt_ctx_id, cur_ts);
    let err = kometa_video::av1_decode_tile(lw, cur_ts, lrf, lwm, ldec.seq, ldec.hdr, ldec.pool_refs[..], tile_buf[0..tlen]);
    if err {
        ktv_av1_mt_mark_tile_err(mt_ctx_id);
        return false;
    }
    mt_commit_worker_tile(lw, lrf, ldec, cur_ts, tidx, mt_ctx_id, out_cdf_buf);
    return true;
}

fn mt_worker_run_tiles(
    mt_ctx_id:   i64,
    lw:          kometa_video::Av1TileWork&,
    lrf:         kometa_video::Av1RefMvFrame&,
    lwm:         const kometa_video::Av1WedgeMaster&,
    ldec:        kometa_video::Av1Decoder&,
    meta_buf:    i32[:],
    in_cdf_buf:  u16[:],
    out_cdf_buf: u16[:],
    tile_buf:    u8[>..]&,
) -> bool {
    var has_ps:  bool = false;
    var seg_len: i64  = 0;
    guard mt_worker_prepare_frame(mt_ctx_id, lw, lrf, ldec, meta_buf, has_ps, seg_len) else { return false; }
    let is_ki = ldec.hdr.frame_type == kometa_video::AV1_FRAME_KEY || ldec.hdr.frame_type == kometa_video::AV1_FRAME_INTRA;

    var cur_ts = kometa_video::Av1TileState {};
    var base_cdf = kometa_video::Av1CdfContext {};
    var cdf_unpacked = false;
    while true {
        let tidx = ktv_av1_mt_next_tile(mt_ctx_id);
        if tidx < 0 { break; }
        if !mt_worker_run_one_tile(mt_ctx_id, lw, lrf, lwm, ldec, meta_buf, in_cdf_buf, out_cdf_buf, tile_buf, cur_ts, base_cdf, cdf_unpacked, tidx, is_ki, has_ps, seg_len) {
            return false;
        }
    }
    return true;
}

fn mt_run_pf_phase(mt_ctx_id: i64, llr: kometa_video::Av1LrScratch&) {
    kometa_video::av1_lr_scratch_init(llr);
    ktv_av1_mt_pf_worker_run(
        mt_ctx_id, llr.tmp[..], llr.tmp16[..], llr.hor[..],
        llr.sumsq[..], llr.sum[..], llr.d0[..], llr.d1[..],
    );
}

fn mt_fm_commit_sbrow_pixels(
    lw:     const kometa_video::Av1TileWork&,
    ctx_id: i64,
    ts:     const kometa_video::Av1TileState&,
    by0:    i32,
    by1:    i32,
    bd:     i32,
) {
    let pw = kometa_video::av1_imin(ts.col_end * 4, lw.w4 * 4) - ts.col_start * 4;
    let ph = kometa_video::av1_imin(by1 * 4, lw.h4 * 4) - by0 * 4;
    guard pw > 0 && ph > 0 else { return; }
    let px0: i64 = ts.col_start * 4;
    let py0: i64 = by0 * 4;
    let cpx0 = px0 >> (lw.ss_hor as! u32);
    let cpy0 = py0 >> (lw.ss_ver as! u32);
    let cpw = (pw + lw.ss_hor) >> (lw.ss_hor as! u32);
    let cph = (ph + lw.ss_ver) >> (lw.ss_ver as! u32);
    if bd > 8 {
        ktv_av1_mt_commit_tile_rect_u16(ctx_id, 0, lw.pool_y16[..], 0, lw.y_stride, px0, py0, pw, ph);
        if lw.has_chroma {
            ktv_av1_mt_commit_tile_rect_u16(ctx_id, 1, lw.pool_u16[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
            ktv_av1_mt_commit_tile_rect_u16(ctx_id, 2, lw.pool_v16[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
        }
        return;
    }
    ktv_av1_mt_commit_tile_rect_u8(ctx_id, 0, lw.pool_y[..], 0, lw.y_stride, px0, py0, pw, ph);
    if lw.has_chroma {
        ktv_av1_mt_commit_tile_rect_u8(ctx_id, 1, lw.pool_u[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
        ktv_av1_mt_commit_tile_rect_u8(ctx_id, 2, lw.pool_v[..], 0, lw.uv_stride, cpx0, cpy0, cpw, cph);
    }
}

fn mt_fm_commit_lf_levels(
    lw:     const kometa_video::Av1TileWork&,
    ctx_id: i64,
    ts:     const kometa_video::Av1TileState&,
    hdr:    const kometa_video::Av1FrameHeader&,
    by0:    i32,
    by1:    i32,
) {
    let lf_uv: i32 = if lw.has_chroma && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0) { 1 } else { 0 };
    ktv_av1_mt_commit_lf_level(ctx_id, lw.lf_level[..], ts.col_start, by0, ts.col_end - ts.col_start, by1 - by0, 0);
    if lw.has_chroma {
        let cx0 = ts.col_start >> (lw.ss_hor as! u32);
        let cx1 = (ts.col_end + lw.ss_hor) >> (lw.ss_hor as! u32);
        let cy0 = by0 >> (lw.ss_ver as! u32);
        let cy1 = (by1 + lw.ss_ver) >> (lw.ss_ver as! u32);
        ktv_av1_mt_commit_lf_level(ctx_id, lw.lf_level[..], cx0, cy0, cx1 - cx0, cy1 - cy0, 2);
    }
    if ts.col < hdr.tiling.cols - 1 {
        ktv_av1_mt_commit_tx_re(ctx_id, lw.tx_lpf_re_y[..], lw.tx_lpf_re_uv[..], ts.col, by0, by1, lf_uv);
    }
    if by1 >= ts.row_end && ts.row < hdr.tiling.rows - 1 {
        mt_commit_actx(ctx_id, lw, ts);
    }
}

fn mt_fm_clear_64_masks(lw: kometa_video::Av1TileWork&, ts: const kometa_video::Av1TileState&, by0: i32) {
    let sbx0:  i64 = ts.col_start >> 5;
    let sbx1:  i64 = (ts.col_end + 31) >> 5;
    let sy:    i64 = by0 >> 5;
    let sbw64: i64 = lw.sb128w;
    for sx in sbx0..sbx1 {
        let idx = sy * sbw64 + sx;
        if idx >= 0 && idx < lw.lf_masks.len { lw.lf_masks[idx] = kometa_video::Av1Filter {}; }
    }
}

fn mt_fm_commit_sbrow(
    lw:     kometa_video::Av1TileWork&,
    ctx_id: i64,
    ts:     const kometa_video::Av1TileState&,
    seq:    const kometa_video::Av1SequenceHeader&,
    hdr:    const kometa_video::Av1FrameHeader&,
    by0:    i32,
    by1:    i32,
) {
    if !lw.mt_zc { mt_fm_commit_sbrow_pixels(lw, ctx_id, ts, by0, by1, seq.bit_depth); }
    let lf_on = hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0;
    if lf_on { mt_fm_commit_lf_levels(lw, ctx_id, ts, hdr, by0, by1); }
    let lf_or_cdef = lf_on || kometa_video::av1_dec_cdef_active(seq, hdr);
    mt_commit_sbs(ctx_id, lw, hdr, ts.col_start, by0, ts.col_end, by1, lf_or_cdef);
    if lf_or_cdef && !seq.sb128 { mt_fm_clear_64_masks(lw, ts, by0); }
}

fn mt_fm_prepare_tile_frame(
    ctx_id:      i64,
    gen:         i64,
    lw:          kometa_video::Av1TileWork&,
    lrf:         kometa_video::Av1RefMvFrame&,
    ldec:        kometa_video::Av1Decoder&,
    meta_buf:    i32[:],
    in_cdf_buf:  u16[:],
    base_cdf:    kometa_video::Av1CdfContext&,
    last_ctx_id: i64&,
    last_gen:    i64&,
    has_ps:      bool&,
    seg_len:     i64&,
) -> bool {
    if ctx_id == last_ctx_id && gen == last_gen { return true; }
    has_ps = false;
    seg_len = 0;
    guard mt_worker_prepare_frame(ctx_id, lw, lrf, ldec, meta_buf, has_ps, seg_len) else {
        last_ctx_id = -1;
        lw.mt_zc = false;
        ktv_av1_fm_mark_err(ctx_id, gen);
        return false;
    }
    if ktv_av1_fm_wait_cdf(ctx_id, gen, in_cdf_buf) == 0 {
        last_ctx_id = -1;
        lw.mt_zc = false;
        ktv_av1_fm_mark_err(ctx_id, gen);
        return false;
    }
    kometa_video::av1_cdf_unpack(in_cdf_buf, base_cdf);
    last_ctx_id = ctx_id;
    last_gen = gen;
    return true;
}

fn mt_fm_cache_zc_top_u16(lw: kometa_video::Av1TileWork&, ctx_id: i64, cur_ts: const kometa_video::Av1TileState&, row_end_by: i32) {
    let tw_px = (cur_ts.col_end - cur_ts.col_start) * 4;
    let ry = row_end_by * 4 - 1;
    let cx0 = cur_ts.col_start >> (lw.ss_hor as! u32);
    let cw_px = ((cur_ts.col_end + lw.ss_hor) >> (lw.ss_hor as! u32)) * 4 - cx0 * 4;
    let cry = (row_end_by >> (lw.ss_ver as! u32)) * 4 - 1;
    if tw_px > 0 { kometa_video::ktv_av1_mt_dst_read_u16(ctx_id, 0, lw.zc_x0, ry, tw_px, 1, lw.zc_x0, lw.zc_y0, lw.zc_x1, lw.zc_y1, lw.zc_top_y16[..], 0, lw.y_stride); }
    if lw.has_chroma && cw_px > 0 && cry >= 0 {
        kometa_video::ktv_av1_mt_dst_read_u16(ctx_id, 1, cx0 * 4, cry, cw_px, 1, lw.zc_x0, lw.zc_y0, lw.zc_x1, lw.zc_y1, lw.zc_top_u16[..], 0, lw.uv_stride);
        kometa_video::ktv_av1_mt_dst_read_u16(ctx_id, 2, cx0 * 4, cry, cw_px, 1, lw.zc_x0, lw.zc_y0, lw.zc_x1, lw.zc_y1, lw.zc_top_v16[..], 0, lw.uv_stride);
    }
}

fn mt_fm_cache_zc_top_u8(lw: kometa_video::Av1TileWork&, ctx_id: i64, cur_ts: const kometa_video::Av1TileState&, row_end_by: i32) {
    let tw_px = (cur_ts.col_end - cur_ts.col_start) * 4;
    let ry = row_end_by * 4 - 1;
    let cx0 = cur_ts.col_start >> (lw.ss_hor as! u32);
    let cw_px = ((cur_ts.col_end + lw.ss_hor) >> (lw.ss_hor as! u32)) * 4 - cx0 * 4;
    let cry = (row_end_by >> (lw.ss_ver as! u32)) * 4 - 1;
    if tw_px > 0 { kometa_video::ktv_av1_mt_dst_read_u8(ctx_id, 0, lw.zc_x0, ry, tw_px, 1, lw.zc_x0, lw.zc_y0, lw.zc_x1, lw.zc_y1, lw.zc_top_y[..], 0, lw.y_stride); }
    if lw.has_chroma && cw_px > 0 && cry >= 0 {
        kometa_video::ktv_av1_mt_dst_read_u8(ctx_id, 1, cx0 * 4, cry, cw_px, 1, lw.zc_x0, lw.zc_y0, lw.zc_x1, lw.zc_y1, lw.zc_top_u[..], 0, lw.uv_stride);
        kometa_video::ktv_av1_mt_dst_read_u8(ctx_id, 2, cx0 * 4, cry, cw_px, 1, lw.zc_x0, lw.zc_y0, lw.zc_x1, lw.zc_y1, lw.zc_top_v[..], 0, lw.uv_stride);
    }
}

fn mt_fm_init_tile_zc_and_state(
    lw:         kometa_video::Av1TileWork&,
    lrf:        kometa_video::Av1RefMvFrame&,
    ctx_id:     i64,
    cur_ts:     kometa_video::Av1TileState&,
    hdr:        const kometa_video::Av1FrameHeader&,
    tile_bytes: const u8[:],
    has_ps:     bool,
    seg_len:    i64,
    is_ki:      bool,
) {
    mt_init_tile_state_for_tile(lw, cur_ts, hdr, tile_bytes);
    lw.zc_x0 = cur_ts.col_start * 4;
    lw.zc_y0 = cur_ts.row_start * 4;
    lw.zc_x1 = if cur_ts.col_end >= lw.bw { lw.y_stride as! i32 } else { cur_ts.col_end * 4 };
    lw.zc_y1 = if cur_ts.row_end >= lw.bh { ((lw.bh * 4) + 127) & ~127 } else { cur_ts.row_end * 4 };
    mt_worker_clear_tile_sbs(lw, cur_ts, hdr);
    mt_worker_setup_seg(lw, ctx_id, cur_ts, hdr, has_ps, seg_len);
    mt_reset_tile_actx(lw, cur_ts, is_ki);
    mt_worker_pull_tmv(lrf, ctx_id, cur_ts);
}

fn mt_fm_decode_tile_rows(
    ctx_id:     i64,
    gen:        i64,
    lw:         kometa_video::Av1TileWork&,
    cur_ts:     kometa_video::Av1TileState&,
    lrf:        kometa_video::Av1RefMvFrame&,
    lwm:        const kometa_video::Av1WedgeMaster&,
    ldec:       const kometa_video::Av1Decoder&,
    llr:        kometa_video::Av1LrScratch&,
    fm_refs:    const kometa_video::Av1RefMeta[:],
    tile_bytes: const u8[:],
) -> bool {
    var cur_by = cur_ts.row_start;
    while cur_by < cur_ts.row_end {
        lw.by = cur_by;
        lw.zc_sb_y0 = cur_by * 4;
        if kometa_video::av1_decode_tile_sbrow(lw, cur_ts, lrf, lwm, ldec.seq, ldec.hdr, fm_refs, tile_bytes) {
            lw.by = 0;
            ktv_av1_fm_mark_err(ctx_id, gen);
            return false;
        }
        let row_end_by = kometa_video::av1_imin(cur_ts.row_end, cur_by + lw.sb_step);
        if lw.mt_zc && row_end_by < cur_ts.row_end && row_end_by > 0 {
            if ldec.seq.bit_depth > 8 { mt_fm_cache_zc_top_u16(lw, ctx_id, cur_ts, row_end_by); }
            else { mt_fm_cache_zc_top_u8(lw, ctx_id, cur_ts, row_end_by); }
        }
        mt_fm_commit_sbrow(lw, ctx_id, cur_ts, ldec.seq, ldec.hdr, cur_by, row_end_by);
        ktv_av1_fm_sbrow_done(ctx_id, gen, cur_by >> lw.sb_shift, llr.tmp[..], llr.tmp16[..], llr.hor[..], llr.sumsq[..], llr.sum[..], llr.d0[..], llr.d1[..]);
        lw.by = 0;
        cur_by += lw.sb_step;
    }
    return true;
}

fn mt_fm_finish_tile_cdf(
    ctx_id:      i64,
    gen:         i64,
    tidx:        i32,
    cur_ts:      const kometa_video::Av1TileState&,
    hdr:         const kometa_video::Av1FrameHeader&,
    out_cdf_buf: u16[:],
    is_ki:       bool,
) {
    if hdr.refresh_frame_flags != 0 && hdr.refresh_context && tidx == hdr.tiling.context_update {
        var end_cdf = cur_ts.cdf;
        kometa_video::av1_cdf_end_update(end_cdf, cur_ts.cdf, is_ki);
        kometa_video::av1_cdf_pack(end_cdf, out_cdf_buf);
        ktv_av1_mt_commit_out_cdf(ctx_id, out_cdf_buf);
        ktv_av1_fm_mark_cdf_ready(ctx_id, gen);
    }
}

fn mt_fm_run_one_tile(
    ctx_id:      i64,
    gen:         i64,
    tidx:        i32,
    lw:          kometa_video::Av1TileWork&,
    lrf:         kometa_video::Av1RefMvFrame&,
    lwm:         const kometa_video::Av1WedgeMaster&,
    ldec:        kometa_video::Av1Decoder&,
    llr:         kometa_video::Av1LrScratch&,
    meta_buf:    i32[:],
    in_cdf_buf:  u16[:],
    out_cdf_buf: u16[:],
    tile_buf:    u8[>..]&,
    base_cdf:    kometa_video::Av1CdfContext&,
    last_ctx_id: i64&,
    last_gen:    i64&,
    has_ps:      bool&,
    seg_len:     i64&,
) -> bool {
    lw.mt_zc = true;
    guard mt_fm_prepare_tile_frame(ctx_id, gen, lw, lrf, ldec, meta_buf, in_cdf_buf, base_cdf, last_ctx_id, last_gen, has_ps, seg_len) else {
        return false;
    }
    let hdr = ldec.hdr;
    let is_ki = hdr.frame_type == kometa_video::AV1_FRAME_KEY || hdr.frame_type == kometa_video::AV1_FRAME_INTRA;
    var cur_ts = kometa_video::Av1TileState {};
    var d0: i64 = 0;
    var d1: i64 = 0;
    mt_read_tile_desc(meta_buf, tidx, cur_ts, d0, d1);
    let tlen = d1 - d0;
    if tlen <= 0 { ktv_av1_fm_mark_err(ctx_id, gen); return false; }
    if tile_buf.len < tlen { tile_buf.resize(tlen, 0); }
    if ktv_av1_mt_pull_tile_bytes(ctx_id, d0, d1, tile_buf[0..tlen]) == 0 {
        ktv_av1_fm_mark_err(ctx_id, gen);
        return false;
    }
    if hdr.refresh_frame_flags != 0 && !hdr.refresh_context && tidx == 0 {
        ktv_av1_mt_commit_out_cdf(ctx_id, in_cdf_buf);
        ktv_av1_fm_mark_cdf_ready(ctx_id, gen);
    }
    cur_ts.data_start = 0;
    cur_ts.data_end = tlen;
    cur_ts.cdf = base_cdf;
    mt_fm_init_tile_zc_and_state(lw, lrf, ctx_id, cur_ts, hdr, tile_buf[0..tlen], has_ps, seg_len, is_ki);
    var fm_refs: kometa_video::Av1RefMeta[24] = [kometa_video::Av1RefMeta { valid: true, width: hdr.width[0], height: hdr.height }; 24];
    let tile_ok = mt_fm_decode_tile_rows(ctx_id, gen, lw, cur_ts, lrf, lwm, ldec, llr, fm_refs[..], tile_buf[0..tlen]);
    if tile_ok { mt_fm_finish_tile_cdf(ctx_id, gen, tidx, cur_ts, hdr, out_cdf_buf, is_ki); }
    ktv_av1_fm_tile_done(ctx_id, gen, llr.tmp[..], llr.tmp16[..], llr.hor[..], llr.sumsq[..], llr.sum[..], llr.d0[..], llr.d1[..]);
    lw.mt_zc = false;
    return tile_ok;
}

fn mt_fm_worker_loop(
    lw:          kometa_video::Av1TileWork&,
    lrf:         kometa_video::Av1RefMvFrame&,
    lwm:         const kometa_video::Av1WedgeMaster&,
    ldec:        kometa_video::Av1Decoder&,
    llr:         kometa_video::Av1LrScratch&,
    meta_buf:    i32[:],
    in_cdf_buf:  u16[:],
    out_cdf_buf: u16[:],
    tile_buf:    u8[>..]&,
) {
    kometa_video::av1_lr_scratch_init(llr);
    var base_cdf = kometa_video::Av1CdfContext {};
    var last_ctx_id: i64    = -1;
    var last_gen:    i64    = 0;
    var has_ps:      bool   = false;
    var seg_len:     i64    = 0;
    var out4:        i32[4] = [0; 4];
    while ktv_av1_fm_pop_task(out4[..]) != 0 {
        let gen: i64 = ((((out4[2] as! u32) as! u64) << 32) | (out4[1] as! u32)) as! i64;
        let _ = mt_fm_run_one_tile(
            out4[0], gen, out4[3], lw, lrf, lwm, ldec, llr,
            meta_buf, in_cdf_buf, out_cdf_buf, tile_buf,
            base_cdf, last_ctx_id, last_gen, has_ps, seg_len,
        );
    }
}

fn mt_run_tile_job(
    job:         const Av1MtTileJob&,
    lw:          kometa_video::Av1TileWork&,
    lrf:         kometa_video::Av1RefMvFrame&,
    lwm:         const kometa_video::Av1WedgeMaster&,
    ldec:        kometa_video::Av1Decoder&,
    llr:         kometa_video::Av1LrScratch&,
    meta_buf:    i32[:],
    in_cdf_buf:  u16[:],
    out_cdf_buf: u16[:],
    tile_buf:    u8[>..]&,
) -> bool {
    if job.job_kind == 1 {
        mt_run_pf_phase(job.mt_ctx_id, llr);
        return true;
    }
    if job.job_kind == 3 {
        mt_fm_worker_loop(lw, lrf, lwm, ldec, llr, meta_buf, in_cdf_buf, out_cdf_buf, tile_buf);
        return true;
    }
    let ok = mt_worker_run_tiles(job.mt_ctx_id, lw, lrf, lwm, ldec, meta_buf, in_cdf_buf, out_cdf_buf, tile_buf);
    if job.job_kind == 2 {
        ktv_av1_mt_pf_barrier_wait(job.mt_ctx_id, 6);
        if ok && ktv_av1_mt_has_tile_err(job.mt_ctx_id) == 0 { mt_run_pf_phase(job.mt_ctx_id, llr); }
    }
    return ok;
}

thread_fn av1_mt_worker() {
    var lw = kometa_video::Av1TileWork {};
    var lrf = kometa_video::Av1RefMvFrame {};
    var lwm = kometa_video::Av1WedgeMaster { data: [] };
    var llr = kometa_video::Av1LrScratch {};
    var ldec = kometa_video::Av1Decoder {};
    var meta_buf:    i32[>..] = [];
    var in_cdf_buf:  u16[>..] = [];
    var out_cdf_buf: u16[>..] = [];
    var tile_buf:    u8[>..]  = [];
    meta_buf.resize(2560, 0);
    in_cdf_buf.resize(kometa_video::AV1_CDF_U16_LEN, 0);
    out_cdf_buf.resize(kometa_video::AV1_CDF_U16_LEN, 0);
    kometa_video::av1_work_init(lw);
    kometa_video::av1_wedge_master_init(lwm);
    while true {
        let job = qget<Av1MtTileJob>();
        if job.quit { break; }
        let ok = mt_run_tile_job(job, lw, lrf, lwm, ldec, llr, meta_buf[..], in_cdf_buf[..], out_cdf_buf[..], tile_buf);
        let _ = qput(Av1MtTileResult { seq_gen: job.seq_gen, ok: ok });
    }
}

fn mt_setup_pool_bufs(
    pool: Av1MtPool&,
    dec:  const kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    pkt:  const u8[:],
) {
    let nt:        i64 = dec.n_tiles_exp;
    let sb_cnt:    i64 = (w.sb128w as! i64) * w.sb128h;
    let sr_cnt:    i64 = (w.sr_sb128w as! i64) * w.sb128h;
    let need_actx: i64 = (w.sb128w as! i64) * dec.hdr.tiling.rows * 32;
    if pool.actx_tx_y.len < need_actx { pool.actx_tx_y.resize(need_actx, 2); }
    if pool.actx_tx_uv.len < need_actx { pool.actx_tx_uv.resize(need_actx, 1); }
    if pool.lf_masks_u16.len < sb_cnt * 672 { pool.lf_masks_u16.resize(sb_cnt * 672, 0); }
    if pool.lf_cdef_u8.len < sb_cnt * 4 { pool.lf_cdef_u8.resize(sb_cnt * 4, 255); }
    if pool.lr_units_u8.len < sr_cnt * 108 { pool.lr_units_u8.resize(sr_cnt * 108, 255); }
    let need_meta = 2048 + nt * 10;
    if pool.meta_i32.len < need_meta { pool.meta_i32.resize(need_meta, 0); }
    if pool.in_cdf_u16.len < kometa_video::AV1_CDF_U16_LEN { pool.in_cdf_u16.resize(kometa_video::AV1_CDF_U16_LEN, 0); }
    if pool.out_cdf_u16.len < kometa_video::AV1_CDF_U16_LEN { pool.out_cdf_u16.resize(kometa_video::AV1_CDF_U16_LEN, 0); }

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
    mt_pack_frame_meta(pool.meta_i32[..], dec, w, rf, nt);
    kometa_video::av1_cdf_pack(w.in_cdf, pool.in_cdf_u16[..]);
    ktv_av1_mt_setup_frame_ro(
        pool.mt_ctx_id, pool.meta_i32[..], pool.in_cdf_u16[..], pool.out_cdf_u16[..],
        pkt, dec.n_tiles_exp,
    );
}

fn mt_decode_inline(
    dec: const kometa_video::Av1Decoder&,
    w:   kometa_video::Av1TileWork&,
    rf:  kometa_video::Av1RefMvFrame&,
    wm:  const kometa_video::Av1WedgeMaster&,
    pkt: const u8[:],
) -> bool {
    kometa_video::av1_dec_init_tile_frame(dec, w, pkt);
    let nt = dec.n_tiles_exp as! i64;
    for tidx in 0..nt {
        if !kometa_video::av1_dec_decode_single_tile(dec, w, rf, wm, pkt, tidx) { return false; }
    }
    return true;
}

fn mt_main_run_one_tile(
    pool:         Av1MtPool&,
    dec:          const kometa_video::Av1Decoder&,
    w:            kometa_video::Av1TileWork&,
    rf:           kometa_video::Av1RefMvFrame&,
    wm:           const kometa_video::Av1WedgeMaster&,
    pkt:          const u8[:],
    cur_ts:       kometa_video::Av1TileState&,
    tidx:         i32,
    is_ki:        bool,
    lf_on:        bool,
    lf_or_cdef:   bool,
    main_got_cdf: bool&,
) -> bool {
    let hdr = dec.hdr;
    var d0: i64 = 0;
    var d1: i64 = 0;
    mt_read_tile_desc(pool.meta_i32[..], tidx, cur_ts, d0, d1);
    cur_ts.data_start = d0;
    cur_ts.data_end = d1;
    cur_ts.cdf = w.in_cdf;
    mt_init_tile_state_for_tile(w, cur_ts, hdr, pkt[d0..d1]);
    if w.restore_planes != 0 {
        mt_worker_clear_lr_sbs(w, hdr, cur_ts.col_start >> 5, (cur_ts.col_end + 31) >> 5, cur_ts.row_start >> 5, (cur_ts.row_end + 31) >> 5);
    }
    mt_reset_tile_actx(w, cur_ts, is_ki);
    let err = kometa_video::av1_decode_tile(w, cur_ts, rf, wm, dec.seq, hdr, dec.pool_refs[..], pkt);
    if err {
        ktv_av1_mt_mark_tile_err(pool.mt_ctx_id);
        return false;
    }
    mt_commit_sbs(pool.mt_ctx_id, w, hdr, cur_ts.col_start, cur_ts.row_start, cur_ts.col_end, cur_ts.row_end, lf_or_cdef);
    if lf_on && cur_ts.row < hdr.tiling.rows - 1 { mt_commit_actx(pool.mt_ctx_id, w, cur_ts); }
    if hdr.refresh_context && tidx == hdr.tiling.context_update {
        w.ts[tidx].cdf = cur_ts.cdf;
        main_got_cdf = true;
    }
    return true;
}

fn mt_main_steal_tiles(
    pool: Av1MtPool&,
    dec:  const kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    wm:   const kometa_video::Av1WedgeMaster&,
    pkt:  const u8[:],
) -> bool {
    let hdr = dec.hdr;
    let is_ki = hdr.frame_type == kometa_video::AV1_FRAME_KEY || hdr.frame_type == kometa_video::AV1_FRAME_INTRA;
    let lf_on = hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0;
    let lf_or_cdef = lf_on || kometa_video::av1_dec_cdef_active(dec.seq, hdr);
    var main_got_cdf = false;
    var cur_ts = kometa_video::Av1TileState {};

    while true {
        let tidx = ktv_av1_mt_next_tile(pool.mt_ctx_id);
        if tidx < 0 { break; }
        if !mt_main_run_one_tile(pool, dec, w, rf, wm, pkt, cur_ts, tidx, is_ki, lf_on, lf_or_cdef, main_got_cdf) {
            return false;
        }
    }
    return main_got_cdf;
}

fn mt_prepare_fused_pf(
    pool:        const Av1MtPool&,
    dec:         const kometa_video::Av1Decoder&,
    w:           const kometa_video::Av1TileWork&,
    pf_flags:    i32,
    src_pre_lr:  i32,
    lr_dst_slot: i64,
) {
    let hdr = dec.hdr;
    let lf_uv: i32 = if w.has_chroma && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0) { 1 } else { 0 };
    let cdef_h = w.bh * 4;
    let cdef_ch = cdef_h >> (w.ss_ver as! u32);
    let lr_h = hdr.height;
    let lr_ch = (lr_h + w.ss_ver) >> (w.ss_ver as! u32);
    ktv_av1_mt_pf_setup(
        pool.mt_ctx_id, (pool.num_workers + 1) as! i32, pf_flags & 1,
        (pf_flags >> 1) & 1, w.w4, w.h4, lf_uv, hdr.lf.sharpness,
        hdr.tiling.cols, hdr.tiling.rows, w.sb_shift as! i32,
        hdr.tiling.col_start_sb[..], hdr.tiling.row_start_sb[..],
        (pf_flags >> 2) & 1, w.bw * 4, w.bh * 4, hdr.cdef.damping, src_pre_lr,
        hdr.cdef.y_strength[..], hdr.cdef.uv_strength[..], cdef_h, cdef_ch,
        (pf_flags >> 3) & 1, lr_dst_slot, hdr.width[1], hdr.height, w.sbh, w.restore_planes,
        (pf_flags >> 4) & 1, hdr.lr.unit_size[0], hdr.lr.unit_size[1],
        hdr.lr.rest_type[0], hdr.lr.rest_type[1], hdr.lr.rest_type[2], lr_h, lr_ch,
    );
}

fn mt_start_fused_pf(pool: const Av1MtPool&, dec: const kometa_video::Av1Decoder&, w: kometa_video::Av1TileWork&) {
    let hdr = dec.hdr;
    let lf_on = hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0;
    let cdef_on = kometa_video::av1_dec_cdef_active(dec.seq, hdr);
    let lr_on = w.restore_planes != 0;
    if cdef_on || lr_on { mt_setup_post_bufs(pool, w); }
    let flags: i32 = 1 | (if lf_on { 2 } else { 0 }) | (if cdef_on { 4 } else { 0 }) |
                     (if lr_on { 8 } else { 0 }) | (if !cdef_on { 16 } else { 0 });
    mt_prepare_fused_pf(pool, dec, w, flags, 0, w.cur_slot);
}

fn mt_decode_parallel(
    pool:     Av1MtPool&,
    dec:      const kometa_video::Av1Decoder&,
    w:        kometa_video::Av1TileWork&,
    rf:       kometa_video::Av1RefMvFrame&,
    wm:       const kometa_video::Av1WedgeMaster&,
    lr:       kometa_video::Av1LrScratch&,
    pkt:      const u8[:],
    fused_pf: bool,
) -> bool {
    let hdr = dec.hdr;
    if fused_pf { mt_start_fused_pf(pool, dec, w); }
    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    let jkind: i32 = if fused_pf { 2 } else { 0 };
    for _ in 0..pool.num_workers {
        let _ = qput(Av1MtTileJob { job_kind: jkind, mt_ctx_id: pool.mt_ctx_id, seq_gen: gen });
    }
    let main_got_cdf = mt_main_steal_tiles(pool, dec, w, rf, wm, pkt);
    if fused_pf {
        ktv_av1_mt_pf_barrier_wait(pool.mt_ctx_id, 6);
        if ktv_av1_mt_has_tile_err(pool.mt_ctx_id) == 0 {
            mt_run_pf_phase(pool.mt_ctx_id, lr);
        }
    }
    var all_ok = ktv_av1_mt_has_tile_err(pool.mt_ctx_id) == 0;
    for _ in 0..pool.num_workers {
        let res = qget<Av1MtTileResult>();
        if res.seq_gen != gen || !res.ok { all_ok = false; }
    }
    if all_ok && hdr.refresh_frame_flags != 0 && hdr.refresh_context && !main_got_cdf && ktv_av1_mt_has_out_cdf(pool.mt_ctx_id) != 0 {
        kometa_video::av1_cdf_unpack(pool.out_cdf_u16[..], w.ts[hdr.tiling.context_update].cdf);
    }
    return all_ok;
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

fn mt_dispatch_fused_pf(pool: Av1MtPool&, lr: kometa_video::Av1LrScratch&) {
    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    for _ in 0..pool.num_workers {
        let _ = qput(Av1MtTileJob { job_kind: 1, mt_ctx_id: pool.mt_ctx_id, seq_gen: gen });
    }
    kometa_video::av1_lr_scratch_init(lr);
    ktv_av1_mt_pf_worker_run(
        pool.mt_ctx_id, lr.tmp[..], lr.tmp16[..], lr.hor[..],
        lr.sumsq[..], lr.sum[..], lr.d0[..], lr.d1[..],
    );
    for _ in 0..pool.num_workers {
        let _ = qget<Av1MtTileResult>();
    }
}

fn mt_run_fused_pf(
    pool:         Av1MtPool&,
    dec:          const kometa_video::Av1Decoder&,
    w:            kometa_video::Av1TileWork&,
    lr:           kometa_video::Av1LrScratch&,
    do_lf:        bool,
    do_cdef:      bool,
    do_lr:        bool,
    src_pre_lr:   i32,
    lr_dst_slot:  i64,
    same_post_lf: bool,
) {
    if !do_lf && !do_cdef && !do_lr { return; }
    if do_cdef || do_lr { mt_setup_post_bufs(pool, w); }
    let flags: i32 = (if do_lf { 2 } else { 0 }) | (if do_cdef { 4 } else { 0 }) |
                     (if do_lr { 8 } else { 0 }) | (if same_post_lf { 16 } else { 0 });
    mt_prepare_fused_pf(pool, dec, w, flags, src_pre_lr, lr_dst_slot);
    mt_dispatch_fused_pf(pool, lr);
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

fn mt_postfilter_parallel(pool: Av1MtPool&, dec: const kometa_video::Av1Decoder&, w: kometa_video::Av1TileWork&, lr: kometa_video::Av1LrScratch&) {
    let hdr = dec.hdr;
    let lf_on = hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0;
    let cdef_on = kometa_video::av1_dec_cdef_active(dec.seq, hdr);
    let lr_on = w.restore_planes != 0;
    if !lf_on && !cdef_on && !lr_on { return; }
    if cdef_on || lr_on { mt_setup_post_bufs(pool, w); }

    if hdr.width[0] == hdr.width[1] {
        mt_run_fused_pf(pool, dec, w, lr, lf_on, cdef_on, lr_on, 0, w.cur_slot, !cdef_on);
        return;
    }
    if cdef_on && lr_on {
        if lf_on { mt_run_fused_pf(pool, dec, w, lr, true, false, false, 0, w.cur_slot, true); }
        if w.bd > 8 { kometa_video::av1_dec_sr_post_lf_u16(w, hdr); } else { kometa_video::av1_dec_sr_post_lf_8(w, hdr); }
        mt_run_fused_pf(pool, dec, w, lr, false, true, false, 1, w.cur_slot, false);
    } else {
        mt_run_fused_pf(pool, dec, w, lr, lf_on, cdef_on, false, 1, w.cur_slot, false);
    }
    mt_sr_scale_planes(w, hdr.width[0], hdr.width[1], hdr.height);
    if lr_on { mt_run_fused_pf(pool, dec, w, lr, false, false, true, 1, w.sr_slot, !cdef_on); }
}

// Initializes persistent worker threads (`n_workers` total including main thread) for multi-tile AV1 decoding.
fn av1_mt_init(pool: Av1MtPool&, n_workers: i64) {
    av1_mt_shutdown(pool);
    let cnt = if n_workers > 16 { 15 } else if n_workers > 1 { n_workers - 1 } else { 0 };
    if cnt >= 1 { pool.mt_ctx_id = ktv_av1_mt_alloc_ctx(); }
    for _ in 0..cnt { pool.workers.push(thread_spawn(av1_mt_worker)); }
    pool.num_workers = cnt;
}

// Stops all worker threads in `pool` and joins them cleanly.
fn av1_mt_shutdown(pool: Av1MtPool&) {
    if pool.fm_workers_on {
        ktv_av1_fm_signal_quit();
        for _ in 0..pool.workers.len {
            let _ = qget<Av1MtTileResult>();
        }
        pool.fm_workers_on = false;
    }
    for i in 0..pool.fm_jobs.len {
        if pool.fm_jobs[i].mt_ctx_id >= 0 {
            ktv_av1_mt_free_ctx(pool.fm_jobs[i].mt_ctx_id);
            pool.fm_jobs[i].mt_ctx_id = -1;
            pool.fm_jobs[i].active = false;
        }
    }
    pool.fm_jobs.clear();
    pool.fm_inited = false;
    pool.fm_disp_q.clear();
    pool.fm_disp_head = 0;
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

fn mt_setup_single_tile_pf_bufs(
    pool: Av1MtPool&,
    dec:  const kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
) {
    let hdr = dec.hdr;
    let sb_cnt: i64 = (w.sb128w as! i64) * w.sb128h;
    let sr_cnt: i64 = (w.sr_sb128w as! i64) * w.sb128h;
    if pool.actx_tx_y.len < 32 { pool.actx_tx_y.resize(32, 2); }
    if pool.actx_tx_uv.len < 32 { pool.actx_tx_uv.resize(32, 1); }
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
    let lf_or_cdef = (hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0) ||
                     kometa_video::av1_dec_cdef_active(dec.seq, hdr);
    mt_commit_sbs(pool.mt_ctx_id, w, hdr, 0, 0, w.bw, w.bh, lf_or_cdef);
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
    let use_mt_tiles = dec.n_tiles_exp > 1 && pool.num_workers >= 1 && pool.mt_ctx_id >= 0;
    let hdr = dec.hdr;
    let pf_active = (hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0) ||
                    kometa_video::av1_dec_cdef_active(dec.seq, hdr) ||
                    w.restore_planes != 0;
    let fused_pf = use_mt_tiles && hdr.width[0] == hdr.width[1] && pf_active;
    if use_mt_tiles { mt_setup_pool_bufs(pool, dec, w, rf, pkt); }
    let ok_tiles = if use_mt_tiles { mt_decode_parallel(pool, dec, w, rf, wm, lr, pkt, fused_pf) } else { mt_decode_inline(dec, w, rf, wm, pkt) };
    if !ok_tiles {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        return kometa_video::VideoError.CorruptedBitstream;
    }
    if use_mt_tiles {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        if !fused_pf { mt_postfilter_parallel(pool, dec, w, lr); }
        return kometa_video::av1_dec_finish_frame(dec, w, rf, out, shown_any);
    }
    if pool.num_workers >= 1 && pool.mt_ctx_id >= 0 && pf_active {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        mt_setup_single_tile_pf_bufs(pool, dec, w, rf);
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

// ============================================================================
// Additive Cross-Packet Frame-MT API (av1_mt_decode_packet_async / pop / drain)
// ============================================================================

fn fm_ensure_init(pool: Av1MtPool&) {
    if pool.fm_inited { return; }
    pool.fm_jobs.resize(AV1_FM_MAX_JOBS, Av1FmJobMeta {});
    for i in 0..AV1_FM_MAX_JOBS {
        pool.fm_jobs[i].mt_ctx_id = ktv_av1_mt_alloc_ctx();
    }
    pool.fm_j_in_cdf.resize(AV1_FM_MAX_JOBS * kometa_video::AV1_CDF_U16_LEN, 0);
    pool.fm_j_out_cdf.resize(AV1_FM_MAX_JOBS * kometa_video::AV1_CDF_U16_LEN, 0);
    pool.fm_slot_cdf.resize(AV1_FM_SLOTS * kometa_video::AV1_CDF_U16_LEN, 0);
    pool.fm_slot_refs = [0; 24];
    pool.fm_dpb_slot = [-1; 8];
    pool.fm_dpb_job = [-1; 8];
    pool.fm_dpb_gen = [0; 8];
    pool.fm_disp_q.clear();
    pool.fm_disp_head = 0;
    pool.fm_helping = false;
    pool.fm_help_meta.resize(2560, 0);
    pool.fm_help_in_cdf.resize(kometa_video::AV1_CDF_U16_LEN, 0);
    pool.fm_help_out_cdf.resize(kometa_video::AV1_CDF_U16_LEN, 0);
    pool.fm_inited = true;
}

fn fm_has_mixed_res_ref(dec: const kometa_video::Av1Decoder&) -> bool {
    let hdr = dec.hdr;
    if hdr.frame_type == kometa_video::AV1_FRAME_KEY || hdr.frame_type == kometa_video::AV1_FRAME_INTRA {
        return false;
    }
    for r in 0..7 {
        let ridx = hdr.refidx[r];
        if ridx >= 0 && ridx < 8 && dec.dpb_refs[ridx].valid {
            if dec.dpb_refs[ridx].width != hdr.width[0] || dec.dpb_refs[ridx].height != hdr.height {
                return true;
            }
        }
    }
    return false;
}

fn fm_wait_job_help_wm(
    pool: Av1MtPool&,
    jctx: i64,
    jgen: i64,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    lr:   kometa_video::Av1LrScratch&,
    wm:   const kometa_video::Av1WedgeMaster&,
) -> bool {
    if pool.fm_helping || !pool.fm_workers_on {
        return ktv_av1_fm_wait_job(jctx, jgen) != 0;
    }
    var out4: i32[4] = [0; 4];
    var rc = ktv_av1_fm_wait_or_pop(jctx, jgen, out4[..]);
    if rc != 2 { return rc != 0; }
    pool.fm_helping = true;
    var hdec = kometa_video::Av1Decoder {};
    kometa_video::av1_lr_scratch_init(lr);
    var base_cdf = kometa_video::Av1CdfContext {};
    var last_ctx_id: i64 = -1;
    var last_gen:    i64 = 0;
    var has_ps = false;
    var seg_len: i64 = 0;
    while rc == 2 {
        let tgen: i64 = ((((out4[2] as! u32) as! u64) << 32) | (out4[1] as! u32)) as! i64;
        let _ = mt_fm_run_one_tile(
            out4[0], tgen, out4[3], w, rf, wm, hdec, lr,
            pool.fm_help_meta[..], pool.fm_help_in_cdf[..], pool.fm_help_out_cdf[..], pool.fm_help_tile,
            base_cdf, last_ctx_id, last_gen, has_ps, seg_len,
        );
        rc = ktv_av1_fm_wait_or_pop(jctx, jgen, out4[..]);
    }
    w.mt_ctx_id = -1;
    w.mt_zc = false;
    pool.fm_helping = false;
    return rc != 0;
}

fn fm_wait_job_help(
    pool: Av1MtPool&,
    jctx: i64,
    jgen: i64,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    lr:   kometa_video::Av1LrScratch&,
) -> bool {
    if pool.fm_helping || !pool.fm_workers_on {
        return ktv_av1_fm_wait_job(jctx, jgen) != 0;
    }
    var out4: i32[4] = [0; 4];
    var rc = ktv_av1_fm_wait_or_pop(jctx, jgen, out4[..]);
    if rc != 2 { return rc != 0; }
    var hwm = kometa_video::Av1WedgeMaster { data: [] };
    kometa_video::av1_wedge_master_init(hwm);
    pool.fm_helping = true;
    var hdec = kometa_video::Av1Decoder {};
    kometa_video::av1_lr_scratch_init(lr);
    var base_cdf = kometa_video::Av1CdfContext {};
    var last_ctx_id: i64 = -1;
    var last_gen:    i64 = 0;
    var has_ps = false;
    var seg_len: i64 = 0;
    while rc == 2 {
        let tgen: i64 = ((((out4[2] as! u32) as! u64) << 32) | (out4[1] as! u32)) as! i64;
        let _ = mt_fm_run_one_tile(
            out4[0], tgen, out4[3], w, rf, hwm, hdec, lr,
            pool.fm_help_meta[..], pool.fm_help_in_cdf[..], pool.fm_help_out_cdf[..], pool.fm_help_tile,
            base_cdf, last_ctx_id, last_gen, has_ps, seg_len,
        );
        rc = ktv_av1_fm_wait_or_pop(jctx, jgen, out4[..]);
    }
    w.mt_ctx_id = -1;
    w.mt_zc = false;
    pool.fm_helping = false;
    return rc != 0;
}

fn fm_start_workers(pool: Av1MtPool&) {
    if pool.fm_workers_on || pool.num_workers < 1 { return; }
    ktv_av1_fm_reset_queue();
    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    for _ in 0..pool.num_workers {
        let _ = qput(Av1MtTileJob { job_kind: 3, mt_ctx_id: -1, seq_gen: gen });
    }
    pool.fm_workers_on = true;
}

fn fm_stop_workers(pool: Av1MtPool&) {
    if !pool.fm_workers_on { return; }
    ktv_av1_fm_signal_quit();
    for _ in 0..pool.workers.len {
        let _ = qget<Av1MtTileResult>();
    }
    pool.fm_workers_on = false;
}

fn fm_ensure_pixel_pool(pool: Av1MtPool&, w: const kometa_video::Av1TileWork&) -> bool {
    if pool.fm_cap_y >= w.slot_cap_y && pool.fm_cap_uv >= w.slot_cap_uv &&
       pool.fm_y_stride == w.y_stride && pool.fm_uv_stride == w.uv_stride && pool.fm_bd == w.bd {
        return true;
    }
    if pool.fm_disp_head < pool.fm_disp_q.len { return false; }
    pool.fm_y_stride = w.y_stride;
    pool.fm_uv_stride = w.uv_stride;
    pool.fm_cap_y = w.slot_cap_y;
    pool.fm_cap_uv = w.slot_cap_uv;
    pool.fm_bd = w.bd;
    if w.bd > 8 {
        pool.fm_pool_y16.resize(AV1_FM_SLOTS * w.slot_cap_y, 0);
        pool.fm_pool_u16.resize(AV1_FM_SLOTS * w.slot_cap_uv, 0);
        pool.fm_pool_v16.resize(AV1_FM_SLOTS * w.slot_cap_uv, 0);
    } else {
        pool.fm_pool_y.resize(AV1_FM_SLOTS * w.slot_cap_y, 0);
        pool.fm_pool_u.resize(AV1_FM_SLOTS * w.slot_cap_uv, 0);
        pool.fm_pool_v.resize(AV1_FM_SLOTS * w.slot_cap_uv, 0);
    }
    return true;
}

fn fm_release_job_refs(pool: Av1MtPool&, jidx: i64, gen: i64, fslot: i64) {
    if fslot >= 0 && fslot < AV1_FM_SLOTS && pool.fm_slot_refs[fslot] > 0 { pool.fm_slot_refs[fslot] -= 1; }
    for k in 0..7 {
        let rs = pool.fm_jobs[jidx].ref_slots[k];
        if rs >= 0 && rs < AV1_FM_SLOTS && pool.fm_slot_refs[rs] > 0 { pool.fm_slot_refs[rs] -= 1; }
        pool.fm_jobs[jidx].ref_slots[k] = -1;
    }
    for i in 0..8 {
        if pool.fm_dpb_job[i] == (jidx as! i32) && pool.fm_dpb_gen[i] == gen { pool.fm_dpb_job[i] = -1; }
    }
}

fn fm_retire_job_idx(pool: Av1MtPool&, jidx: i64) -> bool {
    guard jidx >= 0 && jidx < pool.fm_jobs.len && pool.fm_jobs[jidx].active else { return true; }
    let ctx_id = pool.fm_jobs[jidx].mt_ctx_id;
    let gen = pool.fm_jobs[jidx].gen;
    let ok_j = ktv_av1_fm_wait_job(ctx_id, gen) != 0;
    let fslot = pool.fm_jobs[jidx].fm_slot;
    if pool.fm_jobs[jidx].refresh_flags != 0 && fslot >= 0 && fslot < AV1_FM_SLOTS {
        let off = fslot * kometa_video::AV1_CDF_U16_LEN;
        let joff = jidx * kometa_video::AV1_CDF_U16_LEN;
        if pool.fm_j_out_cdf.len >= joff + kometa_video::AV1_CDF_U16_LEN {
            pool.fm_slot_cdf[off..(off + kometa_video::AV1_CDF_U16_LEN)].move_from(
                pool.fm_j_out_cdf[joff..(joff + kometa_video::AV1_CDF_U16_LEN)],
            );
        }
    }
    ktv_av1_fm_retire_job(ctx_id, gen);
    fm_release_job_refs(pool, jidx, gen, fslot);
    pool.fm_jobs[jidx].active = false;
    return ok_j;
}

fn fm_pick_free_job(pool: Av1MtPool&) -> i64, bool {
    var oldest:     i64 = -1;
    var oldest_gen: i64 = 0;
    for i in 0..pool.fm_jobs.len {
        if pool.fm_jobs[i].mt_ctx_id < 0 { continue; }
        if !pool.fm_jobs[i].active { return i, true; }
        if oldest < 0 || pool.fm_jobs[i].gen < oldest_gen {
            oldest = i;
            oldest_gen = pool.fm_jobs[i].gen;
        }
    }
    if oldest < 0 { return -1, false; }
    let ok_r = fm_retire_job_idx(pool, oldest);
    return oldest, ok_r;
}

fn fm_pick_free_slot(pool: Av1MtPool&) -> i64 {
    for s in 0..AV1_FM_SLOTS {
        if pool.fm_slot_refs[s] == 0 { return s; }
    }
    var oldest:     i64 = -1;
    var oldest_gen: i64 = 0;
    for i in 0..pool.fm_jobs.len {
        if pool.fm_jobs[i].active && (oldest < 0 || pool.fm_jobs[i].gen < oldest_gen) {
            oldest = i;
            oldest_gen = pool.fm_jobs[i].gen;
        }
    }
    if oldest >= 0 {
        let _ = fm_retire_job_idx(pool, oldest);
        for s in 0..AV1_FM_SLOTS {
            if pool.fm_slot_refs[s] == 0 { return s; }
        }
    }
    return -1;
}

fn fm_wait_display_job(
    pool:     Av1MtPool&,
    entry:    const Av1FmDisplay&,
    can_help: bool,
    w:        kometa_video::Av1TileWork&,
    rf:       kometa_video::Av1RefMvFrame&,
    lr:       kometa_video::Av1LrScratch&,
) -> bool {
    guard entry.job_idx >= 0 && entry.job_idx < pool.fm_jobs.len else { return true; }
    let j = pool.fm_jobs[entry.job_idx];
    if !j.active || j.gen != entry.job_gen { return true; }
    if can_help { return fm_wait_job_help(pool, j.mt_ctx_id, j.gen, w, rf, lr); }
    return ktv_av1_fm_wait_job(j.mt_ctx_id, j.gen) != 0;
}

fn fm_export_display_planes(
    pool:  const Av1MtPool&,
    entry: const Av1FmDisplay&,
    out:   kometa_video::VideoFrame&,
    slot:  i64,
    fmt8:  kometa_video::PixelFormat,
) -> kometa_video::VideoError {
    let cs = kometa_video::color_space_from_mc(entry.matrix_coeffs);
    let rng = if entry.color_range != 0 { kometa_video::ColorRange.Full } else { kometa_video::ColorRange.Limited };
    let sy = slot * pool.fm_cap_y;
    let suv = slot * pool.fm_cap_uv;
    if entry.bit_depth == 10 {
        let fmt10 = kometa_video::format_for_subsampling(entry.ss_hor, entry.ss_ver, entry.monochrome, 10);
        return kometa_video::av1_export_planar_frame_u16_fast(
            out, entry.width, entry.height, fmt10, cs, rng, entry.is_key,
            pool.fm_pool_y16[..], sy, pool.fm_y_stride,
            pool.fm_pool_u16[..], suv, pool.fm_uv_stride,
            pool.fm_pool_v16[..], suv,
        );
    }
    return kometa_video::export_planar_frame(
        out, entry.width, entry.height, fmt8, cs, rng, entry.is_key,
        pool.fm_pool_y[..], sy, pool.fm_y_stride,
        pool.fm_pool_u[..], suv, pool.fm_uv_stride,
        pool.fm_pool_v[..], suv,
    );
}

fn fm_export_display_entry(
    pool:     Av1MtPool&,
    entry:    const Av1FmDisplay&,
    out:      kometa_video::VideoFrame&,
    can_help: bool,
    w:        kometa_video::Av1TileWork&,
    rf:       kometa_video::Av1RefMvFrame&,
    lr:       kometa_video::Av1LrScratch&,
) -> kometa_video::VideoError {
    if !fm_wait_display_job(pool, entry, can_help, w, rf, lr) { return kometa_video::VideoError.CorruptedBitstream; }
    let slot = entry.fm_slot;
    guard slot >= 0 && slot < AV1_FM_SLOTS else { return kometa_video::VideoError.CorruptedBitstream; }
    let fmt8, ok_fmt = kometa_video::av1_dec_pixel_format(entry.monochrome, entry.ss_hor, entry.ss_ver);
    guard (entry.bit_depth == 8 || entry.bit_depth == 10) && ok_fmt else { return kometa_video::VideoError.UnsupportedFormat; }
    let err = fm_export_display_planes(pool, entry, out, slot, fmt8);
    if !kometa_video::ok(err) { return err; }
    out.render_width = if entry.render_width > 0 { entry.render_width } else { entry.width };
    out.render_height = if entry.render_height > 0 { entry.render_height } else { entry.height };
    out.color_primaries = entry.color_primaries;
    out.transfer_chars = entry.transfer_chars;
    out.chroma_sample_pos = entry.chroma_sample_pos;
    return kometa_video::VideoError.Ok;
}

fn av1_mt_pop_output_frame(
    pool:      Av1MtPool&,
    dec:       kometa_video::Av1Decoder&,
    w:         kometa_video::Av1TileWork&,
    out:       kometa_video::VideoFrame&,
    more:      bool&,
    force_all: bool,
) -> kometa_video::VideoError {
    let _ = dec;
    let _ = w;
    let pending = pool.fm_disp_q.len - pool.fm_disp_head;
    if pending <= 0 {
        pool.fm_disp_q.clear();
        pool.fm_disp_head = 0;
        more = false;
        return kometa_video::VideoError.Ok;
    }
    if !force_all && pending < 6 {
        more = false;
        return kometa_video::VideoError.Ok;
    }
    let entry = pool.fm_disp_q[pool.fm_disp_head];
    pool.fm_disp_head += 1;
    if pool.fm_disp_head >= pool.fm_disp_q.len {
        pool.fm_disp_q.clear();
        pool.fm_disp_head = 0;
    }
    var hrf = kometa_video::Av1RefMvFrame {};
    var hlr = kometa_video::Av1LrScratch {};
    let err = fm_export_display_entry(pool, entry, out, !dec.have_hdr, w, hrf, hlr);
    if entry.fm_slot >= 0 && entry.fm_slot < AV1_FM_SLOTS && pool.fm_slot_refs[entry.fm_slot] > 0 {
        pool.fm_slot_refs[entry.fm_slot] -= 1;
    }
    if !kometa_video::ok(err) {
        more = false;
        return err;
    }
    more = true;
    return kometa_video::VideoError.Ok;
}

fn av1_mt_drain_all(
    pool: Av1MtPool&,
    dec:  kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
) -> bool {
    let _ = dec;
    let _ = w;
    let _ = rf;
    if !pool.fm_inited { return true; }
    var all_ok = true;
    for i in 0..pool.fm_jobs.len {
        if pool.fm_jobs[i].active {
            if !fm_retire_job_idx(pool, i) { all_ok = false; }
        }
    }
    fm_stop_workers(pool);
    return all_ok;
}

fn fm_build_tile_order(w: const kometa_video::Av1TileWork&, hdr: const kometa_video::Av1FrameHeader&, order: i32[:]) -> i32 {
    let nt = hdr.tiling.cols * hdr.tiling.rows;
    guard nt > 0 && nt <= order.len else { return 0; }
    var best_t:  i32 = 0;
    var best_sz: i64 = -1;
    for t in 0..nt {
        let sz = w.ts[t].data_end - w.ts[t].data_start;
        if sz > best_sz { best_sz = sz; best_t = t; }
    }
    var n_out: i32 = 0;
    let cu = hdr.tiling.context_update;
    if cu >= 0 && cu < nt {
        order[n_out] = cu;
        n_out += 1;
    }
    if best_t != cu {
        order[n_out] = best_t;
        n_out += 1;
    }
    for t in 0..nt {
        if t == best_t || t == cu { continue; }
        order[n_out] = t;
        n_out += 1;
    }
    return n_out;
}

fn fm_push_display_entry(pool: Av1MtPool&, dec: const kometa_video::Av1Decoder&, fm_slot: i64, jidx: i64, jgen: i64, is_key: bool, meta: const kometa_video::Av1RefMeta&) {
    if fm_slot >= 0 && fm_slot < AV1_FM_SLOTS { pool.fm_slot_refs[fm_slot] += 1; }
    pool.fm_disp_q.push(Av1FmDisplay {
        fm_slot:           fm_slot,
        job_idx:           jidx,
        job_gen:           jgen,
        width:             meta.width,
        height:            meta.height,
        render_width:      meta.render_width,
        render_height:     meta.render_height,
        bit_depth:         dec.seq.bit_depth,
        monochrome:        dec.seq.monochrome,
        ss_hor:            dec.seq.ss_hor,
        ss_ver:            dec.seq.ss_ver,
        matrix_coeffs:     dec.seq.matrix_coeffs,
        color_range:       dec.seq.color_range,
        color_primaries:   dec.seq.color_primaries,
        transfer_chars:    dec.seq.transfer_chars,
        chroma_sample_pos: dec.seq.chroma_sample_pos,
        is_key:            is_key,
    });
}

fn fm_grow_job_meta_a(pool: Av1MtPool&, pkt_len: i64, need_meta: i64, need_actx: i64, need_masks: i64) {
    if pkt_len > pool.fm_pkt_cap {
        let cap: i64 = if pkt_len * 2 > 262144 { pkt_len * 2 } else { 262144 };
        pool.fm_pkt_cap = cap;
        pool.fm_j_pkt.resize(AV1_FM_MAX_JOBS * cap, 0);
    }
    if need_meta > pool.fm_meta_cap {
        let cap: i64 = if need_meta > 2560 { need_meta } else { 2560 };
        pool.fm_meta_cap = cap;
        pool.fm_j_meta.resize(AV1_FM_MAX_JOBS * cap, 0);
    }
    if need_actx > pool.fm_actx_cap {
        pool.fm_actx_cap = need_actx;
        pool.fm_j_actx_y.resize(AV1_FM_MAX_JOBS * need_actx, 2);
        pool.fm_j_actx_uv.resize(AV1_FM_MAX_JOBS * need_actx, 1);
    }
    if need_masks > pool.fm_masks_cap {
        pool.fm_masks_cap = need_masks;
        pool.fm_j_lf_masks.resize(AV1_FM_MAX_JOBS * need_masks, 0);
    }
}

fn fm_grow_job_meta_b(pool: Av1MtPool&, need_cdef: i64, need_lr: i64, need_lvl: i64, need_re_y: i64, need_re_uv: i64) {
    if need_cdef > pool.fm_cdef_cap {
        pool.fm_cdef_cap = need_cdef;
        pool.fm_j_lf_cdef.resize(AV1_FM_MAX_JOBS * need_cdef, 255);
    }
    if need_lr > pool.fm_lr_cap {
        pool.fm_lr_cap = need_lr;
        pool.fm_j_lr_units.resize(AV1_FM_MAX_JOBS * need_lr, 255);
    }
    if need_lvl > pool.fm_lvl_cap {
        pool.fm_lvl_cap = need_lvl;
        pool.fm_j_lf_level.resize(AV1_FM_MAX_JOBS * need_lvl, 0);
    }
    if need_re_y > pool.fm_re_y_cap {
        pool.fm_re_y_cap = need_re_y;
        pool.fm_j_re_y.resize(AV1_FM_MAX_JOBS * need_re_y, 2);
    }
    if need_re_uv > pool.fm_re_uv_cap {
        pool.fm_re_uv_cap = need_re_uv;
        pool.fm_j_re_uv.resize(AV1_FM_MAX_JOBS * need_re_uv, 1);
    }
}

fn fm_grow_job_post_bufs(pool: Av1MtPool&, is10: bool, need_post_y: i64, need_post_uv: i64, need_pre_y: i64, need_pre_uv: i64) {
    if need_post_y > pool.fm_post_cap_y { pool.fm_post_cap_y = need_post_y; }
    if need_post_uv > pool.fm_post_cap_uv { pool.fm_post_cap_uv = need_post_uv; }
    if need_pre_y > pool.fm_pre_cap_y { pool.fm_pre_cap_y = need_pre_y; }
    if need_pre_uv > pool.fm_pre_cap_uv { pool.fm_pre_cap_uv = need_pre_uv; }
    if is10 {
        if pool.fm_post_cap_y > 0 && pool.fm_j_post_y16.len < AV1_FM_MAX_JOBS * pool.fm_post_cap_y {
            pool.fm_j_post_y16.resize(AV1_FM_MAX_JOBS * pool.fm_post_cap_y, 0);
            pool.fm_j_post_u16.resize(AV1_FM_MAX_JOBS * pool.fm_post_cap_uv, 0);
            pool.fm_j_post_v16.resize(AV1_FM_MAX_JOBS * pool.fm_post_cap_uv, 0);
        }
        if pool.fm_pre_cap_y > 0 && pool.fm_j_pre_y16.len < AV1_FM_MAX_JOBS * pool.fm_pre_cap_y {
            pool.fm_j_pre_y16.resize(AV1_FM_MAX_JOBS * pool.fm_pre_cap_y, 0);
            pool.fm_j_pre_u16.resize(AV1_FM_MAX_JOBS * pool.fm_pre_cap_uv, 0);
            pool.fm_j_pre_v16.resize(AV1_FM_MAX_JOBS * pool.fm_pre_cap_uv, 0);
        }
        return;
    }
    if pool.fm_post_cap_y > 0 && pool.fm_j_post_y.len < AV1_FM_MAX_JOBS * pool.fm_post_cap_y {
        pool.fm_j_post_y.resize(AV1_FM_MAX_JOBS * pool.fm_post_cap_y, 0);
        pool.fm_j_post_u.resize(AV1_FM_MAX_JOBS * pool.fm_post_cap_uv, 0);
        pool.fm_j_post_v.resize(AV1_FM_MAX_JOBS * pool.fm_post_cap_uv, 0);
    }
    if pool.fm_pre_cap_y > 0 && pool.fm_j_pre_y.len < AV1_FM_MAX_JOBS * pool.fm_pre_cap_y {
        pool.fm_j_pre_y.resize(AV1_FM_MAX_JOBS * pool.fm_pre_cap_y, 0);
        pool.fm_j_pre_u.resize(AV1_FM_MAX_JOBS * pool.fm_pre_cap_uv, 0);
        pool.fm_j_pre_v.resize(AV1_FM_MAX_JOBS * pool.fm_pre_cap_uv, 0);
    }
}

fn fm_job_needs_grow_post(pool: const Av1MtPool&, is10: bool, need_post_y: i64, need_post_uv: i64, need_pre_y: i64, need_pre_uv: i64) -> bool {
    if need_post_y > pool.fm_post_cap_y || need_post_uv > pool.fm_post_cap_uv { return true; }
    if need_pre_y > pool.fm_pre_cap_y || need_pre_uv > pool.fm_pre_cap_uv { return true; }
    if is10 {
        return need_post_y > pool.fm_j_post_y16.len / AV1_FM_MAX_JOBS || need_pre_y > pool.fm_j_pre_y16.len / AV1_FM_MAX_JOBS;
    }
    return need_post_y > pool.fm_j_post_y.len / AV1_FM_MAX_JOBS || need_pre_y > pool.fm_j_pre_y.len / AV1_FM_MAX_JOBS;
}

fn fm_job_needs_grow_meta(
    pool:       const Av1MtPool&,
    pkt_len:    i64,
    need_meta:  i64,
    need_actx:  i64,
    sb_cnt:     i64,
    sr_cnt:     i64,
    need_lvl:   i64,
    need_re_y:  i64,
    need_re_uv: i64,
) -> bool {
    return pkt_len > pool.fm_pkt_cap || need_meta > pool.fm_meta_cap || need_actx > pool.fm_actx_cap ||
           sb_cnt * 672 > pool.fm_masks_cap || sb_cnt * 4 > pool.fm_cdef_cap || sr_cnt * 108 > pool.fm_lr_cap ||
           need_lvl > pool.fm_lvl_cap || need_re_y > pool.fm_re_y_cap || need_re_uv > pool.fm_re_uv_cap;
}

fn fm_job_calc_post_caps(
    dec:          const kometa_video::Av1Decoder&,
    w:            const kometa_video::Av1TileWork&,
    need_post_y:  i64&,
    need_post_uv: i64&,
    need_pre_y:   i64&,
    need_pre_uv:  i64&,
) {
    let cdef_on = kometa_video::av1_dec_cdef_active(dec.seq, dec.hdr);
    let lr_on = w.restore_planes != 0;
    let need_ip_lr = lr_on && !dec.seq.sb128 && cdef_on && w.y_stride <= 2176 && (!w.has_chroma || (w.ss_ver == 1 && w.uv_stride <= 1152));
    need_post_y = if cdef_on || lr_on { w.slot_cap_y } else { 0 };
    need_post_uv = if cdef_on || lr_on { w.slot_cap_uv } else { 0 };
    need_pre_y = if lr_on && !need_ip_lr { w.slot_cap_y } else { 0 };
    need_pre_uv = if lr_on && !need_ip_lr { w.slot_cap_uv } else { 0 };
}

fn fm_ensure_job_caps(
    pool: Av1MtPool&,
    dec:  const kometa_video::Av1Decoder&,
    w:    const kometa_video::Av1TileWork&,
    pkt:  const u8[:],
) -> bool {
    let hdr = dec.hdr;
    let sb_cnt:    i64 = (w.sb128w as! i64) * w.sb128h;
    let sr_cnt:    i64 = (w.sr_sb128w as! i64) * w.sb128h;
    let need_actx: i64 = (w.sb128w as! i64) * hdr.tiling.rows * 32;
    let need_lvl = w.b4_stride * w.sb128h * 32 * 4;
    let align_h = ((w.bh as! i64) + 31) & ~31;
    let need_re_y = align_h * hdr.tiling.cols;
    let need_re_uv = (align_h >> (w.ss_ver as! u32)) * hdr.tiling.cols;
    let need_meta: i64 = 2048 + (dec.n_tiles_exp as! i64) * 10;
    var need_post_y:  i64 = 0;
    var need_post_uv: i64 = 0;
    var need_pre_y:   i64 = 0;
    var need_pre_uv:  i64 = 0;
    fm_job_calc_post_caps(dec, w, need_post_y, need_post_uv, need_pre_y, need_pre_uv);
    let is10 = w.bd > 8;
    let grow_meta = fm_job_needs_grow_meta(pool, pkt.len, need_meta, need_actx, sb_cnt, sr_cnt, need_lvl, need_re_y, need_re_uv);
    if !grow_meta && !fm_job_needs_grow_post(pool, is10, need_post_y, need_post_uv, need_pre_y, need_pre_uv) { return true; }
    var all_ok = true;
    for i in 0..pool.fm_jobs.len {
        if pool.fm_jobs[i].active && !fm_retire_job_idx(pool, i) { all_ok = false; }
    }
    fm_grow_job_meta_a(pool, pkt.len, need_meta, need_actx, sb_cnt * 672);
    fm_grow_job_meta_b(pool, sb_cnt * 4, sr_cnt * 108, need_lvl, need_re_y, need_re_uv);
    fm_grow_job_post_bufs(pool, is10, need_post_y, need_post_uv, need_pre_y, need_pre_uv);
    return all_ok;
}

fn fm_opt_u8(buf: u8[:], on: bool, off: i64, len: i64) -> u8[:] {
    if on && len > 0 { return buf[off..(off + len)]; }
    return buf[0..0];
}

fn fm_opt_u16(buf: u16[:], on: bool, off: i64, len: i64) -> u16[:] {
    if on && len > 0 { return buf[off..(off + len)]; }
    return buf[0..0];
}

fn fm_setup_job_post_bufs(pool: Av1MtPool&, job_ctx: i64, jidx: i64, is10: bool, lr_on: bool) {
    let py_off = jidx * pool.fm_post_cap_y;
    let puv_off = jidx * pool.fm_post_cap_uv;
    let ly_off = jidx * pool.fm_pre_cap_y;
    let luv_off = jidx * pool.fm_pre_cap_uv;
    let use_pre = lr_on && pool.fm_pre_cap_y > 0;
    ktv_av1_mt_setup_post_bufs(
        job_ctx,
        fm_opt_u8(pool.fm_j_post_y[..], !is10, py_off, pool.fm_post_cap_y),
        fm_opt_u8(pool.fm_j_post_u[..], !is10, puv_off, pool.fm_post_cap_uv),
        fm_opt_u8(pool.fm_j_post_v[..], !is10, puv_off, pool.fm_post_cap_uv),
        fm_opt_u16(pool.fm_j_post_y16[..], is10, py_off, pool.fm_post_cap_y),
        fm_opt_u16(pool.fm_j_post_u16[..], is10, puv_off, pool.fm_post_cap_uv),
        fm_opt_u16(pool.fm_j_post_v16[..], is10, puv_off, pool.fm_post_cap_uv),
        fm_opt_u8(pool.fm_j_pre_y[..], !is10 && use_pre, ly_off, pool.fm_pre_cap_y),
        fm_opt_u8(pool.fm_j_pre_u[..], !is10 && use_pre, luv_off, pool.fm_pre_cap_uv),
        fm_opt_u8(pool.fm_j_pre_v[..], !is10 && use_pre, luv_off, pool.fm_pre_cap_uv),
        fm_opt_u16(pool.fm_j_pre_y16[..], is10 && use_pre, ly_off, pool.fm_pre_cap_y),
        fm_opt_u16(pool.fm_j_pre_u16[..], is10 && use_pre, luv_off, pool.fm_pre_cap_uv),
        fm_opt_u16(pool.fm_j_pre_v16[..], is10 && use_pre, luv_off, pool.fm_pre_cap_uv),
    );
}

fn fm_setup_job_in_cdf(pool: const Av1MtPool&, hdr: const kometa_video::Av1FrameHeader&, w: const kometa_video::Av1TileWork&, in_cdf_s: u16[:]) {
    if hdr.primary_ref_frame == 7 {
        kometa_video::av1_cdf_pack(w.in_cdf, in_cdf_s);
        return;
    }
    let pslot = pool.fm_dpb_slot[hdr.refidx[hdr.primary_ref_frame]];
    if pslot >= 0 && pslot < AV1_FM_SLOTS {
        let off = pslot * kometa_video::AV1_CDF_U16_LEN;
        in_cdf_s.move_from(pool.fm_slot_cdf[off..(off + kometa_video::AV1_CDF_U16_LEN)]);
    }
}

fn fm_setup_job_tile_bufs(
    pool:        Av1MtPool&,
    jidx:        i64,
    job_ctx:     i64,
    dec:         const kometa_video::Av1Decoder&,
    w:           const kometa_video::Av1TileWork&,
    rf:          const kometa_video::Av1RefMvFrame&,
    pkt:         const u8[:],
    cur_fm_slot: i64,
    lf_on:       bool,
    cdef_on:     bool,
    lr_on:       bool,
) {
    let sb_cnt: i64 = (w.sb128w as! i64) * w.sb128h;
    let sr_cnt: i64 = (w.sr_sb128w as! i64) * w.sb128h;
    let need_lvl = w.b4_stride * w.sb128h * 32 * 4;
    let align_h = ((w.bh as! i64) + 31) & ~31;
    let masks_s = pool.fm_j_lf_masks[(jidx * pool.fm_masks_cap)..(jidx * pool.fm_masks_cap + pool.fm_masks_cap)];
    let cdef_s = pool.fm_j_lf_cdef[(jidx * pool.fm_cdef_cap)..(jidx * pool.fm_cdef_cap + pool.fm_cdef_cap)];
    let lr_s = pool.fm_j_lr_units[(jidx * pool.fm_lr_cap)..(jidx * pool.fm_lr_cap + pool.fm_lr_cap)];
    let lvl_s = pool.fm_j_lf_level[(jidx * pool.fm_lvl_cap)..(jidx * pool.fm_lvl_cap + pool.fm_lvl_cap)];
    if lf_on || cdef_on {
        fill(masks_s[0..(sb_cnt * 672)], 0);
        fill(cdef_s[0..(sb_cnt * 4)], 255);
    }
    if lr_on { fill(lr_s[0..(sr_cnt * 108)], 255); }
    if lf_on && need_lvl > 0 { kometa_video::simd_zero_u8(lvl_s[0..need_lvl]); }
    kometa_video::simd_copy_u8(pool.fm_j_pkt[(jidx * pool.fm_pkt_cap)..(jidx * pool.fm_pkt_cap + pkt.len)], pkt);
    ktv_av1_mt_begin_frame(
        job_ctx, pool.fm_pool_y[..], pool.fm_pool_u[..], pool.fm_pool_v[..],
        pool.fm_pool_y16[..], pool.fm_pool_u16[..], pool.fm_pool_v16[..],
        w.slot_cap_y, w.slot_cap_uv, cur_fm_slot, w.y_stride, w.uv_stride,
        w.bd, if w.has_chroma { 1 } else { 0 },
    );
    ktv_av1_mt_setup_tile_bufs(
        job_ctx, pool.fm_j_prev_seg[..], pool.fm_j_cur_seg[..], lvl_s,
        pool.fm_j_re_y[(jidx * pool.fm_re_y_cap)..(jidx * pool.fm_re_y_cap + pool.fm_re_y_cap)],
        pool.fm_j_re_uv[(jidx * pool.fm_re_uv_cap)..(jidx * pool.fm_re_uv_cap + pool.fm_re_uv_cap)],
        pool.fm_j_actx_y[(jidx * pool.fm_actx_cap)..(jidx * pool.fm_actx_cap + pool.fm_actx_cap)],
        pool.fm_j_actx_uv[(jidx * pool.fm_actx_cap)..(jidx * pool.fm_actx_cap + pool.fm_actx_cap)],
        masks_s, cdef_s, lr_s, pool.fm_j_rp_mv[..], pool.fm_j_rp_ref[..],
        w.b4_stride, align_h, rf.rp_stride, rf.rp_frame_len,
        w.ss_hor, w.ss_ver, w.sb128w, w.sb128h, w.sr_sb128w, w.sb128h,
        if dec.seq.sb128 { 1 } else { 0 }, rf.iw8, rf.ih8,
    );
}

fn fm_setup_job_pf(
    job_ctx:     i64,
    num_workers: i64,
    hdr:         const kometa_video::Av1FrameHeader&,
    w:           const kometa_video::Av1TileWork&,
    cur_fm_slot: i64,
    lf_on:       bool,
    cdef_on:     bool,
    lr_on:       bool,
) {
    let lf_uv: i32 = if w.has_chroma && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0) { 1 } else { 0 };
    let cdef_h = w.bh * 4;
    let lr_h = hdr.height;
    ktv_av1_mt_pf_setup(
        job_ctx, (num_workers + 1) as! i32, 0,
        if lf_on { 1 } else { 0 }, w.w4, w.h4, lf_uv, hdr.lf.sharpness,
        hdr.tiling.cols, hdr.tiling.rows, w.sb_shift as! i32,
        hdr.tiling.col_start_sb[..], hdr.tiling.row_start_sb[..],
        if cdef_on { 1 } else { 0 }, w.bw * 4, w.bh * 4, hdr.cdef.damping, 0,
        hdr.cdef.y_strength[..], hdr.cdef.uv_strength[..], cdef_h, cdef_h >> (w.ss_ver as! u32),
        if lr_on { 1 } else { 0 }, cur_fm_slot, hdr.width[1], hdr.height, w.sbh, w.restore_planes,
        if !cdef_on { 1 } else { 0 }, hdr.lr.unit_size[0], hdr.lr.unit_size[1],
        hdr.lr.rest_type[0], hdr.lr.rest_type[1], hdr.lr.rest_type[2], lr_h, (lr_h + w.ss_ver) >> (w.ss_ver as! u32),
    );
}

fn fm_setup_job_bufs(
    pool:        Av1MtPool&,
    jidx:        i64,
    dec:         const kometa_video::Av1Decoder&,
    w:           kometa_video::Av1TileWork&,
    rf:          const kometa_video::Av1RefMvFrame&,
    pkt:         const u8[:],
    cur_fm_slot: i64,
    ref_slots:   const i32[7]&,
    ref_ctxs:    const i32[7]&,
    ref_gens:    const i64[7]&,
    prim_ctx:    i32,
    prim_gen:    i64,
    jgen:        i64,
) {
    let hdr = dec.hdr;
    let lf_on = hdr.lf.level_y[0] != 0 || hdr.lf.level_y[1] != 0;
    let cdef_on = kometa_video::av1_dec_cdef_active(dec.seq, hdr);
    let lr_on = w.restore_planes != 0;
    let job_ctx = pool.fm_jobs[jidx].mt_ctx_id;
    let c_off = jidx * kometa_video::AV1_CDF_U16_LEN;
    let meta_s = pool.fm_j_meta[(jidx * pool.fm_meta_cap)..(jidx * pool.fm_meta_cap + pool.fm_meta_cap)];
    let in_cdf_s = pool.fm_j_in_cdf[c_off..(c_off + kometa_video::AV1_CDF_U16_LEN)];
    let out_cdf_s = pool.fm_j_out_cdf[c_off..(c_off + kometa_video::AV1_CDF_U16_LEN)];
    let pkt_s = pool.fm_j_pkt[(jidx * pool.fm_pkt_cap)..(jidx * pool.fm_pkt_cap + pkt.len)];
    fm_setup_job_tile_bufs(pool, jidx, job_ctx, dec, w, rf, pkt, cur_fm_slot, lf_on, cdef_on, lr_on);
    if cdef_on || lr_on { fm_setup_job_post_bufs(pool, job_ctx, jidx, w.bd > 8, lr_on); }
    fm_setup_job_pf(job_ctx, pool.num_workers, hdr, w, cur_fm_slot, lf_on, cdef_on, lr_on);
    var saved_refs = w.ref_slot;
    w.ref_slot = ref_slots;
    mt_pack_frame_meta(meta_s, dec, w, rf, dec.n_tiles_exp);
    w.ref_slot = saved_refs;
    fm_setup_job_in_cdf(pool, hdr, w, in_cdf_s);
    ktv_av1_mt_setup_frame_ro(job_ctx, meta_s, in_cdf_s, out_cdf_s, pkt_s, dec.n_tiles_exp);
    ktv_av1_fm_init_job(
        job_ctx, jgen, hdr.height, prim_ctx, prim_gen,
        ref_slots[..], ref_ctxs[..], ref_gens[..],
        dec.n_tiles_exp, hdr.tiling.cols, w.sbh, hdr.tiling.context_update,
        if lf_on { 1 } else { 0 }, if cdef_on { 1 } else { 0 }, if lr_on { 1 } else { 0 },
    );
}

fn fm_bind_active_job(pool: const Av1MtPool&, ridx: i64, ctx_out: i32&, gen_out: i64&) {
    let rj = pool.fm_dpb_job[ridx];
    if rj >= 0 && rj < pool.fm_jobs.len && pool.fm_jobs[rj].active && pool.fm_jobs[rj].gen == pool.fm_dpb_gen[ridx] {
        ctx_out = pool.fm_jobs[rj].mt_ctx_id as! i32;
        gen_out = pool.fm_jobs[rj].gen;
    }
}

fn fm_bind_job_refs(
    pool:      Av1MtPool&,
    hdr:       const kometa_video::Av1FrameHeader&,
    is_inter:  bool,
    ref_slots: i32[7]&,
    ref_ctxs:  i32[7]&,
    ref_gens:  i64[7]&,
    prim_ctx:  i32&,
    prim_gen:  i64&,
) {
    if is_inter {
        for r in 0..7 {
            let ridx = hdr.refidx[r];
            if ridx < 0 || ridx >= 8 || pool.fm_dpb_slot[ridx] < 0 { continue; }
            let rs = pool.fm_dpb_slot[ridx];
            ref_slots[r] = rs;
            pool.fm_slot_refs[rs] += 1;
            fm_bind_active_job(pool, ridx, ref_ctxs[r], ref_gens[r]);
        }
    }
    if hdr.primary_ref_frame == 7 { return; }
    let ridx = hdr.refidx[hdr.primary_ref_frame];
    if ridx < 0 || ridx >= 8 { return; }
    fm_bind_active_job(pool, ridx, prim_ctx, prim_gen);
}

fn fm_update_dpb_refresh(
    pool:        Av1MtPool&,
    dec:         kometa_video::Av1Decoder&,
    w:           const kometa_video::Av1TileWork&,
    hdr:         const kometa_video::Av1FrameHeader&,
    cur_fm_slot: i64,
    jidx:        i64,
    jgen:        i64,
    meta:        const kometa_video::Av1RefMeta&,
) {
    for i in 0..8 {
        if (hdr.refresh_frame_flags & (1 << (i as! u32))) == 0 { continue; }
        let old_s = pool.fm_dpb_slot[i];
        if old_s >= 0 && old_s < AV1_FM_SLOTS && pool.fm_slot_refs[old_s] > 0 { pool.fm_slot_refs[old_s] -= 1; }
        pool.fm_dpb_slot[i] = cur_fm_slot as! i32;
        pool.fm_dpb_job[i] = jidx as! i32;
        pool.fm_dpb_gen[i] = jgen;
        pool.fm_slot_refs[cur_fm_slot] += 1;
        dec.ref_frame_map[i] = w.sr_slot as! i32;
        dec.dpb_refs[i] = meta;
        dec.dpb_has_tmv[i] = false;
    }
}

fn fm_dispatch_frame(
    pool: Av1MtPool&,
    dec:  kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    pkt:  const u8[:],
) -> kometa_video::VideoError {
    let hdr = dec.hdr;
    let is_inter = hdr.frame_type != kometa_video::AV1_FRAME_KEY && hdr.frame_type != kometa_video::AV1_FRAME_INTRA;
    if !fm_ensure_pixel_pool(pool, w) || !fm_ensure_job_caps(pool, dec, w, pkt) {
        return kometa_video::VideoError.CorruptedBitstream;
    }
    let jidx, ok_j = fm_pick_free_job(pool);
    guard ok_j && jidx >= 0 else { return kometa_video::VideoError.CorruptedBitstream; }
    let cur_fm_slot = fm_pick_free_slot(pool);
    guard cur_fm_slot >= 0 else { return kometa_video::VideoError.CorruptedBitstream; }
    pool.fm_gen_ctr += 1;
    let jgen = pool.fm_gen_ctr;
    var ref_slots: i32[7] = [-1; 7];
    var ref_ctxs:  i32[7] = [-1; 7];
    var ref_gens:  i64[7] = [0; 7];
    var prim_ctx:  i32    = -1;
    var prim_gen:  i64    = 0;
    fm_bind_job_refs(pool, hdr, is_inter, ref_slots, ref_ctxs, ref_gens, prim_ctx, prim_gen);
    pool.fm_jobs[jidx].active = true;
    pool.fm_jobs[jidx].gen = jgen;
    pool.fm_jobs[jidx].fm_slot = cur_fm_slot;
    pool.fm_jobs[jidx].refresh_flags = hdr.refresh_frame_flags as! i32;
    pool.fm_jobs[jidx].refresh_context = hdr.refresh_context;
    pool.fm_jobs[jidx].ref_slots = ref_slots;
    pool.fm_slot_refs[cur_fm_slot] += 1;
    fm_setup_job_bufs(pool, jidx, dec, w, rf, pkt, cur_fm_slot, ref_slots, ref_ctxs, ref_gens, prim_ctx, prim_gen, jgen);
    var order: i32[64] = [0; 64];
    let n_ord = fm_build_tile_order(w, hdr, order[..]);
    ktv_av1_fm_enqueue_tiles(pool.fm_jobs[jidx].mt_ctx_id, jgen, order[..], n_ord);
    let meta = kometa_video::av1_dec_build_ref_meta(dec, hdr, is_inter);
    fm_update_dpb_refresh(pool, dec, w, hdr, cur_fm_slot, jidx, jgen, meta);
    if hdr.show_frame {
        fm_push_display_entry(pool, dec, cur_fm_slot, jidx, jgen, hdr.frame_type == kometa_video::AV1_FRAME_KEY, meta);
        dec.frame_cnt += 1;
    }
    dec.have_hdr = false;
    dec.tiles_got = 0;
    return kometa_video::VideoError.Ok;
}

fn fm_ensure_free_job(
    pool: Av1MtPool&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    wm:   const kometa_video::Av1WedgeMaster&,
    lr:   kometa_video::Av1LrScratch&,
) {
    var oldest:     i64 = -1;
    var oldest_gen: i64 = 0;
    for i in 0..pool.fm_jobs.len {
        if pool.fm_jobs[i].mt_ctx_id < 0 { continue; }
        if !pool.fm_jobs[i].active { return; }
        if oldest < 0 || pool.fm_jobs[i].gen < oldest_gen {
            oldest = i;
            oldest_gen = pool.fm_jobs[i].gen;
        }
    }
    if oldest >= 0 {
        let _ = fm_wait_job_help_wm(pool, pool.fm_jobs[oldest].mt_ctx_id, oldest_gen, w, rf, lr, wm);
        let _ = fm_retire_job_idx(pool, oldest);
    }
}

fn fm_handle_show_existing(pool: Av1MtPool&, dec: kometa_video::Av1Decoder&, w: kometa_video::Av1TileWork&, rf: kometa_video::Av1RefMvFrame&) -> kometa_video::VideoError {
    let idx = dec.hdr.existing_frame_idx;
    guard idx >= 0 && idx < 8 && pool.fm_dpb_slot[idx] >= 0 else { return kometa_video::VideoError.CorruptedBitstream; }
    let pslot: i64 = pool.fm_dpb_slot[idx];
    var meta = dec.dpb_refs[idx];
    let is_key = meta.frame_type == kometa_video::AV1_FRAME_KEY;
    if meta.film_grain.apply_grain {
        let _ = av1_mt_drain_all(pool, dec, w, rf);
        return kometa_video::VideoError.UnsupportedFormat;
    }
    fm_push_display_entry(pool, dec, pslot, pool.fm_dpb_job[idx], pool.fm_dpb_gen[idx], is_key, meta);
    if is_key {
        meta.showable_frame = false;
        let kj = pool.fm_dpb_job[idx];
        let kg = pool.fm_dpb_gen[idx];
        for i in 0..8 {
            let old_s = pool.fm_dpb_slot[i];
            if old_s >= 0 && old_s < AV1_FM_SLOTS && pool.fm_slot_refs[old_s] > 0 { pool.fm_slot_refs[old_s] -= 1; }
            pool.fm_dpb_slot[i] = pslot as! i32;
            pool.fm_dpb_job[i] = kj;
            pool.fm_dpb_gen[i] = kg;
            pool.fm_slot_refs[pslot] += 1;
            dec.dpb_refs[i] = meta;
            dec.dpb_has_tmv[i] = false;
        }
    }
    dec.have_hdr = false;
    dec.tiles_got = 0;
    dec.last_shown = true;
    dec.frame_cnt += 1;
    return kometa_video::VideoError.Ok;
}

fn fm_try_dispatch_tiles(
    pool:      Av1MtPool&,
    dec:       kometa_video::Av1Decoder&,
    w:         kometa_video::Av1TileWork&,
    rf:        kometa_video::Av1RefMvFrame&,
    wm:        const kometa_video::Av1WedgeMaster&,
    lr:        kometa_video::Av1LrScratch&,
    pkt:       const u8[:],
    out:       kometa_video::VideoFrame&,
    got:       bool&,
    fell_back: bool&,
) -> kometa_video::VideoError {
    if dec.tiles_got < dec.n_tiles_exp { return kometa_video::VideoError.Ok; }
    let hdr = dec.hdr;
    let unsupported_fm = hdr.width[0] != hdr.width[1] || hdr.use_ref_frame_mvs || hdr.seg.enabled ||
                         hdr.allow_intrabc || hdr.film_grain.apply_grain || dec.n_tiles_exp > 64 || w.sbh > 64 ||
                         fm_has_mixed_res_ref(dec) ||
                         (hdr.primary_ref_frame != 7 && pool.fm_dpb_slot[hdr.refidx[hdr.primary_ref_frame]] < 0);
    if unsupported_fm {
        let _ = av1_mt_drain_all(pool, dec, w, rf);
        var shown_dummy = false;
        let ferr = mt_run_tile_frame(pool, dec, w, rf, wm, lr, pkt, out, shown_dummy);
        got = shown_dummy || pool.fm_disp_head < pool.fm_disp_q.len;
        fell_back = true;
        return ferr;
    }
    return fm_dispatch_frame(pool, dec, w, rf, pkt);
}

fn fm_handle_frame_obu(
    pool:      Av1MtPool&,
    dec:       kometa_video::Av1Decoder&,
    w:         kometa_video::Av1TileWork&,
    rf:        kometa_video::Av1RefMvFrame&,
    wm:        const kometa_video::Av1WedgeMaster&,
    lr:        kometa_video::Av1LrScratch&,
    pkt:       const u8[:],
    obu:       const kometa_video::Av1ObuHeader&,
    out:       kometa_video::VideoFrame&,
    got:       bool&,
    fell_back: bool&,
) -> kometa_video::VideoError {
    if obu.obu_type == kometa_video::AV1_OBU_REDUNDANT_FRAME_HDR && dec.have_hdr { return kometa_video::VideoError.Ok; }
    guard dec.seq.valid else { return kometa_video::VideoError.InvalidHeader; }
    var br = kometa_video::Av1BitReader {};
    kometa_video::av1_br_init(br);
    let payload = pkt[obu.payload_start..obu.payload_end];
    if !kometa_video::av1_parse_frame_header(dec.seq, dec.hdr, dec.dpb_refs[..], br, payload, obu.temporal_id, obu.spatial_id) {
        return kometa_video::VideoError.InvalidHeader;
    }
    if dec.hdr.show_existing_frame { return fm_handle_show_existing(pool, dec, w, rf); }
    if obu.obu_type == kometa_video::AV1_OBU_FRAME && !kometa_video::av1_br_byte_align(br, payload) {
        return kometa_video::VideoError.CorruptedBitstream;
    }
    let perr = kometa_video::av1_dec_prepare_frame(dec, w, rf);
    if !kometa_video::ok(perr) { return perr; }
    if obu.obu_type != kometa_video::AV1_OBU_FRAME { return kometa_video::VideoError.Ok; }
    let gerr = kometa_video::av1_dec_parse_tile_grp_obu(dec, w, pkt, br, obu.payload_start, obu.payload_end);
    if !kometa_video::ok(gerr) { return gerr; }
    return fm_try_dispatch_tiles(pool, dec, w, rf, wm, lr, pkt, out, got, fell_back);
}

fn fm_handle_obu(
    pool:      Av1MtPool&,
    dec:       kometa_video::Av1Decoder&,
    w:         kometa_video::Av1TileWork&,
    rf:        kometa_video::Av1RefMvFrame&,
    wm:        const kometa_video::Av1WedgeMaster&,
    lr:        kometa_video::Av1LrScratch&,
    pkt:       const u8[:],
    obu:       const kometa_video::Av1ObuHeader&,
    out:       kometa_video::VideoFrame&,
    got:       bool&,
    fell_back: bool&,
) -> kometa_video::VideoError {
    if obu.obu_type == kometa_video::AV1_OBU_TD {
        dec.have_hdr = false;
        dec.tiles_got = 0;
        return kometa_video::VideoError.Ok;
    }
    if obu.obu_type == kometa_video::AV1_OBU_SEQ_HDR {
        return kometa_video::av1_dec_handle_seq_hdr(dec, pkt, obu.payload_start, obu.payload_end);
    }
    if obu.obu_type == kometa_video::AV1_OBU_METADATA {
        return kometa_video::av1_dec_handle_metadata(pkt, obu.payload_start, obu.payload_end);
    }
    if obu.obu_type == kometa_video::AV1_OBU_FRAME || obu.obu_type == kometa_video::AV1_OBU_FRAME_HDR || obu.obu_type == kometa_video::AV1_OBU_REDUNDANT_FRAME_HDR {
        return fm_handle_frame_obu(pool, dec, w, rf, wm, lr, pkt, obu, out, got, fell_back);
    }
    if obu.obu_type == kometa_video::AV1_OBU_TILE_GRP {
        guard dec.have_hdr else { return kometa_video::VideoError.InvalidHeader; }
        var br = kometa_video::Av1BitReader {};
        kometa_video::av1_br_init(br);
        let gerr = kometa_video::av1_dec_parse_tile_grp_obu(dec, w, pkt, br, obu.payload_start, obu.payload_end);
        if !kometa_video::ok(gerr) { return gerr; }
        return fm_try_dispatch_tiles(pool, dec, w, rf, wm, lr, pkt, out, got, fell_back);
    }
    return kometa_video::VideoError.Ok;
}

fn av1_mt_decode_packet_async(
    pool: Av1MtPool&,
    dec:  kometa_video::Av1Decoder&,
    w:    kometa_video::Av1TileWork&,
    rf:   kometa_video::Av1RefMvFrame&,
    wm:   const kometa_video::Av1WedgeMaster&,
    lr:   kometa_video::Av1LrScratch&,
    pkt:  const u8[:],
    out:  kometa_video::VideoFrame&,
    got:  bool&,
) -> kometa_video::VideoError {
    if pool.num_workers < 1 || pool.mt_ctx_id < 0 {
        let err = av1_mt_decode_packet(pool, dec, w, rf, wm, lr, pkt, out);
        got = dec.last_shown;
        return err;
    }
    fm_ensure_init(pool);
    fm_start_workers(pool);
    if !dec.have_hdr { fm_ensure_free_job(pool, w, rf, wm, lr); }
    dec.last_shown = false;
    guard pkt.len > 0 else { got = false; return kometa_video::VideoError.CorruptedBitstream; }
    var pos: i64 = 0;
    while pos < pkt.len {
        let obu = kometa_video::av1_parse_obu_header(pkt, pos);
        if !obu.ok { got = false; return kometa_video::VideoError.CorruptedBitstream; }
        pos = obu.payload_end;
        var fell_back = false;
        let err = fm_handle_obu(pool, dec, w, rf, wm, lr, pkt, obu, out, got, fell_back);
        if fell_back { return err; }
        if !kometa_video::ok(err) { got = false; return err; }
    }
    got = pool.fm_disp_head < pool.fm_disp_q.len;
    dec.last_shown = got;
    return kometa_video::VideoError.Ok;
}
