// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 inter motion compensation, warped affine MC, compound/OBMC/interintra blending, wedge masks, and resize.
namespace kometa_video;

fn av1_subpel_tap_off(flt: i32, subpel: i32, sz: i64) -> i64 {
    if subpel == 0 { return -1; }
    let set_idx: i32 = if sz > 4 { flt } else { 3 + (flt & 1) };
    return (set_idx * 15 + (subpel - 1)) * 8;
}

fn av1_tap8_u8(src: const u8[:], off: i64, s: i64, foff: i64) -> i32 {
    return AV1_MC_SUBPEL_FILTERS[foff] * (src[off - 3 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 1] * (src[off - 2 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 2] * (src[off - s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 3] * (src[off] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 4] * (src[off + s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 5] * (src[off + 2 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 6] * (src[off + 3 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 7] * (src[off + 4 * s] as! i32);
}

fn av1_tap8_i16(src: const i16[:], off: i64, s: i64, foff: i64) -> i32 {
    return AV1_MC_SUBPEL_FILTERS[foff] * (src[off - 3 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 1] * (src[off - 2 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 2] * (src[off - s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 3] * (src[off] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 4] * (src[off + s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 5] * (src[off + 2 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 6] * (src[off + 3 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 7] * (src[off + 4 * s] as! i32);
}

fn av1_mc_put_8tap_hv(
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
    fh_off:     i64,
    fv_off:     i64,
    mid:        i16[:],
) {
    var so = src_off - src_stride * 3;
    var m_off: i64 = 0;
    for _ in h + 7 {
        for x in w { mid[m_off + x] = ((av1_tap8_u8(src, so + x, 1, fh_off) + 2) >> 2) as! i16; }
        m_off += 128;
        so += src_stride;
    }
    m_off = 128 * 3;
    var doff = dst_off;
    for _ in h {
        for x in w { dst[doff + x] = clamp_u8((av1_tap8_i16(mid, m_off + x, 128, fv_off) + 512) >> 10); }
        m_off += 128;
        doff += dst_stride;
    }
}

fn av1_mc_put_copy(dst: u8[:], dst_off: i64, ds: i64, src: const u8[:], src_off: i64, ss: i64, w: i64, h: i64) {
    var doff = dst_off;
    var soff = src_off;
    for _ in h {
        for x in w { dst[doff + x] = src[soff + x]; }
        doff += ds;
        soff += ss;
    }
}

fn av1_mc_put_1d(
    dst:     u8[:],
    dst_off: i64,
    ds:      i64,
    src:     const u8[:],
    src_off: i64,
    ss:      i64,
    w:       i64,
    h:       i64,
    foff:    i64,
    tap_s:   i64,
    rnd:     i32,
) {
    var doff = dst_off;
    var soff = src_off;
    for _ in h {
        for x in w { dst[doff + x] = clamp_u8((av1_tap8_u8(src, soff + x, tap_s, foff) + rnd) >> 6); }
        doff += ds;
        soff += ss;
    }
}

fn av1_mc_put_bilin_hv(
    dst:     u8[:],
    dst_off: i64,
    ds:      i64,
    src:     const u8[:],
    src_off: i64,
    ss:      i64,
    w:       i64,
    h:       i64,
    mx:      i32,
    my:      i32,
    mid:     i16[:],
) {
    var soff = src_off;
    var m_off: i64 = 0;
    for _ in h + 1 {
        for x in w {
            let p0: i32 = src[soff + x];
            let p1: i32 = src[soff + x + 1];
            mid[m_off + x] = (16 * p0 + mx * (p1 - p0)) as! i16;
        }
        m_off += 128;
        soff += ss;
    }
    m_off = 0;
    var doff = dst_off;
    for _ in h {
        for x in w {
            let m0: i32 = mid[m_off + x];
            let m1: i32 = mid[m_off + x + 128];
            dst[doff + x] = clamp_u8((16 * m0 + my * (m1 - m0) + 128) >> 8);
        }
        m_off += 128;
        doff += ds;
    }
}

fn av1_mc_put_bilin_1d(
    dst:     u8[:],
    dst_off: i64,
    ds:      i64,
    src:     const u8[:],
    src_off: i64,
    ss:      i64,
    w:       i64,
    h:       i64,
    m:       i32,
    tap_s:   i64,
) {
    var doff = dst_off;
    var soff = src_off;
    for _ in h {
        for x in w {
            let p0: i32 = src[soff + x];
            let p1: i32 = src[soff + x + tap_s];
            dst[doff + x] = clamp_u8((16 * p0 + m * (p1 - p0) + 8) >> 4);
        }
        doff += ds;
        soff += ss;
    }
}

fn av1_mc_put(
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
    mx:         i32,
    my:         i32,
    flt_h:      i32,
    flt_v:      i32,
    mid:        i16[:],
) {
    if flt_h == AV1_FILTER_BILINEAR {
        if mx != 0 && my != 0 { av1_mc_put_bilin_hv(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, mx, my, mid); }
        else if mx != 0 { av1_mc_put_bilin_1d(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, mx, 1); }
        else if my != 0 { av1_mc_put_bilin_1d(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, my, src_stride); }
        else { av1_mc_put_copy(dst, dst_off, dst_stride, src, src_off, src_stride, w, h); }
        return;
    }
    let fh_off = av1_subpel_tap_off(flt_h, mx, w);
    let fv_off = av1_subpel_tap_off(flt_v, my, h);
    if fh_off >= 0 && fv_off >= 0 {
        av1_mc_put_8tap_hv(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, fh_off, fv_off, mid);
    } else if fh_off >= 0 {
        av1_mc_put_1d(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, fh_off, 1, 34);
    } else if fv_off >= 0 {
        av1_mc_put_1d(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, fv_off, src_stride, 32);
    } else {
        av1_mc_put_copy(dst, dst_off, dst_stride, src, src_off, src_stride, w, h);
    }
}

fn av1_mc_prep_hv(tmp: i16[:], src: const u8[:], src_off: i64, ss: i64, w: i64, h: i64, fh_off: i64, fv_off: i64, mid: i16[:]) {
    var soff = src_off - ss * 3;
    var m_off: i64 = 0;
    for _ in h + 7 {
        for x in w { mid[m_off + x] = ((av1_tap8_u8(src, soff + x, 1, fh_off) + 2) >> 2) as! i16; }
        m_off += 128;
        soff += ss;
    }
    m_off = 128 * 3;
    var toff: i64 = 0;
    for _ in h {
        for x in w { tmp[toff + x] = ((av1_tap8_i16(mid, m_off + x, 128, fv_off) + 32) >> 6) as! i16; }
        m_off += 128;
        toff += w;
    }
}

fn av1_mc_prep_1d(tmp: i16[:], src: const u8[:], src_off: i64, ss: i64, w: i64, h: i64, foff: i64, tap_s: i64) {
    var soff = src_off;
    var toff: i64 = 0;
    for _ in h {
        for x in w { tmp[toff + x] = ((av1_tap8_u8(src, soff + x, tap_s, foff) + 2) >> 2) as! i16; }
        toff += w;
        soff += ss;
    }
}

fn av1_mc_prep_copy(tmp: i16[:], src: const u8[:], src_off: i64, ss: i64, w: i64, h: i64) {
    var soff = src_off;
    var toff: i64 = 0;
    for _ in h {
        for x in w {
            let px: i32 = src[soff + x];
            tmp[toff + x] = (px << 4) as! i16;
        }
        toff += w;
        soff += ss;
    }
}

fn av1_mc_prep_bilin_hv(tmp: i16[:], src: const u8[:], src_off: i64, ss: i64, w: i64, h: i64, mx: i32, my: i32, mid: i16[:]) {
    var soff = src_off;
    var m_off: i64 = 0;
    for _ in h + 1 {
        for x in w {
            let p0: i32 = src[soff + x];
            let p1: i32 = src[soff + x + 1];
            mid[m_off + x] = (16 * p0 + mx * (p1 - p0)) as! i16;
        }
        m_off += 128;
        soff += ss;
    }
    m_off = 0;
    var toff: i64 = 0;
    for _ in h {
        for x in w {
            let m0: i32 = mid[m_off + x];
            let m1: i32 = mid[m_off + x + 128];
            tmp[toff + x] = ((16 * m0 + my * (m1 - m0) + 8) >> 4) as! i16;
        }
        m_off += 128;
        toff += w;
    }
}

fn av1_mc_prep_bilin_1d(tmp: i16[:], src: const u8[:], src_off: i64, ss: i64, w: i64, h: i64, m: i32, tap_s: i64) {
    var soff = src_off;
    var toff: i64 = 0;
    for _ in h {
        for x in w {
            let p0: i32 = src[soff + x];
            let p1: i32 = src[soff + x + tap_s];
            tmp[toff + x] = (16 * p0 + m * (p1 - p0)) as! i16;
        }
        toff += w;
        soff += ss;
    }
}

fn av1_mc_prep(
    tmp:        i16[:],
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
    mx:         i32,
    my:         i32,
    flt_h:      i32,
    flt_v:      i32,
    mid:        i16[:],
) {
    if flt_h == AV1_FILTER_BILINEAR {
        if mx != 0 && my != 0 { av1_mc_prep_bilin_hv(tmp, src, src_off, src_stride, w, h, mx, my, mid); }
        else if mx != 0 { av1_mc_prep_bilin_1d(tmp, src, src_off, src_stride, w, h, mx, 1); }
        else if my != 0 { av1_mc_prep_bilin_1d(tmp, src, src_off, src_stride, w, h, my, src_stride); }
        else { av1_mc_prep_copy(tmp, src, src_off, src_stride, w, h); }
        return;
    }
    let fh_off = av1_subpel_tap_off(flt_h, mx, w);
    let fv_off = av1_subpel_tap_off(flt_v, my, h);
    if fh_off >= 0 && fv_off >= 0 { av1_mc_prep_hv(tmp, src, src_off, src_stride, w, h, fh_off, fv_off, mid); }
    else if fh_off >= 0 { av1_mc_prep_1d(tmp, src, src_off, src_stride, w, h, fh_off, 1); }
    else if fv_off >= 0 { av1_mc_prep_1d(tmp, src, src_off, src_stride, w, h, fv_off, src_stride); }
    else { av1_mc_prep_copy(tmp, src, src_off, src_stride, w, h); }
}

fn av1_scaled_fill_row(mid: i16[:], row_i: i64, src: const u8[:], soff: i64, w: i64, mx: i32, dx: i32, flt_h: i32) {
    var imx = mx;
    var ioff: i64 = 0;
    let m_off = row_i * 128;
    for x in w {
        let phase = imx >> 6;
        if flt_h == AV1_FILTER_BILINEAR {
            let p0: i32 = src[soff + ioff];
            let p1: i32 = if phase != 0 { src[soff + ioff + 1] } else { p0 };
            mid[m_off + x] = (16 * p0 + phase * (p1 - p0)) as! i16;
        } else {
            let fh = av1_subpel_tap_off(flt_h, phase, w);
            if fh >= 0 {
                mid[m_off + x] = ((av1_tap8_u8(src, soff + ioff, 1, fh) + 2) >> 2) as! i16;
            } else {
                let px: i32 = src[soff + ioff];
                mid[m_off + x] = (px << 4) as! i16;
            }
        }
        imx += dx;
        ioff += imx >> 10;
        imx = imx & 0x3ff;
    }
}

fn av1_scaled_tap8_v(mid: const i16[:], ring: const i64[8]&, x: i64, fv_off: i64) -> i32 {
    var acc: i32 = 0;
    for k in 8 { acc += AV1_MC_SUBPEL_FILTERS[fv_off + k] * (mid[ring[k] * 128 + x] as! i32); }
    return acc;
}

fn av1_mc_scaled_bilin(
    dst:        u8[:],
    tmp:        i16[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
    mx:         i32,
    my0:        i32,
    dx:         i32,
    dy:         i32,
    mid:        i16[:],
    is_prep:    bool,
) {
    var in_y: i32 = -2;
    var soff = src_off;
    var doff = dst_off;
    var toff: i64 = 0;
    var my = my0;
    for _ in h {
        let sy = my >> 10;
        while in_y < sy {
            av1_scaled_fill_row(mid, in_y & 1, src, soff, w, mx, dx, AV1_FILTER_BILINEAR);
            soff += src_stride;
            in_y += 1;
        }
        let m1_off: i64 = (sy & 1) * 128;
        let m2_off: i64 = ((sy + 1) & 1) * 128;
        let dmy = (my & 0x3ff) >> 6;
        for x in w {
            let a: i32 = mid[m1_off + x];
            let b: i32 = mid[m2_off + x];
            let v = 16 * a + dmy * (b - a);
            if is_prep { tmp[toff + x] = ((v + 8) >> 4) as! i16; }
            else { dst[doff + x] = clamp_u8((v + 128) >> 8); }
        }
        my += dy;
        doff += dst_stride;
        toff += w;
    }
}

fn av1_mc_scaled_row_prep(tmp: i16[:], toff: i64, mid: const i16[:], ring: const i64[8]&, w: i64, fv_off: i64) {
    let r3 = ring[3] * 128;
    if fv_off >= 0 {
        for x in w { tmp[toff + x] = ((av1_scaled_tap8_v(mid, ring, x, fv_off) + 32) >> 6) as! i16; }
    } else {
        for x in w { tmp[toff + x] = mid[r3 + x]; }
    }
}

fn av1_mc_scaled_row(
    dst:     u8[:],
    tmp:     i16[:],
    doff:    i64,
    toff:    i64,
    mid:     const i16[:],
    ring:    const i64[8]&,
    w:       i64,
    fv_off:  i64,
    is_prep: bool,
) {
    if is_prep {
        av1_mc_scaled_row_prep(tmp, toff, mid, ring, w, fv_off);
        return;
    }
    let r3 = ring[3] * 128;
    if fv_off >= 0 {
        for x in w { dst[doff + x] = clamp_u8((av1_scaled_tap8_v(mid, ring, x, fv_off) + 512) >> 10); }
    } else {
        for x in w { dst[doff + x] = clamp_u8((mid[r3 + x] + 8) >> 4); }
    }
}

fn av1_mc_scaled(
    dst:        u8[:],
    tmp:        i16[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
    mx:         i32,
    my0:        i32,
    dx:         i32,
    dy:         i32,
    flt_h:      i32,
    flt_v:      i32,
    mid:        i16[:],
    is_prep:    bool,
) {
    if flt_h == AV1_FILTER_BILINEAR {
        av1_mc_scaled_bilin(dst, tmp, dst_off, dst_stride, src, src_off, src_stride, w, h, mx, my0, dx, dy, mid, is_prep);
        return;
    }
    var ring: i64[8] = [0, 1, 2, 3, 4, 5, 6, 7];
    var in_y: i32    = -8;
    var soff = src_off - src_stride * 3;
    var doff = dst_off;
    var toff: i64 = 0;
    var my = my0;
    for _ in h {
        let sy = my >> 10;
        let fv_off = av1_subpel_tap_off(flt_v, (my & 0x3ff) >> 6, h);
        while in_y < sy {
            let recycled = ring[0];
            for k in 7 { ring[k] = ring[k + 1]; }
            ring[7] = recycled;
            av1_scaled_fill_row(mid, recycled, src, soff, w, mx, dx, flt_h);
            soff += src_stride;
            in_y += 1;
        }
        av1_mc_scaled_row(dst, tmp, doff, toff, mid, ring, w, fv_off, is_prep);
        my += dy;
        doff += dst_stride;
        toff += w;
    }
}

fn av1_warp_tap8_u8(src: const u8[:], off: i64, s: i64, tmx: i32) -> i32 {
    let idx = iclip(64 + ((tmx + 512) >> 10), 0, 192);
    let foff: i64 = idx * 8;
    return AV1_MC_WARP_FILTER[foff] * (src[off - 3 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 1] * (src[off - 2 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 2] * (src[off - s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 3] * (src[off] as! i32) +
           AV1_MC_WARP_FILTER[foff + 4] * (src[off + s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 5] * (src[off + 2 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 6] * (src[off + 3 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 7] * (src[off + 4 * s] as! i32);
}

fn av1_warp_tap8_i16(src: const i16[:], off: i64, s: i64, tmy: i32) -> i32 {
    let idx = iclip(64 + ((tmy + 512) >> 10), 0, 192);
    let foff: i64 = idx * 8;
    return AV1_MC_WARP_FILTER[foff] * (src[off - 3 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 1] * (src[off - 2 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 2] * (src[off - s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 3] * (src[off] as! i32) +
           AV1_MC_WARP_FILTER[foff + 4] * (src[off + s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 5] * (src[off + 2 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 6] * (src[off + 3 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 7] * (src[off + 4 * s] as! i32);
}

fn av1_warp_8x8(
    dst:        u8[:],
    tmp:        i16[:],
    dst_off:    i64,
    dst_stride: i64,
    tmp_off:    i64,
    tmp_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    abcd:       const i32[4]&,
    mx0:        i32,
    my0:        i32,
    is_prep:    bool,
) {
    var mid: i16[120] = [0; 120];
    var soff = src_off - 3 * src_stride;
    var mx = mx0;
    for y in 15 {
        var tmx = mx;
        let m_off = y * 8;
        for x in 8 {
            mid[m_off + x] = ((av1_warp_tap8_u8(src, soff + x, 1, tmx) + 4) >> 3) as! i16;
            tmx += abcd[0];
        }
        mx += abcd[1];
        soff += src_stride;
    }
    var m_off: i64 = 24;
    var doff = dst_off;
    var toff = tmp_off;
    var my = my0;
    for _ in 8 {
        var tmy = my;
        for x in 8 {
            let s = av1_warp_tap8_i16(mid[..], m_off + x, 8, tmy);
            if is_prep { tmp[toff + x] = ((s + 64) >> 7) as! i16; }
            else { dst[doff + x] = clamp_u8((s + 1024) >> 11); }
            tmy += abcd[2];
        }
        my += abcd[3];
        m_off += 8;
        doff += dst_stride;
        toff += tmp_stride;
    }
}

simd fn av1_comp_avg(dst: u8[:], dst_off: i64, stride: i64, t1: const i16[:], t2: const i16[:], w: i64, h: i64) {
    var doff = dst_off;
    var toff: i64 = 0;
    for _ in h {
        for x in w { dst[doff + x] = clamp_u8((t1[toff + x] + t2[toff + x] + 16) >> 5); }
        toff += w;
        doff += stride;
    }
}

simd fn av1_comp_w_avg(dst: u8[:], dst_off: i64, stride: i64, t1: const i16[:], t2: const i16[:], w: i64, h: i64, wt: i32) {
    var doff = dst_off;
    var toff: i64 = 0;
    let w2 = 16 - wt;
    for _ in h {
        for x in w { dst[doff + x] = clamp_u8((t1[toff + x] * wt + t2[toff + x] * w2 + 128) >> 8); }
        toff += w;
        doff += stride;
    }
}

simd fn av1_comp_mask(
    dst:      u8[:],
    dst_off:  i64,
    stride:   i64,
    t1:       const i16[:],
    t2:       const i16[:],
    w:        i64,
    h:        i64,
    mask:     const u8[:],
    mask_off: i64,
) {
    var doff = dst_off;
    var toff: i64 = 0;
    var moff = mask_off;
    for _ in h {
        for x in w {
            let m: i32 = mask[moff + x];
            dst[doff + x] = clamp_u8((t1[toff + x] * m + t2[toff + x] * (64 - m) + 512) >> 10);
        }
        toff += w;
        moff += w;
        doff += stride;
    }
}

fn av1_comp_w_mask_sub_row(
    dst:    u8[:],
    doff:   i64,
    t1:     const i16[:],
    t2:     const i16[:],
    toff:   i64,
    mask:   u8[:],
    moff:   i64,
    w:      i64,
    y:      i64,
    sign:   i32,
    ss_ver: bool,
) {
    var x: i64 = 0;
    while x < w {
        let a0: i32 = t1[toff + x];
        let b0: i32 = t2[toff + x];
        let td0 = a0 - b0;
        let a1: i32 = t1[toff + x + 1];
        let b1: i32 = t2[toff + x + 1];
        let td1 = a1 - b1;
        let m0 = imin(38 + ((iabs(td0) + 8) >> 8), 64);
        let m1 = imin(38 + ((iabs(td1) + 8) >> 8), 64);
        dst[doff + x] = clamp_u8((td0 * m0 + b0 * 64 + 512) >> 10);
        dst[doff + x + 1] = clamp_u8((td1 * m1 + b1 * 64 + 512) >> 10);
        if !ss_ver {
            mask[moff + (x >> 1)] = ((m0 + m1 + 1 - sign) >> 1) as! u8;
        } else if (y & 1) != 0 {
            mask[moff + (x >> 1)] = ((m0 + m1 + mask[moff + (x >> 1)] + 2 - sign) >> 2) as! u8;
        } else {
            mask[moff + (x >> 1)] = (m0 + m1) as! u8;
        }
        x += 2;
    }
}

fn av1_comp_w_mask(
    dst:     u8[:],
    dst_off: i64,
    stride:  i64,
    t1:      const i16[:],
    t2:      const i16[:],
    w:       i64,
    h:       i64,
    mask:    u8[:],
    sign:    i32,
    ss_hor:  bool,
    ss_ver:  bool,
) {
    var doff = dst_off;
    var toff: i64 = 0;
    var moff: i64 = 0;
    let mw: i64 = if ss_hor { w >> 1 } else { w };
    for y in h {
        if ss_hor {
            av1_comp_w_mask_sub_row(dst, doff, t1, t2, toff, mask, moff, w, y, sign, ss_ver);
        } else {
            for x in w {
                let a: i32 = t1[toff + x];
                let b: i32 = t2[toff + x];
                let td = a - b;
                let m0 = imin(38 + ((iabs(td) + 8) >> 8), 64);
                dst[doff + x] = clamp_u8((td * m0 + b * 64 + 512) >> 10);
                mask[moff + x] = m0 as! u8;
            }
        }
        toff += w;
        doff += stride;
        if !ss_ver || (y & 1) != 0 { moff += mw; }
    }
}

fn av1_blend(dst: u8[:], dst_off: i64, stride: i64, tmp: const u8[:], w: i64, h: i64, mask: const u8[:], mask_off: i64) {
    var doff = dst_off;
    var toff: i64 = 0;
    var moff = mask_off;
    for _ in h {
        for x in w {
            let a: i32 = dst[doff + x];
            let b: i32 = tmp[toff + x];
            let m: i32 = mask[moff + x];
            dst[doff + x] = ((a * (64 - m) + b * m + 32) >> 6) as! u8;
        }
        doff += stride;
        toff += w;
        moff += w;
    }
}

fn av1_blend_v(dst: u8[:], dst_off: i64, stride: i64, tmp: const u8[:], w: i64, h: i64) {
    var doff = dst_off;
    var toff: i64 = 0;
    let lim = (w * 3) >> 2;
    for _ in h {
        for x in lim {
            let a: i32 = dst[doff + x];
            let b: i32 = tmp[toff + x];
            let m: i32 = AV1_OBMC_MASKS[w + x];
            dst[doff + x] = ((a * (64 - m) + b * m + 32) >> 6) as! u8;
        }
        doff += stride;
        toff += w;
    }
}

fn av1_blend_h(dst: u8[:], dst_off: i64, stride: i64, tmp: const u8[:], w: i64, h: i64) {
    var doff = dst_off;
    var toff: i64 = 0;
    let lim = (h * 3) >> 2;
    for y in lim {
        let m: i32 = AV1_OBMC_MASKS[h + y];
        for x in w {
            let a: i32 = dst[doff + x];
            let b: i32 = tmp[toff + x];
            dst[doff + x] = ((a * (64 - m) + b * m + 32) >> 6) as! u8;
        }
        doff += stride;
        toff += w;
    }
}

fn av1_emu_edge(
    bw:         i64,
    bh:         i64,
    iw:         i64,
    ih:         i64,
    x:          i64,
    y:          i64,
    dst:        u8[:],
    dst_stride: i64,
    ref_px:     const u8[:],
    ref_off:    i64,
    ref_stride: i64,
) {
    let ry = iclip64(y, 0, ih - 1);
    let rx = iclip64(x, 0, iw - 1);
    var rbase: i64 = ref_off + ry * ref_stride + rx;
    let left_ext:  i64 = iclip64(-x, 0, bw - 1);
    let right_ext: i64 = iclip64(x + bw - iw, 0, bw - 1);
    let top_ext:   i64 = iclip64(-y, 0, bh - 1);
    let bot_ext:   i64 = iclip64(y + bh - ih, 0, bh - 1);
    let cw = bw - left_ext - right_ext;
    let ch = bh - top_ext - bot_ext;
    var blk = top_ext * dst_stride;
    for _ in ch {
        for i in cw { dst[blk + left_ext + i] = ref_px[rbase + i]; }
        let lv = dst[blk + left_ext];
        for i in left_ext { dst[blk + i] = lv; }
        let rv = dst[blk + left_ext + cw - 1];
        for i in right_ext { dst[blk + left_ext + cw + i] = rv; }
        rbase += ref_stride;
        blk += dst_stride;
    }
    let first_row = top_ext * dst_stride;
    for ty in top_ext {
        let doff = ty * dst_stride;
        for i in bw { dst[doff + i] = dst[first_row + i]; }
    }
    let last_valid = (top_ext + ch - 1) * dst_stride;
    for by in bot_ext {
        let doff = (top_ext + ch + by) * dst_stride;
        for i in bw { dst[doff + i] = dst[last_valid + i]; }
    }
}

fn av1_superres_resize(
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
    dst_w:      i64,
    h:          i64,
    src_w:      i64,
    dx:         i32,
    mx0:        i32,
) {
    var doff = dst_off;
    var soff = src_off;
    let smax_a: i32 = (((src_w + 3) & ~3) - 1) as! i32;
    let smax:   i32 = if (src_stride - 1) < smax_a { (src_stride - 1) as! i32 } else { smax_a };
    for _ in h {
        var mx = mx0;
        var sx: i32 = -1;
        for x in dst_w {
            let foff: i64 = (mx >> 8) * 8;
            var acc: i32 = 0;
            for k in 8 {
                let cx = iclip(sx - 3 + (k as! i32), 0, smax);
                acc += AV1_RESIZE_FILTER[foff + k] * (src[soff + cx] as! i32);
            }
            dst[doff + x] = clamp_u8((-acc + 64) >> 7);
            mx += dx;
            sx += mx >> 14;
            mx = mx & 0x3fff;
        }
        doff += dst_stride;
        soff += src_stride;
    }
}

const AV1_II_WEIGHTS: u8[32] = [
    60, 52, 45, 39, 34, 30, 26, 22, 19, 17, 15, 13, 11, 10, 8, 7,
    6, 6, 5, 4, 4, 3, 3, 2, 2, 2, 2, 1, 1, 1, 1, 1,
];

const AV1_WEDGE_BORDER: u8[24] = [
    1, 2, 6, 18, 37, 53, 60, 63,
    1, 4, 11, 27, 46, 58, 62, 63,
    0, 2, 7, 21, 43, 57, 62, 64,
];

const AV1_WEDGE_DIR_TBL: u8[48] = [
    2, 3, 4, 5, 0, 0, 0, 1, 2, 2, 5, 5, 3, 3, 4, 4,
    2, 3, 4, 5, 1, 1, 1, 0, 2, 2, 5, 5, 3, 3, 4, 4,
    2, 3, 4, 5, 0, 0, 1, 1, 2, 2, 5, 5, 3, 3, 4, 4,
];

const AV1_WEDGE_XOFF_TBL: u8[48] = [
    4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 4, 2, 6, 2, 6,
    4, 4, 4, 4, 2, 4, 6, 4, 4, 4, 4, 4, 2, 6, 2, 6,
    4, 4, 4, 4, 4, 4, 2, 6, 4, 4, 4, 4, 2, 6, 2, 6,
];

const AV1_WEDGE_YOFF_TBL: u8[48] = [
    4, 4, 4, 4, 2, 4, 6, 4, 2, 6, 2, 6, 4, 4, 4, 4,
    4, 4, 4, 4, 4, 4, 4, 4, 2, 6, 2, 6, 4, 4, 4, 4,
    4, 4, 4, 4, 2, 6, 4, 4, 2, 6, 2, 6, 4, 4, 4, 4,
];

const AV1_WEDGE_SIGNS_LUT: u16[9] = [
    0x7bfb, 0x7beb, 0x7beb, 0x7bfb, 0x7beb, 0x7beb, 0x7bfb, 0x7aeb, 0x6beb,
];

root struct Av1WedgeMaster {
    data: u8[>..],
}

fn av1_wedge_insert_border(dst: u8[:], dst_off: i64, line_type: i64, ctr: i64) {
    let pre = if ctr > 4 { ctr - 4 } else { 0 };
    for i in pre { dst[dst_off + i] = 0; }
    let dstart = if ctr > 4 { ctr - 4 } else { 0 };
    let sstart = if 4 > ctr { 4 - ctr } else { 0 };
    let cnt = if 64 - ctr < 8 { 64 - ctr } else { 8 };
    let bbase = line_type * 8;
    for i in cnt { dst[dst_off + dstart + i] = AV1_WEDGE_BORDER[bbase + sstart + i]; }
    for i in (ctr + 4)..64 { dst[dst_off + i] = 64; }
}

fn av1_wedge_master_init(m: Av1WedgeMaster&) {
    m.data.clear();
    for _ in 6 * 4096 { m.data.push(0); }
    for y in 64 { av1_wedge_insert_border(m.data[..], 4096 + y * 64, 2, 32); }
    var y:   i64 = 0;
    var ctr: i64 = 48;
    while y < 64 {
        av1_wedge_insert_border(m.data[..], 3 * 4096 + y * 64, 1, ctr);
        av1_wedge_insert_border(m.data[..], 3 * 4096 + (y + 1) * 64, 0, ctr - 1);
        y += 2;
        ctr -= 1;
    }
    for py in 64 {
        for px in 64 {
            let v_ob63 = m.data[3 * 4096 + py * 64 + px];
            let v_vert = m.data[4096 + py * 64 + px];
            m.data[2 * 4096 + px * 64 + py] = v_ob63;
            m.data[px * 64 + py] = v_vert;
            m.data[4 * 4096 + py * 64 + (63 - px)] = v_ob63;
        }
    }
    for py in 64 {
        for px in 64 {
            m.data[5 * 4096 + py * 64 + (63 - px)] = m.data[2 * 4096 + py * 64 + px];
        }
    }
}

fn av1_wedge_fill_luma(m: const Av1WedgeMaster&, bs: i32, wedge_idx: i32, w: i64, h: i64, luma: u8[:]) {
    let cb_set: i64 = if w < h { 0 } else if w > h { 1 } else { 2 };
    let cb_idx: i64 = cb_set * 16 + wedge_idx;
    let dir:    i64 = AV1_WEDGE_DIR_TBL[cb_idx];
    let xoff:   i64 = 32 - ((w * AV1_WEDGE_XOFF_TBL[cb_idx]) >> 3);
    let yoff:   i64 = 32 - ((h * AV1_WEDGE_YOFF_TBL[cb_idx]) >> 3);
    let lut_idx = AV1_WEDGE_CTX_LUT[bs];
    let flip = ((AV1_WEDGE_SIGNS_LUT[lut_idx] >> wedge_idx) & 1) != 0;
    let mbase = dir * 4096 + yoff * 64 + xoff;
    for y in h {
        for x in w {
            let v: u8 = m.data[mbase + y * 64 + x];
            luma[y * w + x] = if flip { 64 - v } else { v };
        }
    }
}

fn av1_wedge_down_row(luma: const u8[:], ly: i64, w: i64, blk_sign: i32, ss_hor: bool, ss_ver: bool, out_mask: u8[:], out_off: i64) {
    let ch_w = if ss_hor { w >> 1 } else { w };
    let sh: i32 = if ss_ver { 2 } else { 1 };
    let r0 = ly * w;
    let r1 = r0 + w;
    for cx in ch_w {
        let lx = if ss_hor { cx * 2 } else { cx };
        var s: i32 = luma[r0 + lx] + luma[r0 + lx + 1] + 1;
        if ss_ver { s += luma[r1 + lx] + luma[r1 + lx + 1] + 1; }
        out_mask[out_off + cx] = ((s - blk_sign) >> sh) as! u8;
    }
}

fn av1_wedge_downsample(luma: const u8[:], w: i64, h: i64, blk_sign: i32, ss_hor: bool, ss_ver: bool, out_mask: u8[:]) {
    let ch_w = if ss_hor { w >> 1 } else { w };
    let step_y: i64 = if ss_ver { 2 } else { 1 };
    var cy: i64 = 0;
    var ly: i64 = 0;
    while ly < h {
        av1_wedge_down_row(luma, ly, w, blk_sign, ss_hor, ss_ver, out_mask, cy * ch_w);
        ly += step_y;
        cy += 1;
    }
}

fn av1_wedge_fill_mask(
    m:         const Av1WedgeMaster&,
    bs:        i32,
    wedge_idx: i32,
    blk_sign:  i32,
    is_chroma: bool,
    ss_hor:    bool,
    ss_ver:    bool,
    out_mask:  u8[:],
) {
    let w: i64 = AV1_BLOCK_DIMS[bs * 4] * 4;
    let h: i64 = AV1_BLOCK_DIMS[bs * 4 + 1] * 4;
    var luma: u8[1024] = [0; 1024];
    av1_wedge_fill_luma(m, bs, wedge_idx, w, h, luma[..]);
    if !is_chroma || (!ss_hor && !ss_ver) {
        for i in w * h { out_mask[i] = luma[i]; }
        return;
    }
    av1_wedge_downsample(luma[..], w, h, blk_sign, ss_hor, ss_ver, out_mask);
}

fn av1_ii_fill_vert(w: i64, h: i64, step: i64, out_mask: u8[:]) {
    for y in h {
        let roff = y * w;
        let mv = AV1_II_WEIGHTS[y * step];
        for x in w { out_mask[roff + x] = mv; }
    }
}

fn av1_ii_fill_hor(w: i64, h: i64, step: i64, out_mask: u8[:]) {
    for y in h {
        let roff = y * w;
        for x in w { out_mask[roff + x] = AV1_II_WEIGHTS[x * step]; }
    }
}

fn av1_ii_fill_smooth(w: i64, h: i64, step: i64, out_mask: u8[:]) {
    for y in h {
        let roff = y * w;
        for x in w {
            let d = if x < y { x } else { y };
            out_mask[roff + x] = AV1_II_WEIGHTS[d * step];
        }
    }
}

fn av1_ii_fill_mask(ii_mode: i32, w: i64, h: i64, out_mask: u8[:]) {
    if ii_mode == AV1_II_DC_PRED {
        for i in w * h { out_mask[i] = 32; }
        return;
    }
    let max_d = if w > h { w } else { h };
    let step: i64 = 32 / max_d;
    if ii_mode == AV1_II_VERT_PRED { av1_ii_fill_vert(w, h, step, out_mask); }
    else if ii_mode == AV1_II_HOR_PRED { av1_ii_fill_hor(w, h, step, out_mask); }
    else { av1_ii_fill_smooth(w, h, step, out_mask); }
}

fn av1_tap8_u16(src: const u16[:], off: i64, s: i64, foff: i64) -> i32 {
    return AV1_MC_SUBPEL_FILTERS[foff] * (src[off - 3 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 1] * (src[off - 2 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 2] * (src[off - s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 3] * (src[off] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 4] * (src[off + s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 5] * (src[off + 2 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 6] * (src[off + 3 * s] as! i32) +
           AV1_MC_SUBPEL_FILTERS[foff + 7] * (src[off + 4 * s] as! i32);
}

fn av1_mc_hv_mid_u16(mid: i16[:], src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, fh_off: i64) {
    var soff = src_off - ss * 3;
    var m_off: i64 = 0;
    for _ in h + 7 {
        for x in w { mid[m_off + x] = ((av1_tap8_u16(src, soff + x, 1, fh_off) + 2) >> 2) as! i16; }
        m_off += 128;
        soff += ss;
    }
}

fn av1_mc_bilin_hv_mid_u16(mid: i16[:], src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, mx: i32) {
    var soff = src_off;
    var m_off: i64 = 0;
    for _ in h + 1 {
        for x in w {
            let p0: i32 = src[soff + x];
            let p1: i32 = src[soff + x + 1];
            mid[m_off + x] = (16 * p0 + mx * (p1 - p0)) as! i16;
        }
        m_off += 128;
        soff += ss;
    }
}

fn av1_mc_put_8tap_hv_u16(dst: u16[:], dst_off: i64, ds: i64, src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, fh_off: i64, fv_off: i64, mid: i16[:], max_px: i32) {
    av1_mc_hv_mid_u16(mid, src, src_off, ss, w, h, fh_off);
    var m_off: i64 = 128 * 3;
    var doff = dst_off;
    for _ in h {
        for x in w { dst[doff + x] = iclip((av1_tap8_i16(mid, m_off + x, 128, fv_off) + 512) >> 10, 0, max_px) as! u16; }
        m_off += 128;
        doff += ds;
    }
}

fn av1_mc_put_copy_u16(dst: u16[:], dst_off: i64, ds: i64, src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, max_px: i32) {
    var doff = dst_off;
    var soff = src_off;
    for _ in h {
        for x in w { dst[doff + x] = iclip(src[soff + x], 0, max_px) as! u16; }
        doff += ds;
        soff += ss;
    }
}

fn av1_mc_put_1d_u16(dst: u16[:], dst_off: i64, ds: i64, src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, foff: i64, tap_s: i64, rnd: i32, max_px: i32) {
    var doff = dst_off;
    var soff = src_off;
    for _ in h {
        for x in w { dst[doff + x] = iclip((av1_tap8_u16(src, soff + x, tap_s, foff) + rnd) >> 6, 0, max_px) as! u16; }
        doff += ds;
        soff += ss;
    }
}

fn av1_mc_put_bilin_hv_u16(dst: u16[:], dst_off: i64, ds: i64, src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, mx: i32, my: i32, mid: i16[:], max_px: i32) {
    av1_mc_bilin_hv_mid_u16(mid, src, src_off, ss, w, h, mx);
    var m_off: i64 = 0;
    var doff = dst_off;
    for _ in h {
        for x in w {
            let m0: i32 = mid[m_off + x];
            let m1: i32 = mid[m_off + x + 128];
            dst[doff + x] = iclip((16 * m0 + my * (m1 - m0) + 128) >> 8, 0, max_px) as! u16;
        }
        m_off += 128;
        doff += ds;
    }
}

fn av1_mc_put_bilin_1d_u16(dst: u16[:], dst_off: i64, ds: i64, src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, m: i32, tap_s: i64, max_px: i32) {
    var doff = dst_off;
    var soff = src_off;
    for _ in h {
        for x in w {
            let p0: i32 = src[soff + x];
            let p1: i32 = src[soff + x + tap_s];
            dst[doff + x] = iclip((16 * p0 + m * (p1 - p0) + 8) >> 4, 0, max_px) as! u16;
        }
        doff += ds;
        soff += ss;
    }
}

fn av1_mc_put_u16(
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
    mx:         i32,
    my:         i32,
    flt_h:      i32,
    flt_v:      i32,
    mid:        i16[:],
    bd:         i32,
) {
    let max_px: i32 = (1 << bd) - 1;
    if flt_h == AV1_FILTER_BILINEAR {
        if mx != 0 && my != 0 { av1_mc_put_bilin_hv_u16(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, mx, my, mid, max_px); }
        else if mx != 0 { av1_mc_put_bilin_1d_u16(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, mx, 1, max_px); }
        else if my != 0 { av1_mc_put_bilin_1d_u16(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, my, src_stride, max_px); }
        else { av1_mc_put_copy_u16(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, max_px); }
        return;
    }
    let fh_off = av1_subpel_tap_off(flt_h, mx, w);
    let fv_off = av1_subpel_tap_off(flt_v, my, h);
    if fh_off >= 0 && fv_off >= 0 {
        av1_mc_put_8tap_hv_u16(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, fh_off, fv_off, mid, max_px);
    } else if fh_off >= 0 {
        av1_mc_put_1d_u16(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, fh_off, 1, 34, max_px);
    } else if fv_off >= 0 {
        av1_mc_put_1d_u16(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, fv_off, src_stride, 32, max_px);
    } else {
        av1_mc_put_copy_u16(dst, dst_off, dst_stride, src, src_off, src_stride, w, h, max_px);
    }
}

fn av1_mc_prep_hv_u16(tmp: i16[:], src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, fh_off: i64, fv_off: i64, mid: i16[:], bias: i32) {
    av1_mc_hv_mid_u16(mid, src, src_off, ss, w, h, fh_off);
    var m_off: i64 = 128 * 3;
    var toff:  i64 = 0;
    for _ in h {
        for x in w { tmp[toff + x] = (((av1_tap8_i16(mid, m_off + x, 128, fv_off) + 32) >> 6) - bias) as! i16; }
        m_off += 128;
        toff += w;
    }
}

fn av1_mc_prep_1d_u16(tmp: i16[:], src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, foff: i64, tap_s: i64, bias: i32) {
    var soff = src_off;
    var toff: i64 = 0;
    for _ in h {
        for x in w { tmp[toff + x] = (((av1_tap8_u16(src, soff + x, tap_s, foff) + 2) >> 2) - bias) as! i16; }
        toff += w;
        soff += ss;
    }
}

fn av1_mc_prep_copy_u16(tmp: i16[:], src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, bias: i32) {
    var soff = src_off;
    var toff: i64 = 0;
    for _ in h {
        for x in w {
            let px: i32 = src[soff + x];
            tmp[toff + x] = ((px << 4) - bias) as! i16;
        }
        toff += w;
        soff += ss;
    }
}

fn av1_mc_prep_bilin_hv_u16(tmp: i16[:], src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, mx: i32, my: i32, mid: i16[:], bias: i32) {
    av1_mc_bilin_hv_mid_u16(mid, src, src_off, ss, w, h, mx);
    var m_off: i64 = 0;
    var toff:  i64 = 0;
    for _ in h {
        for x in w {
            let m0: i32 = mid[m_off + x];
            let m1: i32 = mid[m_off + x + 128];
            tmp[toff + x] = (((16 * m0 + my * (m1 - m0) + 8) >> 4) - bias) as! i16;
        }
        m_off += 128;
        toff += w;
    }
}

fn av1_mc_prep_bilin_1d_u16(tmp: i16[:], src: const u16[:], src_off: i64, ss: i64, w: i64, h: i64, m: i32, tap_s: i64, bias: i32) {
    var soff = src_off;
    var toff: i64 = 0;
    for _ in h {
        for x in w {
            let p0: i32 = src[soff + x];
            let p1: i32 = src[soff + x + tap_s];
            tmp[toff + x] = (16 * p0 + m * (p1 - p0) - bias) as! i16;
        }
        toff += w;
        soff += ss;
    }
}

fn av1_mc_prep_u16(
    tmp:        i16[:],
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
    mx:         i32,
    my:         i32,
    flt_h:      i32,
    flt_v:      i32,
    mid:        i16[:],
    bd:         i32,
) {
    let bias: i32 = if bd > 8 { 8192 } else { 0 };
    if flt_h == AV1_FILTER_BILINEAR {
        if mx != 0 && my != 0 { av1_mc_prep_bilin_hv_u16(tmp, src, src_off, src_stride, w, h, mx, my, mid, bias); }
        else if mx != 0 { av1_mc_prep_bilin_1d_u16(tmp, src, src_off, src_stride, w, h, mx, 1, bias); }
        else if my != 0 { av1_mc_prep_bilin_1d_u16(tmp, src, src_off, src_stride, w, h, my, src_stride, bias); }
        else { av1_mc_prep_copy_u16(tmp, src, src_off, src_stride, w, h, bias); }
        return;
    }
    let fh_off = av1_subpel_tap_off(flt_h, mx, w);
    let fv_off = av1_subpel_tap_off(flt_v, my, h);
    if fh_off >= 0 && fv_off >= 0 { av1_mc_prep_hv_u16(tmp, src, src_off, src_stride, w, h, fh_off, fv_off, mid, bias); }
    else if fh_off >= 0 { av1_mc_prep_1d_u16(tmp, src, src_off, src_stride, w, h, fh_off, 1, bias); }
    else if fv_off >= 0 { av1_mc_prep_1d_u16(tmp, src, src_off, src_stride, w, h, fv_off, src_stride, bias); }
    else { av1_mc_prep_copy_u16(tmp, src, src_off, src_stride, w, h, bias); }
}

fn av1_scaled_fill_row_u16(mid: i16[:], row_i: i64, src: const u16[:], soff: i64, w: i64, mx: i32, dx: i32, flt_h: i32) {
    var imx = mx;
    var ioff: i64 = 0;
    let m_off = row_i * 128;
    for x in w {
        let phase = imx >> 6;
        if flt_h == AV1_FILTER_BILINEAR {
            let p0: i32 = src[soff + ioff];
            let p1: i32 = if phase != 0 { src[soff + ioff + 1] } else { p0 };
            mid[m_off + x] = (16 * p0 + phase * (p1 - p0)) as! i16;
        } else {
            let fh = av1_subpel_tap_off(flt_h, phase, w);
            if fh >= 0 {
                mid[m_off + x] = ((av1_tap8_u16(src, soff + ioff, 1, fh) + 2) >> 2) as! i16;
            } else {
                let px: i32 = src[soff + ioff];
                mid[m_off + x] = (px << 4) as! i16;
            }
        }
        imx += dx;
        ioff += imx >> 10;
        imx = imx & 0x3ff;
    }
}

fn av1_mc_scaled_bilin_u16(
    dst:        u16[:],
    tmp:        i16[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
    mx:         i32,
    my0:        i32,
    dx:         i32,
    dy:         i32,
    mid:        i16[:],
    is_prep:    bool,
    max_px:     i32,
    bias:       i32,
) {
    var in_y: i32 = -2;
    var soff = src_off;
    var doff = dst_off;
    var toff: i64 = 0;
    var my = my0;
    for _ in h {
        let sy = my >> 10;
        while in_y < sy {
            av1_scaled_fill_row_u16(mid, in_y & 1, src, soff, w, mx, dx, AV1_FILTER_BILINEAR);
            soff += src_stride;
            in_y += 1;
        }
        let m1_off: i64 = (sy & 1) * 128;
        let m2_off: i64 = ((sy + 1) & 1) * 128;
        let dmy = (my & 0x3ff) >> 6;
        for x in w {
            let a: i32 = mid[m1_off + x];
            let b: i32 = mid[m2_off + x];
            let v = 16 * a + dmy * (b - a);
            if is_prep { tmp[toff + x] = (((v + 8) >> 4) - bias) as! i16; }
            else { dst[doff + x] = iclip((v + 128) >> 8, 0, max_px) as! u16; }
        }
        my += dy;
        doff += dst_stride;
        toff += w;
    }
}

fn av1_mc_scaled_row_prep_u16(tmp: i16[:], toff: i64, mid: const i16[:], ring: const i64[8]&, w: i64, fv_off: i64, bias: i32) {
    let r3 = ring[3] * 128;
    if fv_off >= 0 {
        for x in w { tmp[toff + x] = (((av1_scaled_tap8_v(mid, ring, x, fv_off) + 32) >> 6) - bias) as! i16; }
    } else {
        for x in w { tmp[toff + x] = ((mid[r3 + x]) - bias) as! i16; }
    }
}

fn av1_mc_scaled_row_u16(
    dst:     u16[:],
    tmp:     i16[:],
    doff:    i64,
    toff:    i64,
    mid:     const i16[:],
    ring:    const i64[8]&,
    w:       i64,
    fv_off:  i64,
    is_prep: bool,
    max_px:  i32,
    bias:    i32,
) {
    if is_prep {
        av1_mc_scaled_row_prep_u16(tmp, toff, mid, ring, w, fv_off, bias);
        return;
    }
    let r3 = ring[3] * 128;
    if fv_off >= 0 {
        for x in w { dst[doff + x] = iclip((av1_scaled_tap8_v(mid, ring, x, fv_off) + 512) >> 10, 0, max_px) as! u16; }
    } else {
        for x in w { dst[doff + x] = iclip(((mid[r3 + x] as! i32) + 8) >> 4, 0, max_px) as! u16; }
    }
}

fn av1_mc_scaled_u16(
    dst:        u16[:],
    tmp:        i16[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
    w:          i64,
    h:          i64,
    mx:         i32,
    my0:        i32,
    dx:         i32,
    dy:         i32,
    flt_h:      i32,
    flt_v:      i32,
    mid:        i16[:],
    is_prep:    bool,
    bd:         i32,
) {
    let max_px: i32 = (1 << bd) - 1;
    let bias:   i32 = if bd > 8 { 8192 } else { 0 };
    if flt_h == AV1_FILTER_BILINEAR {
        av1_mc_scaled_bilin_u16(dst, tmp, dst_off, dst_stride, src, src_off, src_stride, w, h, mx, my0, dx, dy, mid, is_prep, max_px, bias);
        return;
    }
    var ring: i64[8] = [0, 1, 2, 3, 4, 5, 6, 7];
    var in_y: i32    = -8;
    var soff = src_off - src_stride * 3;
    var doff = dst_off;
    var toff: i64 = 0;
    var my = my0;
    for _ in h {
        let sy = my >> 10;
        let fv_off = av1_subpel_tap_off(flt_v, (my & 0x3ff) >> 6, h);
        while in_y < sy {
            let recycled = ring[0];
            for k in 7 { ring[k] = ring[k + 1]; }
            ring[7] = recycled;
            av1_scaled_fill_row_u16(mid, recycled, src, soff, w, mx, dx, flt_h);
            soff += src_stride;
            in_y += 1;
        }
        av1_mc_scaled_row_u16(dst, tmp, doff, toff, mid, ring, w, fv_off, is_prep, max_px, bias);
        my += dy;
        doff += dst_stride;
        toff += w;
    }
}

fn av1_warp_tap8_u16(src: const u16[:], off: i64, s: i64, tmx: i32) -> i32 {
    let idx = iclip(64 + ((tmx + 512) >> 10), 0, 192);
    let foff: i64 = idx * 8;
    return AV1_MC_WARP_FILTER[foff] * (src[off - 3 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 1] * (src[off - 2 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 2] * (src[off - s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 3] * (src[off] as! i32) +
           AV1_MC_WARP_FILTER[foff + 4] * (src[off + s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 5] * (src[off + 2 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 6] * (src[off + 3 * s] as! i32) +
           AV1_MC_WARP_FILTER[foff + 7] * (src[off + 4 * s] as! i32);
}

fn av1_warp_8x8_u16(
    dst:        u16[:],
    tmp:        i16[:],
    dst_off:    i64,
    dst_stride: i64,
    tmp_off:    i64,
    tmp_stride: i64,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
    abcd:       const i32[4]&,
    mx0:        i32,
    my0:        i32,
    is_prep:    bool,
    bd:         i32,
) {
    let max_px: i32 = (1 << bd) - 1;
    let bias:   i32 = if bd > 8 { 8192 } else { 0 };
    var mid: i16[120] = [0; 120];
    var soff = src_off - 3 * src_stride;
    var mx = mx0;
    for y in 15 {
        var tmx = mx;
        let m_off = y * 8;
        for x in 8 {
            mid[m_off + x] = ((av1_warp_tap8_u16(src, soff + x, 1, tmx) + 4) >> 3) as! i16;
            tmx += abcd[0];
        }
        mx += abcd[1];
        soff += src_stride;
    }
    var m_off: i64 = 24;
    var doff = dst_off;
    var toff = tmp_off;
    var my = my0;
    for _ in 8 {
        var tmy = my;
        for x in 8 {
            let s = av1_warp_tap8_i16(mid[..], m_off + x, 8, tmy);
            if is_prep { tmp[toff + x] = (((s + 64) >> 7) - bias) as! i16; }
            else { dst[doff + x] = iclip((s + 1024) >> 11, 0, max_px) as! u16; }
            tmy += abcd[2];
        }
        my += abcd[3];
        m_off += 8;
        doff += dst_stride;
        toff += tmp_stride;
    }
}

simd fn av1_comp_avg_u16(dst: u16[:], dst_off: i64, stride: i64, t1: const i16[:], t2: const i16[:], w: i64, h: i64, bd: i32) {
    let max_px: i32 = (1 << bd) - 1;
    let bias:   i32 = if bd > 8 { 8192 } else { 0 };
    let rnd:    i32 = 16 + bias * 2;
    var doff = dst_off;
    var toff: i64 = 0;
    for _ in h {
        for x in w { dst[doff + x] = iclip(((t1[toff + x] as! i32) + (t2[toff + x]) + rnd) >> 5, 0, max_px) as! u16; }
        toff += w;
        doff += stride;
    }
}

simd fn av1_comp_w_avg_u16(dst: u16[:], dst_off: i64, stride: i64, t1: const i16[:], t2: const i16[:], w: i64, h: i64, wt: i32, bd: i32) {
    let max_px: i32 = (1 << bd) - 1;
    let bias:   i32 = if bd > 8 { 8192 } else { 0 };
    let rnd:    i32 = 128 + bias * 16;
    var doff = dst_off;
    var toff: i64 = 0;
    let w2 = 16 - wt;
    for _ in h {
        for x in w { dst[doff + x] = iclip(((t1[toff + x]) * wt + (t2[toff + x]) * w2 + rnd) >> 8, 0, max_px) as! u16; }
        toff += w;
        doff += stride;
    }
}

simd fn av1_comp_mask_u16(dst: u16[:], dst_off: i64, stride: i64, t1: const i16[:], t2: const i16[:], w: i64, h: i64, mask: const u8[:], mask_off: i64, bd: i32) {
    let max_px: i32 = (1 << bd) - 1;
    let bias:   i32 = if bd > 8 { 8192 } else { 0 };
    let rnd:    i32 = 512 + bias * 64;
    var doff = dst_off;
    var toff: i64 = 0;
    var moff = mask_off;
    for _ in h {
        for x in w {
            let m: i32 = mask[moff + x];
            dst[doff + x] = iclip(((t1[toff + x]) * m + (t2[toff + x]) * (64 - m) + rnd) >> 10, 0, max_px) as! u16;
        }
        toff += w;
        moff += w;
        doff += stride;
    }
}

fn av1_comp_w_mask_sub_row_u16(
    dst:      u16[:],
    doff:     i64,
    t1:       const i16[:],
    t2:       const i16[:],
    toff:     i64,
    mask:     u8[:],
    moff:     i64,
    w:        i64,
    y:        i64,
    sign:     i32,
    ss_ver:   bool,
    bd:       i32,
    rnd:      i32,
    max_px:   i32,
    mask_rnd: i32,
) {
    var x: i64 = 0;
    while x < w {
        let a0: i32 = t1[toff + x];
        let b0: i32 = t2[toff + x];
        let td0 = a0 - b0;
        let a1: i32 = t1[toff + x + 1];
        let b1: i32 = t2[toff + x + 1];
        let td1 = a1 - b1;
        let m0 = imin(38 + ((iabs(td0) + mask_rnd) >> bd), 64);
        let m1 = imin(38 + ((iabs(td1) + mask_rnd) >> bd), 64);
        dst[doff + x] = iclip((td0 * m0 + b0 * 64 + rnd) >> 10, 0, max_px) as! u16;
        dst[doff + x + 1] = iclip((td1 * m1 + b1 * 64 + rnd) >> 10, 0, max_px) as! u16;
        if !ss_ver {
            mask[moff + (x >> 1)] = ((m0 + m1 + 1 - sign) >> 1) as! u8;
        } else if (y & 1) != 0 {
            mask[moff + (x >> 1)] = ((m0 + m1 + (mask[moff + (x >> 1)]) + 2 - sign) >> 2) as! u8;
        } else {
            mask[moff + (x >> 1)] = (m0 + m1) as! u8;
        }
        x += 2;
    }
}

fn av1_comp_w_mask_u16(
    dst:     u16[:],
    dst_off: i64,
    stride:  i64,
    t1:      const i16[:],
    t2:      const i16[:],
    w:       i64,
    h:       i64,
    mask:    u8[:],
    sign:    i32,
    ss_hor:  bool,
    ss_ver:  bool,
    bd:      i32,
) {
    let max_px:   i32 = (1 << bd) - 1;
    let bias:     i32 = if bd > 8 { 8192 } else { 0 };
    let rnd:      i32 = 512 + bias * 64;
    let mask_rnd: i32 = 1 << (bd - 5);
    var doff = dst_off;
    var toff: i64 = 0;
    var moff: i64 = 0;
    let mw: i64 = if ss_hor { w >> 1 } else { w };
    for y in h {
        if ss_hor {
            av1_comp_w_mask_sub_row_u16(dst, doff, t1, t2, toff, mask, moff, w, y, sign, ss_ver, bd, rnd, max_px, mask_rnd);
        } else {
            for x in w {
                let a: i32 = t1[toff + x];
                let b: i32 = t2[toff + x];
                let td = a - b;
                let m0 = imin(38 + ((iabs(td) + mask_rnd) >> bd), 64);
                dst[doff + x] = iclip((td * m0 + b * 64 + rnd) >> 10, 0, max_px) as! u16;
                mask[moff + x] = m0 as! u8;
            }
        }
        toff += w;
        doff += stride;
        if !ss_ver || (y & 1) != 0 { moff += mw; }
    }
}

fn av1_blend_u16(dst: u16[:], dst_off: i64, stride: i64, tmp: const u16[:], w: i64, h: i64, mask: const u8[:], mask_off: i64, bd: i32) {
    let max_px: i32 = (1 << bd) - 1;
    var doff = dst_off;
    var toff: i64 = 0;
    var moff = mask_off;
    for _ in h {
        for x in w {
            let a: i32 = dst[doff + x];
            let b: i32 = tmp[toff + x];
            let m: i32 = mask[moff + x];
            dst[doff + x] = iclip((a * (64 - m) + b * m + 32) >> 6, 0, max_px) as! u16;
        }
        doff += stride;
        toff += w;
        moff += w;
    }
}

fn av1_blend_v_u16(dst: u16[:], dst_off: i64, stride: i64, tmp: const u16[:], w: i64, h: i64, bd: i32) {
    let max_px: i32 = (1 << bd) - 1;
    var doff = dst_off;
    var toff: i64 = 0;
    let lim = (w * 3) >> 2;
    for _ in h {
        for x in lim {
            let a: i32 = dst[doff + x];
            let b: i32 = tmp[toff + x];
            let m: i32 = AV1_OBMC_MASKS[w + x];
            dst[doff + x] = iclip((a * (64 - m) + b * m + 32) >> 6, 0, max_px) as! u16;
        }
        doff += stride;
        toff += w;
    }
}

fn av1_blend_h_u16(dst: u16[:], dst_off: i64, stride: i64, tmp: const u16[:], w: i64, h: i64, bd: i32) {
    let max_px: i32 = (1 << bd) - 1;
    var doff = dst_off;
    var toff: i64 = 0;
    let lim = (h * 3) >> 2;
    for y in lim {
        let m: i32 = AV1_OBMC_MASKS[h + y];
        for x in w {
            let a: i32 = dst[doff + x];
            let b: i32 = tmp[toff + x];
            dst[doff + x] = iclip((a * (64 - m) + b * m + 32) >> 6, 0, max_px) as! u16;
        }
        doff += stride;
        toff += w;
    }
}

fn av1_emu_edge_u16(
    bw:         i64,
    bh:         i64,
    iw:         i64,
    ih:         i64,
    x:          i64,
    y:          i64,
    dst:        u16[:],
    dst_stride: i64,
    ref_px:     const u16[:],
    ref_off:    i64,
    ref_stride: i64,
    bd:         i32,
) {
    let max_px: i32 = (1 << bd) - 1;
    let ry = iclip64(y, 0, ih - 1);
    let rx = iclip64(x, 0, iw - 1);
    var rbase: i64 = ref_off + ry * ref_stride + rx;
    let left_ext:  i64 = iclip64(-x, 0, bw - 1);
    let right_ext: i64 = iclip64(x + bw - iw, 0, bw - 1);
    let top_ext:   i64 = iclip64(-y, 0, bh - 1);
    let bot_ext:   i64 = iclip64(y + bh - ih, 0, bh - 1);
    let cw = bw - left_ext - right_ext;
    let ch = bh - top_ext - bot_ext;
    var blk = top_ext * dst_stride;
    for _ in ch {
        for i in cw { dst[blk + left_ext + i] = iclip(ref_px[rbase + i], 0, max_px) as! u16; }
        let lv = dst[blk + left_ext];
        for i in left_ext { dst[blk + i] = lv; }
        let rv = dst[blk + left_ext + cw - 1];
        for i in right_ext { dst[blk + left_ext + cw + i] = rv; }
        rbase += ref_stride;
        blk += dst_stride;
    }
    let first_row = top_ext * dst_stride;
    for ty in top_ext {
        let doff = ty * dst_stride;
        for i in bw { dst[doff + i] = dst[first_row + i]; }
    }
    let last_valid = (top_ext + ch - 1) * dst_stride;
    for by in bot_ext {
        let doff = (top_ext + ch + by) * dst_stride;
        for i in bw { dst[doff + i] = dst[last_valid + i]; }
    }
}

fn av1_superres_resize_u16(
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
    dst_w:      i64,
    h:          i64,
    src_w:      i64,
    dx:         i32,
    mx0:        i32,
    bd:         i32,
) {
    let max_px: i32 = (1 << bd) - 1;
    var doff = dst_off;
    var soff = src_off;
    let smax_a: i32 = (((src_w + 3) & ~3) - 1) as! i32;
    let smax:   i32 = if (src_stride - 1) < smax_a { (src_stride - 1) as! i32 } else { smax_a };
    for _ in h {
        var mx = mx0;
        var sx: i32 = -1;
        for x in dst_w {
            let foff: i64 = (mx >> 8) * 8;
            var acc: i32 = 0;
            for k in 8 {
                let cx = iclip(sx - 3 + (k as! i32), 0, smax);
                acc += AV1_RESIZE_FILTER[foff + k] * (src[soff + cx] as! i32);
            }
            dst[doff + x] = iclip((-acc + 64) >> 7, 0, max_px) as! u16;
            mx += dx;
            sx += mx >> 14;
            mx = mx & 0x3fff;
        }
        doff += dst_stride;
        soff += src_stride;
    }
}
