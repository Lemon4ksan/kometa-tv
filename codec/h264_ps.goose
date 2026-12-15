// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

namespace kometa_video;

const H264_SLICE_P: i32 = 0;
const H264_SLICE_B: i32 = 1;
const H264_SLICE_I: i32 = 2;

const H264_PS_ZIGZAG_8X8: u8[64] = [
    0, 1, 8, 16, 9, 2, 3, 10, 17, 24, 32, 25, 18, 11, 4, 5,
    12, 19, 26, 33, 40, 48, 41, 34, 27, 20, 13, 6, 7, 14, 21, 28,
    35, 42, 49, 56, 57, 50, 43, 36, 29, 22, 15, 23, 30, 37, 44, 51,
    58, 59, 52, 45, 38, 31, 39, 46, 53, 60, 61, 54, 47, 55, 62, 63,
];

const H264_PS_DEF_4X4_INTRA: u8[16] = [
    6, 13, 13, 20, 20, 20, 28, 28, 28, 28, 32, 32, 32, 37, 37, 42,
];

const H264_PS_DEF_4X4_INTER: u8[16] = [
    10, 14, 14, 20, 20, 20, 24, 24, 24, 24, 27, 27, 27, 30, 30, 34,
];

const H264_PS_DEF_8X8_INTRA: u8[64] = [
    6, 10, 10, 13, 11, 13, 16, 16, 16, 16, 18, 18, 18, 18, 18, 23,
    23, 23, 23, 23, 23, 25, 25, 25, 25, 25, 25, 25, 27, 27, 27, 27,
    27, 27, 27, 27, 29, 29, 29, 29, 29, 29, 29, 31, 31, 31, 31, 31,
    31, 33, 33, 33, 33, 33, 36, 36, 36, 36, 38, 38, 38, 40, 40, 42,
];

const H264_PS_DEF_8X8_INTER: u8[64] = [
    9, 13, 13, 15, 13, 15, 17, 17, 17, 17, 19, 19, 19, 19, 19, 21,
    21, 21, 21, 21, 21, 22, 22, 22, 22, 22, 22, 22, 24, 24, 24, 24,
    24, 24, 24, 24, 25, 25, 25, 25, 25, 25, 25, 27, 27, 27, 27, 27,
    27, 28, 28, 28, 28, 28, 30, 30, 30, 30, 32, 32, 32, 33, 33, 35,
];

struct H264Sps {
    valid:                 bool,
    profile_idc:           u8,
    level_idc:             u8,
    sps_id:                i32,
    chroma_format_idc:     i32,
    log2_max_frame_num:    i32,
    pic_order_cnt_type:    i32,
    log2_max_poc_lsb:      i32,
    delta_poc_always_zero: bool,
    offset_non_ref:        i32,
    offset_top_to_bot:     i32,
    poc_cycle_len:         i32,
    offset_for_ref_frame:  i32[64],
    max_num_ref_frames:    i32,
    mb_width:              i64,
    mb_height:             i64,
    frame_mbs_only:        bool,
    direct_8x8_inf:        bool,
    crop_left:             i64,
    crop_right:            i64,
    crop_top:              i64,
    crop_bottom:           i64,
    width:                 i64,
    height:                i64,
    full_range:            bool,
    color_primaries:       i32 = 2,
    transfer_chars:        i32 = 2,
    matrix_coeffs:         i32,
    num_reorder_frames:    i32,
    has_scaling_matrix:    bool,
    weight_scale_4x4:      u8[96],
    weight_scale_8x8:      u8[128],
}

struct H264Pps {
    valid:                      bool,
    pps_id:                     i32,
    sps_id:                     i32,
    entropy_coding_mode:        bool,
    bottom_field_poc_present:   bool,
    num_ref_idx_l0_active_def:  i32,
    num_ref_idx_l1_active_def:  i32,
    weighted_pred:              bool,
    weighted_bipred_idc:        i32,
    pic_init_qp:                i32,
    chroma_qp_index_offset:     i32,
    second_chroma_qp_offset:    i32,
    deblocking_control_present: bool,
    constrained_intra_pred:     bool,
    redundant_pic_cnt_present:  bool,
    transform_8x8_mode:         bool,
    has_scaling_matrix:         bool,
    pic_scaling_matrix_present: bool,
    pic_scaling_list_present:   bool[8],
    weight_scale_4x4:           u8[96],
    weight_scale_8x8:           u8[128],
}

struct H264RefListModOp {
    idc: u32,
    val: u32,
}

struct H264MmcoOp {
    op: u32,
    p0: u32,
    p1: u32,
}

struct H264WeightParam {
    luma_flag:   bool,
    luma_w:      i16,
    luma_o:      i16,
    chroma_flag: bool,
    cb_w:        i16,
    cb_o:        i16,
    cr_w:        i16,
    cr_o:        i16,
}

struct H264SliceHdr {
    valid:                  bool,
    nal_ref_idc:            u8,
    nal_type:               u8,
    is_idr:                 bool,
    first_mb_in_slice:      i64,
    slice_type:             i32,
    pps_id:                 i32,
    frame_num:              i32,
    idr_pic_id:             u32,
    poc_lsb:                i32,
    delta_poc_bottom:       i32,
    delta_poc:              i32[2],
    direct_spatial_mv_pred: bool,
    num_ref_l0_active:      i32,
    num_ref_l1_active:      i32,
    l0_mod_cnt:             i64,
    l0_mods:                H264RefListModOp[16],
    l1_mod_cnt:             i64,
    l1_mods:                H264RefListModOp[16],
    has_explicit_weights:   bool,
    luma_log2_denom:        i32,
    chroma_log2_denom:      i32,
    l0_weights:             H264WeightParam[16],
    l1_weights:             H264WeightParam[16],
    no_output_prior_pics:   bool,
    long_term_ref_flag:     bool,
    adaptive_marking:       bool,
    mmco_cnt:               i64,
    mmco_ops:               H264MmcoOp[32],
    cabac_init_idc:         i32,
    slice_qp_y:             i32,
    disable_deblock_idc:    i32,
    filter_offset_a:        i32,
    filter_offset_b:        i32,
}

fn h264_empty_sps() -> H264Sps {
    return H264Sps {
        valid:                 false,
        profile_idc:           0,
        level_idc:             0,
        sps_id:                0,
        chroma_format_idc:     1,
        log2_max_frame_num:    4,
        pic_order_cnt_type:    0,
        log2_max_poc_lsb:      4,
        delta_poc_always_zero: false,
        offset_non_ref:        0,
        offset_top_to_bot:     0,
        poc_cycle_len:         0,
        offset_for_ref_frame:  [0; 64],
        max_num_ref_frames:    0,
        mb_width:              0,
        mb_height:             0,
        frame_mbs_only:        true,
        direct_8x8_inf:        false,
        crop_left:             0,
        crop_right:            0,
        crop_top:              0,
        crop_bottom:           0,
        width:                 0,
        height:                0,
        full_range:            false,
        color_primaries:       2,
        transfer_chars:        2,
        matrix_coeffs:         5,
        num_reorder_frames:    -1,
        has_scaling_matrix:    false,
        weight_scale_4x4:      [16; 96],
        weight_scale_8x8:      [16; 128],
    };
}

fn h264_empty_pps() -> H264Pps {
    return H264Pps {
        valid:                      false,
        pps_id:                     0,
        sps_id:                     0,
        entropy_coding_mode:        false,
        bottom_field_poc_present:   false,
        num_ref_idx_l0_active_def:  1,
        num_ref_idx_l1_active_def:  1,
        weighted_pred:              false,
        weighted_bipred_idc:        0,
        pic_init_qp:                26,
        chroma_qp_index_offset:     0,
        second_chroma_qp_offset:    0,
        deblocking_control_present: false,
        constrained_intra_pred:     false,
        redundant_pic_cnt_present:  false,
        transform_8x8_mode:         false,
        has_scaling_matrix:         false,
        pic_scaling_matrix_present: false,
        pic_scaling_list_present:   [false; 8],
        weight_scale_4x4:           [16; 96],
        weight_scale_8x8:           [16; 128],
    };
}

fn h264_ps_copy_u8(dst: u8[:], dst_off: i64, src: const u8[:], src_off: i64, n: i64) {
    guard dst_off >= 0 && src_off >= 0 && n >= 0 else { return; }
    let dst_end = dst_off + n;
    let src_end = src_off + n;
    guard dst_end <= dst.len && src_end <= src.len else { return; }
    dst[dst_off..dst_end].move_from(src[src_off..src_end]);
}

fn h264_ps_copy_within(buf: u8[:], dst_off: i64, src_off: i64, n: i64) {
    guard dst_off >= 0 && src_off >= 0 && n >= 0 else { return; }
    let dst_end = dst_off + n;
    let src_end = src_off + n;
    guard dst_end <= buf.len && src_end <= buf.len else { return; }
    buf[dst_off..dst_end].move_from(buf[src_off..src_end]);
}

fn h264_ps_scan_to_raster(
    scan:       const u8[:],
    zigzag:     const u8[:],
    dst_raster: u8[:],
    dst_off:    i64,
    size:       i64,
) {
    guard dst_off >= 0 && size >= 0 && dst_off + size <= dst_raster.len else { return; }
    guard scan.len >= size && zigzag.len >= size else { return; }
    for j in size {
        let rpos: i64 = zigzag[j];
        let idx = dst_off + rpos;
        if idx >= 0 && idx < dst_raster.len { dst_raster[idx] = scan[j]; }
    }
}

fn h264_ps_default_scan_for_idx(i: i64) -> const u8[:] {
    if i < 3 { return H264_PS_DEF_4X4_INTRA[..]; }
    if i < 6 { return H264_PS_DEF_4X4_INTER[..]; }
    if (i & 1) == 0 { return H264_PS_DEF_8X8_INTRA[..]; }
    return H264_PS_DEF_8X8_INTER[..];
}

fn h264_parse_scaling_list(
    br:         H264BitReader&,
    rbsp:       const u8[:],
    dst_raster: u8[:],
    dst_off:    i64,
    idx:        i64,
    size:       i64,
) {
    guard size >= 0 && size <= 64 else { return; }
    var scan:       u8[64] = [16; 64];
    var last_scale: i32    = 8;
    var next_scale: i32    = 8;
    var use_default = false;
    for j in size {
        if next_scale != 0 {
            let delta = h264_br_read_se(br, rbsp);
            next_scale = (last_scale + delta + 256) & 255;
            use_default = j == 0 && next_scale == 0;
        }
        let cur = if next_scale == 0 { last_scale } else { next_scale };
        scan[j] = cur as! u8;
        last_scale = cur;
    }
    let zigzag = if size == 16 { H264_ZIGZAG_4X4[..] } else { H264_PS_ZIGZAG_8X8[..] };
    let src = if use_default { h264_ps_default_scan_for_idx(idx) } else { scan[..] };
    h264_ps_scan_to_raster(src, zigzag, dst_raster, dst_off, size);
}

fn h264_apply_scaling_fallback_4x4(
    w4:      u8[:],
    i:       i64,
    use_sps: bool,
    sps_w4:  const u8[:],
) {
    if i == 0 {
        if use_sps {
            h264_ps_copy_u8(w4, 0, sps_w4, 0, 16);
        } else {
            h264_ps_scan_to_raster(H264_PS_DEF_4X4_INTRA[..], H264_ZIGZAG_4X4[..], w4, 0, 16);
        }
    } else if i == 3 {
        if use_sps {
            h264_ps_copy_u8(w4, 48, sps_w4, 48, 16);
        } else {
            h264_ps_scan_to_raster(H264_PS_DEF_4X4_INTER[..], H264_ZIGZAG_4X4[..], w4, 48, 16);
        }
    } else if i > 0 && i < 6 {
        h264_ps_copy_within(w4, i * 16, (i - 1) * 16, 16);
    }
}

fn h264_apply_scaling_fallback_8x8(
    w8:      u8[:],
    i:       i64,
    use_sps: bool,
    sps_w8:  const u8[:],
) {
    if i == 6 {
        if use_sps {
            h264_ps_copy_u8(w8, 0, sps_w8, 0, 64);
        } else {
            h264_ps_scan_to_raster(H264_PS_DEF_8X8_INTRA[..], H264_PS_ZIGZAG_8X8[..], w8, 0, 64);
        }
    } else if i == 7 {
        if use_sps {
            h264_ps_copy_u8(w8, 64, sps_w8, 64, 64);
        } else {
            h264_ps_scan_to_raster(H264_PS_DEF_8X8_INTER[..], H264_PS_ZIGZAG_8X8[..], w8, 64, 64);
        }
    }
}

fn h264_parse_sps_scaling_matrix(br: H264BitReader&, rbsp: const u8[:], cnt: i64, sps: H264Sps&) {
    var dummy8: u8[64] = [16; 64];
    for i in cnt {
        if h264_br_read_bit(br, rbsp) != 0 {
            if i < 6 {
                h264_parse_scaling_list(br, rbsp, sps.weight_scale_4x4[..], i * 16, i, 16);
            } else if i < 8 {
                h264_parse_scaling_list(br, rbsp, sps.weight_scale_8x8[..], (i - 6) * 64, i, 64);
            } else {
                h264_parse_scaling_list(br, rbsp, dummy8[..], 0, i, 64);
            }
        } else if i < 6 {
            h264_apply_scaling_fallback_4x4(sps.weight_scale_4x4[..], i, false, H264_PS_DEF_4X4_INTRA[..]);
        } else if i < 8 {
            h264_apply_scaling_fallback_8x8(sps.weight_scale_8x8[..], i, false, H264_PS_DEF_8X8_INTRA[..]);
        }
    }
}

fn h264_parse_sps_high_ext(br: H264BitReader&, rbsp: const u8[:], sps: H264Sps&) -> bool {
    let cf = h264_br_read_ue(br, rbsp) as! i32;
    if cf == 3 {
        let _scp = h264_br_read_bit(br, rbsp);
    }
    let bd_luma = h264_br_read_ue(br, rbsp);
    let bd_chroma = h264_br_read_ue(br, rbsp);
    let _qpprime = h264_br_read_bit(br, rbsp);
    sps.has_scaling_matrix = h264_br_read_bit(br, rbsp) != 0;
    if sps.has_scaling_matrix {
        h264_parse_sps_scaling_matrix(br, rbsp, if cf != 3 { 8 } else { 12 }, sps);
    }
    sps.chroma_format_idc = cf;
    return cf == 1 && bd_luma == 0 && bd_chroma == 0;
}

fn h264_is_high_profile(p: u8) -> bool {
    return p == 100 || p == 110 || p == 122 || p == 244 || p == 44 || p == 83 || p == 86 ||
        p == 118 || p == 128 || p == 138 || p == 139 || p == 134 || p == 135;
}

fn h264_parse_sps_poc(br: H264BitReader&, rbsp: const u8[:], sps: H264Sps&) -> bool {
    let poc_type = h264_br_read_ue(br, rbsp) as! i32;
    guard poc_type >= 0 && poc_type <= 2 else { return false; }
    sps.pic_order_cnt_type = poc_type;
    if poc_type == 0 {
        let m4 = h264_br_read_ue(br, rbsp) as! i32;
        guard m4 >= 0 && m4 <= 12 else { return false; }
        sps.log2_max_poc_lsb = m4 + 4;
    } else if poc_type == 1 {
        sps.delta_poc_always_zero = h264_br_read_bit(br, rbsp) != 0;
        sps.offset_non_ref = h264_br_read_se(br, rbsp);
        sps.offset_top_to_bot = h264_br_read_se(br, rbsp);
        let clen: i64 = h264_br_read_ue(br, rbsp);
        guard clen >= 0 && clen <= 64 else { return false; }
        sps.poc_cycle_len = clen as! i32;
        for i in clen {
            sps.offset_for_ref_frame[i] = h264_br_read_se(br, rbsp);
        }
    }
    return !br.overread;
}

fn h264_skip_hrd_params(br: H264BitReader&, rbsp: const u8[:]) {
    let cpb_cnt_m1: i64 = h264_br_read_ue(br, rbsp);
    let _brs = h264_br_read_bits(br, rbsp, 4);
    let _css = h264_br_read_bits(br, rbsp, 4);
    for _i in (cpb_cnt_m1 + 1) {
        if br.overread { break; }
        let _brv = h264_br_read_ue(br, rbsp);
        let _csv = h264_br_read_ue(br, rbsp);
        let _cbr = h264_br_read_bit(br, rbsp);
    }
    let _icrd = h264_br_read_bits(br, rbsp, 5);
    let _crdl = h264_br_read_bits(br, rbsp, 5);
    let _dodl = h264_br_read_bits(br, rbsp, 5);
    let _tol = h264_br_read_bits(br, rbsp, 5);
}

fn h264_parse_vui_timing_hrd(br: H264BitReader&, rbsp: const u8[:], sps: H264Sps&) {
    if br.overread { return; }
    if h264_br_read_bit(br, rbsp) != 0 {
        let _c0 = h264_br_read_ue(br, rbsp);
        let _c1 = h264_br_read_ue(br, rbsp);
    }
    if h264_br_read_bit(br, rbsp) != 0 {
        let _nut = h264_br_read_bits(br, rbsp, 32);
        let _ts = h264_br_read_bits(br, rbsp, 32);
        let _ffr = h264_br_read_bit(br, rbsp);
    }
    let nal_hrd = h264_br_read_bit(br, rbsp) != 0;
    if nal_hrd { h264_skip_hrd_params(br, rbsp); }
    let vcl_hrd = h264_br_read_bit(br, rbsp) != 0;
    if vcl_hrd { h264_skip_hrd_params(br, rbsp); }
    if nal_hrd || vcl_hrd {
        let _ldh = h264_br_read_bit(br, rbsp);
    }
    let _psp = h264_br_read_bit(br, rbsp);
    if !br.overread && h264_br_read_bit(br, rbsp) != 0 {
        let _mvob = h264_br_read_bit(br, rbsp);
        let _mbpp = h264_br_read_ue(br, rbsp);
        let _mbpm = h264_br_read_ue(br, rbsp);
        let _lmvh = h264_br_read_ue(br, rbsp);
        let _lmvv = h264_br_read_ue(br, rbsp);
        let reorder = h264_br_read_ue(br, rbsp) as! i32;
        let _max_dec = h264_br_read_ue(br, rbsp);
        if !br.overread && reorder >= 0 && reorder <= 16 {
            sps.num_reorder_frames = reorder;
        }
    }
}

fn h264_parse_sps_vui(br: H264BitReader&, rbsp: const u8[:], sps: H264Sps&) {
    if h264_br_read_bit(br, rbsp) != 0 {
        let ar = h264_br_read_bits(br, rbsp, 8);
        if ar == 255 {
            let _sw = h264_br_read_bits(br, rbsp, 16);
            let _sh = h264_br_read_bits(br, rbsp, 16);
        }
    }
    if h264_br_read_bit(br, rbsp) != 0 {
        let _os = h264_br_read_bit(br, rbsp);
    }
    if h264_br_read_bit(br, rbsp) != 0 {
        let _vf = h264_br_read_bits(br, rbsp, 3);
        sps.full_range = h264_br_read_bit(br, rbsp) != 0;
        if h264_br_read_bit(br, rbsp) != 0 {
            sps.color_primaries = h264_br_read_bits(br, rbsp, 8) as! i32;
            sps.transfer_chars = h264_br_read_bits(br, rbsp, 8) as! i32;
            sps.matrix_coeffs = h264_br_read_bits(br, rbsp, 8) as! i32;
        }
    }
    h264_parse_vui_timing_hrd(br, rbsp, sps);
}

fn h264_parse_sps_dims(br: H264BitReader&, rbsp: const u8[:], sps: H264Sps&) -> bool {
    let pw: i64 = h264_br_read_ue(br, rbsp);
    let ph: i64 = h264_br_read_ue(br, rbsp);
    let mb_w = pw + 1;
    let mb_h = ph + 1;
    let frame_only = h264_br_read_bit(br, rbsp) != 0;
    guard frame_only && mb_w > 0 && mb_h > 0 && mb_w <= 512 && mb_h <= 512 else { return false; }
    sps.mb_width = mb_w;
    sps.mb_height = mb_h;
    sps.frame_mbs_only = true;
    sps.direct_8x8_inf = h264_br_read_bit(br, rbsp) != 0;
    if h264_br_read_bit(br, rbsp) != 0 {
        sps.crop_left = h264_br_read_ue(br, rbsp);
        sps.crop_right = h264_br_read_ue(br, rbsp);
        sps.crop_top = h264_br_read_ue(br, rbsp);
        sps.crop_bottom = h264_br_read_ue(br, rbsp);
    }
    sps.width = mb_w * 16 - (sps.crop_left + sps.crop_right) * 2;
    sps.height = mb_h * 16 - (sps.crop_top + sps.crop_bottom) * 2;
    guard sps.width > 0 && sps.height > 0 else { return false; }
    if h264_br_read_bit(br, rbsp) != 0 {
        h264_parse_sps_vui(br, rbsp, sps);
    }
    return !br.overread;
}

// Parses an H.264 Sequence Parameter Set RBSP into `sps`.
fn h264_parse_sps(rbsp: const u8[:], sps: H264Sps&) -> bool {
    sps = h264_empty_sps();
    var br = H264BitReader { .. };
    h264_br_init(br, rbsp);
    guard rbsp.len >= 4 else { return false; }
    sps.profile_idc = h264_br_read_bits(br, rbsp, 8) as! u8;
    let _cs_flags = h264_br_read_bits(br, rbsp, 8);
    if sps.profile_idc == 66 { sps.num_reorder_frames = 0; }
    sps.level_idc = h264_br_read_bits(br, rbsp, 8) as! u8;
    let sid = h264_br_read_ue(br, rbsp) as! i32;
    guard sid >= 0 && sid < 32 else { return false; }
    sps.sps_id = sid;
    if h264_is_high_profile(sps.profile_idc) {
        if !h264_parse_sps_high_ext(br, rbsp, sps) { return false; }
    }
    let fn_m4 = h264_br_read_ue(br, rbsp) as! i32;
    guard fn_m4 >= 0 && fn_m4 <= 12 else { return false; }
    sps.log2_max_frame_num = fn_m4 + 4;
    if !h264_parse_sps_poc(br, rbsp, sps) { return false; }
    let max_ref = h264_br_read_ue(br, rbsp) as! i32;
    guard max_ref >= 0 && max_ref <= 16 else { return false; }
    sps.max_num_ref_frames = max_ref;
    let _gaps = h264_br_read_bit(br, rbsp);
    if !h264_parse_sps_dims(br, rbsp, sps) { return false; }
    sps.valid = true;
    return true;
}

fn h264_parse_pps_scaling_matrix(br: H264BitReader&, rbsp: const u8[:], pps: H264Pps&) {
    let cnt: i64 = if pps.transform_8x8_mode { 8 } else { 6 };
    for i in cnt {
        let present = h264_br_read_bit(br, rbsp) != 0;
        pps.pic_scaling_list_present[i] = present;
        if present {
            if i < 6 {
                h264_parse_scaling_list(br, rbsp, pps.weight_scale_4x4[..], i * 16, i, 16);
            } else {
                h264_parse_scaling_list(br, rbsp, pps.weight_scale_8x8[..], (i - 6) * 64, i, 64);
            }
        } else if i < 6 {
            h264_apply_scaling_fallback_4x4(pps.weight_scale_4x4[..], i, false, H264_PS_DEF_4X4_INTRA[..]);
        } else {
            h264_apply_scaling_fallback_8x8(pps.weight_scale_8x8[..], i, false, H264_PS_DEF_8X8_INTRA[..]);
        }
    }
}

// Resolves PPS scaling matrices against `sps` using ITU-T H.264 Section 7.4.2.2 fallback rules.
fn h264_resolve_pps_scaling(pps: H264Pps&, sps: const H264Sps&) {
    if !pps.pic_scaling_matrix_present {
        if sps.has_scaling_matrix {
            pps.weight_scale_4x4 = sps.weight_scale_4x4;
            pps.weight_scale_8x8 = sps.weight_scale_8x8;
            pps.has_scaling_matrix = true;
        } else {
            pps.weight_scale_4x4 = [16; 96];
            pps.weight_scale_8x8 = [16; 128];
            pps.has_scaling_matrix = false;
        }
        return;
    }
    pps.has_scaling_matrix = true;
    let cnt: i64 = if pps.transform_8x8_mode { 8 } else { 6 };
    for i in cnt {
        if !pps.pic_scaling_list_present[i] {
            if i < 6 {
                h264_apply_scaling_fallback_4x4(
                    pps.weight_scale_4x4[..], i, sps.has_scaling_matrix, sps.weight_scale_4x4[..],
                );
            } else {
                h264_apply_scaling_fallback_8x8(
                    pps.weight_scale_8x8[..], i, sps.has_scaling_matrix, sps.weight_scale_8x8[..],
                );
            }
        }
    }
}

// Parses an H.264 Picture Parameter Set RBSP into `pps`.
fn h264_parse_pps(rbsp: const u8[:], pps: H264Pps&) -> bool {
    pps = h264_empty_pps();
    var br = H264BitReader { .. };
    h264_br_init(br, rbsp);
    let pid = h264_br_read_ue(br, rbsp) as! i32;
    let sid = h264_br_read_ue(br, rbsp) as! i32;
    guard pid >= 0 && pid < 256 && sid >= 0 && sid < 32 else { return false; }
    pps.pps_id = pid;
    pps.sps_id = sid;
    pps.entropy_coding_mode = h264_br_read_bit(br, rbsp) != 0;
    pps.bottom_field_poc_present = h264_br_read_bit(br, rbsp) != 0;
    let nsg = h264_br_read_ue(br, rbsp);
    guard nsg == 0 else { return false; }
    pps.num_ref_idx_l0_active_def = (h264_br_read_ue(br, rbsp) as! i32) + 1;
    pps.num_ref_idx_l1_active_def = (h264_br_read_ue(br, rbsp) as! i32) + 1;
    pps.weighted_pred = h264_br_read_bit(br, rbsp) != 0;
    pps.weighted_bipred_idc = h264_br_read_bits(br, rbsp, 2) as! i32;
    pps.pic_init_qp = 26 + h264_br_read_se(br, rbsp);
    let _qs = h264_br_read_se(br, rbsp);
    pps.chroma_qp_index_offset = h264_br_read_se(br, rbsp);
    pps.second_chroma_qp_offset = pps.chroma_qp_index_offset;
    pps.deblocking_control_present = h264_br_read_bit(br, rbsp) != 0;
    pps.constrained_intra_pred = h264_br_read_bit(br, rbsp) != 0;
    pps.redundant_pic_cnt_present = h264_br_read_bit(br, rbsp) != 0;
    if h264_br_more_rbsp_data(br) {
        pps.transform_8x8_mode = h264_br_read_bit(br, rbsp) != 0;
        pps.pic_scaling_matrix_present = h264_br_read_bit(br, rbsp) != 0;
        if pps.pic_scaling_matrix_present {
            pps.has_scaling_matrix = true;
            h264_parse_pps_scaling_matrix(br, rbsp, pps);
        }
        pps.second_chroma_qp_offset = h264_br_read_se(br, rbsp);
    }
    pps.valid = !br.overread;
    return pps.valid;
}

fn h264_default_weight_param(def_lw: i16, def_cw: i16) -> H264WeightParam {
    return H264WeightParam {
        luma_flag:   false,
        luma_w:      def_lw,
        luma_o:      0,
        chroma_flag: false,
        cb_w:        def_cw,
        cb_o:        0,
        cr_w:        def_cw,
        cr_o:        0,
    };
}

fn h264_empty_slice_hdr() -> H264SliceHdr {
    let wp = h264_default_weight_param(1, 1);
    return H264SliceHdr {
        valid:                  false,
        nal_ref_idc:            0,
        nal_type:               0,
        is_idr:                 false,
        first_mb_in_slice:      0,
        slice_type:             H264_SLICE_I,
        pps_id:                 0,
        frame_num:              0,
        idr_pic_id:             0,
        poc_lsb:                0,
        delta_poc_bottom:       0,
        delta_poc:              [0, 0],
        direct_spatial_mv_pred: true,
        num_ref_l0_active:      1,
        num_ref_l1_active:      1,
        l0_mod_cnt:             0,
        l0_mods:                [H264RefListModOp { idc: 0, val: 0 }; 16],
        l1_mod_cnt:             0,
        l1_mods:                [H264RefListModOp { idc: 0, val: 0 }; 16],
        has_explicit_weights:   false,
        luma_log2_denom:        0,
        chroma_log2_denom:      0,
        l0_weights:             [wp; 16],
        l1_weights:             [wp; 16],
        no_output_prior_pics:   false,
        long_term_ref_flag:     false,
        adaptive_marking:       false,
        mmco_cnt:               0,
        mmco_ops:               [H264MmcoOp { op: 0, p0: 0, p1: 0 }; 32],
        cabac_init_idc:         0,
        slice_qp_y:             26,
        disable_deblock_idc:    0,
        filter_offset_a:        0,
        filter_offset_b:        0,
    };
}

fn h264_parse_ref_list_mod(
    br:   H264BitReader&,
    rbsp: const u8[:],
    ops:  H264RefListModOp[:],
    cnt:  i64&,
) -> bool {
    cnt = 0;
    if h264_br_read_bit(br, rbsp) == 0 { return true; }
    while !br.overread {
        let idc = h264_br_read_ue(br, rbsp);
        if idc == 3 || br.overread { return !br.overread; }
        let val = h264_br_read_ue(br, rbsp);
        let c = cnt;
        guard idc < 3 && c >= 0 && c < ops.len else { return false; }
        ops[c] = H264RefListModOp { idc: idc, val: val };
        cnt = c + 1;
    }
    return false;
}

fn h264_parse_weight_entry(
    br:             H264BitReader&,
    rbsp:           const u8[:],
    def_lw:         i16,
    def_cw:         i16,
    chroma_present: bool,
) -> H264WeightParam {
    var wp = h264_default_weight_param(def_lw, def_cw);
    if h264_br_read_bit(br, rbsp) != 0 {
        wp.luma_flag = true;
        wp.luma_w = h264_br_read_se(br, rbsp) as! i16;
        wp.luma_o = h264_br_read_se(br, rbsp) as! i16;
    }
    if chroma_present && h264_br_read_bit(br, rbsp) != 0 {
        wp.chroma_flag = true;
        wp.cb_w = h264_br_read_se(br, rbsp) as! i16;
        wp.cb_o = h264_br_read_se(br, rbsp) as! i16;
        wp.cr_w = h264_br_read_se(br, rbsp) as! i16;
        wp.cr_o = h264_br_read_se(br, rbsp) as! i16;
    }
    return wp;
}

fn h264_weight_is_identity(wp: H264WeightParam, def_lw: i16, def_cw: i16, chroma_present: bool) -> bool {
    if wp.luma_w != def_lw || wp.luma_o != 0 { return false; }
    if chroma_present && (wp.cb_w != def_cw || wp.cb_o != 0 || wp.cr_w != def_cw || wp.cr_o != 0) {
        return false;
    }
    return true;
}

fn h264_parse_weight_list(
    br:             H264BitReader&,
    rbsp:           const u8[:],
    ref_cnt:        i32,
    def_lw:         i16,
    def_cw:         i16,
    chroma_present: bool,
    out:            H264WeightParam[:],
) -> bool {
    var all_id = true;
    for i in ref_cnt {
        let wp = h264_parse_weight_entry(br, rbsp, def_lw, def_cw, chroma_present);
        if i < out.len { out[i] = wp; }
        if !h264_weight_is_identity(wp, def_lw, def_cw, chroma_present) { all_id = false; }
    }
    return all_id;
}

fn h264_parse_pred_weight_table(
    br:             H264BitReader&,
    rbsp:           const u8[:],
    chroma_present: bool,
    hdr:            H264SliceHdr&,
) -> bool {
    let lwd = h264_br_read_ue(br, rbsp) as! i32;
    var cwd: i32 = 0;
    if chroma_present { cwd = h264_br_read_ue(br, rbsp) as! i32; }
    guard lwd >= 0 && lwd <= 7 && cwd >= 0 && cwd <= 7 else { return false; }
    hdr.luma_log2_denom = lwd;
    hdr.chroma_log2_denom = cwd;
    let def_lw = ((1 as! i32) << (lwd as! u32)) as! i16;
    let def_cw = ((1 as! i32) << (cwd as! u32)) as! i16;
    let l0_id = h264_parse_weight_list(br, rbsp, hdr.num_ref_l0_active, def_lw, def_cw, chroma_present, hdr.l0_weights[..]);
    var l1_id = true;
    if hdr.slice_type == H264_SLICE_B {
        l1_id = h264_parse_weight_list(br, rbsp, hdr.num_ref_l1_active, def_lw, def_cw, chroma_present, hdr.l1_weights[..]);
    }
    hdr.has_explicit_weights = !(l0_id && l1_id);
    return !br.overread;
}

fn h264_parse_mmco_ops(br: H264BitReader&, rbsp: const u8[:], hdr: H264SliceHdr&) -> bool {
    hdr.mmco_cnt = 0;
    while !br.overread {
        let op = h264_br_read_ue(br, rbsp);
        if op == 0 || br.overread { return !br.overread; }
        var p0: u32 = 0;
        var p1: u32 = 0;
        if (op >= 1 && op <= 4) || op == 6 {
            p0 = h264_br_read_ue(br, rbsp);
        }
        if op == 3 {
            p1 = h264_br_read_ue(br, rbsp);
        }
        let mc = hdr.mmco_cnt;
        if mc >= 0 && mc < hdr.mmco_ops.len {
            hdr.mmco_ops[mc] = H264MmcoOp { op: op, p0: p0, p1: p1 };
            hdr.mmco_cnt = mc + 1;
        }
    }
    return false;
}

fn h264_parse_dec_ref_marking(
    br:   H264BitReader&,
    rbsp: const u8[:],
    hdr:  H264SliceHdr&,
) -> bool {
    if hdr.is_idr {
        hdr.no_output_prior_pics = h264_br_read_bit(br, rbsp) != 0;
        hdr.long_term_ref_flag = h264_br_read_bit(br, rbsp) != 0;
        return !br.overread;
    }
    hdr.adaptive_marking = h264_br_read_bit(br, rbsp) != 0;
    if !hdr.adaptive_marking { return !br.overread; }
    return h264_parse_mmco_ops(br, rbsp, hdr);
}

fn h264_parse_slice_poc(
    br:   H264BitReader&,
    rbsp: const u8[:],
    sps:  const H264Sps&,
    pps:  const H264Pps&,
    hdr:  H264SliceHdr&,
) -> bool {
    if sps.pic_order_cnt_type == 0 {
        hdr.poc_lsb = h264_br_read_bits(br, rbsp, sps.log2_max_poc_lsb) as! i32;
        if pps.bottom_field_poc_present {
            hdr.delta_poc_bottom = h264_br_read_se(br, rbsp);
        }
    } else if sps.pic_order_cnt_type == 1 && !sps.delta_poc_always_zero {
        hdr.delta_poc[0] = h264_br_read_se(br, rbsp);
        if pps.bottom_field_poc_present {
            hdr.delta_poc[1] = h264_br_read_se(br, rbsp);
        }
    }
    return !br.overread;
}

fn h264_parse_slice_ref_cfg(
    br:             H264BitReader&,
    rbsp:           const u8[:],
    pps:            const H264Pps&,
    chroma_present: bool,
    hdr:            H264SliceHdr&,
) -> bool {
    hdr.num_ref_l0_active = pps.num_ref_idx_l0_active_def;
    hdr.num_ref_l1_active = pps.num_ref_idx_l1_active_def;
    if hdr.slice_type == H264_SLICE_I { return true; }
    if hdr.slice_type == H264_SLICE_B {
        hdr.direct_spatial_mv_pred = h264_br_read_bit(br, rbsp) != 0;
    }
    if h264_br_read_bit(br, rbsp) != 0 {
        hdr.num_ref_l0_active = (h264_br_read_ue(br, rbsp) as! i32) + 1;
        if hdr.slice_type == H264_SLICE_B {
            hdr.num_ref_l1_active = (h264_br_read_ue(br, rbsp) as! i32) + 1;
        }
    }
    if !h264_parse_ref_list_mod(br, rbsp, hdr.l0_mods[..], hdr.l0_mod_cnt) { return false; }
    if hdr.slice_type == H264_SLICE_B {
        if !h264_parse_ref_list_mod(br, rbsp, hdr.l1_mods[..], hdr.l1_mod_cnt) { return false; }
    }
    if (pps.weighted_pred && hdr.slice_type == H264_SLICE_P) ||
        (pps.weighted_bipred_idc == 1 && hdr.slice_type == H264_SLICE_B) {
        if !h264_parse_pred_weight_table(br, rbsp, chroma_present, hdr) { return false; }
    }
    return !br.overread;
}

fn h264_parse_slice_tail(
    br:   H264BitReader&,
    rbsp: const u8[:],
    pps:  const H264Pps&,
    hdr:  H264SliceHdr&,
) -> bool {
    if pps.entropy_coding_mode && hdr.slice_type != H264_SLICE_I {
        hdr.cabac_init_idc = h264_br_read_ue(br, rbsp) as! i32;
    }
    hdr.slice_qp_y = pps.pic_init_qp + h264_br_read_se(br, rbsp);
    if pps.deblocking_control_present {
        hdr.disable_deblock_idc = h264_br_read_ue(br, rbsp) as! i32;
        if hdr.disable_deblock_idc != 1 {
            hdr.filter_offset_a = h264_br_read_se(br, rbsp) * 2;
            hdr.filter_offset_b = h264_br_read_se(br, rbsp) * 2;
        }
    }
    if pps.entropy_coding_mode { h264_br_align(br); }
    hdr.valid = !br.overread;
    return hdr.valid;
}

fn h264_parse_slice_body(
    br:   H264BitReader&,
    rbsp: const u8[:],
    nri:  u8,
    sps:  const H264Sps&,
    pps:  const H264Pps&,
    hdr:  H264SliceHdr&,
) -> bool {
    hdr.frame_num = h264_br_read_bits(br, rbsp, sps.log2_max_frame_num) as! i32;
    if hdr.is_idr { hdr.idr_pic_id = h264_br_read_ue(br, rbsp); }
    if !h264_parse_slice_poc(br, rbsp, sps, pps, hdr) { return false; }
    if pps.redundant_pic_cnt_present {
        let _rpc = h264_br_read_ue(br, rbsp);
    }
    if !h264_parse_slice_ref_cfg(br, rbsp, pps, sps.chroma_format_idc != 0, hdr) { return false; }
    if nri != 0 && !h264_parse_dec_ref_marking(br, rbsp, hdr) { return false; }
    return h264_parse_slice_tail(br, rbsp, pps, hdr);
}

// Parses a coded slice header from `rbsp` using active parameter sets `sps_tbl` / `pps_tbl`.
fn h264_parse_slice_header(
    br:       H264BitReader&,
    rbsp:     const u8[:],
    nri:      u8,
    nal_type: u8,
    sps_tbl:  const H264Sps[:],
    pps_tbl:  const H264Pps[:],
    hdr:      H264SliceHdr&,
) -> bool {
    hdr = h264_empty_slice_hdr();
    hdr.nal_ref_idc = nri;
    hdr.nal_type = nal_type;
    hdr.is_idr = nal_type == H264_NAL_IDR_SLICE;
    h264_br_init(br, rbsp);

    hdr.first_mb_in_slice = h264_br_read_ue(br, rbsp);
    let raw_st = (h264_br_read_ue(br, rbsp) as! i32) % 5;
    guard raw_st == H264_SLICE_P || raw_st == H264_SLICE_B || raw_st == H264_SLICE_I else {
        return false;
    }
    hdr.slice_type = raw_st;
    let pid: i64 = h264_br_read_ue(br, rbsp);
    guard pid >= 0 && pid < pps_tbl.len else { return false; }
    let pps .= pps_tbl[pid];
    guard pps.valid else { return false; }
    let sid: i64 = pps.sps_id;
    guard sid >= 0 && sid < sps_tbl.len else { return false; }
    let sps .= sps_tbl[sid];
    guard sps.valid else { return false; }
    hdr.pps_id = pid as! i32;
    return h264_parse_slice_body(br, rbsp, nri, sps, pps, hdr);
}
