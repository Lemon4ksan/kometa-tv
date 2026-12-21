// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 frame decoding context, CAVLC residual reconstruction,
// and spatial/entropy neighbor queries.
namespace kometa_video;

extern fn ktv_h264_mt_abort_buf(
    id:     i64,
    buf_id: i32,
    gen:    i32,
) = "ktv_h264_mt_abort_buf";

extern fn ktv_h264_mt_commit_rows(
    id:       i64,
    buf_id:   i32,
    gen:      i32,
    src_y:    const u8[:],
    src_u:    const u8[:],
    src_v:    const u8[:],
    y_from:   i32,
    y_to:     i32,
    ready_px: i32,
) -> i32 = "ktv_h264_mt_commit_rows";

extern fn ktv_h264_mt_wait_rows(
    id:      i64,
    buf_id:  i32,
    gen:     i32,
    need_px: i32,
) -> i32 = "ktv_h264_mt_wait_rows";

extern fn ktv_h264_mt_pull_rows(
    id:      i64,
    buf_id:  i32,
    gen:     i32,
    from_px: i32,
    need_px: i32,
    dst_y:   u8[:],
    dst_u:   u8[:],
    dst_v:   u8[:],
) -> i32 = "ktv_h264_mt_pull_rows";

extern fn ktv_h264_mt_commit_col_rows(
    id:          i64,
    buf_id:      i32,
    gen:         i32,
    src_col_i32: const i32[:],
    mby_from:    i32,
    mby_to:      i32,
    ready_mby:   i32,
) -> i32 = "ktv_h264_mt_commit_col_rows";

extern fn ktv_h264_mt_pull_col_rows(
    id:          i64,
    buf_id:      i32,
    gen:         i32,
    from_mby:    i32,
    need_mby:    i32,
    dst_col_i32: i32[:],
) -> i32 = "ktv_h264_mt_pull_col_rows";

extern fn ktv_h264_mt_pull_col_zero_rows(
    id:       i64,
    buf_id:   i32,
    gen:      i32,
    from_mby: i32,
    need_mby: i32,
    dst_zero: u8[:],
    mb_w:     i64,
) -> i32 = "ktv_h264_mt_pull_col_zero_rows";

extern fn ktv_h264_mt_mc_yuv(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    mt_ctx_id: i64,
    slot:      i64,
    ref_buf:   i32,
    ref_gen:   i32,
    pool_y:    const u8[:],
    pool_u:    const u8[:],
    pool_v:    const u8[:],
    num_slots: i64,
    y_bytes:   i64,
    c_bytes:   i64,
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv_x:      i32,
    mv_y:      i32,
    w:         i64,
    h:         i64,
) = "ktv_h264_mt_mc_yuv";

extern fn ktv_h264_mt_mc_yuv_bipred(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_off:     i64,
    y_str:     i64,
    c_off:     i64,
    c_str:     i64,
    mt_ctx_id: i64,
    s0:        i64,
    rb0:       i32,
    rg0:       i32,
    s1:        i64,
    rb1:       i32,
    rg1:       i32,
    pool_y:    const u8[:],
    pool_u:    const u8[:],
    pool_v:    const u8[:],
    num_slots: i64,
    y_bytes:   i64,
    c_bytes:   i64,
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    gx4:       i64,
    gy4:       i64,
    mv0_x:     i32,
    mv0_y:     i32,
    mv1_x:     i32,
    mv1_y:     i32,
    w:         i64,
    h:         i64,
) = "ktv_h264_mt_mc_yuv_bipred";

extern fn ktv_h264_mt_mc_yuv_batch(
    dst_y:     u8[:],
    dst_u:     u8[:],
    dst_v:     u8[:],
    y_str:     i64,
    c_str:     i64,
    mt_ctx_id: i64,
    ref_bufs:  const i32[:],
    ref_gens:  const i32[:],
    pool_y:    const u8[:],
    pool_u:    const u8[:],
    pool_v:    const u8[:],
    num_slots: i64,
    y_bytes:   i64,
    c_bytes:   i64,
    ref_w:     i64,
    ref_h:     i64,
    ref_y_str: i64,
    ref_c_str: i64,
    parts:     const i32[:],
    n_parts:   i64,
) = "ktv_h264_mt_mc_yuv_batch";

const H264_EMPTY_MV_ARR: H264Mv[1] = [H264Mv {}];

root struct H264FrameCtx {
    mb_w:               i64                    = 0,
    mb_h:               i64                    = 0,
    y_stride:           i64                    = 0,
    c_stride:           i64                    = 0,
    y:                  u8[>..]                = [],
    u:                  u8[>..]                = [],
    v:                  u8[>..]                = [],
    mb_slice_id:        i32[>..]               = [],
    mb_is_intra:        bool[>..]              = [],
    mb_deblock:         H264MbDeblockInfo[>..] = [],
    i4_modes:           u8[>..]                = [],
    nz_y:               u8[>..]                = [],
    nz_cb:              u8[>..]                = [],
    nz_cr:              u8[>..]                = [],
    mv_grid:            H264Mv[>..]            = [],
    cabac_mb_w:         i64                    = 0,
    cabac_mb_h:         i64                    = 0,
    cabac_prepared:     bool                   = false,
    cabac_l1_ready:     bool                   = false,
    mb_skip:            bool[>..]              = [],
    mb_is_i4x4:         bool[>..]              = [],
    mb_is_i16:          bool[>..]              = [],
    mb_is_ipcm:         bool[>..]              = [],
    mb_is_b_dir:        bool[>..]              = [],
    mb_t8x8:            bool[>..]              = [],
    chroma_mode:        u8[>..]                = [],
    cbp_luma:           u8[>..]                = [],
    cbp_chroma:         u8[>..]                = [],
    cbf_luma_dc:        u8[>..]                = [],
    cbf_y:              u16[>..]               = [],
    cbf_cb_dc:          u8[>..]                = [],
    cbf_cr_dc:          u8[>..]                = [],
    cbf_cb_ac:          u8[>..]                = [],
    cbf_cr_ac:          u8[>..]                = [],
    cabac_mv_l0:        u64[>..]               = [],
    cabac_mv_l1:        u64[>..]               = [],
    prev_qp_delta_nz:   bool                   = false,
    b_p0y:              u8[256]                = [0; 256],
    b_p0u:              u8[64]                 = [0; 64],
    b_p0v:              u8[64]                 = [0; 64],
    b_p1y:              u8[256]                = [0; 256],
    b_p1u:              u8[64]                 = [0; 64],
    b_p1v:              u8[64]                 = [0; 64],
    simd_on:            bool                   = true,
    dq4_y_key:          i32                    = -1,
    dq4_y_pack:         i32[16]                = [0; 16],
    dq4_y_shift:        i32                    = 0,
    dq4_y_round:        i64                    = 0,
    dq4_cb_key:         i32                    = -1,
    dq4_cb_pack:        i32[16]                = [0; 16],
    dq4_cb_shift:       i32                    = 0,
    dq4_cb_round:       i64                    = 0,
    dq4_cr_key:         i32                    = -1,
    dq4_cr_pack:        i32[16]                = [0; 16],
    dq4_cr_shift:       i32                    = 0,
    dq4_cr_round:       i64                    = 0,
    dq8_y_key:          i32                    = -1,
    dq8_y_pack:         i32[64]                = [0; 64],
    dq8_y_shift:        i32                    = 0,
    dq8_y_round:        i64                    = 0,
    dirty_i4_modes:     bool                   = false,
    imp_w_poc:          i32                    = 0,
    imp_w_s0:           i32                    = -1,
    imp_w_s1:           i32                    = -1,
    imp_w0:             i32                    = 32,
    imp_w1:             i32                    = 32,
    b_batch_pack:       i32[80]                = [0; 80],
    mt_ctx_id:          i64                    = -1,
    mt_dst_buf:         i32                    = -1,
    mt_buf_gen:         i32                    = 0,
    mt_is_ref:          bool                   = false,
    mt_direct_8x8_inf:  bool                   = false,
    mt_deblocked_rows:  i64                    = 0,
    mt_committed_px:    i32                    = 0,
    mt_committed_col:   i32                    = 0,
    mt_ref_buf:         i32[17]                = [-1; 17],
    mt_ref_gen:         i32[17]                = [0; 17],
    mt_pulled_px:       i32[17]                = [0; 17],
    mt_waited_px:       i32[17]                = [0; 17],
    mt_pulled_col_mby:  i32[17]                = [0; 17],
    mt_snap_uids:       i32[17]                = [-1; 17],
    mt_snap_pocs:       i32[17]                = [0; 17],
    mt_col_i32:         i32[>..]               = [],
    mt_col_pull_i32:    i32[>..]               = [],
    mt_col_zero:        u8[>..]                = [],
    mt_col_zero_active: bool                   = false,
    mt_col_zero_slot:   i32                    = -1,
}

struct H264FrameView {
    mb_w:               i64,
    mb_h:               i64,
    y_stride:           i64,
    c_stride:           i64,
    y:                  u8[:],
    u:                  u8[:],
    v:                  u8[:],
    mb_slice_id:        i32[:],
    mb_is_intra:        bool[:],
    mb_deblock:         H264MbDeblockInfo[:],
    i4_modes:           u8[:],
    nz_y:               u8[:],
    nz_cb:              u8[:],
    nz_cr:              u8[:],
    mv_grid:            H264Mv[:],
    cabac_mb_w:         i64,
    cabac_mb_h:         i64,
    cabac_prepared:     bool,
    cabac_l1_ready:     bool,
    mb_skip:            bool[:],
    mb_is_i4x4:         bool[:],
    mb_is_i16:          bool[:],
    mb_is_ipcm:         bool[:],
    mb_is_b_dir:        bool[:],
    mb_t8x8:            bool[:],
    chroma_mode:        u8[:],
    cbp_luma:           u8[:],
    cbp_chroma:         u8[:],
    cbf_luma_dc:        u8[:],
    cbf_y:              u16[:],
    cbf_cb_dc:          u8[:],
    cbf_cr_dc:          u8[:],
    cbf_cb_ac:          u8[:],
    cbf_cr_ac:          u8[:],
    cabac_mv_l0:        u64[:],
    cabac_mv_l1:        u64[:],
    prev_qp_delta_nz:   bool,
    b_p0y:              u8[:],
    b_p0u:              u8[:],
    b_p0v:              u8[:],
    b_p1y:              u8[:],
    b_p1u:              u8[:],
    b_p1v:              u8[:],
    simd_on:            bool,
    dq4_y_key:          i32,
    dq4_y_pack:         i32[:],
    dq4_y_shift:        i32,
    dq4_y_round:        i64,
    dq4_cb_key:         i32,
    dq4_cb_pack:        i32[:],
    dq4_cb_shift:       i32,
    dq4_cb_round:       i64,
    dq4_cr_key:         i32,
    dq4_cr_pack:        i32[:],
    dq4_cr_shift:       i32,
    dq4_cr_round:       i64,
    dq8_y_key:          i32,
    dq8_y_pack:         i32[:],
    dq8_y_shift:        i32,
    dq8_y_round:        i64,
    dirty_i4_modes:     bool,
    imp_w_poc:          i32,
    imp_w_s0:           i32,
    imp_w_s1:           i32,
    imp_w0:             i32,
    imp_w1:             i32,
    b_batch_pack:       i32[:],
    mt_ctx_id:          i64,
    mt_dst_buf:         i32,
    mt_buf_gen:         i32,
    mt_is_ref:          bool,
    mt_direct_8x8_inf:  bool,
    mt_deblocked_rows:  i64,
    mt_committed_px:    i32,
    mt_committed_col:   i32,
    mt_ref_buf:         i32[:],
    mt_ref_gen:         i32[:],
    mt_pulled_px:       i32[:],
    mt_waited_px:       i32[:],
    mt_pulled_col_mby:  i32[:],
    mt_snap_uids:       i32[:],
    mt_snap_pocs:       i32[:],
    mt_col_i32:         i32[:],
    mt_col_pull_i32:    i32[:],
    mt_col_zero:        u8[:],
    mt_col_zero_active: bool,
    mt_col_zero_slot:   i32,
}

fn h264_make_frame_view(ctx: H264FrameCtx&) -> H264FrameView {
    return H264FrameView {
        mb_w:               ctx.mb_w,
        mb_h:               ctx.mb_h,
        y_stride:           ctx.y_stride,
        c_stride:           ctx.c_stride,
        y:                  ctx.y[..],
        u:                  ctx.u[..],
        v:                  ctx.v[..],
        mb_slice_id:        ctx.mb_slice_id[..],
        mb_is_intra:        ctx.mb_is_intra[..],
        mb_deblock:         ctx.mb_deblock[..],
        i4_modes:           ctx.i4_modes[..],
        nz_y:               ctx.nz_y[..],
        nz_cb:              ctx.nz_cb[..],
        nz_cr:              ctx.nz_cr[..],
        mv_grid:            ctx.mv_grid[..],
        cabac_mb_w:         ctx.cabac_mb_w,
        cabac_mb_h:         ctx.cabac_mb_h,
        cabac_prepared:     ctx.cabac_prepared,
        cabac_l1_ready:     ctx.cabac_l1_ready,
        mb_skip:            ctx.mb_skip[..],
        mb_is_i4x4:         ctx.mb_is_i4x4[..],
        mb_is_i16:          ctx.mb_is_i16[..],
        mb_is_ipcm:         ctx.mb_is_ipcm[..],
        mb_is_b_dir:        ctx.mb_is_b_dir[..],
        mb_t8x8:            ctx.mb_t8x8[..],
        chroma_mode:        ctx.chroma_mode[..],
        cbp_luma:           ctx.cbp_luma[..],
        cbp_chroma:         ctx.cbp_chroma[..],
        cbf_luma_dc:        ctx.cbf_luma_dc[..],
        cbf_y:              ctx.cbf_y[..],
        cbf_cb_dc:          ctx.cbf_cb_dc[..],
        cbf_cr_dc:          ctx.cbf_cr_dc[..],
        cbf_cb_ac:          ctx.cbf_cb_ac[..],
        cbf_cr_ac:          ctx.cbf_cr_ac[..],
        cabac_mv_l0:        ctx.cabac_mv_l0[..],
        cabac_mv_l1:        ctx.cabac_mv_l1[..],
        prev_qp_delta_nz:   ctx.prev_qp_delta_nz,
        b_p0y:              ctx.b_p0y[..],
        b_p0u:              ctx.b_p0u[..],
        b_p0v:              ctx.b_p0v[..],
        b_p1y:              ctx.b_p1y[..],
        b_p1u:              ctx.b_p1u[..],
        b_p1v:              ctx.b_p1v[..],
        simd_on:            ctx.simd_on,
        dq4_y_key:          ctx.dq4_y_key,
        dq4_y_pack:         ctx.dq4_y_pack[..],
        dq4_y_shift:        ctx.dq4_y_shift,
        dq4_y_round:        ctx.dq4_y_round,
        dq4_cb_key:         ctx.dq4_cb_key,
        dq4_cb_pack:        ctx.dq4_cb_pack[..],
        dq4_cb_shift:       ctx.dq4_cb_shift,
        dq4_cb_round:       ctx.dq4_cb_round,
        dq4_cr_key:         ctx.dq4_cr_key,
        dq4_cr_pack:        ctx.dq4_cr_pack[..],
        dq4_cr_shift:       ctx.dq4_cr_shift,
        dq4_cr_round:       ctx.dq4_cr_round,
        dq8_y_key:          ctx.dq8_y_key,
        dq8_y_pack:         ctx.dq8_y_pack[..],
        dq8_y_shift:        ctx.dq8_y_shift,
        dq8_y_round:        ctx.dq8_y_round,
        dirty_i4_modes:     ctx.dirty_i4_modes,
        imp_w_poc:          ctx.imp_w_poc,
        imp_w_s0:           ctx.imp_w_s0,
        imp_w_s1:           ctx.imp_w_s1,
        imp_w0:             ctx.imp_w0,
        imp_w1:             ctx.imp_w1,
        b_batch_pack:       ctx.b_batch_pack[..],
        mt_ctx_id:          ctx.mt_ctx_id,
        mt_dst_buf:         ctx.mt_dst_buf,
        mt_buf_gen:         ctx.mt_buf_gen,
        mt_is_ref:          ctx.mt_is_ref,
        mt_direct_8x8_inf:  ctx.mt_direct_8x8_inf,
        mt_deblocked_rows:  ctx.mt_deblocked_rows,
        mt_committed_px:    ctx.mt_committed_px,
        mt_committed_col:   ctx.mt_committed_col,
        mt_ref_buf:         ctx.mt_ref_buf[..],
        mt_ref_gen:         ctx.mt_ref_gen[..],
        mt_pulled_px:       ctx.mt_pulled_px[..],
        mt_waited_px:       ctx.mt_waited_px[..],
        mt_pulled_col_mby:  ctx.mt_pulled_col_mby[..],
        mt_snap_uids:       ctx.mt_snap_uids[..],
        mt_snap_pocs:       ctx.mt_snap_pocs[..],
        mt_col_i32:         ctx.mt_col_i32[..],
        mt_col_pull_i32:    ctx.mt_col_pull_i32[..],
        mt_col_zero:        ctx.mt_col_zero[..],
        mt_col_zero_active: ctx.mt_col_zero_active,
        mt_col_zero_slot:   ctx.mt_col_zero_slot,
    };
}

fn h264_sync_frame_view(ctx: H264FrameCtx&, v: const H264FrameView&) {
    ctx.prev_qp_delta_nz = v.prev_qp_delta_nz;
    ctx.dq4_y_key = v.dq4_y_key;
    ctx.dq4_y_shift = v.dq4_y_shift;
    ctx.dq4_y_round = v.dq4_y_round;
    ctx.dq4_cb_key = v.dq4_cb_key;
    ctx.dq4_cb_shift = v.dq4_cb_shift;
    ctx.dq4_cb_round = v.dq4_cb_round;
    ctx.dq4_cr_key = v.dq4_cr_key;
    ctx.dq4_cr_shift = v.dq4_cr_shift;
    ctx.dq4_cr_round = v.dq4_cr_round;
    ctx.dq8_y_key = v.dq8_y_key;
    ctx.dq8_y_shift = v.dq8_y_shift;
    ctx.dq8_y_round = v.dq8_y_round;
    ctx.dirty_i4_modes = v.dirty_i4_modes;
    ctx.imp_w_poc = v.imp_w_poc;
    ctx.imp_w_s0 = v.imp_w_s0;
    ctx.imp_w_s1 = v.imp_w_s1;
    ctx.imp_w0 = v.imp_w0;
    ctx.imp_w1 = v.imp_w1;
    ctx.mt_deblocked_rows = v.mt_deblocked_rows;
    ctx.mt_committed_px = v.mt_committed_px;
    ctx.mt_committed_col = v.mt_committed_col;
}

fn h264_ensure_buf<T>(buf: T[>..]&, len: i64, val: T) {
    guard len >= 0 else { return; }
    if buf.len == len { return; }
    codec_reset_buf(buf, len, val);
}

fn h264_frame_ctx_prepare(ctx: H264FrameCtx&, mb_w: i64, mb_h: i64) -> bool {
    guard mb_w > 0 && mb_h > 0 && mb_w <= 512 && mb_h <= 512 else { return false; }
    let n_mb = mb_w * mb_h;
    let y_str = mb_w * 16;
    let c_str = mb_w * 8;
    let y_sz = y_str * mb_h * 16;
    let c_sz = c_str * mb_h * 8;
    if ctx.mb_w != mb_w || ctx.mb_h != mb_h || ctx.y.len != y_sz || ctx.u.len != c_sz || ctx.v.len != c_sz {
        ctx.mb_w = mb_w;
        ctx.mb_h = mb_h;
        ctx.y_stride = y_str;
        ctx.c_stride = c_str;
        fill_plane(ctx.y, y_sz, 128);
        fill_plane(ctx.u, c_sz, 128);
        fill_plane(ctx.v, c_sz, 128);
    }
    ctx.cabac_prepared = false;
    ctx.cabac_l1_ready = false;
    ctx.simd_on = simd_enabled();
    ctx.dq4_y_key = -1;
    ctx.dq4_cb_key = -1;
    ctx.dq4_cr_key = -1;
    ctx.dq8_y_key = -1;
    ctx.imp_w_s0 = -1;
    ctx.mt_deblocked_rows = 0;
    ctx.mt_committed_px = 0;
    ctx.mt_committed_col = 0;
    ctx.mt_col_zero_active = false;
    ctx.mt_col_zero_slot = -1;
    if ctx.mt_ctx_id >= 0 && ctx.mt_dst_buf >= 0 {
        let col_len = n_mb * 64;
        h264_ensure_buf(ctx.mt_col_i32, col_len, 0);
        h264_ensure_buf(ctx.mt_col_pull_i32, col_len, 0);
        h264_ensure_buf(ctx.mt_col_zero, n_mb, 0);
    }
    codec_reset_buf(ctx.mb_slice_id, n_mb, -1);
    h264_ensure_buf(ctx.mb_is_intra, n_mb, false);
    h264_ensure_buf(ctx.mb_deblock, n_mb, H264MbDeblockInfo {});
    if ctx.i4_modes.len != n_mb * 16 {
        codec_reset_buf(ctx.i4_modes, n_mb * 16, 2);
        ctx.dirty_i4_modes = false;
    } else if ctx.dirty_i4_modes {
        fill(ctx.i4_modes[..], 2);
        ctx.dirty_i4_modes = false;
    }
    h264_ensure_buf(ctx.nz_y, n_mb * 16, 0);
    h264_ensure_buf(ctx.nz_cb, n_mb * 4, 0);
    h264_ensure_buf(ctx.nz_cr, n_mb * 4, 0);
    let need_mv = n_mb * 16;
    if ctx.mv_grid.len < need_mv {
        for _ in 0..(need_mv - ctx.mv_grid.len) { ctx.mv_grid.push(H264Mv {}); }
    }
    return true;
}

fn h264_read_te(br: H264BitReader&, rbsp: const u8[:], max_val: i32) -> i32 {
    if max_val <= 0 { return 0; }
    if max_val == 1 { return if h264_br_read_bit(br, rbsp) == 0 { 1 } else { 0 }; }
    return h264_br_read_ue(br, rbsp) as! i32;
}

fn h264_intra_mb_avail(
    ctx:               const H264FrameView&,
    mb_x:              i64,
    mb_y:              i64,
    cur_slice:         i32,
    constrained_intra: bool,
) -> bool {
    if mb_x < 0 || mb_x >= ctx.mb_w || mb_y < 0 || mb_y >= ctx.mb_h { return false; }
    let idx = mb_y * ctx.mb_w + mb_x;
    guard idx >= 0 && idx < ctx.mb_slice_id.len && idx < ctx.mb_is_intra.len else { return false; }
    if ctx.mb_slice_id[idx] != cur_slice { return false; }
    if constrained_intra && !ctx.mb_is_intra[idx] { return false; }
    return true;
}

checkfree inline fn h264_zero_luma_nz_block8x8(ctx: H264FrameView&, mb_x: i64, mb_y: i64, i8x8: i64) {
    guard i8x8 >= 0 && i8x8 < 4 && mb_x >= 0 && mb_y >= 0 && ctx.mb_w > 0 else { return; }
    let s4 = ctx.mb_w * 4;
    let x4 = mb_x * 4 + (i8x8 & 1) * 2;
    let y4 = mb_y * 4 + (i8x8 & 2);
    guard x4 >= 0 && x4 + 2 <= s4 else { return; }
    let r0 = y4 * s4 + x4;
    let e0 = r0 + 2;
    let r1 = r0 + s4;
    let e1 = r1 + 2;
    guard r0 >= 0 && r0 <= e0 && e0 <= ctx.nz_y.len && r1 >= 0 && r1 <= e1 && e1 <= ctx.nz_y.len else { return; }
    let s0 = ctx.nz_y[r0..e0];
    let s1 = ctx.nz_y[r1..e1];
    guard s0.len >= 2 && s1.len >= 2 else { return; }
    s0[0] = 0;
    s0[1] = 0;
    s1[0] = 0;
    s1[1] = 0;
}

fn h264_pred_i8x8_blk(
    ctx:      H264FrameView&,
    mb_x:     i64,
    mb_y:     i64,
    blk8:     i64,
    av_l_mb:  bool,
    av_t_mb:  bool,
    av_tl_mb: bool,
    av_tr_mb: bool,
) -> bool {
    guard blk8 >= 0 && blk8 < 4 else { return false; }
    let x8 = blk8 & 1;
    let y8 = blk8 >> 1;
    let av_t = y8 > 0 || av_t_mb;
    let av_l = x8 > 0 || av_l_mb;
    let av_tl = if blk8 == 0 { av_tl_mb } else if blk8 == 1 { av_t_mb } else if blk8 == 2 { av_l_mb } else { true };
    let av_tr = h264_intra8x8_avail_tr(blk8, av_t_mb, av_tr_mb);
    let s4 = ctx.mb_w * 4;
    let mode_idx = (mb_y * 4 + y8 * 2) * s4 + mb_x * 4 + x8 * 2;
    guard mode_idx >= 0 && mode_idx < ctx.i4_modes.len else { return false; }
    let mode: i32 = ctx.i4_modes[mode_idx];
    let off = (mb_y * 16 + y8 * 8) * ctx.y_stride + mb_x * 16 + x8 * 8;
    return h264_pred_intra8x8(ctx.y[..], off, ctx.y_stride, mode, av_t, av_l, av_tl, av_tr);
}

fn h264_apply_luma_4x4_res(
    ctx:      H264FrameView&,
    pps:      const H264Pps&,
    mb_x:     i64,
    mb_y:     i64,
    px:       i64,
    py:       i64,
    bx:       i64,
    by:       i64,
    qp_y:     i32,
    is_i16:   bool,
    is_intra: bool,
    dc_y_val: i32,
    tc:       i32,
    scan:     const i16[:],
    cbf_mask: u16&,
) {
    let pix_off = (mb_y * 16 + py) * ctx.y_stride + mb_x * 16 + px;
    if tc > 0 {
        cbf_mask = cbf_mask | (1 << ((by * 4 + bx) as! i32));
        var scaled: i32[16] = [0; 16];
        scaled[0] = dc_y_val;
        let ws = if is_intra { pps.weight_scale_4x4[0..16] } else { pps.weight_scale_4x4[48..64] };
        h264_dequant_4x4_ws(scan, scaled[..], qp_y, is_i16, ws);
        h264_idct4x4_add_inplace(ctx.y[..], pix_off, ctx.y_stride, scaled[..]);
    } else if is_i16 && dc_y_val != 0 {
        h264_idct4x4_dc_add_inplace(ctx.y[..], pix_off, ctx.y_stride, dc_y_val);
    }
}

fn h264_res_luma_block(
    ctx:       H264FrameView&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    blk_idx:   i64,
    qp_y:      i32,
    is_i16:    bool,
    is_intra:  bool,
    dc_y_val:  i32,
    cbf_mask:  u16&,
) -> bool {
    guard blk_idx >= 0 && blk_idx < 16 else { return false; }
    let px: i64 = H264_BLK4X4_X[blk_idx];
    let py: i64 = H264_BLK4X4_Y[blk_idx];
    let bx = px / 4;
    let by = py / 4;
    let nc = h264_cavlc_luma_nc(mb_x, mb_y, bx, by, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], ctx.nz_y[..]);

    var scan: i16[16] = [0; 16];
    var tc:   i32     = 0;
    let res_ok = if is_i16 {
        h264_read_cavlc_block(br, rbsp, nc, 15, scan[1..16], tc)
    } else {
        h264_read_cavlc_block(br, rbsp, nc, 16, scan[..], tc)
    };
    if !res_ok { return false; }

    let s4 = ctx.mb_w * 4;
    let nz_pos = (mb_y * 4 + by) * s4 + mb_x * 4 + bx;
    guard nz_pos >= 0 && nz_pos < ctx.nz_y.len else { return false; }
    ctx.nz_y[nz_pos] = tc as! u8;

    h264_apply_luma_4x4_res(ctx, pps, mb_x, mb_y, px, py, bx, by, qp_y, is_i16, is_intra, dc_y_val, tc, scan[..], cbf_mask);
    return true;
}

fn h264_res_luma_i16_dc_only(ctx: H264FrameView&, mb_x: i64, mb_y: i64, dc_raster: const i32[:]) {
    guard dc_raster.len >= 16 else { return; }
    for by in 4 {
        for bx in 4 {
            let off = (mb_y * 16 + by * 4) * ctx.y_stride + mb_x * 16 + bx * 4;
            h264_idct4x4_dc_add_inplace(ctx.y[..], off, ctx.y_stride, dc_raster[by * 4 + bx]);
        }
    }
}

fn h264_res_luma_8x8(
    ctx:       H264FrameView&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    b8:        i64,
    qp_y:      i32,
    is_i16:    bool,
    is_intra:  bool,
    dc_raster: const i32[:],
    cbf_mask:  u16&,
) -> bool {
    guard b8 >= 0 && b8 < 4 else { return false; }
    if is_i16 { guard dc_raster.len >= 16 else { return false; } }
    for k in 4 {
        let blk_idx = b8 * 4 + k;
        let bx: i64 = H264_BLK4X4_X[blk_idx] >> 2;
        let by: i64 = H264_BLK4X4_Y[blk_idx] >> 2;
        guard bx >= 0 && bx < 4 && by >= 0 && by < 4 else { return false; }
        let dcv = if is_i16 { dc_raster[by * 4 + bx] } else { 0 };
        if !h264_res_luma_block(ctx, br, rbsp, pps, cur_slice, mb_x, mb_y, blk_idx, qp_y, is_i16, is_intra, dcv, cbf_mask) {
            return false;
        }
    }
    return true;
}

fn h264_res_luma_t8x8_block(
    ctx:       H264FrameView&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    b8:        i64,
    qp_y:      i32,
    is_intra:  bool,
    cbf_mask:  u16&,
) -> bool {
    guard b8 >= 0 && b8 < 4 else { return false; }
    let s4 = ctx.mb_w * 4;
    var levels8: i16[64] = [0; 64];
    var any_nz = false;
    for sub in 4 {
        let blk_idx = b8 * 4 + sub;
        let bx: i64 = H264_BLK4X4_X[blk_idx] >> 2;
        let by: i64 = H264_BLK4X4_Y[blk_idx] >> 2;
        let nc = h264_cavlc_luma_nc(mb_x, mb_y, bx, by, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], ctx.nz_y[..]);
        var sub_scan: i16[16] = [0; 16];
        var tc:       i32     = 0;
        if !h264_read_cavlc_block(br, rbsp, nc, 16, sub_scan[..], tc) { return false; }
        let nz_pos = (mb_y * 4 + by) * s4 + mb_x * 4 + bx;
        guard nz_pos >= 0 && nz_pos < ctx.nz_y.len else { return false; }
        ctx.nz_y[nz_pos] = tc as! u8;
        if tc > 0 {
            any_nz = true;
            for k in 16 { levels8[k * 4 + sub] = sub_scan[k]; }
        }
    }
    if !any_nz { return true; }
    var scaled: i32[64] = [0; 64];
    let ws = if is_intra { pps.weight_scale_8x8[0..64] } else { pps.weight_scale_8x8[64..128] };
    h264_dequant_8x8(levels8[..], scaled[..], qp_y, ws);
    let x8: i64 = H264_BLK8X8_X[b8];
    let y8: i64 = H264_BLK8X8_Y[b8];
    let pix_off = (mb_y * 16 + y8) * ctx.y_stride + mb_x * 16 + x8;
    h264_idct8x8_add_inplace(ctx.y[..], pix_off, ctx.y_stride, scaled[..]);
    let r_shift = ((b8 >> 1) * 8 + (b8 & 1) * 2) as! u32;
    cbf_mask = cbf_mask | ((0x0033 << r_shift) as! u16);
    return true;
}

fn h264_res_luma_t8x8(
    ctx:       H264FrameView&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    qp_y:      i32,
    cbp_luma:  i32,
    is_intra:  bool,
    cbf_mask:  u16&,
) -> bool {
    for b8 in 4 {
        if (cbp_luma & (1 << (b8 as! i32))) == 0 {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, b8);
        } else if !h264_res_luma_t8x8_block(ctx, br, rbsp, pps, cur_slice, mb_x, mb_y, b8, qp_y, is_intra, cbf_mask) {
            return false;
        }
    }
    return true;
}

fn h264_res_luma(
    ctx:       H264FrameView&,
    br:        H264BitReader&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    cur_slice: i32,
    mb_x:      i64,
    mb_y:      i64,
    qp_y:      i32,
    cbp_luma:  i32,
    is_intra:  bool,
    is_i16:    bool,
    is_t8x8:   bool,
    cbf_mask:  u16&,
) -> bool {
    if is_t8x8 {
        return h264_res_luma_t8x8(ctx, br, rbsp, pps, cur_slice, mb_x, mb_y, qp_y, cbp_luma, is_intra, cbf_mask);
    }
    var dc_raster: i32[16] = [0; 16];
    if is_i16 {
        let nc0 = h264_cavlc_luma_nc(mb_x, mb_y, 0, 0, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], ctx.nz_y[..]);
        var dc_scan: i16[16] = [0; 16];
        var dc_tc:   i32     = 0;
        if !h264_read_cavlc_block(br, rbsp, nc0, 16, dc_scan[..], dc_tc) { return false; }
        if dc_tc > 0 { h264_hadamard4x4_dc_ws(dc_scan[..], dc_raster[..], qp_y, pps.weight_scale_4x4[0]); }
    }

    for b8 in 4 {
        if (cbp_luma & (1 << (b8 as! i32))) == 0 {
            h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, b8);
        } else if !h264_res_luma_8x8(ctx, br, rbsp, pps, cur_slice, mb_x, mb_y, b8, qp_y, is_i16, is_intra, dc_raster[..], cbf_mask) {
            return false;
        }
    }
    if is_i16 && cbp_luma == 0 { h264_res_luma_i16_dc_only(ctx, mb_x, mb_y, dc_raster[..]); }
    return true;
}

fn h264_chroma_dc_only(
    plane:   u8[:],
    mb_x:    i64,
    mb_y:    i64,
    c_str:   i64,
    dc_vals: const i32[:],
) {
    guard dc_vals.len >= 4 else { return; }
    for k in 4 {
        let bx = k & 1;
        let by = k >> 1;
        let off = (mb_y * 8 + by * 4) * c_str + mb_x * 8 + bx * 4;
        h264_idct4x4_dc_add_inplace(plane, off, c_str, dc_vals[k]);
    }
}

fn h264_res_chroma_ac_plane(
    plane:       u8[:],
    nz_grid:     u8[:],
    c_str:       i64,
    mb_w:        i64,
    cur_slice:   i32,
    mb_slice_id: const i32[:],
    br:          H264BitReader&,
    rbsp:        const u8[:],
    ws:          const u8[:],
    mb_x:        i64,
    mb_y:        i64,
    qp_c:        i32,
    dc_vals:     const i32[:],
) -> bool {
    guard dc_vals.len >= 4 else { return false; }
    let s2 = mb_w * 2;
    for k in 4 {
        let bx = k & 1;
        let by = k >> 1;
        let nc = h264_cavlc_chroma_ac_nc(mb_x, mb_y, bx, by, mb_w, cur_slice, mb_slice_id, nz_grid);
        var scan: i16[16] = [0; 16];
        var tc:   i32     = 0;
        if !h264_read_cavlc_block(br, rbsp, nc, 15, scan[1..16], tc) { return false; }

        let nz_pos = (mb_y * 2 + by) * s2 + mb_x * 2 + bx;
        guard nz_pos >= 0 && nz_pos < nz_grid.len else { return false; }
        nz_grid[nz_pos] = tc as! u8;

        let off = (mb_y * 8 + by * 4) * c_str + mb_x * 8 + bx * 4;
        if tc > 0 {
            var scaled: i32[16] = [0; 16];
            scaled[0] = dc_vals[k];
            h264_dequant_4x4_ws(scan[..], scaled[..], qp_c, true, ws);
            h264_idct4x4_add_inplace(plane, off, c_str, scaled[..]);
        } else if dc_vals[k] != 0 {
            h264_idct4x4_dc_add_inplace(plane, off, c_str, dc_vals[k]);
        }
    }
    return true;
}

fn h264_zero_chroma_nz(ctx: H264FrameView&, mb_x: i64, mb_y: i64) {
    let s2 = ctx.mb_w * 2;
    for k in 4 {
        let p = (mb_y * 2 + (k >> 1)) * s2 + mb_x * 2 + (k & 1);
        if p >= 0 && p < ctx.nz_cb.len { ctx.nz_cb[p] = 0; }
        if p >= 0 && p < ctx.nz_cr.len { ctx.nz_cr[p] = 0; }
    }
}

fn h264_res_chroma(
    ctx:        H264FrameView&,
    br:         H264BitReader&,
    rbsp:       const u8[:],
    pps:        const H264Pps&,
    cur_slice:  i32,
    mb_x:       i64,
    mb_y:       i64,
    qp_cb:      i32,
    qp_cr:      i32,
    cbp_chroma: i32,
    is_intra:   bool,
) -> bool {
    if cbp_chroma == 0 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        return true;
    }

    var dc_cb_scan: i16[4] = [0; 4];
    var dc_cr_scan: i16[4] = [0; 4];
    var tc_cb:      i32    = 0;
    var tc_cr:      i32    = 0;
    if !h264_read_cavlc_block(br, rbsp, -1, 4, dc_cb_scan[..], tc_cb) { return false; }
    if !h264_read_cavlc_block(br, rbsp, -1, 4, dc_cr_scan[..], tc_cr) { return false; }

    let ws_cb = if is_intra { pps.weight_scale_4x4[16..32] } else { pps.weight_scale_4x4[64..80] };
    let ws_cr = if is_intra { pps.weight_scale_4x4[32..48] } else { pps.weight_scale_4x4[80..96] };
    guard ws_cb.len >= 1 && ws_cr.len >= 1 else { return false; }
    var dc_cb: i32[4] = [0; 4];
    var dc_cr: i32[4] = [0; 4];
    if tc_cb > 0 { h264_hadamard2x2_dc_ws(dc_cb_scan[..], dc_cb[..], qp_cb, ws_cb[0]); }
    if tc_cr > 0 { h264_hadamard2x2_dc_ws(dc_cr_scan[..], dc_cr[..], qp_cr, ws_cr[0]); }

    if cbp_chroma == 1 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        h264_chroma_dc_only(ctx.u[..], mb_x, mb_y, ctx.c_stride, dc_cb[..]);
        h264_chroma_dc_only(ctx.v[..], mb_x, mb_y, ctx.c_stride, dc_cr[..]);
        return true;
    }
    if !h264_res_chroma_ac_plane(ctx.u[..], ctx.nz_cb[..], ctx.c_stride, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], br, rbsp, ws_cb, mb_x, mb_y, qp_cb, dc_cb[..]) {
        return false;
    }
    return h264_res_chroma_ac_plane(ctx.v[..], ctx.nz_cr[..], ctx.c_stride, ctx.mb_w, cur_slice, ctx.mb_slice_id[..], br, rbsp, ws_cr, mb_x, mb_y, qp_cr, dc_cr[..]);
}
