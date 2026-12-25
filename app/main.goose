// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Distributable desktop A/V player binary powered by kometa_av, kometa_tv_ui, audio, and raven.
import std;
import os;
import av from "../av";
import kometa_tv from "..";
import mt from "../mt";
import ui from "../ui";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.2.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import audio from "github.com/Lemon4ksan/goose-audio@v0.1.0";
import raven from "github.com/Lemon4ksan/goose-raven@v0.6.1";

extern fn ktv_shell_attach(raw_win_id: u32) = "ktv_shell_attach";
extern fn ktv_shell_detach() = "ktv_shell_detach";
extern fn ktv_shell_drop_hover() -> i32 = "ktv_shell_drop_hover";
extern fn ktv_shell_pop_drop(dst: u8[:]) -> i32 = "ktv_shell_pop_drop";
extern fn ktv_shell_clipboard_get(dst: u8[:]) -> i32 = "ktv_shell_clipboard_get";
extern fn ktv_shell_clipboard_set_rgba(rgba: const u8[:], w: i32, h: i32) -> i32 = "ktv_shell_clipboard_set_rgba";
extern fn ktv_shell_attach_console() = "ktv_shell_attach_console";
extern fn ktv_cpu_count() -> i32 = "ktv_cpu_count";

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
    webm_info:      kometa_tv::WebmInfo      = kometa_tv::WebmInfo { .. },
}

struct FilePickerState {
    open:          bool = false,
    actions_bound: bool = false,
    win_id:        u32  = raven::R_INVALID_ID,
    browser:       u32  = raven::R_INVALID_ID,
}

struct CkptCmd {
    focus_us: i64  = 0,
    busy:     bool = false,
    quit:     bool = false,
}

struct TelemetryCmd {
    enabled: bool = false,
}

struct AnalyzerWork {
    audio: kometa_av::AudioAnalyzer&,
    telem: kometa_av::TelemetryLog&,
}

struct VideoFrameMsg {
    epoch:         i64                              = 0,
    seq:           i64                              = 0,
    pts_us:        i64                              = 0,
    dur_us:        i64                              = 0,
    width:         i32                              = 0,
    height:        i32                              = 0,
    is_preview:    bool                             = false,
    eos:           bool                             = false,
    video_err:     kometa_video::VideoError         = kometa_video::VideoError.Ok,
    has_video_err: bool                             = false,
    color_space:   kometa_video::ColorSpace         = kometa_video::ColorSpace.Bt709,
    pixels:        u8[]                             = [],
    has_telem:     bool                             = false,
    frame_type:    kometa_video::CodecFrameType     = kometa_video::CodecFrameType.Unknown,
    coded_bytes:   i64                              = 0,
    qp_min:        i32                              = 0,
    qp_avg:        i32                              = 0,
    qp_max:        i32                              = 0,
    intra_blocks:  i32                              = 0,
    inter_blocks:  i32                              = 0,
    skip_blocks:   i32                              = 0,
    grid_cols:     i32                              = 0,
    grid_rows:     i32                              = 0,
    cell_px:       i32                              = 16,
    cells:         kometa_video::BlockOverlayCell[] = [],
    bitrate_hist:  kometa_video::BitrateHistory     = kometa_video::BitrateHistory { .. },
}

root struct PlayerState {
    file_size:              i64                                 = 0,
    running:                bool                                = true,
    has_pending_frame:      bool                                = false,
    pending_pts_us:         i64                                 = 0,
    pending_dur_us:         i64                                 = 0,
    pending_w:              i32                                 = 0,
    pending_h:              i32                                 = 0,
    video_eos:              bool                                = false,
    audio_eos:              bool                                = false,
    audio_open:             bool                                = false,
    last_hand_cursor:       bool                                = false,
    was_paused_before_drag: bool                                = false,
    scrub_target_us:        i64                                 = 0,
    drag_start_x:           f32                                 = 0.0,
    drag_press_us:          i64                                 = 0,
    drag_preview_sent:      bool                                = false,
    ckpt_started:           bool                                = false,
    last_ckpt_busy:         bool                                = false,
    seek_epoch:             i64                                 = 0,
    min_preview_epoch:      i64                                 = 0,
    seeking_exact:          bool                                = false,
    exact_seek_us:          i64                                 = 0,
    stepping_frame:         bool                                = false,
    last_frame_dur_us:      i64                                 = 0,
    last_shown_end_us:      i64                                 = 0,
    pending_track_switch:   bool                                = false,
    eos_handled:            bool                                = false,
    tex_id:                 u32                                 = 0,
    tex_w:                  i32                                 = 0,
    tex_h:                  i32                                 = 0,
    frame_buf0:             u8[>..]                             = [],
    frame_buf1:             u8[>..]                             = [],
    rot_rgba:               u8[>..]                             = [],
    insp_rgba:              u8[>..]                             = [],
    front_idx:              i32                                 = 0,
    front_w:                i32                                 = 0,
    front_h:                i32                                 = 0,
    front_cs:               kometa_video::ColorSpace            = kometa_video::ColorSpace.Bt709,
    pending_cs:             kometa_video::ColorSpace            = kometa_video::ColorSpace.Bt709,
    scope_tex:              kometa_tv_ui::ScopeDockTextures     = kometa_tv_ui::ScopeDockTextures { .. },
    scope_wave_rgba:        u8[>..]                             = [],
    scope_parade_rgba:      u8[>..]                             = [],
    scope_vec_rgba:         u8[>..]                             = [],
    luma_stats:             kometa_av::FrameLumaStats           = kometa_av::FrameLumaStats { .. },
    telem_export_seq:       i64                                 = 0,
    pending_codec:          kometa_tv_ui::ScopeCodecSnapshot    = kometa_tv_ui::ScopeCodecSnapshot { .. },
    front_codec:            kometa_tv_ui::ScopeCodecSnapshot    = kometa_tv_ui::ScopeCodecSnapshot { .. },
    pending_cells:          kometa_video::BlockOverlayCell[>..] = [],
    front_cells:            kometa_video::BlockOverlayCell[>..] = [],
    audio_reset_pending:    bool                                = false,
    last_audio_pushed:      bool                                = false,
    font_ui:                u32                                 = 0,
    font_ui_bold:           u32                                 = 0,
    font_mono:              u32                                 = 0,
    icons:                  kometa_tv_ui::HudIcons              = kometa_tv_ui::HudIcons { .. },
    last_ns:                i64                                 = 0,
    last_ptr_x:             f32                                 = -1.0,
    last_ptr_y:             f32                                 = -1.0,
    ab_loop:                kometa_av::AbLoopState              = kometa_av::AbLoopState { .. },
    view_tf:                kometa_av::VideoViewTransform       = kometa_av::VideoViewTransform { .. },
    webm_info:              kometa_tv::WebmInfo                 = kometa_tv::WebmInfo { .. },
    alt_audio:              kometa_av::AltAudioTrack            = kometa_av::AltAudioTrack { .. },
    alt_audio_src:          u8[>..]                             = [],
    chapters:               kometa_tv::MediaChapter[>..]        = [],
    mp4_sub_tracks:         kometa_tv::Mp4SubTrackInfo[>..]     = [],
    mp4_audio_tracks:       kometa_tv::Mp4AudioTrackInfo[>..]   = [],
    audio_track_idx:        i32                                 = 0,
    audio_track_count:      i32                                 = 0,
    sub_has_ext:            bool                                = false,
    sub_ext_is_vtt:         bool                                = false,
    sub_source_idx:         i32                                 = -1,
    sub_emb_count:          i32                                 = 0,
    sub_emb_indices:        i32[8]                              = [0; 8],
    hud_st:                 kometa_tv_ui::HudState              = kometa_tv_ui::HudState { .. },
    info:                   kometa_av::AvMediaInfo              = kometa_av::AvMediaInfo { .. },
}

struct PlayerPrefs {
    volume:         f32  = 0.85,
    muted:          bool = false,
    speed_milli:    i32  = kometa_av::AV_SPEED_DEFAULT_MILLI,
    loop_enabled:   bool = false,
    sub_enabled:    bool = true,
    show_stats:     bool = false,
    show_remaining: bool = false,
    topmost:        bool = false,
    analyzer_open:  bool = false,
    no_audio:       bool = false,
    overlay_mode:   i32  = 0,
    channel_mode:   i32  = 0,
    scope_mode:     i32  = 0,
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

fn build_playlist_from_single_arg(pl: kometa_av::MediaPlaylist&, single_path: const u8[:]) -> bool {
    guard single_path.len > 0 && file_exists(single_path) else { return false; }
    kometa_av::playlist_clear(pl);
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

fn parse_cli_flag(arg_s: const u8[:], prefs: PlayerPrefs&) -> i32 {
    if arg_s == "--help" || arg_s == "-h" {
        ktv_shell_attach_console();
        print("kometa-tv 0.1.0 - Pure-Goose video player and signal analyzer\n");
        print("usage: kometa-tv [options] [<path/to/video> ...]\n");
        print("  -h, --help      Show this help message and exit\n");
        print("  -V, --version   Show version and exit\n");
        print("      --loop      Enable playback loop\n");
        print("      --analyze   Open F2 Signal & Codec Inspector on start\n");
        print("      --scope     Alias for --analyze\n");
        print("      --no-audio  Mute/disable audio track playback\n");
        return 1;
    }
    if arg_s == "--version" || arg_s == "-V" {
        ktv_shell_attach_console();
        print("kometa-tv 0.1.0\n");
        return 1;
    }
    if arg_s == "--loop" {
        prefs.loop_enabled = true;
        return 0;
    }
    if arg_s == "--analyze" || arg_s == "--scope" {
        prefs.analyzer_open = true;
        return 0;
    }
    if arg_s == "--no-audio" {
        prefs.no_audio = true;
        return 0;
    }
    return -1;
}

fn parse_cli_step(
    arg_s:     const u8[:],
    prefs:     PlayerPrefs&,
    pl:        kometa_av::MediaPlaylist&,
    pos_count: i64&,
    first_pos: u8[>..]&,
) -> i32 {
    if arg_s.len == 0 { return 0; }
    if arg_s[0] == '-' && arg_s != "-" {
        return parse_cli_flag(arg_s, prefs);
    }
    if file_exists(arg_s) {
        if pos_count == 0 { first_pos.append(arg_s); }
        let _ = kometa_av::playlist_push(pl, arg_s);
        pos_count += 1;
    }
    return 0;
}

fn parse_cli_args(pl: kometa_av::MediaPlaylist&, prefs: PlayerPrefs&) -> i32, i64 {
    kometa_av::playlist_clear(pl);
    let argc = arg_count();
    var pos_count: i64     = 0;
    var first_pos: u8[>..] = [];
    var tmp:       u8[>..] = [];
    for i in 1..argc {
        tmp.clear();
        arg(i, tmp);
        let rc = parse_cli_step(tmp[..], prefs, pl, pos_count, first_pos);
        if rc != 0 { return rc, 0; }
    }
    if pos_count == 1 {
        let _ = build_playlist_from_single_arg(pl, first_pos[..]);
    } else if pos_count > 1 {
        pl.cur_idx = 0;
    }
    if argc > 1 && pos_count == 0 && !prefs.loop_enabled && !prefs.analyzer_open && !prefs.no_audio {
        return -1, 0;
    }
    return 0, pos_count;
}

fn resolve_app_store_path(file_name: const u8[:], fallback: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var lapp: u8[>..] = [];
    if env("LOCALAPPDATA", lapp) && lapp.len > 0 {
        let dir = str(lapp[..], "/kometa-tv");
        let _ = make_dir(dir[..]);
        out.append(str(dir[..], "/", file_name));
        return true;
    }
    var rdir: u8[>..] = [];
    if resource_dir(rdir) && rdir.len > 0 {
        out.append(str(rdir[..], fallback));
        return true;
    }
    out.append(fallback);
    return true;
}

fn load_resume_store(store: kometa_av::ResumeStore&) {
    var kv_path: u8[>..] = [];
    guard resolve_app_store_path("resume.kv", "kometa_tv_resume.kv", kv_path) && file_exists(kv_path[..]) else { return; }
    var raw: u8[>..] = [];
    guard read_file(kv_path[..], raw) && raw.len > 0 else { return; }
    let _ = kometa_av::resume_parse(store, raw[..]);
}

fn save_resume_store(store: const kometa_av::ResumeStore&) {
    var kv_path: u8[>..] = [];
    guard resolve_app_store_path("resume.kv", "kometa_tv_resume.kv", kv_path) else { return; }
    var raw: u8[>..] = [];
    kometa_av::resume_serialize(store, raw);
    let _ = write_file(kv_path[..], raw[..]);
}

fn load_player_prefs(prefs: PlayerPrefs&) {
    var kv_path: u8[>..] = [];
    guard resolve_app_store_path("prefs.kv", "kometa_tv_prefs.kv", kv_path) && file_exists(kv_path[..]) else { return; }
    var raw: u8[>..] = [];
    guard read_file(kv_path[..], raw) && raw.len > 0 else { return; }
    var pp = kometa_av::PersistedPrefs { .. };
    guard kometa_av::prefs_parse(pp, raw[..]) > 0 else { return; }
    let vf: f32 = pp.volume_pct;
    prefs.volume = vf / 100.0;
    prefs.muted = pp.muted;
    prefs.loop_enabled = pp.loop_enabled;
    prefs.sub_enabled = pp.sub_enabled;
    prefs.show_remaining = pp.show_remaining;
    prefs.analyzer_open = pp.analyzer_open;
    prefs.scope_mode = pp.scope_mode;
}

fn save_player_prefs(prefs: const PlayerPrefs&) {
    var kv_path: u8[>..] = [];
    guard resolve_app_store_path("prefs.kv", "kometa_tv_prefs.kv", kv_path) else { return; }
    let v_pct = ((if prefs.volume < 0.0 { 0.0 } else if prefs.volume > 1.0 { 1.0 } else { prefs.volume }) * 100.0 + 0.5) as! i32;
    let pp = kometa_av::PersistedPrefs {
        volume_pct:     v_pct,
        muted:          prefs.muted,
        loop_enabled:   prefs.loop_enabled,
        sub_enabled:    prefs.sub_enabled,
        show_remaining: prefs.show_remaining,
        analyzer_open:  prefs.analyzer_open,
        scope_mode:     prefs.scope_mode,
    };
    var raw: u8[>..] = [];
    kometa_av::prefs_serialize(pp, raw);
    let _ = write_file(kv_path[..], raw[..]);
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

fn copy_rgba_px(dst: u8[:], doff: i64, src: const u8[:], soff: i64) {
    guard soff >= 0 && soff + 4 <= src.len && doff >= 0 && doff + 4 <= dst.len else { return; }
    dst[doff] = src[soff];
    dst[doff + 1] = src[soff + 1];
    dst[doff + 2] = src[soff + 2];
    dst[doff + 3] = src[soff + 3];
}

fn rotate_rgba_90(src: const u8[:], w: i64, h: i64, dst: u8[:]) {
    let dw = h;
    for y in h {
        let dx = h - 1 - y;
        let srow = y * w;
        for x in w {
            copy_rgba_px(dst, (x * dw + dx) * 4, src, (srow + x) * 4);
        }
    }
}

fn rotate_rgba_180(src: const u8[:], w: i64, h: i64, dst: u8[:]) {
    for y in h {
        let srow = y * w;
        let drow = (h - 1 - y) * w;
        for x in w {
            copy_rgba_px(dst, (drow + (w - 1 - x)) * 4, src, (srow + x) * 4);
        }
    }
}

fn rotate_rgba_270(src: const u8[:], w: i64, h: i64, dst: u8[:]) {
    let dw = h;
    for y in h {
        let srow = y * w;
        for x in w {
            let dy = w - 1 - x;
            copy_rgba_px(dst, (dy * dw + y) * 4, src, (srow + x) * 4);
        }
    }
}

fn upload_tex_rgba(tex_id: u32&, tex_w: i32&, tex_h: i32&, rgba: const u8[:], w: i32, h: i32) {
    if tex_id != 0 && tex_w == w && tex_h == h {
        let _ = raven::texture_update_rgba(tex_id, rgba, w, h);
        return;
    }
    if tex_id != 0 {
        raven::texture_destroy(tex_id);
        tex_id = 0;
    }
    tex_id = raven::texture_create_rgba(rgba, w, h);
    if tex_id != 0 {
        tex_w = w;
        tex_h = h;
    }
}

fn upload_display_texture_fields(
    tex_id:   u32&,
    tex_w:    i32&,
    tex_h:    i32&,
    rot_rgba: u8[>..]&,
    rot_deg:  i32,
    rgba:     const u8[:],
    w:        i32,
    h:        i32,
) {
    // Defense(TextureBounds): reject frame dimensions outside 1..8192 and short RGBA buffers before rotation or GPU upload.
    // Cost: removing allows oversized allocations or out-of-bounds reads during rotation.
    guard w > 0 && h > 0 && w <= 8192 && h <= 8192 else { return; }
    let w64: i64 = w;
    let h64: i64 = h;
    let need = w64 * h64 * 4;
    guard need > 0 && rgba.len >= need else { return; }
    let rot = ((rot_deg % 360) + 360) % 360;
    if rot == 0 {
        upload_tex_rgba(tex_id, tex_w, tex_h, rgba[0..need], w, h);
        return;
    }
    rot_rgba.resize(need, 0);
    guard rot_rgba.len >= need else { return; }
    if rot == 90 {
        rotate_rgba_90(rgba[0..need], w64, h64, rot_rgba[0..need]);
        upload_tex_rgba(tex_id, tex_w, tex_h, rot_rgba[0..need], h, w);
    } else if rot == 180 {
        rotate_rgba_180(rgba[0..need], w64, h64, rot_rgba[0..need]);
        upload_tex_rgba(tex_id, tex_w, tex_h, rot_rgba[0..need], w, h);
    } else {
        rotate_rgba_270(rgba[0..need], w64, h64, rot_rgba[0..need]);
        upload_tex_rgba(tex_id, tex_w, tex_h, rot_rgba[0..need], h, w);
    }
}

fn write_frame_buf(buf: u8[>..]&, rgba: const u8[:], need: i64) -> bool {
    guard need > 0 && rgba.len >= need else { return false; }
    buf.resize(need, 0);
    guard buf.len >= need else { return false; }
    kometa_av::copy_bytes_range(buf[..], 0, rgba[0..need]);
    return true;
}

fn write_frame_slot(st: PlayerState&, slot_idx: i32, rgba: const u8[:], need: i64) -> bool {
    if slot_idx == 0 {
        return write_frame_buf(st.frame_buf0, rgba, need);
    }
    return write_frame_buf(st.frame_buf1, rgba, need);
}

fn upload_scope_tex(
    tex_id: u32&,
    cur_w:  i32&,
    cur_h:  i32&,
    rgba:   const u8[:],
    w:      i32,
    h:      i32,
) {
    if tex_id != 0 && cur_w == w && cur_h == h {
        let _ = raven::texture_update_rgba(tex_id, rgba, w, h);
        return;
    }
    if tex_id != 0 {
        raven::texture_destroy(tex_id);
        tex_id = 0;
    }
    tex_id = raven::texture_create_rgba(rgba, w, h);
    if tex_id != 0 {
        cur_w = w;
        cur_h = h;
    }
}

fn destroy_scope_textures(tex: kometa_tv_ui::ScopeDockTextures&) {
    if tex.wave_tex != 0 {
        raven::texture_destroy(tex.wave_tex);
        tex.wave_tex = 0;
    }
    if tex.parade_tex != 0 {
        raven::texture_destroy(tex.parade_tex);
        tex.parade_tex = 0;
    }
    if tex.vec_tex != 0 {
        raven::texture_destroy(tex.vec_tex);
        tex.vec_tex = 0;
    }
    tex.wave_w = 0;
    tex.wave_h = 0;
    tex.parade_w = 0;
    tex.parade_h = 0;
    tex.vec_w = 0;
    tex.vec_h = 0;
}

fn refresh_scopes_from_rgba(
    luma_stats:        kometa_av::FrameLumaStats&,
    scope_tex:         kometa_tv_ui::ScopeDockTextures&,
    scope_wave_rgba:   u8[>..]&,
    scope_parade_rgba: u8[>..]&,
    scope_vec_rgba:    u8[>..]&,
    scope_mode:        i32,
    front_w:           i32,
    front_h:           i32,
    src:               const u8[:],
) {
    luma_stats = kometa_av::compute_frame_luma_stats(src, front_w, front_h);
    let sm = kometa_tv_ui::scopes_dock_from_i32(scope_mode);
    if sm == kometa_tv_ui::ScopeDockMode.Waveform || sm == kometa_tv_ui::ScopeDockMode.All {
        kometa_av::render_luma_waveform(src, front_w, front_h, scope_wave_rgba);
        upload_scope_tex(
            scope_tex.wave_tex, scope_tex.wave_w, scope_tex.wave_h,
            scope_wave_rgba[..], kometa_av::SCOPE_WAVEFORM_W, kometa_av::SCOPE_WAVEFORM_H,
        );
    }
    if sm == kometa_tv_ui::ScopeDockMode.RgbParade || sm == kometa_tv_ui::ScopeDockMode.All {
        kometa_av::render_rgb_parade(src, front_w, front_h, scope_parade_rgba);
        upload_scope_tex(
            scope_tex.parade_tex, scope_tex.parade_w, scope_tex.parade_h,
            scope_parade_rgba[..], kometa_av::SCOPE_PARADE_W, kometa_av::SCOPE_PARADE_H,
        );
    }
    if sm == kometa_tv_ui::ScopeDockMode.Vectorscope || sm == kometa_tv_ui::ScopeDockMode.All {
        kometa_av::render_vectorscope(src, front_w, front_h, scope_vec_rgba);
        upload_scope_tex(
            scope_tex.vec_tex, scope_tex.vec_w, scope_tex.vec_h,
            scope_vec_rgba[..], kometa_av::SCOPE_VECTORSCOPE_W, kometa_av::SCOPE_VECTORSCOPE_H,
        );
    }
}

fn refresh_analyzer_scopes(st: PlayerState&) {
    guard st.hud_st.analyzer_open && st.front_w > 0 && st.front_h > 0 else { return; }
    let w64: i64 = st.front_w;
    let h64: i64 = st.front_h;
    let need = w64 * h64 * 4;
    guard need > 0 else { return; }
    if st.front_idx == 0 {
        guard st.frame_buf0.len >= need else { return; }
        refresh_scopes_from_rgba(
            st.luma_stats, st.scope_tex, st.scope_wave_rgba, st.scope_parade_rgba, st.scope_vec_rgba,
            st.hud_st.scope_mode, st.front_w, st.front_h, st.frame_buf0[0..need],
        );
    } else {
        guard st.frame_buf1.len >= need else { return; }
        refresh_scopes_from_rgba(
            st.luma_stats, st.scope_tex, st.scope_wave_rgba, st.scope_parade_rgba, st.scope_vec_rgba,
            st.hud_st.scope_mode, st.front_w, st.front_h, st.frame_buf1[0..need],
        );
    }
}

fn upload_insp_tex_rgba(tex_id: u32&, tex_w: i32&, tex_h: i32&, rgba: const u8[:], w: i32, h: i32) {
    if tex_id != 0 && tex_w == w && tex_h == h {
        let _ = raven::texture_update_rgba(tex_id, rgba, w, h);
        return;
    }
    if tex_id != 0 {
        raven::texture_destroy(tex_id);
        tex_id = 0;
    }
    tex_id = raven::texture_create_rgba(rgba, w, h);
    if tex_id != 0 {
        tex_w = w;
        tex_h = h;
    }
}

fn upload_insp_unrotated(tex_id: u32&, tex_w: i32&, tex_h: i32&, rgba: const u8[:], w: i32, h: i32) {
    if tex_id != 0 && tex_w == w && tex_h == h {
        let _ = raven::texture_update_rgba(tex_id, rgba, w, h);
        return;
    }
    if tex_id != 0 {
        raven::texture_destroy(tex_id);
        tex_id = 0;
    }
    tex_id = raven::texture_create_rgba(rgba, w, h);
    if tex_id != 0 {
        tex_w = w;
        tex_h = h;
    }
}

fn upload_insp_display_texture(
    st:   PlayerState&,
    rgba: const u8[:],
    w:    i32,
    h:    i32,
) {
    guard w > 0 && h > 0 && w <= 8192 && h <= 8192 else { return; }
    let w64: i64 = w;
    let h64: i64 = h;
    let need = w64 * h64 * 4;
    guard need > 0 && rgba.len >= need else { return; }
    let rot = ((st.view_tf.rotation_deg % 360) + 360) % 360;
    if rot == 0 {
        upload_insp_unrotated(st.tex_id, st.tex_w, st.tex_h, rgba[0..need], w, h);
        return;
    }
    st.rot_rgba.resize(need, 0);
    guard st.rot_rgba.len >= need else { return; }
    if rot == 90 {
        rotate_rgba_90(rgba[0..need], w64, h64, st.rot_rgba[0..need]);
        upload_insp_tex_rgba(st.tex_id, st.tex_w, st.tex_h, st.rot_rgba[0..need], h, w);
    } else if rot == 180 {
        rotate_rgba_180(rgba[0..need], w64, h64, st.rot_rgba[0..need]);
        upload_insp_tex_rgba(st.tex_id, st.tex_w, st.tex_h, st.rot_rgba[0..need], w, h);
    } else {
        rotate_rgba_270(rgba[0..need], w64, h64, st.rot_rgba[0..need]);
        upload_insp_tex_rgba(st.tex_id, st.tex_w, st.tex_h, st.rot_rgba[0..need], h, w);
    }
}

fn apply_channel_to_insp(
    insp_rgba: u8[>..]&,
    ch_mode:   kometa_av::ScopeViewMode,
    w:         i32,
    h:         i32,
    cs:        kometa_video::ColorSpace,
    pos_us:    i64,
    dur_us:    i64,
    src:       const u8[:],
    need:      i64,
) -> bool {
    var insp_frm = kometa_video::VideoFrame { .. };
    let exp_err = kometa_video::export_rgba8_frame(insp_frm, w, h, src[0..need], pos_us, dur_us, false);
    guard kometa_video::ok(exp_err) else { return false; }
    insp_frm.color_space = cs;
    return kometa_av::apply_channel_view(insp_frm, ch_mode, insp_rgba) && insp_rgba.len >= need;
}

fn upload_front_slot_normal(st: PlayerState&, need: i64) {
    if st.front_idx == 0 {
        guard st.frame_buf0.len >= need else { return; }
        upload_display_texture_fields(
            st.tex_id, st.tex_w, st.tex_h, st.rot_rgba, st.view_tf.rotation_deg,
            st.frame_buf0[0..need], st.front_w, st.front_h,
        );
    } else {
        guard st.frame_buf1.len >= need else { return; }
        upload_display_texture_fields(
            st.tex_id, st.tex_w, st.tex_h, st.rot_rgba, st.view_tf.rotation_deg,
            st.frame_buf1[0..need], st.front_w, st.front_h,
        );
    }
}

fn upload_front_slot_insp(st: PlayerState&, ch_mode: kometa_av::ScopeViewMode, need: i64) -> bool {
    if st.front_idx == 0 {
        guard st.frame_buf0.len >= need else { return false; }
        return apply_channel_to_insp(
            st.insp_rgba, ch_mode, st.front_w, st.front_h, st.front_cs,
            st.hud_st.pos_us, st.last_frame_dur_us, st.frame_buf0[0..need], need,
        );
    }
    guard st.frame_buf1.len >= need else { return false; }
    return apply_channel_to_insp(
        st.insp_rgba, ch_mode, st.front_w, st.front_h, st.front_cs,
        st.hud_st.pos_us, st.last_frame_dur_us, st.frame_buf1[0..need], need,
    );
}

fn upload_front_texture(st: PlayerState&) {
    guard st.front_w > 0 && st.front_h > 0 && st.front_w <= 8192 && st.front_h <= 8192 else { return; }
    let w64: i64 = st.front_w;
    let h64: i64 = st.front_h;
    let need = w64 * h64 * 4;
    guard need > 0 else { return; }
    let ch_mode = kometa_tv_ui::scopes_channel_from_i32(st.hud_st.channel_mode);
    if ch_mode != kometa_av::ScopeViewMode.Normal && upload_front_slot_insp(st, ch_mode, need) {
        upload_insp_display_texture(st, st.insp_rgba[0..need], st.front_w, st.front_h);
    } else {
        upload_front_slot_normal(st, need);
    }
    refresh_analyzer_scopes(st);
}

fn copy_cells_buf(dst: kometa_video::BlockOverlayCell[>..]&, src: const kometa_video::BlockOverlayCell[:]) {
    dst.clear();
    if src.len > 0 {
        dst.append(src);
    }
}

fn codec_snap_from_msg(
    info: const kometa_av::AvMediaInfo&,
    msg:  const VideoFrameMsg&,
) -> kometa_tv_ui::ScopeCodecSnapshot {
    if !msg.has_telem {
        return kometa_tv_ui::ScopeCodecSnapshot { video_codec: info.video_codec, .. };
    }
    return kometa_tv_ui::scopes_codec_from_parts(
        true,
        info.video_codec,
        msg.frame_type,
        msg.coded_bytes,
        msg.qp_min,
        msg.qp_avg,
        msg.qp_max,
        msg.intra_blocks,
        msg.inter_blocks,
        msg.skip_blocks,
        msg.grid_cols,
        msg.grid_rows,
        msg.cell_px,
        msg.bitrate_hist,
    );
}

fn apply_front_msg_telem(st: PlayerState&, msg: const VideoFrameMsg&) {
    st.front_cs = msg.color_space;
    st.front_codec = codec_snap_from_msg(st.info, msg);
    copy_cells_buf(st.front_cells, msg.cells[..]);
}

fn present_direct_rgba(st: PlayerState&, msg: const VideoFrameMsg&) {
    let w = msg.width;
    let h = msg.height;
    guard w > 0 && h > 0 && w <= 8192 && h <= 8192 else { return; }
    let w64: i64 = w;
    let h64: i64 = h;
    let need = w64 * h64 * 4;
    guard need > 0 && msg.pixels.len >= need else { return; }
    guard write_frame_slot(st, st.front_idx, msg.pixels[..], need) else { return; }
    st.front_w = w;
    st.front_h = h;
    apply_front_msg_telem(st, msg);
    upload_front_texture(st);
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
    let s = str(stem, "_shot_", sec, "s.png");
    out.clear();
    out.append(s[..]);
}

fn write_export_with_fallback(
    primary_path:  const u8[:],
    fallback_name: const u8[:],
    bytes:         const u8[:],
) -> bool {
    if write_file(primary_path, bytes) { return true; }
    var home: u8[>..] = [];
    if env("USERPROFILE", home) && home.len > 0 {
        let fb = str(home[..], "/Pictures/", fallback_name);
        if write_file(fb[..], bytes) { return true; }
    }
    var store_dir: u8[>..] = [];
    if resolve_app_store_path(fallback_name, fallback_name, store_dir) {
        return write_file(store_dir[..], bytes);
    }
    return false;
}

fn write_screenshot_with_fallback(primary_path: const u8[:], pos_us: i64, png: const u8[:]) -> bool {
    let sec = if pos_us > 0 { pos_us / 1_000_000 } else { 0 };
    let fname = str("kometa_tv_shot_", sec, "s.png");
    return write_export_with_fallback(primary_path, fname[..], png);
}

fn build_telemetry_export_path(
    media_path: const u8[:],
    seq_no:     i64,
    as_json:    bool,
    primary:    u8[>..]&,
    fname:      u8[>..]&,
) {
    let ext = if as_json { "json" } else { "csv" };
    fname.clear();
    fname.append(str("kometa-tv_telemetry_", seq_no, ".", ext));

    var last_sep: i64 = -1;
    for i in media_path.len {
        let ch = media_path[i];
        if ch == 0x2f || ch == 0x5c {
            last_sep = i;
        }
    }
    primary.clear();
    if last_sep > 0 {
        primary.append(media_path[0..last_sep]);
        primary.push('/');
    } else if last_sep == 0 {
        primary.push('/');
    }
    primary.append(fname[..]);
}

fn export_telemetry_file(
    st:      PlayerState&,
    log:     const kometa_av::TelemetryLog&,
    path:    const u8[:],
    as_json: bool,
    now_us:  i64,
) {
    st.telem_export_seq += 1;
    var primary: u8[>..] = [];
    var fname:   u8[>..] = [];
    build_telemetry_export_path(path, st.telem_export_seq, as_json, primary, fname);

    var payload: u8[>..] = [];
    if as_json {
        kometa_av::telem_export_json(log, payload);
    } else {
        kometa_av::telem_export_csv(log, payload);
    }
    if write_export_with_fallback(primary[..], fname[..], payload[..]) {
        let msg = str("Exported ", fname[..]);
        kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
    } else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Telemetry export failed", now_us);
    }
}

fn front_frame_slice(st: const PlayerState&) -> const u8[:], bool {
    let w64: i64 = st.front_w;
    let h64: i64 = st.front_h;
    let need = w64 * h64 * 4;
    if st.front_idx == 0 {
        return st.frame_buf0[..], w64 > 0 && h64 > 0 && st.frame_buf0.len >= need;
    }
    return st.frame_buf1[..], w64 > 0 && h64 > 0 && st.frame_buf1.len >= need;
}

fn take_screenshot(st: PlayerState&, path: const u8[:], now_us: i64) {
    let rgba, has_frame = front_frame_slice(st);
    guard has_frame else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "No frame", now_us);
        return;
    }
    var out_path: u8[>..] = [];
    build_screenshot_path(path, st.hud_st.pos_us, out_path);
    var png: u8[>..] = [];
    guard kometa_av::encode_rgba_png(rgba, st.front_w, st.front_h, png) else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Screenshot failed", now_us);
        return;
    }
    if write_screenshot_with_fallback(out_path[..], st.hud_st.pos_us, png[..]) {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Saved PNG screenshot", now_us);
    } else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Screenshot failed", now_us);
    }
}

fn copy_frame_to_clipboard(st: PlayerState&, now_us: i64) {
    let rgba, has_frame = front_frame_slice(st);
    guard has_frame else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "No frame", now_us);
        return;
    }
    if ktv_shell_clipboard_set_rgba(rgba, st.front_w, st.front_h) != 0 {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Copied frame to clipboard", now_us);
    } else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Clipboard copy failed", now_us);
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

fn audio_pipe_flush_out(ap: AudioPipe&, sink: audio::AudioSink&, gain: f32) -> bool {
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
    st.audio_reset_pending = true;
    guard st.info.has_audio else { st.audio_eos = true; return; }
    st.audio_eos = false;
    if st.alt_audio.active {
        if !kometa_av::alt_audio_seek_us(st.alt_audio, audio_dec, st.alt_audio_src[..], target_us) || st.alt_audio.eos {
            st.audio_eos = true;
        }
        return;
    }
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

fn step_alt_audio_chunk(
    st:        PlayerState&,
    audio_dec: kometa_codec::AudioDecoder&,
    pcm_buf:   f32[:],
) -> i64, kometa::DeckSourceStatus {
    let frames, ast = kometa_av::alt_audio_step(st.alt_audio, audio_dec, st.alt_audio_src[..], pcm_buf);
    match ast {
        PcmFrame => { return frames, kometa::DeckSourceStatus.PcmFrame; },
        Eos => { return 0, kometa::DeckSourceStatus.Eos; },
        Error => { return 0, kometa::DeckSourceStatus.Error; },
        Ok => { return 0, kometa::DeckSourceStatus.Ready; },
    }
}

fn step_audio_chunk_main(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    st:        PlayerState&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
) -> i64, kometa::DeckSourceStatus {
    if st.alt_audio.active {
        let frames, dst = step_alt_audio_chunk(st, audio_dec, pcm_buf);
        return frames, dst;
    }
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

fn write_scaled_pcm(sink: audio::AudioSink&, pcm_buf: f32[:], n_samp: i64, gain: f32) {
    guard n_samp > 0 && n_samp <= pcm_buf.len else { return; }
    for i in n_samp { pcm_buf[i] = pcm_buf[i] * gain; }
    let _ = sink.write_f32(pcm_buf[0..n_samp]);
}

fn flush_pending_audio_analyzer_reset(st: PlayerState&, aw: AnalyzerWork&) {
    if st.audio_reset_pending {
        st.audio_reset_pending = false;
        kometa_av::audio_analyzer_reset(aw.audio);
    }
}

fn push_analyzer_pcm_if_open(st: PlayerState&, aw: AnalyzerWork&, pcm: const f32[:], frames: i64, ch: i64) {
    guard st.hud_st.analyzer_open && frames > 0 && ch > 0 else { return; }
    flush_pending_audio_analyzer_reset(st, aw);
    kometa_av::audio_analyzer_push_pcm(aw.audio, pcm, frames, ch);
    st.last_audio_pushed = true;
}

fn pump_one_audio_chunk(
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        AnalyzerWork&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
    ch:        i64,
    gain:      f32,
) -> bool {
    guard sink.available_write() >= PLAYER_AUDIO_LOW_FRAMES else { return false; }
    let frames, dst = step_audio_chunk_main(audio_ds, audio_dec, st, path, audio_io, pcm_buf);
    if dst == kometa::DeckSourceStatus.PcmFrame && frames > 0 {
        push_analyzer_pcm_if_open(st, aw, pcm_buf, frames, ch);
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
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
    src_ch:    i64,
) -> bool {
    if ap.in_pos < ap.in_frames || ap.eos_decoded { return true; }
    let frames, dst = step_audio_chunk_main(audio_ds, audio_dec, st, path, audio_io, pcm_buf);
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
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        AnalyzerWork&,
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
    if !audio_pipe_ensure_input(audio_ds, audio_dec, st, ap, path, audio_io, pcm_buf, src_ch) {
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
        let out_n = written * 2;
        if out_n <= ap.out_buf.len {
            push_analyzer_pcm_if_open(st, aw, ap.out_buf[0..out_n], written, 2);
        }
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
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        AnalyzerWork&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
) {
    st.last_audio_pushed = false;
    guard st.audio_open && !st.hud_st.paused && !st.audio_eos && !st.hud_st.dragging_seek && !st.seeking_exact else {
        return;
    }
    let ch:   i64 = if st.info.channels > 0 { st.info.channels } else { 2 };
    let gain: f32 = if st.hud_st.muted { 0.0 } else { st.hud_st.volume };
    for _ in 8 {
        let ok = if ap.ts_ready {
            pump_one_stretched_chunk(audio_ds, audio_dec, sink, st, aw, ap, path, audio_io, pcm_buf, ch, gain)
        } else {
            pump_one_audio_chunk(audio_ds, audio_dec, sink, st, aw, path, audio_io, pcm_buf, ch, gain)
        };
        if !ok { break; }
    }
}

fn drain_telemetry_cmds(s: kometa_av::AvSession&) {
    loop {
        let tcmd, tok = qpoll<TelemetryCmd>();
        guard tok else { return; }
        kometa_av::av_set_telemetry_enabled(s, tcmd.enabled);
    }
}

fn drain_video_cmds(s: kometa_av::AvSession&, ctrl: kometa_av::VideoWorkerCtrl&) {
    drain_telemetry_cmds(s);
    loop {
        let cmd, ok = qpoll<kometa_av::VideoCmd>();
        guard ok else { return; }
        kometa_av::worker_accept_cmd(ctrl, cmd);
        if ctrl.quit { return; }
    }
}

fn fill_msg_telemetry(
    msg:          VideoFrameMsg&,
    telem:        const kometa_video::FrameTelemetry&,
    bitrate_hist: const kometa_video::BitrateHistory&,
) {
    msg.has_telem = true;
    msg.frame_type = telem.frame_type;
    msg.coded_bytes = telem.coded_bytes;
    msg.qp_min = telem.qp_min;
    msg.qp_avg = telem.qp_avg;
    msg.qp_max = telem.qp_max;
    msg.intra_blocks = telem.intra_blocks;
    msg.inter_blocks = telem.inter_blocks;
    msg.skip_blocks = telem.skip_blocks;
    msg.grid_cols = telem.grid_cols;
    msg.grid_rows = telem.grid_rows;
    msg.cell_px = telem.cell_px;
    msg.bitrate_hist = bitrate_hist;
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
    color_space:   kometa_video::ColorSpace,
    pixels:        const u8[:],
    has_telem:     bool,
    telem:         const kometa_video::FrameTelemetry&,
    bitrate_hist:  const kometa_video::BitrateHistory&,
) -> bool {
    const EMPTY_CELLS: kometa_video::BlockOverlayCell[1] = [kometa_video::BlockOverlayCell {}];
    let cell_slice = if has_telem && telem.cells.len > 0 { telem.cells[..] } else { EMPTY_CELLS[0..0] };
    var msg = VideoFrameMsg {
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
        color_space:   color_space,
        pixels:        pixels,
        cells:         cell_slice,
        ..
    };
    if has_telem {
        fill_msg_telemetry(msg, telem, bitrate_hist);
    }
    return qput(msg);
}

fn worker_wait_frame_queue(s: kometa_av::AvSession&, ctrl: kometa_av::VideoWorkerCtrl&, must_deliver: bool) -> bool {
    // Invariant(WorkerQueue): while paused and not must_deliver, block in qget until a VideoCmd wakes the worker.
    // Cost: removing spins the video worker on a full frame queue.
    if !must_deliver && !ctrl.playing {
        let cmd = qget<kometa_av::VideoCmd>();
        drain_telemetry_cmds(s);
        kometa_av::worker_accept_cmd(ctrl, cmd);
        return !ctrl.quit && !ctrl.has_pending_cmd;
    }
    let cmd, got = qget<kometa_av::VideoCmd>(2);
    drain_telemetry_cmds(s);
    if got {
        kometa_av::worker_accept_cmd(ctrl, cmd);
        return !ctrl.quit && !ctrl.has_pending_cmd;
    }
    return true;
}

fn emit_video_frame_msg(
    s:             kometa_av::AvSession&,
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
    color_space:   kometa_video::ColorSpace,
    pixels:        const u8[:],
    has_telem:     bool,
    telem:         const kometa_video::FrameTelemetry&,
) -> bool {
    let seq = kometa_av::worker_next_seq(ctrl);
    loop {
        if try_qput_video_frame(
            epoch, seq, pts_us, dur_us, width, height,
            is_preview, eos, video_err, has_video_err, color_space, pixels,
            has_telem, telem, s.bitrate_hist,
        ) {
            return true;
        }
        if !worker_wait_frame_queue(s, ctrl, must_deliver) { return false; }
    }
}

fn key_cache_emit_hit(
    s:        kometa_av::AvSession&,
    kc:       const kometa_av::KeyCache&,
    slot_idx: i64,
    ctrl:     kometa_av::VideoWorkerCtrl&,
    epoch:    i64,
) -> bool {
    let pix, sl, ok = kometa_av::key_cache_slot_slice(kc, slot_idx);
    guard ok else { return false; }
    var empty_t = kometa_video::FrameTelemetry { .. };
    return emit_video_frame_msg(
        s, ctrl, epoch, sl.pts_us, sl.dur_us, sl.width, sl.height,
        true, true, false, kometa_video::VideoError.Ok, false,
        kometa_video::ColorSpace.Bt709, pix, false, empty_t,
    );
}

fn emit_worker_frame_rgba(
    s:            kometa_av::AvSession&,
    frm:          const kometa_video::VideoFrame&,
    telem:        const kometa_video::FrameTelemetry&,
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
    let send_telem = s.telemetry_enabled && telem.enabled;
    return emit_video_frame_msg(
        s, ctrl, epoch, frm.pts_us, frm.duration_us, w, h,
        is_preview, must_deliver, false, kometa_video::VideoError.Ok, false,
        frm.color_space, rgba_buf[0..need], send_telem, telem,
    );
}

fn emit_worker_status_msg(
    s:            kometa_av::AvSession&,
    ctrl:         kometa_av::VideoWorkerCtrl&,
    epoch:        i64,
    is_preview:   bool,
    must_deliver: bool,
    has_err:      bool,
) {
    let _, err = kometa_av::av_video_error(s);
    const EMPTY: u8[1] = [0];
    var empty_t = kometa_video::FrameTelemetry { .. };
    let _ = emit_video_frame_msg(
        s, ctrl, epoch, 0, 0, 0, 0,
        is_preview, must_deliver, true, err, has_err,
        kometa_video::ColorSpace.Bt709, EMPTY[0..0], false, empty_t,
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

struct MtPoolState {
    threads:     i64  = 1,
    av1_inited:  bool = false,
    vp9_inited:  bool = false,
    h264_inited: bool = false,
}

fn mt_pools_init(mt: MtPoolState&) {
    let c: i64 = ktv_cpu_count();
    mt.threads = if c <= 1 { 1 } else if c > 6 { 6 } else { c };
}

fn mt_ensure_av1(mt: MtPoolState&, av1_pool: kometa_av1_mt::Av1MtPool&) {
    if mt.av1_inited || mt.threads <= 1 { return; }
    kometa_av1_mt::av1_mt_init(av1_pool, mt.threads);
    mt.av1_inited = true;
}

fn mt_ensure_vp9(mt: MtPoolState&, vp9_pool: kometa_av1_mt::Vp9MtPool&) {
    if mt.vp9_inited || mt.threads <= 1 { return; }
    kometa_av1_mt::vp9_mt_init(vp9_pool, mt.threads);
    mt.vp9_inited = true;
}

fn mt_ensure_h264(mt: MtPoolState&, h264_pool: kometa_av1_mt::H264MtPool&) {
    if mt.h264_inited || mt.threads <= 1 { return; }
    kometa_av1_mt::h264_mt_init(h264_pool, mt.threads);
    mt.h264_inited = true;
}

fn mt_drain_h264(
    mt:        MtPoolState&,
    h264_pool: kometa_av1_mt::H264MtPool&,
    vid:       kometa_tv::VideoCodecWork&,
) {
    if mt.h264_inited {
        let _ = kometa_av1_mt::h264_mt_drain_all(h264_pool, vid.h264_dpb);
    }
}

fn mt_pools_shutdown(
    mt:        MtPoolState&,
    av1_pool:  kometa_av1_mt::Av1MtPool&,
    vp9_pool:  kometa_av1_mt::Vp9MtPool&,
    h264_pool: kometa_av1_mt::H264MtPool&,
    vid:       kometa_tv::VideoCodecWork&,
) {
    mt_drain_h264(mt, h264_pool, vid);
    if mt.av1_inited {
        kometa_av1_mt::av1_mt_shutdown(av1_pool);
        mt.av1_inited = false;
    }
    if mt.vp9_inited {
        kometa_av1_mt::vp9_mt_shutdown(vp9_pool);
        mt.vp9_inited = false;
    }
    if mt.h264_inited {
        kometa_av1_mt::h264_mt_shutdown(h264_pool);
        mt.h264_inited = false;
    }
}

fn mt_pop_h264_output(
    h264_pool:    kometa_av1_mt::H264MtPool&,
    s:            kometa_av::AvSession&,
    vid:          kometa_tv::VideoCodecWork&,
    frm:          kometa_video::VideoFrame&,
    got:          bool&,
    force_all:    bool,
    fallback_pts: i64,
    fallback_dur: i64,
) -> kometa_video::VideoError {
    let err = kometa_av1_mt::h264_mt_pop_output_frame(
        h264_pool, vid.h264, vid.h264_dpb, frm, got, force_all,
    );
    if !kometa_video::ok(err) || !got { return err; }
    let out_pts, out_dur, has_ts = kometa_tv::h264_ts_take(s.dec, h264_pool.last_popped_uid);
    let p = if has_ts { out_pts } else { fallback_pts };
    let d = if has_ts { out_dur } else { fallback_dur };
    kometa_tv::record_shown_frame(s.dec, frm, p, d);
    return kometa_video::VideoError.Ok;
}

fn mt_step_h264_drain(
    h264_pool: kometa_av1_mt::H264MtPool&,
    s:         kometa_av::AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
) -> bool, kometa_av::AvStatus {
    for _ in 17 {
        var got = false;
        let err = mt_pop_h264_output(h264_pool, s, vid, frm, got, false, 0, 0);
        guard kometa_video::ok(err) else { return true, kometa_av::av_fail_external_video(s, err); }
        if got {
            s.video_draining = kometa_av::av_has_ready_h264_output(s, vid);
            return kometa_av::av_finish_external_frame(s, frm);
        }
        if !kometa_av::av_has_ready_h264_output(s, vid) {
            s.video_draining = false;
            return false, kometa_av::AvStatus.Ok;
        }
    }
    s.video_draining = kometa_av::av_has_ready_h264_output(s, vid);
    return false, kometa_av::AvStatus.Ok;
}

fn mt_step_flushing(
    mt:        MtPoolState&,
    h264_pool: kometa_av1_mt::H264MtPool&,
    s:         kometa_av::AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
) -> bool, kometa_av::AvStatus {
    s.video_draining = false;
    if s.dec.codec == kometa_tv::VideoCodec.H264 {
        var got = false;
        let err = mt_pop_h264_output(h264_pool, s, vid, frm, got, true, 0, 0);
        guard kometa_video::ok(err) else { return true, kometa_av::av_fail_external_video(s, err); }
        if got { return kometa_av::av_finish_external_frame(s, frm); }
        mt_drain_h264(mt, h264_pool, vid);
    }
    return kometa_av::av_finish_external_flush_eos(s, frm);
}

fn mt_decode_raw_packet(
    mt:        MtPoolState&,
    av1_pool:  kometa_av1_mt::Av1MtPool&,
    vp9_pool:  kometa_av1_mt::Vp9MtPool&,
    h264_pool: kometa_av1_mt::H264MtPool&,
    s:         kometa_av::AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    raw:       const kometa_av::AvRawVideoPacket&,
    pkt_slice: const u8[:],
    frm:       kometa_video::VideoFrame&,
    got:       bool&,
) -> kometa_video::VideoError {
    s.dec.last_shown = false;
    if s.dec.codec == kometa_tv::VideoCodec.Av1 {
        mt_ensure_av1(mt, av1_pool);
        let err = kometa_av1_mt::av1_mt_decode_packet(
            av1_pool, s.dec.av1, vid.av1_work, vid.av1_rf, vid.av1_wm, vid.av1_lr, pkt_slice, frm,
        );
        if kometa_video::ok(err) && s.dec.av1.last_shown {
            got = true;
            kometa_tv::record_shown_frame(s.dec, frm, raw.pts_us, raw.duration_us);
        }
        return err;
    }
    if s.dec.codec == kometa_tv::VideoCodec.Vp9 {
        mt_ensure_vp9(mt, vp9_pool);
        let err = kometa_av1_mt::vp9_mt_decode_packet(vp9_pool, s.dec.vp9, vid.vp9_work, pkt_slice, frm);
        if kometa_video::ok(err) && s.dec.vp9.last_shown {
            got = true;
            kometa_tv::record_shown_frame(s.dec, frm, raw.pts_us, raw.duration_us);
        }
        return err;
    }
    mt_ensure_h264(mt, h264_pool);
    vid.h264.defer_export = true;
    let err = kometa_av1_mt::h264_mt_decode_packet(
        h264_pool, vid.h264, vid.h264_dpb, vid.h264_ctx, pkt_slice, frm, got,
    );
    vid.h264.defer_export = false;
    if kometa_video::ok(err) && h264_pool.last_pushed_uid >= 0 {
        kometa_tv::h264_ts_push(s.dec, h264_pool.last_pushed_uid, raw.pts_us, raw.duration_us);
    }
    if !kometa_video::ok(err) { return err; }
    return mt_pop_h264_output(h264_pool, s, vid, frm, got, false, raw.pts_us, raw.duration_us);
}

fn mt_step_video_once(
    mt:        MtPoolState&,
    av1_pool:  kometa_av1_mt::Av1MtPool&,
    vp9_pool:  kometa_av1_mt::Vp9MtPool&,
    h264_pool: kometa_av1_mt::H264MtPool&,
    s:         kometa_av::AvSession&,
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
) -> bool, kometa_av::AvStatus {
    if s.video_draining && !s.video_flushing {
        let done, dst = mt_step_h264_drain(h264_pool, s, vid, frm);
        if done { return true, dst; }
    }
    if s.video_flushing { return mt_step_flushing(mt, h264_pool, s, vid, frm); }
    var raw = kometa_av::AvRawVideoPacket {};
    let pdone, pst = kometa_av::av_pull_video_packet_raw(s, raw);
    if pdone || !raw.valid { return pdone, pst; }
    var got = false;
    let pkt_slice = kometa_av::av_raw_video_packet_slice(s, raw);
    let derr = mt_decode_raw_packet(mt, av1_pool, vp9_pool, h264_pool, s, vid, raw, pkt_slice, frm, got);
    return kometa_av::av_commit_video_decode(s, vid, frm, raw, derr, got);
}

fn mt_step_video_slice_iter(
    mt:                MtPoolState&,
    av1_pool:          kometa_av1_mt::Av1MtPool&,
    vp9_pool:          kometa_av1_mt::Vp9MtPool&,
    h264_pool:         kometa_av1_mt::H264MtPool&,
    s:                 kometa_av::AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    frm:               kometa_video::VideoFrame&,
    flush_if_draining: bool,
) -> bool, kometa_av::AvStatus {
    let done, st = mt_step_video_once(mt, av1_pool, vp9_pool, h264_pool, s, vid, frm);
    if done { return true, st; }
    if flush_if_draining && (s.video_draining || kometa_av::av_has_buffered_h264_output(s, vid)) {
        var got = false;
        let ferr = mt_pop_h264_output(h264_pool, s, vid, frm, got, true, 0, 0);
        guard kometa_video::ok(ferr) else { return true, kometa_av::av_fail_external_video(s, ferr); }
        s.video_draining = false;
        if got { return kometa_av::av_finish_external_frame(s, frm); }
    }
    if s.video_eos && !s.video_draining && !s.video_flushing { return true, kometa_av::AvStatus.Eos; }
    return false, kometa_av::AvStatus.Ok;
}

fn mt_step_video_slice(
    mt:                MtPoolState&,
    av1_pool:          kometa_av1_mt::Av1MtPool&,
    vp9_pool:          kometa_av1_mt::Vp9MtPool&,
    h264_pool:         kometa_av1_mt::H264MtPool&,
    s:                 kometa_av::AvSession&,
    vid:               kometa_tv::VideoCodecWork&,
    frm:               kometa_video::VideoFrame&,
    telem:             kometa_video::FrameTelemetry&,
    max_steps:         i64,
    flush_if_draining: bool,
) -> kometa_av::AvStatus {
    if mt.threads <= 1 || s.telemetry_enabled || s.info.container == kometa_av::AvContainer.AnimImage ||
       (s.dec.codec != kometa_tv::VideoCodec.Av1 && s.dec.codec != kometa_tv::VideoCodec.Vp9 &&
        s.dec.codec != kometa_tv::VideoCodec.H264) {
           mt_drain_h264(mt, h264_pool, vid);
           return kometa_av::av_step_video_slice_with_telemetry(s, vid, frm, telem, max_steps, flush_if_draining);
       }
    guard s.ready && s.phase == kometa_av::AvPhase.Streaming else { return kometa_av::AvStatus.Error; }
    if s.video_error { return kometa_av::AvStatus.Error; }
    if s.video_eos && !s.video_draining && !s.video_flushing { return kometa_av::AvStatus.Eos; }
    let steps = if max_steps > 0 { max_steps } else { 1 };
    for _ in steps {
        let done, st = mt_step_video_slice_iter(
            mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, flush_if_draining,
        );
        if done { return st; }
    }
    return kometa_av::AvStatus.Ok;
}

fn worker_decode_keyframe(
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
) -> kometa_av::AvStatus {
    for _ in 16 {
        drain_video_cmds(s, ctrl);
        if ctrl.quit { return kometa_av::AvStatus.Eos; }
        var vst = mt_step_video_slice(mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, 16, true);
        if vst == kometa_av::AvStatus.NeedRead {
            vst = worker_keyframe_need_read(s, vid, path, io_scratch);
        }
        if vst != kometa_av::AvStatus.Ok { return vst; }
    }
    return kometa_av::AvStatus.Ok;
}

fn worker_decode_mp4_keyframe(
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    epoch:      i64,
    target_us:  i64,
    kidx:       i64,
) -> bool {
    mt_drain_h264(mt, h264_pool, vid);
    let _, seeked = kometa_av::av_seek_video_keyframe(s, vid, target_us, true);
    guard seeked else { return false; }
    let vst = worker_decode_keyframe(
        mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, ctrl, path, io_scratch,
    );
    if vst == kometa_av::AvStatus.VideoFrame {
        ctrl.eos = false;
        let emitted = emit_worker_frame_rgba(s, frm, telem, kc, ctrl, rgba_buf, epoch, true, true, kidx);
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
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    epoch:      i64,
    plan:       kometa_av::ScrubPlan,
) {
    if plan.action == kometa_av::ScrubAction.CacheHit {
        if key_cache_emit_hit(s, kc, plan.cache_slot, ctrl, epoch) {
            kometa_av::worker_record_keyframe_shown(ctrl, plan.kidx);
        }
        return;
    }
    if plan.action == kometa_av::ScrubAction.DecodeKeyframe {
        let _ = worker_decode_mp4_keyframe(
            mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf,
            epoch, plan.target_us, plan.kidx,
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
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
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
    mt_drain_h264(mt, h264_pool, vid);
    let _, seeked = kometa_av::av_seek_video_keyframe(s, vid, cur_cmd.target_us, true);
    ctrl.last_webm_scrub_us = clock_ns() / 1000;
    guard seeked else { return; }
    let vst = worker_decode_keyframe(
        mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, ctrl, path, io_scratch,
    );
    if vst == kometa_av::AvStatus.VideoFrame {
        ctrl.eos = false;
        let _ = emit_worker_frame_rgba(s, frm, telem, kc, ctrl, rgba_buf, cur_cmd.epoch, true, true, -1);
    } else if vst == kometa_av::AvStatus.Error {
        ctrl.eos = true;
        emit_worker_status_msg(s, ctrl, cur_cmd.epoch, true, true, true);
    } else if vst == kometa_av::AvStatus.Eos {
        ctrl.eos = true;
    }
}

fn worker_handle_scrub_preview(
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        kometa_av::VideoCmd,
) {
    let plan = kometa_av::worker_plan_scrub_preview(ctrl, kc, s, cmd);
    if plan.action == kometa_av::ScrubAction.WebmScrub {
        worker_handle_scrub_webm(
            mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf, cmd,
        );
        return;
    }
    worker_execute_mp4_plan(
        mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf,
        cmd.epoch, plan,
    );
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
    s:            kometa_av::AvSession&,
    frm:          const kometa_video::VideoFrame&,
    telem:        const kometa_video::FrameTelemetry&,
    kc:           kometa_av::KeyCache&,
    ctrl:         kometa_av::VideoWorkerCtrl&,
    rgba_buf:     u8[>..]&,
    epoch:        i64,
    must_deliver: bool,
) {
    let kidx = kometa_av::worker_decode_cache_kidx(s, frm);
    let emitted = emit_worker_frame_rgba(s, frm, telem, kc, ctrl, rgba_buf, epoch, false, must_deliver, kidx);
    kometa_av::worker_record_decoded_state(ctrl, s, emitted);
}

fn worker_exact_seek_preroll(
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    epoch:      i64,
) {
    loop {
        drain_video_cmds(s, ctrl);
        if ctrl.quit || ctrl.has_pending_cmd { return; }
        let vst = mt_step_video_slice(mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, 1, false);
        if vst == kometa_av::AvStatus.VideoFrame {
            worker_emit_decoded_frame(s, frm, telem, kc, ctrl, rgba_buf, epoch, true);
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
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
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
    worker_execute_mp4_plan(
        mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf,
        cmd.epoch, plan,
    );
    drain_video_cmds(s, ctrl);
    return !ctrl.quit && !ctrl.has_pending_cmd;
}

fn worker_handle_exact_seek(
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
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
        mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, ckpt_store, path, io_scratch,
        rgba_buf, cmd, plan,
    ) else {
        return;
    }
    mt_drain_h264(mt, h264_pool, vid);
    if !kometa_av::av_store_seek_mp4_with_ckpt(ckpt_store, s, vid, plan.kidx, plan.target_us) {
        let sst = kometa_av::av_seek_video_us(s, vid, plan.target_us);
        if sst != kometa_av::AvStatus.Ok {
            ctrl.eos = true;
            emit_worker_status_msg(s, ctrl, cmd.epoch, false, true, true);
            return;
        }
    }
    worker_exact_seek_preroll(
        mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf,
        cmd.epoch,
    );
}

fn worker_handle_playback_vst(
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      const kometa_video::FrameTelemetry&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    vst:        kometa_av::AvStatus,
) -> bool {
    if vst == kometa_av::AvStatus.VideoFrame {
        worker_emit_decoded_frame(s, frm, telem, kc, ctrl, rgba_buf, ctrl.epoch, false);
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
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
) {
    for _ in 64 {
        drain_video_cmds(s, ctrl);
        if ctrl.quit || ctrl.has_pending_cmd || !ctrl.playing { return; }
        let vst = mt_step_video_slice(mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, 2, false);
        if worker_handle_playback_vst(s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf, vst) {
            return;
        }
    }
}

fn worker_step_one_frame_iter(
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    epoch:      i64,
) -> bool {
    let vst = mt_step_video_slice(mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, 1, false);
    if vst == kometa_av::AvStatus.VideoFrame {
        worker_emit_decoded_frame(s, frm, telem, kc, ctrl, rgba_buf, epoch, true);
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
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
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
        drain_video_cmds(s, ctrl);
        if ctrl.quit || ctrl.has_pending_cmd { return; }
        if !worker_step_one_frame_iter(
            mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf,
            cmd.epoch,
        ) {
            return;
        }
    }
}

fn worker_dispatch_cmd(
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    ckpt_store: kometa_av::SeekCkptStore&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
    cmd:        kometa_av::VideoCmd,
) {
    if cmd.kind == kometa_av::VideoCmdKind.ScrubPreview {
        worker_handle_scrub_preview(
            mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf, cmd,
        );
    } else if cmd.kind == kometa_av::VideoCmdKind.ExactSeek {
        worker_handle_exact_seek(
            mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, ckpt_store, path, io_scratch,
            rgba_buf, cmd,
        );
    } else if cmd.kind == kometa_av::VideoCmdKind.StepFrame {
        worker_handle_step_frame(
            mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf, cmd,
        );
    }
}

fn worker_run_loop(
    mt:         MtPoolState&,
    av1_pool:   kometa_av1_mt::Av1MtPool&,
    vp9_pool:   kometa_av1_mt::Vp9MtPool&,
    h264_pool:  kometa_av1_mt::H264MtPool&,
    s:          kometa_av::AvSession&,
    vid:        kometa_tv::VideoCodecWork&,
    frm:        kometa_video::VideoFrame&,
    telem:      kometa_video::FrameTelemetry&,
    kc:         kometa_av::KeyCache&,
    ctrl:       kometa_av::VideoWorkerCtrl&,
    ckpt_store: kometa_av::SeekCkptStore&,
    path:       const u8[:],
    io_scratch: u8[>..]&,
    rgba_buf:   u8[>..]&,
) {
    while !ctrl.quit {
        drain_ckpt_store(ckpt_store);
        drain_video_cmds(s, ctrl);
        if ctrl.quit { break; }
        let cmd, has_cmd = kometa_av::worker_take_pending_cmd(ctrl);
        if has_cmd {
            worker_dispatch_cmd(
                mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, ckpt_store, path, io_scratch,
                rgba_buf, cmd,
            );
            continue;
        }
        if !ctrl.playing || ctrl.eos {
            let next_cmd = qget<kometa_av::VideoCmd>();
            drain_telemetry_cmds(s);
            kometa_av::worker_accept_cmd(ctrl, next_cmd);
            continue;
        }
        worker_step_playback_frame(
            mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, path, io_scratch, rgba_buf,
        );
    }
}

fn worker_video_session_run(
    vid:       kometa_tv::VideoCodecWork&,
    frm:       kometa_video::VideoFrame&,
    path:      const u8[:],
    file_size: i64,
) {
    var mt = MtPoolState {};
    mt_pools_init(mt);
    var av1_pool = kometa_av1_mt::Av1MtPool {};
    var vp9_pool = kometa_av1_mt::Vp9MtPool {};
    var h264_pool = kometa_av1_mt::H264MtPool {};
    var s = kometa_av::AvSession { .. };
    var telem = kometa_video::FrameTelemetry { .. };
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
        mt_pools_shutdown(mt, av1_pool, vp9_pool, h264_pool, vid);
        return;
    }
    let info = kometa_av::av_info(s);
    let _ = qput(VideoInitMsg {
        ok:             true,
        info:           info,
        may_have_audio: kometa_av::av_may_have_audio(s),
        video_err:      kometa_video::VideoError.Ok,
        has_video_err:  false,
        webm_info:      if info.container == kometa_av::AvContainer.Webm { s.webm.info } else { kometa_tv::WebmInfo { .. } },
    });
    drain_telemetry_cmds(s);
    worker_run_loop(
        mt, av1_pool, vp9_pool, h264_pool, s, vid, frm, telem, kc, ctrl, ckpt_store, path, io_scratch, rgba_buf,
    );
    mt_pools_shutdown(mt, av1_pool, vp9_pool, h264_pool, vid);
}

// Video decode worker thread: delegates demux to `kometa_av::AvSession` and runs opt-in MT pools (`av1`/`vp9`/`h264`) when telemetry is off.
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

fn pause_media_for_seek(clk: kometa_av::AvClock&, sink: audio::AudioSink&, st: PlayerState&) {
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
    sink:              audio::AudioSink&,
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

fn finish_exact_seek(clk: kometa_av::AvClock&, sink: audio::AudioSink&, st: PlayerState&) {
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
    sink:   audio::AudioSink&,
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

fn toggle_pause(clk: kometa_av::AvClock&, sink: audio::AudioSink&, st: PlayerState&) {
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
    sink:      audio::AudioSink&,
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

fn toggle_mute(clk: kometa_av::AvClock&, sink: audio::AudioSink&, st: PlayerState&) {
    let next_muted = !st.hud_st.muted;
    st.hud_st.muted = next_muted;
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    kometa_av::av_clock_set_muted(clk, next_muted, played);
}

fn set_volume_ratio(clk: kometa_av::AvClock&, sink: audio::AudioSink&, st: PlayerState&, ratio: f32) {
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
    sink:   audio::AudioSink&,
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
    sink:      audio::AudioSink&,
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

fn record_frame_telemetry(st: const PlayerState&, aw: AnalyzerWork&, pts_us: i64, drift_ms: f64) {
    let rec = kometa_av::TelemetryRecord {
        pts_us:       pts_us,
        frame_type:   st.front_codec.frame_type,
        coded_bytes:  st.front_codec.coded_bytes,
        qp_min:       st.front_codec.qp_min,
        qp_avg:       st.front_codec.qp_avg,
        qp_max:       st.front_codec.qp_max,
        intra_blocks: st.front_codec.intra_blocks,
        inter_blocks: st.front_codec.inter_blocks,
        skip_blocks:  st.front_codec.skip_blocks,
        bitrate_kbps: st.front_codec.kbps,
        luma_min:     st.luma_stats.min_ire,
        luma_avg:     st.luma_stats.mean_ire,
        luma_max:     st.luma_stats.max_ire,
        lufs_m:       aw.audio.momentary_lufs,
        lufs_i:       aw.audio.integrated_lufs,
        peak_db:      aw.audio.true_peak_db,
        av_drift_ms:  drift_ms,
    };
    kometa_av::telem_log_push(aw.telem, rec);
}

fn finish_exact_seek_msg(
    clk:  kometa_av::AvClock&,
    sink: audio::AudioSink&,
    st:   PlayerState&,
    aw:   AnalyzerWork&,
    msg:  const VideoFrameMsg&,
) {
    if msg.has_video_err {
        st.video_eos = true;
        st.hud_st.video_error = true;
        st.hud_st.video_err = msg.video_err;
    } else if msg.eos {
        st.video_eos = true;
    } else {
        present_direct_rgba(st, msg);
        record_frame_telemetry(st, aw, msg.pts_us, 0.0);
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
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        AnalyzerWork&,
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
    present_direct_rgba(st, msg);
    record_frame_telemetry(st, aw, msg.pts_us, 0.0);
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
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        AnalyzerWork&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
) {
    for _ in 32 {
        if !poll_one_step_frame_msg(clk, audio_ds, audio_dec, sink, st, aw, ap, path, audio_io) {
            break;
        }
    }
}

fn poll_one_seek_or_preview_msg(
    clk:  kometa_av::AvClock&,
    sink: audio::AudioSink&,
    st:   PlayerState&,
    aw:   AnalyzerWork&,
) -> bool {
    let msg, ok = qpoll<VideoFrameMsg>();
    guard ok else { return false; }
    if msg.is_preview {
        if msg.epoch >= st.min_preview_epoch && !msg.eos && !msg.has_video_err {
            present_direct_rgba(st, msg);
            st.has_pending_frame = false;
        }
        return true;
    }
    if st.seeking_exact && msg.epoch == st.seek_epoch {
        finish_exact_seek_msg(clk, sink, st, aw, msg);
        return false;
    }
    return true;
}

fn drain_seek_or_preview_msgs(
    clk:  kometa_av::AvClock&,
    sink: audio::AudioSink&,
    st:   PlayerState&,
    aw:   AnalyzerWork&,
) {
    for _ in 32 {
        if !poll_one_seek_or_preview_msg(clk, sink, st, aw) { break; }
    }
}

fn poll_one_playback_frame(st: PlayerState&) -> bool {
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
    let back_idx: i32 = if st.front_idx == 0 { 1 } else { 0 };
    guard write_frame_slot(st, back_idx, msg.pixels[..], need) else { return false; }
    st.pending_pts_us = msg.pts_us;
    st.pending_dur_us = msg.dur_us;
    st.pending_w = msg.width;
    st.pending_h = msg.height;
    st.pending_cs = msg.color_space;
    st.pending_codec = codec_snap_from_msg(st.info, msg);
    copy_cells_buf(st.pending_cells, msg.cells[..]);
    st.has_pending_frame = true;
    return false;
}

fn fetch_next_pending_frame(st: PlayerState&) -> bool {
    guard !st.has_pending_frame && !st.video_eos else { return st.has_pending_frame; }
    for _ in 16 {
        let keep_going = poll_one_playback_frame(st);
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

fn swap_pending_cells_to_front(st: PlayerState&) {
    st.front_cs = st.pending_cs;
    st.front_codec = st.pending_codec;
    copy_cells_buf(st.front_cells, st.pending_cells[..]);
}

fn present_pending_frame(st: PlayerState&, clear_pending: bool) {
    if st.pending_w > 0 && st.pending_h > 0 {
        let w64: i64 = st.pending_w;
        let h64: i64 = st.pending_h;
        let need = w64 * h64 * 4;
        let back_idx: i32 = if st.front_idx == 0 { 1 } else { 0 };
        let back_ok = if back_idx == 0 { st.frame_buf0.len >= need } else { st.frame_buf1.len >= need };
        if need > 0 && back_ok {
            st.front_idx = back_idx;
            st.front_w = st.pending_w;
            st.front_h = st.pending_h;
            swap_pending_cells_to_front(st);
            upload_front_texture(st);
        }
        st.pending_w = 0;
        st.pending_h = 0;
    }
    if st.pending_dur_us > 0 { st.last_frame_dur_us = st.pending_dur_us; }
    record_shown_frame_end(st, st.pending_pts_us, st.pending_dur_us);
    if clear_pending { st.has_pending_frame = false; }
}

fn present_pending_frame_telem(
    st:            PlayerState&,
    aw:            AnalyzerWork&,
    media_us:      i64,
    clear_pending: bool,
) {
    let pts_us = st.pending_pts_us;
    let drift_f: f64 = pts_us - media_us;
    let drift_ms = drift_f / 1000.0;
    present_pending_frame(st, clear_pending);
    record_frame_telemetry(st, aw, pts_us, drift_ms);
}

fn pace_and_present_video_async(st: PlayerState&, aw: AnalyzerWork&, media_us: i64) {
    guard !st.hud_st.paused && !st.hud_st.dragging_seek && !st.seeking_exact else { return; }
    if !st.has_pending_frame && !st.video_eos {
        let _ = fetch_next_pending_frame(st);
    }
    guard st.has_pending_frame else { return; }
    for _ in 4 {
        let act = kometa_av::av_clock_decide(media_us, st.pending_pts_us, st.pending_dur_us);
        if act == kometa_av::AvSyncAction.Wait { return; }
        if act == kometa_av::AvSyncAction.Present {
            present_pending_frame_telem(st, aw, media_us, true);
            return;
        }
        st.has_pending_frame = false;
        if !fetch_next_pending_frame(st) {
            present_pending_frame_telem(st, aw, media_us, false);
            return;
        }
    }
    present_pending_frame_telem(st, aw, media_us, true);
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
    sink:       audio::AudioSink&,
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
    sink:   audio::AudioSink&,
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
    sink:      audio::AudioSink&,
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

fn read_clipboard_utf8(out: u8[>..]&) -> bool {
    out.clear();
    var buf: u8[16384] = [0; 16384];
    let n = ktv_shell_clipboard_get(buf[..]);
    if n > 0 && n <= 16384 {
        out.append(buf[0..n]);
        return true;
    }
    return raven::clipboard_get(out);
}

fn push_clipboard_lines_to_playlist(pl: kometa_av::MediaPlaylist&, raw: const u8[:]) -> i64 {
    var pos:       i64     = 0;
    var line:      u8[>..] = [];
    var norm:      u8[>..] = [];
    var first_idx: i64     = -1;
    var added:     i64     = 0;
    while kometa_av::playlist_extract_next_path_line(raw, pos, line) {
        if kometa_av::playlist_normalize_clipboard_path(line[..], norm) && file_exists(norm[..]) {
            if added == 0 {
                select_or_push_playlist_path(pl, norm[..]);
                first_idx = pl.cur_idx;
            } else {
                let _ = kometa_av::playlist_push(pl, norm[..]);
            }
            added += 1;
        }
    }
    if first_idx >= 0 {
        pl.cur_idx = first_idx;
    }
    return added;
}

fn consume_dropped_files(
    pl:     kometa_av::MediaPlaylist&,
    hud_st: kometa_tv_ui::HudState&,
    now_us: i64,
) -> bool {
    var buf:       u8[4096] = [0; 4096];
    var norm:      u8[>..]  = [];
    var first_idx: i64      = -1;
    var added:     i64      = 0;
    var saw_any = false;
    for _ in 64 {
        let n = ktv_shell_pop_drop(buf[..]);
        if n <= 0 || n > 4096 { break; }
        saw_any = true;
        if kometa_av::playlist_normalize_clipboard_path(buf[0..n], norm) && file_exists(norm[..]) {
            if added == 0 {
                select_or_push_playlist_path(pl, norm[..]);
                first_idx = pl.cur_idx;
            } else {
                let _ = kometa_av::playlist_push(pl, norm[..]);
            }
            added += 1;
        }
    }
    if added > 0 && first_idx >= 0 {
        pl.cur_idx = first_idx;
        return true;
    }
    if saw_any {
        kometa_tv_ui::hud_set_osd(hud_st, "Unsupported or missing dropped path", now_us);
    }
    return false;
}

fn handle_clipboard_paste(pl: kometa_av::MediaPlaylist&, st: PlayerState&, now_us: i64) {
    var raw: u8[>..] = [];
    guard read_clipboard_utf8(raw) && raw.len > 0 else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Clipboard empty", now_us);
        return;
    }
    guard push_clipboard_lines_to_playlist(pl, raw[..]) > 0 else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "No valid file path in clipboard", now_us);
        return;
    }
    st.pending_track_switch = true;
    st.running = false;
}

fn seek_and_osd(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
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
    sink:      audio::AudioSink&,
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
    if key == (raven::R_KEY_J as! u32) && (mods & (raven::MOD_SHIFT | raven::MOD_CTRL | raven::MOD_ALT)) == 0 {
        seek_and_osd(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, st.hud_st.pos_us - PLAYER_SEEK_MED_US, now_us);
        return true;
    }
    if key == (raven::R_KEY_L as! u32) && (mods & (raven::MOD_SHIFT | raven::MOD_CTRL | raven::MOD_ALT)) == 0 {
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
    sink:      audio::AudioSink&,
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
    sink:      audio::AudioSink&,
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
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    key:       u32,
    now_us:    i64,
) -> bool {
    if key == raven::KEY_ESCAPE {
        if st.hud_st.show_help {
            st.hud_st.show_help = false;
            return true;
        }
        st.running = false;
        return true;
    }
    if key == (raven::R_KEY_Q as! u32) {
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

fn close_file_picker(picker: FilePickerState&) {
    if picker.win_id != raven::R_INVALID_ID && raven::Rwindow_is_valid(picker.win_id) != 0 {
        raven::Rwindow_destroy(picker.win_id);
    }
    picker.open = false;
    picker.win_id = raven::R_INVALID_ID;
    picker.browser = raven::R_INVALID_ID;
}

fn ensure_picker_actions(picker: FilePickerState&) {
    if picker.actions_bound { return; }
    let _ = raven::action_bind("kometa_open_accept");
    let _ = raven::action_bind("kometa_open_cancel");
    picker.actions_bound = true;
}

fn build_picker_footer(vbox: u32) {
    let hbox = raven::Rwidget_create(raven::R_WIDGET_HBOX);
    guard hbox != raven::R_INVALID_ID else { return; }
    raven::Rpanel_set_spacing(hbox, 8.0);
    let sp = raven::Rwidget_create(raven::R_WIDGET_SPACER);
    if sp != raven::R_INVALID_ID {
        let _ = raven::Rwidget_add_child(hbox, sp);
        raven::Rslot_set_fill(sp, 1.0);
    }
    let btn_cancel = raven::Rbutton_create("Cancel");
    if btn_cancel != raven::R_INVALID_ID {
        raven::Rwidget_set_action(btn_cancel, "kometa_open_cancel");
        let _ = raven::Rwidget_add_child(hbox, btn_cancel);
    }
    let btn_open = raven::Rbutton_create("Open");
    if btn_open != raven::R_INVALID_ID {
        raven::Rbutton_set_style(btn_open, raven::R_BUTTON_PRIMARY);
        raven::Rwidget_set_action(btn_open, "kometa_open_accept");
        let _ = raven::Rwidget_add_child(hbox, btn_open);
    }
    let _ = raven::Rwidget_add_child(vbox, hbox);
    raven::Rslot_set_padding(hbox, 0.0, 0.0, 8.0, 8.0);
}

fn open_file_picker(win: raven::GfxWindow, picker: FilePickerState&, cur_path: const u8[:]) {
    if picker.open && picker.win_id != raven::R_INVALID_ID && raven::Rwindow_is_valid(picker.win_id) != 0 {
        raven::Rwindow_focus(picker.win_id);
        return;
    }
    ensure_picker_actions(picker);
    let fb = raven::Rfile_browser_create();
    guard fb != raven::R_INVALID_ID else { return; }
    raven::Rfile_browser_set_mode(fb, raven::R_FILE_BROWSER_OPEN);
    raven::Rfile_browser_set_multiple(fb, 0);
    raven::Rfile_browser_set_controls_visible(fb, 0);
    raven::Rwidget_set_action(fb, "kometa_open_accept");
    var dir: u8[>..] = [];
    if cur_path.len > 0 && kometa_av::playlist_parent_dir(cur_path, dir) && dir.len > 0 {
        let _ = raven::Rfile_browser_set_directory(fb, dir[..]);
    }
    let vbox = raven::Rwidget_create(raven::R_WIDGET_VBOX);
    guard vbox != raven::R_INVALID_ID else {
        raven::Rwidget_destroy(fb);
        return;
    }
    raven::Rpanel_set_spacing(vbox, 8.0);
    let _ = raven::Rwidget_add_child(vbox, fb);
    raven::Rslot_set_fill(fb, 1.0);
    raven::Rslot_set_padding(fb, 8.0, 8.0, 8.0, 0.0);
    build_picker_footer(vbox);

    let dlg_win = raven::Rwindow_create("Open Media", 760, 500, raven::R_WINDOW_DEFAULT as u32);
    guard dlg_win != raven::R_INVALID_ID else {
        raven::Rwidget_destroy(vbox);
        return;
    }
    let _ = raven::Rwindow_set_owner(dlg_win, raven::window_raw_id(win));
    raven::Rwindow_set_content(dlg_win, vbox);
    raven::Rwindow_center(dlg_win);
    picker.open = true;
    picker.win_id = dlg_win;
    picker.browser = fb;
}

fn try_read_picker_selection(picker: const FilePickerState&, out: u8[>..]&) -> bool {
    out.clear();
    guard picker.browser != raven::R_INVALID_ID else { return false; }
    let cnt = raven::Rfile_browser_get_selection_count(picker.browser);
    guard cnt > 0 else { return false; }
    var sel_buf: u8[4096] = [0; 4096];
    let n = raven::Rfile_browser_get_selection(picker.browser, 0, sel_buf[..]);
    guard n > 0 && n <= 4096 else { return false; }
    let chosen = sel_buf[0..n];
    guard file_exists(chosen) else { return false; }
    out.append(chosen);
    return true;
}

fn poll_file_picker_action(picker: FilePickerState&, chosen_out: u8[>..]&) -> bool {
    chosen_out.clear();
    guard picker.open else { return false; }
    if picker.win_id == raven::R_INVALID_ID || raven::Rwindow_is_valid(picker.win_id) == 0 {
        picker.open = false;
        picker.win_id = raven::R_INVALID_ID;
        picker.browser = raven::R_INVALID_ID;
        return false;
    }
    var sender:  u32    = raven::R_INVALID_ID;
    var act_buf: u8[64] = [0; 64];
    for _ in 16 {
        let alen, ok = raven::poll_action(sender, act_buf[..]);
        if !ok { break; }
        guard alen >= 0 && alen <= 64 else { continue; }
        let act = act_buf[0..alen];
        if act == "kometa_open_cancel" {
            close_file_picker(picker);
            return false;
        }
        if act == "kometa_open_accept" && try_read_picker_selection(picker, chosen_out) {
            close_file_picker(picker);
            return true;
        }
    }
    return false;
}

fn zoom_mode_code(zm: kometa_av::VideoZoomMode) -> i32 {
    match zm {
        Fit => { return 0; },
        Fill => { return 1; },
        OneToOne => { return 2; },
    }
}

fn zoom_mode_osd_label(zm: kometa_av::VideoZoomMode) -> const u8[:] {
    match zm {
        Fit => { return "Zoom: Fit"; },
        Fill => { return "Zoom: Fill"; },
        OneToOne => { return "Zoom: 1:1"; },
    }
}

fn toggle_topmost(win: raven::GfxWindow, prefs: PlayerPrefs&, hud_st: kometa_tv_ui::HudState&, now_us: i64) {
    let next = !hud_st.topmost;
    hud_st.topmost = next;
    prefs.topmost = next;
    let _ = raven::Rwindow_set_topmost(raven::window_raw_id(win), if next { 1 } else { 0 });
    kometa_tv_ui::hud_set_osd(hud_st, if next { "Always on top: On" } else { "Always on top: Off" }, now_us);
}

fn cycle_ab_loop(st: PlayerState&, now_us: i64) {
    kometa_av::ab_loop_cycle(st.ab_loop, st.hud_st.pos_us);
    st.hud_st.ab_a_us = st.ab_loop.a_us;
    st.hud_st.ab_b_us = st.ab_loop.b_us;
    let msg = if st.ab_loop.active {
        "A-B Loop: On"
    } else if st.ab_loop.a_us >= 0 {
        "A set"
    } else {
        "A-B Loop: Off"
    };
    kometa_tv_ui::hud_set_osd(st.hud_st, msg, now_us);
}

fn rotate_video_90(st: PlayerState&, now_us: i64) {
    kometa_av::view_rotate_90(st.view_tf);
    st.hud_st.rotation_deg = st.view_tf.rotation_deg;
    upload_front_texture(st);
    let msg = str("Rotation: ", st.view_tf.rotation_deg, "deg");
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn cycle_zoom_mode(st: PlayerState&, now_us: i64) {
    kometa_av::view_cycle_zoom(st.view_tf);
    st.hud_st.zoom_mode = zoom_mode_code(st.view_tf.zoom_mode);
    kometa_tv_ui::hud_set_osd(st.hud_st, zoom_mode_osd_label(st.view_tf.zoom_mode), now_us);
}

fn sub_sort_track_cues(cues: kometa_av::SubCue[>..]&) {
    let n = cues.len;
    guard n > 1 else { return; }
    for i in 1..n {
        let key = cues[i];
        var j = i;
        loop {
            if j <= 0 || j >= n { break; }
            let prev = cues[j - 1];
            if prev.start_us <= key.start_us { break; }
            cues[j] = prev;
            j -= 1;
        }
        cues[j] = key;
    }
}

fn load_embedded_webm_sub_track(
    st:        const PlayerState&,
    path:      const u8[:],
    track_num: u64,
    tr:        kometa_av::SubtitleTrack&,
) -> bool {
    kometa_av::sub_clear(tr);
    guard st.file_size > 0 && st.file_size <= 268_435_456 else { return false; }
    var raw: u8[>..] = [];
    guard read_file(path, raw) && raw.len > 0 else { return false; }
    var webm_cues: kometa_tv::WebmSubCue[>..] = [];
    guard kometa_tv::webm_extract_sub_cues(st.webm_info, raw[..], track_num, webm_cues, tr.text_pool) else {
        kometa_av::sub_clear(tr);
        return false;
    }
    for i in webm_cues.len {
        let c .= webm_cues[i];
        tr.cues.push(kometa_av::SubCue {
            start_us: c.start_us,
            end_us:   c.end_us,
            text_off: c.text_off,
            text_len: c.text_len,
        });
    }
    sub_sort_track_cues(tr.cues);
    tr.loaded = tr.cues.len > 0;
    return tr.loaded;
}

fn format_webm_sub_osd(tr: const kometa_tv::WebmSubTrackInfo&, out: u8[>..]&) {
    out.clear();
    out.append("Subtitles: ");
    let name = kometa_tv::webm_sub_name(tr);
    let lang = kometa_tv::webm_sub_lang(tr);
    if name.len > 0 && lang.len > 0 {
        out.append(str(name, " (", lang, ")"));
    } else if name.len > 0 {
        out.append(name);
    } else if lang.len > 0 {
        out.append(lang);
    } else {
        out.append(str("Track #", tr.track_number));
    }
}

fn load_embedded_mp4_sub_track(
    st:       const PlayerState&,
    path:     const u8[:],
    track_id: u32,
    tr:       kometa_av::SubtitleTrack&,
) -> bool {
    kometa_av::sub_clear(tr);
    guard st.file_size > 0 && st.file_size <= 268_435_456 else { return false; }
    var raw: u8[>..] = [];
    guard read_file(path, raw) && raw.len > 0 else { return false; }
    var cues: kometa_tv::WebmSubCue[>..] = [];
    guard kometa_tv::mp4_extract_sub_cues(raw[..], track_id, cues, tr.text_pool) else {
        kometa_av::sub_clear(tr);
        return false;
    }
    for i in cues.len {
        let c .= cues[i];
        tr.cues.push(kometa_av::SubCue {
            start_us: c.start_us,
            end_us:   c.end_us,
            text_off: c.text_off,
            text_len: c.text_len,
        });
    }
    sub_sort_track_cues(tr.cues);
    tr.loaded = tr.cues.len > 0;
    return tr.loaded;
}

fn format_mp4_sub_osd(tr: const kometa_tv::Mp4SubTrackInfo&, out: u8[>..]&) {
    out.clear();
    out.append("Subtitles: ");
    if tr.lang_len > 0 && tr.lang_len <= 16 {
        out.append(tr.lang[0..tr.lang_len]);
    } else {
        out.append(str("Track #", tr.track_id));
    }
}

fn load_emb_sub_by_slot(
    st:      const PlayerState&,
    path:    const u8[:],
    emb_pos: i32,
    tr:      kometa_av::SubtitleTrack&,
    osd:     u8[>..]&,
) -> bool {
    if st.info.container == kometa_av::AvContainer.Mp4 {
        let pos: i64 = emb_pos;
        guard pos >= 0 && pos < st.mp4_sub_tracks.len else { return false; }
        let mtr = st.mp4_sub_tracks[pos];
        let _ = load_embedded_mp4_sub_track(st, path, mtr.track_id, tr);
        format_mp4_sub_osd(mtr, osd);
        return true;
    }
    guard emb_pos >= 0 && emb_pos < 8 else { return false; }
    let raw_idx = st.sub_emb_indices[emb_pos];
    guard raw_idx >= 0 && raw_idx < 8 else { return false; }
    let wtr = st.webm_info.sub_tracks[raw_idx];
    let _ = load_embedded_webm_sub_track(st, path, wtr.track_number, tr);
    format_webm_sub_osd(wtr, osd);
    return true;
}

fn cycle_subtitle_source(
    st:     PlayerState&,
    path:   const u8[:],
    tr:     kometa_av::SubtitleTrack&,
    now_us: i64,
) {
    let ext_cnt: i32 = if st.sub_has_ext { 1 } else { 0 };
    let total:   i32 = ext_cnt + st.sub_emb_count;
    guard total > 0 else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "No subtitle tracks", now_us);
        return;
    }
    st.sub_source_idx = (st.sub_source_idx + 1) % total;
    st.hud_st.sub_enabled = true;
    if st.sub_has_ext && st.sub_source_idx == 0 {
        let ext = if st.sub_ext_is_vtt { ".vtt" } else { ".srt" };
        kometa_av::sub_clear(tr);
        st.hud_st.sub_loaded = try_load_sidecar_ext(path, ext, tr);
        let msg = if st.sub_ext_is_vtt { "Subtitles: External (.vtt)" } else { "Subtitles: External (.srt)" };
        kometa_tv_ui::hud_set_osd(st.hud_st, msg, now_us);
        return;
    }
    let emb_pos = st.sub_source_idx - ext_cnt;
    guard emb_pos >= 0 && emb_pos < st.sub_emb_count else { return; }
    var osd: u8[>..] = [];
    guard load_emb_sub_by_slot(st, path, emb_pos, tr, osd) else { return; }
    st.hud_st.sub_loaded = tr.loaded;
    kometa_tv_ui::hud_set_osd(st.hud_st, osd[..], now_us);
}

fn current_chapter_idx(st: const PlayerState&) -> i64 {
    var cur: i64 = 0;
    for i in st.chapters.len {
        if st.chapters[i].start_us <= st.hud_st.pos_us { cur = i; }
    }
    return cur;
}

fn jump_chapter(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    dir:       i32,
    now_us:    i64,
) {
    let n = st.chapters.len;
    guard n > 0 else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "No chapters", now_us);
        return;
    }
    let cur = current_chapter_idx(st);
    var tgt = cur;
    if dir < 0 {
        if st.hud_st.pos_us - st.chapters[cur].start_us > 3_000_000 {
            tgt = cur;
        } else {
            tgt = if cur > 0 { cur - 1 } else { 0 };
        }
    } else if cur + 1 < n {
        tgt = cur + 1;
    } else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Last chapter", now_us);
        return;
    }
    let ch = st.chapters[tgt];
    let clamped = kometa_av::clamp_seek_target(st.info.duration_us, ch.start_us);
    start_exact_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, clamped, false);
    let title = kometa_tv::chapter_title(ch);
    let msg = if title.len > 0 {
        str("Ch ", tgt + 1, "/", n, ": ", title)
    } else {
        str("Chapter ", tgt + 1, "/", n)
    };
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn format_audio_track_osd(st: const PlayerState&, idx: i32, out: u8[>..]&) {
    out.clear();
    out.append(str("Audio ", idx + 1, "/", st.audio_track_count, ": "));
    if st.info.container == kometa_av::AvContainer.Webm && idx >= 0 && idx < 8 {
        let tr = st.webm_info.audio_tracks[idx];
        let lang = kometa_tv::ebml_trim_nul(tr.lang[0..tr.lang_len]);
        let name = kometa_tv::ebml_trim_nul(tr.name[0..tr.name_len]);
        if name.len > 0 { out.append(name); } else if lang.len > 0 { out.append(lang); }
        else { out.append(str("Track #", tr.track_number)); }
        return;
    }
    let p: i64 = idx;
    if p >= 0 && p < st.mp4_audio_tracks.len {
        let tr = st.mp4_audio_tracks[p];
        if tr.lang_len > 0 && tr.lang_len <= 16 { out.append(tr.lang[0..tr.lang_len]); }
        else { out.append(str("Track #", tr.track_id)); }
    }
}

fn sync_clock_after_audio_switch(
    clk: kometa_av::AvClock&,
    st:  PlayerState&,
    pos: i64,
) {
    kometa_av::av_clock_init(clk, st.info.has_audio, st.info.sample_rate);
    if st.hud_st.speed_milli != kometa_av::AV_SPEED_DEFAULT_MILLI {
        kometa_av::av_clock_set_speed(clk, st.hud_st.speed_milli, 0);
    }
    if st.hud_st.muted {
        kometa_av::av_clock_set_muted(clk, true, 0);
    }
    if st.hud_st.paused {
        kometa_av::av_clock_set_paused(clk, true, 0);
    }
    kometa_av::av_clock_on_audio_seek(clk, pos, 0);
}

fn open_alt_audio_idx(
    st:        PlayerState&,
    audio_dec: kometa_codec::AudioDecoder&,
    path:      const u8[:],
    idx:       i32,
) -> bool {
    guard st.file_size > 0 && st.file_size <= 268_435_456 else { return false; }
    st.alt_audio_src.clear();
    guard read_file(path, st.alt_audio_src) && st.alt_audio_src.len > 0 else { return false; }
    if st.info.container == kometa_av::AvContainer.Webm && idx >= 0 && idx < 8 {
        return kometa_av::alt_audio_open_webm(st.alt_audio, audio_dec, st.alt_audio_src[..], st.webm_info.audio_tracks[idx]);
    }
    let p: i64 = idx;
    if st.info.container == kometa_av::AvContainer.Mp4 && p >= 0 && p < st.mp4_audio_tracks.len {
        return kometa_av::alt_audio_open_mp4(st.alt_audio, audio_dec, st.alt_audio_src[..], st.mp4_audio_tracks[p]);
    }
    return false;
}

fn cycle_audio_track(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    now_us:    i64,
) {
    guard st.audio_track_count > 1 else {
        let msg = if st.info.has_audio { "Single audio track" } else { "No audio tracks" };
        kometa_tv_ui::hud_set_osd(st.hud_st, msg, now_us);
        return;
    }
    let next_idx = (st.audio_track_idx + 1) % st.audio_track_count;
    let cur_pos = st.hud_st.pos_us;
    if st.audio_open {
        sink.close();
        st.audio_open = false;
    }
    audio_pipe_reset(ap);
    st.audio_reset_pending = true;
    if next_idx == 0 {
        kometa_av::alt_audio_close(st.alt_audio);
        st.alt_audio_src.clear();
        probe_audio_on_main(audio_ds, audio_dec, st, path, audio_io);
    } else if open_alt_audio_idx(st, audio_dec, path, next_idx) {
        st.info.has_audio = true;
        st.info.sample_rate = st.alt_audio.sample_rate;
        st.info.channels = st.alt_audio.channels;
        st.audio_eos = false;
    } else {
        kometa_tv_ui::hud_set_osd(st.hud_st, "Audio track unsupported", now_us);
        return;
    }
    st.audio_track_idx = next_idx;
    st.hud_st.has_audio = st.info.has_audio;
    open_audio_sink_only(clk, sink, st, ap);
    sync_clock_after_audio_switch(clk, st, cur_pos);
    seek_audio_main(audio_ds, audio_dec, st, ap, path, audio_io, cur_pos);
    var osd: u8[>..] = [];
    format_audio_track_osd(st, next_idx, osd);
    kometa_tv_ui::hud_set_osd(st.hud_st, osd[..], now_us);
}

fn handle_hotkey_export_telem(
    st:     PlayerState&,
    aw:     const AnalyzerWork&,
    path:   const u8[:],
    key:    u32,
    mods:   u32,
    now_us: i64,
) -> bool {
    guard key == (raven::R_KEY_E as! u32) && (mods & raven::MOD_CTRL) != 0 else { return false; }
    guard (mods & raven::MOD_ALT) == 0 else { return false; }
    let as_json = (mods & raven::MOD_SHIFT) != 0;
    export_telemetry_file(st, aw.telem, path, as_json, now_us);
    return true;
}

fn handle_hotkey_mod_wave1(
    win:    raven::GfxWindow,
    picker: FilePickerState&,
    st:     PlayerState&,
    aw:     const AnalyzerWork&,
    pl:     kometa_av::MediaPlaylist&,
    path:   const u8[:],
    key:    u32,
    mods:   u32,
    now_us: i64,
) -> bool {
    if handle_hotkey_export_telem(st, aw, path, key, mods, now_us) {
        return true;
    }
    if key == (raven::R_KEY_O as! u32) && (mods & raven::MOD_CTRL) != 0 {
        open_file_picker(win, picker, path);
        return true;
    }
    if key == (raven::R_KEY_V as! u32) && (mods & raven::MOD_CTRL) != 0 {
        handle_clipboard_paste(pl, st, now_us);
        return true;
    }
    if key == (raven::R_KEY_C as! u32) && (mods & raven::MOD_CTRL) != 0 {
        copy_frame_to_clipboard(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_R as! u32) && (mods & raven::MOD_ALT) != 0 {
        rotate_video_90(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_L as! u32) && (mods & raven::MOD_SHIFT) != 0 {
        cycle_ab_loop(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_S as! u32) && (mods & raven::MOD_SHIFT) != 0 {
        take_screenshot(st, path, now_us);
        return true;
    }
    return false;
}

fn handle_hotkey_wave1(
    win:    raven::GfxWindow,
    prefs:  PlayerPrefs&,
    picker: FilePickerState&,
    st:     PlayerState&,
    aw:     const AnalyzerWork&,
    pl:     kometa_av::MediaPlaylist&,
    sub_tr: kometa_av::SubtitleTrack&,
    path:   const u8[:],
    key:    u32,
    mods:   u32,
    now_us: i64,
) -> bool {
    if handle_hotkey_mod_wave1(win, picker, st, aw, pl, path, key, mods, now_us) {
        return true;
    }
    if (mods & (raven::MOD_CTRL | raven::MOD_ALT)) != 0 { return false; }
    if key == (raven::R_KEY_T as! u32) {
        toggle_topmost(win, prefs, st.hud_st, now_us);
        return true;
    }
    if key == (raven::R_KEY_Z as! u32) {
        cycle_zoom_mode(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_C as! u32) {
        cycle_subtitle_source(st, path, sub_tr, now_us);
        return true;
    }
    return false;
}

fn sync_telemetry_cmd(st: const PlayerState&) {
    let want = st.hud_st.analyzer_open || st.hud_st.overlay_mode != 0;
    let _ = qput(TelemetryCmd { enabled: want });
}

fn toggle_analyzer_dock(st: PlayerState&, now_us: i64) {
    st.hud_st.analyzer_open = !st.hud_st.analyzer_open;
    sync_telemetry_cmd(st);
    if st.hud_st.analyzer_open {
        refresh_analyzer_scopes(st);
    }
    kometa_tv_ui::hud_set_osd(st.hud_st, if st.hud_st.analyzer_open { "Analyzer: On" } else { "Analyzer: Off" }, now_us);
}

fn cycle_bitstream_overlay(st: PlayerState&, now_us: i64) {
    let cur = kometa_tv_ui::scopes_overlay_from_i32(st.hud_st.overlay_mode);
    let next = kometa_tv_ui::scopes_cycle_overlay(cur);
    st.hud_st.overlay_mode = kometa_tv_ui::scopes_overlay_to_i32(next);
    sync_telemetry_cmd(st);
    let msg = str("Overlay: ", kometa_tv_ui::scopes_overlay_label(next));
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn cycle_channel_inspector(st: PlayerState&, now_us: i64) {
    let cur = kometa_tv_ui::scopes_channel_from_i32(st.hud_st.channel_mode);
    let next = kometa_tv_ui::scopes_cycle_channel(cur);
    st.hud_st.channel_mode = kometa_tv_ui::scopes_channel_to_i32(next);
    upload_front_texture(st);
    let msg = str("Channel: ", kometa_tv_ui::scopes_channel_label(next));
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn cycle_scope_dock_view(st: PlayerState&, now_us: i64) {
    let cur = kometa_tv_ui::scopes_dock_from_i32(st.hud_st.scope_mode);
    let next = kometa_tv_ui::scopes_cycle_dock_mode(cur);
    st.hud_st.scope_mode = kometa_tv_ui::scopes_dock_to_i32(next);
    if st.hud_st.analyzer_open {
        refresh_analyzer_scopes(st);
    }
    let msg = str("Scope: ", kometa_tv_ui::scopes_dock_mode_label(next));
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn set_scope_dock_mode(st: PlayerState&, mode_code: i32, now_us: i64) {
    let next = kometa_tv_ui::scopes_dock_from_i32(mode_code);
    st.hud_st.scope_mode = kometa_tv_ui::scopes_dock_to_i32(next);
    if st.hud_st.analyzer_open {
        refresh_analyzer_scopes(st);
    }
    let msg = str("Scope: ", kometa_tv_ui::scopes_dock_mode_label(next));
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn set_bitstream_overlay_mode(st: PlayerState&, mode_code: i32, now_us: i64) {
    let next = kometa_tv_ui::scopes_overlay_from_i32(mode_code);
    st.hud_st.overlay_mode = kometa_tv_ui::scopes_overlay_to_i32(next);
    sync_telemetry_cmd(st);
    let msg = str("Overlay: ", kometa_tv_ui::scopes_overlay_label(next));
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn set_channel_inspector_mode(st: PlayerState&, mode_code: i32, now_us: i64) {
    let next = kometa_tv_ui::scopes_channel_from_i32(mode_code);
    st.hud_st.channel_mode = kometa_tv_ui::scopes_channel_to_i32(next);
    upload_front_texture(st);
    let msg = str("Channel: ", kometa_tv_ui::scopes_channel_label(next));
    kometa_tv_ui::hud_set_osd(st.hud_st, msg[..], now_us);
}

fn handle_hotkey_analyzer(st: PlayerState&, key: u32, now_us: i64) -> bool {
    if key == (raven::R_KEY_F2 as! u32) {
        toggle_analyzer_dock(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_F3 as! u32) {
        cycle_bitstream_overlay(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_F4 as! u32) {
        cycle_channel_inspector(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_F5 as! u32) {
        cycle_scope_dock_view(st, now_us);
        return true;
    }
    return false;
}

fn handle_hotkey_view_toggles(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    key:       u32,
    mods:      u32,
    now_us:    i64,
) -> bool {
    let no_mod = (mods & (raven::MOD_CTRL | raven::MOD_ALT | raven::MOD_SHIFT)) == 0;
    if no_mod && handle_hotkey_analyzer(st, key, now_us) {
        return true;
    }
    if key == (raven::R_KEY_R as! u32) && no_mod {
        toggle_loop_mode(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us);
        return true;
    }
    if key == (raven::R_KEY_F12 as! u32) {
        take_screenshot(st, path, now_us);
        return true;
    }
    if (key == (raven::R_KEY_V as! u32) || key == (raven::R_KEY_S as! u32)) && no_mod {
        toggle_sub_mode(st, now_us);
        return true;
    }
    if key == (raven::R_KEY_I as! u32) && no_mod {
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
    prefs:     PlayerPrefs&,
    picker:    FilePickerState&,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        const AnalyzerWork&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    sub_tr:    kometa_av::SubtitleTrack&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    key:       u32,
    mods:      u32,
    now_us:    i64,
) {
    if handle_hotkey_wave1(win, prefs, picker, st, aw, pl, sub_tr, path, key, mods, now_us) {
        return;
    }
    if handle_hotkey_play_window(win, clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, key, now_us) {
        return;
    }
    if handle_hotkey_view_toggles(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, key, mods, now_us) {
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
    } else if key == (raven::R_KEY_PAGE_UP as! u32) {
        jump_chapter(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, -1, now_us);
    } else if key == (raven::R_KEY_PAGE_DOWN as! u32) {
        jump_chapter(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, 1, now_us);
    } else if key == (raven::R_KEY_A as! u32) && (mods & (raven::MOD_CTRL | raven::MOD_ALT | raven::MOD_SHIFT)) == 0 {
        cycle_audio_track(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us);
    }
}

fn handle_mouse_wheel(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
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
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    act:       kometa_tv_ui::HudHitAction,
    now_us:    i64,
) {
    match act {
        StepBackward => { trigger_step_backward(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us); },
        StepForward => { trigger_step_forward(clk, sink, st, now_us); },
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
        ToggleAnalyzer => {
            toggle_analyzer_dock(st, now_us);
        },
        ToggleTimeMode => {
            st.hud_st.show_remaining = !st.hud_st.show_remaining;
        },
        _ => {},
    }
}

fn handle_dock_or_help_click(
    lay:    const kometa_tv_ui::HudLayout&,
    st:     PlayerState&,
    aw:     const AnalyzerWork&,
    path:   const u8[:],
    vis:    bool,
    px:     f32,
    py:     f32,
    now_us: i64,
) -> bool {
    if kometa_tv_ui::hud_help_close_hit(st.hud_st, px, py) {
        st.hud_st.show_help = false;
        return true;
    }
    guard st.hud_st.analyzer_open else { return false; }
    let dlay = kometa_tv_ui::scopes_compute_dock_layout(st.hud_st.win_w, st.hud_st.win_h, lay, vis);
    let sact = kometa_tv_ui::scopes_hit_test(dlay, px, py);
    match sact {
        None => { return false; },
        CloseDock => { toggle_analyzer_dock(st, now_us); return true; },
        ExportTelemetry => { export_telemetry_file(st, aw.telem, path, false, now_us); return true; },
        CycleScopeMode => { cycle_scope_dock_view(st, now_us); return true; },
        SetScopeWave => { set_scope_dock_mode(st, 0, now_us); return true; },
        SetScopeParade => { set_scope_dock_mode(st, 1, now_us); return true; },
        SetScopeVec => { set_scope_dock_mode(st, 2, now_us); return true; },
        SetScopeAll => { set_scope_dock_mode(st, 3, now_us); return true; },
        SetOverlayOff => { set_bitstream_overlay_mode(st, 0, now_us); return true; },
        SetOverlayMv => { set_bitstream_overlay_mode(st, 1, now_us); return true; },
        SetOverlayQp => { set_bitstream_overlay_mode(st, 2, now_us); return true; },
        SetOverlayBlk => { set_bitstream_overlay_mode(st, 3, now_us); return true; },
        SetChanNormal => { set_channel_inspector_mode(st, 0, now_us); return true; },
        SetChanY => { set_channel_inspector_mode(st, 1, now_us); return true; },
        SetChanCb => { set_channel_inspector_mode(st, 2, now_us); return true; },
        SetChanCr => { set_channel_inspector_mode(st, 3, now_us); return true; },
        SetChanFc => { set_channel_inspector_mode(st, 4, now_us); return true; },
    }
}

fn handle_mouse_down(
    win:       raven::GfxWindow,
    picker:    FilePickerState&,
    lay:       const kometa_tv_ui::HudLayout&,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        const AnalyzerWork&,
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
    if handle_dock_or_help_click(lay, st, aw, path, vis, px, py, now_us) { return; }
    let act, ratio = kometa_tv_ui::hud_hit_test(lay, vis, px, py);
    match act {
        OpenFile => { open_file_picker(win, picker, path); },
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
    sink: audio::AudioSink&,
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
    sink:      audio::AudioSink&,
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
    picker:    FilePickerState&,
    lay:       const kometa_tv_ui::HudLayout&,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        const AnalyzerWork&,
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
            win, picker, lay, clk, audio_ds, audio_dec, sink, st, aw, ap, pl, path, audio_io,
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
    prefs:     PlayerPrefs&,
    picker:    FilePickerState&,
    lay:       const kometa_tv_ui::HudLayout&,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        const AnalyzerWork&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    sub_tr:    kometa_av::SubtitleTrack&,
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
                win, prefs, picker, clk, audio_ds, audio_dec, sink, st, aw, ap, pl, sub_tr, path, audio_io,
                ev.key_or_button, ev.modifiers, now_us,
            );
        } else {
            dispatch_mouse_event(win, picker, lay, clk, audio_ds, audio_dec, sink, st, aw, ap, pl, path, audio_io, ev, now_us);
        }
    }
}

fn open_audio_sink_only(
    clk:  kometa_av::AvClock&,
    sink: audio::AudioSink&,
    st:   PlayerState&,
    ap:   AudioPipe&,
) {
    guard st.info.has_audio && st.info.sample_rate > 0 else { return; }
    let out_ch: u8 = if st.info.channels == 1 || st.info.channels == 2 {
        2
    } else if st.info.channels > 0 {
        st.info.channels
    } else {
        2
    };
    let cfg = audio::AudioOutputConfig {
        sample_rate:   st.info.sample_rate,
        channels:      out_ch,
        buffer_frames: PLAYER_AUDIO_BUF_FRAMES,
        backend:       audio::AudioBackend.Auto,
    };
    var opened, ok = audio::audio_open(cfg);
    if !ok {
        st.hud_st.has_audio = false;
        st.audio_eos = true;
        ap.ts_ready = false;
        kometa_av::av_clock_init(clk, false, 0);
        return;
    }
    sink = opened;
    st.audio_open = true;
    audio_pipe_init(ap, st.info.sample_rate, st.info.channels, st.hud_st.speed_milli);
}

fn open_audio_for_session(
    clk:     kometa_av::AvClock&,
    sink:    audio::AudioSink&,
    st:      PlayerState&,
    ap:      AudioPipe&,
    pcm_buf: f32[>..]&,
) {
    open_audio_sink_only(clk, sink, st, ap);
    if st.audio_open {
        pcm_buf.resize(kometa_codec::AUDIO_DECODE_CHUNK_MIN_F32, 0.0);
    }
}

fn is_interactive_hit(act: kometa_tv_ui::HudHitAction) -> bool {
    match act {
        OpenFile => { return true; },
        TogglePlay => { return true; },
        StepBackward => { return true; },
        StepForward => { return true; },
        PrevTrack => { return true; },
        NextTrack => { return true; },
        SeekRatio => { return true; },
        ToggleMute => { return true; },
        VolumeRatio => { return true; },
        CycleSpeed => { return true; },
        ToggleLoop => { return true; },
        ToggleSubs => { return true; },
        ToggleAnalyzer => { return true; },
        ToggleTimeMode => { return true; },
        ToggleFullscreen => { return true; },
        WinMinimize => { return true; },
        WinMaximize => { return true; },
        WinClose => { return true; },
        _ => { return false; },
    }
}

fn is_dock_or_help_hovered(lay: const kometa_tv_ui::HudLayout&, st: const PlayerState&) -> bool {
    guard st.hud_st.pointer_in else { return false; }
    if kometa_tv_ui::hud_help_close_hit(st.hud_st, st.hud_st.hover_x, st.hud_st.hover_y) { return true; }
    guard st.hud_st.analyzer_open else { return false; }
    let vis = kometa_tv_ui::hud_is_visible(st.hud_st);
    let dlay = kometa_tv_ui::scopes_compute_dock_layout(st.hud_st.win_w, st.hud_st.win_h, lay, vis);
    return kometa_tv_ui::scopes_hit_test(dlay, st.hud_st.hover_x, st.hud_st.hover_y) != kometa_tv_ui::ScopeHitAction.None;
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
    let want_hand = st.hud_st.dragging_seek ||
        st.hud_st.dragging_vol ||
        is_interactive_hit(st.hud_st.hover_action) ||
        is_dock_or_help_hovered(lay, st);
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
    sink:      audio::AudioSink&,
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

fn tick_analyzer_audio_decay(st: PlayerState&, aw: AnalyzerWork&, dt_us: i64) {
    guard st.hud_st.analyzer_open && !st.hud_st.paused else { return; }
    flush_pending_audio_analyzer_reset(st, aw);
    if !st.last_audio_pushed {
        kometa_av::audio_analyzer_decay(aw.audio, dt_us);
    }
}

fn tick_av_playback(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        AnalyzerWork&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
    dt_us:     i64,
) {
    st.last_audio_pushed = false;
    if st.hud_st.dragging_seek {
        maybe_activate_scrub_drag(st);
        drain_seek_or_preview_msgs(clk, sink, st, aw);
        tick_analyzer_audio_decay(st, aw, dt_us);
        return;
    }
    if st.seeking_exact {
        drain_seek_or_preview_msgs(clk, sink, st, aw);
        if !st.seeking_exact {
            pump_audio_ring(audio_ds, audio_dec, sink, st, aw, ap, path, audio_io, pcm_buf);
        }
        tick_analyzer_audio_decay(st, aw, dt_us);
        return;
    }
    if st.stepping_frame {
        drain_step_frame_msgs(clk, audio_ds, audio_dec, sink, st, aw, ap, path, audio_io);
        tick_analyzer_audio_decay(st, aw, dt_us);
        return;
    }
    if is_playback_finished(st) {
        st.hud_st.pos_us = clamp_display_pos_us(st.info.duration_us, st.hud_st.pos_us);
        tick_analyzer_audio_decay(st, aw, dt_us);
        return;
    }
    kometa_av::av_clock_advance_wall(clk, dt_us);
    pump_audio_ring(audio_ds, audio_dec, sink, st, aw, ap, path, audio_io, pcm_buf);
    tick_analyzer_audio_decay(st, aw, dt_us);
    let played: u64 = if st.audio_open { sink.played_frames() } else { 0 };
    let media_us = kometa_av::av_clock_media_us(clk, played);
    st.hud_st.pos_us = clamp_display_pos_us(st.info.duration_us, media_us);
    pace_and_present_video_async(st, aw, media_us);
}

fn handle_natural_eos(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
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

fn compute_video_stage_box(st: const PlayerState&, lay: const kometa_tv_ui::HudLayout&) -> f32, f32, f32 {
    guard st.hud_st.analyzer_open && st.hud_st.win_w >= 640.0 else {
        return st.hud_st.win_w, st.hud_st.win_h, 0.0;
    }
    let vis = kometa_tv_ui::hud_is_visible(st.hud_st);
    let dlay = kometa_tv_ui::scopes_compute_dock_layout(st.hud_st.win_w, st.hud_st.win_h, lay, vis);
    guard dlay.visible && dlay.dock_x > 240.0 else {
        return st.hud_st.win_w, st.hud_st.win_h, 0.0;
    }
    let top = if vis && lay.top_h > 0.0 { lay.top_y + lay.top_h } else { 0.0 };
    let bot = if vis && lay.bar_h > 0.0 { lay.bar_y } else { st.hud_st.win_h };
    let fh = if bot > top + 40.0 { bot - top } else { st.hud_st.win_h };
    return dlay.dock_x, fh, top;
}

fn compute_video_layout(st: const PlayerState&) -> kometa_tv_ui::HudLayout {
    let eff_w, eff_h = kometa_av::view_eff_dims(st.info.width, st.info.height, st.view_tf.rotation_deg);
    var lay = kometa_tv_ui::hud_compute_layout(st.hud_st.win_w, st.hud_st.win_h, eff_w, eff_h, st.hud_st.playlist_count);
    guard st.info.width > 0 && st.info.height > 0 else { return lay; }
    let fit_w, fit_h, off_y = compute_video_stage_box(st, lay);
    let vx, vy, vw, vh = kometa_av::view_fit_dest_rect(st.view_tf, fit_w, fit_h, st.info.width, st.info.height);
    lay.video_x = vx;
    lay.video_y = off_y + vy;
    lay.video_w = vw;
    lay.video_h = vh;
    return lay;
}

fn maybe_wrap_ab_loop(
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    ap:        AudioPipe&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
) {
    guard !st.hud_st.paused && !st.hud_st.dragging_seek && !st.seeking_exact && !st.stepping_frame else { return; }
    let target_us, should_wrap = kometa_av::ab_loop_should_wrap(st.ab_loop, st.hud_st.pos_us);
    guard should_wrap else { return; }
    st.was_paused_before_drag = false;
    start_exact_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, target_us, false);
}

fn check_mid_playback_picker(picker: FilePickerState&, pl: kometa_av::MediaPlaylist&, st: PlayerState&) {
    var picked: u8[>..] = [];
    if poll_file_picker_action(picker, picked) && build_playlist_from_single_arg(pl, picked[..]) {
        st.pending_track_switch = true;
        st.running = false;
    }
}

fn render_player_frame(
    dl:       raven::DisplayList&,
    lay:      const kometa_tv_ui::HudLayout&,
    st:       const PlayerState&,
    aw:       const AnalyzerWork&,
    title:    const u8[:],
    sub_text: const u8[:],
) {
    if st.hud_st.analyzer_open || st.hud_st.overlay_mode != 0 {
        let audio_snap = kometa_tv_ui::scopes_audio_from_analyzer(aw.audio, st.info.has_audio);
        kometa_tv_ui::hud_render_with_analyzer(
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
            sub_text,
            st.front_cells[..],
            st.front_w,
            st.front_h,
            st.scope_tex,
            st.luma_stats,
            st.front_codec,
            audio_snap,
        );
        return;
    }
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
        sub_text,
    );
}

fn run_frame_loop(
    win:       raven::GfxWindow,
    prefs:     PlayerPrefs&,
    picker:    FilePickerState&,
    clk:       kometa_av::AvClock&,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    sink:      audio::AudioSink&,
    st:        PlayerState&,
    aw:        AnalyzerWork&,
    ap:        AudioPipe&,
    pl:        kometa_av::MediaPlaylist&,
    sub_tr:    kometa_av::SubtitleTrack&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
    pcm_buf:   f32[:],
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
        // Quirk(Win32Shell): poll native OLE drag hover outside Raven because goose-raven exposes no drop target hook.
        // Cost: removing disables visual drop feedback over the standby and video viewport.
        st.hud_st.drop_active = ktv_shell_drop_hover() != 0;
        if consume_dropped_files(pl, st.hud_st, now_us) {
            st.pending_track_switch = true;
            st.running = false;
            break;
        }
        let lay = compute_video_layout(st);
        poll_window_events(win, prefs, picker, lay, clk, audio_ds, audio_dec, sink, st, aw, ap, pl, sub_tr, path, audio_io, now_us);
        check_mid_playback_picker(picker, pl, st);
        sync_pointer_and_fallback(win, clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, now_us);
        sync_hover_and_cursor(win, lay, st);

        tick_av_playback(clk, audio_ds, audio_dec, sink, st, aw, ap, path, audio_io, pcm_buf, dt_us);
        maybe_wrap_ab_loop(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io);
        handle_natural_eos(clk, audio_ds, audio_dec, sink, st, ap, pl, path, audio_io);

        sub_text.clear();
        if st.hud_st.sub_loaded && st.hud_st.sub_enabled {
            let _ = kometa_av::sub_find_active(sub_tr, st.hud_st.pos_us, sub_text);
        }
        let title = extract_media_title(path);
        render_player_frame(dl, lay, st, aw, title, sub_text[..]);
        let _ = raven::submit_display_list(win, dl);
        let _ = raven::gfx_draw_frame();
        // Quirk(FrameWait): drop wait_s to 2 ms during seek drags and 6 ms while playing instead of 30 ms idle sleep.
        // Cost: removing adds visible seek scrub latency and jerky frame pacing.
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

fn drain_telemetry_queue() {
    loop {
        let _, ok = qpoll<TelemetryCmd>();
        if !ok { break; }
    }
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
    drain_telemetry_queue();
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

fn collect_embedded_sub_tracks(st: PlayerState&) -> i32 {
    st.sub_emb_count = 0;
    var def_slot: i32 = 0;
    var found_def = false;
    let cnt: i64 = st.webm_info.sub_track_count;
    let limit = if cnt > 8 { 8 } else { cnt };
    for i in limit {
        let tr .= st.webm_info.sub_tracks[i];
        guard tr.codec != kometa_tv::WebmSubCodec.Unknown else { continue; }
        let slot = st.sub_emb_count;
        if slot >= 0 && slot < 8 {
            st.sub_emb_indices[slot] = i as! i32;
            if tr.flag_default && !found_def {
                def_slot = slot;
                found_def = true;
            }
            st.sub_emb_count += 1;
        }
    }
    return def_slot;
}

fn sync_hud_chapters(st: PlayerState&) {
    st.hud_st.chapter_count = 0;
    guard st.info.duration_us > 0 && st.chapters.len > 0 else { return; }
    let lim = if st.chapters.len <= 64 { st.chapters.len } else { 64 };
    let dur_f: f32 = st.info.duration_us;
    for i in lim {
        let su_f: f32 = st.chapters[i].start_us;
        var r: f32 = su_f / dur_f;
        if r < 0.0 { r = 0.0; }
        if r > 1.0 { r = 1.0; }
        st.hud_st.chapter_ratios[i] = r;
    }
    st.hud_st.chapter_count = lim as! i32;
}

fn read_container_meta_bytes(st: const PlayerState&, path: const u8[:], raw: u8[>..]&) -> bool {
    guard st.file_size > 0 && st.file_size <= 268_435_456 else { return false; }
    return read_file(path, raw) && raw.len > 0;
}

fn init_webm_track_container(st: PlayerState&, path: const u8[:]) {
    st.audio_track_count = st.webm_info.audio_track_count;
    let has_chap = st.webm_info.chapters_off >= 0 || st.webm_info.chapters_seek_off >= 0;
    guard has_chap else { return; }
    var raw: u8[>..] = [];
    if read_container_meta_bytes(st, path, raw) {
        let _ = kometa_tv::webm_extract_chapters(st.webm_info, raw[..], st.chapters);
    }
}

fn init_mp4_track_container(st: PlayerState&, path: const u8[:]) {
    st.audio_track_count = if st.info.has_audio { 1 } else { 0 };
    var raw: u8[>..] = [];
    guard read_container_meta_bytes(st, path, raw) else { return; }
    let _ = kometa_tv::mp4_extract_chapters(raw[..], st.chapters);
    let _ = kometa_tv::mp4_scan_sub_tracks(raw[..], st.mp4_sub_tracks);
    if kometa_tv::mp4_scan_audio_tracks(raw[..], st.mp4_audio_tracks) && st.mp4_audio_tracks.len > 0 {
        st.audio_track_count = st.mp4_audio_tracks.len as! i32;
    }
}

fn init_track_containers(st: PlayerState&, path: const u8[:]) {
    st.chapters.clear();
    st.mp4_sub_tracks.clear();
    st.mp4_audio_tracks.clear();
    st.audio_track_idx = 0;
    if st.info.container == kometa_av::AvContainer.Webm {
        init_webm_track_container(st, path);
    } else if st.info.container == kometa_av::AvContainer.Mp4 {
        init_mp4_track_container(st, path);
    } else {
        st.audio_track_count = if st.info.has_audio { 1 } else { 0 };
    }
    sync_hud_chapters(st);
}

fn init_embedded_webm_subtitles(st: PlayerState&, path: const u8[:], sub_tr: kometa_av::SubtitleTrack&) {
    let def_emb = collect_embedded_sub_tracks(st);
    guard !st.sub_has_ext && st.sub_emb_count > 0 && def_emb >= 0 && def_emb < 8 else { return; }
    let raw_idx = st.sub_emb_indices[def_emb];
    guard raw_idx >= 0 && raw_idx < 8 else { return; }
    let tnum = st.webm_info.sub_tracks[raw_idx].track_number;
    let _ = load_embedded_webm_sub_track(st, path, tnum, sub_tr);
    st.sub_source_idx = def_emb;
}

fn init_embedded_mp4_subtitles(st: PlayerState&, path: const u8[:], sub_tr: kometa_av::SubtitleTrack&) {
    let cnt = if st.mp4_sub_tracks.len <= 8 { st.mp4_sub_tracks.len } else { 8 };
    st.sub_emb_count = cnt as! i32;
    guard !st.sub_has_ext else { return; }
    let _ = load_embedded_mp4_sub_track(st, path, st.mp4_sub_tracks[0].track_id, sub_tr);
    st.sub_source_idx = 0;
}

fn init_track_subtitles(st: PlayerState&, path: const u8[:], sub_tr: kometa_av::SubtitleTrack&) {
    kometa_av::sub_clear(sub_tr);
    st.sub_has_ext = false;
    st.sub_ext_is_vtt = false;
    st.sub_source_idx = -1;
    st.sub_emb_count = 0;
    if try_load_sidecar_ext(path, ".srt", sub_tr) {
        st.sub_has_ext = true;
        st.sub_source_idx = 0;
    } else if try_load_sidecar_ext(path, ".vtt", sub_tr) {
        st.sub_has_ext = true;
        st.sub_ext_is_vtt = true;
        st.sub_source_idx = 0;
    }
    if st.info.container == kometa_av::AvContainer.Webm && st.webm_info.sub_track_count > 0 {
        init_embedded_webm_subtitles(st, path, sub_tr);
    } else if st.info.container == kometa_av::AvContainer.Mp4 && st.mp4_sub_tracks.len > 0 {
        init_embedded_mp4_subtitles(st, path, sub_tr);
    }
    st.hud_st.sub_loaded = sub_tr.loaded;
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
    ktv_shell_attach(raven::window_raw_id(win));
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
    st.front_idx = 0;
    st.front_w = 0;
    st.front_h = 0;
    st.pending_w = 0;
    st.pending_h = 0;
    st.frame_buf0.clear();
    st.frame_buf1.clear();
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
    st.hud_st.topmost = prefs.topmost;
    st.hud_st.analyzer_open = prefs.analyzer_open;
    st.hud_st.overlay_mode = prefs.overlay_mode;
    st.hud_st.channel_mode = prefs.channel_mode;
    st.hud_st.scope_mode = prefs.scope_mode;
    st.front_codec = kometa_tv_ui::ScopeCodecSnapshot { video_codec: st.info.video_codec, .. };
    st.hud_st.rotation_deg = 0;
    st.hud_st.zoom_mode = 0;
    st.hud_st.ab_a_us = -1;
    st.hud_st.ab_b_us = -1;
    st.hud_st.playlist_idx = pl.cur_idx;
    st.hud_st.playlist_count = kometa_av::playlist_count(pl);
    st.hud_st.duration_us = st.info.duration_us;
    st.hud_st.has_audio = st.info.has_audio;
    init_track_containers(st, path);
    init_track_subtitles(st, path, sub_tr);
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
    prefs.topmost = st.hud_st.topmost;
    prefs.analyzer_open = st.hud_st.analyzer_open;
    prefs.overlay_mode = st.hud_st.overlay_mode;
    prefs.channel_mode = st.hud_st.channel_mode;
    prefs.scope_mode = st.hud_st.scope_mode;
}

fn init_session_analyzer(st: const PlayerState&, aw: AnalyzerWork&, prefs: const PlayerPrefs&) {
    if prefs.analyzer_open || prefs.overlay_mode != 0 {
        let _ = qput(TelemetryCmd { enabled: true });
    }
    if st.info.has_audio && st.info.sample_rate > 0 && st.info.channels > 0 {
        kometa_av::audio_analyzer_init(aw.audio, st.info.sample_rate, st.info.channels);
    }
}

fn maybe_spawn_ckpt_worker(st: PlayerState&, path: const u8[:], file_size: i64) -> i64 {
    guard is_ckpt_eligible(st.info) else { return 0; }
    st.ckpt_started = true;
    return thread_spawn(ckpt_worker, owned_bytes(path), file_size);
}

fn probe_audio_if_enabled(
    enabled:   bool,
    audio_ds:  kometa::DeckSource&,
    audio_dec: kometa_codec::AudioDecoder&,
    st:        PlayerState&,
    path:      const u8[:],
    audio_io:  u8[>..]&,
) {
    if enabled {
        probe_audio_on_main(audio_ds, audio_dec, st, path, audio_io);
    } else {
        st.info.has_audio = false;
    }
}

fn play_track_session(
    win:         raven::GfxWindow&,
    icons:       kometa_tv_ui::HudIcons&,
    icons_ready: bool&,
    prefs:       PlayerPrefs&,
    picker:      FilePickerState&,
    resume_st:   kometa_av::ResumeStore&,
    audio_ds:    kometa::DeckSource&,
    audio_dec:   kometa_codec::AudioDecoder&,
    ap:          AudioPipe&,
    pl:          kometa_av::MediaPlaylist&,
    path:        const u8[:],
    file_size:   i64,
) -> bool, bool {
    var st = PlayerState { .. };
    st.file_size = file_size;
    var audio_io: u8[>..]  = [];
    var pcm_buf:  f32[>..] = [];
    var clk = kometa_av::AvClock { .. };
    var sub_tr = kometa_av::SubtitleTrack { .. };
    var audio_analyzer = kometa_av::AudioAnalyzer { .. };
    var telem_log = kometa_av::TelemetryLog { .. };
    kometa_av::telem_log_reset(telem_log);
    var aw = AnalyzerWork { audio: audio_analyzer, telem: telem_log };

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
        return false, false;
    }
    st.info = init_msg.info;
    st.webm_info = init_msg.webm_info;
    let ckpt_id = maybe_spawn_ckpt_worker(st, path, file_size);
    defer if st.ckpt_started {
        shutdown_ckpt_worker(ckpt_id);
    };

    probe_audio_if_enabled(init_msg.may_have_audio && !prefs.no_audio, audio_ds, audio_dec, st, path, audio_io);
    init_session_analyzer(st, aw, prefs);
    guard ensure_player_window(win, icons, icons_ready, prefs, st.info) else {
        return false, false;
    }
    defer if st.tex_id != 0 {
        raven::texture_destroy(st.tex_id);
        st.tex_id = 0;
    };
    defer destroy_scope_textures(st.scope_tex);
    defer st.alt_audio_src.clear();
    defer kometa_av::alt_audio_close(st.alt_audio);

    init_track_state(win, icons, prefs, st, clk, pl, sub_tr, path);

    var sink = audio::AudioSink { .. };
    defer sink.close();
    open_audio_for_session(clk, sink, st, ap, pcm_buf);

    let saved_us, has_saved = kometa_av::resume_lookup(resume_st, path);
    let can_resume = has_saved && saved_us > 3_000_000 && st.info.seekable &&
        (st.info.duration_us <= 0 || saved_us < st.info.duration_us - 3_000_000);
    if can_resume {
        st.was_paused_before_drag = false;
        start_exact_seek(clk, audio_ds, audio_dec, sink, st, ap, path, audio_io, saved_us, false);
    } else {
        if fetch_next_pending_frame(st) {
            present_pending_frame_telem(st, aw, 0, true);
        }
        pump_audio_ring(audio_ds, audio_dec, sink, st, aw, ap, path, audio_io, pcm_buf[..]);
    }
    run_frame_loop(win, prefs, picker, clk, audio_ds, audio_dec, sink, st, aw, ap, pl, sub_tr, path, audio_io, pcm_buf[..]);
    save_track_prefs(prefs, st);
    save_player_prefs(prefs);
    let save_pos = if st.hud_st.ended { st.info.duration_us } else { st.hud_st.pos_us };
    kometa_av::resume_upsert(resume_st, path, save_pos, st.info.duration_us);
    save_resume_store(resume_st);
    return st.pending_track_switch, true;
}

fn landing_handle_clipboard(
    pl:     kometa_av::MediaPlaylist&,
    hud_st: kometa_tv_ui::HudState&,
    now_us: i64,
) -> bool {
    var raw: u8[>..] = [];
    guard read_clipboard_utf8(raw) && raw.len > 0 else {
        kometa_tv_ui::hud_set_osd(hud_st, "Clipboard empty", now_us);
        return false;
    }
    guard push_clipboard_lines_to_playlist(pl, raw[..]) > 0 else {
        kometa_tv_ui::hud_set_osd(hud_st, "No valid file path in clipboard", now_us);
        return false;
    }
    return true;
}

fn landing_handle_mod_key(
    win:     raven::GfxWindow,
    picker:  FilePickerState&,
    pl:      kometa_av::MediaPlaylist&,
    hud_st:  kometa_tv_ui::HudState&,
    running: bool&,
    opened:  bool&,
    key:     u32,
    mods:    u32,
    now_us:  i64,
) -> bool {
    if key == (raven::R_KEY_O as! u32) && (mods & raven::MOD_CTRL) != 0 {
        open_file_picker(win, picker, "");
        return true;
    }
    if key == (raven::R_KEY_V as! u32) && (mods & raven::MOD_CTRL) != 0 {
        if landing_handle_clipboard(pl, hud_st, now_us) {
            opened = true;
            running = false;
        }
        return true;
    }
    return false;
}

fn landing_handle_key(
    win:     raven::GfxWindow,
    prefs:   PlayerPrefs&,
    picker:  FilePickerState&,
    pl:      kometa_av::MediaPlaylist&,
    hud_st:  kometa_tv_ui::HudState&,
    running: bool&,
    opened:  bool&,
    key:     u32,
    mods:    u32,
    now_us:  i64,
) {
    if landing_handle_mod_key(win, picker, pl, hud_st, running, opened, key, mods, now_us) {
        return;
    }
    if key == raven::KEY_ESCAPE {
        if hud_st.show_help {
            hud_st.show_help = false;
        } else {
            running = false;
        }
    } else if key == (raven::R_KEY_Q as! u32) {
        running = false;
    } else if key == (raven::R_KEY_F as! u32) || key == (raven::R_KEY_F11 as! u32) {
        raven::window_toggle_maximize(win);
    } else if key == (raven::R_KEY_T as! u32) && (mods & (raven::MOD_CTRL | raven::MOD_ALT)) == 0 {
        toggle_topmost(win, prefs, hud_st, now_us);
    } else if key == (raven::R_KEY_H as! u32) || key == (raven::R_KEY_F1 as! u32) {
        hud_st.show_help = !hud_st.show_help;
        kometa_tv_ui::hud_set_osd(hud_st, if hud_st.show_help { "Help: On" } else { "Help: Off" }, now_us);
    }
}

fn landing_handle_mouse_down(
    win:     raven::GfxWindow,
    lay:     const kometa_tv_ui::HudLayout&,
    picker:  FilePickerState&,
    pl:      kometa_av::MediaPlaylist&,
    hud_st:  kometa_tv_ui::HudState&,
    running: bool&,
    opened:  bool&,
    px:      f32,
    py:      f32,
    clicks:  i32,
    now_us:  i64,
) {
    if kometa_tv_ui::hud_help_close_hit(hud_st, px, py) {
        hud_st.show_help = false;
        return;
    }
    let act, _ = kometa_tv_ui::hud_hit_test(lay, true, px, py);
    match act {
        OpenFile => { open_file_picker(win, picker, ""); return; },
        DragWindow => { raven::window_begin_move(win); return; },
        WinMinimize => { raven::window_minimize(win); return; },
        WinMaximize => { raven::window_toggle_maximize(win); return; },
        WinClose => { running = false; return; },
        _ => {},
    }
    if !hud_st.show_help {
        let el = kometa_tv_ui::hud_compute_empty_layout(hud_st.win_w, hud_st.win_h);
        let eact = kometa_tv_ui::hud_empty_hit_test(el, px, py);
        if eact == kometa_tv_ui::EmptyHitAction.OpenFile {
            open_file_picker(win, picker, "");
            return;
        }
        if eact == kometa_tv_ui::EmptyHitAction.PasteClipboard {
            if landing_handle_clipboard(pl, hud_st, now_us) {
                opened = true;
                running = false;
            }
            return;
        }
        if eact == kometa_tv_ui::EmptyHitAction.ToggleHelp {
            hud_st.show_help = true;
            return;
        }
    }
    if act == kometa_tv_ui::HudHitAction.CanvasBlank && clicks >= 2 {
        raven::window_toggle_maximize(win);
    }
}

fn landing_sync_pointer(
    win:       raven::GfxWindow,
    lay:       const kometa_tv_ui::HudLayout&,
    hud_st:    kometa_tv_ui::HudState&,
    last_hand: bool&,
    empty_hov: kometa_tv_ui::EmptyHitAction&,
) {
    let px, py, _, pok = raven::window_get_pointer(win);
    if pok {
        let in_win = px >= 0.0 && px <= hud_st.win_w && py >= 0.0 && py <= hud_st.win_h;
        hud_st.pointer_in = in_win;
        hud_st.hover_x = px;
        hud_st.hover_y = py;
    } else {
        hud_st.pointer_in = false;
    }
    var act = kometa_tv_ui::HudHitAction.None;
    empty_hov = kometa_tv_ui::EmptyHitAction.None;
    var help_close_hov = false;
    if hud_st.pointer_in {
        let h_act, _ = kometa_tv_ui::hud_hit_test(lay, true, hud_st.hover_x, hud_st.hover_y);
        act = h_act;
        if kometa_tv_ui::hud_help_close_hit(hud_st, hud_st.hover_x, hud_st.hover_y) {
            help_close_hov = true;
        } else if !hud_st.show_help {
            let el = kometa_tv_ui::hud_compute_empty_layout(hud_st.win_w, hud_st.win_h);
            empty_hov = kometa_tv_ui::hud_empty_hit_test(el, hud_st.hover_x, hud_st.hover_y);
        }
    }
    hud_st.hover_action = act;
    let hand = act == kometa_tv_ui::HudHitAction.OpenFile ||
        act == kometa_tv_ui::HudHitAction.WinMinimize ||
        act == kometa_tv_ui::HudHitAction.WinMaximize ||
        act == kometa_tv_ui::HudHitAction.WinClose ||
        empty_hov != kometa_tv_ui::EmptyHitAction.None ||
        help_close_hov;
    if hand != last_hand {
        last_hand = hand;
        raven::set_cursor(win, if hand { raven::GfxCursor.Hand } else { raven::GfxCursor.Arrow });
    }
}

fn landing_poll_events(
    win:     raven::GfxWindow,
    prefs:   PlayerPrefs&,
    picker:  FilePickerState&,
    pl:      kometa_av::MediaPlaylist&,
    lay:     const kometa_tv_ui::HudLayout&,
    hud_st:  kometa_tv_ui::HudState&,
    running: bool&,
    opened:  bool&,
    now_us:  i64,
) {
    var ev = raven::GfxEvent { .. };
    let lmb_btn = raven::R_MOUSE_LEFT as! u32;
    let rmb_btn = raven::R_MOUSE_RIGHT as! u32;
    while raven::poll_event(ev) {
        if ev.kind == raven::GfxEventKind.Close {
            running = false;
        } else if ev.kind == raven::GfxEventKind.KeyDown {
            landing_handle_key(win, prefs, picker, pl, hud_st, running, opened, ev.key_or_button, ev.modifiers, now_us);
        } else if ev.kind == raven::GfxEventKind.MouseDown && ev.key_or_button == lmb_btn {
            landing_handle_mouse_down(win, lay, picker, pl, hud_st, running, opened, ev.x, ev.y, ev.clicks_or_flags, now_us);
        } else if ev.kind == raven::GfxEventKind.MouseDown && ev.key_or_button == rmb_btn {
            hud_st.show_help = !hud_st.show_help;
        }
    }
}

fn run_empty_landing(
    win:    raven::GfxWindow,
    icons:  const kometa_tv_ui::HudIcons&,
    prefs:  PlayerPrefs&,
    picker: FilePickerState&,
    pl:     kometa_av::MediaPlaylist&,
) -> bool {
    raven::set_window_title(win, "Kometa TV");
    var dl = raven::DisplayList { .. };
    raven::init_display_list(dl);
    var hud_st = kometa_tv_ui::HudState { .. };
    hud_st.topmost = prefs.topmost;
    hud_st.paused = true;
    let empty_info = kometa_av::AvMediaInfo { .. };
    var running = true;
    var opened = false;
    var last_hand = false;
    var empty_hov = kometa_tv_ui::EmptyHitAction.None;
    var picked: u8[>..] = [];

    while running {
        raven::gfx_poll_os_events();
        let now_us = clock_ns() / 1000;
        hud_st.now_us = now_us;
        hud_st.last_activity_us = now_us;
        hud_st.drop_active = ktv_shell_drop_hover() != 0;

        let _, _, cw, ch, cok = raven::canvas_rect(win);
        if cok && cw > 0.0 && ch > 0.0 {
            hud_st.win_w = cw;
            hud_st.win_h = ch;
        }
        hud_st.maximized = raven::window_is_maximized(win);
        let lay = kometa_tv_ui::hud_compute_layout(hud_st.win_w, hud_st.win_h, 0, 0);

        landing_poll_events(win, prefs, picker, pl, lay, hud_st, running, opened, now_us);
        if consume_dropped_files(pl, hud_st, now_us) {
            opened = true;
            running = false;
            break;
        }
        if poll_file_picker_action(picker, picked) && build_playlist_from_single_arg(pl, picked[..]) {
            opened = true;
            running = false;
        }
        landing_sync_pointer(win, lay, hud_st, last_hand, empty_hov);

        kometa_tv_ui::hud_draw_empty_state(
            dl, icons, hud_st.win_w, hud_st.win_h,
            prefs.font_ui, prefs.font_ui_bold, prefs.font_mono, hud_st.drop_active, empty_hov,
        );
        kometa_tv_ui::hud_draw_top_bar(dl, icons, lay, hud_st, empty_info, prefs.font_ui, prefs.font_ui_bold, "Kometa TV");
        kometa_tv_ui::hud_draw_osd_toast(dl, lay, hud_st, true, prefs.font_ui);
        kometa_tv_ui::hud_draw_help_overlay(dl, hud_st, prefs.font_ui, prefs.font_mono);

        let _ = raven::submit_display_list(win, dl);
        let _ = raven::gfx_draw_frame();
        let _ = raven::gfx_wait_frame(0.03);
    }
    return opened;
}

fn run_player_step(
    win:         raven::GfxWindow&,
    icons:       kometa_tv_ui::HudIcons&,
    icons_ready: bool&,
    prefs:       PlayerPrefs&,
    picker:      FilePickerState&,
    resume_st:   kometa_av::ResumeStore&,
    audio_ds:    kometa::DeckSource&,
    audio_dec:   kometa_codec::AudioDecoder&,
    ap:          AudioPipe&,
    pl:          kometa_av::MediaPlaylist&,
    path_copy:   u8[>..]&,
    interactive: bool,
) -> bool {
    if kometa_av::playlist_count(pl) == 0 {
        let empty_info = kometa_av::AvMediaInfo { .. };
        guard ensure_player_window(win, icons, icons_ready, prefs, empty_info) else { return false; }
        return run_empty_landing(win, icons, prefs, picker, pl);
    }
    let cur = kometa_av::playlist_current(pl);
    guard cur.len > 0 else { return false; }
    path_copy.clear();
    path_copy.append(cur);
    let file_size = probe_file_size(path_copy[..]);
    guard file_size > 0 else {
        print("kometa-tv: file is missing or empty\n");
        if interactive {
            kometa_av::playlist_clear(pl);
            return true;
        }
        return false;
    }
    let next_track, open_ok = play_track_session(
        win, icons, icons_ready, prefs, picker, resume_st, audio_ds, audio_dec, ap, pl, path_copy[..], file_size,
    );
    if !open_ok && interactive {
        kometa_av::playlist_clear(pl);
        return true;
    }
    return next_track;
}

fn run_player(
    audio_ds:    kometa::DeckSource&,
    audio_dec:   kometa_codec::AudioDecoder&,
    pl:          kometa_av::MediaPlaylist&,
    prefs:       PlayerPrefs&,
    interactive: bool,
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
    defer ktv_shell_detach();
    var icons = kometa_tv_ui::HudIcons { .. };
    var icons_ready = false;
    defer if icons_ready {
        kometa_tv_ui::hud_icons_destroy(icons);
    };

    defer save_player_prefs(prefs);
    var picker = FilePickerState { .. };
    defer close_file_picker(picker);
    var resume_st = kometa_av::ResumeStore { .. };
    load_resume_store(resume_st);

    var ap = AudioPipe { .. };
    var path_copy: u8[>..] = [];

    while run_player_step(
        win, icons, icons_ready, prefs, picker, resume_st, audio_ds, audio_dec, ap, pl, path_copy, interactive,
    ) {}
}

fn main() {
    var pl = kometa_av::MediaPlaylist { .. };
    var prefs = PlayerPrefs { .. };
    load_player_prefs(prefs);
    let cli_rc, pos_cnt = parse_cli_args(pl, prefs);
    if cli_rc > 0 { return; }
    if cli_rc < 0 {
        ktv_shell_attach_console();
        print("usage: kometa-tv [--help] [--version] [--loop] [--analyze] [--no-audio] <path/to/video> ...\n");
        return;
    }
    var audio_ds = kometa::DeckSource { .. };
    var audio_dec = kometa_codec::AudioDecoder { .. };
    run_player(audio_ds, audio_dec, pl, prefs, pos_cnt == 0);
}
