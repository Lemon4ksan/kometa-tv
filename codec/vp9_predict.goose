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

checkfree fn vp9_pred_fill_rect(dst: u16[:], off: i64, stride: i64, bs: i64, val: u16) {
    guard bs > 0 && bs <= 32 && stride >= bs && off >= 0 else { return; }
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        guard ro >= 0 && re >= ro && re <= dst.len else { return; }
        fill(dst[ro..re], val);
    }
}

checkfree fn vp9_pred_dc(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:], have_top: bool, have_left: bool, bd: i32) {
    if !have_top && !have_left {
        vp9_pred_fill_rect(dst, off, stride, bs, (1 << (bd - 1)) as! u16);
        return;
    }
    guard bs > 0 && bs <= 32 && above.len >= bs + 1 && left.len >= bs else { return; }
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
        for i in bs { sum += above[1 + i]; }
    } else {
        for i in bs { sum += left[i]; }
    }
    let dc = ((sum + (bs_i >> 1)) / bs_i) as! u16;
    vp9_pred_fill_rect(dst, off, stride, bs, dc);
}

checkfree fn vp9_pred_v(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:]) {
    guard bs > 0 && bs <= 32 && stride >= bs && off >= 0 && above.len >= bs + 1 else { return; }
    let ab = above[1..1 + bs];
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        guard ro >= 0 && re >= ro && re <= dst.len else { return; }
        dst[ro..re].move_from(ab);
    }
}

checkfree fn vp9_pred_h(dst: u16[:], off: i64, stride: i64, bs: i64, left: const u16[:]) {
    guard bs > 0 && bs <= 32 && stride >= bs && off >= 0 && left.len >= bs else { return; }
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        guard ro >= 0 && re >= ro && re <= dst.len else { return; }
        fill(dst[ro..re], left[r]);
    }
}

checkfree inline fn vp9_put4_u16(dst: u16[:], off: i64, a: u16, b: u16, c: u16, d: u16) {
    let e = off + 4;
    guard off >= 0 && e >= off && e <= dst.len else { return; }
    let r = dst[off..e];
    guard r.len >= 4 else { return; }
    r[0] = a;
    r[1] = b;
    r[2] = c;
    r[3] = d;
}

checkfree fn vp9_pred_tm(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:], bd: i32) {
    guard bs > 0 && bs <= 32 && stride >= bs && off >= 0 && above.len >= bs + 1 && left.len >= bs else { return; }
    let ab = above[1..1 + bs];
    let tl: i32 = above[0];
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        guard ro >= 0 && re >= ro && re <= dst.len else { return; }
        let row = dst[ro..re];
        guard row.len >= bs && ab.len >= bs else { return; }
        let l: i32 = left[r];
        for c in bs {
            let a: i32 = ab[c];
            row[c] = vp9_clamp_bd(l + a - tl, bd);
        }
    }
}

checkfree fn vp9_pred_d45_4(dst: u16[:], off: i64, stride: i64, above: const u16[:]) {
    guard above.len >= 9 else { return; }
    var a: u16[9] = [0; 9];
    a[0..9].move_from(above[0..9]);
    let d0 = vp9_avg3_u16(a[1], a[2], a[3]);
    let d1 = vp9_avg3_u16(a[2], a[3], a[4]);
    let d2 = vp9_avg3_u16(a[3], a[4], a[5]);
    let d3 = vp9_avg3_u16(a[4], a[5], a[6]);
    let d4 = vp9_avg3_u16(a[5], a[6], a[7]);
    let d5 = vp9_avg3_u16(a[6], a[7], a[8]);
    let d6 = a[8];
    vp9_put4_u16(dst, off, d0, d1, d2, d3);
    vp9_put4_u16(dst, off + stride, d1, d2, d3, d4);
    vp9_put4_u16(dst, off + 2 * stride, d2, d3, d4, d5);
    vp9_put4_u16(dst, off + 3 * stride, d3, d4, d5, d6);
}

checkfree fn vp9_pred_d45(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:]) {
    if bs == 4 {
        vp9_pred_d45_4(dst, off, stride, above);
        return;
    }
    let e0 = off + bs;
    guard bs > 4 && bs <= 32 && stride >= bs && off >= 0 && e0 >= off && e0 <= dst.len && above.len >= bs + 3 else { return; }
    let above_right = above[bs];
    let row0 = dst[off..e0];
    guard row0.len >= bs else { return; }
    for x in (bs - 1) { row0[x] = vp9_avg3_u16(above[1 + x], above[2 + x], above[3 + x]); }
    row0[bs - 1] = above_right;
    for r in 1..bs {
        let ro = off + r * stride;
        let copy_n = bs - 1 - r;
        vp9_copy_span(dst, ro, dst, off + r, copy_n);
        vp9_fill_span(dst, ro + copy_n, ro + bs, above_right);
    }
}

checkfree fn vp9_pred_d63_4(dst: u16[:], off: i64, stride: i64, above: const u16[:]) {
    guard above.len >= 8 else { return; }
    var a: u16[8] = [0; 8];
    a[0..8].move_from(above[0..8]);
    let e0 = vp9_avg2_u16(a[1], a[2]);
    let e1 = vp9_avg2_u16(a[2], a[3]);
    let e2 = vp9_avg2_u16(a[3], a[4]);
    let e3 = vp9_avg2_u16(a[4], a[5]);
    let e4 = vp9_avg2_u16(a[5], a[6]);
    let o0 = vp9_avg3_u16(a[1], a[2], a[3]);
    let o1 = vp9_avg3_u16(a[2], a[3], a[4]);
    let o2 = vp9_avg3_u16(a[3], a[4], a[5]);
    let o3 = vp9_avg3_u16(a[4], a[5], a[6]);
    let o4 = vp9_avg3_u16(a[5], a[6], a[7]);
    vp9_put4_u16(dst, off, e0, e1, e2, e3);
    vp9_put4_u16(dst, off + stride, o0, o1, o2, o3);
    vp9_put4_u16(dst, off + 2 * stride, e1, e2, e3, e4);
    vp9_put4_u16(dst, off + 3 * stride, o1, o2, o3, o4);
}

checkfree fn vp9_pred_d63_top2(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:]) {
    let e0 = off + bs;
    let r1 = off + stride;
    let e1 = r1 + bs;
    guard bs > 4 && bs <= 32 && off >= 0 && e0 >= off && e0 <= dst.len && above.len >= bs + 3 else { return; }
    guard r1 >= 0 && e1 >= r1 && e1 <= dst.len else { return; }
    let row0 = dst[off..e0];
    guard row0.len >= bs else { return; }
    for c in bs { row0[c] = vp9_avg2_u16(above[1 + c], above[2 + c]); }
    let row1 = dst[r1..e1];
    guard row1.len >= bs else { return; }
    for c in bs { row1[c] = vp9_avg3_u16(above[1 + c], above[2 + c], above[3 + c]); }
}

checkfree fn vp9_pred_d63(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:]) {
    if bs == 4 {
        vp9_pred_d63_4(dst, off, stride, above);
        return;
    }
    guard bs > 4 && bs <= 32 && stride >= bs && off >= 0 && above.len >= bs + 3 else { return; }
    let fill_v = above[bs];
    vp9_pred_d63_top2(dst, off, stride, bs, above);
    let r1 = off + stride;
    var r:    i64 = 2;
    var size: i64 = bs - 2;
    while r < bs {
        let half = r >> 1;
        let ro0 = off + r * stride;
        let ro1 = ro0 + stride;
        vp9_copy_span(dst, ro0, dst, off + half, size);
        vp9_copy_span(dst, ro1, dst, r1 + half, size);
        vp9_fill_span(dst, ro0 + size, ro0 + bs, fill_v);
        vp9_fill_span(dst, ro1 + size, ro1 + bs, fill_v);
        r += 2;
        size -= 1;
    }
}

checkfree fn vp9_pred_d117(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:]) {
    let e0 = off + bs;
    let r1 = off + stride;
    let e1 = r1 + bs;
    let r2 = off + 2 * stride;
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 && e0 >= off && e0 <= dst.len else { return; }
    guard r1 >= 0 && e1 >= r1 && e1 <= dst.len && r2 >= 0 && r2 < dst.len && above.len >= bs + 1 && left.len >= bs else { return; }
    let row0 = dst[off..e0];
    guard row0.len >= bs else { return; }
    for c in bs { row0[c] = vp9_avg2_u16(above[c], above[1 + c]); }
    let row1 = dst[r1..e1];
    guard row1.len >= bs else { return; }
    row1[0] = vp9_avg3_u16(left[0], above[0], above[1]);
    for c in 1..bs { row1[c] = vp9_avg3_u16(above[c - 1], above[c], above[1 + c]); }
    dst[r2] = vp9_avg3_u16(above[0], left[0], left[1]);
    for r in 3..bs {
        let ro = off + r * stride;
        guard ro >= 0 && ro < dst.len else { return; }
        dst[ro] = vp9_avg3_u16(left[r - 3], left[r - 2], left[r - 1]);
    }
    for r in 2..bs {
        let ro = off + r * stride;
        let prev = off + (r - 2) * stride;
        vp9_copy_span(dst, ro + 1, dst, prev, bs - 1);
    }
}

checkfree fn vp9_pred_d135(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:]) {
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 && above.len >= bs + 2 && left.len >= bs else { return; }
    var border: u16[63] = [0; 63];
    var li:     i64     = bs - 3;
    for i in (bs - 2) {
        guard li >= 0 && li + 2 < left.len else { return; }
        border[i] = vp9_avg3_u16(left[li], left[li + 1], left[li + 2]);
        li -= 1;
    }
    border[bs - 2] = vp9_avg3_u16(above[0], left[0], left[1]);
    border[bs - 1] = vp9_avg3_u16(left[0], above[0], above[1]);
    border[bs] = vp9_avg3_u16(above[0], above[1], above[2]);
    for i in (bs - 2) {
        border[bs + 1 + i] = vp9_avg3_u16(above[1 + i], above[2 + i], above[3 + i]);
    }
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        let bo = bs - 1 - r;
        guard ro >= 0 && re >= ro && re <= dst.len && bo >= 0 && bo + bs <= 63 else { return; }
        dst[ro..re].move_from(border[bo..bo + bs]);
    }
}

checkfree fn vp9_pred_d153_rows(dst: u16[:], off: i64, stride: i64, bs: i64) {
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 else { return; }
    for r in 1..bs {
        let ro = off + r * stride;
        let prev = off + (r - 1) * stride;
        vp9_copy_span(dst, ro + 2, dst, prev, bs - 2);
    }
}

checkfree fn vp9_pred_d153(dst: u16[:], off: i64, stride: i64, bs: i64, above: const u16[:], left: const u16[:]) {
    let e0 = off + bs;
    let p1 = off + stride + 1;
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 && e0 >= off && e0 <= dst.len else { return; }
    guard p1 >= 0 && p1 < dst.len && above.len >= bs + 1 && left.len >= bs else { return; }
    let row0 = dst[off..e0];
    guard row0.len >= bs else { return; }
    row0[0] = vp9_avg2_u16(above[0], left[0]);
    row0[1] = vp9_avg3_u16(left[0], above[0], above[1]);
    for c in 0..(bs - 2) { row0[2 + c] = vp9_avg3_u16(above[c], above[1 + c], above[2 + c]); }
    for r in 1..bs {
        let ro = off + r * stride;
        guard ro >= 0 && ro < dst.len else { return; }
        dst[ro] = vp9_avg2_u16(left[r - 1], left[r]);
    }
    dst[p1] = vp9_avg3_u16(above[0], left[0], left[1]);
    for r in 2..bs {
        let ro1 = off + r * stride + 1;
        guard ro1 >= 0 && ro1 < dst.len else { return; }
        dst[ro1] = vp9_avg3_u16(left[r - 2], left[r - 1], left[r]);
    }
    vp9_pred_d153_rows(dst, off, stride, bs);
}

checkfree fn vp9_pred_d207_rows(dst: u16[:], off: i64, stride: i64, bs: i64) {
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 else { return; }
    var r: i64 = bs - 2;
    while r >= 0 {
        let ro = off + r * stride;
        let next = off + (r + 1) * stride;
        vp9_copy_span(dst, ro + 2, dst, next, bs - 2);
        r -= 1;
    }
}

checkfree fn vp9_pred_d207(dst: u16[:], off: i64, stride: i64, bs: i64, left: const u16[:]) {
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 && left.len >= bs else { return; }
    let bot = off + (bs - 1) * stride;
    guard bot >= 0 && bot < dst.len else { return; }
    for r in 0..(bs - 1) {
        let ro = off + r * stride;
        guard ro >= 0 && ro < dst.len else { return; }
        dst[ro] = vp9_avg2_u16(left[r], left[r + 1]);
    }
    let lb = left[bs - 1];
    dst[bot] = lb;
    for r in 0..(bs - 2) {
        let ro1 = off + r * stride + 1;
        guard ro1 >= 0 && ro1 < dst.len else { return; }
        dst[ro1] = vp9_avg3_u16(left[r], left[r + 1], left[r + 2]);
    }
    let r_b2 = off + (bs - 2) * stride + 1;
    guard r_b2 >= 0 && r_b2 < dst.len else { return; }
    dst[r_b2] = vp9_avg3_u16(left[bs - 2], lb, lb);
    vp9_fill_span(dst, bot + 1, bot + bs, lb);
    vp9_pred_d207_rows(dst, off, stride, bs);
}

checkfree fn vp9_load_intra_left_clip(
    dst:      const u16[:],
    off:      i64,
    stride:   i64,
    valid_h:  i64,
    bs:       i64,
    left_def: u16,
    left:     u16[:],
) {
    guard bs > 0 && bs <= 32 && left.len >= bs && stride >= bs && off >= 1 else { return; }
    if valid_h <= 0 {
        fill(left[0..bs], left_def);
        return;
    }
    guard valid_h <= bs else { return; }
    for i in valid_h {
        let idx = off + i * stride - 1;
        guard idx >= 0 && idx < dst.len else { return; }
        left[i] = dst[idx];
    }
    let f_idx = off + (valid_h - 1) * stride - 1;
    guard f_idx >= 0 && f_idx < dst.len else { return; }
    let fill_l = dst[f_idx];
    fill(left[valid_h..bs], fill_l);
}

checkfree fn vp9_load_intra_left(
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
    guard bs > 0 && bs <= 32 && left.len >= bs && stride >= bs && off >= 0 else { return; }
    let left_def: u16 = ((1 << (bd - 1)) + 1) as! u16;
    if !have_left {
        fill(left[0..bs], left_def);
        return;
    }
    guard off >= 1 else { return; }
    if y0 + bs <= frame_h {
        for i in bs {
            let idx = off + i * stride - 1;
            guard idx >= 0 && idx < dst.len else { return; }
            left[i] = dst[idx];
        }
        return;
    }
    vp9_load_intra_left_clip(dst, off, stride, frame_h - y0, bs, left_def, left);
}

checkfree fn vp9_fill_span(buf: u16[:], start: i64, end_idx: i64, val: u16) {
    guard start >= 0 && end_idx >= start && end_idx <= buf.len else { return; }
    fill(buf[start..end_idx], val);
}

checkfree fn vp9_copy_span(dst: u16[:], doff: i64, src: const u16[:], soff: i64, n: i64) {
    let de = doff + n;
    let se = soff + n;
    guard n >= 0 && doff >= 0 && de >= doff && de <= dst.len && soff >= 0 && se >= soff && se <= src.len else { return; }
    dst[doff..de].move_from(src[soff..se]);
}

checkfree fn vp9_load_intra_above_top(
    dst:       const u16[:],
    aro:       i64,
    x0:        i64,
    frame_w:   i64,
    bs:        i64,
    total:     i64,
    need_ar:   bool,
    have_left: bool,
    have_tr:   bool,
    above_def: u16,
    tl_def:    u16,
    above:     u16[:],
) {
    guard aro >= 0 && aro < dst.len && bs > 0 && above.len >= total + 1 else { return; }
    above[0] = if have_left && aro >= 1 { dst[aro - 1] } else { tl_def };
    let copy_max = if need_ar && bs == 4 && have_tr { 8 } else { bs };
    let n_copy = vp9_clamp_copy_len(frame_w - x0, copy_max);
    vp9_copy_span(above, 1, dst, aro, n_copy);
    let tail_v: u16 = if n_copy > 0 && n_copy < above.len { above[n_copy] } else { above_def };
    vp9_fill_span(above, 1 + n_copy, 1 + total, tail_v);
}

checkfree fn vp9_load_intra_above(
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
    guard bs > 0 && bs <= 32 && above.len >= 2 * bs + 1 else { return; }
    let above_def: u16 = ((1 << (bd - 1)) - 1) as! u16;
    let tl_def:    u16 = ((1 << (bd - 1)) + 1) as! u16;
    let total = if need_ar { 2 * bs } else { bs };
    if !have_top {
        vp9_fill_span(above, 0, total + 1, above_def);
        return;
    }
    vp9_load_intra_above_top(dst, off - stride, x0, frame_w, bs, total, need_ar, have_left, have_tr, above_def, tl_def, above);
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
    guard mode >= 0 && mode < 10 else { return; }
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
checkfree fn vp9_pred_fill_rect_u8(dst: u8[:], off: i64, stride: i64, bs: i64, val: u8) {
    guard bs > 0 && bs <= 32 && stride >= bs && off >= 0 else { return; }
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        guard ro >= 0 && re >= ro && re <= dst.len else { return; }
        fill(dst[ro..re], val);
    }
}

checkfree fn vp9_pred_dc_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:], have_top: bool, have_left: bool) {
    if !have_top && !have_left {
        vp9_pred_fill_rect_u8(dst, off, stride, bs, 128);
        return;
    }
    guard bs > 0 && bs <= 32 && above.len >= bs + 1 && left.len >= bs else { return; }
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

checkfree fn vp9_pred_v_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:]) {
    guard bs > 0 && bs <= 32 && stride >= bs && off >= 0 && above.len >= bs + 1 else { return; }
    let ab = above[1..1 + bs];
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        guard ro >= 0 && re >= ro && re <= dst.len else { return; }
        dst[ro..re].move_from(ab);
    }
}

checkfree fn vp9_pred_h_u8(dst: u8[:], off: i64, stride: i64, bs: i64, left: const u8[:]) {
    guard bs > 0 && bs <= 32 && stride >= bs && off >= 0 && left.len >= bs else { return; }
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        guard ro >= 0 && re >= ro && re <= dst.len else { return; }
        fill(dst[ro..re], left[r]);
    }
}

checkfree inline fn vp9_put4_u8(dst: u8[:], off: i64, a: u8, b: u8, c: u8, d: u8) {
    let e = off + 4;
    guard off >= 0 && e >= off && e <= dst.len else { return; }
    let r = dst[off..e];
    guard r.len >= 4 else { return; }
    r[0] = a;
    r[1] = b;
    r[2] = c;
    r[3] = d;
}

checkfree fn vp9_fill_span_u8(buf: u8[:], start: i64, end_idx: i64, val: u8) {
    guard start >= 0 && end_idx >= start && end_idx <= buf.len else { return; }
    fill(buf[start..end_idx], val);
}

checkfree fn vp9_copy_span_u8(dst: u8[:], doff: i64, src: const u8[:], soff: i64, n: i64) {
    let de = doff + n;
    let se = soff + n;
    guard n >= 0 && doff >= 0 && de >= doff && de <= dst.len && soff >= 0 && se >= soff && se <= src.len else { return; }
    dst[doff..de].move_from(src[soff..se]);
}

checkfree fn vp9_pred_tm_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:]) {
    guard bs > 0 && bs <= 32 && stride >= bs && off >= 0 && above.len >= bs + 1 && left.len >= bs else { return; }
    let ab = above[1..1 + bs];
    let tl: i32 = above[0];
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        guard ro >= 0 && re >= ro && re <= dst.len else { return; }
        let row = dst[ro..re];
        guard row.len >= bs && ab.len >= bs else { return; }
        let l: i32 = left[r];
        for c in bs {
            let a: i32 = ab[c];
            row[c] = vp9_clamp_u8(l + a - tl);
        }
    }
}

checkfree fn vp9_pred_d45_4_u8(dst: u8[:], off: i64, stride: i64, above: const u8[:]) {
    guard above.len >= 9 else { return; }
    var a: u8[9] = [0; 9];
    a[0..9].move_from(above[0..9]);
    let d0 = vp9_avg3_u8(a[1], a[2], a[3]);
    let d1 = vp9_avg3_u8(a[2], a[3], a[4]);
    let d2 = vp9_avg3_u8(a[3], a[4], a[5]);
    let d3 = vp9_avg3_u8(a[4], a[5], a[6]);
    let d4 = vp9_avg3_u8(a[5], a[6], a[7]);
    let d5 = vp9_avg3_u8(a[6], a[7], a[8]);
    let d6 = a[8];
    vp9_put4_u8(dst, off, d0, d1, d2, d3);
    vp9_put4_u8(dst, off + stride, d1, d2, d3, d4);
    vp9_put4_u8(dst, off + 2 * stride, d2, d3, d4, d5);
    vp9_put4_u8(dst, off + 3 * stride, d3, d4, d5, d6);
}

checkfree fn vp9_pred_d45_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:]) {
    if bs == 4 {
        vp9_pred_d45_4_u8(dst, off, stride, above);
        return;
    }
    let e0 = off + bs;
    guard bs > 4 && bs <= 32 && stride >= bs && off >= 0 && e0 >= off && e0 <= dst.len && above.len >= bs + 3 else { return; }
    let above_right = above[bs];
    let row0 = dst[off..e0];
    guard row0.len >= bs else { return; }
    for x in (bs - 1) { row0[x] = vp9_avg3_u8(above[1 + x], above[2 + x], above[3 + x]); }
    row0[bs - 1] = above_right;
    for r in 1..bs {
        let ro = off + r * stride;
        let copy_n = bs - 1 - r;
        vp9_copy_span_u8(dst, ro, dst, off + r, copy_n);
        vp9_fill_span_u8(dst, ro + copy_n, ro + bs, above_right);
    }
}

checkfree fn vp9_pred_d63_4_u8(dst: u8[:], off: i64, stride: i64, above: const u8[:]) {
    guard above.len >= 8 else { return; }
    var a: u8[8] = [0; 8];
    a[0..8].move_from(above[0..8]);
    let e0 = vp9_avg2_u8(a[1], a[2]);
    let e1 = vp9_avg2_u8(a[2], a[3]);
    let e2 = vp9_avg2_u8(a[3], a[4]);
    let e3 = vp9_avg2_u8(a[4], a[5]);
    let e4 = vp9_avg2_u8(a[5], a[6]);
    let o0 = vp9_avg3_u8(a[1], a[2], a[3]);
    let o1 = vp9_avg3_u8(a[2], a[3], a[4]);
    let o2 = vp9_avg3_u8(a[3], a[4], a[5]);
    let o3 = vp9_avg3_u8(a[4], a[5], a[6]);
    let o4 = vp9_avg3_u8(a[5], a[6], a[7]);
    vp9_put4_u8(dst, off, e0, e1, e2, e3);
    vp9_put4_u8(dst, off + stride, o0, o1, o2, o3);
    vp9_put4_u8(dst, off + 2 * stride, e1, e2, e3, e4);
    vp9_put4_u8(dst, off + 3 * stride, o1, o2, o3, o4);
}

checkfree fn vp9_pred_d63_top2_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:]) {
    let e0 = off + bs;
    let r1 = off + stride;
    let e1 = r1 + bs;
    guard bs > 4 && bs <= 32 && off >= 0 && e0 >= off && e0 <= dst.len && above.len >= bs + 3 else { return; }
    guard r1 >= 0 && e1 >= r1 && e1 <= dst.len else { return; }
    let row0 = dst[off..e0];
    guard row0.len >= bs else { return; }
    for c in bs { row0[c] = vp9_avg2_u8(above[1 + c], above[2 + c]); }
    let row1 = dst[r1..e1];
    guard row1.len >= bs else { return; }
    for c in bs { row1[c] = vp9_avg3_u8(above[1 + c], above[2 + c], above[3 + c]); }
}

checkfree fn vp9_pred_d63_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:]) {
    if bs == 4 {
        vp9_pred_d63_4_u8(dst, off, stride, above);
        return;
    }
    guard bs > 4 && bs <= 32 && stride >= bs && off >= 0 && above.len >= bs + 3 else { return; }
    let fill_v = above[bs];
    vp9_pred_d63_top2_u8(dst, off, stride, bs, above);
    let r1 = off + stride;
    var r:    i64 = 2;
    var size: i64 = bs - 2;
    while r < bs {
        let half = r >> 1;
        let ro0 = off + r * stride;
        let ro1 = ro0 + stride;
        vp9_copy_span_u8(dst, ro0, dst, off + half, size);
        vp9_copy_span_u8(dst, ro1, dst, r1 + half, size);
        vp9_fill_span_u8(dst, ro0 + size, ro0 + bs, fill_v);
        vp9_fill_span_u8(dst, ro1 + size, ro1 + bs, fill_v);
        r += 2;
        size -= 1;
    }
}

checkfree fn vp9_pred_d117_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:]) {
    let e0 = off + bs;
    let r1 = off + stride;
    let e1 = r1 + bs;
    let r2 = off + 2 * stride;
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 && e0 >= off && e0 <= dst.len else { return; }
    guard r1 >= 0 && e1 >= r1 && e1 <= dst.len && r2 >= 0 && r2 < dst.len && above.len >= bs + 1 && left.len >= bs else { return; }
    let row0 = dst[off..e0];
    guard row0.len >= bs else { return; }
    for c in bs { row0[c] = vp9_avg2_u8(above[c], above[1 + c]); }
    let row1 = dst[r1..e1];
    guard row1.len >= bs else { return; }
    row1[0] = vp9_avg3_u8(left[0], above[0], above[1]);
    for c in 1..bs { row1[c] = vp9_avg3_u8(above[c - 1], above[c], above[1 + c]); }
    dst[r2] = vp9_avg3_u8(above[0], left[0], left[1]);
    for r in 3..bs {
        let ro = off + r * stride;
        guard ro >= 0 && ro < dst.len else { return; }
        dst[ro] = vp9_avg3_u8(left[r - 3], left[r - 2], left[r - 1]);
    }
    for r in 2..bs {
        let ro = off + r * stride;
        let prev = off + (r - 2) * stride;
        vp9_copy_span_u8(dst, ro + 1, dst, prev, bs - 1);
    }
}

checkfree fn vp9_pred_d135_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:]) {
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 && above.len >= bs + 2 && left.len >= bs else { return; }
    var border: u8[63] = [0; 63];
    var li:     i64    = bs - 3;
    for i in (bs - 2) {
        guard li >= 0 && li + 2 < left.len else { return; }
        border[i] = vp9_avg3_u8(left[li], left[li + 1], left[li + 2]);
        li -= 1;
    }
    border[bs - 2] = vp9_avg3_u8(above[0], left[0], left[1]);
    border[bs - 1] = vp9_avg3_u8(left[0], above[0], above[1]);
    border[bs] = vp9_avg3_u8(above[0], above[1], above[2]);
    for i in (bs - 2) {
        border[bs + 1 + i] = vp9_avg3_u8(above[1 + i], above[2 + i], above[3 + i]);
    }
    for r in bs {
        let ro = off + r * stride;
        let re = ro + bs;
        let bo = bs - 1 - r;
        guard ro >= 0 && re >= ro && re <= dst.len && bo >= 0 && bo + bs <= 63 else { return; }
        dst[ro..re].move_from(border[bo..bo + bs]);
    }
}

checkfree fn vp9_pred_d153_rows_u8(dst: u8[:], off: i64, stride: i64, bs: i64) {
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 else { return; }
    for r in 1..bs {
        let ro = off + r * stride;
        let prev = off + (r - 1) * stride;
        vp9_copy_span_u8(dst, ro + 2, dst, prev, bs - 2);
    }
}

checkfree fn vp9_pred_d153_u8(dst: u8[:], off: i64, stride: i64, bs: i64, above: const u8[:], left: const u8[:]) {
    let e0 = off + bs;
    let p1 = off + stride + 1;
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 && e0 >= off && e0 <= dst.len else { return; }
    guard p1 >= 0 && p1 < dst.len && above.len >= bs + 1 && left.len >= bs else { return; }
    let row0 = dst[off..e0];
    guard row0.len >= bs else { return; }
    row0[0] = vp9_avg2_u8(above[0], left[0]);
    row0[1] = vp9_avg3_u8(left[0], above[0], above[1]);
    for c in 0..(bs - 2) { row0[2 + c] = vp9_avg3_u8(above[c], above[1 + c], above[2 + c]); }
    for r in 1..bs {
        let ro = off + r * stride;
        guard ro >= 0 && ro < dst.len else { return; }
        dst[ro] = vp9_avg2_u8(left[r - 1], left[r]);
    }
    dst[p1] = vp9_avg3_u8(above[0], left[0], left[1]);
    for r in 2..bs {
        let ro1 = off + r * stride + 1;
        guard ro1 >= 0 && ro1 < dst.len else { return; }
        dst[ro1] = vp9_avg3_u8(left[r - 2], left[r - 1], left[r]);
    }
    vp9_pred_d153_rows_u8(dst, off, stride, bs);
}

checkfree fn vp9_pred_d207_rows_u8(dst: u8[:], off: i64, stride: i64, bs: i64) {
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 else { return; }
    var r: i64 = bs - 2;
    while r >= 0 {
        let ro = off + r * stride;
        let next = off + (r + 1) * stride;
        vp9_copy_span_u8(dst, ro + 2, dst, next, bs - 2);
        r -= 1;
    }
}

checkfree fn vp9_pred_d207_u8(dst: u8[:], off: i64, stride: i64, bs: i64, left: const u8[:]) {
    guard bs >= 4 && bs <= 32 && stride >= bs && off >= 0 && left.len >= bs else { return; }
    let bot = off + (bs - 1) * stride;
    guard bot >= 0 && bot < dst.len else { return; }
    for r in 0..(bs - 1) {
        let ro = off + r * stride;
        guard ro >= 0 && ro < dst.len else { return; }
        dst[ro] = vp9_avg2_u8(left[r], left[r + 1]);
    }
    let lb = left[bs - 1];
    dst[bot] = lb;
    for r in 0..(bs - 2) {
        let ro1 = off + r * stride + 1;
        guard ro1 >= 0 && ro1 < dst.len else { return; }
        dst[ro1] = vp9_avg3_u8(left[r], left[r + 1], left[r + 2]);
    }
    let r_b2 = off + (bs - 2) * stride + 1;
    guard r_b2 >= 0 && r_b2 < dst.len else { return; }
    dst[r_b2] = vp9_avg3_u8(left[bs - 2], lb, lb);
    vp9_fill_span_u8(dst, bot + 1, bot + bs, lb);
    vp9_pred_d207_rows_u8(dst, off, stride, bs);
}

checkfree fn vp9_load_intra_left_clip_u8(
    dst:     const u8[:],
    off:     i64,
    stride:  i64,
    valid_h: i64,
    bs:      i64,
    left:    u8[:],
) {
    guard bs > 0 && bs <= 32 && left.len >= bs && stride >= bs && off >= 1 else { return; }
    if valid_h <= 0 {
        fill(left[0..bs], 129);
        return;
    }
    guard valid_h <= bs else { return; }
    for i in valid_h {
        let idx = off + i * stride - 1;
        guard idx >= 0 && idx < dst.len else { return; }
        left[i] = dst[idx];
    }
    let f_idx = off + (valid_h - 1) * stride - 1;
    guard f_idx >= 0 && f_idx < dst.len else { return; }
    let fill_l = dst[f_idx];
    fill(left[valid_h..bs], fill_l);
}

checkfree fn vp9_load_intra_left_u8(
    dst:       const u8[:],
    off:       i64,
    stride:    i64,
    y0:        i64,
    frame_h:   i64,
    bs:        i64,
    have_left: bool,
    left:      u8[:],
) {
    guard bs > 0 && bs <= 32 && left.len >= bs && stride >= bs && off >= 0 else { return; }
    if !have_left {
        fill(left[0..bs], 129);
        return;
    }
    guard off >= 1 else { return; }
    if y0 + bs <= frame_h {
        for i in bs {
            let idx = off + i * stride - 1;
            guard idx >= 0 && idx < dst.len else { return; }
            left[i] = dst[idx];
        }
        return;
    }
    vp9_load_intra_left_clip_u8(dst, off, stride, frame_h - y0, bs, left);
}

checkfree fn vp9_clamp_copy_len(avail_w: i64, copy_max: i64) -> i64 {
    if avail_w <= 0 { return 0; }
    if avail_w < copy_max { return avail_w; }
    return copy_max;
}

checkfree fn vp9_load_intra_above_top_u8(
    dst:       const u8[:],
    aro:       i64,
    x0:        i64,
    frame_w:   i64,
    bs:        i64,
    total:     i64,
    need_ar:   bool,
    have_left: bool,
    have_tr:   bool,
    above:     u8[:],
) {
    guard aro >= 0 && aro < dst.len && bs > 0 && above.len >= total + 1 else { return; }
    above[0] = if have_left && aro >= 1 { dst[aro - 1] } else { 129 };
    let copy_max = if need_ar && bs == 4 && have_tr { 8 } else { bs };
    let n_copy = vp9_clamp_copy_len(frame_w - x0, copy_max);
    vp9_copy_span_u8(above, 1, dst, aro, n_copy);
    let tail_v: u8 = if n_copy > 0 && n_copy < above.len { above[n_copy] } else { 127 };
    vp9_fill_span_u8(above, 1 + n_copy, 1 + total, tail_v);
}

checkfree fn vp9_load_intra_above_u8(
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
    guard bs > 0 && bs <= 32 && above.len >= 2 * bs + 1 else { return; }
    let total = if need_ar { 2 * bs } else { bs };
    if !have_top {
        fill(above[0..total + 1], 127);
        return;
    }
    vp9_load_intra_above_top_u8(dst, off - stride, x0, frame_w, bs, total, need_ar, have_left, have_tr, above);
}

checkfree fn vp9_load_intra_borders_u8(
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
    guard mode >= 0 && mode < 10 else { return; }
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

checkfree inline fn vp9_sample_clamped(src: const u16[:], stride: i64, ref_w: i64, ref_h: i64, px: i64, py: i64) -> i32 {
    let cx = if px < 0 { 0 } else if px >= ref_w { ref_w - 1 } else { px };
    let cy = if py < 0 { 0 } else if py >= ref_h { ref_h - 1 } else { py };
    let idx = cy * stride + cx;
    guard idx >= 0 && idx < src.len else { return 0; }
    let v: i32 = src[idx];
    return v;
}

checkfree inline fn vp9_put_pred_px(dst: u16[:], off: i64, val: u16, avg: bool) {
    guard off >= 0 && off < dst.len else { return; }
    dst[off] = if avg { vp9_avg2_u16(dst[off], val) } else { val };
}

checkfree fn vp9_convolve_copy_avg(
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

checkfree fn vp9_convolve_horiz_only(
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
    let fbase: i64 = (flt & 3) * 128;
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

checkfree fn vp9_convolve_vert_only(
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
    let fbase: i64 = (flt & 3) * 128;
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

checkfree fn vp9_convolve_2d_horiz(
    ref_plane:  const u16[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    tmp:        u16[:],
    px0:        i64,
    py0:        i64,
    fbase:      i64,
    x0_q4:      i32,
    xs:         i32,
    w:          i64,
    inter_h:    i64,
    bd:         i32,
) {
    guard inter_h >= 0 && inter_h <= 135 && w > 0 && w <= 64 && tmp.len >= 8640 && fbase >= 0 && fbase <= 384 else { return; }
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
}

checkfree fn vp9_convolve_2d(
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
    let fbase:   i64 = (flt & 3) * 128;
    guard inter_h >= 0 && inter_h <= 135 && w > 0 && w <= 64 else { return; }

    vp9_convolve_2d_horiz(ref_plane, ref_stride, ref_w, ref_h, tmp, px0, py0, fbase, x0_q4, xs, w, inter_h, bd);
    for x in w {
        var y_q4 = y0_q4;
        for y in h {
            let ty0: i64 = y_q4 >> 4;
            let fo = fbase + (y_q4 & 15) * 8;
            guard ty0 >= 0 && ty0 + 7 < 135 else { return; }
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

checkfree inline fn vp9_put_pred_px_u8(dst: u8[:], off: i64, val: u8, avg: bool) {
    guard off >= 0 && off < dst.len else { return; }
    dst[off] = if avg { vp9_avg2_u8(dst[off], val) } else { val };
}

checkfree fn vp9_convolve_copy_avg_u8(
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

checkfree fn vp9_convolve_horiz_only_u8(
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
    let fbase: i64 = (flt & 3) * 128;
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

checkfree fn vp9_convolve_vert_only_u8(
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
    let fbase: i64 = (flt & 3) * 128;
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

checkfree fn vp9_convolve_2d_horiz_u8(
    ref_plane:  const u8[:],
    ref_stride: i64,
    ref_w:      i64,
    ref_h:      i64,
    tmp:        u8[:],
    px0:        i64,
    py0:        i64,
    fbase:      i64,
    x0_q4:      i32,
    xs:         i32,
    w:          i64,
    inter_h:    i64,
) {
    guard inter_h >= 0 && inter_h <= 135 && w > 0 && w <= 64 && tmp.len >= 8640 && fbase >= 0 && fbase <= 384 else { return; }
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
}

checkfree fn vp9_convolve_2d_u8(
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
    let fbase:   i64 = (flt & 3) * 128;
    guard inter_h >= 0 && inter_h <= 135 && w > 0 && w <= 64 else { return; }

    vp9_convolve_2d_horiz_u8(ref_plane, ref_stride, ref_w, ref_h, tmp, px0, py0, fbase, x0_q4, xs, w, inter_h);
    for x in w {
        var y_q4 = y0_q4;
        for y in h {
            let ty0: i64 = y_q4 >> 4;
            let fo = fbase + (y_q4 & 15) * 8;
            guard ty0 >= 0 && ty0 + 7 < 135 else { return; }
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
