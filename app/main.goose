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
const VIDEO_FRAME_QUEUE_LIMIT: i64 = 3;
const KEY_CACHE_MAX_SLOTS:     i64 = 16;
const KEY_CACHE_BYTE_BUDGET:   i64 = 67_108_864;
const WEBM_SCRUB_INTERVAL_US:  i64 = 120_000;

enum VideoCmdKind {
    SetPlaying,
    ScrubPreview,
    ExactSeek,
    Quit,
}

struct VideoCmd {
    epoch:     i64          = 0,
    kind:      VideoCmdKind = VideoCmdKind.SetPlaying,
    target_us: i64          = 0,
    playing:   bool         = false,
}

struct VideoInitMsg {
    ok:             bool                     = false,
    info:           kometa_av::AvMediaInfo   = kometa_av::AvMediaInfo { .. },
    may_have_audio: bool                     = false,
    video_err:      kometa_video::VideoError = kometa_video::VideoError.Ok,
    has_video_err:  bool                     = false,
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

struct CacheSlot {
    valid:    bool = false,
    kidx:     i64  = -1,
    pts_us:   i64  = 0,
    dur_us:   i64  = 0,
    width:    i32  = 0,
    height:   i32  = 0,
    byte_off: i64  = 0,
    byte_len: i64  = 0,
    last_use: i64  = 0,
}

root struct KeyCache {
    slots:       CacheSlot[16] = [CacheSlot { .. }; 16],
    cap_slots:   i64           = 0,
    frame_bytes: i64           = 0,
    use_tick:    i64           = 0,
    data:        u8[>..]       = [],
}

struct VideoWorkerCtrl {
    playing:            bool     = true,
    quit:               bool     = false,
    eos:                bool     = false,
    epoch:              i64      = 0,
    seq:                i64      = 0,
    shown_kidx:         i64      = -1,
    last_webm_scrub_us: i64      = 0,
    has_pending_cmd:    bool     = false,
    pending_cmd:        VideoCmd = VideoCmd { .. },
}

struct PlayerState {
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
    seek_epoch:             i64                    = 0,
    min_preview_epoch:      i64                    = 0,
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

fn owned_bytes(src: const u8[:]) -> u8[] {
    let out: u8[] = src;
    return out;
}

fn copy_bytes_range(dst: u8[:], dst_off: i64, src: const u8[:]) {
    let n = src.len;
    guard dst_off >= 0 && dst_off <= dst.len && n > 0 && n <= dst.len - dst_off else { return; }
    let d = dst[dst_off..dst_off + n];
    guard d.len == src.len else { return; }
    for i in d.len {
        d[i] = src[i];
    }
}

fn convert_frame_to_rgba(
    frm:      const kometa_video::VideoFrame&,
    rgba_buf: u8[>..]&,
) -> i64, i32, i32, bool {
    guard frm.width > 0 && frm.height > 0 && frm.width <= 8192 && frm.height <= 8192 else {
        return 0, 0, 0, false;
    }
    let w = frm.width as! i32;
    let h = frm.height as! i32;
    let need = frm.width * frm.height * 4;
    if rgba_buf.len < need {
        rgba_buf.resize(need, 0);
    }
    guard need > 0 && rgba_buf.len >= need else { return 0, 0, 0, false; }
    let err = kometa_video::to_rgba8(frm, rgba_buf[0..need], 0, kometa_video::RgbaOrder.Rgba);
    guard kometa_video::ok(err) else { return 0, 0, 0, false; }
    return need, w, h, true;
}

fn upload_rgba_pixels(st: PlayerState&, rgba: const u8[:], w: i32, h: i32) {
    guard w > 0 && h > 0 && w <= 8192 && h <= 8192 else { return; }
    let w64: i64 = w;
    let h64: i64 = h;
    let need = w64 * h64 * 4;
    guard need > 0 && rgba.len >= need else { return; }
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

fn probe_audio_on_main(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    st:        PlayerState&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
) {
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

fn seek_audio_main(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    st:        PlayerState&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    target_us: i64,
) {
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

fn pump_audio_ring(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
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
        if !pump_one_audio_chunk(audio_ds, audio_dec, sink, st, path, audio_io, pcm_buf, ch, gain) {
            break;
        }
    }
}

fn key_cache_init(kc: KeyCache&, frame_bytes: i64) {
    guard frame_bytes > 0 && frame_bytes <= 268_435_456 else { return; }
    var cap = KEY_CACHE_BYTE_BUDGET / frame_bytes;
    if cap < 2 { cap = 2; }
    if cap > KEY_CACHE_MAX_SLOTS { cap = KEY_CACHE_MAX_SLOTS; }
    kc.cap_slots = cap;
    kc.frame_bytes = frame_bytes;
    kc.use_tick = 0;
    for i in 16 {
        kc.slots[i] = CacheSlot { .. };
    }
    kc.data.resize(cap * frame_bytes, 0);
}

fn key_cache_find(kc: KeyCache&, kidx: i64) -> i64 {
    guard kidx >= 0 && kc.cap_slots > 0 && kc.cap_slots <= 16 else { return -1; }
    for i in kc.cap_slots {
        if kc.slots[i].valid && kc.slots[i].kidx == kidx {
            kc.use_tick += 1;
            kc.slots[i].last_use = kc.use_tick;
            return i;
        }
    }
    return -1;
}

fn key_cache_pick_victim(kc: const KeyCache&) -> i64 {
    guard kc.cap_slots > 0 && kc.cap_slots <= 16 else { return 0; }
    var best: i64 = 0;
    for i in kc.cap_slots {
        if !kc.slots[i].valid { return i; }
        if kc.slots[i].last_use < kc.slots[best].last_use {
            best = i;
        }
    }
    return best;
}

fn key_cache_put(
    kc:     KeyCache&,
    kidx:   i64,
    pts_us: i64,
    dur_us: i64,
    w:      i32,
    h:      i32,
    rgba:   const u8[:],
) {
    guard kidx >= 0 && rgba.len > 0 && rgba.len <= 268_435_456 else { return; }
    if kc.cap_slots == 0 || kc.frame_bytes != rgba.len {
        key_cache_init(kc, rgba.len);
    }
    guard kc.cap_slots > 0 && kc.cap_slots <= 16 && kc.frame_bytes == rgba.len else { return; }
    var slot_idx = key_cache_find(kc, kidx);
    if slot_idx < 0 {
        slot_idx = key_cache_pick_victim(kc);
    }
    guard slot_idx >= 0 && slot_idx < kc.cap_slots && slot_idx < 16 else { return; }
    let off = slot_idx * kc.frame_bytes;
    guard off >= 0 && off <= kc.data.len && rgba.len <= kc.data.len - off else { return; }
    copy_bytes_range(kc.data[..], off, rgba);
    kc.use_tick += 1;
    kc.slots[slot_idx] = CacheSlot {
        valid:    true,
        kidx:     kidx,
        pts_us:   pts_us,
        dur_us:   dur_us,
        width:    w,
        height:   h,
        byte_off: off,
        byte_len: rgba.len,
        last_use: kc.use_tick,
    };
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

fn worker_accept_cmd(ctrl: VideoWorkerCtrl&, cmd: VideoCmd) {
    if cmd.kind == VideoCmdKind.Quit {
        ctrl.quit = true;
        ctrl.has_pending_cmd = false;
        return;
    }
    if cmd.kind == VideoCmdKind.SetPlaying {
        if cmd.epoch >= ctrl.epoch {
            ctrl.playing = cmd.playing;
            if ctrl.has_pending_cmd && ctrl.pending_cmd.kind == VideoCmdKind.ExactSeek {
                ctrl.pending_cmd.playing = cmd.playing;
            }
        }
        return;
    }
    ctrl.pending_cmd = cmd;
    ctrl.has_pending_cmd = true;
}

fn drain_video_cmds(ctrl: VideoWorkerCtrl&) {
    loop {
        let cmd, ok = qpoll<VideoCmd>();
        guard ok else { return; }
        worker_accept_cmd(ctrl, cmd);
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

fn worker_wait_frame_queue(ctrl: VideoWorkerCtrl&, must_deliver: bool) -> bool {
    if !must_deliver && !ctrl.playing {
        let cmd = qget<VideoCmd>();
        worker_accept_cmd(ctrl, cmd);
        return !ctrl.quit && !ctrl.has_pending_cmd;
    }
    let cmd, got = qget<VideoCmd>(2);
    if got {
        worker_accept_cmd(ctrl, cmd);
        return !ctrl.quit && !ctrl.has_pending_cmd;
    }
    return true;
}

fn emit_video_frame_msg(
    ctrl:          VideoWorkerCtrl&,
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
    ctrl.seq += 1;
    let seq = ctrl.seq;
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

fn key_cache_emit_hit(kc: const KeyCache&, slot_idx: i64, ctrl: VideoWorkerCtrl&, epoch: i64) -> bool {
    guard slot_idx >= 0 && slot_idx < 16 else { return false; }
    let sl = kc.slots[slot_idx];
    guard sl.valid && sl.byte_off >= 0 && sl.byte_len > 0
        && sl.byte_len <= kc.data.len && sl.byte_off <= kc.data.len - sl.byte_len else {
        return false;
    }
    return emit_video_frame_msg(
        ctrl, epoch, sl.pts_us, sl.dur_us, sl.width, sl.height,
        true, true, false, kometa_video::VideoError.Ok, false,
        kc.data[sl.byte_off..sl.byte_off + sl.byte_len],
    );
}

fn emit_worker_frame_rgba(
    frm:          const kometa_video::VideoFrame&,
    kc:           KeyCache&,
    ctrl:         VideoWorkerCtrl&,
    rgba_buf:     u8[>..]&,
    epoch:        i64,
    is_preview:   bool,
    must_deliver: bool,
    cache_kidx:   i64,
) -> bool {
    let need, w, h, ok = convert_frame_to_rgba(frm, rgba_buf);
    guard ok && need > 0 && need <= rgba_buf.len else { return false; }
    if cache_kidx >= 0 {
        key_cache_put(kc, cache_kidx, frm.pts_us, frm.duration_us, w, h, rgba_buf[0..need]);
    }
    return emit_video_frame_msg(
        ctrl, epoch, frm.pts_us, frm.duration_us, w, h,
        is_preview, must_deliver, false, kometa_video::VideoError.Ok, false,
        rgba_buf[0..need],
    );
}

fn emit_worker_status_msg(
    s:            const kometa_av::AvSession&,
    ctrl:         VideoWorkerCtrl&,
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
    ctrl:       VideoWorkerCtrl&,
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

fn worker_send_mp4_keyframe(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         KeyCache&,
    ctrl:       VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    epoch:      i64,
    target_us:  i64,
    kidx:       i64,
) -> bool {
    let hit = key_cache_find(kc, kidx);
    if hit >= 0 {
        if key_cache_emit_hit(kc, hit, ctrl, epoch) {
            ctrl.shown_kidx = kidx;
            return true;
        }
        return false;
    }
    let _, seeked = kometa_av::av_seek_video_keyframe(s, vid, target_us, true);
    guard seeked else { return false; }
    let vst = worker_decode_keyframe(s, vid, frm, ctrl, path, io_scratch);
    if vst == kometa_av::AvStatus.VideoFrame {
        ctrl.eos = false;
        let emitted = emit_worker_frame_rgba(frm, kc, ctrl, rgba_buf, epoch, true, true, kidx);
        if emitted { ctrl.shown_kidx = kidx; }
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

fn worker_wait_webm_step(ctrl: VideoWorkerCtrl&, cmd: VideoCmd&, rem_ms: i64) -> bool {
    let next_cmd, got = qget<VideoCmd>(rem_ms);
    if !got { return true; }
    worker_accept_cmd(ctrl, next_cmd);
    if ctrl.quit { return false; }
    if ctrl.has_pending_cmd && ctrl.pending_cmd.kind == VideoCmdKind.ScrubPreview {
        cmd = ctrl.pending_cmd;
        ctrl.epoch = cmd.epoch;
        ctrl.has_pending_cmd = false;
        return true;
    }
    return !ctrl.has_pending_cmd;
}

fn worker_wait_webm_rate(ctrl: VideoWorkerCtrl&, cmd: VideoCmd&) -> bool {
    for _ in 64 {
        let now_us = clock_ns() / 1000;
        if ctrl.last_webm_scrub_us == 0 || now_us - ctrl.last_webm_scrub_us >= WEBM_SCRUB_INTERVAL_US {
            return true;
        }
        let rem_us = WEBM_SCRUB_INTERVAL_US - (now_us - ctrl.last_webm_scrub_us);
        var rem_ms = (rem_us + 999) / 1000;
        if rem_ms < 1 { rem_ms = 1; }
        if rem_ms > 120 { rem_ms = 120; }
        if !worker_wait_webm_step(ctrl, cmd, rem_ms) { return false; }
    }
    return true;
}

fn worker_handle_scrub_webm(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         KeyCache&,
    ctrl:       VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        VideoCmd,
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
    kc:         KeyCache&,
    ctrl:       VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        VideoCmd,
) {
    ctrl.epoch = cmd.epoch;
    ctrl.playing = false;
    let tgt = if cmd.target_us > 0 { cmd.target_us } else { 0 };
    let kidx = kometa_av::av_peek_seek_keyframe(s, tgt);
    if kidx < 0 {
        worker_handle_scrub_webm(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd);
        return;
    }
    if kidx == ctrl.shown_kidx { return; }
    let _ = worker_send_mp4_keyframe(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd.epoch, tgt, kidx);
}

fn worker_step_need_read(
    s:            kometa_av::AvSession&,
    vid:          kometa_tv::VideoCodecWork&,
    ctrl:         VideoWorkerCtrl&,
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
    kc:           KeyCache&,
    ctrl:         VideoWorkerCtrl&,
    rgba_buf:     u8[>..]&,
    epoch:        i64,
    must_deliver: bool,
) {
    let kidx = if s.info.container == kometa_av::AvContainer.Mp4 && frm.keyframe && s.cur_gop_kidx >= 0 {
        s.cur_gop_kidx
    } else {
        -1
    };
    let emitted = emit_worker_frame_rgba(frm, kc, ctrl, rgba_buf, epoch, false, must_deliver, kidx);
    if emitted && s.info.container == kometa_av::AvContainer.Mp4 && s.cur_gop_kidx >= 0 {
        ctrl.shown_kidx = s.cur_gop_kidx;
    }
    if s.video_eos { ctrl.eos = true; }
}

fn worker_exact_seek_preroll(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         KeyCache&,
    ctrl:       VideoWorkerCtrl&,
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

fn worker_handle_exact_seek(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         KeyCache&,
    ctrl:       VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        VideoCmd,
) {
    ctrl.epoch = cmd.epoch;
    ctrl.playing = cmd.playing;
    ctrl.eos = false;
    let tgt = if cmd.target_us > 0 { cmd.target_us } else { 0 };
    let kidx = kometa_av::av_peek_seek_keyframe(s, tgt);
    if kidx >= 0 && kidx != ctrl.shown_kidx {
        let _ = worker_send_mp4_keyframe(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd.epoch, tgt, kidx);
        drain_video_cmds(ctrl);
        if ctrl.quit || ctrl.has_pending_cmd { return; }
    }
    let sst = kometa_av::av_seek_video_us(s, vid, tgt);
    if sst != kometa_av::AvStatus.Ok {
        ctrl.eos = true;
        emit_worker_status_msg(s, ctrl, cmd.epoch, false, true, true);
        return;
    }
    worker_exact_seek_preroll(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd.epoch);
}

fn worker_handle_playback_vst(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         KeyCache&,
    ctrl:       VideoWorkerCtrl&,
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
    kc:         KeyCache&,
    ctrl:       VideoWorkerCtrl&,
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

fn worker_run_loop(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    kc:         KeyCache&,
    ctrl:       VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
) {
    while !ctrl.quit {
        drain_video_cmds(ctrl);
        if ctrl.quit { break; }
        if ctrl.has_pending_cmd {
            let cmd = ctrl.pending_cmd;
            ctrl.has_pending_cmd = false;
            if cmd.kind == VideoCmdKind.ScrubPreview {
                worker_handle_scrub_preview(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd);
            } else if cmd.kind == VideoCmdKind.ExactSeek {
                worker_handle_exact_seek(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf, cmd);
            }
            continue;
        }
        if !ctrl.playing || ctrl.eos {
            let cmd = qget<VideoCmd>();
            worker_accept_cmd(ctrl, cmd);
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
    var kc = KeyCache { .. };
    var ctrl = VideoWorkerCtrl { .. };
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
    worker_run_loop(s, vid, frm, kc, ctrl, path, io_scratch, rgba_buf);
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
    var frm = kometa_video::VideoFrame { .. };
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
    worker_video_session_run(vid, frm, path_arr[..], file_size);
}

fn pause_media_for_seek(clk: kometa_av::AvClock&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    if !st.hud_st.dragging_seek && !st.seeking_exact {
        st.was_paused_before_drag = st.hud_st.paused;
    }
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_paused(clk, true, played);
    if st.audio_open { let _ = sink.pause(); }
}

fn start_exact_seek(
    clk:               kometa_av::AvClock&,
    audio_ds:          kometa::DeckSource&,
    audio_dec:         kometa_codec::AudioDecoder&,
    sink:              kometa_audio::AudioSink&,
    st:                PlayerState&,
    path:              const u8[:],
    audio_io:          u8[>..]&,
    target_us:         i64,
    keep_drag_preview: bool,
) {
    let clamped = clamp_seek_target(st.info.duration_us, target_us);
    pause_media_for_seek(clk, sink, st);
    st.seek_epoch += 1;
    if !keep_drag_preview { st.min_preview_epoch = st.seek_epoch; }
    st.video_eos = false;
    st.has_pending_frame = false;
    st.hud_st.video_error = false;
    st.hud_st.video_err = kometa_video::VideoError.Ok;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    if st.audio_open { sink.flush(); }
    seek_audio_main(audio_ds, audio_dec, st, path, audio_io, clamped);
    kometa_av::av_clock_on_audio_seek(clk, clamped, played);
    st.seeking_exact = true;
    st.exact_seek_us = clamped;
    st.hud_st.pos_us = clamped;
    let _ = qput(VideoCmd {
        epoch:     st.seek_epoch,
        kind:      VideoCmdKind.ExactSeek,
        target_us: clamped,
        playing:   !st.was_paused_before_drag,
    });
}

fn finish_exact_seek(clk: kometa_av::AvClock&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    st.seeking_exact = false;
    st.min_preview_epoch = st.seek_epoch;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_on_audio_seek(clk, st.exact_seek_us, played);
    st.hud_st.pos_us = st.exact_seek_us;
    st.hud_st.paused = st.was_paused_before_drag;
    kometa_av::av_clock_set_paused(clk, st.was_paused_before_drag, played);
    if st.audio_open && !st.was_paused_before_drag {
        let _ = sink.resume();
    }
}

fn toggle_pause(clk: kometa_av::AvClock&, sink: kometa_audio::AudioSink&, st: PlayerState&) {
    if st.hud_st.dragging_seek || st.seeking_exact {
        let next = !st.was_paused_before_drag;
        st.was_paused_before_drag = next;
        st.hud_st.paused = next;
        if st.seeking_exact {
            let _ = qput(VideoCmd {
                epoch: st.seek_epoch, kind: VideoCmdKind.SetPlaying, target_us: 0, playing: !next,
            });
        }
        return;
    }
    let next_paused = !st.hud_st.paused;
    st.hud_st.paused = next_paused;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_paused(clk, next_paused, played);
    if st.audio_open {
        if next_paused { let _ = sink.pause(); } else { let _ = sink.resume(); }
    }
    let _ = qput(VideoCmd {
        epoch: st.seek_epoch, kind: VideoCmdKind.SetPlaying, target_us: 0, playing: !next_paused,
    });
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

fn begin_seek_drag(
    win:   raven::GfxWindow,
    clk:   kometa_av::AvClock&,
    sink:  kometa_audio::AudioSink&,
    st:    PlayerState&,
    ratio: f32,
) {
    guard st.info.duration_us > 0 else { return; }
    pause_media_for_seek(clk, sink, st);
    st.seeking_exact = false;
    st.has_pending_frame = false;
    st.hud_st.dragging_seek = true;
    st.seek_epoch += 1;
    st.min_preview_epoch = st.seek_epoch;
    let target_us = seek_target_from_ratio(st.info.duration_us, ratio);
    st.hud_st.pos_us = target_us;
    st.scrub_target_us = target_us;
    let _ = qput(VideoCmd {
        epoch:     st.seek_epoch,
        kind:      VideoCmdKind.ScrubPreview,
        target_us: target_us,
        playing:   false,
    });
    raven::window_set_capture(win, true);
}

fn update_seek_drag(lay: const kometa_tv_ui::HudLayout&, st: PlayerState&, px: f32) {
    guard st.info.duration_us > 0 else { return; }
    let target_us = seek_target_from_ratio(st.info.duration_us, kometa_tv_ui::hud_seek_ratio(lay, px));
    st.hud_st.pos_us = target_us;
    if target_us != st.scrub_target_us {
        st.scrub_target_us = target_us;
        let _ = qput(VideoCmd {
            epoch:     st.seek_epoch,
            kind:      VideoCmdKind.ScrubPreview,
            target_us: target_us,
            playing:   false,
        });
    }
}

fn finish_seek_drag(
    win:       raven::GfxWindow,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    target_us: i64,
) {
    st.hud_st.dragging_seek = false;
    raven::window_set_capture(win, false);
    start_exact_seek(clk, audio_ds, audio_dec, sink, st, path, audio_io, target_us, true);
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
    }
    finish_exact_seek(clk, sink, st);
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
    copy_bytes_range(pending_rgba[..], 0, msg.pixels[0..need]);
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
            upload_rgba_pixels(st, pending_rgba[..], st.pending_w, st.pending_h);
            st.has_pending_frame = false;
            return;
        }
        st.has_pending_frame = false;
        if !fetch_next_pending_frame(st, pending_rgba) {
            upload_rgba_pixels(st, pending_rgba[..], st.pending_w, st.pending_h);
            return;
        }
    }
    upload_rgba_pixels(st, pending_rgba[..], st.pending_w, st.pending_h);
    st.has_pending_frame = false;
}

fn handle_key_down(
    win:       raven::GfxWindow,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    key:       u32,
) {
    if key == raven::KEY_ESCAPE || key == (raven::R_KEY_Q as! u32) {
        st.running = false;
    } else if key == (raven::R_KEY_SPACE as! u32) {
        toggle_pause(clk, sink, st);
    } else if key == raven::KEY_LEFT {
        if !st.hud_st.dragging_seek {
            start_exact_seek(clk, audio_ds, audio_dec, sink, st, path, audio_io, st.hud_st.pos_us - PLAYER_SEEK_STEP_US, false);
        }
    } else if key == raven::KEY_RIGHT {
        if !st.hud_st.dragging_seek {
            start_exact_seek(clk, audio_ds, audio_dec, sink, st, path, audio_io, st.hud_st.pos_us + PLAYER_SEEK_STEP_US, false);
        }
    } else if key == raven::KEY_UP {
        set_volume_ratio(clk, sink, st, st.hud_st.volume + 0.05);
    } else if key == raven::KEY_DOWN {
        st.hud_st.volume = kometa_tv_ui::hud_clamp_f32(st.hud_st.volume - 0.05, 0.0, 1.0);
    } else if key == (raven::R_KEY_M as! u32) {
        toggle_mute(clk, sink, st);
    } else if key == (raven::R_KEY_F as! u32) {
        raven::window_toggle_maximize(win);
    }
}

fn handle_mouse_down(
    win:  raven::GfxWindow,
    lay:  const kometa_tv_ui::HudLayout&,
    clk:  kometa_av::AvClock&,
    sink: kometa_audio::AudioSink&,
    st:   PlayerState&,
    px:   f32,
    py:   f32,
) {
    let vis = kometa_tv_ui::hud_is_visible(st.hud_st);
    let act, ratio = kometa_tv_ui::hud_hit_test(lay, vis, px, py);
    match act {
        SeekRatio => { begin_seek_drag(win, clk, sink, st, ratio); },
        VolumeRatio => {
            st.hud_st.dragging_vol = true;
            raven::window_set_capture(win, true);
            set_volume_ratio(clk, sink, st, ratio);
        },
        TogglePlay => { toggle_pause(clk, sink, st); },
        CanvasBlank => { toggle_pause(clk, sink, st); },
        ToggleMute => { toggle_mute(clk, sink, st); },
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
    path:      const u8[:],
    audio_io:  u8[>..]&,
    px:        f32,
) {
    if st.hud_st.dragging_seek {
        let target = seek_target_from_ratio(st.info.duration_us, kometa_tv_ui::hud_seek_ratio(lay, px));
        finish_seek_drag(win, clk, audio_ds, audio_dec, sink, st, path, audio_io, target);
    }
    if st.hud_st.dragging_vol {
        st.hud_st.dragging_vol = false;
        raven::window_set_capture(win, false);
        set_volume_ratio(clk, sink, st, kometa_tv_ui::hud_vol_ratio(lay, px));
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
    path:      const u8[:],
    audio_io:  u8[>..]&,
    now_us:    i64,
) {
    var ev = raven::GfxEvent { .. };
    let lmb_btn = raven::R_MOUSE_LEFT as! u32;
    while raven::poll_event(ev) {
        if ev.kind == raven::GfxEventKind.Close {
            st.running = false;
        } else if ev.kind == raven::GfxEventKind.KeyDown {
            st.hud_st.last_activity_us = now_us;
            handle_key_down(win, clk, audio_ds, audio_dec, sink, st, path, audio_io, ev.key_or_button);
        } else if ev.kind == raven::GfxEventKind.MouseMove {
            st.hud_st.last_activity_us = now_us;
            handle_mouse_move(lay, clk, sink, st, ev.x, ev.y);
        } else if ev.kind == raven::GfxEventKind.MouseDown && ev.key_or_button == lmb_btn {
            st.hud_st.last_activity_us = now_us;
            handle_mouse_down(win, lay, clk, sink, st, ev.x, ev.y);
        } else if ev.kind == raven::GfxEventKind.MouseUp && ev.key_or_button == lmb_btn {
            handle_mouse_up(win, lay, clk, audio_ds, audio_dec, sink, st, path, audio_io, ev.x);
        }
    }
}

fn open_audio_for_session(
    clk:     kometa_av::AvClock&,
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
        kometa_av::av_clock_init(clk, false, 0);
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
    win:       raven::GfxWindow,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      kometa_audio::AudioSink&,
    st:        PlayerState&,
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
        finish_seek_drag(win, clk, audio_ds, audio_dec, sink, st, path, audio_io, st.scrub_target_us);
    }
    if !lmb && st.hud_st.dragging_vol {
        st.hud_st.dragging_vol = false;
        raven::window_set_capture(win, false);
    }
}

fn tick_av_playback(
    clk:          kometa_av::AvClock&,
    audio_ds:     kometa::DeckSource&,
    audio_dec:    kometa_codec::AudioDecoder&,
    sink:         kometa_audio::AudioSink&,
    st:           PlayerState&,
    path:         const u8[:],
    audio_io:     u8[>..]&,
    pending_rgba: u8[>..]&,
    pcm_buf:      f32[:],
    dt_us:        i64,
) {
    if st.hud_st.dragging_seek {
        drain_seek_or_preview_msgs(clk, sink, st);
        return;
    }
    if st.seeking_exact {
        drain_seek_or_preview_msgs(clk, sink, st);
        if !st.seeking_exact {
            pump_audio_ring(audio_ds, audio_dec, sink, st, path, audio_io, pcm_buf);
        }
        return;
    }
    kometa_av::av_clock_advance_wall(clk, dt_us);
    pump_audio_ring(audio_ds, audio_dec, sink, st, path, audio_io, pcm_buf);
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    let media_us = kometa_av::av_clock_media_us(clk, played);
    st.hud_st.pos_us = media_us;
    pace_and_present_video_async(st, pending_rgba, media_us);
}

fn run_frame_loop(
    win:          raven::GfxWindow,
    clk:          kometa_av::AvClock&,
    audio_ds:     kometa::DeckSource&,
    audio_dec:    kometa_codec::AudioDecoder&,
    sink:         kometa_audio::AudioSink&,
    st:           PlayerState&,
    path:         const u8[:],
    audio_io:     u8[>..]&,
    pending_rgba: u8[>..]&,
    pcm_buf:      f32[:],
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
        poll_window_events(win, lay, clk, audio_ds, audio_dec, sink, st, path, audio_io, now_us);
        sync_pointer_and_fallback(win, clk, audio_ds, audio_dec, sink, st, path, audio_io, now_us);
        sync_hover_and_cursor(win, lay, st);

        tick_av_playback(clk, audio_ds, audio_dec, sink, st, path, audio_io, pending_rgba, pcm_buf, dt_us);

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

fn shutdown_video_worker(worker_id: i64) {
    let _ = qput(VideoCmd { epoch: 0, kind: VideoCmdKind.Quit, target_us: 0, playing: false });
    let _ = thread_wait(worker_id);
}

fn resolve_media_path_fixed(buf: u8[4096]&) -> i64 {
    var tmp: u8[>..] = [];
    guard resolve_media_path(tmp) && tmp.len > 0 && tmp.len <= 4096 else { return 0; }
    for i in tmp.len { buf[i] = tmp[i]; }
    return tmp.len;
}

fn run_player(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    path:      const u8[:],
    file_size: i64,
) {
    var st = PlayerState { .. };
    st.file_size = file_size;
    var audio_io:     u8[>..]  = [];
    var pending_rgba: u8[>..]  = [];
    var pcm_buf:      f32[>..] = [];
    var clk = kometa_av::AvClock { .. };

    qlimit<VideoFrameMsg>(VIDEO_FRAME_QUEUE_LIMIT);
    let worker_id = thread_spawn(video_worker, owned_bytes(path), file_size);
    let init_msg = qget<VideoInitMsg>();
    guard init_msg.ok else {
        shutdown_video_worker(worker_id);
        print("kometa-tv: unable to probe or decode media file\n");
        return;
    }

    st.info = init_msg.info;
    if init_msg.may_have_audio {
        probe_audio_on_main(audio_ds, audio_dec, st, path, audio_io);
    }
    kometa_av::av_clock_init(clk, st.info.has_audio, st.info.sample_rate);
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
        shutdown_video_worker(worker_id);
        print("kometa-tv: failed to initialize raven (", raven::gfx_error_name(gerr), ")\n");
        return;
    }
    defer raven::gfx_shutdown();

    let win_w, win_h = compute_initial_window(st.info.width, st.info.height);
    var win, werr = raven::create_canvas_window_ex("Kometa TV", win_w, win_h, raven::WIN_FLAG_CUSTOM_HEADER);
    guard werr == raven::GfxError.Ok else {
        shutdown_video_worker(worker_id);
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
    defer shutdown_video_worker(worker_id);
    open_audio_for_session(clk, sink, st, pcm_buf);

    if fetch_next_pending_frame(st, pending_rgba) {
        upload_rgba_pixels(st, pending_rgba[..], st.pending_w, st.pending_h);
        st.has_pending_frame = false;
    }
    pump_audio_ring(audio_ds, audio_dec, sink, st, path, audio_io, pcm_buf[..]);
    run_frame_loop(win, clk, audio_ds, audio_dec, sink, st, path, audio_io, pending_rgba, pcm_buf[..]);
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

    var audio_ds = kometa::DeckSource { .. };
    var audio_dec = kometa_codec::AudioDecoder { .. };
    run_player(audio_ds, audio_dec, path_buf[0..path_len], file_size);
}
