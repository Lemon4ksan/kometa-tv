// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 8.4 Inter Prediction:
// - Motion vector median / directional / P_Skip derivation (Section 8.4.1)
// - Quarter-pel luma motion compensation with 6-tap FIR + bilinear refinement
// - 1/8-pel chroma bilinear motion compensation for 4:2:0
namespace kometa_video;

extern fn ktv_h264_mc_luma(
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
) = "ktv_h264_mc_luma";

extern fn ktv_h264_mc_yuv(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    ref_y:     const u8[:],
    ref_u:     const u8[:],
    ref_v:     const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv_x:      i32,
    mv_y:      i32,
    w:         i64,
    h:         i64,
) = "ktv_h264_mc_yuv";

extern fn ktv_h264_mc_yuv_bipred(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    ref0_y:    const u8[:],
    ref0_u:    const u8[:],
    ref0_v:    const u8[:],
    ref1_y:    const u8[:],
    ref1_u:    const u8[:],
    ref1_v:    const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv0_x:     i32,
    mv0_y:     i32,
    mv1_x:     i32,
    mv1_y:     i32,
    w:         i64,
    h:         i64,
) = "ktv_h264_mc_yuv_bipred";

extern fn ktv_h264_mc_yuv_bi_avg(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    ref_y:     const u8[:],
    ref_u:     const u8[:],
    ref_v:     const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv_x:      i32,
    mv_y:      i32,
    w:         i64,
    h:         i64,
) = "ktv_h264_mc_yuv_bi_avg";

extern fn ktv_h264_mc_chroma_uv(
    dst_u:   u8[:],
    dst_v:   u8[:],
    dst_off: i64,
    dst_str: i64,
    ref_u:   const u8[:],
    ref_v:   const u8[:],
    ref_w:   i64,
    ref_h:   i64,
    ref_str: i64,
    ix:      i64,
    iy:      i64,
    dx:      i32,
    dy:      i32,
    w:       i64,
    h:       i64,
) = "ktv_h264_mc_chroma_uv";

extern fn ktv_h264_mc_chroma(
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
) = "ktv_h264_mc_chroma";

extern fn ktv_h264_mc_yuv_batch(
    dst_y:         u8[:],
    dst_u:         u8[:],
    dst_v:         u8[:],
    y_str:         i64,
    c_str:         i64,
    pool_y:        const u8[:],
    pool_u:        const u8[:],
    pool_v:        const u8[:],
    num_slots:     i64,
    y_plane_bytes: i64,
    c_plane_bytes: i64,
    ref_w:         i64,
    ref_h:         i64,
    ref_y_str:     i64,
    ref_c_str:     i64,
    parts:         const i32[:],
    n_parts:       i64,
) = "ktv_h264_mc_yuv_batch";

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

checkfree inline fn h264_median3_i32(a: i32, b: i32, c: i32) -> i32 {
    return min(max(a, b), max(min(a, b), c));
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

inline fn h264_mc_bounds_ok(
    dst_len: i64,
    dst_off: i64,
    dst_str: i64,
    src_len: i64,
    src_off: i64,
    src_str: i64,
    w:       i64,
    h:       i64,
    x_pad:   i64,
    y_pad:   i64,
) -> bool {
    return dst_off >= 0 && src_off >= 0 && dst_str >= w && src_str >= w + x_pad
        && dst_off + (h - 1) * dst_str + w <= dst_len
        && src_off + (h - 1 + y_pad) * src_str + w + x_pad <= src_len;
}

checkfree fn h264_mc_copy_plane_inbounds(
    dst:     u8[:],
    dst_off: i64,
    dst_str: i64,
    src:     const u8[:],
    src_off: i64,
    src_str: i64,
    w:       i64,
    h:       i64,
) {
    guard w >= 1 && h >= 1 && h264_mc_bounds_ok(dst.len, dst_off, dst_str, src.len, src_off, src_str, w, h, 0, 0) else {
        return;
    }
    for r in h {
        let doff = dst_off + r * dst_str;
        let de = doff + w;
        let soff = src_off + r * src_str;
        let se = soff + w;
        guard doff >= 0 && doff <= de && de <= dst.len && soff >= 0 && soff <= se && se <= src.len else { return; }
        let dslice = dst[doff..de];
        let sslice = src[soff..se];
        guard dslice.len == w && sslice.len == w else { return; }
        dslice.move_from(sslice);
    }
}

checkfree fn h264_load_luma_ref_row(srow: const u8[:], drow: u8[:], ref_w: i64, ix: i64, pw: i64) {
    guard ref_w >= 1 && pw >= 1 && srow.len >= ref_w && drow.len >= pw else { return; }
    for pc in pw {
        let raw_x = ix + pc - 2;
        let sx = if raw_x < 0 { 0 } else if raw_x >= ref_w { ref_w - 1 } else { raw_x };
        guard sx >= 0 && sx < srow.len else { return; }
        drow[pc] = srow[sx];
    }
}

// Reads a clamped `(w + 5) x (h + 5)` integer reference luma patch centered at `(ix - 2, iy - 2)`.
checkfree fn h264_load_luma_ref_patch_row(
    ref_plane: const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_str:   i64,
    ix:        i64,
    sy_raw:    i64,
    pw:        i64,
    dro:       i64,
    patch:     u8[:],
) {
    let sy = if sy_raw < 0 { 0 } else if sy_raw >= ref_h { ref_h - 1 } else { sy_raw };
    let sro = sy * ref_str;
    let sre = sro + ref_w;
    let dre = dro + pw;
    guard pw >= 1 && ref_w >= 1 && sro >= 0 && sro <= sre && sre <= ref_plane.len && dro >= 0 && dro <= dre
        && dre <= patch.len else {
        return;
    }
    h264_load_luma_ref_row(ref_plane[sro..sre], patch[dro..dre], ref_w, ix, pw);
}

checkfree fn h264_load_luma_ref_patch(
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
    guard pw >= 1 && ph >= 1 && ref_w > 0 && ref_h > 0 && ref_str >= ref_w else { return; }
    guard (ref_h - 1) * ref_str + ref_w <= ref_plane.len && pw * ph <= patch.len else { return; }
    for pr in ph {
        h264_load_luma_ref_patch_row(ref_plane, ref_w, ref_h, ref_str, ix, iy + pr - 2, pw, pr * pw, patch);
    }
}

checkfree fn h264_avg2_row(drow: u8[:], a: const u8[:], b: const u8[:], w: i64) {
    guard w >= 1 && drow.len >= w && a.len >= w && b.len >= w else { return; }
    for c in w { drow[c] = avg2_u8(a[c], b[c]); }
}

inline fn h264_tap6_i32(p0: i32, p1: i32, p2: i32, p3: i32, p4: i32, p5: i32) -> i32 {
    return p0 - 5 * p1 + 20 * p2 + 20 * p3 - 5 * p4 + p5;
}

checkfree fn h264_luma_h_tap_row(out: u8[:], srow: const u8[:], w: i64) {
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

checkfree fn h264_luma_v_top3(buf: i32[:], src: const u8[:], o0: i64, str: i64, w: i64) -> bool {
    let e0 = o0 + w;
    let o1 = o0 + str;
    let e1 = o1 + w;
    let o2 = o1 + str;
    let e2 = o2 + w;
    guard w >= 1 && buf.len >= w && o0 >= 0 && o0 <= e0 && e0 <= src.len else { return false; }
    guard o1 >= 0 && o1 <= e1 && e1 <= src.len && o2 >= 0 && o2 <= e2 && e2 <= src.len else { return false; }
    let s0 = src[o0..e0];
    let s1 = src[o1..e1];
    let s2 = src[o2..e2];
    guard s0.len >= w && s1.len >= w && s2.len >= w else { return false; }
    for c in w {
        let p0: i32 = s0[c];
        let p1: i32 = s1[c];
        let p2: i32 = s2[c];
        buf[c] = p0 - 5 * p1 + 20 * p2;
    }
    return true;
}

checkfree fn h264_luma_v_bot3_finish(out: u8[:], buf: const i32[:], src: const u8[:], o3: i64, str: i64, w: i64) {
    let e3 = o3 + w;
    let o4 = o3 + str;
    let e4 = o4 + w;
    let o5 = o4 + str;
    let e5 = o5 + w;
    guard w >= 1 && out.len >= w && buf.len >= w && o3 >= 0 && o3 <= e3 && e3 <= src.len else { return; }
    guard o4 >= 0 && o4 <= e4 && e4 <= src.len && o5 >= 0 && o5 <= e5 && e5 <= src.len else { return; }
    let s3 = src[o3..e3];
    let s4 = src[o4..e4];
    let s5 = src[o5..e5];
    guard s3.len >= w && s4.len >= w && s5.len >= w else { return; }
    for c in w {
        let p3: i32 = s3[c];
        let p4: i32 = s4[c];
        let p5: i32 = s5[c];
        out[c] = clamp_u8((buf[c] + 20 * p3 - 5 * p4 + p5 + 16) >> 5);
    }
}

checkfree fn h264_luma_v_tap_at(out: u8[:], src: const u8[:], ro: i64, str: i64, w: i64) {
    guard w >= 1 && w <= 16 && out.len >= w else { return; }
    var buf: i32[16] = [0; 16];
    if !h264_luma_v_top3(buf[..], src, ro, str, w) { return; }
    h264_luma_v_bot3_finish(out, buf[..], src, ro + 3 * str, str, w);
}

checkfree fn h264_mc_luma_h(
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
    guard w >= 1 && w <= 16 && h >= 1
        && h264_mc_bounds_ok(dst.len, dst_off, dst_str, src.len, s_base, src_str, w, h, 5, 0) else {
        return;
    }
    var tmp: u8[16] = [0; 16];
    let int_off: i64 = if dx == 1 { 2 } else { 3 };
    let int_end: i64 = int_off + w;
    for r in h {
        let doff = dst_off + r * dst_str;
        let de = doff + w;
        let soff = s_base + r * src_str;
        let se = soff + w + 5;
        guard doff >= 0 && doff <= de && de <= dst.len && soff >= 0 && soff <= se && se <= src.len else { return; }
        let drow = dst[doff..de];
        let srow = src[soff..se];
        guard drow.len >= w && srow.len >= w + 5 && int_off >= 0 && int_off <= int_end && int_end <= srow.len else {
            return;
        }
        if dx == 2 {
            h264_luma_h_tap_row(drow, srow, w);
        } else {
            h264_luma_h_tap_row(tmp[..], srow, w);
            h264_avg2_row(drow, srow[int_off..int_end], tmp[..], w);
        }
    }
}

checkfree fn h264_mc_luma_v(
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
    guard w >= 1 && w <= 16 && h >= 1
        && h264_mc_bounds_ok(dst.len, dst_off, dst_str, src.len, s_base, src_str, w, h, 0, 5) else {
        return;
    }
    var tmp: u8[16] = [0; 16];
    let int_mul: i64 = if dy == 1 { 2 } else { 3 };
    for r in h {
        let doff = dst_off + r * dst_str;
        let de = doff + w;
        let ro = s_base + r * src_str;
        guard doff >= 0 && doff <= de && de <= dst.len else { return; }
        let drow = dst[doff..de];
        if dy == 2 {
            h264_luma_v_tap_at(drow, src, ro, src_str, w);
        } else {
            h264_luma_v_tap_at(tmp[..], src, ro, src_str, w);
            let ioff = ro + int_mul * src_str;
            let ie = ioff + w;
            guard ioff >= 0 && ioff <= ie && ie <= src.len else { return; }
            h264_avg2_row(drow, src[ioff..ie], tmp[..], w);
        }
    }
}

checkfree fn h264_luma_fill_h_raw(src: const u8[:], s_base: i64, src_str: i64, w: i64, h: i64, h_raw: i32[:]) {
    guard w >= 1 && w <= 16 && h >= 1 && h <= 16 && s_base >= 0 && src_str >= w + 5 else { return; }
    guard s_base + (h + 4) * src_str + w + 5 <= src.len && h_raw.len >= 336 else { return; }
    for rr in (h + 5) {
        let sro = s_base + rr * src_str;
        let sre = sro + w + 5;
        let hb = rr * w;
        let he = hb + w;
        guard sro >= 0 && sro <= sre && sre <= src.len && hb >= 0 && hb <= he && he <= h_raw.len else { return; }
        let srow = src[sro..sre];
        let hrow = h_raw[hb..he];
        guard srow.len >= w + 5 && hrow.len >= w else { return; }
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

checkfree fn h264_luma_2d_j_row(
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

checkfree fn h264_luma_2d_avg_h_row(drow: u8[:], jrow: const u8[:], hrow: const i32[:], w: i64) {
    guard w >= 1 && drow.len >= w && jrow.len >= w && hrow.len >= w else { return; }
    for c in w { drow[c] = avg2_u8(jrow[c], clamp_u8((hrow[c] + 16) >> 5)); }
}

checkfree fn h264_mc_luma_2d_j_step(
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
    let b0 = r * w;
    let b1 = b0 + w;
    let b2 = b1 + w;
    let b3 = b2 + w;
    let b4 = b3 + w;
    let b5 = b4 + w;
    let e5 = b5 + w;
    guard w >= 1 && w <= 16 && r >= 0 && r <= 15 && drow.len >= w && b0 >= 0 && b0 <= b1 && b1 <= b2 && b2 <= b3
        && b3 <= b4 && b4 <= b5 && b5 <= e5 && e5 <= h_raw.len else {
        return;
    }
    let h0 = h_raw[b0..b1];
    let h1 = h_raw[b1..b2];
    let h2 = h_raw[b2..b3];
    let h3 = h_raw[b3..b4];
    let h4 = h_raw[b4..b5];
    let h5 = h_raw[b5..e5];
    if dx == 2 && dy == 2 {
        h264_luma_2d_j_row(drow, h0, h1, h2, h3, h4, h5, w);
        return;
    }
    var jtmp: u8[16] = [0; 16];
    h264_luma_2d_j_row(jtmp[..], h0, h1, h2, h3, h4, h5, w);
    if dy == 2 {
        var vtmp: u8[16] = [0; 16];
        h264_luma_v_tap_at(vtmp[..], src, vo, src_str, w);
        h264_avg2_row(drow, jtmp[..], vtmp[..], w);
    } else {
        h264_luma_2d_avg_h_row(drow, jtmp[..], if dy == 1 { h2 } else { h3 }, w);
    }
}

checkfree fn h264_mc_luma_2d_j(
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
    guard w >= 1 && w <= 16 && h >= 1 && h <= 16
        && h264_mc_bounds_ok(dst.len, dst_off, dst_str, src.len, s_base, src_str, w, h, 5, 5) else {
        return;
    }
    var h_raw: i32[336] = [0; 336];
    h264_luma_fill_h_raw(src, s_base, src_str, w, h, h_raw[..]);
    for r in h {
        let doff = dst_off + r * dst_str;
        let de = doff + w;
        let ro = s_base + r * src_str;
        guard doff >= 0 && doff <= de && de <= dst.len else { return; }
        h264_mc_luma_2d_j_step(dst[doff..de], src, ro, src_str, h_raw[..], r, w, dx, dy);
    }
}

checkfree fn h264_mc_luma_2d_corner(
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
    guard w >= 1 && w <= 16 && h >= 1
        && h264_mc_bounds_ok(dst.len, dst_off, dst_str, src.len, s_base, src_str, w, h, 5, 5) else {
        return;
    }
    var htmp: u8[16] = [0; 16];
    var vtmp: u8[16] = [0; 16];
    let hr_off: i64 = if dy == 1 { 2 } else { 3 };
    let vc_off: i64 = if dx == 1 { 2 } else { 3 };
    for r in h {
        let doff = dst_off + r * dst_str;
        let de = doff + w;
        let ro = s_base + r * src_str;
        let hro = s_base + (r + hr_off) * src_str;
        let hre = hro + w + 5;
        let vo = ro + vc_off;
        guard doff >= 0 && doff <= de && de <= dst.len && hro >= 0 && hro <= hre && hre <= src.len else { return; }
        h264_luma_h_tap_row(htmp[..], src[hro..hre], w);
        h264_luma_v_tap_at(vtmp[..], src, vo, src_str, w);
        h264_avg2_row(dst[doff..de], htmp[..], vtmp[..], w);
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
    let dx: i64 = mv_x & 3;
    let dy: i64 = mv_y & 3;
    if simd_enabled() {
        ktv_h264_mc_luma(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h);
        return;
    }
    if h264_mc_luma_try_inbounds(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h) {
        return;
    }
    let pw = w + 5;
    var patch: u8[484] = [0; 484];
    h264_load_luma_ref_patch(ref_plane, ref_w, ref_h, ref_str, ix, iy, w, h, patch[..]);
    h264_mc_luma_dispatch(dst, dst_off, dst_str, patch[..], 2 * pw + 2, pw, w, h, dx, dy);
}

checkfree fn h264_mc_chroma_h_row(drow: u8[:], srow: const u8[:], w: i64, w0: i32, dx: i32) {
    guard w >= 1 && drow.len >= w && srow.len >= w + 1 else { return; }
    for c in w {
        let p0: i32 = srow[c];
        let p1: i32 = srow[c + 1];
        drow[c] = ((w0 * p0 + dx * p1 + 4) >> 3) as! u8;
    }
}

checkfree fn h264_mc_chroma_h_inbounds(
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
    guard w >= 1 && h >= 1
        && h264_mc_bounds_ok(dst.len, dst_off, dst_str, src.len, src_off, src_str, w, h, 1, 0) else {
        return;
    }
    let w0: i32 = 8 - dx;
    for r in h {
        let doff = dst_off + r * dst_str;
        let de = doff + w;
        let soff = src_off + r * src_str;
        let se = soff + w + 1;
        guard doff >= 0 && doff <= de && de <= dst.len && soff >= 0 && soff <= se && se <= src.len else { return; }
        h264_mc_chroma_h_row(dst[doff..de], src[soff..se], w, w0, dx);
    }
}

checkfree fn h264_mc_chroma_v_row(drow: u8[:], r0: const u8[:], r1: const u8[:], w: i64, w0: i32, dy: i32) {
    guard w >= 1 && drow.len >= w && r0.len >= w && r1.len >= w else { return; }
    for c in w {
        let p0: i32 = r0[c];
        let p1: i32 = r1[c];
        drow[c] = ((w0 * p0 + dy * p1 + 4) >> 3) as! u8;
    }
}

checkfree fn h264_mc_chroma_v_inbounds(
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
    guard w >= 1 && h >= 1
        && h264_mc_bounds_ok(dst.len, dst_off, dst_str, src.len, src_off, src_str, w, h, 0, 1) else {
        return;
    }
    let w0: i32 = 8 - dy;
    for r in h {
        let doff = dst_off + r * dst_str;
        let de = doff + w;
        let s0 = src_off + r * src_str;
        let e0 = s0 + w;
        let s1 = s0 + src_str;
        let e1 = s1 + w;
        guard doff >= 0 && doff <= de && de <= dst.len && s0 >= 0 && s0 <= e0 && e0 <= src.len else { return; }
        guard s1 >= 0 && s1 <= e1 && e1 <= src.len else { return; }
        h264_mc_chroma_v_row(dst[doff..de], src[s0..e0], src[s1..e1], w, w0, dy);
    }
}

checkfree fn h264_mc_chroma_2d_row(
    drow: u8[:],
    r0:   const u8[:],
    r1:   const u8[:],
    w:    i64,
    w00:  i32,
    w10:  i32,
    w01:  i32,
    w11:  i32,
) {
    guard w >= 1 && drow.len >= w && r0.len >= w + 1 && r1.len >= w + 1 else { return; }
    for c in w {
        let p00: i32 = r0[c];
        let p10: i32 = r0[c + 1];
        let p01: i32 = r1[c];
        let p11: i32 = r1[c + 1];
        drow[c] = ((w00 * p00 + w10 * p10 + w01 * p01 + w11 * p11 + 32) >> 6) as! u8;
    }
}

checkfree fn h264_mc_chroma_2d_inbounds(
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
    guard w >= 1 && h >= 1
        && h264_mc_bounds_ok(dst.len, dst_off, dst_str, src.len, src_off, src_str, w, h, 1, 1) else {
        return;
    }
    let w00 = (8 - dx) * (8 - dy);
    let w10 = dx * (8 - dy);
    let w01 = (8 - dx) * dy;
    let w11 = dx * dy;
    for r in h {
        let doff = dst_off + r * dst_str;
        let de = doff + w;
        let s0 = src_off + r * src_str;
        let e0 = s0 + w + 1;
        let s1 = s0 + src_str;
        let e1 = s1 + w + 1;
        guard doff >= 0 && doff <= de && de <= dst.len && s0 >= 0 && s0 <= e0 && e0 <= src.len else { return; }
        guard s1 >= 0 && s1 <= e1 && e1 <= src.len else { return; }
        h264_mc_chroma_2d_row(dst[doff..de], src[s0..e0], src[s1..e1], w, w00, w10, w01, w11);
    }
}

checkfree fn h264_mc_chroma_clamped_row(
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
        let x0 = clamp(ix + c, 0, ref_w - 1);
        let x1 = clamp(ix + c + 1, 0, ref_w - 1);
        guard x0 >= 0 && x0 < ref_w && x1 >= 0 && x1 < ref_w else { return; }
        let p00: i32 = r0[x0];
        let p10: i32 = r0[x1];
        let p01: i32 = r1[x0];
        let p11: i32 = r1[x1];
        drow[c] = ((w00 * p00 + w10 * p10 + w01 * p01 + w11 * p11 + 32) >> 6) as! u8;
    }
}

checkfree fn h264_mc_chroma_clamped_step(
    dst:       u8[:],
    dro:       i64,
    ref_plane: const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_str:   i64,
    ix:        i64,
    iy:        i64,
    r:         i64,
    w:         i64,
    w00:       i32,
    w10:       i32,
    w01:       i32,
    w11:       i32,
) {
    var ry0 = iy + r;
    if ry0 < 0 { ry0 = 0; }
    if ry0 >= ref_h { ry0 = ref_h - 1; }
    var ry1 = iy + r + 1;
    if ry1 < 0 { ry1 = 0; }
    if ry1 >= ref_h { ry1 = ref_h - 1; }
    let y0 = ry0 * ref_str;
    let e0 = y0 + ref_w;
    let y1 = ry1 * ref_str;
    let e1 = y1 + ref_w;
    let de = dro + w;
    guard w >= 1 && ref_w >= 1 && dro >= 0 && dro <= de && de <= dst.len && y0 >= 0 && y0 <= e0
        && e0 <= ref_plane.len else {
        return;
    }
    guard y1 >= 0 && y1 <= e1 && e1 <= ref_plane.len else { return; }
    h264_mc_chroma_clamped_row(
        dst[dro..de], ref_plane[y0..e0], ref_plane[y1..e1], ix, ref_w, w, w00, w10, w01, w11,
    );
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
        h264_mc_chroma_clamped_step(
            dst, dst_off + r * dst_str, ref_plane, ref_w, ref_h, ref_str, ix, iy, r, w, w00, w10, w01, w11,
        );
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

fn h264_mc_yuv_scalar(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    ref_y:     const u8[:],
    ref_u:     const u8[:],
    ref_v:     const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv_x:      i32,
    mv_y:      i32,
    w:         i64,
    h:         i64,
) {
    h264_mc_luma(dst_y, y_off, y_str, ref_y, ref_w, ref_h, ref_y_str, gx4, gy4, mv_x, mv_y, w, h);
    h264_mc_chroma_uv(
        dst_u, dst_v, c_off, c_str, ref_u, ref_v, ref_w >> 1, ref_h >> 1, ref_c_str,
        gx4 >> 1, gy4 >> 1, mv_x, mv_y, w >> 1, h >> 1,
    );
}

checkfree inline fn h264_mc_yuv_ex(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    ref_y:     const u8[:],
    ref_u:     const u8[:],
    ref_v:     const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv_x:      i32,
    mv_y:      i32,
    w:         i64,
    h:         i64,
    simd_on:   bool,
) {
    if simd_on {
        ktv_h264_mc_yuv(
            dst_y, dst_u, dst_v, y_off, y_str, c_off, c_str,
            ref_y, ref_u, ref_v, ref_w, ref_h, ref_y_str, ref_c_str,
            gx4, gy4, mv_x, mv_y, w, h,
        );
        return;
    }
    h264_mc_yuv_scalar(
        dst_y, dst_u, dst_v, y_off, y_str, c_off, c_str,
        ref_y, ref_u, ref_v, ref_w, ref_h, ref_y_str, ref_c_str,
        gx4, gy4, mv_x, mv_y, w, h,
    );
}

checkfree inline fn h264_mc_yuv(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    ref_y:     const u8[:],
    ref_u:     const u8[:],
    ref_v:     const u8[:],
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv_x:      i32,
    mv_y:      i32,
    w:         i64,
    h:         i64,
) {
    h264_mc_yuv_ex(
        dst_y, dst_u, dst_v, y_off, y_str, c_off, c_str,
        ref_y, ref_u, ref_v, ref_w, ref_h, ref_y_str, ref_c_str,
        gx4, gy4, mv_x, mv_y, w, h, simd_enabled(),
    );
}

// Writes `w x h` 1/8-pel chroma bilinear prediction (`w, h` in `2, 4, 8`) for both U and V planes.
fn h264_mc_chroma_uv(
    dst_u:   u8[:],
    dst_v:   u8[:],
    dst_off: i64,
    dst_str: i64,
    ref_u:   const u8[:],
    ref_v:   const u8[:],
    ref_w:   i64,
    ref_h:   i64,
    ref_str: i64,
    blk_x:   i64,
    blk_y:   i64,
    mv_x:    i32,
    mv_y:    i32,
    w:       i64,
    h:       i64,
) {
    guard h264_mc_valid_args(dst_u, dst_off, dst_str, ref_u, ref_w, ref_h, ref_str, w, h, 1, 8) else { return; }
    guard h264_mc_valid_args(dst_v, dst_off, dst_str, ref_v, ref_w, ref_h, ref_str, w, h, 1, 8) else { return; }
    let ix = blk_x + (mv_x >> 3);
    let iy = blk_y + (mv_y >> 3);
    let dx: i32 = mv_x & 7;
    let dy: i32 = mv_y & 7;
    if simd_enabled() {
        ktv_h264_mc_chroma_uv(dst_u, dst_v, dst_off, dst_str, ref_u, ref_v, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h);
        return;
    }
    if !h264_mc_chroma_try_inbounds(dst_u, dst_off, dst_str, ref_u, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h) {
        h264_mc_chroma_clamped(dst_u, dst_off, dst_str, ref_u, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h);
    }
    if !h264_mc_chroma_try_inbounds(dst_v, dst_off, dst_str, ref_v, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h) {
        h264_mc_chroma_clamped(dst_v, dst_off, dst_str, ref_v, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h);
    }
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
    if simd_enabled() {
        ktv_h264_mc_chroma(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h);
        return;
    }
    if h264_mc_chroma_try_inbounds(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h) {
        return;
    }
    h264_mc_chroma_clamped(dst, dst_off, dst_str, ref_plane, ref_w, ref_h, ref_str, ix, iy, dx, dy, w, h);
}

// Local 4x4 block Z-scan decode order `0..15` for `(lx, ly)` in `0..3` x `0..3`.
checkfree inline fn h264_zorder_4x4(lx: i64, ly: i64) -> i64 {
    return ((lx >> 1) * 4) + ((ly >> 1) * 8) + (lx & 1) + ((ly & 1) * 2);
}

checkfree inline fn h264_grid_mv_avail_other_mb(
    mb_x:        i64,
    mb_y:        i64,
    mb_width:    i64,
    mb_height:   i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
) -> bool {
    if mb_x < 0 || mb_x >= mb_width || mb_y < 0 || mb_y >= mb_height { return false; }
    let idx = mb_y * mb_width + mb_x;
    guard idx >= 0 && idx < mb_slice_id.len else { return false; }
    return mb_slice_id[idx] == cur_slice;
}

inline fn h264_read_mv_neighbor(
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
    out_mv:      H264Mv&,
) -> bool {
    let mb_x = if gx < 0 { -1 } else { gx >> 2 };
    let mb_y = if gy < 0 { -1 } else { gy >> 2 };
    let same_mb = mb_x == cur_mb_x && mb_y == cur_mb_y;
    if same_mb {
        let tz = h264_zorder_4x4(gx & 3, gy & 3);
        if tz >= cur_z {
            out_mv = H264Mv {};
            return false;
        }
    } else if !h264_grid_mv_avail_other_mb(mb_x, mb_y, mb_width, mb_height, cur_slice, mb_slice_id) {
        out_mv = H264Mv {};
        return false;
    }
    let idx = gy * (mb_width * 4) + gx;
    guard idx >= 0 && idx < mv_grid.len else {
        out_mv = H264Mv {};
        return false;
    }
    out_mv = mv_grid[idx];
    return true;
}

inline fn h264_mvp_directional(
    part_tag: i32,
    cur_ref:  i8,
    mva:      H264Mv,
    av_a:     bool,
    mvb:      H264Mv,
    av_b:     bool,
    mvc:      H264Mv,
    av_c:     bool,
    out_x:    i16&,
    out_y:    i16&,
) -> bool {
    if part_tag == H264_PART_16X8_TOP && av_b && mvb.ref_idx == cur_ref {
        out_x = mvb.x;
        out_y = mvb.y;
        return true;
    }
    if part_tag == H264_PART_16X8_BOT && av_a && mva.ref_idx == cur_ref {
        out_x = mva.x;
        out_y = mva.y;
        return true;
    }
    if part_tag == H264_PART_8X16_L && av_a && mva.ref_idx == cur_ref {
        out_x = mva.x;
        out_y = mva.y;
        return true;
    }
    if part_tag == H264_PART_8X16_R && av_c && mvc.ref_idx == cur_ref {
        out_x = mvc.x;
        out_y = mvc.y;
        return true;
    }
    return false;
}

inline fn h264_mvp_single_match(
    cur_ref: i8,
    mva:     H264Mv,
    av_a:    bool,
    mvb:     H264Mv,
    av_b:    bool,
    mvc:     H264Mv,
    av_c:    bool,
    out_x:   i16&,
    out_y:   i16&,
) -> bool {
    let ma = av_a && mva.ref_idx == cur_ref;
    let mb = av_b && mvb.ref_idx == cur_ref;
    let mc = av_c && mvc.ref_idx == cur_ref;
    if ma && !mb && !mc {
        out_x = mva.x;
        out_y = mva.y;
        return true;
    }
    if !ma && mb && !mc {
        out_x = mvb.x;
        out_y = mvb.y;
        return true;
    }
    if !ma && !mb && mc {
        out_x = mvc.x;
        out_y = mvc.y;
        return true;
    }
    return false;
}

inline fn h264_mvp_finish_xy(
    part_tag: i32,
    cur_ref:  i8,
    mva:      H264Mv,
    av_a:     bool,
    mvb:      H264Mv,
    av_b:     bool,
    mvc:      H264Mv,
    av_c:     bool,
    out_x:    i16&,
    out_y:    i16&,
) {
    if h264_mvp_directional(part_tag, cur_ref, mva, av_a, mvb, av_b, mvc, av_c, out_x, out_y) { return; }
    if av_a && !av_b && !av_c {
        out_x = mva.x;
        out_y = mva.y;
        return;
    }
    if h264_mvp_single_match(cur_ref, mva, av_a, mvb, av_b, mvc, av_c, out_x, out_y) { return; }
    out_x = h264_median3_i32(mva.x, mvb.x, mvc.x) as! i16;
    out_y = h264_median3_i32(mva.y, mvb.y, mvc.y) as! i16;
}

fn h264_mvp_finish(
    part_tag: i32,
    cur_ref:  i8,
    mva:      H264Mv,
    av_a:     bool,
    mvb:      H264Mv,
    av_b:     bool,
    mvc:      H264Mv,
    av_c:     bool,
) -> i16, i16 {
    var mx: i16 = 0;
    var my: i16 = 0;
    h264_mvp_finish_xy(part_tag, cur_ref, mva, av_a, mvb, av_b, mvc, av_c, mx, my);
    return mx, my;
}

// Derives ITU-T H.264 Section 8.4.1.3.1 motion vector predictor for a partition at
// global 4x4 block `(gx, gy)` with 4x4 block width `bw` (`1, 2, or 4`) and target `cur_ref`.
inline fn h264_predict_mv_xy(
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
    out_x:       i16&,
    out_y:       i16&,
) {
    let cur_mb_x = gx >> 2;
    let cur_mb_y = gy >> 2;
    let cur_z = h264_zorder_4x4(gx & 3, gy & 3);

    var mva = H264Mv {};
    var mvb = H264Mv {};
    var mvc = H264Mv {};
    let av_a = h264_read_mv_neighbor(gx - 1, gy, cur_mb_x, cur_mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid, mva);
    let av_b = h264_read_mv_neighbor(gx, gy - 1, cur_mb_x, cur_mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid, mvb);
    var av_c = h264_read_mv_neighbor(gx + bw, gy - 1, cur_mb_x, cur_mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid, mvc);
    if !av_c {
        av_c = h264_read_mv_neighbor(gx - 1, gy - 1, cur_mb_x, cur_mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid, mvc);
    }
    h264_mvp_finish_xy(part_tag, cur_ref, mva, av_a, mvb, av_b, mvc, av_c, out_x, out_y);
}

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
    var mx: i16 = 0;
    var my: i16 = 0;
    h264_predict_mv_xy(gx, gy, bw, cur_ref, part_tag, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid, mx, my);
    return mx, my;
}

// Derives ITU-T H.264 Section 8.4.1.1 P_Skip motion vector for macroblock `(mb_x, mb_y)`.
inline fn h264_mvp_pskip_xy(
    mb_x:        i64,
    mb_y:        i64,
    mb_width:    i64,
    mb_height:   i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    mv_grid:     const H264Mv[:],
    out_x:       i16&,
    out_y:       i16&,
) {
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    let cur_z = h264_zorder_4x4(0, 0);
    var mva = H264Mv {};
    var mvb = H264Mv {};
    let av_a = h264_read_mv_neighbor(gx - 1, gy, mb_x, mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid, mva);
    let av_b = h264_read_mv_neighbor(gx, gy - 1, mb_x, mb_y, cur_z, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid, mvb);
    if !av_a || !av_b || (mva.ref_idx == 0 && mva.x == 0 && mva.y == 0)
        || (mvb.ref_idx == 0 && mvb.x == 0 && mvb.y == 0) {
        out_x = 0;
        out_y = 0;
        return;
    }
    h264_predict_mv_xy(gx, gy, 4, 0, H264_PART_OTHER, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid, out_x, out_y);
}

fn h264_mvp_pskip(
    mb_x:        i64,
    mb_y:        i64,
    mb_width:    i64,
    mb_height:   i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    mv_grid:     const H264Mv[:],
) -> i16, i16 {
    var mx: i16 = 0;
    var my: i16 = 0;
    h264_mvp_pskip_xy(mb_x, mb_y, mb_width, mb_height, cur_slice, mb_slice_id, mv_grid, mx, my);
    return mx, my;
}
