// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Opt-in multi-threaded VP9 tile-column and wavefront row-stripe loopfilter decoder.
namespace kometa_av1_mt;

import std;
import kometa_video from "..";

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
extern fn ktv_vp9_mt_commit_tile_rect(
    id:         i64,
    plane:      i64,
    src:        const u16[:],
    src_stride: i64,
    x0:         i64,
    w:          i64,
    h:          i64,
) = "ktv_vp9_mt_commit_tile_rect";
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

// Persistent worker-thread pool for multi-threaded VP9 tile-column and loopfilter decoding.
root struct Vp9MtPool {
    workers:      i64[>..] = [],
    num_workers:  i64      = 0,
    seq_gen:      i64      = 0,
    mt_ctx_id:    i64      = -1,
    lf_masks_u16: u16[>..] = [],
}

struct Vp9MtJob {
    quit:         bool                          = false,
    is_lf:        bool                          = false,
    seq_gen:      i64                           = 0,
    mt_ctx_id:    i64                           = -1,
    tr:           i32                           = 0,
    tc:           i32                           = 0,
    cur_s:        i64                           = 0,
    prev_s:       i64                           = -1,
    y_slot_cap:   i64                           = 0,
    uv_slot_cap:  i64                           = 0,
    mv_slot_cap:  i64                           = 0,
    aligned_cols: i64                           = 0,
    hdr:          kometa_video::Vp9FrameHeader  = kometa_video::Vp9FrameHeader {},
    fc:           kometa_video::Vp9FrameContext = kometa_video::Vp9FrameContext {},
    lfi:          kometa_video::Vp9LfInfo       = kometa_video::Vp9LfInfo {},
    slots:        kometa_video::Vp9SlotMeta[10] = [kometa_video::Vp9SlotMeta {}; 10],
    full_coef:    u8[]                          = [],
    tile_bytes:   u8[]                          = [],
    prev_seg:     u8[]                          = [],
    prev_mvs:     kometa_video::Vp9MvRef[]      = [],
}

struct Vp9MtResult {
    seq_gen:      i64                          = 0,
    is_lf:        bool                         = false,
    tc:           i32                          = 0,
    ok:           bool                         = false,
    col_start:    i32                          = 0,
    col_end:      i32                          = 0,
    mi_cols:      i32                          = 0,
    mi_rows:      i32                          = 0,
    mi_indices:   i32[]                        = [],
    mi_entries:   kometa_video::Vp9ModeInfo[]  = [],
    mi_grid_cols: i32[]                        = [],
    cur_seg_cols: u8[]                         = [],
    cur_mv_cols:  kometa_video::Vp9MvRef[]     = [],
    has_counts:   bool                         = false,
    has_mi:       bool                         = true,
    has_lf_masks: bool                         = false,
    sb_c0:        i64                          = 0,
    sb_c1:        i64                          = 0,
    lf_masks_u16: u16[]                        = [],
    counts:       kometa_video::Vp9FrameCounts = kometa_video::Vp9FrameCounts {},
}

fn vp9_mt_add_i32_arr(dst: i32[:], src: const i32[:]) {
    let n = min(dst.len, src.len);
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

fn vp9_mt_init_col_rows(lw: kometa_video::Vp9TileWork&, job: const Vp9MtJob&, c0: i64, tw: i64) {
    let has_ps = job.prev_seg.len >= job.hdr.mi_rows * tw;
    let has_pm = job.prev_mvs.len >= job.hdr.mi_rows * tw;
    for r in 0..job.hdr.mi_rows {
        let ro = r * job.hdr.mi_cols + c0;
        let lo = r * tw;
        kometa_video::ktv_vp9_fill_i32(lw.mi_grid[ro..ro + tw], -1);
        kometa_video::simd_zero_u8(lw.cur_seg[ro..ro + tw]);
        if has_ps { kometa_video::simd_copy_u8(lw.prev_seg[ro..ro + tw], job.prev_seg[lo..lo + tw]); }
        if has_pm {
            for dx in tw { lw.pool_mv[job.mv_slot_cap + ro + dx] = job.prev_mvs[lo + dx]; }
        }
    }
}

fn vp9_mt_worker_init_grid(lw: kometa_video::Vp9TileWork&, job: const Vp9MtJob&) {
    let n_mi: i64 = job.hdr.mi_rows * job.hdr.mi_cols;
    if lw.mi_pool.len < n_mi { lw.mi_pool.resize(n_mi, kometa_video::Vp9ModeInfo {}); }
    if lw.mi_grid.len < n_mi { lw.mi_grid.resize(n_mi, -1); }
    if lw.cur_seg.len < n_mi { lw.cur_seg.resize(n_mi, 0); }
    if lw.prev_seg.len < n_mi { lw.prev_seg.resize(n_mi, 0); }
    if lw.above_seg.len < job.aligned_cols { lw.above_seg.resize(job.aligned_cols, 0); }
    if lw.above_ctx.len < job.aligned_cols * 6 { lw.above_ctx.resize(job.aligned_cols * 6, 0); }

    let c0 = kometa_video::vp9_tile_offset(job.tc, job.hdr.mi_cols, job.hdr.log2_tile_cols);
    let c1 = kometa_video::vp9_tile_offset(job.tc + 1, job.hdr.mi_cols, job.hdr.log2_tile_cols);
    let tw: i64 = c1 - c0;
    kometa_video::simd_zero_u8(lw.above_seg[c0..c1]);
    for plane in 6 {
        let ab = plane * job.aligned_cols;
        kometa_video::simd_zero_u8(lw.above_ctx[ab + c0..ab + c1]);
    }
    vp9_mt_init_col_rows(lw, job, c0, tw);
}

fn vp9_mt_worker_setup(lw: kometa_video::Vp9TileWork&, job: const Vp9MtJob&) {
    lw.mt_ctx_id = job.mt_ctx_id;
    lw.y_slot_cap = job.y_slot_cap;
    lw.uv_slot_cap = job.uv_slot_cap;
    lw.mv_slot_cap = job.mv_slot_cap;
    lw.slots = job.slots;
    if lw.pool_y.len < job.y_slot_cap { lw.pool_y.resize(job.y_slot_cap, 0); }
    if lw.pool_u.len < job.uv_slot_cap { lw.pool_u.resize(job.uv_slot_cap, 0); }
    if lw.pool_v.len < job.uv_slot_cap { lw.pool_v.resize(job.uv_slot_cap, 0); }
    let need_mv = job.mv_slot_cap * 2;
    if lw.pool_mv.len < need_mv { lw.pool_mv.resize(need_mv, kometa_video::Vp9MvRef {}); }
    let fc_len = min(6336, job.full_coef.len);
    kometa_video::simd_copy_u8(lw.full_coef[0..fc_len], job.full_coef[0..fc_len]);
    vp9_mt_worker_init_grid(lw, job);
}

fn vp9_mt_build_tile_lf_masks(
    lw:      const kometa_video::Vp9TileWork&,
    job:     const Vp9MtJob&,
    sb_c0:   i64,
    sb_c1:   i64,
    out_u16: u16[>..]&,
) {
    let sb_rows: i64 = (job.hdr.mi_rows + 7) / 8;
    let sb_tw:   i64 = sb_c1 - sb_c0;
    out_u16.resize(sb_rows * sb_tw * 72, 0);
    var lfm = kometa_video::Vp9LfMask { .. };
    for r in 0..sb_rows {
        let mi_row = r * 8;
        for sc in 0..sb_tw {
            let mi_col = (sb_c0 + sc) * 8;
            kometa_video::vp9_setup_mask_sb(job.hdr, job.lfi, lw.mi_grid[..], job.hdr.mi_cols, lw.mi_pool[..], mi_row, mi_col, lfm);
            kometa_video::vp9_adjust_mask(job.hdr, mi_row, mi_col, lfm);
            vp9_mt_pack_lf_mask(out_u16[..], (r * sb_tw + sc) * 18, lfm);
        }
    }
}

fn vp9_mt_pack_mi_entries(
    lw:        const kometa_video::Vp9TileWork&,
    mi_rows:   i32,
    mi_cols:   i32,
    c0:        i64,
    tw:        i64,
    grid_cols: i32[>..]&,
    mi_idx:    i32[>..]&,
    mi_ent:    kometa_video::Vp9ModeInfo[>..]&,
) {
    grid_cols.resize(mi_rows * tw, -1);
    for r in 0..mi_rows {
        let ro = r * mi_cols + c0;
        let lo = r * tw;
        for dx in tw {
            let gidx = lw.mi_grid[ro + dx];
            grid_cols[lo + dx] = gidx;
            if gidx == ((ro + dx) as! i32) {
                mi_idx.push(gidx);
                mi_ent.push(lw.mi_pool[gidx]);
            }
        }
    }
}

fn vp9_mt_pack_mi_cols(
    lw:        const kometa_video::Vp9TileWork&,
    job:       const Vp9MtJob&,
    c0:        i64,
    tw:        i64,
    skip_mi:   bool,
    grid_cols: i32[>..]&,
    seg_cols:  u8[>..]&,
    mv_cols:   kometa_video::Vp9MvRef[>..]&,
    mi_idx:    i32[>..]&,
    mi_ent:    kometa_video::Vp9ModeInfo[>..]&,
) {
    let n_tile_mi: i64 = job.hdr.mi_rows * tw;
    if job.hdr.seg.enabled {
        seg_cols.resize(n_tile_mi, 0);
        for r in 0..job.hdr.mi_rows {
            let ro = r * job.hdr.mi_cols + c0;
            let lo = r * tw;
            kometa_video::simd_copy_u8(seg_cols[lo..lo + tw], lw.cur_seg[ro..ro + tw]);
        }
    }
    if !kometa_video::vp9_is_intra_only(job.hdr) {
        mv_cols.resize(n_tile_mi, kometa_video::Vp9MvRef {});
        for r in 0..job.hdr.mi_rows {
            let ro = r * job.hdr.mi_cols + c0;
            let lo = r * tw;
            for dx in tw { mv_cols[lo + dx] = lw.pool_mv[ro + dx]; }
        }
    }
    if !skip_mi {
        vp9_mt_pack_mi_entries(lw, job.hdr.mi_rows, job.hdr.mi_cols, c0, tw, grid_cols, mi_idx, mi_ent);
    }
}

fn vp9_mt_commit_and_pack(
    lw:     const kometa_video::Vp9TileWork&,
    job:    const Vp9MtJob&,
    counts: const kometa_video::Vp9FrameCounts&,
    ok:     bool,
) -> Vp9MtResult {
    let c0 = kometa_video::vp9_tile_offset(job.tc, job.hdr.mi_cols, job.hdr.log2_tile_cols);
    let c1 = kometa_video::vp9_tile_offset(job.tc + 1, job.hdr.mi_cols, job.hdr.log2_tile_cols);
    if !ok {
        return Vp9MtResult { seq_gen: job.seq_gen, tc: job.tc, ok: false, col_start: c0, col_end: c1 };
    }
    let m = job.slots[job.cur_s];
    let x0: i64 = c0 * 8;
    let pw: i64 = (c1 - c0) * 8;
    let ph: i64 = job.hdr.mi_rows * 8;
    ktv_vp9_mt_commit_tile_rect(job.mt_ctx_id, 0, lw.pool_y[..], m.y_stride, x0, pw, ph);
    let cx0 = x0 >> m.ssx;
    let cpw = pw >> m.ssx;
    let cph = ph >> m.ssy;
    ktv_vp9_mt_commit_tile_rect(job.mt_ctx_id, 1, lw.pool_u[..], m.uv_stride, cx0, cpw, cph);
    ktv_vp9_mt_commit_tile_rect(job.mt_ctx_id, 2, lw.pool_v[..], m.uv_stride, cx0, cpw, cph);

    let tw: i64 = c1 - c0;
    let can_lf = job.hdr.mi_rows > 8 && job.hdr.subsampling_x == job.hdr.subsampling_y;
    let do_lf_m = can_lf && job.hdr.lf.filter_level > 0;
    let sb_c0: i64 = (c0 as! i64) / 8;
    let sb_c1: i64 = ((c1 as! i64) + 7) / 8;
    var grid_cols: i32[>..]                       = [];
    var seg_cols:  u8[>..]                        = [];
    var mv_cols:   kometa_video::Vp9MvRef[>..]    = [];
    var mi_idx:    i32[>..]                       = [];
    var mi_ent:    kometa_video::Vp9ModeInfo[>..] = [];
    var lf_u16:    u16[>..]                       = [];
    vp9_mt_pack_mi_cols(lw, job, c0, tw, can_lf, grid_cols, seg_cols, mv_cols, mi_idx, mi_ent);
    if do_lf_m { vp9_mt_build_tile_lf_masks(lw, job, sb_c0, sb_c1, lf_u16); }
    let lf_arr: u16[] = lf_u16[..];
    return Vp9MtResult {
        seq_gen:      job.seq_gen,
        is_lf:        false,
        tc:           job.tc,
        ok:           true,
        col_start:    c0,
        col_end:      c1,
        mi_cols:      job.hdr.mi_cols,
        mi_rows:      job.hdr.mi_rows,
        mi_indices:   copy(mi_idx),
        mi_entries:   copy(mi_ent),
        mi_grid_cols: copy(grid_cols),
        cur_seg_cols: copy(seg_cols),
        cur_mv_cols:  copy(mv_cols),
        has_counts:   !job.hdr.frame_parallel_decoding,
        has_mi:       !can_lf,
        has_lf_masks: do_lf_m,
        sb_c0:        sb_c0,
        sb_c1:        sb_c1,
        lf_masks_u16: copy(lf_arr),
        counts:       counts,
    };
}

thread_fn vp9_mt_worker() {
    var lw = kometa_video::Vp9TileWork { .. };
    var counts = kometa_video::Vp9FrameCounts { .. };
    loop {
        let job = qget<Vp9MtJob>();
        if job.quit { break; }
        if job.is_lf {
            ktv_vp9_mt_lf_worker_run(job.mt_ctx_id);
            let _ = qput(Vp9MtResult { seq_gen: job.seq_gen, is_lf: true, ok: true });
            continue;
        }
        vp9_mt_worker_setup(lw, job);
        if !job.hdr.frame_parallel_decoding { kometa_video::vp9_reset_frame_counts(counts); }
        let ok = kometa_video::vp9_decode_one_tile(
            lw, job.cur_s, job.prev_s, job.hdr, job.fc, counts,
            job.aligned_cols, job.tr, job.tc, job.tile_bytes,
        );
        let _ = qput(vp9_mt_commit_and_pack(lw, job, counts, ok));
    }
}

fn vp9_mt_pack_tile_prev(
    work:    const kometa_video::Vp9TileWork&,
    hdr:     const kometa_video::Vp9FrameHeader&,
    cur_s:   i64,
    prev_s:  i64,
    tc:      i32,
    out_seg: u8[>..]&,
    out_mvs: kometa_video::Vp9MvRef[>..]&,
) {
    out_seg.clear();
    out_mvs.clear();
    let c0 = kometa_video::vp9_tile_offset(tc, hdr.mi_cols, hdr.log2_tile_cols);
    let c1 = kometa_video::vp9_tile_offset(tc + 1, hdr.mi_cols, hdr.log2_tile_cols);
    let tw: i64 = c1 - c0;
    let n:  i64 = hdr.mi_rows * tw;
    if hdr.seg.enabled && hdr.seg.temporal_update && work.prev_seg.len >= hdr.mi_rows * hdr.mi_cols {
        out_seg.resize(n, 0);
        for r in 0..hdr.mi_rows {
            let ro = r * hdr.mi_cols + c0;
            let lo = r * tw;
            out_seg[lo..lo + tw].move_from(work.prev_seg[ro..ro + tw]);
        }
    }
    let pmvo, pmvl = kometa_video::vp9_prev_mv_span(work, cur_s, prev_s);
    if hdr.use_prev_frame_mvs && pmvl >= hdr.mi_rows * hdr.mi_cols {
        out_mvs.resize(n, kometa_video::Vp9MvRef {});
        for r in 0..hdr.mi_rows {
            let ro = pmvo + r * hdr.mi_cols + c0;
            let lo = r * tw;
            for dx in tw { out_mvs[lo + dx] = work.pool_mv[ro + dx]; }
        }
    }
}

fn vp9_mt_merge_lf_masks(pool: Vp9MtPool&, res: const Vp9MtResult&) {
    if !res.has_lf_masks { return; }
    let sb_rows: i64 = (res.mi_rows + 7) / 8;
    let sb_cols: i64 = (res.mi_cols + 7) / 8;
    let sb_tw:   i64 = res.sb_c1 - res.sb_c0;
    let row_u16 = sb_tw * 72;
    for r in 0..sb_rows {
        let s0 = r * row_u16;
        let d0 = (r * sb_cols + res.sb_c0) * 72;
        kometa_video::simd_copy_u16(pool.lf_masks_u16[d0..d0 + row_u16], res.lf_masks_u16[s0..s0 + row_u16]);
    }
}

fn vp9_mt_merge_cols(
    work:  kometa_video::Vp9TileWork&,
    cur_s: i64,
    res:   const Vp9MtResult&,
    tw:    i64,
) {
    let cmvo = cur_s * work.mv_slot_cap;
    let has_seg = res.cur_seg_cols.len >= res.mi_rows * tw;
    let has_mv = res.cur_mv_cols.len >= res.mi_rows * tw;
    for r in 0..res.mi_rows {
        let ro = r * res.mi_cols + res.col_start;
        let lo = r * tw;
        if has_seg { kometa_video::simd_copy_u8(work.cur_seg[ro..ro + tw], res.cur_seg_cols[lo..lo + tw]); }
        if has_mv {
            for dx in tw { work.pool_mv[cmvo + ro + dx] = res.cur_mv_cols[lo + dx]; }
        }
        if res.has_mi {
            for dx in tw { work.mi_grid[ro + dx] = res.mi_grid_cols[lo + dx]; }
        }
    }
}

fn vp9_mt_merge_tile_result(
    pool:   Vp9MtPool&,
    work:   kometa_video::Vp9TileWork&,
    counts: kometa_video::Vp9FrameCounts&,
    cur_s:  i64,
    res:    const Vp9MtResult&,
) {
    let tw: i64 = res.col_end - res.col_start;
    vp9_mt_merge_cols(work, cur_s, res, tw);
    if res.has_mi {
        for i in 0..res.mi_indices.len {
            let idx = res.mi_indices[i];
            work.mi_pool[idx] = res.mi_entries[i];
        }
    }
    vp9_mt_merge_lf_masks(pool, res);
    if res.has_counts { vp9_mt_merge_counts(counts, res.counts); }
}

fn vp9_mt_register_frame(pool: const Vp9MtPool&, work: kometa_video::Vp9TileWork&, cur_s: i64) {
    var ys:  i32[10] = [0; 10];
    var uvs: i32[10] = [0; 10];
    for s in 10 {
        ys[s] = work.slots[s].y_stride as! i32;
        uvs[s] = work.slots[s].uv_stride as! i32;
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
        if work.slots[slot_idx].width != hdr.width || work.slots[slot_idx].height != hdr.height {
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
    if pool.num_workers <= 1 || pool.mt_ctx_id < 0 { return false; }
    if tile_rows != 1 || tile_cols <= 1 || tile_cols > 64 { return false; }
    return vp9_mt_refs_match_size(work, hdr);
}

fn vp9_mt_decode_tiles(
    pool:     Vp9MtPool&,
    work:     kometa_video::Vp9TileWork&,
    cur_s:    i64,
    prev_s:   i64,
    hdr:      const kometa_video::Vp9FrameHeader&,
    fc:       const kometa_video::Vp9FrameContext&,
    lfi:      const kometa_video::Vp9LfInfo&,
    counts:   kometa_video::Vp9FrameCounts&,
    tile_src: const u8[:],
) -> bool {
    let tile_rows: i32 = 1 << hdr.log2_tile_rows;
    let tile_cols: i32 = 1 << hdr.log2_tile_cols;
    if !vp9_mt_can_parallel_tiles(pool, work, hdr, tile_rows, tile_cols) {
        return kometa_video::vp9_decode_tiles(work, cur_s, prev_s, hdr, fc, counts, tile_src);
    }
    let aligned_cols = kometa_video::vp9_prepare_tile_work(work, hdr);
    kometa_video::vp9_build_full_coef_probs(fc, work.full_coef[..]);
    var starts: i64[64] = [0; 64];
    var ends:   i64[64] = [0; 64];
    if !kometa_video::vp9_parse_tile_spans(tile_src, tile_rows, tile_cols, starts[..], ends[..]) {
        return false;
    }

    if hdr.lf.filter_level > 0 && hdr.mi_rows > 8 && hdr.subsampling_x == hdr.subsampling_y {
        let sb_rows:  i64 = (hdr.mi_rows + 7) / 8;
        let sb_cols:  i64 = (hdr.mi_cols + 7) / 8;
        let need_u16: i64 = sb_rows * sb_cols * 72;
        if pool.lf_masks_u16.len < need_u16 { pool.lf_masks_u16.resize(need_u16, 0); }
    }

    vp9_mt_register_frame(pool, work, cur_s);
    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    let fc_arr: u8[] = work.full_coef[..];
    var pseg: u8[>..]                     = [];
    var pmvs: kometa_video::Vp9MvRef[>..] = [];

    for tc in tile_cols {
        vp9_mt_pack_tile_prev(work, hdr, cur_s, prev_s, tc, pseg, pmvs);
        let tbytes: u8[]                     = tile_src[starts[tc]..ends[tc]];
        let ps_arr: u8[]                     = pseg[..];
        let pm_arr: kometa_video::Vp9MvRef[] = pmvs[..];
        let _ = qput(Vp9MtJob {
            seq_gen:      gen,
            mt_ctx_id:    pool.mt_ctx_id,
            tr:           0,
            tc:           tc,
            cur_s:        cur_s,
            prev_s:       prev_s,
            y_slot_cap:   work.y_slot_cap,
            uv_slot_cap:  work.uv_slot_cap,
            mv_slot_cap:  work.mv_slot_cap,
            aligned_cols: aligned_cols,
            hdr:          hdr,
            fc:           fc,
            lfi:          lfi,
            slots:        work.slots,
            full_coef:    copy(fc_arr),
            tile_bytes:   copy(tbytes),
            prev_seg:     copy(ps_arr),
            prev_mvs:     copy(pm_arr),
        });
    }

    var all_ok = true;
    for _ in tile_cols {
        let res = qget<Vp9MtResult>();
        if res.seq_gen == gen && !res.is_lf && res.ok {
            vp9_mt_merge_tile_result(pool, work, counts, cur_s, res);
        } else {
            all_ok = false;
        }
    }
    return all_ok;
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
    if pool.num_workers <= 1 || pool.mt_ctx_id < 0 || sb_rows <= 1 || sb_rows > 256 ||
       dec.hdr.subsampling_x != dec.hdr.subsampling_y {
        kometa_video::vp9_loopfilter_slot(work, dec.hdr, dec.lfi, cur_s);
        return;
    }

    if !masks_ready { vp9_mt_build_frame_lf_masks(pool, dec, work, sb_rows, sb_cols); }

    vp9_mt_register_frame(pool, work, cur_s);
    ktv_vp9_mt_lf_setup(
        pool.mt_ctx_id, sb_rows, sb_cols, dec.hdr.mi_rows,
        dec.hdr.subsampling_x, dec.hdr.subsampling_y, dec.hdr.bit_depth,
        dec.lfi.lim[..], dec.lfi.mblim[..], dec.lfi.hev_thr[..], pool.lf_masks_u16[..],
    );
    pool.seq_gen += 1;
    let gen = pool.seq_gen;
    let n_jobs = if pool.num_workers < sb_rows { pool.num_workers } else { sb_rows };
    for _ in 0..n_jobs {
        let _ = qput(Vp9MtJob { is_lf: true, seq_gen: gen, mt_ctx_id: pool.mt_ctx_id });
    }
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
    if !vp9_mt_decode_tiles(pool, work, cur_s, dec.prev_slot, dec.hdr, dec.fc, dec.lfi, dec.counts, src[ch_end..src.len]) {
        return kometa_video::VideoError.CorruptedBitstream;
    }

    kometa_video::vp9_adapt_frame_probs(dec);
    let masks_ready = par_tiles && dec.hdr.lf.filter_level > 0 && dec.hdr.mi_rows > 8 &&
        dec.hdr.subsampling_x == dec.hdr.subsampling_y;
    vp9_mt_loopfilter_slot(pool, dec, work, cur_s, masks_ready);
    kometa_video::vp9_update_ref_map(dec, cur_s);

    dec.prev_slot = cur_s;
    dec.last_show_frame = dec.hdr.show_frame;
    dec.last_width = dec.hdr.width;
    dec.last_height = dec.hdr.height;
    if dec.hdr.seg.enabled { kometa_video::vp9_swap_seg_maps(work); }
    if !dec.hdr.show_frame { return kometa_video::VideoError.Ok; }

    let err = kometa_video::vp9_export_slot(work, cur_s, out);
    if !kometa_video::ok(err) { return err; }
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
    let cnt = if n_workers > 16 { 16 } else if n_workers > 1 { n_workers } else { 0 };
    if cnt > 1 {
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
        let _ = qput(Vp9MtJob { quit: true });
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
