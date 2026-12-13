// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure Sans-IO SRT and WebVTT subtitle parser, cleaner, and active-cue lookup.
namespace kometa_av;

const SUB_MAX_HOURS:    i64 = 2_000_000_000;
const SUB_MAX_SEC:      i64 = 9_000_000_000_000;
const SUB_MAX_CUES_OUT: i64 = 2;

// Single parsed subtitle cue referencing UTF-8 bytes in `SubtitleTrack.text_pool`.
struct SubCue {
    start_us: i64 = 0,
    end_us:   i64 = 0,
    text_off: i64 = 0,
    text_len: i64 = 0,
}

// Parsed subtitle track with cues sorted by `start_us`.
root struct SubtitleTrack {
    loaded:    bool        = false,
    cues:      SubCue[>..] = [],
    text_pool: u8[>..]     = [],
}

enum SubParseState {
    Seek,
    Skip,
    Cue,
}

fn sub_is_space(b: u8) -> bool {
    return b == ' ' || b == '\t' || b == '\r' || b == '\n';
}

fn sub_is_blank_line(line: const u8[:]) -> bool {
    for i in line.len {
        let ch = line[i];
        if ch != ' ' && ch != '\t' && ch != '\r' {
            return false;
        }
    }
    return true;
}

fn sub_trim_ws(s: const u8[:]) -> const u8[:] {
    let n = s.len;
    var lo: i64 = 0;
    loop {
        if lo >= n || !sub_is_space(s[lo]) { break; }
        lo += 1;
    }
    var hi = n;
    loop {
        if hi <= lo || !sub_is_space(s[hi - 1]) { break; }
        hi -= 1;
    }
    return s[lo..hi];
}

fn sub_has_keyword(line: const u8[:], kw: const u8[:]) -> bool {
    guard line.len >= kw.len else { return false; }
    for i in kw.len {
        if line[i] != kw[i] { return false; }
    }
    if line.len == kw.len { return true; }
    return line[kw.len] == ' ' || line[kw.len] == '\t';
}

fn sub_parse_digits(s: const u8[:]) -> i64, bool {
    guard s.len > 0 && s.len <= 12 else { return 0, false; }
    var val: i64 = 0;
    for i in s.len {
        let ch = s[i];
        guard ch >= '0' && ch <= '9' else { return 0, false; }
        let d: i64 = ch - '0';
        val = val * 10 + d;
    }
    return val, true;
}

fn sub_parse_frac_us(s: const u8[:]) -> i64, bool {
    guard s.len > 0 else { return 0, false; }
    var us:     i64 = 0;
    var weight: i64 = 100_000;
    for i in s.len {
        let ch = s[i];
        guard ch >= '0' && ch <= '9' else { return 0, false; }
        if weight > 0 {
            let d: i64 = ch - '0';
            us += d * weight;
            weight /= 10;
        }
    }
    return us, true;
}

fn sub_find_colons(hms: const u8[:]) -> i64, i64, bool {
    var c1: i64 = -1;
    var c2: i64 = -1;
    for i in hms.len {
        if hms[i] != ':' { continue; }
        if c1 < 0 { c1 = i; }
        else if c2 < 0 { c2 = i; }
        else { return -1, -1, false; }
    }
    return c1, c2, c1 > 0;
}

fn sub_parse_hms(hms: const u8[:]) -> i64, bool {
    let c1, c2, c_ok = sub_find_colons(hms);
    guard c_ok else { return 0, false; }
    if c2 < 0 {
        let mm, m_ok = sub_parse_digits(hms[0..c1]);
        let ss, s_ok = sub_parse_digits(hms[c1 + 1..hms.len]);
        guard m_ok && s_ok && mm < 60 && ss < 60 else { return 0, false; }
        return mm * 60 + ss, true;
    }
    let hh, h_ok = sub_parse_digits(hms[0..c1]);
    let mm, m_ok = sub_parse_digits(hms[c1 + 1..c2]);
    let ss, s_ok = sub_parse_digits(hms[c2 + 1..hms.len]);
    guard h_ok && m_ok && s_ok && hh <= SUB_MAX_HOURS && mm < 60 && ss < 60 else {
        return 0, false;
    }
    return hh * 3600 + mm * 60 + ss, true;
}

fn sub_find_tag_end(raw: const u8[:], start: i64, open_ch: u8) -> i64 {
    let close_ch: u8 = if open_ch == '<' { '>' } else { '}' };
    let n = raw.len;
    guard start >= 0 && start + 1 < n else { return -1; }
    for j in (start + 1)..n {
        let ch = raw[j];
        if ch == close_ch { return j; }
        if ch == '\n' { return -1; }
    }
    return -1;
}

fn sub_next_line(src: const u8[:], pos: i64&) -> const u8[:], bool {
    let n = src.len;
    guard pos >= 0 && pos < n else { return src[0..0], false; }
    let start = pos;
    var end_idx = n;
    for i in start..n {
        if src[i] == '\n' {
            end_idx = i;
            pos = i + 1;
            break;
        }
    }
    if end_idx == n {
        pos = n;
    }
    var trim_end = end_idx;
    if trim_end > start && src[trim_end - 1] == '\r' {
        trim_end -= 1;
    }
    return src[start..trim_end], true;
}

fn sub_find_arrow(line: const u8[:]) -> i64 {
    guard line.len >= 3 else { return -1; }
    for i in (line.len - 2) {
        if line[i] == '-' && line[i + 1] == '-' && line[i + 2] == '>' {
            return i;
        }
    }
    return -1;
}

fn sub_first_token(s: const u8[:]) -> const u8[:] {
    let n = s.len;
    var lo: i64 = 0;
    loop {
        if lo >= n || (s[lo] != ' ' && s[lo] != '\t') { break; }
        lo += 1;
    }
    var hi = lo;
    loop {
        if hi >= n || s[hi] == ' ' || s[hi] == '\t' { break; }
        hi += 1;
    }
    return s[lo..hi];
}

fn sub_parse_timing_line(line: const u8[:]) -> i64, i64, bool {
    let arrow = sub_find_arrow(line);
    guard arrow > 0 && arrow + 3 <= line.len else { return 0, 0, false; }
    let start_us, s_ok = sub_parse_timestamp(line[0..arrow]);
    let end_tok = sub_first_token(line[arrow + 3..line.len]);
    let end_us, e_ok = sub_parse_timestamp(end_tok);
    guard s_ok && e_ok && end_us >= start_us else { return 0, 0, false; }
    return start_us, end_us, true;
}

fn sub_append_cue_line(tr: SubtitleTrack&, cue_off: i64, line: const u8[:]) {
    let prev_len = tr.text_pool.len;
    let need_nl = prev_len > cue_off;
    if need_nl {
        tr.text_pool.push('\n');
    }
    sub_append_clean_text(line, tr.text_pool);
    if need_nl && tr.text_pool.len == prev_len + 1 {
        tr.text_pool.resize(prev_len);
    }
}

fn sub_commit_cue(tr: SubtitleTrack&, start_us: i64, end_us: i64, cue_off: i64) {
    let text_len = tr.text_pool.len - cue_off;
    if text_len <= 0 {
        if cue_off >= 0 && cue_off < tr.text_pool.len {
            tr.text_pool.resize(cue_off);
        }
        return;
    }
    tr.cues.push(SubCue {
        start_us: start_us,
        end_us:   end_us,
        text_off: cue_off,
        text_len: text_len,
    });
}

fn sub_sort_cues(cues: SubCue[>..]&) {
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

fn sub_is_skip_header(trimmed: const u8[:]) -> bool {
    return sub_has_keyword(trimmed, "WEBVTT") || sub_has_keyword(trimmed, "NOTE") ||
        sub_has_keyword(trimmed, "STYLE") || sub_has_keyword(trimmed, "REGION");
}

fn sub_handle_seek_line(
    tr:        SubtitleTrack&,
    state:     SubParseState&,
    cue_start: i64&,
    cue_end:   i64&,
    cue_off:   i64&,
    line:      const u8[:],
) {
    if sub_is_blank_line(line) { return; }
    let trimmed = sub_trim_ws(line);
    if sub_is_skip_header(trimmed) {
        state = SubParseState.Skip;
        return;
    }
    guard sub_find_arrow(trimmed) >= 0 else { return; }
    let s_us, e_us, t_ok = sub_parse_timing_line(trimmed);
    if t_ok {
        cue_start = s_us;
        cue_end = e_us;
        cue_off = tr.text_pool.len;
        state = SubParseState.Cue;
    } else {
        state = SubParseState.Skip;
    }
}

fn sub_handle_cue_line(
    tr:        SubtitleTrack&,
    state:     SubParseState&,
    cue_start: i64&,
    cue_end:   i64&,
    cue_off:   i64&,
    line:      const u8[:],
) {
    if sub_is_blank_line(line) {
        sub_commit_cue(tr, cue_start, cue_end, cue_off);
        state = SubParseState.Seek;
        return;
    }
    let s_us, e_us, t_ok = sub_parse_timing_line(line);
    if t_ok {
        sub_commit_cue(tr, cue_start, cue_end, cue_off);
        cue_start = s_us;
        cue_end = e_us;
        cue_off = tr.text_pool.len;
        return;
    }
    sub_append_cue_line(tr, cue_off, line);
}

fn sub_append_cue_text(
    tr:     const SubtitleTrack&,
    c:      const SubCue&,
    out:    u8[>..]&,
    add_nl: bool,
) -> bool {
    guard c.text_len > 0 && c.text_off >= 0 && c.text_off <= tr.text_pool.len else {
        return false;
    }
    let tail = tr.text_pool[c.text_off..];
    guard c.text_len <= tail.len else { return false; }
    if add_nl { out.push('\n'); }
    out.append(tail[0..c.text_len]);
    return true;
}

fn sub_last_byte(s: const u8[:], from: i64, a: u8, b: u8) -> i64 {
    var idx: i64 = -1;
    guard from >= 0 && from <= s.len else { return -1; }
    for i in from..s.len {
        if s[i] == a || s[i] == b {
            idx = i;
        }
    }
    return idx;
}

// Clears all cues and pooled text in `tr` and marks it unloaded.
fn sub_clear(tr: SubtitleTrack&) {
    tr.loaded = false;
    tr.cues.clear();
    tr.text_pool.clear();
}

// Parses `HH:MM:SS,mmm`, `HH:MM:SS.mmm`, or `MM:SS.mmm` (with variable fractional digits) into microseconds.
fn sub_parse_timestamp(raw: const u8[:]) -> i64, bool {
    let s = sub_trim_ws(raw);
    guard s.len >= 4 else { return 0, false; }
    var sep_idx: i64 = -1;
    for i in s.len {
        if s[i] == '.' || s[i] == ',' {
            sep_idx = i;
            break;
        }
    }
    guard sep_idx > 0 && sep_idx + 1 < s.len else { return 0, false; }
    let sec, h_ok = sub_parse_hms(s[0..sep_idx]);
    let frac_us, f_ok = sub_parse_frac_us(s[sep_idx + 1..s.len]);
    guard h_ok && f_ok && sec >= 0 && sec <= SUB_MAX_SEC else { return 0, false; }
    return sec * 1_000_000 + frac_us, true;
}

// Appends `raw` to `out`, stripping `<...>` HTML and `{...}` SSA/ASS tags while keeping UTF-8 and `\n`.
fn sub_append_clean_text(raw: const u8[:], out: u8[>..]&) {
    var i: i64 = 0;
    loop {
        if i >= raw.len { break; }
        let ch = raw[i];
        if ch == '\r' {
            i += 1;
        } else if ch == '<' || ch == '{' {
            let end_idx = sub_find_tag_end(raw, i, ch);
            if end_idx > i {
                i = end_idx + 1;
            } else {
                out.push(ch);
                i += 1;
            }
        } else {
            out.push(ch);
            i += 1;
        }
    }
}

fn sub_step_line(
    tr:        SubtitleTrack&,
    state:     SubParseState&,
    cue_start: i64&,
    cue_end:   i64&,
    cue_off:   i64&,
    line:      const u8[:],
) {
    if state == SubParseState.Skip {
        if sub_is_blank_line(line) { state = SubParseState.Seek; }
    } else if state == SubParseState.Seek {
        sub_handle_seek_line(tr, state, cue_start, cue_end, cue_off, line);
    } else {
        sub_handle_cue_line(tr, state, cue_start, cue_end, cue_off, line);
    }
}

// Parses SRT or WebVTT bytes into `tr`, sorts cues by `start_us`, and returns the cue count.
fn sub_parse_bytes(tr: SubtitleTrack&, src: const u8[:]) -> i64 {
    sub_clear(tr);
    var pos: i64 = 0;
    if src.len >= 3 && src[0] == 0xEF && src[1] == 0xBB && src[2] == 0xBF {
        pos = 3;
    }
    var state = SubParseState.Seek;
    var cue_start: i64 = 0;
    var cue_end:   i64 = 0;
    var cue_off:   i64 = 0;
    loop {
        let line, ok = sub_next_line(src, pos);
        if !ok { break; }
        sub_step_line(tr, state, cue_start, cue_end, cue_off, line);
    }
    if state == SubParseState.Cue {
        sub_commit_cue(tr, cue_start, cue_end, cue_off);
    }
    sub_sort_cues(tr.cues);
    tr.loaded = tr.cues.len > 0;
    return tr.cues.len;
}

// Finds up to 2 active cues at `pos_us` (`start_us <= pos_us < end_us`) and joins them into `out` with `\n`.
fn sub_find_active(tr: const SubtitleTrack&, pos_us: i64, out: u8[>..]&) -> bool {
    out.clear();
    guard tr.loaded && tr.cues.len > 0 else { return false; }
    var found: i64 = 0;
    for i in tr.cues.len {
        let c .= tr.cues[i];
        if c.start_us > pos_us { break; }
        if pos_us < c.end_us && sub_append_cue_text(tr, c, out, found > 0) {
            found += 1;
        }
        if found >= SUB_MAX_CUES_OUT { break; }
    }
    return found > 0;
}

// Replaces the filename extension of `media_path` with `ext` into `out`; returns false on invalid paths.
fn sub_sidecar_path(media_path: const u8[:], ext: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    guard media_path.len > 0 && ext.len > 0 else { return false; }
    if ext.len == 1 && ext[0] == '.' { return false; }
    let last_sep = sub_last_byte(media_path, 0, '/', '\\');
    let base_start = last_sep + 1;
    guard base_start < media_path.len else { return false; }
    let last_dot = sub_last_byte(media_path, base_start, '.', '.');
    let stem_end = if last_dot > base_start { last_dot } else { media_path.len };
    out.append(media_path[0..stem_end]);
    if ext[0] != '.' {
        out.push('.');
    }
    out.append(ext);
    return true;
}
