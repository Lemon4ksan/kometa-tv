// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 in-loop deblocking (4/6/8/14-tap + masks), CDEF, Loop Restoration (Wiener/SGR), and SuperRes.
namespace kometa_video;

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
            lim = imin(lim, 9 - sharpness);
        }
        lim = imax(lim, 1);
        lut.i[lvl_i] = lim as! u8;
        lut.e[lvl_i] = (2 * ((lvl_i as! i32) + 2) + lim) as! u8;
    }
}

fn av1_lf_filter4_tap(buf: u8[:], off: i64, step: i64, hev_thr: i32) {
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let hev = iabs(p1 - p0) > hev_thr || iabs(q1 - q0) > hev_thr;
    var f: i32 = if hev { iclip(p1 - q1, -128, 127) } else { 0 };
    f = iclip(3 * (q0 - p0) + f, -128, 127);
    let f1 = imin(f + 4, 127) >> 3;
    let f2 = imin(f + 3, 127) >> 3;
    buf[off - step] = clamp_u8(p0 + f2);
    buf[off] = clamp_u8(q0 - f1);
    if !hev {
        let fo = (f1 + 1) >> 1;
        buf[off - 2 * step] = clamp_u8(p1 + fo);
        buf[off + step] = clamp_u8(q1 - fo);
    }
}

fn av1_lf_filter6_wide(buf: u8[:], off: i64, step: i64) {
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    buf[off - 2 * step] = ((3 * p2 + 2 * p1 + 2 * p0 + q0 + 4) >> 3) as! u8;
    buf[off - step] = ((p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + 4) >> 3) as! u8;
    buf[off] = ((p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + 4) >> 3) as! u8;
    buf[off + step] = ((p0 + 2 * q0 + 2 * q1 + 3 * q2 + 4) >> 3) as! u8;
}

fn av1_lf_filter8_wide(buf: u8[:], off: i64, step: i64) {
    let p3: i32 = buf[off - 4 * step];
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    let q3: i32 = buf[off + 3 * step];
    buf[off - 3 * step] = ((3 * p3 + 2 * p2 + p1 + p0 + q0 + 4) >> 3) as! u8;
    buf[off - 2 * step] = ((2 * p3 + p2 + 2 * p1 + p0 + q0 + q1 + 4) >> 3) as! u8;
    buf[off - step] = ((p3 + p2 + p1 + 2 * p0 + q0 + q1 + q2 + 4) >> 3) as! u8;
    buf[off] = ((p2 + p1 + p0 + 2 * q0 + q1 + q2 + q3 + 4) >> 3) as! u8;
    buf[off + step] = ((p1 + p0 + q0 + 2 * q1 + q2 + 2 * q3 + 4) >> 3) as! u8;
    buf[off + 2 * step] = ((p0 + q0 + q1 + 2 * q2 + 3 * q3 + 4) >> 3) as! u8;
}

fn av1_lf_filter14_wide(buf: u8[:], off: i64, step: i64) {
    let p6: i32 = buf[off - 7 * step]; let p5: i32 = buf[off - 6 * step];
    let p4: i32 = buf[off - 5 * step]; let p3: i32 = buf[off - 4 * step];
    let p2: i32 = buf[off - 3 * step]; let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];     let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];     let q2: i32 = buf[off + 2 * step];
    let q3: i32 = buf[off + 3 * step]; let q4: i32 = buf[off + 4 * step];
    let q5: i32 = buf[off + 5 * step]; let q6: i32 = buf[off + 6 * step];
    buf[off - 6 * step] = ((7 * p6 + 2 * p5 + 2 * p4 + p3 + p2 + p1 + p0 + q0 + 8) >> 4) as! u8;
    buf[off - 5 * step] = ((5 * p6 + 2 * p5 + 2 * p4 + 2 * p3 + p2 + p1 + p0 + q0 + q1 + 8) >> 4) as! u8;
    buf[off - 4 * step] = ((4 * p6 + p5 + 2 * p4 + 2 * p3 + 2 * p2 + p1 + p0 + q0 + q1 + q2 + 8) >> 4) as! u8;
    buf[off - 3 * step] = ((3 * p6 + p5 + p4 + 2 * p3 + 2 * p2 + 2 * p1 + p0 + q0 + q1 + q2 + q3 + 8) >> 4) as! u8;
    buf[off - 2 * step] = ((2 * p6 + p5 + p4 + p3 + 2 * p2 + 2 * p1 + 2 * p0 + q0 + q1 + q2 + q3 + q4 + 8) >> 4) as! u8;
    buf[off - step] = ((p6 + p5 + p4 + p3 + p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + q2 + q3 + q4 + q5 + 8) >> 4) as! u8;
    buf[off] = ((p5 + p4 + p3 + p2 + p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + q3 + q4 + q5 + q6 + 8) >> 4) as! u8;
    buf[off + step] = ((p4 + p3 + p2 + p1 + p0 + 2 * q0 + 2 * q1 + 2 * q2 + q3 + q4 + q5 + 2 * q6 + 8) >> 4) as! u8;
    buf[off + 2 * step] = ((p3 + p2 + p1 + p0 + q0 + 2 * q1 + 2 * q2 + 2 * q3 + q4 + q5 + 3 * q6 + 8) >> 4) as! u8;
    buf[off + 3 * step] = ((p2 + p1 + p0 + q0 + q1 + 2 * q2 + 2 * q3 + 2 * q4 + q5 + 4 * q6 + 8) >> 4) as! u8;
    buf[off + 4 * step] = ((p1 + p0 + q0 + q1 + q2 + 2 * q3 + 2 * q4 + 2 * q5 + 5 * q6 + 8) >> 4) as! u8;
    buf[off + 5 * step] = ((p0 + q0 + q1 + q2 + q3 + 2 * q4 + 2 * q5 + 7 * q6 + 8) >> 4) as! u8;
}

fn av1_lf_mask_ok(buf: const u8[:], off: i64, step: i64, lim: i32, blim: i32, wd: i32) -> bool {
    let p1: i32 = buf[off - 2 * step]; let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];            let q1: i32 = buf[off + step];
    var ok = iabs(p1 - p0) <= blim && iabs(q1 - q0) <= blim &&
             (iabs(p0 - q0) * 2 + (iabs(p1 - q1) >> 1)) <= lim;
    if !ok || wd <= 4 { return ok; }
    let p2: i32 = buf[off - 3 * step]; let q2: i32 = buf[off + 2 * step];
    ok = iabs(p2 - p1) <= blim && iabs(q2 - q1) <= blim;
    if !ok || wd <= 6 { return ok; }
    let p3: i32 = buf[off - 4 * step]; let q3: i32 = buf[off + 3 * step];
    return iabs(p3 - p2) <= blim && iabs(q3 - q2) <= blim;
}

fn av1_lf_flat_le1(buf: const u8[:], off: i64, step: i64, k: i64, ref_p: i32, ref_q: i32) -> bool {
    let p: i32 = buf[off - (k + 1) * step];
    let q: i32 = buf[off + k * step];
    return iabs(p - ref_p) <= 1 && iabs(q - ref_q) <= 1;
}

fn av1_lf_flat8in(buf: const u8[:], off: i64, step: i64, wd: i32) -> bool {
    if wd < 6 { return false; }
    let p0: i32 = buf[off - step]; let q0: i32 = buf[off];
    if !av1_lf_flat_le1(buf, off, step, 1, p0, q0) { return false; }
    if !av1_lf_flat_le1(buf, off, step, 2, p0, q0) { return false; }
    return wd < 8 || av1_lf_flat_le1(buf, off, step, 3, p0, q0);
}

fn av1_lf_flat8out(buf: const u8[:], off: i64, step: i64) -> bool {
    let p0: i32 = buf[off - step]; let q0: i32 = buf[off];
    return av1_lf_flat_le1(buf, off, step, 4, p0, q0) &&
           av1_lf_flat_le1(buf, off, step, 5, p0, q0) &&
           av1_lf_flat_le1(buf, off, step, 6, p0, q0);
}

fn av1_loop_filter_edge(buf: u8[:], off: i64, sa: i64, sb: i64, e: i32, i: i32, h: i32, wd: i32) {
    for idx in 0..4 {
        let o = off + idx * sa;
        if !av1_lf_mask_ok(buf, o, sb, e, i, wd) { continue; }
        let fl_in = av1_lf_flat8in(buf, o, sb, wd);
        if wd >= 16 && fl_in && av1_lf_flat8out(buf, o, sb) {
            av1_lf_filter14_wide(buf, o, sb);
        } else if wd >= 8 && fl_in {
            av1_lf_filter8_wide(buf, o, sb);
        } else if wd == 6 && fl_in {
            av1_lf_filter6_wide(buf, o, sb);
        } else {
            av1_lf_filter4_tap(buf, o, sb, h);
        }
    }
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
    let base = iclip(iclip(base_lvl + lf_delta, 0, 63) + seg_delta, 0, 63);
    if !mr_en {
        for k in 0..16 { vals[voff + k] = base as! u8; }
        return;
    }
    let sh: u32 = if base >= 32 { 1 } else { 0 };
    let v0 = iclip(base + (mr.ref_delta[0] << sh), 0, 63) as! u8;
    vals[voff] = v0;
    vals[voff + 1] = v0;
    for r in 1..8 {
        for m in 0..2 {
            let delta = mr.mode_delta[m] + mr.ref_delta[r];
            vals[voff + r * 2 + m] = iclip(base + (delta << sh), 0, 63) as! u8;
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
    let twl4c = imin(2, AV1_TXFM_DIMS[tx * 8 + 2]);
    let thl4c = imin(2, AV1_TXFM_DIMS[tx * 8 + 3]);
    for y in 0..h4 {
        av1_or_fy(f, 0, bx4, imin(twl4c, l[y]), by4 + y);
    }
    for x in 0..w4 {
        av1_or_fy(f, 1, by4, imin(thl4c, a[x]), bx4 + x);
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
    for y in 0..ch4 { av1_or_fuv(f, 0, cbx4, imin(twl4c, l[y]), cby4 + y, 4 - ss_ver); }
    for x in 0..cw4 { av1_or_fuv(f, 1, cby4, imin(thl4c, a[x]), cbx4 + x, 4 - ss_hor); }
    if !skip_inter {
        av1_or_fuv_span(f, 0, cbx4, cw4, tw, twl4c, cby4, ch4, ss_ver);
        av1_or_fuv_span(f, 1, cby4, ch4, th, thl4c, cbx4, cw4, ss_hor);
    }
    for xi in 0..cw4 { a[xi] = thl4c as! u8; }
    for yi in 0..ch4 { l[yi] = twl4c as! u8; }
}

fn av1_decomp_tx_leaf(txa: u8[:], y0: i32, x0: i32, tw: i32, th: i32, lw: i32, lh: i32) {
    let lwc = imin(2, lw) as! u8;
    let lhc = imin(2, lh) as! u8;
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
            av1_or_fy(f, 0, bx4 + x, imin(ltx, rtx), by4 + yi);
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
            av1_or_fy(f, 1, by4 + y, imin(ttx, btx), bx4 + xi);
            ttx = btx;
            y += txa[3072 + y * 32 + xi];
        }
    }
}

fn av1_mask_edges_inter(f: Av1Filter&, by4: i32, bx4: i32, w4: i32, h4: i32, skip: bool, max_tx: i32, tm0: u16, tm1: u16, a: u8[:], l: u8[:]) {
    var txa: u8[4096] = [0; 4096];
    let tw = AV1_TXFM_DIMS[max_tx * 8] as! i32;
    let th = AV1_TXFM_DIMS[max_tx * 8 + 1] as! i32;
    var yo: i32 = 0;
    var y = 0;
    while y < h4 {
        var xo: i32 = 0;
        var x = 0;
        while x < w4 {
            av1_decomp_tx(txa[..], max_tx, 0, yo, xo, tm0, tm1);
            x += tw; xo += 1;
        }
        y += th; yo += 1;
    }
    for yi in 0..h4 {
        av1_or_fy(f, 0, bx4, imin(txa[yi * 32], l[yi]), by4 + yi);
    }
    for xi in 0..w4 {
        av1_or_fy(f, 1, by4, imin(txa[2048 + xi], a[xi]), bx4 + xi);
    }
    if !skip {
        av1_mask_inter_inner_v(f, txa[..], by4, bx4, w4, h4);
        av1_mask_inter_inner_h(f, txa[..], by4, bx4, w4, h4);
    }
    for yi in 0..h4 { l[yi] = txa[yi * 32 + w4 - 1]; }
    for xi in 0..w4 { a[xi] = txa[2048 + (h4 - 1) * 32 + xi]; }
}

fn av1_fill_lf_lvl_plane(lvl: u8[:], b4_stride: i64, bx4: i32, by4: i32, w4: i32, h4: i32, v0: u8, v1: u8, slot: i64) {
    for dy in 0..h4 {
        let base = ((by4 + dy) * b4_stride + bx4) * 4 + slot;
        for dx in 0..w4 {
            lvl[base + dx * 4] = v0;
            lvl[base + dx * 4 + 1] = v1;
        }
    }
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
    let w4 = imin(bw4, iw4 - bx4);
    let h4 = imin(bh4, ih4 - by4);
    av1_fill_lf_lvl_plane(lf_lvl, b4_stride, bx4, by4, w4, h4, lut_vals[base], lut_vals[base + 16], 0);
    av1_mask_edges_intra(f, by4 & 31, bx4 & 31, w4, h4, ytx, ay, ly);
    if !skip { av1_fill_noskip_mask(f, by4 & 31, bx4 & 31, w4, h4); }
    if !has_uv { return; }
    let cbx4 = bx4 >> ss_hor;
    let cby4 = by4 >> ss_ver;
    let cw4 = imin((bw4 + ss_hor) >> ss_hor, ((iw4 + ss_hor) >> ss_hor) - cbx4);
    let ch4 = imin((bh4 + ss_ver) >> ss_ver, ((ih4 + ss_ver) >> ss_ver) - cby4);
    av1_fill_lf_lvl_plane(lf_lvl, b4_stride, cbx4, cby4, cw4, ch4, lut_vals[base + 32], lut_vals[base + 48], 2);
    av1_mask_edges_chroma(f, cby4 & (31 >> ss_ver), cbx4 & (31 >> ss_hor), cw4, ch4, false, uvtx, auv, luv, ss_hor, ss_ver);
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
    let base = seg_id * 64 + ref_slot * 2 + is_global;
    let w4 = imin(bw4, iw4 - bx4);
    let h4 = imin(bh4, ih4 - by4);
    av1_fill_lf_lvl_plane(lf_lvl, b4_stride, bx4, by4, w4, h4, lut_vals[base], lut_vals[base + 16], 0);
    av1_mask_edges_inter(f, by4 & 31, bx4 & 31, w4, h4, skip, max_ytx, tm0, tm1, ay, ly);
    if !skip { av1_fill_noskip_mask(f, by4 & 31, bx4 & 31, w4, h4); }
    if !has_uv { return; }
    let cbx4 = bx4 >> ss_hor;
    let cby4 = by4 >> ss_ver;
    let cw4 = imin((bw4 + ss_hor) >> ss_hor, ((iw4 + ss_hor) >> ss_hor) - cbx4);
    let ch4 = imin((bh4 + ss_ver) >> ss_ver, ((ih4 + ss_ver) >> ss_ver) - cby4);
    av1_fill_lf_lvl_plane(lf_lvl, b4_stride, cbx4, cby4, cw4, ch4, lut_vals[base + 32], lut_vals[base + 48], 2);
    av1_mask_edges_chroma(f, cby4 & (31 >> ss_ver), cbx4 & (31 >> ss_hor), cw4, ch4, skip, uvtx, auv, luv, ss_hor, ss_ver);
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
        let ntx = imin(t2 + t1, tx_arr[tx_off + pos - p0]);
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
        let ntx = imin(t1, tx_arr[tx_off + pos - p0]);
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
    let k = iclip(n, 0, 32) as! u32;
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
        let endy4 = imin(32, ih4 - sby * 32);
        for sbx in 0..sb128w {
            let w4 = imin(32, iw4 - sbx * 32);
            let f = masks[sby * sb128w + sbx];
            av1_lf_filter_sb_cols_y(y, y_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4);
            if lf_uv { av1_lf_filter_sb_uv(u, v, uv_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, ss_hor, ss_ver, false); }
        }
    }
    for sby in 0..sb128h {
        let endy4 = imin(32, ih4 - sby * 32);
        for sbx in 0..sb128w {
            let w4 = imin(32, iw4 - sbx * 32);
            let f = masks[sby * sb128w + sbx];
            av1_lf_filter_sb_rows_y(y, y_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4);
            if lf_uv { av1_lf_filter_sb_uv(u, v, uv_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, ss_hor, ss_ver, true); }
        }
    }
}

fn av1_lf_filter4_tap_u16(buf: u16[:], off: i64, step: i64, hev_thr: i32, f_scale: i32, max_px: i32) {
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let hev = iabs(p1 - p0) > hev_thr || iabs(q1 - q0) > hev_thr;
    let diff_lim = 128 * f_scale;
    var f: i32 = if hev { iclip(p1 - q1, -diff_lim, diff_lim - 1) } else { 0 };
    f = iclip(3 * (q0 - p0) + f, -diff_lim, diff_lim - 1);
    let f1 = imin(f + 4, diff_lim - 1) >> 3;
    let f2 = imin(f + 3, diff_lim - 1) >> 3;
    buf[off - step] = iclip(p0 + f2, 0, max_px) as! u16;
    buf[off] = iclip(q0 - f1, 0, max_px) as! u16;
    if !hev {
        let fo = (f1 + 1) >> 1;
        buf[off - 2 * step] = iclip(p1 + fo, 0, max_px) as! u16;
        buf[off + step] = iclip(q1 - fo, 0, max_px) as! u16;
    }
}

fn av1_lf_filter6_wide_u16(buf: u16[:], off: i64, step: i64) {
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    buf[off - 2 * step] = ((3 * p2 + 2 * p1 + 2 * p0 + q0 + 4) >> 3) as! u16;
    buf[off - step] = ((p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + 4) >> 3) as! u16;
    buf[off] = ((p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + 4) >> 3) as! u16;
    buf[off + step] = ((p0 + 2 * q0 + 2 * q1 + 3 * q2 + 4) >> 3) as! u16;
}

fn av1_lf_filter8_wide_u16(buf: u16[:], off: i64, step: i64) {
    let p3: i32 = buf[off - 4 * step];
    let p2: i32 = buf[off - 3 * step];
    let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];
    let q2: i32 = buf[off + 2 * step];
    let q3: i32 = buf[off + 3 * step];
    buf[off - 3 * step] = ((3 * p3 + 2 * p2 + p1 + p0 + q0 + 4) >> 3) as! u16;
    buf[off - 2 * step] = ((2 * p3 + p2 + 2 * p1 + p0 + q0 + q1 + 4) >> 3) as! u16;
    buf[off - step] = ((p3 + p2 + p1 + 2 * p0 + q0 + q1 + q2 + 4) >> 3) as! u16;
    buf[off] = ((p2 + p1 + p0 + 2 * q0 + q1 + q2 + q3 + 4) >> 3) as! u16;
    buf[off + step] = ((p1 + p0 + q0 + 2 * q1 + q2 + 2 * q3 + 4) >> 3) as! u16;
    buf[off + 2 * step] = ((p0 + q0 + q1 + 2 * q2 + 3 * q3 + 4) >> 3) as! u16;
}

fn av1_lf_filter14_wide_u16(buf: u16[:], off: i64, step: i64) {
    let p6: i32 = buf[off - 7 * step]; let p5: i32 = buf[off - 6 * step];
    let p4: i32 = buf[off - 5 * step]; let p3: i32 = buf[off - 4 * step];
    let p2: i32 = buf[off - 3 * step]; let p1: i32 = buf[off - 2 * step];
    let p0: i32 = buf[off - step];     let q0: i32 = buf[off];
    let q1: i32 = buf[off + step];     let q2: i32 = buf[off + 2 * step];
    let q3: i32 = buf[off + 3 * step]; let q4: i32 = buf[off + 4 * step];
    let q5: i32 = buf[off + 5 * step]; let q6: i32 = buf[off + 6 * step];
    buf[off - 6 * step] = ((7 * p6 + 2 * p5 + 2 * p4 + p3 + p2 + p1 + p0 + q0 + 8) >> 4) as! u16;
    buf[off - 5 * step] = ((5 * p6 + 2 * p5 + 2 * p4 + 2 * p3 + p2 + p1 + p0 + q0 + q1 + 8) >> 4) as! u16;
    buf[off - 4 * step] = ((4 * p6 + p5 + 2 * p4 + 2 * p3 + 2 * p2 + p1 + p0 + q0 + q1 + q2 + 8) >> 4) as! u16;
    buf[off - 3 * step] = ((3 * p6 + p5 + p4 + 2 * p3 + 2 * p2 + 2 * p1 + p0 + q0 + q1 + q2 + q3 + 8) >> 4) as! u16;
    buf[off - 2 * step] = ((2 * p6 + p5 + p4 + p3 + 2 * p2 + 2 * p1 + 2 * p0 + q0 + q1 + q2 + q3 + q4 + 8) >> 4) as! u16;
    buf[off - step] = ((p6 + p5 + p4 + p3 + p2 + 2 * p1 + 2 * p0 + 2 * q0 + q1 + q2 + q3 + q4 + q5 + 8) >> 4) as! u16;
    buf[off] = ((p5 + p4 + p3 + p2 + p1 + 2 * p0 + 2 * q0 + 2 * q1 + q2 + q3 + q4 + q5 + q6 + 8) >> 4) as! u16;
    buf[off + step] = ((p4 + p3 + p2 + p1 + p0 + 2 * q0 + 2 * q1 + 2 * q2 + q3 + q4 + q5 + 2 * q6 + 8) >> 4) as! u16;
    buf[off + 2 * step] = ((p3 + p2 + p1 + p0 + q0 + 2 * q1 + 2 * q2 + 2 * q3 + q4 + q5 + 3 * q6 + 8) >> 4) as! u16;
    buf[off + 3 * step] = ((p2 + p1 + p0 + q0 + q1 + 2 * q2 + 2 * q3 + 2 * q4 + q5 + 4 * q6 + 8) >> 4) as! u16;
    buf[off + 4 * step] = ((p1 + p0 + q0 + q1 + q2 + 2 * q3 + 2 * q4 + 2 * q5 + 5 * q6 + 8) >> 4) as! u16;
    buf[off + 5 * step] = ((p0 + q0 + q1 + q2 + q3 + 2 * q4 + 2 * q5 + 7 * q6 + 8) >> 4) as! u16;
}

fn av1_lf_mask_ok_u16(buf: const u16[:], off: i64, step: i64, lim: i32, blim: i32, wd: i32) -> bool {
    let p1: i32 = buf[off - 2 * step]; let p0: i32 = buf[off - step];
    let q0: i32 = buf[off];            let q1: i32 = buf[off + step];
    var ok = iabs(p1 - p0) <= blim && iabs(q1 - q0) <= blim &&
             (iabs(p0 - q0) * 2 + (iabs(p1 - q1) >> 1)) <= lim;
    if !ok || wd <= 4 { return ok; }
    let p2: i32 = buf[off - 3 * step]; let q2: i32 = buf[off + 2 * step];
    ok = iabs(p2 - p1) <= blim && iabs(q2 - q1) <= blim;
    if !ok || wd <= 6 { return ok; }
    let p3: i32 = buf[off - 4 * step]; let q3: i32 = buf[off + 3 * step];
    return iabs(p3 - p2) <= blim && iabs(q3 - q2) <= blim;
}

fn av1_lf_flat_le1_u16(buf: const u16[:], off: i64, step: i64, k: i64, ref_p: i32, ref_q: i32, f_scale: i32) -> bool {
    let p: i32 = buf[off - (k + 1) * step];
    let q: i32 = buf[off + k * step];
    return iabs(p - ref_p) <= f_scale && iabs(q - ref_q) <= f_scale;
}

fn av1_lf_flat8in_u16(buf: const u16[:], off: i64, step: i64, wd: i32, f_scale: i32) -> bool {
    if wd < 6 { return false; }
    let p0: i32 = buf[off - step]; let q0: i32 = buf[off];
    if !av1_lf_flat_le1_u16(buf, off, step, 1, p0, q0, f_scale) { return false; }
    if !av1_lf_flat_le1_u16(buf, off, step, 2, p0, q0, f_scale) { return false; }
    return wd < 8 || av1_lf_flat_le1_u16(buf, off, step, 3, p0, q0, f_scale);
}

fn av1_lf_flat8out_u16(buf: const u16[:], off: i64, step: i64, f_scale: i32) -> bool {
    let p0: i32 = buf[off - step]; let q0: i32 = buf[off];
    return av1_lf_flat_le1_u16(buf, off, step, 4, p0, q0, f_scale) &&
           av1_lf_flat_le1_u16(buf, off, step, 5, p0, q0, f_scale) &&
           av1_lf_flat_le1_u16(buf, off, step, 6, p0, q0, f_scale);
}

fn av1_loop_filter_edge_u16(buf: u16[:], off: i64, sa: i64, sb: i64, e: i32, i: i32, h: i32, wd: i32, f_scale: i32, max_px: i32) {
    for idx in 0..4 {
        let o = off + idx * sa;
        if !av1_lf_mask_ok_u16(buf, o, sb, e, i, wd) { continue; }
        let fl_in = av1_lf_flat8in_u16(buf, o, sb, wd, f_scale);
        if wd >= 16 && fl_in && av1_lf_flat8out_u16(buf, o, sb, f_scale) {
            av1_lf_filter14_wide_u16(buf, o, sb);
        } else if wd >= 8 && fl_in {
            av1_lf_filter8_wide_u16(buf, o, sb);
        } else if wd == 6 && fl_in {
            av1_lf_filter6_wide_u16(buf, o, sb);
        } else {
            av1_lf_filter4_tap_u16(buf, o, sb, h, f_scale, max_px);
        }
    }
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
        let endy4 = imin(32, ih4 - sby * 32);
        for sbx in 0..sb128w {
            let w4 = imin(32, iw4 - sbx * 32);
            let f = masks[sby * sb128w + sbx];
            av1_lf_filter_sb_cols_y_u16(y, y_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, sh, f_scale, max_px);
            if lf_uv { av1_lf_filter_sb_uv_u16(u, v, uv_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, ss_hor, ss_ver, false, sh, f_scale, max_px); }
        }
    }
    for sby in 0..sb128h {
        let endy4 = imin(32, ih4 - sby * 32);
        for sbx in 0..sb128w {
            let w4 = imin(32, iw4 - sbx * 32);
            let f = masks[sby * sb128w + sbx];
            av1_lf_filter_sb_rows_y_u16(y, y_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, sh, f_scale, max_px);
            if lf_uv { av1_lf_filter_sb_uv_u16(u, v, uv_stride, lvl, b4_stride, f, lut, sbx, sby, w4, endy4, ss_hor, ss_ver, true, sh, f_scale, max_px); }
        }
    }
}

fn av1_cdef_constrain(diff: i32, threshold: i32, shift: i32) -> i32 {
    if threshold == 0 { return 0; }
    let adiff = iabs(diff);
    let m = imin(adiff, imax(0, threshold - (adiff >> (shift as! u32))));
    return av1_apply_sign_i32(m, diff);
}

fn av1_cdef_padding(tmp: i16[:], src: const u8[:], stride: i64, x0: i32, y0: i32, bw: i32, bh: i32, pw: i32, ph: i32) {
    let ye = bh + 2;
    let xe = bw + 2;
    for dy in -2..ye {
        let py = y0 + dy;
        let row_off = (dy + 2) * 12;
        for dx in -2..xe {
            let px = x0 + dx;
            if py >= 0 && py < ph && px >= 0 && px < pw {
                tmp[row_off + dx + 2] = src[py * stride + px];
            } else {
                tmp[row_off + dx + 2] = -32768;
            }
        }
    }
}

fn av1_cdef_accum_tap(tmp: const i16[:], idx: i64, px: i32, tap: i32, thr: i32, sh: i32, sum: i32&, mn: i32&, mx: i32&) {
    let p: i32 = tmp[idx];
    if p < 0 { return; }
    sum += tap * av1_cdef_constrain(p - px, thr, sh);
    mn = imin(mn, p);
    mx = imax(mx, p);
}

fn av1_cdef_filt_px_both(tmp: const i16[:], base: i64, px: i32, dir: i32, pri: i32, sec: i32, psh: i32, ssh: i32, ptap: i32) -> u8 {
    var sum: i32 = 0;
    var mn = px;
    var mx = px;
    var pk = ptap;
    for k in 0..2 {
        let off1 = AV1_CDEF_DIRS[(dir + 2) * 2 + k] as! i64;
        av1_cdef_accum_tap(tmp, base + off1, px, pk, pri, psh, sum, mn, mx);
        av1_cdef_accum_tap(tmp, base - off1, px, pk, pri, psh, sum, mn, mx);
        pk = (pk & 3) | 2;
        let off2 = AV1_CDEF_DIRS[(dir + 4) * 2 + k] as! i64;
        let off3 = AV1_CDEF_DIRS[dir * 2 + k] as! i64;
        let sk: i32 = 2 - (k as! i32);
        av1_cdef_accum_tap(tmp, base + off2, px, sk, sec, ssh, sum, mn, mx);
        av1_cdef_accum_tap(tmp, base - off2, px, sk, sec, ssh, sum, mn, mx);
        av1_cdef_accum_tap(tmp, base + off3, px, sk, sec, ssh, sum, mn, mx);
        av1_cdef_accum_tap(tmp, base - off3, px, sk, sec, ssh, sum, mn, mx);
    }
    let sign_fix: i32 = if sum < 0 { 1 } else { 0 };
    return iclip(px + ((sum - sign_fix + 8) >> 4), mn, mx) as! u8;
}

fn av1_cdef_filt_px_pri(tmp: const i16[:], base: i64, px: i32, dir: i32, pri: i32, psh: i32, ptap: i32) -> u8 {
    var sum: i32 = 0;
    var pk = ptap;
    for k in 0..2 {
        let off = AV1_CDEF_DIRS[(dir + 2) * 2 + k] as! i64;
        let p0: i32 = tmp[base + off];
        let p1: i32 = tmp[base - off];
        if p0 >= 0 { sum += pk * av1_cdef_constrain(p0 - px, pri, psh); }
        if p1 >= 0 { sum += pk * av1_cdef_constrain(p1 - px, pri, psh); }
        pk = (pk & 3) | 2;
    }
    let sign_fix: i32 = if sum < 0 { 1 } else { 0 };
    return (px + ((sum - sign_fix + 8) >> 4)) as! u8;
}

fn av1_cdef_filt_px_sec(tmp: const i16[:], base: i64, px: i32, dir: i32, sec: i32, ssh: i32) -> u8 {
    var sum: i32 = 0;
    for k in 0..2 {
        let off1 = AV1_CDEF_DIRS[(dir + 4) * 2 + k] as! i64;
        let off2 = AV1_CDEF_DIRS[dir * 2 + k] as! i64;
        let sk: i32 = 2 - (k as! i32);
        let s0: i32 = tmp[base + off1]; let s1: i32 = tmp[base - off1];
        let s2: i32 = tmp[base + off2]; let s3: i32 = tmp[base - off2];
        if s0 >= 0 { sum += sk * av1_cdef_constrain(s0 - px, sec, ssh); }
        if s1 >= 0 { sum += sk * av1_cdef_constrain(s1 - px, sec, ssh); }
        if s2 >= 0 { sum += sk * av1_cdef_constrain(s2 - px, sec, ssh); }
        if s3 >= 0 { sum += sk * av1_cdef_constrain(s3 - px, sec, ssh); }
    }
    let sign_fix: i32 = if sum < 0 { 1 } else { 0 };
    return (px + ((sum - sign_fix + 8) >> 4)) as! u8;
}

fn av1_cdef_filter_block(
    dst:     u8[:],
    pre:     const u8[:],
    stride:  i64,
    x0:      i32,
    y0:      i32,
    bw:      i32,
    bh:      i32,
    pw:      i32,
    ph:      i32,
    pri:     i32,
    sec:     i32,
    dir:     i32,
    damping: i32,
) {
    if pri == 0 && sec == 0 { return; }
    var tmp: i16[144] = [0; 144];
    av1_cdef_padding(tmp[..], pre, stride, x0, y0, bw, bh, pw, ph);
    let psh = if pri > 0 { imax(0, damping - (floor_log2_u64(pri as! u64) as! i32)) } else { 0 };
    let ssh = if sec > 0 { imax(0, damping - (floor_log2_u64(sec as! u64) as! i32)) } else { 0 };
    let ptap = 4 - (pri & 1);
    let max_h = imin(bh, ph - y0);
    let max_w = imin(bw, pw - x0);
    for row in 0..max_h {
        let doff = (y0 + row) * stride + x0;
        let toff: i64 = (row + 2) * 12 + 2;
        for col in 0..max_w {
            let px: i32 = pre[doff + col];
            if pri != 0 && sec != 0 {
                dst[doff + col] = av1_cdef_filt_px_both(tmp[..], toff + col, px, dir, pri, sec, psh, ssh, ptap);
            } else if pri != 0 {
                dst[doff + col] = av1_cdef_filt_px_pri(tmp[..], toff + col, px, dir, pri, psh, ptap);
            } else {
                dst[doff + col] = av1_cdef_filt_px_sec(tmp[..], toff + col, px, dir, sec, ssh);
            }
        }
    }
}

fn av1_cdef_dir_score_sums(hv: const i32[16]&, dg: const i32[30]&, alt: const i32[44]&, cost: i32[8]&) {
    for n in 0..8 {
        cost[2] += hv[n] * hv[n];
        cost[6] += hv[8 + n] * hv[8 + n];
    }
    cost[2] *= 105; cost[6] *= 105;
    for n in 0..7 {
        let d = AV1_CDEF_DIV_TABLE[n] as! i32;
        cost[0] += (dg[n] * dg[n] + dg[14 - n] * dg[14 - n]) * d;
        cost[4] += (dg[15 + n] * dg[15 + n] + dg[29 - n] * dg[29 - n]) * d;
    }
    cost[0] += dg[7] * dg[7] * 105;
    cost[4] += dg[22] * dg[22] * 105;
    for n in 0..4 {
        let a_off = (n as! i32) * 11;
        var c: i32 = 0;
        for m in 0..5 { let v = alt[a_off + 3 + m]; c += v * v; }
        c *= 105;
        for m in 0..3 {
            let v0 = alt[a_off + m]; let v1 = alt[a_off + 10 - m];
            c += (v0 * v0 + v1 * v1) * AV1_CDEF_DIV_TABLE[2 * m + 1];
        }
        cost[n * 2 + 1] = c;
    }
}

fn av1_cdef_find_dir(src: const u8[:], off: i64, stride: i64, variance: i32&) -> i32 {
    var hv:  i32[16] = [0; 16];
    var dg:  i32[30] = [0; 30];
    var alt: i32[44] = [0; 44];
    for yi in 0..8 {
        let y = yi as! i32;
        let r = off + yi * stride;
        for xi in 0..8 {
            let x = xi as! i32;
            let px: i32 = (src[r + xi] as! i32) - 128;
            dg[y + x] += px;
            alt[y + (x >> 1)] += px;
            hv[y] += px;
            alt[11 + 3 + y - (x >> 1)] += px;
            dg[15 + 7 + y - x] += px;
            alt[22 + 3 - (y >> 1) + x] += px;
            hv[8 + x] += px;
            alt[33 + (y >> 1) + x] += px;
        }
    }
    var cost: i32[8] = [0; 8];
    av1_cdef_dir_score_sums(hv, dg, alt, cost);
    var best_dir: i32 = 0;
    var best_cost = cost[0];
    for ni in 0..8 {
        if cost[ni] > best_cost { best_cost = cost[ni]; best_dir = ni as! i32; }
    }
    variance = (best_cost - cost[best_dir ^ 4]) >> 10;
    return best_dir;
}

fn av1_cdef_adjust_strength(strength: i32, variance: i32) -> i32 {
    if variance == 0 { return 0; }
    let v = variance >> 6;
    let i = if v > 0 { imin(floor_log2_u64(v as! u64) as! i32, 12) } else { 0 };
    return (strength * (4 + i) + 8) >> 4;
}

fn av1_cdef_sec(lvl: i32) -> i32 {
    let s = lvl & 3;
    return if s == 3 { 4 } else { s };
}

fn av1_cdef_filter_uv(
    u:         u8[:],
    v:         u8[:],
    pre_u:     const u8[:],
    pre_v:     const u8[:],
    uv_stride: i64,
    pw:        i32,
    ph:        i32,
    ss_hor:    i32,
    ss_ver:    i32,
    uv_lvl:    i32,
    dir:       i32,
    damping:   i32,
    bx:        i32,
    by:        i32,
) {
    let uv_pri = uv_lvl >> 2;
    let uv_sec = av1_cdef_sec(uv_lvl);
    var uv_dir: i32 = 0;
    if uv_pri != 0 {
        uv_dir = if ss_hor == 1 && ss_ver == 0 { AV1_UV_DIRS_422[dir] } else { dir };
    }
    let uv_w: i32 = 8 >> (ss_hor as! u32);
    let uv_h: i32 = 8 >> (ss_ver as! u32);
    let upw = (pw + ss_hor) >> ss_hor;
    let uph = (ph + ss_ver) >> ss_ver;
    let ux0 = (bx * 4) >> ss_hor;
    let uy0 = (by * 4) >> ss_ver;
    av1_cdef_filter_block(u, pre_u, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph, uv_pri, uv_sec, uv_dir, damping - 1);
    av1_cdef_filter_block(v, pre_v, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph, uv_pri, uv_sec, uv_dir, damping - 1);
}

fn av1_cdef_filter_cell(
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
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    f:         const Av1Filter&,
    bx:        i32,
    by:        i32,
    hdr:       const Av1FrameHeader&,
) {
    let sb64_idx = ((by & 16) >> 3) + ((bx & 16) >> 4);
    let cidx = f.cdef_idx[sb64_idx] as! i32;
    if cidx < 0 { return; }
    let y_lvl = hdr.cdef.y_strength[cidx];
    let uv_lvl = hdr.cdef.uv_strength[cidx];
    if y_lvl == 0 && uv_lvl == 0 { return; }
    let by_idx = (by & 30) >> 1;
    let nsm: u32 = f.noskip_mask[av1_noskip_idx(by_idx, 0)] | ((f.noskip_mask[av1_noskip_idx(by_idx, 1)] as! u32) << 16);
    if (nsm & (3 << ((bx & 30) as! u32))) == 0 { return; }
    let y_pri = y_lvl >> 2;
    let uv_pri = uv_lvl >> 2;
    var variance: i32 = 0;
    var dir:      i32 = 0;
    if y_pri != 0 || uv_pri != 0 {
        dir = av1_cdef_find_dir(pre_y, (by * 4) * y_stride + bx * 4, y_stride, variance);
    }
    let y_sec = av1_cdef_sec(y_lvl);
    let adj_pri = if y_pri != 0 { av1_cdef_adjust_strength(y_pri, variance) } else { 0 };
    if adj_pri != 0 || y_sec != 0 {
        let y_dir = if y_pri != 0 { dir } else { 0 };
        av1_cdef_filter_block(y, pre_y, y_stride, bx * 4, by * 4, 8, 8, pw, ph, adj_pri, y_sec, y_dir, hdr.cdef.damping);
    }
    if has_uv && uv_lvl != 0 {
        av1_cdef_filter_uv(u, v, pre_u, pre_v, uv_stride, pw, ph, ss_hor, ss_ver, uv_lvl, dir, hdr.cdef.damping, bx, by);
    }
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
    var by: i32 = 0;
    while by < ih4 {
        let sb_y = by >> 5;
        var bx: i32 = 0;
        while bx < iw4 {
            let f = masks[sb_y * sb128w + (bx >> 5)];
            av1_cdef_filter_cell(y, u, v, pre_y, pre_u, pre_v, y_stride, uv_stride, pw, ph, ss_hor, ss_ver, has_uv, f, bx, by, hdr);
            bx += 2;
        }
        by += 2;
    }
}

fn av1_cdef_padding_u16(tmp: i16[:], src: const u16[:], stride: i64, x0: i32, y0: i32, bw: i32, bh: i32, pw: i32, ph: i32) {
    let ye = bh + 2;
    let xe = bw + 2;
    for dy in -2..ye {
        let py = y0 + dy;
        let row_off = (dy + 2) * 12;
        for dx in -2..xe {
            let px = x0 + dx;
            if py >= 0 && py < ph && px >= 0 && px < pw {
                tmp[row_off + dx + 2] = src[py * stride + px] as! i16;
            } else {
                tmp[row_off + dx + 2] = -32768;
            }
        }
    }
}

fn av1_cdef_filt_px_both_u16(tmp: const i16[:], base: i64, px: i32, dir: i32, pri: i32, sec: i32, psh: i32, ssh: i32, ptap: i32, max_px: i32) -> u16 {
    var sum: i32 = 0;
    var mn = px;
    var mx = px;
    var pk = ptap;
    for k in 0..2 {
        let off1 = AV1_CDEF_DIRS[(dir + 2) * 2 + k] as! i64;
        av1_cdef_accum_tap(tmp, base + off1, px, pk, pri, psh, sum, mn, mx);
        av1_cdef_accum_tap(tmp, base - off1, px, pk, pri, psh, sum, mn, mx);
        pk = (pk & 3) | 2;
        let off2 = AV1_CDEF_DIRS[(dir + 4) * 2 + k] as! i64;
        let off3 = AV1_CDEF_DIRS[dir * 2 + k] as! i64;
        let sk: i32 = 2 - (k as! i32);
        av1_cdef_accum_tap(tmp, base + off2, px, sk, sec, ssh, sum, mn, mx);
        av1_cdef_accum_tap(tmp, base - off2, px, sk, sec, ssh, sum, mn, mx);
        av1_cdef_accum_tap(tmp, base + off3, px, sk, sec, ssh, sum, mn, mx);
        av1_cdef_accum_tap(tmp, base - off3, px, sk, sec, ssh, sum, mn, mx);
    }
    let sign_fix: i32 = if sum < 0 { 1 } else { 0 };
    return iclip(iclip(px + ((sum - sign_fix + 8) >> 4), mn, mx), 0, max_px) as! u16;
}

fn av1_cdef_filt_px_pri_u16(tmp: const i16[:], base: i64, px: i32, dir: i32, pri: i32, psh: i32, ptap: i32, max_px: i32) -> u16 {
    var sum: i32 = 0;
    var pk = ptap;
    for k in 0..2 {
        let off = AV1_CDEF_DIRS[(dir + 2) * 2 + k] as! i64;
        let p0: i32 = tmp[base + off];
        let p1: i32 = tmp[base - off];
        if p0 >= 0 { sum += pk * av1_cdef_constrain(p0 - px, pri, psh); }
        if p1 >= 0 { sum += pk * av1_cdef_constrain(p1 - px, pri, psh); }
        pk = (pk & 3) | 2;
    }
    let sign_fix: i32 = if sum < 0 { 1 } else { 0 };
    return iclip(px + ((sum - sign_fix + 8) >> 4), 0, max_px) as! u16;
}

fn av1_cdef_filt_px_sec_u16(tmp: const i16[:], base: i64, px: i32, dir: i32, sec: i32, ssh: i32, max_px: i32) -> u16 {
    var sum: i32 = 0;
    for k in 0..2 {
        let off1 = AV1_CDEF_DIRS[(dir + 4) * 2 + k] as! i64;
        let off2 = AV1_CDEF_DIRS[dir * 2 + k] as! i64;
        let sk: i32 = 2 - (k as! i32);
        let s0: i32 = tmp[base + off1]; let s1: i32 = tmp[base - off1];
        let s2: i32 = tmp[base + off2]; let s3: i32 = tmp[base - off2];
        if s0 >= 0 { sum += sk * av1_cdef_constrain(s0 - px, sec, ssh); }
        if s1 >= 0 { sum += sk * av1_cdef_constrain(s1 - px, sec, ssh); }
        if s2 >= 0 { sum += sk * av1_cdef_constrain(s2 - px, sec, ssh); }
        if s3 >= 0 { sum += sk * av1_cdef_constrain(s3 - px, sec, ssh); }
    }
    let sign_fix: i32 = if sum < 0 { 1 } else { 0 };
    return iclip(px + ((sum - sign_fix + 8) >> 4), 0, max_px) as! u16;
}

fn av1_cdef_filter_block_u16(
    dst:     u16[:],
    pre:     const u16[:],
    stride:  i64,
    x0:      i32,
    y0:      i32,
    bw:      i32,
    bh:      i32,
    pw:      i32,
    ph:      i32,
    pri:     i32,
    sec:     i32,
    dir:     i32,
    damping: i32,
    bd_min8: i32,
    max_px:  i32,
) {
    if pri == 0 && sec == 0 { return; }
    var tmp: i16[144] = [0; 144];
    av1_cdef_padding_u16(tmp[..], pre, stride, x0, y0, bw, bh, pw, ph);
    let psh = if pri > 0 { imax(0, damping - (floor_log2_u64(pri as! u64) as! i32)) } else { 0 };
    let ssh = if sec > 0 { imax(0, damping - (floor_log2_u64(sec as! u64) as! i32)) } else { 0 };
    let ptap = 4 - ((pri >> (bd_min8 as! u32)) & 1);
    let max_h = imin(bh, ph - y0);
    let max_w = imin(bw, pw - x0);
    for row in 0..max_h {
        let doff = (y0 + row) * stride + x0;
        let toff: i64 = (row + 2) * 12 + 2;
        for col in 0..max_w {
            let px: i32 = pre[doff + col];
            if pri != 0 && sec != 0 {
                dst[doff + col] = av1_cdef_filt_px_both_u16(tmp[..], toff + col, px, dir, pri, sec, psh, ssh, ptap, max_px);
            } else if pri != 0 {
                dst[doff + col] = av1_cdef_filt_px_pri_u16(tmp[..], toff + col, px, dir, pri, psh, ptap, max_px);
            } else {
                dst[doff + col] = av1_cdef_filt_px_sec_u16(tmp[..], toff + col, px, dir, sec, ssh, max_px);
            }
        }
    }
}

fn av1_cdef_find_dir_u16(src: const u16[:], off: i64, stride: i64, variance: i32&, bd_min8: i32) -> i32 {
    var hv:  i32[16] = [0; 16];
    var dg:  i32[30] = [0; 30];
    var alt: i32[44] = [0; 44];
    let sh: u32 = bd_min8 as! u32;
    for yi in 0..8 {
        let y = yi as! i32;
        let r = off + yi * stride;
        for xi in 0..8 {
            let x = xi as! i32;
            let px: i32 = ((src[r + xi] as! i32) >> sh) - 128;
            dg[y + x] += px;
            alt[y + (x >> 1)] += px;
            hv[y] += px;
            alt[11 + 3 + y - (x >> 1)] += px;
            dg[15 + 7 + y - x] += px;
            alt[22 + 3 - (y >> 1) + x] += px;
            hv[8 + x] += px;
            alt[33 + (y >> 1) + x] += px;
        }
    }
    var cost: i32[8] = [0; 8];
    av1_cdef_dir_score_sums(hv, dg, alt, cost);
    var best_dir: i32 = 0;
    var best_cost = cost[0];
    for ni in 0..8 {
        if cost[ni] > best_cost { best_cost = cost[ni]; best_dir = ni as! i32; }
    }
    variance = (best_cost - cost[best_dir ^ 4]) >> 10;
    return best_dir;
}

fn av1_cdef_filter_uv_u16(
    u:           u16[:],
    v:           u16[:],
    pre_u:       const u16[:],
    pre_v:       const u16[:],
    uv_stride:   i64,
    pw:          i32,
    ph:          i32,
    ss_hor:      i32,
    ss_ver:      i32,
    uv_lvl:      i32,
    dir:         i32,
    damping_eff: i32,
    bx:          i32,
    by:          i32,
    bd_min8:     i32,
    max_px:      i32,
) {
    let sh: u32 = bd_min8 as! u32;
    let uv_pri = (uv_lvl >> 2) << sh;
    let uv_sec = av1_cdef_sec(uv_lvl) << sh;
    var uv_dir: i32 = 0;
    if uv_pri != 0 {
        uv_dir = if ss_hor == 1 && ss_ver == 0 { AV1_UV_DIRS_422[dir] } else { dir };
    }
    let uv_w: i32 = 8 >> (ss_hor as! u32);
    let uv_h: i32 = 8 >> (ss_ver as! u32);
    let upw = (pw + ss_hor) >> ss_hor;
    let uph = (ph + ss_ver) >> ss_ver;
    let ux0 = (bx * 4) >> ss_hor;
    let uy0 = (by * 4) >> ss_ver;
    av1_cdef_filter_block_u16(u, pre_u, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph, uv_pri, uv_sec, uv_dir, damping_eff - 1, bd_min8, max_px);
    av1_cdef_filter_block_u16(v, pre_v, uv_stride, ux0, uy0, uv_w, uv_h, upw, uph, uv_pri, uv_sec, uv_dir, damping_eff - 1, bd_min8, max_px);
}

fn av1_cdef_filter_cell_u16(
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
    ss_hor:    i32,
    ss_ver:    i32,
    has_uv:    bool,
    f:         const Av1Filter&,
    bx:        i32,
    by:        i32,
    hdr:       const Av1FrameHeader&,
    bd_min8:   i32,
    max_px:    i32,
) {
    let sb64_idx = ((by & 16) >> 3) + ((bx & 16) >> 4);
    let cidx = f.cdef_idx[sb64_idx] as! i32;
    if cidx < 0 { return; }
    let y_lvl:  i32 = hdr.cdef.y_strength[cidx];
    let uv_lvl: i32 = hdr.cdef.uv_strength[cidx];
    if y_lvl == 0 && uv_lvl == 0 { return; }
    let by_idx = (by & 30) >> 1;
    let nsm: u32 = f.noskip_mask[av1_noskip_idx(by_idx, 0)] | ((f.noskip_mask[av1_noskip_idx(by_idx, 1)] as! u32) << 16);
    if (nsm & (3 << ((bx & 30) as! u32))) == 0 { return; }
    let sh: u32 = bd_min8 as! u32;
    let y_pri = (y_lvl >> 2) << sh;
    let uv_pri = (uv_lvl >> 2) << sh;
    var variance: i32 = 0;
    var dir:      i32 = 0;
    if y_pri != 0 || uv_pri != 0 {
        dir = av1_cdef_find_dir_u16(pre_y, (by * 4) * y_stride + bx * 4, y_stride, variance, bd_min8);
    }
    let y_sec = av1_cdef_sec(y_lvl) << sh;
    let adj_pri = if y_pri != 0 { av1_cdef_adjust_strength(y_pri, variance) } else { 0 };
    let damping_eff = hdr.cdef.damping + bd_min8;
    if adj_pri != 0 || y_sec != 0 {
        let y_dir = if y_pri != 0 { dir } else { 0 };
        av1_cdef_filter_block_u16(y, pre_y, y_stride, bx * 4, by * 4, 8, 8, pw, ph, adj_pri, y_sec, y_dir, damping_eff, bd_min8, max_px);
    }
    if has_uv && uv_lvl != 0 {
        av1_cdef_filter_uv_u16(u, v, pre_u, pre_v, uv_stride, pw, ph, ss_hor, ss_ver, uv_lvl, dir, damping_eff, bx, by, bd_min8, max_px);
    }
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
    let bd_min8 = bd - 8;
    let max_px: i32 = (1 << (bd as! u32)) - 1;
    var by: i32 = 0;
    while by < ih4 {
        let sb_y = by >> 5;
        var bx: i32 = 0;
        while bx < iw4 {
            let f = masks[sb_y * sb128w + (bx >> 5)];
            av1_cdef_filter_cell_u16(y, u, v, pre_y, pre_u, pre_v, y_stride, uv_stride, pw, ph, ss_hor, ss_ver, has_uv, f, bx, by, hdr, bd_min8, max_px);
            bx += 2;
        }
        by += 2;
    }
}

fn av1_lr_pad_row(
    tmp:      u8[:],
    toff:     i64,
    pre_lr:   const u8[:],
    post_lf:  const u8[:],
    stride:   i64,
    x0:       i32,
    y0:       i32,
    dy:       i32,
    unit_w:   i32,
    stripe_h: i32,
    pw:       i32,
    ph:       i32,
    has_top:  bool,
    has_bot:  bool,
) {
    let use_top = has_top && dy < 0;
    let use_bot = has_bot && dy >= stripe_h;
    var ry: i32 = iclip(y0 + dy, y0, y0 + stripe_h - 1);
    if use_top {
        ry = y0 + (if dy == -1 { -1 } else { -2 });
    } else if use_bot {
        let off: i32 = if dy == stripe_h { 0 } else { 1 };
        ry = imin(ph - 1, y0 + stripe_h + off);
    }
    let use_lf = use_top || use_bot;
    let row_off = ry * stride;
    let xe = unit_w + 3;
    for dx in -3..xe {
        let rx = iclip(x0 + dx, 0, pw - 1);
        tmp[toff + dx + 3] = if use_lf { post_lf[row_off + rx] } else { pre_lr[row_off + rx] };
    }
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
    let ye = stripe_h + 3;
    for dy in -3..ye {
        let toff = (dy + 3) * AV1_LR_STRIDE;
        av1_lr_pad_row(tmp, toff, pre_lr, post_lf, stride, x0, y0, dy, unit_w, stripe_h, pw, ph, has_top, has_bot);
    }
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
    let nr = sh + 6;
    for r in 0..nr {
        let off = r * AV1_LR_STRIDE;
        for i in 0..uw {
            var s: i32 = 16384 + (sc.tmp[off + i + 3] as! i32) * 128;
            for k in 0..7 {
                s += (sc.tmp[off + i + k] as! i32) * p.fh[k];
            }
            sc.hor[off + i] = iclip((s + 4) >> 3, 0, 8191) as! u16;
        }
    }
    for j in 0..sh {
        let doff = (y0 + j) * stride + x0;
        for i in 0..uw {
            var s: i32 = -262144;
            for k in 0..7 {
                s += (sc.hor[(j + k) * AV1_LR_STRIDE + i] as! i32) * p.fv[k];
            }
            dst[doff + i] = clamp_u8((s + 1024) >> 11);
        }
    }
}

fn av1_lr_boxsum3(sc: Av1LrScratch&, w: i32, h: i32) {
    let s = AV1_LR_STRIDE;
    for x in 1..(w - 1) {
        var a: i32 = sc.tmp[s + x]; var a2 = a * a;
        var b: i32 = sc.tmp[2 * s + x]; var b2 = b * b;
        var row = 1;
        while row < h - 3 {
            let c: i32 = sc.tmp[(row + 2) * s + x];
            let c2 = c * c;
            sc.sum[row * s + x] = a + b + c;
            sc.sumsq[row * s + x] = a2 + b2 + c2;
            a = b; a2 = b2; b = c; b2 = c2;
            row += 1;
        }
    }
    var row = 1;
    while row < h - 3 {
        let off = row * s;
        var a = sc.sum[off + 1]; var a2 = sc.sumsq[off + 1];
        var b = sc.sum[off + 2]; var b2 = sc.sumsq[off + 2];
        for x in 2..(w - 2) {
            let c = sc.sum[off + x + 1]; let c2 = sc.sumsq[off + x + 1];
            sc.sum[off + x] = a + b + c;
            sc.sumsq[off + x] = a2 + b2 + c2;
            a = b; a2 = b2; b = c; b2 = c2;
        }
        row += 1;
    }
}

fn av1_lr_boxsum5(sc: Av1LrScratch&, w: i32, h: i32) {
    let s = AV1_LR_STRIDE;
    for x in 0..w {
        var a: i32 = sc.tmp[x]; var a2 = a * a;
        var b: i32 = sc.tmp[s + x]; var b2 = b * b;
        var c: i32 = sc.tmp[2 * s + x]; var c2 = c * c;
        var d: i32 = sc.tmp[3 * s + x]; var d2 = d * d;
        var row = 1;
        while row < h - 3 {
            let e: i32 = sc.tmp[(row + 3) * s + x];
            let e2 = e * e;
            sc.sum[row * s + x] = a + b + c + d + e;
            sc.sumsq[row * s + x] = a2 + b2 + c2 + d2 + e2;
            a = b; a2 = b2; b = c; b2 = c2; c = d; c2 = d2; d = e; d2 = e2;
            row += 1;
        }
    }
    var row = 1;
    while row < h - 3 {
        let off = row * s;
        var a = sc.sum[off];     var a2 = sc.sumsq[off];
        var b = sc.sum[off + 1]; var b2 = sc.sumsq[off + 1];
        var c = sc.sum[off + 2]; var c2 = sc.sumsq[off + 2];
        var d = sc.sum[off + 3]; var d2 = sc.sumsq[off + 3];
        for x in 2..(w - 2) {
            let e = sc.sum[off + x + 2]; let e2 = sc.sumsq[off + x + 2];
            sc.sum[off + x] = a + b + c + d + e;
            sc.sumsq[off + x] = a2 + b2 + c2 + d2 + e2;
            a = b; a2 = b2; b = c; b2 = c2; c = d; c2 = d2; d = e; d2 = e2;
        }
        row += 1;
    }
}

fn av1_lr_sgr_six_n(p: const i32[:], idx: i64) -> i32 {
    let s = AV1_LR_STRIDE;
    return (p[idx - s] + p[idx + s]) * 6 +
           (p[idx - 1 - s] + p[idx - 1 + s] + p[idx + 1 - s] + p[idx + 1 + s]) * 5;
}

fn av1_lr_sgr_eight_n(p: const i32[:], idx: i64) -> i32 {
    let s = AV1_LR_STRIDE;
    return (p[idx] + p[idx - 1] + p[idx + 1] + p[idx - s] + p[idx + s]) * 4 +
           (p[idx - 1 - s] + p[idx - 1 + s] + p[idx + 1 - s] + p[idx + 1 + s]) * 3;
}

fn av1_lr_sgr_finish5(sc: Av1LrScratch&, dst: i32[:], uw: i32, sh: i32) {
    let s = AV1_LR_STRIDE;
    var j: i32 = 0;
    while j < sh - 1 {
        let off = (j + 2) * s + 3;
        let soff = (j + 3) * s + 3;
        let doff = j * s;
        for i in 0..uw {
            let a = av1_lr_sgr_six_n(sc.sum, off + i);
            let b = av1_lr_sgr_six_n(sc.sumsq, off + i);
            dst[doff + i] = (b - a * sc.tmp[soff + i] + 256) >> 9;
        }
        let off1 = (j + 3) * s + 3;
        let soff1 = (j + 4) * s + 3;
        let doff1 = (j + 1) * s;
        for i in 0..uw {
            let a = sc.sum[off1 + i] * 6 + (sc.sum[off1 + i - 1] + sc.sum[off1 + i + 1]) * 5;
            let b = sc.sumsq[off1 + i] * 6 + (sc.sumsq[off1 + i - 1] + sc.sumsq[off1 + i + 1]) * 5;
            dst[doff1 + i] = (b - a * sc.tmp[soff1 + i] + 128) >> 8;
        }
        j += 2;
    }
    if j + 1 == sh {
        let off = (j + 2) * s + 3;
        let soff = (j + 3) * s + 3;
        let doff = j * s;
        for i in 0..uw {
            let a = av1_lr_sgr_six_n(sc.sum, off + i);
            let b = av1_lr_sgr_six_n(sc.sumsq, off + i);
            dst[doff + i] = (b - a * sc.tmp[soff + i] + 256) >> 9;
        }
    }
}

fn av1_lr_selfguided(sc: Av1LrScratch&, dst: i32[:], uw: i32, sh: i32, n: i32, sp: u32) {
    let step:     i32 = if n == 25 { 2 } else { 1 };
    let one_by_x: u64 = if n == 25 { 164 } else { 455 };
    if n == 25 { av1_lr_boxsum5(sc, uw + 6, sh + 6); } else { av1_lr_boxsum3(sc, uw + 6, sh + 6); }
    let s = AV1_LR_STRIDE;
    var r: i32 = -1;
    while r < sh + 1 {
        let roff = (r + 2) * s + 3;
        for i in -1..(uw + 1) {
            let a = sc.sumsq[roff + i];
            let b = sc.sum[roff + i];
            let p: u64 = imax(a * n - b * b, 0) as! u64;
            let z: i32 = ((p * sp + 524288) >> 20) as! i32;
            let x: u64 = AV1_SGR_X_BY_X[imin(z, 255)];
            sc.sumsq[roff + i] = ((x * (b as! u64) * one_by_x + 2048) >> 12) as! i32;
            sc.sum[roff + i] = x as! i32;
        }
        r += step;
    }
    if n == 25 { av1_lr_sgr_finish5(sc, dst, uw, sh); return; }
    for j in 0..sh {
        let off = (j + 2) * s + 3;
        let soff = (j + 3) * s + 3;
        let doff = j * s;
        for i in 0..uw {
            let a = av1_lr_sgr_eight_n(sc.sum, off + i);
            let b = av1_lr_sgr_eight_n(sc.sumsq, off + i);
            dst[doff + i] = (b - a * sc.tmp[soff + i] + 256) >> 9;
        }
    }
}

fn av1_lr_sgr_apply(sc: Av1LrScratch&, dst: u8[:], stride: i64, x0: i32, y0: i32, uw: i32, sh: i32, p: const Av1LrExecParams&) {
    if p.s0 != 0 { av1_lr_selfguided(sc, sc.d0, uw, sh, 25, p.s0); }
    if p.s1 != 0 { av1_lr_selfguided(sc, sc.d1, uw, sh, 9, p.s1); }
    let w0: i32 = p.w0;
    let w1: i32 = p.w1;
    let ls = AV1_LR_STRIDE;
    for j in 0..sh {
        let doff = (y0 + j) * stride + x0;
        for i in 0..uw {
            var v: i32 = 0;
            if p.s0 != 0 { v += w0 * sc.d0[j * ls + i]; }
            if p.s1 != 0 { v += w1 * sc.d1[j * ls + i]; }
            dst[doff + i] = clamp_u8(dst[doff + i] + ((v + 1024) >> 11));
        }
    }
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
    var sh = imin(first_h, row_h - cy);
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
        sh = imin(next_h, row_h - cy);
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
        let row_h = imin(next_y - not_last * (8 >> (ss_ver as! u32)), ph);
        let y_stripe: i32 = ((sby << sb_shift) >> (ss_ver as! u32)) - off_y;
        av1_lr_sbrow_plane(sc, dst_p, pre_p, post_lf_p, stride, y_stripe, pw, ph, row_h, plane, ss_hor, ss_ver, ulog2, sr_sb128w, lr_masks);
    }
}

fn av1_lr_pad_row_u16(
    tmp:      u16[:],
    toff:     i64,
    pre_lr:   const u16[:],
    post_lf:  const u16[:],
    stride:   i64,
    x0:       i32,
    y0:       i32,
    dy:       i32,
    unit_w:   i32,
    stripe_h: i32,
    pw:       i32,
    ph:       i32,
    has_top:  bool,
    has_bot:  bool,
) {
    let use_top = has_top && dy < 0;
    let use_bot = has_bot && dy >= stripe_h;
    var ry: i32 = iclip(y0 + dy, y0, y0 + stripe_h - 1);
    if use_top {
        ry = y0 + (if dy == -1 { -1 } else { -2 });
    } else if use_bot {
        let off: i32 = if dy == stripe_h { 0 } else { 1 };
        ry = imin(ph - 1, y0 + stripe_h + off);
    }
    let use_lf = use_top || use_bot;
    let row_off = ry * stride;
    let xe = unit_w + 3;
    for dx in -3..xe {
        let rx = iclip(x0 + dx, 0, pw - 1);
        tmp[toff + dx + 3] = if use_lf { post_lf[row_off + rx] } else { pre_lr[row_off + rx] };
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
    let ye = stripe_h + 3;
    for dy in -3..ye {
        let toff = (dy + 3) * AV1_LR_STRIDE;
        av1_lr_pad_row_u16(tmp, toff, pre_lr, post_lf, stride, x0, y0, dy, unit_w, stripe_h, pw, ph, has_top, has_bot);
    }
}

fn av1_lr_wiener_u16(sc: Av1LrScratch&, dst: u16[:], stride: i64, x0: i32, y0: i32, uw: i32, sh: i32, p: const Av1LrExecParams&, bd: i32, max_px: i32) {
    let nr = sh + 6;
    let hor_off: i32 = 1 << ((bd + 6) as! u32);
    let hor_max: i32 = (1 << ((bd + 5) as! u32)) - 1;
    let ver_off: i32 = -((1 as! i32) << ((bd + 10) as! u32));
    for r in 0..nr {
        let off = r * AV1_LR_STRIDE;
        for i in 0..uw {
            var s: i32 = hor_off + (sc.tmp16[off + i + 3] as! i32) * 128;
            for k in 0..7 {
                s += (sc.tmp16[off + i + k] as! i32) * p.fh[k];
            }
            sc.hor[off + i] = iclip((s + 4) >> 3, 0, hor_max) as! u16;
        }
    }
    for j in 0..sh {
        let doff = (y0 + j) * stride + x0;
        for i in 0..uw {
            var s: i32 = ver_off;
            for k in 0..7 {
                s += (sc.hor[(j + k) * AV1_LR_STRIDE + i] as! i32) * p.fv[k];
            }
            dst[doff + i] = iclip((s + 1024) >> 11, 0, max_px) as! u16;
        }
    }
}

fn av1_lr_boxsum3_u16(sc: Av1LrScratch&, w: i32, h: i32) {
    let s = AV1_LR_STRIDE;
    for x in 1..(w - 1) {
        var a: i32 = sc.tmp16[s + x]; var a2 = a * a;
        var b: i32 = sc.tmp16[2 * s + x]; var b2 = b * b;
        var row = 1;
        while row < h - 3 {
            let c: i32 = sc.tmp16[(row + 2) * s + x];
            let c2 = c * c;
            sc.sum[row * s + x] = a + b + c;
            sc.sumsq[row * s + x] = a2 + b2 + c2;
            a = b; a2 = b2; b = c; b2 = c2;
            row += 1;
        }
    }
    var row = 1;
    while row < h - 3 {
        let off = row * s;
        var a = sc.sum[off + 1]; var a2 = sc.sumsq[off + 1];
        var b = sc.sum[off + 2]; var b2 = sc.sumsq[off + 2];
        for x in 2..(w - 2) {
            let c = sc.sum[off + x + 1]; let c2 = sc.sumsq[off + x + 1];
            sc.sum[off + x] = a + b + c;
            sc.sumsq[off + x] = a2 + b2 + c2;
            a = b; a2 = b2; b = c; b2 = c2;
        }
        row += 1;
    }
}

fn av1_lr_boxsum5_u16(sc: Av1LrScratch&, w: i32, h: i32) {
    let s = AV1_LR_STRIDE;
    for x in 0..w {
        var a: i32 = sc.tmp16[x]; var a2 = a * a;
        var b: i32 = sc.tmp16[s + x]; var b2 = b * b;
        var c: i32 = sc.tmp16[2 * s + x]; var c2 = c * c;
        var d: i32 = sc.tmp16[3 * s + x]; var d2 = d * d;
        var row = 1;
        while row < h - 3 {
            let e: i32 = sc.tmp16[(row + 3) * s + x];
            let e2 = e * e;
            sc.sum[row * s + x] = a + b + c + d + e;
            sc.sumsq[row * s + x] = a2 + b2 + c2 + d2 + e2;
            a = b; a2 = b2; b = c; b2 = c2; c = d; c2 = d2; d = e; d2 = e2;
            row += 1;
        }
    }
    var row = 1;
    while row < h - 3 {
        let off = row * s;
        var a = sc.sum[off];     var a2 = sc.sumsq[off];
        var b = sc.sum[off + 1]; var b2 = sc.sumsq[off + 1];
        var c = sc.sum[off + 2]; var c2 = sc.sumsq[off + 2];
        var d = sc.sum[off + 3]; var d2 = sc.sumsq[off + 3];
        for x in 2..(w - 2) {
            let e = sc.sum[off + x + 2]; let e2 = sc.sumsq[off + x + 2];
            sc.sum[off + x] = a + b + c + d + e;
            sc.sumsq[off + x] = a2 + b2 + c2 + d2 + e2;
            a = b; a2 = b2; b = c; b2 = c2; c = d; c2 = d2; d = e; d2 = e2;
        }
        row += 1;
    }
}

fn av1_lr_sgr_finish5_u16(sc: Av1LrScratch&, dst: i32[:], uw: i32, sh: i32) {
    let s = AV1_LR_STRIDE;
    var j: i32 = 0;
    while j < sh - 1 {
        let off = (j + 2) * s + 3;
        let soff = (j + 3) * s + 3;
        let doff = j * s;
        for i in 0..uw {
            let a = av1_lr_sgr_six_n(sc.sum, off + i);
            let b = av1_lr_sgr_six_n(sc.sumsq, off + i);
            dst[doff + i] = (b - a * (sc.tmp16[soff + i]) + 256) >> 9;
        }
        let off1 = (j + 3) * s + 3;
        let soff1 = (j + 4) * s + 3;
        let doff1 = (j + 1) * s;
        for i in 0..uw {
            let a = sc.sum[off1 + i] * 6 + (sc.sum[off1 + i - 1] + sc.sum[off1 + i + 1]) * 5;
            let b = sc.sumsq[off1 + i] * 6 + (sc.sumsq[off1 + i - 1] + sc.sumsq[off1 + i + 1]) * 5;
            dst[doff1 + i] = (b - a * (sc.tmp16[soff1 + i]) + 128) >> 8;
        }
        j += 2;
    }
    if j + 1 == sh {
        let off = (j + 2) * s + 3;
        let soff = (j + 3) * s + 3;
        let doff = j * s;
        for i in 0..uw {
            let a = av1_lr_sgr_six_n(sc.sum, off + i);
            let b = av1_lr_sgr_six_n(sc.sumsq, off + i);
            dst[doff + i] = (b - a * (sc.tmp16[soff + i]) + 256) >> 9;
        }
    }
}

fn av1_lr_selfguided_u16(sc: Av1LrScratch&, dst: i32[:], uw: i32, sh: i32, n: i32, sp: u32, bd: i32) {
    let step:     i32 = if n == 25 { 2 } else { 1 };
    let one_by_x: u64 = if n == 25 { 164 } else { 455 };
    if n == 25 { av1_lr_boxsum5_u16(sc, uw + 6, sh + 6); } else { av1_lr_boxsum3_u16(sc, uw + 6, sh + 6); }
    let bd_min8 = bd - 8;
    let sh1: u32 = bd_min8 as! u32;
    let sh2: u32 = (2 * bd_min8) as! u32;
    let r1:  i32 = (1 << sh1) >> 1;
    let r2:  i32 = (1 << sh2) >> 1;
    let s = AV1_LR_STRIDE;
    var r: i32 = -1;
    while r < sh + 1 {
        let roff = (r + 2) * s + 3;
        for i in -1..(uw + 1) {
            let a = sc.sumsq[roff + i];
            let b = sc.sum[roff + i];
            let a_s = (a + r2) >> sh2;
            let b_s = (b + r1) >> sh1;
            let p: u64 = imax(a_s * n - b_s * b_s, 0) as! u64;
            let z: i32 = ((p * sp + 524288) >> 20) as! i32;
            let x: u64 = AV1_SGR_X_BY_X[imin(z, 255)];
            sc.sumsq[roff + i] = ((x * (b as! u64) * one_by_x + 2048) >> 12) as! i32;
            sc.sum[roff + i] = x as! i32;
        }
        r += step;
    }
    if n == 25 { av1_lr_sgr_finish5_u16(sc, dst, uw, sh); return; }
    for j in 0..sh {
        let off = (j + 2) * s + 3;
        let soff = (j + 3) * s + 3;
        let doff = j * s;
        for i in 0..uw {
            let a = av1_lr_sgr_eight_n(sc.sum, off + i);
            let b = av1_lr_sgr_eight_n(sc.sumsq, off + i);
            dst[doff + i] = (b - a * (sc.tmp16[soff + i]) + 256) >> 9;
        }
    }
}

fn av1_lr_sgr_apply_u16(sc: Av1LrScratch&, dst: u16[:], stride: i64, x0: i32, y0: i32, uw: i32, sh: i32, p: const Av1LrExecParams&, bd: i32, max_px: i32) {
    if p.s0 != 0 { av1_lr_selfguided_u16(sc, sc.d0, uw, sh, 25, p.s0, bd); }
    if p.s1 != 0 { av1_lr_selfguided_u16(sc, sc.d1, uw, sh, 9, p.s1, bd); }
    let w0: i32 = p.w0;
    let w1: i32 = p.w1;
    let ls = AV1_LR_STRIDE;
    for j in 0..sh {
        let doff = (y0 + j) * stride + x0;
        for i in 0..uw {
            var v: i32 = 0;
            if p.s0 != 0 { v += w0 * sc.d0[j * ls + i]; }
            if p.s1 != 0 { v += w1 * sc.d1[j * ls + i]; }
            dst[doff + i] = iclip((dst[doff + i]) + ((v + 1024) >> 11), 0, max_px) as! u16;
        }
    }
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
    var sh = imin(first_h, row_h - cy);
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
        sh = imin(next_h, row_h - cy);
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
        let row_h = imin(next_y - not_last * (8 >> (ss_ver as! u32)), ph);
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
