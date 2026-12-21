// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// VP9 Annex B superframe index, uncompressed header, and compressed header parsers.
namespace kometa_video;

struct Vp9RawBitReader {
    bit_pos: i64  = 0,
    error:   bool = false,
}

inline fn vp9_rb_read_bit(rb: Vp9RawBitReader&, src: const u8[:]) -> i32 {
    let p = rb.bit_pos >> 3;
    let q = (7 - (rb.bit_pos & 7)) as! i32;
    if p >= 0 && p < src.len {
        let b: i32 = src[p];
        let bit = (b >> q) & 1;
        rb.bit_pos += 1;
        return bit;
    }
    rb.error = true;
    return 0;
}

inline fn vp9_rb_read_lit(rb: Vp9RawBitReader&, src: const u8[:], bits: i32) -> i32 {
    if bits <= 0 { return 0; }
    var v: i32 = 0;
    for _ in bits {
        v = (v << 1) | vp9_rb_read_bit(rb, src);
    }
    return v;
}

fn vp9_rb_read_signed_lit(rb: Vp9RawBitReader&, src: const u8[:], bits: i32) -> i32 {
    let v = vp9_rb_read_lit(rb, src, bits);
    return if vp9_rb_read_bit(rb, src) != 0 { -v } else { v };
}

fn vp9_unsigned_bits(max_v: i32) -> i32 {
    if max_v <= 0 { return 0; }
    return (floor_log2_u64(max_v as! u64) as! i32) + 1;
}

fn vp9_rb_decode_unsigned_max(rb: Vp9RawBitReader&, src: const u8[:], max_v: i32) -> i32 {
    let v = vp9_rb_read_lit(rb, src, vp9_unsigned_bits(max_v));
    return if v > max_v { max_v } else { v };
}

fn vp9_rb_bytes_read(rb: const Vp9RawBitReader&) -> i64 {
    return (rb.bit_pos + 7) >> 3;
}

// Parses a VP9 Annex B superframe index at the end of `data`, writing byte offsets into
// `starts[0..count]` and frame byte sizes into `sizes[0..count]`.
// Returns 1 for a regular single frame, 1..8 for a superframe, or 0 if `data` is malformed.
fn vp9_parse_superframe(data: const u8[:], starts: i64[:], sizes: i64[:]) -> i64 {
    guard data.len > 0 && starts.len >= 8 && sizes.len >= 8 else { return 0; }
    let marker: i32 = data[data.len - 1];
    if (marker & 0xe0) != 0xc0 {
        starts[0] = 0;
        sizes[0] = data.len;
        return 1;
    }
    let frames:   i64 = (marker & 0x7) + 1;
    let mag:      i64 = ((marker >> 3) & 0x3) + 1;
    let index_sz: i64 = 2 + mag * frames;
    if data.len < index_sz { return 0; }
    let front_marker: i32 = data[data.len - index_sz];
    if front_marker != marker { return 0; }

    var pos:     i64 = 0;
    var tbl_off: i64 = data.len - index_sz + 1;
    let limit = data.len - index_sz;
    for i in frames {
        var sz: i64 = 0;
        guard tbl_off >= 0 && tbl_off + mag <= data.len else { return 0; }
        for j in mag {
            let b: i64 = data[tbl_off + j];
            sz = sz | (b << (j * 8));
        }
        tbl_off += mag;
        if sz <= 0 || pos + sz > limit { return 0; }
        starts[i] = pos;
        sizes[i] = sz;
        pos += sz;
    }
    return frames;
}

struct Vp9LoopFilterHdr {
    filter_level:           i32    = 0,
    sharpness_level:        i32    = 0,
    mode_ref_delta_enabled: bool   = true,
    mode_ref_delta_update:  bool   = false,
    ref_deltas:             i32[4] = [1, 0, -1, -1],
    mode_deltas:            i32[2] = [0, 0],
}

struct Vp9SegHdr {
    enabled:         bool    = false,
    update_map:      bool    = false,
    update_data:     bool    = false,
    abs_delta:       bool    = false,
    temporal_update: bool    = false,
    tree_probs:      u8[7]   = [255; 7],
    pred_probs:      u8[3]   = [255; 3],
    feature_data:    i32[32] = [0; 32],
    feature_mask:    i32[8]  = [0; 8],
}

struct Vp9FrameHeader {
    profile:                 i32              = 0,
    bit_depth:               i32              = 8,
    show_existing_frame:     bool             = false,
    frame_to_show_idx:       i32              = -1,
    frame_type:              i32              = 0,
    show_frame:              bool             = true,
    error_resilient_mode:    bool             = false,
    intra_only:              bool             = false,
    reset_frame_context:     i32              = 0,
    color_space:             i32              = 0,
    color_range:             i32              = 0,
    subsampling_x:           i32              = 1,
    subsampling_y:           i32              = 1,
    width:                   i32              = 0,
    height:                  i32              = 0,
    render_width:            i32              = 0,
    render_height:           i32              = 0,
    mi_rows:                 i32              = 0,
    mi_cols:                 i32              = 0,
    refresh_frame_flags:     i32              = 0,
    ref_frame_idx:           i32[3]           = [-1; 3],
    ref_frame_sign_bias:     i32[4]           = [0; 4],
    allow_high_precision_mv: bool             = false,
    interp_filter:           i32              = 0,
    refresh_frame_context:   bool             = false,
    frame_parallel_decoding: bool             = false,
    frame_context_idx:       i32              = 0,
    use_prev_frame_mvs:      bool             = false,
    base_qindex:             i32              = 0,
    y_dc_delta_q:            i32              = 0,
    uv_dc_delta_q:           i32              = 0,
    uv_ac_delta_q:           i32              = 0,
    lossless:                bool             = false,
    y_dequant:               i32[16]          = [0; 16],
    uv_dequant:              i32[16]          = [0; 16],
    log2_tile_cols:          i32              = 0,
    log2_tile_rows:          i32              = 0,
    first_partition_size:    i64              = 0,
    compressed_header_off:   i64              = 0,
    tx_mode:                 i32              = 0,
    reference_mode:          i32              = 0,
    comp_fixed_ref:          i32              = 1,
    comp_var_ref:            i32[2]           = [2, 3],
    lf:                      Vp9LoopFilterHdr = Vp9LoopFilterHdr { .. },
    seg:                     Vp9SegHdr        = Vp9SegHdr { .. },
}

fn vp9_valid_ref_size(ref_w: i32, ref_h: i32, w: i32, h: i32) -> bool {
    return 2 * w >= ref_w && 2 * h >= ref_h && w <= 16 * ref_w && h <= 16 * ref_h;
}

fn vp9_tile_offset(idx: i32, mis: i32, log2: i32) -> i32 {
    let sb = (mis + 7) >> 3;
    let off = ((idx * sb) >> log2) << 3;
    return if off < mis { off } else { mis };
}

fn vp9_read_sync_code(rb: Vp9RawBitReader&, src: const u8[:]) -> bool {
    let b0 = vp9_rb_read_lit(rb, src, 8);
    let b1 = vp9_rb_read_lit(rb, src, 8);
    let b2 = vp9_rb_read_lit(rb, src, 8);
    return b0 == 0x49 && b1 == 0x83 && b2 == 0x42;
}

fn vp9_read_bitdepth_color(hdr: Vp9FrameHeader&, rb: Vp9RawBitReader&, src: const u8[:]) -> bool {
    guard hdr.profile >= 0 && hdr.profile <= 3 else { return false; }
    if hdr.profile >= 2 {
        if vp9_rb_read_bit(rb, src) != 0 { return false; }
        hdr.bit_depth = 10;
    } else {
        hdr.bit_depth = 8;
    }
    hdr.color_space = vp9_rb_read_lit(rb, src, 3);
    if hdr.color_space == 7 {
        hdr.color_range = 1;
        guard hdr.profile == 1 || hdr.profile == 3 else { return false; }
        hdr.subsampling_x = 0;
        hdr.subsampling_y = 0;
        return vp9_rb_read_bit(rb, src) == 0 && !rb.error;
    }
    hdr.color_range = vp9_rb_read_bit(rb, src);
    if hdr.profile != 1 && hdr.profile != 3 {
        hdr.subsampling_x = 1;
        hdr.subsampling_y = 1;
        return !rb.error;
    }
    hdr.subsampling_x = vp9_rb_read_bit(rb, src);
    hdr.subsampling_y = vp9_rb_read_bit(rb, src);
    if hdr.subsampling_x == 1 && hdr.subsampling_y == 1 { return false; }
    return vp9_rb_read_bit(rb, src) == 0 && !rb.error;
}

fn vp9_read_frame_dims(hdr: Vp9FrameHeader&, rb: Vp9RawBitReader&, src: const u8[:]) {
    hdr.width = vp9_rb_read_lit(rb, src, 16) + 1;
    hdr.height = vp9_rb_read_lit(rb, src, 16) + 1;
}

fn vp9_read_render_dims(hdr: Vp9FrameHeader&, rb: Vp9RawBitReader&, src: const u8[:]) {
    hdr.render_width = hdr.width;
    hdr.render_height = hdr.height;
    if vp9_rb_read_bit(rb, src) != 0 {
        hdr.render_width = vp9_rb_read_lit(rb, src, 16) + 1;
        hdr.render_height = vp9_rb_read_lit(rb, src, 16) + 1;
    }
    hdr.mi_cols = (hdr.width + 7) >> 3;
    hdr.mi_rows = (hdr.height + 7) >> 3;
}

fn vp9_reset_past_independence(
    hdr:  Vp9FrameHeader&,
    fc:   Vp9FrameContext&,
    fctx: Vp9FrameContext[:],
) {
    for i in 32 { hdr.seg.feature_data[i] = 0; }
    for i in 8 { hdr.seg.feature_mask[i] = 0; }
    hdr.seg.abs_delta = false;
    hdr.lf.mode_ref_delta_enabled = true;
    hdr.lf.mode_ref_delta_update = true;
    hdr.lf.ref_deltas[0] = 1;
    hdr.lf.ref_deltas[1] = 0;
    hdr.lf.ref_deltas[2] = -1;
    hdr.lf.ref_deltas[3] = -1;
    hdr.lf.mode_deltas[0] = 0;
    hdr.lf.mode_deltas[1] = 0;

    vp9_init_default_frame_context(fc);
    if hdr.frame_type == VP9_KEY_FRAME || hdr.error_resilient_mode || hdr.reset_frame_context == 3 {
        for i in 4 { fctx[i] = fc; }
    } else if hdr.reset_frame_context == 2 {
        fctx[hdr.frame_context_idx & 3] = fc;
    }
    for i in 4 { hdr.ref_frame_sign_bias[i] = 0; }
    hdr.frame_context_idx = 0;
}

fn vp9_setup_lf_hdr(lf: Vp9LoopFilterHdr&, rb: Vp9RawBitReader&, src: const u8[:]) {
    lf.filter_level = vp9_rb_read_lit(rb, src, 6);
    lf.sharpness_level = vp9_rb_read_lit(rb, src, 3);
    lf.mode_ref_delta_update = false;
    lf.mode_ref_delta_enabled = vp9_rb_read_bit(rb, src) != 0;
    if !lf.mode_ref_delta_enabled { return; }
    lf.mode_ref_delta_update = vp9_rb_read_bit(rb, src) != 0;
    if !lf.mode_ref_delta_update { return; }
    for i in 4 {
        if vp9_rb_read_bit(rb, src) != 0 { lf.ref_deltas[i] = vp9_rb_read_signed_lit(rb, src, 6); }
    }
    for i in 2 {
        if vp9_rb_read_bit(rb, src) != 0 { lf.mode_deltas[i] = vp9_rb_read_signed_lit(rb, src, 6); }
    }
}

fn vp9_setup_quant_hdr(hdr: Vp9FrameHeader&, rb: Vp9RawBitReader&, src: const u8[:]) {
    hdr.base_qindex = vp9_rb_read_lit(rb, src, 8);
    hdr.y_dc_delta_q = if vp9_rb_read_bit(rb, src) != 0 { vp9_rb_read_signed_lit(rb, src, 4) } else { 0 };
    hdr.uv_dc_delta_q = if vp9_rb_read_bit(rb, src) != 0 { vp9_rb_read_signed_lit(rb, src, 4) } else { 0 };
    hdr.uv_ac_delta_q = if vp9_rb_read_bit(rb, src) != 0 { vp9_rb_read_signed_lit(rb, src, 4) } else { 0 };
    hdr.lossless = hdr.base_qindex == 0 && hdr.y_dc_delta_q == 0 && hdr.uv_dc_delta_q == 0 && hdr.uv_ac_delta_q == 0;
}

fn vp9_read_seg_data(seg: Vp9SegHdr&, rb: Vp9RawBitReader&, src: const u8[:]) {
    const FEATURE_MAX: i32[4] = [255, 63, 3, 0];
    seg.abs_delta = vp9_rb_read_bit(rb, src) != 0;
    for i in 32 { seg.feature_data[i] = 0; }
    for i in 8 { seg.feature_mask[i] = 0; }
    for seg_id in 8 {
        for j in 4 {
            var val: i32 = 0;
            if vp9_rb_read_bit(rb, src) != 0 {
                seg.feature_mask[seg_id] = seg.feature_mask[seg_id] | (1 << j);
                val = vp9_rb_decode_unsigned_max(rb, src, FEATURE_MAX[j]);
                if VP9_SEG_FEATURE_SIGNED[j] && vp9_rb_read_bit(rb, src) != 0 { val = -val; }
            }
            seg.feature_data[seg_id * 4 + j] = val;
        }
    }
}

fn vp9_build_seg_dequant(hdr: Vp9FrameHeader&) {
    let seg_count: i64 = if hdr.seg.enabled { 8 } else { 1 };
    let is_10 = hdr.bit_depth == 10;
    for seg_id in seg_count {
        var q = hdr.base_qindex;
        if hdr.seg.enabled && (hdr.seg.feature_mask[seg_id] & 1) != 0 {
            let alt = hdr.seg.feature_data[seg_id * 4];
            q = iclip(if hdr.seg.abs_delta { alt } else { hdr.base_qindex + alt }, 0, 255);
        }
        let y_dc_idx = iclip(q + hdr.y_dc_delta_q, 0, 255);
        let y_ac_idx = iclip(q, 0, 255);
        let uv_dc_idx = iclip(q + hdr.uv_dc_delta_q, 0, 255);
        let uv_ac_idx = iclip(q + hdr.uv_ac_delta_q, 0, 255);
        if is_10 {
            hdr.y_dequant[seg_id * 2] = VP9_DC_QLOOKUP_10[y_dc_idx];
            hdr.y_dequant[seg_id * 2 + 1] = VP9_AC_QLOOKUP_10[y_ac_idx];
            hdr.uv_dequant[seg_id * 2] = VP9_DC_QLOOKUP_10[uv_dc_idx];
            hdr.uv_dequant[seg_id * 2 + 1] = VP9_AC_QLOOKUP_10[uv_ac_idx];
        } else {
            hdr.y_dequant[seg_id * 2] = VP9_DC_QLOOKUP[y_dc_idx];
            hdr.y_dequant[seg_id * 2 + 1] = VP9_AC_QLOOKUP[y_ac_idx];
            hdr.uv_dequant[seg_id * 2] = VP9_DC_QLOOKUP[uv_dc_idx];
            hdr.uv_dequant[seg_id * 2 + 1] = VP9_AC_QLOOKUP[uv_ac_idx];
        }
    }
}

fn vp9_read_seg_map(seg: Vp9SegHdr&, rb: Vp9RawBitReader&, src: const u8[:]) {
    for i in 7 {
        seg.tree_probs[i] = if vp9_rb_read_bit(rb, src) != 0 { vp9_rb_read_lit(rb, src, 8) as! u8 } else { 255 };
    }
    seg.temporal_update = vp9_rb_read_bit(rb, src) != 0;
    for i in 3 {
        let read_p = seg.temporal_update && vp9_rb_read_bit(rb, src) != 0;
        seg.pred_probs[i] = if read_p { vp9_rb_read_lit(rb, src, 8) as! u8 } else { 255 };
    }
}

fn vp9_setup_segmentation_and_dequant(hdr: Vp9FrameHeader&, rb: Vp9RawBitReader&, src: const u8[:]) {
    hdr.seg.update_map = false;
    hdr.seg.update_data = false;
    hdr.seg.enabled = vp9_rb_read_bit(rb, src) != 0;
    if hdr.seg.enabled {
        hdr.seg.update_map = vp9_rb_read_bit(rb, src) != 0;
        if hdr.seg.update_map { vp9_read_seg_map(hdr.seg, rb, src); }
        hdr.seg.update_data = vp9_rb_read_bit(rb, src) != 0;
        if hdr.seg.update_data { vp9_read_seg_data(hdr.seg, rb, src); }
    }
    vp9_build_seg_dequant(hdr);
}

fn vp9_is_intra_only(hdr: const Vp9FrameHeader&) -> bool {
    return hdr.frame_type == VP9_KEY_FRAME || hdr.intra_only;
}

fn vp9_setup_tile_info_hdr(hdr: Vp9FrameHeader&, rb: Vp9RawBitReader&, src: const u8[:]) -> bool {
    let sb64_cols = (hdr.mi_cols + 7) >> 3;
    var min_log2: i32 = 0;
    while (64 << min_log2) < sb64_cols { min_log2 += 1; }
    var ml: i32 = 1;
    while (sb64_cols >> ml) >= 4 { ml += 1; }
    let max_log2 = ml - 1;
    var max_ones = max_log2 - min_log2;
    hdr.log2_tile_cols = min_log2;
    while max_ones > 0 && vp9_rb_read_bit(rb, src) != 0 {
        hdr.log2_tile_cols += 1;
        max_ones -= 1;
    }
    if hdr.log2_tile_cols > 6 { return false; }
    hdr.log2_tile_rows = vp9_rb_read_bit(rb, src);
    if hdr.log2_tile_rows != 0 { hdr.log2_tile_rows += vp9_rb_read_bit(rb, src); }
    return !rb.error;
}

fn vp9_validate_inter_refs(
    hdr:      const Vp9FrameHeader&,
    slot_w:   const i32[:],
    slot_h:   const i32[:],
    slot_ssx: const i32[:],
    slot_ssy: const i32[:],
) -> bool {
    guard hdr.width > 0 && hdr.height > 0 else { return false; }
    let slen = min(min(slot_w.len, slot_h.len), min(slot_ssx.len, slot_ssy.len));
    guard slen >= 1 else { return false; }
    var has_valid_ref = false;
    for i in 3 {
        let si: i64 = hdr.ref_frame_idx[i];
        guard si >= 0 && si < slen else { return false; }
        if slot_ssx[si] != hdr.subsampling_x || slot_ssy[si] != hdr.subsampling_y { return false; }
        if vp9_valid_ref_size(slot_w[si], slot_h[si], hdr.width, hdr.height) { has_valid_ref = true; }
    }
    return has_valid_ref;
}

fn vp9_parse_inter_refs_and_size(
    hdr:           Vp9FrameHeader&,
    rb:            Vp9RawBitReader&,
    src:           const u8[:],
    ref_frame_map: const i32[:],
    slot_w:        const i32[:],
    slot_h:        const i32[:],
    slot_ssx:      const i32[:],
    slot_ssy:      const i32[:],
) -> bool {
    const FILTER_MAP: i32[4] = [1, 0, 2, 3];
    hdr.refresh_frame_flags = vp9_rb_read_lit(rb, src, 8);
    for i in 3 {
        let r:   i64 = vp9_rb_read_lit(rb, src, 3) & 7;
        let idx: i64 = ref_frame_map[r];
        guard idx >= 0 && idx < slot_w.len && idx < slot_h.len else { return false; }
        hdr.ref_frame_idx[i] = idx as! i32;
        hdr.ref_frame_sign_bias[VP9_REF_LAST + i] = vp9_rb_read_bit(rb, src);
    }
    var found = false;
    for i in 3 {
        if vp9_rb_read_bit(rb, src) != 0 {
            let si: i64 = hdr.ref_frame_idx[i];
            guard si >= 0 && si < slot_w.len && si < slot_h.len else { return false; }
            hdr.width = slot_w[si];
            hdr.height = slot_h[si];
            found = true;
            break;
        }
    }
    if !found { vp9_read_frame_dims(hdr, rb, src); }
    hdr.bit_depth = if hdr.profile >= 2 { 10 } else { 8 };
    if !vp9_validate_inter_refs(hdr, slot_w, slot_h, slot_ssx, slot_ssy) { return false; }
    vp9_read_render_dims(hdr, rb, src);
    hdr.allow_high_precision_mv = vp9_rb_read_bit(rb, src) != 0;
    hdr.interp_filter = if vp9_rb_read_bit(rb, src) != 0 {
        VP9_FILTER_SWITCHABLE
    } else {
        FILTER_MAP[vp9_rb_read_lit(rb, src, 2) & 3]
    };
    return !rb.error;
}

fn vp9_parse_intra_only_hdr(
    hdr:         Vp9FrameHeader&,
    rb:          Vp9RawBitReader&,
    src:         const u8[:],
    need_resync: bool&,
) -> bool {
    if !vp9_read_sync_code(rb, src) { return false; }
    if hdr.profile > 0 {
        if !vp9_read_bitdepth_color(hdr, rb, src) { return false; }
    } else {
        hdr.bit_depth = 8;
        hdr.color_space = 1;
        hdr.color_range = 0;
        hdr.subsampling_x = 1;
        hdr.subsampling_y = 1;
    }
    hdr.refresh_frame_flags = vp9_rb_read_lit(rb, src, 8);
    vp9_read_frame_dims(hdr, rb, src);
    vp9_read_render_dims(hdr, rb, src);
    need_resync = false;
    return !rb.error;
}

fn vp9_parse_keyframe_hdr(
    hdr:         Vp9FrameHeader&,
    rb:          Vp9RawBitReader&,
    src:         const u8[:],
    need_resync: bool&,
) -> bool {
    if !vp9_read_sync_code(rb, src) || !vp9_read_bitdepth_color(hdr, rb, src) { return false; }
    hdr.refresh_frame_flags = 255;
    for i in 3 { hdr.ref_frame_idx[i] = -1; }
    vp9_read_frame_dims(hdr, rb, src);
    vp9_read_render_dims(hdr, rb, src);
    need_resync = false;
    return !rb.error;
}

// Parses the uncompressed VP9 frame header from `src`, applying frame-context reset rules
fn vp9_parse_uncomp_prefix(
    hdr:           Vp9FrameHeader&,
    rb:            Vp9RawBitReader&,
    src:           const u8[:],
    ref_frame_map: const i32[:],
    slot_w:        const i32[:],
) -> bool {
    if vp9_rb_read_lit(rb, src, 2) != 2 { return false; }
    var prof = vp9_rb_read_bit(rb, src) | (vp9_rb_read_bit(rb, src) << 1);
    if prof > 2 { prof += vp9_rb_read_bit(rb, src); }
    if prof > 3 || rb.error { return false; }
    hdr.profile = prof;
    hdr.show_existing_frame = vp9_rb_read_bit(rb, src) != 0;
    if !hdr.show_existing_frame { return true; }
    let show_id: i64 = ref_frame_map[vp9_rb_read_lit(rb, src, 3) & 7];
    guard !rb.error && show_id >= 0 && show_id < slot_w.len && slot_w[show_id] > 0 else { return false; }
    hdr.frame_to_show_idx = show_id as! i32;
    hdr.refresh_frame_flags = 0;
    hdr.lf.filter_level = 0;
    hdr.show_frame = true;
    hdr.first_partition_size = 0;
    hdr.compressed_header_off = 1;
    return true;
}

fn vp9_parse_uncomp_body(
    hdr:           Vp9FrameHeader&,
    rb:            Vp9RawBitReader&,
    src:           const u8[:],
    ref_frame_map: const i32[:],
    slot_w:        const i32[:],
    slot_h:        const i32[:],
    slot_ssx:      const i32[:],
    slot_ssy:      const i32[:],
    need_resync:   bool&,
) -> bool {
    hdr.frame_type = vp9_rb_read_bit(rb, src);
    hdr.show_frame = vp9_rb_read_bit(rb, src) != 0;
    hdr.error_resilient_mode = vp9_rb_read_bit(rb, src) != 0;
    hdr.intra_only = false;
    hdr.reset_frame_context = 0;

    if hdr.frame_type == VP9_KEY_FRAME {
        return vp9_parse_keyframe_hdr(hdr, rb, src, need_resync);
    }
    hdr.intra_only = if hdr.show_frame { false } else { vp9_rb_read_bit(rb, src) != 0 };
    hdr.reset_frame_context = if hdr.error_resilient_mode { 0 } else { vp9_rb_read_lit(rb, src, 2) };
    if hdr.intra_only { return vp9_parse_intra_only_hdr(hdr, rb, src, need_resync); }
    if need_resync { return false; }
    return vp9_parse_inter_refs_and_size(hdr, rb, src, ref_frame_map, slot_w, slot_h, slot_ssx, slot_ssy);
}

// Parses the uncompressed VP9 frame header from `src`, applying frame-context reset rules
// (`fc` & `fctx[4]`) and reference slot dimension checks.
fn vp9_parse_uncompressed_header(
    hdr:           Vp9FrameHeader&,
    src:           const u8[:],
    ref_frame_map: const i32[:],
    slot_w:        const i32[:],
    slot_h:        const i32[:],
    slot_ssx:      const i32[:],
    slot_ssy:      const i32[:],
    need_resync:   bool&,
    fc:            Vp9FrameContext&,
    fctx:          Vp9FrameContext[:],
) -> bool {
    guard src.len > 0 && ref_frame_map.len >= 8 && fctx.len >= 4 else { return false; }
    var rb = Vp9RawBitReader { .. };
    if !vp9_parse_uncomp_prefix(hdr, rb, src, ref_frame_map, slot_w) { return false; }
    if hdr.show_existing_frame { return true; }
    if !vp9_parse_uncomp_body(hdr, rb, src, ref_frame_map, slot_w, slot_h, slot_ssx, slot_ssy, need_resync) {
        return false;
    }

    hdr.refresh_frame_context = if hdr.error_resilient_mode { false } else { vp9_rb_read_bit(rb, src) != 0 };
    hdr.frame_parallel_decoding = if hdr.error_resilient_mode { true } else { vp9_rb_read_bit(rb, src) != 0 };
    hdr.frame_context_idx = vp9_rb_read_lit(rb, src, 2);

    if vp9_is_intra_only(hdr) || hdr.error_resilient_mode {
        vp9_reset_past_independence(hdr, fc, fctx);
    }

    vp9_setup_lf_hdr(hdr.lf, rb, src);
    vp9_setup_quant_hdr(hdr, rb, src);
    vp9_setup_segmentation_and_dequant(hdr, rb, src);
    if !vp9_setup_tile_info_hdr(hdr, rb, src) { return false; }

    hdr.first_partition_size = vp9_rb_read_lit(rb, src, 16);
    hdr.compressed_header_off = vp9_rb_bytes_read(rb);
    return !rb.error && hdr.first_partition_size > 0 && hdr.compressed_header_off + hdr.first_partition_size <= src.len;
}

fn vp9_compound_ref_allowed(hdr: const Vp9FrameHeader&) -> bool {
    return hdr.ref_frame_sign_bias[2] != hdr.ref_frame_sign_bias[1] || hdr.ref_frame_sign_bias[3] != hdr.ref_frame_sign_bias[1];
}

fn vp9_setup_compound_ref(hdr: Vp9FrameHeader&) {
    if hdr.ref_frame_sign_bias[1] == hdr.ref_frame_sign_bias[2] {
        hdr.comp_fixed_ref = VP9_REF_ALTREF;
        hdr.comp_var_ref[0] = VP9_REF_LAST;
        hdr.comp_var_ref[1] = VP9_REF_GOLDEN;
    } else if hdr.ref_frame_sign_bias[1] == hdr.ref_frame_sign_bias[3] {
        hdr.comp_fixed_ref = VP9_REF_GOLDEN;
        hdr.comp_var_ref[0] = VP9_REF_LAST;
        hdr.comp_var_ref[1] = VP9_REF_ALTREF;
    } else {
        hdr.comp_fixed_ref = VP9_REF_LAST;
        hdr.comp_var_ref[0] = VP9_REF_GOLDEN;
        hdr.comp_var_ref[1] = VP9_REF_ALTREF;
    }
}

fn vp9_update_prob_slice(d: Vp8BoolDecoder&, src: const u8[:], probs: u8[:]) {
    for i in probs.len {
        probs[i] = vp9_diff_update_prob(d, src, probs[i]);
    }
}

fn vp9_read_coef_probs_band(fc: Vp9FrameContext&, tx: i64, pl: i64, rf: i64, band: i64, d: Vp8BoolDecoder&, src: const u8[:]) {
    let nctx: i64 = if band == 0 { 3 } else { 6 };
    for c in nctx {
        let off = vp9_coef_prob_off(tx, pl, rf, band, c);
        for m in 3 { fc.coef_probs[off + m] = vp9_diff_update_prob(d, src, fc.coef_probs[off + m]); }
    }
}

fn vp9_read_coef_probs_hdr(fc: Vp9FrameContext&, tx_mode: i32, d: Vp8BoolDecoder&, src: const u8[:]) {
    let max_tx: i64 = VP9_TX_BIGGEST[tx_mode & 7];
    for tx in 0..(max_tx + 1) {
        if d.read_bit(src) != 0 {
            for pl in 2 {
                for rf in 2 {
                    for band in 6 { vp9_read_coef_probs_band(fc, tx, pl, rf, band, d, src); }
                }
            }
        }
    }
}

fn vp9_read_mv_prob_item(d: Vp8BoolDecoder&, src: const u8[:], cur: u8) -> u8 {
    if d.read_bool(src, VP9_DIFF_UPDATE_PROB) != 0 {
        let v: i32 = ((d.read_lit(src, 7) as! i32) << 1) | 1;
        return v as! u8;
    }
    return cur;
}

fn vp9_read_mv_prob_slice(d: Vp8BoolDecoder&, src: const u8[:], probs: u8[:]) {
    for i in probs.len { probs[i] = vp9_read_mv_prob_item(d, src, probs[i]); }
}

fn vp9_read_mv_probs_hdr(nmvc: Vp9NmvProb&, allow_hp: bool, d: Vp8BoolDecoder&, src: const u8[:]) {
    vp9_read_mv_prob_slice(d, src, nmvc.joints[..]);
    for c in 2 {
        nmvc.comps[c].sign = vp9_read_mv_prob_item(d, src, nmvc.comps[c].sign);
        vp9_read_mv_prob_slice(d, src, nmvc.comps[c].classes[..]);
        nmvc.comps[c].class0 = vp9_read_mv_prob_item(d, src, nmvc.comps[c].class0);
        vp9_read_mv_prob_slice(d, src, nmvc.comps[c].bits[..]);
    }
    for c in 2 {
        vp9_read_mv_prob_slice(d, src, nmvc.comps[c].class0_fp[..]);
        vp9_read_mv_prob_slice(d, src, nmvc.comps[c].fp[..]);
    }
    if allow_hp {
        for c in 2 {
            nmvc.comps[c].class0_hp = vp9_read_mv_prob_item(d, src, nmvc.comps[c].class0_hp);
            nmvc.comps[c].hp = vp9_read_mv_prob_item(d, src, nmvc.comps[c].hp);
        }
    }
}

fn vp9_read_inter_compressed_probs(hdr: Vp9FrameHeader&, fc: Vp9FrameContext&, d: Vp8BoolDecoder&, ch_src: const u8[:]) {
    vp9_update_prob_slice(d, ch_src, fc.inter_mode_probs[..]);
    if hdr.interp_filter == VP9_FILTER_SWITCHABLE {
        vp9_update_prob_slice(d, ch_src, fc.switchable_interp_prob[..]);
    }
    vp9_update_prob_slice(d, ch_src, fc.intra_inter_prob[..]);

    hdr.reference_mode = if vp9_compound_ref_allowed(hdr) && d.read_bit(ch_src) != 0 {
        1 + d.read_bit(ch_src)
    } else {
        0
    };
    if hdr.reference_mode != 0 { vp9_setup_compound_ref(hdr); }
    if hdr.reference_mode == 2 { vp9_update_prob_slice(d, ch_src, fc.comp_inter_prob[..]); }
    if hdr.reference_mode != 1 { vp9_update_prob_slice(d, ch_src, fc.single_ref_prob[..]); }
    if hdr.reference_mode != 0 { vp9_update_prob_slice(d, ch_src, fc.comp_ref_prob[..]); }
    vp9_update_prob_slice(d, ch_src, fc.y_mode_prob[..]);
    vp9_update_prob_slice(d, ch_src, fc.partition_prob[..]);
    vp9_read_mv_probs_hdr(fc.nmvc, hdr.allow_high_precision_mv, d, ch_src);
}

// Parses the VP9 compressed header in `ch_src`, updating `hdr.tx_mode`, `hdr.reference_mode`,
// and symbol probabilities in `fc`.
fn vp9_parse_compressed_header(
    hdr:    Vp9FrameHeader&,
    fc:     Vp9FrameContext&,
    ch_src: const u8[:],
) -> bool {
    var d = Vp8BoolDecoder { .. };
    if !vp9_bool_init(d, ch_src) { return false; }

    if hdr.lossless {
        hdr.tx_mode = VP9_TX_MODE_ONLY_4X4;
    } else {
        var txm = d.read_lit(ch_src, 2) as! i32;
        if txm == VP9_TX_MODE_ALLOW_32X32 { txm += d.read_bit(ch_src); }
        hdr.tx_mode = txm;
    }
    if hdr.tx_mode == VP9_TX_MODE_SELECT {
        vp9_update_prob_slice(d, ch_src, fc.tx_p8x8[..]);
        vp9_update_prob_slice(d, ch_src, fc.tx_p16x16[..]);
        vp9_update_prob_slice(d, ch_src, fc.tx_p32x32[..]);
    }
    vp9_read_coef_probs_hdr(fc, hdr.tx_mode, d, ch_src);
    vp9_update_prob_slice(d, ch_src, fc.skip_probs[..]);
    if !vp9_is_intra_only(hdr) { vp9_read_inter_compressed_probs(hdr, fc, d, ch_src); }
    return !d.has_overread();
}
