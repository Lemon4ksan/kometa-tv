// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 top-level stateful decoder (Baseline / CAVLC Main).
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

root struct H264Decoder {
    sps_tbl:        H264Sps[>..] = [],
    pps_tbl:        H264Pps[>..] = [],
    last_sh:        H264SliceHdr = h264_empty_slice_hdr(),
    rbsp:           u8[>..]      = [],
    nal_len_size:   i32          = 4,
    avcc_mode:      bool         = false,
    in_frame:       bool         = false,
    frame_keyframe: bool         = false,
    frame_poc:      i32          = 0,
    slice_id:       i32          = 0,
    mbs_done:       i64          = 0,
    mv_l1_grid:     H264Mv[>..]  = [],
    has_b_slice:    bool         = false,
    l1_ready:       bool         = false,
    reorder_limit:  i32          = 0,
    defer_export:   bool         = false,
    cabac:          H264Cabac    = H264Cabac {},
}

fn h264_init(dec: H264Decoder&, dpb: H264Dpb&) {
    codec_reset_buf(dec.sps_tbl, 32, h264_empty_sps());
    codec_reset_buf(dec.pps_tbl, 256, h264_empty_pps());
    h264_dpb_reset(dpb);
    dec.last_sh = h264_empty_slice_hdr();
    dec.rbsp.clear();
    dec.nal_len_size = 4;
    dec.avcc_mode = false;
    dec.in_frame = false;
    dec.frame_keyframe = false;
    dec.frame_poc = 0;
    dec.slice_id = 0;
    dec.mbs_done = 0;
    fill(dec.mv_l1_grid[..], H264Mv {});
    dec.has_b_slice = false;
    dec.l1_ready = false;
    dec.reorder_limit = 0;
    dec.defer_export = false;
    dec.cabac = H264Cabac {};
}

fn h264_ensure_tables(dec: H264Decoder&) {
    if dec.sps_tbl.len < 32 { codec_reset_buf(dec.sps_tbl, 32, h264_empty_sps()); }
    if dec.pps_tbl.len < 256 { codec_reset_buf(dec.pps_tbl, 256, h264_empty_pps()); }
}

checkfree inline fn h264_read_be16(src: const u8[:], pos: i64) -> i64 {
    guard pos >= 0 && pos + 2 <= src.len else { return 0; }
    let hi: i64 = src[pos];
    let lo: i64 = src[pos + 1];
    return (hi << 8) | lo;
}

fn h264_store_sps(dec: H264Decoder&) -> VideoError {
    var sps = h264_empty_sps();
    if !h264_parse_sps(dec.rbsp[..], sps) { return VideoError.InvalidHeader; }
    let sid: i64 = sps.sps_id;
    guard sid >= 0 && sid < dec.sps_tbl.len else { return VideoError.InvalidHeader; }
    dec.sps_tbl[sid] = sps;
    return VideoError.Ok;
}

fn h264_store_pps(dec: H264Decoder&) -> VideoError {
    var pps = h264_empty_pps();
    if !h264_parse_pps(dec.rbsp[..], pps) { return VideoError.InvalidHeader; }
    let pid: i64 = pps.pps_id;
    guard pid >= 0 && pid < dec.pps_tbl.len else { return VideoError.InvalidHeader; }
    dec.pps_tbl[pid] = pps;
    return VideoError.Ok;
}

fn h264_sps_reorder_limit(sps: const H264Sps&) -> i32 {
    if sps.num_reorder_frames >= 0 { return sps.num_reorder_frames; }
    if sps.profile_idc == 66 { return 0; }
    return if sps.max_num_ref_frames > 0 { sps.max_num_ref_frames } else { 2 };
}

fn h264_prepare_mv_l1_grid(dec: H264Decoder&, n4: i64, clear_prefix_n: i64) {
    guard n4 >= 0 else { return; }
    if dec.mv_l1_grid.len < n4 {
        for _ in 0..(n4 - dec.mv_l1_grid.len) { dec.mv_l1_grid.push(H264Mv {}); }
    }
    if clear_prefix_n > 0 && clear_prefix_n <= dec.mv_l1_grid.len {
        fill(dec.mv_l1_grid[0..clear_prefix_n], H264Mv {});
    }
    dec.l1_ready = true;
}

fn h264_begin_picture(
    dec: H264Decoder&,
    dpb: H264Dpb&,
    ctx: H264FrameCtx&,
    sps: const H264Sps&,
    sh:  const H264SliceHdr&,
) -> VideoError {
    if !h264_frame_ctx_prepare(ctx, sps.mb_width, sps.mb_height) { return VideoError.InvalidDimensions; }
    if !h264_dpb_configure_ex(dpb, sps.mb_width, sps.mb_height, sps.max_num_ref_frames, ctx.mt_ctx_id < 0) {
        return VideoError.InvalidDimensions;
    }
    dec.in_frame = true;
    dec.frame_keyframe = sh.is_idr;
    dec.has_b_slice = false;
    dec.reorder_limit = h264_sps_reorder_limit(sps);
    dec.frame_poc = h264_calc_poc(dpb, sps, sh);
    dec.mbs_done = 0;
    return VideoError.Ok;
}

fn h264_prepare_cabac_slice(ctx: H264FrameCtx&, sh: const H264SliceHdr&) -> bool {
    let total_mb = ctx.mb_w * ctx.mb_h;
    guard sh.first_mb_in_slice >= 0 && sh.first_mb_in_slice < total_mb else { return false; }
    ctx.simd_on = simd_enabled();
    ctx.dq4_y_key = -1;
    ctx.dq4_cb_key = -1;
    ctx.dq4_cr_key = -1;
    return h264_cabac_ensure_slice_ctx(ctx, sh.first_mb_in_slice, sh.slice_type == H264_SLICE_B);
}

checkfree fn h264_mt_ensure_ref_rows_pull(
    ctx:  H264FrameView&,
    dpb:  const H264DpbView&,
    slot: i32,
    gy:   i64,
    bh:   i64,
    mv_y: i32,
) -> bool {
    let si: i64 = slot;
    guard si >= 0 && si < 17 && si < dpb.num_slots && si < ctx.mt_ref_buf.len
        && si < ctx.mt_ref_gen.len && si < ctx.mt_waited_px.len && si < ctx.mt_pulled_px.len else {
        return false;
    }
    let ref_buf = ctx.mt_ref_buf[si];
    if ref_buf < 0 { return true; }
    let fh = ctx.mb_h * 16;
    let iy = gy * 4 + (mv_y >> 2);
    let ciy = gy * 2 + (mv_y >> 3);
    let need_y = iy + bh * 4 + 3;
    let need_c = (ciy + bh * 2 + 1) * 2;
    var need_px = if need_y >= need_c { need_y } else { need_c };
    need_px = (need_px + 1) & (-2);
    if need_px <= 0 { return true; }
    if need_px > fh { need_px = fh; }
    let from_px = ctx.mt_pulled_px[si];
    if from_px >= need_px { return true; }
    let yb = dpb.y_plane_bytes;
    let cb = dpb.c_plane_bytes;
    let yo = si * yb;
    let ye = yo + yb;
    let co = si * cb;
    let ce = co + cb;
    guard yo >= 0 && yo <= ye && ye <= dpb.pool_y.len
        && co >= 0 && co <= ce && ce <= dpb.pool_u.len && ce <= dpb.pool_v.len else {
        return false;
    }
    let avail = ktv_h264_mt_pull_rows(
        ctx.mt_ctx_id, ref_buf, ctx.mt_ref_gen[si], from_px, need_px as! i32,
        dpb.pool_y[yo..ye], dpb.pool_u[co..ce], dpb.pool_v[co..ce],
    );
    if avail < 0 { return false; }
    ctx.mt_pulled_px[si] = avail;
    return true;
}

checkfree fn h264_mt_pull_ref_rows_scalar(
    ctx:     H264FrameView&,
    dpb:     const H264DpbView&,
    si:      i64,
    ref_buf: i32,
    need_px: i64,
) -> bool {
    guard si >= 0 && si < ctx.mt_ref_gen.len && si < ctx.mt_pulled_px.len else { return false; }
    let from_px = ctx.mt_pulled_px[si];
    if from_px >= need_px { return true; }
    let yb = dpb.y_plane_bytes;
    let cb = dpb.c_plane_bytes;
    let yo = si * yb;
    let ye = yo + yb;
    let co = si * cb;
    let ce = co + cb;
    guard yo >= 0 && yo <= ye && ye <= dpb.pool_y.len
        && co >= 0 && co <= ce && ce <= dpb.pool_u.len && ce <= dpb.pool_v.len else {
        return false;
    }
    let avail = ktv_h264_mt_pull_rows(
        ctx.mt_ctx_id, ref_buf, ctx.mt_ref_gen[si], from_px, need_px as! i32,
        dpb.pool_y[yo..ye], dpb.pool_u[co..ce], dpb.pool_v[co..ce],
    );
    if avail < 0 { return false; }
    ctx.mt_pulled_px[si] = avail;
    return true;
}

checkfree fn h264_mt_ensure_ref_rows_slow(
    ctx:  H264FrameView&,
    dpb:  const H264DpbView&,
    slot: i32,
    gy:   i64,
    bh:   i64,
    mv_y: i32,
) -> bool {
    let si: i64 = slot;
    guard si >= 0 && si < 17 && si < dpb.num_slots && si < ctx.mt_ref_buf.len
        && si < ctx.mt_ref_gen.len && si < ctx.mt_waited_px.len && si < ctx.mt_pulled_px.len else {
        return false;
    }
    let ref_buf = ctx.mt_ref_buf[si];
    if ref_buf < 0 { return true; }
    let fh = ctx.mb_h * 16;
    let iy = gy * 4 + (mv_y >> 2);
    let ciy = gy * 2 + (mv_y >> 3);
    let need_y = iy + bh * 4 + 3;
    let need_c = (ciy + bh * 2 + 1) * 2;
    let raw_px = (max(need_y, need_c) + 1) & (-2);
    if raw_px <= 0 { return true; }
    let need_px = min(raw_px, fh);
    if !ctx.simd_on { return h264_mt_pull_ref_rows_scalar(ctx, dpb, si, ref_buf, need_px); }
    if ctx.mt_waited_px[si] >= need_px { return true; }
    let avail = ktv_h264_mt_wait_rows(ctx.mt_ctx_id, ref_buf, ctx.mt_ref_gen[si], need_px as! i32);
    if avail < 0 { return false; }
    ctx.mt_waited_px[si] = avail;
    return true;
}

checkfree inline fn h264_mt_ensure_ref_rows(
    ctx:  H264FrameView&,
    dpb:  const H264DpbView&,
    slot: i32,
    gy:   i64,
    bh:   i64,
    mv_y: i32,
) -> bool {
    if ctx.mt_ctx_id < 0 { return true; }
    return h264_mt_ensure_ref_rows_slow(ctx, dpb, slot, gy, bh, mv_y);
}

checkfree inline fn h264_mt_sync_col_zero_slot(
    ctx:      H264FrameView&,
    col_slot: i32,
    cs:       i64,
    use_zero: bool,
) {
    guard cs >= 0 && cs < ctx.mt_pulled_col_mby.len else { return; }
    if ctx.mt_col_zero_active != use_zero {
        ctx.mt_pulled_col_mby[cs] = 0;
        ctx.mt_col_zero_active = use_zero;
        ctx.mt_col_zero_slot = if use_zero { col_slot } else { -1 };
    } else if use_zero && ctx.mt_col_zero_slot != col_slot {
        let prev_s: i64 = ctx.mt_col_zero_slot;
        if prev_s >= 0 && prev_s < ctx.mt_pulled_col_mby.len {
            ctx.mt_pulled_col_mby[prev_s] = 0;
        }
        ctx.mt_pulled_col_mby[cs] = 0;
        ctx.mt_col_zero_slot = col_slot;
    }
}

checkfree inline fn h264_mt_pull_col_mode(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    col_slot: i32,
    cs:       i64,
    col_buf:  i32,
    from_mby: i32,
    need_mby: i64,
    use_zero: bool,
) -> bool {
    guard cs >= 0 && cs < ctx.mt_ref_gen.len && cs < ctx.mt_pulled_col_mby.len else { return false; }
    if use_zero {
        let avail = ktv_h264_mt_pull_col_zero_rows(
            ctx.mt_ctx_id, col_buf, ctx.mt_ref_gen[cs], from_mby, need_mby as! i32, ctx.mt_col_zero, ctx.mb_w,
        );
        if avail < 0 { return false; }
        ctx.mt_pulled_col_mby[cs] = avail;
        return true;
    }
    let avail = ktv_h264_mt_pull_col_rows(
        ctx.mt_ctx_id, col_buf, ctx.mt_ref_gen[cs], from_mby, need_mby as! i32, ctx.mt_col_pull_i32[..],
    );
    if avail < 0 { return false; }
    h264_dpb_unpack_col_mvs_rows_view(dpb, col_slot, ctx.mt_col_pull_i32[..], from_mby, avail);
    ctx.mt_pulled_col_mby[cs] = avail;
    return true;
}

checkfree inline fn h264_mt_ensure_col_rows_mode(
    ctx:      H264FrameView&,
    dpb:      H264DpbView&,
    mb_y:     i64,
    use_zero: bool,
) -> bool {
    if ctx.mt_ctx_id < 0 || dpb.l1_len <= 0 || dpb.l1_list.len <= 0 {
        ctx.mt_col_zero_active = false;
        return true;
    }
    let col_slot = dpb.l1_list[0];
    let cs: i64 = col_slot;
    guard cs >= 0 && cs < 17 && cs < ctx.mt_ref_buf.len
        && cs < ctx.mt_ref_gen.len && cs < ctx.mt_pulled_col_mby.len else {
        ctx.mt_col_zero_active = false;
        return true;
    }
    let col_buf = ctx.mt_ref_buf[cs];
    if col_buf < 0 {
        ctx.mt_col_zero_active = false;
        return true;
    }
    h264_mt_sync_col_zero_slot(ctx, col_slot, cs, use_zero);
    let need_mby = min(mb_y + 1, ctx.mb_h);
    let from_mby = ctx.mt_pulled_col_mby[cs];
    if from_mby >= need_mby { return true; }
    return h264_mt_pull_col_mode(ctx, dpb, col_slot, cs, col_buf, from_mby, need_mby, use_zero);
}

checkfree inline fn h264_mt_ensure_col_rows(ctx: H264FrameView&, dpb: H264DpbView&, mb_y: i64) -> bool {
    return h264_mt_ensure_col_rows_mode(ctx, dpb, mb_y, false);
}

checkfree fn h264_mt_commit_col_range(
    ctx:     H264FrameView&,
    dpb_num: i64,
    mv_l1:   const H264Mv[:],
    have_l1: bool,
    c_to:    i64,
) {
    let c_from = ctx.mt_committed_col;
    guard c_from >= 0 && c_to > c_from && c_to <= ctx.mb_h else { return; }
    for ry in (c_from as! i64)..c_to {
        h264_dpb_pack_col_mvs_row(
            ctx.mt_col_i32[..], ctx.mv_grid[..], mv_l1, ctx.mb_deblock[..], ctx.mb_w, ry,
            ctx.mt_snap_uids[..], ctx.mt_snap_pocs[..], dpb_num, have_l1, ctx.mt_direct_8x8_inf,
        );
    }
    let c_to32 = c_to as! i32;
    let _rc = ktv_h264_mt_commit_col_rows(
        ctx.mt_ctx_id, ctx.mt_dst_buf, ctx.mt_buf_gen, ctx.mt_col_i32[..], c_from, c_to32, c_to32,
    );
    ctx.mt_committed_col = c_to32;
}

checkfree fn h264_mt_deblock_up_to(
    ctx:     H264FrameView&,
    mv_l1:   const H264Mv[:],
    have_l1: bool,
    limit:   i64,
) {
    let mb_w = ctx.mb_w;
    let mb_h = ctx.mb_h;
    guard mb_w > 0 && ctx.mb_deblock.len >= mb_w * mb_h else { return; }
    let end_r = min(limit, mb_h);
    while ctx.mt_deblocked_rows < end_r {
        let r = ctx.mt_deblocked_rows;
        let row0 = r * mb_w;
        let row1 = row0 + mb_w;
        let top0 = if r > 0 { row0 - mb_w } else { 0 };
        let top1 = top0 + mb_w;
        if row0 >= 0 && row0 <= row1 && row1 <= ctx.mb_deblock.len && top0 >= 0 && top0 <= top1
            && top1 <= ctx.mb_deblock.len {
            h264_deblock_mb_row(
                ctx.y[..], ctx.u[..], ctx.v[..], ctx.y_stride, ctx.c_stride, r, mb_w,
                ctx.mb_deblock[row0..row1], ctx.mb_deblock[top0..top1], ctx.mv_grid[..], mv_l1, have_l1,
                ctx.simd_on,
            );
        }
        ctx.mt_deblocked_rows = r + 1;
    }
}

checkfree fn h264_mt_commit_finished_row(
    ctx:      H264FrameView&,
    dpb:      const H264DpbView&,
    mv_l1:    const H264Mv[:],
    have_l1:  bool,
    done_mby: i64,
) {
    if ctx.mt_ctx_id < 0 || ctx.mt_dst_buf < 0 { return; }
    let mb_h = ctx.mb_h;
    let flush_now = (done_mby & 1) == 1 || done_mby + 1 >= mb_h;
    if ctx.mt_is_ref && flush_now && done_mby >= ctx.mt_committed_col && done_mby < mb_h {
        h264_mt_commit_col_range(ctx, dpb.num_slots, mv_l1, have_l1, done_mby + 1);
    }
    if done_mby < 1 { return; }
    h264_mt_deblock_up_to(ctx, mv_l1, have_l1, done_mby);
    if !ctx.mt_is_ref || !flush_now { return; }
    let ready_px = (ctx.mt_deblocked_rows * 16 - 4) as! i32;
    if ready_px > ctx.mt_committed_px {
        let _rr = ktv_h264_mt_commit_rows(
            ctx.mt_ctx_id, ctx.mt_dst_buf, ctx.mt_buf_gen, ctx.y[..], ctx.u[..], ctx.v[..],
            ctx.mt_committed_px, ready_px, ready_px,
        );
        ctx.mt_committed_px = ready_px;
    }
}

fn h264_dispatch_b_slice(
    dec: H264Decoder&,
    fv:  H264FrameView&,
    dv:  H264DpbView&,
    br:  H264BitReader&,
    sps: const H264Sps&,
    pps: const H264Pps&,
    sh:  const H264SliceHdr&,
    mbs: i64&,
) -> bool {
    let clear_n = if !dec.has_b_slice && sh.first_mb_in_slice > 0 { sh.first_mb_in_slice * 16 } else { 0 };
    h264_prepare_mv_l1_grid(dec, sps.mb_width * sps.mb_height * 16, clear_n);
    dec.has_b_slice = true;
    if pps.entropy_coding_mode {
        return h264_decode_cabac_b_slice(
            dec.cabac, fv, dv, br, dec.rbsp[..], pps, sh, dec.frame_poc, sps.direct_8x8_inf,
            dec.slice_id, dec.mv_l1_grid[..], mbs,
        );
    }
    return h264_decode_cavlc_b_slice(
        fv, dv, br, dec.rbsp[..], pps, sh, dec.frame_poc, sps.direct_8x8_inf,
        dec.slice_id, dec.mv_l1_grid[..], mbs,
    );
}

fn h264_dispatch_slice(
    dec: H264Decoder&,
    dpb: H264Dpb&,
    ctx: H264FrameCtx&,
    br:  H264BitReader&,
    sps: const H264Sps&,
    pps: const H264Pps&,
    sh:  const H264SliceHdr&,
) -> bool {
    if pps.entropy_coding_mode && !h264_prepare_cabac_slice(ctx, sh) { return false; }
    let need_planes = ctx.mt_ctx_id < 0 || !ctx.simd_on || (sh.has_explicit_weights && sh.slice_type == H264_SLICE_B);
    if need_planes && !h264_dpb_ensure_planes(dpb) { return false; }
    var fv = h264_make_frame_view(ctx);
    var dv = h264_make_dpb_view(dpb);
    var slice_mbs: i64 = 0;
    let slice_ok = if sh.slice_type == H264_SLICE_B {
        h264_dispatch_b_slice(dec, fv, dv, br, sps, pps, sh, slice_mbs)
    } else if pps.entropy_coding_mode {
        h264_decode_cabac_ip_slice(
            dec.cabac, fv, dv, br, dec.rbsp[..], pps, sh, dec.slice_id, slice_mbs,
        )
    } else {
        h264_decode_cavlc_slice(fv, dv, br, dec.rbsp[..], pps, sh, dec.slice_id, slice_mbs)
    };
    h264_sync_frame_view(ctx, fv);
    dec.mbs_done += slice_mbs;
    return slice_ok;
}

fn h264_fail_slice(dec: H264Decoder&, err: VideoError) -> VideoError {
    dec.in_frame = false;
    dec.mbs_done = 0;
    return err;
}

fn h264_decode_slice_nal(
    dec:      H264Decoder&,
    dpb:      H264Dpb&,
    ctx:      H264FrameCtx&,
    nri:      u8,
    nal_type: u8,
) -> VideoError {
    var br = H264BitReader { bit_pos: 0, stop_bit_pos: 0, overread: false };
    var sh = h264_empty_slice_hdr();
    if !h264_parse_slice_header(br, dec.rbsp[..], nri, nal_type, dec.sps_tbl[..], dec.pps_tbl[..], sh) {
        return h264_fail_slice(dec, VideoError.CorruptedBitstream);
    }

    let pid: i64 = sh.pps_id;
    guard pid >= 0 && pid < dec.pps_tbl.len else { return h264_fail_slice(dec, VideoError.InvalidHeader); }
    let pps_ref .= dec.pps_tbl[pid];
    let sid: i64 = pps_ref.sps_id;
    guard sid >= 0 && sid < dec.sps_tbl.len else { return h264_fail_slice(dec, VideoError.InvalidHeader); }
    let sps = dec.sps_tbl[sid];
    h264_resolve_pps_scaling(pps_ref, sps);
    let pps = pps_ref;

    if !dec.in_frame {
        let berr = h264_begin_picture(dec, dpb, ctx, sps, sh);
        if !ok(berr) { return h264_fail_slice(dec, berr); }
    }
    dec.last_sh = sh;
    if sh.slice_type == H264_SLICE_P {
        h264_dpb_build_l0(dpb, sps, sh);
    } else if sh.slice_type == H264_SLICE_B {
        h264_dpb_build_b_lists(dpb, sps, sh, dec.frame_poc);
    }

    dec.slice_id += 1;
    if !h264_dispatch_slice(dec, dpb, ctx, br, sps, pps, sh) {
        return h264_fail_slice(dec, VideoError.CorruptedBitstream);
    }
    return VideoError.Ok;
}

fn h264_decode_nal_unit(dec: H264Decoder&, dpb: H264Dpb&, ctx: H264FrameCtx&, nal: const u8[:]) -> VideoError {
    h264_ensure_tables(dec);
    let nri, nal_type = h264_unescape_rbsp(nal, dec.rbsp);
    if nal_type == H264_NAL_SPS { return h264_store_sps(dec); }
    if nal_type == H264_NAL_PPS { return h264_store_pps(dec); }
    if nal_type == H264_NAL_SEI || nal_type == H264_NAL_AUD || nal_type == 12 { return VideoError.Ok; }
    if nal_type == H264_NAL_SLICE || nal_type == H264_NAL_IDR_SLICE {
        return h264_decode_slice_nal(dec, dpb, ctx, nri, nal_type);
    }
    return VideoError.Ok;
}

fn h264_store_ps_nal(dec: H264Decoder&, nal: const u8[:]) -> VideoError {
    let _nri, nal_type = h264_unescape_rbsp(nal, dec.rbsp);
    if nal_type == H264_NAL_SPS { return h264_store_sps(dec); }
    if nal_type == H264_NAL_PPS { return h264_store_pps(dec); }
    return VideoError.Ok;
}

fn h264_parse_avcc_seq(dec: H264Decoder&, extra: const u8[:], pos: i64&, cnt: i64) -> VideoError {
    for _i in cnt {
        let p = pos;
        guard p >= 0 && p <= extra.len else { return VideoError.InvalidHeader; }
        let tail = extra[p..];
        guard tail.len >= 2 else { return VideoError.InvalidHeader; }
        let nlen = h264_read_be16(tail, 0);
        let rest = tail[2..];
        guard nlen > 0 && nlen <= rest.len else { return VideoError.InvalidHeader; }
        let err = h264_store_ps_nal(dec, rest[..nlen]);
        if !ok(err) { return err; }
        pos = p + 2 + nlen;
    }
    return VideoError.Ok;
}

fn h264_set_avcc_extradata(dec: H264Decoder&, extra: const u8[:]) -> VideoError {
    guard extra.len >= 7 else { return VideoError.InvalidHeader; }
    let len_m1: i32 = extra[4] & 3;
    dec.nal_len_size = len_m1 + 1;
    dec.avcc_mode = true;
    var pos: i64 = 6;
    let num_sps: i64 = extra[5] & 0x1F;
    let serr = h264_parse_avcc_seq(dec, extra, pos, num_sps);
    if !ok(serr) { return serr; }
    guard pos >= 0 && pos < extra.len else { return VideoError.InvalidHeader; }
    let num_pps: i64 = extra[pos];
    pos += 1;
    return h264_parse_avcc_seq(dec, extra, pos, num_pps);
}

checkfree inline fn h264_nal_slice(buf: const u8[:], start: i64, nlen: i64, ok_span: bool&) -> const u8[:] {
    guard start >= 0 && start <= buf.len else {
        ok_span = false;
        return buf[0..0];
    }
    let tail = buf[start..];
    guard nlen >= 0 && nlen <= tail.len else {
        ok_span = false;
        return buf[0..0];
    }
    ok_span = true;
    return tail[..nlen];
}

fn h264_step_ps_nal(dec: H264Decoder&, extra: const u8[:], pos: i64&, stop: bool&) -> VideoError {
    if pos >= extra.len {
        stop = true;
        return VideoError.Ok;
    }
    let prev_pos = pos;
    let start, nlen, has = h264_next_annexb_nal(extra, pos);
    if has {
        var ok_span = false;
        let nal = h264_nal_slice(extra, start, nlen, ok_span);
        if !ok_span {
            stop = true;
            return VideoError.InvalidHeader;
        }
        let err = h264_store_ps_nal(dec, nal);
        if !ok(err) {
            stop = true;
            return err;
        }
    }
    stop = pos <= prev_pos;
    return VideoError.Ok;
}

// Parses MP4 `avcC` decoder configuration or Annex-B parameter set NAL stream.
fn h264_set_extradata(dec: H264Decoder&, extra: const u8[:]) -> VideoError {
    h264_ensure_tables(dec);
    if extra.len == 0 { return VideoError.Ok; }
    if extra[0] == 1 && extra.len >= 7 { return h264_set_avcc_extradata(dec, extra); }

    dec.avcc_mode = false;
    var pos:  i64  = 0;
    var stop: bool = false;
    for _ in 0..extra.len {
        let err = h264_step_ps_nal(dec, extra, pos, stop);
        if !ok(err) { return err; }
        if stop { break; }
    }
    return VideoError.Ok;
}

fn h264_export_dpb_slot(dpb: H264Dpb&, slot: i32, out: VideoFrame&) -> VideoError {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots && s < dpb.slots.len else { return VideoError.InvalidDimensions; }
    let sl = dpb.slots[s];
    let ox = sl.crop_l * 2;
    let oy = sl.crop_t * 2;
    guard ox >= 0 && oy >= 0 && ox + sl.crop_w <= dpb.mb_w * 16 && oy + sl.crop_h <= dpb.mb_h * 16 else {
        return VideoError.InvalidDimensions;
    }
    let cs = color_space_from_mc(sl.matrix_coeffs);
    let cr = if sl.full_range { ColorRange.Full } else { ColorRange.Limited };
    let y_off = oy * dpb.y_stride + ox;
    let uv_off = sl.crop_t * dpb.c_stride + sl.crop_l;
    let err = export_planar_frame(
        out, sl.crop_w, sl.crop_h, PixelFormat.Yuv420p, cs, cr, sl.keyframe,
        h264_dpb_slot_y(dpb, slot), y_off, dpb.y_stride,
        h264_dpb_slot_u(dpb, slot), uv_off, dpb.c_stride,
        h264_dpb_slot_v(dpb, slot), uv_off,
    );
    if !ok(err) { return err; }
    out.color_primaries = sl.color_primaries;
    out.transfer_chars = sl.transfer_chars;
    h264_dpb_mark_output_done(dpb, slot);
    return VideoError.Ok;
}

fn h264_pop_output_frame(
    dec:       const H264Decoder&,
    dpb:       H264Dpb&,
    out:       VideoFrame&,
    got_frame: bool&,
    force_all: bool,
) -> VideoError {
    got_frame = false;
    if dec.defer_export { return VideoError.Ok; }
    let out_slot = h264_dpb_pick_output(dpb, dec.reorder_limit, force_all);
    if out_slot < 0 { return VideoError.Ok; }
    let err = h264_export_dpb_slot(dpb, out_slot, out);
    if !ok(err) { return err; }
    got_frame = true;
    return VideoError.Ok;
}

fn h264_flush_frame(dpb: H264Dpb&, out: VideoFrame&, got_frame: bool&) -> VideoError {
    got_frame = false;
    let out_slot = h264_dpb_pick_output(dpb, 0, true);
    if out_slot < 0 { return VideoError.Ok; }
    let err = h264_export_dpb_slot(dpb, out_slot, out);
    if !ok(err) { return err; }
    got_frame = true;
    return VideoError.Ok;
}

fn h264_try_direct_nonref_export(
    dec:       const H264Decoder&,
    dpb:       H264Dpb&,
    ctx:       const H264FrameCtx&,
    sps:       const H264Sps&,
    out:       VideoFrame&,
    got_frame: bool&,
) -> bool {
    if dec.defer_export || dec.last_sh.nal_ref_idc != 0 || dec.last_sh.is_idr { return false; }
    let best_slot, out_cnt, has_old_epoch = h264_dpb_best_output_slot(dpb, dpb.num_slots);
    if has_old_epoch || (out_cnt + 1) <= dec.reorder_limit { return false; }
    let bs: i64 = best_slot;
    if bs >= 0 {
        guard bs < dpb.slots.len else { return false; }
        if dec.frame_poc >= dpb.slots[bs].poc { return false; }
    }
    let ox = sps.crop_left * 2;
    let oy = sps.crop_top * 2;
    guard ox >= 0 && oy >= 0 && ox + sps.width <= ctx.mb_w * 16 && oy + sps.height <= ctx.mb_h * 16 else {
        return false;
    }
    let cs = color_space_from_mc(sps.matrix_coeffs);
    let cr = if sps.full_range { ColorRange.Full } else { ColorRange.Limited };
    let y_off = oy * ctx.y_stride + ox;
    let uv_off = sps.crop_top * ctx.c_stride + sps.crop_left;
    let err = export_planar_frame(
        out, sps.width, sps.height, PixelFormat.Yuv420p, cs, cr, false,
        ctx.y[..], y_off, ctx.y_stride,
        ctx.u[..], uv_off, ctx.c_stride,
        ctx.v[..], uv_off,
    );
    if !ok(err) { return false; }
    out.color_primaries = sps.color_primaries;
    out.transfer_chars = sps.transfer_chars;
    dpb.next_uid += 1;
    got_frame = true;
    return true;
}

fn h264_mt_finish_frame(dec: H264Decoder&, dpb: const H264Dpb&, ctx: H264FrameCtx&) {
    var fv = h264_make_frame_view(ctx);
    if fv.mt_is_ref && fv.mt_committed_col < fv.mb_h {
        h264_mt_commit_col_range(fv, dpb.num_slots, dec.mv_l1_grid[..], dec.has_b_slice, fv.mb_h);
    }
    h264_mt_deblock_up_to(fv, dec.mv_l1_grid[..], dec.has_b_slice, fv.mb_h);
    let fh = (fv.mb_h * 16) as! i32;
    if fv.mt_committed_px < fh {
        let _rr = ktv_h264_mt_commit_rows(
            fv.mt_ctx_id, fv.mt_dst_buf, fv.mt_buf_gen, fv.y, fv.u, fv.v,
            fv.mt_committed_px, fh, fh,
        );
        fv.mt_committed_px = fh;
    }
    h264_sync_frame_view(ctx, fv);
}

fn h264_finish_frame(
    dec:       H264Decoder&,
    dpb:       H264Dpb&,
    ctx:       H264FrameCtx&,
    out:       VideoFrame&,
    got_frame: bool&,
) -> VideoError {
    got_frame = false;
    if !dec.in_frame { return VideoError.NeedMoreInput; }
    dec.in_frame = false;

    let pid: i64 = dec.last_sh.pps_id;
    guard pid >= 0 && pid < dec.pps_tbl.len else { return VideoError.InvalidHeader; }
    let pps_ref .= dec.pps_tbl[pid];
    if !pps_ref.valid { return VideoError.InvalidHeader; }
    let sid: i64 = pps_ref.sps_id;
    guard sid >= 0 && sid < dec.sps_tbl.len else { return VideoError.InvalidHeader; }
    let sps = dec.sps_tbl[sid];
    if !sps.valid { return VideoError.InvalidHeader; }

    if ctx.mt_ctx_id >= 0 && ctx.mt_dst_buf >= 0 {
        h264_mt_finish_frame(dec, dpb, ctx);
        return VideoError.Ok;
    }

    if dec.has_b_slice {
        h264_deblock_frame_impl_ex(
            ctx.y[..], ctx.u[..], ctx.v[..],
            ctx.y_stride, ctx.c_stride, ctx.mb_w, ctx.mb_h,
            ctx.mb_deblock[..], ctx.mv_grid[..], dec.mv_l1_grid[..], true, ctx.simd_on,
        );
    } else {
        h264_deblock_frame_impl_ex(
            ctx.y[..], ctx.u[..], ctx.v[..],
            ctx.y_stride, ctx.c_stride, ctx.mb_w, ctx.mb_h,
            ctx.mb_deblock[..], ctx.mv_grid[..], H264_EMPTY_MV_ARR[0..0], false, ctx.simd_on,
        );
    }
    if h264_try_direct_nonref_export(dec, dpb, ctx, sps, out, got_frame) {
        return VideoError.Ok;
    }
    let _s = h264_dpb_store_frame_mb(
        dpb, sps, dec.last_sh, dec.frame_poc, true,
        ctx.y[..], ctx.u[..], ctx.v[..], ctx.mv_grid[..], dec.mv_l1_grid[..], dec.has_b_slice, ctx.mb_deblock[..],
    );
    if dec.defer_export { return VideoError.Ok; }
    return h264_pop_output_frame(dec, dpb, out, got_frame, false);
}

inline fn h264_next_pkt_nal(dec: const H264Decoder&, pkt: const u8[:], pos: i64&, start_out: i64&, nlen_out: i64&) -> bool {
    if dec.avcc_mode {
        let s, l, has = h264_next_avcc_nal(pkt, dec.nal_len_size, pos);
        start_out = s;
        nlen_out = l;
        return has;
    }
    let s, l, has = h264_next_annexb_nal(pkt, pos);
    start_out = s;
    nlen_out = l;
    return has;
}

fn h264_step_pkt_nal(
    dec:  H264Decoder&,
    dpb:  H264Dpb&,
    ctx:  H264FrameCtx&,
    pkt:  const u8[:],
    pos:  i64&,
    stop: bool&,
) -> VideoError {
    if pos >= pkt.len {
        stop = true;
        return VideoError.Ok;
    }
    let prev_pos = pos;
    var start: i64 = 0;
    var nlen:  i64 = 0;
    if h264_next_pkt_nal(dec, pkt, pos, start, nlen) {
        var ok_span = false;
        let nal = h264_nal_slice(pkt, start, nlen, ok_span);
        if !ok_span {
            stop = true;
            return VideoError.CorruptedBitstream;
        }
        let err = h264_decode_nal_unit(dec, dpb, ctx, nal);
        if !ok(err) {
            stop = true;
            return err;
        }
    }
    stop = pos <= prev_pos;
    return VideoError.Ok;
}

fn h264_decode_pkt_nals(
    dec: H264Decoder&,
    dpb: H264Dpb&,
    ctx: H264FrameCtx&,
    pkt: const u8[:],
) -> VideoError {
    h264_ensure_tables(dec);
    var pos:  i64  = 0;
    var stop: bool = false;
    for _ in 0..pkt.len {
        let err = h264_step_pkt_nal(dec, dpb, ctx, pkt, pos, stop);
        if !ok(err) { return err; }
        if stop { break; }
    }
    return VideoError.Ok;
}

// Decodes one H.264 access unit packet (Annex-B or AVCC depending on `dec.avcc_mode`).
fn h264_decode_packet(
    dec:       H264Decoder&,
    dpb:       H264Dpb&,
    ctx:       H264FrameCtx&,
    pkt:       const u8[:],
    out:       VideoFrame&,
    got_frame: bool&,
) -> VideoError {
    got_frame = false;
    let err = h264_decode_pkt_nals(dec, dpb, ctx, pkt);
    if !ok(err) { return err; }
    if dec.in_frame && dec.mbs_done >= ctx.mb_w * ctx.mb_h {
        return h264_finish_frame(dec, dpb, ctx, out, got_frame);
    }
    return VideoError.Ok;
}

checkfree fn h264_unescape_prefix(nal: const u8[:], rbsp: u8[:]) -> i64 {
    guard nal.len >= 1 && rbsp.len > 0 else { return 0; }
    let pay = nal[1..];
    var out:   i64 = 0;
    var i:     i64 = 0;
    var zeros: i32 = 0;
    for _ in 0..pay.len {
        if i >= pay.len || out >= rbsp.len { break; }
        let b = pay[i];
        i += 1;
        if zeros >= 2 && b == 3 {
            zeros = 0;
            continue;
        }
        rbsp[out] = b;
        out += 1;
        zeros = if b == 0 { zeros + 1 } else { 0 };
    }
    return out;
}

fn h264_peek_nal_step(
    dec:       const H264Decoder&,
    pkt:       const u8[:],
    pos:       i64&,
    slice_cnt: i64&,
    sl_start:  i64&,
    sl_len:    i64&,
) -> bool {
    var start: i64 = 0;
    var nlen:  i64 = 0;
    if !h264_next_pkt_nal(dec, pkt, pos, start, nlen) { return true; }
    var ok_span = false;
    let nal = h264_nal_slice(pkt, start, nlen, ok_span);
    guard ok_span && nal.len >= 2 else { return false; }
    let nt = nal[0] & 0x1F;
    if nt == H264_NAL_SPS || nt == H264_NAL_PPS || nt == H264_NAL_IDR_SLICE || nt == 10 || nt == 11 {
        return false;
    }
    if nt != H264_NAL_SLICE { return true; }
    if ((nal[0] >> 5) & 3) != 0 { return false; }
    slice_cnt += 1;
    sl_start = start;
    sl_len = nlen;
    return slice_cnt == 1;
}

fn h264_find_single_nonref_slice(
    dec:      const H264Decoder&,
    pkt:      const u8[:],
    sl_start: i64&,
    sl_len:   i64&,
) -> bool {
    var pos:       i64 = 0;
    var slice_cnt: i64 = 0;
    for _ in 0..pkt.len {
        if pos >= pkt.len { break; }
        let prev_pos = pos;
        if !h264_peek_nal_step(dec, pkt, pos, slice_cnt, sl_start, sl_len) { return false; }
        if pos <= prev_pos { break; }
    }
    return slice_cnt == 1;
}

fn h264_validate_peek_params(
    dec:     const H264Decoder&,
    dpb:     const H264Dpb&,
    sh:      const H264SliceHdr&,
    pps_out: H264Pps&,
    sps_out: H264Sps&,
) -> bool {
    let pid: i64 = sh.pps_id;
    guard pid >= 0 && pid < dec.pps_tbl.len else { return false; }
    pps_out = dec.pps_tbl[pid];
    if !pps_out.valid || pps_out.redundant_pic_cnt_present { return false; }
    let sid: i64 = pps_out.sps_id;
    guard sid >= 0 && sid < dec.sps_tbl.len else { return false; }
    sps_out = dec.sps_tbl[sid];
    if !sps_out.valid || sps_out.mb_width != dpb.mb_w || sps_out.mb_height != dpb.mb_h { return false; }
    let req_slots = clamp((sps_out.max_num_ref_frames as! i64) + 6, 6, H264_MAX_DPB_SLOTS);
    return dpb.num_slots >= req_slots;
}

// Peeks `pkt` without mutating `dec`/`dpb`. Returns true iff `pkt` is a single-slice non-reference B frame matching `dpb`.
fn h264_pkt_peek_nonref(
    dec:     const H264Decoder&,
    dpb:     const H264Dpb&,
    pkt:     const u8[:],
    sh_out:  H264SliceHdr&,
    pps_out: H264Pps&,
    sps_out: H264Sps&,
) -> bool {
    guard !dec.in_frame && dpb.num_slots > 0 && dpb.mb_w > 0 && dpb.mb_h > 0 && pkt.len > 0 else {
        return false;
    }
    var sl_start: i64 = 0;
    var sl_len:   i64 = 0;
    guard h264_find_single_nonref_slice(dec, pkt, sl_start, sl_len) else { return false; }
    var ok_sl = false;
    let sl_nal = h264_nal_slice(pkt, sl_start, sl_len, ok_sl);
    guard ok_sl && sl_nal.len >= 2 else { return false; }
    var rbsp_buf: u8[256] = [0; 256];
    let rlen = h264_unescape_prefix(sl_nal, rbsp_buf[..]);
    guard rlen > 0 else { return false; }
    var br = H264BitReader { bit_pos: 0, stop_bit_pos: 0, overread: false };
    let nri = (sl_nal[0] >> 5) & 3;
    let nt = sl_nal[0] & 0x1F;
    if !h264_parse_slice_header(br, rbsp_buf[0..rlen], nri, nt, dec.sps_tbl[..], dec.pps_tbl[..], sh_out) {
        return false;
    }
    if br.overread || sh_out.nal_ref_idc != 0 || sh_out.slice_type != H264_SLICE_B { return false; }
    return h264_validate_peek_params(dec, dpb, sh_out, pps_out, sps_out);
}

fn h264_telem_frame_type(dec: const H264Decoder&) -> CodecFrameType {
    if dec.frame_keyframe || dec.last_sh.slice_type == H264_SLICE_I { return CodecFrameType.Intra; }
    if dec.has_b_slice || dec.last_sh.slice_type == H264_SLICE_B { return CodecFrameType.BFrame; }
    if dec.last_sh.slice_type == H264_SLICE_P { return CodecFrameType.Inter; }
    return CodecFrameType.Unknown;
}

checkfree inline fn h264_telem_mb_mv(
    dec:  const H264Decoder&,
    ctx:  const H264FrameCtx&,
    mb_x: i64,
    mb_y: i64,
    mv_x: i16&,
    mv_y: i16&,
) {
    let b4 = (mb_y * 4) * (ctx.mb_w * 4) + mb_x * 4;
    if b4 >= 0 && b4 < ctx.mv_grid.len && ctx.mv_grid[b4].ref_idx >= 0 {
        mv_x = ctx.mv_grid[b4].x;
        mv_y = ctx.mv_grid[b4].y;
        return;
    }
    if dec.has_b_slice && b4 >= 0 && b4 < dec.mv_l1_grid.len && dec.mv_l1_grid[b4].ref_idx >= 0 {
        mv_x = dec.mv_l1_grid[b4].x;
        mv_y = dec.mv_l1_grid[b4].y;
        return;
    }
    mv_x = 0;
    mv_y = 0;
}

fn h264_capture_mb_cell(
    dec:   const H264Decoder&,
    ctx:   const H264FrameCtx&,
    mb_x:  i64,
    mb_y:  i64,
    telem: FrameTelemetry&,
) {
    let idx = mb_y * ctx.mb_w + mb_x;
    guard idx >= 0 && idx < ctx.mb_deblock.len && idx < ctx.mb_is_intra.len else { return; }
    let qp_i: i32 = ctx.mb_deblock[idx].qp_y;
    let qp = clamp(qp_i, 0, 51) as! u8;
    if ctx.mb_is_intra[idx] {
        telemetry_record_cell(telem, mb_x as! i32, mb_y as! i32, TELEM_MODE_INTRA, qp, 0, 0);
        return;
    }
    let is_skip = if idx < ctx.mb_skip.len {
        ctx.mb_skip[idx]
    } else {
        dec.last_sh.slice_type != H264_SLICE_I && ctx.mb_deblock[idx].cbf_4x4_mask == 0
    };
    let mode = if is_skip { TELEM_MODE_SKIP } else { TELEM_MODE_INTER };
    var mv_x: i16 = 0;
    var mv_y: i16 = 0;
    h264_telem_mb_mv(dec, ctx, mb_x, mb_y, mv_x, mv_y);
    telemetry_record_cell(telem, mb_x as! i32, mb_y as! i32, mode, qp, mv_x, mv_y);
}

fn h264_capture_telemetry(
    dec:         const H264Decoder&,
    ctx:         const H264FrameCtx&,
    coded_bytes: i64,
    telem:       FrameTelemetry&,
) {
    let w = (ctx.mb_w * 16) as! i32;
    let h = (ctx.mb_h * 16) as! i32;
    telemetry_reset_frame(telem, w, h, 16, coded_bytes, h264_telem_frame_type(dec));
    for mb_y in 0..ctx.mb_h {
        for mb_x in 0..ctx.mb_w {
            h264_capture_mb_cell(dec, ctx, mb_x, mb_y, telem);
        }
    }
    telemetry_finalize(telem);
}

// Decodes one H.264 access unit packet and populates `telem` when `telem.enabled` is true.
fn h264_decode_packet_with_telemetry(
    dec:       H264Decoder&,
    dpb:       H264Dpb&,
    ctx:       H264FrameCtx&,
    pkt:       const u8[:],
    out:       VideoFrame&,
    got_frame: bool&,
    telem:     FrameTelemetry&,
) -> VideoError {
    if !telem.enabled { return h264_decode_packet(dec, dpb, ctx, pkt, out, got_frame); }
    got_frame = false;
    let err = h264_decode_pkt_nals(dec, dpb, ctx, pkt);
    if !ok(err) { return err; }
    if dec.in_frame && dec.mbs_done >= ctx.mb_w * ctx.mb_h {
        let ferr = h264_finish_frame(dec, dpb, ctx, out, got_frame);
        if ok(ferr) { h264_capture_telemetry(dec, ctx, pkt.len, telem); }
        return ferr;
    }
    return VideoError.Ok;
}
