// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Unified video-only decoder facade across VP8, VP9, H.264, and AV1.
namespace kometa_tv;

// Caller-owned codec workspace references required because Goose forbids nested `root struct` owners.
struct VideoCodecWork {
    vp8:         kometa_video::Vp8Decoder&,
    vp9_work:    kometa_video::Vp9TileWork&,
    h264:        kometa_video::H264Decoder&,
    h264_dpb:    kometa_video::H264Dpb&,
    h264_ctx:    kometa_video::H264FrameCtx&,
    av1_work:    kometa_video::Av1TileWork&,
    av1_rf:      kometa_video::Av1RefMvFrame&,
    av1_wm:      kometa_video::Av1WedgeMaster&,
    av1_lr:      kometa_video::Av1LrScratch&,
    anim_canvas: AnimCanvas&,
}

var g_default_vp8:         kometa_video::Vp8Decoder     = kometa_video::Vp8Decoder { .. };
var g_default_vp9_work:    kometa_video::Vp9TileWork    = kometa_video::Vp9TileWork { .. };
var g_default_h264:        kometa_video::H264Decoder    = kometa_video::H264Decoder { .. };
var g_default_h264_dpb:    kometa_video::H264Dpb        = kometa_video::H264Dpb {};
var g_default_h264_ctx:    kometa_video::H264FrameCtx   = kometa_video::H264FrameCtx {};
var g_default_av1_work:    kometa_video::Av1TileWork    = kometa_video::Av1TileWork {};
var g_default_av1_rf:      kometa_video::Av1RefMvFrame  = kometa_video::Av1RefMvFrame {};
var g_default_av1_wm:      kometa_video::Av1WedgeMaster = kometa_video::Av1WedgeMaster { data: [] };
var g_default_av1_lr:      kometa_video::Av1LrScratch   = kometa_video::Av1LrScratch {};
var g_default_anim_canvas: AnimCanvas                   = AnimCanvas {};

// Returns a `VideoCodecWork` wired to module-owned default codec workspaces for single-stream embedders.
fn default_codec_work() -> VideoCodecWork {
    return VideoCodecWork {
        vp8:         g_default_vp8,
        vp9_work:    g_default_vp9_work,
        h264:        g_default_h264,
        h264_dpb:    g_default_h264_dpb,
        h264_ctx:    g_default_h264_ctx,
        av1_work:    g_default_av1_work,
        av1_rf:      g_default_av1_rf,
        av1_wm:      g_default_av1_wm,
        av1_lr:      g_default_av1_lr,
        anim_canvas: g_default_anim_canvas,
    };
}

struct VideoH264Ts {
    used:        bool = false,
    uid:         i32  = 0,
    pts_us:      i64  = 0,
    duration_us: i64  = 0,
}

// Plain stateful unified video decoder wrapping VP8, VP9, H.264, and AV1.
// Strictly video-only; `extradata` is the final field so `VideoDecoder` can live inside `VideoStreamPipeline`.
struct VideoDecoder {
    codec:                 VideoCodec               = VideoCodec.Unknown,
    initialized:           bool                     = false,
    extradata_applied:     bool                     = false,
    width:                 i64                      = 0,
    height:                i64                      = 0,
    frame_cnt:             i64                      = 0,
    last_shown:            bool                     = false,
    nal_len_size:          i32                      = 4,
    vp9:                   kometa_video::Vp9Decoder = kometa_video::Vp9Decoder { .. },
    av1:                   kometa_video::Av1Decoder = kometa_video::Av1Decoder {},
    h264_ts:               VideoH264Ts[32]          = [VideoH264Ts {}; 32],
    skip_export_before_us: i64                      = -1,
    extradata:             u8[>..]                  = [],
}

fn h264_ts_clear(dec: VideoDecoder&) {
    for i in 32 {
        dec.h264_ts[i] = VideoH264Ts {};
    }
}

fn h264_ts_push(dec: VideoDecoder&, uid: i32, pts_us: i64, duration_us: i64) {
    for i in 32 {
        let slot .= dec.h264_ts[i];
        if !slot.used {
            slot = VideoH264Ts { used: true, uid: uid, pts_us: pts_us, duration_us: duration_us };
            return;
        }
    }
    var min_idx: i64 = 0;
    var min_uid = dec.h264_ts[0].uid;
    for i in 1..32 {
        let u = dec.h264_ts[i].uid;
        if u < min_uid {
            min_idx = i;
            min_uid = u;
        }
    }
    if min_idx >= 0 && min_idx < 32 {
        dec.h264_ts[min_idx] = VideoH264Ts { used: true, uid: uid, pts_us: pts_us, duration_us: duration_us };
    }
}

fn h264_ts_take(dec: VideoDecoder&, uid: i32) -> i64, i64, bool {
    for i in 32 {
        let slot .= dec.h264_ts[i];
        if slot.used && slot.uid == uid {
            let pts = slot.pts_us;
            let dur = slot.duration_us;
            slot.used = false;
            return pts, dur, true;
        }
    }
    return 0, 0, false;
}

fn copy_extradata(dst: u8[>..]&, src: const u8[:]) {
    dst.clear();
    dst.append(src);
}

fn reset_active_codec(dec: VideoDecoder&, work: VideoCodecWork&) {
    if dec.codec == VideoCodec.Vp8 {
        kometa_video::vp8_init(work.vp8);
    } else if dec.codec == VideoCodec.Vp9 {
        kometa_video::vp9_init(dec.vp9, work.vp9_work);
    } else if dec.codec == VideoCodec.H264 {
        kometa_video::h264_init(work.h264, work.h264_dpb);
    } else if dec.codec == VideoCodec.Av1 {
        kometa_video::av1_init(dec.av1, work.av1_work, work.av1_rf, work.av1_wm, work.av1_lr);
    }
}

fn apply_stored_extradata(dec: VideoDecoder&, work: VideoCodecWork&) -> kometa_video::VideoError {
    if dec.codec == VideoCodec.H264 {
        let err = kometa_video::h264_set_extradata(work.h264, dec.extradata[..]);
        if !kometa_video::ok(err) { return err; }
        if dec.extradata.len == 0 && dec.nal_len_size >= 1 && dec.nal_len_size <= 4 {
            work.h264.nal_len_size = dec.nal_len_size;
        }
        return kometa_video::VideoError.Ok;
    }
    if dec.codec == VideoCodec.Av1 {
        return kometa_video::av1_set_extradata(dec.av1, work.av1_work, dec.extradata[..]);
    }
    return kometa_video::VideoError.Ok;
}
// Initializes or re-initializes `dec` and the selected workspace inside `work` for `codec`.
fn video_decoder_init(dec: VideoDecoder&, work: VideoCodecWork&, codec: VideoCodec) -> kometa_video::VideoError {
    dec.codec = codec;
    dec.initialized = false;
    dec.extradata_applied = false;
    dec.width = 0;
    dec.height = 0;
    dec.frame_cnt = 0;
    dec.last_shown = false;
    dec.nal_len_size = 4;
    dec.skip_export_before_us = -1;
    h264_ts_clear(dec);
    dec.extradata.clear();
    guard codec != VideoCodec.Unknown else { return kometa_video::VideoError.UnsupportedFormat; }
    reset_active_codec(dec, work);
    dec.initialized = true;
    return kometa_video::VideoError.Ok;
}

// Resets frame and DPB state while keeping the configured codec and any stored extradata.
fn reset(dec: VideoDecoder&, work: VideoCodecWork&) {
    dec.width = 0;
    dec.height = 0;
    dec.frame_cnt = 0;
    dec.last_shown = false;
    dec.skip_export_before_us = -1;
    h264_ts_clear(dec);
    guard dec.initialized && dec.codec != VideoCodec.Unknown else { return; }
    if dec.codec == VideoCodec.Av1 {
        kometa_video::av1_reset(dec.av1, work.av1_work, work.av1_rf, work.av1_lr);
    } else {
        reset_active_codec(dec, work);
    }
    if dec.extradata_applied {
        let _ = apply_stored_extradata(dec, work);
    }
}

// Applies container codec configuration records (`avcC`, `av1C`, optional `vpcC`).
fn set_extradata(
    dec:          VideoDecoder&,
    work:         VideoCodecWork&,
    extra:        const u8[:],
    nal_len_size: i32 = 4,
) -> kometa_video::VideoError {
    guard dec.initialized else { return kometa_video::VideoError.InvalidHeader; }
    copy_extradata(dec.extradata, extra);
    dec.nal_len_size = nal_len_size;
    let err = apply_stored_extradata(dec, work);
    if kometa_video::ok(err) { dec.extradata_applied = true; }
    return err;
}

// Resets `dec` and clears its active codec configuration, status flags, and stored extradata.
fn clear(dec: VideoDecoder&, work: VideoCodecWork&) {
    reset(dec, work);
    dec.codec = VideoCodec.Unknown;
    dec.initialized = false;
    dec.extradata_applied = false;
    dec.skip_export_before_us = -1;
    dec.extradata.clear();
}

// Initializes `dec` for `codec` and applies container extradata in one step.
fn init_with_extradata(
    dec:          VideoDecoder&,
    work:         VideoCodecWork&,
    codec:        VideoCodec,
    extra:        const u8[:],
    nal_len_size: i32 = 4,
) -> kometa_video::VideoError {
    let ierr = video_decoder_init(dec, work, codec);
    if !kometa_video::ok(ierr) { return ierr; }
    return set_extradata(dec, work, extra, nal_len_size);
}

fn record_shown_frame(dec: VideoDecoder&, out: kometa_video::VideoFrame&, pts_us: i64, duration_us: i64) {
    out.pts_us = pts_us;
    out.duration_us = duration_us;
    dec.last_shown = true;
    dec.width = out.width;
    dec.height = out.height;
    dec.frame_cnt += 1;
}

fn decode_direct_codec_pkt(
    dec:         VideoDecoder&,
    work:        VideoCodecWork&,
    pkt:         const u8[:],
    out:         kometa_video::VideoFrame&,
    got_frame:   bool&,
    pts_us:      i64,
    duration_us: i64,
) -> kometa_video::VideoError {
    var err = kometa_video::VideoError.UnsupportedFormat;
    var shown = false;
    if dec.codec == VideoCodec.Vp8 {
        err = kometa_video::vp8_decode_frame(work.vp8, pkt, out);
        shown = work.vp8.last_shown;
    } else if dec.codec == VideoCodec.Vp9 {
        err = kometa_video::vp9_decode_packet(dec.vp9, work.vp9_work, pkt, out);
        shown = dec.vp9.last_shown;
    } else if dec.codec == VideoCodec.Av1 {
        err = kometa_video::av1_decode_packet(dec.av1, work.av1_work, work.av1_rf, work.av1_wm, work.av1_lr, pkt, out);
        shown = dec.av1.last_shown;
    }
    if !kometa_video::ok(err) { return err; }
    if shown {
        got_frame = true;
        record_shown_frame(dec, out, pts_us, duration_us);
    }
    return kometa_video::VideoError.Ok;
}
fn h264_snapshot_dpb(dpb: const kometa_video::H264Dpb&, pre_need: bool[17]&, pre_uid: i32[17]&) {
    var n: i64 = dpb.num_slots;
    guard n >= 0 else { return; }
    if n > 17 { n = 17; }
    for i in n {
        let sl .= dpb.slots[i];
        pre_need[i] = sl.used && sl.need_output;
        pre_uid[i] = sl.uid;
    }
}

fn h264_find_popped_uid(
    dpb:          const kometa_video::H264Dpb&,
    pre_need:     const bool[17]&,
    pre_uid:      const i32[17]&,
    fallback_uid: i32,
) -> i32 {
    var n: i64 = dpb.num_slots;
    guard n >= 0 else { return fallback_uid; }
    if n > 17 { n = 17; }
    for i in n {
        let sl .= dpb.slots[i];
        let puid = pre_uid[i];
        if pre_need[i] && sl.uid == puid && !sl.need_output {
            return puid;
        }
    }
    for i in n {
        let puid = pre_uid[i];
        if pre_need[i] && dpb.slots[i].uid != puid {
            return puid;
        }
    }
    return fallback_uid;
}

fn decode_h264_pkt(
    dec:         VideoDecoder&,
    work:        VideoCodecWork&,
    pkt:         const u8[:],
    out:         kometa_video::VideoFrame&,
    got_frame:   bool&,
    pts_us:      i64,
    duration_us: i64,
) -> kometa_video::VideoError {
    let skip_export = dec.skip_export_before_us >= 0;
    var pre_need: bool[17] = [false; 17];
    var pre_uid:  i32[17]  = [0; 17];
    if !skip_export { h264_snapshot_dpb(work.h264_dpb, pre_need, pre_uid); }
    let uid_before = work.h264_dpb.next_uid;

    if skip_export { work.h264.defer_export = true; }
    let err = kometa_video::h264_decode_packet(work.h264, work.h264_dpb, work.h264_ctx, pkt, out, got_frame);
    if skip_export { work.h264.defer_export = false; }
    if !kometa_video::ok(err) { return err; }

    var fallback_uid = uid_before;
    if work.h264_dpb.next_uid > uid_before {
        fallback_uid = work.h264_dpb.next_uid - 1;
        h264_ts_push(dec, fallback_uid, pts_us, duration_us);
    }
    if skip_export {
        return pop_h264_queued(dec, work, out, got_frame, false);
    }
    if got_frame {
        let uid = h264_find_popped_uid(work.h264_dpb, pre_need, pre_uid, fallback_uid);
        let f_pts, f_dur, has_ts = h264_ts_take(dec, uid);
        let out_pts = if has_ts { f_pts } else { pts_us };
        let out_dur = if has_ts { f_dur } else { duration_us };
        record_shown_frame(dec, out, out_pts, out_dur);
    }
    return kometa_video::VideoError.Ok;
}

// Decodes one coded video packet (or Annex-B NAL unit for H.264) into `out`.
// Sets `got_frame = true` and stamps `out.pts_us`/`out.duration_us` when a visible frame is ready.
fn decode_packet(
    dec:         VideoDecoder&,
    work:        VideoCodecWork&,
    pkt:         const u8[:],
    out:         kometa_video::VideoFrame&,
    got_frame:   bool&,
    pts_us:      i64 = 0,
    duration_us: i64 = 0,
) -> kometa_video::VideoError {
    got_frame = false;
    dec.last_shown = false;
    guard dec.initialized && dec.codec != VideoCodec.Unknown else {
        return kometa_video::VideoError.UnsupportedFormat;
    }
    if dec.codec == VideoCodec.H264 {
        return decode_h264_pkt(dec, work, pkt, out, got_frame, pts_us, duration_us);
    }
    return decode_direct_codec_pkt(dec, work, pkt, out, got_frame, pts_us, duration_us);
}

fn decode_direct_codec_pkt_telem(
    dec:         VideoDecoder&,
    work:        VideoCodecWork&,
    pkt:         const u8[:],
    out:         kometa_video::VideoFrame&,
    got_frame:   bool&,
    pts_us:      i64,
    duration_us: i64,
    telem:       kometa_video::FrameTelemetry&,
) -> kometa_video::VideoError {
    var err = kometa_video::VideoError.UnsupportedFormat;
    var shown = false;
    if dec.codec == VideoCodec.Vp8 {
        err = kometa_video::vp8_decode_frame_with_telemetry(work.vp8, pkt, out, telem);
        shown = work.vp8.last_shown;
    } else if dec.codec == VideoCodec.Vp9 {
        err = kometa_video::vp9_decode_packet_with_telemetry(dec.vp9, work.vp9_work, pkt, out, telem);
        shown = dec.vp9.last_shown;
    } else if dec.codec == VideoCodec.Av1 {
        err = kometa_video::av1_decode_packet_with_telemetry(
            dec.av1, work.av1_work, work.av1_rf, work.av1_wm, work.av1_lr, pkt, out, telem,
        );
        shown = dec.av1.last_shown;
    }
    if !kometa_video::ok(err) { return err; }
    if shown {
        got_frame = true;
        record_shown_frame(dec, out, pts_us, duration_us);
    }
    return kometa_video::VideoError.Ok;
}

fn decode_h264_pkt_telem(
    dec:         VideoDecoder&,
    work:        VideoCodecWork&,
    pkt:         const u8[:],
    out:         kometa_video::VideoFrame&,
    got_frame:   bool&,
    pts_us:      i64,
    duration_us: i64,
    telem:       kometa_video::FrameTelemetry&,
) -> kometa_video::VideoError {
    let skip_export = dec.skip_export_before_us >= 0;
    var pre_need: bool[17] = [false; 17];
    var pre_uid:  i32[17]  = [0; 17];
    if !skip_export { h264_snapshot_dpb(work.h264_dpb, pre_need, pre_uid); }
    let uid_before = work.h264_dpb.next_uid;

    if skip_export { work.h264.defer_export = true; }
    let err = kometa_video::h264_decode_packet_with_telemetry(
        work.h264, work.h264_dpb, work.h264_ctx, pkt, out, got_frame, telem,
    );
    if skip_export { work.h264.defer_export = false; }
    if !kometa_video::ok(err) { return err; }

    var fallback_uid = uid_before;
    if work.h264_dpb.next_uid > uid_before {
        fallback_uid = work.h264_dpb.next_uid - 1;
        h264_ts_push(dec, fallback_uid, pts_us, duration_us);
    }
    if skip_export {
        return pop_h264_queued(dec, work, out, got_frame, false);
    }
    if got_frame {
        let uid = h264_find_popped_uid(work.h264_dpb, pre_need, pre_uid, fallback_uid);
        let f_pts, f_dur, has_ts = h264_ts_take(dec, uid);
        let out_pts = if has_ts { f_pts } else { pts_us };
        let out_dur = if has_ts { f_dur } else { duration_us };
        record_shown_frame(dec, out, out_pts, out_dur);
    }
    return kometa_video::VideoError.Ok;
}

// Decodes one coded video packet and populates `telem` when `telem.enabled` is true.
fn decode_packet_with_telemetry(
    dec:         VideoDecoder&,
    work:        VideoCodecWork&,
    pkt:         const u8[:],
    out:         kometa_video::VideoFrame&,
    got_frame:   bool&,
    telem:       kometa_video::FrameTelemetry&,
    pts_us:      i64 = 0,
    duration_us: i64 = 0,
) -> kometa_video::VideoError {
    if !telem.enabled {
        return decode_packet(dec, work, pkt, out, got_frame, pts_us, duration_us);
    }
    got_frame = false;
    dec.last_shown = false;
    guard dec.initialized && dec.codec != VideoCodec.Unknown else {
        return kometa_video::VideoError.UnsupportedFormat;
    }
    if dec.codec == VideoCodec.H264 {
        return decode_h264_pkt_telem(dec, work, pkt, out, got_frame, pts_us, duration_us, telem);
    }
    return decode_direct_codec_pkt_telem(dec, work, pkt, out, got_frame, pts_us, duration_us, telem);
}

fn pop_h264_queued(
    dec:       VideoDecoder&,
    work:      VideoCodecWork&,
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
    force_all: bool,
) -> kometa_video::VideoError {
    got_frame = false;
    let lim = if force_all { 0 } else { work.h264.reorder_limit };
    let slot = kometa_video::h264_dpb_pick_output(work.h264_dpb, lim, force_all);
    let slot64: i64 = slot;
    guard slot64 >= 0 && slot64 < 17 else { return kometa_video::VideoError.Ok; }
    let uid = work.h264_dpb.slots[slot64].uid;
    let f_pts, f_dur, has_ts = h264_ts_take(dec, uid);
    if !force_all && dec.skip_export_before_us >= 0 && has_ts && f_pts < dec.skip_export_before_us {
        kometa_video::h264_dpb_mark_output_done(work.h264_dpb, slot64);
        return kometa_video::VideoError.Ok;
    }
    let err = kometa_video::h264_export_dpb_slot(work.h264_dpb, slot, out);
    if !kometa_video::ok(err) { return err; }
    got_frame = true;
    let out_pts = if has_ts { f_pts } else { 0 };
    let out_dur = if has_ts { f_dur } else { 0 };
    record_shown_frame(dec, out, out_pts, out_dur);
    return kometa_video::VideoError.Ok;
}

// Drains any additional buffered display-order frames ready after `decode_packet` without EOS.
fn drain_frame(
    dec:       VideoDecoder&,
    work:      VideoCodecWork&,
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
) -> kometa_video::VideoError {
    got_frame = false;
    dec.last_shown = false;
    guard dec.initialized else { return kometa_video::VideoError.UnsupportedFormat; }
    if dec.codec != VideoCodec.H264 { return kometa_video::VideoError.Ok; }
    return pop_h264_queued(dec, work, out, got_frame, false);
}

// Flushes remaining reordered frames at end of stream.
fn flush_frame(
    dec:       VideoDecoder&,
    work:      VideoCodecWork&,
    out:       kometa_video::VideoFrame&,
    got_frame: bool&,
) -> kometa_video::VideoError {
    got_frame = false;
    dec.last_shown = false;
    guard dec.initialized else { return kometa_video::VideoError.UnsupportedFormat; }
    if dec.codec != VideoCodec.H264 { return kometa_video::VideoError.Ok; }
    return pop_h264_queued(dec, work, out, got_frame, true);
}

// Decodes one coded video packet and converts any emitted `VideoFrame` into packed RGBA8/BGRA8.
fn decode_to_rgba8(
    dec:         VideoDecoder&,
    work:        VideoCodecWork&,
    pkt:         const u8[:],
    frame_tmp:   kometa_video::VideoFrame&,
    rgba_out:    u8[:],
    got_frame:   bool&,
    out_stride:  i64                     = 0,
    order:       kometa_video::RgbaOrder = kometa_video::RgbaOrder.Rgba,
    pts_us:      i64                     = 0,
    duration_us: i64                     = 0,
) -> kometa_video::VideoError {
    let err = decode_packet(dec, work, pkt, frame_tmp, got_frame, pts_us, duration_us);
    if !kometa_video::ok(err) || !got_frame { return err; }
    return kometa_video::to_rgba8(frame_tmp, rgba_out, out_stride, order);
}
