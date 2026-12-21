// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Opt-in all-frame wavefront multi-threaded H.264 decoder (I, P, and B frames).
// Main thread owns SPS/PPS state, POC/DPB reference markings, and display-order export;
// workers decode frames concurrently with row-level deblock/col_mv synchronization.
namespace kometa_av1_mt;

import std;
import kometa_tv from "..";

extern fn ktv_h264_mt_alloc_ctx() -> i64 = "ktv_h264_mt_alloc_ctx";
extern fn ktv_h264_mt_free_ctx(id: i64) = "ktv_h264_mt_free_ctx";
extern fn ktv_h264_mt_bind_dpb(
    id:          i64,
    pool_y:      u8[:],
    pool_u:      u8[:],
    pool_v:      u8[:],
    col_mvs_i32: const i32[:],
    num_slots:   i64,
    y_bytes:     i64,
    c_bytes:     i64,
    n4:          i64,
) = "ktv_h264_mt_bind_dpb";
extern fn ktv_h264_mt_bind_bufs(
    id:         i64,
    mt_y:       u8[:],
    mt_u:       u8[:],
    mt_v:       u8[:],
    mt_col_i32: i32[:],
    num_bufs:   i64,
    y_bytes:    i64,
    c_bytes:    i64,
    n4:         i64,
    y_str:      i64,
    c_str:      i64,
    mb_h:       i64,
) -> i32 = "ktv_h264_mt_bind_bufs";
extern fn ktv_h264_mt_reset_buf(id: i64, buf_id: i32, gen: i32) -> i32 = "ktv_h264_mt_reset_buf";
extern fn ktv_h264_mt_abort_buf(id: i64, buf_id: i32, gen: i32) = "ktv_h264_mt_abort_buf";
extern fn ktv_h264_mt_pull_slot(
    id:          i64,
    slot:        i32,
    dst_y:       u8[:],
    dst_u:       u8[:],
    dst_v:       u8[:],
    dst_col_i32: i32[:],
) -> i32 = "ktv_h264_mt_pull_slot";
extern fn ktv_h264_mt_poll_job(id: i64, job_idx: i32) -> i32 = "ktv_h264_mt_poll_job";
extern fn ktv_h264_mt_begin_job(id: i64, job_idx: i32) = "ktv_h264_mt_begin_job";
extern fn ktv_h264_mt_finish_job(id: i64, job_idx: i32, ok_flag: i32) = "ktv_h264_mt_finish_job";
extern fn ktv_h264_mt_wait_job(id: i64, job_idx: i32) -> i32 = "ktv_h264_mt_wait_job";

const H264_MT_MAX_JOBS: i64 = 32;
const H264_MT_MAX_BUFS: i64 = 32;
const H264_MT_OUT_LEAD: i64 = 16;

struct H264MtOutEntry {
    used:            bool = false,
    buf_id:          i32  = -1,
    job_idx:         i32  = -1,
    uid:             i32  = -1,
    poc:             i32  = 0,
    epoch:           i32  = 0,
    keyframe:        bool = false,
    crop_w:          i64  = 0,
    crop_h:          i64  = 0,
    crop_l:          i64  = 0,
    crop_t:          i64  = 0,
    matrix_coeffs:   i32  = 0,
    color_primaries: i32  = 0,
    transfer_chars:  i32  = 0,
    full_range:      bool = false,
}

// Persistent worker-thread pool for multi-threaded wavefront H.264 decoding.
root struct H264MtPool {
    workers:         i64[>..]           = [],
    num_workers:     i64                = 0,
    mt_ctx_id:       i64                = -1,
    mt_y:            u8[>..]            = [],
    mt_u:            u8[>..]            = [],
    mt_v:            u8[>..]            = [],
    mt_col_i32:      i32[>..]           = [],
    col_mvs_packed:  i32[>..]           = [],
    packed_slot_uid: i32[17]            = [-1; 17],
    buf_mb_w:        i64                = 0,
    buf_mb_h:        i64                = 0,
    buf_y_bytes:     i64                = 0,
    buf_c_bytes:     i64                = 0,
    buf_y_str:       i64                = 0,
    buf_c_str:       i64                = 0,
    buf_n4:          i64                = 0,
    buf_num_slots:   i64                = 0,
    next_gen:        i32                = 1,
    cache_gen:       i64                = 0,
    slot_to_buf:     i32[17]            = [-1; 17],
    slot_to_gen:     i32[17]            = [0; 17],
    slot_synced:     bool[17]           = [true; 17],
    job_busy:        bool[32]           = [false; 32],
    job_dst_buf:     i32[32]            = [-1; 32],
    job_ref_bufs:    i32[544]           = [-1; 544],
    active_jobs:     i64                = 0,
    job_seq_ring:    i32[32]            = [-1; 32],
    job_ring_len:    i64                = 0,
    out_q:           H264MtOutEntry[32] = [H264MtOutEntry {}; 32],
    out_len:         i64                = 0,
    sticky_err:      bool               = false,
    last_pushed_uid: i32                = -1,
    last_popped_uid: i32                = -1,
}

struct H264MtJob {
    quit:           bool                          = false,
    mt_ctx_id:      i64                           = -1,
    cache_gen:      i64                           = 0,
    job_idx:        i32                           = -1,
    dst_buf:        i32                           = -1,
    buf_gen:        i32                           = 0,
    is_ref:         bool                          = false,
    avcc_mode:      bool                          = false,
    nal_len_size:   i32                           = 4,
    sps_id:         i32                           = 0,
    pps_id:         i32                           = 0,
    sps:            kometa_video::H264Sps         = kometa_video::h264_empty_sps(),
    pps:            kometa_video::H264Pps         = kometa_video::h264_empty_pps(),
    slots:          kometa_video::H264DpbSlot[17] = [kometa_video::H264DpbSlot {}; 17],
    slot_to_buf:    i32[17]                       = [-1; 17],
    slot_to_gen:    i32[17]                       = [0; 17],
    num_slots:      i64                           = 0,
    mb_w:           i64                           = 0,
    mb_h:           i64                           = 0,
    max_refs:       i32                           = 0,
    prev_poc_msb:   i32                           = 0,
    prev_poc_lsb:   i32                           = 0,
    prev_frame_num: i32                           = 0,
    prev_fn_off:    i32                           = 0,
    max_lt_idx:     i32                           = -1,
    cur_epoch:      i32                           = 0,
    pkt:            u8[]                          = [],
}

fn h264_mt_ensure_i32(buf: i32[>..]&, need: i64, val: i32) {
    if need > 0 && buf.len != need {
        buf.clear();
        buf.resize(need, val);
    }
}

fn h264_mt_ensure_u8(buf: u8[>..]&, need: i64) {
    if need > 0 && buf.len != need {
        buf.clear();
        buf.resize(need, 0);
    }
}

fn h264_mt_ensure_bufs(pool: H264MtPool&, dpb: const kometa_video::H264Dpb&) -> bool {
    guard pool.mt_ctx_id >= 0 && dpb.mb_w > 0 && dpb.mb_h > 0 && dpb.num_slots > 0 else { return false; }
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    if pool.buf_mb_w == dpb.mb_w && pool.buf_mb_h == dpb.mb_h && pool.buf_y_bytes == dpb.y_plane_bytes
        && pool.buf_c_bytes == dpb.c_plane_bytes && pool.buf_num_slots == dpb.num_slots && pool.buf_n4 == n4
        && pool.mt_y.len == H264_MT_MAX_BUFS * dpb.y_plane_bytes {
        return true;
    }
    let y_tot = H264_MT_MAX_BUFS * dpb.y_plane_bytes;
    let c_tot = H264_MT_MAX_BUFS * dpb.c_plane_bytes;
    let col_tot = H264_MT_MAX_BUFS * n4 * 4;
    guard y_tot > 0 && c_tot > 0 && col_tot >= 0 else { return false; }
    h264_mt_ensure_u8(pool.mt_y, y_tot);
    h264_mt_ensure_u8(pool.mt_u, c_tot);
    h264_mt_ensure_u8(pool.mt_v, c_tot);
    h264_mt_ensure_i32(pool.mt_col_i32, col_tot, 0);
    h264_mt_ensure_i32(pool.col_mvs_packed, dpb.num_slots * n4 * 4, 0);
    let ok = ktv_h264_mt_bind_bufs(
        pool.mt_ctx_id, pool.mt_y[..], pool.mt_u[..], pool.mt_v[..], pool.mt_col_i32[..],
        H264_MT_MAX_BUFS, dpb.y_plane_bytes, dpb.c_plane_bytes, n4, dpb.y_stride, dpb.c_stride, dpb.mb_h,
    );
    guard ok != 0 else { return false; }
    pool.buf_mb_w = dpb.mb_w;
    pool.buf_mb_h = dpb.mb_h;
    pool.buf_y_bytes = dpb.y_plane_bytes;
    pool.buf_c_bytes = dpb.c_plane_bytes;
    pool.buf_y_str = dpb.y_stride;
    pool.buf_c_str = dpb.c_stride;
    pool.buf_n4 = n4;
    pool.buf_num_slots = dpb.num_slots;
    pool.slot_to_buf = [-1; 17];
    pool.slot_to_gen = [0; 17];
    pool.slot_synced = [true; 17];
    pool.packed_slot_uid = [-1; 17];
    pool.cache_gen += 1;
    return true;
}

fn h264_mt_bind_inline_dpb(pool: H264MtPool&, dpb: kometa_video::H264Dpb&) {
    guard pool.mt_ctx_id >= 0 && dpb.num_slots > 0 && dpb.mb_w > 0 && dpb.mb_h > 0 else { return; }
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    let slot_i32 = n4 * 4;
    h264_mt_ensure_i32(pool.col_mvs_packed, dpb.num_slots * slot_i32, 0);
    for s in 0..dpb.num_slots {
        guard s < 17 else { break; }
        let sl .= dpb.slots[s];
        if sl.used && sl.is_ref && pool.slot_to_buf[s] < 0 && sl.uid != pool.packed_slot_uid[s] {
            let p0 = s * slot_i32;
            let p1 = p0 + slot_i32;
            if p0 >= 0 && p1 <= pool.col_mvs_packed.len {
                kometa_video::h264_dpb_pack_col_mvs(dpb, s as! i32, pool.col_mvs_packed[p0..p1]);
                pool.packed_slot_uid[s] = sl.uid;
            }
        }
    }
    ktv_h264_mt_bind_dpb(
        pool.mt_ctx_id, dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], pool.col_mvs_packed[..],
        dpb.num_slots, dpb.y_plane_bytes, dpb.c_plane_bytes, n4,
    );
}

fn h264_mt_sync_inline_ref(
    job:                 const H264MtJob&,
    ldpb:                kometa_video::H264Dpb&,
    lctx:                kometa_video::H264FrameCtx&,
    col_pull_buf:        i32[>..]&,
    worker_slot_uid:     i32[17]&,
    worker_slot_buf:     i32[17]&,
    worker_slot_gen:     i32[17]&,
    worker_slot_px:      i32[17]&,
    worker_slot_wait_px: i32[17]&,
    worker_slot_col_mby: i32[17]&,
    s:                   i64,
    uid:                 i32,
    slot_i32:            i64,
    fh:                  i32,
    mb_h_i32:            i32,
) -> bool {
    guard s >= 0 && s < 17 else { return false; }
    if worker_slot_uid[s] != uid || worker_slot_buf[s] != -1 {
        if !kometa_video::h264_dpb_ensure_planes(ldpb) { return false; }
        h264_mt_ensure_i32(col_pull_buf, slot_i32, 0);
        let yo = s * ldpb.y_plane_bytes;
        let ye = yo + ldpb.y_plane_bytes;
        let co = s * ldpb.c_plane_bytes;
        let ce = co + ldpb.c_plane_bytes;
        guard yo >= 0 && ye <= ldpb.pool_y.len && co >= 0 && ce <= ldpb.pool_u.len
            && ce <= ldpb.pool_v.len && col_pull_buf.len >= slot_i32 else {
            return false;
        }
        if ktv_h264_mt_pull_slot(
            job.mt_ctx_id, s as! i32,
            ldpb.pool_y[yo..ye], ldpb.pool_u[co..ce], ldpb.pool_v[co..ce], col_pull_buf[0..slot_i32],
        ) == 0 {
            return false;
        }
        kometa_video::h264_dpb_unpack_col_mvs(ldpb, s as! i32, col_pull_buf[0..slot_i32]);
        worker_slot_uid[s] = uid;
        worker_slot_buf[s] = -1;
        worker_slot_gen[s] = 0;
        worker_slot_px[s] = fh;
        worker_slot_wait_px[s] = fh;
        worker_slot_col_mby[s] = mb_h_i32;
    }
    lctx.mt_ref_buf[s] = -1;
    lctx.mt_ref_gen[s] = 0;
    lctx.mt_pulled_px[s] = fh;
    lctx.mt_waited_px[s] = fh;
    lctx.mt_pulled_col_mby[s] = mb_h_i32;
    return true;
}

fn h264_mt_sync_live_ref(
    lctx:                kometa_video::H264FrameCtx&,
    worker_slot_uid:     i32[17]&,
    worker_slot_buf:     i32[17]&,
    worker_slot_gen:     i32[17]&,
    worker_slot_px:      i32[17]&,
    worker_slot_wait_px: i32[17]&,
    worker_slot_col_mby: i32[17]&,
    s:                   i64,
    uid:                 i32,
    rbuf:                i32,
    rgen:                i32,
) {
    guard s >= 0 && s < 17 else { return; }
    if worker_slot_buf[s] != rbuf || worker_slot_gen[s] != rgen || worker_slot_uid[s] != uid {
        worker_slot_buf[s] = rbuf;
        worker_slot_gen[s] = rgen;
        worker_slot_uid[s] = uid;
        worker_slot_px[s] = 0;
        worker_slot_wait_px[s] = 0;
        worker_slot_col_mby[s] = 0;
    }
    lctx.mt_pulled_px[s] = worker_slot_px[s];
    lctx.mt_waited_px[s] = worker_slot_wait_px[s];
    lctx.mt_pulled_col_mby[s] = worker_slot_col_mby[s];
    lctx.mt_ref_buf[s] = rbuf;
    lctx.mt_ref_gen[s] = rgen;
}

fn h264_mt_worker_sync_refs(
    job:                 const H264MtJob&,
    ldpb:                kometa_video::H264Dpb&,
    lctx:                kometa_video::H264FrameCtx&,
    col_pull_buf:        i32[>..]&,
    worker_slot_uid:     i32[17]&,
    worker_slot_buf:     i32[17]&,
    worker_slot_gen:     i32[17]&,
    worker_slot_px:      i32[17]&,
    worker_slot_wait_px: i32[17]&,
    worker_slot_col_mby: i32[17]&,
    worker_cache_gen:    i64&,
) -> bool {
    let slot_i32 = ldpb.mb_w * ldpb.mb_h * 64;
    if worker_cache_gen != job.cache_gen {
        worker_slot_uid = [-1; 17];
        worker_slot_buf = [-1; 17];
        worker_slot_gen = [0; 17];
        worker_slot_px = [0; 17];
        worker_slot_wait_px = [0; 17];
        worker_slot_col_mby = [0; 17];
        worker_cache_gen = job.cache_gen;
    }
    let fh = (job.mb_h * 16) as! i32;
    let mb_h_i32 = job.mb_h as! i32;
    for s in 0..job.num_slots {
        guard s < 17 else { break; }
        let sl .= ldpb.slots[s];
        if !sl.used || !sl.is_ref {
            lctx.mt_ref_buf[s] = -1;
            lctx.mt_ref_gen[s] = 0;
            lctx.mt_pulled_px[s] = 0;
            lctx.mt_waited_px[s] = 0;
            lctx.mt_pulled_col_mby[s] = 0;
            continue;
        }
        let rbuf = job.slot_to_buf[s];
        let rgen = job.slot_to_gen[s];
        if rbuf >= 0 && rgen > 0 {
            h264_mt_sync_live_ref(
                lctx, worker_slot_uid, worker_slot_buf, worker_slot_gen, worker_slot_px,
                worker_slot_wait_px, worker_slot_col_mby, s, sl.uid, rbuf, rgen,
            );
        } else if !h264_mt_sync_inline_ref(
            job, ldpb, lctx, col_pull_buf, worker_slot_uid, worker_slot_buf, worker_slot_gen,
            worker_slot_px, worker_slot_wait_px, worker_slot_col_mby, s, sl.uid, slot_i32, fh, mb_h_i32,
        ) {
            return false;
        }
    }
    return true;
}

fn h264_mt_worker_prepare_job(
    job:  const H264MtJob&,
    ldec: kometa_video::H264Decoder&,
    ldpb: kometa_video::H264Dpb&,
) -> bool {
    guard job.mb_w > 0 && job.mb_h > 0 && job.num_slots > 0 && job.num_slots <= 17 else { return false; }
    let sid: i64 = job.sps_id;
    let pid: i64 = job.pps_id;
    guard sid >= 0 && sid < ldec.sps_tbl.len && pid >= 0 && pid < ldec.pps_tbl.len else { return false; }
    let alloc_planes = !kometa_video::simd_enabled() || job.pps.weighted_bipred_idc == 1;
    if !kometa_video::h264_dpb_configure_ex(ldpb, job.mb_w, job.mb_h, job.max_refs, alloc_planes) { return false; }
    ldpb.slots = job.slots;
    ldpb.prev_poc_msb = job.prev_poc_msb;
    ldpb.prev_poc_lsb = job.prev_poc_lsb;
    ldpb.prev_frame_num = job.prev_frame_num;
    ldpb.prev_fn_off = job.prev_fn_off;
    ldpb.max_lt_idx = job.max_lt_idx;
    ldpb.cur_epoch = job.cur_epoch;
    ldec.avcc_mode = job.avcc_mode;
    ldec.nal_len_size = job.nal_len_size;
    ldec.in_frame = false;
    ldec.mbs_done = 0;
    ldec.has_b_slice = false;
    ldec.slice_id = 0;
    ldec.sps_tbl[sid] = job.sps;
    ldec.pps_tbl[pid] = job.pps;
    return true;
}

fn h264_mt_invalidate_job_refs(
    job:                 const H264MtJob&,
    worker_slot_buf:     const i32[17]&,
    worker_slot_gen:     const i32[17]&,
    worker_slot_px:      i32[17]&,
    worker_slot_wait_px: i32[17]&,
    worker_slot_col_mby: i32[17]&,
) {
    for s in 0..job.num_slots {
        if s < 17 && job.slot_to_buf[s] >= 0 && worker_slot_buf[s] == job.slot_to_buf[s]
            && worker_slot_gen[s] == job.slot_to_gen[s] {
            worker_slot_px[s] = 0;
            worker_slot_wait_px[s] = 0;
            worker_slot_col_mby[s] = 0;
        }
    }
}

fn h264_mt_worker_abort_job(job: const H264MtJob&) -> bool {
    ktv_h264_mt_abort_buf(job.mt_ctx_id, job.dst_buf, job.buf_gen);
    return false;
}

fn h264_mt_save_job_progress(
    job:                 const H264MtJob&,
    lctx:                const kometa_video::H264FrameCtx&,
    worker_slot_buf:     const i32[17]&,
    worker_slot_gen:     const i32[17]&,
    worker_slot_px:      i32[17]&,
    worker_slot_wait_px: i32[17]&,
    worker_slot_col_mby: i32[17]&,
) {
    for s in 0..job.num_slots {
        if s < 17 && job.slot_to_buf[s] >= 0 && worker_slot_buf[s] == job.slot_to_buf[s]
            && worker_slot_gen[s] == job.slot_to_gen[s] {
            if lctx.mt_pulled_px[s] > worker_slot_px[s] { worker_slot_px[s] = lctx.mt_pulled_px[s]; }
            if lctx.mt_waited_px[s] > worker_slot_wait_px[s] { worker_slot_wait_px[s] = lctx.mt_waited_px[s]; }
            if lctx.mt_pulled_col_mby[s] > worker_slot_col_mby[s] {
                worker_slot_col_mby[s] = lctx.mt_pulled_col_mby[s];
            }
        }
    }
}

fn h264_mt_worker_exec(
    job:                 const H264MtJob&,
    ldec:                kometa_video::H264Decoder&,
    ldpb:                kometa_video::H264Dpb&,
    lctx:                kometa_video::H264FrameCtx&,
    col_pull_buf:        i32[>..]&,
    worker_slot_uid:     i32[17]&,
    worker_slot_buf:     i32[17]&,
    worker_slot_gen:     i32[17]&,
    worker_slot_px:      i32[17]&,
    worker_slot_wait_px: i32[17]&,
    worker_slot_col_mby: i32[17]&,
    worker_cache_gen:    i64&,
) -> bool {
    guard job.mt_ctx_id >= 0 && job.dst_buf >= 0 && job.buf_gen > 0 else { return false; }
    if !h264_mt_worker_prepare_job(job, ldec, ldpb) { return h264_mt_worker_abort_job(job); }
    lctx.mt_ctx_id = job.mt_ctx_id;
    lctx.mt_dst_buf = job.dst_buf;
    lctx.mt_buf_gen = job.buf_gen;
    lctx.mt_is_ref = job.is_ref;
    lctx.mt_direct_8x8_inf = job.sps.direct_8x8_inf;
    lctx.mt_deblocked_rows = 0;
    lctx.mt_committed_px = 0;
    lctx.mt_committed_col = 0;
    if !h264_mt_worker_sync_refs(
        job, ldpb, lctx, col_pull_buf, worker_slot_uid, worker_slot_buf, worker_slot_gen,
        worker_slot_px, worker_slot_wait_px, worker_slot_col_mby, worker_cache_gen,
    ) {
        return h264_mt_worker_abort_job(job);
    }
    kometa_video::h264_dpb_snapshot_pocs(ldpb, lctx.mt_snap_uids[..], lctx.mt_snap_pocs[..]);
    let err = kometa_video::h264_decode_pkt_nals(ldec, ldpb, lctx, job.pkt[..]);
    if !kometa_video::ok(err) || !ldec.in_frame {
        h264_mt_invalidate_job_refs(
            job, worker_slot_buf, worker_slot_gen, worker_slot_px, worker_slot_wait_px, worker_slot_col_mby,
        );
        return h264_mt_worker_abort_job(job);
    }
    var dummy_out = kometa_video::VideoFrame { .. };
    var dummy_got = false;
    if !kometa_video::ok(kometa_video::h264_finish_frame(ldec, ldpb, lctx, dummy_out, dummy_got)) {
        return h264_mt_worker_abort_job(job);
    }
    h264_mt_save_job_progress(
        job, lctx, worker_slot_buf, worker_slot_gen, worker_slot_px, worker_slot_wait_px, worker_slot_col_mby,
    );
    return true;
}

thread_fn h264_mt_worker() {
    var ldec = kometa_video::H264Decoder { .. };
    var ldpb = kometa_video::H264Dpb {};
    var lctx = kometa_video::H264FrameCtx {};
    var col_pull_buf:        i32[>..] = [];
    var worker_slot_uid:     i32[17]  = [-1; 17];
    var worker_slot_buf:     i32[17]  = [-1; 17];
    var worker_slot_gen:     i32[17]  = [0; 17];
    var worker_slot_px:      i32[17]  = [0; 17];
    var worker_slot_wait_px: i32[17]  = [0; 17];
    var worker_slot_col_mby: i32[17]  = [0; 17];
    var worker_cache_gen:    i64      = -1;
    kometa_video::h264_ensure_tables(ldec);
    loop {
        let job = qget<H264MtJob>();
        if job.quit { break; }
        let ok = h264_mt_worker_exec(
            job, ldec, ldpb, lctx, col_pull_buf, worker_slot_uid, worker_slot_buf,
            worker_slot_gen, worker_slot_px, worker_slot_wait_px, worker_slot_col_mby, worker_cache_gen,
        );
        ktv_h264_mt_finish_job(job.mt_ctx_id, job.job_idx, if ok { 1 } else { 0 });
    }
}

fn h264_mt_remove_ring(pool: H264MtPool&, jidx: i64) {
    var found: i64 = -1;
    for i in 0..pool.job_ring_len {
        if i < H264_MT_MAX_JOBS && pool.job_seq_ring[i] == jidx {
            found = i;
            break;
        }
    }
    if found < 0 { return; }
    for i in (found + 1)..pool.job_ring_len {
        if i - 1 >= 0 && i < H264_MT_MAX_JOBS { pool.job_seq_ring[i - 1] = pool.job_seq_ring[i]; }
    }
    pool.job_ring_len -= 1;
    if pool.job_ring_len >= 0 && pool.job_ring_len < H264_MT_MAX_JOBS {
        pool.job_seq_ring[pool.job_ring_len] = -1;
    }
}

fn h264_mt_release_job(pool: H264MtPool&, jidx: i64) {
    guard jidx >= 0 && jidx < H264_MT_MAX_JOBS else { return; }
    if pool.job_busy[jidx] {
        pool.job_busy[jidx] = false;
        pool.job_dst_buf[jidx] = -1;
        let base = jidx * 17;
        for s in 17 {
            if base + s < pool.job_ref_bufs.len { pool.job_ref_bufs[base + s] = -1; }
        }
        pool.active_jobs -= 1;
    }
    for i in H264_MT_MAX_BUFS {
        if pool.out_q[i].used && pool.out_q[i].job_idx == jidx {
            pool.out_q[i].job_idx = -1;
        }
    }
    h264_mt_remove_ring(pool, jidx);
}

fn h264_mt_poll_retire(pool: H264MtPool&) {
    if pool.mt_ctx_id < 0 || pool.active_jobs <= 0 { return; }
    for j in H264_MT_MAX_JOBS {
        if !pool.job_busy[j] { continue; }
        let st = ktv_h264_mt_poll_job(pool.mt_ctx_id, j as! i32);
        if st >= 2 {
            if st == 3 { pool.sticky_err = true; }
            h264_mt_release_job(pool, j);
        }
    }
}

fn h264_mt_wait_job_idx(pool: H264MtPool&, jidx: i64) -> bool {
    guard jidx >= 0 && jidx < H264_MT_MAX_JOBS else { return true; }
    if !pool.job_busy[jidx] { return true; }
    let ok = ktv_h264_mt_wait_job(pool.mt_ctx_id, jidx as! i32) != 0;
    h264_mt_release_job(pool, jidx);
    if !ok { pool.sticky_err = true; }
    return ok;
}

fn h264_mt_job_uses_buf(pool: const H264MtPool&, j: i64, b: i32) -> bool {
    if !pool.job_busy[j] { return false; }
    if pool.job_dst_buf[j] == b { return true; }
    let base = j * 17;
    for s in 17 {
        if base + s < pool.job_ref_bufs.len && pool.job_ref_bufs[base + s] == b { return true; }
    }
    return false;
}

fn h264_mt_buf_in_use(pool: const H264MtPool&, dpb: const kometa_video::H264Dpb&, b: i32) -> bool {
    for s in 0..dpb.num_slots {
        if s < 17 && dpb.slots[s].used && dpb.slots[s].is_ref && pool.slot_to_buf[s] == b { return true; }
    }
    for i in H264_MT_MAX_BUFS {
        if pool.out_q[i].used && pool.out_q[i].buf_id == b { return true; }
    }
    for j in H264_MT_MAX_JOBS {
        if h264_mt_job_uses_buf(pool, j, b) { return true; }
    }
    return false;
}

fn h264_mt_alloc_buf(pool: const H264MtPool&, dpb: const kometa_video::H264Dpb&) -> i32 {
    for b in H264_MT_MAX_BUFS {
        let bi = b as! i32;
        if !h264_mt_buf_in_use(pool, dpb, bi) { return bi; }
    }
    return -1;
}

fn h264_mt_find_free_job(pool: const H264MtPool&) -> i32 {
    for j in H264_MT_MAX_JOBS {
        if !pool.job_busy[j] { return j as! i32; }
    }
    return -1;
}

fn h264_mt_find_free_out(pool: const H264MtPool&) -> i64 {
    for i in H264_MT_MAX_BUFS {
        if !pool.out_q[i].used { return i; }
    }
    return -1;
}

fn h264_mt_out_earlier(a: const H264MtOutEntry&, b: const H264MtOutEntry&) -> bool {
    if a.epoch != b.epoch { return a.epoch < b.epoch; }
    if a.poc != b.poc { return a.poc < b.poc; }
    return a.uid < b.uid;
}

fn h264_mt_best_out(pool: const H264MtPool&, cur_epoch: i32) -> i64, i64, bool {
    var best: i64 = -1;
    var cnt:  i64 = 0;
    var has_old = false;
    for i in H264_MT_MAX_BUFS {
        let e .= pool.out_q[i];
        if !e.used { continue; }
        cnt += 1;
        if e.epoch < cur_epoch { has_old = true; }
        if best < 0 || h264_mt_out_earlier(e, pool.out_q[best]) {
            best = i;
        }
    }
    return best, cnt, has_old;
}

fn h264_mt_export_buf(
    pool: const H264MtPool&,
    e:    const H264MtOutEntry&,
    out:  kometa_video::VideoFrame&,
) -> kometa_video::VideoError {
    let b: i64 = e.buf_id;
    guard b >= 0 && b < H264_MT_MAX_BUFS && pool.buf_y_bytes > 0 && pool.buf_c_bytes > 0 else {
        return kometa_video::VideoError.CorruptedBitstream;
    }
    let y0 = b * pool.buf_y_bytes;
    let y1 = y0 + pool.buf_y_bytes;
    let c0 = b * pool.buf_c_bytes;
    let c1 = c0 + pool.buf_c_bytes;
    guard y0 >= 0 && y1 <= pool.mt_y.len && c0 >= 0 && c1 <= pool.mt_u.len && c1 <= pool.mt_v.len else {
        return kometa_video::VideoError.CorruptedBitstream;
    }
    let ox = e.crop_l * 2;
    let oy = e.crop_t * 2;
    guard ox >= 0 && oy >= 0 && ox + e.crop_w <= pool.buf_mb_w * 16 && oy + e.crop_h <= pool.buf_mb_h * 16 else {
        return kometa_video::VideoError.InvalidHeader;
    }
    let cs = kometa_video::color_space_from_mc(e.matrix_coeffs);
    let cr = if e.full_range { kometa_video::ColorRange.Full } else { kometa_video::ColorRange.Limited };
    let y_off = oy * pool.buf_y_str + ox;
    let uv_off = e.crop_t * pool.buf_c_str + e.crop_l;
    let err = kometa_video::export_planar_frame(
        out, e.crop_w, e.crop_h, kometa_video::PixelFormat.Yuv420p, cs, cr, e.keyframe,
        pool.mt_y[y0..y1], y_off, pool.buf_y_str,
        pool.mt_u[c0..c1], uv_off, pool.buf_c_str,
        pool.mt_v[c0..c1], uv_off,
    );
    if kometa_video::ok(err) {
        out.color_primaries = e.color_primaries;
        out.transfer_chars = e.transfer_chars;
    }
    return err;
}

fn h264_mt_sync_refs_to_dpb(pool: H264MtPool&, dpb: kometa_video::H264Dpb&) {
    let yb = pool.buf_y_bytes;
    let cb = pool.buf_c_bytes;
    let n4 = pool.buf_n4;
    let slot_i32 = n4 * 4;
    for s in 0..dpb.num_slots {
        guard s < 17 else { break; }
        let sl .= dpb.slots[s];
        let b: i64 = pool.slot_to_buf[s];
        if !sl.used || !sl.is_ref || b < 0 || pool.slot_synced[s] { continue; }
        let sy0 = b * yb;
        let sy1 = sy0 + yb;
        let sc0 = b * cb;
        let sc1 = sc0 + cb;
        let dy0 = s * yb;
        let dy1 = dy0 + yb;
        let dc0 = s * cb;
        let dc1 = dc0 + cb;
        let col0 = b * slot_i32;
        let col1 = col0 + slot_i32;
        if sy0 >= 0 && sy1 <= pool.mt_y.len && dy0 >= 0 && dy1 <= dpb.pool_y.len
            && sc0 >= 0 && sc1 <= pool.mt_u.len && dc0 >= 0 && dc1 <= dpb.pool_u.len
            && dc1 <= dpb.pool_v.len && sc1 <= pool.mt_v.len {
            move_from(dpb.pool_y[dy0..dy1], pool.mt_y[sy0..sy1]);
            move_from(dpb.pool_u[dc0..dc1], pool.mt_u[sc0..sc1]);
            move_from(dpb.pool_v[dc0..dc1], pool.mt_v[sc0..sc1]);
        }
        if col0 >= 0 && col1 <= pool.mt_col_i32.len && n4 > 0 {
            kometa_video::h264_dpb_unpack_col_mvs(dpb, s as! i32, pool.mt_col_i32[col0..col1]);
        }
        pool.slot_synced[s] = true;
    }
}

// Waits for all in-flight worker jobs and syncs live MT reference buffers into `dpb`.
fn h264_mt_drain_all(pool: H264MtPool&, dpb: kometa_video::H264Dpb&) -> bool {
    var all_ok = !pool.sticky_err;
    for _ in H264_MT_MAX_JOBS {
        if pool.job_ring_len <= 0 { break; }
        let jidx: i64 = pool.job_seq_ring[0];
        if !h264_mt_wait_job_idx(pool, jidx) { all_ok = false; }
    }
    pool.sticky_err = false;
    h264_mt_sync_refs_to_dpb(pool, dpb);
    return all_ok;
}

fn h264_mt_finish_out_entry(
    pool:      H264MtPool&,
    best:      i64,
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
) -> kometa_video::VideoError {
    let e = pool.out_q[best];
    if e.job_idx >= 0 && !h264_mt_wait_job_idx(pool, e.job_idx) {
        pool.out_q[best].used = false;
        pool.out_len -= 1;
        return kometa_video::VideoError.CorruptedBitstream;
    }
    pool.last_popped_uid = e.uid;
    let err = h264_mt_export_buf(pool, e, out);
    pool.out_q[best].used = false;
    pool.out_len -= 1;
    if !kometa_video::ok(err) { return err; }
    got_frame = true;
    return kometa_video::VideoError.Ok;
}

// Pops the next display-order output frame from `pool.out_q` (or `dpb` after inline fallback).
fn h264_mt_pop_output_frame(
    pool:      H264MtPool&,
    dec:       const kometa_video::H264Decoder&,
    dpb:       kometa_video::H264Dpb&,
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
    force_all: bool,
) -> kometa_video::VideoError {
    got_frame = false;
    pool.last_popped_uid = -1;
    if dec.defer_export { return kometa_video::VideoError.Ok; }
    h264_mt_poll_retire(pool);
    let best, cnt, has_old = h264_mt_best_out(pool, dpb.cur_epoch);
    if best >= 0 && (force_all || has_old || cnt > dec.reorder_limit) {
        let e = pool.out_q[best];
        let ready = e.job_idx < 0 || !pool.job_busy[e.job_idx];
        if !force_all && !ready && pool.active_jobs < H264_MT_OUT_LEAD && cnt < H264_MT_MAX_BUFS - 1 {
            return kometa_video::VideoError.Ok;
        }
        return h264_mt_finish_out_entry(pool, best, out, got_frame);
    }
    if pool.out_len > 0 { return kometa_video::VideoError.Ok; }
    let out_slot = kometa_video::h264_dpb_pick_output(dpb, dec.reorder_limit, force_all);
    let s: i64 = out_slot;
    guard s >= 0 && s < 17 else { return kometa_video::VideoError.Ok; }
    pool.last_popped_uid = dpb.slots[s].uid;
    let err = kometa_video::h264_export_dpb_slot(dpb, out_slot, out);
    if !kometa_video::ok(err) { return err; }
    got_frame = true;
    return kometa_video::VideoError.Ok;
}

fn h264_mt_try_export_nonblock(
    pool:      H264MtPool&,
    dec:       const kometa_video::H264Decoder&,
    dpb:       const kometa_video::H264Dpb&,
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
) -> kometa_video::VideoError {
    got_frame = false;
    pool.last_popped_uid = -1;
    if dec.defer_export { return kometa_video::VideoError.Ok; }
    h264_mt_poll_retire(pool);
    let best, cnt, has_old = h264_mt_best_out(pool, dpb.cur_epoch);
    if best < 0 || (!has_old && cnt <= dec.reorder_limit) { return kometa_video::VideoError.Ok; }
    let e = pool.out_q[best];
    let ready = e.job_idx < 0 || !pool.job_busy[e.job_idx];
    if !ready && pool.active_jobs < H264_MT_OUT_LEAD && pool.out_len < H264_MT_MAX_BUFS - 1 {
        return kometa_video::VideoError.Ok;
    }
    if e.job_idx >= 0 {
        if !h264_mt_wait_job_idx(pool, e.job_idx) {
            pool.out_q[best].used = false;
            pool.out_len -= 1;
            return kometa_video::VideoError.CorruptedBitstream;
        }
    }
    pool.last_popped_uid = e.uid;
    let err = h264_mt_export_buf(pool, e, out);
    pool.out_q[best].used = false;
    pool.out_len -= 1;
    if !kometa_video::ok(err) { return err; }
    got_frame = true;
    return kometa_video::VideoError.Ok;
}

fn h264_mt_owned_pkt(src: const u8[:]) -> u8[] {
    var owned: u8[>..] = [];
    if src.len > 0 {
        owned.resize(src.len, 0);
        kometa_video::simd_copy_u8(owned[..], src);
    }
    return copy(owned);
}

fn h264_mt_peek_slice_nal(
    dec:      const kometa_video::H264Decoder&,
    nal:      const u8[:],
    nt:       u8,
    rbsp_buf: u8[:],
    vcl_cnt:  i64&,
    sh_out:   kometa_video::H264SliceHdr&,
) -> bool {
    let rlen = kometa_video::h264_unescape_prefix(nal, rbsp_buf);
    if rlen <= 0 { return false; }
    var br = kometa_video::H264BitReader { bit_pos: 0, stop_bit_pos: 0, overread: false };
    let nri = (nal[0] >> 5) & 3;
    if vcl_cnt == 0 {
        if !kometa_video::h264_parse_slice_header(br, rbsp_buf[0..rlen], nri, nt, dec.sps_tbl[..], dec.pps_tbl[..], sh_out)
            || br.overread {
            return false;
        }
    } else {
        var sh2 = kometa_video::h264_empty_slice_hdr();
        if !kometa_video::h264_parse_slice_header(br, rbsp_buf[0..rlen], nri, nt, dec.sps_tbl[..], dec.pps_tbl[..], sh2)
            || sh2.pps_id != sh_out.pps_id {
            return false;
        }
    }
    vcl_cnt += 1;
    return true;
}

fn h264_mt_peek_load_ps(
    dec:     const kometa_video::H264Decoder&,
    sh_out:  const kometa_video::H264SliceHdr&,
    pps_out: kometa_video::H264Pps&,
    sps_out: kometa_video::H264Sps&,
) -> bool {
    let pid: i64 = sh_out.pps_id;
    guard pid >= 0 && pid < dec.pps_tbl.len else { return false; }
    pps_out = dec.pps_tbl[pid];
    if !pps_out.valid || pps_out.redundant_pic_cnt_present { return false; }
    let sid: i64 = pps_out.sps_id;
    guard sid >= 0 && sid < dec.sps_tbl.len else { return false; }
    sps_out = dec.sps_tbl[sid];
    return sps_out.valid && sps_out.mb_width > 0 && sps_out.mb_height > 0;
}

fn h264_mt_peek_nal(
    pool:     H264MtPool&,
    dec:      kometa_video::H264Decoder&,
    dpb:      kometa_video::H264Dpb&,
    nal:      const u8[:],
    rbsp_buf: u8[:],
    saw_ps:   bool&,
    vcl_cnt:  i64&,
    sh_out:   kometa_video::H264SliceHdr&,
    need_fb:  bool&,
) -> kometa_video::VideoError {
    let nt = nal[0] & 0x1F;
    if nt == kometa_video::H264_NAL_SPS || nt == kometa_video::H264_NAL_PPS {
        if !saw_ps && !h264_mt_drain_all(pool, dpb) { return kometa_video::VideoError.CorruptedBitstream; }
        saw_ps = true;
        return kometa_video::h264_store_ps_nal(dec, nal);
    }
    if (nt == kometa_video::H264_NAL_SLICE || nt == kometa_video::H264_NAL_IDR_SLICE)
        && !h264_mt_peek_slice_nal(dec, nal, nt, rbsp_buf, vcl_cnt, sh_out) {
        need_fb = true;
    }
    return kometa_video::VideoError.Ok;
}

fn h264_mt_peek_step(
    pool:     H264MtPool&,
    dec:      kometa_video::H264Decoder&,
    dpb:      kometa_video::H264Dpb&,
    pkt:      const u8[:],
    pos:      i64&,
    rbsp_buf: u8[:],
    saw_ps:   bool&,
    vcl_cnt:  i64&,
    sh_out:   kometa_video::H264SliceHdr&,
    need_fb:  bool&,
    stop:     bool&,
) -> kometa_video::VideoError {
    let prev = pos;
    var start: i64 = 0;
    var nlen:  i64 = 0;
    if !kometa_video::h264_next_pkt_nal(dec, pkt, pos, start, nlen) {
        if pos <= prev { stop = true; }
        return kometa_video::VideoError.Ok;
    }
    var ok_span = false;
    let nal = kometa_video::h264_nal_slice(pkt, start, nlen, ok_span);
    if !ok_span || nal.len < 1 {
        need_fb = true;
        stop = true;
        return kometa_video::VideoError.Ok;
    }
    let err = h264_mt_peek_nal(pool, dec, dpb, nal, rbsp_buf, saw_ps, vcl_cnt, sh_out, need_fb);
    if !kometa_video::ok(err) || need_fb || pos <= prev { stop = true; }
    return err;
}

fn h264_mt_peek_pkt(
    pool:    H264MtPool&,
    dec:     kometa_video::H264Decoder&,
    dpb:     kometa_video::H264Dpb&,
    pkt:     const u8[:],
    sh_out:  kometa_video::H264SliceHdr&,
    pps_out: kometa_video::H264Pps&,
    sps_out: kometa_video::H264Sps&,
    has_vcl: bool&,
    need_fb: bool&,
) -> kometa_video::VideoError {
    has_vcl = false;
    need_fb = false;
    guard !dec.in_frame && pkt.len > 0 else {
        need_fb = true;
        return kometa_video::VideoError.Ok;
    }
    var pos:     i64 = 0;
    var vcl_cnt: i64 = 0;
    var saw_ps = false;
    var stop = false;
    var rbsp_buf: u8[256] = [0; 256];
    for _ in 0..pkt.len {
        if pos >= pkt.len || stop { break; }
        let err = h264_mt_peek_step(pool, dec, dpb, pkt, pos, rbsp_buf[..], saw_ps, vcl_cnt, sh_out, need_fb, stop);
        if !kometa_video::ok(err) || need_fb { return err; }
    }
    if vcl_cnt == 0 { return kometa_video::VideoError.Ok; }
    if !h264_mt_peek_load_ps(dec, sh_out, pps_out, sps_out) {
        need_fb = true;
        return kometa_video::VideoError.Ok;
    }
    has_vcl = true;
    return kometa_video::VideoError.Ok;
}

fn h264_mt_decode_inline(
    pool:      H264MtPool&,
    dec:       kometa_video::H264Decoder&,
    dpb:       kometa_video::H264Dpb&,
    ctx:       kometa_video::H264FrameCtx&,
    pkt:       const u8[:],
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
) -> kometa_video::VideoError {
    if !h264_mt_drain_all(pool, dpb) { return kometa_video::VideoError.CorruptedBitstream; }
    // Ensure main-thread DPB output frames aren't interleaved ahead of pool.out_q.
    ctx.mt_ctx_id = -1;
    ctx.mt_dst_buf = -1;
    let err = kometa_video::h264_decode_packet(dec, dpb, ctx, pkt, out, got_frame);
    for s in 0..dpb.num_slots {
        if s < 17 && pool.slot_to_buf[s] >= 0 && pool.slot_synced[s] {
            pool.slot_to_buf[s] = -1;
            pool.slot_to_gen[s] = 0;
        }
    }
    pool.cache_gen += 1;
    h264_mt_bind_inline_dpb(pool, dpb);
    return err;
}

fn h264_mt_ensure_dispatch_slot(
    pool:      H264MtPool&,
    dpb:       const kometa_video::H264Dpb&,
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
) -> kometa_video::VideoError {
    while h264_mt_find_free_job(pool) < 0 || h264_mt_alloc_buf(pool, dpb) < 0 || h264_mt_find_free_out(pool) < 0 {
        let best, _cnt, _has_old = h264_mt_best_out(pool, dpb.cur_epoch);
        if best >= 0 && !got_frame {
            let err = h264_mt_finish_out_entry(pool, best, out, got_frame);
            if !kometa_video::ok(err) { return err; }
        } else if pool.job_ring_len > 0 {
            if !h264_mt_wait_job_idx(pool, pool.job_seq_ring[0]) {
                return kometa_video::VideoError.CorruptedBitstream;
            }
        } else {
            return kometa_video::VideoError.CorruptedBitstream;
        }
    }
    return kometa_video::VideoError.Ok;
}

fn h264_mt_record_job(
    pool:       H264MtPool&,
    dpb:        const kometa_video::H264Dpb&,
    snap_slots: const kometa_video::H264DpbSlot[17]&,
    snap_bufs:  const i32[17]&,
    jidx:       i64,
    dst_buf:    i32,
) {
    let jidx_i32 = jidx as! i32;
    pool.job_busy[jidx] = true;
    pool.job_dst_buf[jidx] = dst_buf;
    let rbase = jidx * 17;
    for s in 17 {
        let rb = if s < dpb.num_slots && snap_slots[s].used && snap_slots[s].is_ref { snap_bufs[s] } else { -1 };
        if rbase + s < pool.job_ref_bufs.len { pool.job_ref_bufs[rbase + s] = rb; }
    }
    pool.active_jobs += 1;
    if pool.job_ring_len >= 0 && pool.job_ring_len < H264_MT_MAX_JOBS {
        pool.job_seq_ring[pool.job_ring_len] = jidx_i32;
        pool.job_ring_len += 1;
    }
}

fn h264_mt_bind_pending_inline(
    pool:       H264MtPool&,
    dpb:        kometa_video::H264Dpb&,
    snap_slots: const kometa_video::H264DpbSlot[17]&,
    snap_bufs:  const i32[17]&,
) {
    for s in 0..dpb.num_slots {
        if s < 17 && snap_slots[s].used && snap_slots[s].is_ref && snap_bufs[s] < 0 {
            h264_mt_bind_inline_dpb(pool, dpb);
            return;
        }
    }
}

fn h264_mt_push_out_entry(
    pool:      H264MtPool&,
    sps:       const kometa_video::H264Sps&,
    sh:        const kometa_video::H264SliceHdr&,
    out_i:     i64,
    dst_buf:   i32,
    jidx_i32:  i32,
    uid:       i32,
    store_poc: i32,
    out_epoch: i64,
) {
    pool.out_q[out_i] = H264MtOutEntry {
        used:            true,
        buf_id:          dst_buf,
        job_idx:         jidx_i32,
        uid:             uid,
        poc:             store_poc,
        epoch:           out_epoch as! i32,
        keyframe:        sh.is_idr,
        crop_w:          sps.width,
        crop_h:          sps.height,
        crop_l:          sps.crop_left,
        crop_t:          sps.crop_top,
        matrix_coeffs:   sps.matrix_coeffs,
        color_primaries: sps.color_primaries,
        transfer_chars:  sps.transfer_chars,
        full_range:      sps.full_range,
    };
    pool.out_len += 1;
    pool.last_pushed_uid = uid;
}

fn h264_mt_prepare_dpb_for_sps(
    pool: H264MtPool&,
    dpb:  kometa_video::H264Dpb&,
    sps:  const kometa_video::H264Sps&,
) -> kometa_video::VideoError {
    let dim_changed = dpb.mb_w != sps.mb_width || dpb.mb_h != sps.mb_height || dpb.num_slots == 0;
    if dim_changed && !h264_mt_drain_all(pool, dpb) { return kometa_video::VideoError.CorruptedBitstream; }
    if !kometa_video::h264_dpb_configure(dpb, sps.mb_width, sps.mb_height, sps.max_num_ref_frames) {
        return kometa_video::VideoError.InvalidHeader;
    }
    return kometa_video::VideoError.Ok;
}

fn h264_mt_dispatch_wavefront(
    pool:      H264MtPool&,
    dec:       kometa_video::H264Decoder&,
    dpb:       kometa_video::H264Dpb&,
    pkt:       const u8[:],
    sh:        const kometa_video::H264SliceHdr&,
    pps:       const kometa_video::H264Pps&,
    sps:       const kometa_video::H264Sps&,
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
) -> kometa_video::VideoError {
    got_frame = false;
    pool.last_pushed_uid = -1;
    pool.last_popped_uid = -1;
    let cfg_err = h264_mt_prepare_dpb_for_sps(pool, dpb, sps);
    if !kometa_video::ok(cfg_err) { return cfg_err; }
    dec.reorder_limit = kometa_video::h264_sps_reorder_limit(sps);
    if !h264_mt_ensure_bufs(pool, dpb) { return kometa_video::VideoError.InvalidHeader; }
    h264_mt_poll_retire(pool);
    let slot_err = h264_mt_ensure_dispatch_slot(pool, dpb, out, got_frame);
    if !kometa_video::ok(slot_err) { return slot_err; }

    let jidx_i32 = h264_mt_find_free_job(pool);
    let dst_buf = h264_mt_alloc_buf(pool, dpb);
    let out_i = h264_mt_find_free_out(pool);
    let jidx: i64 = jidx_i32;
    guard jidx >= 0 && jidx < H264_MT_MAX_JOBS && dst_buf >= 0 && out_i >= 0 else {
        return kometa_video::VideoError.CorruptedBitstream;
    }
    let gen = pool.next_gen;
    pool.next_gen = if pool.next_gen >= 2000000000 { 1 } else { pool.next_gen + 1 };
    if ktv_h264_mt_reset_buf(pool.mt_ctx_id, dst_buf, gen) == 0 {
        return kometa_video::VideoError.CorruptedBitstream;
    }

    let snap_slots = dpb.slots;
    let snap_bufs = pool.slot_to_buf;
    let snap_gens = pool.slot_to_gen;
    let prev_poc_msb = dpb.prev_poc_msb;
    let prev_poc_lsb = dpb.prev_poc_lsb;
    let prev_frame_num = dpb.prev_frame_num;
    let prev_fn_off = dpb.prev_fn_off;
    let max_lt_idx = dpb.max_lt_idx;
    let cur_epoch = dpb.cur_epoch;
    h264_mt_bind_pending_inline(pool, dpb, snap_slots, snap_bufs);

    var uid:       i32 = -1;
    var out_epoch: i64 = 0;
    var store_poc: i32 = 0;
    let dst_slot = kometa_video::h264_dpb_reserve_ref_slot(dpb, sps, sh, kometa_video::h264_calc_poc(dpb, sps, sh), uid, out_epoch, store_poc);
    let is_ref = dst_slot >= 0;
    if is_ref {
        let ds: i64 = dst_slot;
        guard ds < 17 else { return kometa_video::VideoError.CorruptedBitstream; }
        pool.slot_to_buf[ds] = dst_buf;
        pool.slot_to_gen[ds] = gen;
        pool.slot_synced[ds] = false;
    }

    h264_mt_record_job(pool, dpb, snap_slots, snap_bufs, jidx, dst_buf);
    h264_mt_push_out_entry(pool, sps, sh, out_i, dst_buf, jidx_i32, uid, store_poc, out_epoch);
    ktv_h264_mt_begin_job(pool.mt_ctx_id, jidx_i32);
    let _ = qput(H264MtJob {
        quit:           false,
        mt_ctx_id:      pool.mt_ctx_id,
        cache_gen:      pool.cache_gen,
        job_idx:        jidx_i32,
        dst_buf:        dst_buf,
        buf_gen:        gen,
        is_ref:         is_ref,
        avcc_mode:      dec.avcc_mode,
        nal_len_size:   dec.nal_len_size,
        sps_id:         pps.sps_id,
        pps_id:         sh.pps_id,
        sps:            sps,
        pps:            pps,
        slots:          snap_slots,
        slot_to_buf:    snap_bufs,
        slot_to_gen:    snap_gens,
        num_slots:      dpb.num_slots,
        mb_w:           dpb.mb_w,
        mb_h:           dpb.mb_h,
        max_refs:       sps.max_num_ref_frames,
        prev_poc_msb:   prev_poc_msb,
        prev_poc_lsb:   prev_poc_lsb,
        prev_frame_num: prev_frame_num,
        prev_fn_off:    prev_fn_off,
        max_lt_idx:     max_lt_idx,
        cur_epoch:      cur_epoch,
        pkt:            h264_mt_owned_pkt(pkt),
    });
    if pool.sticky_err { return kometa_video::VideoError.CorruptedBitstream; }
    if got_frame { return kometa_video::VideoError.Ok; }
    return h264_mt_try_export_nonblock(pool, dec, dpb, out, got_frame);
}

fn h264_mt_needs_epoch_reset(
    pool: const H264MtPool&,
    dec:  const kometa_video::H264Decoder&,
    dpb:  const kometa_video::H264Dpb&,
) -> bool {
    if pool.out_len <= 0 && pool.job_ring_len <= 0 { return false; }
    if dpb.num_slots == 0 { return true; }
    var has_valid_sps = false;
    for s in 0..dec.sps_tbl.len {
        if dec.sps_tbl[s].valid {
            has_valid_sps = true;
            break;
        }
    }
    if !has_valid_sps { return true; }
    var has_used_slot = false;
    var has_mapped_buf = false;
    for s in 0..17 {
        if s < dpb.num_slots && dpb.slots[s].used { has_used_slot = true; }
        if pool.slot_to_buf[s] >= 0 { has_mapped_buf = true; }
    }
    return dpb.cur_epoch == 0 && !has_used_slot && has_mapped_buf;
}

// Decodes one H.264 packet using wavefront frame-level parallelism when workers are active.
fn h264_mt_decode_packet(
    pool:      H264MtPool&,
    dec:       kometa_video::H264Decoder&,
    dpb:       kometa_video::H264Dpb&,
    ctx:       kometa_video::H264FrameCtx&,
    pkt:       const u8[:],
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
) -> kometa_video::VideoError {
    got_frame = false;
    pool.last_pushed_uid = -1;
    pool.last_popped_uid = -1;
    if pool.num_workers <= 0 || pool.mt_ctx_id < 0 {
        return kometa_video::h264_decode_packet(dec, dpb, ctx, pkt, out, got_frame);
    }
    if h264_mt_needs_epoch_reset(pool, dec, dpb) {
        if !h264_mt_drain_all(pool, dpb) { return kometa_video::VideoError.CorruptedBitstream; }
        pool.out_q = [H264MtOutEntry {}; 32];
        pool.out_len = 0;
        pool.slot_to_buf = [-1; 17];
        pool.slot_to_gen = [0; 17];
        pool.slot_synced = [true; 17];
        pool.cache_gen += 1;
    }
    var sh = kometa_video::h264_empty_slice_hdr();
    var pps = kometa_video::h264_empty_pps();
    var sps = kometa_video::h264_empty_sps();
    var has_vcl = false;
    var need_fb = false;
    let perr = h264_mt_peek_pkt(pool, dec, dpb, pkt, sh, pps, sps, has_vcl, need_fb);
    if !kometa_video::ok(perr) { return perr; }
    if need_fb {
        return h264_mt_decode_inline(pool, dec, dpb, ctx, pkt, out, got_frame);
    }
    if !has_vcl {
        return h264_mt_try_export_nonblock(pool, dec, dpb, out, got_frame);
    }
    return h264_mt_dispatch_wavefront(pool, dec, dpb, pkt, sh, pps, sps, out, got_frame);
}

// Initializes persistent worker threads (`n_workers`, clamped `[0, 8]`) for wavefront H.264 decoding.
fn h264_mt_init(pool: H264MtPool&, n_workers: i64) {
    h264_mt_shutdown(pool);
    let cnt = if n_workers > 8 { 8 } else if n_workers > 1 { n_workers } else { 0 };
    if cnt >= 1 { pool.mt_ctx_id = ktv_h264_mt_alloc_ctx(); }
    for _ in 0..cnt { pool.workers.push(thread_spawn(h264_mt_worker)); }
    pool.num_workers = cnt;
    pool.buf_mb_w = 0;
    pool.buf_mb_h = 0;
    pool.buf_y_bytes = 0;
    pool.buf_c_bytes = 0;
    pool.buf_num_slots = 0;
    pool.next_gen = 1;
    pool.slot_to_buf = [-1; 17];
    pool.slot_to_gen = [0; 17];
    pool.slot_synced = [true; 17];
    pool.job_busy = [false; 32];
    pool.job_dst_buf = [-1; 32];
    pool.job_ref_bufs = [-1; 544];
    pool.active_jobs = 0;
    pool.job_seq_ring = [-1; 32];
    pool.job_ring_len = 0;
    pool.out_q = [H264MtOutEntry {}; 32];
    pool.out_len = 0;
    pool.sticky_err = false;
    pool.last_pushed_uid = -1;
    pool.last_popped_uid = -1;
}

// Drains any pending jobs, stops all H.264 worker threads in `pool`, and frees the shared C context.
fn h264_mt_shutdown(pool: H264MtPool&) {
    for _ in H264_MT_MAX_JOBS {
        if pool.job_ring_len <= 0 { break; }
        let jidx: i64 = pool.job_seq_ring[0];
        let _ = h264_mt_wait_job_idx(pool, jidx);
    }
    for _ in 0..pool.workers.len {
        let _ = qput(H264MtJob { quit: true });
    }
    for i in 0..pool.workers.len {
        let _ = thread_wait(pool.workers[i]);
    }
    pool.workers.clear();
    pool.num_workers = 0;
    if pool.mt_ctx_id >= 0 {
        ktv_h264_mt_free_ctx(pool.mt_ctx_id);
        pool.mt_ctx_id = -1;
    }
}
