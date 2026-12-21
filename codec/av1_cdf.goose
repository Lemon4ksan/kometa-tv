// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 Q15 CDF context structures, static initialization, and frame-end adaptation.
namespace kometa_video;

struct Av1MvCompCdf {
    classes:   u16[16] = [0; 16],
    sign:      u16[2]  = [0; 2],
    class0:    u16[2]  = [0; 2],
    class0_fp: u16[8]  = [0; 8],
    class0_hp: u16[2]  = [0; 2],
    classN:    u16[20] = [0; 20],
    classN_fp: u16[4]  = [0; 4],
    classN_hp: u16[2]  = [0; 2],
}

struct Av1CdfContext {
    coef_eob_bin_16:      u16[32]         = [0; 32],
    coef_eob_bin_32:      u16[32]         = [0; 32],
    coef_eob_bin_64:      u16[32]         = [0; 32],
    coef_eob_bin_128:     u16[32]         = [0; 32],
    coef_eob_bin_256:     u16[64]         = [0; 64],
    coef_eob_bin_512:     u16[32]         = [0; 32],
    coef_eob_bin_1024:    u16[32]         = [0; 32],
    coef_eob_base_tok:    u16[144]        = [0; 144],
    coef_base_tok_2d:     u64[234]        = [0; 234],
    coef_base_tok_1d:     u64[90]         = [0; 90],
    coef_br_tok:          u64[168]        = [0; 168],
    coef_eob_hi_bit:      u16[162]        = [0; 162],
    coef_skip:            u16[130]        = [0; 130],
    m_uv_mode:            u16[416]        = [0; 416],
    m_partition:          u16[320]        = [0; 320],
    m_cfl_alpha:          u16[96]         = [0; 96],
    m_txtp_inter1:        u16[32]         = [0; 32],
    m_txtp_inter2:        u16[16]         = [0; 16],
    m_txtp_intra1:        u16[208]        = [0; 208],
    m_txtp_intra2:        u16[312]        = [0; 312],
    m_cfl_sign:           u16[8]          = [0; 8],
    m_angle_delta:        u16[64]         = [0; 64],
    m_filter_intra:       u16[8]          = [0; 8],
    m_seg_id:             u16[24]         = [0; 24],
    m_pal_sz:             u16[112]        = [0; 112],
    m_color_map:          u16[560]        = [0; 560],
    m_txsz:               u16[48]         = [0; 48],
    m_delta_q:            u16[4]          = [0; 4],
    m_delta_lf:           u16[20]         = [0; 20],
    m_restore_switchable: u16[4]          = [0; 4],
    m_restore_wiener:     u16[2]          = [0; 2],
    m_restore_sgrproj:    u16[2]          = [0; 2],
    m_txtp_inter3:        u16[8]          = [0; 8],
    m_use_filter_intra:   u16[30]         = [0; 30],
    m_txpart:             u16[42]         = [0; 42],
    m_skip:               u16[6]          = [0; 6],
    m_pal_y:              u16[42]         = [0; 42],
    m_pal_uv:             u16[4]          = [0; 4],
    m_dc_sign:            u16[12]         = [0; 12],
    m_intrabc:            u16[2]          = [0; 2],
    m_y_mode:             u16[64]         = [0; 64],
    m_wedge_idx:          u16[144]        = [0; 144],
    m_comp_inter_mode:    u16[64]         = [0; 64],
    m_filter:             u16[64]         = [0; 64],
    m_interintra_mode:    u16[12]         = [0; 12],
    m_motion_mode:        u16[72]         = [0; 72],
    m_skip_mode:          u16[6]          = [0; 6],
    m_newmv_mode:         u16[12]         = [0; 12],
    m_globalmv_mode:      u16[4]          = [0; 4],
    m_refmv_mode:         u16[12]         = [0; 12],
    m_drl_bit:            u16[6]          = [0; 6],
    m_intra:              u16[8]          = [0; 8],
    m_comp:               u16[10]         = [0; 10],
    m_comp_dir:           u16[10]         = [0; 10],
    m_jnt_comp:           u16[12]         = [0; 12],
    m_mask_comp:          u16[12]         = [0; 12],
    m_wedge_comp:         u16[18]         = [0; 18],
    m_ref:                u16[36]         = [0; 36],
    m_comp_fwd_ref:       u16[18]         = [0; 18],
    m_comp_bwd_ref:       u16[12]         = [0; 12],
    m_comp_uni_ref:       u16[18]         = [0; 18],
    m_seg_pred:           u16[6]          = [0; 6],
    m_interintra:         u16[6]          = [0; 6],
    m_interintra_wedge:   u16[14]         = [0; 14],
    m_obmc:               u16[36]         = [0; 36],
    mv_comp:              Av1MvCompCdf[2] = [Av1MvCompCdf {}, Av1MvCompCdf {}],
    mv_joint:             u16[4]          = [0; 4],
    kfym:                 u16[400]        = [0; 400],
}

fn av1_cdf_copy_u16(dst: u16[:], src: const u16[:], src_off: i64) {
    for i in dst.len { dst[i] = src[src_off + i]; }
}

fn av1_cdf_pack_u64(dst: u64[:], src: const u16[:], src_off: i64) {
    for i in dst.len {
        let b = src_off + i * 4;
        dst[i] = src[b] |
                 ((src[b + 1] as! u64) << 16) |
                 ((src[b + 2] as! u64) << 32) |
                 ((src[b + 3] as! u64) << 48);
    }
}

fn av1_cdf_put_u64(dst: u16[:], pos: i64&, src: const u64[:]) {
    guard pos >= 0 && pos + src.len * 4 <= dst.len else { return; }
    for i in src.len {
        let w = src[i];
        let b = pos + i * 4;
        dst[b] = (w & 0xffff) as! u16;
        dst[b + 1] = ((w >> 16) & 0xffff) as! u16;
        dst[b + 2] = ((w >> 32) & 0xffff) as! u16;
        dst[b + 3] = (w >> 48) as! u16;
    }
    pos += src.len * 4;
}

fn av1_cdf_get_u64(src: const u16[:], pos: i64&, dst: u64[:]) {
    guard pos >= 0 && pos + dst.len * 4 <= src.len else { return; }
    for i in dst.len {
        let b = pos + i * 4;
        dst[i] = src[b] |
                 ((src[b + 1] as! u64) << 16) |
                 ((src[b + 2] as! u64) << 32) |
                 ((src[b + 3] as! u64) << 48);
    }
    pos += dst.len * 4;
}

fn av1_cdf_zero_counts(buf: u16[:], groups: i64, stride: i64, count_idx: i64) {
    for g in groups { buf[g * stride + count_idx] = 0; }
}

fn av1_cdf_init_coef(ctx: Av1CdfContext&, qcat: i64) {
    let c = if qcat < 0 { 0 } else if qcat > 3 { 3 } else { qcat };
    av1_cdf_copy_u16(ctx.coef_eob_bin_16[..], AV1_DEF_COEF_EOB_BIN_16[..], c * 32);
    av1_cdf_copy_u16(ctx.coef_eob_bin_32[..], AV1_DEF_COEF_EOB_BIN_32[..], c * 32);
    av1_cdf_copy_u16(ctx.coef_eob_bin_64[..], AV1_DEF_COEF_EOB_BIN_64[..], c * 32);
    av1_cdf_copy_u16(ctx.coef_eob_bin_128[..], AV1_DEF_COEF_EOB_BIN_128[..], c * 32);
    av1_cdf_copy_u16(ctx.coef_eob_bin_256[..], AV1_DEF_COEF_EOB_BIN_256[..], c * 64);
    av1_cdf_copy_u16(ctx.coef_eob_bin_512[..], AV1_DEF_COEF_EOB_BIN_512[..], c * 32);
    av1_cdf_copy_u16(ctx.coef_eob_bin_1024[..], AV1_DEF_COEF_EOB_BIN_1024[..], c * 32);
    av1_cdf_copy_u16(ctx.coef_eob_base_tok[..], AV1_DEF_COEF_EOB_BASE_TOK[..], c * 144);
    av1_cdf_pack_u64(ctx.coef_base_tok_2d[..], AV1_DEF_COEF_BASE_TOK_2D[..], c * 936);
    av1_cdf_pack_u64(ctx.coef_base_tok_1d[..], AV1_DEF_COEF_BASE_TOK_1D[..], c * 360);
    av1_cdf_pack_u64(ctx.coef_br_tok[..], AV1_DEF_COEF_BR_TOK[..], c * 672);
    av1_cdf_copy_u16(ctx.coef_eob_hi_bit[..], AV1_DEF_COEF_EOB_HI_BIT[..], c * 162);
    av1_cdf_copy_u16(ctx.coef_skip[..], AV1_DEF_COEF_SKIP[..], c * 130);
}

fn av1_cdf_init_modes_and_mv(ctx: Av1CdfContext&) {
    av1_cdf_copy_u16(ctx.m_uv_mode[..], AV1_DEF_M_UV_MODE[..], 0);
    av1_cdf_copy_u16(ctx.m_partition[..], AV1_DEF_M_PARTITION[..], 0);
    av1_cdf_copy_u16(ctx.m_cfl_alpha[..], AV1_DEF_M_CFL_ALPHA[..], 0);
    av1_cdf_copy_u16(ctx.m_txtp_inter1[..], AV1_DEF_M_TXTP_INTER1[..], 0);
    av1_cdf_copy_u16(ctx.m_txtp_inter2[..], AV1_DEF_M_TXTP_INTER2[..], 0);
    av1_cdf_copy_u16(ctx.m_txtp_intra1[..], AV1_DEF_M_TXTP_INTRA1[..], 0);
    av1_cdf_copy_u16(ctx.m_txtp_intra2[..], AV1_DEF_M_TXTP_INTRA2[..], 0);
    av1_cdf_copy_u16(ctx.m_cfl_sign[..], AV1_DEF_M_CFL_SIGN[..], 0);
    av1_cdf_copy_u16(ctx.m_angle_delta[..], AV1_DEF_M_ANGLE_DELTA[..], 0);
    av1_cdf_copy_u16(ctx.m_filter_intra[..], AV1_DEF_M_FILTER_INTRA[..], 0);
    av1_cdf_copy_u16(ctx.m_seg_id[..], AV1_DEF_M_SEG_ID[..], 0);
    av1_cdf_copy_u16(ctx.m_pal_sz[..], AV1_DEF_M_PAL_SZ[..], 0);
    av1_cdf_copy_u16(ctx.m_color_map[..], AV1_DEF_M_COLOR_MAP[..], 0);
    av1_cdf_copy_u16(ctx.m_txsz[..], AV1_DEF_M_TXSZ[..], 0);
    av1_cdf_copy_u16(ctx.m_delta_q[..], AV1_DEF_M_DELTA_Q[..], 0);
    av1_cdf_copy_u16(ctx.m_delta_lf[..], AV1_DEF_M_DELTA_LF[..], 0);
    av1_cdf_copy_u16(ctx.m_restore_switchable[..], AV1_DEF_M_RESTORE_SWITCHABLE[..], 0);
    av1_cdf_copy_u16(ctx.m_restore_wiener[..], AV1_DEF_M_RESTORE_WIENER[..], 0);
    av1_cdf_copy_u16(ctx.m_restore_sgrproj[..], AV1_DEF_M_RESTORE_SGRPROJ[..], 0);
    av1_cdf_copy_u16(ctx.m_txtp_inter3[..], AV1_DEF_M_TXTP_INTER3[..], 0);
    av1_cdf_copy_u16(ctx.m_use_filter_intra[..], AV1_DEF_M_USE_FILTER_INTRA[..], 0);
    av1_cdf_copy_u16(ctx.m_txpart[..], AV1_DEF_M_TXPART[..], 0);
    av1_cdf_copy_u16(ctx.m_skip[..], AV1_DEF_M_SKIP[..], 0);
    av1_cdf_copy_u16(ctx.m_pal_y[..], AV1_DEF_M_PAL_Y[..], 0);
    av1_cdf_copy_u16(ctx.m_pal_uv[..], AV1_DEF_M_PAL_UV[..], 0);
    av1_cdf_copy_u16(ctx.m_dc_sign[..], AV1_DEF_M_DC_SIGN[..], 0);
    av1_cdf_copy_u16(ctx.m_intrabc[..], AV1_DEF_M_INTRABC[..], 0);
    av1_cdf_copy_u16(ctx.m_y_mode[..], AV1_DEF_M_Y_MODE[..], 0);
    av1_cdf_copy_u16(ctx.m_wedge_idx[..], AV1_DEF_M_WEDGE_IDX[..], 0);
    av1_cdf_copy_u16(ctx.m_comp_inter_mode[..], AV1_DEF_M_COMP_INTER_MODE[..], 0);
    av1_cdf_copy_u16(ctx.m_filter[..], AV1_DEF_M_FILTER[..], 0);
    av1_cdf_copy_u16(ctx.m_interintra_mode[..], AV1_DEF_M_INTERINTRA_MODE[..], 0);
    av1_cdf_copy_u16(ctx.m_motion_mode[..], AV1_DEF_M_MOTION_MODE[..], 0);
    av1_cdf_copy_u16(ctx.m_skip_mode[..], AV1_DEF_M_SKIP_MODE[..], 0);
    av1_cdf_copy_u16(ctx.m_newmv_mode[..], AV1_DEF_M_NEWMV_MODE[..], 0);
    av1_cdf_copy_u16(ctx.m_globalmv_mode[..], AV1_DEF_M_GLOBALMV_MODE[..], 0);
    av1_cdf_copy_u16(ctx.m_refmv_mode[..], AV1_DEF_M_REFMV_MODE[..], 0);
    av1_cdf_copy_u16(ctx.m_drl_bit[..], AV1_DEF_M_DRL_BIT[..], 0);
    av1_cdf_copy_u16(ctx.m_intra[..], AV1_DEF_M_INTRA[..], 0);
    av1_cdf_copy_u16(ctx.m_comp[..], AV1_DEF_M_COMP[..], 0);
    av1_cdf_copy_u16(ctx.m_comp_dir[..], AV1_DEF_M_COMP_DIR[..], 0);
    av1_cdf_copy_u16(ctx.m_jnt_comp[..], AV1_DEF_M_JNT_COMP[..], 0);
    av1_cdf_copy_u16(ctx.m_mask_comp[..], AV1_DEF_M_MASK_COMP[..], 0);
    av1_cdf_copy_u16(ctx.m_wedge_comp[..], AV1_DEF_M_WEDGE_COMP[..], 0);
    av1_cdf_copy_u16(ctx.m_ref[..], AV1_DEF_M_REF[..], 0);
    av1_cdf_copy_u16(ctx.m_comp_fwd_ref[..], AV1_DEF_M_COMP_FWD_REF[..], 0);
    av1_cdf_copy_u16(ctx.m_comp_bwd_ref[..], AV1_DEF_M_COMP_BWD_REF[..], 0);
    av1_cdf_copy_u16(ctx.m_comp_uni_ref[..], AV1_DEF_M_COMP_UNI_REF[..], 0);
    av1_cdf_copy_u16(ctx.m_seg_pred[..], AV1_DEF_M_SEG_PRED[..], 0);
    av1_cdf_copy_u16(ctx.m_interintra[..], AV1_DEF_M_INTERINTRA[..], 0);
    av1_cdf_copy_u16(ctx.m_interintra_wedge[..], AV1_DEF_M_INTERINTRA_WEDGE[..], 0);
    av1_cdf_copy_u16(ctx.m_obmc[..], AV1_DEF_M_OBMC[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[0].classes[..], AV1_DEF_MV_CLASSES[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[0].sign[..], AV1_DEF_MV_SIGN[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[0].class0[..], AV1_DEF_MV_CLASS0[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[0].class0_fp[..], AV1_DEF_MV_CLASS0_FP[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[0].class0_hp[..], AV1_DEF_MV_CLASS0_HP[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[0].classN[..], AV1_DEF_MV_CLASSN[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[0].classN_fp[..], AV1_DEF_MV_CLASSN_FP[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[0].classN_hp[..], AV1_DEF_MV_CLASSN_HP[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[1].classes[..], AV1_DEF_MV_CLASSES[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[1].sign[..], AV1_DEF_MV_SIGN[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[1].class0[..], AV1_DEF_MV_CLASS0[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[1].class0_fp[..], AV1_DEF_MV_CLASS0_FP[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[1].class0_hp[..], AV1_DEF_MV_CLASS0_HP[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[1].classN[..], AV1_DEF_MV_CLASSN[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[1].classN_fp[..], AV1_DEF_MV_CLASSN_FP[..], 0);
    av1_cdf_copy_u16(ctx.mv_comp[1].classN_hp[..], AV1_DEF_MV_CLASSN_HP[..], 0);
    av1_cdf_copy_u16(ctx.mv_joint[..], AV1_DEF_MV_JOINT[..], 0);
    av1_cdf_copy_u16(ctx.kfym[..], AV1_DEF_KFYM[..], 0);
}

fn av1_cdf_init_static(ctx: Av1CdfContext&, qidx: i32) {
    let qcat: i64 = (if qidx > 20 { 1 } else { 0 }) + (if qidx > 60 { 1 } else { 0 }) + (if qidx > 120 { 1 } else { 0 });
    av1_cdf_init_coef(ctx, qcat);
    av1_cdf_init_modes_and_mv(ctx);
}

fn av1_cdf_clear_coef_counts(dst: Av1CdfContext&) {
    av1_cdf_zero_counts(dst.coef_eob_bin_16[..], 4, 8, 4);
    av1_cdf_zero_counts(dst.coef_eob_bin_32[..], 4, 8, 5);
    av1_cdf_zero_counts(dst.coef_eob_bin_64[..], 4, 8, 6);
    av1_cdf_zero_counts(dst.coef_eob_bin_128[..], 4, 8, 7);
    av1_cdf_zero_counts(dst.coef_eob_bin_256[..], 4, 16, 8);
    av1_cdf_zero_counts(dst.coef_eob_bin_512[..], 2, 16, 9);
    av1_cdf_zero_counts(dst.coef_eob_bin_1024[..], 2, 16, 10);
    av1_cdf_zero_counts(dst.coef_eob_base_tok[..], 36, 4, 2);
    for g in 234 { dst.coef_base_tok_2d[g] &= 0x0000ffffffffffff; }
    for g in 90 { dst.coef_base_tok_1d[g] &= 0x0000ffffffffffff; }
    for g in 168 { dst.coef_br_tok[g] &= 0x0000ffffffffffff; }
    av1_cdf_zero_counts(dst.coef_eob_hi_bit[..], 9 * 9, 2, 1);
    av1_cdf_zero_counts(dst.coef_skip[..], 5 * 13, 2, 1);
}

fn av1_cdf_clear_intra_mode_counts(dst: Av1CdfContext&) {
    for k in 2 { for m in 13 { dst.m_uv_mode[((k * 13 + m) * 16) + 13 - (1 - k)] = 0; } }
    av1_cdf_zero_counts(dst.m_partition[0..64], 4, 16, 7);
    for bl in 1..4 { av1_cdf_zero_counts(dst.m_partition[bl * 64..(bl + 1) * 64], 4, 16, 9); }
    av1_cdf_zero_counts(dst.m_partition[256..320], 4, 16, 3);
    av1_cdf_zero_counts(dst.m_cfl_alpha[..], 6, 16, 15);
    av1_cdf_zero_counts(dst.m_txtp_inter1[..], 2, 16, 15);
    dst.m_txtp_inter2[11] = 0;
    av1_cdf_zero_counts(dst.m_txtp_intra1[..], 2 * 13, 8, 6);
    av1_cdf_zero_counts(dst.m_txtp_intra2[..], 3 * 13, 8, 4);
    dst.m_cfl_sign[7] = 0;
    av1_cdf_zero_counts(dst.m_angle_delta[..], 8, 8, 6);
    dst.m_filter_intra[4] = 0;
    av1_cdf_zero_counts(dst.m_seg_id[..], 3, 8, 7);
    av1_cdf_zero_counts(dst.m_pal_sz[..], 2 * 7, 8, 6);
    for p in 2 { for b in 7 { for k in 5 { dst.m_color_map[((p * 7 + b) * 5 + k) * 8 + b + 1] = 0; } } }
    for t in 4 { let c_idx = if t + 1 < 2 { t + 1 } else { 2 }; av1_cdf_zero_counts(dst.m_txsz[t * 12..(t + 1) * 12], 3, 4, c_idx); }
    dst.m_delta_q[3] = 0;
    av1_cdf_zero_counts(dst.m_delta_lf[..], 5, 4, 3);
    dst.m_restore_switchable[2] = 0;
    dst.m_restore_wiener[1] = 0;
    dst.m_restore_sgrproj[1] = 0;
    av1_cdf_zero_counts(dst.m_txtp_inter3[..], 4, 2, 1);
    av1_cdf_zero_counts(dst.m_use_filter_intra[..], 15, 2, 1);
    av1_cdf_zero_counts(dst.m_txpart[..], 7 * 3, 2, 1);
    av1_cdf_zero_counts(dst.m_skip[..], 3, 2, 1);
    av1_cdf_zero_counts(dst.m_pal_y[..], 7 * 3, 2, 1);
    av1_cdf_zero_counts(dst.m_pal_uv[..], 2, 2, 1);
    av1_cdf_zero_counts(dst.m_dc_sign[..], 2 * 3, 2, 1);
}

fn av1_cdf_clear_inter_counts(dst: Av1CdfContext&) {
    av1_cdf_zero_counts(dst.m_y_mode[..], 4, 16, 12);
    av1_cdf_zero_counts(dst.m_wedge_idx[..], 9, 16, 15);
    av1_cdf_zero_counts(dst.m_comp_inter_mode[..], 8, 8, 7);
    av1_cdf_zero_counts(dst.m_filter[..], 2 * 8, 4, 2);
    av1_cdf_zero_counts(dst.m_interintra_mode[..], 3, 4, 3);
    av1_cdf_zero_counts(dst.m_motion_mode[..], 18, 4, 2);
    av1_cdf_zero_counts(dst.m_skip_mode[..], 3, 2, 1);
    av1_cdf_zero_counts(dst.m_newmv_mode[..], 6, 2, 1);
    av1_cdf_zero_counts(dst.m_globalmv_mode[..], 2, 2, 1);
    av1_cdf_zero_counts(dst.m_refmv_mode[..], 6, 2, 1);
    av1_cdf_zero_counts(dst.m_drl_bit[..], 3, 2, 1);
    av1_cdf_zero_counts(dst.m_intra[..], 4, 2, 1);
    av1_cdf_zero_counts(dst.m_comp[..], 5, 2, 1);
    av1_cdf_zero_counts(dst.m_comp_dir[..], 5, 2, 1);
    av1_cdf_zero_counts(dst.m_jnt_comp[..], 6, 2, 1);
    av1_cdf_zero_counts(dst.m_mask_comp[..], 6, 2, 1);
    av1_cdf_zero_counts(dst.m_wedge_comp[..], 9, 2, 1);
    av1_cdf_zero_counts(dst.m_ref[..], 6 * 3, 2, 1);
    av1_cdf_zero_counts(dst.m_comp_fwd_ref[..], 3 * 3, 2, 1);
    av1_cdf_zero_counts(dst.m_comp_bwd_ref[..], 2 * 3, 2, 1);
    av1_cdf_zero_counts(dst.m_comp_uni_ref[..], 3 * 3, 2, 1);
    av1_cdf_zero_counts(dst.m_seg_pred[..], 3, 2, 1);
    av1_cdf_zero_counts(dst.m_interintra[..], 3, 2, 1);
    av1_cdf_zero_counts(dst.m_interintra_wedge[..], 7, 2, 1);
    av1_cdf_zero_counts(dst.m_obmc[..], 18, 2, 1);
    for k in 2 {
        dst.mv_comp[k].classes[10] = 0;
        dst.mv_comp[k].sign[1] = 0;
        dst.mv_comp[k].class0[1] = 0;
        av1_cdf_zero_counts(dst.mv_comp[k].class0_fp[..], 2, 4, 3);
        dst.mv_comp[k].class0_hp[1] = 0;
        av1_cdf_zero_counts(dst.mv_comp[k].classN[..], 10, 2, 1);
        dst.mv_comp[k].classN_fp[3] = 0;
        dst.mv_comp[k].classN_hp[1] = 0;
    }
    dst.mv_joint[3] = 0;
}

fn av1_cdf_copy_common_prefix(dst: Av1CdfContext&, src: const Av1CdfContext&) {
    dst.coef_eob_bin_16 = src.coef_eob_bin_16;
    dst.coef_eob_bin_32 = src.coef_eob_bin_32;
    dst.coef_eob_bin_64 = src.coef_eob_bin_64;
    dst.coef_eob_bin_128 = src.coef_eob_bin_128;
    dst.coef_eob_bin_256 = src.coef_eob_bin_256;
    dst.coef_eob_bin_512 = src.coef_eob_bin_512;
    dst.coef_eob_bin_1024 = src.coef_eob_bin_1024;
    dst.coef_eob_base_tok = src.coef_eob_base_tok;
    dst.coef_base_tok_2d = src.coef_base_tok_2d;
    dst.coef_base_tok_1d = src.coef_base_tok_1d;
    dst.coef_br_tok = src.coef_br_tok;
    dst.coef_eob_hi_bit = src.coef_eob_hi_bit;
    dst.coef_skip = src.coef_skip;
    dst.m_uv_mode = src.m_uv_mode;
    dst.m_partition = src.m_partition;
    dst.m_cfl_alpha = src.m_cfl_alpha;
    dst.m_txtp_inter1 = src.m_txtp_inter1;
    dst.m_txtp_inter2 = src.m_txtp_inter2;
    dst.m_txtp_intra1 = src.m_txtp_intra1;
    dst.m_txtp_intra2 = src.m_txtp_intra2;
    dst.m_cfl_sign = src.m_cfl_sign;
    dst.m_angle_delta = src.m_angle_delta;
    dst.m_filter_intra = src.m_filter_intra;
    dst.m_seg_id = src.m_seg_id;
    dst.m_pal_sz = src.m_pal_sz;
    dst.m_color_map = src.m_color_map;
    dst.m_txsz = src.m_txsz;
    dst.m_delta_q = src.m_delta_q;
    dst.m_delta_lf = src.m_delta_lf;
    dst.m_restore_switchable = src.m_restore_switchable;
    dst.m_restore_wiener = src.m_restore_wiener;
    dst.m_restore_sgrproj = src.m_restore_sgrproj;
    dst.m_txtp_inter3 = src.m_txtp_inter3;
    dst.m_use_filter_intra = src.m_use_filter_intra;
    dst.m_txpart = src.m_txpart;
    dst.m_skip = src.m_skip;
    dst.m_pal_y = src.m_pal_y;
    dst.m_pal_uv = src.m_pal_uv;
    dst.m_dc_sign = src.m_dc_sign;
}

fn av1_cdf_copy_inter_suffix(dst: Av1CdfContext&, src: const Av1CdfContext&) {
    dst.m_y_mode = src.m_y_mode;
    dst.m_wedge_idx = src.m_wedge_idx;
    dst.m_comp_inter_mode = src.m_comp_inter_mode;
    dst.m_filter = src.m_filter;
    dst.m_interintra_mode = src.m_interintra_mode;
    dst.m_motion_mode = src.m_motion_mode;
    dst.m_skip_mode = src.m_skip_mode;
    dst.m_newmv_mode = src.m_newmv_mode;
    dst.m_globalmv_mode = src.m_globalmv_mode;
    dst.m_refmv_mode = src.m_refmv_mode;
    dst.m_drl_bit = src.m_drl_bit;
    dst.m_intra = src.m_intra;
    dst.m_comp = src.m_comp;
    dst.m_comp_dir = src.m_comp_dir;
    dst.m_jnt_comp = src.m_jnt_comp;
    dst.m_mask_comp = src.m_mask_comp;
    dst.m_wedge_comp = src.m_wedge_comp;
    dst.m_ref = src.m_ref;
    dst.m_comp_fwd_ref = src.m_comp_fwd_ref;
    dst.m_comp_bwd_ref = src.m_comp_bwd_ref;
    dst.m_comp_uni_ref = src.m_comp_uni_ref;
    dst.m_seg_pred = src.m_seg_pred;
    dst.m_interintra = src.m_interintra;
    dst.m_interintra_wedge = src.m_interintra_wedge;
    dst.m_obmc = src.m_obmc;
    dst.mv_comp = src.mv_comp;
    dst.mv_joint = src.mv_joint;
}

fn av1_cdf_end_update(dst: Av1CdfContext&, src: const Av1CdfContext&, key_or_intra: bool) {
    av1_cdf_copy_common_prefix(dst, src);
    av1_cdf_clear_coef_counts(dst);
    av1_cdf_clear_intra_mode_counts(dst);
    if key_or_intra { return; }
    av1_cdf_copy_inter_suffix(dst, src);
    av1_cdf_clear_inter_counts(dst);
}

const AV1_CDF_U16_LEN: i64 = 6254;

inline fn av1_cdf_put_u16(dst: u16[:], pos: i64&, src: const u16[:]) {
    guard pos >= 0 && pos + src.len <= dst.len else { return; }
    simd_copy_u16(dst[pos..(pos + src.len)], src);
    pos += src.len;
}

inline fn av1_cdf_get_u16(src: const u16[:], pos: i64&, dst: u16[:]) {
    guard pos >= 0 && pos + dst.len <= src.len else { return; }
    simd_copy_u16(dst, src[pos..(pos + dst.len)]);
    pos += dst.len;
}

fn av1_cdf_pack_coef(ctx: const Av1CdfContext&, dst: u16[:], pos: i64&) {
    av1_cdf_put_u16(dst, pos, ctx.coef_eob_bin_16[..]);
    av1_cdf_put_u16(dst, pos, ctx.coef_eob_bin_32[..]);
    av1_cdf_put_u16(dst, pos, ctx.coef_eob_bin_64[..]);
    av1_cdf_put_u16(dst, pos, ctx.coef_eob_bin_128[..]);
    av1_cdf_put_u16(dst, pos, ctx.coef_eob_bin_256[..]);
    av1_cdf_put_u16(dst, pos, ctx.coef_eob_bin_512[..]);
    av1_cdf_put_u16(dst, pos, ctx.coef_eob_bin_1024[..]);
    av1_cdf_put_u16(dst, pos, ctx.coef_eob_base_tok[..]);
    av1_cdf_put_u64(dst, pos, ctx.coef_base_tok_2d[..]);
    av1_cdf_put_u64(dst, pos, ctx.coef_base_tok_1d[..]);
    av1_cdf_put_u64(dst, pos, ctx.coef_br_tok[..]);
    av1_cdf_put_u16(dst, pos, ctx.coef_eob_hi_bit[..]);
    av1_cdf_put_u16(dst, pos, ctx.coef_skip[..]);
}

fn av1_cdf_pack_modes(ctx: const Av1CdfContext&, dst: u16[:], pos: i64&) {
    av1_cdf_put_u16(dst, pos, ctx.m_uv_mode[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_partition[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_cfl_alpha[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_txtp_inter1[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_txtp_inter2[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_txtp_intra1[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_txtp_intra2[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_cfl_sign[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_angle_delta[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_filter_intra[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_seg_id[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_pal_sz[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_color_map[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_txsz[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_delta_q[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_delta_lf[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_restore_switchable[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_restore_wiener[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_restore_sgrproj[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_txtp_inter3[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_use_filter_intra[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_txpart[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_skip[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_pal_y[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_pal_uv[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_dc_sign[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_intrabc[..]);
}

fn av1_cdf_pack_inter(ctx: const Av1CdfContext&, dst: u16[:], pos: i64&) {
    av1_cdf_put_u16(dst, pos, ctx.m_y_mode[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_wedge_idx[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_comp_inter_mode[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_filter[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_interintra_mode[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_motion_mode[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_skip_mode[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_newmv_mode[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_globalmv_mode[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_refmv_mode[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_drl_bit[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_intra[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_comp[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_comp_dir[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_jnt_comp[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_mask_comp[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_wedge_comp[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_ref[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_comp_fwd_ref[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_comp_bwd_ref[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_comp_uni_ref[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_seg_pred[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_interintra[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_interintra_wedge[..]);
    av1_cdf_put_u16(dst, pos, ctx.m_obmc[..]);
    for k in 2 {
        av1_cdf_put_u16(dst, pos, ctx.mv_comp[k].classes[..]);
        av1_cdf_put_u16(dst, pos, ctx.mv_comp[k].sign[..]);
        av1_cdf_put_u16(dst, pos, ctx.mv_comp[k].class0[..]);
        av1_cdf_put_u16(dst, pos, ctx.mv_comp[k].class0_fp[..]);
        av1_cdf_put_u16(dst, pos, ctx.mv_comp[k].class0_hp[..]);
        av1_cdf_put_u16(dst, pos, ctx.mv_comp[k].classN[..]);
        av1_cdf_put_u16(dst, pos, ctx.mv_comp[k].classN_fp[..]);
        av1_cdf_put_u16(dst, pos, ctx.mv_comp[k].classN_hp[..]);
    }
    av1_cdf_put_u16(dst, pos, ctx.mv_joint[..]);
    av1_cdf_put_u16(dst, pos, ctx.kfym[..]);
}

fn av1_cdf_pack(ctx: const Av1CdfContext&, dst: u16[:]) {
    var pos: i64 = 0;
    av1_cdf_pack_coef(ctx, dst, pos);
    av1_cdf_pack_modes(ctx, dst, pos);
    av1_cdf_pack_inter(ctx, dst, pos);
}

fn av1_cdf_unpack_coef(src: const u16[:], pos: i64&, dst: Av1CdfContext&) {
    av1_cdf_get_u16(src, pos, dst.coef_eob_bin_16[..]);
    av1_cdf_get_u16(src, pos, dst.coef_eob_bin_32[..]);
    av1_cdf_get_u16(src, pos, dst.coef_eob_bin_64[..]);
    av1_cdf_get_u16(src, pos, dst.coef_eob_bin_128[..]);
    av1_cdf_get_u16(src, pos, dst.coef_eob_bin_256[..]);
    av1_cdf_get_u16(src, pos, dst.coef_eob_bin_512[..]);
    av1_cdf_get_u16(src, pos, dst.coef_eob_bin_1024[..]);
    av1_cdf_get_u16(src, pos, dst.coef_eob_base_tok[..]);
    av1_cdf_get_u64(src, pos, dst.coef_base_tok_2d[..]);
    av1_cdf_get_u64(src, pos, dst.coef_base_tok_1d[..]);
    av1_cdf_get_u64(src, pos, dst.coef_br_tok[..]);
    av1_cdf_get_u16(src, pos, dst.coef_eob_hi_bit[..]);
    av1_cdf_get_u16(src, pos, dst.coef_skip[..]);
}

fn av1_cdf_unpack_modes(src: const u16[:], pos: i64&, dst: Av1CdfContext&) {
    av1_cdf_get_u16(src, pos, dst.m_uv_mode[..]);
    av1_cdf_get_u16(src, pos, dst.m_partition[..]);
    av1_cdf_get_u16(src, pos, dst.m_cfl_alpha[..]);
    av1_cdf_get_u16(src, pos, dst.m_txtp_inter1[..]);
    av1_cdf_get_u16(src, pos, dst.m_txtp_inter2[..]);
    av1_cdf_get_u16(src, pos, dst.m_txtp_intra1[..]);
    av1_cdf_get_u16(src, pos, dst.m_txtp_intra2[..]);
    av1_cdf_get_u16(src, pos, dst.m_cfl_sign[..]);
    av1_cdf_get_u16(src, pos, dst.m_angle_delta[..]);
    av1_cdf_get_u16(src, pos, dst.m_filter_intra[..]);
    av1_cdf_get_u16(src, pos, dst.m_seg_id[..]);
    av1_cdf_get_u16(src, pos, dst.m_pal_sz[..]);
    av1_cdf_get_u16(src, pos, dst.m_color_map[..]);
    av1_cdf_get_u16(src, pos, dst.m_txsz[..]);
    av1_cdf_get_u16(src, pos, dst.m_delta_q[..]);
    av1_cdf_get_u16(src, pos, dst.m_delta_lf[..]);
    av1_cdf_get_u16(src, pos, dst.m_restore_switchable[..]);
    av1_cdf_get_u16(src, pos, dst.m_restore_wiener[..]);
    av1_cdf_get_u16(src, pos, dst.m_restore_sgrproj[..]);
    av1_cdf_get_u16(src, pos, dst.m_txtp_inter3[..]);
    av1_cdf_get_u16(src, pos, dst.m_use_filter_intra[..]);
    av1_cdf_get_u16(src, pos, dst.m_txpart[..]);
    av1_cdf_get_u16(src, pos, dst.m_skip[..]);
    av1_cdf_get_u16(src, pos, dst.m_pal_y[..]);
    av1_cdf_get_u16(src, pos, dst.m_pal_uv[..]);
    av1_cdf_get_u16(src, pos, dst.m_dc_sign[..]);
    av1_cdf_get_u16(src, pos, dst.m_intrabc[..]);
}

fn av1_cdf_unpack_inter(src: const u16[:], pos: i64&, dst: Av1CdfContext&) {
    av1_cdf_get_u16(src, pos, dst.m_y_mode[..]);
    av1_cdf_get_u16(src, pos, dst.m_wedge_idx[..]);
    av1_cdf_get_u16(src, pos, dst.m_comp_inter_mode[..]);
    av1_cdf_get_u16(src, pos, dst.m_filter[..]);
    av1_cdf_get_u16(src, pos, dst.m_interintra_mode[..]);
    av1_cdf_get_u16(src, pos, dst.m_motion_mode[..]);
    av1_cdf_get_u16(src, pos, dst.m_skip_mode[..]);
    av1_cdf_get_u16(src, pos, dst.m_newmv_mode[..]);
    av1_cdf_get_u16(src, pos, dst.m_globalmv_mode[..]);
    av1_cdf_get_u16(src, pos, dst.m_refmv_mode[..]);
    av1_cdf_get_u16(src, pos, dst.m_drl_bit[..]);
    av1_cdf_get_u16(src, pos, dst.m_intra[..]);
    av1_cdf_get_u16(src, pos, dst.m_comp[..]);
    av1_cdf_get_u16(src, pos, dst.m_comp_dir[..]);
    av1_cdf_get_u16(src, pos, dst.m_jnt_comp[..]);
    av1_cdf_get_u16(src, pos, dst.m_mask_comp[..]);
    av1_cdf_get_u16(src, pos, dst.m_wedge_comp[..]);
    av1_cdf_get_u16(src, pos, dst.m_ref[..]);
    av1_cdf_get_u16(src, pos, dst.m_comp_fwd_ref[..]);
    av1_cdf_get_u16(src, pos, dst.m_comp_bwd_ref[..]);
    av1_cdf_get_u16(src, pos, dst.m_comp_uni_ref[..]);
    av1_cdf_get_u16(src, pos, dst.m_seg_pred[..]);
    av1_cdf_get_u16(src, pos, dst.m_interintra[..]);
    av1_cdf_get_u16(src, pos, dst.m_interintra_wedge[..]);
    av1_cdf_get_u16(src, pos, dst.m_obmc[..]);
    for k in 2 {
        av1_cdf_get_u16(src, pos, dst.mv_comp[k].classes[..]);
        av1_cdf_get_u16(src, pos, dst.mv_comp[k].sign[..]);
        av1_cdf_get_u16(src, pos, dst.mv_comp[k].class0[..]);
        av1_cdf_get_u16(src, pos, dst.mv_comp[k].class0_fp[..]);
        av1_cdf_get_u16(src, pos, dst.mv_comp[k].class0_hp[..]);
        av1_cdf_get_u16(src, pos, dst.mv_comp[k].classN[..]);
        av1_cdf_get_u16(src, pos, dst.mv_comp[k].classN_fp[..]);
        av1_cdf_get_u16(src, pos, dst.mv_comp[k].classN_hp[..]);
    }
    av1_cdf_get_u16(src, pos, dst.mv_joint[..]);
    av1_cdf_get_u16(src, pos, dst.kfym[..]);
}

fn av1_cdf_unpack(src: const u16[:], dst: Av1CdfContext&) {
    var pos: i64 = 0;
    av1_cdf_unpack_coef(src, pos, dst);
    av1_cdf_unpack_modes(src, pos, dst);
    av1_cdf_unpack_inter(src, pos, dst);
}
