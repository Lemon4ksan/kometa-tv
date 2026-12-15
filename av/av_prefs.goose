// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure Sans-IO A-B loop state, video view transform, and bounded resume position store.
namespace kometa_av;

const RESUME_MAX_ENTRIES:  i64 = 64;
const RESUME_EDGE_SKIP_US: i64 = 3_000_000;
const RESUME_MAX_I64:      i64 = 9_223_372_036_854_775_807;

// A-B loop segment state in media microseconds.
struct AbLoopState {
    a_us:   i64  = -1,
    b_us:   i64  = -1,
    active: bool = false,
}

// Resets `st` to inactive with both endpoints cleared.
fn ab_loop_clear(st: AbLoopState&) {
    st.a_us = -1;
    st.b_us = -1;
    st.active = false;
}

// Advances A-B loop state on user toggle: off -> set A -> set B (active) -> off.
fn ab_loop_cycle(st: AbLoopState&, pos_us: i64) {
    let p = if pos_us > 0 { pos_us } else { 0 };
    if st.a_us < 0 {
        st.a_us = p;
        st.b_us = -1;
        st.active = false;
        return;
    }
    if st.b_us < 0 && !st.active {
        if p > st.a_us {
            st.b_us = p;
            st.active = true;
        } else if p < st.a_us {
            st.b_us = st.a_us;
            st.a_us = p;
            st.active = true;
        } else {
            ab_loop_clear(st);
        }
        return;
    }
    ab_loop_clear(st);
}

// Returns `(a_us, true)` when A-B loop is active and `pos_us` reached `b_us`.
fn ab_loop_should_wrap(st: const AbLoopState&, pos_us: i64) -> i64, bool {
    guard st.active && st.a_us >= 0 && st.b_us > st.a_us else { return 0, false; }
    if pos_us >= st.b_us { return st.a_us, true; }
    return 0, false;
}

// Canvas scaling modes for video frame presentation.
enum VideoZoomMode {
    Fit,
    Fill,
    OneToOne,
}

// Display aspect ratio overrides applied before rotation.
enum VideoAspectOverride {
    Auto,
    R16_9,
    R4_3,
    R21_9,
}

// Per-player video presentation transform (clockwise rotation, zoom mode, aspect override).
struct VideoViewTransform {
    rotation_deg:    i32                 = 0,
    zoom_mode:       VideoZoomMode       = VideoZoomMode.Fit,
    aspect_override: VideoAspectOverride = VideoAspectOverride.Auto,
}

fn view_norm_rot(rot: i32) -> i32 {
    var r = rot % 360;
    if r < 0 { r += 360; }
    if r == 90 || r == 180 || r == 270 { return r; }
    return 0;
}

// Rotates `vt.rotation_deg` by `delta_steps * 90` degrees clockwise, normalized to `0/90/180/270`.
fn view_rotate_90(vt: VideoViewTransform&, delta_steps: i32 = 1) {
    let cur = view_norm_rot(vt.rotation_deg);
    let step = (delta_steps % 4) * 90;
    vt.rotation_deg = view_norm_rot(cur + step);
}

// Cycles `vt.zoom_mode`: `Fit -> Fill -> OneToOne -> Fit`.
fn view_cycle_zoom(vt: VideoViewTransform&) {
    vt.zoom_mode = match vt.zoom_mode {
        Fit => VideoZoomMode.Fill,
        Fill => VideoZoomMode.OneToOne,
        OneToOne => VideoZoomMode.Fit,
    };
}

// Cycles `vt.aspect_override`: `Auto -> R16_9 -> R4_3 -> R21_9 -> Auto`.
fn view_cycle_aspect(vt: VideoViewTransform&) {
    vt.aspect_override = match vt.aspect_override {
        Auto => VideoAspectOverride.R16_9,
        R16_9 => VideoAspectOverride.R4_3,
        R4_3 => VideoAspectOverride.R21_9,
        R21_9 => VideoAspectOverride.Auto,
    };
}

// Returns effective `(width, height)` after applying `rot` (`90`/`270` swap dimensions).
fn view_eff_dims(w: i64, h: i64, rot: i32) -> i64, i64 {
    guard w > 0 && h > 0 else { return 0, 0; }
    let r = view_norm_rot(rot);
    if r == 90 || r == 270 { return h, w; }
    return w, h;
}

fn view_target_aspect(vt: const VideoViewTransform&, eff_w: i64, eff_h: i64) -> f64, f64 {
    var aw: f64 = eff_w;
    var ah: f64 = eff_h;
    match vt.aspect_override {
        Auto => { return aw, ah; },
        R16_9 => { aw = 16.0; ah = 9.0; },
        R4_3 => { aw = 4.0; ah = 3.0; },
        R21_9 => { aw = 21.0; ah = 9.0; },
    }
    let r = view_norm_rot(vt.rotation_deg);
    if r == 90 || r == 270 { return ah, aw; }
    return aw, ah;
}

fn view_clamp_f32(v: f32, lo: f32, hi: f32) -> f32 {
    if v < lo { return lo; }
    if v > hi { return hi; }
    return v;
}

// Computes centered `(x, y, w, h)` destination rectangle for `(vid_w, vid_h)` on `(canvas_w, canvas_h)`.
fn view_fit_dest_rect(
    vt:       const VideoViewTransform&,
    canvas_w: f32,
    canvas_h: f32,
    vid_w:    i64,
    vid_h:    i64,
) -> f32, f32, f32, f32 {
    let eff_w, eff_h = view_eff_dims(vid_w, vid_h, vt.rotation_deg);
    guard canvas_w > 0.0 && canvas_h > 0.0 && eff_w > 0 && eff_h > 0 else {
        return 0.0, 0.0, 0.0, 0.0;
    }
    if vt.zoom_mode == VideoZoomMode.OneToOne {
        let dw = eff_w as f32;
        let dh = eff_h as f32;
        return (canvas_w - dw) * 0.5, (canvas_h - dh) * 0.5, dw, dh;
    }
    let ar_w, ar_h = view_target_aspect(vt, eff_w, eff_h);
    let cw: f64 = canvas_w;
    let ch: f64 = canvas_h;
    let wider = cw * ar_h >= ch * ar_w;
    var dw: f32 = 0.0;
    var dh: f32 = 0.0;
    if (vt.zoom_mode == VideoZoomMode.Fit && wider) || (vt.zoom_mode == VideoZoomMode.Fill && !wider) {
        dh = canvas_h;
        dw = ((ch * ar_w) / ar_h) as f32;
    } else {
        dw = canvas_w;
        dh = ((cw * ar_h) / ar_w) as f32;
    }
    if vt.zoom_mode == VideoZoomMode.Fit {
        dw = view_clamp_f32(dw, 0.0, canvas_w);
        dh = view_clamp_f32(dh, 0.0, canvas_h);
    }
    return (canvas_w - dw) * 0.5, (canvas_h - dh) * 0.5, dw, dh;
}

// Single saved playback checkpoint referencing path bytes inside `ResumeStore.path_pool`.
struct ResumeEntry {
    path_off: i64 = 0,
    path_len: i64 = 0,
    pos_us:   i64 = 0,
}

// Bounded MRU store (at most 64 entries) of per-file playback resume positions.
root struct ResumeStore {
    entries:   ResumeEntry[>..] = [],
    path_pool: u8[>..]          = [],
}

fn resume_slice(buf: const u8[:], off: i64, len: i64) -> const u8[:] {
    guard off >= 0 && off <= buf.len else { return buf[0..0]; }
    let tail = buf[off..];
    guard len >= 0 && len <= tail.len else { return buf[0..0]; }
    return tail[0..len];
}

fn resume_bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    guard a.len == b.len else { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn resume_path_valid(path: const u8[:]) -> bool {
    guard path.len > 0 else { return false; }
    for b in path {
        if b == 0 || b == '\r' || b == '\n' || b == '\t' { return false; }
    }
    return true;
}

// Resets `st` to empty.
fn resume_clear(st: ResumeStore&) {
    st.entries.clear();
    st.path_pool.clear();
}

// Returns the number of stored resume entries.
fn resume_count(st: const ResumeStore&) -> i64 {
    return st.entries.len;
}

// Returns a zero-copy path slice for entry `idx`, or an empty slice when out of bounds.
fn resume_entry_path(st: const ResumeStore&, idx: i64) -> const u8[:] {
    guard idx >= 0 && idx < st.entries.len else { return st.path_pool[0..0]; }
    let e .= st.entries[idx];
    return resume_slice(st.path_pool[..], e.path_off, e.path_len);
}

fn resume_find_idx(st: const ResumeStore&, path: const u8[:]) -> i64 {
    guard path.len > 0 else { return -1; }
    for i in st.entries.len {
        let ep = resume_entry_path(st, i);
        if resume_bytes_eq(ep, path) { return i; }
    }
    return -1;
}

// Looks up saved resume position in microseconds for `path`.
fn resume_lookup(st: const ResumeStore&, path: const u8[:]) -> i64, bool {
    let idx = resume_find_idx(st, path);
    guard idx >= 0 && idx < st.entries.len else { return 0, false; }
    return st.entries[idx].pos_us, true;
}

fn resume_compact_pool(st: ResumeStore&) {
    var pool: u8[>..] = [];
    for i in st.entries.len {
        let e .= st.entries[i];
        let sl = resume_slice(st.path_pool[..], e.path_off, e.path_len);
        let new_off = pool.len;
        pool.append(sl);
        e.path_off = new_off;
        e.path_len = sl.len;
    }
    st.path_pool.clear();
    st.path_pool.append(pool[..]);
}

fn resume_remove_at(st: ResumeStore&, idx: i64) {
    let n = st.entries.len;
    guard idx >= 0 && idx < n else { return; }
    for i in idx..(n - 1) {
        st.entries[i] = st.entries[i + 1];
    }
    st.entries.resize(n - 1);
    resume_compact_pool(st);
}

fn resume_bump_to_end(st: ResumeStore&, idx: i64, pos_us: i64) {
    let n = st.entries.len;
    guard idx >= 0 && idx < n else { return; }
    var entry = st.entries[idx];
    entry.pos_us = pos_us;
    for i in idx..(n - 1) {
        st.entries[i] = st.entries[i + 1];
    }
    st.entries[n - 1] = entry;
}

fn resume_put_raw(st: ResumeStore&, path: const u8[:], pos_us: i64) {
    guard pos_us >= 0 && resume_path_valid(path) else { return; }
    let existing = resume_find_idx(st, path);
    if existing >= 0 {
        resume_bump_to_end(st, existing, pos_us);
        return;
    }
    if st.entries.len >= RESUME_MAX_ENTRIES {
        resume_remove_at(st, 0);
    }
    let off = st.path_pool.len;
    st.path_pool.append(path);
    st.entries.push(ResumeEntry {
        path_off: off,
        path_len: path.len,
        pos_us:   pos_us,
    });
}

// Upserts `pos_us` for `path`, skipping/clearing positions `< 3s` or within `3s` of `duration_us`.
fn resume_upsert(st: ResumeStore&, path: const u8[:], pos_us: i64, duration_us: i64 = 0) {
    guard resume_path_valid(path) else { return; }
    let near_end = duration_us > 0 && pos_us >= duration_us - RESUME_EDGE_SKIP_US;
    if pos_us < RESUME_EDGE_SKIP_US || near_end {
        let idx = resume_find_idx(st, path);
        if idx >= 0 { resume_remove_at(st, idx); }
        return;
    }
    resume_put_raw(st, path, pos_us);
}

fn resume_append_i64(val: i64, out: u8[>..]&) {
    if val == 0 {
        out.push('0');
        return;
    }
    var buf: u8[24] = [0; 24];
    var v = val;
    var n: i64 = 0;
    while v > 0 && n < 24 {
        let d = (v % 10) as! u8;
        buf[n] = '0' + d;
        v /= 10;
        n += 1;
    }
    guard n > 0 && n <= 24 else { return; }
    for i in n {
        let idx = n - 1 - i;
        guard idx >= 0 && idx < 24 else { break; }
        out.push(buf[idx]);
    }
}

// Serializes `st` into deterministic `<pos_us>\t<path>\n` lines (oldest to newest).
fn resume_serialize(st: const ResumeStore&, out: u8[>..]&) {
    out.clear();
    for i in st.entries.len {
        let e .= st.entries[i];
        let p = resume_slice(st.path_pool[..], e.path_off, e.path_len);
        guard e.pos_us >= 0 && p.len > 0 else { continue; }
        resume_append_i64(e.pos_us, out);
        out.push('\t');
        out.append(p);
        out.push('\n');
    }
}

fn resume_parse_i64(s: const u8[:]) -> i64, bool {
    guard s.len > 0 && s.len <= 19 else { return 0, false; }
    var acc: i64 = 0;
    for ch in s {
        guard ch >= '0' && ch <= '9' else { return 0, false; }
        let d: i64 = ch - '0';
        guard acc <= (RESUME_MAX_I64 - d) / 10 else { return 0, false; }
        acc = acc * 10 + d;
    }
    return acc, true;
}

fn resume_next_line(src: const u8[:], pos: i64&) -> const u8[:], bool {
    let p = pos;
    guard p >= 0 && p < src.len else { return src[0..0], false; }
    let tail = src[p..];
    var end_idx = tail.len;
    for i in tail.len {
        if tail[i] == '\n' {
            end_idx = i;
            pos = p + i + 1;
            break;
        }
    }
    if end_idx == tail.len { pos = src.len; }
    var trim_end = end_idx;
    if trim_end > 0 && trim_end <= tail.len && tail[trim_end - 1] == '\r' { trim_end -= 1; }
    guard trim_end >= 0 && trim_end <= tail.len else { return src[0..0], false; }
    return tail[0..trim_end], true;
}

fn resume_parse_line(st: ResumeStore&, line: const u8[:]) {
    guard line.len > 0 && line[0] != '#' else { return; }
    var tab: i64 = -1;
    for i in line.len {
        if line[i] == '\t' {
            tab = i;
            break;
        }
    }
    guard tab > 0 && tab + 1 < line.len else { return; }
    let pos_us, ok = resume_parse_i64(line[0..tab]);
    guard ok else { return; }
    resume_put_raw(st, line[tab + 1..line.len], pos_us);
}

// Persisted desktop player preferences saved across launches in `prefs.kv`.
struct PersistedPrefs {
    volume_pct:     i32  = 85,
    muted:          bool = false,
    loop_enabled:   bool = false,
    sub_enabled:    bool = true,
    show_remaining: bool = false,
    analyzer_open:  bool = false,
    scope_mode:     i32  = 0,
}

// Clamps persisted player preferences into safe valid bounds.
fn prefs_clamp(p: PersistedPrefs&) {
    if p.volume_pct < 0 { p.volume_pct = 0; }
    if p.volume_pct > 100 { p.volume_pct = 100; }
    if p.scope_mode < 0 || p.scope_mode > 3 { p.scope_mode = 0; }
}

fn prefs_push_kv(out: u8[>..]&, key: const u8[:], val: i64) {
    out.append(key);
    out.push('=');
    resume_append_i64(val, out);
    out.push('\n');
}

// Serializes `p` into deterministic `key=int\n` lines.
fn prefs_serialize(p: const PersistedPrefs&, out: u8[>..]&) {
    var clamped = p;
    prefs_clamp(clamped);
    out.clear();
    prefs_push_kv(out, "volume_pct", clamped.volume_pct);
    prefs_push_kv(out, "muted", if clamped.muted { 1 } else { 0 });
    prefs_push_kv(out, "loop", if clamped.loop_enabled { 1 } else { 0 });
    prefs_push_kv(out, "sub_enabled", if clamped.sub_enabled { 1 } else { 0 });
    prefs_push_kv(out, "show_remaining", if clamped.show_remaining { 1 } else { 0 });
    prefs_push_kv(out, "analyzer_open", if clamped.analyzer_open { 1 } else { 0 });
    prefs_push_kv(out, "scope_mode", clamped.scope_mode);
}

fn prefs_apply_kv(p: PersistedPrefs&, key: const u8[:], val: i64) {
    if key == "volume_pct" { p.volume_pct = val as! i32; }
    else if key == "muted" { p.muted = val != 0; }
    else if key == "loop" { p.loop_enabled = val != 0; }
    else if key == "sub_enabled" { p.sub_enabled = val != 0; }
    else if key == "show_remaining" { p.show_remaining = val != 0; }
    else if key == "analyzer_open" { p.analyzer_open = val != 0; }
    else if key == "scope_mode" { p.scope_mode = val as! i32; }
}

fn prefs_parse_line(p: PersistedPrefs&, line: const u8[:]) -> bool {
    guard line.len > 0 && line[0] != '#' else { return false; }
    var eq: i64 = -1;
    for i in line.len {
        if line[i] == '=' {
            eq = i;
            break;
        }
    }
    guard eq > 0 && eq + 1 < line.len else { return false; }
    let val, ok = resume_parse_i64(line[eq + 1..line.len]);
    guard ok else { return false; }
    prefs_apply_kv(p, line[0..eq], val);
    return true;
}

// Parses serialized `key=int\n` lines into `p`, returning the count of valid entries applied.
fn prefs_parse(p: PersistedPrefs&, src: const u8[:]) -> i64 {
    p = PersistedPrefs { .. };
    var pos:     i64 = 0;
    var applied: i64 = 0;
    loop {
        let line, has = resume_next_line(src, pos);
        if !has { break; }
        if prefs_parse_line(p, line) { applied += 1; }
    }
    prefs_clamp(p);
    return applied;
}

// Parses serialized `<pos_us>\t<path>` lines into `st`, returning the resulting entry count.
fn resume_parse(st: ResumeStore&, src: const u8[:]) -> i64 {
    resume_clear(st);
    var pos: i64 = 0;
    loop {
        let line, has = resume_next_line(src, pos);
        if !has { break; }
        resume_parse_line(st, line);
    }
    return st.entries.len;
}
