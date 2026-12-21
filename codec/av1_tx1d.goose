// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 1D inverse transforms (DCT, ADST, FLIPADST, IDENTITY, WHT).
namespace kometa_video;

const AV1_TX1D_DCT:      i32 = 0;
const AV1_TX1D_ADST:     i32 = 1;
const AV1_TX1D_FLIPADST: i32 = 2;
const AV1_TX1D_IDENTITY: i32 = 3;

fn av1_dct4_1d_core(c: i32[:], off: i64, s: i64, mn: i32, mx: i32, tx64: bool) {
    guard off >= 0 && off <= c.len && s > 0 else { return; }
    let cs = c[off..];
    guard 3 * s < cs.len else { return; }
    let in0 = cs[0];
    let in1 = cs[s];
    var t0: i32 = 0;
    var t1: i32 = 0;
    var t2: i32 = 0;
    var t3: i32 = 0;
    if tx64 {
        t0 = (in0 * 181 + 128) >> 8;
        t1 = t0;
        t2 = (in1 * 1567 + 2048) >> 12;
        t3 = (in1 * 3784 + 2048) >> 12;
    } else {
        let in2 = cs[2 * s];
        let in3 = cs[3 * s];
        t0 = ((in0 + in2) * 181 + 128) >> 8;
        t1 = ((in0 - in2) * 181 + 128) >> 8;
        t2 = ((in1 * 1567 - in3 * (3784 - 4096) + 2048) >> 12) - in3;
        t3 = ((in1 * (3784 - 4096) + in3 * 1567 + 2048) >> 12) + in1;
    }
    cs[0] = av1_iclip(t0 + t3, mn, mx);
    cs[s] = av1_iclip(t1 + t2, mn, mx);
    cs[2 * s] = av1_iclip(t1 - t2, mn, mx);
    cs[3 * s] = av1_iclip(t0 - t3, mn, mx);
}

fn av1_dct8_1d_core(c: i32[:], off: i64, s: i64, mn: i32, mx: i32, tx64: bool) {
    av1_dct4_1d_core(c, off, s * 2, mn, mx, tx64);
    guard off >= 0 && off <= c.len && s > 0 else { return; }
    let cs = c[off..];
    guard 7 * s < cs.len else { return; }
    let in1 = cs[s];
    let in3 = cs[3 * s];
    var t4a: i32 = 0;
    var t5a: i32 = 0;
    var t6a: i32 = 0;
    var t7a: i32 = 0;
    if tx64 {
        t4a = (in1 * 799 + 2048) >> 12;
        t5a = (in3 * -2276 + 2048) >> 12;
        t6a = (in3 * 3406 + 2048) >> 12;
        t7a = (in1 * 4017 + 2048) >> 12;
    } else {
        let in5 = cs[5 * s];
        let in7 = cs[7 * s];
        t4a = ((in1 * 799 - in7 * (4017 - 4096) + 2048) >> 12) - in7;
        t5a = (in5 * 1703 - in3 * 1138 + 1024) >> 11;
        t6a = (in5 * 1138 + in3 * 1703 + 1024) >> 11;
        t7a = ((in1 * (4017 - 4096) + in7 * 799 + 2048) >> 12) + in1;
    }
    let t4 = av1_iclip(t4a + t5a, mn, mx);
    let t5d = av1_iclip(t4a - t5a, mn, mx);
    let t7 = av1_iclip(t7a + t6a, mn, mx);
    let t6d = av1_iclip(t7a - t6a, mn, mx);
    let t5 = ((t6d - t5d) * 181 + 128) >> 8;
    let t6 = ((t6d + t5d) * 181 + 128) >> 8;
    let t0 = cs[0];
    let t1 = cs[2 * s];
    let t2 = cs[4 * s];
    let t3 = cs[6 * s];
    cs[0] = av1_iclip(t0 + t7, mn, mx);
    cs[s] = av1_iclip(t1 + t6, mn, mx);
    cs[2 * s] = av1_iclip(t2 + t5, mn, mx);
    cs[3 * s] = av1_iclip(t3 + t4, mn, mx);
    cs[4 * s] = av1_iclip(t3 - t4, mn, mx);
    cs[5 * s] = av1_iclip(t2 - t5, mn, mx);
    cs[6 * s] = av1_iclip(t1 - t6, mn, mx);
    cs[7 * s] = av1_iclip(t0 - t7, mn, mx);
}

fn av1_dct16_1d_core(c: i32[:], off: i64, s: i64, mn: i32, mx: i32, tx64: bool) {
    av1_dct8_1d_core(c, off, s * 2, mn, mx, tx64);
    guard off >= 0 && off <= c.len && s > 0 else { return; }
    let cs = c[off..];
    guard 15 * s < cs.len else { return; }
    let in1 = cs[s];
    let in3 = cs[3 * s];
    let in5 = cs[5 * s];
    let in7 = cs[7 * s];
    var t8a:  i32 = 0;
    var t9a:  i32 = 0;
    var t10a: i32 = 0;
    var t11a: i32 = 0;
    var t12a: i32 = 0;
    var t13a: i32 = 0;
    var t14a: i32 = 0;
    var t15a: i32 = 0;
    if tx64 {
        t8a = (in1 * 401 + 2048) >> 12;
        t9a = (in7 * -2598 + 2048) >> 12;
        t10a = (in5 * 1931 + 2048) >> 12;
        t11a = (in3 * -1189 + 2048) >> 12;
        t12a = (in3 * 3920 + 2048) >> 12;
        t13a = (in5 * 3612 + 2048) >> 12;
        t14a = (in7 * 3166 + 2048) >> 12;
        t15a = (in1 * 4076 + 2048) >> 12;
    } else {
        let in9 = cs[9 * s];
        let in11 = cs[11 * s];
        let in13 = cs[13 * s];
        let in15 = cs[15 * s];
        t8a = ((in1 * 401 - in15 * (4076 - 4096) + 2048) >> 12) - in15;
        t9a = (in9 * 1583 - in7 * 1299 + 1024) >> 11;
        t10a = ((in5 * 1931 - in11 * (3612 - 4096) + 2048) >> 12) - in11;
        t11a = ((in13 * (3920 - 4096) - in3 * 1189 + 2048) >> 12) + in13;
        t12a = ((in13 * 1189 + in3 * (3920 - 4096) + 2048) >> 12) + in3;
        t13a = ((in5 * (3612 - 4096) + in11 * 1931 + 2048) >> 12) + in5;
        t14a = (in9 * 1299 + in7 * 1583 + 1024) >> 11;
        t15a = ((in1 * (4076 - 4096) + in15 * 401 + 2048) >> 12) + in1;
    }
    var t8 = av1_iclip(t8a + t9a, mn, mx);
    var t9 = av1_iclip(t8a - t9a, mn, mx);
    var t10 = av1_iclip(t11a - t10a, mn, mx);
    var t11 = av1_iclip(t11a + t10a, mn, mx);
    var t12 = av1_iclip(t12a + t13a, mn, mx);
    var t13 = av1_iclip(t12a - t13a, mn, mx);
    var t14 = av1_iclip(t15a - t14a, mn, mx);
    var t15 = av1_iclip(t15a + t14a, mn, mx);
    t9a = ((t14 * 1567 - t9 * (3784 - 4096) + 2048) >> 12) - t9;
    t14a = ((t14 * (3784 - 4096) + t9 * 1567 + 2048) >> 12) + t14;
    t10a = ((-(t13 * (3784 - 4096) + t10 * 1567) + 2048) >> 12) - t13;
    t13a = ((t13 * 1567 - t10 * (3784 - 4096) + 2048) >> 12) - t10;
    t8a = av1_iclip(t8 + t11, mn, mx);
    t9 = av1_iclip(t9a + t10a, mn, mx);
    t10 = av1_iclip(t9a - t10a, mn, mx);
    t11a = av1_iclip(t8 - t11, mn, mx);
    t12a = av1_iclip(t15 - t12, mn, mx);
    t13 = av1_iclip(t14a - t13a, mn, mx);
    t14 = av1_iclip(t14a + t13a, mn, mx);
    t15a = av1_iclip(t15 + t12, mn, mx);
    t10a = ((t13 - t10) * 181 + 128) >> 8;
    t13a = ((t13 + t10) * 181 + 128) >> 8;
    t11 = ((t12a - t11a) * 181 + 128) >> 8;
    t12 = ((t12a + t11a) * 181 + 128) >> 8;
    let t0 = cs[0];
    let t1 = cs[2 * s];
    let t2 = cs[4 * s];
    let t3 = cs[6 * s];
    let t4 = cs[8 * s];
    let t5 = cs[10 * s];
    let t6 = cs[12 * s];
    let t7 = cs[14 * s];
    cs[0] = av1_iclip(t0 + t15a, mn, mx);
    cs[s] = av1_iclip(t1 + t14, mn, mx);
    cs[2 * s] = av1_iclip(t2 + t13a, mn, mx);
    cs[3 * s] = av1_iclip(t3 + t12, mn, mx);
    cs[4 * s] = av1_iclip(t4 + t11, mn, mx);
    cs[5 * s] = av1_iclip(t5 + t10a, mn, mx);
    cs[6 * s] = av1_iclip(t6 + t9, mn, mx);
    cs[7 * s] = av1_iclip(t7 + t8a, mn, mx);
    cs[8 * s] = av1_iclip(t7 - t8a, mn, mx);
    cs[9 * s] = av1_iclip(t6 - t9, mn, mx);
    cs[10 * s] = av1_iclip(t5 - t10a, mn, mx);
    cs[11 * s] = av1_iclip(t4 - t11, mn, mx);
    cs[12 * s] = av1_iclip(t3 - t12, mn, mx);
    cs[13 * s] = av1_iclip(t2 - t13a, mn, mx);
    cs[14 * s] = av1_iclip(t1 - t14, mn, mx);
    cs[15 * s] = av1_iclip(t0 - t15a, mn, mx);
}

fn av1_dct32_stage0(c: i32[:], off: i64, s: i64, tx64: bool, w: i32[16]&) {
    guard off >= 0 && off <= c.len && s > 0 else { return; }
    let cs = c[off..];
    guard 31 * s < cs.len else { return; }
    let in1 = cs[s];
    let in3 = cs[3 * s];
    let in5 = cs[5 * s];
    let in7 = cs[7 * s];
    let in9 = cs[9 * s];
    let in11 = cs[11 * s];
    let in13 = cs[13 * s];
    let in15 = cs[15 * s];
    if tx64 {
        w[0] = (in1 * 201 + 2048) >> 12;
        w[1] = (in15 * -2751 + 2048) >> 12;
        w[2] = (in9 * 1751 + 2048) >> 12;
        w[3] = (in7 * -1380 + 2048) >> 12;
        w[4] = (in5 * 995 + 2048) >> 12;
        w[5] = (in11 * -2106 + 2048) >> 12;
        w[6] = (in13 * 2440 + 2048) >> 12;
        w[7] = (in3 * -601 + 2048) >> 12;
        w[8] = (in3 * 4052 + 2048) >> 12;
        w[9] = (in13 * 3290 + 2048) >> 12;
        w[10] = (in11 * 3513 + 2048) >> 12;
        w[11] = (in5 * 3973 + 2048) >> 12;
        w[12] = (in7 * 3857 + 2048) >> 12;
        w[13] = (in9 * 3703 + 2048) >> 12;
        w[14] = (in15 * 3035 + 2048) >> 12;
        w[15] = (in1 * 4091 + 2048) >> 12;
        return;
    }
    let in17 = cs[17 * s];
    let in19 = cs[19 * s];
    let in21 = cs[21 * s];
    let in23 = cs[23 * s];
    let in25 = cs[25 * s];
    let in27 = cs[27 * s];
    let in29 = cs[29 * s];
    let in31 = cs[31 * s];
    w[0] = ((in1 * 201 - in31 * (4091 - 4096) + 2048) >> 12) - in31;
    w[1] = ((in17 * (3035 - 4096) - in15 * 2751 + 2048) >> 12) + in17;
    w[2] = ((in9 * 1751 - in23 * (3703 - 4096) + 2048) >> 12) - in23;
    w[3] = ((in25 * (3857 - 4096) - in7 * 1380 + 2048) >> 12) + in25;
    w[4] = ((in5 * 995 - in27 * (3973 - 4096) + 2048) >> 12) - in27;
    w[5] = ((in21 * (3513 - 4096) - in11 * 2106 + 2048) >> 12) + in21;
    w[6] = (in13 * 1220 - in19 * 1645 + 1024) >> 11;
    w[7] = ((in29 * (4052 - 4096) - in3 * 601 + 2048) >> 12) + in29;
    w[8] = ((in29 * 601 + in3 * (4052 - 4096) + 2048) >> 12) + in3;
    w[9] = (in13 * 1645 + in19 * 1220 + 1024) >> 11;
    w[10] = ((in21 * 2106 + in11 * (3513 - 4096) + 2048) >> 12) + in11;
    w[11] = ((in5 * (3973 - 4096) + in27 * 995 + 2048) >> 12) + in5;
    w[12] = ((in25 * 1380 + in7 * (3857 - 4096) + 2048) >> 12) + in7;
    w[13] = ((in9 * (3703 - 4096) + in23 * 1751 + 2048) >> 12) + in9;
    w[14] = ((in17 * 2751 + in15 * (3035 - 4096) + 2048) >> 12) + in15;
    w[15] = ((in1 * (4091 - 4096) + in31 * 201 + 2048) >> 12) + in1;
}

checkfree fn av1_dct32_stage1(mn: i32, mx: i32, w: i32[16]&) {
    for p in 4 {
        let a = p * 4;
        let b = a + 2;
        let x0 = w[a];
        let x1 = w[a + 1];
        w[a] = av1_iclip(x0 + x1, mn, mx);
        w[a + 1] = av1_iclip(x0 - x1, mn, mx);
        let y0 = w[b];
        let y1 = w[b + 1];
        w[b] = av1_iclip(y1 - y0, mn, mx);
        w[b + 1] = av1_iclip(y1 + y0, mn, mx);
    }
    let n1 = ((w[14] * 799 - w[1] * (4017 - 4096) + 2048) >> 12) - w[1];
    let n14 = ((w[14] * (4017 - 4096) + w[1] * 799 + 2048) >> 12) + w[14];
    let n2 = ((-(w[13] * (4017 - 4096) + w[2] * 799) + 2048) >> 12) - w[13];
    let n13 = ((w[13] * 799 - w[2] * (4017 - 4096) + 2048) >> 12) - w[2];
    let n5 = (w[10] * 1703 - w[5] * 1138 + 1024) >> 11;
    let n10 = (w[10] * 1138 + w[5] * 1703 + 1024) >> 11;
    let n6 = (-(w[9] * 1138 + w[6] * 1703) + 1024) >> 11;
    let n9 = (w[9] * 1703 - w[6] * 1138 + 1024) >> 11;
    w[1] = n1;
    w[14] = n14;
    w[2] = n2;
    w[13] = n13;
    w[5] = n5;
    w[10] = n10;
    w[6] = n6;
    w[9] = n9;
    for q in 4 {
        let base = q * 4;
        let rev = (q & 1) != 0;
        for i in 2 {
            let a = w[base + i];
            let b = w[base + 3 - i];
            w[base + i] = av1_iclip(if rev { b - a } else { a + b }, mn, mx);
            w[base + 3 - i] = av1_iclip(if rev { b + a } else { a - b }, mn, mx);
        }
    }
}

checkfree fn av1_dct32_stage2(mn: i32, mx: i32, w: i32[16]&) {
    let n2 = ((w[13] * 1567 - w[2] * (3784 - 4096) + 2048) >> 12) - w[2];
    let n13 = ((w[13] * (3784 - 4096) + w[2] * 1567 + 2048) >> 12) + w[13];
    let n3 = ((w[12] * 1567 - w[3] * (3784 - 4096) + 2048) >> 12) - w[3];
    let n12 = ((w[12] * (3784 - 4096) + w[3] * 1567 + 2048) >> 12) + w[12];
    let n4 = ((-(w[11] * (3784 - 4096) + w[4] * 1567) + 2048) >> 12) - w[11];
    let n11 = ((w[11] * 1567 - w[4] * (3784 - 4096) + 2048) >> 12) - w[4];
    let n5 = ((-(w[10] * (3784 - 4096) + w[5] * 1567) + 2048) >> 12) - w[10];
    let n10 = ((w[10] * 1567 - w[5] * (3784 - 4096) + 2048) >> 12) - w[5];
    w[2] = n2;
    w[13] = n13;
    w[3] = n3;
    w[12] = n12;
    w[4] = n4;
    w[11] = n11;
    w[5] = n5;
    w[10] = n10;
    for i in 4 {
        let a = w[i];
        let b = w[7 - i];
        w[i] = av1_iclip(a + b, mn, mx);
        w[7 - i] = av1_iclip(a - b, mn, mx);
        let c0 = w[8 + i];
        let c1 = w[15 - i];
        w[8 + i] = av1_iclip(c1 - c0, mn, mx);
        w[15 - i] = av1_iclip(c1 + c0, mn, mx);
    }
    for i in 4 {
        let idx = 4 + i;
        let a = w[idx];
        let b = w[15 - idx];
        w[idx] = ((b - a) * 181 + 128) >> 8;
        w[15 - idx] = ((b + a) * 181 + 128) >> 8;
    }
}

fn av1_dct32_1d_core(c: i32[:], off: i64, s: i64, mn: i32, mx: i32, tx64: bool) {
    av1_dct16_1d_core(c, off, s * 2, mn, mx, tx64);
    var w: i32[16] = [0; 16];
    av1_dct32_stage0(c, off, s, tx64, w);
    av1_dct32_stage1(mn, mx, w);
    av1_dct32_stage2(mn, mx, w);
    guard off >= 0 && off <= c.len && s > 0 else { return; }
    let cs = c[off..];
    guard 31 * s < cs.len else { return; }
    var even: i32[16] = [0; 16];
    for k in 16 { even[k] = cs[2 * k * s]; }
    for k in 16 {
        cs[k * s] = av1_iclip(even[k] + w[15 - k], mn, mx);
        cs[(31 - k) * s] = av1_iclip(even[k] - w[15 - k], mn, mx);
    }
}

fn av1_dct64_stage0(c: i32[:], off: i64, s: i64, w: i32[32]&) {
    guard off >= 0 && off <= c.len && s > 0 else { return; }
    let cs = c[off..];
    guard 31 * s < cs.len else { return; }
    let in1 = cs[s];
    let in3 = cs[3 * s];
    let in5 = cs[5 * s];
    let in7 = cs[7 * s];
    let in9 = cs[9 * s];
    let in11 = cs[11 * s];
    let in13 = cs[13 * s];
    let in15 = cs[15 * s];
    let in17 = cs[17 * s];
    let in19 = cs[19 * s];
    let in21 = cs[21 * s];
    let in23 = cs[23 * s];
    let in25 = cs[25 * s];
    let in27 = cs[27 * s];
    let in29 = cs[29 * s];
    let in31 = cs[31 * s];
    w[0] = (in1 * 101 + 2048) >> 12;
    w[1] = (in31 * -2824 + 2048) >> 12;
    w[2] = (in17 * 1660 + 2048) >> 12;
    w[3] = (in15 * -1474 + 2048) >> 12;
    w[4] = (in9 * 897 + 2048) >> 12;
    w[5] = (in23 * -2191 + 2048) >> 12;
    w[6] = (in25 * 2359 + 2048) >> 12;
    w[7] = (in7 * -700 + 2048) >> 12;
    w[8] = (in5 * 501 + 2048) >> 12;
    w[9] = (in27 * -2520 + 2048) >> 12;
    w[10] = (in21 * 2019 + 2048) >> 12;
    w[11] = (in11 * -1092 + 2048) >> 12;
    w[12] = (in13 * 1285 + 2048) >> 12;
    w[13] = (in19 * -1842 + 2048) >> 12;
    w[14] = (in29 * 2675 + 2048) >> 12;
    w[15] = (in3 * -301 + 2048) >> 12;
    w[16] = (in3 * 4085 + 2048) >> 12;
    w[17] = (in29 * 3102 + 2048) >> 12;
    w[18] = (in19 * 3659 + 2048) >> 12;
    w[19] = (in13 * 3889 + 2048) >> 12;
    w[20] = (in11 * 3948 + 2048) >> 12;
    w[21] = (in21 * 3564 + 2048) >> 12;
    w[22] = (in27 * 3229 + 2048) >> 12;
    w[23] = (in5 * 4065 + 2048) >> 12;
    w[24] = (in7 * 4036 + 2048) >> 12;
    w[25] = (in25 * 3349 + 2048) >> 12;
    w[26] = (in23 * 3461 + 2048) >> 12;
    w[27] = (in9 * 3996 + 2048) >> 12;
    w[28] = (in15 * 3822 + 2048) >> 12;
    w[29] = (in17 * 3745 + 2048) >> 12;
    w[30] = (in31 * 2967 + 2048) >> 12;
    w[31] = (in1 * 4095 + 2048) >> 12;
}

checkfree fn av1_dct64_stage1(mn: i32, mx: i32, w: i32[32]&) {
    for p in 8 {
        let a = p * 4;
        let b = a + 2;
        let x0 = w[a];
        let x1 = w[a + 1];
        w[a] = av1_iclip(x0 + x1, mn, mx);
        w[a + 1] = av1_iclip(x0 - x1, mn, mx);
        let y0 = w[b];
        let y1 = w[b + 1];
        w[b] = av1_iclip(y1 - y0, mn, mx);
        w[b + 1] = av1_iclip(y1 + y0, mn, mx);
    }
    let n1 = ((w[1] * (4096 - 4076) + w[30] * 401 + 2048) >> 12) - w[1];
    let n30 = ((w[1] * 401 + w[30] * (4076 - 4096) + 2048) >> 12) + w[30];
    let n2 = ((w[2] * -401 + w[29] * (4096 - 4076) + 2048) >> 12) - w[29];
    let n29 = ((w[2] * (4096 - 4076) + w[29] * 401 + 2048) >> 12) - w[2];
    let n5 = (w[5] * -1299 + w[26] * 1583 + 1024) >> 11;
    let n26 = (w[5] * 1583 + w[26] * 1299 + 1024) >> 11;
    let n6 = (w[6] * -1583 + w[25] * -1299 + 1024) >> 11;
    let n25 = (w[6] * -1299 + w[25] * 1583 + 1024) >> 11;
    let n9 = ((w[9] * (4096 - 3612) + w[22] * 1931 + 2048) >> 12) - w[9];
    let n22 = ((w[9] * 1931 + w[22] * (3612 - 4096) + 2048) >> 12) + w[22];
    let n10 = ((w[10] * -1931 + w[21] * (4096 - 3612) + 2048) >> 12) - w[21];
    let n21 = ((w[10] * (4096 - 3612) + w[21] * 1931 + 2048) >> 12) - w[10];
    let n13 = ((w[13] * -1189 + w[18] * (3920 - 4096) + 2048) >> 12) + w[18];
    let n18 = ((w[13] * (3920 - 4096) + w[18] * 1189 + 2048) >> 12) + w[13];
    let n14 = ((w[14] * (4096 - 3920) + w[17] * -1189 + 2048) >> 12) - w[14];
    let n17 = ((w[14] * -1189 + w[17] * (3920 - 4096) + 2048) >> 12) + w[17];
    w[1] = n1;
    w[30] = n30;
    w[2] = n2;
    w[29] = n29;
    w[5] = n5;
    w[26] = n26;
    w[6] = n6;
    w[25] = n25;
    w[9] = n9;
    w[22] = n22;
    w[10] = n10;
    w[21] = n21;
    w[13] = n13;
    w[18] = n18;
    w[14] = n14;
    w[17] = n17;
    for q in 8 {
        let base = q * 4;
        let rev = (q & 1) != 0;
        for i in 2 {
            let a = w[base + i];
            let b = w[base + 3 - i];
            w[base + i] = av1_iclip(if rev { b - a } else { a + b }, mn, mx);
            w[base + 3 - i] = av1_iclip(if rev { b + a } else { a - b }, mn, mx);
        }
    }
}

checkfree fn av1_dct64_stage2(mn: i32, mx: i32, w: i32[32]&) {
    for k in 2 {
        let i = 2 + k;
        let j = 31 - i;
        let a = w[i];
        let b = w[j];
        w[i] = ((a * (4096 - 4017) + b * 799 + 2048) >> 12) - a;
        w[j] = ((a * 799 + b * (4017 - 4096) + 2048) >> 12) + b;
    }
    for k in 2 {
        let i = 4 + k;
        let j = 31 - i;
        let a = w[i];
        let b = w[j];
        w[i] = ((a * -799 + b * (4096 - 4017) + 2048) >> 12) - b;
        w[j] = ((a * (4096 - 4017) + b * 799 + 2048) >> 12) - a;
    }
    for k in 2 {
        let i = 10 + k;
        let j = 31 - i;
        let a = w[i];
        let b = w[j];
        w[i] = (a * -1138 + b * 1703 + 1024) >> 11;
        w[j] = (a * 1703 + b * 1138 + 1024) >> 11;
    }
    for k in 2 {
        let i = 12 + k;
        let j = 31 - i;
        let a = w[i];
        let b = w[j];
        w[i] = (a * -1703 + b * -1138 + 1024) >> 11;
        w[j] = (a * -1138 + b * 1703 + 1024) >> 11;
    }
    for o in 4 {
        let base = o * 8;
        let rev = (o & 1) != 0;
        for i in 4 {
            let a = w[base + i];
            let b = w[base + 7 - i];
            w[base + i] = av1_iclip(if rev { b - a } else { a + b }, mn, mx);
            w[base + 7 - i] = av1_iclip(if rev { b + a } else { a - b }, mn, mx);
        }
    }
}

checkfree fn av1_dct64_stage3(mn: i32, mx: i32, w: i32[32]&) {
    for k in 4 {
        let i = 4 + k;
        let j = 31 - i;
        let a = w[i];
        let b = w[j];
        w[i] = ((a * (4096 - 3784) + b * 1567 + 2048) >> 12) - a;
        w[j] = ((a * 1567 + b * (3784 - 4096) + 2048) >> 12) + b;
    }
    for k in 4 {
        let i = 8 + k;
        let j = 31 - i;
        let a = w[i];
        let b = w[j];
        w[i] = ((a * -1567 + b * (4096 - 3784) + 2048) >> 12) - b;
        w[j] = ((a * (4096 - 3784) + b * 1567 + 2048) >> 12) - a;
    }
    for i in 8 {
        let a = w[i];
        let b = w[15 - i];
        w[i] = av1_iclip(a + b, mn, mx);
        w[15 - i] = av1_iclip(a - b, mn, mx);
        let c0 = w[16 + i];
        let c1 = w[31 - i];
        w[16 + i] = av1_iclip(c1 - c0, mn, mx);
        w[31 - i] = av1_iclip(c1 + c0, mn, mx);
    }
    for k in 8 {
        let i = 8 + k;
        let a = w[i];
        let b = w[31 - i];
        w[i] = ((b - a) * 181 + 128) >> 8;
        w[31 - i] = ((b + a) * 181 + 128) >> 8;
    }
}

fn av1_dct64_1d(c: i32[:], off: i64, s: i64, mn: i32, mx: i32) {
    av1_dct32_1d_core(c, off, s * 2, mn, mx, true);
    var w: i32[32] = [0; 32];
    av1_dct64_stage0(c, off, s, w);
    av1_dct64_stage1(mn, mx, w);
    av1_dct64_stage2(mn, mx, w);
    av1_dct64_stage3(mn, mx, w);
    guard off >= 0 && off <= c.len && s > 0 else { return; }
    let cs = c[off..];
    guard 63 * s < cs.len else { return; }
    var even: i32[32] = [0; 32];
    for k in 32 { even[k] = cs[2 * k * s]; }
    for k in 32 {
        cs[k * s] = av1_iclip(even[k] + w[31 - k], mn, mx);
        cs[(63 - k) * s] = av1_iclip(even[k] - w[31 - k], mn, mx);
    }
}

fn av1_adst4_1d(c: i32[:], off: i64, s: i64, out_off: i64, os: i64) {
    let in0 = c[off];
    let in1 = c[off + s];
    let in2 = c[off + 2 * s];
    let in3 = c[off + 3 * s];
    c[out_off] = ((1321 * in0 + (3803 - 4096) * in2 + (2482 - 4096) * in3 + (3344 - 4096) * in1 + 2048) >> 12) + in2 + in3 + in1;
    c[out_off + os] = (((2482 - 4096) * in0 - 1321 * in2 - (3803 - 4096) * in3 + (3344 - 4096) * in1 + 2048) >> 12) + in0 - in3 + in1;
    c[out_off + 2 * os] = (209 * (in0 - in2 + in3) + 128) >> 8;
    c[out_off + 3 * os] = (((3803 - 4096) * in0 + (2482 - 4096) * in2 - 1321 * in3 - (3344 - 4096) * in1 + 2048) >> 12) + in0 + in2 - in1;
}

fn av1_adst8_1d(c: i32[:], off: i64, s: i64, mn: i32, mx: i32, out_off: i64, os: i64) {
    let in0 = c[off];
    let in1 = c[off + s];
    let in2 = c[off + 2 * s];
    let in3 = c[off + 3 * s];
    let in4 = c[off + 4 * s];
    let in5 = c[off + 5 * s];
    let in6 = c[off + 6 * s];
    let in7 = c[off + 7 * s];
    let t0a = (((4076 - 4096) * in7 + 401 * in0 + 2048) >> 12) + in7;
    let t1a = ((401 * in7 - (4076 - 4096) * in0 + 2048) >> 12) - in0;
    let t2a = (((3612 - 4096) * in5 + 1931 * in2 + 2048) >> 12) + in5;
    let t3a = ((1931 * in5 - (3612 - 4096) * in2 + 2048) >> 12) - in2;
    var t4a = (1299 * in3 + 1583 * in4 + 1024) >> 11;
    var t5a = (1583 * in3 - 1299 * in4 + 1024) >> 11;
    var t6a = ((1189 * in1 + (3920 - 4096) * in6 + 2048) >> 12) + in6;
    var t7a = (((3920 - 4096) * in1 - 1189 * in6 + 2048) >> 12) + in1;
    let t0 = av1_iclip(t0a + t4a, mn, mx);
    let t1 = av1_iclip(t1a + t5a, mn, mx);
    var t2 = av1_iclip(t2a + t6a, mn, mx);
    var t3 = av1_iclip(t3a + t7a, mn, mx);
    let t4 = av1_iclip(t0a - t4a, mn, mx);
    let t5 = av1_iclip(t1a - t5a, mn, mx);
    let t6 = av1_iclip(t2a - t6a, mn, mx);
    let t7 = av1_iclip(t3a - t7a, mn, mx);
    t4a = (((3784 - 4096) * t4 + 1567 * t5 + 2048) >> 12) + t4;
    t5a = ((1567 * t4 - (3784 - 4096) * t5 + 2048) >> 12) - t5;
    t6a = (((3784 - 4096) * t7 - 1567 * t6 + 2048) >> 12) + t7;
    t7a = ((1567 * t7 + (3784 - 4096) * t6 + 2048) >> 12) + t6;
    c[out_off] = av1_iclip(t0 + t2, mn, mx);
    c[out_off + 7 * os] = -av1_iclip(t1 + t3, mn, mx);
    t2 = av1_iclip(t0 - t2, mn, mx);
    t3 = av1_iclip(t1 - t3, mn, mx);
    c[out_off + os] = -av1_iclip(t4a + t6a, mn, mx);
    c[out_off + 6 * os] = av1_iclip(t5a + t7a, mn, mx);
    let t6o = av1_iclip(t4a - t6a, mn, mx);
    let t7o = av1_iclip(t5a - t7a, mn, mx);
    c[out_off + 3 * os] = -(((t2 + t3) * 181 + 128) >> 8);
    c[out_off + 4 * os] = ((t2 - t3) * 181 + 128) >> 8;
    c[out_off + 2 * os] = ((t6o + t7o) * 181 + 128) >> 8;
    c[out_off + 5 * os] = -(((t6o - t7o) * 181 + 128) >> 8);
}

fn av1_adst16_stage0(c: i32[:], off: i64, s: i64, w: i32[16]&) {
    let in0 = c[off];
    let in1 = c[off + s];
    let in2 = c[off + 2 * s];
    let in3 = c[off + 3 * s];
    let in4 = c[off + 4 * s];
    let in5 = c[off + 5 * s];
    let in6 = c[off + 6 * s];
    let in7 = c[off + 7 * s];
    let in8 = c[off + 8 * s];
    let in9 = c[off + 9 * s];
    let in10 = c[off + 10 * s];
    let in11 = c[off + 11 * s];
    let in12 = c[off + 12 * s];
    let in13 = c[off + 13 * s];
    let in14 = c[off + 14 * s];
    let in15 = c[off + 15 * s];
    w[0] = ((in15 * (4091 - 4096) + in0 * 201 + 2048) >> 12) + in15;
    w[1] = ((in15 * 201 - in0 * (4091 - 4096) + 2048) >> 12) - in0;
    w[2] = ((in13 * (3973 - 4096) + in2 * 995 + 2048) >> 12) + in13;
    w[3] = ((in13 * 995 - in2 * (3973 - 4096) + 2048) >> 12) - in2;
    w[4] = ((in11 * (3703 - 4096) + in4 * 1751 + 2048) >> 12) + in11;
    w[5] = ((in11 * 1751 - in4 * (3703 - 4096) + 2048) >> 12) - in4;
    w[6] = (in9 * 1645 + in6 * 1220 + 1024) >> 11;
    w[7] = (in9 * 1220 - in6 * 1645 + 1024) >> 11;
    w[8] = ((in7 * 2751 + in8 * (3035 - 4096) + 2048) >> 12) + in8;
    w[9] = ((in7 * (3035 - 4096) - in8 * 2751 + 2048) >> 12) + in7;
    w[10] = ((in5 * 2106 + in10 * (3513 - 4096) + 2048) >> 12) + in10;
    w[11] = ((in5 * (3513 - 4096) - in10 * 2106 + 2048) >> 12) + in5;
    w[12] = ((in3 * 1380 + in12 * (3857 - 4096) + 2048) >> 12) + in12;
    w[13] = ((in3 * (3857 - 4096) - in12 * 1380 + 2048) >> 12) + in3;
    w[14] = ((in1 * 601 + in14 * (4052 - 4096) + 2048) >> 12) + in14;
    w[15] = ((in1 * (4052 - 4096) - in14 * 601 + 2048) >> 12) + in1;
}

fn av1_adst16_1d(c: i32[:], off: i64, s: i64, mn: i32, mx: i32, out_off: i64, os: i64) {
    var w: i32[16] = [0; 16];
    av1_adst16_stage0(c, off, s, w);
    for k in 8 {
        let a = w[k];
        let b = w[8 + k];
        w[k] = av1_iclip(a + b, mn, mx);
        w[8 + k] = av1_iclip(a - b, mn, mx);
    }
    let t8 = ((w[8] * (4017 - 4096) + w[9] * 799 + 2048) >> 12) + w[8];
    let t9 = ((w[8] * 799 - w[9] * (4017 - 4096) + 2048) >> 12) - w[9];
    let t10 = ((w[10] * 2276 + w[11] * (3406 - 4096) + 2048) >> 12) + w[11];
    let t11 = ((w[10] * (3406 - 4096) - w[11] * 2276 + 2048) >> 12) + w[10];
    let t12 = ((w[13] * (4017 - 4096) - w[12] * 799 + 2048) >> 12) + w[13];
    let t13 = ((w[13] * 799 + w[12] * (4017 - 4096) + 2048) >> 12) + w[12];
    let t14 = ((w[15] * 2276 - w[14] * (3406 - 4096) + 2048) >> 12) - w[14];
    let t15 = ((w[15] * (3406 - 4096) + w[14] * 2276 + 2048) >> 12) + w[15];
    w[8] = t8;
    w[9] = t9;
    w[10] = t10;
    w[11] = t11;
    w[12] = t12;
    w[13] = t13;
    w[14] = t14;
    w[15] = t15;
    for k in 4 {
        let a = w[k];
        let b = w[4 + k];
        w[k] = av1_iclip(a + b, mn, mx);
        w[4 + k] = av1_iclip(a - b, mn, mx);
        let c0 = w[8 + k];
        let c1 = w[12 + k];
        w[8 + k] = av1_iclip(c0 + c1, mn, mx);
        w[12 + k] = av1_iclip(c0 - c1, mn, mx);
    }
    let u4 = ((w[4] * (3784 - 4096) + w[5] * 1567 + 2048) >> 12) + w[4];
    let u5 = ((w[4] * 1567 - w[5] * (3784 - 4096) + 2048) >> 12) - w[5];
    let u6 = ((w[7] * (3784 - 4096) - w[6] * 1567 + 2048) >> 12) + w[7];
    let u7 = ((w[7] * 1567 + w[6] * (3784 - 4096) + 2048) >> 12) + w[6];
    let u12 = ((w[12] * (3784 - 4096) + w[13] * 1567 + 2048) >> 12) + w[12];
    let u13 = ((w[12] * 1567 - w[13] * (3784 - 4096) + 2048) >> 12) - w[13];
    let u14 = ((w[15] * (3784 - 4096) - w[14] * 1567 + 2048) >> 12) + w[15];
    let u15 = ((w[15] * 1567 + w[14] * (3784 - 4096) + 2048) >> 12) + w[14];
    c[out_off] = av1_iclip(w[0] + w[2], mn, mx);
    c[out_off + 15 * os] = -av1_iclip(w[1] + w[3], mn, mx);
    let t2a = av1_iclip(w[0] - w[2], mn, mx);
    let t3a = av1_iclip(w[1] - w[3], mn, mx);
    c[out_off + 3 * os] = -av1_iclip(u4 + u6, mn, mx);
    c[out_off + 12 * os] = av1_iclip(u5 + u7, mn, mx);
    let t6 = av1_iclip(u4 - u6, mn, mx);
    let t7 = av1_iclip(u5 - u7, mn, mx);
    c[out_off + os] = -av1_iclip(w[8] + w[10], mn, mx);
    c[out_off + 14 * os] = av1_iclip(w[9] + w[11], mn, mx);
    let t10o = av1_iclip(w[8] - w[10], mn, mx);
    let t11o = av1_iclip(w[9] - w[11], mn, mx);
    c[out_off + 2 * os] = av1_iclip(u12 + u14, mn, mx);
    c[out_off + 13 * os] = -av1_iclip(u13 + u15, mn, mx);
    let t14a = av1_iclip(u12 - u14, mn, mx);
    let t15a = av1_iclip(u13 - u15, mn, mx);
    c[out_off + 7 * os] = -(((t2a + t3a) * 181 + 128) >> 8);
    c[out_off + 8 * os] = ((t2a - t3a) * 181 + 128) >> 8;
    c[out_off + 4 * os] = ((t6 + t7) * 181 + 128) >> 8;
    c[out_off + 11 * os] = -(((t6 - t7) * 181 + 128) >> 8);
    c[out_off + 6 * os] = ((t10o + t11o) * 181 + 128) >> 8;
    c[out_off + 9 * os] = -(((t10o - t11o) * 181 + 128) >> 8);
    c[out_off + 5 * os] = -(((t14a + t15a) * 181 + 128) >> 8);
    c[out_off + 10 * os] = ((t14a - t15a) * 181 + 128) >> 8;
}

const AV1_TX_ROW_1D: u8[16] = [0, 0, 1, 1, 0, 2, 2, 2, 1, 3, 3, 0, 3, 1, 3, 2];
const AV1_TX_COL_1D: u8[16] = [0, 1, 0, 1, 2, 0, 2, 1, 2, 3, 0, 3, 1, 3, 2, 3];

fn av1_identity_1d(c: i32[:], off: i64, s: i64, lsz: i32) {
    if lsz == 0 {
        for i in 4 {
            let v = c[off + i * s];
            c[off + i * s] = v + ((v * 1697 + 2048) >> 12);
        }
    } else if lsz == 1 {
        for i in 8 { c[off + i * s] = c[off + i * s] * 2; }
    } else if lsz == 2 {
        for i in 16 {
            let v = c[off + i * s];
            c[off + i * s] = 2 * v + ((v * 1697 + 1024) >> 11);
        }
    } else if lsz == 3 {
        for i in 32 { c[off + i * s] = c[off + i * s] * 4; }
    }
}

inline fn av1_wht4_1d(c: i32[:], off: i64, s: i64) {
    let in0 = c[off];
    let in1 = c[off + s];
    let in2 = c[off + 2 * s];
    let in3 = c[off + 3 * s];
    let t0 = in0 + in1;
    let t2 = in2 - in3;
    let t4 = (t0 - t2) >> 1;
    let t3 = t4 - in3;
    let t1 = t4 - in1;
    c[off] = t0 - t3;
    c[off + s] = t3;
    c[off + 2 * s] = t1;
    c[off + 3 * s] = t2 + t1;
}

fn av1_apply_dct_1d(c: i32[:], off: i64, s: i64, lsz: i32, mn: i32, mx: i32) {
    if lsz == 0 { av1_dct4_1d_core(c, off, s, mn, mx, false); }
    else if lsz == 1 { av1_dct8_1d_core(c, off, s, mn, mx, false); }
    else if lsz == 2 { av1_dct16_1d_core(c, off, s, mn, mx, false); }
    else if lsz == 3 { av1_dct32_1d_core(c, off, s, mn, mx, false); }
    else if lsz == 4 { av1_dct64_1d(c, off, s, mn, mx); }
}

fn av1_apply_adst_1d(c: i32[:], off: i64, s: i64, lsz: i32, mn: i32, mx: i32, flip: bool) {
    let n:       i64 = if lsz == 0 { 4 } else if lsz == 1 { 8 } else { 16 };
    let out_off: i64 = if flip { off + (n - 1) * s } else { off };
    let os:      i64 = if flip { -s } else { s };
    if lsz == 0 { av1_adst4_1d(c, off, s, out_off, os); }
    else if lsz == 1 { av1_adst8_1d(c, off, s, mn, mx, out_off, os); }
    else if lsz == 2 { av1_adst16_1d(c, off, s, mn, mx, out_off, os); }
}

fn av1_apply_1d_tx(c: i32[:], off: i64, s: i64, lsz: i32, t1d: i32, mn: i32, mx: i32) {
    if t1d == AV1_TX1D_DCT {
        av1_apply_dct_1d(c, off, s, lsz, mn, mx);
    } else if t1d == AV1_TX1D_ADST {
        av1_apply_adst_1d(c, off, s, lsz, mn, mx, false);
    } else if t1d == AV1_TX1D_FLIPADST {
        av1_apply_adst_1d(c, off, s, lsz, mn, mx, true);
    } else if t1d == AV1_TX1D_IDENTITY {
        av1_identity_1d(c, off, s, lsz);
    }
}
