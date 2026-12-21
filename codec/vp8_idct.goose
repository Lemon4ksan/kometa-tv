// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

extern fn ktv_vp8_walsh4x4(inp: const i16[:], out: i16[:]) = "ktv_vp8_walsh4x4";
extern fn ktv_vp8_idct_add(
    recon:     u8[:],
    recon_off: i64,
    pred:      const u8[:],
    pred_off:  i64,
    stride:    i64,
    coeffs:    const i16[:],
) = "ktv_vp8_idct_add";
extern fn ktv_vp8_dc_only_add(
    recon:     u8[:],
    recon_off: i64,
    pred:      const u8[:],
    pred_off:  i64,
    stride:    i64,
    dc:        i16,
) = "ktv_vp8_dc_only_add";
extern fn ktv_vp8_reconstruct_y2_blocks(
    plane_y: u8[:],
    y_off:   i64,
    stride:  i64,
    coeffs:  i16[:],
    c_base:  i64,
    eobs:    const i32[:],
    e_base:  i64,
) = "ktv_vp8_reconstruct_y2_blocks";
extern fn ktv_vp8_apply_uv_residuals(
    plane_u: u8[:],
    plane_v: u8[:],
    uv_off:  i64,
    stride:  i64,
    coeffs:  const i16[:],
    c_base:  i64,
    eobs:    const i32[:],
    e_base:  i64,
) = "ktv_vp8_apply_uv_residuals";

const VP8_COSPI8SQRT2MINUS1: i32 = 20091;
const VP8_SINPI8SQRT2:       i32 = 35468;

// RFC 6386 Section 14.3 4x4 Walsh-Hadamard inverse transform on Y2 DC coefficients.
fn vp8_walsh4x4(input: const i16[:], out: i16[:]) {
    guard input.len >= 16 && out.len >= 16 else { return; }
    if simd_enabled() {
        ktv_vp8_walsh4x4(input, out);
        return;
    }
    var tmp: i16[16] = [0; 16];
    for i in 4 {
        let i0: i32 = input[i];
        let i1: i32 = input[i + 4];
        let i2: i32 = input[i + 8];
        let i3: i32 = input[i + 12];
        let a1 = i0 + i3;
        let b1 = i1 + i2;
        let c1 = i1 - i2;
        let d1 = i0 - i3;
        tmp[i] = (a1 + b1) as! i16;
        tmp[i + 4] = (c1 + d1) as! i16;
        tmp[i + 8] = (a1 - b1) as! i16;
        tmp[i + 12] = (d1 - c1) as! i16;
    }
    for i in 4 {
        let r = i * 4;
        let t0: i32 = tmp[r];
        let t1: i32 = tmp[r + 1];
        let t2: i32 = tmp[r + 2];
        let t3: i32 = tmp[r + 3];
        let a1 = t0 + t3;
        let b1 = t1 + t2;
        let c1 = t1 - t2;
        let d1 = t0 - t3;
        out[r] = ((a1 + b1 + 3) >> 3) as! i16;
        out[r + 1] = ((c1 + d1 + 3) >> 3) as! i16;
        out[r + 2] = ((a1 - b1 + 3) >> 3) as! i16;
        out[r + 3] = ((d1 - c1 + 3) >> 3) as! i16;
    }
}

fn vp8_idct_columns(coeffs: const i16[:], tmp: i16[:]) {
    guard coeffs.len >= 16 && tmp.len >= 16 else { return; }
    for i in 4 {
        let c0: i32 = coeffs[i];
        let c1: i32 = coeffs[i + 4];
        let c2: i32 = coeffs[i + 8];
        let c3: i32 = coeffs[i + 12];
        let a1 = c0 + c2;
        let b1 = c0 - c2;
        let t1a = (c1 * VP8_SINPI8SQRT2) >> 16;
        let t2a = c3 + ((c3 * VP8_COSPI8SQRT2MINUS1) >> 16);
        let d_c1 = t1a - t2a;
        let t1b = c1 + ((c1 * VP8_COSPI8SQRT2MINUS1) >> 16);
        let t2b = (c3 * VP8_SINPI8SQRT2) >> 16;
        let d_d1 = t1b + t2b;
        tmp[i] = (a1 + d_d1) as! i16;
        tmp[i + 12] = (a1 - d_d1) as! i16;
        tmp[i + 4] = (b1 + d_c1) as! i16;
        tmp[i + 8] = (b1 - d_c1) as! i16;
    }
}

// RFC 6386 Section 14.2 4x4 inverse DCT added onto `pred` and stored into `recon`.
fn vp8_idct_add(
    recon:     u8[:],
    recon_off: i64,
    pred:      const u8[:],
    pred_off:  i64,
    stride:    i64,
    coeffs:    const i16[:],
) {
    guard stride >= 4 && coeffs.len >= 16 else { return; }
    let span = stride * 3 + 4;
    guard recon_off >= 0 && recon_off + span <= recon.len else { return; }
    guard pred_off >= 0 && pred_off + span <= pred.len else { return; }
    if simd_enabled() {
        ktv_vp8_idct_add(recon, recon_off, pred, pred_off, stride, coeffs);
        return;
    }

    var tmp: i16[16] = [0; 16];
    vp8_idct_columns(coeffs, tmp[..]);

    for row in 4 {
        let k = row * 4;
        let t0: i32 = tmp[k];
        let t1: i32 = tmp[k + 1];
        let t2: i32 = tmp[k + 2];
        let t3: i32 = tmp[k + 3];
        let a1 = t0 + t2;
        let b1 = t0 - t2;
        let c1 = ((t1 * VP8_SINPI8SQRT2) >> 16) - (t3 + ((t3 * VP8_COSPI8SQRT2MINUS1) >> 16));
        let d1 = (t1 + ((t1 * VP8_COSPI8SQRT2MINUS1) >> 16)) + ((t3 * VP8_SINPI8SQRT2) >> 16);
        let ro = recon_off + row * stride;
        let po = pred_off + row * stride;
        let p0: i32 = pred[po];
        let p1: i32 = pred[po + 1];
        let p2: i32 = pred[po + 2];
        let p3: i32 = pred[po + 3];
        recon[ro] = clamp_u8(p0 + ((a1 + d1 + 4) >> 3));
        recon[ro + 1] = clamp_u8(p1 + ((b1 + c1 + 4) >> 3));
        recon[ro + 2] = clamp_u8(p2 + ((b1 - c1 + 4) >> 3));
        recon[ro + 3] = clamp_u8(p3 + ((a1 - d1 + 4) >> 3));
    }
}

// Fast-path 4x4 residual addition when only coefficient[0] (DC) is non-zero.
inline fn vp8_dc_only_add(
    recon:     u8[:],
    recon_off: i64,
    pred:      const u8[:],
    pred_off:  i64,
    stride:    i64,
    dc:        i16,
) {
    guard stride >= 4 else { return; }
    let span = stride * 3 + 4;
    guard recon_off >= 0 && recon_off + span <= recon.len else { return; }
    guard pred_off >= 0 && pred_off + span <= pred.len else { return; }
    if simd_enabled() {
        ktv_vp8_dc_only_add(recon, recon_off, pred, pred_off, stride, dc);
        return;
    }
    let dci:  i32 = dc;
    let diff: i32 = (dci + 4) >> 3;
    for row in 4 {
        let ro = recon_off + row * stride;
        let po = pred_off + row * stride;
        for col in 4 {
            let p: i32 = pred[po + col];
            recon[ro + col] = clamp_u8(p + diff);
        }
    }
}
