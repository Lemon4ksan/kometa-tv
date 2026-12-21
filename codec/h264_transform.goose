// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 integer inverse transforms and inverse quantization:
// 4x4 and 8x8 residual IDCT, 4x4 Intra_16x16 DC Hadamard, 2x2 chroma DC Hadamard,
// and LevelScale4x4/LevelScale8x8 dequantization (Section 8.5.9 - 8.5.13).
namespace kometa_video;

extern fn ktv_h264_idct4x4_add_inplace(
    plane:  u8[:],
    off:    i64,
    stride: i64,
    c:      const i32[:],
) = "ktv_h264_idct4x4_add_inplace";

extern fn ktv_h264_idct8x8_add_inplace(
    plane:  u8[:],
    off:    i64,
    stride: i64,
    c:      const i32[:],
) = "ktv_h264_idct8x8_add_inplace";

// Derives chroma quantization parameter QPc (0..39) from luma QPy and offset (Table 8-15).
checkfree inline fn h264_chroma_qp(qp_y: i32, offset: i32) -> i32 {
    var qpi: i64 = (qp_y as! i64) + offset;
    if qpi < 0 { qpi = 0; }
    if qpi > 51 { qpi = 51; }
    let qpc: i32 = H264_QPC_TABLE[qpi];
    return qpc;
}

// Inverse quantizes scan-order 4x4 levels into `dst_raster[0..16]` with raster `weight_scale[0..16]`.
// Assumes flat `16` scaling when `weight_scale.len < 16`.
// When `preserve_dc` is true, `dst_raster[0]` (already holding Hadamard DC) is kept intact.
checkfree inline fn h264_dequant_4x4_scale_prod(prod: i64, qp_per: i32) -> i32 {
    let scaled: i64 = if qp_per >= 4 {
        prod << (qp_per - 4)
    } else {
        let half: i64 = 1 << (3 - qp_per);
        (prod + half) >> (4 - qp_per)
    };
    return scaled as! i32;
}

checkfree inline fn h264_dequant_4x4_ws_step(
    scan_levels:  const i16[:],
    dst_raster:   i32[:],
    weight_scale: const u8[:],
    rem_base:     i64,
    qp_per:       i32,
    k:            i64,
) {
    guard k >= 0 && k < 16 && scan_levels.len >= 16 && dst_raster.len >= 16 else { return; }
    guard rem_base >= 0 && rem_base + 3 <= H264_DEQUANT_4X4_NORM.len else { return; }
    let rpos: i64 = H264_ZIGZAG_4X4[k];
    guard rpos >= 0 && rpos < 16 else { return; }
    let cat: i64 = H264_POS_PARITY_CAT[rpos];
    guard cat >= 0 && cat < 3 else { return; }
    let norm: i64 = H264_DEQUANT_4X4_NORM[rem_base + cat];
    let ws:   i64 = if weight_scale.len >= 16 { weight_scale[rpos] } else { 16 };
    let lvl:  i64 = scan_levels[k];
    dst_raster[rpos] = h264_dequant_4x4_scale_prod(lvl * ws * norm, qp_per);
}

checkfree fn h264_dequant_4x4_ws(
    scan_levels:  const i16[:],
    dst_raster:   i32[:],
    qp:           i32,
    preserve_dc:  bool,
    weight_scale: const u8[:],
) {
    guard scan_levels.len >= 16 && dst_raster.len >= 16 && qp >= 0 && qp <= 51 else { return; }
    let qp_per:   i32 = qp / 6;
    let rem_base: i64 = (qp % 6) * 3;
    guard rem_base >= 0 && rem_base + 3 <= H264_DEQUANT_4X4_NORM.len else { return; }
    let start: i64 = if preserve_dc { 1 } else { 0 };
    for k in start..16 {
        h264_dequant_4x4_ws_step(scan_levels, dst_raster, weight_scale, rem_base, qp_per, k);
    }
}

// Inverse quantizes scan-order 4x4 levels into `dst_raster[0..16]` with flat scaling (16).
// When `preserve_dc` is true, `dst_raster[0]` (already holding Hadamard DC) is kept intact.
fn h264_dequant_4x4(scan_levels: const i16[:], dst_raster: i32[:], qp: i32, preserve_dc: bool) {
    var empty: u8[1] = [16];
    h264_dequant_4x4_ws(scan_levels, dst_raster, qp, preserve_dc, empty[0..0]);
}

// Inverse quantizes scan-order 8x8 levels into `dst_raster[0..64]` (ITU-T Section 8.5.11.1).
// Assumes flat `16` scaling when `weight_scale.len < 64`.
checkfree fn h264_dequant_8x8(
    scan_levels:  const i16[:],
    dst_raster:   i32[:],
    qp:           i32,
    weight_scale: const u8[:],
) {
    guard scan_levels.len >= 64 && dst_raster.len >= 64 && qp >= 0 && qp <= 51 else { return; }
    let qp_per:   i32 = qp / 6;
    let rem_base: i64 = (qp % 6) * 6;
    guard rem_base >= 0 && rem_base + 6 <= H264_DEQUANT_8X8_NORM.len else { return; }
    for k in 64 {
        let rpos: i64 = H264_ZIGZAG_8X8[k];
        guard rpos >= 0 && rpos < 64 else { return; }
        let cat: i64 = H264_POS_PARITY_CAT_8X8[rpos];
        guard cat >= 0 && cat < 6 else { return; }
        let norm: i64 = H264_DEQUANT_8X8_NORM[rem_base + cat];
        let ws:   i64 = if weight_scale.len >= 64 { weight_scale[rpos] } else { 16 };
        let lvl:  i64 = scan_levels[k];
        let prod: i64 = lvl * ws * norm;
        let scaled: i64 = if qp_per >= 6 {
            prod << (qp_per - 6)
        } else {
            let half: i64 = 1 << (5 - qp_per);
            (prod + half) >> (6 - qp_per)
        };
        dst_raster[rpos] = scaled as! i32;
    }
}

fn h264_hadamard4_1d(a: i32, b: i32, c: i32, d: i32) -> i32, i32, i32, i32 {
    let s0 = a + d;
    let s1 = a - d;
    let s2 = b + c;
    let s3 = b - c;
    return s0 + s2, s1 + s3, s0 - s2, s1 - s3;
}

// Inverse 4x4 Hadamard transform and dequantization for Intra_16x16 luma DC coefficients
// using scaling factor `ws0 = weightScale4x4(0, 0)` (Section 8.5.12.1).
fn h264_hadamard4x4_dc_ws(dc_scan: const i16[:], dst_dc: i32[:], qp_y: i32, ws0: i32) {
    guard dc_scan.len >= 16 && dst_dc.len >= 16 && qp_y >= 0 && qp_y <= 51 else { return; }
    var tmp: i32[16] = [0; 16];
    for k in 16 {
        let rpos: i64 = H264_ZIGZAG_4X4[k];
        guard rpos >= 0 && rpos < 16 else { return; }
        tmp[rpos] = dc_scan[k];
    }
    var hor: i32[16] = [0; 16];
    for r in 4 {
        let b = r * 4;
        let x0, x1, x2, x3 = h264_hadamard4_1d(tmp[b], tmp[b + 1], tmp[b + 2], tmp[b + 3]);
        hor[b] = x0;
        hor[b + 1] = x1;
        hor[b + 2] = x2;
        hor[b + 3] = x3;
    }
    let norm:   i64 = H264_DEQUANT_4X4_NORM[(qp_y % 6) * 3];
    let ws:     i64 = ws0;
    let ls:     i64 = norm * ws;
    let qp_per: i32 = qp_y / 6;
    for c in 4 {
        let y0, y1, y2, y3 = h264_hadamard4_1d(hor[c], hor[4 + c], hor[8 + c], hor[12 + c]);
        var col: i32[4] = [y0, y1, y2, y3];
        for r in 4 {
            let cr: i64 = col[r];
            let scaled: i64 = if qp_per >= 6 {
                (cr * ls) << (qp_per - 6)
            } else {
                let half: i64 = 1 << (5 - qp_per);
                (cr * ls + half) >> (6 - qp_per)
            };
            dst_dc[r * 4 + c] = scaled as! i32;
        }
    }
}

// Inverse 4x4 Hadamard transform and dequantization for Intra_16x16 luma DC coefficients (flat 16).
// Reads 16 scan-ordered DC levels (`dc_scan`) and writes raster `dst_dc[0..16]`.
fn h264_hadamard4x4_dc(dc_scan: const i16[:], dst_dc: i32[:], qp_y: i32) {
    h264_hadamard4x4_dc_ws(dc_scan, dst_dc, qp_y, 16);
}

// Inverse 2x2 Hadamard transform and dequantization for 4:2:0 chroma DC coefficients
// using scaling factor `ws0 = weightScale4x4(0, 0)` (Section 8.5.12.1).
fn h264_hadamard2x2_dc_ws(dc_in: const i16[:], dst_dc: i32[:], qp_c: i32, ws0: i32) {
    guard dc_in.len >= 4 && dst_dc.len >= 4 && qp_c >= 0 && qp_c <= 51 else { return; }
    let c0: i32 = dc_in[0];
    let c1: i32 = dc_in[1];
    let c2: i32 = dc_in[2];
    let c3: i32 = dc_in[3];
    let g0 = c0 + c1;
    let g1 = c0 - c1;
    let g2 = c2 + c3;
    let g3 = c2 - c3;
    var f: i32[4] = [g0 + g2, g1 + g3, g0 - g2, g1 - g3];

    let norm:   i64 = H264_DEQUANT_4X4_NORM[(qp_c % 6) * 3];
    let ws:     i64 = ws0;
    let ls:     i64 = norm * ws;
    let qp_per: i32 = qp_c / 6;
    for i in 4 {
        let fi: i64 = f[i];
        let v:  i64 = ((fi * ls) << qp_per) >> 5;
        dst_dc[i] = v as! i32;
    }
}

// Inverse 2x2 Hadamard transform and dequantization for 4:2:0 chroma DC coefficients (flat 16).
fn h264_hadamard2x2_dc(dc_in: const i16[:], dst_dc: i32[:], qp_c: i32) {
    h264_hadamard2x2_dc_ws(dc_in, dst_dc, qp_c, 16);
}

// Computes the 16 spatial residuals from raster-order dequantized `c[0..16]` (Section 8.5.12.2).
fn h264_idct4x4_residuals(c: const i32[:], out_res: i32[:]) {
    guard c.len >= 16 && out_res.len >= 16 else { return; }
    var hor: i32[16] = [0; 16];
    for r in 4 {
        let b = r * 4;
        let d0 = c[b];
        let d1 = c[b + 1];
        let d2 = c[b + 2];
        let d3 = c[b + 3];
        let e0 = d0 + d2;
        let e1 = d0 - d2;
        let e2 = (d1 >> 1) - d3;
        let e3 = d1 + (d3 >> 1);
        hor[b] = e0 + e3;
        hor[b + 1] = e1 + e2;
        hor[b + 2] = e1 - e2;
        hor[b + 3] = e0 - e3;
    }
    for col in 4 {
        let g0 = hor[col];
        let g1 = hor[4 + col];
        let g2 = hor[8 + col];
        let g3 = hor[12 + col];
        let h0 = g0 + g2;
        let h1 = g0 - g2;
        let h2 = (g1 >> 1) - g3;
        let h3 = g1 + (g3 >> 1);
        out_res[col] = (h0 + h3 + 32) >> 6;
        out_res[4 + col] = (h1 + h2 + 32) >> 6;
        out_res[8 + col] = (h1 - h2 + 32) >> 6;
        out_res[12 + col] = (h0 - h3 + 32) >> 6;
    }
}

checkfree fn h264_idct4x4_add_inplace_scalar(plane: u8[:], off: i64, stride: i64, c: const i32[:]) {
    var res: i32[16] = [0; 16];
    h264_idct4x4_residuals(c, res[..]);
    for r in 4 {
        let ro = off + r * stride;
        let re = ro + 4;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let row = plane[ro..re];
        let rb = r * 4;
        guard row.len >= 4 else { return; }
        for col in 4 {
            let p: i32 = row[col];
            row[col] = clamp_u8(p + res[rb + col]);
        }
    }
}

// Adds 4x4 residual from raster-order dequantized `c[0..16]` directly onto prediction pixels in `plane`.
checkfree inline fn h264_idct4x4_add_inplace_ex(plane: u8[:], off: i64, stride: i64, c: const i32[:], simd_on: bool) {
    guard c.len >= 16 && stride >= 4 && off >= 0 && off + 3 * stride + 4 <= plane.len else { return; }
    if simd_on {
        ktv_h264_idct4x4_add_inplace(plane, off, stride, c);
        return;
    }
    h264_idct4x4_add_inplace_scalar(plane, off, stride, c);
}

fn h264_idct4x4_add_inplace(plane: u8[:], off: i64, stride: i64, c: const i32[:]) {
    h264_idct4x4_add_inplace_ex(plane, off, stride, c, simd_enabled());
}

// Fast path adding a single DC-only 4x4 residual `(dc + 32) >> 6` in-place.
checkfree inline fn h264_idct4x4_dc_add_inplace(plane: u8[:], off: i64, stride: i64, dc: i32) {
    guard stride >= 4 && off >= 0 && off + 3 * stride + 4 <= plane.len else { return; }
    let delta: i32 = (((dc as! i64) + 32) >> 6) as! i32;
    if delta == 0 { return; }
    for r in 4 {
        let ro = off + r * stride;
        let re = ro + 4;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let row = plane[ro..re];
        guard row.len >= 4 else { return; }
        for col in 4 {
            let p: i32 = row[col];
            row[col] = clamp_u8(p + delta);
        }
    }
}

// 1D 8-point integer inverse DCT butterfly (ITU-T H.264 Section 8.5.13.2).
fn h264_idct8_1d(
    d0:  i32,
    d1:  i32,
    d2:  i32,
    d3:  i32,
    d4:  i32,
    d5:  i32,
    d6:  i32,
    d7:  i32,
    out: i32[:],
) {
    guard out.len >= 8 else { return; }
    let e0 = d0 + d4;
    let e2 = d0 - d4;
    let e4 = (d2 >> 1) - d6;
    let e6 = d2 + (d6 >> 1);
    let f0 = e0 + e6;
    let f2 = e2 + e4;
    let f4 = e2 - e4;
    let f6 = e0 - e6;

    let e1 = -d3 + d5 - d7 - (d7 >> 1);
    let e3 = d1 + d7 - d3 - (d3 >> 1);
    let e5 = -d1 + d7 + d5 + (d5 >> 1);
    let e7 = d3 + d5 + d1 + (d1 >> 1);
    let f1 = (e7 >> 2) + e1;
    let f3 = e3 + (e5 >> 2);
    let f5 = (e3 >> 2) - e5;
    let f7 = e7 - (e1 >> 2);

    out[0] = f0 + f7;
    out[1] = f2 + f5;
    out[2] = f4 + f3;
    out[3] = f6 + f1;
    out[4] = f6 - f1;
    out[5] = f4 - f3;
    out[6] = f2 - f5;
    out[7] = f0 - f7;
}

// Computes the 64 spatial residuals from raster-order dequantized `c[0..64]` (Section 8.5.13.2).
fn h264_idct8x8_residuals(c: const i32[:], out_res: i32[:]) {
    guard c.len >= 64 && out_res.len >= 64 else { return; }
    var hor:  i32[64] = [0; 64];
    var tmp8: i32[8]  = [0; 8];
    for r in 8 {
        let b = r * 8;
        h264_idct8_1d(c[b], c[b + 1], c[b + 2], c[b + 3], c[b + 4], c[b + 5], c[b + 6], c[b + 7], tmp8[..]);
        for k in 8 { hor[b + k] = tmp8[k]; }
    }
    for col in 8 {
        h264_idct8_1d(
            hor[col],
            hor[8 + col],
            hor[16 + col],
            hor[24 + col],
            hor[32 + col],
            hor[40 + col],
            hor[48 + col],
            hor[56 + col],
            tmp8[..],
        );
        for r in 8 { out_res[r * 8 + col] = (tmp8[r] + 32) >> 6; }
    }
}

checkfree fn h264_idct8x8_add_inplace_scalar(plane: u8[:], off: i64, stride: i64, c: const i32[:]) {
    var res: i32[64] = [0; 64];
    h264_idct8x8_residuals(c, res[..]);
    for r in 8 {
        let ro = off + r * stride;
        let re = ro + 8;
        guard ro >= 0 && ro <= re && re <= plane.len else { return; }
        let row = plane[ro..re];
        let rb = r * 8;
        guard row.len >= 8 else { return; }
        for col in 8 {
            let p: i32 = row[col];
            row[col] = clamp_u8(p + res[rb + col]);
        }
    }
}

// Adds 8x8 residual from raster-order dequantized `c[0..64]` directly onto prediction pixels in `plane`.
checkfree inline fn h264_idct8x8_add_inplace_ex(plane: u8[:], off: i64, stride: i64, c: const i32[:], simd_on: bool) {
    guard c.len >= 64 && stride >= 8 && off >= 0 && off + 7 * stride + 8 <= plane.len else { return; }
    if simd_on {
        ktv_h264_idct8x8_add_inplace(plane, off, stride, c);
        return;
    }
    h264_idct8x8_add_inplace_scalar(plane, off, stride, c);
}

fn h264_idct8x8_add_inplace(plane: u8[:], off: i64, stride: i64, c: const i32[:]) {
    h264_idct8x8_add_inplace_ex(plane, off, stride, c, simd_enabled());
}
