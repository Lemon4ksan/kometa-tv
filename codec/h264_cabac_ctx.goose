// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 CABAC neighbor derivation (Section 9.3.3.1) and residual decoding.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

const H264_XY_TO_Z4: i64[16] = [0, 1, 4, 5, 2, 3, 6, 7, 8, 9, 12, 13, 10, 11, 14, 15];

fn h264_cabac_ctx_prepare_l1(ctx: H264FrameCtx&, mb_w: i64, mb_h: i64) -> bool {
    guard mb_w > 0 && mb_h > 0 && mb_w <= 512 && mb_h <= 512 else { return false; }
    let n_mb = mb_w * mb_h;
    let n_4x4 = n_mb * 16;
    h264_ensure_buf(ctx.mb_is_b_dir, n_mb, false);
    h264_ensure_buf(ctx.cabac_mv_l1, n_4x4, 0);
    ctx.cabac_l1_ready = true;
    return true;
}

fn h264_cabac_ctx_prepare_ex(ctx: H264FrameCtx&, mb_w: i64, mb_h: i64, need_l1: bool) -> bool {
    guard mb_w > 0 && mb_h > 0 && mb_w <= 512 && mb_h <= 512 else { return false; }
    let n_mb = mb_w * mb_h;
    let n_4x4 = n_mb * 16;
    ctx.cabac_mb_w = mb_w;
    ctx.cabac_mb_h = mb_h;
    ctx.cabac_prepared = true;
    ctx.prev_qp_delta_nz = false;

    h264_ensure_buf(ctx.mb_skip, n_mb, false);
    h264_ensure_buf(ctx.mb_is_i4x4, n_mb, false);
    h264_ensure_buf(ctx.mb_is_i16, n_mb, false);
    h264_ensure_buf(ctx.mb_is_ipcm, n_mb, false);
    h264_ensure_buf(ctx.mb_t8x8, n_mb, false);
    h264_ensure_buf(ctx.chroma_mode, n_mb, 0);
    h264_ensure_buf(ctx.cbp_luma, n_mb, 0);
    h264_ensure_buf(ctx.cbp_chroma, n_mb, 0);
    h264_ensure_buf(ctx.cbf_luma_dc, n_mb, 0);
    h264_ensure_buf(ctx.cbf_y, n_mb, 0);
    h264_ensure_buf(ctx.cbf_cb_dc, n_mb, 0);
    h264_ensure_buf(ctx.cbf_cr_dc, n_mb, 0);
    h264_ensure_buf(ctx.cbf_cb_ac, n_mb, 0);
    h264_ensure_buf(ctx.cbf_cr_ac, n_mb, 0);

    h264_ensure_buf(ctx.cabac_mv_l0, n_4x4, 0);
    if need_l1 { return h264_cabac_ctx_prepare_l1(ctx, mb_w, mb_h); }
    return true;
}

fn h264_cabac_ensure_slice_ctx(ctx: H264FrameCtx&, mb_addr: i64, need_l1: bool) -> bool {
    ctx.prev_qp_delta_nz = false;
    if mb_addr == 0 || !ctx.cabac_prepared || ctx.cabac_mb_w != ctx.mb_w || ctx.cabac_mb_h != ctx.mb_h {
        return h264_cabac_ctx_prepare_ex(ctx, ctx.mb_w, ctx.mb_h, need_l1);
    }
    if need_l1 && (!ctx.cabac_l1_ready || ctx.cabac_mv_l1.len != ctx.mb_w * ctx.mb_h * 16) {
        return h264_cabac_ctx_prepare_l1(ctx, ctx.mb_w, ctx.mb_h);
    }
    return true;
}

checkfree inline fn h264_cabac_mb_idx_if_avail(
    ctx:      const H264FrameView&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
) -> i64 {
    if mb_x < 0 || mb_x >= ctx.mb_w || mb_y < 0 || mb_y >= ctx.mb_h { return -1; }
    let idx = mb_y * ctx.mb_w + mb_x;
    guard idx >= 0 && idx < ctx.mb_slice_id.len else { return -1; }
    return if ctx.mb_slice_id[idx] == slice_id { idx } else { -1 };
}

checkfree inline fn h264_cabac_cond_not_skip(ctx: const H264FrameView&, nb: i64) -> i64 {
    if nb < 0 || nb >= ctx.mb_skip.len { return 0; }
    return if ctx.mb_skip[nb] { 0 } else { 1 };
}

checkfree inline fn h264_cabac_cond_mb_type_i(ctx: const H264FrameView&, nb: i64) -> i64 {
    if nb < 0 || nb >= ctx.mb_is_i4x4.len { return 0; }
    return if ctx.mb_is_i4x4[nb] { 0 } else { 1 };
}

checkfree inline fn h264_cabac_cond_mb_type_b(ctx: const H264FrameView&, nb: i64) -> i64 {
    if nb < 0 || nb >= ctx.mb_skip.len || nb >= ctx.mb_is_b_dir.len { return 0; }
    return if ctx.mb_skip[nb] || ctx.mb_is_b_dir[nb] { 0 } else { 1 };
}

checkfree inline fn h264_cabac_cond_t8x8(ctx: const H264FrameView&, nb: i64) -> i64 {
    if nb < 0 || nb >= ctx.mb_t8x8.len { return 0; }
    return if ctx.mb_t8x8[nb] { 1 } else { 0 };
}

fn h264_cabac_cond_chroma(ctx: const H264FrameView&, nb: i64) -> i64 {
    if nb < 0 || nb >= ctx.mb_is_intra.len || nb >= ctx.mb_is_ipcm.len || nb >= ctx.chroma_mode.len { return 0; }
    if !ctx.mb_is_intra[nb] || ctx.mb_is_ipcm[nb] { return 0; }
    return if ctx.chroma_mode[nb] != 0 { 1 } else { 0 };
}

checkfree inline fn h264_cabac_cbp_luma_cond(
    ctx:      const H264FrameView&,
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
    i8x:      i64,
    i8y:      i64,
    cur_cbp:  i32,
) -> i64 {
    if i8x >= 0 && i8y >= 0 {
        let bit = (i8y * 2 + i8x) as! u32;
        return if ((cur_cbp >> bit) & 1) != 0 { 0 } else { 1 };
    }
    let nx = if i8x < 0 { mb_x - 1 } else { mb_x };
    let ny = if i8y < 0 { mb_y - 1 } else { mb_y };
    let nb = h264_cabac_mb_idx_if_avail(ctx, nx, ny, slice_id);
    guard nb >= 0 && nb < ctx.mb_is_ipcm.len && nb < ctx.mb_skip.len && nb < ctx.cbp_luma.len else { return 0; }
    if ctx.mb_is_ipcm[nb] { return 0; }
    if ctx.mb_skip[nb] { return 1; }
    let nbx = i8x & 1;
    let nby = i8y & 1;
    let bit = (nby * 2 + nbx) as! u32;
    let cbp_n: i32 = ctx.cbp_luma[nb];
    return if ((cbp_n >> bit) & 1) != 0 { 0 } else { 1 };
}

checkfree inline fn h264_cabac_cbp_chroma_cond(ctx: const H264FrameView&, nb: i64, bin_idx: i32) -> i64 {
    guard nb >= 0 && nb < ctx.mb_is_ipcm.len && nb < ctx.mb_skip.len && nb < ctx.cbp_chroma.len else { return 0; }
    if ctx.mb_is_ipcm[nb] { return 1; }
    if ctx.mb_skip[nb] { return 0; }
    let cc_n: i32 = ctx.cbp_chroma[nb];
    if bin_idx == 0 { return if cc_n != 0 { 1 } else { 0 }; }
    return if cc_n == 2 { 1 } else { 0 };
}

// Decodes CABAC coded_block_pattern packed as `luma | (chroma << 4)` (0..47) to avoid multi-return noinline.
fn h264_cabac_dec_cbp(
    c:        H264Cabac&,
    ctx:      const H264FrameView&,
    rbsp:     const u8[:],
    mb_x:     i64,
    mb_y:     i64,
    slice_id: i32,
) -> i32 {
    let ctx_arr = c.ctx[..];
    guard ctx_arr.len >= 436 else { return 0; }
    var range = c.range;
    var off_s = h264_cabac_pack_sent(c.offset, c.bits_left, c.overread);
    var byte_pos = c.byte_pos;
    var luma: i32 = 0;
    const for <B8> in [0, 1, 2, 3] {
        let i8x = B8 & 1;
        let i8y = B8 >> 1;
        let ca = h264_cabac_cbp_luma_cond(ctx, mb_x, mb_y, slice_id, i8x - 1, i8y, luma);
        let cb = h264_cabac_cbp_luma_cond(ctx, mb_x, mb_y, slice_id, i8x, i8y - 1, luma);
        let bit = h264_cabac_dec_bin_bp(ctx_arr, range, off_s, byte_pos, rbsp, 73 + ca + 2 * cb);
        if bit != 0 { luma |= 1 << B8; }
    }

    let n_a = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let n_b = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    var ch: i32 = 0;
    let c0a = h264_cabac_cbp_chroma_cond(ctx, n_a, 0);
    let c0b = h264_cabac_cbp_chroma_cond(ctx, n_b, 0);
    if h264_cabac_dec_bin_bp(ctx_arr, range, off_s, byte_pos, rbsp, 77 + c0a + 2 * c0b) != 0 {
        let c1a = h264_cabac_cbp_chroma_cond(ctx, n_a, 1);
        let c1b = h264_cabac_cbp_chroma_cond(ctx, n_b, 1);
        ch = 1 + h264_cabac_dec_bin_bp(ctx_arr, range, off_s, byte_pos, rbsp, 81 + c1a + 2 * c1b);
    }
    c.range = range;
    c.byte_pos = byte_pos;
    h264_cabac_unpack_sent(off_s, c.offset, c.bits_left, c.overread);
    return luma | (ch << 4);
}

checkfree inline fn h264_u16_bit(v: u16, bit: i64) -> i64 {
    let shifted: u16 = (v >> (bit as! u32)) & 1;
    return shifted;
}

checkfree inline fn h264_cabac_cbf_chroma_dc_cond(ctx: const H264FrameView&, nb: i64, is_cr: bool) -> i64 {
    guard nb >= 0 && nb < ctx.mb_skip.len && nb < ctx.cbp_chroma.len && nb < ctx.cbf_cr_dc.len && nb < ctx.cbf_cb_dc.len
        else {
        return 0;
    }
    if ctx.mb_skip[nb] || ctx.cbp_chroma[nb] == 0 { return 0; }
    let v: u8 = if is_cr { ctx.cbf_cr_dc[nb] } else { ctx.cbf_cb_dc[nb] };
    return v;
}

checkfree inline fn h264_cabac_cbf_dc_cond(ctx: const H264FrameView&, nb: i64, cur_intra: bool, cat: i64, is_cr: bool) -> i64 {
    if nb < 0 { return if cur_intra { 1 } else { 0 }; }
    guard nb < ctx.mb_is_ipcm.len else { return 0; }
    if ctx.mb_is_ipcm[nb] { return 1; }
    if cat == 0 {
        guard nb < ctx.mb_is_i16.len && nb < ctx.cbf_luma_dc.len else { return 0; }
        let dc: i64 = ctx.cbf_luma_dc[nb];
        return if ctx.mb_is_i16[nb] { dc } else { 0 };
    }
    return h264_cabac_cbf_chroma_dc_cond(ctx, nb, is_cr);
}

checkfree inline fn h264_cabac_cbf_luma_nb(ctx: const H264FrameView&, nb: i64, bx: i64, by: i64, cur_intra: bool) -> i64 {
    if nb < 0 { return if cur_intra { 1 } else { 0 }; }
    guard nb < ctx.mb_is_ipcm.len && nb < ctx.mb_skip.len && nb < ctx.cbp_luma.len && nb < ctx.cbf_y.len else {
        return 0;
    }
    if ctx.mb_is_ipcm[nb] { return 1; }
    let zi = (by & 3) * 4 + (bx & 3);
    guard zi >= 0 && zi < 16 else { return 0; }
    let z = H264_XY_TO_Z4[zi];
    let cbp_luma: i32 = ctx.cbp_luma[nb];
    let cbp_bit = (cbp_luma >> ((z >> 2) as! u32)) & 1;
    if ctx.mb_skip[nb] || cbp_bit == 0 { return 0; }
    return h264_u16_bit(ctx.cbf_y[nb], z);
}

checkfree inline fn h264_cabac_cbf_luma_cond(
    ctx:       const H264FrameView&,
    mb_x:      i64,
    mb_y:      i64,
    slice_id:  i32,
    bx:        i64,
    by:        i64,
    cur_intra: bool,
    cur_cbf:   u16,
) -> i64 {
    if bx >= 0 && by >= 0 {
        let zi = by * 4 + bx;
        guard zi >= 0 && zi < 16 else { return 0; }
        return h264_u16_bit(cur_cbf, H264_XY_TO_Z4[zi]);
    }
    let nx = if bx < 0 { mb_x - 1 } else { mb_x };
    let ny = if by < 0 { mb_y - 1 } else { mb_y };
    let nb = h264_cabac_mb_idx_if_avail(ctx, nx, ny, slice_id);
    return h264_cabac_cbf_luma_nb(ctx, nb, bx, by, cur_intra);
}

checkfree inline fn h264_cabac_cbf_chroma_ac_nb(
    ctx:       const H264FrameView&,
    nb:        i64,
    cx:        i64,
    cy:        i64,
    is_cr:     bool,
    cur_intra: bool,
) -> i64 {
    if nb < 0 { return if cur_intra { 1 } else { 0 }; }
    guard nb < ctx.mb_is_ipcm.len && nb < ctx.mb_skip.len && nb < ctx.cbp_chroma.len && nb < ctx.cbf_cr_ac.len
        && nb < ctx.cbf_cb_ac.len else {
        return 0;
    }
    if ctx.mb_is_ipcm[nb] { return 1; }
    if ctx.mb_skip[nb] || ctx.cbp_chroma[nb] != 2 { return 0; }
    let k = ((cy & 1) * 2) + (cx & 1);
    let m: u16 = if is_cr { ctx.cbf_cr_ac[nb] } else { ctx.cbf_cb_ac[nb] };
    return h264_u16_bit(m, k);
}

checkfree inline fn h264_cabac_cbf_chroma_ac_cond(
    ctx:       const H264FrameView&,
    mb_x:      i64,
    mb_y:      i64,
    slice_id:  i32,
    cx:        i64,
    cy:        i64,
    is_cr:     bool,
    cur_intra: bool,
    cur_mask:  u8,
) -> i64 {
    if cx >= 0 && cy >= 0 {
        return h264_u16_bit(cur_mask, cy * 2 + cx);
    }
    let nx = if cx < 0 { mb_x - 1 } else { mb_x };
    let ny = if cy < 0 { mb_y - 1 } else { mb_y };
    let nb = h264_cabac_mb_idx_if_avail(ctx, nx, ny, slice_id);
    return h264_cabac_cbf_chroma_ac_nb(ctx, nb, cx, cy, is_cr, cur_intra);
}

checkfree inline fn h264_cabac_clip_i32(v: i32, lo: i32, hi: i32) -> i32 {
    return if v < lo { lo } else if v > hi { hi } else { v };
}

checkfree inline fn h264_cabac_pack_mv_ctx(has_val: bool, ref_gt0: bool, mvd_x: i32, mvd_y: i32) -> u64 {
    if !has_val { return 0; }
    let ax_raw = abs(mvd_x);
    let ay_raw = abs(mvd_y);
    let ax: u64 = (if ax_raw > 65535 { 65535 } else if ax_raw < 0 { 0 } else { ax_raw }) as! u64;
    let ay: u64 = (if ay_raw > 65535 { 65535 } else if ay_raw < 0 { 0 } else { ay_raw }) as! u64;
    let fl: u64 = if ref_gt0 { 3 } else { 1 };
    return fl | (ax << 16) | (ay << 32);
}

checkfree inline fn h264_cabac_fill_mv_row_u64(
    arr:    u64[:],
    row:    i64,
    bw:     i64,
    packed: u64,
) {
    let end = row + bw;
    guard row >= 0 && row <= end && end <= arr.len else { return; }
    let dst = arr[row..end];
    if bw == 4 && dst.len >= 4 {
        dst[0] = packed;
        dst[1] = packed;
        dst[2] = packed;
        dst[3] = packed;
    } else if bw == 2 && dst.len >= 2 {
        dst[0] = packed;
        dst[1] = packed;
    } else {
        for dx in bw {
            if dx < dst.len { dst[dx] = packed; }
        }
    }
}

checkfree inline fn h264_cabac_fill_mv_row4(arr: u64[:], row: i64, packed: u64) {
    let end = row + 4;
    guard row >= 0 && row <= end && end <= arr.len else { return; }
    let dst = arr[row..end];
    guard dst.len >= 4 else { return; }
    dst[0] = packed;
    dst[1] = packed;
    dst[2] = packed;
    dst[3] = packed;
}

checkfree inline fn h264_cabac_fill_mv_rect_u64(
    arr:    u64[:],
    s4:     i64,
    gx:     i64,
    gy:     i64,
    bw:     i64,
    bh:     i64,
    packed: u64,
) {
    guard s4 > 0 && gx >= 0 && gy >= 0 && bw > 0 && bh > 0 && gx + bw <= s4 else { return; }
    if bw == 4 && bh == 4 {
        let b0 = gy * s4 + gx;
        h264_cabac_fill_mv_row4(arr, b0, packed);
        h264_cabac_fill_mv_row4(arr, b0 + s4, packed);
        h264_cabac_fill_mv_row4(arr, b0 + 2 * s4, packed);
        h264_cabac_fill_mv_row4(arr, b0 + 3 * s4, packed);
        return;
    }
    for dy in bh {
        h264_cabac_fill_mv_row_u64(arr, (gy + dy) * s4 + gx, bw, packed);
    }
}

checkfree inline fn h264_cabac_set_mv_rect_ctx(
    ctx:     H264FrameView&,
    gx:      i64,
    gy:      i64,
    bw:      i64,
    bh:      i64,
    is_l1:   bool,
    has_val: bool,
    ref_gt0: bool,
    mvd_x:   i32,
    mvd_y:   i32,
) {
    let s4 = ctx.cabac_mb_w * 4;
    let packed = h264_cabac_pack_mv_ctx(has_val, ref_gt0, mvd_x, mvd_y);
    if is_l1 {
        if !ctx.cabac_l1_ready || ctx.cabac_mv_l1.len == 0 { return; }
        h264_cabac_fill_mv_rect_u64(ctx.cabac_mv_l1[..], s4, gx, gy, bw, bh, packed);
        return;
    }
    h264_cabac_fill_mv_rect_u64(ctx.cabac_mv_l0[..], s4, gx, gy, bw, bh, packed);
}

checkfree inline fn h264_cabac_nb4_avail(
    ctx:      const H264FrameView&,
    nx:       i64,
    ny:       i64,
    slice_id: i32,
) -> i64 {
    if nx < 0 || ny < 0 || nx >= ctx.mb_w * 4 || ny >= ctx.mb_h * 4 { return -1; }
    let mb_idx = (ny >> 2) * ctx.mb_w + (nx >> 2);
    guard mb_idx >= 0 && mb_idx < ctx.mb_slice_id.len else { return -1; }
    if ctx.mb_slice_id[mb_idx] != slice_id { return -1; }
    return ny * (ctx.mb_w * 4) + nx;
}

checkfree inline fn h264_cabac_mvd_packed_at(
    ctx:      const H264FrameView&,
    nx:       i64,
    ny:       i64,
    slice_id: i32,
    is_l1:    bool,
) -> u64 {
    let p = h264_cabac_nb4_avail(ctx, nx, ny, slice_id);
    if p < 0 { return 0; }
    if is_l1 {
        guard p < ctx.cabac_mv_l1.len else { return 0; }
        return ctx.cabac_mv_l1[p];
    }
    guard p < ctx.cabac_mv_l0.len else { return 0; }
    return ctx.cabac_mv_l0[p];
}

checkfree inline fn h264_cabac_ref_cond_side(
    ctx:      const H264FrameView&,
    nx:       i64,
    ny:       i64,
    slice_id: i32,
    is_l1:    bool,
) -> i64 {
    let v = h264_cabac_mvd_packed_at(ctx, nx, ny, slice_id, is_l1);
    return ((v >> 1) & 1) as! i64;
}

checkfree inline fn h264_cabac_mvd_abs_side(
    ctx:      const H264FrameView&,
    nx:       i64,
    ny:       i64,
    slice_id: i32,
    is_l1:    bool,
    comp:     i64,
) -> i32 {
    let v = h264_cabac_mvd_packed_at(ctx, nx, ny, slice_id, is_l1);
    let sh = (16 + comp * 16) as! u32;
    return ((v >> sh) & 0xFFFF) as! i32;
}

checkfree fn h264_cabac_set_skip_flags_cbfs(
    ctx:      H264FrameView&,
    mb_idx:   i64,
    slice_id: i32,
    is_b_dir: bool,
) -> bool {
    guard mb_idx >= 0 && mb_idx < ctx.mb_slice_id.len && mb_idx < ctx.mb_skip.len && mb_idx < ctx.mb_is_i4x4.len
        && mb_idx < ctx.mb_is_i16.len && mb_idx < ctx.mb_is_ipcm.len
        && mb_idx < ctx.mb_t8x8.len && mb_idx < ctx.cbp_luma.len && mb_idx < ctx.cbp_chroma.len
        && mb_idx < ctx.cbf_luma_dc.len && mb_idx < ctx.cbf_y.len && mb_idx < ctx.cbf_cb_dc.len
        && mb_idx < ctx.cbf_cr_dc.len && mb_idx < ctx.cbf_cb_ac.len && mb_idx < ctx.cbf_cr_ac.len else {
        return false;
    }
    if is_b_dir {
        guard mb_idx < ctx.mb_is_b_dir.len else { return false; }
        ctx.mb_is_b_dir[mb_idx] = true;
    }
    ctx.mb_slice_id[mb_idx] = slice_id;
    ctx.mb_skip[mb_idx] = true;
    ctx.mb_is_i4x4[mb_idx] = false;
    ctx.mb_is_i16[mb_idx] = false;
    ctx.mb_is_ipcm[mb_idx] = false;
    ctx.mb_t8x8[mb_idx] = false;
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

checkfree fn h264_cabac_zero_mb_mvd_ctx(ctx: H264FrameView&, mb_x: i64, mb_y: i64, clear_l1: bool) {
    let s4 = ctx.cabac_mb_w * 4;
    let gx = mb_x * 4;
    let gy = mb_y * 4;
    guard mb_x >= 0 && mb_y >= 0 && gx + 4 <= s4 else { return; }
    let base = gy * s4 + gx;
    let last_end = base + 3 * s4 + 4;
    if base >= 0 && last_end <= ctx.cabac_mv_l0.len {
        const for <DY> in [0, 1, 2, 3] {
            let p = base + DY * s4;
            let e = p + 4;
            guard p >= 0 && p <= e && e <= ctx.cabac_mv_l0.len else { return; }
            let row = ctx.cabac_mv_l0[p..e];
            guard row.len >= 4 else { return; }
            row[0] = 0;
            row[1] = 0;
            row[2] = 0;
            row[3] = 0;
        }
    }
    if clear_l1 && ctx.cabac_l1_ready && base >= 0 && last_end <= ctx.cabac_mv_l1.len {
        const for <DY> in [0, 1, 2, 3] {
            let p = base + DY * s4;
            let e = p + 4;
            guard p >= 0 && p <= e && e <= ctx.cabac_mv_l1.len else { return; }
            let row = ctx.cabac_mv_l1[p..e];
            guard row.len >= 4 else { return; }
            row[0] = 0;
            row[1] = 0;
            row[2] = 0;
            row[3] = 0;
        }
    }
}
