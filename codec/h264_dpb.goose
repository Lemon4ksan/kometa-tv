// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Decoded Picture Buffer (DPB), Picture Order Count (POC),
// Reference Picture List Construction/Modification, and MMCO Marking (Section 8.2).
namespace kometa_video;

const H264_MAX_DPB_SLOTS:    i64 = 17;
const H264_SORT_PICNUM_DESC: i32 = 0;
const H264_SORT_LT_ASC:      i32 = 1;
const H264_SORT_POC_ASC:     i32 = 2;
const H264_SORT_POC_DESC:    i32 = 3;

struct H264ColMv {
    x:       i16 = 0,
    y:       i16 = 0,
    ref_poc: i32 = 0,
    ref_uid: i32 = -1,
    ref_idx: i8  = -1,
}

struct H264DpbSlot {
    used:             bool = false,
    is_ref:           bool = false,
    need_output:      bool = false,
    is_long:          bool = false,
    keyframe:         bool = false,
    frame_num:        i32  = 0,
    frame_num_wrap:   i32  = 0,
    pic_num:          i32  = 0,
    lt_idx:           i32  = 0,
    poc:              i32  = 0,
    epoch:            i32  = 0,
    uid:              i32  = 0,
    crop_w:           i64  = 0,
    crop_h:           i64  = 0,
    crop_l:           i64  = 0,
    crop_t:           i64  = 0,
    matrix_coeffs:    i32  = 5,
    color_primaries:  i32  = 2,
    transfer_chars:   i32  = 2,
    full_range:       bool = false,
    col_corners_only: bool = false,
    mt_pending_job:   i32  = -1,
    mt_pin_cnt:       i32  = 0,
}

root struct H264Dpb {
    slots:          H264DpbSlot[17] = [H264DpbSlot {}; 17],
    l0_list:        i32[17]         = [-1; 17],
    l0_len:         i64             = 0,
    l1_list:        i32[17]         = [-1; 17],
    l1_len:         i64             = 0,
    num_slots:      i64             = 0,
    mb_w:           i64             = 0,
    mb_h:           i64             = 0,
    y_stride:       i64             = 0,
    c_stride:       i64             = 0,
    y_plane_bytes:  i64             = 0,
    c_plane_bytes:  i64             = 0,
    pool_y:         u8[>..]         = [],
    pool_u:         u8[>..]         = [],
    pool_v:         u8[>..]         = [],
    col_mvs:        H264ColMv[>..]  = [],
    prev_poc_msb:   i32             = 0,
    prev_poc_lsb:   i32             = 0,
    prev_frame_num: i32             = 0,
    prev_fn_off:    i32             = 0,
    max_lt_idx:     i32             = -1,
    cur_epoch:      i32             = 0,
    next_uid:       i32             = 1,
}

struct H264DpbView {
    slots:         H264DpbSlot[:],
    l0_list:       i32[:],
    l1_list:       i32[:],
    col_mvs:       H264ColMv[:],
    pool_y:        u8[:],
    pool_u:        u8[:],
    pool_v:        u8[:],
    l0_len:        i64,
    l1_len:        i64,
    num_slots:     i64,
    mb_w:          i64,
    mb_h:          i64,
    y_stride:      i64,
    c_stride:      i64,
    y_plane_bytes: i64,
    c_plane_bytes: i64,
}

fn h264_make_dpb_view(dpb: H264Dpb&) -> H264DpbView {
    return H264DpbView {
        slots:         dpb.slots[..],
        l0_list:       dpb.l0_list[..],
        l1_list:       dpb.l1_list[..],
        col_mvs:       dpb.col_mvs[..],
        pool_y:        dpb.pool_y[..],
        pool_u:        dpb.pool_u[..],
        pool_v:        dpb.pool_v[..],
        l0_len:        dpb.l0_len,
        l1_len:        dpb.l1_len,
        num_slots:     dpb.num_slots,
        mb_w:          dpb.mb_w,
        mb_h:          dpb.mb_h,
        y_stride:      dpb.y_stride,
        c_stride:      dpb.c_stride,
        y_plane_bytes: dpb.y_plane_bytes,
        c_plane_bytes: dpb.c_plane_bytes,
    };
}

fn h264_dpb_reset(dpb: H264Dpb&) {
    dpb.slots = [H264DpbSlot {}; 17];
    dpb.l0_list = [-1; 17];
    dpb.l1_list = [-1; 17];
    dpb.l0_len = 0;
    dpb.l1_len = 0;
    dpb.prev_poc_msb = 0;
    dpb.prev_poc_lsb = 0;
    dpb.prev_frame_num = 0;
    dpb.prev_fn_off = 0;
    dpb.max_lt_idx = -1;
    dpb.cur_epoch = 0;
}

fn h264_dpb_ensure_planes(dpb: H264Dpb&) -> bool {
    guard dpb.mb_w > 0 && dpb.mb_h > 0 && dpb.num_slots > 0 && dpb.num_slots <= H264_MAX_DPB_SLOTS else {
        return false;
    }
    let req_y = dpb.num_slots * dpb.y_plane_bytes;
    let req_c = dpb.num_slots * dpb.c_plane_bytes;
    if dpb.pool_y.len == req_y && dpb.pool_u.len == req_c && dpb.pool_v.len == req_c {
        return true;
    }
    codec_reset_buf(dpb.pool_y, req_y, 128);
    codec_reset_buf(dpb.pool_u, req_c, 128);
    codec_reset_buf(dpb.pool_v, req_c, 128);
    return true;
}

fn h264_dpb_configure_ex(dpb: H264Dpb&, mb_w: i64, mb_h: i64, max_refs: i32, alloc_planes: bool) -> bool {
    guard mb_w > 0 && mb_h > 0 && mb_w <= 512 && mb_h <= 512 else { return false; }
    let mr: i64 = max_refs;
    let req_slots = clamp(mr + 6, 6, H264_MAX_DPB_SLOTS);

    let y_str = mb_w * 16;
    let c_str = mb_w * 8;
    let y_sz = y_str * mb_h * 16;
    let c_sz = c_str * mb_h * 8;
    let n4 = mb_w * mb_h * 16;
    let planes_ok = !alloc_planes || (dpb.pool_y.len == dpb.num_slots * y_sz
        && dpb.pool_u.len == dpb.num_slots * c_sz && dpb.pool_v.len == dpb.num_slots * c_sz);
    if dpb.mb_w == mb_w && dpb.mb_h == mb_h && dpb.num_slots >= req_slots &&
        dpb.num_slots <= H264_MAX_DPB_SLOTS && planes_ok && dpb.col_mvs.len == dpb.num_slots * n4 {
        return true;
    }

    h264_dpb_reset(dpb);
    dpb.mb_w = mb_w;
    dpb.mb_h = mb_h;
    dpb.y_stride = y_str;
    dpb.c_stride = c_str;
    dpb.y_plane_bytes = y_sz;
    dpb.c_plane_bytes = c_sz;
    dpb.num_slots = req_slots;

    if alloc_planes {
        codec_reset_buf(dpb.pool_y, req_slots * y_sz, 128);
        codec_reset_buf(dpb.pool_u, req_slots * c_sz, 128);
        codec_reset_buf(dpb.pool_v, req_slots * c_sz, 128);
    }
    codec_reset_buf(dpb.col_mvs, req_slots * n4, H264ColMv {});
    return true;
}

fn h264_dpb_configure(dpb: H264Dpb&, mb_w: i64, mb_h: i64, max_refs: i32) -> bool {
    return h264_dpb_configure_ex(dpb, mb_w, mb_h, max_refs, true);
}

checkfree inline fn h264_dpb_slot_slice(pool: const u8[:], slot: i32, num_slots: i64, plane_bytes: i64) -> const u8[:] {
    let s: i64 = slot;
    guard s >= 0 && s < num_slots && plane_bytes >= 0 else { return pool[0..0]; }
    let off = s * plane_bytes;
    let end = off + plane_bytes;
    guard off >= 0 && off <= end && end <= pool.len else { return pool[0..0]; }
    return pool[off..end];
}

checkfree inline fn h264_dpb_slot_y(dpb: const H264Dpb&, slot: i32) -> const u8[:] {
    return h264_dpb_slot_slice(dpb.pool_y[..], slot, dpb.num_slots, dpb.y_plane_bytes);
}

checkfree inline fn h264_dpb_slot_u(dpb: const H264Dpb&, slot: i32) -> const u8[:] {
    return h264_dpb_slot_slice(dpb.pool_u[..], slot, dpb.num_slots, dpb.c_plane_bytes);
}

checkfree inline fn h264_dpb_slot_v(dpb: const H264Dpb&, slot: i32) -> const u8[:] {
    return h264_dpb_slot_slice(dpb.pool_v[..], slot, dpb.num_slots, dpb.c_plane_bytes);
}

checkfree inline fn h264_dpb_slot_y_view(dpb: const H264DpbView&, slot: i32) -> const u8[:] {
    return h264_dpb_slot_slice(dpb.pool_y[..], slot, dpb.num_slots, dpb.y_plane_bytes);
}

checkfree inline fn h264_dpb_slot_u_view(dpb: const H264DpbView&, slot: i32) -> const u8[:] {
    return h264_dpb_slot_slice(dpb.pool_u[..], slot, dpb.num_slots, dpb.c_plane_bytes);
}

checkfree inline fn h264_dpb_slot_v_view(dpb: const H264DpbView&, slot: i32) -> const u8[:] {
    return h264_dpb_slot_slice(dpb.pool_v[..], slot, dpb.num_slots, dpb.c_plane_bytes);
}

checkfree inline fn h264_dpb_copy_plane(pool: u8[:], slot: i64, plane_bytes: i64, src: const u8[:]) {
    guard slot >= 0 && plane_bytes > 0 && plane_bytes <= src.len else { return; }
    let off = slot * plane_bytes;
    let end = off + plane_bytes;
    guard off >= 0 && off <= end && end <= pool.len else { return; }
    let dst = pool[off..end];
    let s = src[0..plane_bytes];
    guard dst.len == s.len else { return; }
    dst.move_from(s);
}

fn h264_dpb_copy_planes(dpb: H264Dpb&, slot: i32, y: const u8[:], u: const u8[:], v: const u8[:]) {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots else { return; }
    h264_dpb_copy_plane(dpb.pool_y[..], s, dpb.y_plane_bytes, y);
    h264_dpb_copy_plane(dpb.pool_u[..], s, dpb.c_plane_bytes, u);
    h264_dpb_copy_plane(dpb.pool_v[..], s, dpb.c_plane_bytes, v);
}

fn h264_calc_poc_type0(dpb: H264Dpb&, sps: const H264Sps&, sh: const H264SliceHdr&) -> i32 {
    if sh.is_idr {
        dpb.prev_poc_msb = 0;
        dpb.prev_poc_lsb = 0;
    }
    let max_lsb: i32 = 1 << sps.log2_max_poc_lsb;
    var poc_msb = dpb.prev_poc_msb;
    if sh.poc_lsb < dpb.prev_poc_lsb && (dpb.prev_poc_lsb - sh.poc_lsb) >= (max_lsb >> 1) {
        poc_msb = dpb.prev_poc_msb + max_lsb;
    } else if sh.poc_lsb > dpb.prev_poc_lsb && (sh.poc_lsb - dpb.prev_poc_lsb) > (max_lsb >> 1) {
        poc_msb = dpb.prev_poc_msb - max_lsb;
    }
    let poc = poc_msb + sh.poc_lsb;
    if sh.nal_ref_idc != 0 {
        dpb.prev_poc_msb = poc_msb;
        dpb.prev_poc_lsb = sh.poc_lsb;
    }
    return poc;
}

fn h264_poc1_expected(sps: const H264Sps&, abs_fn: i32) -> i32 {
    if abs_fn <= 0 || sps.poc_cycle_len <= 0 { return 0; }
    let cycle_idx = (abs_fn - 1) / sps.poc_cycle_len;
    let in_cycle = (abs_fn - 1) % sps.poc_cycle_len;
    let raw_clen: i64 = sps.poc_cycle_len;
    let clen = clamp(raw_clen, 0, 64);
    let raw_in: i64 = in_cycle;
    let in_cnt = clamp(raw_in + 1, 0, 64);
    guard clen >= 0 && clen <= 64 && in_cnt >= 0 && in_cnt <= 64 else { return 0; }

    var exp_poc: i32 = 0;
    if cycle_idx != 0 {
        var cycle_sum: i32 = 0;
        for k in clen { cycle_sum += sps.offset_for_ref_frame[k]; }
        exp_poc = cycle_idx * cycle_sum;
    }
    for k in in_cnt { exp_poc += sps.offset_for_ref_frame[k]; }
    return exp_poc;
}

fn h264_calc_poc_type1(dpb: H264Dpb&, sps: const H264Sps&, sh: const H264SliceHdr&) -> i32 {
    let max_fn: i32 = 1 << sps.log2_max_frame_num;
    var fn_off: i32 = 0;
    if !sh.is_idr {
        fn_off = if sh.frame_num < dpb.prev_frame_num { dpb.prev_fn_off + max_fn } else { dpb.prev_fn_off };
    }
    var abs_fn: i32 = if sps.poc_cycle_len > 0 { fn_off + sh.frame_num } else { 0 };
    if sh.nal_ref_idc == 0 && abs_fn > 0 { abs_fn -= 1; }

    var exp_poc = h264_poc1_expected(sps, abs_fn);
    if sh.nal_ref_idc == 0 { exp_poc += sps.offset_non_ref; }
    dpb.prev_fn_off = fn_off;
    dpb.prev_frame_num = sh.frame_num;
    return exp_poc + sh.delta_poc[0];
}

// Derives TopFieldOrderCnt (frame POC) and updates POC tracking state (Section 8.2.1).
fn h264_calc_poc(dpb: H264Dpb&, sps: const H264Sps&, sh: const H264SliceHdr&) -> i32 {
    if sps.pic_order_cnt_type == 0 { return h264_calc_poc_type0(dpb, sps, sh); }
    if sps.pic_order_cnt_type == 1 { return h264_calc_poc_type1(dpb, sps, sh); }
    let max_fn: i32 = 1 << sps.log2_max_frame_num;
    var fn_off: i32 = 0;
    if !sh.is_idr {
        fn_off = if sh.frame_num < dpb.prev_frame_num { dpb.prev_fn_off + max_fn } else { dpb.prev_fn_off };
    }
    dpb.prev_fn_off = fn_off;
    dpb.prev_frame_num = sh.frame_num;
    if sh.is_idr { return 0; }
    let raw = 2 * (fn_off + sh.frame_num);
    return if sh.nal_ref_idc == 0 { raw - 1 } else { raw };
}

fn h264_dpb_update_pic_nums(dpb: H264Dpb&, cur_fn: i32, log2_max_fn: i32) {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return; }
    let max_fn: i32 = 1 << log2_max_fn;
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.is_ref {
            let fn_v = sl.frame_num;
            let wrap = if fn_v > cur_fn { fn_v - max_fn } else { fn_v };
            sl.frame_num_wrap = wrap;
            sl.pic_num = if sl.is_long { sl.lt_idx } else { wrap };
        }
    }
}

fn h264_dpb_slot_key_gt(a: const H264DpbSlot&, b: const H264DpbSlot&, mode: i32) -> bool {
    if mode == H264_SORT_PICNUM_DESC { return b.pic_num > a.pic_num; }
    if mode == H264_SORT_LT_ASC { return b.lt_idx < a.lt_idx; }
    if mode == H264_SORT_POC_DESC { return b.poc > a.poc; }
    return b.poc < a.poc;
}

fn h264_dpb_maybe_swap_slot(dpb: const H264Dpb&, list: i32[:], i: i64, j: i64, mode: i32) {
    guard i >= 0 && i < list.len && j >= 0 && j < list.len else { return; }
    let si: i64 = list[i];
    let sj: i64 = list[j];
    guard si >= 0 && si < 17 && sj >= 0 && sj < 17 else { return; }
    if h264_dpb_slot_key_gt(dpb.slots[si], dpb.slots[sj], mode) {
        list[i] = sj as! i32;
        list[j] = si as! i32;
    }
}

fn h264_dpb_sort_slots(dpb: const H264Dpb&, list: i32[:], start: i64, end: i64, mode: i32) {
    guard start >= 0 && start <= end && end <= list.len else { return; }
    if end - start <= 1 { return; }
    for i in start..end {
        for j in (i + 1)..end { h264_dpb_maybe_swap_slot(dpb, list, i, j, mode); }
    }
}

fn h264_dpb_sort_desc_picnum(dpb: const H264Dpb&, list: i32[:], count: i64) {
    h264_dpb_sort_slots(dpb, list, 0, count, H264_SORT_PICNUM_DESC);
}

fn h264_dpb_sort_asc_lt(dpb: const H264Dpb&, list: i32[:], start: i64, count: i64) {
    h264_dpb_sort_slots(dpb, list, start, count, H264_SORT_LT_ASC);
}

fn h264_dpb_find_ref(dpb: const H264Dpb&, is_long: bool, match_val: i32) -> i32 {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return -1; }
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.is_ref && sl.is_long == is_long {
            let key = if is_long { sl.lt_idx } else { sl.pic_num };
            if key == match_val { return i as! i32; }
        }
    }
    return -1;
}

fn h264_dpb_dedup_tail(list: i32[:], start: i64, end: i64, slot: i32) {
    guard start >= 0 && start <= 17 && end <= 17 && end <= list.len && 17 <= list.len else { return; }
    if start >= end {
        if start < 17 { fill(list[start..17], -1); }
        return;
    }
    var write_i = start;
    for read_i in start..end {
        let v = list[read_i];
        if v != slot && write_i >= 0 && write_i < list.len {
            list[write_i] = v;
            write_i += 1;
        }
    }
    let tail_lo = clamp(write_i, 0, 17);
    guard tail_lo >= 0 && tail_lo <= 17 && 17 <= list.len else { return; }
    if tail_lo < 17 { fill(list[tail_lo..17], -1); }
}

fn h264_dpb_insert_list(list: i32[:], ref_idx: i64, slot: i32, active_len: i64) {
    guard slot >= 0 && ref_idx >= 0 && ref_idx < 17 && active_len >= 0 && active_len <= 16 && list.len >= 17 else {
        return;
    }
    let next_i = ref_idx + 1;
    let end_i = active_len + 1;
    guard next_i >= 1 && next_i <= 17 && end_i >= 1 && end_i <= 17 && end_i <= list.len else { return; }
    if active_len > ref_idx && active_len <= list.len && next_i < end_i {
        list[next_i..end_i].move_from(list[ref_idx..active_len]);
    }
    list[ref_idx] = slot;
    h264_dpb_dedup_tail(list, next_i, end_i, slot);
}

fn h264_dpb_list_mod_step(
    dpb:     H264Dpb&,
    list:    i32[:],
    op:      H264RefListModOp,
    cur_fn:  i32,
    max_fn:  i32,
    pred_pn: i32&,
    ref_pos: i64&,
    cur_len: i64,
) {
    var slot: i32 = -1;
    if op.idc == 0 || op.idc == 1 {
        let v = (op.val as! i32) + 1;
        var nw = if op.idc == 0 { pred_pn - v } else { pred_pn + v };
        if nw < 0 { nw += max_fn; }
        if nw >= max_fn { nw -= max_fn; }
        let pic_num = if nw > cur_fn { nw - max_fn } else { nw };
        pred_pn = nw;
        slot = h264_dpb_find_ref(dpb, false, pic_num);
    } else if op.idc == 2 {
        slot = h264_dpb_find_ref(dpb, true, op.val as! i32);
    }
    if slot >= 0 && ref_pos < 16 {
        h264_dpb_insert_list(list, ref_pos, slot, cur_len);
        ref_pos += 1;
    }
}

fn h264_dpb_apply_list_mods(
    dpb:         H264Dpb&,
    list:        i32[:],
    mods:        const H264RefListModOp[:],
    mod_cnt:     i64,
    active_len:  i64,
    frame_num:   i32,
    log2_max_fn: i32,
    init_cnt:    i64,
) {
    let lim = min(mod_cnt, min(16, mods.len));
    guard lim > 0 && lim <= mods.len else { return; }
    let max_fn: i32 = 1 << log2_max_fn;
    var pred_pn: i32 = frame_num;
    var ref_pos: i64 = 0;
    let cur_len = if init_cnt < active_len { active_len } else { init_cnt };

    for i in lim {
        h264_dpb_list_mod_step(dpb, list, mods[i], frame_num, max_fn, pred_pn, ref_pos, cur_len);
    }
}

fn h264_dpb_append_lt_refs(dpb: const H264Dpb&, list: i32[:], start: i64) -> i64 {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 && start >= 0 && start <= list.len else { return start; }
    var tot = start;
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.is_ref && sl.is_long && tot >= 0 && tot < list.len {
            list[tot] = i as! i32;
            tot += 1;
        }
    }
    h264_dpb_sort_asc_lt(dpb, list, start, tot);
    return tot;
}

fn h264_dpb_clear_list_tail(list: i32[:], len: i64, init_cnt: i64, mod_cnt: i64) {
    if mod_cnt <= 0 && len >= init_cnt { return; }
    guard len >= 0 && len < 17 && 17 <= list.len else { return; }
    fill(list[len..17], -1);
}

// Builds initial and modified RefPicList0 for a P slice (Section 8.2.4.2.1 & 8.2.4.3.1).
fn h264_dpb_build_l0(dpb: H264Dpb&, sps: const H264Sps&, sh: const H264SliceHdr&) {
    h264_dpb_update_pic_nums(dpb, sh.frame_num, sps.log2_max_frame_num);
    dpb.l0_list = [-1; 17];

    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return; }
    var st_cnt: i64 = 0;
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.is_ref && !sl.is_long && st_cnt >= 0 && st_cnt < 17 {
            dpb.l0_list[st_cnt] = i as! i32;
            st_cnt += 1;
        }
    }
    h264_dpb_sort_desc_picnum(dpb, dpb.l0_list[..], st_cnt);
    let tot_cnt = h264_dpb_append_lt_refs(dpb, dpb.l0_list[..], st_cnt);

    let act: i64 = sh.num_ref_l0_active;
    h264_dpb_apply_list_mods(
        dpb, dpb.l0_list[..], sh.l0_mods[..], sh.l0_mod_cnt, act,
        sh.frame_num, sps.log2_max_frame_num, tot_cnt,
    );
    let len0 = if act > 0 && act <= 16 { act } else { clamp(tot_cnt, 0, 17) };
    dpb.l0_len = len0;
    h264_dpb_clear_list_tail(dpb.l0_list[..], len0, tot_cnt, sh.l0_mod_cnt);
}

fn h264_dpb_sort_poc(dpb: const H264Dpb&, list: i32[:], start: i64, end: i64, desc: bool) {
    let mode = if desc { H264_SORT_POC_DESC } else { H264_SORT_POC_ASC };
    h264_dpb_sort_slots(dpb, list, start, end, mode);
}

fn h264_dpb_collect_poc_group(
    dpb:     const H264Dpb&,
    list:    i32[:],
    start:   i64,
    cur_poc: i32,
    want_gt: bool,
) -> i64 {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 && start >= 0 && start <= list.len else { return start; }
    var pos = start;
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.is_ref && !sl.is_long {
            let match_poc = if want_gt { sl.poc > cur_poc } else { sl.poc < cur_poc };
            if match_poc && pos >= 0 && pos < list.len {
                list[pos] = i as! i32;
                pos += 1;
            }
        }
    }
    h264_dpb_sort_poc(dpb, list, start, pos, !want_gt);
    return pos;
}

fn h264_dpb_build_b_init_list(dpb: const H264Dpb&, list: i32[:], cur_poc: i32, l1: bool) -> i64 {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 && list.len >= 17 else { return 0; }
    fill(list[0..17], -1);
    let first_end = h264_dpb_collect_poc_group(dpb, list, 0, cur_poc, l1);
    var st_end = h264_dpb_collect_poc_group(dpb, list, first_end, cur_poc, !l1);
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.is_ref && !sl.is_long && sl.poc == cur_poc && st_end >= 0 && st_end < list.len {
            list[st_end] = i as! i32;
            st_end += 1;
        }
    }
    return h264_dpb_append_lt_refs(dpb, list, st_end);
}

fn h264_dpb_swap_l1_if_identical(dpb: H264Dpb&, cnt: i64) {
    if cnt <= 1 || cnt > 17 { return; }
    for i in cnt {
        if dpb.l0_list[i] != dpb.l1_list[i] { return; }
    }
    let tmp = dpb.l1_list[0];
    dpb.l1_list[0] = dpb.l1_list[1];
    dpb.l1_list[1] = tmp;
}

// Builds initial and modified RefPicList0 and RefPicList1 for a B slice (Section 8.2.4.2.3).
fn h264_dpb_build_b_lists(dpb: H264Dpb&, sps: const H264Sps&, sh: const H264SliceHdr&, cur_poc: i32) {
    h264_dpb_update_pic_nums(dpb, sh.frame_num, sps.log2_max_frame_num);
    let tot0 = h264_dpb_build_b_init_list(dpb, dpb.l0_list[..], cur_poc, false);
    let tot1 = h264_dpb_build_b_init_list(dpb, dpb.l1_list[..], cur_poc, true);
    if tot0 == tot1 { h264_dpb_swap_l1_if_identical(dpb, tot1); }

    let act0: i64 = sh.num_ref_l0_active;
    let act1: i64 = sh.num_ref_l1_active;
    h264_dpb_apply_list_mods(
        dpb, dpb.l0_list[..], sh.l0_mods[..], sh.l0_mod_cnt, act0,
        sh.frame_num, sps.log2_max_frame_num, tot0,
    );
    h264_dpb_apply_list_mods(
        dpb, dpb.l1_list[..], sh.l1_mods[..], sh.l1_mod_cnt, act1,
        sh.frame_num, sps.log2_max_frame_num, tot1,
    );
    let len0 = if act0 > 0 && act0 <= 16 { act0 } else { clamp(tot0, 0, 17) };
    let len1 = if act1 > 0 && act1 <= 16 { act1 } else { clamp(tot1, 0, 17) };
    dpb.l0_len = len0;
    dpb.l1_len = len1;
    h264_dpb_clear_list_tail(dpb.l0_list[..], len0, tot0, sh.l0_mod_cnt);
    h264_dpb_clear_list_tail(dpb.l1_list[..], len1, tot1, sh.l1_mod_cnt);
}

fn h264_dpb_clear_slot(dpb: H264Dpb&, s: i64) {
    if s >= 0 && s < 17 {
        let sl .= dpb.slots[s];
        sl.is_ref = false;
        if !sl.need_output && sl.mt_pin_cnt == 0 && sl.mt_pending_job < 0 { sl.used = false; }
    }
}

fn h264_dpb_mark_output_done(dpb: H264Dpb&, s: i64) {
    if s >= 0 && s < 17 {
        let sl .= dpb.slots[s];
        sl.need_output = false;
        if !sl.is_ref && sl.mt_pin_cnt == 0 && sl.mt_pending_job < 0 { sl.used = false; }
    }
}

fn h264_dpb_unmark(dpb: H264Dpb&, is_long: bool, val: i32) {
    let s = h264_dpb_find_ref(dpb, is_long, val);
    h264_dpb_clear_slot(dpb, s);
}

fn h264_dpb_evict_oldest_st(dpb: H264Dpb&) -> bool {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return false; }
    var best_slot: i64 = -1;
    var best_wrap: i32 = 0x7FFF_FFFF;
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.is_ref && !sl.is_long && sl.frame_num_wrap < best_wrap {
            best_wrap = sl.frame_num_wrap;
            best_slot = i;
        }
    }
    guard best_slot >= 0 && best_slot < 17 else { return false; }
    let bsl .= dpb.slots[best_slot];
    bsl.is_ref = false;
    if !bsl.need_output && bsl.mt_pin_cnt == 0 && bsl.mt_pending_job < 0 { bsl.used = false; }
    return true;
}

fn h264_dpb_unmark_lt_above(dpb: H264Dpb&, max_lt: i32) {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return; }
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.is_ref && sl.is_long && sl.lt_idx > max_lt {
            sl.is_ref = false;
            if !sl.need_output && sl.mt_pin_cnt == 0 && sl.mt_pending_job < 0 { sl.used = false; }
        }
    }
}

fn h264_dpb_mmco_reset_all(dpb: H264Dpb&) -> bool {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return false; }
    for i in n {
        let sl .= dpb.slots[i];
        sl.is_ref = false;
        if !sl.need_output && sl.mt_pin_cnt == 0 && sl.mt_pending_job < 0 { sl.used = false; }
    }
    dpb.max_lt_idx = -1;
    dpb.prev_poc_msb = 0;
    dpb.prev_poc_lsb = 0;
    dpb.prev_frame_num = 0;
    dpb.prev_fn_off = 0;
    return true;
}

fn h264_dpb_apply_mmco_op(
    dpb:       H264Dpb&,
    op:        H264MmcoOp,
    cur_fn:    i32,
    cur_is_lt: bool&,
    cur_lt:    i32&,
    mmco5:     bool&,
) {
    if op.op == 1 {
        h264_dpb_unmark(dpb, false, cur_fn - ((op.p0 as! i32) + 1));
        return;
    }
    if op.op == 2 {
        h264_dpb_unmark(dpb, true, op.p0 as! i32);
        return;
    }
    if op.op == 3 {
        let st_s = h264_dpb_find_ref(dpb, false, cur_fn - ((op.p0 as! i32) + 1));
        h264_dpb_unmark(dpb, true, op.p1 as! i32);
        let s: i64 = st_s;
        if s >= 0 && s < 17 {
            let sl .= dpb.slots[s];
            let lt = op.p1 as! i32;
            sl.is_long = true;
            sl.lt_idx = lt;
            sl.pic_num = lt;
        }
        return;
    }
    if op.op == 4 {
        dpb.max_lt_idx = (op.p0 as! i32) - 1;
        h264_dpb_unmark_lt_above(dpb, dpb.max_lt_idx);
        return;
    }
    if op.op == 5 {
        if h264_dpb_mmco_reset_all(dpb) { mmco5 = true; }
        return;
    }
    if op.op == 6 {
        h264_dpb_unmark(dpb, true, op.p0 as! i32);
        cur_is_lt = true;
        cur_lt = op.p0 as! i32;
    }
}

fn h264_dpb_count_refs(dpb: const H264Dpb&) -> i32 {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return 0; }
    var cnt: i32 = 0;
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.is_ref { cnt += 1; }
    }
    return cnt;
}

fn h264_dpb_alloc_free_slot(dpb: const H264Dpb&) -> i32 {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return -1; }
    for i in n {
        let sl .= dpb.slots[i];
        if !sl.used && sl.mt_pin_cnt == 0 && sl.mt_pending_job < 0 { return i as! i32; }
    }
    return -1;
}

fn h264_dpb_free_slot_count(dpb: const H264Dpb&) -> i32 {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return 0; }
    var cnt: i32 = 0;
    for i in n {
        let sl .= dpb.slots[i];
        if !sl.used && sl.mt_pin_cnt == 0 && sl.mt_pending_job < 0 { cnt += 1; }
    }
    return cnt;
}

fn h264_dpb_pack_col_mvs(dpb: const H264Dpb&, slot: i32, dst: i32[:]) {
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots && n4 >= 0 else { return; }
    let base = s * n4;
    let end = base + n4;
    let out_end = n4 * 4;
    guard base >= 0 && base <= end && end <= dpb.col_mvs.len && out_end <= dst.len else { return; }
    let mvs = dpb.col_mvs[base..end];
    let out = dst[0..out_end];
    guard mvs.len >= n4 && out.len >= out_end else { return; }
    for i in 0..n4 {
        let mv = mvs[i];
        let o = i * 4;
        if o < 0 || o + 4 > out.len { break; }
        let d4 = out[o..(o + 4)];
        guard d4.len >= 4 else { break; }
        d4[0] = ((mv.y as! i32) << 16) | ((mv.x as! i32) & 0xFFFF);
        d4[1] = mv.ref_poc;
        d4[2] = mv.ref_uid;
        d4[3] = mv.ref_idx;
    }
}

checkfree inline fn h264_dpb_decode_col_mv_4(src: const i32[:], o: i64) -> H264ColMv {
    guard o >= 0 && o + 4 <= src.len else { return H264ColMv {}; }
    let s4 = src[o..(o + 4)];
    guard s4.len >= 4 else { return H264ColMv {}; }
    let xy = s4[0];
    let ux = xy & 0xFFFF;
    let x: i16 = (if ux >= 32768 { ux - 65536 } else { ux }) as! i16;
    return H264ColMv {
        x:       x,
        y:       (xy >> 16) as! i16,
        ref_poc: s4[1],
        ref_uid: s4[2],
        ref_idx: s4[3] as! i8,
    };
}

checkfree fn h264_dpb_unpack_col_mvs(dpb: H264Dpb&, slot: i32, src: const i32[:]) {
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots && n4 >= 0 else { return; }
    let base = s * n4;
    let end = base + n4;
    let inp_end = n4 * 4;
    guard base >= 0 && base <= end && end <= dpb.col_mvs.len && inp_end >= 0 && inp_end <= src.len else { return; }
    let mvs = dpb.col_mvs[base..end];
    let inp = src[0..inp_end];
    guard mvs.len >= n4 && inp.len >= inp_end else { return; }
    for i in 0..n4 { mvs[i] = h264_dpb_decode_col_mv_4(inp, i * 4); }
}

checkfree inline fn h264_dpb_fill_col_mb_uniform(
    dst_i32: i32[:],
    base:    i64,
    s4:      i64,
    xy:      i32,
    rpoc:    i32,
    ruid:    i32,
    ridx:    i32,
) -> bool {
    for r in 4 {
        let off = (base + r * s4) * 4;
        let e = off + 16;
        guard off >= 0 && off <= e && e <= dst_i32.len else { return false; }
        let dr = dst_i32[off..e];
        guard dr.len >= 16 else { return false; }
        for c in 4 {
            let o = c * 4;
            dr[o] = xy;
            dr[o + 1] = rpoc;
            dr[o + 2] = ruid;
            dr[o + 3] = ridx;
        }
    }
    return true;
}

checkfree inline fn h264_dpb_pack_col_entry(
    dr:        i32[:],
    o:         i64,
    m0:        H264Mv,
    m1:        H264Mv,
    has_m1:    bool,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    l_uid:     i32&,
    l_poc:     i32&,
) {
    let e = o + 4;
    guard o >= 0 && o <= e && e <= dr.len else { return; }
    let d = dr[o..e];
    guard d.len >= 4 else { return; }
    let mv = if m0.ref_idx >= 0 { m0 } else if has_m1 && m1.ref_idx >= 0 { m1 } else { H264Mv { ref_idx: -1 } };
    if mv.ref_idx < 0 {
        d[0] = 0;
        d[1] = 0;
        d[2] = -1;
        d[3] = -1;
        return;
    }
    if mv.ref_id != l_uid {
        l_uid = mv.ref_id;
        l_poc = h264_dpb_find_snap_poc(snap_uids, snap_pocs, sc, l_uid);
    }
    d[0] = ((mv.y as! i32) << 16) | ((mv.x as! i32) & 0xFFFF);
    d[1] = l_poc;
    d[2] = l_uid;
    d[3] = mv.ref_idx;
}

checkfree inline fn h264_dpb_pack_col_row4(
    dr:        i32[:],
    m0r:       const H264Mv[:],
    m1r:       const H264Mv[:],
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    has_m1:    bool,
    l_uid:     i32&,
    l_poc:     i32&,
) {
    guard dr.len >= 16 && m0r.len >= 4 && m1r.len >= 4 else { return; }
    for c in 4 {
        h264_dpb_pack_col_entry(dr, c * 4, m0r[c], m1r[c], has_m1, snap_uids, snap_pocs, sc, l_uid, l_poc);
    }
}

checkfree inline fn h264_dpb_pack_col_mb_uniform(
    dst_i32:   i32[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    base:      i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    guard base >= 0 && base < mv_l0.len else { return false; }
    let m0 = mv_l0[base];
    let m1 = if have_l1 && base < mv_l1.len { mv_l1[base] } else { H264Mv { ref_idx: -1 } };
    let mv = if m0.ref_idx >= 0 { m0 } else if have_l1 && m1.ref_idx >= 0 { m1 } else { H264Mv { ref_idx: -1 } };
    if mv.ref_idx < 0 {
        return h264_dpb_fill_col_mb_uniform(dst_i32, base, s4, 0, 0, -1, -1);
    }
    if mv.ref_id != l_uid {
        l_uid = mv.ref_id;
        l_poc = h264_dpb_find_snap_poc(snap_uids, snap_pocs, sc, l_uid);
    }
    let xy = ((mv.y as! i32) << 16) | ((mv.x as! i32) & 0xFFFF);
    return h264_dpb_fill_col_mb_uniform(dst_i32, base, s4, xy, l_poc, l_uid, mv.ref_idx);
}

checkfree inline fn h264_dpb_pack_col_mb_grid(
    dst_i32:   i32[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    base:      i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    for r in 4 {
        let mo = base + r * s4;
        let me = mo + 4;
        let off = mo * 4;
        let e = off + 16;
        guard mo >= 0 && mo <= me && me <= mv_l0.len && off >= 0 && off <= e && e <= dst_i32.len else { return false; }
        let dr = dst_i32[off..e];
        let m0r = mv_l0[mo..me];
        if have_l1 && me <= mv_l1.len {
            h264_dpb_pack_col_row4(dr, m0r, mv_l1[mo..me], snap_uids, snap_pocs, sc, true, l_uid, l_poc);
        } else {
            h264_dpb_pack_col_row4(dr, m0r, m0r, snap_uids, snap_pocs, sc, false, l_uid, l_poc);
        }
    }
    return true;
}

checkfree inline fn h264_dpb_pack_col_mb(
    dst_i32:   i32[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    info:      const H264MbDeblockInfo&,
    base:      i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    if !have_l1 && info.is_intra { return h264_dpb_fill_col_mb_uniform(dst_i32, base, s4, 0, 0, -1, -1); }
    if info.mv_uniform {
        return h264_dpb_pack_col_mb_uniform(dst_i32, mv_l0, mv_l1, base, s4, snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc);
    }
    return h264_dpb_pack_col_mb_grid(dst_i32, mv_l0, mv_l1, base, s4, snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc);
}

checkfree inline fn h264_dpb_clamp_i64(v: i64, lo: i64, hi: i64) -> i64 {
    return if v < lo { lo } else if v > hi { hi } else { v };
}

checkfree inline fn h264_dpb_fill_col_mb_corners(
    dst_i32: i32[:],
    base:    i64,
    s4:      i64,
    xy:      i32,
    rpoc:    i32,
    ruid:    i32,
    ridx:    i32,
) -> bool {
    let o0 = base * 4;
    let o3 = (base + 3 * s4) * 4;
    let e0 = o0 + 16;
    let e3 = o3 + 16;
    guard o0 >= 0 && o0 <= e0 && e0 <= dst_i32.len && o3 >= 0 && o3 <= e3 && e3 <= dst_i32.len else {
        return false;
    }
    let d0 = dst_i32[o0..e0];
    let d3 = dst_i32[o3..e3];
    guard d0.len >= 16 && d3.len >= 16 else { return false; }
    d0[0] = xy;
    d0[1] = rpoc;
    d0[2] = ruid;
    d0[3] = ridx;
    d0[12] = xy;
    d0[13] = rpoc;
    d0[14] = ruid;
    d0[15] = ridx;
    d3[0] = xy;
    d3[1] = rpoc;
    d3[2] = ruid;
    d3[3] = ridx;
    d3[12] = xy;
    d3[13] = rpoc;
    d3[14] = ruid;
    d3[15] = ridx;
    return true;
}

checkfree inline fn h264_dpb_pack_col_mb_corners_uniform(
    dst_i32:   i32[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    base:      i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    guard base >= 0 && base < mv_l0.len else { return false; }
    let m0 = mv_l0[base];
    let m1 = if have_l1 && base < mv_l1.len { mv_l1[base] } else { H264Mv { ref_idx: -1 } };
    let mv = if m0.ref_idx >= 0 { m0 } else if have_l1 && m1.ref_idx >= 0 { m1 } else { H264Mv { ref_idx: -1 } };
    if mv.ref_idx < 0 { return h264_dpb_fill_col_mb_corners(dst_i32, base, s4, 0, 0, -1, -1); }
    if mv.ref_id != l_uid {
        l_uid = mv.ref_id;
        l_poc = h264_dpb_find_snap_poc(snap_uids, snap_pocs, sc, l_uid);
    }
    let xy = ((mv.y as! i32) << 16) | ((mv.x as! i32) & 0xFFFF);
    return h264_dpb_fill_col_mb_corners(dst_i32, base, s4, xy, l_poc, l_uid, mv.ref_idx);
}

checkfree inline fn h264_dpb_pack_col_mb_corners_grid(
    dst_i32:   i32[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    base:      i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    let m3 = base + 3 * s4;
    let e0 = base + 4;
    let e3 = m3 + 4;
    let o0 = base * 4;
    let o3 = m3 * 4;
    let de0 = o0 + 16;
    let de3 = o3 + 16;
    guard base >= 0 && base <= e0 && e0 <= mv_l0.len && m3 >= 0 && m3 <= e3 && e3 <= mv_l0.len
        && o0 >= 0 && o0 <= de0 && de0 <= dst_i32.len && o3 >= 0 && o3 <= de3 && de3 <= dst_i32.len else {
        return false;
    }
    let d0 = dst_i32[o0..de0];
    let d3 = dst_i32[o3..de3];
    let m0r0 = mv_l0[base..e0];
    let m0r3 = mv_l0[m3..e3];
    guard d0.len >= 16 && d3.len >= 16 && m0r0.len >= 4 && m0r3.len >= 4 else { return false; }
    if have_l1 && e0 <= mv_l1.len && e3 <= mv_l1.len {
        let m1r0 = mv_l1[base..e0];
        let m1r3 = mv_l1[m3..e3];
        guard m1r0.len >= 4 && m1r3.len >= 4 else { return false; }
        h264_dpb_pack_col_entry(d0, 0, m0r0[0], m1r0[0], true, snap_uids, snap_pocs, sc, l_uid, l_poc);
        h264_dpb_pack_col_entry(d0, 12, m0r0[3], m1r0[3], true, snap_uids, snap_pocs, sc, l_uid, l_poc);
        h264_dpb_pack_col_entry(d3, 0, m0r3[0], m1r3[0], true, snap_uids, snap_pocs, sc, l_uid, l_poc);
        h264_dpb_pack_col_entry(d3, 12, m0r3[3], m1r3[3], true, snap_uids, snap_pocs, sc, l_uid, l_poc);
        return true;
    }
    h264_dpb_pack_col_entry(d0, 0, m0r0[0], m0r0[0], false, snap_uids, snap_pocs, sc, l_uid, l_poc);
    h264_dpb_pack_col_entry(d0, 12, m0r0[3], m0r0[3], false, snap_uids, snap_pocs, sc, l_uid, l_poc);
    h264_dpb_pack_col_entry(d3, 0, m0r3[0], m0r3[0], false, snap_uids, snap_pocs, sc, l_uid, l_poc);
    h264_dpb_pack_col_entry(d3, 12, m0r3[3], m0r3[3], false, snap_uids, snap_pocs, sc, l_uid, l_poc);
    return true;
}

checkfree inline fn h264_dpb_pack_col_mb_corners(
    dst_i32:   i32[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    info:      const H264MbDeblockInfo&,
    base:      i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    if !have_l1 && info.is_intra { return h264_dpb_fill_col_mb_corners(dst_i32, base, s4, 0, 0, -1, -1); }
    if info.mv_uniform {
        return h264_dpb_pack_col_mb_corners_uniform(
            dst_i32, mv_l0, mv_l1, base, s4, snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc,
        );
    }
    return h264_dpb_pack_col_mb_corners_grid(
        dst_i32, mv_l0, mv_l1, base, s4, snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc,
    );
}

checkfree fn h264_dpb_pack_col_mvs_row(
    dst_i32:      i32[:],
    mv_l0:        const H264Mv[:],
    mv_l1:        const H264Mv[:],
    mb_info:      const H264MbDeblockInfo[:],
    mb_w:         i64,
    mb_y:         i64,
    snap_uids:    const i32[:],
    snap_pocs:    const i32[:],
    cnt:          i64,
    have_l1:      bool,
    corners_only: bool = false,
) {
    guard mb_w > 0 && mb_y >= 0 else { return; }
    let s4 = mb_w * 4;
    let mb_row = mb_y * mb_w;
    let mv_row_base = (mb_y * 4) * s4;
    let mv_row_end = mv_row_base + 4 * s4;
    let mb_row_end = mb_row + mb_w;
    guard mb_row >= 0 && mb_row <= mb_row_end && mb_row_end <= mb_info.len && mv_row_end <= mv_l0.len
        && mv_row_end * 4 <= dst_i32.len && (!have_l1 || mv_row_end <= mv_l1.len) else {
        return;
    }
    let info_row = mb_info[mb_row..mb_row_end];
    guard info_row.len >= mb_w else { return; }
    let sc = h264_dpb_clamp_i64(cnt, 0, min(snap_uids.len, snap_pocs.len));
    var l_uid: i32 = -1;
    var l_poc: i32 = 0;
    for mb_x in mb_w {
        let ok = if corners_only {
            h264_dpb_pack_col_mb_corners(
                dst_i32, mv_l0, mv_l1, info_row[mb_x], mv_row_base + mb_x * 4, s4,
                snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc,
            )
        } else {
            h264_dpb_pack_col_mb(
                dst_i32, mv_l0, mv_l1, info_row[mb_x], mv_row_base + mb_x * 4, s4,
                snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc,
            )
        };
        if !ok { return; }
    }
}

checkfree fn h264_dpb_unpack_col_mvs_rows_slice(
    col_mvs:   H264ColMv[:],
    num_slots: i64,
    mb_w:      i64,
    mb_h:      i64,
    slot:      i32,
    src:       const i32[:],
    mby_from:  i64,
    mby_to:    i64,
) {
    guard mb_w > 0 && mb_h > 0 && mby_from >= 0 && mby_to >= mby_from && mby_to <= mb_h else { return; }
    let n4 = mb_w * mb_h * 16;
    let row_n4 = mb_w * 16;
    let s: i64 = slot;
    guard s >= 0 && s < num_slots && n4 >= 0 else { return; }
    let base = s * n4;
    let i_from = mby_from * row_n4;
    let i_to = mby_to * row_n4;
    let count = i_to - i_from;
    let src_from = i_from * 4;
    let src_to = i_to * 4;
    let dst_from = base + i_from;
    let dst_to = base + i_to;
    guard dst_from >= 0 && dst_from <= dst_to && dst_to <= col_mvs.len
        && src_from >= 0 && src_from <= src_to && src_to <= src.len else {
        return;
    }
    let src_w = src[src_from..src_to];
    let dst_w = col_mvs[dst_from..dst_to];
    guard src_w.len >= count * 4 && dst_w.len >= count else { return; }
    for i in 0..count { dst_w[i] = h264_dpb_decode_col_mv_4(src_w, i * 4); }
}

fn h264_dpb_unpack_col_mvs_rows(dpb: H264Dpb&, slot: i32, src: const i32[:], mby_from: i64, mby_to: i64) {
    h264_dpb_unpack_col_mvs_rows_slice(dpb.col_mvs[..], dpb.num_slots, dpb.mb_w, dpb.mb_h, slot, src, mby_from, mby_to);
}

fn h264_dpb_unpack_col_mvs_rows_view(dpb: H264DpbView&, slot: i32, src: const i32[:], mby_from: i64, mby_to: i64) {
    h264_dpb_unpack_col_mvs_rows_slice(dpb.col_mvs, dpb.num_slots, dpb.mb_w, dpb.mb_h, slot, src, mby_from, mby_to);
}

fn h264_dpb_mark_non_idr(
    dpb:       H264Dpb&,
    sps:       const H264Sps&,
    sh:        const H264SliceHdr&,
    cur_is_lt: bool&,
    cur_lt:    i32&,
    store_poc: i32&,
    mmco5:     bool&,
) {
    mmco5 = false;
    h264_dpb_update_pic_nums(dpb, sh.frame_num, sps.log2_max_frame_num);
    if !sh.adaptive_marking {
        let max_refs = if sps.max_num_ref_frames > 0 { sps.max_num_ref_frames } else { 1 };
        var ref_cnt = h264_dpb_count_refs(dpb);
        while ref_cnt >= max_refs {
            if !h264_dpb_evict_oldest_st(dpb) { break; }
            ref_cnt -= 1;
        }
        return;
    }
    let mc = sh.mmco_cnt;
    guard mc >= 0 && mc <= sh.mmco_ops.len else { return; }
    for i in mc {
        h264_dpb_apply_mmco_op(dpb, sh.mmco_ops[i], sh.frame_num, cur_is_lt, cur_lt, mmco5);
    }
    if mmco5 {
        dpb.cur_epoch += 1;
        store_poc = 0;
    }
}

fn h264_dpb_snapshot_pocs(dpb: const H264Dpb&, snap_uids: i32[:], snap_pocs: i32[:]) {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 && snap_uids.len >= 17 && snap_pocs.len >= 17 else { return; }
    for i in n {
        let sl .= dpb.slots[i];
        snap_uids[i] = if sl.used { sl.uid } else { -1 };
        snap_pocs[i] = if sl.used { sl.poc } else { 0 };
    }
    if n < 17 {
        fill(snap_uids[n..17], -1);
        fill(snap_pocs[n..17], 0);
    }
}

checkfree inline fn h264_dpb_find_snap_poc(
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    cnt:       i64,
    uid:       i32,
) -> i32 {
    if uid < 0 { return 0; }
    guard cnt >= 0 && cnt <= snap_uids.len && cnt <= snap_pocs.len else { return 0; }
    for i in cnt {
        if snap_uids[i] == uid { return snap_pocs[i]; }
    }
    return 0;
}

checkfree inline fn h264_dpb_make_col_mv(
    mv:        H264Mv,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    last_uid:  i32&,
    last_poc:  i32&,
) -> H264ColMv {
    if mv.ref_id != last_uid {
        last_uid = mv.ref_id;
        last_poc = h264_dpb_find_snap_poc(snap_uids, snap_pocs, sc, last_uid);
    }
    return H264ColMv { x: mv.x, y: mv.y, ref_poc: last_poc, ref_uid: mv.ref_id, ref_idx: mv.ref_idx };
}

checkfree fn h264_dpb_save_col_mvs_both(
    dst:       H264ColMv[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    count:     i64,
    last_uid:  i32&,
    last_poc:  i32&,
) {
    guard count >= 0 && count <= dst.len && count <= mv_l0.len && count <= mv_l1.len else { return; }
    var l_uid = last_uid;
    var l_poc = last_poc;
    for i in count {
        let m0 = mv_l0[i];
        if m0.ref_idx >= 0 {
            if m0.ref_id != l_uid {
                l_uid = m0.ref_id;
                l_poc = h264_dpb_find_snap_poc(snap_uids, snap_pocs, sc, l_uid);
            }
            dst[i] = H264ColMv { x: m0.x, y: m0.y, ref_poc: l_poc, ref_uid: l_uid, ref_idx: m0.ref_idx };
            continue;
        }
        let m1 = mv_l1[i];
        if m1.ref_idx >= 0 {
            if m1.ref_id != l_uid {
                l_uid = m1.ref_id;
                l_poc = h264_dpb_find_snap_poc(snap_uids, snap_pocs, sc, l_uid);
            }
            dst[i] = H264ColMv { x: m1.x, y: m1.y, ref_poc: l_poc, ref_uid: l_uid, ref_idx: m1.ref_idx };
            continue;
        }
        dst[i] = H264ColMv {};
    }
    last_uid = l_uid;
    last_poc = l_poc;
}

checkfree fn h264_dpb_save_col_mvs_single(
    dst:       H264ColMv[:],
    mv_src:    const H264Mv[:],
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    start:     i64,
    end:       i64,
    last_uid:  i32&,
    last_poc:  i32&,
) {
    guard start >= 0 && start <= end && end <= dst.len && end <= mv_src.len else { return; }
    var l_uid = last_uid;
    var l_poc = last_poc;
    for i in start..end {
        let mv = mv_src[i];
        if mv.ref_idx >= 0 {
            if mv.ref_id != l_uid {
                l_uid = mv.ref_id;
                l_poc = h264_dpb_find_snap_poc(snap_uids, snap_pocs, sc, l_uid);
            }
            dst[i] = H264ColMv { x: mv.x, y: mv.y, ref_poc: l_poc, ref_uid: l_uid, ref_idx: mv.ref_idx };
        } else {
            dst[i] = H264ColMv {};
        }
    }
    last_uid = l_uid;
    last_poc = l_poc;
}

fn h264_dpb_save_col_mvs_range(
    dst:       H264ColMv[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    cnt:       i64,
    n4:        i64,
) {
    guard n4 >= 0 && n4 <= dst.len else { return; }
    let sc = h264_dpb_clamp_i64(cnt, 0, min(snap_uids.len, snap_pocs.len));
    let l0_lim = min(n4, mv_l0.len);
    let l1_lim = min(n4, mv_l1.len);
    let both_n = min(l0_lim, l1_lim);
    var last_uid: i32 = -1;
    var last_poc: i32 = 0;

    if both_n > 0 {
        h264_dpb_save_col_mvs_both(dst, mv_l0, mv_l1, snap_uids, snap_pocs, sc, both_n, last_uid, last_poc);
    }
    if l0_lim > both_n {
        h264_dpb_save_col_mvs_single(
            dst, mv_l0, snap_uids, snap_pocs, sc, both_n, l0_lim, last_uid, last_poc,
        );
    } else if l1_lim > both_n {
        h264_dpb_save_col_mvs_single(
            dst, mv_l1, snap_uids, snap_pocs, sc, both_n, l1_lim, last_uid, last_poc,
        );
    }
    let zero_start = max(l0_lim, l1_lim);
    if zero_start >= 0 && zero_start < n4 { fill(dst[zero_start..n4], H264ColMv {}); }
}

checkfree inline fn h264_dpb_write_col_mb(dst: H264ColMv[:], s4: i64, mb_x: i64, mb_y: i64, v: H264ColMv) {
    let base = (mb_y * 4) * s4 + mb_x * 4;
    guard base >= 0 && s4 >= 4 && base + 3 * s4 + 4 <= dst.len else { return; }
    for r in 4 {
        let off = base + r * s4;
        let end_off = off + 4;
        guard off >= 0 && off <= end_off && end_off <= dst.len else { return; }
        let row = dst[off..end_off];
        guard row.len >= 4 else { return; }
        row[0] = v;
        row[1] = v;
        row[2] = v;
        row[3] = v;
    }
}

checkfree inline fn h264_dpb_col_mv_from_pair(
    m0:        H264Mv,
    m1:        H264Mv,
    have_l1:   bool,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    l_uid:     i32&,
    l_poc:     i32&,
) -> H264ColMv {
    let mv = if m0.ref_idx >= 0 { m0 } else if have_l1 && m1.ref_idx >= 0 { m1 } else { H264Mv { ref_idx: -1 } };
    if mv.ref_idx < 0 { return H264ColMv {}; }
    if mv.ref_id != l_uid {
        l_uid = mv.ref_id;
        l_poc = h264_dpb_find_snap_poc(snap_uids, snap_pocs, sc, l_uid);
    }
    return H264ColMv { x: mv.x, y: mv.y, ref_poc: l_poc, ref_uid: l_uid, ref_idx: mv.ref_idx };
}

checkfree inline fn h264_dpb_save_col_mb_grid(
    dst:       H264ColMv[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    base:      i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    for r in 4 {
        let off = base + r * s4;
        let end_off = off + 4;
        guard off >= 0 && off <= end_off && end_off <= dst.len && end_off <= mv_l0.len else { return false; }
        let dst_r = dst[off..end_off];
        let m0_r = mv_l0[off..end_off];
        let m1_r = if have_l1 && end_off <= mv_l1.len { mv_l1[off..end_off] } else { m0_r };
        guard dst_r.len >= 4 && m0_r.len >= 4 && m1_r.len >= 4 else { return false; }
        for c in 4 {
            dst_r[c] = h264_dpb_col_mv_from_pair(m0_r[c], m1_r[c], have_l1, snap_uids, snap_pocs, sc, l_uid, l_poc);
        }
    }
    return true;
}

checkfree inline fn h264_dpb_save_col_mb(
    dst:       H264ColMv[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    info:      const H264MbDeblockInfo&,
    mb_x:      i64,
    mb_y:      i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    if !have_l1 && info.is_intra {
        h264_dpb_write_col_mb(dst, s4, mb_x, mb_y, H264ColMv {});
        return true;
    }
    let base = (mb_y * 4) * s4 + mb_x * 4;
    guard base >= 0 && base < mv_l0.len else { return false; }
    if info.mv_uniform {
        let m1 = if have_l1 && base < mv_l1.len { mv_l1[base] } else { H264Mv { ref_idx: -1 } };
        let cmv = h264_dpb_col_mv_from_pair(mv_l0[base], m1, have_l1, snap_uids, snap_pocs, sc, l_uid, l_poc);
        h264_dpb_write_col_mb(dst, s4, mb_x, mb_y, cmv);
        return true;
    }
    return h264_dpb_save_col_mb_grid(dst, mv_l0, mv_l1, base, s4, snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc);
}

checkfree inline fn h264_dpb_write_col_mb_corners(dst: H264ColMv[:], s4: i64, mb_x: i64, mb_y: i64, val: H264ColMv) {
    let o0 = (mb_y * 4) * s4 + mb_x * 4;
    let o3 = o0 + 3 * s4;
    let e0 = o0 + 4;
    let e3 = o3 + 4;
    guard o0 >= 0 && o0 <= e0 && e0 <= dst.len && o3 >= 0 && o3 <= e3 && e3 <= dst.len else { return; }
    let d0 = dst[o0..e0];
    let d3 = dst[o3..e3];
    guard d0.len >= 4 && d3.len >= 4 else { return; }
    d0[0] = val;
    d0[3] = val;
    d3[0] = val;
    d3[3] = val;
}

checkfree inline fn h264_dpb_save_col_mb_corners_grid(
    dst:       H264ColMv[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    o0:        i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    let o3 = o0 + 3 * s4;
    let e0 = o0 + 4;
    let e3 = o3 + 4;
    guard o0 >= 0 && o0 <= e0 && e0 <= dst.len && e0 <= mv_l0.len && o3 >= 0 && o3 <= e3 && e3 <= dst.len && e3 <= mv_l0.len else {
        return false;
    }
    let d0 = dst[o0..e0];
    let d3 = dst[o3..e3];
    let m0r0 = mv_l0[o0..e0];
    let m0r3 = mv_l0[o3..e3];
    guard d0.len >= 4 && d3.len >= 4 && m0r0.len >= 4 && m0r3.len >= 4 else { return false; }
    if have_l1 && e0 <= mv_l1.len && e3 <= mv_l1.len {
        let m1r0 = mv_l1[o0..e0];
        let m1r3 = mv_l1[o3..e3];
        guard m1r0.len >= 4 && m1r3.len >= 4 else { return false; }
        d0[0] = h264_dpb_col_mv_from_pair(m0r0[0], m1r0[0], true, snap_uids, snap_pocs, sc, l_uid, l_poc);
        d0[3] = h264_dpb_col_mv_from_pair(m0r0[3], m1r0[3], true, snap_uids, snap_pocs, sc, l_uid, l_poc);
        d3[0] = h264_dpb_col_mv_from_pair(m0r3[0], m1r3[0], true, snap_uids, snap_pocs, sc, l_uid, l_poc);
        d3[3] = h264_dpb_col_mv_from_pair(m0r3[3], m1r3[3], true, snap_uids, snap_pocs, sc, l_uid, l_poc);
        return true;
    }
    d0[0] = h264_dpb_col_mv_from_pair(m0r0[0], m0r0[0], false, snap_uids, snap_pocs, sc, l_uid, l_poc);
    d0[3] = h264_dpb_col_mv_from_pair(m0r0[3], m0r0[3], false, snap_uids, snap_pocs, sc, l_uid, l_poc);
    d3[0] = h264_dpb_col_mv_from_pair(m0r3[0], m0r3[0], false, snap_uids, snap_pocs, sc, l_uid, l_poc);
    d3[3] = h264_dpb_col_mv_from_pair(m0r3[3], m0r3[3], false, snap_uids, snap_pocs, sc, l_uid, l_poc);
    return true;
}

checkfree inline fn h264_dpb_save_col_mb_corners(
    dst:       H264ColMv[:],
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    info:      const H264MbDeblockInfo&,
    mb_x:      i64,
    mb_y:      i64,
    s4:        i64,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    sc:        i64,
    have_l1:   bool,
    l_uid:     i32&,
    l_poc:     i32&,
) -> bool {
    if !have_l1 && info.is_intra {
        h264_dpb_write_col_mb_corners(dst, s4, mb_x, mb_y, H264ColMv {});
        return true;
    }
    let o0 = (mb_y * 4) * s4 + mb_x * 4;
    guard o0 >= 0 && o0 < mv_l0.len else { return false; }
    if info.mv_uniform {
        let m1 = if have_l1 && o0 < mv_l1.len { mv_l1[o0] } else { H264Mv { ref_idx: -1 } };
        let cmv = h264_dpb_col_mv_from_pair(mv_l0[o0], m1, have_l1, snap_uids, snap_pocs, sc, l_uid, l_poc);
        h264_dpb_write_col_mb_corners(dst, s4, mb_x, mb_y, cmv);
        return true;
    }
    return h264_dpb_save_col_mb_corners_grid(dst, mv_l0, mv_l1, o0, s4, snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc);
}

checkfree inline fn h264_dpb_save_col_mvs_row(
    dst:          H264ColMv[:],
    mv_l0:        const H264Mv[:],
    mv_l1:        const H264Mv[:],
    mb_info:      const H264MbDeblockInfo[:],
    mb_w:         i64,
    mb_y:         i64,
    s4:           i64,
    snap_uids:    const i32[:],
    snap_pocs:    const i32[:],
    sc:           i64,
    have_l1:      bool,
    corners_only: bool,
    l_uid:        i32&,
    l_poc:        i32&,
) -> bool {
    let mb_row = mb_y * mb_w;
    let mb_row_end = mb_row + mb_w;
    guard mb_row >= 0 && mb_row <= mb_row_end && mb_row_end <= mb_info.len else { return false; }
    let info_row = mb_info[mb_row..mb_row_end];
    guard info_row.len >= mb_w else { return false; }
    for mb_x in mb_w {
        let ok = if corners_only {
            h264_dpb_save_col_mb_corners(
                dst, mv_l0, mv_l1, info_row[mb_x], mb_x, mb_y, s4,
                snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc,
            )
        } else {
            h264_dpb_save_col_mb(
                dst, mv_l0, mv_l1, info_row[mb_x], mb_x, mb_y, s4,
                snap_uids, snap_pocs, sc, have_l1, l_uid, l_poc,
            )
        };
        if !ok { return false; }
    }
    return true;
}

checkfree fn h264_dpb_save_col_mvs_mb_range(
    dst:          H264ColMv[:],
    mv_l0:        const H264Mv[:],
    mv_l1:        const H264Mv[:],
    mb_info:      const H264MbDeblockInfo[:],
    mb_w:         i64,
    mb_h:         i64,
    snap_uids:    const i32[:],
    snap_pocs:    const i32[:],
    cnt:          i64,
    have_l1:      bool,
    corners_only: bool = false,
) {
    let n_mb = mb_w * mb_h;
    let s4 = mb_w * 4;
    let n4 = n_mb * 16;
    guard mb_w > 0 && mb_h > 0 && n4 <= dst.len && n4 <= mv_l0.len
        && mb_info.len >= n_mb && (!have_l1 || n4 <= mv_l1.len) else {
        return;
    }
    let sc = h264_dpb_clamp_i64(cnt, 0, min(snap_uids.len, snap_pocs.len));
    var l_uid: i32 = -1;
    var l_poc: i32 = 0;
    for mb_y in mb_h {
        if !h264_dpb_save_col_mvs_row(
            dst, mv_l0, mv_l1, mb_info, mb_w, mb_y, s4, snap_uids, snap_pocs, sc, have_l1, corners_only, l_uid, l_poc,
        ) {
            return;
        }
    }
}

fn h264_dpb_save_col_mvs(
    dpb:       H264Dpb&,
    slot:      i32,
    mv_l0:     const H264Mv[:],
    mv_l1:     const H264Mv[:],
    have_l1:   bool,
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
) {
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots && n4 >= 0 else { return; }
    let base = s * n4;
    let end = base + n4;
    guard base >= 0 && base <= end && end <= dpb.col_mvs.len else { return; }
    let l1_view = if have_l1 { mv_l1 } else { mv_l1[0..0] };
    h264_dpb_save_col_mvs_range(
        dpb.col_mvs[base..end],
        mv_l0,
        l1_view,
        snap_uids,
        snap_pocs,
        dpb.num_slots,
        n4,
    );
}

checkfree inline fn h264_dpb_col_mv_at_slice(
    col_mvs:      const H264ColMv[:],
    num_slots:    i64,
    mb_w:         i64,
    mb_h:         i64,
    slot:         i32,
    gx:           i64,
    gy:           i64,
    corners_only: bool = false,
) -> H264ColMv {
    let s4 = mb_w * 4;
    let n4 = mb_w * mb_h * 16;
    let s: i64 = slot;
    guard s >= 0 && s < num_slots && gx >= 0 && gx < s4 && gy >= 0 && gy < mb_h * 4 else {
        return H264ColMv {};
    }
    let rx = if corners_only { (gx & -4) + (if (gx & 2) != 0 { 3 } else { 0 }) } else { gx };
    let ry = if corners_only { (gy & -4) + (if (gy & 2) != 0 { 3 } else { 0 }) } else { gy };
    let p = s * n4 + ry * s4 + rx;
    guard p >= 0 && p < col_mvs.len else {
        return H264ColMv {};
    }
    return col_mvs[p];
}

checkfree inline fn h264_dpb_col_mv_at(dpb: const H264Dpb&, slot: i32, gx: i64, gy: i64) -> H264ColMv {
    let s: i64 = slot;
    let co = s >= 0 && s < dpb.slots.len && dpb.slots[s].col_corners_only;
    return h264_dpb_col_mv_at_slice(dpb.col_mvs[..], dpb.num_slots, dpb.mb_w, dpb.mb_h, slot, gx, gy, co);
}

checkfree inline fn h264_dpb_col_mv_at_view(dpb: const H264DpbView&, slot: i32, gx: i64, gy: i64) -> H264ColMv {
    let s: i64 = slot;
    let co = s >= 0 && s < dpb.slots.len && dpb.slots[s].col_corners_only;
    return h264_dpb_col_mv_at_slice(dpb.col_mvs, dpb.num_slots, dpb.mb_w, dpb.mb_h, slot, gx, gy, co);
}

fn h264_dpb_write_slot(
    dpb:       H264Dpb&,
    dst_slot:  i32,
    sps:       const H264Sps&,
    sh:        const H264SliceHdr&,
    is_ref:    bool,
    need_out:  bool,
    cur_is_lt: bool,
    cur_lt:    i32,
    store_poc: i32,
    mmco5:     bool,
    y:         const u8[:],
    u:         const u8[:],
    v:         const u8[:],
) {
    let ds: i64 = dst_slot;
    guard ds >= 0 && ds < 17 else { return; }
    h264_dpb_copy_planes(dpb, dst_slot, y, u, v);
    let uid = dpb.next_uid;
    dpb.next_uid += 1;
    let store_fn = if sh.is_idr || mmco5 { 0 } else { sh.frame_num };
    let store_pn = if cur_is_lt { cur_lt } else { store_fn };
    dpb.slots[ds] = H264DpbSlot {
        used:            is_ref || need_out,
        is_ref:          is_ref,
        need_output:     need_out,
        is_long:         cur_is_lt,
        keyframe:        sh.is_idr,
        frame_num:       store_fn,
        frame_num_wrap:  store_fn,
        pic_num:         store_pn,
        lt_idx:          cur_lt,
        poc:             store_poc,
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
    };
}

fn h264_dpb_mark_idr(
    dpb:       H264Dpb&,
    sh:        const H264SliceHdr&,
    cur_is_lt: bool&,
) {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return; }
    dpb.cur_epoch += 1;
    for i in n {
        let sl .= dpb.slots[i];
        if sh.no_output_prior_pics && sl.mt_pending_job < 0 { sl.need_output = false; }
        sl.is_ref = false;
        if !sl.need_output && sl.mt_pin_cnt == 0 && sl.mt_pending_job < 0 { sl.used = false; }
    }
    cur_is_lt = sh.long_term_ref_flag;
    dpb.max_lt_idx = if cur_is_lt { 0 } else { -1 };
}

fn h264_dpb_slot_earlier(a: const H264DpbSlot&, b: const H264DpbSlot&) -> bool {
    if a.epoch != b.epoch { return a.epoch < b.epoch; }
    if a.poc != b.poc { return a.poc < b.poc; }
    return a.uid < b.uid;
}

fn h264_dpb_find_earliest_slot(dpb: const H264Dpb&, non_ref_only: bool) -> i32 {
    let n = dpb.num_slots;
    guard n >= 0 && n <= 17 else { return -1; }
    var best: i32 = -1;
    var best_sl = H264DpbSlot {};
    for i in n {
        let sl .= dpb.slots[i];
        if sl.used && sl.mt_pin_cnt == 0 && sl.mt_pending_job < 0 && (!non_ref_only || !sl.is_ref) {
            if best < 0 || h264_dpb_slot_earlier(sl, best_sl) {
                best = i as! i32;
                best_sl = sl;
            }
        }
    }
    return best;
}

fn h264_dpb_take_earliest_slot(dpb: H264Dpb&, non_ref_only: bool) -> i32 {
    let s = h264_dpb_find_earliest_slot(dpb, non_ref_only);
    let si: i64 = s;
    if si >= 0 && si < 17 { dpb.slots[si] = H264DpbSlot {}; }
    return s;
}

fn h264_dpb_reclaim_slot(dpb: H264Dpb&, is_ref: bool) -> i32 {
    let non_ref = h264_dpb_take_earliest_slot(dpb, true);
    if non_ref >= 0 { return non_ref; }
    if !is_ref { return -1; }
    if h264_dpb_evict_oldest_st(dpb) {
        let freed = h264_dpb_alloc_free_slot(dpb);
        if freed >= 0 { return freed; }
        let evicted = h264_dpb_take_earliest_slot(dpb, true);
        if evicted >= 0 { return evicted; }
    }
    return h264_dpb_take_earliest_slot(dpb, false);
}

fn h264_dpb_store_ref_col_mvs(
    dpb:          H264Dpb&,
    dst_slot:     i32,
    sh:           const H264SliceHdr&,
    mv_l0:        const H264Mv[:],
    mv_l1:        const H264Mv[:],
    have_l1:      bool,
    mb_info:      const H264MbDeblockInfo[:],
    snap_uids:    const i32[:],
    snap_pocs:    const i32[:],
    corners_only: bool = false,
) {
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    let s: i64 = dst_slot;
    let base = s * n4;
    let end = base + n4;
    let dst_ok = n4 >= 0 && s >= 0 && s < dpb.num_slots && base >= 0 && base <= end && end <= dpb.col_mvs.len;
    if dst_ok && !have_l1 && sh.slice_type == H264_SLICE_I {
        fill(dpb.col_mvs[base..end], H264ColMv {});
        if s < dpb.slots.len { dpb.slots[s].col_corners_only = false; }
        return;
    }
    if dst_ok && mb_info.len >= dpb.mb_w * dpb.mb_h && mv_l0.len >= n4 && (!have_l1 || mv_l1.len >= n4) {
        h264_dpb_save_col_mvs_mb_range(
            dpb.col_mvs[base..end], mv_l0, mv_l1, mb_info, dpb.mb_w, dpb.mb_h,
            snap_uids, snap_pocs, dpb.num_slots, have_l1, corners_only,
        );
        if s < dpb.slots.len { dpb.slots[s].col_corners_only = corners_only; }
        return;
    }
    if s >= 0 && s < dpb.slots.len { dpb.slots[s].col_corners_only = false; }
    h264_dpb_save_col_mvs(dpb, dst_slot, mv_l0, mv_l1, have_l1, snap_uids, snap_pocs);
}

fn h264_dpb_store_frame_mb(
    dpb:      H264Dpb&,
    sps:      const H264Sps&,
    sh:       const H264SliceHdr&,
    poc:      i32,
    need_out: bool,
    y:        const u8[:],
    u:        const u8[:],
    v:        const u8[:],
    mv_l0:    const H264Mv[:],
    mv_l1:    const H264Mv[:],
    have_l1:  bool,
    mb_info:  const H264MbDeblockInfo[:],
) -> i32 {
    let is_ref = sh.nal_ref_idc != 0;
    var cur_is_lt = false;
    var cur_lt: i32 = 0;
    var store_poc = poc;
    var mmco5 = false;

    var snap_uids: i32[17] = [-1; 17];
    var snap_pocs: i32[17] = [0; 17];
    if is_ref { h264_dpb_snapshot_pocs(dpb, snap_uids[..], snap_pocs[..]); }

    if sh.is_idr {
        h264_dpb_mark_idr(dpb, sh, cur_is_lt);
    } else if is_ref {
        h264_dpb_mark_non_idr(dpb, sps, sh, cur_is_lt, cur_lt, store_poc, mmco5);
    }

    let store_ref = is_ref && (sps.max_num_ref_frames > 0 || cur_is_lt);
    if !need_out && !store_ref { return -1; }
    var dst_slot = h264_dpb_alloc_free_slot(dpb);
    if dst_slot < 0 { dst_slot = h264_dpb_reclaim_slot(dpb, store_ref); }
    if dst_slot >= 0 {
        h264_dpb_write_slot(
            dpb, dst_slot, sps, sh, store_ref, need_out, cur_is_lt, cur_lt, store_poc, mmco5, y, u, v,
        );
        if store_ref {
            h264_dpb_store_ref_col_mvs(
                dpb, dst_slot, sh, mv_l0, mv_l1, have_l1, mb_info, snap_uids[..], snap_pocs[..],
                sps.direct_8x8_inf,
            );
        }
    }
    return dst_slot;
}

// Updates DPB reference markings and reserves a reference slot without copying planes or col_mvs.
// Output display ownership stays in the caller (e.g. `H264MtPool.out_q`).
fn h264_dpb_reserve_ref_slot(
    dpb:     H264Dpb&,
    sps:     const H264Sps&,
    sh:      const H264SliceHdr&,
    poc:     i32,
    uid_out: i32&,
    ep_out:  i64&,
    poc_out: i32&,
) -> i32 {
    let is_ref = sh.nal_ref_idc != 0;
    var cur_is_lt = false;
    var cur_lt: i32 = 0;
    var store_poc = poc;
    var mmco5 = false;

    if sh.is_idr {
        h264_dpb_mark_idr(dpb, sh, cur_is_lt);
    } else if is_ref {
        h264_dpb_mark_non_idr(dpb, sps, sh, cur_is_lt, cur_lt, store_poc, mmco5);
    }

    let uid = dpb.next_uid;
    dpb.next_uid += 1;
    uid_out = uid;
    ep_out = dpb.cur_epoch;
    poc_out = store_poc;

    let store_ref = is_ref && (sps.max_num_ref_frames > 0 || cur_is_lt);
    if !store_ref { return -1; }
    var dst_slot = h264_dpb_alloc_free_slot(dpb);
    if dst_slot < 0 { dst_slot = h264_dpb_reclaim_slot(dpb, true); }
    let ds: i64 = dst_slot;
    guard ds >= 0 && ds < 17 else { return -1; }
    let store_fn = if sh.is_idr || mmco5 { 0 } else { sh.frame_num };
    let store_pn = if cur_is_lt { cur_lt } else { store_fn };
    dpb.slots[ds] = H264DpbSlot {
        used:             true,
        is_ref:           true,
        need_output:      false,
        is_long:          cur_is_lt,
        keyframe:         sh.is_idr,
        frame_num:        store_fn,
        frame_num_wrap:   store_fn,
        pic_num:          store_pn,
        lt_idx:           cur_lt,
        poc:              store_poc,
        epoch:            dpb.cur_epoch,
        uid:              uid,
        crop_w:           sps.width,
        crop_h:           sps.height,
        crop_l:           sps.crop_left,
        crop_t:           sps.crop_top,
        matrix_coeffs:    sps.matrix_coeffs,
        color_primaries:  sps.color_primaries,
        transfer_chars:   sps.transfer_chars,
        full_range:       sps.full_range,
        col_corners_only: sps.direct_8x8_inf,
    };
    return dst_slot;
}

fn h264_dpb_store_frame(
    dpb:      H264Dpb&,
    sps:      const H264Sps&,
    sh:       const H264SliceHdr&,
    poc:      i32,
    need_out: bool,
    y:        const u8[:],
    u:        const u8[:],
    v:        const u8[:],
    mv_l0:    const H264Mv[:],
    mv_l1:    const H264Mv[:],
    have_l1:  bool,
) -> i32 {
    let is_ref = sh.nal_ref_idc != 0;
    var cur_is_lt = false;
    var cur_lt: i32 = 0;
    var store_poc = poc;
    var mmco5 = false;

    var snap_uids: i32[17] = [-1; 17];
    var snap_pocs: i32[17] = [0; 17];
    if is_ref { h264_dpb_snapshot_pocs(dpb, snap_uids[..], snap_pocs[..]); }

    if sh.is_idr {
        h264_dpb_mark_idr(dpb, sh, cur_is_lt);
    } else if is_ref {
        h264_dpb_mark_non_idr(dpb, sps, sh, cur_is_lt, cur_lt, store_poc, mmco5);
    }

    let store_ref = is_ref && (sps.max_num_ref_frames > 0 || cur_is_lt);
    if !need_out && !store_ref { return -1; }
    var dst_slot = h264_dpb_alloc_free_slot(dpb);
    if dst_slot < 0 { dst_slot = h264_dpb_reclaim_slot(dpb, store_ref); }
    if dst_slot >= 0 {
        h264_dpb_write_slot(
            dpb, dst_slot, sps, sh, store_ref, need_out, cur_is_lt, cur_lt, store_poc, mmco5, y, u, v,
        );
        if store_ref {
            h264_dpb_save_col_mvs(dpb, dst_slot, mv_l0, mv_l1, have_l1, snap_uids[..], snap_pocs[..]);
        }
    }
    return dst_slot;
}

fn h264_dpb_best_output_slot(dpb: const H264Dpb&, n: i64) -> i32, i32, bool {
    guard n >= 0 && n <= 17 else { return -1, 0, false; }
    var out_cnt: i32 = 0;
    var has_old_epoch = false;
    var best_slot: i32 = -1;
    var best_sl = H264DpbSlot {};
    for i in n {
        let sl .= dpb.slots[i];
        if !sl.used || !sl.need_output { continue; }
        out_cnt += 1;
        if sl.epoch < dpb.cur_epoch { has_old_epoch = true; }
        if best_slot < 0 || h264_dpb_slot_earlier(sl, best_sl) {
            best_slot = i as! i32;
            best_sl = sl;
        }
    }
    return best_slot, out_cnt, has_old_epoch;
}

fn h264_dpb_pick_output(dpb: const H264Dpb&, reorder_limit: i32, force_all: bool) -> i32 {
    let best_slot, out_cnt, has_old_epoch = h264_dpb_best_output_slot(dpb, dpb.num_slots);
    if best_slot < 0 { return -1; }
    if !force_all && !has_old_epoch && out_cnt <= reorder_limit { return -1; }
    return best_slot;
}

// Marks references and stores the current reference frame in the DPB (Section 8.2.5).
fn h264_dpb_store_ref(
    dpb: H264Dpb&,
    sps: const H264Sps&,
    sh:  const H264SliceHdr&,
    poc: i32,
    y:   const u8[:],
    u:   const u8[:],
    v:   const u8[:],
) {
    let empty_mvs: H264Mv[1] = [H264Mv {}];
    let _s = h264_dpb_store_frame(dpb, sps, sh, poc, false, y, u, v, empty_mvs[0..0], empty_mvs[0..0], false);
}
