// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// AV1 OBU framing, Sequence Header, Frame Header, and Tile Group header parser.
namespace kometa_video;

struct Av1ObuHeader {
    obu_type:      i32  = 0,
    has_extension: bool = false,
    has_length:    bool = false,
    temporal_id:   i32  = 0,
    spatial_id:    i32  = 0,
    payload_start: i64  = 0,
    payload_end:   i64  = 0,
    ok:            bool = false,
}

struct Av1OpPoint {
    idc:                   u32  = 0,
    seq_level_idx:         i32  = 0,
    tier:                  i32  = 0,
    dec_model_present:     bool = false,
    disp_model_present:    bool = false,
    initial_display_delay: i32  = 10,
}

struct Av1SequenceHeader {
    valid:                    bool           = false,
    profile:                  i32            = 0,
    still_picture:            bool           = false,
    reduced_still_picture:    bool           = false,
    timing_info_present:      bool           = false,
    dec_model_present:        bool           = false,
    disp_model_present:       bool           = false,
    equal_picture_interval:   bool           = false,
    buf_delay_len:            i32            = 0,
    buf_removal_delay_len:    i32            = 0,
    frame_pres_delay_len:     i32            = 0,
    num_operating_points:     i32            = 1,
    op_points:                Av1OpPoint[32] = [Av1OpPoint {}; 32],
    width_n_bits:             i32            = 1,
    height_n_bits:            i32            = 1,
    max_width:                i32            = 0,
    max_height:               i32            = 0,
    frame_id_numbers_present: bool           = false,
    delta_frame_id_n_bits:    i32            = 2,
    frame_id_n_bits:          i32            = 3,
    sb128:                    bool           = false,
    filter_intra:             bool           = false,
    intra_edge_filter:        bool           = false,
    inter_intra:              bool           = false,
    masked_compound:          bool           = false,
    warped_motion:            bool           = false,
    dual_filter:              bool           = false,
    order_hint:               bool           = false,
    jnt_comp:                 bool           = false,
    ref_frame_mvs:            bool           = false,
    screen_content_tools:     i32            = 2,
    force_integer_mv:         i32            = 2,
    order_hint_n_bits:        i32            = 0,
    super_res:                bool           = false,
    cdef:                     bool           = false,
    restoration:              bool           = false,
    bit_depth:                i32            = 8,
    monochrome:               bool           = false,
    color_primaries:          i32            = 2,
    transfer_chars:           i32            = 2,
    matrix_coeffs:            i32            = 2,
    color_range:              i32            = 0,
    ss_hor:                   i32            = 1,
    ss_ver:                   i32            = 1,
    chroma_sample_pos:        i32            = 0,
    separate_uv_delta_q:      bool           = false,
    film_grain_present:       bool           = false,
}

struct Av1TileInfo {
    uniform:        bool    = true,
    min_log2_cols:  i32     = 0,
    max_log2_cols:  i32     = 0,
    max_log2_rows:  i32     = 0,
    log2_cols:      i32     = 0,
    min_log2_rows:  i32     = 0,
    log2_rows:      i32     = 0,
    cols:           i32     = 1,
    rows:           i32     = 1,
    col_start_sb:   i32[65] = [0; 65],
    row_start_sb:   i32[65] = [0; 65],
    context_update: i32     = 0,
    n_bytes:        i32     = 1,
}

struct Av1QuantParams {
    yac:       i32  = 0,
    ydc_delta: i32  = 0,
    udc_delta: i32  = 0,
    uac_delta: i32  = 0,
    vdc_delta: i32  = 0,
    vac_delta: i32  = 0,
    qm:        bool = false,
    qm_y:      i32  = 15,
    qm_u:      i32  = 15,
    qm_v:      i32  = 15,
}

struct Av1SegEntry {
    delta_q:      i32  = 0,
    delta_lf_y_v: i32  = 0,
    delta_lf_y_h: i32  = 0,
    delta_lf_u:   i32  = 0,
    delta_lf_v:   i32  = 0,
    ref_frame:    i32  = -1,
    skip:         bool = false,
    globalmv:     bool = false,
}

struct Av1SegData {
    d:                 Av1SegEntry[8] = [Av1SegEntry {}; 8],
    last_active_segid: i32            = -1,
    preskip:           bool           = false,
}

struct Av1SegParams {
    enabled:     bool       = false,
    update_map:  bool       = false,
    temporal:    bool       = false,
    update_data: bool       = false,
    seg_data:    Av1SegData = Av1SegData {},
    qidx:        i32[8]     = [0; 8],
    lossless:    bool[8]    = [false; 8],
}

struct Av1LfDeltas {
    ref_delta:  i32[8] = [1, 0, 0, 0, -1, 0, -1, -1],
    mode_delta: i32[2] = [0, 0],
}

struct Av1LfParams {
    level_y:                i32[2]      = [0; 2],
    level_u:                i32         = 0,
    level_v:                i32         = 0,
    sharpness:              i32         = 0,
    mode_ref_delta_enabled: bool        = false,
    mode_ref_delta_update:  bool        = false,
    mode_ref_deltas:        Av1LfDeltas = Av1LfDeltas {},
}

struct Av1CdefParams {
    damping:     i32    = 3,
    n_bits:      i32    = 0,
    y_strength:  i32[8] = [0; 8],
    uv_strength: i32[8] = [0; 8],
}

struct Av1LrParams {
    rest_type: i32[3] = [0; 3],
    unit_size: i32[2] = [8; 2],
}

struct Av1WarpedParams {
    wm_type: i32    = 0,
    matrix:  i32[6] = [0, 0, 65536, 0, 0, 65536],
    alpha:   i32    = 0,
    beta:    i32    = 0,
    gamma:   i32    = 0,
    delta:   i32    = 0,
}

struct Av1FilmGrainParams {
    apply_grain:              bool   = false,
    grain_seed:               u16    = 0,
    update_grain:             bool   = false,
    ref_idx:                  i32    = 0,
    num_y_points:             i32    = 0,
    point_y_val:              u8[14] = [0; 14],
    point_y_scale:            u8[14] = [0; 14],
    chroma_scaling_from_luma: bool   = false,
    num_cb_points:            i32    = 0,
    point_cb_val:             u8[10] = [0; 10],
    point_cb_scale:           u8[10] = [0; 10],
    num_cr_points:            i32    = 0,
    point_cr_val:             u8[10] = [0; 10],
    point_cr_scale:           u8[10] = [0; 10],
    grain_scaling_minus_8:    i32    = 0,
    ar_coeff_lag:             i32    = 0,
    ar_coeffs_y:              i8[24] = [0; 24],
    ar_coeffs_cb:             i8[25] = [0; 25],
    ar_coeffs_cr:             i8[25] = [0; 25],
    ar_coeff_shift_minus_6:   i32    = 0,
    grain_scale_shift:        i32    = 0,
    cb_mult:                  i32    = 0,
    cb_luma_mult:             i32    = 0,
    cb_offset:                i32    = 0,
    cr_mult:                  i32    = 0,
    cr_luma_mult:             i32    = 0,
    cr_offset:                i32    = 0,
    overlap_flag:             bool   = false,
    clip_to_restricted_range: bool   = false,
}

struct Av1RefMeta {
    valid:            bool               = false,
    frame_type:       i32                = 0,
    showable_frame:   bool               = false,
    frame_id:         u32                = 0,
    frame_offset:     i32                = 0,
    width:            i32                = 0,
    height:           i32                = 0,
    render_width:     i32                = 0,
    render_height:    i32                = 0,
    seg_data:         Av1SegData         = Av1SegData {},
    mode_ref_deltas:  Av1LfDeltas        = Av1LfDeltas {},
    gmv:              Av1WarpedParams[7] = [Av1WarpedParams {}; 7],
    ref_frame_offset: i32[7]             = [0; 7],
    film_grain:       Av1FilmGrainParams = Av1FilmGrainParams {},
}

struct Av1FrameHeader {
    temporal_id:                i32                = 0,
    spatial_id:                 i32                = 0,
    show_existing_frame:        bool               = false,
    existing_frame_idx:         i32                = 0,
    frame_type:                 i32                = 0,
    show_frame:                 bool               = false,
    showable_frame:             bool               = false,
    error_resilient_mode:       bool               = false,
    disable_cdf_update:         bool               = false,
    allow_screen_content_tools: bool               = false,
    force_integer_mv:           bool               = false,
    frame_id:                   u32                = 0,
    frame_size_override:        bool               = false,
    frame_offset:               i32                = 0,
    primary_ref_frame:          i32                = 7,
    refresh_frame_flags:        u32                = 0,
    allow_intrabc:              bool               = false,
    frame_ref_short_signaling:  bool               = false,
    refidx:                     i32[7]             = [-1; 7],
    width:                      i32[2]             = [0; 2], // [0]=coded/downscaled, [1]=upscaled
    height:                     i32                = 0,
    superres_enabled:           bool               = false,
    superres_denom:             i32                = 8,
    render_width:               i32                = 0,
    render_height:              i32                = 0,
    hp:                         bool               = false,
    subpel_filter_mode:         i32                = 0,
    switchable_motion_mode:     bool               = false,
    use_ref_frame_mvs:          bool               = false,
    refresh_context:            bool               = false,
    tiling:                     Av1TileInfo        = Av1TileInfo {},
    quant:                      Av1QuantParams     = Av1QuantParams {},
    seg:                        Av1SegParams       = Av1SegParams {},
    delta_q_present:            bool               = false,
    delta_q_res_log2:           i32                = 0,
    delta_lf_present:           bool               = false,
    delta_lf_res_log2:          i32                = 0,
    delta_lf_multi:             bool               = false,
    all_lossless:               bool               = false,
    lf:                         Av1LfParams        = Av1LfParams {},
    cdef:                       Av1CdefParams      = Av1CdefParams {},
    lr:                         Av1LrParams        = Av1LrParams {},
    txfm_mode:                  i32                = 0,
    switchable_comp_refs:       bool               = false,
    skip_mode_allowed:          bool               = false,
    skip_mode_enabled:          bool               = false,
    skip_mode_refs:             i32[2]             = [0; 2],
    warp_motion:                bool               = false,
    reduced_txtp_set:           bool               = false,
    gmv:                        Av1WarpedParams[7] = [Av1WarpedParams {}; 7],
    film_grain_present:         bool               = false,
    film_grain:                 Av1FilmGrainParams = Av1FilmGrainParams {},
    tile_grp_start:             i32                = 0,
    tile_grp_end:               i32                = 0,
}

checkfree inline fn av1_get_poc_diff(bits: i32, a: i32, b: i32) -> i32 {
    if bits <= 0 { return 0; }
    let diff = a - b;
    let m: i32 = 1 << ((bits - 1) as! u32);
    return (diff & (m - 1)) - (diff & m);
}

fn av1_tile_log2(sz: i32, tgt: i32) -> i32 {
    var k: i32 = 0;
    while (sz << (k as! u32)) < tgt { k += 1; }
    return k;
}

// Parses an AV1 OBU header within `src[start..end]`, clamping `has_length == false` to `end`.
fn av1_parse_obu_header_in(src: const u8[:], start: i64, end: i64) -> Av1ObuHeader {
    var h = Av1ObuHeader {};
    guard start >= 0 && end <= src.len && start < end else { return h; }
    var pos = start;
    let b0 = src[pos];
    pos += 1;
    guard (b0 & 0x80) == 0 else { return h; }
    h.obu_type = (b0 >> 3) & 0x0f;
    h.has_extension = (b0 & 0x04) != 0;
    h.has_length = (b0 & 0x02) != 0;
    if h.has_extension {
        guard pos < end else { return h; }
        let ext = src[pos];
        pos += 1;
        h.temporal_id = (ext >> 5) & 0x07;
        h.spatial_id = (ext >> 3) & 0x03;
    }
    var payload_end = end;
    if h.has_length {
        let len, ok_leb = av1_read_leb128(src[0..end], pos);
        let len_i64 = len as! i64;
        guard ok_leb && len_i64 >= 0 && len_i64 <= end - pos else { return h; }
        payload_end = pos + len_i64;
    }
    h.payload_start = pos;
    h.payload_end = payload_end;
    h.ok = true;
    return h;
}

// Parses an AV1 OBU header starting at `start` within `src`.
fn av1_parse_obu_header(src: const u8[:], start: i64) -> Av1ObuHeader {
    return av1_parse_obu_header_in(src, start, src.len);
}

// Reads an Annex-B LEB128 size-delimited span `[span_start, span_end)` within `[pos, end)`.
// Advances `pos` to `span_end` on success.
fn av1_next_annexb_span(src: const u8[:], pos: i64&, end: i64) -> i64, i64, bool {
    guard pos >= 0 && end <= src.len && pos < end else { return 0, 0, false; }
    var p = pos;
    let sz_u64, ok_leb = av1_read_leb128(src[0..end], p);
    guard ok_leb && sz_u64 > 0 else { return 0, 0, false; }
    let sz = sz_u64 as! i64;
    guard p <= end && sz <= end - p else { return 0, 0, false; }
    let span_end = p + sz;
    pos = span_end;
    return p, span_end, true;
}

// Reads the next Annex-B temporal_unit_size span `(tu_start, tu_end, ok)` at `pos`.
// Advances `pos` to `tu_end` on success.
fn av1_parse_annexb_tu_size(src: const u8[:], pos: i64&) -> i64, i64, bool {
    return av1_next_annexb_span(src, pos, src.len);
}

// Reads the next Annex-B frame_unit_size span `(frame_start, frame_end, ok)` within `[pos, tu_end)`.
// Advances `pos` to `frame_end` on success.
fn av1_next_annexb_frame(src: const u8[:], pos: i64&, tu_end: i64) -> i64, i64, bool {
    return av1_next_annexb_span(src, pos, tu_end);
}

// Reads the next Annex-B OBU (`obu_length` LEB128 + `obu_header`) within `[pos, frame_end)`.
// Supports `has_length == false` inside Annex-B OBUs and advances `pos` to `obu_end` on success.
fn av1_next_annexb_obu(src: const u8[:], pos: i64&, frame_end: i64) -> Av1ObuHeader {
    var p = pos;
    let obu_start, obu_end, ok_span = av1_next_annexb_span(src, p, frame_end);
    guard ok_span && p <= frame_end else { return Av1ObuHeader {}; }
    let obu = av1_parse_obu_header_in(src, obu_start, obu_end);
    guard obu.ok && obu.payload_start <= obu.payload_end && obu.payload_end <= obu_end else {
        return Av1ObuHeader {};
    }
    pos = obu_end;
    return obu;
}

fn av1_skip_timing_model(seq: Av1SequenceHeader&, br: Av1BitReader&, src: const u8[:]) -> bool {
    seq.timing_info_present = av1_br_read_bit(br, src) != 0;
    if seq.timing_info_present {
        let _ = av1_br_read_bits(br, src, 32);
        let _ = av1_br_read_bits(br, src, 32);
        seq.equal_picture_interval = av1_br_read_bit(br, src) != 0;
        if seq.equal_picture_interval {
            let ticks = av1_br_read_uvlc(br, src);
            if ticks == 0xFFFFFFFF { return false; }
        }
        seq.dec_model_present = av1_br_read_bit(br, src) != 0;
        if seq.dec_model_present {
            seq.buf_delay_len = (av1_br_read_bits(br, src, 5) as! i32) + 1;
            let _ = av1_br_read_bits(br, src, 32);
            seq.buf_removal_delay_len = (av1_br_read_bits(br, src, 5) as! i32) + 1;
            seq.frame_pres_delay_len = (av1_br_read_bits(br, src, 5) as! i32) + 1;
        }
    }
    return !br.overread;
}

fn av1_parse_seq_op_points(seq: Av1SequenceHeader&, br: Av1BitReader&, src: const u8[:]) {
    seq.disp_model_present = av1_br_read_bit(br, src) != 0;
    seq.num_operating_points = (av1_br_read_bits(br, src, 5) as! i32) + 1;
    for i in seq.num_operating_points {
        var op = Av1OpPoint {};
        op.idc = av1_br_read_bits(br, src, 12) as! u32;
        let major_lvl = 2 + (av1_br_read_bits(br, src, 3) as! i32);
        let _minor = av1_br_read_bits(br, src, 2);
        op.seq_level_idx = major_lvl;
        if major_lvl > 3 { op.tier = av1_br_read_bit(br, src) as! i32; }
        if seq.dec_model_present {
            op.dec_model_present = av1_br_read_bit(br, src) != 0;
            if op.dec_model_present {
                let _ = av1_br_read_bits(br, src, seq.buf_delay_len);
                let _ = av1_br_read_bits(br, src, seq.buf_delay_len);
                let _ = av1_br_read_bit(br, src);
            }
        }
        if seq.disp_model_present { op.disp_model_present = av1_br_read_bit(br, src) != 0; }
        if op.disp_model_present { op.initial_display_delay = (av1_br_read_bits(br, src, 4) as! i32) + 1; }
        seq.op_points[i] = op;
    }
}

fn av1_parse_seq_subsampling(seq: Av1SequenceHeader&, br: Av1BitReader&, src: const u8[:]) {
    seq.color_range = av1_br_read_bit(br, src) as! i32;
    if seq.profile == 0 {
        seq.ss_hor = 1;
        seq.ss_ver = 1;
    } else if seq.profile == 1 {
        seq.ss_hor = 0;
        seq.ss_ver = 0;
    } else if seq.bit_depth == 12 {
        seq.ss_hor = av1_br_read_bit(br, src) as! i32;
        seq.ss_ver = if seq.ss_hor != 0 { av1_br_read_bit(br, src) as! i32 } else { 0 };
    } else {
        seq.ss_hor = 1;
        seq.ss_ver = 0;
    }
    if seq.ss_hor != 0 && seq.ss_ver != 0 {
        seq.chroma_sample_pos = av1_br_read_bits(br, src, 2) as! i32;
    }
}

fn av1_parse_seq_color(seq: Av1SequenceHeader&, br: Av1BitReader&, src: const u8[:]) -> bool {
    let high_bd = av1_br_read_bit(br, src);
    seq.bit_depth = if high_bd != 0 { 10 } else { 8 };
    if seq.profile == 2 && high_bd != 0 && av1_br_read_bit(br, src) != 0 { seq.bit_depth = 12; }
    seq.monochrome = seq.profile != 1 && av1_br_read_bit(br, src) != 0;
    if av1_br_read_bit(br, src) != 0 {
        seq.color_primaries = av1_br_read_bits(br, src, 8) as! i32;
        seq.transfer_chars = av1_br_read_bits(br, src, 8) as! i32;
        seq.matrix_coeffs = av1_br_read_bits(br, src, 8) as! i32;
    }
    if seq.monochrome {
        seq.color_range = av1_br_read_bit(br, src) as! i32;
        seq.ss_hor = 1;
        seq.ss_ver = 1;
        return !br.overread;
    }
    if seq.color_primaries == 1 && seq.transfer_chars == 13 && seq.matrix_coeffs == 0 {
        seq.color_range = 1;
        seq.ss_hor = 0;
        seq.ss_ver = 0;
        return seq.profile == 1 || (seq.profile == 2 && seq.bit_depth == 12);
    }
    av1_parse_seq_subsampling(seq, br, src);
    seq.separate_uv_delta_q = av1_br_read_bit(br, src) != 0;
    return !br.overread;
}

fn av1_read_adaptive_bool(br: Av1BitReader&, src: const u8[:]) -> i32 {
    if av1_br_read_bit(br, src) != 0 { return 2; }
    return av1_br_read_bit(br, src) as! i32;
}

fn av1_parse_seq_tools(seq: Av1SequenceHeader&, br: Av1BitReader&, src: const u8[:]) {
    seq.sb128 = av1_br_read_bit(br, src) != 0;
    seq.filter_intra = av1_br_read_bit(br, src) != 0;
    seq.intra_edge_filter = av1_br_read_bit(br, src) != 0;
    if seq.reduced_still_picture {
        seq.screen_content_tools = 2;
        seq.force_integer_mv = 2;
    } else {
        seq.inter_intra = av1_br_read_bit(br, src) != 0;
        seq.masked_compound = av1_br_read_bit(br, src) != 0;
        seq.warped_motion = av1_br_read_bit(br, src) != 0;
        seq.dual_filter = av1_br_read_bit(br, src) != 0;
        seq.order_hint = av1_br_read_bit(br, src) != 0;
        if seq.order_hint {
            seq.jnt_comp = av1_br_read_bit(br, src) != 0;
            seq.ref_frame_mvs = av1_br_read_bit(br, src) != 0;
        }
        seq.screen_content_tools = av1_read_adaptive_bool(br, src);
        seq.force_integer_mv = if seq.screen_content_tools != 0 { av1_read_adaptive_bool(br, src) } else { 2 };
        if seq.order_hint { seq.order_hint_n_bits = (av1_br_read_bits(br, src, 3) as! i32) + 1; }
    }
    seq.super_res = av1_br_read_bit(br, src) != 0;
    seq.cdef = av1_br_read_bit(br, src) != 0;
    seq.restoration = av1_br_read_bit(br, src) != 0;
}

fn av1_parse_sequence_header(seq: Av1SequenceHeader&, payload: const u8[:]) -> bool {
    var s = Av1SequenceHeader {};
    var br = Av1BitReader {};
    av1_br_init(br);
    s.profile = av1_br_read_bits(br, payload, 3) as! i32;
    if s.profile > 2 { return false; }
    s.still_picture = av1_br_read_bit(br, payload) != 0;
    s.reduced_still_picture = av1_br_read_bit(br, payload) != 0;
    if s.reduced_still_picture && !s.still_picture { return false; }
    if s.reduced_still_picture {
        s.op_points[0].seq_level_idx = 2 + (av1_br_read_bits(br, payload, 3) as! i32);
        let _ = av1_br_read_bits(br, payload, 2);
    } else {
        if !av1_skip_timing_model(s, br, payload) { return false; }
        av1_parse_seq_op_points(s, br, payload);
    }
    s.width_n_bits = (av1_br_read_bits(br, payload, 4) as! i32) + 1;
    s.height_n_bits = (av1_br_read_bits(br, payload, 4) as! i32) + 1;
    s.max_width = (av1_br_read_bits(br, payload, s.width_n_bits) as! i32) + 1;
    s.max_height = (av1_br_read_bits(br, payload, s.height_n_bits) as! i32) + 1;
    if !s.reduced_still_picture {
        s.frame_id_numbers_present = av1_br_read_bit(br, payload) != 0;
        if s.frame_id_numbers_present {
            s.delta_frame_id_n_bits = (av1_br_read_bits(br, payload, 4) as! i32) + 2;
            s.frame_id_n_bits = (av1_br_read_bits(br, payload, 3) as! i32) + s.delta_frame_id_n_bits + 1;
        }
    }
    av1_parse_seq_tools(s, br, payload);
    if !av1_parse_seq_color(s, br, payload) { return false; }
    s.film_grain_present = av1_br_read_bit(br, payload) != 0;
    if br.overread || av1_br_read_bit(br, payload) == 0 { return false; }
    s.valid = true;
    seq = s;
    return true;
}

fn av1_parse_av1c(extra: const u8[:], seq: Av1SequenceHeader&) -> bool {
    guard extra.len >= 4 else { return false; }
    guard (extra[0] & 0x80) != 0 && (extra[0] & 0x7f) == 1 else { return false; }
    var pos: i64 = 4;
    for _ in 4..extra.len {
        if pos >= extra.len { break; }
        let obu = av1_parse_obu_header(extra, pos);
        if !obu.ok { return false; }
        if obu.obu_type == AV1_OBU_SEQ_HDR {
            return av1_parse_sequence_header(seq, extra[obu.payload_start..obu.payload_end]);
        }
        if obu.payload_end <= pos { return false; }
        pos = obu.payload_end;
    }
    return false;
}
