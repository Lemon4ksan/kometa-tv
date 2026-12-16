// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 intra edge preparation, directional/smooth/Paeth/filter prediction, CFL, and palette.
namespace kometa_video;

extern fn ktv_av1_intra_pred_u8(
    dst:     u8[:],
    dst_off: i64,
    stride:  i64,
    edge:    const u8[:],
    w:       i64,
    h:       i64,
    mode:    i32,
    dc_val:  i32,
    sm_w:    const u8[:],
) = "ktv_av1_intra_pred_u8";

extern fn ktv_av1_intra_pred_u16(
    dst:     u16[:],
    dst_off: i64,
    stride:  i64,
    edge:    const u16[:],
    w:       i64,
    h:       i64,
    mode:    i32,
    dc_val:  i32,
    sm_w:    const u8[:],
    max_px:  i32,
) = "ktv_av1_intra_pred_u16";

extern fn ktv_av1_cfl_pred_u8(
    dst:     u8[:],
    dst_off: i64,
    stride:  i64,
    ac:      const i16[:],
    w:       i64,
    h:       i64,
    dc:      i32,
    alpha:   i32,
) = "ktv_av1_cfl_pred_u8";

extern fn ktv_av1_cfl_pred_u16(
    dst:     u16[:],
    dst_off: i64,
    stride:  i64,
    ac:      const i16[:],
    w:       i64,
    h:       i64,
    dc:      i32,
    alpha:   i32,
    max_px:  i32,
) = "ktv_av1_cfl_pred_u16";

const AV1_IMPL_DC:       i32 = 0;
const AV1_IMPL_VERT:     i32 = 1;
const AV1_IMPL_HOR:      i32 = 2;
const AV1_IMPL_Z1:       i32 = 3;
const AV1_IMPL_Z2:       i32 = 4;
const AV1_IMPL_Z3:       i32 = 5;
const AV1_IMPL_SMOOTH:   i32 = 6;
const AV1_IMPL_SMOOTH_V: i32 = 7;
const AV1_IMPL_SMOOTH_H: i32 = 8;
const AV1_IMPL_PAETH:    i32 = 9;
const AV1_IMPL_FILTER:   i32 = 10;
const AV1_IMPL_TOP_DC:   i32 = 11;
const AV1_IMPL_LEFT_DC:  i32 = 12;
const AV1_IMPL_DC_128:   i32 = 13;

const AV1_EDGE_TL: i64 = 128;

// Mode edge masks: bit0=left, bit1=top, bit2=tl, bit3=tr, bit4=bl.
const AV1_IMPL_EDGE_MASK: u8[14] = [3, 2, 1, 14, 7, 21, 3, 3, 3, 7, 7, 2, 1, 0];
const AV1_BASE_ANGLES:    u8[8]  = [90, 180, 45, 135, 113, 157, 203, 67];
const AV1_DC_MODE_MAP:    u8[4]  = [13, 11, 12, 0];
const AV1_PAETH_MODE_MAP: u8[4]  = [13, 1, 2, 9];
const AV1_EDGE_FLT_K:     u8[15] = [0, 4, 8, 4, 0, 0, 5, 6, 5, 0, 2, 4, 4, 4, 2];
const AV1_EDGE_UP_K:      i8[4]  = [-1, 9, 9, -1];

fn av1_smooth_z2(mode: i32, tw4: i64, th4: i64, filter_edge: bool) -> bool {
    return mode == AV1_IMPL_Z2 && tw4 + th4 >= 6 && filter_edge;
}

fn av1_dc_scale_rect(s: i32, w: i64, h: i64, bd: i32) -> i32 {
    if w == h { return s; }
    let is_1x4: bool = w > h * 2 || h > w * 2;
    if bd > 8 {
        let mult: i32 = if is_1x4 { 0x6667 } else { 0xAAAB };
        return (s * mult) >> 17;
    }
    let mult: i32 = if is_1x4 { 0x3334 } else { 0x5556 };
    return (s * mult) >> 16;
}

fn av1_paeth_px(left: i32, top: i32, tl: i32) -> i32 {
    let base = left + top - tl;
    let ld = av1_iabs(left - base);
    let td = av1_iabs(top - base);
    let tld = av1_iabs(tl - base);
    if ld <= td && ld <= tld { return left; }
    if td <= tld { return top; }
    return tl;
}

fn av1_smooth_px(top: i32, bot: i32, left: i32, right: i32, wy: i32, wx: i32) -> i32 {
    return (wy * top + (256 - wy) * bot + wx * left + (256 - wx) * right + 256) >> 9;
}

fn av1_smooth_1d_px(a: i32, b: i32, w: i32) -> i32 {
    return (w * a + (256 - w) * b + 128) >> 8;
}

fn av1_edge_prep_kind(wh: i32, ang_off: i32, is_sm: bool, flt_en: bool) -> i32 {
    if av1_edge_upsample_en(wh, ang_off, is_sm, flt_en) { return -1; }
    return if flt_en { av1_edge_filter_strength(wh, ang_off, is_sm) } else { 0 };
}

fn av1_filter_edge_bounds(lim0: i64, lim1: i64, sz: i64) -> i64, i64 {
    let l0: i64 = if lim0 < 0 { 0 } else if sz < lim0 { sz } else { lim0 };
    let l1: i64 = if lim1 < l0 { l0 } else if sz < lim1 { sz } else { lim1 };
    return l0, l1;
}

fn av1_interp_64(p0: i32, p1: i32, frac: i32) -> i32 {
    return (p0 * (64 - frac) + p1 * frac + 32) >> 6;
}

fn av1_z2_step_params(ang: i32, up_a: bool, up_l: bool) -> i32, i64, i64, i32, i32, i32 {
    let sh_l:      i32 = if up_l { 7 } else { 6 };
    let binc_x:    i64 = if up_a { 2 } else { 1 };
    let left_base: i64 = 64 - (if up_l { 2 } else { 1 });
    var dy: i32 = AV1_DR_INTRA_DERIVATIVE[(ang - 90) >> 1];
    var dx: i32 = AV1_DR_INTRA_DERIVATIVE[(180 - ang) >> 1];
    if up_a { dx = dx << 1; }
    if up_l { dy = dy << 1; }
    let xpos: i32 = ((if up_a { 2 } else { 1 }) << 6) - dx;
    return sh_l, binc_x, left_base, dx, dy, xpos;
}

fn av1_filter_intra_tap(k: i64, p0: i32, p1: i32, p2: i32, p3: i32, p4: i32, p5: i32, p6: i32) -> i32 {
    let acc = AV1_FILTER_INTRA_TAPS[k] * p0 +
              AV1_FILTER_INTRA_TAPS[k + 8] * p1 +
              AV1_FILTER_INTRA_TAPS[k + 16] * p2 +
              AV1_FILTER_INTRA_TAPS[k + 24] * p3 +
              AV1_FILTER_INTRA_TAPS[k + 32] * p4 +
              AV1_FILTER_INTRA_TAPS[k + 40] * p5 +
              AV1_FILTER_INTRA_TAPS[k + 48] * p6;
    return (acc + 8) >> 4;
}

fn av1_cfl_ac_finish(ac: i16[:], active_h: i64, cw: i64, ch: i64) {
    for y in active_h..ch {
        let ab = y * cw;
        let prev = (y - 1) * cw;
        for x in cw { ac[ab + x] = ac[prev + x]; }
    }
    let log2sz = ctz_u32(cw as! u32) + ctz_u32(ch as! u32);
    var total: i32 = (1 << log2sz) >> 1;
    for i in cw * ch { total += ac[i]; }
    let mean: i32 = total >> log2sz;
    for i in cw * ch { ac[i] = (ac[i] - mean) as! i16; }
}

fn av1_cfl_delta(alpha: i32, ac_val: i32) -> i32 {
    let diff = alpha * ac_val;
    let mag = (av1_iabs(diff) + 32) >> 6;
    return if diff < 0 { -mag } else { mag };
}

inline fn av1_resolve_angle_mode(mode: i32, angle_delta: i32, have_left: bool, have_top: bool, ang_out: i32&) -> i32 {
    let ang: i32 = AV1_BASE_ANGLES[mode - AV1_VERT_PRED] + 3 * angle_delta;
    ang_out = ang;
    if ang < 90 && have_top { return AV1_IMPL_Z1; }
    if ang <= 90 { return AV1_IMPL_VERT; }
    if ang < 180 { return AV1_IMPL_Z2; }
    if ang > 180 && have_left { return AV1_IMPL_Z3; }
    return AV1_IMPL_HOR;
}

inline fn av1_resolve_intra_mode(mode: i32, angle_delta: i32, have_left: bool, have_top: bool, ang_out: i32&) -> i32 {
    if mode >= AV1_VERT_PRED && mode <= AV1_VERT_LEFT_PRED {
        return av1_resolve_angle_mode(mode, angle_delta, have_left, have_top, ang_out);
    }
    let idx: i64 = (if have_left { 2 } else { 0 }) + (if have_top { 1 } else { 0 });
    if mode == AV1_DC_PRED { ang_out = 0; return AV1_DC_MODE_MAP[idx]; }
    if mode == AV1_PAETH_PRED { ang_out = 0; return AV1_PAETH_MODE_MAP[idx]; }
    if mode == AV1_SMOOTH_PRED { ang_out = 0; return AV1_IMPL_SMOOTH; }
    if mode == AV1_SMOOTH_V_PRED { ang_out = 0; return AV1_IMPL_SMOOTH_V; }
    if mode == AV1_SMOOTH_H_PRED { ang_out = 0; return AV1_IMPL_SMOOTH_H; }
    ang_out = angle_delta;
    return AV1_IMPL_FILTER;
}

fn av1_prep_bl_edge(
    dst:       const u8[:],
    dst_off:   i64,
    stride:    i64,
    have_left: bool,
    have_bl:   bool,
    y4:        i64,
    h4:        i64,
    th4:       i64,
    edge:      u8[:],
) {
    let sz:        i64 = th4 * 4;
    let left_base: i64 = AV1_EDGE_TL - sz;
    if !have_bl || !have_left || y4 + th4 >= h4 {
        let fill = edge[left_base];
        for i in sz { edge[left_base - sz + i] = fill; }
        return;
    }
    let avail:   i64 = (h4 - y4 - th4) * 4;
    let px_have: i64 = if sz < avail { sz } else { avail };
    for i in px_have { edge[left_base - 1 - i] = dst[dst_off + (sz + i) * stride - 1]; }
    let fill = edge[left_base - px_have];
    for i in 0..(sz - px_have) { edge[left_base - sz + i] = fill; }
}

fn av1_prep_left_edge(
    dst:       const u8[:],
    dst_off:   i64,
    stride:    i64,
    top_src:   const u8[:],
    top_off:   i64,
    have_left: bool,
    have_top:  bool,
    y4:        i64,
    h4:        i64,
    th4:       i64,
    edge:      u8[:],
) {
    let sz:        i64 = th4 * 4;
    let left_base: i64 = AV1_EDGE_TL - sz;
    guard sz > 0 && left_base >= 0 && AV1_EDGE_TL < edge.len else { return; }
    if !have_left {
        let fill: u8 = if have_top && top_off >= 0 && top_off < top_src.len { top_src[top_off] } else { 129 };
        for i in sz { edge[left_base + i] = fill; }
        return;
    }
    let avail:   i64 = (h4 - y4) * 4;
    let px_have: i64 = if sz < avail { sz } else { avail };
    guard px_have > 0 && stride > 0 && dst_off >= 1 && dst_off + (px_have - 1) * stride - 1 < dst.len else { return; }
    for i in px_have { edge[left_base + sz - 1 - i] = dst[dst_off + i * stride - 1]; }
    let fill = edge[left_base + sz - px_have];
    for i in 0..(sz - px_have) { edge[left_base + i] = fill; }
}

fn av1_prep_tr_edge(
    top_src:  const u8[:],
    top_off:  i64,
    have_top: bool,
    have_tr:  bool,
    x4:       i64,
    w4:       i64,
    tw4:      i64,
    edge:     u8[:],
) {
    let sz:       i64 = tw4 * 4;
    let top_base: i64 = AV1_EDGE_TL + 1;
    guard sz > 0 && top_base + 2 * sz <= edge.len else { return; }
    if !have_tr || !have_top || x4 + tw4 >= w4 {
        let fill = edge[top_base + sz - 1];
        for i in sz { edge[top_base + sz + i] = fill; }
        return;
    }
    let avail:   i64 = (w4 - x4 - tw4) * 4;
    let px_have: i64 = if sz < avail { sz } else { avail };
    guard px_have > 0 && top_off + sz >= 0 && top_off + sz + px_have <= top_src.len else { return; }
    for i in px_have { edge[top_base + sz + i] = top_src[top_off + sz + i]; }
    let fill = edge[top_base + sz + px_have - 1];
    for i in px_have..sz { edge[top_base + sz + i] = fill; }
}

fn av1_prep_top_edge(
    dst:      const u8[:],
    dst_off:  i64,
    top_src:  const u8[:],
    top_off:  i64,
    have_top: bool,
    have_lft: bool,
    x4:       i64,
    w4:       i64,
    tw4:      i64,
    edge:     u8[:],
) {
    let sz:       i64 = tw4 * 4;
    let top_base: i64 = AV1_EDGE_TL + 1;
    guard sz > 0 && top_base + sz <= edge.len else { return; }
    if !have_top {
        let fill: u8 = if have_lft && dst_off >= 1 && dst_off - 1 < dst.len { dst[dst_off - 1] } else { 127 };
        for i in sz { edge[top_base + i] = fill; }
        return;
    }
    let avail:   i64 = (w4 - x4) * 4;
    let px_have: i64 = if sz < avail { sz } else { avail };
    guard px_have > 0 && top_off >= 0 && top_off + px_have <= top_src.len else { return; }
    for i in px_have { edge[top_base + i] = top_src[top_off + i]; }
    let fill = edge[top_base + px_have - 1];
    for i in px_have..sz { edge[top_base + i] = fill; }
}

fn av1_prep_tl_corner(
    dst:       const u8[:],
    dst_off:   i64,
    top_src:   const u8[:],
    top_off:   i64,
    have_left: bool,
    have_top:  bool,
    smooth_z2: bool,
    edge:      u8[:],
) {
    if have_left {
        edge[AV1_EDGE_TL] = if have_top { top_src[top_off - 1] } else { dst[dst_off - 1] };
    } else {
        edge[AV1_EDGE_TL] = if have_top { top_src[top_off] } else { 128 };
    }
    if smooth_z2 {
        let l:  i32 = edge[AV1_EDGE_TL - 1];
        let t:  i32 = edge[AV1_EDGE_TL + 1];
        let tl: i32 = edge[AV1_EDGE_TL];
        edge[AV1_EDGE_TL] = (((l + t) * 5 + tl * 6 + 8) >> 4) as! u8;
    }
}

fn av1_prepare_intra_edges(
    dst:         const u8[:],
    dst_off:     i64,
    stride:      i64,
    has_top_sb:  bool,
    top_sb:      const u8[:],
    top_sb_off:  i64,
    x4:          i64,
    y4:          i64,
    w4:          i64,
    h4:          i64,
    tw4:         i64,
    th4:         i64,
    have_left:   bool,
    have_top:    bool,
    have_tr:     bool,
    have_bl:     bool,
    filter_edge: bool,
    raw_mode:    i32,
    angle_delta: i32,
    edge:        u8[:],
) -> i32, i32 {
    var ang: i32 = 0;
    let mode = av1_resolve_intra_mode(raw_mode, angle_delta, have_left, have_top, ang);
    let mask: i32 = AV1_IMPL_EDGE_MASK[mode];
    let top_src = if has_top_sb { top_sb } else { dst };
    let top_off: i64 = if has_top_sb { top_sb_off + x4 * 4 } else { dst_off - stride };
    if (mask & 1) != 0 {
        av1_prep_left_edge(dst, dst_off, stride, top_src, top_off, have_left, have_top, y4, h4, th4, edge);
        if (mask & 16) != 0 {
            av1_prep_bl_edge(dst, dst_off, stride, have_left, have_bl, y4, h4, th4, edge);
        }
    }
    if (mask & 2) != 0 {
        av1_prep_top_edge(dst, dst_off, top_src, top_off, have_top, have_left, x4, w4, tw4, edge);
        if (mask & 8) != 0 {
            av1_prep_tr_edge(top_src, top_off, have_top, have_tr, x4, w4, tw4, edge);
        }
    }
    if (mask & 4) != 0 {
        av1_prep_tl_corner(dst, dst_off, top_src, top_off, have_left, have_top, av1_smooth_z2(mode, tw4, th4, filter_edge), edge);
    }
    return mode, ang;
}

fn av1_dc_gen(edge: const u8[:], w: i64, h: i64, mode: i32) -> i32 {
    if mode == AV1_IMPL_DC_128 { return 128; }
    if mode == AV1_IMPL_TOP_DC {
        var s: i32 = (w as! i32) >> 1;
        for i in w { s += edge[AV1_EDGE_TL + 1 + i]; }
        return s >> ctz_u32(w as! u32);
    }
    if mode == AV1_IMPL_LEFT_DC {
        var s: i32 = (h as! i32) >> 1;
        for i in h { s += edge[AV1_EDGE_TL - 1 - i]; }
        return s >> ctz_u32(h as! u32);
    }
    var s: i32 = ((w + h) as! i32) >> 1;
    for i in w { s += edge[AV1_EDGE_TL + 1 + i]; }
    for i in h { s += edge[AV1_EDGE_TL - 1 - i]; }
    s = s >> ctz_u32((w + h) as! u32);
    return av1_dc_scale_rect(s, w, h, 8);
}

checkfree fn av1_ipred_splat(dst: u8[:], dst_off: i64, stride: i64, w: i64, h: i64, dc: u8) {
    guard w > 0 && h > 0 && stride >= w && dst_off >= 0 else { return; }
    var roff = dst_off;
    for _ in h {
        guard roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        for x in w { row[x] = dc; }
        roff += stride;
    }
}

checkfree fn av1_ipred_vert(dst: u8[:], dst_off: i64, stride: i64, edge: const u8[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && stride >= w && dst_off >= 0 && AV1_EDGE_TL + 1 <= edge.len else { return; }
    let top_sub = edge[AV1_EDGE_TL + 1..];
    guard w <= top_sub.len else { return; }
    var roff = dst_off;
    for _ in h {
        guard roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        for x in w { row[x] = top_sub[x]; }
        roff += stride;
    }
}

checkfree fn av1_ipred_hor(dst: u8[:], dst_off: i64, stride: i64, edge: const u8[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL <= edge.len else { return; }
    var roff = dst_off;
    for y in h {
        let li = AV1_EDGE_TL - 1 - y;
        guard li >= 0 && li < edge.len && roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let px: u8 = edge[li];
        for x in w { row[x] = px; }
        roff += stride;
    }
}

checkfree fn av1_ipred_paeth(dst: u8[:], dst_off: i64, stride: i64, edge: const u8[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL + 1 <= edge.len else { return; }
    let tl: i32 = edge[AV1_EDGE_TL];
    let top_sub = edge[AV1_EDGE_TL + 1..];
    guard w <= top_sub.len else { return; }
    var roff = dst_off;
    for y in h {
        let li = AV1_EDGE_TL - 1 - y;
        guard li >= 0 && li < edge.len && roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let left: i32 = edge[li];
        for x in w {
            let top: i32 = top_sub[x];
            row[x] = av1_paeth_px(left, top, tl) as! u8;
        }
        roff += stride;
    }
}

checkfree fn av1_ipred_smooth(dst: u8[:], dst_off: i64, stride: i64, edge: const u8[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && w <= 64 && h <= 64 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL + 1 + w <= edge.len else { return; }
    let right: i32 = edge[AV1_EDGE_TL + w];
    let bot:   i32 = edge[AV1_EDGE_TL - h];
    let top_sub = edge[AV1_EDGE_TL + 1..];
    let sm_x = AV1_SM_WEIGHTS[w..];
    guard w <= top_sub.len && w <= sm_x.len && h + h <= AV1_SM_WEIGHTS.len else { return; }
    var roff = dst_off;
    for y in h {
        let li = AV1_EDGE_TL - 1 - y;
        guard li >= 0 && li < edge.len && roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let wy:   i32 = AV1_SM_WEIGHTS[h + y];
        let left: i32 = edge[li];
        for x in w {
            let wx:  i32 = sm_x[x];
            let top: i32 = top_sub[x];
            row[x] = av1_smooth_px(top, bot, left, right, wy, wx) as! u8;
        }
        roff += stride;
    }
}

checkfree fn av1_ipred_smooth_v(dst: u8[:], dst_off: i64, stride: i64, edge: const u8[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && w <= 64 && h <= 64 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL + 1 <= edge.len else { return; }
    let bot: i32 = edge[AV1_EDGE_TL - h];
    let top_sub = edge[AV1_EDGE_TL + 1..];
    guard w <= top_sub.len && h + h <= AV1_SM_WEIGHTS.len else { return; }
    var roff = dst_off;
    for y in h {
        guard roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let wy: i32 = AV1_SM_WEIGHTS[h + y];
        for x in w {
            let top: i32 = top_sub[x];
            row[x] = av1_smooth_1d_px(top, bot, wy) as! u8;
        }
        roff += stride;
    }
}

checkfree fn av1_ipred_smooth_h(dst: u8[:], dst_off: i64, stride: i64, edge: const u8[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && w <= 64 && h <= 64 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL + 1 + w <= edge.len else { return; }
    let right: i32 = edge[AV1_EDGE_TL + w];
    let sm_x = AV1_SM_WEIGHTS[w..];
    guard w <= sm_x.len else { return; }
    var roff = dst_off;
    for y in h {
        let li = AV1_EDGE_TL - 1 - y;
        guard li >= 0 && li < edge.len && roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let left: i32 = edge[li];
        for x in w {
            let wx: i32 = sm_x[x];
            row[x] = av1_smooth_1d_px(left, right, wx) as! u8;
        }
        roff += stride;
    }
}

fn av1_edge_flt_sm(wh: i32, angle: i32) -> i32 {
    if wh > 24 { return 3; }
    if wh > 16 { return if angle >= 4 { 3 } else { 0 }; }
    if wh > 8 {
        if angle >= 48 { return 2; }
        return if angle >= 20 { 1 } else { 0 };
    }
    if angle >= 64 { return 2; }
    return if angle >= 40 { 1 } else { 0 };
}

fn av1_edge_flt_sharp_hi(wh: i32, angle: i32) -> i32 {
    if wh > 32 { return 3; }
    if wh > 24 { return if angle >= 32 { 3 } else if angle >= 4 { 2 } else { 1 }; }
    if angle >= 32 { return 3; }
    if angle >= 16 { return 2; }
    return if angle >= 8 { 1 } else { 0 };
}

fn av1_edge_flt_sharp(wh: i32, angle: i32) -> i32 {
    if wh > 16 { return av1_edge_flt_sharp_hi(wh, angle); }
    if wh > 8 { return if angle >= 40 { 1 } else { 0 }; }
    return if angle >= 56 { 1 } else { 0 };
}

fn av1_edge_filter_strength(wh: i32, angle: i32, is_sm: bool) -> i32 {
    return if is_sm { av1_edge_flt_sm(wh, angle) } else { av1_edge_flt_sharp(wh, angle) };
}

fn av1_edge_upsample_en(wh: i32, angle: i32, is_sm: bool, flt_en: bool) -> bool {
    if !flt_en { return false; }
    let lim: i32 = if is_sm { 8 } else { 16 };
    return angle < 40 && wh <= lim;
}

fn av1_filter_edge(
    out:     u8[:],
    out_off: i64,
    sz:      i64,
    lim0:    i64,
    lim1:    i64,
    inp:     const u8[:],
    in_base: i64,
    from:    i32,
    to:      i32,
    str:     i32,
) {
    let kbase: i64 = (str - 1) * 5;
    let l0, l1 = av1_filter_edge_bounds(lim0, lim1, sz);
    for i in l0 { out[out_off + i] = inp[in_base + av1_iclip(i as! i32, from, to - 1)]; }
    for i in l0..l1 {
        var s: i32 = 0;
        for j in 5 {
            let idx = av1_iclip((i - 2 + j) as! i32, from, to - 1);
            s += (inp[in_base + idx] as! i32) * AV1_EDGE_FLT_K[kbase + j];
        }
        out[out_off + i] = ((s + 8) >> 4) as! u8;
    }
    for i in l1..sz { out[out_off + i] = inp[in_base + av1_iclip(i as! i32, from, to - 1)]; }
}

fn av1_upsample_edge(out: u8[:], out_off: i64, hsz: i64, inp: const u8[:], in_base: i64, from: i32, to: i32) {
    for i in hsz - 1 {
        out[out_off + i * 2] = inp[in_base + av1_iclip(i as! i32, from, to - 1)];
        var s: i32 = 0;
        for j in 4 {
            let idx = av1_iclip((i + j - 1) as! i32, from, to - 1);
            s += (inp[in_base + idx] as! i32) * AV1_EDGE_UP_K[j];
        }
        out[out_off + i * 2 + 1] = clamp_u8((s + 8) >> 4);
    }
    let last = hsz - 1;
    out[out_off + last * 2] = inp[in_base + av1_iclip(last as! i32, from, to - 1)];
}

fn av1_z1_prep(
    edge:    const u8[:],
    top_out: u8[:],
    w:       i64,
    h:       i64,
    ang:     i32,
    is_sm:   bool,
    flt_en:  bool,
) -> i32, i64, i64 {
    var dx: i32 = AV1_DR_INTRA_DERIVATIVE[ang >> 1];
    let wh:     i32 = (w + h) as! i32;
    let to_lim: i32 = (w + (if w < h { w } else { h })) as! i32;
    let kind:   i32 = av1_edge_prep_kind(wh, 90 - ang, is_sm, flt_en);
    if kind < 0 {
        av1_upsample_edge(top_out, 0, w + h, edge, AV1_EDGE_TL + 1, -1, to_lim);
        return dx << 1, 2 * (w + h) - 2, 2;
    }
    if kind > 0 {
        av1_filter_edge(top_out, 0, w + h, 0, w + h, edge, AV1_EDGE_TL + 1, -1, to_lim, kind);
        return dx, w + h - 1, 1;
    }
    for i in to_lim { top_out[i] = edge[AV1_EDGE_TL + 1 + i]; }
    return dx, to_lim - 1, 1;
}

fn av1_ipred_z1(
    dst:     u8[:],
    dst_off: i64,
    stride:  i64,
    edge:    const u8[:],
    w:       i64,
    h:       i64,
    ang:     i32,
    is_sm:   bool,
    flt_en:  bool,
) {
    var top_out: u8[132] = [0; 132];
    let dx, max_base, binc = av1_z1_prep(edge, top_out[..], w, h, ang, is_sm, flt_en);
    var xpos: i32 = dx;
    for y in h {
        let roff = dst_off + y * stride;
        let frac = xpos & 0x3e;
        var base: i64 = xpos >> 6;
        for x in w {
            if base >= max_base {
                let pv = top_out[max_base];
                for rx in x..w { dst[roff + rx] = pv; }
                break;
            }
            let p0: i32 = top_out[base];
            let p1: i32 = top_out[base + 1];
            dst[roff + x] = av1_interp_64(p0, p1, frac) as! u8;
            base += binc;
        }
        xpos += dx;
    }
}

fn av1_z2_prep_above(edge: const u8[:], edge2: u8[:], w: i64, max_w: i64, ang_off: i32, wh: i32, is_sm: bool, flt_en: bool) -> bool {
    let tl2:  i64 = 64;
    let kind: i32 = av1_edge_prep_kind(wh, ang_off, is_sm, flt_en);
    if kind < 0 {
        av1_upsample_edge(edge2, tl2, w + 1, edge, AV1_EDGE_TL, 0, (w + 1) as! i32);
        return true;
    }
    if kind > 0 {
        av1_filter_edge(edge2, tl2 + 1, w, 0, max_w, edge, AV1_EDGE_TL + 1, -1, w as! i32, kind);
        return false;
    }
    for i in w { edge2[tl2 + 1 + i] = edge[AV1_EDGE_TL + 1 + i]; }
    return false;
}

fn av1_z2_prep_left(edge: const u8[:], edge2: u8[:], h: i64, max_h: i64, ang_off: i32, wh: i32, is_sm: bool, flt_en: bool) -> bool {
    let tl2:  i64 = 64;
    let kind: i32 = av1_edge_prep_kind(wh, ang_off, is_sm, flt_en);
    if kind < 0 {
        av1_upsample_edge(edge2, tl2 - h * 2, h + 1, edge, AV1_EDGE_TL - h, 0, (h + 1) as! i32);
        return true;
    }
    if kind > 0 {
        av1_filter_edge(edge2, tl2 - h, h, h - max_h, h, edge, AV1_EDGE_TL - h, 0, (h + 1) as! i32, kind);
        return false;
    }
    for i in h { edge2[tl2 - h + i] = edge[AV1_EDGE_TL - h + i]; }
    return false;
}

fn av1_z2_px(edge2: const u8[:], left_base: i64, base_x: i64, frac_x: i32, ypos: i32) -> u8 {
    if base_x >= 0 {
        let p0: i32 = edge2[64 + base_x];
        let p1: i32 = edge2[65 + base_x];
        return av1_interp_64(p0, p1, frac_x) as! u8;
    }
    let by: i64 = ypos >> 6;
    let fy: i32 = ypos & 0x3e;
    let p0: i32 = edge2[left_base - by];
    let p1: i32 = edge2[left_base - by - 1];
    return av1_interp_64(p0, p1, fy) as! u8;
}

fn av1_ipred_z2(
    dst:     u8[:],
    dst_off: i64,
    stride:  i64,
    edge:    const u8[:],
    w:       i64,
    h:       i64,
    ang:     i32,
    max_w:   i64,
    max_h:   i64,
    is_sm:   bool,
    flt_en:  bool,
) {
    var edge2: u8[136] = [0; 136];
    let wh: i32 = (w + h) as! i32;
    let up_a = av1_z2_prep_above(edge, edge2[..], w, max_w, ang - 90, wh, is_sm, flt_en);
    let up_l = av1_z2_prep_left(edge, edge2[..], h, max_h, 180 - ang, wh, is_sm, flt_en);
    edge2[64] = edge[AV1_EDGE_TL];
    let sh_l, binc_x, left_base, dx, dy, xpos_init = av1_z2_step_params(ang, up_a, up_l);
    var xpos: i32 = xpos_init;
    for y in h {
        let roff = dst_off + y * stride;
        var base_x: i64 = xpos >> 6;
        let frac_x: i32 = xpos & 0x3e;
        var ypos: i32 = ((y as! i32) << sh_l) - dy;
        for x in w {
            dst[roff + x] = av1_z2_px(edge2[..], left_base, base_x, frac_x, ypos);
            base_x += binc_x;
            ypos -= dy;
        }
        xpos -= dx;
    }
}

fn av1_z3_prep(
    edge:     const u8[:],
    left_buf: u8[:],
    w:        i64,
    h:        i64,
    ang:      i32,
    is_sm:    bool,
    flt_en:   bool,
) -> i32, i64, i64 {
    var dy: i32 = AV1_DR_INTRA_DERIVATIVE[(270 - ang) >> 1];
    let wh:       i32 = (w + h) as! i32;
    let from_lim: i32 = if w > h { (w - h) as! i32 } else { 0 };
    let kind:     i32 = av1_edge_prep_kind(wh, ang - 180, is_sm, flt_en);
    if kind < 0 {
        av1_upsample_edge(left_buf, 0, w + h, edge, AV1_EDGE_TL - w - h, from_lim, wh + 1);
        return dy << 1, 2 * (w + h) - 2, 2;
    }
    if kind > 0 {
        av1_filter_edge(left_buf, 0, w + h, 0, w + h, edge, AV1_EDGE_TL - w - h, from_lim, wh + 1, kind);
        return dy, w + h - 1, 1;
    }
    let max_b: i64 = h + (if w < h { w } else { h }) - 1;
    for i in max_b + 1 { left_buf[max_b - i] = edge[AV1_EDGE_TL - 1 - i]; }
    return dy, max_b, 1;
}

fn av1_ipred_z3(
    dst:     u8[:],
    dst_off: i64,
    stride:  i64,
    edge:    const u8[:],
    w:       i64,
    h:       i64,
    ang:     i32,
    is_sm:   bool,
    flt_en:  bool,
) {
    var left_buf: u8[132] = [0; 132];
    let dy, max_base, binc = av1_z3_prep(edge, left_buf[..], w, h, ang, is_sm, flt_en);
    var ypos: i32 = dy;
    for x in w {
        let frac = ypos & 0x3e;
        var base: i64 = ypos >> 6;
        for y in h {
            if base >= max_base {
                let pv = left_buf[0];
                for ry in y..h { dst[dst_off + ry * stride + x] = pv; }
                break;
            }
            let p0: i32 = left_buf[max_base - base];
            let p1: i32 = left_buf[max_base - base - 1];
            dst[dst_off + y * stride + x] = av1_interp_64(p0, p1, frac) as! u8;
            base += binc;
        }
        ypos += dy;
    }
}

fn av1_filter_intra_4x2(
    dst:      u8[:],
    dst_off:  i64,
    stride:   i64,
    filt_idx: i32,
    p0:       i32,
    p1:       i32,
    p2:       i32,
    p3:       i32,
    p4:       i32,
    p5:       i32,
    p6:       i32,
) {
    let fbase: i64 = (filt_idx & 511) * 64;
    for yy in 2 {
        let roff = dst_off + yy * stride;
        for xx in 4 {
            dst[roff + xx] = clamp_u8(av1_filter_intra_tap(fbase + yy * 4 + xx, p0, p1, p2, p3, p4, p5, p6));
        }
    }
}

fn av1_filter_intra_cell(dst: u8[:], roff: i64, stride: i64, edge: const u8[:], y: i64, x: i64, filt_idx: i32) {
    var p0: i32 = 0;
    if x == 0 {
        p0 = edge[AV1_EDGE_TL - y];
    } else if y == 0 {
        p0 = edge[AV1_EDGE_TL + x];
    } else {
        p0 = dst[roff - stride + x - 1];
    }
    let t0: i64 = AV1_EDGE_TL + 1 + x;
    let t1: i64 = roff - stride + x;
    let p1: i32 = if y == 0 { edge[t0] } else { dst[t1] };
    let p2: i32 = if y == 0 { edge[t0 + 1] } else { dst[t1 + 1] };
    let p3: i32 = if y == 0 { edge[t0 + 2] } else { dst[t1 + 2] };
    let p4: i32 = if y == 0 { edge[t0 + 3] } else { dst[t1 + 3] };
    let p5: i32 = if x == 0 { edge[AV1_EDGE_TL - y - 1] } else { dst[roff + x - 1] };
    let p6: i32 = if x == 0 { edge[AV1_EDGE_TL - y - 2] } else { dst[roff + stride + x - 1] };
    av1_filter_intra_4x2(dst, roff + x, stride, filt_idx, p0, p1, p2, p3, p4, p5, p6);
}

fn av1_ipred_filter(dst: u8[:], dst_off: i64, stride: i64, edge: const u8[:], w: i64, h: i64, filt_idx: i32) {
    var y: i64 = 0;
    while y < h {
        let roff = dst_off + y * stride;
        var x: i64 = 0;
        while x < w {
            av1_filter_intra_cell(dst, roff, stride, edge, y, x, filt_idx);
            x += 4;
        }
        y += 2;
    }
}

fn av1_cfl_ac_row(
    ac:       i16[:],
    ab:       i64,
    ypx:      const u8[:],
    ys:       i64,
    stride:   i64,
    active_w: i64,
    cw:       i64,
    ss_hor:   bool,
    ss_ver:   bool,
    sh_l:     i32,
) {
    let sh_h: i64 = if ss_hor { 1 } else { 0 };
    for x in active_w {
        var s: i32 = ypx[ys + (x << sh_h)];
        if ss_hor { s += ypx[ys + x * 2 + 1]; }
        if ss_ver {
            s += ypx[ys + stride + (x << sh_h)];
            if ss_hor { s += ypx[ys + stride + x * 2 + 1]; }
        }
        ac[ab + x] = (s << sh_l) as! i16;
    }
    let edge_v = ac[ab + active_w - 1];
    for x in active_w..cw { ac[ab + x] = edge_v; }
}

fn av1_cfl_ac(
    ac:     i16[:],
    ypx:    const u8[:],
    y_off:  i64,
    stride: i64,
    w_pad:  i64,
    h_pad:  i64,
    cw:     i64,
    ch:     i64,
    ss_hor: bool,
    ss_ver: bool,
) {
    let sh_v: i64 = if ss_ver { 1 } else { 0 };
    let sh_l: i32 = 1 + (if ss_ver { 0 } else { 1 }) + (if ss_hor { 0 } else { 1 });
    let active_w = cw - 4 * w_pad;
    let active_h = ch - 4 * h_pad;
    for y in active_h {
        av1_cfl_ac_row(ac, y * cw, ypx, y_off + (y << sh_v) * stride, stride, active_w, cw, ss_hor, ss_ver, sh_l);
    }
    av1_cfl_ac_finish(ac, active_h, cw, ch);
}

fn av1_cfl_pred(
    dst:     u8[:],
    dst_off: i64,
    stride:  i64,
    edge:    const u8[:],
    w:       i64,
    h:       i64,
    dc_mode: i32,
    ac:      const i16[:],
    alpha:   i32,
) {
    let dc = av1_dc_gen(edge, w, h, dc_mode);
    ktv_av1_cfl_pred_u8(dst, dst_off, stride, ac, w, h, dc, alpha);
}

fn av1_pal_pred(dst: u8[:], dst_off: i64, stride: i64, pal: const u8[:], idx: const u8[:], w: i64, h: i64) {
    var k: i64 = 0;
    for y in h {
        let roff = dst_off + y * stride;
        var x: i64 = 0;
        while x < w {
            let b: i64 = idx[k];
            dst[roff + x] = pal[b & 7];
            dst[roff + x + 1] = pal[(b >> 4) & 7];
            k += 1;
            x += 2;
        }
    }
}

fn av1_intra_pred(
    dst:     u8[:],
    dst_off: i64,
    stride:  i64,
    edge:    const u8[:],
    w:       i64,
    h:       i64,
    max_w:   i64,
    max_h:   i64,
    mode:    i32,
    ang:     i32,
    is_sm:   bool,
    flt_en:  bool,
) {
    if mode == AV1_IMPL_DC || mode == AV1_IMPL_TOP_DC || mode == AV1_IMPL_LEFT_DC || mode == AV1_IMPL_DC_128 {
        ktv_av1_intra_pred_u8(dst, dst_off, stride, edge, w, h, mode, av1_dc_gen(edge, w, h, mode), AV1_SM_WEIGHTS[..]);
    } else if mode == AV1_IMPL_VERT || mode == AV1_IMPL_HOR || mode == AV1_IMPL_PAETH || mode == AV1_IMPL_SMOOTH || mode == AV1_IMPL_SMOOTH_V || mode == AV1_IMPL_SMOOTH_H {
        ktv_av1_intra_pred_u8(dst, dst_off, stride, edge, w, h, mode, 0, AV1_SM_WEIGHTS[..]);
    } else if mode == AV1_IMPL_FILTER {
        av1_ipred_filter(dst, dst_off, stride, edge, w, h, ang);
    } else if mode == AV1_IMPL_Z1 {
        av1_ipred_z1(dst, dst_off, stride, edge, w, h, ang, is_sm, flt_en);
    } else if mode == AV1_IMPL_Z2 {
        av1_ipred_z2(dst, dst_off, stride, edge, w, h, ang, max_w, max_h, is_sm, flt_en);
    } else if mode == AV1_IMPL_Z3 {
        av1_ipred_z3(dst, dst_off, stride, edge, w, h, ang, is_sm, flt_en);
    }
}

fn av1_prep_bl_edge_u16(
    dst:       const u16[:], dst_off: i64, stride: i64,
    have_left: bool, have_bl: bool, y4: i64, h4: i64, th4: i64, edge: u16[:],
) {
    let sz:        i64 = th4 * 4;
    let left_base: i64 = AV1_EDGE_TL - sz;
    if !have_bl || !have_left || y4 + th4 >= h4 {
        let fill = edge[left_base];
        for i in sz { edge[left_base - sz + i] = fill; }
        return;
    }
    let avail:   i64 = (h4 - y4 - th4) * 4;
    let px_have: i64 = if sz < avail { sz } else { avail };
    for i in px_have { edge[left_base - 1 - i] = dst[dst_off + (sz + i) * stride - 1]; }
    let fill = edge[left_base - px_have];
    for i in 0..(sz - px_have) { edge[left_base - sz + i] = fill; }
}

fn av1_prep_left_edge_u16(
    dst:       const u16[:], dst_off: i64, stride: i64, top_src: const u16[:], top_off: i64,
    have_left: bool, have_top: bool, y4: i64, h4: i64, th4: i64, edge: u16[:], mid_px: u16,
) {
    let sz:        i64 = th4 * 4;
    let left_base: i64 = AV1_EDGE_TL - sz;
    if !have_left {
        let fill: u16 = if have_top { top_src[top_off] } else { ((mid_px as! i32) + 1) as! u16 };
        for i in sz { edge[left_base + i] = fill; }
        return;
    }
    let avail:   i64 = (h4 - y4) * 4;
    let px_have: i64 = if sz < avail { sz } else { avail };
    for i in px_have { edge[left_base + sz - 1 - i] = dst[dst_off + i * stride - 1]; }
    let fill = edge[left_base + sz - px_have];
    for i in 0..(sz - px_have) { edge[left_base + i] = fill; }
}

fn av1_prep_tr_edge_u16(
    top_src: const u16[:], top_off: i64, have_top: bool, have_tr: bool,
    x4:      i64, w4: i64, tw4: i64, edge: u16[:],
) {
    let sz:       i64 = tw4 * 4;
    let top_base: i64 = AV1_EDGE_TL + 1;
    guard sz > 0 && top_base + 2 * sz <= edge.len else { return; }
    if !have_tr || !have_top || x4 + tw4 >= w4 {
        let fill = edge[top_base + sz - 1];
        for i in sz { edge[top_base + sz + i] = fill; }
        return;
    }
    let avail:   i64 = (w4 - x4 - tw4) * 4;
    let px_have: i64 = if sz < avail { sz } else { avail };
    guard px_have > 0 && top_off + sz >= 0 && top_off + sz + px_have <= top_src.len else { return; }
    for i in px_have { edge[top_base + sz + i] = top_src[top_off + sz + i]; }
    let fill = edge[top_base + sz + px_have - 1];
    for i in px_have..sz { edge[top_base + sz + i] = fill; }
}

fn av1_prep_top_edge_u16(
    dst:      const u16[:], dst_off: i64, top_src: const u16[:], top_off: i64,
    have_top: bool, have_lft: bool, x4: i64, w4: i64, tw4: i64, edge: u16[:], mid_px: u16,
) {
    let sz:       i64 = tw4 * 4;
    let top_base: i64 = AV1_EDGE_TL + 1;
    if !have_top {
        let fill: u16 = if have_lft { dst[dst_off - 1] } else { ((mid_px as! i32) - 1) as! u16 };
        for i in sz { edge[top_base + i] = fill; }
        return;
    }
    let avail:   i64 = (w4 - x4) * 4;
    let px_have: i64 = if sz < avail { sz } else { avail };
    for i in px_have { edge[top_base + i] = top_src[top_off + i]; }
    let fill = edge[top_base + px_have - 1];
    for i in px_have..sz { edge[top_base + i] = fill; }
}

fn av1_prep_tl_corner_u16(
    dst:       const u16[:], dst_off: i64, top_src: const u16[:], top_off: i64,
    have_left: bool, have_top: bool, smooth_z2: bool, edge: u16[:], mid_px: u16,
) {
    if have_left {
        edge[AV1_EDGE_TL] = if have_top { top_src[top_off - 1] } else { dst[dst_off - 1] };
    } else {
        edge[AV1_EDGE_TL] = if have_top { top_src[top_off] } else { mid_px };
    }
    if smooth_z2 {
        let l:  i32 = edge[AV1_EDGE_TL - 1];
        let t:  i32 = edge[AV1_EDGE_TL + 1];
        let tl: i32 = edge[AV1_EDGE_TL];
        edge[AV1_EDGE_TL] = (((l + t) * 5 + tl * 6 + 8) >> 4) as! u16;
    }
}

fn av1_prepare_intra_edges_u16(
    dst:        const u16[:], dst_off: i64, stride: i64, has_top_sb: bool, top_sb: const u16[:],
    top_sb_off: i64, x4: i64, y4: i64, w4: i64, h4: i64, tw4: i64, th4: i64,
    have_left:  bool, have_top: bool, have_tr: bool, have_bl: bool, filter_edge: bool,
    raw_mode:   i32, angle_delta: i32, edge: u16[:], bd: i32,
) -> i32, i32 {
    let mid_px: u16 = (1 << (bd - 1)) as! u16;
    var ang: i32 = 0;
    let mode = av1_resolve_intra_mode(raw_mode, angle_delta, have_left, have_top, ang);
    let mask: i32 = AV1_IMPL_EDGE_MASK[mode];
    let top_src = if has_top_sb { top_sb } else { dst };
    let top_off: i64 = if has_top_sb { top_sb_off + x4 * 4 } else { dst_off - stride };
    if (mask & 1) != 0 {
        av1_prep_left_edge_u16(dst, dst_off, stride, top_src, top_off, have_left, have_top, y4, h4, th4, edge, mid_px);
        if (mask & 16) != 0 {
            av1_prep_bl_edge_u16(dst, dst_off, stride, have_left, have_bl, y4, h4, th4, edge);
        }
    }
    if (mask & 2) != 0 {
        av1_prep_top_edge_u16(dst, dst_off, top_src, top_off, have_top, have_left, x4, w4, tw4, edge, mid_px);
        if (mask & 8) != 0 {
            av1_prep_tr_edge_u16(top_src, top_off, have_top, have_tr, x4, w4, tw4, edge);
        }
    }
    if (mask & 4) != 0 {
        av1_prep_tl_corner_u16(dst, dst_off, top_src, top_off, have_left, have_top, av1_smooth_z2(mode, tw4, th4, filter_edge), edge, mid_px);
    }
    return mode, ang;
}

fn av1_dc_gen_u16(edge: const u16[:], w: i64, h: i64, mode: i32, bd: i32) -> i32 {
    if mode == AV1_IMPL_DC_128 { return 1 << (bd - 1); }
    if mode == AV1_IMPL_TOP_DC {
        var s: i32 = (w as! i32) >> 1;
        for i in w { s += edge[AV1_EDGE_TL + 1 + i]; }
        return s >> ctz_u32(w as! u32);
    }
    if mode == AV1_IMPL_LEFT_DC {
        var s: i32 = (h as! i32) >> 1;
        for i in h { s += edge[AV1_EDGE_TL - 1 - i]; }
        return s >> ctz_u32(h as! u32);
    }
    var s: i32 = ((w + h) as! i32) >> 1;
    for i in w { s += edge[AV1_EDGE_TL + 1 + i]; }
    for i in h { s += edge[AV1_EDGE_TL - 1 - i]; }
    s = s >> ctz_u32((w + h) as! u32);
    return av1_dc_scale_rect(s, w, h, bd);
}

checkfree fn av1_ipred_splat_u16(dst: u16[:], dst_off: i64, stride: i64, w: i64, h: i64, dc: u16) {
    guard w > 0 && h > 0 && stride >= w && dst_off >= 0 else { return; }
    var roff = dst_off;
    for _ in h {
        guard roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        for x in w { row[x] = dc; }
        roff += stride;
    }
}

checkfree fn av1_ipred_vert_u16(dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && stride >= w && dst_off >= 0 && AV1_EDGE_TL + 1 <= edge.len else { return; }
    let top_sub = edge[AV1_EDGE_TL + 1..];
    guard w <= top_sub.len else { return; }
    var roff = dst_off;
    for _ in h {
        guard roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        for x in w { row[x] = top_sub[x]; }
        roff += stride;
    }
}

checkfree fn av1_ipred_hor_u16(dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:], w: i64, h: i64) {
    guard w > 0 && h > 0 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL <= edge.len else { return; }
    var roff = dst_off;
    for y in h {
        let li = AV1_EDGE_TL - 1 - y;
        guard li >= 0 && li < edge.len && roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let px: u16 = edge[li];
        for x in w { row[x] = px; }
        roff += stride;
    }
}

checkfree fn av1_ipred_paeth_u16(dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:], w: i64, h: i64, max_px: i32) {
    guard w > 0 && h > 0 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL + 1 <= edge.len else { return; }
    let tl: i32 = edge[AV1_EDGE_TL];
    let top_sub = edge[AV1_EDGE_TL + 1..];
    guard w <= top_sub.len else { return; }
    var roff = dst_off;
    for y in h {
        let li = AV1_EDGE_TL - 1 - y;
        guard li >= 0 && li < edge.len && roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let left: i32 = edge[li];
        for x in w {
            let top: i32 = top_sub[x];
            row[x] = av1_iclip(av1_paeth_px(left, top, tl), 0, max_px) as! u16;
        }
        roff += stride;
    }
}

checkfree fn av1_ipred_smooth_u16(dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:], w: i64, h: i64, max_px: i32) {
    guard w > 0 && h > 0 && w <= 64 && h <= 64 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL + 1 + w <= edge.len else { return; }
    let right: i32 = edge[AV1_EDGE_TL + w];
    let bot:   i32 = edge[AV1_EDGE_TL - h];
    let top_sub = edge[AV1_EDGE_TL + 1..];
    let sm_x = AV1_SM_WEIGHTS[w..];
    guard w <= top_sub.len && w <= sm_x.len && h + h <= AV1_SM_WEIGHTS.len else { return; }
    var roff = dst_off;
    for y in h {
        let li = AV1_EDGE_TL - 1 - y;
        guard li >= 0 && li < edge.len && roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let wy:   i32 = AV1_SM_WEIGHTS[h + y];
        let left: i32 = edge[li];
        for x in w {
            let wx:  i32 = sm_x[x];
            let top: i32 = top_sub[x];
            row[x] = av1_iclip(av1_smooth_px(top, bot, left, right, wy, wx), 0, max_px) as! u16;
        }
        roff += stride;
    }
}

checkfree fn av1_ipred_smooth_v_u16(dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:], w: i64, h: i64, max_px: i32) {
    guard w > 0 && h > 0 && w <= 64 && h <= 64 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL + 1 <= edge.len else { return; }
    let bot: i32 = edge[AV1_EDGE_TL - h];
    let top_sub = edge[AV1_EDGE_TL + 1..];
    guard w <= top_sub.len && h + h <= AV1_SM_WEIGHTS.len else { return; }
    var roff = dst_off;
    for y in h {
        guard roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let wy: i32 = AV1_SM_WEIGHTS[h + y];
        for x in w {
            let top: i32 = top_sub[x];
            row[x] = av1_iclip(av1_smooth_1d_px(top, bot, wy), 0, max_px) as! u16;
        }
        roff += stride;
    }
}

checkfree fn av1_ipred_smooth_h_u16(dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:], w: i64, h: i64, max_px: i32) {
    guard w > 0 && h > 0 && w <= 64 && h <= 64 && stride >= w && dst_off >= 0 && h <= AV1_EDGE_TL && AV1_EDGE_TL + 1 + w <= edge.len else { return; }
    let right: i32 = edge[AV1_EDGE_TL + w];
    let sm_x = AV1_SM_WEIGHTS[w..];
    guard w <= sm_x.len else { return; }
    var roff = dst_off;
    for y in h {
        let li = AV1_EDGE_TL - 1 - y;
        guard li >= 0 && li < edge.len && roff >= 0 && roff <= dst.len else { return; }
        let row = dst[roff..];
        guard w <= row.len else { return; }
        let left: i32 = edge[li];
        for x in w {
            let wx: i32 = sm_x[x];
            row[x] = av1_iclip(av1_smooth_1d_px(left, right, wx), 0, max_px) as! u16;
        }
        roff += stride;
    }
}

fn av1_filter_edge_u16(
    out: u16[:], out_off: i64, sz: i64, lim0: i64, lim1: i64,
    inp: const u16[:], in_base: i64, from: i32, to: i32, str: i32, max_px: i32,
) {
    let kbase: i64 = (str - 1) * 5;
    let l0, l1 = av1_filter_edge_bounds(lim0, lim1, sz);
    for i in l0 { out[out_off + i] = inp[in_base + av1_iclip(i as! i32, from, to - 1)]; }
    for i in l0..l1 {
        var s: i32 = 0;
        for j in 5 {
            let idx = av1_iclip((i - 2 + j) as! i32, from, to - 1);
            s += (inp[in_base + idx] as! i32) * AV1_EDGE_FLT_K[kbase + j];
        }
        out[out_off + i] = av1_iclip((s + 8) >> 4, 0, max_px) as! u16;
    }
    for i in l1..sz { out[out_off + i] = inp[in_base + av1_iclip(i as! i32, from, to - 1)]; }
}

fn av1_upsample_edge_u16(
    out:     u16[:], out_off: i64, hsz: i64, inp: const u16[:],
    in_base: i64, from: i32, to: i32, max_px: i32,
) {
    for i in hsz - 1 {
        out[out_off + i * 2] = inp[in_base + av1_iclip(i as! i32, from, to - 1)];
        var s: i32 = 0;
        for j in 4 {
            let idx = av1_iclip((i + j - 1) as! i32, from, to - 1);
            s += (inp[in_base + idx] as! i32) * AV1_EDGE_UP_K[j];
        }
        out[out_off + i * 2 + 1] = av1_iclip((s + 8) >> 4, 0, max_px) as! u16;
    }
    let last = hsz - 1;
    out[out_off + last * 2] = inp[in_base + av1_iclip(last as! i32, from, to - 1)];
}

fn av1_z1_prep_u16(
    edge: const u16[:], top_out: u16[:], w: i64, h: i64,
    ang:  i32, is_sm: bool, flt_en: bool, max_px: i32,
) -> i32, i64, i64 {
    var dx: i32 = AV1_DR_INTRA_DERIVATIVE[ang >> 1];
    let wh:     i32 = (w + h) as! i32;
    let to_lim: i32 = (w + (if w < h { w } else { h })) as! i32;
    let kind:   i32 = av1_edge_prep_kind(wh, 90 - ang, is_sm, flt_en);
    if kind < 0 {
        av1_upsample_edge_u16(top_out, 0, w + h, edge, AV1_EDGE_TL + 1, -1, to_lim, max_px);
        return dx << 1, 2 * (w + h) - 2, 2;
    }
    if kind > 0 {
        av1_filter_edge_u16(top_out, 0, w + h, 0, w + h, edge, AV1_EDGE_TL + 1, -1, to_lim, kind, max_px);
        return dx, w + h - 1, 1;
    }
    for i in to_lim { top_out[i] = edge[AV1_EDGE_TL + 1 + i]; }
    return dx, to_lim - 1, 1;
}

fn av1_ipred_z1_u16(
    dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:],
    w:   i64, h: i64, ang: i32, is_sm: bool, flt_en: bool, max_px: i32,
) {
    var top_out: u16[132] = [0; 132];
    let dx, max_base, binc = av1_z1_prep_u16(edge, top_out[..], w, h, ang, is_sm, flt_en, max_px);
    var xpos: i32 = dx;
    for y in h {
        let roff = dst_off + y * stride;
        let frac = xpos & 0x3e;
        var base: i64 = xpos >> 6;
        for x in w {
            if base >= max_base {
                let pv = top_out[max_base];
                for rx in x..w { dst[roff + rx] = pv; }
                break;
            }
            let p0: i32 = top_out[base];
            let p1: i32 = top_out[base + 1];
            dst[roff + x] = av1_iclip(av1_interp_64(p0, p1, frac), 0, max_px) as! u16;
            base += binc;
        }
        xpos += dx;
    }
}

fn av1_z2_prep_above_u16(
    edge:    const u16[:], edge2: u16[:], w: i64, max_w: i64,
    ang_off: i32, wh: i32, is_sm: bool, flt_en: bool, max_px: i32,
) -> bool {
    let tl2:  i64 = 64;
    let kind: i32 = av1_edge_prep_kind(wh, ang_off, is_sm, flt_en);
    if kind < 0 {
        av1_upsample_edge_u16(edge2, tl2, w + 1, edge, AV1_EDGE_TL, 0, (w + 1) as! i32, max_px);
        return true;
    }
    if kind > 0 {
        av1_filter_edge_u16(edge2, tl2 + 1, w, 0, max_w, edge, AV1_EDGE_TL + 1, -1, w as! i32, kind, max_px);
        return false;
    }
    for i in w { edge2[tl2 + 1 + i] = edge[AV1_EDGE_TL + 1 + i]; }
    return false;
}

fn av1_z2_prep_left_u16(
    edge:    const u16[:], edge2: u16[:], h: i64, max_h: i64,
    ang_off: i32, wh: i32, is_sm: bool, flt_en: bool, max_px: i32,
) -> bool {
    let tl2:  i64 = 64;
    let kind: i32 = av1_edge_prep_kind(wh, ang_off, is_sm, flt_en);
    if kind < 0 {
        av1_upsample_edge_u16(edge2, tl2 - h * 2, h + 1, edge, AV1_EDGE_TL - h, 0, (h + 1) as! i32, max_px);
        return true;
    }
    if kind > 0 {
        av1_filter_edge_u16(edge2, tl2 - h, h, h - max_h, h, edge, AV1_EDGE_TL - h, 0, (h + 1) as! i32, kind, max_px);
        return false;
    }
    for i in h { edge2[tl2 - h + i] = edge[AV1_EDGE_TL - h + i]; }
    return false;
}

fn av1_z2_px_u16(edge2: const u16[:], left_base: i64, base_x: i64, frac_x: i32, ypos: i32, max_px: i32) -> u16 {
    if base_x >= 0 {
        let p0: i32 = edge2[64 + base_x];
        let p1: i32 = edge2[65 + base_x];
        return av1_iclip(av1_interp_64(p0, p1, frac_x), 0, max_px) as! u16;
    }
    let by: i64 = ypos >> 6;
    let fy: i32 = ypos & 0x3e;
    let p0: i32 = edge2[left_base - by];
    let p1: i32 = edge2[left_base - by - 1];
    return av1_iclip(av1_interp_64(p0, p1, fy), 0, max_px) as! u16;
}

fn av1_ipred_z2_u16(
    dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:], w: i64, h: i64,
    ang: i32, max_w: i64, max_h: i64, is_sm: bool, flt_en: bool, max_px: i32,
) {
    var edge2: u16[136] = [0; 136];
    let wh: i32 = (w + h) as! i32;
    let up_a = av1_z2_prep_above_u16(edge, edge2[..], w, max_w, ang - 90, wh, is_sm, flt_en, max_px);
    let up_l = av1_z2_prep_left_u16(edge, edge2[..], h, max_h, 180 - ang, wh, is_sm, flt_en, max_px);
    edge2[64] = edge[AV1_EDGE_TL];
    let sh_l, binc_x, left_base, dx, dy, xpos_init = av1_z2_step_params(ang, up_a, up_l);
    var xpos: i32 = xpos_init;
    for y in h {
        let roff = dst_off + y * stride;
        var base_x: i64 = xpos >> 6;
        let frac_x: i32 = xpos & 0x3e;
        var ypos: i32 = ((y as! i32) << sh_l) - dy;
        for x in w {
            dst[roff + x] = av1_z2_px_u16(edge2[..], left_base, base_x, frac_x, ypos, max_px);
            base_x += binc_x;
            ypos -= dy;
        }
        xpos -= dx;
    }
}

fn av1_z3_prep_u16(
    edge: const u16[:], left_buf: u16[:], w: i64, h: i64,
    ang:  i32, is_sm: bool, flt_en: bool, max_px: i32,
) -> i32, i64, i64 {
    var dy: i32 = AV1_DR_INTRA_DERIVATIVE[(270 - ang) >> 1];
    let wh:       i32 = (w + h) as! i32;
    let from_lim: i32 = if w > h { (w - h) as! i32 } else { 0 };
    let kind:     i32 = av1_edge_prep_kind(wh, ang - 180, is_sm, flt_en);
    if kind < 0 {
        av1_upsample_edge_u16(left_buf, 0, w + h, edge, AV1_EDGE_TL - w - h, from_lim, wh + 1, max_px);
        return dy << 1, 2 * (w + h) - 2, 2;
    }
    if kind > 0 {
        av1_filter_edge_u16(left_buf, 0, w + h, 0, w + h, edge, AV1_EDGE_TL - w - h, from_lim, wh + 1, kind, max_px);
        return dy, w + h - 1, 1;
    }
    let max_b: i64 = h + (if w < h { w } else { h }) - 1;
    for i in max_b + 1 { left_buf[max_b - i] = edge[AV1_EDGE_TL - 1 - i]; }
    return dy, max_b, 1;
}

fn av1_ipred_z3_u16(
    dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:],
    w:   i64, h: i64, ang: i32, is_sm: bool, flt_en: bool, max_px: i32,
) {
    var left_buf: u16[132] = [0; 132];
    let dy, max_base, binc = av1_z3_prep_u16(edge, left_buf[..], w, h, ang, is_sm, flt_en, max_px);
    var ypos: i32 = dy;
    for x in w {
        let frac = ypos & 0x3e;
        var base: i64 = ypos >> 6;
        for y in h {
            if base >= max_base {
                let pv = left_buf[0];
                for ry in y..h { dst[dst_off + ry * stride + x] = pv; }
                break;
            }
            let p0: i32 = left_buf[max_base - base];
            let p1: i32 = left_buf[max_base - base - 1];
            dst[dst_off + y * stride + x] = av1_iclip(av1_interp_64(p0, p1, frac), 0, max_px) as! u16;
            base += binc;
        }
        ypos += dy;
    }
}

fn av1_filter_intra_4x2_u16(
    dst: u16[:], dst_off: i64, stride: i64, filt_idx: i32,
    p0:  i32, p1: i32, p2: i32, p3: i32, p4: i32, p5: i32, p6: i32, max_px: i32,
) {
    let fbase: i64 = (filt_idx & 511) * 64;
    for yy in 2 {
        let roff = dst_off + yy * stride;
        for xx in 4 {
            dst[roff + xx] = av1_iclip(av1_filter_intra_tap(fbase + yy * 4 + xx, p0, p1, p2, p3, p4, p5, p6), 0, max_px) as! u16;
        }
    }
}

fn av1_filter_intra_cell_u16(
    dst: u16[:], roff: i64, stride: i64, edge: const u16[:],
    y:   i64, x: i64, filt_idx: i32, max_px: i32,
) {
    var p0: i32 = 0;
    if x == 0 {
        p0 = edge[AV1_EDGE_TL - y];
    } else if y == 0 {
        p0 = edge[AV1_EDGE_TL + x];
    } else {
        p0 = dst[roff - stride + x - 1];
    }
    let t0: i64 = AV1_EDGE_TL + 1 + x;
    let t1: i64 = roff - stride + x;
    let p1: i32 = if y == 0 { edge[t0] } else { dst[t1] };
    let p2: i32 = if y == 0 { edge[t0 + 1] } else { dst[t1 + 1] };
    let p3: i32 = if y == 0 { edge[t0 + 2] } else { dst[t1 + 2] };
    let p4: i32 = if y == 0 { edge[t0 + 3] } else { dst[t1 + 3] };
    let p5: i32 = if x == 0 { edge[AV1_EDGE_TL - y - 1] } else { dst[roff + x - 1] };
    let p6: i32 = if x == 0 { edge[AV1_EDGE_TL - y - 2] } else { dst[roff + stride + x - 1] };
    av1_filter_intra_4x2_u16(dst, roff + x, stride, filt_idx, p0, p1, p2, p3, p4, p5, p6, max_px);
}

fn av1_ipred_filter_u16(dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:], w: i64, h: i64, filt_idx: i32, max_px: i32) {
    var y: i64 = 0;
    while y < h {
        let roff = dst_off + y * stride;
        var x: i64 = 0;
        while x < w {
            av1_filter_intra_cell_u16(dst, roff, stride, edge, y, x, filt_idx, max_px);
            x += 4;
        }
        y += 2;
    }
}

fn av1_cfl_ac_row_u16(
    ac:       i16[:], ab: i64, ypx: const u16[:], ys: i64, stride: i64,
    active_w: i64, cw: i64, ss_hor: bool, ss_ver: bool, sh_l: i32,
) {
    let sh_h: i64 = if ss_hor { 1 } else { 0 };
    for x in active_w {
        var s: i32 = ypx[ys + (x << sh_h)];
        if ss_hor { s += ypx[ys + x * 2 + 1]; }
        if ss_ver {
            s += ypx[ys + stride + (x << sh_h)];
            if ss_hor { s += ypx[ys + stride + x * 2 + 1]; }
        }
        ac[ab + x] = (s << sh_l) as! i16;
    }
    let edge_v = ac[ab + active_w - 1];
    for x in active_w..cw { ac[ab + x] = edge_v; }
}

fn av1_cfl_ac_u16(
    ac:    i16[:], ypx: const u16[:], y_off: i64, stride: i64, w_pad: i64,
    h_pad: i64, cw: i64, ch: i64, ss_hor: bool, ss_ver: bool,
) {
    let sh_v: i64 = if ss_ver { 1 } else { 0 };
    let sh_l: i32 = 1 + (if ss_ver { 0 } else { 1 }) + (if ss_hor { 0 } else { 1 });
    let active_w = cw - 4 * w_pad;
    let active_h = ch - 4 * h_pad;
    for y in active_h {
        av1_cfl_ac_row_u16(ac, y * cw, ypx, y_off + (y << sh_v) * stride, stride, active_w, cw, ss_hor, ss_ver, sh_l);
    }
    av1_cfl_ac_finish(ac, active_h, cw, ch);
}

fn av1_cfl_pred_u16(
    dst: u16[:], dst_off: i64, stride: i64, edge: const u16[:],
    w:   i64, h: i64, dc_mode: i32, ac: const i16[:], alpha: i32, bd: i32,
) {
    let max_px: i32 = (1 << bd) - 1;
    let dc = av1_dc_gen_u16(edge, w, h, dc_mode, bd);
    ktv_av1_cfl_pred_u16(dst, dst_off, stride, ac, w, h, dc, alpha, max_px);
}

fn av1_pal_pred_u16(dst: u16[:], dst_off: i64, stride: i64, pal: const u16[:], idx: const u8[:], w: i64, h: i64) {
    var k: i64 = 0;
    for y in h {
        let roff = dst_off + y * stride;
        var x: i64 = 0;
        while x < w {
            let b: i64 = idx[k];
            dst[roff + x] = pal[b & 7];
            dst[roff + x + 1] = pal[(b >> 4) & 7];
            k += 1;
            x += 2;
        }
    }
}

fn av1_intra_pred_u16(
    dst:   u16[:], dst_off: i64, stride: i64, edge: const u16[:], w: i64, h: i64,
    max_w: i64, max_h: i64, mode: i32, ang: i32, is_sm: bool, flt_en: bool, bd: i32,
) {
    let max_px: i32 = (1 << bd) - 1;
    if mode == AV1_IMPL_DC || mode == AV1_IMPL_TOP_DC || mode == AV1_IMPL_LEFT_DC || mode == AV1_IMPL_DC_128 {
        ktv_av1_intra_pred_u16(dst, dst_off, stride, edge, w, h, mode, av1_dc_gen_u16(edge, w, h, mode, bd), AV1_SM_WEIGHTS[..], max_px);
    } else if mode == AV1_IMPL_VERT || mode == AV1_IMPL_HOR || mode == AV1_IMPL_PAETH || mode == AV1_IMPL_SMOOTH || mode == AV1_IMPL_SMOOTH_V || mode == AV1_IMPL_SMOOTH_H {
        ktv_av1_intra_pred_u16(dst, dst_off, stride, edge, w, h, mode, 0, AV1_SM_WEIGHTS[..], max_px);
    } else if mode == AV1_IMPL_FILTER {
        av1_ipred_filter_u16(dst, dst_off, stride, edge, w, h, ang, max_px);
    } else if mode == AV1_IMPL_Z1 {
        av1_ipred_z1_u16(dst, dst_off, stride, edge, w, h, ang, is_sm, flt_en, max_px);
    } else if mode == AV1_IMPL_Z2 {
        av1_ipred_z2_u16(dst, dst_off, stride, edge, w, h, ang, max_w, max_h, is_sm, flt_en, max_px);
    } else if mode == AV1_IMPL_Z3 {
        av1_ipred_z3_u16(dst, dst_off, stride, edge, w, h, ang, is_sm, flt_en, max_px);
    }
}
