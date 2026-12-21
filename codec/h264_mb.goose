// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 Section 7.3.5 & 8 CAVLC Macroblock Layer & Slice Data Decoder
// supporting I (I_4x4, I_16x16, I_PCM) and P (16x16, 16x8, 8x16, 8x8/ref0, P_Skip, P_Intra) slices.
namespace kometa_video;

fn h264_wrap_qp(prev_qp: i32, delta: i32) -> i32 {
    return ((prev_qp + delta) % 52 + 52) % 52;
}

checkfree inline fn h264_mark_mb_mv_uniform(ctx: H264FrameView&, mb_x: i64, mb_y: i64) {
    let idx = mb_y * ctx.mb_w + mb_x;
    guard idx >= 0 && idx < ctx.mb_deblock.len else { return; }
    ctx.mb_deblock[idx].mv_uniform = true;
}

checkfree inline fn h264_set_mb_meta(
    ctx:      H264FrameView&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
    is_intra: bool,
    is_t8x8:  bool,
    qp_y:     i32,
    cbf_mask: u16,
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
) {
    guard is_t8x8 == is_t8x8;
    let idx = mb_y * ctx.mb_w + mb_x;
    guard idx >= 0 && idx < ctx.mb_slice_id.len && idx < ctx.mb_is_intra.len && idx < ctx.mb_deblock.len else {
        return;
    }
    ctx.mb_slice_id[idx] = slice_id;
    ctx.mb_is_intra[idx] = is_intra;
    let q_cb = h264_chroma_qp(qp_y, pps.chroma_qp_index_offset);
    let q_cr = h264_chroma_qp(qp_y, pps.second_chroma_qp_offset);
    ctx.mb_deblock[idx] = H264MbDeblockInfo {
        slice_id:      slice_id,
        qp_y:          qp_y as! i8,
        qp_cb:         q_cb as! i8,
        qp_cr:         q_cr as! i8,
        disable_idc:   sh.disable_deblock_idc as! i8,
        filter_off_a:  sh.filter_offset_a as! i8,
        filter_off_b:  sh.filter_offset_b as! i8,
        is_intra:      is_intra,
        transform_8x8: is_t8x8,
        cbf_4x4_mask:  cbf_mask,
    };
}

checkfree inline fn h264_clear_mb_nz_ipcm(ctx: H264FrameView&, mb_x: i64, mb_y: i64, val: u8) {
    guard mb_x >= 0 && mb_y >= 0 && ctx.mb_w > 0 else { return; }
    let s4 = ctx.mb_w * 4;
    let s2 = ctx.mb_w * 2;
    let x4 = mb_x * 4;
    let y4 = mb_y * 4;
    guard x4 + 4 <= s4 else { return; }
    let y_base = y4 * s4 + x4;
    const for <RY> in [0, 1, 2, 3] {
        let ro = y_base + RY * s4;
        let re = ro + 4;
        guard ro >= 0 && ro <= re && re <= ctx.nz_y.len else { return; }
        let rs = ctx.nz_y[ro..re];
        guard rs.len >= 4 else { return; }
        rs[0] = val;
        rs[1] = val;
        rs[2] = val;
        rs[3] = val;
    }
    let x2 = mb_x * 2;
    let y2 = mb_y * 2;
    guard x2 + 2 <= s2 else { return; }
    let c0 = y2 * s2 + x2;
    let e0 = c0 + 2;
    let c1 = c0 + s2;
    let e1 = c1 + 2;
    guard c0 >= 0 && c0 <= e0 && e0 <= ctx.nz_cb.len && e0 <= ctx.nz_cr.len else { return; }
    guard c1 >= 0 && c1 <= e1 && e1 <= ctx.nz_cb.len && e1 <= ctx.nz_cr.len else { return; }
    let cb0 = ctx.nz_cb[c0..e0];
    let cb1 = ctx.nz_cb[c1..e1];
    let cr0 = ctx.nz_cr[c0..e0];
    let cr1 = ctx.nz_cr[c1..e1];
    guard cb0.len >= 2 && cb1.len >= 2 && cr0.len >= 2 && cr1.len >= 2 else { return; }
    cb0[0] = val;
    cb0[1] = val;
    cb1[0] = val;
    cb1[1] = val;
    cr0[0] = val;
    cr0[1] = val;
    cr1[0] = val;
    cr1[1] = val;
}

checkfree inline fn h264_set_inter_skip_mb_meta(
    ctx:        H264FrameView&,
    mb_x:       i64,
    mb_y:       i64,
    slice_id:   i32,
    qp_y:       i32,
    pps:        const H264Pps&,
    sh:         const H264SliceHdr&,
    mv_uniform: bool,
) {
    let idx = mb_y * ctx.mb_w + mb_x;
    guard idx >= 0 && idx < ctx.mb_slice_id.len && idx < ctx.mb_is_intra.len
        && idx < ctx.mb_deblock.len else {
        return;
    }
    h264_clear_mb_nz_ipcm(ctx, mb_x, mb_y, 0);
    if idx < ctx.mb_is_ipcm.len { ctx.mb_is_ipcm[idx] = false; }
    ctx.mb_slice_id[idx] = slice_id;
    ctx.mb_is_intra[idx] = false;
    let q_cb = h264_chroma_qp(qp_y, pps.chroma_qp_index_offset);
    let q_cr = h264_chroma_qp(qp_y, pps.second_chroma_qp_offset);
    ctx.mb_deblock[idx] = H264MbDeblockInfo {
        slice_id:      slice_id,
        qp_y:          qp_y as! i8,
        qp_cb:         q_cb as! i8,
        qp_cr:         q_cr as! i8,
        disable_idc:   sh.disable_deblock_idc as! i8,
        filter_off_a:  sh.filter_offset_a as! i8,
        filter_off_b:  sh.filter_offset_b as! i8,
        is_intra:      false,
        transform_8x8: false,
        mv_uniform:    mv_uniform,
        cbf_4x4_mask:  0,
    };
}

checkfree fn h264_ipcm_read_plane(
    dst:    u8[:],
    stride: i64,
    ox:     i64,
    oy:     i64,
    sz:     i64,
    br:     H264BitReader&,
    rbsp:   const u8[:],
) -> bool {
    for r in sz {
        let ro = (oy + r) * stride + ox;
        let end = ro + sz;
        guard ro >= 0 && ro <= end && end <= dst.len else { return false; }
        let row = dst[ro..end];
        guard row.len >= sz else { return false; }
        for c in sz { row[c] = h264_br_read_bits(br, rbsp, 8) as! u8; }
    }
    return true;
}

fn h264_decode_ipcm_mb(
    ctx:      H264FrameView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    mb_x:     i64,
    mb_y:     i64,
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    slice_id: i32,
    qp_y:     i32&,
) -> bool {
    h264_br_align(br);
    if !h264_ipcm_read_plane(ctx.y[..], ctx.y_stride, mb_x * 16, mb_y * 16, 16, br, rbsp) { return false; }
    if !h264_ipcm_read_plane(ctx.u[..], ctx.c_stride, mb_x * 8, mb_y * 8, 8, br, rbsp) { return false; }
    if !h264_ipcm_read_plane(ctx.v[..], ctx.c_stride, mb_x * 8, mb_y * 8, 8, br, rbsp) { return false; }
    if br.overread { return false; }
    qp_y = 0;
    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, mb_x * 4, mb_y * 4, 4, 4, H264Mv {});
    h264_clear_mb_nz_ipcm(ctx, mb_x, mb_y, 16);
    h264_set_mb_meta(ctx, mb_x, mb_y, slice_id, true, false, 0, 0, pps, sh);
    return true;
}

inline fn h264_read_cavlc_nxn_mode(
    ctx:  const H264FrameView&,
    br:   H264BitReader&,
    rbsp: const u8[:],
    s4:   i64,
    gx:   i64,
    gy:   i64,
    av_a: bool,
    av_b: bool,
) -> i32 {
    let left_idx = gy * s4 + gx - 1;
    let top_idx = (gy - 1) * s4 + gx;
    let ma: i32 = if av_a && left_idx >= 0 && left_idx < ctx.i4_modes.len { ctx.i4_modes[left_idx] } else { 2 };
    let mb: i32 = if av_b && top_idx >= 0 && top_idx < ctx.i4_modes.len { ctx.i4_modes[top_idx] } else { 2 };
    let mpm = h264_intra4x4_mpm(av_a, ma, av_b, mb);
    let prev_flag = h264_br_read_bit(br, rbsp) != 0;
    var mode = mpm;
    if !prev_flag {
        let rem = h264_br_read_bits(br, rbsp, 3) as! i32;
        mode = if rem < mpm { rem } else { rem + 1 };
    }
    if br.overread || mode < 0 || mode > 8 { return -1; }
    return mode;
}

fn h264_parse_i4x4_modes(
    ctx:     H264FrameView&,
    br:      H264BitReader&,
    rbsp:    const u8[:],
    mb_x:    i64,
    mb_y:    i64,
    av_l_mb: bool,
    av_t_mb: bool,
) -> bool {
    let s4 = ctx.mb_w * 4;
    for blk in 16 {
        let bx = (H264_BLK4X4_X[blk] >> 2) as! i64;
        let by = (H264_BLK4X4_Y[blk] >> 2) as! i64;
        let gx = mb_x * 4 + bx;
        let gy = mb_y * 4 + by;
        let mode = h264_read_cavlc_nxn_mode(ctx, br, rbsp, s4, gx, gy, bx > 0 || av_l_mb, by > 0 || av_t_mb);
        if mode < 0 { return false; }
        ctx.dirty_i4_modes = true;
        let idx = gy * s4 + gx;
        guard idx >= 0 && idx < ctx.i4_modes.len else { return false; }
        ctx.i4_modes[idx] = mode as! u8;
    }
    return true;
}

fn h264_parse_i8x8_modes(
    ctx:     H264FrameView&,
    br:      H264BitReader&,
    rbsp:    const u8[:],
    mb_x:    i64,
    mb_y:    i64,
    av_l_mb: bool,
    av_t_mb: bool,
) -> bool {
    let s4 = ctx.mb_w * 4;
    for blk8 in 4 {
        let bx = (blk8 & 1) * 2;
        let by = (blk8 >> 1) * 2;
        let gx = mb_x * 4 + bx;
        let gy = mb_y * 4 + by;
        let mode = h264_read_cavlc_nxn_mode(ctx, br, rbsp, s4, gx, gy, bx > 0 || av_l_mb, by > 0 || av_t_mb);
        if mode < 0 { return false; }
        ctx.dirty_i4_modes = true;
        for dy in 2 {
            for dx in 2 {
                let idx = (gy + dy) * s4 + gx + dx;
                guard idx >= 0 && idx < ctx.i4_modes.len else { return false; }
                ctx.i4_modes[idx] = mode as! u8;
            }
        }
    }
    return true;
}

fn h264_pred_i4x4_blk(
    ctx:      H264FrameView&,
    mb_x:     i64,
    mb_y:     i64,
    blk_idx:  i64,
    av_l_mb:  bool,
    av_t_mb:  bool,
    av_tl_mb: bool,
    av_tr_mb: bool,
) -> bool {
    guard blk_idx >= 0 && blk_idx < 16 else { return false; }
    let px: i64 = H264_BLK4X4_X[blk_idx];
    let py: i64 = H264_BLK4X4_Y[blk_idx];
    let bx = px >> 2;
    let by = py >> 2;
    let s4 = ctx.mb_w * 4;
    let m_idx = (mb_y * 4 + by) * s4 + mb_x * 4 + bx;
    guard m_idx >= 0 && m_idx < ctx.i4_modes.len else { return false; }
    let mode: i32 = ctx.i4_modes[m_idx];
    let av_l = bx > 0 || av_l_mb;
    let av_t = by > 0 || av_t_mb;
    let av_tl = if bx > 0 && by > 0 {
        true
    } else if bx == 0 && by == 0 {
        av_tl_mb
    } else if bx == 0 {
        av_l_mb
    } else {
        av_t_mb
    };
    let av_tr = h264_intra4x4_avail_tr(blk_idx, av_t_mb, av_tr_mb);
    let off = (mb_y * 16 + py) * ctx.y_stride + mb_x * 16 + px;
    return h264_pred_intra4x4(ctx.y[..], off, ctx.y_stride, mode, av_t, av_l, av_tl, av_tr);
}

fn h264_recon_i4x4_block(
    ctx:      H264FrameView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    blk_idx:  i64,
    qp_y:     i32,
    has_res:  bool,
    av_l_mb:  bool,
    av_t_mb:  bool,
    av_tl_mb: bool,
    av_tr_mb: bool,
    cbf_mask: u16&,
) -> bool {
    if !h264_pred_i4x4_blk(ctx, mb_x, mb_y, blk_idx, av_l_mb, av_t_mb, av_tl_mb, av_tr_mb) { return false; }

    if has_res {
        return h264_res_luma_block(ctx, br, rbsp, pps, slice_id, mb_x, mb_y, blk_idx, qp_y, false, true, 0, cbf_mask);
    }
    guard blk_idx >= 0 && blk_idx < 16 else { return false; }
    let gx = mb_x * 4 + (H264_BLK4X4_X[blk_idx] >> 2);
    let gy = mb_y * 4 + (H264_BLK4X4_Y[blk_idx] >> 2);
    let nz_idx = gy * (ctx.mb_w * 4) + gx;
    guard nz_idx >= 0 && nz_idx < ctx.nz_y.len else { return false; }
    ctx.nz_y[nz_idx] = 0;
    return true;
}

fn h264_recon_i4x4_mb_luma(
    ctx:      H264FrameView&,
    br:       H264BitReader&,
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
    for b8 in 4 {
        let has_res = (cbp_luma & (1 << (b8 as! i32))) != 0;
        for k in 4 {
            if !h264_recon_i4x4_block(
                ctx, br, rbsp, pps, slice_id, mb_x, mb_y, b8 * 4 + k, qp_y, has_res,
                av_l_mb, av_t_mb, av_tl_mb, av_tr_mb, cbf_mask,
            ) {
                return false;
            }
        }
    }
    return true;
}

fn h264_recon_i8x8_mb_luma(
    ctx:      H264FrameView&,
    br:       H264BitReader&,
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
    for blk8 in 4 {
        if !h264_pred_i8x8_blk(ctx, mb_x, mb_y, blk8, av_l_mb, av_t_mb, av_tl_mb, av_tr_mb) { return false; }
        if (cbp_luma & (1 << (blk8 as! i32))) != 0 {
            if !h264_res_luma_t8x8_block(ctx, br, rbsp, pps, slice_id, mb_x, mb_y, blk8, qp_y, true, cbf_mask) {
                return false;
            }
        } else {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, blk8);
        }
    }
    return true;
}

fn h264_setup_intra_cbp(
    ctx:        H264FrameView&,
    br:         H264BitReader&,
    rbsp:       const u8[:],
    mb_x:       i64,
    mb_y:       i64,
    intra_type: i32,
    av_l_mb:    bool,
    av_t_mb:    bool,
    av_tl_mb:   bool,
    cbp_luma:   i32&,
    cbp_chroma: i32&,
) -> bool {
    if intra_type == 0 {
        let code_num = h264_br_read_ue(br, rbsp) as! i64;
        if br.overread || code_num < 0 || code_num >= 48 { return false; }
        let cbp: i32 = H264_CBP_INTRA[code_num];
        cbp_luma = cbp & 15;
        cbp_chroma = cbp >> 4;
        return true;
    }
    let t = intra_type - 1;
    cbp_chroma = (t >> 2) % 3;
    cbp_luma = if t >= 12 { 15 } else { 0 };
    let y_off = (mb_y * 16) * ctx.y_stride + mb_x * 16;
    return h264_pred_intra16x16(ctx.y[..], y_off, ctx.y_stride, t & 3, av_t_mb, av_l_mb, av_tl_mb);
}

fn h264_decode_intra_chroma(
    ctx:         H264FrameView&,
    br:          H264BitReader&,
    rbsp:        const u8[:],
    pps:         const H264Pps&,
    mb_x:        i64,
    mb_y:        i64,
    chroma_mode: i32,
    cbp_chroma:  i32,
    slice_id:    i32,
    qp_y:        i32,
    av_t_mb:     bool,
    av_l_mb:     bool,
    av_tl_mb:    bool,
) -> bool {
    let c_off = (mb_y * 8) * ctx.c_stride + mb_x * 8;
    if !h264_pred_chroma8x8(ctx.u[..], c_off, ctx.c_stride, chroma_mode, av_t_mb, av_l_mb, av_tl_mb) { return false; }
    if !h264_pred_chroma8x8(ctx.v[..], c_off, ctx.c_stride, chroma_mode, av_t_mb, av_l_mb, av_tl_mb) { return false; }
    let q_cb = h264_chroma_qp(qp_y, pps.chroma_qp_index_offset);
    let q_cr = h264_chroma_qp(qp_y, pps.second_chroma_qp_offset);
    return h264_res_chroma(ctx, br, rbsp, pps, slice_id, mb_x, mb_y, q_cb, q_cr, cbp_chroma, true);
}

fn h264_read_intra_qp(br: H264BitReader&, rbsp: const u8[:], is_i4: bool, cbp_luma: i32, cbp_chroma: i32, qp_y: i32&) -> bool {
    if is_i4 && cbp_luma == 0 && cbp_chroma == 0 { return true; }
    let dq = h264_br_read_se(br, rbsp);
    if br.overread { return false; }
    qp_y = h264_wrap_qp(qp_y, dq);
    return true;
}

fn h264_cavlc_parse_nxn_pred(
    ctx:     H264FrameView&,
    br:      H264BitReader&,
    rbsp:    const u8[:],
    pps:     const H264Pps&,
    mb_x:    i64,
    mb_y:    i64,
    av_l_mb: bool,
    av_t_mb: bool,
    is_t8x8: bool&,
) -> bool {
    is_t8x8 = false;
    if pps.transform_8x8_mode {
        is_t8x8 = h264_br_read_bit(br, rbsp) != 0;
        if br.overread { return false; }
    }
    if is_t8x8 { return h264_parse_i8x8_modes(ctx, br, rbsp, mb_x, mb_y, av_l_mb, av_t_mb); }
    return h264_parse_i4x4_modes(ctx, br, rbsp, mb_x, mb_y, av_l_mb, av_t_mb);
}

fn h264_decode_intra_mb(
    ctx:        H264FrameView&,
    br:         H264BitReader&,
    rbsp:       const u8[:],
    pps:        const H264Pps&,
    sh:         const H264SliceHdr&,
    mb_x:       i64,
    mb_y:       i64,
    intra_type: i32,
    slice_id:   i32,
    qp_y:       i32&,
) -> bool {
    if intra_type == 25 { return h264_decode_ipcm_mb(ctx, br, rbsp, mb_x, mb_y, pps, sh, slice_id, qp_y); }
    guard intra_type >= 0 && intra_type <= 24 else { return false; }

    let constr = pps.constrained_intra_pred;
    let av_l_mb = h264_intra_mb_avail(ctx, mb_x - 1, mb_y, slice_id, constr);
    let av_t_mb = h264_intra_mb_avail(ctx, mb_x, mb_y - 1, slice_id, constr);
    let av_tl_mb = h264_intra_mb_avail(ctx, mb_x - 1, mb_y - 1, slice_id, constr);
    let av_tr_mb = h264_intra_mb_avail(ctx, mb_x + 1, mb_y - 1, slice_id, constr);

    let is_nxn = intra_type == 0;
    var is_t8x8 = false;
    if is_nxn && !h264_cavlc_parse_nxn_pred(ctx, br, rbsp, pps, mb_x, mb_y, av_l_mb, av_t_mb, is_t8x8) { return false; }
    let chroma_mode = h264_br_read_ue(br, rbsp) as! i32;
    if br.overread || chroma_mode < 0 || chroma_mode > 3 { return false; }

    var cbp_luma:   i32 = 0;
    var cbp_chroma: i32 = 0;
    if !h264_setup_intra_cbp(ctx, br, rbsp, mb_x, mb_y, intra_type, av_l_mb, av_t_mb, av_tl_mb, cbp_luma, cbp_chroma) { return false; }
    if !h264_read_intra_qp(br, rbsp, is_nxn, cbp_luma, cbp_chroma, qp_y) { return false; }

    var cbf_mask: u16 = 0;
    let luma_ok = if !is_nxn {
        h264_res_luma(ctx, br, rbsp, pps, slice_id, mb_x, mb_y, qp_y, cbp_luma, true, true, false, cbf_mask)
    } else if is_t8x8 {
        h264_recon_i8x8_mb_luma(ctx, br, rbsp, pps, slice_id, mb_x, mb_y, qp_y, cbp_luma, av_l_mb, av_t_mb, av_tl_mb, av_tr_mb, cbf_mask)
    } else {
        h264_recon_i4x4_mb_luma(ctx, br, rbsp, pps, slice_id, mb_x, mb_y, qp_y, cbp_luma, av_l_mb, av_t_mb, av_tl_mb, av_tr_mb, cbf_mask)
    };
    if !luma_ok { return false; }
    if !h264_decode_intra_chroma(ctx, br, rbsp, pps, mb_x, mb_y, chroma_mode, cbp_chroma, slice_id, qp_y, av_t_mb, av_l_mb, av_tl_mb) {
        return false;
    }
    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, mb_x * 4, mb_y * 4, 4, 4, H264Mv {});
    h264_set_mb_meta(ctx, mb_x, mb_y, slice_id, true, is_t8x8, qp_y, cbf_mask, pps, sh);
    return true;
}

fn h264_apply_mv_mc_rect(
    ctx: H264FrameView&,
    dpb: H264DpbView&,
    gx:  i64,
    gy:  i64,
    bw:  i64,
    bh:  i64,
    mv:  H264Mv,
) -> bool {
    h264_b_store_mv_rect(ctx.mv_grid[..], ctx.mb_w, gx, gy, bw, bh, mv);
    let ri: i64 = mv.ref_idx;
    guard ri >= 0 && ri < dpb.l0_len && ri < 17 else { return false; }
    let slot = dpb.l0_list[ri];
    guard slot >= 0 else { return false; }
    if !h264_mt_ensure_ref_rows(ctx, dpb, slot, gy, bh, mv.y) { return false; }

    let rw_y = ctx.mb_w * 16;
    let rh_y = ctx.mb_h * 16;
    let y_off = (gy * 4) * ctx.y_stride + (gx * 4);
    let c_off = (gy * 2) * ctx.c_stride + (gx * 2);
    if ctx.mt_ctx_id >= 0 && ctx.simd_on {
        let si: i64 = slot;
        guard si >= 0 && si < dpb.num_slots && si < ctx.mt_ref_buf.len && si < ctx.mt_ref_gen.len else {
            return false;
        }
        ktv_h264_mt_mc_yuv(
            ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
            ctx.mt_ctx_id, si, ctx.mt_ref_buf[si], ctx.mt_ref_gen[si],
            dpb.pool_y[..], dpb.pool_u[..], dpb.pool_v[..], dpb.num_slots,
            dpb.y_plane_bytes, dpb.c_plane_bytes, rw_y, rh_y, dpb.y_stride, dpb.c_stride,
            gx * 4, gy * 4, mv.x, mv.y, bw * 4, bh * 4,
        );
        return true;
    }

    h264_mc_yuv_ex(
        ctx.y[..], ctx.u[..], ctx.v[..], y_off, ctx.y_stride, c_off, ctx.c_stride,
        h264_dpb_slot_y_view(dpb, slot), h264_dpb_slot_u_view(dpb, slot), h264_dpb_slot_v_view(dpb, slot),
        rw_y, rh_y, dpb.y_stride, dpb.c_stride, gx * 4, gy * 4, mv.x, mv.y, bw * 4, bh * 4,
        ctx.simd_on,
    );
    return true;
}

fn h264_decode_mv_part(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    sh:       const H264SliceHdr&,
    gx:       i64,
    gy:       i64,
    bw:       i64,
    bh:       i64,
    ref_i:    i8,
    part_tag: i32,
    slice_id: i32,
) -> bool {
    let mvd_x = h264_br_read_se(br, rbsp);
    let mvd_y = h264_br_read_se(br, rbsp);
    if br.overread { return false; }

    let ri: i64 = ref_i;
    guard ri >= 0 && ri < dpb.l0_len && ri < 17 else { return false; }
    let slot: i64 = dpb.l0_list[ri];
    guard slot >= 0 && slot < dpb.slots.len else { return false; }

    var pmx: i16 = 0;
    var pmy: i16 = 0;
    h264_predict_mv_xy(gx, gy, bw, ref_i, part_tag, ctx.mb_w, ctx.mb_h, slice_id, ctx.mb_slice_id[..], ctx.mv_grid[..], pmx, pmy);
    let mv = H264Mv {
        x:       (pmx + (mvd_x as! i16)),
        y:       (pmy + (mvd_y as! i16)),
        ref_idx: ref_i,
        ref_id:  dpb.slots[slot].uid,
    };
    if !h264_apply_mv_mc_rect(ctx, dpb, gx, gy, bw, bh, mv) { return false; }
    if sh.has_explicit_weights { h264_apply_rect_l0_weight_inplace(ctx, sh, gx, gy, bw, bh, ref_i); }
    return true;
}

fn h264_p_part_tag(mb_type: i32, p: i64) -> i32 {
    if mb_type == 1 { return if p == 0 { H264_PART_16X8_TOP } else { H264_PART_16X8_BOT }; }
    if mb_type == 2 { return if p == 0 { H264_PART_8X16_L } else { H264_PART_8X16_R }; }
    return H264_PART_OTHER;
}

fn h264_read_p_refs(br: H264BitReader&, rbsp: const u8[:], sh: const H264SliceHdr&, n_parts: i64, refs: i8[:]) -> bool {
    let max_ref = sh.num_ref_l0_active - 1;
    if max_ref <= 0 { return true; }
    for p in n_parts { refs[p] = h264_read_te(br, rbsp, max_ref) as! i8; }
    return !br.overread;
}

fn h264_decode_p_part(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    mb_type:  i32,
    p:        i64,
    bw:       i64,
    bh:       i64,
    ref_i:    i8,
    slice_id: i32,
) -> bool {
    let gx = mb_x * 4 + (if mb_type == 2 { p * 2 } else { 0 });
    let gy = mb_y * 4 + (if mb_type == 1 { p * 2 } else { 0 });
    return h264_decode_mv_part(ctx, dpb, br, rbsp, sh, gx, gy, bw, bh, ref_i, h264_p_part_tag(mb_type, p), slice_id);
}

fn h264_decode_p_16_or_split(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    mb_type:  i32,
    slice_id: i32,
) -> bool {
    let n_parts: i64 = if mb_type == 0 { 1 } else { 2 };
    var refs: i8[2] = [0; 2];
    if !h264_read_p_refs(br, rbsp, sh, n_parts, refs[..]) { return false; }

    let bw: i64 = if mb_type == 2 { 2 } else { 4 };
    let bh: i64 = if mb_type == 1 { 2 } else { 4 };
    for p in n_parts {
        if !h264_decode_p_part(ctx, dpb, br, rbsp, sh, mb_x, mb_y, mb_type, p, bw, bh, refs[p], slice_id) { return false; }
    }
    return true;
}

fn h264_decode_one_sub_part(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    sh:       const H264SliceHdr&,
    sb_x:     i64,
    sb_y:     i64,
    bw:       i64,
    bh:       i64,
    sp:       i64,
    ref_i:    i8,
    slice_id: i32,
) -> bool {
    let ox = if bw == 1 { sp & 1 } else { 0 };
    let oy = if bh == 1 { if bw == 2 { sp } else { sp >> 1 } } else { 0 };
    return h264_decode_mv_part(ctx, dpb, br, rbsp, sh, sb_x + ox, sb_y + oy, bw, bh, ref_i, H264_PART_OTHER, slice_id);
}

fn h264_decode_p_sub_mb(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    sh:       const H264SliceHdr&,
    sb_x:     i64,
    sb_y:     i64,
    sub_type: i32,
    ref_i:    i8,
    slice_id: i32,
) -> bool {
    guard sub_type >= 0 && sub_type <= 3 else { return false; }
    let bw:    i64 = if sub_type <= 1 { 2 } else { 1 };
    let bh:    i64 = if (sub_type & 1) == 0 { 2 } else { 1 };
    let n_sub: i64 = 4 / (bw * bh);
    for sp in n_sub {
        if !h264_decode_one_sub_part(ctx, dpb, br, rbsp, sh, sb_x, sb_y, bw, bh, sp, ref_i, slice_id) { return false; }
    }
    return true;
}

fn h264_decode_p_8x8(
    ctx:         H264FrameView&,
    dpb:         H264DpbView&,
    br:          H264BitReader&,
    rbsp:        const u8[:],
    sh:          const H264SliceHdr&,
    mb_x:        i64,
    mb_y:        i64,
    has_ref_idx: bool,
    slice_id:    i32,
    no_sub_8x8:  bool&,
) -> bool {
    var sub_types: i32[4] = [0; 4];
    var refs:      i8[4]  = [0; 4];
    no_sub_8x8 = true;
    for sb in 4 {
        sub_types[sb] = h264_br_read_ue(br, rbsp) as! i32;
        if sub_types[sb] != 0 { no_sub_8x8 = false; }
    }
    let max_ref = sh.num_ref_l0_active - 1;
    if has_ref_idx && max_ref > 0 {
        for sb in 4 { refs[sb] = h264_read_te(br, rbsp, max_ref) as! i8; }
    }
    if br.overread { return false; }
    for sb in 4 {
        let sb_x = mb_x * 4 + (sb & 1) * 2;
        let sb_y = mb_y * 4 + (sb >> 1) * 2;
        if !h264_decode_p_sub_mb(ctx, dpb, br, rbsp, sh, sb_x, sb_y, sub_types[sb], refs[sb], slice_id) { return false; }
    }
    return true;
}

fn h264_decode_p_skip_mb(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
    qp_y:     i32,
) -> bool {
    guard dpb.l0_len > 0 else { return false; }
    let slot: i64 = dpb.l0_list[0];
    guard slot >= 0 && slot < dpb.slots.len else { return false; }
    var sx: i16 = 0;
    var sy: i16 = 0;
    h264_mvp_pskip_xy(mb_x, mb_y, ctx.mb_w, ctx.mb_h, slice_id, ctx.mb_slice_id[..], ctx.mv_grid[..], sx, sy);
    let mv = H264Mv { x: sx, y: sy, ref_idx: 0, ref_id: dpb.slots[slot].uid };
    if !h264_apply_mv_mc_rect(ctx, dpb, mb_x * 4, mb_y * 4, 4, 4, mv) { return false; }
    if sh.has_explicit_weights { h264_apply_mb_l0_weight_inplace(ctx, sh, mb_x, mb_y); }
    h264_set_inter_skip_mb_meta(ctx, mb_x, mb_y, slice_id, qp_y, pps, sh, true);
    return true;
}

fn h264_decode_p_residual(
    ctx:        H264FrameView&,
    br:         H264BitReader&,
    rbsp:       const u8[:],
    pps:        const H264Pps&,
    sh:         const H264SliceHdr&,
    mb_x:       i64,
    mb_y:       i64,
    slice_id:   i32,
    no_sub_8x8: bool,
    qp_y:       i32&,
) -> bool {
    let code_num = h264_br_read_ue(br, rbsp) as! i64;
    if br.overread || code_num < 0 || code_num >= 48 { return false; }
    let cbp:        i32 = H264_CBP_INTER[code_num];
    let cbp_luma:   i32 = cbp & 15;
    let cbp_chroma: i32 = cbp >> 4;
    var is_t8x8 = false;
    if pps.transform_8x8_mode && cbp_luma != 0 && no_sub_8x8 {
        is_t8x8 = h264_br_read_bit(br, rbsp) != 0;
        if br.overread { return false; }
    }
    if cbp_luma != 0 || cbp_chroma != 0 {
        let dq = h264_br_read_se(br, rbsp);
        if br.overread { return false; }
        qp_y = h264_wrap_qp(qp_y, dq);
    }

    var cbf_mask: u16 = 0;
    if !h264_res_luma(ctx, br, rbsp, pps, slice_id, mb_x, mb_y, qp_y, cbp_luma, false, false, is_t8x8, cbf_mask) {
        return false;
    }
    let q_cb = h264_chroma_qp(qp_y, pps.chroma_qp_index_offset);
    let q_cr = h264_chroma_qp(qp_y, pps.second_chroma_qp_offset);
    if !h264_res_chroma(ctx, br, rbsp, pps, slice_id, mb_x, mb_y, q_cb, q_cr, cbp_chroma, false) { return false; }

    h264_set_mb_meta(ctx, mb_x, mb_y, slice_id, false, is_t8x8, qp_y, cbf_mask, pps, sh);
    return true;
}

fn h264_decode_p_inter_mb(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_x:     i64,
    mb_y:     i64,
    mb_type:  i32,
    slice_id: i32,
    qp_y:     i32&,
) -> bool {
    guard mb_type >= 0 && mb_type <= 4 else { return false; }
    var no_sub_8x8 = true;
    let mc_ok = if mb_type <= 2 {
        h264_decode_p_16_or_split(ctx, dpb, br, rbsp, sh, mb_x, mb_y, mb_type, slice_id)
    } else {
        h264_decode_p_8x8(ctx, dpb, br, rbsp, sh, mb_x, mb_y, mb_type == 3, slice_id, no_sub_8x8)
    };
    if !mc_ok { return false; }
    if !h264_decode_p_residual(ctx, br, rbsp, pps, sh, mb_x, mb_y, slice_id, no_sub_8x8, qp_y) { return false; }
    if mb_type == 0 { h264_mark_mb_mv_uniform(ctx, mb_x, mb_y); }
    return true;
}

fn h264_decode_p_skip_run(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    slice_id: i32,
    total_mb: i64,
    qp_y:     i32,
    mb_addr:  i64&,
    done:     bool&,
) -> bool {
    let skip_run = h264_br_read_ue(br, rbsp) as! i64;
    if br.overread || mb_addr + skip_run > total_mb { return false; }
    for _s in skip_run {
        let sx = mb_addr % ctx.mb_w;
        let sy = mb_addr / ctx.mb_w;
        if !h264_decode_p_skip_mb(ctx, dpb, pps, sh, sx, sy, slice_id, qp_y) { return false; }
        mb_addr += 1;
    }
    if !h264_br_more_rbsp_data(br) || mb_addr >= total_mb { done = true; }
    return true;
}

fn h264_decode_slice_mb(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    mb_addr:  i64,
    slice_id: i32,
    qp_y:     i32&,
) -> bool {
    let mb_x = mb_addr % ctx.mb_w;
    let mb_y = mb_addr / ctx.mb_w;
    let mb_type = h264_br_read_ue(br, rbsp) as! i32;
    if br.overread { return false; }

    if sh.slice_type == H264_SLICE_I {
        return h264_decode_intra_mb(ctx, br, rbsp, pps, sh, mb_x, mb_y, mb_type, slice_id, qp_y);
    }
    if mb_type >= 5 {
        return h264_decode_intra_mb(ctx, br, rbsp, pps, sh, mb_x, mb_y, mb_type - 5, slice_id, qp_y);
    }
    return h264_decode_p_inter_mb(ctx, dpb, br, rbsp, pps, sh, mb_x, mb_y, mb_type, slice_id, qp_y);
}

fn h264_decode_slice_step(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    slice_id: i32,
    total_mb: i64,
    qp_y:     i32&,
    mb_addr:  i64&,
    done:     bool&,
) -> bool {
    if sh.slice_type == H264_SLICE_P {
        if !h264_decode_p_skip_run(ctx, dpb, br, rbsp, pps, sh, slice_id, total_mb, qp_y, mb_addr, done) { return false; }
        if done { return true; }
    }
    if !h264_decode_slice_mb(ctx, dpb, br, rbsp, pps, sh, mb_addr, slice_id, qp_y) { return false; }
    mb_addr += 1;
    if !h264_br_more_rbsp_data(br) { done = true; }
    return true;
}

// Decodes all macroblocks of one CAVLC I or P slice starting at `sh.first_mb_in_slice`.
fn h264_decode_cavlc_slice(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    br:       H264BitReader&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    sh:       const H264SliceHdr&,
    slice_id: i32,
    out_mbs:  i64&,
) -> bool {
    let total_mb = ctx.mb_w * ctx.mb_h;
    var mb_addr = sh.first_mb_in_slice;
    guard mb_addr >= 0 && mb_addr < total_mb else { return false; }

    var qp_y = sh.slice_qp_y;
    var done = false;
    while !done && mb_addr < total_mb {
        if !h264_decode_slice_step(ctx, dpb, br, rbsp, pps, sh, slice_id, total_mb, qp_y, mb_addr, done) { return false; }
        if ctx.mt_ctx_id >= 0 && ctx.mt_dst_buf >= 0 && mb_addr > 0 {
            let fin_mby = (mb_addr - 1) / ctx.mb_w;
            if done || (mb_addr % ctx.mb_w) == 0 {
                h264_mt_commit_finished_row(ctx, dpb, H264_EMPTY_MV_ARR[0..0], false, fin_mby);
            } else if fin_mby > 0 {
                h264_mt_commit_finished_row(ctx, dpb, H264_EMPTY_MV_ARR[0..0], false, fin_mby - 1);
            }
        }
    }
    out_mbs = mb_addr - sh.first_mb_in_slice;
    return true;
}
