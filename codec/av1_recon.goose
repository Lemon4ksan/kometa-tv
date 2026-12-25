// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 palette decoding, coefficient entropy decoding, dequantization, and intra/inter reconstruction.
namespace kometa_video;

extern fn ktv_av1_mt_mc_put_u8(
    id:         i64,
    ref_slot:   i64,
    pl:         i32,
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
    pw:         i64,
    ph:         i64,
    dx:         i64,
    dy:         i64,
    pre:        i64,
    post:       i64,
    hmx:        i64,
    hmy:        i64,
    w:          i64,
    h:          i64,
    fh_off:     i64,
    fv_off:     i64,
    mid:        i16[:],
    emu:        u8[:],
) = "ktv_av1_mt_mc_put_u8";

extern fn ktv_av1_mt_mc_prep_u8(
    id:       i64,
    ref_slot: i64,
    pl:       i32,
    tmp:      i16[:],
    pw:       i64,
    ph:       i64,
    dx:       i64,
    dy:       i64,
    pre:      i64,
    post:     i64,
    hmx:      i64,
    hmy:      i64,
    w:        i64,
    h:        i64,
    fh_off:   i64,
    fv_off:   i64,
    mid:      i16[:],
    emu:      u8[:],
) = "ktv_av1_mt_mc_prep_u8";

extern fn ktv_av1_mt_mc_put_u16(
    id:         i64,
    ref_slot:   i64,
    pl:         i32,
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
    pw:         i64,
    ph:         i64,
    dx:         i64,
    dy:         i64,
    pre:        i64,
    post:       i64,
    hmx:        i64,
    hmy:        i64,
    w:          i64,
    h:          i64,
    fh_off:     i64,
    fv_off:     i64,
    mid:        i16[:],
    emu:        u16[:],
    bd:         i32,
    max_px:     i32,
) = "ktv_av1_mt_mc_put_u16";

extern fn ktv_av1_mt_mc_prep_u16(
    id:       i64,
    ref_slot: i64,
    pl:       i32,
    tmp:      i16[:],
    pw:       i64,
    ph:       i64,
    dx:       i64,
    dy:       i64,
    pre:      i64,
    post:     i64,
    hmx:      i64,
    hmy:      i64,
    w:        i64,
    h:        i64,
    fh_off:   i64,
    fv_off:   i64,
    mid:      i16[:],
    emu:      u16[:],
    bd:       i32,
    bias:     i32,
) = "ktv_av1_mt_mc_prep_u16";

extern fn ktv_av1_mt_emu_edge_u8(
    id:         i64,
    ref_slot:   i64,
    pl:         i32,
    bw:         i64,
    bh:         i64,
    pw:         i64,
    ph:         i64,
    x0:         i64,
    y0:         i64,
    dst:        u8[:],
    dst_stride: i64,
) = "ktv_av1_mt_emu_edge_u8";

extern fn ktv_av1_mt_emu_edge_u16(
    id:         i64,
    ref_slot:   i64,
    pl:         i32,
    bw:         i64,
    bh:         i64,
    pw:         i64,
    ph:         i64,
    x0:         i64,
    y0:         i64,
    dst:        u16[:],
    dst_stride: i64,
    bd:         i32,
) = "ktv_av1_mt_emu_edge_u16";

extern fn ktv_av1_mt_dst_read_u8(
    id:         i64,
    pl:         i32,
    x:          i64,
    y:          i64,
    w:          i64,
    h:          i64,
    tx0:        i64,
    ty0:        i64,
    tx1:        i64,
    ty1:        i64,
    dst:        u8[:],
    dst_off:    i64,
    dst_stride: i64,
) = "ktv_av1_mt_dst_read_u8";

extern fn ktv_av1_mt_dst_write_u8(
    id:         i64,
    pl:         i32,
    x:          i64,
    y:          i64,
    w:          i64,
    h:          i64,
    tx0:        i64,
    ty0:        i64,
    tx1:        i64,
    ty1:        i64,
    src:        const u8[:],
    src_off:    i64,
    src_stride: i64,
) = "ktv_av1_mt_dst_write_u8";

extern fn ktv_av1_mt_dst_read_u16(
    id:         i64,
    pl:         i32,
    x:          i64,
    y:          i64,
    w:          i64,
    h:          i64,
    tx0:        i64,
    ty0:        i64,
    tx1:        i64,
    ty1:        i64,
    dst:        u16[:],
    dst_off:    i64,
    dst_stride: i64,
) = "ktv_av1_mt_dst_read_u16";

extern fn ktv_av1_mt_dst_write_u16(
    id:         i64,
    pl:         i32,
    x:          i64,
    y:          i64,
    w:          i64,
    h:          i64,
    tx0:        i64,
    ty0:        i64,
    tx1:        i64,
    ty1:        i64,
    src:        const u16[:],
    src_off:    i64,
    src_stride: i64,
) = "ktv_av1_mt_dst_write_u16";

extern fn ktv_av1_mt_mc_put_dst_u8(
    id:       i64,
    ref_slot: i64,
    pl:       i32,
    x:        i64,
    y:        i64,
    tx0:      i64,
    ty0:      i64,
    tx1:      i64,
    ty1:      i64,
    pw:       i64,
    ph:       i64,
    dx:       i64,
    dy:       i64,
    pre:      i64,
    post:     i64,
    hmx:      i64,
    hmy:      i64,
    w:        i64,
    h:        i64,
    fh_off:   i64,
    fv_off:   i64,
    mid:      i16[:],
    emu:      u8[:],
) = "ktv_av1_mt_mc_put_dst_u8";

extern fn ktv_av1_mt_mc_put_dst_u16(
    id:       i64,
    ref_slot: i64,
    pl:       i32,
    x:        i64,
    y:        i64,
    tx0:      i64,
    ty0:      i64,
    tx1:      i64,
    ty1:      i64,
    pw:       i64,
    ph:       i64,
    dx:       i64,
    dy:       i64,
    pre:      i64,
    post:     i64,
    hmx:      i64,
    hmy:      i64,
    w:        i64,
    h:        i64,
    fh_off:   i64,
    fv_off:   i64,
    mid:      i16[:],
    emu:      u16[:],
    bd:       i32,
    max_px:   i32,
) = "ktv_av1_mt_mc_put_dst_u16";

extern fn ktv_av1_mt_comp_avg_dst_u8(
    id:  i64,
    pl:  i32,
    x:   i64,
    y:   i64,
    tx0: i64,
    ty0: i64,
    tx1: i64,
    ty1: i64,
    t1:  const i16[:],
    t2:  const i16[:],
    w:   i64,
    h:   i64,
) = "ktv_av1_mt_comp_avg_dst_u8";

extern fn ktv_av1_mt_comp_w_avg_dst_u8(
    id:  i64,
    pl:  i32,
    x:   i64,
    y:   i64,
    tx0: i64,
    ty0: i64,
    tx1: i64,
    ty1: i64,
    t1:  const i16[:],
    t2:  const i16[:],
    w:   i64,
    h:   i64,
    wt:  i32,
) = "ktv_av1_mt_comp_w_avg_dst_u8";

extern fn ktv_av1_mt_comp_mask_dst_u8(
    id:       i64,
    pl:       i32,
    x:        i64,
    y:        i64,
    tx0:      i64,
    ty0:      i64,
    tx1:      i64,
    ty1:      i64,
    t1:       const i16[:],
    t2:       const i16[:],
    w:        i64,
    h:        i64,
    mask:     const u8[:],
    mask_off: i64,
) = "ktv_av1_mt_comp_mask_dst_u8";

extern fn ktv_av1_mt_comp_avg_dst_u16(
    id:  i64,
    pl:  i32,
    x:   i64,
    y:   i64,
    tx0: i64,
    ty0: i64,
    tx1: i64,
    ty1: i64,
    t1:  const i16[:],
    t2:  const i16[:],
    w:   i64,
    h:   i64,
    bd:  i32,
) = "ktv_av1_mt_comp_avg_dst_u16";

extern fn ktv_av1_mt_comp_w_avg_dst_u16(
    id:  i64,
    pl:  i32,
    x:   i64,
    y:   i64,
    tx0: i64,
    ty0: i64,
    tx1: i64,
    ty1: i64,
    t1:  const i16[:],
    t2:  const i16[:],
    w:   i64,
    h:   i64,
    wt:  i32,
    bd:  i32,
) = "ktv_av1_mt_comp_w_avg_dst_u16";

extern fn ktv_av1_mt_comp_mask_dst_u16(
    id:       i64,
    pl:       i32,
    x:        i64,
    y:        i64,
    tx0:      i64,
    ty0:      i64,
    tx1:      i64,
    ty1:      i64,
    t1:       const i16[:],
    t2:       const i16[:],
    w:        i64,
    h:        i64,
    mask:     const u8[:],
    mask_off: i64,
    bd:       i32,
) = "ktv_av1_mt_comp_mask_dst_u16";

extern fn ktv_av1_mt_inv_txfm_add_dst_u8(
    id:    i64,
    pl:    i32,
    x:     i64,
    y:     i64,
    tx0:   i64,
    ty0:   i64,
    tx1:   i64,
    ty1:   i64,
    coeff: i32[:],
    tmp:   i32[:],
    w:     i64,
    h:     i64,
    lw:    i32,
    lh:    i32,
    r1d:   i32,
    c1d:   i32,
    shift: i32,
    rect2: i32,
    lcol:  i64,
) = "ktv_av1_mt_inv_txfm_add_dst_u8";

extern fn ktv_av1_mt_inv_txfm_add_dst_u16(
    id:    i64,
    pl:    i32,
    x:     i64,
    y:     i64,
    tx0:   i64,
    ty0:   i64,
    tx1:   i64,
    ty1:   i64,
    coeff: i32[:],
    tmp:   i32[:],
    w:     i64,
    h:     i64,
    lw:    i32,
    lh:    i32,
    r1d:   i32,
    c1d:   i32,
    shift: i32,
    rect2: i32,
    lcol:  i64,
    bd:    i32,
) = "ktv_av1_mt_inv_txfm_add_dst_u16";

extern fn ktv_av1_mt_dc_add_dst_u8(
    id:    i64,
    pl:    i32,
    x:     i64,
    y:     i64,
    tx0:   i64,
    ty0:   i64,
    tx1:   i64,
    ty1:   i64,
    coeff: i32[:],
    w:     i64,
    h:     i64,
    shift: i32,
    rect2: i32,
) = "ktv_av1_mt_dc_add_dst_u8";

extern fn ktv_av1_mt_dc_add_dst_u16(
    id:    i64,
    pl:    i32,
    x:     i64,
    y:     i64,
    tx0:   i64,
    ty0:   i64,
    tx1:   i64,
    ty1:   i64,
    coeff: i32[:],
    w:     i64,
    h:     i64,
    shift: i32,
    rect2: i32,
    bd:    i32,
) = "ktv_av1_mt_dc_add_dst_u16";

fn av1_zc_copy_top_u8(dst: u8[:], doff: i64, top_src: const u8[:], sx0: i64, rw: i64) {
    if sx0 >= 0 && sx0 + rw <= top_src.len && doff >= 0 && doff + rw <= dst.len {
        for i in 0..rw { dst[doff + i] = top_src[sx0 + i]; }
    }
}

fn av1_zc_read_top_edge_u8(
    w:     Av1TileWork&,
    pl:    i32,
    x0:    i64,
    y0:    i64,
    tw_px: i64,
    ce_px: i64,
    has_l: bool,
    tr:    bool,
) {
    let lpad: i64 = if has_l { 1 } else { 0 };
    let rx0 = x0 - lpad;
    let rw = av1_imin64(if tr { tw_px * 2 } else { tw_px }, ce_px - x0) + lpad;
    let doff: i64 = 1 - lpad;
    let sh = if pl != 0 { w.ss_hor } else { 0 };
    let sv = if pl != 0 { w.ss_ver } else { 0 };
    if rw <= 0 { return; }
    if y0 == (w.zc_sb_y0 >> sv) {
        let top_src = if pl == 0 { w.zc_top_y[..] } else if pl == 1 { w.zc_top_u[..] } else { w.zc_top_v[..] };
        av1_zc_copy_top_u8(w.zc_tmp[..], doff, top_src, rx0 - (w.zc_x0 >> sh), rw);
        return;
    }
    ktv_av1_mt_dst_read_u8(w.mt_ctx_id, pl, rx0, y0 - 1, rw, 1, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], doff, 192);
}

fn av1_zc_read_intra_edges_u8(
    w:     Av1TileWork&,
    pl:    i32,
    x0:    i64,
    y0:    i64,
    tw_px: i64,
    th_px: i64,
    ce_px: i64,
    re_px: i64,
    has_l: bool,
    has_t: bool,
    tr:    bool,
    bl:    bool,
) {
    if has_t { av1_zc_read_top_edge_u8(w, pl, x0, y0, tw_px, ce_px, has_l, tr); }
    if has_l {
        let rh = av1_imin64(if bl { th_px * 2 } else { th_px }, re_px - y0);
        if rh > 0 {
            ktv_av1_mt_dst_read_u8(w.mt_ctx_id, pl, x0 - 1, y0, 1, rh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 192, 192);
        }
    }
}

fn av1_zc_copy_top_u16(dst: u16[:], doff: i64, top_src: const u16[:], sx0: i64, rw: i64) {
    if sx0 >= 0 && sx0 + rw <= top_src.len && doff >= 0 && doff + rw <= dst.len {
        for i in 0..rw { dst[doff + i] = top_src[sx0 + i]; }
    }
}

fn av1_zc_read_top_edge_u16(
    w:     Av1TileWork&,
    pl:    i32,
    x0:    i64,
    y0:    i64,
    tw_px: i64,
    ce_px: i64,
    has_l: bool,
    tr:    bool,
) {
    let lpad: i64 = if has_l { 1 } else { 0 };
    let rx0 = x0 - lpad;
    let rw = av1_imin64(if tr { tw_px * 2 } else { tw_px }, ce_px - x0) + lpad;
    let doff: i64 = 1 - lpad;
    let sh = if pl != 0 { w.ss_hor } else { 0 };
    let sv = if pl != 0 { w.ss_ver } else { 0 };
    if rw <= 0 { return; }
    if y0 == (w.zc_sb_y0 >> sv) {
        let top_src = if pl == 0 { w.zc_top_y16[..] } else if pl == 1 { w.zc_top_u16[..] } else { w.zc_top_v16[..] };
        av1_zc_copy_top_u16(w.zc_tmp16[..], doff, top_src, rx0 - (w.zc_x0 >> sh), rw);
        return;
    }
    ktv_av1_mt_dst_read_u16(w.mt_ctx_id, pl, rx0, y0 - 1, rw, 1, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], doff, 192);
}

fn av1_zc_read_intra_edges_u16(
    w:     Av1TileWork&,
    pl:    i32,
    x0:    i64,
    y0:    i64,
    tw_px: i64,
    th_px: i64,
    ce_px: i64,
    re_px: i64,
    has_l: bool,
    has_t: bool,
    tr:    bool,
    bl:    bool,
) {
    if has_t { av1_zc_read_top_edge_u16(w, pl, x0, y0, tw_px, ce_px, has_l, tr); }
    if has_l {
        let rh = av1_imin64(if bl { th_px * 2 } else { th_px }, re_px - y0);
        if rh > 0 {
            ktv_av1_mt_dst_read_u16(w.mt_ctx_id, pl, x0 - 1, y0, 1, rh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 192, 192);
        }
    }
}

fn av1_inv_txfm_add_dst_u8(w: Av1TileWork&, pl: i32, x0: i64, y0: i64, eob: i32, tx: i32, txtp: i32) {
    if txtp == AV1_WHT_WHT {
        ktv_av1_mt_dst_read_u8(w.mt_ctx_id, pl, x0, y0, 4, 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
        av1_wht4x4_add(w.zc_tmp[..], 0, 192, w.cf[..]);
        ktv_av1_mt_dst_write_u8(w.mt_ctx_id, pl, x0, y0, 4, 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
        return;
    }
    guard tx >= 0 && tx < 19 else { return; }
    let d_base: i64 = (tx as! i64) * 8;
    let tw:     i64 = (AV1_TXFM_DIMS[d_base] as! i64) * 4;
    let th:     i64 = (AV1_TXFM_DIMS[d_base + 1] as! i64) * 4;
    let lw:     i32 = AV1_TXFM_DIMS[d_base + 2];
    let lh:     i32 = AV1_TXFM_DIMS[d_base + 3];
    let shift:  i32 = AV1_TX_SHIFT[tx];
    let rect2 = (tw * 2 == th) || (th * 2 == tw);
    let r2: i32 = if rect2 { 1 } else { 0 };
    if txtp == AV1_DCT_DCT && eob < 1 {
        ktv_av1_mt_dc_add_dst_u8(w.mt_ctx_id, pl, x0, y0, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.cf[..], tw, th, shift, r2);
        return;
    }
    let r1d:  i32 = AV1_TX_ROW_1D[txtp];
    let c1d:  i32 = AV1_TX_COL_1D[txtp];
    let sh:   i32 = if th < 32 { th as! i32 } else { 32 };
    let lcol: i64 = av1_last_nonzero_col(w.last_col_lut, tx, eob, r1d, c1d, lw, sh);
    ktv_av1_mt_inv_txfm_add_dst_u8(
        w.mt_ctx_id, pl, x0, y0, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1,
        w.cf[..], w.tmp_tx[..], tw, th, lw, lh, r1d, c1d, shift, r2, lcol,
    );
}

fn av1_inv_txfm_add_dst_u16(w: Av1TileWork&, pl: i32, x0: i64, y0: i64, eob: i32, tx: i32, txtp: i32) {
    if txtp == AV1_WHT_WHT {
        ktv_av1_mt_dst_read_u16(w.mt_ctx_id, pl, x0, y0, 4, 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
        av1_wht4x4_add_u16(w.zc_tmp16[..], 0, 192, w.cf[..], w.bd);
        ktv_av1_mt_dst_write_u16(w.mt_ctx_id, pl, x0, y0, 4, 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
        return;
    }
    guard tx >= 0 && tx < 19 else { return; }
    let d_base: i64 = (tx as! i64) * 8;
    let tw:     i64 = (AV1_TXFM_DIMS[d_base] as! i64) * 4;
    let th:     i64 = (AV1_TXFM_DIMS[d_base + 1] as! i64) * 4;
    let lw:     i32 = AV1_TXFM_DIMS[d_base + 2];
    let lh:     i32 = AV1_TXFM_DIMS[d_base + 3];
    let shift:  i32 = AV1_TX_SHIFT[tx];
    let rect2 = (tw * 2 == th) || (th * 2 == tw);
    let r2: i32 = if rect2 { 1 } else { 0 };
    if txtp == AV1_DCT_DCT && eob < 1 {
        ktv_av1_mt_dc_add_dst_u16(w.mt_ctx_id, pl, x0, y0, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.cf[..], tw, th, shift, r2, w.bd);
        return;
    }
    let r1d:  i32 = AV1_TX_ROW_1D[txtp];
    let c1d:  i32 = AV1_TX_COL_1D[txtp];
    let sh:   i32 = if th < 32 { th as! i32 } else { 32 };
    let lcol: i64 = av1_last_nonzero_col(w.last_col_lut, tx, eob, r1d, c1d, lw, sh);
    ktv_av1_mt_inv_txfm_add_dst_u16(
        w.mt_ctx_id, pl, x0, y0, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1,
        w.cf[..], w.tmp_tx[..], tw, th, lw, lh, r1d, c1d, shift, r2, lcol, w.bd,
    );
}

fn av1_decode_eob(ts: Av1TileState&, src: const u8[:], tx_ctx: i64, sz_ctx: i64, chroma: i64, is_1d: i64) -> i32 {
    var cdf = ts.cdf.coef_eob_bin_1024[chroma * 16..];
    var n_sym: i64 = 10;
    if sz_ctx == 0 {
        cdf = ts.cdf.coef_eob_bin_16[(chroma * 2 + is_1d) * 8..];
        n_sym = 4;
    } else if sz_ctx == 1 {
        cdf = ts.cdf.coef_eob_bin_32[(chroma * 2 + is_1d) * 8..];
        n_sym = 5;
    } else if sz_ctx == 2 {
        cdf = ts.cdf.coef_eob_bin_64[(chroma * 2 + is_1d) * 8..];
        n_sym = 6;
    } else if sz_ctx == 3 {
        cdf = ts.cdf.coef_eob_bin_128[(chroma * 2 + is_1d) * 8..];
        n_sym = 7;
    } else if sz_ctx == 4 {
        cdf = ts.cdf.coef_eob_bin_256[(chroma * 2 + is_1d) * 16..];
        n_sym = 8;
    } else if sz_ctx == 5 {
        cdf = ts.cdf.coef_eob_bin_512[chroma * 16..];
        n_sym = 9;
    }
    var dif = ts.msac.dif;
    var rng = ts.msac.rng;
    var cnt = ts.msac.cnt;
    var pos = ts.msac.pos;
    let upd = ts.msac.allow_update_cdf;
    var eob = av1_msac_decode_symbol_const_reg(dif, rng, cnt, pos, src, cdf, n_sym, upd);
    if eob > 1 {
        let ebin = (eob - 2) as! i64;
        let hi = av1_msac_decode_bool_adapt_reg(dif, rng, cnt, pos, src, ts.cdf.coef_eob_hi_bit[(tx_ctx * 9 + ebin) * 2..], upd);
        ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
        let rest = av1_msac_decode_bools(ts.msac, src, ebin);
        return ((hi | 2) << (ebin as! u32)) | rest;
    }
    ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
    return eob;
}

fn av1_decode_luma_txtp(hdr: const Av1FrameHeader&, ts: Av1TileState&, src: const u8[:], b: const Av1Block&, min_tx: i32, max_tx: i32, intra: bool) -> i32 {
    if intra {
        let ym = if b.y_mode == AV1_FILTER_PRED { AV1_FILTER_TO_YMODE[b.y_angle] as! i64 } else { b.y_mode as! i64 };
        if hdr.reduced_txtp_set || min_tx == AV1_TX_16X16 {
            let idx = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_txtp_intra2[((min_tx as! i64) * 13 + ym) * 8..], 4);
            return AV1_TX_TYPES_PER_SET[idx];
        }
        let idx = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_txtp_intra1[((min_tx as! i64) * 13 + ym) * 8..], 6);
        return AV1_TX_TYPES_PER_SET[idx + 5];
    }
    if hdr.reduced_txtp_set || max_tx == AV1_TX_32X32 {
        let idx = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_txtp_inter3[(min_tx as! i64) * 2..]);
        return (idx - 1) & AV1_IDTX;
    }
    if min_tx == AV1_TX_16X16 {
        let idx = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_txtp_inter2[..], 11);
        return AV1_TX_TYPES_PER_SET[idx + 12];
    }
    let idx = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_txtp_inter1[(min_tx as! i64) * 16..], 15);
    return AV1_TX_TYPES_PER_SET[idx + 24];
}

checkfree inline fn av1_decode_ac_hi_br(
    ts:        Av1TileState&,
    src:       const u8[:],
    tx_ctx_lo: i64,
    chroma:    i64,
    y_flag:    bool,
    mag63:     i32,
) -> i32 {
    let base: i64 = if y_flag { 14 } else { 7 };
    // Invariant(av1_decode_ac_hi_br): clamp mag63 into 0..6 so base + m stays inside the 21-entry coef_br_tok stride.
    // Cost: removing indexes past the current context band into the next plane table.
    let m: i64 = if mag63 > 12 { 6 } else { (mag63 + 1) >> 1 };
    let hi_c = (tx_ctx_lo * 2 + chroma) * 21 + base + m;
    return av1_msac_decode_hi_tok_swar_at(ts.msac, src, ts.cdf.coef_br_tok[..], hi_c);
}

checkfree inline fn av1_decode_ac_hi_br_reg(
    dif_io:    u64&,
    rng_io:    u32&,
    cnt_io:    i32&,
    pos_io:    i64&,
    src:       const u8[:],
    cdf:       u64[:],
    upd:       bool,
    tx_ctx_lo: i64,
    chroma:    i64,
    y_flag:    bool,
    mag63:     i32,
) -> i32 {
    let base: i64 = if y_flag { 14 } else { 7 };
    let m:    i64 = if mag63 > 12 { 6 } else { (mag63 + 1) >> 1 };
    let hi_c = (tx_ctx_lo * 2 + chroma) * 21 + base + m;
    return av1_msac_decode_hi_tok_swar_reg(dif_io, rng_io, cnt_io, pos_io, src, cdf, hi_c, upd);
}

fn av1_decode_eob_tok(
    ts:        Av1TileState&,
    src:       const u8[:],
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    eob:       i32,
    slw:       i32,
    slh:       i32,
    y_flag:    bool,
    ltok:      i32&,
) -> i32 {
    let eob_cdf_base = tx_ctx * 16;
    let ctx0: i64 = 1 + (if eob > (2 << ((slw + slh) as! u32)) { 1 } else { 0 }) +
                        (if eob > (4 << ((slw + slh) as! u32)) { 1 } else { 0 });
    let eob_tok = av1_msac_decode_sym2_reg(ts.msac, src, ts.cdf.coef_eob_base_tok[eob_cdf_base + ctx0 * 4..]);
    if eob_tok == 2 {
        let tok = av1_decode_ac_hi_br(ts, src, tx_ctx_lo, chroma, y_flag, 0);
        ltok = tok + (3 << 6);
        return tok;
    }
    let tok = eob_tok + 1;
    ltok = tok * 0x41;
    return tok;
}

fn av1_write_eob_2d(
    cf:        i32[:],
    levels:    u8[:],
    ts:        Av1TileState&,
    src:       const u8[:],
    scan:      const u16[:],
    eob:       i32,
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    slw:       i32,
    slh:       i32,
    shift:     u32,
    mask:      i64,
) -> i64 {
    let rc_eob: i64 = scan[eob];
    var ltok_eob: i32 = 0;
    let tok_eob = av1_decode_eob_tok(ts, src, tx_ctx, tx_ctx_lo, chroma, eob, slw, slh, ((rc_eob >> shift) | (rc_eob & mask)) > 1, ltok_eob);
    cf[rc_eob] = tok_eob << 11;
    levels[rc_eob] = ltok_eob as! u8;
    return rc_eob;
}

checkfree inline fn av1_ac_2d_ctx(
    lv:         const u8[:],
    stride:     i64,
    xi:         i64,
    yi:         i64,
    lo_sub:     const u8[:],
    hi_mag_out: i32&,
) -> i64 {
    // Defense(SliceBounds): validate minimum lengths on levels, stride, and offset lookup slices before 2D AC context reads.
    // Cost: removing exposes bounds traps on malformed or undersized tile context slices.
    guard lv.len >= 65 && stride >= 4 && stride <= 32 && lo_sub.len >= 25 else {
        hi_mag_out = 0;
        return 0;
    }
    var mag: i32 = (lv[1] as! i32) + lv[stride] + lv[stride + 1];
    hi_mag_out = mag;
    mag += (lv[2] as! i32) + lv[2 * stride];
    let cx:     i64 = av1_iclip64(xi, 0, 4);
    let cy:     i64 = av1_iclip64(yi, 0, 4);
    let hi_lvl: i64 = (mag + 64) >> 7;
    let hi_c:   i64 = av1_iclip64(hi_lvl, 0, 4);
    let lo_idx: i64 = cy * 5 + cx;
    guard lo_idx >= 0 && lo_idx < lo_sub.len else { return 0; }
    return lo_sub[lo_idx] + hi_c;
}

checkfree inline fn av1_ac_2d_ctx_at(
    levels:     const u8[:],
    rc_i:       i64,
    stride:     i64,
    xi:         i64,
    yi:         i64,
    lo_sub:     const u8[:],
    hi_mag_out: i32&,
) -> i64 {
    var mag: i32 = (levels[rc_i + 1] as! i32) + levels[rc_i + stride] + levels[rc_i + stride + 1];
    hi_mag_out = mag;
    mag += (levels[rc_i + 2] as! i32) + levels[rc_i + 2 * stride];
    let cx:     i64 = if xi < 4 { xi } else { 4 };
    let cy:     i64 = if yi < 4 { yi } else { 4 };
    let hi_lvl: i64 = (mag + 64) >> 7;
    let hi_c:   i64 = if hi_lvl < 4 { hi_lvl } else { 4 };
    let lo_idx: i64 = cy * 5 + cx;
    guard lo_idx >= 0 && lo_idx < lo_sub.len else { return 0; }
    return lo_sub[lo_idx] + hi_c;
}

checkfree inline fn av1_ac_decode_nonzero_at(
    levels:    u8[:],
    loff:      i64,
    t_in:      i32,
    dif:       u64&,
    rng:       u32&,
    cnt:       i32&,
    pos:       i64&,
    src:       const u8[:],
    cdf_br:    u64[:],
    upd:       bool,
    tx_ctx_lo: i64,
    chroma:    i64,
    y_flag:    bool,
    hi_mag:    i32,
) -> i32 {
    var t = t_in;
    if t == 3 {
        t = av1_decode_ac_hi_br_reg(dif, rng, cnt, pos, src, cdf_br, upd, tx_ctx_lo, chroma, y_flag, hi_mag & 63);
        levels[loff] = (t + (3 << 6)) as! u8;
        return t;
    }
    levels[loff] = (t * 0x41) as! u8;
    return t;
}

checkfree fn av1_ac_hi_br_slow(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    loff:      i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    y_flag:    bool,
    hi_mag:    i32,
) -> i32 {
    guard loff >= 0 && loff < levels.len else { return 3; }
    let cdf_br = ts.cdf.coef_br_tok[..];
    var dif = ts.msac.dif;
    var rng = ts.msac.rng;
    var cnt = ts.msac.cnt;
    var pos = ts.msac.pos;
    let upd = ts.msac.allow_update_cdf;
    let t = av1_decode_ac_hi_br_reg(dif, rng, cnt, pos, src, cdf_br, upd, tx_ctx_lo, chroma, y_flag, hi_mag & 63);
    ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
    levels[loff] = (t + (3 << 6)) as! u8;
    return t;
}

checkfree inline fn av1_ac_2d_lo_sq(rc_i: i64, shift: u32, mask: i64) -> i64 {
    let d = (rc_i >> shift) + (rc_i & mask);
    if d >= 4 { return 21; }
    if d >= 2 { return 6; }
    if d == 1 { return 1; }
    return 0;
}

checkfree inline fn av1_ac_2d_lo_ctx_nsq(a: i64, b: i64, base_1: i64) -> i64 {
    if a < 2 { return if a == 0 && b == 0 { 0 } else { base_1 }; }
    if a == 2 { return if b <= 1 { 6 } else { 21 }; }
    if a == 3 { return if b == 0 { 6 } else { 21 }; }
    return 21;
}

checkfree inline fn av1_ac_2d_lo_ctx(rc_i: i64, lo_off: i64, shift: u32, mask: i64) -> i64 {
    let xi = rc_i >> shift;
    let yi = rc_i & mask;
    if lo_off == 25 { return av1_ac_2d_lo_ctx_nsq(xi, yi, 16); }
    return av1_ac_2d_lo_ctx_nsq(yi, xi, 11);
}

checkfree inline fn av1_ac_2d_ctx_fast(
    levels:     const u8[:],
    rc_i:       i64,
    lo_off:     i64,
    shift:      u32,
    mask:       i64,
    stride:     i64,
    hi_mag_out: i32&,
) -> i64 {
    var mag: i32 = (levels[rc_i + 1] as! i32) + levels[rc_i + stride] + levels[rc_i + stride + 1];
    hi_mag_out = mag;
    mag += (levels[rc_i + 2] as! i32) + levels[rc_i + 2 * stride];
    let hi_lvl: i64 = (mag + 64) >> 7;
    let hi_c:   i64 = if hi_lvl < 4 { hi_lvl } else { 4 };
    if lo_off == 0 { return av1_ac_2d_lo_sq(rc_i, shift, mask) + hi_c; }
    return av1_ac_2d_lo_ctx(rc_i, lo_off, shift, mask) + hi_c;
}

checkfree inline fn av1_decode_ac_2d_step_upd(
    ts:      Av1TileState&,
    src:     const u8[:],
    levels:  u8[:],
    cf:      i32[:],
    cdf_sub: u64[:],
    dif:     u64&,
    rng:     u32&,
    cnt:     i32&,
    pos:     i64&,
    rc_i:    i64,
    rc_cur:  i64&,
    ctx_key: i32,
    lo_off:  i64,
    shift:   u32,
    mask:    i64,
    stride:  i64,
) -> bool {
    guard levels.len >= 1280 && cf.len >= 1024 && cdf_sub.len >= 26 && rc_i >= 0 && rc_i < 1024 && stride >= 4 && stride <= 32 else {
        return false;
    }
    var hi_mag: i32 = 0;
    let lctx = av1_ac_2d_ctx_fast(levels, rc_i, lo_off, shift, mask, stride, hi_mag);
    if lctx < 0 || lctx > 25 { return false; }
    var t = av1_msac_decode_sym3_swar_upd_bounded(dif, rng, cnt, pos, src, cdf_sub, lctx);
    if t == 0 { return true; }
    if t == 3 {
        ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
        t = av1_ac_hi_br_slow(ts, src, levels, rc_i, ctx_key >> 1, ctx_key & 1, ((rc_i >> shift) | (rc_i & mask)) > 1, hi_mag);
        dif = ts.msac.dif; rng = ts.msac.rng; cnt = ts.msac.cnt; pos = ts.msac.pos;
    } else {
        levels[rc_i] = (t * 0x41) as! u8;
    }
    cf[rc_i] = (t << 11) | (rc_cur as! i32);
    rc_cur = rc_i;
    return true;
}

checkfree inline fn av1_decode_ac_2d_loop_sh_upd_body(
    ts:       Av1TileState&,
    src:      const u8[:],
    levels:   u8[:],
    cf:       i32[:],
    sc:       const u16[:],
    cdf_sub:  u64[:],
    ctx_key:  i32,
    lo_off:   i64,
    shift:    u32,
    rc_start: i64,
) -> i64 {
    let stride: i64 = 1 << shift;
    let mask:   i64 = stride - 1;
    let eob64 = sc.len;
    guard eob64 >= 1 && levels.len >= 1280 && cf.len >= 1024 && cdf_sub.len >= 26 && (lo_off == 0 || lo_off == 25 || lo_off == 50) && stride >= 4 && stride <= 32 else {
        return rc_start;
    }
    var rc_cur = rc_start;
    var dif = ts.msac.dif;
    var rng = ts.msac.rng;
    var cnt = ts.msac.cnt;
    var pos = ts.msac.pos;
    var i = eob64 - 1;
    while i >= 1 {
        let rc_i: i64 = sc[i];
        i -= 1;
        if !av1_decode_ac_2d_step_upd(ts, src, levels, cf, cdf_sub, dif, rng, cnt, pos, rc_i, rc_cur, ctx_key, lo_off, shift, mask, stride) {
            break;
        }
    }
    ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
    return rc_cur;
}

checkfree fn av1_decode_ac_2d_loop_sh4_upd(ts: Av1TileState&, src: const u8[:], levels: u8[:], cf: i32[:], sc: const u16[:], cdf_sub: u64[:], ctx_key: i32, lo_off: i64, rc_start: i64) -> i64 {
    return av1_decode_ac_2d_loop_sh_upd_body(ts, src, levels, cf, sc, cdf_sub, ctx_key, lo_off, 4, rc_start);
}
checkfree fn av1_decode_ac_2d_loop_sh5_upd(ts: Av1TileState&, src: const u8[:], levels: u8[:], cf: i32[:], sc: const u16[:], cdf_sub: u64[:], ctx_key: i32, lo_off: i64, rc_start: i64) -> i64 {
    return av1_decode_ac_2d_loop_sh_upd_body(ts, src, levels, cf, sc, cdf_sub, ctx_key, lo_off, 5, rc_start);
}
checkfree fn av1_decode_ac_2d_loop_sh3_upd(ts: Av1TileState&, src: const u8[:], levels: u8[:], cf: i32[:], sc: const u16[:], cdf_sub: u64[:], ctx_key: i32, lo_off: i64, rc_start: i64) -> i64 {
    return av1_decode_ac_2d_loop_sh_upd_body(ts, src, levels, cf, sc, cdf_sub, ctx_key, lo_off, 3, rc_start);
}
checkfree fn av1_decode_ac_2d_loop_sh2_upd(ts: Av1TileState&, src: const u8[:], levels: u8[:], cf: i32[:], sc: const u16[:], cdf_sub: u64[:], ctx_key: i32, lo_off: i64, rc_start: i64) -> i64 {
    return av1_decode_ac_2d_loop_sh_upd_body(ts, src, levels, cf, sc, cdf_sub, ctx_key, lo_off, 2, rc_start);
}

checkfree inline fn av1_decode_ac_2d_step(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    lo_sub:    const u8[:],
    cdf_sub:   u64[:],
    dif:       u64&,
    rng:       u32&,
    cnt:       i32&,
    pos:       i64&,
    rc_i:      i64,
    rc_cur:    i64&,
    tx_ctx_lo: i64,
    chroma:    i64,
    stride:    i64,
    shift:     u32,
    mask:      i64,
    upd:       bool,
) -> bool {
    guard levels.len >= 1280 && cf.len >= 1024 && lo_sub.len >= 25 && cdf_sub.len >= 26 && rc_i >= 0 && rc_i < 1024 && stride >= 4 && stride <= 32 else {
        return false;
    }
    let xi = rc_i >> shift;
    let yi = rc_i & mask;
    var hi_mag: i32 = 0;
    let lctx = av1_ac_2d_ctx_at(levels, rc_i, stride, xi, yi, lo_sub, hi_mag);
    var t = av1_msac_decode_sym3_swar_reg(dif, rng, cnt, pos, src, cdf_sub, lctx, upd);
    if t == 0 { return true; }
    if t == 3 {
        ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
        t = av1_ac_hi_br_slow(ts, src, levels, rc_i, tx_ctx_lo, chroma, (xi | yi) > 1, hi_mag);
        dif = ts.msac.dif; rng = ts.msac.rng; cnt = ts.msac.cnt; pos = ts.msac.pos;
    } else {
        levels[rc_i] = (t * 0x41) as! u8;
    }
    cf[rc_i] = (t << 11) | (rc_cur as! i32);
    rc_cur = rc_i;
    return true;
}

checkfree fn av1_decode_ac_2d_loop(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    sc:        const u16[:],
    lo_sub:    const u8[:],
    cdf_sub:   u64[:],
    eob64:     i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    stride:    i64,
    shift:     u32,
    mask:      i64,
    rc_start:  i64,
) -> i64 {
    guard eob64 >= 1 && levels.len >= 1280 && cf.len >= 1024 && sc.len >= eob64 && lo_sub.len >= 25 && cdf_sub.len >= 26 && stride >= 4 && stride <= 32 else {
        return rc_start;
    }
    var rc_cur = rc_start;
    var dif = ts.msac.dif;
    var rng = ts.msac.rng;
    var cnt = ts.msac.cnt;
    var pos = ts.msac.pos;
    let upd = ts.msac.allow_update_cdf;
    var i = eob64 - 1;
    while i >= 1 {
        let rc_i: i64 = sc[i];
        i -= 1;
        if !av1_decode_ac_2d_step(ts, src, levels, cf, lo_sub, cdf_sub, dif, rng, cnt, pos, rc_i, rc_cur, tx_ctx_lo, chroma, stride, shift, mask, upd) {
            break;
        }
    }
    ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
    return rc_cur;
}

inline fn av1_decode_ac_2d_upd_dispatch(
    ts:       Av1TileState&,
    src:      const u8[:],
    levels:   u8[:],
    cf:       i32[:],
    sc:       const u16[:],
    cdf_sub:  u64[:],
    ctx_key:  i32,
    lo_off:   i64,
    shift:    u32,
    rc_start: i64,
) -> i64 {
    if shift == 4 { return av1_decode_ac_2d_loop_sh4_upd(ts, src, levels, cf, sc, cdf_sub, ctx_key, lo_off, rc_start); }
    if shift == 5 { return av1_decode_ac_2d_loop_sh5_upd(ts, src, levels, cf, sc, cdf_sub, ctx_key, lo_off, rc_start); }
    if shift == 3 { return av1_decode_ac_2d_loop_sh3_upd(ts, src, levels, cf, sc, cdf_sub, ctx_key, lo_off, rc_start); }
    return av1_decode_ac_2d_loop_sh2_upd(ts, src, levels, cf, sc, cdf_sub, ctx_key, lo_off, rc_start);
}

fn av1_decode_ac_tokens_2d(
    cf:        i32[:],
    levels:    u8[:],
    ts:        Av1TileState&,
    src:       const u8[:],
    tx:        i32,
    eob:       i32,
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    slw:       i32,
    slh:       i32,
    stride:    i64,
    lo_off:    i64,
) -> i64 {
    let shift: u32 = (slh + 2) as! u32;
    let mask:  i64 = (1 << shift) - 1;
    let scan = av1_scan_table(tx);
    let eob64: i64 = eob;
    guard eob64 > 0 && eob64 < scan.len && cf.len >= 1024 && levels.len >= 1280 else { return 0; }
    let rc_cur = av1_write_eob_2d(cf, levels, ts, src, scan, eob, tx_ctx, tx_ctx_lo, chroma, slw, slh, shift, mask);
    if eob64 < 2 { return rc_cur; }
    let cdf2d = ts.cdf.coef_base_tok_2d[..];
    let lo_tbl = AV1_LO_CTX_OFFSETS[..];
    let cdf_base = tx_ctx * 26;
    // Defense(TableRange): verify scan, level, coefficient, lookup, and CDF slice bounds before entering the 2D AC loop.
    // Cost: removing triggers bounds faults when truncated or bad shift values reach AC decode.
    guard stride >= 4 && stride <= 32 && lo_off >= 0 && lo_off <= 50 && cdf_base >= 0 && cdf_base <= cdf2d.len else { return rc_cur; }
    let cdf_sub = cdf2d[cdf_base..];
    let sc = scan[0..eob64];
    guard cdf_sub.len >= 26 else { return rc_cur; }
    if ts.msac.allow_update_cdf && shift >= 2 && shift <= 5 {
        let ctx_key: i32 = ((tx_ctx_lo as! i32) << 1) | (chroma as! i32);
        return av1_decode_ac_2d_upd_dispatch(ts, src, levels, cf, sc, cdf_sub, ctx_key, lo_off, shift, rc_cur);
    }
    let lo_sub = lo_tbl[lo_off..];
    guard lo_sub.len >= 25 else { return rc_cur; }
    return av1_decode_ac_2d_loop(ts, src, levels, cf, sc, lo_sub, cdf_sub, eob64, tx_ctx_lo, chroma, stride, shift, mask, rc_cur);
}

fn av1_write_eob_1d(
    cf:        i32[:],
    levels:    u8[:],
    ts:        Av1TileState&,
    src:       const u8[:],
    is_h:      bool,
    eob:       i32,
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    slw:       i32,
    slh:       i32,
    stride:    i64,
    shift:     u32,
    mask:      i64,
) -> i64 {
    let eob_i: i64 = eob;
    let x_eob = eob_i & mask;
    let y_eob = eob_i >> shift;
    let rc_eob = if is_h { eob_i } else { (x_eob << ((slh + 2) as! u32)) | y_eob };
    var ltok_eob: i32 = 0;
    let tok_eob = av1_decode_eob_tok(ts, src, tx_ctx, tx_ctx_lo, chroma, eob, slw, slh, y_eob != 0, ltok_eob);
    cf[rc_eob] = tok_eob << 11;
    levels[x_eob * stride + y_eob] = ltok_eob as! u8;
    return rc_eob;
}

checkfree inline fn av1_ac_1d_ctx_at(levels: const u8[:], loff: i64, yi: i64, hi_mag_out: i32&) -> i64 {
    let hi_mag: i32 = (levels[loff + 1] as! i32) + levels[loff + 16] + levels[loff + 2];
    hi_mag_out = hi_mag;
    let mag:    i32 = hi_mag + levels[loff + 3] + levels[loff + 4];
    let cy:     i64 = if yi < 2 { yi } else { 2 };
    let hi_lvl: i64 = (mag + 64) >> 7;
    return cy * 5 + (if hi_lvl < 4 { hi_lvl } else { 4 });
}

checkfree inline fn av1_decode_ac_1d_step_upd(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    cdf_sub:   u64[:],
    dif:       u64&,
    rng:       u32&,
    cnt:       i32&,
    pos:       i64&,
    loff:      i64,
    rc_i:      i64,
    rc_cur:    i64&,
    yi:        i64,
    tx_ctx_lo: i64,
    chroma:    i64,
) -> bool {
    guard levels.len >= 1280 && cf.len >= 1024 && cdf_sub.len >= 15 && loff >= 0 && loff < 1024 && rc_i >= 0 && rc_i < 1024 else { return false; }
    var hi_mag: i32 = 0;
    let lctx = av1_ac_1d_ctx_at(levels, loff, yi, hi_mag);
    if lctx < 0 || lctx > 14 { return false; }
    var t = av1_msac_decode_sym3_swar_upd_bounded(dif, rng, cnt, pos, src, cdf_sub, lctx);
    if t != 0 {
        if t == 3 {
            ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
            t = av1_ac_hi_br_slow(ts, src, levels, loff, tx_ctx_lo, chroma, yi != 0, hi_mag);
            dif = ts.msac.dif; rng = ts.msac.rng; cnt = ts.msac.cnt; pos = ts.msac.pos;
        } else {
            levels[loff] = (t * 0x41) as! u8;
        }
        cf[rc_i] = (t << 11) | (rc_cur as! i32);
        rc_cur = rc_i;
    }
    return true;
}

checkfree inline fn av1_decode_ac_1d_step_noupd(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    cdf_sub:   u64[:],
    dif:       u64&,
    rng:       u32&,
    cnt:       i32&,
    pos:       i64&,
    loff:      i64,
    rc_i:      i64,
    rc_cur:    i64&,
    yi:        i64,
    tx_ctx_lo: i64,
    chroma:    i64,
) -> bool {
    guard levels.len >= 1280 && cf.len >= 1024 && cdf_sub.len >= 15 && loff >= 0 && loff < 1024 && rc_i >= 0 && rc_i < 1024 else { return false; }
    var hi_mag: i32 = 0;
    let lctx = av1_ac_1d_ctx_at(levels, loff, yi, hi_mag);
    if lctx < 0 || lctx > 14 { return false; }
    var t = av1_msac_decode_sym3_swar_reg(dif, rng, cnt, pos, src, cdf_sub, lctx, false);
    if t != 0 {
        if t == 3 {
            ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
            t = av1_ac_hi_br_slow(ts, src, levels, loff, tx_ctx_lo, chroma, yi != 0, hi_mag);
            dif = ts.msac.dif; rng = ts.msac.rng; cnt = ts.msac.cnt; pos = ts.msac.pos;
        } else {
            levels[loff] = (t * 0x41) as! u8;
        }
        cf[rc_i] = (t << 11) | (rc_cur as! i32);
        rc_cur = rc_i;
    }
    return true;
}

checkfree fn av1_decode_ac_1d_h_upd(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    cdf_sub:   u64[:],
    eob64:     i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    shift:     u32,
    mask:      i64,
    rc_start:  i64,
) -> i64 {
    guard levels.len >= 1280 && cf.len >= 1024 && cdf_sub.len >= 15 && eob64 <= 1024 else { return rc_start; }
    var dif = ts.msac.dif;
    var rng = ts.msac.rng;
    var cnt = ts.msac.cnt;
    var pos = ts.msac.pos;
    var rc_cur = rc_start;
    var i = eob64 - 1;
    var xi = i & mask;
    var yi = i >> shift;
    while i >= 1 {
        if !av1_decode_ac_1d_step_upd(ts, src, levels, cf, cdf_sub, dif, rng, cnt, pos, xi * 16 + yi, i, rc_cur, yi, tx_ctx_lo, chroma) { break; }
        i -= 1; xi -= 1;
        if xi < 0 { xi = mask; yi -= 1; }
    }
    ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
    return rc_cur;
}

checkfree fn av1_decode_ac_1d_h_noupd(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    cdf_sub:   u64[:],
    eob64:     i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    shift:     u32,
    mask:      i64,
    rc_start:  i64,
) -> i64 {
    guard levels.len >= 1280 && cf.len >= 1024 && cdf_sub.len >= 15 && eob64 <= 1024 else { return rc_start; }
    var dif = ts.msac.dif;
    var rng = ts.msac.rng;
    var cnt = ts.msac.cnt;
    var pos = ts.msac.pos;
    var rc_cur = rc_start;
    var i = eob64 - 1;
    var xi = i & mask;
    var yi = i >> shift;
    while i >= 1 {
        if !av1_decode_ac_1d_step_noupd(ts, src, levels, cf, cdf_sub, dif, rng, cnt, pos, xi * 16 + yi, i, rc_cur, yi, tx_ctx_lo, chroma) { break; }
        i -= 1; xi -= 1;
        if xi < 0 { xi = mask; yi -= 1; }
    }
    ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
    return rc_cur;
}

checkfree fn av1_decode_ac_1d_h_loop(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    cdf_sub:   u64[:],
    eob64:     i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    shift:     u32,
    mask:      i64,
    rc_start:  i64,
) -> i64 {
    if ts.msac.allow_update_cdf {
        return av1_decode_ac_1d_h_upd(ts, src, levels, cf, cdf_sub, eob64, tx_ctx_lo, chroma, shift, mask, rc_start);
    }
    return av1_decode_ac_1d_h_noupd(ts, src, levels, cf, cdf_sub, eob64, tx_ctx_lo, chroma, shift, mask, rc_start);
}

fn av1_decode_ac_tokens_1d_h(
    cf:        i32[:],
    levels:    u8[:],
    ts:        Av1TileState&,
    src:       const u8[:],
    eob:       i32,
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    stride:    i64,
    shift:     u32,
    mask:      i64,
    rc_start:  i64,
) -> i64 {
    let cdf1d = ts.cdf.coef_base_tok_1d[..];
    let cdf_base = tx_ctx * 15;
    let eob64: i64 = eob;
    guard eob64 > 0 && levels.len >= 1280 && cf.len >= 1024 && eob64 <= cf.len && stride == 16 && cdf_base >= 0 && cdf_base <= cdf1d.len else { return rc_start; }
    let cdf_sub = cdf1d[cdf_base..];
    guard cdf_sub.len >= 15 else { return rc_start; }
    return av1_decode_ac_1d_h_loop(ts, src, levels, cf, cdf_sub, eob64, tx_ctx_lo, chroma, shift, mask, rc_start);
}

checkfree fn av1_decode_ac_1d_v_upd(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    cdf_sub:   u64[:],
    eob64:     i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    shift2:    u32,
    shift:     u32,
    mask:      i64,
    rc_start:  i64,
) -> i64 {
    guard levels.len >= 1280 && cf.len >= 1024 && cdf_sub.len >= 15 && eob64 <= 1024 else { return rc_start; }
    var dif = ts.msac.dif;
    var rng = ts.msac.rng;
    var cnt = ts.msac.cnt;
    var pos = ts.msac.pos;
    var rc_cur = rc_start;
    var i = eob64 - 1;
    var xi = i & mask;
    var yi = i >> shift;
    while i >= 1 {
        if !av1_decode_ac_1d_step_upd(ts, src, levels, cf, cdf_sub, dif, rng, cnt, pos, xi * 16 + yi, (xi << shift2) | yi, rc_cur, yi, tx_ctx_lo, chroma) { break; }
        i -= 1; xi -= 1;
        if xi < 0 { xi = mask; yi -= 1; }
    }
    ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
    return rc_cur;
}

checkfree fn av1_decode_ac_1d_v_noupd(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    cdf_sub:   u64[:],
    eob64:     i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    shift2:    u32,
    shift:     u32,
    mask:      i64,
    rc_start:  i64,
) -> i64 {
    guard levels.len >= 1280 && cf.len >= 1024 && cdf_sub.len >= 15 && eob64 <= 1024 else { return rc_start; }
    var dif = ts.msac.dif;
    var rng = ts.msac.rng;
    var cnt = ts.msac.cnt;
    var pos = ts.msac.pos;
    var rc_cur = rc_start;
    var i = eob64 - 1;
    var xi = i & mask;
    var yi = i >> shift;
    while i >= 1 {
        if !av1_decode_ac_1d_step_noupd(ts, src, levels, cf, cdf_sub, dif, rng, cnt, pos, xi * 16 + yi, (xi << shift2) | yi, rc_cur, yi, tx_ctx_lo, chroma) { break; }
        i -= 1; xi -= 1;
        if xi < 0 { xi = mask; yi -= 1; }
    }
    ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
    return rc_cur;
}

checkfree fn av1_decode_ac_1d_v_loop(
    ts:        Av1TileState&,
    src:       const u8[:],
    levels:    u8[:],
    cf:        i32[:],
    cdf_sub:   u64[:],
    eob64:     i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    shift2:    u32,
    shift:     u32,
    mask:      i64,
    rc_start:  i64,
) -> i64 {
    if ts.msac.allow_update_cdf {
        return av1_decode_ac_1d_v_upd(ts, src, levels, cf, cdf_sub, eob64, tx_ctx_lo, chroma, shift2, shift, mask, rc_start);
    }
    return av1_decode_ac_1d_v_noupd(ts, src, levels, cf, cdf_sub, eob64, tx_ctx_lo, chroma, shift2, shift, mask, rc_start);
}

fn av1_decode_ac_tokens_1d_v(
    cf:        i32[:],
    levels:    u8[:],
    ts:        Av1TileState&,
    src:       const u8[:],
    eob:       i32,
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    slh:       i32,
    stride:    i64,
    shift:     u32,
    mask:      i64,
    rc_start:  i64,
) -> i64 {
    let shift2: u32 = (slh + 2) as! u32;
    let cdf1d = ts.cdf.coef_base_tok_1d[..];
    let cdf_base = tx_ctx * 15;
    let eob64: i64 = eob;
    guard eob64 > 0 && levels.len >= 1280 && cf.len >= 1024 && stride == 16 && cdf_base >= 0 && cdf_base <= cdf1d.len else { return rc_start; }
    let cdf_sub = cdf1d[cdf_base..];
    guard cdf_sub.len >= 15 else { return rc_start; }
    return av1_decode_ac_1d_v_loop(ts, src, levels, cf, cdf_sub, eob64, tx_ctx_lo, chroma, shift2, shift, mask, rc_start);
}

fn av1_decode_ac_tokens_1d(
    cf:        i32[:],
    levels:    u8[:],
    ts:        Av1TileState&,
    src:       const u8[:],
    tx_class:  i32,
    eob:       i32,
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    slw:       i32,
    slh:       i32,
    stride:    i64,
) -> i64 {
    let shift: u32 = ((if tx_class == AV1_TX_CLASS_V { slw } else { slh }) + 2) as! u32;
    let mask:  i64 = (1 << shift) - 1;
    let is_h = tx_class == AV1_TX_CLASS_H;
    let rc_eob = av1_write_eob_1d(cf, levels, ts, src, is_h, eob, tx_ctx, tx_ctx_lo, chroma, slw, slh, stride, shift, mask);
    if is_h {
        return av1_decode_ac_tokens_1d_h(cf, levels, ts, src, eob, tx_ctx, tx_ctx_lo, chroma, stride, shift, mask, rc_eob);
    }
    return av1_decode_ac_tokens_1d_v(cf, levels, ts, src, eob, tx_ctx, tx_ctx_lo, chroma, slh, stride, shift, mask, rc_eob);
}

fn av1_decode_dc_tok(
    levels:    const u8[:],
    ts:        Av1TileState&,
    src:       const u8[:],
    eob:       i32,
    tx_class:  i32,
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    chroma:    i64,
    stride:    i64,
    lo_off:    i64,
) -> i32 {
    if eob == 0 {
        let tok_br = av1_msac_decode_sym2_reg(ts.msac, src, ts.cdf.coef_eob_base_tok[tx_ctx * 16..]);
        if tok_br == 2 {
            return av1_msac_decode_hi_tok_swar_at(ts.msac, src, ts.cdf.coef_br_tok[..], (tx_ctx_lo * 2 + chroma) * 21);
        }
        return 1 + tok_br;
    }
    var mag:    i32 = 0;
    var dc_tok: i32 = 0;
    if tx_class == AV1_TX_CLASS_2D {
        dc_tok = av1_msac_decode_sym3_swar_at(ts.msac, src, ts.cdf.coef_base_tok_2d[..], tx_ctx * 26);
        if dc_tok == 3 {
            mag = (levels[1] as! i32) + levels[stride] + levels[stride + 1];
        }
    } else {
        let dctx = av1_ctx_lo(levels, 0, tx_class, mag, lo_off, 0, 0, stride);
        dc_tok = av1_msac_decode_sym3_swar_at(ts.msac, src, ts.cdf.coef_base_tok_1d[..], tx_ctx * 15 + dctx);
    }
    if dc_tok == 3 {
        let m: i64 = if (mag & 63) > 12 { 6 } else { ((mag & 63) + 1) >> 1 };
        dc_tok = av1_msac_decode_hi_tok_swar_at(ts.msac, src, ts.cdf.coef_br_tok[..], (tx_ctx_lo * 2 + chroma) * 21 + m);
    }
    return dc_tok;
}

checkfree fn av1_dequant_golomb(
    ts:       Av1TileState&,
    src:      const u8[:],
    base:     i32,
    dq_shift: u32,
    sign:     i32,
    bd:       i32,
    tok_out:  i32&,
) -> i32 {
    let tok = (av1_read_golomb(ts.msac, src) + 15) & 0xfffff;
    tok_out = tok;
    let coef_mx: i32 = (1 << (7 + bd)) - 1;
    var dq: i32 = ((((base as! i64) * tok) & 0xffffff) >> dq_shift) as! i32;
    dq = av1_imin(dq, coef_mx + sign);
    return if sign != 0 { -dq } else { dq };
}

checkfree fn av1_dequant_ac_list_noqm(
    cf:       i32[:],
    levels:   u8[:],
    bd:       i32,
    ts:       Av1TileState&,
    src:      const u8[:],
    rc_start: i64,
    ac_dq:    i32,
    dq_shift: u32,
    cul_in:   i32,
) -> i32 {
    guard cf.len >= 1024 && levels.len >= 1024 else { return cul_in; }
    var dif = ts.msac.dif;
    var rng = ts.msac.rng;
    var cnt = ts.msac.cnt;
    var pos = ts.msac.pos;
    var rc = rc_start;
    var cul = cul_in;
    while rc > 0 {
        if rc >= 1024 { break; }
        let rc_tok = cf[rc];
        levels[rc] = 0;
        let sign = av1_msac_decode_bool_equi_reg(dif, rng, cnt, pos, src);
        var tok: i32 = rc_tok >> 11;
        if tok == 15 {
            ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
            cf[rc] = av1_dequant_golomb(ts, src, ac_dq, dq_shift, sign, bd, tok);
            dif = ts.msac.dif; rng = ts.msac.rng; cnt = ts.msac.cnt; pos = ts.msac.pos;
        } else {
            let dq = (ac_dq * tok) >> dq_shift;
            let neg = -dq;
            cf[rc] = if sign != 0 { neg } else { dq };
        }
        cul += tok;
        rc = rc_tok & 0x3ff;
    }
    ts.msac.dif = dif; ts.msac.rng = rng; ts.msac.cnt = cnt; ts.msac.pos = pos;
    return cul;
}

fn av1_dequant_ac_list(
    cf:       i32[:],
    levels:   u8[:],
    bd:       i32,
    ts:       Av1TileState&,
    src:      const u8[:],
    rc_start: i64,
    ac_dq:    i32,
    dq_shift: u32,
    tx:       i32,
    qm_lvl:   i32,
    is_uv:    i32,
    use_qm:   bool,
    cul_in:   i32,
) -> i32 {
    if !use_qm {
        return av1_dequant_ac_list_noqm(cf, levels, bd, ts, src, rc_start, ac_dq, dq_shift, cul_in);
    }
    guard cf.len >= 1024 && levels.len >= 1024 else { return cul_in; }
    var rc = rc_start;
    var cul = cul_in;
    while rc > 0 {
        if rc >= 1024 { break; }
        let rc_tok = cf[rc];
        levels[rc] = 0;
        let sign = av1_msac_decode_bool_equi(ts.msac, src);
        var tok: i32 = rc_tok >> 11;
        let base = (ac_dq * av1_qm_weight(qm_lvl, is_uv, tx, rc) + 16) >> 5;
        if tok == 15 {
            cf[rc] = av1_dequant_golomb(ts, src, base, dq_shift, sign, bd, tok);
        } else {
            let dq = (base * tok) >> dq_shift;
            let neg = -dq;
            cf[rc] = if sign != 0 { neg } else { dq };
        }
        cul += tok;
        rc = rc_tok & 0x3ff;
    }
    return cul;
}

fn av1_resolve_txtp(
    hdr:    const Av1FrameHeader&,
    ts:     Av1TileState&,
    src:    const u8[:],
    tx:     i32,
    b:      const Av1Block&,
    intra:  bool,
    chroma: bool,
    ytxtp:  i32,
) -> i32 {
    if hdr.seg.lossless[b.seg_id] { return AV1_WHT_WHT; }
    let min_tx = AV1_TXFM_DIMS[tx * 8 + 4] as! i32;
    let max_tx = AV1_TXFM_DIMS[tx * 8 + 5] as! i32;
    if max_tx + (if intra { 1 } else { 0 }) >= AV1_TX_64X64 { return AV1_DCT_DCT; }
    if chroma {
        if intra { return AV1_TXTP_FROM_UVMODE[b.uv_mode]; }
        return av1_uv_inter_txtp(max_tx, min_tx, ytxtp);
    }
    if hdr.seg.qidx[b.seg_id] == 0 { return AV1_DCT_DCT; }
    return av1_decode_luma_txtp(hdr, ts, src, b, min_tx, max_tx, intra);
}

inline fn av1_prepare_levels_grid(levels: u8[:], tx: i32, tx_class: i32, stride_out: i64&, lo_off_out: i64&) {
    let lw = AV1_TXFM_DIMS[tx * 8 + 2] as! i32;
    let lh = AV1_TXFM_DIMS[tx * 8 + 3] as! i32;
    let slw = av1_imin(lw, 3);
    let slh = av1_imin(lh, 3);
    let nonsq: i64 = if tx >= AV1_RTX_4X8 { 1 } else { 0 };
    lo_off_out = (nonsq + (tx & nonsq)) * 25;
    let stride: i64 = if tx_class == AV1_TX_CLASS_2D { 4 << (slh as! u32) } else { 16 };
    stride_out = stride;
    let rows: i64 = (if tx_class == AV1_TX_CLASS_H { 4 << (slh as! u32) } else { 4 << (slw as! u32) }) + 2;
    let zcnt: i64 = stride * rows + 4;
    guard zcnt >= 0 && zcnt <= levels.len else { return; }
    fill(levels[..zcnt], 0);
}

fn av1_dequant_dc_coef(
    cf:       i32[:],
    bd:       i32,
    ts:       Av1TileState&,
    src:      const u8[:],
    a:        const u8[:],
    a_off:    i64,
    l:        const u8[:],
    l_off:    i64,
    tx:       i32,
    cflag:    i64,
    dc_dq:    i32,
    dq_shift: u32,
    qm_lvl:   i32,
    use_qm:   bool,
    dc_tok:   i32,
    dc_sign:  i32&,
) -> i32 {
    let sctx_dc = av1_ctx_dc_sign(tx, a, a_off, l, l_off);
    let dcs = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_dc_sign[(cflag * 3 + sctx_dc) * 2..]);
    dc_sign = (dcs - 1) & 0x80;
    var base: i32 = dc_dq;
    if use_qm { base = (base * av1_qm_weight(qm_lvl, cflag as! i32, tx, 0) + 16) >> 5; }
    var dtok = dc_tok;
    if dtok == 15 {
        cf[0] = av1_dequant_golomb(ts, src, base, dq_shift, dcs, bd, dtok);
    } else {
        let dq = (base * dtok) >> dq_shift;
        cf[0] = if dcs != 0 { -dq } else { dq };
    }
    return dtok;
}

fn av1_dequant_coefs(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    hdr:    const Av1FrameHeader&,
    src:    const u8[:],
    a:      const u8[:],
    a_off:  i64,
    l:      const u8[:],
    l_off:  i64,
    tx:     i32,
    tctx:   i64,
    seg_id: i32,
    txtp:   i32,
    pl:     i32,
    cflag:  i64,
    dc_tok: i32,
    rc:     i64,
) -> u8 {
    let qm_lvl = if pl == 0 { hdr.quant.qm_y } else if pl == 1 { hdr.quant.qm_u } else { hdr.quant.qm_v };
    let use_qm = hdr.quant.qm && !hdr.seg.lossless[seg_id] && txtp < AV1_IDTX && qm_lvl < 15;
    let dq_tbl = if ts.use_frame_dq { w.dq_frame[..] } else { ts.dq_sb[..] };
    let dq_base = (seg_id as! i64) * 6 + (pl as! i64) * 2;
    let dq_shift: u32 = av1_imax(0, (tctx as! i32) - 2) as! u32;
    var dc_sign_lvl: i32 = 0x40;
    var cul:         i32 = 0;
    if dc_tok != 0 {
        cul = av1_dequant_dc_coef(w.cf[..], w.bd, ts, src, a, a_off, l, l_off, tx, cflag, dq_tbl[dq_base], dq_shift, qm_lvl, use_qm, dc_tok, dc_sign_lvl);
    }
    if rc > 0 {
        cul = av1_dequant_ac_list(w.cf[..], w.levels[..], w.bd, ts, src, rc, dq_tbl[dq_base + 1], dq_shift, tx, qm_lvl, cflag as! i32, use_qm, cul);
    }
    return (av1_imin(cul, 63) | dc_sign_lvl) as! u8;
}

inline fn av1_decode_coefs_ac(
    w:         Av1TileWork&,
    ts:        Av1TileState&,
    src:       const u8[:],
    tx:        i32,
    tx_class:  i32,
    eob:       i32,
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    cflag:     i64,
    slw:       i32,
    slh:       i32,
    stride:    i64&,
    lo_off:    i64&,
    clear_1d:  i64&,
) -> i64 {
    if tx_class == AV1_TX_CLASS_2D {
        // Invariant(av1_decode_coefs): w.levels stays zero outside live AC list nodes; av1_dequant_ac_list clears every node written here.
        // Cost: removing full-grid zeroing without clearing in dequant leaks stale level context into later blocks.
        let nonsq: i64 = if tx >= AV1_RTX_4X8 { 1 } else { 0 };
        lo_off = (nonsq + (tx & nonsq)) * 25;
        stride = 4 << (slh as! u32);
        return av1_decode_ac_tokens_2d(w.cf[..], w.levels[..], ts, src, tx, eob, tx_ctx, tx_ctx_lo, cflag, slw, slh, stride, lo_off);
    }
    av1_prepare_levels_grid(w.levels[..], tx, tx_class, stride, lo_off);
    let rows: i64 = (if tx_class == AV1_TX_CLASS_H { 4 << (slh as! u32) } else { 4 << (slw as! u32) }) + 2;
    clear_1d = stride * rows + 4;
    return av1_decode_ac_tokens_1d(w.cf[..], w.levels[..], ts, src, tx_class, eob, tx_ctx, tx_ctx_lo, cflag, slw, slh, stride);
}

inline fn av1_decode_coefs_toks(
    w:         Av1TileWork&,
    ts:        Av1TileState&,
    hdr:       const Av1FrameHeader&,
    src:       const u8[:],
    a:         const u8[:],
    a_off:     i64,
    l:         const u8[:],
    l_off:     i64,
    tx:        i32,
    tctx:      i64,
    seg_id:    i32,
    txtp:      i32,
    pl:        i32,
    tx_ctx:    i64,
    tx_ctx_lo: i64,
    cflag:     i64,
    res_ctx:   u8&,
) -> i32 {
    let tx_class: i32 = AV1_TX_TYPE_CLASS[txtp];
    let slw = av1_imin(AV1_TXFM_DIMS[tx * 8 + 2], 3);
    let slh = av1_imin(AV1_TXFM_DIMS[tx * 8 + 3], 3);
    let eob = av1_decode_eob(ts, src, tx_ctx, slw + slh, cflag, if tx_class != 0 { 1 } else { 0 });
    var stride:   i64 = 0;
    var lo_off:   i64 = 0;
    var rc:       i64 = 0;
    var clear_1d: i64 = 0;
    if eob > 0 { rc = av1_decode_coefs_ac(w, ts, src, tx, tx_class, eob, tx_ctx, tx_ctx_lo, cflag, slw, slh, stride, lo_off, clear_1d); }
    let dc_tok = av1_decode_dc_tok(w.levels[..], ts, src, eob, tx_class, tx_ctx, tx_ctx_lo, cflag, stride, lo_off);
    if clear_1d > 0 && clear_1d <= w.levels.len { fill(w.levels[..clear_1d], 0); }
    res_ctx = av1_dequant_coefs(w, ts, hdr, src, a, a_off, l, l_off, tx, tctx, seg_id, txtp, pl, cflag, dc_tok, rc);
    return eob;
}

fn av1_decode_coefs(
    w:       Av1TileWork&,
    ts:      Av1TileState&,
    hdr:     const Av1FrameHeader&,
    src:     const u8[:],
    a:       const u8[:],
    a_off:   i64,
    l:       const u8[:],
    l_off:   i64,
    tx:      i32,
    b:       const Av1Block&,
    intra:   bool,
    pl:      i32,
    txtp:    i32&,
    res_ctx: u8&,
) -> i32 {
    guard tx >= 0 && tx < 19 && b.bs >= 0 && b.bs < 22 && (b.seg_id as! i64) >= 0 && (b.seg_id as! i64) < 8 else { return -1; }
    let chroma = pl != 0;
    let cflag: i64 = if chroma { 1 } else { 0 };
    let tctx:  i64 = AV1_TXFM_DIMS[tx * 8 + 7];
    let tx_ctx = tctx * 2 + cflag;
    let tx_ctx_lo = if tctx < 3 { tctx } else { 3 };
    let sctx = av1_ctx_skip(tx, b.bs, a, a_off, l, l_off, chroma, w.ss_hor, w.ss_ver);
    if av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.coef_skip[(tctx * 13 + sctx) * 2..]) != 0 {
        res_ctx = 0x40;
        txtp = if hdr.seg.lossless[b.seg_id] { AV1_WHT_WHT } else { AV1_DCT_DCT };
        return -1;
    }
    txtp = av1_resolve_txtp(hdr, ts, src, tx, b, intra, chroma, txtp);
    guard txtp >= 0 && txtp < 17 else { return -1; }
    return av1_decode_coefs_toks(w, ts, hdr, src, a, a_off, l, l_off, tx, tctx, b.seg_id, txtp, pl, tx_ctx, tx_ctx_lo, cflag, res_ctx);
}

fn av1_alpal_off(al: i64, pos: i64, pl: i64) -> i64 {
    return ((al * 32 + pos) * 3 + pl) * 8;
}

fn av1_pal_push_unique(cache: u8[:], n: i32&, val: u8) {
    if n == 0 || cache[n - 1] != val {
        cache[n] = val;
        n += 1;
    }
}

fn av1_pal_collect_cache(
    w:      const Av1TileWork&,
    pl:     i64,
    l_cnt0: i32,
    a_cnt0: i32,
    bx4:    i32,
    by4:    i32,
    cache:  u8[:],
) -> i32 {
    let l_off = av1_alpal_off(1, by4, pl);
    let a_off = av1_alpal_off(0, bx4, pl);
    var li: i64 = 0; var lc = l_cnt0;
    var ai: i64 = 0; var ac = a_cnt0;
    var n:  i32 = 0;
    while lc > 0 && ac > 0 {
        let lv = w.al_pal[l_off + li];
        let av = w.al_pal[a_off + ai];
        if lv <= av { li += 1; lc -= 1; }
        if av <= lv { ai += 1; ac -= 1; }
        av1_pal_push_unique(cache, n, if lv <= av { lv } else { av });
    }
    while lc > 0 { av1_pal_push_unique(cache, n, w.al_pal[l_off + li]); li += 1; lc -= 1; }
    while ac > 0 { av1_pal_push_unique(cache, n, w.al_pal[a_off + ai]); ai += 1; ac -= 1; }
    return n;
}

fn av1_pal_merge_used(pal: u8[:], poff: i64, pal_sz: i32, n_used: i32, used: const u8[:]) {
    var nu: i32 = 0; var nm: i32 = n_used;
    for k in 0..pal_sz {
        if nu < n_used && (nm >= pal_sz || used[nu] <= pal[poff + nm]) {
            pal[poff + k] = used[nu]; nu += 1;
        } else {
            pal[poff + k] = pal[poff + nm]; nm += 1;
        }
    }
}

fn av1_pal_parse_new(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    src:    const u8[:],
    poff:   i64,
    pal_sz: i32,
    n_used: i32,
    pl:     i64,
    used:   const u8[:],
) {
    var i = n_used;
    var prev = av1_msac_decode_bools(ts.msac, src, 8);
    w.pal[poff + i] = prev as! u8;
    i += 1;
    if i < pal_sz {
        var bits: i32 = 5 + av1_msac_decode_bools(ts.msac, src, 2);
        let step_min: i32 = if pl == 0 { 1 } else { 0 };
        while i < pal_sz {
            let delta = av1_msac_decode_bools(ts.msac, src, bits);
            prev = av1_imin(prev + delta + step_min, 255);
            w.pal[poff + i] = prev as! u8;
            i += 1;
            if prev + step_min >= 255 {
                while i < pal_sz { w.pal[poff + i] = 255; i += 1; }
                break;
            }
            let rem = 255 - prev - step_min;
            bits = av1_imin(bits, 1 + (floor_log2_u64(rem as! u64) as! i32));
        }
    }
    av1_pal_merge_used(w.pal[..], poff, pal_sz, n_used, used);
}

fn av1_pal_push_unique_u16(cache: u16[:], n: i32&, val: u16) {
    if n == 0 || cache[n - 1] != val {
        cache[n] = val;
        n += 1;
    }
}

fn av1_pal_collect_cache_u16(
    w:      const Av1TileWork&,
    pl:     i64,
    l_cnt0: i32,
    a_cnt0: i32,
    bx4:    i32,
    by4:    i32,
    cache:  u16[:],
) -> i32 {
    let l_off = av1_alpal_off(1, by4, pl);
    let a_off = av1_alpal_off(0, bx4, pl);
    var li: i64 = 0; var lc = l_cnt0;
    var ai: i64 = 0; var ac = a_cnt0;
    var n:  i32 = 0;
    while lc > 0 && ac > 0 {
        let lv = w.al_pal16[l_off + li];
        let av = w.al_pal16[a_off + ai];
        if lv <= av { li += 1; lc -= 1; }
        if av <= lv { ai += 1; ac -= 1; }
        av1_pal_push_unique_u16(cache, n, if lv <= av { lv } else { av });
    }
    while lc > 0 { av1_pal_push_unique_u16(cache, n, w.al_pal16[l_off + li]); li += 1; lc -= 1; }
    while ac > 0 { av1_pal_push_unique_u16(cache, n, w.al_pal16[a_off + ai]); ai += 1; ac -= 1; }
    return n;
}

fn av1_pal_merge_used_u16(pal: u16[:], poff: i64, pal_sz: i32, n_used: i32, used: const u16[:]) {
    var nu: i32 = 0; var nm: i32 = n_used;
    for k in 0..pal_sz {
        if nu < n_used && (nm >= pal_sz || used[nu] <= pal[poff + nm]) {
            pal[poff + k] = used[nu]; nu += 1;
        } else {
            pal[poff + k] = pal[poff + nm]; nm += 1;
        }
    }
}

fn av1_pal_parse_new_u16(
    w:      Av1TileWork&,
    ts:     Av1TileState&,
    src:    const u8[:],
    poff:   i64,
    pal_sz: i32,
    n_used: i32,
    pl:     i64,
    used:   const u16[:],
) {
    let b_len = w.bd;
    let max_val: i32 = (1 << b_len) - 1;
    var i = n_used;
    var prev = av1_msac_decode_bools(ts.msac, src, b_len);
    w.pal16[poff + i] = prev as! u16;
    i += 1;
    if i < pal_sz {
        var bits: i32 = b_len - 3 + av1_msac_decode_bools(ts.msac, src, 2);
        let step_min: i32 = if pl == 0 { 1 } else { 0 };
        while i < pal_sz {
            let delta = av1_msac_decode_bools(ts.msac, src, bits);
            prev = av1_imin(prev + delta + step_min, max_val);
            w.pal16[poff + i] = prev as! u16;
            i += 1;
            if prev + step_min >= max_val {
                while i < pal_sz { w.pal16[poff + i] = max_val as! u16; i += 1; }
                break;
            }
            let rem = max_val - prev - step_min;
            bits = av1_imin(bits, 1 + (floor_log2_u64(rem as! u64) as! i32));
        }
    }
    av1_pal_merge_used_u16(w.pal16[..], poff, pal_sz, n_used, used);
}

fn av1_read_pal_plane_u16(
    w:     Av1TileWork&, ts: Av1TileState&, src: const u8[:], pal_sz: i32,
    l_cnt: i32, a_cnt: i32, pl: i64, bx4: i32, by4: i32, poff: i64,
) {
    var cache: u16[16] = [0; 16];
    var used:  u16[8]  = [0; 8];
    let n_cache = av1_pal_collect_cache_u16(w, pl, l_cnt, a_cnt, bx4, by4, cache[..]);
    var n_used: i32 = 0;
    for n in 0..n_cache {
        if n_used >= pal_sz { break; }
        if av1_msac_decode_bool_equi(ts.msac, src) != 0 { used[n_used] = cache[n]; n_used += 1; }
    }
    if n_used < pal_sz {
        av1_pal_parse_new_u16(w, ts, src, poff, pal_sz, n_used, pl, used[..]);
        return;
    }
    for k in 0..n_used { w.pal16[poff + k] = used[k]; }
}

fn av1_read_pal_plane(w: Av1TileWork&, ts: Av1TileState&, src: const u8[:], b: Av1Block&, a_ctx: const Av1BlockCtx&, pl: i64, sz_ctx: i64, bx4: i32, by4: i32) {
    let pal_sz = av1_msac_decode_symbol_const(ts.msac, src, ts.cdf.m_pal_sz[(pl * 7 + sz_ctx) * 8..], 6) + 2;
    b.pal_sz[pl] = pal_sz;
    let l_cnt: i32 = if pl != 0 { w.pal_sz_uv[32 + by4] } else { w.l_ctx.pal_sz[by4] };
    let a_cnt: i32 = if (by4 & 15) == 0 { 0 } else if pl != 0 { w.pal_sz_uv[bx4] } else { a_ctx.pal_sz[bx4] };
    let poff = pl * 8;
    if w.bd > 8 {
        av1_read_pal_plane_u16(w, ts, src, pal_sz, l_cnt, a_cnt, pl, bx4, by4, poff);
        return;
    }
    var cache: u8[16] = [0; 16];
    var used:  u8[8]  = [0; 8];
    let n_cache = av1_pal_collect_cache(w, pl, l_cnt, a_cnt, bx4, by4, cache[..]);
    var n_used: i32 = 0;
    for n in 0..n_cache {
        if n_used >= pal_sz { break; }
        if av1_msac_decode_bool_equi(ts.msac, src) != 0 { used[n_used] = cache[n]; n_used += 1; }
    }
    if n_used < pal_sz {
        av1_pal_parse_new(w, ts, src, poff, pal_sz, n_used, pl, used[..]);
        return;
    }
    for k in 0..n_used { w.pal[poff + k] = used[k]; }
}

fn av1_pal_set_v(w: Av1TileWork&, idx: i32, val: i32) {
    let off = 16 + (idx & 7);
    if w.bd > 8 { w.pal16[off] = val as! u16; } else { w.pal[off] = val as! u8; }
}

fn av1_read_pal_v_delta(w: Av1TileWork&, ts: Av1TileState&, src: const u8[:], psz: i32) {
    let b_len = w.bd;
    let max_val: i32 = (1 << b_len) - 1;
    let bits = b_len - 4 + av1_msac_decode_bools(ts.msac, src, 2);
    var prev = av1_msac_decode_bools(ts.msac, src, b_len);
    av1_pal_set_v(w, 0, prev);
    for i in 1..psz {
        var delta = av1_msac_decode_bools(ts.msac, src, bits);
        if delta != 0 && av1_msac_decode_bool_equi(ts.msac, src) != 0 { delta = -delta; }
        prev = (prev + delta) & max_val;
        av1_pal_set_v(w, i, prev);
    }
}

fn av1_read_pal_uv(w: Av1TileWork&, ts: Av1TileState&, src: const u8[:], b: Av1Block&, a_ctx: const Av1BlockCtx&, sz_ctx: i64, bx4: i32, by4: i32) {
    av1_read_pal_plane(w, ts, src, b, a_ctx, 1, sz_ctx, bx4, by4);
    let psz = b.pal_sz[1];
    if av1_msac_decode_bool_equi(ts.msac, src) != 0 {
        av1_read_pal_v_delta(w, ts, src, psz);
        return;
    }
    let b_len = w.bd;
    for i in 0..psz {
        av1_pal_set_v(w, i, av1_msac_decode_bools(ts.msac, src, b_len));
    }
}

fn av1_copy_pal_entry(w: Av1TileWork&, dst_off: i64, poff: i64) {
    if w.bd > 8 {
        for k in 8 { w.al_pal16[dst_off + k] = w.pal16[poff + k]; }
        return;
    }
    for k in 8 { w.al_pal[dst_off + k] = w.pal[poff + k]; }
}

fn av1_copy_pal_dir(w: Av1TileWork&, dir: i64, start: i32, cnt: i32, pl: i64, poff: i64) {
    for i in 0..cnt {
        av1_copy_pal_entry(w, av1_alpal_off(dir, start + i, pl), poff);
    }
}

fn av1_copy_pal_block(w: Av1TileWork&, pl: i64, bx4: i32, by4: i32, bw4: i32, bh4: i32) {
    let poff = pl * 8;
    av1_copy_pal_dir(w, 0, bx4, bw4, pl, poff);
    av1_copy_pal_dir(w, 1, by4, bh4, pl, poff);
}

fn av1_pal_order(tp: i64, l: i64, tl: i64) -> u32 {
    let base: i64 = 64 + ((AV1_PAL_IDX_LUT[tp * 8 + l] as! i64) * 8 + tl) * 3;
    return AV1_PAL_IDX_LUT[base] |
           ((AV1_PAL_IDX_LUT[base + 1] as! u32) << 8) |
           ((AV1_PAL_IDX_LUT[base + 2] as! u32) << 16);
}

fn av1_pal_decode_sym(ts: Av1TileState&, src: const u8[:], cdf: u16[:], pal_sz: i32, order: u32) -> u8 {
    let cidx = av1_msac_decode_symbol_adapt(ts.msac, src, cdf, pal_sz - 1);
    return ((order >> ((3 * cidx) as! u32)) & 7) as! u8;
}

fn av1_pal_bin_pixel(w: Av1TileWork&, ts: Av1TileState&, src: const u8[:], pl: i64, pos: i64, r: i32, j: i32, stride: i64) {
    var ctx: i64 = 0;
    var p0:  i32 = 0;
    if j == 0 {
        p0 = w.pal_tmp[pos - stride];
    } else if r == 0 {
        p0 = w.pal_tmp[pos - 1];
    } else {
        let l = w.pal_tmp[pos - 1];
        let tp = w.pal_tmp[pos - stride];
        let tl = w.pal_tmp[pos - stride - 1];
        let same_tl = tp == l;
        ctx = 2 + (if same_tl { 1 } else { 0 }) + (if same_tl && tp == tl { 1 } else { 0 });
        p0 = if same_tl { tp } else { tl };
    }
    let bit = av1_msac_decode_bool_adapt(ts.msac, src, ts.cdf.m_color_map[(pl * 35 + ctx) * 8..]);
    w.pal_tmp[pos] = (bit ^ p0) as! u8;
}

fn av1_pal_multi_diag(w: Av1TileWork&, ts: Av1TileState&, src: const u8[:], cdf_off: i64, pal_sz: i32, i: i32, pw: i32, ph: i32, stride: i64) {
    var j = av1_imin(i, pw - 1);
    let last = av1_imax(0, i - ph + 1);
    if i == j {
        let pos = (i - j) * stride + j;
        let l = w.pal_tmp[pos - 1] as! i64;
        w.pal_tmp[pos] = av1_pal_decode_sym(ts, src, ts.cdf.m_color_map[cdf_off..], pal_sz, av1_pal_order(l, l, l));
        j -= 1;
    }
    let end_j = av1_imax(last, 1);
    while j >= end_j {
        let pos = (i - j) * stride + j;
        let l = w.pal_tmp[pos - 1] as! i64;
        let tp = w.pal_tmp[pos - stride] as! i64;
        let tl = w.pal_tmp[pos - stride - 1] as! i64;
        let ctx: i64 = 1 + (if tp == l { 2 } else { 0 }) + (if tl == tp || tl == l { 1 } else { 0 });
        w.pal_tmp[pos] = av1_pal_decode_sym(ts, src, ts.cdf.m_color_map[cdf_off + ctx * 8..], pal_sz, av1_pal_order(tp, l, tl));
        j -= 1;
    }
    if last == 0 {
        let pos = i * stride;
        let tp = w.pal_tmp[pos - stride] as! i64;
        w.pal_tmp[pos] = av1_pal_decode_sym(ts, src, ts.cdf.m_color_map[cdf_off..], pal_sz, av1_pal_order(tp, tp, tp));
    }
}

fn av1_read_pal_indices(w: Av1TileWork&, ts: Av1TileState&, src: const u8[:], dst_idx: u8[:], pal_sz: i32, pl: i64, w4: i32, h4: i32, bw4: i32, bh4: i32) {
    let pw = w4 * 4;
    let ph = h4 * 4;
    let stride: i64 = bw4 * 4;
    let b_h:    i64 = bh4 * 4;
    for k in (stride * b_h) { w.pal_tmp[k] = 0; }
    w.pal_tmp[0] = av1_msac_decode_uniform(ts.msac, src, pal_sz) as! u8;
    let n_diag = pw + ph - 1;
    if pal_sz == 2 {
        for i in 1..n_diag {
            let first = av1_imin(i, pw - 1);
            let last = av1_imax(0, i - ph + 1);
            var j = first;
            while j >= last {
                av1_pal_bin_pixel(w, ts, src, pl, (i - j) * stride + j, i - j, j, stride);
                j -= 1;
            }
        }
    } else {
        let cdf_off = (pl * 7 + (pal_sz - 2)) * 5 * 8;
        for i in 1..n_diag { av1_pal_multi_diag(w, ts, src, cdf_off, pal_sz, i, pw, ph, stride); }
    }
    var k: i64 = 0;
    for r in 0..b_h {
        let roff = r * stride;
        var c: i64 = 0;
        while c < stride {
            dst_idx[k] = (w.pal_tmp[roff + c] & 7) | ((w.pal_tmp[roff + c + 1] & 7) << 4);
            k += 1;
            c += 2;
        }
    }
}

fn av1_intra_pred_y_bd(
    w:       Av1TileWork&,
    ts:      const Av1TileState&,
    seq:     const Av1SequenceHeader&,
    hdr:     const Av1FrameHeader&,
    b:       const Av1Block&,
    dst_off: i64,
    tx_tr:   bool,
    tx_bl:   bool,
    is_sm:   bool,
    tw:      i32,
    th:      i32,
) {
    let max_w = hdr.width[0] - w.bx * 4;
    let max_h = hdr.height - w.by * 4;
    if w.mt_zc {
        let px = (w.bx as! i64) * 4;
        let py = (w.by as! i64) * 4;
        let pw = av1_imin(tw * 4, max_w);
        let ph = av1_imin(th * 4, max_h);
        if w.bd > 8 {
            av1_zc_read_intra_edges_u16(w, 0, px, py, tw * 4, th * 4, ts.col_end * 4, ts.row_end * 4, w.bx > ts.col_start, w.by > ts.row_start, tx_tr, tx_bl);
            let m, ang = av1_prepare_intra_edges_u16(
                w.zc_tmp16[..], 193, 192, false, w.zc_tmp16[..], 0,
                w.bx, w.by, ts.col_end, ts.row_end, tw, th,
                w.bx > ts.col_start, w.by > ts.row_start, tx_tr, tx_bl, seq.intra_edge_filter, b.y_mode, b.y_angle, w.edge_buf16[..], w.bd,
            );
            av1_intra_pred_u16(w.zc_tmp16[..], 193, 192, w.edge_buf16[..], tw * 4, th * 4, max_w, max_h, m, ang, is_sm, seq.intra_edge_filter, w.bd);
            if pw > 0 && ph > 0 { ktv_av1_mt_dst_write_u16(w.mt_ctx_id, 0, px, py, pw, ph, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 193, 192); }
            return;
        }
        av1_zc_read_intra_edges_u8(w, 0, px, py, tw * 4, th * 4, ts.col_end * 4, ts.row_end * 4, w.bx > ts.col_start, w.by > ts.row_start, tx_tr, tx_bl);
        let m, ang = av1_prepare_intra_edges(
            w.zc_tmp[..], 193, 192, false, w.zc_tmp[..], 0,
            w.bx, w.by, ts.col_end, ts.row_end, tw, th,
            w.bx > ts.col_start, w.by > ts.row_start, tx_tr, tx_bl, seq.intra_edge_filter, b.y_mode, b.y_angle, w.edge_buf[..],
        );
        av1_intra_pred(w.zc_tmp[..], 193, 192, w.edge_buf[..], tw * 4, th * 4, max_w, max_h, m, ang, is_sm, seq.intra_edge_filter);
        if pw > 0 && ph > 0 { ktv_av1_mt_dst_write_u8(w.mt_ctx_id, 0, px, py, pw, ph, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 193, 192); }
        return;
    }
    if w.bd > 8 {
        let y_buf = w.pool_y16[..];
        let m, ang = av1_prepare_intra_edges_u16(
            y_buf, dst_off, w.y_stride, false, y_buf, 0,
            w.bx, w.by, ts.col_end, ts.row_end, tw, th,
            w.bx > ts.col_start, w.by > ts.row_start, tx_tr, tx_bl, seq.intra_edge_filter, b.y_mode, b.y_angle, w.edge_buf16[..], w.bd,
        );
        av1_intra_pred_u16(y_buf, dst_off, w.y_stride, w.edge_buf16[..], tw * 4, th * 4, max_w, max_h, m, ang, is_sm, seq.intra_edge_filter, w.bd);
        return;
    }
    let y_buf = w.pool_y[..];
    let m, ang = av1_prepare_intra_edges(
        y_buf, dst_off, w.y_stride, false, y_buf, 0,
        w.bx, w.by, ts.col_end, ts.row_end, tw, th,
        w.bx > ts.col_start, w.by > ts.row_start, tx_tr, tx_bl, seq.intra_edge_filter, b.y_mode, b.y_angle, w.edge_buf[..],
    );
    av1_intra_pred(y_buf, dst_off, w.y_stride, w.edge_buf[..], tw * 4, th * 4, max_w, max_h, m, ang, is_sm, seq.intra_edge_filter);
}

fn av1_inv_txfm_add_y(w: Av1TileWork&, dst_off: i64, eob: i32, tx: i32, txtp: i32) {
    if w.mt_zc {
        if w.bd > 8 { av1_inv_txfm_add_dst_u16(w, 0, (w.bx as! i64) * 4, (w.by as! i64) * 4, eob, tx, txtp); }
        else { av1_inv_txfm_add_dst_u8(w, 0, (w.bx as! i64) * 4, (w.by as! i64) * 4, eob, tx, txtp); }
        return;
    }
    if w.bd > 8 {
        av1_inv_txfm_add_u16(w.pool_y16[..], dst_off, w.y_stride, w.cf[..], eob, tx, txtp, w.last_col_lut, w.tmp_tx[..], w.bd);
        return;
    }
    av1_inv_txfm_add(w.pool_y[..], dst_off, w.y_stride, w.cf[..], eob, tx, txtp, w.last_col_lut, w.tmp_tx[..]);
}

fn av1_recon_intra_y_tx(
    w:         Av1TileWork&,
    ts:        Av1TileState&,
    seq:       const Av1SequenceHeader&,
    hdr:       const Av1FrameHeader&,
    src:       const u8[:],
    b:         const Av1Block&,
    a_ctx:     Av1BlockCtx&,
    bx4:       i32,
    by4:       i32,
    init_x:    i32,
    init_y:    i32,
    sub_w4:    i32,
    sub_h4:    i32,
    sb_has_tr: bool,
    sb_has_bl: bool,
    is_sm:     bool,
    x:         i32,
    y:         i32,
    tw:        i32,
    th:        i32,
) {
    let dst_off = w.cur_slot * w.slot_cap_y + ((w.by as! i64) * 4) * w.y_stride + ((w.bx as! i64) * 4);
    if b.pal_sz[0] == 0 {
        let tx_tr = !((y > init_y || !sb_has_tr) && (x + tw >= sub_w4));
        let tx_bl = !(x > init_x || (!sb_has_bl && y + th >= sub_h4));
        av1_intra_pred_y_bd(w, ts, seq, hdr, b, dst_off, tx_tr, tx_bl, is_sm, tw, th);
    }
    if b.skip {
        av1_fill_u8(a_ctx.lcoef[..], bx4 + x, tw, 0x40);
        av1_fill_u8(w.l_ctx.lcoef[..], by4 + y, th, 0x40);
        return;
    }
    var txtp:   i32 = 0;
    var cf_ctx: u8  = 0x40;
    let eob = av1_decode_coefs(w, ts, hdr, src, a_ctx.lcoef[..], bx4 + x, w.l_ctx.lcoef[..], by4 + y, b.tx, b, true, 0, txtp, cf_ctx);
    av1_fill_u8(a_ctx.lcoef[..], bx4 + x, av1_imin(tw, w.bw - w.bx), cf_ctx);
    av1_fill_u8(w.l_ctx.lcoef[..], by4 + y, av1_imin(th, w.bh - w.by), cf_ctx);
    if eob >= 0 { av1_inv_txfm_add_y(w, dst_off, eob, b.tx, txtp); }
}

fn av1_recon_intra_y_pal(w: Av1TileWork&, bw4: i32, bh4: i32) {
    if w.mt_zc {
        let px = (w.bx as! i64) * 4;
        let py = (w.by as! i64) * 4;
        if w.bd > 8 {
            av1_pal_pred_u16(w.zc_tmp16[..], 0, 192, w.pal16[0..8], w.pal_idx_y[..], bw4 * 4, bh4 * 4);
            ktv_av1_mt_dst_write_u16(w.mt_ctx_id, 0, px, py, bw4 * 4, bh4 * 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
            return;
        }
        av1_pal_pred(w.zc_tmp[..], 0, 192, w.pal[0..8], w.pal_idx_y[..], bw4 * 4, bh4 * 4);
        ktv_av1_mt_dst_write_u8(w.mt_ctx_id, 0, px, py, bw4 * 4, bh4 * 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
        return;
    }
    let doff = w.cur_slot * w.slot_cap_y + ((w.by as! i64) * 4) * w.y_stride + ((w.bx as! i64) * 4);
    if w.bd > 8 {
        av1_pal_pred_u16(w.pool_y16[..], doff, w.y_stride, w.pal16[0..8], w.pal_idx_y[..], bw4 * 4, bh4 * 4);
        return;
    }
    av1_pal_pred(w.pool_y[..], doff, w.y_stride, w.pal[0..8], w.pal_idx_y[..], bw4 * 4, bh4 * 4);
}

fn av1_recon_intra_y_quad(
    w:        Av1TileWork&,
    ts:       Av1TileState&,
    seq:      const Av1SequenceHeader&,
    hdr:      const Av1FrameHeader&,
    src:      const u8[:],
    b:        const Av1Block&,
    a_ctx:    Av1BlockCtx&,
    bx4:      i32,
    by4:      i32,
    w4:       i32,
    h4:       i32,
    bw4:      i32,
    bh4:      i32,
    intra_ef: i32,
    init_x:   i32,
    init_y:   i32,
) {
    let tw = AV1_TXFM_DIMS[b.tx * 8] as! i32;
    let th = AV1_TXFM_DIMS[b.tx * 8 + 1] as! i32;
    if b.pal_sz[0] != 0 && init_x == 0 && init_y == 0 { av1_recon_intra_y_pal(w, bw4, bh4); }
    let am = a_ctx.mode[bx4] as! i32;
    let lm = w.l_ctx.mode[by4] as! i32;
    let is_sm = (am >= 9 && am <= 11) || (lm >= 9 && lm <= 11);
    let sub_w4 = av1_imin(w4, init_x + 16);
    let sub_h4 = av1_imin(h4, init_y + 16);
    let sb_has_tr = init_x + 16 < w4 || (init_y == 0 && (intra_ef & AV1_EDGE_I444_TR) != 0);
    let sb_has_bl = init_x == 0 && (init_y + 16 < h4 || (intra_ef & AV1_EDGE_I444_BL) != 0);
    let save_bx = w.bx;
    let save_by = w.by;
    var y = init_y;
    while y < sub_h4 {
        w.by = save_by + y;
        var x = init_x;
        while x < sub_w4 {
            w.bx = save_bx + x;
            av1_recon_intra_y_tx(w, ts, seq, hdr, src, b, a_ctx, bx4, by4, init_x, init_y, sub_w4, sub_h4, sb_has_tr, sb_has_bl, is_sm, x, y, tw, th);
            x += tw;
        }
        y += th;
    }
    w.bx = save_bx;
    w.by = save_by;
}

fn av1_recon_cfl_plane(
    w:      Av1TileWork&,
    ts:     const Av1TileState&,
    pl:     i64,
    alpha:  i32,
    uv_off: i64,
    xpos:   i64,
    ypos:   i64,
    utw:    i64,
    uth:    i64,
) {
    let has_l = xpos > (ts.col_start >> w.ss_hor);
    let has_t = ypos > (ts.row_start >> w.ss_ver);
    let ce = ts.col_end >> w.ss_hor;
    let re = ts.row_end >> w.ss_ver;
    if w.mt_zc {
        let p_id: i32 = 1 + (pl as! i32);
        let px = xpos * 4;
        let py = ypos * 4;
        if w.bd > 8 {
            av1_zc_read_intra_edges_u16(w, p_id, px, py, utw, uth, ce * 4, re * 4, has_l, has_t, false, false);
            let m, _ = av1_prepare_intra_edges_u16(
                w.zc_tmp16[..], 193, 192, false, w.zc_tmp16[..], 0,
                xpos, ypos, ce, re, utw >> 2, uth >> 2, has_l, has_t,
                false, false, false, AV1_DC_PRED, 0, w.edge_buf16[..], w.bd,
            );
            av1_cfl_pred_u16(w.zc_tmp16[..], 193, 192, w.edge_buf16[..], utw, uth, m, w.ac[..], alpha, w.bd);
            ktv_av1_mt_dst_write_u16(w.mt_ctx_id, p_id, px, py, utw, uth, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 193, 192);
            return;
        }
        av1_zc_read_intra_edges_u8(w, p_id, px, py, utw, uth, ce * 4, re * 4, has_l, has_t, false, false);
        let m, _ = av1_prepare_intra_edges(
            w.zc_tmp[..], 193, 192, false, w.zc_tmp[..], 0,
            xpos, ypos, ce, re, utw >> 2, uth >> 2, has_l, has_t,
            false, false, false, AV1_DC_PRED, 0, w.edge_buf[..],
        );
        av1_cfl_pred(w.zc_tmp[..], 193, 192, w.edge_buf[..], utw, uth, m, w.ac[..], alpha);
        ktv_av1_mt_dst_write_u8(w.mt_ctx_id, p_id, px, py, utw, uth, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 193, 192);
        return;
    }
    if w.bd > 8 {
        let uv_buf = if pl == 0 { w.pool_u16[..] } else { w.pool_v16[..] };
        let m, _ = av1_prepare_intra_edges_u16(
            uv_buf, uv_off, w.uv_stride, false, uv_buf, 0,
            xpos, ypos, ce, re, utw >> 2, uth >> 2, has_l, has_t,
            false, false, false, AV1_DC_PRED, 0, w.edge_buf16[..], w.bd,
        );
        av1_cfl_pred_u16(uv_buf, uv_off, w.uv_stride, w.edge_buf16[..], utw, uth, m, w.ac[..], alpha, w.bd);
        return;
    }
    let uv_buf = if pl == 0 { w.pool_u[..] } else { w.pool_v[..] };
    let m, _ = av1_prepare_intra_edges(
        uv_buf, uv_off, w.uv_stride, false, uv_buf, 0,
        xpos, ypos, ce, re, utw >> 2, uth >> 2, has_l, has_t,
        false, false, false, AV1_DC_PRED, 0, w.edge_buf[..],
    );
    av1_cfl_pred(uv_buf, uv_off, w.uv_stride, w.edge_buf[..], utw, uth, m, w.ac[..], alpha);
}

fn av1_cfl_ac_zc(w: Av1TileWork&, fr: i32, fb: i32, cbw4: i32, cbh4: i32) {
    let yx = ((w.bx & ~w.ss_hor) * 4) as! i64;
    let yy = ((w.by & ~w.ss_ver) * 4) as! i64;
    let aw = (fr * 4) << (w.ss_hor as! u32);
    let ah = (fb * 4) << (w.ss_ver as! u32);
    if w.bd > 8 {
        if aw > 0 && ah > 0 { ktv_av1_mt_dst_read_u16(w.mt_ctx_id, 0, yx, yy, aw, ah, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192); }
        av1_cfl_ac_u16(w.ac[..], w.zc_tmp16[..], 0, 192, cbw4 - fr, cbh4 - fb, cbw4 * 4, cbh4 * 4, w.ss_hor != 0, w.ss_ver != 0);
        return;
    }
    if aw > 0 && ah > 0 { ktv_av1_mt_dst_read_u8(w.mt_ctx_id, 0, yx, yy, aw, ah, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192); }
    av1_cfl_ac(w.ac[..], w.zc_tmp[..], 0, 192, cbw4 - fr, cbh4 - fb, cbw4 * 4, cbh4 * 4, w.ss_hor != 0, w.ss_ver != 0);
}

fn av1_recon_intra_cfl(
    w:    Av1TileWork&,
    ts:   const Av1TileState&,
    b:    const Av1Block&,
    cw4:  i32,
    ch4:  i32,
    cbw4: i32,
    cbh4: i32,
) {
    let tw = AV1_TXFM_DIMS[b.tx * 8] as! i32;
    let th = AV1_TXFM_DIMS[b.tx * 8 + 1] as! i32;
    let fr = (((cw4 << w.ss_hor) + tw - 1) & ~(tw - 1)) >> w.ss_hor;
    let fb = (((ch4 << w.ss_ver) + th - 1) & ~(th - 1)) >> w.ss_ver;
    let y_off = w.cur_slot * w.slot_cap_y + ((w.by & ~w.ss_ver) * 4) * w.y_stride + ((w.bx & ~w.ss_hor) * 4);
    if w.mt_zc {
        av1_cfl_ac_zc(w, fr, fb, cbw4, cbh4);
    } else if w.bd > 8 {
        av1_cfl_ac_u16(w.ac[..], w.pool_y16[..], y_off, w.y_stride, cbw4 - fr, cbh4 - fb, cbw4 * 4, cbh4 * 4, w.ss_hor != 0, w.ss_ver != 0);
    } else {
        av1_cfl_ac(w.ac[..], w.pool_y[..], y_off, w.y_stride, cbw4 - fr, cbh4 - fb, cbw4 * 4, cbh4 * 4, w.ss_hor != 0, w.ss_ver != 0);
    }
    let utw = (AV1_TXFM_DIMS[b.uvtx * 8] as! i64) * 4;
    let uth = (AV1_TXFM_DIMS[b.uvtx * 8 + 1] as! i64) * 4;
    let xpos = (w.bx >> w.ss_hor) as! i64;
    let ypos = (w.by >> w.ss_ver) as! i64;
    let uv_off = w.cur_slot * w.slot_cap_uv + (ypos * 4) * w.uv_stride + xpos * 4;
    for pl in 2 {
        if b.cfl_alpha[pl] == 0 { continue; }
        av1_recon_cfl_plane(w, ts, pl, b.cfl_alpha[pl], uv_off, xpos, ypos, utw, uth);
    }
}

fn av1_intra_pred_uv_zc(
    w:     Av1TileWork&,
    seq:   const Av1SequenceHeader&,
    p_id:  i32,
    xpos:  i64,
    ypos:  i64,
    ce:    i32,
    re:    i32,
    has_l: bool,
    has_t: bool,
    tx_tr: bool,
    tx_bl: bool,
    uvm:   i32,
    angle: i32,
    is_sm: bool,
    utw:   i32,
    uth:   i32,
    max_w: i32,
    max_h: i32,
) {
    let px = xpos * 4;
    let py = ypos * 4;
    let pw = av1_imin(utw * 4, max_w);
    let ph = av1_imin(uth * 4, max_h);
    if w.bd > 8 {
        av1_zc_read_intra_edges_u16(w, p_id, px, py, utw * 4, uth * 4, ce * 4, re * 4, has_l, has_t, tx_tr, tx_bl);
        let m, ang = av1_prepare_intra_edges_u16(
            w.zc_tmp16[..], 193, 192, false, w.zc_tmp16[..], 0,
            xpos, ypos, ce, re, utw, uth, has_l, has_t,
            tx_tr, tx_bl, seq.intra_edge_filter, uvm, angle, w.edge_buf16[..], w.bd,
        );
        av1_intra_pred_u16(w.zc_tmp16[..], 193, 192, w.edge_buf16[..], utw * 4, uth * 4, max_w, max_h, m, ang, is_sm, seq.intra_edge_filter, w.bd);
        if pw > 0 && ph > 0 { ktv_av1_mt_dst_write_u16(w.mt_ctx_id, p_id, px, py, pw, ph, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 193, 192); }
        return;
    }
    av1_zc_read_intra_edges_u8(w, p_id, px, py, utw * 4, uth * 4, ce * 4, re * 4, has_l, has_t, tx_tr, tx_bl);
    let m, ang = av1_prepare_intra_edges(
        w.zc_tmp[..], 193, 192, false, w.zc_tmp[..], 0,
        xpos, ypos, ce, re, utw, uth, has_l, has_t,
        tx_tr, tx_bl, seq.intra_edge_filter, uvm, angle, w.edge_buf[..],
    );
    av1_intra_pred(w.zc_tmp[..], 193, 192, w.edge_buf[..], utw * 4, uth * 4, max_w, max_h, m, ang, is_sm, seq.intra_edge_filter);
    if pw > 0 && ph > 0 { ktv_av1_mt_dst_write_u8(w.mt_ctx_id, p_id, px, py, pw, ph, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 193, 192); }
}

fn av1_intra_pred_uv_bd(
    w:       Av1TileWork&,
    ts:      const Av1TileState&,
    seq:     const Av1SequenceHeader&,
    hdr:     const Av1FrameHeader&,
    pl:      i64,
    dst_off: i64,
    xpos:    i64,
    ypos:    i64,
    tx_tr:   bool,
    tx_bl:   bool,
    uvm:     i32,
    angle:   i32,
    is_sm:   bool,
    utw:     i32,
    uth:     i32,
) {
    let max_w = ((hdr.width[0] + w.ss_hor) >> w.ss_hor) - (xpos as! i32) * 4;
    let max_h = ((hdr.height + w.ss_ver) >> w.ss_ver) - (ypos as! i32) * 4;
    let ce = ts.col_end >> w.ss_hor;
    let re = ts.row_end >> w.ss_ver;
    let has_l = xpos > (ts.col_start >> w.ss_hor);
    let has_t = ypos > (ts.row_start >> w.ss_ver);
    if w.mt_zc {
        av1_intra_pred_uv_zc(w, seq, 1 + (pl as! i32), xpos, ypos, ce, re, has_l, has_t, tx_tr, tx_bl, uvm, angle, is_sm, utw, uth, max_w, max_h);
        return;
    }
    if w.bd > 8 {
        let uv_buf = if pl == 0 { w.pool_u16[..] } else { w.pool_v16[..] };
        let m, ang = av1_prepare_intra_edges_u16(
            uv_buf, dst_off, w.uv_stride, false, uv_buf, 0,
            xpos, ypos, ce, re, utw, uth, has_l, has_t,
            tx_tr, tx_bl, seq.intra_edge_filter, uvm, angle, w.edge_buf16[..], w.bd,
        );
        av1_intra_pred_u16(uv_buf, dst_off, w.uv_stride, w.edge_buf16[..], utw * 4, uth * 4, max_w, max_h, m, ang, is_sm, seq.intra_edge_filter, w.bd);
        return;
    }
    let uv_buf = if pl == 0 { w.pool_u[..] } else { w.pool_v[..] };
    let m, ang = av1_prepare_intra_edges(
        uv_buf, dst_off, w.uv_stride, false, uv_buf, 0,
        xpos, ypos, ce, re, utw, uth, has_l, has_t,
        tx_tr, tx_bl, seq.intra_edge_filter, uvm, angle, w.edge_buf[..],
    );
    av1_intra_pred(uv_buf, dst_off, w.uv_stride, w.edge_buf[..], utw * 4, uth * 4, max_w, max_h, m, ang, is_sm, seq.intra_edge_filter);
}

fn av1_inv_txfm_add_uv(w: Av1TileWork&, pl: i64, dst_off: i64, eob: i32, tx: i32, txtp: i32) {
    if w.mt_zc {
        let p_id: i32 = 1 + (pl as! i32);
        let px = ((w.bx >> w.ss_hor) as! i64) * 4;
        let py = ((w.by >> w.ss_ver) as! i64) * 4;
        if w.bd > 8 { av1_inv_txfm_add_dst_u16(w, p_id, px, py, eob, tx, txtp); }
        else { av1_inv_txfm_add_dst_u8(w, p_id, px, py, eob, tx, txtp); }
        return;
    }
    if w.bd > 8 {
        let uv_buf = if pl == 0 { w.pool_u16[..] } else { w.pool_v16[..] };
        av1_inv_txfm_add_u16(uv_buf, dst_off, w.uv_stride, w.cf[..], eob, tx, txtp, w.last_col_lut, w.tmp_tx[..], w.bd);
        return;
    }
    let uv_buf = if pl == 0 { w.pool_u[..] } else { w.pool_v[..] };
    av1_inv_txfm_add(uv_buf, dst_off, w.uv_stride, w.cf[..], eob, tx, txtp, w.last_col_lut, w.tmp_tx[..]);
}

fn av1_recon_intra_uv_tx(
    w:         Av1TileWork&,
    ts:        Av1TileState&,
    seq:       const Av1SequenceHeader&,
    hdr:       const Av1FrameHeader&,
    src:       const u8[:],
    b:         const Av1Block&,
    a_ctx:     Av1BlockCtx&,
    pl:        i64,
    cbx4:      i32,
    cby4:      i32,
    init_cx:   i32,
    init_cy:   i32,
    sub_cw4:   i32,
    sub_ch4:   i32,
    uv_has_tr: bool,
    uv_has_bl: bool,
    is_sm:     bool,
    x:         i32,
    y:         i32,
    utw:       i32,
    uth:       i32,
) {
    let xpos = (w.bx >> w.ss_hor) as! i64;
    let ypos = (w.by >> w.ss_ver) as! i64;
    let dst_off = w.cur_slot * w.slot_cap_uv + (ypos * 4) * w.uv_stride + xpos * 4;
    let skip_pred = (b.uv_mode == AV1_CFL_PRED && b.cfl_alpha[pl] != 0) || b.pal_sz[1] != 0;
    if !skip_pred {
        let tx_tr = !((y > init_cy || !uv_has_tr) && (x + utw >= sub_cw4));
        let tx_bl = !(x > init_cx || (!uv_has_bl && y + uth >= sub_ch4));
        let uvm = if b.uv_mode == AV1_CFL_PRED { AV1_DC_PRED } else { b.uv_mode };
        av1_intra_pred_uv_bd(w, ts, seq, hdr, pl, dst_off, xpos, ypos, tx_tr, tx_bl, uvm, b.uv_angle, is_sm, utw, uth);
    }
    if b.skip {
        av1_fill_u8(a_ctx.ccoef[..], pl * 32 + cbx4 + x, utw, 0x40);
        av1_fill_u8(w.l_ctx.ccoef[..], pl * 32 + cby4 + y, uth, 0x40);
        return;
    }
    var txtp:   i32 = 0;
    var cf_ctx: u8  = 0x40;
    let eob = av1_decode_coefs(w, ts, hdr, src, a_ctx.ccoef[..], pl * 32 + cbx4 + x, w.l_ctx.ccoef[..], pl * 32 + cby4 + y, b.uvtx, b, true, 1 + (pl as! i32), txtp, cf_ctx);
    let ctw = av1_imin(utw, (w.bw - w.bx + w.ss_hor) >> w.ss_hor);
    let cth = av1_imin(uth, (w.bh - w.by + w.ss_ver) >> w.ss_ver);
    av1_fill_u8(a_ctx.ccoef[..], pl * 32 + cbx4 + x, ctw, cf_ctx);
    av1_fill_u8(w.l_ctx.ccoef[..], pl * 32 + cby4 + y, cth, cf_ctx);
    if eob >= 0 { av1_inv_txfm_add_uv(w, pl, dst_off, eob, b.uvtx, txtp); }
}

fn av1_recon_intra_uv_plane(
    w:         Av1TileWork&,
    ts:        Av1TileState&,
    seq:       const Av1SequenceHeader&,
    hdr:       const Av1FrameHeader&,
    src:       const u8[:],
    b:         const Av1Block&,
    a_ctx:     Av1BlockCtx&,
    pl:        i64,
    cbx4:      i32,
    cby4:      i32,
    init_cx:   i32,
    init_cy:   i32,
    sub_cw4:   i32,
    sub_ch4:   i32,
    uv_has_tr: bool,
    uv_has_bl: bool,
    is_sm:     bool,
    utw:       i32,
    uth:       i32,
) {
    let save_bx = w.bx;
    let save_by = w.by;
    var y = init_cy;
    while y < sub_ch4 {
        w.by = save_by + (y << w.ss_ver);
        var x = init_cx;
        while x < sub_cw4 {
            w.bx = save_bx + (x << w.ss_hor);
            av1_recon_intra_uv_tx(
                w, ts, seq, hdr, src, b, a_ctx, pl, cbx4, cby4,
                init_cx, init_cy, sub_cw4, sub_ch4, uv_has_tr, uv_has_bl, is_sm, x, y, utw, uth,
            );
            x += utw;
        }
        y += uth;
    }
    w.by = save_by;
    w.bx = save_bx;
}

fn av1_recon_intra_uv_pal(w: Av1TileWork&, cbw4: i32, cbh4: i32) {
    if w.mt_zc {
        let px = ((w.bx >> w.ss_hor) as! i64) * 4;
        let py = ((w.by >> w.ss_ver) as! i64) * 4;
        if w.bd > 8 {
            av1_pal_pred_u16(w.zc_tmp16[..], 0, 192, w.pal16[8..16], w.pal_idx_uv[..], cbw4 * 4, cbh4 * 4);
            ktv_av1_mt_dst_write_u16(w.mt_ctx_id, 1, px, py, cbw4 * 4, cbh4 * 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
            av1_pal_pred_u16(w.zc_tmp16[..], 0, 192, w.pal16[16..24], w.pal_idx_uv[..], cbw4 * 4, cbh4 * 4);
            ktv_av1_mt_dst_write_u16(w.mt_ctx_id, 2, px, py, cbw4 * 4, cbh4 * 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
            return;
        }
        av1_pal_pred(w.zc_tmp[..], 0, 192, w.pal[8..16], w.pal_idx_uv[..], cbw4 * 4, cbh4 * 4);
        ktv_av1_mt_dst_write_u8(w.mt_ctx_id, 1, px, py, cbw4 * 4, cbh4 * 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
        av1_pal_pred(w.zc_tmp[..], 0, 192, w.pal[16..24], w.pal_idx_uv[..], cbw4 * 4, cbh4 * 4);
        ktv_av1_mt_dst_write_u8(w.mt_ctx_id, 2, px, py, cbw4 * 4, cbh4 * 4, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
        return;
    }
    let uv_off = w.cur_slot * w.slot_cap_uv + ((w.by >> w.ss_ver) * 4) * w.uv_stride + ((w.bx >> w.ss_hor) * 4);
    if w.bd > 8 {
        av1_pal_pred_u16(w.pool_u16[..], uv_off, w.uv_stride, w.pal16[8..16], w.pal_idx_uv[..], cbw4 * 4, cbh4 * 4);
        av1_pal_pred_u16(w.pool_v16[..], uv_off, w.uv_stride, w.pal16[16..24], w.pal_idx_uv[..], cbw4 * 4, cbh4 * 4);
        return;
    }
    av1_pal_pred(w.pool_u[..], uv_off, w.uv_stride, w.pal[8..16], w.pal_idx_uv[..], cbw4 * 4, cbh4 * 4);
    av1_pal_pred(w.pool_v[..], uv_off, w.uv_stride, w.pal[16..24], w.pal_idx_uv[..], cbw4 * 4, cbh4 * 4);
}

fn av1_recon_intra_uv_loop(
    w:         Av1TileWork&,
    ts:        Av1TileState&,
    seq:       const Av1SequenceHeader&,
    hdr:       const Av1FrameHeader&,
    src:       const u8[:],
    b:         const Av1Block&,
    a_ctx:     Av1BlockCtx&,
    cbx4:      i32,
    cby4:      i32,
    init_cx:   i32,
    init_cy:   i32,
    sub_cw4:   i32,
    sub_ch4:   i32,
    uv_has_tr: bool,
    uv_has_bl: bool,
) {
    let auv = a_ctx.uvmode[cbx4] as! i32;
    let luv = w.l_ctx.uvmode[cby4] as! i32;
    let is_sm = (auv >= 9 && auv <= 11) || (luv >= 9 && luv <= 11);
    let utw = AV1_TXFM_DIMS[b.uvtx * 8] as! i32;
    let uth = AV1_TXFM_DIMS[b.uvtx * 8 + 1] as! i32;
    for pl in 2 {
        av1_recon_intra_uv_plane(
            w, ts, seq, hdr, src, b, a_ctx, pl, cbx4, cby4,
            init_cx, init_cy, sub_cw4, sub_ch4, uv_has_tr, uv_has_bl, is_sm, utw, uth,
        );
    }
}

fn av1_recon_intra_uv_quad(
    w:        Av1TileWork&,
    ts:       Av1TileState&,
    seq:      const Av1SequenceHeader&,
    hdr:      const Av1FrameHeader&,
    src:      const u8[:],
    b:        const Av1Block&,
    a_ctx:    Av1BlockCtx&,
    cbx4:     i32,
    cby4:     i32,
    cw4:      i32,
    ch4:      i32,
    cbw4:     i32,
    cbh4:     i32,
    intra_ef: i32,
    init_x:   i32,
    init_y:   i32,
) {
    if init_x == 0 && init_y == 0 {
        if b.uv_mode == AV1_CFL_PRED {
            av1_recon_intra_cfl(w, ts, b, cw4, ch4, cbw4, cbh4);
        } else if b.pal_sz[1] != 0 {
            av1_recon_intra_uv_pal(w, cbw4, cbh4);
        }
    }
    let lsh: u32 = if w.ss_ver != 0 { 0 } else if w.ss_hor != 0 { 1 } else { 2 };
    let uv_has_tr = ((init_x + 16) >> w.ss_hor) < cw4 || (init_y == 0 && (intra_ef & (AV1_EDGE_I420_TR >> lsh)) != 0);
    let uv_has_bl = init_x == 0 && (((init_y + 16) >> w.ss_ver) < ch4 || (intra_ef & (AV1_EDGE_I420_BL >> lsh)) != 0);
    av1_recon_intra_uv_loop(
        w, ts, seq, hdr, src, b, a_ctx, cbx4, cby4,
        init_x >> w.ss_hor, init_y >> w.ss_ver,
        av1_imin(cw4, (init_x + 16) >> w.ss_hor), av1_imin(ch4, (init_y + 16) >> w.ss_ver),
        uv_has_tr, uv_has_bl,
    );
}

fn av1_recon_b_intra(
    w:        Av1TileWork&,
    ts:       Av1TileState&,
    seq:      const Av1SequenceHeader&,
    hdr:      const Av1FrameHeader&,
    src:      const u8[:],
    b:        const Av1Block&,
    a_ctx:    Av1BlockCtx&,
    bs:       i32,
    intra_ef: i32,
) {
    let bx4 = w.bx & 31;
    let by4 = w.by & 31;
    let cbx4 = bx4 >> w.ss_hor;
    let cby4 = by4 >> w.ss_ver;
    let bw4 = AV1_BLOCK_DIMS[bs * 4] as! i32;
    let bh4 = AV1_BLOCK_DIMS[bs * 4 + 1] as! i32;
    let w4 = av1_imin(bw4, w.bw - w.bx);
    let h4 = av1_imin(bh4, w.bh - w.by);
    let cw4 = (w4 + w.ss_hor) >> w.ss_hor;
    let ch4 = (h4 + w.ss_ver) >> w.ss_ver;
    let cbw4 = (bw4 + w.ss_hor) >> w.ss_hor;
    let cbh4 = (bh4 + w.ss_ver) >> w.ss_ver;
    let has_uv = w.has_chroma && (bw4 > w.ss_hor || (w.bx & 1) != 0) && (bh4 > w.ss_ver || (w.by & 1) != 0);
    var iy: i32 = 0;
    while iy < h4 {
        var ix: i32 = 0;
        while ix < w4 {
            av1_recon_intra_y_quad(w, ts, seq, hdr, src, b, a_ctx, bx4, by4, w4, h4, bw4, bh4, intra_ef, ix, iy);
            if has_uv {
                av1_recon_intra_uv_quad(w, ts, seq, hdr, src, b, a_ctx, cbx4, cby4, cw4, ch4, cbw4, cbh4, intra_ef, ix, iy);
            }
            ix += 16;
        }
        iy += 16;
    }
}

fn av1_ref_plane(w: const Av1TileWork&, slot: i64, pl: i32) -> const u8[:], i64, i64 {
    if pl == 0 { return w.pool_y[..], slot * w.slot_cap_y, w.y_stride; }
    if pl == 1 { return w.pool_u[..], slot * w.slot_cap_uv, w.uv_stride; }
    return w.pool_v[..], slot * w.slot_cap_uv, w.uv_stride;
}

fn av1_ref_plane_u16(w: const Av1TileWork&, slot: i64, pl: i32) -> const u16[:], i64, i64 {
    if pl == 0 { return w.pool_y16[..], slot * w.slot_cap_y, w.y_stride; }
    if pl == 1 { return w.pool_u16[..], slot * w.slot_cap_uv, w.uv_stride; }
    return w.pool_v16[..], slot * w.slot_cap_uv, w.uv_stride;
}

fn av1_mc_unscaled_mt_bilin_u16(
    w:        Av1TileWork&,
    dst16_px: u16[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    bw:       i64,
    bh:       i64,
    dx:       i64,
    dy:       i64,
    pw:       i32,
    ph:       i32,
    pre:      i64,
    post:     i64,
    hmx:      i64,
    hmy:      i64,
    amx:      i32,
    amy:      i32,
    flt_h:    i32,
    flt_v:    i32,
    pl:       i32,
    ref_slot: i64,
    is_prep:  bool,
) {
    ktv_av1_mt_emu_edge_u16(w.mt_ctx_id, ref_slot, pl, bw + hmx * (pre + post), bh + hmy * (pre + post), pw, ph, dx - hmx * pre, dy - hmy * pre, w.emu16[..], 192, w.bd);
    let emu_off = 192 * hmy * pre + hmx * pre;
    if is_prep {
        av1_mc_prep_u16(dst16, w.emu16[..], emu_off, 192, bw, bh, amx, amy, flt_h, flt_v, w.mc_mid[..], w.bd);
        return;
    }
    av1_mc_put_u16(dst16_px, dst_off, ds, w.emu16[..], emu_off, 192, bw, bh, amx, amy, flt_h, flt_v, w.mc_mid[..], w.bd);
}

fn av1_mc_unscaled_mt_u16(
    w:        Av1TileWork&,
    dst16_px: u16[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    bw:       i64,
    bh:       i64,
    dx:       i64,
    dy:       i64,
    pw:       i32,
    ph:       i32,
    pre:      i64,
    post:     i64,
    hmx:      i64,
    hmy:      i64,
    amx:      i32,
    amy:      i32,
    flt_h:    i32,
    flt_v:    i32,
    pl:       i32,
    ref_slot: i64,
    is_prep:  bool,
    to_dst:   bool,
    dst_x:    i64,
    dst_y:    i64,
) {
    let fh_off: i64 = av1_subpel_tap_off(flt_h, amx, bw);
    let fv_off: i64 = av1_subpel_tap_off(flt_v, amy, bh);
    if is_prep {
        let bias: i32 = if w.bd > 8 { 8192 } else { 0 };
        ktv_av1_mt_mc_prep_u16(w.mt_ctx_id, ref_slot, pl, dst16, pw, ph, dx, dy, pre, post, hmx, hmy, bw, bh, fh_off, fv_off, w.mc_mid[..], w.emu16[..], w.bd, bias);
        return;
    }
    let max_px: i32 = (1 << (w.bd as! u32)) - 1;
    if to_dst {
        ktv_av1_mt_mc_put_dst_u16(
            w.mt_ctx_id, ref_slot, pl, dst_x, dst_y, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1,
            pw, ph, dx, dy, pre, post, hmx, hmy, bw, bh, fh_off, fv_off, w.mc_mid[..], w.emu16[..], w.bd, max_px,
        );
        return;
    }
    ktv_av1_mt_mc_put_u16(w.mt_ctx_id, ref_slot, pl, dst16_px, dst_off, ds, pw, ph, dx, dy, pre, post, hmx, hmy, bw, bh, fh_off, fv_off, w.mc_mid[..], w.emu16[..], w.bd, max_px);
}

fn av1_mc_unscaled_u16(
    w:        Av1TileWork&,
    dst16_px: u16[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    bw:       i64,
    bh:       i64,
    dx:       i64,
    dy:       i64,
    pw:       i32,
    ph:       i32,
    pre:      i64,
    post:     i64,
    hmx:      i64,
    hmy:      i64,
    amx:      i32,
    amy:      i32,
    flt_h:    i32,
    flt_v:    i32,
    pl:       i32,
    ref_slot: i64,
    need_emu: bool,
    is_prep:  bool,
    to_dst:   bool,
    dst_x:    i64,
    dst_y:    i64,
) {
    if w.mt_ctx_id >= 0 {
        av1_mc_unscaled_mt_u16(w, dst16_px, dst16, dst_off, ds, bw, bh, dx, dy, pw, ph, pre, post, hmx, hmy, amx, amy, flt_h, flt_v, pl, ref_slot, is_prep, to_dst, dst_x, dst_y);
        return;
    }
    let ref_px = if pl == 0 { w.pool_y16[..] } else if pl == 1 { w.pool_u16[..] } else { w.pool_v16[..] };
    let ref_base = ref_slot * (if pl == 0 { w.slot_cap_y } else { w.slot_cap_uv });
    let rstride = if pl == 0 { w.y_stride } else { w.uv_stride };
    var src_px = ref_px;
    var soff = ref_base + dy * rstride + dx;
    var ss = rstride;
    if need_emu {
        av1_emu_edge_u16(bw + hmx * (pre + post), bh + hmy * (pre + post), pw, ph, dx - hmx * pre, dy - hmy * pre, w.emu16[..], 192, ref_px, ref_base, rstride, w.bd);
        src_px = w.emu16[..];
        soff = 192 * hmy * pre + hmx * pre;
        ss = 192;
    }
    if is_prep {
        av1_mc_prep_u16(dst16, src_px, soff, ss, bw, bh, amx, amy, flt_h, flt_v, w.mc_mid[..], w.bd);
    } else {
        av1_mc_put_u16(dst16_px, dst_off, ds, src_px, soff, ss, bw, bh, amx, amy, flt_h, flt_v, w.mc_mid[..], w.bd);
    }
}

fn av1_mc_unscaled_mt_8(
    w:        Av1TileWork&,
    dst8:     u8[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    bw:       i64,
    bh:       i64,
    dx:       i64,
    dy:       i64,
    pw:       i32,
    ph:       i32,
    pre:      i64,
    post:     i64,
    hmx:      i64,
    hmy:      i64,
    amx:      i32,
    amy:      i32,
    flt_h:    i32,
    flt_v:    i32,
    pl:       i32,
    ref_slot: i64,
    is_prep:  bool,
    to_dst:   bool,
    dst_x:    i64,
    dst_y:    i64,
) {
    let fh_off: i64 = av1_subpel_tap_off(flt_h, amx, bw);
    let fv_off: i64 = av1_subpel_tap_off(flt_v, amy, bh);
    if is_prep {
        ktv_av1_mt_mc_prep_u8(w.mt_ctx_id, ref_slot, pl, dst16, pw, ph, dx, dy, pre, post, hmx, hmy, bw, bh, fh_off, fv_off, w.mc_mid[..], w.emu[..]);
        return;
    }
    if to_dst {
        ktv_av1_mt_mc_put_dst_u8(
            w.mt_ctx_id, ref_slot, pl, dst_x, dst_y, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1,
            pw, ph, dx, dy, pre, post, hmx, hmy, bw, bh, fh_off, fv_off, w.mc_mid[..], w.emu[..],
        );
        return;
    }
    ktv_av1_mt_mc_put_u8(w.mt_ctx_id, ref_slot, pl, dst8, dst_off, ds, pw, ph, dx, dy, pre, post, hmx, hmy, bw, bh, fh_off, fv_off, w.mc_mid[..], w.emu[..]);
}

fn av1_mc_unscaled_8(
    w:        Av1TileWork&,
    dst8:     u8[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    bw:       i64,
    bh:       i64,
    dx:       i64,
    dy:       i64,
    pw:       i32,
    ph:       i32,
    pre:      i64,
    post:     i64,
    hmx:      i64,
    hmy:      i64,
    amx:      i32,
    amy:      i32,
    flt_h:    i32,
    flt_v:    i32,
    pl:       i32,
    ref_slot: i64,
    need_emu: bool,
    is_prep:  bool,
    to_dst:   bool,
    dst_x:    i64,
    dst_y:    i64,
) {
    if w.mt_ctx_id >= 0 {
        av1_mc_unscaled_mt_8(w, dst8, dst16, dst_off, ds, bw, bh, dx, dy, pw, ph, pre, post, hmx, hmy, amx, amy, flt_h, flt_v, pl, ref_slot, is_prep, to_dst, dst_x, dst_y);
        return;
    }
    let ref_px = if pl == 0 { w.pool_y[..] } else if pl == 1 { w.pool_u[..] } else { w.pool_v[..] };
    let ref_base = ref_slot * (if pl == 0 { w.slot_cap_y } else { w.slot_cap_uv });
    let rstride = if pl == 0 { w.y_stride } else { w.uv_stride };
    var src_px = ref_px;
    var soff = ref_base + dy * rstride + dx;
    var ss = rstride;
    if need_emu {
        av1_emu_edge(bw + hmx * (pre + post), bh + hmy * (pre + post), pw, ph, dx - hmx * pre, dy - hmy * pre, w.emu[..], 192, ref_px, ref_base, rstride);
        src_px = w.emu[..];
        soff = 192 * hmy * pre + hmx * pre;
        ss = 192;
    }
    if is_prep {
        av1_mc_prep(dst16, src_px, soff, ss, bw, bh, amx, amy, flt_h, flt_v, w.mc_mid[..]);
    } else {
        av1_mc_put(dst8, dst_off, ds, src_px, soff, ss, bw, bh, amx, amy, flt_h, flt_v, w.mc_mid[..]);
    }
}

fn av1_mc_unscaled(
    w:        Av1TileWork&,
    dst8:     u8[:],
    dst16_px: u16[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    bw4:      i32,
    bh4:      i32,
    bx:       i32,
    by:       i32,
    pl:       i32,
    mv:       Av1Mv,
    ref_slot: i64,
    flt2d:    i32,
    ref_w:    i32,
    ref_h:    i32,
    is_prep:  bool,
    to_dst:   bool,
    dst_x:    i64,
    dst_y:    i64,
) {
    let ss_hor = if pl != 0 { w.ss_hor } else { 0 };
    let ss_ver = if pl != 0 { w.ss_ver } else { 0 };
    let h_mul = 4 >> (ss_hor as! u32);
    let v_mul = 4 >> (ss_ver as! u32);
    let mvx = mv.x as! i32;
    let mvy = mv.y as! i32;
    let mx = mvx & (15 >> (1 - ss_hor as! u32));
    let my = mvy & (15 >> (1 - ss_ver as! u32));
    let dx = bx * h_mul + (mvx >> (3 + ss_hor));
    let dy = by * v_mul + (mvy >> (3 + ss_ver));
    let pw = (ref_w + ss_hor) >> ss_hor;
    let ph = (ref_h + ss_ver) >> ss_ver;
    let pre: i64 = 3;
    let post = pre + 1;
    let bw = bw4 * h_mul;
    let bh = bh4 * v_mul;
    let hmx = if mx != 0 { 1 } else { 0 };
    let hmy = if my != 0 { 1 } else { 0 };
    guard flt2d >= 0 && flt2d < 10 else { return; }
    let flt_h = AV1_FILTER_DIR[flt2d * 2] as! i32;
    let flt_v = AV1_FILTER_DIR[flt2d * 2 + 1] as! i32;
    let amx = mx << (1 - ss_hor);
    let amy = my << (1 - ss_ver);
    let need_emu = dx < hmx * pre || dy < hmy * pre || dx + bw + hmx * post > pw || dy + bh + hmy * post > ph;
    if w.bd > 8 {
        av1_mc_unscaled_u16(w, dst16_px, dst16, dst_off, ds, bw, bh, dx, dy, pw, ph, pre, post, hmx, hmy, amx, amy, flt_h, flt_v, pl, ref_slot, need_emu, is_prep, to_dst, dst_x, dst_y);
        return;
    }
    av1_mc_unscaled_8(w, dst8, dst16, dst_off, ds, bw, bh, dx, dy, pw, ph, pre, post, hmx, hmy, amx, amy, flt_h, flt_v, pl, ref_slot, need_emu, is_prep, to_dst, dst_x, dst_y);
}

fn av1_scale_mv_coord(val: i64, scale: i64) -> i32 {
    let t: i64 = val * scale + (scale - 0x4000) * 8;
    let v = ((iabs64(t) + 128) >> 8) as! i32;
    return av1_apply_sign_i64(v, t) + 32;
}

fn av1_mc_do_scaled(
    w:        Av1TileWork&,
    dst8:     u8[:],
    dst16_px: u16[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    bw4:      i32,
    bh4:      i32,
    bx:       i32,
    by:       i32,
    pl:       i32,
    mv:       Av1Mv,
    ref_slot: i64,
    ref_idx:  i32,
    flt2d:    i32,
    ref_w:    i32,
    ref_h:    i32,
    is_prep:  bool,
) {
    let ss_hor = if pl != 0 { w.ss_hor } else { 0 };
    let ss_ver = if pl != 0 { w.ss_ver } else { 0 };
    let h_mul = 4 >> (ss_hor as! u32);
    let v_mul = 4 >> (ss_ver as! u32);
    let ox = ((bx * h_mul) << 4) + (mv.x as! i32) * (1 << (1 - ss_hor));
    let oy = ((by * v_mul) << 4) + (mv.y as! i32) * (1 << (1 - ss_ver));
    let px = av1_scale_mv_coord(ox, w.ref_scale_x[ref_idx]);
    let py = av1_scale_mv_coord(oy, w.ref_scale_y[ref_idx]);
    let left = px >> 10;
    let top = py >> 10;
    let right = ((px + (bw4 * h_mul - 1) * w.ref_step_x[ref_idx]) >> 10) + 1;
    let bottom = ((py + (bh4 * v_mul - 1) * w.ref_step_y[ref_idx]) >> 10) + 1;
    let pw = (ref_w + ss_hor) >> ss_hor;
    let ph = (ref_h + ss_ver) >> ss_ver;
    guard flt2d >= 0 && flt2d < 10 else { return; }
    let flt_h = AV1_FILTER_DIR[flt2d * 2] as! i32;
    let flt_v = AV1_FILTER_DIR[flt2d * 2 + 1] as! i32;
    if w.bd > 8 {
        let ref_px, ref_base, rstride = av1_ref_plane_u16(w, ref_slot, pl);
        var src_px = ref_px;
        var soff = ref_base + top * rstride + left;
        var ss = rstride;
        if w.mt_ctx_id >= 0 {
            ktv_av1_mt_emu_edge_u16(w.mt_ctx_id, ref_slot, pl, right - left + 7, bottom - top + 7, pw, ph, left - 3, top - 3, w.emu16[..], 320, w.bd);
            src_px = w.emu16[..];
            soff = 320 * 3 + 3;
            ss = 320;
        } else if left < 3 || top < 3 || right + 4 > pw || bottom + 4 > ph {
            av1_emu_edge_u16(right - left + 7, bottom - top + 7, pw, ph, left - 3, top - 3, w.emu16[..], 320, ref_px, ref_base, rstride, w.bd);
            src_px = w.emu16[..];
            soff = 320 * 3 + 3;
            ss = 320;
        }
        av1_mc_scaled_u16(dst16_px, dst16, dst_off, ds, src_px, soff, ss, bw4 * h_mul, bh4 * v_mul, px & 0x3ff, py & 0x3ff, w.ref_step_x[ref_idx], w.ref_step_y[ref_idx], flt_h, flt_v, w.mc_mid[..], is_prep, w.bd);
        return;
    }
    let ref_px, ref_base, rstride = av1_ref_plane(w, ref_slot, pl);
    var src_px = ref_px;
    var soff = ref_base + top * rstride + left;
    var ss = rstride;
    if w.mt_ctx_id >= 0 {
        ktv_av1_mt_emu_edge_u8(w.mt_ctx_id, ref_slot, pl, right - left + 7, bottom - top + 7, pw, ph, left - 3, top - 3, w.emu[..], 320);
        src_px = w.emu[..];
        soff = 320 * 3 + 3;
        ss = 320;
    } else if left < 3 || top < 3 || right + 4 > pw || bottom + 4 > ph {
        av1_emu_edge(right - left + 7, bottom - top + 7, pw, ph, left - 3, top - 3, w.emu[..], 320, ref_px, ref_base, rstride);
        src_px = w.emu[..];
        soff = 320 * 3 + 3;
        ss = 320;
    }
    av1_mc_scaled(dst8, dst16, dst_off, ds, src_px, soff, ss, bw4 * h_mul, bh4 * v_mul, px & 0x3ff, py & 0x3ff, w.ref_step_x[ref_idx], w.ref_step_y[ref_idx], flt_h, flt_v, w.mc_mid[..], is_prep);
}

fn av1_mc(
    w:         Av1TileWork&,
    dst8:      u8[:],
    dst16_px:  u16[:],
    dst16:     i16[:],
    dst_off:   i64,
    ds:        i64,
    bw4:       i32,
    bh4:       i32,
    bx:        i32,
    by:        i32,
    pl:        i32,
    mv:        Av1Mv,
    ref_slot:  i64,
    ref_idx:   i32,
    flt2d:     i32,
    ref_w:     i32,
    ref_h:     i32,
    is_scaled: bool,
    is_prep:   bool,
    to_dst:    bool,
    dst_x:     i64,
    dst_y:     i64,
) {
    if is_scaled {
        if to_dst && !is_prep {
            let ss_hor = if pl != 0 { w.ss_hor } else { 0 };
            let ss_ver = if pl != 0 { w.ss_ver } else { 0 };
            let bw: i64 = bw4 * (4 >> (ss_hor as! u32));
            let bh: i64 = bh4 * (4 >> (ss_ver as! u32));
            if w.bd > 8 {
                av1_mc_do_scaled(w, dst8, w.zc_tmp16[..], dst16, 0, 192, bw4, bh4, bx, by, pl, mv, ref_slot, ref_idx, flt2d, ref_w, ref_h, false);
                ktv_av1_mt_dst_write_u16(w.mt_ctx_id, pl, dst_x, dst_y, bw, bh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
                return;
            }
            av1_mc_do_scaled(w, w.zc_tmp[..], dst16_px, dst16, 0, 192, bw4, bh4, bx, by, pl, mv, ref_slot, ref_idx, flt2d, ref_w, ref_h, false);
            ktv_av1_mt_dst_write_u8(w.mt_ctx_id, pl, dst_x, dst_y, bw, bh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
            return;
        }
        av1_mc_do_scaled(w, dst8, dst16_px, dst16, dst_off, ds, bw4, bh4, bx, by, pl, mv, ref_slot, ref_idx, flt2d, ref_w, ref_h, is_prep);
        return;
    }
    av1_mc_unscaled(w, dst8, dst16_px, dst16, dst_off, ds, bw4, bh4, bx, by, pl, mv, ref_slot, flt2d, ref_w, ref_h, is_prep, to_dst, dst_x, dst_y);
}

fn av1_warp_block_coords(
    w:      const Av1TileWork&,
    wm:     const Av1WarpedParams&,
    ss_hor: i32,
    ss_ver: i32,
    x:      i32,
    mat3_y: i64,
    mat5_y: i64,
) -> i32, i32, i32, i32 {
    let sx = w.bx * 4 + ((x + 4) << ss_hor);
    let mvx = ((wm.matrix[2] as! i64) * sx + mat3_y) >> ss_hor;
    let mvy = ((wm.matrix[4] as! i64) * sx + mat5_y) >> ss_ver;
    let dx = ((mvx >> 16) as! i32) - 4;
    let dy = ((mvy >> 16) as! i32) - 4;
    let mx = (((mvx as! i32) & 0xffff) - wm.alpha * 4 - wm.beta * 7) & ~0x3f;
    let my = (((mvy as! i32) & 0xffff) - wm.gamma * 4 - wm.delta * 4) & ~0x3f;
    return dx, dy, mx, my;
}

fn av1_warp_block_u16(
    w:        Av1TileWork&,
    dst16_px: u16[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    d16_off:  i64,
    d16s:     i64,
    pl:       i32,
    ref_slot: i64,
    ref_px:   const u16[:],
    ref_base: i64,
    rstride:  i64,
    pw:       i32,
    ph:       i32,
    ss_hor:   i32,
    ss_ver:   i32,
    x:        i32,
    y:        i32,
    dx:       i32,
    dy:       i32,
    mx:       i32,
    my:       i32,
    abcd:     const i32[4]&,
    is_prep:  bool,
) {
    var src_px = ref_px;
    var soff = ref_base + dy * rstride + dx;
    var ss = rstride;
    if w.mt_ctx_id >= 0 {
        ktv_av1_mt_emu_edge_u16(w.mt_ctx_id, ref_slot, pl, 15, 15, pw, ph, dx - 3, dy - 3, w.emu16[..], 32, w.bd);
        src_px = w.emu16[..]; soff = 32 * 3 + 3; ss = 32;
    } else if dx < 3 || dx + 12 > pw || dy < 3 || dy + 12 > ph {
        av1_emu_edge_u16(15, 15, pw, ph, dx - 3, dy - 3, w.emu16[..], 32, ref_px, ref_base, rstride, w.bd);
        src_px = w.emu16[..]; soff = 32 * 3 + 3; ss = 32;
    }
    if w.mt_zc && !is_prep {
        let wx = ((w.bx >> ss_hor) * 4 + x) as! i64;
        let wy = ((w.by >> ss_ver) * 4 + y) as! i64;
        av1_warp_8x8_u16(w.zc_tmp16[..], dst16, 0, 192, d16_off + y * d16s + x, d16s, src_px, soff, ss, abcd, mx, my, false, w.bd);
        ktv_av1_mt_dst_write_u16(w.mt_ctx_id, pl, wx, wy, 8, 8, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
        return;
    }
    av1_warp_8x8_u16(dst16_px, dst16, dst_off + y * ds + x, ds, d16_off + y * d16s + x, d16s, src_px, soff, ss, abcd, mx, my, is_prep, w.bd);
}

fn av1_warp_affine_u16(
    w:        Av1TileWork&,
    dst16_px: u16[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    d16_off:  i64,
    d16s:     i64,
    bw4:      i32,
    bh4:      i32,
    pl:       i32,
    ref_slot: i64,
    ref_w:    i32,
    ref_h:    i32,
    wm:       const Av1WarpedParams&,
    is_prep:  bool,
) {
    let ss_hor = if pl != 0 { w.ss_hor } else { 0 };
    let ss_ver = if pl != 0 { w.ss_ver } else { 0 };
    let h_mul = 4 >> (ss_hor as! u32);
    let v_mul = 4 >> (ss_ver as! u32);
    let pw = (ref_w + ss_hor) >> ss_hor;
    let ph = (ref_h + ss_ver) >> ss_ver;
    let ref_px, ref_base, rstride = av1_ref_plane_u16(w, ref_slot, pl);
    var abcd: i32[4] = [wm.alpha, wm.beta, wm.gamma, wm.delta];
    var y:    i32    = 0;
    while y < bh4 * v_mul {
        let sy = w.by * 4 + ((y + 4) << ss_ver);
        let mat3_y: i64 = (wm.matrix[3] as! i64) * sy + wm.matrix[0];
        let mat5_y: i64 = (wm.matrix[5] as! i64) * sy + wm.matrix[1];
        var x: i32 = 0;
        while x < bw4 * h_mul {
            let dx, dy, mx, my = av1_warp_block_coords(w, wm, ss_hor, ss_ver, x, mat3_y, mat5_y);
            av1_warp_block_u16(w, dst16_px, dst16, dst_off, ds, d16_off, d16s, pl, ref_slot, ref_px, ref_base, rstride, pw, ph, ss_hor, ss_ver, x, y, dx, dy, mx, my, abcd, is_prep);
            x += 8;
        }
        y += 8;
    }
}

fn av1_warp_block_u8(
    w:        Av1TileWork&,
    dst8:     u8[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    d16_off:  i64,
    d16s:     i64,
    pl:       i32,
    ref_slot: i64,
    ref_px:   const u8[:],
    ref_base: i64,
    rstride:  i64,
    pw:       i32,
    ph:       i32,
    ss_hor:   i32,
    ss_ver:   i32,
    x:        i32,
    y:        i32,
    dx:       i32,
    dy:       i32,
    mx:       i32,
    my:       i32,
    abcd:     const i32[4]&,
    is_prep:  bool,
) {
    var src_px = ref_px;
    var soff = ref_base + dy * rstride + dx;
    var ss = rstride;
    if w.mt_ctx_id >= 0 {
        ktv_av1_mt_emu_edge_u8(w.mt_ctx_id, ref_slot, pl, 15, 15, pw, ph, dx - 3, dy - 3, w.emu[..], 32);
        src_px = w.emu[..]; soff = 32 * 3 + 3; ss = 32;
    } else if dx < 3 || dx + 12 > pw || dy < 3 || dy + 12 > ph {
        av1_emu_edge(15, 15, pw, ph, dx - 3, dy - 3, w.emu[..], 32, ref_px, ref_base, rstride);
        src_px = w.emu[..]; soff = 32 * 3 + 3; ss = 32;
    }
    if w.mt_zc && !is_prep {
        let wx = ((w.bx >> ss_hor) * 4 + x) as! i64;
        let wy = ((w.by >> ss_ver) * 4 + y) as! i64;
        av1_warp_8x8(w.zc_tmp[..], dst16, 0, 192, d16_off + y * d16s + x, d16s, src_px, soff, ss, abcd, mx, my, false);
        ktv_av1_mt_dst_write_u8(w.mt_ctx_id, pl, wx, wy, 8, 8, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
        return;
    }
    av1_warp_8x8(dst8, dst16, dst_off + y * ds + x, ds, d16_off + y * d16s + x, d16s, src_px, soff, ss, abcd, mx, my, is_prep);
}

fn av1_warp_affine(
    w:        Av1TileWork&,
    dst8:     u8[:],
    dst16_px: u16[:],
    dst16:    i16[:],
    dst_off:  i64,
    ds:       i64,
    d16_off:  i64,
    d16s:     i64,
    bw4:      i32,
    bh4:      i32,
    pl:       i32,
    ref_slot: i64,
    ref_w:    i32,
    ref_h:    i32,
    wm:       const Av1WarpedParams&,
    is_prep:  bool,
) {
    if w.bd > 8 {
        av1_warp_affine_u16(w, dst16_px, dst16, dst_off, ds, d16_off, d16s, bw4, bh4, pl, ref_slot, ref_w, ref_h, wm, is_prep);
        return;
    }
    let ss_hor = if pl != 0 { w.ss_hor } else { 0 };
    let ss_ver = if pl != 0 { w.ss_ver } else { 0 };
    let h_mul = 4 >> (ss_hor as! u32);
    let v_mul = 4 >> (ss_ver as! u32);
    let pw = (ref_w + ss_hor) >> ss_hor;
    let ph = (ref_h + ss_ver) >> ss_ver;
    let ref_px, ref_base, rstride = av1_ref_plane(w, ref_slot, pl);
    var abcd: i32[4] = [wm.alpha, wm.beta, wm.gamma, wm.delta];
    var y:    i32    = 0;
    while y < bh4 * v_mul {
        let sy = w.by * 4 + ((y + 4) << ss_ver);
        let mat3_y: i64 = (wm.matrix[3] as! i64) * sy + wm.matrix[0];
        let mat5_y: i64 = (wm.matrix[5] as! i64) * sy + wm.matrix[1];
        var x: i32 = 0;
        while x < bw4 * h_mul {
            let dx, dy, mx, my = av1_warp_block_coords(w, wm, ss_hor, ss_ver, x, mat3_y, mat5_y);
            av1_warp_block_u8(w, dst8, dst16, dst_off, ds, d16_off, d16s, pl, ref_slot, ref_px, ref_base, rstride, pw, ph, ss_hor, ss_ver, x, y, dx, dy, mx, my, abcd, is_prep);
            x += 8;
        }
        y += 8;
    }
}

fn av1_obmc_mc_blend(
    w:       Av1TileWork&,
    refs:    const Av1RefMeta[:],
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bx:      i32,
    by:      i32,
    pl:      i32,
    ri:      i32,
    mv:      Av1Mv,
    flt:     i32,
    mc_w4:   i32,
    mc_h4:   i32,
    lap_s:   i64,
    bw_px:   i64,
    bh_px:   i64,
    is_vert: bool,
) {
    let rslot = w.ref_slot[ri];
    av1_mc(w, w.lap[..], w.lap16[..], w.comp0[..], 0, lap_s, mc_w4, mc_h4, bx, by, pl, mv, rslot, ri, flt, refs[rslot].width, refs[rslot].height, w.ref_scale_x[ri] != 0, false, false, 0, 0);
    if w.bd > 8 {
        if is_vert { av1_blend_v_u16(dst16, dst_off, ds, w.lap16[..], bw_px, bh_px, w.bd); }
        else { av1_blend_h_u16(dst16, dst_off, ds, w.lap16[..], bw_px, bh_px, w.bd); }
        return;
    }
    if is_vert { av1_blend_v(dst, dst_off, ds, w.lap[..], bw_px, bh_px); }
    else { av1_blend_h(dst, dst_off, ds, w.lap[..], bw_px, bh_px); }
}

fn av1_obmc_top(
    w:       Av1TileWork&,
    ts:      const Av1TileState&,
    rf:      const Av1RefMvFrame&,
    refs:    const Av1RefMeta[:],
    a_ctx:   const Av1BlockCtx&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    bx4:     i32,
    w4:      i32,
) {
    let bw4 = AV1_BLOCK_DIMS[bs * 4] as! i32;
    let bh4 = AV1_BLOCK_DIMS[bs * 4 + 1] as! i32;
    let ss_hor = if pl != 0 { w.ss_hor } else { 0 };
    let ss_ver = if pl != 0 { w.ss_ver } else { 0 };
    let h_mul = 4 >> (ss_hor as! u32);
    let v_mul = 4 >> (ss_ver as! u32);
    if w.by <= ts.row_start || (pl != 0 && (bw4 * h_mul) * (bh4 * v_mul) < 64) { return; }
    let lim = av1_imin(bw4 >> 1, 4);
    var i: i32 = 0;
    var x: i32 = 0;
    while x < w4 && i < lim {
        let cx = x | 1;
        let ar = rf.r[w.rt.r_off[(w.by & 31) + 4] + w.bx + cx];
        let aw4 = AV1_BLOCK_DIMS[(ar.bs as! i32) * 4] as! i32;
        let step4 = av1_iclip(aw4, 2, 16);
        if ar.ref0 > 0 {
            let ri = (ar.ref0 as! i32) - 1;
            let ow4 = av1_imin(step4, bw4);
            let oh4 = av1_imin(bh4, 16) >> 1;
            let flt = AV1_FILTER_2D[(a_ctx.filter[32 + bx4 + cx] as! i64) * 4 + a_ctx.filter[bx4 + cx]] as! i32;
            av1_obmc_mc_blend(w, refs, dst, dst16, dst_off + x * h_mul, ds, w.bx + x, w.by, pl, ri, ar.mv0, flt, ow4, (oh4 * 3 + 3) >> 2, ow4 * h_mul, h_mul * ow4, v_mul * oh4, false);
            i += 1;
        }
        x += step4;
    }
}

fn av1_obmc_left(
    w:       Av1TileWork&,
    ts:      const Av1TileState&,
    rf:      const Av1RefMvFrame&,
    refs:    const Av1RefMeta[:],
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    by4:     i32,
    h4:      i32,
) {
    let bw4 = AV1_BLOCK_DIMS[bs * 4] as! i32;
    let bh4 = AV1_BLOCK_DIMS[bs * 4 + 1] as! i32;
    let ss_hor = if pl != 0 { w.ss_hor } else { 0 };
    let ss_ver = if pl != 0 { w.ss_ver } else { 0 };
    let h_mul = 4 >> (ss_hor as! u32);
    let v_mul = 4 >> (ss_ver as! u32);
    if w.bx <= ts.col_start || (pl != 0 && (bw4 * h_mul < 4 || bh4 * v_mul < 4)) { return; }
    let lim = av1_imin(bh4 >> 1, 4);
    var i: i32 = 0;
    var y: i32 = 0;
    while y < h4 && i < lim {
        let ry = y | 1;
        let lr = rf.r[w.rt.r_off[(w.by & 31) + 5 + ry] + w.bx - 1];
        let lh4 = AV1_BLOCK_DIMS[(lr.bs as! i32) * 4 + 1] as! i32;
        let step4 = av1_iclip(lh4, 2, 16);
        if lr.ref0 > 0 {
            let ri = (lr.ref0 as! i32) - 1;
            let ow4 = av1_imin(bw4, 16) >> 1;
            let oh4 = av1_imin(step4, bh4);
            let flt = AV1_FILTER_2D[(w.l_ctx.filter[32 + by4 + ry] as! i64) * 4 + w.l_ctx.filter[by4 + ry]] as! i32;
            av1_obmc_mc_blend(w, refs, dst, dst16, dst_off + (y * v_mul) * ds, ds, w.bx, w.by + y, pl, ri, lr.mv0, flt, ow4, oh4, h_mul * ow4, h_mul * ow4, v_mul * oh4, true);
            i += 1;
        }
        y += step4;
    }
}

fn av1_obmc(
    w:       Av1TileWork&,
    ts:      const Av1TileState&,
    rf:      const Av1RefMvFrame&,
    refs:    const Av1RefMeta[:],
    a_ctx:   const Av1BlockCtx&,
    dst:     u8[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    bx4:     i32,
    by4:     i32,
    w4:      i32,
    h4:      i32,
) {
    if w.mt_zc {
        let sh = if pl != 0 { w.ss_hor } else { 0 };
        let sv = if pl != 0 { w.ss_ver } else { 0 };
        let hm = 4 >> (sh as! u32);
        let vm = 4 >> (sv as! u32);
        let bw4 = AV1_BLOCK_DIMS[bs * 4] as! i32;
        let bh4 = AV1_BLOCK_DIMS[bs * 4 + 1] as! i32;
        let x0 = ((w.bx >> sh) * 4) as! i64;
        let y0 = ((w.by >> sv) * 4) as! i64;
        let pw = bw4 * hm;
        let ph = bh4 * vm;
        if w.bd > 8 {
            ktv_av1_mt_dst_read_u16(w.mt_ctx_id, pl, x0, y0, pw, ph, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
            av1_obmc_top(w, ts, rf, refs, a_ctx, dst, w.zc_tmp16[..], 0, 192, bs, pl, bx4, w4);
            av1_obmc_left(w, ts, rf, refs, dst, w.zc_tmp16[..], 0, 192, bs, pl, by4, h4);
            ktv_av1_mt_dst_write_u16(w.mt_ctx_id, pl, x0, y0, pw, ph, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
            return;
        }
        ktv_av1_mt_dst_read_u8(w.mt_ctx_id, pl, x0, y0, pw, ph, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
        av1_obmc_top(w, ts, rf, refs, a_ctx, w.zc_tmp[..], w.lap16[..], 0, 192, bs, pl, bx4, w4);
        av1_obmc_left(w, ts, rf, refs, w.zc_tmp[..], w.lap16[..], 0, 192, bs, pl, by4, h4);
        ktv_av1_mt_dst_write_u8(w.mt_ctx_id, pl, x0, y0, pw, ph, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
        return;
    }
    let dst16 = if w.bd <= 8 { w.lap16[..] } else if pl == 0 { w.pool_y16[..] } else if pl == 1 { w.pool_u16[..] } else { w.pool_v16[..] };
    av1_obmc_top(w, ts, rf, refs, a_ctx, dst, dst16, dst_off, ds, bs, pl, bx4, w4);
    av1_obmc_left(w, ts, rf, refs, dst, dst16, dst_off, ds, bs, pl, by4, h4);
}

inline fn av1_update_txtp_map(w: Av1TileWork&, tw: i32, th: i32, txtp: i32) {
    let bx0:  i64 = w.bx & 31;
    let tw64: i64 = tw;
    let v = txtp as! u8;
    if bx0 + tw64 <= 32 {
        for r in 0..th {
            let moff: i64 = (((w.by + r) & 31) as! i64) * 32 + bx0;
            fill(w.txtp_map[moff..moff + tw64], v);
        }
        return;
    }
    for r in 0..th {
        let mrow: i64 = (((w.by + r) & 31) as! i64) * 32;
        for c in 0..tw { w.txtp_map[mrow + ((w.bx + c) & 31)] = v; }
    }
}

inline fn av1_read_coef_leaf_txfm(w: Av1TileWork&, eob: i32, tx: i32, txtp: i32, dst: u8[:], ds: i64) {
    if w.mt_zc {
        if w.bd > 8 { av1_inv_txfm_add_dst_u16(w, 0, (w.bx as! i64) * 4, (w.by as! i64) * 4, eob, tx, txtp); }
        else { av1_inv_txfm_add_dst_u8(w, 0, (w.bx as! i64) * 4, (w.by as! i64) * 4, eob, tx, txtp); }
        return;
    }
    let doff = w.cur_slot * w.slot_cap_y + ((w.by as! i64) * 4) * ds + ((w.bx as! i64) * 4);
    if w.bd > 8 {
        av1_inv_txfm_add_u16(w.pool_y16[..], doff, ds, w.cf[..], eob, tx, txtp, w.last_col_lut, w.tmp_tx[..], w.bd);
    } else {
        av1_inv_txfm_add(dst, doff, ds, w.cf[..], eob, tx, txtp, w.last_col_lut, w.tmp_tx[..]);
    }
}

fn av1_read_coef_leaf(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    hdr:   const Av1FrameHeader&,
    src:   const u8[:],
    b:     const Av1Block&,
    a_ctx: Av1BlockCtx&,
    tx:    i32,
    x4:    i32,
    y4:    i32,
    bx4:   i32,
    by4:   i32,
    dst:   u8[:],
    ds:    i64,
) {
    let tw = AV1_TXFM_DIMS[tx * 8] as! i32;
    let th = AV1_TXFM_DIMS[tx * 8 + 1] as! i32;
    let sx = w.bx;
    let sy = w.by;
    w.bx = sx + x4;
    w.by = sy + y4;
    var txtp:   i32 = if w.has_chroma { w.txtp_map[(w.by & 31) * 32 + (w.bx & 31)] } else { 0 };
    var cf_ctx: u8  = 0x40;
    let eob = av1_decode_coefs(w, ts, hdr, src, a_ctx.lcoef[..], bx4 + x4, w.l_ctx.lcoef[..], by4 + y4, tx, b, false, 0, txtp, cf_ctx);
    if w.has_chroma { av1_update_txtp_map(w, tw, th, txtp); }
    av1_fill_u8(a_ctx.lcoef[..], bx4 + x4, av1_imin(tw, w.bw - w.bx), cf_ctx);
    av1_fill_u8(w.l_ctx.lcoef[..], by4 + y4, av1_imin(th, w.bh - w.by), cf_ctx);
    if eob >= 0 { av1_read_coef_leaf_txfm(w, eob, tx, txtp, dst, ds); }
    w.bx = sx;
    w.by = sy;
}

recursive fn av1_read_coef_tree(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    hdr:   const Av1FrameHeader&,
    src:   const u8[:],
    b:     const Av1Block&,
    a_ctx: Av1BlockCtx&,
    tx:    i32,
    depth: i32,
    y_off: i32,
    x_off: i32,
    w4:    i32,
    h4:    i32,
    bx4:   i32,
    by4:   i32,
    dst:   u8[:],
    ds:    i64,
) {
    let base = tx * 8;
    let tw = AV1_TXFM_DIMS[base] as! i32;
    let th = AV1_TXFM_DIMS[base + 1] as! i32;
    let x4 = x_off * tw;
    let y4 = y_off * th;
    if x4 >= w4 || y4 >= h4 { return; }
    let mval = if depth == 0 { b.tx_split0 } else { b.tx_split1 };
    let split = depth <= 1 && tx != AV1_TX_4X4 && (((mval as! i32) >> (y_off * 4 + x_off)) & 1) != 0;
    if split {
        let sub = AV1_TXFM_DIMS[base + 6] as! i32;
        av1_read_coef_tree(w, ts, hdr, src, b, a_ctx, sub, depth + 1, y_off * 2, x_off * 2, w4, h4, bx4, by4, dst, ds);
        if tw >= th { av1_read_coef_tree(w, ts, hdr, src, b, a_ctx, sub, depth + 1, y_off * 2, x_off * 2 + 1, w4, h4, bx4, by4, dst, ds); }
        if th >= tw {
            av1_read_coef_tree(w, ts, hdr, src, b, a_ctx, sub, depth + 1, y_off * 2 + 1, x_off * 2, w4, h4, bx4, by4, dst, ds);
            if tw >= th { av1_read_coef_tree(w, ts, hdr, src, b, a_ctx, sub, depth + 1, y_off * 2 + 1, x_off * 2 + 1, w4, h4, bx4, by4, dst, ds); }
        }
        return;
    }
    av1_read_coef_leaf(w, ts, hdr, src, b, a_ctx, tx, x4, y4, bx4, by4, dst, ds);
}

const AV1_II_TO_YMODE: i32[4] = [AV1_DC_PRED, AV1_VERT_PRED, AV1_HOR_PRED, AV1_SMOOTH_PRED];

fn av1_recon_inter_ii_blend_u16(
    w:       Av1TileWork&,
    wm:      const Av1WedgeMaster&,
    b:       const Av1Block&,
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    pw:      i32,
    ph:      i32,
    mh:      i32,
) {
    if b.ii_type == AV1_II_WEDGE {
        if pl <= 1 { av1_wedge_fill_mask(wm, bs, b.wedge_idx, 0, pl != 0, w.ss_hor != 0, w.ss_ver != 0, w.wmask[..]); }
        av1_blend_u16(dst16, dst_off, ds, w.ii_tmp16[..], pw, mh, w.wmask[..], 0, w.bd);
        return;
    }
    av1_ii_fill_mask(b.ii_mode, pw, ph, w.ii_mask[..]);
    av1_blend_u16(dst16, dst_off, ds, w.ii_tmp16[..], pw, mh, w.ii_mask[..], 0, w.bd);
}

fn av1_recon_inter_ii_blend_u8(
    w:       Av1TileWork&,
    wm:      const Av1WedgeMaster&,
    b:       const Av1Block&,
    dst:     u8[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    pw:      i32,
    ph:      i32,
    mh:      i32,
) {
    if b.ii_type == AV1_II_WEDGE {
        if pl <= 1 { av1_wedge_fill_mask(wm, bs, b.wedge_idx, 0, pl != 0, w.ss_hor != 0, w.ss_ver != 0, w.wmask[..]); }
        av1_blend(dst, dst_off, ds, w.ii_tmp[..], pw, mh, w.wmask[..], 0);
        return;
    }
    av1_ii_fill_mask(b.ii_mode, pw, ph, w.ii_mask[..]);
    av1_blend(dst, dst_off, ds, w.ii_tmp[..], pw, mh, w.ii_mask[..], 0);
}

fn av1_recon_inter_ii_zc(
    w:    Av1TileWork&,
    ts:   const Av1TileState&,
    wm:   const Av1WedgeMaster&,
    b:    const Av1Block&,
    bs:   i32,
    pl:   i32,
    sh:   i32,
    sv:   i32,
    xpos: i64,
    ypos: i64,
    pw:   i32,
    ph:   i32,
    mh:   i32,
) {
    let px = xpos * 4;
    let py = ypos * 4;
    let ce = ts.col_end >> sh;
    let re = ts.row_end >> sv;
    let has_l = xpos > (ts.col_start >> sh);
    let has_t = ypos > (ts.row_start >> sv);
    if w.bd > 8 {
        av1_zc_read_intra_edges_u16(w, pl, px, py, pw, ph, ce * 4, re * 4, has_l, has_t, false, false);
        ktv_av1_mt_dst_read_u16(w.mt_ctx_id, pl, px, py, pw, mh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 193, 192);
        let m, ang = av1_prepare_intra_edges_u16(
            w.zc_tmp16[..], 193, 192, false, w.zc_tmp16[..], 0,
            xpos, ypos, ce, re, pw >> 2, ph >> 2, has_l, has_t,
            false, false, false, AV1_II_TO_YMODE[b.ii_mode], 0, w.edge_buf16[..], w.bd,
        );
        av1_intra_pred_u16(w.ii_tmp16[..], 0, pw, w.edge_buf16[..], pw, ph, pw, mh, m, ang, false, false, w.bd);
        av1_recon_inter_ii_blend_u16(w, wm, b, w.zc_tmp16[..], 193, 192, bs, pl, pw, ph, mh);
        ktv_av1_mt_dst_write_u16(w.mt_ctx_id, pl, px, py, pw, mh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 193, 192);
        return;
    }
    av1_zc_read_intra_edges_u8(w, pl, px, py, pw, ph, ce * 4, re * 4, has_l, has_t, false, false);
    ktv_av1_mt_dst_read_u8(w.mt_ctx_id, pl, px, py, pw, mh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 193, 192);
    let m, ang = av1_prepare_intra_edges(
        w.zc_tmp[..], 193, 192, false, w.zc_tmp[..], 0,
        xpos, ypos, ce, re, pw >> 2, ph >> 2, has_l, has_t,
        false, false, false, AV1_II_TO_YMODE[b.ii_mode], 0, w.edge_buf[..],
    );
    av1_intra_pred(w.ii_tmp[..], 0, pw, w.edge_buf[..], pw, ph, pw, mh, m, ang, false, false);
    av1_recon_inter_ii_blend_u8(w, wm, b, w.zc_tmp[..], 193, 192, bs, pl, pw, ph, mh);
    ktv_av1_mt_dst_write_u8(w.mt_ctx_id, pl, px, py, pw, mh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 193, 192);
}

fn av1_recon_inter_ii(
    w:       Av1TileWork&,
    ts:      const Av1TileState&,
    wm:      const Av1WedgeMaster&,
    b:       const Av1Block&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    bw4:     i32,
    bh4:     i32,
    w4:      i32,
    h4:      i32,
) {
    let sh = if pl != 0 { w.ss_hor } else { 0 };
    let sv = if pl != 0 { w.ss_ver } else { 0 };
    let xpos = (w.bx >> sh) as! i64;
    let ypos = (w.by >> sv) as! i64;
    let pw = bw4 * (4 >> (sh as! u32));
    let ph = bh4 * (4 >> (sv as! u32));
    let mh = h4 * (4 >> (sv as! u32));
    if w.mt_zc {
        av1_recon_inter_ii_zc(w, ts, wm, b, bs, pl, sh, sv, xpos, ypos, pw, ph, mh);
        return;
    }
    if w.bd > 8 {
        let m, ang = av1_prepare_intra_edges_u16(
            dst16, dst_off, ds, false, dst16, 0,
            xpos, ypos, ts.col_end >> sh, ts.row_end >> sv,
            pw >> 2, ph >> 2, xpos > (ts.col_start >> sh), ypos > (ts.row_start >> sv),
            false, false, false, AV1_II_TO_YMODE[b.ii_mode], 0, w.edge_buf16[..], w.bd,
        );
        av1_intra_pred_u16(w.ii_tmp16[..], 0, pw, w.edge_buf16[..], pw, ph, pw, mh, m, ang, false, false, w.bd);
        av1_recon_inter_ii_blend_u16(w, wm, b, dst16, dst_off, ds, bs, pl, pw, ph, mh);
        return;
    }
    let m, ang = av1_prepare_intra_edges(
        dst, dst_off, ds, false, dst, 0,
        xpos, ypos, ts.col_end >> sh, ts.row_end >> sv,
        pw >> 2, ph >> 2, xpos > (ts.col_start >> sh), ypos > (ts.row_start >> sv),
        false, false, false, AV1_II_TO_YMODE[b.ii_mode], 0, w.edge_buf[..],
    );
    av1_intra_pred(w.ii_tmp[..], 0, pw, w.edge_buf[..], pw, ph, pw, mh, m, ang, false, false);
    av1_recon_inter_ii_blend_u8(w, wm, b, dst, dst_off, ds, bs, pl, pw, ph, mh);
}

fn av1_sub8x8_pick(
    w:       const Av1TileWork&,
    rf:      const Av1RefMvFrame&,
    a_ctx:   const Av1BlockCtx&,
    b:       const Av1Block&,
    bx0:     i32,
    by0:     i32,
    dx:      i32,
    dy:      i32,
    out_mv:  Av1Mv&,
    out_ri:  i32&,
    out_flt: i32&,
) {
    let sx = bx0 + dx;
    let sy = by0 + dy;
    if sx >= w.bx && sy >= w.by {
        out_ri = b.ref_i[0];
        out_mv = b.mv0;
        out_flt = b.filter2d;
        return;
    }
    let rmv = rf.r[w.rt.r_off[(sy & 31) + 5] + sx];
    if rmv.ref0 <= 0 {
        out_ri = b.ref_i[0];
        out_mv = b.mv0;
        out_flt = b.filter2d;
        return;
    }
    out_ri = (rmv.ref0 as! i32) - 1;
    out_mv = rmv.mv0;
    if sx < w.bx && sy < w.by {
        out_flt = w.tl_4x4_filter;
    } else if sy < w.by {
        let bx_c = (sx & 31) as! i64;
        out_flt = AV1_FILTER_2D[(a_ctx.filter[32 + bx_c] as! i64) * 4 + a_ctx.filter[bx_c]];
    } else {
        let by_c = (sy & 31) as! i64;
        out_flt = AV1_FILTER_2D[(w.l_ctx.filter[32 + by_c] as! i64) * 4 + w.l_ctx.filter[by_c]];
    }
}

fn av1_sub8x8_has_intra(
    w:    const Av1TileWork&,
    rf:   const Av1RefMvFrame&,
    bx0:  i32,
    by0:  i32,
    nx:   i32,
    ny:   i32,
    sbw4: i32,
    sbh4: i32,
) -> bool {
    for dy in 0..ny {
        for dx in 0..nx {
            let sx = bx0 + dx * sbw4;
            let sy = by0 + dy * sbh4;
            if (sx < w.bx || sy < w.by) && rf.r[w.rt.r_off[(sy & 31) + 5] + sx].ref0 <= 0 {
                return true;
            }
        }
    }
    return false;
}

fn av1_sub8x8_mc_one(
    w:     Av1TileWork&,
    refs:  const Av1RefMeta[:],
    dst:   u8[:],
    off:   i64,
    cw4:   i32,
    ch4:   i32,
    rx:    i32,
    ry:    i32,
    pl:    i32,
    mv:    const Av1Mv&,
    ri:    i32,
    flt:   i32,
    dst_x: i64,
    dst_y: i64,
) {
    let rslot = if ri < 0 { w.cur_slot } else { w.ref_slot[ri] as! i64 };
    let ridx = if ri < 0 { 0 } else { ri };
    let is_sc = ri >= 0 && w.ref_scale_x[ri] != 0;
    let dst16 = if w.bd <= 8 { w.lap16[..] } else if pl == 1 { w.pool_u16[..] } else { w.pool_v16[..] };
    av1_mc(w, dst, dst16, w.comp0[..], off, w.uv_stride, cw4, ch4, rx, ry, pl, mv, rslot, ridx, flt, refs[rslot].width, refs[rslot].height, is_sc, false, w.mt_zc, dst_x, dst_y);
}

fn av1_sub8x8_mc_grid(
    w:     Av1TileWork&,
    rf:    const Av1RefMvFrame&,
    refs:  const Av1RefMeta[:],
    a_ctx: const Av1BlockCtx&,
    b:     const Av1Block&,
    dst:   u8[:],
    base:  i64,
    bx0:   i32,
    by0:   i32,
    nx:    i32,
    ny:    i32,
    sbw4:  i32,
    sbh4:  i32,
    pl:    i32,
) {
    let hm = 4 >> (w.ss_hor as! u32);
    let vm = 4 >> (w.ss_ver as! u32);
    let x0_px = ((bx0 >> w.ss_hor) * 4) as! i64;
    let y0_px = ((by0 >> w.ss_ver) * 4) as! i64;
    for dy in 0..ny {
        for dx in 0..nx {
            var mv = Av1Mv {};
            var ri:  i32 = 0;
            var flt: i32 = 0;
            let idx = dx * sbw4;
            let idy = dy * sbh4;
            av1_sub8x8_pick(w, rf, a_ctx, b, bx0, by0, idx, idy, mv, ri, flt);
            let off = base + (idy * vm) * w.uv_stride + (idx * hm);
            av1_sub8x8_mc_one(w, refs, dst, off, sbw4, sbh4, bx0 + idx, by0 + idy, pl, mv, ri, flt, x0_px + idx * hm, y0_px + idy * vm);
        }
    }
}

fn av1_recon_inter_uv_sub8x8(
    w:     Av1TileWork&,
    rf:    const Av1RefMvFrame&,
    refs:  const Av1RefMeta[:],
    a_ctx: const Av1BlockCtx&,
    b:     const Av1Block&,
    dst:   u8[:],
    pl:    i32,
    bw4:   i32,
    bh4:   i32,
) {
    let bx0 = w.bx & ~w.ss_hor;
    let by0 = w.by & ~w.ss_ver;
    let nx:   i32 = if bw4 <= w.ss_hor { 2 } else { 1 };
    let ny:   i32 = if bh4 <= w.ss_ver { 2 } else { 1 };
    let sbw4: i32 = if bw4 <= w.ss_hor { 1 } else { bw4 };
    let sbh4: i32 = if bh4 <= w.ss_ver { 1 } else { bh4 };
    let base = w.cur_slot * w.slot_cap_uv + ((by0 >> w.ss_ver) * 4) * w.uv_stride + ((bx0 >> w.ss_hor) * 4);
    if av1_sub8x8_has_intra(w, rf, bx0, by0, nx, ny, sbw4, sbh4) {
        av1_sub8x8_mc_one(w, refs, dst, base, nx * sbw4, ny * sbh4, bx0, by0, pl, b.mv0, b.ref_i[0], b.filter2d, (bx0 >> w.ss_hor) * 4, (by0 >> w.ss_ver) * 4);
        return;
    }
    av1_sub8x8_mc_grid(w, rf, refs, a_ctx, b, dst, base, bx0, by0, nx, ny, sbw4, sbh4, pl);
}

fn av1_recon_inter_single_warp(
    w:       Av1TileWork&,
    hdr:     const Av1FrameHeader&,
    refs:    const Av1RefMeta[:],
    b:       const Av1Block&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    pl:      i32,
    bw4:     i32,
    bh4:     i32,
    ri:      i32,
    rslot:   i64,
) -> bool {
    let sh = if pl != 0 { w.ss_hor } else { 0 };
    let sv = if pl != 0 { w.ss_ver } else { 0 };
    let hm = 4 >> (sh as! u32);
    let vm = 4 >> (sv as! u32);
    if bw4 * hm < 8 || bh4 * vm < 8 { return false; }
    let gmv_warp = ri >= 0 && b.inter_mode == AV1_GLOBALMV && hdr.gmv[ri].wm_type > AV1_WM_TRANSLATION && w.gmv_warp_allow[ri];
    if b.motion_mode != AV1_MM_WARP && !gmv_warp { return false; }
    let warp = if b.motion_mode == AV1_MM_WARP { w.warpmv } else { hdr.gmv[ri] };
    av1_warp_affine(w, dst, dst16, w.comp0[..], dst_off, ds, 0, bw4 * hm, bw4, bh4, pl, rslot, refs[rslot].width, refs[rslot].height, warp, false);
    return true;
}

fn av1_recon_inter_single(
    w:       Av1TileWork&,
    ts:      const Av1TileState&,
    rf:      const Av1RefMvFrame&,
    wm:      const Av1WedgeMaster&,
    hdr:     const Av1FrameHeader&,
    refs:    const Av1RefMeta[:],
    a_ctx:   const Av1BlockCtx&,
    b:       const Av1Block&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    bx4:     i32,
    by4:     i32,
    bw4:     i32,
    bh4:     i32,
    w4:      i32,
    h4:      i32,
) {
    if pl != 0 && (bw4 <= w.ss_hor || bh4 <= w.ss_ver) {
        av1_recon_inter_uv_sub8x8(w, rf, refs, a_ctx, b, dst, pl, bw4, bh4);
        return;
    }
    let ri = b.ref_i[0];
    let rslot = if ri < 0 { w.cur_slot } else { w.ref_slot[ri] as! i64 };
    if av1_recon_inter_single_warp(w, hdr, refs, b, dst, dst16, dst_off, ds, pl, bw4, bh4, ri, rslot) { return; }
    let is_scaled = ri >= 0 && w.ref_scale_x[ri] != 0;
    let sh = if pl != 0 { w.ss_hor } else { 0 };
    let sv = if pl != 0 { w.ss_ver } else { 0 };
    av1_mc(w, dst, dst16, w.comp0[..], dst_off, ds, bw4, bh4, w.bx, w.by, pl, b.mv0, rslot, if ri < 0 { 0 } else { ri }, b.filter2d, refs[rslot].width, refs[rslot].height, is_scaled, false, w.mt_zc, (w.bx >> sh) * 4, (w.by >> sv) * 4);
    if b.motion_mode == AV1_MM_OBMC {
        av1_obmc(w, ts, rf, refs, a_ctx, dst, dst_off, ds, bs, pl, bx4, by4, w4, h4);
    } else if b.ii_type != AV1_II_NONE {
        av1_recon_inter_ii(w, ts, wm, b, dst, dst16, dst_off, ds, bs, pl, bw4, bh4, w4, h4);
    }
}

fn av1_recon_comp_half(
    w:     Av1TileWork&,
    hdr:   const Av1FrameHeader&,
    refs:  const Av1RefMeta[:],
    dst:   u8[:],
    tmp16: i16[:],
    pl:    i32,
    bw4:   i32,
    bh4:   i32,
    ri:    i32,
    mv:    Av1Mv,
    flt2d: i32,
    gmv:   bool,
) {
    let rslot = w.ref_slot[ri] as! i64;
    let sh = if pl != 0 { w.ss_hor } else { 0 };
    let sv = if pl != 0 { w.ss_ver } else { 0 };
    let hm = 4 >> (sh as! u32);
    let vm = 4 >> (sv as! u32);
    guard rslot >= 0 && rslot < refs.len else { return; }
    if gmv && bw4 * hm >= 8 && bh4 * vm >= 8 && hdr.gmv[ri].wm_type > AV1_WM_TRANSLATION && w.gmv_warp_allow[ri] {
        av1_warp_affine(w, dst, w.lap16[..], tmp16, 0, 0, 0, bw4 * hm, bw4, bh4, pl, rslot, refs[rslot].width, refs[rslot].height, hdr.gmv[ri], true);
        return;
    }
    av1_mc(w, dst, w.lap16[..], tmp16, 0, 0, bw4, bh4, w.bx, w.by, pl, mv, rslot, ri, flt2d, refs[rslot].width, refs[rslot].height, w.ref_scale_x[ri] != 0, true, false, 0, 0);
}

fn av1_comp_blend_mask(
    w:       const Av1TileWork&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    t1:      const i16[:],
    t2:      const i16[:],
    bw:      i64,
    bh:      i64,
    mask:    const u8[:],
    pl:      i32,
    dx:      i64,
    dy:      i64,
) {
    if w.mt_zc {
        if w.bd > 8 { ktv_av1_mt_comp_mask_dst_u16(w.mt_ctx_id, pl, dx, dy, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, t1, t2, bw, bh, mask, 0, w.bd); }
        else { ktv_av1_mt_comp_mask_dst_u8(w.mt_ctx_id, pl, dx, dy, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, t1, t2, bw, bh, mask, 0); }
        return;
    }
    if w.bd > 8 { av1_comp_mask_u16(dst16, dst_off, ds, t1, t2, bw, bh, mask, 0, w.bd); }
    else { av1_comp_mask(dst, dst_off, ds, t1, t2, bw, bh, mask, 0); }
}

fn av1_comp_blend_seg(
    w:       Av1TileWork&,
    b:       const Av1Block&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    pl:      i32,
    bw:      i64,
    bh:      i64,
    t1:      const i16[:],
    t2:      const i16[:],
    dx:      i64,
    dy:      i64,
) {
    if pl != 0 {
        av1_comp_blend_mask(w, dst, dst16, dst_off, ds, t1, t2, bw, bh, w.seg_mask[..], pl, dx, dy);
        return;
    }
    let sh = w.has_chroma && w.ss_hor != 0;
    let sv = w.has_chroma && w.ss_ver != 0;
    if w.mt_zc {
        if w.bd > 8 {
            av1_comp_w_mask_u16(w.zc_tmp16[..], 0, 192, t1, t2, bw, bh, w.seg_mask[..], b.mask_sign, sh, sv, w.bd);
            ktv_av1_mt_dst_write_u16(w.mt_ctx_id, 0, dx, dy, bw, bh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp16[..], 0, 192);
            return;
        }
        av1_comp_w_mask(w.zc_tmp[..], 0, 192, t1, t2, bw, bh, w.seg_mask[..], b.mask_sign, sh, sv);
        ktv_av1_mt_dst_write_u8(w.mt_ctx_id, 0, dx, dy, bw, bh, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.zc_tmp[..], 0, 192);
        return;
    }
    if w.bd > 8 {
        av1_comp_w_mask_u16(dst16, dst_off, ds, t1, t2, bw, bh, w.seg_mask[..], b.mask_sign, sh, sv, w.bd);
        return;
    }
    av1_comp_w_mask(dst, dst_off, ds, t1, t2, bw, bh, w.seg_mask[..], b.mask_sign, sh, sv);
}

fn av1_comp_blend_w_avg(
    w:       const Av1TileWork&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bw:      i64,
    bh:      i64,
    pl:      i32,
    dx:      i64,
    dy:      i64,
    wt:      i32,
) {
    if w.mt_zc {
        if w.bd > 8 { ktv_av1_mt_comp_w_avg_dst_u16(w.mt_ctx_id, pl, dx, dy, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.comp0[..], w.comp1[..], bw, bh, wt, w.bd); }
        else { ktv_av1_mt_comp_w_avg_dst_u8(w.mt_ctx_id, pl, dx, dy, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.comp0[..], w.comp1[..], bw, bh, wt); }
        return;
    }
    if w.bd > 8 { av1_comp_w_avg_u16(dst16, dst_off, ds, w.comp0[..], w.comp1[..], bw, bh, wt, w.bd); }
    else { av1_comp_w_avg(dst, dst_off, ds, w.comp0[..], w.comp1[..], bw, bh, wt); }
}

fn av1_comp_blend_avg(
    w:       const Av1TileWork&,
    b:       const Av1Block&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bw:      i64,
    bh:      i64,
    pl:      i32,
    dx:      i64,
    dy:      i64,
) {
    if b.comp_type == AV1_COMP_INTER_AVG {
        if w.mt_zc {
            if w.bd > 8 { ktv_av1_mt_comp_avg_dst_u16(w.mt_ctx_id, pl, dx, dy, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.comp0[..], w.comp1[..], bw, bh, w.bd); }
            else { ktv_av1_mt_comp_avg_dst_u8(w.mt_ctx_id, pl, dx, dy, w.zc_x0, w.zc_y0, w.zc_x1, w.zc_y1, w.comp0[..], w.comp1[..], bw, bh); }
            return;
        }
        if w.bd > 8 { av1_comp_avg_u16(dst16, dst_off, ds, w.comp0[..], w.comp1[..], bw, bh, w.bd); }
        else { av1_comp_avg(dst, dst_off, ds, w.comp0[..], w.comp1[..], bw, bh); }
        return;
    }
    av1_comp_blend_w_avg(w, dst, dst16, dst_off, ds, bw, bh, pl, dx, dy, w.jnt_weights[b.ref_i[0] * 8 + b.ref_i[1]]);
}

fn av1_recon_inter_comp_blend(
    w:       Av1TileWork&,
    wm:      const Av1WedgeMaster&,
    b:       const Av1Block&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    bw:      i64,
    bh:      i64,
    dx:      i64,
    dy:      i64,
) {
    if b.comp_type == AV1_COMP_INTER_AVG || b.comp_type == AV1_COMP_INTER_WEIGHTED_AVG {
        av1_comp_blend_avg(w, b, dst, dst16, dst_off, ds, bw, bh, pl, dx, dy);
        return;
    }
    let t1 = if b.mask_sign != 0 { w.comp1[..] } else { w.comp0[..] };
    let t2 = if b.mask_sign != 0 { w.comp0[..] } else { w.comp1[..] };
    if b.comp_type == AV1_COMP_INTER_SEG {
        av1_comp_blend_seg(w, b, dst, dst16, dst_off, ds, pl, bw, bh, t1, t2, dx, dy);
        return;
    }
    if pl <= 1 { av1_wedge_fill_mask(wm, bs, b.wedge_idx, b.mask_sign, pl != 0, w.ss_hor != 0, w.ss_ver != 0, w.wmask[..]); }
    av1_comp_blend_mask(w, dst, dst16, dst_off, ds, t1, t2, bw, bh, w.wmask[..], pl, dx, dy);
}

fn av1_recon_inter_comp(
    w:       Av1TileWork&,
    wm:      const Av1WedgeMaster&,
    hdr:     const Av1FrameHeader&,
    refs:    const Av1RefMeta[:],
    b:       const Av1Block&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    bw4:     i32,
    bh4:     i32,
) {
    let is_gmv = b.inter_mode == 6;
    av1_recon_comp_half(w, hdr, refs, dst, w.comp0[..], pl, bw4, bh4, b.ref_i[0], b.mv0, b.filter2d, is_gmv);
    av1_recon_comp_half(w, hdr, refs, dst, w.comp1[..], pl, bw4, bh4, b.ref_i[1], b.mv1, b.filter2d, is_gmv);
    let sh = if pl != 0 { w.ss_hor } else { 0 };
    let sv = if pl != 0 { w.ss_ver } else { 0 };
    let bw = (bw4 * (4 >> (sh as! u32))) as! i64;
    let bh = (bh4 * (4 >> (sv as! u32))) as! i64;
    av1_recon_inter_comp_blend(w, wm, b, dst, dst16, dst_off, ds, bs, pl, bw, bh, (w.bx >> sh) * 4, (w.by >> sv) * 4);
}

fn av1_recon_inter_y_coefs(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    hdr:   const Av1FrameHeader&,
    src:   const u8[:],
    b:     const Av1Block&,
    a_ctx: Av1BlockCtx&,
    bx4:   i32,
    by4:   i32,
    w4:    i32,
    h4:    i32,
) {
    if b.skip {
        av1_fill_u8(a_ctx.lcoef[..], bx4, w4, 0x40);
        av1_fill_u8(w.l_ctx.lcoef[..], by4, h4, 0x40);
        return;
    }
    let tw = AV1_TXFM_DIMS[b.max_ytx * 8] as! i32;
    let th = AV1_TXFM_DIMS[b.max_ytx * 8 + 1] as! i32;
    var yo: i32 = 0;
    var y:  i32 = 0;
    while y < h4 {
        var xo: i32 = 0;
        var x:  i32 = 0;
        while x < w4 {
            av1_read_coef_tree(w, ts, hdr, src, b, a_ctx, b.max_ytx, 0, yo, xo, w4, h4, bx4, by4, w.pool_y[..], w.y_stride);
            x += tw;
            xo += 1;
        }
        y += th;
        yo += 1;
    }
}

fn av1_recon_inter_uv_tx(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    hdr:   const Av1FrameHeader&,
    src:   const u8[:],
    b:     const Av1Block&,
    a_ctx: Av1BlockCtx&,
    buf:   u8[:],
    pl:    i64,
    cbx4:  i32,
    cby4:  i32,
    cw4:   i32,
    ch4:   i32,
    x:     i32,
    y:     i32,
    utw:   i32,
    uth:   i32,
) {
    var txtp:   i32 = w.txtp_map[(w.by & 31) * 32 + (w.bx & 31)];
    var cf_ctx: u8  = 0x40;
    let eob = av1_decode_coefs(w, ts, hdr, src, a_ctx.ccoef[..], pl * 32 + cbx4 + x, w.l_ctx.ccoef[..], pl * 32 + cby4 + y, b.uvtx, b, false, 1 + (pl as! i32), txtp, cf_ctx);
    av1_fill_u8(a_ctx.ccoef[..], pl * 32 + cbx4 + x, av1_imin(utw, cw4 - x), cf_ctx);
    av1_fill_u8(w.l_ctx.ccoef[..], pl * 32 + cby4 + y, av1_imin(uth, ch4 - y), cf_ctx);
    if eob >= 0 {
        if w.mt_zc {
            let p_id: i32 = 1 + (pl as! i32);
            let xpos = ((w.bx >> w.ss_hor) as! i64) * 4;
            let ypos = ((w.by >> w.ss_ver) as! i64) * 4;
            if w.bd > 8 { av1_inv_txfm_add_dst_u16(w, p_id, xpos, ypos, eob, b.uvtx, txtp); }
            else { av1_inv_txfm_add_dst_u8(w, p_id, xpos, ypos, eob, b.uvtx, txtp); }
            return;
        }
        let xpos = (w.bx >> w.ss_hor) as! i64;
        let ypos = (w.by >> w.ss_ver) as! i64;
        let dst_off = w.cur_slot * w.slot_cap_uv + (ypos * 4) * w.uv_stride + xpos * 4;
        if w.bd > 8 {
            let buf16 = if pl == 0 { w.pool_u16[..] } else { w.pool_v16[..] };
            av1_inv_txfm_add_u16(buf16, dst_off, w.uv_stride, w.cf[..], eob, b.uvtx, txtp, w.last_col_lut, w.tmp_tx[..], w.bd);
        } else {
            av1_inv_txfm_add(buf, dst_off, w.uv_stride, w.cf[..], eob, b.uvtx, txtp, w.last_col_lut, w.tmp_tx[..]);
        }
    }
}

fn av1_recon_inter_uv_coefs(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    hdr:   const Av1FrameHeader&,
    src:   const u8[:],
    b:     const Av1Block&,
    a_ctx: Av1BlockCtx&,
    cbx4:  i32,
    cby4:  i32,
    cw4:   i32,
    ch4:   i32,
) {
    if b.skip {
        for pl in 2 {
            av1_fill_u8(a_ctx.ccoef[..], pl * 32 + cbx4, cw4, 0x40);
            av1_fill_u8(w.l_ctx.ccoef[..], pl * 32 + cby4, ch4, 0x40);
        }
        return;
    }
    let utw = AV1_TXFM_DIMS[b.uvtx * 8] as! i32;
    let uth = AV1_TXFM_DIMS[b.uvtx * 8 + 1] as! i32;
    let save_bx = w.bx;
    let save_by = w.by;
    for pl in 2 {
        let buf = if pl == 0 { w.pool_u[..] } else { w.pool_v[..] };
        var y: i32 = 0;
        while y < ch4 {
            w.by = save_by + (y << w.ss_ver);
            var x: i32 = 0;
            while x < cw4 {
                w.bx = save_bx + (x << w.ss_hor);
                av1_recon_inter_uv_tx(w, ts, hdr, src, b, a_ctx, buf, pl, cbx4, cby4, cw4, ch4, x, y, utw, uth);
                x += utw;
            }
            y += uth;
        }
    }
    w.bx = save_bx;
    w.by = save_by;
}

fn av1_recon_inter_plane(
    w:       Av1TileWork&,
    ts:      Av1TileState&,
    rf:      const Av1RefMvFrame&,
    wm:      const Av1WedgeMaster&,
    hdr:     const Av1FrameHeader&,
    refs:    const Av1RefMeta[:],
    a_ctx:   Av1BlockCtx&,
    b:       const Av1Block&,
    dst:     u8[:],
    dst16:   u16[:],
    dst_off: i64,
    ds:      i64,
    bs:      i32,
    pl:      i32,
    bx4:     i32,
    by4:     i32,
    bw4:     i32,
    bh4:     i32,
    w4:      i32,
    h4:      i32,
) {
    if b.comp_type == AV1_COMP_INTER_NONE {
        av1_recon_inter_single(w, ts, rf, wm, hdr, refs, a_ctx, b, dst, dst16, dst_off, ds, bs, pl, bx4, by4, bw4, bh4, w4, h4);
        return;
    }
    av1_recon_inter_comp(w, wm, hdr, refs, b, dst, dst16, dst_off, ds, bs, pl, bw4, bh4);
}

fn av1_recon_inter_chroma(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    rf:    const Av1RefMvFrame&,
    wm:    const Av1WedgeMaster&,
    hdr:   const Av1FrameHeader&,
    refs:  const Av1RefMeta[:],
    src:   const u8[:],
    b:     const Av1Block&,
    a_ctx: Av1BlockCtx&,
    bs:    i32,
    bx4:   i32,
    by4:   i32,
    bw4:   i32,
    bh4:   i32,
    w4:    i32,
    h4:    i32,
) {
    let uv_off = w.cur_slot * w.slot_cap_uv + ((w.by >> w.ss_ver) * 4) * w.uv_stride + ((w.bx >> w.ss_hor) * 4);
    for pl in 1..3 {
        let uvb = if pl == 1 { w.pool_u[..] } else { w.pool_v[..] };
        let uv16 = if w.bd <= 8 { w.lap16[..] } else if pl == 1 { w.pool_u16[..] } else { w.pool_v16[..] };
        av1_recon_inter_plane(w, ts, rf, wm, hdr, refs, a_ctx, b, uvb, uv16, uv_off, w.uv_stride, bs, pl as! i32, bx4, by4, bw4, bh4, w4, h4);
    }
    av1_recon_inter_uv_coefs(w, ts, hdr, src, b, a_ctx, bx4 >> w.ss_hor, by4 >> w.ss_ver, (w4 + w.ss_hor) >> w.ss_hor, (h4 + w.ss_ver) >> w.ss_ver);
}

fn av1_recon_b_inter(
    w:     Av1TileWork&,
    ts:    Av1TileState&,
    rf:    const Av1RefMvFrame&,
    wm:    const Av1WedgeMaster&,
    hdr:   const Av1FrameHeader&,
    refs:  const Av1RefMeta[:],
    src:   const u8[:],
    b:     const Av1Block&,
    a_ctx: Av1BlockCtx&,
    bs:    i32,
) {
    let bx4 = w.bx & 31;
    let by4 = w.by & 31;
    let bw4 = AV1_BLOCK_DIMS[bs * 4] as! i32;
    let bh4 = AV1_BLOCK_DIMS[bs * 4 + 1] as! i32;
    let w4 = av1_imin(bw4, w.bw - w.bx);
    let h4 = av1_imin(bh4, w.bh - w.by);
    let y_off = w.cur_slot * w.slot_cap_y + ((w.by as! i64) * 4) * w.y_stride + ((w.bx as! i64) * 4);
    let y16 = if w.bd > 8 { w.pool_y16[..] } else { w.lap16[..] };
    av1_recon_inter_plane(w, ts, rf, wm, hdr, refs, a_ctx, b, w.pool_y[..], y16, y_off, w.y_stride, bs, 0, bx4, by4, bw4, bh4, w4, h4);
    av1_recon_inter_y_coefs(w, ts, hdr, src, b, a_ctx, bx4, by4, w4, h4);
    if !w.has_chroma || (bw4 <= w.ss_hor && (w.bx & 1) == 0) || (bh4 <= w.ss_ver && (w.by & 1) == 0) {
        w.tl_4x4_filter = b.filter2d;
        return;
    }
    av1_recon_inter_chroma(w, ts, rf, wm, hdr, refs, src, b, a_ctx, bs, bx4, by4, bw4, bh4, w4, h4);
    w.tl_4x4_filter = b.filter2d;
}
