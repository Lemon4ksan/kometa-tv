// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 tile entropy decoding, superblock partition recursion, and block loop.
namespace kometa_video;

fn av1_read_mv_comp_bits(ts: Av1TileState&, src: const u8[:], comp: i64, cl: i32) -> i32 {
    var up: i32 = 1 << (cl as! u32);
    for n in 0..cl {
        let b = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.mv_comp[comp].classN[n * 2..]);
        up |= b << (n as! u32);
    }
    return up;
}

fn av1_read_mv_component(ts: Av1TileState&, src: const u8[:], comp: i64, use_fp: bool, use_hp: bool) -> i32 {
    let sign = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.mv_comp[comp].sign[..]);
    let cl = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.mv_comp[comp].classes[..], 10);
    var up: i32 = 0;
    var fp: i32 = 3;
    var hp: i32 = 1;
    if cl == 0 {
        up = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.mv_comp[comp].class0[..]);
        if use_fp {
            fp = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.mv_comp[comp].class0_fp[up * 4..], 3);
            if use_hp { hp = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.mv_comp[comp].class0_hp[..]); }
        }
    } else {
        up = av1_read_mv_comp_bits(ts, src, comp, cl);
        if use_fp {
            fp = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.mv_comp[comp].classN_fp[..], 3);
            if use_hp { hp = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.mv_comp[comp].classN_hp[..]); }
        }
    }
    let diff = ((up << 3) | (fp << 1) | hp) + 1;
    return if sign != 0 { -diff } else { diff };
}

fn av1_read_mv_residual(ts: Av1TileState&, src: const u8[:], mv: Av1Mv&, use_fp: bool, use_hp: bool) {
    let j = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.mv_joint[..], 3);
    var dy: i32 = 0;
    var dx: i32 = 0;
    if (j & AV1_MV_JOINT_V) != 0 { dy = av1_read_mv_component(ts, src, 0, use_fp, use_hp); }
    if (j & AV1_MV_JOINT_H) != 0 { dx = av1_read_mv_component(ts, src, 1, use_fp, use_hp); }
    // Invariant(av1_read_mv_residual): clamp accumulated MV components into i16 range -32768..32767 after adding residual deltas.
    // Cost: removing wraps motion vectors across signs and corrupts inter prediction.
    mv.y = av1_iclip(mv.y + dy, -32768, 32767) as! i16;
    mv.x = av1_iclip(mv.x + dx, -32768, 32767) as! i16;
}

inline fn av1_findoddzero(buf: const u8[:], off: i64, cnt: i32) -> bool {
    // Defense(OddZeroBounds): reject empty counts or offsets whose last even index exceeds buf.len before scanning.
    // Cost: removing reads past the end of the source slice on truncated inputs.
    guard cnt > 0 && off >= 0 && off + ((cnt as! i64) - 1) * 2 < buf.len else { return false; }
    for n in 0..cnt {
        if buf[off + n * 2] == 0 { return true; }
    }
    return false;
}

fn av1_splat_intraref(w: const Av1TileWork&, rf: Av1RefMvFrame&, bs: i32, bw4: i32, bh4: i32) {
    let rmv = Av1RefMvBlock { mv0: av1_mv_invalid(), mv1: Av1Mv {}, ref0: 0, ref1: -1, bs: bs as! u8, mf: 0 };
    av1_refmvs_splat_mv(rf, w.rt, rmv, w.bx, w.by, bw4, bh4);
}

fn av1_splat_intrabc_mv(w: const Av1TileWork&, rf: Av1RefMvFrame&, bs: i32, b: const Av1Block&, bw4: i32, bh4: i32) {
    let rmv = Av1RefMvBlock { mv0: b.mv0, mv1: Av1Mv {}, ref0: 0, ref1: -1, bs: bs as! u8, mf: 0 };
    av1_refmvs_splat_mv(rf, w.rt, rmv, w.bx, w.by, bw4, bh4);
}

fn av1_splat_oneref_mv(w: const Av1TileWork&, rf: Av1RefMvFrame&, bs: i32, b: const Av1Block&, bw4: i32, bh4: i32) {
    let mf = (if b.inter_mode == AV1_GLOBALMV && av1_imin(bw4, bh4) >= 2 { 1 } else { 0 }) |
             (if b.inter_mode == AV1_NEWMV { 2 } else { 0 });
    let rmv = Av1RefMvBlock {
        mv0:  b.mv0, mv1: Av1Mv {},
        ref0: (b.ref_i[0] + 1) as! i8, ref1: if b.ii_type != AV1_II_NONE { 0 } else { -1 },
        bs:   bs as! u8, mf: mf as! u8,
    };
    av1_refmvs_splat_mv(rf, w.rt, rmv, w.bx, w.by, bw4, bh4);
}

fn av1_splat_tworef_mv(w: const Av1TileWork&, rf: Av1RefMvFrame&, bs: i32, b: const Av1Block&, bw4: i32, bh4: i32) {
    let mf = (if b.inter_mode == AV1_GLOBALMV_GLOBALMV { 1 } else { 0 }) |
             (if ((1 << (b.inter_mode as! u32)) & 0xbc) != 0 { 2 } else { 0 });
    let rmv = Av1RefMvBlock {
        mv0:  b.mv0, mv1: b.mv1,
        ref0: (b.ref_i[0] + 1) as! i8, ref1: (b.ref_i[1] + 1) as! i8,
        bs:   bs as! u8, mf: mf as! u8,
    };
    av1_refmvs_splat_mv(rf, w.rt, rmv, w.bx, w.by, bw4, bh4);
}

inline fn av1_read_tx_split_flag(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    src:   const u8[:],
    a_idx: i64,
    txw:   i32,
    txh:   i32,
    tmax:  i32,
    depth: i32,
    x_off: i32,
    y_off: i32,
    split: i32[:],
) -> i32 {
    let bx4 = w.bx & 31;
    let by4 = w.by & 31;
    let cat = 2 * (AV1_TX_64X64 - tmax) - depth;
    let a = if w.a_ctx[a_idx].tx[bx4] < (txw as! i8) { 1 } else { 0 };
    let l = if w.l_ctx.tx[by4] < (txh as! i8) { 1 } else { 0 };
    let is_split = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_txpart[(cat * 3 + a + l) * 2..]);
    if is_split != 0 { split[depth] |= 1 << ((y_off * 4 + x_off) as! u32); }
    return is_split;
}

recursive fn av1_read_tx_tree_split(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    src:   const u8[:],
    a_idx: i64,
    tx:    i32,
    depth: i32,
    x_off: i32,
    y_off: i32,
    split: i32[:],
) {
    let base = tx * 8;
    let sub:  i32 = AV1_TXFM_DIMS[base + 6];
    let txw:  i32 = AV1_TXFM_DIMS[base + 2];
    let txh:  i32 = AV1_TXFM_DIMS[base + 3];
    let txsw: i32 = AV1_TXFM_DIMS[sub * 8];
    let txsh: i32 = AV1_TXFM_DIMS[sub * 8 + 1];
    av1_read_tx_tree(w, ts, src, a_idx, sub, depth + 1, x_off * 2, y_off * 2, split);
    w.bx += txsw;
    if txw >= txh && w.bx < w.bw {
        av1_read_tx_tree(w, ts, src, a_idx, sub, depth + 1, x_off * 2 + 1, y_off * 2, split);
    }
    w.bx -= txsw;
    w.by += txsh;
    if txh >= txw && w.by < w.bh {
        av1_read_tx_tree(w, ts, src, a_idx, sub, depth + 1, x_off * 2, y_off * 2 + 1, split);
        w.bx += txsw;
        if txw >= txh && w.bx < w.bw {
            av1_read_tx_tree(w, ts, src, a_idx, sub, depth + 1, x_off * 2 + 1, y_off * 2 + 1, split);
        }
        w.bx -= txsw;
    }
    w.by -= txsh;
}

recursive fn av1_read_tx_tree(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    src:   const u8[:],
    a_idx: i64,
    from:  i32,
    depth: i32,
    x_off: i32,
    y_off: i32,
    split: i32[:],
) {
    let bx4 = w.bx & 31;
    let by4 = w.by & 31;
    let base = from * 8;
    let tw:   i32 = AV1_TXFM_DIMS[base];
    let th:   i32 = AV1_TXFM_DIMS[base + 1];
    let txw:  i32 = AV1_TXFM_DIMS[base + 2];
    let txh:  i32 = AV1_TXFM_DIMS[base + 3];
    let tmax: i32 = AV1_TXFM_DIMS[base + 5];
    var is_split: i32 = 0;
    if depth < 2 && from > AV1_TX_4X4 {
        is_split = av1_read_tx_split_flag(w, ts, src, a_idx, txw, txh, tmax, depth, x_off, y_off, split);
    }
    if is_split != 0 && tmax > AV1_TX_8X8 {
        av1_read_tx_tree_split(w, ts, src, a_idx, from, depth, x_off, y_off, split);
        return;
    }
    av1_fill_i8(w.a_ctx[a_idx].tx[..], bx4, tw, if is_split != 0 { 0 } else { txw as! i8 });
    av1_fill_i8(w.l_ctx.tx[..], by4, th, if is_split != 0 { 0 } else { txh as! i8 });
}

fn av1_chroma_layout(w: const Av1TileWork&) -> i32 {
    if !w.has_chroma { return 0; }
    if w.ss_hor != 0 && w.ss_ver != 0 { return 1; }
    if w.ss_hor != 0 { return 2; }
    return 3;
}

fn av1_read_vartx_grid(w: Av1TileWork&, ts: Av1TileState&, src: const u8[:], a_idx: i64, max_ytx: i32, bw4: i32, bh4: i32, split: i32[:]) {
    let tw: i32 = AV1_TXFM_DIMS[max_ytx * 8];
    let th: i32 = AV1_TXFM_DIMS[max_ytx * 8 + 1];
    let save_bx = w.bx;
    let save_by = w.by;
    var yo: i32 = 0;
    var y:  i32 = 0;
    while y < bh4 {
        w.by = save_by + y;
        var xo: i32 = 0;
        var x:  i32 = 0;
        while x < bw4 {
            w.bx = save_bx + x;
            av1_read_tx_tree(w, ts, src, a_idx, max_ytx, 0, xo, yo, split);
            x += tw; xo += 1;
        }
        y += th; yo += 1;
    }
    w.bx = save_bx;
    w.by = save_by;
}

fn av1_read_vartx_tree(w: Av1TileWork&, ts: Av1TileState&, hdr: const Av1FrameHeader&, src: const u8[:], b: Av1Block&, a_idx: i64, bs: i32, bx4: i32, by4: i32) {
    let bw4: i32 = AV1_BLOCK_DIMS[bs * 4];
    let bh4: i32 = AV1_BLOCK_DIMS[bs * 4 + 1];
    let layout = av1_chroma_layout(w);
    b.max_ytx = AV1_MAX_TX_FOR_BS[bs * 4];
    b.tx_split0 = 0;
    b.tx_split1 = 0;
    if !b.skip && (hdr.seg.lossless[b.seg_id] || b.max_ytx == AV1_TX_4X4) {
        b.max_ytx = AV1_TX_4X4;
        b.uvtx = AV1_TX_4X4;
        if hdr.txfm_mode == AV1_TX_SWITCHABLE {
            av1_fill_i8(w.a_ctx[a_idx].tx[..], bx4, bw4, 0);
            av1_fill_i8(w.l_ctx.tx[..], by4, bh4, 0);
        }
        return;
    }
    b.uvtx = AV1_MAX_TX_FOR_BS[bs * 4 + layout];
    if hdr.txfm_mode != AV1_TX_SWITCHABLE || b.skip {
        if hdr.txfm_mode == AV1_TX_SWITCHABLE {
            av1_fill_i8(w.a_ctx[a_idx].tx[..], bx4, bw4, AV1_BLOCK_DIMS[bs * 4 + 2] as! i8);
            av1_fill_i8(w.l_ctx.tx[..], by4, bh4, AV1_BLOCK_DIMS[bs * 4 + 3] as! i8);
        }
        return;
    }
    var split: i32[2] = [0; 2];
    av1_read_vartx_grid(w, ts, src, a_idx, b.max_ytx, bw4, bh4, split[..]);
    b.tx_split0 = split[0] as! u16;
    b.tx_split1 = split[1] as! u16;
}

fn av1_ref_matches(rp: const Av1RefMvBlock&, ref_i: i32) -> bool {
    return rp.ref0 == ref_i + 1 && rp.ref1 == -1;
}

fn av1_find_matching_top(
    w:      const Av1TileWork&,
    rf:     const Av1RefMvFrame&,
    bw4:    i32,
    w4:     i32,
    ref_i:  i32,
    masks:  u64[:],
    count:  i32&,
    has_tl: bool&,
    has_tr: bool&,
) -> bool {
    let top_row = w.rt.r_off[(w.by & 31) + 4];
    if av1_ref_matches(rf.r[top_row + w.bx], ref_i) {
        masks[0] |= 1;
        count = 1;
    }
    var aw4: i32 = AV1_BLOCK_DIMS[(rf.r[top_row + w.bx].bs as! i32) * 4];
    if aw4 >= bw4 {
        let off = w.bx & (aw4 - 1);
        if off != 0 { has_tl = false; }
        if aw4 - off > bw4 { has_tr = false; }
        return false;
    }
    var m0: u32 = 0;
    var x = aw4;
    let lim = av1_imin(w4, 32);
    while x < lim {
        let r2 = rf.r[top_row + w.bx + x];
        if av1_ref_matches(r2, ref_i) {
            m0 |= (1 as! u32) << (x as! u32);
            count += 1;
            if count >= 8 {
                masks[0] |= m0;
                return true;
            }
        }
        x += AV1_BLOCK_DIMS[(r2.bs as! i32) * 4];
    }
    masks[0] |= m0;
    return false;
}

fn av1_find_matching_left(
    w:      const Av1TileWork&,
    rf:     const Av1RefMvFrame&,
    bh4:    i32,
    h4:     i32,
    ref_i:  i32,
    masks:  u64[:],
    count:  i32&,
    has_tl: bool&,
) -> bool {
    let by_base = (w.by & 31) + 5;
    if av1_ref_matches(rf.r[w.rt.r_off[by_base] + w.bx - 1], ref_i) {
        masks[1] |= 1;
        count += 1;
        if count >= 8 { return true; }
    }
    var lh4: i32 = AV1_BLOCK_DIMS[(rf.r[w.rt.r_off[by_base] + w.bx - 1].bs as! i32) * 4 + 1];
    if lh4 >= bh4 {
        if (w.by & (lh4 - 1)) != 0 { has_tl = false; }
        return false;
    }
    var m1: u32 = 0;
    var y = lh4;
    let lim = av1_imin(h4, 32);
    while y < lim {
        let r2 = rf.r[w.rt.r_off[by_base + y] + w.bx - 1];
        if av1_ref_matches(r2, ref_i) {
            m1 |= (1 as! u32) << (y as! u32);
            count += 1;
            if count >= 8 {
                masks[1] |= m1;
                return true;
            }
        }
        y += AV1_BLOCK_DIMS[(r2.bs as! i32) * 4 + 1];
    }
    masks[1] |= m1;
    return false;
}

fn av1_find_matching_ref(
    w:        const Av1TileWork&,
    ts:       const Av1TileState&,
    rf:       const Av1RefMvFrame&,
    intra_ef: i32,
    bw4:      i32,
    bh4:      i32,
    w4:       i32,
    h4:       i32,
    have_l:   bool,
    have_t:   bool,
    ref_i:    i32,
    masks:    u64[:],
) {
    var count:  i32  = 0;
    var has_tl: bool = have_t && have_l;
    var has_tr: bool = av1_imax(bw4, bh4) < 32 && have_t && w.bx + bw4 < ts.col_end && (intra_ef & AV1_EDGE_I444_TR) != 0;
    if have_t && av1_find_matching_top(w, rf, bw4, w4, ref_i, masks, count, has_tl, has_tr) { return; }
    if have_l && av1_find_matching_left(w, rf, bh4, h4, ref_i, masks, count, has_tl) { return; }
    let top_row = w.rt.r_off[(w.by & 31) + 4];
    if has_tl && av1_ref_matches(rf.r[top_row + w.bx - 1], ref_i) {
        masks[1] |= 1 << 32;
        count += 1;
        if count >= 8 { return; }
    }
    if has_tr && av1_ref_matches(rf.r[top_row + w.bx + bw4], ref_i) {
        masks[0] |= 1 << 32;
    }
}

fn av1_warp_add_sample(
    in_x:  i32[:],
    in_y:  i32[:],
    out_x: i32[:],
    out_y: i32[:],
    np:    i32&,
    dx:    i32,
    dy:    i32,
    sx:    i32,
    sy:    i32,
    rp:    const Av1RefMvBlock&,
) {
    let rw:  i32 = AV1_BLOCK_DIMS[(rp.bs as! i32) * 4];
    let rh:  i32 = AV1_BLOCK_DIMS[(rp.bs as! i32) * 4 + 1];
    let idx: i64 = np;
    guard idx >= 0 && idx < in_x.len && idx < in_y.len && idx < out_x.len && idx < out_y.len else { return; }
    let px = 16 * (2 * dx + sx * rw) - 8;
    let py = 16 * (2 * dy + sy * rh) - 8;
    in_x[idx] = px;
    in_y[idx] = py;
    out_x[idx] = px + rp.mv0.x;
    out_y[idx] = py + rp.mv0.y;
    np += 1;
}

fn av1_warp_collect_top(
    w:       const Av1TileWork&,
    rf:      const Av1RefMvFrame&,
    masks:   const u64[:],
    top_row: i64,
    in_x:    i32[:],
    in_y:    i32[:],
    out_x:   i32[:],
    out_y:   i32[:],
    np:      i32&,
) {
    if (masks[0] & 0xffffffff) == 1 && (masks[1] >> 32) == 0 {
        let tb = rf.r[top_row + w.bx];
        let off = w.bx & (AV1_BLOCK_DIMS[(tb.bs as! i32) * 4] - 1);
        av1_warp_add_sample(in_x, in_y, out_x, out_y, np, -off, 0, 1, -1, tb);
        return;
    }
    var xmask = (masks[0] & 0xffffffff) as! u32;
    var off: i32 = 0;
    while np < 8 && xmask != 0 {
        let tz = ctz_u32(xmask);
        off += tz;
        xmask >>= (tz as! u32);
        av1_warp_add_sample(in_x, in_y, out_x, out_y, np, off, 0, 1, -1, rf.r[top_row + w.bx + off]);
        xmask &= ~1;
    }
}

fn av1_warp_collect_left(
    w:     const Av1TileWork&,
    rf:    const Av1RefMvFrame&,
    masks: const u64[:],
    in_x:  i32[:],
    in_y:  i32[:],
    out_x: i32[:],
    out_y: i32[:],
    np:    i32&,
) {
    let by_base = (w.by & 31) + 5;
    if np < 8 && masks[1] == 1 {
        let lb = rf.r[w.rt.r_off[by_base] + w.bx - 1];
        let off = w.by & (AV1_BLOCK_DIMS[(lb.bs as! i32) * 4 + 1] - 1);
        av1_warp_add_sample(in_x, in_y, out_x, out_y, np, 0, -off, -1, 1, lb);
        return;
    }
    var ymask = (masks[1] & 0xffffffff) as! u32;
    var off: i32 = 0;
    while np < 8 && ymask != 0 {
        let tz = ctz_u32(ymask);
        off += tz;
        ymask >>= (tz as! u32);
        av1_warp_add_sample(in_x, in_y, out_x, out_y, np, 0, off, -1, 1, rf.r[w.rt.r_off[by_base + off] + w.bx - 1]);
        ymask &= ~1;
    }
}

fn av1_warp_collect_samples(
    w:     const Av1TileWork&,
    rf:    const Av1RefMvFrame&,
    bw4:   i32,
    masks: const u64[:],
    in_x:  i32[:],
    in_y:  i32[:],
    out_x: i32[:],
    out_y: i32[:],
) -> i32 {
    var np: i32 = 0;
    let top_row = w.rt.r_off[(w.by & 31) + 4];
    av1_warp_collect_top(w, rf, masks, top_row, in_x, in_y, out_x, out_y, np);
    av1_warp_collect_left(w, rf, masks, in_x, in_y, out_x, out_y, np);
    if np < 8 && (masks[1] >> 32) != 0 { av1_warp_add_sample(in_x, in_y, out_x, out_y, np, 0, 0, -1, -1, rf.r[top_row + w.bx - 1]); }
    if np < 8 && (masks[0] >> 32) != 0 { av1_warp_add_sample(in_x, in_y, out_x, out_y, np, bw4, 0, 1, -1, rf.r[top_row + w.bx + bw4]); }
    return np;
}

fn av1_warp_filter_samples(
    bw4:   i32,
    bh4:   i32,
    mv:    Av1Mv,
    np:    i32,
    in_x:  i32[:],
    in_y:  i32[:],
    out_x: i32[:],
    out_y: i32[:],
) -> i32 {
    var mvd: i32[8] = [0; 8];
    var ret: i32    = 0;
    let thresh = 4 * av1_iclip(av1_imax(bw4, bh4), 4, 28);
    for i in 0..np {
        let d = av1_iabs(out_x[i] - in_x[i] - mv.x) + av1_iabs(out_y[i] - in_y[i] - mv.y);
        if d > thresh { mvd[i] = -1; } else { ret += 1; }
    }
    if ret == 0 { return 1; }
    var i: i32 = 0;
    var j = np - 1;
    for _ in 0..(np - ret) {
        while mvd[i] != -1 { i += 1; }
        while mvd[j] == -1 { j -= 1; }
        if i > j { break; }
        mvd[i] = mvd[j];
        in_x[i] = in_x[j]; in_y[i] = in_y[j];
        out_x[i] = out_x[j]; out_y[i] = out_y[j];
        i += 1; j -= 1;
    }
    return ret;
}

fn av1_derive_warpmv(w: Av1TileWork&, rf: const Av1RefMvFrame&, bw4: i32, bh4: i32, masks: const u64[:], mv: Av1Mv) {
    var in_x:  i32[8] = [0; 8];
    var in_y:  i32[8] = [0; 8];
    var out_x: i32[8] = [0; 8];
    var out_y: i32[8] = [0; 8];
    let np = av1_warp_collect_samples(w, rf, bw4, masks, in_x[..], in_y[..], out_x[..], out_y[..]);
    let ret = av1_warp_filter_samples(bw4, bh4, mv, np, in_x[..], in_y[..], out_x[..], out_y[..]);
    if !av1_find_affine_int(in_x[..], in_y[..], out_x[..], out_y[..], ret, bw4, bh4, mv, w.warpmv, w.bx, w.by) && !av1_get_shear_params(w.warpmv) {
        w.warpmv.wm_type = AV1_WM_AFFINE;
    } else {
        w.warpmv.wm_type = AV1_WM_IDENTITY;
    }
}

fn av1_read_temporal_seg(w: const Av1TileWork&, w4: i32, h4: i32, err: bool&) -> i32 {
    if w.prev_seg.len > 0 {
        let seg_id = av1_get_prev_segid(w.by, w.bx, w4, h4, w.prev_seg[..], w.b4_stride);
        if seg_id >= 8 { err = true; return 0; }
        return seg_id;
    }
    return 0;
}

fn av1_read_seg_id(
    w:        const Av1TileWork&,
    ts:       Av1TileState&,
    hdr:      const Av1FrameHeader&,
    src:      const u8[:],
    a_ctx:    const Av1BlockCtx&,
    bx4:      i32,
    by4:      i32,
    w4:       i32,
    h4:       i32,
    have_t:   bool,
    have_l:   bool,
    skip_blk: bool,
    seg_pred: i32&,
    err:      bool&,
) -> i32 {
    if !hdr.seg.enabled { return 0; }
    if !hdr.seg.update_map { return av1_read_temporal_seg(w, w4, h4, err); }
    if !skip_blk && hdr.seg.temporal {
        let ctx: i64 = (a_ctx.seg_pred[bx4] as! i64) + w.l_ctx.seg_pred[by4];
        seg_pred = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_seg_pred[ctx * 2..]);
        if seg_pred != 0 { return av1_read_temporal_seg(w, w4, h4, err); }
    }
    var seg_ctx: i64 = 0;
    let pred_id = av1_get_cur_segid(w.by, w.bx, have_t, have_l, w.cur_seg[..], w.b4_stride, seg_ctx);
    if skip_blk { return pred_id; }
    let diff = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_seg_id[seg_ctx * 8..], 7);
    let max_active = hdr.seg.seg_data.last_active_segid + 1;
    var seg_id = av1_neg_deinterleave(diff, pred_id, max_active);
    if w.bw == 16 && hdr.frame_type != AV1_FRAME_KEY && w.bx == 12 && w.by == 12 {
        var x0 = 0;
    }
    if seg_id < 0 || seg_id > hdr.seg.seg_data.last_active_segid || seg_id >= 8 { seg_id = 0; }
    return seg_id;
}

fn av1_read_cdef_idx(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    seq:    const Av1SequenceHeader&,
    hdr:    const Av1FrameHeader&,
    src:    const u8[:],
    lf_idx: i64,
    bw4:    i32,
    bh4:    i32,
) {
    let idx: i64 = if seq.sb128 { ((w.bx & 16) >> 4) + ((w.by & 16) >> 3) } else { 0 };
    let off = w.cur_sb_cdef_off + idx;
    if w.lf_masks[lf_idx].cdef_idx[off] != -1 { return; }
    let v = av1_msac_decode_bools(ts.msac, src, hdr.cdef.n_bits) as! i8;
    w.lf_masks[lf_idx].cdef_idx[off] = v;
    if bw4 > 16 { w.lf_masks[lf_idx].cdef_idx[off + 1] = v; }
    if bh4 > 16 { w.lf_masks[lf_idx].cdef_idx[off + 2] = v; }
    if bw4 == 32 && bh4 == 32 { w.lf_masks[lf_idx].cdef_idx[off + 3] = v; }
}

fn av1_decode_delta_sym(ts: Av1TileState&, src: const u8[:], cdf: u16[:], res_log2: i32) -> i32 {
    var d = av1_msac_decode_symbol_const(ts.msac, src, cdf, 3);
    if d == 3 {
        let n_bits = 1 + av1_msac_decode_bools(ts.msac, src, 3);
        d = av1_msac_decode_bools(ts.msac, src, n_bits) + 1 + (1 << (n_bits as! u32));
    }
    if d != 0 {
        if av1_msac_decode_bool_equi(ts.msac, src) != 0 { d = -d; }
        d *= 1 << (res_log2 as! u32);
    }
    return d;
}

fn av1_read_delta_lf_vals(w: const Av1TileWork&, ts: Av1TileState&, hdr: const Av1FrameHeader&, src: const u8[:]) {
    let n_lfs = if hdr.delta_lf_multi { if w.has_chroma { 4 } else { 2 } } else { 1 };
    let mul_off: i64 = if hdr.delta_lf_multi { 1 } else { 0 };
    for i in 0..n_lfs {
        let dlf = av1_decode_delta_sym(ts, src, ts.cdf.m_delta_lf[(i + mul_off) * 4..], hdr.delta_lf_res_log2);
        ts.last_dlf[i] = av1_iclip(ts.last_dlf[i] + dlf, -63, 63);
    }
    ts.last_dlf_u32 = ((ts.last_dlf[0] & 0xff) as! u32) | (((ts.last_dlf[1] & 0xff) as! u32) << 8) |
                      (((ts.last_dlf[2] & 0xff) as! u32) << 16) | (((ts.last_dlf[3] & 0xff) as! u32) << 24);
}

fn av1_read_delta_q_lf(w: const Av1TileWork&, ts: Av1TileState&, seq: const Av1SequenceHeader&, hdr: const Av1FrameHeader&, src: const u8[:], bs: i32, skip: bool) {
    let mask = 31 >> (if seq.sb128 { 0 } else { 1 });
    if ((w.bx | w.by) & mask) != 0 { return; }
    let root_bs = if seq.sb128 { AV1_BS_128x128 } else { AV1_BS_64x64 };
    if !(hdr.delta_q_present && (bs != root_bs || !skip)) { return; }
    let prev_q = ts.last_qidx;
    let prev_dlf = ts.last_dlf_u32;
    let dq = av1_decode_delta_sym(ts, src, ts.cdf.m_delta_q[..], hdr.delta_q_res_log2);
    ts.last_qidx = av1_iclip(ts.last_qidx + dq, 1, 255);
    if hdr.delta_lf_present { av1_read_delta_lf_vals(w, ts, hdr, src); }
    if ts.last_qidx == hdr.quant.yac {
        ts.use_frame_dq = true;
    } else if ts.last_qidx != prev_q {
        av1_init_quant_tables_bd(hdr, ts.last_qidx, w.bd, ts.dq_sb[..]);
        ts.use_frame_dq = false;
    }
    if ts.last_dlf_u32 == 0 {
        ts.use_frame_lf = true;
    } else if ts.last_dlf_u32 != prev_dlf {
        av1_calc_lf_values(ts.lflvl_sb[..], hdr, ts.last_dlf);
        ts.use_frame_lf = false;
    }
}

fn av1_read_intra_y(
    ts:    Av1TileState&,
    hdr:   const Av1FrameHeader&,
    src:   const u8[:],
    b:     Av1Block&,
    a_ctx: const Av1BlockCtx&,
    l_ctx: const Av1BlockCtx&,
    bs:    i32,
    bx4:   i32,
    by4:   i32,
) {
    let blw: i32 = AV1_BLOCK_DIMS[bs * 4 + 2];
    let blh: i32 = AV1_BLOCK_DIMS[bs * 4 + 3];
    let is_inter = hdr.frame_type == AV1_FRAME_INTER || hdr.frame_type == AV1_FRAME_SWITCH;
    if is_inter {
        b.y_mode = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_y_mode[(AV1_YMODE_SIZE_CTX[bs] as! i64) * 16..], 12);
    } else {
        let am: i64 = AV1_INTRA_MODE_CTX[a_ctx.mode[bx4]];
        let lm: i64 = AV1_INTRA_MODE_CTX[l_ctx.mode[by4]];
        b.y_mode = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.kfym[(am * 5 + lm) * 16..], 12);
    }
    if blw + blh >= 2 && b.y_mode >= AV1_VERT_PRED && b.y_mode <= AV1_VERT_LEFT_PRED {
        b.y_angle = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_angle_delta[(b.y_mode - AV1_VERT_PRED) * 8..], 6) - 3;
    } else {
        b.y_angle = 0;
    }
}

fn av1_read_cfl_plane_alpha(ts: Av1TileState&, src: const u8[:], s_this: i32, s_other: i32) -> i32 {
    if s_this == 0 { return 0; }
    let ctx = (if s_this == 2 { 3 } else { 0 }) + s_other;
    let a = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_cfl_alpha[ctx * 16..], 15) + 1;
    return if (s_this & 1) != 0 { -a } else { a };
}

fn av1_read_cfl_alphas(ts: Av1TileState&, src: const u8[:], b: Av1Block&) {
    let sign = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_cfl_sign[..], 7) + 1;
    let su = (sign * 0x56) >> 8;
    let sv = sign - su * 3;
    b.cfl_alpha[0] = av1_read_cfl_plane_alpha(ts, src, su, sv);
    b.cfl_alpha[1] = av1_read_cfl_plane_alpha(ts, src, sv, su);
}

fn av1_read_intra_uv(ts: Av1TileState&, hdr: const Av1FrameHeader&, src: const u8[:], b: Av1Block&, bs: i32, cbw4: i32, cbh4: i32) {
    let blw: i32 = AV1_BLOCK_DIMS[bs * 4 + 2];
    let blh: i32 = AV1_BLOCK_DIMS[bs * 4 + 3];
    let cfl_ok: i64 = if hdr.seg.lossless[b.seg_id] {
        if cbw4 == 1 && cbh4 == 1 { 1 } else { 0 }
    } else if ((AV1_CFL_ALLOWED_MASK >> (bs as! u32)) & 1) != 0 {
        1
    } else {
        0
    };
    let uv_cdf = ts.cdf.m_uv_mode[(cfl_ok * 13 + b.y_mode) * 16..];
    b.uv_mode = if cfl_ok != 0 {
        av1_msac_decode_symbol_const(ts.msac, src, uv_cdf, 13)
    } else {
        av1_msac_decode_symbol_const(ts.msac, src, uv_cdf, 12)
    };
    b.uv_angle = 0;
    if b.uv_mode == AV1_CFL_PRED {
        av1_read_cfl_alphas(ts, src, b);
    } else if blw + blh >= 2 && b.uv_mode >= AV1_VERT_PRED && b.uv_mode <= AV1_VERT_LEFT_PRED {
        b.uv_angle = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_angle_delta[(b.uv_mode - AV1_VERT_PRED) * 8..], 6) - 3;
    }
}

fn av1_read_intra_pal_y(w: Av1TileWork&, ts: Av1TileState&, src: const u8[:], b: Av1Block&, a_ctx: const Av1BlockCtx&, sz_ctx: i64, bx4: i32, by4: i32) {
    if b.y_mode != AV1_DC_PRED { return; }
    let pctx = (if a_ctx.pal_sz[bx4] > 0 { 1 } else { 0 }) + (if w.l_ctx.pal_sz[by4] > 0 { 1 } else { 0 });
    if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_pal_y[(sz_ctx * 3 + pctx) * 2..]) != 0 {
        av1_read_pal_plane(w, ts, src, b, a_ctx, 0, sz_ctx, bx4, by4);
    }
}

fn av1_read_intra_pal_uv(w: Av1TileWork&, ts: Av1TileState&, src: const u8[:], b: Av1Block&, a_ctx: const Av1BlockCtx&, sz_ctx: i64, bx4: i32, by4: i32, has_chroma: bool) {
    if !has_chroma || b.uv_mode != AV1_DC_PRED { return; }
    let pctx: i64 = if b.pal_sz[0] > 0 { 1 } else { 0 };
    if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_pal_uv[pctx * 2..]) != 0 {
        av1_read_pal_uv(w, ts, src, b, a_ctx, sz_ctx, bx4, by4);
    }
}

fn av1_read_filter_intra(ts: Av1TileState&, seq: const Av1SequenceHeader&, src: const u8[:], b: Av1Block&, bs: i32, blw: i32, blh: i32) {
    if b.y_mode != AV1_DC_PRED || b.pal_sz[0] != 0 || av1_imax(blw, blh) > 3 || !seq.filter_intra { return; }
    if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_use_filter_intra[(bs - AV1_BS_32x32) * 2..]) != 0 {
        b.y_mode = AV1_FILTER_PRED;
        b.y_angle = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_filter_intra[..], 4);
    }
}

fn av1_read_intra_pal(
    w:          Av1TileWork&,
    ts:         Av1TileState&,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    src:        const u8[:],
    b:          Av1Block&,
    a_ctx:      const Av1BlockCtx&,
    bs:         i32,
    bx4:        i32,
    by4:        i32,
    w4:         i32,
    h4:         i32,
    bw4:        i32,
    bh4:        i32,
    has_chroma: bool,
) {
    let blw: i32 = AV1_BLOCK_DIMS[bs * 4 + 2];
    let blh: i32 = AV1_BLOCK_DIMS[bs * 4 + 3];
    b.pal_sz[0] = 0;
    b.pal_sz[1] = 0;
    if hdr.allow_screen_content_tools && av1_imax(bw4, bh4) <= 16 && bw4 + bh4 >= 4 {
        let sz_ctx: i64 = blw + blh - 2;
        av1_read_intra_pal_y(w, ts, src, b, a_ctx, sz_ctx, bx4, by4);
        av1_read_intra_pal_uv(w, ts, src, b, a_ctx, sz_ctx, bx4, by4, has_chroma);
    }
    av1_read_filter_intra(ts, seq, src, b, bs, blw, blh);
    if b.pal_sz[0] != 0 {
        av1_read_pal_indices(w, ts, src, w.pal_idx_y[..], b.pal_sz[0], 0, w4, h4, bw4, bh4);
    }
    if has_chroma && b.pal_sz[1] != 0 {
        let cw4 = (w4 + w.ss_hor) >> w.ss_hor;
        let ch4 = (h4 + w.ss_ver) >> w.ss_ver;
        let cbw4 = (bw4 + w.ss_hor) >> w.ss_hor;
        let cbh4 = (bh4 + w.ss_ver) >> w.ss_ver;
        av1_read_pal_indices(w, ts, src, w.pal_idx_uv[..], b.pal_sz[1], 1, cw4, ch4, cbw4, cbh4);
    }
}

fn av1_read_intra_tx(w: const Av1TileWork&, ts: Av1TileState&, hdr: const Av1FrameHeader&, src: const u8[:], b: Av1Block&, a_ctx: const Av1BlockCtx&, bs: i32, bx4: i32, by4: i32) {
    let layout = if !w.has_chroma { 0 } else if w.ss_hor != 0 && w.ss_ver != 0 { 1 } else if w.ss_hor != 0 { 2 } else { 3 };
    if hdr.seg.lossless[b.seg_id] {
        b.tx = AV1_TX_4X4;
        b.uvtx = AV1_TX_4X4;
        return;
    }
    b.tx = AV1_MAX_TX_FOR_BS[bs * 4];
    b.uvtx = AV1_MAX_TX_FOR_BS[bs * 4 + layout];
    let tmax: i32 = AV1_TXFM_DIMS[b.tx * 8 + 5];
    if hdr.txfm_mode == AV1_TX_SWITCHABLE && tmax > AV1_TX_4X4 {
        let lw: i32 = AV1_TXFM_DIMS[b.tx * 8 + 2];
        let lh: i32 = AV1_TXFM_DIMS[b.tx * 8 + 3];
        let tctx = av1_ctx_tx(a_ctx, w.l_ctx, lw, lh, by4, bx4);
        var depth = if tmax >= 2 {
            av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_txsz[((tmax - 1) * 3 + tctx) * 4..], 2)
        } else {
            av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_txsz[((tmax - 1) * 3 + tctx) * 4..], 1)
        };
        while depth > 0 {
            b.tx = AV1_TXFM_DIMS[b.tx * 8 + 6];
            depth -= 1;
        }
    }
}

fn av1_update_intra_side(
    edge:     Av1BlockCtx&,
    pal_uv:   u8[:],
    pal_off:  i64,
    off:      i32,
    sz4:      i32,
    tx_lsz:   i8,
    ymode:    u8,
    pal0:     u8,
    pal1:     u8,
    seg_pred: u8,
    skip:     u8,
    is_inter: bool,
) {
    av1_fill_i8(edge.tx_intra[..], off, sz4, tx_lsz);
    av1_fill_i8(edge.tx[..], off, sz4, tx_lsz);
    av1_fill_u8(edge.mode[..], off, sz4, ymode);
    av1_fill_u8(edge.pal_sz[..], off, sz4, pal0);
    av1_fill_u8(edge.seg_pred[..], off, sz4, seg_pred);
    av1_fill_u8(edge.skip_mode[..], off, sz4, 0);
    av1_fill_u8(edge.intra[..], off, sz4, 1);
    av1_fill_u8(edge.skip[..], off, sz4, skip);
    av1_fill_u8(pal_uv, pal_off + off, sz4, pal1);
    if is_inter {
        av1_fill_u8(edge.comp_type[..], off, sz4, 0);
        av1_fill_i8(edge.ref_i[..], off, sz4, -1);
        av1_fill_i8(edge.ref_i[..], 32 + off, sz4, -1);
        av1_fill_u8(edge.filter[..], off, sz4, 3);
        av1_fill_u8(edge.filter[..], 32 + off, sz4, 3);
    }
}

fn av1_update_intra_ctx(
    w:          Av1TileWork&,
    hdr:        const Av1FrameHeader&,
    b:          const Av1Block&,
    a_ctx:      Av1BlockCtx&,
    bx4:        i32,
    by4:        i32,
    bs:         i32,
    seg_pred:   i32,
    has_chroma: bool,
) {
    let bw4: i32 = AV1_BLOCK_DIMS[bs * 4];
    let bh4: i32 = AV1_BLOCK_DIMS[bs * 4 + 1];
    let lw = AV1_TXFM_DIMS[b.tx * 8 + 2] as! i8;
    let lh = AV1_TXFM_DIMS[b.tx * 8 + 3] as! i8;
    let ym = if b.y_mode == AV1_FILTER_PRED { AV1_DC_PRED as! u8 } else { b.y_mode as! u8 };
    let pal1: u8 = if has_chroma { b.pal_sz[1] as! u8 } else { 0 };
    let is_inter = hdr.frame_type == AV1_FRAME_INTER || hdr.frame_type == AV1_FRAME_SWITCH;
    let sk: u8 = if b.skip { 1 } else { 0 };
    av1_update_intra_side(a_ctx, w.pal_sz_uv[..], 0, bx4, bw4, lw, ym, b.pal_sz[0] as! u8, pal1, seg_pred as! u8, sk, is_inter);
    av1_update_intra_side(w.l_ctx, w.pal_sz_uv[..], 32, by4, bh4, lh, ym, b.pal_sz[0] as! u8, pal1, seg_pred as! u8, sk, is_inter);
    if b.pal_sz[0] != 0 { av1_copy_pal_block(w, 0, bx4, by4, bw4, bh4); }
    if has_chroma {
        let cbw4 = (bw4 + w.ss_hor) >> w.ss_hor;
        let cbh4 = (bh4 + w.ss_ver) >> w.ss_ver;
        av1_fill_u8(a_ctx.uvmode[..], bx4 >> w.ss_hor, cbw4, b.uv_mode as! u8);
        av1_fill_u8(w.l_ctx.uvmode[..], by4 >> w.ss_ver, cbh4, b.uv_mode as! u8);
        if b.pal_sz[1] != 0 { av1_copy_pal_block(w, 1, bx4, by4, bw4, bh4); }
    }
}

fn av1_decode_intra_block(
    w:          Av1TileWork&,
    ts:         Av1TileState&,
    rf:         Av1RefMvFrame&,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    src:        const u8[:],
    b:          Av1Block&,
    a_ctx:      Av1BlockCtx&,
    lf_idx:     i64,
    bs:         i32,
    bx4:        i32,
    by4:        i32,
    w4:         i32,
    h4:         i32,
    bw4:        i32,
    bh4:        i32,
    intra_ef:   i32,
    seg_pred:   i32,
    has_chroma: bool,
    has_lf_uv:  bool,
) {
    av1_read_intra_y(ts, hdr, src, b, a_ctx, w.l_ctx, bs, bx4, by4);
    if has_chroma {
        av1_read_intra_uv(ts, hdr, src, b, bs, (bw4 + w.ss_hor) >> w.ss_hor, (bh4 + w.ss_ver) >> w.ss_ver);
    }
    av1_read_intra_pal(w, ts, seq, hdr, src, b, a_ctx, bs, bx4, by4, w4, h4, bw4, bh4, has_chroma);
    av1_read_intra_tx(w, ts, hdr, src, b, a_ctx, bs, bx4, by4);
    av1_recon_b_intra(w, ts, seq, hdr, src, b, a_ctx, bs, intra_ef);
    let lv = if ts.use_frame_lf { w.lflvl_frame[..] } else { ts.lflvl_sb[..] };
    av1_create_lf_mask_intra(
        w.lf_masks[lf_idx], w.lf_level[..], w.b4_stride, lv, b.seg_id,
        w.bx, w.by, w.bw, w.bh, bw4, bh4, b.skip, b.tx, b.uvtx, w.ss_hor, w.ss_ver, has_lf_uv,
        a_ctx.tx_lpf_y[bx4..], w.l_ctx.tx_lpf_y[by4..],
        a_ctx.tx_lpf_uv[(bx4 >> w.ss_hor)..], w.l_ctx.tx_lpf_uv[(by4 >> w.ss_ver)..],
    );
    av1_update_intra_ctx(w, hdr, b, a_ctx, bx4, by4, bs, seg_pred, has_chroma);
    if hdr.frame_type == AV1_FRAME_INTER || hdr.frame_type == AV1_FRAME_SWITCH || hdr.allow_intrabc {
        av1_splat_intraref(w, rf, bs, bw4, bh4);
    }
}

fn av1_intrabc_border(start: i32, dim4: i32, has_chroma: bool, ss: i32) -> i32 {
    if has_chroma && dim4 < 2 && ss != 0 { return start * 4 + 4; }
    return start * 4;
}

fn av1_clip_intrabc_sb_overlap(
    sl:          i32&,
    st:          i32&,
    sr:          i32&,
    sb:          i32&,
    border_left: i32,
    border_top:  i32,
    sbx:         i32,
    sby:         i32,
    sb_sz:       i32,
) {
    if sb > sby && sr > sbx {
        if st - border_top >= sb - sby { st -= sb - sby; sb = sby; }
        else if sl - border_left >= sr - sbx { sl -= sr - sbx; sr = sbx; }
    }
    if sb > sby + sb_sz { st -= sb - (sby + sb_sz); sb = sby + sb_sz; }
}

fn av1_clip_intrabc_mv(
    w:          const Av1TileWork&,
    ts:         const Av1TileState&,
    seq:        const Av1SequenceHeader&,
    mv:         Av1Mv&,
    bw4:        i32,
    bh4:        i32,
    has_chroma: bool,
) -> bool {
    let border_left = av1_intrabc_border(ts.col_start, bw4, has_chroma, w.ss_hor);
    let border_top = av1_intrabc_border(ts.row_start, bh4, has_chroma, w.ss_ver);
    var sl = w.bx * 4 + ((mv.x as! i32) >> 3);
    var st = w.by * 4 + ((mv.y as! i32) >> 3);
    var sr = sl + bw4 * 4;
    var sb = st + bh4 * 4;
    let br = ((ts.col_end + bw4 - 1) & ~(bw4 - 1)) * 4;
    if sl < border_left { sr += border_left - sl; sl = border_left; }
    else if sr > br { sl -= sr - br; sr = br; }
    if st < border_top { sb += border_top - st; st = border_top; }
    let sh:    u32 = if seq.sb128 { 7 } else { 6 };
    let sb_sz: i32 = 1 << sh;
    let sbx = (w.bx >> (sh - 2)) << sh;
    let sby = (w.by >> (sh - 2)) << sh;
    av1_clip_intrabc_sb_overlap(sl, st, sr, sb, border_left, border_top, sbx, sby, sb_sz);
    if sb > sby && sr > sbx { return true; }
    mv.x = ((sl - w.bx * 4) * 8) as! i16;
    mv.y = ((st - w.by * 4) * 8) as! i16;
    return false;
}

fn av1_update_intrabc_ctx(
    w:          Av1TileWork&,
    b:          const Av1Block&,
    a_ctx:      Av1BlockCtx&,
    bx4:        i32,
    by4:        i32,
    bs:         i32,
    seg_pred:   i32,
    has_chroma: bool,
) {
    let bw4: i32 = AV1_BLOCK_DIMS[bs * 4];
    let bh4: i32 = AV1_BLOCK_DIMS[bs * 4 + 1];
    let blw = AV1_BLOCK_DIMS[bs * 4 + 2] as! i8;
    let blh = AV1_BLOCK_DIMS[bs * 4 + 3] as! i8;
    let sk: u8 = if b.skip { 1 } else { 0 };
    av1_fill_i8(a_ctx.tx_intra[..], bx4, bw4, blw);
    av1_fill_i8(w.l_ctx.tx_intra[..], by4, bh4, blh);
    av1_fill_u8(a_ctx.mode[..], bx4, bw4, AV1_DC_PRED as! u8);
    av1_fill_u8(w.l_ctx.mode[..], by4, bh4, AV1_DC_PRED as! u8);
    av1_fill_u8(a_ctx.pal_sz[..], bx4, bw4, 0);
    av1_fill_u8(w.l_ctx.pal_sz[..], by4, bh4, 0);
    av1_fill_u8(w.pal_sz_uv[..], bx4, bw4, 0);
    av1_fill_u8(w.pal_sz_uv[..], 32 + by4, bh4, 0);
    av1_fill_u8(a_ctx.seg_pred[..], bx4, bw4, seg_pred as! u8);
    av1_fill_u8(w.l_ctx.seg_pred[..], by4, bh4, seg_pred as! u8);
    av1_fill_u8(a_ctx.skip_mode[..], bx4, bw4, 0);
    av1_fill_u8(w.l_ctx.skip_mode[..], by4, bh4, 0);
    av1_fill_u8(a_ctx.intra[..], bx4, bw4, 0);
    av1_fill_u8(w.l_ctx.intra[..], by4, bh4, 0);
    av1_fill_u8(a_ctx.skip[..], bx4, bw4, sk);
    av1_fill_u8(w.l_ctx.skip[..], by4, bh4, sk);
    if has_chroma {
        av1_fill_u8(a_ctx.uvmode[..], bx4 >> w.ss_hor, (bw4 + w.ss_hor) >> w.ss_hor, AV1_DC_PRED as! u8);
        av1_fill_u8(w.l_ctx.uvmode[..], by4 >> w.ss_ver, (bh4 + w.ss_ver) >> w.ss_ver, AV1_DC_PRED as! u8);
    }
}

fn av1_intrabc_pred_mv(
    w:       const Av1TileWork&,
    ts:      const Av1TileState&,
    seq:     const Av1SequenceHeader&,
    mvstack: const Av1RefMvCand[:],
) -> Av1Mv {
    if mvstack[0].mv0.x != 0 || mvstack[0].mv0.y != 0 { return mvstack[0].mv0; }
    if mvstack[1].mv0.x != 0 || mvstack[1].mv0.y != 0 { return mvstack[1].mv0; }
    let sh: u32 = if seq.sb128 { 1 } else { 0 };
    if w.by - (16 << sh) < ts.row_start {
        return Av1Mv { x: (-(512 << sh) - 2048) as! i16, y: 0 };
    }
    return Av1Mv { x: 0, y: -(512 << sh) as! i16 };
}

fn av1_decode_intrabc_block(
    w:          Av1TileWork&,
    ts:         Av1TileState&,
    rf:         Av1RefMvFrame&,
    wm:         const Av1WedgeMaster&,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    refs:       const Av1RefMeta[:],
    src:        const u8[:],
    b:          Av1Block&,
    a_idx:      i64,
    bs:         i32,
    bx4:        i32,
    by4:        i32,
    bw4:        i32,
    bh4:        i32,
    intra_ef:   i32,
    seg_pred:   i32,
    has_chroma: bool,
) -> bool {
    var mvstack: Av1RefMvCand[8] = [Av1RefMvCand {}; 8];
    var nmvs:    i32             = 0;
    var ctx:     i32             = 0;
    av1_refmvs_find(rf, w.rt, hdr, mvstack[..], nmvs, ctx, 0, -1, bs, (intra_ef & AV1_EDGE_I444_TR) != 0, w.by, w.bx);
    b.mv0 = av1_intrabc_pred_mv(w, ts, seq, mvstack[..]);
    av1_read_mv_residual(ts, src, b.mv0, false, false);
    if av1_clip_intrabc_mv(w, ts, seq, b.mv0, bw4, bh4, has_chroma) { return true; }
    b.ref_i[0] = -1; b.ref_i[1] = -1;
    b.comp_type = AV1_COMP_INTER_NONE; b.motion_mode = AV1_MM_TRANSLATION; b.ii_type = AV1_II_NONE;
    b.filter2d = AV1_FILTER_2D_BILINEAR;
    av1_read_vartx_tree(w, ts, hdr, src, b, a_idx, bs, bx4, by4);
    av1_recon_b_inter(w, ts, rf, wm, hdr, refs, src, b, w.a_ctx[a_idx], bs);
    av1_splat_intrabc_mv(w, rf, bs, b, bw4, bh4);
    av1_update_intrabc_ctx(w, b, w.a_ctx[a_idx], bx4, by4, bs, seg_pred, has_chroma);
    return false;
}

fn av1_decode_drl(ts: Av1TileState&, src: const u8[:], mvstack: const Av1RefMvCand[:], start_idx: i32, nmvs: i32) -> i32 {
    var drl = start_idx;
    if nmvs > start_idx + 1 {
        let c1 = av1_ctx_drl(mvstack, start_idx);
        drl += av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_drl_bit[c1 * 2..]);
        if drl == start_idx + 1 && nmvs > start_idx + 2 {
            let c2 = av1_ctx_drl(mvstack, start_idx + 1);
            drl += av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_drl_bit[c2 * 2..]);
        }
    }
    return drl;
}

fn av1_decode_comp_refs(
    ts:     Av1TileState&,
    src:    const u8[:],
    b:      Av1Block&,
    a_ctx:  const Av1BlockCtx&,
    l_ctx:  const Av1BlockCtx&,
    by4:    i32,
    bx4:    i32,
    have_t: bool,
    have_l: bool,
) {
    let dctx = av1_ctx_comp_dir(a_ctx, l_ctx, by4, bx4, have_t, have_l);
    if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp_dir[dctx * 2..]) != 0 {
        let c1 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 0, 1, 2, 3);
        if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp_fwd_ref[c1 * 2..]) != 0 {
            let c2 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 2, 2, 3, 3);
            b.ref_i[0] = 2 + av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp_fwd_ref[(2 * 3 + c2) * 2..]);
        } else {
            let c2 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 0, 0, 1, 1);
            b.ref_i[0] = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp_fwd_ref[(3 + c2) * 2..]);
        }
        let c3 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 4, 5, 6, 6);
        if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp_bwd_ref[c3 * 2..]) != 0 {
            b.ref_i[1] = 6;
        } else {
            let c4 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 4, 4, 5, 5);
            b.ref_i[1] = 4 + av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp_bwd_ref[(3 + c4) * 2..]);
        }
        return;
    }
    let u0 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 0, 3, 4, 6);
    if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp_uni_ref[u0 * 2..]) != 0 {
        b.ref_i[0] = 4; b.ref_i[1] = 6;
        return;
    }
    let u1 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 1, 1, 2, 3);
    b.ref_i[0] = 0;
    b.ref_i[1] = 1 + av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp_uni_ref[(3 + u1) * 2..]);
    if b.ref_i[1] == 2 {
        let u2 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 2, 2, 3, 3);
        b.ref_i[1] += av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp_uni_ref[(2 * 3 + u2) * 2..]);
    }
}

fn av1_assign_comp_mv(
    w:          const Av1TileWork&,
    ts:         Av1TileState&,
    hdr:        const Av1FrameHeader&,
    src:        const u8[:],
    mvstack:    const Av1RefMvCand[:],
    bw4:        i32,
    bh4:        i32,
    im:         i32,
    ri:         i32,
    drl_idx:    i32,
    mv_idx:     i64,
    out_mv:     Av1Mv&,
    has_subpel: bool&,
) {
    if im == AV1_GLOBALMV {
        if hdr.gmv[ri].wm_type == AV1_WM_TRANSLATION { has_subpel = true; }
        out_mv = av1_get_gmv_2d(hdr.gmv[ri], w.bx, w.by, bw4, bh4, hdr);
        return;
    }
    out_mv = if mv_idx == 0 { mvstack[drl_idx].mv0 } else { mvstack[drl_idx].mv1 };
    if im == AV1_NEWMV {
        av1_read_mv_residual(ts, src, out_mv, !hdr.force_integer_mv, hdr.hp && !hdr.force_integer_mv);
        return;
    }
    av1_mv_fix_prec(hdr.hp, hdr.force_integer_mv, out_mv);
}

fn av1_decode_comp_type(
    w:     const Av1TileWork&,
    ts:    Av1TileState&,
    seq:   const Av1SequenceHeader&,
    hdr:   const Av1FrameHeader&,
    src:   const u8[:],
    b:     Av1Block&,
    a_ctx: const Av1BlockCtx&,
    bs:    i32,
    bx4:   i32,
    by4:   i32,
) {
    var is_sw: i32 = 0;
    if seq.masked_compound {
        let mc = av1_ctx_mask_comp(a_ctx, w.l_ctx, by4, bx4);
        is_sw = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_mask_comp[mc * 2..]);
    }
    if is_sw == 0 {
        if seq.jnt_comp {
            let jc = av1_ctx_jnt_comp(seq.order_hint_n_bits, hdr.frame_offset, w.ref_poc[b.ref_i[0]], w.ref_poc[b.ref_i[1]], a_ctx, w.l_ctx, by4, bx4);
            b.comp_type = AV1_COMP_INTER_WEIGHTED_AVG + av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_jnt_comp[jc * 2..]);
        } else {
            b.comp_type = AV1_COMP_INTER_AVG;
        }
        return;
    }
    if ((AV1_WEDGE_ALLOWED_MASK >> (bs as! u32)) & 1) != 0 {
        let wc: i64 = AV1_WEDGE_CTX_LUT[bs];
        b.comp_type = AV1_COMP_INTER_WEDGE - av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_wedge_comp[wc * 2..]);
        if b.comp_type == AV1_COMP_INTER_WEDGE {
            b.wedge_idx = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_wedge_idx[wc * 16..], 15);
        }
    } else {
        b.comp_type = AV1_COMP_INTER_SEG;
    }
    b.mask_sign = av1_msac_decode_bool_equi(ts.msac, src);
}

fn av1_decode_comp_block(
    w:          const Av1TileWork&,
    ts:         Av1TileState&,
    rf:         const Av1RefMvFrame&,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    src:        const u8[:],
    b:          Av1Block&,
    a_ctx:      const Av1BlockCtx&,
    bs:         i32,
    bx4:        i32,
    by4:        i32,
    bw4:        i32,
    bh4:        i32,
    intra_ef:   i32,
    have_t:     bool,
    have_l:     bool,
    has_subpel: bool&,
) {
    var mvstack: Av1RefMvCand[8] = [Av1RefMvCand {}; 8];
    var nmvs:    i32             = 0;
    var ctx:     i32             = 0;
    if b.skip_mode {
        b.ref_i[0] = hdr.skip_mode_refs[0]; b.ref_i[1] = hdr.skip_mode_refs[1];
        b.comp_type = AV1_COMP_INTER_AVG; b.inter_mode = AV1_NEARESTMV_NEARESTMV; b.drl_idx = 0;
        has_subpel = false;
        av1_refmvs_find(rf, w.rt, hdr, mvstack[..], nmvs, ctx, b.ref_i[0] + 1, b.ref_i[1] + 1, bs, (intra_ef & AV1_EDGE_I444_TR) != 0, w.by, w.bx);
        b.mv0 = mvstack[0].mv0; b.mv1 = mvstack[0].mv1;
        av1_mv_fix_prec(hdr.hp, hdr.force_integer_mv, b.mv0);
        av1_mv_fix_prec(hdr.hp, hdr.force_integer_mv, b.mv1);
        return;
    }
    av1_decode_comp_refs(ts, src, b, a_ctx, w.l_ctx, by4, bx4, have_t, have_l);
    av1_refmvs_find(rf, w.rt, hdr, mvstack[..], nmvs, ctx, b.ref_i[0] + 1, b.ref_i[1] + 1, bs, (intra_ef & AV1_EDGE_I444_TR) != 0, w.by, w.bx);
    b.inter_mode = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_comp_inter_mode[ctx * 8..], 7);
    let im0: i32 = AV1_COMP_INTER_MODES[b.inter_mode * 2];
    let im1: i32 = AV1_COMP_INTER_MODES[b.inter_mode * 2 + 1];
    b.drl_idx = if b.inter_mode == AV1_NEWMV_NEWMV { av1_decode_drl(ts, src, mvstack[..], 0, nmvs) }
                else if im0 == AV1_NEARMV || im1 == AV1_NEARMV { av1_decode_drl(ts, src, mvstack[..], 1, nmvs) } else { 0 };
    has_subpel = av1_imin(bw4, bh4) == 1 || b.inter_mode != AV1_GLOBALMV_GLOBALMV;
    av1_assign_comp_mv(w, ts, hdr, src, mvstack[..], bw4, bh4, im0, b.ref_i[0], b.drl_idx, 0, b.mv0, has_subpel);
    av1_assign_comp_mv(w, ts, hdr, src, mvstack[..], bw4, bh4, im1, b.ref_i[1], b.drl_idx, 1, b.mv1, has_subpel);
    av1_decode_comp_type(w, ts, seq, hdr, src, b, a_ctx, bs, bx4, by4);
}

fn av1_decode_single_ref(
    ts:     Av1TileState&,
    hdr:    const Av1FrameHeader&,
    src:    const u8[:],
    b:      Av1Block&,
    a_ctx:  const Av1BlockCtx&,
    l_ctx:  const Av1BlockCtx&,
    by4:    i32,
    bx4:    i32,
    have_t: bool,
    have_l: bool,
) {
    if hdr.seg.enabled {
        let s = hdr.seg.seg_data.d[b.seg_id];
        if s.ref_frame > 0 { b.ref_i[0] = s.ref_frame - 1; return; }
        if s.globalmv || s.skip { b.ref_i[0] = 0; return; }
    }
    let c0 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 0, 3, 4, 6);
    if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_ref[c0 * 2..]) != 0 {
        let c1 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 4, 5, 6, 6);
        if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_ref[(3 + c1) * 2..]) != 0 {
            b.ref_i[0] = 6;
            return;
        }
        let c2 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 4, 4, 5, 5);
        b.ref_i[0] = 4 + av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_ref[(15 + c2) * 2..]);
        return;
    }
    let c1 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 0, 1, 2, 3);
    if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_ref[(6 + c1) * 2..]) != 0 {
        let c2 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 2, 2, 3, 3);
        b.ref_i[0] = 2 + av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_ref[(12 + c2) * 2..]);
        return;
    }
    let c2 = av1_ctx_ref_range(a_ctx, l_ctx, by4, bx4, have_t, have_l, 0, 0, 1, 1);
    b.ref_i[0] = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_ref[(9 + c2) * 2..]);
}

fn av1_decode_single_mv(
    w:          const Av1TileWork&,
    ts:         Av1TileState&,
    hdr:        const Av1FrameHeader&,
    src:        const u8[:],
    b:          Av1Block&,
    mvstack:    const Av1RefMvCand[:],
    nmvs:       i32,
    ctx:        i32,
    bw4:        i32,
    bh4:        i32,
    has_subpel: bool&,
) {
    let seg_forced = hdr.seg.enabled && (hdr.seg.seg_data.d[b.seg_id].skip || hdr.seg.seg_data.d[b.seg_id].globalmv);
    if seg_forced || av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_newmv_mode[(ctx & 7) * 2..]) != 0 {
        if seg_forced || av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_globalmv_mode[((ctx >> 3) & 1) * 2..]) == 0 {
            b.inter_mode = AV1_GLOBALMV;
            b.mv0 = av1_get_gmv_2d(hdr.gmv[b.ref_i[0]], w.bx, w.by, bw4, bh4, hdr);
            has_subpel = av1_imin(bw4, bh4) == 1 || hdr.gmv[b.ref_i[0]].wm_type == AV1_WM_TRANSLATION;
            return;
        }
        has_subpel = true;
        if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_refmv_mode[((ctx >> 4) & 15) * 2..]) != 0 {
            b.inter_mode = AV1_NEARMV;
            b.drl_idx = av1_decode_drl(ts, src, mvstack, 1, nmvs);
        } else {
            b.inter_mode = AV1_NEARESTMV;
            b.drl_idx = 0;
        }
        b.mv0 = mvstack[b.drl_idx].mv0;
        if b.drl_idx < 2 { av1_mv_fix_prec(hdr.hp, hdr.force_integer_mv, b.mv0); }
        return;
    }
    has_subpel = true;
    b.inter_mode = AV1_NEWMV;
    b.drl_idx = av1_decode_drl(ts, src, mvstack, 0, nmvs);
    b.mv0 = mvstack[b.drl_idx].mv0;
    if nmvs <= 1 { av1_mv_fix_prec(hdr.hp, hdr.force_integer_mv, b.mv0); }
    av1_read_mv_residual(ts, src, b.mv0, !hdr.force_integer_mv, hdr.hp && !hdr.force_integer_mv);
}

fn av1_decode_inter_ii(ts: Av1TileState&, seq: const Av1SequenceHeader&, src: const u8[:], b: Av1Block&, bs: i32) {
    let ii_grp: i64 = AV1_YMODE_SIZE_CTX[bs] - 1;
    if !seq.inter_intra || ((AV1_II_ALLOWED_MASK >> (bs as! u32)) & 1) == 0 {
        b.ii_type = AV1_II_NONE;
        return;
    }
    if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_interintra[ii_grp * 2..]) == 0 {
        b.ii_type = AV1_II_NONE;
        return;
    }
    b.ii_mode = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_interintra_mode[ii_grp * 4..], 3);
    let wc: i64 = AV1_WEDGE_CTX_LUT[bs];
    b.ii_type = AV1_II_BLEND + av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_interintra_wedge[wc * 2..]);
    if b.ii_type == AV1_II_WEDGE { b.wedge_idx = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_wedge_idx[wc * 16..], 15); }
}

fn av1_decode_inter_ii_and_mm(
    w:          Av1TileWork&,
    ts:         Av1TileState&,
    rf:         const Av1RefMvFrame&,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    src:        const u8[:],
    b:          Av1Block&,
    a_ctx:      const Av1BlockCtx&,
    bs:         i32,
    bx4:        i32,
    by4:        i32,
    bw4:        i32,
    bh4:        i32,
    w4:         i32,
    h4:         i32,
    intra_ef:   i32,
    have_t:     bool,
    have_l:     bool,
    has_subpel: bool&,
) {
    av1_decode_inter_ii(ts, seq, src, b, bs);
    if !hdr.switchable_motion_mode || b.ii_type != AV1_II_NONE || av1_imin(bw4, bh4) < 2 {
        b.motion_mode = AV1_MM_TRANSLATION;
        return;
    }
    let not_gmv_warp = !(!hdr.force_integer_mv && b.inter_mode == AV1_GLOBALMV && hdr.gmv[b.ref_i[0]].wm_type > AV1_WM_TRANSLATION);
    let has_nb = (have_l && av1_findoddzero(w.l_ctx.intra[..], by4 + 1, h4 >> 1)) ||
                 (have_t && av1_findoddzero(a_ctx.intra[..], bx4 + 1, w4 >> 1));
    if !not_gmv_warp || !has_nb {
        b.motion_mode = AV1_MM_TRANSLATION;
        return;
    }
    var mask: u64[2] = [0; 2];
    av1_find_matching_ref(w, ts, rf, intra_ef, bw4, bh4, w4, h4, have_l, have_t, b.ref_i[0], mask[..]);
    let allow_warp = w.ref_scale_x[b.ref_i[0]] == 0 && !hdr.force_integer_mv && hdr.warp_motion && (mask[0] | mask[1]) != 0;
    b.motion_mode = if allow_warp {
        av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_motion_mode[bs * 4..], 2)
    } else {
        av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_obmc[bs * 2..])
    };
    if b.motion_mode == AV1_MM_WARP {
        has_subpel = false;
        av1_derive_warpmv(w, rf, bw4, bh4, mask[..], b.mv0);
    }
}

fn av1_decode_single_inter(
    w:          Av1TileWork&,
    ts:         Av1TileState&,
    rf:         const Av1RefMvFrame&,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    src:        const u8[:],
    b:          Av1Block&,
    a_ctx:      const Av1BlockCtx&,
    bs:         i32,
    bx4:        i32,
    by4:        i32,
    bw4:        i32,
    bh4:        i32,
    w4:         i32,
    h4:         i32,
    intra_ef:   i32,
    have_t:     bool,
    have_l:     bool,
    has_subpel: bool&,
) {
    b.comp_type = AV1_COMP_INTER_NONE;
    av1_decode_single_ref(ts, hdr, src, b, a_ctx, w.l_ctx, by4, bx4, have_t, have_l);
    b.ref_i[1] = -1;
    var mvstack: Av1RefMvCand[8] = [Av1RefMvCand {}; 8];
    var nmvs:    i32             = 0;
    var ctx:     i32             = 0;
    av1_refmvs_find(rf, w.rt, hdr, mvstack[..], nmvs, ctx, b.ref_i[0] + 1, -1, bs, (intra_ef & AV1_EDGE_I444_TR) != 0, w.by, w.bx);
    av1_decode_single_mv(w, ts, hdr, src, b, mvstack[..], nmvs, ctx, bw4, bh4, has_subpel);
    av1_decode_inter_ii_and_mm(w, ts, rf, seq, hdr, src, b, a_ctx, bs, bx4, by4, bw4, bh4, w4, h4, intra_ef, have_t, have_l, has_subpel);
}

inline fn av1_read_inter_filter(
    ts:         Av1TileState&,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    src:        const u8[:],
    b:          const Av1Block&,
    a_ctx:      const Av1BlockCtx&,
    l_ctx:      const Av1BlockCtx&,
    bx4:        i32,
    by4:        i32,
    has_subpel: bool,
) -> i32 {
    if hdr.subpel_filter_mode != AV1_FILTER_SWITCHABLE {
        return (hdr.subpel_filter_mode << 8) | hdr.subpel_filter_mode;
    }
    if !has_subpel { return (AV1_FILTER_8TAP_REGULAR << 8) | AV1_FILTER_8TAP_REGULAR; }
    let comp: i32 = if b.comp_type != AV1_COMP_INTER_NONE { 1 } else { 0 };
    let c1 = av1_ctx_filter(a_ctx, l_ctx, comp, 0, b.ref_i[0], by4, bx4);
    let f0 = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_filter[c1 * 4..], 2);
    if !seq.dual_filter { return (f0 << 8) | f0; }
    let c2 = av1_ctx_filter(a_ctx, l_ctx, comp, 1, b.ref_i[0], by4, bx4);
    let f1 = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_filter[(8 + c2) * 4..], 2);
    return (f1 << 8) | f0;
}

fn av1_update_inter_side(
    edge:     Av1BlockCtx&,
    pal_uv:   u8[:],
    pal_off:  i64,
    off:      i32,
    sz4:      i32,
    tx_lsz:   i8,
    b:        const Av1Block&,
    f0:       u8,
    f1:       u8,
    seg_pred: u8,
) {
    let o:   i64 = off;
    let cnt: i64 = sz4;
    if cnt <= 0 { return; }
    let po = pal_off + o;
    // Defense(EdgeBlockCap): cap off + cnt at 32 and verify pal_uv slice length before filling superblock edge arrays.
    // Cost: removing overflows the 32-slot edge arrays or pal_uv during inter updates.
    guard o >= 0 && o + cnt <= 32 && po >= 0 && po <= pal_uv.len else { return; }
    let puv = pal_uv[po..];
    guard cnt <= puv.len else { return; }
    let sm: u8 = if b.skip_mode { 1 } else { 0 };
    let sk: u8 = if b.skip { 1 } else { 0 };
    let ct = b.comp_type as! u8;
    let md = b.inter_mode as! u8;
    let r0 = b.ref_i[0] as! i8;
    let r1 = b.ref_i[1] as! i8;
    let end = o + cnt;
    fill(edge.seg_pred[o..end], seg_pred);
    fill(edge.skip_mode[o..end], sm);
    fill(edge.intra[o..end], 0);
    fill(edge.skip[o..end], sk);
    fill(edge.pal_sz[o..end], 0);
    fill(puv[0..cnt], 0);
    fill(edge.tx_intra[o..end], tx_lsz);
    fill(edge.comp_type[o..end], ct);
    fill(edge.filter[o..end], f0);
    fill(edge.filter[(32 + o)..(32 + end)], f1);
    fill(edge.mode[o..end], md);
    fill(edge.ref_i[o..end], r0);
    fill(edge.ref_i[(32 + o)..(32 + end)], r1);
}

fn av1_read_inter_is_comp(
    w:      const Av1TileWork&,
    ts:     Av1TileState&,
    hdr:    const Av1FrameHeader&,
    src:    const u8[:],
    b:      const Av1Block&,
    a_idx:  i64,
    bx4:    i32,
    by4:    i32,
    bw4:    i32,
    bh4:    i32,
    have_t: bool,
    have_l: bool,
) -> bool {
    if b.skip_mode { return true; }
    let sd = hdr.seg.seg_data.d[b.seg_id];
    let seg_clear = !hdr.seg.enabled || (sd.ref_frame == -1 && !sd.globalmv && !sd.skip);
    if !seg_clear || !hdr.switchable_comp_refs || av1_imin(bw4, bh4) <= 1 { return false; }
    let cctx = av1_ctx_comp(w.a_ctx[a_idx], w.l_ctx, by4, bx4, have_t, have_l);
    let res = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_comp[cctx * 2..]) != 0;
    return res;
}

fn av1_finish_inter_block(
    w:          Av1TileWork&,
    ts:         const Av1TileState&,
    rf:         Av1RefMvFrame&,
    hdr:        const Av1FrameHeader&,
    b:          const Av1Block&,
    a_idx:      i64,
    lf_idx:     i64,
    bs:         i32,
    bx4:        i32,
    by4:        i32,
    bw4:        i32,
    bh4:        i32,
    f0:         i32,
    f1:         i32,
    is_comp:    bool,
    seg_pred:   i32,
    has_chroma: bool,
    has_lf_uv:  bool,
) {
    let lv = if ts.use_frame_lf { w.lflvl_frame[..] } else { ts.lflvl_sb[..] };
    let is_g = b.inter_mode == (if is_comp { AV1_GLOBALMV_GLOBALMV } else { AV1_GLOBALMV });
    let ll = hdr.seg.enabled && hdr.seg.lossless[b.seg_id];
    av1_create_lf_mask_inter_buf(
        w.lf_masks[lf_idx], w.txa_buf[..], w.lf_level[..], w.b4_stride, lv, b.seg_id, b.ref_i[0] + 1, if !is_g { 1 } else { 0 },
        w.bx, w.by, w.bw, w.bh, bw4, bh4, b.skip, if ll { 0 } else { b.max_ytx }, b.tx_split0, b.tx_split1,
        if ll { 0 } else { b.uvtx }, w.ss_hor, w.ss_ver, has_lf_uv,
        w.a_ctx[a_idx].tx_lpf_y[bx4..], w.l_ctx.tx_lpf_y[by4..], w.a_ctx[a_idx].tx_lpf_uv[(bx4 >> w.ss_hor)..], w.l_ctx.tx_lpf_uv[(by4 >> w.ss_ver)..],
    );
    if is_comp { av1_splat_tworef_mv(w, rf, bs, b, bw4, bh4); } else { av1_splat_oneref_mv(w, rf, bs, b, bw4, bh4); }
    av1_update_inter_side(w.a_ctx[a_idx], w.pal_sz_uv[..], 0, bx4, bw4, AV1_BLOCK_DIMS[bs * 4 + 2] as! i8, b, f0 as! u8, f1 as! u8, seg_pred as! u8);
    av1_update_inter_side(w.l_ctx, w.pal_sz_uv[..], 32, by4, bh4, AV1_BLOCK_DIMS[bs * 4 + 3] as! i8, b, f0 as! u8, f1 as! u8, seg_pred as! u8);
    if has_chroma {
        av1_fill_u8(w.a_ctx[a_idx].uvmode[..], bx4 >> w.ss_hor, (bw4 + w.ss_hor) >> w.ss_hor, AV1_DC_PRED as! u8);
        av1_fill_u8(w.l_ctx.uvmode[..], by4 >> w.ss_ver, (bh4 + w.ss_ver) >> w.ss_ver, AV1_DC_PRED as! u8);
    }
}

fn av1_decode_inter_block(
    w:          Av1TileWork&,
    ts:         Av1TileState&,
    rf:         Av1RefMvFrame&,
    wm:         const Av1WedgeMaster&,
    seq:        const Av1SequenceHeader&,
    hdr:        const Av1FrameHeader&,
    refs:       const Av1RefMeta[:],
    src:        const u8[:],
    b:          Av1Block&,
    a_idx:      i64,
    lf_idx:     i64,
    bs:         i32,
    bx4:        i32,
    by4:        i32,
    w4:         i32,
    h4:         i32,
    bw4:        i32,
    bh4:        i32,
    intra_ef:   i32,
    seg_pred:   i32,
    have_t:     bool,
    have_l:     bool,
    has_chroma: bool,
    has_lf_uv:  bool,
) {
    let is_comp = av1_read_inter_is_comp(w, ts, hdr, src, b, a_idx, bx4, by4, bw4, bh4, have_t, have_l);
    var has_subpel = false;
    if is_comp {
        av1_decode_comp_block(w, ts, rf, seq, hdr, src, b, w.a_ctx[a_idx], bs, bx4, by4, bw4, bh4, intra_ef, have_t, have_l, has_subpel);
    } else {
        av1_decode_single_inter(w, ts, rf, seq, hdr, src, b, w.a_ctx[a_idx], bs, bx4, by4, bw4, bh4, w4, h4, intra_ef, have_t, have_l, has_subpel);
    }
    let pf = av1_read_inter_filter(ts, seq, hdr, src, b, w.a_ctx[a_idx], w.l_ctx, bx4, by4, has_subpel);
    let f0 = pf & 0xff;
    let f1 = pf >> 8;
    b.filter2d = AV1_FILTER_2D[f1 * 4 + f0];
    av1_read_vartx_tree(w, ts, hdr, src, b, a_idx, bs, bx4, by4);
    av1_recon_b_inter(w, ts, rf, wm, hdr, refs, src, b, w.a_ctx[a_idx], bs);
    av1_finish_inter_block(w, ts, rf, hdr, b, a_idx, lf_idx, bs, bx4, by4, bw4, bh4, f0, f1, is_comp, seg_pred, has_chroma, has_lf_uv);
}

fn av1_update_segmap(w: Av1TileWork&, bw4: i32, bh4: i32, seg_id: u8) {
    var row_off = w.by * w.b4_stride + w.bx;
    for _ in 0..bh4 {
        for x in 0..bw4 { w.cur_seg[row_off + x] = seg_id; }
        row_off += w.b4_stride;
    }
}

fn av1_decode_b_intra_flag(
    ts:       Av1TileState&,
    hdr:      const Av1FrameHeader&,
    src:      const u8[:],
    b:        const Av1Block&,
    a_ctx:    const Av1BlockCtx&,
    l_ctx:    const Av1BlockCtx&,
    bx4:      i32,
    by4:      i32,
    is_inter: bool,
    have_t:   bool,
    have_l:   bool,
) -> bool {
    if b.skip_mode { return false; }
    if is_inter {
        if hdr.seg.enabled && (hdr.seg.seg_data.d[b.seg_id].ref_frame >= 0 || hdr.seg.seg_data.d[b.seg_id].globalmv) {
            return hdr.seg.seg_data.d[b.seg_id].ref_frame == 0;
        }
        let ictx = av1_ctx_intra(a_ctx, l_ctx, by4, bx4, have_t, have_l);
        return av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_intra[ictx * 2..]) == 0;
    }
    if hdr.allow_intrabc { return av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_intrabc[..]) == 0; }
    return true;
}

fn av1_decode_b_skip_flags(
    w:     const Av1TileWork&,
    ts:    Av1TileState&,
    hdr:   const Av1FrameHeader&,
    src:   const u8[:],
    b:     Av1Block&,
    a_ctx: const Av1BlockCtx&,
    bx4:   i32,
    by4:   i32,
    bw4:   i32,
    bh4:   i32,
) {
    let sd = hdr.seg.seg_data.d[b.seg_id];
    let seg_clear = !hdr.seg.enabled || (sd.ref_frame == -1 && !sd.globalmv && !sd.skip);
    if seg_clear && hdr.skip_mode_enabled && av1_imin(bw4, bh4) > 1 {
        let smctx: i64 = (a_ctx.skip_mode[bx4] as! i64) + w.l_ctx.skip_mode[by4];
        b.skip_mode = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_skip_mode[smctx * 2..]) != 0;
    }
    if b.skip_mode || (hdr.seg.enabled && sd.skip) {
        b.skip = true;
    } else {
        let sctx: i64 = (a_ctx.skip[bx4] as! i64) + w.l_ctx.skip[by4];
        b.skip = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_skip[sctx * 2..]) != 0;
    }
}

fn av1_decode_b_hdr(
    w:        Av1TileWork&,
    ts:       Av1TileState&,
    seq:      const Av1SequenceHeader&,
    hdr:      const Av1FrameHeader&,
    src:      const u8[:],
    b:        Av1Block&,
    a_ctx:    const Av1BlockCtx&,
    lf_idx:   i64,
    bs:       i32,
    bx4:      i32,
    by4:      i32,
    w4:       i32,
    h4:       i32,
    bw4:      i32,
    bh4:      i32,
    have_t:   bool,
    have_l:   bool,
    seg_pred: i32&,
) -> bool {
    var seg_err = false;
    if hdr.seg.enabled && (!hdr.seg.update_map || hdr.seg.seg_data.preskip) {
        b.seg_id = av1_read_seg_id(w, ts, hdr, src, a_ctx, bx4, by4, w4, h4, have_t, have_l, !hdr.seg.update_map, seg_pred, seg_err);
        if seg_err { return true; }
    }
    av1_decode_b_skip_flags(w, ts, hdr, src, b, a_ctx, bx4, by4, bw4, bh4);
    if hdr.seg.enabled && hdr.seg.update_map && !hdr.seg.seg_data.preskip {
        b.seg_id = av1_read_seg_id(w, ts, hdr, src, a_ctx, bx4, by4, w4, h4, have_t, have_l, b.skip, seg_pred, seg_err);
        if seg_err { return true; }
    }
    if !b.skip { av1_read_cdef_idx(w, ts, seq, hdr, src, lf_idx, bw4, bh4); }
    av1_read_delta_q_lf(w, ts, seq, hdr, src, bs, b.skip);
    return false;
}

fn av1_decode_b(
    w:        Av1TileWork&,
    ts:       Av1TileState&,
    rf:       Av1RefMvFrame&,
    wm:       const Av1WedgeMaster&,
    seq:      const Av1SequenceHeader&,
    hdr:      const Av1FrameHeader&,
    refs:     const Av1RefMeta[:],
    src:      const u8[:],
    a_idx:    i64,
    lf_idx:   i64,
    bl:       i32,
    bs:       i32,
    bp:       i32,
    intra_ef: i32,
) -> bool {
    var b = Av1Block { bl: bl, bs: bs, bp: bp };
    let bx4 = w.bx & 31;
    let by4 = w.by & 31;
    let bw4: i32 = AV1_BLOCK_DIMS[bs * 4];
    let bh4: i32 = AV1_BLOCK_DIMS[bs * 4 + 1];
    let w4 = av1_imin(bw4, w.bw - w.bx);
    let h4 = av1_imin(bh4, w.bh - w.by);
    let have_t = w.by > ts.row_start;
    let have_l = w.bx > ts.col_start;
    let has_chroma = w.has_chroma && (bw4 > w.ss_hor || (w.bx & 1) != 0) && (bh4 > w.ss_ver || (w.by & 1) != 0);
    let has_lf_uv = has_chroma && (hdr.lf.level_u != 0 || hdr.lf.level_v != 0);
    var seg_pred: i32 = 0;
    if av1_decode_b_hdr(w, ts, seq, hdr, src, b, w.a_ctx[a_idx], lf_idx, bs, bx4, by4, w4, h4, bw4, bh4, have_t, have_l, seg_pred) { return true; }
    let is_inter = hdr.frame_type == AV1_FRAME_INTER || hdr.frame_type == AV1_FRAME_SWITCH;
    b.intra = av1_decode_b_intra_flag(ts, hdr, src, b, w.a_ctx[a_idx], w.l_ctx, bx4, by4, is_inter, have_t, have_l);
    if b.intra {
        av1_decode_intra_block(w, ts, rf, seq, hdr, src, b, w.a_ctx[a_idx], lf_idx, bs, bx4, by4, w4, h4, bw4, bh4, intra_ef, seg_pred, has_chroma, has_lf_uv);
    } else if !is_inter {
        if av1_decode_intrabc_block(w, ts, rf, wm, seq, hdr, refs, src, b, a_idx, bs, bx4, by4, bw4, bh4, intra_ef, seg_pred, has_chroma) { return true; }
    } else {
        av1_decode_inter_block(w, ts, rf, wm, seq, hdr, refs, src, b, a_idx, lf_idx, bs, bx4, by4, w4, h4, bw4, bh4, intra_ef, seg_pred, have_t, have_l, has_chroma, has_lf_uv);
    }
    if hdr.seg.enabled && hdr.seg.update_map { av1_update_segmap(w, bw4, bh4, b.seg_id as! u8); }
    return false;
}

fn av1_decode_sb_split8(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    rf:     Av1RefMvFrame&,
    wm:     const Av1WedgeMaster&,
    seq:    const Av1SequenceHeader&,
    hdr:    const Av1FrameHeader&,
    refs:   const Av1RefMeta[:],
    src:    const u8[:],
    a_idx:  i64,
    lf_idx: i64,
    node:   const Av1EdgeNode&,
    bl:     i32,
) -> bool {
    if av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, AV1_BS_4x4, AV1_PARTITION_SPLIT, AV1_EDGE_ALL) { return true; }
    let tl_f = w.tl_4x4_filter;
    w.bx += 1;
    if av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, AV1_BS_4x4, AV1_PARTITION_SPLIT, node.s0) { w.bx -= 1; return true; }
    w.bx -= 1; w.by += 1;
    if av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, AV1_BS_4x4, AV1_PARTITION_SPLIT, node.s1) { w.by -= 1; return true; }
    w.bx += 1; w.tl_4x4_filter = tl_f;
    let e = av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, AV1_BS_4x4, AV1_PARTITION_SPLIT, node.s2);
    w.bx -= 1; w.by -= 1;
    return e;
}

fn av1_decode_sb_t_split_first(
    w:     Av1TileWork&, ts: Av1TileState&, rf: Av1RefMvFrame&, wm: const Av1WedgeMaster&,
    seq:   const Av1SequenceHeader&, hdr: const Av1FrameHeader&, refs: const Av1RefMeta[:], src: const u8[:],
    a_idx: i64, lf_idx: i64, bl: i32, bp: i32, b0: i32, b1: i32,
    dx1:   i32, dy1: i32, dx2: i32, dy2: i32, ef1: i32, ef2: i32,
) -> bool {
    if av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b0, bp, AV1_EDGE_ALL) { return true; }
    w.bx += dx1; w.by += dy1;
    let e1 = av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b0, bp, ef1);
    w.bx -= dx1; w.by -= dy1;
    if e1 { return true; }
    w.bx += dx2; w.by += dy2;
    let e2 = av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b1, bp, ef2);
    w.bx -= dx2; w.by -= dy2;
    return e2;
}

fn av1_decode_sb_t_split_second(
    w:     Av1TileWork&, ts: Av1TileState&, rf: Av1RefMvFrame&, wm: const Av1WedgeMaster&,
    seq:   const Av1SequenceHeader&, hdr: const Av1FrameHeader&, refs: const Av1RefMeta[:], src: const u8[:],
    a_idx: i64, lf_idx: i64, bl: i32, bp: i32, b0: i32, b1: i32,
    dx1:   i32, dy1: i32, dx2: i32, dy2: i32, ef0: i32, ef1: i32,
) -> bool {
    if av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b0, bp, ef0) { return true; }
    w.bx += dx1; w.by += dy1;
    let e1 = av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b1, bp, ef1);
    if e1 { w.bx -= dx1; w.by -= dy1; return true; }
    w.bx += dx2; w.by += dy2;
    let e2 = av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b1, bp, 0);
    w.bx -= dx1 + dx2; w.by -= dy1 + dy2;
    return e2;
}

fn av1_decode_sb_t(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    rf:     Av1RefMvFrame&,
    wm:     const Av1WedgeMaster&,
    seq:    const Av1SequenceHeader&,
    hdr:    const Av1FrameHeader&,
    refs:   const Av1RefMeta[:],
    src:    const u8[:],
    a_idx:  i64,
    lf_idx: i64,
    node:   const Av1EdgeNode&,
    bl:     i32,
    bp:     i32,
    hsz:    i32,
) -> bool {
    let b0: i32 = AV1_BLOCK_SIZES[bl * 20 + bp * 2];
    let b1: i32 = AV1_BLOCK_SIZES[bl * 20 + bp * 2 + 1];
    if bp == AV1_PARTITION_T_TOP_SPLIT {
        return av1_decode_sb_t_split_first(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, bp, b0, b1, hsz, 0, 0, hsz, node.v1, node.h1);
    }
    if bp == AV1_PARTITION_T_BOTTOM_SPLIT {
        return av1_decode_sb_t_split_second(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, bp, b0, b1, 0, hsz, hsz, 0, node.h0, node.v0);
    }
    if bp == AV1_PARTITION_T_LEFT_SPLIT {
        return av1_decode_sb_t_split_first(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, bp, b0, b1, 0, hsz, hsz, 0, node.h1, node.v1);
    }
    return av1_decode_sb_t_split_second(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, bp, b0, b1, hsz, 0, 0, hsz, node.v0, node.h0);
}

fn av1_hv4_in_bounds(w: const Av1TileWork&, is_h: bool) -> bool {
    if is_h { return w.by < w.bh; }
    return w.bx < w.bw;
}

fn av1_decode_sb_hv4(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    rf:     Av1RefMvFrame&,
    wm:     const Av1WedgeMaster&,
    seq:    const Av1SequenceHeader&,
    hdr:    const Av1FrameHeader&,
    refs:   const Av1RefMeta[:],
    src:    const u8[:],
    a_idx:  i64,
    lf_idx: i64,
    node:   const Av1EdgeNode&,
    bl:     i32,
    bp:     i32,
    hsz:    i32,
) -> bool {
    let b0: i32 = AV1_BLOCK_SIZES[bl * 20 + bp * 2];
    let step = hsz >> 1;
    let is_h = bp == AV1_PARTITION_H4;
    let dx = if is_h { 0 } else { step };
    let dy = if is_h { step } else { 0 };
    let efs: i32[4] = if is_h { [node.h0, node.h4, AV1_EDGE_ALL_BL, node.h1] } else { [node.v0, node.v4, AV1_EDGE_ALL_TR, node.v1] };
    for i in 4 {
        if i == 3 && !av1_hv4_in_bounds(w, is_h) { break; }
        if av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b0, bp, efs[i]) {
            w.bx -= (i as! i32) * dx;
            w.by -= (i as! i32) * dy;
            return true;
        }
        if i < 3 { w.bx += dx; w.by += dy; }
    }
    w.bx -= 3 * dx;
    w.by -= 3 * dy;
    return false;
}

recursive fn av1_decode_sb_both(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    rf:     Av1RefMvFrame&,
    wm:     const Av1WedgeMaster&,
    seq:    const Av1SequenceHeader&,
    hdr:    const Av1FrameHeader&,
    refs:   const Av1RefMeta[:],
    src:    const u8[:],
    a_idx:  i64,
    lf_idx: i64,
    tree:   const Av1EdgeNode[:],
    node:   const Av1EdgeNode&,
    bl:     i32,
    bp:     i32,
    hsz:    i32,
) -> bool {
    let b0: i32 = AV1_BLOCK_SIZES[bl * 20 + bp * 2];
    if bp == AV1_PARTITION_NONE {
        return av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b0, bp, node.o);
    }
    if bp == AV1_PARTITION_H {
        if av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b0, bp, node.h0) { return true; }
        w.by += hsz;
        let e = av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b0, bp, node.h1);
        w.by -= hsz; return e;
    }
    if bp == AV1_PARTITION_V {
        if av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b0, bp, node.v0) { return true; }
        w.bx += hsz;
        let e = av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, b0, bp, node.v1);
        w.bx -= hsz; return e;
    }
    if bp == AV1_PARTITION_SPLIT {
        if bl == AV1_BL_8X8 { return av1_decode_sb_split8(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, node, bl); }
        return av1_decode_sb_quad(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, node, bl, hsz);
    }
    if bp >= AV1_PARTITION_H4 { return av1_decode_sb_hv4(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, node, bl, bp, hsz); }
    return av1_decode_sb_t(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, node, bl, bp, hsz);
}

recursive fn av1_decode_sb_quad(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    rf:     Av1RefMvFrame&,
    wm:     const Av1WedgeMaster&,
    seq:    const Av1SequenceHeader&,
    hdr:    const Av1FrameHeader&,
    refs:   const Av1RefMeta[:],
    src:    const u8[:],
    a_idx:  i64,
    lf_idx: i64,
    tree:   const Av1EdgeNode[:],
    node:   const Av1EdgeNode&,
    bl:     i32,
    hsz:    i32,
) -> bool {
    if av1_decode_sb(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, bl + 1, node.child[0]) { return true; }
    w.bx += hsz;
    if av1_decode_sb(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, bl + 1, node.child[1]) { w.bx -= hsz; return true; }
    w.bx -= hsz; w.by += hsz;
    if av1_decode_sb(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, bl + 1, node.child[2]) { w.by -= hsz; return true; }
    w.bx += hsz;
    let e = av1_decode_sb(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, bl + 1, node.child[3]);
    w.bx -= hsz; w.by -= hsz;
    return e;
}

recursive fn av1_decode_sb_edge(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    rf:     Av1RefMvFrame&,
    wm:     const Av1WedgeMaster&,
    seq:    const Av1SequenceHeader&,
    hdr:    const Av1FrameHeader&,
    refs:   const Av1RefMeta[:],
    src:    const u8[:],
    a_idx:  i64,
    lf_idx: i64,
    tree:   const Av1EdgeNode[:],
    node:   const Av1EdgeNode&,
    bl:     i32,
    hsz:    i32,
    p_off:  i64,
    is_h:   bool,
    bp:     i32&,
) -> bool {
    let prob = if is_h { av1_gather_top_part_prob(ts.cdf.m_partition[..], p_off, bl) }
               else { av1_gather_left_part_prob(ts.cdf.m_partition[..], p_off, bl) };
    let is_split = av1_msac_decode_bool(ts.msac, src, prob) != 0;
    let nsplit_bp = if is_h { AV1_PARTITION_H } else { AV1_PARTITION_V };
    if !is_split {
        bp = nsplit_bp;
        let bs: i32 = AV1_BLOCK_SIZES[bl * 20 + nsplit_bp * 2];
        let ef: i32 = if is_h { node.h0 } else { node.v0 };
        return av1_decode_b(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, bl, bs, nsplit_bp, ef);
    }
    bp = AV1_PARTITION_SPLIT;
    if av1_decode_sb(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, bl + 1, node.child[0]) { return true; }
    if is_h {
        w.bx += hsz;
        let e = av1_decode_sb(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, bl + 1, node.child[1]);
        w.bx -= hsz; return e;
    }
    w.by += hsz;
    let e = av1_decode_sb(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, bl + 1, node.child[2]);
    w.by -= hsz; return e;
}

recursive fn av1_decode_sb(
    w:        Av1TileWork&,
    ts:       Av1TileState&,
    rf:       Av1RefMvFrame&,
    wm:       const Av1WedgeMaster&,
    seq:      const Av1SequenceHeader&,
    hdr:      const Av1FrameHeader&,
    refs:     const Av1RefMeta[:],
    src:      const u8[:],
    a_idx:    i64,
    lf_idx:   i64,
    tree:     const Av1EdgeNode[:],
    bl:       i32,
    node_idx: i16,
) -> bool {
    let node = tree[node_idx];
    let hsz: i32 = 16 >> (bl as! u32);
    let have_h = w.bw > w.bx + hsz;
    let have_v = w.bh > w.by + hsz;
    if !have_h && !have_v {
        return av1_decode_sb(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, bl + 1, node.child[0]);
    }
    let bx8 = (w.bx & 31) >> 1;
    let by8 = (w.by & 31) >> 1;
    let pctx = av1_ctx_partition(w.a_ctx[a_idx], w.l_ctx, bl, by8, bx8);
    let p_off: i64 = (bl as! i64) * 64 + pctx * 16;
    var bp: i32 = AV1_PARTITION_NONE;
    if have_h && have_v {
        bp = av1_msac_decode_symbol_adapt(ts.msac, src, ts.cdf.m_partition[p_off..], AV1_PART_TYPE_COUNT[bl]);
        if av1_decode_sb_both(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, node, bl, bp, hsz) { return true; }
    } else if av1_decode_sb_edge(w, ts, rf, wm, seq, hdr, refs, src, a_idx, lf_idx, tree, node, bl, hsz, p_off, have_h, bp) {
        return true;
    }
    if bp != AV1_PARTITION_SPLIT || bl == AV1_BL_8X8 {
        av1_fill_u8(w.a_ctx[a_idx].partition[..], bx8, hsz, AV1_AL_PART_CTX[bl * 10 + bp]);
        av1_fill_u8(w.l_ctx.partition[..], by8, hsz, AV1_AL_PART_CTX[50 + bl * 10 + bp]);
    }
    return false;
}

fn av1_read_lr_wiener_taps(taps: i8[:], ref_taps: const i8[:], ts: Av1TileState&, src: const u8[:], p: i64) {
    taps[0] = (if p != 0 { 0 } else { av1_msac_decode_subexp(ts.msac, src, ref_taps[0] + 5, 16, 1) - 5 }) as! i8;
    taps[1] = (av1_msac_decode_subexp(ts.msac, src, ref_taps[1] + 23, 32, 2) - 23) as! i8;
    taps[2] = (av1_msac_decode_subexp(ts.msac, src, ref_taps[2] + 17, 64, 3) - 17) as! i8;
}

fn av1_read_lr_sgrproj(lr: Av1LrUnit&, lr_ref: Av1LrUnit&, ts: Av1TileState&, src: const u8[:]) {
    let idx = av1_msac_decode_bools(ts.msac, src, 4);
    lr.rest_type = (AV1_RESTORATION_SGRPROJ + idx) as! u8;
    let s0 = AV1_SGR_PARAMS[idx * 2] != 0;
    let s1 = AV1_SGR_PARAMS[idx * 2 + 1] != 0;
    lr.sgr_weights[0] = (if s0 { av1_msac_decode_subexp(ts.msac, src, lr_ref.sgr_weights[0] + 96, 128, 4) - 96 } else { 0 }) as! i8;
    lr.sgr_weights[1] = (if s1 { av1_msac_decode_subexp(ts.msac, src, lr_ref.sgr_weights[1] + 32, 128, 4) - 32 } else { 95 }) as! i8;
    lr.filter_v = lr_ref.filter_v;
    lr.filter_h = lr_ref.filter_h;
    lr_ref = lr;
}

fn av1_read_lr_info(lr: Av1LrUnit&, lr_ref: Av1LrUnit&, ts: Av1TileState&, src: const u8[:], p: i64, ftype: i32) {
    if ftype == AV1_RESTORATION_SWITCHABLE {
        let f = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_restore_switchable[..], 2);
        lr.rest_type = (f + (if f != 0 { 1 } else { 0 })) as! u8;
    } else {
        let cdf = if ftype == AV1_RESTORATION_WIENER { ts.cdf.m_restore_wiener[..] } else { ts.cdf.m_restore_sgrproj[..] };
        let on = av1_msac_decode_bool_adapt(ts.msac, src, cdf);
        lr.rest_type = (if on != 0 { ftype } else { AV1_RESTORATION_NONE }) as! u8;
    }
    if lr.rest_type == AV1_RESTORATION_WIENER {
        av1_read_lr_wiener_taps(lr.filter_v[..], lr_ref.filter_v[..], ts, src, p);
        av1_read_lr_wiener_taps(lr.filter_h[..], lr_ref.filter_h[..], ts, src, p);
        lr.sgr_weights = lr_ref.sgr_weights;
        lr_ref = lr;
        return;
    }
    if lr.rest_type == AV1_RESTORATION_SGRPROJ {
        av1_read_lr_sgrproj(lr, lr_ref, ts, src);
    }
}

fn av1_read_sb_lr_plane(w: Av1TileWork&, ts: Av1TileState&, hdr: const Av1FrameHeader&, src: const u8[:], p: i64) {
    let ss_ver = if p != 0 { w.ss_ver } else { 0 };
    let ss_hor = if p != 0 { w.ss_hor } else { 0 };
    let ulog2 = hdr.lr.unit_size[if p != 0 { 1 } else { 0 }];
    let usz: i32 = 1 << (ulog2 as! u32);
    let y = (w.by * 4) >> (ss_ver as! u32);
    let h = (hdr.height + ss_ver) >> (ss_ver as! u32);
    if (y & (usz - 1)) != 0 || (y != 0 && y + (usz >> 1) > h) { return; }
    let ftype = hdr.lr.rest_type[p];
    if hdr.width[0] != hdr.width[1] {
        let rw = (hdr.width[1] + ss_hor) >> (ss_hor as! u32);
        let n_units = av1_imax(1, (rw + (usz >> 1)) >> (ulog2 as! u32));
        let d = hdr.superres_denom;
        let rnd = usz * 8 - 1;
        let sh: u32 = (ulog2 + 3) as! u32;
        let x0 = (((4 * w.bx * d) >> (ss_hor as! u32)) + rnd) >> sh;
        let x1 = (((4 * (w.bx + w.sb_step) * d) >> (ss_hor as! u32)) + rnd) >> sh;
        for ux in x0..av1_imin(x1, n_units) {
            let px_x = ux << ((ulog2 + ss_hor) as! u32);
            let sb_idx = (w.by >> 5) * w.sr_sb128w + (px_x >> 7);
            let uidx = ((w.by & 16) >> 3) + ((px_x & 64) >> 6);
            av1_read_lr_info(w.lr_masks[sb_idx].lr[p * 4 + uidx], ts.lr_ref[p], ts, src, p, ftype);
        }
        return;
    }
    let x = (4 * w.bx) >> (ss_hor as! u32);
    let pw = (hdr.width[0] + ss_hor) >> (ss_hor as! u32);
    if (x & (usz - 1)) != 0 || (x != 0 && x + (usz >> 1) > pw) { return; }
    let sb_idx = (w.by >> 5) * w.sr_sb128w + (w.bx >> 5);
    let uidx = ((w.by & 16) >> 3) + ((w.bx & 16) >> 4);
    av1_read_lr_info(w.lr_masks[sb_idx].lr[p * 4 + uidx], ts.lr_ref[p], ts, src, p, ftype);
}

fn av1_backup_tx_lpf_right_edge(w: Av1TileWork&, hdr: const Av1FrameHeader&, tile_col: i32) {
    let align_h: i64 = (w.bh + 31) & ~31;
    let y_base = align_h * tile_col + w.by;
    let l_yoff: i64 = w.by & 16;
    for i in 0..w.sb_step { w.tx_lpf_re_y[y_base + i] = w.l_ctx.tx_lpf_y[l_yoff + i]; }
    if hdr.lf.level_u == 0 && hdr.lf.level_v == 0 { return; }
    let uv_base = (align_h >> (w.ss_ver as! u32)) * tile_col + (w.by >> (w.ss_ver as! u32));
    let l_uvoff: i64 = (w.by & 16) >> (w.ss_ver as! u32);
    let cnt = w.sb_step >> (w.ss_ver as! u32);
    for i in 0..cnt { w.tx_lpf_re_uv[uv_base + i] = w.l_ctx.tx_lpf_uv[l_uvoff + i]; }
}

fn av1_setup_tile(
    w:        const Av1TileWork&,
    ts:       Av1TileState&,
    hdr:      const Av1FrameHeader&,
    pkt:      const u8[:],
    tile_row: i32,
    tile_col: i32,
) {
    let col_sb_start = hdr.tiling.col_start_sb[tile_col];
    let col_sb_end = hdr.tiling.col_start_sb[tile_col + 1];
    let row_sb_start = hdr.tiling.row_start_sb[tile_row];
    let row_sb_end = hdr.tiling.row_start_sb[tile_row + 1];
    ts.cdf = w.in_cdf;
    ts.last_qidx = hdr.quant.yac;
    ts.last_dlf = [0; 4];
    ts.last_dlf_u32 = 0;
    ts.use_frame_dq = true;
    ts.use_frame_lf = true;
    av1_msac_init(ts.msac, pkt[ts.data_start..ts.data_end], hdr.disable_cdf_update);
    ts.row = tile_row;
    ts.col = tile_col;
    ts.col_start = col_sb_start << w.sb_shift;
    ts.col_end = av1_imin(col_sb_end << w.sb_shift, w.bw);
    ts.row_start = row_sb_start << w.sb_shift;
    ts.row_end = av1_imin(row_sb_end << w.sb_shift, w.bh);
    for p in 3 {
        if ((w.restore_planes >> (p as! u32)) & 1) == 0 { continue; }
        ts.lr_ref[p] = Av1LrUnit {
            rest_type:   0,
            filter_h:    [3, -7, 15],
            filter_v:    [3, -7, 15],
            sgr_weights: [-32, 31],
        };
    }
}

fn av1_init_sb_cdef(w: Av1TileWork&, seq: const Av1SequenceHeader&, lf_idx: i64) {
    if seq.sb128 {
        w.cur_sb_cdef_off = 0;
        for k in 4 { w.lf_masks[lf_idx].cdef_idx[k] = -1; }
        return;
    }
    w.cur_sb_cdef_off = ((w.bx & 16) >> 4) + ((w.by & 16) >> 3);
    w.lf_masks[lf_idx].cdef_idx[w.cur_sb_cdef_off] = -1;
}

fn av1_read_sb_lr(w: Av1TileWork&, ts: Av1TileState&, hdr: const Av1FrameHeader&, src: const u8[:]) {
    for p in 3 {
        if ((w.restore_planes >> (p as! u32)) & 1) != 0 { av1_read_sb_lr_plane(w, ts, hdr, src, p); }
    }
}

fn av1_decode_tile_sb_cols(
    w:       Av1TileWork&,
    ts:      Av1TileState&,
    rf:      Av1RefMvFrame&,
    wm:      const Av1WedgeMaster&,
    seq:     const Av1SequenceHeader&,
    hdr:     const Av1FrameHeader&,
    refs:    const Av1RefMeta[:],
    src:     const u8[:],
    tree:    const Av1EdgeNode[:],
    root_bl: i32,
    a_idx:   i64,
    lf_idx:  i64,
) -> bool {
    var cur_a = a_idx;
    var cur_lf = lf_idx;
    while w.bx < ts.col_end {
        av1_init_sb_cdef(w, seq, cur_lf);
        av1_read_sb_lr(w, ts, hdr, src);
        if av1_decode_sb(w, ts, rf, wm, seq, hdr, refs, src, cur_a, cur_lf, tree, root_bl, 0) { return true; }
        if (w.bx & 16) != 0 || seq.sb128 { cur_a += 1; cur_lf += 1; }
        w.bx += w.sb_step;
    }
    return false;
}

fn av1_decode_tile_sbrow(
    w:    Av1TileWork&,
    ts:   Av1TileState&,
    rf:   Av1RefMvFrame&,
    wm:   const Av1WedgeMaster&,
    seq:  const Av1SequenceHeader&,
    hdr:  const Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    src:  const u8[:],
) -> bool {
    let root_bl = if seq.sb128 { AV1_BL_128X128 } else { AV1_BL_64X64 };
    let tree = if seq.sb128 { w.tree128[..] } else { w.tree64[..] };
    let col_sb128_start = hdr.tiling.col_start_sb[ts.col] >> (if seq.sb128 { 0 } else { 1 });
    let is_key_or_intra = hdr.frame_type == AV1_FRAME_KEY || hdr.frame_type == AV1_FRAME_INTRA;
    let is_inter = !is_key_or_intra;
    if is_inter || hdr.allow_intrabc {
        av1_refmvs_tile_sbrow_init(rf, w.rt, ts.col_start, ts.col_end, ts.row_start, ts.row_end, w.by >> w.sb_shift);
    }
    av1_reset_block_ctx(w.l_ctx, is_key_or_intra);
    av1_fill_u8(w.pal_sz_uv[..], 32, 32, 0);
    let a_idx:  i64 = (ts.row as! i64) * w.sb128w + col_sb128_start;
    let lf_idx: i64 = (w.by >> 5) * w.sb128w + col_sb128_start;
    w.bx = ts.col_start;
    if av1_decode_tile_sb_cols(w, ts, rf, wm, seq, hdr, refs, src, tree, root_bl, a_idx, lf_idx) { return true; }
    if seq.ref_frame_mvs && hdr.refresh_frame_flags != 0 && is_inter {
        av1_refmvs_save_tmvs(rf, w.rt, ts.col_start >> 1, ts.col_end >> 1, w.by >> 1, (w.by + w.sb_step) >> 1);
    }
    av1_backup_tx_lpf_right_edge(w, hdr, ts.col);
    return ts.msac.cnt <= -15;
}

fn av1_decode_tile(
    w:    Av1TileWork&,
    ts:   Av1TileState&,
    rf:   Av1RefMvFrame&,
    wm:   const Av1WedgeMaster&,
    seq:  const Av1SequenceHeader&,
    hdr:  const Av1FrameHeader&,
    refs: const Av1RefMeta[:],
    pkt:  const u8[:],
) -> bool {
    let tile_bytes = pkt[ts.data_start..ts.data_end];
    var cur_by = ts.row_start;
    while cur_by < ts.row_end {
        w.by = cur_by;
        if hdr.use_ref_frame_mvs {
            av1_refmvs_load_tmvs(rf, ts.col_start >> 1, ts.col_end >> 1, w.by >> 1, (w.by + w.sb_step) >> 1);
        }
        let err = av1_decode_tile_sbrow(w, ts, rf, wm, seq, hdr, refs, tile_bytes);
        w.by = 0;
        if err { return true; }
        cur_by += w.sb_step;
    }
    w.by = 0;
    return false;
}
