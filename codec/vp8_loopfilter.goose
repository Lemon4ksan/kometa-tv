// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

extern fn ktv_vp8_lf_mb_normal(
    plane_y:   u8[:],
    y_off:     i64,
    y_stride:  i64,
    plane_u:   u8[:],
    plane_v:   u8[:],
    uv_off:    i64,
    uv_stride: i64,
    col:       i64,
    row:       i64,
    subblocks: i32,
    edge_lim:  i32,
    int_lim:   i32,
    hev:       i32,
) = "ktv_vp8_lf_mb_normal";

extern fn ktv_vp8_lf_mb_simple(
    plane_y:   u8[:],
    y_off:     i64,
    y_stride:  i64,
    col:       i64,
    row:       i64,
    subblocks: i32,
    edge_lim:  i32,
    int_lim:   i32,
) = "ktv_vp8_lf_mb_simple";

extern fn ktv_vp8_lf_row_normal(
    plane_y:   u8[:],
    y_origin:  i64,
    y_stride:  i64,
    plane_u:   u8[:],
    plane_v:   u8[:],
    uv_origin: i64,
    uv_stride: i64,
    row:       i64,
    mb_cols:   i64,
    mb_params: const i32[:],
) = "ktv_vp8_lf_row_normal";

struct Vp8LfHdr {
    use_simple:    bool,
    level:         i32,
    sharpness:     i32,
    delta_enabled: bool,
    ref_delta:     i32[4],
    mode_delta:    i32[4],
    seg_enabled:   bool,
    seg_abs:       bool,
    seg_lf_level:  i32[4],
    is_keyframe:   bool,
}

struct Vp8LfMbInfo {
    segment_id:  i32,
    ref_frame:   i32,
    y_mode:      i32,
    has_nonzero: bool,
}

fn vp8_sar(v: i32, bits: i32) -> i32 {
    if v >= 0 { return v >> bits; }
    let one:  i32 = 1;
    let mask: i32 = (one << bits) - one;
    return -((-v + mask) >> bits);
}

fn vp8_lf_simple_thresh(p1: i32, p0: i32, q0: i32, q1: i32, limit: i32) -> bool {
    return iabs(p0 - q0) * 2 + (iabs(p1 - q1) >> 1) <= limit;
}

fn vp8_lf_normal_thresh(
    buf:     const u8[:],
    off:     i64,
    step:    i64,
    edge_lm: i32,
    int_lm:  i32,
) -> bool {
    guard step > 0 && off - 4 * step >= 0 && off + 3 * step < buf.len else { return false; }
    let p3: i32 = buf[off - 4 * step];
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    let q3: i32 = buf[off + 3 * step];
    if !vp8_lf_simple_thresh(p1, p0, q0, q1, 2 * edge_lm + int_lm) { return false; }
    return iabs(p3 - p2) <= int_lm && iabs(p2 - p1) <= int_lm &&
        iabs(p1 - p0) <= int_lm && iabs(q3 - q2) <= int_lm &&
        iabs(q2 - q1) <= int_lm && iabs(q1 - q0) <= int_lm;
}

fn vp8_lf_hev(buf: const u8[:], off: i64, step: i64, hev_thresh: i32) -> bool {
    guard step > 0 && off - 2 * step >= 0 && off + step < buf.len else { return false; }
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    return iabs(p1 - p0) > hev_thresh || iabs(q1 - q0) > hev_thresh;
}

fn vp8_lf_filter_common(buf: u8[:], off: i64, step: i64, use_outer_taps: bool) {
    guard step > 0 && off - 2 * step >= 0 && off + step < buf.len else { return; }
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    var a = 3 * (q0 - p0);
    if use_outer_taps {
        a += iclip(p1 - q1, -128, 127);
    }
    a = iclip(a, -128, 127);
    let f1 = vp8_sar(if a + 4 > 127 { 127 } else { a + 4 }, 3);
    let f2 = vp8_sar(if a + 3 > 127 { 127 } else { a + 3 }, 3);
    buf[off - step] = clamp_u8(p0 + f2);
    buf[off] = clamp_u8(q0 - f1);
    if !use_outer_taps {
        let d = vp8_sar(f1 + 1, 1);
        buf[off - 2 * step] = clamp_u8(p1 + d);
        buf[off + step] = clamp_u8(q1 - d);
    }
}

fn vp8_lf_filter_mb_taps(buf: u8[:], off: i64, step: i64) {
    guard step > 0 && off - 3 * step >= 0 && off + 2 * step < buf.len else { return; }
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    let w = iclip(iclip(p1 - q1, -128, 127) + 3 * (q0 - p0), -128, 127);
    let a0 = vp8_sar(27 * w + 63, 7);
    let a1 = vp8_sar(18 * w + 63, 7);
    let a2 = vp8_sar(9 * w + 63, 7);
    buf[off - step] = clamp_u8(p0 + a0);
    buf[off] = clamp_u8(q0 - a0);
    buf[off - 2 * step] = clamp_u8(p1 + a1);
    buf[off + step] = clamp_u8(q1 - a1);
    buf[off - 3 * step] = clamp_u8(p2 + a2);
    buf[off + 2 * step] = clamp_u8(q2 - a2);
}

fn vp8_lf_edge(
    buf:        u8[:],
    off:        i64,
    step:       i64,
    advance:    i64,
    count:      i64,
    edge_lim:   i32,
    int_lim:    i32,
    hev_thresh: i32,
    is_mb_edge: bool,
) {
    guard count > 0 && step > 0 && advance > 0 else { return; }
    guard off - 4 * step >= 0 && off + (count - 1) * advance + 3 * step < buf.len else { return; }
    var pos = off;
    for _i in count {
        if vp8_lf_normal_thresh(buf, pos, step, edge_lim, int_lim) {
            let hev = vp8_lf_hev(buf, pos, step, hev_thresh);
            if !is_mb_edge || hev {
                vp8_lf_filter_common(buf, pos, step, hev);
            } else {
                vp8_lf_filter_mb_taps(buf, pos, step);
            }
        }
        pos += advance;
    }
}

fn vp8_lf_simple_edge(buf: u8[:], off: i64, step: i64, advance: i64, filter_lim: i32) {
    guard step > 0 && advance > 0 else { return; }
    guard off - 2 * step >= 0 && off + 15 * advance + step < buf.len else { return; }
    var pos = off;
    for _i in 16 {
        let p1: i32 = buf[pos - 2 * step];
        let p0: i32 = buf[pos - step];
        let q0: i32 = buf[pos];
        let q1: i32 = buf[pos + step];
        if vp8_lf_simple_thresh(p1, p0, q0, q1, filter_lim) {
            vp8_lf_filter_common(buf, pos, step, true);
        }
        pos += advance;
    }
}

checkfree inline fn vp8_lf_apply_deltas(hdr: const Vp8LfHdr&, mb: const Vp8LfMbInfo&, base_lv: i32) -> i32 {
    if !hdr.delta_enabled { return base_lv; }
    var lv = base_lv;
    let rf: i64 = mb.ref_frame;
    if rf >= 0 && rf < 4 {
        lv += hdr.ref_delta[rf];
    }
    if mb.ref_frame == VP8_REF_CURRENT {
        if mb.y_mode == VP8_B_PRED { lv += hdr.mode_delta[0]; }
        return iclip(lv, 0, 63);
    }
    if mb.y_mode == VP8_ZEROMV {
        lv += hdr.mode_delta[1];
    } else if mb.y_mode == VP8_SPLITMV {
        lv += hdr.mode_delta[3];
    } else {
        lv += hdr.mode_delta[2];
    }
    return iclip(lv, 0, 63);
}

checkfree inline fn vp8_lf_interior_limit(lv: i32, sharpness: i32) -> i32 {
    var int_lim = lv;
    if sharpness > 0 {
        int_lim >>= if sharpness > 4 { 2 } else { 1 };
        if int_lim > 9 - sharpness {
            int_lim = 9 - sharpness;
        }
    }
    return if int_lim < 1 { 1 } else { int_lim };
}

checkfree inline fn vp8_lf_hev_threshold(lv: i32, is_keyframe: bool) -> i32 {
    var hev: i32 = if lv >= 15 { 1 } else { 0 };
    if lv >= 40 { hev += 1; }
    if lv >= 20 && !is_keyframe { hev += 1; }
    return hev;
}

// Compute RFC 6386 Section 15 per-macroblock edge_limit, interior_limit, hev_threshold.
checkfree inline fn vp8_lf_calc_params(hdr: const Vp8LfHdr&, mb: const Vp8LfMbInfo&) -> i32, i32, i32 {
    var lv = hdr.level;
    let sid: i64 = mb.segment_id;
    if hdr.seg_enabled && sid >= 0 && sid < 4 {
        lv = if hdr.seg_abs { hdr.seg_lf_level[sid] } else { lv + hdr.seg_lf_level[sid] };
    }
    lv = vp8_lf_apply_deltas(hdr, mb, iclip(lv, 0, 63));
    return lv, vp8_lf_interior_limit(lv, hdr.sharpness), vp8_lf_hev_threshold(lv, hdr.is_keyframe);
}

fn vp8_lf_filter_mb_normal(
    plane_y:   u8[:],
    y_off:     i64,
    y_stride:  i64,
    plane_u:   u8[:],
    plane_v:   u8[:],
    uv_off:    i64,
    uv_stride: i64,
    col:       i64,
    row:       i64,
    mb:        const Vp8LfMbInfo&,
    edge_lim:  i32,
    int_lim:   i32,
    hev:       i32,
) {
    let subblocks = mb.has_nonzero || mb.y_mode == VP8_SPLITMV || mb.y_mode == VP8_B_PRED;
    if simd_enabled() {
        ktv_vp8_lf_mb_normal(
            plane_y, y_off, y_stride, plane_u, plane_v, uv_off, uv_stride, col, row,
            if subblocks { 1 } else { 0 }, edge_lim, int_lim, hev,
        );
        return;
    }
    if col > 0 {
        vp8_lf_edge(plane_y, y_off, 1, y_stride, 16, edge_lim + 2, int_lim, hev, true);
        vp8_lf_edge(plane_u, uv_off, 1, uv_stride, 8, edge_lim + 2, int_lim, hev, true);
        vp8_lf_edge(plane_v, uv_off, 1, uv_stride, 8, edge_lim + 2, int_lim, hev, true);
    }
    if subblocks {
        vp8_lf_edge(plane_y, y_off + 4, 1, y_stride, 16, edge_lim, int_lim, hev, false);
        vp8_lf_edge(plane_y, y_off + 8, 1, y_stride, 16, edge_lim, int_lim, hev, false);
        vp8_lf_edge(plane_y, y_off + 12, 1, y_stride, 16, edge_lim, int_lim, hev, false);
        vp8_lf_edge(plane_u, uv_off + 4, 1, uv_stride, 8, edge_lim, int_lim, hev, false);
        vp8_lf_edge(plane_v, uv_off + 4, 1, uv_stride, 8, edge_lim, int_lim, hev, false);
    }
    if row > 0 {
        vp8_lf_edge(plane_y, y_off, y_stride, 1, 16, edge_lim + 2, int_lim, hev, true);
        vp8_lf_edge(plane_u, uv_off, uv_stride, 1, 8, edge_lim + 2, int_lim, hev, true);
        vp8_lf_edge(plane_v, uv_off, uv_stride, 1, 8, edge_lim + 2, int_lim, hev, true);
    }
    if subblocks {
        vp8_lf_edge(plane_y, y_off + 4 * y_stride, y_stride, 1, 16, edge_lim, int_lim, hev, false);
        vp8_lf_edge(plane_y, y_off + 8 * y_stride, y_stride, 1, 16, edge_lim, int_lim, hev, false);
        vp8_lf_edge(plane_y, y_off + 12 * y_stride, y_stride, 1, 16, edge_lim, int_lim, hev, false);
        vp8_lf_edge(plane_u, uv_off + 4 * uv_stride, uv_stride, 1, 8, edge_lim, int_lim, hev, false);
        vp8_lf_edge(plane_v, uv_off + 4 * uv_stride, uv_stride, 1, 8, edge_lim, int_lim, hev, false);
    }
}

fn vp8_lf_filter_mb_simple(
    plane_y:  u8[:],
    y_off:    i64,
    y_stride: i64,
    col:      i64,
    row:      i64,
    mb:       const Vp8LfMbInfo&,
    edge_lim: i32,
    int_lim:  i32,
) {
    let subblocks = mb.has_nonzero || mb.y_mode == VP8_SPLITMV || mb.y_mode == VP8_B_PRED;
    if simd_enabled() {
        ktv_vp8_lf_mb_simple(
            plane_y, y_off, y_stride, col, row, if subblocks { 1 } else { 0 }, edge_lim, int_lim,
        );
        return;
    }
    let mb_lim = (edge_lim + 2) * 2 + int_lim;
    let b_lim = edge_lim * 2 + int_lim;
    if col > 0 {
        vp8_lf_simple_edge(plane_y, y_off, 1, y_stride, mb_lim);
    }
    if subblocks {
        vp8_lf_simple_edge(plane_y, y_off + 4, 1, y_stride, b_lim);
        vp8_lf_simple_edge(plane_y, y_off + 8, 1, y_stride, b_lim);
        vp8_lf_simple_edge(plane_y, y_off + 12, 1, y_stride, b_lim);
    }
    if row > 0 {
        vp8_lf_simple_edge(plane_y, y_off, y_stride, 1, mb_lim);
    }
    if subblocks {
        vp8_lf_simple_edge(plane_y, y_off + 4 * y_stride, y_stride, 1, b_lim);
        vp8_lf_simple_edge(plane_y, y_off + 8 * y_stride, y_stride, 1, b_lim);
        vp8_lf_simple_edge(plane_y, y_off + 12 * y_stride, y_stride, 1, b_lim);
    }
}

checkfree inline fn vp8_lf_write_param(dst: i32[:], mb: const Vp8LfMbInfo&, edge_lim: i32, int_lim: i32, hev: i32) {
    guard dst.len >= 4 else { return; }
    let ym = mb.y_mode;
    let sub: i32 = if mb.has_nonzero || ym == VP8_SPLITMV || ym == VP8_B_PRED { 1 } else { 0 };
    dst[0] = edge_lim;
    dst[1] = int_lim;
    dst[2] = hev;
    dst[3] = sub;
}

inline fn vp8_lf_pack_uniform_row(hdr: const Vp8LfHdr&, rmbs: const Vp8LfMbInfo[:], mb_cols: i64, params: i32[:]) {
    guard mb_cols >= 0 && mb_cols <= 1048576 && mb_cols <= rmbs.len && mb_cols * 4 <= params.len else { return; }
    let edge_lim = iclip(hdr.level, 0, 63);
    let int_lim = vp8_lf_interior_limit(edge_lim, hdr.sharpness);
    let hev = vp8_lf_hev_threshold(edge_lim, hdr.is_keyframe);
    for col in mb_cols {
        let p = col * 4;
        vp8_lf_write_param(params[p..p + 4], rmbs[col], edge_lim, int_lim, hev);
    }
}

inline fn vp8_lf_pack_per_mb_row(hdr: const Vp8LfHdr&, rmbs: const Vp8LfMbInfo[:], mb_cols: i64, params: i32[:]) {
    guard mb_cols >= 0 && mb_cols <= 1048576 && mb_cols <= rmbs.len && mb_cols * 4 <= params.len else { return; }
    for col in mb_cols {
        let mb = rmbs[col];
        let edge_lim, int_lim, hev = vp8_lf_calc_params(hdr, mb);
        let p = col * 4;
        vp8_lf_write_param(params[p..p + 4], mb, edge_lim, int_lim, hev);
    }
}

inline fn vp8_lf_pack_row_params(
    hdr:      const Vp8LfHdr&,
    mbs:      const Vp8LfMbInfo[:],
    row_base: i64,
    mb_cols:  i64,
    params:   i32[:],
) {
    let end = row_base + mb_cols;
    guard mb_cols >= 0 && mb_cols <= 1048576 && row_base >= 0 && end >= row_base && end <= mbs.len && mb_cols * 4 <= params.len else {
        return;
    }
    let rmbs = mbs[row_base..end];
    if !hdr.seg_enabled && !hdr.delta_enabled {
        vp8_lf_pack_uniform_row(hdr, rmbs, mb_cols, params);
        return;
    }
    vp8_lf_pack_per_mb_row(hdr, rmbs, mb_cols, params);
}

// Run RFC 6386 Section 15 deblocking loop filter over macroblock row `row` using caller `params`.
fn vp8_loopfilter_row_scratch(
    hdr:       const Vp8LfHdr&,
    mbs:       const Vp8LfMbInfo[:],
    plane_y:   u8[:],
    y_origin:  i64,
    y_stride:  i64,
    plane_u:   u8[:],
    plane_v:   u8[:],
    uv_origin: i64,
    uv_stride: i64,
    row:       i64,
    mb_cols:   i64,
    params:    i32[:],
) {
    guard mb_cols > 0 && row >= 0 && row * mb_cols + mb_cols <= mbs.len else { return; }
    let row_base = row * mb_cols;
    if !hdr.use_simple && simd_enabled() && params.len >= mb_cols * 4 {
        vp8_lf_pack_row_params(hdr, mbs, row_base, mb_cols, params);
        ktv_vp8_lf_row_normal(
            plane_y, y_origin, y_stride, plane_u, plane_v, uv_origin, uv_stride, row, mb_cols,
            params,
        );
        return;
    }
    var y_off = y_origin + row * 16 * y_stride;
    var uv_off = uv_origin + row * 8 * uv_stride;
    for col in mb_cols {
        let mb = mbs[row_base + col];
        let edge_lim, int_lim, hev = vp8_lf_calc_params(hdr, mb);
        if edge_lim > 0 {
            if hdr.use_simple {
                vp8_lf_filter_mb_simple(plane_y, y_off, y_stride, col, row, mb, edge_lim, int_lim);
            } else {
                vp8_lf_filter_mb_normal(
                    plane_y, y_off, y_stride, plane_u, plane_v, uv_off, uv_stride, col, row, mb,
                    edge_lim, int_lim, hev,
                );
            }
        }
        y_off += 16;
        uv_off += 8;
    }
}

// Run RFC 6386 Section 15 deblocking loop filter over macroblock row `row`.
fn vp8_loopfilter_row(
    hdr:       const Vp8LfHdr&,
    mbs:       const Vp8LfMbInfo[:],
    plane_y:   u8[:],
    y_origin:  i64,
    y_stride:  i64,
    plane_u:   u8[:],
    plane_v:   u8[:],
    uv_origin: i64,
    uv_stride: i64,
    row:       i64,
    mb_cols:   i64,
) {
    var params: i32[2048] = [0; 2048];
    vp8_loopfilter_row_scratch(
        hdr, mbs, plane_y, y_origin, y_stride, plane_u, plane_v, uv_origin, uv_stride,
        row, mb_cols, params[..],
    );
}
