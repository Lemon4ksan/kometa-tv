// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

struct Vp8FrameHdr {
    is_keyframe:   bool,
    version:       i32,
    is_shown:      bool,
    part0_sz:      i64,
    hdr_sz:        i64,
    w:             i64,
    h:             i64,
    scale_w:       i32,
    scale_h:       i32,
    size_changed:  bool,
    color_space:   i32,
    clamping_type: i32,
}

struct Vp8SegHdr {
    enabled:     bool,
    update_map:  bool,
    update_data: bool,
    abs_mode:    bool,
    quant_idx:   i32[4],
    lf_level:    i32[4],
    tree_probs:  u8[3],
}

struct Vp8QuantHdr {
    q_index:       i32,
    y1_dc_delta_q: i32,
    y2_dc_delta_q: i32,
    y2_ac_delta_q: i32,
    uv_dc_delta_q: i32,
    uv_ac_delta_q: i32,
    delta_update:  bool,
}

struct Vp8RefHdr {
    refresh_gf:      bool,
    refresh_arf:     bool,
    copy_gf:         i32,
    copy_arf:        i32,
    sign_bias:       bool[4],
    refresh_entropy: bool,
    refresh_last:    bool,
}

struct Vp8EntropyHdr {
    coeff_probs:        u8[1056],
    mv_probs:           u8[38],
    y_mode_probs:       u8[4],
    uv_mode_probs:      u8[3],
    coeff_skip_enabled: bool,
    coeff_skip_prob:    u8,
    prob_inter:         u8,
    prob_last:          u8,
    prob_gf:            u8,
}

struct Vp8MbInfo {
    y_mode:      i32,
    uv_mode:     i32,
    segment_id:  i32,
    ref_frame:   i32,
    skip_coeff:  bool,
    has_nonzero: bool,
    mv_x:        i32,
    mv_y:        i32,
    b_modes:     i32[16],
    b_mvs_x:     i32[16],
    b_mvs_y:     i32[16],
}

struct Vp8MvClampRect {
    to_left:   i32,
    to_right:  i32,
    to_top:    i32,
    to_bottom: i32,
}

fn vp8_maybe_signed(d: Vp8BoolDecoder&, src: const u8[:], bits: i32) -> i32 {
    if d.read_bit(src) == 0 {
        return 0;
    }
    return d.read_signed(src, bits);
}

fn vp8_parse_kf_size(data: const u8[:], hdr: Vp8FrameHdr&) -> i32 {
    guard data.len >= 10 else { return -1; }
    if data[3] != 0x9d || data[4] != 0x01 || data[5] != 0x2a {
        return -2;
    }
    let k0: u32 = data[6];
    let k1: u32 = data[7];
    let k2: u32 = data[8];
    let k3: u32 = data[9];
    let kraw = k0 | (k1 << 8) | (k2 << 16) | (k3 << 24);
    let new_w: i64 = kraw & 0x3FFF;
    let new_h: i64 = (kraw >> 16) & 0x3FFF;
    if new_w <= 0 || new_h <= 0 { return -2; }
    if hdr.w != new_w || hdr.h != new_h {
        hdr.size_changed = true;
    }
    hdr.w = new_w;
    hdr.h = new_h;
    hdr.scale_w = ((kraw >> 14) & 3) as! i32;
    hdr.scale_h = ((kraw >> 30) & 3) as! i32;
    return 0;
}

// Parse the 3-byte uncompressed VP8 frame tag and optional 7-byte keyframe header (RFC 6386 Section 9.1).
fn vp8_parse_frame_hdr(data: const u8[:], hdr: Vp8FrameHdr&) -> i32 {
    guard data.len >= 3 else { return -1; }
    let b0: u32 = data[0];
    let b1: u32 = data[1];
    let b2: u32 = data[2];
    let raw = b0 | (b1 << 8) | (b2 << 16);
    let is_kf = (raw & 1) == 0;
    let part0_sz: i64 = raw >> 5;
    if ((raw >> 3) & 1) != 0 { return -2; }
    let hdr_sz: i64 = if is_kf { 10 } else { 3 };
    if data.len <= part0_sz + hdr_sz { return -1; }

    hdr.is_keyframe = is_kf;
    hdr.version = ((raw >> 1) & 3) as! i32;
    hdr.is_shown = ((raw >> 4) & 1) != 0;
    hdr.part0_sz = part0_sz;
    hdr.hdr_sz = hdr_sz;
    hdr.size_changed = false;
    return if is_kf { vp8_parse_kf_size(data, hdr) } else { 0 };
}

fn vp8_reset_seg_hdr(hdr: Vp8SegHdr&) {
    hdr.enabled = false;
    hdr.update_map = false;
    hdr.update_data = false;
    hdr.abs_mode = false;
    for i in 4 {
        hdr.quant_idx[i] = 0;
        hdr.lf_level[i] = 0;
    }
    for i in 3 { hdr.tree_probs[i] = 0; }
}

fn vp8_parse_seg_hdr(d: Vp8BoolDecoder&, src: const u8[:], hdr: Vp8SegHdr&, is_kf: bool) {
    if is_kf { vp8_reset_seg_hdr(hdr); }
    hdr.enabled = d.read_bit(src) != 0;
    if !hdr.enabled {
        hdr.update_map = false;
        hdr.update_data = false;
        return;
    }
    hdr.update_map = d.read_bit(src) != 0;
    hdr.update_data = d.read_bit(src) != 0;
    if hdr.update_data {
        hdr.abs_mode = d.read_bit(src) != 0;
        for i in 4 { hdr.quant_idx[i] = vp8_maybe_signed(d, src, 7); }
        for i in 4 { hdr.lf_level[i] = vp8_maybe_signed(d, src, 6); }
    }
    if hdr.update_map {
        for i in 3 {
            hdr.tree_probs[i] = if d.read_bit(src) != 0 {
                d.read_lit(src, 8) as! u8
            } else {
                255
            };
        }
    }
}

fn vp8_reset_lf_hdr(hdr: Vp8LfHdr&, is_kf: bool) {
    hdr.use_simple = false;
    hdr.level = 0;
    hdr.sharpness = 0;
    hdr.delta_enabled = false;
    hdr.is_keyframe = is_kf;
    for i in 4 {
        hdr.ref_delta[i] = 0;
        hdr.mode_delta[i] = 0;
    }
}

fn vp8_parse_lf_hdr(d: Vp8BoolDecoder&, src: const u8[:], hdr: Vp8LfHdr&, is_kf: bool) {
    if is_kf {
        vp8_reset_lf_hdr(hdr, true);
    } else {
        hdr.is_keyframe = false;
    }
    hdr.use_simple = d.read_bit(src) != 0;
    hdr.level = d.read_lit(src, 6) as! i32;
    hdr.sharpness = d.read_lit(src, 3) as! i32;
    hdr.delta_enabled = d.read_bit(src) != 0;
    if hdr.delta_enabled && d.read_bit(src) != 0 {
        for i in 4 { hdr.ref_delta[i] = vp8_maybe_signed(d, src, 6); }
        for i in 4 { hdr.mode_delta[i] = vp8_maybe_signed(d, src, 6); }
    }
}

fn vp8_parse_token_partitions(
    d:         Vp8BoolDecoder&,
    part0_src: const u8[:],
    rest:      const u8[:],
    part_offs: i64[:],
    part_lens: i64[:],
) -> i64 {
    guard part_offs.len >= 8 && part_lens.len >= 8 else { return -1; }
    let shift = d.read_lit(part0_src, 2) as! i64;
    let count: i64 = 1 << shift;
    guard count >= 1 && count <= 8 else { return -1; }
    let hdr_bytes = 3 * (count - 1);
    if rest.len < hdr_bytes { return -1; }
    var avail = rest.len - hdr_bytes;
    var cursor = hdr_bytes;
    for i in count {
        var sz: i64 = avail;
        if i < count - 1 {
            let p = i * 3;
            let b0: i64 = rest[p];
            let b1: i64 = rest[p + 1];
            let b2: i64 = rest[p + 2];
            sz = b0 | (b1 << 8) | (b2 << 16);
        }
        if avail < sz { return -1; }
        part_offs[i] = cursor;
        part_lens[i] = sz;
        cursor += sz;
        avail -= sz;
    }
    return count;
}

fn vp8_parse_quant_hdr(d: Vp8BoolDecoder&, src: const u8[:], hdr: Vp8QuantHdr&) {
    let prev_q = hdr.q_index;
    hdr.q_index = d.read_lit(src, 7) as! i32;
    hdr.y1_dc_delta_q = vp8_maybe_signed(d, src, 4);
    hdr.y2_dc_delta_q = vp8_maybe_signed(d, src, 4);
    hdr.y2_ac_delta_q = vp8_maybe_signed(d, src, 4);
    hdr.uv_dc_delta_q = vp8_maybe_signed(d, src, 4);
    hdr.uv_ac_delta_q = vp8_maybe_signed(d, src, 4);
    hdr.delta_update = (prev_q != hdr.q_index) || (hdr.y1_dc_delta_q != 0) ||
        (hdr.y2_dc_delta_q != 0) || (hdr.y2_ac_delta_q != 0) ||
        (hdr.uv_dc_delta_q != 0) || (hdr.uv_ac_delta_q != 0);
}

fn vp8_parse_ref_hdr(d: Vp8BoolDecoder&, src: const u8[:], hdr: Vp8RefHdr&, is_kf: bool) {
    if is_kf {
        hdr.refresh_gf = true;
        hdr.refresh_arf = true;
        hdr.copy_gf = 0;
        hdr.copy_arf = 0;
        hdr.sign_bias[VP8_REF_GOLDEN] = false;
        hdr.sign_bias[VP8_REF_ALTREF] = false;
        hdr.refresh_entropy = d.read_bit(src) != 0;
        hdr.refresh_last = true;
        return;
    }
    hdr.refresh_gf = d.read_bit(src) != 0;
    hdr.refresh_arf = d.read_bit(src) != 0;
    hdr.copy_gf = if hdr.refresh_gf { 0 } else { d.read_lit(src, 2) as! i32 };
    hdr.copy_arf = if hdr.refresh_arf { 0 } else { d.read_lit(src, 2) as! i32 };
    hdr.sign_bias[VP8_REF_GOLDEN] = d.read_bit(src) != 0;
    hdr.sign_bias[VP8_REF_ALTREF] = d.read_bit(src) != 0;
    hdr.refresh_entropy = d.read_bit(src) != 0;
    hdr.refresh_last = d.read_bit(src) != 0;
}

fn vp8_load_default_probs(hdr: Vp8EntropyHdr&) {
    for i in 1056 { hdr.coeff_probs[i] = VP8_DEF_COEFF_PROBS[i]; }
    for i in 38 { hdr.mv_probs[i] = VP8_DEF_MV_PROBS[i]; }
    for i in 4 { hdr.y_mode_probs[i] = VP8_DEF_YMODE_PROBS[i]; }
    for i in 3 { hdr.uv_mode_probs[i] = VP8_DEF_UVMODE_PROBS[i]; }
}

fn vp8_parse_inter_probs(
    rng: u32&,
    val: u64&,
    bc:  i32&,
    pos: i64&,
    ov:  i64&,
    src: const u8[:],
    hdr: Vp8EntropyHdr&,
) {
    hdr.prob_inter = read_lit_local(rng, val, bc, pos, ov, src, 8) as! u8;
    hdr.prob_last = read_lit_local(rng, val, bc, pos, ov, src, 8) as! u8;
    hdr.prob_gf = read_lit_local(rng, val, bc, pos, ov, src, 8) as! u8;
    if read_bool_local(rng, val, bc, pos, ov, src, 128) != 0 {
        for i in 4 { hdr.y_mode_probs[i] = read_lit_local(rng, val, bc, pos, ov, src, 8) as! u8; }
    }
    if read_bool_local(rng, val, bc, pos, ov, src, 128) != 0 {
        for i in 3 { hdr.uv_mode_probs[i] = read_lit_local(rng, val, bc, pos, ov, src, 8) as! u8; }
    }
    for i in 38 {
        if read_bool_local(rng, val, bc, pos, ov, src, VP8_MV_UPDATE_PROBS[i]) != 0 {
            let x = read_lit_local(rng, val, bc, pos, ov, src, 7) as! i32;
            hdr.mv_probs[i] = (if x != 0 { x << 1 } else { 1 }) as! u8;
        }
    }
}

fn vp8_parse_entropy_hdr(
    d:     Vp8BoolDecoder&,
    src:   const u8[:],
    hdr:   Vp8EntropyHdr&,
    is_kf: bool,
) {
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    for i in 1056 {
        if read_bool_local(rng, val, bc, pos, ov, src, VP8_COEF_UPDATE_PROBS[i]) != 0 {
            hdr.coeff_probs[i] = read_lit_local(rng, val, bc, pos, ov, src, 8) as! u8;
        }
    }
    hdr.coeff_skip_enabled = read_bool_local(rng, val, bc, pos, ov, src, 128) != 0;
    if hdr.coeff_skip_enabled {
        hdr.coeff_skip_prob = read_lit_local(rng, val, bc, pos, ov, src, 8) as! u8;
    }
    if !is_kf {
        vp8_parse_inter_probs(rng, val, bc, pos, ov, src, hdr);
    }
    d.range = rng;
    d.value = val;
    d.bit_count = bc;
    d.pos = pos;
    d.overread_bytes = ov;
}

fn vp8_above_b_mode(mb: const Vp8MbInfo&, above: const Vp8MbInfo&, b: i64) -> i32 {
    if b >= 4 && b < 16 { return mb.b_modes[b - 4]; }
    if above.y_mode == VP8_DC_PRED { return VP8_B_DC_PRED; }
    if above.y_mode == VP8_V_PRED { return VP8_B_VE_PRED; }
    if above.y_mode == VP8_H_PRED { return VP8_B_HE_PRED; }
    if above.y_mode == VP8_TM_PRED { return VP8_B_TM_PRED; }
    if b >= 0 && b < 4 { return above.b_modes[b + 12]; }
    return VP8_B_DC_PRED;
}

fn vp8_left_b_mode(mb: const Vp8MbInfo&, left: const Vp8MbInfo&, b: i64) -> i32 {
    if (b & 3) != 0 && b > 0 && b < 16 { return mb.b_modes[b - 1]; }
    if left.y_mode == VP8_DC_PRED { return VP8_B_DC_PRED; }
    if left.y_mode == VP8_V_PRED { return VP8_B_VE_PRED; }
    if left.y_mode == VP8_H_PRED { return VP8_B_HE_PRED; }
    if left.y_mode == VP8_TM_PRED { return VP8_B_TM_PRED; }
    if b >= 0 && b <= 12 { return left.b_modes[b + 3]; }
    return VP8_B_DC_PRED;
}

fn vp8_read_kf_mb_mode(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    mb:     Vp8MbInfo&,
    left:   const Vp8MbInfo&,
    above:  const Vp8MbInfo&,
) {
    let ym = read_tree_local_p(rng, val, bc, pos_ov, src, VP8_KF_YMODE_TREE[..], VP8_KF_YMODE_PROBS[..]);
    if ym == VP8_B_PRED {
        for b in 16 {
            let am = vp8_above_b_mode(mb, above, b);
            let lm = vp8_left_b_mode(mb, left, b);
            let p_off: i64 = (am * 10 + lm) * 9;
            guard 9 <= VP8_KF_BMODE_PROBS.len && p_off >= 0 && p_off <= VP8_KF_BMODE_PROBS.len - 9 else { break; }
            mb.b_modes[b] = read_tree_local_p(rng, val, bc, pos_ov, src, VP8_BMODE_TREE[..], VP8_KF_BMODE_PROBS[p_off..p_off + 9]);
        }
    }
    mb.y_mode = ym;
    mb.uv_mode = read_tree_local_p(rng, val, bc, pos_ov, src, VP8_UVMODE_TREE[..], VP8_KF_UVMODE_PROBS[..]);
    mb.mv_x = 0;
    mb.mv_y = 0;
    mb.ref_frame = VP8_REF_CURRENT;
}

fn vp8_read_intra_mb_mode(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    mb:     Vp8MbInfo&,
    hdr:    const Vp8EntropyHdr&,
) {
    let ym = read_tree_local_p(rng, val, bc, pos_ov, src, VP8_YMODE_TREE[..], hdr.y_mode_probs[..]);
    if ym == VP8_B_PRED {
        for b in 16 {
            mb.b_modes[b] = read_tree_local_p(rng, val, bc, pos_ov, src, VP8_BMODE_TREE[..], VP8_DEF_BMODE_PROBS[..]);
        }
    }
    mb.y_mode = ym;
    mb.uv_mode = read_tree_local_p(rng, val, bc, pos_ov, src, VP8_UVMODE_TREE[..], hdr.uv_mode_probs[..]);
    mb.mv_x = 0;
    mb.mv_y = 0;
    mb.ref_frame = VP8_REF_CURRENT;
}

checkfree inline fn vp8_clamp_mv_inplace(x: i32&, y: i32&, bounds: const Vp8MvClampRect&) {
    if x < bounds.to_left { x = bounds.to_left; }
    if x > bounds.to_right { x = bounds.to_right; }
    if y < bounds.to_top { y = bounds.to_top; }
    if y > bounds.to_bottom { y = bounds.to_bottom; }
}

checkfree inline fn vp8_apply_mv_bias_inplace(
    src_ref:   i32,
    cur_ref:   i32,
    sign_bias: const bool[:],
    mv_x:      i32&,
    mv_y:      i32&,
) {
    let sr: i64 = src_ref;
    let cr: i64 = cur_ref;
    guard sr >= 0 && sr < sign_bias.len && cr >= 0 && cr < sign_bias.len else { return; }
    if sign_bias[sr] != sign_bias[cr] {
        mv_x = -mv_x;
        mv_y = -mv_y;
    }
}

checkfree inline fn vp8_clamp_mv(mv_x: i32, mv_y: i32, bounds: const Vp8MvClampRect&) -> i32, i32 {
    var x = mv_x;
    var y = mv_y;
    vp8_clamp_mv_inplace(x, y, bounds);
    return x, y;
}

checkfree inline fn vp8_read_long_mv_mag(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    mvc:    const u8[:],
) -> i32 {
    guard mvc.len >= 19 else { return 0; }
    var x: i32 = 0;
    for i in 3 {
        if read_bool_local_p(rng, val, bc, pos_ov, src, mvc[9 + i]) != 0 { x += 1 << (i as! i32); }
    }
    var j: i64 = 9;
    while j > 3 {
        if read_bool_local_p(rng, val, bc, pos_ov, src, mvc[9 + j]) != 0 { x += 1 << (j as! i32); }
        j -= 1;
    }
    if (x & 0xFFF0) == 0 || read_bool_local_p(rng, val, bc, pos_ov, src, mvc[12]) != 0 {
        x += 8;
    }
    return x;
}

checkfree inline fn vp8_read_mv_comp(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    mvc:    const u8[:],
) -> i32 {
    guard mvc.len >= 19 else { return 0; }
    var x = if read_bool_local_p(rng, val, bc, pos_ov, src, mvc[0]) != 0 {
        vp8_read_long_mv_mag(rng, val, bc, pos_ov, src, mvc)
    } else {
        read_tree_local_p(rng, val, bc, pos_ov, src, VP8_SMALL_MV_TREE[..], mvc[2..])
    };
    if x != 0 && read_bool_local_p(rng, val, bc, pos_ov, src, mvc[1]) != 0 {
        x = -x;
    }
    return x << 1;
}

checkfree fn vp8_read_mv(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    probs:  const u8[:],
    mx_out: i32&,
    my_out: i32&,
) {
    guard probs.len >= 38 else { mx_out = 0; my_out = 0; return; }
    var r = rng;
    var v = val;
    var b = bc;
    var p = pos_ov;
    my_out = vp8_read_mv_comp(r, v, b, p, src, probs[0..]);
    mx_out = vp8_read_mv_comp(r, v, b, p, src, probs[19..]);
    rng = r; val = v; bc = b; pos_ov = p;
}

checkfree inline fn vp8_apply_mv_bias(
    src_ref:   i32,
    cur_ref:   i32,
    sign_bias: const bool[:],
    mv_x:      i32,
    mv_y:      i32,
) -> i32, i32 {
    let sr: i64 = src_ref;
    let cr: i64 = cur_ref;
    guard sr >= 0 && sr < sign_bias.len && cr >= 0 && cr < sign_bias.len else { return mv_x, mv_y; }
    if sign_bias[sr] != sign_bias[cr] {
        return -mv_x, -mv_y;
    }
    return mv_x, mv_y;
}

inline fn vp8_accum_near_mv(
    nbr:     const Vp8MbInfo&,
    cur_ref: i32,
    sb:      const bool[:],
    near_x:  i32[:],
    near_y:  i32[:],
    cnt:     i32[:],
    idx:     i64,
    weight:  i32,
    dup_chk: bool,
) -> i64 {
    guard idx >= 0 && idx < 3 && near_x.len >= 4 && near_y.len >= 4 && cnt.len >= 4 else {
        return idx;
    }
    if nbr.ref_frame == VP8_REF_CURRENT { return idx; }
    if nbr.mv_x == 0 && nbr.mv_y == 0 {
        cnt[0] += weight;
        return idx;
    }
    var nidx = idx;
    var bx = nbr.mv_x;
    var by = nbr.mv_y;
    vp8_apply_mv_bias_inplace(nbr.ref_frame, cur_ref, sb, bx, by);
    if !dup_chk || bx != near_x[nidx] || by != near_y[nidx] {
        nidx += 1;
        near_x[nidx] = bx;
        near_y[nidx] = by;
    }
    cnt[nidx] += weight;
    return nidx;
}

inline fn vp8_find_near_mvs(
    mb:        const Vp8MbInfo&,
    left:      const Vp8MbInfo&,
    above:     const Vp8MbInfo&,
    aboveleft: const Vp8MbInfo&,
    sign_bias: const bool[:],
    near_x:    i32[:],
    near_y:    i32[:],
    cnt:       i32[:],
) {
    guard near_x.len >= 4 && near_y.len >= 4 && cnt.len >= 4 else { return; }
    for i in 4 {
        near_x[i] = 0;
        near_y[i] = 0;
        cnt[i] = 0;
    }
    var idx = vp8_accum_near_mv(above, mb.ref_frame, sign_bias, near_x, near_y, cnt, 0, 2, false);
    idx = vp8_accum_near_mv(left, mb.ref_frame, sign_bias, near_x, near_y, cnt, idx, 2, true);
    idx = vp8_accum_near_mv(aboveleft, mb.ref_frame, sign_bias, near_x, near_y, cnt, idx, 1, true);
    let safe_idx = idx & 3;
    if cnt[3] != 0 && near_x[safe_idx] == near_x[1] && near_y[safe_idx] == near_y[1] {
        cnt[1] += 1;
    }
    let ab_s: i32 = if above.y_mode == VP8_SPLITMV { 1 } else { 0 };
    let lf_s: i32 = if left.y_mode == VP8_SPLITMV { 1 } else { 0 };
    let al_s: i32 = if aboveleft.y_mode == VP8_SPLITMV { 1 } else { 0 };
    cnt[3] = (ab_s + lf_s) * 2 + al_s;
    if cnt[2] > cnt[1] {
        let tc = cnt[1];
        cnt[1] = cnt[2];
        cnt[2] = tc;
        let tx = near_x[1];
        let ty = near_y[1];
        near_x[1] = near_x[2];
        near_y[1] = near_y[2];
        near_x[2] = tx;
        near_y[2] = ty;
    }
    if cnt[1] >= cnt[0] {
        near_x[0] = near_x[1];
        near_y[0] = near_y[1];
    }
}

fn vp8_sub_mv_neighbor(
    mb:    const Vp8MbInfo&,
    left:  const Vp8MbInfo&,
    above: const Vp8MbInfo&,
    b:     i64,
) -> i32, i32, i32, i32 {
    var lx: i32 = 0;
    var ly: i32 = 0;
    if (b & 3) == 0 && b >= 0 && b <= 12 {
        if left.y_mode == VP8_SPLITMV {
            lx = left.b_mvs_x[b + 3];
            ly = left.b_mvs_y[b + 3];
        } else {
            lx = left.mv_x;
            ly = left.mv_y;
        }
    } else if b > 0 && b < 16 {
        lx = mb.b_mvs_x[b - 1];
        ly = mb.b_mvs_y[b - 1];
    }
    var ax: i32 = 0;
    var ay: i32 = 0;
    if b < 4 && b >= 0 {
        if above.y_mode == VP8_SPLITMV {
            ax = above.b_mvs_x[b + 12];
            ay = above.b_mvs_y[b + 12];
        } else {
            ax = above.mv_x;
            ay = above.mv_y;
        }
    } else if b >= 4 && b < 16 {
        ax = mb.b_mvs_x[b - 4];
        ay = mb.b_mvs_y[b - 4];
    }
    return lx, ly, ax, ay;
}

fn vp8_read_split_sub_mv(
    rng:     u32&,
    val:     u64&,
    bc:      i32&,
    pos_ov:  i64&,
    src:     const u8[:],
    mb:      const Vp8MbInfo&,
    left:    const Vp8MbInfo&,
    above:   const Vp8MbInfo&,
    hdr:     const Vp8EntropyHdr&,
    first_k: i64,
    best_x:  i32,
    best_y:  i32,
) -> i32, i32 {
    let lx, ly, ax, ay = vp8_sub_mv_neighbor(mb, left, above, first_k);
    let lez = (lx == 0 && ly == 0);
    let aez = (ax == 0 && ay == 0);
    let lea = (lx == ax && ly == ay);
    var ctx: i64 = 0;
    if lea && lez {
        ctx = 4;
    } else if lea {
        ctx = 3;
    } else if aez {
        ctx = 2;
    } else if lez {
        ctx = 1;
    }
    let sub_mode = read_tree_local_p(rng, val, bc, pos_ov, src, VP8_SUBMV_REF_TREE[..], VP8_SUBMV_REF_PROBS[ctx * 3..]);
    if sub_mode == VP8_LEFT4X4 { return lx, ly; }
    if sub_mode == VP8_ABOVE4X4 { return ax, ay; }
    if sub_mode == VP8_NEW4X4 {
        var rx: i32 = 0;
        var ry: i32 = 0;
        vp8_read_mv(rng, val, bc, pos_ov, src, hdr.mv_probs[..], rx, ry);
        return rx + best_x, ry + best_y;
    }
    return 0, 0;
}

fn vp8_find_part_first(p_off: i64, part_id: i32) -> i64 {
    guard 16 <= VP8_MV_PARTITIONS.len && p_off >= 0 && p_off <= VP8_MV_PARTITIONS.len - 16 else { return 16; }
    for k in 16 {
        if VP8_MV_PARTITIONS[p_off + k] == part_id { return k; }
    }
    return 16;
}

fn vp8_read_split_mv(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    mb:     Vp8MbInfo&,
    left:   const Vp8MbInfo&,
    above:  const Vp8MbInfo&,
    hdr:    const Vp8EntropyHdr&,
    best_x: i32,
    best_y: i32,
) {
    let pid = read_tree_local_p(rng, val, bc, pos_ov, src, VP8_SPLIT_MV_TREE[..], VP8_SPLIT_MV_PROBS[..]);
    let p_off: i64 = pid * 16;
    guard 16 <= VP8_MV_PARTITIONS.len && p_off >= 0 && p_off <= VP8_MV_PARTITIONS.len - 16 else { return; }
    var mask: u32 = 0;
    var j:    i32 = 0;
    while mask < 0xFFFF {
        let first_k = vp8_find_part_first(p_off, j);
        guard first_k < 16 else { break; }
        let mvx, mvy = vp8_read_split_sub_mv(rng, val, bc, pos_ov, src, mb, left, above, hdr, first_k, best_x, best_y);
        for k in 16 {
            if VP8_MV_PARTITIONS[p_off + k] == j {
                mb.b_mvs_x[k] = mvx;
                mb.b_mvs_y[k] = mvy;
                mask |= (1 as! u32) << (k as! i32);
            }
        }
        j += 1;
    }
    mb.mv_x = mb.b_mvs_x[15];
    mb.mv_y = mb.b_mvs_y[15];
}

inline fn vp8_read_segment_id(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    seg:    const Vp8SegHdr&,
) -> i32 {
    if read_bool_local_p(rng, val, bc, pos_ov, src, seg.tree_probs[0]) != 0 {
        return 2 + read_bool_local_p(rng, val, bc, pos_ov, src, seg.tree_probs[2]);
    }
    return read_bool_local_p(rng, val, bc, pos_ov, src, seg.tree_probs[1]);
}

inline fn vp8_fill_mv_mode_probs(cnt: const i32[:], probs: u8[:]) {
    guard cnt.len >= 4 && probs.len >= 4 else { return; }
    for i in 4 {
        let ci: i64 = cnt[i];
        let c:  i64 = if ci < 0 { 0 } else if ci > 5 { 5 } else { ci };
        let pidx = c * 4 + i;
        if pidx >= 0 && pidx < VP8_MV_COUNTS_TO_PROBS.len {
            probs[i] = VP8_MV_COUNTS_TO_PROBS[pidx];
        }
    }
}

inline fn vp8_apply_inter_mv_mode(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    mb:     Vp8MbInfo&,
    left:   const Vp8MbInfo&,
    above:  const Vp8MbInfo&,
    ent:    const Vp8EntropyHdr&,
    near_x: const i32[:],
    near_y: const i32[:],
    bounds: const Vp8MvClampRect&,
) {
    let ym = mb.y_mode;
    if ym == VP8_NEARESTMV {
        var cx = near_x[1];
        var cy = near_y[1];
        vp8_clamp_mv_inplace(cx, cy, bounds);
        mb.mv_x = cx;
        mb.mv_y = cy;
    } else if ym == VP8_NEARMV {
        var cx = near_x[2];
        var cy = near_y[2];
        vp8_clamp_mv_inplace(cx, cy, bounds);
        mb.mv_x = cx;
        mb.mv_y = cy;
    } else if ym == VP8_ZEROMV {
        mb.mv_x = 0;
        mb.mv_y = 0;
    } else if ym == VP8_NEWMV {
        var bx = near_x[0];
        var by = near_y[0];
        vp8_clamp_mv_inplace(bx, by, bounds);
        var dx: i32 = 0;
        var dy: i32 = 0;
        vp8_read_mv(rng, val, bc, pos_ov, src, ent.mv_probs[..], dx, dy);
        mb.mv_x = bx + dx;
        mb.mv_y = by + dy;
    } else {
        var bx = near_x[0];
        var by = near_y[0];
        vp8_clamp_mv_inplace(bx, by, bounds);
        vp8_read_split_mv(rng, val, bc, pos_ov, src, mb, left, above, ent, bx, by);
    }
}

inline fn vp8_read_inter_mb_mode(
    rng:       u32&,
    val:       u64&,
    bc:        i32&,
    pos_ov:    i64&,
    src:       const u8[:],
    mb:        Vp8MbInfo&,
    left:      const Vp8MbInfo&,
    above:     const Vp8MbInfo&,
    aboveleft: const Vp8MbInfo&,
    ent:       const Vp8EntropyHdr&,
    sign_bias: const bool[:],
    bounds:    const Vp8MvClampRect&,
) {
    mb.ref_frame = if read_bool_local_p(rng, val, bc, pos_ov, src, ent.prob_last) != 0 {
        2 + read_bool_local_p(rng, val, bc, pos_ov, src, ent.prob_gf)
    } else {
        VP8_REF_LAST
    };
    var near_x: i32[4] = [0; 4];
    var near_y: i32[4] = [0; 4];
    var cnt:    i32[4] = [0; 4];
    vp8_find_near_mvs(mb, left, above, aboveleft, sign_bias, near_x[..], near_y[..], cnt[..]);
    var probs: u8[4] = [0; 4];
    vp8_fill_mv_mode_probs(cnt[..], probs[..]);
    var ym: i32 = VP8_SPLITMV;
    if read_bool_local_p(rng, val, bc, pos_ov, src, probs[0]) == 0 {
        ym = VP8_ZEROMV;
    } else if read_bool_local_p(rng, val, bc, pos_ov, src, probs[1]) == 0 {
        ym = VP8_NEARESTMV;
    } else if read_bool_local_p(rng, val, bc, pos_ov, src, probs[2]) == 0 {
        ym = VP8_NEARMV;
    } else if read_bool_local_p(rng, val, bc, pos_ov, src, probs[3]) == 0 {
        ym = VP8_NEWMV;
    }
    mb.y_mode = ym;
    mb.uv_mode = ym;
    vp8_apply_inter_mv_mode(rng, val, bc, pos_ov, src, mb, left, above, ent, near_x[..], near_y[..], bounds);
}

inline fn vp8_decode_one_kf_mb_mode(
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
    mb:     Vp8MbInfo&,
    left:   const Vp8MbInfo&,
    above:  const Vp8MbInfo&,
    seg:    const Vp8SegHdr&,
    ent:    const Vp8EntropyHdr&,
) {
    mb.segment_id = if seg.update_map { vp8_read_segment_id(rng, val, bc, pos_ov, src, seg) } else { 0 };
    mb.skip_coeff = if ent.coeff_skip_enabled {
        read_bool_local_p(rng, val, bc, pos_ov, src, ent.coeff_skip_prob) != 0
    } else {
        false
    };
    vp8_read_kf_mb_mode(rng, val, bc, pos_ov, src, mb, left, above);
}

inline fn vp8_decode_one_inter_mb_mode(
    rng:       u32&,
    val:       u64&,
    bc:        i32&,
    pos_ov:    i64&,
    src:       const u8[:],
    mb:        Vp8MbInfo&,
    left:      const Vp8MbInfo&,
    above:     const Vp8MbInfo&,
    aboveleft: const Vp8MbInfo&,
    seg:       const Vp8SegHdr&,
    ent:       const Vp8EntropyHdr&,
    sign_bias: const bool[:],
    bounds:    const Vp8MvClampRect&,
) {
    if seg.update_map {
        mb.segment_id = vp8_read_segment_id(rng, val, bc, pos_ov, src, seg);
    }
    mb.skip_coeff = if ent.coeff_skip_enabled {
        read_bool_local_p(rng, val, bc, pos_ov, src, ent.coeff_skip_prob) != 0
    } else {
        false
    };
    if read_bool_local_p(rng, val, bc, pos_ov, src, ent.prob_inter) != 0 {
        vp8_read_inter_mb_mode(rng, val, bc, pos_ov, src, mb, left, above, aboveleft, ent, sign_bias, bounds);
    } else {
        vp8_read_intra_mb_mode(rng, val, bc, pos_ov, src, mb, ent);
    }
}

// Decode per-MB prediction modes, segments, and motion vectors for one MB row.
// `mbs` has `(mb_cols + 1)` elements per row with row 0 as zero border row and col 0 as border col.
fn vp8_decode_mb_row_modes(
    d:          Vp8BoolDecoder&,
    src:        const u8[:],
    mbs:        Vp8MbInfo[:],
    mbi_stride: i64,
    row:        i64,
    mb_cols:    i64,
    mb_rows:    i64,
    is_kf:      bool,
    seg:        const Vp8SegHdr&,
    ent:        const Vp8EntropyHdr&,
    sign_bias:  const bool[:],
) {
    guard mb_cols > 0 && row >= 0 && row < mb_rows && mbi_stride >= mb_cols + 1 else { return; }
    let need = mb_cols + 1;
    let cur_lo = (row + 1) * mbi_stride;
    let abv_lo = row * mbi_stride;
    let cur_hi = cur_lo + need;
    let abv_hi = abv_lo + need;
    guard need <= mbs.len && cur_lo >= 0 && cur_hi >= cur_lo && cur_hi <= mbs.len &&
        abv_lo >= 0 && abv_hi >= abv_lo && abv_hi <= mbs.len && cur_lo >= abv_hi else {
        return;
    }
    let rcur = mbs[cur_lo..cur_hi];
    let rabv = mbs[abv_lo..abv_hi];
    guard mb_cols + 1 <= rcur.len && mb_cols + 1 <= rabv.len else { return; }

    var bounds = Vp8MvClampRect {
        to_left:   -128,
        to_right:  (mb_cols as! i32) * 128,
        to_top:    -((row as! i32) + 1) * 128,
        to_bottom: ((mb_rows - row) as! i32) * 128,
    };

    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos_ov = pack_pos_ov(d.pos, d.overread_bytes);
    if is_kf {
        for col in mb_cols {
            vp8_decode_one_kf_mb_mode(rng, val, bc, pos_ov, src, rcur[col + 1], rcur[col], rabv[col + 1], seg, ent);
        }
    } else {
        for col in mb_cols {
            vp8_decode_one_inter_mb_mode(
                rng, val, bc, pos_ov, src, rcur[col + 1], rcur[col], rabv[col + 1], rabv[col], seg, ent, sign_bias,
                bounds,
            );
            bounds.to_left -= 128;
            bounds.to_right -= 128;
        }
    }
    d.range = rng;
    d.value = val;
    d.bit_count = bc; unpack_pos_ov(pos_ov, d.pos, d.overread_bytes);
}
