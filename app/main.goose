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
const PLAYER_SEEK_SHORT_US:    i64 = 1_000_000;
const PLAYER_SEEK_MED_US:      i64 = 10_000_000;
const PLAYER_SEEK_LONG_US:     i64 = 30_000_000;
const VIDEO_FRAME_QUEUE_LIMIT: i64 = 3;
const AUDIO_TS_OUT_CAP_FRAMES: i64 = 8192;

struct VideoInitMsg {
    ok:             bool                     = false,
    info:           kometa_av::AvMediaInfo   = kometa_av::AvMediaInfo { .. },
    may_have_audio: bool                     = false,
    video_err:      kometa_video::VideoError = kometa_video::VideoError.Ok,
    has_video_err:  bool                     = false,
}

struct CkptCmd {
    focus_us: i64  = 0,
    busy:     bool = false,
    quit:     bool = false,
}

struct VideoFrameMsg {
    epoch:         i64                      = 0,
    seq:           i64                      = 0,
    pts_us:        i64                      = 0,
    dur_us:        i64                      = 0,
    width:         i32                      = 0,
    height:        i32                      = 0,
    is_preview:    bool                     = false,
    eos:           bool                     = false,
    video_err:     kometa_video::VideoError = kometa_video::VideoError.Ok,
    has_video_err: bool                     = false,
    pixels:        u8[]                     = [],
}

root struct PlayerState {
    file_size:              i64                    = 0,
    running:                bool                   = true,
    has_pending_frame:      bool                   = false,
    pending_pts_us:         i64                    = 0,
    pending_dur_us:         i64                    = 0,
    pending_w:              i32                    = 0,
    pending_h:              i32                    = 0,
    video_eos:              bool                   = false,
    audio_eos:              bool                   = false,
    audio_open:             bool                   = false,
    last_hand_cursor:       bool                   = false,
    was_paused_before_drag: bool                   = false,
    scrub_target_us:        i64                    = 0,
    drag_start_x:           f32                    = 0.0,
    drag_press_us:          i64                    = 0,
    drag_preview_sent:      bool                   = false,
    ckpt_started:           bool                   = false,
    last_ckpt_busy:         bool                   = false,
    seek_epoch:             i64                    = 0,
    min_preview_epoch:      i64                    = 0,
    seeking_exact:          bool                   = false,
    exact_seek_us:          i64                    = 0,
    stepping_frame:         bool                   = false,
    last_frame_dur_us:      i64                    = 0,
    last_shown_end_us:      i64                    = 0,
    pending_track_switch:   bool                   = false,
    eos_handled:            bool                   = false,
    tex_id:                 u32                    = 0,
    tex_w:                  i32                    = 0,
    tex_h:                  i32                    = 0,
    shot_rgba:              u8[>..]                = [],
    shot_w:                 i32                    = 0,
    shot_h:                 i32                    = 0,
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

struct PlayerPrefs {
    volume:         f32  = 0.85,
    muted:          bool = false,
    speed_milli:    i32  = kometa_av::AV_SPEED_DEFAULT_MILLI,
    loop_enabled:   bool = false,
    sub_enabled:    bool = true,
    show_stats:     bool = false,
    show_remaining: bool = false,
    font_ui:        u32  = 0,
    font_ui_bold:   u32  = 0,
    font_mono:      u32  = 0,
}

root struct AudioPipe {
    ts:          kometa_dsp::TimeStretchStereo = kometa_dsp::TimeStretchStereo { .. },
    ts_ready:    bool                          = false,
    eos_decoded: bool                          = false,
    in_pos:      i64                           = 0,
    in_frames:   i64                           = 0,
    out_pos:     i64                           = 0,
    out_frames:  i64                           = 0,
    in_buf:      f32[>..]                      = [],
    out_buf:     f32[>..]                      = [],
    tx_buf:      f32[>..]                      = [],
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

fn build_playlist_from_single_arg(pl: kometa_av::MediaPlaylist&, single_path: const u8[:]) -> bool {
    guard single_path.len > 0 && file_exists(single_path) else { return false; }
    var parent: u8[>..] = [];
    if kometa_av::playlist_parent_dir(single_path, parent) {
        var listing: u8[>..] = [];
        if list_dir(parent[..], listing) {
            let _ = kometa_av::playlist_from_dir_listing(pl, parent[..], listing[..], single_path);
        }
    }
    if kometa_av::playlist_count(pl) == 0 {
        let _ = kometa_av::playlist_push(pl, single_path);
        pl.cur_idx = 0;
    }
    return kometa_av::playlist_count(pl) > 0;
}

fn build_startup_playlist(pl: kometa_av::MediaPlaylist&) -> bool {
    kometa_av::playlist_clear(pl);
    let argc = arg_count();
    var tmp: u8[>..] = [];
    if argc >= 3 {
        for i in 1..argc {
            tmp.clear();
            arg(i, tmp);
            if tmp.len > 0 && file_exists(tmp[..]) {
                let _ = kometa_av::playlist_push(pl, tmp[..]);
            }
        }
        pl.cur_idx = 0;
        return kometa_av::playlist_count(pl) > 0;
    }
    if argc == 2 {
        tmp.clear();
        arg(1, tmp);
        return build_playlist_from_single_arg(pl, tmp[..]);
    }
    if resolve_media_path(tmp) {
        let _ = kometa_av::playlist_push(pl, tmp[..]);
        pl.cur_idx = 0;
        return true;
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

fn pump_video_needs(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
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
        st = kometa_av::av_feed_video_read(s, vid, req.offset, io_scratch[..]);
    }
    return st;
}

fn pump_audio_ds_needs(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    init_st:   kometa::DeckSourceStatus,
) -> kometa::DeckSourceStatus {
    var dst = init_st;
    for _ in 512 {
        if dst != kometa::DeckSourceStatus.NeedRead { return dst; }
        let nd = audio_ds.need();
        guard nd.required else { return dst; }
        audio_io.clear();
        let want = if nd.max_bytes > 0 { nd.max_bytes } else { 1 };
        let got = read_file(path, nd.offset, want, audio_io);
        if got < 0 { return kometa::DeckSourceStatus.Error; }
        dst = audio_ds.feed_read(audio_dec, nd.offset, audio_io[..]);
    }
    return dst;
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
    let n = path.len;
    var start: i64 = 0;
    for i in n {
        let b = path[i];
        if b == '/' || b == '\\' {
            start = i + 1;
        }
    }
    if start >= 0 && start < n {
        return path[start..n];
    }
    return "Kometa TV";
}

fn owned_bytes(src: const u8[:]) -> u8[] {
    let out: u8[] = src;
    return out;
}

fn save_shot_frame(st: PlayerState&, rgba: const u8[:], w: i32, h: i32) {
    let need = rgba.len;
    guard w > 0 && h > 0 && need > 0 else { return; }
    st.shot_rgba.resize(need, 0);
    guard st.shot_rgba.len >= need else { return; }
    kometa_av::copy_bytes_range(st.shot_rgba[..], 0, rgba);
    st.shot_w = w;
    st.shot_h = h;
}

fn upload_rgba_pixels(st: PlayerState&, rgba: const u8[:], w: i32, h: i32) {
    guard w > 0 && h > 0 && w <= 8192 && h <= 8192 else { return; }
    let w64: i64 = w;
    let h64: i64 = h;
    let need = w64 * h64 * 4;
    guard need > 0 && rgba.len >= need else { return; }
    save_shot_frame(st, rgba[0..need], w, h);
    if st.tex_id != 0 && st.tex_w == w && st.tex_h == h {
        let _ = raven::texture_update_rgba(st.tex_id, rgba[0..need], w, h);
        return;
    }
    if st.tex_id != 0 {
        raven::texture_destroy(st.tex_id);
        st.tex_id = 0;
    }
    st.tex_id = raven::texture_create_rgba(rgba[0..need], w, h);
    if st.tex_id != 0 {
        st.tex_w = w;
        st.tex_h = h;
    }
}

fn bmp_push_le16(out: u8[>..]&, v: i32) {
    out.push((v & 0xff) as! u8);
    out.push(((v >> 8) & 0xff) as! u8);
}

fn bmp_push_le32(out: u8[>..]&, v: i64) {
    out.push((v & 0xff) as! u8);
    out.push(((v >> 8) & 0xff) as! u8);
    out.push(((v >> 16) & 0xff) as! u8);
    out.push(((v >> 24) & 0xff) as! u8);
}

fn append_bmp_headers(out: u8[>..]&, w: i32, h: i32, pixel_bytes: i64) {
    out.push(0x42);
    out.push(0x4d);
    bmp_push_le32(out, 54 + pixel_bytes);
    bmp_push_le16(out, 0);
    bmp_push_le16(out, 0);
    bmp_push_le32(out, 54);
    bmp_push_le32(out, 40);
    bmp_push_le32(out, w);
    bmp_push_le32(out, h);
    bmp_push_le16(out, 1);
    bmp_push_le16(out, 24);
    bmp_push_le32(out, 0);
    bmp_push_le32(out, pixel_bytes);
    bmp_push_le32(out, 2835);
    bmp_push_le32(out, 2835);
    bmp_push_le32(out, 0);
    bmp_push_le32(out, 0);
}

fn encode_rgba_bmp(rgba: const u8[:], w: i32, h: i32, out: u8[>..]&) -> bool {
    guard w > 0 && h > 0 && w <= 8192 && h <= 8192 else { return false; }
    let w64: i64 = w;
    let h64: i64 = h;
    let row_bytes = w64 * 4;
    guard rgba.len >= row_bytes * h64 else { return false; }
    let row_raw = w64 * 3;
    let row_pad = (4 - (row_raw % 4)) % 4;
    let stride = row_raw + row_pad;
    let pixel_bytes = stride * h64;
    out.clear();
    append_bmp_headers(out, w, h, pixel_bytes);
    for y in h64 {
        let sy = h64 - 1 - y;
        let row_off = sy * row_bytes;
        guard row_off >= 0 && row_off + row_bytes <= rgba.len else { return false; }
        let src_row = rgba[row_off..row_off + row_bytes];
        for x in w64 {
            let px = x * 4;
            guard px >= 0 && px + 3 < src_row.len else { break; }
            out.push(src_row[px + 2]);
            out.push(src_row[px + 1]);
            out.push(src_row[px]);
        }
        for _ in row_pad { out.push(0); }
    }
    return true;
}

fn build_screenshot_path(media_path: const u8[:], pos_us: i64, out: u8[>..]&) {
    var last_sep: i64 = -1;
    var last_dot: i64 = -1;
    for i in media_path.len {
        let ch = media_path[i];
        if ch == 0x2f || ch == 0x5c {
            last_sep = i;
        } else if ch == 0x2e {
            last_dot = i;
        }
    }
    let stem_end = if last_dot > last_sep { last_dot } else { media_path.len };
    let stem = if stem_end > 0 { media_path[0..stem_end] } else { "kometa_tv" };
    let sec = if pos_us > 0 { pos_us / 1_000_000 } else { 0 };
    let s = str(stem, "_shot_", sec, "s.bmp");
    out.clear();
    out.append(s[..]);
}

fn take_screenshot(st: PlayerState&, path: const u8[:], now_us: i64) {
    let w64: i64 = st.shot_w;
    let h64: i64 = st.shot_h;
    guard w64 > 0 && h64 > 0 && st.shot_rgba.len >= w64 * h64 * 4 else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "No frame", now_us);
        return;
    }
    var out_path: u8[>..] = [];
    build_screenshot_path(path, st.hud_st.pos_us, out_path);
    var bmp: u8[>..] = [];
    guard encode_rgba_bmp(st.shot_rgba[..], st.shot_w, st.shot_h, bmp) else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Screenshot failed", now_us);
        return;
    }
    if write_file(out_path[..], bmp[..]) {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Saved screenshot", now_us);
    } else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Screenshot failed", now_us);
    }
}

fn probe_audio_on_main(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    st:        PlayerState&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
) {
    audio_dec.reset();
    audio_ds.reset(st.file_size, true);
    let dst = pump_audio_ds_needs(audio_ds, audio_dec, path, audio_io, kometa::DeckSourceStatus.NeedRead);
    if dst == kometa::DeckSourceStatus.Ready {
        let dinfo = audio_ds.info();
        st.info.has_audio = true;
        st.info.audio_codec = dinfo.format;
        st.info.sample_rate = dinfo.sample_rate;
        st.info.channels = dinfo.channels;
        if st.info.duration_us <= 0 && dinfo.duration_ms > 0 {
            st.info.duration_us = (dinfo.duration_ms as! i64) * 1000;
        }
        st.audio_eos = false;
        return;
    }
    st.info.has_audio = false;
    st.audio_eos = true;
}

fn audio_pipe_reset(ap: AudioPipe&) {
    if ap.ts_ready { ap.ts.reset(); }
    ap.eos_decoded = false;
    ap.in_pos = 0;
    ap.in_frames = 0;
    ap.out_pos = 0;
    ap.out_frames = 0;
}

fn audio_pipe_init(ap: AudioPipe&, sample_rate: u32, channels: u8, speed_milli: i32) {
    ap.eos_decoded = false;
    ap.in_pos = 0;
    ap.in_frames = 0;
    ap.out_pos = 0;
    ap.out_frames = 0;
    if (channels == 1 || channels == 2) && sample_rate > 0 {
        let rate: f64 = speed_milli / 1000.0;
        ap.ts_ready = ap.ts.init(sample_rate, rate);
        if ap.ts_ready {
            ap.out_buf.resize(AUDIO_TS_OUT_CAP_FRAMES * 2, 0.0);
            ap.tx_buf.resize(AUDIO_TS_OUT_CAP_FRAMES * 2, 0.0);
            return;
        }
    }
    ap.ts_ready = false;
}

fn audio_pipe_flush_out(ap: AudioPipe&, sink: kometa_audio::AudioSink&, gain: f32) -> bool {
    if ap.out_pos >= ap.out_frames {
        ap.out_pos = 0;
        ap.out_frames = 0;
        return true;
    }
    let avail = sink.available_write();
    guard avail > 0 else { return false; }
    let rem = ap.out_frames - ap.out_pos;
    var take = if avail < rem { avail } else { rem };
    if take > AUDIO_TS_OUT_CAP_FRAMES { take = AUDIO_TS_OUT_CAP_FRAMES; }
    let src_off = ap.out_pos * 2;
    let n_samp = take * 2;
    guard src_off >= 0 && src_off + n_samp <= ap.out_buf.len && n_samp <= ap.tx_buf.len else { return false; }
    for i in n_samp {
        ap.tx_buf[i] = ap.out_buf[src_off + i] * gain;
    }
    let wrote = sink.write_f32(ap.tx_buf[0..n_samp]);
    if wrote > 0 {
        ap.out_pos += wrote;
    }
    if ap.out_pos >= ap.out_frames {
        ap.out_pos = 0;
        ap.out_frames = 0;
        return true;
    }
    return false;
}

fn audio_pipe_fill_in(ap: AudioPipe&, pcm_buf: const f32[:], frames: i64, src_ch: i64) -> bool {
    guard frames > 0 else { return false; }
    let need = frames * 2;
    ap.in_buf.resize(need, 0.0);
    guard ap.in_buf.len >= need else { return false; }
    if src_ch == 1 {
        guard frames <= pcm_buf.len else { return false; }
        for f in frames {
            let s = pcm_buf[f];
            ap.in_buf[f * 2] = s;
            ap.in_buf[f * 2 + 1] = s;
        }
    } else {
        guard need <= pcm_buf.len else { return false; }
        for i in need {
            ap.in_buf[i] = pcm_buf[i];
        }
    }
    ap.in_pos = 0;
    ap.in_frames = frames;
    return true;
}

fn seek_audio_main(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    target_us: i64,
) {
    audio_pipe_reset(ap);
    guard st.info.has_audio else { st.audio_eos = true; return; }
    st.audio_eos = false;
    let target_ms = (target_us as! u64) / 1000;
    var sst = audio_ds.seek_to_ms(audio_dec, target_ms);
    if sst == kometa::DeckSourceStatus.NeedRead {
        sst = pump_audio_ds_needs(audio_ds, audio_dec, path, audio_io, sst);
    }
    if sst == kometa::DeckSourceStatus.Ready {
        if audio_ds.phase == kometa::DeckPhase.Eos { st.audio_eos = true; }
    } else {
        st.audio_eos = true;
    }
}

fn step_audio_chunk_main(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
) -> i64, kometa::DeckSourceStatus {
    for _ in 4 {
        let res, dst = audio_ds.step(audio_dec, pcm_buf);
        if dst == kometa::DeckSourceStatus.NeedRead {
            let fed = pump_audio_ds_needs(audio_ds, audio_dec, path, audio_io, dst);
            if fed == kometa::DeckSourceStatus.Ready { continue; }
            if fed == kometa::DeckSourceStatus.Eos { return 0, kometa::DeckSourceStatus.Eos; }
            return 0, kometa::DeckSourceStatus.Error;
        }
        if dst == kometa::DeckSourceStatus.Ready { continue; }
        return res.frames_written, dst;
    }
    return 0, kometa::DeckSourceStatus.Ready;
}

fn write_scaled_pcm(sink: kometa_audio::AudioSink&, pcm_buf: f32[:], n_samp: i64, gain: f32) {
    guard n_samp > 0 && n_samp <= pcm_buf.len else { return; }
    for i in n_samp { pcm_buf[i] = pcm_buf[i] * gain; }
    let _ = sink.write_f32(pcm_buf[0..n_samp]);
}

fn pump_one_audio_chunk(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
    ch:        i64,
    gain:      f32,
) -> bool {
    guard sink.available_write() >= PLAYER_AUDIO_LOW_FRAMES else { return false; }
    let frames, dst = step_audio_chunk_main(audio_ds, audio_dec, path, audio_io, pcm_buf);
    if dst == kometa::DeckSourceStatus.PcmFrame && frames > 0 {
        write_scaled_pcm(sink, pcm_buf, frames * ch, gain);
        return true;
    }
    if dst == kometa::DeckSourceStatus.Eos || dst == kometa::DeckSourceStatus.Error {
        st.audio_eos = true;
        return false;
    }
    return true;
}

fn audio_pipe_ensure_input(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
    src_ch:    i64,
) -> bool {
    if ap.in_pos < ap.in_frames || ap.eos_decoded { return true; }
    let frames, dst = step_audio_chunk_main(audio_ds, audio_dec, path, audio_io, pcm_buf);
    if dst == kometa::DeckSourceStatus.PcmFrame && frames > 0 {
        let _ = audio_pipe_fill_in(ap, pcm_buf, frames, src_ch);
        return true;
    }
    if dst == kometa::DeckSourceStatus.Eos || dst == kometa::DeckSourceStatus.Error {
        ap.eos_decoded = true;
        return true;
    }
    return false;
}

fn pump_one_stretched_chunk(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
    src_ch:    i64,
    gain:      f32,
) -> bool {
    if !audio_pipe_flush_out(ap, sink, gain) { return false; }
    let avail = sink.available_write();
    guard avail > 0 else { return false; }
    if ap.in_pos >= ap.in_frames && !ap.eos_decoded && avail < PLAYER_AUDIO_LOW_FRAMES {
        return false;
    }
    if !audio_pipe_ensure_input(audio_ds, audio_dec, ap, path, audio_io, pcm_buf, src_ch) {
        return true;
    }
    let lo = ap.in_pos * 2;
    let hi = ap.in_frames * 2;
    let in_slice = if lo >= 0 && lo < hi && hi <= ap.in_buf.len { ap.in_buf[lo..hi] } else { ap.in_buf[0..0] };
    let consumed, written = ap.ts.process_stereo(in_slice, ap.out_buf[..]);
    ap.in_pos += consumed;
    if ap.in_pos >= ap.in_frames {
        ap.in_pos = 0;
        ap.in_frames = 0;
    }
    ap.out_pos = 0;
    ap.out_frames = written;
    if written > 0 {
        let _ = audio_pipe_flush_out(ap, sink, gain);
        return true;
    }
    if ap.eos_decoded && ap.in_pos >= ap.in_frames {
        st.audio_eos = true;
        return false;
    }
    return consumed > 0;
}

fn pump_audio_ring(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
) {
    guard st.audio_open && !st.hud_st.paused && !st.audio_eos && !st.hud_st.dragging_seek && !st.seeking_exact else {
        return;
    }
    let ch:   i64 = if st.info.channels > 0 { st.info.channels } else { 2 };
    let gain: f32 = if st.hud_st.muted { 0.0 } else { st.hud_st.volume };
    for _ in 8 {
        let ok = if ap.ts_ready {
            pump_one_stretched_chunk(audio_ds, audio_dec, sink, st, ap, path, audio_io, pcm_buf, ch, gain)
        } else {
            pump_one_audio_chunk(audio_ds, audio_dec, sink, st, path, audio_io, pcm_buf, ch, gain)
        };
        if !ok { break; }
    }
}

fn drain_video_cmds(ctrl: kometa_av::VideoWorkerCtrl&) {
    loop {
        let cmd, ok = qpoll<kometa_av::VideoCmd>();
        guard ok else { return; }
        kometa_av::worker_accept_cmd(ctrl, cmd);
        if ctrl.quit { return; }
    }
}

fn try_qput_video_frame(
    epoch:         i64,
    seq:           i64,
    pts_us:        i64,
    dur_us:        i64,
    width:         i32,
    height:        i32,
    is_preview:    bool,
    eos:           bool,
    video_err:     kometa_video::VideoError,
    has_video_err: bool,
    pixels:        const u8[:],
) -> bool {
    return qput(VideoFrameMsg {
        epoch:         epoch,
        seq:           seq,
        pts_us:        pts_us,
        dur_us:        dur_us,
        width:         width,
        height:        height,
        is_preview:    is_preview,
        eos:           eos,
        video_err:     video_err,
        has_video_err: has_video_err,
        pixels:        pixels,
    });
}

fn worker_wait_frame_queue(ctrl: kometa_av::VideoWorkerCtrl&, must_deliver: bool) -> bool {
    if !must_deliver && !ctrl.playing {
        let cmd = qget<kometa_av::VideoCmd>();
        kometa_av::worker_accept_cmd(ctrl, cmd);
        return !ctrl.quit && !ctrl.has_pending_cmd;
    }
    let cmd, got = qget<kometa_av::VideoCmd>(2);
    if got {
        kometa_av::worker_accept_cmd(ctrl, cmd);
        return !ctrl.quit && !ctrl.has_pending_cmd;
    }
    return true;
}

fn emit_video_frame_msg(
    ctrl:          kometa_av::VideoWorkerCtrl&,
    epoch:         i64,
    pts_us:        i64,
    dur_us:        i64,
    width:         i32,
    height:        i32,
    is_preview:    bool,
    must_deliver:  bool,
    eos:           bool,
    video_err:     kometa_video::VideoError,
    has_video_err: bool,
    pixels:        const u8[:],
) -> bool {
    let seq = kometa_av::worker_next_seq(ctrl);
    loop {
        if try_qput_video_frame(
            epoch, seq, pts_us, dur_us, width, height,
            is_preview, eos, video_err, has_video_err, pixels,
        ) {
            return true;
        }
        if !worker_wait_frame_queue(ctrl, must_deliver) { return false; }
    }
}

fn key_cache_emit_hit(
    kc:       const kometa_av::KeyCache&,
    slot_idx: i64,
    ctrl:     kometa_av::VideoWorkerCtrl&,
    epoch:    i64,
) -> bool {
    let pix, sl, ok = kometa_av::key_cache_slot_slice(kc, slot_idx);
    guard ok else { return false; }
    return emit_video_frame_msg(
        ctrl, epoch, sl.pts_us, sl.dur_us, sl.width, sl.height,
        true, true, false, kometa_video::VideoError.Ok, false, pix,
    );
}

fn emit_worker_frame_rgba(
    frm:          const kometa_video::VideoFrame&,
    kc:           kometa_av::KeyCache&,
    ctrl:         kometa_av::VideoWorkerCtrl&,
    rgba_buf:     u8[>..]&,
    epoch:        i64,
    is_preview:   bool,
    must_deliver: bool,
    cache_kidx:   i64,
) -> bool {
    let need, w, h, ok = kometa_av::convert_frame_to_rgba(frm, rgba_buf);
    guard ok && need > 0 && need <= rgba_buf.len else { return false; }
    if cache_kidx >= 0 {
        kometa_av::key_cache_put(kc, cache_kidx, frm.pts_us, frm.duration_us, w, h, rgba_buf[0..need]);
    }
    return emit_video_frame_msg(
        ctrl, epoch, frm.pts_us, frm.duration_us, w, h,
        is_preview, must_deliver, false, kometa_video::VideoError.Ok, false,
        rgba_buf[0..need],
    );
}

fn emit_worker_status_msg(
    s:            const kometa_av::AvSession&,
    ctrl:         kometa_av::VideoWorkerCtrl&,
    epoch:        i64,
    is_preview:   bool,
    must_deliver: bool,
    has_err:      bool,
) {
    let _, err = kometa_av::av_video_error(s);
    const EMPTY: u8[1] = [0];
    let _ = emit_video_frame_msg(
        ctrl, epoch, 0, 0, 0, 0,
        is_preview, must_deliver, true, err, has_err,
        EMPTY[0..0],
    );
}

fn worker_keyframe_need_read(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
) -> kometa_av::AvStatus {
    let fed = pump_video_needs(s, vid, path, io_scratch, kometa_av::AvStatus.NeedRead);
    if fed == kometa_av::AvStatus.Ok || fed == kometa_av::AvStatus.Ready {
        return kometa_av::AvStatus.Ok;
    }
    let has_err, _ = kometa_av::av_video_error(s);
    if fed == kometa_av::AvStatus.Error && has_err {
        return kometa_av::AvStatus.Error;
    }
    return kometa_av::AvStatus.Eos;
}

fn worker_decode_keyframe(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
) -> kometa_av::AvStatus {
    for _ in 16 {
        drain_video_cmds(ctrl);
        if ctrl.quit { return kometa_av::AvStatus.Eos; }
        var vst = kometa_av::av_step_video_slice(s, vid, frm, 16, true);
        if vst == kometa_av::AvStatus.NeedRead {
            vst = worker_keyframe_need_read(s, vid, path, io_scratch);
        }
        if vst != kometa_av::AvStatus.Ok { return vst; }
    }
    return kometa_av::AvStatus.Ok;
}

fn worker_decode_mp4_keyframe(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    epoch:      i64,
    target_us:  i64,
    kidx:       i64,
) -> bool {
    let _, seeked = kometa_av::av_seek_video_keyframe(s, vid, target_us, true);
    guard seeked else { return false; }
    let vst = worker_decode_keyframe(s, vid, frm, ctrl, path, io_scratch);
    if vst == kometa_av::AvStatus.VideoFrame {
        ctrl.eos = false;
        let emitted = emit_worker_frame_rgba(frm, kc, ctrl, rgba_buf, epoch, true, true, kidx);
        if emitted { kometa_av::worker_record_keyframe_shown(ctrl, kidx); }
        return emitted;
    }
    if vst == kometa_av::AvStatus.Error {
        ctrl.eos = true;
        emit_worker_status_msg(s, ctrl, epoch, true, true, true);
    } else if vst == kometa_av::AvStatus.Eos {
        ctrl.eos = true;
    }
    return false;
}

fn worker_execute_mp4_plan(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    epoch:      i64,
    plan:       kometa_av::ScrubPlan,
) {
    if plan.action == kometa_av::ScrubAction.CacheHit {
        if key_cache_emit_hit(kc, plan.cache_slot, ctrl, epoch) {
            kometa_av::worker_record_keyframe_shown(ctrl, plan.kidx);
        }
        return;
    }
    if plan.action == kometa_av::ScrubAction.DecodeKeyframe {
        let _ = worker_decode_mp4_keyframe(
            s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, epoch, plan.target_us, plan.kidx,
        );
    }
}

fn worker_wait_webm_step(
    ctrl:   kometa_av::VideoWorkerCtrl&,
    cmd:    kometa_av::VideoCmd&,
    rem_ms: i64,
) -> bool {
    let next_cmd, got = qget<kometa_av::VideoCmd>(rem_ms);
    if !got { return true; }
    return kometa_av::worker_accept_webm_wait_cmd(ctrl, cmd, next_cmd);
}

fn worker_wait_webm_rate(ctrl: kometa_av::VideoWorkerCtrl&, cmd: kometa_av::VideoCmd&) -> bool {
    for _ in 64 {
        let now_us = clock_ns() / 1000;
        let rem_ms = kometa_av::worker_webm_scrub_wait_ms(ctrl.last_webm_scrub_us, now_us);
        if rem_ms == 0 { return true; }
        if !worker_wait_webm_step(ctrl, cmd, rem_ms) { return false; }
    }
    return true;
}

fn worker_handle_scrub_webm(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        kometa_av::VideoCmd,
) {
    guard s.info.seekable else { return; }
    var cur_cmd = cmd;
    guard worker_wait_webm_rate(ctrl, cur_cmd) else { return; }
    ctrl.playing = false;
    ctrl.epoch = cur_cmd.epoch;
    let _, seeked = kometa_av::av_seek_video_keyframe(s, vid, cur_cmd.target_us, true);
    ctrl.last_webm_scrub_us = clock_ns() / 1000;
    guard seeked else { return; }
    let vst = worker_decode_keyframe(s, vid, frm, ctrl, path, io_scratch);
    if vst == kometa_av::AvStatus.VideoFrame {
        ctrl.eos = false;
        let _ = emit_worker_frame_rgba(frm, kc, ctrl, rgba_buf, cur_cmd.epoch, true, true, -1);
    } else if vst == kometa_av::AvStatus.Error {
        ctrl.eos = true;
        emit_worker_status_msg(s, ctrl, cur_cmd.epoch, true, true, true);
    } else if vst == kometa_av::AvStatus.Eos {
        ctrl.eos = true;
    }
}

fn worker_handle_scrub_preview(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        kometa_av::VideoCmd,
) {
    let plan = kometa_av::worker_plan_scrub_preview(ctrl, kc, s, cmd);
    if plan.action == kometa_av::ScrubAction.WebmScrub {
        worker_handle_scrub_webm(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd);
        return;
    }
    worker_execute_mp4_plan(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd.epoch, plan);
}

fn worker_step_need_read(
    s:            kometa_av::AvSession&,
    vid:          kometa_tv::VideoCodecWork&,
    ctrl:         kometa_av::VideoWorkerCtrl&,
    path:         const u8[:],
    io_scratch:   u8[>..]&,
    epoch:        i64,
    is_preview:   bool,
    must_deliver: bool,
) -> bool {
    let fed = pump_video_needs(s, vid, path, io_scratch, kometa_av::AvStatus.NeedRead);
    if fed == kometa_av::AvStatus.Ok || fed == kometa_av::AvStatus.Ready {
        return true;
    }
    ctrl.eos = true;
    let has_err, _ = kometa_av::av_video_error(s);
    emit_worker_status_msg(s, ctrl, epoch, is_preview, must_deliver, fed == kometa_av::AvStatus.Error && has_err);
    return false;
}

fn worker_emit_decoded_frame(
    s:            const kometa_av::AvSession&,
    frm:          const kometa_video::VideoFrame&,
    kc:           kometa_av::KeyCache&,
    ctrl:         kometa_av::VideoWorkerCtrl&,
    rgba_buf:     u8[>..]&,
    epoch:        i64,
    must_deliver: bool,
) {
    let kidx = kometa_av::worker_decode_cache_kidx(s, frm);
    let emitted = emit_worker_frame_rgba(frm, kc, ctrl, rgba_buf, epoch, false, must_deliver, kidx);
    kometa_av::worker_record_decoded_state(ctrl, s, emitted);
}

fn worker_exact_seek_preroll(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    epoch:      i64,
) {
    loop {
        drain_video_cmds(ctrl);
        if ctrl.quit || ctrl.has_pending_cmd { return; }
        let vst = kometa_av::av_step_video_slice(s, vid, frm, 1, false);
        if vst == kometa_av::AvStatus.VideoFrame {
            worker_emit_decoded_frame(s, frm, kc, ctrl, rgba_buf, epoch, true);
            return;
        }
        if vst == kometa_av::AvStatus.NeedRead {
            if !worker_step_need_read(s, vid, ctrl, path, io_scratch, epoch, false, true) { return; }
            continue;
        }
        if vst == kometa_av::AvStatus.Error || vst == kometa_av::AvStatus.Eos {
            ctrl.eos = true;
            emit_worker_status_msg(s, ctrl, epoch, false, true, vst == kometa_av::AvStatus.Error);
            return;
        }
    }
}

fn drain_one_ckpt(ckpt_store: kometa_av::SeekCkptStore&) -> bool {
    let ck, ok = qpoll<kometa_av::SeekCkpt>();
    guard ok else { return false; }
    kometa_av::ckpt_store_put(ckpt_store, ck);
    return true;
}

fn drain_ckpt_store(ckpt_store: kometa_av::SeekCkptStore&) {
    for _ in 16 {
        if !drain_one_ckpt(ckpt_store) { return; }
    }
}

fn mp4_seek_dist_gt_24(s: const kometa_av::AvSession&, kidx: i64, target_us: i64) -> bool {
    guard s.info.container == kometa_av::AvContainer.Mp4 && !s.mp4.is_fragmented && kidx >= 0 else {
        return false;
    }
    let samples = s.mp4.samples[..];
    var start_pos = kidx;
    if kometa_av::av_can_fast_fwd_mp4(s, kidx, target_us) && s.mp4.pos > start_pos {
        start_pos = s.mp4.pos;
    }
    guard samples.len > 24 && start_pos >= 0 && start_pos <= samples.len - 25 else { return false; }
    let hi = start_pos + 25;
    for i in start_pos..hi {
        if samples[i].pts_us >= target_us { return false; }
    }
    return true;
}

fn worker_exact_seek_preview(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    ckpt_store: kometa_av::SeekCkptStore&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        kometa_av::VideoCmd,
    plan:       kometa_av::ScrubPlan,
) -> bool {
    let is_preview_act = plan.action == kometa_av::ScrubAction.CacheHit ||
        plan.action == kometa_av::ScrubAction.DecodeKeyframe;
    guard is_preview_act else { return true; }
    let ckpt_idx = kometa_av::ckpt_store_find_best(ckpt_store, plan.kidx, plan.target_us);
    guard ckpt_idx < 0 && mp4_seek_dist_gt_24(s, plan.kidx, plan.target_us) else { return true; }
    worker_execute_mp4_plan(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd.epoch, plan);
    drain_video_cmds(ctrl);
    return !ctrl.quit && !ctrl.has_pending_cmd;
}

fn worker_handle_exact_seek(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    ckpt_store: kometa_av::SeekCkptStore&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        kometa_av::VideoCmd,
) {
    drain_ckpt_store(ckpt_store);
    let plan = kometa_av::worker_plan_exact_seek(ctrl, kc, s, cmd);
    guard worker_exact_seek_preview(
        s, vid, frm, kc, ctrl, ckpt_store, path, io_scratch, rgba_buf, cmd, plan,
    ) else {
        return;
    }
    if !kometa_av::av_store_seek_mp4_with_ckpt(ckpt_store, s, vid, plan.kidx, plan.target_us) {
        let sst = kometa_av::av_seek_video_us(s, vid, plan.target_us);
        if sst != kometa_av::AvStatus.Ok {
            ctrl.eos = true;
            emit_worker_status_msg(s, ctrl, cmd.epoch, false, true, true);
            return;
        }
    }
    worker_exact_seek_preroll(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd.epoch);
}

fn worker_handle_playback_vst(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    vst:        kometa_av::AvStatus,
) -> bool {
    if vst == kometa_av::AvStatus.VideoFrame {
        worker_emit_decoded_frame(s, frm, kc, ctrl, rgba_buf, ctrl.epoch, false);
        return true;
    }
    if vst == kometa_av::AvStatus.NeedRead {
        return !worker_step_need_read(s, vid, ctrl, path, io_scratch, ctrl.epoch, false, false);
    }
    if vst == kometa_av::AvStatus.Error || vst == kometa_av::AvStatus.Eos {
        ctrl.eos = true;
        emit_worker_status_msg(s, ctrl, ctrl.epoch, false, false, vst == kometa_av::AvStatus.Error);
        return true;
    }
    return false;
}

fn worker_step_playback_frame(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
) {
    for _ in 64 {
        drain_video_cmds(ctrl);
        if ctrl.quit || ctrl.has_pending_cmd || !ctrl.playing { return; }
        let vst = kometa_av::av_step_video_slice(s, vid, frm, 2, false);
        if worker_handle_playback_vst(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, vst) {
            return;
        }
    }
}

fn worker_step_one_frame_iter(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    epoch:      i64,
) -> bool {
    let vst = kometa_av::av_step_video_slice(s, vid, frm, 1, false);
    if vst == kometa_av::AvStatus.VideoFrame {
        worker_emit_decoded_frame(s, frm, kc, ctrl, rgba_buf, epoch, true);
        return false;
    }
    if vst == kometa_av::AvStatus.NeedRead {
        return worker_step_need_read(s, vid, ctrl, path, io_scratch, epoch, false, true);
    }
    if vst == kometa_av::AvStatus.Error || vst == kometa_av::AvStatus.Eos {
        ctrl.eos = true;
        emit_worker_status_msg(s, ctrl, epoch, false, true, vst == kometa_av::AvStatus.Error);
        return false;
    }
    return true;
}

fn worker_handle_step_frame(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        kometa_av::VideoCmd,
) {
    ctrl.playing = false;
    ctrl.epoch = cmd.epoch;
    if ctrl.eos {
        emit_worker_status_msg(s, ctrl, cmd.epoch, false, true, false);
        return;
    }
    loop {
        drain_video_cmds(ctrl);
        if ctrl.quit || ctrl.has_pending_cmd { return; }
        if !worker_step_one_frame_iter(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd.epoch) {
            return;
        }
    }
}

fn worker_dispatch_cmd(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    ckpt_store: kometa_av::SeekCkptStore&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        kometa_av::VideoCmd,
) {
    if cmd.kind == kometa_av::VideoCmdKind.ScrubPreview {
        worker_handle_scrub_preview(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd);
    } else if cmd.kind == kometa_av::VideoCmdKind.ExactSeek {
        worker_handle_exact_seek(s, vid, frm, kc, ctrl, ckpt_store, path, io_scratch, rgba_buf, cmd);
    } else if cmd.kind == kometa_av::VideoCmdKind.StepFrame {
        worker_handle_step_frame(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd);
    }
}

fn worker_run_loop(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    ckpt_store: kometa_av::SeekCkptStore&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
) {
    while !ctrl.quit {
        drain_ckpt_store(ckpt_store);
        drain_video_cmds(ctrl);
        if ctrl.quit { break; }
        let cmd, has_cmd = kometa_av::worker_take_pending_cmd(ctrl);
        if has_cmd {
            worker_dispatch_cmd(s, vid, frm, kc, ctrl, ckpt_store, path, io_scratch, rgba_buf, cmd);
            continue;
        }
        if !ctrl.playing || ctrl.eos {
            let next_cmd = qget<kometa_av::VideoCmd>();
            kometa_av::worker_accept_cmd(ctrl, next_cmd);
            continue;
        }
        worker_step_playback_frame(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf);
    }
}

fn worker_video_session_run(
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    path:      const u8[:],
    file_size: i64,
) {
    var s = kometa_av::AvSession { .. };
    var kc = kometa_av::KeyCache { .. };
    var ctrl = kometa_av::VideoWorkerCtrl { .. };
    var ckpt_store = kometa_av::SeekCkptStore { .. };
    var io_scratch: u8[>..] = [];
    var rgba_buf:   u8[>..] = [];

    var av_st = kometa_av::av_reset_video(s, vid, file_size);
    if av_st == kometa_av::AvStatus.NeedRead {
        av_st = pump_video_needs(s, vid, path, io_scratch, av_st);
    }
    if av_st != kometa_av::AvStatus.Ready {
        let _ = qput(VideoInitMsg { ok: false, .. });
        return;
    }
    let _ = qput(VideoInitMsg {
        ok:             true,
        info:           kometa_av::av_info(s),
        may_have_audio: kometa_av::av_may_have_audio(s),
        video_err:      kometa_video::VideoError.Ok,
        has_video_err:  false,
    });
    worker_run_loop(s, vid, frm, kc, ctrl, ckpt_store, path, io_scratch, rgba_buf);
}

thread_fn video_worker(path_arr: u8[], file_size: i64) {
    var vp8 = kometa_video::Vp8Decoder { .. };
    var vp9_work = kometa_video::Vp9TileWork { .. };
    var h264 = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    var av1_work = kometa_video::Av1TileWork {};
    var av1_rf = kometa_video::Av1RefMvFrame {};
    var av1_wm = kometa_video::Av1WedgeMaster { data: [] };
    var av1_lr = kometa_video::Av1LrScratch {};
    var anim_canvas = kometa_tv::AnimCanvas {};
    var frm = kometa_video::VideoFrame { .. };
    var vid = kometa_tv::VideoCodecWork {
        vp8:         vp8,
        vp9_work:    vp9_work,
        h264:        h264,
        h264_dpb:    dpb,
        h264_ctx:    ctx,
        av1_work:    av1_work,
        av1_rf:      av1_rf,
        av1_wm:      av1_wm,
        av1_lr:      av1_lr,
        anim_canvas: anim_canvas,
    };
    worker_video_session_run(vid, frm, path_arr[..], file_size);
}

struct CkptGop {
    kidx:       i64  = 0,
    end_idx:    i64  = 0,
    pts_us:     i64  = 0,
    end_pts_us: i64  = 0,
    visited:    bool = false,
}

struct CkptCtrl {
    focus_us: i64  = 0,
    busy:     bool = false,
    quit:     bool = false,
}

fn ckpt_accept_cmd(st: CkptCtrl&, cmd: CkptCmd) {
    if cmd.quit {
        st.quit = true;
        return;
    }
    st.focus_us = cmd.focus_us;
    st.busy = cmd.busy;
}

fn ckpt_drain_cmds(st: CkptCtrl&) -> bool {
    for _ in 64 {
        let cmd, ok = qpoll<CkptCmd>();
        if !ok { return !st.quit; }
        ckpt_accept_cmd(st, cmd);
        if st.quit { return false; }
    }
    return !st.quit;
}

fn ckpt_poll_or_pause(st: CkptCtrl&) -> bool {
    guard ckpt_drain_cmds(st) else { return false; }
    while st.busy && !st.quit {
        let cmd, got = qget<CkptCmd>(50);
        if got { ckpt_accept_cmd(st, cmd); }
        guard ckpt_drain_cmds(st) else { return false; }
    }
    return !st.quit;
}

fn ckpt_push_long_gop(
    gops:       CkptGop[>..]&,
    kidx:       i64,
    end_idx:    i64,
    pts_us:     i64,
    end_pts_us: i64,
) {
    guard kidx >= 0 && end_idx - kidx >= 64 else { return; }
    gops.push(CkptGop {
        kidx:       kidx,
        end_idx:    end_idx,
        pts_us:     pts_us,
        end_pts_us: end_pts_us,
        visited:    false,
    });
}

fn ckpt_collect_long_gops(samples: const kometa_tv::VideoPacket[:], gops: CkptGop[>..]&) {
    gops.clear();
    let n = samples.len;
    var cur_kidx:    i64 = -1;
    var cur_pts:     i64 = 0;
    var cur_max_pts: i64 = 0;
    for i in n {
        let smp = samples[i];
        if smp.keyframe {
            ckpt_push_long_gop(gops, cur_kidx, i, cur_pts, cur_max_pts);
            cur_kidx = i;
            cur_pts = smp.pts_us;
            cur_max_pts = smp.pts_us;
        } else if cur_kidx >= 0 && smp.pts_us > cur_max_pts {
            cur_max_pts = smp.pts_us;
        }
    }
    ckpt_push_long_gop(gops, cur_kidx, n, cur_pts, cur_max_pts);
}

fn ckpt_gop_dist(g: const CkptGop&, focus_us: i64) -> i64 {
    if focus_us < g.pts_us { return g.pts_us - focus_us; }
    if focus_us > g.end_pts_us { return focus_us - g.end_pts_us; }
    return 0;
}

fn ckpt_pick_next_gop(gops: const CkptGop[:], focus_us: i64) -> i64 {
    var best_idx:  i64 = -1;
    var best_dist: i64 = 0;
    for i in gops.len {
        let g .= gops[i];
        if g.visited { continue; }
        let d = ckpt_gop_dist(g, focus_us);
        if best_idx < 0 || d < best_dist {
            best_idx = i;
            best_dist = d;
        }
    }
    return best_idx;
}

fn ckpt_advance_max_pts(
    samples:  const kometa_tv::VideoPacket[:],
    prev_pos: i64&,
    cur_pos:  i64,
    max_pts:  i64&,
) {
    let lo = if prev_pos >= 0 { prev_pos } else { 0 };
    let hi = if cur_pos <= samples.len { cur_pos } else { samples.len };
    if lo >= 0 && lo < hi && hi <= samples.len {
        for i in lo..hi {
            let p = samples[i].pts_us;
            if p > max_pts { max_pts = p; }
        }
    }
    prev_pos = cur_pos;
}

fn ckpt_emit_snapshot(
    s:             const kometa_av::AvSession&,
    vid:           const kometa_tv::VideoCodecWork&,
    kidx:          i64,
    max_coded_pts: i64,
    min_future:    i64,
    cmd_st:        CkptCtrl&,
) -> bool {
    let ck, ok = kometa_av::ckpt_capture_h264(s, vid, kidx, max_coded_pts, min_future);
    guard ok else { return false; }
    loop {
        if qput(ck) { return true; }
        guard ckpt_poll_or_pause(cmd_st) else { return false; }
        let cmd, got = qget<CkptCmd>(50);
        if got { ckpt_accept_cmd(cmd_st, cmd); }
        if cmd_st.quit { return false; }
    }
}

fn ckpt_maybe_capture(
    s:             const kometa_av::AvSession&,
    vid:           const kometa_tv::VideoCodecWork&,
    kidx:          i64,
    gop_end:       i64,
    max_coded_pts: i64,
    next_cap:      i64&,
    cmd_st:        CkptCtrl&,
) {
    guard s.mp4.pos >= next_cap && s.mp4.pos > kidx else { return; }
    guard !vid.h264.in_frame && !s.video_draining else { return; }
    let min_future = kometa_av::mp4_suffix_min_pts(s.mp4.samples[..], s.mp4.pos, gop_end);
    if max_coded_pts < min_future {
        let _ = ckpt_emit_snapshot(s, vid, kidx, max_coded_pts, min_future, cmd_st);
        next_cap = s.mp4.pos + 40;
    }
}

fn ckpt_step_one_slice(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
) -> bool, bool {
    let vst = kometa_av::av_step_video_slice(s, vid, frm, 1, false);
    if vst == kometa_av::AvStatus.NeedRead {
        let fed = pump_video_needs(s, vid, path, io_scratch, vst);
        let ok = fed == kometa_av::AvStatus.Ok || fed == kometa_av::AvStatus.Ready;
        return ok, false;
    }
    if vst == kometa_av::AvStatus.Error || vst == kometa_av::AvStatus.Eos {
        return false, false;
    }
    return true, true;
}

fn ckpt_step_gop(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    gop:        const CkptGop&,
    cmd_st:     CkptCtrl&,
) {
    let kidx = gop.kidx;
    let gop_end = gop.end_idx;
    let cap_limit = gop_end - 16;
    guard kidx >= 0 && gop_end <= s.mp4.samples.len && kidx < gop_end else { return; }

    kometa_av::av_clear_need(s);
    kometa_av::av_seek_mp4_to_kidx(s, vid, kidx, kometa_av::AV_CLOCK_MAX_I64);
    kometa_av::av_set_ckpt_skip_all(s, true);

    var prev_pos = kidx;
    var max_coded_pts = gop.pts_us;
    var next_cap = kidx + 36;
    while s.mp4.pos < cap_limit && next_cap < cap_limit {
        if !ckpt_poll_or_pause(cmd_st) { return; }
        let keep_going, stepped = ckpt_step_one_slice(s, vid, frm, path, io_scratch);
        if !keep_going { return; }
        if stepped {
            ckpt_advance_max_pts(s.mp4.samples[..], prev_pos, s.mp4.pos, max_coded_pts);
            ckpt_maybe_capture(s, vid, kidx, gop_end, max_coded_pts, next_cap, cmd_st);
        }
    }
}

fn ckpt_wait_for_quit(cmd_st: CkptCtrl&) {
    while !cmd_st.quit {
        let cmd = qget<CkptCmd>();
        ckpt_accept_cmd(cmd_st, cmd);
    }
}

fn ckpt_worker_session_run(
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    path:      const u8[:],
    file_size: i64,
) {
    var s = kometa_av::AvSession { .. };
    var io_scratch: u8[>..] = [];
    var av_st = kometa_av::av_reset_video(s, vid, file_size);
    if av_st == kometa_av::AvStatus.NeedRead {
        av_st = pump_video_needs(s, vid, path, io_scratch, av_st);
    }
    guard av_st == kometa_av::AvStatus.Ready && kometa_av::ckpt_session_ready_h264(s) else { return; }
    kometa_av::av_set_ckpt_skip_all(s, true);

    var gops: CkptGop[>..] = [];
    ckpt_collect_long_gops(s.mp4.samples[..], gops);
    var cmd_st = CkptCtrl { .. };
    while !cmd_st.quit {
        if !ckpt_poll_or_pause(cmd_st) { break; }
        let gidx = ckpt_pick_next_gop(gops[..], cmd_st.focus_us);
        guard gidx >= 0 && gidx < gops.len else {
            ckpt_wait_for_quit(cmd_st);
            break;
        }
        let gop = gops[gidx];
        gops[gidx].visited = true;
        ckpt_step_gop(s, vid, frm, path, io_scratch, gop, cmd_st);
    }
}

thread_fn ckpt_worker(path_arr: u8[], file_size: i64) {
    var vp8 = kometa_video::Vp8Decoder { .. };
    var vp9_work = kometa_video::Vp9TileWork { .. };
    var h264 = kometa_video::H264Decoder { .. };
    var dpb = kometa_video::H264Dpb {};
    var ctx = kometa_video::H264FrameCtx {};
    var av1_work = kometa_video::Av1TileWork {};
    var av1_rf = kometa_video::Av1RefMvFrame {};
    var av1_wm = kometa_video::Av1WedgeMaster { data: [] };
    var av1_lr = kometa_video::Av1LrScratch {};
    var anim_canvas = kometa_tv::AnimCanvas {};
    var frm = kometa_video::VideoFrame { .. };
    var vid = kometa_tv::VideoCodecWork {
        vp8:         vp8,
        vp9_work:    vp9_work,
        h264:        h264,
        h264_dpb:    dpb,
        h264_ctx:    ctx,
        av1_work:    av1_work,
        av1_rf:      av1_rf,
        av1_wm:      av1_wm,
        av1_lr:      av1_lr,
        anim_canvas: anim_canvas,
    };
    ckpt_worker_session_run(vid, frm, path_arr[..], file_size);
}

fn pause_media_for_seek(clk: kometa_av::AvClock&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    if !st.hud_st.dragging_seek && !st.seeking_exact {
        st.was_paused_before_drag = st.hud_st.paused;
    }
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_paused(clk, true, played);
    if st.audio_open { let _ = sink.pause(); }
}

fn notify_ckpt_worker(st: PlayerState&, focus_us: i64, busy: bool) {
    guard st.ckpt_started else { return; }
    st.last_ckpt_busy = busy;
    let _ = qput(CkptCmd {
        focus_us: focus_us,
        busy:     busy,
        quit:     false,
    });
}

fn start_exact_seek(
    clk:               kometa_av::AvClock&,
    audio_ds:          kometa::DeckSource&,
    audio_dec:         kometa_codec::AudioDecoder&,
    sink:              kometa_audio::AudioSink&,
    st:                PlayerState&,
    ap:                AudioPipe&,
    path:              const u8[:],
    audio_io:          u8[>..]&,
    target_us:         i64,
    keep_drag_preview: bool,
) {
    let clamped = kometa_av::clamp_seek_target(st.info.duration_us, target_us);
    notify_ckpt_worker(st, clamped, true);
    pause_media_for_seek(clk, sink, st);
    st.seek_epoch += 1;
    if !keep_drag_preview { st.min_preview_epoch = st.seek_epoch; }
    st.video_eos = false;
    st.has_pending_frame = false;
    st.stepping_frame = false;
    st.last_shown_end_us = 0;
    st.eos_handled = false;
    st.hud_st.ended = false;
    st.hud_st.video_error = false;
    st.hud_st.video_err = kometa_video::VideoError.Ok;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    if st.audio_open { sink.flush(); }
    seek_audio_main(audio_ds, audio_dec, st, ap, path, audio_io, clamped);
    kometa_av::av_clock_on_audio_seek(clk, clamped, played);
    st.seeking_exact = true;
    st.exact_seek_us = clamped;
    st.hud_st.pos_us = clamped;
    let _ = qput(kometa_av::VideoCmd {
        epoch:     st.seek_epoch,
        kind:      kometa_av::VideoCmdKind.ExactSeek,
        target_us: clamped,
        playing:   !st.was_paused_before_drag,
    });
}

fn finish_exact_seek(clk: kometa_av::AvClock&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    st.seeking_exact = false;
    st.min_preview_epoch = st.seek_epoch;
    notify_ckpt_worker(st, st.exact_seek_us, false);
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_on_audio_seek(clk, st.exact_seek_us, played);
    st.hud_st.pos_us = st.exact_seek_us;
    st.hud_st.paused = st.was_paused_before_drag;
    kometa_av::av_clock_set_paused(clk, st.was_paused_before_drag, played);
    if st.audio_open && !st.was_paused_before_drag {
        let _ = sink.resume();
    }
}

fn set_paused_state(
    clk:    kometa_av::AvClock&,
    sink:   kometa_audio::AudioSink&,
    st:     PlayerState&,
    paused: bool,
) {
    st.hud_st.paused = paused;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_paused(clk, paused, played);
    if st.audio_open {
        if paused { let _ = sink.pause(); } else { let _ = sink.resume(); }
    }
    let _ = qput(kometa_av::VideoCmd {
        epoch: st.seek_epoch, kind: kometa_av::VideoCmdKind.SetPlaying, target_us: 0, playing: !paused,
    });
}

fn toggle_pause(clk: kometa_av::AvClock&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    if st.hud_st.dragging_seek || st.seeking_exact {
        let next = !st.was_paused_before_drag;
        st.was_paused_before_drag = next;
        st.hud_st.paused = next;
        if st.seeking_exact {
            let _ = qput(kometa_av::VideoCmd {
                epoch: st.seek_epoch, kind: kometa_av::VideoCmdKind.SetPlaying, target_us: 0, playing: !next,
            });
        }
        return;
    }
    set_paused_state(clk, sink, st, !st.hud_st.paused);
}

fn toggle_pause_or_replay(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    now_us:    i64,
) {
    let at_end = st.hud_st.ended || (st.video_eos && st.audio_eos && !st.hud_st.video_error);
    if at_end && !st.hud_st.dragging_seek && !st.seeking_exact {
        st.was_paused_before_drag = false;
        st.eos_handled = false;
        st.hud_st.ended = false;
        start_exact_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, 0, false);
        kometa_tv_ui::hud_set_osd(st.hud_st, "Replay", now_us);
        return;
    }
    toggle_pause(clk, sink, st);
    kometa_tv_ui::hud_set_osd(st.hud_st, if st.hud_st.paused { "Paused" } else { "Playing" }, now_us);
}

fn toggle_mute(clk: kometa_av::AvClock&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    let next_muted = !st.hud_st.muted;
    st.hud_st.muted = next_muted;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_muted(clk, next_muted, played);
}

fn set_volume_ratio(clk: kometa_av::AvClock&, sink: kometa_audio::AudioSink&, st: PlayerState&, ratio: f32) {
    let r = kometa_tv_ui::hud_clamp_f32(ratio, 0.0, 1.0);
    st.hud_st.volume = r;
    if r > 0.0 && st.hud_st.muted {
        st.hud_st.muted = false;
        let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
        kometa_av::av_clock_set_muted(clk, false, played);
    }
}

fn emit_scrub_preview(st: PlayerState&, target_us: i64) {
    let _ = qput(kometa_av::VideoCmd {
        epoch:     st.seek_epoch,
        kind:      kometa_av::VideoCmdKind.ScrubPreview,
        target_us: target_us,
        playing:   false,
    });
}

fn maybe_activate_scrub_drag(st: PlayerState&) {
    guard st.hud_st.dragging_seek && !st.drag_preview_sent else { return; }
    let elapsed_us = st.hud_st.now_us - st.drag_press_us;
    if kometa_av::should_activate_scrub_drag(
        st.drag_preview_sent, st.drag_start_x, st.hud_st.hover_x, elapsed_us,
    ) {
        st.drag_preview_sent = true;
        notify_ckpt_worker(st, st.scrub_target_us, true);
        emit_scrub_preview(st, st.scrub_target_us);
    }
}

fn begin_seek_drag(
    win:    raven::GfxWindow,
    clk:    kometa_av::AvClock&,
    sink:   kometa_audio::AudioSink&,
    st:     PlayerState&,
    ratio:  f32,
    px:     f32,
    now_us: i64,
) {
    guard st.info.duration_us > 0 else { return; }
    pause_media_for_seek(clk, sink, st);
    st.seeking_exact = false;
    st.has_pending_frame = false;
    st.last_shown_end_us = 0;
    st.eos_handled = false;
    st.hud_st.ended = false;
    st.hud_st.dragging_seek = true;
    st.seek_epoch += 1;
    st.min_preview_epoch = st.seek_epoch;
    let target_us = kometa_av::seek_target_from_ratio(st.info.duration_us, ratio);
    st.hud_st.pos_us = target_us;
    st.hud_st.hover_x = px;
    st.scrub_target_us = target_us;
    st.drag_start_x = px;
    st.drag_press_us = now_us;
    st.drag_preview_sent = false;
    raven::window_set_capture(win, true);
}

fn update_seek_drag(lay: const kometa_tv_ui::HudLayout&, st: PlayerState&, px: f32) {
    guard st.info.duration_us > 0 else { return; }
    let ratio = kometa_tv_ui::hud_seek_ratio(lay, px);
    let target_us = kometa_av::seek_target_from_ratio(st.info.duration_us, ratio);
    st.hud_st.pos_us = target_us;
    let changed = target_us != st.scrub_target_us;
    st.scrub_target_us = target_us;
    if !st.drag_preview_sent {
        maybe_activate_scrub_drag(st);
    } else if changed {
        emit_scrub_preview(st, target_us);
    }
}

fn finish_seek_drag(
    win:       raven::GfxWindow,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    target_us: i64,
) {
    let keep_preview = st.drag_preview_sent;
    st.hud_st.dragging_seek = false;
    st.drag_preview_sent = false;
    raven::window_set_capture(win, false);
    start_exact_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, target_us, keep_preview);
}

fn finish_exact_seek_msg(
    clk:  kometa_av::AvClock&,
    sink: kometa_audio::AudioSink&,
    st:   PlayerState&,
    msg:  const VideoFrameMsg&,
) {
    if msg.has_video_err {
        st.video_eos = true;
        st.hud_st.video_error = true;
        st.hud_st.video_err = msg.video_err;
    } else if msg.eos {
        st.video_eos = true;
    } else {
        upload_rgba_pixels(st, msg.pixels[..], msg.width, msg.height);
        st.has_pending_frame = false;
        if msg.dur_us > 0 { st.last_frame_dur_us = msg.dur_us; }
        record_shown_frame_end(st, msg.pts_us, msg.dur_us);
    }
    finish_exact_seek(clk, sink, st);
}

fn poll_one_step_frame_msg(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
) -> bool {
    let msg, ok = qpoll<VideoFrameMsg>();
    guard ok else { return false; }
    if msg.is_preview || msg.epoch != st.seek_epoch { return true; }
    st.stepping_frame = false;
    if msg.has_video_err {
        st.video_eos = true;
        st.hud_st.video_error = true;
        st.hud_st.video_err = msg.video_err;
        return false;
    }
    if msg.eos {
        st.video_eos = true;
        return false;
    }
    upload_rgba_pixels(st, msg.pixels[..], msg.width, msg.height);
    st.has_pending_frame = false;
    if msg.dur_us > 0 { st.last_frame_dur_us = msg.dur_us; }
    let pts = if msg.pts_us >= 0 { msg.pts_us } else { st.hud_st.pos_us };
    st.hud_st.pos_us = pts;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    if st.audio_open { sink.flush(); }
    seek_audio_main(audio_ds, audio_dec, st, ap, path, audio_io, pts);
    kometa_av::av_clock_on_audio_seek(clk, pts, played);
    return false;
}

fn drain_step_frame_msgs(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
) {
    for _ in 32 {
        if !poll_one_step_frame_msg(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io) {
            break;
        }
    }
}

fn poll_one_seek_or_preview_msg(
    clk:  kometa_av::AvClock&,
    sink: kometa_audio::AudioSink&,
    st:   PlayerState&,
) -> bool {
    let msg, ok = qpoll<VideoFrameMsg>();
    guard ok else { return false; }
    if msg.is_preview {
        if msg.epoch >= st.min_preview_epoch && !msg.eos && !msg.has_video_err {
            upload_rgba_pixels(st, msg.pixels[..], msg.width, msg.height);
            st.has_pending_frame = false;
        }
        return true;
    }
    if st.seeking_exact && msg.epoch == st.seek_epoch {
        finish_exact_seek_msg(clk, sink, st, msg);
        return false;
    }
    return true;
}

fn drain_seek_or_preview_msgs(clk: kometa_av::AvClock&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    for _ in 32 {
        if !poll_one_seek_or_preview_msg(clk, sink, st) { break; }
    }
}

fn poll_one_playback_frame(st: PlayerState&, pending_rgba: u8[>..]&) -> bool {
    let msg, ok = qpoll<VideoFrameMsg>();
    guard ok else { return false; }
    if msg.epoch != st.seek_epoch || msg.is_preview { return true; }
    if msg.has_video_err {
        st.video_eos = true;
        st.hud_st.video_error = true;
        st.hud_st.video_err = msg.video_err;
        return false;
    }
    if msg.eos {
        st.video_eos = true;
        return false;
    }
    guard msg.width > 0 && msg.height > 0 && msg.width <= 8192 && msg.height <= 8192 else { return true; }
    let w64: i64 = msg.width;
    let h64: i64 = msg.height;
    let need = w64 * h64 * 4;
    guard need > 0 && msg.pixels.len >= need else { return true; }
    pending_rgba.resize(need, 0);
    guard pending_rgba.len >= need else { return false; }
    kometa_av::copy_bytes_range(pending_rgba[..], 0, msg.pixels[0..need]);
    st.pending_pts_us = msg.pts_us;
    st.pending_dur_us = msg.dur_us;
    st.pending_w = msg.width;
    st.pending_h = msg.height;
    st.has_pending_frame = true;
    return false;
}

fn fetch_next_pending_frame(st: PlayerState&, pending_rgba: u8[>..]&) -> bool {
    guard !st.has_pending_frame && !st.video_eos else { return st.has_pending_frame; }
    for _ in 16 {
        let keep_going = poll_one_playback_frame(st, pending_rgba);
        if st.has_pending_frame || st.video_eos { return st.has_pending_frame; }
        if !keep_going { break; }
    }
    return st.has_pending_frame;
}

fn record_shown_frame_end(st: PlayerState&, pts_us: i64, dur_us: i64) {
    if dur_us > 0 {
        let end_us = pts_us + dur_us;
        st.last_shown_end_us = if st.info.duration_us > 0 && end_us > st.info.duration_us {
            st.info.duration_us
        } else {
            end_us
        };
    } else {
        st.last_shown_end_us = 0;
    }
}

fn present_pending_frame(st: PlayerState&, pending_rgba: const u8[:], clear_pending: bool) {
    upload_rgba_pixels(st, pending_rgba, st.pending_w, st.pending_h);
    if st.pending_dur_us > 0 { st.last_frame_dur_us = st.pending_dur_us; }
    record_shown_frame_end(st, st.pending_pts_us, st.pending_dur_us);
    if clear_pending { st.has_pending_frame = false; }
}

fn pace_and_present_video_async(st: PlayerState&, pending_rgba: u8[>..]&, media_us: i64) {
    guard !st.hud_st.paused && !st.hud_st.dragging_seek && !st.seeking_exact else { return; }
    if !st.has_pending_frame && !st.video_eos {
        let _ = fetch_next_pending_frame(st, pending_rgba);
    }
    guard st.has_pending_frame else { return; }
    for _ in 4 {
        let act = kometa_av::av_clock_decide(media_us, st.pending_pts_us, st.pending_dur_us);
        if act == kometa_av::AvSyncAction.Wait { return; }
        if act == kometa_av::AvSyncAction.Present {
            present_pending_frame(st, pending_rgba[..], true);
            return;
        }
        st.has_pending_frame = false;
        if !fetch_next_pending_frame(st, pending_rgba) {
            present_pending_frame(st, pending_rgba[..], false);
            return;
        }
    }
    present_pending_frame(st, pending_rgba[..], true);
}

fn set_osd_speed(st: PlayerState&, speed_milli: i32, now_us: i64) {
    var sp: u8[>..] = [];
    kometa_tv_ui::hud_format_speed(speed_milli, sp);
    let msg = str("Speed: ", sp[..]);
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn set_osd_volume(st: PlayerState&, now_us: i64) {
    var vp: u8[>..] = [];
    kometa_tv_ui::hud_format_vol_pct(st.hud_st, vp);
    let msg = str("Volume: ", vp[..]);
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn set_osd_seek_pos(st: PlayerState&, pos_us: i64, now_us: i64) {
    var tc: u8[>..] = [];
    kometa_tv_ui::hud_format_timecode(pos_us, st.info.duration_us, tc);
    let msg = str("Seek: ", tc[..]);
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn apply_speed_milli(
    clk:        kometa_av::AvClock&,
    audio_ds:   kometa::DeckSource&,
    audio_dec:  kometa_codec::AudioDecoder&,
    sink:       kometa_audio::AudioSink&,
    st:         PlayerState&,
    ap:         AudioPipe&,
    path:       const u8[:],
    audio_io:   u8[>..]&,
    next_milli: i32,
    now_us:     i64,
) {
    let clamped = kometa_av::av_clock_clamp_speed(next_milli);
    st.hud_st.speed_milli = clamped;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_speed(clk, clamped, played);
    if ap.ts_ready {
        let _ = ap.ts.set_rate(clamped / 1000.0);
    }
    if st.audio_open && st.info.seekable && !st.audio_eos && !st.hud_st.dragging_seek && !st.seeking_exact {
        let pos_us = kometa_av::av_clock_media_us(clk, played);
        sink.flush();
        seek_audio_main(audio_ds, audio_dec, st, ap, path, audio_io, pos_us);
        kometa_av::av_clock_on_audio_seek(clk, pos_us, sink.played_frames());
    }
    set_osd_speed(st, clamped, now_us);
}

fn trigger_step_forward(
    clk:    kometa_av::AvClock&,
    sink:   kometa_audio::AudioSink&,
    st:     PlayerState&,
    now_us: i64,
) {
    guard !st.hud_st.dragging_seek && !st.seeking_exact && !st.video_eos else { return; }
    if !st.hud_st.paused {
        set_paused_state(clk, sink, st, true);
    }
    st.seek_epoch += 1;
    st.min_preview_epoch = st.seek_epoch;
    st.has_pending_frame = false;
    st.stepping_frame = true;
    let _ = qput(kometa_av::VideoCmd {
        epoch:     st.seek_epoch,
        kind:      kometa_av::VideoCmdKind.StepFrame,
        target_us: 0,
        playing:   false,
    });
    kometa_tv_ui::hud_set_osd(st.hud_st, "Step Forward", now_us);
}

fn trigger_step_backward(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    now_us:    i64,
) {
    guard !st.hud_st.dragging_seek && !st.seeking_exact else { return; }
    if !st.hud_st.paused {
        set_paused_state(clk, sink, st, true);
    }
    let target = kometa_av::av_step_back_target(st.hud_st.pos_us, st.last_frame_dur_us);
    start_exact_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, target, false);
    kometa_tv_ui::hud_set_osd(st.hud_st, "Step Back", now_us);
}

fn request_playlist_step(
    pl:     kometa_av::MediaPlaylist&,
    st:     PlayerState&,
    delta:  i64,
    now_us: i64,
) {
    if kometa_av::playlist_step(pl, delta, st.hud_st.loop_enabled) {
        st.pending_track_switch = true;
        st.running = false;
        return;
    }
    let msg = if delta > 0 { "End of Playlist" } else { "Start of Playlist" };
    kometa_tv_ui::hud_set_osd(st.hud_st, msg, now_us);
}

fn select_or_push_playlist_path(pl: kometa_av::MediaPlaylist&, target: const u8[:]) {
    let n = kometa_av::playlist_count(pl);
    for i in n {
        if kometa_av::playlist_item_at(pl, i) == target {
            pl.cur_idx = i;
            return;
        }
    }
    let idx = kometa_av::playlist_push(pl, target);
    if idx >= 0 {
        pl.cur_idx = idx;
    }
}

fn handle_clipboard_paste(pl: kometa_av::MediaPlaylist&, st: PlayerState&, now_us: i64) {
    var raw: u8[>..] = [];
    guard raven::clipboard_get(raw) else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Clipboard empty", now_us);
        return;
    }
    var norm: u8[>..] = [];
    guard kometa_av::playlist_normalize_clipboard_path(raw[..], norm) && file_exists(norm[..]) else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Invalid clipboard path", now_us);
        return;
    }
    select_or_push_playlist_path(pl, norm[..]);
    st.pending_track_switch = true;
    st.running = false;
}

fn seek_and_osd(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    target_us: i64,
    now_us:    i64,
) {
    guard !st.hud_st.dragging_seek else { return; }
    let clamped = kometa_av::clamp_seek_target(st.info.duration_us, target_us);
    start_exact_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, clamped, false);
    set_osd_seek_pos(st, clamped, now_us);
}

fn lr_seek_step_us(mods: u32) -> i64 {
    if (mods & raven::MOD_SHIFT) != 0 { return PLAYER_SEEK_SHORT_US; }
    if (mods & raven::MOD_CTRL) != 0 { return PLAYER_SEEK_LONG_US; }
    return PLAYER_SEEK_STEP_US;
}

fn handle_hotkey_seek(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    key:       u32,
    mods:      u32,
    now_us:    i64,
) -> bool {
    if key == raven::KEY_LEFT {
        seek_and_osd(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, st.hud_st.pos_us - lr_seek_step_us(mods), now_us);
        return true;
    }
    if key == raven::KEY_RIGHT {
        seek_and_osd(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, st.hud_st.pos_us + lr_seek_step_us(mods), now_us);
        return true;
    }
    if key == (raven::R_KEY_J as! u32) {
        seek_and_osd(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, st.hud_st.pos_us - PLAYER_SEEK_MED_US, now_us);
        return true;
    }
    if key == (raven::R_KEY_L as! u32) {
        seek_and_osd(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, st.hud_st.pos_us + PLAYER_SEEK_MED_US, now_us);
        return true;
    }
    if key == raven::KEY_HOME {
        seek_and_osd(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, 0, now_us);
        return true;
    }
    if key == raven::KEY_END {
        let tail = if st.info.duration_us > 500_000 { st.info.duration_us - 500_000 } else { 0 };
        seek_and_osd(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, tail, now_us);
        return true;
    }
    let k0 = raven::R_KEY_0 as! u32;
    let k9 = raven::R_KEY_9 as! u32;
    if key >= k0 && key <= k9 {
        let digit = (key - k0) as! i32;
        let target = kometa_av::av_seek_percent(st.info.duration_us, digit);
        seek_and_osd(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, target, now_us);
        return true;
    }
    return false;
}

fn handle_hotkey_speed_audio(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    key:       u32,
    now_us:    i64,
) -> bool {
    if key == (raven::R_KEY_LEFT_BRACKET as! u32) {
        let next = kometa_av::av_clock_step_speed(st.hud_st.speed_milli, -1);
        apply_speed_milli(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, next, now_us);
        return true;
    }
    if key == (raven::R_KEY_RIGHT_BRACKET as! u32) {
        let next = kometa_av::av_clock_step_speed(st.hud_st.speed_milli, 1);
        apply_speed_milli(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, next, now_us);
        return true;
    }
    if key == raven::KEY_BACKSPACE {
        apply_speed_milli(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, kometa_av::AV_SPEED_DEFAULT_MILLI, now_us);
        return true;
    }
    if key == raven::KEY_UP {
        set_volume_ratio(clk, sink, st, st.hud_st.volume + 0.05);
        set_osd_volume(st, now_us);
        return true;
    }
    if key == raven::KEY_DOWN {
        set_volume_ratio(clk, sink, st, st.hud_st.volume - 0.05);
        set_osd_volume(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_M as! u32) {
        toggle_mute(clk, sink, st);
        kometa_tv_ui::hud_set_osd(st.hud_st, if st.hud_st.muted { "Muted" } else { "Unmuted" }, now_us);
        return true;
    }
    return false;
}

fn toggle_loop_mode(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    now_us:    i64,
) {
    st.hud_st.loop_enabled = !st.hud_st.loop_enabled;
    if st.hud_st.loop_enabled && st.hud_st.ended && !st.hud_st.video_error {
        st.was_paused_before_drag = false;
        st.eos_handled = false;
        st.hud_st.ended = false;
        start_exact_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, 0, false);
    }
    kometa_tv_ui::hud_set_osd(st.hud_st, if st.hud_st.loop_enabled { "Loop: On" } else { "Loop: Off" }, now_us);
}

fn toggle_sub_mode(st: PlayerState&, now_us: i64) {
    st.hud_st.sub_enabled = !st.hud_st.sub_enabled;
    kometa_tv_ui::hud_set_osd(st.hud_st, if st.hud_st.sub_enabled { "Subtitles: On" } else { "Subtitles: Off" }, now_us);
}

fn toggle_stats_overlay(st: PlayerState&, now_us: i64) {
    st.hud_st.show_stats = !st.hud_st.show_stats;
    if st.hud_st.show_stats { st.hud_st.show_help = false; }
    kometa_tv_ui::hud_set_osd(st.hud_st, if st.hud_st.show_stats { "Stats: On" } else { "Stats: Off" }, now_us);
}

fn toggle_help_overlay(st: PlayerState&, now_us: i64) {
    st.hud_st.show_help = !st.hud_st.show_help;
    if st.hud_st.show_help { st.hud_st.show_stats = false; }
    kometa_tv_ui::hud_set_osd(st.hud_st, if st.hud_st.show_help { "Help: On" } else { "Help: Off" }, now_us);
}

fn handle_hotkey_play_window(
    win:       raven::GfxWindow,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    key:       u32,
    now_us:    i64,
) -> bool {
    if key == raven::KEY_ESCAPE || key == (raven::R_KEY_Q as! u32) {
        st.running = false;
        return true;
    }
    if key == (raven::R_KEY_SPACE as! u32) || key == (raven::R_KEY_K as! u32) {
        toggle_pause_or_replay(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us);
        return true;
    }
    if key == (raven::R_KEY_F as! u32) || key == (raven::R_KEY_F11 as! u32) {
        raven::window_toggle_maximize(win);
        return true;
    }
    return false;
}

fn handle_hotkey_view_toggles(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    key:       u32,
    mods:      u32,
    now_us:    i64,
) -> bool {
    if key == (raven::R_KEY_R as! u32) {
        toggle_loop_mode(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us);
        return true;
    }
    if key == (raven::R_KEY_V as! u32) && (mods & raven::MOD_CTRL) != 0 {
        handle_clipboard_paste(pl, st, now_us);
        return true;
    }
    let is_shot_key = (key == (raven::R_KEY_S as! u32) && (mods & raven::MOD_SHIFT) != 0) ||
        key == (raven::R_KEY_F12 as! u32);
    if is_shot_key {
        take_screenshot(st, path, now_us);
        return true;
    }
    if key == (raven::R_KEY_V as! u32) || key == (raven::R_KEY_S as! u32) {
        toggle_sub_mode(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_I as! u32) {
        toggle_stats_overlay(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_H as! u32) || key == (raven::R_KEY_F1 as! u32) {
        toggle_help_overlay(st, now_us);
        return true;
    }
    return false;
}

fn handle_key_down(
    win:       raven::GfxWindow,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    key:       u32,
    mods:      u32,
    now_us:    i64,
) {
    if handle_hotkey_play_window(win, clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, key, now_us) {
        return;
    }
    if handle_hotkey_view_toggles(clk, audio_ds, audio_dec, sink, st, ap, pl, path, audio_io, key, mods, now_us) {
        return;
    }
    if handle_hotkey_speed_audio(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, key, now_us) { return; }
    if handle_hotkey_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, key, mods, now_us) { return; }
    if key == (raven::R_KEY_PERIOD as! u32) {
        trigger_step_forward(clk, sink, st, now_us);
    } else if key == (raven::R_KEY_COMMA as! u32) {
        trigger_step_backward(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us);
    } else if key == (raven::R_KEY_N as! u32) {
        request_playlist_step(pl, st, 1, now_us);
    } else if key == (raven::R_KEY_P as! u32) {
        request_playlist_step(pl, st, -1, now_us);
    }
}

fn handle_mouse_wheel(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    dy:        f32,
    mods:      u32,
    now_us:    i64,
) {
    guard dy != 0.0 else { return; }
    if (mods & raven::MOD_SHIFT) != 0 {
        let delta = if dy > 0.0 { PLAYER_SEEK_STEP_US } else { -PLAYER_SEEK_STEP_US };
        seek_and_osd(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, st.hud_st.pos_us + delta, now_us);
        return;
    }
    let step: f32 = if dy > 0.0 { 0.05 } else { -0.05 };
    set_volume_ratio(clk, sink, st, st.hud_st.volume + step);
    set_osd_volume(st, now_us);
}

fn handle_hud_toggles(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    act:       kometa_tv_ui::HudHitAction,
    now_us:    i64,
) {
    match act {
        PrevTrack => { request_playlist_step(pl, st, -1, now_us); },
        NextTrack => { request_playlist_step(pl, st, 1, now_us); },
        CycleSpeed => {
            let next = if st.hud_st.speed_milli >= kometa_av::AV_SPEED_MAX_MILLI {
                kometa_av::AV_SPEED_MIN_MILLI
            } else {
                kometa_av::av_clock_step_speed(st.hud_st.speed_milli, 1)
            };
            apply_speed_milli(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, next, now_us);
        },
        ToggleLoop => {
            toggle_loop_mode(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us);
        },
        ToggleSubs => {
            toggle_sub_mode(st, now_us);
        },
        ToggleTimeMode => {
            st.hud_st.show_remaining = !st.hud_st.show_remaining;
        },
        _ => {},
    }
}

fn handle_mouse_down(
    win:       raven::GfxWindow,
    lay:       const kometa_tv_ui::HudLayout&,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    px:        f32,
    py:        f32,
    clicks:    i32,
    now_us:    i64,
) {
    let vis = kometa_tv_ui::hud_is_visible(st.hud_st);
    let act, ratio = kometa_tv_ui::hud_hit_test(lay, vis, px, py);
    match act {
        SeekRatio => { begin_seek_drag(win, clk, sink, st, ratio, px, now_us); },
        VolumeRatio => {
            st.hud_st.dragging_vol = true;
            raven::window_set_capture(win, true);
            set_volume_ratio(clk, sink, st, ratio);
        },
        TogglePlay => { toggle_pause_or_replay(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us); },
        CanvasBlank => {
            if clicks >= 2 {
                raven::window_toggle_maximize(win);
            } else {
                toggle_pause_or_replay(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us);
            }
        },
        ToggleMute => { toggle_mute(clk, sink, st); },
        ToggleFullscreen => { raven::window_toggle_maximize(win); },
        DragWindow => { raven::window_begin_move(win); },
        WinMinimize => { raven::window_minimize(win); },
        WinMaximize => { raven::window_toggle_maximize(win); },
        WinClose => { st.running = false; },
        None => {},
        _ => {
            handle_hud_toggles(clk, audio_ds, audio_dec, sink, st, ap, pl, path, audio_io, act, now_us);
        },
    }
}

fn handle_mouse_move(
    lay:  const kometa_tv_ui::HudLayout&,
    clk:  kometa_av::AvClock&,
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
        set_volume_ratio(clk, sink, st, kometa_tv_ui::hud_vol_ratio(lay, px));
    }
}

fn handle_mouse_up(
    win:       raven::GfxWindow,
    lay:       const kometa_tv_ui::HudLayout&,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    px:        f32,
) {
    if st.hud_st.dragging_seek {
        let ratio = kometa_tv_ui::hud_seek_ratio(lay, px);
        let target = kometa_av::seek_target_from_ratio(st.info.duration_us, ratio);
        finish_seek_drag(win, clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, target);
    }
    if st.hud_st.dragging_vol {
        st.hud_st.dragging_vol = false;
        raven::window_set_capture(win, false);
        set_volume_ratio(clk, sink, st, kometa_tv_ui::hud_vol_ratio(lay, px));
    }
}

fn handle_right_click(
    lay:    const kometa_tv_ui::HudLayout&,
    st:     PlayerState&,
    px:     f32,
    py:     f32,
    now_us: i64,
) {
    let vis = kometa_tv_ui::hud_is_visible(st.hud_st);
    let act, _ = kometa_tv_ui::hud_hit_test(lay, vis, px, py);
    if act == kometa_tv_ui::HudHitAction.CanvasBlank {
        toggle_help_overlay(st, now_us);
    }
}

fn dispatch_mouse_event(
    win:       raven::GfxWindow,
    lay:       const kometa_tv_ui::HudLayout&,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    ev:        const raven::GfxEvent&,
    now_us:    i64,
) {
    let lmb_btn = raven::R_MOUSE_LEFT as! u32;
    let rmb_btn = raven::R_MOUSE_RIGHT as! u32;
    if ev.kind == raven::GfxEventKind.MouseMove {
        st.hud_st.last_activity_us = now_us;
        handle_mouse_move(lay, clk, sink, st, ev.x, ev.y);
    } else if ev.kind == raven::GfxEventKind.MouseDown && ev.key_or_button == lmb_btn {
        st.hud_st.last_activity_us = now_us;
        handle_mouse_down(
            win, lay, clk, audio_ds, audio_dec, sink, st, ap, pl, path, audio_io,
            ev.x, ev.y, ev.clicks_or_flags, now_us,
        );
    } else if ev.kind == raven::GfxEventKind.MouseDown && ev.key_or_button == rmb_btn {
        st.hud_st.last_activity_us = now_us;
        handle_right_click(lay, st, ev.x, ev.y, now_us);
    } else if ev.kind == raven::GfxEventKind.MouseUp && ev.key_or_button == lmb_btn {
        handle_mouse_up(win, lay, clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, ev.x);
    } else if ev.kind == raven::GfxEventKind.MouseWheel {
        st.hud_st.last_activity_us = now_us;
        handle_mouse_wheel(
            clk, audio_ds, audio_dec, sink, st, ap, path, audio_io,
            ev.dy, ev.modifiers, now_us,
        );
    }
}

fn poll_window_events(
    win:       raven::GfxWindow,
    lay:       const kometa_tv_ui::HudLayout&,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    now_us:    i64,
) {
    var ev = raven::GfxEvent { .. };
    while raven::poll_event(ev) {
        if ev.kind == raven::GfxEventKind.Close {
            st.running = false;
        } else if ev.kind == raven::GfxEventKind.KeyDown {
            st.hud_st.last_activity_us = now_us;
            handle_key_down(
                win, clk, audio_ds, audio_dec, sink, st, ap, pl, path, audio_io,
                ev.key_or_button, ev.modifiers, now_us,
            );
        } else {
            dispatch_mouse_event(win, lay, clk, audio_ds, audio_dec, sink, st, ap, pl, path, audio_io, ev, now_us);
        }
    }
}

fn open_audio_for_session(
    clk:     kometa_av::AvClock&,
    sink:    kometa_audio::AudioSink&,
    st:      PlayerState&,
    ap:      AudioPipe&,
    pcm_buf: f32[>..]&,
) {
    guard st.info.has_audio && st.info.sample_rate > 0 else { return; }
    let out_ch: u8 = if st.info.channels == 1 || st.info.channels == 2 {
        2
    } else if st.info.channels > 0 {
        st.info.channels
    } else {
        2
    };
    let cfg = kometa_audio::AudioOutputConfig {
        sample_rate:   st.info.sample_rate,
        channels:      out_ch,
        buffer_frames: PLAYER_AUDIO_BUF_FRAMES,
        backend:       kometa_audio::AudioBackend.Auto,
    };
    var opened, ok = kometa_audio::audio_open(cfg);
    if !ok {
        st.hud_st.has_audio = false;
        st.audio_eos = true;
        ap.ts_ready = false;
        kometa_av::av_clock_init(clk, false, 0);
        return;
    }
    sink = opened;
    st.audio_open = true;
    let pcm_cap = kometa_codec::AUDIO_DECODE_CHUNK_MIN_F32;
    pcm_buf.resize(pcm_cap, 0.0);
    audio_pipe_init(ap, st.info.sample_rate, st.info.channels, st.hud_st.speed_milli);
}

fn is_interactive_hit(act: kometa_tv_ui::HudHitAction) -> bool {
    match act {
        TogglePlay => { return true; },
        PrevTrack => { return true; },
        NextTrack => { return true; },
        SeekRatio => { return true; },
        ToggleMute => { return true; },
        VolumeRatio => { return true; },
        CycleSpeed => { return true; },
        ToggleLoop => { return true; },
        ToggleSubs => { return true; },
        ToggleTimeMode => { return true; },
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
    win:       raven::GfxWindow,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    now_us:    i64,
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
        finish_seek_drag(win, clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, st.scrub_target_us);
    }
    if !lmb && st.hud_st.dragging_vol {
        st.hud_st.dragging_vol = false;
        raven::window_set_capture(win, false);
    }
}

fn is_playback_finished(st: const PlayerState&) -> bool {
    if st.hud_st.ended { return true; }
    guard st.video_eos && st.audio_eos && !st.has_pending_frame else { return false; }
    if st.hud_st.video_error || st.last_shown_end_us <= 0 { return true; }
    return st.hud_st.pos_us >= st.last_shown_end_us;
}

fn clamp_display_pos_us(dur_us: i64, pos_us: i64) -> i64 {
    if dur_us > 0 && pos_us > dur_us { return dur_us; }
    return if pos_us > 0 { pos_us } else { 0 };
}

fn tick_av_playback(
    clk:          kometa_av::AvClock&,
    audio_ds:     kometa::DeckSource&,
    audio_dec:    kometa_codec::AudioDecoder&,
    sink:         kometa_audio::AudioSink&,
    st:           PlayerState&,
    ap:           AudioPipe&,
    path:         const u8[:],
    audio_io:     u8[>..]&,
    pending_rgba: u8[>..]&,
    pcm_buf:      f32[:],
    dt_us:        i64,
) {
    if st.hud_st.dragging_seek {
        maybe_activate_scrub_drag(st);
        drain_seek_or_preview_msgs(clk, sink, st);
        return;
    }
    if st.seeking_exact {
        drain_seek_or_preview_msgs(clk, sink, st);
        if !st.seeking_exact {
            pump_audio_ring(audio_ds, audio_dec, sink, st, ap, path, audio_io, pcm_buf);
        }
        return;
    }
    if st.stepping_frame {
        drain_step_frame_msgs(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io);
        return;
    }
    if is_playback_finished(st) {
        st.hud_st.pos_us = clamp_display_pos_us(st.info.duration_us, st.hud_st.pos_us);
        return;
    }
    kometa_av::av_clock_advance_wall(clk, dt_us);
    pump_audio_ring(audio_ds, audio_dec, sink, st, ap, path, audio_io, pcm_buf);
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    let media_us = kometa_av::av_clock_media_us(clk, played);
    st.hud_st.pos_us = clamp_display_pos_us(st.info.duration_us, media_us);
    pace_and_present_video_async(st, pending_rgba, media_us);
}

fn handle_natural_eos(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
) {
    guard st.video_eos && st.audio_eos && !st.hud_st.dragging_seek && !st.seeking_exact else { return; }
    guard !st.hud_st.paused && !st.eos_handled else { return; }
    guard is_playback_finished(st) else { return; }
    if st.hud_st.loop_enabled && !st.hud_st.video_error {
        st.was_paused_before_drag = false;
        start_exact_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, 0, false);
        return;
    }
    let count = kometa_av::playlist_count(pl);
    if count > 1 && pl.cur_idx + 1 < count {
        if kometa_av::playlist_step(pl, 1, false) {
            st.pending_track_switch = true;
            st.running = false;
            return;
        }
    }
    st.eos_handled = true;
    st.hud_st.ended = true;
    set_paused_state(clk, sink, st, true);
    if st.info.duration_us > 0 {
        st.hud_st.pos_us = st.info.duration_us;
        clk.wall_pos_us = st.info.duration_us;
    }
}

fn run_frame_loop(
    win:          raven::GfxWindow,
    clk:          kometa_av::AvClock&,
    audio_ds:     kometa::DeckSource&,
    audio_dec:    kometa_codec::AudioDecoder&,
    sink:         kometa_audio::AudioSink&,
    st:           PlayerState&,
    ap:           AudioPipe&,
    pl:           kometa_av::MediaPlaylist&,
    sub_tr:       const kometa_av::SubtitleTrack&,
    path:         const u8[:],
    audio_io:     u8[>..]&,
    pending_rgba: u8[>..]&,
    pcm_buf:      f32[:],
) {
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    var sub_text: u8[>..] = [];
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
        poll_window_events(win, lay, clk, audio_ds, audio_dec, sink, st, ap, pl, path, audio_io, now_us);
        sync_pointer_and_fallback(win, clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us);
        sync_hover_and_cursor(win, lay, st);

        tick_av_playback(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, pending_rgba, pcm_buf, dt_us);
        handle_natural_eos(clk, audio_ds, audio_dec, sink, st, ap, pl, path, audio_io);

        sub_text.clear();
        if st.hud_st.sub_loaded && st.hud_st.sub_enabled {
            let _ = kometa_av::sub_find_active(sub_tr, st.hud_st.pos_us, sub_text);
        }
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
            sub_text[..],
        );
        let _ = raven::submit_display_list(win, dl);
        let _ = raven::gfx_draw_frame();
        let wait_s = if st.hud_st.dragging_seek || st.seeking_exact { 0.002 } else if st.hud_st.paused { 0.03 } else { 0.006 };
        let _ = raven::gfx_wait_frame(wait_s);
    }
}

fn shutdown_video_worker(worker_id: i64) {
    let _ = qput(kometa_av::VideoCmd {
        epoch:     0,
        kind:      kometa_av::VideoCmdKind.Quit,
        target_us: 0,
        playing:   false,
    });
    let _ = thread_wait(worker_id);
}

fn shutdown_ckpt_worker(ckpt_id: i64) {
    let quit_cmd = CkptCmd {
        focus_us: 0,
        busy:     false,
        quit:     true,
    };
    for _ in 64 {
        if qput(quit_cmd) { break; }
        let _, dok = qpoll<CkptCmd>();
        if !dok { break; }
    }
    let _ = thread_wait(ckpt_id);
}

fn drain_video_queues() {
    loop {
        let _, ok = qpoll<VideoInitMsg>();
        if !ok { break; }
    }
    loop {
        let _, ok = qpoll<VideoFrameMsg>();
        if !ok { break; }
    }
    loop {
        let _, ok = qpoll<kometa_av::VideoCmd>();
        if !ok { break; }
    }
}

fn drain_ckpt_queues() {
    loop {
        let _, ok = qpoll<kometa_av::SeekCkpt>();
        if !ok { break; }
    }
    loop {
        let _, ok = qpoll<CkptCmd>();
        if !ok { break; }
    }
}

fn drain_all_worker_queues() {
    drain_video_queues();
    drain_ckpt_queues();
}

fn is_ckpt_eligible(info: const kometa_av::AvMediaInfo&) -> bool {
    return info.container == kometa_av::AvContainer.Mp4 &&
        info.video_codec == kometa_tv::VideoCodec.H264 &&
        info.seekable;
}

fn try_load_sidecar_ext(media_path: const u8[:], ext: const u8[:], tr: kometa_av::SubtitleTrack&) -> bool {
    var sub_path: u8[>..] = [];
    guard kometa_av::sub_sidecar_path(media_path, ext, sub_path) else { return false; }
    guard file_exists(sub_path[..]) else { return false; }
    var raw: u8[>..] = [];
    guard read_file(sub_path[..], raw) && raw.len > 0 else { return false; }
    return kometa_av::sub_parse_bytes(tr, raw[..]) > 0 && tr.loaded;
}

fn load_sidecar_subtitles(media_path: const u8[:], tr: kometa_av::SubtitleTrack&) -> bool {
    kometa_av::sub_clear(tr);
    if try_load_sidecar_ext(media_path, ".srt", tr) { return true; }
    return try_load_sidecar_ext(media_path, ".vtt", tr);
}

fn ensure_player_window(
    win:         raven::GfxWindow&,
    icons:       kometa_tv_ui::HudIcons&,
    icons_ready: bool&,
    prefs:       PlayerPrefs&,
    info:        const kometa_av::AvMediaInfo&,
) -> bool {
    if win.handle != raven::WINDOW_HANDLE_NONE { return true; }
    let win_w, win_h = compute_initial_window(info.width, info.height);
    var created, werr = raven::create_canvas_window_ex("Kometa TV", win_w, win_h, raven::WIN_FLAG_CUSTOM_HEADER);
    guard werr == raven::GfxError.Ok else {
        print("kometa-tv: failed to create player window\n");
        return false;
    }
    win = created;
    raven::window_set_min_size(win, 480, 320);
    raven::set_window_clear_color(win, kometa_tv_ui::HUD_COL_BACKDROP);
    prefs.font_ui = raven::font_default();
    let bold_f = raven::font_variant(prefs.font_ui, raven::FontVariant.Bold);
    prefs.font_ui_bold = if bold_f != 0 { bold_f } else { prefs.font_ui };
    prefs.font_mono = raven::font_monospace();
    icons = kometa_tv_ui::hud_icons_create();
    icons_ready = true;
    return true;
}

fn init_track_state(
    win:    raven::GfxWindow,
    icons:  const kometa_tv_ui::HudIcons&,
    prefs:  const PlayerPrefs&,
    st:     PlayerState&,
    clk:    kometa_av::AvClock&,
    pl:     const kometa_av::MediaPlaylist&,
    sub_tr: kometa_av::SubtitleTrack&,
    path:   const u8[:],
) {
    let fname = extract_media_title(path);
    let full_title = str("Kometa TV - ", fname);
    raven::set_window_title(win, full_title[..]);

    sync_canvas_state(win, st);
    st.font_ui = prefs.font_ui;
    st.font_ui_bold = prefs.font_ui_bold;
    st.font_mono = prefs.font_mono;
    st.icons = icons;
    st.video_eos = false;
    st.audio_eos = !st.info.has_audio;
    st.has_pending_frame = false;
    st.tex_id = 0;
    st.tex_w = 0;
    st.tex_h = 0;
    st.shot_w = 0;
    st.shot_h = 0;
    st.shot_rgba.clear();
    st.last_shown_end_us = 0;
    st.eos_handled = false;
    st.hud_st.paused = false;
    st.hud_st.ended = false;
    st.hud_st.show_help = false;
    st.hud_st.volume = prefs.volume;
    st.hud_st.muted = prefs.muted;
    st.hud_st.speed_milli = prefs.speed_milli;
    st.hud_st.loop_enabled = prefs.loop_enabled || st.info.default_loop;
    st.hud_st.sub_enabled = prefs.sub_enabled;
    st.hud_st.show_stats = prefs.show_stats;
    st.hud_st.show_remaining = prefs.show_remaining;
    st.hud_st.playlist_idx = pl.cur_idx;
    st.hud_st.playlist_count = kometa_av::playlist_count(pl);
    st.hud_st.duration_us = st.info.duration_us;
    st.hud_st.has_audio = st.info.has_audio;
    st.hud_st.sub_loaded = load_sidecar_subtitles(path, sub_tr);
    let init_ns = clock_ns();
    st.hud_st.now_us = init_ns / 1000;
    st.hud_st.last_activity_us = st.hud_st.now_us;

    kometa_av::av_clock_init(clk, st.info.has_audio, st.info.sample_rate);
    if prefs.speed_milli != kometa_av::AV_SPEED_DEFAULT_MILLI {
        kometa_av::av_clock_set_speed(clk, prefs.speed_milli, 0);
    }
    if prefs.muted {
        kometa_av::av_clock_set_muted(clk, true, 0);
    }
    if st.hud_st.playlist_count > 1 {
        let osd = str("Track ", st.hud_st.playlist_idx + 1, "/", st.hud_st.playlist_count, ": ", fname);
        kometa_tv_ui::hud_set_osd(st.hud_st, osd[..], st.hud_st.now_us);
    }
}

fn save_track_prefs(prefs: PlayerPrefs&, st: const PlayerState&) {
    prefs.volume = st.hud_st.volume;
    prefs.muted = st.hud_st.muted;
    prefs.speed_milli = st.hud_st.speed_milli;
    if !st.info.default_loop { prefs.loop_enabled = st.hud_st.loop_enabled; }
    prefs.sub_enabled = st.hud_st.sub_enabled;
    prefs.show_stats = st.hud_st.show_stats;
    prefs.show_remaining = st.hud_st.show_remaining;
}

fn play_track_session(
    win:         raven::GfxWindow&,
    icons:       kometa_tv_ui::HudIcons&,
    icons_ready: bool&,
    prefs:       PlayerPrefs&,
    audio_ds:    kometa::DeckSource&,
    audio_dec:   kometa_codec::AudioDecoder&,
    ap:          AudioPipe&,
    pl:          kometa_av::MediaPlaylist&,
    path:        const u8[:],
    file_size:   i64,
) -> bool {
    var st = PlayerState { .. };
    st.file_size = file_size;
    var audio_io:     u8[>..]  = [];
    var pending_rgba: u8[>..]  = [];
    var pcm_buf:      f32[>..] = [];
    var clk = kometa_av::AvClock { .. };
    var sub_tr = kometa_av::SubtitleTrack { .. };

    drain_all_worker_queues();
    qlimit<VideoFrameMsg>(VIDEO_FRAME_QUEUE_LIMIT);
    qlimit<kometa_av::SeekCkpt>(12);
    qlimit<CkptCmd>(64);

    let worker_id = thread_spawn(video_worker, owned_bytes(path), file_size);
    defer drain_all_worker_queues();
    defer shutdown_video_worker(worker_id);

    let init_msg = qget<VideoInitMsg>();
    guard init_msg.ok else {
        print("kometa-tv: unable to probe or decode media file\n");
        return false;
    }
    st.info = init_msg.info;

    var ckpt_id: i64 = 0;
    if is_ckpt_eligible(st.info) {
        ckpt_id = thread_spawn(ckpt_worker, owned_bytes(path), file_size);
        st.ckpt_started = true;
    }
    defer if st.ckpt_started {
        shutdown_ckpt_worker(ckpt_id);
    };

    if init_msg.may_have_audio {
        probe_audio_on_main(audio_ds, audio_dec, st, path, audio_io);
    } else {
        st.info.has_audio = false;
    }
    guard ensure_player_window(win, icons, icons_ready, prefs, st.info) else {
        return false;
    }
    defer if st.tex_id != 0 {
        raven::texture_destroy(st.tex_id);
        st.tex_id = 0;
    };

    init_track_state(win, icons, prefs, st, clk, pl, sub_tr, path);

    var sink = kometa_audio::AudioSink { .. };
    defer sink.close();
    open_audio_for_session(clk, sink, st, ap, pcm_buf);

    if fetch_next_pending_frame(st, pending_rgba) {
        present_pending_frame(st, pending_rgba[..], true);
    }
    pump_audio_ring(audio_ds, audio_dec, sink, st, ap, path, audio_io, pcm_buf[..]);
    run_frame_loop(win, clk, audio_ds, audio_dec, sink, st, ap, pl, sub_tr, path, audio_io, pending_rgba, pcm_buf[..]);
    save_track_prefs(prefs, st);
    return st.pending_track_switch;
}

fn run_player(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    pl:        kometa_av::MediaPlaylist&,
) {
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

    var win = raven::GfxWindow { .. };
    defer raven::destroy_window(win);
    var icons = kometa_tv_ui::HudIcons { .. };
    var icons_ready = false;
    defer if icons_ready {
        kometa_tv_ui::hud_icons_destroy(icons);
    };

    var prefs = PlayerPrefs { .. };
    var ap = AudioPipe { .. };
    var path_copy: u8[>..] = [];

    loop {
        let cur = kometa_av::playlist_current(pl);
        guard cur.len > 0 else { break; }
        path_copy.clear();
        path_copy.append(cur);
        let file_size = probe_file_size(path_copy[..]);
        guard file_size > 0 else {
            print("kometa-tv: file is missing or empty\n");
            break;
        }
        let next_track = play_track_session(
            win, icons, icons_ready, prefs, audio_ds, audio_dec, ap, pl, path_copy[..], file_size,
        );
        if !next_track { break; }
    }
}

fn main() {
    var pl = kometa_av::MediaPlaylist { .. };
    guard build_startup_playlist(pl) else {
        print("usage: kometa-tv <path/to/video> [more files...]\n");
        return;
    }
    var audio_ds = kometa::DeckSource { .. };
    var audio_dec = kometa_codec::AudioDecoder { .. };
    run_player(audio_ds, audio_dec, pl);
}
