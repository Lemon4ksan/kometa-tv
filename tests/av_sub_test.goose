// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av sub tests ok

import std;
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.1.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import av from "../av";

fn bytes_eq(a: const u8[:], b: const u8[:]) -> bool {
    if a.len != b.len { return false; }
    for i in a.len {
        if a[i] != b[i] { return false; }
    }
    return true;
}

fn push_bom(out: u8[>..]&) {
    out.push(0xEF);
    out.push(0xBB);
    out.push(0xBF);
}

fn assert_ts(raw: const u8[:], exp_us: i64, exp_ok: bool) {
    let us, ok = kometa_av::sub_parse_timestamp(raw);
    assert(ok == exp_ok);
    if exp_ok {
        assert(us == exp_us);
    }
}

fn test_sub_parse_timestamp() {
    assert_ts("00:00:00,000", 0, true);
    assert_ts("01:02:03,456", 3_723_456_000, true);
    assert_ts(" 00:00:10,005 ", 10_005_000, true);
    assert_ts("00:01:02.003", 62_003_000, true);
    assert_ts("100:00:00.000", 360_000_000_000, true);
    assert_ts("02:03.456", 123_456_000, true);
    assert_ts("00:05,250", 5_250_000, true);

    // Variable fractional digits.
    assert_ts("00:00:01.5", 1_500_000, true);
    assert_ts("00:00:01.25", 1_250_000, true);
    assert_ts("00:00:01.05", 1_050_000, true);
    assert_ts("00:00:01.123456", 1_123_456, true);
    assert_ts("00:00:01.1234569", 1_123_456, true);

    // Edge invalid / malformed timestamps.
    assert_ts("", 0, false);
    assert_ts("abc", 0, false);
    assert_ts("00:00:01", 0, false);
    assert_ts("00:00:01.", 0, false);
    assert_ts("00:00:01,abc", 0, false);
    assert_ts("00:60:00,000", 0, false);
    assert_ts("00:00:60,000", 0, false);
    assert_ts("60:00.000", 0, false);
    assert_ts(":00.000", 0, false);
    assert_ts("00:00:00:00.000", 0, false);
    assert_ts("00:01.000 extra", 0, false);
}

fn test_sub_append_clean_text() {
    var out: u8[>..] = [];
    kometa_av::sub_append_clean_text("<i>Hello</i> <b>world</b>!", out);
    assert(bytes_eq(out[..], "Hello world!"));

    out.clear();
    kometa_av::sub_append_clean_text("<v Alice><c.yellow>Line 1</c>\n<00:00:05.000>Line 2</v>", out);
    assert(bytes_eq(out[..], "Line 1\nLine 2"));

    out.clear();
    kometa_av::sub_append_clean_text("{\\an8}Top {\\b1}bold{\\b0}", out);
    assert(bytes_eq(out[..], "Top bold"));

    // Preserves UTF-8 and `\n`, strips `\r` and keeps unclosed `<` / `{`.
    out.clear();
    kometa_av::sub_append_clean_text("Привет, <b>мир</b>!\r\n日本語 {\\i1}テスト{\\i0}", out);
    assert(bytes_eq(out[..], "Привет, мир!\n日本語 テスト"));

    out.clear();
    kometa_av::sub_append_clean_text("prefix ", out);
    kometa_av::sub_append_clean_text("x < 5 and {ok", out);
    assert(bytes_eq(out[..], "prefix x < 5 and {ok"));
}

fn test_sub_parse_srt_and_sorting() {
    var src: u8[>..] = [];
    push_bom(src);
    src.append("2\r\n00:00:05,500 --> 00:00:08,000\r\n{\\an8}Second cue\r\nline two\r\n\r\n");
    src.append("1\r\n00:00:01,000 --> 00:00:03,000\r\n<i>First</i> cue\r\n");

    var tr = kometa_av::SubtitleTrack { .. };
    let count = kometa_av::sub_parse_bytes(tr, src[..]);
    assert(count == 2 && tr.loaded && tr.cues.len == 2);

    let c0 .= tr.cues[0];
    let c1 .= tr.cues[1];
    assert(c0.start_us == 1_000_000 && c0.end_us == 3_000_000);
    assert(c1.start_us == 5_500_000 && c1.end_us == 8_000_000);

    var out: u8[>..] = [];
    assert(kometa_av::sub_find_active(tr, 1_000_000, out));
    assert(bytes_eq(out[..], "First cue"));
    assert(kometa_av::sub_find_active(tr, 6_000_000, out));
    assert(bytes_eq(out[..], "Second cue\nline two"));

    kometa_av::sub_clear(tr);
    assert(!tr.loaded && tr.cues.len == 0 && tr.text_pool.len == 0);
    assert(!kometa_av::sub_find_active(tr, 1_000_000, out));
    assert(out.len == 0);
}

fn test_sub_parse_webvtt_blocks_and_settings() {
    var src: u8[>..] = [];
    push_bom(src);
    src.append("WEBVTT - Sample Track\nKind: captions\nLanguage: en\n\n");
    src.append("NOTE Comment block\n00:10.000 --> 00:20.000\nMust be ignored\n\n");
    src.append("STYLE\n::cue { color: yellow; }\n\n");
    src.append("REGION\nid:r1\n\n");
    src.append("cue-id-1\n00:01.500 --> 00:03.500 align:start position:10% line:90%\n<v Speaker>Hello VTT</v>\n\n");
    src.append("00:04.5 --> 00:06.25\nNOTE: not a block\n");

    var tr = kometa_av::SubtitleTrack { .. };
    let count = kometa_av::sub_parse_bytes(tr, src[..]);
    assert(count == 2 && tr.loaded);

    var out: u8[>..] = [];
    assert(kometa_av::sub_find_active(tr, 2_000_000, out));
    assert(bytes_eq(out[..], "Hello VTT"));
    assert(kometa_av::sub_find_active(tr, 4_500_000, out));
    assert(bytes_eq(out[..], "NOTE: not a block"));
    assert(!kometa_av::sub_find_active(tr, 15_000_000, out));
    assert(out.len == 0);
}

fn test_sub_find_active_and_overlaps() {
    var raw: u8[>..] = [];
    raw.append("1\n00:00:01,000 --> 00:00:05,000\nCue A\n\n");
    raw.append("2\n00:00:02,000 --> 00:00:06,000\nCue B\n\n");
    raw.append("3\n00:00:03,000 --> 00:00:07,000\nCue C\n");
    var tr = kometa_av::SubtitleTrack { .. };
    assert(kometa_av::sub_parse_bytes(tr, raw[..]) == 3);

    var out: u8[>..] = [];
    out.append("stale");
    assert(!kometa_av::sub_find_active(tr, -1, out));
    assert(out.len == 0);

    out.append("stale");
    assert(!kometa_av::sub_find_active(tr, 999_999, out));
    assert(out.len == 0);

    // Inclusive start boundary.
    assert(kometa_av::sub_find_active(tr, 1_000_000, out));
    assert(bytes_eq(out[..], "Cue A"));

    // Two overlapping cues joined with `\n`.
    assert(kometa_av::sub_find_active(tr, 2_500_000, out));
    assert(bytes_eq(out[..], "Cue A\nCue B"));

    // Three overlapping cues capped at 2 cues.
    assert(kometa_av::sub_find_active(tr, 3_500_000, out));
    assert(bytes_eq(out[..], "Cue A\nCue B"));

    // Exclusive end boundary for Cue A at 5_000_000 leaves B + C.
    assert(kometa_av::sub_find_active(tr, 5_000_000, out));
    assert(bytes_eq(out[..], "Cue B\nCue C"));

    // Exclusive end boundary for Cue C at 7_000_000.
    assert(kometa_av::sub_find_active(tr, 6_999_999, out));
    assert(bytes_eq(out[..], "Cue C"));
    assert(!kometa_av::sub_find_active(tr, 7_000_000, out));
    assert(out.len == 0);
}

fn test_sub_malformed_inputs() {
    var tr = kometa_av::SubtitleTrack { .. };
    assert(kometa_av::sub_parse_bytes(tr, "") == 0 && !tr.loaded);

    var bom_only: u8[>..] = [];
    push_bom(bom_only);
    assert(kometa_av::sub_parse_bytes(tr, bom_only[..]) == 0 && !tr.loaded);

    let bad_only = "WEBVTT\n\nNOTE only comments\n\n00:00:05,000 --> 00:00:02,000\nreversed\n\nbad --> 00:00:02,000\nbad\n\n00:00:01,000 --> 00:00:02,000\n<b></b>\n";
    assert(kometa_av::sub_parse_bytes(tr, bad_only) == 0 && !tr.loaded);

    let mixed = "00:00:05,000 --> 00:00:02,000\nreversed\n\n00:00:01,000 --> 00:00:02,000\nValid cue\n";
    assert(kometa_av::sub_parse_bytes(tr, mixed) == 1 && tr.loaded);
    var out: u8[>..] = [];
    assert(kometa_av::sub_find_active(tr, 1_500_000, out));
    assert(bytes_eq(out[..], "Valid cue"));
}

fn test_sub_sidecar_path() {
    var out: u8[>..] = [];
    assert(kometa_av::sub_sidecar_path("movie.mp4", ".srt", out) && bytes_eq(out[..], "movie.srt"));
    assert(kometa_av::sub_sidecar_path("movie.mp4", "vtt", out) && bytes_eq(out[..], "movie.vtt"));
    assert(kometa_av::sub_sidecar_path("/media/series.s01/ep.01.mkv", ".vtt", out));
    assert(bytes_eq(out[..], "/media/series.s01/ep.01.vtt"));
    assert(kometa_av::sub_sidecar_path("D:\\Videos\\dir.v1\\clip", ".srt", out));
    assert(bytes_eq(out[..], "D:\\Videos\\dir.v1\\clip.srt"));
    assert(kometa_av::sub_sidecar_path("/dir/.hidden", ".srt", out));
    assert(bytes_eq(out[..], "/dir/.hidden.srt"));

    out.append("stale");
    assert(!kometa_av::sub_sidecar_path("", ".srt", out) && out.len == 0);
    assert(!kometa_av::sub_sidecar_path("/dir/", ".srt", out) && out.len == 0);
    assert(!kometa_av::sub_sidecar_path("D:\\dir\\", ".srt", out) && out.len == 0);
    assert(!kometa_av::sub_sidecar_path("movie.mp4", "", out) && out.len == 0);
    assert(!kometa_av::sub_sidecar_path("movie.mp4", ".", out) && out.len == 0);
}

fn main() {
    test_sub_parse_timestamp();
    test_sub_append_clean_text();
    test_sub_parse_srt_and_sorting();
    test_sub_parse_webvtt_blocks_and_settings();
    test_sub_find_active_and_overlaps();
    test_sub_malformed_inputs();
    test_sub_sidecar_path();
    print("av sub tests ok\n");
}
