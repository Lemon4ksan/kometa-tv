// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 8.7 In-Loop Deblocking Filter:
// - Boundary strength bS derivation for 4x4 luma/chroma edges
// - Normal (bS=1..3) and strong intra (bS=4) filtering for vertical and horizontal edges
// - Macroblock raster deblocking respecting disable_deblocking_filter_idc (0, 1, 2)
namespace kometa_video;

extern fn ktv_h264_deblock_mb_avx2(
    y_plane:   u8[:],
    u_plane:   u8[:],
    v_plane:   u8[:],
    mb_x:      i64,
    mb_y:      i64,
    y_str:     i64,
    c_str:     i64,
    v_bs:      i64,
    h_bs:      i64,
    qp_params: const i32[:],
) = "ktv_h264_deblock_mb_avx2";

extern fn ktv_h264_deblock_mb_inter(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    mb_x:    i64,
    mb_y:    i64,
    y_str:   i64,
    c_str:   i64,
    v_bs:    i64,
    h_bs:    i64,
    idx_y:   i32,
    alpha_y: i32,
    beta_y:  i32,
    idx_u:   i32,
    alpha_u: i32,
    beta_u:  i32,
    idx_v:   i32,
    alpha_v: i32,
    beta_v:  i32,
) = "ktv_h264_deblock_mb_inter";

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

extern fn ktv_h264_deblock_h_luma_bs(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
    bs_pack: i32,
) = "ktv_h264_deblock_h_luma_bs";

extern fn ktv_h264_deblock_v_luma_bs(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
    bs_pack: i32,
) = "ktv_h264_deblock_v_luma_bs";

extern fn ktv_h264_deblock_luma_intra_internal(
    plane:   u8[:],
    mb_base: i64,
    str:     i64,
    is_vert: i32,
    alpha:   i32,
    beta:    i32,
    tc0:     i32,
    is_8x8:  i32,
) = "ktv_h264_deblock_luma_intra_internal";

extern fn ktv_h264_deblock_h_chroma_pair(
    u_plane: u8[:],
    v_plane: u8[:],
    base:    i64,
    str:     i64,
    alpha_u: i32,
    beta_u:  i32,
    idx_u:   i32,
    alpha_v: i32,
    beta_v:  i32,
    idx_v:   i32,
    bs_pack: i32,
) = "ktv_h264_deblock_h_chroma_pair";

extern fn ktv_h264_deblock_v_chroma_pair(
    u_plane: u8[:],
    v_plane: u8[:],
    base:    i64,
    str:     i64,
    alpha_u: i32,
    beta_u:  i32,
    idx_u:   i32,
    alpha_v: i32,
    beta_v:  i32,
    idx_v:   i32,
    bs_pack: i32,
) = "ktv_h264_deblock_v_chroma_pair";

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
    mv_uniform:    bool = false,
    cbf_4x4_mask:  u16  = 0, // Bit `(by * 4 + bx)` = 1 if 4x4 block has non-zero coded coeffs.
}

inline fn h264_abs_diff_u8(a: u8, b: u8) -> i32 {
    let ai: i32 = a;
    let bi: i32 = b;
    return abs(ai - bi);
}

checkfree inline fn h264_deblock_clamp_i32(v: i32, lo: i32, hi: i32) -> i32 {
    return if v < lo { lo } else if v > hi { hi } else { v };
}

inline fn h264_deblock_delta_p0q0(p1: i32, p0: i32, q0: i32, q1: i32, tc: i32, np0: u8&, nq0: u8&) {
    let delta = h264_deblock_clamp_i32((((q0 - p0) << 2) + (p1 - q1) + 4) >> 3, -tc, tc);
    np0 = clamp_u8(p0 + delta);
    nq0 = clamp_u8(q0 - delta);
}

inline fn h264_deblock_normal_apply(
    p2_u: u8,
    p1_u: u8,
    p0_u: u8,
    q0_u: u8,
    q1_u: u8,
    q2_u: u8,
    beta: i32,
    tc0:  i32,
    np1:  u8&,
    np0:  u8&,
    nq0:  u8&,
    nq1:  u8&,
) {
    let p2: i32 = p2_u;
    let p1: i32 = p1_u;
    let p0: i32 = p0_u;
    let q0: i32 = q0_u;
    let q1: i32 = q1_u;
    let q2: i32 = q2_u;
    np1 = p1_u;
    nq1 = q1_u;
    var tc: i32 = tc0;
    let p0q0_half = (p0 + q0 + 1) >> 1;
    if h264_abs_diff_u8(p2_u, p0_u) < beta {
        let dp1 = h264_deblock_clamp_i32((p2 + p0q0_half - (p1 << 1)) >> 1, -tc0, tc0);
        np1 = clamp_u8(p1 + dp1);
        tc += 1;
    }
    if h264_abs_diff_u8(q2_u, q0_u) < beta {
        let dq1 = h264_deblock_clamp_i32((q2 + p0q0_half - (q1 << 1)) >> 1, -tc0, tc0);
        nq1 = clamp_u8(q1 + dq1);
        tc += 1;
    }
    h264_deblock_delta_p0q0(p1, p0, q0, q1, tc, np0, nq0);
}

inline fn h264_deblock_strong_chroma_px(v1_u: u8, v0_u: u8, o1_u: u8) -> u8 {
    let v1: i32 = v1_u;
    let v0: i32 = v0_u;
    let o1: i32 = o1_u;
    return ((2 * v1 + v0 + o1 + 2) >> 2) as! u8;
}

inline fn h264_deblock_chroma_tap(
    p1_u:      u8,
    p0_u:      u8,
    q0_u:      u8,
    q1_u:      u8,
    tc0:       i32,
    is_strong: bool,
    np0:       u8&,
    nq0:       u8&,
) {
    if is_strong {
        np0 = h264_deblock_strong_chroma_px(p1_u, p0_u, q1_u);
        nq0 = h264_deblock_strong_chroma_px(q1_u, q0_u, p1_u);
        return;
    }
    h264_deblock_delta_p0q0(p1_u, p0_u, q0_u, q1_u, tc0 + 1, np0, nq0);
}

inline fn h264_deblock_strong_side(
    v0:        i32,
    v1:        i32,
    v2:        i32,
    v3:        i32,
    o0:        i32,
    o1:        i32,
    small_gap: bool,
    beta:      i32,
    n0_out:    u8&,
    n1_out:    u8&,
    n2_out:    u8&,
) {
    let diff2 = abs(v2 - v0);
    if small_gap && diff2 < beta {
        n0_out = ((v2 + 2 * v1 + 2 * v0 + 2 * o0 + o1 + 4) >> 3) as! u8;
        n1_out = ((v2 + v1 + v0 + o0 + 2) >> 2) as! u8;
        n2_out = ((2 * v3 + 3 * v2 + v1 + v0 + o0 + 4) >> 3) as! u8;
        return;
    }
    n0_out = ((2 * v1 + v0 + o1 + 2) >> 2) as! u8;
    n1_out = v1 as! u8;
    n2_out = v2 as! u8;
}

checkfree inline fn h264_deblock_ab(qp_av: i32, off_a: i32, off_b: i32, alpha: i32&, beta: i32&) -> i32 {
    var idx_a = qp_av + off_a;
    if idx_a < 0 { idx_a = 0; } else if idx_a > 51 { idx_a = 51; }
    var idx_b = qp_av + off_b;
    if idx_b < 0 { idx_b = 0; } else if idx_b > 51 { idx_b = 51; }
    guard idx_a >= 0 && idx_a < 52 && idx_b >= 0 && idx_b < 52 else {
        alpha = 0;
        beta = 0;
        return 0;
    }
    alpha = H264_DEBLOCK_ALPHA[idx_a];
    beta = H264_DEBLOCK_BETA[idx_b];
    return idx_a;
}

checkfree inline fn h264_deblock_tc0(idx_a: i32, bsk: i32) -> i32 {
    guard idx_a >= 0 && idx_a < 52 && bsk >= 1 && bsk <= 3 else { return 0; }
    let tc_idx = idx_a * 3 + (bsk - 1);
    guard tc_idx >= 0 && tc_idx < 156 else { return 0; }
    return H264_DEBLOCK_TC0[tc_idx];
}

// Filters `rows` vertical luma edge taps (`bS = 1..3`) using one 6-byte window slice per row.
checkfree fn h264_deblock_v_luma_normal(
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
        let re = ro + 6;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let w = plane[ro..re];
        guard w.len >= 6 else { return; }
        ro += str;
        let p0_u = w[2];
        let q0_u = w[3];
        if h264_abs_diff_u8(p0_u, q0_u) >= alpha { continue; }
        let p1_u = w[1];
        let q1_u = w[4];
        if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { continue; }
        var np1: u8 = 0;
        var np0: u8 = 0;
        var nq0: u8 = 0;
        var nq1: u8 = 0;
        h264_deblock_normal_apply(w[0], p1_u, p0_u, q0_u, q1_u, w[5], beta, tc0, np1, np0, nq0, nq1);
        w[1] = np1;
        w[2] = np0;
        w[3] = nq0;
        w[4] = nq1;
    }
}

// Filters `rows` vertical luma edge taps (`bS = 4`) using one 8-byte window slice per row.
checkfree fn h264_deblock_v_luma_strong(plane: u8[:], base: i64, str: i64, rows: i64, alpha: i32, beta: i32) {
    guard alpha > 0 && beta > 0 && rows > 0 else { return; }
    if simd_enabled() {
        ktv_h264_deblock_v_luma_strong(plane, base, str, rows, alpha, beta);
        return;
    }
    var ro = base - 4;
    for _ in rows {
        let re = ro + 8;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let w = plane[ro..re];
        guard w.len >= 8 else { return; }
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
        var np0: u8 = 0;
        var np1: u8 = 0;
        var np2: u8 = 0;
        var nq0: u8 = 0;
        var nq1: u8 = 0;
        var nq2: u8 = 0;
        h264_deblock_strong_side(p0, p1, p2, p3, q0, q1, small_gap, beta, np0, np1, np2);
        h264_deblock_strong_side(q0, q1, q2, q3, p0, p1, small_gap, beta, nq0, nq1, nq2);
        w[1] = np2;
        w[2] = np1;
        w[3] = np0;
        w[4] = nq0;
        w[5] = nq1;
        w[6] = nq2;
    }
}

checkfree fn h264_deblock_v_chroma_rows_scalar(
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
        let re = ro + 4;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let w = plane[ro..re];
        guard w.len >= 4 else { return; }
        ro += str;
        let p0_u = w[1];
        let q0_u = w[2];
        if h264_abs_diff_u8(p0_u, q0_u) >= alpha { continue; }
        let p1_u = w[0];
        let q1_u = w[3];
        if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { continue; }
        var np0: u8 = 0;
        var nq0: u8 = 0;
        h264_deblock_chroma_tap(p1_u, p0_u, q0_u, q1_u, tc0, is_strong, np0, nq0);
        w[1] = np0;
        w[2] = nq0;
    }
}

// Filters `rows` vertical chroma edge taps using one 4-byte window slice per row.
checkfree fn h264_deblock_v_chroma_rows(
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
checkfree fn h264_deblock_h_luma_normal_span(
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
        var np1: u8 = 0;
        var np0: u8 = 0;
        var nq0: u8 = 0;
        var nq1: u8 = 0;
        h264_deblock_normal_apply(rm3[x], p1_u, p0_u, q0_u, q1_u, rp2[x], beta, tc0, np1, np0, nq0, nq1);
        rm2[x] = np1;
        rm1[x] = np0;
        r0[x] = nq0;
        rp1[x] = nq1;
    }
}

// Filters a horizontal luma span (`bS = 4`) across pre-sliced rows with zero inner bounds checks.
checkfree fn h264_deblock_h_luma_strong_span(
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
        var np0: u8 = 0;
        var np1: u8 = 0;
        var np2: u8 = 0;
        var nq0: u8 = 0;
        var nq1: u8 = 0;
        var nq2: u8 = 0;
        h264_deblock_strong_side(p0, p1, p2, p3, q0, q1, small_gap, beta, np0, np1, np2);
        h264_deblock_strong_side(q0, q1, q2, q3, p0, p1, small_gap, beta, nq0, nq1, nq2);
        rm3[x] = np2;
        rm2[x] = np1;
        rm1[x] = np0;
        r0[x] = nq0;
        rp1[x] = nq1;
        rp2[x] = nq2;
    }
}

checkfree fn h264_deblock_h_luma_strong_edge(
    plane: u8[:],
    base:  i64,
    str:   i64,
    start: i64,
    len:   i64,
    alpha: i32,
    beta:  i32,
) {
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
    let e_m4 = o_m4 + span;
    let e_m3 = o_m3 + span;
    let e_m2 = o_m2 + span;
    let e_m1 = o_m1 + span;
    let e_0 = base + span;
    let e_p1 = o_p1 + span;
    let e_p2 = o_p2 + span;
    let e_p3 = o_p3 + span;
    guard o_m4 >= 0 && o_m3 >= 0 && o_m2 >= 0 && o_m1 >= 0 && base >= 0 && o_p1 >= 0 && o_p2 >= 0 && o_p3 >= 0 else {
        return;
    }
    guard o_m4 <= e_m4 && o_m3 <= e_m3 && o_m2 <= e_m2 && o_m1 <= e_m1 && base <= e_0
        && o_p1 <= e_p1 && o_p2 <= e_p2 && o_p3 <= e_p3 else {
        return;
    }
    guard e_m4 <= n && e_m3 <= n && e_m2 <= n && e_m1 <= n && e_0 <= n
        && e_p1 <= n && e_p2 <= n && e_p3 <= n else {
        return;
    }
    h264_deblock_h_luma_strong_span(
        plane[o_m4..e_m4], plane[o_m3..e_m3], plane[o_m2..e_m2],
        plane[o_m1..e_m1], plane[base..e_0], plane[o_p1..e_p1],
        plane[o_p2..e_p2], plane[o_p3..e_p3], start, len, alpha, beta,
    );
}

checkfree fn h264_deblock_h_luma_normal_edge(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    bs_pack: i32,
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
    uni_tc0: i32,
) {
    guard str > 0 && alpha > 0 && beta > 0 else { return; }
    if uni_tc0 < 0 && simd_enabled() {
        ktv_h264_deblock_h_luma_bs(plane, base, str, alpha, beta, idx_a, bs_pack);
        return;
    }
    let n = plane.len;
    let o_m1 = base - str;
    let o_m2 = o_m1 - str;
    let o_m3 = o_m2 - str;
    let o_p1 = base + str;
    let o_p2 = o_p1 + str;
    let e_m3 = o_m3 + 16;
    let e_m2 = o_m2 + 16;
    let e_m1 = o_m1 + 16;
    let e_0 = base + 16;
    let e_p1 = o_p1 + 16;
    let e_p2 = o_p2 + 16;
    guard o_m3 >= 0 && o_m2 >= 0 && o_m1 >= 0 && base >= 0 && o_p1 >= 0 && o_p2 >= 0 else { return; }
    guard o_m3 <= e_m3 && o_m2 <= e_m2 && o_m1 <= e_m1 && base <= e_0 && o_p1 <= e_p1 && o_p2 <= e_p2 else {
        return;
    }
    guard e_m3 <= n && e_m2 <= n && e_m1 <= n && e_0 <= n && e_p1 <= n && e_p2 <= n else {
        return;
    }
    let rm3 = plane[o_m3..e_m3];
    let rm2 = plane[o_m2..e_m2];
    let rm1 = plane[o_m1..e_m1];
    let r0 = plane[base..e_0];
    let rp1 = plane[o_p1..e_p1];
    let rp2 = plane[o_p2..e_p2];
    if uni_tc0 >= 0 {
        h264_deblock_h_luma_normal_span(rm3, rm2, rm1, r0, rp1, rp2, 0, 16, alpha, beta, uni_tc0);
        return;
    }
    const for <K> in [0, 1, 2, 3] {
        let bsk = (bs_pack >> (K * 4)) & 0xF;
        if bsk >= 1 && bsk <= 3 {
            let tc0 = h264_deblock_tc0(idx_a, bsk);
            h264_deblock_h_luma_normal_span(rm3, rm2, rm1, r0, rp1, rp2, K * 4, 4, alpha, beta, tc0);
        } else if bsk == 4 {
            h264_deblock_h_luma_strong_edge(plane, base, str, K * 4, 4, alpha, beta);
        }
    }
}

// Filters a horizontal chroma span across pre-sliced rows with zero inner bounds checks.
checkfree fn h264_deblock_h_chroma_span(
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
        var np0: u8 = 0;
        var nq0: u8 = 0;
        h264_deblock_chroma_tap(p1_u, p0_u, q0_u, q1_u, tc0, is_strong, np0, nq0);
        rm1[x] = np0;
        r0[x] = nq0;
    }
}

checkfree fn h264_deblock_h_chroma_edge(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    bs_pack: i32,
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
    uni_bs:  i32,
) {
    guard str > 0 && alpha > 0 && beta > 0 else { return; }
    let n = plane.len;
    let o_m1 = base - str;
    let o_m2 = o_m1 - str;
    let o_p1 = base + str;
    let e_m2 = o_m2 + 8;
    let e_m1 = o_m1 + 8;
    let e_0 = base + 8;
    let e_p1 = o_p1 + 8;
    guard o_m2 >= 0 && o_m1 >= 0 && base >= 0 && o_p1 >= 0 else { return; }
    guard o_m2 <= e_m2 && o_m1 <= e_m1 && base <= e_0 && o_p1 <= e_p1 else { return; }
    guard e_m2 <= n && e_m1 <= n && e_0 <= n && e_p1 <= n else { return; }
    let rm2 = plane[o_m2..e_m2];
    let rm1 = plane[o_m1..e_m1];
    let r0 = plane[base..e_0];
    let rp1 = plane[o_p1..e_p1];
    if uni_bs >= 1 {
        let tc0 = h264_deblock_tc0(idx_a, uni_bs);
        h264_deblock_h_chroma_span(rm2, rm1, r0, rp1, 0, 8, alpha, beta, tc0, uni_bs == 4);
        return;
    }
    const for <K> in [0, 1, 2, 3] {
        let bsk = (bs_pack >> (K * 4)) & 0xF;
        if bsk > 0 {
            let tc0 = h264_deblock_tc0(idx_a, bsk);
            h264_deblock_h_chroma_span(rm2, rm1, r0, rp1, K * 2, 2, alpha, beta, tc0, bsk == 4);
        }
    }
}

checkfree inline fn h264_mv_delta_ge4(mva: H264Mv, mvb: H264Mv) -> bool {
    let dx: i32 = mva.x - mvb.x + 3;
    let dy: i32 = mva.y - mvb.y + 3;
    return ((dx as! u32) > 6) || ((dy as! u32) > 6);
}

checkfree inline fn h264_mv_differs(mva: H264Mv, mvb: H264Mv) -> bool {
    if mva.ref_id != mvb.ref_id { return true; }
    if mva.ref_id < 0 && mvb.ref_id < 0 && mva.ref_idx != mvb.ref_idx { return true; }
    return h264_mv_delta_ge4(mva, mvb);
}

checkfree inline fn h264_mv_matched_differs(p0: H264Mv, p1: H264Mv, r0: H264Mv, r1: H264Mv) -> bool {
    return (p0.ref_id >= 0 && h264_mv_delta_ge4(p0, r0)) || (p1.ref_id >= 0 && h264_mv_delta_ge4(p1, r1));
}

checkfree inline fn h264_mv_pair_differs(p0: H264Mv, p1: H264Mv, q0: H264Mv, q1: H264Mv) -> bool {
    if p0.ref_id == q0.ref_id && p1.ref_id == q1.ref_id {
        if p0.x == q0.x && p0.y == q0.y && p1.x == q1.x && p1.y == q1.y { return false; }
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

checkfree inline fn h264_mv_pair_bs_at(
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

checkfree fn h264_edge_inter_bs(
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
inline fn h264_edge_intra_bs(edge_idx: i64) -> i32 {
    return if edge_idx == 0 { 4 } else { 3 };
}

inline fn h264_edge_bs_coords(
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    seg:      i64,
    is_vert:  bool,
    qx_out:   i64&,
    qy_out:   i64&,
    px_out:   i64&,
    py_out:   i64&,
) {
    if is_vert {
        let qx = mb_x * 4 + edge_idx;
        let qy = mb_y * 4 + seg;
        qx_out = qx;
        qy_out = qy;
        px_out = qx - 1;
        py_out = qy;
        return;
    }
    let qx = mb_x * 4 + seg;
    let qy = mb_y * 4 + edge_idx;
    qx_out = qx;
    qy_out = qy;
    px_out = qx;
    py_out = qy - 1;
}

checkfree fn h264_edge_bs_ex(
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
    var q_gx: i64 = 0;
    var q_gy: i64 = 0;
    var p_gx: i64 = 0;
    var p_gy: i64 = 0;
    h264_edge_bs_coords(mb_x, mb_y, edge_idx, seg, is_vert, q_gx, q_gy, p_gx, p_gy);
    if p_gx < 0 || p_gy < 0 { return 0; }
    let q_mb_idx = mb_y * mb_w + mb_x;
    let p_mb_idx = (p_gy >> 2) * mb_w + (p_gx >> 2);
    guard q_mb_idx >= 0 && q_mb_idx < mb_info.len && p_mb_idx >= 0 && p_mb_idx < mb_info.len else { return 0; }

    let qm .= mb_info[q_mb_idx];
    let pm .= mb_info[p_mb_idx];
    if qm.is_intra || pm.is_intra { return h264_edge_intra_bs(edge_idx); }
    return h264_edge_inter_bs(pm, qm, q_gx, q_gy, p_gx, p_gy, mb_w, mv_grid, mv_l1, use_l1);
}

checkfree fn h264_edge_bs(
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

checkfree inline fn h264_edge_bs_v_l0(
    cbf_col:  i32,
    base_mvi: i64,
    s4:       i64,
    mv_grid:  const H264Mv[:],
) -> i32 {
    var bs_pack: i32 = 0;
    const for <SEG> in [0, 1, 2, 3] {
        let mvi = base_mvi + SEG * s4;
        let mvi1 = mvi + 1;
        guard mvi >= 0 && mvi < mv_grid.len && mvi1 >= 0 && mvi1 < mv_grid.len else { return 0; }
        let bsk: i32 = if ((cbf_col >> (SEG * 4)) & 1) != 0 {
            2
        } else if h264_mv_differs(mv_grid[mvi], mv_grid[mvi1]) {
            1
        } else {
            0
        };
        bs_pack |= bsk << (SEG * 4);
    }
    return bs_pack;
}

checkfree inline fn h264_edge_bs_v_b(
    cbf_col:  i32,
    base_mvi: i64,
    s4:       i64,
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
) -> i32 {
    var bs_pack: i32 = 0;
    const for <SEG> in [0, 1, 2, 3] {
        let mvi = base_mvi + SEG * s4;
        let mvi1 = mvi + 1;
        guard mvi >= 0 && mvi < mv_grid.len && mvi1 >= 0 && mvi1 < mv_grid.len else { return 0; }
        guard mvi < mv_l1.len && mvi1 < mv_l1.len else { return 0; }
        let bsk: i32 = if ((cbf_col >> (SEG * 4)) & 1) != 0 {
            2
        } else if h264_mv_pair_differs(mv_grid[mvi], mv_l1[mvi], mv_grid[mvi1], mv_l1[mvi1]) {
            1
        } else {
            0
        };
        bs_pack |= bsk << (SEG * 4);
    }
    return bs_pack;
}

checkfree fn h264_edge_inter_bs_v(
    p_cbf_u:  u16,
    q_cbf_u:  u16,
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    mb_w:     i64,
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
    use_l1:   bool,
) -> i32 {
    guard edge_idx >= 0 && edge_idx < 4 && mb_x >= 0 && mb_y >= 0 && mb_w > 0 else { return 0; }
    let p_cbf: i32 = p_cbf_u;
    let q_cbf: i32 = q_cbf_u;
    let p_bx:  i32 = ((edge_idx - 1) & 3) as! i32;
    let cbf_col = ((q_cbf >> (edge_idx as! i32)) | (p_cbf >> p_bx)) & 0x1111;
    if cbf_col == 0x1111 { return 0x2222; }
    let p_gx = mb_x * 4 + edge_idx - 1;
    if p_gx < 0 { return 0; }
    let s4 = mb_w * 4;
    let base_mvi = (mb_y * 4) * s4 + p_gx;
    let last_mvi = base_mvi + 3 * s4 + 1;
    guard base_mvi >= 0 && last_mvi < mv_grid.len else { return 0; }
    if use_l1 && last_mvi < mv_l1.len {
        return h264_edge_bs_v_b(cbf_col, base_mvi, s4, mv_grid, mv_l1);
    }
    return h264_edge_bs_v_l0(cbf_col, base_mvi, s4, mv_grid);
}

checkfree inline fn h264_edge_bs_h_l0(cbf_row: i32, p_mv: const H264Mv[:], q_mv: const H264Mv[:]) -> i32 {
    guard p_mv.len >= 4 && q_mv.len >= 4 else { return 0; }
    var bs_pack: i32 = 0;
    const for <SEG> in [0, 1, 2, 3] {
        let bsk: i32 = if ((cbf_row >> SEG) & 1) != 0 {
            2
        } else if h264_mv_differs(p_mv[SEG], q_mv[SEG]) {
            1
        } else {
            0
        };
        bs_pack |= bsk << (SEG * 4);
    }
    return bs_pack;
}

checkfree inline fn h264_edge_bs_h_b(
    cbf_row: i32,
    p_mv:    const H264Mv[:],
    q_mv:    const H264Mv[:],
    p_l1:    const H264Mv[:],
    q_l1:    const H264Mv[:],
) -> i32 {
    guard p_mv.len >= 4 && q_mv.len >= 4 && p_l1.len >= 4 && q_l1.len >= 4 else { return 0; }
    var bs_pack: i32 = 0;
    const for <SEG> in [0, 1, 2, 3] {
        let bsk: i32 = if ((cbf_row >> SEG) & 1) != 0 {
            2
        } else if h264_mv_pair_differs(p_mv[SEG], p_l1[SEG], q_mv[SEG], q_l1[SEG]) {
            1
        } else {
            0
        };
        bs_pack |= bsk << (SEG * 4);
    }
    return bs_pack;
}

checkfree fn h264_edge_inter_bs_h(
    p_cbf_u:  u16,
    q_cbf_u:  u16,
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    mb_w:     i64,
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
    use_l1:   bool,
) -> i32 {
    guard edge_idx >= 0 && edge_idx < 4 else { return 0; }
    let p_cbf: i32 = p_cbf_u;
    let q_cbf: i32 = q_cbf_u;
    let p_by:  i32 = ((edge_idx - 1) & 3) as! i32;
    let cbf_row = ((q_cbf >> ((edge_idx * 4) as! i32)) | (p_cbf >> (p_by * 4))) & 0xF;
    if cbf_row == 0xF { return 0x2222; }
    let q_gy = mb_y * 4 + edge_idx;
    let p_gy = q_gy - 1;
    if p_gy < 0 { return 0; }
    let s4 = mb_w * 4;
    let q_gx0 = mb_x * 4;
    let q0 = q_gy * s4 + q_gx0;
    let p0 = p_gy * s4 + q_gx0;
    let q1 = q0 + 4;
    let p1 = p0 + 4;
    guard q0 >= 0 && q0 <= q1 && q1 <= mv_grid.len && p0 >= 0 && p0 <= p1 && p1 <= mv_grid.len else { return 0; }
    let q_mv = mv_grid[q0..q1];
    let p_mv = mv_grid[p0..p1];
    if use_l1 && q1 <= mv_l1.len && p1 <= mv_l1.len {
        return h264_edge_bs_h_b(cbf_row, p_mv, q_mv, mv_l1[p0..p1], mv_l1[q0..q1]);
    }
    return h264_edge_bs_h_l0(cbf_row, p_mv, q_mv);
}

checkfree fn h264_deblock_luma_uniform(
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
    h264_deblock_h_luma_normal_edge(plane, base, str, 0, alpha, beta, idx_a, tc0);
}

checkfree fn h264_deblock_luma_segs(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    is_vert: bool,
    bs_pack: i32,
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
) {
    guard alpha > 0 && beta > 0 && str > 0 else { return; }
    if !is_vert {
        h264_deblock_h_luma_normal_edge(plane, base, str, bs_pack, alpha, beta, idx_a, -1);
        return;
    }
    if simd_enabled() {
        ktv_h264_deblock_v_luma_bs(plane, base, str, alpha, beta, idx_a, bs_pack);
        return;
    }
    const for <K> in [0, 1, 2, 3] {
        let bsk = (bs_pack >> (K * 4)) & 0xF;
        if bsk > 0 {
            let seg_base = base + (K * 4) * str;
            if bsk == 4 {
                h264_deblock_v_luma_strong(plane, seg_base, str, 4, alpha, beta);
            } else {
                h264_deblock_v_luma_normal(plane, seg_base, str, 4, alpha, beta, h264_deblock_tc0(idx_a, bsk));
            }
        }
    }
}

checkfree fn h264_deblock_chroma_plane(
    plane:   u8[:],
    base:    i64,
    str:     i64,
    is_vert: bool,
    bs_pack: i32,
    uni_bs:  i32,
    alpha:   i32,
    beta:    i32,
    idx_a:   i32,
) {
    if alpha == 0 || beta == 0 || str <= 0 { return; }
    if !is_vert {
        h264_deblock_h_chroma_edge(plane, base, str, bs_pack, alpha, beta, idx_a, uni_bs);
        return;
    }
    if uni_bs >= 1 {
        let tc0 = h264_deblock_tc0(idx_a, uni_bs);
        h264_deblock_v_chroma_rows(plane, base, str, 8, alpha, beta, tc0, uni_bs == 4);
        return;
    }
    const for <K> in [0, 1, 2, 3] {
        let bsk = (bs_pack >> (K * 4)) & 0xF;
        if bsk > 0 {
            let tc0 = h264_deblock_tc0(idx_a, bsk);
            h264_deblock_v_chroma_rows(plane, base + (K * 2) * str, str, 2, alpha, beta, tc0, bsk == 4);
        }
    }
}

inline fn h264_qp_avg(a: i8, b: i8) -> i32 {
    let ai: i32 = a;
    let bi: i32 = b;
    return (ai + bi + 1) >> 1;
}

checkfree fn h264_deblock_chroma_pair_simd(
    u_plane: u8[:],
    v_plane: u8[:],
    c_edge:  i64,
    c_str:   i64,
    is_vert: bool,
    alpha_u: i32,
    beta_u:  i32,
    idx_u:   i32,
    alpha_v: i32,
    beta_v:  i32,
    idx_v:   i32,
    pack:    i32,
) {
    if is_vert {
        ktv_h264_deblock_v_chroma_pair(
            u_plane, v_plane, c_edge, c_str, alpha_u, beta_u, idx_u, alpha_v, beta_v, idx_v, pack,
        );
        return;
    }
    ktv_h264_deblock_h_chroma_pair(
        u_plane, v_plane, c_edge, c_str, alpha_u, beta_u, idx_u, alpha_v, beta_v, idx_v, pack,
    );
}

checkfree fn h264_deblock_chroma_edge(
    u_plane: u8[:],
    v_plane: u8[:],
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    edge:    i64,
    is_vert: bool,
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    bs_pack: i32,
    uni_bs:  i32,
) {
    guard c_str > 0 else { return; }
    let c_edge = (mb_y * 8) * c_str + mb_x * 8 + (if is_vert { edge * 2 } else { edge * 2 * c_str });
    let off_a: i32 = qm.filter_off_a;
    let off_b: i32 = qm.filter_off_b;
    var alpha_u: i32 = 0;
    var beta_u:  i32 = 0;
    let idx_u = h264_deblock_ab(h264_qp_avg(pm.qp_cb, qm.qp_cb), off_a, off_b, alpha_u, beta_u);
    var alpha_v: i32 = 0;
    var beta_v:  i32 = 0;
    let idx_v = h264_deblock_ab(h264_qp_avg(pm.qp_cr, qm.qp_cr), off_a, off_b, alpha_v, beta_v);
    let u_on = alpha_u != 0 && beta_u != 0;
    let v_on = alpha_v != 0 && beta_v != 0;
    if !u_on && !v_on { return; }

    if simd_enabled() {
        let pack = if uni_bs >= 1 { uni_bs * 0x1111 } else { bs_pack };
        h264_deblock_chroma_pair_simd(
            u_plane, v_plane, c_edge, c_str, is_vert, alpha_u, beta_u, idx_u, alpha_v, beta_v, idx_v, pack,
        );
        return;
    }
    if u_on {
        h264_deblock_chroma_plane(u_plane, c_edge, c_str, is_vert, bs_pack, uni_bs, alpha_u, beta_u, idx_u);
    }
    if v_on {
        h264_deblock_chroma_plane(v_plane, c_edge, c_str, is_vert, bs_pack, uni_bs, alpha_v, beta_v, idx_v);
    }
}

checkfree fn h264_deblock_edge_uniform(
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
        h264_deblock_chroma_edge(u_plane, v_plane, c_str, mb_x, mb_y, edge, is_vert, pm, qm, 0, bsk);
    }
}

checkfree fn h264_deblock_edge_with_bs(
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
    bs_pack: i32,
    idx_a_y: i32,
    alpha_y: i32,
    beta_y:  i32,
) {
    let b0 = bs_pack & 0xF;
    if bs_pack == b0 * 0x1111 {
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
        h264_deblock_luma_segs(y_plane, y_edge, y_str, is_vert, bs_pack, alpha_y, beta_y, idx_a_y);
    }
    if (edge & 1) == 0 && c_str > 0 {
        h264_deblock_chroma_edge(u_plane, v_plane, c_str, mb_x, mb_y, edge, is_vert, pm, qm, bs_pack, -1);
    }
}

checkfree inline fn h264_edge0_uniform_mv_diff(
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) -> i32 {
    let pcbf: i32 = pm.cbf_4x4_mask;
    let qcbf: i32 = qm.cbf_4x4_mask;
    let cbf_bs = if is_vert {
        (((pcbf >> 3) | qcbf) & 0x1111) << 1
    } else {
        H264_CBF_ROW_TO_BS[((pcbf >> 12) | qcbf) & 0xF]
    };
    if cbf_bs == 0x2222 { return 0x2222; }
    let s4 = mb_w * 4;
    let px = if is_vert { mb_x * 4 - 1 } else { mb_x * 4 };
    let py = if is_vert { mb_y * 4 } else { mb_y * 4 - 1 };
    let qx = mb_x * 4;
    let qy = mb_y * 4;
    let pidx = py * s4 + px;
    let qidx = qy * s4 + qx;
    guard pidx >= 0 && pidx < mv_grid.len && qidx >= 0 && qidx < mv_grid.len else { return 0; }
    let diff = if use_l1 {
        guard pidx < mv_l1.len && qidx < mv_l1.len else { return 0; }
        h264_mv_pair_differs(mv_grid[pidx], mv_l1[pidx], mv_grid[qidx], mv_l1[qidx])
    } else {
        h264_mv_differs(mv_grid[pidx], mv_grid[qidx])
    };
    if !diff { return cbf_bs; }
    return ((cbf_bs >> 1) ^ 0x1111) | cbf_bs;
}

checkfree fn h264_deblock_mb_edge0(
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
    idx_a_q: i32,
    alpha_q: i32,
    beta_q:  i32,
) {
    if qm.disable_idc == 2 && qm.slice_id != pm.slice_id { return; }
    let same_qp = qm.qp_y == pm.qp_y && qm.filter_off_a == pm.filter_off_a && qm.filter_off_b == pm.filter_off_b;
    if qm.is_intra || pm.is_intra {
        var idx_a = idx_a_q;
        var alpha = alpha_q;
        var beta = beta_q;
        if !same_qp {
            let qp_y_av = h264_qp_avg(pm.qp_y, qm.qp_y);
            idx_a = h264_deblock_ab(qp_y_av, qm.filter_off_a, qm.filter_off_b, alpha, beta);
        }
        h264_deblock_edge_uniform(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, 0, is_vert, pm, qm, 4, idx_a, alpha, beta, 0,
        );
        return;
    }
    let bs_pack = if pm.mv_uniform && qm.mv_uniform {
        h264_edge0_uniform_mv_diff(pm, qm, mb_x, mb_y, mb_w, is_vert, mv_grid, mv_l1, use_l1)
    } else if is_vert {
        h264_edge_inter_bs_v(pm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, 0, mb_w, mv_grid, mv_l1, use_l1)
    } else {
        h264_edge_inter_bs_h(pm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, 0, mb_w, mv_grid, mv_l1, use_l1)
    };
    if bs_pack == 0 { return; }
    var idx_a = idx_a_q;
    var alpha = alpha_q;
    var beta = beta_q;
    if !same_qp {
        let qp_y_av = h264_qp_avg(pm.qp_y, qm.qp_y);
        idx_a = h264_deblock_ab(qp_y_av, qm.filter_off_a, qm.filter_off_b, alpha, beta);
    }
    h264_deblock_edge_with_bs(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, 0, is_vert, pm, qm, bs_pack, idx_a, alpha, beta,
    );
}

checkfree fn h264_deblock_mb_intra_internal_luma(
    y_plane:       u8[:],
    base:          i64,
    y_str:         i64,
    is_vert:       bool,
    transform_8x8: bool,
    idx_a_y:       i32,
    alpha_y:       i32,
    beta_y:        i32,
    tc0_y3:        i32,
) {
    if simd_enabled() {
        ktv_h264_deblock_luma_intra_internal(
            y_plane, base, y_str, if is_vert { 1 } else { 0 },
            alpha_y, beta_y, tc0_y3, if transform_8x8 { 1 } else { 0 },
        );
        return;
    }
    let step_edge = if is_vert { 4 } else { 4 * y_str };
    if !transform_8x8 {
        h264_deblock_luma_uniform(y_plane, base + step_edge, y_str, is_vert, 3, alpha_y, beta_y, idx_a_y, tc0_y3);
    }
    h264_deblock_luma_uniform(y_plane, base + 2 * step_edge, y_str, is_vert, 3, alpha_y, beta_y, idx_a_y, tc0_y3);
    if !transform_8x8 {
        h264_deblock_luma_uniform(
            y_plane, base + 3 * step_edge, y_str, is_vert, 3, alpha_y, beta_y, idx_a_y, tc0_y3,
        );
    }
}

checkfree fn h264_deblock_mb_intra_internal_pass(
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
        h264_deblock_mb_intra_internal_luma(
            y_plane, base, y_str, is_vert, qm.transform_8x8, idx_a_y, alpha_y, beta_y, tc0_y3,
        );
    }
    if c_str > 0 {
        h264_deblock_chroma_edge(u_plane, v_plane, c_str, mb_x, mb_y, 2, is_vert, qm, qm, 0, 3);
    }
}

checkfree fn h264_deblock_inter_internal_edge(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    edge:    i64,
    is_vert: bool,
    qm:      const H264MbDeblockInfo&,
    idx_a_y: i32,
    alpha_y: i32,
    beta_y:  i32,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) {
    let bs_pack = if is_vert {
        h264_edge_inter_bs_v(qm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, edge, mb_w, mv_grid, mv_l1, use_l1)
    } else {
        h264_edge_inter_bs_h(qm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, edge, mb_w, mv_grid, mv_l1, use_l1)
    };
    if bs_pack == 0 { return; }
    h264_deblock_edge_with_bs(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, edge, is_vert, qm, qm, bs_pack, idx_a_y, alpha_y,
        beta_y,
    );
}

const H264_CBF_ROW_TO_BS: i32[16] = [
    0x0000, 0x0002, 0x0020, 0x0022, 0x0200, 0x0202, 0x0220, 0x0222,
    0x2000, 0x2002, 0x2020, 0x2022, 0x2200, 0x2202, 0x2220, 0x2222,
];

checkfree fn h264_deblock_mb_uniform_internal_pass(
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
) {
    if qm.cbf_4x4_mask == 0 || alpha_y == 0 || beta_y == 0 { return; }
    let cbf: i32 = qm.cbf_4x4_mask;
    const for <EDGE> in [1, 2, 3] {
        if (EDGE & 1) == 0 || !qm.transform_8x8 {
            let bs_pack: i32 = if is_vert {
                (((cbf >> EDGE) | (cbf >> (EDGE - 1))) & 0x1111) << 1
            } else {
                let cbf_row = ((cbf >> (EDGE * 4)) | (cbf >> ((EDGE - 1) * 4))) & 0xF;
                H264_CBF_ROW_TO_BS[cbf_row]
            };
            if bs_pack != 0 {
                h264_deblock_edge_with_bs(
                    y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, EDGE, is_vert, qm, qm, bs_pack,
                    idx_a_y, alpha_y, beta_y,
                );
            }
        }
    }
}

checkfree fn h264_deblock_mb_inter_internal_pass(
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
    if qm.mv_uniform {
        h264_deblock_mb_uniform_internal_pass(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, is_vert, qm, idx_a_y, alpha_y, beta_y,
        );
        return;
    }
    let skip_odd = qm.transform_8x8 || alpha_y == 0 || beta_y == 0;
    const for <EDGE> in [1, 2, 3] {
        if (EDGE & 1) == 0 || !skip_odd {
            h264_deblock_inter_internal_edge(
                y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, EDGE, is_vert, qm,
                idx_a_y, alpha_y, beta_y, mv_grid, mv_l1, use_l1,
            );
        }
    }
}

checkfree inline fn h264_deblock_edge0_bs(
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) -> i32 {
    if qm.disable_idc == 2 && qm.slice_id != pm.slice_id { return 0; }
    if pm.mv_uniform && qm.mv_uniform {
        return h264_edge0_uniform_mv_diff(pm, qm, mb_x, mb_y, mb_w, is_vert, mv_grid, mv_l1, use_l1);
    }
    if is_vert {
        return h264_edge_inter_bs_v(pm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, 0, mb_w, mv_grid, mv_l1, use_l1);
    }
    return h264_edge_inter_bs_h(pm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, 0, mb_w, mv_grid, mv_l1, use_l1);
}

checkfree inline fn h264_deblock_uniform_internal_bs(cbf: i32, is_vert: bool, transform_8x8: bool) -> i64 {
    if cbf == 0 { return 0; }
    var out: i64 = 0;
    const for <EDGE> in [1, 2, 3] {
        if (EDGE & 1) == 0 || !transform_8x8 {
            let bsp: i64 = if is_vert {
                (((cbf >> EDGE) | (cbf >> (EDGE - 1))) & 0x1111) << 1
            } else {
                let cbf_row = ((cbf >> (EDGE * 4)) | (cbf >> ((EDGE - 1) * 4))) & 0xF;
                H264_CBF_ROW_TO_BS[cbf_row]
            };
            out |= bsp << (EDGE * 16);
        }
    }
    return out;
}

checkfree fn h264_deblock_nonuniform_internal_bs(
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    qm:      const H264MbDeblockInfo&,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) -> i64 {
    var out: i64 = 0;
    const for <EDGE> in [1, 2, 3] {
        if (EDGE & 1) == 0 || !qm.transform_8x8 {
            let bsp: i64 = if is_vert {
                h264_edge_inter_bs_v(qm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, EDGE, mb_w, mv_grid, mv_l1, use_l1)
            } else {
                h264_edge_inter_bs_h(qm.cbf_4x4_mask, qm.cbf_4x4_mask, mb_x, mb_y, EDGE, mb_w, mv_grid, mv_l1, use_l1)
            };
            out |= bsp << (EDGE * 16);
        }
    }
    return out;
}

checkfree inline fn h264_deblock_internal_bs(
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    qm:      const H264MbDeblockInfo&,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) -> i64 {
    if qm.mv_uniform {
        return h264_deblock_uniform_internal_bs(qm.cbf_4x4_mask, is_vert, qm.transform_8x8);
    }
    return h264_deblock_nonuniform_internal_bs(mb_x, mb_y, mb_w, is_vert, qm, mv_grid, mv_l1, use_l1);
}

checkfree fn h264_deblock_mb_intra(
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
    idx_a_y: i32,
    alpha_y: i32,
    beta_y:  i32,
) {
    let tc0_y3 = h264_deblock_tc0(idx_a_y, 3);
    if mb_x > 0 {
        h264_deblock_mb_edge0(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, true, pm_left, qm, mv_grid, mv_l1, use_l1,
            idx_a_y, alpha_y, beta_y,
        );
    }
    h264_deblock_mb_intra_internal_pass(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, true, qm, idx_a_y, alpha_y, beta_y, tc0_y3,
    );
    if mb_y > 0 {
        h264_deblock_mb_edge0(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, false, pm_top, qm, mv_grid, mv_l1, use_l1,
            idx_a_y, alpha_y, beta_y,
        );
    }
    h264_deblock_mb_intra_internal_pass(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, false, qm, idx_a_y, alpha_y, beta_y, tc0_y3,
    );
}

checkfree inline fn h264_deblock_pack_qp(idx: i32, alpha: i32, beta: i32) -> i32 {
    return (idx & 0xFF) | ((alpha & 0xFF) << 8) | ((beta & 0xFF) << 16);
}

checkfree fn h264_deblock_fill_mb_qps(
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    base_y:  i32,
    base_u:  i32,
    base_v:  i32,
    out_qps: i32[:],
    out_off: i64,
) {
    guard out_off >= 0 && out_off + 3 <= out_qps.len else { return; }
    if qm.qp_y == pm.qp_y && qm.qp_cb == pm.qp_cb && qm.qp_cr == pm.qp_cr {
        out_qps[out_off + 0] = base_y;
        out_qps[out_off + 1] = base_u;
        out_qps[out_off + 2] = base_v;
        return;
    }
    let oa: i32 = qm.filter_off_a;
    let ob: i32 = qm.filter_off_b;
    var ay: i32 = 0;
    var by: i32 = 0;
    let iy = h264_deblock_ab(h264_qp_avg(pm.qp_y, qm.qp_y), oa, ob, ay, by);
    var au: i32 = 0;
    var bu: i32 = 0;
    let iu = h264_deblock_ab(h264_qp_avg(pm.qp_cb, qm.qp_cb), oa, ob, au, bu);
    var av = au;
    var bv = bu;
    var iv = iu;
    if pm.qp_cr != pm.qp_cb || qm.qp_cr != qm.qp_cb {
        iv = h264_deblock_ab(h264_qp_avg(pm.qp_cr, qm.qp_cr), oa, ob, av, bv);
    }
    out_qps[out_off + 0] = h264_deblock_pack_qp(iy, ay, by);
    out_qps[out_off + 1] = h264_deblock_pack_qp(iu, au, bu);
    out_qps[out_off + 2] = h264_deblock_pack_qp(iv, av, bv);
}

checkfree inline fn h264_deblock_edge0_bs_any(
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    pm:      const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) -> i64 {
    if qm.disable_idc == 2 && qm.slice_id != pm.slice_id { return 0; }
    if qm.is_intra || pm.is_intra { return 0x4444; }
    return h264_deblock_edge0_bs(mb_x, mb_y, mb_w, is_vert, pm, qm, mv_grid, mv_l1, use_l1);
}

checkfree fn h264_deblock_mb_dir_bs(
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    pm_nb:   const H264MbDeblockInfo&,
    qm:      const H264MbDeblockInfo&,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) -> i64 {
    var bs: i64 = if qm.is_intra {
        if qm.transform_8x8 { 0x0000333300000000 } else { 0x3333333333330000 }
    } else if qm.mv_uniform && qm.cbf_4x4_mask == 0 {
        0
    } else {
        h264_deblock_internal_bs(mb_x, mb_y, mb_w, is_vert, qm, mv_grid, mv_l1, use_l1)
    };
    let has_nb = if is_vert { mb_x > 0 } else { mb_y > 0 };
    if has_nb { bs |= h264_deblock_edge0_bs_any(mb_x, mb_y, mb_w, is_vert, pm_nb, qm, mv_grid, mv_l1, use_l1); }
    return bs;
}

checkfree inline fn h264_deblock_seg_bs(
    cbf_hit: bool,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    bi:      bool,
    pi:      i64,
    qi:      i64,
) -> i64 {
    if cbf_hit { return 2; }
    guard pi >= 0 && pi < mv_grid.len && qi >= 0 && qi < mv_grid.len else { return 0; }
    if bi && pi < mv_l1.len && qi < mv_l1.len {
        return if h264_mv_pair_differs(mv_grid[pi], mv_l1[pi], mv_grid[qi], mv_l1[qi]) { 1 } else { 0 };
    }
    return if h264_mv_differs(mv_grid[pi], mv_grid[qi]) { 1 } else { 0 };
}

checkfree inline fn h264_deblock_edge_v_bs(
    base:    i64,
    s4:      i64,
    edge:    i64,
    q_cbf:   i32,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    bi:      bool,
) -> i64 {
    let cbf_col = ((q_cbf >> (edge as! u32)) | (q_cbf >> ((edge - 1) as! u32))) & 0x1111;
    if cbf_col == 0x1111 { return 0x2222; }
    let vmvi = base + edge - 1;
    var vbp: i64 = 0;
    for seg in 4 {
        let mvi = vmvi + seg * s4;
        let hit = ((cbf_col >> ((seg * 4) as! u32)) & 1) != 0;
        vbp |= h264_deblock_seg_bs(hit, mv_grid, mv_l1, bi, mvi, mvi + 1) << ((seg * 4) as! u32);
    }
    return vbp;
}

checkfree inline fn h264_deblock_edge_h_bs(
    base:    i64,
    s4:      i64,
    edge:    i64,
    q_cbf:   i32,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    bi:      bool,
) -> i64 {
    let cbf_row = ((q_cbf >> ((edge * 4) as! u32)) | (q_cbf >> (((edge - 1) * 4) as! u32))) & 0xF;
    if cbf_row == 0xF { return 0x2222; }
    let p0 = base + (edge - 1) * s4;
    let q0 = p0 + s4;
    var hbp: i64 = 0;
    for seg in 4 {
        let hit = ((cbf_row >> (seg as! u32)) & 1) != 0;
        hbp |= h264_deblock_seg_bs(hit, mv_grid, mv_l1, bi, p0 + seg, q0 + seg) << ((seg * 4) as! u32);
    }
    return hbp;
}

checkfree fn h264_deblock_nonuniform_internal_bs_pair(
    mb_x:     i64,
    mb_y:     i64,
    mb_w:     i64,
    qm:       const H264MbDeblockInfo&,
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
    use_l1:   bool,
    v_bs_out: i64&,
    h_bs_out: i64&,
) {
    v_bs_out = 0;
    h_bs_out = 0;
    guard mb_x >= 0 && mb_y >= 0 && mb_w > 0 else { return; }
    let s4 = mb_w * 4;
    let base = (mb_y * 4) * s4 + mb_x * 4;
    let end_mv = base + 3 * s4 + 4;
    guard base >= 0 && end_mv <= mv_grid.len else { return; }
    let bi = use_l1 && end_mv <= mv_l1.len;
    let q_cbf: i32 = qm.cbf_4x4_mask;
    let t8 = qm.transform_8x8;
    var v_out: i64 = 0;
    var h_out: i64 = 0;
    for edge in 1..4 {
        if t8 && (edge & 1) != 0 { continue; }
        let e_sh = (edge * 16) as! u32;
        v_out |= h264_deblock_edge_v_bs(base, s4, edge, q_cbf, mv_grid, mv_l1, bi) << e_sh;
        h_out |= h264_deblock_edge_h_bs(base, s4, edge, q_cbf, mv_grid, mv_l1, bi) << e_sh;
    }
    v_bs_out = v_out;
    h_bs_out = h_out;
}

checkfree inline fn h264_deblock_intra_bs_pair(
    mb_x:     i64,
    mb_y:     i64,
    pm_left:  const H264MbDeblockInfo&,
    pm_top:   const H264MbDeblockInfo&,
    qm:       const H264MbDeblockInfo&,
    v_bs_out: i64&,
    h_bs_out: i64&,
) {
    let base_in: i64 = if qm.transform_8x8 { 0x0000333300000000 } else { 0x3333333333330000 };
    var v_bs = base_in;
    var h_bs = base_in;
    if mb_x > 0 && !(qm.disable_idc == 2 && qm.slice_id != pm_left.slice_id) { v_bs |= 0x4444; }
    if mb_y > 0 && !(qm.disable_idc == 2 && qm.slice_id != pm_top.slice_id) { h_bs |= 0x4444; }
    v_bs_out = v_bs;
    h_bs_out = h_bs;
}

checkfree fn h264_deblock_mb_bs_pair(
    mb_x:     i64,
    mb_y:     i64,
    mb_w:     i64,
    pm_left:  const H264MbDeblockInfo&,
    pm_top:   const H264MbDeblockInfo&,
    qm:       const H264MbDeblockInfo&,
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
    use_l1:   bool,
    v_bs_out: i64&,
    h_bs_out: i64&,
) {
    if qm.is_intra {
        h264_deblock_intra_bs_pair(mb_x, mb_y, pm_left, pm_top, qm, v_bs_out, h_bs_out);
        return;
    }
    var v_in: i64 = 0;
    var h_in: i64 = 0;
    if qm.mv_uniform {
        if qm.cbf_4x4_mask != 0 {
            v_in = h264_deblock_uniform_internal_bs(qm.cbf_4x4_mask, true, qm.transform_8x8);
            h_in = h264_deblock_uniform_internal_bs(qm.cbf_4x4_mask, false, qm.transform_8x8);
        }
    } else {
        h264_deblock_nonuniform_internal_bs_pair(mb_x, mb_y, mb_w, qm, mv_grid, mv_l1, use_l1, v_in, h_in);
    }
    if mb_x > 0 { v_in |= h264_deblock_edge0_bs_any(mb_x, mb_y, mb_w, true, pm_left, qm, mv_grid, mv_l1, use_l1); }
    if mb_y > 0 { h_in |= h264_deblock_edge0_bs_any(mb_x, mb_y, mb_w, false, pm_top, qm, mv_grid, mv_l1, use_l1); }
    v_bs_out = v_in;
    h_bs_out = h_in;
}

checkfree inline fn h264_deblock_mb_simd(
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
    var v_bs: i64 = 0;
    var h_bs: i64 = 0;
    h264_deblock_mb_bs_pair(mb_x, mb_y, mb_w, pm_left, pm_top, qm, mv_grid, mv_l1, use_l1, v_bs, h_bs);
    if (v_bs | h_bs) == 0 { return; }

    let oa: i32 = qm.filter_off_a;
    let ob: i32 = qm.filter_off_b;
    var alpha_y: i32 = 0;
    var beta_y:  i32 = 0;
    let idx_a_y = h264_deblock_ab(qm.qp_y, oa, ob, alpha_y, beta_y);
    var alpha_u: i32 = 0;
    var beta_u:  i32 = 0;
    let idx_u = h264_deblock_ab(qm.qp_cb, oa, ob, alpha_u, beta_u);
    var alpha_v = alpha_u;
    var beta_v = beta_u;
    var idx_v = idx_u;
    if qm.qp_cr != qm.qp_cb { idx_v = h264_deblock_ab(qm.qp_cr, oa, ob, alpha_v, beta_v); }

    let py = h264_deblock_pack_qp(idx_a_y, alpha_y, beta_y);
    let pu = h264_deblock_pack_qp(idx_u, alpha_u, beta_u);
    let pv = h264_deblock_pack_qp(idx_v, alpha_v, beta_v);
    var qps: i32[9] = [py, pu, pv, py, pu, pv, py, pu, pv];
    if (v_bs & 0xFFFF) != 0 { h264_deblock_fill_mb_qps(pm_left, qm, py, pu, pv, qps[..], 3); }
    if (h_bs & 0xFFFF) != 0 { h264_deblock_fill_mb_qps(pm_top, qm, py, pu, pv, qps[..], 6); }
    ktv_h264_deblock_mb_avx2(y_plane, u_plane, v_plane, mb_x, mb_y, y_str, c_str, v_bs, h_bs, qps[..]);
}

checkfree fn h264_deblock_mb_inter_scalar(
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
    idx_a_y: i32,
    alpha_y: i32,
    beta_y:  i32,
) {
    if mb_x > 0 {
        h264_deblock_mb_edge0(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, true, pm_left, qm, mv_grid, mv_l1, use_l1,
            idx_a_y, alpha_y, beta_y,
        );
    }
    h264_deblock_mb_inter_internal_pass(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, true, qm, idx_a_y, alpha_y, beta_y, mv_grid,
        mv_l1, use_l1,
    );
    if mb_y > 0 {
        h264_deblock_mb_edge0(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, false, pm_top, qm, mv_grid, mv_l1, use_l1,
            idx_a_y, alpha_y, beta_y,
        );
    }
    h264_deblock_mb_inter_internal_pass(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, false, qm, idx_a_y, alpha_y, beta_y, mv_grid,
        mv_l1, use_l1,
    );
}

checkfree fn h264_deblock_mb_scalar(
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
    var alpha_y: i32 = 0;
    var beta_y:  i32 = 0;
    let idx_a_y = h264_deblock_ab(qm.qp_y, qm.filter_off_a, qm.filter_off_b, alpha_y, beta_y);
    if qm.is_intra {
        h264_deblock_mb_intra(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, pm_left, pm_top, qm, mv_grid, mv_l1, use_l1,
            idx_a_y, alpha_y, beta_y,
        );
        return;
    }
    h264_deblock_mb_inter_scalar(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, pm_left, pm_top, qm, mv_grid, mv_l1, use_l1,
        idx_a_y, alpha_y, beta_y,
    );
}

checkfree fn h264_deblock_mb(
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
    simd_on: bool,
) {
    if qm.disable_idc == 1 { return; }
    if simd_on {
        h264_deblock_mb_simd(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, pm_left, pm_top, qm, mv_grid, mv_l1, use_l1,
        );
        return;
    }
    h264_deblock_mb_scalar(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, pm_left, pm_top, qm, mv_grid, mv_l1, use_l1,
    );
}

checkfree fn h264_deblock_mb_row(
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
    simd_on: bool,
) {
    guard mb_w > 0 && mb_row.len >= mb_w && top_row.len >= mb_w else { return; }
    let qm0 .= mb_row[0];
    let top0 .= top_row[0];
    h264_deblock_mb(
        y_plane, u_plane, v_plane, y_str, c_str, 0, mb_y, mb_w, qm0, top0, qm0, mv_grid, mv_l1, use_l1, simd_on,
    );
    for mb_x in 1..mb_w {
        let qm .= mb_row[mb_x];
        let pm_left .= mb_row[mb_x - 1];
        let pm_top .= top_row[mb_x];
        h264_deblock_mb(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, pm_left, pm_top, qm, mv_grid, mv_l1, use_l1,
            simd_on,
        );
    }
}

checkfree fn h264_deblock_frame_impl_ex(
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
    simd_on: bool,
) {
    guard mb_w > 0 && mb_h > 0 && mb_info.len >= mb_w * mb_h && mv_grid.len >= mb_w * mb_h * 16 else {
        return;
    }
    if use_l1 && mv_l1.len < mb_w * mb_h * 16 { return; }
    for mb_y in mb_h {
        let row0 = mb_y * mb_w;
        let row1 = row0 + mb_w;
        let top0 = if mb_y > 0 { row0 - mb_w } else { 0 };
        let top1 = top0 + mb_w;
        guard row0 >= 0 && row0 <= row1 && row1 <= mb_info.len && top0 >= 0 && top0 <= top1 && top1 <= mb_info.len
        else {
            return;
        }
        h264_deblock_mb_row(
            y_plane, u_plane, v_plane, y_str, c_str, mb_y, mb_w,
            mb_info[row0..row1], mb_info[top0..top1], mv_grid, mv_l1, use_l1, simd_on,
        );
    }
}

checkfree fn h264_deblock_frame_impl(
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
    h264_deblock_frame_impl_ex(
        y_plane, u_plane, v_plane, y_str, c_str, mb_w, mb_h, mb_info, mv_grid, mv_l1, use_l1, simd_enabled(),
    );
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
