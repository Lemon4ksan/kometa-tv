// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure Sans-IO H.264 DPB checkpoint snapshot and bounded LRU cache (`<= 24` slots, 128 MiB budget).
namespace kometa_av;

const CKPT_STORE_MAX_SLOTS:   i64 = 24;
const CKPT_STORE_BYTE_BUDGET: i64 = 134_217_728;
const CKPT_SPS_BYTES_EST:     i64 = 640;
const CKPT_PPS_BYTES_EST:     i64 = 320;
const CKPT_COL_MV_BYTES_EST:  i64 = 16;
const CKPT_HDR_BYTES_EST:     i64 = 4096;

// Plain flat DPB/decoder snapshot safe to transfer across queues (`qput<SeekCkpt>`).
struct SeekCkpt {
    valid:             bool                          = false,
    kidx:              i64                           = -1,
    mp4_pos:           i64                           = 0,
    max_coded_pts_us:  i64                           = -1,
    min_future_pts_us: i64                           = -1,
    last_use:          i64                           = 0,
    byte_size:         i64                           = 0,
    dec_width:         i64                           = 0,
    dec_height:        i64                           = 0,
    frame_cnt:         i64                           = 0,
    last_video_pts_us: i64                           = -1,
    dpb_num_slots:     i64                           = 0,
    mb_w:              i64                           = 0,
    mb_h:              i64                           = 0,
    y_stride:          i64                           = 0,
    c_stride:          i64                           = 0,
    y_plane_bytes:     i64                           = 0,
    c_plane_bytes:     i64                           = 0,
    active_yuv_slots:  i64                           = 0,
    active_ref_slots:  i64                           = 0,
    dpb_slots:         kometa_video::H264DpbSlot[17] = [kometa_video::H264DpbSlot {}; 17],
    l0_list:           i32[17]                       = [-1; 17],
    l0_len:            i64                           = 0,
    l1_list:           i32[17]                       = [-1; 17],
    l1_len:            i64                           = 0,
    prev_poc_msb:      i32                           = 0,
    prev_poc_lsb:      i32                           = 0,
    prev_frame_num:    i32                           = 0,
    prev_fn_off:       i32                           = 0,
    max_lt_idx:        i32                           = -1,
    cur_epoch:         i32                           = 0,
    next_uid:          i32                           = 1,
    last_sh:           kometa_video::H264SliceHdr    = kometa_video::h264_empty_slice_hdr(),
    nal_len_size:      i32                           = 4,
    avcc_mode:         bool                          = false,
    frame_poc:         i32                           = 0,
    slice_id:          i32                           = 0,
    reorder_limit:     i32                           = 0,
    h264_ts:           kometa_tv::VideoH264Ts[32]    = [kometa_tv::VideoH264Ts {}; 32],
    sps_tbl:           kometa_video::H264Sps[]       = [],
    pps_tbl:           kometa_video::H264Pps[]       = [],
    y_data:            u8[]                          = [],
    u_data:            u8[]                          = [],
    v_data:            u8[]                          = [],
    col_mvs:           kometa_video::H264ColMv[]     = [],
}

// Bounded LRU checkpoint cache (`<= 24` entries, `128 MiB` byte budget).
struct SeekCkptStore {
    total_bytes: i64           = 0,
    use_tick:    i64           = 0,
    slots:       SeekCkpt[>..] = [],
}

fn ckpt_append_u8_span(dst: u8[>..]&, src: const u8[:], off: i64, len: i64) -> bool {
    guard off >= 0 && len >= 0 && off <= src.len else { return false; }
    let tail = src[off..];
    guard len <= tail.len else { return false; }
    if len > 0 { dst.append(tail[0..len]); }
    return true;
}

fn ckpt_append_col_span(
    dst: kometa_video::H264ColMv[>..]&,
    src: const kometa_video::H264ColMv[:],
    off: i64,
    len: i64,
) -> bool {
    guard off >= 0 && len >= 0 && off <= src.len else { return false; }
    let tail = src[off..];
    guard len <= tail.len else { return false; }
    if len > 0 { dst.append(tail[0..len]); }
    return true;
}

fn ckpt_copy_u8_span(dst: u8[:], dst_off: i64, src: const u8[:], src_off: i64, len: i64) -> bool {
    guard len >= 0 && dst_off >= 0 && src_off >= 0 else { return false; }
    guard dst_off <= dst.len && src_off <= src.len else { return false; }
    let d_tail = dst[dst_off..];
    let s_tail = src[src_off..];
    guard len <= d_tail.len && len <= s_tail.len else { return false; }
    if len > 0 { d_tail[0..len].move_from(s_tail[0..len]); }
    return true;
}

fn ckpt_copy_col_span(
    dst:     kometa_video::H264ColMv[:],
    dst_off: i64,
    src:     const kometa_video::H264ColMv[:],
    src_off: i64,
    len:     i64,
) -> bool {
    guard len >= 0 && dst_off >= 0 && src_off >= 0 else { return false; }
    guard dst_off <= dst.len && src_off <= src.len else { return false; }
    let d_tail = dst[dst_off..];
    let s_tail = src[src_off..];
    guard len <= d_tail.len && len <= s_tail.len else { return false; }
    if len > 0 { d_tail[0..len].move_from(s_tail[0..len]); }
    return true;
}

fn ckpt_zero_col_span(dst: kometa_video::H264ColMv[:], off: i64, len: i64) -> bool {
    guard len >= 0 && off >= 0 && off <= dst.len else { return false; }
    let tail = dst[off..];
    guard len <= tail.len else { return false; }
    if len > 0 { fill(tail[0..len], kometa_video::H264ColMv {}); }
    return true;
}

fn ckpt_dpb_dims_ok(dpb: const kometa_video::H264Dpb&) -> bool {
    let n = dpb.num_slots;
    guard n > 0 && n <= 17 && dpb.mb_w > 0 && dpb.mb_h > 0 && dpb.mb_w <= 512 && dpb.mb_h <= 512 else {
        return false;
    }
    let y_str = dpb.mb_w * 16;
    let c_str = dpb.mb_w * 8;
    let y_sz = y_str * dpb.mb_h * 16;
    let c_sz = c_str * dpb.mb_h * 8;
    return dpb.y_stride == y_str && dpb.c_stride == c_str &&
        dpb.y_plane_bytes == y_sz && dpb.c_plane_bytes == c_sz;
}

fn ckpt_dpb_geom_ok(dpb: const kometa_video::H264Dpb&) -> bool {
    guard ckpt_dpb_dims_ok(dpb) else { return false; }
    let n = dpb.num_slots;
    let y_sz = dpb.y_plane_bytes;
    let c_sz = dpb.c_plane_bytes;
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    return dpb.pool_y.len >= n * y_sz && dpb.pool_u.len >= n * c_sz &&
        dpb.pool_v.len >= n * c_sz && dpb.col_mvs.len >= n * n4;
}

fn ckpt_session_ready_h264(s: const AvSession&) -> bool {
    guard s.ready && s.phase == AvPhase.Streaming else { return false; }
    guard s.info.container == AvContainer.Mp4 && !s.mp4.is_fragmented else { return false; }
    return s.dec.initialized && s.dec.codec == kometa_tv::VideoCodec.H264;
}

fn ckpt_can_capture_h264(s: const AvSession&, vid: const kometa_tv::VideoCodecWork&, kidx: i64) -> bool {
    guard ckpt_session_ready_h264(s) else { return false; }
    guard !vid.h264.in_frame && !s.video_draining && !s.video_flushing && !s.video_error && !s.video_eos else {
        return false;
    }
    guard kidx >= 0 && kidx == s.cur_gop_kidx && s.mp4.pos > kidx && s.mp4.pos <= s.mp4.samples.len else {
        return false;
    }
    return ckpt_dpb_geom_ok(vid.h264_dpb);
}

fn ckpt_pack_ps_tables(
    h264:    const kometa_video::H264Decoder&,
    sps_out: kometa_video::H264Sps[>..]&,
    pps_out: kometa_video::H264Pps[>..]&,
) {
    sps_out.clear();
    pps_out.clear();
    for &sps in h264.sps_tbl {
        if sps.valid && sps.sps_id >= 0 && sps.sps_id < 32 {
            sps_out.push(sps);
        }
    }
    for &pps in h264.pps_tbl {
        if pps.valid && pps.pps_id >= 0 && pps.pps_id < 256 {
            pps_out.push(pps);
        }
    }
}

fn ckpt_pack_dpb_slot(
    dpb:     const kometa_video::H264Dpb&,
    slot:    i64,
    y_tmp:   u8[>..]&,
    u_tmp:   u8[>..]&,
    v_tmp:   u8[>..]&,
    col_tmp: kometa_video::H264ColMv[>..]&,
    is_ref:  bool,
) -> bool {
    let y_sz = dpb.y_plane_bytes;
    let c_sz = dpb.c_plane_bytes;
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    guard ckpt_append_u8_span(y_tmp, dpb.pool_y[..], slot * y_sz, y_sz) else { return false; }
    guard ckpt_append_u8_span(u_tmp, dpb.pool_u[..], slot * c_sz, c_sz) else { return false; }
    guard ckpt_append_u8_span(v_tmp, dpb.pool_v[..], slot * c_sz, c_sz) else { return false; }
    if is_ref {
        guard ckpt_append_col_span(col_tmp, dpb.col_mvs[..], slot * n4, n4) else { return false; }
    }
    return true;
}

// Captures a Sans-IO H.264 DPB/decoder snapshot between frames at `s.mp4.pos`.
fn ckpt_capture_h264(
    s:                 const AvSession&,
    vid:               const kometa_tv::VideoCodecWork&,
    kidx:              i64,
    max_coded_pts_us:  i64,
    min_future_pts_us: i64,
) -> SeekCkpt, bool {
    guard ckpt_can_capture_h264(s, vid, kidx) else {
        return SeekCkpt { .. }, false;
    }
    let dpb .= vid.h264_dpb;
    let n = dpb.num_slots;
    guard n > 0 && n <= 17 else { return SeekCkpt { .. }, false; }

    var dpb_slots:  kometa_video::H264DpbSlot[17] = [kometa_video::H264DpbSlot {}; 17];
    var active_yuv: i64                           = 0;
    var active_ref: i64                           = 0;
    var y_tmp:      u8[>..]                       = [];
    var u_tmp:      u8[>..]                       = [];
    var v_tmp:      u8[>..]                       = [];
    var col_tmp:    kometa_video::H264ColMv[>..]  = [];
    for i in n {
        let sl = dpb.slots[i];
        if sl.used && (sl.is_ref || sl.need_output) {
            dpb_slots[i] = sl;
            active_yuv += 1;
            if sl.is_ref { active_ref += 1; }
            guard ckpt_pack_dpb_slot(dpb, i, y_tmp, u_tmp, v_tmp, col_tmp, sl.is_ref) else {
                return SeekCkpt { .. }, false;
            }
        }
    }

    var sps_tmp: kometa_video::H264Sps[>..] = [];
    var pps_tmp: kometa_video::H264Pps[>..] = [];
    ckpt_pack_ps_tables(vid.h264, sps_tmp, pps_tmp);
    let byte_sz = y_tmp.len + u_tmp.len + v_tmp.len + col_tmp.len * CKPT_COL_MV_BYTES_EST +
        sps_tmp.len * CKPT_SPS_BYTES_EST + pps_tmp.len * CKPT_PPS_BYTES_EST + CKPT_HDR_BYTES_EST;
    return SeekCkpt {
        valid:             true,
        kidx:              kidx,
        mp4_pos:           s.mp4.pos,
        max_coded_pts_us:  max_coded_pts_us,
        min_future_pts_us: min_future_pts_us,
        last_use:          0,
        byte_size:         byte_sz,
        dec_width:         s.dec.width,
        dec_height:        s.dec.height,
        frame_cnt:         s.dec.frame_cnt,
        last_video_pts_us: s.last_video_pts_us,
        dpb_num_slots:     dpb.num_slots,
        mb_w:              dpb.mb_w,
        mb_h:              dpb.mb_h,
        y_stride:          dpb.y_stride,
        c_stride:          dpb.c_stride,
        y_plane_bytes:     dpb.y_plane_bytes,
        c_plane_bytes:     dpb.c_plane_bytes,
        active_yuv_slots:  active_yuv,
        active_ref_slots:  active_ref,
        dpb_slots:         dpb_slots,
        l0_list:           dpb.l0_list,
        l0_len:            dpb.l0_len,
        l1_list:           dpb.l1_list,
        l1_len:            dpb.l1_len,
        prev_poc_msb:      dpb.prev_poc_msb,
        prev_poc_lsb:      dpb.prev_poc_lsb,
        prev_frame_num:    dpb.prev_frame_num,
        prev_fn_off:       dpb.prev_fn_off,
        max_lt_idx:        dpb.max_lt_idx,
        cur_epoch:         dpb.cur_epoch,
        next_uid:          dpb.next_uid,
        last_sh:           vid.h264.last_sh,
        nal_len_size:      vid.h264.nal_len_size,
        avcc_mode:         vid.h264.avcc_mode,
        frame_poc:         vid.h264.frame_poc,
        slice_id:          vid.h264.slice_id,
        reorder_limit:     vid.h264.reorder_limit,
        h264_ts:           s.dec.h264_ts,
        sps_tbl:           sps_tmp[..],
        pps_tbl:           pps_tmp[..],
        y_data:            y_tmp[..],
        u_data:            u_tmp[..],
        v_data:            v_tmp[..],
        col_mvs:           col_tmp[..],
    }, true;
}

fn ckpt_validate_slots(ck: const SeekCkpt&) -> bool {
    let n = ck.dpb_num_slots;
    guard n > 0 && n <= 17 else { return false; }
    var cnt_yuv: i64 = 0;
    var cnt_ref: i64 = 0;
    for i in n {
        let sl = ck.dpb_slots[i];
        if sl.used && (sl.is_ref || sl.need_output) {
            cnt_yuv += 1;
            if sl.is_ref { cnt_ref += 1; }
        } else if sl.used || sl.is_ref || sl.need_output {
            return false;
        }
    }
    return cnt_yuv == ck.active_yuv_slots && cnt_ref == ck.active_ref_slots;
}

fn ckpt_validate_ps_tables(ck: const SeekCkpt&) -> bool {
    for &sps in ck.sps_tbl {
        if sps.sps_id < 0 || sps.sps_id >= 32 { return false; }
    }
    for &pps in ck.pps_tbl {
        if pps.pps_id < 0 || pps.pps_id >= 256 { return false; }
    }
    return true;
}

fn ckpt_dims_and_planes_ok(ck: const SeekCkpt&) -> bool {
    guard ck.mb_w > 0 && ck.mb_h > 0 && ck.mb_w <= 512 && ck.mb_h <= 512 else { return false; }
    let y_sz = ck.mb_w * 16 * ck.mb_h * 16;
    let c_sz = ck.mb_w * 8 * ck.mb_h * 8;
    let n4 = ck.mb_w * ck.mb_h * 16;
    guard ck.y_stride == ck.mb_w * 16 && ck.c_stride == ck.mb_w * 8 else { return false; }
    guard ck.y_plane_bytes == y_sz && ck.c_plane_bytes == c_sz else { return false; }
    return ck.y_data.len == ck.active_yuv_slots * y_sz && ck.u_data.len == ck.active_yuv_slots * c_sz &&
        ck.v_data.len == ck.active_yuv_slots * c_sz && ck.col_mvs.len == ck.active_ref_slots * n4;
}

fn ckpt_can_restore_h264(s: const AvSession&, ck: const SeekCkpt&) -> bool {
    guard ck.valid && ck.kidx >= 0 && ck.mp4_pos > ck.kidx && ck.mp4_pos <= s.mp4.samples.len else {
        return false;
    }
    guard ckpt_session_ready_h264(s) else { return false; }
    return ckpt_dims_and_planes_ok(ck) && ckpt_validate_slots(ck) && ckpt_validate_ps_tables(ck);
}

fn ckpt_restore_dpb_slot(
    dpb:    kometa_video::H264Dpb&,
    ck:     const SeekCkpt&,
    slot:   i64,
    is_ref: bool,
    yuv_k:  i64&,
    col_k:  i64&,
) -> bool {
    let y_sz = ck.y_plane_bytes;
    let c_sz = ck.c_plane_bytes;
    let n4 = ck.mb_w * ck.mb_h * 16;
    guard ckpt_copy_u8_span(dpb.pool_y[..], slot * y_sz, ck.y_data[..], yuv_k * y_sz, y_sz) else { return false; }
    guard ckpt_copy_u8_span(dpb.pool_u[..], slot * c_sz, ck.u_data[..], yuv_k * c_sz, c_sz) else { return false; }
    guard ckpt_copy_u8_span(dpb.pool_v[..], slot * c_sz, ck.v_data[..], yuv_k * c_sz, c_sz) else { return false; }
    yuv_k += 1;
    if is_ref {
        guard ckpt_copy_col_span(dpb.col_mvs[..], slot * n4, ck.col_mvs[..], col_k * n4, n4) else {
            return false;
        }
        col_k += 1;
        return true;
    }
    return ckpt_zero_col_span(dpb.col_mvs[..], slot * n4, n4);
}

fn ckpt_restore_dpb_planes(dpb: kometa_video::H264Dpb&, ck: const SeekCkpt&) -> bool {
    let n = ck.dpb_num_slots;
    guard n > 0 && n <= 17 && n <= dpb.num_slots else { return false; }
    guard ckpt_dpb_geom_ok(dpb) else { return false; }
    var yuv_k: i64 = 0;
    var col_k: i64 = 0;
    for i in n {
        let sl = ck.dpb_slots[i];
        dpb.slots[i] = sl;
        if sl.used && (sl.is_ref || sl.need_output) {
            guard ckpt_restore_dpb_slot(dpb, ck, i, sl.is_ref, yuv_k, col_k) else { return false; }
        }
    }
    dpb.l0_list = ck.l0_list;
    dpb.l0_len = ck.l0_len;
    dpb.l1_list = ck.l1_list;
    dpb.l1_len = ck.l1_len;
    dpb.prev_poc_msb = ck.prev_poc_msb;
    dpb.prev_poc_lsb = ck.prev_poc_lsb;
    dpb.prev_frame_num = ck.prev_frame_num;
    dpb.prev_fn_off = ck.prev_fn_off;
    dpb.max_lt_idx = ck.max_lt_idx;
    dpb.cur_epoch = ck.cur_epoch;
    dpb.next_uid = ck.next_uid;
    return yuv_k == ck.active_yuv_slots && col_k == ck.active_ref_slots;
}

fn ckpt_restore_h264_decoder(vid: kometa_tv::VideoCodecWork&, ck: const SeekCkpt&) {
    for &sps in ck.sps_tbl {
        let sid: i64 = sps.sps_id;
        if sid >= 0 && sid < vid.h264.sps_tbl.len { vid.h264.sps_tbl[sid] = sps; }
    }
    for &pps in ck.pps_tbl {
        let pid: i64 = pps.pps_id;
        if pid >= 0 && pid < vid.h264.pps_tbl.len { vid.h264.pps_tbl[pid] = pps; }
    }
    vid.h264.last_sh = ck.last_sh;
    vid.h264.nal_len_size = ck.nal_len_size;
    vid.h264.avcc_mode = ck.avcc_mode;
    vid.h264.in_frame = false;
    vid.h264.frame_keyframe = false;
    vid.h264.frame_poc = ck.frame_poc;
    vid.h264.slice_id = ck.slice_id;
    vid.h264.mbs_done = 0;
    vid.h264.has_b_slice = false;
    vid.h264.l1_ready = false;
    vid.h264.reorder_limit = ck.reorder_limit;
    vid.h264.defer_export = false;
}

fn ckpt_restore_session_fields(s: AvSession&, ck: const SeekCkpt&, target_us: i64) {
    s.dec.width = ck.dec_width;
    s.dec.height = ck.dec_height;
    s.dec.frame_cnt = ck.frame_cnt;
    s.dec.last_shown = false;
    s.dec.nal_len_size = ck.nal_len_size;
    s.dec.h264_ts = ck.h264_ts;
    s.video_eos = false;
    s.video_flushing = false;
    s.video_draining = false;
    s.video_error = false;
    s.video_err = kometa_video::VideoError.Ok;
    s.has_preroll_last = false;
    s.ckpt_skip_all = false;
    s.cur_gop_kidx = ck.kidx;
    s.last_video_pts_us = ck.last_video_pts_us;
    if ck.mp4_pos >= s.mp4.samples.len || !av_mp4_pkt_in_io_buf(s, ck.mp4_pos) {
        s.video_io_buf.clear();
        s.video_io_start = 0;
    }
    s.mp4.pos = ck.mp4_pos;
    av_clear_need(s);
    s.seek_preroll_us = if target_us >= 0 { target_us } else { -1 };
    av_sync_skip_export_before_us(s);
}

// Restores H.264 decoder, DPB, and session state from `ck` for seeking toward `target_us`.
fn ckpt_restore_h264(
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    ck:        const SeekCkpt&,
    target_us: i64,
) -> bool {
    guard ckpt_can_restore_h264(s, ck) else { return false; }
    kometa_video::h264_init(vid.h264, vid.h264_dpb);
    let mr: i32 = if ck.dpb_num_slots > 4 { (ck.dpb_num_slots - 4) as! i32 } else { 0 };
    guard kometa_video::h264_dpb_configure(vid.h264_dpb, ck.mb_w, ck.mb_h, mr) else { return false; }
    guard ckpt_restore_dpb_planes(vid.h264_dpb, ck) else {
        kometa_video::h264_init(vid.h264, vid.h264_dpb);
        return false;
    }
    ckpt_restore_h264_decoder(vid, ck);
    ckpt_restore_session_fields(s, ck, target_us);
    return true;
}

fn ckpt_store_pick_victim(
    keep:      const bool[CKPT_STORE_MAX_SLOTS]&,
    last_uses: const i64[CKPT_STORE_MAX_SLOTS]&,
    n:         i64,
) -> i64 {
    guard n >= 0 && n <= CKPT_STORE_MAX_SLOTS else { return -1; }
    var victim:   i64 = -1;
    var best_use: i64 = 0;
    for i in n {
        if !keep[i] { continue; }
        let lu = last_uses[i];
        if victim < 0 || lu < best_use {
            victim = i;
            best_use = lu;
        }
    }
    return victim;
}

fn ckpt_collect_slot(
    slot:       const SeekCkpt&,
    ck:         const SeekCkpt&,
    i:          i64,
    keep:       bool[CKPT_STORE_MAX_SLOTS]&,
    last_uses:  i64[CKPT_STORE_MAX_SLOTS]&,
    slot_bytes: i64[CKPT_STORE_MAX_SLOTS]&,
    kept_cnt:   i64&,
    kept_bytes: i64&,
) {
    if i < CKPT_STORE_MAX_SLOTS && slot.valid && !(slot.kidx == ck.kidx && slot.mp4_pos == ck.mp4_pos) {
        keep[i] = true;
        last_uses[i] = slot.last_use;
        slot_bytes[i] = slot.byte_size;
        kept_cnt += 1;
        kept_bytes += slot.byte_size;
    }
}

fn ckpt_store_collect_kept(
    st:         const SeekCkptStore&,
    ck:         const SeekCkpt&,
    keep:       bool[CKPT_STORE_MAX_SLOTS]&,
    last_uses:  i64[CKPT_STORE_MAX_SLOTS]&,
    slot_bytes: i64[CKPT_STORE_MAX_SLOTS]&,
    kept_bytes: i64&,
) -> i64 {
    var kept_cnt: i64 = 0;
    kept_bytes = 0;
    for slot, i in st.slots {
        ckpt_collect_slot(slot, ck, i, keep, last_uses, slot_bytes, kept_cnt, kept_bytes);
    }
    return kept_cnt;
}

fn ckpt_store_plan_evict(
    st:         const SeekCkptStore&,
    ck:         const SeekCkpt&,
    keep:       bool[CKPT_STORE_MAX_SLOTS]&,
    kept_bytes: i64&,
) -> bool {
    var last_uses:  i64[CKPT_STORE_MAX_SLOTS] = [0; CKPT_STORE_MAX_SLOTS];
    var slot_bytes: i64[CKPT_STORE_MAX_SLOTS] = [0; CKPT_STORE_MAX_SLOTS];
    var kept_cnt = ckpt_store_collect_kept(st, ck, keep, last_uses, slot_bytes, kept_bytes);
    let can_append = kept_cnt == st.slots.len && kept_cnt < CKPT_STORE_MAX_SLOTS &&
        kept_bytes + ck.byte_size <= CKPT_STORE_BYTE_BUDGET;
    if can_append { return true; }

    let n = if st.slots.len < CKPT_STORE_MAX_SLOTS { st.slots.len } else { CKPT_STORE_MAX_SLOTS };
    while kept_cnt >= CKPT_STORE_MAX_SLOTS || kept_bytes + ck.byte_size > CKPT_STORE_BYTE_BUDGET {
        let v = ckpt_store_pick_victim(keep, last_uses, n);
        if v < 0 || v >= CKPT_STORE_MAX_SLOTS { break; }
        keep[v] = false;
        kept_cnt -= 1;
        kept_bytes -= slot_bytes[v];
    }
    return false;
}

fn ckpt_push_kept_slot(next: SeekCkpt[>..]&, slot: const SeekCkpt&) {
    next.push(copy(slot));
}

// Inserts or refreshes `ck` in `st`, evicting least-recently-used entries to stay within limits and budget.
fn ckpt_store_put(st: SeekCkptStore&, ck: const SeekCkpt&) {
    guard ck.valid && ck.kidx >= 0 && ck.byte_size > 0 && ck.byte_size <= CKPT_STORE_BYTE_BUDGET else {
        return;
    }
    var keep:       bool[CKPT_STORE_MAX_SLOTS] = [false; CKPT_STORE_MAX_SLOTS];
    var kept_bytes: i64                        = 0;
    if ckpt_store_plan_evict(st, ck, keep, kept_bytes) {
        st.use_tick += 1;
        let added .= st.slots.push(copy(ck));
        added.last_use = st.use_tick;
        st.total_bytes = kept_bytes + ck.byte_size;
        return;
    }
    var next: SeekCkpt[>..] = [];
    for slot, i in st.slots {
        if i < CKPT_STORE_MAX_SLOTS && keep[i] { ckpt_push_kept_slot(next, slot); }
    }
    st.use_tick += 1;
    let added .= next.push(copy(ck));
    added.last_use = st.use_tick;
    st.slots = copy(next);
    st.total_bytes = kept_bytes + ck.byte_size;
}

fn ckpt_matches_seek(ck: const SeekCkpt&, kidx: i64, target_us: i64) -> bool {
    return ck.valid && ck.kidx == kidx && ck.max_coded_pts_us < target_us &&
        ck.min_future_pts_us >= ck.max_coded_pts_us;
}

fn ckpt_consider_slot(
    ck:        const SeekCkpt&,
    i:         i64,
    kidx:      i64,
    target_us: i64,
    best_idx:  i64&,
    best_pos:  i64&,
) {
    if ckpt_matches_seek(ck, kidx, target_us) {
        if best_idx < 0 || ck.mp4_pos > best_pos {
            best_idx = i;
            best_pos = ck.mp4_pos;
        }
    }
}

fn ckpt_set_last_use(ck: SeekCkpt&, tick: i64) {
    ck.last_use = tick;
}

// Returns the slot index of the furthest valid checkpoint in `kidx` safe for `target_us`, or `-1`.
fn ckpt_store_find_best(st: SeekCkptStore&, kidx: i64, target_us: i64) -> i64 {
    guard kidx >= 0 else { return -1; }
    var best_idx: i64 = -1;
    var best_pos: i64 = -1;
    for ck, i in st.slots {
        ckpt_consider_slot(ck, i, kidx, target_us, best_idx, best_pos);
    }
    if best_idx >= 0 {
        st.use_tick += 1;
        let tick = st.use_tick;
        for ck, i in st.slots {
            if i == best_idx {
                ckpt_set_last_use(ck, tick);
                break;
            }
        }
    }
    return best_idx;
}

fn ckpt_copy_if_valid(ck: const SeekCkpt&) -> SeekCkpt, bool {
    let ok = ck.valid;
    return copy(ck), ok;
}

// Returns a copy of slot `slot_idx` and `true` if valid, or `(default, false)`.
fn ckpt_store_get(st: const SeekCkptStore&, slot_idx: i64) -> SeekCkpt, bool {
    guard slot_idx >= 0 && slot_idx < st.slots.len else {
        return SeekCkpt { .. }, false;
    }
    for ck, i in st.slots {
        if i == slot_idx { return ckpt_copy_if_valid(ck); }
    }
    return SeekCkpt { .. }, false;
}

// Restores slot `slot_idx` from `st` directly into `s`/`vid` without copying `SeekCkpt`.
fn ckpt_store_restore_h264(
    st:        const SeekCkptStore&,
    slot_idx:  i64,
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    target_us: i64,
) -> bool {
    guard slot_idx >= 0 && slot_idx < st.slots.len else { return false; }
    for ck, i in st.slots {
        if i == slot_idx {
            return ckpt_restore_h264(s, vid, ck, target_us);
        }
    }
    return false;
}

// Finds the best checkpoint for `(kidx, target_us)` in `st` and applies it without copying `SeekCkpt`.
fn av_store_seek_mp4_with_ckpt(
    st:        SeekCkptStore&,
    s:         AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    kidx:      i64,
    target_us: i64,
) -> bool {
    let slot_idx = ckpt_store_find_best(st, kidx, target_us);
    guard slot_idx >= 0 else { return false; }
    for ck, i in st.slots {
        if i == slot_idx {
            return av_seek_mp4_with_ckpt(s, vid, ck, target_us);
        }
    }
    return false;
}
