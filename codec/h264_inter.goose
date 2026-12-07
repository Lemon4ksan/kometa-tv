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
        let sy = h264_clamp_coord(iy + pr - 2, ref_h);
        let srow = sy * ref_str;
        let drow = pr * pw;
        for pc in pw {
            let sx = h264_clamp_coord(ix + pc - 2, ref_w);
            patch[drow + pc] = ref_plane[srow + sx];
        }
    }
}

// Horizontal 6-tap `[1, -5, 20, 20, -5, 1]` at unrounded precision around patch sample `(r, c)`.
fn h264_tap6_h_raw(patch: const u8[:], pw: i64, r: i64, c: i64) -> i32 {
    let p = r * pw + c;
    let a: i32 = patch[p - 2];
    let b: i32 = patch[p - 1];
    let d: i32 = patch[p];
    let e: i32 = patch[p + 1];
    let f: i32 = patch[p + 2];
    let g: i32 = patch[p + 3];
    return a - 5 * b + 20 * d + 20 * e - 5 * f + g;
}

// Vertical 6-tap `[1, -5, 20, 20, -5, 1]` at unrounded precision around patch sample `(r, c)`.
fn h264_tap6_v_raw(patch: const u8[:], pw: i64, r: i64, c: i64) -> i32 {
    let p = r * pw + c;
    let a: i32 = patch[p - 2 * pw];
    let b: i32 = patch[p - pw];
    let d: i32 = patch[p];
    let e: i32 = patch[p + pw];
    let f: i32 = patch[p + 2 * pw];
    let g: i32 = patch[p + 3 * pw];
    return a - 5 * b + 20 * d + 20 * e - 5 * f + g;
}

fn h264_round_h(patch: const u8[:], pw: i64, r: i64, c: i64) -> u8 {
    return clamp_u8((h264_tap6_h_raw(patch, pw, r, c) + 16) >> 5);
}

fn h264_round_v(patch: const u8[:], pw: i64, r: i64, c: i64) -> u8 {
    return clamp_u8((h264_tap6_v_raw(patch, pw, r, c) + 16) >> 5);
}

fn h264_round_j(patch: const u8[:], pw: i64, r: i64, c: i64) -> u8 {
    let h_m2 = h264_tap6_h_raw(patch, pw, r - 2, c);
    let h_m1 = h264_tap6_h_raw(patch, pw, r - 1, c);
    let h_0 = h264_tap6_h_raw(patch, pw, r, c);
    let h_p1 = h264_tap6_h_raw(patch, pw, r + 1, c);
    let h_p2 = h264_tap6_h_raw(patch, pw, r + 2, c);
    let h_p3 = h264_tap6_h_raw(patch, pw, r + 3, c);
    let sum = h_m2 - 5 * h_m1 + 20 * h_0 + 20 * h_p1 - 5 * h_p2 + h_p3;
    return clamp_u8((sum + 512) >> 10);
}

fn h264_subpel_hv_line(patch: const u8[:], pw: i64, pr: i64, pc: i64, frac: i64, is_vert: bool) -> u8 {
    let half = if is_vert { h264_round_v(patch, pw, pr, pc) } else { h264_round_h(patch, pw, pr, pc) };
    if frac == 2 { return half; }
    let int_px = if frac == 1 {
        patch[pr * pw + pc]
    } else if is_vert {
        patch[(pr + 1) * pw + pc]
    } else {
        patch[pr * pw + pc + 1]
    };
    return h264_avg2_u8(int_px, half);
}

fn h264_subpel_diag(patch: const u8[:], pw: i64, pr: i64, pc: i64, dx: i64, dy: i64) -> u8 {
    if dy == 2 {
        let j = h264_round_j(patch, pw, pr, pc);
        if dx == 2 { return j; }
        let hm = if dx == 1 { h264_round_v(patch, pw, pr, pc) } else { h264_round_v(patch, pw, pr, pc + 1) };
        return h264_avg2_u8(j, hm);
    }
    if dx == 2 {
        let j = h264_round_j(patch, pw, pr, pc);
        let bs = if dy == 1 { h264_round_h(patch, pw, pr, pc) } else { h264_round_h(patch, pw, pr + 1, pc) };
        return h264_avg2_u8(j, bs);
    }
    // Corner quarter-pel positions: (1,1)=e, (3,1)=g, (1,3)=p, (3,3)=r.
    let hr = if dy == 1 { pr } else { pr + 1 };
    let vc = if dx == 1 { pc } else { pc + 1 };
    return h264_avg2_u8(h264_round_h(patch, pw, hr, pc), h264_round_v(patch, pw, pr, vc));
}

fn h264_luma_subpel_sample(patch: const u8[:], pw: i64, y: i64, x: i64, dx: i64, dy: i64) -> u8 {
    let pr = y + 2;
    let pc = x + 2;
    if dx == 0 && dy == 0 { return patch[pr * pw + pc]; }
    if dy == 0 { return h264_subpel_hv_line(patch, pw, pr, pc, dx, false); }
    if dx == 0 { return h264_subpel_hv_line(patch, pw, pr, pc, dy, true); }
    return h264_subpel_diag(patch, pw, pr, pc, dx, dy);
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
    guard w >= 4 && w <= 16 && h >= 4 && h <= 16 && dst_str >= w && dst_off >= 0 else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len else { return; }
    guard ref_w > 0 && ref_h > 0 && ref_str >= ref_w && (ref_h - 1) * ref_str + ref_w <= ref_plane.len else {
        return;
    }

    let ix = blk_x + ((mv_x >> 2) as! i64);
    let iy = blk_y + ((mv_y >> 2) as! i64);
    let dx = (mv_x & 3) as! i64;
    let dy = (mv_y & 3) as! i64;

    if dx == 0 && dy == 0 && ix >= 0 && iy >= 0 && ix + w <= ref_w && iy + h <= ref_h {
        for r in h {
            let sro = (iy + r) * ref_str + ix;
            let dro = dst_off + r * dst_str;
            for c in w { dst[dro + c] = ref_plane[sro + c]; }
        }
        return;
    }

    let pw = w + 5;
    var patch: u8[484] = [0; 484];
    h264_load_luma_ref_patch(ref_plane, ref_w, ref_h, ref_str, ix, iy, w, h, patch[..]);
    for r in h {
        let dro = dst_off + r * dst_str;
        for c in w {
            dst[dro + c] = h264_luma_subpel_sample(patch[..], pw, r, c, dx, dy);
        }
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
    guard w >= 1 && w <= 8 && h >= 1 && h <= 8 && dst_str >= w && dst_off >= 0 else { return; }
    guard dst_off + (h - 1) * dst_str + w <= dst.len else { return; }
    guard ref_w > 0 && ref_h > 0 && ref_str >= ref_w && (ref_h - 1) * ref_str + ref_w <= ref_plane.len else {
        return;
    }

    let ix = blk_x + ((mv_x >> 3) as! i64);
    let iy = blk_y + ((mv_y >> 3) as! i64);
    let dx: i32 = mv_x & 7;
    let dy: i32 = mv_y & 7;
    let w00 = (8 - dx) * (8 - dy);
    let w10 = dx * (8 - dy);
    let w01 = (8 - dx) * dy;
    let w11 = dx * dy;

    for r in h {
        let y0 = h264_clamp_coord(iy + r, ref_h) * ref_str;
        let y1 = h264_clamp_coord(iy + r + 1, ref_h) * ref_str;
        let dro = dst_off + r * dst_str;
        for c in w {
            let x0 = h264_clamp_coord(ix + c, ref_w);
            let x1 = h264_clamp_coord(ix + c + 1, ref_w);
            let p00: i32 = ref_plane[y0 + x0];
            let p10: i32 = ref_plane[y0 + x1];
            let p01: i32 = ref_plane[y1 + x0];
            let p11: i32 = ref_plane[y1 + x1];
            dst[dro + c] = ((w00 * p00 + w10 * p10 + w01 * p01 + w11 * p11 + 32) >> 6) as! u8;
        }
    }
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
    let mb_x = if gx < 0 { -1 } else { gx / 4 };
    let mb_y = if gy < 0 { -1 } else { gy / 4 };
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
    let cur_mb_x = gx / 4;
    let cur_mb_y = gy / 4;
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
