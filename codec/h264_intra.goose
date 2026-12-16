// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 8.3 Spatial Intra Prediction:
// - Intra_4x4 / Intra_8x8 modes 0..8 (Vertical, Horizontal, DC, DDL, DDR, VR, HD, VL, HU)
// - Intra_16x16 modes 0..3 (Vertical, Horizontal, DC, Plane)
// - Intra_Chroma 8x8 modes 0..3 (DC, Horizontal, Vertical, Plane) for 4:2:0.
namespace kometa_video;

extern fn ktv_h264_pred_intra4x4(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  i32,
    avail_l:  i32,
    avail_tl: i32,
    avail_tr: i32,
) -> i32 = "ktv_h264_pred_intra4x4";

extern fn ktv_h264_pred_intra8x8(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  i32,
    avail_l:  i32,
    avail_tl: i32,
    avail_tr: i32,
) -> i32 = "ktv_h264_pred_intra8x8";

extern fn ktv_h264_pred_intra16x16(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  i32,
    avail_l:  i32,
    avail_tl: i32,
) -> i32 = "ktv_h264_pred_intra16x16";

extern fn ktv_h264_pred_chroma8x8(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  i32,
    avail_l:  i32,
    avail_tl: i32,
) -> i32 = "ktv_h264_pred_chroma8x8";

// Intra_4x4 / Intra_8x8 / Intra_16x16 / Intra_Chroma prediction mode constants (Tables 8-2..8-5).
const H264_I4X4_V:   i32 = 0;
const H264_I4X4_H:   i32 = 1;
const H264_I4X4_DC:  i32 = 2;
const H264_I4X4_DDL: i32 = 3;
const H264_I4X4_DDR: i32 = 4;
const H264_I4X4_VR:  i32 = 5;
const H264_I4X4_HD:  i32 = 6;
const H264_I4X4_VL:  i32 = 7;
const H264_I4X4_HU:  i32 = 8;

const H264_I8X8_V:   i32 = 0;
const H264_I8X8_H:   i32 = 1;
const H264_I8X8_DC:  i32 = 2;
const H264_I8X8_DDL: i32 = 3;
const H264_I8X8_DDR: i32 = 4;
const H264_I8X8_VR:  i32 = 5;
const H264_I8X8_HD:  i32 = 6;
const H264_I8X8_VL:  i32 = 7;
const H264_I8X8_HU:  i32 = 8;

const H264_I16_V:     i32 = 0;
const H264_I16_H:     i32 = 1;
const H264_I16_DC:    i32 = 2;
const H264_I16_PLANE: i32 = 3;

const H264_CHROMA_DC:    i32 = 0;
const H264_CHROMA_H:     i32 = 1;
const H264_CHROMA_V:     i32 = 2;
const H264_CHROMA_PLANE: i32 = 3;

checkfree fn h264_fill_rect(plane: u8[:], off: i64, stride: i64, w: i64, h: i64, val: u8) {
    guard w > 0 && h > 0 && stride >= w && off >= 0 && off + (h - 1) * stride + w <= plane.len else { return; }
    for r in h {
        let ro = off + r * stride;
        let re = ro + w;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        fill(plane[ro..re], val);
    }
}

checkfree fn h264_load_neighbors_top(
    plane:   const u8[:],
    off:     i64,
    stride:  i64,
    n:       i64,
    avail_t: bool,
    top:     u8[:],
) {
    guard n >= 0 && top.len >= n else { return; }
    fill(top[..n], 128);
    guard avail_t && stride >= 0 && off >= stride else { return; }
    let src_off = off - stride;
    let src_end = src_off + n;
    guard src_off >= 0 && src_off <= src_end && src_end <= plane.len else { return; }
    top[..n].move_from(plane[src_off..src_end]);
}

checkfree fn h264_load_neighbors_left(
    plane:   const u8[:],
    off:     i64,
    stride:  i64,
    n:       i64,
    avail_l: bool,
    left:    u8[:],
) {
    guard n >= 0 && left.len >= n else { return; }
    fill(left[..n], 128);
    guard avail_l && stride > 0 && off >= 1 && off + (n - 1) * stride - 1 < plane.len else { return; }
    for i in n {
        let idx = off + i * stride - 1;
        guard idx >= 0 && idx < plane.len else { return; }
        left[i] = plane[idx];
    }
}

checkfree fn h264_load_tl(plane: const u8[:], off: i64, stride: i64, avail_tl: bool) -> u8 {
    let idx = off - stride - 1;
    if !avail_tl || idx < 0 || idx >= plane.len { return 128; }
    return plane[idx];
}

// Returns Most Probable Mode (Section 8.3.1.1) for Intra_4x4 block.
// Neighbor modes should be `2` (DC) for non-Intra_4x4 macroblocks; if either neighbor is unavailable, returns `2`.
inline fn h264_intra4x4_mpm(avail_a: bool, mode_a: i32, avail_b: bool, mode_b: i32) -> i32 {
    if !avail_a || !avail_b { return H264_I4X4_DC; }
    return if mode_a < mode_b { mode_a } else { mode_b };
}

// Returns whether the top-right 4x4 neighbors are decoded and available for `blk_idx` (0..15).
inline fn h264_intra4x4_avail_tr(blk_idx: i64, avail_top_mb: bool, avail_top_right_mb: bool) -> bool {
    if blk_idx == 0 || blk_idx == 1 || blk_idx == 4 { return avail_top_mb; }
    if blk_idx == 5 { return avail_top_right_mb; }
    if blk_idx == 3 || blk_idx == 7 || blk_idx == 11 || blk_idx == 13 || blk_idx == 15 { return false; }
    return true;
}

// Returns whether the top-right 8x8 neighbors are decoded and available for `blk8` (0..3).
inline fn h264_intra8x8_avail_tr(blk8: i64, avail_top_mb: bool, avail_top_right_mb: bool) -> bool {
    if blk8 == 0 { return avail_top_mb; }
    if blk8 == 1 { return avail_top_right_mb; }
    if blk8 == 2 { return true; }
    return false;
}

inline fn h264_pred_rect_ok(plane_len: i64, off: i64, stride: i64, n: i64) -> bool {
    return stride >= n && off >= 0 && off + (n - 1) * stride + n <= plane_len;
}

inline fn h264_pred_dst_ok(plane_len: i64, off: i64, stride: i64, n: i64) -> bool {
    return (n == 4 || n == 8) && h264_pred_rect_ok(plane_len, off, stride, n);
}

checkfree fn h264_pred_ddl(plane: u8[:], off: i64, stride: i64, n: i64, t: const u8[:]) {
    guard (n == 4 || n == 8) && t.len >= 2 * n && h264_pred_dst_ok(plane.len, off, stride, n) else { return; }
    var d: u8[15] = [128; 15];
    let lim = 2 * n - 2;
    guard lim >= 0 && lim < 15 && lim + 1 < t.len && lim < t.len else { return; }
    for k in lim {
        guard k + 2 < t.len && k + 1 < t.len && k < t.len else { return; }
        d[k] = avg3_u8(t[k], t[k + 1], t[k + 2]);
    }
    d[lim] = avg3_u8(t[lim], t[lim + 1], t[lim + 1]);
    for y in n {
        let ro = off + y * stride;
        let re = ro + n;
        let d_end = y + n;
        guard ro >= 0 && ro <= re && re <= plane.len && y <= d_end && d_end <= 15 else { return; }
        plane[ro..re].move_from(d[y..d_end]);
    }
}

checkfree fn h264_pred_vl_tables(t: const u8[:], n: i64, ev: u8[:], od: u8[:]) {
    guard n >= 4 && n <= 8 && t.len >= 2 * n && ev.len >= 11 && od.len >= 11 else { return; }
    let cnt: i64 = if n == 4 { 5 } else { 11 };
    guard cnt <= 11 && cnt + 2 <= t.len else { return; }
    for k in cnt {
        ev[k] = avg2_u8(t[k], t[k + 1]);
        od[k] = avg3_u8(t[k], t[k + 1], t[k + 2]);
    }
}

checkfree fn h264_pred_vl(plane: u8[:], off: i64, stride: i64, n: i64, t: const u8[:]) {
    guard (n == 4 || n == 8) && t.len >= 2 * n && h264_pred_dst_ok(plane.len, off, stride, n) else { return; }
    var ev: u8[11] = [128; 11];
    var od: u8[11] = [128; 11];
    h264_pred_vl_tables(t, n, ev[..], od[..]);
    for y in n {
        let ro = off + y * stride;
        let re = ro + n;
        let hy = y >> 1;
        let h_end = hy + n;
        guard ro >= 0 && ro <= re && re <= plane.len && hy >= 0 && hy <= h_end && h_end <= 11 else { return; }
        if (y & 1) != 0 {
            plane[ro..re].move_from(od[hy..h_end]);
        } else {
            plane[ro..re].move_from(ev[hy..h_end]);
        }
    }
}

checkfree inline fn h264_vr_px(seq: const u8[:], n: i64, z: i64) -> u8 {
    guard n >= 4 && n <= 8 && (n == 4 || n == 8) && seq.len >= 2 * n else { return 128; }
    if z >= 0 && (z & 1) == 0 {
        let k = n - 1 + (z >> 1);
        guard k >= 0 && k + 1 < seq.len && k < seq.len else { return 128; }
        return avg2_u8(seq[k], seq[k + 1]);
    }
    let k = if z < 0 { z + n } else { (z + 2 * n - 1) >> 1 };
    guard k >= 1 && k + 1 < seq.len && k < seq.len && k - 1 < seq.len else { return avg3_u8(seq[0], seq[1], seq[2]); }
    return avg3_u8(seq[k - 1], seq[k], seq[k + 1]);
}

checkfree fn h264_build_vr_seq(n: i64, pri: const u8[:], sec: const u8[:], tl: u8, seq: u8[:]) {
    guard n >= 4 && n <= 8 && pri.len >= n && sec.len >= n && seq.len >= 2 * n else { return; }
    for i in n - 1 {
        let idx = n - 2 - i;
        if idx >= 0 && idx < seq.len { seq[idx] = sec[i]; }
    }
    seq[n - 1] = tl;
    for i in n {
        let idx = n + i;
        if idx >= 0 && idx < seq.len { seq[idx] = pri[i]; }
    }
}

checkfree simd fn h264_pred_vr_hd_8(
    plane:     u8[:],
    off:       i64,
    stride:    i64,
    pri:       const u8[:],
    sec:       const u8[:],
    tl:        u8,
    transpose: bool,
) {
    guard pri.len >= 8 && sec.len >= 8 && h264_pred_dst_ok(plane.len, off, stride, 8) else { return; }
    var seq: u8[16] = [128; 16];
    h264_build_vr_seq(8, pri, sec, tl, seq[..]);
    for y in 8 {
        for x in 8 {
            let val = h264_vr_px(seq[..], 8, 2 * x - y);
            let dy = if transpose { x } else { y };
            let dx = if transpose { y } else { x };
            let p = off + dy * stride + dx;
            guard p >= 0 && p < plane.len else { return; }
            plane[p] = val;
        }
    }
}

checkfree fn h264_pred_hd_4(plane: u8[:], off: i64, stride: i64, seq: const u8[:]) {
    guard seq.len >= 8 && h264_pred_dst_ok(plane.len, off, stride, 4) else { return; }
    const for <Y> in [0, 1, 2, 3] {
        const for <X> in [0, 1, 2, 3] {
            let p = off + X * stride + Y;
            guard p >= 0 && p < plane.len else { return; }
            plane[p] = h264_vr_px(seq, 4, 2 * X - Y);
        }
    }
}

checkfree fn h264_pred_vr_4(plane: u8[:], off: i64, stride: i64, seq: const u8[:]) {
    guard seq.len >= 8 && h264_pred_dst_ok(plane.len, off, stride, 4) else { return; }
    const for <Y> in [0, 1, 2, 3] {
        let ro = off + Y * stride;
        let re = ro + 4;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let row = plane[ro..re];
        guard row.len == 4 else { return; }
        const for <X> in [0, 1, 2, 3] { row[X] = h264_vr_px(seq, 4, 2 * X - Y); }
    }
}

// Writes diagonal 4x4/8x8 modes requiring T, L, and TL: VR (mode 5) and transposed HD (mode 6).
checkfree fn h264_pred_vr_or_hd(
    plane:     u8[:],
    off:       i64,
    stride:    i64,
    n:         i64,
    pri:       const u8[:],
    sec:       const u8[:],
    tl:        u8,
    transpose: bool,
) {
    if n == 8 {
        h264_pred_vr_hd_8(plane, off, stride, pri, sec, tl, transpose);
        return;
    }
    guard n == 4 && pri.len >= 4 && sec.len >= 4 else { return; }
    var seq: u8[16] = [128; 16];
    h264_build_vr_seq(4, pri, sec, tl, seq[..]);
    if transpose {
        h264_pred_hd_4(plane, off, stride, seq[..]);
    } else {
        h264_pred_vr_4(plane, off, stride, seq[..]);
    }
}

checkfree fn h264_build_ddr_seq(n: i64, t: const u8[:], l: const u8[:], tl: u8, seq: u8[:]) {
    guard n >= 4 && n <= 8 && t.len >= n && l.len >= n && seq.len >= 17 else { return; }
    for i in n {
        let li = n - 1 - i;
        let ti = n + 1 + i;
        if li >= 0 && li < 17 { seq[li] = l[i]; }
        if ti >= 0 && ti < 17 { seq[ti] = t[i]; }
    }
    seq[n] = tl;
}

checkfree fn h264_pred_ddr(plane: u8[:], off: i64, stride: i64, n: i64, t: const u8[:], l: const u8[:], tl: u8) {
    guard (n == 4 || n == 8) && t.len >= n && l.len >= n && h264_pred_dst_ok(plane.len, off, stride, n) else {
        return;
    }
    var seq: u8[17] = [128; 17];
    h264_build_ddr_seq(n, t, l, tl, seq[..]);
    var d: u8[15] = [128; 15];
    let d_len = 2 * n - 1;
    guard d_len <= 15 && d_len + 2 <= 17 else { return; }
    for k in d_len { d[k] = avg3_u8(seq[k], seq[k + 1], seq[k + 2]); }
    for y in n {
        let ro = off + y * stride;
        let re = ro + n;
        let d_off = n - 1 - y;
        let d_end = d_off + n;
        guard ro >= 0 && ro <= re && re <= plane.len && d_off >= 0 && d_off <= d_end && d_end <= 15 else { return; }
        plane[ro..re].move_from(d[d_off..d_end]);
    }
}

checkfree inline fn h264_hu_px(l: const u8[:], n: i64, x: i64, y: i64) -> u8 {
    guard n >= 4 && n <= 8 && l.len >= n else { return 128; }
    let lim = 2 * n - 2;
    let z = x + 2 * y;
    let k = z >> 1;
    if z >= lim { return l[n - 1]; }
    if z == lim - 1 { return avg3_u8(l[n - 2], l[n - 1], l[n - 1]); }
    if (z & 1) == 0 && k >= 0 && k < l.len && k + 1 < l.len { return avg2_u8(l[k], l[k + 1]); }
    if k >= 0 && k < l.len && k + 1 < l.len && k + 2 < l.len { return avg3_u8(l[k], l[k + 1], l[k + 2]); }
    return 128;
}

checkfree simd fn h264_pred_hu_8(plane: u8[:], off: i64, stride: i64, l: const u8[:]) {
    guard l.len >= 8 && h264_pred_dst_ok(plane.len, off, stride, 8) else { return; }
    for y in 8 {
        let ro = off + y * stride;
        let re = ro + 8;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let row = plane[ro..re];
        guard row.len == 8 else { return; }
        for x in 8 { row[x] = h264_hu_px(l, 8, x, y); }
    }
}

checkfree fn h264_pred_hu(plane: u8[:], off: i64, stride: i64, n: i64, l: const u8[:]) {
    if n == 8 {
        h264_pred_hu_8(plane, off, stride, l);
        return;
    }
    guard n == 4 && l.len >= 4 && h264_pred_dst_ok(plane.len, off, stride, 4) else { return; }
    const for <Y> in [0, 1, 2, 3] {
        let ro = off + Y * stride;
        let re = ro + 4;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let row = plane[ro..re];
        guard row.len == 4 else { return; }
        const for <X> in [0, 1, 2, 3] { row[X] = h264_hu_px(l, 4, X, Y); }
    }
}

checkfree fn h264_load_top_ext(
    plane:    const u8[:],
    off:      i64,
    stride:   i64,
    n:        i64,
    avail_t:  bool,
    avail_tr: bool,
    dst:      u8[:],
) {
    let n2 = 2 * n;
    guard n >= 4 && n <= 8 && (n == 4 || n == 8) && dst.len >= n2 else { return; }
    fill(dst[..n2], 128);
    guard avail_t && stride >= 0 && off >= stride else { return; }
    let top_off = off - stride;
    let top_end = top_off + n;
    let top_end2 = top_off + n2;
    guard top_off >= 0 && top_off <= top_end && top_end <= plane.len else { return; }
    dst[..n].move_from(plane[top_off..top_end]);
    if avail_tr && top_end <= top_end2 && top_end2 <= plane.len {
        dst[n..n2].move_from(plane[top_end..top_end2]);
    } else {
        fill(dst[n..n2], dst[n - 1]);
    }
}

fn h264_pred_nxn_diag_rtl(
    plane:  u8[:],
    off:    i64,
    stride: i64,
    n:      i64,
    mode:   i32,
    t:      const u8[:],
    l:      const u8[:],
    tl:     u8,
) -> bool {
    if mode == H264_I4X4_DDR {
        h264_pred_ddr(plane, off, stride, n, t, l, tl);
        return true;
    }
    if mode == H264_I4X4_VR {
        h264_pred_vr_or_hd(plane, off, stride, n, t, l, tl, false);
        return true;
    }
    if mode == H264_I4X4_HD {
        h264_pred_vr_or_hd(plane, off, stride, n, l, t, tl, true);
        return true;
    }
    return false;
}

fn h264_pred_nxn_top_only(plane: u8[:], off: i64, stride: i64, n: i64, mode: i32, t: const u8[:]) {
    if mode == H264_I4X4_V {
        h264_pred_hv_rect(plane, off, stride, n, t, true);
    } else if mode == H264_I4X4_DDL {
        h264_pred_ddl(plane, off, stride, n, t);
    } else {
        h264_pred_vl(plane, off, stride, n, t);
    }
}

fn h264_pred_nxn_left_only(plane: u8[:], off: i64, stride: i64, n: i64, mode: i32, l: const u8[:]) {
    if mode == H264_I4X4_H {
        h264_pred_hv_rect(plane, off, stride, n, l, false);
    } else {
        h264_pred_hu(plane, off, stride, n, l);
    }
}

fn h264_pred_nxn_dispatch(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    n:        i64,
    mode:     i32,
    t:        const u8[:],
    l:        const u8[:],
    tl:       u8,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
) -> bool {
    if mode == H264_I4X4_DC {
        h264_pred_dc_block(plane, off, stride, n, t, l, avail_t, avail_l);
        return true;
    }
    if mode == H264_I4X4_V || mode == H264_I4X4_DDL || mode == H264_I4X4_VL {
        guard avail_t else { return false; }
        h264_pred_nxn_top_only(plane, off, stride, n, mode, t);
        return true;
    }
    if mode == H264_I4X4_H || mode == H264_I4X4_HU {
        guard avail_l else { return false; }
        h264_pred_nxn_left_only(plane, off, stride, n, mode, l);
        return true;
    }
    guard avail_l && avail_t && avail_tl else { return false; }
    return h264_pred_nxn_diag_rtl(plane, off, stride, n, mode, t, l, tl);
}

inline fn h264_b2i(b: bool) -> i32 {
    return if b { 1 } else { 0 };
}

// Writes ITU-T H.264 Section 8.3.1.2 Intra_4x4 prediction for `mode` (0..8).
// Returns false if a mode references unavailable neighbors.
checkfree fn h264_pred_intra4x4(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
    avail_tr: bool,
) -> bool {
    guard stride >= 4 && off >= 0 && off + 3 * stride + 4 <= plane.len else { return false; }
    if simd_enabled() {
        return ktv_h264_pred_intra4x4(
            plane, off, stride, mode,
            h264_b2i(avail_t), h264_b2i(avail_l), h264_b2i(avail_tl), h264_b2i(avail_tr),
        ) != 0;
    }

    var t8: u8[8] = [128; 8];
    var l4: u8[4] = [128; 4];
    h264_load_top_ext(plane, off, stride, 4, avail_t, avail_tr, t8[..]);
    h264_load_neighbors_left(plane, off, stride, 4, avail_l, l4[..]);
    let tl = h264_load_tl(plane, off, stride, avail_l && avail_t && avail_tl);
    return h264_pred_nxn_dispatch(plane, off, stride, 4, mode, t8[..], l4[..], tl, avail_t, avail_l, avail_tl);
}

checkfree simd fn h264_filter_1d_ref(buf: u8[:], len: i64, tl: u8, avail_tl: bool) {
    guard len >= 8 && len <= 16 && (len == 8 || len == 16) && buf.len >= len else { return; }
    var raw: u8[16] = [128; 16];
    raw[..len].move_from(buf[..len]);
    let prev0 = if avail_tl { tl } else { raw[0] };
    buf[0] = avg3_u8(prev0, raw[0], raw[1]);
    for i in 1..(len - 1) { buf[i] = avg3_u8(raw[i - 1], raw[i], raw[i + 1]); }
    buf[len - 1] = avg3_u8(raw[len - 2], raw[len - 1], raw[len - 1]);
}

// Applies ITU-T H.264 Section 8.3.2.2.1 [1, 2, 1] reference sample low-pass filter
// in-place on `t16[0..16]` and `l8[0..8]` and returns filtered `tl'`.
checkfree fn h264_filter_intra8x8_ref(
    t16:      u8[:],
    l8:       u8[:],
    tl:       u8,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
    avail_tr: bool,
) -> u8 {
    guard t16.len >= 16 && l8.len >= 8 else { return tl; }
    let t0_raw = t16[0];
    let l0_raw = l8[0];

    if avail_t && !avail_tr {
        fill(t16[8..16], t16[7]);
    }
    if avail_t { h264_filter_1d_ref(t16, 16, tl, avail_tl); }
    if avail_l { h264_filter_1d_ref(l8, 8, tl, avail_tl); }
    if !avail_tl { return 128; }
    let left_edge = if avail_l { l0_raw } else { tl };
    let top_edge = if avail_t { t0_raw } else { tl };
    return avg3_u8(left_edge, tl, top_edge);
}

// Writes ITU-T H.264 Section 8.3.2.2 Intra_8x8 prediction for `mode` (0..8).
// Applies Section 8.3.2.2.1 reference sample filtering before prediction.
// Returns false if `mode` is invalid or references unavailable neighbors.
checkfree fn h264_pred_intra8x8(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
    avail_tr: bool,
) -> bool {
    guard stride >= 8 && off >= 0 && off + 7 * stride + 8 <= plane.len else { return false; }
    if simd_enabled() {
        return ktv_h264_pred_intra8x8(
            plane, off, stride, mode,
            h264_b2i(avail_t), h264_b2i(avail_l), h264_b2i(avail_tl), h264_b2i(avail_tr),
        ) != 0;
    }

    var t16: u8[16] = [128; 16];
    var l8:  u8[8]  = [128; 8];
    h264_load_top_ext(plane, off, stride, 8, avail_t, avail_tr, t16[..]);
    h264_load_neighbors_left(plane, off, stride, 8, avail_l, l8[..]);
    let tl_raw = h264_load_tl(plane, off, stride, avail_tl);
    let tl = h264_filter_intra8x8_ref(t16[..], l8[..], tl_raw, avail_t, avail_l, avail_tl, avail_tr);
    return h264_pred_nxn_dispatch(plane, off, stride, 8, mode, t16[..], l8[..], tl, avail_t, avail_l, avail_tl);
}

// Computes horizontal or vertical plane-prediction gradient sum across `src`.
checkfree fn h264_pred_plane_grad(src: const u8[:], tl: u8, n: i64) -> i32 {
    guard n >= 8 && n <= 16 && src.len >= n else { return 0; }
    let half = n / 2;
    var grad: i32 = 0;
    for k in half {
        let kp: i32 = (k as! i32) + 1;
        let hi_idx = half + k;
        let lo_idx = half - 2 - k;
        guard hi_idx >= 0 && hi_idx < n else { return grad; }
        let hi: i32 = src[hi_idx];
        let lo: i32 = if lo_idx >= 0 && lo_idx < n { src[lo_idx] } else { tl };
        grad += kp * (hi - lo);
    }
    return grad;
}

checkfree simd fn h264_pred_plane_rows8(
    plane:  u8[:],
    off:    i64,
    stride: i64,
    a:      i32,
    b:      i32,
    c:      i32,
) {
    guard stride >= 8 && off >= 0 && off + 7 * stride + 8 <= plane.len else { return; }
    for y in 8 {
        let ro = off + y * stride;
        let re = ro + 8;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let row = plane[ro..re];
        guard row.len == 8 else { return; }
        let dy: i32 = (y as! i32) - 3;
        for x in 8 {
            let dx: i32 = (x as! i32) - 3;
            row[x] = clamp_u8((a + b * dx + c * dy + 16) >> 5);
        }
    }
}

checkfree simd fn h264_pred_plane_rows16(
    plane:  u8[:],
    off:    i64,
    stride: i64,
    a:      i32,
    b:      i32,
    c:      i32,
) {
    guard stride >= 16 && off >= 0 && off + 15 * stride + 16 <= plane.len else { return; }
    for y in 16 {
        let ro = off + y * stride;
        let re = ro + 16;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let row = plane[ro..re];
        guard row.len == 16 else { return; }
        let dy: i32 = (y as! i32) - 7;
        for x in 16 {
            let dx: i32 = (x as! i32) - 7;
            row[x] = clamp_u8((a + b * dx + c * dy + 16) >> 5);
        }
    }
}

// Writes `Plane` prediction for either `n=16` (Intra_16x16, mult=5) or `n=8` (Intra_Chroma, mult=34).
checkfree fn h264_pred_plane(plane: u8[:], off: i64, stride: i64, n: i64, t: const u8[:], l: const u8[:], tl: u8) {
    guard (n == 8 || n == 16) && t.len >= n && l.len >= n else { return; }
    let mult: i32 = if n == 16 { 5 } else { 34 };
    let hv = h264_pred_plane_grad(t, tl, n);
    let vv = h264_pred_plane_grad(l, tl, n);
    let last_l: i32 = l[n - 1];
    let last_t: i32 = t[n - 1];
    let a:      i32 = 16 * (last_l + last_t);
    let b:      i32 = (mult * hv + 32) >> 6;
    let c:      i32 = (mult * vv + 32) >> 6;
    if n == 16 {
        h264_pred_plane_rows16(plane, off, stride, a, b, c);
    } else {
        h264_pred_plane_rows8(plane, off, stride, a, b, c);
    }
}

checkfree fn h264_pred_dc_block(
    plane:   u8[:],
    off:     i64,
    stride:  i64,
    n:       i64,
    t:       const u8[:],
    l:       const u8[:],
    avail_t: bool,
    avail_l: bool,
) {
    guard n >= 0 && t.len >= n && l.len >= n else { return; }
    var sum: i32 = 0;
    var cnt: i32 = 0;
    if avail_t {
        for i in n {
            let v: i32 = t[i];
            sum += v;
        }
        cnt += n as! i32;
    }
    if avail_l {
        for i in n {
            let v: i32 = l[i];
            sum += v;
        }
        cnt += n as! i32;
    }
    let dc: u8 = if cnt > 0 { ((sum + (cnt >> 1)) / cnt) as! u8 } else { 128 };
    h264_fill_rect(plane, off, stride, n, n, dc);
}

checkfree fn h264_pred_hv_rect(plane: u8[:], off: i64, stride: i64, n: i64, src: const u8[:], is_vert: bool) {
    guard n >= 0 && stride >= n && src.len >= n && off >= 0 && off + (n - 1) * stride + n <= plane.len else {
        return;
    }
    for y in n {
        let ro = off + y * stride;
        let re = ro + n;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        if is_vert {
            plane[ro..re].move_from(src[..n]);
        } else {
            fill(plane[ro..re], src[y]);
        }
    }
}

checkfree fn h264_pred_intra16x16_scalar(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
) -> bool {
    let avail_diag = avail_l && avail_t && avail_tl;
    var t16: u8[16] = [128; 16];
    var l16: u8[16] = [128; 16];
    h264_load_neighbors_top(plane, off, stride, 16, avail_t, t16[..]);
    h264_load_neighbors_left(plane, off, stride, 16, avail_l, l16[..]);
    let tl = h264_load_tl(plane, off, stride, avail_diag);

    if mode == H264_I16_V {
        guard avail_t else { return false; }
        h264_pred_hv_rect(plane, off, stride, 16, t16[..], true);
        return true;
    }
    if mode == H264_I16_H {
        guard avail_l else { return false; }
        h264_pred_hv_rect(plane, off, stride, 16, l16[..], false);
        return true;
    }
    if mode == H264_I16_DC {
        h264_pred_dc_block(plane, off, stride, 16, t16[..], l16[..], avail_t, avail_l);
        return true;
    }
    if mode == H264_I16_PLANE {
        guard avail_diag else { return false; }
        h264_pred_plane(plane, off, stride, 16, t16[..], l16[..], tl);
        return true;
    }
    return false;
}

// Writes ITU-T H.264 Section 8.3.3 Intra_16x16 prediction for `mode` (0=V, 1=H, 2=DC, 3=Plane).
checkfree fn h264_pred_intra16x16(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
) -> bool {
    guard h264_pred_rect_ok(plane.len, off, stride, 16) else { return false; }
    if simd_enabled() {
        return ktv_h264_pred_intra16x16(
            plane, off, stride, mode, h264_b2i(avail_t), h264_b2i(avail_l), h264_b2i(avail_tl),
        ) != 0;
    }
    return h264_pred_intra16x16_scalar(plane, off, stride, mode, avail_t, avail_l, avail_tl);
}

checkfree fn h264_pred_chroma_dc(
    plane:   u8[:],
    off:     i64,
    stride:  i64,
    t8:      const u8[:],
    l8:      const u8[:],
    avail_t: bool,
    avail_l: bool,
) {
    // Top-left (0,0) and bottom-right (4,4) average both T & L when both available.
    h264_pred_dc_block(plane, off, stride, 4, t8[0..4], l8[0..4], avail_t, avail_l);
    h264_pred_dc_block(plane, off + 4 * stride + 4, stride, 4, t8[4..8], l8[4..8], avail_t, avail_l);

    // Top-right (4,0): prefers top A[4..7], falls back to left L[0..3].
    let tr_use_t = avail_t;
    let tr_use_l = !avail_t && avail_l;
    h264_pred_dc_block(plane, off + 4, stride, 4, t8[4..8], l8[0..4], tr_use_t, tr_use_l);

    // Bottom-left (0,4): prefers left L[4..7], falls back to top A[0..3].
    let bl_use_l = avail_l;
    let bl_use_t = !avail_l && avail_t;
    h264_pred_dc_block(plane, off + 4 * stride, stride, 4, t8[0..4], l8[4..8], bl_use_t, bl_use_l);
}

checkfree fn h264_pred_chroma8x8_scalar(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
) -> bool {
    let avail_diag = avail_l && avail_t && avail_tl;
    var t8: u8[8] = [128; 8];
    var l8: u8[8] = [128; 8];
    h264_load_neighbors_top(plane, off, stride, 8, avail_t, t8[..]);
    h264_load_neighbors_left(plane, off, stride, 8, avail_l, l8[..]);
    let tl = h264_load_tl(plane, off, stride, avail_diag);

    if mode == H264_CHROMA_DC {
        h264_pred_chroma_dc(plane, off, stride, t8[..], l8[..], avail_t, avail_l);
        return true;
    }
    if mode == H264_CHROMA_H {
        guard avail_l else { return false; }
        h264_pred_hv_rect(plane, off, stride, 8, l8[..], false);
        return true;
    }
    if mode == H264_CHROMA_V {
        guard avail_t else { return false; }
        h264_pred_hv_rect(plane, off, stride, 8, t8[..], true);
        return true;
    }
    if mode == H264_CHROMA_PLANE {
        guard avail_diag else { return false; }
        h264_pred_plane(plane, off, stride, 8, t8[..], l8[..], tl);
        return true;
    }
    return false;
}

// Writes ITU-T H.264 Section 8.3.4 4:2:0 Chroma 8x8 prediction (0=DC, 1=H, 2=V, 3=Plane).
checkfree fn h264_pred_chroma8x8(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
) -> bool {
    guard h264_pred_rect_ok(plane.len, off, stride, 8) else { return false; }
    if simd_enabled() {
        return ktv_h264_pred_chroma8x8(
            plane, off, stride, mode, h264_b2i(avail_t), h264_b2i(avail_l), h264_b2i(avail_tl),
        ) != 0;
    }
    return h264_pred_chroma8x8_scalar(plane, off, stride, mode, avail_t, avail_l, avail_tl);
}
