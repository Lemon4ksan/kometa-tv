// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// RUN: goose build -O2 -o %t.exe %s
// RUN: %t.exe
// CHECK: av audio meter tests ok

import std;
import kometa from "github.com/Lemon4ksan/kometa-fm@v0.1.0";
import etch from "github.com/Lemon4ksan/goose-etch@v0.1.0";
import av_audio_meter from "../av";

var g_analyzer: kometa_av::AudioAnalyzer = kometa_av::AudioAnalyzer { .. };

fn fill_stereo_sine(buf: f32[:], frames: i64, sr: f64, freq_hz: f64, amp_l: f64, amp_r: f64) {
    for f in 0..frames {
        let phase = kometa_dsp::DSP_TAU * freq_hz * f / sr;
        let s = kometa_dsp::dsp_sin(phase);
        buf[f * 2] = (amp_l * s) as f32;
        buf[f * 2 + 1] = (amp_r * s) as f32;
    }
}

fn test_1khz_sine_spectrum_lufs_and_corr() {
    kometa_av::audio_analyzer_init(g_analyzer, 48_000, 2);
    assert(g_analyzer.ready);
    assert(g_analyzer.sample_rate == 48_000 && g_analyzer.channels == 2);

    // Push 0.5 s (24000 frames) of 1 kHz sine at 0.5 amplitude (L = R) so both FFT and 400 ms LUFS engage.
    var buf:        f32[4800] = [0.0; 4800]; // 2400 stereo frames = 50 ms per chunk
    var sample_idx: i64       = 0;
    for _ in 0..10 {
        for f in 0..2400 {
            let phase = kometa_dsp::DSP_TAU * 1000.0 * (sample_idx + f) / 48_000.0;
            let v = (0.5 * kometa_dsp::dsp_sin(phase)) as f32;
            buf[f * 2] = v;
            buf[f * 2 + 1] = v;
        }
        sample_idx += 2400;
        kometa_av::audio_analyzer_push_pcm(g_analyzer, buf[..], 2400, 2);
    }

    // 1 kHz at 48 kHz in 32 log bands [20..20000 Hz] lands in band 18 (~974..1209 Hz).
    var peak_band: i64 = 0;
    var peak_val:  f32 = -1.0;
    for b in 0..32 {
        assert(kometa_dsp::dsp_is_finite_f32(g_analyzer.bands[b]));
        assert(g_analyzer.bands[b] >= 0.0 && g_analyzer.bands[b] <= 1.0);
        assert(g_analyzer.peaks[b] >= g_analyzer.bands[b]);
        if g_analyzer.bands[b] > peak_val {
            peak_val = g_analyzer.bands[b];
            peak_band = b;
        }
    }
    assert(peak_band >= 17 && peak_band <= 19);
    assert(peak_val > 0.7);
    assert(g_analyzer.bands[0] < 0.2);
    assert(g_analyzer.bands[30] < 0.2);

    // Finite active EBU R128 LUFS readings (0.5 amplitude 1 kHz sine ~ -9 dBFS -> ~ -9..-6 LUFS).
    assert(kometa_dsp::dsp_is_finite(g_analyzer.momentary_lufs));
    assert(kometa_dsp::dsp_is_finite(g_analyzer.integrated_lufs));
    assert(kometa_dsp::dsp_is_finite(g_analyzer.short_term_lufs));
    assert(kometa_dsp::dsp_is_finite(g_analyzer.true_peak_db));
    assert(g_analyzer.momentary_lufs > -20.0 && g_analyzer.momentary_lufs < 0.0);
    assert(g_analyzer.integrated_lufs > -20.0 && g_analyzer.integrated_lufs < 0.0);
    assert(g_analyzer.true_peak_db > -7.0 && g_analyzer.true_peak_db < -5.0);

    // Identical L=R stereo -> correlation > 0.9, L/R peak near -6 dBFS.
    assert(g_analyzer.corr_lr > 0.9);
    assert(g_analyzer.peak_l_db > -7.0 && g_analyzer.peak_l_db < -5.0);
    assert(g_analyzer.peak_r_db > -7.0 && g_analyzer.peak_r_db < -5.0);

    // 64-point waveform envelope should be active and bounded in [-1.0, 1.0].
    var max_wave: f32 = 0.0;
    for w in g_analyzer.wave {
        assert(kometa_dsp::dsp_is_finite_f32(w));
        assert(w >= -1.0 && w <= 1.0);
        let aw = if w < 0.0 { -w } else { w };
        if aw > max_wave { max_wave = aw; }
    }
    assert(max_wave > 0.3);
}

fn test_inverted_stereo_corr() {
    kometa_av::audio_analyzer_reset(g_analyzer);
    var buf: f32[2048] = [0.0; 2048];
    fill_stereo_sine(buf[..], 1024, 48_000.0, 1000.0, 0.5, -0.5);
    kometa_av::audio_analyzer_push_pcm(g_analyzer, buf[..], 1024, 2);
    assert(g_analyzer.corr_lr < -0.9);
}

fn test_silence_and_decay() {
    kometa_av::audio_analyzer_reset(g_analyzer);
    var tone: f32[4096] = [0.0; 4096];
    fill_stereo_sine(tone[..], 2048, 48_000.0, 1000.0, 0.7, 0.7);
    kometa_av::audio_analyzer_push_pcm(g_analyzer, tone[..], 2048, 2);
    let before_band = g_analyzer.bands[18];
    let before_peak = g_analyzer.peaks[18];
    assert(before_band > 0.7);
    assert(before_peak >= before_band);

    // Push silence and verify smooth decay across steps.
    var silence: f32[4096] = [0.0; 4096];
    kometa_av::audio_analyzer_push_pcm(g_analyzer, silence[..], 2048, 2);
    let after_sil = g_analyzer.bands[18];
    assert(after_sil < before_band);
    assert(after_sil > 0.0);

    // Decay via audio_analyzer_decay(dt_us) smoothly lowers bands and peaks.
    kometa_av::audio_analyzer_decay(g_analyzer, 200_000);
    let after_200ms = g_analyzer.bands[18];
    assert(after_200ms < after_sil);

    for _ in 0..20 {
        kometa_av::audio_analyzer_decay(g_analyzer, 100_000);
    }
    assert(g_analyzer.bands[18] < 0.01);
    assert(g_analyzer.peaks[18] < 0.1);
}

fn test_mono_and_invalid_inputs() {
    kometa_av::audio_analyzer_init(g_analyzer, 44_100, 1);
    assert(g_analyzer.ready);
    var mono: f32[1024] = [0.0; 1024];
    for i in 0..1024 {
        let phase = kometa_dsp::DSP_TAU * 1000.0 * i / 44_100.0;
        mono[i] = (0.5 * kometa_dsp::dsp_sin(phase)) as f32;
    }
    kometa_av::audio_analyzer_push_pcm(g_analyzer, mono[..], 1024, 1);
    assert(g_analyzer.corr_lr > 0.9);
    assert(g_analyzer.bands[18] > 0.7);

    // Invalid sample rate / channels safely mark not ready and ignore calls.
    var bad: kometa_av::AudioAnalyzer = kometa_av::AudioAnalyzer { .. };
    kometa_av::audio_analyzer_init(bad, 0, 2);
    assert(!bad.ready);
    kometa_av::audio_analyzer_push_pcm(bad, mono[..], 1024, 1);
    kometa_av::audio_analyzer_decay(bad, 16_000);
}

fn main() {
    test_1khz_sine_spectrum_lufs_and_corr();
    test_inverted_stereo_corr();
    test_silence_and_decay();
    test_mono_and_invalid_inputs();
    print("av audio meter tests ok\n");
}
