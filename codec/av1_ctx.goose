// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 block context, intra-edge tree, dequant/QM lookup, and tile scratch state.
namespace kometa_video;

const AV1_FILTER_PRED:             i32 = 13;
const AV1_COMP_INTER_NONE:         i32 = 0;
const AV1_COMP_INTER_WEIGHTED_AVG: i32 = 1;
const AV1_COMP_INTER_AVG:          i32 = 2;
const AV1_COMP_INTER_SEG:          i32 = 3;
const AV1_COMP_INTER_WEDGE:        i32 = 4;
const AV1_II_NONE:                 i32 = 0;
const AV1_II_BLEND:                i32 = 1;
const AV1_II_WEDGE:                i32 = 2;
const AV1_MM_TRANSLATION:          i32 = 0;
const AV1_MM_OBMC:                 i32 = 1;
const AV1_MM_WARP:                 i32 = 2;
const AV1_MV_JOINT_ZERO:           i32 = 0;
const AV1_MV_JOINT_H:              i32 = 1;
const AV1_MV_JOINT_V:              i32 = 2;
const AV1_MV_JOINT_HV:             i32 = 3;

const AV1_EDGE_I444_TR: i32 = 1;
const AV1_EDGE_I422_TR: i32 = 2;
const AV1_EDGE_I420_TR: i32 = 4;
const AV1_EDGE_I444_BL: i32 = 8;
const AV1_EDGE_I422_BL: i32 = 16;
const AV1_EDGE_I420_BL: i32 = 32;
const AV1_EDGE_ALL_TR:  i32 = 7;
const AV1_EDGE_ALL_BL:  i32 = 56;
const AV1_EDGE_ALL:     i32 = 63;

const AV1_CFL_ALLOWED_MASK:   u32 = 0x003fff80;
const AV1_WEDGE_ALLOWED_MASK: u32 = 0x0003bb80;
const AV1_II_ALLOWED_MASK:    u32 = 0x00033980;
const AV1_POOL_SLOTS:         i64 = 10;

struct Av1EdgeNode {
    o:     u8     = 0,
    h0:    u8     = 0,
    h1:    u8     = 0,
    v0:    u8     = 0,
    v1:    u8     = 0,
    h4:    u8     = 0,
    v4:    u8     = 0,
    s0:    u8     = 0,
    s1:    u8     = 0,
    s2:    u8     = 0,
    child: i16[4] = [-1; 4],
}

fn av1_fill_edge_node(node: Av1EdgeNode&, bl: i32, ef: i32) {
    node.o = ef as! u8;
    node.h0 = (ef | AV1_EDGE_ALL_BL) as! u8;
    node.v0 = (ef | AV1_EDGE_ALL_TR) as! u8;
    if bl == AV1_BL_8X8 {
        node.h1 = (ef & (AV1_EDGE_ALL_BL | AV1_EDGE_I420_TR)) as! u8;
        node.v1 = (ef & (AV1_EDGE_ALL_TR | AV1_EDGE_I420_BL | AV1_EDGE_I422_BL)) as! u8;
        node.s0 = ((ef & AV1_EDGE_ALL_TR) | AV1_EDGE_I422_BL) as! u8;
        node.s1 = (ef | AV1_EDGE_I444_TR) as! u8;
        node.s2 = (ef & (AV1_EDGE_I420_TR | AV1_EDGE_I420_BL | AV1_EDGE_I422_BL)) as! u8;
        return;
    }
    node.h1 = (ef & AV1_EDGE_ALL_BL) as! u8;
    node.v1 = (ef & AV1_EDGE_ALL_TR) as! u8;
    node.h4 = AV1_EDGE_ALL_BL as! u8;
    node.v4 = AV1_EDGE_ALL_TR as! u8;
    if bl == AV1_BL_16X16 {
        node.h4 |= (ef & AV1_EDGE_I420_TR) as! u8;
        node.v4 |= (ef & (AV1_EDGE_I420_BL | AV1_EDGE_I422_BL)) as! u8;
    }
}

recursive fn av1_build_edge_subtree(
    nodes: Av1EdgeNode[:],
    idx:   i64,
    next:  i64&,
    bl:    i32,
    tr:    bool,
    bl_f:  bool,
) {
    let ef = (if tr { AV1_EDGE_ALL_TR } else { 0 }) | (if bl_f { AV1_EDGE_ALL_BL } else { 0 });
    av1_fill_edge_node(nodes[idx], bl, ef);
    if bl >= AV1_BL_8X8 { return; }
    for n in 4 {
        let c = next;
        next += 1;
        nodes[idx].child[n] = c as! i16;
        let c_tr = !(n == 3 || (n == 1 && !tr));
        let c_bl = n == 0 || (n == 2 && bl_f);
        av1_build_edge_subtree(nodes, c, next, bl + 1, c_tr, c_bl);
    }
}

fn av1_init_intra_edge_tree(sb128: Av1EdgeNode[:], sb64: Av1EdgeNode[:]) {
    var next128: i64 = 1;
    av1_build_edge_subtree(sb128, 0, next128, AV1_BL_128X128, true, false);
    var next64: i64 = 1;
    av1_build_edge_subtree(sb64, 0, next64, AV1_BL_64X64, true, false);
}

struct Av1BlockCtx {
    mode:      u8[32] = [0; 32],
    lcoef:     u8[32] = [0x40; 32],
    ccoef:     u8[64] = [0x40; 64],
    seg_pred:  u8[32] = [0; 32],
    skip:      u8[32] = [0; 32],
    skip_mode: u8[32] = [0; 32],
    intra:     u8[32] = [0; 32],
    comp_type: u8[32] = [0; 32],
    ref_i:     i8[64] = [-1; 64],
    filter:    u8[64] = [3; 64],
    tx_intra:  i8[32] = [-1; 32],
    tx:        i8[32] = [4; 32],
    tx_lpf_y:  u8[32] = [2; 32],
    tx_lpf_uv: u8[32] = [1; 32],
    partition: u8[16] = [0; 16],
    uvmode:    u8[32] = [0; 32],
    pal_sz:    u8[32] = [0; 32],
}

checkfree inline fn av1_fill_u8(buf: u8[:], off: i64, cnt: i64, val: u8) {
    if cnt <= 0 { return; }
    guard off >= 0 && off <= buf.len else { return; }
    let sub = buf[off..];
    guard cnt <= sub.len else { return; }
    for i in cnt { sub[i] = val; }
}

checkfree inline fn av1_fill_u16(buf: u16[:], off: i64, cnt: i64, val: u16) {
    if cnt <= 0 { return; }
    guard off >= 0 && off <= buf.len else { return; }
    let sub = buf[off..];
    guard cnt <= sub.len else { return; }
    for i in cnt { sub[i] = val; }
}

checkfree inline fn av1_fill_i8(buf: i8[:], off: i64, cnt: i64, val: i8) {
    if cnt <= 0 { return; }
    guard off >= 0 && off <= buf.len else { return; }
    let sub = buf[off..];
    guard cnt <= sub.len else { return; }
    for i in cnt { sub[i] = val; }
}

fn av1_reset_block_ctx(ctx: Av1BlockCtx&, keyframe: bool) {
    let intra_v: u8 = if keyframe { 1 } else { 0 };
    let mode_v:  u8 = if keyframe { AV1_DC_PRED as! u8 } else { AV1_NEARESTMV as! u8 };
    av1_fill_u8(ctx.intra[..], 0, 32, intra_v);
    av1_fill_u8(ctx.uvmode[..], 0, 32, 0);
    av1_fill_u8(ctx.mode[..], 0, 32, mode_v);
    av1_fill_u8(ctx.tx_lpf_y[..], 0, 32, 2);
    av1_fill_u8(ctx.tx_lpf_uv[..], 0, 32, 1);
    av1_fill_u8(ctx.partition[..], 0, 16, 0);
    av1_fill_u8(ctx.skip[..], 0, 32, 0);
    av1_fill_u8(ctx.skip_mode[..], 0, 32, 0);
    av1_fill_i8(ctx.tx_intra[..], 0, 32, -1);
    av1_fill_i8(ctx.tx[..], 0, 32, 4);
    if !keyframe {
        av1_fill_i8(ctx.ref_i[..], 0, 64, -1);
        av1_fill_u8(ctx.comp_type[..], 0, 32, 0);
    }
    av1_fill_u8(ctx.lcoef[..], 0, 32, 0x40);
    av1_fill_u8(ctx.ccoef[..], 0, 64, 0x40);
    av1_fill_u8(ctx.filter[..], 0, 64, 3);
    av1_fill_u8(ctx.seg_pred[..], 0, 32, 0);
    av1_fill_u8(ctx.pal_sz[..], 0, 32, 0);
}

checkfree inline fn av1_ctx_intra(a: const Av1BlockCtx&, l: const Av1BlockCtx&, by4: i32, bx4: i32, has_t: bool, has_l: bool) -> i64 {
    if has_l && has_t {
        let c: i64 = (l.intra[by4] as! i64) + a.intra[bx4];
        return c + (if c == 2 { 1 } else { 0 });
    }
    if has_l { return (l.intra[by4] as! i64) * 2; }
    if has_t { return (a.intra[bx4] as! i64) * 2; }
    return 0;
}

checkfree inline fn av1_ctx_tx(a: const Av1BlockCtx&, l: const Av1BlockCtx&, lw: i32, lh: i32, by4: i32, bx4: i32) -> i64 {
    return (if l.tx_intra[by4] >= (lh as! i8) { 1 } else { 0 }) +
           (if a.tx_intra[bx4] >= (lw as! i8) { 1 } else { 0 });
}

checkfree inline fn av1_ctx_partition(a: const Av1BlockCtx&, l: const Av1BlockCtx&, bl: i32, by8: i32, bx8: i32) -> i64 {
    let sh: u32 = (4 - bl) as! u32;
    return ((a.partition[bx8] >> sh) & 1) + (((l.partition[by8] >> sh) & 1) << 1);
}

checkfree inline fn av1_gather_left_part_prob(pc: const u16[:], off: i64, bl: i32) -> u32 {
    guard off >= 0 && off <= pc.len else { return 0; }
    let p = pc[off..];
    guard p.len >= 10 else { return 0; }
    var out: i32 = (p[AV1_PARTITION_H - 1] as! i32) - p[AV1_PARTITION_H];
    out += (p[AV1_PARTITION_SPLIT - 1] as! i32) - p[AV1_PARTITION_T_LEFT_SPLIT];
    if bl != AV1_BL_128X128 {
        out += (p[AV1_PARTITION_H4 - 1] as! i32) - p[AV1_PARTITION_H4];
    }
    return out as! u32;
}

checkfree inline fn av1_gather_top_part_prob(pc: const u16[:], off: i64, bl: i32) -> u32 {
    guard off >= 0 && off <= pc.len else { return 0; }
    let p = pc[off..];
    guard p.len >= 10 else { return 0; }
    var out: i32 = (p[AV1_PARTITION_V - 1] as! i32) - p[AV1_PARTITION_T_TOP_SPLIT];
    out += p[AV1_PARTITION_T_LEFT_SPLIT - 1];
    if bl != AV1_BL_128X128 {
        out += (p[AV1_PARTITION_V4 - 1] as! i32) - p[AV1_PARTITION_T_RIGHT_SPLIT];
    }
    return out as! u32;
}

checkfree inline fn av1_uv_inter_txtp(max_tx: i32, min_tx: i32, ytxtp: i32) -> i32 {
    if max_tx == AV1_TX_32X32 {
        return if ytxtp == AV1_IDTX { AV1_IDTX } else { AV1_DCT_DCT };
    }
    if min_tx == AV1_TX_16X16 {
        let mask: i32 = (1 << 15) | (1 << 14) | (1 << 13) | (1 << 12);
        if ((1 << (ytxtp as! u32)) & mask) != 0 { return AV1_DCT_DCT; }
    }
    return ytxtp;
}

checkfree inline fn av1_ctx_filter(a: const Av1BlockCtx&, l: const Av1BlockCtx&, comp: i32, dir: i32, r0: i32, by4: i32, bx4: i32) -> i64 {
    let ref_i = r0 as! i8;
    let af:  i32 = if a.ref_i[bx4] == ref_i || a.ref_i[32 + bx4] == ref_i { a.filter[dir * 32 + bx4] } else { 3 };
    let lf:  i32 = if l.ref_i[by4] == ref_i || l.ref_i[32 + by4] == ref_i { l.filter[dir * 32 + by4] } else { 3 };
    let res: i32 = if af == lf || lf == 3 { af } else if af == 3 { lf } else { 3 };
    return comp * 4 + res;
}

checkfree inline fn av1_comp_single_ctx(intra: u8, bwd: i64) -> i64 {
    if intra != 0 { return 3; }
    return 2 + bwd;
}

checkfree inline fn av1_ctx_comp_both(a: const Av1BlockCtx&, l: const Av1BlockCtx&, by4: i32, bx4: i32) -> i64 {
    let ac = a.comp_type[bx4] != 0;
    let lc = l.comp_type[by4] != 0;
    let ab = if a.ref_i[bx4] >= 4 { 1 } else { 0 };
    let lb = if l.ref_i[by4] >= 4 { 1 } else { 0 };
    if ac && lc { return 4; }
    if ac { return av1_comp_single_ctx(l.intra[by4], lb); }
    if lc { return av1_comp_single_ctx(a.intra[bx4], ab); }
    return if ab != lb { 1 } else { 0 };
}

checkfree inline fn av1_ctx_comp(a: const Av1BlockCtx&, l: const Av1BlockCtx&, by4: i32, bx4: i32, has_t: bool, has_l: bool) -> i64 {
    if has_t && has_l { return av1_ctx_comp_both(a, l, by4, bx4); }
    if has_t { return if a.comp_type[bx4] != 0 { 3 } else if a.ref_i[bx4] >= 4 { 1 } else { 0 }; }
    if has_l { return if l.comp_type[by4] != 0 { 3 } else if l.ref_i[by4] >= 4 { 1 } else { 0 }; }
    return 1;
}

checkfree inline fn av1_has_uni_comp(e: const Av1BlockCtx&, off: i32) -> i64 {
    return if (e.ref_i[off] < 4) == (e.ref_i[32 + off] < 4) { 1 } else { 0 };
}

checkfree inline fn av1_ctx_comp_dir_one(e: const Av1BlockCtx&, off: i32) -> i64 {
    if e.intra[off] != 0 || e.comp_type[off] == 0 { return 2; }
    return 4 * av1_has_uni_comp(e, off);
}

checkfree inline fn av1_ctx_comp_dir_one_intra(a: const Av1BlockCtx&, l: const Av1BlockCtx&, by4: i32, bx4: i32, ai: bool) -> i64 {
    let comp = if ai { l.comp_type[by4] } else { a.comp_type[bx4] };
    if comp == 0 { return 2; }
    let u = if ai { av1_has_uni_comp(l, by4) } else { av1_has_uni_comp(a, bx4) };
    return 1 + 2 * u;
}

checkfree inline fn av1_ctx_comp_dir_both_comp(a: const Av1BlockCtx&, l: const Av1BlockCtx&, by4: i32, bx4: i32) -> i64 {
    let au = av1_has_uni_comp(a, bx4);
    let lu = av1_has_uni_comp(l, by4);
    if au == 0 && lu == 0 { return 0; }
    if au == 0 || lu == 0 { return 2; }
    return 3 + (if (a.ref_i[bx4] == 4) == (l.ref_i[by4] == 4) { 1 } else { 0 });
}

checkfree inline fn av1_ctx_comp_dir_dual(a: const Av1BlockCtx&, l: const Av1BlockCtx&, by4: i32, bx4: i32, ac: bool, lc: bool) -> i64 {
    if ac && lc { return av1_ctx_comp_dir_both_comp(a, l, by4, bx4); }
    let same = (a.ref_i[bx4] >= 4) == (l.ref_i[by4] >= 4);
    let sbit = if same { 1 } else { 0 };
    if !ac && !lc { return 1 + 2 * sbit; }
    let u = if ac { av1_has_uni_comp(a, bx4) } else { av1_has_uni_comp(l, by4) };
    return if u == 0 { 1 } else { 3 + sbit };
}

checkfree inline fn av1_ctx_comp_dir_both(a: const Av1BlockCtx&, l: const Av1BlockCtx&, by4: i32, bx4: i32) -> i64 {
    let ai = a.intra[bx4] != 0;
    let li = l.intra[by4] != 0;
    if ai && li { return 2; }
    if ai || li { return av1_ctx_comp_dir_one_intra(a, l, by4, bx4, ai); }
    return av1_ctx_comp_dir_dual(a, l, by4, bx4, a.comp_type[bx4] != 0, l.comp_type[by4] != 0);
}

checkfree inline fn av1_ctx_comp_dir(a: const Av1BlockCtx&, l: const Av1BlockCtx&, by4: i32, bx4: i32, has_t: bool, has_l: bool) -> i64 {
    if has_t && has_l { return av1_ctx_comp_dir_both(a, l, by4, bx4); }
    if has_l { return av1_ctx_comp_dir_one(l, by4); }
    if has_t { return av1_ctx_comp_dir_one(a, bx4); }
    return 2;
}

checkfree inline fn av1_ctx_jnt_comp(
    oh_bits: i32,
    poc:     i32,
    r0poc:   i32,
    r1poc:   i32,
    a:       const Av1BlockCtx&,
    l:       const Av1BlockCtx&,
    by4:     i32,
    bx4:     i32,
) -> i64 {
    let d0 = av1_iabs(av1_get_poc_diff(oh_bits, r0poc, poc));
    let d1 = av1_iabs(av1_get_poc_diff(oh_bits, poc, r1poc));
    let off = if d0 == d1 { 3 } else { 0 };
    let ac = if a.comp_type[bx4] >= (AV1_COMP_INTER_AVG as! u8) || a.ref_i[bx4] == 6 { 1 } else { 0 };
    let lc = if l.comp_type[by4] >= (AV1_COMP_INTER_AVG as! u8) || l.ref_i[by4] == 6 { 1 } else { 0 };
    return off + ac + lc;
}

checkfree inline fn av1_ctx_mask_comp(a: const Av1BlockCtx&, l: const Av1BlockCtx&, by4: i32, bx4: i32) -> i64 {
    let ac: i32 = if a.comp_type[bx4] >= (AV1_COMP_INTER_SEG as! u8) { 1 } else if a.ref_i[bx4] == 6 { 3 } else { 0 };
    let lc: i32 = if l.comp_type[by4] >= (AV1_COMP_INTER_SEG as! u8) { 1 } else if l.ref_i[by4] == 6 { 3 } else { 0 };
    return av1_imin(ac + lc, 5);
}

checkfree inline fn av1_count_ref_in(r: i8, lo0: i8, hi0: i8, lo1: i8, hi1: i8, c0: i32&, c1: i32&) {
    if r >= lo0 && r <= hi0 { c0 += 1; }
    else if r >= lo1 && r <= hi1 { c1 += 1; }
}

checkfree inline fn av1_ctx_ref_range(
    a:     const Av1BlockCtx&,
    l:     const Av1BlockCtx&,
    by4:   i32,
    bx4:   i32,
    has_t: bool,
    has_l: bool,
    lo0:   i8,
    hi0:   i8,
    lo1:   i8,
    hi1:   i8,
) -> i64 {
    var c0: i32 = 0;
    var c1: i32 = 0;
    if has_t && a.intra[bx4] == 0 {
        av1_count_ref_in(a.ref_i[bx4], lo0, hi0, lo1, hi1, c0, c1);
        if a.comp_type[bx4] != 0 { av1_count_ref_in(a.ref_i[32 + bx4], lo0, hi0, lo1, hi1, c0, c1); }
    }
    if has_l && l.intra[by4] == 0 {
        av1_count_ref_in(l.ref_i[by4], lo0, hi0, lo1, hi1, c0, c1);
        if l.comp_type[by4] != 0 { av1_count_ref_in(l.ref_i[32 + by4], lo0, hi0, lo1, hi1, c0, c1); }
    }
    if c0 == c1 { return 1; }
    return if c0 < c1 { 0 } else { 2 };
}

checkfree inline fn av1_ctx_drl(mvstack: const Av1RefMvCand[:], idx: i64) -> i64 {
    return (if mvstack[idx].weight < 640 { 1 } else { 0 }) +
           (if mvstack[idx + 1].weight < 640 { 1 } else { 0 });
}

checkfree inline fn av1_neg_deinterleave(diff: i32, ref_v: i32, max_v: i32) -> i32 {
    if ref_v == 0 { return diff; }
    if ref_v >= max_v - 1 { return max_v - diff - 1; }
    if 2 * ref_v < max_v {
        if diff <= 2 * ref_v {
            return if (diff & 1) != 0 { ref_v + ((diff + 1) >> 1) } else { ref_v - (diff >> 1) };
        }
        return diff;
    }
    if diff <= 2 * (max_v - ref_v - 1) {
        return if (diff & 1) != 0 { ref_v + ((diff + 1) >> 1) } else { ref_v - (diff >> 1) };
    }
    return max_v - (diff + 1);
}

inline fn av1_get_prev_segid(by4: i32, bx4: i32, w4: i32, h4: i32, segmap: const u8[:], stride: i64) -> i32 {
    var seg_id:  i32 = 8;
    var row_off: i64 = by4 * stride + bx4;
    for _ in h4 {
        for x in w4 { seg_id = av1_imin(seg_id, segmap[row_off + x]); }
        if seg_id == 0 { break; }
        row_off += stride;
    }
    return seg_id;
}

fn av1_get_cur_segid(by4: i32, bx4: i32, has_t: bool, has_l: bool, segmap: const u8[:], stride: i64, seg_ctx: i64&) -> i32 {
    if has_t && has_l {
        let p0 = segmap[(by4 - 1) * stride + bx4] as! i32;
        let p1 = segmap[by4 * stride + bx4 - 1] as! i32;
        let p2 = segmap[(by4 - 1) * stride + bx4 - 1] as! i32;
        if p0 == p1 && p0 == p2 { seg_ctx = 2; return p0; }
        if p0 == p1 || p0 == p2 { seg_ctx = 1; return p0; }
        if p1 == p2 { seg_ctx = 1; return p1; }
        seg_ctx = 0;
        return p1;
    }
    seg_ctx = 0;
    if has_t { return segmap[(by4 - 1) * stride + bx4]; }
    if has_l { return segmap[by4 * stride + bx4 - 1]; }
    return 0;
}

checkfree inline fn av1_any_non_skip(buf: const u8[:], off: i64, cnt: i64) -> i64 {
    guard off >= 0 && cnt >= 0 && off <= buf.len else { return 0; }
    let sub = buf[off..];
    guard cnt <= sub.len else { return 0; }
    for i in cnt { if sub[i] != 0x40 { return 1; } }
    return 0;
}

inline fn av1_ctx_skip_chroma(
    a:      const u8[:],
    a_off:  i64,
    l:      const u8[:],
    l_off:  i64,
    tw4:    i64,
    th4:    i64,
    lw:     i32,
    lh:     i32,
    blw:    i32,
    blh:    i32,
    ss_hor: i32,
    ss_ver: i32,
) -> i64 {
    let sx = if blw != 0 && ss_hor != 0 { 1 } else { 0 };
    let sy = if blh != 0 && ss_ver != 0 { 1 } else { 0 };
    let not_one = (blw - sx > lw) || (blh - sy > lh);
    return 7 + (if not_one { 3 } else { 0 }) + av1_any_non_skip(a, a_off, tw4) + av1_any_non_skip(l, l_off, th4);
}

checkfree inline fn av1_ctx_skip_luma(a: const u8[:], a_off: i64, l: const u8[:], l_off: i64, tw4: i64, th4: i64) -> i64 {
    guard a_off >= 0 && l_off >= 0 && tw4 > 0 && th4 > 0 && a_off <= a.len && l_off <= l.len else { return 0; }
    let sa = a[a_off..];
    let sl = l[l_off..];
    guard tw4 <= sa.len && th4 <= sl.len else { return 0; }
    var la: i32 = 0;
    var ll: i32 = 0;
    for i in tw4 { la |= sa[i]; }
    for j in th4 { ll |= sl[j]; }
    let idx: i64 = av1_imin(la & 0x3f, 4) * 5 + av1_imin(ll & 0x3f, 4);
    guard idx >= 0 && idx < 25 else { return 0; }
    return AV1_SKIP_CTX[idx];
}

checkfree inline fn av1_ctx_skip(
    tx:     i32,
    bs:     i32,
    a:      const u8[:],
    a_off:  i64,
    l:      const u8[:],
    l_off:  i64,
    chroma: bool,
    ss_hor: i32,
    ss_ver: i32,
) -> i64 {
    guard tx >= 0 && tx < 19 && bs >= 0 && bs < 22 else { return 0; }
    let lw:  i32 = (AV1_TXFM_DIMS[tx * 8 + 2] as! i32) & 7;
    let lh:  i32 = (AV1_TXFM_DIMS[tx * 8 + 3] as! i32) & 7;
    let tw4: i64 = 1 << (if lw <= 4 { lw } else { 4 });
    let th4: i64 = 1 << (if lh <= 4 { lh } else { 4 });
    let blw: i32 = AV1_BLOCK_DIMS[bs * 4 + 2];
    let blh: i32 = AV1_BLOCK_DIMS[bs * 4 + 3];
    if chroma { return av1_ctx_skip_chroma(a, a_off, l, l_off, tw4, th4, lw, lh, blw, blh, ss_hor, ss_ver); }
    if blw == lw && blh == lh { return 0; }
    return av1_ctx_skip_luma(a, a_off, l, l_off, tw4, th4);
}

inline fn av1_ctx_dc_sign(tx: i32, a: const u8[:], a_off: i64, l: const u8[:], l_off: i64) -> i64 {
    let tw4: i64 = 1 << AV1_TXFM_DIMS[tx * 8 + 2];
    let th4: i64 = 1 << AV1_TXFM_DIMS[tx * 8 + 3];
    var s: i32 = 0;
    for i in tw4 { s += ((a[a_off + i] >> 6) as! i32) - 1; }
    for j in th4 { s += ((l[l_off + j] >> 6) as! i32) - 1; }
    return (if s != 0 { 1 } else { 0 }) + (if s > 0 { 1 } else { 0 });
}

inline fn av1_ctx_lo(levels: const u8[:], off: i64, tx_class: i32, hi_mag: i32&, lo_off: i64, x: i64, y: i64, stride: i64) -> i64 {
    var mag:    i32 = (levels[off + 1] as! i32) + levels[off + stride];
    var offset: i64 = 0;
    if tx_class == AV1_TX_CLASS_2D {
        mag += levels[off + stride + 1];
        hi_mag = mag;
        mag += (levels[off + 2] as! i32) + levels[off + 2 * stride];
        let cx = if x < 4 { x } else { 4 };
        let cy = if y < 4 { y } else { 4 };
        offset = AV1_LO_CTX_OFFSETS[lo_off + cy * 5 + cx];
    } else {
        mag += levels[off + 2];
        hi_mag = mag;
        mag += (levels[off + 3] as! i32) + levels[off + 4];
        offset = if y > 1 { 10 } else { y * 5 };
    }
    return offset + (if mag > 512 { 4 } else { (mag + 64) >> 7 });
}

fn av1_init_quant_tables_bd(hdr: const Av1FrameHeader&, qidx: i32, bd: i32, dq: u16[:]) {
    let tbl:   const u16[:] = if bd == 10 { AV1_DQ_TBL_10[..] } else { AV1_DQ_TBL_8[..] };
    let n_seg: i64          = if hdr.seg.enabled { 8 } else { 1 };
    for i in n_seg {
        let yac = if hdr.seg.enabled { av1_iclip(qidx + hdr.seg.seg_data.d[i].delta_q, 0, 255) } else { qidx };
        let ydc = av1_iclip(yac + hdr.quant.ydc_delta, 0, 255);
        let udc = av1_iclip(yac + hdr.quant.udc_delta, 0, 255);
        let uac = av1_iclip(yac + hdr.quant.uac_delta, 0, 255);
        let vdc = av1_iclip(yac + hdr.quant.vdc_delta, 0, 255);
        let vac = av1_iclip(yac + hdr.quant.vac_delta, 0, 255);
        dq[i * 6 + 0] = tbl[ydc * 2];
        dq[i * 6 + 1] = tbl[yac * 2 + 1];
        dq[i * 6 + 2] = tbl[udc * 2];
        dq[i * 6 + 3] = tbl[uac * 2 + 1];
        dq[i * 6 + 4] = tbl[vdc * 2];
        dq[i * 6 + 5] = tbl[vac * 2 + 1];
    }
}

struct Av1Block {
    bl:           i32    = 0,
    bs:           i32    = 0,
    bp:           i32    = 0,
    intra:        bool   = true,
    seg_id:       i32    = 0,
    skip_mode:    bool   = false,
    skip:         bool   = false,
    uvtx:         i32    = 0,
    y_mode:       i32    = 0,
    uv_mode:      i32    = 0,
    tx:           i32    = 0,
    pal_sz:       i32[2] = [0; 2],
    y_angle:      i32    = 0,
    uv_angle:     i32    = 0,
    cfl_alpha:    i32[2] = [0; 2],
    mv0:          Av1Mv  = Av1Mv {},
    mv1:          Av1Mv  = Av1Mv {},
    wedge_idx:    i32    = 0,
    mask_sign:    i32    = 0,
    ii_mode:      i32    = 0,
    comp_type:    i32    = 0,
    inter_mode:   i32    = 0,
    motion_mode:  i32    = 0,
    drl_idx:      i32    = 0,
    ref_i:        i32[2] = [-1, -1],
    max_ytx:      i32    = 0,
    filter2d:     i32    = 0,
    ii_type:      i32    = 0,
    tx_split0:    u16    = 0,
    tx_split1:    u16    = 0,
    has_seg_pred: i32    = 0,
}

struct Av1TileState {
    msac:         Av1MsacDecoder = Av1MsacDecoder {},
    cdf:          Av1CdfContext  = Av1CdfContext {},
    data_start:   i64            = 0,
    data_end:     i64            = 0,
    row:          i32            = 0,
    col:          i32            = 0,
    col_start:    i32            = 0,
    col_end:      i32            = 0,
    row_start:    i32            = 0,
    row_end:      i32            = 0,
    last_qidx:    i32            = 0,
    last_dlf_u32: u32            = 0,
    last_dlf:     i32[4]         = [0; 4],
    dq_sb:        u16[48]        = [0; 48],
    use_frame_dq: bool           = true,
    lflvl_sb:     u8[512]        = [0; 512],
    use_frame_lf: bool           = true,
    lr_ref:       Av1LrUnit[3]   = [Av1LrUnit {}, Av1LrUnit {}, Av1LrUnit {}],
}

root struct Av1TileWork {
    inited:          bool                = false,
    mt_ctx_id:       i64                 = -1,
    mt_zc:           bool                = false,
    zc_x0:           i32                 = 0,
    zc_y0:           i32                 = 0,
    zc_x1:           i32                 = 0,
    zc_y1:           i32                 = 0,
    zc_sb_y0:        i32                 = 0,
    zc_tmp:          u8[>..]             = [],
    zc_tmp16:        u16[>..]            = [],
    zc_top_y:        u8[>..]             = [],
    zc_top_u:        u8[>..]             = [],
    zc_top_v:        u8[>..]             = [],
    zc_top_y16:      u16[>..]            = [],
    zc_top_u16:      u16[>..]            = [],
    zc_top_v16:      u16[>..]            = [],
    tree128:         Av1EdgeNode[>..]    = [],
    tree64:          Av1EdgeNode[>..]    = [],
    last_col_lut:    Av1LastColLut       = av1_last_col_lut_new(),
    cf:              i32[1024]           = [0; 1024],
    tmp_tx:          i32[4096]           = [0; 4096],
    comp0:           i16[>..]            = [],
    comp1:           i16[>..]            = [],
    mc_mid:          i16[>..]            = [],
    seg_mask:        u8[>..]             = [],
    wmask:           u8[1024]            = [0; 1024],
    ii_mask:         u8[1024]            = [0; 1024],
    lap:             u8[4096]            = [0; 4096],
    lap16:           u16[4096]           = [0; 4096],
    emu:             u8[>..]             = [],
    emu16:           u16[>..]            = [],
    levels:          u8[1280]            = [0; 1280],
    txa_buf:         u8[4096]            = [0; 4096],
    edge_buf:        u8[512]             = [0; 512],
    edge_buf16:      u16[512]            = [0; 512],
    ii_tmp:          u8[1024]            = [0; 1024],
    ii_tmp16:        u16[1024]           = [0; 1024],
    ac:              i16[1024]           = [0; 1024],
    pal:             u8[24]              = [0; 24],
    pal16:           u16[24]             = [0; 24],
    pal_idx_y:       u8[2048]            = [0; 2048],
    pal_idx_uv:      u8[2048]            = [0; 2048],
    pal_tmp:         u8[4096]            = [0; 4096],
    pal_tmp16:       u16[4096]           = [0; 4096],
    txtp_map:        u8[1024]            = [0; 1024],
    al_pal:          u8[1536]            = [0; 1536], // [2=al][32=pos][3=pl][8]
    al_pal16:        u16[1536]           = [0; 1536], // [2=al][32=pos][3=pl][8]
    pal_sz_uv:       u8[64]              = [0; 64],
    warpmv:          Av1WarpedParams     = Av1WarpedParams {},
    tl_4x4_filter:   i32                 = 0,
    cur_sb_cdef_off: i64                 = 0,
    bx:              i32                 = 0,
    by:              i32                 = 0,
    w4:              i32                 = 0,
    h4:              i32                 = 0,
    bw:              i32                 = 0,
    bh:              i32                 = 0,
    sb_shift:        u32                 = 4,
    sb_step:         i32                 = 16,
    sb128w:          i32                 = 0,
    sb128h:          i32                 = 0,
    sbh:             i32                 = 0,
    sr_sb128w:       i32                 = 0,
    b4_stride:       i64                 = 0,
    bd:              i32                 = 8,
    ss_hor:          i32                 = 1,
    ss_ver:          i32                 = 1,
    has_chroma:      bool                = true,
    restore_planes:  i32                 = 0,
    lf_sharpness:    i32                 = -1,
    lf_lut:          Av1FilterLUT        = Av1FilterLUT {},
    lflvl_frame:     u8[512]             = [0; 512],
    dq_frame:        u16[48]             = [0; 48],
    jnt_weights:     i32[64]             = [0; 64],
    gmv_warp_allow:  bool[7]             = [false; 7],
    ref_scale_x:     i32[7]              = [0; 7],
    ref_step_x:      i32[7]              = [0; 7],
    ref_scale_y:     i32[7]              = [0; 7],
    ref_step_y:      i32[7]              = [0; 7],
    ref_poc:         i32[7]              = [0; 7],
    ref_slot:        i32[7]              = [-1; 7],
    cur_slot:        i64                 = 0,
    sr_slot:         i64                 = 0,
    y_stride:        i64                 = 0,
    uv_stride:       i64                 = 0,
    slot_cap_y:      i64                 = 0,
    slot_cap_uv:     i64                 = 0,
    pool_y:          u8[>..]             = [],
    pool_u:          u8[>..]             = [],
    pool_v:          u8[>..]             = [],
    pool_y16:        u16[>..]            = [],
    pool_u16:        u16[>..]            = [],
    pool_v16:        u16[>..]            = [],
    post_lf_y:       u8[>..]             = [],
    post_lf_u:       u8[>..]             = [],
    post_lf_v:       u8[>..]             = [],
    post_lf_y16:     u16[>..]            = [],
    post_lf_u16:     u16[>..]            = [],
    post_lf_v16:     u16[>..]            = [],
    pre_lr_y:        u8[>..]             = [],
    pre_lr_u:        u8[>..]             = [],
    pre_lr_v:        u8[>..]             = [],
    pre_lr_y16:      u16[>..]            = [],
    pre_lr_u16:      u16[>..]            = [],
    pre_lr_v16:      u16[>..]            = [],
    ts:              Av1TileState[>..]   = [],
    a_ctx:           Av1BlockCtx[>..]    = [],
    l_ctx:           Av1BlockCtx         = Av1BlockCtx {},
    rt:              Av1RefMvTile        = Av1RefMvTile {},
    lf_masks:        Av1Filter[>..]      = [],
    lr_masks:        Av1Restoration[>..] = [],
    lf_level:        u8[>..]             = [],
    tx_lpf_re_y:     u8[>..]             = [],
    tx_lpf_re_uv:    u8[>..]             = [],
    cur_seg:         u8[>..]             = [],
    prev_seg:        u8[>..]             = [],
    seg_slots:       u8[>..]             = [],
    seg_cap:         i64                 = 0,
    in_cdf:          Av1CdfContext       = Av1CdfContext {},
    out_cdf:         Av1CdfContext       = Av1CdfContext {},
    slot_cdf:        Av1CdfContext[>..]  = [],
    cdef_cidx:       u8[>..]             = [],
    cdef_nsm:        u16[>..]            = [],
}

fn av1_work_init(w: Av1TileWork&) {
    if w.inited { return; }
    w.tree128.resize(341, Av1EdgeNode {});
    w.tree64.resize(85, Av1EdgeNode {});
    av1_init_intra_edge_tree(w.tree128[..], w.tree64[..]);
    av1_last_col_lut_init(w.last_col_lut);
    w.comp0.resize(16384, 0);
    w.comp1.resize(16384, 0);
    w.mc_mid.resize(136 * 128, 0);
    w.seg_mask.resize(16384, 0);
    w.emu.resize(320 * 272, 0);
    w.emu16.resize(320 * 272, 0);
    w.slot_cdf.resize(AV1_POOL_SLOTS, Av1CdfContext {});
    w.inited = true;
}

checkfree fn av1_read_golomb(msac: Av1MsacDecoder&, src: const u8[:]) -> i32 {
    var len: i32 = 0;
    var val: i64 = 1;
    while av1_msac_decode_bool_equi(msac, src) == 0 && len < 32 { len += 1; }
    while len > 0 {
        val = (val << 1) + av1_msac_decode_bool_equi(msac, src);
        len -= 1;
    }
    return (val - 1) as! i32;
}
