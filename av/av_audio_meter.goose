// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Sans-IO real-time audio spectrum, waveform envelope, stereo correlation, and EBU R128 loudness analyzer.
namespace kometa_av;

import std;
import kometa from "../vendor/kometa-fm";
import etch from "../vendor/goose-etch";

const METER_FFT_SIZE:        i64 = 1024;
const METER_FFT_MASK:        i64 = 1023;
const METER_FFT_BINS:        i64 = 513;
const METER_BANDS:           i64 = 32;
const METER_WAVE_LEN:        i64 = 64;
const METER_CHUNK_FRAMES:    i64 = 256;
const METER_MIN_HZ:          f32 = 20.0;
const METER_MAX_HZ:          f32 = 20000.0;
const METER_SAMPLE_LIMIT:    f32 = 1000.0;
const METER_DB_FLOOR:        f32 = -120.0;
const METER_LUFS_FLOOR:      f64 = -70.0;
const METER_ABS_GATE_ENERGY: f64 = 1.172195e-7; // 10^((-70.0 + 0.691) / 10.0)
const METER_BAND_ATK_MS:     f64 = 8.0;
const METER_BAND_DEC_MS:     f64 = 160.0;
const METER_PEAK_HOLD_MS:    f32 = 500.0;
const METER_PEAK_FALL_RATE:  f32 = 0.8;
const METER_WAVE_DEC_MS:     f64 = 80.0;
const METER_DB_DEC_PER_MS:   f32 = 0.020;
const METER_CORR_TAU_MS:     f64 = 80.0;
const METER_CORR_DEC_MS:     f64 = 200.0;
const METER_CORR_EPS:        f64 = 1e-12;

struct MeterChunkStats {
    peak_l: f64 = 0.0,
    peak_r: f64 = 0.0,
    sum_l2: f64 = 0.0,
    sum_r2: f64 = 0.0,
    dot_lr: f64 = 0.0,
}

// Real-time Sans-IO audio analyzer computing EBU R128 loudness, 32-band FFT spectrum,
// peak-hold bars, 64-point waveform envelope, and stereo L/R phase correlation.
root struct AudioAnalyzer {
    lufs:            kometa_dsp::LufsMeter    = kometa_dsp::LufsMeter { .. },
    fft_plan:        kometa_dsp::FftPlan      = kometa_dsp::FftPlan { .. },
    fft_ws:          kometa_dsp::FftWorkspace = kometa_dsp::FftWorkspace { .. },
    momentary_lufs:  f64                      = METER_LUFS_FLOOR,
    short_term_lufs: f64                      = METER_LUFS_FLOOR,
    integrated_lufs: f64                      = METER_LUFS_FLOOR,
    true_peak_db:    f64                      = -120.0,
    fft_in:          f64[1024]                = [0.0; 1024],
    fft_pos:         i64                      = 0,
    fft_accum:       i64                      = 0,
    fft_filled:      i64                      = 0,
    bands:           f32[32]                  = [0.0; 32],
    peaks:           f32[32]                  = [0.0; 32],
    peak_hold_ms:    f32[32]                  = [0.0; 32],
    wave:            f32[64]                  = [0.0; 64],
    corr_lr:         f32                      = 0.0,
    peak_l_db:       f32                      = METER_DB_FLOOR,
    peak_r_db:       f32                      = METER_DB_FLOOR,
    sample_rate:     u32                      = 48000,
    channels:        u8                       = 2,
    ready:           bool                     = false,
    int_energy_sum:  f64                      = 0.0,
    int_block_count: i64                      = 0,
    corr_l_sq:       f64                      = 0.0,
    corr_r_sq:       f64                      = 0.0,
    corr_lr_dot:     f64                      = 0.0,
}

inline fn meter_exp_decay(dt_ms: f64, tau_ms: f64) -> f64 {
    guard dt_ms > 0.0 && tau_ms > 0.0 else { return 1.0; }
    return kometa_dsp::dsp_exp2(-(dt_ms / tau_ms) * kometa_dsp::DSP_INV_LN2);
}

inline fn meter_smooth_alpha(dt_ms: f64, tau_ms: f64) -> f32 {
    guard dt_ms > 0.0 else { return 0.0; }
    guard tau_ms > 0.5 else { return 1.0; }
    return clamp((1.0 - meter_exp_decay(dt_ms, tau_ms)) as f32, 0.0, 1.0);
}

fn meter_reset_fft_ws(ws: kometa_dsp::FftWorkspace&) {
    for &x in ws.re {
        x = 0.0;
    }
    for &x in ws.im {
        x = 0.0;
    }
    for &x in ws.mag_db {
        x = METER_DB_FLOOR;
    }
}

fn meter_update_peak_hold(a: AudioAnalyzer&, dt_ms: f32) {
    for b in 0..METER_BANDS {
        let cur = a.bands[b];
        if cur >= a.peaks[b] {
            a.peaks[b] = cur;
            a.peak_hold_ms[b] = METER_PEAK_HOLD_MS;
        } else if a.peak_hold_ms[b] > dt_ms {
            a.peak_hold_ms[b] -= dt_ms;
        } else {
            let fall_dt = dt_ms - a.peak_hold_ms[b];
            a.peak_hold_ms[b] = 0.0;
            let drop = METER_PEAK_FALL_RATE * (fall_dt * 0.001);
            a.peaks[b] = clamp(max(cur, a.peaks[b] - drop), 0.0, 1.0);
        }
    }
}

fn meter_compute_fft_bands(a: AudioAnalyzer&) {
    guard a.sample_rate > 0 else { return; }
    var mono_f32: f32[1024] = [0.0; 1024];
    let base = a.fft_pos & METER_FFT_MASK;
    for i in 0..METER_FFT_SIZE {
        let idx = (base + i) & METER_FFT_MASK;
        mono_f32[i] = a.fft_in[idx] as f32;
    }

    let bins, ok = a.fft_plan.analyze_pcm(a.fft_ws, mono_f32[..], 0.0);
    guard ok && bins == METER_FFT_BINS else { return; }

    var raw: f32[32] = [0.0; 32];
    let _ = kometa_dsp::fft_bin_log_bands(
        a.fft_ws.mag_db[0..METER_FFT_BINS],
        a.sample_rate,
        METER_MIN_HZ,
        METER_MAX_HZ,
        raw[..],
    );

    let dt_ms: f64 = METER_FFT_SIZE * 1000.0 / a.sample_rate;
    let a_atk = meter_smooth_alpha(dt_ms, METER_BAND_ATK_MS);
    let a_dec = meter_smooth_alpha(dt_ms, METER_BAND_DEC_MS);

    for b in 0..METER_BANDS {
        let target = clamp(raw[b], 0.0, 1.0);
        let cur = a.bands[b];
        let alpha = if target >= cur { a_atk } else { a_dec };
        a.bands[b] = clamp(cur + (target - cur) * alpha, 0.0, 1.0);
    }
    meter_update_peak_hold(a, dt_ms as f32);
}

fn meter_wave_bucket_peak(a: const AudioAnalyzer&, start: i64, off0: i64, off1: i64) -> f32 {
    var best:     f32 = 0.0;
    var best_abs: f32 = -1.0;
    for off in off0..off1 {
        let s = clamp(a.fft_in[(start + off) & METER_FFT_MASK] as f32, -1.0, 1.0);
        let mag = if s < 0.0 { -s } else { s };
        if mag > best_abs {
            best_abs = mag;
            best = s;
        }
    }
    return best;
}

fn meter_update_waveform(a: AudioAnalyzer&) {
    let avail = clamp(a.fft_filled, 0, METER_FFT_SIZE);
    guard avail > 0 else {
        for &w in a.wave {
            w = 0.0;
        }
        return;
    }

    let start = (a.fft_pos - avail + METER_FFT_SIZE) & METER_FFT_MASK;
    for b in 0..METER_WAVE_LEN {
        let off0 = (b * avail) / METER_WAVE_LEN;
        let next_off = ((b + 1) * avail) / METER_WAVE_LEN;
        let off1 = min(avail, max(off0 + 1, next_off));
        a.wave[b] = meter_wave_bucket_peak(a, start, off0, off1);
    }
}

fn meter_record_lufs_block(a: AudioAnalyzer&) {
    let last_idx = (a.lufs.ring_pos + 29) % 30;
    guard last_idx >= 0 && last_idx < 30 else { return; }
    let block_e = a.lufs.ring_energy[last_idx];
    guard kometa_dsp::dsp_is_finite(block_e) && block_e > METER_ABS_GATE_ENERGY else { return; }

    a.int_energy_sum += block_e;
    a.int_block_count += 1;
    let mean_e = a.int_energy_sum / a.int_block_count;
    let lufs_val = -0.691 + 10.0 * kometa_dsp::dsp_log10(mean_e);
    a.integrated_lufs = if lufs_val < METER_LUFS_FLOOR {
        METER_LUFS_FLOOR
    } else {
        lufs_val
    };
}

fn meter_feed_lufs_chunk(a: AudioAnalyzer&, stereo: const f32[:], chunk_frames: i64) {
    guard chunk_frames > 0 && chunk_frames * 2 <= stereo.len else { return; }
    let block_samples = a.lufs.block_samples;
    guard block_samples > 0 else { return; }

    var off: i64 = 0;
    while off < chunk_frames {
        let rem_in_block = max(1, block_samples - a.lufs.cur_samples);
        let step = min(chunk_frames - off, rem_in_block);
        let s_lo = off * 2;
        let s_hi = (off + step) * 2;
        guard s_lo >= 0 && s_hi <= stereo.len && s_lo < s_hi else { break; }

        let prev_pos = a.lufs.ring_pos;
        let prev_filled = a.lufs.blocks_filled;
        let reading = a.lufs.feed_stereo(stereo[s_lo..s_hi]);
        a.momentary_lufs = reading.momentary_lufs;
        a.short_term_lufs = reading.short_term_lufs;
        a.true_peak_db = reading.peak_dbfs;

        if a.lufs.ring_pos != prev_pos || a.lufs.blocks_filled != prev_filled {
            meter_record_lufs_block(a);
        }
        off += step;
    }
}

fn meter_push_mono_fft(a: AudioAnalyzer&, mono: f64) {
    a.fft_in[a.fft_pos & METER_FFT_MASK] = mono;
    a.fft_pos = (a.fft_pos + 1) & METER_FFT_MASK;
    a.fft_accum += 1;
    if a.fft_filled < METER_FFT_SIZE {
        a.fft_filled += 1;
    }
    if a.fft_accum >= METER_FFT_SIZE {
        meter_compute_fft_bands(a);
        a.fft_accum = 0;
    }
}

fn meter_record_frame(a: AudioAnalyzer&, l: f32, r: f32, stats: MeterChunkStats&) {
    let dl: f64 = l;
    let dr: f64 = r;
    stats.peak_l = max(stats.peak_l, if dl < 0.0 { -dl } else { dl });
    stats.peak_r = max(stats.peak_r, if dr < 0.0 { -dr } else { dr });
    stats.sum_l2 += dl * dl;
    stats.sum_r2 += dr * dr;
    stats.dot_lr += dl * dr;
    meter_push_mono_fft(a, 0.5 * (dl + dr));
}

fn meter_process_chunk(
    a:          AudioAnalyzer&,
    pcm:        const f32[:],
    base_frame: i64,
    chunk:      i64,
    channels:   i64,
    stereo_buf: f32[:],
    stats:      MeterChunkStats&,
) {
    guard chunk > 0 && chunk * 2 <= stereo_buf.len else { return; }
    for f in 0..chunk {
        let si = (base_frame + f) * channels;
        guard si >= 0 && si < pcm.len else { break; }
        let l = kometa_dsp::dsp_sanitize_f32(pcm[si], -METER_SAMPLE_LIMIT, METER_SAMPLE_LIMIT);
        let r = if channels >= 2 && si + 1 < pcm.len {
            kometa_dsp::dsp_sanitize_f32(pcm[si + 1], -METER_SAMPLE_LIMIT, METER_SAMPLE_LIMIT)
        } else {
            l
        };
        stereo_buf[f * 2] = l;
        stereo_buf[f * 2 + 1] = r;
        meter_record_frame(a, l, r, stats);
    }
    meter_feed_lufs_chunk(a, stereo_buf, chunk);
}

fn meter_update_peaks_and_corr(
    a:      AudioAnalyzer&,
    stats:  const MeterChunkStats&,
    frames: i64,
) {
    let dt_ms: f64 = frames * 1000.0 / a.sample_rate;
    let db_l = kometa_dsp::dsp_lin_to_db(stats.peak_l) as f32;
    let db_r = kometa_dsp::dsp_lin_to_db(stats.peak_r) as f32;
    let dec = meter_smooth_alpha(dt_ms, 140.0);

    a.peak_l_db = if db_l >= a.peak_l_db {
        db_l
    } else {
        a.peak_l_db + (db_l - a.peak_l_db) * dec
    };
    a.peak_r_db = if db_r >= a.peak_r_db {
        db_r
    } else {
        a.peak_r_db + (db_r - a.peak_r_db) * dec
    };

    let forget = meter_exp_decay(dt_ms, METER_CORR_TAU_MS);
    a.corr_l_sq = a.corr_l_sq * forget + stats.sum_l2;
    a.corr_r_sq = a.corr_r_sq * forget + stats.sum_r2;
    a.corr_lr_dot = a.corr_lr_dot * forget + stats.dot_lr;

    let denom = kometa_dsp::dsp_sqrt(a.corr_l_sq * a.corr_r_sq);
    if denom > METER_CORR_EPS {
        a.corr_lr = clamp((a.corr_lr_dot / denom) as f32, -1.0, 1.0);
    } else {
        let corr_dec = meter_exp_decay(dt_ms, METER_CORR_DEC_MS);
        a.corr_lr = clamp((a.corr_lr * corr_dec) as f32, -1.0, 1.0);
    }
}

// Initializes `AudioAnalyzer` for `sample_rate` (8000..192000 Hz) and `channels` (>= 1).
fn audio_analyzer_init(a: AudioAnalyzer&, sample_rate: u32, channels: u8) {
    a.sample_rate = sample_rate;
    a.channels = channels;
    a.ready = false;

    let meter, lufs_ok = kometa_dsp::lufs_init(sample_rate);
    let fft_ok = a.fft_plan.init(METER_FFT_SIZE, kometa_dsp::FftWindowKind.Hann);
    if lufs_ok && fft_ok && channels > 0 {
        a.lufs = meter;
        a.ready = true;
    }
    audio_analyzer_reset(a);
}

// Clears all accumulated FFT, spectrum, waveform, peak, correlation, and LUFS state.
fn audio_analyzer_reset(a: AudioAnalyzer&) {
    a.lufs.reset();
    meter_reset_fft_ws(a.fft_ws);
    a.momentary_lufs = METER_LUFS_FLOOR;
    a.short_term_lufs = METER_LUFS_FLOOR;
    a.integrated_lufs = METER_LUFS_FLOOR;
    a.true_peak_db = -120.0;
    for &x in a.fft_in {
        x = 0.0;
    }
    a.fft_pos = 0;
    a.fft_accum = 0;
    a.fft_filled = 0;
    for &x in a.bands {
        x = 0.0;
    }
    for &x in a.peaks {
        x = 0.0;
    }
    for &x in a.peak_hold_ms {
        x = 0.0;
    }
    for &x in a.wave {
        x = 0.0;
    }
    a.corr_lr = 0.0;
    a.peak_l_db = METER_DB_FLOOR;
    a.peak_r_db = METER_DB_FLOOR;
    a.int_energy_sum = 0.0;
    a.int_block_count = 0;
    a.corr_l_sq = 0.0;
    a.corr_r_sq = 0.0;
    a.corr_lr_dot = 0.0;
}

// Feeds interleaved `f32` PCM (`frames` x `channels`) into the analyzer, updating LUFS,
// peaks, stereo correlation, 64-bin waveform envelope, and 32-band FFT spectrum every 1024 samples.
fn audio_analyzer_push_pcm(a: AudioAnalyzer&, pcm: const f32[:], frames: i64, channels: i64) {
    guard a.ready && frames > 0 && channels > 0 && a.sample_rate > 0 else { return; }
    let max_frames = pcm.len / channels;
    let total_frames = min(frames, max_frames);
    guard total_frames > 0 && total_frames * channels <= pcm.len else { return; }

    var stereo_buf: f32[512] = [0.0; 512];
    var stats = MeterChunkStats { .. };
    var base_frame: i64 = 0;
    while base_frame < total_frames {
        let chunk = clamp(total_frames - base_frame, 0, METER_CHUNK_FRAMES);
        guard chunk > 0 else { break; }
        meter_process_chunk(a, pcm, base_frame, chunk, channels, stereo_buf[..], stats);
        base_frame += chunk;
    }

    meter_update_waveform(a);
    meter_update_peaks_and_corr(a, stats, total_frames);
}

// Smoothly decays spectrum bands, peak-hold bars, waveform, peak dB meters, and correlation over `dt_us` microseconds.
fn audio_analyzer_decay(a: AudioAnalyzer&, dt_us: i64) {
    guard a.ready && dt_us > 0 else { return; }
    let dt_ms: f64 = dt_us * 0.001;
    let band_decay = meter_exp_decay(dt_ms, METER_BAND_DEC_MS);
    for &b in a.bands {
        b = clamp((b * band_decay) as f32, 0.0, 1.0);
    }
    meter_update_peak_hold(a, dt_ms as f32);

    let wave_decay = meter_exp_decay(dt_ms, METER_WAVE_DEC_MS);
    for &w in a.wave {
        w = clamp((w * wave_decay) as f32, -1.0, 1.0);
    }

    let db_drop = (dt_ms as f32) * METER_DB_DEC_PER_MS;
    a.peak_l_db = max(METER_DB_FLOOR, a.peak_l_db - db_drop);
    a.peak_r_db = max(METER_DB_FLOOR, a.peak_r_db - db_drop);
    a.true_peak_db = max(-120.0, a.true_peak_db - db_drop);

    let corr_decay = meter_exp_decay(dt_ms, METER_CORR_DEC_MS);
    a.corr_l_sq *= corr_decay;
    a.corr_r_sq *= corr_decay;
    a.corr_lr_dot *= corr_decay;
    a.corr_lr = clamp((a.corr_lr * corr_decay) as f32, -1.0, 1.0);
}
