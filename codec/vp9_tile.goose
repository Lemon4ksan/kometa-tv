// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// VP9 coefficient detokenizer, block reconstruction, and tile partition decoder.
namespace kometa_video;

extern fn ktv_vp9_fill_i32(dst: i32[:], val: i32) = "ktv_vp9_fill_i32";

extern fn ktv_vp9_mt_predict_inter_ref(
    id:         i64,
    plane:      i64,
    ref_slot:   i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    subpel_x:   i32,
    subpel_y:   i32,
    w:          i64,
    h:          i64,
    avg:        i32,
    bd:         i32,
) = "ktv_vp9_mt_predict_inter_ref";

extern fn ktv_vp9_mt_predict_inter_ref_u8(
    id:         i64,
    plane:      i64,
    ref_slot:   i64,
    ref_w:      i64,
    ref_h:      i64,
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    px0:        i64,
    py0:        i64,
    flt:        i32,
    subpel_x:   i32,
    subpel_y:   i32,
    w:          i64,
    h:          i64,
    avg:        i32,
) = "ktv_vp9_mt_predict_inter_ref_u8";

extern fn ktv_vp9_build_inter_sb_unscaled(
    mt_ctx_id:  i64,
    slot_idx:   i64,
    cur_s:      i64,
    y_cap:      i64,
    uv_cap:     i64,
    py:         u16[:],
    pu:         u16[:],
    pv:         u16[:],
    y_dstride:  i64,
    uv_dstride: i64,
    y_rstride:  i64,
    uv_rstride: i64,
    fw:         i64,
    fh:         i64,
    ssx:        i32,
    ssy:        i32,
    mi_x:       i64,
    mi_y:       i64,
    bw_px:      i64,
    bh_px:      i64,
    mv_x:       i32,
    mv_y:       i32,
    flt:        i32,
    avg:        i32,
    bd:         i32,
) = "ktv_vp9_build_inter_sb_unscaled";

extern fn ktv_vp9_build_inter_sb_unscaled_u8(
    mt_ctx_id:  i64,
    slot_idx:   i64,
    cur_s:      i64,
    y_cap:      i64,
    uv_cap:     i64,
    py:         u8[:],
    pu:         u8[:],
    pv:         u8[:],
    y_dstride:  i64,
    uv_dstride: i64,
    y_rstride:  i64,
    uv_rstride: i64,
    fw:         i64,
    fh:         i64,
    ssx:        i32,
    ssy:        i32,
    mi_x:       i64,
    mi_y:       i64,
    bw_px:      i64,
    bh_px:      i64,
    mv_x:       i32,
    mv_y:       i32,
    flt:        i32,
    avg:        i32,
) = "ktv_vp9_build_inter_sb_unscaled_u8";

extern fn ktv_vp9_mt_inv_txfm_add_u8(
    id:       i64,
    tc:       i32,
    plane:    i64,
    ssx:      i32,
    ssy:      i32,
    x:        i64,
    y:        i64,
    inp:      const i32[:],
    tx_size:  i32,
    tx_type:  i32,
    lossless: i32,
    eob:      i32,
) = "ktv_vp9_mt_inv_txfm_add_u8";

extern fn ktv_vp9_mt_inv_txfm_add(
    id:       i64,
    tc:       i32,
    plane:    i64,
    ssx:      i32,
    ssy:      i32,
    x:        i64,
    y:        i64,
    inp:      const i32[:],
    tx_size:  i32,
    tx_type:  i32,
    lossless: i32,
    eob:      i32,
    bd:       i32,
) = "ktv_vp9_mt_inv_txfm_add";

extern fn ktv_vp9_mt_pred_intra_basic_u8(
    id:        i64,
    tc:        i32,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    x:         i64,
    y:         i64,
    bs:        i64,
    mode:      i32,
    have_top:  i32,
    have_left: i32,
) = "ktv_vp9_mt_pred_intra_basic_u8";

extern fn ktv_vp9_mt_pred_intra_basic(
    id:        i64,
    tc:        i32,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    x:         i64,
    y:         i64,
    bs:        i64,
    mode:      i32,
    have_top:  i32,
    have_left: i32,
    bd:        i32,
) = "ktv_vp9_mt_pred_intra_basic";

extern fn ktv_vp9_mt_copy_intra_border_u8(
    id:    i64,
    tc:    i32,
    plane: i64,
    ssx:   i32,
    ssy:   i32,
    x:     i64,
    y:     i64,
    bw:    i64,
    bh:    i64,
    mode:  i32,
    flags: i32,
    dir:   i32,
    above: u8[:],
    left:  u8[:],
    blk:   u8[:],
) = "ktv_vp9_mt_copy_intra_border_u8";

extern fn ktv_vp9_mt_copy_intra_border(
    id:    i64,
    tc:    i32,
    plane: i64,
    ssx:   i32,
    ssy:   i32,
    x:     i64,
    y:     i64,
    bw:    i64,
    bh:    i64,
    mode:  i32,
    flags: i32,
    dir:   i32,
    above: u16[:],
    left:  u16[:],
    blk:   u16[:],
    bd:    i32,
) = "ktv_vp9_mt_copy_intra_border";

struct Vp9SlotMeta {
    valid:       bool = false,
    bit_depth:   i32  = 8,
    width:       i32  = 0,
    height:      i32  = 0,
    ssx:         i32  = 1,
    ssy:         i32  = 1,
    color_space: i32  = 0,
    color_range: i32  = 0,
    keyframe:    bool = false,
    mi_rows:     i32  = 0,
    mi_cols:     i32  = 0,
    y_stride:    i64  = 0,
    uv_stride:   i64  = 0,
}

const VP9_POOL_SLOTS: i64 = 10;

root struct Vp9TileWork {
    slots:        Vp9SlotMeta[10]  = [Vp9SlotMeta {}; 10],
    y_slot_cap:   i64              = 0,
    uv_slot_cap:  i64              = 0,
    y8_slot_cap:  i64              = 0,
    uv8_slot_cap: i64              = 0,
    mv_slot_cap:  i64              = 0,
    pool_y:       u16[>..]         = [],
    pool_u:       u16[>..]         = [],
    pool_v:       u16[>..]         = [],
    pool_y8:      u8[>..]          = [],
    pool_u8:      u8[>..]          = [],
    pool_v8:      u8[>..]          = [],
    pool_mv0:     u32[>..]         = [],
    pool_mv1:     u32[>..]         = [],
    pool_mv_ref:  u8[>..]          = [],
    full_coef:    u8[6336]         = [0; 6336],
    above_seg:    u8[>..]          = [],
    left_seg:     u8[8]            = [0; 8],
    above_ctx:    u8[>..]          = [],
    left_ctx:     u8[48]           = [0; 48],
    dqcoeff:      i32[1024]        = [0; 1024],
    mi_pool:      Vp9ModeInfo[>..] = [],
    mi_grid:      i32[>..]         = [],
    cur_seg:      u8[>..]          = [],
    prev_seg:     u8[>..]          = [],
    tok_cache:    u8[1024]         = [0; 1024],
    lf_masks_u16: u16[>..]         = [],
    mt_ctx_id:    i64              = -1,
    mt_tile_col:  i32              = -1,
    mt_zero_copy: bool             = false,
    zc_blk8:      u8[4096]         = [0; 4096],
    zc_blk16:     u16[4096]        = [0; 4096],
    use_simd:     i32              = -1,
}

fn vp9_resize_zero_i32(buf: i32[>..]&, n: i64, val: i32) {
    if buf.len == n {
        if simd_enabled() {
            ktv_vp9_fill_i32(buf[..], val);
            return;
        }
        for i in n { buf[i] = val; }
        return;
    }
    buf.clear();
    buf.resize(n, val);
}

fn vp9_grow_u16_pool(buf: u16[>..]&, slots: const Vp9SlotMeta[:], old_cap: i64, new_cap: i64) {
    if new_cap <= old_cap || old_cap < 0 { return; }
    let need = VP9_POOL_SLOTS * new_cap;
    while buf.len < need { buf.push(0); }
    guard buf.len >= need && slots.len >= VP9_POOL_SLOTS else { return; }
    for step in VP9_POOL_SLOTS - 1 {
        let s: i64 = VP9_POOL_SLOTS - 1 - step;
        if !slots[s].valid || slots[s].bit_depth == 8 { continue; }
        let src0 = s * old_cap;
        let dst0 = s * new_cap;
        guard src0 >= 0 && dst0 >= 0 && src0 + old_cap <= buf.len && dst0 + old_cap <= buf.len else { continue; }
        for j in old_cap {
            let k = old_cap - 1 - j;
            buf[dst0 + k] = buf[src0 + k];
        }
    }
}

fn vp9_grow_u8_pool(buf: u8[>..]&, slots: const Vp9SlotMeta[:], old_cap: i64, new_cap: i64, is_mv: bool) {
    if new_cap <= old_cap || old_cap < 0 { return; }
    let need = VP9_POOL_SLOTS * new_cap;
    buf.resize(need, 0);
    guard buf.len >= need && slots.len >= VP9_POOL_SLOTS else { return; }
    for step in VP9_POOL_SLOTS - 1 {
        let s: i64 = VP9_POOL_SLOTS - 1 - step;
        if !slots[s].valid || (!is_mv && slots[s].bit_depth != 8) { continue; }
        let src0 = s * old_cap;
        let dst0 = s * new_cap;
        guard src0 >= 0 && dst0 >= 0 && src0 + old_cap <= buf.len && dst0 + old_cap <= buf.len else { continue; }
        for j in old_cap {
            let k = old_cap - 1 - j;
            buf[dst0 + k] = buf[src0 + k];
        }
    }
}

fn vp9_grow_u32_pool(buf: u32[>..]&, slots: const Vp9SlotMeta[:], old_cap: i64, new_cap: i64) {
    if new_cap <= old_cap || old_cap < 0 { return; }
    let need = VP9_POOL_SLOTS * new_cap;
    buf.resize(need, 0);
    guard buf.len >= need && slots.len >= VP9_POOL_SLOTS else { return; }
    for step in VP9_POOL_SLOTS - 1 {
        let s: i64 = VP9_POOL_SLOTS - 1 - step;
        if !slots[s].valid { continue; }
        let src0 = s * old_cap;
        let dst0 = s * new_cap;
        guard src0 >= 0 && dst0 >= 0 && src0 + old_cap <= buf.len && dst0 + old_cap <= buf.len else { continue; }
        for j in old_cap {
            let k = old_cap - 1 - j;
            buf[dst0 + k] = buf[src0 + k];
        }
    }
}

fn vp9_alloc_slot_zero(
    w:       Vp9TileWork&,
    slot:    i64,
    hdr:     const Vp9FrameHeader&,
    ys:      i64,
    uvs:     i64,
    ch:      i64,
    y_need:  i64,
    uv_need: i64,
) {
    let yo = slot * w.y_slot_cap;
    let uvo = slot * w.uv_slot_cap;
    guard slot >= 0 && slot < VP9_POOL_SLOTS && y_need >= 0 && uv_need >= 0 else { return; }
    guard yo >= 0 && yo + y_need <= w.pool_y.len else { return; }
    guard uvo >= 0 && uvo + uv_need <= w.pool_u.len && uvo + uv_need <= w.pool_v.len else { return; }
    let same_fmt = w.slots[slot].valid && w.slots[slot].bit_depth == hdr.bit_depth &&
        w.slots[slot].width == hdr.width && w.slots[slot].height == hdr.height &&
        w.slots[slot].ssx == hdr.subsampling_x && w.slots[slot].ssy == hdr.subsampling_y;
    if !same_fmt {
        simd_zero_u16(w.pool_y[yo..yo + y_need]);
        simd_zero_u16(w.pool_u[uvo..uvo + uv_need]);
        simd_zero_u16(w.pool_v[uvo..uvo + uv_need]);
        return;
    }
    let y_used = hdr.height * ys;
    let uv_used = ch * uvs;
    if y_used >= 0 && y_used < y_need { simd_zero_u16(w.pool_y[yo + y_used..yo + y_need]); }
    if uv_used >= 0 && uv_used < uv_need {
        simd_zero_u16(w.pool_u[uvo + uv_used..uvo + uv_need]);
        simd_zero_u16(w.pool_v[uvo + uv_used..uvo + uv_need]);
    }
}

fn vp9_alloc_slot_zero_u8(
    w:       Vp9TileWork&,
    slot:    i64,
    hdr:     const Vp9FrameHeader&,
    ys:      i64,
    uvs:     i64,
    ch:      i64,
    y_need:  i64,
    uv_need: i64,
) {
    let yo = slot * w.y8_slot_cap;
    let uvo = slot * w.uv8_slot_cap;
    guard slot >= 0 && slot < VP9_POOL_SLOTS && y_need >= 0 && uv_need >= 0 else { return; }
    guard yo >= 0 && yo + y_need <= w.pool_y8.len else { return; }
    guard uvo >= 0 && uvo + uv_need <= w.pool_u8.len && uvo + uv_need <= w.pool_v8.len else { return; }
    let same_fmt = w.slots[slot].valid && w.slots[slot].bit_depth == 8 &&
        w.slots[slot].width == hdr.width && w.slots[slot].height == hdr.height &&
        w.slots[slot].ssx == hdr.subsampling_x && w.slots[slot].ssy == hdr.subsampling_y;
    if !same_fmt {
        simd_zero_u8(w.pool_y8[yo..yo + y_need]);
        simd_zero_u8(w.pool_u8[uvo..uvo + uv_need]);
        simd_zero_u8(w.pool_v8[uvo..uvo + uv_need]);
        return;
    }
    let y_used = hdr.height * ys;
    let uv_used = ch * uvs;
    if y_used >= 0 && y_used < y_need { simd_zero_u8(w.pool_y8[yo + y_used..yo + y_need]); }
    if uv_used >= 0 && uv_used < uv_need {
        simd_zero_u8(w.pool_u8[uvo + uv_used..uvo + uv_need]);
        simd_zero_u8(w.pool_v8[uvo + uv_used..uvo + uv_need]);
    }
}

fn vp9_alloc_slot_grow(w: Vp9TileWork&, bd: i32, y_need: i64, uv_need: i64, mv_need: i64) {
    if bd == 8 {
        if y_need > w.y8_slot_cap {
            vp9_grow_u8_pool(w.pool_y8, w.slots[..], w.y8_slot_cap, y_need, false);
            w.y8_slot_cap = y_need;
        }
        if uv_need > w.uv8_slot_cap {
            vp9_grow_u8_pool(w.pool_u8, w.slots[..], w.uv8_slot_cap, uv_need, false);
            vp9_grow_u8_pool(w.pool_v8, w.slots[..], w.uv8_slot_cap, uv_need, false);
            w.uv8_slot_cap = uv_need;
        }
    } else {
        if y_need > w.y_slot_cap {
            vp9_grow_u16_pool(w.pool_y, w.slots[..], w.y_slot_cap, y_need);
            w.y_slot_cap = y_need;
        }
        if uv_need > w.uv_slot_cap {
            vp9_grow_u16_pool(w.pool_u, w.slots[..], w.uv_slot_cap, uv_need);
            vp9_grow_u16_pool(w.pool_v, w.slots[..], w.uv_slot_cap, uv_need);
            w.uv_slot_cap = uv_need;
        }
    }
    if mv_need > w.mv_slot_cap {
        vp9_grow_u32_pool(w.pool_mv0, w.slots[..], w.mv_slot_cap, mv_need);
        vp9_grow_u32_pool(w.pool_mv1, w.slots[..], w.mv_slot_cap, mv_need);
        vp9_grow_u8_pool(w.pool_mv_ref, w.slots[..], w.mv_slot_cap, mv_need, true);
        w.mv_slot_cap = mv_need;
    }
}

fn vp9_alloc_slot(w: Vp9TileWork&, slot: i64, hdr: const Vp9FrameHeader&) {
    guard slot >= 0 && slot < VP9_POOL_SLOTS else { return; }
    let cw: i64 = (hdr.width + hdr.subsampling_x) >> hdr.subsampling_x;
    let ch: i64 = (hdr.height + hdr.subsampling_y) >> hdr.subsampling_y;
    let ys = align64(hdr.width);
    let uvs = align64(cw);
    let y_need = ys * align64(hdr.height);
    let uv_need = uvs * align64(ch);
    let mv_need: i64 = hdr.mi_rows * hdr.mi_cols;

    vp9_alloc_slot_grow(w, hdr.bit_depth, y_need, uv_need, mv_need);

    if hdr.bit_depth == 8 {
        vp9_alloc_slot_zero_u8(w, slot, hdr, ys, uvs, ch, y_need, uv_need);
    } else {
        vp9_alloc_slot_zero(w, slot, hdr, ys, uvs, ch, y_need, uv_need);
    }
    let mvo = slot * w.mv_slot_cap;
    if (!w.slots[slot].valid || hdr.frame_type == VP9_KEY_FRAME || hdr.intra_only) &&
       mv_need >= 0 && mvo >= 0 && mvo + mv_need <= w.pool_mv_ref.len {
        simd_zero_u8(w.pool_mv_ref[mvo..mvo + mv_need]);
    }

    w.slots[slot] = Vp9SlotMeta {
        valid:       true,
        bit_depth:   hdr.bit_depth,
        width:       hdr.width,
        height:      hdr.height,
        ssx:         hdr.subsampling_x,
        ssy:         hdr.subsampling_y,
        color_space: hdr.color_space,
        color_range: hdr.color_range,
        keyframe:    hdr.frame_type == VP9_KEY_FRAME,
        mi_rows:     hdr.mi_rows,
        mi_cols:     hdr.mi_cols,
        y_stride:    ys,
        uv_stride:   uvs,
    };
}

fn vp9_build_full_coef_probs(fc: const Vp9FrameContext&, full: u8[:]) {
    for m in 576 {
        vp9_model_to_full_probs(fc.coef_probs[..], m * 3, full[m * 11..m * 11 + 11]);
    }
}

checkfree inline fn vp9_plane_ssx(plane: i64, ssx: i32) -> i32 {
    return if plane == 0 { 0 } else { ssx };
}

checkfree inline fn vp9_plane_ssy(plane: i64, ssy: i32) -> i32 {
    return if plane == 0 { 0 } else { ssy };
}

inline fn vp9_tx_type_for_block(
    hdr:   const Vp9FrameHeader&,
    mi:    const Vp9ModeInfo&,
    plane: i64,
    mode:  i32,
) -> i32 {
    if plane != 0 || hdr.lossless || mi.tx_size == VP9_TX_32X32 || vp9_is_inter_mi(mi) {
        return VP9_DCT_DCT;
    }
    guard mode >= 0 && mode < 10 else { return VP9_DCT_DCT; }
    return VP9_INTRA_TX_TYPE[mode];
}

checkfree inline fn vp9_select_scan_adst(tx_size: i32, tx_type: i32) -> const i16[:] {
    if tx_size == VP9_TX_4X4 {
        if tx_type == VP9_ADST_DCT { return VP9_SCAN_4X4_ROW[..]; }
        if tx_type == VP9_DCT_ADST { return VP9_SCAN_4X4_COL[..]; }
        return VP9_SCAN_4X4_DEF[..];
    }
    if tx_size == VP9_TX_8X8 {
        if tx_type == VP9_ADST_DCT { return VP9_SCAN_8X8_ROW[..]; }
        if tx_type == VP9_DCT_ADST { return VP9_SCAN_8X8_COL[..]; }
        return VP9_SCAN_8X8_DEF[..];
    }
    if tx_size == VP9_TX_16X16 {
        if tx_type == VP9_ADST_DCT { return VP9_SCAN_16X16_ROW[..]; }
        if tx_type == VP9_DCT_ADST { return VP9_SCAN_16X16_COL[..]; }
        return VP9_SCAN_16X16_DEF[..];
    }
    return VP9_SCAN_32X32_DEF[..];
}

checkfree inline fn vp9_select_scan(tx_size: i32, tx_type: i32) -> const i16[:] {
    if tx_type == VP9_DCT_DCT {
        if tx_size == VP9_TX_4X4 { return VP9_SCAN_4X4_DEF[..]; }
        if tx_size == VP9_TX_8X8 { return VP9_SCAN_8X8_DEF[..]; }
        if tx_size == VP9_TX_16X16 { return VP9_SCAN_16X16_DEF[..]; }
        return VP9_SCAN_32X32_DEF[..];
    }
    return vp9_select_scan_adst(tx_size, tx_type);
}

checkfree inline fn vp9_select_nb_adst(tx_size: i32, tx_type: i32) -> const i16[:] {
    if tx_size == VP9_TX_4X4 {
        if tx_type == VP9_ADST_DCT { return VP9_NB_4X4_ROW[..]; }
        if tx_type == VP9_DCT_ADST { return VP9_NB_4X4_COL[..]; }
        return VP9_NB_4X4_DEF[..];
    }
    if tx_size == VP9_TX_8X8 {
        if tx_type == VP9_ADST_DCT { return VP9_NB_8X8_ROW[..]; }
        if tx_type == VP9_DCT_ADST { return VP9_NB_8X8_COL[..]; }
        return VP9_NB_8X8_DEF[..];
    }
    if tx_size == VP9_TX_16X16 {
        if tx_type == VP9_ADST_DCT { return VP9_NB_16X16_ROW[..]; }
        if tx_type == VP9_DCT_ADST { return VP9_NB_16X16_COL[..]; }
        return VP9_NB_16X16_DEF[..];
    }
    return VP9_NB_32X32_DEF[..];
}

checkfree inline fn vp9_select_nb(tx_size: i32, tx_type: i32) -> const i16[:] {
    if tx_type == VP9_DCT_DCT {
        if tx_size == VP9_TX_4X4 { return VP9_NB_4X4_DEF[..]; }
        if tx_size == VP9_TX_8X8 { return VP9_NB_8X8_DEF[..]; }
        if tx_size == VP9_TX_16X16 { return VP9_NB_16X16_DEF[..]; }
        return VP9_NB_32X32_DEF[..];
    }
    return vp9_select_nb_adst(tx_size, tx_type);
}

checkfree inline fn vp9_select_band(tx_size: i32) -> const u8[:] {
    return if tx_size == VP9_TX_4X4 { VP9_COEFBAND_4X4[..] } else { VP9_COEFBAND_8X8PLUS[..] };
}

checkfree fn vp9_read_coef_cat_rare_unp(
    r:      u32&,
    v:      u64&,
    bc:     i32&,
    pos:    i64&,
    ov:     i64&,
    src:    const u8[:],
    full:   const u8[:],
    fo:     i64,
    bd:     i32,
    tc_out: u8&,
) -> i32 {
    guard fo >= 0 && fo <= full.len - 11 else { tc_out = 4; return 5; }
    var lr = r; var lv = v; var lbc = bc; var lp = pos; var lov = ov;
    var res: i32 = 0;
    var tc:  u8  = 5;
    if read_bool_unp(lr, lv, lbc, lp, lov, src, full[fo + 6]) == 0 {
        tc = 4;
        if read_bool_unp(lr, lv, lbc, lp, lov, src, full[fo + 7]) != 0 {
            res = 7 + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP9_CAT2_PROB[..], 2);
        } else {
            res = 5 + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP9_CAT1_PROB[..], 1);
        }
        r = lr; v = lv; bc = lbc; pos = lp; ov = lov;
        tc_out = tc;
        return res;
    }
    if read_bool_unp(lr, lv, lbc, lp, lov, src, full[fo + 8]) == 0 {
        if read_bool_unp(lr, lv, lbc, lp, lov, src, full[fo + 9]) != 0 {
            res = 19 + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP9_CAT4_PROB[..], 4);
        } else {
            res = 11 + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP9_CAT3_PROB[..], 3);
        }
    } else if read_bool_unp(lr, lv, lbc, lp, lov, src, full[fo + 10]) != 0 {
        var lead: i32 = 0;
        let extra_bits = bd - 8;
        for _ in extra_bits {
            lead = (lead << 1) | read_bool_unp(lr, lv, lbc, lp, lov, src, 255);
        }
        res = 67 + ((lead << 14) | read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP9_CAT6_PROB[..], 14));
    } else {
        res = 35 + read_cat_bits_unp(lr, lv, lbc, lp, lov, src, VP9_CAT5_PROB[..], 5);
    }
    r = lr; v = lv; bc = lbc; pos = lp; ov = lov;
    tc_out = tc;
    return res;
}

checkfree fn vp9_read_coef_cat_val_unp(
    r:      u32&,
    v:      u64&,
    bc:     i32&,
    pos:    i64&,
    ov:     i64&,
    src:    const u8[:],
    full:   const u8[:],
    fo:     i64,
    bd:     i32,
    tc_out: u8&,
) -> i32 {
    guard fo >= 0 && fo <= full.len - 11 else { return 2; }
    var lr = r; var lv = v; var lbc = bc; var lp = pos; var lov = ov;
    if read_bool_unp(lr, lv, lbc, lp, lov, src, full[fo + 3]) == 0 {
        if read_bool_unp(lr, lv, lbc, lp, lov, src, full[fo + 4]) != 0 {
            tc_out = 3;
            let res = 3 + read_bool_unp(lr, lv, lbc, lp, lov, src, full[fo + 5]);
            r = lr; v = lv; bc = lbc; pos = lp; ov = lov;
            return res;
        }
        r = lr; v = lv; bc = lbc; pos = lp; ov = lov;
        tc_out = 2;
        return 2;
    }
    let res = vp9_read_coef_cat_rare_unp(lr, lv, lbc, lp, lov, src, full, fo, bd, tc_out);
    r = lr; v = lv; bc = lbc; pos = lp; ov = lov;
    return res;
}

checkfree fn vp9_read_coef_cat_val(
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
    full:      const u8[:],
    fo:        i64,
    bd:        i32,
    tc_out:    u8&,
) -> i32 {
    var pos: i64 = if (pos_ov & BOOL_POS_NEG_FLAG) != 0 { -1 } else { pos_ov & BOOL_POS_MASK };
    var ov:  i64 = (pos_ov >> 46) & 3;
    let res = vp9_read_coef_cat_val_unp(range, value, bit_count, pos, ov, src, full, fo, bd, tc_out);
    pos_ov = pack_pos_ov(pos, ov);
    return res;
}

checkfree inline fn vp9_read_nonzero_coef_nocnt(
    full:      const u8[:],
    fo:        i64,
    dqv:       i32,
    dq1:       i32,
    dq_shift:  i32,
    bd:        i32,
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
    tc_out:    u8&,
) -> i32 {
    guard fo >= 0 && fo <= full.len - 11 else { return 0; }
    tc_out = 1;
    if read_bool_local_p(range, value, bit_count, pos_ov, src, full[fo + 2]) == 0 {
        return if read_bit_fast_local_p(range, value, bit_count, pos_ov, src) != 0 { -dq1 } else { dq1 };
    }
    let val = vp9_read_coef_cat_val(range, value, bit_count, pos_ov, src, full, fo, bd, tc_out);
    let qv = if dq_shift == 0 {
        ((val as! i64) * dqv) as! i32
    } else {
        (((val as! i64) * dqv) >> dq_shift) as! i32
    };
    return if read_bit_fast_local_p(range, value, bit_count, pos_ov, src) != 0 { -qv } else { qv };
}

checkfree inline fn vp9_read_nonzero_coef_cnt(
    full:      const u8[:],
    counts:    Vp9FrameCounts&,
    eob_off:   i64,
    fo:        i64,
    dqv:       i32,
    dq1:       i32,
    dq_shift:  i32,
    bd:        i32,
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
    tc_out:    u8&,
) -> i32 {
    guard eob_off >= 0 && eob_off < 576 && fo >= 0 && fo <= full.len - 11 && counts.coef.len >= 2304 else { return 0; }
    tc_out = 1;
    if read_bool_local_p(range, value, bit_count, pos_ov, src, full[fo + 2]) == 0 {
        counts.coef[eob_off * 4 + VP9_ONE_TOKEN] += 1;
        return if read_bit_fast_local_p(range, value, bit_count, pos_ov, src) != 0 { -dq1 } else { dq1 };
    }
    counts.coef[eob_off * 4 + VP9_TWO_TOKEN] += 1;
    let val = vp9_read_coef_cat_val(range, value, bit_count, pos_ov, src, full, fo, bd, tc_out);
    let qv = if dq_shift == 0 {
        ((val as! i64) * dqv) as! i32
    } else {
        (((val as! i64) * dqv) >> dq_shift) as! i32
    };
    return if read_bit_fast_local_p(range, value, bit_count, pos_ov, src) != 0 { -qv } else { qv };
}

// Assumes `w.dqcoeff[0..max_eob]` and `w.tok_cache[0..max_eob]` start zeroed on entry;
// caller cleans dirty positions after `vp9_slot_inv_txfm_add`.
checkfree inline fn vp9_decode_coefs_dc_nocnt(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    dq_dc:     i32,
    dq_dc1:    i32,
    dq_shift:  i32,
    bd:        i32,
    base_eo:   i64,
    fo0:       i64,
    lr:        u32&,
    lv:        u64&,
    lbc:       i32&,
    lpo:       i64&,
    src:       const u8[:],
    eo_out:    i64&,
) -> i32 {
    guard full_coef.len >= 6336 && tok_cache.len >= 1024 && dqcoeff.len >= 1024 else { return 1; }
    var tc0: u8 = 1;
    let sq0 = vp9_read_nonzero_coef_nocnt(full_coef, fo0, dq_dc, dq_dc1, dq_shift, bd, lr, lv, lbc, lpo, src, tc0);
    let eo1: i64 = base_eo + 6 + tc0;
    guard eo1 >= 0 && eo1 < 576 else { return 1; }
    if read_bool_local_p(lr, lv, lbc, lpo, src, full_coef[eo1 * 11]) == 0 {
        dqcoeff[0] = sq0;
        return 1;
    }
    tok_cache[0] = tc0;
    dqcoeff[0] = sq0;
    eo_out = eo1;
    return -1;
}

checkfree inline fn vp9_next_coef_eo(
    tok_cache: const u8[:],
    nb:        const i16[:],
    band_tbl:  const u8[:],
    base_eo:   i64,
    c:         i64,
) -> i64 {
    guard tok_cache.len >= 1024 && c >= 0 && c < band_tbl.len else { return -1; }
    let nbi = c * 2;
    guard nbi >= 0 && nbi <= nb.len - 2 else { return -1; }
    let nb0 = (nb[nbi] as! i64) & 1023;
    let nb1 = (nb[nbi + 1] as! i64) & 1023;
    let ctx: i64 = (1 + tok_cache[nb0] + tok_cache[nb1]) >> 1;
    let bv:  i64 = band_tbl[c];
    let next_eo = base_eo + bv * 6 + ctx;
    return if next_eo >= 0 && next_eo < 576 { next_eo } else { -1 };
}

checkfree inline fn vp9_store_coef_nz_nocnt(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    scan:      const i16[:],
    ci:        i64,
    fo:        i64,
    dq_ac:     i32,
    dq_ac1:    i32,
    dq_shift:  i32,
    bd:        i32,
    r:         u32&,
    v:         u64&,
    b:         i32&,
    p:         i64&,
    src:       const u8[:],
) {
    guard tok_cache.len >= 1024 && dqcoeff.len >= 1024 && ci >= 0 && ci < scan.len else { return; }
    var tc: u8 = 1;
    let sq = vp9_read_nonzero_coef_nocnt(full_coef, fo, dq_ac, dq_ac1, dq_shift, bd, r, v, b, p, src, tc);
    let sc = (scan[ci] as! i64) & 1023;
    tok_cache[sc] = tc;
    dqcoeff[sc] = sq;
}

checkfree inline fn vp9_coefs_loop_ok(
    full_coef: const u8[:],
    tok_cache: const u8[:],
    dqcoeff:   const i32[:],
    scan:      const i16[:],
    nb:        const i16[:],
    band_tbl:  const u8[:],
    max_eob:   i64,
    base_eo:   i64,
    eo_in:     i64,
) -> bool {
    guard max_eob > 0 && max_eob <= 1024 && full_coef.len >= 6336 && eo_in >= 0 && eo_in < 576 else { return false; }
    guard tok_cache.len >= 1024 && dqcoeff.len >= 1024 && base_eo >= 0 && base_eo <= 540 else { return false; }
    return scan.len >= max_eob && nb.len >= 2 && nb.len >= max_eob * 2 && band_tbl.len >= max_eob;
}

checkfree inline fn vp9_next_and_eob_nocnt(
    full_coef: const u8[:],
    tok_cache: const u8[:],
    nb:        const i16[:],
    band_tbl:  const u8[:],
    base_eo:   i64,
    c:         i64,
    nz:        i32,
    r:         u32&,
    v:         u64&,
    b:         i32&,
    p:         i64&,
    src:       const u8[:],
) -> i64 {
    let next_eo = vp9_next_coef_eo(tok_cache, nb, band_tbl, base_eo, c);
    if next_eo < 0 || next_eo >= 576 || full_coef.len < 6336 { return -1; }
    if nz != 0 && read_bool_local_p(r, v, b, p, src, full_coef[next_eo * 11]) == 0 { return -1; }
    return next_eo;
}

checkfree inline fn vp9_coef_step_nocnt(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    scan:      const i16[:],
    ci:        i64,
    eo:        i64,
    dq_ac:     i32,
    dq_ac1:    i32,
    dq_shift:  i32,
    bd:        i32,
    r:         u32&,
    v:         u64&,
    b:         i32&,
    p:         i64&,
    src:       const u8[:],
) -> i32 {
    guard eo >= 0 && eo < 576 && full_coef.len >= 6336 else { return 0; }
    let fo = eo * 11;
    let nz = read_bool_local_p(r, v, b, p, src, full_coef[fo + 1]);
    if nz != 0 {
        vp9_store_coef_nz_nocnt(full_coef, tok_cache, dqcoeff, scan, ci, fo, dq_ac, dq_ac1, dq_shift, bd, r, v, b, p, src);
    }
    return nz;
}

checkfree inline fn vp9_read_nonzero_coef_nocnt_unp(
    full:     const u8[:],
    fo:       i64,
    dqv:      i32,
    dq1:      i32,
    dq_shift: i32,
    bd:       i32,
    r:        u32&,
    v:        u64&,
    bc:       i32&,
    pos:      i64&,
    ov:       i64&,
    src:      const u8[:],
    tc_out:   u8&,
) -> i32 {
    guard fo >= 0 && fo <= full.len - 11 else { return 0; }
    tc_out = 1;
    if read_bool_unp(r, v, bc, pos, ov, src, full[fo + 2]) == 0 {
        return if read_bit_fast_unp(r, v, bc, pos, ov, src) != 0 { -dq1 } else { dq1 };
    }
    let val = vp9_read_coef_cat_val_unp(r, v, bc, pos, ov, src, full, fo, bd, tc_out);
    let qv = if dq_shift == 0 {
        ((val as! i64) * dqv) as! i32
    } else {
        (((val as! i64) * dqv) >> dq_shift) as! i32
    };
    return if read_bit_fast_unp(r, v, bc, pos, ov, src) != 0 { -qv } else { qv };
}

checkfree inline fn vp9_next_coef_fo(
    tok_cache: const u8[:],
    nb:        const i16[:],
    band_tbl:  const u8[:],
    base_eo:   i64,
    c:         i64,
) -> i64 {
    guard tok_cache.len >= 1024 && c >= 0 && c < band_tbl.len else { return -1; }
    let nbi = c * 2;
    guard nbi >= 0 && nbi <= nb.len - 2 else { return -1; }
    let nb0 = (nb[nbi] as! i64) & 1023;
    let nb1 = (nb[nbi + 1] as! i64) & 1023;
    let ctx: i64 = (1 + tok_cache[nb0] + tok_cache[nb1]) >> 1;
    let bv:  i64 = band_tbl[c];
    let next_eo = base_eo + bv * 6 + ctx;
    return if next_eo >= 0 && next_eo < 576 { next_eo * 11 } else { -1 };
}

checkfree inline fn vp9_coef_step_fo_unp(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    scan:      const i16[:],
    ci:        i64,
    fo:        i64,
    dq_ac:     i32,
    dq_ac1:    i32,
    dq_shift:  i32,
    bd:        i32,
    r:         u32&,
    v:         u64&,
    bc:        i32&,
    pos:       i64&,
    ov:        i64&,
    src:       const u8[:],
) -> i32 {
    guard fo >= 0 && fo <= full_coef.len - 11 && tok_cache.len >= 1024 && dqcoeff.len >= 1024 && ci >= 0 && ci < scan.len else { return 0; }
    let nz = read_bool_unp(r, v, bc, pos, ov, src, full_coef[fo + 1]);
    if nz != 0 {
        var tc: u8 = 1;
        let sq = vp9_read_nonzero_coef_nocnt_unp(full_coef, fo, dq_ac, dq_ac1, dq_shift, bd, r, v, bc, pos, ov, src, tc);
        let sc = (scan[ci] as! i64) & 1023;
        tok_cache[sc] = tc;
        dqcoeff[sc] = sq;
    }
    return nz;
}

checkfree inline fn vp9_next_eob_fo_unp(
    full_coef: const u8[:],
    tok_cache: const u8[:],
    nb:        const i16[:],
    band_tbl:  const u8[:],
    base_eo:   i64,
    c:         i64,
    nz:        i32,
    r:         u32&,
    v:         u64&,
    bc:        i32&,
    pos:       i64&,
    ov:        i64&,
    src:       const u8[:],
) -> i64 {
    let next_fo = vp9_next_coef_fo(tok_cache, nb, band_tbl, base_eo, c);
    if next_fo < 0 || next_fo > full_coef.len - 11 { return -1; }
    if nz != 0 && read_bool_unp(r, v, bc, pos, ov, src, full_coef[next_fo]) == 0 { return -1; }
    return next_fo;
}

checkfree fn vp9_decode_coefs_loop_nocnt(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    tx_size:   i32,
    tx_type:   i32,
    max_eob:   i64,
    dq_ac:     i32,
    dq_ac1:    i32,
    dq_shift:  i32,
    bd:        i32,
    base_eo:   i64,
    eo_in:     i64,
    lr:        u32&,
    lv:        u64&,
    lbc:       i32&,
    lpo:       i64&,
    src:       const u8[:],
) -> i64 {
    let scan = vp9_select_scan(tx_size, tx_type);
    let nb = vp9_select_nb(tx_size, tx_type);
    let band_tbl = vp9_select_band(tx_size);
    guard vp9_coefs_loop_ok(full_coef, tok_cache, dqcoeff, scan, nb, band_tbl, max_eob, base_eo, eo_in) else { return 1; }
    var c:  i64 = 1;
    var fo: i64 = eo_in * 11;
    var r = lr; var v = lv; var bc = lbc;
    var pos: i64 = if (lpo & BOOL_POS_NEG_FLAG) != 0 { -1 } else { lpo & BOOL_POS_MASK };
    var ov:  i64 = (lpo >> 46) & 3;
    for ci in 1..max_eob {
        let nz = vp9_coef_step_fo_unp(full_coef, tok_cache, dqcoeff, scan, ci, fo, dq_ac, dq_ac1, dq_shift, bd, r, v, bc, pos, ov, src);
        c = ci + 1;
        if c >= max_eob { break; }
        fo = vp9_next_eob_fo_unp(full_coef, tok_cache, nb, band_tbl, base_eo, c, nz, r, v, bc, pos, ov, src);
        if fo < 0 { break; }
    }
    lr = r; lv = v; lbc = bc; lpo = pack_pos_ov(pos, ov);
    return c;
}

checkfree inline fn vp9_decode_coefs_dc_nocnt_unp(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    dq_dc:     i32,
    dq_dc1:    i32,
    dq_shift:  i32,
    bd:        i32,
    base_eo:   i64,
    fo0:       i64,
    lr:        u32&,
    lv:        u64&,
    lbc:       i32&,
    lpos:      i64&,
    lov:       i64&,
    src:       const u8[:],
    eo_out:    i64&,
) -> i32 {
    guard full_coef.len >= 6336 && tok_cache.len >= 1024 && dqcoeff.len >= 1024 else { return 1; }
    var tc0: u8 = 1;
    let sq0 = vp9_read_nonzero_coef_nocnt_unp(full_coef, fo0, dq_dc, dq_dc1, dq_shift, bd, lr, lv, lbc, lpos, lov, src, tc0);
    let eo1: i64 = base_eo + 6 + tc0;
    guard eo1 >= 0 && eo1 < 576 else { return 1; }
    if read_bool_unp(lr, lv, lbc, lpos, lov, src, full_coef[eo1 * 11]) == 0 {
        dqcoeff[0] = sq0;
        return 1;
    }
    tok_cache[0] = tc0;
    dqcoeff[0] = sq0;
    eo_out = eo1;
    return -1;
}

checkfree fn vp9_decode_coefs_tx_nocnt_unp(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    tx_size:   i32,
    tx_type:   i32,
    pl:        i64,
    rf:        i64,
    max_eob:   i64,
    dq_dc:     i32,
    dq_ac:     i32,
    dq_shift:  i32,
    bd:        i32,
    ctx_in:    i64,
    lr:        u32&,
    lv:        u64&,
    lbc:       i32&,
    lpos:      i64&,
    lov:       i64&,
    src:       const u8[:],
) -> i32 {
    guard max_eob >= 0 && max_eob <= 1024 && full_coef.len >= 6336 && tok_cache.len >= 1024 && dqcoeff.len >= 1024 else { return 0; }
    let base_eo:  i64 = ((tx_size as! i64) * 4 + pl * 2 + rf) * 36;
    let eob_off0: i64 = base_eo + ctx_in;
    guard eob_off0 >= 0 && eob_off0 < 576 else { return 0; }
    let fo0 = eob_off0 * 11;
    var r = lr; var v = lv; var bc = lbc; var pos = lpos; var ov = lov;
    if read_bool_unp(r, v, bc, pos, ov, src, full_coef[fo0]) == 0 {
        lr = r; lv = v; lbc = bc; lpos = pos; lov = ov;
        return 0;
    }
    var eo: i64 = base_eo + 6;
    let dq_dc1 = if dq_shift == 0 { dq_dc } else { ((dq_dc as! i64) >> dq_shift) as! i32 };
    if read_bool_unp(r, v, bc, pos, ov, src, full_coef[fo0 + 1]) != 0 {
        let fast = vp9_decode_coefs_dc_nocnt_unp(
            full_coef, tok_cache, dqcoeff, dq_dc, dq_dc1, dq_shift, bd, base_eo, fo0, r, v, bc, pos, ov, src, eo,
        );
        if fast >= 0 {
            lr = r; lv = v; lbc = bc; lpos = pos; lov = ov;
            return fast;
        }
    }
    let dq_ac1 = if dq_shift == 0 { dq_ac } else { ((dq_ac as! i64) >> dq_shift) as! i32 };
    var lpo = pack_pos_ov(pos, ov);
    let c = vp9_decode_coefs_loop_nocnt(
        full_coef, tok_cache, dqcoeff,
        tx_size, tx_type, max_eob, dq_ac, dq_ac1, dq_shift, bd, base_eo, eo,
        r, v, bc, lpo, src,
    );
    lr = r; lv = v; lbc = bc;
    lpos = if (lpo & BOOL_POS_NEG_FLAG) != 0 { -1 } else { lpo & BOOL_POS_MASK };
    lov = (lpo >> 46) & 3;
    return c as! i32;
}

checkfree fn vp9_decode_coefs_tx_nocnt(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    tx_size:   i32,
    tx_type:   i32,
    pl:        i64,
    rf:        i64,
    max_eob:   i64,
    dq_dc:     i32,
    dq_ac:     i32,
    dq_shift:  i32,
    bd:        i32,
    ctx_in:    i64,
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
) -> i32 {
    var lr = range;
    var lv = value;
    var lbc = bit_count;
    var lpos: i64 = if (pos_ov & BOOL_POS_NEG_FLAG) != 0 { -1 } else { pos_ov & BOOL_POS_MASK };
    var lov:  i64 = (pos_ov >> 46) & 3;
    let res = vp9_decode_coefs_tx_nocnt_unp(
        full_coef, tok_cache, dqcoeff, tx_size, tx_type, pl, rf, max_eob,
        dq_dc, dq_ac, dq_shift, bd, ctx_in, lr, lv, lbc, lpos, lov, src,
    );
    range = lr; value = lv; bit_count = lbc; pos_ov = pack_pos_ov(lpos, lov);
    return res;
}

checkfree inline fn vp9_read_nonzero_coef_cnt_unp(
    full:     const u8[:],
    counts:   Vp9FrameCounts&,
    eob_off:  i64,
    fo:       i64,
    dqv:      i32,
    dq1:      i32,
    dq_shift: i32,
    bd:       i32,
    r:        u32&,
    v:        u64&,
    bc:       i32&,
    pos:      i64&,
    ov:       i64&,
    src:      const u8[:],
    tc_out:   u8&,
) -> i32 {
    guard eob_off >= 0 && eob_off < 576 && fo >= 0 && fo <= full.len - 11 && counts.coef.len >= 2304 else { return 0; }
    tc_out = 1;
    if read_bool_unp(r, v, bc, pos, ov, src, full[fo + 2]) == 0 {
        counts.coef[eob_off * 4 + VP9_ONE_TOKEN] += 1;
        return if read_bit_fast_unp(r, v, bc, pos, ov, src) != 0 { -dq1 } else { dq1 };
    }
    counts.coef[eob_off * 4 + VP9_TWO_TOKEN] += 1;
    let val = vp9_read_coef_cat_val_unp(r, v, bc, pos, ov, src, full, fo, bd, tc_out);
    let qv = if dq_shift == 0 {
        ((val as! i64) * dqv) as! i32
    } else {
        (((val as! i64) * dqv) >> dq_shift) as! i32
    };
    return if read_bit_fast_unp(r, v, bc, pos, ov, src) != 0 { -qv } else { qv };
}

checkfree inline fn vp9_decode_coefs_dc_cnt_unp(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    counts:    Vp9FrameCounts&,
    dq_dc:     i32,
    dq_dc1:    i32,
    dq_shift:  i32,
    bd:        i32,
    base_eo:   i64,
    eob_off0:  i64,
    fo0:       i64,
    lr:        u32&,
    lv:        u64&,
    lbc:       i32&,
    lpos:      i64&,
    lov:       i64&,
    src:       const u8[:],
    eo_out:    i64&,
) -> i32 {
    guard full_coef.len >= 6336 && tok_cache.len >= 1024 && dqcoeff.len >= 1024 else { return 1; }
    var tc0: u8 = 1;
    let sq0 = vp9_read_nonzero_coef_cnt_unp(full_coef, counts, eob_off0, fo0, dq_dc, dq_dc1, dq_shift, bd, lr, lv, lbc, lpos, lov, src, tc0);
    let eo1: i64 = base_eo + 6 + tc0;
    guard eo1 >= 0 && eo1 < 576 else { return 1; }
    guard counts.eob_branch.len >= 576 && counts.coef.len >= 2304 else { return 1; }
    counts.eob_branch[eo1] += 1;
    if read_bool_unp(lr, lv, lbc, lpos, lov, src, full_coef[eo1 * 11]) == 0 {
        counts.coef[eo1 * 4 + VP9_EOB_MODEL_TOKEN] += 1;
        dqcoeff[0] = sq0;
        return 1;
    }
    tok_cache[0] = tc0;
    dqcoeff[0] = sq0;
    eo_out = eo1;
    return -1;
}

checkfree inline fn vp9_store_coef_nz_cnt_unp(
    full_coef: const u8[:],
    counts:    Vp9FrameCounts&,
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    scan:      const i16[:],
    ci:        i64,
    eo:        i64,
    fo:        i64,
    dq_ac:     i32,
    dq_ac1:    i32,
    dq_shift:  i32,
    bd:        i32,
    r:         u32&,
    v:         u64&,
    bc:        i32&,
    pos:       i64&,
    ov:        i64&,
    src:       const u8[:],
) {
    guard tok_cache.len >= 1024 && dqcoeff.len >= 1024 && ci >= 0 && ci < scan.len else { return; }
    var tc: u8 = 1;
    let sq = vp9_read_nonzero_coef_cnt_unp(full_coef, counts, eo, fo, dq_ac, dq_ac1, dq_shift, bd, r, v, bc, pos, ov, src, tc);
    let sc = (scan[ci] as! i64) & 1023;
    tok_cache[sc] = tc;
    dqcoeff[sc] = sq;
}

checkfree inline fn vp9_next_and_eob_cnt_unp(
    full_coef: const u8[:],
    counts:    Vp9FrameCounts&,
    tok_cache: const u8[:],
    nb:        const i16[:],
    band_tbl:  const u8[:],
    base_eo:   i64,
    c:         i64,
    nz:        i32,
    r:         u32&,
    v:         u64&,
    bc:        i32&,
    pos:       i64&,
    ov:        i64&,
    src:       const u8[:],
) -> i64 {
    let next_eo = vp9_next_coef_eo(tok_cache, nb, band_tbl, base_eo, c);
    if next_eo < 0 || next_eo >= 576 || full_coef.len < 6336 || counts.eob_branch.len < 576 || counts.coef.len < 2304 {
        return -1;
    }
    if nz != 0 {
        counts.eob_branch[next_eo] += 1;
        if read_bool_unp(r, v, bc, pos, ov, src, full_coef[next_eo * 11]) == 0 {
            counts.coef[next_eo * 4 + VP9_EOB_MODEL_TOKEN] += 1;
            return -1;
        }
    }
    return next_eo;
}

checkfree inline fn vp9_coef_step_cnt_unp(
    full_coef: const u8[:],
    counts:    Vp9FrameCounts&,
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    scan:      const i16[:],
    ci:        i64,
    eo:        i64,
    dq_ac:     i32,
    dq_ac1:    i32,
    dq_shift:  i32,
    bd:        i32,
    r:         u32&,
    v:         u64&,
    bc:        i32&,
    pos:       i64&,
    ov:        i64&,
    src:       const u8[:],
) -> i32 {
    guard eo >= 0 && eo < 576 && full_coef.len >= 6336 && counts.coef.len >= 2304 else { return 0; }
    let fo = eo * 11;
    let nz = read_bool_unp(r, v, bc, pos, ov, src, full_coef[fo + 1]);
    if nz != 0 {
        vp9_store_coef_nz_cnt_unp(full_coef, counts, tok_cache, dqcoeff, scan, ci, eo, fo, dq_ac, dq_ac1, dq_shift, bd, r, v, bc, pos, ov, src);
    } else {
        counts.coef[eo * 4 + VP9_ZERO_TOKEN] += 1;
    }
    return nz;
}

checkfree fn vp9_decode_coefs_loop_cnt_unp(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    counts:    Vp9FrameCounts&,
    tx_size:   i32,
    tx_type:   i32,
    max_eob:   i64,
    dq_ac:     i32,
    dq_ac1:    i32,
    dq_shift:  i32,
    bd:        i32,
    base_eo:   i64,
    eo_in:     i64,
    lr:        u32&,
    lv:        u64&,
    lbc:       i32&,
    lpos:      i64&,
    lov:       i64&,
    src:       const u8[:],
) -> i64 {
    let scan = vp9_select_scan(tx_size, tx_type);
    let nb = vp9_select_nb(tx_size, tx_type);
    let band_tbl = vp9_select_band(tx_size);
    guard vp9_coefs_loop_ok(full_coef, tok_cache, dqcoeff, scan, nb, band_tbl, max_eob, base_eo, eo_in) else { return 1; }
    guard counts.eob_branch.len >= 576 && counts.coef.len >= 2304 else { return 1; }
    var c:  i64 = 1;
    var eo: i64 = eo_in;
    var r = lr; var v = lv; var bc = lbc; var pos = lpos; var ov = lov;
    for ci in 1..max_eob {
        let nz = vp9_coef_step_cnt_unp(full_coef, counts, tok_cache, dqcoeff, scan, ci, eo, dq_ac, dq_ac1, dq_shift, bd, r, v, bc, pos, ov, src);
        c = ci + 1;
        if c >= max_eob { break; }
        eo = vp9_next_and_eob_cnt_unp(full_coef, counts, tok_cache, nb, band_tbl, base_eo, c, nz, r, v, bc, pos, ov, src);
        if eo < 0 { break; }
    }
    lr = r; lv = v; lbc = bc; lpos = pos; lov = ov;
    return c;
}

checkfree fn vp9_decode_coefs_tx_cnt_unp(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    counts:    Vp9FrameCounts&,
    tx_size:   i32,
    tx_type:   i32,
    pl:        i64,
    rf:        i64,
    max_eob:   i64,
    dq_dc:     i32,
    dq_ac:     i32,
    dq_shift:  i32,
    bd:        i32,
    ctx_in:    i64,
    lr:        u32&,
    lv:        u64&,
    lbc:       i32&,
    lpos:      i64&,
    lov:       i64&,
    src:       const u8[:],
) -> i32 {
    guard max_eob >= 0 && max_eob <= 1024 && full_coef.len >= 6336 && tok_cache.len >= 1024 && dqcoeff.len >= 1024 else { return 0; }
    guard counts.eob_branch.len >= 576 && counts.coef.len >= 2304 else { return 0; }
    let base_eo:  i64 = ((tx_size as! i64) * 4 + pl * 2 + rf) * 36;
    let eob_off0: i64 = base_eo + ctx_in;
    guard eob_off0 >= 0 && eob_off0 < 576 else { return 0; }
    let fo0 = eob_off0 * 11;
    counts.eob_branch[eob_off0] += 1;
    var r = lr; var v = lv; var bc = lbc; var pos = lpos; var ov = lov;
    if read_bool_unp(r, v, bc, pos, ov, src, full_coef[fo0]) == 0 {
        counts.coef[eob_off0 * 4 + VP9_EOB_MODEL_TOKEN] += 1;
        lr = r; lv = v; lbc = bc; lpos = pos; lov = ov;
        return 0;
    }
    var eo: i64 = base_eo + 6;
    let dq_dc1 = if dq_shift == 0 { dq_dc } else { ((dq_dc as! i64) >> dq_shift) as! i32 };
    if read_bool_unp(r, v, bc, pos, ov, src, full_coef[fo0 + 1]) != 0 {
        let fast = vp9_decode_coefs_dc_cnt_unp(
            full_coef, tok_cache, dqcoeff, counts, dq_dc, dq_dc1, dq_shift, bd, base_eo, eob_off0, fo0, r, v, bc, pos, ov, src, eo,
        );
        if fast >= 0 {
            lr = r; lv = v; lbc = bc; lpos = pos; lov = ov;
            return fast;
        }
    } else {
        counts.coef[eob_off0 * 4 + VP9_ZERO_TOKEN] += 1;
    }
    let dq_ac1 = if dq_shift == 0 { dq_ac } else { ((dq_ac as! i64) >> dq_shift) as! i32 };
    let c = vp9_decode_coefs_loop_cnt_unp(
        full_coef, tok_cache, dqcoeff,
        counts, tx_size, tx_type, max_eob, dq_ac, dq_ac1, dq_shift, bd, base_eo, eo,
        r, v, bc, pos, ov, src,
    );
    lr = r; lv = v; lbc = bc; lpos = pos; lov = ov;
    return c as! i32;
}

checkfree fn vp9_decode_coefs_tx_cnt(
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    counts:    Vp9FrameCounts&,
    tx_size:   i32,
    tx_type:   i32,
    pl:        i64,
    rf:        i64,
    max_eob:   i64,
    dq_dc:     i32,
    dq_ac:     i32,
    dq_shift:  i32,
    bd:        i32,
    ctx_in:    i64,
    range:     u32&,
    value:     u64&,
    bit_count: i32&,
    pos_ov:    i64&,
    src:       const u8[:],
) -> i32 {
    var lr = range;
    var lv = value;
    var lbc = bit_count;
    var lpos: i64 = if (pos_ov & BOOL_POS_NEG_FLAG) != 0 { -1 } else { pos_ov & BOOL_POS_MASK };
    var lov:  i64 = (pos_ov >> 46) & 3;
    let res = vp9_decode_coefs_tx_cnt_unp(
        full_coef, tok_cache, dqcoeff, counts, tx_size, tx_type, pl, rf, max_eob,
        dq_dc, dq_ac, dq_shift, bd, ctx_in, lr, lv, lbc, lpos, lov, src,
    );
    range = lr; value = lv; bit_count = lbc; pos_ov = pack_pos_ov(lpos, lov);
    return res;
}

checkfree inline fn vp9_decode_coefs_tx(
    w:          Vp9TileWork&,
    counts:     Vp9FrameCounts&,
    update_cnt: bool,
    tx_size:    i32,
    tx_type:    i32,
    pl:         i64,
    rf:         i64,
    max_eob:    i64,
    dq_dc:      i32,
    dq_ac:      i32,
    dq_shift:   i32,
    bd:         i32,
    ctx_in:     i64,
    range:      u32&,
    value:      u64&,
    bit_count:  i32&,
    pos_ov:     i64&,
    src:        const u8[:],
) -> i32 {
    if update_cnt {
        return vp9_decode_coefs_tx_cnt(
            w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], counts, tx_size, tx_type, pl, rf, max_eob, dq_dc, dq_ac, dq_shift, bd,
            ctx_in, range, value, bit_count, pos_ov, src,
        );
    }
    return vp9_decode_coefs_tx_nocnt(
        w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], tx_size, tx_type, pl, rf, max_eob, dq_dc, dq_ac, dq_shift, bd,
        ctx_in, range, value, bit_count, pos_ov, src,
    );
}

checkfree inline fn vp9_decode_coefs_local(
    w:             Vp9TileWork&,
    counts:        Vp9FrameCounts&,
    update_counts: bool,
    plane:         i64,
    tx_size:       i32,
    tx_type:       i32,
    is_inter:      bool,
    dq_dc:         i32,
    dq_ac:         i32,
    bd:            i32,
    ctx_in:        i64,
    rng:           u32&,
    val:           u64&,
    bc:            i32&,
    pos_ov:        i64&,
    src:           const u8[:],
) -> i32 {
    let pl:       i64 = if plane > 0 { 1 } else { 0 };
    let rf:       i64 = if is_inter { 1 } else { 0 };
    let max_eob:  i64 = 16 << ((tx_size & 3) << 1);
    let dq_shift: i32 = if tx_size == VP9_TX_32X32 { 1 } else { 0 };
    return vp9_decode_coefs_tx(
        w, counts, update_counts, tx_size, tx_type, pl, rf, max_eob, dq_dc, dq_ac, dq_shift, bd,
        ctx_in, rng, val, bc, pos_ov, src,
    );
}

checkfree inline fn vp9_ctx_off_above(plane: i64, aligned_cols: i64, mi_col: i32, ssx: i32, x: i64) -> i64 {
    let mc: i64 = mi_col;
    return plane * (2 * aligned_cols) + ((mc << 1) >> ssx) + x;
}

checkfree inline fn vp9_ctx_off_left(plane: i64, mi_row: i32, ssy: i32, y: i64) -> i64 {
    let mr: i64 = mi_row & 7;
    return plane * 16 + ((mr << 1) >> ssy) + y;
}

checkfree fn vp9_sum_ctx_slow(above_ctx: const u8[:], left_ctx: const u8[:], ao: i64, lo: i64, nb: i64) -> i64 {
    let ao_end = ao + nb;
    let lo_end = lo + nb;
    guard nb > 0 && ao >= 0 && ao_end >= ao && ao_end <= above_ctx.len else { return 0; }
    guard lo >= 0 && lo_end >= lo && lo_end <= left_ctx.len else { return 0; }
    var ca: i64 = 0;
    var cl: i64 = 0;
    for i in ao..ao_end {
        if above_ctx[i] != 0 { ca = 1; break; }
    }
    for i in lo..lo_end {
        if left_ctx[i] != 0 { cl = 1; break; }
    }
    return ca + cl;
}

checkfree inline fn vp9_sum_ctx_8(ab: const u8[:], lf: const u8[:]) -> i64 {
    guard ab.len >= 8 && lf.len >= 8 else { return 0; }
    let ua = ab[0] | ab[1] | ab[2] | ab[3] | ab[4] | ab[5] | ab[6] | ab[7];
    let ul = lf[0] | lf[1] | lf[2] | lf[3] | lf[4] | lf[5] | lf[6] | lf[7];
    return (if ua != 0 { 1 } else { 0 }) + (if ul != 0 { 1 } else { 0 });
}

checkfree inline fn vp9_sum_ctx_4(ab: const u8[:], lf: const u8[:]) -> i64 {
    guard ab.len >= 4 && lf.len >= 4 else { return 0; }
    let ca = if (ab[0] | ab[1] | ab[2] | ab[3]) != 0 { 1 } else { 0 };
    let cl = if (lf[0] | lf[1] | lf[2] | lf[3]) != 0 { 1 } else { 0 };
    return ca + cl;
}

checkfree inline fn vp9_sum_ctx_2(ab: const u8[:], lf: const u8[:]) -> i64 {
    guard ab.len >= 2 && lf.len >= 2 else { return 0; }
    return (if (ab[0] | ab[1]) != 0 { 1 } else { 0 }) + (if (lf[0] | lf[1]) != 0 { 1 } else { 0 });
}

checkfree inline fn vp9_sum_ctx_pow2(above_ctx: const u8[:], left_ctx: const u8[:], ao: i64, lo: i64, nb: i64) -> i64 {
    let ao_end = ao + nb;
    let lo_end = lo + nb;
    guard nb > 0 && ao >= 0 && ao_end >= ao && ao_end <= above_ctx.len && lo >= 0 && lo_end >= lo && lo_end <= left_ctx.len else {
        return 0;
    }
    let ab = above_ctx[ao..ao_end];
    let lf = left_ctx[lo..lo_end];
    if nb == 2 { return vp9_sum_ctx_2(ab, lf); }
    if nb == 4 { return vp9_sum_ctx_4(ab, lf); }
    return vp9_sum_ctx_8(ab, lf);
}

checkfree inline fn vp9_sum_ctx_slice(above_ctx: const u8[:], left_ctx: const u8[:], ao: i64, lo: i64, nb: i64) -> i64 {
    if nb == 1 {
        guard ao >= 0 && ao < above_ctx.len && lo >= 0 && lo < left_ctx.len else { return 0; }
        return (if above_ctx[ao] != 0 { 1 } else { 0 }) + (if left_ctx[lo] != 0 { 1 } else { 0 });
    }
    if nb == 2 || nb == 4 || nb == 8 {
        return vp9_sum_ctx_pow2(above_ctx, left_ctx, ao, lo, nb);
    }
    return vp9_sum_ctx_slow(above_ctx, left_ctx, ao, lo, nb);
}

checkfree inline fn vp9_store_ctx_clipped(dst: u8[:], start: i64, end: i64, pos: i64, limit: i64, nz: u8) {
    guard start >= 0 && end >= start && end <= dst.len else { return; }
    var k = pos;
    for i in start..end {
        dst[i] = if k < limit { nz } else { 0 };
        k += 1;
    }
}

checkfree fn vp9_store_ctx_slow(above_ctx: u8[:], left_ctx: u8[:], ao: i64, lo: i64, nb: i64, x: i64, y: i64, max_w: i64, max_h: i64, nz: u8) {
    let ao_end = ao + nb;
    let lo_end = lo + nb;
    guard nb > 0 && ao >= 0 && ao_end >= ao && ao_end <= above_ctx.len else { return; }
    guard lo >= 0 && lo_end >= lo && lo_end <= left_ctx.len else { return; }
    if nz == 0 || (x + nb <= max_w && y + nb <= max_h) {
        for i in ao..ao_end { above_ctx[i] = nz; }
        for i in lo..lo_end { left_ctx[i] = nz; }
        return;
    }
    vp9_store_ctx_clipped(above_ctx, ao, ao_end, x, max_w, nz);
    vp9_store_ctx_clipped(left_ctx, lo, lo_end, y, max_h, nz);
}

checkfree inline fn vp9_store_ctx_uniform_n(ab: u8[:], lf: u8[:], nb: i64, nz: u8) {
    guard ab.len >= nb && lf.len >= nb else { return; }
    if nb == 2 {
        ab[0] = nz; ab[1] = nz;
        lf[0] = nz; lf[1] = nz;
        return;
    }
    if nb == 4 {
        ab[0] = nz; ab[1] = nz; ab[2] = nz; ab[3] = nz;
        lf[0] = nz; lf[1] = nz; lf[2] = nz; lf[3] = nz;
        return;
    }
    if nb == 8 {
        ab[0] = nz; ab[1] = nz; ab[2] = nz; ab[3] = nz;
        ab[4] = nz; ab[5] = nz; ab[6] = nz; ab[7] = nz;
        lf[0] = nz; lf[1] = nz; lf[2] = nz; lf[3] = nz;
        lf[4] = nz; lf[5] = nz; lf[6] = nz; lf[7] = nz;
    }
}

checkfree inline fn vp9_store_ctx_one(above_ctx: u8[:], left_ctx: u8[:], ao: i64, lo: i64, x: i64, y: i64, max_w: i64, max_h: i64, nz: u8) {
    guard ao >= 0 && ao < above_ctx.len && lo >= 0 && lo < left_ctx.len else { return; }
    above_ctx[ao] = if x < max_w { nz } else { 0 };
    left_ctx[lo] = if y < max_h { nz } else { 0 };
}

checkfree inline fn vp9_store_ctx_slice(above_ctx: u8[:], left_ctx: u8[:], ao: i64, lo: i64, nb: i64, x: i64, y: i64, max_w: i64, max_h: i64, nz: u8) {
    if nb == 1 {
        vp9_store_ctx_one(above_ctx, left_ctx, ao, lo, x, y, max_w, max_h, nz);
        return;
    }
    if (nb == 2 || nb == 4 || nb == 8) && (nz == 0 || (x + nb <= max_w && y + nb <= max_h)) {
        let ao_end = ao + nb;
        let lo_end = lo + nb;
        guard ao >= 0 && ao_end >= ao && ao_end <= above_ctx.len && lo >= 0 && lo_end >= lo && lo_end <= left_ctx.len else { return; }
        vp9_store_ctx_uniform_n(above_ctx[ao..ao_end], left_ctx[lo..lo_end], nb, nz);
        return;
    }
    vp9_store_ctx_slow(above_ctx, left_ctx, ao, lo, nb, x, y, max_w, max_h, nz);
}

checkfree inline fn vp9_sum_block_ctx(w: const Vp9TileWork&, ao: i64, lo: i64, nb: i64) -> i64 {
    return vp9_sum_ctx_slice(w.above_ctx[..], w.left_ctx[..], ao, lo, nb);
}

checkfree inline fn vp9_store_block_ctx(w: Vp9TileWork&, ao: i64, lo: i64, nb: i64, x: i64, y: i64, max_w: i64, max_h: i64, nz: u8) {
    vp9_store_ctx_slice(w.above_ctx[..], w.left_ctx[..], ao, lo, nb, x, y, max_w, max_h, nz);
}

checkfree fn vp9_clear_dirty_coefs_multi(dqcoeff: i32[:], tok_cache: u8[:], tx_size: i32, tx_type: i32, eob: i32) {
    if tx_size == 0 {
        guard dqcoeff.len >= 16 && tok_cache.len >= 16 else { return; }
        for k in 16 {
            dqcoeff[k] = 0;
            tok_cache[k] = 0;
        }
        return;
    }
    if eob <= 64 {
        let scan = vp9_select_scan(tx_size, tx_type);
        let lim: i64 = eob;
        if scan.len >= lim && dqcoeff.len >= 1024 && tok_cache.len >= 1024 {
            for ci in 0..lim {
                let sc = (scan[ci] as! i64) & 1023;
                dqcoeff[sc] = 0;
                tok_cache[sc] = 0;
            }
            return;
        }
    }
    let max_eob: i64 = 16 << ((tx_size & 3) << 1);
    guard max_eob >= 0 && max_eob <= dqcoeff.len && max_eob <= tok_cache.len else { return; }
    for k in 0..max_eob {
        dqcoeff[k] = 0;
        tok_cache[k] = 0;
    }
}

checkfree inline fn vp9_clear_dirty_coefs(w: Vp9TileWork&, tx_size: i32, tx_type: i32, eob: i32) {
    if eob <= 0 { return; }
    if eob == 1 {
        w.dqcoeff[0] = 0;
        return;
    }
    vp9_clear_dirty_coefs_multi(w.dqcoeff[..], w.tok_cache[..], tx_size, tx_type, eob);
}

checkfree inline fn vp9_decode_block_tokens_local(
    w:            Vp9TileWork&,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    tx_size:      i32,
    tx_type:      i32,
    x:            i64,
    y:            i64,
    max_w:        i64,
    max_h:        i64,
    aligned_cols: i64,
    rng:          u32&,
    val:          u64&,
    bc:           i32&,
    pos_ov:       i64&,
    src:          const u8[:],
) -> i32 {
    let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
    let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
    let ao = vp9_ctx_off_above(plane, aligned_cols, ctx.mi_col, ssx, x);
    let lo = vp9_ctx_off_left(plane, ctx.mi_row, ssy, y);
    let nb: i64 = 1 << (tx_size & 3);
    let init_ctx = vp9_sum_block_ctx(w, ao, lo, nb);
    let si: i64 = ((mi.segment_id as! i64) & 7) * 2;
    let dq_dc = if plane == 0 { hdr.y_dequant[si] } else { hdr.uv_dequant[si] };
    let dq_ac = if plane == 0 { hdr.y_dequant[si + 1] } else { hdr.uv_dequant[si + 1] };
    let eob = vp9_decode_coefs_local(
        w, counts, !hdr.frame_parallel_decoding, plane, tx_size, tx_type, vp9_is_inter_mi(mi), dq_dc, dq_ac, hdr.bit_depth, init_ctx,
        rng, val, bc, pos_ov, src,
    );
    vp9_store_block_ctx(w, ao, lo, nb, x, y, max_w, max_h, if eob > 0 { 1 } else { 0 });
    return eob;
}

checkfree fn vp9_reset_skip_ctx(
    w:            Vp9TileWork&,
    hdr:          const Vp9FrameHeader&,
    ctx:          const Vp9MiContext&,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
) {
    for plane in 3 {
        let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
        let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
        let n4_w = (bw << 1) >> ssx;
        let n4_h = (bh << 1) >> ssy;
        let ao = vp9_ctx_off_above(plane, aligned_cols, ctx.mi_col, ssx, 0);
        let lo = vp9_ctx_off_left(plane, ctx.mi_row, ssy, 0);
        let ao_end = ao + n4_w;
        let lo_end = lo + n4_h;
        if n4_w > 0 && ao >= 0 && ao_end >= ao && ao_end <= w.above_ctx.len {
            for i in ao..ao_end { w.above_ctx[i] = 0; }
        }
        if n4_h > 0 && lo >= 0 && lo_end >= lo && lo_end <= w.left_ctx.len {
            for i in lo..lo_end { w.left_ctx[i] = 0; }
        }
    }
}

checkfree inline fn vp9_slot_stride(w: const Vp9TileWork&, slot: i64, plane: i64) -> i64 {
    guard slot >= 0 && slot < VP9_POOL_SLOTS else { return 0; }
    return if plane == 0 { w.slots[slot].y_stride } else { w.slots[slot].uv_stride };
}

inline fn vp9_slot_base(w: const Vp9TileWork&, slot: i64, cap: i64) -> i64 {
    return if w.mt_ctx_id >= 0 { 0 } else { slot * cap };
}

fn vp9_slot_predict_intra_u8_zc(
    w:         Vp9TileWork&,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    x0:        i64,
    y0:        i64,
    tx_size:   i32,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
) {
    let bs: i64 = 4 << tx_size;
    let ht: i32 = if have_top { 1 } else { 0 };
    let hl: i32 = if have_left { 1 } else { 0 };
    if simd_enabled() && (mode == VP9_DC_PRED || mode == VP9_V_PRED || mode == VP9_H_PRED || mode == VP9_TM_PRED) {
        ktv_vp9_mt_pred_intra_basic_u8(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0, y0, bs, mode, ht, hl);
        return;
    }
    var above: u8[65] = [0; 65];
    var left:  u8[32] = [0; 32];
    let flags: i32 = ht | (hl << 1) | (if have_tr { 4 } else { 0 });
    ktv_vp9_mt_copy_intra_border_u8(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0, y0, bs, bs, mode, flags, 0, above[..], left[..], w.zc_blk8[0..0]);
    vp9_predict_intra_fallback_u8(w.zc_blk8[..], 0, bs, bs, above[..], left[..], mode, have_top, have_left);
    ktv_vp9_mt_copy_intra_border_u8(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0, y0, bs, bs, mode, flags, 1, above[0..0], left[0..0], w.zc_blk8[..]);
}

fn vp9_slot_predict_intra_u8(
    w:         Vp9TileWork&,
    slot:      i64,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    off:       i64,
    stride:    i64,
    x0:        i64,
    y0:        i64,
    fw:        i64,
    fh:        i64,
    tx_size:   i32,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
) {
    if w.mt_zero_copy {
        vp9_slot_predict_intra_u8_zc(w, plane, ssx, ssy, x0, y0, tx_size, mode, have_top, have_left, have_tr);
        return;
    }
    if plane == 0 {
        let s0 = vp9_slot_base(w, slot, w.y8_slot_cap);
        let yc = w.y8_slot_cap;
        if s0 >= 0 && yc >= 0 && yc <= w.pool_y8.len && s0 <= w.pool_y8.len - yc {
            vp9_predict_intra_block(w.pool_y8[s0..s0 + yc], off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr);
        }
        return;
    }
    let uvc = w.uv8_slot_cap;
    let s0 = vp9_slot_base(w, slot, uvc);
    if plane == 1 {
        if s0 >= 0 && uvc >= 0 && uvc <= w.pool_u8.len && s0 <= w.pool_u8.len - uvc {
            vp9_predict_intra_block(w.pool_u8[s0..s0 + uvc], off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr);
        }
    } else if s0 >= 0 && uvc >= 0 && uvc <= w.pool_v8.len && s0 <= w.pool_v8.len - uvc {
        vp9_predict_intra_block(w.pool_v8[s0..s0 + uvc], off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr);
    }
}

fn vp9_slot_predict_intra_u16_zc(
    w:         Vp9TileWork&,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    x0:        i64,
    y0:        i64,
    tx_size:   i32,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
    bd:        i32,
) {
    let bs: i64 = 4 << tx_size;
    let ht: i32 = if have_top { 1 } else { 0 };
    let hl: i32 = if have_left { 1 } else { 0 };
    if simd_enabled() && (mode == VP9_DC_PRED || mode == VP9_V_PRED || mode == VP9_H_PRED || mode == VP9_TM_PRED) {
        ktv_vp9_mt_pred_intra_basic(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0, y0, bs, mode, ht, hl, bd);
        return;
    }
    var above: u16[65] = [0; 65];
    var left:  u16[32] = [0; 32];
    let flags: i32 = ht | (hl << 1) | (if have_tr { 4 } else { 0 });
    ktv_vp9_mt_copy_intra_border(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0, y0, bs, bs, mode, flags, 0, above[..], left[..], w.zc_blk16[0..0], bd);
    vp9_predict_intra_fallback_u16(w.zc_blk16[..], 0, bs, bs, above[..], left[..], mode, have_top, have_left, bd);
    ktv_vp9_mt_copy_intra_border(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0, y0, bs, bs, mode, flags, 1, above[0..0], left[0..0], w.zc_blk16[..], bd);
}

fn vp9_slot_predict_intra_u16(
    w:         Vp9TileWork&,
    slot:      i64,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    off:       i64,
    stride:    i64,
    x0:        i64,
    y0:        i64,
    fw:        i64,
    fh:        i64,
    tx_size:   i32,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
    bd:        i32,
) {
    if w.mt_zero_copy {
        vp9_slot_predict_intra_u16_zc(w, plane, ssx, ssy, x0, y0, tx_size, mode, have_top, have_left, have_tr, bd);
        return;
    }
    if plane == 0 {
        let yc = w.y_slot_cap;
        let s0 = vp9_slot_base(w, slot, yc);
        if s0 >= 0 && yc >= 0 && yc <= w.pool_y.len && s0 <= w.pool_y.len - yc {
            vp9_predict_intra_block_u16(w.pool_y[s0..s0 + yc], off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr, bd);
        }
        return;
    }
    let uvc = w.uv_slot_cap;
    let s0 = vp9_slot_base(w, slot, uvc);
    if plane == 1 {
        if s0 >= 0 && uvc >= 0 && uvc <= w.pool_u.len && s0 <= w.pool_u.len - uvc {
            vp9_predict_intra_block_u16(w.pool_u[s0..s0 + uvc], off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr, bd);
        }
    } else if s0 >= 0 && uvc >= 0 && uvc <= w.pool_v.len && s0 <= w.pool_v.len - uvc {
        vp9_predict_intra_block_u16(w.pool_v[s0..s0 + uvc], off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr, bd);
    }
}

inline fn vp9_slot_predict_intra(
    w:         Vp9TileWork&,
    slot:      i64,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    off:       i64,
    stride:    i64,
    x0:        i64,
    y0:        i64,
    fw:        i64,
    fh:        i64,
    tx_size:   i32,
    mode:      i32,
    have_top:  bool,
    have_left: bool,
    have_tr:   bool,
    bd:        i32,
) {
    if bd == 8 {
        vp9_slot_predict_intra_u8(w, slot, plane, ssx, ssy, off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr);
        return;
    }
    vp9_slot_predict_intra_u16(w, slot, plane, ssx, ssy, off, stride, x0, y0, fw, fh, tx_size, mode, have_top, have_left, have_tr, bd);
}

fn vp9_slot_inv_txfm_add_u8(
    w:        Vp9TileWork&,
    slot:     i64,
    plane:    i64,
    ssx:      i32,
    ssy:      i32,
    x0:       i64,
    y0:       i64,
    off:      i64,
    stride:   i64,
    tx_size:  i32,
    tx_type:  i32,
    lossless: bool,
    eob:      i32,
) {
    if w.mt_zero_copy {
        ktv_vp9_mt_inv_txfm_add_u8(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0, y0, w.dqcoeff[..], tx_size, tx_type, if lossless { 1 } else { 0 }, eob);
        return;
    }
    if plane == 0 {
        let yc = w.y8_slot_cap;
        let s0 = vp9_slot_base(w, slot, yc);
        if s0 >= 0 && yc >= 0 && yc <= w.pool_y8.len && s0 <= w.pool_y8.len - yc {
            vp9_inv_txfm_add(w.pool_y8[s0..s0 + yc], off, stride, w.dqcoeff[..], tx_size, tx_type, lossless, eob);
        }
        return;
    }
    let uvc = w.uv8_slot_cap;
    let s0 = vp9_slot_base(w, slot, uvc);
    if plane == 1 {
        if s0 >= 0 && uvc >= 0 && uvc <= w.pool_u8.len && s0 <= w.pool_u8.len - uvc {
            vp9_inv_txfm_add(w.pool_u8[s0..s0 + uvc], off, stride, w.dqcoeff[..], tx_size, tx_type, lossless, eob);
        }
    } else if s0 >= 0 && uvc >= 0 && uvc <= w.pool_v8.len && s0 <= w.pool_v8.len - uvc {
        vp9_inv_txfm_add(w.pool_v8[s0..s0 + uvc], off, stride, w.dqcoeff[..], tx_size, tx_type, lossless, eob);
    }
}

fn vp9_slot_inv_txfm_add_u16_slot(
    w:        Vp9TileWork&,
    slot:     i64,
    plane:    i64,
    ssx:      i32,
    ssy:      i32,
    x0:       i64,
    y0:       i64,
    off:      i64,
    stride:   i64,
    tx_size:  i32,
    tx_type:  i32,
    lossless: bool,
    eob:      i32,
    bd:       i32,
) {
    if w.mt_zero_copy {
        ktv_vp9_mt_inv_txfm_add(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0, y0, w.dqcoeff[..], tx_size, tx_type, if lossless { 1 } else { 0 }, eob, bd);
        return;
    }
    if plane == 0 {
        let yc = w.y_slot_cap;
        let s0 = vp9_slot_base(w, slot, yc);
        if s0 >= 0 && yc >= 0 && yc <= w.pool_y.len && s0 <= w.pool_y.len - yc {
            vp9_inv_txfm_add_u16(w.pool_y[s0..s0 + yc], off, stride, w.dqcoeff[..], tx_size, tx_type, lossless, eob, bd);
        }
        return;
    }
    let uvc = w.uv_slot_cap;
    let s0 = vp9_slot_base(w, slot, uvc);
    if plane == 1 {
        if s0 >= 0 && uvc >= 0 && uvc <= w.pool_u.len && s0 <= w.pool_u.len - uvc {
            vp9_inv_txfm_add_u16(w.pool_u[s0..s0 + uvc], off, stride, w.dqcoeff[..], tx_size, tx_type, lossless, eob, bd);
        }
    } else if s0 >= 0 && uvc >= 0 && uvc <= w.pool_v.len && s0 <= w.pool_v.len - uvc {
        vp9_inv_txfm_add_u16(w.pool_v[s0..s0 + uvc], off, stride, w.dqcoeff[..], tx_size, tx_type, lossless, eob, bd);
    }
}

inline fn vp9_slot_inv_txfm_add(
    w:        Vp9TileWork&,
    slot:     i64,
    plane:    i64,
    ssx:      i32,
    ssy:      i32,
    x0:       i64,
    y0:       i64,
    off:      i64,
    stride:   i64,
    tx_size:  i32,
    tx_type:  i32,
    lossless: bool,
    eob:      i32,
    bd:       i32,
) {
    if bd == 8 {
        vp9_slot_inv_txfm_add_u8(w, slot, plane, ssx, ssy, x0, y0, off, stride, tx_size, tx_type, lossless, eob);
        return;
    }
    vp9_slot_inv_txfm_add_u16_slot(w, slot, plane, ssx, ssy, x0, y0, off, stride, tx_size, tx_type, lossless, eob, bd);
}

fn vp9_recon_intra_tx(
    w:            Vp9TileWork&,
    cur_slot:     i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    tx_size:      i32,
    row:          i64,
    col:          i64,
    n4_w:         i64,
    max_w:        i64,
    max_h:        i64,
    aligned_cols: i64,
    rng:          u32&,
    val:          u64&,
    bc:           i32&,
    pos_ov:       i64&,
    src:          const u8[:],
) {
    let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
    let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
    let x0: i64 = ((ctx.mi_col * 8) >> ssx) + col * 4;
    let y0: i64 = ((ctx.mi_row * 8) >> ssy) + row * 4;
    let fw: i64 = (hdr.mi_cols * 8) >> ssx;
    let fh: i64 = (hdr.mi_rows * 8) >> ssy;
    let mode = if plane != 0 {
        mi.uv_mode
    } else if mi.sb_type < VP9_BS_8X8 {
        mi.bmi_mode[((row << 1) + col) & 3]
    } else {
        mi.mode
    };
    let stride = vp9_slot_stride(w, cur_slot, plane);
    let off = y0 * stride + x0;
    let txw: i64 = 1 << tx_size;
    vp9_slot_predict_intra(
        w, cur_slot, plane, ssx, ssy, off, stride, x0, y0, fw, fh, tx_size, mode,
        row != 0 || ctx.above_idx >= 0,
        col != 0 || ctx.left_idx >= 0,
        col + txw < n4_w,
        hdr.bit_depth,
    );
    if mi.skip == 0 {
        let tx_type = vp9_tx_type_for_block(hdr, mi, plane, mode);
        var lr = rng;
        var lv = val;
        var lbc = bc;
        var lpo = pos_ov;
        let eob = vp9_decode_block_tokens_local(w, hdr, counts, ctx, mi, plane, tx_size, tx_type, col, row, max_w, max_h, aligned_cols, lr, lv, lbc, lpo, src);
        rng = lr; val = lv; bc = lbc; pos_ov = lpo;
        if eob > 0 {
            vp9_slot_inv_txfm_add(w, cur_slot, plane, ssx, ssy, x0, y0, off, stride, tx_size, tx_type, hdr.lossless, eob, hdr.bit_depth);
            vp9_clear_dirty_coefs(w, tx_size, tx_type, eob);
        }
    }
}

fn vp9_round_mv_q2(v: i32) -> i32 {
    return (if v < 0 { v - 1 } else { v + 1 }) / 2;
}

fn vp9_bmi_mv(mi: const Vp9ModeInfo&, ref_idx: i64, idx: i64) -> Vp9Mv {
    let i = idx & 3;
    return if ref_idx == 0 { mi.bmi_mv0[i] } else { mi.bmi_mv1[i] };
}

fn vp9_avg_mv_q4(mi: const Vp9ModeInfo&, ref_idx: i64) -> Vp9Mv {
    var sr: i32 = 0;
    var sc: i32 = 0;
    for k in 4 {
        let m = vp9_bmi_mv(mi, ref_idx, k);
        sr += m.row;
        sc += m.col;
    }
    let dr = if sr >= 0 { 2 } else { -2 };
    let dc = if sc >= 0 { 2 } else { -2 };
    return Vp9Mv { row: ((sr + dr) / 4) as! i32, col: ((sc + dc) / 4) as! i32 };
}

fn vp9_avg_split_mv(mi: const Vp9ModeInfo&, ref_idx: i64, blk: i64, ssx: i32, ssy: i32) -> Vp9Mv {
    if ssx == 0 && ssy == 0 { return vp9_bmi_mv(mi, ref_idx, blk); }
    if ssx != 0 && ssy != 0 { return vp9_avg_mv_q4(mi, ref_idx); }
    let off: i64 = if ssy != 0 { 2 } else { 1 };
    let a = vp9_bmi_mv(mi, ref_idx, blk);
    let b = vp9_bmi_mv(mi, ref_idx, blk + off);
    return Vp9Mv { row: vp9_round_mv_q2(a.row + b.row), col: vp9_round_mv_q2(a.col + b.col) };
}

fn vp9_slot_predict_inter(
    pbuf:    u16[:],
    cap:     i64,
    cur_s:   i64,
    ref_s:   i64,
    rstride: i64,
    dstride: i64,
    ref_w:   i64,
    ref_h:   i64,
    xs:      i32,
    ys:      i32,
    x_blk:   i32,
    y_blk:   i32,
    bw_px:   i32,
    bh_px:   i32,
    pw:      i64,
    ph:      i64,
    mi_x:    i32,
    mi_y:    i32,
    ssx:     i32,
    ssy:     i32,
    ctx:     const Vp9MiContext&,
    mv:      const Vp9Mv&,
    flt:     i32,
    sf:      const Vp9ScaleFactor&,
    avg:     bool,
    bd:      i32,
) {
    let r0 = ref_s * cap;
    let d0 = cur_s * cap;
    guard cap >= 0 && cap <= pbuf.len && r0 >= 0 && r0 <= pbuf.len - cap && d0 >= 0 && d0 <= pbuf.len - cap else { return; }
    let doff: i64 = (ys + y_blk) * dstride + (xs + x_blk);
    vp9_predict_inter_plane_u16(
        pbuf[r0..r0 + cap], rstride, ref_w, ref_h,
        pbuf[d0..d0 + cap], doff, dstride, xs, ys,
        x_blk, y_blk, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy,
        ctx.mb_to_left, ctx.mb_to_right, ctx.mb_to_top, ctx.mb_to_bottom,
        mv.row, mv.col, flt, sf, avg, bd,
    );
}

inline fn vp9_slot_predict_mt_plane(
    w:        Vp9TileWork&,
    plane:    i64,
    slot_idx: i64,
    ref_w:    i64,
    ref_h:    i64,
    xs:       i32,
    ys:       i32,
    xb:       i32,
    yb:       i32,
    pw:       i64,
    ph:       i64,
    ssx:      i32,
    ssy:      i32,
    mv:       const Vp9Mv&,
    flt:      i32,
    avg:      bool,
    bd:       i32,
    dstride:  i64,
) {
    let subpel_x = (mv.col << (1 - ssx)) & 15;
    let subpel_y = (mv.row << (1 - ssy)) & 15;
    let px0:   i64 = xs + xb + ((mv.col << (1 - ssx)) >> 4);
    let py0:   i64 = ys + yb + ((mv.row << (1 - ssy)) >> 4);
    let doff:  i64 = (ys + yb) * dstride + (xs + xb);
    let avg_i: i32 = if avg { 1 } else { 0 };
    if w.mt_zero_copy {
        let dx: i64 = xs + xb;
        let dy: i64 = ys + yb;
        if avg {
            ktv_vp9_mt_copy_intra_border(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, dx, dy, pw, ph, 0, 0, 2, w.zc_blk16[0..0], w.zc_blk16[0..0], w.zc_blk16[..], bd);
        }
        ktv_vp9_mt_predict_inter_ref(w.mt_ctx_id, plane, slot_idx, ref_w, ref_h, w.zc_blk16[..], 0, pw, px0, py0, flt, subpel_x, subpel_y, pw, ph, avg_i, bd);
        ktv_vp9_mt_copy_intra_border(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, dx, dy, pw, ph, 0, 0, 1, w.zc_blk16[0..0], w.zc_blk16[0..0], w.zc_blk16[..], bd);
        return;
    }
    if plane == 0 {
        let yc = w.y_slot_cap;
        guard yc >= 0 && yc <= w.pool_y.len else { return; }
        ktv_vp9_mt_predict_inter_ref(w.mt_ctx_id, plane, slot_idx, ref_w, ref_h, w.pool_y[0..yc], doff, dstride, px0, py0, flt, subpel_x, subpel_y, pw, ph, avg_i, bd);
    } else if plane == 1 {
        let uvc = w.uv_slot_cap;
        guard uvc >= 0 && uvc <= w.pool_u.len else { return; }
        ktv_vp9_mt_predict_inter_ref(w.mt_ctx_id, plane, slot_idx, ref_w, ref_h, w.pool_u[0..uvc], doff, dstride, px0, py0, flt, subpel_x, subpel_y, pw, ph, avg_i, bd);
    } else {
        let uvc = w.uv_slot_cap;
        guard uvc >= 0 && uvc <= w.pool_v.len else { return; }
        ktv_vp9_mt_predict_inter_ref(w.mt_ctx_id, plane, slot_idx, ref_w, ref_h, w.pool_v[0..uvc], doff, dstride, px0, py0, flt, subpel_x, subpel_y, pw, ph, avg_i, bd);
    }
}

fn vp9_slot_predict_inter_u8(
    pbuf:    u8[:],
    cap:     i64,
    cur_s:   i64,
    ref_s:   i64,
    rstride: i64,
    dstride: i64,
    ref_w:   i64,
    ref_h:   i64,
    xs:      i32,
    ys:      i32,
    x_blk:   i32,
    y_blk:   i32,
    bw_px:   i32,
    bh_px:   i32,
    pw:      i64,
    ph:      i64,
    mi_x:    i32,
    mi_y:    i32,
    ssx:     i32,
    ssy:     i32,
    ctx:     const Vp9MiContext&,
    mv:      const Vp9Mv&,
    flt:     i32,
    sf:      const Vp9ScaleFactor&,
    avg:     bool,
) {
    let r0 = ref_s * cap;
    let d0 = cur_s * cap;
    guard cap >= 0 && cap <= pbuf.len && r0 >= 0 && r0 <= pbuf.len - cap && d0 >= 0 && d0 <= pbuf.len - cap else { return; }
    let doff: i64 = (ys + y_blk) * dstride + (xs + x_blk);
    vp9_predict_inter_plane(
        pbuf[r0..r0 + cap], rstride, ref_w, ref_h,
        pbuf[d0..d0 + cap], doff, dstride, xs, ys,
        x_blk, y_blk, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy,
        ctx.mb_to_left, ctx.mb_to_right, ctx.mb_to_top, ctx.mb_to_bottom,
        mv.row, mv.col, flt, sf, avg,
    );
}

inline fn vp9_slot_predict_mt_plane_u8(
    w:        Vp9TileWork&,
    plane:    i64,
    slot_idx: i64,
    ref_w:    i64,
    ref_h:    i64,
    xs:       i32,
    ys:       i32,
    xb:       i32,
    yb:       i32,
    pw:       i64,
    ph:       i64,
    ssx:      i32,
    ssy:      i32,
    mv:       const Vp9Mv&,
    flt:      i32,
    avg:      bool,
    dstride:  i64,
) {
    let subpel_x = (mv.col << (1 - ssx)) & 15;
    let subpel_y = (mv.row << (1 - ssy)) & 15;
    let px0:   i64 = xs + xb + ((mv.col << (1 - ssx)) >> 4);
    let py0:   i64 = ys + yb + ((mv.row << (1 - ssy)) >> 4);
    let doff:  i64 = (ys + yb) * dstride + (xs + xb);
    let avg_i: i32 = if avg { 1 } else { 0 };
    if w.mt_zero_copy {
        let dx: i64 = xs + xb;
        let dy: i64 = ys + yb;
        if avg {
            ktv_vp9_mt_copy_intra_border_u8(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, dx, dy, pw, ph, 0, 0, 2, w.zc_blk8[0..0], w.zc_blk8[0..0], w.zc_blk8[..]);
        }
        ktv_vp9_mt_predict_inter_ref_u8(w.mt_ctx_id, plane, slot_idx, ref_w, ref_h, w.zc_blk8[..], 0, pw, px0, py0, flt, subpel_x, subpel_y, pw, ph, avg_i);
        ktv_vp9_mt_copy_intra_border_u8(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, dx, dy, pw, ph, 0, 0, 1, w.zc_blk8[0..0], w.zc_blk8[0..0], w.zc_blk8[..]);
        return;
    }
    if plane == 0 {
        let yc = w.y8_slot_cap;
        guard yc >= 0 && yc <= w.pool_y8.len else { return; }
        ktv_vp9_mt_predict_inter_ref_u8(w.mt_ctx_id, plane, slot_idx, ref_w, ref_h, w.pool_y8[0..yc], doff, dstride, px0, py0, flt, subpel_x, subpel_y, pw, ph, avg_i);
    } else if plane == 1 {
        let uvc = w.uv8_slot_cap;
        guard uvc >= 0 && uvc <= w.pool_u8.len else { return; }
        ktv_vp9_mt_predict_inter_ref_u8(w.mt_ctx_id, plane, slot_idx, ref_w, ref_h, w.pool_u8[0..uvc], doff, dstride, px0, py0, flt, subpel_x, subpel_y, pw, ph, avg_i);
    } else {
        let uvc = w.uv8_slot_cap;
        guard uvc >= 0 && uvc <= w.pool_v8.len else { return; }
        ktv_vp9_mt_predict_inter_ref_u8(w.mt_ctx_id, plane, slot_idx, ref_w, ref_h, w.pool_v8[0..uvc], doff, dstride, px0, py0, flt, subpel_x, subpel_y, pw, ph, avg_i);
    }
}

fn vp9_slot_predict_plane(
    w:        Vp9TileWork&,
    plane:    i64,
    cur_s:    i64,
    slot_idx: i64,
    ref_w:    i64,
    ref_h:    i64,
    xs:       i32,
    ys:       i32,
    xb:       i32,
    yb:       i32,
    bw_px:    i32,
    bh_px:    i32,
    pw:       i64,
    ph:       i64,
    ssx:      i32,
    ssy:      i32,
    ctx:      const Vp9MiContext&,
    mv:       const Vp9Mv&,
    flt:      i32,
    sf:       const Vp9ScaleFactor&,
    avg:      bool,
    bd:       i32,
) {
    let rstride = vp9_slot_stride(w, slot_idx, plane);
    let dstride = vp9_slot_stride(w, cur_s, plane);
    let mi_x = ctx.mi_col * 8;
    let mi_y = ctx.mi_row * 8;
    if bd == 8 {
        if w.mt_ctx_id >= 0 && !sf.scaled {
            vp9_slot_predict_mt_plane_u8(
                w, plane, slot_idx, ref_w, ref_h, xs, ys, xb, yb, pw, ph, ssx, ssy, mv, flt, avg,
                dstride,
            );
            return;
        }
        if plane == 0 {
            vp9_slot_predict_inter_u8(w.pool_y8[..], w.y8_slot_cap, cur_s, slot_idx, rstride, dstride, ref_w, ref_h, xs, ys, xb, yb, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy, ctx, mv, flt, sf, avg);
        } else if plane == 1 {
            vp9_slot_predict_inter_u8(w.pool_u8[..], w.uv8_slot_cap, cur_s, slot_idx, rstride, dstride, ref_w, ref_h, xs, ys, xb, yb, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy, ctx, mv, flt, sf, avg);
        } else {
            vp9_slot_predict_inter_u8(w.pool_v8[..], w.uv8_slot_cap, cur_s, slot_idx, rstride, dstride, ref_w, ref_h, xs, ys, xb, yb, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy, ctx, mv, flt, sf, avg);
        }
        return;
    }
    if w.mt_ctx_id >= 0 && !sf.scaled {
        vp9_slot_predict_mt_plane(
            w, plane, slot_idx, ref_w, ref_h, xs, ys, xb, yb, pw, ph, ssx, ssy, mv, flt, avg, bd,
            dstride,
        );
        return;
    }
    if plane == 0 {
        vp9_slot_predict_inter(w.pool_y[..], w.y_slot_cap, cur_s, slot_idx, rstride, dstride, ref_w, ref_h, xs, ys, xb, yb, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy, ctx, mv, flt, sf, avg, bd);
    } else if plane == 1 {
        vp9_slot_predict_inter(w.pool_u[..], w.uv_slot_cap, cur_s, slot_idx, rstride, dstride, ref_w, ref_h, xs, ys, xb, yb, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy, ctx, mv, flt, sf, avg, bd);
    } else {
        vp9_slot_predict_inter(w.pool_v[..], w.uv_slot_cap, cur_s, slot_idx, rstride, dstride, ref_w, ref_h, xs, ys, xb, yb, bw_px, bh_px, pw, ph, mi_x, mi_y, ssx, ssy, ctx, mv, flt, sf, avg, bd);
    }
}

fn vp9_build_inter_sub8x8_plane(
    w:        Vp9TileWork&,
    cur_s:    i64,
    slot_idx: i64,
    ctx:      const Vp9MiContext&,
    mi:       const Vp9ModeInfo&,
    plane:    i64,
    n4_w:     i64,
    n4_h:     i64,
    ref_idx:  i64,
    ref_w:    i64,
    ref_h:    i64,
    xs:       i32,
    ys:       i32,
    ssx:      i32,
    ssy:      i32,
    sf:       const Vp9ScaleFactor&,
    bd:       i32,
) {
    let bw_px: i32 = (n4_w * 4) as! i32;
    let bh_px: i32 = (n4_h * 4) as! i32;
    var blk: i64 = 0;
    for row in n4_h {
        for col in n4_w {
            let mv = vp9_avg_split_mv(mi, ref_idx, blk, ssx, ssy);
            vp9_slot_predict_plane(w, plane, cur_s, slot_idx, ref_w, ref_h, xs, ys, (col * 4) as! i32, (row * 4) as! i32, bw_px, bh_px, 4, 4, ssx, ssy, ctx, mv, mi.interp_filter, sf, ref_idx == 1, bd);
            blk += 1;
        }
    }
}

fn vp9_build_inter_plane_blk(
    w:       Vp9TileWork&,
    cur_s:   i64,
    hdr:     const Vp9FrameHeader&,
    ctx:     const Vp9MiContext&,
    mi:      const Vp9ModeInfo&,
    plane:   i64,
    n4_w:    i64,
    n4_h:    i64,
    ref_idx: i64,
) -> bool {
    let rf = if ref_idx == 0 { mi.ref0 } else { mi.ref1 };
    guard rf >= 1 && rf <= 3 else { return false; }
    let slot_idx: i64 = hdr.ref_frame_idx[rf - 1];
    if slot_idx < 0 || slot_idx >= VP9_POOL_SLOTS || slot_idx == cur_s || !w.slots[slot_idx].valid { return false; }
    if w.slots[slot_idx].bit_depth != hdr.bit_depth { return false; }
    var sf = Vp9ScaleFactor { .. };
    vp9_setup_scale_factors(sf, w.slots[slot_idx].width, w.slots[slot_idx].height, hdr.width, hdr.height);
    if !sf.valid { return false; }

    let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
    let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
    let ref_w: i64 = (w.slots[slot_idx].width + ssx) >> ssx;
    let ref_h: i64 = (w.slots[slot_idx].height + ssy) >> ssy;
    let xs:    i32 = (ctx.mi_col * 8) >> ssx;
    let ys:    i32 = (ctx.mi_row * 8) >> ssy;
    if mi.sb_type < VP9_BS_8X8 {
        vp9_build_inter_sub8x8_plane(w, cur_s, slot_idx, ctx, mi, plane, n4_w, n4_h, ref_idx, ref_w, ref_h, xs, ys, ssx, ssy, sf, hdr.bit_depth);
        return true;
    }
    let bw_px: i32 = (n4_w * 4) as! i32;
    let bh_px: i32 = (n4_h * 4) as! i32;
    let mv = if ref_idx == 0 { mi.mv0 } else { mi.mv1 };
    vp9_slot_predict_plane(w, plane, cur_s, slot_idx, ref_w, ref_h, xs, ys, 0, 0, bw_px, bh_px, bw_px, bh_px, ssx, ssy, ctx, mv, mi.interp_filter, sf, ref_idx == 1, hdr.bit_depth);
    return true;
}

inline fn vp9_inter_fast_slot_status(
    w:        const Vp9TileWork&,
    cur_s:    i64,
    hdr:      const Vp9FrameHeader&,
    rf:       i32,
    slot_out: i64&,
) -> i32 {
    if rf < 1 || rf > 3 { return -1; }
    let slot_idx: i64 = hdr.ref_frame_idx[rf - 1];
    if slot_idx < 0 || slot_idx >= VP9_POOL_SLOTS || slot_idx == cur_s || !w.slots[slot_idx].valid {
        return -1;
    }
    if w.slots[slot_idx].bit_depth != hdr.bit_depth { return -1; }
    if w.slots[slot_idx].width != hdr.width || w.slots[slot_idx].height != hdr.height { return 0; }
    slot_out = slot_idx;
    return 1;
}

inline fn vp9_build_inter_sb_fast_u8(
    w:        Vp9TileWork&,
    slot_idx: i64,
    cur_s:    i64,
    ys_d:     i64,
    uvs_d:    i64,
    ys_r:     i64,
    uvs_r:    i64,
    hdr:      const Vp9FrameHeader&,
    ctx:      const Vp9MiContext&,
    mi:       const Vp9ModeInfo&,
    bw:       i64,
    bh:       i64,
    mv:       const Vp9Mv&,
    avg_flag: i32,
) {
    if w.mt_zero_copy {
        let zc_cur: i64 = -((w.mt_tile_col as! i64) + 1);
        ktv_vp9_build_inter_sb_unscaled_u8(
            w.mt_ctx_id, slot_idx, zc_cur, w.y8_slot_cap, w.uv8_slot_cap,
            w.pool_y8[0..0], w.pool_u8[0..0], w.pool_v8[0..0],
            ys_d, uvs_d, ys_r, uvs_r, hdr.width, hdr.height, hdr.subsampling_x, hdr.subsampling_y,
            ctx.mi_col * 8, ctx.mi_row * 8, bw * 8, bh * 8, mv.col, mv.row, mi.interp_filter, avg_flag,
        );
        return;
    }
    ktv_vp9_build_inter_sb_unscaled_u8(
        w.mt_ctx_id, slot_idx, cur_s, w.y8_slot_cap, w.uv8_slot_cap,
        w.pool_y8[..], w.pool_u8[..], w.pool_v8[..],
        ys_d, uvs_d, ys_r, uvs_r, hdr.width, hdr.height, hdr.subsampling_x, hdr.subsampling_y,
        ctx.mi_col * 8, ctx.mi_row * 8, bw * 8, bh * 8, mv.col, mv.row, mi.interp_filter, avg_flag,
    );
}

inline fn vp9_build_inter_sb_fast_u16(
    w:        Vp9TileWork&,
    slot_idx: i64,
    cur_s:    i64,
    ys_d:     i64,
    uvs_d:    i64,
    ys_r:     i64,
    uvs_r:    i64,
    hdr:      const Vp9FrameHeader&,
    ctx:      const Vp9MiContext&,
    mi:       const Vp9ModeInfo&,
    bw:       i64,
    bh:       i64,
    mv:       const Vp9Mv&,
    avg_flag: i32,
) {
    if w.mt_zero_copy {
        let zc_cur: i64 = -((w.mt_tile_col as! i64) + 1);
        ktv_vp9_build_inter_sb_unscaled(
            w.mt_ctx_id, slot_idx, zc_cur, w.y_slot_cap, w.uv_slot_cap,
            w.pool_y[0..0], w.pool_u[0..0], w.pool_v[0..0],
            ys_d, uvs_d, ys_r, uvs_r, hdr.width, hdr.height, hdr.subsampling_x, hdr.subsampling_y,
            ctx.mi_col * 8, ctx.mi_row * 8, bw * 8, bh * 8, mv.col, mv.row, mi.interp_filter, avg_flag, hdr.bit_depth,
        );
        return;
    }
    ktv_vp9_build_inter_sb_unscaled(
        w.mt_ctx_id, slot_idx, cur_s, w.y_slot_cap, w.uv_slot_cap,
        w.pool_y[..], w.pool_u[..], w.pool_v[..],
        ys_d, uvs_d, ys_r, uvs_r, hdr.width, hdr.height, hdr.subsampling_x, hdr.subsampling_y,
        ctx.mi_col * 8, ctx.mi_row * 8, bw * 8, bh * 8, mv.col, mv.row, mi.interp_filter, avg_flag, hdr.bit_depth,
    );
}

fn vp9_build_inter_sb_fast(
    w:       Vp9TileWork&,
    cur_s:   i64,
    hdr:     const Vp9FrameHeader&,
    ctx:     const Vp9MiContext&,
    mi:      const Vp9ModeInfo&,
    bw:      i64,
    bh:      i64,
    ref_idx: i64,
) -> i32 {
    let rf = if ref_idx == 0 { mi.ref0 } else { mi.ref1 };
    var slot_idx: i64 = -1;
    let st = vp9_inter_fast_slot_status(w, cur_s, hdr, rf, slot_idx);
    if st <= 0 { return st; }
    let mv = if ref_idx == 0 { mi.mv0 } else { mi.mv1 };
    let ys_d = vp9_slot_stride(w, cur_s, 0);
    let uvs_d = vp9_slot_stride(w, cur_s, 1);
    let ys_r = vp9_slot_stride(w, slot_idx, 0);
    let uvs_r = vp9_slot_stride(w, slot_idx, 1);
    let avg_flag: i32 = if ref_idx == 1 { 1 } else { 0 };
    if hdr.bit_depth == 8 {
        vp9_build_inter_sb_fast_u8(w, slot_idx, cur_s, ys_d, uvs_d, ys_r, uvs_r, hdr, ctx, mi, bw, bh, mv, avg_flag);
    } else {
        vp9_build_inter_sb_fast_u16(w, slot_idx, cur_s, ys_d, uvs_d, ys_r, uvs_r, hdr, ctx, mi, bw, bh, mv, avg_flag);
    }
    return 1;
}

fn vp9_build_inter_ref_planes(
    w:     Vp9TileWork&,
    cur_s: i64,
    hdr:   const Vp9FrameHeader&,
    ctx:   const Vp9MiContext&,
    mi:    const Vp9ModeInfo&,
    bw:    i64,
    bh:    i64,
    r:     i64,
) -> bool {
    for plane in 3 {
        let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
        let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
        let n4_w = (bw << 1) >> ssx;
        let n4_h = (bh << 1) >> ssy;
        if !vp9_build_inter_plane_blk(w, cur_s, hdr, ctx, mi, plane, n4_w, n4_h, r) {
            return false;
        }
    }
    return true;
}

inline fn vp9_build_inter_one_ref(
    w:       Vp9TileWork&,
    cur_s:   i64,
    hdr:     const Vp9FrameHeader&,
    ctx:     const Vp9MiContext&,
    mi:      const Vp9ModeInfo&,
    bw:      i64,
    bh:      i64,
    r:       i64,
    fast_ok: bool,
) -> bool {
    if fast_ok {
        let st = vp9_build_inter_sb_fast(w, cur_s, hdr, ctx, mi, bw, bh, r);
        if st == 1 { return true; }
        if st < 0 { return false; }
    }
    return vp9_build_inter_ref_planes(w, cur_s, hdr, ctx, mi, bw, bh, r);
}

fn vp9_build_inter_sb(
    w:     Vp9TileWork&,
    cur_s: i64,
    hdr:   const Vp9FrameHeader&,
    ctx:   const Vp9MiContext&,
    mi:    const Vp9ModeInfo&,
    bw:    i64,
    bh:    i64,
) -> bool {
    let nref: i64 = if vp9_has_second_ref(mi) { 2 } else { 1 };
    let simd_ok = if w.use_simd >= 0 { w.use_simd != 0 } else { simd_enabled() };
    let fast_ok = simd_ok && mi.sb_type >= VP9_BS_8X8;
    for r in nref {
        if !vp9_build_inter_one_ref(w, cur_s, hdr, ctx, mi, bw, bh, r, fast_ok) { return false; }
    }
    return true;
}

inline fn vp9_plane_tx_bounds(
    hdr:      const Vp9FrameHeader&,
    ctx:      const Vp9MiContext&,
    mi:       const Vp9ModeInfo&,
    plane:    i64,
    bw:       i64,
    bh:       i64,
    tx_out:   i32&,
    n4_w_out: i64&,
    mw_out:   i64&,
    mh_out:   i64&,
) {
    let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
    let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
    tx_out = if plane == 0 { mi.tx_size } else { vp9_uv_tx_size(mi.sb_type, mi.tx_size, ssx, ssy) };
    let n4_w = (bw << 1) >> ssx;
    let n4_h = (bh << 1) >> ssy;
    n4_w_out = n4_w;
    mw_out = n4_w + (if ctx.mb_to_right >= 0 { 0 } else { (ctx.mb_to_right >> (5 + ssx)) as! i64 });
    mh_out = n4_h + (if ctx.mb_to_bottom >= 0 { 0 } else { (ctx.mb_to_bottom >> (5 + ssy)) as! i64 });
}

fn vp9_recon_intra_sb(
    w:            Vp9TileWork&,
    cur_s:        i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) {
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos_ov = pack_pos_ov(d.pos, d.overread_bytes);
    for plane in 3 {
        var tx:   i32 = 0;
        var n4_w: i64 = 0;
        var mw:   i64 = 0;
        var mh:   i64 = 0;
        vp9_plane_tx_bounds(hdr, ctx, mi, plane, bw, bh, tx, n4_w, mw, mh);
        let step: i64 = 1 << tx;
        var r: i64 = 0;
        while r < mh {
            var c: i64 = 0;
            while c < mw {
                vp9_recon_intra_tx(w, cur_s, hdr, counts, ctx, mi, plane, tx, r, c, n4_w, mw, mh, aligned_cols, rng, val, bc, pos_ov, src);
                c += step;
            }
            r += step;
        }
    }
    if mi.skip == 0 {
        d.range = rng;
        d.value = val;
        d.bit_count = bc; unpack_pos_ov(pos_ov, d.pos, d.overread_bytes);
    }
}

inline fn vp9_tx_apply_and_clear_u8(
    dst_plane: u8[:],
    mt_id:     i64,
    mt_tc:     i32,
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    stride:    i64,
    lossless:  bool,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    tx:        i32,
    px:        i64,
    row_y:     i64,
    eob:       i32,
) {
    if mt_id >= 0 {
        ktv_vp9_mt_inv_txfm_add_u8(mt_id, mt_tc, plane, ssx, ssy, px, row_y, dqcoeff, tx, VP9_DCT_DCT, if lossless { 1 } else { 0 }, eob);
    } else {
        vp9_inv_txfm_add(dst_plane, row_y * stride + px, stride, dqcoeff, tx, VP9_DCT_DCT, lossless, eob);
    }
    if eob == 1 {
        if dqcoeff.len > 0 { dqcoeff[0] = 0; }
    } else {
        vp9_clear_dirty_coefs_multi(dqcoeff, tok_cache, tx, VP9_DCT_DCT, eob);
    }
}

inline fn vp9_recon_inter_tx_u8(
    dst_plane: u8[:],
    mt_id:     i64,
    mt_tc:     i32,
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    above_ctx: u8[:],
    left_ctx:  u8[:],
    stride:    i64,
    lossless:  bool,
    counts:    Vp9FrameCounts&,
    upd_cnt:   bool,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    tx:        i32,
    pl:        i64,
    max_eob:   i64,
    dq_dc:     i32,
    dq_ac:     i32,
    dq_shift:  i32,
    x0_base:   i64,
    row_y:     i64,
    ao:        i64,
    lo:        i64,
    step:      i64,
    c:         i64,
    r:         i64,
    mw:        i64,
    mh:        i64,
    lr:        u32&,
    lv:        u64&,
    lbc:       i32&,
    lpo:       i64&,
    src:       const u8[:],
) -> i32 {
    let ctx_sum = vp9_sum_ctx_slice(above_ctx, left_ctx, ao, lo, step);
    let eob = if upd_cnt {
        vp9_decode_coefs_tx_cnt(full_coef, tok_cache, dqcoeff, counts, tx, VP9_DCT_DCT, pl, 1, max_eob, dq_dc, dq_ac, dq_shift, 8, ctx_sum, lr, lv, lbc, lpo, src)
    } else {
        vp9_decode_coefs_tx_nocnt(full_coef, tok_cache, dqcoeff, tx, VP9_DCT_DCT, pl, 1, max_eob, dq_dc, dq_ac, dq_shift, 8, ctx_sum, lr, lv, lbc, lpo, src)
    };
    vp9_store_ctx_slice(above_ctx, left_ctx, ao, lo, step, c, r, mw, mh, if eob > 0 { 1 } else { 0 });
    if eob > 0 {
        vp9_tx_apply_and_clear_u8(dst_plane, mt_id, mt_tc, tok_cache, dqcoeff, stride, lossless, plane, ssx, ssy, tx, x0_base + c * 4, row_y, eob);
    }
    return eob;
}

fn vp9_recon_inter_plane_u8(
    dst_plane:    u8[:],
    mt_id:        i64,
    mt_tc:        i32,
    full_coef:    const u8[:],
    tok_cache:    u8[:],
    dqcoeff:      i32[:],
    above_ctx:    u8[:],
    left_ctx:     u8[:],
    stride:       i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    rng:          u32&,
    val:          u64&,
    bc:           i32&,
    pos_ov:       i64&,
    src:          const u8[:],
) -> i32 {
    let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
    let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
    var tx: i32 = 0; var n4_w: i64 = 0; var mw: i64 = 0; var mh: i64 = 0;
    vp9_plane_tx_bounds(hdr, ctx, mi, plane, bw, bh, tx, n4_w, mw, mh);
    let x0_base:  i64  = (ctx.mi_col * 8) >> ssx;
    let y0_base:  i64  = (ctx.mi_row * 8) >> ssy;
    let step:     i64  = 1 << tx;
    let pl:       i64  = if plane > 0 { 1 } else { 0 };
    let upd_cnt:  bool = !hdr.frame_parallel_decoding;
    let max_eob:  i64  = 16 << ((tx & 3) << 1);
    let dq_shift: i32  = if tx == VP9_TX_32X32 { 1 } else { 0 };
    let si:       i64  = ((mi.segment_id as! i64) & 7) * 2;
    let dq_dc = if plane == 0 { hdr.y_dequant[si] } else { hdr.uv_dequant[si] };
    let dq_ac = if plane == 0 { hdr.y_dequant[si + 1] } else { hdr.uv_dequant[si + 1] };
    let ao_base = vp9_ctx_off_above(plane, aligned_cols, ctx.mi_col, ssx, 0);
    let lo_base = vp9_ctx_off_left(plane, ctx.mi_row, ssy, 0);
    var tot: i32 = 0;
    var lr = rng; var lv = val; var lbc = bc; var lpo = pos_ov;
    var r: i64 = 0;
    while r < mh {
        let lo = lo_base + r;
        let row_y = y0_base + r * 4;
        var c: i64 = 0;
        while c < mw {
            tot += vp9_recon_inter_tx_u8(
                dst_plane, mt_id, mt_tc, full_coef, tok_cache, dqcoeff, above_ctx, left_ctx,
                stride, hdr.lossless, counts, upd_cnt, plane, ssx, ssy, tx, pl, max_eob,
                dq_dc, dq_ac, dq_shift, x0_base, row_y, ao_base + c, lo, step, c, r, mw, mh,
                lr, lv, lbc, lpo, src,
            );
            c += step;
        }
        r += step;
    }
    rng = lr; val = lv; bc = lbc; pos_ov = lpo;
    return tot;
}

inline fn vp9_tx_apply_and_clear_u16(
    dst_plane: u16[:],
    mt_id:     i64,
    mt_tc:     i32,
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    stride:    i64,
    lossless:  bool,
    bd:        i32,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    tx:        i32,
    px:        i64,
    row_y:     i64,
    eob:       i32,
) {
    if mt_id >= 0 {
        ktv_vp9_mt_inv_txfm_add(mt_id, mt_tc, plane, ssx, ssy, px, row_y, dqcoeff, tx, VP9_DCT_DCT, if lossless { 1 } else { 0 }, eob, bd);
    } else {
        vp9_inv_txfm_add_u16(dst_plane, row_y * stride + px, stride, dqcoeff, tx, VP9_DCT_DCT, lossless, eob, bd);
    }
    if eob == 1 {
        if dqcoeff.len > 0 { dqcoeff[0] = 0; }
    } else {
        vp9_clear_dirty_coefs_multi(dqcoeff, tok_cache, tx, VP9_DCT_DCT, eob);
    }
}

inline fn vp9_recon_inter_tx_u16(
    dst_plane: u16[:],
    mt_id:     i64,
    mt_tc:     i32,
    full_coef: const u8[:],
    tok_cache: u8[:],
    dqcoeff:   i32[:],
    above_ctx: u8[:],
    left_ctx:  u8[:],
    stride:    i64,
    lossless:  bool,
    bd:        i32,
    counts:    Vp9FrameCounts&,
    upd_cnt:   bool,
    plane:     i64,
    ssx:       i32,
    ssy:       i32,
    tx:        i32,
    pl:        i64,
    max_eob:   i64,
    dq_dc:     i32,
    dq_ac:     i32,
    dq_shift:  i32,
    x0_base:   i64,
    row_y:     i64,
    ao:        i64,
    lo:        i64,
    step:      i64,
    c:         i64,
    r:         i64,
    mw:        i64,
    mh:        i64,
    lr:        u32&,
    lv:        u64&,
    lbc:       i32&,
    lpo:       i64&,
    src:       const u8[:],
) -> i32 {
    let ctx_sum = vp9_sum_ctx_slice(above_ctx, left_ctx, ao, lo, step);
    let eob = if upd_cnt {
        vp9_decode_coefs_tx_cnt(full_coef, tok_cache, dqcoeff, counts, tx, VP9_DCT_DCT, pl, 1, max_eob, dq_dc, dq_ac, dq_shift, bd, ctx_sum, lr, lv, lbc, lpo, src)
    } else {
        vp9_decode_coefs_tx_nocnt(full_coef, tok_cache, dqcoeff, tx, VP9_DCT_DCT, pl, 1, max_eob, dq_dc, dq_ac, dq_shift, bd, ctx_sum, lr, lv, lbc, lpo, src)
    };
    vp9_store_ctx_slice(above_ctx, left_ctx, ao, lo, step, c, r, mw, mh, if eob > 0 { 1 } else { 0 });
    if eob > 0 {
        vp9_tx_apply_and_clear_u16(dst_plane, mt_id, mt_tc, tok_cache, dqcoeff, stride, lossless, bd, plane, ssx, ssy, tx, x0_base + c * 4, row_y, eob);
    }
    return eob;
}

fn vp9_recon_inter_plane_u16(
    dst_plane:    u16[:],
    mt_id:        i64,
    mt_tc:        i32,
    full_coef:    const u8[:],
    tok_cache:    u8[:],
    dqcoeff:      i32[:],
    above_ctx:    u8[:],
    left_ctx:     u8[:],
    stride:       i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    rng:          u32&,
    val:          u64&,
    bc:           i32&,
    pos_ov:       i64&,
    src:          const u8[:],
) -> i32 {
    let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
    let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
    var tx: i32 = 0; var n4_w: i64 = 0; var mw: i64 = 0; var mh: i64 = 0;
    vp9_plane_tx_bounds(hdr, ctx, mi, plane, bw, bh, tx, n4_w, mw, mh);
    let x0_base:  i64  = (ctx.mi_col * 8) >> ssx;
    let y0_base:  i64  = (ctx.mi_row * 8) >> ssy;
    let step:     i64  = 1 << tx;
    let pl:       i64  = if plane > 0 { 1 } else { 0 };
    let upd_cnt:  bool = !hdr.frame_parallel_decoding;
    let max_eob:  i64  = 16 << ((tx & 3) << 1);
    let dq_shift: i32  = if tx == VP9_TX_32X32 { 1 } else { 0 };
    let si:       i64  = ((mi.segment_id as! i64) & 7) * 2;
    let dq_dc = if plane == 0 { hdr.y_dequant[si] } else { hdr.uv_dequant[si] };
    let dq_ac = if plane == 0 { hdr.y_dequant[si + 1] } else { hdr.uv_dequant[si + 1] };
    let ao_base = vp9_ctx_off_above(plane, aligned_cols, ctx.mi_col, ssx, 0);
    let lo_base = vp9_ctx_off_left(plane, ctx.mi_row, ssy, 0);
    var tot: i32 = 0;
    var lr = rng; var lv = val; var lbc = bc; var lpo = pos_ov;
    var r: i64 = 0;
    while r < mh {
        let lo = lo_base + r;
        let row_y = y0_base + r * 4;
        var c: i64 = 0;
        while c < mw {
            tot += vp9_recon_inter_tx_u16(
                dst_plane, mt_id, mt_tc, full_coef, tok_cache, dqcoeff, above_ctx, left_ctx,
                stride, hdr.lossless, hdr.bit_depth, counts, upd_cnt, plane, ssx, ssy, tx, pl, max_eob,
                dq_dc, dq_ac, dq_shift, x0_base, row_y, ao_base + c, lo, step, c, r, mw, mh,
                lr, lv, lbc, lpo, src,
            );
            c += step;
        }
        r += step;
    }
    rng = lr; val = lv; bc = lbc; pos_ov = lpo;
    return tot;
}

inline fn vp9_recon_inter_plane_8(
    w:            Vp9TileWork&,
    cur_s:        i64,
    stride:       i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    rng:          u32&,
    val:          u64&,
    bc:           i32&,
    pos_ov:       i64&,
    src:          const u8[:],
) -> i32 {
    if w.mt_zero_copy {
        return vp9_recon_inter_plane_u8(w.pool_y8[0..0], w.mt_ctx_id, w.mt_tile_col, w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], w.above_ctx[..], w.left_ctx[..], stride, hdr, counts, ctx, mi, plane, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
    }
    if plane == 0 {
        let yc = w.y8_slot_cap;
        let s0 = vp9_slot_base(w, cur_s, yc);
        guard s0 >= 0 && yc >= 0 && yc <= w.pool_y8.len && s0 <= w.pool_y8.len - yc else { return 0; }
        return vp9_recon_inter_plane_u8(w.pool_y8[s0..s0 + yc], -1, -1, w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], w.above_ctx[..], w.left_ctx[..], stride, hdr, counts, ctx, mi, 0, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
    }
    let uvc = w.uv8_slot_cap;
    let s0 = vp9_slot_base(w, cur_s, uvc);
    if plane == 1 {
        guard s0 >= 0 && uvc >= 0 && uvc <= w.pool_u8.len && s0 <= w.pool_u8.len - uvc else { return 0; }
        return vp9_recon_inter_plane_u8(w.pool_u8[s0..s0 + uvc], -1, -1, w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], w.above_ctx[..], w.left_ctx[..], stride, hdr, counts, ctx, mi, 1, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
    }
    guard s0 >= 0 && uvc >= 0 && uvc <= w.pool_v8.len && s0 <= w.pool_v8.len - uvc else { return 0; }
    return vp9_recon_inter_plane_u8(w.pool_v8[s0..s0 + uvc], -1, -1, w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], w.above_ctx[..], w.left_ctx[..], stride, hdr, counts, ctx, mi, 2, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
}

inline fn vp9_recon_inter_plane_16(
    w:            Vp9TileWork&,
    cur_s:        i64,
    stride:       i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    rng:          u32&,
    val:          u64&,
    bc:           i32&,
    pos_ov:       i64&,
    src:          const u8[:],
) -> i32 {
    if w.mt_zero_copy {
        return vp9_recon_inter_plane_u16(w.pool_y[0..0], w.mt_ctx_id, w.mt_tile_col, w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], w.above_ctx[..], w.left_ctx[..], stride, hdr, counts, ctx, mi, plane, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
    }
    if plane == 0 {
        let yc = w.y_slot_cap;
        let s0 = vp9_slot_base(w, cur_s, yc);
        guard s0 >= 0 && yc >= 0 && yc <= w.pool_y.len && s0 <= w.pool_y.len - yc else { return 0; }
        return vp9_recon_inter_plane_u16(w.pool_y[s0..s0 + yc], -1, -1, w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], w.above_ctx[..], w.left_ctx[..], stride, hdr, counts, ctx, mi, 0, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
    }
    let uvc = w.uv_slot_cap;
    let s0 = vp9_slot_base(w, cur_s, uvc);
    if plane == 1 {
        guard s0 >= 0 && uvc >= 0 && uvc <= w.pool_u.len && s0 <= w.pool_u.len - uvc else { return 0; }
        return vp9_recon_inter_plane_u16(w.pool_u[s0..s0 + uvc], -1, -1, w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], w.above_ctx[..], w.left_ctx[..], stride, hdr, counts, ctx, mi, 1, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
    }
    guard s0 >= 0 && uvc >= 0 && uvc <= w.pool_v.len && s0 <= w.pool_v.len - uvc else { return 0; }
    return vp9_recon_inter_plane_u16(w.pool_v[s0..s0 + uvc], -1, -1, w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], w.above_ctx[..], w.left_ctx[..], stride, hdr, counts, ctx, mi, 2, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
}

fn vp9_recon_inter_plane(
    w:            Vp9TileWork&,
    cur_s:        i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    plane:        i64,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    rng:          u32&,
    val:          u64&,
    bc:           i32&,
    pos_ov:       i64&,
    src:          const u8[:],
) -> i32 {
    let stride = vp9_slot_stride(w, cur_s, plane);
    if hdr.bit_depth == 8 {
        return vp9_recon_inter_plane_8(w, cur_s, stride, hdr, counts, ctx, mi, plane, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
    }
    return vp9_recon_inter_plane_16(w, cur_s, stride, hdr, counts, ctx, mi, plane, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
}

inline fn vp9_recon_inter_tx_zc_u8(
    w:       Vp9TileWork&,
    counts:  Vp9FrameCounts&,
    upd_cnt: bool,
    ll_i32:  i32,
    plane:   i64,
    ssx:     i32,
    ssy:     i32,
    tx:      i32,
    pl:      i64,
    max_eob: i64,
    dq_dc:   i32,
    dq_ac:   i32,
    dq_sh:   i32,
    x0_base: i64,
    row_y:   i64,
    ao:      i64,
    lo:      i64,
    step:    i64,
    c:       i64,
    r:       i64,
    mw:      i64,
    mh:      i64,
    lr:      u32&,
    lv:      u64&,
    lbc:     i32&,
    lpos:    i64&,
    lov:     i64&,
    src:     const u8[:],
) -> i32 {
    let ctx_sum = vp9_sum_ctx_slice(w.above_ctx[..], w.left_ctx[..], ao, lo, step);
    let eob = if upd_cnt {
        vp9_decode_coefs_tx_cnt_unp(w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], counts, tx, VP9_DCT_DCT, pl, 1, max_eob, dq_dc, dq_ac, dq_sh, 8, ctx_sum, lr, lv, lbc, lpos, lov, src)
    } else {
        vp9_decode_coefs_tx_nocnt_unp(w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], tx, VP9_DCT_DCT, pl, 1, max_eob, dq_dc, dq_ac, dq_sh, 8, ctx_sum, lr, lv, lbc, lpos, lov, src)
    };
    vp9_store_ctx_slice(w.above_ctx[..], w.left_ctx[..], ao, lo, step, c, r, mw, mh, if eob > 0 { 1 } else { 0 });
    if eob > 0 {
        ktv_vp9_mt_inv_txfm_add_u8(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0_base + c * 4, row_y, w.dqcoeff[..], tx, VP9_DCT_DCT, ll_i32, eob);
        if eob == 1 {
            w.dqcoeff[0] = 0;
        } else {
            vp9_clear_dirty_coefs_multi(w.dqcoeff[..], w.tok_cache[..], tx, VP9_DCT_DCT, eob);
        }
    }
    return eob;
}

inline fn vp9_recon_inter_plane_zc_u8_loop(
    w:       Vp9TileWork&,
    hdr:     const Vp9FrameHeader&,
    counts:  Vp9FrameCounts&,
    upd_cnt: bool,
    plane:   i64,
    ssx:     i32,
    ssy:     i32,
    tx:      i32,
    pl:      i64,
    max_eob: i64,
    dq_dc:   i32,
    dq_ac:   i32,
    dq_sh:   i32,
    x0_base: i64,
    y0_base: i64,
    ao_base: i64,
    lo_base: i64,
    mw:      i64,
    mh:      i64,
    lr:      u32&,
    lv:      u64&,
    lbc:     i32&,
    lpos:    i64&,
    lov:     i64&,
    src:     const u8[:],
) -> i32 {
    let step:   i64 = 1 << tx;
    let ll_i32: i32 = if hdr.lossless { 1 } else { 0 };
    var tot: i32 = 0;
    var r:   i64 = 0;
    while r < mh {
        let lo = lo_base + r;
        let row_y = y0_base + r * 4;
        var c: i64 = 0;
        while c < mw {
            tot += vp9_recon_inter_tx_zc_u8(
                w, counts, upd_cnt, ll_i32, plane, ssx, ssy, tx, pl, max_eob,
                dq_dc, dq_ac, dq_sh, x0_base, row_y, ao_base + c, lo, step, c, r, mw, mh,
                lr, lv, lbc, lpos, lov, src,
            );
            c += step;
        }
        r += step;
    }
    return tot;
}

inline fn vp9_recon_inter_tx_zc_u16(
    w:       Vp9TileWork&,
    counts:  Vp9FrameCounts&,
    upd_cnt: bool,
    ll_i32:  i32,
    bd:      i32,
    plane:   i64,
    ssx:     i32,
    ssy:     i32,
    tx:      i32,
    pl:      i64,
    max_eob: i64,
    dq_dc:   i32,
    dq_ac:   i32,
    dq_sh:   i32,
    x0_base: i64,
    row_y:   i64,
    ao:      i64,
    lo:      i64,
    step:    i64,
    c:       i64,
    r:       i64,
    mw:      i64,
    mh:      i64,
    lr:      u32&,
    lv:      u64&,
    lbc:     i32&,
    lpos:    i64&,
    lov:     i64&,
    src:     const u8[:],
) -> i32 {
    let ctx_sum = vp9_sum_ctx_slice(w.above_ctx[..], w.left_ctx[..], ao, lo, step);
    let eob = if upd_cnt {
        vp9_decode_coefs_tx_cnt_unp(w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], counts, tx, VP9_DCT_DCT, pl, 1, max_eob, dq_dc, dq_ac, dq_sh, bd, ctx_sum, lr, lv, lbc, lpos, lov, src)
    } else {
        vp9_decode_coefs_tx_nocnt_unp(w.full_coef[..], w.tok_cache[..], w.dqcoeff[..], tx, VP9_DCT_DCT, pl, 1, max_eob, dq_dc, dq_ac, dq_sh, bd, ctx_sum, lr, lv, lbc, lpos, lov, src)
    };
    vp9_store_ctx_slice(w.above_ctx[..], w.left_ctx[..], ao, lo, step, c, r, mw, mh, if eob > 0 { 1 } else { 0 });
    if eob > 0 {
        ktv_vp9_mt_inv_txfm_add(w.mt_ctx_id, w.mt_tile_col, plane, ssx, ssy, x0_base + c * 4, row_y, w.dqcoeff[..], tx, VP9_DCT_DCT, ll_i32, eob, bd);
        if eob == 1 {
            w.dqcoeff[0] = 0;
        } else {
            vp9_clear_dirty_coefs_multi(w.dqcoeff[..], w.tok_cache[..], tx, VP9_DCT_DCT, eob);
        }
    }
    return eob;
}

inline fn vp9_recon_inter_plane_zc_u16_loop(
    w:       Vp9TileWork&,
    hdr:     const Vp9FrameHeader&,
    counts:  Vp9FrameCounts&,
    upd_cnt: bool,
    plane:   i64,
    ssx:     i32,
    ssy:     i32,
    tx:      i32,
    pl:      i64,
    max_eob: i64,
    dq_dc:   i32,
    dq_ac:   i32,
    dq_sh:   i32,
    x0_base: i64,
    y0_base: i64,
    ao_base: i64,
    lo_base: i64,
    mw:      i64,
    mh:      i64,
    lr:      u32&,
    lv:      u64&,
    lbc:     i32&,
    lpos:    i64&,
    lov:     i64&,
    src:     const u8[:],
) -> i32 {
    let step:   i64 = 1 << tx;
    let ll_i32: i32 = if hdr.lossless { 1 } else { 0 };
    let bd = hdr.bit_depth;
    var tot: i32 = 0;
    var r:   i64 = 0;
    while r < mh {
        let lo = lo_base + r;
        let row_y = y0_base + r * 4;
        var c: i64 = 0;
        while c < mw {
            tot += vp9_recon_inter_tx_zc_u16(
                w, counts, upd_cnt, ll_i32, bd, plane, ssx, ssy, tx, pl, max_eob,
                dq_dc, dq_ac, dq_sh, x0_base, row_y, ao_base + c, lo, step, c, r, mw, mh,
                lr, lv, lbc, lpos, lov, src,
            );
            c += step;
        }
        r += step;
    }
    return tot;
}

fn vp9_recon_inter_block_zc_u8(
    w:            Vp9TileWork&,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> i32 {
    let upd_cnt = !hdr.frame_parallel_decoding;
    let si: i64 = ((mi.segment_id as! i64) & 7) * 2;
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    var eob_tot: i32 = 0;
    for plane in 3 {
        let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
        let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
        var tx: i32 = 0; var n4_w: i64 = 0; var mw: i64 = 0; var mh: i64 = 0;
        vp9_plane_tx_bounds(hdr, ctx, mi, plane, bw, bh, tx, n4_w, mw, mh);
        let dq_dc = if plane == 0 { hdr.y_dequant[si] } else { hdr.uv_dequant[si] };
        let dq_ac = if plane == 0 { hdr.y_dequant[si + 1] } else { hdr.uv_dequant[si + 1] };
        eob_tot += vp9_recon_inter_plane_zc_u8_loop(
            w, hdr, counts, upd_cnt, plane, ssx, ssy, tx, if plane > 0 { 1 } else { 0 },
            16 << ((tx & 3) << 1), dq_dc, dq_ac, if tx == VP9_TX_32X32 { 1 } else { 0 },
            (ctx.mi_col * 8) >> ssx, (ctx.mi_row * 8) >> ssy,
            vp9_ctx_off_above(plane, aligned_cols, ctx.mi_col, ssx, 0),
            vp9_ctx_off_left(plane, ctx.mi_row, ssy, 0),
            mw, mh, rng, val, bc, pos, ov, src,
        );
    }
    d.range = rng; d.value = val; d.bit_count = bc; d.pos = pos; d.overread_bytes = ov;
    return eob_tot;
}

fn vp9_recon_inter_block_zc_u16(
    w:            Vp9TileWork&,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> i32 {
    let upd_cnt = !hdr.frame_parallel_decoding;
    let si: i64 = ((mi.segment_id as! i64) & 7) * 2;
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos = d.pos;
    var ov = d.overread_bytes;
    var eob_tot: i32 = 0;
    for plane in 3 {
        let ssx = vp9_plane_ssx(plane, hdr.subsampling_x);
        let ssy = vp9_plane_ssy(plane, hdr.subsampling_y);
        var tx: i32 = 0; var n4_w: i64 = 0; var mw: i64 = 0; var mh: i64 = 0;
        vp9_plane_tx_bounds(hdr, ctx, mi, plane, bw, bh, tx, n4_w, mw, mh);
        let dq_dc = if plane == 0 { hdr.y_dequant[si] } else { hdr.uv_dequant[si] };
        let dq_ac = if plane == 0 { hdr.y_dequant[si + 1] } else { hdr.uv_dequant[si + 1] };
        eob_tot += vp9_recon_inter_plane_zc_u16_loop(
            w, hdr, counts, upd_cnt, plane, ssx, ssy, tx, if plane > 0 { 1 } else { 0 },
            16 << ((tx & 3) << 1), dq_dc, dq_ac, if tx == VP9_TX_32X32 { 1 } else { 0 },
            (ctx.mi_col * 8) >> ssx, (ctx.mi_row * 8) >> ssy,
            vp9_ctx_off_above(plane, aligned_cols, ctx.mi_col, ssx, 0),
            vp9_ctx_off_left(plane, ctx.mi_row, ssy, 0),
            mw, mh, rng, val, bc, pos, ov, src,
        );
    }
    d.range = rng; d.value = val; d.bit_count = bc; d.pos = pos; d.overread_bytes = ov;
    return eob_tot;
}

fn vp9_recon_inter_block_planes(
    w:            Vp9TileWork&,
    cur_s:        i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           const Vp9ModeInfo&,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> i32 {
    var rng = d.range;
    var val = d.value;
    var bc = d.bit_count;
    var pos_ov = pack_pos_ov(d.pos, d.overread_bytes);
    var eob_tot: i32 = 0;
    for plane in 3 {
        eob_tot += vp9_recon_inter_plane(w, cur_s, hdr, counts, ctx, mi, plane, bw, bh, aligned_cols, rng, val, bc, pos_ov, src);
    }
    d.range = rng;
    d.value = val;
    d.bit_count = bc; unpack_pos_ov(pos_ov, d.pos, d.overread_bytes);
    return eob_tot;
}

fn vp9_recon_block_pixels(
    w:            Vp9TileWork&,
    cur_s:        i64,
    hdr:          const Vp9FrameHeader&,
    counts:       Vp9FrameCounts&,
    ctx:          const Vp9MiContext&,
    mi:           Vp9ModeInfo&,
    bw:           i64,
    bh:           i64,
    aligned_cols: i64,
    d:            Vp8BoolDecoder&,
    src:          const u8[:],
) -> bool {
    if !vp9_is_inter_mi(mi) {
        vp9_recon_intra_sb(w, cur_s, hdr, counts, ctx, mi, bw, bh, aligned_cols, d, src);
        return true;
    }
    if !vp9_build_inter_sb(w, cur_s, hdr, ctx, mi, bw, bh) { return false; }
    if mi.skip != 0 { return true; }
    let eob_tot = if w.mt_zero_copy {
        if hdr.bit_depth == 8 {
            vp9_recon_inter_block_zc_u8(w, hdr, counts, ctx, mi, bw, bh, aligned_cols, d, src)
        } else {
            vp9_recon_inter_block_zc_u16(w, hdr, counts, ctx, mi, bw, bh, aligned_cols, d, src)
        }
    } else {
        vp9_recon_inter_block_planes(w, cur_s, hdr, counts, ctx, mi, bw, bh, aligned_cols, d, src)
    };
    if mi.sb_type >= VP9_BS_8X8 && eob_tot == 0 { mi.skip = 1; }
    return true;
}

checkfree inline fn vp9_dec_part_ctx(w: const Vp9TileWork&, mi_row: i32, mi_col: i32, bsl: i32) -> i64 {
    let mc: i64 = mi_col;
    let lr: i64 = mi_row & 7;
    guard mc >= 0 && mc < w.above_seg.len else { return (bsl as! i64) * 4; }
    let a = ((w.above_seg[mc] as! i32) >> bsl) & 1;
    let l = ((w.left_seg[lr] as! i32) >> bsl) & 1;
    return (l * 2 + a) + bsl * 4;
}

checkfree inline fn vp9_dec_update_part_ctx(w: Vp9TileWork&, mi_row: i32, mi_col: i32, subsize: i32, bw: i64) {
    guard subsize >= 0 && subsize < 13 && w.left_seg.len >= 8 else { return; }
    let a = VP9_PART_CTX_ABOVE[subsize];
    let l = VP9_PART_CTX_LEFT[subsize];
    let mc: i64 = mi_col;
    let lr: i64 = mi_row & 7;
    let mc_end = mc + bw;
    guard bw >= 0 && bw <= 8 && mc >= 0 && mc_end >= mc && mc_end <= w.above_seg.len else { return; }
    for i in mc..mc_end { w.above_seg[i] = a; }
    for k in bw { w.left_seg[(lr + k) & 7] = l; }
}

checkfree inline fn vp9_read_part_full(
    probs:  const u8[:],
    po:     i64,
    rng:    u32&,
    val:    u64&,
    bc:     i32&,
    pos_ov: i64&,
    src:    const u8[:],
) -> i32 {
    guard po >= 0 && po < probs.len - 2 else { return VP9_PART_SPLIT; }
    if read_bool_local_p(rng, val, bc, pos_ov, src, probs[po]) == 0 { return VP9_PART_NONE; }
    if read_bool_local_p(rng, val, bc, pos_ov, src, probs[po + 1]) == 0 { return VP9_PART_HORZ; }
    if read_bool_local_p(rng, val, bc, pos_ov, src, probs[po + 2]) == 0 { return VP9_PART_VERT; }
    return VP9_PART_SPLIT;
}

fn vp9_read_partition(
    w:          const Vp9TileWork&,
    probs:      const u8[:],
    counts:     Vp9FrameCounts&,
    update_cnt: bool,
    mi_row:     i32,
    mi_col:     i32,
    has_rows:   bool,
    has_cols:   bool,
    bsl:        i32,
    d:          Vp8BoolDecoder&,
    src:        const u8[:],
) -> i32 {
    let ctx = vp9_dec_part_ctx(w, mi_row, mi_col, bsl);
    let po = ctx * 3;
    guard ctx >= 0 && ctx < 16 && po >= 0 && po + 3 <= probs.len && counts.partition.len >= 64 else { return VP9_PART_SPLIT; }
    var p = VP9_PART_SPLIT;
    var lr = d.range;
    var lv = d.value;
    var lbc = d.bit_count;
    var lpo = pack_pos_ov(d.pos, d.overread_bytes);
    if has_rows && has_cols {
        p = vp9_read_part_full(probs, po, lr, lv, lbc, lpo, src);
    } else if has_cols {
        if read_bool_local_p(lr, lv, lbc, lpo, src, probs[po + 1]) == 0 { p = VP9_PART_HORZ; }
    } else if has_rows {
        if read_bool_local_p(lr, lv, lbc, lpo, src, probs[po + 2]) == 0 { p = VP9_PART_VERT; }
    }
    d.range = lr; d.value = lv; d.bit_count = lbc;
    unpack_pos_ov(lpo, d.pos, d.overread_bytes);
    if update_cnt && p >= 0 && p < 4 { counts.partition[ctx * 4 + p] += 1; }
    return p;
}

inline fn vp9_fill_mi_rect(mi_grid: i32[:], mi_cols: i64, mi_row: i32, mi_col: i32, x_mis: i64, y_mis: i64, cur_idx: i32) {
    guard cur_idx >= 0 && y_mis > 0 && x_mis > 0 && (mi_row + y_mis - 1) * mi_cols + mi_col + x_mis <= mi_grid.len else { return; }
    if x_mis == 1 && y_mis == 1 {
        mi_grid[cur_idx] = cur_idx;
        return;
    }
    if x_mis == 2 && y_mis == 2 {
        let r1 = cur_idx + mi_cols;
        mi_grid[cur_idx] = cur_idx;
        mi_grid[cur_idx + 1] = cur_idx;
        mi_grid[r1] = cur_idx;
        mi_grid[r1 + 1] = cur_idx;
        return;
    }
    for y in y_mis {
        let ro = (mi_row + y) * mi_cols + mi_col;
        for x in x_mis { mi_grid[ro + x] = cur_idx; }
    }
}

inline fn vp9_fill_mi_grid(
    w:         Vp9TileWork&,
    hdr:       const Vp9FrameHeader&,
    ctx:       Vp9MiContext&,
    mi_row:    i32,
    mi_col:    i32,
    bw:        i64,
    bh:        i64,
    x_mis_out: i64&,
    y_mis_out: i64&,
) -> i32 {
    let x_mis: i64 = if bw < hdr.mi_cols - mi_col { bw } else { hdr.mi_cols - mi_col };
    let y_mis: i64 = if bh < hdr.mi_rows - mi_row { bh } else { hdr.mi_rows - mi_row };
    let cur_idx = mi_row * hdr.mi_cols + mi_col;
    vp9_fill_mi_rect(w.mi_grid[..], hdr.mi_cols, mi_row, mi_col, x_mis, y_mis, cur_idx);
    ctx.cur_idx = cur_idx;
    vp9_set_mi_row_col(ctx, w.mi_grid[..], mi_row, bh as! i32, mi_col, bw as! i32);
    x_mis_out = x_mis;
    y_mis_out = y_mis;
    return cur_idx;
}

checkfree inline fn vp9_prev_mv_off(w: const Vp9TileWork&, cur_s: i64, prev_s: i64) -> i64 {
    if prev_s >= 0 && prev_s < VP9_POOL_SLOTS && prev_s != cur_s && w.slots[prev_s].valid {
        return if w.mt_ctx_id >= 0 { w.mv_slot_cap } else { prev_s * w.mv_slot_cap };
    }
    return 0;
}

checkfree inline fn vp9_prev_mv_len(w: const Vp9TileWork&, cur_s: i64, prev_s: i64) -> i64 {
    if prev_s >= 0 && prev_s < VP9_POOL_SLOTS && prev_s != cur_s && w.slots[prev_s].valid {
        return w.slots[prev_s].mi_rows * w.slots[prev_s].mi_cols;
    }
    return 0;
}

struct Vp9TileEnv {
    cur_s:        i64  = 0,
    prev_s:       i64  = -1,
    aligned_cols: i64  = 0,
    cmvo:         i64  = 0,
    pmvo:         i64  = 0,
    pmvl:         i64  = 0,
    n_cur_mi:     i64  = 0,
    update_cnt:   bool = false,
    intra_only:   bool = false,
}

struct Vp9PartTask {
    mi_row:  i32 = 0,
    mi_col:  i32 = 0,
    bsize:   i32 = 0,
    n4x4_l2: i32 = 0,
}

fn vp9_make_tile_env(
    w:            const Vp9TileWork&,
    cur_s:        i64,
    prev_s:       i64,
    hdr:          const Vp9FrameHeader&,
    aligned_cols: i64,
) -> Vp9TileEnv {
    return Vp9TileEnv {
        cur_s:        cur_s,
        prev_s:       prev_s,
        aligned_cols: aligned_cols,
        cmvo:         if w.mt_ctx_id >= 0 { 0 } else { cur_s * w.mv_slot_cap },
        pmvo:         vp9_prev_mv_off(w, cur_s, prev_s),
        pmvl:         vp9_prev_mv_len(w, cur_s, prev_s),
        n_cur_mi:     hdr.mi_rows * hdr.mi_cols,
        update_cnt:   !hdr.frame_parallel_decoding,
        intra_only:   vp9_is_intra_only(hdr),
    };
}

fn vp9_decode_block_env(
    w:      Vp9TileWork&,
    env:    const Vp9TileEnv&,
    hdr:    const Vp9FrameHeader&,
    fc:     const Vp9FrameContext&,
    counts: Vp9FrameCounts&,
    ctx:    Vp9MiContext&,
    mi_row: i32,
    mi_col: i32,
    bsize:  i32,
    bwl:    i32,
    bhl:    i32,
    d:      Vp8BoolDecoder&,
    src:    const u8[:],
) -> bool {
    if bsize < 0 || bsize >= VP9_BS_INVALID { return false; }
    let bw: i64 = 1 << (bwl - 1);
    let bh: i64 = 1 << (bhl - 1);
    var x_mis: i64 = 0;
    var y_mis: i64 = 0;
    let cur_idx = vp9_fill_mi_grid(w, hdr, ctx, mi_row, mi_col, bw, bh, x_mis, y_mis);
    guard cur_idx >= 0 && cur_idx < w.mi_pool.len else { return false; }
    var mi = Vp9ModeInfo { sb_type: bsize };
    let cmvo = env.cmvo;
    let n_cur_mi = env.n_cur_mi;
    let pmvo = env.pmvo;
    let pmvl = env.pmvl;
    let ok_mi = vp9_read_mode_info(
        hdr, fc, counts, ctx, w.mi_pool[..], w.mi_grid[..],
        w.pool_mv0[pmvo..pmvo + pmvl], w.pool_mv1[pmvo..pmvo + pmvl], w.pool_mv_ref[pmvo..pmvo + pmvl],
        w.pool_mv0[cmvo..cmvo + n_cur_mi], w.pool_mv1[cmvo..cmvo + n_cur_mi], w.pool_mv_ref[cmvo..cmvo + n_cur_mi],
        mi, w.cur_seg[..], w.prev_seg[..], d, src, x_mis, y_mis,
    );
    if !ok_mi { return false; }
    if mi.skip != 0 { vp9_reset_skip_ctx(w, hdr, ctx, bw, bh, env.aligned_cols); }
    if !vp9_recon_block_pixels(w, env.cur_s, hdr, counts, ctx, mi, bw, bh, env.aligned_cols, d, src) {
        return false;
    }
    w.mi_pool[cur_idx] = mi;
    return !d.has_overread();
}

fn vp9_decode_rect_part_env(
    w:        Vp9TileWork&,
    env:      const Vp9TileEnv&,
    hdr:      const Vp9FrameHeader&,
    fc:       const Vp9FrameContext&,
    counts:   Vp9FrameCounts&,
    ctx:      Vp9MiContext&,
    mi_row:   i32,
    mi_col:   i32,
    part:     i32,
    subsize:  i32,
    n4x4_l2:  i32,
    n8x8_l2:  i32,
    hbs:      i32,
    has_rows: bool,
    has_cols: bool,
    d:        Vp8BoolDecoder&,
    src:      const u8[:],
) -> bool {
    var bwl = n4x4_l2;
    var bhl = n4x4_l2;
    var dr:    i32 = 0;
    var dc:    i32 = 0;
    var n_blk: i64 = 1;
    if hbs == 0 {
        bwl = 1;
        bhl = 1;
    } else if part == VP9_PART_HORZ {
        bhl = n8x8_l2;
        if has_rows { dr = hbs; n_blk = 2; }
    } else if part != VP9_PART_NONE {
        bwl = n8x8_l2;
        if has_cols { dc = hbs; n_blk = 2; }
    }
    var r = mi_row;
    var c = mi_col;
    for _ in n_blk {
        if !vp9_decode_block_env(w, env, hdr, fc, counts, ctx, r, c, subsize, bwl, bhl, d, src) {
            return false;
        }
        r += dr;
        c += dc;
    }
    return true;
}

inline fn vp9_push_split_tasks(
    stack:   Vp9PartTask[:],
    sp:      i64&,
    mi_row:  i32,
    mi_col:  i32,
    hbs:     i32,
    subsize: i32,
    n8x8_l2: i32,
) -> bool {
    guard sp >= 0 && sp + 4 <= stack.len else { return false; }
    stack[sp] = Vp9PartTask { mi_row: mi_row + hbs, mi_col: mi_col + hbs, bsize: subsize, n4x4_l2: n8x8_l2 };
    stack[sp + 1] = Vp9PartTask { mi_row: mi_row + hbs, mi_col: mi_col, bsize: subsize, n4x4_l2: n8x8_l2 };
    stack[sp + 2] = Vp9PartTask { mi_row: mi_row, mi_col: mi_col + hbs, bsize: subsize, n4x4_l2: n8x8_l2 };
    stack[sp + 3] = Vp9PartTask { mi_row: mi_row, mi_col: mi_col, bsize: subsize, n4x4_l2: n8x8_l2 };
    sp += 4;
    return true;
}

inline fn vp9_step_part_task(
    w:          Vp9TileWork&,
    env:        const Vp9TileEnv&,
    hdr:        const Vp9FrameHeader&,
    fc:         const Vp9FrameContext&,
    counts:     Vp9FrameCounts&,
    ctx:        Vp9MiContext&,
    part_probs: const u8[:],
    stack:      Vp9PartTask[:],
    sp:         i64&,
    t:          Vp9PartTask,
    d:          Vp8BoolDecoder&,
    src:        const u8[:],
) -> bool {
    if t.mi_row >= hdr.mi_rows || t.mi_col >= hdr.mi_cols { return true; }
    let n8x8_l2 = t.n4x4_l2 - 1;
    let num_8x8_wh: i64 = 1 << n8x8_l2;
    let hbs:        i32 = (num_8x8_wh >> 1) as! i32;
    let has_rows = t.mi_row + hbs < hdr.mi_rows;
    let has_cols = t.mi_col + hbs < hdr.mi_cols;
    let part = vp9_read_partition(w, part_probs, counts, env.update_cnt, t.mi_row, t.mi_col, has_rows, has_cols, n8x8_l2, d, src);
    let subsize = VP9_SUBSIZE_LOOKUP[(part * 13 + t.bsize) & 63];
    if hbs > 0 && part == VP9_PART_SPLIT {
        return vp9_push_split_tasks(stack, sp, t.mi_row, t.mi_col, hbs, subsize, n8x8_l2);
    }
    if !vp9_decode_rect_part_env(w, env, hdr, fc, counts, ctx, t.mi_row, t.mi_col, part, subsize, t.n4x4_l2, n8x8_l2, hbs, has_rows, has_cols, d, src) {
        return false;
    }
    if t.bsize >= VP9_BS_8X8 {
        vp9_dec_update_part_ctx(w, t.mi_row, t.mi_col, subsize, num_8x8_wh);
    }
    return true;
}

fn vp9_decode_sb_partitions(
    w:      Vp9TileWork&,
    env:    const Vp9TileEnv&,
    hdr:    const Vp9FrameHeader&,
    fc:     const Vp9FrameContext&,
    counts: Vp9FrameCounts&,
    ctx:    Vp9MiContext&,
    sb_row: i32,
    sb_col: i32,
    d:      Vp8BoolDecoder&,
    src:    const u8[:],
) -> bool {
    var stack: Vp9PartTask[16] = [Vp9PartTask {}; 16];
    stack[0] = Vp9PartTask { mi_row: sb_row, mi_col: sb_col, bsize: VP9_BS_64X64, n4x4_l2: 4 };
    var sp: i64 = 1;
    let part_probs: const u8[:] = if env.intra_only { VP9_KF_PART_PROBS[..] } else { fc.partition_prob[..] };
    while sp > 0 {
        sp -= 1;
        if !vp9_step_part_task(w, env, hdr, fc, counts, ctx, part_probs, stack[..], sp, stack[sp], d, src) {
            return false;
        }
    }
    return true;
}

fn vp9_tile_mv_bounds_ok(w: const Vp9TileWork&, env: const Vp9TileEnv&) -> bool {
    guard env.n_cur_mi >= 0 && env.pmvo >= 0 && env.pmvl >= 0 && env.cmvo >= 0 else { return false; }
    guard env.pmvl <= w.pool_mv0.len && env.pmvo <= w.pool_mv0.len - env.pmvl &&
        env.pmvl <= w.pool_mv1.len && env.pmvo <= w.pool_mv1.len - env.pmvl &&
        env.pmvl <= w.pool_mv_ref.len && env.pmvo <= w.pool_mv_ref.len - env.pmvl else { return false; }
    return env.n_cur_mi <= w.pool_mv0.len && env.cmvo <= w.pool_mv0.len - env.n_cur_mi &&
        env.n_cur_mi <= w.pool_mv1.len && env.cmvo <= w.pool_mv1.len - env.n_cur_mi &&
        env.n_cur_mi <= w.pool_mv_ref.len && env.cmvo <= w.pool_mv_ref.len - env.n_cur_mi;
}

fn vp9_prepare_tile_work(w: Vp9TileWork&, hdr: const Vp9FrameHeader&) -> i64 {
    let n_mi: i64 = hdr.mi_rows * hdr.mi_cols;
    if w.mi_pool.len != n_mi {
        w.mi_pool.clear();
        for _ in n_mi { w.mi_pool.push(Vp9ModeInfo { .. }); }
    }
    vp9_resize_zero_i32(w.mi_grid, n_mi, -1);
    if w.cur_seg.len == n_mi {
        simd_zero_u8(w.cur_seg[..]);
    } else {
        w.cur_seg.clear();
        w.cur_seg.resize(n_mi, 0);
    }
    if w.prev_seg.len != n_mi {
        w.prev_seg.clear();
        w.prev_seg.resize(n_mi, 0);
    }
    let aligned_cols: i64 = (hdr.mi_cols + 7) & ~7;
    if w.above_seg.len == aligned_cols {
        simd_zero_u8(w.above_seg[..]);
    } else {
        w.above_seg.clear();
        w.above_seg.resize(aligned_cols, 0);
    }
    if w.above_ctx.len == aligned_cols * 6 {
        simd_zero_u8(w.above_ctx[..]);
    } else {
        w.above_ctx.clear();
        w.above_ctx.resize(aligned_cols * 6, 0);
    }
    return aligned_cols;
}

fn vp9_read_be32_i64(src: const u8[:], pos: i64) -> i64 {
    guard pos >= 0 && pos + 4 <= src.len else { return 0; }
    let b0: i64 = src[pos];
    let b1: i64 = src[pos + 1];
    let b2: i64 = src[pos + 2];
    let b3: i64 = src[pos + 3];
    return (b0 << 24) | (b1 << 16) | (b2 << 8) | b3;
}

fn vp9_decode_one_tile(
    w:            Vp9TileWork&,
    cur_s:        i64,
    prev_s:       i64,
    hdr:          const Vp9FrameHeader&,
    fc:           const Vp9FrameContext&,
    counts:       Vp9FrameCounts&,
    aligned_cols: i64,
    tile_row:     i32,
    tile_col:     i32,
    ts:           const u8[:],
) -> bool {
    w.use_simd = if simd_enabled() { 1 } else { 0 };
    for k in 1024 {
        w.dqcoeff[k] = 0;
        w.tok_cache[k] = 0;
    }
    var d = Vp8BoolDecoder { .. };
    if !vp9_bool_init(d, ts) { return false; }

    var ctx = Vp9MiContext {
        mi_rows:        hdr.mi_rows,
        mi_cols:        hdr.mi_cols,
        mi_stride:      hdr.mi_cols,
        tile_col_start: vp9_tile_offset(tile_col, hdr.mi_cols, hdr.log2_tile_cols),
        tile_col_end:   vp9_tile_offset(tile_col + 1, hdr.mi_cols, hdr.log2_tile_cols),
        tile_row_start: vp9_tile_offset(tile_row, hdr.mi_rows, hdr.log2_tile_rows),
        tile_row_end:   vp9_tile_offset(tile_row + 1, hdr.mi_rows, hdr.log2_tile_rows),
    };

    let env = vp9_make_tile_env(w, cur_s, prev_s, hdr, aligned_cols);
    if !vp9_tile_mv_bounds_ok(w, env) { return false; }

    var mi_row = ctx.tile_row_start;
    while mi_row < ctx.tile_row_end {
        for i in 48 { w.left_ctx[i] = 0; }
        for i in 8 { w.left_seg[i] = 0; }
        var mi_col = ctx.tile_col_start;
        while mi_col < ctx.tile_col_end {
            if !vp9_decode_sb_partitions(w, env, hdr, fc, counts, ctx, mi_row, mi_col, d, ts) {
                return false;
            }
            mi_col += 8;
        }
        mi_row += 8;
    }
    return !d.has_overread();
}

fn vp9_parse_one_tile_span(
    tile_src: const u8[:],
    pos:      i64&,
    is_last:  bool,
    ts_start: i64&,
    ts_end:   i64&,
) -> bool {
    ts_start = pos;
    ts_end = tile_src.len;
    if !is_last {
        guard pos + 4 <= tile_src.len else { return false; }
        let sz = vp9_read_be32_i64(tile_src, pos);
        pos += 4;
        guard sz > 0 && pos + sz <= tile_src.len else { return false; }
        ts_start = pos;
        ts_end = pos + sz;
        pos += sz;
    } else {
        guard pos < tile_src.len else { return false; }
    }
    return ts_start >= 0 && ts_end >= ts_start && ts_end <= tile_src.len;
}

fn vp9_parse_tile_spans(
    tile_src:  const u8[:],
    tile_rows: i32,
    tile_cols: i32,
    starts:    i64[:],
    ends:      i64[:],
) -> bool {
    let n_tiles: i64 = (tile_rows as! i64) * tile_cols;
    guard n_tiles > 0 && starts.len >= n_tiles && ends.len >= n_tiles else { return false; }
    var pos: i64 = 0;
    var idx: i64 = 0;
    for tr in tile_rows {
        for tc in tile_cols {
            let is_last = (tr == tile_rows - 1) && (tc == tile_cols - 1);
            var ts_start: i64 = 0;
            var ts_end:   i64 = 0;
            if !vp9_parse_one_tile_span(tile_src, pos, is_last, ts_start, ts_end) { return false; }
            starts[idx] = ts_start;
            ends[idx] = ts_end;
            idx += 1;
        }
    }
    return true;
}

// Decodes all tile partitions for one VP9 frame starting past its compressed header.
fn vp9_decode_tiles(
    w:        Vp9TileWork&,
    cur_s:    i64,
    prev_s:   i64,
    hdr:      const Vp9FrameHeader&,
    fc:       const Vp9FrameContext&,
    counts:   Vp9FrameCounts&,
    tile_src: const u8[:],
) -> bool {
    let aligned_cols = vp9_prepare_tile_work(w, hdr);
    vp9_build_full_coef_probs(fc, w.full_coef[..]);

    let tile_rows: i32 = 1 << hdr.log2_tile_rows;
    let tile_cols: i32 = 1 << hdr.log2_tile_cols;
    var starts: i64[64] = [0; 64];
    var ends:   i64[64] = [0; 64];
    let n_tiles: i64 = (tile_rows as! i64) * tile_cols;
    guard n_tiles <= 64 else { return false; }
    if !vp9_parse_tile_spans(tile_src, tile_rows, tile_cols, starts[..], ends[..]) {
        return false;
    }
    var idx: i64 = 0;
    for tr in tile_rows {
        for tc in tile_cols {
            let s = starts[idx];
            let e = ends[idx];
            guard s >= 0 && e >= s && e <= tile_src.len else { return false; }
            if !vp9_decode_one_tile(
                w, cur_s, prev_s, hdr, fc, counts, aligned_cols,
                tr, tc, tile_src[s..e],
            ) {
                return false;
            }
            idx += 1;
        }
    }
    return true;
}

fn vp9_pack_frame_lf_masks(w: Vp9TileWork&, hdr: const Vp9FrameHeader&, lfi: Vp9LfInfo&, sb_rows: i64, sb_cols: i64) {
    vp9_lf_frame_init(lfi, hdr);
    let need_u16 = sb_rows * sb_cols * 72;
    if w.lf_masks_u16.len < need_u16 { w.lf_masks_u16.resize(need_u16, 0); }
    var lfm = Vp9LfMask { .. };
    for r in 0..sb_rows {
        let mi_row = r * 8;
        for c in 0..sb_cols {
            let mi_col = c * 8;
            vp9_setup_mask_sb(hdr, lfi, w.mi_grid[..], hdr.mi_cols, w.mi_pool[..], mi_row, mi_col, lfm);
            vp9_adjust_mask(hdr, mi_row, mi_col, lfm);
            vp9_pack_lf_mask_u16(w.lf_masks_u16[..], (r * sb_cols + c) * 18, lfm);
        }
    }
}

fn vp9_loopfilter_slot_u8(
    w:        Vp9TileWork&,
    hdr:      const Vp9FrameHeader&,
    lfi:      Vp9LfInfo&,
    slot:     i64,
    sb_rows:  i64,
    sb_cols:  i64,
    use_simd: bool,
) {
    let ys = w.slots[slot].y_stride;
    let uvs = w.slots[slot].uv_stride;
    let yo = slot * w.y8_slot_cap;
    let uvo = slot * w.uv8_slot_cap;
    guard yo >= 0 && w.y8_slot_cap >= 0 && yo + w.y8_slot_cap <= w.pool_y8.len else { return; }
    guard uvo >= 0 && w.uv8_slot_cap >= 0 && uvo + w.uv8_slot_cap <= w.pool_u8.len && uvo + w.uv8_slot_cap <= w.pool_v8.len else { return; }
    if use_simd {
        ktv_vp9_lf_frame_u8(
            w.pool_y8[..], yo, ys, w.pool_u8[..], w.pool_v8[..], uvo, uvs,
            w.y8_slot_cap, w.uv8_slot_cap, sb_rows, sb_cols, hdr.mi_rows,
            hdr.subsampling_x, hdr.subsampling_y,
            lfi.lim[..], lfi.mblim[..], lfi.hev_thr[..], w.lf_masks_u16[..],
        );
        return;
    }
    vp9_loop_filter_frame(
        hdr, lfi, w.mi_grid[..], hdr.mi_cols, w.mi_pool[..],
        w.pool_y8[yo..yo + w.y8_slot_cap], ys,
        w.pool_u8[uvo..uvo + w.uv8_slot_cap],
        w.pool_v8[uvo..uvo + w.uv8_slot_cap],
        uvs,
    );
}

fn vp9_loopfilter_slot_u16(
    w:        Vp9TileWork&,
    hdr:      const Vp9FrameHeader&,
    lfi:      Vp9LfInfo&,
    slot:     i64,
    sb_rows:  i64,
    sb_cols:  i64,
    use_simd: bool,
) {
    let ys = w.slots[slot].y_stride;
    let uvs = w.slots[slot].uv_stride;
    let yo = slot * w.y_slot_cap;
    let uvo = slot * w.uv_slot_cap;
    guard yo >= 0 && w.y_slot_cap >= 0 && yo + w.y_slot_cap <= w.pool_y.len else { return; }
    guard uvo >= 0 && w.uv_slot_cap >= 0 && uvo + w.uv_slot_cap <= w.pool_u.len && uvo + w.uv_slot_cap <= w.pool_v.len else { return; }
    if use_simd {
        ktv_vp9_lf_frame_u16(
            w.pool_y[..], yo, ys, w.pool_u[..], w.pool_v[..], uvo, uvs,
            w.y_slot_cap, w.uv_slot_cap, sb_rows, sb_cols, hdr.mi_rows,
            hdr.subsampling_x, hdr.subsampling_y, hdr.bit_depth,
            lfi.lim[..], lfi.mblim[..], lfi.hev_thr[..], w.lf_masks_u16[..],
        );
        return;
    }
    vp9_loop_filter_frame_u16(
        hdr, lfi, w.mi_grid[..], hdr.mi_cols, w.mi_pool[..],
        w.pool_y[yo..yo + w.y_slot_cap], ys,
        w.pool_u[uvo..uvo + w.uv_slot_cap],
        w.pool_v[uvo..uvo + w.uv_slot_cap],
        uvs,
    );
}

fn vp9_loopfilter_slot(w: Vp9TileWork&, hdr: const Vp9FrameHeader&, lfi: Vp9LfInfo&, slot: i64) {
    guard slot >= 0 && slot < VP9_POOL_SLOTS && w.slots[slot].valid else { return; }
    if hdr.lf.filter_level == 0 { return; }
    let use_simd = simd_enabled() && hdr.subsampling_x == hdr.subsampling_y;
    let sb_rows: i64 = (hdr.mi_rows + 7) / 8;
    let sb_cols: i64 = (hdr.mi_cols + 7) / 8;
    if use_simd {
        vp9_pack_frame_lf_masks(w, hdr, lfi, sb_rows, sb_cols);
    }
    if hdr.bit_depth == 8 {
        vp9_loopfilter_slot_u8(w, hdr, lfi, slot, sb_rows, sb_cols, use_simd);
        return;
    }
    vp9_loopfilter_slot_u16(w, hdr, lfi, slot, sb_rows, sb_cols, use_simd);
}
