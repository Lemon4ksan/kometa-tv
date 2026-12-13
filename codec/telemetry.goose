// SPDX-License-Identifier: Apache-2.0
// Copyright (c) 2026 Lemon4ksan

// Opt-in per-frame bitstream telemetry, block overlay grid, and bitrate history ring buffer.
namespace kometa_video;

const TELEM_MODE_SKIP:  u8  = 0;
const TELEM_MODE_INTRA: u8  = 1;
const TELEM_MODE_INTER: u8  = 2;
const BITRATE_HIST_CAP: i32 = 64;
const TELEM_MAX_CELLS:  i64 = 4_194_304;

// Coded picture type reported by codec telemetry.
enum CodecFrameType {
    Unknown,
    Intra,
    Inter,
    BFrame,
    AltRef,
}

// Per-cell prediction mode, quantizer, and motion vector summary for debug overlays.
struct BlockOverlayCell {
    mode: u8  = 0, // 0=Skip, 1=Intra, 2=Inter
    qp:   u8  = 0,
    mv_x: i16 = 0,
    mv_y: i16 = 0,
}

// Opt-in per-frame codec telemetry and block overlay grid.
root struct FrameTelemetry {
    enabled:      bool                  = false,
    frame_type:   CodecFrameType        = CodecFrameType.Unknown,
    coded_bytes:  i64                   = 0,
    qp_min:       i32                   = 0,
    qp_avg:       i32                   = 0,
    qp_max:       i32                   = 0,
    intra_blocks: i32                   = 0,
    inter_blocks: i32                   = 0,
    skip_blocks:  i32                   = 0,
    grid_cols:    i32                   = 0,
    grid_rows:    i32                   = 0,
    cell_px:      i32                   = 16,
    cells:        BlockOverlayCell[>..] = [],
}

// Single frame bitrate/duration entry stored in `BitrateHistory`.
struct BitrateSample {
    bytes:      i64            = 0,
    dur_us:     i64            = 0,
    frame_type: CodecFrameType = CodecFrameType.Unknown,
    qp_avg:     i32            = 0,
}

// Fixed 64-entry ring buffer tracking recent frame sizes, durations, and average QPs.
struct BitrateHistory {
    samples: BitrateSample[64] = [BitrateSample {}; 64],
    count:   i32               = 0,
    head:    i32               = 0,
}

fn telemetry_clear_grid(t: FrameTelemetry&, cell_px: i32) {
    t.grid_cols = 0;
    t.grid_rows = 0;
    t.cell_px = if cell_px > 0 { cell_px } else { 16 };
    t.cells.clear();
}

// Resizes and clears `t` for a decoded frame of `w x h` pixels with `cell_px` grid cells.
fn telemetry_reset_frame(
    t:           FrameTelemetry&,
    w:           i32,
    h:           i32,
    cell_px:     i32,
    coded_bytes: i64,
    ftype:       CodecFrameType,
) {
    t.frame_type = ftype;
    t.coded_bytes = if coded_bytes > 0 { coded_bytes } else { 0 };
    t.qp_min = 0;
    t.qp_avg = 0;
    t.qp_max = 0;
    t.intra_blocks = 0;
    t.inter_blocks = 0;
    t.skip_blocks = 0;
    let w64:  i64 = w;
    let h64:  i64 = h;
    let cp64: i64 = cell_px;
    if w64 <= 0 || h64 <= 0 || cp64 <= 0 || w64 > MAX_VIDEO_WIDTH || h64 > MAX_VIDEO_HEIGHT {
        telemetry_clear_grid(t, cell_px);
        return;
    }
    let cols64 = (w64 + cp64 - 1) / cp64;
    let rows64 = (h64 + cp64 - 1) / cp64;
    let total = cols64 * rows64;
    if w64 * h64 > MAX_VIDEO_PIXELS || total <= 0 || total > TELEM_MAX_CELLS {
        telemetry_clear_grid(t, cell_px);
        return;
    }
    t.grid_cols = cols64 as! i32;
    t.grid_rows = rows64 as! i32;
    t.cell_px = cell_px;
    codec_reset_buf(t.cells, total, BlockOverlayCell {});
}

// Records a single cell at block coordinate `(bx, by)` in `t.cells`.
fn telemetry_record_cell(
    t:    FrameTelemetry&,
    bx:   i32,
    by:   i32,
    mode: u8,
    qp:   u8,
    mv_x: i16,
    mv_y: i16,
) {
    guard bx >= 0 && bx < t.grid_cols && by >= 0 && by < t.grid_rows else { return; }
    let cols64: i64 = t.grid_cols;
    let by64:   i64 = by;
    let idx:    i64 = by64 * cols64 + bx;
    guard idx >= 0 && idx < t.cells.len else { return; }
    t.cells[idx] = BlockOverlayCell { mode: mode, qp: qp, mv_x: mv_x, mv_y: mv_y };
}

// Computes block counts and min/avg/max QP across `t.cells`.
fn telemetry_finalize(t: FrameTelemetry&) {
    let n = t.cells.len;
    if n <= 0 {
        t.qp_min = 0;
        t.qp_avg = 0;
        t.qp_max = 0;
        t.intra_blocks = 0;
        t.inter_blocks = 0;
        t.skip_blocks = 0;
        return;
    }
    var qmin:  i32 = 255;
    var qmax:  i32 = 0;
    var qsum:  i64 = 0;
    var intra: i32 = 0;
    var inter: i32 = 0;
    var skip:  i32 = 0;
    for i in 0..n {
        let c = t.cells[i];
        let q: i32 = c.qp;
        if q < qmin { qmin = q; }
        if q > qmax { qmax = q; }
        qsum += q;
        if c.mode == TELEM_MODE_INTRA {
            intra += 1;
        } else if c.mode == TELEM_MODE_INTER {
            inter += 1;
        } else {
            skip += 1;
        }
    }
    t.qp_min = qmin;
    t.qp_avg = (qsum / n) as! i32;
    t.qp_max = qmax;
    t.intra_blocks = intra;
    t.inter_blocks = inter;
    t.skip_blocks = skip;
}

// Appends one frame sample into the 64-entry `BitrateHistory` ring buffer.
fn bitrate_history_push(
    h:          BitrateHistory&,
    bytes:      i64,
    dur_us:     i64,
    frame_type: CodecFrameType,
    qp_avg:     i32,
) {
    var idx = h.head;
    if idx < 0 || idx >= BITRATE_HIST_CAP { idx = 0; }
    h.samples[idx] = BitrateSample {
        bytes:      if bytes > 0 { bytes } else { 0 },
        dur_us:     if dur_us > 0 { dur_us } else { 0 },
        frame_type: frame_type,
        qp_avg:     qp_avg,
    };
    h.head = (idx + 1) % BITRATE_HIST_CAP;
    if h.count < BITRATE_HIST_CAP { h.count += 1; }
}

// Returns the moving-window bitrate in kilobits per second (0 when total duration <= 0).
fn bitrate_history_kbps(h: const BitrateHistory&) -> i32 {
    var n = h.count;
    if n <= 0 { return 0; }
    if n > BITRATE_HIST_CAP { n = BITRATE_HIST_CAP; }
    var total_bytes:  f64 = 0.0;
    var total_dur_us: f64 = 0.0;
    for i in 0..n {
        let s = h.samples[i];
        if s.bytes > 0 { total_bytes += s.bytes; }
        if s.dur_us > 0 { total_dur_us += s.dur_us; }
    }
    guard total_dur_us > 0.0 else { return 0; }
    let kbps = (total_bytes * 8000.0) / total_dur_us;
    if kbps >= 2_147_483_647.0 { return 2_147_483_647; }
    if kbps <= 0.0 { return 0; }
    return kbps as! i32;
}

// Returns the moving-window average frame rate in frames per second.
fn bitrate_history_avg_fps(h: const BitrateHistory&) -> f32 {
    var n = h.count;
    if n <= 0 { return 0.0; }
    if n > BITRATE_HIST_CAP { n = BITRATE_HIST_CAP; }
    var total_dur_us: i64 = 0;
    for i in 0..n {
        total_dur_us += h.samples[i].dur_us;
    }
    guard total_dur_us > 0 else { return 0.0; }
    let n_f: f64 = n;
    let d_f: f64 = total_dur_us;
    return ((n_f * 1_000_000.0) / d_f) as f32;
}
