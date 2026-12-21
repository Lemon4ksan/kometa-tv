// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Opt-in multi-threaded VP9 tile-column and wavefront row-stripe loopfilter decoder.
namespace kometa_av1_mt;

import std;
import kometa_tv from "..";

extern fn ktv_vp9_mt_alloc_ctx() -> i64 = "ktv_vp9_mt_alloc_ctx";
extern fn ktv_vp9_mt_free_ctx(id: i64) = "ktv_vp9_mt_free_ctx";
extern fn ktv_vp9_mt_begin_frame(
    id:          i64,
    pool_y:      u16[:],
    pool_u:      u16[:],
    pool_v:      u16[:],
    y_slot_cap:  i64,
    uv_slot_cap: i64,
    cur_slot:    i64,
    y_strides:   const i32[:],
    uv_strides:  const i32[:],
) = "ktv_vp9_mt_begin_frame";
extern fn ktv_vp9_mt_begin_frame_u8(
    id:          i64,
    pool_y8:     u8[:],
    pool_u8:     u8[:],
    pool_v8:     u8[:],
    y_slot_cap:  i64,
    uv_slot_cap: i64,
    cur_slot:    i64,
    y_strides:   const i32[:],
    uv_strides:  const i32[:],
) = "ktv_vp9_mt_begin_frame_u8";
extern fn ktv_vp9_mt_commit_tile_rect(
    id:         i64,
    plane:      i64,
    src:        const u16[:],
    src_stride: i64,
    x0:         i64,
    w:          i64,
    h:          i64,
) = "ktv_vp9_mt_commit_tile_rect";
extern fn ktv_vp9_mt_commit_tile_rect_u8(
    id:         i64,
    plane:      i64,
    src:        const u8[:],
    src_stride: i64,
    x0:         i64,
    w:          i64,
    h:          i64,
) = "ktv_vp9_mt_commit_tile_rect_u8";
extern fn ktv_vp9_mt_setup_tile_bufs(
    id:           i64,
    full_coef:    const u8[:],
    prev_seg:     const u8[:],
    cur_seg:      u8[:],
    pool_mv0:     u32[:],
    pool_mv1:     u32[:],
    pool_mv_ref:  u8[:],
    mi_grid:      i32[:],
    lf_masks_u16: u16[:],
    mv_slot_cap:  i64,
    mi_rows:      i64,
    mi_cols:      i64,
) = "ktv_vp9_mt_setup_tile_bufs";
extern fn ktv_vp9_mt_pull_full_coef(id: i64, dst: u8[:]) = "ktv_vp9_mt_pull_full_coef";
extern fn ktv_vp9_mt_init_tile_cols(
    id:          i64,
    mi_grid:     i32[:],
    cur_seg:     u8[:],
    prev_seg:    u8[:],
    c0:          i64,
    tw:          i64,
    mi_rows:     i64,
    mi_cols:     i64,
    do_seg:      i32,
    do_prev_seg: i32,
) = "ktv_vp9_mt_init_tile_cols";
extern fn ktv_vp9_mt_commit_seg_u8(
    id:          i64,
    src_cur_seg: const u8[:],
    c0:          i64,
    tw:          i64,
    mi_rows:     i64,
    mi_cols:     i64,
) = "ktv_vp9_mt_commit_seg_u8";
extern fn ktv_vp9_mt_pull_mv_cols(
    id:      i64,
    dst_mv0: u32[:],
    dst_mv1: u32[:],
    dst_ref: u8[:],
    prev_s:  i64,
    c0:      i64,
    tw:      i64,
    mi_rows: i64,
    mi_cols: i64,
) = "ktv_vp9_mt_pull_mv_cols";
extern fn ktv_vp9_mt_commit_mv_cols(
    id:      i64,
    src_mv0: const u32[:],
    src_mv1: const u32[:],
    src_ref: const u8[:],
    c0:      i64,
    tw:      i64,
    mi_rows: i64,
    mi_cols: i64,
) = "ktv_vp9_mt_commit_mv_cols";
extern fn ktv_vp9_mt_commit_mi_grid(
    id:       i64,
    src_grid: const i32[:],
    c0:       i64,
    tw:       i64,
    mi_rows:  i64,
    mi_cols:  i64,
) = "ktv_vp9_mt_commit_mi_grid";
extern fn ktv_vp9_mt_commit_lf_masks(
    id:            i64,
    sb_c0:         i64,
    sb_c1:         i64,
    sb_rows:       i64,
    sb_cols:       i64,
    src_masks_u16: const u16[:],
) = "ktv_vp9_mt_commit_lf_masks";
extern fn ktv_vp9_mt_lf_setup(
    id:        i64,
    sb_rows:   i64,
    sb_cols:   i64,
    mi_rows:   i64,
    ssx:       i32,
    ssy:       i32,
    bd:        i32,
    lim:       const i32[:],
    mblim:     const i32[:],
    hev:       const i32[:],
    masks_u16: const u16[:],
) = "ktv_vp9_mt_lf_setup";
extern fn ktv_vp9_mt_lf_worker_run(id: i64) = "ktv_vp9_mt_lf_worker_run";
extern fn ktv_vp9_mt_set_tiles(
    id:        i64,
    tile_src:  const u8[:],
    starts:    const i64[:],
    ends:      const i64[:],
    tile_cols: i32,
) = "ktv_vp9_mt_set_tiles";
extern fn ktv_vp9_mt_claim_tile(id: i64) -> i32 = "ktv_vp9_mt_claim_tile";
extern fn ktv_vp9_mt_tile_len(id: i64, tc: i32) -> i64 = "ktv_vp9_mt_tile_len";
extern fn ktv_vp9_mt_pull_tile_bytes(id: i64, tc: i32, dst: u8[:]) -> i64 = "ktv_vp9_mt_pull_tile_bytes";
extern fn ktv_vp9_mt_fused_setup(id: i64, n_threads: i32, do_lf: i32) = "ktv_vp9_mt_fused_setup";
extern fn ktv_vp9_mt_tile_barrier(id: i64, ok_flag: i32) -> i32 = "ktv_vp9_mt_tile_barrier";
extern fn ktv_vp9_mt_export_setup(
    id:       i64,
    cur_slot: i32,
    bd:       i32,
    w:        i64,
    h:        i64,
    cw:       i64,
    ch:       i64,
    dst_y:    u8[:],
    dst_u:    u8[:],
    dst_v:    u8[:],
    dst_ys:   i64,
    dst_uvs:  i64,
) -> i32 = "ktv_vp9_mt_export_setup";
extern fn ktv_vp9_mt_export_worker_run(id: i64) = "ktv_vp9_mt_export_worker_run";

const VP9_MT_JOB_QUIT:       i32 = 0;
const VP9_MT_JOB_TILE:       i32 = 1;
const VP9_MT_JOB_LF:         i32 = 2;
const VP9_MT_JOB_TILE_FUSED: i32 = 3;

// Persistent worker-thread pool for multi-threaded VP9 tile-column and loopfilter decoding.
root struct Vp9MtPool {
    workers:      i64[>..] = [],
    num_workers:  i64      = 0,
    seq_gen:      i64      = 0,
    mt_ctx_id:    i64      = -1,
    lf_masks_u16: u16[>..] = [],
    exp_last_cs:  i32      = -1,
    exp_last_cr:  i32      = -1,
}

struct Vp9MtJob {
    kind:         i32  = VP9_MT_JOB_QUIT,
    seq_gen:      i64  = 0,
    mt_ctx_id:    i64  = -1,
    cur_s:        i64  = 0,
    prev_s:       i64  = -1,
    y_slot_cap:   i64  = 0,
    uv_slot_cap:  i64  = 0,
    mv_slot_cap:  i64  = 0,
    aligned_cols: i64  = 0,
    zero_copy:    bool = false,
}

struct Vp9MtTileCtx {
    seq_gen: i64                           = 0,
    hdr:     kometa_video::Vp9FrameHeader  = kometa_video::Vp9FrameHeader {},
    fc:      kometa_video::Vp9FrameContext = kometa_video::Vp9FrameContext {},
    lfi:     kometa_video::Vp9LfInfo       = kometa_video::Vp9LfInfo {},
    slots:   kometa_video::Vp9SlotMeta[10] = [kometa_video::Vp9SlotMeta {}; 10],
}

struct Vp9MtResult {
    seq_gen:    i64  = 0,
    is_lf:      bool = false,
    ok:         bool = false,
    has_counts: bool = false,
    has_mi:     bool = false,
}

struct Vp9MtCountsMsg {
    seq_gen: i64                          = 0,
    counts:  kometa_video::Vp9FrameCounts = kometa_video::Vp9FrameCounts {},
}

struct Vp9MtMiMsg {
    seq_gen:    i64                         = 0,
    mi_indices: i32[]                       = [],
    mi_entries: kometa_video::Vp9ModeInfo[] = [],
}

checkfree inline fn vp9_mt_add_i32_arr(dst: i32[:], src: const i32[:]) {
    let n = min(dst.len, src.len);
    guard n >= 0 && n <= dst.len && n <= src.len else { return; }
    for i in n { dst[i] += src[i]; }
}

fn vp9_mt_merge_counts(dst: kometa_video::Vp9FrameCounts&, src: const kometa_video::Vp9FrameCounts&) {
    vp9_mt_add_i32_arr(dst.intra_inter[..], src.intra_inter[..]);
    vp9_mt_add_i32_arr(dst.comp_inter[..], src.comp_inter[..]);
    vp9_mt_add_i32_arr(dst.comp_ref[..], src.comp_ref[..]);
    vp9_mt_add_i32_arr(dst.single_ref[..], src.single_ref[..]);
    vp9_mt_add_i32_arr(dst.inter_mode[..], src.inter_mode[..]);
    vp9_mt_add_i32_arr(dst.y_mode[..], src.y_mode[..]);
    vp9_mt_add_i32_arr(dst.uv_mode[..], src.uv_mode[..]);
    vp9_mt_add_i32_arr(dst.partition[..], src.partition[..]);
    vp9_mt_add_i32_arr(dst.switchable_interp[..], src.switchable_interp[..]);
    vp9_mt_add_i32_arr(dst.tx_p8x8[..], src.tx_p8x8[..]);
    vp9_mt_add_i32_arr(dst.tx_p16x16[..], src.tx_p16x16[..]);
    vp9_mt_add_i32_arr(dst.tx_p32x32[..], src.tx_p32x32[..]);
    vp9_mt_add_i32_arr(dst.skip[..], src.skip[..]);
    vp9_mt_add_i32_arr(dst.coef[..], src.coef[..]);
    vp9_mt_add_i32_arr(dst.eob_branch[..], src.eob_branch[..]);
    vp9_mt_add_i32_arr(dst.mv_joints[..], src.mv_joints[..]);
    vp9_mt_add_i32_arr(dst.mv_sign[..], src.mv_sign[..]);
    vp9_mt_add_i32_arr(dst.mv_classes[..], src.mv_classes[..]);
    vp9_mt_add_i32_arr(dst.mv_class0[..], src.mv_class0[..]);
    vp9_mt_add_i32_arr(dst.mv_bits[..], src.mv_bits[..]);
    vp9_mt_add_i32_arr(dst.mv_class0_fp[..], src.mv_class0_fp[..]);
    vp9_mt_add_i32_arr(dst.mv_fp[..], src.mv_fp[..]);
    vp9_mt_add_i32_arr(dst.mv_class0_hp[..], src.mv_class0_hp[..]);
    vp9_mt_add_i32_arr(dst.mv_hp[..], src.mv_hp[..]);
}

fn vp9_mt_init_col_rows(
    lw:        kometa_video::Vp9TileWork&,
    mt_ctx_id: i64,
    cur_s:     i64,
    prev_s:    i64,
    hdr:       const kometa_video::Vp9FrameHeader&,
    slots:     const kometa_video::Vp9SlotMeta[10],
    c0:        i64,
    tw:        i64,
    pull_mv:   bool,
) {
    let do_seg:      i32 = if hdr.seg.enabled { 1 } else { 0 };
    let do_prev_seg: i32 = if pull_mv && hdr.seg.enabled && hdr.seg.temporal_update { 1 } else { 0 };
    ktv_vp9_mt_init_tile_cols(
        mt_ctx_id, lw.mi_grid[..], lw.cur_seg[..], lw.prev_seg[..],
        c0, tw, hdr.mi_rows, hdr.mi_cols, do_seg, do_prev_seg,
    );
    if !pull_mv { return; }
    let has_prev_mv = hdr.use_prev_frame_mvs && prev_s >= 0 && prev_s < kometa_video::VP9_POOL_SLOTS &&
        prev_s != cur_s && slots[prev_s].valid &&
        slots[prev_s].mi_rows == hdr.mi_rows && slots[prev_s].mi_cols == hdr.mi_cols;
    if has_prev_mv {
        ktv_vp9_mt_pull_mv_cols(
            mt_ctx_id, lw.pool_mv0[..], lw.pool_mv1[..], lw.pool_mv_ref[..],
            prev_s, c0, tw, hdr.mi_rows, hdr.mi_cols,
        );
    }
}

fn vp9_mt_worker_init_grid(lw: kometa_video::Vp9TileWork&, job: const Vp9MtJob&, tctx: const Vp9MtTileCtx&, tc: i32) {
    let n_mi: i64 = tctx.hdr.mi_rows * tctx.hdr.mi_cols;
    if lw.mi_pool.len < n_mi { lw.mi_pool.resize(n_mi, kometa_video::Vp9ModeInfo {}); }
    if lw.mi_grid.len < n_mi { lw.mi_grid.resize(n_mi, -1); }
    if lw.cur_seg.len < n_mi { lw.cur_seg.resize(n_mi, 0); }
    if lw.prev_seg.len < n_mi { lw.prev_seg.resize(n_mi, 0); }
    if lw.above_seg.len < job.aligned_cols { lw.above_seg.resize(job.aligned_cols, 0); }
    if lw.above_ctx.len < job.aligned_cols * 6 { lw.above_ctx.resize(job.aligned_cols * 6, 0); }

    let c0 = kometa_video::vp9_tile_offset(tc, tctx.hdr.mi_cols, tctx.hdr.log2_tile_cols);
    let c1 = kometa_video::vp9_tile_offset(tc + 1, tctx.hdr.mi_cols, tctx.hdr.log2_tile_cols);
    let tw: i64 = c1 - c0;
    kometa_video::simd_zero_u8(lw.above_seg[c0..c1]);
    for plane in 6 {
        let ab = plane * job.aligned_cols;
        kometa_video::simd_zero_u8(lw.above_ctx[ab + c0..ab + c1]);
    }
    vp9_mt_init_col_rows(lw, job.mt_ctx_id, job.cur_s, job.prev_s, tctx.hdr, tctx.slots, c0, tw, true);
}

fn vp9_mt_worker_alloc_planes(lw: kometa_video::Vp9TileWork&, bd: i32, y_cap: i64, uv_cap: i64) {
    if bd == 8 {
        lw.y8_slot_cap = y_cap;
        lw.uv8_slot_cap = uv_cap;
        if lw.pool_y8.len < y_cap { lw.pool_y8.resize(y_cap, 0); }
        if lw.pool_u8.len < uv_cap { lw.pool_u8.resize(uv_cap, 0); }
        if lw.pool_v8.len < uv_cap { lw.pool_v8.resize(uv_cap, 0); }
        return;
    }
    lw.y_slot_cap = y_cap;
    lw.uv_slot_cap = uv_cap;
    if lw.pool_y.len < y_cap { lw.pool_y.resize(y_cap, 0); }
    if lw.pool_u.len < uv_cap { lw.pool_u.resize(uv_cap, 0); }
    if lw.pool_v.len < uv_cap { lw.pool_v.resize(uv_cap, 0); }
}

fn vp9_mt_worker_setup(lw: kometa_video::Vp9TileWork&, job: const Vp9MtJob&, tctx: const Vp9MtTileCtx&) {
    lw.mt_ctx_id = job.mt_ctx_id;
    lw.mt_zero_copy = job.zero_copy;
    lw.mv_slot_cap = job.mv_slot_cap;
    lw.slots = tctx.slots;
    if !job.zero_copy {
        vp9_mt_worker_alloc_planes(lw, tctx.hdr.bit_depth, job.y_slot_cap, job.uv_slot_cap);
    }
    let need_mv = job.mv_slot_cap * 2;
    if lw.pool_mv0.len < need_mv { lw.pool_mv0.resize(need_mv, 0); }
    if lw.pool_mv1.len < need_mv { lw.pool_mv1.resize(need_mv, 0); }
    if lw.pool_mv_ref.len < need_mv { lw.pool_mv_ref.resize(need_mv, 0); }
    ktv_vp9_mt_pull_full_coef(job.mt_ctx_id, lw.full_coef[..]);
}

fn vp9_mt_build_tile_lf_masks(
    lw:    const kometa_video::Vp9TileWork&,
    hdr:   const kometa_video::Vp9FrameHeader&,
    lfi:   const kometa_video::Vp9LfInfo&,
    dst:   u16[:],
    sb_c0: i64,
    sb_c1: i64,
    dst_s: i64,
    d_off: i64,
) {
    let sb_rows: i64 = (hdr.mi_rows + 7) / 8;
    let sb_tw:   i64 = sb_c1 - sb_c0;
    var lfm = kometa_video::Vp9LfMask { .. };
    for r in 0..sb_rows {
        let mi_row = r * 8;
        for sc in 0..sb_tw {
            let mi_col = (sb_c0 + sc) * 8;
            kometa_video::vp9_setup_mask_sb(hdr, lfi, lw.mi_grid[..], hdr.mi_cols, lw.mi_pool[..], mi_row, mi_col, lfm);
            kometa_video::vp9_adjust_mask(hdr, mi_row, mi_col, lfm);
            vp9_mt_pack_lf_mask(dst, (r * dst_s + d_off + sc) * 18, lfm);
        }
    }
}

fn vp9_mt_pack_mi_entries(
    lw:      const kometa_video::Vp9TileWork&,
    mi_rows: i32,
    mi_cols: i32,
    c0:      i64,
    tw:      i64,
    mi_idx:  i32[>..]&,
    mi_ent:  kometa_video::Vp9ModeInfo[>..]&,
) {
    for r in 0..mi_rows {
        let ro = r * mi_cols + c0;
        for dx in tw {
            let gidx = lw.mi_grid[ro + dx];
            if gidx == ((ro + dx) as! i32) {
                mi_idx.push(gidx);
                mi_ent.push(lw.mi_pool[gidx]);
            }
        }
    }
}

fn vp9_mt_commit_tile(
    lw:     kometa_video::Vp9TileWork&,
    job:    const Vp9MtJob&,
    tctx:   const Vp9MtTileCtx&,
    tc:     i32,
    mi_idx: i32[>..]&,
    mi_ent: kometa_video::Vp9ModeInfo[>..]&,
) {
    let c0 = kometa_video::vp9_tile_offset(tc, tctx.hdr.mi_cols, tctx.hdr.log2_tile_cols);
    let c1 = kometa_video::vp9_tile_offset(tc + 1, tctx.hdr.mi_cols, tctx.hdr.log2_tile_cols);
    let m = tctx.slots[job.cur_s];
    let x0:  i64 = c0 * 8;
    let pw:  i64 = (c1 - c0) * 8;
    let ph:  i64 = tctx.hdr.mi_rows * 8;
    let cx0: i64 = x0 >> m.ssx;
    let cpw: i64 = pw >> m.ssx;
    let cph: i64 = ph >> m.ssy;
    if !lw.mt_zero_copy {
        if tctx.hdr.bit_depth == 8 {
            ktv_vp9_mt_commit_tile_rect_u8(job.mt_ctx_id, 0, lw.pool_y8[..], m.y_stride, x0, pw, ph);
            ktv_vp9_mt_commit_tile_rect_u8(job.mt_ctx_id, 1, lw.pool_u8[..], m.uv_stride, cx0, cpw, cph);
            ktv_vp9_mt_commit_tile_rect_u8(job.mt_ctx_id, 2, lw.pool_v8[..], m.uv_stride, cx0, cpw, cph);
        } else {
            ktv_vp9_mt_commit_tile_rect(job.mt_ctx_id, 0, lw.pool_y[..], m.y_stride, x0, pw, ph);
            ktv_vp9_mt_commit_tile_rect(job.mt_ctx_id, 1, lw.pool_u[..], m.uv_stride, cx0, cpw, cph);
            ktv_vp9_mt_commit_tile_rect(job.mt_ctx_id, 2, lw.pool_v[..], m.uv_stride, cx0, cpw, cph);
        }
    }

    let tw: i64 = c1 - c0;
    if tctx.hdr.seg.enabled {
        ktv_vp9_mt_commit_seg_u8(job.mt_ctx_id, lw.cur_seg[..], c0, tw, tctx.hdr.mi_rows, tctx.hdr.mi_cols);
    }
    if !kometa_video::vp9_is_intra_only(tctx.hdr) {
        ktv_vp9_mt_commit_mv_cols(job.mt_ctx_id, lw.pool_mv0[..], lw.pool_mv1[..], lw.pool_mv_ref[..], c0, tw, tctx.hdr.mi_rows, tctx.hdr.mi_cols);
    }

    let can_lf = tctx.hdr.mi_rows > 8 && tctx.hdr.subsampling_x == tctx.hdr.subsampling_y;
    let do_lf_m = can_lf && tctx.hdr.lf.filter_level > 0;
    if !can_lf {
        ktv_vp9_mt_commit_mi_grid(job.mt_ctx_id, lw.mi_grid[..], c0, tw, tctx.hdr.mi_rows, tctx.hdr.mi_cols);
        vp9_mt_pack_mi_entries(lw, tctx.hdr.mi_rows, tctx.hdr.mi_cols, c0, tw, mi_idx, mi_ent);
    } else if do_lf_m {
        let sb_rows: i64 = (tctx.hdr.mi_rows + 7) / 8;
        let sb_cols: i64 = (tctx.hdr.mi_cols + 7) / 8;
        let sb_c0:   i64 = (c0 as! i64) / 8;
        let sb_c1:   i64 = ((c1 as! i64) + 7) / 8;
        let sb_tw:   i64 = sb_c1 - sb_c0;
        let need_u16 = sb_rows * sb_tw * 72;
        if lw.lf_masks_u16.len < need_u16 { lw.lf_masks_u16.resize(need_u16, 0); }
        vp9_mt_build_tile_lf_masks(lw, tctx.hdr, tctx.lfi, lw.lf_masks_u16[..], sb_c0, sb_c1, sb_tw, 0);
        ktv_vp9_mt_commit_lf_masks(job.mt_ctx_id, sb_c0, sb_c1, sb_rows, sb_cols, lw.lf_masks_u16[..]);
    }
}

fn vp9_mt_worker_run_tiles(
    first_tc: i32,
    job:      const Vp9MtJob&,
    tctx:     const Vp9MtTileCtx&,
    lw:       kometa_video::Vp9TileWork&,
    counts:   kometa_video::Vp9FrameCounts&,
    tile_buf: u8[>..]&,
    mi_idx:   i32[>..]&,
    mi_ent:   kometa_video::Vp9ModeInfo[>..]&,
    did_any:  bool&,
) -> bool {
    var tile_ok = true;
    did_any = false;
    var tc = first_tc;
    loop {
        if tc < 0 { break; }
        did_any = true;
        let tlen = ktv_vp9_mt_tile_len(job.mt_ctx_id, tc);
        if tlen < 0 {
            tile_ok = false;
            break;
        }
        if tile_buf.len < tlen { tile_buf.resize(tlen, 0); }
        if ktv_vp9_mt_pull_tile_bytes(job.mt_ctx_id, tc, tile_buf[..]) != tlen {
            tile_ok = false;
            break;
        }
        vp9_mt_worker_init_grid(lw, job, tctx, tc);
        lw.mt_tile_col = tc;
        let ok_t = kometa_video::vp9_decode_one_tile(
            lw, job.cur_s, job.prev_s, tctx.hdr, tctx.fc, counts,
            job.aligned_cols, 0, tc, tile_buf[0..tlen],
        );
        lw.mt_tile_col = -1;
        if !ok_t {
            tile_ok = false;
            break;
        }
        vp9_mt_commit_tile(lw, job, tctx, tc, mi_idx, mi_ent);
        tc = ktv_vp9_mt_claim_tile(job.mt_ctx_id);
    }
    return tile_ok;
}

fn vp9_mt_send_tile_msgs(
    seq_gen:     i64,
    send_counts: bool,
    send_mi:     bool,
    tile_ok:     bool,
    counts:      const kometa_video::Vp9FrameCounts&,
    mi_idx:      const i32[>..]&,
    mi_ent:      const kometa_video::Vp9ModeInfo[>..]&,
) {
    if send_counts {
        let _ = qput(Vp9MtCountsMsg { seq_gen: seq_gen, counts: counts });
    }
    if send_mi {
        let _ = qput(Vp9MtMiMsg {
            seq_gen:    seq_gen,
            mi_indices: copy(mi_idx),
            mi_entries: copy(mi_ent),
        });
    }
    let _ = qput(Vp9MtResult {
        seq_gen:    seq_gen,
        is_lf:      false,
        ok:         tile_ok,
        has_counts: send_counts,
        has_mi:     send_mi,
    });
}

fn vp9_mt_worker_tile_job(
    job:      const Vp9MtJob&,
    lw:       kometa_video::Vp9TileWork&,
    counts:   kometa_video::Vp9FrameCounts&,
    tile_buf: u8[>..]&,
) {
    let tctx = qget<Vp9MtTileCtx>();
    let first_tc = ktv_vp9_mt_claim_tile(job.mt_ctx_id);
    let need_counts = !tctx.hdr.frame_parallel_decoding;
    let can_lf = tctx.hdr.mi_rows > 8 && tctx.hdr.subsampling_x == tctx.hdr.subsampling_y;
    var mi_idx: i32[>..]                       = [];
    var mi_ent: kometa_video::Vp9ModeInfo[>..] = [];
    var did_any = false;
    var tile_ok = true;
    if first_tc >= 0 {
        vp9_mt_worker_setup(lw, job, tctx);
        if need_counts { kometa_video::vp9_reset_frame_counts(counts); }
        tile_ok = vp9_mt_worker_run_tiles(first_tc, job, tctx, lw, counts, tile_buf, mi_idx, mi_ent, did_any);
        lw.mt_zero_copy = false;
        lw.mt_tile_col = -1;
    }
    if job.kind == VP9_MT_JOB_TILE_FUSED {
        let bar_mask = ktv_vp9_mt_tile_barrier(job.mt_ctx_id, if tile_ok { 1 } else { 0 });
        if (bar_mask & 1) != 0 { ktv_vp9_mt_lf_worker_run(job.mt_ctx_id); }
        if (bar_mask & 2) != 0 { ktv_vp9_mt_export_worker_run(job.mt_ctx_id); }
    }
    vp9_mt_send_tile_msgs(
        job.seq_gen, tile_ok && did_any && need_counts, tile_ok && did_any && !can_lf,
        tile_ok, counts, mi_idx, mi_ent,
    );
}

thread_fn vp9_mt_worker() {
    var lw = kometa_video::Vp9TileWork { .. };
    var counts = kometa_video::Vp9FrameCounts { .. };
    var tile_buf: u8[>..] = [];
    loop {
        let job = qget<Vp9MtJob>();
        if job.kind == VP9_MT_JOB_QUIT { break; }
        if job.kind == VP9_MT_JOB_LF {
            ktv_vp9_mt_lf_worker_run(job.mt_ctx_id);
            let _ = qput(Vp9MtResult { seq_gen: job.seq_gen, is_lf: true, ok: true });
            continue;
        }
        vp9_mt_worker_tile_job(job, lw, counts, tile_buf);
    }
}

fn vp9_mt_merge_mi_msg(work: kometa_video::Vp9TileWork&, msg: const Vp9MtMiMsg&) {
    for i in 0..msg.mi_indices.len {
        let idx = msg.mi_indices[i];
        work.mi_pool[idx] = msg.mi_entries[i];
    }
}

fn vp9_mt_register_frame(pool: const Vp9MtPool&, work: kometa_video::Vp9TileWork&, cur_s: i64, bd: i32) {
    var ys:  i32[10] = [0; 10];
    var uvs: i32[10] = [0; 10];
    for s in 10 {
        ys[s] = work.slots[s].y_stride as! i32;
        uvs[s] = work.slots[s].uv_stride as! i32;
    }
    if bd == 8 {
        ktv_vp9_mt_begin_frame_u8(
            pool.mt_ctx_id, work.pool_y8[..], work.pool_u8[..], work.pool_v8[..],
            work.y8_slot_cap, work.uv8_slot_cap, cur_s, ys[..], uvs[..],
        );
        return;
    }
    ktv_vp9_mt_begin_frame(
        pool.mt_ctx_id, work.pool_y[..], work.pool_u[..], work.pool_v[..],
        work.y_slot_cap, work.uv_slot_cap, cur_s, ys[..], uvs[..],
    );
}

fn vp9_mt_refs_match_size(
    work: const kometa_video::Vp9TileWork&,
    hdr:  const kometa_video::Vp9FrameHeader&,
) -> bool {
    if kometa_video::vp9_is_intra_only(hdr) { return true; }
    for r in 3 {
        let slot_idx: i64 = hdr.ref_frame_idx[r];
        if slot_idx < 0 || slot_idx >= kometa_video::VP9_POOL_SLOTS || !work.slots[slot_idx].valid {
            continue;
        }
        if work.slots[slot_idx].width != hdr.width || work.slots[slot_idx].height != hdr.height ||
           work.slots[slot_idx].bit_depth != hdr.bit_depth {
            return false;
        }
    }
    return true;
}

fn vp9_mt_can_parallel_tiles(
    pool:      const Vp9MtPool&,
    work:      const kometa_video::Vp9TileWork&,
    hdr:       const kometa_video::Vp9FrameHeader&,
    tile_rows: i32,
    tile_cols: i32,
) -> bool {
    if pool.num_workers < 1 || pool.mt_ctx_id < 0 { return false; }
    if tile_rows != 1 || tile_cols <= 1 || tile_cols > 64 { return false; }
    return vp9_mt_refs_match_size(work, hdr);
}

fn vp9_mt_prepare_frame_bufs(
    pool:   Vp9MtPool&,
    work:   kometa_video::Vp9TileWork&,
    hdr:    const kometa_video::Vp9FrameHeader&,
    fc:     const kometa_video::Vp9FrameContext&,
    cur_s:  i64,
    can_lf: bool,
) {
    let n_mi:         i64 = hdr.mi_rows * hdr.mi_cols;
    let aligned_cols: i64 = (hdr.mi_cols + 7) & ~7;
    if work.cur_seg.len != n_mi { work.cur_seg.resize(n_mi, 0); }
    if work.prev_seg.len != n_mi { work.prev_seg.resize(n_mi, 0); }
    if work.mi_pool.len != n_mi {
        work.mi_pool.clear();
        for _ in n_mi { work.mi_pool.push(kometa_video::Vp9ModeInfo { .. }); }
    }
    if work.mi_grid.len != n_mi { work.mi_grid.resize(n_mi, -1); }
    if work.above_seg.len < aligned_cols { work.above_seg.resize(aligned_cols, 0); }
    if work.above_ctx.len < aligned_cols * 6 { work.above_ctx.resize(aligned_cols * 6, 0); }
    kometa_video::vp9_build_full_coef_probs(fc, work.full_coef[..]);
    if hdr.lf.filter_level > 0 && can_lf {
        let sb_rows:  i64 = (hdr.mi_rows + 7) / 8;
        let sb_cols:  i64 = (hdr.mi_cols + 7) / 8;
        let need_u16: i64 = sb_rows * sb_cols * 72;
        if pool.lf_masks_u16.len < need_u16 { pool.lf_masks_u16.resize(need_u16, 0); }
    }
    vp9_mt_register_frame(pool, work, cur_s, hdr.bit_depth);
    ktv_vp9_mt_setup_tile_bufs(
        pool.mt_ctx_id, work.full_coef[..], work.prev_seg[..], work.cur_seg[..],
        work.pool_mv0[..], work.pool_mv1[..], work.pool_mv_ref[..],
        work.mi_grid[..], pool.lf_masks_u16[..],
        work.mv_slot_cap, hdr.mi_rows, hdr.mi_cols,
    );
}

fn vp9_mt_main_decode_tiles(
    pool:         Vp9MtPool&,
    work:         kometa_video::Vp9TileWork&,
    cur_s:        i64,
    prev_s:       i64,
    hdr:          const kometa_video::Vp9FrameHeader&,
    fc:           const kometa_video::Vp9FrameContext&,
    lfi:          const kometa_video::Vp9LfInfo&,
    counts:       kometa_video::Vp9FrameCounts&,
    aligned_cols: i64,
    can_lf:       bool,
    starts:       const i64[:],
    ends:         const i64[:],
    tile_src:     const u8[:],
) -> bool {
    let do_lf_m = can_lf && hdr.lf.filter_level > 0;
    let sb_cols: i64 = (hdr.mi_cols + 7) / 8;
    var ok = true;
    loop {
        let tc = ktv_vp9_mt_claim_tile(pool.mt_ctx_id);
        if tc < 0 { break; }
        let c0 = kometa_video::vp9_tile_offset(tc, hdr.mi_cols, hdr.log2_tile_cols);
        let c1 = kometa_video::vp9_tile_offset(tc + 1, hdr.mi_cols, hdr.log2_tile_cols);
        let tw: i64 = c1 - c0;
        kometa_video::simd_zero_u8(work.above_seg[c0..c1]);
        for plane in 6 {
            let ab = plane * aligned_cols;
            kometa_video::simd_zero_u8(work.above_ctx[ab + c0..ab + c1]);
        }
        vp9_mt_init_col_rows(work, -1, cur_s, prev_s, hdr, work.slots, c0, tw, false);
        if !kometa_video::vp9_decode_one_tile(
            work, cur_s, prev_s, hdr, fc, counts,
            aligned_cols, 0, tc, tile_src[starts[tc]..ends[tc]],
        ) {
            ok = false;
            break;
        }
        if do_lf_m {
            let sb_c0: i64 = (c0 as! i64) / 8;
            let sb_c1: i64 = ((c1 as! i64) + 7) / 8;
            vp9_mt_build_tile_lf_masks(work, hdr, lfi, pool.lf_masks_u16[..], sb_c0, sb_c1, sb_cols, sb_c0);
        }
    }
    return ok;
}

fn vp9_mt_dispatch_tiles(
    pool:         const Vp9MtPool&,
    work:         const kometa_video::Vp9TileWork&,
    gen:          i64,
    n_w:          i64,
    cur_s:        i64,
    prev_s:       i64,
    aligned_cols: i64,
    hdr:          const kometa_video::Vp9FrameHeader&,
    fc:           const kometa_video::Vp9FrameContext&,
    lfi:          const kometa_video::Vp9LfInfo&,
    fused_lf:     bool,
    zero_copy:    bool,
) {
    let y_cap = if hdr.bit_depth == 8 { work.y8_slot_cap } else { work.y_slot_cap };
    let uv_cap = if hdr.bit_depth == 8 { work.uv8_slot_cap } else { work.uv_slot_cap };
    let jkind = if fused_lf { VP9_MT_JOB_TILE_FUSED } else { VP9_MT_JOB_TILE };
    for _ in 0..n_w {
        let _ = qput(Vp9MtTileCtx {
            seq_gen: gen,
            hdr:     hdr,
            fc:      fc,
            lfi:     lfi,
            slots:   work.slots,
        });
    }
    for _ in 0..n_w {
        let _ = qput(Vp9MtJob {
            kind:         jkind,
            seq_gen:      gen,
            mt_ctx_id:    pool.mt_ctx_id,
            cur_s:        cur_s,
            prev_s:       prev_s,
            y_slot_cap:   y_cap,
            uv_slot_cap:  uv_cap,
            mv_slot_cap:  work.mv_slot_cap,
            aligned_cols: aligned_cols,
            zero_copy:    zero_copy,
        });
    }
}

fn vp9_mt_collect_tiles(
    work:   kometa_video::Vp9TileWork&,
    counts: kometa_video::Vp9FrameCounts&,
    gen:    i64,
    n_w:    i64,
) -> bool {
    var all_ok = true;
    for _ in 0..n_w {
        let res = qget<Vp9MtResult>();
        if res.seq_gen != gen || res.is_lf || !res.ok {
            all_ok = false;
        }
        if res.has_counts {
            let cm = qget<Vp9MtCountsMsg>();
            if cm.seq_gen == gen { vp9_mt_merge_counts(counts, cm.counts); }
        }
        if res.has_mi {
            let mm = qget<Vp9MtMiMsg>();
            if mm.seq_gen == gen { vp9_mt_merge_mi_msg(work, mm); }
        }
    }
    return all_ok;
}

fn vp9_mt_can_fast_export(
    pool:    const Vp9MtPool&,
    hdr:     const kometa_video::Vp9FrameHeader&,
    out:     const kometa_video::VideoFrame&,
    sb_rows: i64,
    cw:      i64,
    ch:      i64,
) -> bool {
    guard hdr.show_frame && !hdr.show_existing_frame && sb_rows > 1 else { return false; }
    guard pool.exp_last_cs == hdr.color_space && pool.exp_last_cr == hdr.color_range else { return false; }
    guard out.width == hdr.width && out.height == hdr.height && out.bit_depth == hdr.bit_depth else { return false; }
    guard out.chroma_width == cw && out.chroma_height == ch else { return false; }
    guard out.y_stride > 0 && out.uv_stride > 0 else { return false; }
    return out.y_data.len == out.y_stride * hdr.height &&
        out.u_data.len == out.uv_stride * ch &&
        out.v_data.len == out.uv_stride * ch;
}

fn vp9_mt_setup_fused(
    pool:         Vp9MtPool&,
    cur_s:        i64,
    hdr:          const kometa_video::Vp9FrameHeader&,
    lfi:          const kometa_video::Vp9LfInfo&,
    out:          kometa_video::VideoFrame&,
    sb_rows:      i64,
    sb_cols:      i64,
    cw:           i64,
    ch:           i64,
    n_w:          i64,
    use_lf:       bool,
    can_fast_exp: bool,
    fused_lf:     bool&,
    fused_export: bool&,
) {
    if use_lf {
        ktv_vp9_mt_lf_setup(
            pool.mt_ctx_id, sb_rows, sb_cols, hdr.mi_rows,
            hdr.subsampling_x, hdr.subsampling_y, hdr.bit_depth,
            lfi.lim[..], lfi.mblim[..], lfi.hev_thr[..], pool.lf_masks_u16[..],
        );
        fused_lf = true;
    }
    ktv_vp9_mt_fused_setup(pool.mt_ctx_id, (n_w + 1) as! i32, if use_lf { 1 } else { 0 });
    if can_fast_exp {
        let exp_ok = ktv_vp9_mt_export_setup(
            pool.mt_ctx_id, cur_s as! i32, hdr.bit_depth,
            hdr.width, hdr.height, cw, ch,
            out.y_data[..], out.u_data[..], out.v_data[..],
            out.y_stride, out.uv_stride,
        );
        if exp_ok != 0 { fused_export = true; }
    }
}

fn vp9_mt_finish_fused(mt_ctx_id: i64, main_ok: bool) {
    let bar_mask = ktv_vp9_mt_tile_barrier(mt_ctx_id, if main_ok { 1 } else { 0 });
    if (bar_mask & 1) != 0 { ktv_vp9_mt_lf_worker_run(mt_ctx_id); }
    if (bar_mask & 2) != 0 { ktv_vp9_mt_export_worker_run(mt_ctx_id); }
}

fn vp9_mt_frame_dims(
    hdr:     const kometa_video::Vp9FrameHeader&,
    sb_rows: i64&,
    sb_cols: i64&,
    cw:      i64&,
    ch:      i64&,
    can_lf:  bool&,
) {
    can_lf = hdr.mi_rows > 8 && hdr.subsampling_x == hdr.subsampling_y;
    sb_rows = (hdr.mi_rows + 7) / 8;
    sb_cols = (hdr.mi_cols + 7) / 8;
    cw = (hdr.width + hdr.subsampling_x) >> hdr.subsampling_x;
    ch = (hdr.height + hdr.subsampling_y) >> hdr.subsampling_y;
}

fn vp9_mt_decode_tiles(
    pool:         Vp9MtPool&,
    work:         kometa_video::Vp9TileWork&,
    cur_s:        i64,
    prev_s:       i64,
    hdr:          const kometa_video::Vp9FrameHeader&,
    fc:           const kometa_video::Vp9FrameContext&,
    lfi:          const kometa_video::Vp9LfInfo&,
    counts:       kometa_video::Vp9FrameCounts&,
    tile_src:     const u8[:],
    out:          kometa_video::VideoFrame&,
    fused_lf:     bool&,
    fused_export: bool&,
) -> bool {
    fused_lf = false;
    fused_export = false;
    let tile_rows: i32 = 1 << hdr.log2_tile_rows;
    let tile_cols: i32 = 1 << hdr.log2_tile_cols;
    if !vp9_mt_can_parallel_tiles(pool, work, hdr, tile_rows, tile_cols) {
        return kometa_video::vp9_decode_tiles(work, cur_s, prev_s, hdr, fc, counts, tile_src);
    }
    var starts: i64[64] = [0; 64];
    var ends:   i64[64] = [0; 64];
    if !kometa_video::vp9_parse_tile_spans(tile_src, tile_rows, tile_cols, starts[..], ends[..]) {
        return false;
    }
    let aligned_cols: i64 = (hdr.mi_cols + 7) & ~7;
    var sb_rows: i64 = 0; var sb_cols: i64 = 0; var cw: i64 = 0; var ch: i64 = 0; var can_lf = false;
    vp9_mt_frame_dims(hdr, sb_rows, sb_cols, cw, ch, can_lf);
    vp9_mt_prepare_frame_bufs(pool, work, hdr, fc, cur_s, can_lf);
    ktv_vp9_mt_set_tiles(pool.mt_ctx_id, tile_src, starts[..], ends[..], tile_cols);

    let max_w: i64 = tile_cols - 1;
    let use_lf = can_lf && hdr.lf.filter_level > 0 && sb_rows > 1 && sb_rows <= 256;
    let can_fast_exp = vp9_mt_can_fast_export(pool, hdr, out, sb_rows, cw, ch);
    let use_fused = use_lf || can_fast_exp;
    let n_w = if use_fused { pool.num_workers } else if pool.num_workers < max_w { pool.num_workers } else { max_w };
    if use_fused {
        vp9_mt_setup_fused(pool, cur_s, hdr, lfi, out, sb_rows, sb_cols, cw, ch, n_w, use_lf, can_fast_exp, fused_lf, fused_export);
    }

    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    vp9_mt_dispatch_tiles(pool, work, gen, n_w, cur_s, prev_s, aligned_cols, hdr, fc, lfi, use_fused, (tile_cols & (tile_cols - 1)) == 0);
    let main_ok = vp9_mt_main_decode_tiles(
        pool, work, cur_s, prev_s, hdr, fc, lfi, counts, aligned_cols, can_lf, starts[..], ends[..], tile_src,
    );
    if use_fused { vp9_mt_finish_fused(pool.mt_ctx_id, main_ok); }
    let workers_ok = vp9_mt_collect_tiles(work, counts, gen, n_w);
    return main_ok && workers_ok;
}

fn vp9_mt_pack_lf_mask(dst: u16[:], base: i64, lfm: const kometa_video::Vp9LfMask&) {
    kometa_video::vp9_pack_lf_mask_u16(dst, base, lfm);
}

fn vp9_mt_build_frame_lf_masks(
    pool:    Vp9MtPool&,
    dec:     kometa_video::Vp9Decoder&,
    work:    const kometa_video::Vp9TileWork&,
    sb_rows: i64,
    sb_cols: i64,
) {
    kometa_video::vp9_lf_frame_init(dec.lfi, dec.hdr);
    let need_u16 = sb_rows * sb_cols * 72;
    if pool.lf_masks_u16.len < need_u16 { pool.lf_masks_u16.resize(need_u16, 0); }
    var lfm = kometa_video::Vp9LfMask { .. };
    for r in 0..sb_rows {
        let mi_row = r * 8;
        for c in 0..sb_cols {
            let mi_col = c * 8;
            kometa_video::vp9_setup_mask_sb(dec.hdr, dec.lfi, work.mi_grid[..], dec.hdr.mi_cols, work.mi_pool[..], mi_row, mi_col, lfm);
            kometa_video::vp9_adjust_mask(dec.hdr, mi_row, mi_col, lfm);
            vp9_mt_pack_lf_mask(pool.lf_masks_u16[..], (r * sb_cols + c) * 18, lfm);
        }
    }
}

fn vp9_mt_loopfilter_slot(
    pool:        Vp9MtPool&,
    dec:         kometa_video::Vp9Decoder&,
    work:        kometa_video::Vp9TileWork&,
    cur_s:       i64,
    masks_ready: bool,
) {
    if dec.hdr.lf.filter_level == 0 { return; }
    let sb_rows: i64 = (dec.hdr.mi_rows + 7) / 8;
    let sb_cols: i64 = (dec.hdr.mi_cols + 7) / 8;
    if pool.num_workers < 1 || pool.mt_ctx_id < 0 || sb_rows <= 1 || sb_rows > 256 ||
       dec.hdr.subsampling_x != dec.hdr.subsampling_y {
        kometa_video::vp9_loopfilter_slot(work, dec.hdr, dec.lfi, cur_s);
        return;
    }

    if !masks_ready { vp9_mt_build_frame_lf_masks(pool, dec, work, sb_rows, sb_cols); }

    vp9_mt_register_frame(pool, work, cur_s, dec.hdr.bit_depth);
    ktv_vp9_mt_lf_setup(
        pool.mt_ctx_id, sb_rows, sb_cols, dec.hdr.mi_rows,
        dec.hdr.subsampling_x, dec.hdr.subsampling_y, dec.hdr.bit_depth,
        dec.lfi.lim[..], dec.lfi.mblim[..], dec.lfi.hev_thr[..], pool.lf_masks_u16[..],
    );
    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    let n_jobs = if pool.num_workers < (sb_rows - 1) { pool.num_workers } else { sb_rows - 1 };
    ktv_vp9_mt_fused_setup(pool.mt_ctx_id, (n_jobs + 1) as! i32, 1);
    for _ in 0..n_jobs {
        let _ = qput(Vp9MtJob { kind: VP9_MT_JOB_LF, seq_gen: gen, mt_ctx_id: pool.mt_ctx_id });
    }
    ktv_vp9_mt_lf_worker_run(pool.mt_ctx_id);
    for _ in 0..n_jobs {
        let _ = qget<Vp9MtResult>();
    }
}

fn vp9_mt_decode_frame_body(
    pool:       Vp9MtPool&,
    dec:        kometa_video::Vp9Decoder&,
    work:       kometa_video::Vp9TileWork&,
    was_resync: bool,
    src:        const u8[:],
    out:        kometa_video::VideoFrame&,
) -> kometa_video::VideoError {
    let ch_start = dec.hdr.compressed_header_off;
    let ch_end = ch_start + dec.hdr.first_partition_size;
    let cur_s = kometa_video::vp9_prepare_frame_decode(dec, was_resync, src[ch_start..ch_end]);
    if cur_s == -2 { return kometa_video::VideoError.InvalidHeader; }
    if cur_s < 0 { return kometa_video::VideoError.CorruptedBitstream; }

    kometa_video::vp9_alloc_slot(work, cur_s, dec.hdr);
    let tile_rows: i32 = 1 << dec.hdr.log2_tile_rows;
    let tile_cols: i32 = 1 << dec.hdr.log2_tile_cols;
    let par_tiles = vp9_mt_can_parallel_tiles(pool, work, dec.hdr, tile_rows, tile_cols);
    if par_tiles && dec.hdr.lf.filter_level > 0 { kometa_video::vp9_lf_frame_init(dec.lfi, dec.hdr); }
    var fused_lf = false;
    var fused_export = false;
    if !vp9_mt_decode_tiles(
        pool, work, cur_s, dec.prev_slot, dec.hdr, dec.fc, dec.lfi, dec.counts,
        src[ch_end..src.len], out, fused_lf, fused_export,
    ) {
        return kometa_video::VideoError.CorruptedBitstream;
    }

    kometa_video::vp9_adapt_frame_probs(dec);
    if !fused_lf {
        let masks_ready = par_tiles && dec.hdr.lf.filter_level > 0 && dec.hdr.mi_rows > 8 &&
            dec.hdr.subsampling_x == dec.hdr.subsampling_y;
        vp9_mt_loopfilter_slot(pool, dec, work, cur_s, masks_ready);
    }
    kometa_video::vp9_update_ref_map(dec, cur_s);

    dec.prev_slot = cur_s;
    dec.last_show_frame = dec.hdr.show_frame;
    dec.last_width = dec.hdr.width;
    dec.last_height = dec.hdr.height;
    if dec.hdr.seg.enabled { kometa_video::vp9_swap_seg_maps(work); }
    if !dec.hdr.show_frame { return kometa_video::VideoError.Ok; }

    if fused_export {
        out.keyframe = work.slots[cur_s].keyframe;
        dec.last_shown = true;
        dec.frame_cnt += 1;
        return kometa_video::VideoError.Ok;
    }

    let err = kometa_video::vp9_export_slot(work, cur_s, out);
    if !kometa_video::ok(err) { return err; }
    pool.exp_last_cs = dec.hdr.color_space;
    pool.exp_last_cr = dec.hdr.color_range;
    dec.last_shown = true;
    dec.frame_cnt += 1;
    return kometa_video::VideoError.Ok;
}

fn vp9_mt_decode_single_frame(
    pool: Vp9MtPool&,
    dec:  kometa_video::Vp9Decoder&,
    work: kometa_video::Vp9TileWork&,
    src:  const u8[:],
    out:  kometa_video::VideoFrame&,
) -> kometa_video::VideoError {
    dec.last_shown = false;
    let prev_frame_type = dec.hdr.frame_type;
    let prev_intra_only = dec.hdr.intra_only;

    let was_resync = dec.need_resync;
    let ok_hdr = kometa_video::vp9_parse_uncompressed_header(
        dec.hdr, src, dec.ref_frame_map[..],
        dec.slot_w[..], dec.slot_h[..], dec.slot_ssx[..], dec.slot_ssy[..],
        dec.need_resync, dec.fc, dec.fctx[..],
    );
    if !ok_hdr { return kometa_video::VideoError.InvalidHeader; }

    dec.last_frame_type = prev_frame_type;
    dec.last_intra_only = prev_intra_only;

    if dec.hdr.show_existing_frame {
        let slot_idx: i64 = dec.hdr.frame_to_show_idx;
        if slot_idx < 0 || slot_idx >= kometa_video::VP9_POOL_SLOTS { return kometa_video::VideoError.InvalidHeader; }
        let err = kometa_video::vp9_export_slot(work, slot_idx, out);
        if kometa_video::ok(err) {
            pool.exp_last_cs = -1;
            pool.exp_last_cr = -1;
            dec.last_shown = true;
            dec.frame_cnt += 1;
        }
        return err;
    }

    return vp9_mt_decode_frame_body(pool, dec, work, was_resync, src, out);
}

// Initializes persistent worker threads (`n_workers`) for multi-threaded VP9 decoding.
fn vp9_mt_init(pool: Vp9MtPool&, n_workers: i64) {
    vp9_mt_shutdown(pool);
    let cnt = if n_workers > 16 { 15 } else if n_workers > 1 { n_workers - 1 } else { 0 };
    if cnt >= 1 {
        pool.mt_ctx_id = ktv_vp9_mt_alloc_ctx();
    }
    for _ in 0..cnt {
        pool.workers.push(thread_spawn(vp9_mt_worker));
    }
    pool.num_workers = cnt;
}

// Stops all VP9 worker threads in `pool`, frees the shared MT context, and joins cleanly.
fn vp9_mt_shutdown(pool: Vp9MtPool&) {
    for _ in 0..pool.workers.len {
        let _ = qput(Vp9MtJob { kind: VP9_MT_JOB_QUIT });
    }
    for i in 0..pool.workers.len {
        let _ = thread_wait(pool.workers[i]);
    }
    pool.workers.clear();
    pool.num_workers = 0;
    if pool.mt_ctx_id >= 0 {
        ktv_vp9_mt_free_ctx(pool.mt_ctx_id);
        pool.mt_ctx_id = -1;
    }
}

// Decodes one VP9 packet using parallel tile-column workers and parallel row-stripe loopfilter.
fn vp9_mt_decode_packet(
    pool: Vp9MtPool&,
    dec:  kometa_video::Vp9Decoder&,
    work: kometa_video::Vp9TileWork&,
    pkt:  const u8[:],
    out:  kometa_video::VideoFrame&,
) -> kometa_video::VideoError {
    dec.last_shown = false;
    var starts: i64[8] = [0; 8];
    var sizes:  i64[8] = [0; 8];
    let n = kometa_video::vp9_parse_superframe(pkt, starts[..], sizes[..]);
    guard n > 0 else { return kometa_video::VideoError.CorruptedBitstream; }

    var shown_any = false;
    for i in n {
        let s = starts[i];
        let e = s + sizes[i];
        let err = vp9_mt_decode_single_frame(pool, dec, work, pkt[s..e], out);
        if !kometa_video::ok(err) { return err; }
        if dec.last_shown { shown_any = true; }
    }
    dec.last_shown = shown_any;
    return kometa_video::VideoError.Ok;
}
