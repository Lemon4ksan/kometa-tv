// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 8.4 Inter Prediction:
// - Motion vector median / directional / P_Skip derivation (Section 8.4.1)
// - Quarter-pel luma motion compensation with 6-tap FIR + bilinear refinement
// - 1/8-pel chroma bilinear motion compensation for 4:2:0
namespace kometa_video;

// Partition geometry tags for directional MV prediction (Section 8.4.1.3.1).
const H264_PART_OTHER:    i32 = 0;
const H264_PART_16X8_TOP: i32 = 1;
const H264_PART_16X8_BOT: i32 = 2;
const H264_PART_8X16_L:   i32 = 3;
const H264_PART_8X16_R:   i32 = 4;

struct H264Mv {
    x:       i16 = 0,
    y:       i16 = 0,
    ref_idx: i8  = -1,
    ref_id:  i32 = -1,
}

fn h264_median3_i32(a: i32, b: i32, c: i32) -> i32 {
    var hi = a;
    var lo = a;
    if b > hi { hi = b; }
    if b < lo { lo = b; }
    if c > hi { hi = c; }
    if c < lo { lo = c; }
    return a + b + c - hi - lo;
}

fn h264_clamp_coord(v: i64, limit: i64) -> i64 {
    if v < 0 { return 0; }
    if v >= limit { return limit - 1; }
    return v;
}

fn h264_mc_valid_args(
    dst:       const u8[:],
    dst_off:   i64,
    dst_str:   i64,
    ref_plane: const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_str:   i64,
    w:         i64,
    h:         i64,
    min_dim:   i64,
    max_dim:   i64,
) -> bool {
    guard w >= min_dim && w <= max_dim && h >= min_dim && h <= max_dim else { return false; }
    guard dst_off >= 0 && dst_str >= w && dst_off + (h - 1) * dst_str + w <= dst.len else { return false; }
    guard ref_w > 0 && ref_h > 0 && ref_str >= ref_w && (ref_h - 1) * ref_str + ref_w <= ref_plane.len else {
        return false;
    }
    return true;
}

fn h264_mc_copy_plane_inbounds(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    src_off: i64,
    src_str: i64,
    w:       i64,
    h:       i64,
) {
    guard w >= 1 && h >= 1 && dst_off >= 0 && src_off >= 0 && dst_str >= w && src_str >= w else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len else { return; }
    guard src_off + (h - 1) * src_str + w <= src.len else { return; }
    for r in h {
        let doff = dst_off + r * dst_str;
        let soff = src_off + r * src_str;
        let drow = dst[doff..(doff + w)];
        let srow = src[soff..(soff + w)];
        for c in w { drow[c] = srow[c]; }
    }
}

// Reads a clamped `(w + 5) x (h + 5)` integer reference luma patch centered at `(ix - 2, iy - 2)`.
fn h264_load_luma_ref_patch(
    ref_plane: const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_str:   i64,
    ix:        i64,
    iy:        i64,
    w:         i64,
    h:         i64,
    patch:     u8[:],
) {
    let pw = w + 5;
    let ph = h + 5;
    guard ref_w > 0 && ref_h > 0 && ref_str >= ref_w && (ref_h - 1) * ref_str + ref_w <= ref_plane.len else { return; }
    guard pw * ph <= patch.len else { return; }
    for pr in ph {
        let sy_raw = iy + pr - 2;
        let sy = if sy_raw < 0 { 0 } else if sy_raw >= ref_h { ref_h - 1 } else { sy_raw };
        let srow = ref_plane[(sy * ref_str)..(sy * ref_str + ref_w)];
        let drow = patch[(pr * pw)..(pr * pw + pw)];
        for pc in pw {
            let sx_raw = ix + pc - 2;
            let sx = if sx_raw < 0 { 0 } else if sx_raw >= ref_w { ref_w - 1 } else { sx_raw };
            drow[pc] = srow[sx];
        }
    }
}

fn h264_avg2_row(drow: u8[:], a: const u8[:], b: const u8[:], w: i64) {
    guard w >= 1 && drow.len >= w && a.len >= w && b.len >= w else { return; }
    for c in w { drow[c] = avg2_u8(a[c], b[c]); }
}

inline fn h264_tap6_i32(p0: i32, p1: i32, p2: i32, p3: i32, p4: i32, p5: i32) -> i32 {
    return p0 - 5 * p1 + 20 * p2 + 20 * p3 - 5 * p4 + p5;
}

fn h264_luma_h_tap_row(out: u8[:], srow: const u8[:], w: i64) {
    guard w >= 1 && out.len >= w && srow.len >= w + 5 else { return; }
    for c in w {
        let p0: i32 = srow[c];
        let p1: i32 = srow[c + 1];
        let p2: i32 = srow[c + 2];
        let p3: i32 = srow[c + 3];
        let p4: i32 = srow[c + 4];
        let p5: i32 = srow[c + 5];
        out[c] = clamp_u8((h264_tap6_i32(p0, p1, p2, p3, p4, p5) + 16) >> 5);
    }
}

fn h264_luma_v_tap_row(
    out: u8[:],
    s0:  const u8[:],
    s1:  const u8[:],
    s2:  const u8[:],
    s3:  const u8[:],
    s4:  const u8[:],
    s5:  const u8[:],
    w:   i64,
) {
    guard w >= 1 && out.len >= w && s0.len >= w && s1.len >= w && s2.len >= w else { return; }
    guard s3.len >= w && s4.len >= w && s5.len >= w else { return; }
    for c in w {
        let p0: i32 = s0[c];
        let p1: i32 = s1[c];
        let p2: i32 = s2[c];
        let p3: i32 = s3[c];
        let p4: i32 = s4[c];
        let p5: i32 = s5[c];
        out[c] = clamp_u8((h264_tap6_i32(p0, p1, p2, p3, p4, p5) + 16) >> 5);
    }
}

fn h264_mc_luma_h(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    s_base:  i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    dx:      i64,
) {
    guard w >= 1 && w <= 16 && h >= 1 && dst_off >= 0 && s_base >= 0 else { return; }
    guard dst_str >= w && src_str >= w + 5 else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len && s_base + (h - 1) * src_str + w + 5 <= src.len else {
        return;
    }
    var tmp: u8[16] = [0; 16];
    let int_off: i64 = if dx == 1 { 2 } else { 3 };
    for r in h {
        let doff = dst_off + r * dst_str;
        let soff = s_base + r * src_str;
        let drow = dst[doff..(doff + w)];
        let srow = src[soff..(soff + w + 5)];
        if dx == 2 {
            h264_luma_h_tap_row(drow, srow, w);
        } else {
            h264_luma_h_tap_row(tmp[..], srow, w);
            h264_avg2_row(drow, srow[int_off..(int_off + w)], tmp[..], w);
        }
    }
}

fn h264_mc_luma_v(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    s_base:  i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    dy:      i64,
) {
    guard w >= 1 && w <= 16 && h >= 1 && dst_off >= 0 && s_base >= 0 else { return; }
    guard dst_str >= w && src_str >= w else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len && s_base + (h + 4) * src_str + w <= src.len else {
        return;
    }
    var tmp: u8[16] = [0; 16];
    for r in h {
        let doff = dst_off + r * dst_str;
        let ro = s_base + r * src_str;
        let drow = dst[doff..(doff + w)];
        let s2 = src[(ro + 2 * src_str)..(ro + 2 * src_str + w)];
        let s3 = src[(ro + 3 * src_str)..(ro + 3 * src_str + w)];
        if dy == 2 {
            h264_luma_v_tap_row(drow, src[ro..(ro + w)], src[(ro + src_str)..(ro + src_str + w)], s2, s3, src[(ro + 4 * src_str)..(ro + 4 * src_str + w)], src[(ro + 5 * src_str)..(ro + 5 * src_str + w)], w);
        } else {
            h264_luma_v_tap_row(tmp[..], src[ro..(ro + w)], src[(ro + src_str)..(ro + src_str + w)], s2, s3, src[(ro + 4 * src_str)..(ro + 4 * src_str + w)], src[(ro + 5 * src_str)..(ro + 5 * src_str + w)], w);
            h264_avg2_row(drow, if dy == 1 { s2 } else { s3 }, tmp[..], w);
        }
    }
}

fn h264_luma_fill_h_raw(src: const u8[:], s_base: i64, src_str: i64, w: i64, h: i64, h_raw: i32[:]) {
    guard w >= 1 && w <= 16 && h >= 1 && h <= 16 && s_base >= 0 && src_str >= w + 5 else { return; }
    guard s_base + (h + 4) * src_str + w + 5 <= src.len && (h + 5) * w <= h_raw.len else { return; }
    for rr in (h + 5) {
        let srow = src[(s_base + rr * src_str)..(s_base + rr * src_str + w + 5)];
        let hrow = h_raw[(rr * w)..(rr * w + w)];
        for c in w {
            let p0: i32 = srow[c];
            let p1: i32 = srow[c + 1];
            let p2: i32 = srow[c + 2];
            let p3: i32 = srow[c + 3];
            let p4: i32 = srow[c + 4];
            let p5: i32 = srow[c + 5];
            hrow[c] = h264_tap6_i32(p0, p1, p2, p3, p4, p5);
        }
    }
}

fn h264_luma_2d_j_row(
    out: u8[:],
    h0:  const i32[:],
    h1:  const i32[:],
    h2:  const i32[:],
    h3:  const i32[:],
    h4:  const i32[:],
    h5:  const i32[:],
    w:   i64,
) {
    guard w >= 1 && out.len >= w && h0.len >= w && h1.len >= w && h2.len >= w else { return; }
    guard h3.len >= w && h4.len >= w && h5.len >= w else { return; }
    for c in w {
        let sum = h264_tap6_i32(h0[c], h1[c], h2[c], h3[c], h4[c], h5[c]);
        out[c] = clamp_u8((sum + 512) >> 10);
    }
}

fn h264_luma_2d_avg_h_row(drow: u8[:], jrow: const u8[:], hrow: const i32[:], w: i64) {
    guard w >= 1 && drow.len >= w && jrow.len >= w && hrow.len >= w else { return; }
    for c in w { drow[c] = avg2_u8(jrow[c], clamp_u8((hrow[c] + 16) >> 5)); }
}

fn h264_mc_luma_2d_j_step(
    drow:    u8[:],
    src:     const u8[:],
    ro:      i64,
    src_str: i64,
    h_raw:   const i32[:],
    r:       i64,
    w:       i64,
    dx:      i64,
    dy:      i64,
) {
    let vo = ro + (if dx == 1 { 2 } else { 3 });
    guard w >= 1 && drow.len >= w && vo >= 0 && vo + 5 * src_str + w <= src.len else { return; }
    guard (r + 5) * w + w <= h_raw.len else { return; }
    let h0 = h_raw[(r * w)..(r * w + w)];
    let h1 = h_raw[((r + 1) * w)..((r + 1) * w + w)];
    let h2 = h_raw[((r + 2) * w)..((r + 2) * w + w)];
    let h3 = h_raw[((r + 3) * w)..((r + 3) * w + w)];
    let h4 = h_raw[((r + 4) * w)..((r + 4) * w + w)];
    let h5 = h_raw[((r + 5) * w)..((r + 5) * w + w)];
    if dx == 2 && dy == 2 {
        h264_luma_2d_j_row(drow, h0, h1, h2, h3, h4, h5, w);
        return;
    }
    var jtmp: u8[16] = [0; 16];
    h264_luma_2d_j_row(jtmp[..], h0, h1, h2, h3, h4, h5, w);
    if dy == 2 {
        var vtmp: u8[16] = [0; 16];
        h264_luma_v_tap_row(vtmp[..], src[vo..(vo + w)], src[(vo + src_str)..(vo + src_str + w)], src[(vo + 2 * src_str)..(vo + 2 * src_str + w)], src[(vo + 3 * src_str)..(vo + 3 * src_str + w)], src[(vo + 4 * src_str)..(vo + 4 * src_str + w)], src[(vo + 5 * src_str)..(vo + 5 * src_str + w)], w);
        h264_avg2_row(drow, jtmp[..], vtmp[..], w);
    } else {
        h264_luma_2d_avg_h_row(drow, jtmp[..], if dy == 1 { h2 } else { h3 }, w);
    }
}

fn h264_mc_luma_2d_j(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    s_base:  i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    dx:      i64,
    dy:      i64,
) {
    guard w >= 1 && w <= 16 && h >= 1 && h <= 16 && dst_off >= 0 && s_base >= 0 else { return; }
    guard dst_str >= w && src_str >= w + 5 else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len && s_base + (h + 4) * src_str + w + 5 <= src.len else {
        return;
    }
    var h_raw: i32[336] = [0; 336];
    h264_luma_fill_h_raw(src, s_base, src_str, w, h, h_raw[..]);
    for r in h {
        let doff = dst_off + r * dst_str;
        let ro = s_base + r * src_str;
        h264_mc_luma_2d_j_step(dst[doff..(doff + w)], src, ro, src_str, h_raw[..], r, w, dx, dy);
    }
}

fn h264_mc_luma_2d_corner(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    s_base:  i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    dx:      i64,
    dy:      i64,
) {
    guard w >= 1 && w <= 16 && h >= 1 && dst_off >= 0 && s_base >= 0 else { return; }
    guard dst_str >= w && src_str >= w + 5 else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len && s_base + (h + 4) * src_str + w + 5 <= src.len else {
        return;
    }
    var htmp: u8[16] = [0; 16];
    var vtmp: u8[16] = [0; 16];
    let hr_off: i64 = if dy == 1 { 2 } else { 3 };
    let vc_off: i64 = if dx == 1 { 2 } else { 3 };
    for r in h {
        let doff = dst_off + r * dst_str;
        let ro = s_base + r * src_str;
        let hro = s_base + (r + hr_off) * src_str;
        let vo = ro + vc_off;
        h264_luma_h_tap_row(htmp[..], src[hro..(hro + w + 5)], w);
        h264_luma_v_tap_row(vtmp[..], src[vo..(vo + w)], src[(vo + src_str)..(vo + src_str + w)], src[(vo + 2 * src_str)..(vo + 2 * src_str + w)], src[(vo + 3 * src_str)..(vo + 3 * src_str + w)], src[(vo + 4 * src_str)..(vo + 4 * src_str + w)], src[(vo + 5 * src_str)..(vo + 5 * src_str + w)], w);
        h264_avg2_row(dst[doff..(doff + w)], htmp[..], vtmp[..], w);
    }
}

fn h264_mc_luma_2d(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    s_base:  i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    dx:      i64,
    dy:      i64,
) {
    if dx == 2 || dy == 2 {
        h264_mc_luma_2d_j(dst, dst_off, dst_str, src, s_base, src_str, w, h, dx, dy);
        return;
    }
    h264_mc_luma_2d_corner(dst, dst_off, dst_str, src, s_base, src_str, w, h, dx, dy);
}

fn h264_mc_luma_dispatch(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    src_off: i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    dx:      i64,
    dy:      i64,
) {
    if dx == 0 && dy == 0 {
        h264_mc_copy_plane_inbounds(dst, dst_off, dst_str, src, src_off, src_str, w, h);
    } else if dy == 0 {
        h264_mc_luma_h(dst, dst_off, dst_str, src, src_off - 2, src_str, w, h, dx);
    } else if dx == 0 {
        h264_mc_luma_v(dst, dst_off, dst_str, src, src_off - 2 * src_str, src_str, w, h, dy);
    } else {
        h264_mc_luma_2d(dst, dst_off, dst_str, src, src_off - 2 * src_str - 2, src_str, w, h, dx, dy);
    }
}

fn h264_mc_luma_try_inbounds(
    dst:       u8[:],
    dst_off:   i64,
    dst_str:   i64,
    ref_plane: const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_str:   i64,
    ix:        i64,
    iy:        i64,
    dx:        i64,
    dy:        i64,
    w:         i64,
    h:         i64,
) -> bool {
    let pad_l: i64 = if dx != 0 { 2 } else { 0 };
    let pad_r: i64 = if dx != 0 { 3 } else { 0 };
    let pad_t: i64 = if dy != 0 { 2 } else { 0 };
    let pad_b: i64 = if dy != 0 { 3 } else { 0 };
    if ix < pad_l || iy < pad_t || ix + w + pad_r > ref_w || iy + h + pad_b > ref_h { return false; }
    h264_mc_luma_dispatch(dst, dst_off, dst_str, ref_plane, iy * ref_str + ix, ref_str, w, h, dx, dy);
    return true;
}

// Writes `w x h` quarter-pel luma motion-compensated block (`w, h` in `4, 8, 16`) to `dst`.
fn h264_mc_luma(
    dst:       u8[:],
    dst_off:   i64,
    dst_str:   i64,
    ref_plane: const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_str:   i64,
    blk_x:     i64,
    blk_y:     i64,
    mv_x:      i32,
    mv_y:      i32,
    w:         i64,
    h:         i64,
) {
    guard h264_mc_valid_args(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, w, h, 4, 16) else { return; }
    let ix = blk_x + (mv_x >> 2);
    let iy = blk_y + (mv_y >> 2);
    let dx = (mv_x & 3) as! i64;
    let dy = (mv_y & 3) as! i64;
    if h264_mc_luma_try_inbounds(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h) {
        return;
    }
    let pw = w + 5;
    var patch: u8[484] = [0; 484];
    h264_load_luma_ref_patch(ref_plane, ref_w, ref_h, ref_str, ix, iy, w, h, patch[..]);
    h264_mc_luma_dispatch(dst, dst_off, dst_str, patch[..], 2 * pw + 2, pw, w, h, dx, dy);
}

fn h264_mc_chroma_h_inbounds(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    src_off: i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    dx:      i32,
) {
    guard w >= 1 && h >= 1 && dst_off >= 0 && src_off >= 0 && dst_str >= w && src_str >= w + 1 else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len && src_off + (h - 1) * src_str + w + 1 <= src.len else {
        return;
    }
    let w0: i32 = 8 - dx;
    for r in h {
        let doff = dst_off + r * dst_str;
        let soff = src_off + r * src_str;
        let drow = dst[doff..(doff + w)];
        let srow = src[soff..(soff + w + 1)];
        for c in w {
            let p0: i32 = srow[c];
            let p1: i32 = srow[c + 1];
            drow[c] = ((w0 * p0 + dx * p1 + 4) >> 3) as! u8;
        }
    }
}

fn h264_mc_chroma_v_inbounds(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    src_off: i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    dy:      i32,
) {
    guard w >= 1 && h >= 1 && dst_off >= 0 && src_off >= 0 && dst_str >= w && src_str >= w else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len && src_off + h * src_str + w <= src.len else { return; }
    let w0: i32 = 8 - dy;
    for r in h {
        let doff = dst_off + r * dst_str;
        let s0 = src_off + r * src_str;
        let s1 = s0 + src_str;
        let drow = dst[doff..(doff + w)];
        let r0 = src[s0..(s0 + w)];
        let r1 = src[s1..(s1 + w)];
        for c in w {
            let p0: i32 = r0[c];
            let p1: i32 = r1[c];
            drow[c] = ((w0 * p0 + dy * p1 + 4) >> 3) as! u8;
        }
    }
}

fn h264_mc_chroma_2d_inbounds(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    src_off: i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    dx:      i32,
    dy:      i32,
) {
    guard w >= 1 && h >= 1 && dst_off >= 0 && src_off >= 0 && dst_str >= w && src_str >= w + 1 else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len && src_off + h * src_str + w + 1 <= src.len else { return; }
    let w00 = (8 - dx) * (8 - dy);
    let w10 = dx * (8 - dy);
    let w01 = (8 - dx) * dy;
    let w11 = dx * dy;
    for r in h {
        let doff = dst_off + r * dst_str;
        let s0 = src_off + r * src_str;
        let s1 = s0 + src_str;
        let drow = dst[doff..(doff + w)];
        let r0 = src[s0..(s0 + w + 1)];
        let r1 = src[s1..(s1 + w + 1)];
        for c in w {
            let p00: i32 = r0[c];
            let p10: i32 = r0[c + 1];
            let p01: i32 = r1[c];
            let p11: i32 = r1[c + 1];
            drow[c] = ((w00 * p00 + w10 * p10 + w01 * p01 + w11 * p11 + 32) >> 6) as! u8;
        }
    }
}

fn h264_mc_chroma_clamped_row(
    drow:  u8[:],
    r0:    const u8[:],
    r1:    const u8[:],
    ix:    i64,
    ref_w: i64,
    w:     i64,
    w00:   i32,
    w10:   i32,
    w01:   i32,
    w11:   i32,
) {
    guard w >= 1 && ref_w >= 1 && drow.len >= w && r0.len >= ref_w && r1.len >= ref_w else { return; }
    for c in w {
        let x0 = if ix + c < 0 { 0 } else if ix + c >= ref_w { ref_w - 1 } else { ix + c };
        let x1 = if ix + c + 1 < 0 { 0 } else if ix + c + 1 >= ref_w { ref_w - 1 } else { ix + c + 1 };
        let p00: i32 = r0[x0];
        let p10: i32 = r0[x1];
        let p01: i32 = r1[x0];
        let p11: i32 = r1[x1];
        drow[c] = ((w00 * p00 + w10 * p10 + w01 * p01 + w11 * p11 + 32) >> 6) as! u8;
    }
}

fn h264_mc_chroma_clamped(
    dst:       u8[:],
    dst_off:   i64,
    dst_str:   i64,
    ref_plane: const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_str:   i64,
    ix:        i64,
    iy:        i64,
    dx:        i32,
    dy:        i32,
    w:         i64,
    h:         i64,
) {
    guard w >= 1 && h >= 1 && dst_off >= 0 && dst_str >= w && dst_off + (h - 1) * dst_str + w <= dst.len else {
        return;
    }
    guard ref_w > 0 && ref_h > 0 && ref_str >= ref_w && (ref_h - 1) * ref_str + ref_w <= ref_plane.len else {
        return;
    }
    let w00 = (8 - dx) * (8 - dy);
    let w10 = dx * (8 - dy);
    let w01 = (8 - dx) * dy;
    let w11 = dx * dy;
    for r in h {
        let ry0 = if iy + r < 0 { 0 } else if iy + r >= ref_h { ref_h - 1 } else { iy + r };
        let ry1 = if iy + r + 1 < 0 { 0 } else if iy + r + 1 >= ref_h { ref_h - 1 } else { iy + r + 1 };
        let y0 = ry0 * ref_str;
        let y1 = ry1 * ref_str;
        let dro = dst_off + r * dst_str;
        h264_mc_chroma_clamped_row(dst[dro..(dro + w)], ref_plane[y0..(y0 + ref_w)], ref_plane[y1..(y1 + ref_w)], ix, ref_w, w, w00, w10, w01, w11);
    }
}

fn h264_mc_chroma_try_inbounds(
    dst:       u8[:],
    dst_off:   i64,
    dst_str:   i64,
    ref_plane: const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_str:   i64,
    ix:        i64,
    iy:        i64,
    dx:        i32,
    dy:        i32,
    w:         i64,
    h:         i64,
) -> bool {
    if ix < 0 || iy < 0 { return false; }
    let need_x = ix + w + (if dx != 0 { 1 } else { 0 });
    let need_y = iy + h + (if dy != 0 { 1 } else { 0 });
    if need_x > ref_w || need_y > ref_h { return false; }
    let soff = iy * ref_str + ix;
    if dx == 0 && dy == 0 {
        h264_mc_copy_plane_inbounds(dst, dst_off, dst_str, ref_plane, soff, ref_str, w, h);
    } else if dy == 0 {
        h264_mc_chroma_h_inbounds(dst, dst_off, dst_str, ref_plane, soff, ref_str, w, h, dx);
    } else if dx == 0 {
        h264_mc_chroma_v_inbounds(dst, dst_off, dst_str, ref_plane, soff, ref_str, w, h, dy);
    } else {
        h264_mc_chroma_2d_inbounds(dst, dst_off, dst_str, ref_plane, soff, ref_str, w, h, dx, dy);
    }
    return true;
}

// Writes `w x h` 1/8-pel chroma bilinear prediction (`w, h` in `2, 4, 8`) to `dst`.
fn h264_mc_chroma(
    dst:       u8[:],
    dst_off:   i64,
    dst_str:   i64,
    ref_plane: const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_str:   i64,
    blk_x:     i64,
    blk_y:     i64,
    mv_x:      i32,
    mv_y:      i32,
    w:         i64,
    h:         i64,
) {
    guard h264_mc_valid_args(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, w, h, 1, 8) else { return; }
    let ix = blk_x + (mv_x >> 3);
    let iy = blk_y + (mv_y >> 3);
    let dx: i32 = mv_x & 7;
    let dy: i32 = mv_y & 7;
    if h264_mc_chroma_try_inbounds(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h) {
        return;
    }
    h264_mc_chroma_clamped(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h);
}

// Local 4x4 block Z-scan decode order `0..15` for `(lx, ly)` in `0..3` x `0..3`.
fn h264_zorder_4x4(lx: i64, ly: i64) -> i64 {
    return ((lx >> 1) * 4) + ((ly >> 1) * 8) + (lx & 1) + ((ly & 1) * 2);
}

fn h264_grid_mv_avail_other_mb(
    mb_x:        i64,
    mb_y:        i64,
    mb_width:    i64,
    mb_height:   i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
) -> bool {
    if mb_x < 0 || mb_x >= mb_width || mb_y < 0 || mb_y >= mb_height { return false; }
    let idx = mb_y * mb_width + mb_x;
    guard idx < mb_slice_id.len else { return false; }
    return mb_slice_id[idx] == cur_slice;
}

fn h264_read_mv_neighbor(
    gx:          i64,
    gy:          i64,
    cur_mb_x:    i64,
    cur_mb_y:    i64,
    cur_z:       i64,
    mb_width:    i64,
    mb_height:   i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    mv_grid:     const H264Mv[:],
) -> H264Mv, bool {
    let mb_x = if gx < 0 { -1 } else { gx >> 2 };
    let mb_y = if gy < 0 { -1 } else { gy >> 2 };
    let same_mb = mb_x == cur_mb_x && mb_y == cur_mb_y;
    if same_mb {
        let tz = h264_zorder_4x4(gx & 3, gy & 3);
        if tz >= cur_z { return H264Mv {}, false; }
    } else if !h264_grid_mv_avail_other_mb(mb_x, mb_y, mb_width, mb_height, cur_slice, mb_slice_id) {
        return H264Mv {}, false;
    }
    let idx = gy * (mb_width * 4) + gx;
    guard idx >= 0 && idx < mv_grid.len else { return H264Mv {}, false; }
    return mv_grid[idx], true;
}

fn h264_mvp_directional(
    part_tag: i32,
    cur_ref:  i8,
    mva:      H264Mv,
    av_a:     bool,
    mvb:      H264Mv,
    av_b:     bool,
    mvc:      H264Mv,
    av_c:     bool,
) -> i16, i16, bool {
    if part_tag == H264_PART_16X8_TOP && av_b && mvb.ref_idx == cur_ref { return mvb.x, mvb.y, true; }
    if part_tag == H264_PART_16X8_BOT && av_a && mva.ref_idx == cur_ref { return mva.x, mva.y, true; }
    if part_tag == H264_PART_8X16_L && av_a && mva.ref_idx == cur_ref { return mva.x, mva.y, true; }
    if part_tag == H264_PART_8X16_R && av_c && mvc.ref_idx == cur_ref { return mvc.x, mvc.y, true; }
    return 0, 0, false;
}

// Derives ITU-T H.264 Section 8.4.1.3.1 motion vector predictor for a partition at
// global 4x4 block `(gx, gy)` with 4x4 block width `bw` (`1, 2, or 4`) and target `cur_ref`.
fn h264_predict_mv(
    gx:          i64,
    gy:          i64,
    bw:          i64,
    cur_ref:     i8,
    part_tag:    i32,
    mb_width:    i64,
    mb_height:   i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    mv_grid:     const H264Mv[:],
) -> i16, i16 {
    let cur_mb_x = gx >> 2;
    let cur_mb_y = gy >> 2;
    let cur_z = h264_zorder_4x4(gx & 3, gy & 3);

    let mva, av_a = h264_read_mv_neighbor(gx - 1, gy, cur_mb_x, cur_mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid);
    let mvb, av_b = h264_read_mv_neighbor(gx, gy - 1, cur_mb_x, cur_mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid);
    var mvc, av_c = h264_read_mv_neighbor(gx + bw, gy - 1, cur_mb_x, cur_mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid);
    if !av_c {
        mvc, av_c = h264_read_mv_neighbor(gx - 1, gy - 1, cur_mb_x, cur_mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid);
    }

    let dx, dy, d_ok = h264_mvp_directional(part_tag, cur_ref, mva, av_a, mvb, av_b, mvc, av_c);
    if d_ok { return dx, dy; }
    if av_a && !av_b && !av_c { return mva.x, mva.y; }

    let ma = av_a && mva.ref_idx == cur_ref;
    let mb = av_b && mvb.ref_idx == cur_ref;
    let mc = av_c && mvc.ref_idx == cur_ref;
    if ma && !mb && !mc { return mva.x, mva.y; }
    if !ma && mb && !mc { return mvb.x, mvb.y; }
    if !ma && !mb && mc { return mvc.x, mvc.y; }

    let mx = h264_median3_i32(mva.x, mvb.x, mvc.x) as! i16;
    let my = h264_median3_i32(mva.y, mvb.y, mvc.y) as! i16;
    return mx, my;
}

// Derives ITU-T H.264 Section 8.4.1.1 P_Skip motion vector for macroblock `(mb_x, mb_y)`.
fn h264_mvp_pskip(
    mb_x:        i64,
    mb_y:        i64,
    mb_width:    i64,
    mb_height:   i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    mv_grid:     const H264Mv[:],
) -> i16, i16 {
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let cur_z = h264_zorder_4x4(0, 0);
    let mva, av_a = h264_read_mv_neighbor(gx - 1, gy, mb_x, mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid);
    let mvb, av_b = h264_read_mv_neighbor(gx, gy - 1, mb_x, mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid);
    if !av_a || !av_b { return 0, 0; }
    if mva.ref_idx == 0 && mva.x == 0 && mva.y == 0 { return 0, 0; }
    if mvb.ref_idx == 0 && mvb.x == 0 && mvb.y == 0 { return 0, 0; }
    return h264_predict_mv(gx, gy, 4, 0, H264_PART_OTHER, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid);
}
