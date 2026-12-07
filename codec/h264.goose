// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// ITU-T H.264 top-level stateful decoder (Baseline / CAVLC Main).
// Software implementation of ITU-T H.264; no patent licenses are implied or granted.
namespace kometa_video;

root struct H264Decoder {
    sps_tbl:        H264Sps[>..] = [],
    pps_tbl:        H264Pps[>..] = [],
    last_sh:        H264SliceHdr = h264_empty_slice_hdr(),
    rbsp:           u8[>..]      = [],
    nal_len_size:   i32          = 4,
    avcc_mode:      bool         = false,
    in_frame:       bool         = false,
    frame_keyframe: bool         = false,
    frame_poc:      i32          = 0,
    slice_id:       i32          = 0,
    mbs_done:       i64          = 0,
    mv_l1_grid:     H264Mv[>..]  = [],
    has_b_slice:    bool         = false,
    reorder_limit:  i32          = 0,
}

fn h264_init(dec: H264Decoder&, dpb: H264Dpb&) {
    dec.sps_tbl.resize(0);
    dec.sps_tbl.resize(32, h264_empty_sps());
    dec.pps_tbl.resize(0);
    dec.pps_tbl.resize(256, h264_empty_pps());
    h264_dpb_reset(dpb);
    dec.last_sh = h264_empty_slice_hdr();
    dec.rbsp.clear();
    dec.nal_len_size = 4;
    dec.avcc_mode = false;
    dec.in_frame = false;
    dec.frame_keyframe = false;
    dec.frame_poc = 0;
    dec.slice_id = 0;
    dec.mbs_done = 0;
    dec.mv_l1_grid.clear();
    dec.has_b_slice = false;
    dec.reorder_limit = 0;
}

fn h264_ensure_tables(dec: H264Decoder&) {
    if dec.sps_tbl.len >= 32 && dec.pps_tbl.len >= 256 { return; }
    dec.sps_tbl.resize(0);
    dec.sps_tbl.resize(32, h264_empty_sps());
    dec.pps_tbl.resize(0);
    dec.pps_tbl.resize(256, h264_empty_pps());
}

fn h264_read_be16(src: const u8[:], pos: i64) -> i64 {
    let hi: i64 = src[pos];
    let lo: i64 = src[pos + 1];
    return (hi << 8) | lo;
}

fn h264_store_sps(dec: H264Decoder&) -> VideoError {
    var sps = h264_empty_sps();
    if !h264_parse_sps(dec.rbsp[..], sps) { return VideoError.InvalidHeader; }
    let sid: i64 = sps.sps_id;
    guard sid >= 0 && sid < dec.sps_tbl.len else { return VideoError.InvalidHeader; }
    dec.sps_tbl[sid] = sps;
    return VideoError.Ok;
}

fn h264_store_pps(dec: H264Decoder&) -> VideoError {
    var pps = h264_empty_pps();
    if !h264_parse_pps(dec.rbsp[..], pps) { return VideoError.InvalidHeader; }
    let pid: i64 = pps.pps_id;
    guard pid >= 0 && pid < dec.pps_tbl.len else { return VideoError.InvalidHeader; }
    dec.pps_tbl[pid] = pps;
    return VideoError.Ok;
}

fn h264_sps_reorder_limit(sps: const H264Sps&) -> i32 {
    if sps.num_reorder_frames >= 0 { return sps.num_reorder_frames; }
    if sps.profile_idc == 66 { return 0; }
    return if sps.max_num_ref_frames > 0 { sps.max_num_ref_frames } else { 2 };
}

fn h264_begin_picture(
    dec: H264Decoder&,
    dpb: H264Dpb&,
    ctx: H264FrameCtx&,
    sps: const H264Sps&,
    sh:  const H264SliceHdr&,
) -> VideoError {
    if !h264_frame_ctx_prepare(ctx, sps.mb_width, sps.mb_height) { return VideoError.InvalidDimensions; }
    if !h264_dpb_configure(dpb, sps.mb_width, sps.mb_height, sps.max_num_ref_frames) {
        return VideoError.InvalidDimensions;
    }
    let n4 = sps.mb_width * sps.mb_height * 16;
    dec.mv_l1_grid.resize(0);
    dec.mv_l1_grid.resize(n4, H264Mv {});
    dec.in_frame = true;
    dec.frame_keyframe = sh.is_idr;
    dec.has_b_slice = false;
    dec.reorder_limit = h264_sps_reorder_limit(sps);
    dec.frame_poc = h264_calc_poc(dpb, sps, sh);
    dec.mbs_done = 0;
    return VideoError.Ok;
}

fn h264_dispatch_slice(
    dec: H264Decoder&,
    dpb: const H264Dpb&,
    ctx: H264FrameCtx&,
    br:  H264BitReader&,
    sps: const H264Sps&,
    pps: const H264Pps&,
    sh:  const H264SliceHdr&,
) -> bool {
    var slice_mbs: i64 = 0;
    var slice_ok = false;
    if sh.slice_type == H264_SLICE_B {
        if !pps.entropy_coding_mode { return false; }
        dec.has_b_slice = true;
        var cabac = H264Cabac {};
        var cc = H264CabacMbCtx {};
        slice_ok = h264_decode_cabac_b_slice(
            cabac, ctx, cc, dpb, br, dec.rbsp[..], pps, sh, dec.frame_poc, sps.direct_8x8_inf,
            dec.slice_id, dec.mv_l1_grid[..], slice_mbs,
        );
    } else if pps.entropy_coding_mode {
        var cabac = H264Cabac {};
        var cc = H264CabacMbCtx {};
        slice_ok = h264_decode_cabac_ip_slice(cabac, ctx, cc, dpb, br, dec.rbsp[..], pps, sh, dec.slice_id, slice_mbs);
    } else {
        slice_ok = h264_decode_cavlc_slice(ctx, dpb, br, dec.rbsp[..], pps, sh, dec.slice_id, slice_mbs);
    }
    dec.mbs_done += slice_mbs;
    return slice_ok;
}

fn h264_decode_slice_nal(
    dec:      H264Decoder&,
    dpb:      H264Dpb&,
    ctx:      H264FrameCtx&,
    nri:      u8,
    nal_type: u8,
) -> VideoError {
    var br = H264BitReader { bit_pos: 0, stop_bit_pos: 0, overread: false };
    var sh = h264_empty_slice_hdr();
    if !h264_parse_slice_header(br, dec.rbsp[..], nri, nal_type, dec.sps_tbl[..], dec.pps_tbl[..], sh) {
        return VideoError.CorruptedBitstream;
    }

    let pid: i64 = sh.pps_id;
    let pps = dec.pps_tbl[pid];
    let sid: i64 = pps.sps_id;
    let sps = dec.sps_tbl[sid];
    if sh.slice_type == H264_SLICE_B && !pps.entropy_coding_mode { return VideoError.UnsupportedFormat; }

    if !dec.in_frame {
        let berr = h264_begin_picture(dec, dpb, ctx, sps, sh);
        if !ok(berr) { return berr; }
    }
    dec.last_sh = sh;
    if sh.slice_type == H264_SLICE_P {
        h264_dpb_build_l0(dpb, sps, sh);
    } else if sh.slice_type == H264_SLICE_B {
        h264_dpb_build_b_lists(dpb, sps, sh, dec.frame_poc);
    }

    dec.slice_id += 1;
    if !h264_dispatch_slice(dec, dpb, ctx, br, sps, pps, sh) { return VideoError.CorruptedBitstream; }
    return VideoError.Ok;
}

fn h264_decode_nal_unit(dec: H264Decoder&, dpb: H264Dpb&, ctx: H264FrameCtx&, nal: const u8[:]) -> VideoError {
    h264_ensure_tables(dec);
    let nri, nal_type = h264_unescape_rbsp(nal, dec.rbsp);
    if nal_type == H264_NAL_SPS { return h264_store_sps(dec); }
    if nal_type == H264_NAL_PPS { return h264_store_pps(dec); }
    if nal_type == H264_NAL_SEI || nal_type == H264_NAL_AUD || nal_type == 12 { return VideoError.Ok; }
    if nal_type == H264_NAL_SLICE || nal_type == H264_NAL_IDR_SLICE {
        return h264_decode_slice_nal(dec, dpb, ctx, nri, nal_type);
    }
    return VideoError.Ok;
}

fn h264_store_ps_nal(dec: H264Decoder&, nal: const u8[:]) -> VideoError {
    let _nri, nal_type = h264_unescape_rbsp(nal, dec.rbsp);
    if nal_type == H264_NAL_SPS { return h264_store_sps(dec); }
    if nal_type == H264_NAL_PPS { return h264_store_pps(dec); }
    return VideoError.Ok;
}

fn h264_parse_avcc_seq(dec: H264Decoder&, extra: const u8[:], pos: i64&, cnt: i64) -> VideoError {
    for _i in cnt {
        guard pos + 2 <= extra.len else { return VideoError.InvalidHeader; }
        let nlen = h264_read_be16(extra, pos);
        pos += 2;
        guard nlen > 0 && pos + nlen <= extra.len else { return VideoError.InvalidHeader; }
        let err = h264_store_ps_nal(dec, extra[pos..(pos + nlen)]);
        if !ok(err) { return err; }
        pos += nlen;
    }
    return VideoError.Ok;
}

fn h264_set_avcc_extradata(dec: H264Decoder&, extra: const u8[:]) -> VideoError {
    dec.nal_len_size = ((extra[4] & 3) as! i32) + 1;
    dec.avcc_mode = true;
    var pos: i64 = 6;
    let num_sps: i64 = extra[5] & 0x1F;
    let serr = h264_parse_avcc_seq(dec, extra, pos, num_sps);
    if !ok(serr) { return serr; }
    guard pos < extra.len else { return VideoError.InvalidHeader; }
    let num_pps: i64 = extra[pos];
    pos += 1;
    return h264_parse_avcc_seq(dec, extra, pos, num_pps);
}

// Parses MP4 `avcC` decoder configuration or Annex-B parameter set NAL stream.
fn h264_set_extradata(dec: H264Decoder&, extra: const u8[:]) -> VideoError {
    h264_ensure_tables(dec);
    if extra.len == 0 { return VideoError.Ok; }
    if extra[0] == 1 && extra.len >= 7 { return h264_set_avcc_extradata(dec, extra); }

    dec.avcc_mode = false;
    var pos: i64 = 0;
    while pos < extra.len {
        let start, nlen, has = h264_next_annexb_nal(extra, pos);
        if has {
            let err = h264_store_ps_nal(dec, extra[start..(start + nlen)]);
            if !ok(err) { return err; }
        }
    }
    return VideoError.Ok;
}

fn h264_color_space_from_mc(mc: i32) -> ColorSpace {
    if mc == 1 { return ColorSpace.Bt709; }
    if mc == 9 || mc == 10 { return ColorSpace.Bt2020; }
    return ColorSpace.Bt601;
}

fn h264_copy_plane_crop(dst: u8[:], d_str: i64, src: const u8[:], s_str: i64, ox: i64, oy: i64, w: i64, h: i64) {
    for y in h {
        let s_off = (oy + y) * s_str + ox;
        let d_off = y * d_str;
        for x in w { dst[d_off + x] = src[s_off + x]; }
    }
}

fn h264_export_dpb_slot(dpb: H264Dpb&, slot: i32, out: VideoFrame&) -> VideoError {
    let s: i64 = slot;
    guard s >= 0 && s < dpb.num_slots else { return VideoError.InvalidDimensions; }
    let sl = dpb.slots[slot];
    let cs = h264_color_space_from_mc(sl.matrix_coeffs);
    let cr = if sl.full_range { ColorRange.Full } else { ColorRange.Limited };
    let err = alloc_frame(out, sl.crop_w, sl.crop_h, PixelFormat.Yuv420p, cs, cr);
    if !ok(err) { return err; }

    let ox = sl.crop_l * 2;
    let oy = sl.crop_t * 2;
    guard ox >= 0 && oy >= 0 && ox + sl.crop_w <= dpb.mb_w * 16 && oy + sl.crop_h <= dpb.mb_h * 16 else {
        return VideoError.InvalidDimensions;
    }
    h264_copy_plane_crop(out.y_data[..], out.y_stride, h264_dpb_slot_y(dpb, slot), dpb.y_stride, ox, oy, sl.crop_w, sl.crop_h);
    h264_copy_plane_crop(
        out.u_data[..], out.uv_stride, h264_dpb_slot_u(dpb, slot), dpb.c_stride,
        sl.crop_l, sl.crop_t, out.chroma_width, out.chroma_height,
    );
    h264_copy_plane_crop(
        out.v_data[..], out.uv_stride, h264_dpb_slot_v(dpb, slot), dpb.c_stride,
        sl.crop_l, sl.crop_t, out.chroma_width, out.chroma_height,
    );
    out.keyframe = sl.keyframe;
    h264_dpb_mark_output_done(dpb, slot);
    return VideoError.Ok;
}

fn h264_pop_output_frame(
    dec:       const H264Decoder&,
    dpb:       H264Dpb&,
    out:       VideoFrame&,
    got_frame: bool&,
    force_all: bool,
) -> VideoError {
    got_frame = false;
    let out_slot = h264_dpb_pick_output(dpb, dec.reorder_limit, force_all);
    if out_slot < 0 { return VideoError.Ok; }
    let err = h264_export_dpb_slot(dpb, out_slot, out);
    if !ok(err) { return err; }
    got_frame = true;
    return VideoError.Ok;
}

fn h264_flush_frame(dpb: H264Dpb&, out: VideoFrame&, got_frame: bool&) -> VideoError {
    got_frame = false;
    let out_slot = h264_dpb_pick_output(dpb, 0, true);
    if out_slot < 0 { return VideoError.Ok; }
    let err = h264_export_dpb_slot(dpb, out_slot, out);
    if !ok(err) { return err; }
    got_frame = true;
    return VideoError.Ok;
}

fn h264_finish_frame(
    dec:       H264Decoder&,
    dpb:       H264Dpb&,
    ctx:       H264FrameCtx&,
    out:       VideoFrame&,
    got_frame: bool&,
) -> VideoError {
    got_frame = false;
    if !dec.in_frame { return VideoError.NeedMoreInput; }
    dec.in_frame = false;

    let pid: i64 = dec.last_sh.pps_id;
    guard pid >= 0 && pid < dec.pps_tbl.len && dec.pps_tbl[pid].valid else { return VideoError.InvalidHeader; }
    let sid: i64 = dec.pps_tbl[pid].sps_id;
    guard sid >= 0 && sid < dec.sps_tbl.len && dec.sps_tbl[sid].valid else { return VideoError.InvalidHeader; }
    let sps = dec.sps_tbl[sid];

    if dec.has_b_slice {
        h264_deblock_frame_b(
            ctx.y[..], ctx.u[..], ctx.v[..],
            ctx.y_stride, ctx.c_stride, ctx.mb_w, ctx.mb_h,
            ctx.mb_deblock[..], ctx.mv_grid[..], dec.mv_l1_grid[..],
        );
    } else {
        h264_deblock_frame(
            ctx.y[..], ctx.u[..], ctx.v[..],
            ctx.y_stride, ctx.c_stride, ctx.mb_w, ctx.mb_h,
            ctx.mb_deblock[..], ctx.mv_grid[..],
        );
    }
    let _s = h264_dpb_store_frame(
        dpb, sps, dec.last_sh, dec.frame_poc, true,
        ctx.y[..], ctx.u[..], ctx.v[..], ctx.mv_grid[..], dec.mv_l1_grid[..], dec.has_b_slice,
    );
    return h264_pop_output_frame(dec, dpb, out, got_frame, false);
}

fn h264_next_pkt_nal(dec: const H264Decoder&, pkt: const u8[:], pos: i64&) -> i64, i64, bool {
    if dec.avcc_mode { return h264_next_avcc_nal(pkt, dec.nal_len_size, pos); }
    return h264_next_annexb_nal(pkt, pos);
}

// Decodes one H.264 access unit packet (Annex-B or AVCC depending on `dec.avcc_mode`).
fn h264_decode_packet(
    dec:       H264Decoder&,
    dpb:       H264Dpb&,
    ctx:       H264FrameCtx&,
    pkt:       const u8[:],
    out:       VideoFrame&,
    got_frame: bool&,
) -> VideoError {
    h264_ensure_tables(dec);
    got_frame = false;
    var pos: i64 = 0;
    while pos < pkt.len {
        let start, nlen, has = h264_next_pkt_nal(dec, pkt, pos);
        if has {
            let err = h264_decode_nal_unit(dec, dpb, ctx, pkt[start..(start + nlen)]);
            if !ok(err) { return err; }
        }
    }
    if dec.in_frame && dec.mbs_done >= ctx.mb_w * ctx.mb_h {
        return h264_finish_frame(dec, dpb, ctx, out, got_frame);
    }
    return VideoError.Ok;
}
