// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Distributable desktop A/V player binary powered by kometa_av, kometa_tv_ui, kometa_audio, and raven.
import std;
import os;
import av from "../av";
import kometa_tv from "..";
import ui from "../ui";
import kometa from "../vendor/kometa-fm";
import etch from "../vendor/goose-etch";
import kometa_audio from "../vendor/kometa-fm/audio";
import raven from "../vendor/goose-raven";

const PLAYER_AUDIO_BUF_FRAMES: u32 = 4096;
const PLAYER_AUDIO_LOW_FRAMES: i64 = 2048;
const PLAYER_SEEK_STEP_US:     i64 = 5_000_000;

struct PlayerState {
    file_size:              i64                    = 0,
    running:                bool                   = true,
    has_pending_frame:      bool                   = false,
    video_eos:              bool                   = false,
    audio_eos:              bool                   = false,
    audio_open:             bool                   = false,
    last_hand_cursor:       bool                   = false,
    was_paused_before_drag: bool                   = false,
    scrub_dirty:            bool                   = false,
    scrub_target_us:        i64                    = 0,
    last_scrub_kidx:        i64                    = -1,
    last_scrub_preview_us:  i64                    = 0,
    seeking_exact:          bool                   = false,
    exact_seek_us:          i64                    = 0,
    tex_id:                 u32                    = 0,
    tex_w:                  i32                    = 0,
    tex_h:                  i32                    = 0,
    font_ui:                u32                    = 0,
    font_ui_bold:           u32                    = 0,
    font_mono:              u32                    = 0,
    icons:                  kometa_tv_ui::HudIcons = kometa_tv_ui::HudIcons { .. },
    last_ns:                i64                    = 0,
    last_ptr_x:             f32                    = -1.0,
    last_ptr_y:             f32                    = -1.0,
    hud_st:                 kometa_tv_ui::HudState = kometa_tv_ui::HudState { .. },
    info:                   kometa_av::AvMediaInfo = kometa_av::AvMediaInfo { .. },
}

fn try_candidate_path(cand: const u8[:], out: u8[>..]&) -> bool {
    guard cand.len > 0 && file_exists(cand) else { return false; }
    out.clear();
    out.append(cand);
    return true;
}

fn resolve_media_path(out: u8[>..]&) -> bool {
    out.clear();
    if arg_count() >= 2 {
        arg(1, out);
        return out.len > 0 && file_exists(out[..]);
    }
    if try_candidate_path("benches/data/sample_av.mp4", out) { return true; }
    if try_candidate_path("sample.mp4", out) { return true; }
    var rdir: u8[>..] = [];
    if resource_dir(rdir) && rdir.len > 0 {
        let c1 = str(rdir[..], "sample_av.mp4");
        if try_candidate_path(c1[..], out) { return true; }
        let c2 = str(rdir[..], "sample.mp4");
        if try_candidate_path(c2[..], out) { return true; }
    }
    return false;
}

fn probe_byte_at(path: const u8[:], off: i64, tmp: u8[>..]&) -> i64 {
    tmp.clear();
    return read_file(path, off, 1, tmp);
}

fn probe_size_bounds(path: const u8[:], tmp: u8[>..]&) -> i64, i64, bool {
    var lo: i64 = 1;
    var hi: i64 = 1;
    for _ in 60 {
        let r = probe_byte_at(path, hi, tmp);
        if r < 0 { return 0, 0, false; }
        if r == 0 { return lo, hi, true; }
        lo = hi + 1;
        if hi > 0x2000_0000_0000_0000 { return 0, 0, false; }
        hi *= 2;
    }
    return lo, hi, true;
}

// Probes exact byte length using bounded 1-byte range reads (exponential + binary search).
fn probe_file_size(path: const u8[:]) -> i64 {
    var tmp: u8[>..] = [];
    let r0 = probe_byte_at(path, 0, tmp);
    if r0 < 0 { return -1; }
    if r0 == 0 { return 0; }

    var lo, hi, ok = probe_size_bounds(path, tmp);
    guard ok else { return -1; }
    while lo < hi {
        let mid = lo + (hi - lo) / 2;
        let r = probe_byte_at(path, mid, tmp);
        if r < 0 { return -1; }
        if r > 0 { lo = mid + 1; } else { hi = mid; }
    }
    return lo;
}

fn pump_av_needs(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    work:       kometa_av::AvWork&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    init_st:    kometa_av::AvStatus,
) -> kometa_av::AvStatus {
    var st = init_st;
    for _ in 512 {
        if st != kometa_av::AvStatus.NeedRead { return st; }
        let req = kometa_av::av_need(s);
        guard req.required else { return st; }
        io_scratch.clear();
        let want = if req.max_bytes > 0 { req.max_bytes } else { 1 };
        let got = read_file(path, req.offset, want, io_scratch);
        if got < 0 { return kometa_av::AvStatus.Error; }
        st = kometa_av::av_feed_read(s, vid, work, req.offset, io_scratch[..]);
    }
    return st;
}

fn resolve_raven_lib(out: u8[>..]&) {
    out.clear();
    var rdir: u8[>..] = [];
    if resource_dir(rdir) && rdir.len > 0 {
        let c1 = str(rdir[..], "raven.dll");
        if file_exists(c1[..]) {
            out.append(c1[..]);
            return;
        }
    }
    if file_exists("vendor/goose-raven/vendor/raven/bin/raven.dll") {
        out.append("vendor/goose-raven/vendor/raven/bin/raven.dll");
    }
}

fn compute_initial_window(vid_w: i64, vid_h: i64) -> i32, i32 {
    guard vid_w > 0 && vid_h > 0 else { return 960, 540; }
    if vid_w >= vid_h {
        var w = clamp(vid_w, 720, 1120);
        var h = (w * vid_h) / vid_w;
        if h > 760 {
            h = 760;
            w = clamp((h * vid_w) / vid_h, 720, 1120);
        }
        h = clamp(h, 400, 760);
        return w as! i32, h as! i32;
    }
    let h = clamp(vid_h, 580, 780);
    let w = clamp((h * vid_w) / vid_h, 560, 1120);
    return w as! i32, h as! i32;
}

fn extract_media_title(path: const u8[:]) -> const u8[:] {
    var start: i64 = 0;
    for i in path.len {
        let b = path[i];
        if b == '/' || b == '\\' {
            start = i + 1;
        }
    }
    if start < path.len {
        return path[start..path.len];
    }
    return "Kometa TV";
}

fn upload_video_frame(frame: const kometa_video::VideoFrame&, st: PlayerState&, rgba_buf: u8[>..]&) {
    guard frame.width > 0 && frame.height > 0 && frame.width <= 8192 && frame.height <= 8192 else {
        return;
    }
    let w = frame.width as! i32;
    let h = frame.height as! i32;
    let need = frame.width * frame.height * 4;
    if rgba_buf.len < need {
        rgba_buf.resize(need, 0);
    }
    let err = kometa_video::to_rgba8(frame, rgba_buf[0..need], 0, kometa_video::RgbaOrder.Rgba);
    guard kometa_video::ok(err) else { return; }

    if st.tex_id != 0 && st.tex_w == w && st.tex_h == h {
        let _ = raven::texture_update_rgba(st.tex_id, rgba_buf[0..need], w, h);
        return;
    }
    if st.tex_id != 0 {
        raven::texture_destroy(st.tex_id);
        st.tex_id = 0;
    }
    st.tex_id = raven::texture_create_rgba(rgba_buf[0..need], w, h);
    if st.tex_id != 0 {
        st.tex_w = w;
        st.tex_h = h;
    }
}

fn step_audio_packet(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    pcm_buf:    f32[:],
) -> i64, kometa_av::AvStatus {
    var w = kometa_av::AvWork { frame: frm, audio_ds: audio_ds, audio_dec: audio_dec };
    let frames, ast = kometa_av::av_step_audio(s, w, pcm_buf);
    guard ast == kometa_av::AvStatus.NeedRead else { return frames, ast; }
    let fed = pump_av_needs(s, vid, w, path, io_scratch, ast);
    guard fed == kometa_av::AvStatus.Ok || fed == kometa_av::AvStatus.Ready else {
        return 0, kometa_av::AvStatus.Eos;
    }
    return kometa_av::av_step_audio(s, w, pcm_buf);
}

fn write_scaled_pcm(sink: kometa_audio::AudioSink&, pcm_buf: f32[:], n_samp: i64, gain: f32) {
    guard n_samp > 0 && n_samp <= pcm_buf.len else { return; }
    for i in n_samp { pcm_buf[i] = pcm_buf[i] * gain; }
    let _ = sink.write_f32(pcm_buf[0..n_samp]);
}

fn pump_one_audio_chunk(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    pcm_buf:    f32[:],
    ch:         i64,
    gain:       f32,
) -> bool {
    guard sink.available_write() >= PLAYER_AUDIO_LOW_FRAMES else { return false; }
    let frames, ast = step_audio_packet(s, vid, frm, audio_ds, audio_dec, path, io_scratch, pcm_buf);
    if ast == kometa_av::AvStatus.AudioPcm && frames > 0 {
        write_scaled_pcm(sink, pcm_buf, frames * ch, gain);
        return true;
    }
    if ast == kometa_av::AvStatus.Eos || ast == kometa_av::AvStatus.Error {
        st.audio_eos = true;
        return false;
    }
    return true;
}

fn pump_audio_ring(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    pcm_buf:    f32[:],
) {
    guard st.audio_open && !st.hud_st.paused && !st.audio_eos && !st.hud_st.dragging_seek && !st.seeking_exact else {
        return;
    }
    let ch:   i64 = if st.info.channels > 0 { st.info.channels } else { 2 };
    let gain: f32 = if st.hud_st.muted { 0.0 } else { st.hud_st.volume };
    for _ in 8 {
        if !pump_one_audio_chunk(s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, pcm_buf, ch, gain) {
            break;
        }
    }
}

fn record_video_step_error(s: const kometa_av::AvSession&, st: PlayerState&) {
    let _, err = kometa_av::av_video_error(s);
    st.video_eos = true;
    st.hud_st.video_error = true;
    st.hud_st.video_err = err;
}

fn step_video_need_read(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
) -> bool {
    var w = kometa_av::AvWork { frame: frm, audio_ds: audio_ds, audio_dec: audio_dec };
    let fed = pump_av_needs(s, vid, w, path, io_scratch, kometa_av::AvStatus.NeedRead);
    if fed == kometa_av::AvStatus.Ok || fed == kometa_av::AvStatus.Ready {
        return true;
    }
    let has_verr, _ = kometa_av::av_video_error(s);
    if fed == kometa_av::AvStatus.Error && has_verr {
        record_video_step_error(s, st);
    } else {
        st.video_eos = true;
    }
    return false;
}

fn step_next_video_frame(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
) -> bool {
    guard !st.video_eos else { return false; }
    for _ in 64 {
        let vst = kometa_av::av_step_video(s, vid, frm);
        match vst {
            VideoFrame => {
                st.has_pending_frame = true;
                return true;
            },
            NeedRead => {
                if !step_video_need_read(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch) {
                    return false;
                }
            },
            Error => {
                record_video_step_error(s, st);
                return false;
            },
            Eos => {
                st.video_eos = true;
                return false;
            },
            _ => {},
        }
    }
    return false;
}

fn pace_and_present_video(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    media_us:   i64,
) {
    guard !st.hud_st.paused && !st.hud_st.dragging_seek && !st.seeking_exact else { return; }
    if !st.has_pending_frame && !st.video_eos {
        let _ = step_next_video_frame(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch);
    }
    guard st.has_pending_frame else { return; }
    for _ in 4 {
        let act = kometa_av::av_clock_decide(media_us, frm.pts_us, frm.duration_us);
        if act == kometa_av::AvSyncAction.Wait { return; }
        if act == kometa_av::AvSyncAction.Present {
            upload_video_frame(frm, st, rgba_buf);
            st.has_pending_frame = false;
            return;
        }
        st.has_pending_frame = false;
        if !step_next_video_frame(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch) {
            upload_video_frame(frm, st, rgba_buf);
            return;
        }
    }
    upload_video_frame(frm, st, rgba_buf);
    st.has_pending_frame = false;
}

fn clamp_seek_target(dur: i64, target_us: i64) -> i64 {
    if target_us <= 0 { return 0; }
    if dur > 0 && target_us > dur { return dur; }
    return target_us;
}

fn seek_target_from_ratio(dur: i64, ratio: f32) -> i64 {
    guard dur > 0 else { return 0; }
    let r_f64: f64 = ratio;
    let d_f64: f64 = dur;
    return clamp_seek_target(dur, (r_f64 * d_f64 + 0.5) as! i64);
}

fn pause_media_for_seek(s: kometa_av::AvSession&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    if !st.hud_st.dragging_seek && !st.seeking_exact {
        st.was_paused_before_drag = st.hud_st.paused;
    }
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_paused(s.clock, true, played);
    if st.audio_open { let _ = sink.pause(); }
}

fn start_exact_seek(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    target_us:  i64,
) {
    let clamped = clamp_seek_target(st.info.duration_us, target_us);
    pause_media_for_seek(s, sink, st);
    st.scrub_dirty = false;
    st.last_scrub_kidx = -1;
    var sst = kometa_av::AvStatus.Ok;
    {
        var w = kometa_av::AvWork { frame: frm, audio_ds: audio_ds, audio_dec: audio_dec };
        sst = kometa_av::av_seek_us(s, vid, w, clamped);
        if sst == kometa_av::AvStatus.NeedRead {
            sst = pump_av_needs(s, vid, w, path, io_scratch, sst);
        }
    }
    guard sst != kometa_av::AvStatus.Error else {
        st.seeking_exact = false;
        return;
    }
    st.video_eos = false;
    st.audio_eos = !st.info.has_audio;
    st.has_pending_frame = false;
    st.hud_st.video_error = false;
    st.hud_st.video_err = kometa_video::VideoError.Ok;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    if st.audio_open { sink.flush(); }
    kometa_av::av_clock_on_audio_seek(s.clock, clamped, played);
    st.seeking_exact = true;
    st.exact_seek_us = clamped;
    st.hud_st.pos_us = clamped;
}

fn finish_exact_seek(s: kometa_av::AvSession&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    st.seeking_exact = false;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_on_audio_seek(s.clock, st.exact_seek_us, played);
    st.hud_st.pos_us = st.exact_seek_us;
    st.hud_st.paused = st.was_paused_before_drag;
    kometa_av::av_clock_set_paused(s.clock, st.was_paused_before_drag, played);
    if st.audio_open && !st.was_paused_before_drag {
        let _ = sink.resume();
    }
}

fn step_exact_seek_once(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
) -> bool {
    let vst = kometa_av::av_step_video_slice(s, vid, frm, 2, false);
    if vst == kometa_av::AvStatus.VideoFrame {
        upload_video_frame(frm, st, rgba_buf);
        st.has_pending_frame = false;
        return true;
    }
    if vst == kometa_av::AvStatus.NeedRead {
        return !step_video_need_read(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch);
    }
    if vst == kometa_av::AvStatus.Error { record_video_step_error(s, st); return true; }
    if vst == kometa_av::AvStatus.Eos { st.video_eos = true; return true; }
    return false;
}

fn step_exact_seek(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
) {
    guard st.seeking_exact else { return; }
    let deadline_ns = clock_ns() + 16_000_000;
    for _ in 128 {
        if step_exact_seek_once(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch, rgba_buf) {
            finish_exact_seek(s, sink, st);
            return;
        }
        if clock_ns() >= deadline_ns { break; }
    }
}

fn decode_scrub_keyframe(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
) -> bool {
    for _ in 8 {
        let vst = kometa_av::av_step_video_slice(s, vid, frm, 16, true);
        if vst == kometa_av::AvStatus.VideoFrame {
            upload_video_frame(frm, st, rgba_buf);
            st.has_pending_frame = false;
            return true;
        }
        if vst == kometa_av::AvStatus.NeedRead {
            if !step_video_need_read(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch) {
                return false;
            }
            continue;
        }
        if vst == kometa_av::AvStatus.Error { record_video_step_error(s, st); return false; }
        if vst == kometa_av::AvStatus.Eos { st.video_eos = true; return false; }
        return false;
    }
    return false;
}

fn toggle_pause(s: kometa_av::AvSession&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    if st.hud_st.dragging_seek || st.seeking_exact {
        let next = !st.was_paused_before_drag;
        st.was_paused_before_drag = next;
        st.hud_st.paused = next;
        return;
    }
    let next_paused = !st.hud_st.paused;
    st.hud_st.paused = next_paused;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_paused(s.clock, next_paused, played);
    if st.audio_open {
        if next_paused { let _ = sink.pause(); } else { let _ = sink.resume(); }
    }
}

fn toggle_mute(s: kometa_av::AvSession&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    let next_muted = !st.hud_st.muted;
    st.hud_st.muted = next_muted;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_muted(s.clock, next_muted, played);
}

fn step_scrub_forward_once(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
) -> i32 {
    let vst = kometa_av::av_step_video_slice(s, vid, frm, 2, false);
    if vst == kometa_av::AvStatus.VideoFrame { return 1; }
    if vst == kometa_av::AvStatus.NeedRead {
        return if step_video_need_read(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch) { 0 } else { -1 };
    }
    if vst == kometa_av::AvStatus.Error { record_video_step_error(s, st); return -1; }
    if vst == kometa_av::AvStatus.Eos { st.video_eos = true; return -1; }
    return 0;
}

fn advance_scrub_same_gop(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    now_us:     i64,
) {
    let deadline_ns = clock_ns() + 12_000_000;
    var got_any = false;
    for _ in 16 {
        if s.last_video_pts_us >= st.scrub_target_us || st.video_eos { break; }
        let r = step_scrub_forward_once(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch);
        if r > 0 { got_any = true; }
        if r < 0 || clock_ns() >= deadline_ns { break; }
    }
    if got_any {
        upload_video_frame(frm, st, rgba_buf);
        st.has_pending_frame = false;
        st.last_scrub_preview_us = now_us;
    }
    if s.last_video_pts_us >= st.scrub_target_us || st.video_eos || st.hud_st.video_error {
        st.scrub_dirty = false;
    }
}

fn pump_scrub_webm(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    now_us:     i64,
) {
    guard st.info.seekable else { st.scrub_dirty = false; return; }
    let elapsed_ok = st.last_scrub_preview_us == 0 || now_us - st.last_scrub_preview_us >= 120_000;
    guard elapsed_ok else { return; }
    let _, seeked = kometa_av::av_seek_video_keyframe(s, vid, st.scrub_target_us);
    if seeked {
        st.video_eos = false;
        st.hud_st.video_error = false;
        st.hud_st.video_err = kometa_video::VideoError.Ok;
        let _ = decode_scrub_keyframe(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch, rgba_buf);
    }
    st.last_scrub_preview_us = now_us;
    st.scrub_dirty = false;
}

fn try_seek_scrub_keyframe(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    kidx:       i64,
    now_us:     i64,
) -> bool {
    let _, seeked = kometa_av::av_seek_video_keyframe(s, vid, st.scrub_target_us);
    st.last_scrub_kidx = kidx;
    st.video_eos = false;
    st.hud_st.video_error = false;
    st.hud_st.video_err = kometa_video::VideoError.Ok;
    if seeked || s.last_video_pts_us < 0 {
        let _ = decode_scrub_keyframe(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch, rgba_buf);
        st.last_scrub_preview_us = now_us;
        st.scrub_dirty = false;
        return true;
    }
    return false;
}

fn pump_scrub_preview(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    now_us:     i64,
) {
    guard st.hud_st.dragging_seek && st.scrub_dirty else { return; }
    let kidx = kometa_av::av_peek_seek_keyframe(s, st.scrub_target_us);
    if kidx < 0 {
        pump_scrub_webm(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch, rgba_buf, now_us);
        return;
    }
    if kidx != st.last_scrub_kidx {
        if try_seek_scrub_keyframe(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch, rgba_buf, kidx, now_us) {
            return;
        }
    }
    let elapsed_ok = st.last_scrub_preview_us == 0 || now_us - st.last_scrub_preview_us >= 35_000;
    guard elapsed_ok else { return; }
    if s.last_video_pts_us >= 0 && st.scrub_target_us > s.last_video_pts_us {
        advance_scrub_same_gop(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch, rgba_buf, now_us);
    } else {
        st.scrub_dirty = false;
    }
}

fn begin_seek_drag(
    win:   raven::GfxWindow,
    s:     kometa_av::AvSession&,
    sink:  kometa_audio::AudioSink&,
    st:    PlayerState&,
    ratio: f32,
) {
    guard st.info.duration_us > 0 else { return; }
    pause_media_for_seek(s, sink, st);
    st.seeking_exact = false;
    st.hud_st.dragging_seek = true;
    st.last_scrub_kidx = -1;
    let target_us = seek_target_from_ratio(st.info.duration_us, ratio);
    st.hud_st.pos_us = target_us;
    st.scrub_target_us = target_us;
    st.scrub_dirty = true;
    raven::window_set_capture(win, true);
}

fn update_seek_drag(lay: const kometa_tv_ui::HudLayout&, st: PlayerState&, px: f32) {
    guard st.info.duration_us > 0 else { return; }
    let target_us = seek_target_from_ratio(st.info.duration_us, kometa_tv_ui::hud_seek_ratio(lay, px));
    st.hud_st.pos_us = target_us;
    st.scrub_target_us = target_us;
    st.scrub_dirty = true;
}

fn finish_seek_drag(
    win:        raven::GfxWindow,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    target_us:  i64,
) {
    st.hud_st.dragging_seek = false;
    raven::window_set_capture(win, false);
    start_exact_seek(s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, target_us);
}

fn set_volume_ratio(
    s:     kometa_av::AvSession&,
    sink:  kometa_audio::AudioSink&,
    st:    PlayerState&,
    ratio: f32,
) {
    let r = kometa_tv_ui::hud_clamp_f32(ratio, 0.0, 1.0);
    st.hud_st.volume = r;
    if r > 0.0 && st.hud_st.muted {
        st.hud_st.muted = false;
        let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
        kometa_av::av_clock_set_muted(s.clock, false, played);
    }
}

fn handle_key_down(
    win:        raven::GfxWindow,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    key:        u32,
) {
    if key == raven::KEY_ESCAPE || key == (raven::R_KEY_Q as! u32) {
        st.running = false;
    } else if key == (raven::R_KEY_SPACE as! u32) {
        toggle_pause(s, sink, st);
    } else if key == raven::KEY_LEFT {
        if !st.hud_st.dragging_seek {
            start_exact_seek(s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, st.hud_st.pos_us - PLAYER_SEEK_STEP_US);
        }
    } else if key == raven::KEY_RIGHT {
        if !st.hud_st.dragging_seek {
            start_exact_seek(s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, st.hud_st.pos_us + PLAYER_SEEK_STEP_US);
        }
    } else if key == raven::KEY_UP {
        set_volume_ratio(s, sink, st, st.hud_st.volume + 0.05);
    } else if key == raven::KEY_DOWN {
        st.hud_st.volume = kometa_tv_ui::hud_clamp_f32(st.hud_st.volume - 0.05, 0.0, 1.0);
    } else if key == (raven::R_KEY_M as! u32) {
        toggle_mute(s, sink, st);
    } else if key == (raven::R_KEY_F as! u32) {
        raven::window_toggle_maximize(win);
    }
}

fn handle_mouse_down(
    win:  raven::GfxWindow,
    lay:  const kometa_tv_ui::HudLayout&,
    s:    kometa_av::AvSession&,
    sink: kometa_audio::AudioSink&,
    st:   PlayerState&,
    px:   f32,
    py:   f32,
) {
    let vis = kometa_tv_ui::hud_is_visible(st.hud_st);
    let act, ratio = kometa_tv_ui::hud_hit_test(lay, vis, px, py);
    match act {
        SeekRatio => { begin_seek_drag(win, s, sink, st, ratio); },
        VolumeRatio => {
            st.hud_st.dragging_vol = true;
            raven::window_set_capture(win, true);
            set_volume_ratio(s, sink, st, ratio);
        },
        TogglePlay => { toggle_pause(s, sink, st); },
        CanvasBlank => { toggle_pause(s, sink, st); },
        ToggleMute => { toggle_mute(s, sink, st); },
        ToggleFullscreen => { raven::window_toggle_maximize(win); },
        DragWindow => { raven::window_begin_move(win); },
        WinMinimize => { raven::window_minimize(win); },
        WinMaximize => { raven::window_toggle_maximize(win); },
        WinClose => { st.running = false; },
        None => {},
    }
}

fn handle_mouse_move(
    lay:  const kometa_tv_ui::HudLayout&,
    s:    kometa_av::AvSession&,
    sink: kometa_audio::AudioSink&,
    st:   PlayerState&,
    px:   f32,
    py:   f32,
) {
    st.hud_st.pointer_in = true;
    st.hud_st.hover_x = px;
    st.hud_st.hover_y = py;
    if st.hud_st.dragging_seek {
        update_seek_drag(lay, st, px);
    } else if st.hud_st.dragging_vol {
        set_volume_ratio(s, sink, st, kometa_tv_ui::hud_vol_ratio(lay, px));
    }
}

fn handle_mouse_up(
    win:        raven::GfxWindow,
    lay:        const kometa_tv_ui::HudLayout&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    px:         f32,
) {
    if st.hud_st.dragging_seek {
        let target = seek_target_from_ratio(st.info.duration_us, kometa_tv_ui::hud_seek_ratio(lay, px));
        finish_seek_drag(win, s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, target);
    }
    if st.hud_st.dragging_vol {
        st.hud_st.dragging_vol = false;
        raven::window_set_capture(win, false);
        set_volume_ratio(s, sink, st, kometa_tv_ui::hud_vol_ratio(lay, px));
    }
}

fn poll_window_events(
    win:        raven::GfxWindow,
    lay:        const kometa_tv_ui::HudLayout&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    now_us:     i64,
) {
    var ev = raven::GfxEvent { .. };
    let lmb_btn = raven::R_MOUSE_LEFT as! u32;
    while raven::poll_event(ev) {
        if ev.kind == raven::GfxEventKind.Close {
            st.running = false;
        } else if ev.kind == raven::GfxEventKind.KeyDown {
            st.hud_st.last_activity_us = now_us;
            handle_key_down(win, s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, ev.key_or_button);
        } else if ev.kind == raven::GfxEventKind.MouseMove {
            st.hud_st.last_activity_us = now_us;
            handle_mouse_move(lay, s, sink, st, ev.x, ev.y);
        } else if ev.kind == raven::GfxEventKind.MouseDown && ev.key_or_button == lmb_btn {
            st.hud_st.last_activity_us = now_us;
            handle_mouse_down(win, lay, s, sink, st, ev.x, ev.y);
        } else if ev.kind == raven::GfxEventKind.MouseUp && ev.key_or_button == lmb_btn {
            handle_mouse_up(win, lay, s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, ev.x);
        }
    }
}

fn open_audio_for_session(
    s:       kometa_av::AvSession&,
    sink:    kometa_audio::AudioSink&,
    st:      PlayerState&,
    pcm_buf: f32[>..]&,
) {
    guard st.info.has_audio && st.info.sample_rate > 0 else { return; }
    let ch: u8 = if st.info.channels > 0 { st.info.channels } else { 2 };
    let cfg = kometa_audio::AudioOutputConfig {
        sample_rate:   st.info.sample_rate,
        channels:      ch,
        buffer_frames: PLAYER_AUDIO_BUF_FRAMES,
        backend:       kometa_audio::AudioBackend.Auto,
    };
    var opened, ok = kometa_audio::audio_open(cfg);
    if !ok {
        st.hud_st.has_audio = false;
        st.audio_eos = true;
        kometa_av::av_clock_init(s.clock, false, 0);
        return;
    }
    sink = opened;
    st.audio_open = true;
    let pcm_cap = kometa_codec::AUDIO_DECODE_CHUNK_MIN_F32;
    pcm_buf.resize(pcm_cap, 0.0);
}

fn is_interactive_hit(act: kometa_tv_ui::HudHitAction) -> bool {
    match act {
        TogglePlay => { return true; },
        SeekRatio => { return true; },
        ToggleMute => { return true; },
        VolumeRatio => { return true; },
        ToggleFullscreen => { return true; },
        WinMinimize => { return true; },
        WinMaximize => { return true; },
        WinClose => { return true; },
        _ => { return false; },
    }
}

fn sync_hover_and_cursor(
    win: raven::GfxWindow,
    lay: const kometa_tv_ui::HudLayout&,
    st:  PlayerState&,
) {
    if st.hud_st.pointer_in {
        let vis = kometa_tv_ui::hud_is_visible(st.hud_st);
        let h_act, _ = kometa_tv_ui::hud_hit_test(lay, vis, st.hud_st.hover_x, st.hud_st.hover_y);
        st.hud_st.hover_action = h_act;
    } else {
        st.hud_st.hover_action = kometa_tv_ui::HudHitAction.None;
    }
    let want_hand = st.hud_st.dragging_seek || st.hud_st.dragging_vol || is_interactive_hit(st.hud_st.hover_action);
    if want_hand != st.last_hand_cursor {
        st.last_hand_cursor = want_hand;
        raven::set_cursor(win, if want_hand { raven::GfxCursor.Hand } else { raven::GfxCursor.Arrow });
    }
}

fn sync_canvas_state(win: raven::GfxWindow, st: PlayerState&) {
    let _, _, cw, ch, cok = raven::canvas_rect(win);
    if cok && cw > 0.0 && ch > 0.0 {
        st.hud_st.win_w = cw;
        st.hud_st.win_h = ch;
    }
    st.hud_st.maximized = raven::window_is_maximized(win);
}

fn sync_pointer_and_fallback(
    win:        raven::GfxWindow,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    now_us:     i64,
) {
    let px, py, lmb, pok = raven::window_get_pointer(win);
    guard pok else {
        st.hud_st.pointer_in = false;
        return;
    }
    let in_win = px >= 0.0 && px <= st.hud_st.win_w && py >= 0.0 && py <= st.hud_st.win_h;
    st.hud_st.pointer_in = in_win;
    st.hud_st.hover_x = px;
    st.hud_st.hover_y = py;
    if in_win && (px != st.last_ptr_x || py != st.last_ptr_y) {
        st.last_ptr_x = px;
        st.last_ptr_y = py;
        st.hud_st.last_activity_us = now_us;
    }
    if !lmb && st.hud_st.dragging_seek {
        finish_seek_drag(win, s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, st.scrub_target_us);
    }
    if !lmb && st.hud_st.dragging_vol {
        st.hud_st.dragging_vol = false;
        raven::window_set_capture(win, false);
    }
}

fn tick_av_playback(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    pcm_buf:    f32[:],
    dt_us:      i64,
    now_us:     i64,
) {
    if st.hud_st.dragging_seek {
        pump_scrub_preview(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch, rgba_buf, now_us);
        return;
    }
    if st.seeking_exact {
        step_exact_seek(s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, rgba_buf);
        if st.seeking_exact { return; }
    }
    kometa_av::av_clock_advance_wall(s.clock, dt_us);
    pump_audio_ring(s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, pcm_buf);
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    let media_us = kometa_av::av_clock_media_us(s.clock, played);
    st.hud_st.pos_us = media_us;
    pace_and_present_video(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch, rgba_buf, media_us);
}

fn run_frame_loop(
    win:        raven::GfxWindow,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    pcm_buf:    f32[:],
) {
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    st.last_ns = clock_ns();
    while st.running {
        raven::gfx_poll_os_events();
        let now_ns = clock_ns();
        let dt_us = if now_ns > st.last_ns { (now_ns - st.last_ns) / 1000 } else { 0 };
        st.last_ns = now_ns;
        let now_us = now_ns / 1000;
        st.hud_st.now_us = now_us;

        sync_canvas_state(win, st);
        let lay = kometa_tv_ui::hud_compute_layout(st.hud_st.win_w, st.hud_st.win_h, st.info.width, st.info.height);
        poll_window_events(win, lay, s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, now_us);
        sync_pointer_and_fallback(win, s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, now_us);
        sync_hover_and_cursor(win, lay, st);

        tick_av_playback(s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, rgba_buf, pcm_buf, dt_us, now_us);

        let title = extract_media_title(path);
        kometa_tv_ui::hud_render(
            dl,
            st.tex_id,
            st.icons,
            lay,
            st.hud_st,
            st.info,
            st.font_ui,
            st.font_ui_bold,
            st.font_mono,
            title,
        );
        let _ = raven::submit_display_list(win, dl);
        let _ = raven::gfx_draw_frame();
        let wait_s = if st.hud_st.dragging_seek || st.seeking_exact { 0.002 } else if st.hud_st.paused { 0.03 } else { 0.006 };
        let _ = raven::gfx_wait_frame(wait_s);
    }
}

fn resolve_media_path_fixed(buf: u8[4096]&) -> i64 {
    var tmp: u8[>..] = [];
    guard resolve_media_path(tmp) && tmp.len > 0 && tmp.len <= 4096 else { return 0; }
    for i in tmp.len { buf[i] = tmp[i]; }
    return tmp.len;
}

fn run_player(
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    path:      const u8[:],
    file_size: i64,
) {
    var st = PlayerState { .. };
    st.file_size = file_size;
    var io_scratch: u8[>..]  = [];
    var rgba_buf:   u8[>..]  = [];
    var pcm_buf:    f32[>..] = [];

    var s = kometa_av::AvSession { .. };
    var av_st = kometa_av::AvStatus.Ok;
    {
        var w = kometa_av::AvWork { frame: frm, audio_ds: audio_ds, audio_dec: audio_dec };
        av_st = kometa_av::av_reset(s, vid, w, st.file_size, true);
        if av_st == kometa_av::AvStatus.NeedRead {
            av_st = pump_av_needs(s, vid, w, path, io_scratch, av_st);
        }
    }
    guard av_st == kometa_av::AvStatus.Ready else {
        print("kometa-tv: unable to probe or decode media file\n");
        return;
    }

    st.info = kometa_av::av_info(s);
    st.hud_st.duration_us = st.info.duration_us;
    st.hud_st.has_audio = st.info.has_audio;
    st.audio_eos = !st.info.has_audio;
    let init_ns = clock_ns();
    st.hud_st.now_us = init_ns / 1000;
    st.hud_st.last_activity_us = st.hud_st.now_us;

    var lib_path: u8[>..] = [];
    resolve_raven_lib(lib_path);
    let cfg = raven::GfxConfig {
        backend:               raven::GfxBackend.Default,
        headless:              false,
        disable_vsync:         false,
        disable_render_thread: false,
    };
    let gerr = raven::gfx_init(cfg, lib_path[..]);
    guard gerr == raven::GfxError.Ok else {
        print("kometa-tv: failed to initialize raven (", raven::gfx_error_name(gerr), ")\n");
        return;
    }
    defer raven::gfx_shutdown();

    let win_w, win_h = compute_initial_window(st.info.width, st.info.height);
    var win, werr = raven::create_canvas_window_ex("Kometa TV", win_w, win_h, raven::WIN_FLAG_CUSTOM_HEADER);
    guard werr == raven::GfxError.Ok else {
        print("kometa-tv: failed to create player window\n");
        return;
    }
    defer raven::destroy_window(win);
    raven::window_set_min_size(win, 480, 320);
    raven::set_window_clear_color(win, kometa_tv_ui::HUD_COL_BACKDROP);

    defer if st.tex_id != 0 {
        raven::texture_destroy(st.tex_id);
        st.tex_id = 0;
    };

    st.hud_st.win_w = win_w;
    st.hud_st.win_h = win_h;
    st.font_ui = raven::font_default();
    let bold_f = raven::font_variant(st.font_ui, raven::FontVariant.Bold);
    st.font_ui_bold = if bold_f != 0 { bold_f } else { st.font_ui };
    st.font_mono = raven::font_monospace();
    st.icons = kometa_tv_ui::hud_icons_create();
    defer kometa_tv_ui::hud_icons_destroy(st.icons);

    var sink = kometa_audio::AudioSink { .. };
    defer sink.close();
    open_audio_for_session(s, sink, st, pcm_buf);

    if step_next_video_frame(s, vid, frm, audio_ds, audio_dec, st, path, io_scratch) {
        upload_video_frame(frm, st, rgba_buf);
        st.has_pending_frame = false;
    }
    pump_audio_ring(s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, pcm_buf[..]);
    run_frame_loop(win, s, vid, frm, audio_ds, audio_dec, sink, st, path, io_scratch, rgba_buf, pcm_buf[..]);
}

fn main() {
    var path_buf: u8[4096] = [0; 4096];
    let path_len = resolve_media_path_fixed(path_buf);
    guard path_len > 0 else {
        print("usage: kometa-tv <path/to/video>\n");
        return;
    }
    let file_size = probe_file_size(path_buf[0..path_len]);
    guard file_size > 0 else {
        print("kometa-tv: file is missing or empty\n");
        return;
    }

    var vp8 = kometa_video::Vp8Decoder { .. };
    var vp9_work = kometa_video::Vp9TileWork { .. };
    var h264 = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    var av1_work = kometa_video::Av1TileWork {};
    var av1_rf = kometa_video::Av1RefMvFrame {};
    var av1_wm = kometa_video::Av1WedgeMaster { data: [] };
    var av1_lr = kometa_video::Av1LrScratch {};
    var frm = kometa_video::VideoFrame { .. };
    var audio_ds = kometa::DeckSource { .. };
    var audio_dec = kometa_codec::AudioDecoder { .. };
    var vid = kometa_tv::VideoCodecWork {
        vp8:      vp8,
        vp9_work: vp9_work,
        h264:     h264,
        h264_dpb: dpb,
        h264_ctx: ctx,
        av1_work: av1_work,
        av1_rf:   av1_rf,
        av1_wm:   av1_wm,
        av1_lr:   av1_lr,
    };
    run_player(vid, frm, audio_ds, audio_dec, path_buf[0..path_len], file_size);
}
