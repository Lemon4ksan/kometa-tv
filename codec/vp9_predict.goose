// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// VP9 spatial intra prediction (10 modes across 4x4..32x32) and 8-tap subpel inter prediction.
namespace kometa_video;

extern fn ktv_vp9_predict_inter_unscaled_u8(
    ref_plane:  const u8[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    subpel_x:   i32,
    subpel_y:   i32,
    w:          i64,
    h:          i64,
    avg:        i32,
) = "ktv_vp9_predict_inter_unscaled_u8";

extern fn ktv_vp9_pred_intra_basic_u8(
    dst:       u8[:],
    off:       i64,
    stride:    i64,
    bs:        i64,
    above:     const u8[:],
    left:      const u8[:],
    mode:      i32,
    have_top:  i32,
    have_left: i32,
) = "ktv_vp9_pred_intra_basic_u8";

extern fn ktv_vp9_predict_inter_unscaled_u16(
    ref_plane:  const u16[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    subpel_x:   i32,
    subpel_y:   i32,
    w:          i64,
    h:          i64,
    avg:        i32,
    bd:         i32,
) = "ktv_vp9_predict_inter_unscaled_u16";

extern fn ktv_vp9_pred_intra_basic_u16(
    dst:       u16[:],
    off:       i64,
    stride:    i64,
    bs:        i64,
    above:     const u16[:],
    left:      const u16[:],
    mode:      i32,
    have_top:  i32,
    have_left: i32,
    bd:        i32,
) = "ktv_vp9_pred_intra_basic_u16";

inline fn vp9_clamp_u8(v: i32) -> u8 {
    return iclip(v, 0, 255) as! u8;
}

inline fn vp9_avg2_u8(a: u8, b: u8) -> u8 {
    let ai: i32 = a;
    let bi: i32 = b;
    return ((ai + bi + 1) >> 1) as! u8;
}

inline fn vp9_avg3_u8(a: u8, b: u8, c: u8) -> u8 {
    let ai: i32 = a;
    let bi: i32 = b;
    let ci: i32 = c;
    return ((ai + 2 * bi + ci + 2) >> 2) as! u8;
}

inline fn vp9_clamp_bd(v: i32, bd: i32) -> u16 {
    let max_v: i32 = (1 << bd) - 1;
    return iclip(v, 0, max_v) as! u16;
}

inline fn vp9_avg2_u16(a: u16, b: u16) -> u16 {
    let ai: i32 = a;
    let bi: i32 = b;
    return ((ai + bi + 1) >> 1) as! u16;
}

inline fn vp9_avg3_u16(a: u16, b: u16, c: u16) -> u16 {
    let ai: i32 = a;
    let bi: i32 = b;
    let ci: i32 = c;
    return ((ai + 2 * bi + ci + 2) >> 2) as! u16;
}

fn vp9_pred_fill_rect(dst: u16[:], off: i64, stride: i64, bs: i64, val: u16) {
    for r in bs {
        let ro = off + r * stride;
        for c in bs { dst[ro + c] = val; }
    }
}

fn vp9_pred_dc(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:], have_top: bool, have_left: bool, bd: i32) {
    if !have_top && !have_left {
        vp9_pred_fill_rect(dst, off, stride, bs, (1 << (bd - 1)) as! u16);
        return;
    }
    var sum: i32 = 0;
    let bs_i = bs as! i32;
    if have_top && have_left {
        for i in bs {
            let a: i32 = above[1 + i];
            let l: i32 = left[i];
            sum += a + l;
        }
        let dc = ((sum + bs_i) / (2 * bs_i)) as! u16;
        vp9_pred_fill_rect(dst, off, stride, bs, dc);
        return;
    }
    if have_top {
        for i in bs {
            let a: i32 = above[1 + i];
            sum += a;
        }
    } else {
        for i in bs {
            let l: i32 = left[i];
            sum += l;
        }
    }
    let dc = ((sum + (bs_i >> 1)) / bs_i) as! u16;
    vp9_pred_fill_rect(dst, off, stride, bs, dc);
}

fn vp9_pred_v(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:]) {
    for r in bs {
        let ro = off + r * stride;
        for c in bs { dst[ro + c] = above[1 + c]; }
    }
}

fn vp9_pred_h(dst: u16[:], off: i64, stride: i64, bs: i64, left: const u16[:]) {
    for r in bs {
        let ro = off + r * stride;
        let v = left[r];
        for c in bs { dst[ro + c] = v; }
    }
}

fn vp9_pred_tm(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:], bd: i32) {
    let tl: i32 = above[0];
    for r in bs {
        let ro = off + r * stride;
        let l: i32 = left[r];
        for c in bs {
            let a: i32 = above[1 + c];
            dst[ro + c] = vp9_clamp_bd(l + a - tl, bd);
        }
    }
}

fn vp9_pred_d45(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:]) {
    if bs == 4 {
        let d0 = vp9_avg3_u16(above[1], above[2], above[3]);
        let d1 = vp9_avg3_u16(above[2], above[3], above[4]);
        let d2 = vp9_avg3_u16(above[3], above[4], above[5]);
        let d3 = vp9_avg3_u16(above[4], above[5], above[6]);
        let d4 = vp9_avg3_u16(above[5], above[6], above[7]);
        let d5 = vp9_avg3_u16(above[6], above[7], above[8]);
        let d6 = above[8];
        dst[off] = d0;
        dst[off + 1] = d1;
        dst[off + stride] = d1;
        dst[off + 2] = d2;
        dst[off + stride + 1] = d2;
        dst[off + 2 * stride] = d2;
        dst[off + 3] = d3;
        dst[off + stride + 2] = d3;
        dst[off + 2 * stride + 1] = d3;
        dst[off + 3 * stride] = d3;
        dst[off + stride + 3] = d4;
        dst[off + 2 * stride + 2] = d4;
        dst[off + 3 * stride + 1] = d4;
        dst[off + 2 * stride + 3] = d5;
        dst[off + 3 * stride + 2] = d5;
        dst[off + 3 * stride + 3] = d6;
        return;
    }
    let above_right = above[bs];
    for x in (bs - 1) { dst[off + x] = vp9_avg3_u16(above[1 + x], above[2 + x], above[3 + x]); }
    dst[off + bs - 1] = above_right;
    for r in 1..bs {
        let ro = off + r * stride;
        let copy = bs - 1 - r;
        for c in copy { dst[ro + c] = dst[off + r + c]; }
        for c in copy..bs { dst[ro + c] = above_right; }
    }
}

fn vp9_pred_d63(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:]) {
    if bs == 4 {
        let e0 = vp9_avg2_u16(above[1], above[2]);
        let e1 = vp9_avg2_u16(above[2], above[3]);
        let e2 = vp9_avg2_u16(above[3], above[4]);
        let e3 = vp9_avg2_u16(above[4], above[5]);
        let e4 = vp9_avg2_u16(above[5], above[6]);
        let o0 = vp9_avg3_u16(above[1], above[2], above[3]);
        let o1 = vp9_avg3_u16(above[2], above[3], above[4]);
        let o2 = vp9_avg3_u16(above[3], above[4], above[5]);
        let o3 = vp9_avg3_u16(above[4], above[5], above[6]);
        let o4 = vp9_avg3_u16(above[5], above[6], above[7]);
        dst[off] = e0;
        dst[off + 1] = e1;
        dst[off + 2 * stride] = e1;
        dst[off + 2] = e2;
        dst[off + 2 * stride + 1] = e2;
        dst[off + 3] = e3;
        dst[off + 2 * stride + 2] = e3;
        dst[off + 2 * stride + 3] = e4;
        dst[off + stride] = o0;
        dst[off + stride + 1] = o1;
        dst[off + 3 * stride] = o1;
        dst[off + stride + 2] = o2;
        dst[off + 3 * stride + 1] = o2;
        dst[off + stride + 3] = o3;
        dst[off + 3 * stride + 2] = o3;
        dst[off + 3 * stride + 3] = o4;
        return;
    }
    let fill_v = above[bs];
    for c in bs {
        dst[off + c] = vp9_avg2_u16(above[1 + c], above[2 + c]);
        dst[off + stride + c] = vp9_avg3_u16(above[1 + c], above[2 + c], above[3 + c]);
    }
    var r:    i64 = 2;
    var size: i64 = bs - 2;
    while r < bs {
        let half = r >> 1;
        let ro0 = off + r * stride;
        let ro1 = ro0 + stride;
        for c in size {
            dst[ro0 + c] = dst[off + half + c];
            dst[ro1 + c] = dst[off + stride + half + c];
        }
        for c in size..bs {
            dst[ro0 + c] = fill_v;
            dst[ro1 + c] = fill_v;
        }
        r += 2;
        size -= 1;
    }
}

fn vp9_pred_d117(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:]) {
    for c in bs { dst[off + c] = vp9_avg2_u16(above[c], above[1 + c]); }
    dst[off + stride] = vp9_avg3_u16(left[0], above[0], above[1]);
    for c in 1..bs { dst[off + stride + c] = vp9_avg3_u16(above[c - 1], above[c], above[1 + c]); }
    dst[off + 2 * stride] = vp9_avg3_u16(above[0], left[0], left[1]);
    for r in 3..bs {
        dst[off + r * stride] = vp9_avg3_u16(left[r - 3], left[r - 2], left[r - 1]);
    }
    for r in 2..bs {
        let ro = off + r * stride;
        let prev = off + (r - 2) * stride;
        for c in 1..bs { dst[ro + c] = dst[prev + c - 1]; }
    }
}

fn vp9_pred_d135(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:]) {
    var border: u16[63] = [0; 63];
    for i in (bs - 2) {
        border[i] = vp9_avg3_u16(left[bs - 3 - i], left[bs - 2 - i], left[bs - 1 - i]);
    }
    border[bs - 2] = vp9_avg3_u16(above[0], left[0], left[1]);
    border[bs - 1] = vp9_avg3_u16(left[0], above[0], above[1]);
    border[bs] = vp9_avg3_u16(above[0], above[1], above[2]);
    for i in (bs - 2) {
        border[bs + 1 + i] = vp9_avg3_u16(above[1 + i], above[2 + i], above[3 + i]);
    }
    for r in bs {
        let ro = off + r * stride;
        let bo = bs - 1 - r;
        for c in bs { dst[ro + c] = border[bo + c]; }
    }
}

fn vp9_pred_d153(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:]) {
    dst[off] = vp9_avg2_u16(above[0], left[0]);
    for r in 1..bs { dst[off + r * stride] = vp9_avg2_u16(left[r - 1], left[r]); }

    dst[off + 1] = vp9_avg3_u16(left[0], above[0], above[1]);
    dst[off + stride + 1] = vp9_avg3_u16(above[0], left[0], left[1]);
    for r in 2..bs { dst[off + r * stride + 1] = vp9_avg3_u16(left[r - 2], left[r - 1], left[r]); }

    for c in 0..(bs - 2) { dst[off + 2 + c] = vp9_avg3_u16(above[c], above[1 + c], above[2 + c]); }
    for r in 1..bs {
        let ro = off + r * stride;
        let prev = off + (r - 1) * stride;
        for c in 0..(bs - 2) { dst[ro + 2 + c] = dst[prev + c]; }
    }
}

fn vp9_pred_d207(dst: u16[:], off: i64, stride: i64, bs: i64, left: const u16[:]) {
    for r in 0..(bs - 1) { dst[off + r * stride] = vp9_avg2_u16(left[r], left[r + 1]); }
    let bot = off + (bs - 1) * stride;
    let lb = left[bs - 1];
    dst[bot] = lb;

    for r in 0..(bs - 2) { dst[off + r * stride + 1] = vp9_avg3_u16(left[r], left[r + 1], left[r + 2]); }
    dst[off + (bs - 2) * stride + 1] = vp9_avg3_u16(left[bs - 2], lb, lb);
    for c in 1..bs { dst[bot + c] = lb; }

    var r: i64 = bs - 2;
    while r >= 0 {
        let ro = off + r * stride;
        let next = off + (r + 1) * stride;
        for c in 2..bs { dst[ro + c] = dst[next + c - 2]; }
        r -= 1;
    }
}

fn vp9_load_intra_left(
    dst:       const u16[:],
    off:       i64,
    stride:    i64,
    y0:        i64,
    frame_h:   i64,
    bs:        i64,
    have_left: bool,
    bd:        i32,
    left:      u16[:],
) {
    let left_def: u16 = ((1 << (bd - 1)) + 1) as! u16;
    if !have_left {
        for i in bs { left[i] = left_def; }
        return;
    }
    if y0 + bs <= frame_h {
        for i in bs { left[i] = dst[off + i * stride - 1]; }
        return;
    }
    let valid_h = frame_h - y0;
    if valid_h <= 0 {
        for i in bs { left[i] = left_def; }
        return;
    }
    for i in valid_h { left[i] = dst[off + i * stride - 1]; }
    let fill_l = dst[off + (valid_h - 1) * stride - 1];
    for i in valid_h..bs { left[i] = fill_l; }
}

fn vp9_fill_span(buf: u16[:], start: i64, end_idx: i64, val: u16) {
    for i in start..end_idx { buf[i] = val; }
}

fn vp9_copy_span(dst: u16[:], doff: i64, src: const u16[:], soff: i64, n: i64) {
    for i in n { dst[doff + i] = src[soff + i]; }
}

fn vp9_load_intra_above(
    dst:       const u16[:],
    off:       i64,
    stride:    i64,
    x0:        i64,
    frame_w:   i64,
    bs:        i64,
    need_ar:   bool,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
    bd:        i32,
    above:     u16[:],
) {
    let above_def: u16 = ((1 << (bd - 1)) - 1) as! u16;
    let tl_def:    u16 = ((1 << (bd - 1)) + 1) as! u16;
    let total = if need_ar { 2 * bs } else { bs };
    if !have_top {
        vp9_fill_span(above, 0, total + 1, above_def);
        return;
    }
    let aro = off - stride;
    above[0] = if have_left { dst[aro - 1] } else { tl_def };
    let copy_max = if need_ar && bs == 4 && have_tr { 8 } else { bs };
    let avail_w = frame_w - x0;
    let n_copy = if avail_w <= 0 {
        0
    } else if avail_w < copy_max {
        avail_w
    } else {
        copy_max
    };
    vp9_copy_span(above, 1, dst, aro, n_copy);
    let tail_v: u16 = if n_copy > 0 { above[n_copy] } else { above_def };
    vp9_fill_span(above, 1 + n_copy, 1 + total, tail_v);
}

fn vp9_load_intra_borders(
    dst:       const u16[:],
    off:       i64,
    stride:    i64,
    x0:        i64,
    y0:        i64,
    frame_w:   i64,
    frame_h:   i64,
    bs:        i64,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
    bd:        i32,
    above:     u16[:],
    left:      u16[:],
) {
    // Bitmasks: NEED_LEFT=2, NEED_ABOVE=4, NEED_ABOVERIGHT=8
    const EXTEND_MASK: i32[10] = [6, 4, 2, 8, 6, 6, 6, 2, 8, 6];
    let mask = EXTEND_MASK[mode];
    if (mask & 2) != 0 {
        vp9_load_intra_left(dst, off, stride, y0, frame_h, bs, have_left, bd, left);
    }
    if (mask & 12) != 0 {
        vp9_load_intra_above(
            dst, off, stride, x0, frame_w, bs, (mask & 8) != 0, have_top, have_left, have_tr, bd, above,
        );
    }
}

fn vp9_predict_intra_fallback_u16(
    dst:       u16[:],
    off:       i64,
    stride:    i64,
    bs:        i64,
    above:     const u16[:],
    left:      const u16[:],
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    bd:        i32,
) {
    if mode == VP9_DC_PRED {
        vp9_pred_dc(dst, off, stride, bs, above, left, have_top, have_left, bd);
    } else if mode == VP9_V_PRED {
        vp9_pred_v(dst, off, stride, bs, above);
    } else if mode == VP9_H_PRED {
        vp9_pred_h(dst, off, stride, bs, left);
    } else if mode == VP9_D45_PRED {
        vp9_pred_d45(dst, off, stride, bs, above);
    } else if mode == VP9_D135_PRED {
        vp9_pred_d135(dst, off, stride, bs, above, left);
    } else if mode == VP9_D117_PRED {
        vp9_pred_d117(dst, off, stride, bs, above, left);
    } else if mode == VP9_D153_PRED {
        vp9_pred_d153(dst, off, stride, bs, above, left);
    } else if mode == VP9_D207_PRED {
        vp9_pred_d207(dst, off, stride, bs, left);
    } else if mode == VP9_D63_PRED {
        vp9_pred_d63(dst, off, stride, bs, above);
    } else {
        vp9_pred_tm(dst, off, stride, bs, above, left, bd);
    }
}

// Computes VP9 spatial intra prediction for one transform block at `dst[off]` (`bs = 4 << tx_size`).
fn vp9_predict_intra_block_u16(
    dst:       u16[:],
    off:       i64,
    stride:    i64,
    x0:        i64,
    y0:        i64,
    frame_w:   i64,
    frame_h:   i64,
    tx_size:   i32,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
    bd:        i32,
) {
    let bs: i64 = 4 << tx_size;
    guard stride >= bs && off >= 0 && off + (bs - 1) * stride + bs <= dst.len else { return; }
    var above: u16[65] = [0; 65];
    var left:  u16[32] = [0; 32];
    vp9_load_intra_borders(dst, off, stride, x0, y0, frame_w, frame_h, bs, mode, have_top, have_left, have_tr, bd, above[..], left[..]);

    if simd_enabled() && (mode == VP9_DC_PRED || mode == VP9_V_PRED || mode == VP9_H_PRED || mode == VP9_TM_PRED) {
        ktv_vp9_pred_intra_basic_u16(
            dst, off, stride, bs, above[..], left[..], mode,
            if have_top { 1 } else { 0 }, if have_left { 1 } else { 0 }, bd,
        );
        return;
    }

    vp9_predict_intra_fallback_u16(
        dst, off, stride, bs, above[..], left[..], mode, have_top, have_left, bd,
    );
}

// Native 8-bit `u8[:]` spatial intra prediction.
fn vp9_pred_fill_rect_u8(dst: u8[:], off: i64, stride: i64, bs: i64, val: u8) {
    for r in bs {
        let ro = off + r * stride;
        for c in bs { dst[ro + c] = val; }
    }
}

fn vp9_pred_dc_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:], have_top: bool, have_left: bool) {
    if !have_top && !have_left {
        vp9_pred_fill_rect_u8(dst, off, stride, bs, 128);
        return;
    }
    var sum: i32 = 0;
    let bs_i = bs as! i32;
    if have_top && have_left {
        for i in bs {
            let a: i32 = above[1 + i];
            let l: i32 = left[i];
            sum += a + l;
        }
        vp9_pred_fill_rect_u8(dst, off, stride, bs, ((sum + bs_i) / (2 * bs_i)) as! u8);
        return;
    }
    if have_top {
        for i in bs { sum += above[1 + i]; }
    } else {
        for i in bs { sum += left[i]; }
    }
    vp9_pred_fill_rect_u8(dst, off, stride, bs, ((sum + (bs_i >> 1)) / bs_i) as! u8);
}

fn vp9_pred_v_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:]) {
    for r in bs {
        let ro = off + r * stride;
        for c in bs { dst[ro + c] = above[1 + c]; }
    }
}

fn vp9_pred_h_u8(dst: u8[:], off: i64, stride: i64, bs: i64, left: const u8[:]) {
    for r in bs {
        let ro = off + r * stride;
        let v = left[r];
        for c in bs { dst[ro + c] = v; }
    }
}

fn vp9_pred_tm_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:]) {
    let tl: i32 = above[0];
    for r in bs {
        let ro = off + r * stride;
        let l: i32 = left[r];
        for c in bs {
            let a: i32 = above[1 + c];
            dst[ro + c] = vp9_clamp_u8(l + a - tl);
        }
    }
}

fn vp9_pred_d45_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:]) {
    if bs == 4 {
        let d0 = vp9_avg3_u8(above[1], above[2], above[3]);
        let d1 = vp9_avg3_u8(above[2], above[3], above[4]);
        let d2 = vp9_avg3_u8(above[3], above[4], above[5]);
        let d3 = vp9_avg3_u8(above[4], above[5], above[6]);
        let d4 = vp9_avg3_u8(above[5], above[6], above[7]);
        let d5 = vp9_avg3_u8(above[6], above[7], above[8]);
        let d6 = above[8];
        dst[off] = d0;
        dst[off + 1] = d1;
        dst[off + stride] = d1;
        dst[off + 2] = d2;
        dst[off + stride + 1] = d2;
        dst[off + 2 * stride] = d2;
        dst[off + 3] = d3;
        dst[off + stride + 2] = d3;
        dst[off + 2 * stride + 1] = d3;
        dst[off + 3 * stride] = d3;
        dst[off + stride + 3] = d4;
        dst[off + 2 * stride + 2] = d4;
        dst[off + 3 * stride + 1] = d4;
        dst[off + 2 * stride + 3] = d5;
        dst[off + 3 * stride + 2] = d5;
        dst[off + 3 * stride + 3] = d6;
        return;
    }
    let above_right = above[bs];
    for x in (bs - 1) { dst[off + x] = vp9_avg3_u8(above[1 + x], above[2 + x], above[3 + x]); }
    dst[off + bs - 1] = above_right;
    for r in 1..bs {
        let ro = off + r * stride;
        let copy = bs - 1 - r;
        for c in copy { dst[ro + c] = dst[off + r + c]; }
        for c in copy..bs { dst[ro + c] = above_right; }
    }
}

fn vp9_pred_d63_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:]) {
    if bs == 4 {
        let e0 = vp9_avg2_u8(above[1], above[2]);
        let e1 = vp9_avg2_u8(above[2], above[3]);
        let e2 = vp9_avg2_u8(above[3], above[4]);
        let e3 = vp9_avg2_u8(above[4], above[5]);
        let e4 = vp9_avg2_u8(above[5], above[6]);
        let o0 = vp9_avg3_u8(above[1], above[2], above[3]);
        let o1 = vp9_avg3_u8(above[2], above[3], above[4]);
        let o2 = vp9_avg3_u8(above[3], above[4], above[5]);
        let o3 = vp9_avg3_u8(above[4], above[5], above[6]);
        let o4 = vp9_avg3_u8(above[5], above[6], above[7]);
        dst[off] = e0;
        dst[off + 1] = e1;
        dst[off + 2 * stride] = e1;
        dst[off + 2] = e2;
        dst[off + 2 * stride + 1] = e2;
        dst[off + 3] = e3;
        dst[off + 2 * stride + 2] = e3;
        dst[off + 2 * stride + 3] = e4;
        dst[off + stride] = o0;
        dst[off + stride + 1] = o1;
        dst[off + 3 * stride] = o1;
        dst[off + stride + 2] = o2;
        dst[off + 3 * stride + 1] = o2;
        dst[off + stride + 3] = o3;
        dst[off + 3 * stride + 2] = o3;
        dst[off + 3 * stride + 3] = o4;
        return;
    }
    let fill_v = above[bs];
    for c in bs {
        dst[off + c] = vp9_avg2_u8(above[1 + c], above[2 + c]);
        dst[off + stride + c] = vp9_avg3_u8(above[1 + c], above[2 + c], above[3 + c]);
    }
    var r:    i64 = 2;
    var size: i64 = bs - 2;
    while r < bs {
        let half = r >> 1;
        let ro0 = off + r * stride;
        let ro1 = ro0 + stride;
        for c in size {
            dst[ro0 + c] = dst[off + half + c];
            dst[ro1 + c] = dst[off + stride + half + c];
        }
        for c in size..bs {
            dst[ro0 + c] = fill_v;
            dst[ro1 + c] = fill_v;
        }
        r += 2;
        size -= 1;
    }
}

fn vp9_pred_d117_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:]) {
    for c in bs { dst[off + c] = vp9_avg2_u8(above[c], above[1 + c]); }
    dst[off + stride] = vp9_avg3_u8(left[0], above[0], above[1]);
    for c in 1..bs { dst[off + stride + c] = vp9_avg3_u8(above[c - 1], above[c], above[1 + c]); }
    dst[off + 2 * stride] = vp9_avg3_u8(above[0], left[0], left[1]);
    for r in 3..bs {
        dst[off + r * stride] = vp9_avg3_u8(left[r - 3], left[r - 2], left[r - 1]);
    }
    for r in 2..bs {
        let ro = off + r * stride;
        let prev = off + (r - 2) * stride;
        for c in 1..bs { dst[ro + c] = dst[prev + c - 1]; }
    }
}

fn vp9_pred_d135_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:]) {
    var border: u8[63] = [0; 63];
    for i in (bs - 2) {
        border[i] = vp9_avg3_u8(left[bs - 3 - i], left[bs - 2 - i], left[bs - 1 - i]);
    }
    border[bs - 2] = vp9_avg3_u8(above[0], left[0], left[1]);
    border[bs - 1] = vp9_avg3_u8(left[0], above[0], above[1]);
    border[bs] = vp9_avg3_u8(above[0], above[1], above[2]);
    for i in (bs - 2) {
        border[bs + 1 + i] = vp9_avg3_u8(above[1 + i], above[2 + i], above[3 + i]);
    }
    for r in bs {
        let ro = off + r * stride;
        let bo = bs - 1 - r;
        for c in bs { dst[ro + c] = border[bo + c]; }
    }
}

fn vp9_pred_d153_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:]) {
    dst[off] = vp9_avg2_u8(above[0], left[0]);
    for r in 1..bs { dst[off + r * stride] = vp9_avg2_u8(left[r - 1], left[r]); }

    dst[off + 1] = vp9_avg3_u8(left[0], above[0], above[1]);
    dst[off + stride + 1] = vp9_avg3_u8(above[0], left[0], left[1]);
    for r in 2..bs { dst[off + r * stride + 1] = vp9_avg3_u8(left[r - 2], left[r - 1], left[r]); }

    for c in 0..(bs - 2) { dst[off + 2 + c] = vp9_avg3_u8(above[c], above[1 + c], above[2 + c]); }
    for r in 1..bs {
        let ro = off + r * stride;
        let prev = off + (r - 1) * stride;
        for c in 0..(bs - 2) { dst[ro + 2 + c] = dst[prev + c]; }
    }
}

fn vp9_pred_d207_u8(dst: u8[:], off: i64, stride: i64, bs: i64, left: const u8[:]) {
    for r in 0..(bs - 1) { dst[off + r * stride] = vp9_avg2_u8(left[r], left[r + 1]); }
    let bot = off + (bs - 1) * stride;
    let lb = left[bs - 1];
    dst[bot] = lb;

    for r in 0..(bs - 2) { dst[off + r * stride + 1] = vp9_avg3_u8(left[r], left[r + 1], left[r + 2]); }
    dst[off + (bs - 2) * stride + 1] = vp9_avg3_u8(left[bs - 2], lb, lb);
    for c in 1..bs { dst[bot + c] = lb; }

    var r: i64 = bs - 2;
    while r >= 0 {
        let ro = off + r * stride;
        let next = off + (r + 1) * stride;
        for c in 2..bs { dst[ro + c] = dst[next + c - 2]; }
        r -= 1;
    }
}

fn vp9_load_intra_left_u8(
    dst:       const u8[:],
    off:       i64,
    stride:    i64,
    y0:        i64,
    frame_h:   i64,
    bs:        i64,
    have_left: bool,
    left:      u8[:],
) {
    if !have_left {
        for i in bs { left[i] = 129; }
        return;
    }
    if y0 + bs <= frame_h {
        for i in bs { left[i] = dst[off + i * stride - 1]; }
        return;
    }
    let valid_h = frame_h - y0;
    if valid_h <= 0 {
        for i in bs { left[i] = 129; }
        return;
    }
    for i in valid_h { left[i] = dst[off + i * stride - 1]; }
    let fill_l = dst[off + (valid_h - 1) * stride - 1];
    for i in valid_h..bs { left[i] = fill_l; }
}

fn vp9_clamp_copy_len(avail_w: i64, copy_max: i64) -> i64 {
    if avail_w <= 0 { return 0; }
    if avail_w < copy_max { return avail_w; }
    return copy_max;
}

fn vp9_load_intra_above_u8(
    dst:       const u8[:],
    off:       i64,
    stride:    i64,
    x0:        i64,
    frame_w:   i64,
    bs:        i64,
    need_ar:   bool,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
    above:     u8[:],
) {
    let total = if need_ar { 2 * bs } else { bs };
    if !have_top {
        for i in 0..(total + 1) { above[i] = 127; }
        return;
    }
    let aro = off - stride;
    above[0] = if have_left { dst[aro - 1] } else { 129 };
    let copy_max = if need_ar && bs == 4 && have_tr { 8 } else { bs };
    let n_copy = vp9_clamp_copy_len(frame_w - x0, copy_max);
    for i in n_copy { above[1 + i] = dst[aro + i]; }
    let tail_v: u8 = if n_copy > 0 { above[n_copy] } else { 127 };
    for i in (1 + n_copy)..(1 + total) { above[i] = tail_v; }
}

fn vp9_load_intra_borders_u8(
    dst:       const u8[:],
    off:       i64,
    stride:    i64,
    x0:        i64,
    y0:        i64,
    frame_w:   i64,
    frame_h:   i64,
    bs:        i64,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
    above:     u8[:],
    left:      u8[:],
) {
    const EXTEND_MASK: i32[10] = [6, 4, 2, 8, 6, 6, 6, 2, 8, 6];
    let mask = EXTEND_MASK[mode];
    if (mask & 2) != 0 {
        vp9_load_intra_left_u8(dst, off, stride, y0, frame_h, bs, have_left, left);
    }
    if (mask & 12) != 0 {
        vp9_load_intra_above_u8(
            dst, off, stride, x0, frame_w, bs, (mask & 8) != 0, have_top, have_left, have_tr, above,
        );
    }
}

fn vp9_predict_intra_fallback_u8(
    dst:       u8[:],
    off:       i64,
    stride:    i64,
    bs:        i64,
    above:     const u8[:],
    left:      const u8[:],
    mode:      i32,
    have_top:  bool,
    have_left: bool,
) {
    if mode == VP9_DC_PRED {
        vp9_pred_dc_u8(dst, off, stride, bs, above, left, have_top, have_left);
    } else if mode == VP9_V_PRED {
        vp9_pred_v_u8(dst, off, stride, bs, above);
    } else if mode == VP9_H_PRED {
        vp9_pred_h_u8(dst, off, stride, bs, left);
    } else if mode == VP9_D45_PRED {
        vp9_pred_d45_u8(dst, off, stride, bs, above);
    } else if mode == VP9_D135_PRED {
        vp9_pred_d135_u8(dst, off, stride, bs, above, left);
    } else if mode == VP9_D117_PRED {
        vp9_pred_d117_u8(dst, off, stride, bs, above, left);
    } else if mode == VP9_D153_PRED {
        vp9_pred_d153_u8(dst, off, stride, bs, above, left);
    } else if mode == VP9_D207_PRED {
        vp9_pred_d207_u8(dst, off, stride, bs, left);
    } else if mode == VP9_D63_PRED {
        vp9_pred_d63_u8(dst, off, stride, bs, above);
    } else {
        vp9_pred_tm_u8(dst, off, stride, bs, above, left);
    }
}

// Native 8-bit `u8[:]` spatial intra prediction for one transform block at `dst[off]`.
fn vp9_predict_intra_block(
    dst:       u8[:],
    off:       i64,
    stride:    i64,
    x0:        i64,
    y0:        i64,
    frame_w:   i64,
    frame_h:   i64,
    tx_size:   i32,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
) {
    let bs: i64 = 4 << tx_size;
    guard stride >= bs && off >= 0 && off + (bs - 1) * stride + bs <= dst.len else { return; }
    var above: u8[65] = [0; 65];
    var left:  u8[32] = [0; 32];
    vp9_load_intra_borders_u8(dst, off, stride, x0, y0, frame_w, frame_h, bs, mode, have_top, have_left, have_tr, above[..], left[..]);

    if simd_enabled() && (mode == VP9_DC_PRED || mode == VP9_V_PRED || mode == VP9_H_PRED || mode == VP9_TM_PRED) {
        ktv_vp9_pred_intra_basic_u8(
            dst, off, stride, bs, above[..], left[..], mode,
            if have_top { 1 } else { 0 }, if have_left { 1 } else { 0 },
        );
        return;
    }

    vp9_predict_intra_fallback_u8(
        dst, off, stride, bs, above[..], left[..], mode, have_top, have_left,
    );
}

struct Vp9ScaleFactor {
    x_scale_fp: i32  = 16384,
    y_scale_fp: i32  = 16384,
    x_step_q4:  i32  = 16,
    y_step_q4:  i32  = 16,
    valid:      bool = true,
    scaled:     bool = false,
}

fn vp9_setup_scale_factors(sf: Vp9ScaleFactor&, ref_w: i32, ref_h: i32, cur_w: i32, cur_h: i32) {
    if !vp9_valid_ref_size(ref_w, ref_h, cur_w, cur_h) {
        sf.x_scale_fp = -1;
        sf.y_scale_fp = -1;
        sf.valid = false;
        sf.scaled = false;
        return;
    }
    sf.x_scale_fp = (ref_w << 14) / cur_w;
    sf.y_scale_fp = (ref_h << 14) / cur_h;
    let x64: i64 = sf.x_scale_fp;
    let y64: i64 = sf.y_scale_fp;
    sf.x_step_q4 = ((16 * x64) >> 14) as! i32;
    sf.y_step_q4 = ((16 * y64) >> 14) as! i32;
    sf.valid = true;
    sf.scaled = sf.x_scale_fp != 16384 || sf.y_scale_fp != 16384;
}

fn vp9_scale_coord(v: i32, scale_fp: i32) -> i32 {
    let v64: i64 = v;
    let s64: i64 = scale_fp;
    return ((v64 * s64) >> 14) as! i32;
}

fn vp9_scale_mv(mv_r: i32, mv_c: i32, x: i32, y: i32, sf: const Vp9ScaleFactor&) -> i32, i32 {
    let x_off = vp9_scale_coord(x << 4, sf.x_scale_fp) & 15;
    let y_off = vp9_scale_coord(y << 4, sf.y_scale_fp) & 15;
    return vp9_scale_coord(mv_r, sf.y_scale_fp) + y_off, vp9_scale_coord(mv_c, sf.x_scale_fp) + x_off;
}

fn vp9_clamp_mv_umv_sb(
    mv_r:      i32,
    mv_c:      i32,
    bw_px:     i32,
    bh_px:     i32,
    ss_x:      i32,
    ss_y:      i32,
    mb_left:   i32,
    mb_right:  i32,
    mb_top:    i32,
    mb_bottom: i32,
) -> i32, i32 {
    let sp_l = (4 + bw_px) << 4;
    let sp_r = sp_l - 16;
    let sp_t = (4 + bh_px) << 4;
    let sp_b = sp_t - 16;
    let r = iclip(mv_r << (1 - ss_y), (mb_top << (1 - ss_y)) - sp_t, (mb_bottom << (1 - ss_y)) + sp_b);
    let c = iclip(mv_c << (1 - ss_x), (mb_left << (1 - ss_x)) - sp_l, (mb_right << (1 - ss_x)) + sp_r);
    return r, c;
}

fn vp9_sample_clamped(src: const u16[:], stride: i64, ref_w: i64, ref_h: i64, px: i64, py: i64) -> i32 {
    let cx = if px < 0 { 0 } else if px >= ref_w { ref_w - 1 } else { px };
    let cy = if py < 0 { 0 } else if py >= ref_h { ref_h - 1 } else { py };
    let v: i32 = src[cy * stride + cx];
    return v;
}

fn vp9_put_pred_px(dst: u16[:], off: i64, val: u16, avg: bool) {
    dst[off] = if avg { vp9_avg2_u16(dst[off], val) } else { val };
}

fn vp9_convolve_copy_avg(
    ref_plane:  const u16[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    w:          i64,
    h:          i64,
    avg:        bool,
) {
    for y in h {
        let doff = dst_off + y * dst_stride;
        for x in w {
            let v = vp9_sample_clamped(ref_plane, ref_stride, ref_w, ref_h, px0 + x, py0 + y) as! u16;
            vp9_put_pred_px(dst, doff + x, v, avg);
        }
    }
}

fn vp9_convolve_horiz_only(
    ref_plane:  const u16[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    x0_q4:      i32,
    xs:         i32,
    w:          i64,
    h:          i64,
    avg:        bool,
    bd:         i32,
) {
    let fbase: i64 = flt * 128;
    for y in h {
        var x_q4 = x0_q4;
        let doff = dst_off + y * dst_stride;
        for x in w {
            let sx:    i64 = px0 + (x_q4 >> 4) - 3;
            let phase: i64 = x_q4 & 15;
            let fo = fbase + phase * 8;
            var sum: i32 = 0;
            for k in 8 {
                sum += vp9_sample_clamped(ref_plane, ref_stride, ref_w, ref_h, sx + k, py0 + y) * VP9_SUBPEL_FILTERS[fo + k];
            }
            vp9_put_pred_px(dst, doff + x, vp9_clamp_bd((sum + 64) >> 7, bd), avg);
            x_q4 += xs;
        }
    }
}

fn vp9_convolve_vert_only(
    ref_plane:  const u16[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    y0_q4:      i32,
    ys:         i32,
    w:          i64,
    h:          i64,
    avg:        bool,
    bd:         i32,
) {
    let fbase: i64 = flt * 128;
    for x in w {
        var y_q4 = y0_q4;
        for y in h {
            let sy:    i64 = py0 + (y_q4 >> 4) - 3;
            let phase: i64 = y_q4 & 15;
            let fo = fbase + phase * 8;
            var sum: i32 = 0;
            for k in 8 {
                sum += vp9_sample_clamped(ref_plane, ref_stride, ref_w, ref_h, px0 + x, sy + k) * VP9_SUBPEL_FILTERS[fo + k];
            }
            vp9_put_pred_px(dst, dst_off + y * dst_stride + x, vp9_clamp_bd((sum + 64) >> 7, bd), avg);
            y_q4 += ys;
        }
    }
}

fn vp9_convolve_2d(
    ref_plane:  const u16[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    x0_q4:      i32,
    xs:         i32,
    y0_q4:      i32,
    ys:         i32,
    w:          i64,
    h:          i64,
    avg:        bool,
    bd:         i32,
) {
    // 64 * 135 intermediate u16 buffer (exact max span for 1/2x scaled 64x64 + 7 taps).
    var tmp: u16[8640] = [0; 8640];
    let inter_h: i64 = ((((h as! i32) - 1) * ys + y0_q4) >> 4) + 8;
    let fbase:   i64 = flt * 128;
    guard inter_h <= 135 && w <= 64 else { return; }

    for ty in inter_h {
        var x_q4 = x0_q4;
        let toff = ty * 64;
        let sy = py0 - 3 + ty;
        for x in w {
            let sx: i64 = px0 + (x_q4 >> 4) - 3;
            let fo = fbase + (x_q4 & 15) * 8;
            var sum: i32 = 0;
            for k in 8 {
                sum += vp9_sample_clamped(ref_plane, ref_stride, ref_w, ref_h, sx + k, sy) * VP9_SUBPEL_FILTERS[fo + k];
            }
            tmp[toff + x] = vp9_clamp_bd((sum + 64) >> 7, bd);
            x_q4 += xs;
        }
    }
    for x in w {
        var y_q4 = y0_q4;
        for y in h {
            let ty0: i64 = y_q4 >> 4;
            let fo = fbase + (y_q4 & 15) * 8;
            var sum: i32 = 0;
            for k in 8 {
                let tv: i32 = tmp[(ty0 + k) * 64 + x];
                sum += tv * VP9_SUBPEL_FILTERS[fo + k];
            }
            vp9_put_pred_px(dst, dst_off + y * dst_stride + x, vp9_clamp_bd((sum + 64) >> 7, bd), avg);
            y_q4 += ys;
        }
    }
}

// Builds inter prediction (single `avg = false` or second compound ref `avg = true`) for a plane region.
fn vp9_predict_inter_plane_u16(
    ref_plane:  const u16[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    x_start:    i32,
    y_start:    i32,
    x_blk:      i32,
    y_blk:      i32,
    bw_px:      i32,
    bh_px:      i32,
    w:          i64,
    h:          i64,
    mi_x:       i32,
    mi_y:       i32,
    ss_x:       i32,
    ss_y:       i32,
    mb_left:    i32,
    mb_right:   i32,
    mb_top:     i32,
    mb_bottom:  i32,
    mv_r:       i32,
    mv_c:       i32,
    flt:        i32,
    sf:         const Vp9ScaleFactor&,
    avg:        bool,
    bd:         i32,
) {
    var x0 = x_start + x_blk;
    var y0 = y_start + y_blk;
    var scaled_r = mv_r << (1 - ss_y);
    var scaled_c = mv_c << (1 - ss_x);
    var xs: i32 = 16;
    var ys: i32 = 16;

    if sf.scaled {
        let cr, cc = vp9_clamp_mv_umv_sb(mv_r, mv_c, bw_px, bh_px, ss_x, ss_y, mb_left, mb_right, mb_top, mb_bottom);
        x0 = vp9_scale_coord(x0, sf.x_scale_fp);
        y0 = vp9_scale_coord(y0, sf.y_scale_fp);
        scaled_r, scaled_c = vp9_scale_mv(cr, cc, mi_x + x_blk, mi_y + y_blk, sf);
        xs = sf.x_step_q4;
        ys = sf.y_step_q4;
    }

    let subpel_x = scaled_c & 15;
    let subpel_y = scaled_r & 15;
    let px0: i64 = x0 + (scaled_c >> 4);
    let py0: i64 = y0 + (scaled_r >> 4);
    let need_x = subpel_x != 0 || xs != 16;
    let need_y = subpel_y != 0 || ys != 16;

    if simd_enabled() && !sf.scaled {
        ktv_vp9_predict_inter_unscaled_u16(
            ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride,
            px0, py0, flt, subpel_x, subpel_y, w, h, if avg { 1 } else { 0 }, bd,
        );
        return;
    }

    if !need_x && !need_y {
        vp9_convolve_copy_avg(ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride, px0, py0, w, h, avg);
    } else if need_x && !need_y {
        vp9_convolve_horiz_only(ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride, px0, py0, flt, subpel_x, xs, w, h, avg, bd);
    } else if !need_x && need_y {
        vp9_convolve_vert_only(ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride, px0, py0, flt, subpel_y, ys, w, h, avg, bd);
    } else {
        vp9_convolve_2d(ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride, px0, py0, flt, subpel_x, xs, subpel_y, ys, w, h, avg, bd);
    }
}

checkfree inline fn vp9_sample_clamped_u8(src: const u8[:], stride: i64, ref_w: i64, ref_h: i64, px: i64, py: i64) -> i32 {
    let cx = if px < 0 { 0 } else if px >= ref_w { ref_w - 1 } else { px };
    let cy = if py < 0 { 0 } else if py >= ref_h { ref_h - 1 } else { py };
    let idx = cy * stride + cx;
    guard idx >= 0 && idx < src.len else { return 0; }
    let v: i32 = src[idx];
    return v;
}

inline fn vp9_put_pred_px_u8(dst: u8[:], off: i64, val: u8, avg: bool) {
    dst[off] = if avg { vp9_avg2_u8(dst[off], val) } else { val };
}

fn vp9_convolve_copy_avg_u8(
    ref_plane:  const u8[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    w:          i64,
    h:          i64,
    avg:        bool,
) {
    for y in h {
        let doff = dst_off + y * dst_stride;
        for x in w {
            let v = vp9_sample_clamped_u8(ref_plane, ref_stride, ref_w, ref_h, px0 + x, py0 + y) as! u8;
            vp9_put_pred_px_u8(dst, doff + x, v, avg);
        }
    }
}

fn vp9_convolve_horiz_only_u8(
    ref_plane:  const u8[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    x0_q4:      i32,
    xs:         i32,
    w:          i64,
    h:          i64,
    avg:        bool,
) {
    let fbase: i64 = flt * 128;
    for y in h {
        var x_q4 = x0_q4;
        let doff = dst_off + y * dst_stride;
        for x in w {
            let sx:    i64 = px0 + (x_q4 >> 4) - 3;
            let phase: i64 = x_q4 & 15;
            let fo = fbase + phase * 8;
            var sum: i32 = 0;
            for k in 8 {
                sum += vp9_sample_clamped_u8(ref_plane, ref_stride, ref_w, ref_h, sx + k, py0 + y) * VP9_SUBPEL_FILTERS[fo + k];
            }
            vp9_put_pred_px_u8(dst, doff + x, vp9_clamp_u8((sum + 64) >> 7), avg);
            x_q4 += xs;
        }
    }
}

fn vp9_convolve_vert_only_u8(
    ref_plane:  const u8[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    y0_q4:      i32,
    ys:         i32,
    w:          i64,
    h:          i64,
    avg:        bool,
) {
    let fbase: i64 = flt * 128;
    for x in w {
        var y_q4 = y0_q4;
        for y in h {
            let sy:    i64 = py0 + (y_q4 >> 4) - 3;
            let phase: i64 = y_q4 & 15;
            let fo = fbase + phase * 8;
            var sum: i32 = 0;
            for k in 8 {
                sum += vp9_sample_clamped_u8(ref_plane, ref_stride, ref_w, ref_h, px0 + x, sy + k) * VP9_SUBPEL_FILTERS[fo + k];
            }
            vp9_put_pred_px_u8(dst, dst_off + y * dst_stride + x, vp9_clamp_u8((sum + 64) >> 7), avg);
            y_q4 += ys;
        }
    }
}

fn vp9_convolve_2d_u8(
    ref_plane:  const u8[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    x0_q4:      i32,
    xs:         i32,
    y0_q4:      i32,
    ys:         i32,
    w:          i64,
    h:          i64,
    avg:        bool,
) {
    var tmp: u8[8640] = [0; 8640];
    let inter_h: i64 = ((((h as! i32) - 1) * ys + y0_q4) >> 4) + 8;
    let fbase:   i64 = flt * 128;
    guard inter_h <= 135 && w <= 64 else { return; }

    for ty in inter_h {
        var x_q4 = x0_q4;
        let toff = ty * 64;
        let sy = py0 - 3 + ty;
        for x in w {
            let sx: i64 = px0 + (x_q4 >> 4) - 3;
            let fo = fbase + (x_q4 & 15) * 8;
            var sum: i32 = 0;
            for k in 8 {
                sum += vp9_sample_clamped_u8(ref_plane, ref_stride, ref_w, ref_h, sx + k, sy) * VP9_SUBPEL_FILTERS[fo + k];
            }
            tmp[toff + x] = vp9_clamp_u8((sum + 64) >> 7);
            x_q4 += xs;
        }
    }
    for x in w {
        var y_q4 = y0_q4;
        for y in h {
            let ty0: i64 = y_q4 >> 4;
            let fo = fbase + (y_q4 & 15) * 8;
            var sum: i32 = 0;
            for k in 8 {
                let tv: i32 = tmp[(ty0 + k) * 64 + x];
                sum += tv * VP9_SUBPEL_FILTERS[fo + k];
            }
            vp9_put_pred_px_u8(dst, dst_off + y * dst_stride + x, vp9_clamp_u8((sum + 64) >> 7), avg);
            y_q4 += ys;
        }
    }
}

// Native 8-bit `u8[:]` inter prediction for a plane region.
fn vp9_predict_inter_plane(
    ref_plane:  const u8[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    x_start:    i32,
    y_start:    i32,
    x_blk:      i32,
    y_blk:      i32,
    bw_px:      i32,
    bh_px:      i32,
    w:          i64,
    h:          i64,
    mi_x:       i32,
    mi_y:       i32,
    ss_x:       i32,
    ss_y:       i32,
    mb_left:    i32,
    mb_right:   i32,
    mb_top:     i32,
    mb_bottom:  i32,
    mv_r:       i32,
    mv_c:       i32,
    flt:        i32,
    sf:         const Vp9ScaleFactor&,
    avg:        bool,
) {
    var x0 = x_start + x_blk;
    var y0 = y_start + y_blk;
    var scaled_r = mv_r << (1 - ss_y);
    var scaled_c = mv_c << (1 - ss_x);
    var xs: i32 = 16;
    var ys: i32 = 16;

    if sf.scaled {
        let cr, cc = vp9_clamp_mv_umv_sb(mv_r, mv_c, bw_px, bh_px, ss_x, ss_y, mb_left, mb_right, mb_top, mb_bottom);
        x0 = vp9_scale_coord(x0, sf.x_scale_fp);
        y0 = vp9_scale_coord(y0, sf.y_scale_fp);
        scaled_r, scaled_c = vp9_scale_mv(cr, cc, mi_x + x_blk, mi_y + y_blk, sf);
        xs = sf.x_step_q4;
        ys = sf.y_step_q4;
    }

    let subpel_x = scaled_c & 15;
    let subpel_y = scaled_r & 15;
    let px0: i64 = x0 + (scaled_c >> 4);
    let py0: i64 = y0 + (scaled_r >> 4);
    let need_x = subpel_x != 0 || xs != 16;
    let need_y = subpel_y != 0 || ys != 16;

    if simd_enabled() && !sf.scaled {
        ktv_vp9_predict_inter_unscaled_u8(
            ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride,
            px0, py0, flt, subpel_x, subpel_y, w, h, if avg { 1 } else { 0 },
        );
        return;
    }

    if !need_x && !need_y {
        vp9_convolve_copy_avg_u8(ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride, px0, py0, w, h, avg);
    } else if need_x && !need_y {
        vp9_convolve_horiz_only_u8(ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride, px0, py0, flt, subpel_x, xs, w, h, avg);
    } else if !need_x && need_y {
        vp9_convolve_vert_only_u8(ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride, px0, py0, flt, subpel_y, ys, w, h, avg);
    } else {
        vp9_convolve_2d_u8(ref_plane, ref_stride, ref_w, ref_h, dst, dst_off, dst_stride, px0, py0, flt, subpel_x, xs, subpel_y, ys, w, h, avg);
    }
}
