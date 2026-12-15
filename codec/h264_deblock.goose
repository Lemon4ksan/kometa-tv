// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 8.7 In-Loop Deblocking Filter:
// - Boundary strength bS derivation for 4x4 luma/chroma edges
// - Normal (bS=1..3) and strong intra (bS=4) filtering for vertical and horizontal edges
// - Macroblock raster deblocking respecting disable_deblocking_filter_idc (0, 1, 2)
namespace kometa_video;

extern fn ktv_h264_deblock_v_luma_normal(
    plane: u8[:],
    base:  i64,
    str:   i64,
    rows:  i64,
    alpha: i32,
    beta:  i32,
    tc0:   i32,
) = "ktv_h264_deblock_v_luma_normal";

extern fn ktv_h264_deblock_v_luma_strong(
    plane: u8[:],
    base:  i64,
    str:   i64,
    rows:  i64,
    alpha: i32,
    beta:  i32,
) = "ktv_h264_deblock_v_luma_strong";

extern fn ktv_h264_deblock_v_chroma_rows(
    plane:     u8[:],
    base:      i64,
    str:       i64,
    rows:      i64,
    alpha:     i32,
    beta:      i32,
    tc0:       i32,
    is_strong: i32,
) = "ktv_h264_deblock_v_chroma_rows";

extern fn ktv_h264_deblock_h_luma_normal_span(
    rm3:   const u8[:],
    rm2:   u8[:],
    rm1:   u8[:],
    r0:    u8[:],
    rp1:   u8[:],
    rp2:   const u8[:],
    start: i64,
    len:   i64,
    alpha: i32,
    beta:  i32,
    tc0:   i32,
) = "ktv_h264_deblock_h_luma_normal_span";

extern fn ktv_h264_deblock_h_luma_strong_span(
    rm4:   const u8[:],
    rm3:   u8[:],
    rm2:   u8[:],
    rm1:   u8[:],
    r0:    u8[:],
    rp1:   u8[:],
    rp2:   u8[:],
    rp3:   const u8[:],
    start: i64,
    len:   i64,
    alpha: i32,
    beta:  i32,
) = "ktv_h264_deblock_h_luma_strong_span";

extern fn ktv_h264_deblock_h_chroma_span(
    rm2:       const u8[:],
    rm1:       u8[:],
    r0:        u8[:],
    rp1:       const u8[:],
    start:     i64,
    len:       i64,
    alpha:     i32,
    beta:      i32,
    tc0:       i32,
    is_strong: i32,
) = "ktv_h264_deblock_h_chroma_span";

// Per-macroblock metadata needed by the H.264 deblocking filter pass.
struct H264MbDeblockInfo {
    slice_id:      i32  = 0,
    qp_y:          i8   = 26,
    qp_cb:         i8   = 26,
    qp_cr:         i8   = 26,
    disable_idc:   i8   = 0,
    filter_off_a:  i8   = 0,
    filter_off_b:  i8   = 0,
    is_intra:      bool = false,
    transform_8x8: bool = false,
    cbf_4x4_mask:  u16  = 0, // Bit `(by * 4 + bx)` = 1 if 4x4 block has non-zero coded coeffs.
}

const H264_ZERO_BS: i32[4] = [0; 4];

fn h264_abs_diff_u8(a: u8, b: u8) -> i32 {
    let ai: i32 = a;
    let bi: i32 = b;
    return iabs(ai - bi);
}

fn h264_deblock_delta_p0q0(p1: i32, p0: i32, q0: i32, q1: i32, tc: i32) -> u8, u8 {
    let delta = iclip((((q0 - p0) << 2) + (p1 - q1) + 4) >> 3, -tc, tc);
    return clamp_u8(p0 + delta), clamp_u8(q0 - delta);
}

fn h264_deblock_normal_apply(
    p2_u: u8,
    p1_u: u8,
    p0_u: u8,
    q0_u: u8,
    q1_u: u8,
    q2_u: u8,
    beta: i32,
    tc0:  i32,
) -> u8, u8, u8, u8 {
    let p2: i32 = p2_u;
    let p1: i32 = p1_u;
    let p0: i32 = p0_u;
    let q0: i32 = q0_u;
    let q1: i32 = q1_u;
    let q2: i32 = q2_u;
    var np1 = p1_u;
    var nq1 = q1_u;
    var tc: i32 = tc0;
    let p0q0_half = (p0 + q0 + 1) >> 1;
    if h264_abs_diff_u8(p2_u, p0_u) < beta {
        let dp1 = iclip((p2 + p0q0_half - (p1 << 1)) >> 1, -tc0, tc0);
        np1 = clamp_u8(p1 + dp1);
        tc += 1;
    }
    if h264_abs_diff_u8(q2_u, q0_u) < beta {
        let dq1 = iclip((q2 + p0q0_half - (q1 << 1)) >> 1, -tc0, tc0);
        nq1 = clamp_u8(q1 + dq1);
        tc += 1;
    }
    let np0, nq0 = h264_deblock_delta_p0q0(p1, p0, q0, q1, tc);
    return np1, np0, nq0, nq1;
}

inline fn h264_deblock_strong_chroma_px(v1_u: u8, v0_u: u8, o1_u: u8) -> u8 {
    let v1: i32 = v1_u;
    let v0: i32 = v0_u;
    let o1: i32 = o1_u;
    return ((2 * v1 + v0 + o1 + 2) >> 2) as! u8;
}

fn h264_deblock_chroma_tap(p1_u: u8, p0_u: u8, q0_u: u8, q1_u: u8, tc0: i32, is_strong: bool) -> u8, u8 {
    if is_strong {
        return h264_deblock_strong_chroma_px(p1_u, p0_u, q1_u), h264_deblock_strong_chroma_px(q1_u, q0_u, p1_u);
    }
    return h264_deblock_delta_p0q0(p1_u, p0_u, q0_u, q1_u, tc0 + 1);
}

fn h264_deblock_strong_side(
    v0:        i32,
    v1:        i32,
    v2:        i32,
    v3:        i32,
    o0:        i32,
    o1:        i32,
    small_gap: bool,
    beta:      i32,
) -> u8, u8, u8 {
    let diff2 = iabs(v2 - v0);
    if small_gap && diff2 < beta {
        let n0 = (v2 + 2 * v1 + 2 * v0 + 2 * o0 + o1 + 4) >> 3;
        let n1 = (v2 + v1 + v0 + o0 + 2) >> 2;
        let n2 = (2 * v3 + 3 * v2 + v1 + v0 + o0 + 4) >> 3;
        return n0 as! u8, n1 as! u8, n2 as! u8;
    }
    let n0 = (2 * v1 + v0 + o1 + 2) >> 2;
    return n0 as! u8, v1 as! u8, v2 as! u8;
}

fn h264_deblock_ab(qp_av: i32, off_a: i32, off_b: i32) -> i32, i32, i32 {
    let idx_a = iclip(qp_av + off_a, 0, 51);
    let idx_b = iclip(qp_av + off_b, 0, 51);
    guard idx_a >= 0 && idx_a < 52 && idx_b >= 0 && idx_b < 52 else { return 0, 0, 0; }
    let alpha: i32 = H264_DEBLOCK_ALPHA[idx_a];
    let beta:  i32 = H264_DEBLOCK_BETA[idx_b];
    return idx_a, alpha, beta;
}

fn h264_deblock_tc0(idx_a: i32, bsk: i32) -> i32 {
    guard idx_a >= 0 && idx_a < 52 && bsk >= 1 && bsk <= 3 else { return 0; }
    let tc_idx = idx_a * 3 + (bsk - 1);
    guard tc_idx >= 0 && tc_idx < 156 else { return 0; }
    return H264_DEBLOCK_TC0[tc_idx];
}

// Filters `rows` vertical luma edge taps (`bS = 1..3`) using one 6-byte window slice per row.
fn h264_deblock_v_luma_normal(
    plane: u8[:],
    base:  i64,
    str:   i64,
    rows:  i64,
    alpha: i32,
    beta:  i32,
    tc0:   i32,
) {
    guard alpha > 0 && beta > 0 && rows > 0 else { return; }
    if simd_enabled() {
        ktv_h264_deblock_v_luma_normal(plane, base, str, rows, alpha, beta, tc0);
        return;
    }
    var ro = base - 3;
    for _ in rows {
        guard ro >= 0 && ro + 6 <= plane.len else { return; }
        let w = plane[ro..(ro + 6)];
        ro += str;
        let p0_u = w[2];
        let q0_u = w[3];
        if h264_abs_diff_u8(p0_u, q0_u) >= alpha { continue; }
        let p1_u = w[1];
        let q1_u = w[4];
        if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { continue; }
        let np1, np0, nq0, nq1 = h264_deblock_normal_apply(w[0], p1_u, p0_u, q0_u, q1_u, w[5], beta, tc0);
        w[1] = np1;
        w[2] = np0;
        w[3] = nq0;
        w[4] = nq1;
    }
}

// Filters `rows` vertical luma edge taps (`bS = 4`) using one 8-byte window slice per row.
fn h264_deblock_v_luma_strong(plane: u8[:], base: i64, str: i64, rows: i64, alpha: i32, beta: i32) {
    guard alpha > 0 && beta > 0 && rows > 0 else { return; }
    if simd_enabled() {
        ktv_h264_deblock_v_luma_strong(plane, base, str, rows, alpha, beta);
        return;
    }
    var ro = base - 4;
    for _ in rows {
        guard ro >= 0 && ro + 8 <= plane.len else { return; }
        let w = plane[ro..(ro + 8)];
        ro += str;
        let p0_u = w[3];
        let q0_u = w[4];
        if h264_abs_diff_u8(p0_u, q0_u) >= alpha { continue; }
        let p1_u = w[2];
        let q1_u = w[5];
        if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { continue; }
        let small_gap = h264_abs_diff_u8(p0_u, q0_u) < ((alpha >> 2) + 2);
        let p3: i32 = w[0];
        let p2: i32 = w[1];
        let p1: i32 = p1_u;
        let p0: i32 = p0_u;
        let q0: i32 = q0_u;
        let q1: i32 = q1_u;
        let q2: i32 = w[6];
        let q3: i32 = w[7];
        let np0, np1, np2 = h264_deblock_strong_side(p0, p1, p2, p3, q0, q1, small_gap, beta);
        let nq0, nq1, nq2 = h264_deblock_strong_side(q0, q1, q2, q3, p0, p1, small_gap, beta);
        w[1] = np2;
        w[2] = np1;
        w[3] = np0;
        w[4] = nq0;
        w[5] = nq1;
        w[6] = nq2;
    }
}

fn h264_deblock_v_chroma_rows_scalar(
    plane:     u8[:],
    base:      i64,
    str:       i64,
    rows:      i64,
    alpha:     i32,
    beta:      i32,
    tc0:       i32,
    is_strong: bool,
) {
    var ro = base - 2;
    for _ in rows {
        guard ro >= 0 && ro + 4 <= plane.len else { return; }
        let w = plane[ro..(ro + 4)];
        ro += str;
        let p0_u = w[1];
        let q0_u = w[2];
        if h264_abs_diff_u8(p0_u, q0_u) >= alpha { continue; }
        let p1_u = w[0];
        let q1_u = w[3];
        if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { continue; }
        let np0, nq0 = h264_deblock_chroma_tap(p1_u, p0_u, q0_u, q1_u, tc0, is_strong);
        w[1] = np0;
        w[2] = nq0;
    }
}

// Filters `rows` vertical chroma edge taps using one 4-byte window slice per row.
fn h264_deblock_v_chroma_rows(
    plane:     u8[:],
    base:      i64,
    str:       i64,
    rows:      i64,
    alpha:     i32,
    beta:      i32,
    tc0:       i32,
    is_strong: bool,
) {
    guard alpha > 0 && beta > 0 && rows > 0 else { return; }
    if simd_enabled() {
        ktv_h264_deblock_v_chroma_rows(plane, base, str, rows, alpha, beta, tc0, if is_strong { 1 } else { 0 });
        return;
    }
    h264_deblock_v_chroma_rows_scalar(plane, base, str, rows, alpha, beta, tc0, is_strong);
}

// Filters a horizontal luma span (`bS = 1..3`) across pre-sliced rows with zero inner bounds checks.
fn h264_deblock_h_luma_normal_span(
    rm3:   const u8[:],
    rm2:   u8[:],
    rm1:   u8[:],
    r0:    u8[:],
    rp1:   u8[:],
    rp2:   const u8[:],
    start: i64,
    len:   i64,
    alpha: i32,
    beta:  i32,
    tc0:   i32,
) {
    let end = start + len;
    guard start >= 0 && len >= 1 && start <= end && end <= rm3.len && end <= rm2.len && end <= rm1.len else { return; }
    guard end <= r0.len && end <= rp1.len && end <= rp2.len else { return; }
    if simd_enabled() {
        ktv_h264_deblock_h_luma_normal_span(rm3, rm2, rm1, r0, rp1, rp2, start, len, alpha, beta, tc0);
        return;
    }
    for x in start..end {
        let p0_u = rm1[x];
        let q0_u = r0[x];
        if h264_abs_diff_u8(p0_u, q0_u) >= alpha { continue; }
        let p1_u = rm2[x];
        let q1_u = rp1[x];
        if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { continue; }
        let np1, np0, nq0, nq1 = h264_deblock_normal_apply(rm3[x], p1_u, p0_u, q0_u, q1_u, rp2[x], beta, tc0);
        rm2[x] = np1;
        rm1[x] = np0;
        r0[x] = nq0;
        rp1[x] = nq1;
    }
}

// Filters a horizontal luma span (`bS = 4`) across pre-sliced rows with zero inner bounds checks.
fn h264_deblock_h_luma_strong_span(
    rm4:   const u8[:],
    rm3:   u8[:],
    rm2:   u8[:],
    rm1:   u8[:],
    r0:    u8[:],
    rp1:   u8[:],
    rp2:   u8[:],
    rp3:   const u8[:],
    start: i64,
    len:   i64,
    alpha: i32,
    beta:  i32,
) {
    let end = start + len;
    guard start >= 0 && len >= 1 && start <= end && end <= rm4.len && end <= rm3.len && end <= rm2.len else { return; }
    guard end <= rm1.len && end <= r0.len && end <= rp1.len && end <= rp2.len && end <= rp3.len else { return; }
    if simd_enabled() {
        ktv_h264_deblock_h_luma_strong_span(rm4, rm3, rm2, rm1, r0, rp1, rp2, rp3, start, len, alpha, beta);
        return;
    }
    for x in start..end {
        let p0_u = rm1[x];
        let q0_u = r0[x];
        if h264_abs_diff_u8(p0_u, q0_u) >= alpha { continue; }
        let p1_u = rm2[x];
        let q1_u = rp1[x];
        if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { continue; }
        let small_gap = h264_abs_diff_u8(p0_u, q0_u) < ((alpha >> 2) + 2);
        let p3: i32 = rm4[x];
        let p2: i32 = rm3[x];
        let p1: i32 = p1_u;
        let p0: i32 = p0_u;
        let q0: i32 = q0_u;
        let q1: i32 = q1_u;
        let q2: i32 = rp2[x];
        let q3: i32 = rp3[x];
        let np0, np1, np2 = h264_deblock_strong_side(p0, p1, p2, p3, q0, q1, small_gap, beta);
        let nq0, nq1, nq2 = h264_deblock_strong_side(q0, q1, q2, q3, p0, p1, small_gap, beta);
        rm3[x] = np2;
        rm2[x] = np1;
        rm1[x] = np0;
        r0[x] = nq0;
        rp1[x] = nq1;
        rp2[x] = nq2;
    }
}

fn h264_deblock_h_luma_strong_edge(plane: u8[:], base: i64, str: i64, start: i64, len: i64, alpha: i32, beta: i32) {
    guard str > 0 && alpha > 0 && beta > 0 && start >= 0 && len >= 1 else { return; }
    let span = start + len;
    let n = plane.len;
    let o_m1 = base - str;
    let o_m2 = o_m1 - str;
    let o_m3 = o_m2 - str;
    let o_m4 = o_m3 - str;
    let o_p1 = base + str;
    let o_p2 = o_p1 + str;
    let o_p3 = o_p2 + str;
    guard o_m4 >= 0 && o_m3 >= 0 && o_m2 >= 0 && o_m1 >= 0 && base >= 0 && o_p1 >= 0 && o_p2 >= 0 && o_p3 >= 0 else {
        return;
    }
    guard o_m4 + span <= n && o_m3 + span <= n && o_m2 + span <= n && o_m1 + span <= n && base + span <= n
        && o_p1 + span <= n && o_p2 + span <= n && o_p3 + span <= n else {
        return;
    }
    h264_deblock_h_luma_strong_span(
        plane[o_m4..(o_m4 + span)], plane[o_m3..(o_m3 + span)], plane[o_m2..(o_m2 + span)],
        plane[o_m1..(o_m1 + span)], plane[base..(base + span)], plane[o_p1..(o_p1 + span)],
        plane[o_p2..(o_p2 + span)], plane[o_p3..(o_p3 + span)], start, len, alpha, beta,
    );
}

fn h264_deblock_h_luma_normal_edge(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    bs:      const i32[:],
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
    uni_tc0: i32,
) {
    guard str > 0 && alpha > 0 && beta > 0 else { return; }
    let n = plane.len;
    let o_m1 = base - str;
    let o_m2 = o_m1 - str;
    let o_m3 = o_m2 - str;
    let o_p1 = base + str;
    let o_p2 = o_p1 + str;
    guard o_m3 >= 0 && o_m2 >= 0 && o_m1 >= 0 && base >= 0 && o_p1 >= 0 && o_p2 >= 0 else { return; }
    guard o_m3 + 16 <= n && o_m2 + 16 <= n && o_m1 + 16 <= n && base + 16 <= n && o_p1 + 16 <= n
        && o_p2 + 16 <= n else {
        return;
    }
    let rm3 = plane[o_m3..(o_m3 + 16)];
    let rm2 = plane[o_m2..(o_m2 + 16)];
    let rm1 = plane[o_m1..(o_m1 + 16)];
    let r0 = plane[base..(base + 16)];
    let rp1 = plane[o_p1..(o_p1 + 16)];
    let rp2 = plane[o_p2..(o_p2 + 16)];
    if uni_tc0 >= 0 {
        h264_deblock_h_luma_normal_span(rm3, rm2, rm1, r0, rp1, rp2, 0, 16, alpha, beta, uni_tc0);
        return;
    }
    guard bs.len >= 4 else { return; }
    for k in 4 {
        let bsk = bs[k];
        if bsk >= 1 && bsk <= 3 {
            let tc0 = h264_deblock_tc0(idx_a, bsk);
            h264_deblock_h_luma_normal_span(rm3, rm2, rm1, r0, rp1, rp2, k * 4, 4, alpha, beta, tc0);
        } else if bsk == 4 {
            h264_deblock_h_luma_strong_edge(plane, base, str, k * 4, 4, alpha, beta);
        }
    }
}

// Filters a horizontal chroma span across pre-sliced rows with zero inner bounds checks.
fn h264_deblock_h_chroma_span(
    rm2:       const u8[:],
    rm1:       u8[:],
    r0:        u8[:],
    rp1:       const u8[:],
    start:     i64,
    len:       i64,
    alpha:     i32,
    beta:      i32,
    tc0:       i32,
    is_strong: bool,
) {
    let end = start + len;
    guard start >= 0 && len >= 1 && start <= end && end <= rm2.len && end <= rm1.len && end <= r0.len
        && end <= rp1.len else {
        return;
    }
    if simd_enabled() {
        ktv_h264_deblock_h_chroma_span(rm2, rm1, r0, rp1, start, len, alpha, beta, tc0, if is_strong { 1 } else { 0 });
        return;
    }
    for x in start..end {
        let p0_u = rm1[x];
        let q0_u = r0[x];
        if h264_abs_diff_u8(p0_u, q0_u) >= alpha { continue; }
        let p1_u = rm2[x];
        let q1_u = rp1[x];
        if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { continue; }
        let np0, nq0 = h264_deblock_chroma_tap(p1_u, p0_u, q0_u, q1_u, tc0, is_strong);
        rm1[x] = np0;
        r0[x] = nq0;
    }
}

fn h264_deblock_h_chroma_edge(
    plane:  u8[:],
    base:   i64,
    str:    i64,
    bs:     const i32[:],
    alpha:  i32,
    beta:   i32,
    idx_a:  i32,
    uni_bs: i32,
) {
    guard str > 0 && alpha > 0 && beta > 0 else { return; }
    let n = plane.len;
    let o_m1 = base - str;
    let o_m2 = o_m1 - str;
    let o_p1 = base + str;
    guard o_m2 >= 0 && o_m1 >= 0 && base >= 0 && o_p1 >= 0 else { return; }
    guard o_m2 + 8 <= n && o_m1 + 8 <= n && base + 8 <= n && o_p1 + 8 <= n else { return; }
    let rm2 = plane[o_m2..(o_m2 + 8)];
    let rm1 = plane[o_m1..(o_m1 + 8)];
    let r0 = plane[base..(base + 8)];
    let rp1 = plane[o_p1..(o_p1 + 8)];
    if uni_bs >= 1 {
        let tc0 = h264_deblock_tc0(idx_a, uni_bs);
        h264_deblock_h_chroma_span(rm2, rm1, r0, rp1, 0, 8, alpha, beta, tc0, uni_bs == 4);
        return;
    }
    guard bs.len >= 4 else { return; }
    for k in 4 {
        let bsk = bs[k];
        if bsk <= 0 { continue; }
        let tc0 = h264_deblock_tc0(idx_a, bsk);
        h264_deblock_h_chroma_span(rm2, rm1, r0, rp1, k * 2, 2, alpha, beta, tc0, bsk == 4);
    }
}

fn h264_mv_delta_ge4(mva: H264Mv, mvb: H264Mv) -> bool {
    return iabs(mva.x - mvb.x) >= 4 || iabs(mva.y - mvb.y) >= 4;
}

fn h264_mv_differs(mva: H264Mv, mvb: H264Mv) -> bool {
    if mva.ref_id != mvb.ref_id { return true; }
    if mva.ref_id < 0 && mvb.ref_id < 0 && mva.ref_idx != mvb.ref_idx { return true; }
    return h264_mv_delta_ge4(mva, mvb);
}

fn h264_mv_matched_differs(p0: H264Mv, p1: H264Mv, r0: H264Mv, r1: H264Mv) -> bool {
    return (p0.ref_id >= 0 && h264_mv_delta_ge4(p0, r0)) || (p1.ref_id >= 0 && h264_mv_delta_ge4(p1, r1));
}

fn h264_mv_pair_differs(p0: H264Mv, p1: H264Mv, q0: H264Mv, q1: H264Mv) -> bool {
    if p0.ref_id == q0.ref_id && p1.ref_id == q1.ref_id {
        if p0.ref_id >= 0 && p0.ref_id == p1.ref_id {
            let d_same = h264_mv_delta_ge4(p0, q0) || h264_mv_delta_ge4(p1, q1);
            let d_swap = h264_mv_delta_ge4(p0, q1) || h264_mv_delta_ge4(p1, q0);
            return d_same && d_swap;
        }
        return h264_mv_matched_differs(p0, p1, q0, q1);
    }
    if p0.ref_id == q1.ref_id && p1.ref_id == q0.ref_id {
        return h264_mv_matched_differs(p0, p1, q1, q0);
    }
    return true;
}

fn h264_mv_pair_bs_at(
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
    p_mvi:   i64,
    q_mvi:   i64,
) -> i32 {
    guard p_mvi >= 0 && p_mvi < mv_grid.len && q_mvi >= 0 && q_mvi < mv_grid.len else { return 0; }
    if use_l1 && p_mvi < mv_l1.len && q_mvi < mv_l1.len {
        return if h264_mv_pair_differs(mv_grid[p_mvi], mv_l1[p_mvi], mv_grid[q_mvi], mv_l1[q_mvi]) { 1 } else { 0 };
    }
    return if h264_mv_differs(mv_grid[p_mvi], mv_grid[q_mvi]) { 1 } else { 0 };
}

fn h264_edge_inter_bs(
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    q_gx:    i64,
    q_gy:    i64,
    p_gx:    i64,
    p_gy:    i64,
    mb_w:    i64,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) -> i32 {
    let q_bit: u16 = 1 << (((q_gy & 3) * 4 + (q_gx & 3)) as! i32);
    let p_bit: u16 = 1 << (((p_gy & 3) * 4 + (p_gx & 3)) as! i32);
    if (qm.cbf_4x4_mask & q_bit) != 0 || (pm.cbf_4x4_mask & p_bit) != 0 {
        return 2;
    }
    let s4 = mb_w * 4;
    return h264_mv_pair_bs_at(mv_grid, mv_l1, use_l1, p_gy * s4 + p_gx, q_gy * s4 + q_gx);
}

// Computes boundary strength bS (0..4) for segment `seg` (0..3) of edge `edge_idx` (0..3).
// For vertical edges (`is_vert=true`), edge `edge_idx` sits at column `bx=edge_idx`, row `by=seg`.
fn h264_edge_intra_bs(edge_idx: i64) -> i32 {
    return if edge_idx == 0 { 4 } else { 3 };
}

fn h264_edge_bs_coords(mb_x: i64, mb_y: i64, edge_idx: i64, seg: i64, is_vert: bool) -> i64, i64, i64, i64 {
    if is_vert {
        let qx = mb_x * 4 + edge_idx;
        let qy = mb_y * 4 + seg;
        return qx, qy, qx - 1, qy;
    }
    let qx = mb_x * 4 + seg;
    let qy = mb_y * 4 + edge_idx;
    return qx, qy, qx, qy - 1;
}

fn h264_edge_bs_ex(
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    seg:      i64,
    is_vert:  bool,
    mb_w:     i64,
    mb_info:  const H264MbDeblockInfo[:],
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
    use_l1:   bool,
) -> i32 {
    let q_gx, q_gy, p_gx, p_gy = h264_edge_bs_coords(mb_x, mb_y, edge_idx, seg, is_vert);
    if p_gx < 0 || p_gy < 0 { return 0; }
    let q_mb_idx = mb_y * mb_w + mb_x;
    let p_mb_idx = (p_gy >> 2) * mb_w + (p_gx >> 2);
    guard q_mb_idx >= 0 && q_mb_idx < mb_info.len && p_mb_idx >= 0 && p_mb_idx < mb_info.len else { return 0; }

    let qm .= mb_info[q_mb_idx];
    let pm .= mb_info[p_mb_idx];
    if qm.is_intra || pm.is_intra { return h264_edge_intra_bs(edge_idx); }
    return h264_edge_inter_bs(pm, qm, q_gx, q_gy, p_gx, p_gy, mb_w, mv_grid, mv_l1, use_l1);
}

fn h264_edge_bs(
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    seg:      i64,
    is_vert:  bool,
    mb_w:     i64,
    mb_info:  const H264MbDeblockInfo[:],
    mv_grid:  const H264Mv[:],
) -> i32 {
    return h264_edge_bs_ex(mb_x, mb_y, edge_idx, seg, is_vert, mb_w, mb_info, mv_grid, mv_grid, false);
}

fn h264_edge_inter_bs_v(
    p_cbf_u:  u16,
    q_cbf_u:  u16,
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    mb_w:     i64,
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
    use_l1:   bool,
    bs_out:   i32[:],
) {
    guard bs_out.len >= 4 && edge_idx >= 0 && edge_idx < 4 else { return; }
    let p_cbf: i32 = p_cbf_u;
    let q_cbf: i32 = q_cbf_u;
    let p_bx:  i32 = ((edge_idx - 1) & 3) as! i32;
    let cbf_col = ((q_cbf >> (edge_idx as! i32)) | (p_cbf >> p_bx)) & 0x1111;
    if cbf_col == 0x1111 {
        fill(bs_out[0..4], 2);
        return;
    }
    let p_gx = mb_x * 4 + edge_idx - 1;
    if p_gx < 0 {
        fill(bs_out[0..4], 0);
        return;
    }
    let s4 = mb_w * 4;
    var p_mvi = (mb_y * 4) * s4 + p_gx;
    for seg in 4 {
        if ((cbf_col >> ((seg * 4) as! i32)) & 1) != 0 {
            bs_out[seg] = 2;
        } else {
            bs_out[seg] = h264_mv_pair_bs_at(mv_grid, mv_l1, use_l1, p_mvi, p_mvi + 1);
        }
        p_mvi += s4;
    }
}

fn h264_edge_bs_h_l0(cbf_row: i32, p_mv: const H264Mv[:], q_mv: const H264Mv[:], bs_out: i32[:]) {
    guard bs_out.len >= 4 && p_mv.len >= 4 && q_mv.len >= 4 else { return; }
    for seg in 4 {
        if ((cbf_row >> (seg as! i32)) & 1) != 0 {
            bs_out[seg] = 2;
        } else {
            bs_out[seg] = if h264_mv_differs(p_mv[seg], q_mv[seg]) { 1 } else { 0 };
        }
    }
}

fn h264_edge_bs_h_b(
    cbf_row: i32,
    p_mv:    const H264Mv[:],
    q_mv:    const H264Mv[:],
    p_l1:    const H264Mv[:],
    q_l1:    const H264Mv[:],
    bs_out:  i32[:],
) {
    guard bs_out.len >= 4 && p_mv.len >= 4 && q_mv.len >= 4 && p_l1.len >= 4 && q_l1.len >= 4 else { return; }
    for seg in 4 {
        if ((cbf_row >> (seg as! i32)) & 1) != 0 {
            bs_out[seg] = 2;
        } else {
            bs_out[seg] = if h264_mv_pair_differs(p_mv[seg], p_l1[seg], q_mv[seg], q_l1[seg]) { 1 } else { 0 };
        }
    }
}

fn h264_edge_inter_bs_h(
    p_cbf_u:  u16,
    q_cbf_u:  u16,
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    mb_w:     i64,
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
    use_l1:   bool,
    bs_out:   i32[:],
) {
    guard bs_out.len >= 4 && edge_idx >= 0 && edge_idx < 4 else { return; }
    let p_cbf: i32 = p_cbf_u;
    let q_cbf: i32 = q_cbf_u;
    let p_by:  i32 = ((edge_idx - 1) & 3) as! i32;
    let cbf_row = ((q_cbf >> ((edge_idx * 4) as! i32)) | (p_cbf >> (p_by * 4))) & 0xF;
    if cbf_row == 0xF {
        fill(bs_out[0..4], 2);
        return;
    }
    let q_gy = mb_y * 4 + edge_idx;
    let p_gy = q_gy - 1;
    if p_gy < 0 {
        fill(bs_out[0..4], 0);
        return;
    }
    let s4 = mb_w * 4;
    let q_gx0 = mb_x * 4;
    let q0 = q_gy * s4 + q_gx0;
    let p0 = p_gy * s4 + q_gx0;
    guard q0 >= 0 && q0 + 4 <= mv_grid.len && p0 >= 0 && p0 + 4 <= mv_grid.len else {
        fill(bs_out[0..4], 0);
        return;
    }
    let q_mv = mv_grid[q0..(q0 + 4)];
    let p_mv = mv_grid[p0..(p0 + 4)];
    if use_l1 && q0 + 4 <= mv_l1.len && p0 + 4 <= mv_l1.len {
        h264_edge_bs_h_b(cbf_row, p_mv, q_mv, mv_l1[p0..(p0 + 4)], mv_l1[q0..(q0 + 4)], bs_out);
        return;
    }
    h264_edge_bs_h_l0(cbf_row, p_mv, q_mv, bs_out);
}

fn h264_deblock_luma_uniform(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    is_vert: bool,
    bsk:     i32,
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
    tc0_in:  i32,
) {
    if alpha == 0 || beta == 0 || str <= 0 || bsk <= 0 { return; }
    if bsk == 4 {
        if is_vert {
            h264_deblock_v_luma_strong(plane, base, str, 16, alpha, beta);
        } else {
            h264_deblock_h_luma_strong_edge(plane, base, str, 0, 16, alpha, beta);
        }
        return;
    }
    let tc0 = if tc0_in >= 0 { tc0_in } else { h264_deblock_tc0(idx_a, bsk) };
    if is_vert {
        h264_deblock_v_luma_normal(plane, base, str, 16, alpha, beta, tc0);
        return;
    }
    h264_deblock_h_luma_normal_edge(plane, base, str, H264_ZERO_BS[..], alpha, beta, idx_a, tc0);
}

fn h264_deblock_luma_segs(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    is_vert: bool,
    bs:      const i32[:],
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
) {
    guard alpha > 0 && beta > 0 && str > 0 && bs.len >= 4 else { return; }
    if !is_vert {
        h264_deblock_h_luma_normal_edge(plane, base, str, bs, alpha, beta, idx_a, -1);
        return;
    }
    for k in 4 {
        let bsk = bs[k];
        if bsk <= 0 { continue; }
        let seg_base = base + (k * 4) * str;
        if bsk == 4 {
            h264_deblock_v_luma_strong(plane, seg_base, str, 4, alpha, beta);
        } else {
            h264_deblock_v_luma_normal(plane, seg_base, str, 4, alpha, beta, h264_deblock_tc0(idx_a, bsk));
        }
    }
}

fn h264_deblock_chroma_plane(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    is_vert: bool,
    bs:      const i32[:],
    uni_bs:  i32,
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
) {
    if alpha == 0 || beta == 0 || str <= 0 { return; }
    if !is_vert {
        h264_deblock_h_chroma_edge(plane, base, str, bs, alpha, beta, idx_a, uni_bs);
        return;
    }
    if uni_bs >= 1 {
        let tc0 = h264_deblock_tc0(idx_a, uni_bs);
        h264_deblock_v_chroma_rows(plane, base, str, 8, alpha, beta, tc0, uni_bs == 4);
        return;
    }
    guard bs.len >= 4 else { return; }
    for k in 4 {
        let bsk = bs[k];
        if bsk <= 0 { continue; }
        let tc0 = h264_deblock_tc0(idx_a, bsk);
        h264_deblock_v_chroma_rows(plane, base + (k * 2) * str, str, 2, alpha, beta, tc0, bsk == 4);
    }
}

inline fn h264_qp_avg(a: i8, b: i8) -> i32 {
    let ai: i32 = a;
    let bi: i32 = b;
    return (ai + bi + 1) >> 1;
}

fn h264_deblock_chroma_edge(
    u_plane: u8[:],
    v_plane: u8[:],
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    edge:    i64,
    is_vert: bool,
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    bs:      const i32[:],
    uni_bs:  i32,
) {
    guard c_str > 0 else { return; }
    let c_edge = (mb_y * 8) * c_str + mb_x * 8 + (if is_vert { edge * 2 } else { edge * 2 * c_str });
    let qp_u = h264_qp_avg(pm.qp_cb, qm.qp_cb);
    let qp_v = h264_qp_avg(pm.qp_cr, qm.qp_cr);
    let off_a: i32 = qm.filter_off_a;
    let off_b: i32 = qm.filter_off_b;
    let idx_u, alpha_u, beta_u = h264_deblock_ab(qp_u, off_a, off_b);
    if alpha_u != 0 && beta_u != 0 {
        h264_deblock_chroma_plane(u_plane, c_edge, c_str, is_vert, bs, uni_bs, alpha_u, beta_u, idx_u);
    }
    if qp_v == qp_u {
        if alpha_u != 0 && beta_u != 0 {
            h264_deblock_chroma_plane(v_plane, c_edge, c_str, is_vert, bs, uni_bs, alpha_u, beta_u, idx_u);
        }
        return;
    }
    let idx_v, alpha_v, beta_v = h264_deblock_ab(qp_v, off_a, off_b);
    if alpha_v != 0 && beta_v != 0 {
        h264_deblock_chroma_plane(v_plane, c_edge, c_str, is_vert, bs, uni_bs, alpha_v, beta_v, idx_v);
    }
}

fn h264_deblock_edge_uniform(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    edge:    i64,
    is_vert: bool,
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    bsk:     i32,
    idx_a_y: i32,
    alpha_y: i32,
    beta_y:  i32,
    tc0_y:   i32,
) {
    if alpha_y != 0 && beta_y != 0 && y_str > 0 {
        let y_edge = (mb_y * 16) * y_str + mb_x * 16 + (if is_vert { edge * 4 } else { edge * 4 * y_str });
        h264_deblock_luma_uniform(y_plane, y_edge, y_str, is_vert, bsk, alpha_y, beta_y, idx_a_y, tc0_y);
    }
    if (edge & 1) == 0 && c_str > 0 {
        h264_deblock_chroma_edge(u_plane, v_plane, c_str, mb_x, mb_y, edge, is_vert, pm, qm, H264_ZERO_BS[..], bsk);
    }
}

fn h264_deblock_edge_with_bs(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    edge:    i64,
    is_vert: bool,
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    bs:      const i32[:],
    idx_a_y: i32,
    alpha_y: i32,
    beta_y:  i32,
) {
    guard bs.len >= 4 else { return; }
    let b0 = bs[0];
    if b0 == bs[1] && b0 == bs[2] && b0 == bs[3] {
        if b0 > 0 {
            h264_deblock_edge_uniform(
                y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, edge, is_vert, pm, qm, b0, idx_a_y, alpha_y,
                beta_y, -1,
            );
        }
        return;
    }
    if alpha_y != 0 && beta_y != 0 && y_str > 0 {
        let y_edge = (mb_y * 16) * y_str + mb_x * 16 + (if is_vert { edge * 4 } else { edge * 4 * y_str });
        h264_deblock_luma_segs(y_plane, y_edge, y_str, is_vert, bs, alpha_y, beta_y, idx_a_y);
    }
    if (edge & 1) == 0 && c_str > 0 {
        h264_deblock_chroma_edge(u_plane, v_plane, c_str, mb_x, mb_y, edge, is_vert, pm, qm, bs, -1);
    }
}

fn h264_deblock_mb_edge0(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) {
    if qm.disable_idc == 2 && qm.slice_id != pm.slice_id { return; }
    let off_a: i32 = qm.filter_off_a;
    let off_b: i32 = qm.filter_off_b;
    if qm.is_intra || pm.is_intra {
        let qp_y_av = h264_qp_avg(pm.qp_y, qm.qp_y);
        let idx_a, alpha, beta = h264_deblock_ab(qp_y_av, off_a, off_b);
        h264_deblock_edge_uniform(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, 0, is_vert, pm, qm, 4, idx_a, alpha, beta, 0,
        );
        return;
    }
    var bs: i32[4] = [0; 4];
    if is_vert {
        h264_edge_inter_bs_v(pm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, 0, mb_w, mv_grid, mv_l1, use_l1, bs[..]);
    } else {
        h264_edge_inter_bs_h(pm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, 0, mb_w, mv_grid, mv_l1, use_l1, bs[..]);
    }
    if (bs[0] | bs[1] | bs[2] | bs[3]) == 0 { return; }
    let qp_y_av = h264_qp_avg(pm.qp_y, qm.qp_y);
    let idx_a, alpha, beta = h264_deblock_ab(qp_y_av, off_a, off_b);
    h264_deblock_edge_with_bs(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, 0, is_vert, pm, qm, bs[..], idx_a, alpha, beta,
    );
}

fn h264_deblock_mb_intra_internal_pass(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    is_vert: bool,
    qm:      const H264MbDeblockInfo&,
    idx_a_y: i32,
    alpha_y: i32,
    beta_y:  i32,
    tc0_y3:  i32,
) {
    if alpha_y != 0 && beta_y != 0 && y_str > 0 {
        let base = (mb_y * 16) * y_str + mb_x * 16;
        let step_edge = if is_vert { 4 } else { 4 * y_str };
        if !qm.transform_8x8 {
            h264_deblock_luma_uniform(y_plane, base + step_edge, y_str, is_vert, 3, alpha_y, beta_y, idx_a_y, tc0_y3);
        }
        h264_deblock_luma_uniform(y_plane, base + 2 * step_edge, y_str, is_vert, 3, alpha_y, beta_y, idx_a_y, tc0_y3);
        if !qm.transform_8x8 {
            h264_deblock_luma_uniform(
                y_plane, base + 3 * step_edge, y_str, is_vert, 3, alpha_y, beta_y, idx_a_y, tc0_y3,
            );
        }
    }
    if c_str > 0 {
        h264_deblock_chroma_edge(u_plane, v_plane, c_str, mb_x, mb_y, 2, is_vert, qm, qm, H264_ZERO_BS[..], 3);
    }
}

fn h264_deblock_mb_inter_internal_pass(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    qm:      const H264MbDeblockInfo&,
    idx_a_y: i32,
    alpha_y: i32,
    beta_y:  i32,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) {
    let y_off = alpha_y == 0 || beta_y == 0;
    var bs: i32[4] = [0; 4];
    for edge in 1..4 {
        let is_odd = (edge & 1) != 0;
        if is_odd && (qm.transform_8x8 || y_off) { continue; }
        if is_vert {
            h264_edge_inter_bs_v(
                qm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, edge, mb_w, mv_grid, mv_l1, use_l1, bs[..],
            );
        } else {
            h264_edge_inter_bs_h(
                qm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, edge, mb_w, mv_grid, mv_l1, use_l1, bs[..],
            );
        }
        if (bs[0] | bs[1] | bs[2] | bs[3]) == 0 { continue; }
        h264_deblock_edge_with_bs(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, edge, is_vert, qm, qm, bs[..], idx_a_y, alpha_y,
            beta_y,
        );
    }
}

fn h264_deblock_mb(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    pm_left: const H264MbDeblockInfo&,
    pm_top:  const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) {
    if qm.disable_idc == 1 { return; }
    let qy: i32 = qm.qp_y;
    let oa: i32 = qm.filter_off_a;
    let ob: i32 = qm.filter_off_b;
    let idx_a_y, alpha_y, beta_y = h264_deblock_ab(qy, oa, ob);
    if qm.is_intra {
        let tc0_y3 = h264_deblock_tc0(idx_a_y, 3);
        if mb_x > 0 {
            h264_deblock_mb_edge0(
                y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, true, pm_left, qm, mv_grid, mv_l1, use_l1,
            );
        }
        h264_deblock_mb_intra_internal_pass(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, true, qm, idx_a_y, alpha_y, beta_y, tc0_y3,
        );
        if mb_y > 0 {
            h264_deblock_mb_edge0(
                y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, false, pm_top, qm, mv_grid, mv_l1, use_l1,
            );
        }
        h264_deblock_mb_intra_internal_pass(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, false, qm, idx_a_y, alpha_y, beta_y, tc0_y3,
        );
        return;
    }
    if mb_x > 0 {
        h264_deblock_mb_edge0(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, true, pm_left, qm, mv_grid, mv_l1, use_l1,
        );
    }
    h264_deblock_mb_inter_internal_pass(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, true, qm, idx_a_y, alpha_y, beta_y, mv_grid,
        mv_l1, use_l1,
    );
    if mb_y > 0 {
        h264_deblock_mb_edge0(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, false, pm_top, qm, mv_grid, mv_l1, use_l1,
        );
    }
    h264_deblock_mb_inter_internal_pass(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, false, qm, idx_a_y, alpha_y, beta_y, mv_grid,
        mv_l1, use_l1,
    );
}

fn h264_deblock_mb_row(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_y:    i64,
    mb_w:    i64,
    mb_row:  const H264MbDeblockInfo[:],
    top_row: const H264MbDeblockInfo[:],
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) {
    guard mb_w > 0 && mb_row.len >= mb_w && top_row.len >= mb_w else { return; }
    let qm0 .= mb_row[0];
    let top0 .= top_row[0];
    h264_deblock_mb(y_plane, u_plane, v_plane, y_str, c_str, 0, mb_y, mb_w, qm0, top0, qm0, mv_grid, mv_l1, use_l1);
    for mb_x in 1..mb_w {
        let qm .= mb_row[mb_x];
        let pm_left .= mb_row[mb_x - 1];
        let pm_top .= top_row[mb_x];
        h264_deblock_mb(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, pm_left, pm_top, qm, mv_grid, mv_l1, use_l1,
        );
    }
}

fn h264_deblock_frame_impl(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_w:    i64,
    mb_h:    i64,
    mb_info: const H264MbDeblockInfo[:],
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) {
    guard mb_w > 0 && mb_h > 0 && mb_info.len >= mb_w * mb_h && mv_grid.len >= mb_w * mb_h * 16 else {
        return;
    }
    if use_l1 && mv_l1.len < mb_w * mb_h * 16 { return; }
    for mb_y in mb_h {
        let row0 = mb_y * mb_w;
        let top0 = if mb_y > 0 { row0 - mb_w } else { 0 };
        guard row0 >= 0 && row0 + mb_w <= mb_info.len && top0 >= 0 && top0 + mb_w <= mb_info.len else { return; }
        h264_deblock_mb_row(
            y_plane, u_plane, v_plane, y_str, c_str, mb_y, mb_w,
            mb_info[row0..(row0 + mb_w)], mb_info[top0..(top0 + mb_w)], mv_grid, mv_l1, use_l1,
        );
    }
}

fn h264_deblock_frame_b(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_w:    i64,
    mb_h:    i64,
    mb_info: const H264MbDeblockInfo[:],
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
) {
    h264_deblock_frame_impl(
        y_plane, u_plane, v_plane, y_str, c_str, mb_w, mb_h, mb_info, mv_grid, mv_l1, true,
    );
}

// Applies full ITU-T H.264 Section 8.7 in-loop deblocking to a decoded 4:2:0 frame in MB raster order.
fn h264_deblock_frame(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_w:    i64,
    mb_h:    i64,
    mb_info: const H264MbDeblockInfo[:],
    mv_grid: const H264Mv[:],
) {
    h264_deblock_frame_impl(
        y_plane, u_plane, v_plane, y_str, c_str, mb_w, mb_h, mb_info, mv_grid, mv_grid, false,
    );
}
