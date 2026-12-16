// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 Section 7.18 film grain template generation, scaling LUTs, and 8-bit/10-bit synthesis.
namespace kometa_video;

const AV1_GRAIN_WIDTH:      i32 = 82;
const AV1_GRAIN_HEIGHT:     i32 = 73;
const AV1_SUB_GRAIN_WIDTH:  i32 = 44;
const AV1_SUB_GRAIN_HEIGHT: i32 = 38;
const AV1_GRAIN_BUF_LEN:    i64 = 5986;
const AV1_GRAIN_BLOCK_SIZE: i32 = 32;

// AV1 Section 7.18.3.1 Gaussian noise lookup table (2048 signed 16-bit entries, multiples of 4).
const AV1_GAUSSIAN_SEQUENCE: i16[2048] = [
    56, 568, -180, 172, 124, -84, 172, -64, -900, 24, 820, 224,
    1248, 996, 272, -8, -916, -388, -732, -104, -188, 800, 112, -652,
    -320, -376, 140, -252, 492, -168, 44, -788, 588, -584, 500, -228,
    12, 680, 272, -476, 972, -100, 652, 368, 432, -196, -720, -192,
    1000, -332, 652, -136, -552, -604, -4, 192, -220, -136, 1000, -52,
    372, -96, -624, 124, -24, 396, 540, -12, -104, 640, 464, 244,
    -208, -84, 368, -528, -740, 248, -968, -848, 608, 376, -60, -292,
    -40, -156, 252, -292, 248, 224, -280, 400, -244, 244, -60, 76,
    -80, 212, 532, 340, 128, -36, 824, -352, -60, -264, -96, -612,
    416, -704, 220, -204, 640, -160, 1220, -408, 900, 336, 20, -336,
    -96, -792, 304, 48, -28, -1232, -1172, -448, 104, -292, -520, 244,
    60, -948, 0, -708, 268, 108, 356, -548, 488, -344, -136, 488,
    -196, -224, 656, -236, -1128, 60, 4, 140, 276, -676, -376, 168,
    -108, 464, 8, 564, 64, 240, 308, -300, -400, -456, -136, 56,
    120, -408, -116, 436, 504, -232, 328, 844, -164, -84, 784, -168,
    232, -224, 348, -376, 128, 568, 96, -1244, -288, 276, 848, 832,
    -360, 656, 464, -384, -332, -356, 728, -388, 160, -192, 468, 296,
    224, 140, -776, -100, 280, 4, 196, 44, -36, -648, 932, 16,
    1428, 28, 528, 808, 772, 20, 268, 88, -332, -284, 124, -384,
    -448, 208, -228, -1044, -328, 660, 380, -148, -300, 588, 240, 540,
    28, 136, -88, -436, 256, 296, -1000, 1400, 0, -48, 1056, -136,
    264, -528, -1108, 632, -484, -592, -344, 796, 124, -668, -768, 388,
    1296, -232, -188, -200, -288, -4, 308, 100, -168, 256, -500, 204,
    -508, 648, -136, 372, -272, -120, -1004, -552, -548, -384, 548, -296,
    428, -108, -8, -912, -324, -224, -88, -112, -220, -100, 996, -796,
    548, 360, -216, 180, 428, -200, -212, 148, 96, 148, 284, 216,
    -412, -320, 120, -300, -384, -604, -572, -332, -8, -180, -176, 696,
    116, -88, 628, 76, 44, -516, 240, -208, -40, 100, -592, 344,
    -308, -452, -228, 20, 916, -1752, -136, -340, -804, 140, 40, 512,
    340, 248, 184, -492, 896, -156, 932, -628, 328, -688, -448, -616,
    -752, -100, 560, -1020, 180, -800, -64, 76, 576, 1068, 396, 660,
    552, -108, -28, 320, -628, 312, -92, -92, -472, 268, 16, 560,
    516, -672, -52, 492, -100, 260, 384, 284, 292, 304, -148, 88,
    -152, 1012, 1064, -228, 164, -376, -684, 592, -392, 156, 196, -524,
    -64, -884, 160, -176, 636, 648, 404, -396, -436, 864, 424, -728,
    988, -604, 904, -592, 296, -224, 536, -176, -920, 436, -48, 1176,
    -884, 416, -776, -824, -884, 524, -548, -564, -68, -164, -96, 692,
    364, -692, -1012, -68, 260, -480, 876, -1116, 452, -332, -352, 892,
    -1088, 1220, -676, 12, -292, 244, 496, 372, -32, 280, 200, 112,
    -440, -96, 24, -644, -184, 56, -432, 224, -980, 272, -260, 144,
    -436, 420, 356, 364, -528, 76, 172, -744, -368, 404, -752, -416,
    684, -688, 72, 540, 416, 92, 444, 480, -72, -1416, 164, -1172,
    -68, 24, 424, 264, 1040, 128, -912, -524, -356, 64, 876, -12,
    4, -88, 532, 272, -524, 320, 276, -508, 940, 24, -400, -120,
    756, 60, 236, -412, 100, 376, -484, 400, -100, -740, -108, -260,
    328, -268, 224, -200, -416, 184, -604, -564, -20, 296, 60, 892,
    -888, 60, 164, 68, -760, 216, -296, 904, -336, -28, 404, -356,
    -568, -208, -1480, -512, 296, 328, -360, -164, -1560, -776, 1156, -428,
    164, -504, -112, 120, -216, -148, -264, 308, 32, 64, -72, 72,
    116, 176, -64, -272, 460, -536, -784, -280, 348, 108, -752, -132,
    524, -540, -776, 116, -296, -1196, -288, -560, 1040, -472, 116, -848,
    -1116, 116, 636, 696, 284, -176, 1016, 204, -864, -648, -248, 356,
    972, -584, -204, 264, 880, 528, -24, -184, 116, 448, -144, 828,
    524, 212, -212, 52, 12, 200, 268, -488, -404, -880, 824, -672,
    -40, 908, -248, 500, 716, -576, 492, -576, 16, 720, -108, 384,
    124, 344, 280, 576, -500, 252, 104, -308, 196, -188, -8, 1268,
    296, 1032, -1196, 436, 316, 372, -432, -200, -660, 704, -224, 596,
    -132, 268, 32, -452, 884, 104, -1008, 424, -1348, -280, 4, -1168,
    368, 476, 696, 300, -8, 24, 180, -592, -196, 388, 304, 500,
    724, -160, 244, -84, 272, -256, -420, 320, 208, -144, -156, 156,
    364, 452, 28, 540, 316, 220, -644, -248, 464, 72, 360, 32,
    -388, 496, -680, -48, 208, -116, -408, 60, -604, -392, 548, -840,
    784, -460, 656, -544, -388, -264, 908, -800, -628, -612, -568, 572,
    -220, 164, 288, -16, -308, 308, -112, -636, -760, 280, -668, 432,
    364, 240, -196, 604, 340, 384, 196, 592, -44, -500, 432, -580,
    -132, 636, -76, 392, 4, -412, 540, 508, 328, -356, -36, 16,
    -220, -64, -248, -60, 24, -192, 368, 1040, 92, -24, -1044, -32,
    40, 104, 148, 192, -136, -520, 56, -816, -224, 732, 392, 356,
    212, -80, -424, -1008, -324, 588, -1496, 576, 460, -816, -848, 56,
    -580, -92, -1372, -112, -496, 200, 364, 52, -140, 48, -48, -60,
    84, 72, 40, 132, -356, -268, -104, -284, -404, 732, -520, 164,
    -304, -540, 120, 328, -76, -460, 756, 388, 588, 236, -436, -72,
    -176, -404, -316, -148, 716, -604, 404, -72, -88, -888, -68, 944,
    88, -220, -344, 960, 472, 460, -232, 704, 120, 832, -228, 692,
    -508, 132, -476, 844, -748, -364, -44, 1116, -1104, -1056, 76, 428,
    552, -692, 60, 356, 96, -384, -188, -612, -576, 736, 508, 892,
    352, -1132, 504, -24, -352, 324, 332, -600, -312, 292, 508, -144,
    -8, 484, 48, 284, -260, -240, 256, -100, -292, -204, -44, 472,
    -204, 908, -188, -1000, -256, 92, 1164, -392, 564, 356, 652, -28,
    -884, 256, 484, -192, 760, -176, 376, -524, -452, -436, 860, -736,
    212, 124, 504, -476, 468, 76, -472, 552, -692, -944, -620, 740,
    -240, 400, 132, 20, 192, -196, 264, -668, -1012, -60, 296, -316,
    -828, 76, -156, 284, -768, -448, -832, 148, 248, 652, 616, 1236,
    288, -328, -400, -124, 588, 220, 520, -696, 1032, 768, -740, -92,
    -272, 296, 448, -464, 412, -200, 392, 440, -200, 264, -152, -260,
    320, 1032, 216, 320, -8, -64, 156, -1016, 1084, 1172, 536, 484,
    -432, 132, 372, -52, -256, 84, 116, -352, 48, 116, 304, -384,
    412, 924, -300, 528, 628, 180, 648, 44, -980, -220, 1320, 48,
    332, 748, 524, -268, -720, 540, -276, 564, -344, -208, -196, 436,
    896, 88, -392, 132, 80, -964, -288, 568, 56, -48, -456, 888,
    8, 552, -156, -292, 948, 288, 128, -716, -292, 1192, -152, 876,
    352, -600, -260, -812, -468, -28, -120, -32, -44, 1284, 496, 192,
    464, 312, -76, -516, -380, -456, -1012, -48, 308, -156, 36, 492,
    -156, -808, 188, 1652, 68, -120, -116, 316, 160, -140, 352, 808,
    -416, 592, 316, -480, 56, 528, -204, -568, 372, -232, 752, -344,
    744, -4, 324, -416, -600, 768, 268, -248, -88, -132, -420, -432,
    80, -288, 404, -316, -1216, -588, 520, -108, 92, -320, 368, -480,
    -216, -92, 1688, -300, 180, 1020, -176, 820, -68, -228, -260, 436,
    -904, 20, 40, -508, 440, -736, 312, 332, 204, 760, -372, 728,
    96, -20, -632, -520, -560, 336, 1076, -64, -532, 776, 584, 192,
    396, -728, -520, 276, -188, 80, -52, -612, -252, -48, 648, 212,
    -688, 228, -52, -260, 428, -412, -272, -404, 180, 816, -796, 48,
    152, 484, -88, -216, 988, 696, 188, -528, 648, -116, -180, 316,
    476, 12, -564, 96, 476, -252, -364, -376, -392, 556, -256, -576,
    260, -352, 120, -16, -136, -260, -492, 72, 556, 660, 580, 616,
    772, 436, 424, -32, -324, -1268, 416, -324, -80, 920, 160, 228,
    724, 32, -516, 64, 384, 68, -128, 136, 240, 248, -204, -68,
    252, -932, -120, -480, -628, -84, 192, 852, -404, -288, -132, 204,
    100, 168, -68, -196, -868, 460, 1080, 380, -80, 244, 0, 484,
    -888, 64, 184, 352, 600, 460, 164, 604, -196, 320, -64, 588,
    -184, 228, 12, 372, 48, -848, -344, 224, 208, -200, 484, 128,
    -20, 272, -468, -840, 384, 256, -720, -520, -464, -580, 112, -120,
    644, -356, -208, -608, -528, 704, 560, -424, 392, 828, 40, 84,
    200, -152, 0, -144, 584, 280, -120, 80, -556, -972, -196, -472,
    724, 80, 168, -32, 88, 160, -688, 0, 160, 356, 372, -776,
    740, -128, 676, -248, -480, 4, -364, 96, 544, 232, -1032, 956,
    236, 356, 20, -40, 300, 24, -676, -596, 132, 1120, -104, 532,
    -1096, 568, 648, 444, 508, 380, 188, -376, -604, 1488, 424, 24,
    756, -220, -192, 716, 120, 920, 688, 168, 44, -460, 568, 284,
    1144, 1160, 600, 424, 888, 656, -356, -320, 220, 316, -176, -724,
    -188, -816, -628, -348, -228, -380, 1012, -452, -660, 736, 928, 404,
    -696, -72, -268, -892, 128, 184, -344, -780, 360, 336, 400, 344,
    428, 548, -112, 136, -228, -216, -820, -516, 340, 92, -136, 116,
    -300, 376, -244, 100, -316, -520, -284, -12, 824, 164, -548, -180,
    -128, 116, -924, -828, 268, -368, -580, 620, 192, 160, 0, -1676,
    1068, 424, -56, -360, 468, -156, 720, 288, -528, 556, -364, 548,
    -148, 504, 316, 152, -648, -620, -684, -24, -376, -384, -108, -920,
    -1032, 768, 180, -264, -508, -1268, -260, -60, 300, -240, 988, 724,
    -376, -576, -212, -736, 556, 192, 1092, -620, -880, 376, -56, -4,
    -216, -32, 836, 268, 396, 1332, 864, -600, 100, 56, -412, -92,
    356, 180, 884, -468, -436, 292, -388, -804, -704, -840, 368, -348,
    140, -724, 1536, 940, 372, 112, -372, 436, -480, 1136, 296, -32,
    -228, 132, -48, -220, 868, -1016, -60, -1044, -464, 328, 916, 244,
    12, -736, -296, 360, 468, -376, -108, -92, 788, 368, -56, 544,
    400, -672, -420, 728, 16, 320, 44, -284, -380, -796, 488, 132,
    204, -596, -372, 88, -152, -908, -636, -572, -624, -116, -692, -200,
    -56, 276, -88, 484, -324, 948, 864, 1000, -456, -184, -276, 292,
    -296, 156, 676, 320, 160, 908, -84, -1236, -288, -116, 260, -372,
    -644, 732, -756, -96, 84, 344, -520, 348, -688, 240, -84, 216,
    -1044, -136, -676, -396, -1500, 960, -40, 176, 168, 1516, 420, -504,
    -344, -364, -360, 1216, -940, -380, -212, 252, -660, -708, 484, -444,
    -152, 928, -120, 1112, 476, -260, 560, -148, -344, 108, -196, 228,
    -288, 504, 560, -328, -88, 288, -1008, 460, -228, 468, -836, -196,
    76, 388, 232, 412, -1168, -716, -644, 756, -172, -356, -504, 116,
    432, 528, 48, 476, -168, -608, 448, 160, -532, -272, 28, -676,
    -12, 828, 980, 456, 520, 104, -104, 256, -344, -4, -28, -368,
    -52, -524, -572, -556, -200, 768, 1124, -208, -512, 176, 232, 248,
    -148, -888, 604, -600, -304, 804, -156, -212, 488, -192, -804, -256,
    368, -360, -916, -328, 228, -240, -448, -472, 856, -556, -364, 572,
    -12, -156, -368, -340, 432, 252, -752, -152, 288, 268, -580, -848,
    -592, 108, -76, 244, 312, -716, 592, -80, 436, 360, 4, -248,
    160, 516, 584, 732, 44, -468, -280, -292, -156, -588, 28, 308,
    912, 24, 124, 156, 180, -252, 944, -924, -772, -520, -428, -624,
    300, -212, -1144, 32, -724, 800, -1128, -212, -1288, -848, 180, -416,
    440, 192, -576, -792, -76, -1080, 80, -532, -352, -132, 380, -820,
    148, 1112, 128, 164, 456, 700, -924, 144, -668, -384, 648, -832,
    508, 552, -52, -100, -656, 208, -568, 748, -88, 680, 232, 300,
    192, -408, -1012, -152, -252, -268, 272, -876, -664, -648, -332, -136,
    16, 12, 1152, -28, 332, -536, 320, -672, -460, -316, 532, -260,
    228, -40, 1052, -816, 180, 88, -496, -556, -672, -368, 428, 92,
    356, 404, -408, 252, 196, -176, -556, 792, 268, 32, 372, 40,
    96, -332, 328, 120, 372, -900, -40, 472, -264, -592, 952, 128,
    656, 112, 664, -232, 420, 4, -344, -464, 556, 244, -416, -32,
    252, 0, -412, 188, -696, 508, -476, 324, -1096, 656, -312, 560,
    264, -136, 304, 160, -64, -580, 248, 336, -720, 560, -348, -288,
    -276, -196, -500, 852, -544, -236, -1128, -992, -776, 116, 56, 52,
    860, 884, 212, -12, 168, 1020, 512, -552, 924, -148, 716, 188,
    164, -340, -520, -184, 880, -152, -680, -208, -1156, -300, -528, -472,
    364, 100, -744, -1056, -32, 540, 280, 144, -676, -32, -232, -280,
    -224, 96, 568, -76, 172, 148, 148, 104, 32, -296, -32, 788,
    -80, 32, -16, 280, 288, 944, 428, -484,
];

// AV1 Section 4.7 signed rounding right-shift `Round2(x, shift)`.
inline fn av1_round2(x: i32, shift: i32) -> i32 {
    if shift <= 0 { return x; }
    let sh = shift as! u32;
    return (x + (1 << (sh - 1))) >> sh;
}

// AV1 Section 7.18.3.2 16-bit LFSR pseudo-random number generator returning `bits` bits.
fn av1_get_random_number(bits: i32, seed: u16&) -> i32 {
    guard bits > 0 && bits <= 16 else { return 0; }
    let r: u32 = seed;
    let bit = ((r >> 0) ^ (r >> 1) ^ (r >> 3) ^ (r >> 12)) & 1;
    let next = ((r >> 1) | (bit << 15)) & 0xFFFF;
    seed = next as! u16;
    let sh = (16 - bits) as! u32;
    let mask: u32 = ((1 as u32) << (bits as! u32)) - 1;
    return ((next >> sh) & mask) as! i32;
}

fn av1_grain_fill_const_u8(dst: u8[:], start: i64, end: i64, val: u8) {
    guard start >= 0 && start <= end && end <= dst.len else { return; }
    for i in start..end { dst[i] = val; }
}

fn av1_grain_init_scaling_seg(
    scaling: u8[:],
    bx:      i32,
    by:      i32,
    ex:      i32,
    ey:      i32,
    shift_x: i32,
) {
    let dx = ex - bx;
    guard dx > 0 && shift_x >= 0 && shift_x <= 2 else { return; }
    let sh = shift_x as! u32;
    let dy = ey - by;
    let delta = dy * ((0x10000 + (dx >> 1)) / dx);
    var d = 0x8000;
    let dx64: i64 = dx;
    for x in dx64 {
        let bx_x: i32 = bx + (x as! i32);
        let idx:  i64 = bx_x << sh;
        guard idx >= 0 && idx < scaling.len else { return; }
        scaling[idx] = (by + (d >> 16)) as! u8;
        d += delta;
    }
}

fn av1_grain_interp_10bit_seg(scaling: u8[:], bx: i32, ex: i32, shift_x: i32) {
    guard shift_x > 0 && shift_x <= 2 else { return; }
    let sh = shift_x as! u32;
    let step:   i32 = 1 << sh;
    let rnd:    i32 = step >> 1;
    let step64: i64 = step;
    let sx0:    i32 = bx << sh;
    let sx1:    i32 = ex << sh;
    let sx1_64: i64 = sx1;
    guard sx0 >= 0 && sx0 < sx1 && sx1_64 < scaling.len else { return; }
    var x: i32 = sx0;
    while x + step <= sx1 {
        let xp64: i64 = x + step;
        guard x >= 0 && xp64 < scaling.len else { return; }
        let s0: i32 = scaling[x];
        let s1: i32 = scaling[x + step];
        let range = s1 - s0;
        var r = rnd;
        for n in 1..step64 {
            r += range;
            let dst_idx: i64 = x + (n as! i32);
            guard dst_idx >= 0 && dst_idx < scaling.len else { return; }
            scaling[dst_idx] = (s0 + (r >> sh)) as! u8;
        }
        x += step;
    }
}

// AV1 Section 7.18.3.4 piece-wise linear scaling lookup table initialization (`bd` = 8 or 10).
fn av1_grain_init_scaling(
    points_val:   const u8[:],
    points_scale: const u8[:],
    num:          i32,
    bd:           i32,
    scaling:      u8[:],
) {
    guard bd == 8 || bd == 10 else { return; }
    let shift_x = bd - 8;
    let scaling_size: i32 = 1 << (bd as! u32);
    let sz64:         i64 = scaling_size;
    let num64:        i64 = num;
    guard scaling.len >= sz64 else { return; }
    if num <= 0 {
        av1_grain_fill_const_u8(scaling, 0, sz64, 0);
        return;
    }
    guard num64 <= points_val.len && num64 <= points_scale.len else { return; }
    let sh = shift_x as! u32;
    let v0:       i32 = points_val[0];
    let head_end: i32 = av1_imin(v0 << sh, scaling_size);
    let head64:   i64 = head_end;
    av1_grain_fill_const_u8(scaling, 0, head64, points_scale[0]);
    let n_segs: i64 = num - 1;
    for i in 0..n_segs {
        let bx: i32 = points_val[i];
        let by: i32 = points_scale[i];
        let ex: i32 = points_val[i + 1];
        let ey: i32 = points_scale[i + 1];
        av1_grain_init_scaling_seg(scaling, bx, by, ex, ey, shift_x);
    }
    let last_v:     i32 = points_val[num - 1];
    let tail_start: i32 = av1_imin(last_v << sh, scaling_size);
    let tail64:     i64 = tail_start;
    av1_grain_fill_const_u8(scaling, tail64, sz64, points_scale[num - 1]);
    if shift_x > 0 {
        for i in 0..n_segs {
            let bx: i32 = points_val[i];
            let ex: i32 = points_val[i + 1];
            av1_grain_interp_10bit_seg(scaling, bx, ex, shift_x);
        }
    }
}

fn av1_grain_fill_white_noise(buf: i16[:], w: i32, h: i32, seed_init: u16, shift: i32) {
    guard w > 0 && h > 0 && w <= AV1_GRAIN_WIDTH && h <= AV1_GRAIN_HEIGHT else { return; }
    guard buf.len >= AV1_GRAIN_BUF_LEN else { return; }
    var seed = seed_init;
    let w64:  i64 = w;
    let h64:  i64 = h;
    let gw64: i64 = AV1_GRAIN_WIDTH;
    for y in h64 {
        let row_off = y * gw64;
        guard row_off >= 0 && row_off + w64 <= buf.len else { return; }
        for x in w64 {
            let idx = av1_get_random_number(11, seed);
            let idx64: i64 = idx;
            guard idx >= 0 && idx64 < AV1_GAUSSIAN_SEQUENCE.len else { return; }
            let g: i32 = AV1_GAUSSIAN_SEQUENCE[idx];
            buf[row_off + x] = av1_round2(g, shift) as! i16;
        }
    }
}

fn av1_grain_uv_luma_tap(y_buf: const i16[:], x: i32, y: i32, ss_x: i32, ss_y: i32) -> i32 {
    let lx = ((x - 3) << (ss_x as! u32)) + 3;
    let ly = ((y - 3) << (ss_y as! u32)) + 3;
    let nx = ss_x + 1;
    let ny = ss_y + 1;
    guard lx >= 0 && lx + nx <= AV1_GRAIN_WIDTH && ly >= 0 && ly + ny <= AV1_GRAIN_HEIGHT else { return 0; }
    guard y_buf.len >= AV1_GRAIN_BUF_LEN else { return 0; }
    var sum: i32 = 0;
    let nx64: i64 = nx;
    let ny64: i64 = ny;
    let lx64: i64 = lx;
    let ly64: i64 = ly;
    let gw64: i64 = AV1_GRAIN_WIDTH;
    for iy in ny64 {
        let row_off = (ly64 + iy) * gw64 + lx64;
        guard row_off >= 0 && row_off + nx64 <= y_buf.len else { return 0; }
        for ix in nx64 {
            let v: i32 = y_buf[row_off + ix];
            sum += v;
        }
    }
    return av1_round2(sum, ss_x + ss_y);
}

fn av1_grain_ar_y_pixel(
    buf:      i16[:],
    x:        i32,
    y:        i32,
    ar_lag:   i32,
    coeffs:   const i8[:],
    ar_shift: i32,
    g_min:    i32,
    g_max:    i32,
) {
    var idx: i64 = 0;
    var sum: i32 = 0;
    let lag:  i64 = ar_lag;
    let x64:  i64 = x;
    let y64:  i64 = y;
    let gw64: i64 = AV1_GRAIN_WIDTH;
    for dy in (-lag)..1 {
        let ry = (y64 + dy) * gw64;
        for dx in (-lag)..(lag + 1) {
            if dx == 0 && dy == 0 { break; }
            let bidx = ry + x64 + dx;
            guard idx < coeffs.len && bidx >= 0 && bidx < buf.len else { return; }
            let c: i32 = coeffs[idx];
            let v: i32 = buf[bidx];
            sum += c * v;
            idx += 1;
        }
    }
    let cur_idx = y64 * gw64 + x64;
    guard cur_idx >= 0 && cur_idx < buf.len else { return; }
    let cur: i32 = buf[cur_idx];
    buf[cur_idx] = av1_iclip(cur + av1_round2(sum, ar_shift), g_min, g_max) as! i16;
}

fn av1_grain_ar_uv_row(
    uv_buf: const i16[:],
    ry:     i64,
    x:      i32,
    y:      i32,
    dy:     i64,
    lag:    i64,
    coeffs: const i8[:],
    idx:    i64&,
    sum:    i32&,
) -> bool {
    let x64: i64 = x;
    let _ = y;
    for dx in (-lag)..(lag + 1) {
        if dx == 0 && dy == 0 { break; }
        let bidx = ry + x64 + dx;
        guard idx < coeffs.len && bidx >= 0 && bidx < uv_buf.len else { return false; }
        let c: i32 = coeffs[idx];
        let v: i32 = uv_buf[bidx];
        sum += c * v;
        idx += 1;
    }
    return true;
}

fn av1_grain_ar_uv_pixel(
    uv_buf:   i16[:],
    y_buf:    const i16[:],
    x:        i32,
    y:        i32,
    ar_lag:   i32,
    ss_x:     i32,
    ss_y:     i32,
    has_y:    bool,
    coeffs:   const i8[:],
    ar_shift: i32,
    g_min:    i32,
    g_max:    i32,
) {
    var idx: i64 = 0;
    var sum: i32 = 0;
    let lag:  i64 = ar_lag;
    let x64:  i64 = x;
    let y64:  i64 = y;
    let gw64: i64 = AV1_GRAIN_WIDTH;
    for dy in (-lag)..1 {
        let ry = (y64 + dy) * gw64;
        if !av1_grain_ar_uv_row(uv_buf, ry, x, y, dy, lag, coeffs, idx, sum) { return; }
    }
    if has_y && idx < coeffs.len {
        let cc: i32 = coeffs[idx];
        sum += av1_grain_uv_luma_tap(y_buf, x, y, ss_x, ss_y) * cc;
    }
    let cur_idx = y64 * gw64 + x64;
    guard cur_idx >= 0 && cur_idx < uv_buf.len else { return; }
    let cur: i32 = uv_buf[cur_idx];
    uv_buf[cur_idx] = av1_iclip(cur + av1_round2(sum, ar_shift), g_min, g_max) as! i16;
}

fn av1_grain_generate_y(grain: const Av1FilmGrainParams&, bd: i32, y_buf: i16[:]) {
    let shift: i32 = 4 - (bd - 8) + grain.grain_scale_shift;
    let g_ctr: i32 = (128 as i32) << ((bd - 8) as! u32);
    let g_min: i32 = -g_ctr;
    let g_max: i32 = g_ctr - 1;
    av1_grain_fill_white_noise(y_buf, AV1_GRAIN_WIDTH, AV1_GRAIN_HEIGHT, grain.grain_seed, shift);
    if grain.ar_coeff_lag <= 0 { return; }
    let ar_shift: i32 = grain.ar_coeff_shift_minus_6 + 6;
    let gh64:     i64 = AV1_GRAIN_HEIGHT;
    let gw_end:   i64 = AV1_GRAIN_WIDTH - 3;
    for y in 3..gh64 {
        for x in 3..gw_end {
            av1_grain_ar_y_pixel(
                y_buf, x as! i32, y as! i32, grain.ar_coeff_lag,
                grain.ar_coeffs_y[..], ar_shift, g_min, g_max,
            );
        }
    }
}

fn av1_grain_generate_uv(
    grain:  const Av1FilmGrainParams&,
    bd:     i32,
    uv:     i32,
    ss_x:   i32,
    ss_y:   i32,
    y_buf:  const i16[:],
    uv_buf: i16[:],
) {
    let shift:    i32 = 4 - (bd - 8) + grain.grain_scale_shift;
    let g_ctr:    i32 = (128 as i32) << ((bd - 8) as! u32);
    let g_min:    i32 = -g_ctr;
    let g_max:    i32 = g_ctr - 1;
    let cw:       i32 = if ss_x != 0 { AV1_SUB_GRAIN_WIDTH } else { AV1_GRAIN_WIDTH };
    let ch:       i32 = if ss_y != 0 { AV1_SUB_GRAIN_HEIGHT } else { AV1_GRAIN_HEIGHT };
    let base:     u32 = grain.grain_seed;
    let seed_xor: u32 = if uv == 0 { 0xb524 } else { 0x49d8 };
    let init_seed = ((base ^ seed_xor) & 0xFFFF) as! u16;
    av1_grain_fill_white_noise(uv_buf, cw, ch, init_seed, shift);
    let has_y = grain.num_y_points > 0;
    if grain.ar_coeff_lag <= 0 && !has_y { return; }
    let ar_shift: i32 = grain.ar_coeff_shift_minus_6 + 6;
    let coeffs = if uv == 0 { grain.ar_coeffs_cb[..] } else { grain.ar_coeffs_cr[..] };
    let ch64:   i64 = ch;
    let cw_end: i64 = cw - 3;
    for y in 3..ch64 {
        for x in 3..cw_end {
            av1_grain_ar_uv_pixel(
                uv_buf, y_buf, x as! i32, y as! i32, grain.ar_coeff_lag,
                ss_x, ss_y, has_y, coeffs, ar_shift, g_min, g_max,
            );
        }
    }
}

struct Av1GrainBlockOffsets {
    o00: i32 = 0,
    o10: i32 = 0,
    o01: i32 = 0,
    o11: i32 = 0,
}

inline fn av1_grain_sample_lut(
    lut:     const i16[:],
    randval: i32,
    ss_x:    i32,
    ss_y:    i32,
    bx:      i32,
    by:      i32,
    x:       i32,
    y:       i32,
) -> i32 {
    let shx = ss_x as! u32;
    let shy = ss_y as! u32;
    let offx = 3 + (2 >> shx) * (3 + (randval >> 4));
    let offy = 3 + (2 >> shy) * (3 + (randval & 15));
    let gx:   i64 = offx + x + ((AV1_GRAIN_BLOCK_SIZE >> shx) * bx);
    let gy:   i64 = offy + y + ((AV1_GRAIN_BLOCK_SIZE >> shy) * by);
    let gw64: i64 = AV1_GRAIN_WIDTH;
    let idx = gy * gw64 + gx;
    guard idx >= 0 && idx < lut.len else { return 0; }
    let v: i32 = lut[idx];
    return v;
}

fn av1_grain_blend_pair(old_g: i32, cur_g: i32, ss: i32, pos: i32, g_min: i32, g_max: i32) -> i32 {
    var w0: i32 = 23;
    var w1: i32 = 22;
    if ss == 0 {
        w0 = if pos == 0 { 27 } else { 17 };
        w1 = if pos == 0 { 17 } else { 27 };
    }
    return av1_iclip(av1_round2(old_g * w0 + cur_g * w1, 5), g_min, g_max);
}

fn av1_grain_block_sample(
    lut:    const i16[:],
    offs:   const Av1GrainBlockOffsets&,
    ss_x:   i32,
    ss_y:   i32,
    x:      i32,
    y:      i32,
    xstart: i32,
    ystart: i32,
    g_min:  i32,
    g_max:  i32,
) -> i32 {
    let cur = av1_grain_sample_lut(lut, offs.o00, ss_x, ss_y, 0, 0, x, y);
    if y >= ystart && x >= xstart { return cur; }
    if y >= ystart {
        let old_l = av1_grain_sample_lut(lut, offs.o10, ss_x, ss_y, 1, 0, x, y);
        return av1_grain_blend_pair(old_l, cur, ss_x, x, g_min, g_max);
    }
    let top = av1_grain_sample_lut(lut, offs.o01, ss_x, ss_y, 0, 1, x, y);
    if x >= xstart {
        return av1_grain_blend_pair(top, cur, ss_y, y, g_min, g_max);
    }
    let old_tl = av1_grain_sample_lut(lut, offs.o11, ss_x, ss_y, 1, 1, x, y);
    let old_l = av1_grain_sample_lut(lut, offs.o10, ss_x, ss_y, 1, 0, x, y);
    let top_b = av1_grain_blend_pair(old_tl, top, ss_x, x, g_min, g_max);
    let cur_b = av1_grain_blend_pair(old_l, cur, ss_x, x, g_min, g_max);
    return av1_grain_blend_pair(top_b, cur_b, ss_y, y, g_min, g_max);
}

fn av1_grain_row_seed(grain_seed: u16, row: i32) -> u16 {
    let base: u32 = grain_seed;
    let hi:   u32 = (((row * 37 + 178) & 255) << 8) as! u32;
    let lo:   u32 = ((row * 173 + 105) & 255) as! u32;
    return ((base ^ hi ^ lo) & 0xFFFF) as! u16;
}

fn av1_grain_step_offsets(
    offs:    Av1GrainBlockOffsets&,
    seed0:   u16&,
    seed1:   u16&,
    overlap: bool,
    has_top: bool,
    has_lft: bool,
) {
    if overlap && has_lft {
        offs.o10 = offs.o00;
        if has_top { offs.o11 = offs.o01; }
    }
    offs.o00 = av1_get_random_number(8, seed0);
    if overlap && has_top {
        offs.o01 = av1_get_random_number(8, seed1);
    }
}

struct Av1GrainCtx {
    w:           i64  = 0,
    h:           i64  = 0,
    cw:          i64  = 0,
    ch:          i64  = 0,
    y_stride:    i64  = 0,
    uv_stride:   i64  = 0,
    bd:          i32  = 8,
    is_10:       bool = false,
    pb:          i64  = 1,
    g_min:       i32  = -128,
    g_max:       i32  = 127,
    min_px:      i32  = 0,
    max_y:       i32  = 255,
    max_uv:      i32  = 255,
    grain_scale: i32  = 8,
    overlap:     bool = false,
}

inline fn av1_grain_read_px(data: const u8[:], off: i64, is_10: bool) -> i32 {
    if is_10 {
        guard off >= 0 && off + 1 < data.len else { return 0; }
        let lo: i32 = data[off];
        let hi: i32 = data[off + 1];
        return (lo | (hi << 8)) & 1023;
    }
    guard off >= 0 && off < data.len else { return 0; }
    let v: i32 = data[off];
    return v;
}

inline fn av1_grain_write_px(data: u8[:], off: i64, val: i32, is_10: bool) {
    if is_10 {
        guard off >= 0 && off + 1 < data.len else { return; }
        data[off] = (val & 255) as! u8;
        data[off + 1] = ((val >> 8) & 3) as! u8;
        return;
    }
    guard off >= 0 && off < data.len else { return; }
    data[off] = val as! u8;
}

inline fn av1_grain_scale_at(sc: const u8[:], idx: i32) -> i32 {
    let i: i64 = idx;
    guard i >= 0 && i < sc.len else { return 0; }
    let v: i32 = sc[i];
    return v;
}

inline fn av1_grain_ave_luma(y_data: const u8[:], ctx: const Av1GrainCtx&, ss_x: i32, ss_y: i32, cx: i32, cy: i32) -> i32 {
    let cx64: i64 = cx;
    let lx0 = cx64 << (ss_x as! u32);
    let ly: i64 = cy;
    let lys = ly << (ss_y as! u32);
    guard lys >= 0 && lys < ctx.h && lx0 >= 0 && lx0 < ctx.w else { return 0; }
    let row_off = lys * ctx.y_stride;
    let y0 = av1_grain_read_px(y_data, row_off + lx0 * ctx.pb, ctx.is_10);
    if ss_x == 0 { return y0; }
    let lx1 = av1_imin64(lx0 + 1, ctx.w - 1);
    let y1 = av1_grain_read_px(y_data, row_off + lx1 * ctx.pb, ctx.is_10);
    return av1_round2(y0 + y1, 1);
}

fn av1_grain_apply_y_block(
    y_data: u8[:], ctx: const Av1GrainCtx&, y_lut: const i16[:], sc_y: const u8[:],
    offs:   const Av1GrainBlockOffsets&, x0: i32, y0: i32, has_top: bool, has_lft: bool,
) {
    let x0_64: i64 = x0;
    let y0_64: i64 = y0;
    let bs64:  i64 = AV1_GRAIN_BLOCK_SIZE;
    let bw = av1_imin64(bs64, ctx.w - x0_64) as! i32;
    let bh = av1_imin64(bs64, ctx.h - y0_64) as! i32;
    guard bw > 0 && bh > 0 else { return; }
    let xstart: i32 = if ctx.overlap && has_lft { 2 } else { 0 };
    let ystart: i32 = if ctx.overlap && has_top { 2 } else { 0 };
    for y in bh {
        let cy64: i64 = y0 + y;
        let row_off = cy64 * ctx.y_stride + x0_64 * ctx.pb;
        for x in bw {
            let x64: i64 = x;
            let off = row_off + x64 * ctx.pb;
            let orig = av1_grain_read_px(y_data, off, ctx.is_10);
            let sc = av1_grain_scale_at(sc_y, orig);
            let g = av1_grain_block_sample(y_lut, offs, 0, 0, x, y, xstart, ystart, ctx.g_min, ctx.g_max);
            let out_px = av1_iclip(orig + av1_round2(g * sc, ctx.grain_scale), ctx.min_px, ctx.max_y);
            av1_grain_write_px(y_data, off, out_px, ctx.is_10);
        }
    }
}

fn av1_grain_apply_uv_px(
    uv_data: u8[:], y_data: const u8[:], ctx: const Av1GrainCtx&, uv_lut: const i16[:],
    sc_uv:   const u8[:], offs: const Av1GrainBlockOffsets&, ss_x: i32, ss_y: i32,
    off:     i64, x: i32, y: i32, cx: i32, cy: i32, xstart: i32, ystart: i32,
    mult:    i32, luma_mult: i32, uv_off_sh: i32, peak: i32, from_luma: bool,
) {
    let orig = av1_grain_read_px(uv_data, off, ctx.is_10);
    let ave_y = av1_grain_ave_luma(y_data, ctx, ss_x, ss_y, cx, cy);
    let s_idx = if from_luma { ave_y } else {
        av1_iclip(((orig * mult + ave_y * luma_mult) >> 6) + uv_off_sh, 0, peak)
    };
    let sc = av1_grain_scale_at(sc_uv, s_idx);
    let g = av1_grain_block_sample(uv_lut, offs, ss_x, ss_y, x, y, xstart, ystart, ctx.g_min, ctx.g_max);
    let out_px = av1_iclip(orig + av1_round2(g * sc, ctx.grain_scale), ctx.min_px, ctx.max_uv);
    av1_grain_write_px(uv_data, off, out_px, ctx.is_10);
}

fn av1_grain_apply_uv_block(
    uv_data:   u8[:], y_data: const u8[:], ctx: const Av1GrainCtx&, uv_lut: const i16[:],
    sc_uv:     const u8[:], offs: const Av1GrainBlockOffsets&, ss_x: i32, ss_y: i32,
    x0:        i32, y0: i32, mult: i32, luma_mult: i32, uv_offset: i32,
    from_luma: bool, has_top: bool, has_lft: bool,
) {
    let shx = ss_x as! u32;
    let shy = ss_y as! u32;
    let x0_64:  i64 = x0;
    let y0_64:  i64 = y0;
    let bw_sub: i64 = AV1_GRAIN_BLOCK_SIZE >> shx;
    let bh_sub: i64 = AV1_GRAIN_BLOCK_SIZE >> shy;
    let bw = av1_imin64(bw_sub, ctx.cw - x0_64) as! i32;
    let bh = av1_imin64(bh_sub, ctx.ch - y0_64) as! i32;
    guard bw > 0 && bh > 0 else { return; }
    let xstart: i32 = if ctx.overlap && has_lft { (2 as i32) >> shx } else { 0 };
    let ystart: i32 = if ctx.overlap && has_top { (2 as i32) >> shy } else { 0 };
    let sh = (ctx.bd - 8) as! u32;
    let eff_mult:      i32 = mult - 128;
    let eff_luma_mult: i32 = luma_mult - 128;
    let uv_off_sh:     i32 = (uv_offset - 256) << sh;
    let peak:          i32 = ((1 as i32) << (ctx.bd as! u32)) - 1;
    for y in bh {
        let cy64: i64 = y0 + y;
        let row_off = cy64 * ctx.uv_stride + x0_64 * ctx.pb;
        for x in bw {
            let x64: i64 = x;
            let off = row_off + x64 * ctx.pb;
            av1_grain_apply_uv_px(
                uv_data, y_data, ctx, uv_lut, sc_uv, offs, ss_x, ss_y,
                off, x, y, x0 + x, y0 + y, xstart, ystart, eff_mult, eff_luma_mult, uv_off_sh, peak, from_luma,
            );
        }
    }
}

fn av1_grain_validate(frame: const VideoFrame&, mono: bool, ss_x: i32, ss_y: i32) -> VideoError, bool {
    if !is_valid(frame) { return VideoError.InvalidDimensions, false; }
    if ss_x < 0 || ss_x > 1 || ss_y < 0 || ss_y > 1 { return VideoError.UnsupportedFormat, false; }
    if mono || is_gray_format(frame.format) { return VideoError.Ok, false; }
    let sx64: i64 = ss_x;
    let sy64: i64 = ss_y;
    let exp_cw = (frame.width + sx64) >> (ss_x as! u32);
    let exp_ch = (frame.height + sy64) >> (ss_y as! u32);
    if frame.chroma_width != exp_cw || frame.chroma_height != exp_ch {
        return VideoError.UnsupportedFormat, false;
    }
    return VideoError.Ok, true;
}

fn av1_grain_make_ctx(grain: const Av1FilmGrainParams&, frame: const VideoFrame&) -> Av1GrainCtx {
    let is_10 = is_10bit_format(frame.format);
    let bd: i32 = if is_10 { 10 } else { 8 };
    let sh = (bd - 8) as! u32;
    let g_ctr:    i32 = (128 as i32) << sh;
    let peak:     i32 = ((1 as i32) << (bd as! u32)) - 1;
    let zero32:   i32 = 0;
    let min_v:    i32 = 16;
    let max_y_v:  i32 = 235;
    let max_uv_v: i32 = 240;
    let restr = grain.clip_to_restricted_range;
    return Av1GrainCtx {
        w:           frame.width, h: frame.height, cw: frame.chroma_width, ch: frame.chroma_height,
        y_stride:    frame.y_stride, uv_stride: frame.uv_stride, bd: bd, is_10: is_10,
        pb:          if is_10 { 2 } else { 1 }, g_min: -g_ctr, g_max: g_ctr - 1,
        min_px:      if restr { min_v << sh } else { zero32 },
        max_y:       if restr { max_y_v << sh } else { peak },
        max_uv:      if restr { max_uv_v << sh } else { peak },
        grain_scale: grain.grain_scaling_minus_8 + 8, overlap: grain.overlap_flag,
    };
}

fn av1_grain_prepare_uv(
    grain: const Av1FilmGrainParams&, bd: i32, uv: i32, ss_x: i32, ss_y: i32,
    y_buf: const i16[:], uv_buf: i16[:], sc_uv: u8[:],
) {
    if grain.chroma_scaling_from_luma {
        av1_grain_init_scaling(grain.point_y_val[..], grain.point_y_scale[..], grain.num_y_points, bd, sc_uv);
    } else if uv == 0 {
        av1_grain_init_scaling(grain.point_cb_val[..], grain.point_cb_scale[..], grain.num_cb_points, bd, sc_uv);
    } else {
        av1_grain_init_scaling(grain.point_cr_val[..], grain.point_cr_scale[..], grain.num_cr_points, bd, sc_uv);
    }
    av1_grain_generate_uv(grain, bd, uv, ss_x, ss_y, y_buf, uv_buf);
}

fn av1_grain_apply_block_col(
    grain:   const Av1FilmGrainParams&, frame: VideoFrame&, ctx: const Av1GrainCtx&,
    ss_x:    i32, ss_y: i32, do_y: bool, do_cb: bool, do_cr: bool,
    y_grain: const i16[:], u_grain: const i16[:], v_grain: const i16[:],
    sc_y:    const u8[:], sc_cb: const u8[:], sc_cr: const u8[:],
    offs:    const Av1GrainBlockOffsets&, bx: i32, y0: i32, cy0: i32,
    bw_uv:   i32, has_top: bool, has_lft: bool,
) {
    if do_cb {
        av1_grain_apply_uv_block(
            frame.u_data[..], frame.y_data[..], ctx, u_grain, sc_cb, offs, ss_x, ss_y,
            bx * bw_uv, cy0, grain.cb_mult, grain.cb_luma_mult, grain.cb_offset,
            grain.chroma_scaling_from_luma, has_top, has_lft,
        );
    }
    if do_cr {
        av1_grain_apply_uv_block(
            frame.v_data[..], frame.y_data[..], ctx, v_grain, sc_cr, offs, ss_x, ss_y,
            bx * bw_uv, cy0, grain.cr_mult, grain.cr_luma_mult, grain.cr_offset,
            grain.chroma_scaling_from_luma, has_top, has_lft,
        );
    }
    if do_y {
        av1_grain_apply_y_block(frame.y_data[..], ctx, y_grain, sc_y, offs, bx * AV1_GRAIN_BLOCK_SIZE, y0, has_top, has_lft);
    }
}

fn av1_grain_apply_blocks(
    grain:   const Av1FilmGrainParams&, frame: VideoFrame&, ctx: const Av1GrainCtx&,
    ss_x:    i32, ss_y: i32, do_y: bool, do_cb: bool, do_cr: bool,
    y_grain: const i16[:], u_grain: const i16[:], v_grain: const i16[:],
    sc_y:    const u8[:], sc_cb: const u8[:], sc_cr: const u8[:],
) {
    let nbx = ((ctx.w + 31) >> 5) as! i32;
    let nby = ((ctx.h + 31) >> 5) as! i32;
    let bw_uv: i32 = AV1_GRAIN_BLOCK_SIZE >> (ss_x as! u32);
    let bh_uv: i32 = AV1_GRAIN_BLOCK_SIZE >> (ss_y as! u32);
    for by in nby {
        var seed0 = av1_grain_row_seed(grain.grain_seed, by);
        var seed1: u16 = if ctx.overlap && by > 0 { av1_grain_row_seed(grain.grain_seed, by - 1) } else { 0 };
        var offs = Av1GrainBlockOffsets {};
        let has_top = by > 0;
        let y0 = by * AV1_GRAIN_BLOCK_SIZE;
        let cy0 = by * bh_uv;
        for bx in nbx {
            let has_lft = bx > 0;
            av1_grain_step_offsets(offs, seed0, seed1, ctx.overlap, has_top, has_lft);
            av1_grain_apply_block_col(
                grain, frame, ctx, ss_x, ss_y, do_y, do_cb, do_cr,
                y_grain, u_grain, v_grain, sc_y, sc_cb, sc_cr,
                offs, bx, y0, cy0, bw_uv, has_top, has_lft,
            );
        }
    }
}

// Applies AV1 Section 7.18 film grain synthesis in place to an 8-bit or 10-bit frame.
fn av1_apply_film_grain(grain: const Av1FilmGrainParams&, frame: VideoFrame&, mono: bool, ss_x: i32, ss_y: i32) -> VideoError {
    if !grain.apply_grain { return VideoError.Ok; }
    let err, do_uv = av1_grain_validate(frame, mono, ss_x, ss_y);
    if !ok(err) { return err; }
    let do_y = grain.num_y_points > 0;
    let do_cb = do_uv && (grain.chroma_scaling_from_luma || grain.num_cb_points > 0);
    let do_cr = do_uv && (grain.chroma_scaling_from_luma || grain.num_cr_points > 0);
    if !do_y && !do_cb && !do_cr { return VideoError.Ok; }
    let ctx = av1_grain_make_ctx(grain, frame);
    var sc_y:    u8[1024]  = [0; 1024];
    var sc_cb:   u8[1024]  = [0; 1024];
    var sc_cr:   u8[1024]  = [0; 1024];
    var y_grain: i16[5986] = [0; 5986];
    var u_grain: i16[5986] = [0; 5986];
    var v_grain: i16[5986] = [0; 5986];
    if do_y {
        av1_grain_init_scaling(grain.point_y_val[..], grain.point_y_scale[..], grain.num_y_points, ctx.bd, sc_y[..]);
        av1_grain_generate_y(grain, ctx.bd, y_grain[..]);
    }
    if do_cb { av1_grain_prepare_uv(grain, ctx.bd, 0, ss_x, ss_y, y_grain[..], u_grain[..], sc_cb[..]); }
    if do_cr { av1_grain_prepare_uv(grain, ctx.bd, 1, ss_x, ss_y, y_grain[..], v_grain[..], sc_cr[..]); }
    av1_grain_apply_blocks(
        grain, frame, ctx, ss_x, ss_y, do_y, do_cb, do_cr,
        y_grain[..], u_grain[..], v_grain[..], sc_y[..], sc_cb[..], sc_cr[..],
    );
    return VideoError.Ok;
}
