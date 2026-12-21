// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// VP9 deblocking loopfilter (8-bit and 10-bit, 4:2:0 / 4:2:2 / 4:4:0 / 4:4:4).
namespace kometa_video;

const VP9_LF_DY:    i64[4] = [0, 1, 8, 9];
const VP9_LF_SY16:  i64[4] = [0, 2, 16, 18];
const VP9_LF_SUV16: i64[4] = [0, 1, 4, 5];
const VP9_LF_SY32:  i64[4] = [0, 4, 32, 36];
const VP9_LF_SUV32: i64[4] = [0, 2, 8, 10];

extern fn ktv_vp9_lf_edge_n_u16(
    buf:     u16[:],
    off:     i64,
    step:    i64,
    adv:     i64,
    taps:    i32,
    mblim:   i32,
    lim:     i32,
    hev_thr: i32,
    bd:      i32,
) = "ktv_vp9_lf_edge_n_u16";

extern fn ktv_vp9_lf_edge_n_u8(
    buf:     u8[:],
    off:     i64,
    step:    i64,
    adv:     i64,
    taps:    i32,
    mblim:   i32,
    lim:     i32,
    hev_thr: i32,
) = "ktv_vp9_lf_edge_n_u8";

extern fn ktv_vp9_lf_frame_u16(
    py:        u16[:],
    yo:        i64,
    ys:        i64,
    pu:        u16[:],
    pv:        u16[:],
    uvo:       i64,
    uvs:       i64,
    y_cap:     i64,
    uv_cap:    i64,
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
) = "ktv_vp9_lf_frame_u16";

extern fn ktv_vp9_lf_frame_u8(
    py:        u8[:],
    yo:        i64,
    ys:        i64,
    pu:        u8[:],
    pv:        u8[:],
    uvo:       i64,
    uvs:       i64,
    y_cap:     i64,
    uv_cap:    i64,
    sb_rows:   i64,
    sb_cols:   i64,
    mi_rows:   i64,
    ssx:       i32,
    ssy:       i32,
    lim:       const i32[:],
    mblim:     const i32[:],
    hev:       const i32[:],
    masks_u16: const u16[:],
) = "ktv_vp9_lf_frame_u8";

const VP9_MODE_LF_LUT: i32[16] = [0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1, 1, 0, 1, 0, 0];

const VP9_LEFT_64X64_TX_MASK:  u64[4] = [0xffffffffffffffff, 0xffffffffffffffff, 0x5555555555555555, 0x1111111111111111];
const VP9_ABOVE_64X64_TX_MASK: u64[4] = [0xffffffffffffffff, 0xffffffffffffffff, 0x00ff00ff00ff00ff, 0x000000ff000000ff];

const VP9_LEFT_PRED_MASK: u64[13] = [
    0x0000000000000001, 0x0000000000000001, 0x0000000000000001, 0x0000000000000001,
    0x0000000000000101, 0x0000000000000001, 0x0000000000000101, 0x0000000001010101,
    0x0000000000000101, 0x0000000001010101, 0x0101010101010101, 0x0000000001010101,
    0x0101010101010101,
];
const VP9_ABOVE_PRED_MASK: u64[13] = [
    0x0000000000000001, 0x0000000000000001, 0x0000000000000001, 0x0000000000000001,
    0x0000000000000001, 0x0000000000000003, 0x0000000000000003, 0x0000000000000003,
    0x000000000000000f, 0x000000000000000f, 0x000000000000000f, 0x00000000000000ff,
    0x00000000000000ff,
];
const VP9_SIZE_MASK: u64[13] = [
    0x0000000000000001, 0x0000000000000001, 0x0000000000000001, 0x0000000000000001,
    0x0000000000000101, 0x0000000000000003, 0x0000000000000303, 0x0000000003030303,
    0x0000000000000f0f, 0x000000000f0f0f0f, 0x0f0f0f0f0f0f0f0f, 0x00000000ffffffff,
    0xffffffffffffffff,
];

const VP9_LEFT_64X64_TX_MASK_UV:  u16[4]  = [0xffff, 0xffff, 0x5555, 0x1111];
const VP9_ABOVE_64X64_TX_MASK_UV: u16[4]  = [0xffff, 0xffff, 0x0f0f, 0x000f];
const VP9_LEFT_PRED_MASK_UV:      u16[13] = [1, 1, 1, 1, 1, 1, 1, 0x0011, 1, 0x0011, 0x1111, 0x0011, 0x1111];
const VP9_ABOVE_PRED_MASK_UV:     u16[13] = [1, 1, 1, 1, 1, 1, 1, 1, 3, 3, 3, 0x000f, 0x000f];
const VP9_SIZE_MASK_UV:           u16[13] = [1, 1, 1, 1, 1, 1, 1, 0x0011, 3, 0x0033, 0x3333, 0x00ff, 0xffff];

const VP9_UV_TXSIZE_440: i32[52] = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 1, 1, 1, 0, 0, 0, 0, 0, 1, 1, 1, 0, 1, 2, 2,
    0, 1, 1, 1, 0, 1, 2, 2, 0, 1, 2, 3, 0, 1, 2, 2,
    0, 1, 2, 3,
];
const VP9_UV_TXSIZE_422: i32[52] = [
    0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
    0, 0, 0, 0, 0, 1, 1, 1, 0, 1, 1, 1, 0, 1, 1, 1,
    0, 1, 2, 2, 0, 1, 2, 2, 0, 1, 2, 2, 0, 1, 2, 3,
    0, 1, 2, 3,
];

struct Vp9LfInfo {
    last_sharpness: i32     = -1,
    lim:            i32[64] = [0; 64],
    mblim:          i32[64] = [0; 64],
    hev_thr:        i32[64] = [0; 64],
    lvl:            i32[64] = [0; 64],
}

struct Vp9LfMask {
    left_y:     u64[4] = [0; 4],
    above_y:    u64[4] = [0; 4],
    int_4x4_y:  u64    = 0,
    left_uv:    u16[4] = [0; 4],
    above_uv:   u16[4] = [0; 4],
    int_4x4_uv: u16    = 0,
    lfl_y:      u8[64] = [0; 64],
}

fn vp9_uv_tx_size(bsize: i32, tx_y: i32, ss_x: i32, ss_y: i32) -> i32 {
    guard bsize >= 0 && bsize < 13 && tx_y >= 0 && tx_y < 4 else { return 0; }
    if ss_x == 1 && ss_y == 1 { return VP9_UV_TXSIZE_420[bsize * 4 + tx_y]; }
    if ss_x == 0 && ss_y == 0 { return tx_y; }
    if ss_x == 1 { return VP9_UV_TXSIZE_422[bsize * 4 + tx_y]; }
    return VP9_UV_TXSIZE_440[bsize * 4 + tx_y];
}

fn vp9_lf_update_sharpness(lfi: Vp9LfInfo&, sharpness: i32) {
    let sh0 = if sharpness > 0 { 1 } else { 0 };
    let sh4 = if sharpness > 4 { 1 } else { 0 };
    let max_lim = 9 - sharpness;
    for lvl in 64 {
        let lvl_i = lvl as! i32;
        var lim = lvl_i >> (sh0 + sh4);
        if sharpness > 0 && lim > max_lim { lim = max_lim; }
        if lim < 1 { lim = 1; }
        lfi.lim[lvl] = lim;
        lfi.mblim[lvl] = 2 * (lvl_i + 2) + lim;
        lfi.hev_thr[lvl] = lvl_i >> 4;
    }
    lfi.last_sharpness = sharpness;
}

fn vp9_lf_init_seg(lfi: Vp9LfInfo&, hdr: const Vp9FrameHeader&, seg_id: i64, scale: i32) {
    let lf = hdr.lf;
    let default_lvl = lf.filter_level;
    var lvl_seg = default_lvl;
    if vp9_seg_feature_active(hdr.seg, seg_id as! i32, VP9_SEG_LVL_ALT_LF) {
        let d = vp9_seg_data(hdr.seg, seg_id as! i32, VP9_SEG_LVL_ALT_LF);
        lvl_seg = iclip(if hdr.seg.abs_delta { d } else { default_lvl + d }, 0, 63);
    }
    let sb: i64 = seg_id * 8;
    if !lf.mode_ref_delta_enabled {
        for k in 8 { lfi.lvl[sb + k] = lvl_seg; }
        return;
    }
    let intra_v = iclip(lvl_seg + lf.ref_deltas[0] * scale, 0, 63);
    lfi.lvl[sb] = intra_v;
    lfi.lvl[sb + 1] = intra_v;
    for rf in 1..4 {
        let base_r = lvl_seg + lf.ref_deltas[rf] * scale;
        lfi.lvl[sb + rf * 2] = iclip(base_r + lf.mode_deltas[0] * scale, 0, 63);
        lfi.lvl[sb + rf * 2 + 1] = iclip(base_r + lf.mode_deltas[1] * scale, 0, 63);
    }
}

fn vp9_lf_frame_init(lfi: Vp9LfInfo&, hdr: const Vp9FrameHeader&) {
    if lfi.last_sharpness != hdr.lf.sharpness_level { vp9_lf_update_sharpness(lfi, hdr.lf.sharpness_level); }
    let scale: i32 = 1 << (hdr.lf.filter_level >> 5);
    for seg_id in 8 { vp9_lf_init_seg(lfi, hdr, seg_id, scale); }
}

checkfree inline fn vp9_get_lf_level(lfi: const Vp9LfInfo&, mi: const Vp9ModeInfo&) -> i32 {
    let seg:  i64 = mi.segment_id & 7;
    let rf:   i64 = mi.ref0 & 3;
    let mode: i64 = if mi.mode >= 0 && mi.mode < 14 { mi.mode } else { 0 };
    return lfi.lvl[((seg * 4 + rf) * 2 + VP9_MODE_LF_LUT[mode & 15]) & 63];
}

fn vp9_lf_mask_ok(buf: const u16[:], off: i64, step: i64, lim: i32, blim: i32) -> bool {
    guard step > 0 && off >= 4 * step && off + 3 * step < buf.len else { return false; }
    let p3: i32 = buf[off - 4 * step];
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    let q3: i32 = buf[off + 3 * step];
    if iabs(p3 - p2) > lim || iabs(p2 - p1) > lim || iabs(p1 - p0) > lim { return false; }
    if iabs(q1 - q0) > lim || iabs(q2 - q1) > lim || iabs(q3 - q2) > lim { return false; }
    return iabs(p0 - q0) * 2 + (iabs(p1 - q1) >> 1) <= blim;
}

fn vp9_lf_pair_diff_gt(buf: const u16[:], o1: i64, ref1: i32, o2: i64, ref2: i32, thresh: i32) -> bool {
    guard o1 >= 0 && o1 < buf.len && o2 >= 0 && o2 < buf.len else { return false; }
    let a: i32 = buf[o1];
    let b: i32 = buf[o2];
    return iabs(a - ref1) > thresh || iabs(b - ref2) > thresh;
}

fn vp9_lf_flat4(buf: const u16[:], off: i64, step: i64, thresh: i32) -> bool {
    guard step > 0 && off >= step && off < buf.len else { return false; }
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    if vp9_lf_pair_diff_gt(buf, off - 2 * step, p0, off + step, q0, thresh) { return false; }
    if vp9_lf_pair_diff_gt(buf, off - 3 * step, p0, off + 2 * step, q0, thresh) { return false; }
    return !vp9_lf_pair_diff_gt(buf, off - 4 * step, p0, off + 3 * step, q0, thresh);
}

fn vp9_lf_flat5(buf: const u16[:], off: i64, step: i64, thresh: i32) -> bool {
    guard step > 0 && off >= step && off < buf.len else { return false; }
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    if vp9_lf_pair_diff_gt(buf, off - 5 * step, p0, off + 4 * step, q0, thresh) { return false; }
    if vp9_lf_pair_diff_gt(buf, off - 6 * step, p0, off + 5 * step, q0, thresh) { return false; }
    if vp9_lf_pair_diff_gt(buf, off - 7 * step, p0, off + 6 * step, q0, thresh) { return false; }
    return !vp9_lf_pair_diff_gt(buf, off - 8 * step, p0, off + 7 * step, q0, thresh);
}

fn vp9_lf_filter4_tap(buf: u16[:], off: i64, step: i64, hev_thr: i32, bd: i32) {
    guard step > 0 && off >= 2 * step && off + step < buf.len else { return; }
    let half:  i32 = 1 << (bd - 1);
    let s_min: i32 = -half;
    let s_max: i32 = half - 1;
    let op1:   i32 = buf[off - 2 * step];
    let op0:   i32 = buf[off - step];
    let oq0:   i32 = buf[off];
    let oq1:   i32 = buf[off + step];
    let ps1 = op1 - half;
    let ps0 = op0 - half;
    let qs0 = oq0 - half;
    let qs1 = oq1 - half;
    let hev = iabs(op1 - op0) > hev_thr || iabs(oq1 - oq0) > hev_thr;
    var flt = if hev { iclip(ps1 - qs1, s_min, s_max) } else { 0 };
    flt = iclip(flt + 3 * (qs0 - ps0), s_min, s_max);
    let f1 = iclip(flt + 4, s_min, s_max) >> 3;
    let f2 = iclip(flt + 3, s_min, s_max) >> 3;
    buf[off] = (iclip(qs0 - f1, s_min, s_max) + half) as! u16;
    buf[off - step] = (iclip(ps0 + f2, s_min, s_max) + half) as! u16;
    if !hev {
        let f_out = (f1 + 1) >> 1;
        buf[off + step] = (iclip(qs1 - f_out, s_min, s_max) + half) as! u16;
        buf[off - 2 * step] = (iclip(ps1 + f_out, s_min, s_max) + half) as! u16;
    }
}

fn vp9_lf_filter8_wide(buf: u16[:], off: i64, step: i64, max_px: i32) {
    guard step > 0 && off >= 4 * step && off + 3 * step < buf.len else { return; }
    let p3: i32 = buf[off - 4 * step];
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    let q3: i32 = buf[off + 3 * step];
    buf[off - 3 * step] = iclip((p3 * 3 + 2 * p2 + p1 + p0 + q0 + 4) >> 3, 0, max_px) as! u16;
    buf[off - 2 * step] = iclip((p3 * 2 + p2 + 2 * p1 + p0 + q0 + q1 + 4) >> 3, 0, max_px) as! u16;
    buf[off - step] = iclip((p3 + p2 + p1 + 2 * p0 + q0 + q1 + q2 + 4) >> 3, 0, max_px) as! u16;
    buf[off] = iclip((p2 + p1 + p0 + 2 * q0 + q1 + q2 + q3 + 4) >> 3, 0, max_px) as! u16;
    buf[off + step] = iclip((p1 + p0 + q0 + 2 * q1 + q2 + 2 * q3 + 4) >> 3, 0, max_px) as! u16;
    buf[off + 2 * step] = iclip((p0 + q0 + q1 + 2 * q2 + 3 * q3 + 4) >> 3, 0, max_px) as! u16;
}

fn vp9_lf_filter16_wide(buf: u16[:], off: i64, step: i64, max_px: i32) {
    guard step > 0 && off >= 8 * step && off + 7 * step < buf.len else { return; }
    var win: i32[16] = [0; 16];
    for i in 16 { win[i] = buf[off + (i - 8) * step]; }
    for o in 1..15 {
        var s: i32 = 8 + win[o];
        for k in 0..15 {
            let idx = iclip((o + k - 7) as! i32, 0, 15);
            s += win[idx];
        }
        buf[off + (o - 8) * step] = iclip(s >> 4, 0, max_px) as! u16;
    }
}

fn vp9_lf_edge_tap(buf: u16[:], o: i64, step: i64, half: i64, taps: i32, mblim: i32, lim: i32, hev_thr: i32, bd: i32) {
    if o - half * step < 0 || o + (half - 1) * step >= buf.len { return; }
    if !vp9_lf_mask_ok(buf, o, step, lim, mblim) { return; }
    let thresh: i32 = 1 << (bd - 8);
    let max_px: i32 = (1 << bd) - 1;
    if taps == 4 || !vp9_lf_flat4(buf, o, step, thresh) {
        vp9_lf_filter4_tap(buf, o, step, hev_thr, bd);
    } else if taps == 8 || !vp9_lf_flat5(buf, o, step, thresh) {
        vp9_lf_filter8_wide(buf, o, step, max_px);
    } else {
        vp9_lf_filter16_wide(buf, o, step, max_px);
    }
}

fn vp9_lf_edge_n(buf: u16[:], off: i64, step: i64, adv: i64, taps: i32, mblim: i32, lim: i32, hev_thr: i32, bd: i32) {
    let half: i64 = if taps == 16 { 8 } else { 4 };
    guard step > 0 && adv > 0 && off >= half * step else { return; }
    if simd_enabled() {
        ktv_vp9_lf_edge_n_u16(buf, off, step, adv, taps, mblim, lim, hev_thr, bd);
        return;
    }
    for i in 8 { vp9_lf_edge_tap(buf, off + i * adv, step, half, taps, mblim, lim, hev_thr, bd); }
}

inline fn vp9_lf_mask_ok_u8(buf: const u8[:], off: i64, step: i64, lim: i32, blim: i32) -> bool {
    guard step > 0 && off >= 4 * step && off + 3 * step < buf.len else { return false; }
    let p3: i32 = buf[off - 4 * step];
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    let q3: i32 = buf[off + 3 * step];
    if iabs(p3 - p2) > lim || iabs(p2 - p1) > lim || iabs(p1 - p0) > lim { return false; }
    if iabs(q1 - q0) > lim || iabs(q2 - q1) > lim || iabs(q3 - q2) > lim { return false; }
    return iabs(p0 - q0) * 2 + (iabs(p1 - q1) >> 1) <= blim;
}

inline fn vp9_lf_pair_diff_gt_u8(buf: const u8[:], o1: i64, ref1: i32, o2: i64, ref2: i32) -> bool {
    guard o1 >= 0 && o1 < buf.len && o2 >= 0 && o2 < buf.len else { return false; }
    let a: i32 = buf[o1];
    let b: i32 = buf[o2];
    return iabs(a - ref1) > 1 || iabs(b - ref2) > 1;
}

fn vp9_lf_flat4_u8(buf: const u8[:], off: i64, step: i64) -> bool {
    guard step > 0 && off >= step && off < buf.len else { return false; }
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    if vp9_lf_pair_diff_gt_u8(buf, off - 2 * step, p0, off + step, q0) { return false; }
    if vp9_lf_pair_diff_gt_u8(buf, off - 3 * step, p0, off + 2 * step, q0) { return false; }
    return !vp9_lf_pair_diff_gt_u8(buf, off - 4 * step, p0, off + 3 * step, q0);
}

fn vp9_lf_flat5_u8(buf: const u8[:], off: i64, step: i64) -> bool {
    guard step > 0 && off >= step && off < buf.len else { return false; }
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    if vp9_lf_pair_diff_gt_u8(buf, off - 5 * step, p0, off + 4 * step, q0) { return false; }
    if vp9_lf_pair_diff_gt_u8(buf, off - 6 * step, p0, off + 5 * step, q0) { return false; }
    if vp9_lf_pair_diff_gt_u8(buf, off - 7 * step, p0, off + 6 * step, q0) { return false; }
    return !vp9_lf_pair_diff_gt_u8(buf, off - 8 * step, p0, off + 7 * step, q0);
}

fn vp9_lf_filter4_tap_u8(buf: u8[:], off: i64, step: i64, hev_thr: i32) {
    guard step > 0 && off >= 2 * step && off + step < buf.len else { return; }
    let op1: i32 = buf[off - 2 * step];
    let op0: i32 = buf[off - step];
    let oq0: i32 = buf[off];
    let oq1: i32 = buf[off + step];
    let ps1 = op1 - 128;
    let ps0 = op0 - 128;
    let qs0 = oq0 - 128;
    let qs1 = oq1 - 128;
    let hev = iabs(op1 - op0) > hev_thr || iabs(oq1 - oq0) > hev_thr;
    var flt = if hev { iclip(ps1 - qs1, -128, 127) } else { 0 };
    flt = iclip(flt + 3 * (qs0 - ps0), -128, 127);
    let f1 = iclip(flt + 4, -128, 127) >> 3;
    let f2 = iclip(flt + 3, -128, 127) >> 3;
    buf[off] = (iclip(qs0 - f1, -128, 127) + 128) as! u8;
    buf[off - step] = (iclip(ps0 + f2, -128, 127) + 128) as! u8;
    if !hev {
        let f_out = (f1 + 1) >> 1;
        buf[off + step] = (iclip(qs1 - f_out, -128, 127) + 128) as! u8;
        buf[off - 2 * step] = (iclip(ps1 + f_out, -128, 127) + 128) as! u8;
    }
}

fn vp9_lf_filter8_wide_u8(buf: u8[:], off: i64, step: i64) {
    guard step > 0 && off >= 4 * step && off + 3 * step < buf.len else { return; }
    let p3: i32 = buf[off - 4 * step];
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    let q3: i32 = buf[off + 3 * step];
    buf[off - 3 * step] = iclip((p3 * 3 + 2 * p2 + p1 + p0 + q0 + 4) >> 3, 0, 255) as! u8;
    buf[off - 2 * step] = iclip((p3 * 2 + p2 + 2 * p1 + p0 + q0 + q1 + 4) >> 3, 0, 255) as! u8;
    buf[off - step] = iclip((p3 + p2 + p1 + 2 * p0 + q0 + q1 + q2 + 4) >> 3, 0, 255) as! u8;
    buf[off] = iclip((p2 + p1 + p0 + 2 * q0 + q1 + q2 + q3 + 4) >> 3, 0, 255) as! u8;
    buf[off + step] = iclip((p1 + p0 + q0 + 2 * q1 + q2 + 2 * q3 + 4) >> 3, 0, 255) as! u8;
    buf[off + 2 * step] = iclip((p0 + q0 + q1 + 2 * q2 + 3 * q3 + 4) >> 3, 0, 255) as! u8;
}

fn vp9_lf_filter16_wide_u8(buf: u8[:], off: i64, step: i64) {
    guard step > 0 && off >= 8 * step && off + 7 * step < buf.len else { return; }
    var win: i32[16] = [0; 16];
    for i in 16 { win[i] = buf[off + (i - 8) * step]; }
    for o in 1..15 {
        var s: i32 = 8 + win[o];
        for k in 0..15 {
            let idx = iclip((o + k - 7) as! i32, 0, 15);
            s += win[idx];
        }
        buf[off + (o - 8) * step] = iclip(s >> 4, 0, 255) as! u8;
    }
}

fn vp9_lf_edge_tap_u8(buf: u8[:], o: i64, step: i64, half: i64, taps: i32, mblim: i32, lim: i32, hev_thr: i32) {
    if o - half * step < 0 || o + (half - 1) * step >= buf.len { return; }
    if !vp9_lf_mask_ok_u8(buf, o, step, lim, mblim) { return; }
    if taps == 4 || !vp9_lf_flat4_u8(buf, o, step) {
        vp9_lf_filter4_tap_u8(buf, o, step, hev_thr);
    } else if taps == 8 || !vp9_lf_flat5_u8(buf, o, step) {
        vp9_lf_filter8_wide_u8(buf, o, step);
    } else {
        vp9_lf_filter16_wide_u8(buf, o, step);
    }
}

fn vp9_lf_edge_n_u8(buf: u8[:], off: i64, step: i64, adv: i64, taps: i32, mblim: i32, lim: i32, hev_thr: i32) {
    let half: i64 = if taps == 16 { 8 } else { 4 };
    guard step > 0 && adv > 0 && off >= half * step else { return; }
    if simd_enabled() {
        ktv_vp9_lf_edge_n_u8(buf, off, step, adv, taps, mblim, lim, hev_thr);
        return;
    }
    for i in 8 { vp9_lf_edge_tap_u8(buf, off + i * adv, step, half, taps, mblim, lim, hev_thr); }
}

checkfree inline fn vp9_lf_fill_lfl_y(lfm: Vp9LfMask&, shift_y: i64, bw: i64, bh: i64, lvl: u8) {
    guard lfm.lfl_y.len >= 64 && bw > 0 && bw <= 8 && bh > 0 && bh <= 8 && shift_y >= 0 && shift_y + (bh - 1) * 8 + bw <= 64 else {
        return;
    }
    for r in bh {
        let base = shift_y + r * 8;
        for c in bw { lfm.lfl_y[(base + c) & 63] = lvl; }
    }
}

inline fn vp9_lf_build_y_mask_lvl(lvl: i32, mi: const Vp9ModeInfo&, sh_y: i64, lfm: Vp9LfMask&) {
    let bsize = mi.sb_type;
    let tx_y = mi.tx_size;
    guard bsize >= 0 && bsize < 13 && tx_y >= 0 && tx_y < 4 else { return; }
    vp9_lf_fill_lfl_y(lfm, sh_y, VP9_NUM_8X8_W[bsize], VP9_NUM_8X8_H[bsize], lvl as! u8);
    let sy = sh_y as! u64;
    lfm.above_y[tx_y] = lfm.above_y[tx_y] | (VP9_ABOVE_PRED_MASK[bsize] << sy);
    lfm.left_y[tx_y] = lfm.left_y[tx_y] | (VP9_LEFT_PRED_MASK[bsize] << sy);
    if mi.skip != 0 && vp9_is_inter_mi(mi) { return; }
    lfm.above_y[tx_y] = lfm.above_y[tx_y] | ((VP9_SIZE_MASK[bsize] & VP9_ABOVE_64X64_TX_MASK[tx_y]) << sy);
    lfm.left_y[tx_y] = lfm.left_y[tx_y] | ((VP9_SIZE_MASK[bsize] & VP9_LEFT_64X64_TX_MASK[tx_y]) << sy);
    if tx_y == VP9_TX_4X4 { lfm.int_4x4_y = lfm.int_4x4_y | (VP9_SIZE_MASK[bsize] << sy); }
}

inline fn vp9_lf_build_y_mask(lfi: const Vp9LfInfo&, mi: const Vp9ModeInfo&, sh_y: i64, lfm: Vp9LfMask&) {
    let lvl = vp9_get_lf_level(lfi, mi);
    if lvl == 0 { return; }
    vp9_lf_build_y_mask_lvl(lvl, mi, sh_y, lfm);
}

inline fn vp9_lf_build_masks(lfi: const Vp9LfInfo&, mi: const Vp9ModeInfo&, sh_y: i64, sh_uv: i64, lfm: Vp9LfMask&) {
    let bsize = mi.sb_type;
    let tx_y = mi.tx_size;
    guard bsize >= 0 && bsize < 13 && tx_y >= 0 && tx_y < 4 else { return; }
    let tx_uv = VP9_UV_TXSIZE_420[bsize * 4 + tx_y];
    guard tx_uv >= 0 && tx_uv < 4 else { return; }
    let lvl = vp9_get_lf_level(lfi, mi);
    if lvl == 0 { return; }
    vp9_lf_build_y_mask_lvl(lvl, mi, sh_y, lfm);
    let suv = sh_uv as! u16;
    let ap_uv: u16 = VP9_ABOVE_PRED_MASK_UV[bsize] << suv;
    let lp_uv: u16 = VP9_LEFT_PRED_MASK_UV[bsize] << suv;
    lfm.above_uv[tx_uv] = lfm.above_uv[tx_uv] | ap_uv;
    lfm.left_uv[tx_uv] = lfm.left_uv[tx_uv] | lp_uv;
    if mi.skip != 0 && vp9_is_inter_mi(mi) { return; }
    let at_uv: u16 = (VP9_SIZE_MASK_UV[bsize] & VP9_ABOVE_64X64_TX_MASK_UV[tx_uv]) << suv;
    let lt_uv: u16 = (VP9_SIZE_MASK_UV[bsize] & VP9_LEFT_64X64_TX_MASK_UV[tx_uv]) << suv;
    lfm.above_uv[tx_uv] = lfm.above_uv[tx_uv] | at_uv;
    lfm.left_uv[tx_uv] = lfm.left_uv[tx_uv] | lt_uv;
    if tx_uv == VP9_TX_4X4 {
        let i4_uv: u16 = VP9_SIZE_MASK_UV[bsize] << suv;
        lfm.int_4x4_uv = lfm.int_4x4_uv | i4_uv;
    }
}

checkfree inline fn vp9_lf_midx_at(mi_grid: const i32[:], mi_stride: i64, mi_pool_len: i64, r: i64, c: i64) -> i64 {
    let gidx = r * mi_stride + c;
    guard gidx >= 0 && gidx < mi_grid.len else { return -1; }
    let midx: i64 = mi_grid[gidx];
    return if midx >= 0 && midx < mi_pool_len { midx } else { -1 };
}

fn vp9_lf_mi_at(mi_grid: const i32[:], mi_stride: i64, mi_pool: const Vp9ModeInfo[:], r: i64, c: i64) -> Vp9ModeInfo {
    let gidx = r * mi_stride + c;
    guard gidx >= 0 && gidx < mi_grid.len else { return Vp9ModeInfo {}; }
    let midx: i64 = mi_grid[gidx];
    guard midx >= 0 && midx < mi_pool.len else { return Vp9ModeInfo {}; }
    return mi_pool[midx];
}

inline fn vp9_lf_try_y_mask(
    lfi:       const Vp9LfInfo&,
    mi_grid:   const i32[:],
    mi_stride: i64,
    mi_pool:   const Vp9ModeInfo[:],
    r:         i64,
    c:         i64,
    sh_y:      i64,
    lfm:       Vp9LfMask&,
) {
    let ik = vp9_lf_midx_at(mi_grid, mi_stride, mi_pool.len, r, c);
    if ik >= 0 { vp9_lf_build_y_mask(lfi, mi_pool[ik], sh_y, lfm); }
}

inline fn vp9_lf_try_both_masks(
    lfi:       const Vp9LfInfo&,
    mi_grid:   const i32[:],
    mi_stride: i64,
    mi_pool:   const Vp9ModeInfo[:],
    r:         i64,
    c:         i64,
    sh_y:      i64,
    sh_uv:     i64,
    lfm:       Vp9LfMask&,
) {
    let ik = vp9_lf_midx_at(mi_grid, mi_stride, mi_pool.len, r, c);
    if ik >= 0 { vp9_lf_build_masks(lfi, mi_pool[ik], sh_y, sh_uv, lfm); }
}

fn vp9_setup_mask_16(
    lfi:       const Vp9LfInfo&,
    mi_grid:   const i32[:],
    mi_stride: i64,
    mi_pool:   const Vp9ModeInfo[:],
    mi_row:    i64,
    mi_col:    i64,
    r0:        i64,
    c0:        i64,
    sh_y:      i64,
    sh_uv:     i64,
    max_r:     i64,
    max_c:     i64,
    lfm:       Vp9LfMask&,
) {
    let br = mi_row + r0;
    let bc = mi_col + c0;
    let i0 = vp9_lf_midx_at(mi_grid, mi_stride, mi_pool.len, br, bc);
    if i0 < 0 { return; }
    let b0 = mi_pool[i0].sb_type;
    vp9_lf_build_masks(lfi, mi_pool[i0], sh_y, sh_uv, lfm);
    if b0 == VP9_BS_16X16 { return; }
    if b0 == VP9_BS_16X8 {
        if r0 + 1 < max_r { vp9_lf_try_y_mask(lfi, mi_grid, mi_stride, mi_pool, br + 1, bc, sh_y + 8, lfm); }
        return;
    }
    if b0 == VP9_BS_8X16 {
        if c0 + 1 < max_c { vp9_lf_try_y_mask(lfi, mi_grid, mi_stride, mi_pool, br, bc + 1, sh_y + 1, lfm); }
        return;
    }
    for k in 1..4 {
        let rc = r0 + (k >> 1);
        let cc = c0 + (k & 1);
        if rc < max_r && cc < max_c {
            vp9_lf_try_y_mask(lfi, mi_grid, mi_stride, mi_pool, mi_row + rc, mi_col + cc, sh_y + VP9_LF_DY[k], lfm);
        }
    }
}

fn vp9_setup_mask_32(
    lfi:       const Vp9LfInfo&,
    mi_grid:   const i32[:],
    mi_stride: i64,
    mi_pool:   const Vp9ModeInfo[:],
    mi_row:    i64,
    mi_col:    i64,
    r0:        i64,
    c0:        i64,
    sh_y:      i64,
    sh_uv:     i64,
    max_r:     i64,
    max_c:     i64,
    lfm:       Vp9LfMask&,
) {
    let br = mi_row + r0;
    let bc = mi_col + c0;
    let i0 = vp9_lf_midx_at(mi_grid, mi_stride, mi_pool.len, br, bc);
    if i0 < 0 { return; }
    let b0 = mi_pool[i0].sb_type;
    if b0 >= VP9_BS_16X32 {
        vp9_lf_build_masks(lfi, mi_pool[i0], sh_y, sh_uv, lfm);
        if b0 == VP9_BS_32X16 && r0 + 2 < max_r {
            vp9_lf_try_both_masks(lfi, mi_grid, mi_stride, mi_pool, br + 2, bc, sh_y + 16, sh_uv + 4, lfm);
        } else if b0 == VP9_BS_16X32 && c0 + 2 < max_c {
            vp9_lf_try_both_masks(lfi, mi_grid, mi_stride, mi_pool, br, bc + 2, sh_y + 2, sh_uv + 1, lfm);
        }
        return;
    }
    for k in 4 {
        let rc = r0 + (k & 2);
        let cc = c0 + ((k & 1) << 1);
        if rc < max_r && cc < max_c {
            vp9_setup_mask_16(lfi, mi_grid, mi_stride, mi_pool, mi_row, mi_col, rc, cc, sh_y + VP9_LF_SY16[k], sh_uv + VP9_LF_SUV16[k], max_r, max_c, lfm);
        }
    }
}

fn vp9_setup_mask_sb(
    hdr:       const Vp9FrameHeader&,
    lfi:       const Vp9LfInfo&,
    mi_grid:   const i32[:],
    mi_stride: i64,
    mi_pool:   const Vp9ModeInfo[:],
    mi_row:    i64,
    mi_col:    i64,
    lfm:       Vp9LfMask&,
) {
    lfm = Vp9LfMask { .. };
    let rem_r: i64 = hdr.mi_rows - mi_row;
    let rem_c: i64 = hdr.mi_cols - mi_col;
    let max_r: i64 = if rem_r > 8 { 8 } else { rem_r };
    let max_c: i64 = if rem_c > 8 { 8 } else { rem_c };
    let i0 = vp9_lf_midx_at(mi_grid, mi_stride, mi_pool.len, mi_row, mi_col);
    if i0 >= 0 && mi_pool[i0].sb_type >= VP9_BS_32X64 {
        let b0 = mi_pool[i0].sb_type;
        vp9_lf_build_masks(lfi, mi_pool[i0], 0, 0, lfm);
        if b0 == VP9_BS_64X32 && max_r > 4 {
            vp9_lf_try_both_masks(lfi, mi_grid, mi_stride, mi_pool, mi_row + 4, mi_col, 32, 8, lfm);
        } else if b0 == VP9_BS_32X64 && max_c > 4 {
            vp9_lf_try_both_masks(lfi, mi_grid, mi_stride, mi_pool, mi_row, mi_col + 4, 4, 2, lfm);
        }
        return;
    }
    for k in 4 {
        let rc = (k >> 1) << 2;
        let cc = (k & 1) << 2;
        if rc < max_r && cc < max_c {
            vp9_setup_mask_32(lfi, mi_grid, mi_stride, mi_pool, mi_row, mi_col, rc, cc, VP9_LF_SY32[k], VP9_LF_SUV32[k], max_r, max_c, lfm);
        }
    }
}

fn vp9_lf_adjust_edge_rows(rows: i64, lfm: Vp9LfMask&) {
    let one64: u64 = 1;
    let shift_y = rows << 3;
    let mask_y: u64 = (one64 << shift_y) - one64;
    let shift_uv = ((rows + 1) >> 1) << 2;
    let mask_uv: u16 = ((1 << shift_uv) - 1) as! u16;
    for i in 3 {
        lfm.left_y[i] = lfm.left_y[i] & mask_y;
        lfm.above_y[i] = lfm.above_y[i] & mask_y;
        lfm.left_uv[i] = lfm.left_uv[i] & mask_uv;
        lfm.above_uv[i] = lfm.above_uv[i] & mask_uv;
    }
    lfm.int_4x4_y = lfm.int_4x4_y & mask_y;
    lfm.int_4x4_uv = lfm.int_4x4_uv & mask_uv;
    if rows == 1 {
        lfm.above_uv[1] = lfm.above_uv[1] | lfm.above_uv[2];
        lfm.above_uv[2] = 0;
    } else if rows == 5 {
        let hi: u16 = lfm.above_uv[2] & 0xff00;
        lfm.above_uv[1] = lfm.above_uv[1] | hi;
        lfm.above_uv[2] = lfm.above_uv[2] & ~hi;
    }
}

fn vp9_lf_adjust_edge_cols(cols: i64, lfm: Vp9LfMask&) {
    let one64:    u64 = 1;
    let col_bits: u64 = (one64 << cols) - one64;
    let mask_y:   u64 = col_bits * 0x0101010101010101;
    let cu_bits = (1 << ((cols + 1) >> 1)) - 1;
    let cui_bits = (1 << (cols >> 1)) - 1;
    let mask_uv:     u16 = (cu_bits * 0x1111) as! u16;
    let mask_uv_int: u16 = (cui_bits * 0x1111) as! u16;
    for i in 3 {
        lfm.left_y[i] = lfm.left_y[i] & mask_y;
        lfm.above_y[i] = lfm.above_y[i] & mask_y;
        lfm.left_uv[i] = lfm.left_uv[i] & mask_uv;
        lfm.above_uv[i] = lfm.above_uv[i] & mask_uv;
    }
    lfm.int_4x4_y = lfm.int_4x4_y & mask_y;
    lfm.int_4x4_uv = lfm.int_4x4_uv & mask_uv_int;
    if cols == 1 {
        lfm.left_uv[1] = lfm.left_uv[1] | lfm.left_uv[2];
        lfm.left_uv[2] = 0;
    } else if cols == 5 {
        let hi: u16 = lfm.left_uv[2] & 0xcccc;
        lfm.left_uv[1] = lfm.left_uv[1] | hi;
        lfm.left_uv[2] = lfm.left_uv[2] & ~hi;
    }
}

fn vp9_adjust_mask(hdr: const Vp9FrameHeader&, mi_row: i64, mi_col: i64, lfm: Vp9LfMask&) {
    lfm.left_y[2] = lfm.left_y[2] | lfm.left_y[3];
    lfm.above_y[2] = lfm.above_y[2] | lfm.above_y[3];
    lfm.left_uv[2] = lfm.left_uv[2] | lfm.left_uv[3];
    lfm.above_uv[2] = lfm.above_uv[2] | lfm.above_uv[3];

    let lb_y: u64 = 0x1111111111111111;
    let ab_y: u64 = 0x000000ff000000ff;
    lfm.left_y[1] = lfm.left_y[1] | (lfm.left_y[0] & lb_y);
    lfm.left_y[0] = lfm.left_y[0] & ~lb_y;
    lfm.above_y[1] = lfm.above_y[1] | (lfm.above_y[0] & ab_y);
    lfm.above_y[0] = lfm.above_y[0] & ~ab_y;
    lfm.left_uv[1] = lfm.left_uv[1] | (lfm.left_uv[0] & 0x1111);
    lfm.left_uv[0] = lfm.left_uv[0] & ~0x1111;
    lfm.above_uv[1] = lfm.above_uv[1] | (lfm.above_uv[0] & 0x000f);
    lfm.above_uv[0] = lfm.above_uv[0] & ~0x000f;

    let rows: i64 = hdr.mi_rows;
    let cols: i64 = hdr.mi_cols;
    if mi_row + 8 > rows { vp9_lf_adjust_edge_rows(rows - mi_row, lfm); }
    if mi_col + 8 > cols { vp9_lf_adjust_edge_cols(cols - mi_col, lfm); }
    if mi_col == 0 {
        for i in 3 {
            lfm.left_y[i] = lfm.left_y[i] & 0xfefefefefefefefe;
            lfm.left_uv[i] = lfm.left_uv[i] & 0xeeee;
        }
    }
}

fn vp9_lf_filter_unit(
    buf:  u16[:],
    off:  i64,
    step: i64,
    adv:  i64,
    m16:  u32,
    m8:   u32,
    m4:   u32,
    m4i:  u32,
    lfi:  const Vp9LfInfo&,
    lvl:  i64,
    bd:   i32,
) {
    let li = lvl & 63;
    let shift: i32 = bd - 8;
    let mb = lfi.mblim[li] << shift;
    let lm = lfi.lim[li] << shift;
    let hv = lfi.hev_thr[li] << shift;
    if m16 != 0 {
        vp9_lf_edge_n(buf, off, step, adv, 16, mb, lm, hv, bd);
        return;
    }
    if m8 != 0 {
        vp9_lf_edge_n(buf, off, step, adv, 8, mb, lm, hv, bd);
    } else if m4 != 0 {
        vp9_lf_edge_n(buf, off, step, adv, 4, mb, lm, hv, bd);
    }
    if m4i != 0 { vp9_lf_edge_n(buf, off + 4 * step, step, adv, 4, mb, lm, hv, bd); }
}

fn vp9_lf_filter_row(
    buf:     u16[:],
    off:     i64,
    step:    i64,
    adv:     i64,
    n_units: i64,
    m16_in:  u32,
    m8_in:   u32,
    m4_in:   u32,
    m4i_in:  u32,
    lfi:     const Vp9LfInfo&,
    lfl:     const u8[:],
    lfl_off: i64,
    bd:      i32,
) {
    guard n_units >= 0 && lfl_off >= 0 && lfl_off + n_units <= lfl.len else { return; }
    var m16 = m16_in;
    var m8 = m8_in;
    var m4 = m4_in;
    var m4i = m4i_in;
    for c in n_units {
        if ((m16 | m8 | m4 | m4i) & 1) != 0 {
            let lvl: i64 = lfl[lfl_off + c];
            vp9_lf_filter_unit(buf, off + c * 8, step, adv, m16 & 1, m8 & 1, m4 & 1, m4i & 1, lfi, lvl, bd);
        }
        m16 = m16 >> 1;
        m8 = m8 >> 1;
        m4 = m4 >> 1;
        m4i = m4i >> 1;
    }
}

fn vp9_lf_plane_ss00(hdr: const Vp9FrameHeader&, lfi: const Vp9LfInfo&, lfm: const Vp9LfMask&, dst: u16[:], base: i64, stride: i64, mi_row: i64) {
    let rows: i64 = hdr.mi_rows;
    var m16 = lfm.left_y[2];
    var m8 = lfm.left_y[1];
    var m4 = lfm.left_y[0];
    var m4i = lfm.int_4x4_y;
    var r: i64 = 0;
    while r < 8 && mi_row + r < rows {
        let ro = base + r * 8 * stride;
        vp9_lf_filter_row(dst, ro, 1, stride, 8, (m16 & 0xff) as! u32, (m8 & 0xff) as! u32, (m4 & 0xff) as! u32, (m4i & 0xff) as! u32, lfi, lfm.lfl_y[..], r * 8, hdr.bit_depth);
        m16 = m16 >> 8; m8 = m8 >> 8; m4 = m4 >> 8; m4i = m4i >> 8;
        r += 1;
    }
    m16 = lfm.above_y[2];
    m8 = lfm.above_y[1];
    m4 = lfm.above_y[0];
    m4i = lfm.int_4x4_y;
    r = 0;
    while r < 8 && mi_row + r < rows {
        let ro = base + r * 8 * stride;
        let top_ok = mi_row + r > 0;
        let hm16 = if top_ok { (m16 & 0xff) as! u32 } else { 0 };
        let hm8 = if top_ok { (m8 & 0xff) as! u32 } else { 0 };
        let hm4 = if top_ok { (m4 & 0xff) as! u32 } else { 0 };
        vp9_lf_filter_row(dst, ro, stride, 1, 8, hm16, hm8, hm4, (m4i & 0xff) as! u32, lfi, lfm.lfl_y[..], r * 8, hdr.bit_depth);
        m16 = m16 >> 8; m8 = m8 >> 8; m4 = m4 >> 8; m4i = m4i >> 8;
        r += 1;
    }
}

fn vp9_lf_fill_lfl_uv(rows: i64, mi_row: i64, lfm: const Vp9LfMask&, lfl_uv: u8[:]) {
    guard lfl_uv.len >= 16 else { return; }
    for ry in 4 {
        if mi_row + ry * 2 >= rows { return; }
        for c in 4 { lfl_uv[ry * 4 + c] = lfm.lfl_y[ry * 16 + c * 2]; }
    }
}

fn vp9_lf_ss11_vert(
    rows:   i64,
    mi_row: i64,
    lfi:    const Vp9LfInfo&,
    lfm:    const Vp9LfMask&,
    lfl_uv: const u8[:],
    dst:    u16[:],
    base:   i64,
    stride: i64,
    bd:     i32,
) {
    var m16: u32 = lfm.left_uv[2];
    var m8:  u32 = lfm.left_uv[1];
    var m4:  u32 = lfm.left_uv[0];
    var m4i: u32 = lfm.int_4x4_uv;
    var r:   i64 = 0;
    while r < 8 && mi_row + r < rows {
        let ro = base + (r >> 1) * 8 * stride;
        vp9_lf_filter_row(dst, ro, 1, stride, 4, m16 & 15, m8 & 15, m4 & 15, m4i & 15, lfi, lfl_uv, r * 2, bd);
        m16 = m16 >> 4; m8 = m8 >> 4; m4 = m4 >> 4; m4i = m4i >> 4;
        r += 2;
    }
}

fn vp9_lf_ss11_horiz(
    rows:   i64,
    mi_row: i64,
    lfi:    const Vp9LfInfo&,
    lfm:    const Vp9LfMask&,
    lfl_uv: const u8[:],
    dst:    u16[:],
    base:   i64,
    stride: i64,
    bd:     i32,
) {
    var m16: u32 = lfm.above_uv[2];
    var m8:  u32 = lfm.above_uv[1];
    var m4:  u32 = lfm.above_uv[0];
    var m4i: u32 = lfm.int_4x4_uv;
    var r:   i64 = 0;
    while r < 8 && mi_row + r < rows {
        let ro = base + (r >> 1) * 8 * stride;
        let top_ok = mi_row + r > 0;
        let hm16 = if top_ok { m16 & 15 } else { 0 };
        let hm8 = if top_ok { m8 & 15 } else { 0 };
        let hm4 = if top_ok { m4 & 15 } else { 0 };
        let hm4i = if mi_row + r == rows - 1 { 0 } else { m4i & 15 };
        vp9_lf_filter_row(dst, ro, stride, 1, 4, hm16, hm8, hm4, hm4i, lfi, lfl_uv, r * 2, bd);
        m16 = m16 >> 4; m8 = m8 >> 4; m4 = m4 >> 4; m4i = m4i >> 4;
        r += 2;
    }
}

fn vp9_lf_plane_ss11(hdr: const Vp9FrameHeader&, lfi: const Vp9LfInfo&, lfm: const Vp9LfMask&, dst: u16[:], base: i64, stride: i64, mi_row: i64) {
    let rows: i64 = hdr.mi_rows;
    var lfl_uv: u8[16] = [0; 16];
    vp9_lf_fill_lfl_uv(rows, mi_row, lfm, lfl_uv[..]);
    vp9_lf_ss11_vert(rows, mi_row, lfi, lfm, lfl_uv[..], dst, base, stride, hdr.bit_depth);
    vp9_lf_ss11_horiz(rows, mi_row, lfi, lfm, lfl_uv[..], dst, base, stride, hdr.bit_depth);
}

fn vp9_lf_non420_large(
    tx_size: i32,
    cu:      u32,
    cx:      i64,
    ru:      i64,
    r:       i64,
    skip_c:  bool,
    skip_r:  bool,
    sb_4_c:  bool,
    sb_4_r:  bool,
    m16_c:   u32&,
    m8_c:    u32&,
    m16_r:   u32[:],
    m8_r:    u32[:],
) {
    guard r >= 0 && r < m16_r.len && r < m8_r.len else { return; }
    let mask_align: i64 = if tx_size == VP9_TX_32X32 { 3 } else { 1 };
    if !skip_c && (cx & mask_align) == 0 {
        if !sb_4_c { m16_c = m16_c | cu; } else { m8_c = m8_c | cu; }
    }
    if !skip_r && (ru & mask_align) == 0 {
        if !sb_4_r { m16_r[r] = m16_r[r] | cu; } else { m8_r[r] = m8_r[r] | cu; }
    }
}

fn vp9_lf_non420_small(
    tx_size:   i32,
    cu:        u32,
    cx:        i64,
    ru:        i64,
    r:         i64,
    skip_this: bool,
    skip_c:    bool,
    skip_r:    bool,
    sb_4_c:    bool,
    m8_c:      u32&,
    m4_c:      u32&,
    m8_r:      u32[:],
    m4_r:      u32[:],
    m4i_r:     u32[:],
) {
    guard r >= 0 && r < m8_r.len && r < m4_r.len && r < m4i_r.len else { return; }
    if !skip_c {
        if tx_size == VP9_TX_8X8 || (cx & 3) == 0 { m8_c = m8_c | cu; } else { m4_c = m4_c | cu; }
    }
    if !skip_r {
        if tx_size == VP9_TX_8X8 || (ru & 3) == 0 { m8_r[r] = m8_r[r] | cu; } else { m4_r[r] = m4_r[r] | cu; }
    }
    if !skip_this && tx_size == VP9_TX_4X4 && !sb_4_c { m4i_r[r] = m4i_r[r] | cu; }
}

fn vp9_lf_non420_cell(
    hdr:    const Vp9FrameHeader&,
    lfi:    const Vp9LfInfo&,
    mi:     const Vp9ModeInfo&,
    r:      i64,
    c:      i64,
    mi_row: i64,
    mi_col: i64,
    m16_c:  u32&,
    m8_c:   u32&,
    m4_c:   u32&,
    m16_r:  u32[:],
    m8_r:   u32[:],
    m4_r:   u32[:],
    m4i_r:  u32[:],
    lfl:    u8[:],
) {
    let ss_x: i64 = hdr.subsampling_x;
    let ss_y: i64 = hdr.subsampling_y;
    guard r >= 0 && r < 8 && c >= 0 && c < 8 && lfl.len >= 64 else { return; }
    let cx = c >> ss_x;
    let ru = r >> ss_y;
    let lvl = vp9_get_lf_level(lfi, mi);
    lfl[(r << 3) + cx] = lvl as! u8;
    if lvl == 0 { return; }
    let bsize = mi.sb_type;
    guard bsize >= 0 && bsize < 13 else { return; }
    let tx_size = vp9_uv_tx_size(bsize, mi.tx_size, hdr.subsampling_x, hdr.subsampling_y);
    let skip_this = mi.skip != 0 && vp9_is_inter_mi(mi);
    let skip_c = skip_this && VP9_NUM_8X8_W[bsize] > 1 && (c & (VP9_NUM_8X8_W[bsize] - 1)) != 0;
    let skip_r = skip_this && VP9_NUM_8X8_H[bsize] > 1 && (r & (VP9_NUM_8X8_H[bsize] - 1)) != 0;
    let sb_4_c = ss_x != 0 && mi_col + c == hdr.mi_cols - 1;
    let sb_4_r = ss_y != 0 && mi_row + r == hdr.mi_rows - 1;
    let cu: u32 = 1 << cx;
    if tx_size >= VP9_TX_16X16 {
        vp9_lf_non420_large(tx_size, cu, cx, ru, r, skip_c, skip_r, sb_4_c, sb_4_r, m16_c, m8_c, m16_r, m8_r);
    } else {
        vp9_lf_non420_small(tx_size, cu, cx, ru, r, skip_this, skip_c, skip_r, sb_4_c, m8_c, m4_c, m8_r, m4_r, m4i_r);
    }
}

fn vp9_lf_non420_horiz_row(
    hdr:    const Vp9FrameHeader&,
    lfi:    const Vp9LfInfo&,
    dst:    u16[:],
    base:   i64,
    stride: i64,
    mi_row: i64,
    r:      i64,
    n_u:    i64,
    m16_r:  const u32[:],
    m8_r:   const u32[:],
    m4_r:   const u32[:],
    m4i_r:  const u32[:],
    lfl:    const u8[:],
) {
    guard r >= 0 && r < 8 && r < m16_r.len && r < m8_r.len && r < m4_r.len && r < m4i_r.len else { return; }
    let ro = base + (r >> hdr.subsampling_y) * 8 * stride;
    let top_ok = mi_row + r > 0;
    let skip_4r = hdr.subsampling_y != 0 && mi_row + r == hdr.mi_rows - 1;
    let hm16 = if top_ok { m16_r[r] } else { 0 };
    let hm8 = if top_ok { m8_r[r] } else { 0 };
    let hm4 = if top_ok { m4_r[r] } else { 0 };
    let hm4i = if skip_4r { 0 } else { m4i_r[r] };
    vp9_lf_filter_row(dst, ro, stride, 1, n_u, hm16, hm8, hm4, hm4i, lfi, lfl, r << 3, hdr.bit_depth);
}

fn vp9_lf_non420_horiz(
    hdr:    const Vp9FrameHeader&,
    lfi:    const Vp9LfInfo&,
    dst:    u16[:],
    base:   i64,
    stride: i64,
    mi_row: i64,
    m16_r:  const u32[:],
    m8_r:   const u32[:],
    m4_r:   const u32[:],
    m4i_r:  const u32[:],
    lfl:    const u8[:],
) {
    let r_step: i64 = 1 << hdr.subsampling_y;
    let n_u = 8 >> hdr.subsampling_x;
    var r: i64 = 0;
    while r < 8 && mi_row + r < hdr.mi_rows {
        vp9_lf_non420_horiz_row(hdr, lfi, dst, base, stride, mi_row, r, n_u, m16_r, m8_r, m4_r, m4i_r, lfl);
        r += r_step;
    }
}

fn vp9_lf_plane_non420(
    hdr:       const Vp9FrameHeader&,
    lfi:       const Vp9LfInfo&,
    mi_grid:   const i32[:],
    mi_stride: i64,
    mi_pool:   const Vp9ModeInfo[:],
    dst:       u16[:],
    base:      i64,
    stride:    i64,
    mi_row:    i64,
    mi_col:    i64,
) {
    let ss_x:   i64 = hdr.subsampling_x;
    let ss_y:   i64 = hdr.subsampling_y;
    let r_step: i64 = 1 << ss_y;
    let c_step: i64 = 1 << ss_x;
    let rows:   i64 = hdr.mi_rows;
    let cols:   i64 = hdr.mi_cols;
    let n_u = 8 >> ss_x;
    var m16_r: u32[8] = [0; 8];
    var m8_r:  u32[8] = [0; 8];
    var m4_r:  u32[8] = [0; 8];
    var m4i_r: u32[8] = [0; 8];
    var lfl:   u8[64] = [0; 64];
    let border: u32 = if mi_col == 0 { 0xfffffffe } else { 0xffffffff };
    var r: i64 = 0;
    while r < 8 && mi_row + r < rows {
        var m16_c: u32 = 0;
        var m8_c:  u32 = 0;
        var m4_c:  u32 = 0;
        var c:     i64 = 0;
        while c < 8 && mi_col + c < cols {
            let mi = vp9_lf_mi_at(mi_grid, mi_stride, mi_pool, mi_row + r, mi_col + c);
            vp9_lf_non420_cell(hdr, lfi, mi, r, c, mi_row, mi_col, m16_c, m8_c, m4_c, m16_r[..], m8_r[..], m4_r[..], m4i_r[..], lfl[..]);
            c += c_step;
        }
        let ro = base + (r >> ss_y) * 8 * stride;
        vp9_lf_filter_row(dst, ro, 1, stride, n_u, m16_c & border, m8_c & border, m4_c & border, m4i_r[r & 7], lfi, lfl[..], r << 3, hdr.bit_depth);
        r += r_step;
    }
    vp9_lf_non420_horiz(hdr, lfi, dst, base, stride, mi_row, m16_r[..], m8_r[..], m4_r[..], m4i_r[..], lfl[..]);
}

checkfree inline fn vp9_lf_pack_u64_to_u16(dst: u16[:], idx: i64, v: u64) {
    let base = idx * 4;
    guard base >= 0 && dst.len >= 4 && base <= dst.len - 4 else { return; }
    dst[base] = (v & 0xffff) as! u16;
    dst[base + 1] = ((v >> 16) & 0xffff) as! u16;
    dst[base + 2] = ((v >> 32) & 0xffff) as! u16;
    dst[base + 3] = ((v >> 48) & 0xffff) as! u16;
}

fn vp9_pack_lf_mask_u16(dst: u16[:], base: i64, lfm: const Vp9LfMask&) {
    for i in 3 {
        vp9_lf_pack_u64_to_u16(dst, base + i, lfm.left_y[i]);
        vp9_lf_pack_u64_to_u16(dst, base + 3 + i, lfm.above_y[i]);
    }
    vp9_lf_pack_u64_to_u16(dst, base + 6, lfm.int_4x4_y);
    let l0:   u64 = lfm.left_uv[0];
    let l1:   u64 = lfm.left_uv[1];
    let l2:   u64 = lfm.left_uv[2];
    let a0:   u64 = lfm.above_uv[0];
    let a1:   u64 = lfm.above_uv[1];
    let a2:   u64 = lfm.above_uv[2];
    let i4uv: u64 = lfm.int_4x4_uv;
    vp9_lf_pack_u64_to_u16(dst, base + 7, l0 | (l1 << 16) | (l2 << 32));
    vp9_lf_pack_u64_to_u16(dst, base + 8, a0 | (a1 << 16) | (a2 << 32));
    vp9_lf_pack_u64_to_u16(dst, base + 9, i4uv);
    let lfl_off = (base + 10) * 4;
    guard lfl_off >= 0 && lfl_off + 32 <= dst.len else { return; }
    for i in 32 {
        let lo = lfm.lfl_y[i * 2] as! u16;
        let hi = lfm.lfl_y[i * 2 + 1] as! u16;
        dst[lfl_off + i] = lo | (hi << 8);
    }
}

fn vp9_loop_filter_frame_u16(
    hdr:       const Vp9FrameHeader&,
    lfi:       Vp9LfInfo&,
    mi_grid:   const i32[:],
    mi_stride: i64,
    mi_pool:   const Vp9ModeInfo[:],
    y_buf:     u16[:],
    y_stride:  i64,
    u_buf:     u16[:],
    v_buf:     u16[:],
    uv_stride: i64,
) {
    if hdr.lf.filter_level == 0 { return; }
    vp9_lf_frame_init(lfi, hdr);
    var lfm = Vp9LfMask { .. };
    var mi_row: i64 = 0;
    while mi_row < hdr.mi_rows {
        var mi_col: i64 = 0;
        while mi_col < hdr.mi_cols {
            vp9_setup_mask_sb(hdr, lfi, mi_grid, mi_stride, mi_pool, mi_row, mi_col, lfm);
            vp9_adjust_mask(hdr, mi_row, mi_col, lfm);
            let y_off = (mi_row << 3) * y_stride + (mi_col << 3);
            vp9_lf_plane_ss00(hdr, lfi, lfm, y_buf, y_off, y_stride, mi_row);
            let uv_r = (mi_row << 3) >> hdr.subsampling_y;
            let uv_c = (mi_col << 3) >> hdr.subsampling_x;
            let uv_off = uv_r * uv_stride + uv_c;
            if hdr.subsampling_x == 1 && hdr.subsampling_y == 1 {
                vp9_lf_plane_ss11(hdr, lfi, lfm, u_buf, uv_off, uv_stride, mi_row);
                vp9_lf_plane_ss11(hdr, lfi, lfm, v_buf, uv_off, uv_stride, mi_row);
            } else if hdr.subsampling_x == 0 && hdr.subsampling_y == 0 {
                vp9_lf_plane_ss00(hdr, lfi, lfm, u_buf, uv_off, uv_stride, mi_row);
                vp9_lf_plane_ss00(hdr, lfi, lfm, v_buf, uv_off, uv_stride, mi_row);
            } else {
                vp9_lf_plane_non420(hdr, lfi, mi_grid, mi_stride, mi_pool, u_buf, uv_off, uv_stride, mi_row, mi_col);
                vp9_lf_plane_non420(hdr, lfi, mi_grid, mi_stride, mi_pool, v_buf, uv_off, uv_stride, mi_row, mi_col);
            }
            mi_col += 8;
        }
        mi_row += 8;
    }
}

fn vp9_lf_filter_unit_u8(
    buf:  u8[:],
    off:  i64,
    step: i64,
    adv:  i64,
    m16:  u32,
    m8:   u32,
    m4:   u32,
    m4i:  u32,
    lfi:  const Vp9LfInfo&,
    lvl:  i64,
) {
    let li = lvl & 63;
    let mb = lfi.mblim[li];
    let lm = lfi.lim[li];
    let hv = lfi.hev_thr[li];
    if m16 != 0 {
        vp9_lf_edge_n_u8(buf, off, step, adv, 16, mb, lm, hv);
        return;
    }
    if m8 != 0 {
        vp9_lf_edge_n_u8(buf, off, step, adv, 8, mb, lm, hv);
    } else if m4 != 0 {
        vp9_lf_edge_n_u8(buf, off, step, adv, 4, mb, lm, hv);
    }
    if m4i != 0 { vp9_lf_edge_n_u8(buf, off + 4 * step, step, adv, 4, mb, lm, hv); }
}

fn vp9_lf_filter_row_u8(
    buf:     u8[:],
    off:     i64,
    step:    i64,
    adv:     i64,
    n_units: i64,
    m16_in:  u32,
    m8_in:   u32,
    m4_in:   u32,
    m4i_in:  u32,
    lfi:     const Vp9LfInfo&,
    lfl:     const u8[:],
    lfl_off: i64,
) {
    guard n_units >= 0 && lfl_off >= 0 && lfl_off + n_units <= lfl.len else { return; }
    var m16 = m16_in;
    var m8 = m8_in;
    var m4 = m4_in;
    var m4i = m4i_in;
    for c in n_units {
        if ((m16 | m8 | m4 | m4i) & 1) != 0 {
            let lvl: i64 = lfl[lfl_off + c];
            vp9_lf_filter_unit_u8(buf, off + c * 8, step, adv, m16 & 1, m8 & 1, m4 & 1, m4i & 1, lfi, lvl);
        }
        m16 = m16 >> 1;
        m8 = m8 >> 1;
        m4 = m4 >> 1;
        m4i = m4i >> 1;
    }
}

fn vp9_lf_plane_ss00_u8(hdr: const Vp9FrameHeader&, lfi: const Vp9LfInfo&, lfm: const Vp9LfMask&, dst: u8[:], base: i64, stride: i64, mi_row: i64) {
    let rows: i64 = hdr.mi_rows;
    var m16 = lfm.left_y[2];
    var m8 = lfm.left_y[1];
    var m4 = lfm.left_y[0];
    var m4i = lfm.int_4x4_y;
    var r: i64 = 0;
    while r < 8 && mi_row + r < rows {
        let ro = base + r * 8 * stride;
        vp9_lf_filter_row_u8(dst, ro, 1, stride, 8, (m16 & 0xff) as! u32, (m8 & 0xff) as! u32, (m4 & 0xff) as! u32, (m4i & 0xff) as! u32, lfi, lfm.lfl_y[..], r * 8);
        m16 = m16 >> 8; m8 = m8 >> 8; m4 = m4 >> 8; m4i = m4i >> 8;
        r += 1;
    }
    m16 = lfm.above_y[2];
    m8 = lfm.above_y[1];
    m4 = lfm.above_y[0];
    m4i = lfm.int_4x4_y;
    r = 0;
    while r < 8 && mi_row + r < rows {
        let ro = base + r * 8 * stride;
        let top_ok = mi_row + r > 0;
        let hm16 = if top_ok { (m16 & 0xff) as! u32 } else { 0 };
        let hm8 = if top_ok { (m8 & 0xff) as! u32 } else { 0 };
        let hm4 = if top_ok { (m4 & 0xff) as! u32 } else { 0 };
        vp9_lf_filter_row_u8(dst, ro, stride, 1, 8, hm16, hm8, hm4, (m4i & 0xff) as! u32, lfi, lfm.lfl_y[..], r * 8);
        m16 = m16 >> 8; m8 = m8 >> 8; m4 = m4 >> 8; m4i = m4i >> 8;
        r += 1;
    }
}

fn vp9_lf_ss11_vert_u8(
    rows:   i64,
    mi_row: i64,
    lfi:    const Vp9LfInfo&,
    lfm:    const Vp9LfMask&,
    lfl_uv: const u8[:],
    dst:    u8[:],
    base:   i64,
    stride: i64,
) {
    var m16: u32 = lfm.left_uv[2];
    var m8:  u32 = lfm.left_uv[1];
    var m4:  u32 = lfm.left_uv[0];
    var m4i: u32 = lfm.int_4x4_uv;
    var r:   i64 = 0;
    while r < 8 && mi_row + r < rows {
        let ro = base + (r >> 1) * 8 * stride;
        vp9_lf_filter_row_u8(dst, ro, 1, stride, 4, m16 & 15, m8 & 15, m4 & 15, m4i & 15, lfi, lfl_uv, r * 2);
        m16 = m16 >> 4; m8 = m8 >> 4; m4 = m4 >> 4; m4i = m4i >> 4;
        r += 2;
    }
}

fn vp9_lf_ss11_horiz_u8(
    rows:   i64,
    mi_row: i64,
    lfi:    const Vp9LfInfo&,
    lfm:    const Vp9LfMask&,
    lfl_uv: const u8[:],
    dst:    u8[:],
    base:   i64,
    stride: i64,
) {
    var m16: u32 = lfm.above_uv[2];
    var m8:  u32 = lfm.above_uv[1];
    var m4:  u32 = lfm.above_uv[0];
    var m4i: u32 = lfm.int_4x4_uv;
    var r:   i64 = 0;
    while r < 8 && mi_row + r < rows {
        let ro = base + (r >> 1) * 8 * stride;
        let top_ok = mi_row + r > 0;
        let hm16 = if top_ok { m16 & 15 } else { 0 };
        let hm8 = if top_ok { m8 & 15 } else { 0 };
        let hm4 = if top_ok { m4 & 15 } else { 0 };
        let hm4i = if mi_row + r == rows - 1 { 0 } else { m4i & 15 };
        vp9_lf_filter_row_u8(dst, ro, stride, 1, 4, hm16, hm8, hm4, hm4i, lfi, lfl_uv, r * 2);
        m16 = m16 >> 4; m8 = m8 >> 4; m4 = m4 >> 4; m4i = m4i >> 4;
        r += 2;
    }
}

fn vp9_lf_plane_ss11_u8(hdr: const Vp9FrameHeader&, lfi: const Vp9LfInfo&, lfm: const Vp9LfMask&, dst: u8[:], base: i64, stride: i64, mi_row: i64) {
    let rows: i64 = hdr.mi_rows;
    var lfl_uv: u8[16] = [0; 16];
    vp9_lf_fill_lfl_uv(rows, mi_row, lfm, lfl_uv[..]);
    vp9_lf_ss11_vert_u8(rows, mi_row, lfi, lfm, lfl_uv[..], dst, base, stride);
    vp9_lf_ss11_horiz_u8(rows, mi_row, lfi, lfm, lfl_uv[..], dst, base, stride);
}

fn vp9_lf_non420_horiz_row_u8(
    hdr:    const Vp9FrameHeader&,
    lfi:    const Vp9LfInfo&,
    dst:    u8[:],
    base:   i64,
    stride: i64,
    mi_row: i64,
    rh:     i64,
    n_u:    i64,
    m16_r:  const u32[:],
    m8_r:   const u32[:],
    m4_r:   const u32[:],
    m4i_r:  const u32[:],
    lfl:    const u8[:],
) {
    guard rh >= 0 && rh < 8 && rh < m16_r.len && rh < m8_r.len && rh < m4_r.len && rh < m4i_r.len else { return; }
    let ro = base + (rh >> hdr.subsampling_y) * 8 * stride;
    let top_ok = mi_row + rh > 0;
    let skip_4r = hdr.subsampling_y != 0 && mi_row + rh == hdr.mi_rows - 1;
    let hm16 = if top_ok { m16_r[rh] } else { 0 };
    let hm8 = if top_ok { m8_r[rh] } else { 0 };
    let hm4 = if top_ok { m4_r[rh] } else { 0 };
    let hm4i = if skip_4r { 0 } else { m4i_r[rh] };
    vp9_lf_filter_row_u8(dst, ro, stride, 1, n_u, hm16, hm8, hm4, hm4i, lfi, lfl, rh << 3);
}

fn vp9_lf_non420_horiz_u8(
    hdr:    const Vp9FrameHeader&,
    lfi:    const Vp9LfInfo&,
    dst:    u8[:],
    base:   i64,
    stride: i64,
    mi_row: i64,
    m16_r:  const u32[:],
    m8_r:   const u32[:],
    m4_r:   const u32[:],
    m4i_r:  const u32[:],
    lfl:    const u8[:],
) {
    let r_step: i64 = 1 << hdr.subsampling_y;
    let n_u = 8 >> hdr.subsampling_x;
    var rh: i64 = 0;
    while rh < 8 && mi_row + rh < hdr.mi_rows {
        vp9_lf_non420_horiz_row_u8(hdr, lfi, dst, base, stride, mi_row, rh, n_u, m16_r, m8_r, m4_r, m4i_r, lfl);
        rh += r_step;
    }
}

fn vp9_lf_plane_non420_u8(
    hdr:       const Vp9FrameHeader&,
    lfi:       const Vp9LfInfo&,
    mi_grid:   const i32[:],
    mi_stride: i64,
    mi_pool:   const Vp9ModeInfo[:],
    dst:       u8[:],
    base:      i64,
    stride:    i64,
    mi_row:    i64,
    mi_col:    i64,
) {
    let ss_x:   i64 = hdr.subsampling_x;
    let ss_y:   i64 = hdr.subsampling_y;
    let r_step: i64 = 1 << ss_y;
    let c_step: i64 = 1 << ss_x;
    let rows:   i64 = hdr.mi_rows;
    let cols:   i64 = hdr.mi_cols;
    let n_u = 8 >> ss_x;
    var m16_r: u32[8] = [0; 8];
    var m8_r:  u32[8] = [0; 8];
    var m4_r:  u32[8] = [0; 8];
    var m4i_r: u32[8] = [0; 8];
    var lfl:   u8[64] = [0; 64];
    let border: u32 = if mi_col == 0 { 0xfffffffe } else { 0xffffffff };
    var r: i64 = 0;
    while r < 8 && mi_row + r < rows {
        var m16_c: u32 = 0;
        var m8_c:  u32 = 0;
        var m4_c:  u32 = 0;
        var c:     i64 = 0;
        while c < 8 && mi_col + c < cols {
            let mi = vp9_lf_mi_at(mi_grid, mi_stride, mi_pool, mi_row + r, mi_col + c);
            vp9_lf_non420_cell(hdr, lfi, mi, r, c, mi_row, mi_col, m16_c, m8_c, m4_c, m16_r[..], m8_r[..], m4_r[..], m4i_r[..], lfl[..]);
            c += c_step;
        }
        let ro = base + (r >> ss_y) * 8 * stride;
        vp9_lf_filter_row_u8(dst, ro, 1, stride, n_u, m16_c & border, m8_c & border, m4_c & border, m4i_r[r & 7], lfi, lfl[..], r << 3);
        r += r_step;
    }
    vp9_lf_non420_horiz_u8(hdr, lfi, dst, base, stride, mi_row, m16_r[..], m8_r[..], m4_r[..], m4i_r[..], lfl[..]);
}

// Native 8-bit `u8[:]` loopfilter (Profile 0/1 fast path & unit tests).
fn vp9_loop_filter_frame(
    hdr:       const Vp9FrameHeader&,
    lfi:       Vp9LfInfo&,
    mi_grid:   const i32[:],
    mi_stride: i64,
    mi_pool:   const Vp9ModeInfo[:],
    y_buf:     u8[:],
    y_stride:  i64,
    u_buf:     u8[:],
    v_buf:     u8[:],
    uv_stride: i64,
) {
    if hdr.lf.filter_level == 0 { return; }
    vp9_lf_frame_init(lfi, hdr);
    var lfm = Vp9LfMask { .. };
    var mi_row: i64 = 0;
    while mi_row < hdr.mi_rows {
        var mi_col: i64 = 0;
        while mi_col < hdr.mi_cols {
            vp9_setup_mask_sb(hdr, lfi, mi_grid, mi_stride, mi_pool, mi_row, mi_col, lfm);
            vp9_adjust_mask(hdr, mi_row, mi_col, lfm);
            let y_off = (mi_row << 3) * y_stride + (mi_col << 3);
            vp9_lf_plane_ss00_u8(hdr, lfi, lfm, y_buf, y_off, y_stride, mi_row);
            let uv_r = (mi_row << 3) >> hdr.subsampling_y;
            let uv_c = (mi_col << 3) >> hdr.subsampling_x;
            let uv_off = uv_r * uv_stride + uv_c;
            if hdr.subsampling_x == 1 && hdr.subsampling_y == 1 {
                vp9_lf_plane_ss11_u8(hdr, lfi, lfm, u_buf, uv_off, uv_stride, mi_row);
                vp9_lf_plane_ss11_u8(hdr, lfi, lfm, v_buf, uv_off, uv_stride, mi_row);
            } else if hdr.subsampling_x == 0 && hdr.subsampling_y == 0 {
                vp9_lf_plane_ss00_u8(hdr, lfi, lfm, u_buf, uv_off, uv_stride, mi_row);
                vp9_lf_plane_ss00_u8(hdr, lfi, lfm, v_buf, uv_off, uv_stride, mi_row);
            } else {
                vp9_lf_plane_non420_u8(hdr, lfi, mi_grid, mi_stride, mi_pool, u_buf, uv_off, uv_stride, mi_row, mi_col);
                vp9_lf_plane_non420_u8(hdr, lfi, mi_grid, mi_stride, mi_pool, v_buf, uv_off, uv_stride, mi_row, mi_col);
            }
            mi_col += 8;
        }
        mi_row += 8;
    }
}
