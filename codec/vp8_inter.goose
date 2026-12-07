// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

struct Vp8PlaneView {
    origin: i64,
    stride: i64,
    w:      i64,
    h:      i64,
}

fn vp8_mv_full(v: i32) -> i32 {
    if v >= 0 {
        return v >> 3;
    }
    return -((7 - v) >> 3);
}

fn vp8_calc_chroma_mv_16x16(mv_x: i32, mv_y: i32, full_pixel: bool) -> i32, i32 {
    var cx: i32 = if mv_x >= 0 { (mv_x + 1) / 2 } else { -((-mv_x + 1) / 2) };
    var cy: i32 = if mv_y >= 0 { (mv_y + 1) / 2 } else { -((-mv_y + 1) / 2) };
    if full_pixel {
        cx = vp8_mv_full(cx) * 8;
        cy = vp8_mv_full(cy) * 8;
    }
    return cx, cy;
}

fn vp8_calc_chroma_splitmv(
    mvs_x:      const i32[:],
    mvs_y:      const i32[:],
    b:          i64,
    full_pixel: bool,
) -> i32, i32 {
    guard b >= 0 && b + 5 < mvs_x.len && b + 5 < mvs_y.len else {
        return 0, 0;
    }
    let tx: i32 = mvs_x[b] + mvs_x[b + 1] + mvs_x[b + 4] + mvs_x[b + 5];
    let ty: i32 = mvs_y[b] + mvs_y[b + 1] + mvs_y[b + 4] + mvs_y[b + 5];
    var cx: i32 = if tx >= 0 { (tx + 4) / 8 } else { -((-tx + 4) / 8) };
    var cy: i32 = if ty >= 0 { (ty + 4) / 8 } else { -((-ty + 4) / 8) };
    if full_pixel {
        cx = vp8_mv_full(cx) * 8;
        cy = vp8_mv_full(cy) * 8;
    }
    return cx, cy;
}

fn vp8_copy_4x4_block(
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
) {
    guard dst_stride > 0 && src_stride > 0 else { return; }
    guard dst_off >= 0 && src_off >= 0 else { return; }
    guard dst_off + 3 * dst_stride + 3 < dst.len else { return; }
    guard src_off + 3 * src_stride + 3 < src.len else { return; }
    for r in 4 {
        let doff = dst_off + r * dst_stride;
        let soff = src_off + r * src_stride;
        for c in 4 {
            dst[doff + c] = src[soff + c];
        }
    }
}

fn vp8_sixtap_horiz_rows(
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    rows:       i64,
    f_base:     i64,
    filters:    const i32[:],
) {
    guard rows > 0 && dst_stride >= 4 && src_stride > 0 else { return; }
    guard f_base >= 0 && f_base + 5 < filters.len else { return; }
    guard dst_off >= 0 && dst_off + (rows - 1) * dst_stride + 3 < dst.len else { return; }
    guard src_off - 2 >= 0 && src_off + (rows - 1) * src_stride + 6 < src.len else { return; }
    let f0: i32 = filters[f_base];
    let f1: i32 = filters[f_base + 1];
    let f2: i32 = filters[f_base + 2];
    let f3: i32 = filters[f_base + 3];
    let f4: i32 = filters[f_base + 4];
    let f5: i32 = filters[f_base + 5];
    for r in rows {
        let doff = dst_off + r * dst_stride;
        let soff = src_off + r * src_stride;
        for c in 4 {
            let p = soff + c;
            let sum = (src[p - 2] * f0) + (src[p - 1] * f1) + (src[p] * f2) +
                (src[p + 1] * f3) + (src[p + 2] * f4) + (src[p + 3] * f5) + 64;
            dst[doff + c] = vp8_clip_u8(sum >> 7);
        }
    }
}

fn vp8_sixtap_vert_4x4(
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    f_base:     i64,
    filters:    const i32[:],
) {
    guard dst_stride >= 4 && src_stride >= 4 else { return; }
    guard f_base >= 0 && f_base + 5 < filters.len else { return; }
    guard dst_off >= 0 && dst_off + 3 * dst_stride + 3 < dst.len else { return; }
    guard src_off - 2 * src_stride >= 0 && src_off + 6 * src_stride + 3 < src.len else { return; }
    let f0: i32 = filters[f_base];
    let f1: i32 = filters[f_base + 1];
    let f2: i32 = filters[f_base + 2];
    let f3: i32 = filters[f_base + 3];
    let f4: i32 = filters[f_base + 4];
    let f5: i32 = filters[f_base + 5];
    let s2 = 2 * src_stride;
    let s3 = 3 * src_stride;
    for r in 4 {
        let doff = dst_off + r * dst_stride;
        let soff = src_off + r * src_stride;
        for c in 4 {
            let p = soff + c;
            let sum = (src[p - s2] * f0) + (src[p - src_stride] * f1) + (src[p] * f2) +
                (src[p + src_stride] * f3) + (src[p + s2] * f4) + (src[p + s3] * f5) + 64;
            dst[doff + c] = vp8_clip_u8(sum >> 7);
        }
    }
}

// RFC 6386 Section 18 (predict.c) six-tap / bilinear 4x4 subpixel filter.
fn vp8_filter_block_4x4(
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    mx:         i32,
    my:         i32,
    filters:    const i32[:],
) {
    if mx == 0 && my == 0 {
        vp8_copy_4x4_block(dst, dst_off, dst_stride, src, src_off, src_stride);
        return;
    }
    let fx: i64 = (mx & 7) * 6;
    let fy: i64 = (my & 7) * 6;
    if my == 0 {
        vp8_sixtap_horiz_rows(dst, dst_off, dst_stride, src, src_off, src_stride, 4, fx, filters);
        return;
    }
    if mx == 0 {
        vp8_sixtap_vert_4x4(dst, dst_off, dst_stride, src, src_off, src_stride, fy, filters);
        return;
    }
    var tmp: u8[36] = [0; 36];
    guard src_off - 2 * src_stride - 2 >= 0 else { return; }
    vp8_sixtap_horiz_rows(
        tmp[..], 0, 4, src, src_off - 2 * src_stride, src_stride, 9, fx, filters,
    );
    vp8_sixtap_vert_4x4(dst, dst_off, dst_stride, tmp[..], 8, 4, fy, filters);
}

fn vp8_clamp_coord(v: i64, hi: i64) -> i64 {
    if v < 0 { return 0; }
    if v > hi { return hi; }
    return v;
}

// Replicate frame edge pixels into a 9x9 scratch patch for out-of-frame motion vectors.
fn vp8_build_mc_border_9x9(
    emul:      u8[:],
    ref_plane: const u8[:],
    view:      const Vp8PlaneView&,
    rx:        i64,
    ry:        i64,
) {
    guard emul.len >= 81 && view.w > 0 && view.h > 0 && view.stride > 0 else { return; }
    let max_y = view.h - 1;
    let max_x = view.w - 1;
    guard view.origin >= 0 && view.origin + max_y * view.stride + max_x < ref_plane.len else {
        return;
    }
    for r in 9 {
        let cy = vp8_clamp_coord(ry - 2 + r, max_y);
        let row_off = view.origin + cy * view.stride;
        let erow = r * 9;
        for c in 9 {
            let cx = vp8_clamp_coord(rx - 2 + c, max_x);
            emul[erow + c] = ref_plane[row_off + cx];
        }
    }
}

// Inter-predict a 4x4 block at (bx, by) in destination using motion vector (mv_x, mv_y) in 1/8-pel units.
fn vp8_inter_pred_4x4(
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    ref_plane:  const u8[:],
    view:       const Vp8PlaneView&,
    bx:         i64,
    by:         i64,
    mv_x:       i32,
    mv_y:       i32,
    filters:    const i32[:],
) {
    let full_x = vp8_mv_full(mv_x);
    let full_y = vp8_mv_full(mv_y);
    let mx = mv_x - full_x * 8;
    let my = mv_y - full_y * 8;
    let rx: i64 = bx + full_x;
    let ry: i64 = by + full_y;
    if rx < 2 || rx + 6 >= view.w || ry < 2 || ry + 6 >= view.h {
        var emul: u8[81] = [0; 81];
        vp8_build_mc_border_9x9(emul[..], ref_plane, view, rx, ry);
        vp8_filter_block_4x4(dst, dst_off, dst_stride, emul[..], 20, 9, mx, my, filters);
        return;
    }
    let ref_off = view.origin + ry * view.stride + rx;
    vp8_filter_block_4x4(
        dst, dst_off, dst_stride, ref_plane, ref_off, view.stride, mx, my, filters,
    );
}
