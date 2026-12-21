// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 in-loop deblocking (4/6/8/14-tap + masks), CDEF, Loop Restoration (Wiener/SGR), and SuperRes.
namespace kometa_video;

extern fn ktv_av1_fill_lf_lvl_plane(
    lvl:       u8[:],
    b4_stride: i64,
    bx4:       i32,
    by4:       i32,
    w4:        i32,
    h4:        i32,
    v0:        u8,
    v1:        u8,
    slot:      i64,
) = "ktv_av1_fill_lf_lvl_plane";

extern fn ktv_av1_loop_filter_edge_u8(
    buf: u8[:],
    off: i64,
    sa:  i64,
    sb:  i64,
    e:   i32,
    i:   i32,
    h:   i32,
    wd:  i32,
) = "ktv_av1_loop_filter_edge_u8";

extern fn ktv_av1_cdef_find_dir_u8(
    src:     const u8[:],
    off:     i64,
    stride:  i64,
    out_var: i32[:],
) -> i32 = "ktv_av1_cdef_find_dir_u8";

extern fn ktv_av1_cdef_frame_u8(
    y:         u8[:],
    u:         u8[:],
    v:         u8[:],
    pre_y:     const u8[:],
    pre_u:     const u8[:],
    pre_v:     const u8[:],
    y_stride:  i64,
    uv_stride: i64,
    pw:        i32,
    ph:        i32,
    iw4:       i32,
    ih4:       i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    i32,
    damping:   i32,
    y_str:     const i32[:],
    uv_str:    const i32[:],
    cdef_idx:  const u8[:],
    noskip:    const u16[:],
    sb128w:    i32,
    sb128h:    i32,
) = "ktv_av1_cdef_frame_u8";

extern fn ktv_av1_cdef_frame_u16(
    y:         u16[:],
    u:         u16[:],
    v:         u16[:],
    pre_y:     const u16[:],
    pre_u:     const u16[:],
    pre_v:     const u16[:],
    y_stride:  i64,
    uv_stride: i64,
    pw:        i32,
    ph:        i32,
    iw4:       i32,
    ih4:       i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    i32,
    damping:   i32,
    y_str:     const i32[:],
    uv_str:    const i32[:],
    cdef_idx:  const u8[:],
    noskip:    const u16[:],
    sb128w:    i32,
    sb128h:    i32,
    bd:        i32,
) = "ktv_av1_cdef_frame_u16";

extern fn ktv_av1_loop_filter_edge_u16(
    buf:     u16[:],
    off:     i64,
    sa:      i64,
    sb:      i64,
    e:       i32,
    i:       i32,
    h:       i32,
    wd:      i32,
    f_scale: i32,
    max_px:  i32,
) = "ktv_av1_loop_filter_edge_u16";

extern fn ktv_av1_lr_pad_u8(
    tmp:     u8[:],
    pre_lr:  const u8[:],
    post_lf: const u8[:],
    stride:  i64,
    x0:      i32,
    y0:      i32,
    uw:      i32,
    sh:      i32,
    pw:      i32,
    ph:      i32,
    has_top: i32,
    has_bot: i32,
) = "ktv_av1_lr_pad_u8";

extern fn ktv_av1_lr_pad_u16(
    tmp:     u16[:],
    pre_lr:  const u16[:],
    post_lf: const u16[:],
    stride:  i64,
    x0:      i32,
    y0:      i32,
    uw:      i32,
    sh:      i32,
    pw:      i32,
    ph:      i32,
    has_top: i32,
    has_bot: i32,
) = "ktv_av1_lr_pad_u16";

extern fn ktv_av1_lr_wiener_u8(
    dst:    u8[:],
    stride: i64,
    tmp:    const u8[:],
    hor:    u16[:],
    x0:     i32,
    y0:     i32,
    uw:     i32,
    sh:     i32,
    fh:     const i16[:],
    fv:     const i16[:],
) = "ktv_av1_lr_wiener_u8";

extern fn ktv_av1_lr_wiener_u16(
    dst:    u16[:],
    stride: i64,
    tmp:    const u16[:],
    hor:    u16[:],
    x0:     i32,
    y0:     i32,
    uw:     i32,
    sh:     i32,
    fh:     const i16[:],
    fv:     const i16[:],
    bd:     i32,
) = "ktv_av1_lr_wiener_u16";

extern fn ktv_av1_lr_sgr_u8(
    dst:    u8[:],
    stride: i64,
    tmp:    const u8[:],
    sumsq:  i32[:],
    sum:    i32[:],
    d0:     i32[:],
    d1:     i32[:],
    x0:     i32,
    y0:     i32,
    uw:     i32,
    sh:     i32,
    s0:     u32,
    s1:     u32,
    w0:     i32,
    w1:     i32,
) = "ktv_av1_lr_sgr_u8";

extern fn ktv_av1_lr_sgr_u16(
    dst:    u16[:],
    stride: i64,
    tmp:    const u16[:],
    sumsq:  i32[:],
    sum:    i32[:],
    d0:     i32[:],
    d1:     i32[:],
    x0:     i32,
    y0:     i32,
    uw:     i32,
    sh:     i32,
    s0:     u32,
    s1:     u32,
    w0:     i32,
    w1:     i32,
    bd:     i32,
) = "ktv_av1_lr_sgr_u16";

const AV1_CDEF_DIV_TABLE: u16[7] = [840, 420, 280, 210, 168, 140, 120];
const AV1_UV_DIRS_422:    u8[8]  = [7, 0, 2, 4, 5, 6, 6, 6];
const AV1_LR_STRIDE:      i64    = 392; // >= 256*1.5 + 8

struct Av1FilterLUT {
    e: u8[64] = [0; 64],
    i: u8[64] = [0; 64],
}

struct Av1Filter {
    filter_y:    u16[384] = [0; 384],   // [2=hv][32=pos][3=tx][2=sidx]
    filter_uv:   u16[256] = [0; 256],   // [2=hv][32=pos][2=tx][2=sidx]
    cdef_idx:    i8[4]    = [-1; 4],
    noskip_mask: u16[32]  = [0; 32],    // [16=y8][2=sidx]
}

struct Av1LrUnit {
    rest_type:   u8    = 0, // 0=none, 2=wiener, 3+=sgr+idx
    filter_h:    i8[3] = [0; 3],
    filter_v:    i8[3] = [0; 3],
    sgr_weights: i8[2] = [0; 2],
}

struct Av1Restoration {
    lr: Av1LrUnit[12] = [Av1LrUnit {}; 12], // [3=plane][4=unit_idx]
}

struct Av1LrExecParams {
    mode: i32    = 0, // 0=wiener, 1=sgr5, 2=sgr3, 3=sgrmix
    fh:   i16[7] = [0; 7],
    fv:   i16[7] = [0; 7],
    s0:   u32    = 0,
    s1:   u32    = 0,
    w0:   i16    = 0,
    w1:   i16    = 0,
}

fn av1_fy_idx(hv: i32, cr: i32, tx: i32, s: i32) -> i64 {
    return hv * 192 + cr * 6 + tx * 2 + s;
}

fn av1_fuv_idx(hv: i32, cr: i32, tx: i32, s: i32) -> i64 {
    return hv * 128 + cr * 4 + tx * 2 + s;
}

fn av1_noskip_idx(y8: i32, s: i32) -> i64 {
    return y8 * 2 + s;
}

fn av1_lf_calc_eih(lut: Av1FilterLUT&, sharpness: i32) {
    for lvl_i in 0..64 {
        var lim: i32 = lvl_i as! i32;
        if sharpness > 0 {
            lim >>= ((sharpness + 3) >> 2) as! u32;
            lim = av1_imin(lim, 9 - sharpness);
        }
        lim = av1_imax(lim, 1);
        lut.i[lvl_i] = lim as! u8;
        lut.e[lvl_i] = (2 * ((lvl_i as! i32) + 2) + lim) as! u8;
    }
}

fn av1_loop_filter_edge(buf: u8[:], off: i64, sa: i64, sb: i64, e: i32, i: i32, h: i32, wd: i32) {
    ktv_av1_loop_filter_edge_u8(buf, off, sa, sb, e, i, h, wd);
}

fn av1_calc_lf_one(
    vals:      u8[:],
    voff:      i64,
    base_lvl:  i32,
    lf_delta:  i32,
    seg_delta: i32,
    mr_en:     bool,
    mr:        const Av1LfDeltas&,
) {
    let base = av1_iclip(av1_iclip(base_lvl + lf_delta, 0, 63) + seg_delta, 0, 63);
    if !mr_en {
        for k in 0..16 { vals[voff + k] = base as! u8; }
        return;
    }
    let sh: u32 = if base >= 32 { 1 } else { 0 };
    let v0 = av1_iclip(base + (mr.ref_delta[0] << sh), 0, 63) as! u8;
    vals[voff] = v0;
    vals[voff + 1] = v0;
    for r in 1..8 {
        for m in 0..2 {
            let delta = mr.mode_delta[m] + mr.ref_delta[r];
            vals[voff + r * 2 + m] = av1_iclip(base + (delta << sh), 0, 63) as! u8;
        }
    }
}

fn av1_calc_lf_chroma(vals: u8[:], voff: i64, base_lvl: i32, lf_d: i32, seg_d: i32, mr_en: bool, mr: const Av1LfDeltas&) {
    if base_lvl == 0 {
        for k in 0..16 { vals[voff + k] = 0; }
        return;
    }
    av1_calc_lf_one(vals, voff, base_lvl, lf_d, seg_d, mr_en, mr);
}

fn av1_calc_lf_seg(vals: u8[:], s: i64, hdr: const Av1FrameHeader&, lf_delta: const i32[4]&) {
    let base = s * 64;
    let en = hdr.seg.enabled;
    let mr_en = hdr.lf.mode_ref_delta_enabled;
    let d0 = if en { hdr.seg.seg_data.d[s].delta_lf_y_v } else { 0 };
    let d1 = if en { hdr.seg.seg_data.d[s].delta_lf_y_h } else { 0 };
    let d2 = if en { hdr.seg.seg_data.d[s].delta_lf_u } else { 0 };
    let d3 = if en { hdr.seg.seg_data.d[s].delta_lf_v } else { 0 };
    let l1 = lf_delta[if hdr.delta_lf_multi { 1 } else { 0 }];
    let l2 = lf_delta[if hdr.delta_lf_multi { 2 } else { 0 }];
    let l3 = lf_delta[if hdr.delta_lf_multi { 3 } else { 0 }];
    av1_calc_lf_one(vals, base, hdr.lf.level_y[0], lf_delta[0], d0, mr_en, hdr.lf.mode_ref_deltas);
    av1_calc_lf_one(vals, base + 16, hdr.lf.level_y[1], l1, d1, mr_en, hdr.lf.mode_ref_deltas);
    av1_calc_lf_chroma(vals, base + 32, hdr.lf.level_u, l2, d2, mr_en, hdr.lf.mode_ref_deltas);
    av1_calc_lf_chroma(vals, base + 48, hdr.lf.level_v, l3, d3, mr_en, hdr.lf.mode_ref_deltas);
}

fn av1_calc_lf_values(vals: u8[:], hdr: const Av1FrameHeader&, lf_delta: const i32[4]&) {
    let n_seg: i64 = if hdr.seg.enabled { 8 } else { 1 };
    if hdr.lf.level_y[0] == 0 && hdr.lf.level_y[1] == 0 {
        for k in 0..(n_seg * 64) { vals[k] = 0; }
        return;
    }
    for s in 0..n_seg { av1_calc_lf_seg(vals, s, hdr, lf_delta); }
}

fn av1_or_fy(f: Av1Filter&, hv: i32, cr: i32, tx: i32, bit_pos: i32) {
    let sidx:  i32 = if bit_pos >= 16 { 1 } else { 0 };
    let smask: u16 = 1 << ((bit_pos & 15) as! u32);
    f.filter_y[av1_fy_idx(hv, cr, tx, sidx)] |= smask;
}

fn av1_or_fuv(f: Av1Filter&, hv: i32, cr: i32, tx: i32, bit_pos: i32, bits: i32) {
    let lim = 1 << (bits as! u32);
    let sidx:  i32 = if bit_pos >= lim { 1 } else { 0 };
    let smask: u16 = 1 << ((bit_pos - sidx * lim) as! u32);
    f.filter_uv[av1_fuv_idx(hv, cr, tx, sidx)] |= smask;
}

fn av1_mask_edges_intra(f: Av1Filter&, by4: i32, bx4: i32, w4: i32, h4: i32, tx: i32, a: u8[:], l: u8[:]) {
    let tw = AV1_TXFM_DIMS[tx * 8] as! i32;
    let th = AV1_TXFM_DIMS[tx * 8 + 1] as! i32;
    let twl4c = av1_imin(2, AV1_TXFM_DIMS[tx * 8 + 2]);
    let thl4c = av1_imin(2, AV1_TXFM_DIMS[tx * 8 + 3]);
    for y in 0..h4 {
        av1_or_fy(f, 0, bx4, av1_imin(twl4c, l[y]), by4 + y);
    }
    for x in 0..w4 {
        av1_or_fy(f, 1, by4, av1_imin(thl4c, a[x]), bx4 + x);
    }
    var x = tw;
    while x < w4 {
        let mask: u32 = ((((1 as! u64) << (h4 as! u32)) - 1) << (by4 as! u32)) as! u32;
        let m0 = (mask & 65535) as! u16;
        let m1 = (mask >> 16) as! u16;
        if m0 != 0 { f.filter_y[av1_fy_idx(0, bx4 + x, twl4c, 0)] |= m0; }
        if m1 != 0 { f.filter_y[av1_fy_idx(0, bx4 + x, twl4c, 1)] |= m1; }
        x += tw;
    }
    var y = th;
    while y < h4 {
        let mask: u32 = ((((1 as! u64) << (w4 as! u32)) - 1) << (bx4 as! u32)) as! u32;
        let m0 = (mask & 65535) as! u16;
        let m1 = (mask >> 16) as! u16;
        if m0 != 0 { f.filter_y[av1_fy_idx(1, by4 + y, thl4c, 0)] |= m0; }
        if m1 != 0 { f.filter_y[av1_fy_idx(1, by4 + y, thl4c, 1)] |= m1; }
        y += th;
    }
    for xi in 0..w4 { a[xi] = thl4c as! u8; }
    for yi in 0..h4 { l[yi] = twl4c as! u8; }
}

fn av1_or_fuv_span(f: Av1Filter&, hv: i32, cr0: i32, cr_end: i32, step: i32, tx: i32, pos0: i32, len: i32, ss: i32) {
    let mask_bits = 16 >> ss;
    let m: u32 = ((((1 as! u64) << (len as! u32)) - 1) << (pos0 as! u32)) as! u32;
    let m0 = (m & ((1 << (mask_bits as! u32)) - 1)) as! u16;
    let m1 = (m >> (mask_bits as! u32)) as! u16;
    var k = step;
    while k < cr_end {
        if m0 != 0 { f.filter_uv[av1_fuv_idx(hv, cr0 + k, tx, 0)] |= m0; }
        if m1 != 0 { f.filter_uv[av1_fuv_idx(hv, cr0 + k, tx, 1)] |= m1; }
        k += step;
    }
}

fn av1_mask_edges_chroma(f: Av1Filter&, cby4: i32, cbx4: i32, cw4: i32, ch4: i32, skip_inter: bool, tx: i32, a: u8[:], l: u8[:], ss_hor: i32, ss_ver: i32) {
    let tw = AV1_TXFM_DIMS[tx * 8] as! i32;
    let th = AV1_TXFM_DIMS[tx * 8 + 1] as! i32;
    let twl4c: i32 = if AV1_TXFM_DIMS[tx * 8 + 2] != 0 { 1 } else { 0 };
    let thl4c: i32 = if AV1_TXFM_DIMS[tx * 8 + 3] != 0 { 1 } else { 0 };
    for y in 0..ch4 { av1_or_fuv(f, 0, cbx4, av1_imin(twl4c, l[y]), cby4 + y, 4 - ss_ver); }
    for x in 0..cw4 { av1_or_fuv(f, 1, cby4, av1_imin(thl4c, a[x]), cbx4 + x, 4 - ss_hor); }
    if !skip_inter {
        av1_or_fuv_span(f, 0, cbx4, cw4, tw, twl4c, cby4, ch4, ss_ver);
        av1_or_fuv_span(f, 1, cby4, ch4, th, thl4c, cbx4, cw4, ss_hor);
    }
    for xi in 0..cw4 { a[xi] = thl4c as! u8; }
    for yi in 0..ch4 { l[yi] = twl4c as! u8; }
}

fn av1_decomp_tx_leaf(txa: u8[:], y0: i32, x0: i32, tw: i32, th: i32, lw: i32, lh: i32) {
    let lwc = av1_imin(2, lw) as! u8;
    let lhc = av1_imin(2, lh) as! u8;
    for dy in 0..th {
        let row_y = y0 + dy;
        for dx in 0..tw {
            let off = row_y * 32 + x0 + dx;
            txa[off] = lwc;
            txa[2048 + off] = lhc;
        }
        txa[1024 + row_y * 32 + x0] = tw as! u8;
    }
    for dx in 0..tw {
        txa[3072 + y0 * 32 + x0 + dx] = th as! u8;
    }
}

recursive fn av1_decomp_tx(txa: u8[:], from: i32, depth: i32, y_off: i32, x_off: i32, tm0: u16, tm1: u16) {
    let base = from * 8;
    let tw = AV1_TXFM_DIMS[base] as! i32;
    let th = AV1_TXFM_DIMS[base + 1] as! i32;
    let y0 = y_off * th;
    let x0 = x_off * tw;
    let mask_val = if depth == 0 { tm0 } else { tm1 };
    let bit = ((mask_val as! i32) >> (y_off * 4 + x_off)) & 1;
    if from != 0 && depth <= 1 && bit != 0 {
        let sub = AV1_TXFM_DIMS[base + 6] as! i32;
        av1_decomp_tx(txa, sub, depth + 1, y_off * 2, x_off * 2, tm0, tm1);
        if tw >= th { av1_decomp_tx(txa, sub, depth + 1, y_off * 2, x_off * 2 + 1, tm0, tm1); }
        if th >= tw {
            av1_decomp_tx(txa, sub, depth + 1, y_off * 2 + 1, x_off * 2, tm0, tm1);
            if tw >= th { av1_decomp_tx(txa, sub, depth + 1, y_off * 2 + 1, x_off * 2 + 1, tm0, tm1); }
        }
        return;
    }
    av1_decomp_tx_leaf(txa, y0, x0, tw, th, AV1_TXFM_DIMS[base + 2], AV1_TXFM_DIMS[base + 3]);
}

fn av1_mask_inter_inner_v(f: Av1Filter&, txa: const u8[:], by4: i32, bx4: i32, w4: i32, h4: i32) {
    for yi in 0..h4 {
        var ltx = txa[yi * 32] as! i32;
        var x = txa[1024 + yi * 32] as! i32;
        while x < w4 {
            let rtx = txa[yi * 32 + x] as! i32;
            av1_or_fy(f, 0, bx4 + x, av1_imin(ltx, rtx), by4 + yi);
            ltx = rtx;
            x += txa[1024 + yi * 32 + x];
        }
    }
}

fn av1_mask_inter_inner_h(f: Av1Filter&, txa: const u8[:], by4: i32, bx4: i32, w4: i32, h4: i32) {
    for xi in 0..w4 {
        var ttx = txa[2048 + xi] as! i32;
        var y = txa[3072 + xi] as! i32;
        while y < h4 {
            let btx = txa[2048 + y * 32 + xi] as! i32;
            av1_or_fy(f, 1, by4 + y, av1_imin(ttx, btx), bx4 + xi);
            ttx = btx;
            y += txa[3072 + y * 32 + xi];
        }
    }
}

fn av1_mask_edges_inter_splits_buf(
    f:      Av1Filter&,
    txa:    u8[:],
    by4:    i32,
    bx4:    i32,
    w4:     i32,
    h4:     i32,
    skip:   bool,
    max_tx: i32,
    tm0:    u16,
    tm1:    u16,
    a:      u8[:],
    l:      u8[:],
) {
    guard txa.len >= 4096 else { return; }
    let tw = AV1_TXFM_DIMS[max_tx * 8] as! i32;
    let th = AV1_TXFM_DIMS[max_tx * 8 + 1] as! i32;
    var yo: i32 = 0;
    var y = 0;
    while y < h4 {
        var xo: i32 = 0;
        var x = 0;
        while x < w4 {
            av1_decomp_tx(txa, max_tx, 0, yo, xo, tm0, tm1);
            x += tw; xo += 1;
        }
        y += th; yo += 1;
    }
    for yi in 0..h4 {
        av1_or_fy(f, 0, bx4, av1_imin(txa[yi * 32], l[yi]), by4 + yi);
    }
    for xi in 0..w4 {
        av1_or_fy(f, 1, by4, av1_imin(txa[2048 + xi], a[xi]), bx4 + xi);
    }
    if !skip {
        av1_mask_inter_inner_v(f, txa, by4, bx4, w4, h4);
        av1_mask_inter_inner_h(f, txa, by4, bx4, w4, h4);
    }
    for yi in 0..h4 { l[yi] = txa[yi * 32 + w4 - 1]; }
    for xi in 0..w4 { a[xi] = txa[2048 + (h4 - 1) * 32 + xi]; }
}

fn av1_mask_edges_inter_splits(f: Av1Filter&, by4: i32, bx4: i32, w4: i32, h4: i32, skip: bool, max_tx: i32, tm0: u16, tm1: u16, a: u8[:], l: u8[:]) {
    var txa: u8[4096] = [0; 4096];
    av1_mask_edges_inter_splits_buf(f, txa[..], by4, bx4, w4, h4, skip, max_tx, tm0, tm1, a, l);
}

fn av1_mask_edges_inter_grid(
    f:   Av1Filter&,
    bx4: i32,
    by4: i32,
    w4:  i32,
    h4:  i32,
    tw:  i32,
    th:  i32,
    lwc: i32,
    lhc: i32,
) {
    let vmask: u32 = ((((1 as! u64) << (h4 as! u32)) - 1) << (by4 as! u32)) as! u32;
    let vm0 = (vmask & 65535) as! u16;
    let vm1 = (vmask >> 16) as! u16;
    var x = tw;
    while x < w4 {
        if vm0 != 0 { f.filter_y[av1_fy_idx(0, bx4 + x, lwc, 0)] |= vm0; }
        if vm1 != 0 { f.filter_y[av1_fy_idx(0, bx4 + x, lwc, 1)] |= vm1; }
        x += tw;
    }
    let mask: u32 = ((((1 as! u64) << (w4 as! u32)) - 1) << (bx4 as! u32)) as! u32;
    let m0 = (mask & 65535) as! u16;
    let m1 = (mask >> 16) as! u16;
    var y = th;
    while y < h4 {
        if m0 != 0 { f.filter_y[av1_fy_idx(1, by4 + y, lhc, 0)] |= m0; }
        if m1 != 0 { f.filter_y[av1_fy_idx(1, by4 + y, lhc, 1)] |= m1; }
        y += th;
    }
}

fn av1_mask_edges_inter_buf(f: Av1Filter&, txa: u8[:], by4: i32, bx4: i32, w4: i32, h4: i32, skip: bool, max_tx: i32, tm0: u16, tm1: u16, a: u8[:], l: u8[:]) {
    if (tm0 != 0 || tm1 != 0) && max_tx != 0 {
        av1_mask_edges_inter_splits_buf(f, txa, by4, bx4, w4, h4, skip, max_tx, tm0, tm1, a, l);
        return;
    }
    let base = max_tx * 8;
    let tw = AV1_TXFM_DIMS[base] as! i32;
    let th = AV1_TXFM_DIMS[base + 1] as! i32;
    let lwc = av1_imin(2, AV1_TXFM_DIMS[base + 2]);
    let lhc = av1_imin(2, AV1_TXFM_DIMS[base + 3]);
    for yi in 0..h4 {
        av1_or_fy(f, 0, bx4, av1_imin(lwc, l[yi]), by4 + yi);
    }
    for xi in 0..w4 {
        av1_or_fy(f, 1, by4, av1_imin(lhc, a[xi]), bx4 + xi);
    }
    if !skip { av1_mask_edges_inter_grid(f, bx4, by4, w4, h4, tw, th, lwc, lhc); }
    for yi in 0..h4 { l[yi] = lwc as! u8; }
    for xi in 0..w4 { a[xi] = lhc as! u8; }
}

fn av1_mask_edges_inter(f: Av1Filter&, by4: i32, bx4: i32, w4: i32, h4: i32, skip: bool, max_tx: i32, tm0: u16, tm1: u16, a: u8[:], l: u8[:]) {
    if (tm0 != 0 || tm1 != 0) && max_tx != 0 {
        av1_mask_edges_inter_splits(f, by4, bx4, w4, h4, skip, max_tx, tm0, tm1, a, l);
        return;
    }
    var dummy: u8[1] = [0];
    av1_mask_edges_inter_buf(f, dummy[..], by4, bx4, w4, h4, skip, max_tx, tm0, tm1, a, l);
}

inline fn av1_fill_lf_lvl_plane(lvl: u8[:], b4_stride: i64, bx4: i32, by4: i32, w4: i32, h4: i32, v0: u8, v1: u8, slot: i64) {
    if w4 <= 4 && h4 <= 4 && bx4 >= 0 && by4 >= 0 && w4 > 0 && h4 > 0 && (slot == 0 || slot == 2) {
        let step = b4_stride * 4;
        var off = by4 * step + bx4 * 4 + slot;
        let last = off + (h4 - 1) * step + (w4 - 1) * 4 + 1;
        if last < lvl.len {
            for _ in 0..h4 {
                var r = off;
                for _ in 0..w4 {
                    lvl[r] = v0;
                    lvl[r + 1] = v1;
                    r += 4;
                }
                off += step;
            }
            return;
        }
    }
    ktv_av1_fill_lf_lvl_plane(lvl, b4_stride, bx4, by4, w4, h4, v0, v1, slot);
}

fn av1_fill_noskip_mask(f: Av1Filter&, by4: i32, bx4: i32, w4: i32, h4: i32) {
    let mask: u32 = ((((1 as! u64) << (w4 as! u32)) - 1) << (bx4 as! u32)) as! u32;
    let m0 = (mask & 65535) as! u16;
    let m1 = (mask >> 16) as! u16;
    for y in by4..(by4 + h4) {
        let y8 = y >> 1;
        if m0 != 0 { f.noskip_mask[av1_noskip_idx(y8, 0)] |= m0; }
        if m1 != 0 { f.noskip_mask[av1_noskip_idx(y8, 1)] |= m1; }
    }
}

fn av1_create_lf_mask_intra(
    f:         Av1Filter&,
    lf_lvl:    u8[:],
    b4_stride: i64,
    lut_vals:  const u8[:],
    seg_id:    i32,
    bx4:       i32,
    by4:       i32,
    iw4:       i32,
    ih4:       i32,
    bw4:       i32,
    bh4:       i32,
    skip:      bool,
    ytx:       i32,
    uvtx:      i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    ay:        u8[:],
    ly:        u8[:],
    auv:       u8[:],
    luv:       u8[:],
) {
    let base = seg_id * 64;
    let w4 = av1_imin(bw4, iw4 - bx4);
    let h4 = av1_imin(bh4, ih4 - by4);
    av1_fill_lf_lvl_plane(lf_lvl, b4_stride, bx4, by4, w4, h4, lut_vals[base], lut_vals[base + 16], 0);
    av1_mask_edges_intra(f, by4 & 31, bx4 & 31, w4, h4, ytx, ay, ly);
    if !skip { av1_fill_noskip_mask(f, by4 & 31, bx4 & 31, w4, h4); }
    if !has_uv { return; }
    let cbx4 = bx4 >> ss_hor;
    let cby4 = by4 >> ss_ver;
    let cw4 = av1_imin((bw4 + ss_hor) >> ss_hor, ((iw4 + ss_hor) >> ss_hor) - cbx4);
    let ch4 = av1_imin((bh4 + ss_ver) >> ss_ver, ((ih4 + ss_ver) >> ss_ver) - cby4);
    av1_fill_lf_lvl_plane(lf_lvl, b4_stride, cbx4, cby4, cw4, ch4, lut_vals[base + 32], lut_vals[base + 48], 2);
    av1_mask_edges_chroma(f, cby4 & (31 >> ss_ver), cbx4 & (31 >> ss_hor), cw4, ch4, false, uvtx, auv, luv, ss_hor, ss_ver);
}

fn av1_create_lf_mask_inter_buf(
    f:         Av1Filter&,
    txa:       u8[:],
    lf_lvl:    u8[:],
    b4_stride: i64,
    lut_vals:  const u8[:],
    seg_id:    i32,
    ref_slot:  i32,
    is_global: i32,
    bx4:       i32,
    by4:       i32,
    iw4:       i32,
    ih4:       i32,
    bw4:       i32,
    bh4:       i32,
    skip:      bool,
    max_ytx:   i32,
    tm0:       u16,
    tm1:       u16,
    uvtx:      i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    ay:        u8[:],
    ly:        u8[:],
    auv:       u8[:],
    luv:       u8[:],
) {
    let base = seg_id * 64 + ref_slot * 2 + is_global;
    let w4 = av1_imin(bw4, iw4 - bx4);
    let h4 = av1_imin(bh4, ih4 - by4);
    av1_fill_lf_lvl_plane(lf_lvl, b4_stride, bx4, by4, w4, h4, lut_vals[base], lut_vals[base + 16], 0);
    av1_mask_edges_inter_buf(f, txa, by4 & 31, bx4 & 31, w4, h4, skip, max_ytx, tm0, tm1, ay, ly);
    if !skip { av1_fill_noskip_mask(f, by4 & 31, bx4 & 31, w4, h4); }
    if !has_uv { return; }
    let cbx4 = bx4 >> ss_hor;
    let cby4 = by4 >> ss_ver;
    let cw4 = av1_imin((bw4 + ss_hor) >> ss_hor, ((iw4 + ss_hor) >> ss_hor) - cbx4);
    let ch4 = av1_imin((bh4 + ss_ver) >> ss_ver, ((ih4 + ss_ver) >> ss_ver) - cby4);
    av1_fill_lf_lvl_plane(lf_lvl, b4_stride, cbx4, cby4, cw4, ch4, lut_vals[base + 32], lut_vals[base + 48], 2);
    av1_mask_edges_chroma(f, cby4 & (31 >> ss_ver), cbx4 & (31 >> ss_hor), cw4, ch4, skip, uvtx, auv, luv, ss_hor, ss_ver);
}

fn av1_create_lf_mask_inter(
    f:         Av1Filter&,
    lf_lvl:    u8[:],
    b4_stride: i64,
    lut_vals:  const u8[:],
    seg_id:    i32,
    ref_slot:  i32,
    is_global: i32,
    bx4:       i32,
    by4:       i32,
    iw4:       i32,
    ih4:       i32,
    bw4:       i32,
    bh4:       i32,
    skip:      bool,
    max_ytx:   i32,
    tm0:       u16,
    tm1:       u16,
    uvtx:      i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    ay:        u8[:],
    ly:        u8[:],
    auv:       u8[:],
    luv:       u8[:],
) {
    var txa: u8[4096] = [0; 4096];
    av1_create_lf_mask_inter_buf(f, txa[..], lf_lvl, b4_stride, lut_vals, seg_id, ref_slot, is_global, bx4, by4, iw4, ih4, bw4, bh4, skip, max_ytx, tm0, tm1, uvtx, ss_hor, ss_ver, has_uv, ay, ly, auv, luv);
}

fn av1_loop_filter_sb_cell(
    dst:   u8[:],
    off:   i64,
    sa:    i64,
    sb:    i64,
    m1:    u32,
    m2:    u32,
    xy:    u32,
    lvl:   const u8[:],
    loff:  i64,
    b4_sb: i64,
    lut:   const Av1FilterLUT&,
    is_uv: bool,
) {
    var l: i32 = lvl[loff];
    if l == 0 { l = lvl[loff - 4 * b4_sb]; }
    if l == 0 { return; }
    let wd: i32 = if is_uv {
        if (m1 & xy) != 0 { 6 } else { 4 }
    } else if (m2 & xy) != 0 {
        16
    } else if (m1 & xy) != 0 {
        8
    } else {
        4
    };
    av1_loop_filter_edge(dst, off, sa, sb, lut.e[l], lut.i[l], l >> 4, wd);
}

fn av1_loop_filter_sb_line(
    dst:     u8[:],
    dst_off: i64,
    sa:      i64,
    sb:      i64,
    m0:      u32,
    m1:      u32,
    m2:      u32,
    lvl:     const u8[:],
    lvl_off: i64,
    b4_sa:   i64,
    b4_sb:   i64,
    lut:     const Av1FilterLUT&,
    is_uv:   bool,
) {
    let vm = m0 | m1 | m2;
    var off = dst_off;
    var loff = lvl_off;
    var xy: u32 = 1;
    var rem = vm;
    while rem != 0 {
        if (vm & xy) != 0 {
            av1_loop_filter_sb_cell(dst, off, sa, sb, m1, m2, xy, lvl, loff, b4_sb, lut, is_uv);
        }
        rem &= ~xy;
        xy <<= 1;
        off += 4 * sa;
        loff += 4 * b4_sa;
    }
}

fn av1_fix_tile_axis_y(f: Av1Filter&, hv: i32, cr: i32, p0: i32, p1: i32, tx_arr: const u8[:], tx_off: i64) {
    for pos in p0..p1 {
        let sidx:  i32 = if pos >= 16 { 1 } else { 0 };
        let smask: u16 = 1 << ((pos & 15) as! u32);
        let t2:    i32 = if (f.filter_y[av1_fy_idx(hv, cr, 2, sidx)] & smask) != 0 { 2 } else { 0 };
        let t1:    i32 = if (f.filter_y[av1_fy_idx(hv, cr, 1, sidx)] & smask) != 0 { 1 } else { 0 };
        for t in 0..3 { f.filter_y[av1_fy_idx(hv, cr, t as! i32, sidx)] &= ~smask; }
        let ntx = av1_imin(t2 + t1, tx_arr[tx_off + pos - p0]);
        f.filter_y[av1_fy_idx(hv, cr, ntx, sidx)] |= smask;
    }
}

fn av1_fix_tile_axis_uv(f: Av1Filter&, hv: i32, cr: i32, p0: i32, p1: i32, lim: i32, tx_arr: const u8[:], tx_off: i64) {
    for pos in p0..p1 {
        let sidx:  i32 = if pos >= lim { 1 } else { 0 };
        let smask: u16 = 1 << ((pos - sidx * lim) as! u32);
        let t1:    i32 = if (f.filter_uv[av1_fuv_idx(hv, cr, 1, sidx)] & smask) != 0 { 1 } else { 0 };
        f.filter_uv[av1_fuv_idx(hv, cr, 0, sidx)] &= ~smask;
        f.filter_uv[av1_fuv_idx(hv, cr, 1, sidx)] &= ~smask;
        let ntx = av1_imin(t1, tx_arr[tx_off + pos - p0]);
        f.filter_uv[av1_fuv_idx(hv, cr, ntx, sidx)] |= smask;
    }
}

fn av1_fix_tile_col_edge(f: Av1Filter&, bx4: i32, cbx4: i32, y_s: i32, y_e: i32, lpf_y: const u8[:], lpf_uv: const u8[:], lpf_off_y: i64, lpf_off_uv: i64, ss_ver: i32, has_uv: bool) {
    av1_fix_tile_axis_y(f, 0, bx4, y_s, y_e, lpf_y, lpf_off_y);
    if has_uv {
        av1_fix_tile_axis_uv(f, 0, cbx4, y_s >> ss_ver, (y_e + ss_ver) >> ss_ver, 16 >> ss_ver, lpf_uv, lpf_off_uv);
    }
}

fn av1_fix_tile_row_edge(f: Av1Filter&, by4: i32, cby4: i32, w4: i32, tx_y: const u8[:], tx_uv: const u8[:], tx_off: i64, tx_uv_off: i64, ss_hor: i32, has_uv: bool) {
    av1_fix_tile_axis_y(f, 1, by4, 0, w4, tx_y, tx_off);
    if has_uv {
        av1_fix_tile_axis_uv(f, 1, cby4, 0, (w4 + ss_hor) >> ss_hor, 16 >> ss_hor, tx_uv, tx_uv_off);
    }
}

fn av1_lf_span_mask(n: i32) -> u32 {
    let k = av1_iclip(n, 0, 32) as! u32;
    return (((1 as! u64) << k) - 1) as! u32;
}

fn av1_lf_filter_sb_cols_y(dst: u8[:], y_stride: i64, lvl: const u8[:], b4_stride: i64, f: const Av1Filter&, lut: const Av1FilterLUT&, sb_x: i32, sb_y: i32, w4: i32, endy4: i32) {
    let base_y4 = sb_y * 32;
    let base_x4 = sb_x * 32;
    let emask = av1_lf_span_mask(endy4);
    for x in 0..w4 {
        if sb_x == 0 && x == 0 { continue; }
        let m0: u32 = (f.filter_y[av1_fy_idx(0, x, 0, 0)] | (if endy4 > 16 { (f.filter_y[av1_fy_idx(0, x, 0, 1)] as! u32) << 16 } else { 0 })) & emask;
        let m1: u32 = (f.filter_y[av1_fy_idx(0, x, 1, 0)] | (if endy4 > 16 { (f.filter_y[av1_fy_idx(0, x, 1, 1)] as! u32) << 16 } else { 0 })) & emask;
        let m2: u32 = (f.filter_y[av1_fy_idx(0, x, 2, 0)] | (if endy4 > 16 { (f.filter_y[av1_fy_idx(0, x, 2, 1)] as! u32) << 16 } else { 0 })) & emask;
        let doff = (base_y4 * 4) * y_stride + (base_x4 + x) * 4;
        let loff = (base_y4 * b4_stride + base_x4 + x) * 4;
        av1_loop_filter_sb_line(dst, doff, y_stride, 1, m0, m1, m2, lvl, loff, b4_stride, 1, lut, false);
    }
}

fn av1_lf_filter_sb_rows_y(dst: u8[:], y_stride: i64, lvl: const u8[:], b4_stride: i64, f: const Av1Filter&, lut: const Av1FilterLUT&, sb_x: i32, sb_y: i32, w4: i32, endy4: i32) {
    let base_y4 = sb_y * 32;
    let base_x4 = sb_x * 32;
    let wmask = av1_lf_span_mask(w4);
    for y in 0..endy4 {
        if sb_y == 0 && y == 0 { continue; }
        let m0: u32 = (f.filter_y[av1_fy_idx(1, y, 0, 0)] | ((f.filter_y[av1_fy_idx(1, y, 0, 1)] as! u32) << 16)) & wmask;
        let m1: u32 = (f.filter_y[av1_fy_idx(1, y, 1, 0)] | ((f.filter_y[av1_fy_idx(1, y, 1, 1)] as! u32) << 16)) & wmask;
        let m2: u32 = (f.filter_y[av1_fy_idx(1, y, 2, 0)] | ((f.filter_y[av1_fy_idx(1, y, 2, 1)] as! u32) << 16)) & wmask;
        let doff = ((base_y4 + y) * 4) * y_stride + base_x4 * 4;
        let loff = ((base_y4 + y) * b4_stride + base_x4) * 4 + 1;
        av1_loop_filter_sb_line(dst, doff, 1, y_stride, m0, m1, m2, lvl, loff, 1, b4_stride, lut, false);
    }
}

fn av1_lf_filter_sb_uv_cols(u: u8[:], v: u8[:], uv_stride: i64, lvl: const u8[:], b4_stride: i64, f: const Av1Filter&, lut: const Av1FilterLUT&, sb_x: i32, base_cx4: i32, base_cy4: i32, cw4: i32, cy_end: i32, ss_ver: i32) {
    let sh: u32 = (16 >> ss_ver) as! u32;
    let hi = cy_end > (16 >> ss_ver);
    let emask = av1_lf_span_mask(cy_end);
    for x in 0..cw4 {
        if sb_x == 0 && x == 0 { continue; }
        let m0: u32 = (f.filter_uv[av1_fuv_idx(0, x, 0, 0)] | (if hi { (f.filter_uv[av1_fuv_idx(0, x, 0, 1)] as! u32) << sh } else { 0 })) & emask;
        let m1: u32 = (f.filter_uv[av1_fuv_idx(0, x, 1, 0)] | (if hi { (f.filter_uv[av1_fuv_idx(0, x, 1, 1)] as! u32) << sh } else { 0 })) & emask;
        let doff = (base_cy4 * 4) * uv_stride + (base_cx4 + x) * 4;
        let loff = (base_cy4 * b4_stride + base_cx4 + x) * 4;
        av1_loop_filter_sb_line(u, doff, uv_stride, 1, m0, m1, 0, lvl, loff + 2, b4_stride, 1, lut, true);
        av1_loop_filter_sb_line(v, doff, uv_stride, 1, m0, m1, 0, lvl, loff + 3, b4_stride, 1, lut, true);
    }
}

fn av1_lf_filter_sb_uv_rows(u: u8[:], v: u8[:], uv_stride: i64, lvl: const u8[:], b4_stride: i64, f: const Av1Filter&, lut: const Av1FilterLUT&, sb_y: i32, base_cx4: i32, base_cy4: i32, cw4: i32, cy_end: i32, ss_hor: i32) {
    let sh: u32 = (16 >> ss_hor) as! u32;
    let wmask = av1_lf_span_mask(cw4);
    for y in 0..cy_end {
        if sb_y == 0 && y == 0 { continue; }
        let m0: u32 = (f.filter_uv[av1_fuv_idx(1, y, 0, 0)] | ((f.filter_uv[av1_fuv_idx(1, y, 0, 1)] as! u32) << sh)) & wmask;
        let m1: u32 = (f.filter_uv[av1_fuv_idx(1, y, 1, 0)] | ((f.filter_uv[av1_fuv_idx(1, y, 1, 1)] as! u32) << sh)) & wmask;
        let doff = ((base_cy4 + y) * 4) * uv_stride + base_cx4 * 4;
        let loff = ((base_cy4 + y) * b4_stride + base_cx4) * 4;
        av1_loop_filter_sb_line(u, doff, 1, uv_stride, m0, m1, 0, lvl, loff + 2, 1, b4_stride, lut, true);
        av1_loop_filter_sb_line(v, doff, 1, uv_stride, m0, m1, 0, lvl, loff + 3, 1, b4_stride, lut, true);
    }
}

fn av1_lf_filter_sb_uv(
    u:         u8[:],
    v:         u8[:],
    uv_stride: i64,
    lvl:       const u8[:],
    b4_stride: i64,
    f:         const Av1Filter&,
    lut:       const Av1FilterLUT&,
    sb_x:      i32,
    sb_y:      i32,
    w4:        i32,
    endy4:     i32,
    ss_hor:    i32,
    ss_ver:    i32,
    is_rows:   bool,
) {
    let cw4 = (w4 + ss_hor) >> ss_hor;
    let cy_end = (endy4 + ss_ver) >> ss_ver;
    let base_cx4 = (sb_x * 32) >> ss_hor;
    let base_cy4 = (sb_y * 32) >> ss_ver;
    if !is_rows {
        av1_lf_filter_sb_uv_cols(u, v, uv_stride, lvl, b4_stride, f, lut, sb_x, base_cx4, base_cy4, cw4, cy_end, ss_ver);
    } else {
        av1_lf_filter_sb_uv_rows(u, v, uv_stride, lvl, b4_stride, f, lut, sb_y, base_cx4, base_cy4, cw4, cy_end, ss_hor);
    }
}

fn av1_loopfilter_frame(
    y:         u8[:],
    u:         u8[:],
    v:         u8[:],
    y_stride:  i64,
    uv_stride: i64,
    iw4:       i32,
    ih4:       i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    hdr:       const Av1FrameHeader&,
    lut:       const Av1FilterLUT&,
    masks:     const Av1Filter[:],
    lvl:       const u8[:],
    b4_stride: i64,
    sb128w:    i32,
    sb128h:    i32,
) {
    let lf_uv = has_uv && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0);
    for sby in 0..sb128h {
        let endy4 = av1_imin(32, ih4 - sby * 32);
        for sbx in 0..sb128w {
            let w4 = av1_imin(32, iw4 - sbx * 32);
            let f = masks[sby * sb128w + sbx];
            av1_lf_filter_sb_cols_y(y, y_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4);
            if lf_uv { av1_lf_filter_sb_uv(u, v, uv_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, ss_hor, ss_ver, false); }
        }
    }
    for sby in 0..sb128h {
        let endy4 = av1_imin(32, ih4 - sby * 32);
        for sbx in 0..sb128w {
            let w4 = av1_imin(32, iw4 - sbx * 32);
            let f = masks[sby * sb128w + sbx];
            av1_lf_filter_sb_rows_y(y, y_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4);
            if lf_uv { av1_lf_filter_sb_uv(u, v, uv_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, ss_hor, ss_ver, true); }
        }
    }
}

fn av1_loop_filter_edge_u16(buf: u16[:], off: i64, sa: i64, sb: i64, e: i32, i: i32, h: i32, wd: i32, f_scale: i32, max_px: i32) {
    ktv_av1_loop_filter_edge_u16(buf, off, sa, sb, e, i, h, wd, f_scale, max_px);
}

fn av1_loop_filter_sb_cell_u16(
    dst:     u16[:],
    off:     i64,
    sa:      i64,
    sb:      i64,
    m1:      u32,
    m2:      u32,
    xy:      u32,
    lvl:     const u8[:],
    loff:    i64,
    b4_sb:   i64,
    lut:     const Av1FilterLUT&,
    is_uv:   bool,
    sh:      u32,
    f_scale: i32,
    max_px:  i32,
) {
    var l: i32 = lvl[loff];
    if l == 0 { l = lvl[loff - 4 * b4_sb]; }
    if l == 0 { return; }
    let wd: i32 = if is_uv {
        if (m1 & xy) != 0 { 6 } else { 4 }
    } else if (m2 & xy) != 0 {
        16
    } else if (m1 & xy) != 0 {
        8
    } else {
        4
    };
    let e = (lut.e[l] as! i32) << sh;
    let i = (lut.i[l] as! i32) << sh;
    let h = (l >> 4) << sh;
    av1_loop_filter_edge_u16(dst, off, sa, sb, e, i, h, wd, f_scale, max_px);
}

fn av1_loop_filter_sb_line_u16(
    dst:     u16[:],
    dst_off: i64,
    sa:      i64,
    sb:      i64,
    m0:      u32,
    m1:      u32,
    m2:      u32,
    lvl:     const u8[:],
    lvl_off: i64,
    b4_sa:   i64,
    b4_sb:   i64,
    lut:     const Av1FilterLUT&,
    is_uv:   bool,
    sh:      u32,
    f_scale: i32,
    max_px:  i32,
) {
    let vm = m0 | m1 | m2;
    var off = dst_off;
    var loff = lvl_off;
    var xy: u32 = 1;
    var rem = vm;
    while rem != 0 {
        if (vm & xy) != 0 {
            av1_loop_filter_sb_cell_u16(dst, off, sa, sb, m1, m2, xy, lvl, loff, b4_sb, lut, is_uv, sh, f_scale, max_px);
        }
        rem &= ~xy;
        xy <<= 1;
        off += 4 * sa;
        loff += 4 * b4_sa;
    }
}

fn av1_lf_filter_sb_cols_y_u16(dst: u16[:], y_stride: i64, lvl: const u8[:], b4_stride: i64, f: const Av1Filter&, lut: const Av1FilterLUT&, sb_x: i32, sb_y: i32, w4: i32, endy4: i32, sh: u32, f_scale: i32, max_px: i32) {
    let base_y4 = sb_y * 32;
    let base_x4 = sb_x * 32;
    let emask = av1_lf_span_mask(endy4);
    for x in 0..w4 {
        if sb_x == 0 && x == 0 { continue; }
        let m0: u32 = (f.filter_y[av1_fy_idx(0, x, 0, 0)] | (if endy4 > 16 { (f.filter_y[av1_fy_idx(0, x, 0, 1)] as! u32) << 16 } else { 0 })) & emask;
        let m1: u32 = (f.filter_y[av1_fy_idx(0, x, 1, 0)] | (if endy4 > 16 { (f.filter_y[av1_fy_idx(0, x, 1, 1)] as! u32) << 16 } else { 0 })) & emask;
        let m2: u32 = (f.filter_y[av1_fy_idx(0, x, 2, 0)] | (if endy4 > 16 { (f.filter_y[av1_fy_idx(0, x, 2, 1)] as! u32) << 16 } else { 0 })) & emask;
        let doff = (base_y4 * 4) * y_stride + (base_x4 + x) * 4;
        let loff = (base_y4 * b4_stride + base_x4 + x) * 4;
        av1_loop_filter_sb_line_u16(dst, doff, y_stride, 1, m0, m1, m2, lvl, loff, b4_stride, 1, lut, false, sh, f_scale, max_px);
    }
}

fn av1_lf_filter_sb_rows_y_u16(dst: u16[:], y_stride: i64, lvl: const u8[:], b4_stride: i64, f: const Av1Filter&, lut: const Av1FilterLUT&, sb_x: i32, sb_y: i32, w4: i32, endy4: i32, sh: u32, f_scale: i32, max_px: i32) {
    let base_y4 = sb_y * 32;
    let base_x4 = sb_x * 32;
    let wmask = av1_lf_span_mask(w4);
    for y in 0..endy4 {
        if sb_y == 0 && y == 0 { continue; }
        let m0: u32 = (f.filter_y[av1_fy_idx(1, y, 0, 0)] | ((f.filter_y[av1_fy_idx(1, y, 0, 1)] as! u32) << 16)) & wmask;
        let m1: u32 = (f.filter_y[av1_fy_idx(1, y, 1, 0)] | ((f.filter_y[av1_fy_idx(1, y, 1, 1)] as! u32) << 16)) & wmask;
        let m2: u32 = (f.filter_y[av1_fy_idx(1, y, 2, 0)] | ((f.filter_y[av1_fy_idx(1, y, 2, 1)] as! u32) << 16)) & wmask;
        let doff = ((base_y4 + y) * 4) * y_stride + base_x4 * 4;
        let loff = ((base_y4 + y) * b4_stride + base_x4) * 4 + 1;
        av1_loop_filter_sb_line_u16(dst, doff, 1, y_stride, m0, m1, m2, lvl, loff, 1, b4_stride, lut, false, sh, f_scale, max_px);
    }
}

fn av1_lf_filter_sb_uv_cols_u16(u: u16[:], v: u16[:], uv_stride: i64, lvl: const u8[:], b4_stride: i64, f: const Av1Filter&, lut: const Av1FilterLUT&, sb_x: i32, base_cx4: i32, base_cy4: i32, cw4: i32, cy_end: i32, ss_ver: i32, sh: u32, f_scale: i32, max_px: i32) {
    let fsh: u32 = (16 >> ss_ver) as! u32;
    let hi = cy_end > (16 >> ss_ver);
    let emask = av1_lf_span_mask(cy_end);
    for x in 0..cw4 {
        if sb_x == 0 && x == 0 { continue; }
        let m0: u32 = (f.filter_uv[av1_fuv_idx(0, x, 0, 0)] | (if hi { (f.filter_uv[av1_fuv_idx(0, x, 0, 1)] as! u32) << fsh } else { 0 })) & emask;
        let m1: u32 = (f.filter_uv[av1_fuv_idx(0, x, 1, 0)] | (if hi { (f.filter_uv[av1_fuv_idx(0, x, 1, 1)] as! u32) << fsh } else { 0 })) & emask;
        let doff = (base_cy4 * 4) * uv_stride + (base_cx4 + x) * 4;
        let loff = (base_cy4 * b4_stride + base_cx4 + x) * 4;
        av1_loop_filter_sb_line_u16(u, doff, uv_stride, 1, m0, m1, 0, lvl, loff + 2, b4_stride, 1, lut, true, sh, f_scale, max_px);
        av1_loop_filter_sb_line_u16(v, doff, uv_stride, 1, m0, m1, 0, lvl, loff + 3, b4_stride, 1, lut, true, sh, f_scale, max_px);
    }
}

fn av1_lf_filter_sb_uv_rows_u16(u: u16[:], v: u16[:], uv_stride: i64, lvl: const u8[:], b4_stride: i64, f: const Av1Filter&, lut: const Av1FilterLUT&, sb_y: i32, base_cx4: i32, base_cy4: i32, cw4: i32, cy_end: i32, ss_hor: i32, sh: u32, f_scale: i32, max_px: i32) {
    let fsh: u32 = (16 >> ss_hor) as! u32;
    let wmask = av1_lf_span_mask(cw4);
    for y in 0..cy_end {
        if sb_y == 0 && y == 0 { continue; }
        let m0: u32 = (f.filter_uv[av1_fuv_idx(1, y, 0, 0)] | ((f.filter_uv[av1_fuv_idx(1, y, 0, 1)] as! u32) << fsh)) & wmask;
        let m1: u32 = (f.filter_uv[av1_fuv_idx(1, y, 1, 0)] | ((f.filter_uv[av1_fuv_idx(1, y, 1, 1)] as! u32) << fsh)) & wmask;
        let doff = ((base_cy4 + y) * 4) * uv_stride + base_cx4 * 4;
        let loff = ((base_cy4 + y) * b4_stride + base_cx4) * 4;
        av1_loop_filter_sb_line_u16(u, doff, 1, uv_stride, m0, m1, 0, lvl, loff + 2, 1, b4_stride, lut, true, sh, f_scale, max_px);
        av1_loop_filter_sb_line_u16(v, doff, 1, uv_stride, m0, m1, 0, lvl, loff + 3, 1, b4_stride, lut, true, sh, f_scale, max_px);
    }
}

fn av1_lf_filter_sb_uv_u16(
    u:         u16[:],
    v:         u16[:],
    uv_stride: i64,
    lvl:       const u8[:],
    b4_stride: i64,
    f:         const Av1Filter&,
    lut:       const Av1FilterLUT&,
    sb_x:      i32,
    sb_y:      i32,
    w4:        i32,
    endy4:     i32,
    ss_hor:    i32,
    ss_ver:    i32,
    is_rows:   bool,
    sh:        u32,
    f_scale:   i32,
    max_px:    i32,
) {
    let cw4 = (w4 + ss_hor) >> ss_hor;
    let cy_end = (endy4 + ss_ver) >> ss_ver;
    let base_cx4 = (sb_x * 32) >> ss_hor;
    let base_cy4 = (sb_y * 32) >> ss_ver;
    if !is_rows {
        av1_lf_filter_sb_uv_cols_u16(u, v, uv_stride, lvl, b4_stride, f, lut, sb_x, base_cx4, base_cy4, cw4, cy_end, ss_ver, sh, f_scale, max_px);
    } else {
        av1_lf_filter_sb_uv_rows_u16(u, v, uv_stride, lvl, b4_stride, f, lut, sb_y, base_cx4, base_cy4, cw4, cy_end, ss_hor, sh, f_scale, max_px);
    }
}

fn av1_loopfilter_frame_u16(
    y:         u16[:],
    u:         u16[:],
    v:         u16[:],
    y_stride:  i64,
    uv_stride: i64,
    iw4:       i32,
    ih4:       i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    hdr:       const Av1FrameHeader&,
    lut:       const Av1FilterLUT&,
    masks:     const Av1Filter[:],
    lvl:       const u8[:],
    b4_stride: i64,
    sb128w:    i32,
    sb128h:    i32,
    bd:        i32,
) {
    let sh:      u32 = (bd - 8) as! u32;
    let f_scale: i32 = 1 << sh;
    let max_px:  i32 = (1 << (bd as! u32)) - 1;
    let lf_uv = has_uv && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0);
    for sby in 0..sb128h {
        let endy4 = av1_imin(32, ih4 - sby * 32);
        for sbx in 0..sb128w {
            let w4 = av1_imin(32, iw4 - sbx * 32);
            let f = masks[sby * sb128w + sbx];
            av1_lf_filter_sb_cols_y_u16(y, y_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, sh, f_scale, max_px);
            if lf_uv { av1_lf_filter_sb_uv_u16(u, v, uv_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, ss_hor, ss_ver, false, sh, f_scale, max_px); }
        }
    }
    for sby in 0..sb128h {
        let endy4 = av1_imin(32, ih4 - sby * 32);
        for sbx in 0..sb128w {
            let w4 = av1_imin(32, iw4 - sbx * 32);
            let f = masks[sby * sb128w + sbx];
            av1_lf_filter_sb_rows_y_u16(y, y_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, sh, f_scale, max_px);
            if lf_uv { av1_lf_filter_sb_uv_u16(u, v, uv_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, ss_hor, ss_ver, true, sh, f_scale, max_px); }
        }
    }
}

fn av1_cdef_find_dir(src: const u8[:], off: i64, stride: i64, variance: i32&) -> i32 {
    var out_v: i32[1] = [0];
    let d = ktv_av1_cdef_find_dir_u8(src, off, stride, out_v[..]);
    variance = out_v[0];
    return d;
}

checkfree inline fn av1_cdef_pack_one_sb(f: const Av1Filter&, cidx: u8[:], coff: i64, nsm: u16[:], noff: i64) {
    guard coff >= 0 && coff + 4 <= cidx.len && noff >= 0 && noff + 32 <= nsm.len else { return; }
    for k in 4 { cidx[coff + k] = f.cdef_idx[k] as! u8; }
    for k in 32 { nsm[noff + k] = f.noskip_mask[k]; }
}

checkfree fn av1_cdef_pack_masks(masks: const Av1Filter[:], sb128w: i32, sb128h: i32, cidx: u8[:], nsm: u16[:]) {
    let nsb = (sb128w as! i64) * sb128h;
    let lim = if masks.len < nsb { masks.len } else { nsb };
    for i in 0..lim {
        guard i < masks.len else { break; }
        av1_cdef_pack_one_sb(masks[i], cidx, i * 4, nsm, i * 32);
    }
}

fn av1_cdef_frame_with_bufs(
    y:         u8[:],
    u:         u8[:],
    v:         u8[:],
    pre_y:     const u8[:],
    pre_u:     const u8[:],
    pre_v:     const u8[:],
    y_stride:  i64,
    uv_stride: i64,
    pw:        i32,
    ph:        i32,
    iw4:       i32,
    ih4:       i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    hdr:       const Av1FrameHeader&,
    masks:     const Av1Filter[:],
    sb128w:    i32,
    cidx_buf:  u8[>..]&,
    nsm_buf:   u16[>..]&,
) {
    let sb128h: i32 = (ih4 + 31) >> 5;
    let nsb = (sb128w as! i64) * sb128h;
    guard nsb > 0 && masks.len >= nsb else { return; }
    if cidx_buf.len < nsb * 4 { cidx_buf.resize(nsb * 4, 255); }
    if nsm_buf.len < nsb * 32 { nsm_buf.resize(nsb * 32, 0); }
    av1_cdef_pack_masks(masks, sb128w, sb128h, cidx_buf[..], nsm_buf[..]);
    ktv_av1_cdef_frame_u8(
        y, u, v, pre_y, pre_u, pre_v, y_stride, uv_stride,
        pw, ph, iw4, ih4, ss_hor, ss_ver, if has_uv { 1 } else { 0 },
        hdr.cdef.damping, hdr.cdef.y_strength[..], hdr.cdef.uv_strength[..],
        cidx_buf[0..(nsb * 4)], nsm_buf[0..(nsb * 32)], sb128w, sb128h,
    );
}

fn av1_cdef_frame(
    y:         u8[:],
    u:         u8[:],
    v:         u8[:],
    pre_y:     const u8[:],
    pre_u:     const u8[:],
    pre_v:     const u8[:],
    y_stride:  i64,
    uv_stride: i64,
    pw:        i32,
    ph:        i32,
    iw4:       i32,
    ih4:       i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    hdr:       const Av1FrameHeader&,
    masks:     const Av1Filter[:],
    sb128w:    i32,
) {
    var cidx_buf: u8[>..]  = [];
    var nsm_buf:  u16[>..] = [];
    av1_cdef_frame_with_bufs(
        y, u, v, pre_y, pre_u, pre_v, y_stride, uv_stride,
        pw, ph, iw4, ih4, ss_hor, ss_ver, has_uv, hdr, masks, sb128w, cidx_buf, nsm_buf,
    );
}

fn av1_cdef_frame_u16_with_bufs(
    y:         u16[:],
    u:         u16[:],
    v:         u16[:],
    pre_y:     const u16[:],
    pre_u:     const u16[:],
    pre_v:     const u16[:],
    y_stride:  i64,
    uv_stride: i64,
    pw:        i32,
    ph:        i32,
    iw4:       i32,
    ih4:       i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    hdr:       const Av1FrameHeader&,
    masks:     const Av1Filter[:],
    sb128w:    i32,
    bd:        i32,
    cidx_buf:  u8[>..]&,
    nsm_buf:   u16[>..]&,
) {
    let sb128h: i32 = (ih4 + 31) >> 5;
    let nsb = (sb128w as! i64) * sb128h;
    guard nsb > 0 && masks.len >= nsb else { return; }
    if cidx_buf.len < nsb * 4 { cidx_buf.resize(nsb * 4, 255); }
    if nsm_buf.len < nsb * 32 { nsm_buf.resize(nsb * 32, 0); }
    av1_cdef_pack_masks(masks, sb128w, sb128h, cidx_buf[..], nsm_buf[..]);
    ktv_av1_cdef_frame_u16(
        y, u, v, pre_y, pre_u, pre_v, y_stride, uv_stride,
        pw, ph, iw4, ih4, ss_hor, ss_ver, if has_uv { 1 } else { 0 },
        hdr.cdef.damping, hdr.cdef.y_strength[..], hdr.cdef.uv_strength[..],
        cidx_buf[0..(nsb * 4)], nsm_buf[0..(nsb * 32)], sb128w, sb128h, bd,
    );
}

fn av1_cdef_frame_u16(
    y:         u16[:],
    u:         u16[:],
    v:         u16[:],
    pre_y:     const u16[:],
    pre_u:     const u16[:],
    pre_v:     const u16[:],
    y_stride:  i64,
    uv_stride: i64,
    pw:        i32,
    ph:        i32,
    iw4:       i32,
    ih4:       i32,
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    hdr:       const Av1FrameHeader&,
    masks:     const Av1Filter[:],
    sb128w:    i32,
    bd:        i32,
) {
    var cidx_buf: u8[>..]  = [];
    var nsm_buf:  u16[>..] = [];
    av1_cdef_frame_u16_with_bufs(
        y, u, v, pre_y, pre_u, pre_v, y_stride, uv_stride,
        pw, ph, iw4, ih4, ss_hor, ss_ver, has_uv, hdr, masks, sb128w, bd, cidx_buf, nsm_buf,
    );
}

fn av1_lr_padding(
    tmp:      u8[:],
    pre_lr:   const u8[:],
    post_lf:  const u8[:],
    stride:   i64,
    x0:       i32,
    y0:       i32,
    unit_w:   i32,
    stripe_h: i32,
    pw:       i32,
    ph:       i32,
    has_top:  bool,
    has_bot:  bool,
) {
    let ht: i32 = if has_top { 1 } else { 0 };
    let hb: i32 = if has_bot { 1 } else { 0 };
    ktv_av1_lr_pad_u8(tmp, pre_lr, post_lf, stride, x0, y0, unit_w, stripe_h, pw, ph, ht, hb);
}

root struct Av1LrScratch {
    tmp:   u8[>..]  = [],
    tmp16: u16[>..] = [],
    hor:   u16[>..] = [],
    sumsq: i32[>..] = [],
    sum:   i32[>..] = [],
    d0:    i32[>..] = [],
    d1:    i32[>..] = [],
}

fn av1_lr_scratch_init(sc: Av1LrScratch&) {
    if sc.tmp.len >= 70 * AV1_LR_STRIDE && sc.tmp16.len >= 70 * AV1_LR_STRIDE { return; }
    sc.tmp.resize(70 * AV1_LR_STRIDE, 0);
    sc.tmp16.resize(70 * AV1_LR_STRIDE, 0);
    sc.hor.resize(70 * AV1_LR_STRIDE, 0);
    sc.sumsq.resize(68 * AV1_LR_STRIDE, 0);
    sc.sum.resize(68 * AV1_LR_STRIDE, 0);
    sc.d0.resize(64 * AV1_LR_STRIDE, 0);
    sc.d1.resize(64 * AV1_LR_STRIDE, 0);
}

fn av1_lr_wiener(sc: Av1LrScratch&, dst: u8[:], stride: i64, x0: i32, y0: i32, uw: i32, sh: i32, p: const Av1LrExecParams&) {
    ktv_av1_lr_wiener_u8(dst, stride, sc.tmp[..], sc.hor[..], x0, y0, uw, sh, p.fh[..], p.fv[..]);
}

fn av1_lr_sgr_apply(sc: Av1LrScratch&, dst: u8[:], stride: i64, x0: i32, y0: i32, uw: i32, sh: i32, p: const Av1LrExecParams&) {
    ktv_av1_lr_sgr_u8(dst, stride, sc.tmp[..], sc.sumsq[..], sc.sum[..], sc.d0[..], sc.d1[..], x0, y0, uw, sh, p.s0, p.s1, p.w0, p.w1);
}

fn av1_lr_build_params(u: const Av1LrUnit&) -> Av1LrExecParams {
    var p = Av1LrExecParams {};
    if u.rest_type == 2 {
        p.mode = 0;
        for k in 0..3 {
            p.fh[k] = u.filter_h[k]; p.fh[6 - k] = u.filter_h[k];
            p.fv[k] = u.filter_v[k]; p.fv[6 - k] = u.filter_v[k];
        }
        p.fh[3] = -(p.fh[0] + p.fh[1] + p.fh[2]) * 2;
        p.fv[3] = 128 - (p.fv[0] + p.fv[1] + p.fv[2]) * 2;
        return p;
    }
    let idx = (u.rest_type as! i32) - 3;
    p.s0 = AV1_SGR_PARAMS[idx * 2];
    p.s1 = AV1_SGR_PARAMS[idx * 2 + 1];
    p.w0 = u.sgr_weights[0];
    p.w1 = (128 - ((u.sgr_weights[0] as! i32) + u.sgr_weights[1])) as! i16;
    p.mode = (if p.s0 != 0 { 1 } else { 0 }) + (if p.s1 != 0 { 2 } else { 0 });
    return p;
}

fn av1_lr_stripe(
    sc:      Av1LrScratch&,
    dst:     u8[:],
    pre_lr:  const u8[:],
    post_lf: const u8[:],
    stride:  i64,
    x0:      i32,
    y0_in:   i32,
    unit_w:  i32,
    row_h:   i32,
    pw:      i32,
    ph:      i32,
    ss_ver:  i32,
    lr_u:    const Av1LrUnit&,
) {
    if lr_u.rest_type == 0 { return; }
    let p = av1_lr_build_params(lr_u);
    var cy = y0_in;
    let first_h: i32 = (if cy == 0 { 56 } else { 64 }) >> (ss_ver as! u32);
    var sh = av1_imin(first_h, row_h - cy);
    while sh > 0 && cy + sh <= row_h {
        let has_top = cy > 0;
        let has_bot = cy + sh < ph;
        av1_lr_padding(sc.tmp, pre_lr, post_lf, stride, x0, cy, unit_w, sh, pw, ph, has_top, has_bot);
        if p.mode == 0 {
            av1_lr_wiener(sc, dst, stride, x0, cy, unit_w, sh, p);
        } else {
            av1_lr_sgr_apply(sc, dst, stride, x0, cy, unit_w, sh, p);
        }
        cy += sh;
        let next_h: i32 = 64 >> (ss_ver as! u32);
        sh = av1_imin(next_h, row_h - cy);
    }
}

fn av1_lr_sbrow_plane(
    sc:        Av1LrScratch&,
    dst:       u8[:],
    pre_lr:    const u8[:],
    post_lf:   const u8[:],
    stride:    i64,
    y0:        i32,
    pw:        i32,
    ph:        i32,
    row_h:     i32,
    plane:     i32,
    ss_hor:    i32,
    ss_ver:    i32,
    unit_log2: i32,
    sr_sb128w: i32,
    lr_masks:  const Av1Restoration[:],
) {
    let unit_size: i32 = 1 << (unit_log2 as! u32);
    let max_unit = unit_size + (unit_size >> 1);
    let row_y = y0 + (if y0 != 0 { 8 >> (ss_ver as! u32) } else { 0 });
    var ay = row_y & ~(unit_size - 1);
    if ay != 0 && ay + (unit_size >> 1) > ph { ay -= unit_size; }
    ay <<= (ss_ver as! u32);
    let sb_base = (ay >> 7) * sr_sb128w;
    let u_row = ((ay >> 6) & 1) << 1;
    let sh_hor: u32 = (7 - ss_hor) as! u32;
    let sh_col: u32 = (6 - ss_hor) as! u32;
    var x: i32 = 0;
    while x + max_unit <= pw {
        let u_idx = u_row + ((x >> sh_col) & 1);
        let lr_u = lr_masks[sb_base + (x >> sh_hor)].lr[plane * 4 + u_idx];
        av1_lr_stripe(sc, dst, pre_lr, post_lf, stride, x, y0, unit_size, row_h, pw, ph, ss_ver, lr_u);
        x += unit_size;
    }
    if x < pw {
        let u_idx = u_row + ((x >> sh_col) & 1);
        let lr_u = lr_masks[sb_base + (x >> sh_hor)].lr[plane * 4 + u_idx];
        av1_lr_stripe(sc, dst, pre_lr, post_lf, stride, x, y0, pw - x, row_h, pw, ph, ss_ver, lr_u);
    }
}

fn av1_lr_frame(
    sc:        Av1LrScratch&,
    dst_p:     u8[:],
    pre_p:     const u8[:],
    post_lf_p: const u8[:],
    stride:    i64,
    pw:        i32,
    ph:        i32,
    plane:     i32,
    ss_hor:    i32,
    ss_ver:    i32,
    sb128:     bool,
    hdr:       const Av1FrameHeader&,
    sr_sb128w: i32,
    sr_sbh:    i32,
    lr_masks:  const Av1Restoration[:],
) {
    if hdr.lr.rest_type[plane] == 0 { return; }
    let sb_shift: u32 = if sb128 { 7 } else { 6 };
    let ulog2 = hdr.lr.unit_size[if plane != 0 { 1 } else { 0 }];
    for sby in 0..sr_sbh {
        let off_y:    i32 = (if sby > 0 { 8 } else { 0 }) >> (ss_ver as! u32);
        let not_last: i32 = if sby + 1 < sr_sbh { 1 } else { 0 };
        let next_y:   i32 = ((sby + 1) << sb_shift) >> (ss_ver as! u32);
        let row_h = av1_imin(next_y - not_last * (8 >> (ss_ver as! u32)), ph);
        let y_stripe: i32 = ((sby << sb_shift) >> (ss_ver as! u32)) - off_y;
        av1_lr_sbrow_plane(sc, dst_p, pre_p, post_lf_p, stride, y_stripe, pw, ph, row_h, plane, ss_hor, ss_ver, ulog2, sr_sb128w, lr_masks);
    }
}

fn av1_lr_padding_u16(
    tmp:      u16[:],
    pre_lr:   const u16[:],
    post_lf:  const u16[:],
    stride:   i64,
    x0:       i32,
    y0:       i32,
    unit_w:   i32,
    stripe_h: i32,
    pw:       i32,
    ph:       i32,
    has_top:  bool,
    has_bot:  bool,
) {
    let ht: i32 = if has_top { 1 } else { 0 };
    let hb: i32 = if has_bot { 1 } else { 0 };
    ktv_av1_lr_pad_u16(tmp, pre_lr, post_lf, stride, x0, y0, unit_w, stripe_h, pw, ph, ht, hb);
}

fn av1_lr_wiener_u16(sc: Av1LrScratch&, dst: u16[:], stride: i64, x0: i32, y0: i32, uw: i32, sh: i32, p: const Av1LrExecParams&, bd: i32, max_px: i32) {
    let _ = max_px;
    ktv_av1_lr_wiener_u16(dst, stride, sc.tmp16[..], sc.hor[..], x0, y0, uw, sh, p.fh[..], p.fv[..], bd);
}

fn av1_lr_sgr_apply_u16(sc: Av1LrScratch&, dst: u16[:], stride: i64, x0: i32, y0: i32, uw: i32, sh: i32, p: const Av1LrExecParams&, bd: i32, max_px: i32) {
    let _ = max_px;
    ktv_av1_lr_sgr_u16(dst, stride, sc.tmp16[..], sc.sumsq[..], sc.sum[..], sc.d0[..], sc.d1[..], x0, y0, uw, sh, p.s0, p.s1, p.w0, p.w1, bd);
}

fn av1_lr_stripe_u16(
    sc:      Av1LrScratch&,
    dst:     u16[:],
    pre_lr:  const u16[:],
    post_lf: const u16[:],
    stride:  i64,
    x0:      i32,
    y0_in:   i32,
    unit_w:  i32,
    row_h:   i32,
    pw:      i32,
    ph:      i32,
    ss_ver:  i32,
    lr_u:    const Av1LrUnit&,
    bd:      i32,
    max_px:  i32,
) {
    if lr_u.rest_type == 0 { return; }
    let p = av1_lr_build_params(lr_u);
    var cy = y0_in;
    let first_h: i32 = (if cy == 0 { 56 } else { 64 }) >> (ss_ver as! u32);
    var sh = av1_imin(first_h, row_h - cy);
    while sh > 0 && cy + sh <= row_h {
        let has_top = cy > 0;
        let has_bot = cy + sh < ph;
        av1_lr_padding_u16(sc.tmp16, pre_lr, post_lf, stride, x0, cy, unit_w, sh, pw, ph, has_top, has_bot);
        if p.mode == 0 {
            av1_lr_wiener_u16(sc, dst, stride, x0, cy, unit_w, sh, p, bd, max_px);
        } else {
            av1_lr_sgr_apply_u16(sc, dst, stride, x0, cy, unit_w, sh, p, bd, max_px);
        }
        cy += sh;
        let next_h: i32 = 64 >> (ss_ver as! u32);
        sh = av1_imin(next_h, row_h - cy);
    }
}

fn av1_lr_sbrow_plane_u16(
    sc:        Av1LrScratch&,
    dst:       u16[:],
    pre_lr:    const u16[:],
    post_lf:   const u16[:],
    stride:    i64,
    y0:        i32,
    pw:        i32,
    ph:        i32,
    row_h:     i32,
    plane:     i32,
    ss_hor:    i32,
    ss_ver:    i32,
    unit_log2: i32,
    sr_sb128w: i32,
    lr_masks:  const Av1Restoration[:],
    bd:        i32,
    max_px:    i32,
) {
    let unit_size: i32 = 1 << (unit_log2 as! u32);
    let max_unit = unit_size + (unit_size >> 1);
    let row_y = y0 + (if y0 != 0 { 8 >> (ss_ver as! u32) } else { 0 });
    var ay = row_y & ~(unit_size - 1);
    if ay != 0 && ay + (unit_size >> 1) > ph { ay -= unit_size; }
    ay <<= (ss_ver as! u32);
    let sb_base = (ay >> 7) * sr_sb128w;
    let u_row = ((ay >> 6) & 1) << 1;
    let sh_hor: u32 = (7 - ss_hor) as! u32;
    let sh_col: u32 = (6 - ss_hor) as! u32;
    var x: i32 = 0;
    while x + max_unit <= pw {
        let u_idx = u_row + ((x >> sh_col) & 1);
        let lr_u = lr_masks[sb_base + (x >> sh_hor)].lr[plane * 4 + u_idx];
        av1_lr_stripe_u16(sc, dst, pre_lr, post_lf, stride, x, y0, unit_size, row_h, pw, ph, ss_ver, lr_u, bd, max_px);
        x += unit_size;
    }
    if x < pw {
        let u_idx = u_row + ((x >> sh_col) & 1);
        let lr_u = lr_masks[sb_base + (x >> sh_hor)].lr[plane * 4 + u_idx];
        av1_lr_stripe_u16(sc, dst, pre_lr, post_lf, stride, x, y0, pw - x, row_h, pw, ph, ss_ver, lr_u, bd, max_px);
    }
}

fn av1_lr_frame_u16(
    sc:        Av1LrScratch&,
    dst_p:     u16[:],
    pre_p:     const u16[:],
    post_lf_p: const u16[:],
    stride:    i64,
    pw:        i32,
    ph:        i32,
    plane:     i32,
    ss_hor:    i32,
    ss_ver:    i32,
    sb128:     bool,
    hdr:       const Av1FrameHeader&,
    sr_sb128w: i32,
    sr_sbh:    i32,
    lr_masks:  const Av1Restoration[:],
    bd:        i32,
) {
    if hdr.lr.rest_type[plane] == 0 { return; }
    let max_px:   i32 = (1 << (bd as! u32)) - 1;
    let sb_shift: u32 = if sb128 { 7 } else { 6 };
    let ulog2 = hdr.lr.unit_size[if plane != 0 { 1 } else { 0 }];
    for sby in 0..sr_sbh {
        let off_y:    i32 = (if sby > 0 { 8 } else { 0 }) >> (ss_ver as! u32);
        let not_last: i32 = if sby + 1 < sr_sbh { 1 } else { 0 };
        let next_y:   i32 = ((sby + 1) << sb_shift) >> (ss_ver as! u32);
        let row_h = av1_imin(next_y - not_last * (8 >> (ss_ver as! u32)), ph);
        let y_stripe: i32 = ((sby << sb_shift) >> (ss_ver as! u32)) - off_y;
        av1_lr_sbrow_plane_u16(sc, dst_p, pre_p, post_lf_p, stride, y_stripe, pw, ph, row_h, plane, ss_hor, ss_ver, ulog2, sr_sb128w, lr_masks, bd, max_px);
    }
}

fn av1_superres_params(in_w: i32, out_w: i32) -> i32, i32 {
    let step = ((in_w << 14) + (out_w >> 1)) / out_w;
    let err = out_w * step - (in_w << 14);
    let x0 = ((-((out_w - in_w) << 13) + (out_w >> 1)) / out_w + 128 - (err / 2)) & 0x3fff;
    return step, x0;
}

fn av1_superres_frame_plane(dst: u8[:], dst_stride: i64, src: const u8[:], src_stride: i64, dst_w: i32, src_w: i32, h: i32) {
    let dx, mx0 = av1_superres_params(src_w, dst_w);
    av1_superres_resize(dst, 0, dst_stride, src, 0, src_stride, dst_w, h, src_w, dx, mx0);
}

fn av1_superres_frame_plane_u16(
    dst:        u16[:],
    dst_stride: i64,
    src:        const u16[:],
    src_stride: i64,
    dst_w:      i32,
    src_w:      i32,
    h:          i32,
    bd:         i32,
) {
    let dx, mx0 = av1_superres_params(src_w, dst_w);
    av1_superres_resize_u16(dst, 0, dst_stride, src, 0, src_stride, dst_w, h, src_w, dx, mx0, bd);
}
