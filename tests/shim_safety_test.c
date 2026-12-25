// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// C11 sanitizer + adversarial boundary test harness for stateless SIMD shims.
#include "../shim/video_simd.h"

#include <assert.h>
#include <stdint.h>
#include <stdio.h>
#include <string.h>

// Forward declarations for codec-specific exported functions.
void ktv_vp8_inter_pred_block(
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    ktv_bytes_ro ref, int64_t ref_origin, int64_t ref_stride,
    int64_t ref_w, int64_t ref_h, int64_t bx, int64_t by,
    int32_t mv_x, int32_t mv_y, int64_t w, int64_t h, int32_t is_bilinear);
void ktv_vp8_walsh4x4(ktv_i16_ro inp, ktv_i16_rw out);
void ktv_vp8_dc_only_add(ktv_bytes_rw recon, int64_t recon_off, ktv_bytes_ro pred, int64_t pred_off, int64_t stride, int16_t dc);
void ktv_vp8_idct_add(ktv_bytes_rw recon, int64_t recon_off, ktv_bytes_ro pred, int64_t pred_off, int64_t stride, ktv_i16_ro coeffs);
void ktv_vp8_reconstruct_y2_blocks(
    ktv_bytes_rw plane_y, int64_t y_off, int64_t stride,
    ktv_i16_rw coeffs, int64_t c_base, ktv_i32_ro eobs, int64_t e_base);
void ktv_vp8_apply_uv_residuals(
    ktv_bytes_rw plane_u, ktv_bytes_rw plane_v, int64_t uv_off, int64_t stride,
    ktv_i16_ro coeffs, int64_t c_base, ktv_i32_ro eobs, int64_t e_base);
void ktv_vp8_lf_mb_normal(
    ktv_bytes_rw plane_y, int64_t y_off, int64_t y_stride,
    ktv_bytes_rw plane_u, ktv_bytes_rw plane_v, int64_t uv_off, int64_t uv_stride,
    int64_t col, int64_t row, int32_t subblocks, int32_t edge_lim, int32_t int_lim, int32_t hev);
void ktv_vp8_lf_mb_simple(
    ktv_bytes_rw plane_y, int64_t y_off, int64_t y_stride,
    int64_t col, int64_t row, int32_t subblocks, int32_t edge_lim, int32_t int_lim);
void ktv_vp8_lf_row_normal(
    ktv_bytes_rw plane_y, int64_t y_origin, int64_t y_stride,
    ktv_bytes_rw plane_u, ktv_bytes_rw plane_v, int64_t uv_origin, int64_t uv_stride,
    int64_t row, int64_t mb_cols, ktv_i32_ro mb_params);
void ktv_vp8_predict_nxn(ktv_bytes_rw plane, int64_t off, int64_t stride, int64_t n, int32_t mode);
void ktv_vp8_reconstruct_inter_mb(
    ktv_bytes_rw dst_y, ktv_bytes_ro ref_y, int64_t y_off, int64_t y_stride,
    int64_t y_origin, int64_t y_w, int64_t y_h,
    ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, ktv_bytes_ro ref_u, ktv_bytes_ro ref_v,
    int64_t uv_off, int64_t uv_stride, int64_t uv_origin, int64_t uv_w, int64_t uv_h,
    int64_t col, int64_t row, int32_t mv_x, int32_t mv_y,
    int32_t cmv_x, int32_t cmv_y, int32_t is_bilin, int32_t has_nonzero,
    ktv_i16_rw coeffs, int64_t c_base, ktv_i32_ro eobs, int64_t e_base);
void ktv_vp8_reconstruct_inter_range(
    ktv_bytes_rw buf_y, ktv_bytes_rw buf_u, ktv_bytes_rw buf_v,
    int64_t y_slot_sz, int64_t uv_slot_sz, int64_t cur_slot,
    int64_t y_stride, int64_t uv_stride, int64_t mb_cols, int64_t mb_rows,
    int64_t row, int64_t col_start, int64_t col_end,
    int32_t full_pix, int32_t is_bilin,
    ktv_i32_ro inter_info, ktv_i16_rw row_coeffs, ktv_i32_ro row_eobs);

void ktv_vp9_predict_inter_unscaled_u16(
    ktv_u16_ro ref_plane, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t px0, int64_t py0, int32_t flt, int32_t subpel_x, int32_t subpel_y,
    int64_t w, int64_t h, int32_t avg, int32_t bd);
void ktv_vp9_inv_txfm_add_u16(
    ktv_u16_rw plane, int64_t off, int64_t stride,
    ktv_i32_ro inp, int32_t tx_size, int32_t tx_type, int32_t lossless, int32_t eob, int32_t bd);
void ktv_vp9_lf_edge_n_u16(
    ktv_u16_rw buf, int64_t off, int64_t step, int64_t adv,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr, int32_t bd);
void ktv_vp9_pred_intra_basic_u16(
    ktv_u16_rw dst, int64_t off, int64_t stride, int64_t bs,
    ktv_u16_ro above, ktv_u16_ro left, int32_t mode, int32_t have_top, int32_t have_left, int32_t bd);
void ktv_vp9_fill_i32(ktv_i32_rw dst, int32_t val);
int64_t ktv_vp9_mt_alloc_ctx(void);
void ktv_vp9_mt_free_ctx(int64_t id);
void ktv_vp9_mt_begin_frame(
    int64_t id, ktv_u16_rw pool_y, ktv_u16_rw pool_u, ktv_u16_rw pool_v,
    int64_t y_slot_cap, int64_t uv_slot_cap, int64_t cur_slot,
    ktv_i32_ro y_strides, ktv_i32_ro uv_strides);
void ktv_vp9_mt_predict_inter_ref(
    int64_t id, int64_t plane, int64_t ref_slot, int64_t ref_w, int64_t ref_h,
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t px0, int64_t py0, int32_t flt, int32_t subpel_x, int32_t subpel_y,
    int64_t w, int64_t h, int32_t avg, int32_t bd);
void ktv_vp9_mt_commit_tile_rect(
    int64_t id, int64_t plane, ktv_u16_ro src, int64_t src_stride,
    int64_t x0, int64_t w, int64_t h);
void ktv_vp9_lf_frame_u16(
    ktv_u16_rw py, int64_t yo, int64_t ys,
    ktv_u16_rw pu, ktv_u16_rw pv, int64_t uvo, int64_t uvs,
    int64_t y_cap, int64_t uv_cap,
    int64_t sb_rows, int64_t sb_cols, int64_t mi_rows,
    int32_t ssx, int32_t ssy, int32_t bd,
    ktv_i32_ro lim, ktv_i32_ro mblim, ktv_i32_ro hev, ktv_u16_ro masks_u16);
void ktv_vp9_mt_lf_setup(
    int64_t id, int64_t sb_rows, int64_t sb_cols, int64_t mi_rows, int32_t ssx, int32_t ssy, int32_t bd,
    ktv_i32_ro lim, ktv_i32_ro mblim, ktv_i32_ro hev, ktv_u16_ro masks_u16);
void ktv_vp9_mt_lf_worker_run(int64_t id);
void ktv_vp9_pack_u16_to_u8_rect(
    ktv_bytes_rw dst, int64_t dst_stride, ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h);
void ktv_vp9_build_inter_sb_unscaled(
    int64_t mt_ctx_id, int64_t slot_idx, int64_t cur_s, int64_t y_cap, int64_t uv_cap,
    ktv_u16_rw py, ktv_u16_rw pu, ktv_u16_rw pv,
    int64_t y_dstride, int64_t uv_dstride, int64_t y_rstride, int64_t uv_rstride,
    int64_t fw, int64_t fh, int32_t ssx, int32_t ssy,
    int64_t mi_x, int64_t mi_y, int64_t bw_px, int64_t bh_px,
    int32_t mv_x, int32_t mv_y, int32_t flt, int32_t avg, int32_t bd);
void ktv_vp9_predict_inter_unscaled_u8(
    ktv_bytes_ro ref_plane, int64_t ref_stride, int64_t ref_w, int64_t ref_h,
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t px0, int64_t py0, int32_t flt, int32_t subpel_x, int32_t subpel_y,
    int64_t w, int64_t h, int32_t avg);
void ktv_vp9_pred_intra_basic_u8(
    ktv_bytes_rw dst, int64_t off, int64_t stride, int64_t bs,
    ktv_bytes_ro above, ktv_bytes_ro left, int32_t mode, int32_t have_top, int32_t have_left);
void ktv_vp9_inv_txfm_add_u8(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    ktv_i32_ro inp, int32_t tx_size, int32_t tx_type, int32_t lossless, int32_t eob);
void ktv_vp9_lf_edge_n_u8(
    ktv_bytes_rw buf, int64_t off, int64_t step, int64_t adv,
    int32_t taps, int32_t mblim, int32_t lim, int32_t hev_thr);
void ktv_vp9_lf_frame_u8(
    ktv_bytes_rw py, int64_t yo, int64_t ys,
    ktv_bytes_rw pu, ktv_bytes_rw pv, int64_t uvo, int64_t uvs,
    int64_t y_cap, int64_t uv_cap,
    int64_t sb_rows, int64_t sb_cols, int64_t mi_rows,
    int32_t ssx, int32_t ssy,
    ktv_i32_ro lim, ktv_i32_ro mblim, ktv_i32_ro hev, ktv_u16_ro masks_u16);
void ktv_vp9_mt_begin_frame_u8(
    int64_t id,
    ktv_bytes_rw pool_y8, ktv_bytes_rw pool_u8, ktv_bytes_rw pool_v8,
    int64_t y_slot_cap, int64_t uv_slot_cap, int64_t cur_slot,
    ktv_i32_ro y_strides, ktv_i32_ro uv_strides);
void ktv_vp9_mt_predict_inter_ref_u8(
    int64_t id, int64_t plane, int64_t ref_slot, int64_t ref_w, int64_t ref_h,
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t px0, int64_t py0, int32_t flt, int32_t subpel_x, int32_t subpel_y,
    int64_t w, int64_t h, int32_t avg);
void ktv_vp9_mt_commit_tile_rect_u8(
    int64_t id, int64_t plane,
    ktv_bytes_ro src, int64_t src_stride,
    int64_t x0, int64_t w, int64_t h);
void ktv_vp9_build_inter_sb_unscaled_u8(
    int64_t mt_ctx_id, int64_t slot_idx, int64_t cur_s, int64_t y_cap, int64_t uv_cap,
    ktv_bytes_rw py, ktv_bytes_rw pu, ktv_bytes_rw pv,
    int64_t y_dstride, int64_t uv_dstride, int64_t y_rstride, int64_t uv_rstride,
    int64_t fw, int64_t fh, int32_t ssx, int32_t ssy,
    int64_t mi_x, int64_t mi_y, int64_t bw_px, int64_t bh_px,
    int32_t mv_x, int32_t mv_y, int32_t flt, int32_t avg);
void ktv_vp9_mt_setup_tile_bufs(
    int64_t id,
    ktv_bytes_ro full_coef, ktv_bytes_ro prev_seg, ktv_bytes_rw cur_seg,
    ktv_u32_rw pool_mv0, ktv_u32_rw pool_mv1, ktv_bytes_rw pool_mv_ref,
    ktv_i32_rw mi_grid, ktv_u16_rw lf_masks_u16,
    int64_t mv_slot_cap, int64_t mi_rows, int64_t mi_cols);
void ktv_vp9_mt_pull_full_coef(int64_t id, ktv_bytes_rw dst);
void ktv_vp9_mt_init_tile_cols(
    int64_t id, ktv_i32_rw mi_grid, ktv_bytes_rw cur_seg, ktv_bytes_rw prev_seg,
    int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols, int32_t do_seg, int32_t do_prev_seg);
void ktv_vp9_mt_commit_seg_u8(
    int64_t id, ktv_bytes_ro src_cur_seg, int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols);
void ktv_vp9_mt_pull_mv_cols(
    int64_t id, ktv_u32_rw dst_mv0, ktv_u32_rw dst_mv1, ktv_bytes_rw dst_ref,
    int64_t prev_s, int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols);
void ktv_vp9_mt_commit_mv_cols(
    int64_t id, ktv_u32_ro src_mv0, ktv_u32_ro src_mv1, ktv_bytes_ro src_ref,
    int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols);
void ktv_vp9_mt_commit_mi_grid(
    int64_t id, ktv_i32_ro src_grid, int64_t c0, int64_t tw, int64_t mi_rows, int64_t mi_cols);
void ktv_vp9_mt_commit_lf_masks(
    int64_t id, int64_t sb_c0, int64_t sb_c1, int64_t sb_rows, int64_t sb_cols, ktv_u16_ro src_masks_u16);
void ktv_vp9_mt_set_tiles(
    int64_t id, ktv_bytes_ro tile_src, ktv_i64_ro starts, ktv_i64_ro ends, int32_t tile_cols);
int32_t ktv_vp9_mt_claim_tile(int64_t id);
int64_t ktv_vp9_mt_tile_len(int64_t id, int32_t tc);
int64_t ktv_vp9_mt_pull_tile_bytes(int64_t id, int32_t tc, ktv_bytes_rw dst);
int32_t ktv_vp9_mt_export_setup(
    int64_t id, int32_t cur_slot, int32_t bd,
    int64_t w, int64_t h, int64_t cw, int64_t ch,
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t dst_ys, int64_t dst_uvs);
void ktv_vp9_mt_export_worker_run(int64_t id);
void ktv_vp8_copy_plane_rect(
    ktv_bytes_rw dst, int64_t dst_stride,
    ktv_bytes_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h);
void ktv_vp9_mt_inv_txfm_add_u8(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, ktv_i32_ro inp, int32_t tx_size, int32_t tx_type, int32_t lossless, int32_t eob);
void ktv_vp9_mt_inv_txfm_add(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, ktv_i32_ro inp, int32_t tx_size, int32_t tx_type, int32_t lossless, int32_t eob, int32_t bd);
void ktv_vp9_mt_pred_intra_basic_u8(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, int64_t bs, int32_t mode, int32_t have_top, int32_t have_left);
void ktv_vp9_mt_pred_intra_basic(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, int64_t bs, int32_t mode, int32_t have_top, int32_t have_left, int32_t bd);
void ktv_vp9_mt_copy_intra_border_u8(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, int64_t bw, int64_t bh, int32_t mode, int32_t flags, int32_t dir,
    ktv_bytes_rw above, ktv_bytes_rw left, ktv_bytes_rw blk);
void ktv_vp9_mt_copy_intra_border(
    int64_t id, int32_t tc, int64_t plane, int32_t ssx, int32_t ssy,
    int64_t x, int64_t y, int64_t bw, int64_t bh, int32_t mode, int32_t flags, int32_t dir,
    ktv_u16_rw above, ktv_u16_rw left, ktv_u16_rw blk, int32_t bd);

void ktv_h264_mc_luma(
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_str,
    ktv_bytes_ro ref_plane, int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int64_t dx, int64_t dy, int64_t w, int64_t h);
void ktv_h264_mc_chroma(
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_str,
    ktv_bytes_ro ref_plane, int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int32_t dx, int32_t dy, int64_t w, int64_t h);
void ktv_h264_blend_bi_unweighted(
    ktv_bytes_rw dst, int64_t d_off, int64_t d_str,
    ktv_bytes_ro s0, ktv_bytes_ro s1, int64_t w, int64_t h);
void ktv_h264_blend_bi_weighted(
    ktv_bytes_rw dst, int64_t d_off, int64_t d_str,
    ktv_bytes_ro s0, ktv_bytes_ro s1, int64_t w, int64_t h,
    int32_t log_wd, int32_t w0, int32_t o0, int32_t w1, int32_t o1);
void ktv_h264_weight_plane_inplace(
    ktv_bytes_rw plane, int64_t off, int64_t str, int64_t w, int64_t h,
    int32_t log_wd, int32_t wt, int32_t bias_off);
void ktv_h264_idct4x4_add_inplace(ktv_bytes_rw plane, int64_t off, int64_t stride, ktv_i32_ro c);
void ktv_h264_idct8x8_add_inplace(ktv_bytes_rw plane, int64_t off, int64_t stride, ktv_i32_ro c);
void ktv_h264_deblock_h_luma_normal_span(
    ktv_bytes_ro rm3, ktv_bytes_rw rm2, ktv_bytes_rw rm1,
    ktv_bytes_rw r0, ktv_bytes_rw rp1, ktv_bytes_ro rp2,
    int64_t start, int64_t len, int32_t alpha, int32_t beta, int32_t tc0);
void ktv_h264_deblock_h_luma_strong_span(
    ktv_bytes_ro rm4, ktv_bytes_rw rm3, ktv_bytes_rw rm2, ktv_bytes_rw rm1,
    ktv_bytes_rw r0, ktv_bytes_rw rp1, ktv_bytes_rw rp2, ktv_bytes_ro rp3,
    int64_t start, int64_t len, int32_t alpha, int32_t beta);
void ktv_h264_deblock_v_luma_normal(
    ktv_bytes_rw plane, int64_t base, int64_t str, int64_t rows,
    int32_t alpha, int32_t beta, int32_t tc0);
void ktv_h264_deblock_v_luma_strong(
    ktv_bytes_rw plane, int64_t base, int64_t str, int64_t rows,
    int32_t alpha, int32_t beta);
void ktv_h264_deblock_h_chroma_span(
    ktv_bytes_ro rm2, ktv_bytes_rw rm1, ktv_bytes_rw r0, ktv_bytes_ro rp1,
    int64_t start, int64_t len, int32_t alpha, int32_t beta, int32_t tc0, int32_t is_strong);
void ktv_h264_deblock_v_chroma_rows(
    ktv_bytes_rw plane, int64_t base, int64_t str, int64_t rows,
    int32_t alpha, int32_t beta, int32_t tc0, int32_t is_strong);
void ktv_h264_deblock_h_luma_bs(
    ktv_bytes_rw plane, int64_t base, int64_t str,
    int32_t alpha, int32_t beta, int32_t idx_a, int32_t bs_pack);
void ktv_h264_deblock_v_luma_bs(
    ktv_bytes_rw plane, int64_t base, int64_t str,
    int32_t alpha, int32_t beta, int32_t idx_a, int32_t bs_pack);
void ktv_h264_deblock_luma_intra_internal(
    ktv_bytes_rw plane, int64_t mb_base, int64_t str, int32_t is_vert,
    int32_t alpha, int32_t beta, int32_t tc0, int32_t is_8x8);
void ktv_h264_deblock_h_chroma_pair(
    ktv_bytes_rw u_plane, ktv_bytes_rw v_plane, int64_t base, int64_t str,
    int32_t alpha_u, int32_t beta_u, int32_t idx_u,
    int32_t alpha_v, int32_t beta_v, int32_t idx_v, int32_t bs_pack);
void ktv_h264_deblock_v_chroma_pair(
    ktv_bytes_rw u_plane, ktv_bytes_rw v_plane, int64_t base, int64_t str,
    int32_t alpha_u, int32_t beta_u, int32_t idx_u,
    int32_t alpha_v, int32_t beta_v, int32_t idx_v, int32_t bs_pack);
int32_t ktv_h264_pred_intra4x4(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    int32_t mode, int32_t avail_t, int32_t avail_l, int32_t avail_tl, int32_t avail_tr);
int32_t ktv_h264_pred_intra8x8(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    int32_t mode, int32_t avail_t, int32_t avail_l, int32_t avail_tl, int32_t avail_tr);
int32_t ktv_h264_pred_intra16x16(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    int32_t mode, int32_t avail_t, int32_t avail_l, int32_t avail_tl);
int32_t ktv_h264_pred_chroma8x8(
    ktv_bytes_rw plane, int64_t off, int64_t stride,
    int32_t mode, int32_t avail_t, int32_t avail_l, int32_t avail_tl);
void ktv_h264_mc_chroma_uv(
    ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t dst_off, int64_t dst_str,
    ktv_bytes_ro ref_u, ktv_bytes_ro ref_v, int64_t ref_w, int64_t ref_h, int64_t ref_str,
    int64_t ix, int64_t iy, int32_t dx, int32_t dy, int64_t w, int64_t h);
void ktv_h264_mc_yuv(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    ktv_bytes_ro ref_y, ktv_bytes_ro ref_u, ktv_bytes_ro ref_v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv_x, int32_t mv_y, int64_t w, int64_t h);
void ktv_h264_mc_yuv_bipred(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    ktv_bytes_ro ref0_y, ktv_bytes_ro ref0_u, ktv_bytes_ro ref0_v,
    ktv_bytes_ro ref1_y, ktv_bytes_ro ref1_u, ktv_bytes_ro ref1_v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y,
    int32_t mv1_x, int32_t mv1_y, int64_t w, int64_t h);
void ktv_h264_mc_yuv_bi_avg(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    ktv_bytes_ro ref_y, ktv_bytes_ro ref_u, ktv_bytes_ro ref_v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv_x, int32_t mv_y, int64_t w, int64_t h);
void ktv_h264_blend_bi_unweighted_inplace(
    ktv_bytes_rw dst, int64_t d_off, int64_t d_str, ktv_bytes_ro s1, int64_t w, int64_t h);
void ktv_h264_deblock_mb_inter(
    ktv_bytes_rw y_plane, ktv_bytes_rw u_plane, ktv_bytes_rw v_plane,
    int64_t mb_x, int64_t mb_y, int64_t y_str, int64_t c_str,
    int64_t v_bs, int64_t h_bs,
    int32_t idx_y, int32_t alpha_y, int32_t beta_y,
    int32_t idx_u, int32_t alpha_u, int32_t beta_u,
    int32_t idx_v, int32_t alpha_v, int32_t beta_v);
void ktv_h264_mc_yuv_bipred_w(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    ktv_bytes_ro ref0_y, ktv_bytes_ro ref0_u, ktv_bytes_ro ref0_v,
    ktv_bytes_ro ref1_y, ktv_bytes_ro ref1_u, ktv_bytes_ro ref1_v,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y,
    int32_t mv1_x, int32_t mv1_y, int64_t w, int64_t h,
    int32_t log_wd, int32_t w0, int32_t o0, int32_t w1, int32_t o1);
void ktv_h264_mc_yuv_batch_w(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_plane_bytes, int64_t c_plane_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts, int32_t log_wd, ktv_i32_ro weights);
int32_t ktv_h264_mt_bind_bufs(
    int64_t id, ktv_bytes_rw mt_y, ktv_bytes_rw mt_u, ktv_bytes_rw mt_v, ktv_i32_rw mt_col_i32,
    int64_t num_bufs, int64_t y_bytes, int64_t c_bytes, int64_t n4,
    int64_t y_str, int64_t c_str, int64_t mb_h);
int32_t ktv_h264_mt_reset_buf(int64_t id, int32_t buf_id, int32_t gen);
void ktv_h264_mt_abort_buf(int64_t id, int32_t buf_id, int32_t gen);
int32_t ktv_h264_mt_commit_rows(
    int64_t id, int32_t buf_id, int32_t gen,
    ktv_bytes_ro src_y, ktv_bytes_ro src_u, ktv_bytes_ro src_v,
    int32_t y_from, int32_t y_to, int32_t ready_px);
int32_t ktv_h264_mt_wait_rows(int64_t id, int32_t buf_id, int32_t gen, int32_t need_px);
int32_t ktv_h264_mt_pull_rows(
    int64_t id, int32_t buf_id, int32_t gen, int32_t from_px, int32_t need_px,
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v);
int32_t ktv_h264_mt_commit_col_rows(
    int64_t id, int32_t buf_id, int32_t gen, ktv_i32_ro src_col_i32,
    int32_t mby_from, int32_t mby_to, int32_t ready_mby);
int32_t ktv_h264_mt_pull_col_rows(
    int64_t id, int32_t buf_id, int32_t gen, int32_t from_mby, int32_t need_mby, ktv_i32_rw dst_col_i32);
int32_t ktv_h264_mt_pull_col_zero_rows(
    int64_t id, int32_t buf_id, int32_t gen, int32_t from_mby, int32_t need_mby,
    ktv_bytes_rw dst_zero, int64_t mb_w);
int32_t ktv_h264_mt_poll_job(int64_t id, int32_t job_idx);
void ktv_h264_mt_mc_yuv(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    int64_t mt_ctx_id, int64_t slot, int32_t ref_buf, int32_t ref_gen,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv_x, int32_t mv_y, int64_t w, int64_t h);
void ktv_h264_mt_mc_yuv_bipred(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    int64_t mt_ctx_id, int64_t s0, int32_t rb0, int32_t rg0, int64_t s1, int32_t rb1, int32_t rg1,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y, int32_t mv1_x, int32_t mv1_y, int64_t w, int64_t h);
void ktv_h264_mt_mc_yuv_bipred_w(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v,
    int64_t y_off, int64_t y_str, int64_t c_off, int64_t c_str,
    int64_t mt_ctx_id, int64_t s0, int32_t rb0, int32_t rg0, int64_t s1, int32_t rb1, int32_t rg1,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    int64_t gx4, int64_t gy4, int32_t mv0_x, int32_t mv0_y, int32_t mv1_x, int32_t mv1_y, int64_t w, int64_t h,
    int32_t log_wd, int32_t w0, int32_t o0, int32_t w1, int32_t o1);
void ktv_h264_mt_mc_yuv_batch(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    int64_t mt_ctx_id, ktv_i32_ro ref_bufs, ktv_i32_ro ref_gens,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts);
void ktv_h264_mt_mc_yuv_batch_w(
    ktv_bytes_rw dst_y, ktv_bytes_rw dst_u, ktv_bytes_rw dst_v, int64_t y_str, int64_t c_str,
    int64_t mt_ctx_id, ktv_i32_ro ref_bufs, ktv_i32_ro ref_gens,
    ktv_bytes_ro pool_y, ktv_bytes_ro pool_u, ktv_bytes_ro pool_v,
    int64_t num_slots, int64_t y_bytes, int64_t c_bytes,
    int64_t ref_w, int64_t ref_h, int64_t ref_y_str, int64_t ref_c_str,
    ktv_i32_ro parts, int64_t n_parts, int32_t log_wd, ktv_i32_ro weights);

int64_t ktv_av1_mt_alloc_ctx(void);
void ktv_av1_mt_free_ctx(int64_t id);
void ktv_av1_mt_begin_frame(
    int64_t id, ktv_bytes_rw pool_y, ktv_bytes_rw pool_u, ktv_bytes_rw pool_v,
    ktv_u16_rw pool_y16, ktv_u16_rw pool_u16, ktv_u16_rw pool_v16,
    int64_t y_slot_cap, int64_t uv_slot_cap, int64_t cur_slot,
    int64_t y_stride, int64_t uv_stride, int32_t bd, int32_t has_chroma);
void ktv_av1_mt_emu_edge_u8(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t bw, int64_t bh, int64_t pw, int64_t ph, int64_t x0, int64_t y0,
    ktv_bytes_rw dst, int64_t dst_stride);
void ktv_av1_mt_emu_edge_u16(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t bw, int64_t bh, int64_t pw, int64_t ph, int64_t x0, int64_t y0,
    ktv_u16_rw dst, int64_t dst_stride, int32_t bd);
void ktv_av1_mt_commit_tile_rect_u8(
    int64_t id, int32_t pl, ktv_bytes_ro src, int64_t src_base, int64_t src_stride,
    int64_t x0, int64_t y0, int64_t w, int64_t h);
void ktv_av1_mt_commit_tile_rect_u16(
    int64_t id, int32_t pl, ktv_u16_ro src, int64_t src_base, int64_t src_stride,
    int64_t x0, int64_t y0, int64_t w, int64_t h);
void ktv_av1_mc_put_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    ktv_bytes_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid);
void ktv_av1_mc_prep_u8(
    ktv_i16_rw tmp, ktv_bytes_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid);
void ktv_av1_mc_put_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride,
    ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, int32_t max_px);
void ktv_av1_mc_prep_u16(
    ktv_i16_rw tmp, ktv_u16_ro src, int64_t src_off, int64_t src_stride,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, int32_t bias);
void ktv_av1_inv_txfm_add_u8(
    ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol);
void ktv_av1_inv_txfm_add_u16(
    ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol, int32_t bd);
int32_t ktv_av1_cdef_find_dir_u8(ktv_bytes_ro src, int64_t off, int64_t stride, ktv_i32_rw out_var);
void ktv_av1_cdef_filter_block_u8(
    ktv_bytes_rw dst, ktv_bytes_ro pre, int64_t stride,
    int32_t x0, int32_t y0, int32_t bw, int32_t bh, int32_t pw, int32_t ph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping);
void ktv_av1_loop_filter_edge_u8(
    ktv_bytes_rw buf, int64_t off, int64_t sa, int64_t sb,
    int32_t e, int32_t i, int32_t h, int32_t wd);
int32_t ktv_av1_cdef_find_dir_u16(ktv_u16_ro src, int64_t off, int64_t stride, ktv_i32_rw out_var, int32_t bd_min8);
void ktv_av1_cdef_filter_block_u16(
    ktv_u16_rw dst, ktv_u16_ro pre, int64_t stride,
    int32_t x0, int32_t y0, int32_t bw, int32_t bh, int32_t pw, int32_t ph,
    int32_t pri, int32_t sec, int32_t dir, int32_t damping, int32_t bd_min8, int32_t max_px);
void ktv_av1_loop_filter_edge_u16(
    ktv_u16_rw buf, int64_t off, int64_t sa, int64_t sb,
    int32_t e, int32_t i, int32_t h, int32_t wd, int32_t f_scale, int32_t max_px);
void ktv_av1_lr_pad_u8(
    ktv_bytes_rw tmp, ktv_bytes_ro pre_lr, ktv_bytes_ro post_lf, int64_t stride,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, int32_t pw, int32_t ph,
    int32_t has_top, int32_t has_bot);
void ktv_av1_lr_pad_u16(
    ktv_u16_rw tmp, ktv_u16_ro pre_lr, ktv_u16_ro post_lf, int64_t stride,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, int32_t pw, int32_t ph,
    int32_t has_top, int32_t has_bot);
void ktv_av1_lr_wiener_u8(
    ktv_bytes_rw dst, int64_t stride, ktv_bytes_ro tmp, ktv_u16_rw hor,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, ktv_i16_ro fh, ktv_i16_ro fv);
void ktv_av1_lr_wiener_u16(
    ktv_u16_rw dst, int64_t stride, ktv_u16_ro tmp, ktv_u16_rw hor,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh, ktv_i16_ro fh, ktv_i16_ro fv, int32_t bd);
void ktv_av1_lr_sgr_u8(
    ktv_bytes_rw dst, int64_t stride, ktv_bytes_ro tmp,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh,
    uint32_t s0, uint32_t s1, int32_t w0, int32_t w1);
void ktv_av1_lr_sgr_u16(
    ktv_u16_rw dst, int64_t stride, ktv_u16_ro tmp,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1,
    int32_t x0, int32_t y0, int32_t uw, int32_t sh,
    uint32_t s0, uint32_t s1, int32_t w0, int32_t w1, int32_t bd);
void ktv_av1_mt_setup_tile_bufs(
    int64_t id,
    ktv_bytes_ro prev_seg, ktv_bytes_rw cur_seg, ktv_bytes_rw lf_level,
    ktv_bytes_rw tx_lpf_re_y, ktv_bytes_rw tx_lpf_re_uv,
    ktv_bytes_rw actx_tx_y, ktv_bytes_rw actx_tx_uv,
    ktv_u16_rw lf_masks_u16, ktv_bytes_rw lf_cdef_u8, ktv_bytes_rw lr_units_u8,
    ktv_u32_rw rp_pool_mv, ktv_bytes_rw rp_pool_ref,
    int64_t b4_stride, int64_t align_h, int64_t rp_stride, int64_t rp_frame_len,
    int32_t ss_hor, int32_t ss_ver, int32_t sb128w, int32_t sb128h,
    int32_t sr_sb128w, int32_t sr_sb128h, int32_t sb128, int32_t iw8, int32_t ih8);
void ktv_av1_mt_setup_post_bufs(
    int64_t id,
    ktv_bytes_rw post_lf_y, ktv_bytes_rw post_lf_u, ktv_bytes_rw post_lf_v,
    ktv_u16_rw post_lf_y16, ktv_u16_rw post_lf_u16, ktv_u16_rw post_lf_v16,
    ktv_bytes_rw pre_lr_y, ktv_bytes_rw pre_lr_u, ktv_bytes_rw pre_lr_v,
    ktv_u16_rw pre_lr_y16, ktv_u16_rw pre_lr_u16, ktv_u16_rw pre_lr_v16);
void ktv_av1_mt_pull_seg_u8(int64_t id, ktv_bytes_rw dst_prev_seg, int32_t x0, int32_t y0, int32_t w, int32_t h);
void ktv_av1_mt_commit_seg_u8(int64_t id, ktv_bytes_ro src_cur_seg, int32_t x0, int32_t y0, int32_t w, int32_t h);
void ktv_av1_mt_commit_lf_level(int64_t id, ktv_bytes_ro src_lf_lvl, int32_t x0, int32_t y0, int32_t w, int32_t h, int32_t slot);
void ktv_av1_mt_commit_tx_re(int64_t id, ktv_bytes_ro src_re_y, ktv_bytes_ro src_re_uv, int32_t tc, int32_t y0, int32_t y1, int32_t lf_uv);
void ktv_av1_mt_commit_actx_slice(int64_t id, int32_t tr, int32_t sbx, int32_t sub0, int32_t sub1, ktv_bytes_ro tx_y, ktv_bytes_ro tx_uv);
void ktv_av1_mt_commit_lf_sb(int64_t id, int64_t sb_idx, ktv_u16_ro filter_y, ktv_u16_ro filter_uv, ktv_u16_ro noskip_mask, int32_t c0, int32_t c1, int32_t c2, int32_t c3);
void ktv_av1_mt_commit_lr_sb(int64_t id, int64_t sb_idx, ktv_bytes_ro packed_108);
void ktv_av1_mt_pull_tmv_tile(int64_t id, ktv_u32_rw dst_mv, ktv_bytes_rw dst_ref, ktv_bytes_ro ref_slots, int32_t n_mfmvs, int32_t col0_8, int32_t col1_8, int32_t row0_8, int32_t row1_8);
void ktv_av1_mt_commit_tmv_rect(int64_t id, ktv_u32_ro src_mv, ktv_bytes_ro src_ref, int32_t col0_8, int32_t col1_8, int32_t row0_8, int32_t row1_8);
void ktv_av1_mt_lf_setup(int64_t id, int32_t iw4, int32_t ih4, int32_t lf_uv, int32_t sharpness, int32_t tiling_cols, int32_t tiling_rows, int32_t sb_shift, ktv_i32_ro col_start_sb, ktv_i32_ro row_start_sb);
void ktv_av1_mt_lf_v_worker_run(int64_t id);
void ktv_av1_mt_lf_h_worker_run(int64_t id);
void ktv_av1_mt_cdef_setup(int64_t id, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4, int32_t damping, int32_t src_is_pre_lr, ktv_i32_ro y_str, ktv_i32_ro uv_str);
void ktv_av1_mt_cdef_worker_run(int64_t id);
void ktv_av1_mt_lr_setup(int64_t id, int64_t dst_slot, int32_t w1, int32_t h, int32_t sr_sbh, int32_t rp, int32_t same_post_lf, int32_t ulog2_y, int32_t ulog2_uv, int32_t rtype_y, int32_t rtype_u, int32_t rtype_v);
void ktv_av1_mt_lr_worker_run(int64_t id, ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor, ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1);
void ktv_av1_mt_setup_frame_ro(int64_t id, ktv_i32_ro meta_i32, ktv_u16_ro in_cdf_u16, ktv_u16_rw out_cdf_u16, ktv_bytes_ro pkt, int32_t n_tiles);
int32_t ktv_av1_mt_next_tile(int64_t id);
void ktv_av1_mt_mark_tile_err(int64_t id);
int32_t ktv_av1_mt_has_tile_err(int64_t id);
int32_t ktv_av1_mt_has_out_cdf(int64_t id);
int32_t ktv_av1_mt_pull_meta(int64_t id, ktv_i32_rw dst_meta);
int32_t ktv_av1_mt_pull_in_cdf(int64_t id, ktv_u16_rw dst_cdf);
void ktv_av1_mt_commit_out_cdf(int64_t id, ktv_u16_ro src_cdf);
int32_t ktv_av1_mt_pull_tile_bytes(int64_t id, int64_t data_start, int64_t data_end, ktv_bytes_rw dst);
void ktv_av1_mt_mc_put_u8(
    int64_t id, int64_t ref_slot, int32_t pl, ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy, int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, ktv_bytes_rw emu);
void ktv_av1_mt_mc_prep_u8(
    int64_t id, int64_t ref_slot, int32_t pl, ktv_i16_rw tmp,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy, int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, ktv_bytes_rw emu);
void ktv_av1_mt_mc_put_u16(
    int64_t id, int64_t ref_slot, int32_t pl, ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy, int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, ktv_u16_rw emu, int32_t bd, int32_t max_px);
void ktv_av1_mt_mc_prep_u16(
    int64_t id, int64_t ref_slot, int32_t pl, ktv_i16_rw tmp,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy, int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off, ktv_i16_rw mid, ktv_u16_rw emu, int32_t bd, int32_t bias);
void ktv_av1_dc_add_u8(ktv_bytes_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff, int64_t w, int64_t h, int32_t shift, int32_t rect2);
void ktv_av1_dc_add_u16(ktv_u16_rw dst, int64_t dst_off, int64_t stride, ktv_i32_rw coeff, int64_t w, int64_t h, int32_t shift, int32_t rect2, int32_t bd);
void ktv_av1_cdef_frame_u8(
    ktv_bytes_rw y, ktv_bytes_rw u, ktv_bytes_rw v,
    ktv_bytes_ro pre_y, ktv_bytes_ro pre_u, ktv_bytes_ro pre_v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    ktv_i32_ro y_str, ktv_i32_ro uv_str, ktv_bytes_ro cdef_idx, ktv_u16_ro noskip, int32_t sb128w, int32_t sb128h);
void ktv_av1_cdef_frame_u16(
    ktv_u16_rw y, ktv_u16_rw u, ktv_u16_rw v,
    ktv_u16_ro pre_y, ktv_u16_ro pre_u, ktv_u16_ro pre_v,
    int64_t y_stride, int64_t uv_stride, int32_t pw, int32_t ph, int32_t iw4, int32_t ih4,
    int32_t ss_hor, int32_t ss_ver, int32_t has_uv, int32_t damping,
    ktv_i32_ro y_str, ktv_i32_ro uv_str, ktv_bytes_ro cdef_idx, ktv_u16_ro noskip, int32_t sb128w, int32_t sb128h, int32_t bd);
void ktv_av1_mt_pf_setup(
    int64_t id, int32_t n_threads, int32_t fused,
    int32_t do_lf, int32_t iw4, int32_t ih4, int32_t lf_uv, int32_t sharpness,
    int32_t tiling_cols, int32_t tiling_rows, int32_t sb_shift,
    ktv_i32_ro col_start_sb, ktv_i32_ro row_start_sb,
    int32_t do_cdef, int32_t pw, int32_t ph, int32_t damping, int32_t src_is_pre_lr,
    ktv_i32_ro y_str, ktv_i32_ro uv_str, int32_t snap_cdef_h, int32_t snap_cdef_ch,
    int32_t do_lr, int64_t lr_dst_slot, int32_t w1, int32_t h, int32_t sr_sbh, int32_t rp,
    int32_t same_post_lf, int32_t ulog2_y, int32_t ulog2_uv,
    int32_t rtype_y, int32_t rtype_u, int32_t rtype_v, int32_t snap_lr_h, int32_t snap_lr_ch);
void ktv_av1_mt_pf_barrier_wait(int64_t id, int32_t phase);
void ktv_av1_mt_pf_worker_run(
    int64_t id, ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1);
void ktv_av1_mt_dst_read_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_bytes_rw dst, int64_t dst_off, int64_t dst_stride);
void ktv_av1_mt_dst_write_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_bytes_ro src, int64_t src_off, int64_t src_stride);
void ktv_av1_mt_dst_read_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_u16_rw dst, int64_t dst_off, int64_t dst_stride);
void ktv_av1_mt_dst_write_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t w, int64_t h,
    int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_u16_ro src, int64_t src_off, int64_t src_stride);
void ktv_av1_emu_edge_u8(
    int64_t bw, int64_t bh, int64_t iw, int64_t ih, int64_t x, int64_t y,
    ktv_bytes_rw dst, int64_t dst_stride, ktv_bytes_ro ref_px, int64_t ref_off, int64_t ref_stride);
void ktv_av1_emu_edge_u16(
    int64_t bw, int64_t bh, int64_t iw, int64_t ih, int64_t x, int64_t y,
    ktv_u16_rw dst, int64_t dst_stride, ktv_u16_ro ref_px, int64_t ref_off, int64_t ref_stride, int32_t max_px);
void ktv_av1_pack_u16_le_plane(
    ktv_bytes_rw dst, int64_t dst_stride, ktv_u16_ro src, int64_t src_origin, int64_t src_stride, int64_t w, int64_t h);
void ktv_av1_mt_mc_put_dst_u8(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy,
    int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off,
    ktv_i16_rw mid, ktv_bytes_rw emu);
void ktv_av1_mt_mc_put_dst_u16(
    int64_t id, int64_t ref_slot, int32_t pl,
    int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    int64_t pw, int64_t ph, int64_t dx, int64_t dy,
    int64_t pre, int64_t post, int64_t hmx, int64_t hmy,
    int64_t w, int64_t h, int64_t fh_off, int64_t fv_off,
    ktv_i16_rw mid, ktv_u16_rw emu, int32_t bd, int32_t max_px);
void ktv_av1_mt_inv_txfm_add_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol);
void ktv_av1_mt_inv_txfm_add_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i32_rw coeff, ktv_i32_rw tmp,
    int64_t w, int64_t h, int32_t lw, int32_t lh, int32_t r1d, int32_t c1d,
    int32_t shift, int32_t rect2, int64_t lcol, int32_t bd);
void ktv_av1_mt_dc_add_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i32_rw coeff, int64_t w, int64_t h, int32_t shift, int32_t rect2);
void ktv_av1_mt_dc_add_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i32_rw coeff, int64_t w, int64_t h, int32_t shift, int32_t rect2, int32_t bd);
void ktv_av1_mt_comp_avg_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h);
void ktv_av1_mt_comp_w_avg_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt);
void ktv_av1_mt_comp_mask_dst_u8(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off);
void ktv_av1_mt_comp_avg_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t bd);
void ktv_av1_mt_comp_w_avg_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, int32_t wt, int32_t bd);
void ktv_av1_mt_comp_mask_dst_u16(
    int64_t id, int32_t pl, int64_t x, int64_t y, int64_t tx0, int64_t ty0, int64_t tx1, int64_t ty1,
    ktv_i16_ro t1, ktv_i16_ro t2, int64_t w, int64_t h, ktv_bytes_ro mask, int64_t mask_off, int32_t bd);
void ktv_av1_fm_init_job(
    int64_t id, int64_t gen, int32_t frame_h,
    int32_t primary_ref_ctx, int64_t primary_ref_gen,
    ktv_i32_ro ref_slots, ktv_i32_ro ref_ctxs, ktv_i64_ro ref_gens,
    int32_t n_tiles, int32_t tile_cols, int32_t sbh, int32_t ctx_upd_tile,
    int32_t has_lf, int32_t has_cdef, int32_t has_lr);
void ktv_av1_fm_enqueue_tiles(int64_t id, int64_t gen, ktv_i32_ro tile_order, int32_t n_tiles);
int32_t ktv_av1_fm_pop_task(ktv_i32_rw out4);
void ktv_av1_fm_signal_quit(void);
void ktv_av1_fm_reset_queue(void);
int32_t ktv_av1_fm_wait_cdf(int64_t id, int64_t gen, ktv_u16_rw dst_cdf);
void ktv_av1_fm_mark_cdf_ready(int64_t id, int64_t gen);
void ktv_av1_fm_mark_err(int64_t id, int64_t gen);
void ktv_av1_fm_retire_job(int64_t job_ctx_id, int64_t job_gen);
void ktv_av1_fm_sbrow_done(
    int64_t id, int64_t gen, int32_t sby,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1);
void ktv_av1_fm_tile_done(
    int64_t id, int64_t gen,
    ktv_bytes_rw tmp, ktv_u16_rw tmp16, ktv_u16_rw hor,
    ktv_i32_rw sumsq, ktv_i32_rw sum, ktv_i32_rw d0, ktv_i32_rw d1);
int32_t ktv_av1_fm_wait_or_pop(int64_t id, int64_t gen, ktv_i32_rw out4);
int32_t ktv_av1_fm_wait_job(int64_t id, int64_t gen);

static void test_checked_arithmetic_helpers(void) {
    int64_t out = 0;
    assert(ktv_add_i64_ok(10, 20, &out) && out == 30);
    assert(!ktv_add_i64_ok(INT64_MAX - 8, 9, &out));
    assert(!ktv_add_i64_ok(INT64_MIN + 4, -5, &out));
    assert(!ktv_sub_i64_ok(INT64_MIN, 1, &out));
    assert(!ktv_mul_i64_ok(INT64_MAX / 2 + 1, 2, &out));
    assert(ktv_plane_bounds_ok(100, 0, 10, 10, 10));
    assert(!ktv_plane_bounds_ok(100, INT64_MAX - 8, 10, 4, 4));
    assert(!ktv_plane_bounds_ok(100, 0, INT64_MAX, 4, 4));
    assert(!ktv_plane_bounds_ok(100, -1, 10, 4, 4));
    assert(!ktv_plane_bounds_ok(100, 0, 0, 4, 4));
    assert(!ktv_plane_bounds_ok(100, 0, -8, 4, 4));
    assert(!ktv_plane_bounds_ok(100, 0, 10, 0, 4));
    assert(!ktv_plane_bounds_ok(100, 0, 10, 4, 0));
}

static void test_common_simd_and_color(void) {
    uint8_t ybuf[256], ubuf[256], vbuf[256], dst[1024], tiny[1] = {0};
    uint16_t u16src[128], u16dst[128];
    int32_t i32buf[64];
    memset(ybuf, 128, sizeof(ybuf));
    memset(ubuf, 128, sizeof(ubuf));
    memset(vbuf, 128, sizeof(vbuf));
    for (int i = 0; i < 128; i++) u16src[i] = (uint16_t)(i * 3);

    // Valid non-aligned 13x7 frames
    ktv_bytes_ro yr = {ybuf, sizeof(ybuf)}, ur = {ubuf, sizeof(ubuf)}, vr = {vbuf, sizeof(vbuf)};
    ktv_bytes_rw dr = {dst, sizeof(dst)};
    assert(ktv_yuv420_to_rgba(yr, ur, vr, dr, 13, 7, 17, 11, 55, 16, 19077, 26149, 6419, 13320, 33050, 0) == 0);
    assert(ktv_yuv422_to_rgba(yr, ur, vr, dr, 13, 7, 17, 11, 55, 16, 19077, 26149, 6419, 13320, 33050, 1) == 0);
    assert(ktv_yuv444_to_rgba(yr, ur, vr, dr, 13, 7, 17, 15, 55, 16, 19077, 26149, 6419, 13320, 33050, 0) == 0);
    assert(ktv_yuv420p10_to_rgba(yr, ur, vr, dr, 13, 7, 28, 16, 55, 64, 19077, 26149, 6419, 13320, 33050, 0) == 0);
    assert(ktv_yuv422p10_to_rgba(yr, ur, vr, dr, 13, 7, 28, 16, 55, 64, 19077, 26149, 6419, 13320, 33050, 1) == 0);
    assert(ktv_yuv444p10_to_rgba(yr, ur, vr, dr, 13, 7, 28, 28, 55, 64, 19077, 26149, 6419, 13320, 33050, 0) == 0);
    assert(ktv_gray8_to_rgba(yr, dr, 13, 7, 17, 55, 16, 19077) == 0);
    assert(ktv_gray10_to_rgba(yr, dr, 13, 7, 28, 55, 64, 19077) == 0);
    assert(ktv_rgba8_to_bgra(yr, dr, 13, 7, 52, 56) != 0); // yr too small for 13*4*7
    ktv_bytes_ro rgba_src = {dst, sizeof(dst)};
    assert(ktv_rgba8_to_bgra(rgba_src, dr, 13, 7, 56, 56) == 0);
    assert(ktv_hdr10_to_rgba8(yr, ur, vr, dr, 13, 7, 28, 16, 55, 64, 19077, 26149, 6419, 13320, 33050, 16, 1, 0, 1, 0) == 0);
    assert(ktv_hdr10_to_rgba8(yr, (ktv_bytes_ro){NULL, 0}, (ktv_bytes_ro){NULL, 0}, dr, 13, 7, 17, 0, 55, 16, 19077, 0, 0, 0, 0, 18, 0, 3, 0, 1) == 0);

    ktv_pack_u16_to_u8_avx2(dr, (ktv_u16_ro){u16src, 37}, 37);
    assert(dst[0] == 0 && dst[36] == 108);
    ktv_zero_u8((ktv_bytes_rw){dst, 37});
    ktv_zero_u16((ktv_u16_rw){u16dst, 37});
    ktv_zero_i32((ktv_i32_rw){i32buf, 17});
    ktv_copy_u8((ktv_bytes_rw){dst, 37}, (ktv_bytes_ro){ybuf, 37});
    ktv_copy_u16((ktv_u16_rw){u16dst, 37}, (ktv_u16_ro){u16src, 37});

    int32_t cpus = ktv_cpu_count();
    assert(cpus >= 1 && cpus <= 64);

    // Runtime SIMD enable toggle parity and cached capability checks
    {
        const int32_t orig_en = ktv_simd_is_enabled();
        const int32_t orig_caps = ktv_simd_caps();
        assert(ktv_simd_active_caps() == orig_caps);

        uint8_t dst_on[1024], dst_off[1024];
        memset(dst_on, 0, sizeof(dst_on));
        memset(dst_off, 0, sizeof(dst_off));

        ktv_set_simd_enable(1);
        const int32_t caps_on = ktv_simd_caps();
        assert(ktv_simd_active_caps() == caps_on);
        assert(ktv_simd_is_enabled() == (caps_on != 0 ? 1 : 0));
        assert(ktv_yuv420_to_rgba(yr, ur, vr, (ktv_bytes_rw){dst_on, sizeof(dst_on)},
                                  13, 7, 17, 11, 55, 16, 19077, 26149, 6419, 13320, 33050, 0) == 0);
        uint8_t pack_on[64], pack_off[64];
        ktv_pack_u16_to_u8_avx2((ktv_bytes_rw){pack_on, 37}, (ktv_u16_ro){u16src, 37}, 37);

        uint16_t u10src[160];
        uint8_t u10_on[256], u10_off[256];
        for (int i = 0; i < 160; i++) u10src[i] = (uint16_t)(i * 313 + 7); // spans > 1023
        memset(u10_on, 0xAA, sizeof(u10_on));
        memset(u10_off, 0xAA, sizeof(u10_off));
        ktv_copy_u10_to_u8_le_rect((ktv_bytes_rw){u10_on, sizeof(u10_on)}, 76, (ktv_u16_ro){u10src, 160}, 5, 41, 37, 3);

        ktv_set_simd_enable(0);
        assert(ktv_simd_caps() == 0);
        assert(ktv_simd_active_caps() == 0);
        assert(ktv_simd_is_enabled() == 0);
        assert(ktv_yuv420_to_rgba(yr, ur, vr, (ktv_bytes_rw){dst_off, sizeof(dst_off)},
                                  13, 7, 17, 11, 55, 16, 19077, 26149, 6419, 13320, 33050, 0) == 0);
        assert(memcmp(dst_on, dst_off, 7 * 55) == 0);
        ktv_pack_u16_to_u8_avx2((ktv_bytes_rw){pack_off, 37}, (ktv_u16_ro){u16src, 37}, 37);
        assert(memcmp(pack_on, pack_off, 37) == 0);
        ktv_copy_u10_to_u8_le_rect((ktv_bytes_rw){u10_off, sizeof(u10_off)}, 76, (ktv_u16_ro){u10src, 160}, 5, 41, 37, 3);
        assert(memcmp(u10_on, u10_off, sizeof(u10_on)) == 0);
        assert(((uint32_t)u10_on[0] | ((uint32_t)u10_on[1] << 8)) == (uint32_t)(u10src[5] & 0x03FFu));

        ktv_set_simd_enable(orig_en);
        assert(ktv_simd_caps() == orig_caps);
        assert(ktv_simd_active_caps() == orig_caps);
        assert(ktv_simd_is_enabled() == orig_en);
    }

    // Adversarial inputs
    ktv_bytes_ro null_ro = {NULL, 4096}, zero_ro = {tiny, 0}, one_ro = {tiny, 1};
    ktv_bytes_rw null_rw = {NULL, 4096}, zero_rw = {tiny, 0}, one_rw = {tiny, 1};
    assert(ktv_yuv420_to_rgba(null_ro, ur, vr, dr, 8, 8, 8, 4, 32, 0, 0, 0, 0, 0, 0, 0) == -1);
    assert(ktv_yuv420_to_rgba(yr, ur, vr, null_rw, 8, 8, 8, 4, 32, 0, 0, 0, 0, 0, 0, 0) == -1);
    assert(ktv_yuv420_to_rgba(zero_ro, zero_ro, zero_ro, zero_rw, 0, 8, 8, 4, 32, 0, 0, 0, 0, 0, 0, 0) == -1);
    assert(ktv_yuv420_to_rgba(one_ro, one_ro, one_ro, one_rw, 8, 8, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0) == -1);
    assert(ktv_yuv420_to_rgba(yr, ur, vr, dr, 8, 8, INT64_MAX, 4, 32, 0, 0, 0, 0, 0, 0, 0) == -1);
    assert(ktv_yuv420_to_rgba(yr, ur, vr, dr, 8, 8, -16, 4, 32, 0, 0, 0, 0, 0, 0, 0) == -1);
    assert(ktv_rgba8_to_bgra(yr, dr, 8, 8, INT64_MAX, 32) == -1);
    assert(ktv_hdr10_to_rgba8(yr, ur, vr, dr, 8, 8, 8, 4, 32, 0, 0, 0, 0, 0, 0, 16, 0, 9, 0, 0) == -1);
    ktv_pack_u16_to_u8_avx2(null_rw, (ktv_u16_ro){u16src, 16}, 16);
    ktv_pack_u16_to_u8_avx2(dr, (ktv_u16_ro){NULL, 16}, 16);
    ktv_pack_u16_to_u8_avx2(dr, (ktv_u16_ro){u16src, 0}, -5);
    ktv_zero_u8(null_rw);
    ktv_zero_u8((ktv_bytes_rw){dst, -1});
    ktv_zero_u16((ktv_u16_rw){NULL, 10});
    ktv_zero_u16((ktv_u16_rw){u16dst, -1});
    ktv_zero_i32((ktv_i32_rw){NULL, 10});
    ktv_zero_i32((ktv_i32_rw){i32buf, -1});
    ktv_copy_u8(null_rw, yr);
    ktv_copy_u8(dr, (ktv_bytes_ro){ybuf, -1});
    ktv_copy_u16((ktv_u16_rw){NULL, 10}, (ktv_u16_ro){u16src, 10});
    ktv_copy_u16((ktv_u16_rw){u16dst, -1}, (ktv_u16_ro){u16src, 10});
    ktv_copy_u10_to_u8_le_rect(null_rw, 32, (ktv_u16_ro){u16src, 64}, 0, 16, 16, 2);
    ktv_copy_u10_to_u8_le_rect(dr, 32, (ktv_u16_ro){NULL, 64}, 0, 16, 16, 2);
    ktv_copy_u10_to_u8_le_rect(dr, 31, (ktv_u16_ro){u16src, 64}, 0, 16, 15, 2); // odd dst_stride
    ktv_copy_u10_to_u8_le_rect(dr, 30, (ktv_u16_ro){u16src, 64}, 0, 16, 16, 2); // dst_stride < w*2
    ktv_copy_u10_to_u8_le_rect(dr, 32, (ktv_u16_ro){u16src, 64}, -1, 16, 16, 2);
    ktv_copy_u10_to_u8_le_rect(dr, 32, (ktv_u16_ro){u16src, 64}, 0, 16, INT64_MAX, 2);
    ktv_copy_u10_to_u8_le_rect(dr, INT64_MAX, (ktv_u16_ro){u16src, 64}, 0, 16, 16, 2);
    ktv_copy_u10_to_u8_le_rect((ktv_bytes_rw){(uint8_t *)u16dst, sizeof(u16dst)}, 32, (ktv_u16_ro){u16dst, 64}, 0, 16, 16, 2); // overlap
}

static void test_vp8_kernels(void) {
    // 2x1 MB frame (32x16) with 16px border, 4 slots
    const int64_t y_str = 64, uv_str = 48;
    const int64_t y_slot = 48 * y_str, uv_slot = 40 * uv_str;
    const int64_t y_orig = 16 * y_str + 16, uv_orig = 16 * uv_str + 16;
    uint8_t buf_y[4 * 48 * 64], buf_u[4 * 40 * 48], buf_v[4 * 40 * 48];
    memset(buf_y, 128, sizeof(buf_y));
    memset(buf_u, 120, sizeof(buf_u));
    memset(buf_v, 136, sizeof(buf_v));
    int16_t coeffs[2 * 400];
    int32_t eobs[2 * 25];
    int32_t inter_info[2 * 4] = {0, 3, -5, 1, 0, -1, 2, 0};
    int32_t lf_params[2 * 4] = {12, 4, 2, 1, 8, 3, 1, 0};
    memset(coeffs, 0, sizeof(coeffs));
    memset(eobs, 0, sizeof(eobs));
    coeffs[0] = 16; coeffs[24 * 16] = 8; eobs[0] = 1; eobs[24] = 1;

    ktv_bytes_rw by = {buf_y, sizeof(buf_y)}, bu = {buf_u, sizeof(buf_u)}, bv = {buf_v, sizeof(buf_v)};
    ktv_bytes_ro ry = {buf_y, sizeof(buf_y)}, ru = {buf_u, sizeof(buf_u)}, rv = {buf_v, sizeof(buf_v)};
    ktv_i16_rw crw = {coeffs, 800};
    ktv_i16_ro cro = {coeffs, 800};
    ktv_i32_ro ero = {eobs, 50};

    ktv_vp8_inter_pred_block(by, y_orig, y_str, ry, y_orig, y_str, 32, 16, 0, 0, 3, -5, 16, 16, 0);
    ktv_vp8_inter_pred_block(by, y_orig, y_str, ry, y_orig, y_str, 32, 16, -8, 12, -12, 9, 8, 8, 1);
    ktv_vp8_inter_pred_block(by, y_orig, y_str, ry, y_orig, y_str, 32, 16, 0, 0, 0, 0, 4, 4, 0);
    int16_t wout[16] = {0};
    ktv_vp8_walsh4x4((ktv_i16_ro){coeffs + 24 * 16, 16}, (ktv_i16_rw){wout, 16});
    ktv_vp8_dc_only_add(by, y_orig, ry, y_orig, y_str, 16);
    ktv_vp8_idct_add(by, y_orig, ry, y_orig, y_str, cro);
    ktv_vp8_reconstruct_y2_blocks(by, y_orig, y_str, crw, 0, ero, 0);
    ktv_vp8_apply_uv_residuals(bu, bv, uv_orig, uv_str, cro, 0, ero, 0);
    for (int m = 0; m <= 3; m++) {
        ktv_vp8_predict_nxn(by, y_orig, y_str, 16, m);
        ktv_vp8_predict_nxn(bu, uv_orig, uv_str, 8, m);
    }
    ktv_vp8_reconstruct_inter_mb(
        by, ry, y_slot + y_orig, y_str, y_orig, 32, 16,
        bu, bv, ru, rv, uv_slot + uv_orig, uv_str, uv_orig, 16, 8,
        0, 0, 3, -5, 2, -2, 0, 1, crw, 0, ero, 0);
    ktv_vp8_reconstruct_inter_range(
        by, bu, bv, y_slot, uv_slot, 1, y_str, uv_str, 2, 1, 0, 0, 2, 0, 0,
        (ktv_i32_ro){inter_info, 8}, crw, ero);
    ktv_vp8_lf_mb_normal(by, y_orig, y_str, bu, bv, uv_orig, uv_str, 1, 1, 1, 12, 4, 2);
    ktv_vp8_lf_mb_simple(by, y_orig, y_str, 1, 1, 1, 12, 4);
    ktv_vp8_lf_row_normal(by, y_orig, y_str, bu, bv, uv_orig, uv_str, 0, 2, (ktv_i32_ro){lf_params, 8});
    ktv_vp8_lf_row_normal(by, y_orig, y_str, bu, bv, uv_orig, uv_str, 1, 2, (ktv_i32_ro){lf_params, 8});

    int32_t cpus = ktv_cpu_count();
    assert(cpus >= 1 && cpus <= 64);

    // Adversarial inputs
    uint8_t tiny[1] = {0};
    ktv_bytes_rw n_rw = {NULL, 4096}, z_rw = {tiny, 0}, o_rw = {tiny, 1};
    ktv_bytes_ro n_ro = {NULL, 4096}, z_ro = {tiny, 0};
    ktv_i16_rw n_i16w = {NULL, 800};
    ktv_i16_ro n_i16r = {NULL, 800};
    ktv_i32_ro n_i32r = {NULL, 50};

    ktv_vp8_inter_pred_block(n_rw, 0, 16, ry, y_orig, y_str, 16, 16, 0, 0, 0, 0, 16, 16, 0);
    ktv_vp8_inter_pred_block(by, -1, 16, ry, y_orig, y_str, 16, 16, 0, 0, 0, 0, 16, 16, 0);
    ktv_vp8_inter_pred_block(by, INT64_MAX - 8, 16, ry, y_orig, y_str, 16, 16, 0, 0, 0, 0, 16, 16, 0);
    ktv_vp8_inter_pred_block(by, y_orig, 0, ry, y_orig, y_str, 16, 16, 0, 0, 0, 0, 16, 16, 0);
    ktv_vp8_inter_pred_block(by, y_orig, -16, ry, y_orig, y_str, 16, 16, 0, 0, 0, 0, 16, 16, 0);
    ktv_vp8_inter_pred_block(by, y_orig, y_str, n_ro, 0, 16, 16, 16, 0, 0, 0, 0, 16, 16, 0);
    ktv_vp8_inter_pred_block(by, y_orig, y_str, ry, y_orig, y_str, 32, 16, INT64_MAX - 8, INT64_MIN, INT32_MIN, INT32_MAX, 16, 16, 0);
    ktv_vp8_inter_pred_block(by, y_orig, y_str, ry, y_orig, y_str, 32, 16, 0, 0, 0, 0, 0, 16, 0);
    ktv_vp8_inter_pred_block(by, y_orig, y_str, ry, y_orig, y_str, 32, 16, 0, 0, 0, 0, 16, 0, 0);

    ktv_vp8_walsh4x4(n_i16r, (ktv_i16_rw){wout, 16});
    ktv_vp8_walsh4x4(cro, n_i16w);
    ktv_vp8_walsh4x4((ktv_i16_ro){coeffs, 1}, (ktv_i16_rw){wout, 16});
    ktv_vp8_dc_only_add(n_rw, 0, ry, 0, 16, 0);
    ktv_vp8_dc_only_add(by, INT64_MAX - 8, ry, 0, 16, 0);
    ktv_vp8_dc_only_add(by, 0, ry, 0, 0, 0);
    ktv_vp8_idct_add(z_rw, 0, z_ro, 0, 4, cro);
    ktv_vp8_idct_add(by, 0, ry, 0, INT64_MAX, cro);
    ktv_vp8_reconstruct_y2_blocks(by, -1, y_str, crw, 0, ero, 0);
    ktv_vp8_reconstruct_y2_blocks(by, y_orig, y_str, n_i16w, 0, ero, 0);
    ktv_vp8_reconstruct_y2_blocks(by, y_orig, y_str, crw, INT64_MAX - 8, ero, 0);
    ktv_vp8_reconstruct_y2_blocks(by, y_orig, y_str, crw, 0, n_i32r, 0);
    ktv_vp8_apply_uv_residuals(bu, bv, INT64_MAX - 8, uv_str, cro, 0, ero, 0);
    ktv_vp8_apply_uv_residuals(o_rw, bv, 0, 8, cro, 0, ero, 0);
    ktv_vp8_lf_mb_normal(by, 0, y_str, bu, bv, 0, uv_str, 1, 1, 1, 12, 4, 2);
    ktv_vp8_lf_mb_normal(by, INT64_MAX - 8, y_str, bu, bv, uv_orig, uv_str, 1, 1, 1, 12, 4, 2);
    ktv_vp8_lf_mb_normal(by, y_orig, -16, bu, bv, uv_orig, uv_str, 1, 1, 1, 12, 4, 2);
    ktv_vp8_lf_mb_simple(by, 0, y_str, 1, 1, 1, 12, 4);
    ktv_vp8_lf_mb_simple(by, INT64_MAX - 8, y_str, 1, 1, 1, 12, 4);
    ktv_vp8_predict_nxn(by, 0, y_str, 16, 0);
    ktv_vp8_predict_nxn(by, y_orig, y_str, 16, 99);
    ktv_vp8_predict_nxn(by, y_orig, y_str, 7, 0);
    ktv_vp8_predict_nxn(by, INT64_MAX - 8, y_str, 16, 0);
    ktv_vp8_reconstruct_inter_mb(
        n_rw, ry, y_orig, y_str, y_orig, 32, 16, bu, bv, ru, rv, uv_orig, uv_str, uv_orig, 16, 8,
        0, 0, 0, 0, 0, 0, 0, 1, crw, 0, ero, 0);
    ktv_vp8_reconstruct_inter_mb(
        by, ry, y_orig, y_str, y_orig, 0, 0, bu, bv, ru, rv, uv_orig, uv_str, uv_orig, 16, 8,
        0, 0, 0, 0, 0, 0, 0, 1, crw, 0, ero, 0);
    ktv_vp8_reconstruct_inter_range(
        by, bu, bv, INT64_MAX, uv_slot, 1, y_str, uv_str, 2, 1, 0, 0, 2, 0, 0,
        (ktv_i32_ro){inter_info, 8}, crw, ero);
    ktv_vp8_reconstruct_inter_range(
        by, bu, bv, y_slot, uv_slot, 1, y_str, uv_str, 0, 0, 0, 0, 1, 0, 0,
        (ktv_i32_ro){inter_info, 8}, crw, ero);
    ktv_vp8_lf_row_normal(by, y_orig, y_str, bu, bv, uv_orig, uv_str, -1, 2, (ktv_i32_ro){lf_params, 8});
    ktv_vp8_lf_row_normal(by, INT64_MAX - 8, y_str, bu, bv, uv_orig, uv_str, 1, 2, (ktv_i32_ro){lf_params, 8});

    // ktv_vp8_copy_plane_rect: disjoint (small + NT AVX2), overlapping d0<=s0 and d0>s0, and adversarial
    static uint8_t cp_src[24 * 288], cp_dst[24 * 288], cp_ov[24 * 64], cp_ref[24 * 64];
    for (int i = 0; i < (int)sizeof(cp_src); i++) cp_src[i] = (uint8_t)((i * 13 + 7) & 0xFF);
    memset(cp_dst, 0xCC, sizeof(cp_dst));
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 260, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, 0, 260, 260, 20);
    assert(memcmp(cp_dst, cp_src, 260 * 20) == 0);
    memset(cp_dst, 0xDD, sizeof(cp_dst));
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 288, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, 3, 288, 259, 18);
    for (int r = 0; r < 18; r++) assert(memcmp(cp_dst + r * 288, cp_src + 3 + r * 288, 259) == 0);
    memset(cp_dst, 0xEE, sizeof(cp_dst));
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 31, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, 5, 37, 29, 7);
    for (int r = 0; r < 7; r++) assert(memcmp(cp_dst + r * 31, cp_src + 5 + r * 37, 29) == 0);
    // Overlap d0 <= s0 (shift up/left within same buffer)
    for (int i = 0; i < (int)sizeof(cp_ov); i++) cp_ov[i] = (uint8_t)(i & 0xFF);
    memcpy(cp_ref, cp_ov, sizeof(cp_ov));
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_ov, sizeof(cp_ov)}, 64, (ktv_bytes_ro){cp_ov, sizeof(cp_ov)}, 2 * 64 + 3, 64, 40, 10);
    for (int r = 0; r < 10; r++) assert(memcmp(cp_ov + r * 64, cp_ref + (r + 2) * 64 + 3, 40) == 0);
    // Overlap d0 > s0 (shift down/right within same buffer, same stride)
    for (int i = 0; i < (int)sizeof(cp_ov); i++) cp_ov[i] = (uint8_t)((i * 5 + 3) & 0xFF);
    memcpy(cp_ref, cp_ov, sizeof(cp_ov));
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_ov + 3 * 64 + 5, (int64_t)sizeof(cp_ov) - (3 * 64 + 5)}, 64,
        (ktv_bytes_ro){cp_ov, sizeof(cp_ov)}, 0, 64, 40, 10);
    for (int r = 0; r < 10; r++) assert(memcmp(cp_ov + (r + 3) * 64 + 5, cp_ref + r * 64, 40) == 0);
    // Adversarial ktv_vp8_copy_plane_rect
    ktv_vp8_copy_plane_rect(n_rw, 32, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, 0, 32, 16, 4);
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 32, n_ro, 0, 32, 16, 4);
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 0, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, 0, 32, 16, 4);
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 32, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, 0, -1, 16, 4);
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 32, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, -1, 32, 16, 4);
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 32, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, INT64_MAX - 8, 32, 16, 4);
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 32, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, 0, 32, INT64_MAX, 4);
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, 8}, 32, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, 0, 32, 16, 4);
    ktv_vp8_copy_plane_rect((ktv_bytes_rw){cp_dst, sizeof(cp_dst)}, 32, (ktv_bytes_ro){cp_src, sizeof(cp_src)}, 0, 32, 0, 4);
}

static void test_vp9_kernels(void) {
    const int64_t fw = 17, fh = 11, ys = 64, uvs = 32;
    const int64_t y_cap = 64 * 64, uv_cap = 32 * 32;
    uint16_t pool_y[2 * 4096], pool_u[2 * 1024], pool_v[2 * 1024];
    for (int i = 0; i < 2 * 4096; i++) pool_y[i] = 128;
    for (int i = 0; i < 2 * 1024; i++) { pool_u[i] = 128; pool_v[i] = 128; }
    uint8_t packed[64 * 64];
    int32_t inp[1024] = {0};
    inp[0] = 64;
    uint16_t above[65], left[64];
    for (int i = 0; i < 65; i++) above[i] = 100;
    for (int i = 0; i < 64; i++) left[i] = 100;
    int32_t fill_arr[17];
    int32_t y_strides[10], uv_strides[10];
    for (int i = 0; i < 10; i++) { y_strides[i] = ys; uv_strides[i] = uvs; }
    int32_t lim[64], mblim[64], hev[64];
    for (int i = 0; i < 64; i++) { lim[i] = 10; mblim[i] = 20; hev[i] = 2; }
    uint16_t masks[72];
    memset(masks, 0, sizeof(masks));
    masks[0] = 1; // trigger one 4x4 left edge

    ktv_u16_rw py = {pool_y, 2 * 4096}, pu = {pool_u, 2 * 1024}, pv = {pool_v, 2 * 1024};
    ktv_u16_ro ry = {pool_y, 2 * 4096};

    ktv_vp9_predict_inter_unscaled_u16(ry, ys, fw, fh, py, y_cap, ys, 0, 0, 0, 3, 5, 13, 7, 0, 8);
    ktv_vp9_predict_inter_unscaled_u16(ry, ys, fw, fh, py, y_cap, ys, -4, 9, 1, 0, 0, 8, 8, 1, 10);
    for (int tx = 0; tx <= 3; tx++) {
        int32_t n = 4 << tx;
        inp[0] = 32;
        ktv_vp9_inv_txfm_add_u16(py, y_cap, ys, (ktv_i32_ro){inp, n * n}, tx, 0, 0, 1, 8);
        inp[0] = 32; inp[1] = 12;
        ktv_vp9_inv_txfm_add_u16(py, y_cap, ys, (ktv_i32_ro){inp, n * n}, tx, 0, 0, 2, 10);
        inp[0] = 16; inp[1] = 8; inp[2] = -4;
        ktv_vp9_inv_txfm_add_u16(py, y_cap, ys, (ktv_i32_ro){inp, n * n}, tx, tx & 3, 0, n * n, 8);
    }
    ktv_vp9_inv_txfm_add_u16(py, y_cap, ys, (ktv_i32_ro){inp, 16}, 0, 0, 1, 1, 8);
    ktv_vp9_lf_edge_n_u16(py, y_cap + 8 * ys + 8, 1, ys, 16, 20, 10, 2, 8);
    ktv_vp9_lf_edge_n_u16(py, y_cap + 8 * ys + 8, ys, 1, 8, 20, 10, 2, 10);
    for (int m = 0; m <= 9; m++) {
        if (m == 0 || m == 1 || m == 2 || m == 9) {
            ktv_vp9_pred_intra_basic_u16(py, y_cap, ys, 16, (ktv_u16_ro){above, 65}, (ktv_u16_ro){left, 64}, m, 1, 1, 8);
        }
    }
    ktv_vp9_fill_i32((ktv_i32_rw){fill_arr, 17}, -1);
    assert(fill_arr[0] == -1 && fill_arr[16] == -1);
    ktv_vp9_pack_u16_to_u8_rect((ktv_bytes_rw){packed, 20}, 20, ry, y_cap, ys, fw, fh);

    ktv_vp9_lf_frame_u16(
        py, y_cap, ys, pu, pv, uv_cap, uvs, y_cap, uv_cap, 1, 1, 2, 1, 1, 8,
        (ktv_i32_ro){lim, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});
    ktv_vp9_build_inter_sb_unscaled(
        -1, 0, 1, y_cap, uv_cap, py, pu, pv, ys, uvs, ys, uvs, fw, fh, 1, 1,
        0, 0, 16, 16, -3, 5, 0, 0, 8);

    // MT context valid + invalid
    int64_t ctx = ktv_vp9_mt_alloc_ctx();
    assert(ctx >= 0);
    ktv_vp9_mt_begin_frame(ctx, py, pu, pv, y_cap, uv_cap, 1, (ktv_i32_ro){y_strides, 10}, (ktv_i32_ro){uv_strides, 10});
    ktv_vp9_mt_predict_inter_ref(ctx, 0, 0, fw, fh, py, y_cap, ys, 0, 0, 0, 4, 4, 8, 8, 0, 8);
    ktv_vp9_build_inter_sb_unscaled(ctx, 0, 1, y_cap, uv_cap, py, pu, pv, ys, uvs, ys, uvs, fw, fh, 1, 1, 0, 0, 8, 8, -7, 3, 0, 0, 8);
    ktv_vp9_mt_commit_tile_rect(ctx, 0, ry, ys, 0, 8, 8);
    ktv_vp9_mt_lf_setup(ctx, 1, 1, 2, 1, 1, 8, (ktv_i32_ro){lim, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});
    ktv_vp9_mt_lf_worker_run(ctx);
    ktv_vp9_mt_free_ctx(ctx);

    int32_t cpus = ktv_cpu_count();
    assert(cpus >= 1 && cpus <= 64);

    // Adversarial inputs
    ktv_u16_rw n_u16w = {NULL, 4096}, z_u16w = {pool_y, 0};
    ktv_u16_ro n_u16r = {NULL, 4096}, z_u16r = {pool_y, 0};
    ktv_vp9_predict_inter_unscaled_u16(n_u16r, ys, fw, fh, py, 0, ys, 0, 0, 0, 0, 0, 8, 8, 0, 8);
    ktv_vp9_predict_inter_unscaled_u16(ry, ys, fw, fh, py, INT64_MAX - 8, ys, 0, 0, 0, 0, 0, 8, 8, 0, 8);
    ktv_vp9_predict_inter_unscaled_u16(ry, ys, fw, fh, py, 0, ys, INT64_MAX - 8, INT64_MIN, 0, 0, 0, 8, 8, 0, 32);
    ktv_vp9_inv_txfm_add_u16(n_u16w, 0, ys, (ktv_i32_ro){inp, 16}, 0, 0, 0, 1, 8);
    ktv_vp9_inv_txfm_add_u16(py, 0, ys, (ktv_i32_ro){inp, 16}, -1, 0, 0, 1, 8);
    ktv_vp9_inv_txfm_add_u16(py, 0, ys, (ktv_i32_ro){inp, 16}, 4, 0, 0, 1, 8);
    ktv_vp9_inv_txfm_add_u16(py, 0, ys, (ktv_i32_ro){inp, 16}, 0, 9, 0, 1, 8);
    ktv_vp9_inv_txfm_add_u16(py, 0, ys, (ktv_i32_ro){inp, 16}, 0, 0, 0, 1, 32);
    ktv_vp9_inv_txfm_add_u16(py, INT64_MAX - 8, ys, (ktv_i32_ro){inp, 16}, 0, 0, 0, 1, 8);
    ktv_vp9_lf_edge_n_u16(n_u16w, 16, 1, ys, 8, 20, 10, 2, 8);
    ktv_vp9_lf_edge_n_u16(py, INT64_MAX - 8, 1, ys, 8, 20, 10, 2, 8);
    ktv_vp9_lf_edge_n_u16(py, 16, 0, -1, 8, 20, 10, 2, 8);
    ktv_vp9_lf_edge_n_u16(py, 16, 1, ys, 12, 20, 10, 2, 32);
    ktv_vp9_pred_intra_basic_u16(py, 0, ys, 0, (ktv_u16_ro){above, 65}, (ktv_u16_ro){left, 64}, 0, 1, 1, 8);
    ktv_vp9_pred_intra_basic_u16(py, 0, ys, 8, (ktv_u16_ro){above, 65}, (ktv_u16_ro){left, 64}, 99, 1, 1, 8);
    ktv_vp9_pred_intra_basic_u16(py, INT64_MAX - 8, ys, 8, (ktv_u16_ro){above, 65}, (ktv_u16_ro){left, 64}, 0, 1, 1, 32);
    ktv_vp9_fill_i32((ktv_i32_rw){NULL, 10}, 0);
    ktv_vp9_fill_i32((ktv_i32_rw){fill_arr, -1}, 0);
    ktv_vp9_pack_u16_to_u8_rect((ktv_bytes_rw){NULL, 100}, 10, ry, 0, 10, 8, 8);
    ktv_vp9_pack_u16_to_u8_rect((ktv_bytes_rw){packed, 100}, 0, z_u16r, INT64_MAX - 8, -1, 8, 8);
    ktv_vp9_lf_frame_u16(
        py, 0, ys, pu, pv, 0, uvs, y_cap, uv_cap, 1, 1, 2, 1, 1, 32,
        (ktv_i32_ro){NULL, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});
    ktv_vp9_lf_frame_u16(
        py, INT64_MAX - 8, ys, pu, pv, 0, uvs, y_cap, uv_cap, 1, 1, 2, 1, 1, 8,
        (ktv_i32_ro){lim, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});

    // Invalid MT ctx IDs & slots
    ktv_vp9_mt_free_ctx(-1);
    ktv_vp9_mt_free_ctx(9999);
    ktv_vp9_mt_begin_frame(-1, py, pu, pv, y_cap, uv_cap, 0, (ktv_i32_ro){y_strides, 10}, (ktv_i32_ro){uv_strides, 10});
    ktv_vp9_mt_begin_frame(9999, py, pu, pv, y_cap, uv_cap, 0, (ktv_i32_ro){y_strides, 10}, (ktv_i32_ro){uv_strides, 10});
    ktv_vp9_mt_begin_frame(ctx, py, pu, pv, y_cap, uv_cap, 0, (ktv_i32_ro){NULL, 10}, (ktv_i32_ro){uv_strides, 10});
    ktv_vp9_mt_predict_inter_ref(-1, 0, 0, fw, fh, py, 0, ys, 0, 0, 0, 0, 0, 8, 8, 0, 8);
    ktv_vp9_mt_predict_inter_ref(9999, 0, 0, fw, fh, py, 0, ys, 0, 0, 0, 0, 0, 8, 8, 0, 8);
    ktv_vp9_mt_predict_inter_ref(ctx, 0, -1, fw, fh, py, 0, ys, 0, 0, 0, 0, 0, 8, 8, 0, 8);
    ktv_vp9_mt_predict_inter_ref(ctx, 0, 99, fw, fh, py, 0, ys, 0, 0, 0, 0, 0, 8, 8, 0, 8);
    ktv_vp9_mt_commit_tile_rect(-1, 0, ry, ys, 0, 8, 8);
    ktv_vp9_mt_commit_tile_rect(9999, 0, ry, ys, 0, 8, 8);
    ktv_vp9_mt_lf_setup(-1, 1, 1, 2, 1, 1, 8, (ktv_i32_ro){lim, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});
    ktv_vp9_mt_lf_setup(9999, 1, 1, 2, 1, 1, 8, (ktv_i32_ro){lim, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});
    ktv_vp9_mt_lf_worker_run(-1);
    ktv_vp9_mt_lf_worker_run(9999);
    ktv_vp9_build_inter_sb_unscaled(-1, 99, 1, y_cap, uv_cap, py, pu, pv, ys, uvs, ys, uvs, fw, fh, 1, 1, 0, 0, 8, 8, 0, 0, 0, 0, 8);
    ktv_vp9_build_inter_sb_unscaled(-1, 0, 1, INT64_MAX, uv_cap, py, pu, pv, ys, uvs, ys, uvs, fw, fh, 1, 1, 0, 0, 8, 8, 0, 0, 0, 0, 8);

    // Wave B native u8 VP9 kernels + MT tile buffer transfer helpers
    uint8_t pool_y8[2 * 4096], pool_u8[2 * 1024], pool_v8[2 * 1024];
    memset(pool_y8, 128, sizeof(pool_y8));
    memset(pool_u8, 128, sizeof(pool_u8));
    memset(pool_v8, 128, sizeof(pool_v8));
    uint8_t above8[65], left8[64];
    memset(above8, 100, sizeof(above8));
    memset(left8, 100, sizeof(left8));
    ktv_bytes_rw py8 = {pool_y8, sizeof(pool_y8)}, pu8 = {pool_u8, sizeof(pool_u8)}, pv8 = {pool_v8, sizeof(pool_v8)};
    ktv_bytes_ro ry8 = {pool_y8, sizeof(pool_y8)};

    ktv_vp9_predict_inter_unscaled_u8(ry8, ys, fw, fh, py8, y_cap, ys, 0, 0, 0, 3, 5, 13, 7, 0);
    ktv_vp9_predict_inter_unscaled_u8(ry8, ys, fw, fh, py8, y_cap, ys, -4, 9, 1, 0, 0, 8, 8, 1);
    ktv_vp9_predict_inter_unscaled_u8(ry8, ys, fw, fh, py8, y_cap, ys, 0, 0, 0, 4, 0, 16, 16, 0);
    ktv_vp9_predict_inter_unscaled_u8(ry8, ys, fw, fh, py8, y_cap, ys, 0, 0, 0, 0, 4, 16, 16, 1);
    for (int tx = 0; tx <= 3; tx++) {
        int32_t n = 4 << tx;
        inp[0] = 32;
        ktv_vp9_inv_txfm_add_u8(py8, y_cap, ys, (ktv_i32_ro){inp, n * n}, tx, 0, 0, 1);
        inp[0] = 16; inp[1] = 8; inp[2] = -4;
        ktv_vp9_inv_txfm_add_u8(py8, y_cap, ys, (ktv_i32_ro){inp, n * n}, tx, tx & 3, 0, n * n);
    }
    ktv_vp9_inv_txfm_add_u8(py8, y_cap, ys, (ktv_i32_ro){inp, 16}, 0, 0, 1, 1);
    ktv_vp9_lf_edge_n_u8(py8, y_cap + 8 * ys + 8, 1, ys, 16, 20, 10, 2);
    ktv_vp9_lf_edge_n_u8(py8, y_cap + 8 * ys + 8, ys, 1, 8, 20, 10, 2);
    ktv_vp9_lf_edge_n_u8(py8, y_cap + 8 * ys + 8, 1, ys, 4, 20, 10, 2);
    for (int m = 0; m <= 9; m++) {
        if (m == 0 || m == 1 || m == 2 || m == 9) {
            ktv_vp9_pred_intra_basic_u8(py8, y_cap, ys, 16, (ktv_bytes_ro){above8, 65}, (ktv_bytes_ro){left8, 64}, m, 1, 1);
        }
    }
    ktv_vp9_lf_frame_u8(
        py8, y_cap, ys, pu8, pv8, uv_cap, uvs, y_cap, uv_cap, 1, 1, 2, 1, 1,
        (ktv_i32_ro){lim, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});
    ktv_vp9_build_inter_sb_unscaled_u8(
        -1, 0, 1, y_cap, uv_cap, py8, pu8, pv8, ys, uvs, ys, uvs, fw, fh, 1, 1,
        0, 0, 16, 16, -3, 5, 0, 0);

    uint8_t full_coef[64], prev_seg[64], cur_seg[64], pool_mv_ref[4 * 64], dst_coef[64];
    uint32_t pool_mv0[4 * 64] = {0}, pool_mv1[4 * 64] = {0};
    int32_t mi_grid[64] = {0};
    memset(full_coef, 7, sizeof(full_coef));
    memset(prev_seg, 1, sizeof(prev_seg));
    memset(cur_seg, 2, sizeof(cur_seg));
    memset(pool_mv_ref, 1, sizeof(pool_mv_ref));
    int64_t ctx8 = ktv_vp9_mt_alloc_ctx();
    assert(ctx8 >= 0);
    ktv_vp9_mt_begin_frame_u8(ctx8, py8, pu8, pv8, y_cap, uv_cap, 1, (ktv_i32_ro){y_strides, 10}, (ktv_i32_ro){uv_strides, 10});
    ktv_vp9_mt_setup_tile_bufs(
        ctx8, (ktv_bytes_ro){full_coef, 64}, (ktv_bytes_ro){prev_seg, 64}, (ktv_bytes_rw){cur_seg, 64},
        (ktv_u32_rw){pool_mv0, 4 * 64}, (ktv_u32_rw){pool_mv1, 4 * 64}, (ktv_bytes_rw){pool_mv_ref, 4 * 64},
        (ktv_i32_rw){mi_grid, 64}, (ktv_u16_rw){masks, 72}, 64, 8, 8);
    ktv_vp9_mt_pull_full_coef(ctx8, (ktv_bytes_rw){dst_coef, 64});
    ktv_vp9_mt_init_tile_cols(ctx8, (ktv_i32_rw){mi_grid, 64}, (ktv_bytes_rw){cur_seg, 64}, (ktv_bytes_rw){prev_seg, 64}, 0, 4, 8, 8, 1, 1);
    ktv_vp9_mt_commit_seg_u8(ctx8, (ktv_bytes_ro){cur_seg, 64}, 0, 4, 8, 8);
    ktv_vp9_mt_pull_mv_cols(ctx8, (ktv_u32_rw){pool_mv0, 4 * 64}, (ktv_u32_rw){pool_mv1, 4 * 64}, (ktv_bytes_rw){pool_mv_ref, 4 * 64}, 0, 0, 4, 8, 8);
    ktv_vp9_mt_commit_mv_cols(ctx8, (ktv_u32_ro){pool_mv0, 64}, (ktv_u32_ro){pool_mv1, 64}, (ktv_bytes_ro){pool_mv_ref, 64}, 0, 4, 8, 8);
    ktv_vp9_mt_commit_mi_grid(ctx8, (ktv_i32_ro){mi_grid, 64}, 0, 4, 8, 8);
    ktv_vp9_mt_commit_lf_masks(ctx8, 0, 1, 1, 1, (ktv_u16_ro){masks, 72});
    ktv_vp9_mt_predict_inter_ref_u8(ctx8, 0, 0, fw, fh, py8, y_cap, ys, 0, 0, 0, 4, 4, 8, 8, 0);
    ktv_vp9_build_inter_sb_unscaled_u8(ctx8, 0, 1, y_cap, uv_cap, py8, pu8, pv8, ys, uvs, ys, uvs, fw, fh, 1, 1, 0, 0, 8, 8, -7, 3, 0, 0);
    ktv_vp9_mt_commit_tile_rect_u8(ctx8, 0, ry8, ys, 0, 8, 8);
    ktv_vp9_mt_lf_setup(ctx8, 1, 1, 2, 1, 1, 8, (ktv_i32_ro){lim, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});
    ktv_vp9_mt_lf_worker_run(ctx8);

    // Wave D VP9 u16->u8 LE copy + MT tile dispatch kernels
    uint8_t le_dst[64 * 64];
    ktv_vp9_copy_u16_to_u8_le_rect((ktv_bytes_rw){le_dst, sizeof(le_dst)}, 40, ry, y_cap, ys, fw, fh);
    uint8_t vp9_tile_pkt[32];
    for (int i = 0; i < 32; i++) vp9_tile_pkt[i] = (uint8_t)(i + 1);
    int64_t tstarts[2] = {0, 12}, tends[2] = {12, 32};
    uint8_t vp9_tile_out[32];
    ktv_vp9_mt_set_tiles(ctx8, (ktv_bytes_ro){vp9_tile_pkt, 32}, (ktv_i64_ro){tstarts, 2}, (ktv_i64_ro){tends, 2}, 2);
    int32_t tc0 = ktv_vp9_mt_claim_tile(ctx8);
    int32_t tc1 = ktv_vp9_mt_claim_tile(ctx8);
    int32_t tc2 = ktv_vp9_mt_claim_tile(ctx8);
    assert(tc0 == 1 && tc1 == 0 && tc2 == -1); // LPT: tile 1 (20B) before tile 0 (12B)
    assert(ktv_vp9_mt_tile_len(ctx8, 0) == 12);
    assert(ktv_vp9_mt_tile_len(ctx8, 1) == 20);
    assert(ktv_vp9_mt_pull_tile_bytes(ctx8, 0, (ktv_bytes_rw){vp9_tile_out, 32}) == 12);
    assert(vp9_tile_out[0] == 1 && vp9_tile_out[11] == 12);

    ktv_vp9_mt_fused_setup(ctx8, 1, 1);
    assert(ktv_vp9_mt_tile_barrier(ctx8, 1) == 1);
    ktv_vp9_mt_fused_setup(ctx8, 0, 1);
    assert(ktv_vp9_mt_tile_barrier(ctx8, 0) == 0);

    ktv_vp9_mt_free_ctx(ctx8);

    ktv_vp9_mt_fused_setup(-1, 2, 1);
    ktv_vp9_mt_fused_setup(9999, 2, 1);
    assert(ktv_vp9_mt_tile_barrier(-1, 1) == 0);
    assert(ktv_vp9_mt_tile_barrier(9999, 1) == 0);
    assert(ktv_vp9_mt_tile_barrier(ctx8, 1) == 0);

    // Adversarial Wave D VP9 calls
    ktv_vp9_copy_u16_to_u8_le_rect((ktv_bytes_rw){NULL, 100}, 40, ry, 0, ys, 8, 8);
    ktv_vp9_copy_u16_to_u8_le_rect((ktv_bytes_rw){le_dst, sizeof(le_dst)}, 4, ry, 0, ys, 8, 8);
    ktv_vp9_copy_u16_to_u8_le_rect((ktv_bytes_rw){le_dst, sizeof(le_dst)}, 40, ry, INT64_MAX - 8, ys, 8, 8);
    ktv_vp9_copy_u16_to_u8_le_rect((ktv_bytes_rw){le_dst, sizeof(le_dst)}, 40, ry, 0, ys, 0, 8);
    ktv_vp9_copy_u16_to_u8_le_rect((ktv_bytes_rw){le_dst, sizeof(le_dst)}, 40, ry, 0, ys, INT64_MAX, 1);
    ktv_vp9_mt_set_tiles(-1, (ktv_bytes_ro){vp9_tile_pkt, 32}, (ktv_i64_ro){tstarts, 2}, (ktv_i64_ro){tends, 2}, 2);
    ktv_vp9_mt_set_tiles(ctx8, (ktv_bytes_ro){NULL, 32}, (ktv_i64_ro){tstarts, 2}, (ktv_i64_ro){tends, 2}, 2);
    ktv_vp9_mt_set_tiles(ctx8, (ktv_bytes_ro){vp9_tile_pkt, 32}, (ktv_i64_ro){tstarts, 1}, (ktv_i64_ro){tends, 2}, 2);
    ktv_vp9_mt_set_tiles(ctx8, (ktv_bytes_ro){vp9_tile_pkt, 32}, (ktv_i64_ro){tstarts, 2}, (ktv_i64_ro){tends, 2}, 99);
    assert(ktv_vp9_mt_claim_tile(-1) == -1);
    assert(ktv_vp9_mt_claim_tile(ctx8) == -1);
    assert(ktv_vp9_mt_tile_len(-1, 0) == -1);
    assert(ktv_vp9_mt_tile_len(ctx8, 0) == -1);
    assert(ktv_vp9_mt_pull_tile_bytes(-1, 0, (ktv_bytes_rw){vp9_tile_out, 32}) == -1);
    assert(ktv_vp9_mt_pull_tile_bytes(ctx8, 0, (ktv_bytes_rw){NULL, 32}) == -1);

    // Adversarial Wave B u8 & MT tile buffer calls
    ktv_bytes_rw n_u8w = {NULL, 4096};
    ktv_bytes_ro n_u8r = {NULL, 4096};
    ktv_vp9_predict_inter_unscaled_u8(n_u8r, ys, fw, fh, py8, 0, ys, 0, 0, 0, 0, 0, 8, 8, 0);
    ktv_vp9_predict_inter_unscaled_u8(ry8, ys, fw, fh, py8, INT64_MAX - 8, ys, 0, 0, 0, 0, 0, 8, 8, 0);
    ktv_vp9_predict_inter_unscaled_u8(ry8, ys, fw, fh, py8, 0, ys, 0, 0, 0, 0, 0, 99, 8, 0);
    ktv_vp9_pred_intra_basic_u8(n_u8w, 0, ys, 8, (ktv_bytes_ro){above8, 65}, (ktv_bytes_ro){left8, 64}, 0, 1, 1);
    ktv_vp9_pred_intra_basic_u8(py8, INT64_MAX - 8, ys, 8, (ktv_bytes_ro){above8, 65}, (ktv_bytes_ro){left8, 64}, 99, 1, 1);
    ktv_vp9_inv_txfm_add_u8(n_u8w, 0, ys, (ktv_i32_ro){inp, 16}, 0, 0, 0, 1);
    ktv_vp9_inv_txfm_add_u8(py8, INT64_MAX - 8, ys, (ktv_i32_ro){inp, 16}, 0, 0, 0, 1);
    ktv_vp9_inv_txfm_add_u8(py8, 0, ys, (ktv_i32_ro){inp, 16}, 4, 0, 0, 1);
    ktv_vp9_lf_edge_n_u8(n_u8w, 16, 1, ys, 8, 20, 10, 2);
    ktv_vp9_lf_edge_n_u8(py8, 2, 1, ys, 8, 20, 10, 2);
    ktv_vp9_lf_edge_n_u8(py8, INT64_MAX - 8, 1, ys, 8, 20, 10, 2);
    ktv_vp9_lf_frame_u8(n_u8w, 0, ys, pu8, pv8, 0, uvs, y_cap, uv_cap, 1, 1, 2, 1, 1,
        (ktv_i32_ro){lim, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});
    ktv_vp9_lf_frame_u8(py8, INT64_MAX - 8, ys, pu8, pv8, 0, uvs, y_cap, uv_cap, 1, 1, 2, 1, 1,
        (ktv_i32_ro){lim, 64}, (ktv_i32_ro){mblim, 64}, (ktv_i32_ro){hev, 64}, (ktv_u16_ro){masks, 72});
    ktv_vp9_mt_begin_frame_u8(-1, py8, pu8, pv8, y_cap, uv_cap, 0, (ktv_i32_ro){y_strides, 10}, (ktv_i32_ro){uv_strides, 10});
    ktv_vp9_mt_begin_frame_u8(9999, py8, pu8, pv8, y_cap, uv_cap, 0, (ktv_i32_ro){y_strides, 10}, (ktv_i32_ro){uv_strides, 10});
    ktv_vp9_mt_predict_inter_ref_u8(-1, 0, 0, fw, fh, py8, 0, ys, 0, 0, 0, 0, 0, 8, 8, 0);
    ktv_vp9_mt_predict_inter_ref_u8(ctx8, 0, 99, fw, fh, py8, 0, ys, 0, 0, 0, 0, 0, 8, 8, 0);
    ktv_vp9_mt_commit_tile_rect_u8(-1, 0, ry8, ys, 0, 8, 8);
    ktv_vp9_mt_commit_tile_rect_u8(9999, 0, ry8, ys, 0, 8, 8);
    ktv_vp9_build_inter_sb_unscaled_u8(-1, 99, 1, y_cap, uv_cap, py8, pu8, pv8, ys, uvs, ys, uvs, fw, fh, 1, 1, 0, 0, 8, 8, 0, 0, 0, 0);
    ktv_vp9_mt_setup_tile_bufs(-1, n_u8r, n_u8r, n_u8w, (ktv_u32_rw){NULL, 0}, (ktv_u32_rw){NULL, 0}, n_u8w, (ktv_i32_rw){NULL, 0}, (ktv_u16_rw){NULL, 0}, 64, 8, 8);
    ktv_vp9_mt_pull_full_coef(-1, n_u8w);
    ktv_vp9_mt_init_tile_cols(-1, (ktv_i32_rw){NULL, 0}, n_u8w, n_u8w, 0, 4, 8, 8, 1, 1);
    ktv_vp9_mt_commit_seg_u8(-1, n_u8r, 0, 4, 8, 8);
    ktv_vp9_mt_pull_mv_cols(-1, (ktv_u32_rw){NULL, 0}, (ktv_u32_rw){NULL, 0}, n_u8w, 0, 0, 4, 8, 8);
    ktv_vp9_mt_commit_mv_cols(-1, (ktv_u32_ro){NULL, 0}, (ktv_u32_ro){NULL, 0}, n_u8r, 0, 4, 8, 8);
    ktv_vp9_mt_commit_mi_grid(-1, (ktv_i32_ro){NULL, 0}, 0, 4, 8, 8);
    ktv_vp9_mt_commit_lf_masks(-1, 0, 1, 1, 1, (ktv_u16_ro){NULL, 0});

    // 8 new VP9 MT zero-copy tile + parallel export kernels (valid + adversarial)
    enum { VT_W = 256, VT_H = 64, VT_CW = 128, VT_CH = 32, VT_YS = 288, VT_UVS = 160, VT_YCAP = 64 * 288, VT_UVCAP = 32 * 160 };
    static uint8_t vt_py8[2 * VT_YCAP], vt_pu8[2 * VT_UVCAP], vt_pv8[2 * VT_UVCAP];
    static uint16_t vt_py16[2 * VT_YCAP], vt_pu16[2 * VT_UVCAP], vt_pv16[2 * VT_UVCAP];
    static uint8_t vt_ey[VT_H * VT_YS], vt_eu[VT_CH * VT_UVS], vt_ev[VT_CH * VT_UVS];
    static uint8_t vt_ey16[VT_H * VT_YS * 2], vt_eu16[VT_CH * VT_UVS * 2], vt_ev16[VT_CH * VT_UVS * 2];
    static uint8_t vt_fc[256], vt_ps[256], vt_cs[256], vt_mvref[4 * 256];
    static uint32_t vt_mv0[4 * 256], vt_mv1[4 * 256];
    static int32_t vt_mig[256];
    static uint16_t vt_masks[128];
    for (int i = 0; i < 2 * VT_YCAP; i++) {
        vt_py8[i] = (uint8_t)((i * 7 + 11) & 0xFF);
        vt_py16[i] = (uint16_t)((i * 13 + 3) & 0x3FF);
    }
    for (int i = 0; i < 2 * VT_UVCAP; i++) {
        vt_pu8[i] = (uint8_t)((i * 5 + 3) & 0xFF);
        vt_pv8[i] = (uint8_t)((i * 11 + 19) & 0xFF);
        vt_pu16[i] = (uint16_t)((i * 3 + 7) & 0x3FF);
        vt_pv16[i] = (uint16_t)((i * 9 + 1) & 0x3FF);
    }
    int32_t vt_ys[10], vt_uvs[10];
    for (int i = 0; i < 10; i++) { vt_ys[i] = VT_YS; vt_uvs[i] = VT_UVS; }
    int64_t vt_ts[2] = {0, 16}, vt_te[2] = {16, 32};

    ktv_bytes_rw vpy8 = {vt_py8, sizeof(vt_py8)}, vpu8 = {vt_pu8, sizeof(vt_pu8)}, vpv8 = {vt_pv8, sizeof(vt_pv8)};
    ktv_u16_rw vpy16 = {vt_py16, 2 * VT_YCAP}, vpu16 = {vt_pu16, 2 * VT_UVCAP}, vpv16 = {vt_pv16, 2 * VT_UVCAP};
    ktv_bytes_rw vey = {vt_ey, sizeof(vt_ey)}, veu = {vt_eu, sizeof(vt_eu)}, vev = {vt_ev, sizeof(vt_ev)};
    ktv_bytes_rw vey16 = {vt_ey16, sizeof(vt_ey16)}, veu16 = {vt_eu16, sizeof(vt_eu16)}, vev16 = {vt_ev16, sizeof(vt_ev16)};

    int64_t vctx = ktv_vp9_mt_alloc_ctx();
    assert(vctx >= 0);
    // Setup 2 tile cols across mi_cols=32 (tc0: x=[0,128), tc1: x=[128,256)), mi_rows=8 (fh=64)
    ktv_vp9_mt_begin_frame_u8(vctx, vpy8, vpu8, vpv8, VT_YCAP, VT_UVCAP, 1, (ktv_i32_ro){vt_ys, 10}, (ktv_i32_ro){vt_uvs, 10});
    ktv_vp9_mt_setup_tile_bufs(vctx, (ktv_bytes_ro){vt_fc, 256}, (ktv_bytes_ro){vt_ps, 256}, (ktv_bytes_rw){vt_cs, 256},
        (ktv_u32_rw){vt_mv0, 4 * 256}, (ktv_u32_rw){vt_mv1, 4 * 256}, (ktv_bytes_rw){vt_mvref, 4 * 256},
        (ktv_i32_rw){vt_mig, 256}, (ktv_u16_rw){vt_masks, 128}, 256, 8, 32);
    ktv_vp9_mt_set_tiles(vctx, (ktv_bytes_ro){vp9_tile_pkt, 32}, (ktv_i64_ro){vt_ts, 2}, (ktv_i64_ro){vt_te, 2}, 2);

    // Parallel export u8 NT path + byte-exact verification
    memset(vt_ey, 0xAA, sizeof(vt_ey));
    memset(vt_eu, 0xBB, sizeof(vt_eu));
    memset(vt_ev, 0xCC, sizeof(vt_ev));
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, VT_W, VT_H, VT_CW, VT_CH, vey, veu, vev, VT_YS, VT_UVS) == 1);
    ktv_vp9_mt_export_worker_run(vctx);
    for (int r = 0; r < VT_H; r++) assert(memcmp(vt_ey + r * VT_YS, vt_py8 + VT_YCAP + r * VT_YS, VT_W) == 0);
    for (int r = 0; r < VT_CH; r++) {
        assert(memcmp(vt_eu + r * VT_UVS, vt_pu8 + VT_UVCAP + r * VT_UVS, VT_CW) == 0);
        assert(memcmp(vt_ev + r * VT_UVS, vt_pv8 + VT_UVCAP + r * VT_UVS, VT_CW) == 0);
    }

    // u8 zero-copy MT tile inv_txfm, pred_intra, copy_intra_border
    int32_t vt_inp[1024] = {0};
    vt_inp[0] = 64;
    uint8_t vt_blk8[16 * 16], vt_rd8[16 * 16], vt_ab8[65], vt_lf8[32];
    for (int i = 0; i < (int)sizeof(vt_blk8); i++) vt_blk8[i] = (uint8_t)(i + 10);
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 0, 0, 0, 0, 0, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1);
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 1, 1, 1, 1, 64, 0, (ktv_i32_ro){vt_inp, 64}, 1, 1, 0, 2);
    ktv_vp9_mt_pred_intra_basic_u8(vctx, 0, 0, 0, 0, 8, 8, 8, 0, 1, 1);
    ktv_vp9_mt_pred_intra_basic_u8(vctx, 1, 0, 0, 0, 128, 8, 16, 1, 1, 1);
    ktv_vp9_mt_copy_intra_border_u8(vctx, 1, 0, 0, 0, 128, 8, 8, 8, 0, 3, 0,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){vt_blk8, sizeof(vt_blk8)});
    assert(vt_lf8[0] == 129 && vt_ab8[0] == 129); // clamped at tc1 left edge x=tx0=128
    ktv_vp9_mt_copy_intra_border_u8(vctx, 1, 0, 0, 0, 128, 0, 16, 16, 0, 0, 1,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){vt_blk8, sizeof(vt_blk8)});
    memset(vt_rd8, 0, sizeof(vt_rd8));
    ktv_vp9_mt_copy_intra_border_u8(vctx, 1, 0, 0, 0, 128, 0, 16, 16, 0, 0, 2,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){vt_rd8, sizeof(vt_rd8)});
    assert(memcmp(vt_blk8, vt_rd8, sizeof(vt_blk8)) == 0);
    // Overlapping blk inside dst exercises memmove fallback in dir=1 and dir=2
    ktv_bytes_rw ov_blk8 = {vt_py8 + VT_YCAP + 128, 16 * 16};
    ktv_vp9_mt_copy_intra_border_u8(vctx, 1, 0, 0, 0, 128, 0, 16, 16, 0, 0, 1,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, ov_blk8);
    ktv_vp9_mt_copy_intra_border_u8(vctx, 1, 0, 0, 0, 128, 0, 16, 16, 0, 0, 2,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, ov_blk8);

    // Adversarial u8 export (cur_slot mismatch, alias with dst_y8/u8/v8, bad dims/bounds)
    assert(ktv_vp9_mt_export_setup(vctx, 0, 8, VT_W, VT_H, VT_CW, VT_CH, vey, veu, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, -1, 8, VT_W, VT_H, VT_CW, VT_CH, vey, veu, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 10, 8, VT_W, VT_H, VT_CW, VT_CH, vey, veu, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 7, VT_W, VT_H, VT_CW, VT_CH, vey, veu, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, 0, VT_H, VT_CW, VT_CH, vey, veu, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, INT64_MAX, VT_H, VT_CW, VT_CH, vey, veu, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, VT_W, VT_H, VT_CW, VT_CH, n_u8w, veu, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, VT_W, VT_H, VT_CW, VT_CH, (ktv_bytes_rw){vt_ey, 16}, veu, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, VT_W, VT_H, VT_CW, VT_CH, (ktv_bytes_rw){vt_py8 + VT_YCAP, VT_YCAP}, veu, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, VT_W, VT_H, VT_CW, VT_CH, vey, (ktv_bytes_rw){vt_pu8 + VT_UVCAP, VT_UVCAP}, vev, VT_YS, VT_UVS) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, VT_W, VT_H, VT_CW, VT_CH, vey, veu, (ktv_bytes_rw){vt_pv8 + VT_UVCAP, VT_UVCAP}, VT_YS, VT_UVS) == 0);
    // Cross-plane alias (dst_y aliasing src_u) must also be rejected
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, VT_W, VT_H, VT_CW, VT_CH, (ktv_bytes_rw){vt_pu8 + VT_UVCAP, VT_YCAP}, veu, vev, VT_YS, VT_UVS) == 0);
    // Worker run after rejected export_setup must be a no-op (fused_do_exp cleared to 0)
    ktv_vp9_mt_export_worker_run(vctx);

    // Adversarial u8 tile-bound violations (must not modify adjacent tile column)
    uint8_t tc0_edge_before = vt_py8[VT_YCAP + 127];
    uint8_t tc1_edge_before = vt_py8[VT_YCAP + 128];
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 0, 0, 0, 0, 126, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1); // crosses tx1=128
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 1, 0, 0, 0, 127, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1); // x < tx0=128
    ktv_vp9_mt_inv_txfm_add_u8(vctx, -1, 0, 0, 0, 0, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1);
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 2, 0, 0, 0, 0, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1);
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 0, 0, 0, 0, 0, 0, (ktv_i32_ro){NULL, 16}, 0, 0, 0, 1);
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 0, 0, 0, 0, 0, 0, (ktv_i32_ro){vt_inp, 4}, 0, 0, 0, 1);
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 0, 0, 0, 0, 0, 0, (ktv_i32_ro){vt_inp, 16}, 4, 0, 0, 1);
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 0, 0, 0, 0, INT64_MAX - 8, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1);
    ktv_vp9_mt_pred_intra_basic_u8(vctx, 0, 0, 0, 0, 124, 0, 8, 0, 1, 1); // crosses tx1=128
    ktv_vp9_mt_pred_intra_basic_u8(vctx, 1, 0, 0, 0, 120, 0, 16, 0, 1, 1); // x < tx0=128
    ktv_vp9_mt_pred_intra_basic_u8(vctx, 0, 0, 0, 0, 0, 0, 7, 0, 1, 1);
    ktv_vp9_mt_pred_intra_basic_u8(vctx, 0, 0, 0, 0, 0, 0, 8, 3, 1, 1);
    ktv_vp9_mt_copy_intra_border_u8(vctx, 0, 0, 0, 0, 124, 0, 8, 8, 0, 0, 1,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){vt_blk8, sizeof(vt_blk8)});
    ktv_vp9_mt_copy_intra_border_u8(vctx, 1, 0, 0, 0, 127, 0, 8, 8, 0, 0, 1,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){vt_blk8, sizeof(vt_blk8)});
    ktv_vp9_mt_copy_intra_border_u8(vctx, 0, 0, 0, 0, 0, 0, 65, 8, 0, 0, 1,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){vt_blk8, sizeof(vt_blk8)});
    ktv_vp9_mt_copy_intra_border_u8(vctx, 0, 0, 0, 0, 0, 0, 8, 16, 0, 0, 0,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){vt_blk8, sizeof(vt_blk8)});
    ktv_vp9_mt_copy_intra_border_u8(vctx, 0, 0, 0, 0, 0, 0, 8, 8, 0, 0, 1,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){NULL, 64});
    ktv_vp9_mt_copy_intra_border_u8(vctx, 0, 0, 0, 0, 0, 0, 16, 16, 0, 0, 1,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){vt_blk8, 8});
    assert(vt_py8[VT_YCAP + 127] == tc0_edge_before);
    assert(vt_py8[VT_YCAP + 128] == tc1_edge_before);

    // u16 zero-copy MT tile + parallel export (bd=10 NT path, bd=8 packed path, aliasing, bounds)
    ktv_vp9_mt_begin_frame(vctx, vpy16, vpu16, vpv16, VT_YCAP, VT_UVCAP, 1, (ktv_i32_ro){vt_ys, 10}, (ktv_i32_ro){vt_uvs, 10});
    memset(vt_ey16, 0x5A, sizeof(vt_ey16));
    memset(vt_eu16, 0x5A, sizeof(vt_eu16));
    memset(vt_ev16, 0x5A, sizeof(vt_ev16));
    assert(ktv_vp9_mt_export_setup(vctx, 1, 10, VT_W, VT_H, VT_CW, VT_CH, vey16, veu16, vev16, VT_YS * 2, VT_UVS * 2) == 1);
    ktv_vp9_mt_export_worker_run(vctx);
    for (int r = 0; r < VT_H; r++) assert(memcmp(vt_ey16 + r * VT_YS * 2, vt_py16 + VT_YCAP + r * VT_YS, VT_W * 2) == 0);
    for (int r = 0; r < VT_CH; r++) {
        assert(memcmp(vt_eu16 + r * VT_UVS * 2, vt_pu16 + VT_UVCAP + r * VT_UVS, VT_CW * 2) == 0);
        assert(memcmp(vt_ev16 + r * VT_UVS * 2, vt_pv16 + VT_UVCAP + r * VT_UVS, VT_CW * 2) == 0);
    }
    assert(ktv_vp9_mt_export_setup(vctx, 1, 8, VT_W, VT_H, VT_CW, VT_CH, vey, veu, vev, VT_YS, VT_UVS) == 1);
    ktv_vp9_mt_export_worker_run(vctx);
    assert(vt_ey[0] == (uint8_t)(vt_py16[VT_YCAP] & 0xFFu));
    // u16 alias rejection
    assert(ktv_vp9_mt_export_setup(vctx, 1, 10, VT_W, VT_H, VT_CW, VT_CH,
        (ktv_bytes_rw){(uint8_t *)(vt_py16 + VT_YCAP), VT_YCAP * 2}, veu16, vev16, VT_YS * 2, VT_UVS * 2) == 0);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 10, VT_W, VT_H, VT_CW, VT_CH, vey16,
        (ktv_bytes_rw){(uint8_t *)(vt_pu16 + VT_UVCAP), VT_UVCAP * 2}, vev16, VT_YS * 2, VT_UVS * 2) == 0);

    uint16_t vt_blk16[16 * 16], vt_rd16[16 * 16], vt_ab16[65], vt_lf16[32];
    for (int i = 0; i < 256; i++) vt_blk16[i] = (uint16_t)(i + 200);
    ktv_vp9_mt_inv_txfm_add(vctx, 0, 0, 0, 0, 0, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1, 10);
    ktv_vp9_mt_inv_txfm_add(vctx, 1, 2, 1, 1, 64, 0, (ktv_i32_ro){vt_inp, 64}, 1, 0, 0, 2, 10);
    ktv_vp9_mt_pred_intra_basic(vctx, 0, 0, 0, 0, 8, 8, 8, 0, 1, 1, 10);
    ktv_vp9_mt_pred_intra_basic(vctx, 1, 0, 0, 0, 128, 8, 16, 2, 1, 1, 10);
    ktv_vp9_mt_copy_intra_border(vctx, 1, 0, 0, 0, 128, 8, 8, 8, 0, 3, 0,
        (ktv_u16_rw){vt_ab16, 65}, (ktv_u16_rw){vt_lf16, 32}, (ktv_u16_rw){vt_blk16, 256}, 10);
    assert(vt_lf16[0] == 513 && vt_ab16[0] == 513); // 10-bit tl_def clamped at tx0=128
    ktv_vp9_mt_copy_intra_border(vctx, 1, 0, 0, 0, 128, 0, 16, 16, 0, 0, 1,
        (ktv_u16_rw){vt_ab16, 65}, (ktv_u16_rw){vt_lf16, 32}, (ktv_u16_rw){vt_blk16, 256}, 10);
    memset(vt_rd16, 0, sizeof(vt_rd16));
    ktv_vp9_mt_copy_intra_border(vctx, 1, 0, 0, 0, 128, 0, 16, 16, 0, 0, 2,
        (ktv_u16_rw){vt_ab16, 65}, (ktv_u16_rw){vt_lf16, 32}, (ktv_u16_rw){vt_rd16, 256}, 10);
    assert(memcmp(vt_blk16, vt_rd16, sizeof(vt_blk16)) == 0);
    ktv_u16_rw ov_blk16 = {vt_py16 + VT_YCAP + 128, 256};
    ktv_vp9_mt_copy_intra_border(vctx, 1, 0, 0, 0, 128, 0, 16, 16, 0, 0, 1,
        (ktv_u16_rw){vt_ab16, 65}, (ktv_u16_rw){vt_lf16, 32}, ov_blk16, 10);
    ktv_vp9_mt_copy_intra_border(vctx, 1, 0, 0, 0, 128, 0, 16, 16, 0, 0, 2,
        (ktv_u16_rw){vt_ab16, 65}, (ktv_u16_rw){vt_lf16, 32}, ov_blk16, 10);
    // Adversarial u16
    ktv_vp9_mt_inv_txfm_add(vctx, 0, 0, 0, 0, 126, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1, 10);
    ktv_vp9_mt_inv_txfm_add(vctx, 0, 0, 0, 0, 0, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1, 0);
    ktv_vp9_mt_pred_intra_basic(vctx, 0, 0, 0, 0, 124, 0, 8, 0, 1, 1, 10);
    ktv_vp9_mt_pred_intra_basic(vctx, 0, 0, 0, 0, 0, 0, 8, 0, 1, 1, 17);
    ktv_vp9_mt_copy_intra_border(vctx, 1, 0, 0, 0, 127, 0, 8, 8, 0, 0, 1,
        (ktv_u16_rw){vt_ab16, 65}, (ktv_u16_rw){vt_lf16, 32}, (ktv_u16_rw){vt_blk16, 256}, 10);
    ktv_vp9_mt_copy_intra_border(vctx, 0, 0, 0, 0, 0, 0, 8, 8, 0, 0, 1,
        (ktv_u16_rw){vt_ab16, 65}, (ktv_u16_rw){vt_lf16, 32}, (ktv_u16_rw){NULL, 64}, 10);
    ktv_vp9_mt_copy_intra_border(vctx, 0, 0, 0, 0, 0, 0, 8, 8, 0, 0, 1,
        (ktv_u16_rw){vt_ab16, 65}, (ktv_u16_rw){vt_lf16, 32}, (ktv_u16_rw){vt_blk16, 256}, 17);

    // Free and verify post-free rejection across all new VP9 MT entry points
    ktv_vp9_mt_free_ctx(vctx);
    assert(ktv_vp9_mt_export_setup(vctx, 1, 10, VT_W, VT_H, VT_CW, VT_CH, vey16, veu16, vev16, VT_YS * 2, VT_UVS * 2) == 0);
    ktv_vp9_mt_export_worker_run(vctx);
    ktv_vp9_mt_export_worker_run(-1);
    ktv_vp9_mt_export_worker_run(9999);
    ktv_vp9_mt_inv_txfm_add_u8(vctx, 0, 0, 0, 0, 0, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1);
    ktv_vp9_mt_inv_txfm_add(vctx, 0, 0, 0, 0, 0, 0, (ktv_i32_ro){vt_inp, 16}, 0, 0, 0, 1, 10);
    ktv_vp9_mt_pred_intra_basic_u8(vctx, 0, 0, 0, 0, 0, 0, 8, 0, 1, 1);
    ktv_vp9_mt_pred_intra_basic(vctx, 0, 0, 0, 0, 0, 0, 8, 0, 1, 1, 10);
    ktv_vp9_mt_copy_intra_border_u8(vctx, 0, 0, 0, 0, 0, 0, 8, 8, 0, 0, 1,
        (ktv_bytes_rw){vt_ab8, 65}, (ktv_bytes_rw){vt_lf8, 32}, (ktv_bytes_rw){vt_blk8, sizeof(vt_blk8)});
    ktv_vp9_mt_copy_intra_border(vctx, 0, 0, 0, 0, 0, 0, 8, 8, 0, 0, 1,
        (ktv_u16_rw){vt_ab16, 65}, (ktv_u16_rw){vt_lf16, 32}, (ktv_u16_rw){vt_blk16, 256}, 10);
    (void)z_u16w;
}

static void test_h264_kernels(void) {
    uint8_t ref[64 * 64], dst[64 * 64], s0[256], s1[256];
    memset(ref, 100, sizeof(ref));
    memset(dst, 120, sizeof(dst));
    memset(s0, 90, sizeof(s0));
    memset(s1, 150, sizeof(s1));
    int32_t c64[64] = {0};
    c64[0] = 32;

    ktv_bytes_rw drw = {dst, sizeof(dst)};
    ktv_bytes_ro rro = {ref, sizeof(ref)}, sr0 = {s0, sizeof(s0)}, sr1 = {s1, sizeof(s1)};
    for (int dx = 0; dx <= 3; dx++) {
        for (int dy = 0; dy <= 3; dy++) {
            ktv_h264_mc_luma(drw, 0, 32, rro, 17, 13, 24, 1, 1, dx, dy, 16, 16);
            ktv_h264_mc_luma(drw, 0, 32, rro, 17, 13, 24, -3, 10, dx, dy, 8, 8);
            ktv_h264_mc_luma(drw, 0, 32, rro, 17, 13, 24, 0, 0, dx, dy, 4, 4);
        }
    }
    ktv_h264_mc_chroma(drw, 0, 16, rro, 11, 9, 16, 0, 0, 3, 5, 8, 8);
    ktv_h264_mc_chroma(drw, 0, 16, rro, 11, 9, 16, -1, 7, 2, 6, 4, 4);
    ktv_h264_blend_bi_unweighted(drw, 0, 20, sr0, sr1, 16, 16);
    ktv_h264_blend_bi_unweighted(drw, 0, 20, sr0, sr1, 8, 8);
    ktv_h264_blend_bi_weighted(drw, 0, 20, sr0, sr1, 16, 16, 5, 16, 0, 16, 0);
    ktv_h264_weight_plane_inplace(drw, 0, 20, 13, 7, 5, 32, 0);
    ktv_h264_idct4x4_add_inplace(drw, 0, 20, (ktv_i32_ro){c64, 16});
    ktv_h264_idct8x8_add_inplace(drw, 0, 20, (ktv_i32_ro){c64, 64});
    ktv_h264_deblock_h_luma_normal_span(rro, drw, drw, drw, drw, rro, 0, 16, 20, 6, 2);
    ktv_h264_deblock_h_luma_strong_span(rro, drw, drw, drw, drw, drw, drw, rro, 0, 16, 20, 6);
    ktv_h264_deblock_v_luma_normal(drw, 4, 32, 16, 20, 6, 2);
    ktv_h264_deblock_v_luma_strong(drw, 4, 32, 16, 20, 6);
    ktv_h264_deblock_h_chroma_span(rro, drw, drw, rro, 0, 8, 20, 6, 2, 0);
    ktv_h264_deblock_v_chroma_rows(drw, 4, 32, 8, 20, 6, 2, 1);

    int32_t cpus = ktv_cpu_count();
    assert(cpus >= 1 && cpus <= 64);

    // Adversarial inputs
    ktv_bytes_rw n_rw = {NULL, 4096};
    ktv_bytes_ro n_ro = {NULL, 4096};
    ktv_h264_mc_luma(n_rw, 0, 16, rro, 16, 16, 16, 0, 0, 0, 0, 16, 16);
    ktv_h264_mc_luma(drw, INT64_MAX - 8, 16, rro, 16, 16, 16, 0, 0, 0, 0, 16, 16);
    ktv_h264_mc_luma(drw, 0, 16, n_ro, 16, 16, 16, 0, 0, 0, 0, 16, 16);
    ktv_h264_mc_luma(drw, 0, 16, rro, 16, 16, 16, INT64_MAX - 8, INT64_MIN, 1, 1, 16, 16);
    ktv_h264_mc_luma(drw, 0, 16, rro, 16, 16, 16, 0, 0, 9, 0, 16, 16);
    ktv_h264_mc_chroma(n_rw, 0, 8, rro, 8, 8, 8, 0, 0, 0, 0, 8, 8);
    ktv_h264_mc_chroma(drw, 0, 8, rro, 8, 8, 8, INT64_MAX - 8, INT64_MIN, 1, 1, 8, 8);
    ktv_h264_mc_chroma(drw, 0, 8, rro, 8, 8, 8, 0, 0, 9, 0, 8, 8);
    ktv_h264_blend_bi_unweighted(n_rw, 0, 16, sr0, sr1, 16, 16);
    ktv_h264_blend_bi_unweighted(drw, INT64_MAX - 8, 16, sr0, sr1, 16, 16);
    ktv_h264_blend_bi_weighted(n_rw, 0, 16, sr0, sr1, 16, 16, 5, 1, 0, 1, 0);
    ktv_h264_blend_bi_weighted(drw, 0, 16, sr0, sr1, 16, 16, 99, 1, 0, 1, 0);
    ktv_h264_weight_plane_inplace(n_rw, 0, 16, 8, 8, 5, 1, 0);
    ktv_h264_weight_plane_inplace(drw, INT64_MAX - 8, 16, 8, 8, 5, 1, 0);
    ktv_h264_idct4x4_add_inplace(n_rw, 0, 16, (ktv_i32_ro){c64, 16});
    ktv_h264_idct4x4_add_inplace(drw, 0, 16, (ktv_i32_ro){NULL, 16});
    ktv_h264_idct8x8_add_inplace(n_rw, 0, 16, (ktv_i32_ro){c64, 64});
    ktv_h264_idct8x8_add_inplace(drw, INT64_MAX - 8, 16, (ktv_i32_ro){c64, 64});
    ktv_h264_deblock_h_luma_normal_span(n_ro, drw, drw, drw, drw, rro, 0, 16, 20, 6, 2);
    ktv_h264_deblock_h_luma_normal_span(rro, drw, drw, drw, drw, rro, INT64_MAX - 8, 16, 20, 6, 2);
    ktv_h264_deblock_h_luma_strong_span(n_ro, drw, drw, drw, drw, drw, drw, rro, 0, 16, 20, 6);
    ktv_h264_deblock_v_luma_normal(n_rw, 4, 32, 16, 20, 6, 2);
    ktv_h264_deblock_v_luma_normal(drw, 2, 32, 16, 20, 6, 2);
    ktv_h264_deblock_v_luma_normal(drw, 4, 0, 16, 20, 6, 2);
    ktv_h264_deblock_v_luma_strong(n_rw, 4, 32, 16, 20, 6);
    ktv_h264_deblock_v_luma_strong(drw, 3, 32, 16, 20, 6);
    ktv_h264_deblock_h_chroma_span(n_ro, drw, drw, rro, 0, 8, 20, 6, 2, 0);
    ktv_h264_deblock_v_chroma_rows(n_rw, 4, 32, 8, 20, 6, 2, 0);
    ktv_h264_deblock_v_chroma_rows(drw, 1, 32, 8, 20, 6, 2, 0);

    // Wave B H.264 intra + packed-bS deblock kernels (valid + adversarial)
    uint8_t u_p[64 * 64], v_p[64 * 64];
    memset(u_p, 110, sizeof(u_p));
    memset(v_p, 140, sizeof(v_p));
    ktv_bytes_rw urw = {u_p, sizeof(u_p)}, vrw = {v_p, sizeof(v_p)};
    const int32_t bs_mix = (4 << 12) | (3 << 8) | (2 << 4) | 1;
    const int32_t bs_strong = (4 << 12) | (4 << 8) | (4 << 4) | 4;
    ktv_h264_deblock_h_luma_bs(drw, 8 * 32 + 8, 32, 20, 6, 20, bs_mix);
    ktv_h264_deblock_h_luma_bs(drw, 8 * 32 + 8, 32, 20, 6, 20, bs_strong);
    ktv_h264_deblock_v_luma_bs(drw, 8 * 32 + 8, 32, 20, 6, 20, bs_mix);
    ktv_h264_deblock_v_luma_bs(drw, 8 * 32 + 8, 32, 20, 6, 20, bs_strong);
    ktv_h264_deblock_luma_intra_internal(drw, 8 * 32 + 8, 32, 0, 20, 6, 2, 0);
    ktv_h264_deblock_luma_intra_internal(drw, 8 * 32 + 8, 32, 0, 20, 6, 2, 1);
    ktv_h264_deblock_luma_intra_internal(drw, 8 * 32 + 8, 32, 1, 20, 6, 2, 0);
    ktv_h264_deblock_luma_intra_internal(drw, 8 * 32 + 8, 32, 1, 20, 6, 2, 1);
    ktv_h264_deblock_h_chroma_pair(urw, vrw, 8 * 16 + 8, 16, 20, 6, 20, 20, 6, 20, bs_mix);
    ktv_h264_deblock_v_chroma_pair(urw, vrw, 8 * 16 + 8, 16, 20, 6, 20, 20, 6, 20, bs_mix);

    for (int m = 0; m <= 8; m++) {
        assert(ktv_h264_pred_intra4x4(drw, 8 * 32 + 8, 32, m, 1, 1, 1, 1) == 1);
        assert(ktv_h264_pred_intra8x8(drw, 8 * 32 + 8, 32, m, 1, 1, 1, 1) == 1);
    }
    for (int m = 0; m <= 3; m++) {
        assert(ktv_h264_pred_intra16x16(drw, 16 * 64 + 16, 64, m, 1, 1, 1) == 1);
        assert(ktv_h264_pred_chroma8x8(urw, 8 * 32 + 8, 32, m, 1, 1, 1) == 1);
    }

    // Adversarial Wave B H.264 calls
    ktv_h264_deblock_h_luma_bs(n_rw, 8 * 32 + 8, 32, 20, 6, 20, bs_mix);
    ktv_h264_deblock_h_luma_bs(drw, 0, 32, 20, 6, 20, bs_strong);
    ktv_h264_deblock_h_luma_bs(drw, 8 * 32 + 8, 8, 20, 6, 20, bs_mix);
    ktv_h264_deblock_v_luma_bs(n_rw, 8 * 32 + 8, 32, 20, 6, 20, bs_mix);
    ktv_h264_deblock_v_luma_bs(drw, 2, 32, 20, 6, 20, bs_strong);
    ktv_h264_deblock_luma_intra_internal(n_rw, 0, 32, 1, 20, 6, 2, 0);
    ktv_h264_deblock_luma_intra_internal(drw, INT64_MAX - 8, 32, 0, 20, 6, 2, 0);
    ktv_h264_deblock_h_chroma_pair(n_rw, vrw, 8 * 16 + 8, 16, 20, 6, 20, 20, 6, 20, bs_mix);
    ktv_h264_deblock_h_chroma_pair(urw, vrw, 0, 16, 20, 6, 20, 20, 6, 20, bs_mix);
    ktv_h264_deblock_v_chroma_pair(urw, n_rw, 8 * 16 + 8, 16, 20, 6, 20, 20, 6, 20, bs_mix);
    ktv_h264_deblock_v_chroma_pair(urw, vrw, 1, 16, 20, 6, 20, 20, 6, 20, bs_mix);
    assert(ktv_h264_pred_intra4x4(n_rw, 0, 32, 2, 0, 0, 0, 0) == 0);
    assert(ktv_h264_pred_intra4x4(drw, INT64_MAX - 8, 32, 2, 0, 0, 0, 0) == 0);
    assert(ktv_h264_pred_intra4x4(drw, 0, 32, 99, 1, 1, 1, 1) == 0);
    assert(ktv_h264_pred_intra8x8(n_rw, 0, 32, 2, 0, 0, 0, 0) == 0);
    assert(ktv_h264_pred_intra8x8(drw, 0, 32, 0, 0, 1, 1, 1) == 0);
    assert(ktv_h264_pred_intra16x16(n_rw, 0, 64, 2, 0, 0, 0) == 0);
    assert(ktv_h264_pred_intra16x16(drw, 0, 64, 3, 1, 0, 1) == 0);
    assert(ktv_h264_pred_chroma8x8(n_rw, 0, 32, 0, 0, 0, 0) == 0);
    assert(ktv_h264_pred_chroma8x8(urw, 0, 32, 9, 1, 1, 1) == 0);

    // Wave D H.264 fused MC & inter-MB deblock kernels (valid + adversarial)
    ktv_h264_mc_chroma_uv(urw, vrw, 0, 16, rro, rro, 16, 16, 32, 2, 2, 3, 5, 8, 8);
    ktv_h264_mc_chroma_uv(urw, vrw, 0, 16, rro, rro, 16, 16, 32, -1, 12, 0, 4, 4, 4);
    ktv_h264_mc_yuv(drw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, 32, 32, 32, 16, 4, 4, 3, -5, 16, 16);
    ktv_h264_mc_yuv(drw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 8, 4);
    ktv_h264_mc_yuv_bipred(drw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, rro, rro, rro, 32, 32, 32, 16, 4, 4, 3, -5, -2, 6, 16, 16);
    ktv_h264_mc_yuv_bipred(drw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, rro, rro, rro, 32, 32, 32, 16, 0, 0, 1, 1, -1, -1, 4, 4);
    ktv_h264_mc_yuv_bi_avg(drw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, 32, 32, 32, 16, 4, 4, 3, 5, 16, 16);
    ktv_h264_mc_yuv_bi_avg(drw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 4, 8);
    ktv_h264_blend_bi_unweighted_inplace(drw, 0, 32, sr1, 16, 16);
    ktv_h264_blend_bi_unweighted_inplace(drw, 0, 32, sr1, 8, 8);
    ktv_h264_blend_bi_unweighted_inplace(drw, 0, 32, sr1, 4, 4);
    int64_t bs_all = (int64_t)bs_mix | ((int64_t)bs_mix << 16) | ((int64_t)bs_mix << 32) | ((int64_t)bs_mix << 48);
    ktv_h264_deblock_mb_inter(drw, urw, vrw, 1, 1, 64, 32, bs_all, bs_all, 20, 20, 6, 20, 20, 6, 20, 20, 6);

    // Adversarial Wave D H.264 calls
    ktv_h264_mc_chroma_uv(n_rw, vrw, 0, 16, rro, rro, 16, 16, 32, 0, 0, 0, 0, 8, 8);
    ktv_h264_mc_chroma_uv(urw, vrw, 0, 16, rro, rro, 16, 16, 32, 0, 0, 9, 0, 8, 8);
    ktv_h264_mc_chroma_uv(urw, vrw, INT64_MAX - 8, 16, rro, rro, 16, 16, 32, 0, 0, 0, 0, 8, 8);
    ktv_h264_mc_yuv(n_rw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 16, 16);
    ktv_h264_mc_yuv(drw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 15, 16);
    ktv_h264_mc_yuv(drw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 32, 16);
    ktv_h264_mc_yuv(drw, urw, vrw, INT64_MAX - 8, 32, 0, 16, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 16, 16);
    ktv_h264_mc_yuv_bipred(drw, urw, vrw, 0, 32, 0, 16, n_ro, rro, rro, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 0, 0, 16, 16);
    ktv_h264_mc_yuv_bipred(drw, urw, vrw, 0, 32, 0, 16, rro, rro, rro, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 0, 0, 2, 16);
    ktv_h264_mc_yuv_bi_avg(drw, urw, n_rw, 0, 32, 0, 16, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 16, 16);
    ktv_h264_mc_yuv_bi_avg(drw, urw, vrw, 0, 32, INT64_MAX - 8, 16, rro, rro, rro, 32, 32, 32, 16, 0, 0, 0, 0, 16, 16);
    ktv_h264_blend_bi_unweighted_inplace(n_rw, 0, 32, sr1, 16, 16);
    ktv_h264_blend_bi_unweighted_inplace(drw, INT64_MAX - 8, 32, sr1, 16, 16);
    ktv_h264_blend_bi_unweighted_inplace(drw, 0, 32, (ktv_bytes_ro){s1, 4}, 16, 16);
    ktv_h264_deblock_mb_inter(n_rw, urw, vrw, 1, 1, 64, 32, bs_all, bs_all, 20, 20, 6, 20, 20, 6, 20, 20, 6);
    ktv_h264_deblock_mb_inter(drw, urw, vrw, -1, 1, 64, 32, bs_all, bs_all, 20, 20, 6, 20, 20, 6, 20, 20, 6);
    ktv_h264_deblock_mb_inter(drw, urw, vrw, 1, 1, 8, 32, bs_all, bs_all, 20, 20, 6, 20, 20, 6, 20, 20, 6);
    ktv_h264_deblock_mb_inter(drw, urw, vrw, 1, 1, 64, 32, bs_all, bs_all, 20, 20, 6, 20, 20, 6, 20, 20, 6);
    ktv_h264_deblock_mb_inter(drw, urw, vrw, 0, 0, 64, 32, bs_all, bs_all, 20, 20, 6, 20, 20, 6, 20, 20, 6);

    // Wave F H.264 batched MC & MB-wide deblock (valid + adversarial)
    static uint8_t pool_y[2 * 64 * 64], pool_u[2 * 32 * 32], pool_v[2 * 32 * 32];
    memset(pool_y, 111, sizeof(pool_y));
    memset(pool_u, 122, sizeof(pool_u));
    memset(pool_v, 133, sizeof(pool_v));
    ktv_bytes_ro py_ro = {pool_y, sizeof(pool_y)}, pu_ro = {pool_u, sizeof(pool_u)}, pv_ro = {pool_v, sizeof(pool_v)};
    int32_t batch_parts[3 * 5] = {
        0, 0, (0 << 24) | (0 << 16) | (1 << 8) | (2 << 4) | 2, (3 << 16) | 2, 0,
        2, 0, (1 << 24) | (0 << 16) | (3 << 8) | (2 << 4) | 2, (int32_t)(((uint32_t)(uint16_t)(int16_t)-2) << 16) | 1, (4 << 16) | (-3 & 0xFFFF),
        0, 2, (1 << 24) | (0 << 16) | (2 << 8) | (2 << 4) | 4, 0, (1 << 16) | 2
    };
    ktv_h264_mc_yuv_batch(drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, 64, 32, (ktv_i32_ro){batch_parts, 15}, 3);
    int32_t qp_pack = (20 & 0xFF) | ((20 & 0xFF) << 8) | ((6 & 0xFF) << 16);
    int32_t qp_params[9] = {qp_pack, qp_pack, qp_pack, qp_pack, qp_pack, qp_pack, qp_pack, qp_pack, qp_pack};
    ktv_h264_deblock_mb_avx2(drw, urw, vrw, 1, 1, 64, 32, bs_all, bs_all, (ktv_i32_ro){qp_params, 9});
    ktv_h264_deblock_mb_avx2(drw, urw, vrw, 0, 0, 64, 32, bs_all, bs_all, (ktv_i32_ro){qp_params, 9});

    // Adversarial Wave F H.264 calls
    ktv_h264_mc_yuv_batch(n_rw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, 64, 32, (ktv_i32_ro){batch_parts, 15}, 3);
    ktv_h264_mc_yuv_batch(drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, 64, 32, (ktv_i32_ro){batch_parts, 15}, 0);
    ktv_h264_mc_yuv_batch(drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, 64, 32, (ktv_i32_ro){batch_parts, 4}, 1);
    ktv_h264_mc_yuv_batch(drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 99, 64 * 64, 32 * 32, 32, 32, 64, 32, (ktv_i32_ro){batch_parts, 15}, 1);
    ktv_h264_mc_yuv_batch(drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 2, INT64_MAX, 32 * 32, 32, 32, 64, 32, (ktv_i32_ro){batch_parts, 15}, 1);
    ktv_h264_deblock_mb_avx2(n_rw, urw, vrw, 1, 1, 64, 32, bs_all, bs_all, (ktv_i32_ro){qp_params, 9});
    ktv_h264_deblock_mb_avx2(drw, urw, vrw, -1, 1, 64, 32, bs_all, bs_all, (ktv_i32_ro){qp_params, 9});
    ktv_h264_deblock_mb_avx2(drw, urw, vrw, 1, 1, 8, 32, bs_all, bs_all, (ktv_i32_ro){qp_params, 9});
    ktv_h264_deblock_mb_avx2(drw, urw, vrw, 1, 1, 64, 32, bs_all, bs_all, (ktv_i32_ro){qp_params, 4});
    ktv_h264_deblock_mb_avx2(drw, urw, vrw, 1, 1, 64, 32, 0, 0, (ktv_i32_ro){qp_params, 9});

    // H.264 multi-threaded non-ref B-frame bridge (valid + adversarial)
    int64_t hctx = ktv_h264_mt_alloc_ctx();
    assert(hctx >= 0);
    int32_t col_src[2 * 16 * 4];
    int32_t col_dst[16 * 4] = {0};
    for (int i = 0; i < 2 * 16 * 4; i++) col_src[i] = i + 1;
    uint8_t hdst_y[64 * 64], hdst_u[32 * 32], hdst_v[32 * 32];
    ktv_bytes_rw py_h = {pool_y, sizeof(pool_y)}, pu_h = {pool_u, sizeof(pool_u)}, pv_h = {pool_v, sizeof(pool_v)};
    ktv_h264_mt_bind_dpb(hctx, py_h, pu_h, pv_h, (ktv_i32_ro){col_src, 2 * 16 * 4}, 2, 64 * 64, 32 * 32, 16);
    assert(ktv_h264_mt_pull_slot(
        hctx, 0,
        (ktv_bytes_rw){hdst_y, sizeof(hdst_y)}, (ktv_bytes_rw){hdst_u, sizeof(hdst_u)},
        (ktv_bytes_rw){hdst_v, sizeof(hdst_v)}, (ktv_i32_rw){col_dst, 16 * 4}) == 1);
    assert(hdst_y[0] == 111 && hdst_u[0] == 122 && hdst_v[0] == 133 && col_dst[63] == 64);
    assert(ktv_h264_mt_commit_slot(
        hctx, 1,
        (ktv_bytes_ro){hdst_y, sizeof(hdst_y)}, (ktv_bytes_ro){hdst_u, sizeof(hdst_u)},
        (ktv_bytes_ro){hdst_v, sizeof(hdst_v)}) == 1);
    ktv_h264_mt_begin_job(hctx, 0);
    ktv_h264_mt_finish_job(hctx, 0, 1);
    assert(ktv_h264_mt_wait_job(hctx, 0) == 1);
    ktv_h264_mt_begin_job(hctx, 1);
    ktv_h264_mt_finish_job(hctx, 1, 0);
    assert(ktv_h264_mt_wait_job(hctx, 1) == 0);

    // Adversarial H.264 MT calls (before and after free)
    assert(ktv_h264_mt_pull_slot(hctx, -1, (ktv_bytes_rw){hdst_y, sizeof(hdst_y)}, (ktv_bytes_rw){hdst_u, sizeof(hdst_u)}, (ktv_bytes_rw){hdst_v, sizeof(hdst_v)}, (ktv_i32_rw){col_dst, 64}) == 0);
    assert(ktv_h264_mt_pull_slot(hctx, 99, (ktv_bytes_rw){hdst_y, sizeof(hdst_y)}, (ktv_bytes_rw){hdst_u, sizeof(hdst_u)}, (ktv_bytes_rw){hdst_v, sizeof(hdst_v)}, (ktv_i32_rw){col_dst, 64}) == 0);
    assert(ktv_h264_mt_pull_slot(hctx, 0, n_rw, (ktv_bytes_rw){hdst_u, sizeof(hdst_u)}, (ktv_bytes_rw){hdst_v, sizeof(hdst_v)}, (ktv_i32_rw){col_dst, 64}) == 0);
    assert(ktv_h264_mt_pull_slot(hctx, 0, (ktv_bytes_rw){hdst_y, 8}, (ktv_bytes_rw){hdst_u, sizeof(hdst_u)}, (ktv_bytes_rw){hdst_v, sizeof(hdst_v)}, (ktv_i32_rw){col_dst, 64}) == 0);
    assert(ktv_h264_mt_pull_slot(hctx, 0, (ktv_bytes_rw){hdst_y, sizeof(hdst_y)}, (ktv_bytes_rw){hdst_u, sizeof(hdst_u)}, (ktv_bytes_rw){hdst_v, sizeof(hdst_v)}, (ktv_i32_rw){col_dst, 4}) == 0);
    assert(ktv_h264_mt_commit_slot(hctx, -1, (ktv_bytes_ro){hdst_y, sizeof(hdst_y)}, (ktv_bytes_ro){hdst_u, sizeof(hdst_u)}, (ktv_bytes_ro){hdst_v, sizeof(hdst_v)}) == 0);
    assert(ktv_h264_mt_commit_slot(hctx, 99, (ktv_bytes_ro){hdst_y, sizeof(hdst_y)}, (ktv_bytes_ro){hdst_u, sizeof(hdst_u)}, (ktv_bytes_ro){hdst_v, sizeof(hdst_v)}) == 0);
    assert(ktv_h264_mt_commit_slot(hctx, 0, n_ro, (ktv_bytes_ro){hdst_u, sizeof(hdst_u)}, (ktv_bytes_ro){hdst_v, sizeof(hdst_v)}) == 0);
    assert(ktv_h264_mt_commit_slot(hctx, 0, (ktv_bytes_ro){hdst_y, 8}, (ktv_bytes_ro){hdst_u, sizeof(hdst_u)}, (ktv_bytes_ro){hdst_v, sizeof(hdst_v)}) == 0);
    int64_t hctx2 = ktv_h264_mt_alloc_ctx();
    assert(hctx2 >= 0);
    ktv_h264_mt_bind_dpb(hctx2, py_h, pu_h, pv_h, (ktv_i32_ro){col_src, 2 * 16 * 4}, 0, 64 * 64, 32 * 32, 16);
    ktv_h264_mt_bind_dpb(hctx2, py_h, pu_h, pv_h, (ktv_i32_ro){col_src, 2 * 16 * 4}, 18, 64 * 64, 32 * 32, 16);
    ktv_h264_mt_bind_dpb(hctx2, (ktv_bytes_rw){pool_y, 8}, pu_h, pv_h, (ktv_i32_ro){col_src, 2 * 16 * 4}, 2, 64 * 64, 32 * 32, 16);
    ktv_h264_mt_bind_dpb(hctx2, py_h, pu_h, pv_h, (ktv_i32_ro){col_src, 2 * 16 * 4}, 2, INT64_MAX, 32 * 32, 16);
    ktv_h264_mt_bind_dpb(hctx2, py_h, pu_h, pv_h, (ktv_i32_ro){col_src, 2 * 16 * 4}, 2, 64 * 64, 32 * 32, INT64_MAX);
    ktv_h264_mt_bind_dpb(hctx2, py_h, pu_h, pv_h, (ktv_i32_ro){NULL, 0}, 2, 64 * 64, 32 * 32, 16);
    assert(ktv_h264_mt_pull_slot(hctx2, 0, (ktv_bytes_rw){hdst_y, sizeof(hdst_y)}, (ktv_bytes_rw){hdst_u, sizeof(hdst_u)}, (ktv_bytes_rw){hdst_v, sizeof(hdst_v)}, (ktv_i32_rw){col_dst, 64}) == 0);
    ktv_h264_mt_free_ctx(hctx2);

    ktv_h264_mt_free_ctx(hctx);
    assert(ktv_h264_mt_pull_slot(hctx, 0, (ktv_bytes_rw){hdst_y, sizeof(hdst_y)}, (ktv_bytes_rw){hdst_u, sizeof(hdst_u)}, (ktv_bytes_rw){hdst_v, sizeof(hdst_v)}, (ktv_i32_rw){col_dst, 64}) == 0);
    ktv_h264_mt_free_ctx(-1);
    ktv_h264_mt_free_ctx(9999);
    ktv_h264_mt_bind_dpb(-1, py_h, pu_h, pv_h, (ktv_i32_ro){col_src, 128}, 2, 64 * 64, 32 * 32, 16);
    ktv_h264_mt_bind_dpb(8, py_h, pu_h, pv_h, (ktv_i32_ro){col_src, 128}, 2, 64 * 64, 32 * 32, 16);
    ktv_h264_mt_bind_dpb(hctx, py_h, pu_h, pv_h, (ktv_i32_ro){col_src, 128}, 2, 64 * 64, 32 * 32, 16);
    assert(ktv_h264_mt_pull_slot(hctx, 0, (ktv_bytes_rw){hdst_y, sizeof(hdst_y)}, (ktv_bytes_rw){hdst_u, sizeof(hdst_u)}, (ktv_bytes_rw){hdst_v, sizeof(hdst_v)}, (ktv_i32_rw){col_dst, 64}) == 0);
    assert(ktv_h264_mt_commit_slot(hctx, 0, (ktv_bytes_ro){hdst_y, sizeof(hdst_y)}, (ktv_bytes_ro){hdst_u, sizeof(hdst_u)}, (ktv_bytes_ro){hdst_v, sizeof(hdst_v)}) == 0);
    ktv_h264_mt_begin_job(-1, 0);
    ktv_h264_mt_begin_job(hctx, -1);
    ktv_h264_mt_begin_job(hctx, 99);
    ktv_h264_mt_finish_job(-1, 0, 1);
    ktv_h264_mt_finish_job(hctx, -1, 1);
    ktv_h264_mt_finish_job(hctx, 99, 1);
    assert(ktv_h264_mt_wait_job(-1, 0) == 0);
    assert(ktv_h264_mt_wait_job(hctx, 0) == 0);
    assert(ktv_h264_mt_wait_job(hctx, 99) == 0);

    // Weighted bipred/batch MC + wavefront MT row/col/MC APIs (valid + adversarial)
    {
        int32_t wts[3] = {
            (1 << 0) | (1 << 8) | (1 << 16) | (1 << 24),
            (1 << 0) | (2 << 8),
            (1 << 0) | (0 << 8),
        };
        ktv_i32_ro wts_ro = {wts, 3};
        ktv_i32_ro parts_ro = {batch_parts, 15};
        ktv_h264_mc_yuv_bipred_w(
            drw, urw, vrw, 0, 64, 0, 32, py_ro, pu_ro, pv_ro, py_ro, pu_ro, pv_ro,
            32, 32, 64, 32, 0, 0, 2, -1, -1, 2, 16, 16, 1, 1, 0, 1, 0);
        ktv_h264_mc_yuv_batch_w(
            drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32,
            32, 32, 64, 32, parts_ro, 3, 1, wts_ro);
        // Adversarial weighted non-MT calls
        ktv_h264_mc_yuv_bipred_w(
            n_rw, urw, vrw, 0, 64, 0, 32, py_ro, pu_ro, pv_ro, py_ro, pu_ro, pv_ro,
            32, 32, 64, 32, 0, 0, 0, 0, 0, 0, 16, 16, 1, 1, 0, 1, 0);
        ktv_h264_mc_yuv_bipred_w(
            drw, urw, vrw, 0, 64, 0, 32, py_ro, pu_ro, pv_ro, py_ro, pu_ro, pv_ro,
            32, 32, 64, 32, 0, 0, 0, 0, 0, 0, 16, 16, 8, 1, 0, 1, 0);
        ktv_h264_mc_yuv_bipred_w(
            drw, urw, vrw, 0, 64, 0, 32, py_ro, pu_ro, pv_ro, py_ro, pu_ro, pv_ro,
            32, 32, 64, 32, 0, 0, 0, 0, 0, 0, 2, 16, 1, 1, 0, 1, 0);
        ktv_h264_mc_yuv_batch_w(
            drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32,
            32, 32, 64, 32, parts_ro, 3, 1, (ktv_i32_ro){NULL, 3});
        ktv_h264_mc_yuv_batch_w(
            drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32,
            32, 32, 64, 32, parts_ro, 3, 1, (ktv_i32_ro){wts, 2});
        ktv_h264_mc_yuv_batch_w(
            drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32,
            32, 32, 64, 32, parts_ro, 3, 8, wts_ro);
        ktv_h264_mc_yuv_batch(
            drw, urw, vrw, 64, 32, py_ro, pu_ro, pv_ro, INT64_MAX, 64 * 64, 32 * 32,
            32, 32, 64, 32, parts_ro, 1);

        // Wavefront MT context (2 buffers, 2x2 MBs = 32x32 luma, 16x16 chroma, n4=64)
        enum { WF_BUFS = 2, WF_MBW = 2, WF_MBH = 2, WF_YSTR = 64, WF_CSTR = 32 };
        enum { WF_YB = 32 * WF_YSTR, WF_CB = 16 * WF_CSTR, WF_N4 = WF_MBW * WF_MBH * 16 };
        static uint8_t wf_y[WF_BUFS * WF_YB], wf_u[WF_BUFS * WF_CB], wf_v[WF_BUFS * WF_CB];
        static int32_t wf_col[WF_BUFS * WF_N4 * 4];
        memset(wf_y, 0, sizeof(wf_y));
        memset(wf_u, 0, sizeof(wf_u));
        memset(wf_v, 0, sizeof(wf_v));
        memset(wf_col, 0, sizeof(wf_col));
        uint8_t sy[WF_YB], su[WF_CB], sv[WF_CB];
        uint8_t dy[WF_YB], du[WF_CB], dv[WF_CB];
        int32_t sc[WF_N4 * 4], dc[WF_N4 * 4];
        uint8_t cz[WF_MBW * WF_MBH];
        memset(sy, 77, sizeof(sy));
        memset(su, 88, sizeof(su));
        memset(sv, 99, sizeof(sv));
        memset(dy, 0, sizeof(dy));
        memset(du, 0, sizeof(du));
        memset(dv, 0, sizeof(dv));
        memset(sc, 0, sizeof(sc));
        memset(dc, 0, sizeof(dc));
        memset(cz, 0, sizeof(cz));
        // MB(0,0) top-left corner (block 0) has ref_idx=0 and mv=(0,0) -> bit 0 set.
        // MB(0,0) top-right corner (block 3 in row 0, i32 off 12) has ref_idx=1 -> bit 1 clear.
        sc[0] = 0; sc[3] = 0;
        sc[3 * 4 + 3] = 1;

        int64_t wctx = ktv_h264_mt_alloc_ctx();
        assert(wctx >= 0);
        ktv_bytes_rw wfy_rw = {wf_y, sizeof(wf_y)}, wfu_rw = {wf_u, sizeof(wf_u)}, wfv_rw = {wf_v, sizeof(wf_v)};
        ktv_i32_rw wfc_rw = {wf_col, WF_BUFS * WF_N4 * 4};
        assert(ktv_h264_mt_bind_bufs(-1, wfy_rw, wfu_rw, wfv_rw, wfc_rw, WF_BUFS, WF_YB, WF_CB, WF_N4, WF_YSTR, WF_CSTR, WF_MBH) == 0);
        assert(ktv_h264_mt_bind_bufs(wctx, wfy_rw, wfu_rw, wfv_rw, wfc_rw, 0, WF_YB, WF_CB, WF_N4, WF_YSTR, WF_CSTR, WF_MBH) == 0);
        assert(ktv_h264_mt_bind_bufs(wctx, wfy_rw, wfu_rw, wfv_rw, wfc_rw, 33, WF_YB, WF_CB, WF_N4, WF_YSTR, WF_CSTR, WF_MBH) == 0);
        assert(ktv_h264_mt_bind_bufs(wctx, wfy_rw, wfu_rw, wfv_rw, wfc_rw, WF_BUFS, WF_YB, WF_CB, WF_N4 + 1, WF_YSTR, WF_CSTR, WF_MBH) == 0);
        assert(ktv_h264_mt_bind_bufs(wctx, wfy_rw, wfu_rw, wfv_rw, wfc_rw, WF_BUFS, INT64_MAX, WF_CB, WF_N4, WF_YSTR, WF_CSTR, WF_MBH) == 0);
        assert(ktv_h264_mt_bind_bufs(wctx, (ktv_bytes_rw){wf_y, 8}, wfu_rw, wfv_rw, wfc_rw, WF_BUFS, WF_YB, WF_CB, WF_N4, WF_YSTR, WF_CSTR, WF_MBH) == 0);
        assert(ktv_h264_mt_bind_bufs(wctx, wfy_rw, wfu_rw, wfv_rw, (ktv_i32_rw){wf_col, 4}, WF_BUFS, WF_YB, WF_CB, WF_N4, WF_YSTR, WF_CSTR, WF_MBH) == 0);
        assert(ktv_h264_mt_bind_bufs(wctx, wfy_rw, wfu_rw, wfv_rw, wfc_rw, WF_BUFS, WF_YB, WF_CB, WF_N4, WF_YSTR, WF_CSTR, WF_MBH) == 1);

        // reset / abort / poll_job
        assert(ktv_h264_mt_reset_buf(wctx, 0, 0) == 0);
        assert(ktv_h264_mt_reset_buf(wctx, -1, 1) == 0);
        assert(ktv_h264_mt_reset_buf(wctx, WF_BUFS, 1) == 0);
        assert(ktv_h264_mt_reset_buf(wctx, 0, 1) == 1);
        ktv_h264_mt_abort_buf(wctx, 0, 99); // wrong gen ignored
        ktv_h264_mt_abort_buf(wctx, 0, 1);
        assert(ktv_h264_mt_wait_rows(wctx, 0, 1, 16) == -1);
        assert(ktv_h264_mt_reset_buf(wctx, 0, 2) == 1);
        assert(ktv_h264_mt_poll_job(-1, 0) == 0);
        assert(ktv_h264_mt_poll_job(wctx, 99) == 0);
        ktv_h264_mt_begin_job(wctx, 0);
        assert(ktv_h264_mt_poll_job(wctx, 0) == 1);
        ktv_h264_mt_finish_job(wctx, 0, 1);
        assert(ktv_h264_mt_poll_job(wctx, 0) == 2);
        assert(ktv_h264_mt_wait_job(wctx, 0) == 1);
        assert(ktv_h264_mt_poll_job(wctx, 0) == 0);

        // commit_rows / wait_rows / pull_rows (valid + adversarial + disjointness)
        assert(ktv_h264_mt_commit_rows(wctx, 0, 1, (ktv_bytes_ro){sy, sizeof(sy)}, (ktv_bytes_ro){su, sizeof(su)}, (ktv_bytes_ro){sv, sizeof(sv)}, 0, 32, 32) == 0);
        assert(ktv_h264_mt_commit_rows(wctx, 0, 2, (ktv_bytes_ro){sy, sizeof(sy)}, (ktv_bytes_ro){su, sizeof(su)}, (ktv_bytes_ro){sv, sizeof(sv)}, 1, 16, 16) == 0);
        assert(ktv_h264_mt_commit_rows(wctx, 0, 2, (ktv_bytes_ro){sy, sizeof(sy)}, (ktv_bytes_ro){su, sizeof(su)}, (ktv_bytes_ro){sv, sizeof(sv)}, 0, 34, 32) == 0);
        assert(ktv_h264_mt_commit_rows(wctx, 0, 2, (ktv_bytes_ro){sy, 8}, (ktv_bytes_ro){su, sizeof(su)}, (ktv_bytes_ro){sv, sizeof(sv)}, 0, 16, 16) == 0);
        assert(ktv_h264_mt_commit_rows(wctx, 0, 2, (ktv_bytes_ro){wf_y, sizeof(wf_y)}, (ktv_bytes_ro){su, sizeof(su)}, (ktv_bytes_ro){sv, sizeof(sv)}, 0, 16, 16) == 0); // overlap
        assert(ktv_h264_mt_commit_rows(wctx, 0, 2, (ktv_bytes_ro){sy, sizeof(sy)}, (ktv_bytes_ro){su, sizeof(su)}, (ktv_bytes_ro){sv, sizeof(sv)}, 0, 32, 32) == 1);
        assert(ktv_h264_mt_wait_rows(wctx, 0, 1, 16) == -1);
        assert(ktv_h264_mt_wait_rows(-1, 0, 2, 16) == -1);
        assert(ktv_h264_mt_wait_rows(wctx, 0, 2, 32) == 32);
        assert(ktv_h264_mt_pull_rows(wctx, 0, 2, 1, 16, (ktv_bytes_rw){dy, sizeof(dy)}, (ktv_bytes_rw){du, sizeof(du)}, (ktv_bytes_rw){dv, sizeof(dv)}) == -1);
        assert(ktv_h264_mt_pull_rows(wctx, 0, 2, 16, 8, (ktv_bytes_rw){dy, sizeof(dy)}, (ktv_bytes_rw){du, sizeof(du)}, (ktv_bytes_rw){dv, sizeof(dv)}) == -1);
        assert(ktv_h264_mt_pull_rows(wctx, 0, 2, 0, 16, (ktv_bytes_rw){dy, 8}, (ktv_bytes_rw){du, sizeof(du)}, (ktv_bytes_rw){dv, sizeof(dv)}) == -1);
        assert(ktv_h264_mt_pull_rows(wctx, 0, 2, 0, 16, (ktv_bytes_rw){wf_y, sizeof(wf_y)}, (ktv_bytes_rw){du, sizeof(du)}, (ktv_bytes_rw){dv, sizeof(dv)}) == -1); // overlap
        assert(ktv_h264_mt_pull_rows(wctx, 0, 2, 0, 32, (ktv_bytes_rw){dy, sizeof(dy)}, (ktv_bytes_rw){du, sizeof(du)}, (ktv_bytes_rw){dv, sizeof(dv)}) == 32);
        assert(dy[0] == 77 && du[0] == 88 && dv[0] == 99);

        // commit_col_rows / pull_col_rows / pull_col_zero_rows
        assert(ktv_h264_mt_commit_col_rows(wctx, 0, 1, (ktv_i32_ro){sc, WF_N4 * 4}, 0, WF_MBH, WF_MBH) == 0);
        assert(ktv_h264_mt_commit_col_rows(wctx, 0, 2, (ktv_i32_ro){sc, WF_N4 * 4}, 0, WF_MBH + 1, WF_MBH) == 0);
        assert(ktv_h264_mt_commit_col_rows(wctx, 0, 2, (ktv_i32_ro){sc, 4}, 0, WF_MBH, WF_MBH) == 0);
        assert(ktv_h264_mt_commit_col_rows(wctx, 0, 2, (ktv_i32_ro){sc, WF_N4 * 4}, 0, WF_MBH, WF_MBH) == 1);
        assert(ktv_h264_mt_pull_col_rows(wctx, 0, 2, 0, WF_MBH, (ktv_i32_rw){dc, 4}) == -1);
        assert(ktv_h264_mt_pull_col_rows(wctx, 0, 1, 0, WF_MBH, (ktv_i32_rw){dc, WF_N4 * 4}) == -1);
        assert(ktv_h264_mt_pull_col_rows(wctx, 0, 2, 0, WF_MBH, (ktv_i32_rw){dc, WF_N4 * 4}) == WF_MBH);
        assert(dc[3 * 4 + 3] == 1);
        assert(ktv_h264_mt_pull_col_zero_rows(wctx, 0, 2, 0, WF_MBH, (ktv_bytes_rw){cz, sizeof(cz)}, 0) == -1);
        assert(ktv_h264_mt_pull_col_zero_rows(wctx, 0, 2, 0, WF_MBH, (ktv_bytes_rw){cz, sizeof(cz)}, WF_MBW + 1) == -1);
        assert(ktv_h264_mt_pull_col_zero_rows(wctx, 0, 2, 0, WF_MBH, (ktv_bytes_rw){cz, 1}, WF_MBW) == -1);
        assert(ktv_h264_mt_pull_col_zero_rows(wctx, 0, 2, 0, WF_MBH, (ktv_bytes_rw){cz, sizeof(cz)}, WF_MBW) == WF_MBH);
        assert((cz[0] & 0x03) == 0x01);

        // MT MC wrappers (buffer-backed, pool fallback, and adversarial bounds)
        int32_t ref_bufs_ok[2] = {0, -1};
        int32_t ref_gens_ok[2] = {2, 0};
        int32_t ref_bufs_bad[2] = {99, 0};
        int32_t ref_gens_bad[2] = {1, 0};
        ktv_h264_mt_mc_yuv(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, 0, 2, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, 0, 0, 2, -1, 16, 16);
        ktv_h264_mt_mc_yuv(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, -1, 0, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, 64, 32, 0, 0, 0, 0, 16, 16);
        ktv_h264_mt_mc_yuv_bipred(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, 0, 2, 1, -1, 0, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, 0, 0, 1, 0, 0, 1, 16, 16);
        ktv_h264_mt_mc_yuv_bipred_w(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, 0, 2, 1, -1, 0, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, 0, 0, 1, 0, 0, 1, 16, 16, 1, 1, 0, 1, 0);
        ktv_h264_mt_mc_yuv_batch(drw, urw, vrw, 64, 32, wctx, (ktv_i32_ro){ref_bufs_ok, 2}, (ktv_i32_ro){ref_gens_ok, 2}, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, parts_ro, 3);
        ktv_h264_mt_mc_yuv_batch_w(drw, urw, vrw, 64, 32, wctx, (ktv_i32_ro){ref_bufs_ok, 2}, (ktv_i32_ro){ref_gens_ok, 2}, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, parts_ro, 3, 1, wts_ro);

        // Adversarial MT MC calls
        ktv_h264_mt_mc_yuv(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, 99, 2, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, 0, 0, 0, 0, 16, 16);
        ktv_h264_mt_mc_yuv(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, 0, 1, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, 0, 0, 0, 0, 16, 16);
        ktv_h264_mt_mc_yuv(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, 0, 2, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 0, 32, WF_YSTR, WF_CSTR, 0, 0, 0, 0, 16, 16);
        ktv_h264_mt_mc_yuv(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, 0, 2, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, 0, 0, 0, 0, 2, 16);
        ktv_h264_mt_mc_yuv_bipred(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, 0, 2, 1, 99, 2, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, 0, 0, 0, 0, 0, 0, 16, 16);
        ktv_h264_mt_mc_yuv_bipred_w(drw, urw, vrw, 0, 64, 0, 32, wctx, 0, 0, 2, 1, -1, 0, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, 0, 0, 0, 0, 0, 0, 16, 16, 8, 1, 0, 1, 0);
        ktv_h264_mt_mc_yuv_batch(drw, urw, vrw, 64, 32, wctx, (ktv_i32_ro){ref_bufs_bad, 2}, (ktv_i32_ro){ref_gens_bad, 2}, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, parts_ro, 3);
        ktv_h264_mt_mc_yuv_batch_w(drw, urw, vrw, 64, 32, wctx, (ktv_i32_ro){ref_bufs_ok, 2}, (ktv_i32_ro){ref_gens_ok, 2}, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, parts_ro, 3, 1, (ktv_i32_ro){wts, 1});
        ktv_h264_mt_mc_yuv_batch_w(drw, urw, vrw, 64, 32, wctx, (ktv_i32_ro){ref_bufs_ok, 2}, (ktv_i32_ro){ref_gens_ok, 2}, py_ro, pu_ro, pv_ro, 2, 64 * 64, 32 * 32, 32, 32, WF_YSTR, WF_CSTR, parts_ro, 3, 9, wts_ro);

        ktv_h264_mt_free_ctx(wctx);
        assert(ktv_h264_mt_reset_buf(wctx, 0, 3) == 0);
        assert(ktv_h264_mt_wait_rows(wctx, 0, 2, 16) == -1);
    }
}

static void test_av1_kernels(void) {
    const int64_t y_cap = 64 * 64, uv_cap = 32 * 32;
    uint8_t py8[2 * 4096], pu8[2 * 1024], pv8[2 * 1024], emu8[64 * 64];
    uint16_t py16[2 * 4096], pu16[2 * 1024], pv16[2 * 1024], emu16[64 * 64];
    memset(py8, 128, sizeof(py8)); memset(pu8, 128, sizeof(pu8)); memset(pv8, 128, sizeof(pv8));
    for (int i = 0; i < 2 * 4096; i++) py16[i] = 512;
    for (int i = 0; i < 2 * 1024; i++) { pu16[i] = 512; pv16[i] = 512; }
    int16_t mid[128 * 136], tmp16[64 * 64];
    int32_t coeff[32 * 32] = {0}, tmp32[32 * 32] = {0}, var_out[4] = {0};

    ktv_bytes_rw b8 = {py8, sizeof(py8)}, bu8 = {pu8, sizeof(pu8)}, bv8 = {pv8, sizeof(pv8)};
    ktv_u16_rw b16 = {py16, 2 * 4096}, bu16 = {pu16, 2 * 1024}, bv16 = {pv16, 2 * 1024};
    ktv_i16_rw mid_rw = {mid, 128 * 136}, tmp16_rw = {tmp16, 64 * 64};

    int64_t ctx = ktv_av1_mt_alloc_ctx();
    assert(ctx >= 0);
    ktv_av1_mt_begin_frame(ctx, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 1, 64, 32, 8, 1);
    ktv_av1_mt_emu_edge_u8(ctx, 0, 0, 23, 23, 35, 19, -3, -3, (ktv_bytes_rw){emu8, sizeof(emu8)}, 24);
    ktv_av1_mt_commit_tile_rect_u8(ctx, 0, (ktv_bytes_ro){py8, sizeof(py8)}, 0, 64, 0, 0, 16, 16);

    ktv_av1_mt_begin_frame(ctx, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 1, 64, 32, 10, 1);
    ktv_av1_mt_emu_edge_u16(ctx, 0, 0, 23, 23, 35, 19, -3, -3, (ktv_u16_rw){emu16, 4096}, 24, 10);
    ktv_av1_mt_commit_tile_rect_u16(ctx, 0, (ktv_u16_ro){py16, 4096}, 0, 64, 0, 0, 16, 16);

    // MC u8 / u16 (2D, 1D-H, 1D-V, copy)
    ktv_av1_mc_put_u8(b8, 0, 64, (ktv_bytes_ro){emu8, sizeof(emu8)}, 3 * 24 + 3, 24, 16, 12, 8, 16, mid_rw);
    ktv_av1_mc_put_u8(b8, 0, 64, (ktv_bytes_ro){emu8, sizeof(emu8)}, 3 * 24 + 3, 24, 16, 12, 8, -1, mid_rw);
    ktv_av1_mc_put_u8(b8, 0, 64, (ktv_bytes_ro){emu8, sizeof(emu8)}, 3 * 24 + 3, 24, 16, 12, -1, 16, mid_rw);
    ktv_av1_mc_put_u8(b8, 0, 64, (ktv_bytes_ro){emu8, sizeof(emu8)}, 0, 24, 13, 7, -1, -1, mid_rw);
    ktv_av1_mc_prep_u8(tmp16_rw, (ktv_bytes_ro){emu8, sizeof(emu8)}, 3 * 24 + 3, 24, 16, 12, 8, 16, mid_rw);
    ktv_av1_mc_put_u16(b16, 0, 64, (ktv_u16_ro){emu16, 4096}, 3 * 24 + 3, 24, 16, 12, 8, 16, mid_rw, 1023);
    ktv_av1_mc_prep_u16(tmp16_rw, (ktv_u16_ro){emu16, 4096}, 3 * 24 + 3, 24, 16, 12, 8, 16, mid_rw, 8192);

    // Transforms, CDEF, Loop Filter
    coeff[0] = 64;
    ktv_av1_inv_txfm_add_u8(b8, 0, 64, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 16, 8, 2, 1, 0, 1, 1, 1, 3);
    coeff[0] = 64;
    ktv_av1_inv_txfm_add_u16(b16, 0, 64, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 32, 32, 3, 3, 0, 0, 2, 0, 15, 10);
    int32_t dir = ktv_av1_cdef_find_dir_u8((ktv_bytes_ro){py8, sizeof(py8)}, 0, 64, (ktv_i32_rw){var_out, 1});
    assert(dir >= 0 && dir < 8);
    ktv_av1_cdef_filter_block_u8(b8, (ktv_bytes_ro){py8, sizeof(py8)}, 64, 0, 0, 8, 8, 35, 19, 10, 4, dir, 4);
    ktv_av1_cdef_filter_block_u8(b8, (ktv_bytes_ro){py8, sizeof(py8)}, 64, 8, 8, 4, 4, 35, 19, 10, 0, dir, 4);
    ktv_av1_loop_filter_edge_u8(b8, 8 * 64 + 8, 1, 64, 20, 10, 2, 16);

    int32_t dir16 = ktv_av1_cdef_find_dir_u16((ktv_u16_ro){py16, 4096}, 0, 64, (ktv_i32_rw){var_out, 1}, 2);
    assert(dir16 >= 0 && dir16 < 8);
    ktv_av1_cdef_filter_block_u16(b16, (ktv_u16_ro){py16, 4096}, 64, 0, 0, 8, 8, 35, 19, 40, 16, dir16, 6, 2, 1023);
    ktv_av1_cdef_filter_block_u16(b16, (ktv_u16_ro){py16, 4096}, 64, 8, 8, 4, 4, 35, 19, 40, 0, dir16, 6, 2, 1023);
    ktv_av1_loop_filter_edge_u16(b16, 8 * 64 + 8, 1, 64, 20, 10, 2, 16, 4, 1023);
    ktv_av1_loop_filter_edge_u16(b16, 8 * 64 + 8, 64, 1, 20, 10, 2, 16, 4, 1023);

    // Loop Restoration (pad, wiener, sgr u8 & u16)
    static uint8_t lr_tmp8[70 * 392];
    static uint16_t lr_tmp16[70 * 392], lr_hor16[70 * 392];
    static int32_t lr_sumsq[70 * 392], lr_sum[70 * 392], lr_d0[70 * 392], lr_d1[70 * 392];
    memset(lr_tmp8, 128, sizeof(lr_tmp8));
    for (int i = 0; i < 70 * 392; i++) lr_tmp16[i] = 512;
    int16_t w_fh[8] = {0, 3, -12, 32, 64, 32, -12, 3};
    int16_t w_fv[8] = {0, 3, -12, 32, 64, 32, -12, 3};
    ktv_av1_lr_pad_u8((ktv_bytes_rw){lr_tmp8, sizeof(lr_tmp8)}, (ktv_bytes_ro){py8, sizeof(py8)}, (ktv_bytes_ro){py8, sizeof(py8)}, 64, 0, 0, 35, 19, 35, 19, 0, 0);
    ktv_av1_lr_pad_u8((ktv_bytes_rw){lr_tmp8, sizeof(lr_tmp8)}, (ktv_bytes_ro){py8, sizeof(py8)}, (ktv_bytes_ro){py8, sizeof(py8)}, 64, 8, 8, 27, 11, 35, 19, 1, 1);
    ktv_av1_lr_pad_u16((ktv_u16_rw){lr_tmp16, 70 * 262}, (ktv_u16_ro){py16, 4096}, (ktv_u16_ro){py16, 4096}, 64, 0, 0, 35, 19, 35, 19, 0, 0);
    ktv_av1_lr_wiener_u8(b8, 64, (ktv_bytes_ro){lr_tmp8, sizeof(lr_tmp8)}, (ktv_u16_rw){lr_hor16, 70 * 256}, 0, 0, 35, 19, (ktv_i16_ro){w_fh, 8}, (ktv_i16_ro){w_fv, 8});
    ktv_av1_lr_wiener_u16(b16, 64, (ktv_u16_ro){lr_tmp16, 70 * 262}, (ktv_u16_rw){lr_hor16, 70 * 256}, 0, 0, 35, 19, (ktv_i16_ro){w_fh, 8}, (ktv_i16_ro){w_fv, 8}, 10);
    ktv_av1_lr_sgr_u8(b8, 64, (ktv_bytes_ro){lr_tmp8, sizeof(lr_tmp8)}, (ktv_i32_rw){lr_sumsq, 70 * 262}, (ktv_i32_rw){lr_sum, 70 * 262}, (ktv_i32_rw){lr_d0, 70 * 262}, (ktv_i32_rw){lr_d1, 70 * 262}, 0, 0, 35, 19, 10, 5, 16, 16);
    ktv_av1_lr_sgr_u8(b8, 64, (ktv_bytes_ro){lr_tmp8, sizeof(lr_tmp8)}, (ktv_i32_rw){lr_sumsq, 70 * 262}, (ktv_i32_rw){lr_sum, 70 * 262}, (ktv_i32_rw){lr_d0, 70 * 262}, (ktv_i32_rw){lr_d1, 70 * 262}, 0, 0, 35, 19, 0, 5, 0, 16);
    ktv_av1_lr_sgr_u8(b8, 64, (ktv_bytes_ro){lr_tmp8, sizeof(lr_tmp8)}, (ktv_i32_rw){lr_sumsq, 70 * 262}, (ktv_i32_rw){lr_sum, 70 * 262}, (ktv_i32_rw){lr_d0, 70 * 262}, (ktv_i32_rw){lr_d1, 70 * 262}, 0, 0, 35, 19, 10, 0, 16, 0);
    ktv_av1_lr_sgr_u16(b16, 64, (ktv_u16_ro){lr_tmp16, 70 * 262}, (ktv_i32_rw){lr_sumsq, 70 * 262}, (ktv_i32_rw){lr_sum, 70 * 262}, (ktv_i32_rw){lr_d0, 70 * 262}, (ktv_i32_rw){lr_d1, 70 * 262}, 0, 0, 35, 19, 10, 5, 16, 16, 10);

    // Task 1 & 2 MT shared decode + parallel post-filter tests (u8 & u16)
    uint8_t prev_seg[256], cur_seg[256], lf_lvl[4 * 256], tx_re_y[64], tx_re_uv[64], actx_y[64], actx_uv[64], lf_cdef[8], lr_units[216], rp_ref[9 * 64];
    uint16_t lf_masks[672], fy[384] = {1}, fuv[256] = {1}, nsm[32] = {3};
    uint32_t rp_mv[9 * 64] = {0};
    memset(prev_seg, 1, sizeof(prev_seg)); memset(cur_seg, 2, sizeof(cur_seg));
    memset(lf_lvl, 16, sizeof(lf_lvl)); memset(tx_re_y, 1, sizeof(tx_re_y)); memset(tx_re_uv, 1, sizeof(tx_re_uv));
    memset(actx_y, 1, sizeof(actx_y)); memset(actx_uv, 1, sizeof(actx_uv)); memset(rp_ref, 1, sizeof(rp_ref));
    uint8_t post_y8[4096], post_u8[1024], post_v8[1024], pre_y8[4096], pre_u8[1024], pre_v8[1024];
    uint16_t post_y16[4096], post_u16[1024], post_v16[1024], pre_y16[4096], pre_u16[1024], pre_v16[1024];
    memset(post_y8, 128, sizeof(post_y8)); memset(post_u8, 128, sizeof(post_u8)); memset(post_v8, 128, sizeof(post_v8));
    memset(pre_y8, 128, sizeof(pre_y8)); memset(pre_u8, 128, sizeof(pre_u8)); memset(pre_v8, 128, sizeof(pre_v8));
    for (int i = 0; i < 4096; i++) { post_y16[i] = 512; pre_y16[i] = 512; }
    for (int i = 0; i < 1024; i++) { post_u16[i] = 512; post_v16[i] = 512; pre_u16[i] = 512; pre_v16[i] = 512; }
    uint8_t lr_u[108]; memset(lr_u, 255, sizeof(lr_u)); lr_u[0] = 2; lr_u[1] = 1; lr_u[4] = 1;
    uint8_t rslots[3] = {0, 1, 2};
    int32_t tile_sb[2] = {0, 1}, cdef_s[8] = {10, 0, 0, 0, 0, 0, 0, 0};

    ktv_av1_mt_begin_frame(ctx, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 0, 64, 32, 8, 1);
    ktv_av1_mt_setup_tile_bufs(ctx, (ktv_bytes_ro){prev_seg, 256}, (ktv_bytes_rw){cur_seg, 256}, (ktv_bytes_rw){lf_lvl, 1024},
        (ktv_bytes_rw){tx_re_y, 64}, (ktv_bytes_rw){tx_re_uv, 64}, (ktv_bytes_rw){actx_y, 64}, (ktv_bytes_rw){actx_uv, 64},
        (ktv_u16_rw){lf_masks, 672}, (ktv_bytes_rw){lf_cdef, 4}, (ktv_bytes_rw){lr_units, 108},
        (ktv_u32_rw){rp_mv, 9 * 64}, (ktv_bytes_rw){rp_ref, 9 * 64}, 16, 32, 8, 64, 1, 1, 1, 1, 1, 1, 1, 8, 8);
    ktv_av1_mt_setup_post_bufs(ctx, (ktv_bytes_rw){post_y8, 4096}, (ktv_bytes_rw){post_u8, 1024}, (ktv_bytes_rw){post_v8, 1024},
        (ktv_u16_rw){post_y16, 4096}, (ktv_u16_rw){post_u16, 1024}, (ktv_u16_rw){post_v16, 1024},
        (ktv_bytes_rw){pre_y8, 4096}, (ktv_bytes_rw){pre_u8, 1024}, (ktv_bytes_rw){pre_v8, 1024},
        (ktv_u16_rw){pre_y16, 4096}, (ktv_u16_rw){pre_u16, 1024}, (ktv_u16_rw){pre_v16, 1024});
    ktv_av1_mt_pull_seg_u8(ctx, (ktv_bytes_rw){cur_seg, 256}, 0, 0, 8, 8);
    ktv_av1_mt_commit_seg_u8(ctx, (ktv_bytes_ro){prev_seg, 256}, 0, 0, 8, 8);
    ktv_av1_mt_commit_lf_level(ctx, (ktv_bytes_ro){lf_lvl, 1024}, 0, 0, 8, 8, 0);
    ktv_av1_mt_commit_lf_level(ctx, (ktv_bytes_ro){lf_lvl, 1024}, 0, 0, 4, 4, 2);
    ktv_av1_mt_commit_tx_re(ctx, (ktv_bytes_ro){tx_re_y, 64}, (ktv_bytes_ro){tx_re_uv, 64}, 0, 0, 8, 1);
    ktv_av1_mt_commit_actx_slice(ctx, 0, 0, 0, 16, (ktv_bytes_ro){actx_y, 64}, (ktv_bytes_ro){actx_uv, 64});
    ktv_av1_mt_commit_lf_sb(ctx, 0, (ktv_u16_ro){fy, 384}, (ktv_u16_ro){fuv, 256}, (ktv_u16_ro){nsm, 32}, 0, -1, -1, -1);
    ktv_av1_mt_commit_lr_sb(ctx, 0, (ktv_bytes_ro){lr_u, 108});
    ktv_av1_mt_pull_tmv_tile(ctx, (ktv_u32_rw){rp_mv, 9 * 64}, (ktv_bytes_rw){rp_ref, 9 * 64}, (ktv_bytes_ro){rslots, 3}, 1, 0, 8, 0, 8);
    ktv_av1_mt_commit_tmv_rect(ctx, (ktv_u32_ro){rp_mv, 9 * 64}, (ktv_bytes_ro){rp_ref, 9 * 64}, 0, 8, 0, 8);
    ktv_av1_mt_lf_setup(ctx, 8, 8, 1, 0, 1, 1, 5, (ktv_i32_ro){tile_sb, 2}, (ktv_i32_ro){tile_sb, 2});
    ktv_av1_mt_lf_v_worker_run(ctx);
    ktv_av1_mt_lf_h_worker_run(ctx);
    ktv_av1_mt_cdef_setup(ctx, 32, 32, 8, 8, 4, 0, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8});
    ktv_av1_mt_cdef_worker_run(ctx);
    ktv_av1_mt_lr_setup(ctx, 0, 32, 32, 1, 7, 0, 6, 6, 2, 2, 2);
    ktv_av1_mt_lr_worker_run(ctx, (ktv_bytes_rw){lr_tmp8, sizeof(lr_tmp8)}, (ktv_u16_rw){lr_tmp16, 70 * 392}, (ktv_u16_rw){lr_hor16, 70 * 392},
        (ktv_i32_rw){lr_sumsq, 68 * 392}, (ktv_i32_rw){lr_sum, 68 * 392}, (ktv_i32_rw){lr_d0, 64 * 392}, (ktv_i32_rw){lr_d1, 64 * 392});

    ktv_av1_mt_begin_frame(ctx, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 0, 64, 32, 10, 1);
    ktv_av1_mt_lf_setup(ctx, 8, 8, 1, 0, 1, 1, 5, (ktv_i32_ro){tile_sb, 2}, (ktv_i32_ro){tile_sb, 2});
    ktv_av1_mt_lf_v_worker_run(ctx);
    ktv_av1_mt_lf_h_worker_run(ctx);
    ktv_av1_mt_cdef_setup(ctx, 32, 32, 8, 8, 4, 1, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8});
    ktv_av1_mt_cdef_worker_run(ctx);
    ktv_av1_mt_lr_setup(ctx, 0, 32, 32, 1, 7, 1, 6, 6, 2, 2, 2);
    ktv_av1_mt_lr_worker_run(ctx, (ktv_bytes_rw){lr_tmp8, sizeof(lr_tmp8)}, (ktv_u16_rw){lr_tmp16, 70 * 392}, (ktv_u16_rw){lr_hor16, 70 * 392},
        (ktv_i32_rw){lr_sumsq, 68 * 392}, (ktv_i32_rw){lr_sum, 68 * 392}, (ktv_i32_rw){lr_d0, 64 * 392}, (ktv_i32_rw){lr_d1, 64 * 392});

    // Wave D AV1 MT tile dispatch, MT MC, DC-add, CDEF frame, and fused PF worker tests
    int32_t av1_meta[32] = {0}, av1_meta_out[32] = {0};
    av1_meta[0] = 2; // tdesc_base
    av1_meta[2 + 6] = 0; av1_meta[2 + 8] = 10;
    av1_meta[12 + 6] = 10; av1_meta[12 + 8] = 28;
    uint16_t in_cdf[64] = {100, 200}, out_cdf[64] = {0}, cdf_pull[64] = {0};
    uint8_t av1_pkt[32], av1_tile_dst[32];
    for (int i = 0; i < 32; i++) av1_pkt[i] = (uint8_t)(i + 5);
    ktv_av1_mt_setup_frame_ro(ctx, (ktv_i32_ro){av1_meta, 32}, (ktv_u16_ro){in_cdf, 64}, (ktv_u16_rw){out_cdf, 64}, (ktv_bytes_ro){av1_pkt, 32}, 2);
    assert(ktv_av1_mt_next_tile(ctx) == 1); // longest tile first
    assert(ktv_av1_mt_next_tile(ctx) == 0);
    assert(ktv_av1_mt_next_tile(ctx) == -1);
    assert(ktv_av1_mt_has_tile_err(ctx) == 0);
    ktv_av1_mt_mark_tile_err(ctx);
    assert(ktv_av1_mt_has_tile_err(ctx) == 1);
    assert(ktv_av1_mt_has_out_cdf(ctx) == 0);
    assert(ktv_av1_mt_pull_meta(ctx, (ktv_i32_rw){av1_meta_out, 32}) == 1);
    assert(ktv_av1_mt_pull_in_cdf(ctx, (ktv_u16_rw){cdf_pull, 64}) == 1 && cdf_pull[1] == 200);
    ktv_av1_mt_commit_out_cdf(ctx, (ktv_u16_ro){in_cdf, 64});
    assert(ktv_av1_mt_has_out_cdf(ctx) == 1);
    assert(ktv_av1_mt_pull_tile_bytes(ctx, 10, 28, (ktv_bytes_rw){av1_tile_dst, 32}) == 1);

    ktv_av1_mt_begin_frame(ctx, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 1, 64, 32, 8, 1);
    ktv_av1_mt_mc_put_u8(ctx, 0, 0, b8, y_cap, 64, 35, 19, 3, 3, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_bytes_rw){emu8, sizeof(emu8)});
    ktv_av1_mt_mc_prep_u8(ctx, 0, 0, tmp16_rw, 35, 19, 0, 0, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_bytes_rw){emu8, sizeof(emu8)});
    ktv_av1_mt_begin_frame(ctx, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 1, 64, 32, 10, 1);
    ktv_av1_mt_mc_put_u16(ctx, 0, 0, b16, y_cap, 64, 35, 19, 3, 3, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_u16_rw){emu16, 4096}, 10, 1023);
    ktv_av1_mt_mc_prep_u16(ctx, 0, 0, tmp16_rw, 35, 19, 0, 0, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_u16_rw){emu16, 4096}, 10, 8192);

    coeff[0] = 64;
    ktv_av1_dc_add_u8(b8, 0, 64, (ktv_i32_rw){coeff, 1024}, 16, 8, 1, 1);
    coeff[0] = 64;
    ktv_av1_dc_add_u16(b16, 0, 64, (ktv_i32_rw){coeff, 1024}, 16, 16, 2, 0, 10);

    uint8_t cdef_idx[16] = {0};
    ktv_av1_cdef_frame_u8(b8, bu8, bv8, (ktv_bytes_ro){post_y8, 4096}, (ktv_bytes_ro){post_u8, 1024}, (ktv_bytes_ro){post_v8, 1024},
        64, 32, 32, 32, 8, 8, 1, 1, 1, 4, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8},
        (ktv_bytes_ro){cdef_idx, 16}, (ktv_u16_ro){nsm, 32}, 1, 1);
    ktv_av1_cdef_frame_u16(b16, bu16, bv16, (ktv_u16_ro){post_y16, 4096}, (ktv_u16_ro){post_u16, 1024}, (ktv_u16_ro){post_v16, 1024},
        64, 32, 32, 32, 8, 8, 1, 1, 1, 4, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8},
        (ktv_bytes_ro){cdef_idx, 16}, (ktv_u16_ro){nsm, 32}, 1, 1, 10);

    ktv_av1_mt_begin_frame(ctx, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 0, 64, 32, 8, 1);
    ktv_av1_mt_pf_setup(ctx, 1, 1, 1, 8, 8, 1, 0, 1, 1, 5, (ktv_i32_ro){tile_sb, 2}, (ktv_i32_ro){tile_sb, 2},
        1, 32, 32, 4, 0, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8}, 32, 16,
        1, 0, 32, 32, 1, 7, 0, 6, 6, 2, 2, 2, 32, 16);
    ktv_av1_mt_pf_worker_run(ctx, (ktv_bytes_rw){lr_tmp8, sizeof(lr_tmp8)}, (ktv_u16_rw){lr_tmp16, 70 * 392}, (ktv_u16_rw){lr_hor16, 70 * 392},
        (ktv_i32_rw){lr_sumsq, 68 * 392}, (ktv_i32_rw){lr_sum, 68 * 392}, (ktv_i32_rw){lr_d0, 64 * 392}, (ktv_i32_rw){lr_d1, 64 * 392});
    ktv_av1_mt_pf_barrier_wait(ctx, 6);

    ktv_av1_mt_free_ctx(ctx);

    int32_t cpus = ktv_cpu_count();
    assert(cpus >= 1 && cpus <= 64);

    // Adversarial inputs
    ktv_bytes_rw n_rw = {NULL, 4096};
    ktv_bytes_ro n_ro = {NULL, 4096};
    ktv_u16_rw n_rw16 = {NULL, 4096};
    ktv_u16_ro n_ro16 = {NULL, 4096};
    ktv_av1_mt_free_ctx(-1);
    ktv_av1_mt_free_ctx(9999);
    ktv_av1_mt_begin_frame(-1, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 0, 64, 32, 8, 1);
    ktv_av1_mt_begin_frame(9999, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 0, 64, 32, 8, 1);
    ktv_av1_mt_begin_frame(ctx, b8, bu8, bv8, b16, bu16, bv16, INT64_MAX, uv_cap, 2, 64, 32, 8, 1);
    ktv_av1_mt_emu_edge_u8(-1, 0, 0, 8, 8, 16, 16, 0, 0, b8, 64);
    ktv_av1_mt_emu_edge_u8(9999, 0, 0, 8, 8, 16, 16, 0, 0, b8, 64);
    ktv_av1_mt_emu_edge_u8(ctx, 0, 9, 8, 8, 16, 16, 0, 0, b8, 64);
    ktv_av1_mt_emu_edge_u16(ctx, -1, 0, 8, 8, 16, 16, 0, 0, b16, 64, 32);
    ktv_av1_mt_commit_tile_rect_u8(-1, 0, n_ro, 0, 64, 0, 0, 8, 8);
    ktv_av1_mt_commit_tile_rect_u16(9999, 0, n_ro16, 0, 64, 0, 0, 8, 8);

    ktv_av1_mc_put_u8(n_rw, 0, 64, (ktv_bytes_ro){emu8, sizeof(emu8)}, 0, 24, 8, 8, -1, -1, mid_rw);
    ktv_av1_mc_put_u8(b8, 0, 64, n_ro, 0, 24, 8, 8, -1, -1, mid_rw);
    ktv_av1_mc_put_u8(b8, 0, 64, (ktv_bytes_ro){emu8, 1}, 0, 24, 8, 8, 8, 8, mid_rw);
    ktv_av1_mc_put_u8(b8, 0, 64, (ktv_bytes_ro){emu8, sizeof(emu8)}, 3 * 24 + 3, 24, 8, 8, 9999, -1, mid_rw);
    ktv_av1_mc_prep_u8(tmp16_rw, (ktv_bytes_ro){emu8, sizeof(emu8)}, -5, 24, 8, 8, 8, -1, mid_rw);
    ktv_av1_mc_put_u16(n_rw16, 0, 64, (ktv_u16_ro){emu16, 4096}, 0, 24, 8, 8, -1, -1, mid_rw, 1023);
    ktv_av1_mc_prep_u16(tmp16_rw, (ktv_u16_ro){emu16, 1}, 0, 24, 8, 8, 8, 8, mid_rw, 0);

    ktv_av1_inv_txfm_add_u8(b8, 0, 0, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 8, 8, 1, 1, 0, 0, 1, 0, 0);
    ktv_av1_inv_txfm_add_u8(b8, 0, 64, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 8, 8, 5, 1, 0, 0, 1, 0, 0);
    ktv_av1_inv_txfm_add_u8(b8, 0, 64, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 8, 8, 1, 1, 0, 0, 1, 0, 99);
    ktv_av1_inv_txfm_add_u16(b16, INT64_MAX - 8, 64, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 8, 8, 1, 1, 0, 0, 1, 0, 0, 32);
    assert(ktv_av1_cdef_find_dir_u8(n_ro, 0, 64, (ktv_i32_rw){var_out, 1}) == 0);
    assert(ktv_av1_cdef_find_dir_u8((ktv_bytes_ro){py8, sizeof(py8)}, INT64_MAX - 8, 64, (ktv_i32_rw){var_out, 1}) == 0);
    assert(ktv_av1_cdef_find_dir_u8((ktv_bytes_ro){py8, sizeof(py8)}, 0, 0, (ktv_i32_rw){var_out, 1}) == 0);
    ktv_av1_cdef_filter_block_u8(b8, (ktv_bytes_ro){py8, sizeof(py8)}, 64, 0, 0, 16, 16, 35, 19, 10, 4, 0, 4);
    ktv_av1_cdef_filter_block_u8(b8, (ktv_bytes_ro){py8, sizeof(py8)}, 64, 0, 0, 8, 8, 35, 19, 10, 4, 99, 4);
    ktv_av1_loop_filter_edge_u8(n_rw, 8, 1, 64, 20, 10, 2, 16);
    ktv_av1_loop_filter_edge_u8(b8, 8, 1, -64, 20, 10, 2, 16);
    ktv_av1_loop_filter_edge_u8(b8, INT64_MAX - 8, 1, 64, 20, 10, 2, 16);

    // Adversarial u16 CDEF / LF / LR calls
    assert(ktv_av1_cdef_find_dir_u16(n_ro16, 0, 64, (ktv_i32_rw){var_out, 1}, 2) == 0);
    assert(ktv_av1_cdef_find_dir_u16((ktv_u16_ro){py16, 4096}, INT64_MAX - 8, 64, (ktv_i32_rw){var_out, 1}, 2) == 0);
    assert(ktv_av1_cdef_find_dir_u16((ktv_u16_ro){py16, 4096}, 0, 0, (ktv_i32_rw){var_out, 1}, -1) == 0);
    ktv_av1_cdef_filter_block_u16(n_rw16, (ktv_u16_ro){py16, 4096}, 64, 0, 0, 8, 8, 35, 19, 40, 16, 0, 6, 2, 1023);
    ktv_av1_cdef_filter_block_u16(b16, (ktv_u16_ro){py16, 4096}, 64, 0, 0, 16, 16, 35, 19, 40, 16, 0, 6, 2, 1023);
    ktv_av1_cdef_filter_block_u16(b16, (ktv_u16_ro){py16, 4096}, 64, 0, 0, 8, 8, 35, 19, 40, 16, 99, 6, 2, 1023);
    ktv_av1_loop_filter_edge_u16(n_rw16, 8, 1, 64, 20, 10, 2, 16, 4, 1023);
    ktv_av1_loop_filter_edge_u16(b16, 8, 1, -64, 20, 10, 2, 16, 4, 1023);
    ktv_av1_loop_filter_edge_u16(b16, INT64_MAX - 8, 1, 64, 20, 10, 2, 16, 4, 1023);
    ktv_av1_lr_pad_u8(n_rw, n_ro, n_ro, 64, 0, 0, 35, 19, 35, 19, 0, 0);
    ktv_av1_lr_pad_u16(n_rw16, n_ro16, n_ro16, 64, 0, 0, 35, 19, 35, 19, 0, 0);
    ktv_av1_lr_wiener_u8(n_rw, 64, n_ro, (ktv_u16_rw){NULL, 0}, 0, 0, 35, 19, (ktv_i16_ro){w_fh, 8}, (ktv_i16_ro){w_fv, 8});
    ktv_av1_lr_wiener_u16(n_rw16, 64, n_ro16, (ktv_u16_rw){NULL, 0}, 0, 0, 35, 19, (ktv_i16_ro){w_fh, 8}, (ktv_i16_ro){w_fv, 8}, 10);
    ktv_av1_lr_wiener_u16(b16, 64, (ktv_u16_ro){lr_tmp16, 70 * 262}, (ktv_u16_rw){lr_hor16, 70 * 256}, 0, 0, 35, 19, (ktv_i16_ro){w_fh, 8}, (ktv_i16_ro){w_fv, 8}, 99);
    ktv_av1_lr_sgr_u8(n_rw, 64, n_ro, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, 0, 0, 35, 19, 10, 5, 16, 16);
    ktv_av1_lr_sgr_u8(b8, 64, (ktv_bytes_ro){lr_tmp8, sizeof(lr_tmp8)}, (ktv_i32_rw){lr_sumsq, 70 * 262}, (ktv_i32_rw){lr_sum, 70 * 262}, (ktv_i32_rw){lr_d0, 70 * 262}, (ktv_i32_rw){lr_d1, 70 * 262}, 0, 0, 999, 19, 10, 5, 16, 16);
    ktv_av1_lr_sgr_u16(n_rw16, 64, n_ro16, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, 0, 0, 35, 19, 10, 5, 16, 16, 10);

    // Adversarial MT shared & postfilter calls
    ktv_av1_mt_setup_tile_bufs(-1, n_ro, n_rw, n_rw, n_rw, n_rw, n_rw, n_rw, (ktv_u16_rw){NULL, 0}, n_rw, n_rw, (ktv_u32_rw){NULL, 0}, n_rw, 16, 32, 8, 64, 1, 1, 1, 1, 1, 1, 1, 8, 8);
    ktv_av1_mt_pull_seg_u8(ctx, n_rw, 0, 0, 8, 8);
    ktv_av1_mt_commit_seg_u8(ctx, n_ro, 0, 0, 8, 8);
    ktv_av1_mt_commit_lf_level(ctx, n_ro, 0, 0, 8, 8, 1);
    ktv_av1_mt_commit_tx_re(ctx, n_ro, n_ro, -1, 0, 8, 1);
    ktv_av1_mt_commit_actx_slice(ctx, 0, 99, 0, 16, n_ro, n_ro);
    ktv_av1_mt_commit_lf_sb(ctx, 99, (ktv_u16_ro){fy, 384}, (ktv_u16_ro){fuv, 256}, (ktv_u16_ro){nsm, 32}, 0, 0, 0, 0);
    ktv_av1_mt_commit_lr_sb(ctx, 99, n_ro);
    ktv_av1_mt_pull_tmv_tile(ctx, (ktv_u32_rw){NULL, 0}, n_rw, n_ro, 9, 0, 8, 0, 8);
    ktv_av1_mt_commit_tmv_rect(ctx, (ktv_u32_ro){NULL, 0}, n_ro, 0, 8, 0, 8);
    ktv_av1_mt_lf_setup(ctx, 999, 8, 1, 0, 1, 1, 5, (ktv_i32_ro){tile_sb, 2}, (ktv_i32_ro){tile_sb, 2});
    ktv_av1_mt_lf_v_worker_run(-1);
    ktv_av1_mt_lf_h_worker_run(9999);
    ktv_av1_mt_cdef_setup(ctx, 32, 32, 999, 8, 4, 0, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8});
    ktv_av1_mt_cdef_worker_run(-1);
    ktv_av1_mt_lr_setup(ctx, 99, 32, 32, 1, 7, 0, 6, 6, 2, 2, 2);
    ktv_av1_mt_lr_worker_run(-1, n_rw, n_rw16, n_rw16, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0});

    // Adversarial Wave D AV1 calls
    ktv_av1_mt_setup_frame_ro(-1, (ktv_i32_ro){av1_meta, 32}, (ktv_u16_ro){in_cdf, 64}, (ktv_u16_rw){out_cdf, 64}, (ktv_bytes_ro){av1_pkt, 32}, 2);
    ktv_av1_mt_setup_frame_ro(ctx, (ktv_i32_ro){NULL, 0}, (ktv_u16_ro){in_cdf, 64}, (ktv_u16_rw){out_cdf, 64}, (ktv_bytes_ro){av1_pkt, 32}, 2);
    assert(ktv_av1_mt_next_tile(-1) == -1);
    assert(ktv_av1_mt_next_tile(ctx) == -1);
    ktv_av1_mt_mark_tile_err(-1);
    assert(ktv_av1_mt_has_tile_err(-1) == 1);
    assert(ktv_av1_mt_has_out_cdf(-1) == 0);
    assert(ktv_av1_mt_pull_meta(-1, (ktv_i32_rw){av1_meta_out, 32}) == 0);
    assert(ktv_av1_mt_pull_meta(ctx, (ktv_i32_rw){NULL, 32}) == 0);
    assert(ktv_av1_mt_pull_in_cdf(-1, (ktv_u16_rw){cdf_pull, 64}) == 0);
    ktv_av1_mt_commit_out_cdf(-1, (ktv_u16_ro){in_cdf, 64});
    assert(ktv_av1_mt_pull_tile_bytes(-1, 0, 4, (ktv_bytes_rw){av1_tile_dst, 32}) == 0);
    assert(ktv_av1_mt_pull_tile_bytes(ctx, -1, 4, (ktv_bytes_rw){av1_tile_dst, 32}) == 0);
    ktv_av1_mt_mc_put_u8(-1, 0, 0, b8, 0, 64, 35, 19, 0, 0, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_bytes_rw){emu8, sizeof(emu8)});
    ktv_av1_mt_mc_prep_u8(-1, 0, 0, tmp16_rw, 35, 19, 0, 0, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_bytes_rw){emu8, sizeof(emu8)});
    ktv_av1_mt_mc_put_u16(-1, 0, 0, b16, 0, 64, 35, 19, 0, 0, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_u16_rw){emu16, 4096}, 10, 1023);
    ktv_av1_mt_mc_prep_u16(-1, 0, 0, tmp16_rw, 35, 19, 0, 0, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_u16_rw){emu16, 4096}, 10, 8192);
    ktv_av1_dc_add_u8(n_rw, 0, 64, (ktv_i32_rw){coeff, 1024}, 8, 8, 1, 0);
    ktv_av1_dc_add_u8(b8, INT64_MAX - 8, 64, (ktv_i32_rw){coeff, 1024}, 8, 8, 1, 0);
    ktv_av1_dc_add_u8(b8, 0, 64, (ktv_i32_rw){coeff, 0}, 8, 8, 1, 0);
    ktv_av1_dc_add_u16(n_rw16, 0, 64, (ktv_i32_rw){coeff, 1024}, 8, 8, 1, 0, 10);
    ktv_av1_dc_add_u16(b16, INT64_MAX - 8, 64, (ktv_i32_rw){coeff, 1024}, 8, 8, 1, 0, 10);
    ktv_av1_dc_add_u16(b16, 0, 64, (ktv_i32_rw){coeff, 1024}, 8, 8, 99, 0, 10);
    ktv_av1_cdef_frame_u8(n_rw, bu8, bv8, (ktv_bytes_ro){post_y8, 4096}, (ktv_bytes_ro){post_u8, 1024}, (ktv_bytes_ro){post_v8, 1024},
        64, 32, 32, 32, 8, 8, 1, 1, 1, 4, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8},
        (ktv_bytes_ro){cdef_idx, 16}, (ktv_u16_ro){nsm, 32}, 1, 1);
    ktv_av1_cdef_frame_u8(b8, bu8, bv8, (ktv_bytes_ro){post_y8, 4096}, (ktv_bytes_ro){post_u8, 1024}, (ktv_bytes_ro){post_v8, 1024},
        64, 32, 32, 32, 8, 8, 1, 1, 1, 99, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8},
        (ktv_bytes_ro){cdef_idx, 16}, (ktv_u16_ro){nsm, 32}, 1, 1);
    ktv_av1_cdef_frame_u16(n_rw16, bu16, bv16, (ktv_u16_ro){post_y16, 4096}, (ktv_u16_ro){post_u16, 1024}, (ktv_u16_ro){post_v16, 1024},
        64, 32, 32, 32, 8, 8, 1, 1, 1, 4, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8},
        (ktv_bytes_ro){cdef_idx, 16}, (ktv_u16_ro){nsm, 32}, 1, 1, 8);
    ktv_av1_cdef_frame_u16(b16, bu16, bv16, (ktv_u16_ro){post_y16, 4096}, (ktv_u16_ro){post_u16, 1024}, (ktv_u16_ro){post_v16, 1024},
        64, 32, 32, 32, 8, 8, 1, 1, 1, 4, (ktv_i32_ro){cdef_s, 2}, (ktv_i32_ro){cdef_s, 8},
        (ktv_bytes_ro){cdef_idx, 16}, (ktv_u16_ro){nsm, 32}, 1, 1, 10);
    ktv_av1_mt_pf_setup(-1, 1, 1, 1, 8, 8, 1, 0, 1, 1, 5, (ktv_i32_ro){tile_sb, 2}, (ktv_i32_ro){tile_sb, 2},
        1, 32, 32, 4, 0, (ktv_i32_ro){cdef_s, 8}, (ktv_i32_ro){cdef_s, 8}, 32, 16,
        1, 0, 32, 32, 1, 7, 0, 6, 6, 2, 2, 2, 32, 16);
    ktv_av1_mt_pf_barrier_wait(-1, 0);
    ktv_av1_mt_pf_barrier_wait(ctx, 99);
    ktv_av1_mt_pf_worker_run(-1, n_rw, n_rw16, n_rw16, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0}, (ktv_i32_rw){NULL, 0});

    // Wave F AV1 LF-lvl fill, intra/CfL prediction, compound, and blend kernels (valid + adversarial)
    uint8_t av1_edge8[260], av1_smw[128], av1_mask[64 * 64], av1_tmp8[64 * 64];
    uint16_t av1_edge16[260], av1_tmp16[64 * 64];
    int16_t av1_t1[64 * 64], av1_t2[64 * 64], av1_ac[64 * 64];
    memset(av1_edge8, 120, sizeof(av1_edge8));
    memset(av1_smw, 32, sizeof(av1_smw));
    memset(av1_mask, 32, sizeof(av1_mask));
    memset(av1_tmp8, 140, sizeof(av1_tmp8));
    for (int i = 0; i < 260; i++) av1_edge16[i] = 512;
    for (int i = 0; i < 64 * 64; i++) { av1_tmp16[i] = 520; av1_t1[i] = 4096; av1_t2[i] = 4200; av1_ac[i] = 24; }

    ktv_av1_fill_lf_lvl_plane((ktv_bytes_rw){lf_lvl, sizeof(lf_lvl)}, 16, 1, 1, 8, 4, 14, 12, 0);
    ktv_av1_fill_lf_lvl_plane((ktv_bytes_rw){lf_lvl, sizeof(lf_lvl)}, 16, 0, 0, 2, 2, 10, 8, 2);
    int modes[7] = {0, 1, 2, 6, 7, 8, 9};
    for (int mi = 0; mi < 7; mi++) {
        ktv_av1_intra_pred_u8(b8, 0, 64, (ktv_bytes_ro){av1_edge8, sizeof(av1_edge8)}, 16, 16, modes[mi], 128, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)});
        ktv_av1_intra_pred_u8(b8, 0, 64, (ktv_bytes_ro){av1_edge8, sizeof(av1_edge8)}, 4, 4, modes[mi], 128, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)});
        ktv_av1_intra_pred_u16(b16, 0, 64, (ktv_u16_ro){av1_edge16, 260}, 16, 16, modes[mi], 512, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)}, 1023);
        ktv_av1_intra_pred_u16(b16, 0, 64, (ktv_u16_ro){av1_edge16, 260}, 4, 4, modes[mi], 512, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)}, 1023);
    }
    ktv_av1_cfl_pred_u8(b8, 0, 64, (ktv_i16_ro){av1_ac, 64 * 64}, 16, 8, 128, -4);
    ktv_av1_cfl_pred_u8(b8, 0, 64, (ktv_i16_ro){av1_ac, 64 * 64}, 4, 4, 128, 8);
    ktv_av1_cfl_pred_u16(b16, 0, 64, (ktv_i16_ro){av1_ac, 64 * 64}, 16, 8, 512, -4, 1023);
    ktv_av1_cfl_pred_u16(b16, 0, 64, (ktv_i16_ro){av1_ac, 64 * 64}, 4, 4, 512, 8, 1023);

    ktv_av1_comp_avg_u8(b8, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 16, 8);
    ktv_av1_comp_avg_u8(b8, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 4, 4);
    ktv_av1_comp_w_avg_u8(b8, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 16, 8, 6);
    ktv_av1_comp_w_avg_u8(b8, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 4, 4, 12);
    ktv_av1_comp_mask_u8(b8, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 16, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 1);
    ktv_av1_comp_mask_u8(b8, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 4, 4, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 1);
    ktv_av1_blend_u8(b8, 0, 64, (ktv_bytes_ro){av1_tmp8, sizeof(av1_tmp8)}, 16, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 1);
    ktv_av1_blend_u8(b8, 0, 64, (ktv_bytes_ro){av1_tmp8, sizeof(av1_tmp8)}, 4, 4, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 1);

    ktv_av1_comp_avg_u16(b16, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 16, 8, 10);
    ktv_av1_comp_avg_u16(b16, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 4, 4, 10);
    ktv_av1_comp_w_avg_u16(b16, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 16, 8, 6, 10);
    ktv_av1_comp_w_avg_u16(b16, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 4, 4, 12, 10);
    ktv_av1_comp_mask_u16(b16, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 16, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 1, 10);
    ktv_av1_comp_mask_u16(b16, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 4, 4, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 1, 10);
    ktv_av1_blend_u16(b16, 0, 64, (ktv_u16_ro){av1_tmp16, 64 * 64}, 16, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 1, 10);
    ktv_av1_blend_u16(b16, 0, 64, (ktv_u16_ro){av1_tmp16, 64 * 64}, 4, 4, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 1, 10);

    // Adversarial Wave F AV1 calls
    ktv_av1_fill_lf_lvl_plane(n_rw, 16, 0, 0, 4, 4, 1, 1, 0);
    ktv_av1_fill_lf_lvl_plane((ktv_bytes_rw){lf_lvl, sizeof(lf_lvl)}, 16, -1, 0, 4, 4, 1, 1, 0);
    ktv_av1_fill_lf_lvl_plane((ktv_bytes_rw){lf_lvl, sizeof(lf_lvl)}, 16, 0, 0, 4, 4, 1, 1, 1);
    ktv_av1_fill_lf_lvl_plane((ktv_bytes_rw){lf_lvl, sizeof(lf_lvl)}, INT64_MAX, 0, 0, 4, 4, 1, 1, 0);
    ktv_av1_intra_pred_u8(n_rw, 0, 64, (ktv_bytes_ro){av1_edge8, sizeof(av1_edge8)}, 8, 8, 0, 128, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)});
    ktv_av1_intra_pred_u8(b8, INT64_MAX - 8, 64, (ktv_bytes_ro){av1_edge8, sizeof(av1_edge8)}, 8, 8, 1, 128, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)});
    ktv_av1_intra_pred_u8(b8, 0, 64, (ktv_bytes_ro){av1_edge8, 10}, 8, 8, 9, 128, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)});
    ktv_av1_intra_pred_u8(b8, 0, 64, (ktv_bytes_ro){av1_edge8, sizeof(av1_edge8)}, 8, 8, 6, 128, (ktv_bytes_ro){av1_smw, 2});
    ktv_av1_intra_pred_u16(n_rw16, 0, 64, (ktv_u16_ro){av1_edge16, 260}, 8, 8, 0, 512, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)}, 1023);
    ktv_av1_intra_pred_u16(b16, 0, 64, (ktv_u16_ro){av1_edge16, 260}, 8, 8, 0, 512, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)}, -1);
    ktv_av1_intra_pred_u16(b16, 0, 64, (ktv_u16_ro){av1_edge16, 10}, 8, 8, 6, 512, (ktv_bytes_ro){av1_smw, sizeof(av1_smw)}, 1023);
    ktv_av1_cfl_pred_u8(n_rw, 0, 64, (ktv_i16_ro){av1_ac, 64 * 64}, 8, 8, 128, 4);
    ktv_av1_cfl_pred_u8(b8, 0, 64, (ktv_i16_ro){av1_ac, 4}, 8, 8, 128, 4);
    ktv_av1_cfl_pred_u16(n_rw16, 0, 64, (ktv_i16_ro){av1_ac, 64 * 64}, 8, 8, 512, 4, 1023);
    ktv_av1_cfl_pred_u16(b16, INT64_MAX - 8, 64, (ktv_i16_ro){av1_ac, 64 * 64}, 8, 8, 512, 4, 1023);
    ktv_av1_comp_avg_u8(n_rw, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8);
    ktv_av1_comp_avg_u8(b8, 0, 64, (ktv_i16_ro){av1_t1, 4}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8);
    ktv_av1_comp_w_avg_u8(b8, INT64_MAX - 8, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, 8);
    ktv_av1_comp_mask_u8(b8, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, -1);
    ktv_av1_comp_mask_u8(b8, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, (ktv_bytes_ro){av1_mask, 4}, 0);
    ktv_av1_blend_u8(n_rw, 0, 64, (ktv_bytes_ro){av1_tmp8, sizeof(av1_tmp8)}, 8, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 0);
    ktv_av1_blend_u8(b8, 0, 64, (ktv_bytes_ro){av1_tmp8, 4}, 8, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 0);
    ktv_av1_comp_avg_u16(b16, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, 16);
    ktv_av1_comp_w_avg_u16(b16, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, 8, 7);
    ktv_av1_comp_mask_u16(b16, 0, 64, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, INT64_MAX - 8, 10);
    ktv_av1_blend_u16(b16, 0, 64, (ktv_u16_ro){av1_tmp16, 4}, 8, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 0, 10);

    // 32 new AV1 exports (emu_edge, pack_u16_le_plane, 16 zero-copy mt_*, 13 fm_*)
    ktv_av1_emu_edge_u8(20, 16, 35, 19, -3, -2, (ktv_bytes_rw){emu8, sizeof(emu8)}, 24, (ktv_bytes_ro){py8, sizeof(py8)}, 0, 64);
    assert(emu8[0] == py8[0]);
    ktv_av1_emu_edge_u16(20, 16, 35, 19, -3, -2, (ktv_u16_rw){emu16, 4096}, 24, (ktv_u16_ro){py16, 4096}, 0, 64, 1023);
    assert(emu16[0] == py16[0]);
    ktv_av1_emu_edge_u8(8, 8, 35, 19, INT64_MIN, INT64_MAX, (ktv_bytes_rw){emu8, sizeof(emu8)}, 24, (ktv_bytes_ro){py8, sizeof(py8)}, 0, 64);
    ktv_av1_emu_edge_u16(8, 8, 35, 19, INT64_MAX, INT64_MIN, (ktv_u16_rw){emu16, 4096}, 24, (ktv_u16_ro){py16, 4096}, 0, 64, 1023);
    ktv_av1_emu_edge_u8(8, 8, 35, 19, 0, 0, n_rw, 24, (ktv_bytes_ro){py8, sizeof(py8)}, 0, 64);
    ktv_av1_emu_edge_u16(8, 8, 35, 19, 0, 0, (ktv_u16_rw){emu16, 4096}, 24, (ktv_u16_ro){py16, 4096}, -1, 64, -1);

    uint16_t pk_src[3 * 41 + 5];
    uint8_t pk_dst[3 * 76];
    for (int i = 0; i < 3 * 41 + 5; i++) pk_src[i] = (uint16_t)((i * 37 + 900) & 0xFFFFu);
    memset(pk_dst, 0xAA, sizeof(pk_dst));
    ktv_av1_pack_u16_le_plane((ktv_bytes_rw){pk_dst, sizeof(pk_dst)}, 76, (ktv_u16_ro){pk_src, 3 * 41 + 5}, 5, 41, 37, 3);
    for (int r = 0; r < 3; r++) {
        for (int c = 0; c < 37; c++) {
            uint32_t got_v = (uint32_t)pk_dst[r * 76 + c * 2] | ((uint32_t)pk_dst[r * 76 + c * 2 + 1] << 8);
            assert(got_v == (uint32_t)(pk_src[5 + r * 41 + c] & 0x03FFu));
        }
    }
    ktv_av1_pack_u16_le_plane(n_rw, 76, (ktv_u16_ro){pk_src, 3 * 41}, 0, 41, 37, 3);
    ktv_av1_pack_u16_le_plane((ktv_bytes_rw){pk_dst, sizeof(pk_dst)}, 75, (ktv_u16_ro){pk_src, 3 * 41}, 0, 41, 37, 3);
    ktv_av1_pack_u16_le_plane((ktv_bytes_rw){pk_dst, sizeof(pk_dst)}, (INT64_MAX / 2) + 1, (ktv_u16_ro){pk_src, 3 * 41}, 0, 41, 37, 3);
    ktv_av1_pack_u16_le_plane((ktv_bytes_rw){pk_dst, sizeof(pk_dst)}, 72, (ktv_u16_ro){pk_src, 3 * 41}, 0, 41, 37, 3);
    ktv_av1_pack_u16_le_plane((ktv_bytes_rw){pk_dst, sizeof(pk_dst)}, 76, (ktv_u16_ro){pk_src, 3 * 41}, -1, 41, 37, 3);
    ktv_av1_pack_u16_le_plane((ktv_bytes_rw){pk_dst, sizeof(pk_dst)}, INT64_MAX, (ktv_u16_ro){pk_src, 3 * 41}, 0, 41, 37, 3);

    int64_t fctx = ktv_av1_mt_alloc_ctx();
    assert(fctx >= 0);
    ktv_av1_mt_begin_frame(fctx, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 1, 64, 32, 8, 1);
    ktv_av1_mt_setup_frame_ro(fctx, (ktv_i32_ro){av1_meta, 32}, (ktv_u16_ro){in_cdf, 64}, (ktv_u16_rw){out_cdf, 64}, (ktv_bytes_ro){av1_pkt, 32}, 1);
    ktv_av1_mt_setup_post_bufs(fctx, (ktv_bytes_rw){post_y8, 4096}, (ktv_bytes_rw){post_u8, 1024}, (ktv_bytes_rw){post_v8, 1024},
        (ktv_u16_rw){post_y16, 4096}, (ktv_u16_rw){post_u16, 1024}, (ktv_u16_rw){post_v16, 1024},
        (ktv_bytes_rw){pre_y8, 4096}, (ktv_bytes_rw){pre_u8, 1024}, (ktv_bytes_rw){pre_v8, 1024},
        (ktv_u16_rw){pre_y16, 4096}, (ktv_u16_rw){pre_u16, 1024}, (ktv_u16_rw){pre_v16, 1024});

    ktv_av1_mt_dst_write_u8(fctx, 0, 0, 0, 8, 8, 0, 0, 32, 32, (ktv_bytes_ro){av1_tmp8, sizeof(av1_tmp8)}, 0, 16);
    ktv_av1_mt_dst_read_u8(fctx, 0, 0, 0, 8, 8, 0, 0, 32, 32, (ktv_bytes_rw){av1_tmp8, sizeof(av1_tmp8)}, 0, 16);
    ktv_av1_mt_mc_put_dst_u8(fctx, 0, 0, 0, 0, 0, 0, 32, 32, 35, 19, 3, 3, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_bytes_rw){emu8, sizeof(emu8)});
    coeff[0] = 64;
    ktv_av1_mt_inv_txfm_add_dst_u8(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 8, 8, 1, 1, 0, 1, 1, 1, 3);
    coeff[0] = 64;
    ktv_av1_mt_dc_add_dst_u8(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i32_rw){coeff, 1024}, 8, 8, 1, 1);
    ktv_av1_mt_comp_avg_dst_u8(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8);
    ktv_av1_mt_comp_w_avg_dst_u8(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, 6);
    ktv_av1_mt_comp_mask_dst_u8(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 0);

    ktv_av1_mt_begin_frame(fctx, b8, bu8, bv8, b16, bu16, bv16, y_cap, uv_cap, 1, 64, 32, 10, 1);
    ktv_av1_mt_dst_write_u16(fctx, 0, 0, 0, 8, 8, 0, 0, 32, 32, (ktv_u16_ro){av1_tmp16, 64 * 64}, 0, 16);
    ktv_av1_mt_dst_read_u16(fctx, 0, 0, 0, 8, 8, 0, 0, 32, 32, (ktv_u16_rw){av1_tmp16, 64 * 64}, 0, 16);
    ktv_av1_mt_mc_put_dst_u16(fctx, 0, 0, 0, 0, 0, 0, 32, 32, 35, 19, 3, 3, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_u16_rw){emu16, 4096}, 10, 1023);
    coeff[0] = 64;
    ktv_av1_mt_inv_txfm_add_dst_u16(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 8, 8, 1, 1, 0, 1, 1, 1, 3, 10);
    coeff[0] = 64;
    ktv_av1_mt_dc_add_dst_u16(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i32_rw){coeff, 1024}, 8, 8, 1, 1, 10);
    ktv_av1_mt_comp_avg_dst_u16(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, 10);
    ktv_av1_mt_comp_w_avg_dst_u16(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, 6, 10);
    ktv_av1_mt_comp_mask_dst_u16(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, 0, 10);

    // Adversarial cross-tile / null / overflow calls on zero-copy MT wrappers
    ktv_av1_mt_dst_read_u8(fctx, 0, 28, 0, 8, 8, 0, 0, 32, 32, (ktv_bytes_rw){av1_tmp8, sizeof(av1_tmp8)}, 0, 16);
    ktv_av1_mt_dst_write_u8(-1, 0, 0, 0, 8, 8, 0, 0, 32, 32, (ktv_bytes_ro){av1_tmp8, sizeof(av1_tmp8)}, 0, 16);
    ktv_av1_mt_dst_read_u16(fctx, 9, 0, 0, 8, 8, 0, 0, 32, 32, (ktv_u16_rw){av1_tmp16, 64 * 64}, 0, 16);
    ktv_av1_mt_dst_write_u16(fctx, 0, INT64_MAX - 4, 0, 8, 8, 0, 0, 32, 32, (ktv_u16_ro){av1_tmp16, 64 * 64}, 0, 16);
    ktv_av1_mt_mc_put_dst_u8(fctx, 0, 0, 0, 0, 0, 0, 32, 32, 35, 19, INT64_MAX, 0, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_bytes_rw){emu8, sizeof(emu8)});
    ktv_av1_mt_mc_put_dst_u16(fctx, 0, 0, 0, 0, 0, 0, 32, 32, 35, 19, 0, INT64_MIN, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_u16_rw){emu16, 4096}, 10, 1023);
    ktv_av1_mt_inv_txfm_add_dst_u8(fctx, 0, -1, 0, 0, 0, 32, 32, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 8, 8, 1, 1, 0, 1, 1, 1, 3);
    ktv_av1_mt_inv_txfm_add_dst_u16(fctx, 0, 30, 0, 0, 0, 32, 32, (ktv_i32_rw){coeff, 1024}, (ktv_i32_rw){tmp32, 1024}, 8, 8, 1, 1, 0, 1, 1, 1, 3, 10);
    ktv_av1_mt_dc_add_dst_u8(fctx, 0, 0, 30, 0, 0, 32, 32, (ktv_i32_rw){coeff, 1024}, 8, 8, 1, 1);
    ktv_av1_mt_dc_add_dst_u16(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i32_rw){NULL, 0}, 8, 8, 1, 1, 10);
    ktv_av1_mt_comp_avg_dst_u8(fctx, 0, 28, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8);
    ktv_av1_mt_comp_w_avg_dst_u8(-1, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, 6);
    ktv_av1_mt_comp_mask_dst_u8(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, (ktv_bytes_ro){NULL, 0}, 0);
    ktv_av1_mt_comp_avg_dst_u16(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 4}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, 10);
    ktv_av1_mt_comp_w_avg_dst_u16(fctx, 0, 0, 28, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, 6, 10);
    ktv_av1_mt_comp_mask_dst_u16(fctx, 0, 0, 0, 0, 0, 32, 32, (ktv_i16_ro){av1_t1, 64 * 64}, (ktv_i16_ro){av1_t2, 64 * 64}, 8, 8, (ktv_bytes_ro){av1_mask, sizeof(av1_mask)}, INT64_MAX - 4, 10);

    // Frame-MT scheduler lifecycle + adversarial checks (13 ktv_av1_fm_* fns)
    int32_t rslots7[7] = {-1, -1, -1, -1, -1, -1, -1};
    int32_t rctxs7[7] = {-1, -1, -1, -1, -1, -1, -1};
    int64_t rgens7[7] = {0, 0, 0, 0, 0, 0, 0};
    int32_t tord[1] = {0}, out4[4] = {0};
    ktv_av1_fm_reset_queue();
    ktv_av1_fm_init_job(-1, 1, 64, -1, 0, (ktv_i32_ro){rslots7, 7}, (ktv_i32_ro){rctxs7, 7}, (ktv_i64_ro){rgens7, 7}, 1, 1, 1, 0, 0, 0, 0);
    ktv_av1_fm_init_job(fctx, 1, 64, -1, 0, (ktv_i32_ro){rslots7, 7}, (ktv_i32_ro){rctxs7, 7}, (ktv_i64_ro){rgens7, 7}, 1, 1, 99, 0, 0, 0, 0);
    ktv_av1_fm_init_job(fctx, 1, 64, -1, 0, (ktv_i32_ro){rslots7, 7}, (ktv_i32_ro){rctxs7, 7}, (ktv_i64_ro){rgens7, 7}, 1, 1, 1, 0, 0, 0, 0);
    ktv_av1_fm_enqueue_tiles(fctx, 1, (ktv_i32_ro){NULL, 1}, 1);
    ktv_av1_fm_enqueue_tiles(fctx, 1, (ktv_i32_ro){tord, 1}, 1);
    assert(ktv_av1_fm_pop_task((ktv_i32_rw){NULL, 4}) == 0);
    assert(ktv_av1_fm_pop_task((ktv_i32_rw){out4, 4}) == 1 && out4[0] == (int32_t)fctx);
    ktv_av1_fm_mark_cdf_ready(fctx, 999);
    ktv_av1_fm_mark_cdf_ready(fctx, 1);
    assert(ktv_av1_fm_wait_cdf(fctx, 1, (ktv_u16_rw){cdf_pull, 64}) == 1);
    assert(ktv_av1_fm_wait_cdf(-1, 1, (ktv_u16_rw){cdf_pull, 64}) == 0);
    ktv_av1_fm_sbrow_done(fctx, 1, 99, (ktv_bytes_rw){lr_tmp8, sizeof(lr_tmp8)}, (ktv_u16_rw){lr_tmp16, 70 * 392}, (ktv_u16_rw){lr_hor16, 70 * 392},
        (ktv_i32_rw){lr_sumsq, 68 * 392}, (ktv_i32_rw){lr_sum, 68 * 392}, (ktv_i32_rw){lr_d0, 64 * 392}, (ktv_i32_rw){lr_d1, 64 * 392});
    ktv_av1_fm_sbrow_done(fctx, 1, 0, (ktv_bytes_rw){lr_tmp8, sizeof(lr_tmp8)}, (ktv_u16_rw){lr_tmp16, 70 * 392}, (ktv_u16_rw){lr_hor16, 70 * 392},
        (ktv_i32_rw){lr_sumsq, 68 * 392}, (ktv_i32_rw){lr_sum, 68 * 392}, (ktv_i32_rw){lr_d0, 64 * 392}, (ktv_i32_rw){lr_d1, 64 * 392});
    ktv_av1_fm_tile_done(fctx, 1, (ktv_bytes_rw){lr_tmp8, sizeof(lr_tmp8)}, (ktv_u16_rw){lr_tmp16, 70 * 392}, (ktv_u16_rw){lr_hor16, 70 * 392},
        (ktv_i32_rw){lr_sumsq, 68 * 392}, (ktv_i32_rw){lr_sum, 68 * 392}, (ktv_i32_rw){lr_d0, 64 * 392}, (ktv_i32_rw){lr_d1, 64 * 392});
    assert(ktv_av1_fm_wait_or_pop(fctx, 1, (ktv_i32_rw){out4, 4}) == 1);
    assert(ktv_av1_fm_wait_job(fctx, 1) == 1);
    ktv_av1_fm_retire_job(fctx, 1);

    // Error completion path serialized under fm_pf_busy
    ktv_av1_fm_init_job(fctx, 2, 64, -1, 0, (ktv_i32_ro){rslots7, 7}, (ktv_i32_ro){rctxs7, 7}, (ktv_i64_ro){rgens7, 7}, 1, 1, 1, 0, 0, 0, 0);
    ktv_av1_fm_mark_err(fctx, 999);
    ktv_av1_fm_mark_err(fctx, 2);
    ktv_av1_fm_tile_done(fctx, 2, (ktv_bytes_rw){lr_tmp8, sizeof(lr_tmp8)}, (ktv_u16_rw){lr_tmp16, 70 * 392}, (ktv_u16_rw){lr_hor16, 70 * 392},
        (ktv_i32_rw){lr_sumsq, 68 * 392}, (ktv_i32_rw){lr_sum, 68 * 392}, (ktv_i32_rw){lr_d0, 64 * 392}, (ktv_i32_rw){lr_d1, 64 * 392});
    assert(ktv_av1_fm_wait_job(fctx, 2) == 0);
    ktv_av1_fm_retire_job(fctx, 2);

    ktv_av1_fm_signal_quit();
    assert(ktv_av1_fm_pop_task((ktv_i32_rw){out4, 4}) == 0);
    ktv_av1_fm_reset_queue();
    assert(ktv_av1_fm_wait_job(-1, 1) == 0);
    assert(ktv_av1_fm_wait_or_pop(-1, 1, (ktv_i32_rw){out4, 4}) == 0);
    ktv_av1_fm_retire_job(-1, 1);

    ktv_av1_mt_free_ctx(fctx);
    // Post-free rejection checks
    ktv_av1_mt_dst_read_u8(fctx, 0, 0, 0, 8, 8, 0, 0, 32, 32, (ktv_bytes_rw){av1_tmp8, sizeof(av1_tmp8)}, 0, 16);
    ktv_av1_mt_dst_write_u16(fctx, 0, 0, 0, 8, 8, 0, 0, 32, 32, (ktv_u16_ro){av1_tmp16, 64 * 64}, 0, 16);
    ktv_av1_mt_mc_put_dst_u8(fctx, 0, 0, 0, 0, 0, 0, 32, 32, 35, 19, 3, 3, 3, 4, 1, 1, 8, 8, 8, 16, mid_rw, (ktv_bytes_rw){emu8, sizeof(emu8)});
    ktv_av1_fm_init_job(fctx, 3, 64, -1, 0, (ktv_i32_ro){rslots7, 7}, (ktv_i32_ro){rctxs7, 7}, (ktv_i64_ro){rgens7, 7}, 1, 1, 1, 0, 0, 0, 0);
}

int main(void) {
    test_checked_arithmetic_helpers();
    test_common_simd_and_color();
    test_vp8_kernels();
    test_vp9_kernels();
    test_h264_kernels();
    test_av1_kernels();
    printf("shim_safety_test PASS (simd_enabled=%d)\n", ktv_simd_is_enabled());
    return 0;
}
