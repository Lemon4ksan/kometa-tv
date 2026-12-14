// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Pure Sans-IO directory playlist builder, navigation cursor, and clipboard path normalizer.
namespace kometa_av;

import std;

// Byte range `[start, end)` into `MediaPlaylist.paths` for one playlist entry.
struct PlaylistSpan {
    start: i64 = 0,
    end:   i64 = 0,
}

// Flat-backed ordered media playlist with zero-copy path spans and active index cursor.
root struct MediaPlaylist {
    paths:   u8[>..]           = [],
    items:   PlaylistSpan[>..] = [],
    cur_idx: i64               = 0,
}

fn pl_is_sep(b: u8) -> bool {
    return b == '/' || b == '\\';
}

fn pl_is_space(b: u8) -> bool {
    return b == ' ' || b == '\t' || b == '\r' || b == '\n';
}

fn pl_ascii_lower(b: u8) -> u8 {
    if b >= 'A' && b <= 'Z' { return b + 32; }
    return b;
}

fn pl_norm_path_byte(b: u8) -> u8 {
    if b == '\\' { return '/'; }
    return pl_ascii_lower(b);
}

fn pl_has_backslash(s: const u8[:]) -> bool {
    for b in s {
        if b == '\\' { return true; }
    }
    return false;
}

fn pl_skip_leading_seps(s: const u8[:]) -> const u8[:] {
    var start: i64 = 0;
    for _ in s.len {
        guard start < s.len && pl_is_sep(s[start]) else { break; }
        start += 1;
    }
    return s[start..];
}

fn pl_span_slice(buf: const u8[:], start: i64, end: i64) -> const u8[:] {
    guard start >= 0 && start <= buf.len && end >= start && end <= buf.len else {
        return buf[0..0];
    }
    return buf[start..end];
}

fn pl_eq_ci(a: const u8[:], b: const u8[:]) -> bool {
    guard a.len == b.len else { return false; }
    for i in a.len {
        if pl_ascii_lower(a[i]) != pl_ascii_lower(b[i]) { return false; }
    }
    return true;
}

fn pl_eq_ci_path(a: const u8[:], b: const u8[:]) -> bool {
    guard a.len == b.len else { return false; }
    for i in a.len {
        if pl_norm_path_byte(a[i]) != pl_norm_path_byte(b[i]) { return false; }
    }
    return true;
}

fn pl_cmp_bytes_ci(a: const u8[:], b: const u8[:], n: i64) -> i64 {
    guard n >= 0 && n <= a.len && n <= b.len else { return 0; }
    for i in n {
        let ca = pl_ascii_lower(a[i]);
        let cb = pl_ascii_lower(b[i]);
        if ca != cb { return if ca < cb { -1 } else { 1 }; }
    }
    return 0;
}

fn pl_cmp_bytes_exact(a: const u8[:], b: const u8[:], n: i64) -> i64 {
    guard n >= 0 && n <= a.len && n <= b.len else { return 0; }
    for i in n {
        if a[i] != b[i] { return if a[i] < b[i] { -1 } else { 1 }; }
    }
    return 0;
}

fn pl_cmp_ci(a: const u8[:], b: const u8[:]) -> i64 {
    let n = if a.len < b.len { a.len } else { b.len };
    let c = pl_cmp_bytes_ci(a, b, n);
    if c != 0 { return c; }
    if a.len != b.len { return if a.len < b.len { -1 } else { 1 }; }
    return pl_cmp_bytes_exact(a, b, n);
}

fn pl_is_ext4(ext: const u8[:]) -> bool {
    return pl_eq_ci(ext, ".mp4") || pl_eq_ci(ext, ".m4v") || pl_eq_ci(ext, ".mov") ||
        pl_eq_ci(ext, ".mkv") || pl_eq_ci(ext, ".ivf") || pl_eq_ci(ext, ".264") ||
        pl_eq_ci(ext, ".gif") || pl_eq_ci(ext, ".png");
}

fn pl_is_ext5(ext: const u8[:]) -> bool {
    return pl_eq_ci(ext, ".webm") || pl_eq_ci(ext, ".h264") ||
        pl_eq_ci(ext, ".apng") || pl_eq_ci(ext, ".webp");
}

// Returns true when `path` ends with a supported media or image file extension (case-insensitive).
fn playlist_is_media_ext(path: const u8[:]) -> bool {
    let n = path.len;
    guard n >= 5 else { return false; }
    var base_start: i64 = 0;
    var dot:        i64 = -1;
    for i in n {
        let b = path[i];
        if pl_is_sep(b) {
            base_start = i + 1;
            dot = -1;
        } else if b == '.' {
            dot = i;
        }
    }
    guard dot > base_start && dot < n else { return false; }
    let ext = path[dot..];
    if ext.len == 4 { return pl_is_ext4(ext); }
    if ext.len == 5 { return pl_is_ext5(ext); }
    return false;
}

// Extracts the parent directory of `path` into `out`, returning false when `path` has no parent.
fn playlist_parent_dir(path: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var end: i64 = 0;
    for i in path.len {
        if !pl_is_sep(path[i]) { end = i + 1; }
    }
    // Pure root (`/` or `C:\` / `C:/`) has no parent directory above it.
    guard end > 0 && end <= path.len && !(end == 2 && path[1] == ':') else { return false; }

    var sep: i64 = -1;
    for i in end {
        if pl_is_sep(path[i]) { sep = i; }
    }
    guard sep >= 0 && sep < end else { return false; }

    var keep = sep;
    if sep == 0 || (sep == 2 && path[1] == ':') {
        keep = sep + 1;
    }
    guard keep > 0 && keep <= path.len else { return false; }
    out.append(path[0..keep]);
    return out.len > 0;
}

// Joins directory `dir` and entry `name` into `out`, normalizing separator duplication.
fn playlist_join_path(dir: const u8[:], name: const u8[:], out: u8[>..]&) {
    out.clear();
    if dir.len == 0 {
        out.append(name);
        return;
    }
    let tail = pl_skip_leading_seps(name);
    out.append(dir);
    if tail.len == 0 { return; }
    if !pl_is_sep(dir[dir.len - 1]) {
        out.push(if pl_has_backslash(dir) { '\\' } else { '/' });
    }
    out.append(tail);
}

// Resets `pl` to empty and resets `cur_idx` to `0`.
fn playlist_clear(pl: MediaPlaylist&) {
    pl.paths.clear();
    pl.items.clear();
    pl.cur_idx = 0;
}

// Appends non-empty `path` to `pl` and returns its new index, or `-1` if `path` is empty.
fn playlist_push(pl: MediaPlaylist&, path: const u8[:]) -> i64 {
    guard path.len > 0 else { return -1; }
    let start = pl.paths.len;
    pl.paths.append(path);
    let end = pl.paths.len;
    let idx = pl.items.len;
    pl.items.push(PlaylistSpan { start: start, end: end });
    return idx;
}

// Returns the number of entries in `pl`.
fn playlist_count(pl: const MediaPlaylist&) -> i64 {
    return pl.items.len;
}

// Returns a zero-copy path slice for entry `idx`, or an empty slice when out of bounds.
fn playlist_item_at(pl: const MediaPlaylist&, idx: i64) -> const u8[:] {
    guard idx >= 0 && idx < pl.items.len else { return pl.paths[0..0]; }
    let sp .= pl.items[idx];
    return pl_span_slice(pl.paths[..], sp.start, sp.end);
}

// Returns the active playlist item slice, or an empty slice when `pl` is empty or `cur_idx` is invalid.
fn playlist_current(pl: const MediaPlaylist&) -> const u8[:] {
    return playlist_item_at(pl, pl.cur_idx);
}

fn pl_sift_gap(pl: MediaPlaylist&, i: i64, gap: i64) {
    let n = pl.items.len;
    guard gap > 0 && i >= gap && i < n else { return; }
    let tmp = pl.items[i];
    let tmp_s = pl_span_slice(pl.paths[..], tmp.start, tmp.end);
    var j = i;
    while j >= gap && j < n {
        let p_idx = j - gap;
        guard p_idx >= 0 && p_idx < n else { break; }
        let prev = pl.items[p_idx];
        let prev_s = pl_span_slice(pl.paths[..], prev.start, prev.end);
        if pl_cmp_ci(prev_s, tmp_s) <= 0 { break; }
        pl.items[j] = prev;
        j = p_idx;
    }
    if j >= 0 && j < n {
        pl.items[j] = tmp;
    }
}

fn pl_sort_items_ci(pl: MediaPlaylist&) {
    let n = pl.items.len;
    guard n > 1 else { return; }
    var gap = n / 2;
    while gap > 0 {
        for i in gap..n {
            pl_sift_gap(pl, i, gap);
        }
        gap /= 2;
    }
}

fn pl_find_path(pl: const MediaPlaylist&, target: const u8[:]) -> i64 {
    guard target.len > 0 else { return -1; }
    let n = pl.items.len;
    for i in n {
        let sp .= pl.items[i];
        let s = pl_span_slice(pl.paths[..], sp.start, sp.end);
        if s == target { return i; }
    }
    for i in n {
        let sp .= pl.items[i];
        let s = pl_span_slice(pl.paths[..], sp.start, sp.end);
        if pl_eq_ci_path(s, target) { return i; }
    }
    return -1;
}

fn pl_push_listing_line(
    pl:      MediaPlaylist&,
    dir:     const u8[:],
    line:    const u8[:],
    scratch: u8[>..]&,
) {
    var end = line.len;
    if end > 0 && line[end - 1] == '\r' { end -= 1; }
    let name = line[0..end];
    guard name.len > 0 && playlist_is_media_ext(name) else { return; }
    playlist_join_path(dir, name, scratch);
    playlist_push(pl, scratch[..]);
}

fn pl_select_or_insert_active(pl: MediaPlaylist&, active_path: const u8[:]) -> i64 {
    guard active_path.len > 0 else {
        pl.cur_idx = 0;
        return if pl.items.len > 0 { 0 } else { -1 };
    }
    var found = pl_find_path(pl, active_path);
    if found < 0 {
        playlist_push(pl, active_path);
        pl_sort_items_ci(pl);
        found = pl_find_path(pl, active_path);
    }
    pl.cur_idx = if found >= 0 { found } else { 0 };
    return pl.cur_idx;
}

// Parses `os::list_dir` output (`\n`/`\r\n`), filters media files, sorts case-insensitively,
// and selects `active_path` (inserting it if absent). Returns active index, or `-1` if empty.
fn playlist_from_dir_listing(
    pl:          MediaPlaylist&,
    dir:         const u8[:],
    raw_listing: const u8[:],
    active_path: const u8[:],
) -> i64 {
    playlist_clear(pl);
    var full:       u8[>..] = [];
    var line_start: i64     = 0;
    let total = raw_listing.len;
    for i in total + 1 {
        if i == total || raw_listing[i] == '\n' {
            if line_start >= 0 && line_start <= i && i <= total {
                pl_push_listing_line(pl, dir, raw_listing[line_start..i], full);
            }
            line_start = i + 1;
        }
    }
    pl_sort_items_ci(pl);
    return pl_select_or_insert_active(pl, active_path);
}

// Advances `pl.cur_idx` by `delta` (wrapping modulo count when `wrap` is true).
// Returns true when `cur_idx` changes to another valid entry.
fn playlist_step(pl: MediaPlaylist&, delta: i64, wrap: bool) -> bool {
    let n = pl.items.len;
    guard n > 1 && delta != 0 else { return false; }
    var cur = pl.cur_idx;
    if cur < 0 || cur >= n { cur = 0; }
    if wrap {
        let d = delta % n;
        var next = (cur + d) % n;
        if next < 0 { next += n; }
        guard next != cur else { return false; }
        pl.cur_idx = next;
        return true;
    }
    if delta > 0 {
        guard delta <= n - 1 - cur else { return false; }
        pl.cur_idx = cur + delta;
        return true;
    }
    guard delta >= -cur else { return false; }
    pl.cur_idx = cur + delta;
    return true;
}

fn pl_trim_ws_span(raw: const u8[:], start: i64, end: i64) -> i64, i64 {
    var lo = start;
    var hi = end;
    for _ in raw.len {
        guard lo >= 0 && hi <= raw.len && lo < hi else { return lo, hi; }
        if pl_is_space(raw[lo]) {
            lo += 1;
        } else if pl_is_space(raw[hi - 1]) {
            hi -= 1;
        } else {
            return lo, hi;
        }
    }
    return lo, hi;
}

fn pl_hex_nibble(b: u8) -> i32 {
    if b >= '0' && b <= '9' { return b - '0'; }
    let lo = pl_ascii_lower(b);
    if lo >= 'a' && lo <= 'f' { return lo - 'a' + 10; }
    return -1;
}

fn pl_is_ascii_alpha(b: u8) -> bool {
    let lo = pl_ascii_lower(b);
    return lo >= 'a' && lo <= 'z';
}

fn pl_starts_with_ci(s: const u8[:], pat: const u8[:]) -> bool {
    guard s.len >= pat.len else { return false; }
    for i in pat.len {
        if pl_ascii_lower(s[i]) != pl_ascii_lower(pat[i]) { return false; }
    }
    return true;
}

fn pl_decode_pct_byte(s: const u8[:], i: i64) -> u8, bool {
    guard i >= 0 && i + 2 < s.len && s[i] == '%' else { return 0, false; }
    let hi_n = pl_hex_nibble(s[i + 1]);
    let lo_n = pl_hex_nibble(s[i + 2]);
    guard hi_n >= 0 && lo_n >= 0 else { return 0, false; }
    return (hi_n * 16 + lo_n) as! u8, true;
}

fn pl_uri_body_offset(s: const u8[:]) -> i64 {
    var off: i64 = 7;
    if s.len >= 16 && pl_starts_with_ci(s[7..], "localhost/") {
        off = 16;
    }
    if off + 3 < s.len && s[off] == '/' && pl_is_ascii_alpha(s[off + 1]) && s[off + 2] == ':' {
        off += 1;
    }
    return off;
}

fn pl_append_uri_path(tmp: const u8[:], out: u8[>..]&) {
    let win_drive = tmp.len >= 2 && pl_is_ascii_alpha(tmp[0]) && tmp[1] == ':';
    for b in tmp {
        out.push(if win_drive && b == '/' { '\\' } else { b });
    }
}

fn pl_decode_file_uri(s: const u8[:], out: u8[>..]&) -> bool {
    guard pl_starts_with_ci(s, "file://") else { return false; }
    let off = pl_uri_body_offset(s);
    guard off >= 7 && off < s.len else { return false; }

    var tmp:        u8[>..] = [];
    var skip_until: i64     = off;
    for i in off..s.len {
        if i < skip_until { continue; }
        let dec, ok = pl_decode_pct_byte(s, i);
        if ok {
            tmp.push(dec);
            skip_until = i + 3;
        } else {
            tmp.push(s[i]);
        }
    }
    guard tmp.len > 0 else { return false; }
    pl_append_uri_path(tmp[..], out);
    return out.len > 0;
}

// Normalizes a clipboard path or `file://` URI by trimming ASCII whitespace/newlines and surrounding `"` / `'`.
// Returns false and clears `out` when the normalized path is empty.
fn playlist_normalize_clipboard_path(raw: const u8[:], out: u8[>..]&) -> bool {
    out.clear();
    var lo: i64 = 0;
    var hi: i64 = raw.len;
    for _ in raw.len {
        let nl, nh = pl_trim_ws_span(raw, lo, hi);
        lo = nl;
        hi = nh;
        guard lo >= 0 && hi <= raw.len && lo < hi && hi - lo >= 2 else { break; }
        let has_pair = raw[lo] == raw[hi - 1] && (raw[lo] == '"' || raw[lo] == '\'');
        guard has_pair else { break; }
        lo += 1;
        hi -= 1;
    }
    guard lo >= 0 && hi <= raw.len && lo < hi else { return false; }
    let slice = raw[lo..hi];
    if pl_decode_file_uri(slice, out) {
        return true;
    }
    out.append(slice);
    return true;
}

fn pl_find_line_end(raw: const u8[:], start: i64) -> i64 {
    for idx in start..raw.len {
        if raw[idx] == '\n' || raw[idx] == '\r' { return idx; }
    }
    return raw.len;
}

// Extracts the next non-empty line from `raw` starting at `pos`, advancing `pos` past line break.
fn playlist_extract_next_path_line(raw: const u8[:], pos: i64&, out: u8[>..]&) -> bool {
    out.clear();
    for _ in raw.len {
        guard pos >= 0 && pos < raw.len else { return false; }
        if raw[pos] == '\n' || raw[pos] == '\r' {
            pos += 1;
            continue;
        }
        let start = pos;
        let stop = pl_find_line_end(raw, start);
        pos = stop;
        let lo, hi = pl_trim_ws_span(raw, start, stop);
        if lo < hi {
            out.append(raw[lo..hi]);
            return true;
        }
    }
    return false;
}
