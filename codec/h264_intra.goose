// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 8.3 Spatial Intra Prediction:
// - Intra_4x4 modes 0..8 (Vertical, Horizontal, DC, DDL, DDR, VR, HD, VL, HU)
// - Intra_16x16 modes 0..3 (Vertical, Horizontal, DC, Plane)
// - Intra_Chroma 8x8 modes 0..3 (DC, Horizontal, Vertical, Plane) for 4:2:0.
namespace kometa_video;

// Intra_4x4 / Intra_16x16 / Intra_Chroma prediction mode constants (Tables 8-2..8-5).
const H264_I4X4_V:   i32 = 0;
const H264_I4X4_H:   i32 = 1;
const H264_I4X4_DC:  i32 = 2;
const H264_I4X4_DDL: i32 = 3;
const H264_I4X4_DDR: i32 = 4;
const H264_I4X4_VR:  i32 = 5;
const H264_I4X4_HD:  i32 = 6;
const H264_I4X4_VL:  i32 = 7;
const H264_I4X4_HU:  i32 = 8;

const H264_I16_V:     i32 = 0;
const H264_I16_H:     i32 = 1;
const H264_I16_DC:    i32 = 2;
const H264_I16_PLANE: i32 = 3;

const H264_CHROMA_DC:    i32 = 0;
const H264_CHROMA_H:     i32 = 1;
const H264_CHROMA_V:     i32 = 2;
const H264_CHROMA_PLANE: i32 = 3;

fn h264_avg2_u8(a: u8, b: u8) -> u8 {
    let ai: i32 = a;
    let bi: i32 = b;
    return ((ai + bi + 1) >> 1) as! u8;
}

fn h264_avg3_u8(a: u8, b: u8, c: u8) -> u8 {
    let ai: i32 = a;
    let bi: i32 = b;
    let ci: i32 = c;
    return ((ai + 2 * bi + ci + 2) >> 2) as! u8;
}

fn h264_fill_rect(plane: u8[:], off: i64, stride: i64, w: i64, h: i64, val: u8) {
    guard w > 0 && h > 0 && stride >= w && off >= 0 && off + (h - 1) * stride + w <= plane.len else { return; }
    for r in h {
        let ro = off + r * stride;
        for c in w { plane[ro + c] = val; }
    }
}

fn h264_load_neighbors_top(
    plane:   const u8[:],
    off:     i64,
    stride:  i64,
    n:       i64,
    avail_t: bool,
    top:     u8[:],
) {
    guard top.len >= n else { return; }
    for i in n { top[i] = 128; }
    guard avail_t && off >= stride && off - stride + n <= plane.len else { return; }
    for i in n { top[i] = plane[off - stride + i]; }
}

fn h264_load_neighbors_left(
    plane:   const u8[:],
    off:     i64,
    stride:  i64,
    n:       i64,
    avail_l: bool,
    left:    u8[:],
) {
    guard left.len >= n else { return; }
    for i in n { left[i] = 128; }
    guard avail_l && stride > 0 && off >= 1 && off + (n - 1) * stride - 1 < plane.len else { return; }
    for i in n { left[i] = plane[off + i * stride - 1]; }
}

fn h264_load_tl(plane: const u8[:], off: i64, stride: i64, avail_tl: bool) -> u8 {
    if !avail_tl || off < stride + 1 || off - stride - 1 >= plane.len { return 128; }
    return plane[off - stride - 1];
}

// Returns Most Probable Mode (Section 8.3.1.1) for Intra_4x4 block.
// Neighbor modes should be `2` (DC) for non-Intra_4x4 macroblocks; if either neighbor is unavailable, returns `2`.
fn h264_intra4x4_mpm(avail_a: bool, mode_a: i32, avail_b: bool, mode_b: i32) -> i32 {
    if !avail_a || !avail_b { return H264_I4X4_DC; }
    return if mode_a < mode_b { mode_a } else { mode_b };
}

// Returns whether the top-right 4x4 neighbors are decoded and available for `blk_idx` (0..15).
fn h264_intra4x4_avail_tr(blk_idx: i64, avail_top_mb: bool, avail_top_right_mb: bool) -> bool {
    if blk_idx == 0 || blk_idx == 1 || blk_idx == 4 { return avail_top_mb; }
    if blk_idx == 5 { return avail_top_right_mb; }
    if blk_idx == 3 || blk_idx == 7 || blk_idx == 11 || blk_idx == 13 || blk_idx == 15 { return false; }
    return true;
}

fn h264_pred4_ddl(plane: u8[:], off: i64, stride: i64, t: const u8[:]) {
    guard t.len >= 8 && stride >= 4 && off >= 0 && off + 3 * stride + 4 <= plane.len else { return; }
    var d: u8[7] = [128; 7];
    for k in 6 { d[k] = h264_avg3_u8(t[k], t[k + 1], t[k + 2]); }
    d[6] = h264_avg3_u8(t[6], t[7], t[7]);
    for y in 4 {
        let ro = off + y * stride;
        for x in 4 { plane[ro + x] = d[x + y]; }
    }
}

fn h264_pred4_vl(plane: u8[:], off: i64, stride: i64, t: const u8[:]) {
    guard t.len >= 8 && stride >= 4 && off >= 0 && off + 3 * stride + 4 <= plane.len else { return; }
    var ev: u8[5] = [128; 5];
    var od: u8[5] = [128; 5];
    for k in 5 {
        ev[k] = h264_avg2_u8(t[k], t[k + 1]);
        od[k] = h264_avg3_u8(t[k], t[k + 1], t[k + 2]);
    }
    for x in 4 {
        plane[off + x] = ev[x];
        plane[off + stride + x] = od[x];
        plane[off + 2 * stride + x] = ev[x + 1];
        plane[off + 3 * stride + x] = od[x + 1];
    }
}

fn h264_vr_px(seq: const u8[:], z: i64) -> u8 {
    guard seq.len >= 8 else { return 128; }
    if z >= 0 && (z & 1) == 0 {
        let k = 3 + (z >> 1);
        return h264_avg2_u8(seq[k], seq[k + 1]);
    }
    let k = if z < 0 { z + 4 } else { (z + 7) >> 1 };
    guard k >= 1 && k + 1 < 8 else { return h264_avg3_u8(seq[0], seq[1], seq[2]); }
    return h264_avg3_u8(seq[k - 1], seq[k], seq[k + 1]);
}

// Writes diagonal 4x4 modes requiring T, L, and TL: VR (mode 5) and transposed HD (mode 6).
fn h264_pred4_vr_or_hd(
    plane:     u8[:],
    off:       i64,
    stride:    i64,
    pri:       const u8[:],
    sec:       const u8[:],
    tl:        u8,
    transpose: bool,
) {
    // Sequence along perimeter: [sec[2], sec[1], sec[0], tl, pri[0], pri[1], pri[2], pri[3]]
    var seq: u8[8] = [sec[2], sec[1], sec[0], tl, pri[0], pri[1], pri[2], pri[3]];
    for y in 4 {
        for x in 4 {
            let val = h264_vr_px(seq[..], 2 * x - y);
            let dy = if transpose { x } else { y };
            let dx = if transpose { y } else { x };
            plane[off + dy * stride + dx] = val;
        }
    }
}

fn h264_pred4_ddr(plane: u8[:], off: i64, stride: i64, t: const u8[:], l: const u8[:], tl: u8) {
    var seq: u8[9] = [l[3], l[2], l[1], l[0], tl, t[0], t[1], t[2], t[3]];
    for y in 4 {
        let ro = off + y * stride;
        for x in 4 {
            let idx = 4 + x - y;
            plane[ro + x] = h264_avg3_u8(seq[idx - 1], seq[idx], seq[idx + 1]);
        }
    }
}

fn h264_pred4_hu(plane: u8[:], off: i64, stride: i64, l: const u8[:]) {
    for y in 4 {
        let ro = off + y * stride;
        for x in 4 {
            let z = x + 2 * y;
            if z >= 6 {
                plane[ro + x] = l[3];
            } else if z == 5 {
                plane[ro + x] = h264_avg3_u8(l[2], l[3], l[3]);
            } else if (z & 1) == 0 {
                let k = z >> 1;
                plane[ro + x] = h264_avg2_u8(l[k], l[k + 1]);
            } else {
                let k = z >> 1;
                plane[ro + x] = h264_avg3_u8(l[k], l[k + 1], l[k + 2]);
            }
        }
    }
}

fn h264_load_top8(plane: const u8[:], off: i64, stride: i64, avail_t: bool, avail_tr: bool, t8: u8[:]) {
    guard t8.len >= 8 else { return; }
    for i in 8 { t8[i] = 128; }
    guard avail_t && off >= stride && off - stride + 4 <= plane.len else { return; }
    for i in 4 { t8[i] = plane[off - stride + i]; }
    if avail_tr && off - stride + 8 <= plane.len {
        for i in 4 { t8[4 + i] = plane[off - stride + 4 + i]; }
    } else {
        for i in 4 { t8[4 + i] = t8[3]; }
    }
}

// Writes ITU-T H.264 Section 8.3.1.2 Intra_4x4 prediction for `mode` (0..8).
// Returns false if a mode references unavailable neighbors.
fn h264_pred4_diag_rtl(
    plane:  u8[:],
    off:    i64,
    stride: i64,
    mode:   i32,
    t8:     const u8[:],
    l4:     const u8[:],
    tl:     u8,
) -> bool {
    if mode == H264_I4X4_DDR {
        h264_pred4_ddr(plane, off, stride, t8, l4, tl);
        return true;
    }
    if mode == H264_I4X4_VR {
        h264_pred4_vr_or_hd(plane, off, stride, t8, l4, tl, false);
        return true;
    }
    if mode == H264_I4X4_HD {
        h264_pred4_vr_or_hd(plane, off, stride, l4, t8, tl, true);
        return true;
    }
    return false;
}

fn h264_pred4_top_only(plane: u8[:], off: i64, stride: i64, mode: i32, t8: const u8[:]) {
    if mode == H264_I4X4_V {
        h264_pred_hv_rect(plane, off, stride, 4, t8, true);
    } else if mode == H264_I4X4_DDL {
        h264_pred4_ddl(plane, off, stride, t8);
    } else {
        h264_pred4_vl(plane, off, stride, t8);
    }
}

// Writes ITU-T H.264 Section 8.3.1.2 Intra_4x4 prediction for `mode` (0..8).
// Returns false if a mode references unavailable neighbors.
fn h264_pred_intra4x4(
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

    var t8: u8[8] = [128; 8];
    var l4: u8[4] = [128; 4];
    h264_load_top8(plane, off, stride, avail_t, avail_tr, t8[..]);
    h264_load_neighbors_left(plane, off, stride, 4, avail_l, l4[..]);
    let tl = h264_load_tl(plane, off, stride, avail_l && avail_t && avail_tl);

    if mode == H264_I4X4_DC {
        h264_pred_dc_block(plane, off, stride, 4, t8[..], l4[..], avail_t, avail_l);
        return true;
    }
    if mode == H264_I4X4_V || mode == H264_I4X4_DDL || mode == H264_I4X4_VL {
        guard avail_t else { return false; }
        h264_pred4_top_only(plane, off, stride, mode, t8[..]);
        return true;
    }
    if mode == H264_I4X4_H || mode == H264_I4X4_HU {
        guard avail_l else { return false; }
        if mode == H264_I4X4_H { h264_pred_hv_rect(plane, off, stride, 4, l4[..], false); }
        else { h264_pred4_hu(plane, off, stride, l4[..]); }
        return true;
    }
    guard avail_l && avail_t && avail_tl else { return false; }
    return h264_pred4_diag_rtl(plane, off, stride, mode, t8[..], l4[..], tl);
}

// Writes `Plane` prediction for either `n=16` (Intra_16x16, mult=5) or `n=8` (Intra_Chroma, mult=34).
fn h264_pred_plane(plane: u8[:], off: i64, stride: i64, n: i64, t: const u8[:], l: const u8[:], tl: u8) {
    guard (n == 8 || n == 16) && t.len >= n && l.len >= n else { return; }
    let half = n / 2;
    let mult: i32 = if n == 16 { 5 } else { 34 };
    var hv: i32 = 0;
    var vv: i32 = 0;
    for k in half {
        let kp:    i32 = (k as! i32) + 1;
        let tp_hi: i32 = t[half + k];
        let tp_lo: i32 = if half - 2 - k >= 0 { t[half - 2 - k] } else { tl };
        hv += kp * (tp_hi - tp_lo);
        let lp_hi: i32 = l[half + k];
        let lp_lo: i32 = if half - 2 - k >= 0 { l[half - 2 - k] } else { tl };
        vv += kp * (lp_hi - lp_lo);
    }
    let last_l: i32 = l[n - 1];
    let last_t: i32 = t[n - 1];
    let a:      i32 = 16 * (last_l + last_t);
    let b:      i32 = (mult * hv + 32) >> 6;
    let c:      i32 = (mult * vv + 32) >> 6;
    let bias:   i32 = (half as! i32) - 1;
    for y in n {
        let ro = off + y * stride;
        let dy: i32 = (y as! i32) - bias;
        for x in n {
            let dx: i32 = (x as! i32) - bias;
            plane[ro + x] = clamp_u8((a + b * dx + c * dy + 16) >> 5);
        }
    }
}

fn h264_pred_dc_block(
    plane:   u8[:],
    off:     i64,
    stride:  i64,
    n:       i64,
    t:       const u8[:],
    l:       const u8[:],
    avail_t: bool,
    avail_l: bool,
) {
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

fn h264_pred_hv_rect(plane: u8[:], off: i64, stride: i64, n: i64, src: const u8[:], is_vert: bool) {
    guard stride >= n && src.len >= n && off >= 0 && off + (n - 1) * stride + n <= plane.len else { return; }
    for y in n {
        let ro = off + y * stride;
        for x in n { plane[ro + x] = if is_vert { src[x] } else { src[y] }; }
    }
}

// Writes ITU-T H.264 Section 8.3.3 Intra_16x16 prediction for `mode` (0=V, 1=H, 2=DC, 3=Plane).
fn h264_pred_intra16x16(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
) -> bool {
    guard stride >= 16 && off >= 0 && off + 15 * stride + 16 <= plane.len else { return false; }
    var t16: u8[16] = [128; 16];
    var l16: u8[16] = [128; 16];
    h264_load_neighbors_top(plane, off, stride, 16, avail_t, t16[..]);
    h264_load_neighbors_left(plane, off, stride, 16, avail_l, l16[..]);
    let tl = h264_load_tl(plane, off, stride, avail_l && avail_t && avail_tl);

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
        guard avail_l && avail_t && avail_tl else { return false; }
        h264_pred_plane(plane, off, stride, 16, t16[..], l16[..], tl);
        return true;
    }
    return false;
}

fn h264_pred_chroma_dc(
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

// Writes ITU-T H.264 Section 8.3.4 4:2:0 Chroma 8x8 prediction (0=DC, 1=H, 2=V, 3=Plane).
fn h264_pred_chroma8x8(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    mode:     i32,
    avail_t:  bool,
    avail_l:  bool,
    avail_tl: bool,
) -> bool {
    guard stride >= 8 && off >= 0 && off + 7 * stride + 8 <= plane.len else { return false; }
    var t8: u8[8] = [128; 8];
    var l8: u8[8] = [128; 8];
    h264_load_neighbors_top(plane, off, stride, 8, avail_t, t8[..]);
    h264_load_neighbors_left(plane, off, stride, 8, avail_l, l8[..]);
    let tl = h264_load_tl(plane, off, stride, avail_l && avail_t && avail_tl);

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
        guard avail_l && avail_t && avail_tl else { return false; }
        h264_pred_plane(plane, off, stride, 8, t8[..], l8[..], tl);
        return true;
    }
    return false;
}
