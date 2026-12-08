// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 2D inverse transforms and coefficient-scan last-row lookup tables.
namespace kometa_video;

const AV1_TX_SHIFT: u8[19] = [
    0, 1, 2, 2, 2, 0, 0, 1, 1, 1, 1, 1, 1, 1, 1, 2, 2, 2, 2,
];

const AV1_LAST_COL_OFF: u16[19] = [
    0, 16, 80, 336, 336, 1360, 1392, 1424, 1552, 1680, 2192,
    336, 336, 2704, 2768, 2832, 3088, 1680, 2192,
];

struct Av1LastColLut {
    data: u8[3344],
}

fn av1_imin(a: i32, b: i32) -> i32 {
    return if a < b { a } else { b };
}

fn av1_imax(a: i32, b: i32) -> i32 {
    return if a > b { a } else { b };
}

fn av1_last_col_lut_new() -> Av1LastColLut {
    var lut = Av1LastColLut { data: [0; 3344] };
    av1_last_col_lut_init(lut);
    return lut;
}

fn av1_last_col_lut_init(lut: Av1LastColLut&) {
    for tx in 19 {
        if tx == 4 || tx == 11 || tx == 12 || tx == 17 || tx == 18 {
            continue;
        }
        let d_base:  i64 = tx * 8;
        let w:       i64 = (AV1_TXFM_DIMS[d_base] as! i64) * 4;
        let h:       i64 = (AV1_TXFM_DIMS[d_base + 1] as! i64) * 4;
        let lut_off: i64 = AV1_LAST_COL_OFF[tx];
        let mask:    i64 = h - 1;
        var max_col: i32 = 0;
        let cnt = w * h;
        for n in cnt {
            let rc:  i64 = av1_scan_pos(tx as! i32, n);
            let rcx: i32 = (rc & mask) as! i32;
            max_col = av1_imax(max_col, rcx);
            lut.data[lut_off + n] = max_col as! u8;
        }
    }
}

fn av1_last_nonzero_col(lut: const Av1LastColLut&, tx: i32, eob: i32, row_1d: i32, col_1d: i32, lw: i32, sh: i32) -> i32 {
    if col_1d == AV1_TX1D_IDENTITY && row_1d != AV1_TX1D_IDENTITY {
        return av1_imin(sh - 1, eob);
    }
    if row_1d == AV1_TX1D_IDENTITY && col_1d != AV1_TX1D_IDENTITY {
        return eob >> (lw + 2);
    }
    let off: i64 = AV1_LAST_COL_OFF[tx];
    return lut.data[off + eob];
}

fn av1_wht4x4_add(dst: u8[:], dst_off: i64, stride: i64, coeff: i32[:]) {
    var tmp: i32[16] = [0; 16];
    for y in 4 {
        let base = y * 4;
        for x in 4 {
            tmp[base + x] = coeff[y + x * 4] >> 2;
        }
        av1_wht4_1d(tmp, base, 1);
    }
    for i in 16 { coeff[i] = 0; }
    for x in 4 {
        av1_wht4_1d(tmp, x, 4);
    }
    for y in 4 {
        let roff = dst_off + y * stride;
        let toff = y * 4;
        for x in 4 {
            let p: i32 = dst[roff + x];
            dst[roff + x] = clamp_u8(p + tmp[toff + x]);
        }
    }
}

fn av1_inv_txfm_dc_only(dst: u8[:], dst_off: i64, stride: i64, coeff: i32[:], w: i64, h: i64, shift: i32, rect2: bool) {
    var dc = coeff[0];
    coeff[0] = 0;
    if rect2 { dc = (dc * 181 + 128) >> 8; }
    dc = (dc * 181 + 128) >> 8;
    let rnd: i32 = (1 << shift) >> 1;
    dc = (dc + rnd) >> shift;
    dc = (dc * 181 + 128 + 2048) >> 12;
    for y in h {
        let roff = dst_off + y * stride;
        for x in w {
            let p: i32 = dst[roff + x];
            dst[roff + x] = clamp_u8(p + dc);
        }
    }
}

fn av1_tx_row_pass(
    coeff: i32[:],
    tmp:   i32[:],
    w:     i64,
    sw:    i64,
    sh:    i64,
    lw:    i32,
    r1d:   i32,
    lcol:  i64,
    rect2: bool,
) {
    let mn: i32 = -32768;
    let mx: i32 = 32767;
    for y in lcol + 1 {
        let base = y * w;
        for x in sw {
            let v = coeff[y + x * sh];
            tmp[base + x] = if rect2 { (v * 181 + 128) >> 8 } else { v };
        }
        av1_apply_1d_tx(tmp, base, 1, lw, r1d, mn, mx);
    }
    if lcol + 1 < sh {
        let start = (lcol + 1) * w;
        let end = sh * w;
        for i in start..end { tmp[i] = 0; }
    }
}

fn av1_inv_txfm_add(
    dst:     u8[:],
    dst_off: i64,
    stride:  i64,
    coeff:   i32[:],
    eob:     i32,
    tx:      i32,
    txtp:    i32,
    lut:     const Av1LastColLut&,
    tmp:     i32[:],
) {
    if txtp == AV1_WHT_WHT {
        av1_wht4x4_add(dst, dst_off, stride, coeff);
        return;
    }
    let d_base: i64 = (tx as! i64) * 8;
    let w:      i64 = (AV1_TXFM_DIMS[d_base] as! i64) * 4;
    let h:      i64 = (AV1_TXFM_DIMS[d_base + 1] as! i64) * 4;
    let lw:     i32 = AV1_TXFM_DIMS[d_base + 2];
    let lh:     i32 = AV1_TXFM_DIMS[d_base + 3];
    let shift:  i32 = AV1_TX_SHIFT[tx];
    let rect2 = (w * 2 == h) || (h * 2 == w);
    if txtp == AV1_DCT_DCT && eob < 1 {
        av1_inv_txfm_dc_only(dst, dst_off, stride, coeff, w, h, shift, rect2);
        return;
    }
    let r1d:  i32 = AV1_TX_ROW_1D[txtp];
    let c1d:  i32 = AV1_TX_COL_1D[txtp];
    let sw:   i64 = if w < 32 { w } else { 32 };
    let sh:   i64 = if h < 32 { h } else { 32 };
    let lcol: i64 = av1_last_nonzero_col(lut, tx, eob, r1d, c1d, lw, sh as! i32);
    av1_tx_row_pass(coeff, tmp, w, sw, sh, lw, r1d, lcol, rect2);
    for i in sw * sh { coeff[i] = 0; }
    let rnd: i32 = (1 << shift) >> 1;
    for i in w * sh {
        tmp[i] = av1_iclip((tmp[i] + rnd) >> shift, -32768, 32767);
    }
    for x in w {
        av1_apply_1d_tx(tmp, x, w, lh, c1d, -32768, 32767);
    }
    for y in h {
        let roff = dst_off + y * stride;
        let toff = y * w;
        for x in w {
            let p: i32 = dst[roff + x];
            dst[roff + x] = clamp_u8(p + ((tmp[toff + x] + 8) >> 4));
        }
    }
}
