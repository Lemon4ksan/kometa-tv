// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Decoded Picture Buffer (DPB), Picture Order Count (POC),
// Reference Picture List Construction/Modification, and MMCO Marking (Section 8.2).
namespace kometa_video;

const H264_MAX_DPB_SLOTS: i64 = 17;

struct H264ColMv {
    x:       i16 = 0,
    y:       i16 = 0,
    ref_poc: i32 = 0,
    ref_uid: i32 = -1,
    ref_idx: i8  = -1,
}

struct H264DpbSlot {
    used:           bool = false,
    is_ref:         bool = false,
    need_output:    bool = false,
    is_long:        bool = false,
    keyframe:       bool = false,
    frame_num:      i32  = 0,
    frame_num_wrap: i32  = 0,
    pic_num:        i32  = 0,
    lt_idx:         i32  = 0,
    poc:            i32  = 0,
    epoch:          i32  = 0,
    uid:            i32  = 0,
    crop_w:         i64  = 0,
    crop_h:         i64  = 0,
    crop_l:         i64  = 0,
    crop_t:         i64  = 0,
    matrix_coeffs:  i32  = 5,
    full_range:     bool = false,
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

fn h264_dpb_reset(dpb: H264Dpb&) {
    for i in 17 { dpb.slots[i] = H264DpbSlot {}; }
    for i in 17 {
        dpb.l0_list[i] = -1;
        dpb.l1_list[i] = -1;
    }
    dpb.l0_len = 0;
    dpb.l1_len = 0;
    dpb.prev_poc_msb = 0;
    dpb.prev_poc_lsb = 0;
    dpb.prev_frame_num = 0;
    dpb.prev_fn_off = 0;
    dpb.max_lt_idx = -1;
    dpb.cur_epoch = 0;
}

fn h264_dpb_configure(dpb: H264Dpb&, mb_w: i64, mb_h: i64, max_refs: i32) -> bool {
    guard mb_w > 0 && mb_h > 0 && mb_w <= 512 && mb_h <= 512 else { return false; }
    var req_slots: i64 = (max_refs as! i64) + 4;
    if req_slots < 4 { req_slots = 4; }
    if req_slots > H264_MAX_DPB_SLOTS { req_slots = H264_MAX_DPB_SLOTS; }

    let y_str = mb_w * 16;
    let c_str = mb_w * 8;
    let y_sz = y_str * mb_h * 16;
    let c_sz = c_str * mb_h * 8;
    if dpb.mb_w == mb_w && dpb.mb_h == mb_h && dpb.num_slots >= req_slots {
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

    dpb.pool_y.resize(0);
    dpb.pool_u.resize(0);
    dpb.pool_v.resize(0);
    dpb.col_mvs.resize(0);
    dpb.pool_y.resize(req_slots * y_sz, 128);
    dpb.pool_u.resize(req_slots * c_sz, 128);
    dpb.pool_v.resize(req_slots * c_sz, 128);
    dpb.col_mvs.resize(req_slots * mb_w * mb_h * 16, H264ColMv {});
    return true;
}

fn h264_dpb_slot_y(dpb: const H264Dpb&, slot: i32) -> const u8[:] {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots && (s + 1) * dpb.y_plane_bytes <= dpb.pool_y.len else {
        return dpb.pool_y[0..0];
    }
    let off = s * dpb.y_plane_bytes;
    return dpb.pool_y[off..(off + dpb.y_plane_bytes)];
}

fn h264_dpb_slot_u(dpb: const H264Dpb&, slot: i32) -> const u8[:] {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots && (s + 1) * dpb.c_plane_bytes <= dpb.pool_u.len else {
        return dpb.pool_u[0..0];
    }
    let off = s * dpb.c_plane_bytes;
    return dpb.pool_u[off..(off + dpb.c_plane_bytes)];
}

fn h264_dpb_slot_v(dpb: const H264Dpb&, slot: i32) -> const u8[:] {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots && (s + 1) * dpb.c_plane_bytes <= dpb.pool_v.len else {
        return dpb.pool_v[0..0];
    }
    let off = s * dpb.c_plane_bytes;
    return dpb.pool_v[off..(off + dpb.c_plane_bytes)];
}

fn h264_dpb_copy_bytes(dst: u8[:], src: const u8[:], n: i64) {
    guard n >= 0 && n <= dst.len && n <= src.len else { return; }
    for i in n { dst[i] = src[i]; }
}

fn h264_dpb_copy_planes(dpb: H264Dpb&, slot: i32, y: const u8[:], u: const u8[:], v: const u8[:]) {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots else { return; }
    let yn = dpb.y_plane_bytes;
    let cn = dpb.c_plane_bytes;
    guard yn >= 0 && cn >= 0 else { return; }
    guard y.len >= yn && u.len >= cn && v.len >= cn else { return; }
    let yo = s * yn;
    let co = s * cn;
    guard yo >= 0 && yo + yn <= dpb.pool_y.len else { return; }
    guard co >= 0 && co + cn <= dpb.pool_u.len && co + cn <= dpb.pool_v.len else { return; }
    h264_dpb_copy_bytes(dpb.pool_y[yo..(yo + yn)], y, yn);
    h264_dpb_copy_bytes(dpb.pool_u[co..(co + cn)], u, cn);
    h264_dpb_copy_bytes(dpb.pool_v[co..(co + cn)], v, cn);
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
    var cycle_sum: i32 = 0;
    for k in sps.poc_cycle_len {
        if k < 64 { cycle_sum += sps.offset_for_ref_frame[k]; }
    }
    var exp_poc = cycle_idx * cycle_sum;
    for k in (in_cycle + 1) {
        if k < 64 { exp_poc += sps.offset_for_ref_frame[k]; }
    }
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
    let max_fn: i32 = 1 << log2_max_fn;
    for i in dpb.num_slots {
        if dpb.slots[i].used && dpb.slots[i].is_ref {
            let fn_v = dpb.slots[i].frame_num;
            let wrap = if fn_v > cur_fn { fn_v - max_fn } else { fn_v };
            dpb.slots[i].frame_num_wrap = wrap;
            dpb.slots[i].pic_num = if dpb.slots[i].is_long { dpb.slots[i].lt_idx } else { wrap };
        }
    }
}

fn h264_dpb_sort_desc_picnum(dpb: H264Dpb&, list: i32[:], count: i64) {
    for i in count {
        for j in (i + 1)..count {
            let si: i64 = list[i];
            let sj: i64 = list[j];
            if si >= 0 && si < 17 && sj >= 0 && sj < 17 {
                if dpb.slots[sj].pic_num > dpb.slots[si].pic_num {
                    list[i] = sj as! i32;
                    list[j] = si as! i32;
                }
            }
        }
    }
}

fn h264_dpb_sort_asc_lt(dpb: H264Dpb&, list: i32[:], start: i64, count: i64) {
    for i in start..count {
        for j in (i + 1)..count {
            let si: i64 = list[i];
            let sj: i64 = list[j];
            if si >= 0 && si < 17 && sj >= 0 && sj < 17 {
                if dpb.slots[sj].lt_idx < dpb.slots[si].lt_idx {
                    list[i] = sj as! i32;
                    list[j] = si as! i32;
                }
            }
        }
    }
}

fn h264_dpb_find_ref(dpb: const H264Dpb&, is_long: bool, match_val: i32) -> i32 {
    for i in dpb.num_slots {
        let sl = dpb.slots[i];
        if sl.used && sl.is_ref && sl.is_long == is_long {
            if (is_long && sl.lt_idx == match_val) || (!is_long && sl.pic_num == match_val) {
                return i as! i32;
            }
        }
    }
    return -1;
}

fn h264_dpb_insert_list(list: i32[:], ref_idx: i64, slot: i32, active_len: i64) {
    guard slot >= 0 && ref_idx >= 0 && ref_idx < 17 && active_len <= 16 && list.len >= 17 else { return; }
    var k: i64 = active_len;
    while k > ref_idx {
        list[k] = list[k - 1];
        k -= 1;
    }
    list[ref_idx] = slot;

    var write_i = ref_idx + 1;
    for read_i in (ref_idx + 1)..(active_len + 1) {
        if list[read_i] != slot {
            list[write_i] = list[read_i];
            write_i += 1;
        }
    }
    while write_i < 17 {
        list[write_i] = -1;
        write_i += 1;
    }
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
    if mod_cnt <= 0 { return; }
    let max_fn: i32 = 1 << log2_max_fn;
    var pred_pn: i32 = frame_num;
    var ref_pos: i64 = 0;
    let cur_len = if init_cnt < active_len { active_len } else { init_cnt };

    for i in mod_cnt {
        if i >= 16 || i >= mods.len { return; }
        h264_dpb_list_mod_step(dpb, list, mods[i], frame_num, max_fn, pred_pn, ref_pos, cur_len);
    }
}

fn h264_dpb_append_lt_refs(dpb: const H264Dpb&, list: i32[:], start: i64) -> i64 {
    var tot = start;
    for i in dpb.num_slots {
        if dpb.slots[i].used && dpb.slots[i].is_ref && dpb.slots[i].is_long {
            list[tot] = i as! i32;
            tot += 1;
        }
    }
    h264_dpb_sort_asc_lt(dpb, list, start, tot);
    return tot;
}

// Builds initial and modified RefPicList0 for a P slice (Section 8.2.4.2.1 & 8.2.4.3.1).
fn h264_dpb_build_l0(dpb: H264Dpb&, sps: const H264Sps&, sh: const H264SliceHdr&) {
    h264_dpb_update_pic_nums(dpb, sh.frame_num, sps.log2_max_frame_num);
    for i in 17 { dpb.l0_list[i] = -1; }

    var st_cnt: i64 = 0;
    for i in dpb.num_slots {
        if dpb.slots[i].used && dpb.slots[i].is_ref && !dpb.slots[i].is_long {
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
    dpb.l0_len = if act > 0 && act <= 16 { act } else { tot_cnt };
    for k in dpb.l0_len..17 { dpb.l0_list[k] = -1; }
}

fn h264_dpb_sort_poc(dpb: const H264Dpb&, list: i32[:], start: i64, end: i64, desc: bool) {
    for i in start..end {
        var j = i + 1;
        while j < end {
            let si = list[i];
            let sj = list[j];
            let swap_needed = if desc { dpb.slots[sj].poc > dpb.slots[si].poc } else { dpb.slots[sj].poc < dpb.slots[si].poc };
            if swap_needed {
                list[i] = sj;
                list[j] = si;
            }
            j += 1;
        }
    }
}

fn h264_dpb_collect_poc_group(
    dpb:     const H264Dpb&,
    list:    i32[:],
    start:   i64,
    cur_poc: i32,
    want_gt: bool,
) -> i64 {
    var pos = start;
    for i in dpb.num_slots {
        let sl = dpb.slots[i];
        if sl.used && sl.is_ref && !sl.is_long {
            let match_poc = if want_gt { sl.poc > cur_poc } else { sl.poc < cur_poc };
            if match_poc {
                list[pos] = i as! i32;
                pos += 1;
            }
        }
    }
    h264_dpb_sort_poc(dpb, list, start, pos, !want_gt);
    return pos;
}

fn h264_dpb_build_b_init_list(dpb: const H264Dpb&, list: i32[:], cur_poc: i32, l1: bool) -> i64 {
    for i in 17 { list[i] = -1; }
    let first_end = h264_dpb_collect_poc_group(dpb, list, 0, cur_poc, l1);
    var st_end = h264_dpb_collect_poc_group(dpb, list, first_end, cur_poc, !l1);
    for i in dpb.num_slots {
        let sl = dpb.slots[i];
        if sl.used && sl.is_ref && !sl.is_long && sl.poc == cur_poc {
            list[st_end] = i as! i32;
            st_end += 1;
        }
    }
    return h264_dpb_append_lt_refs(dpb, list, st_end);
}

fn h264_dpb_swap_l1_if_identical(dpb: H264Dpb&, cnt: i64) {
    if cnt <= 1 { return; }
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
    dpb.l0_len = if act0 > 0 && act0 <= 16 { act0 } else { tot0 };
    dpb.l1_len = if act1 > 0 && act1 <= 16 { act1 } else { tot1 };
    for k in dpb.l0_len..17 { dpb.l0_list[k] = -1; }
    for k in dpb.l1_len..17 { dpb.l1_list[k] = -1; }
}

fn h264_dpb_clear_slot(dpb: H264Dpb&, s: i64) {
    if s >= 0 && s < 17 {
        dpb.slots[s].is_ref = false;
        if !dpb.slots[s].need_output { dpb.slots[s].used = false; }
    }
}

fn h264_dpb_mark_output_done(dpb: H264Dpb&, s: i64) {
    if s >= 0 && s < 17 {
        dpb.slots[s].need_output = false;
        if !dpb.slots[s].is_ref { dpb.slots[s].used = false; }
    }
}

fn h264_dpb_unmark(dpb: H264Dpb&, is_long: bool, val: i32) {
    let s = h264_dpb_find_ref(dpb, is_long, val);
    h264_dpb_clear_slot(dpb, s);
}

fn h264_dpb_evict_oldest_st(dpb: H264Dpb&) -> bool {
    var best_slot: i64 = -1;
    var best_wrap: i32 = 0x7FFF_FFFF;
    for i in dpb.num_slots {
        let sl = dpb.slots[i];
        if sl.used && sl.is_ref && !sl.is_long && sl.frame_num_wrap < best_wrap {
            best_wrap = sl.frame_num_wrap;
            best_slot = i;
        }
    }
    if best_slot < 0 { return false; }
    h264_dpb_clear_slot(dpb, best_slot);
    return true;
}

fn h264_dpb_unmark_lt_above(dpb: H264Dpb&, max_lt: i32) {
    for i in dpb.num_slots {
        if dpb.slots[i].used && dpb.slots[i].is_ref && dpb.slots[i].is_long && dpb.slots[i].lt_idx > max_lt {
            h264_dpb_clear_slot(dpb, i);
        }
    }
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
    } else if op.op == 2 {
        h264_dpb_unmark(dpb, true, op.p0 as! i32);
    } else if op.op == 3 {
        let st_s = h264_dpb_find_ref(dpb, false, cur_fn - ((op.p0 as! i32) + 1));
        h264_dpb_unmark(dpb, true, op.p1 as! i32);
        if st_s >= 0 && (st_s as! i64) < 17 {
            let lt = op.p1 as! i32;
            dpb.slots[st_s].is_long = true;
            dpb.slots[st_s].lt_idx = lt;
            dpb.slots[st_s].pic_num = lt;
        }
    } else if op.op == 4 {
        dpb.max_lt_idx = (op.p0 as! i32) - 1;
        h264_dpb_unmark_lt_above(dpb, dpb.max_lt_idx);
    } else if op.op == 5 {
        for i in dpb.num_slots { h264_dpb_clear_slot(dpb, i); }
        dpb.max_lt_idx = -1;
        dpb.prev_poc_msb = 0;
        dpb.prev_poc_lsb = 0;
        dpb.prev_frame_num = 0;
        dpb.prev_fn_off = 0;
        mmco5 = true;
    } else if op.op == 6 {
        h264_dpb_unmark(dpb, true, op.p0 as! i32);
        cur_is_lt = true;
        cur_lt = op.p0 as! i32;
    }
}

fn h264_dpb_count_refs(dpb: const H264Dpb&) -> i32 {
    var cnt: i32 = 0;
    for i in dpb.num_slots {
        if dpb.slots[i].used && dpb.slots[i].is_ref { cnt += 1; }
    }
    return cnt;
}

fn h264_dpb_alloc_free_slot(dpb: const H264Dpb&) -> i32 {
    for i in dpb.num_slots {
        if !dpb.slots[i].used { return i as! i32; }
    }
    return -1;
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
        while h264_dpb_count_refs(dpb) >= max_refs {
            if !h264_dpb_evict_oldest_st(dpb) { break; }
        }
        return;
    }
    for i in sh.mmco_cnt {
        if i < sh.mmco_ops.len {
            h264_dpb_apply_mmco_op(dpb, sh.mmco_ops[i], sh.frame_num, cur_is_lt, cur_lt, mmco5);
        }
    }
    if mmco5 {
        dpb.cur_epoch += 1;
        store_poc = 0;
    }
}

fn h264_dpb_snapshot_pocs(dpb: const H264Dpb&, snap_uids: i32[:], snap_pocs: i32[:]) {
    guard snap_uids.len >= 17 && snap_pocs.len >= 17 else { return; }
    for i in 17 {
        snap_uids[i] = -1;
        snap_pocs[i] = 0;
    }
    for i in dpb.num_slots {
        if i < 17 && dpb.slots[i].used {
            snap_uids[i] = dpb.slots[i].uid;
            snap_pocs[i] = dpb.slots[i].poc;
        }
    }
}

fn h264_dpb_find_snap_poc(
    snap_uids: const i32[:],
    snap_pocs: const i32[:],
    cnt:       i64,
    uid:       i32,
) -> i32 {
    if uid < 0 { return 0; }
    guard cnt <= snap_uids.len && cnt <= snap_pocs.len else { return 0; }
    for i in cnt {
        if snap_uids[i] == uid { return snap_pocs[i]; }
    }
    return 0;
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
    var have_cache = false;
    var last_uid: i32 = 0;
    var last_poc: i32 = 0;
    for i in n4 {
        var mv = H264Mv {};
        var valid = false;
        if i < mv_l0.len && mv_l0[i].ref_idx >= 0 {
            mv = mv_l0[i];
            valid = true;
        } else if i < mv_l1.len && mv_l1[i].ref_idx >= 0 {
            mv = mv_l1[i];
            valid = true;
        }
        if !valid {
            dst[i] = H264ColMv {};
            continue;
        }
        if !have_cache || mv.ref_id != last_uid {
            last_uid = mv.ref_id;
            last_poc = h264_dpb_find_snap_poc(snap_uids, snap_pocs, cnt, last_uid);
            have_cache = true;
        }
        dst[i] = H264ColMv { x: mv.x, y: mv.y, ref_poc: last_poc, ref_uid: mv.ref_id, ref_idx: mv.ref_idx };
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
    let base = s * n4;
    guard n4 >= 0 && base >= 0 && base + n4 <= dpb.col_mvs.len else { return; }
    let l1_view = if have_l1 { mv_l1 } else { mv_l1[0..0] };
    h264_dpb_save_col_mvs_range(
        dpb.col_mvs[base..(base + n4)],
        mv_l0,
        l1_view,
        snap_uids,
        snap_pocs,
        dpb.num_slots,
        n4,
    );
}

fn h264_dpb_col_mv_at(dpb: const H264Dpb&, slot: i32, gx: i64, gy: i64) -> H264ColMv {
    let s4 = dpb.mb_w * 4;
    let n4 = dpb.mb_w * dpb.mb_h * 16;
    let s: i64 = slot;
    let p = s * n4 + gy * s4 + gx;
    guard s >= 0 && s < dpb.num_slots && p >= 0 && p < dpb.col_mvs.len else {
        return H264ColMv {};
    }
    return dpb.col_mvs[p];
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
        used:           is_ref || need_out,
        is_ref:         is_ref,
        need_output:    need_out,
        is_long:        cur_is_lt,
        keyframe:       sh.is_idr,
        frame_num:      store_fn,
        frame_num_wrap: store_fn,
        pic_num:        store_pn,
        lt_idx:         cur_lt,
        poc:            store_poc,
        epoch:          dpb.cur_epoch,
        uid:            uid,
        crop_w:         sps.width,
        crop_h:         sps.height,
        crop_l:         sps.crop_left,
        crop_t:         sps.crop_top,
        matrix_coeffs:  sps.matrix_coeffs,
        full_range:     sps.full_range,
    };
}

fn h264_dpb_mark_idr(
    dpb:       H264Dpb&,
    sh:        const H264SliceHdr&,
    cur_is_lt: bool&,
) {
    dpb.cur_epoch += 1;
    for i in dpb.num_slots {
        if sh.no_output_prior_pics { dpb.slots[i].need_output = false; }
        h264_dpb_clear_slot(dpb, i);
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
    var best: i32 = -1;
    for i in dpb.num_slots {
        let sl = dpb.slots[i];
        if sl.used && (!non_ref_only || !sl.is_ref) {
            if best < 0 || h264_dpb_slot_earlier(sl, dpb.slots[best]) {
                best = i as! i32;
            }
        }
    }
    return best;
}

fn h264_dpb_reclaim_slot(dpb: H264Dpb&, is_ref: bool) -> i32 {
    let non_ref = h264_dpb_find_earliest_slot(dpb, true);
    if non_ref >= 0 && (non_ref as! i64) < 17 {
        dpb.slots[non_ref] = H264DpbSlot {};
        return non_ref;
    }
    if !is_ref { return -1; }
    if h264_dpb_evict_oldest_st(dpb) {
        let freed = h264_dpb_alloc_free_slot(dpb);
        if freed >= 0 { return freed; }
        let evicted = h264_dpb_find_earliest_slot(dpb, true);
        if evicted >= 0 && (evicted as! i64) < 17 {
            dpb.slots[evicted] = H264DpbSlot {};
            return evicted;
        }
    }
    let any_slot = h264_dpb_find_earliest_slot(dpb, false);
    if any_slot >= 0 && (any_slot as! i64) < 17 {
        dpb.slots[any_slot] = H264DpbSlot {};
    }
    return any_slot;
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

fn h264_dpb_pick_output(dpb: const H264Dpb&, reorder_limit: i32, force_all: bool) -> i32 {
    var out_cnt: i32 = 0;
    var has_old_epoch = false;
    var best_slot: i32 = -1;
    for i in dpb.num_slots {
        let sl = dpb.slots[i];
        if sl.used && sl.need_output {
            out_cnt += 1;
            if sl.epoch < dpb.cur_epoch { has_old_epoch = true; }
            if best_slot < 0 || h264_dpb_slot_earlier(sl, dpb.slots[best_slot]) {
                best_slot = i as! i32;
            }
        }
    }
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
    let _s = h264_dpb_store_frame(dpb, sps, sh, poc, false, y, u, v, empty_mvs[..], empty_mvs[..], false);
}
