// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// VP9 inverse spatial transforms (IWHT4x4, IDCT/IADST 4x4, 8x8, 16x16, and IDCT 32x32).
namespace kometa_video;

extern fn ktv_vp9_inv_txfm_add_u16(
    plane:    u16[:],
    off:      i64,
    stride:   i64,
    inp:      const i32[:],
    tx_size:  i32,
    tx_type:  i32,
    lossless: i32,
    eob:      i32,
    bd:       i32,
) = "ktv_vp9_inv_txfm_add_u16";

extern fn ktv_vp9_inv_txfm_add_u8(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    inp:      const i32[:],
    tx_size:  i32,
    tx_type:  i32,
    lossless: i32,
    eob:      i32,
) = "ktv_vp9_inv_txfm_add_u8";

const VP9_SINPI_1_9:        i64     = 5283;
const VP9_SINPI_2_9:        i64     = 9929;
const VP9_SINPI_3_9:        i64     = 13377;
const VP9_SINPI_4_9:        i64     = 15212;
const VP9_IADST16_PERM:     i64[16] = [15, 0, 13, 2, 11, 4, 9, 6, 7, 8, 5, 10, 3, 12, 1, 14];
const VP9_IDCT16_EVEN_PERM: i64[16] = [0, 8, 4, 12, 2, 10, 6, 14, 1, 9, 5, 13, 3, 11, 7, 15];
const VP9_IDCT32_EVEN_PERM: i64[16] = [0, 16, 8, 24, 4, 20, 12, 28, 2, 18, 10, 26, 6, 22, 14, 30];
const VP9_TX_SHIFT_BY_SIZE: i32[4]  = [4, 5, 6, 6];

inline fn vp9_tx_clamp(v: i32, bd: i32) -> i32 {
    if bd <= 8 { return (v << 16) >> 16; }
    let lim: i32 = 1 << (bd + 7);
    return iclip(v, -lim, lim - 1);
}

inline fn vp9_round_pow2(v: i32, bits: i32) -> i32 {
    return (v + (1 << (bits - 1))) >> bits;
}

inline fn vp9_dct_const_round(v: i64, bd: i32) -> i32 {
    let shifted: i32 = ((v + 8192) >> 14) as! i32;
    return vp9_tx_clamp(shifted, bd);
}

inline fn vp9_clip_pixel_add(pred: u16, trans: i32, bd: i32) -> u16 {
    let pred_i: i32 = pred;
    let max_v:  i32 = (1 << bd) - 1;
    return iclip(pred_i + vp9_tx_clamp(trans, bd), 0, max_v) as! u16;
}

inline fn vp9_clip_pixel_add_u8(pred: u8, trans: i32) -> u8 {
    let pred_i: i32 = pred;
    let v = pred_i + ((trans << 16) >> 16);
    if v < 0 { return 0; }
    if v > 255 { return 255; }
    return v as! u8;
}

inline fn vp9_dct_rot(a: i32, b: i32, ca_idx: i64, cb_idx: i64, bd: i32) -> i32, i32 {
    let a64: i64 = a;
    let b64: i64 = b;
    let ca:  i64 = VP9_COSPI[ca_idx & 31];
    let cb:  i64 = VP9_COSPI[cb_idx & 31];
    return vp9_dct_const_round(a64 * ca - b64 * cb, bd), vp9_dct_const_round(a64 * cb + b64 * ca, bd);
}

inline fn vp9_dct_rot_inv(a: i32, b: i32, ca_idx: i64, cb_idx: i64, bd: i32) -> i32, i32 {
    let a64: i64 = a;
    let b64: i64 = b;
    let ca:  i64 = VP9_COSPI[ca_idx & 31];
    let cb:  i64 = VP9_COSPI[cb_idx & 31];
    return vp9_dct_const_round(-a64 * ca + b64 * cb, bd), vp9_dct_const_round(a64 * cb + b64 * ca, bd);
}

inline fn vp9_dct_half_rot(sum_v: i32, diff_v: i32, bd: i32) -> i32, i32 {
    let c16: i64 = VP9_COSPI[16];
    let s64: i64 = sum_v;
    let d64: i64 = diff_v;
    return vp9_dct_const_round(s64 * c16, bd), vp9_dct_const_round(d64 * c16, bd);
}

inline fn vp9_adst_pair(a: i32, b: i32, ca_idx: i64, cb_idx: i64) -> i64, i64 {
    let a64: i64 = a;
    let b64: i64 = b;
    let ca:  i64 = VP9_COSPI[ca_idx & 31];
    let cb:  i64 = VP9_COSPI[cb_idx & 31];
    return a64 * ca + b64 * cb, a64 * cb - b64 * ca;
}

inline fn vp9_adst_pair_rev(a: i32, b: i32, ca_idx: i64, cb_idx: i64) -> i64, i64 {
    let a64: i64 = a;
    let b64: i64 = b;
    let ca:  i64 = VP9_COSPI[ca_idx & 31];
    let cb:  i64 = VP9_COSPI[cb_idx & 31];
    return -a64 * ca + b64 * cb, a64 * cb + b64 * ca;
}

fn vp9_wht4_1d(x0: i32, x1: i32, x2: i32, x3: i32, bd: i32) -> i32, i32, i32, i32 {
    var a1 = x0 + x1;
    var d1 = x2 - x3;
    let e1 = (a1 - d1) >> 1;
    let b1 = e1 - x3;
    let c1 = e1 - x1;
    a1 = a1 - b1;
    d1 = d1 + c1;
    return vp9_tx_clamp(a1, bd), vp9_tx_clamp(b1, bd), vp9_tx_clamp(c1, bd), vp9_tx_clamp(d1, bd);
}

fn vp9_iwht4x4_add(plane: u16[:], off: i64, stride: i64, inp: const i32[:], eob: i32, bd: i32) {
    guard inp.len >= 16 && stride >= 4 && off >= 0 && off + 3 * stride + 4 <= plane.len else { return; }
    if eob <= 1 {
        let a0 = vp9_tx_clamp(inp[0], bd) >> 2;
        let e0 = a0 >> 1;
        let r0 = vp9_tx_clamp(a0 - e0, bd);
        let re = vp9_tx_clamp(e0, bd);
        for c in 4 {
            let v = if c == 0 { r0 } else { re };
            let ce = v >> 1;
            let ca = v - ce;
            plane[off + c] = vp9_clip_pixel_add(plane[off + c], ca, bd);
            plane[off + stride + c] = vp9_clip_pixel_add(plane[off + stride + c], ce, bd);
            plane[off + 2 * stride + c] = vp9_clip_pixel_add(plane[off + 2 * stride + c], ce, bd);
            plane[off + 3 * stride + c] = vp9_clip_pixel_add(plane[off + 3 * stride + c], ce, bd);
        }
        return;
    }
    var tmp: i32[16] = [0; 16];
    for r in 4 {
        let b = r * 4;
        let o0, o1, o2, o3 = vp9_wht4_1d(
            vp9_tx_clamp(inp[b], bd) >> 2,
            vp9_tx_clamp(inp[b + 1], bd) >> 2,
            vp9_tx_clamp(inp[b + 2], bd) >> 2,
            vp9_tx_clamp(inp[b + 3], bd) >> 2,
            bd,
        );
        tmp[b] = o0;
        tmp[b + 1] = o1;
        tmp[b + 2] = o2;
        tmp[b + 3] = o3;
    }
    for c in 4 {
        let o0, o1, o2, o3 = vp9_wht4_1d(tmp[c], tmp[4 + c], tmp[8 + c], tmp[12 + c], bd);
        plane[off + c] = vp9_clip_pixel_add(plane[off + c], o0, bd);
        plane[off + stride + c] = vp9_clip_pixel_add(plane[off + stride + c], o1, bd);
        plane[off + 2 * stride + c] = vp9_clip_pixel_add(plane[off + 2 * stride + c], o2, bd);
        plane[off + 3 * stride + c] = vp9_clip_pixel_add(plane[off + 3 * stride + c], o3, bd);
    }
}

fn vp9_iadst4_1d(inp: const i32[:], in_off: i64, out: i32[:], out_off: i64, bd: i32) {
    guard in_off >= 0 && in_off + 4 <= inp.len && out_off >= 0 && out_off + 4 <= out.len else { return; }
    let x0: i64 = vp9_tx_clamp(inp[in_off], bd);
    let x1: i64 = vp9_tx_clamp(inp[in_off + 1], bd);
    let x2: i64 = vp9_tx_clamp(inp[in_off + 2], bd);
    let x3: i64 = vp9_tx_clamp(inp[in_off + 3], bd);
    if (x0 | x1 | x2 | x3) == 0 {
        for k in 4 { out[out_off + k] = 0; }
        return;
    }
    let s0 = VP9_SINPI_1_9 * x0 + VP9_SINPI_4_9 * x2 + VP9_SINPI_2_9 * x3;
    let s1 = VP9_SINPI_2_9 * x0 - VP9_SINPI_1_9 * x2 - VP9_SINPI_4_9 * x3;
    let s3 = VP9_SINPI_3_9 * x1;
    let w7: i64 = vp9_tx_clamp((x0 - x2 + x3) as! i32, bd);
    let s2 = VP9_SINPI_3_9 * w7;
    out[out_off] = vp9_dct_const_round(s0 + s3, bd);
    out[out_off + 1] = vp9_dct_const_round(s1 + s3, bd);
    out[out_off + 2] = vp9_dct_const_round(s2, bd);
    out[out_off + 3] = vp9_dct_const_round(s0 + s1 - s3, bd);
}

fn vp9_idct4_1d(inp: const i32[:], in_off: i64, out: i32[:], out_off: i64, bd: i32) {
    guard in_off >= 0 && in_off + 4 <= inp.len && out_off >= 0 && out_off + 4 <= out.len else { return; }
    let i0 = vp9_tx_clamp(inp[in_off], bd);
    let i1 = vp9_tx_clamp(inp[in_off + 1], bd);
    let i2 = vp9_tx_clamp(inp[in_off + 2], bd);
    let i3 = vp9_tx_clamp(inp[in_off + 3], bd);
    let s0, s1 = vp9_dct_half_rot(i0 + i2, i0 - i2, bd);
    let s2, s3 = vp9_dct_rot(i1, i3, 24, 8, bd);
    out[out_off] = vp9_tx_clamp(s0 + s3, bd);
    out[out_off + 1] = vp9_tx_clamp(s1 + s2, bd);
    out[out_off + 2] = vp9_tx_clamp(s1 - s2, bd);
    out[out_off + 3] = vp9_tx_clamp(s0 - s3, bd);
}

fn vp9_iadst8_1d(inp: const i32[:], in_off: i64, out: i32[:], out_off: i64, bd: i32) {
    guard in_off >= 0 && in_off + 8 <= inp.len && out_off >= 0 && out_off + 8 <= out.len else { return; }
    var x0 = vp9_tx_clamp(inp[in_off + 7], bd);
    var x1 = vp9_tx_clamp(inp[in_off], bd);
    var x2 = vp9_tx_clamp(inp[in_off + 5], bd);
    var x3 = vp9_tx_clamp(inp[in_off + 2], bd);
    var x4 = vp9_tx_clamp(inp[in_off + 3], bd);
    var x5 = vp9_tx_clamp(inp[in_off + 4], bd);
    var x6 = vp9_tx_clamp(inp[in_off + 1], bd);
    var x7 = vp9_tx_clamp(inp[in_off + 6], bd);
    if (x0 | x1 | x2 | x3 | x4 | x5 | x6 | x7) == 0 {
        for k in 8 { out[out_off + k] = 0; }
        return;
    }
    let s0, s1 = vp9_adst_pair(x0, x1, 2, 30);
    let s2, s3 = vp9_adst_pair(x2, x3, 10, 22);
    let s4, s5 = vp9_adst_pair(x4, x5, 18, 14);
    let s6, s7 = vp9_adst_pair(x6, x7, 26, 6);
    x0 = vp9_dct_const_round(s0 + s4, bd);
    x1 = vp9_dct_const_round(s1 + s5, bd);
    x2 = vp9_dct_const_round(s2 + s6, bd);
    x3 = vp9_dct_const_round(s3 + s7, bd);
    x4 = vp9_dct_const_round(s0 - s4, bd);
    x5 = vp9_dct_const_round(s1 - s5, bd);
    x6 = vp9_dct_const_round(s2 - s6, bd);
    x7 = vp9_dct_const_round(s3 - s7, bd);

    let r4, r5 = vp9_adst_pair(x4, x5, 8, 24);
    let r6, r7 = vp9_adst_pair_rev(x6, x7, 24, 8);
    let y0 = vp9_tx_clamp(x0 + x2, bd);
    let y1 = vp9_tx_clamp(x1 + x3, bd);
    let d02 = vp9_tx_clamp(x0 - x2, bd);
    let d13 = vp9_tx_clamp(x1 - x3, bd);
    let y2, y3 = vp9_dct_half_rot(d02 + d13, d02 - d13, bd);
    let y4 = vp9_dct_const_round(r4 + r6, bd);
    let y5 = vp9_dct_const_round(r5 + r7, bd);
    let t6 = vp9_dct_const_round(r4 - r6, bd);
    let t7 = vp9_dct_const_round(r5 - r7, bd);
    let y6, y7 = vp9_dct_half_rot(t6 + t7, t6 - t7, bd);

    out[out_off] = y0;
    out[out_off + 1] = vp9_tx_clamp(-y4, bd);
    out[out_off + 2] = y6;
    out[out_off + 3] = vp9_tx_clamp(-y2, bd);
    out[out_off + 4] = y3;
    out[out_off + 5] = vp9_tx_clamp(-y7, bd);
    out[out_off + 6] = y5;
    out[out_off + 7] = vp9_tx_clamp(-y1, bd);
}

fn vp9_idct8_1d(inp: const i32[:], in_off: i64, out: i32[:], out_off: i64, bd: i32) {
    guard in_off >= 0 && in_off + 8 <= inp.len && out_off >= 0 && out_off + 8 <= out.len else { return; }
    let a0 = vp9_tx_clamp(inp[in_off], bd);
    let a1 = vp9_tx_clamp(inp[in_off + 2], bd);
    let a2 = vp9_tx_clamp(inp[in_off + 4], bd);
    let a3 = vp9_tx_clamp(inp[in_off + 6], bd);
    let b0, b1 = vp9_dct_half_rot(a0 + a2, a0 - a2, bd);
    let b2, b3 = vp9_dct_rot(a1, a3, 24, 8, bd);
    let c0 = vp9_tx_clamp(b0 + b3, bd);
    let c1 = vp9_tx_clamp(b1 + b2, bd);
    let c2 = vp9_tx_clamp(b1 - b2, bd);
    let c3 = vp9_tx_clamp(b0 - b3, bd);

    let p4, p7 = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 1], bd), vp9_tx_clamp(inp[in_off + 7], bd), 28, 4, bd);
    let p5, p6 = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 5], bd), vp9_tx_clamp(inp[in_off + 3], bd), 12, 20, bd);
    let q4 = vp9_tx_clamp(p4 + p5, bd);
    let q5 = vp9_tx_clamp(p4 - p5, bd);
    let q6 = vp9_tx_clamp(-p6 + p7, bd);
    let q7 = vp9_tx_clamp(p6 + p7, bd);
    let c5, c6 = vp9_dct_half_rot(q6 - q5, q5 + q6, bd);

    out[out_off] = vp9_tx_clamp(c0 + q7, bd);
    out[out_off + 1] = vp9_tx_clamp(c1 + c6, bd);
    out[out_off + 2] = vp9_tx_clamp(c2 + c5, bd);
    out[out_off + 3] = vp9_tx_clamp(c3 + q4, bd);
    out[out_off + 4] = vp9_tx_clamp(c3 - q4, bd);
    out[out_off + 5] = vp9_tx_clamp(c2 - c5, bd);
    out[out_off + 6] = vp9_tx_clamp(c1 - c6, bd);
    out[out_off + 7] = vp9_tx_clamp(c0 - q7, bd);
}

fn vp9_iadst16_stage1(x: i32[:], bd: i32) {
    guard x.len >= 16 else { return; }
    let s0, s1 = vp9_adst_pair(x[0], x[1], 1, 31);
    let s2, s3 = vp9_adst_pair(x[2], x[3], 5, 27);
    let s4, s5 = vp9_adst_pair(x[4], x[5], 9, 23);
    let s6, s7 = vp9_adst_pair(x[6], x[7], 13, 19);
    let s8, s9 = vp9_adst_pair(x[8], x[9], 17, 15);
    let s10, s11 = vp9_adst_pair(x[10], x[11], 21, 11);
    let s12, s13 = vp9_adst_pair(x[12], x[13], 25, 7);
    let s14, s15 = vp9_adst_pair(x[14], x[15], 29, 3);
    x[0] = vp9_dct_const_round(s0 + s8, bd);
    x[1] = vp9_dct_const_round(s1 + s9, bd);
    x[2] = vp9_dct_const_round(s2 + s10, bd);
    x[3] = vp9_dct_const_round(s3 + s11, bd);
    x[4] = vp9_dct_const_round(s4 + s12, bd);
    x[5] = vp9_dct_const_round(s5 + s13, bd);
    x[6] = vp9_dct_const_round(s6 + s14, bd);
    x[7] = vp9_dct_const_round(s7 + s15, bd);
    x[8] = vp9_dct_const_round(s0 - s8, bd);
    x[9] = vp9_dct_const_round(s1 - s9, bd);
    x[10] = vp9_dct_const_round(s2 - s10, bd);
    x[11] = vp9_dct_const_round(s3 - s11, bd);
    x[12] = vp9_dct_const_round(s4 - s12, bd);
    x[13] = vp9_dct_const_round(s5 - s13, bd);
    x[14] = vp9_dct_const_round(s6 - s14, bd);
    x[15] = vp9_dct_const_round(s7 - s15, bd);
}

fn vp9_iadst16_stage2(x: i32[:], bd: i32) {
    guard x.len >= 16 else { return; }
    for k in 4 {
        let a = x[k];
        let b = x[k + 4];
        x[k] = vp9_tx_clamp(a + b, bd);
        x[k + 4] = vp9_tx_clamp(a - b, bd);
    }
    let s8, s9 = vp9_adst_pair(x[8], x[9], 4, 28);
    let s10, s11 = vp9_adst_pair(x[10], x[11], 20, 12);
    let s12, s13 = vp9_adst_pair_rev(x[12], x[13], 28, 4);
    let s14, s15 = vp9_adst_pair_rev(x[14], x[15], 12, 20);
    x[8] = vp9_dct_const_round(s8 + s12, bd);
    x[9] = vp9_dct_const_round(s9 + s13, bd);
    x[10] = vp9_dct_const_round(s10 + s14, bd);
    x[11] = vp9_dct_const_round(s11 + s15, bd);
    x[12] = vp9_dct_const_round(s8 - s12, bd);
    x[13] = vp9_dct_const_round(s9 - s13, bd);
    x[14] = vp9_dct_const_round(s10 - s14, bd);
    x[15] = vp9_dct_const_round(s11 - s15, bd);
}

fn vp9_iadst16_stage34(x: i32[:], bd: i32) {
    guard x.len >= 16 else { return; }
    let s4, s5 = vp9_adst_pair(x[4], x[5], 8, 24);
    let s6, s7 = vp9_adst_pair_rev(x[6], x[7], 24, 8);
    let s12, s13 = vp9_adst_pair(x[12], x[13], 8, 24);
    let s14, s15 = vp9_adst_pair_rev(x[14], x[15], 24, 8);
    for k in 2 {
        let a0 = x[k];
        let b0 = x[k + 2];
        x[k] = vp9_tx_clamp(a0 + b0, bd);
        x[k + 2] = vp9_tx_clamp(a0 - b0, bd);
        let a1 = x[8 + k];
        let b1 = x[10 + k];
        x[8 + k] = vp9_tx_clamp(a1 + b1, bd);
        x[10 + k] = vp9_tx_clamp(a1 - b1, bd);
    }
    x[4] = vp9_dct_const_round(s4 + s6, bd);
    x[5] = vp9_dct_const_round(s5 + s7, bd);
    x[6] = vp9_dct_const_round(s4 - s6, bd);
    x[7] = vp9_dct_const_round(s5 - s7, bd);
    x[12] = vp9_dct_const_round(s12 + s14, bd);
    x[13] = vp9_dct_const_round(s13 + s15, bd);
    x[14] = vp9_dct_const_round(s12 - s14, bd);
    x[15] = vp9_dct_const_round(s13 - s15, bd);

    x[2], x[3] = vp9_dct_half_rot(-(x[2] + x[3]), x[2] - x[3], bd);
    x[6], x[7] = vp9_dct_half_rot(x[6] + x[7], x[7] - x[6], bd);
    x[10], x[11] = vp9_dct_half_rot(x[10] + x[11], x[11] - x[10], bd);
    x[14], x[15] = vp9_dct_half_rot(-(x[14] + x[15]), x[14] - x[15], bd);
}

fn vp9_iadst16_1d(inp: const i32[:], in_off: i64, out: i32[:], out_off: i64, bd: i32) {
    guard in_off >= 0 && in_off + 16 <= inp.len && out_off >= 0 && out_off + 16 <= out.len else { return; }
    var x:  i32[16] = [0; 16];
    var nz: i32     = 0;
    for k in 16 {
        let v = vp9_tx_clamp(inp[in_off + VP9_IADST16_PERM[k]], bd);
        x[k] = v;
        nz = nz | v;
    }
    if nz == 0 {
        for k in 16 { out[out_off + k] = 0; }
        return;
    }
    vp9_iadst16_stage1(x[..], bd);
    vp9_iadst16_stage2(x[..], bd);
    vp9_iadst16_stage34(x[..], bd);
    out[out_off] = vp9_tx_clamp(x[0], bd);
    out[out_off + 1] = vp9_tx_clamp(-x[8], bd);
    out[out_off + 2] = vp9_tx_clamp(x[12], bd);
    out[out_off + 3] = vp9_tx_clamp(-x[4], bd);
    out[out_off + 4] = vp9_tx_clamp(x[6], bd);
    out[out_off + 5] = vp9_tx_clamp(x[14], bd);
    out[out_off + 6] = vp9_tx_clamp(x[10], bd);
    out[out_off + 7] = vp9_tx_clamp(x[2], bd);
    out[out_off + 8] = vp9_tx_clamp(x[3], bd);
    out[out_off + 9] = vp9_tx_clamp(x[11], bd);
    out[out_off + 10] = vp9_tx_clamp(x[15], bd);
    out[out_off + 11] = vp9_tx_clamp(x[7], bd);
    out[out_off + 12] = vp9_tx_clamp(x[5], bd);
    out[out_off + 13] = vp9_tx_clamp(-x[13], bd);
    out[out_off + 14] = vp9_tx_clamp(x[9], bd);
    out[out_off + 15] = vp9_tx_clamp(-x[1], bd);
}

// Runs IDCT-16 stages 2..7 on s1[0..15] using s2[0..15] as scratch, leaving stage 7 result in s1[0..15].
fn vp9_idct16_core(s1: i32[:], s2: i32[:], bd: i32) {
    guard s1.len >= 16 && s2.len >= 16 else { return; }
    // Stage 2
    for k in 8 { s2[k] = s1[k]; }
    s2[8], s2[15] = vp9_dct_rot(s1[8], s1[15], 30, 2, bd);
    s2[9], s2[14] = vp9_dct_rot(s1[9], s1[14], 14, 18, bd);
    s2[10], s2[13] = vp9_dct_rot(s1[10], s1[13], 22, 10, bd);
    s2[11], s2[12] = vp9_dct_rot(s1[11], s1[12], 6, 26, bd);

    // Stage 3
    for k in 4 { s1[k] = s2[k]; }
    s1[4], s1[7] = vp9_dct_rot(s2[4], s2[7], 28, 4, bd);
    s1[5], s1[6] = vp9_dct_rot(s2[5], s2[6], 12, 20, bd);
    s1[8] = vp9_tx_clamp(s2[8] + s2[9], bd);
    s1[9] = vp9_tx_clamp(s2[8] - s2[9], bd);
    s1[10] = vp9_tx_clamp(-s2[10] + s2[11], bd);
    s1[11] = vp9_tx_clamp(s2[10] + s2[11], bd);
    s1[12] = vp9_tx_clamp(s2[12] + s2[13], bd);
    s1[13] = vp9_tx_clamp(s2[12] - s2[13], bd);
    s1[14] = vp9_tx_clamp(-s2[14] + s2[15], bd);
    s1[15] = vp9_tx_clamp(s2[14] + s2[15], bd);

    // Stage 4
    s2[0], s2[1] = vp9_dct_half_rot(s1[0] + s1[1], s1[0] - s1[1], bd);
    s2[2], s2[3] = vp9_dct_rot(s1[2], s1[3], 24, 8, bd);
    s2[4] = vp9_tx_clamp(s1[4] + s1[5], bd);
    s2[5] = vp9_tx_clamp(s1[4] - s1[5], bd);
    s2[6] = vp9_tx_clamp(-s1[6] + s1[7], bd);
    s2[7] = vp9_tx_clamp(s1[6] + s1[7], bd);
    s2[8] = s1[8];
    s2[15] = s1[15];
    s2[9], s2[14] = vp9_dct_rot_inv(s1[9], s1[14], 8, 24, bd);
    s2[10], s2[13] = vp9_dct_rot(-s1[10], s1[13], 24, 8, bd);
    s2[11] = s1[11];
    s2[12] = s1[12];

    // Stage 5
    s1[0] = vp9_tx_clamp(s2[0] + s2[3], bd);
    s1[1] = vp9_tx_clamp(s2[1] + s2[2], bd);
    s1[2] = vp9_tx_clamp(s2[1] - s2[2], bd);
    s1[3] = vp9_tx_clamp(s2[0] - s2[3], bd);
    s1[4] = s2[4];
    s1[5], s1[6] = vp9_dct_half_rot(s2[6] - s2[5], s2[5] + s2[6], bd);
    s1[7] = s2[7];
    s1[8] = vp9_tx_clamp(s2[8] + s2[11], bd);
    s1[9] = vp9_tx_clamp(s2[9] + s2[10], bd);
    s1[10] = vp9_tx_clamp(s2[9] - s2[10], bd);
    s1[11] = vp9_tx_clamp(s2[8] - s2[11], bd);
    s1[12] = vp9_tx_clamp(-s2[12] + s2[15], bd);
    s1[13] = vp9_tx_clamp(-s2[13] + s2[14], bd);
    s1[14] = vp9_tx_clamp(s2[13] + s2[14], bd);
    s1[15] = vp9_tx_clamp(s2[12] + s2[15], bd);

    // Stage 6
    for k in 4 {
        s2[k] = vp9_tx_clamp(s1[k] + s1[7 - k], bd);
        s2[7 - k] = vp9_tx_clamp(s1[k] - s1[7 - k], bd);
    }
    s2[8] = s1[8];
    s2[9] = s1[9];
    s2[10], s2[13] = vp9_dct_half_rot(s1[13] - s1[10], s1[10] + s1[13], bd);
    s2[11], s2[12] = vp9_dct_half_rot(s1[12] - s1[11], s1[11] + s1[12], bd);
    s2[14] = s1[14];
    s2[15] = s1[15];

    // Stage 7 (written into s1[0..15])
    for k in 8 {
        s1[k] = vp9_tx_clamp(s2[k] + s2[15 - k], bd);
        s1[15 - k] = vp9_tx_clamp(s2[k] - s2[15 - k], bd);
    }
}

fn vp9_idct16_1d(inp: const i32[:], in_off: i64, out: i32[:], out_off: i64, bd: i32) {
    guard in_off >= 0 && in_off + 16 <= inp.len && out_off >= 0 && out_off + 16 <= out.len else { return; }
    var s1: i32[16] = [0; 16];
    var s2: i32[16] = [0; 16];
    for k in 16 {
        s1[k] = vp9_tx_clamp(inp[in_off + VP9_IDCT16_EVEN_PERM[k]], bd);
    }
    vp9_idct16_core(s1[..], s2[..], bd);
    for k in 16 {
        out[out_off + k] = s1[k];
    }
}

fn vp9_idct32_stage1(inp: const i32[:], in_off: i64, s1: i32[:], bd: i32) {
    guard in_off >= 0 && in_off + 32 <= inp.len && s1.len >= 32 else { return; }
    for k in 16 {
        s1[k] = vp9_tx_clamp(inp[in_off + VP9_IDCT32_EVEN_PERM[k]], bd);
    }
    s1[16], s1[31] = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 1], bd), vp9_tx_clamp(inp[in_off + 31], bd), 31, 1, bd);
    s1[17], s1[30] = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 17], bd), vp9_tx_clamp(inp[in_off + 15], bd), 15, 17, bd);
    s1[18], s1[29] = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 9], bd), vp9_tx_clamp(inp[in_off + 23], bd), 23, 9, bd);
    s1[19], s1[28] = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 25], bd), vp9_tx_clamp(inp[in_off + 7], bd), 7, 25, bd);
    s1[20], s1[27] = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 5], bd), vp9_tx_clamp(inp[in_off + 27], bd), 27, 5, bd);
    s1[21], s1[26] = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 21], bd), vp9_tx_clamp(inp[in_off + 11], bd), 11, 21, bd);
    s1[22], s1[25] = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 13], bd), vp9_tx_clamp(inp[in_off + 19], bd), 19, 13, bd);
    s1[23], s1[24] = vp9_dct_rot(vp9_tx_clamp(inp[in_off + 29], bd), vp9_tx_clamp(inp[in_off + 3], bd), 3, 29, bd);
}

fn vp9_idct32_hi(s1: i32[:], s2: i32[:], bd: i32) {
    guard s1.len >= 32 && s2.len >= 32 else { return; }
    // Stage 2 high [16..31]
    for k in 4 {
        let b = 16 + k * 4;
        s2[b] = vp9_tx_clamp(s1[b] + s1[b + 1], bd);
        s2[b + 1] = vp9_tx_clamp(s1[b] - s1[b + 1], bd);
        s2[b + 2] = vp9_tx_clamp(-s1[b + 2] + s1[b + 3], bd);
        s2[b + 3] = vp9_tx_clamp(s1[b + 2] + s1[b + 3], bd);
    }
    // Stage 3 high
    s1[16] = s2[16];
    s1[31] = s2[31];
    s1[17], s1[30] = vp9_dct_rot_inv(s2[17], s2[30], 4, 28, bd);
    s1[18], s1[29] = vp9_dct_rot(-s2[18], s2[29], 28, 4, bd);
    s1[19] = s2[19];
    s1[20] = s2[20];
    s1[21], s1[26] = vp9_dct_rot_inv(s2[21], s2[26], 20, 12, bd);
    s1[22], s1[25] = vp9_dct_rot(-s2[22], s2[25], 12, 20, bd);
    s1[23] = s2[23];
    s1[24] = s2[24];
    s1[27] = s2[27];
    s1[28] = s2[28];

    // Stage 4 high
    s2[16] = vp9_tx_clamp(s1[16] + s1[19], bd);
    s2[17] = vp9_tx_clamp(s1[17] + s1[18], bd);
    s2[18] = vp9_tx_clamp(s1[17] - s1[18], bd);
    s2[19] = vp9_tx_clamp(s1[16] - s1[19], bd);
    s2[20] = vp9_tx_clamp(-s1[20] + s1[23], bd);
    s2[21] = vp9_tx_clamp(-s1[21] + s1[22], bd);
    s2[22] = vp9_tx_clamp(s1[21] + s1[22], bd);
    s2[23] = vp9_tx_clamp(s1[20] + s1[23], bd);
    s2[24] = vp9_tx_clamp(s1[24] + s1[27], bd);
    s2[25] = vp9_tx_clamp(s1[25] + s1[26], bd);
    s2[26] = vp9_tx_clamp(s1[25] - s1[26], bd);
    s2[27] = vp9_tx_clamp(s1[24] - s1[27], bd);
    s2[28] = vp9_tx_clamp(-s1[28] + s1[31], bd);
    s2[29] = vp9_tx_clamp(-s1[29] + s1[30], bd);
    s2[30] = vp9_tx_clamp(s1[29] + s1[30], bd);
    s2[31] = vp9_tx_clamp(s1[28] + s1[31], bd);

    // Stage 5 high
    s1[16] = s2[16];
    s1[17] = s2[17];
    s1[18], s1[29] = vp9_dct_rot_inv(s2[18], s2[29], 8, 24, bd);
    s1[19], s1[28] = vp9_dct_rot_inv(s2[19], s2[28], 8, 24, bd);
    s1[20], s1[27] = vp9_dct_rot(-s2[20], s2[27], 24, 8, bd);
    s1[21], s1[26] = vp9_dct_rot(-s2[21], s2[26], 24, 8, bd);
    for k in 4 { s1[22 + k] = s2[22 + k]; }
    s1[30] = s2[30];
    s1[31] = s2[31];

    // Stage 6 high
    for k in 4 {
        s2[16 + k] = vp9_tx_clamp(s1[16 + k] + s1[23 - k], bd);
        s2[23 - k] = vp9_tx_clamp(s1[16 + k] - s1[23 - k], bd);
        s2[24 + k] = vp9_tx_clamp(-s1[24 + k] + s1[31 - k], bd);
        s2[31 - k] = vp9_tx_clamp(s1[24 + k] + s1[31 - k], bd);
    }

    // Stage 7 high
    for k in 4 {
        s1[16 + k] = s2[16 + k];
        s1[28 + k] = s2[28 + k];
        s1[20 + k], s1[27 - k] = vp9_dct_half_rot(s2[27 - k] - s2[20 + k], s2[20 + k] + s2[27 - k], bd);
    }
}

fn vp9_idct32_1d(inp: const i32[:], in_off: i64, out: i32[:], out_off: i64, bd: i32) {
    guard in_off >= 0 && in_off + 32 <= inp.len && out_off >= 0 && out_off + 32 <= out.len else { return; }
    var s1: i32[32] = [0; 32];
    var s2: i32[32] = [0; 32];
    vp9_idct32_stage1(inp, in_off, s1[..], bd);
    vp9_idct16_core(s1[..], s2[..], bd);
    vp9_idct32_hi(s1[..], s2[..], bd);
    for k in 16 {
        out[out_off + k] = vp9_tx_clamp(s1[k] + s1[31 - k], bd);
        out[out_off + 31 - k] = vp9_tx_clamp(s1[k] - s1[31 - k], bd);
    }
}

fn vp9_tx_1d(n: i64, is_adst: bool, inp: const i32[:], in_off: i64, out: i32[:], out_off: i64, bd: i32) {
    if n == 4 {
        if is_adst { vp9_iadst4_1d(inp, in_off, out, out_off, bd); } else { vp9_idct4_1d(inp, in_off, out, out_off, bd); }
    } else if n == 8 {
        if is_adst { vp9_iadst8_1d(inp, in_off, out, out_off, bd); } else { vp9_idct8_1d(inp, in_off, out, out_off, bd); }
    } else if n == 16 {
        if is_adst { vp9_iadst16_1d(inp, in_off, out, out_off, bd); } else { vp9_idct16_1d(inp, in_off, out, out_off, bd); }
    } else {
        vp9_idct32_1d(inp, in_off, out, out_off, bd);
    }
}

fn vp9_row_nonzero(inp: const i32[:], off: i64, n: i64) -> bool {
    guard n >= 0 && off >= 0 && off + n <= inp.len else { return false; }
    var acc: i32 = 0;
    for k in n { acc = acc | inp[off + k]; }
    return acc != 0;
}

fn vp9_idct_dc_add(plane: u16[:], off: i64, stride: i64, dc: i32, n: i64, shift: i32, bd: i32) {
    guard n > 0 && stride >= n && off >= 0 && off + (n - 1) * stride + n <= plane.len else { return; }
    let c16:  i64 = VP9_COSPI[16];
    let dc64: i64 = vp9_tx_clamp(dc, bd);
    var out: i64 = vp9_dct_const_round(dc64 * c16, bd);
    out = vp9_dct_const_round(out * c16, bd);
    let a1 = vp9_round_pow2(out as! i32, shift);
    for r in n {
        let ro = off + r * stride;
        for c in n {
            plane[ro + c] = vp9_clip_pixel_add(plane[ro + c], a1, bd);
        }
    }
}

fn vp9_txfm_2d_add(
    plane:       u16[:],
    off:         i64,
    stride:      i64,
    inp:         const i32[:],
    n:           i64,
    shift:       i32,
    active_rows: i64,
    row_adst:    bool,
    col_adst:    bool,
    bd:          i32,
) {
    guard (n == 4 || n == 8 || n == 16 || n == 32) && active_rows >= 0 && active_rows <= n else { return; }
    guard stride >= n && off >= 0 && off + (n - 1) * stride + n <= plane.len && inp.len >= n * n else { return; }
    var out:     i32[1024] = [0; 1024];
    var tmp_in:  i32[32]   = [0; 32];
    var tmp_out: i32[32]   = [0; 32];

    for r in active_rows {
        let ro = r * n;
        if vp9_row_nonzero(inp, ro, n) {
            vp9_tx_1d(n, row_adst, inp, ro, out[..], ro, bd);
        }
    }
    for c in n {
        for r in n { tmp_in[r] = out[r * n + c]; }
        vp9_tx_1d(n, col_adst, tmp_in[..], 0, tmp_out[..], 0, bd);
        for r in n {
            let delta = vp9_round_pow2(tmp_out[r], shift);
            let po = off + r * stride + c;
            plane[po] = vp9_clip_pixel_add(plane[po], delta, bd);
        }
    }
}

fn vp9_dct_active_rows(tx_size: i32, eob: i32, n: i64) -> i64 {
    if tx_size == VP9_TX_8X8 && eob <= 12 { return 4; }
    if tx_size == VP9_TX_16X16 {
        return if eob <= 10 { 4 } else if eob <= 38 { 8 } else { n };
    }
    if tx_size == VP9_TX_32X32 {
        return if eob <= 34 { 8 } else if eob <= 135 { 16 } else { n };
    }
    return n;
}

fn vp9_inv_txfm_scalar_add_u16(
    plane:    u16[:],
    off:      i64,
    stride:   i64,
    inp:      const i32[:],
    tx_size:  i32,
    tx_type:  i32,
    lossless: bool,
    eob:      i32,
    n:        i64,
    shift:    i32,
    bd:       i32,
) {
    if lossless && tx_size == VP9_TX_4X4 {
        vp9_iwht4x4_add(plane, off, stride, inp, eob, bd);
        return;
    }
    if tx_type == VP9_DCT_DCT && eob == 1 {
        vp9_idct_dc_add(plane, off, stride, inp[0], n, shift, bd);
        return;
    }
    let active_rows = if tx_type == VP9_DCT_DCT { vp9_dct_active_rows(tx_size, eob, n) } else { n };
    let eff_type = if tx_size == VP9_TX_32X32 { VP9_DCT_DCT } else { tx_type };
    vp9_txfm_2d_add(plane, off, stride, inp, n, shift, active_rows, (eff_type & 2) != 0, (eff_type & 1) != 0, bd);
}

// Applies the VP9 inverse transform indicated by `tx_size`, `tx_type`, and `lossless`
// to raster coefficients `inp[0 .. N*N]` and adds clamped pixels onto `plane` at `off`.
fn vp9_inv_txfm_add_u16(
    plane:    u16[:],
    off:      i64,
    stride:   i64,
    inp:      const i32[:],
    tx_size:  i32,
    tx_type:  i32,
    lossless: bool,
    eob:      i32,
    bd:       i32,
) {
    guard eob > 0 && tx_size >= 0 && tx_size <= 3 else { return; }
    let n: i64 = 4 << tx_size;
    guard stride >= n && off >= 0 && off + (n - 1) * stride + n <= plane.len && inp.len >= n * n else {
        return;
    }
    if simd_enabled() {
        ktv_vp9_inv_txfm_add_u16(
            plane, off, stride, inp, tx_size, tx_type, if lossless { 1 } else { 0 }, eob, bd,
        );
        return;
    }
    vp9_inv_txfm_scalar_add_u16(
        plane, off, stride, inp, tx_size, tx_type, lossless, eob, n, VP9_TX_SHIFT_BY_SIZE[tx_size], bd,
    );
}

fn vp9_iwht4x4_add_u8(plane: u8[:], off: i64, stride: i64, inp: const i32[:], eob: i32) {
    guard inp.len >= 16 && stride >= 4 && off >= 0 && off + 3 * stride + 4 <= plane.len else { return; }
    if eob <= 1 {
        let a0 = vp9_tx_clamp(inp[0], 8) >> 2;
        let e0 = a0 >> 1;
        let r0 = vp9_tx_clamp(a0 - e0, 8);
        let re = vp9_tx_clamp(e0, 8);
        for c in 4 {
            let v = if c == 0 { r0 } else { re };
            let ce = v >> 1;
            let ca = v - ce;
            plane[off + c] = vp9_clip_pixel_add_u8(plane[off + c], ca);
            plane[off + stride + c] = vp9_clip_pixel_add_u8(plane[off + stride + c], ce);
            plane[off + 2 * stride + c] = vp9_clip_pixel_add_u8(plane[off + 2 * stride + c], ce);
            plane[off + 3 * stride + c] = vp9_clip_pixel_add_u8(plane[off + 3 * stride + c], ce);
        }
        return;
    }
    var tmp: i32[16] = [0; 16];
    for r in 4 {
        let b = r * 4;
        let o0, o1, o2, o3 = vp9_wht4_1d(
            vp9_tx_clamp(inp[b], 8) >> 2,
            vp9_tx_clamp(inp[b + 1], 8) >> 2,
            vp9_tx_clamp(inp[b + 2], 8) >> 2,
            vp9_tx_clamp(inp[b + 3], 8) >> 2,
            8,
        );
        tmp[b] = o0;
        tmp[b + 1] = o1;
        tmp[b + 2] = o2;
        tmp[b + 3] = o3;
    }
    for c in 4 {
        let o0, o1, o2, o3 = vp9_wht4_1d(tmp[c], tmp[4 + c], tmp[8 + c], tmp[12 + c], 8);
        plane[off + c] = vp9_clip_pixel_add_u8(plane[off + c], o0);
        plane[off + stride + c] = vp9_clip_pixel_add_u8(plane[off + stride + c], o1);
        plane[off + 2 * stride + c] = vp9_clip_pixel_add_u8(plane[off + 2 * stride + c], o2);
        plane[off + 3 * stride + c] = vp9_clip_pixel_add_u8(plane[off + 3 * stride + c], o3);
    }
}

fn vp9_idct_dc_add_u8(plane: u8[:], off: i64, stride: i64, dc: i32, n: i64, shift: i32) {
    guard n > 0 && stride >= n && off >= 0 && off + (n - 1) * stride + n <= plane.len else { return; }
    let c16:  i64 = VP9_COSPI[16];
    let dc64: i64 = vp9_tx_clamp(dc, 8);
    var out: i64 = vp9_dct_const_round(dc64 * c16, 8);
    out = vp9_dct_const_round(out * c16, 8);
    let a1 = vp9_round_pow2(out as! i32, shift);
    for r in n {
        let ro = off + r * stride;
        for c in n {
            plane[ro + c] = vp9_clip_pixel_add_u8(plane[ro + c], a1);
        }
    }
}

fn vp9_txfm_2d_add_u8(
    plane:       u8[:],
    off:         i64,
    stride:      i64,
    inp:         const i32[:],
    n:           i64,
    shift:       i32,
    active_rows: i64,
    row_adst:    bool,
    col_adst:    bool,
) {
    guard (n == 4 || n == 8 || n == 16 || n == 32) && active_rows >= 0 && active_rows <= n else { return; }
    guard stride >= n && off >= 0 && off + (n - 1) * stride + n <= plane.len && inp.len >= n * n else { return; }
    var out:     i32[1024] = [0; 1024];
    var tmp_in:  i32[32]   = [0; 32];
    var tmp_out: i32[32]   = [0; 32];

    for r in active_rows {
        let ro = r * n;
        if vp9_row_nonzero(inp, ro, n) {
            vp9_tx_1d(n, row_adst, inp, ro, out[..], ro, 8);
        }
    }
    for c in n {
        for r in n { tmp_in[r] = out[r * n + c]; }
        vp9_tx_1d(n, col_adst, tmp_in[..], 0, tmp_out[..], 0, 8);
        for r in n {
            let delta = vp9_round_pow2(tmp_out[r], shift);
            let po = off + r * stride + c;
            plane[po] = vp9_clip_pixel_add_u8(plane[po], delta);
        }
    }
}

fn vp9_inv_txfm_scalar_add_u8(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    inp:      const i32[:],
    tx_size:  i32,
    tx_type:  i32,
    lossless: bool,
    eob:      i32,
    n:        i64,
    shift:    i32,
) {
    if lossless && tx_size == VP9_TX_4X4 {
        vp9_iwht4x4_add_u8(plane, off, stride, inp, eob);
        return;
    }
    if tx_type == VP9_DCT_DCT && eob == 1 {
        vp9_idct_dc_add_u8(plane, off, stride, inp[0], n, shift);
        return;
    }
    let active_rows = if tx_type == VP9_DCT_DCT { vp9_dct_active_rows(tx_size, eob, n) } else { n };
    let eff_type = if tx_size == VP9_TX_32X32 { VP9_DCT_DCT } else { tx_type };
    vp9_txfm_2d_add_u8(plane, off, stride, inp, n, shift, active_rows, (eff_type & 2) != 0, (eff_type & 1) != 0);
}

// Native 8-bit `u8[:]` inverse transform and residual add (Profile 0/1 fast path & tests).
fn vp9_inv_txfm_add(
    plane:    u8[:],
    off:      i64,
    stride:   i64,
    inp:      const i32[:],
    tx_size:  i32,
    tx_type:  i32,
    lossless: bool,
    eob:      i32,
) {
    guard eob > 0 && tx_size >= 0 && tx_size <= 3 else { return; }
    let n: i64 = 4 << tx_size;
    guard stride >= n && off >= 0 && off + (n - 1) * stride + n <= plane.len && inp.len >= n * n else {
        return;
    }
    if simd_enabled() {
        ktv_vp9_inv_txfm_add_u8(
            plane, off, stride, inp, tx_size, tx_type, if lossless { 1 } else { 0 }, eob,
        );
        return;
    }
    vp9_inv_txfm_scalar_add_u8(
        plane, off, stride, inp, tx_size, tx_type, lossless, eob, n, VP9_TX_SHIFT_BY_SIZE[tx_size],
    );
}
