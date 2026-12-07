// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp8 inter tests ok

import std;
import kometa_video from "..";

fn test_mv_rounding() {
    assert(kometa_video::vp8_mv_full(0) == 0);
    assert(kometa_video::vp8_mv_full(7) == 0);
    assert(kometa_video::vp8_mv_full(8) == 1);
    assert(kometa_video::vp8_mv_full(-1) == -1);
    assert(kometa_video::vp8_mv_full(-8) == -1);
    assert(kometa_video::vp8_mv_full(-9) == -2);

    let cx0, cy0 = kometa_video::vp8_calc_chroma_mv_16x16(3, -3, false);
    assert(cx0 == 2);
    assert(cy0 == -2);

    let cx1, cy1 = kometa_video::vp8_calc_chroma_mv_16x16(7, -1, true);
    assert(cx1 == 0);
    assert(cy1 == -8);

    var mxs: i32[16] = [0; 16];
    var mys: i32[16] = [0; 16];
    mxs[0] = 3;
    mxs[1] = 3;
    mxs[4] = 3;
    mxs[5] = 3;
    mys[0] = -3;
    mys[1] = -3;
    mys[4] = -3;
    mys[5] = -3;
    let scx, scy = kometa_video::vp8_calc_chroma_splitmv(mxs[..], mys[..], 0, false);
    assert(scx == 2);
    assert(scy == -2);
}

fn test_sixtap_and_bilinear() {
    let stride: i64 = 32;
    var ref_buf: u8[32 * 32] = [0; 32 * 32];
    let origin: i64 = 8 * stride + 8;
    for r in 16 {
        for c in 16 {
            let val: i64 = if c >= 4 && r >= 4 { 200 } else { 20 };
            ref_buf[origin + r * stride + c] = val as! u8;
        }
    }
    let view = kometa_video::Vp8PlaneView { origin: origin, stride: stride, w: 16, h: 16 };
    var dst: u8[16 * 16] = [0; 16 * 16];

    // Constant 200 interior region stays exact 200 under 2D half-pel sixtap
    kometa_video::vp8_inter_pred_4x4(
        dst[..], 0, 16, ref_buf[..], view, 8, 8, 4, 4, kometa_video::VP8_SIXTAP_FILTERS[..],
    );
    assert(dst[0] == 200);
    assert(dst[3 * 16 + 3] == 200);

    // Bilinear midpoint across c=3 (20) -> c=4 (200) edge at bx=2, by=8: (20+200)/2 = 110
    kometa_video::vp8_inter_pred_4x4(
        dst[..], 0, 16, ref_buf[..], view, 2, 8, 4, 0, kometa_video::VP8_BILINEAR_FILTERS[..],
    );
    assert(dst[0] == 20);
    assert(dst[1] == 110);
    assert(dst[2] == 200);

    // Sixtap horizontal across step c=3 (20) -> c=4 (200) at bx=2, by=8:
    // sixtap[4] = [3, -16, 77, 77, -16, 3]
    // For c=1 (pos=3): taps cover c=1..6 = [20,20,20,200,200,200]
    // sum = (20*(3-16+77) + 200*(77-16+3) + 64) >> 7 = (1280 + 12800 + 64) >> 7 = 110
    // For c=0 (pos=2): taps cover c=0..5 = [20,20,20,20,200,200]
    // sum = (20*(3-16+77+77) + 200*(-16+3) + 64) >> 7 = (2820 - 2600 + 64) >> 7 = 2
    kometa_video::vp8_inter_pred_4x4(
        dst[..], 0, 16, ref_buf[..], view, 2, 8, 4, 0, kometa_video::VP8_SIXTAP_FILTERS[..],
    );
    assert(dst[0] == 2);
    assert(dst[1] == 110);
}

fn test_border_emulation() {
    let stride: i64 = 24;
    var ref_buf: u8[24 * 24] = [0; 24 * 24];
    let origin: i64 = 4 * stride + 4;
    for r in 8 {
        for c in 8 {
            ref_buf[origin + r * stride + c] = ((r + 1) * 10 + c) as! u8;
        }
    }
    let view = kometa_video::Vp8PlaneView { origin: origin, stride: stride, w: 8, h: 8 };
    var dst: u8[64] = [0; 64];

    // Off top-left replicates pixel [0,0] = 10
    kometa_video::vp8_inter_pred_4x4(
        dst[..], 0, 8, ref_buf[..], view, 0, 0, -64, -64, kometa_video::VP8_SIXTAP_FILTERS[..],
    );
    for r in 4 {
        for c in 4 {
            assert(dst[r * 8 + c] == 10);
        }
    }

    // Off bottom-right replicates pixel [7,7] = 87
    kometa_video::vp8_inter_pred_4x4(
        dst[..], 0, 8, ref_buf[..], view, 4, 4, 160, 160, kometa_video::VP8_SIXTAP_FILTERS[..],
    );
    for r in 4 {
        for c in 4 {
            assert(dst[r * 8 + c] == 87);
        }
    }
}

fn main() {
    test_mv_rounding();
    test_sixtap_and_bilinear();
    test_border_emulation();
    print("codec vp8 inter tests ok\n");
}
