// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Sans-IO bounded per-frame A/V telemetry ring buffer with RFC-4180 CSV and JSON exporters.
namespace kometa_av;

import std;
import kometa_tv from "..";

const TELEM_LOG_CAP:   i64 = 4096;
const TELEM_NUM_BOUND: f64 = 1000000.0;

// Per-frame video bitstream, luma exposure, audio loudness, and A/V sync telemetry snapshot.
struct TelemetryRecord {
    pts_us:       i64                          = 0,
    frame_type:   kometa_video::CodecFrameType = kometa_video::CodecFrameType.Unknown,
    coded_bytes:  i64                          = 0,
    qp_min:       i32                          = 0,
    qp_avg:       i32                          = 0,
    qp_max:       i32                          = 0,
    intra_blocks: i32                          = 0,
    inter_blocks: i32                          = 0,
    skip_blocks:  i32                          = 0,
    bitrate_kbps: i32                          = 0,
    luma_min:     i32                          = 0,
    luma_avg:     i32                          = 0,
    luma_max:     i32                          = 0,
    lufs_m:       f64                          = -70.0,
    lufs_i:       f64                          = -70.0,
    peak_db:      f64                          = -120.0,
    av_drift_ms:  f64                          = 0.0,
}

// Fixed-capacity (4096-entry) ring buffer accumulating per-frame A/V telemetry for export.
root struct TelemetryLog {
    entries: TelemetryRecord[>..] = [],
    head:    i64                  = 0,
    count:   i64                  = 0,
}

// Clears all buffered telemetry records and resets the ring cursor.
fn telem_log_reset(log: TelemetryLog&) {
    log.entries.clear();
    log.head = 0;
    log.count = 0;
}

// Appends `rec` into `log`, overwriting the oldest entry once capacity (4096) is reached.
fn telem_log_push(log: TelemetryLog&, rec: const TelemetryRecord&) {
    if log.entries.len < TELEM_LOG_CAP {
        log.entries.push(rec);
        log.count = log.entries.len;
        log.head = 0;
        return;
    }
    let cap = log.entries.len;
    guard cap > 0 else { return; }
    let idx = ((log.head % cap) + cap) % cap;
    guard idx >= 0 && idx < log.entries.len else { return; }
    log.entries[idx] = rec;
    log.head = (idx + 1) % cap;
    log.count = cap;
}

// Returns the number of records currently stored in `log`.
fn telem_log_count(log: const TelemetryLog&) -> i64 {
    if log.count <= 0 || log.entries.len <= 0 { return 0; }
    let cap = if log.entries.len < TELEM_LOG_CAP { log.entries.len } else { TELEM_LOG_CAP };
    return if log.count < cap { log.count } else { cap };
}

// Returns the `idx`-th record in chronological order (0 = oldest) and `true` when in range.
fn telem_log_at(log: const TelemetryLog&, idx: i64) -> TelemetryRecord, bool {
    let n = telem_log_count(log);
    guard idx >= 0 && idx < n && log.entries.len > 0 else {
        return TelemetryRecord { .. }, false;
    }
    let cap = log.entries.len;
    let start = if n < cap { 0 } else { ((log.head % cap) + cap) % cap };
    let slot = (start + idx) % cap;
    guard slot >= 0 && slot < log.entries.len else {
        return TelemetryRecord { .. }, false;
    }
    return log.entries[slot], true;
}

fn telem_frame_type_str(ft: kometa_video::CodecFrameType) -> const u8[:] {
    match ft {
        Unknown => { return "Unknown"; },
        Intra => { return "Intra"; },
        Inter => { return "Inter"; },
        BFrame => { return "BFrame"; },
        AltRef => { return "AltRef"; },
    }
}

fn telem_append_fixed2(v: f64, out: u8[>..]&) {
    var val = v;
    if !(val > -TELEM_NUM_BOUND && val < TELEM_NUM_BOUND) {
        val = 0.0;
    }
    let neg = val < 0.0;
    let mag = if neg { -val } else { val };
    let hundredths = (mag * 100.0 + 0.5) as! i64;
    if neg && hundredths > 0 {
        out.push('-');
    }
    let whole = hundredths / 100;
    let frac = hundredths % 100;
    if frac < 10 {
        out.append(str(whole, ".0", frac));
    } else {
        out.append(str(whole, ".", frac));
    }
}

fn telem_append_csv_row(rec: const TelemetryRecord&, out: u8[>..]&) {
    out.append(str(
        rec.pts_us, ",", telem_frame_type_str(rec.frame_type), ",", rec.coded_bytes, ",",
        rec.qp_min, ",", rec.qp_avg, ",", rec.qp_max, ",",
        rec.intra_blocks, ",", rec.inter_blocks, ",", rec.skip_blocks, ",",
        rec.bitrate_kbps, ",", rec.luma_min, ",", rec.luma_avg, ",", rec.luma_max, ",",
    ));
    telem_append_fixed2(rec.lufs_m, out);
    out.push(',');
    telem_append_fixed2(rec.lufs_i, out);
    out.push(',');
    telem_append_fixed2(rec.peak_db, out);
    out.push(',');
    telem_append_fixed2(rec.av_drift_ms, out);
    out.push('\n');
}

// Formats `log` in chronological order as CSV with a header row into `out`.
fn telem_export_csv(log: const TelemetryLog&, out: u8[>..]&) {
    out.clear();
    out.append("pts_us,frame_type,coded_bytes,qp_min,qp_avg,qp_max,");
    out.append("intra_blocks,inter_blocks,skip_blocks,bitrate_kbps,");
    out.append("luma_min,luma_avg,luma_max,lufs_m,lufs_i,peak_db,av_drift_ms\n");
    let n = telem_log_count(log);
    for i in 0..n {
        let rec, ok = telem_log_at(log, i);
        if ok {
            telem_append_csv_row(rec, out);
        }
    }
}

fn telem_append_json_row(rec: const TelemetryRecord&, out: u8[>..]&) {
    out.append(str(
        "  {\"pts_us\":", rec.pts_us,
        ",\"frame_type\":\"", telem_frame_type_str(rec.frame_type),
        "\",\"coded_bytes\":", rec.coded_bytes,
        ",\"qp_min\":", rec.qp_min,
        ",\"qp_avg\":", rec.qp_avg,
        ",\"qp_max\":", rec.qp_max,
        ",\"intra_blocks\":", rec.intra_blocks,
        ",\"inter_blocks\":", rec.inter_blocks,
        ",\"skip_blocks\":", rec.skip_blocks,
        ",\"bitrate_kbps\":", rec.bitrate_kbps,
        ",\"luma_min\":", rec.luma_min,
        ",\"luma_avg\":", rec.luma_avg,
        ",\"luma_max\":", rec.luma_max,
        ",\"lufs_m\":",
    ));
    telem_append_fixed2(rec.lufs_m, out);
    out.append(",\"lufs_i\":");
    telem_append_fixed2(rec.lufs_i, out);
    out.append(",\"peak_db\":");
    telem_append_fixed2(rec.peak_db, out);
    out.append(",\"av_drift_ms\":");
    telem_append_fixed2(rec.av_drift_ms, out);
    out.push('}');
}

// Formats `log` in chronological order as a JSON array of telemetry records into `out`.
fn telem_export_json(log: const TelemetryLog&, out: u8[>..]&) {
    out.clear();
    let n = telem_log_count(log);
    if n <= 0 {
        out.append("[]\n");
        return;
    }
    out.append("[\n");
    for i in 0..n {
        let rec, ok = telem_log_at(log, i);
        guard ok else { continue; }
        if i > 0 {
            out.append(",\n");
        }
        telem_append_json_row(rec, out);
    }
    out.append("\n]\n");
}
