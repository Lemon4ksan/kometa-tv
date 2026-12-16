// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 CABAC residual decoding, I_PCM, and Intra MB reconstruction.
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

const H264_CABAC_FLAT_WS_64: u8[64] = [16; 64];

checkfree inline fn h264_cabac_scale_coeff(lvl: i64, ws: i64, norm: i64, qp_per: i32, shift_th: i32) -> i32 {
    let prod: i64 = lvl * ws * norm;
    let scaled: i64 = if qp_per >= shift_th {
        prod << (qp_per - shift_th)
    } else {
        let half: i64 = 1 << (shift_th - 1 - qp_per);
        (prod + half) >> (shift_th - qp_per)
    };
    return scaled as! i32;
}

checkfree inline fn h264_cabac_ws_4x4(weight_scale: const u8[:]) -> const u8[:] {
    return if weight_scale.len >= 16 { weight_scale } else { H264_CABAC_FLAT_WS_64[0..16] };
}

const H264_ZZ_CAT_4X4: u8[16] = [
    0x00, 0x21, 0x24, 0x08, 0x15, 0x02, 0x23, 0x26,
    0x29, 0x2C, 0x1D, 0x0A, 0x17, 0x2B, 0x2E, 0x1F,
];

checkfree inline fn h264_cabac_dequant_4x4_coeff(
    lvl:    i64,
    k:      i64,
    norm3:  const u8[:],
    qp_per: i32,
    ws_arr: const u8[:],
    dst:    i32[:],
) {
    guard k >= 0 && k < 16 && norm3.len >= 3 && ws_arr.len >= 16 && dst.len >= 16 else { return; }
    let packed: i64 = H264_ZZ_CAT_4X4[k];
    let rpos:   i64 = packed & 15;
    let cat:    i64 = (packed >> 4) & 3;
    guard rpos >= 0 && rpos < 16 && cat >= 0 && cat < 3 else { return; }
    let norm: i64 = norm3[cat];
    let ws:   i64 = ws_arr[rpos];
    dst[rpos] = h264_cabac_scale_coeff(lvl, ws, norm, qp_per, 4);
}

// Sparse inverse quantization for 4x4 scan-order levels `start ..= last_sig`.
// `dst_raster` must be zero-initialized (with `dst_raster[0]` already set if `preserve_dc`).
checkfree fn h264_cabac_dequant_4x4_sparse(
    scan_levels:  const i16[:],
    dst_raster:   i32[:],
    qp:           i32,
    preserve_dc:  bool,
    weight_scale: const u8[:],
    last_sig:     i64,
) {
    guard scan_levels.len >= 16 && dst_raster.len >= 16 && qp >= 0 && qp <= 51 else { return; }
    guard last_sig >= 0 && last_sig < 16 else { return; }
    let ws_arr = h264_cabac_ws_4x4(weight_scale);
    let qp_per:   i32 = qp / 6;
    let rem_base: i64 = (qp % 6) * 3;
    guard rem_base >= 0 && rem_base + 3 <= H264_DEQUANT_4X4_NORM.len else { return; }
    let norm3 = H264_DEQUANT_4X4_NORM[rem_base..(rem_base + 3)];
    guard norm3.len >= 3 else { return; }
    let start: i64 = if preserve_dc { 1 } else { 0 };
    let end_k: i64 = last_sig + 1;
    for k in start..end_k {
        let lvl: i64 = scan_levels[k];
        if lvl != 0 {
            h264_cabac_dequant_4x4_coeff(lvl, k, norm3, qp_per, ws_arr, dst_raster);
        }
    }
}

checkfree inline fn h264_cabac_ws_8x8(weight_scale: const u8[:]) -> const u8[:] {
    return if weight_scale.len >= 64 { weight_scale } else { H264_CABAC_FLAT_WS_64[..] };
}

checkfree inline fn h264_cabac_dequant_8x8_coeff(
    lvl:      i64,
    k:        i64,
    rem_base: i64,
    qp_per:   i32,
    ws_arr:   const u8[:],
    dst:      i32[:],
) {
    guard k >= 0 && k < 64 && ws_arr.len >= 64 && dst.len >= 64 else { return; }
    let rpos: i64 = H264_ZIGZAG_8X8[k];
    guard rpos >= 0 && rpos < 64 else { return; }
    let cat:      i64 = H264_POS_PARITY_CAT_8X8[rpos];
    let norm_idx: i64 = rem_base + cat;
    guard norm_idx >= 0 && norm_idx < H264_DEQUANT_8X8_NORM.len else { return; }
    let norm: i64 = H264_DEQUANT_8X8_NORM[norm_idx];
    let ws:   i64 = ws_arr[rpos];
    dst[rpos] = h264_cabac_scale_coeff(lvl, ws, norm, qp_per, 6);
}

// Sparse inverse quantization for 8x8 scan-order levels `0 ..= last_sig`.
checkfree fn h264_cabac_dequant_8x8_sparse(
    scan_levels:  const i16[:],
    dst_raster:   i32[:],
    qp:           i32,
    weight_scale: const u8[:],
    last_sig:     i64,
) {
    guard scan_levels.len >= 64 && dst_raster.len >= 64 && qp >= 0 && qp <= 51 else { return; }
    guard last_sig >= 0 && last_sig < 64 else { return; }
    let ws_arr = h264_cabac_ws_8x8(weight_scale);
    let qp_per:   i32 = qp / 6;
    let rem_base: i64 = (qp % 6) * 6;
    let end_k:    i64 = last_sig + 1;
    for k in end_k {
        let lvl: i64 = scan_levels[k];
        if lvl != 0 {
            h264_cabac_dequant_8x8_coeff(lvl, k, rem_base, qp_per, ws_arr, dst_raster);
        }
    }
}

checkfree inline fn h264_cabac_cbf_luma_cond_ab(
    ctx:       const H264FrameCtx&,
    na:        i64,
    nb:        i64,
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
    let nb_idx = if bx < 0 { na } else { nb };
    return h264_cabac_cbf_luma_nb(ctx, nb_idx, bx, by, cur_intra);
}

checkfree inline fn h264_cabac_cbf_chroma_ac_cond_ab(
    ctx:       const H264FrameCtx&,
    na:        i64,
    nb:        i64,
    cx:        i64,
    cy:        i64,
    is_cr:     bool,
    cur_intra: bool,
    cur_mask:  u8,
) -> i64 {
    if cx >= 0 && cy >= 0 {
        return h264_u16_bit(cur_mask, cy * 2 + cx);
    }
    let nb_idx = if cx < 0 { na } else { nb };
    return h264_cabac_cbf_chroma_ac_nb(ctx, nb_idx, cx, cy, is_cr, cur_intra);
}

checkfree inline fn h264_cabac_build_dq4_pack(
    rem_base:  i64,
    qp_per:    i32,
    ws_arr:    const u8[:],
    dq_pack:   i32[:],
    shift_sub: i32&,
    round_add: i64&,
) {
    guard rem_base >= 0 && rem_base + 3 <= H264_DEQUANT_4X4_NORM.len && ws_arr.len >= 16 && dq_pack.len >= 16 else {
        shift_sub = 0;
        round_add = 0;
        return;
    }
    let norm3 = H264_DEQUANT_4X4_NORM[rem_base..(rem_base + 3)];
    guard norm3.len >= 3 else {
        shift_sub = 0;
        round_add = 0;
        return;
    }
    let up_sh: u32 = if qp_per >= 4 { (qp_per - 4) as! u32 } else { 0 };
    shift_sub = if qp_per >= 4 { 0 } else { 4 - qp_per };
    round_add = if qp_per >= 4 { 0 } else { 1 << (3 - qp_per) };
    for k in 16 {
        let packed: i64 = H264_ZZ_CAT_4X4[k];
        let rpos:   i64 = packed & 15;
        let cat:    i64 = (packed >> 4) & 3;
        guard rpos >= 0 && rpos < 16 && cat >= 0 && cat < 3 else { return; }
        let norm: i64 = norm3[cat];
        let ws:   i64 = ws_arr[rpos];
        let mul:  i64 = (norm * ws) << up_sh;
        dq_pack[k] = ((mul << 4) | rpos) as! i32;
    }
}

checkfree inline fn h264_cabac_apply_4x4_dc_only(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    plane:     u8[:],
    pix_off:   i64,
    stride:    i64,
    abs_b:     i64,
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
) -> bool {
    guard ctx_arr.len >= 436 && abs_b >= 227 && abs_b <= 266 && dq_pack.len >= 1 else { return false; }
    let abs_ctx = ctx_arr[abs_b..(abs_b + 10)];
    var num_eq1: i32 = 0;
    var num_gt1: i32 = 0;
    let lvl = h264_cabac_dec_signed_level_raw(
        abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, 4, num_eq1, num_gt1,
    );
    let mul:  i64 = (dq_pack[0] as! i64) >> 4;
    let prod: i64 = lvl * mul;
    let dc:   i32 = (if shift_sub == 0 { prod } else { (prod + round_add) >> (shift_sub as! u32) }) as! i32;
    h264_idct4x4_dc_add_inplace(plane, pix_off, stride, dc);
    return !overread;
}

fn h264_cabac_decode_apply_4x4_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    plane:     u8[:],
    pix_off:   i64,
    stride:    i64,
    cat:       i64,
    sp:        i64,
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    dc_val:    i32,
    simd_on:   bool,
) -> bool {
    guard cat >= 0 && cat <= 4 && (cat == 1 || cat == 2 || cat == 4) && sp >= 0 && sp <= 1 else { return false; }
    let limit:  i64 = 15 - sp;
    let sig_b:  i64 = H264_RES_SIG_BASE[cat];
    let last_b: i64 = H264_RES_LAST_BASE[cat];
    let abs_b:  i64 = H264_RES_ABS_BASE[cat];
    var r = range;
    var off = offset;
    var bp = byte_pos;
    var bl = bits_left;
    var ov = overread;
    var sig_pack = 0 as! u64;
    let n_sig = h264_cabac_dec_sig_pack_4x4(
        ctx_arr, r, off, bp, bl, ov, rbsp, limit, sig_b, last_b, sig_pack,
    );
    if sp == 0 && n_sig == 1 && sig_pack == 0 {
        let ok_dc = h264_cabac_apply_4x4_dc_only(
            ctx_arr, r, off, bp, bl, ov, rbsp, plane, pix_off, stride,
            abs_b, dq_pack, shift_sub, round_add,
        );
        range = r;
        offset = off;
        byte_pos = bp;
        bits_left = bl;
        overread = ov;
        return ok_dc;
    }
    var scaled: i32[16] = [0; 16];
    scaled[0] = dc_val;
    h264_cabac_dec_dequant_levels_4x4_pack(
        ctx_arr, r, off, bp, bl, ov, rbsp, abs_b, sig_pack, n_sig,
        sp, dq_pack, shift_sub, round_add, scaled[..],
    );
    range = r;
    offset = off;
    byte_pos = bp;
    bits_left = bl;
    overread = ov;
    if ov { return false; }
    h264_idct4x4_add_inplace_ex(plane, pix_off, stride, scaled[..], simd_on);
    return true;
}

checkfree inline fn h264_cabac_set_nz_luma(ctx: H264FrameCtx&, mb_x: i64, mb_y: i64, bx: i64, by: i64, val: u8) -> bool {
    let nz_pos = (mb_y * 4 + by) * (ctx.mb_w * 4) + mb_x * 4 + bx;
    guard nz_pos >= 0 && nz_pos < ctx.nz_y.len else { return false; }
    ctx.nz_y[nz_pos] = val;
    return true;
}

checkfree inline fn h264_cabac_res_luma_block_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    ctx:       H264FrameCtx&,
    rbsp:      const u8[:],
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    na:        i64,
    nb:        i64,
    mb_x:      i64,
    mb_y:      i64,
    blk_idx:   i64,
    is_i16:    bool,
    is_intra:  bool,
    dc_y_val:  i32,
    simd_on:   bool,
    cur_cbf:   u16&,
    cbf_mask:  u16&,
) -> bool {
    guard blk_idx >= 0 && blk_idx < 16 else { return false; }
    let px: i64 = H264_BLK4X4_X[blk_idx];
    let py: i64 = H264_BLK4X4_Y[blk_idx];
    let bx = px >> 2;
    let by = py >> 2;

    let ca = h264_cabac_cbf_luma_cond_ab(ctx, na, nb, bx - 1, by, is_intra, cur_cbf);
    let cb = h264_cabac_cbf_luma_cond_ab(ctx, na, nb, bx, by - 1, is_intra, cur_cbf);
    let cat: i64 = if is_i16 { 1 } else { 2 };
    let coded = h264_cabac_dec_cbf_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, cat, ca + 2 * cb);
    if overread { return false; }
    if !h264_cabac_set_nz_luma(ctx, mb_x, mb_y, bx, by, if coded { 1 } else { 0 }) { return false; }

    let pix_off = (mb_y * 16 + py) * ctx.y_stride + mb_x * 16 + px;
    if !coded {
        if is_i16 && dc_y_val != 0 {
            h264_idct4x4_dc_add_inplace(ctx.y[..], pix_off, ctx.y_stride, dc_y_val);
        }
        return true;
    }
    let sp: i64 = if is_i16 { 1 } else { 0 };
    if !h264_cabac_decode_apply_4x4_local(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, ctx.y[..], pix_off, ctx.y_stride,
        cat, sp, dq_pack, shift_sub, round_add, dc_y_val, simd_on,
    ) {
        return false;
    }
    cur_cbf |= 1 << (blk_idx as! u32);
    cbf_mask |= 1 << ((by * 4 + bx) as! i32);
    return true;
}

fn h264_cabac_res_luma_i16_dc_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    ctx:       H264FrameCtx&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    na:        i64,
    nb:        i64,
    mb_idx:    i64,
    qp_y:      i32,
    dc_raster: i32[:],
) -> bool {
    guard mb_idx >= 0 && mb_idx < ctx.cbf_luma_dc.len else { return false; }
    let ca = h264_cabac_cbf_dc_cond(ctx, na, true, 0, false);
    let cb = h264_cabac_cbf_dc_cond(ctx, nb, true, 0, false);

    let coded = h264_cabac_dec_cbf_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, 0, ca + 2 * cb);
    if overread { return false; }
    ctx.cbf_luma_dc[mb_idx] = if coded { 1 } else { 0 };
    if coded {
        var dc_scan:   i16[16] = [0; 16];
        var sig_pos16: u8[16]  = [0; 16];
        let last_idx = h264_cabac_dec_res_cat_i16_local(
            ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp,
            0, 16, 105, 166, 227, 4, sig_pos16[..], dc_scan[..], 0,
        );
        if overread || last_idx < 0 { return false; }
        let ws0: i32 = pps.weight_scale_4x4[0];
        h264_hadamard4x4_dc_ws(dc_scan[..], dc_raster, qp_y, ws0);
    }
    return true;
}

fn h264_cabac_res_luma_8x8_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    ctx:       H264FrameCtx&,
    rbsp:      const u8[:],
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    na:        i64,
    nb:        i64,
    mb_x:      i64,
    mb_y:      i64,
    b8:        i64,
    is_i16:    bool,
    is_intra:  bool,
    dc_raster: const i32[:],
    simd_on:   bool,
    cur_cbf:   u16&,
    cbf_mask:  u16&,
) -> bool {
    guard b8 >= 0 && b8 < 4 else { return false; }
    if is_i16 { guard dc_raster.len >= 16 else { return false; } }
    const for <K> in [0, 1, 2, 3] {
        let blk_idx = b8 * 4 + K;
        let bx = (H264_BLK4X4_X[blk_idx] >> 2) as! i64;
        let by = (H264_BLK4X4_Y[blk_idx] >> 2) as! i64;
        guard bx >= 0 && bx < 4 && by >= 0 && by < 4 else { return false; }
        let idx = by * 4 + bx;
        guard idx >= 0 && idx < 16 else { return false; }
        let dcv = if is_i16 && idx < dc_raster.len { dc_raster[idx] } else { 0 };
        if !h264_cabac_res_luma_block_local(
            ctx_arr, range, offset, byte_pos, bits_left, overread,
            ctx, rbsp, dq_pack, shift_sub, round_add, na, nb, mb_x, mb_y, blk_idx,
            is_i16, is_intra, dcv, simd_on, cur_cbf, cbf_mask,
        ) {
            return false;
        }
    }
    return true;
}

fn h264_cabac_res_luma_8x8_block_local(
    ctx_arr:   u8[:],
    sig_pos64: u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    ctx:       H264FrameCtx&,
    rbsp:      const u8[:],
    ws_arr:    const u8[:],
    mb_x:      i64,
    mb_y:      i64,
    blk8:      i64,
    rem_base:  i64,
    qp_per:    i32,
    simd_on:   bool,
    cbf_mask:  u16&,
) -> bool {
    guard blk8 >= 0 && blk8 < 4 else { return false; }
    var scaled: i32[64] = [0; 64];
    var r = range;
    var off = offset;
    var bp = byte_pos;
    var bl = bits_left;
    var ov = overread;
    h264_cabac_dec_dequant_8x8_local(
        ctx_arr, sig_pos64, r, off, bp, bl, ov, rbsp,
        rem_base, qp_per, ws_arr, scaled[..],
    );
    range = r;
    offset = off;
    byte_pos = bp;
    bits_left = bl;
    overread = ov;
    if ov { return false; }

    let x8: i64 = H264_BLK8X8_X[blk8];
    let y8: i64 = H264_BLK8X8_Y[blk8];
    let pix_off = (mb_y * 16 + y8) * ctx.y_stride + mb_x * 16 + x8;
    h264_idct8x8_add_inplace_ex(ctx.y[..], pix_off, ctx.y_stride, scaled[..], simd_on);

    let s4 = ctx.mb_w * 4;
    const for <K> in [0, 1, 2, 3] {
        let b = blk8 * 4 + K;
        let bx = (H264_BLK4X4_X[b] >> 2) as! i64;
        let by = (H264_BLK4X4_Y[b] >> 2) as! i64;
        let p = (mb_y * 4 + by) * s4 + mb_x * 4 + bx;
        if p >= 0 && p < ctx.nz_y.len { ctx.nz_y[p] = 1; }
    }
    let r_shift = ((blk8 >> 1) * 8 + (blk8 & 1) * 2) as! u32;
    cbf_mask |= (0x0033 << r_shift) as! u16;
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    if mb_idx >= 0 && mb_idx < ctx.cbf_y.len {
        ctx.cbf_y[mb_idx] |= (0xF << ((blk8 * 4) as! u32)) as! u16;
    }
    return true;
}

fn h264_cabac_res_luma_t8x8(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    mb_x:     i64,
    mb_y:     i64,
    qp_y:     i32,
    cbp_luma: i32,
    is_intra: bool,
    cbf_mask: u16&,
) -> bool {
    guard qp_y >= 0 && qp_y <= 51 else { return false; }
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    if mb_idx >= 0 && mb_idx < ctx.cbf_y.len { ctx.cbf_y[mb_idx] = 0; }
    let ws_raw = if is_intra { pps.weight_scale_8x8[0..64] } else { pps.weight_scale_8x8[64..128] };
    let ws_arr = h264_cabac_ws_8x8(ws_raw);
    let rem_base: i64 = (qp_y % 6) * 6;
    let qp_per:   i32 = qp_y / 6;
    let simd_on = simd_enabled();
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var ok = true;
    const for <B8> in [0, 1, 2, 3] {
        if ok {
            if (cbp_luma & (1 << B8)) == 0 {
                h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, B8);
            } else if !h264_cabac_res_luma_8x8_block_local(
                c.ctx[..], c.sig_pos64[..], range, offset, byte_pos, bits_left, overread,
                ctx, rbsp, ws_arr, mb_x, mb_y, B8, rem_base, qp_per, simd_on, cbf_mask,
            ) {
                ok = false;
            }
        }
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    return ok;
}

fn h264_cabac_res_luma_i16(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    qp_y:     i32,
    cbp_luma: i32,
    is_intra: bool,
    cbf_mask: u16&,
) -> bool {
    guard qp_y >= 0 && qp_y <= 51 else { return false; }
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.cbf_y.len else { return false; }
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let ws_raw = if is_intra { pps.weight_scale_4x4[0..16] } else { pps.weight_scale_4x4[48..64] };
    let ws_arr = h264_cabac_ws_4x4(ws_raw);
    let rem_base: i64 = (qp_y % 6) * 3;
    let qp_per:   i32 = qp_y / 6;
    var dq_pack:   i32[16] = [0; 16];
    var shift_sub: i32     = 0;
    var round_add: i64     = 0;
    h264_cabac_build_dq4_pack(rem_base, qp_per, ws_arr, dq_pack[..], shift_sub, round_add);
    let simd_on = simd_enabled();

    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var dc_raster: i32[16] = [0; 16];
    var cur_cbf:   u16     = 0;
    var ok = h264_cabac_res_luma_i16_dc_local(
        c.ctx[..], range, offset, byte_pos, bits_left, overread,
        ctx, rbsp, pps, na, nb, mb_idx, qp_y, dc_raster[..],
    );
    const for <B8> in [0, 1, 2, 3] {
        if ok {
            if (cbp_luma & (1 << B8)) == 0 {
                h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, B8);
            } else if !h264_cabac_res_luma_8x8_local(
                c.ctx[..], range, offset, byte_pos, bits_left, overread,
                ctx, rbsp, dq_pack[..], shift_sub, round_add, na, nb, mb_x, mb_y, B8, true, is_intra,
                dc_raster[..], simd_on, cur_cbf, cbf_mask,
            ) {
                ok = false;
            }
        }
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    if !ok { return false; }
    ctx.cbf_y[mb_idx] = cur_cbf;
    if cbp_luma == 0 { h264_res_luma_i16_dc_only(ctx, mb_x, mb_y, dc_raster[..]); }
    return true;
}

fn h264_cabac_res_luma(
    c:        H264Cabac&,
    ctx:      H264FrameCtx&,
    rbsp:     const u8[:],
    pps:      const H264Pps&,
    slice_id: i32,
    mb_x:     i64,
    mb_y:     i64,
    qp_y:     i32,
    cbp_luma: i32,
    is_intra: bool,
    is_i16:   bool,
    is_t8x8:  bool,
    cbf_mask: u16&,
) -> bool {
    if is_t8x8 {
        return h264_cabac_res_luma_t8x8(c, ctx, rbsp, pps, mb_x, mb_y, qp_y, cbp_luma, is_intra, cbf_mask);
    }
    if is_i16 {
        return h264_cabac_res_luma_i16(c, ctx, rbsp, pps, slice_id, mb_x, mb_y, qp_y, cbp_luma, is_intra, cbf_mask);
    }
    guard qp_y >= 0 && qp_y <= 51 else { return false; }
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.cbf_y.len else { return false; }
    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    let ws_raw = if is_intra { pps.weight_scale_4x4[0..16] } else { pps.weight_scale_4x4[48..64] };
    let ws_arr = h264_cabac_ws_4x4(ws_raw);
    let rem_base: i64 = (qp_y % 6) * 3;
    let qp_per:   i32 = qp_y / 6;
    var dq_pack:   i32[16] = [0; 16];
    var shift_sub: i32     = 0;
    var round_add: i64     = 0;
    h264_cabac_build_dq4_pack(rem_base, qp_per, ws_arr, dq_pack[..], shift_sub, round_add);
    let simd_on = simd_enabled();

    let empty_dc: i32[1] = [0];
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var cur_cbf: u16 = 0;
    var ok = true;
    const for <B8> in [0, 1, 2, 3] {
        if ok {
            if (cbp_luma & (1 << B8)) == 0 {
                h264_zero_luma_nz_block8x8(ctx, mb_x, mb_y, B8);
            } else if !h264_cabac_res_luma_8x8_local(
                c.ctx[..], range, offset, byte_pos, bits_left, overread,
                ctx, rbsp, dq_pack[..], shift_sub, round_add, na, nb, mb_x, mb_y, B8, false, is_intra,
                empty_dc[0..0], simd_on, cur_cbf, cbf_mask,
            ) {
                ok = false;
            }
        }
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    if !ok { return false; }
    ctx.cbf_y[mb_idx] = cur_cbf;
    return true;
}

fn h264_cabac_chroma_sl_idx(is_intra: bool, is_cr: bool) -> i64 {
    return (if is_intra { 0 } else { 3 }) + (if is_cr { 2 } else { 1 });
}

checkfree inline fn h264_cabac_dec_chroma_dc_scan_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    rbsp:      const u8[:],
    dc_scan:   i16[:],
) -> bool {
    guard ctx_arr.len >= 436 && dc_scan.len >= 4 else { return false; }
    var sig_pack = 0 as! u64;
    let n_sig = h264_cabac_dec_sig_pack_4x4(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, 3, 149, 210, sig_pack,
    );
    let abs_ctx = ctx_arr[257..267];
    guard abs_ctx.len >= 10 else { return false; }
    var num_eq1: i32 = 0;
    var num_gt1: i32 = 0;
    var pack = sig_pack;
    for _k in n_sig {
        let idx: i64 = (pack & 0xF) as! i64;
        pack >>= 4;
        let sv = h264_cabac_dec_signed_level_raw(
            abs_ctx, range, offset, byte_pos, bits_left, overread, rbsp, 3, num_eq1, num_gt1,
        );
        if idx >= 0 && idx < 4 { dc_scan[idx] = sv as! i16; }
    }
    return !overread;
}

fn h264_cabac_res_chroma_dc_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    ctx:       H264FrameCtx&,
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    na:        i64,
    nb:        i64,
    mb_idx:    i64,
    qp_c:      i32,
    is_intra:  bool,
    is_cr:     bool,
    dc_vals:   i32[:],
) -> bool {
    guard mb_idx >= 0 && mb_idx < ctx.cbf_cr_dc.len && mb_idx < ctx.cbf_cb_dc.len else { return false; }
    let ca = h264_cabac_cbf_dc_cond(ctx, na, is_intra, 3, is_cr);
    let cb = h264_cabac_cbf_dc_cond(ctx, nb, is_intra, 3, is_cr);

    let coded = h264_cabac_dec_cbf_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, 3, ca + 2 * cb);
    if overread { return false; }
    let coded_flag: u8 = if coded { 1 } else { 0 };
    if is_cr { ctx.cbf_cr_dc[mb_idx] = coded_flag; } else { ctx.cbf_cb_dc[mb_idx] = coded_flag; }
    if !coded { return true; }

    var r = range;
    var off = offset;
    var bp = byte_pos;
    var bl = bits_left;
    var ov = overread;
    var dc_scan: i16[4] = [0; 4];
    let ok = h264_cabac_dec_chroma_dc_scan_local(ctx_arr, r, off, bp, bl, ov, rbsp, dc_scan[..]);
    range = r;
    offset = off;
    byte_pos = bp;
    bits_left = bl;
    overread = ov;
    if !ok { return false; }
    let ws_off = h264_cabac_chroma_sl_idx(is_intra, is_cr) * 16;
    guard ws_off >= 0 && ws_off < pps.weight_scale_4x4.len else { return false; }
    let ws0: i32 = pps.weight_scale_4x4[ws_off];
    h264_hadamard2x2_dc_ws(dc_scan[..], dc_vals, qp_c, ws0);
    return true;
}

checkfree inline fn h264_cabac_res_chroma_ac_blk_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    ctx:       const H264FrameCtx&,
    plane:     u8[:],
    nz_grid:   u8[:],
    rbsp:      const u8[:],
    dq_pack:   const i32[:],
    shift_sub: i32,
    round_add: i64,
    na:        i64,
    nb:        i64,
    mb_x:      i64,
    mb_y:      i64,
    is_intra:  bool,
    is_cr:     bool,
    k:         i64,
    dc_val:    i32,
    simd_on:   bool,
    out_mask:  u8&,
) -> bool {
    let cx = k & 1;
    let cy = k >> 1;
    let ca = h264_cabac_cbf_chroma_ac_cond_ab(ctx, na, nb, cx - 1, cy, is_cr, is_intra, out_mask);
    let cb = h264_cabac_cbf_chroma_ac_cond_ab(ctx, na, nb, cx, cy - 1, is_cr, is_intra, out_mask);

    let coded = h264_cabac_dec_cbf_local(ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, 4, ca + 2 * cb);
    if overread { return false; }

    let nz_pos = (mb_y * 2 + cy) * (ctx.mb_w * 2) + mb_x * 2 + cx;
    guard nz_pos >= 0 && nz_pos < nz_grid.len else { return false; }
    nz_grid[nz_pos] = if coded { 1 } else { 0 };
    let off = (mb_y * 8 + cy * 4) * ctx.c_stride + mb_x * 8 + cx * 4;
    if !coded {
        if dc_val != 0 { h264_idct4x4_dc_add_inplace(plane, off, ctx.c_stride, dc_val); }
        return true;
    }

    if !h264_cabac_decode_apply_4x4_local(
        ctx_arr, range, offset, byte_pos, bits_left, overread, rbsp, plane, off, ctx.c_stride,
        4, 1, dq_pack, shift_sub, round_add, dc_val, simd_on,
    ) {
        return false;
    }
    out_mask |= (1 << (k as! u32)) as! u8;
    return true;
}

fn h264_cabac_res_chroma_ac_plane_local(
    ctx_arr:   u8[:],
    range:     u32&,
    offset:    u64&,
    byte_pos:  i64&,
    bits_left: i32&,
    overread:  bool&,
    ctx:       const H264FrameCtx&,
    plane:     u8[:],
    nz_grid:   u8[:],
    rbsp:      const u8[:],
    pps:       const H264Pps&,
    na:        i64,
    nb:        i64,
    mb_x:      i64,
    mb_y:      i64,
    qp_c:      i32,
    is_intra:  bool,
    is_cr:     bool,
    dc_vals:   const i32[:],
    simd_on:   bool,
    out_mask:  u8&,
) -> bool {
    guard dc_vals.len >= 4 && qp_c >= 0 && qp_c <= 51 else { return false; }
    let ws_off = h264_cabac_chroma_sl_idx(is_intra, is_cr) * 16;
    guard ws_off >= 0 && ws_off + 16 <= pps.weight_scale_4x4.len else { return false; }
    let ws_arr = h264_cabac_ws_4x4(pps.weight_scale_4x4[ws_off..ws_off + 16]);
    let rem_base: i64 = (qp_c % 6) * 3;
    let qp_per:   i32 = qp_c / 6;
    var dq_pack:   i32[16] = [0; 16];
    var shift_sub: i32     = 0;
    var round_add: i64     = 0;
    h264_cabac_build_dq4_pack(rem_base, qp_per, ws_arr, dq_pack[..], shift_sub, round_add);
    out_mask = 0;
    for k in 4 {
        if !h264_cabac_res_chroma_ac_blk_local(
            ctx_arr, range, offset, byte_pos, bits_left, overread,
            ctx, plane, nz_grid, rbsp, dq_pack[..], shift_sub, round_add, na, nb, mb_x, mb_y,
            is_intra, is_cr, k, dc_vals[k], simd_on, out_mask,
        ) {
            return false;
        }
    }
    return true;
}

fn h264_cabac_res_chroma(
    c:          H264Cabac&,
    ctx:        H264FrameCtx&,
    rbsp:       const u8[:],
    pps:        const H264Pps&,
    slice_id:   i32,
    mb_x:       i64,
    mb_y:       i64,
    qp_cb:      i32,
    qp_cr:      i32,
    cbp_chroma: i32,
    is_intra:   bool,
) -> bool {
    let mb_idx = mb_y * ctx.mb_w + mb_x;
    guard mb_idx >= 0 && mb_idx < ctx.cbf_cb_dc.len && mb_idx < ctx.cbf_cr_dc.len
        && mb_idx < ctx.cbf_cb_ac.len && mb_idx < ctx.cbf_cr_ac.len else {
        return false;
    }
    if cbp_chroma == 0 {
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        ctx.cbf_cb_dc[mb_idx] = 0;
        ctx.cbf_cr_dc[mb_idx] = 0;
        ctx.cbf_cb_ac[mb_idx] = 0;
        ctx.cbf_cr_ac[mb_idx] = 0;
        return true;
    }

    let na = h264_cabac_mb_idx_if_avail(ctx, mb_x - 1, mb_y, slice_id);
    let nb = h264_cabac_mb_idx_if_avail(ctx, mb_x, mb_y - 1, slice_id);
    var range = c.range;
    var offset = c.offset;
    var byte_pos = c.byte_pos;
    var bits_left = c.bits_left;
    var overread = c.overread;
    var dc_cb: i32[4] = [0; 4];
    var dc_cr: i32[4] = [0; 4];
    var ok = h264_cabac_res_chroma_dc_local(
        c.ctx[..], range, offset, byte_pos, bits_left, overread,
        ctx, rbsp, pps, na, nb, mb_idx, qp_cb, is_intra, false, dc_cb[..],
    );
    if ok {
        ok = h264_cabac_res_chroma_dc_local(
            c.ctx[..], range, offset, byte_pos, bits_left, overread,
            ctx, rbsp, pps, na, nb, mb_idx, qp_cr, is_intra, true, dc_cr[..],
        );
    }
    if !ok {
        c.range = range;
        c.offset = offset;
        c.byte_pos = byte_pos;
        c.bits_left = bits_left;
        c.overread = overread;
        return false;
    }

    if cbp_chroma == 1 {
        c.range = range;
        c.offset = offset;
        c.byte_pos = byte_pos;
        c.bits_left = bits_left;
        c.overread = overread;
        h264_zero_chroma_nz(ctx, mb_x, mb_y);
        ctx.cbf_cb_ac[mb_idx] = 0;
        ctx.cbf_cr_ac[mb_idx] = 0;
        h264_chroma_dc_only(ctx.u[..], mb_x, mb_y, ctx.c_stride, dc_cb[..]);
        h264_chroma_dc_only(ctx.v[..], mb_x, mb_y, ctx.c_stride, dc_cr[..]);
        return true;
    }

    let simd_on = simd_enabled();
    var m_cb: u8 = 0;
    var m_cr: u8 = 0;
    ok = h264_cabac_res_chroma_ac_plane_local(
        c.ctx[..], range, offset, byte_pos, bits_left, overread,
        ctx, ctx.u[..], ctx.nz_cb[..], rbsp, pps, na, nb, mb_x, mb_y, qp_cb, is_intra, false, dc_cb[..], simd_on, m_cb,
    );
    if ok {
        ok = h264_cabac_res_chroma_ac_plane_local(
            c.ctx[..], range, offset, byte_pos, bits_left, overread,
            ctx, ctx.v[..], ctx.nz_cr[..], rbsp, pps, na, nb, mb_x, mb_y, qp_cr, is_intra, true, dc_cr[..], simd_on, m_cr,
        );
    }
    c.range = range;
    c.offset = offset;
    c.byte_pos = byte_pos;
    c.bits_left = bits_left;
    c.overread = overread;
    if !ok { return false; }
    ctx.cbf_cb_ac[mb_idx] = m_cb;
    ctx.cbf_cr_ac[mb_idx] = m_cr;
    return true;
}
