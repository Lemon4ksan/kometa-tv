// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: codec vp8 loopfilter tests ok

import std;
import kometa_video from "..";

fn make_default_lf_hdr(use_simple: bool, level: i32, sharpness: i32) -> kometa_video::Vp8LfHdr {
    return kometa_video::Vp8LfHdr {
        use_simple:    use_simple,
        level:         level,
        sharpness:     sharpness,
        delta_enabled: false,
        ref_delta:     [0, 0, 0, 0],
        mode_delta:    [0, 0, 0, 0],
        seg_enabled:   false,
        seg_abs:       false,
        seg_lf_level:  [0, 0, 0, 0],
        is_keyframe:   true,
    };
}

fn test_lf_param_calculation() {
    var hdr = make_default_lf_hdr(false, 20, 3);
    hdr.delta_enabled = true;
    hdr.ref_delta[kometa_video::VP8_REF_CURRENT] = 4;
    hdr.mode_delta[0] = -2;
    hdr.seg_enabled = true;
    hdr.seg_abs = false;
    hdr.seg_lf_level[1] = 10;

    let mb = kometa_video::Vp8LfMbInfo {
        segment_id:  1,
        ref_frame:   kometa_video::VP8_REF_CURRENT,
        y_mode:      kometa_video::VP8_B_PRED,
        has_nonzero: true,
    };
    // 20 + 10 + 4 - 2 = 32; sharpness 3 => 32>>1=16 clamped to 9-3=6; lv=32 < 40 & keyframe => hev=1
    let el, il, hev = kometa_video::vp8_lf_calc_params(hdr, mb);
    assert(el == 32);
    assert(il == 6);
    assert(hev == 1);

    // Non-B_PRED intra mode does not apply mode_delta[0]
    let mb_dc = kometa_video::Vp8LfMbInfo {
        segment_id:  1,
        ref_frame:   kometa_video::VP8_REF_CURRENT,
        y_mode:      kometa_video::VP8_DC_PRED,
        has_nonzero: false,
    };
    let el2, il2, hev2 = kometa_video::vp8_lf_calc_params(hdr, mb_dc);
    assert(el2 == 34);
    assert(il2 == 6);
    assert(hev2 == 1);
}

fn test_normal_filter_smooths_step() {
    let ys:  i64 = 48;
    let uvs: i64 = 24;
    var py: u8[48 * 32] = [0; 48 * 32];
    var pu: u8[24 * 16] = [128; 24 * 16];
    var pv: u8[24 * 16] = [128; 24 * 16];
    let yo = 4 * ys + 8;
    let uvo = 4 * uvs + 8;
    // Create a clean MB vertical step at col=16: left=100, right=110 (|p0-q0|=10, flat interiors -> normal MB taps apply)
    for r in 16 {
        for c in 16 {
            py[yo + r * ys + c] = 100;
            py[yo + r * ys + 16 + c] = 110;
        }
    }
    var mbs: kometa_video::Vp8LfMbInfo[2] = [
        kometa_video::Vp8LfMbInfo { segment_id: 0, ref_frame: 0, y_mode: 0, has_nonzero: false },
        kometa_video::Vp8LfMbInfo { segment_id: 0, ref_frame: 0, y_mode: 0, has_nonzero: false },
    ];
    let hdr = make_default_lf_hdr(false, 20, 0);
    kometa_video::vp8_loopfilter_row(
        hdr, mbs[..], py[..], yo, ys, pu[..], pv[..], uvo, uvs, 0, 2,
    );
    // p1-q1=-10, 3*(q0-p0)=30 -> w=20; a0=(27*20+63)>>7=4, a1=(18*20+63)>>7=3, a2=(9*20+63)>>7=1
    assert(py[yo + 15] == 104);
    assert(py[yo + 16] == 106);
    assert(py[yo + 14] == 103);
    assert(py[yo + 17] == 107);
    assert(py[yo + 13] == 101);
    assert(py[yo + 18] == 109);
}

fn test_simple_filter_only_touches_inner_pair() {
    let ys: i64 = 48;
    var py: u8[48 * 32] = [0; 48 * 32];
    var pu: u8[24 * 16] = [100; 24 * 16];
    var pv: u8[24 * 16] = [100; 24 * 16];
    let yo = 4 * ys + 8;
    for r in 16 {
        for c in 16 {
            py[yo + r * ys + c] = 100;
            py[yo + r * ys + 16 + c] = 110;
        }
    }
    var mbs: kometa_video::Vp8LfMbInfo[2] = [
        kometa_video::Vp8LfMbInfo { segment_id: 0, ref_frame: 0, y_mode: 0, has_nonzero: false },
        kometa_video::Vp8LfMbInfo { segment_id: 0, ref_frame: 0, y_mode: 0, has_nonzero: false },
    ];
    let hdr = make_default_lf_hdr(true, 20, 0);
    kometa_video::vp8_loopfilter_row(
        hdr, mbs[..], py[..], yo, ys, pu[..], pv[..], 4 * 24 + 8, 24, 0, 2,
    );
    // Simple filter (use_outer=true): a=-10+30=20, f1=24>>3=3, f2=23>>3=2 -> p0=102, q0=107
    assert(py[yo + 14] == 100);
    assert(py[yo + 15] == 102);
    assert(py[yo + 16] == 107);
    assert(py[yo + 17] == 110);
}

fn main() {
    test_lf_param_calculation();
    test_normal_filter_smooths_step();
    test_simple_filter_only_touches_inner_pair();
    print("codec vp8 loopfilter tests ok\n");
}
