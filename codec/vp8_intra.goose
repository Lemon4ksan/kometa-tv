// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

extern fn ktv_vp8_predict_nxn(plane: u8[:], off: i64, stride: i64, n: i64, mode: i32) = "ktv_vp8_predict_nxn";

// Writes an `n x n` horizontal edge prediction from column `-1`.
inline fn vp8_pred_h(plane: u8[:], off: i64, stride: i64, n: i64) {
    guard n > 0 && stride >= n && n <= 16 else { return; }
    let tail = (n - 1) * stride + n;
    guard tail >= n && tail <= plane.len && off >= 1 && off <= plane.len - tail else { return; }
    for r in n {
        let ro = off + r * stride;
        let v = plane[ro - 1];
        for c in n { plane[ro + c] = v; }
    }
}

// Writes an `n x n` vertical edge prediction from row `-stride`.
inline fn vp8_pred_v(plane: u8[:], off: i64, stride: i64, n: i64) {
    guard n > 0 && stride >= n && n <= 16 else { return; }
    let tail = (n - 1) * stride + n;
    guard tail >= n && tail <= plane.len && off >= stride && off <= plane.len - tail else { return; }
    for r in n {
        let ro = off + r * stride;
        for c in n { plane[ro + c] = plane[off - stride + c]; }
    }
}

// Writes an `n x n` TrueMotion (TM) prediction `clip(L + A - TL)`.
inline fn vp8_pred_tm(plane: u8[:], off: i64, stride: i64, n: i64) {
    guard n > 0 && stride >= n && n <= 16 else { return; }
    let tail = (n - 1) * stride + n;
    guard tail >= n && tail <= plane.len && off >= stride + 1 && off <= plane.len - tail else { return; }
    let tl: i32 = plane[off - stride - 1];
    for r in n {
        let ro = off + r * stride;
        let l: i32 = plane[ro - 1];
        for c in n {
            let a: i32 = plane[off - stride + c];
            plane[ro + c] = clamp_u8(l + a - tl);
        }
    }
}

// Writes an `n x n` (`4`, `8`, or `16`) DC prediction averaging left and above neighbors.
inline fn vp8_pred_dc(plane: u8[:], off: i64, stride: i64, n: i64) {
    guard (n == 4 || n == 8 || n == 16) && stride >= n else { return; }
    let tail = (n - 1) * stride + n;
    guard tail >= n && tail <= plane.len && off >= stride + 1 && off <= plane.len - tail else { return; }
    var sum: i32 = 0;
    for i in n {
        let li: i32 = plane[off + i * stride - 1];
        let ai: i32 = plane[off - stride + i];
        sum += li + ai;
    }
    let dc_i: i32 = if n == 16 { (sum + 16) >> 5 } else if n == 8 { (sum + 8) >> 4 } else { (sum + 4) >> 3 };
    let dc = dc_i as! u8;
    for r in n {
        let ro = off + r * stride;
        for c in n { plane[ro + c] = dc; }
    }
}

inline fn fill_4x4_cols(plane: u8[:], off: i64, stride: i64, v0: u8, v1: u8, v2: u8, v3: u8) {
    guard stride >= 4 && 3 * stride + 4 <= plane.len && off >= 0 && off <= plane.len - (3 * stride + 4) else {
        return;
    }
    for r in 4 {
        write_4x4_row(plane, off + r * stride, v0, v1, v2, v3);
    }
}

checkfree inline fn write_4x4_row(plane: u8[:], ro: i64, v0: u8, v1: u8, v2: u8, v3: u8) {
    guard ro >= 0 && plane.len >= 4 && ro <= plane.len - 4 else { return; }
    plane[ro] = v0;
    plane[ro + 1] = v1;
    plane[ro + 2] = v2;
    plane[ro + 3] = v3;
}

fn vp8_pred_b_ve(plane: u8[:], off: i64, stride: i64) {
    guard stride >= 4 && 3 * stride + 4 <= plane.len && off >= stride + 1 && off <= plane.len - (3 * stride + 4) else {
        return;
    }
    let a = off - stride;
    let p0 = avg3_u8(plane[a - 1], plane[a], plane[a + 1]);
    let p1 = avg3_u8(plane[a], plane[a + 1], plane[a + 2]);
    let p2 = avg3_u8(plane[a + 1], plane[a + 2], plane[a + 3]);
    let p3 = avg3_u8(plane[a + 2], plane[a + 3], plane[a + 4]);
    fill_4x4_cols(plane, off, stride, p0, p1, p2, p3);
}

fn vp8_pred_b_he(plane: u8[:], off: i64, stride: i64) {
    let lbase = off - stride - 1;
    guard stride >= 4 && 4 * stride + 1 <= plane.len && lbase >= 0 && lbase <= plane.len - (4 * stride + 1) && off <= plane.len - (3 * stride + 4) else {
        return;
    }
    let l0 = plane[lbase];
    let l1 = plane[lbase + stride];
    let l2 = plane[lbase + 2 * stride];
    let l3 = plane[lbase + 3 * stride];
    let l4 = plane[lbase + 4 * stride];
    let p0 = avg3_u8(l0, l1, l2);
    let p1 = avg3_u8(l1, l2, l3);
    let p2 = avg3_u8(l2, l3, l4);
    let p3 = avg3_u8(l3, l4, l4);
    write_4x4_row(plane, off, p0, p0, p0, p0);
    write_4x4_row(plane, off + stride, p1, p1, p1, p1);
    write_4x4_row(plane, off + 2 * stride, p2, p2, p2, p2);
    write_4x4_row(plane, off + 3 * stride, p3, p3, p3, p3);
}

fn vp8_pred_b_ld(plane: u8[:], off: i64, stride: i64) {
    guard stride >= 8 && 3 * stride + 4 <= plane.len && off >= stride && off <= plane.len - (3 * stride + 4) else {
        return;
    }
    let a = off - stride;
    let p0 = avg3_u8(plane[a], plane[a + 1], plane[a + 2]);
    let p1 = avg3_u8(plane[a + 1], plane[a + 2], plane[a + 3]);
    let p2 = avg3_u8(plane[a + 2], plane[a + 3], plane[a + 4]);
    let p3 = avg3_u8(plane[a + 3], plane[a + 4], plane[a + 5]);
    let p4 = avg3_u8(plane[a + 4], plane[a + 5], plane[a + 6]);
    let p5 = avg3_u8(plane[a + 5], plane[a + 6], plane[a + 7]);
    let p6 = avg3_u8(plane[a + 6], plane[a + 7], plane[a + 7]);
    write_4x4_row(plane, off, p0, p1, p2, p3);
    write_4x4_row(plane, off + stride, p1, p2, p3, p4);
    write_4x4_row(plane, off + 2 * stride, p2, p3, p4, p5);
    write_4x4_row(plane, off + 3 * stride, p3, p4, p5, p6);
}

fn vp8_pred_b_rd(plane: u8[:], off: i64, stride: i64) {
    guard stride >= 4 && 3 * stride + 4 <= plane.len && off >= stride + 1 && off <= plane.len - (3 * stride + 4) else {
        return;
    }
    let a = off - stride;
    let l0 = plane[off - 1];
    let l1 = plane[off + stride - 1];
    let l2 = plane[off + 2 * stride - 1];
    let l3 = plane[off + 3 * stride - 1];
    let tl = plane[a - 1];
    let p0 = avg3_u8(l0, tl, plane[a]);
    let p1 = avg3_u8(tl, plane[a], plane[a + 1]);
    let p2 = avg3_u8(plane[a], plane[a + 1], plane[a + 2]);
    let p3 = avg3_u8(plane[a + 1], plane[a + 2], plane[a + 3]);
    let p4 = avg3_u8(l1, l0, tl);
    let p5 = avg3_u8(l2, l1, l0);
    let p6 = avg3_u8(l3, l2, l1);
    write_4x4_row(plane, off, p0, p1, p2, p3);
    write_4x4_row(plane, off + stride, p4, p0, p1, p2);
    write_4x4_row(plane, off + 2 * stride, p5, p4, p0, p1);
    write_4x4_row(plane, off + 3 * stride, p6, p5, p4, p0);
}

fn vp8_pred_b_vr(plane: u8[:], off: i64, stride: i64) {
    guard stride >= 4 && 3 * stride + 4 <= plane.len && off >= stride + 1 && off <= plane.len - (3 * stride + 4) else {
        return;
    }
    let a = off - stride;
    let tl = plane[a - 1];
    let l0 = plane[off - 1];
    let l1 = plane[off + stride - 1];
    let l2 = plane[off + 2 * stride - 1];
    let p0 = avg2_u8(tl, plane[a]);
    let p1 = avg2_u8(plane[a], plane[a + 1]);
    let p2 = avg2_u8(plane[a + 1], plane[a + 2]);
    let p3 = avg2_u8(plane[a + 2], plane[a + 3]);
    let p4 = avg3_u8(l0, tl, plane[a]);
    let p5 = avg3_u8(tl, plane[a], plane[a + 1]);
    let p6 = avg3_u8(plane[a], plane[a + 1], plane[a + 2]);
    let p7 = avg3_u8(plane[a + 1], plane[a + 2], plane[a + 3]);
    let p8 = avg3_u8(l1, l0, tl);
    let p9 = avg3_u8(l2, l1, l0);
    write_4x4_row(plane, off, p0, p1, p2, p3);
    write_4x4_row(plane, off + stride, p4, p5, p6, p7);
    write_4x4_row(plane, off + 2 * stride, p8, p0, p1, p2);
    write_4x4_row(plane, off + 3 * stride, p9, p4, p5, p6);
}

fn vp8_pred_b_vl(plane: u8[:], off: i64, stride: i64) {
    guard stride >= 8 && 3 * stride + 4 <= plane.len && off >= stride && off <= plane.len - (3 * stride + 4) else {
        return;
    }
    let a = off - stride;
    let p0 = avg2_u8(plane[a], plane[a + 1]);
    let p1 = avg2_u8(plane[a + 1], plane[a + 2]);
    let p2 = avg2_u8(plane[a + 2], plane[a + 3]);
    let p3 = avg2_u8(plane[a + 3], plane[a + 4]);
    let p4 = avg3_u8(plane[a], plane[a + 1], plane[a + 2]);
    let p5 = avg3_u8(plane[a + 1], plane[a + 2], plane[a + 3]);
    let p6 = avg3_u8(plane[a + 2], plane[a + 3], plane[a + 4]);
    let p7 = avg3_u8(plane[a + 3], plane[a + 4], plane[a + 5]);
    let p8 = avg3_u8(plane[a + 4], plane[a + 5], plane[a + 6]);
    let p9 = avg3_u8(plane[a + 5], plane[a + 6], plane[a + 7]);
    write_4x4_row(plane, off, p0, p1, p2, p3);
    write_4x4_row(plane, off + stride, p4, p5, p6, p7);
    write_4x4_row(plane, off + 2 * stride, p1, p2, p3, p8);
    write_4x4_row(plane, off + 3 * stride, p5, p6, p7, p9);
}

fn vp8_pred_b_hd(plane: u8[:], off: i64, stride: i64) {
    guard stride >= 4 && 3 * stride + 4 <= plane.len && off >= stride + 1 && off <= plane.len - (3 * stride + 4) else {
        return;
    }
    let a = off - stride;
    let tl = plane[a - 1];
    let l0 = plane[off - 1];
    let l1 = plane[off + stride - 1];
    let l2 = plane[off + 2 * stride - 1];
    let l3 = plane[off + 3 * stride - 1];
    let p0 = avg2_u8(l0, tl);
    let p1 = avg3_u8(l0, tl, plane[a]);
    let p2 = avg3_u8(tl, plane[a], plane[a + 1]);
    let p3 = avg3_u8(plane[a], plane[a + 1], plane[a + 2]);
    let p4 = avg2_u8(l1, l0);
    let p5 = avg3_u8(l1, l0, tl);
    let p6 = avg2_u8(l2, l1);
    let p7 = avg3_u8(l2, l1, l0);
    let p8 = avg2_u8(l3, l2);
    let p9 = avg3_u8(l3, l2, l1);
    write_4x4_row(plane, off, p0, p1, p2, p3);
    write_4x4_row(plane, off + stride, p4, p5, p0, p1);
    write_4x4_row(plane, off + 2 * stride, p6, p7, p4, p5);
    write_4x4_row(plane, off + 3 * stride, p8, p9, p6, p7);
}

fn vp8_pred_b_hu(plane: u8[:], off: i64, stride: i64) {
    guard stride >= 4 && 3 * stride + 4 <= plane.len && off >= 1 && off <= plane.len - (3 * stride + 4) else {
        return;
    }
    let l0 = plane[off - 1];
    let l1 = plane[off + stride - 1];
    let l2 = plane[off + 2 * stride - 1];
    let l3 = plane[off + 3 * stride - 1];
    let p0 = avg2_u8(l0, l1);
    let p1 = avg3_u8(l0, l1, l2);
    let p2 = avg2_u8(l1, l2);
    let p3 = avg3_u8(l1, l2, l3);
    let p4 = avg2_u8(l2, l3);
    let p5 = avg3_u8(l2, l3, l3);
    write_4x4_row(plane, off, p0, p1, p2, p3);
    write_4x4_row(plane, off + stride, p2, p3, p4, p5);
    write_4x4_row(plane, off + 2 * stride, p4, p5, l3, l3);
    write_4x4_row(plane, off + 3 * stride, l3, l3, l3, l3);
}

// Dispatches a 4x4 luma intra prediction mode onto `plane` at `off`.
fn vp8_predict_4x4(plane: u8[:], off: i64, stride: i64, mode: i32) {
    if mode == VP8_B_DC_PRED { vp8_pred_dc(plane, off, stride, 4); }
    else if mode == VP8_B_TM_PRED { vp8_pred_tm(plane, off, stride, 4); }
    else if mode == VP8_B_VE_PRED { vp8_pred_b_ve(plane, off, stride); }
    else if mode == VP8_B_HE_PRED { vp8_pred_b_he(plane, off, stride); }
    else if mode == VP8_B_LD_PRED { vp8_pred_b_ld(plane, off, stride); }
    else if mode == VP8_B_RD_PRED { vp8_pred_b_rd(plane, off, stride); }
    else if mode == VP8_B_VR_PRED { vp8_pred_b_vr(plane, off, stride); }
    else if mode == VP8_B_VL_PRED { vp8_pred_b_vl(plane, off, stride); }
    else if mode == VP8_B_HD_PRED { vp8_pred_b_hd(plane, off, stride); }
    else if mode == VP8_B_HU_PRED { vp8_pred_b_hu(plane, off, stride); }
}

// Dispatches a `16x16` (luma) or `8x8` (chroma) intra prediction mode (`DC`/`V`/`H`/`TM`).
inline fn vp8_predict_nxn(plane: u8[:], off: i64, stride: i64, n: i64, mode: i32) {
    if simd_enabled() && (n == 8 || n == 16) && mode >= 0 && mode <= 3 {
        ktv_vp8_predict_nxn(plane, off, stride, n, mode);
        return;
    }
    if mode == VP8_DC_PRED { vp8_pred_dc(plane, off, stride, n); }
    else if mode == VP8_V_PRED { vp8_pred_v(plane, off, stride, n); }
    else if mode == VP8_H_PRED { vp8_pred_h(plane, off, stride, n); }
    else if mode == VP8_TM_PRED { vp8_pred_tm(plane, off, stride, n); }
}

// Replicates the 4 above-right pixels of MB `(row, col)` down before `B_PRED` subblocks.
fn vp8_copy_down_bpred(plane: u8[:], mb_off: i64, stride: i64) {
    guard stride >= 20 && 12 * stride + 20 <= plane.len && mb_off >= stride && mb_off <= plane.len - (12 * stride + 20) else {
        return;
    }
    let src_off = mb_off + 16 - stride;
    for b in 1..4 {
        let dst_off = src_off + b * 4 * stride;
        for k in 4 { plane[dst_off + k] = plane[src_off + k]; }
    }
}

// Applies RFC 6386 Section 12.1 left-border out-of-frame pixel initialization (`col == 0`).
fn vp8_fixup_left(plane: u8[:], mb_off: i64, stride: i64, width: i64, row: i64, mode: i32) {
    guard width > 0 && width <= 16 && stride >= width && width * stride <= plane.len && mb_off >= stride + 1 &&
        mb_off <= plane.len - width * stride else {
        return;
    }
    if mode == VP8_DC_PRED && row > 0 {
        for i in width { plane[mb_off + i * stride - 1] = plane[mb_off - stride + i]; }
    } else {
        for i in -1..width { plane[mb_off + i * stride - 1] = 129; }
    }
}

// Applies RFC 6386 Section 12.1 above-border out-of-frame pixel initialization (`row == 0`).
fn vp8_fixup_above(plane: u8[:], mb_off: i64, stride: i64, width: i64, col: i64, mode: i32) {
    guard width > 0 && width <= 16 && stride >= width + 4 && width * stride <= plane.len && mb_off >= stride + 1 &&
        mb_off <= plane.len - width * stride else {
        return;
    }
    let abv = mb_off - stride;
    if mode == VP8_DC_PRED && col > 0 {
        for i in width { plane[abv + i] = plane[mb_off + i * stride - 1]; }
    } else {
        for i in -1..width { plane[abv + i] = 127; }
    }
    for k in 4 { plane[abv + width + k] = 127; }
}
