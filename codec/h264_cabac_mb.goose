// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 CABAC Macroblock Layer & Slice Data Decoder (I and P slices).
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

checkfree fn h264_cabac_copy_raw_plane(
    dst:   u8[:],
    d_str: i64,
    rbsp:  const u8[:],
    pos:   i64&,
    ox:    i64,
    oy:    i64,
    w:     i64,
    h:     i64,
) {
    guard w > 0 && h > 0 else { return; }
    var p = pos;
    for r in h {
        let ro = (oy + r) * d_str + ox;
        let rend = ro + w;
        let pend = p + w;
        guard ro >= 0 && ro <= rend && rend <= dst.len && p >= 0 && p <= pend && pend <= rbsp.len else { return; }
        let ds = dst[ro..rend];
        let ss = rbsp[p..pend];
        guard ds.len >= w && ss.len >= w else { return; }
        ds.move_from(ss);
        p = pend;
    }
    pos = p;
}

fn h264_cabac_clear_skip_flags(ctx: H264FrameView&, mb_idx: i64) -> bool {
    guard mb_idx >= 0 && mb_idx < ctx.mb_skip.len && mb_idx < ctx.mb_is_i4x4.len && mb_idx < ctx.mb_is_i16.len
        && mb_idx < ctx.mb_is_ipcm.len && mb_idx < ctx.mb_t8x8.len else {
        return false;
    }
    ctx.mb_skip[mb_idx] = true;
    ctx.mb_is_i4x4[mb_idx] = false;
    ctx.mb_is_i16[mb_idx] = false;
    ctx.mb_is_ipcm[mb_idx] = false;
    ctx.mb_t8x8[mb_idx] = false;
    return true;
}

fn h264_cabac_clear_skip_cbfs(ctx: H264FrameView&, mb_idx: i64) -> bool {
    guard mb_idx >= 0 && mb_idx < ctx.cbp_luma.len && mb_idx < ctx.cbp_chroma.len && mb_idx < ctx.cbf_luma_dc.len
        && mb_idx < ctx.cbf_y.len && mb_idx < ctx.cbf_cb_dc.len && mb_idx < ctx.cbf_cr_dc.len
        && mb_idx < ctx.cbf_cb_ac.len && mb_idx < ctx.cbf_cr_ac.len else {
        return false;
    }
    ctx.cbp_luma[mb_idx] = 0;
    ctx.cbp_chroma[mb_idx] = 0;
    ctx.cbf_luma_dc[mb_idx] = 0;
    ctx.cbf_y[mb_idx] = 0;
    ctx.cbf_cb_dc[mb_idx] = 0;
    ctx.cbf_cr_dc[mb_idx] = 0;
    ctx.cbf_cb_ac[mb_idx] = 0;
    ctx.cbf_cr_ac[mb_idx] = 0;
    return true;
}

checkfree fn h264_cabac_set_ipcm_flags(ctx: H264FrameView&, mb_idx: i64, slice_id: i32) -> bool {
    if !h264_cabac_clear_skip_flags(ctx, mb_idx) || !h264_cabac_clear_skip_cbfs(ctx, mb_idx) { return false; }
    guard mb_idx >= 0 && mb_idx < ctx.mb_slice_id.len && mb_idx < ctx.chroma_mode.len
        && mb_idx < ctx.mb_skip.len && mb_idx < ctx.mb_is_ipcm.len else {
        return false;
    }
    ctx.mb_slice_id[mb_idx] = slice_id;
    ctx.mb_skip[mb_idx] = false;
    ctx.mb_is_ipcm[mb_idx] = true;
    ctx.chroma_mode[mb_idx] = 0;
    ctx.prev_qp_delta_nz = false;
    return true;
}

fn h264_cabac_decode_ipcm_mb(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    rbsp:     const u8[:],
    mb_x:     i64,
    mb_y:     i64,
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    slice_id: i32,
    qp_y:     i32&,
) -> bool {
    c.bits_left = 0;
    guard c.byte_pos + 384 <= rbsp.len else { return false; }

    var pos = c.byte_pos;
    h264_cabac_copy_raw_plane(ctx.y[..], ctx.y_stride, rbsp, pos, mb_x * 16, mb_y * 16, 16, 16);
    h264_cabac_copy_raw_plane(ctx.u[..], ctx.c_stride, rbsp, pos, mb_x * 8, mb_y * 8, 8, 8);
    h264_cabac_copy_raw_plane(ctx.v[..], ctx.c_stride, rbsp, pos, mb_x * 8, mb_y * 8, 8, 8);

    let mb_idx = mb_y * ctx.mb_w + mb_x;
    if !h264_cabac_set_ipcm_flags(ctx, mb_idx, slice_id) { return false; }
    qp_y = 0;
    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, mb_x * 4, mb_y * 4, 4, 4, H264Mv {});
    h264_cabac_set_mv_rect_ctx(ctx, mb_x * 4, mb_y * 4, 4, 4, false, false, false, 0, 0);
    h264_cabac_set_mv_rect_ctx(ctx, mb_x * 4, mb_y * 4, 4, 4, true, false, false, 0, 0);
    h264_clear_mb_nz_ipcm(ctx, mb_x, mb_y, 16);
    h264_set_mb_meta(ctx, mb_x, mb_y, slice_id, true, false, 0, 0, pps, sh);
    return h264_cabac_reinit_engine(c, rbsp, pos);
}

inline fn h264_cabac_read_nxn_mode(
    c:    H264Cabac&,
    ctx:  const H264FrameView&,
    rbsp: const u8[:],
    s4:   i64,
    gx:   i64,
    gy:   i64,
    av_a: bool,
    av_b: bool,
) -> i32 {
    var ma: i32 = 2;
    if av_a {
        let idx_a = gy * s4 + gx - 1;
        guard idx_a >= 0 && idx_a < ctx.i4_modes.len else { return -1; }
        ma = ctx.i4_modes[idx_a];
    }
    var mb: i32 = 2;
    if av_b {
        let idx_b = (gy - 1) * s4 + gx;
        guard idx_b >= 0 && idx_b < ctx.i4_modes.len else { return -1; }
        mb = ctx.i4_modes[idx_b];
    }
    let mpm = h264_intra4x4_mpm(av_a, ma, av_b, mb);
    let prev_flag = h264_cabac_dec_i4_flag(c, rbsp);
    var mode = mpm;
    if !prev_flag {
        let rem = h264_cabac_dec_i4_rem(c, rbsp);
        mode = if rem < mpm { rem } else { rem + 1 };
    }
    if c.overread || mode < 0 || mode > 8 { return -1; }
    return mode;
}

fn h264_cabac_parse_i4x4_modes(
    c:       H264Cabac&,
    ctx:     H264FrameView&,
    rbsp:    const u8[:],
    mb_x:    i64,
    mb_y:    i64,
    av_l_mb: bool,
    av_t_mb: bool,
) -> bool {
    let s4 = ctx.mb_w * 4;
    ctx.dirty_i4_modes = true;
    for blk in 16 {
        let bx: i64 = H264_BLK4X4_X[blk] >> 2;
        let by: i64 = H264_BLK4X4_Y[blk] >> 2;
        let gx = mb_x * 4 + bx;
        let gy = mb_y * 4 + by;
        let mode = h264_cabac_read_nxn_mode(c, ctx, rbsp, s4, gx, gy, bx > 0 || av_l_mb, by > 0 || av_t_mb);
        let p = gy * s4 + gx;
        guard mode >= 0 && p >= 0 && p < ctx.i4_modes.len else { return false; }
        ctx.i4_modes[p] = mode as! u8;
    }
    return true;
}

fn h264_cabac_parse_i8x8_modes(
    c:       H264Cabac&,
    ctx:     H264FrameView&,
    rbsp:    const u8[:],
    mb_x:    i64,
    mb_y:    i64,
    av_l_mb: bool,
    av_t_mb: bool,
) -> bool {
    let s4 = ctx.mb_w * 4;
    ctx.dirty_i4_modes = true;
    for blk8 in 4 {
        let bx = (blk8 & 1) * 2;
        let by = (blk8 >> 1) * 2;
        let gx = mb_x * 4 + bx;
        let gy = mb_y * 4 + by;
        let mode = h264_cabac_read_nxn_mode(c, ctx, rbsp, s4, gx, gy, bx > 0 || av_l_mb, by > 0 || av_t_mb);
        if mode < 0 { return false; }
        let mode_u = mode as! u8;
        for dy in 2 {
            let row = (gy + dy) * s4 + gx;
            let end = row + 2;
            guard row >= 0 && row <= end && end <= ctx.i4_modes.len else { return false; }
            let rs = ctx.i4_modes[row..end];
            guard rs.len >= 2 else { return false; }
            fill(rs, mode_u);
        }
    }
    return true;
}

inline fn h264_cabac_recon_i4x4_blk_step(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    ctx:       H264FrameView&,
    rbsp:      const u8[:],
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    na:        i64,
    nb:        i64,
    mb_x:      i64,
    mb_y:      i64,
    blk:       i64,
    cbp_luma:  i32,
    av_l_mb:   bool,
    av_t_mb:   bool,
    av_tl_mb:  bool,
    av_tr_mb:  bool,
    simd_on:   bool,
    cur_cbf:   u16&,
    cbf_mask:  u16&,
) -> bool {
    if !h264_pred_i4x4_blk(ctx, mb_x, mb_y, blk, av_l_mb, av_t_mb, av_tl_mb, av_tr_mb) { return false; }
    if (cbp_luma & (1 << ((blk >> 2) as! i32))) != 0 {
        return h264_cabac_res_luma_block_local(
            ctx_arr, range, offset, byte_pos, bits_left, overread,
            ctx, rbsp, dq_pack, shift_sub, round_add, na, nb, mb_x, mb_y, blk, false, true, 0, simd_on, cur_cbf, cbf_mask,
        );
    }
    let bx: i64 = H264_BLK4X4_X[blk] >> 2;
    let by: i64 = H264_BLK4X4_Y[blk] >> 2;
    return h264_cabac_set_nz_luma(ctx, mb_x, mb_y, bx, by, 0);
}

fn h264_cabac_recon_i4x4_mb_luma(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    qp_y:     i32,
    cbp_luma: i32,
    av_l_mb:  bool,
    av_t_mb:  bool,
    av_tl_mb: bool,
    av_tr_mb: bool,
    cbf_mask: u16&,
) -> bool {
    guard qp_y >= 0 && qp_y <= 51 else { return false; }
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.cbf_y.len else { return false; }
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let dq_key: i32 = (qp_y << 2) | 2 | (if pps.has_scaling_matrix { 1 } else { 0 });
    if ctx.dq4_y_key != dq_key {
        let ws_arr = h264_cabac_ws_4x4(pps.weight_scale_4x4[0..16]);
        let rem_base: i64 = (qp_y % 6) * 3;
        let qp_per:   i32 = qp_y / 6;
        h264_cabac_build_dq4_pack(rem_base, qp_per, ws_arr, ctx.dq4_y_pack[..], ctx.dq4_y_shift, ctx.dq4_y_round);
        ctx.dq4_y_key = dq_key;
    }
    let simd_on = ctx.simd_on;

    var cur_cbf: u16 = 0;
    cbf_mask = 0;
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var ok = true;
    for blk in 16 {
        if !h264_cabac_recon_i4x4_blk_step(
            c.ctx[..], range, offset, byte_pos, bits_left, overread,
            ctx, rbsp, ctx.dq4_y_pack[..], ctx.dq4_y_shift, ctx.dq4_y_round, na, nb, mb_x, mb_y, blk,
            cbp_luma, av_l_mb, av_t_mb, av_tl_mb, av_tr_mb, simd_on, cur_cbf, cbf_mask,
        ) {
            ok = false;
            break;
        }
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    if !ok { return false; }
    guard mb_idx >= 0 && mb_idx < ctx.cbf_y.len else { return false; }
    ctx.cbf_y[mb_idx] = cur_cbf;
    return true;
}

fn h264_cabac_recon_i8x8_mb_luma(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    mb_x:     i64,
    mb_y:     i64,
    qp_y:     i32,
    cbp_luma: i32,
    av_l_mb:  bool,
    av_t_mb:  bool,
    av_tl_mb: bool,
    av_tr_mb: bool,
    cbf_mask: u16&,
) -> bool {
    guard qp_y >= 0 && qp_y <= 51 else { return false; }
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.cbf_y.len else { return false; }
    ctx.cbf_y[mb_idx] = 0;
    cbf_mask = 0;
    let dq_key: i32 = (qp_y << 2) | 2 | (if pps.has_scaling_matrix { 1 } else { 0 });
    if ctx.dq8_y_key != dq_key {
        let ws_arr = h264_cabac_ws_8x8(pps.weight_scale_8x8[0..64]);
        let rem_base: i64 = (qp_y % 6) * 6;
        let qp_per:   i32 = qp_y / 6;
        h264_cabac_build_dq8_pack(rem_base, qp_per, ws_arr, ctx.dq8_y_pack[..], ctx.dq8_y_shift, ctx.dq8_y_round);
        ctx.dq8_y_key = dq_key;
    }
    let simd_on = ctx.simd_on;
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var ok = true;
    for blk8 in 4 {
        if !h264_pred_i8x8_blk(ctx, mb_x, mb_y, blk8, av_l_mb, av_t_mb, av_tl_mb, av_tr_mb) {
            ok = false;
            break;
        }
        if (cbp_luma & (1 << (blk8 as! i32))) != 0 {
            if !h264_cabac_res_luma_8x8_block_local(
                c.ctx[..], c.sig_pos64[..], range, offset, byte_pos, bits_left, overread,
                ctx, rbsp, ctx.dq8_y_pack[..], ctx.dq8_y_shift, ctx.dq8_y_round, mb_x, mb_y, blk8, simd_on, cbf_mask,
            ) {
                ok = false;
                break;
            }
        } else {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, blk8);
        }
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return ok;
}

fn h264_cabac_parse_nxn_hdr(
    c:       H264Cabac&,
    ctx:     H264FrameView&,
    rbsp:    const u8[:],
    pps:     const H264Pps&,
    mb_x:    i64,
    mb_y:    i64,
    na:      i64,
    nb:      i64,
    av_l_mb: bool,
    av_t_mb: bool,
    is_t8x8: bool&,
) -> bool {
    is_t8x8 = false;
    if pps.transform_8x8_mode {
        is_t8x8 = h264_cabac_dec_t8x8(c, rbsp, h264_cabac_cond_t8x8(ctx, na), h264_cabac_cond_t8x8(ctx, nb));
        if c.overread { return false; }
    }
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.mb_t8x8.len else { return false; }
    ctx.mb_t8x8[mb_idx] = is_t8x8;
    if is_t8x8 { return h264_cabac_parse_i8x8_modes(c, ctx, rbsp, mb_x, mb_y, av_l_mb, av_t_mb); }
    return h264_cabac_parse_i4x4_modes(c, ctx, rbsp, mb_x, mb_y, av_l_mb, av_t_mb);
}

fn h264_cabac_write_intra_hdr(
    ctx:         H264FrameView&,
    mb_idx:      i64,
    slice_id:    i32,
    intra_type:  i32,
    chroma_mode: i32,
    cbp_luma:    i32,
    cbp_chroma:  i32,
) -> bool {
    guard mb_idx >= 0 && mb_idx < ctx.mb_slice_id.len && mb_idx < ctx.mb_skip.len && mb_idx < ctx.mb_is_i4x4.len
        && mb_idx < ctx.mb_is_i16.len && mb_idx < ctx.mb_is_ipcm.len && mb_idx < ctx.chroma_mode.len
        && mb_idx < ctx.cbp_luma.len && mb_idx < ctx.cbp_chroma.len else {
        return false;
    }
    ctx.mb_slice_id[mb_idx] = slice_id;
    ctx.mb_skip[mb_idx] = false;
    ctx.mb_is_i4x4[mb_idx] = intra_type == 0;
    ctx.mb_is_i16[mb_idx] = intra_type != 0;
    ctx.mb_is_ipcm[mb_idx] = false;
    ctx.chroma_mode[mb_idx] = chroma_mode as! u8;
    ctx.cbp_luma[mb_idx] = cbp_luma as! u8;
    ctx.cbp_chroma[mb_idx] = cbp_chroma as! u8;
    return true;
}

fn h264_cabac_intra_cbp_and_pred(
    c:          H264Cabac&,
    ctx:        H264FrameView&,
    rbsp:       const u8[:],
    mb_x:       i64,
    mb_y:       i64,
    intra_type: i32,
    slice_id:   i32,
    av_l_mb:    bool,
    av_t_mb:    bool,
    av_tl_mb:   bool,
    cbp_luma:   i32&,
    cbp_chroma: i32&,
) -> bool {
    if intra_type == 0 {
        let cbp = h264_cabac_dec_cbp(c, ctx, rbsp, mb_x, mb_y, slice_id);
        cbp_luma = cbp & 15;
        cbp_chroma = cbp >> 4;
        return !c.overread;
    }
    let t = intra_type - 1;
    cbp_chroma = (t >> 2) % 3;
    cbp_luma = if t >= 12 { 15 } else { 0 };
    let y_off = (mb_y * 16) * ctx.y_stride + mb_x * 16;
    if !h264_pred_intra16x16(ctx.y[..], y_off, ctx.y_stride, t & 3, av_t_mb, av_l_mb, av_tl_mb) { return false; }
    return !c.overread;
}

fn h264_cabac_setup_intra_hdr(
    c:           H264Cabac&,
    ctx:         H264FrameView&,
    rbsp:        const u8[:],
    pps:         const H264Pps&,
    mb_x:        i64,
    mb_y:        i64,
    intra_type:  i32,
    slice_id:    i32,
    av_l_mb:     bool,
    av_t_mb:     bool,
    av_tl_mb:    bool,
    is_t8x8:     bool&,
    chroma_mode: i32&,
    cbp_luma:    i32&,
    cbp_chroma:  i32&,
) -> bool {
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.mb_t8x8.len else { return false; }
    is_t8x8 = false;
    if intra_type == 0 {
        if !h264_cabac_parse_nxn_hdr(c, ctx, rbsp, pps, mb_x, mb_y, na, nb, av_l_mb, av_t_mb, is_t8x8) {
            return false;
        }
    } else {
        ctx.mb_t8x8[mb_idx] = false;
    }
    chroma_mode = h264_cabac_dec_chroma_mode(c, rbsp, h264_cabac_cond_chroma(ctx, na), h264_cabac_cond_chroma(ctx, nb));
    if c.overread || chroma_mode < 0 || chroma_mode > 3 { return false; }
    if !h264_cabac_intra_cbp_and_pred(
        c, ctx, rbsp, mb_x, mb_y, intra_type, slice_id, av_l_mb, av_t_mb, av_tl_mb, cbp_luma, cbp_chroma,
    ) {
        return false;
    }
    return h264_cabac_write_intra_hdr(ctx, mb_idx, slice_id, intra_type, chroma_mode, cbp_luma, cbp_chroma);
}

fn h264_cabac_read_qp(
    c:          H264Cabac&,
    ctx:        H264FrameView&,
    rbsp:       const u8[:],
    is_i16:     bool,
    cbp_luma:   i32,
    cbp_chroma: i32,
    qp_y:       i32&,
) -> bool {
    if !is_i16 && cbp_luma == 0 && cbp_chroma == 0 {
        ctx.prev_qp_delta_nz = false;
        return true;
    }
    let dq = h264_cabac_dec_qp_delta(c, rbsp, ctx.prev_qp_delta_nz);
    if c.overread { return false; }
    ctx.prev_qp_delta_nz = dq != 0;
    qp_y = h264_wrap_qp(qp_y, dq);
    return true;
}

fn h264_decode_cabac_intra_mb(
    c:          H264Cabac&,
    ctx:        H264FrameView&,
    rbsp:       const u8[:],
    pps:        const H264Pps&,
    sh:         const H264SliceHdr&,
    mb_x:       i64,
    mb_y:       i64,
    intra_type: i32,
    slice_id:   i32,
    qp_y:       i32&,
) -> bool {
    if intra_type == 25 { return h264_cabac_decode_ipcm_mb(c, ctx, rbsp, mb_x, mb_y, pps, sh, slice_id, qp_y); }
    guard intra_type >= 0 && intra_type <= 24 else { return false; }

    let constr = pps.constrained_intra_pred;
    let av_l_mb = h264_intra_mb_avail(ctx, mb_x - 1, mb_y, slice_id, constr);
    let av_t_mb = h264_intra_mb_avail(ctx, mb_x, mb_y - 1, slice_id, constr);
    let av_tl_mb = h264_intra_mb_avail(ctx, mb_x - 1, mb_y - 1, slice_id, constr);
    let av_tr_mb = h264_intra_mb_avail(ctx, mb_x + 1, mb_y - 1, slice_id, constr);

    var is_t8x8 = false;
    var chroma_mode: i32 = 0;
    var cbp_luma:    i32 = 0;
    var cbp_chroma:  i32 = 0;
    if !h264_cabac_setup_intra_hdr(
        c, ctx, rbsp, pps, mb_x, mb_y, intra_type, slice_id, av_l_mb, av_t_mb, av_tl_mb,
        is_t8x8, chroma_mode, cbp_luma, cbp_chroma,
    ) { return false; }
    if !h264_cabac_read_qp(c, ctx, rbsp, intra_type != 0, cbp_luma, cbp_chroma, qp_y) { return false; }
    h264_cabac_set_mv_rect_ctx(ctx, mb_x * 4, mb_y * 4, 4, 4, false, false, false, 0, 0);
    h264_cabac_set_mv_rect_ctx(ctx, mb_x * 4, mb_y * 4, 4, 4, true, false, false, 0, 0);

    var cbf_mask: u16 = 0;
    let luma_ok = if intra_type != 0 {
        h264_cabac_res_luma(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, qp_y, cbp_luma, true, true, false, cbf_mask)
    } else if is_t8x8 {
        h264_cabac_recon_i8x8_mb_luma(c, ctx, rbsp, pps, mb_x, mb_y, qp_y, cbp_luma, av_l_mb, av_t_mb, av_tl_mb, av_tr_mb, cbf_mask)
    } else {
        h264_cabac_recon_i4x4_mb_luma(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, qp_y, cbp_luma, av_l_mb, av_t_mb, av_tl_mb, av_tr_mb, cbf_mask)
    };
    if !luma_ok { return false; }

    let c_off = (mb_y * 8) * ctx.c_stride + mb_x * 8;
    if !h264_pred_chroma8x8(ctx.u[..], c_off, ctx.c_stride, chroma_mode, av_t_mb, av_l_mb, av_tl_mb) { return false; }
    if !h264_pred_chroma8x8(ctx.v[..], c_off, ctx.c_stride, chroma_mode, av_t_mb, av_l_mb, av_tl_mb) { return false; }
    let q_cb = h264_chroma_qp(qp_y, pps.chroma_qp_index_offset);
    let q_cr = h264_chroma_qp(qp_y, pps.second_chroma_qp_offset);
    if !h264_cabac_res_chroma(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, q_cb, q_cr, cbp_chroma, true) { return false; }

    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, mb_x * 4, mb_y * 4, 4, 4, H264Mv {});
    h264_set_mb_meta(ctx, mb_x, mb_y, slice_id, true, is_t8x8, qp_y, cbf_mask, pps, sh);
    return true;
}

fn h264_cabac_read_part_ref_list(
    c:           H264Cabac&,
    ctx:         H264FrameView&,
    rbsp:        const u8[:],
    active_refs: i32,
    gx:          i64,
    gy:          i64,
    bw:          i64,
    bh:          i64,
    slice_id:    i32,
    is_l1:       bool,
) -> i8 {
    var ri: i32 = 0;
    if active_refs > 1 {
        let ca = h264_cabac_ref_cond_side(ctx, gx - 1, gy, slice_id, is_l1);
        let cb = h264_cabac_ref_cond_side(ctx, gx, gy - 1, slice_id, is_l1);
        ri = h264_cabac_dec_ref_idx(c, rbsp, ca, cb);
    }
    h264_cabac_set_mv_rect_ctx(ctx, gx, gy, bw, bh, is_l1, true, ri > 0, 0, 0);
    return ri as! i8;
}

fn h264_cabac_read_part_ref_l0(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    rbsp:     const u8[:],
    sh:       const H264SliceHdr&,
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    slice_id: i32,
) -> i8 {
    return h264_cabac_read_part_ref_list(c, ctx, rbsp, sh.num_ref_l0_active, gx, gy, bw, bh, slice_id, false);
}

fn h264_cabac_read_part_mvd(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    rbsp:     const u8[:],
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    ref_gt0:  bool,
    slice_id: i32,
    is_l1:    bool,
    out_x:    i32&,
    out_y:    i32&,
) {
    let s4 = ctx.mb_w * 4;
    let cur_p = gy * s4 + gx;
    let va = if (gx & 3) != 0 && cur_p > 0 {
        let lp = cur_p - 1;
        if is_l1 {
            if lp < ctx.cabac_mv_l1.len { ctx.cabac_mv_l1[lp] } else { 0 }
        } else if lp < ctx.cabac_mv_l0.len {
            ctx.cabac_mv_l0[lp]
        } else {
            0
        }
    } else {
        h264_cabac_mvd_packed_at(ctx, gx - 1, gy, slice_id, is_l1)
    };
    let vb = if (gy & 3) != 0 && cur_p >= s4 {
        let tp = cur_p - s4;
        if is_l1 {
            if tp < ctx.cabac_mv_l1.len { ctx.cabac_mv_l1[tp] } else { 0 }
        } else if tp < ctx.cabac_mv_l0.len {
            ctx.cabac_mv_l0[tp]
        } else {
            0
        }
    } else {
        h264_cabac_mvd_packed_at(ctx, gx, gy - 1, slice_id, is_l1)
    };
    let sx = (((va >> 16) & 0xFFFF) + ((vb >> 16) & 0xFFFF)) as! i32;
    let sy = (((va >> 32) & 0xFFFF) + ((vb >> 32) & 0xFFFF)) as! i32;
    var range = c.range;
    var off_s = h264_cabac_pack_sent(c.offset, c.bits_left, c.overread);
    var byte_pos = c.byte_pos;
    let mvd_x = h264_cabac_dec_mvd_comp_bp(c.ctx[..], range, off_s, byte_pos, rbsp, 0, sx);
    let mvd_y = h264_cabac_dec_mvd_comp_bp(c.ctx[..], range, off_s, byte_pos, rbsp, 1, sy);
    c.range = range;
    c.byte_pos = byte_pos;
    h264_cabac_unpack_sent(off_s, c.offset, c.bits_left, c.overread);
    h264_cabac_set_mv_rect_ctx(ctx, gx, gy, bw, bh, is_l1, true, ref_gt0, mvd_x, mvd_y);
    out_x = mvd_x;
    out_y = mvd_y;
}

fn h264_cabac_derive_p_mv_part(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    ref_i:    i8,
    part_tag: i32,
    slice_id: i32,
    out_mv:   H264Mv&,
) -> bool {
    var mvd_x: i32 = 0;
    var mvd_y: i32 = 0;
    h264_cabac_read_part_mvd(c, ctx, rbsp, gx, gy, bw, bh, ref_i > 0, slice_id, false, mvd_x, mvd_y);
    if c.overread { return false; }

    let ri: i64 = ref_i;
    guard ri >= 0 && ri < dpb.l0_len && ri < 16 else { return false; }
    let slot: i64 = dpb.l0_list[ri];
    guard slot >= 0 && slot < 17 else { return false; }

    var pmx: i16 = 0;
    var pmy: i16 = 0;
    h264_predict_mv_xy(gx, gy, bw, ref_i, part_tag, ctx.mb_w, ctx.mb_h, slice_id, ctx.mb_slice_id[..], ctx.mv_grid[..], pmx, pmy);
    let mv = H264Mv {
        x:       (pmx + (mvd_x as! i16)),
        y:       (pmy + (mvd_y as! i16)),
        ref_idx: ref_i,
        ref_id:  dpb.slots[slot].uid,
    };
    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, gx, gy, bw, bh, mv);
    out_mv = mv;
    return true;
}

fn h264_cabac_read_p_split_refs(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    rbsp:     const u8[:],
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    mb_type:  i32,
    n_parts:  i64,
    bw:       i64,
    bh:       i64,
    slice_id: i32,
    refs:     i8[:],
) -> bool {
    guard n_parts >= 0 && n_parts <= refs.len else { return false; }
    for p in n_parts {
        let gx = mb_x * 4 + (if mb_type == 2 { p * 2 } else { 0 });
        let gy = mb_y * 4 + (if mb_type == 1 { p * 2 } else { 0 });
        refs[p] = h264_cabac_read_part_ref_l0(c, ctx, rbsp, sh, gx, gy, bw, bh, slice_id);
        if c.overread { return false; }
    }
    return true;
}

inline fn h264_cabac_collect_p_part(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    ref_i:    i8,
    part_tag: i32,
    slice_id: i32,
    parts:    H264McPart[:],
    idx:      i64,
) -> bool {
    guard idx >= 0 && idx < parts.len else { return false; }
    var mv = H264Mv {};
    if !h264_cabac_derive_p_mv_part(c, ctx, dpb, rbsp, gx, gy, bw, bh, ref_i, part_tag, slice_id, mv) {
        return false;
    }
    parts[idx] = H264McPart { gx: gx, gy: gy, bw: bw, bh: bh, mv0: mv, use0: true, use1: false };
    return true;
}

inline fn h264_cabac_collect_p_split_part(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    mb_x:     i64,
    mb_y:     i64,
    mb_type:  i32,
    p:        i64,
    bw:       i64,
    bh:       i64,
    ref_i:    i8,
    slice_id: i32,
    parts:    H264McPart[:],
) -> bool {
    let gx = mb_x * 4 + (if mb_type == 2 { p * 2 } else { 0 });
    let gy = mb_y * 4 + (if mb_type == 1 { p * 2 } else { 0 });
    return h264_cabac_collect_p_part(
        c, ctx, dpb, rbsp, gx, gy, bw, bh, ref_i, h264_p_part_tag(mb_type, p), slice_id, parts, p,
    );
}

fn h264_cabac_decode_p_16_or_split(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    mb_type:  i32,
    slice_id: i32,
) -> bool {
    let n_parts: i64 = if mb_type == 0 { 1 } else { 2 };
    let bw:      i64 = if mb_type == 2 { 2 } else { 4 };
    let bh:      i64 = if mb_type == 1 { 2 } else { 4 };
    var refs: i8[2] = [0; 2];
    if !h264_cabac_read_p_split_refs(c, ctx, rbsp, sh, mb_x, mb_y, mb_type, n_parts, bw, bh, slice_id, refs[..]) {
        return false;
    }
    var parts: H264McPart[2] = [H264McPart {}; 2];
    for p in n_parts {
        if !h264_cabac_collect_p_split_part(
            c, ctx, dpb, rbsp, mb_x, mb_y, mb_type, p, bw, bh, refs[p], slice_id, parts[..],
        ) {
            return false;
        }
    }
    var empty_l1: H264Mv[1] = [H264Mv {}];
    return h264_apply_mv_batch(ctx, dpb, pps, sh, 0, parts[..], n_parts, empty_l1[0..0], false);
}

inline fn h264_cabac_p_sub_xy_out(sb_x: i64, sb_y: i64, bw: i64, bh: i64, sp: i64, gx: i64&, gy: i64&) {
    let ox = if bw == 1 { sp & 1 } else { 0 };
    let oy = if bh == 1 { if bw == 2 { sp } else { sp >> 1 } } else { 0 };
    gx = sb_x + ox;
    gy = sb_y + oy;
}

fn h264_cabac_collect_p_sub_mb(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    sb_x:     i64,
    sb_y:     i64,
    sub_type: i32,
    ref_i:    i8,
    slice_id: i32,
    parts:    H264McPart[:],
    n_parts:  i64&,
) -> bool {
    guard sub_type >= 0 && sub_type <= 3 else { return false; }
    let bw:    i64 = if sub_type <= 1 { 2 } else { 1 };
    let bh:    i64 = if (sub_type & 1) == 0 { 2 } else { 1 };
    let n_sub: i64 = 4 / (bw * bh);
    for sp in n_sub {
        var gx: i64 = 0;
        var gy: i64 = 0;
        h264_cabac_p_sub_xy_out(sb_x, sb_y, bw, bh, sp, gx, gy);
        if !h264_cabac_collect_p_part(
            c, ctx, dpb, rbsp, gx, gy, bw, bh, ref_i, H264_PART_OTHER, slice_id, parts, n_parts,
        ) {
            return false;
        }
        n_parts += 1;
    }
    return true;
}

fn h264_cabac_decode_p_8x8(
    c:          H264Cabac&,
    ctx:        H264FrameView&,
    dpb:        H264DpbView&,
    rbsp:       const u8[:],
    pps:        const H264Pps&,
    sh:         const H264SliceHdr&,
    mb_x:       i64,
    mb_y:       i64,
    slice_id:   i32,
    no_sub_8x8: bool&,
) -> bool {
    var sub_types: i32[4] = [0; 4];
    var refs:      i8[4]  = [0; 4];
    no_sub_8x8 = true;
    for sb in 4 {
        sub_types[sb] = h264_cabac_dec_sub_mb_type_p(c, rbsp);
        if sub_types[sb] != 0 { no_sub_8x8 = false; }
    }
    for sb in 4 {
        let sb_x = mb_x * 4 + (sb & 1) * 2;
        let sb_y = mb_y * 4 + (sb >> 1) * 2;
        refs[sb] = h264_cabac_read_part_ref_l0(c, ctx, rbsp, sh, sb_x, sb_y, 2, 2, slice_id);
    }
    if c.overread { return false; }
    var parts:   H264McPart[16] = [H264McPart {}; 16];
    var n_parts: i64            = 0;
    for sb in 4 {
        let sb_x = mb_x * 4 + (sb & 1) * 2;
        let sb_y = mb_y * 4 + (sb >> 1) * 2;
        if !h264_cabac_collect_p_sub_mb(c, ctx, dpb, rbsp, sb_x, sb_y, sub_types[sb], refs[sb], slice_id, parts[..], n_parts) {
            return false;
        }
    }
    var empty_l1: H264Mv[1] = [H264Mv {}];
    return h264_apply_mv_batch(ctx, dpb, pps, sh, 0, parts[..], n_parts, empty_l1[0..0], false);
}

fn h264_cabac_finish_inter_res(
    c:          H264Cabac&,
    ctx:        H264FrameView&,
    rbsp:       const u8[:],
    pps:        const H264Pps&,
    sh:         const H264SliceHdr&,
    mb_x:       i64,
    mb_y:       i64,
    slice_id:   i32,
    no_sub_8x8: bool,
    qp_y:       i32&,
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.mb_t8x8.len && mb_idx < ctx.cbp_luma.len && mb_idx < ctx.cbp_chroma.len else {
        return false;
    }
    let cbp = h264_cabac_dec_cbp(c, ctx, rbsp, mb_x, mb_y, slice_id);
    if c.overread { return false; }
    let cbp_luma = cbp & 15;
    let cbp_chroma = cbp >> 4;
    ctx.cbp_luma[mb_idx] = cbp_luma as! u8;
    ctx.cbp_chroma[mb_idx] = cbp_chroma as! u8;
    var is_t8x8 = false;
    if pps.transform_8x8_mode && cbp_luma != 0 && no_sub_8x8 {
        let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
        let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
        is_t8x8 = h264_cabac_dec_t8x8(c, rbsp, h264_cabac_cond_t8x8(ctx, na), h264_cabac_cond_t8x8(ctx, nb));
        if c.overread { return false; }
    }
    ctx.mb_t8x8[mb_idx] = is_t8x8;
    if !h264_cabac_read_qp(c, ctx, rbsp, false, cbp_luma, cbp_chroma, qp_y) { return false; }

    var cbf_mask: u16 = 0;
    if !h264_cabac_res_luma(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, qp_y, cbp_luma, false, false, is_t8x8, cbf_mask) {
        return false;
    }
    let q_cb = h264_chroma_qp(qp_y, pps.chroma_qp_index_offset);
    let q_cr = h264_chroma_qp(qp_y, pps.second_chroma_qp_offset);
    if !h264_cabac_res_chroma(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, q_cb, q_cr, cbp_chroma, false) { return false; }

    h264_set_mb_meta(ctx, mb_x, mb_y, slice_id, false, is_t8x8, qp_y, cbf_mask, pps, sh);
    return true;
}

fn h264_cabac_decode_p_inter_mb(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    mb_type:  i32,
    slice_id: i32,
    qp_y:     i32&,
) -> bool {
    guard mb_type >= 0 && mb_type <= 3 else { return false; }
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.mb_slice_id.len && mb_idx < ctx.mb_skip.len && mb_idx < ctx.mb_is_i4x4.len
        && mb_idx < ctx.mb_is_i16.len && mb_idx < ctx.mb_is_ipcm.len else {
        return false;
    }
    ctx.mb_slice_id[mb_idx] = slice_id;
    ctx.mb_skip[mb_idx] = false;
    ctx.mb_is_i4x4[mb_idx] = false;
    ctx.mb_is_i16[mb_idx] = false;
    ctx.mb_is_ipcm[mb_idx] = false;

    var no_sub_8x8 = true;
    let mc_ok = if mb_type <= 2 {
        h264_cabac_decode_p_16_or_split(c, ctx, dpb, rbsp, pps, sh, mb_x, mb_y, mb_type, slice_id)
    } else {
        h264_cabac_decode_p_8x8(c, ctx, dpb, rbsp, pps, sh, mb_x, mb_y, slice_id, no_sub_8x8)
    };
    if !mc_ok { return false; }
    if !h264_cabac_finish_inter_res(c, ctx, rbsp, pps, sh, mb_x, mb_y, slice_id, no_sub_8x8, qp_y) { return false; }
    if mb_type == 0 { h264_mark_mb_mv_uniform(ctx, mb_x, mb_y); }
    return true;
}

fn h264_cabac_p_skip_mb(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
    qp_y:     i32,
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    if !h264_cabac_set_skip_flags_cbfs(ctx, mb_idx, slice_id, false) { return false; }
    ctx.prev_qp_delta_nz = false;
    h264_cabac_zero_mb_mvd_ctx(ctx, mb_x, mb_y, false);
    if !h264_decode_p_skip_mb(ctx, dpb, pps, sh, mb_x, mb_y, slice_id, qp_y) { return false; }
    return true;
}

// Returns `-1` on error, `0` when not skipped, `1` when P_Skip decoded.
inline fn h264_cabac_try_p_skip(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
    qp_y:     i32,
) -> i32 {
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let skipped = h264_cabac_dec_mb_skip(c, rbsp, false, h264_cabac_cond_not_skip(ctx, na), h264_cabac_cond_not_skip(ctx, nb));
    if c.overread { return -1; }
    if !skipped { return 0; }
    return if h264_cabac_p_skip_mb(ctx, dpb, pps, sh, mb_x, mb_y, slice_id, qp_y) { 1 } else { -1 };
}

fn h264_cabac_decode_coded_ip(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
    qp_y:     i32&,
) -> bool {
    if sh.slice_type == H264_SLICE_I {
        let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
        let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
        let mt = h264_cabac_dec_mb_type_i(c, rbsp, h264_cabac_cond_mb_type_i(ctx, na), h264_cabac_cond_mb_type_i(ctx, nb));
        return !c.overread && h264_decode_cabac_intra_mb(c, ctx, rbsp, pps, sh, mb_x, mb_y, mt, slice_id, qp_y);
    }
    let mt = h264_cabac_dec_mb_type_p(c, rbsp);
    if c.overread { return false; }
    if mt >= 5 { return h264_decode_cabac_intra_mb(c, ctx, rbsp, pps, sh, mb_x, mb_y, mt - 5, slice_id, qp_y); }
    return h264_cabac_decode_p_inter_mb(c, ctx, dpb, rbsp, pps, sh, mb_x, mb_y, mt, slice_id, qp_y);
}

fn h264_cabac_ip_slice_step_xy(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
    qp_y:     i32&,
    done:     bool&,
) -> bool {
    var did_skip = false;
    if sh.slice_type == H264_SLICE_P {
        let skip_res = h264_cabac_try_p_skip(c, ctx, dpb, rbsp, pps, sh, mb_x, mb_y, slice_id, qp_y);
        if skip_res < 0 { return false; }
        did_skip = skip_res != 0;
    }
    if !did_skip {
        if !h264_cabac_decode_coded_ip(c, ctx, dpb, rbsp, pps, sh, mb_x, mb_y, slice_id, qp_y) { return false; }
    }
    let term = h264_cabac_dec_term(c, rbsp);
    if c.overread { return false; }
    if term != 0 { done = true; }
    return true;
}

fn h264_cabac_ip_slice_step(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_addr:  i64,
    slice_id: i32,
    qp_y:     i32&,
    done:     bool&,
) -> bool {
    let mb_x = mb_addr % ctx.mb_w;
    let mb_y = mb_addr / ctx.mb_w;
    return h264_cabac_ip_slice_step_xy(c, ctx, dpb, rbsp, pps, sh, mb_x, mb_y, slice_id, qp_y, done);
}

// Decodes all macroblocks of one CABAC I or P slice starting at `sh.first_mb_in_slice`.
fn h264_decode_cabac_ip_slice(
    c:        H264Cabac&,
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       const H264BitReader&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    slice_id: i32,
    out_mbs:  i64&,
) -> bool {
    let total_mb = ctx.mb_w * ctx.mb_h;
    var mb_addr = sh.first_mb_in_slice;
    guard mb_addr >= 0 && mb_addr < total_mb else { return false; }
    if !h264_cabac_init(c, rbsp, br.bit_pos >> 3, sh.slice_type, sh.cabac_init_idc, sh.slice_qp_y) { return false; }

    var qp_y = sh.slice_qp_y;
    var done = false;
    var mb_x = mb_addr % ctx.mb_w;
    var mb_y = mb_addr / ctx.mb_w;
    while !done && mb_addr < total_mb {
        if !h264_cabac_ip_slice_step_xy(c, ctx, dpb, rbsp, pps, sh, mb_x, mb_y, slice_id, qp_y, done) { return false; }
        mb_addr += 1;
        mb_x += 1;
        if mb_x == ctx.mb_w {
            if ctx.mt_ctx_id >= 0 && ctx.mt_dst_buf >= 0 {
                h264_mt_commit_finished_row(ctx, dpb, H264_EMPTY_MV_ARR[0..0], false, mb_y);
            }
            mb_x = 0;
            mb_y += 1;
        }
    }
    out_mbs = mb_addr - sh.first_mb_in_slice;
    return done;
}
