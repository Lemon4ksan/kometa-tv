// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: stage sim tests ok

import std;
import kometa_tv from "..";
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.1.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import av from "../av";
import stage from "../stage";

fn test_playlist_text_unsupported() {
    var st = kometa_stage::StageState { .. };
    var fx: kometa_stage::StageEffect[8] = [kometa_stage::StageEffect.Fault { status: kometa_stage::StageStatus.Ok }; 8];
    let n1 = kometa_stage::step(
        st,
        kometa_stage::StageInput.PlaylistText { kind: kometa_stage::PlaylistFormat.M3u8, off: 0, len: 32 },
        fx[..],
    );
    assert(n1 == 1);
    match fx[0] {
        Fault f => { assert(f.status == kometa_stage::StageStatus.Unsupported); },
        _ => { assert(false); },
    }
    let n2 = kometa_stage::step(
        st,
        kometa_stage::StageInput.PlaylistText { kind: kometa_stage::PlaylistFormat.Xmltv, off: 0, len: 64 },
        fx[..],
    );
    assert(n2 == 1);
    match fx[0] {
        Fault f => { assert(f.status == kometa_stage::StageStatus.Unsupported); },
        _ => { assert(false); },
    }
}

fn test_ab_loop_and_close_fence() {
    var st = kometa_stage::StageState { .. };
    var fx: kometa_stage::StageEffect[8] = [kometa_stage::StageEffect.Fault { status: kometa_stage::StageStatus.Ok }; 8];
    let _ = kometa_stage::step(
        st,
        kometa_stage::StageInput.OpenStream {
            container:   kometa_stage::ContainerTag.Mp4,
            video_codec: kometa_stage::CodecTag.H264,
            audio_codec: kometa_stage::CodecTag.Aac,
            duration_us: 10_000_000,
            now_ns:      1000,
        },
        fx[..],
    );
    let nb = kometa_stage::step(
        st,
        kometa_stage::StageInput.PlaybackCmd { cmd: kometa_stage::StageCmd.SetAbLoop { a_us: 2000, b_us: 1000 } },
        fx[..],
    );
    assert(nb == 1);
    match fx[0] {
        Fault f => { assert(f.status == kometa_stage::StageStatus.InvalidArg); },
        _ => { assert(false); },
    }
    let nc = kometa_stage::step(st, kometa_stage::StageInput.PlaybackCmd { cmd: kometa_stage::StageCmd.Close }, fx[..]);
    assert(nc == 0);
    let na = kometa_stage::step(
        st,
        kometa_stage::StageInput.Seek { target_us: 5000, accurate: true, now_ns: 2000 },
        fx[..],
    );
    assert(na == 0);
}

fn test_clock_fallback_and_seek_flush_order() {
    var st = kometa_stage::StageState { .. };
    var fx: kometa_stage::StageEffect[8] = [kometa_stage::StageEffect.Fault { status: kometa_stage::StageStatus.Ok }; 8];
    let _ = kometa_stage::step(
        st,
        kometa_stage::StageInput.OpenStream {
            container:   kometa_stage::ContainerTag.Webm,
            video_codec: kometa_stage::CodecTag.Vp9,
            audio_codec: kometa_stage::CodecTag.Opus,
            duration_us: 30_000_000,
            now_ns:      1_000_000,
        },
        fx[..],
    );
    let _ = kometa_stage::step(
        st,
        kometa_stage::StageInput.ClockTick { audio_hw_us: 100_000, audio_valid: true, wall_ns: 101_000_000, speed_milli: 1000 },
        fx[..],
    );
    let nf = kometa_stage::step(
        st,
        kometa_stage::StageInput.ClockTick { audio_hw_us: 100_000, audio_valid: false, wall_ns: 151_000_000, speed_milli: 5000 },
        fx[..],
    );
    assert(nf == 1);
    assert(st.clock.speed_milli == kometa_stage::STAGE_SPEED_MAX_MILLI);
    assert(st.clock.last_emitted_us >= 100_000);
    match fx[0] {
        RecoverFallbackClock _ => {},
        _ => { assert(false); },
    }
    let ns = kometa_stage::step(
        st,
        kometa_stage::StageInput.Seek { target_us: 5_000_000, accurate: true, now_ns: 200_000_000 },
        fx[..],
    );
    assert(ns == 3);
    match fx[0] {
        FlushDecoder fl => { assert(fl.track == kometa_stage::TrackRole.Video); },
        _ => { assert(false); },
    }
    match fx[2] {
        SeekToKeyframe sk => { assert(sk.track == kometa_stage::TrackRole.Video); },
        _ => { assert(false); },
    }
}

fn test_adapter_nal_len() {
    let avcc: u8[7] = [1, 0x64, 0, 0x1F, 0xFE, 0, 0];
    assert(kometa_stage::normalize_nal_len(kometa_tv::VideoCodec.H264, avcc[..]) == 3);
    assert(kometa_stage::normalize_nal_len(kometa_tv::VideoCodec.Vp9, avcc[..]) == 4);
}

fn main() {
    test_playlist_text_unsupported();
    test_ab_loop_and_close_fence();
    test_clock_fallback_and_seek_flush_order();
    test_adapter_nal_len();

    let r1 = kometa_stage::run_sim(0xC0DE_57A6_1234_5678, 250);
    let r2 = kometa_stage::run_sim(0xC0DE_57A6_1234_5678, 250);
    assert(r1.ok && r2.ok);
    assert(r1.trace_hash == r2.trace_hash);
    assert(r1.effects == r2.effects);
    assert(r1.unsupported_rejected > 0);

    var s: u64 = 1;
    while s <= 16 {
        let rep = kometa_stage::run_sim(s * 0x9E37_79B9_7F4A_7C15, 250);
        assert(rep.ok);
        assert(rep.unsupported_rejected > 0);
        s += 1;
    }
    print("stage sim tests ok\n");
}
