// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// VP9 probability tables, differential sub-exp updates, and frame-end adaptation.
namespace kometa_video;

const VP9_COEF_COUNT_SAT:       i32 = 24;
const VP9_COEF_MAX_UPDATE_KEY:  i32 = 112;
const VP9_COEF_MAX_UPDATE_AKEY: i32 = 128;
const VP9_COEF_MAX_UPDATE:      i32 = 112;
const VP9_MODE_MV_COUNT_SAT:    i32 = 20;

const VP9_INV_MAP_TABLE: u8[255] = [
    7, 20, 33, 46, 59, 72, 85, 98, 111, 124, 137, 150, 163, 176, 189, 202,
    215, 228, 241, 254, 1, 2, 3, 4, 5, 6, 8, 9, 10, 11, 12, 13,
    14, 15, 16, 17, 18, 19, 21, 22, 23, 24, 25, 26, 27, 28, 29, 30,
    31, 32, 34, 35, 36, 37, 38, 39, 40, 41, 42, 43, 44, 45, 47, 48,
    49, 50, 51, 52, 53, 54, 55, 56, 57, 58, 60, 61, 62, 63, 64, 65,
    66, 67, 68, 69, 70, 71, 73, 74, 75, 76, 77, 78, 79, 80, 81, 82,
    83, 84, 86, 87, 88, 89, 90, 91, 92, 93, 94, 95, 96, 97, 99, 100,
    101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 112, 113, 114, 115, 116, 117,
    118, 119, 120, 121, 122, 123, 125, 126, 127, 128, 129, 130, 131, 132, 133, 134,
    135, 136, 138, 139, 140, 141, 142, 143, 144, 145, 146, 147, 148, 149, 151, 152,
    153, 154, 155, 156, 157, 158, 159, 160, 161, 162, 164, 165, 166, 167, 168, 169,
    170, 171, 172, 173, 174, 175, 177, 178, 179, 180, 181, 182, 183, 184, 185, 186,
    187, 188, 190, 191, 192, 193, 194, 195, 196, 197, 198, 199, 200, 201, 203, 204,
    205, 206, 207, 208, 209, 210, 211, 212, 213, 214, 216, 217, 218, 219, 220, 221,
    222, 223, 224, 225, 226, 227, 229, 230, 231, 232, 233, 234, 235, 236, 237, 238,
    239, 240, 242, 243, 244, 245, 246, 247, 248, 249, 250, 251, 252, 253, 253,
];

const VP9_COUNT_TO_UPDATE_FACTOR: i32[21] = [
    0, 6, 12, 19, 25, 32, 38, 44, 51, 57, 64, 70, 76, 83, 89, 96, 102, 108, 115, 121, 128,
];

struct Vp9NmvCompProb {
    sign:      u8     = 128,
    classes:   u8[10] = [0; 10],
    class0:    u8     = 216,
    bits:      u8[10] = [0; 10],
    class0_fp: u8[6]  = [0; 6],
    fp:        u8[3]  = [0; 3],
    class0_hp: u8     = 160,
    hp:        u8     = 128,
}

struct Vp9NmvProb {
    joints: u8[3]             = [32, 64, 96],
    comps:  Vp9NmvCompProb[2] = [Vp9NmvCompProb { .. }, Vp9NmvCompProb { .. }],
}

struct Vp9FrameContext {
    initialized:            bool       = false,
    y_mode_prob:            u8[36]     = [0; 36],
    uv_mode_prob:           u8[90]     = [0; 90],
    partition_prob:         u8[48]     = [0; 48],
    coef_probs:             u8[1728]   = [0; 1728],
    switchable_interp_prob: u8[8]      = [0; 8],
    inter_mode_probs:       u8[21]     = [0; 21],
    intra_inter_prob:       u8[4]      = [0; 4],
    comp_inter_prob:        u8[5]      = [0; 5],
    single_ref_prob:        u8[10]     = [0; 10],
    comp_ref_prob:          u8[5]      = [0; 5],
    tx_p8x8:                u8[2]      = [0; 2],
    tx_p16x16:              u8[4]      = [0; 4],
    tx_p32x32:              u8[6]      = [0; 6],
    skip_probs:             u8[3]      = [0; 3],
    nmvc:                   Vp9NmvProb = Vp9NmvProb { .. },
}

struct Vp9FrameCounts {
    intra_inter:       i32[8]    = [0; 8],
    comp_inter:        i32[10]   = [0; 10],
    comp_ref:          i32[10]   = [0; 10],
    single_ref:        i32[20]   = [0; 20],
    inter_mode:        i32[28]   = [0; 28],
    y_mode:            i32[40]   = [0; 40],
    uv_mode:           i32[100]  = [0; 100],
    partition:         i32[64]   = [0; 64],
    switchable_interp: i32[12]   = [0; 12],
    tx_p8x8:           i32[4]    = [0; 4],
    tx_p16x16:         i32[6]    = [0; 6],
    tx_p32x32:         i32[8]    = [0; 8],
    skip:              i32[6]    = [0; 6],
    coef:              i32[2304] = [0; 2304],
    eob_branch:        i32[576]  = [0; 576],
    mv_joints:         i32[4]    = [0; 4],
    mv_sign:           i32[4]    = [0; 4],
    mv_classes:        i32[22]   = [0; 22],
    mv_class0:         i32[4]    = [0; 4],
    mv_bits:           i32[40]   = [0; 40],
    mv_class0_fp:      i32[16]   = [0; 16],
    mv_fp:             i32[8]    = [0; 8],
    mv_class0_hp:      i32[4]    = [0; 4],
    mv_hp:             i32[4]    = [0; 4],
}

// Initializes VP9 boolean reader `d` on `src` and checks the mandatory leading 0 marker bit.
fn vp9_bool_init(d: Vp8BoolDecoder&, src: const u8[:]) -> bool {
    if !d.init(src) { return false; }
    return d.read_bit(src) == 0;
}

fn vp9_inv_recenter_nonneg(v: i32, m: i32) -> i32 {
    if v > 2 * m { return v; }
    return if (v & 1) != 0 { m - ((v + 1) >> 1) } else { m + (v >> 1) };
}

fn vp9_inv_remap_prob(v: i32, m_u8: u8) -> u8 {
    guard v >= 0 && v < 255 else { return m_u8; }
    let mv: i32 = VP9_INV_MAP_TABLE[v];
    let m:  i32 = m_u8;
    let m1 = m - 1;
    let out = if (m1 << 1) <= 255 {
        1 + vp9_inv_recenter_nonneg(mv, m1)
    } else {
        255 - vp9_inv_recenter_nonneg(mv, 255 - 1 - m1)
    };
    if out < 1 { return 1; }
    if out > 255 { return 255; }
    return out as! u8;
}

fn vp9_decode_term_subexp(d: Vp8BoolDecoder&, src: const u8[:]) -> i32 {
    if d.read_bit(src) == 0 { return d.read_lit(src, 4) as! i32; }
    if d.read_bit(src) == 0 { return (d.read_lit(src, 4) as! i32) + 16; }
    if d.read_bit(src) == 0 { return (d.read_lit(src, 5) as! i32) + 32; }
    let m: i32 = 65;
    let v = d.read_lit(src, 7) as! i32;
    let u = if v < m { v } else { (v << 1) - m + d.read_bit(src) };
    return u + 64;
}

fn vp9_diff_update_prob(d: Vp8BoolDecoder&, src: const u8[:], prob: u8) -> u8 {
    if d.read_bool(src, VP9_DIFF_UPDATE_PROB) != 0 {
        return vp9_inv_remap_prob(vp9_decode_term_subexp(d, src), prob);
    }
    return prob;
}

// Expands 3 unconstrained coefficient probabilities `[0..3)` into the 11-node token tree.
fn vp9_model_to_full_probs(model: const u8[:], model_off: i64, full: u8[:]) {
    guard model_off >= 0 && model_off + 3 <= model.len && full.len >= 11 else { return; }
    full[0] = model[model_off];
    full[1] = model[model_off + 1];
    full[2] = model[model_off + 2];
    let p_idx: i64 = model[model_off + 2];
    let po:    i64 = if p_idx > 0 { (p_idx - 1) * 8 } else { 0 };
    guard po >= 0 && po + 8 <= VP9_PARETO8_FULL.len else { return; }
    for k in 8 { full[3 + k] = VP9_PARETO8_FULL[po + k]; }
}

checkfree inline fn vp9_coef_prob_off(tx: i64, pl: i64, rf: i64, band: i64, ctx: i64) -> i64 {
    return ((((tx * 2 + pl) * 2 + rf) * 6 + band) * 6 + ctx) * 3;
}

checkfree inline fn vp9_eob_count_off(tx: i64, pl: i64, rf: i64, band: i64, ctx: i64) -> i64 {
    return (((tx * 2 + pl) * 2 + rf) * 6 + band) * 6 + ctx;
}

fn vp9_get_prob(num: i32, den: i32) -> u8 {
    guard den > 0 else { return 128; }
    let n64: i64 = num;
    let d64: i64 = den;
    let p:   i32 = ((n64 * 256 + (d64 >> 1)) / d64) as! i32;
    if p < 1 { return 1; }
    if p > 255 { return 255; }
    return p as! u8;
}

fn vp9_weighted_prob(p1: u8, p2: u8, factor: i32) -> u8 {
    let a: i32 = p1;
    let b: i32 = p2;
    let v = (a * (256 - factor) + b * factor + 128) >> 8;
    if v < 1 { return 1; }
    if v > 255 { return 255; }
    return v as! u8;
}

fn vp9_merge_probs(pre_prob: u8, c0: i32, c1: i32, count_sat: i32, max_update_factor: i32) -> u8 {
    let den = c0 + c1;
    let prob = if den == 0 { 128 as! u8 } else { vp9_get_prob(c0, den) };
    let count = if den < count_sat { den } else { count_sat };
    let factor = (max_update_factor * count) / count_sat;
    return vp9_weighted_prob(pre_prob, prob, factor);
}

inline fn vp9_mode_mv_merge_probs(pre_prob: u8, c0: i32, c1: i32) -> u8 {
    let den = c0 + c1;
    if den == 0 { return pre_prob; }
    let count: i64 = if den < VP9_MODE_MV_COUNT_SAT { den } else { VP9_MODE_MV_COUNT_SAT };
    guard count >= 0 && count < VP9_COUNT_TO_UPDATE_FACTOR.len else { return pre_prob; }
    let factor: i32 = VP9_COUNT_TO_UPDATE_FACTOR[count];
    return vp9_weighted_prob(pre_prob, vp9_get_prob(c0, den), factor);
}

inline fn vp9_tree_branch_cnt(counts: const i32[:], cnt_off: i64, sums: const i32[:], v: i32) -> i32 {
    if v > 0 { return sums[(v >> 1) & 15]; }
    let idx: i64 = cnt_off + (-v);
    return if idx >= 0 && idx < counts.len { counts[idx] } else { 0 };
}

inline fn vp9_tree_merge_probs(
    tree:    const i8[:],
    pre:     const u8[:],
    pre_off: i64,
    counts:  const i32[:],
    cnt_off: i64,
    out:     u8[:],
    out_off: i64,
) {
    let nodes = tree.len / 2;
    guard nodes >= 0 && nodes <= 16 else { return; }
    guard pre_off >= 0 && pre_off + nodes <= pre.len && out_off >= 0 && out_off + nodes <= out.len else { return; }
    var sums: i32[16] = [0; 16];
    for step in nodes {
        let idx = nodes - 1 - step;
        let lc = vp9_tree_branch_cnt(counts, cnt_off, sums[..], tree[idx * 2]);
        let rc = vp9_tree_branch_cnt(counts, cnt_off, sums[..], tree[idx * 2 + 1]);
        out[out_off + idx] = vp9_mode_mv_merge_probs(pre[pre_off + idx], lc, rc);
        sums[idx] = lc + rc;
    }
}

fn vp9_init_default_mv_probs(nmvc: Vp9NmvProb&) {
    for i in 3 { nmvc.joints[i] = VP9_DEF_MV_JOINTS[i]; }
    for c in 2 {
        nmvc.comps[c].sign = VP9_DEF_MV_SIGN[c];
        nmvc.comps[c].class0 = VP9_DEF_MV_CLASS0[c];
        nmvc.comps[c].class0_hp = VP9_DEF_MV_CLASS0_HP[c];
        nmvc.comps[c].hp = VP9_DEF_MV_HP[c];
        for i in 10 {
            nmvc.comps[c].classes[i] = VP9_DEF_MV_CLASSES[c * 10 + i];
            nmvc.comps[c].bits[i] = VP9_DEF_MV_BITS[c * 10 + i];
        }
        for i in 6 { nmvc.comps[c].class0_fp[i] = VP9_DEF_MV_CLASS0_FP[c * 6 + i]; }
        for i in 3 { nmvc.comps[c].fp[i] = VP9_DEF_MV_FP[c * 3 + i]; }
    }
}

// Initializes all entropy probabilities to VP9 defaults and marks `fc` initialized.
fn vp9_init_default_frame_context(fc: Vp9FrameContext&) {
    fc.initialized = true;
    for i in 36 { fc.y_mode_prob[i] = VP9_DEF_Y_MODE_PROB[i]; }
    for i in 90 { fc.uv_mode_prob[i] = VP9_DEF_UV_MODE_PROB[i]; }
    for i in 48 { fc.partition_prob[i] = VP9_DEF_PART_PROBS[i]; }
    for i in 1728 { fc.coef_probs[i] = VP9_DEF_COEF_PROBS[i]; }
    for i in 8 { fc.switchable_interp_prob[i] = VP9_DEF_INTERP_PROBS[i]; }
    for i in 21 { fc.inter_mode_probs[i] = VP9_DEF_INTER_MODE_PROBS[i]; }
    for i in 4 { fc.intra_inter_prob[i] = VP9_DEF_INTRA_INTER_PROB[i]; }
    for i in 5 { fc.comp_inter_prob[i] = VP9_DEF_COMP_INTER_PROB[i]; }
    for i in 10 { fc.single_ref_prob[i] = VP9_DEF_SINGLE_REF_PROB[i]; }
    for i in 5 { fc.comp_ref_prob[i] = VP9_DEF_COMP_REF_PROB[i]; }
    fc.tx_p8x8[0] = VP9_DEF_TX_PROBS_FLAT[10];
    fc.tx_p8x8[1] = VP9_DEF_TX_PROBS_FLAT[11];
    for i in 4 { fc.tx_p16x16[i] = VP9_DEF_TX_PROBS_FLAT[6 + i]; }
    for i in 6 { fc.tx_p32x32[i] = VP9_DEF_TX_PROBS_FLAT[i]; }
    for i in 3 { fc.skip_probs[i] = VP9_DEF_SKIP_PROBS[i]; }
    vp9_init_default_mv_probs(fc.nmvc);
}

fn vp9_reset_frame_counts(ct: Vp9FrameCounts&) {
    ct = Vp9FrameCounts { .. };
}

fn vp9_adapt_coef_probs_tx(
    fc:            Vp9FrameContext&,
    pre_fc:        const Vp9FrameContext&,
    ct:            const Vp9FrameCounts&,
    tx:            i64,
    count_sat:     i32,
    update_factor: i32,
) {
    for pl in 2 {
        for rf in 2 {
            for band in 6 {
                let nctx: i64 = if band == 0 { 3 } else { 6 };
                for c in nctx {
                    let eob_off = vp9_eob_count_off(tx, pl, rf, band, c);
                    let cnt_off = eob_off * 4;
                    let pr_off = vp9_coef_prob_off(tx, pl, rf, band, c);
                    let n0 = ct.coef[cnt_off];
                    let n1 = ct.coef[cnt_off + 1];
                    let n2 = ct.coef[cnt_off + 2];
                    let neob = ct.coef[cnt_off + 3];
                    let rem_eob = ct.eob_branch[eob_off] - neob;
                    fc.coef_probs[pr_off] = vp9_merge_probs(pre_fc.coef_probs[pr_off], neob, rem_eob, count_sat, update_factor);
                    fc.coef_probs[pr_off + 1] = vp9_merge_probs(pre_fc.coef_probs[pr_off + 1], n0, n1 + n2, count_sat, update_factor);
                    fc.coef_probs[pr_off + 2] = vp9_merge_probs(pre_fc.coef_probs[pr_off + 2], n1, n2, count_sat, update_factor);
                }
            }
        }
    }
}

fn vp9_adapt_coef_probs(
    fc:            Vp9FrameContext&,
    pre_fc:        const Vp9FrameContext&,
    ct:            const Vp9FrameCounts&,
    is_intra_only: bool,
    last_is_key:   bool,
) {
    let uf = if is_intra_only {
        VP9_COEF_MAX_UPDATE_KEY
    } else if last_is_key {
        VP9_COEF_MAX_UPDATE_AKEY
    } else {
        VP9_COEF_MAX_UPDATE
    };
    for tx in 4 {
        vp9_adapt_coef_probs_tx(fc, pre_fc, ct, tx, VP9_COEF_COUNT_SAT, uf);
    }
}

fn vp9_adapt_tx_probs(fc: Vp9FrameContext&, pre_fc: const Vp9FrameContext&, ct: const Vp9FrameCounts&) {
    for i in 2 {
        fc.tx_p8x8[i] = vp9_mode_mv_merge_probs(pre_fc.tx_p8x8[i], ct.tx_p8x8[i * 2], ct.tx_p8x8[i * 2 + 1]);
        let b16 = i * 3;
        fc.tx_p16x16[i * 2] = vp9_mode_mv_merge_probs(pre_fc.tx_p16x16[i * 2], ct.tx_p16x16[b16], ct.tx_p16x16[b16 + 1] + ct.tx_p16x16[b16 + 2]);
        fc.tx_p16x16[i * 2 + 1] = vp9_mode_mv_merge_probs(pre_fc.tx_p16x16[i * 2 + 1], ct.tx_p16x16[b16 + 1], ct.tx_p16x16[b16 + 2]);
        let b32 = i * 4;
        let t32 = ct.tx_p32x32[b32 + 2] + ct.tx_p32x32[b32 + 3];
        fc.tx_p32x32[i * 3] = vp9_mode_mv_merge_probs(pre_fc.tx_p32x32[i * 3], ct.tx_p32x32[b32], ct.tx_p32x32[b32 + 1] + t32);
        fc.tx_p32x32[i * 3 + 1] = vp9_mode_mv_merge_probs(pre_fc.tx_p32x32[i * 3 + 1], ct.tx_p32x32[b32 + 1], t32);
        fc.tx_p32x32[i * 3 + 2] = vp9_mode_mv_merge_probs(pre_fc.tx_p32x32[i * 3 + 2], ct.tx_p32x32[b32 + 2], ct.tx_p32x32[b32 + 3]);
    }
}

fn vp9_adapt_mode_probs(
    fc:            Vp9FrameContext&,
    pre_fc:        const Vp9FrameContext&,
    ct:            const Vp9FrameCounts&,
    interp_filter: i32,
    tx_mode:       i32,
) {
    for i in 4 { fc.intra_inter_prob[i] = vp9_mode_mv_merge_probs(pre_fc.intra_inter_prob[i], ct.intra_inter[i * 2], ct.intra_inter[i * 2 + 1]); }
    for i in 5 {
        fc.comp_inter_prob[i] = vp9_mode_mv_merge_probs(pre_fc.comp_inter_prob[i], ct.comp_inter[i * 2], ct.comp_inter[i * 2 + 1]);
        fc.comp_ref_prob[i] = vp9_mode_mv_merge_probs(pre_fc.comp_ref_prob[i], ct.comp_ref[i * 2], ct.comp_ref[i * 2 + 1]);
        fc.single_ref_prob[i * 2] = vp9_mode_mv_merge_probs(pre_fc.single_ref_prob[i * 2], ct.single_ref[i * 4], ct.single_ref[i * 4 + 1]);
        fc.single_ref_prob[i * 2 + 1] = vp9_mode_mv_merge_probs(pre_fc.single_ref_prob[i * 2 + 1], ct.single_ref[i * 4 + 2], ct.single_ref[i * 4 + 3]);
    }
    for i in 7 { vp9_tree_merge_probs(VP9_INTER_MODE_TREE[..], pre_fc.inter_mode_probs[..], i * 3, ct.inter_mode[..], i * 4, fc.inter_mode_probs[..], i * 3); }
    for i in 4 { vp9_tree_merge_probs(VP9_INTRA_MODE_TREE[..], pre_fc.y_mode_prob[..], i * 9, ct.y_mode[..], i * 10, fc.y_mode_prob[..], i * 9); }
    for i in 10 { vp9_tree_merge_probs(VP9_INTRA_MODE_TREE[..], pre_fc.uv_mode_prob[..], i * 9, ct.uv_mode[..], i * 10, fc.uv_mode_prob[..], i * 9); }
    for i in 16 { vp9_tree_merge_probs(VP9_PARTITION_TREE[..], pre_fc.partition_prob[..], i * 3, ct.partition[..], i * 4, fc.partition_prob[..], i * 3); }
    if interp_filter == VP9_FILTER_SWITCHABLE {
        for i in 4 { vp9_tree_merge_probs(VP9_SWITCHABLE_INTERP_TREE[..], pre_fc.switchable_interp_prob[..], i * 2, ct.switchable_interp[..], i * 3, fc.switchable_interp_prob[..], i * 2); }
    }
    if tx_mode == VP9_TX_MODE_SELECT { vp9_adapt_tx_probs(fc, pre_fc, ct); }
    for i in 3 { fc.skip_probs[i] = vp9_mode_mv_merge_probs(pre_fc.skip_probs[i], ct.skip[i * 2], ct.skip[i * 2 + 1]); }
}

fn vp9_adapt_mv_probs(fc: Vp9FrameContext&, pre_fc: const Vp9FrameContext&, ct: const Vp9FrameCounts&, allow_hp: bool) {
    vp9_tree_merge_probs(VP9_MV_JOINT_TREE[..], pre_fc.nmvc.joints[..], 0, ct.mv_joints[..], 0, fc.nmvc.joints[..], 0);
    for c in 2 {
        fc.nmvc.comps[c].sign = vp9_mode_mv_merge_probs(pre_fc.nmvc.comps[c].sign, ct.mv_sign[c * 2], ct.mv_sign[c * 2 + 1]);
        vp9_tree_merge_probs(VP9_MV_CLASS_TREE[..], pre_fc.nmvc.comps[c].classes[..], 0, ct.mv_classes[..], c * 11, fc.nmvc.comps[c].classes[..], 0);
        var cls0_in:  u8[1] = [pre_fc.nmvc.comps[c].class0];
        var cls0_out: u8[1] = [0];
        vp9_tree_merge_probs(VP9_MV_CLASS0_TREE[..], cls0_in[..], 0, ct.mv_class0[..], c * 2, cls0_out[..], 0);
        fc.nmvc.comps[c].class0 = cls0_out[0];
        for j in 10 {
            let bo = (c * 10 + j) * 2;
            fc.nmvc.comps[c].bits[j] = vp9_mode_mv_merge_probs(pre_fc.nmvc.comps[c].bits[j], ct.mv_bits[bo], ct.mv_bits[bo + 1]);
        }
        for j in 2 {
            vp9_tree_merge_probs(VP9_MV_FP_TREE[..], pre_fc.nmvc.comps[c].class0_fp[..], j * 3, ct.mv_class0_fp[..], (c * 2 + j) * 4, fc.nmvc.comps[c].class0_fp[..], j * 3);
        }
        vp9_tree_merge_probs(VP9_MV_FP_TREE[..], pre_fc.nmvc.comps[c].fp[..], 0, ct.mv_fp[..], c * 4, fc.nmvc.comps[c].fp[..], 0);
        if allow_hp {
            fc.nmvc.comps[c].class0_hp = vp9_mode_mv_merge_probs(pre_fc.nmvc.comps[c].class0_hp, ct.mv_class0_hp[c * 2], ct.mv_class0_hp[c * 2 + 1]);
            fc.nmvc.comps[c].hp = vp9_mode_mv_merge_probs(pre_fc.nmvc.comps[c].hp, ct.mv_hp[c * 2], ct.mv_hp[c * 2 + 1]);
        }
    }
}
