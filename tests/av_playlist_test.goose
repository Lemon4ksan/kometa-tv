// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av playlist tests ok

import std;
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.2.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import av from "../av";

fn test_media_extensions() {
    let valid = [
        "clip.mp4",
        "CLIP.MP4",
        "video.m4v",
        "video.M4V",
        "movie.mov",
        "movie.Mov",
        "film.mkv",
        "film.MKV",
        "loop.webm",
        "loop.WebM",
        "raw.ivf",
        "raw.IVF",
        "stream.h264",
        "stream.H264",
        "stream.264",
        "anim.gif",
        "anim.GIF",
        "anim.apng",
        "anim.APNG",
        "frame.png",
        "frame.PNG",
        "img.webp",
        "img.WebP",
        "C:\\Videos\\dir.txt\\sample.MP4",
        "/tmp/dir.mp4/a.b.c.webm",
    ];
    for i in valid.len {
        assert(kometa_av::playlist_is_media_ext(valid[i]));
    }

    let invalid = [
        "",
        "clip",
        ".mp4",
        "dir/.mp4",
        "dir.mp4/readme",
        "dir.mp4/readme.txt",
        "clip.mp4/",
        "clip.mp4\\",
        "audio.mp3",
        "audio.wav",
        "notes.txt",
        "photo.jpg",
        "photo.jpeg",
        "movie.avi",
        "clip.mp4x",
        "clipmp4",
        "clip.",
    ];
    for i in invalid.len {
        assert(!kometa_av::playlist_is_media_ext(invalid[i]));
    }
}

fn test_parent_dir_and_join_path() {
    var out: u8[>..] = [];

    assert(kometa_av::playlist_parent_dir("/home/user/clip.mp4", out));
    assert(out[..] == "/home/user");
    assert(kometa_av::playlist_parent_dir("/clip.mp4", out));
    assert(out[..] == "/");
    assert(kometa_av::playlist_parent_dir("dir/sub/clip.mp4", out));
    assert(out[..] == "dir/sub");
    assert(kometa_av::playlist_parent_dir("dir/sub/", out));
    assert(out[..] == "dir");

    assert(kometa_av::playlist_parent_dir("C:\\videos\\clip.mp4", out));
    assert(out[..] == "C:\\videos");
    assert(kometa_av::playlist_parent_dir("C:\\clip.mp4", out));
    assert(out[..] == "C:\\");
    assert(kometa_av::playlist_parent_dir("C:/clip.mp4", out));
    assert(out[..] == "C:/");
    assert(kometa_av::playlist_parent_dir("\\\\srv\\share\\clip.mp4", out));
    assert(out[..] == "\\\\srv\\share");

    assert(!kometa_av::playlist_parent_dir("", out) && out.len == 0);
    assert(!kometa_av::playlist_parent_dir("clip.mp4", out) && out.len == 0);
    assert(!kometa_av::playlist_parent_dir("/", out) && out.len == 0);
    assert(!kometa_av::playlist_parent_dir("///", out) && out.len == 0);
    assert(!kometa_av::playlist_parent_dir("C:\\", out) && out.len == 0);
    assert(!kometa_av::playlist_parent_dir("C:/", out) && out.len == 0);
    assert(!kometa_av::playlist_parent_dir("C:", out) && out.len == 0);

    kometa_av::playlist_join_path("", "a.mp4", out);
    assert(out[..] == "a.mp4");
    kometa_av::playlist_join_path("dir", "a.mp4", out);
    assert(out[..] == "dir/a.mp4");
    kometa_av::playlist_join_path("dir/", "a.mp4", out);
    assert(out[..] == "dir/a.mp4");
    kometa_av::playlist_join_path("dir/", "/a.mp4", out);
    assert(out[..] == "dir/a.mp4");
    kometa_av::playlist_join_path("C:\\vid", "a.mp4", out);
    assert(out[..] == "C:\\vid\\a.mp4");
    kometa_av::playlist_join_path("C:\\vid\\", "a.mp4", out);
    assert(out[..] == "C:\\vid\\a.mp4");
    kometa_av::playlist_join_path("C:\\", "a.mp4", out);
    assert(out[..] == "C:\\a.mp4");
    kometa_av::playlist_join_path("C:\\vid", "", out);
    assert(out[..] == "C:\\vid");
}

fn test_playlist_ops_and_step() {
    var pl = kometa_av::MediaPlaylist { .. };
    assert(kometa_av::playlist_count(pl) == 0);
    assert(kometa_av::playlist_current(pl).len == 0);
    assert(kometa_av::playlist_item_at(pl, 0).len == 0);
    assert(kometa_av::playlist_item_at(pl, -1).len == 0);
    assert(!kometa_av::playlist_step(pl, 1, true));

    assert(kometa_av::playlist_push(pl, "") == -1);
    assert(kometa_av::playlist_count(pl) == 0);

    assert(kometa_av::playlist_push(pl, "one.mp4") == 0);
    assert(kometa_av::playlist_count(pl) == 1);
    assert(!kometa_av::playlist_step(pl, 1, false));
    assert(!kometa_av::playlist_step(pl, 1, true));

    assert(kometa_av::playlist_push(pl, "two.webm") == 1);
    assert(kometa_av::playlist_push(pl, "three.mkv") == 2);
    assert(kometa_av::playlist_count(pl) == 3);
    assert(kometa_av::playlist_current(pl) == "one.mp4");
    assert(kometa_av::playlist_item_at(pl, 1) == "two.webm");
    assert(kometa_av::playlist_item_at(pl, 2) == "three.mkv");
    assert(kometa_av::playlist_item_at(pl, 3).len == 0);

    // Non-wrapping boundaries.
    assert(!kometa_av::playlist_step(pl, 0, true));
    assert(!kometa_av::playlist_step(pl, -1, false));
    assert(pl.cur_idx == 0);
    assert(kometa_av::playlist_step(pl, 1, false));
    assert(pl.cur_idx == 1 && kometa_av::playlist_current(pl) == "two.webm");
    assert(kometa_av::playlist_step(pl, 1, false));
    assert(pl.cur_idx == 2 && kometa_av::playlist_current(pl) == "three.mkv");
    assert(!kometa_av::playlist_step(pl, 1, false));
    assert(pl.cur_idx == 2);

    // Wrapping forward and backward, including multi-step negative wrap.
    assert(kometa_av::playlist_step(pl, 1, true));
    assert(pl.cur_idx == 0 && kometa_av::playlist_current(pl) == "one.mp4");
    assert(kometa_av::playlist_step(pl, -1, true));
    assert(pl.cur_idx == 2 && kometa_av::playlist_current(pl) == "three.mkv");
    assert(kometa_av::playlist_step(pl, -4, true));
    assert(pl.cur_idx == 1 && kometa_av::playlist_current(pl) == "two.webm");

    kometa_av::playlist_clear(pl);
    assert(kometa_av::playlist_count(pl) == 0 && pl.cur_idx == 0);
    assert(kometa_av::playlist_current(pl).len == 0);
}

fn test_from_dir_listing() {
    var pl = kometa_av::MediaPlaylist { .. };
    let listing = "notes.txt\r\nZeta.MP4\r\n\nalpha.webm\nthumb.jpg\r\nbeta.MKV\r\n.mp4\nA_file.png\n";

    // Exact match in sorted order.
    let idx = kometa_av::playlist_from_dir_listing(pl, "C:\\vid", listing, "C:\\vid\\beta.MKV");
    assert(idx == 2 && pl.cur_idx == 2);
    assert(kometa_av::playlist_count(pl) == 4);
    assert(kometa_av::playlist_item_at(pl, 0) == "C:\\vid\\A_file.png");
    assert(kometa_av::playlist_item_at(pl, 1) == "C:\\vid\\alpha.webm");
    assert(kometa_av::playlist_item_at(pl, 2) == "C:\\vid\\beta.MKV");
    assert(kometa_av::playlist_item_at(pl, 3) == "C:\\vid\\Zeta.MP4");
    assert(kometa_av::playlist_current(pl) == "C:\\vid\\beta.MKV");

    // Case-insensitive + slash-insensitive active match does not duplicate entry.
    let ci_idx = kometa_av::playlist_from_dir_listing(pl, "C:\\vid", listing, "C:/vid/zeta.mp4");
    assert(ci_idx == 3 && kometa_av::playlist_count(pl) == 4);

    // Missing active_path is inserted in sorted position.
    let ins_idx = kometa_av::playlist_from_dir_listing(pl, "C:\\vid", listing, "C:\\vid\\mid.ivf");
    assert(ins_idx == 3 && kometa_av::playlist_count(pl) == 5);
    assert(kometa_av::playlist_item_at(pl, 3) == "C:\\vid\\mid.ivf");
    assert(kometa_av::playlist_current(pl) == "C:\\vid\\mid.ivf");

    // Empty listing with active_path yields single-entry playlist.
    let single_idx = kometa_av::playlist_from_dir_listing(pl, "C:\\vid", "", "C:\\vid\\only.dat");
    assert(single_idx == 0 && kometa_av::playlist_count(pl) == 1);
    assert(kometa_av::playlist_current(pl) == "C:\\vid\\only.dat");

    // Empty listing and empty active_path yields empty playlist.
    let empty_idx = kometa_av::playlist_from_dir_listing(pl, "C:\\vid", "readme.txt\n", "");
    assert(empty_idx == -1 && kometa_av::playlist_count(pl) == 0);
    assert(kometa_av::playlist_current(pl).len == 0);

    // Non-empty listing with empty active_path selects index 0.
    let no_act_idx = kometa_av::playlist_from_dir_listing(pl, "/media", "b.mp4\na.mp4", "");
    assert(no_act_idx == 0 && kometa_av::playlist_count(pl) == 2);
    assert(kometa_av::playlist_current(pl) == "/media/a.mp4");
}

fn test_normalize_clipboard_path() {
    var out: u8[>..] = [];

    assert(kometa_av::playlist_normalize_clipboard_path("  \"C:\\My Videos\\clip.mp4\" \r\n", out));
    assert(out[..] == "C:\\My Videos\\clip.mp4");

    assert(kometa_av::playlist_normalize_clipboard_path("\t'/tmp/hello world.webm'\n", out));
    assert(out[..] == "/tmp/hello world.webm");

    assert(kometa_av::playlist_normalize_clipboard_path("  \"'/nested/clip.mkv'\"  ", out));
    assert(out[..] == "/nested/clip.mkv");

    assert(kometa_av::playlist_normalize_clipboard_path("  plain.gif\r\n", out));
    assert(out[..] == "plain.gif");

    // Unmatched quotes are preserved rather than mangled.
    assert(kometa_av::playlist_normalize_clipboard_path("\"unmatched.mp4", out));
    assert(out[..] == "\"unmatched.mp4");
    assert(kometa_av::playlist_normalize_clipboard_path("it's.mp4", out));
    assert(out[..] == "it's.mp4");

    assert(!kometa_av::playlist_normalize_clipboard_path("", out) && out.len == 0);
    assert(!kometa_av::playlist_normalize_clipboard_path("   \t\r\n ", out) && out.len == 0);
    assert(!kometa_av::playlist_normalize_clipboard_path("\"\"", out) && out.len == 0);
    assert(!kometa_av::playlist_normalize_clipboard_path("  '  ' \n", out) && out.len == 0);
}

fn main() {
    test_media_extensions();
    test_parent_dir_and_join_path();
    test_playlist_ops_and_step();
    test_from_dir_listing();
    test_normalize_clipboard_path();
    print("av playlist tests ok\n");
}
