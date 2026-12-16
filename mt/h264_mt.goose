// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Opt-in multi-threaded H.264 decoder: overlaps non-reference B-frames and main-thread reference frames.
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
extern fn ktv_h264_mt_pull_slot(
    id:          i64,
    slot:        i32,
    dst_y:       u8[:],
    dst_u:       u8[:],
    dst_v:       u8[:],
    dst_col_i32: i32[:],
) -> i32 = "ktv_h264_mt_pull_slot";
extern fn ktv_h264_mt_commit_slot(
    id:    i64,
    slot:  i32,
    src_y: const u8[:],
    src_u: const u8[:],
    src_v: const u8[:],
) -> i32 = "ktv_h264_mt_commit_slot";
extern fn ktv_h264_mt_begin_job(id: i64, job_idx: i32) = "ktv_h264_mt_begin_job";
extern fn ktv_h264_mt_finish_job(id: i64, job_idx: i32, ok_flag: i32) = "ktv_h264_mt_finish_job";
extern fn ktv_h264_mt_wait_job(id: i64, job_idx: i32) -> i32 = "ktv_h264_mt_wait_job";

const H264_MT_MAX_JOBS: i64 = 8;

// Persistent worker-thread pool for multi-threaded non-reference H.264 B-frame decoding.
root struct H264MtPool {
    workers:         i64[>..] = [],
    num_workers:     i64      = 0,
    mt_ctx_id:       i64      = -1,
    col_mvs_packed:  i32[>..] = [],
    packed_slot_uid: i32[17]  = [-1; 17],
    packed_mb_w:     i64      = 0,
    packed_mb_h:     i64      = 0,
    packed_slots:    i64      = 0,
    cache_gen:       i64      = 0,
    job_busy:        bool[8]  = [false; 8],
    job_dst_slot:    i32[8]   = [-1; 8],
    job_pin_mask:    u32[8]   = [0; 8],
    job_order:       i32[8]   = [-1; 8],
    job_queue_len:   i64      = 0,
    last_pushed_uid: i32      = -1,
    last_popped_uid: i32      = -1,
}

struct H264MtJob {
    quit:           bool                          = false,
    mt_ctx_id:      i64                           = -1,
    cache_gen:      i64                           = 0,
    job_idx:        i32                           = -1,
    dst_slot:       i32                           = -1,
    pin_mask:       u32                           = 0,
    avcc_mode:      bool                          = false,
    nal_len_size:   i32                           = 4,
    sps_id:         i32                           = 0,
    pps_id:         i32                           = 0,
    sps:            kometa_video::H264Sps         = kometa_video::h264_empty_sps(),
    pps:            kometa_video::H264Pps         = kometa_video::h264_empty_pps(),
    slots:          kometa_video::H264DpbSlot[17] = [kometa_video::H264DpbSlot {}; 17],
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

fn h264_mt_pull_one_slot(
    job:             const H264MtJob&,
    ldpb:            kometa_video::H264Dpb&,
    s:               i64,
    yb:              i64,
    cb:              i64,
    col_pull_buf:    i32[>..]&,
    worker_slot_uid: i32[17]&,
) -> bool {
    let sl = job.slots[s];
    if worker_slot_uid[s] != sl.uid {
        let y_off = s * yb;
        let c_off = s * cb;
        guard y_off >= 0 && y_off + yb <= ldpb.pool_y.len else { return false; }
        guard c_off >= 0 && c_off + cb <= ldpb.pool_u.len && c_off + cb <= ldpb.pool_v.len else { return false; }
        if ktv_h264_mt_pull_slot(
            job.mt_ctx_id, s as! i32,
            ldpb.pool_y[y_off..y_off + yb],
            ldpb.pool_u[c_off..c_off + cb],
            ldpb.pool_v[c_off..c_off + cb],
            col_pull_buf[..],
        ) == 0 {
            return false;
        }
        kometa_video::h264_dpb_unpack_col_mvs(ldpb, s as! i32, col_pull_buf[..]);
        worker_slot_uid[s] = sl.uid;
    }
    ldpb.slots[s] = sl;
    let dst .= ldpb.slots[s];
    dst.mt_pin_cnt = 0;
    dst.mt_pending_job = -1;
    return true;
}

fn h264_mt_worker_pull_refs(
    job:             const H264MtJob&,
    ldpb:            kometa_video::H264Dpb&,
    col_pull_buf:    i32[>..]&,
    worker_slot_uid: i32[17]&,
) -> bool {
    let yb = ldpb.y_plane_bytes;
    let cb = ldpb.c_plane_bytes;
    let need_col = ldpb.mb_w * ldpb.mb_h * 16 * 4;
    if col_pull_buf.len < need_col { col_pull_buf.resize(need_col, 0); }
    for s in 17 {
        let bit: u32 = 1 << (s as! u32);
        if s >= job.num_slots || (job.pin_mask & bit) == 0 {
            ldpb.slots[s] = kometa_video::H264DpbSlot {};
            continue;
        }
        if !h264_mt_pull_one_slot(job, ldpb, s, yb, cb, col_pull_buf, worker_slot_uid) { return false; }
    }
    return true;
}

fn h264_mt_worker_setup(
    job:              const H264MtJob&,
    ldec:             kometa_video::H264Decoder&,
    ldpb:             kometa_video::H264Dpb&,
    col_pull_buf:     i32[>..]&,
    worker_slot_uid:  i32[17]&,
    worker_cache_gen: i64&,
) -> bool {
    let dim_changed = ldpb.mb_w != job.mb_w || ldpb.mb_h != job.mb_h || ldpb.num_slots != job.num_slots;
    if !kometa_video::h264_dpb_configure(ldpb, job.mb_w, job.mb_h, job.max_refs) {
        return false;
    }
    if dim_changed || worker_cache_gen != job.cache_gen {
        worker_slot_uid = [-1; 17];
        worker_cache_gen = job.cache_gen;
    }
    if !h264_mt_worker_pull_refs(job, ldpb, col_pull_buf, worker_slot_uid) {
        return false;
    }
    ldpb.prev_poc_msb = job.prev_poc_msb;
    ldpb.prev_poc_lsb = job.prev_poc_lsb;
    ldpb.prev_frame_num = job.prev_frame_num;
    ldpb.prev_fn_off = job.prev_fn_off;
    ldpb.max_lt_idx = job.max_lt_idx;
    ldpb.cur_epoch = job.cur_epoch;
    ldpb.next_uid = 1;

    kometa_video::h264_ensure_tables(ldec);
    ldec.in_frame = false;
    ldec.mbs_done = 0;
    ldec.has_b_slice = false;
    ldec.l1_ready = false;
    ldec.avcc_mode = job.avcc_mode;
    ldec.nal_len_size = job.nal_len_size;
    let sid: i64 = job.sps_id;
    let pid: i64 = job.pps_id;
    guard sid >= 0 && sid < ldec.sps_tbl.len && pid >= 0 && pid < ldec.pps_tbl.len else { return false; }
    ldec.sps_tbl[sid] = job.sps;
    ldec.pps_tbl[pid] = job.pps;
    return true;
}

fn h264_mt_worker_exec(
    job:              const H264MtJob&,
    ldec:             kometa_video::H264Decoder&,
    ldpb:             kometa_video::H264Dpb&,
    lctx:             kometa_video::H264FrameCtx&,
    col_pull_buf:     i32[>..]&,
    worker_slot_uid:  i32[17]&,
    worker_cache_gen: i64&,
) -> bool {
    if !h264_mt_worker_setup(job, ldec, ldpb, col_pull_buf, worker_slot_uid, worker_cache_gen) {
        return false;
    }
    let err = kometa_video::h264_decode_pkt_nals(ldec, ldpb, lctx, job.pkt[..]);
    if !kometa_video::ok(err) || !ldec.in_frame || ldec.mbs_done < lctx.mb_w * lctx.mb_h {
        ldec.in_frame = false;
        return false;
    }
    ldec.in_frame = false;
    if ldec.has_b_slice {
        kometa_video::h264_deblock_frame_b(
            lctx.y[..], lctx.u[..], lctx.v[..],
            lctx.y_stride, lctx.c_stride, lctx.mb_w, lctx.mb_h,
            lctx.mb_deblock[..], lctx.mv_grid[..], ldec.mv_l1_grid[..],
        );
    } else {
        kometa_video::h264_deblock_frame(
            lctx.y[..], lctx.u[..], lctx.v[..],
            lctx.y_stride, lctx.c_stride, lctx.mb_w, lctx.mb_h,
            lctx.mb_deblock[..], lctx.mv_grid[..],
        );
    }
    return ktv_h264_mt_commit_slot(job.mt_ctx_id, job.dst_slot, lctx.y[..], lctx.u[..], lctx.v[..]) != 0;
}

thread_fn h264_mt_worker() {
    var ldec = kometa_video::H264Decoder { .. };
    var ldpb = kometa_video::H264Dpb {};
    var lctx = kometa_video::H264FrameCtx {};
    var col_pull_buf:     i32[>..] = [];
    var worker_slot_uid:  i32[17]  = [-1; 17];
    var worker_cache_gen: i64      = -1;
    kometa_video::h264_ensure_tables(ldec);
    loop {
        let job = qget<H264MtJob>();
        if job.quit { break; }
        let ok = h264_mt_worker_exec(
            job, ldec, ldpb, lctx, col_pull_buf, worker_slot_uid, worker_cache_gen,
        );
        ktv_h264_mt_finish_job(job.mt_ctx_id, job.job_idx, if ok { 1 } else { 0 });
    }
}

fn h264_mt_sync_one_slot(pool: H264MtPool&, dpb: kometa_video::H264Dpb&, s: i64, slot_i32: i64) {
    let sl .= dpb.slots[s];
    guard sl.used && sl.is_ref && sl.uid != pool.packed_slot_uid[s] else { return; }
    let p0 = s * slot_i32;
    let p1 = p0 + slot_i32;
    guard p0 >= 0 && p1 <= pool.col_mvs_packed.len else { return; }
    kometa_video::h264_dpb_pack_col_mvs(dpb, s as! i32, pool.col_mvs_packed[p0..p1]);
    pool.packed_slot_uid[s] = sl.uid;
}

fn h264_mt_sync_and_bind(pool: H264MtPool&, dpb: kometa_video::H264Dpb&) {
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    let slot_i32 = n4 * 4;
    let need_i32 = dpb.num_slots * slot_i32;
    let dim_changed = pool.packed_mb_w != dpb.mb_w || pool.packed_mb_h != dpb.mb_h ||
                      pool.packed_slots != dpb.num_slots;
    if dim_changed || pool.col_mvs_packed.len < need_i32 {
        if need_i32 > 0 { pool.col_mvs_packed.resize(need_i32, 0); }
        pool.packed_slot_uid = [-1; 17];
        pool.packed_mb_w = dpb.mb_w;
        pool.packed_mb_h = dpb.mb_h;
        pool.packed_slots = dpb.num_slots;
    }
    for s in 17 {
        if s < dpb.num_slots { h264_mt_sync_one_slot(pool, dpb, s, slot_i32); }
    }
    ktv_h264_mt_bind_dpb(
        pool.mt_ctx_id, dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..],
        pool.col_mvs_packed[..], dpb.num_slots, dpb.y_plane_bytes, dpb.c_plane_bytes, n4,
    );
}

fn h264_mt_remove_order(pool: H264MtPool&, jidx: i64) {
    let qn = pool.job_queue_len;
    var found: i64 = -1;
    for i in 8 {
        if i >= qn { break; }
        if pool.job_order[i] == jidx {
            found = i;
            break;
        }
    }
    if found < 0 || qn <= 0 { return; }
    for i in 7 {
        if i >= found && i + 1 < qn {
            pool.job_order[i] = pool.job_order[i + 1];
        }
    }
    let last = qn - 1;
    if last >= 0 && last < 8 { pool.job_order[last] = -1; }
    pool.job_queue_len = last;
}

fn h264_mt_unpin_ref_mask(dpb: kometa_video::H264Dpb&, mask: u32) {
    for s in 17 {
        if s >= dpb.num_slots { continue; }
        let bit: u32 = 1 << (s as! u32);
        if (mask & bit) == 0 { continue; }
        let sl .= dpb.slots[s];
        if sl.mt_pin_cnt > 0 { sl.mt_pin_cnt -= 1; }
        if !sl.is_ref && !sl.need_output && sl.mt_pin_cnt == 0 && sl.mt_pending_job < 0 {
            sl.used = false;
        }
    }
}

fn h264_mt_wait_and_unpin_job(pool: H264MtPool&, dpb: kometa_video::H264Dpb&, jidx: i64) -> bool {
    guard jidx >= 0 && jidx < H264_MT_MAX_JOBS && pool.job_busy[jidx] else { return true; }
    let ok = ktv_h264_mt_wait_job(pool.mt_ctx_id, jidx as! i32) != 0;
    h264_mt_unpin_ref_mask(dpb, pool.job_pin_mask[jidx]);
    let ds: i64 = pool.job_dst_slot[jidx];
    if ds >= 0 && ds < 17 {
        let dsl .= dpb.slots[ds];
        dsl.mt_pending_job = -1;
        if !ok {
            dsl.need_output = false;
            dsl.is_ref = false;
            if dsl.mt_pin_cnt == 0 { dsl.used = false; }
        }
    }
    pool.job_busy[jidx] = false;
    pool.job_dst_slot[jidx] = -1;
    pool.job_pin_mask[jidx] = 0;
    h264_mt_remove_order(pool, jidx);
    return ok;
}

// Waits for all in-flight non-reference B-frame jobs to complete and unpins their DPB slots.
fn h264_mt_drain_all(pool: H264MtPool&, dpb: kometa_video::H264Dpb&) -> bool {
    var all_ok = true;
    for _ in 8 {
        if pool.job_queue_len <= 0 { break; }
        let jidx: i64 = pool.job_order[0];
        if !h264_mt_wait_and_unpin_job(pool, dpb, jidx) { all_ok = false; }
    }
    pool.cache_gen += 1;
    pool.packed_slot_uid = [-1; 17];
    return all_ok;
}

fn h264_mt_find_free_job(pool: const H264MtPool&) -> i32 {
    for i in 8 {
        if !pool.job_busy[i] { return i as! i32; }
    }
    return -1;
}

fn h264_mt_nal_is_drain(dec: const kometa_video::H264Decoder&, pkt: const u8[:], pos: i64&) -> bool {
    var start: i64 = 0;
    var nlen:  i64 = 0;
    guard kometa_video::h264_next_pkt_nal(dec, pkt, pos, start, nlen) else { return false; }
    var ok_span = false;
    let nal = kometa_video::h264_nal_slice(pkt, start, nlen, ok_span);
    if !ok_span || nal.len < 1 { return true; }
    let nt = nal[0] & 0x1F;
    return nt == kometa_video::H264_NAL_SPS || nt == kometa_video::H264_NAL_PPS ||
           nt == kometa_video::H264_NAL_IDR_SLICE || nt == 10 || nt == 11;
}

fn h264_mt_pkt_needs_drain(dec: const kometa_video::H264Decoder&, dpb: const kometa_video::H264Dpb&, pkt: const u8[:]) -> bool {
    guard !dec.in_frame && dpb.num_slots > 0 && dpb.mb_w > 0 && dpb.mb_h > 0 else { return true; }
    var pos: i64 = 0;
    for _ in 0..pkt.len {
        if pos >= pkt.len { break; }
        let prev_pos = pos;
        if h264_mt_nal_is_drain(dec, pkt, pos) { return true; }
        if pos <= prev_pos { break; }
    }
    return false;
}

fn h264_mt_pin_refs(dpb: kometa_video::H264Dpb&) -> u32 {
    var mask: u32 = 0;
    for s in 17 {
        if s >= dpb.num_slots { continue; }
        let sl .= dpb.slots[s];
        if sl.used && sl.is_ref {
            sl.mt_pin_cnt += 1;
            mask |= (1 as! u32) << (s as! u32);
        }
    }
    return mask;
}

fn h264_mt_owned_pkt(src: const u8[:]) -> u8[] {
    var out: u8[>..] = [];
    out.resize(src.len, 0);
    if src.len > 0 {
        kometa_video::simd_copy_u8(out[..], src);
    }
    return copy(out);
}

fn h264_mt_dispatch_nonref(
    pool: H264MtPool&,
    dec:  const kometa_video::H264Decoder&,
    dpb:  kometa_video::H264Dpb&,
    pkt:  const u8[:],
    sh:   const kometa_video::H264SliceHdr&,
    pps:  const kometa_video::H264Pps&,
    sps:  const kometa_video::H264Sps&,
) -> bool {
    let dst_slot = kometa_video::h264_dpb_alloc_free_slot(dpb);
    let jidx = h264_mt_find_free_job(pool);
    guard dst_slot >= 0 && dst_slot < 17 && jidx >= 0 && jidx < 8 && pool.job_queue_len < 8 else {
        return false;
    }

    let prev_msb = dpb.prev_poc_msb;
    let prev_lsb = dpb.prev_poc_lsb;
    let prev_fn = dpb.prev_frame_num;
    let prev_off = dpb.prev_fn_off;
    let frame_poc = kometa_video::h264_calc_poc(dpb, sps, sh);
    let uid = dpb.next_uid;
    dpb.next_uid += 1;
    pool.last_pushed_uid = uid;

    let pin_mask = h264_mt_pin_refs(dpb);
    var snap_slots: kometa_video::H264DpbSlot[17] = dpb.slots;
    dpb.slots[dst_slot] = kometa_video::H264DpbSlot {
        used:            true,
        is_ref:          false,
        need_output:     true,
        keyframe:        false,
        frame_num:       sh.frame_num,
        frame_num_wrap:  sh.frame_num,
        pic_num:         sh.frame_num,
        poc:             frame_poc,
        epoch:           dpb.cur_epoch,
        uid:             uid,
        crop_w:          sps.width,
        crop_h:          sps.height,
        crop_l:          sps.crop_left,
        crop_t:          sps.crop_top,
        matrix_coeffs:   sps.matrix_coeffs,
        color_primaries: sps.color_primaries,
        transfer_chars:  sps.transfer_chars,
        full_range:      sps.full_range,
        mt_pending_job:  jidx,
        mt_pin_cnt:      0,
    };

    h264_mt_sync_and_bind(pool, dpb);
    pool.job_busy[jidx] = true;
    pool.job_dst_slot[jidx] = dst_slot;
    pool.job_pin_mask[jidx] = pin_mask;
    pool.job_order[pool.job_queue_len] = jidx;
    pool.job_queue_len += 1;
    ktv_h264_mt_begin_job(pool.mt_ctx_id, jidx);

    let _ = qput(H264MtJob {
        quit:           false,
        mt_ctx_id:      pool.mt_ctx_id,
        cache_gen:      pool.cache_gen,
        job_idx:        jidx,
        dst_slot:       dst_slot,
        pin_mask:       pin_mask,
        avcc_mode:      dec.avcc_mode,
        nal_len_size:   dec.nal_len_size,
        sps_id:         pps.sps_id,
        pps_id:         sh.pps_id,
        sps:            sps,
        pps:            pps,
        slots:          snap_slots,
        num_slots:      dpb.num_slots,
        mb_w:           dpb.mb_w,
        mb_h:           dpb.mb_h,
        max_refs:       sps.max_num_ref_frames,
        prev_poc_msb:   prev_msb,
        prev_poc_lsb:   prev_lsb,
        prev_frame_num: prev_fn,
        prev_fn_off:    prev_off,
        max_lt_idx:     dpb.max_lt_idx,
        cur_epoch:      dpb.cur_epoch,
        pkt:            h264_mt_owned_pkt(pkt),
    });
    return true;
}

// Pops the next display-order output frame from `dpb`, awaiting any pending B-frame worker on that slot.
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
    let out_slot = kometa_video::h264_dpb_pick_output(dpb, dec.reorder_limit, force_all);
    let s: i64 = out_slot;
    guard s >= 0 && s < 17 else { return kometa_video::VideoError.Ok; }
    let jidx: i64 = dpb.slots[s].mt_pending_job;
    if jidx >= 0 {
        if !h264_mt_wait_and_unpin_job(pool, dpb, jidx) {
            return kometa_video::VideoError.CorruptedBitstream;
        }
    }
    pool.last_popped_uid = dpb.slots[s].uid;
    let err = kometa_video::h264_export_dpb_slot(dpb, out_slot, out);
    if !kometa_video::ok(err) { return err; }
    got_frame = true;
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
    let saved_defer = dec.defer_export;
    let uid_before = dpb.next_uid;
    dec.defer_export = true;
    let err = kometa_video::h264_decode_packet(dec, dpb, ctx, pkt, out, got_frame);
    dec.defer_export = saved_defer;
    if dpb.next_uid > uid_before { pool.last_pushed_uid = dpb.next_uid - 1; }
    if !kometa_video::ok(err) {
        let _ = h264_mt_drain_all(pool, dpb);
        return err;
    }
    if saved_defer { return kometa_video::VideoError.Ok; }
    return h264_mt_pop_output_frame(pool, dec, dpb, out, got_frame, false);
}

fn h264_mt_drain_for_slots(pool: H264MtPool&, dpb: kometa_video::H264Dpb&, max_q: i64, need_free: i64) -> bool {
    for _ in 8 {
        if pool.job_queue_len <= 0 { return true; }
        if pool.job_queue_len < max_q && kometa_video::h264_dpb_free_slot_count(dpb) >= need_free { return true; }
        if !h264_mt_wait_and_unpin_job(pool, dpb, pool.job_order[0]) { return false; }
    }
    return true;
}

fn h264_mt_try_nonref_async(
    pool:       H264MtPool&,
    dec:        kometa_video::H264Decoder&,
    dpb:        kometa_video::H264Dpb&,
    pkt:        const u8[:],
    out:        kometa_video::VideoFrame&,
    got_frame:  bool&,
    dispatched: bool&,
) -> kometa_video::VideoError {
    dispatched = false;
    guard dec.reorder_limit > 0 else { return kometa_video::VideoError.Ok; }
    var sh = kometa_video::h264_empty_slice_hdr();
    var pps = kometa_video::h264_empty_pps();
    var sps = kometa_video::h264_empty_sps();
    guard kometa_video::h264_pkt_peek_nonref(dec, dpb, pkt, sh, pps, sps) else {
        return kometa_video::VideoError.Ok;
    }
    let max_conc = if pool.num_workers < H264_MT_MAX_JOBS { pool.num_workers } else { H264_MT_MAX_JOBS };
    if !h264_mt_drain_for_slots(pool, dpb, max_conc, 2) { return kometa_video::VideoError.CorruptedBitstream; }
    guard pool.job_queue_len < H264_MT_MAX_JOBS && kometa_video::h264_dpb_free_slot_count(dpb) >= 2 else {
        return kometa_video::VideoError.Ok;
    }
    if h264_mt_dispatch_nonref(pool, dec, dpb, pkt, sh, pps, sps) {
        dispatched = true;
        if dec.defer_export { return kometa_video::VideoError.Ok; }
        return h264_mt_pop_output_frame(pool, dec, dpb, out, got_frame, false);
    }
    return kometa_video::VideoError.Ok;
}

fn h264_mt_prepare_inline_queue(pool: H264MtPool&, dec: const kometa_video::H264Decoder&, dpb: kometa_video::H264Dpb&, pkt: const u8[:]) -> bool {
    if pool.job_queue_len <= 0 { return true; }
    if h264_mt_pkt_needs_drain(dec, dpb, pkt) { return h264_mt_drain_all(pool, dpb); }
    return h264_mt_drain_for_slots(pool, dpb, H264_MT_MAX_JOBS + 1, 1);
}

// Decodes one H.264 access unit packet, dispatching non-reference B-frames asynchronously across `pool`.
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
    if pool.num_workers < 1 || pool.mt_ctx_id < 0 {
        let uid_before = dpb.next_uid;
        let err = kometa_video::h264_decode_packet(dec, dpb, ctx, pkt, out, got_frame);
        if dpb.next_uid > uid_before { pool.last_pushed_uid = dpb.next_uid - 1; }
        return err;
    }
    var dispatched = false;
    let aerr = h264_mt_try_nonref_async(pool, dec, dpb, pkt, out, got_frame, dispatched);
    if !kometa_video::ok(aerr) || dispatched { return aerr; }
    if !h264_mt_prepare_inline_queue(pool, dec, dpb, pkt) {
        return kometa_video::VideoError.CorruptedBitstream;
    }
    return h264_mt_decode_inline(pool, dec, dpb, ctx, pkt, out, got_frame);
}

// Initializes persistent worker threads (`n_workers - 1`, clamped `[0, 7]`) for H.264 non-ref B-frame decoding.
fn h264_mt_init(pool: H264MtPool&, n_workers: i64) {
    h264_mt_shutdown(pool);
    let cnt = if n_workers > 8 { 7 } else if n_workers > 1 { n_workers - 1 } else { 0 };
    if cnt >= 1 { pool.mt_ctx_id = ktv_h264_mt_alloc_ctx(); }
    for _ in 0..cnt { pool.workers.push(thread_spawn(h264_mt_worker)); }
    pool.num_workers = cnt;
    pool.job_busy = [false; 8];
    pool.job_dst_slot = [-1; 8];
    pool.job_pin_mask = [0; 8];
    pool.job_order = [-1; 8];
    pool.job_queue_len = 0;
    pool.last_pushed_uid = -1;
    pool.last_popped_uid = -1;
}

// Drains any pending jobs, stops all H.264 worker threads in `pool`, and frees the shared C context.
fn h264_mt_shutdown(pool: H264MtPool&) {
    for _ in 8 {
        if pool.job_queue_len <= 0 { break; }
        let jidx: i64 = pool.job_order[0];
        if jidx >= 0 && jidx < 8 && pool.job_busy[jidx] {
            let _ = ktv_h264_mt_wait_job(pool.mt_ctx_id, jidx as! i32);
            pool.job_busy[jidx] = false;
        }
        h264_mt_remove_order(pool, jidx);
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
