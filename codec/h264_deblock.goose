// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 8.7 In-Loop Deblocking Filter:
// - Boundary strength bS derivation for 4x4 luma/chroma edges
// - Normal (bS=1..3) and strong intra (bS=4) filtering for vertical and horizontal edges
// - Macroblock raster deblocking respecting disable_deblocking_filter_idc (0, 1, 2)
namespace kometa_video;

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

fn h264_abs_diff_u8(a: u8, b: u8) -> i32 {
    let ai: i32 = a;
    let bi: i32 = b;
    return iabs(ai - bi);
}

// Filters one 1D tap perpendicular to an edge (`bS = 1..3`) using `step` (1=vertical, stride=horizontal).
fn h264_deblock_tap_normal(
    plane:   u8[:],
    edge:    i64,
    step:    i64,
    alpha:   i32,
    beta:    i32,
    tc0:     i32,
    is_luma: bool,
) {
    guard step > 0 && edge >= 3 * step && edge + 2 * step < plane.len else { return; }
    let p2_u = plane[edge - 3 * step];
    let p1_u = plane[edge - 2 * step];
    let p0_u = plane[edge - step];
    let q0_u = plane[edge];
    let q1_u = plane[edge + step];
    let q2_u = plane[edge + 2 * step];

    if h264_abs_diff_u8(p0_u, q0_u) >= alpha { return; }
    if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { return; }

    let p2: i32 = p2_u;
    let p1: i32 = p1_u;
    let p0: i32 = p0_u;
    let q0: i32 = q0_u;
    let q1: i32 = q1_u;
    let q2: i32 = q2_u;

    var tc: i32 = tc0;
    if is_luma {
        let p0q0_half = (p0 + q0 + 1) >> 1;
        if h264_abs_diff_u8(p2_u, p0_u) < beta {
            let dp1 = iclip((p2 + p0q0_half - (p1 << 1)) >> 1, -tc0, tc0);
            plane[edge - 2 * step] = clamp_u8(p1 + dp1);
            tc += 1;
        }
        if h264_abs_diff_u8(q2_u, q0_u) < beta {
            let dq1 = iclip((q2 + p0q0_half - (q1 << 1)) >> 1, -tc0, tc0);
            plane[edge + step] = clamp_u8(q1 + dq1);
            tc += 1;
        }
    } else {
        tc += 1;
    }

    let delta = iclip((((q0 - p0) << 2) + (p1 - q1) + 4) >> 3, -tc, tc);
    plane[edge - step] = clamp_u8(p0 + delta);
    plane[edge] = clamp_u8(q0 - delta);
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
    is_luma:   bool,
) -> u8, u8, u8 {
    let diff2 = if v2 > v0 { v2 - v0 } else { v0 - v2 };
    if is_luma && small_gap && diff2 < beta {
        let n0 = (v2 + 2 * v1 + 2 * v0 + 2 * o0 + o1 + 4) >> 3;
        let n1 = (v2 + v1 + v0 + o0 + 2) >> 2;
        let n2 = (2 * v3 + 3 * v2 + v1 + v0 + o0 + 4) >> 3;
        return n0 as! u8, n1 as! u8, n2 as! u8;
    }
    let n0 = (2 * v1 + v0 + o1 + 2) >> 2;
    return n0 as! u8, v1 as! u8, v2 as! u8;
}

// Filters one 1D tap perpendicular to an edge (`bS = 4`) for strong intra edge filtering.
fn h264_deblock_tap_strong(
    plane:   u8[:],
    edge:    i64,
    step:    i64,
    alpha:   i32,
    beta:    i32,
    is_luma: bool,
) {
    guard step > 0 && edge >= 4 * step && edge + 3 * step < plane.len else { return; }
    let p0_u = plane[edge - step];
    let q0_u = plane[edge];
    let p1_u = plane[edge - 2 * step];
    let q1_u = plane[edge + step];

    if h264_abs_diff_u8(p0_u, q0_u) >= alpha { return; }
    if h264_abs_diff_u8(p1_u, p0_u) >= beta || h264_abs_diff_u8(q1_u, q0_u) >= beta { return; }

    let small_gap = h264_abs_diff_u8(p0_u, q0_u) < ((alpha >> 2) + 2);
    let p3: i32 = plane[edge - 4 * step];
    let p2: i32 = plane[edge - 3 * step];
    let p1: i32 = p1_u;
    let p0: i32 = p0_u;
    let q0: i32 = q0_u;
    let q1: i32 = q1_u;
    let q2: i32 = plane[edge + 2 * step];
    let q3: i32 = plane[edge + 3 * step];

    let np0, np1, np2 = h264_deblock_strong_side(p0, p1, p2, p3, q0, q1, small_gap, beta, is_luma);
    let nq0, nq1, nq2 = h264_deblock_strong_side(q0, q1, q2, q3, p0, p1, small_gap, beta, is_luma);

    plane[edge - step] = np0;
    plane[edge - 2 * step] = np1;
    plane[edge - 3 * step] = np2;
    plane[edge] = nq0;
    plane[edge + step] = nq1;
    plane[edge + 2 * step] = nq2;
}

fn h264_deblock_segment(
    plane:    u8[:],
    seg_base: i64,
    step:     i64,
    along:    i64,
    seg_len:  i64,
    bsk:      i32,
    alpha:    i32,
    beta:     i32,
    idx_a:    i32,
    is_luma:  bool,
) {
    if bsk <= 0 { return; }
    let tc0: i32 = if bsk <= 3 { H264_DEBLOCK_TC0[idx_a * 3 + (bsk - 1)] } else { 0 };
    for i in seg_len {
        let pos = seg_base + i * along;
        if bsk == 4 {
            h264_deblock_tap_strong(plane, pos, step, alpha, beta, is_luma);
        } else {
            h264_deblock_tap_normal(plane, pos, step, alpha, beta, tc0, is_luma);
        }
    }
}

// Applies normal or strong deblocking across 4 segments of a 16-sample luma edge or 8-sample chroma edge.
fn h264_deblock_edge_segments(
    plane:   u8[:],
    base:    i64,
    step:    i64,
    along:   i64,
    seg_len: i64,
    bs:      const i32[:],
    qp_av:   i32,
    off_a:   i32,
    off_b:   i32,
    is_luma: bool,
) {
    guard bs.len >= 4 else { return; }
    let idx_a = iclip(qp_av + off_a, 0, 51);
    let idx_b = iclip(qp_av + off_b, 0, 51);
    let alpha: i32 = H264_DEBLOCK_ALPHA[idx_a];
    let beta:  i32 = H264_DEBLOCK_BETA[idx_b];
    if alpha == 0 || beta == 0 { return; }

    for k in 4 {
        let seg_base = base + k * seg_len * along;
        h264_deblock_segment(plane, seg_base, step, along, seg_len, bs[k], alpha, beta, idx_a, is_luma);
    }
}

fn h264_mv_differs(mva: H264Mv, mvb: H264Mv) -> bool {
    if mva.ref_id != mvb.ref_id { return true; }
    if mva.ref_id < 0 && mvb.ref_id < 0 && mva.ref_idx != mvb.ref_idx { return true; }
    let dx = if mva.x > mvb.x { mva.x - mvb.x } else { mvb.x - mva.x };
    let dy = if mva.y > mvb.y { mva.y - mvb.y } else { mvb.y - mva.y };
    return dx >= 4 || dy >= 4;
}

fn h264_mv_delta_ge4(mva: H264Mv, mvb: H264Mv) -> bool {
    let dx = if mva.x > mvb.x { mva.x - mvb.x } else { mvb.x - mva.x };
    let dy = if mva.y > mvb.y { mva.y - mvb.y } else { mvb.y - mva.y };
    return dx >= 4 || dy >= 4;
}

fn h264_mv_pair_differs(p0: H264Mv, p1: H264Mv, q0: H264Mv, q1: H264Mv) -> bool {
    if p0.ref_id == q0.ref_id && p1.ref_id == q1.ref_id {
        if p0.ref_id >= 0 && p0.ref_id == p1.ref_id {
            let d_same = h264_mv_delta_ge4(p0, q0) || h264_mv_delta_ge4(p1, q1);
            let d_swap = h264_mv_delta_ge4(p0, q1) || h264_mv_delta_ge4(p1, q0);
            return d_same && d_swap;
        }
        return (p0.ref_id >= 0 && h264_mv_delta_ge4(p0, q0)) ||
            (p1.ref_id >= 0 && h264_mv_delta_ge4(p1, q1));
    }
    if p0.ref_id == q1.ref_id && p1.ref_id == q0.ref_id {
        return (p0.ref_id >= 0 && h264_mv_delta_ge4(p0, q1)) ||
            (p1.ref_id >= 0 && h264_mv_delta_ge4(p1, q0));
    }
    return true;
}

fn h264_edge_inter_bs(
    pm:      H264MbDeblockInfo,
    qm:      H264MbDeblockInfo,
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
    let q_mvi = q_gy * s4 + q_gx;
    let p_mvi = p_gy * s4 + p_gx;
    guard q_mvi >= 0 && q_mvi < mv_grid.len && p_mvi >= 0 && p_mvi < mv_grid.len else { return 0; }
    if use_l1 && q_mvi < mv_l1.len && p_mvi < mv_l1.len {
        return if h264_mv_pair_differs(mv_grid[p_mvi], mv_l1[p_mvi], mv_grid[q_mvi], mv_l1[q_mvi]) { 1 } else { 0 };
    }
    return if h264_mv_differs(mv_grid[p_mvi], mv_grid[q_mvi]) { 1 } else { 0 };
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

    let qm = mb_info[q_mb_idx];
    let pm = mb_info[p_mb_idx];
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

fn h264_edge_bs_axis(
    pm:      H264MbDeblockInfo,
    qm:      H264MbDeblockInfo,
    qx0:     i64,
    qy0:     i64,
    sx:      i64,
    sy:      i64,
    dx:      i64,
    dy:      i64,
    mb_w:    i64,
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
    bs_out:  i32[:],
) {
    guard bs_out.len >= 4 else { return; }
    for seg in 4 {
        let q_gx = qx0 + seg * sx;
        let q_gy = qy0 + seg * sy;
        bs_out[seg] = h264_edge_inter_bs(pm, qm, q_gx, q_gy, q_gx + dx, q_gy + dy, mb_w, mv_grid, mv_l1, use_l1);
    }
}

fn h264_edge_bs_pair(
    pm:       H264MbDeblockInfo,
    qm:       H264MbDeblockInfo,
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    is_vert:  bool,
    mb_w:     i64,
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
    use_l1:   bool,
    bs_out:   i32[:],
) {
    guard bs_out.len >= 4 else { return; }
    if qm.is_intra || pm.is_intra {
        let iv = h264_edge_intra_bs(edge_idx);
        for seg in 4 { bs_out[seg] = iv; }
        return;
    }
    if is_vert {
        h264_edge_bs_axis(pm, qm, mb_x * 4 + edge_idx, mb_y * 4, 0, 1, -1, 0, mb_w, mv_grid, mv_l1, use_l1, bs_out);
        return;
    }
    h264_edge_bs_axis(pm, qm, mb_x * 4, mb_y * 4 + edge_idx, 1, 0, 0, -1, mb_w, mv_grid, mv_l1, use_l1, bs_out);
}

fn h264_edge_bs_array(
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    is_vert:  bool,
    mb_w:     i64,
    mb_info:  const H264MbDeblockInfo[:],
    mv_grid:  const H264Mv[:],
    mv_l1:    const H264Mv[:],
    use_l1:   bool,
    bs_out:   i32[:],
) {
    guard bs_out.len >= 4 else { return; }
    let p_gx0 = mb_x * 4 + (if is_vert { edge_idx - 1 } else { 0 });
    let p_gy0 = mb_y * 4 + (if is_vert { 0 } else { edge_idx - 1 });
    if p_gx0 < 0 || p_gy0 < 0 {
        for seg in 4 { bs_out[seg] = 0; }
        return;
    }
    let q_idx = mb_y * mb_w + mb_x;
    let p_idx = (p_gy0 >> 2) * mb_w + (p_gx0 >> 2);
    guard q_idx >= 0 && q_idx < mb_info.len && p_idx >= 0 && p_idx < mb_info.len else {
        for seg in 4 { bs_out[seg] = 0; }
        return;
    }
    h264_edge_bs_pair(mb_info[p_idx], mb_info[q_idx], mb_x, mb_y, edge_idx, is_vert, mb_w, mv_grid, mv_l1, use_l1, bs_out);
}

fn h264_edge_enabled(
    mb_x:     i64,
    mb_y:     i64,
    edge_idx: i64,
    is_vert:  bool,
    mb_w:     i64,
    mb_info:  const H264MbDeblockInfo[:],
) -> bool {
    let q_idx = mb_y * mb_w + mb_x;
    guard q_idx >= 0 && q_idx < mb_info.len else { return false; }
    let qm = mb_info[q_idx];
    if qm.disable_idc == 1 { return false; }
    if edge_idx > 0 { return !((edge_idx & 1) != 0 && qm.transform_8x8); }
    if (is_vert && mb_x == 0) || (!is_vert && mb_y == 0) { return false; }
    let p_idx = if is_vert { q_idx - 1 } else { q_idx - mb_w };
    guard p_idx >= 0 && p_idx < mb_info.len else { return false; }
    if qm.disable_idc == 2 && qm.slice_id != mb_info[p_idx].slice_id { return false; }
    return true;
}

fn h264_edge_geom(mb_x: i64, mb_y: i64, edge_px: i64, mb_px: i64, str: i64, is_vert: bool) -> i64, i64, i64 {
    let base = (mb_y * mb_px) * str + mb_x * mb_px;
    let e_off = base + (if is_vert { edge_px } else { edge_px * str });
    let step = if is_vert { 1 } else { str };
    let along = if is_vert { str } else { 1 };
    return e_off, step, along;
}

fn h264_deblock_chroma_edge(
    u_plane: u8[:],
    v_plane: u8[:],
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    edge:    i64,
    is_vert: bool,
    pm:      H264MbDeblockInfo,
    qm:      H264MbDeblockInfo,
    bs:      const i32[:],
) {
    let c_edge, c_step, c_along = h264_edge_geom(mb_x, mb_y, edge * 2, 8, c_str, is_vert);
    let pm_qu: i32 = pm.qp_cb;
    let qm_qu: i32 = qm.qp_cb;
    let pm_qv: i32 = pm.qp_cr;
    let qm_qv: i32 = qm.qp_cr;
    let qp_u_av = (pm_qu + qm_qu + 1) >> 1;
    let qp_v_av = (pm_qv + qm_qv + 1) >> 1;
    let off_a: i32 = qm.filter_off_a;
    let off_b: i32 = qm.filter_off_b;
    h264_deblock_edge_segments(u_plane, c_edge, c_step, c_along, 2, bs, qp_u_av, off_a, off_b, false);
    h264_deblock_edge_segments(v_plane, c_edge, c_step, c_along, 2, bs, qp_v_av, off_a, off_b, false);
}

fn h264_deblock_mb_edge(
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
    mb_info: const H264MbDeblockInfo[:],
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) {
    if !h264_edge_enabled(mb_x, mb_y, edge, is_vert, mb_w, mb_info) { return; }
    let q_idx = mb_y * mb_w + mb_x;
    let p_idx = if edge > 0 { q_idx } else if is_vert { q_idx - 1 } else { q_idx - mb_w };
    guard q_idx >= 0 && q_idx < mb_info.len && p_idx >= 0 && p_idx < mb_info.len else { return; }

    let qm = mb_info[q_idx];
    let pm = mb_info[p_idx];
    var bs: i32[4] = [0; 4];
    h264_edge_bs_pair(pm, qm, mb_x, mb_y, edge, is_vert, mb_w, mv_grid, mv_l1, use_l1, bs[..]);
    if (bs[0] | bs[1] | bs[2] | bs[3]) == 0 { return; }

    let y_edge, y_step, y_along = h264_edge_geom(mb_x, mb_y, edge * 4, 16, y_str, is_vert);
    let pm_qy: i32 = pm.qp_y;
    let qm_qy: i32 = qm.qp_y;
    let qp_y_av = (pm_qy + qm_qy + 1) >> 1;
    let off_a: i32 = qm.filter_off_a;
    let off_b: i32 = qm.filter_off_b;
    h264_deblock_edge_segments(y_plane, y_edge, y_step, y_along, 4, bs[..], qp_y_av, off_a, off_b, true);

    if (edge & 1) == 0 {
        h264_deblock_chroma_edge(u_plane, v_plane, c_str, mb_x, mb_y, edge, is_vert, pm, qm, bs[..]);
    }
}

fn h264_deblock_mb_pass_ex(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    mb_info: const H264MbDeblockInfo[:],
    mv_grid: const H264Mv[:],
    mv_l1:   const H264Mv[:],
    use_l1:  bool,
) {
    let q_idx = mb_y * mb_w + mb_x;
    guard q_idx < mb_info.len else { return; }
    if mb_info[q_idx].disable_idc == 1 { return; }
    for edge in 4 {
        h264_deblock_mb_edge(
            y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, edge, is_vert,
            mb_info, mv_grid, mv_l1, use_l1,
        );
    }
}

fn h264_deblock_mb_pass(
    y_plane: u8[:],
    u_plane: u8[:],
    v_plane: u8[:],
    y_str:   i64,
    c_str:   i64,
    mb_x:    i64,
    mb_y:    i64,
    mb_w:    i64,
    is_vert: bool,
    mb_info: const H264MbDeblockInfo[:],
    mv_grid: const H264Mv[:],
) {
    h264_deblock_mb_pass_ex(
        y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, is_vert,
        mb_info, mv_grid, mv_grid, false,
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
    guard mb_w > 0 && mb_h > 0 && mb_info.len >= mb_w * mb_h && mv_grid.len >= mb_w * mb_h * 16 && mv_l1.len >= mb_w * mb_h * 16 else {
        return;
    }
    for mb_y in mb_h {
        for mb_x in mb_w {
            h264_deblock_mb_pass_ex(
                y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, true,
                mb_info, mv_grid, mv_l1, true,
            );
            h264_deblock_mb_pass_ex(
                y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, false,
                mb_info, mv_grid, mv_l1, true,
            );
        }
    }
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
    guard mb_w > 0 && mb_h > 0 && mb_info.len >= mb_w * mb_h && mv_grid.len >= mb_w * mb_h * 16 else {
        return;
    }
    for mb_y in mb_h {
        for mb_x in mb_w {
            h264_deblock_mb_pass(y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, true, mb_info, mv_grid);
            h264_deblock_mb_pass(y_plane, u_plane, v_plane, y_str, c_str, mb_x, mb_y, mb_w, false, mb_info, mv_grid);
        }
    }
}
