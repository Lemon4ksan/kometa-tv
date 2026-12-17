// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// 4x4 supersampled procedural SDF icon baker and geometric DisplayList fallbacks.
namespace kometa_tv_ui;

import std;
import raven from "github.com/Lemon4ksan/goose-raven@v0.6.1";

const ICON_TEX_SIZE:   i32 = 40;
const ICON_TEX_DIM:    i64 = 40;
const ICON_RGBA_BYTES: i64 = 6400; // 40 * 40 * 4

enum HudIconKind {
    Play,
    Pause,
    Replay,
    Prev,
    Next,
    StepBack,
    StepFwd,
    Loop,
    Subs,
    Scope,
    Open,
    VolOn,
    VolMute,
    FsEnter,
    FsExit,
    WinMin,
    WinMax,
    WinRestore,
    WinClose,
}

struct HudIcons {
    play:        u32 = 0,
    pause:       u32 = 0,
    replay:      u32 = 0,
    prev:        u32 = 0,
    next:        u32 = 0,
    step_back:   u32 = 0,
    step_fwd:    u32 = 0,
    loop_icon:   u32 = 0,
    subs:        u32 = 0,
    scope:       u32 = 0,
    open:        u32 = 0,
    vol_on:      u32 = 0,
    vol_mute:    u32 = 0,
    fs_enter:    u32 = 0,
    fs_exit:     u32 = 0,
    win_min:     u32 = 0,
    win_max:     u32 = 0,
    win_restore: u32 = 0,
    win_close:   u32 = 0,
    brand_mark:  u32 = 0,
}

fn sdf_abs(v: f32) -> f32 {
    return if v < 0.0 { -v } else { v };
}

fn sdf_min(a: f32, b: f32) -> f32 {
    return if a < b { a } else { b };
}

fn sdf_max(a: f32, b: f32) -> f32 {
    return if a > b { a } else { b };
}

fn sdf_clamp(v: f32, lo: f32, hi: f32) -> f32 {
    if !(v >= lo) { return lo; }
    if v > hi { return hi; }
    return v;
}

fn sdf_sqrt(x: f32) -> f32 {
    guard x > 0.0 && (x - x) == 0.0 else { return 0.0; }
    var g: f32 = if x > 1.0 { x * 0.5 } else { 1.0 };
    for _ in 10 {
        g = 0.5 * (g + x / g);
    }
    return g;
}

fn sdf_round_box(px: f32, py: f32, cx: f32, cy: f32, hx: f32, hy: f32, r: f32) -> f32 {
    let qx = sdf_abs(px - cx) - (hx - r);
    let qy = sdf_abs(py - cy) - (hy - r);
    let ox = if qx > 0.0 { qx } else { 0.0 };
    let oy = if qy > 0.0 { qy } else { 0.0 };
    let inside = sdf_min(sdf_max(qx, qy), 0.0);
    return sdf_sqrt(ox * ox + oy * oy) + inside - r;
}

fn sdf_round_box_outline(px: f32, py: f32, cx: f32, cy: f32, hx: f32, hy: f32, r: f32, half_thick: f32) -> f32 {
    return sdf_abs(sdf_round_box(px, py, cx, cy, hx, hy, r)) - half_thick;
}

fn sdf_segment(px: f32, py: f32, ax: f32, ay: f32, bx: f32, by: f32, r: f32) -> f32 {
    let pax = px - ax;
    let pay = py - ay;
    let bax = bx - ax;
    let bay = by - ay;
    let denom = bax * bax + bay * bay;
    let t = if denom > 1e-6 { sdf_clamp((pax * bax + pay * bay) / denom, 0.0, 1.0) } else { 0.0 };
    let dx = pax - bax * t;
    let dy = pay - bay * t;
    return sdf_sqrt(dx * dx + dy * dy) - r;
}

fn sdf_tri_edge(
    px: f32,
    py: f32,
    ax: f32,
    ay: f32,
    bx: f32,
    by: f32,
    s:  f32,
) -> f32, f32 {
    let ex = bx - ax;
    let ey = by - ay;
    let vx = px - ax;
    let vy = py - ay;
    let ee = ex * ex + ey * ey;
    let t = if ee > 1e-6 { sdf_clamp((vx * ex + vy * ey) / ee, 0.0, 1.0) } else { 0.0 };
    let pqx = vx - ex * t;
    let pqy = vy - ey * t;
    return pqx * pqx + pqy * pqy, s * (vx * ey - vy * ex);
}

fn sdf_triangle(
    px: f32,
    py: f32,
    ax: f32,
    ay: f32,
    bx: f32,
    by: f32,
    cx: f32,
    cy: f32,
) -> f32 {
    let e0x = bx - ax;
    let e0y = by - ay;
    let e2x = ax - cx;
    let e2y = ay - cy;
    let cross = e0x * e2y - e0y * e2x;
    let s: f32 = if cross < 0.0 { -1.0 } else { 1.0 };

    let d0, o0 = sdf_tri_edge(px, py, ax, ay, bx, by, s);
    let d1, o1 = sdf_tri_edge(px, py, bx, by, cx, cy, s);
    let d2, o2 = sdf_tri_edge(px, py, cx, cy, ax, ay, s);
    let min_d = sdf_min(d0, sdf_min(d1, d2));
    let min_o = sdf_min(o0, sdf_min(o1, o2));
    let mag = sdf_sqrt(min_d);
    return if min_o > 0.0 { -mag } else { mag };
}

fn sdf_speaker_cone(px: f32, py: f32) -> f32 {
    let dy = sdf_abs(py - 20.0);
    let x0:      f32 = 8.0;
    let x1:      f32 = 12.5;
    let x2:      f32 = 20.5;
    let hy0:     f32 = 4.2;
    let hy1:     f32 = 9.5;
    let round_r: f32 = 1.3;

    let d_left = sdf_segment(px, dy, x0, 0.0, x0, hy0, 0.0);
    let d_flat = sdf_segment(px, dy, x0, hy0, x1, hy0, 0.0);
    let d_slant = sdf_segment(px, dy, x1, hy0, x2, hy1, 0.0);
    let d_right = sdf_segment(px, dy, x2, 0.0, x2, hy1, 0.0);
    let d_edge = sdf_min(sdf_min(d_left, d_flat), sdf_min(d_slant, d_right));

    let max_dy = if px <= x1 { hy0 } else { hy0 + ((hy1 - hy0) * (px - x1)) / (x2 - x1) };
    let inside = px >= x0 && px <= x2 && dy <= max_dy;
    return (if inside { -d_edge } else { d_edge }) - round_r;
}

fn sdf_sound_arc(px: f32, py: f32, cx: f32, cy: f32, r_ring: f32, half_thick: f32, ca: f32, sa: f32) -> f32 {
    let dx = px - cx;
    let dy = sdf_abs(py - cy);
    if dx * sa > dy * ca {
        return sdf_abs(sdf_sqrt(dx * dx + dy * dy) - r_ring) - half_thick;
    }
    let ex = dx - r_ring * ca;
    let ey = dy - r_ring * sa;
    return sdf_sqrt(ex * ex + ey * ey) - half_thick;
}

fn sdf_icon_play(px: f32, py: f32) -> f32 {
    // Optically centered +1.5px right for equilateral triangle visual center of mass.
    let d = sdf_triangle(px, py, 31.3, 20.0, 16.6, 11.51, 16.6, 28.49);
    return d - 1.8;
}

fn sdf_icon_pause(px: f32, py: f32) -> f32 {
    let d_l = sdf_round_box(px, py, 14.5, 20.0, 3.0, 9.5, 2.2);
    let d_r = sdf_round_box(px, py, 25.5, 20.0, 3.0, 9.5, 2.2);
    return sdf_min(d_l, d_r);
}

fn sdf_icon_replay(px: f32, py: f32) -> f32 {
    let dx = px - 20.0;
    let dy = py - 20.0;
    let d_ring = sdf_abs(sdf_sqrt(dx * dx + dy * dy) - 8.5) - 1.45;
    let d_gap = sdf_round_box(px, py, 27.0, 13.5, 6.5, 5.5, 0.5);
    let d_arc = sdf_max(d_ring, -d_gap);
    let d_arr = sdf_triangle(px, py, 24.8, 12.2, 19.6, 8.2, 19.6, 15.0) - 0.5;
    return sdf_min(d_arc, d_arr);
}

fn sdf_icon_prev(px: f32, py: f32) -> f32 {
    let d_bar = sdf_round_box(px, py, 12.0, 20.0, 1.6, 8.5, 1.1);
    let d_tri = sdf_triangle(px, py, 16.5, 20.0, 28.5, 12.0, 28.5, 28.0) - 1.3;
    return sdf_min(d_bar, d_tri);
}

fn sdf_icon_next(px: f32, py: f32) -> f32 {
    let d_tri = sdf_triangle(px, py, 23.5, 20.0, 11.5, 12.0, 11.5, 28.0) - 1.3;
    let d_bar = sdf_round_box(px, py, 28.0, 20.0, 1.6, 8.5, 1.1);
    return sdf_min(d_tri, d_bar);
}

fn sdf_icon_loop(px: f32, py: f32) -> f32 {
    let d_ring = sdf_round_box_outline(px, py, 20.0, 20.0, 9.0, 6.5, 3.5, 1.35);
    let d_gap_tr = sdf_round_box(px, py, 28.5, 14.5, 4.5, 5.0, 0.5);
    let d_gap_bl = sdf_round_box(px, py, 11.5, 25.5, 4.5, 5.0, 0.5);
    let d_cut = sdf_max(d_ring, -sdf_min(d_gap_tr, d_gap_bl));
    let d_arr_tr = sdf_triangle(px, py, 28.5, 13.5, 23.5, 9.8, 23.5, 17.2) - 0.6;
    let d_arr_bl = sdf_triangle(px, py, 11.5, 26.5, 16.5, 22.8, 16.5, 30.2) - 0.6;
    return sdf_min(d_cut, sdf_min(d_arr_tr, d_arr_bl));
}

fn sdf_icon_subs(px: f32, py: f32) -> f32 {
    let d_box = sdf_round_box_outline(px, py, 20.0, 20.0, 10.5, 8.0, 2.5, 1.35);
    let d_l1a = sdf_segment(px, py, 13.5, 18.5, 21.5, 18.5, 1.25);
    let d_l1b = sdf_segment(px, py, 24.5, 18.5, 26.5, 18.5, 1.25);
    let d_l2a = sdf_segment(px, py, 13.5, 22.5, 16.5, 22.5, 1.25);
    let d_l2b = sdf_segment(px, py, 19.5, 22.5, 26.5, 22.5, 1.25);
    let d_lines = sdf_min(sdf_min(d_l1a, d_l1b), sdf_min(d_l2a, d_l2b));
    return sdf_min(d_box, d_lines);
}

fn sdf_icon_vol_on(px: f32, py: f32) -> f32 {
    let d_spk = sdf_speaker_cone(px, py);
    let d_a1 = sdf_sound_arc(px, py, 18.5, 20.0, 6.5, 1.35, 0.7660, 0.6428);
    let d_a2 = sdf_sound_arc(px, py, 18.5, 20.0, 11.5, 1.35, 0.7193, 0.6947);
    return sdf_min(d_spk, sdf_min(d_a1, d_a2));
}

fn sdf_icon_vol_mute(px: f32, py: f32) -> f32 {
    let d_spk = sdf_speaker_cone(px, py);
    let d_slash = sdf_segment(px, py, 9.5, 9.5, 30.5, 30.5, 1.45);
    // Clean knockout gap around slash so the strike reads sharply over the cone.
    let d_cut = sdf_max(d_spk, -(d_slash - 2.0));
    return sdf_min(d_cut, d_slash);
}

fn sdf_icon_fs_enter(px: f32, py: f32) -> f32 {
    let qx = sdf_abs(px - 20.0);
    let qy = sdf_abs(py - 20.0);
    let d_h = sdf_segment(qx, qy, 5.2, 11.2, 11.2, 11.2, 1.5);
    let d_v = sdf_segment(qx, qy, 11.2, 5.2, 11.2, 11.2, 1.5);
    return sdf_min(d_h, d_v);
}

fn sdf_icon_fs_exit(px: f32, py: f32) -> f32 {
    let qx = sdf_abs(px - 20.0);
    let qy = sdf_abs(py - 20.0);
    let d_h = sdf_segment(qx, qy, 5.8, 5.8, 12.2, 5.8, 1.5);
    let d_v = sdf_segment(qx, qy, 5.8, 5.8, 5.8, 12.2, 1.5);
    return sdf_min(d_h, d_v);
}

fn sdf_icon_win_restore(px: f32, py: f32) -> f32 {
    let d_front = sdf_round_box(px, py, 17.5, 22.5, 7.2, 7.2, 1.8);
    let d_front_line = sdf_abs(d_front) - 1.35;
    let d_back = sdf_round_box_outline(px, py, 22.5, 17.5, 7.2, 7.2, 1.8, 1.35);
    let d_back_clipped = sdf_max(d_back, -(d_front - 1.6));
    return sdf_min(d_front_line, d_back_clipped);
}

fn sdf_icon_win_close(px: f32, py: f32) -> f32 {
    let qx = sdf_abs(px - 20.0);
    let qy = sdf_abs(py - 20.0);
    return sdf_segment(qx, qy, 0.0, 0.0, 7.8, 7.8, 1.45);
}

fn sdf_icon_step_back(px: f32, py: f32) -> f32 {
    let d_bar = sdf_round_box(px, py, 13.0, 20.0, 1.15, 7.2, 0.9);
    let d_tri = sdf_triangle(px, py, 17.6, 20.0, 27.6, 13.0, 27.6, 27.0) - 1.1;
    return sdf_min(d_bar, d_tri);
}

fn sdf_icon_step_fwd(px: f32, py: f32) -> f32 {
    let d_tri = sdf_triangle(px, py, 22.4, 20.0, 12.4, 13.0, 12.4, 27.0) - 1.1;
    let d_bar = sdf_round_box(px, py, 27.0, 20.0, 1.15, 7.2, 0.9);
    return sdf_min(d_tri, d_bar);
}

fn sdf_icon_scope(px: f32, py: f32) -> f32 {
    let d_box = sdf_round_box_outline(px, py, 20.0, 20.0, 11.2, 8.6, 2.4, 1.25);
    let d1 = sdf_segment(px, py, 11.5, 21.5, 15.8, 21.5, 1.1);
    let d2 = sdf_segment(px, py, 15.8, 21.5, 18.6, 15.0, 1.1);
    let d3 = sdf_segment(px, py, 18.6, 15.0, 21.5, 25.0, 1.1);
    let d4 = sdf_segment(px, py, 21.5, 25.0, 24.4, 18.4, 1.1);
    let d5 = sdf_segment(px, py, 24.4, 18.4, 28.5, 18.4, 1.1);
    let d_wave = sdf_min(sdf_min(d1, d2), sdf_min(d3, sdf_min(d4, d5)));
    return sdf_min(d_box, d_wave);
}

fn sdf_icon_open(px: f32, py: f32) -> f32 {
    let d_tri = sdf_triangle(px, py, 20.0, 11.4, 12.0, 21.8, 28.0, 21.8) - 1.1;
    let d_bar = sdf_round_box(px, py, 20.0, 26.6, 8.6, 1.45, 1.1);
    return sdf_min(d_tri, d_bar);
}

fn sdf_icon_eval(kind: HudIconKind, px: f32, py: f32) -> f32 {
    match kind {
        Play => { return sdf_icon_play(px, py); },
        Pause => { return sdf_icon_pause(px, py); },
        Replay => { return sdf_icon_replay(px, py); },
        Prev => { return sdf_icon_prev(px, py); },
        Next => { return sdf_icon_next(px, py); },
        StepBack => { return sdf_icon_step_back(px, py); },
        StepFwd => { return sdf_icon_step_fwd(px, py); },
        Loop => { return sdf_icon_loop(px, py); },
        Subs => { return sdf_icon_subs(px, py); },
        Scope => { return sdf_icon_scope(px, py); },
        Open => { return sdf_icon_open(px, py); },
        VolOn => { return sdf_icon_vol_on(px, py); },
        VolMute => { return sdf_icon_vol_mute(px, py); },
        FsEnter => { return sdf_icon_fs_enter(px, py); },
        FsExit => { return sdf_icon_fs_exit(px, py); },
        WinMin => { return sdf_segment(px, py, 11.5, 20.0, 28.5, 20.0, 1.4); },
        WinMax => { return sdf_round_box_outline(px, py, 20.0, 20.0, 9.0, 9.0, 2.0, 1.4); },
        WinRestore => { return sdf_icon_win_restore(px, py); },
        WinClose => { return sdf_icon_win_close(px, py); },
    }
}

fn brand_over_pm(
    pr: f32&,
    pg: f32&,
    pb: f32&,
    ca: f32&,
    sr: f32,
    sg: f32,
    sb: f32,
    sa: f32,
) {
    let inv = 1.0 - sa;
    pr = sr * sa + pr * inv;
    pg = sg * sa + pg * inv;
    pb = sb * sa + pb * inv;
    ca = sa + ca * inv;
}

fn sdf_poly_step(
    px:    f32,
    py:    f32,
    ax:    f32,
    ay:    f32,
    bx:    f32,
    by:    f32,
    s:     f32,
    min_d: f32&,
    min_o: f32&,
) {
    let d, o = sdf_tri_edge(px, py, ax, ay, bx, by, s);
    min_d = sdf_min(min_d, d);
    min_o = sdf_min(min_o, o);
}

fn sdf_k_upper_slash(px: f32, py: f32) -> f32 {
    let cross = (54.0 - 40.0) * (10.0 - 25.0) - (10.0 - 10.0) * (40.0 - 25.0);
    let s: f32 = if cross < 0.0 { -1.0 } else { 1.0 };
    var min_d: f32 = 1e9;
    var min_o: f32 = 1e9;
    sdf_poly_step(px, py, 40.0, 10.0, 54.0, 10.0, s, min_d, min_o);
    sdf_poly_step(px, py, 54.0, 10.0, 34.0, 30.0, s, min_d, min_o);
    sdf_poly_step(px, py, 34.0, 30.0, 25.0, 30.0, s, min_d, min_o);
    sdf_poly_step(px, py, 25.0, 30.0, 25.0, 25.0, s, min_d, min_o);
    sdf_poly_step(px, py, 25.0, 25.0, 40.0, 10.0, s, min_d, min_o);
    let mag = sdf_sqrt(min_d);
    return if min_o > 0.0 { -mag } else { mag };
}

fn sdf_k_lower_leg(px: f32, py: f32) -> f32 {
    let cross = (37.0 - 25.0) * (35.0 - 54.0) - (35.0 - 35.0) * (25.0 - 40.0);
    let s: f32 = if cross < 0.0 { -1.0 } else { 1.0 };
    var min_d: f32 = 1e9;
    var min_o: f32 = 1e9;
    sdf_poly_step(px, py, 25.0, 35.0, 37.0, 35.0, s, min_d, min_o);
    sdf_poly_step(px, py, 37.0, 35.0, 54.0, 54.0, s, min_d, min_o);
    sdf_poly_step(px, py, 54.0, 54.0, 40.0, 54.0, s, min_d, min_o);
    sdf_poly_step(px, py, 40.0, 54.0, 25.0, 35.0, s, min_d, min_o);
    let mag = sdf_sqrt(min_d);
    return if min_o > 0.0 { -mag } else { mag };
}

// Evaluates one subpixel sample of the 64x64 Concept 1C Heavy Monolith K brand mark.
fn eval_brand_mark_sample(px: f32, py: f32) -> f32, f32, f32, f32 {
    let d_tile = sdf_round_box(px, py, 32.0, 32.0, 28.0, 28.0, 4.0);
    guard d_tile <= 1.75 else { return 0.0, 0.0, 0.0, 0.0; }

    var pr: f32 = 0.0;
    var pg: f32 = 0.0;
    var pb: f32 = 0.0;
    var ca: f32 = 0.0;

    let tile_a = sdf_clamp(0.5 - d_tile, 0.0, 1.0);
    if tile_a > 0.0 {
        brand_over_pm(pr, pg, pb, ca, 8.0 / 255.0, 8.0 / 255.0, 10.0 / 255.0, tile_a);
    }
    let stroke_a = sdf_clamp(0.5 - (sdf_abs(d_tile) - 1.0), 0.0, 1.0);
    if stroke_a > 0.0 {
        brand_over_pm(pr, pg, pb, ca, 40.0 / 255.0, 40.0 / 255.0, 50.0 / 255.0, stroke_a);
    }

    let d_pillar = sdf_round_box(px, py, 15.5, 32.0, 5.5, 22.0, 0.0);
    let pillar_a = sdf_clamp(0.5 - d_pillar, 0.0, 1.0);
    if pillar_a > 0.0 {
        brand_over_pm(pr, pg, pb, ca, 244.0 / 255.0, 244.0 / 255.0, 246.0 / 255.0, pillar_a);
    }

    let slash_a = sdf_clamp(0.5 - sdf_k_upper_slash(px, py), 0.0, 1.0);
    if slash_a > 0.0 {
        brand_over_pm(pr, pg, pb, ca, 212.0 / 255.0, 1.0, 0.0, slash_a);
    }

    let leg_a = sdf_clamp(0.5 - sdf_k_lower_leg(px, py), 0.0, 1.0);
    if leg_a > 0.0 {
        brand_over_pm(pr, pg, pb, ca, 244.0 / 255.0, 244.0 / 255.0, 246.0 / 255.0, leg_a);
    }

    guard ca > 0.001 else { return 0.0, 0.0, 0.0, 0.0; }
    return pr / ca, pg / ca, pb / ca, ca;
}

fn bake_brand_mark_texture() -> u32 {
    var rgba: u8[16384] = [0; 16384];
    for iy in 64 {
        for ix in 64 {
            var rr: f32 = 0.0;
            var gg: f32 = 0.0;
            var bb: f32 = 0.0;
            var aa: f32 = 0.0;
            let fx: f32 = ix;
            let fy: f32 = iy;
            for sy in 4 {
                let py = fy + (sy + 0.5) * 0.25;
                for sx in 4 {
                    let px = fx + (sx + 0.5) * 0.25;
                    let sr, sg, sb, sa = eval_brand_mark_sample(px, py);
                    rr += sr * sa;
                    gg += sg * sa;
                    bb += sb * sa;
                    aa += sa;
                }
            }
            let idx = (iy * 64 + ix) * 4;
            if aa > 0.001 && idx >= 0 && idx + 3 < 16384 {
                let inv = 255.0 / aa;
                rgba[idx] = sdf_clamp(rr * inv + 0.5, 0.0, 255.0) as! u8;
                rgba[idx + 1] = sdf_clamp(gg * inv + 0.5, 0.0, 255.0) as! u8;
                rgba[idx + 2] = sdf_clamp(bb * inv + 0.5, 0.0, 255.0) as! u8;
                rgba[idx + 3] = sdf_clamp((aa * (255.0 / 16.0)) + 0.5, 0.0, 255.0) as! u8;
            }
        }
    }
    return raven::texture_create_rgba(rgba[..], 64, 64);
}

// Draws the Concept 1C Heavy Monolith K brand mark at `(x, y, sz, sz)` or geometric fallback when headless.
fn hud_draw_brand_mark(dl: raven::DisplayList&, icons: const HudIcons&, x: f32, y: f32, sz: f32) {
    guard sz > 1.0 else { return; }
    if icons.brand_mark != 0 {
        let _ = raven::dl_push_image(dl, icons.brand_mark, x, y, sz, sz, 0xFFFFFFFF);
        return;
    }
    let margin = sz * (4.0 / 64.0);
    let box_sz = sz * (56.0 / 64.0);
    let r = sdf_clamp(sz * (4.0 / 64.0), 1.0, 4.0);
    let stroke = sdf_clamp(sz * (2.0 / 64.0), 1.0, 2.5);
    let _ = raven::dl_push_rect(dl, x + margin, y + margin, box_sz, box_sz, r, 0x08080AFF);
    let _ = raven::dl_push_rect_outline(dl, x + margin, y + margin, box_sz, box_sz, r, stroke, 0x282832FF);
    let _ = raven::dl_push_rect(
        dl,
        x + sz * (10.0 / 64.0),
        y + sz * (10.0 / 64.0),
        sz * (11.0 / 64.0),
        sz * (44.0 / 64.0),
        0.0,
        0xF4F4F6FF,
    );
    let leg_w = sdf_clamp(sz * (10.0 / 64.0), 1.5, 6.0);
    let _ = raven::dl_push_line(
        dl,
        x + sz * (28.0 / 64.0),
        y + sz * (28.0 / 64.0),
        x + sz * (47.0 / 64.0),
        y + sz * (12.0 / 64.0),
        leg_w,
        0xD4FF00FF,
    );
    let _ = raven::dl_push_line(
        dl,
        x + sz * (30.0 / 64.0),
        y + sz * (37.0 / 64.0),
        x + sz * (47.0 / 64.0),
        y + sz * (52.0 / 64.0),
        leg_w,
        0xF4F4F6FF,
    );
}

fn bake_icon_pixel(kind: HudIconKind, ix: i64, iy: i64) -> u8 {
    var acc: f32 = 0.0;
    let fx: f32 = ix;
    let fy: f32 = iy;
    for sy in 4 {
        let py = fy + (sy + 0.5) * 0.25;
        for sx in 4 {
            let px = fx + (sx + 0.5) * 0.25;
            let d = sdf_icon_eval(kind, px, py);
            acc += sdf_clamp(0.5 - d, 0.0, 1.0);
        }
    }
    let a = sdf_clamp((acc * (255.0 / 16.0)) + 0.5, 0.0, 255.0);
    return a as! u8;
}

fn bake_icon_texture(kind: HudIconKind) -> u32 {
    var rgba: u8[6400] = [0; 6400];
    for iy in ICON_TEX_DIM {
        for ix in ICON_TEX_DIM {
            let idx = (iy * ICON_TEX_DIM + ix) * 4;
            if idx >= 0 && idx + 3 < ICON_RGBA_BYTES {
                rgba[idx] = 255;
                rgba[idx + 1] = 255;
                rgba[idx + 2] = 255;
                rgba[idx + 3] = bake_icon_pixel(kind, ix, iy);
            }
        }
    }
    return raven::texture_create_rgba(rgba[..], ICON_TEX_SIZE, ICON_TEX_SIZE);
}

// Bakes all 4x4 supersampled procedural SDF icon RGBA textures once at startup.
fn hud_icons_create() -> HudIcons {
    guard raven::gfx_is_initialized() else { return HudIcons { .. }; }
    return HudIcons {
        play:        bake_icon_texture(HudIconKind.Play),
        pause:       bake_icon_texture(HudIconKind.Pause),
        replay:      bake_icon_texture(HudIconKind.Replay),
        prev:        bake_icon_texture(HudIconKind.Prev),
        next:        bake_icon_texture(HudIconKind.Next),
        step_back:   bake_icon_texture(HudIconKind.StepBack),
        step_fwd:    bake_icon_texture(HudIconKind.StepFwd),
        loop_icon:   bake_icon_texture(HudIconKind.Loop),
        subs:        bake_icon_texture(HudIconKind.Subs),
        scope:       bake_icon_texture(HudIconKind.Scope),
        open:        bake_icon_texture(HudIconKind.Open),
        vol_on:      bake_icon_texture(HudIconKind.VolOn),
        vol_mute:    bake_icon_texture(HudIconKind.VolMute),
        fs_enter:    bake_icon_texture(HudIconKind.FsEnter),
        fs_exit:     bake_icon_texture(HudIconKind.FsExit),
        win_min:     bake_icon_texture(HudIconKind.WinMin),
        win_max:     bake_icon_texture(HudIconKind.WinMax),
        win_restore: bake_icon_texture(HudIconKind.WinRestore),
        win_close:   bake_icon_texture(HudIconKind.WinClose),
        brand_mark:  bake_brand_mark_texture(),
    };
}

fn destroy_icon_tex(tex_id: u32&) {
    if tex_id != 0 {
        raven::texture_destroy(tex_id);
        tex_id = 0;
    }
}

// Releases all GPU textures owned by `icons`.
fn hud_icons_destroy(icons: HudIcons&) {
    destroy_icon_tex(icons.play);
    destroy_icon_tex(icons.pause);
    destroy_icon_tex(icons.replay);
    destroy_icon_tex(icons.prev);
    destroy_icon_tex(icons.next);
    destroy_icon_tex(icons.step_back);
    destroy_icon_tex(icons.step_fwd);
    destroy_icon_tex(icons.loop_icon);
    destroy_icon_tex(icons.subs);
    destroy_icon_tex(icons.scope);
    destroy_icon_tex(icons.open);
    destroy_icon_tex(icons.vol_on);
    destroy_icon_tex(icons.vol_mute);
    destroy_icon_tex(icons.fs_enter);
    destroy_icon_tex(icons.fs_exit);
    destroy_icon_tex(icons.win_min);
    destroy_icon_tex(icons.win_max);
    destroy_icon_tex(icons.win_restore);
    destroy_icon_tex(icons.win_close);
    destroy_icon_tex(icons.brand_mark);
}

fn hud_icon_tex_id(icons: const HudIcons&, kind: HudIconKind) -> u32 {
    match kind {
        Play => { return icons.play; },
        Pause => { return icons.pause; },
        Replay => { return icons.replay; },
        Prev => { return icons.prev; },
        Next => { return icons.next; },
        StepBack => { return icons.step_back; },
        StepFwd => { return icons.step_fwd; },
        Loop => { return icons.loop_icon; },
        Subs => { return icons.subs; },
        Scope => { return icons.scope; },
        Open => { return icons.open; },
        VolOn => { return icons.vol_on; },
        VolMute => { return icons.vol_mute; },
        FsEnter => { return icons.fs_enter; },
        FsExit => { return icons.fs_exit; },
        WinMin => { return icons.win_min; },
        WinMax => { return icons.win_max; },
        WinRestore => { return icons.win_restore; },
        WinClose => { return icons.win_close; },
    }
}

fn draw_fallback_play(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, rgba: u32) {
    let t = sdf_clamp(sz * 0.1, 1.2, 2.5);
    let x0 = x + sz * 0.34;
    let x1 = x + sz * 0.78;
    let y0 = y + sz * 0.24;
    let ym = y + sz * 0.50;
    let y1 = y + sz * 0.76;
    let _ = raven::dl_push_line(dl, x0, y0, x0, y1, t, rgba);
    let _ = raven::dl_push_line(dl, x0, y0, x1, ym, t, rgba);
    let _ = raven::dl_push_line(dl, x1, ym, x0, y1, t, rgba);
}

fn draw_fallback_pause(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, rgba: u32) {
    let pw = sz * 0.16;
    let ph = sz * 0.52;
    let py = y + (sz - ph) * 0.5;
    let pr = pw * 0.45;
    let _ = raven::dl_push_rect(dl, x + sz * 0.28, py, pw, ph, pr, rgba);
    let _ = raven::dl_push_rect(dl, x + sz * 0.56, py, pw, ph, pr, rgba);
}

fn draw_fallback_replay(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, rgba: u32) {
    let t = sdf_clamp(sz * 0.08, 1.2, 2.0);
    let d = sz * 0.52;
    let _ = raven::dl_push_rect_outline(dl, x + sz * 0.24, y + sz * 0.24, d, d, d * 0.5, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.54, y + sz * 0.14, x + sz * 0.66, y + sz * 0.26, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.66, y + sz * 0.26, x + sz * 0.52, y + sz * 0.36, t, rgba);
}

fn draw_fallback_prev(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, rgba: u32) {
    let t = sdf_clamp(sz * 0.09, 1.2, 2.2);
    let bw = sdf_clamp(sz * 0.10, 1.5, 3.0);
    let y0 = y + sz * 0.26;
    let ym = y + sz * 0.50;
    let y1 = y + sz * 0.74;
    let _ = raven::dl_push_rect(dl, x + sz * 0.22, y0, bw, y1 - y0, 1.0, rgba);
    let tx0 = x + sz * 0.40;
    let tx1 = x + sz * 0.76;
    let _ = raven::dl_push_line(dl, tx0, ym, tx1, y0, t, rgba);
    let _ = raven::dl_push_line(dl, tx1, y0, tx1, y1, t, rgba);
    let _ = raven::dl_push_line(dl, tx1, y1, tx0, ym, t, rgba);
}

fn draw_fallback_next(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, rgba: u32) {
    let t = sdf_clamp(sz * 0.09, 1.2, 2.2);
    let bw = sdf_clamp(sz * 0.10, 1.5, 3.0);
    let y0 = y + sz * 0.26;
    let ym = y + sz * 0.50;
    let y1 = y + sz * 0.74;
    let tx0 = x + sz * 0.24;
    let tx1 = x + sz * 0.60;
    let _ = raven::dl_push_line(dl, tx0, y0, tx1, ym, t, rgba);
    let _ = raven::dl_push_line(dl, tx1, ym, tx0, y1, t, rgba);
    let _ = raven::dl_push_line(dl, tx0, y1, tx0, y0, t, rgba);
    let _ = raven::dl_push_rect(dl, x + sz * 0.78 - bw, y0, bw, y1 - y0, 1.0, rgba);
}

fn draw_fallback_loop(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, rgba: u32) {
    let t = sdf_clamp(sz * 0.08, 1.2, 2.0);
    let _ = raven::dl_push_rect_outline(dl, x + sz * 0.22, y + sz * 0.28, sz * 0.56, sz * 0.44, sz * 0.14, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.62, y + sz * 0.18, x + sz * 0.74, y + sz * 0.28, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.38, y + sz * 0.82, x + sz * 0.26, y + sz * 0.72, t, rgba);
}

fn draw_fallback_subs(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, rgba: u32) {
    let t = sdf_clamp(sz * 0.08, 1.2, 2.0);
    let _ = raven::dl_push_rect_outline(dl, x + sz * 0.18, y + sz * 0.24, sz * 0.64, sz * 0.52, sz * 0.12, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.30, y + sz * 0.46, x + sz * 0.70, y + sz * 0.46, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.30, y + sz * 0.60, x + sz * 0.62, y + sz * 0.60, t, rgba);
}

fn draw_fallback_vol(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, muted: bool, rgba: u32) {
    let t = sdf_clamp(sz * 0.08, 1.2, 2.0);
    let _ = raven::dl_push_rect(dl, x + sz * 0.18, y + sz * 0.36, sz * 0.22, sz * 0.28, 1.5, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.36, y + sz * 0.36, x + sz * 0.52, y + sz * 0.22, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.36, y + sz * 0.64, x + sz * 0.52, y + sz * 0.78, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.52, y + sz * 0.22, x + sz * 0.52, y + sz * 0.78, t, rgba);
    if muted {
        let _ = raven::dl_push_line(dl, x + sz * 0.22, y + sz * 0.22, x + sz * 0.80, y + sz * 0.80, t, rgba);
    } else {
        let _ = raven::dl_push_line(dl, x + sz * 0.66, y + sz * 0.36, x + sz * 0.66, y + sz * 0.64, t, rgba);
        let _ = raven::dl_push_line(dl, x + sz * 0.80, y + sz * 0.26, x + sz * 0.80, y + sz * 0.74, t, rgba);
    }
}

fn draw_fallback_fs(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, exit: bool, rgba: u32) {
    let t = sdf_clamp(sz * 0.08, 1.2, 2.0);
    let o0 = x + sz * 0.20;
    let o1 = x + sz * 0.80;
    let oy0 = y + sz * 0.20;
    let oy1 = y + sz * 0.80;
    let leg = sz * 0.20;
    if !exit {
        let _ = raven::dl_push_line(dl, o0, oy0, o0 + leg, oy0, t, rgba);
        let _ = raven::dl_push_line(dl, o0, oy0, o0, oy0 + leg, t, rgba);
        let _ = raven::dl_push_line(dl, o1, oy0, o1 - leg, oy0, t, rgba);
        let _ = raven::dl_push_line(dl, o1, oy0, o1, oy0 + leg, t, rgba);
        let _ = raven::dl_push_line(dl, o0, oy1, o0 + leg, oy1, t, rgba);
        let _ = raven::dl_push_line(dl, o0, oy1, o0, oy1 - leg, t, rgba);
        let _ = raven::dl_push_line(dl, o1, oy1, o1 - leg, oy1, t, rgba);
        let _ = raven::dl_push_line(dl, o1, oy1, o1, oy1 - leg, t, rgba);
        return;
    }
    let ix0 = x + sz * 0.36;
    let ix1 = x + sz * 0.64;
    let iy0 = y + sz * 0.36;
    let iy1 = y + sz * 0.64;
    let _ = raven::dl_push_line(dl, ix0, iy0, o0, iy0, t, rgba);
    let _ = raven::dl_push_line(dl, ix0, iy0, ix0, oy0, t, rgba);
    let _ = raven::dl_push_line(dl, ix1, iy0, o1, iy0, t, rgba);
    let _ = raven::dl_push_line(dl, ix1, iy0, ix1, oy0, t, rgba);
    let _ = raven::dl_push_line(dl, ix0, iy1, o0, iy1, t, rgba);
    let _ = raven::dl_push_line(dl, ix0, iy1, ix0, oy1, t, rgba);
    let _ = raven::dl_push_line(dl, ix1, iy1, o1, iy1, t, rgba);
    let _ = raven::dl_push_line(dl, ix1, iy1, ix1, oy1, t, rgba);
}

fn draw_fallback_win(dl: raven::DisplayList&, kind: HudIconKind, x: f32, y: f32, sz: f32, rgba: u32) {
    let t = sdf_clamp(sz * 0.08, 1.2, 2.0);
    if kind == HudIconKind.WinMin {
        let _ = raven::dl_push_line(dl, x + sz * 0.25, y + sz * 0.5, x + sz * 0.75, y + sz * 0.5, t, rgba);
    } else if kind == HudIconKind.WinMax {
        let _ = raven::dl_push_rect_outline(dl, x + sz * 0.25, y + sz * 0.25, sz * 0.5, sz * 0.5, 2.0, t, rgba);
    } else if kind == HudIconKind.WinRestore {
        let _ = raven::dl_push_rect_outline(dl, x + sz * 0.30, y + sz * 0.20, sz * 0.45, sz * 0.45, 1.5, t, rgba);
        let _ = raven::dl_push_rect_outline(dl, x + sz * 0.22, y + sz * 0.32, sz * 0.45, sz * 0.45, 1.5, t, rgba);
    } else {
        let _ = raven::dl_push_line(dl, x + sz * 0.28, y + sz * 0.28, x + sz * 0.72, y + sz * 0.72, t, rgba);
        let _ = raven::dl_push_line(dl, x + sz * 0.72, y + sz * 0.28, x + sz * 0.28, y + sz * 0.72, t, rgba);
    }
}

fn draw_fallback_scope(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, rgba: u32) {
    let t = sdf_clamp(sz * 0.08, 1.2, 2.0);
    let _ = raven::dl_push_rect_outline(dl, x + sz * 0.16, y + sz * 0.24, sz * 0.68, sz * 0.52, sz * 0.1, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.25, y + sz * 0.54, x + sz * 0.42, y + sz * 0.36, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.42, y + sz * 0.36, x + sz * 0.58, y + sz * 0.64, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.58, y + sz * 0.64, x + sz * 0.75, y + sz * 0.46, t, rgba);
}

fn draw_fallback_open(dl: raven::DisplayList&, x: f32, y: f32, sz: f32, rgba: u32) {
    let t = sdf_clamp(sz * 0.08, 1.2, 2.0);
    let mx = x + sz * 0.5;
    let y_top = y + sz * 0.24;
    let y_mid = y + sz * 0.55;
    let _ = raven::dl_push_line(dl, mx, y_top, x + sz * 0.26, y_mid, t, rgba);
    let _ = raven::dl_push_line(dl, mx, y_top, x + sz * 0.74, y_mid, t, rgba);
    let _ = raven::dl_push_line(dl, x + sz * 0.26, y_mid, x + sz * 0.74, y_mid, t, rgba);
    let _ = raven::dl_push_rect(dl, x + sz * 0.24, y + sz * 0.68, sz * 0.52, t * 1.2, 1.0, rgba);
}

fn draw_icon_fallback(dl: raven::DisplayList&, kind: HudIconKind, x: f32, y: f32, sz: f32, rgba: u32) {
    match kind {
        Play => { draw_fallback_play(dl, x, y, sz, rgba); },
        Pause => { draw_fallback_pause(dl, x, y, sz, rgba); },
        Replay => { draw_fallback_replay(dl, x, y, sz, rgba); },
        Prev => { draw_fallback_prev(dl, x, y, sz, rgba); },
        Next => { draw_fallback_next(dl, x, y, sz, rgba); },
        StepBack => { draw_fallback_prev(dl, x, y, sz, rgba); },
        StepFwd => { draw_fallback_next(dl, x, y, sz, rgba); },
        Loop => { draw_fallback_loop(dl, x, y, sz, rgba); },
        Subs => { draw_fallback_subs(dl, x, y, sz, rgba); },
        Scope => { draw_fallback_scope(dl, x, y, sz, rgba); },
        Open => { draw_fallback_open(dl, x, y, sz, rgba); },
        VolOn => { draw_fallback_vol(dl, x, y, sz, false, rgba); },
        VolMute => { draw_fallback_vol(dl, x, y, sz, true, rgba); },
        FsEnter => { draw_fallback_fs(dl, x, y, sz, false, rgba); },
        FsExit => { draw_fallback_fs(dl, x, y, sz, true, rgba); },
        WinMin => { draw_fallback_win(dl, kind, x, y, sz, rgba); },
        WinMax => { draw_fallback_win(dl, kind, x, y, sz, rgba); },
        WinRestore => { draw_fallback_win(dl, kind, x, y, sz, rgba); },
        WinClose => { draw_fallback_win(dl, kind, x, y, sz, rgba); },
    }
}

// Draws `kind` via its baked SDF GPU texture or geometric DisplayList fallback when headless.
fn hud_draw_icon(
    dl:    raven::DisplayList&,
    icons: const HudIcons&,
    kind:  HudIconKind,
    x:     f32,
    y:     f32,
    sz:    f32,
    rgba:  u32,
) {
    guard sz > 1.0 else { return; }
    let tex_id = hud_icon_tex_id(icons, kind);
    if tex_id != 0 {
        let _ = raven::dl_push_image(dl, tex_id, x, y, sz, sz, rgba);
        return;
    }
    draw_icon_fallback(dl, kind, x, y, sz, rgba);
}
